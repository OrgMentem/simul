import * as fs from "node:fs";
import * as path from "node:path";
import { createHmac } from "node:crypto";
import { exists, hash, KitRefusal, mode, publishText, readText, stat, sync } from "./engine/disk";
import { document, get, set, value, type Value } from "./engine/fields";

/** A refusal with a stable code from the secrets contract (dev/kit/secrets-contract.md). */
export class SecretRefusal extends KitRefusal {
	constructor(readonly code: string, message: string, actions: string[] = []) { super(message, actions); }
}
export function secretRefuse(code: string, message: string, ...actions: string[]): never {
	throw new SecretRefusal(code, message, actions);
}
/** An item write would carry a plaintext secret into a draft or journal. The refusal names where, never the value. */
export class PlaintextSecret extends SecretRefusal {
	constructor(readonly finding: { path: string; line: number; category: string; server?: string; in?: "env" | "headers"; key?: string }) {
		super("plaintext-secret", `${finding.path} has a plaintext secret on line ${finding.line}; store it as a secret before Kit changes this file`,
			["Move to secrets", "Store as secret", "Open in editor"]);
	}
}
function changed(file: string): never {
	secretRefuse("changed", `The disk does not match the operation at ${file}`, "Keep the disk as it is", "Make a new plan");
}

export interface Keychain { service: string; account?: string; keychain?: string }
interface FieldSource { sops?: { name: string; store: string }; keychain?: Keychain }
/** One side of a field change. `plain` holds no value, only an HMAC keyed by this host's Kit key and where to fetch the value again. */
export type Field = { kind: "absent"; container: boolean } | { kind: "ref"; ref: string } | { kind: "plain"; mac: string; key: string; source: FieldSource };
interface Text { digest: string; text: string }
export type SecretStep =
	| { type: "secret-file"; path: string; before: Text | null; after: Text | null }
	| { type: "secret-ref"; path: string; server: string; in: "env" | "headers"; key: string; before: Field; after: Field };

export const fieldKeys = (step: { server: string; in: string; key: string }) => ["mcpServers", step.server, step.in, step.key];

/** HMAC of a value keyed by the Kit identity: only a holder of the key can test a guess. */
export function mac(keyFile: string, secret: string) {
	return createHmac("sha256", readText(keyFile)).update(secret).digest("hex");
}

const HIDDEN = ["SOPS_AGE_KEY", "SOPS_AGE_KEY_CMD", "SOPS_AGE_SSH_PRIVATE_KEY_FILE", "SOPS_AGE_RECIPIENTS", "SOPS_AGE_KEY_FILE"];
/** sops with only the Kit key: the user's own sops key folder is hidden behind an empty config home. */
export function sopsEnv(key: string) {
	const env: Record<string, string> = {};
	for (const [k, v] of Object.entries(process.env)) if (v !== undefined && !HIDDEN.includes(k)) env[k] = v;
	const empty = path.join(path.dirname(key), "kit-sops-home");
	fs.mkdirSync(empty, { recursive: true, mode: 0o700 });
	env.SOPS_AGE_KEY_FILE = key;
	env.XDG_CONFIG_HOME = empty;
	return env;
}
export function sopsBinary() {
	const bin = Bun.which("sops");
	if (!bin) secretRefuse("no-sops", "sops is not installed on this host");
	return bin;
}

interface Run { stdin?: string; stdout?: "pipe" | "ignore"; cwd?: string; quiet?: boolean }
/** Run sops. A value goes only through stdin; with `quiet` no sops text reaches the caller, since it may quote input. */
export function sops(key: string, args: string[], { stdin, stdout = "pipe", cwd, quiet }: Run = {}) {
	const result = Bun.spawnSync([sopsBinary(), ...args], { env: sopsEnv(key), cwd, stdin: stdin === undefined ? "ignore" : Buffer.from(stdin),
		stdout, stderr: "pipe", timeout: 20_000 });
	const err = result.stderr.toString();
	return { ok: result.success, stdout: stdout === "pipe" ? result.stdout.toString() : "", error: quiet ? "" : err.trim().split("\n")[0]?.slice(0, 300) ?? "",
		recipient: /failed to get the data key|no identity matched|could not decrypt data key|0 successful groups/i.test(err) };
}

export const extractArg = (name: string) => `["${name}"]`;
function reveal(side: Extract<Field, { kind: "plain" }>): string {
	let secret: string | undefined;
	if (side.source.sops) {
		const out = sops(side.key, ["-d", "--extract", extractArg(side.source.sops.name), side.source.sops.store], { quiet: true });
		if (out.ok) secret = out.stdout;
	} else if (side.source.keychain) secret = keychainValue(side.source.keychain);
	if (secret === undefined || mac(side.key, secret) !== side.mac)
		secretRefuse("changed", "The stored secret no longer matches the item; Undo cannot put the value back", "Keep the disk as it is");
	return secret;
}

/** Options go before the keychain path: `security` reads every word after the first path as another keychain. */
function keychainArgs(k: Keychain, options: string[] = []) {
	return ["find-generic-password", "-s", k.service, ...(k.account !== undefined ? ["-a", k.account] : []), ...options, ...(k.keychain ? [k.keychain] : [])];
}
/** Existence only: without -w or -g `security` does not read the password. */
export function keychainExists(k: Keychain) {
	if (process.platform !== "darwin") return false;
	return Bun.spawnSync(["/usr/bin/security", ...keychainArgs(k)], { stdin: "ignore", stdout: "ignore", stderr: "ignore", timeout: 10_000 }).success;
}
/** Read once, only for Undo of a change that removed plaintext. */
function keychainValue(k: Keychain) {
	if (process.platform !== "darwin") secretRefuse("not-mac", "Keychain entries exist only on a Mac");
	const out = Bun.spawnSync(["/usr/bin/security", ...keychainArgs(k, ["-w"])], { stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 30_000 });
	return out.success ? out.stdout.toString().replace(/\n$/, "") : undefined;
}

function fieldIs(side: Field, current: Value) {
	if (side.kind === "absent") return !current.present;
	if (!current.present || typeof current.value !== "string") return false;
	return side.kind === "ref" ? current.value === side.ref : mac(side.key, current.value) === side.mac;
}

function readField(step: Extract<SecretStep, { type: "secret-ref" }>) {
	if (!stat(step.path)?.isFile()) changed(step.path);
	const text = readText(step.path), doc = document(text, "mcp");
	let current: Value;
	try { current = get(doc.data, fieldKeys(step)); } catch { changed(step.path); }
	return { text, doc, current };
}

/** Check that a step can still start: its before side is on disk (or, when resumed, its after side). */
export function checkSecretStep(step: SecretStep) {
	if (step.type === "secret-file") {
		const current = exists(step.path) ? readText(step.path) : null;
		if (step.before === null ? current !== null : current === null || hash(current) !== step.before.digest) changed(step.path);
		return;
	}
	if (!fieldIs(step.before, readField(step).current)) changed(step.path);
}

export function runSecretStep(step: SecretStep, resumed: boolean, temp: string, staged: (point?: "scratch-allocated" | "scratch-written") => void): SecretStep {
	// A scratch file left by a crash belongs to this step; it may hold the item text.
	if (resumed) fs.rmSync(temp, { force: true });
	if (step.type === "secret-file") {
		const current = exists(step.path) ? readText(step.path) : null;
		const is = (side: Text | null) => side === null ? current === null : current !== null && hash(current) === side.digest;
		const inverse: SecretStep = { ...step, before: step.after, after: step.before };
		if (is(step.after)) { if (!resumed) changed(step.path); return inverse; }
		if (!is(step.before)) changed(step.path);
		if (step.after === null) { fs.unlinkSync(step.path); sync(path.dirname(step.path)); }
		else if (!publishText(step.path, temp, step.after.text, step.before?.text, 0o600, () => staged("scratch-written"))) changed(step.path);
		return inverse;
	}
	const inverse: SecretStep = { ...step, before: step.after, after: step.before };
	for (let attempt = 0; attempt < 3; attempt++) {
		const { text, doc, current } = readField(step);
		if (fieldIs(step.after, current)) { if (!resumed) changed(step.path); return inverse; }
		if (!fieldIs(step.before, current)) changed(step.path);
		const after = step.after;
		const next: Value = after.kind === "absent" ? { present: false } : value(after.kind === "ref" ? after.ref : reveal(after));
		const create = !get(doc.data, fieldKeys(step).slice(0, 3)).present;
		set(doc.data, fieldKeys(step), next, next.present ? (create ? [2] : undefined) : (after.kind === "absent" && !after.container ? [2] : undefined));
		const info = stat(step.path)!;
		if (publishText(step.path, temp, doc.render(), text, mode(info), () => staged("scratch-written"))) return inverse;
	}
	secretRefuse("changed", `The file keeps changing during Apply: ${step.path}`, "Retry when the other editor is idle");
}
