// Kit secrets (PLAN section 8; contract: dev/kit/secrets-contract.md; delivery probe: dev/kit/probe-secrets.md).
// A secret value enters through stdin or an item field, goes to sops through stdin, and leaves only as ciphertext,
// an HMAC, or a `!command` reference that omp runs when an MCP server connects.
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { isMap, type Raw } from "../spheres-file";
import { absolute, exists, hash, KitRefusal, readText, real, renameNew, stat, under } from "./engine/disk";
import { document } from "./engine/fields";
import { keyLines } from "./engine/jsonc";
import type { Plan, Access, Step } from "./engine/steps";
import type { Journal } from "./journal";
import { save } from "./journal";
import { authorize, ConsentRequired, type LocalState } from "./owners/index";
import { checkHostOwners } from "./scan-owners";
import { ruleSecrets, secretValue } from "./rule-secrets";
import { checkSecretStep, extractArg, keychainExists, mac, PlaintextSecret, seal, SecretRefusal, secretRefuse, sops, toolBinary, toolProblem, type Field, type Keychain, type SecretStep } from "./secret-steps";
import { unavailableServers } from "./devbox-unavailable";

export interface ItemRef { path: string; server: string; in: "env" | "headers"; key: string }
export interface SecretDraft { verb: "store" | "move" | "keychain" | "add-recipient"; name?: string; item?: ItemRef; keychain?: Keychain; recipient?: string }
type Reason = "no-key" | "no-sops" | "no-store" | "missing-name" | "not-recipient" | "not-mac" | "no-entry";
export interface Finding { path: string; line: number; category: string; server?: string; in?: "env" | "headers"; key?: string }

const NAME = /^[A-Za-z_][A-Za-z0-9_]{0,63}$/;
// Post-quantum recipients only: the store goes into Git, which keeps a classic-key ciphertext for a later quantum computer.
const RECIPIENT = /^age1pq1[0-9a-z]{50,4000}$/;
const ANY_RECIPIENT = /^age1[0-9a-z]{50,4000}$/;
const MCP_FILE = /^\.?mcp\.jsonc?$/;
const GROUPS = ["env", "headers"] as const;

/** Kit's host key and readable cache live in host state, outside the Kit folder; the SOPS files live in the Kit folder. */
export interface SecretFiles { key: string; cache: string; config: string; store: string }
export function secretFiles(ctx: Pick<LocalState, "dir" | "kit">): SecretFiles {
	const state = path.dirname(ctx.dir);
	return { key: path.join(state, "kit-age.txt"), cache: path.join(state, "kit-secrets-cache.json"),
		config: path.join(ctx.kit, ".sops.yaml"), store: path.join(ctx.kit, "secrets.sops.yaml") };
}

// ---- Key ----

function privateKeyFile(file: string) {
	const info = stat(file);
	if (!info) return false;
	if (!info.isFile() || Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) secretRefuse("no-key", `The Kit key is not a private file: ${file}`);
	return true;
}
function recipientOf(file: string): string | null {
	if (!privateKeyFile(file)) return null;
	const comment = /^# public key: (age1[0-9a-z]+)$/m.exec(readText(file));
	if (comment) return comment[1];
	const bin = Bun.which("age-keygen");
	const out = bin && Bun.spawnSync([bin, "-y", file], { stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 10_000 });
	const recipient = out && out.success ? out.stdout.toString().trim().split("\n")[0] : "";
	if (!ANY_RECIPIENT.test(recipient)) secretRefuse("no-key", `Kit cannot read the recipient of its key: ${file}`);
	return recipient;
}
function keyView(files: SecretFiles) {
	const recipient = recipientOf(files.key);
	return { path: files.key, present: recipient !== null, recipient };
}
/** The advice for a classic key. It must stay while the store holds secrets that it opens: every reference reads with it. */
function classicKey(files: SecretFiles) {
	const lead = "This host's Kit key is a classic age key, and Kit uses post-quantum keys only.";
	const ours = recipientOf(files.key)!, stored = current(files.store);
	const holds = stored !== null && storeNames(stored).length > 0;
	const sealed = stored === null ? [] : storeRecipients(stored);
	if (holds && sealed.includes(ours)) return `${lead} Do not move ${files.key}: your secrets read with it. Follow "Move a classic key" in the Kit guide`;
	const away = [files.key];
	let replace = "";
	// Files with no secrets that still name this key would refuse the new key's first write. Another host's recipient stays.
	if (!holds) {
		if (sealed.includes(ours)) away.push(files.store);
		const config = current(files.config);
		let listed: string[] = [];
		try { listed = config === null ? [] : configRecipients(config); }
		catch (error) { if (!(error instanceof SecretRefusal)) throw error; }
		if (listed.includes(ours)) {
			if (listed.every(recipient => recipient === ours)) away.push(files.config);
			else replace = ", then replace this host's recipient in .sops.yaml";
		}
	}
	return `${lead} Move ${away.join(" and ")} away, then set up secrets again${replace}`;
}
function requireKey(files: SecretFiles) {
	const recipient = recipientOf(files.key) ?? secretRefuse("no-key", "This host has no Kit key", "Make a Kit key");
	if (!RECIPIENT.test(recipient)) secretRefuse("no-key", classicKey(files));
	return recipient;
}

/** Make this host's age key once. The private key goes from age-keygen's stdout to a private file; it is never replaced. */
export function initKey(files: SecretFiles) {
	if (stat(files.key)) { requireKey(files); return { key: keyView(files), created: false }; }
	const out = Bun.spawnSync([toolBinary("age-keygen"), "-pq"], { stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 10_000 });
	if (!out.success || !out.stdout.toString().includes("AGE-SECRET-KEY-PQ-1")) secretRefuse("no-age", "age-keygen could not make a key");
	const dir = path.dirname(files.key);
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const temp = path.join(dir, `.kit-age-${randomUUID()}.tmp`);
	try {
		const fd = fs.openSync(temp, "wx", 0o600);
		try { fs.writeFileSync(fd, out.stdout); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
		try { renameNew(temp, files.key); }
		catch (error) {
			// Another Kit command made the key first; use that one.
			if (!(error instanceof KitRefusal) || !stat(files.key)) throw error;
			return { key: keyView(files), created: false };
		}
	} finally { fs.rmSync(temp, { force: true }); }
	return { key: keyView(files), created: true };
}

// ---- Store and config ----

function storeData(text: string): Raw {
	let data: unknown;
	try { data = Bun.YAML.parse(text); } catch { secretRefuse("changed", "secrets.sops.yaml is not valid YAML", "Open in editor"); }
	if (!isMap(data) || !isMap(data.sops)) secretRefuse("changed", "secrets.sops.yaml is not a SOPS file", "Open in editor");
	return data;
}

// Kit's store format: one `ENC[…]` string per name, SOPS metadata that encrypts every key (`encrypted_regex: ^`), and no
// plaintext comment. SOPS's default leaves a key ending in `_unencrypted` in plaintext, so Kit makes its store with the
// explicit rule and checks each store text before it reaches a draft or journal. A refusal never quotes the text.
const ENC = String.raw`ENC\[AES256_GCM,data:[A-Za-z0-9+/=]*,iv:[A-Za-z0-9+/=]+,tag:[A-Za-z0-9+/=]+,type:`;
const ENTRY = new RegExp(String.raw`^[A-Za-z_][A-Za-z0-9_]{0,63}: ${ENC}str\]$`), VALUE = new RegExp(String.raw`^${ENC}str\]$`);
const COMMENT = new RegExp(String.raw`^\s*#${ENC}comment\]$`);
const OTHER_RULES = ["unencrypted_suffix", "encrypted_suffix", "unencrypted_regex", "encrypted_comment_regex", "unencrypted_comment_regex"];
function encryptedStore(text: string) {
	const data = storeData(text), meta = data.sops as Raw;
	const sealed = meta.encrypted_regex === "^" && !OTHER_RULES.some(rule => Object.hasOwn(meta, rule))
		&& Object.entries(data).every(([name, v]) => name === "sops" || NAME.test(name) && typeof v === "string" && VALUE.test(v))
		&& text.split("\n").every(line => !line || line === "sops:" || ENTRY.test(line) || COMMENT.test(line) || /^\s/.test(line) && !line.includes("#"));
	if (!sealed) secretRefuse("bad-store", "Kit cannot show that every value in secrets.sops.yaml is encrypted; Kit leaves this store unchanged", "Open in editor");
	return text;
}
/** `.sops.yaml` text goes into a draft too: refuse one with a plaintext secret, such as a token in a comment. */
function plainConfig(text: string) {
	if (scanBlobs([{ path: ".sops.yaml", text }]).length) secretRefuse("bad-store", "Kit found a plaintext secret in .sops.yaml; Kit leaves it unchanged", "Open in editor");
	return text;
}
const storeNames = (text: string) => Object.keys(storeData(text)).filter(key => key !== "sops");
function storeRecipients(text: string): string[] {
	const age = storeData(text).sops as Raw;
	return Array.isArray(age.age) ? age.age.flatMap(row => isMap(row) && typeof row.recipient === "string" ? [row.recipient] : []) : [];
}
function configRecipients(text: string): string[] {
	let data: unknown;
	try { data = Bun.YAML.parse(text); } catch { /* refused below */ }
	const rules = isMap(data) && Array.isArray(data.creation_rules) ? data.creation_rules : [];
	const rule = rules.length === 1 && isMap(rules[0]) ? rules[0] : undefined;
	// sops uses `key_groups` over `age`, so a rule with both could hold a recipient that Kit does not see.
	if (!rule || typeof rule.age !== "string" || rule.key_groups !== undefined) secretRefuse("changed", "Kit cannot read the recipients in .sops.yaml", "Open in editor");
	return rule.age.split(",").map(r => r.trim()).filter(Boolean);
}
/** sops mixes classic and post-quantum recipients without a warning, so Kit refuses a file that has a classic one. */
function classicIn(config: string | null, store: string | null) {
	const file = config !== null && configRecipients(config).some(r => !RECIPIENT.test(r)) ? ".sops.yaml"
		: store !== null && storeRecipients(store).some(r => !RECIPIENT.test(r)) ? "secrets.sops.yaml" : undefined;
	return file && `${file} has a classic age recipient, and Kit uses post-quantum keys only. Kit leaves the store unchanged`;
}
function refuseClassic(config: string | null, store: string | null) {
	const problem = classicIn(config, store);
	if (problem) secretRefuse("bad-store", problem, "Open in editor");
}
function configText(recipients: string[]) {
	return `# Kit secrets: one post-quantum age recipient per host. Add a host with "spheres kit secret add-recipient".
creation_rules:
  - path_regex: '(^|/)secrets\\.sops\\.yaml$'
    encrypted_regex: '^'
    age: ${JSON.stringify(recipients.join(","))}
`;
}
const textOf = (text: string) => ({ digest: hash(text), text });
const current = (file: string) => exists(file) ? readText(file) : null;

function requireKitFolder(ctx: LocalState) {
	if (ctx.kitNeedsConsent || !stat(ctx.kit)?.isDirectory()) secretRefuse("no-kit-folder", "Set up the Kit folder first", "Set up Kit folder");
}

/** sops works on copies in a private scratch folder next to the key; the folder is gone when this returns. */
function scratch<T>(files: SecretFiles, work: (dir: string) => T): T {
	const dir = fs.mkdtempSync(path.join(path.dirname(files.key), "kit-secret-"));
	try { return work(dir); } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

function encrypt(files: SecretFiles, store: string | null, recipients: string[], name: string, secret: string) {
	return scratch(files, dir => {
		const file = path.join(dir, "secrets.sops.yaml");
		if (store === null) {
			const empty = path.join(dir, "empty.yaml");
			fs.writeFileSync(empty, "{}\n", { mode: 0o600 });
			const made = sops(files.key, ["-e", "--encrypted-regex", "^", "--age", recipients.join(","), "--input-type", "yaml", "--output-type", "yaml", empty], { cwd: dir });
			if (!made.ok) secretRefuse("changed", `sops could not make the store: ${made.error}`);
			fs.writeFileSync(file, made.stdout, { mode: 0o600 });
		} else fs.writeFileSync(file, store, { mode: 0o600 });
		const set = sops(files.key, ["set", "--value-stdin", file, extractArg(name)], { stdin: JSON.stringify(secret), cwd: dir, quiet: true });
		if (!set.ok) set.recipient ? secretRefuse("not-recipient", "This host's Kit key cannot decrypt the store", "Add this host's recipient from another host")
			: secretRefuse("changed", "sops could not write the secret");
		return readText(file);
	});
}

/** Steps that put `name` in the store, making `.sops.yaml` for this host first when it is missing. */
function storeSteps(files: SecretFiles, name: string, secret: string) {
	const ours = requireKey(files);
	const config = current(files.config), stored = current(files.store), store = stored === null ? null : encryptedStore(stored);
	refuseClassic(config, store);
	const recipients = config === null ? [ours] : configRecipients(config);
	if (!recipients.includes(ours) || (store !== null && !storeRecipients(store).includes(ours)))
		secretRefuse("not-recipient", "This host's Kit key is not a recipient of the store", "Add this host's recipient from another host");
	if (store !== null && storeNames(store).includes(name)) secretRefuse("name-taken", `The store already has a secret named ${name}`);
	const steps: SecretStep[] = [];
	if (config === null) steps.push({ type: "secret-file", path: files.config, before: null, after: textOf(configText(recipients)) });
	steps.push({ type: "secret-file", path: files.store, before: store === null ? null : textOf(store), after: textOf(encryptedStore(encrypt(files, store, recipients, name, secret))) });
	return steps;
}

// ---- References ----

function shellPath(file: string) {
	if (/["$`\\\n\0]/.test(file)) secretRefuse("unsafe-path", `Kit cannot write a reference to this path: ${file}`);
	const home = real(os.homedir());
	return file !== home && under(file, home) ? `$HOME/${path.relative(home, file)}` : file;
}
const fromShell = (file: string) => file.startsWith("$HOME/") ? path.join(real(os.homedir()), file.slice(6)) : file;

export function sopsReference(files: SecretFiles, name: string) {
	return `!SOPS_AGE_KEY_FILE="${shellPath(files.key)}" sops -d --extract '${extractArg(name)}' "${shellPath(files.store)}"`;
}
/** omp expands `${VAR}` and `${VAR:-default}` in the whole value when it loads the server, before the shell sees the
 * single quotes (dev/kit/probe-secrets.md). So a Keychain field takes no `${`, and no quote or line break for the shell. */
function keychainReference(k: Keychain) {
	for (const part of [k.service, k.account ?? "", k.keychain ?? ""]) if (/['\n\0]/.test(part)) secretRefuse("unsafe-path", "A Keychain field cannot contain a quote or a line break");
	const ref = `!security find-generic-password -s '${k.service}'${k.account !== undefined ? ` -a '${k.account}'` : ""} -w${k.keychain ? ` '${k.keychain}'` : ""}`;
	if (ref.includes("${")) secretRefuse("unsafe-path", "A Keychain field cannot contain ${, because omp would replace it before the command runs");
	return ref;
}

const SOPS_REF = /^!SOPS_AGE_KEY_FILE="([^"]+)" sops -d --extract '\["([A-Za-z_][A-Za-z0-9_]{0,63})"\]' "([^"]+)"$/;
const WORD = String.raw`'[^'\n]*'|[^\s'"]+`;
const KEYCHAIN_REF = new RegExp(String.raw`^!security find-generic-password((?: -[sa] (?:${WORD}))+) -w(?: (${WORD}))?$`);
const unquote = (word: string) => word.startsWith("'") ? word.slice(1, -1) : word;

export type Reference = { sops: { name: string; key: string; store: string } } | { keychain: Keychain };
export function parseReference(value: string): Reference | undefined {
	const s = SOPS_REF.exec(value);
	if (s) return { sops: { key: fromShell(s[1]), name: s[2], store: fromShell(s[3]) } };
	const k = KEYCHAIN_REF.exec(value);
	if (!k) return;
	const options = Object.fromEntries([...k[1].matchAll(new RegExp(String.raw` -([sa]) (${WORD})`, "g"))].map(m => [m[1], unquote(m[2])]));
	if (options.s === undefined) return;
	return { keychain: { service: options.s, ...(options.a !== undefined && { account: options.a }), ...(k[2] && { keychain: unquote(k[2]) }) } };
}

// ---- Readable check ----

interface Readable { state: "set" | "not-readable"; reason?: Reason }
interface Cache { version: 1; stores: Record<string, { stamp: string; names: Record<string, boolean> }> }

function readCache(file: string): Cache {
	try {
		const data = JSON.parse(readText(file));
		if (data?.version === 1 && isMap(data.stores)) return data as Cache;
	} catch { /* A missing or broken cache is empty. */ }
	return { version: 1, stores: {} };
}

/** Whether this host can decrypt each name. One `sops -d --extract` per name, value to /dev/null, cached by mtime. */
export function checkNames(files: SecretFiles, store: string, key: string, names?: string[]) {
	const result = new Map<string, Readable>();
	const keyInfo = stat(key), storeInfo = stat(store), bin = Bun.which("sops");
	const present = storeInfo?.isFile() ? storeNames(readText(store)) : [];
	const cache = readCache(files.cache);
	const stamp = storeInfo && keyInfo ? `${storeInfo.mtimeNs}:${storeInfo.size}:${keyInfo.mtimeNs}:${keyInfo.size}` : "";
	const entry = cache.stores[store]?.stamp === stamp ? cache.stores[store] : { stamp, names: {} };
	let dirty = cache.stores[store] !== entry;
	for (const name of names ?? present) {
		const reason: Reason | undefined = !keyInfo ? "no-key" : !bin || !Object.hasOwn(entry.names, name) && toolProblem("sops") ? "no-sops" : !storeInfo ? "no-store" : !present.includes(name) ? "missing-name" : undefined;
		if (reason) { result.set(name, { state: "not-readable", reason }); continue; }
		if (!Object.hasOwn(entry.names, name)) {
			entry.names[name] = sops(key, ["-d", "--extract", extractArg(name), store], { stdout: "ignore", quiet: true }).ok;
			dirty = true;
		}
		result.set(name, entry.names[name] ? { state: "set" } : { state: "not-readable", reason: "not-recipient" });
	}
	if (dirty && stamp) {
		cache.stores[store] = entry;
		save(files.cache, cache);
	}
	return result;
}

// ---- Detection ----

function lineOf(lines: string[], key: string | number | undefined) {
	if (typeof key !== "string") return 1;
	const at = lines.findIndex(line => line.includes(JSON.stringify(key)) || line.includes(`'${key}'`) || line.trimStart().startsWith(`${key}:`));
	return at < 0 ? 1 : at + 1;
}

/** `keyLines`, or none for a text that the token reader cannot follow: Bun also parses single quotes. A line number must
 * never stop the detector. */
function linesByPath(text: string) {
	try { return keyLines(text); } catch { return undefined; }
}

/** The line of a value by its key path. YAML has no token reader here, so it takes the first line with the key's name. */
function lineFinder(text: string, json: boolean): (keys: readonly (string | number)[]) => number {
	const byPath = json ? linesByPath(text) : undefined, lines = byPath ? [] : text.split("\n");
	return keys => byPath ? byPath.get(JSON.stringify(keys)) ?? 1 : lineOf(lines, keys.at(-1));
}

/** Plaintext secrets among decoded string values of a JSON, JSONC or YAML file. References (`!command`) are not plaintext. */
function jsonFindings(text: string, parse: (text: string) => unknown = Bun.JSONC.parse) {
	let data: unknown;
	try { data = parse(text); } catch { return []; }
	const found: { keys: (string | number)[]; line: number; category: string }[] = [];
	let lines: ((keys: (string | number)[]) => number) | undefined;
	const todo: [unknown, (string | number)[]][] = [[data, []]];
	while (todo.length && found.length < 16) {
		const [node, keys] = todo.pop()!;
		if (typeof node === "string") {
			const key = keys.at(-1);
			const category = node.startsWith("!") ? undefined : secretValue(node, typeof key === "string" ? key : undefined);
			if (category) found.push({ keys, line: (lines ??= lineFinder(text, parse === Bun.JSONC.parse))(keys), category });
		} else if (Array.isArray(node)) node.forEach((child, i) => todo.push([child, [...keys, i]]));
		else if (isMap(node)) for (const [key, child] of Object.entries(node)) todo.push([child, [...keys, key]]);
	}
	return found;
}

/** Outgoing-secret scan for commits, pushes and devbox delivery: the slice 14 detector over lines, plus decoded JSON,
 * JSONC and YAML values, so a quoted or escaped key or value is still found. */
export function scanBlobs(blobs: { path: string; text: string }[]): { path: string; line: number; category: string }[] {
	const rows: { path: string; line: number; category: string }[] = [];
	for (const { path: file, text } of blobs) {
		const own = ruleSecrets(text).map(row => ({ path: file, ...row }));
		const parse = /\.jsonc?$/.test(file) ? Bun.JSONC.parse : /\.ya?ml$/.test(file) ? Bun.YAML.parse : undefined;
		if (parse) for (const hit of jsonFindings(text, parse))
			if (!own.some(row => row.line === hit.line && row.category === hit.category)) own.push({ path: file, line: hit.line, category: hit.category });
		rows.push(...own);
	}
	return rows;
}

/** An item patch journals its edit values and, once it runs, the file's old text for Undo. Refuse it when either holds a
 * plaintext secret, so no value reaches a draft or journal; the person moves the value to the store first. */
export function refusePlaintextWrites(steps: readonly Step[]) {
	for (const step of steps) {
		if (step.type !== "patch" || step.format === "policy" || step.format === "json") continue;
		const baseline = stat(step.path)?.isFile() ? readText(step.path) : "";
		const [old] = step.format === "mcp" ? mcpFindings(step.path, baseline) : scanBlobs([{ path: step.path, text: baseline }]);
		if (old) throw new PlaintextSecret(old);
		const paths = step.format === "mcp" ? linesByPath(baseline || "{}") : undefined;
		const lines = baseline.split("\n");
		for (const edit of step.edits) {
			const key = edit.keys.at(-1), name = typeof key === "string" ? key : undefined;
			const category = secretValue(edit.after.value, name) ?? secretValue(edit.before.value, name);
			// A field that the edit adds has no line yet.
			if (category) throw new PlaintextSecret({ path: step.path, line: paths?.get(JSON.stringify(edit.keys)) ?? lineOf(lines, name), category });
		}
	}
}

export function mcpFindings(file: string, text: string): Finding[] {
	const rows: Finding[] = [];
	for (const hit of jsonFindings(text)) {
		const [root, server, group, key] = hit.keys;
		const field = hit.keys.length === 4 && root === "mcpServers" && typeof server === "string" && (group === "env" || group === "headers") && typeof key === "string";
		rows.push({ path: file, line: hit.line, category: hit.category, ...(field && { server, in: group, key }) });
	}
	for (const row of ruleSecrets(text)) if (!rows.some(other => other.line === row.line)) rows.push({ path: file, ...row });
	return rows;
}

// ---- Status ----

function referenceState(files: SecretFiles, ref: Reference) {
	if ("keychain" in ref) {
		if (process.platform !== "darwin") return { state: "not-readable" as const, reason: "not-mac" as const, keychain: ref.keychain };
		return keychainExists(ref.keychain) ? { state: "keychain" as const, keychain: ref.keychain } : { state: "not-readable" as const, reason: "no-entry" as const, keychain: ref.keychain };
	}
	return { ...checkNames(files, ref.sops.store, ref.sops.key, [ref.sops.name]).get(ref.sops.name)!, name: ref.sops.name };
}

export function secretStatus(ctx: LocalState, mcpFiles: string[]) {
	const files = secretFiles(ctx), key = keyView(files);
	const config = current(files.config), store = current(files.store);
	const items: (ItemRef & { state: string; reason?: Reason; name?: string; keychain?: Keychain })[] = [];
	const findings: Finding[] = [];
	for (const file of new Set(mcpFiles)) {
		let text: string;
		try { text = readText(file); } catch { continue; }
		findings.push(...mcpFindings(file, text));
		let data: unknown;
		try { data = Bun.JSONC.parse(text); } catch { continue; }
		if (!isMap(data) || !isMap(data.mcpServers)) continue;
		for (const [server, config] of Object.entries(data.mcpServers)) for (const group of GROUPS) {
			const values = isMap(config) ? config[group] : undefined;
			if (!isMap(values)) continue;
			for (const [field, value] of Object.entries(values)) {
				const ref = typeof value === "string" ? parseReference(value) : undefined;
				if (ref) items.push({ path: file, server, in: group, key: field, ...referenceState(files, ref) });
			}
		}
		// Servers the devbox copy left out of the file: their recorded references, never a definition omp runs.
		for (const { server, references } of unavailableServers(file)) for (const row of references) {
			const ref = parseReference(row.value);
			if (ref) items.push({ path: file, server, in: row.in, key: row.key, ...referenceState(files, ref) });
		}
	}
	if (stat(ctx.policy)?.isFile()) {
		const text = readText(ctx.policy);
		findings.push(...scanBlobs([{ path: ctx.policy, text }]));
	}
	const classic = key.recipient !== null && !RECIPIENT.test(key.recipient);
	const sopsProblem = toolProblem("sops"), ageProblem = toolProblem("age-keygen") ?? toolProblem("age");
	// A `.sops.yaml` that Kit cannot read stops writes only: the states and findings below still read.
	let recipients: string[] = [], fileProblem: string | undefined;
	try {
		recipients = store !== null ? storeRecipients(store) : config !== null ? configRecipients(config) : [];
		fileProblem = classicIn(config, store);
	} catch (error) {
		if (!(error instanceof SecretRefusal)) throw error;
		if (store !== null) recipients = storeRecipients(store);
		fileProblem = error.message;
	}
	// The first thing that stops a secret write on this host.
	const problem = sopsProblem ?? ageProblem ?? (classic ? classicKey(files) : fileProblem);
	return {
		// A classic key has no recipient that another host can add.
		key: classic ? { ...key, recipient: null } : key, tools: { sops: !sopsProblem, age: !ageProblem }, ...(problem && { problem }),
		store: { path: files.store, present: store !== null, config: config !== null,
			recipients: recipients.map(recipient => ({ recipient, thisHost: recipient === key.recipient })), names: store !== null ? storeNames(store) : [] },
		items, findings,
	};
}

// ---- Drafts ----

function itemRef(raw: unknown): ItemRef {
	if (!isMap(raw) || typeof raw.server !== "string" || !raw.server || typeof raw.key !== "string" || !raw.key)
		secretRefuse("bad-item", "Name the MCP file, server and field");
	if (raw.in !== "env" && raw.in !== "headers") secretRefuse("unsupported-field", "Only env and headers of an MCP server can hold a secret reference");
	const file = absolute(raw.path);
	if (!MCP_FILE.test(path.basename(file))) secretRefuse("bad-item", `Not an MCP file: ${file}`);
	return { path: file, server: raw.server, in: raw.in, key: raw.key };
}

/** The item field as it is now, with the consent and owner checks every Kit item write makes. */
function readItem(ctx: LocalState, ref: ItemRef) {
	if (!stat(ref.path)?.isFile()) secretRefuse("bad-item", `The MCP file does not exist: ${ref.path}`);
	let owner;
	try { owner = authorize(ctx, ref.path, "item", (files, behind = []) => checkHostOwners(os.homedir(), files, behind)); }
	catch (error) {
		if (error instanceof ConsentRequired && !error.folder) throw new ConsentRequired(error.file, path.dirname(ref.path));
		throw error;
	}
	if (owner.kind === "chezmoi" || owner.kind === "stow") secretRefuse("owner", `${owner.kind} owns ${ref.path}; change it in its source`, "Open source");
	const access: Access = { path: ref.path, use: "item", owner };
	let data: Raw;
	try { data = document(readText(owner.physical), "mcp").data; }
	catch (error) { if (error instanceof KitRefusal) secretRefuse("bad-item", `Kit cannot edit this MCP file: ${ref.path}`, "Open in editor"); throw error; }
	const servers = data.mcpServers, server = isMap(servers) ? servers[ref.server] : undefined;
	if (!isMap(server)) secretRefuse("bad-item", `No MCP server named ${ref.server} in ${ref.path}`);
	const group = server[ref.in];
	if (group !== undefined && !isMap(group)) secretRefuse("bad-item", `${ref.in} of ${ref.server} is not an object`);
	const value = isMap(group) && Object.hasOwn(group, ref.key) ? group[ref.key] : undefined;
	return { access, physical: owner.physical, value, container: isMap(group) };
}

function refStep(item: ItemRef, physical: string, before: Field, after: Field): SecretStep {
	return { type: "secret-ref", path: physical, server: item.server, in: item.in, key: item.key, before, after };
}

function nameFor(files: SecretFiles, wanted: unknown, key: string) {
	if (wanted !== undefined) {
		if (typeof wanted !== "string" || !NAME.test(wanted)) secretRefuse("bad-name", "A secret name uses letters, digits and _, and starts with a letter or _");
		return wanted;
	}
	const base = key.toLowerCase().replace(/[^a-z0-9_]/g, "_").replace(/^(?=[0-9])/, "_").slice(0, 56) || "secret";
	const store = current(files.store), taken = new Set(store === null ? [] : storeNames(store));
	let name = base;
	for (let n = 2; taken.has(name); n++) name = `${base}_${n}`;
	return name;
}

type Draft = (plan: Plan) => unknown;
function draftPlan(verb: SecretDraft["verb"], steps: SecretStep[], access: Access[], secret: SecretDraft, warnings: string[] = []): Plan {
	return { version: 1, id: randomUUID(), op: `secret-${verb}`, access, steps, warnings, before: null, after: null, secret };
}

function storeDraft(ctx: LocalState, request: Raw, fromStdin: boolean) {
	if (!fromStdin) secretRefuse("stdin-required", "Pass a request with a value on stdin");
	const files = secretFiles(ctx);
	requireKitFolder(ctx);
	const name = nameFor(files, request.name ?? null, "");
	if (typeof request.value !== "string" || !request.value || request.value.length > 65_536) secretRefuse("bad-item", "Give the secret value as a non-empty string");
	const item = request.item === undefined ? undefined : itemRef(request.item);
	const target = item && readItem(ctx, item);
	if (target && target.value !== undefined) secretRefuse("bad-item", "The field already has a value; use Move to secrets", "Move to secrets");
	const steps = storeSteps(files, name, request.value);
	if (item && target) steps.push(refStep(item, target.physical, { kind: "absent", container: target.container }, { kind: "ref", ref: sopsReference(files, name) }));
	return draftPlan("store", steps, target ? [target.access] : [], { verb: "store", name, ...(item && { item }) });
}

function moveDraft(ctx: LocalState, request: Raw) {
	const files = secretFiles(ctx);
	requireKitFolder(ctx);
	const item = itemRef(request.item), target = readItem(ctx, item);
	const plain = target.value;
	if (typeof plain !== "string" || !plain || plain.startsWith("!"))
		secretRefuse("not-plaintext", "Move to secrets needs a plain value in this field");
	const name = nameFor(files, request.name, item.key);
	const steps = storeSteps(files, name, plain);
	steps.push(refStep(item, target.physical, { kind: "plain", mac: mac(files.key, plain), key: files.key, source: { sops: { name, store: files.store } } },
		{ kind: "ref", ref: sopsReference(files, name) }));
	return draftPlan("move", steps, [target.access], { verb: "move", name, item });
}

function keychainDraft(ctx: LocalState, request: Raw) {
	if (process.platform !== "darwin") secretRefuse("not-mac", "Keychain entries exist only on a Mac");
	const item = itemRef(request.item);
	if (typeof request.service !== "string" || !request.service || (request.account !== undefined && typeof request.account !== "string"))
		secretRefuse("bad-item", "Give the Keychain service and account");
	const k: Keychain = { service: request.service, ...(typeof request.account === "string" && { account: request.account }),
		...(request.keychain !== undefined && { keychain: absolute(request.keychain) }) };
	const ref = keychainReference(k);
	if (!keychainExists(k)) secretRefuse("no-entry", "The Keychain entry does not exist");
	const target = readItem(ctx, item), files = secretFiles(ctx);
	const value = target.value;
	if (value !== undefined && typeof value !== "string") secretRefuse("bad-item", "The field is not a string");
	const recipient = value !== undefined && !value.startsWith("!") ? requireKey(files) : undefined;
	// The old value goes into the draft sealed to this host's Kit key, so Undo never depends on what the Keychain entry holds.
	const before: Field = value === undefined ? { kind: "absent", container: target.container }
		: recipient === undefined ? { kind: "ref", ref: value }
		: { kind: "plain", mac: mac(files.key, value), key: files.key, source: { sealed: seal(recipient, value) } };
	if (before.kind === "ref" && before.ref === ref) secretRefuse("bad-item", "The field already uses this Keychain entry");
	const warnings = before.kind === "plain" ? ["Kit keeps the old value, encrypted to this host's Kit key, so Undo can put it back"] : [];
	return draftPlan("keychain", [refStep(item, target.physical, before, { kind: "ref", ref })], [target.access], { verb: "keychain", item, keychain: k }, warnings);
}

function recipientDraft(ctx: LocalState, request: Raw) {
	const files = secretFiles(ctx);
	requireKitFolder(ctx);
	const recipient = typeof request.recipient === "string" ? request.recipient.trim() : "";
	if (!RECIPIENT.test(recipient)) secretRefuse("bad-recipient", "Give a post-quantum age recipient (age1pq1…)");
	const ours = requireKey(files);
	const config = current(files.config), stored = current(files.store), store = stored === null ? null : encryptedStore(stored);
	refuseClassic(config, store);
	const recipients = config === null ? [ours] : configRecipients(config);
	if (recipients.includes(recipient)) secretRefuse("recipient-present", "The store already has this recipient");
	const nextConfig = configText([...recipients, recipient]);
	const steps: SecretStep[] = [{ type: "secret-file", path: files.config, before: config === null ? null : textOf(plainConfig(config)), after: textOf(nextConfig) }];
	if (store !== null) {
		if (!storeRecipients(store).includes(ours)) secretRefuse("not-recipient", "This host's Kit key cannot decrypt the store", "Add this host's recipient from another host");
		const updated = scratch(files, dir => {
			fs.writeFileSync(path.join(dir, ".sops.yaml"), nextConfig, { mode: 0o600 });
			fs.writeFileSync(path.join(dir, "secrets.sops.yaml"), store, { mode: 0o600 });
			const out = sops(files.key, ["updatekeys", "-y", "secrets.sops.yaml"], { cwd: dir });
			if (!out.ok) out.recipient ? secretRefuse("not-recipient", "This host's Kit key cannot decrypt the store", "Add this host's recipient from another host")
				: secretRefuse("changed", `sops could not update the recipients: ${out.error}`);
			return readText(path.join(dir, "secrets.sops.yaml"));
		});
		steps.push({ type: "secret-file", path: files.store, before: textOf(store), after: textOf(encryptedStore(updated)) });
	}
	return draftPlan("add-recipient", steps, [], { verb: "add-recipient", recipient });
}

export const SECRET_READS: Record<string, true> = { status: true, "init-key": true, check: true, scan: true };

/** Verbs that only read (and make the host key or the readable cache). They run without the journal lock. */
export function secretRead(ctx: LocalState, verb: string, request: Raw, mcpFiles: () => string[]) {
	const files = secretFiles(ctx);
	if (verb === "status") return secretStatus(ctx, mcpFiles());
	if (verb === "init-key") return initKey(files);
	if (verb === "check") {
		const names = request.names;
		if (names !== undefined && (!Array.isArray(names) || names.some(name => typeof name !== "string" || !NAME.test(name)))) secretRefuse("bad-name", "Give secret names");
		const rows = checkNames(files, files.store, files.key, names as string[] | undefined);
		return { names: [...rows].map(([name, row]) => ({ name, ...row })) };
	}
	const blobs = request.blobs;
	if (!Array.isArray(blobs) || blobs.some(blob => !isMap(blob) || typeof blob.path !== "string" || typeof blob.text !== "string"))
		secretRefuse("bad-item", "Give blobs as {path, text}");
	return { findings: scanBlobs(blobs as { path: string; text: string }[]) };
}

/** Verbs that make a draft. The caller holds the journal lock and saves the draft. */
export function secretDraft(ctx: LocalState, verb: string, request: Raw, fromStdin: boolean, draft: Draft) {
	if (verb !== "store" && Object.hasOwn(request, "value")) secretRefuse("bad-item", "Only store takes a value");
	const plan = verb === "store" ? storeDraft(ctx, request, fromStdin) : verb === "move" ? moveDraft(ctx, request)
		: verb === "keychain" ? keychainDraft(ctx, request) : verb === "add-recipient" ? recipientDraft(ctx, request)
		: secretRefuse("bad-item", "Use kit secret status|init-key|check|store|move|keychain|add-recipient|scan");
	return { draft: draft(plan) };
}

/** Apply's recheck: every remaining step still starts from the state the draft saw. */
export function checkSecretPlan(j: Journal) {
	for (const step of j.plan.steps.slice(j.cursor)) {
		if (step.type !== "secret-file" && step.type !== "secret-ref") secretRefuse("changed", "The draft is not a secret change");
		checkSecretStep(step);
	}
}
