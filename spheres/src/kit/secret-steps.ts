import * as fs from "node:fs";
import * as path from "node:path";
import { createHmac } from "node:crypto";
import { dropAccessList, exists, hash, KitRefusal, mode, publishText, readText, stat, sync } from "./engine/disk";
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
	constructor(readonly finding: { path: string; line: number; category: string; server?: string; in?: "env" | "headers"; key?: string; commit?: string }) {
		super("plaintext-secret", `${finding.path}${finding.commit ? ` in commit ${finding.commit}` : ""} has a plaintext secret on line ${finding.line}; store it as a secret before Kit changes this file`,
			["Move to secrets", "Store as secret", "Open in editor"]);
	}
}
function changed(file: string): never {
	secretRefuse("changed", `The disk does not match the operation at ${file}`, "Keep the disk as it is", "Make a new plan");
}

export interface Keychain { service: string; account?: string; keychain?: string }
/** Where Undo gets a removed value again: the SOPS store, or a copy sealed with age to this host's Kit key. */
interface FieldSource { sops?: { name: string; store: string }; sealed?: string }
/** One side of a field change. `plain` holds no value, only an HMAC keyed by this host's Kit key and where to fetch the value again. */
export type Field = { kind: "absent"; container: boolean } | { kind: "ref"; ref: string } | { kind: "plain"; mac: string; key: string; source: FieldSource };
interface Text { digest: string; text: string }
/** The inode of a step's scratch file, saved when Kit allocates it, so recovery removes only that file. */
interface Scratch { dev: string; ino: string; birth: string }
export type SecretStep =
	| { type: "secret-file"; path: string; before: Text | null; after: Text | null; scratch?: Scratch }
	| { type: "secret-ref"; path: string; server: string; in: "env" | "headers"; key: string; before: Field; after: Field; scratch?: Scratch };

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
// The first versions that read and write post-quantum keys (age1pq1…) without a plugin.
const MINIMUM = { sops: [3, 12], age: [1, 3] } as const;
type Tool = "sops" | "age" | "age-keygen";
const current = new Map<string, boolean>();
/** Why this host cannot use a tool: it is absent, or older than post-quantum keys. An older one counts as absent. */
export function toolProblem(tool: Tool): string | undefined {
	const name = tool === "sops" ? "sops" : "age", [major, minor] = MINIMUM[name];
	const bin = Bun.which(tool);
	if (!bin) return `${name} is not installed on this host`;
	let ok = current.get(bin);
	if (ok === undefined) {
		// sops asks the network for a newer release unless told not to.
		const out = Bun.spawnSync([bin, "--version", ...(tool === "sops" ? ["--disable-version-check"] : [])], { stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 10_000 });
		const found = out.success ? /(\d+)\.(\d+)/.exec(out.stdout.toString()) : null;
		// A run that fails or takes too long, or a build without a version number, says nothing about its age.
		if (!found) return `Kit cannot read the version of ${name} on this host; it needs ${major}.${minor} or later`;
		current.set(bin, ok = Number(found[1]) > major || Number(found[1]) === major && Number(found[2]) >= minor);
	}
	if (!ok) return `${name} on this host is older than ${major}.${minor}: update ${name}`;
}
export function toolBinary(tool: Tool) {
	const problem = toolProblem(tool);
	if (problem) secretRefuse(tool === "sops" ? "no-sops" : "no-age", problem);
	return Bun.which(tool)!;
}

interface Run { stdin?: string; stdout?: "pipe" | "ignore"; cwd?: string; quiet?: boolean }
/** Run sops. A value goes only through stdin; with `quiet` no sops text reaches the caller, since it may quote input. */
export function sops(key: string, args: string[], { stdin, stdout = "pipe", cwd, quiet }: Run = {}) {
	const result = Bun.spawnSync([toolBinary("sops"), ...args], { env: sopsEnv(key), cwd, stdin: stdin === undefined ? "ignore" : Buffer.from(stdin),
		stdout, stderr: "pipe", timeout: 20_000 });
	const err = result.stderr.toString();
	return { ok: result.success, stdout: stdout === "pipe" ? result.stdout.toString() : "", error: quiet ? "" : err.trim().split("\n")[0]?.slice(0, 300) ?? "",
		recipient: /failed to get the data key|no identity matched|could not decrypt data key|0 successful groups/i.test(err) };
}

function age(args: string[], stdin: string) {
	const out = Bun.spawnSync([toolBinary("age"), ...args], { stdin: Buffer.from(stdin), stdout: "pipe", stderr: "ignore", timeout: 10_000 });
	return out.success ? out.stdout.toString() : undefined;
}
/** Seal a value to this host's Kit recipient. The value goes through stdin; the result is ASCII-armoured ciphertext. */
export function seal(recipient: string, secret: string) {
	return age(["-a", "-r", recipient], secret) ?? secretRefuse("no-age", "age could not keep an encrypted copy of the old value");
}

export const extractArg = (name: string) => `["${name}"]`;
function reveal(side: Extract<Field, { kind: "plain" }>): string {
	let secret: string | undefined;
	if (side.source.sops) {
		const out = sops(side.key, ["-d", "--extract", extractArg(side.source.sops.name), side.source.sops.store], { quiet: true });
		if (out.ok) secret = out.stdout;
	} else if (side.source.sealed !== undefined && stat(side.key)?.isFile()) secret = age(["-d", "-i", side.key], side.source.sealed);
	if (secret === undefined || mac(side.key, secret) !== side.mac)
		secretRefuse("changed", "The stored secret no longer matches the item; Undo cannot put the value back", "Keep the disk as it is");
	return secret;
}

/** Options go before the keychain path: `security` reads every word after the first path as another keychain. */
function keychainArgs(k: Keychain) {
	return ["find-generic-password", "-s", k.service, ...(k.account !== undefined ? ["-a", k.account] : []), ...(k.keychain ? [k.keychain] : [])];
}
/** Existence only: without -w or -g `security` does not read the password. */
export function keychainExists(k: Keychain) {
	if (process.platform !== "darwin") return false;
	return Bun.spawnSync(["/usr/bin/security", ...keychainArgs(k)], { stdin: "ignore", stdout: "ignore", stderr: "ignore", timeout: 10_000 }).success;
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

/** Which side of a step the disk holds: its before side, its after side, or a later edit. */
function sideOf(step: SecretStep): "before" | "after" | "other" {
	if (step.type === "secret-file") {
		const current = exists(step.path) ? readText(step.path) : null;
		const is = (side: Text | null) => side === null ? current === null : current !== null && hash(current) === side.digest;
		return is(step.before) ? "before" : is(step.after) ? "after" : "other";
	}
	let current: Value;
	try { current = readField(step).current; } catch (error) { if (error instanceof KitRefusal) return "other"; throw error; }
	return fieldIs(step.before, current) ? "before" : fieldIs(step.after, current) ? "after" : "other";
}

/** Check that a step can still start: its before side is on disk. */
export function checkSecretStep(step: SecretStep) {
	if (sideOf(step) !== "before") changed(step.path);
}

/** Undo and Put back check every step before the first write: each file still holds the side the operation left, and Kit
 * can still get back every value it removed. Without this, a later step's refusal could leave a value already restored. */
export function checkSecretUndo(steps: readonly { type: string }[]) {
	for (const step of steps) {
		if (step.type !== "secret-file" && step.type !== "secret-ref") secretRefuse("changed", "The operation is not a secret change");
		const secret = step as SecretStep;
		checkSecretStep(secret);
		if (secret.type === "secret-ref" && secret.after.kind === "plain") reveal(secret.after);
	}
}

export function invertSecret(step: SecretStep): SecretStep {
	const { scratch: _, ...rest } = step;
	return { ...rest, before: step.after, after: step.before } as SecretStep;
}

/** Remove a scratch file only when it is this step's: the inode Kit recorded, or the empty private file Kit makes before
 * recording it. Undo's scratch can hold the restored plaintext, so recovery and Keep both call this. */
export function clearSecretScratch(temp: string, step: SecretStep) {
	const info = stat(temp);
	if (!info) return;
	const own = step.scratch ? String(info.dev) === step.scratch.dev && String(info.ino) === step.scratch.ino && String(info.birthtimeNs) === step.scratch.birth
		: info.size === 0n && info.uid === BigInt(process.getuid!()) && (info.mode & 0o077n) === 0n;
	if (!info.isFile() || info.nlink !== 1n || !own) changed(temp);
	dropAccessList(temp);
	fs.unlinkSync(temp);
	sync(path.dirname(temp));
}

/** Put back of an interrupted step: the inverse when the step reached its after side, else null. A later edit stays. */
export function rewindSecretStep(step: SecretStep, temp: string) {
	clearSecretScratch(temp, step);
	return sideOf(step) === "after" ? invertSecret(step) : null;
}

export function runSecretStep(step: SecretStep, resumed: boolean, temp: string, prepare: (next: SecretStep) => void,
	staged: (point?: "scratch-allocated" | "scratch-written") => void): SecretStep {
	if (resumed) {
		clearSecretScratch(temp, step);
		// Forget the old scratch first: a death before the new one is recorded then leaves an empty file.
		if (step.scratch) prepare(step = { ...step, scratch: undefined });
	}
	const allocated = (fd: number) => {
		staged("scratch-allocated");
		const info = fs.fstatSync(fd, { bigint: true });
		prepare({ ...step, scratch: { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) } });
	};
	const inverse = invertSecret(step);
	if (step.type === "secret-file") {
		const side = sideOf(step);
		if (side === "after") { if (!resumed) changed(step.path); return inverse; }
		if (side !== "before") changed(step.path);
		if (step.after === null) { fs.unlinkSync(step.path); sync(path.dirname(step.path)); }
		else if (!publishText(step.path, temp, step.after.text, step.before?.text, 0o600, () => staged("scratch-written"), allocated)) changed(step.path);
		return inverse;
	}
	for (let attempt = 0; attempt < 3; attempt++) {
		const { text, doc, current } = readField(step);
		if (fieldIs(step.after, current)) { if (!resumed) changed(step.path); return inverse; }
		if (!fieldIs(step.before, current)) changed(step.path);
		const after = step.after;
		const next: Value = after.kind === "absent" ? { present: false } : value(after.kind === "ref" ? after.ref : reveal(after));
		const create = !get(doc.data, fieldKeys(step).slice(0, 3)).present;
		set(doc.data, fieldKeys(step), next, next.present ? (create ? [2] : undefined) : (after.kind === "absent" && !after.container ? [2] : undefined));
		const info = stat(step.path)!;
		if (publishText(step.path, temp, doc.render(), text, mode(info), () => staged("scratch-written"), allocated)) return inverse;
	}
	secretRefuse("changed", `The file keeps changing during Apply: ${step.path}`, "Retry when the other editor is idle");
}
