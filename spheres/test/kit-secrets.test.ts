import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { expect, test } from "bun:test";
import { fixture, json, read, write } from "./kit-engine-fixture";
import { mcpFindings, scanBlobs } from "../src/kit/secrets";
import { installedOmp, ompNativesDir } from "../src/kit/omp-host";
import { toolProblem } from "../src/kit/secret-steps";
import { HANG_MS } from "./scratch";

const tools = !(["sops", "age", "age-keygen"] as const).some(toolProblem);
const toolNote = tools ? "" : " [skipped: needs sops 3.12 and age 1.3 or later]";
const mac = process.platform === "darwin";
// A recognisable fixture token. The detector reads it as a GitHub token.
const TOKEN = "ghp_" + "S8kitFixtureT0ken9w8e7r6t5y4u3i2";
const sha = (text: string) => createHash("sha256").update(text).digest("hex");

const scanner = path.join(import.meta.dir, "../src/kit/scan.ts");
const engine = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
const code = `import {kitWriteCli} from ${JSON.stringify(engine)}; import {scanKit,projectKit} from ${JSON.stringify(scanner)}; process.exit(kitWriteCli(process.argv.slice(1), scanKit, (scan,dir,planned,files,forecast)=>projectKit(scan,dir,planned,undefined,forecast==="init")));`;

type Reply = Record<string, any>;
interface Options { state?: string; crash?: string }

/** A scratch home with a Kit folder, bundle `a` granted, and sops/age shims that log their arguments. */
function harness(env: Record<string, string> = { GITHUB_TOKEN: TOKEN, MODE: "fast" }) {
	const f = fixture();
	const shims = f.rel("shims"), argv = f.rel("argv.log");
	fs.mkdirSync(shims);
	for (const tool of ["sops", "age-keygen"]) {
		const real = Bun.which(tool);
		if (real) fs.writeFileSync(path.join(shims, tool), `#!/bin/sh\nprintf '%s\\n' "$*" >> '${argv}'\nexec '${real}' "$@"\n`, { mode: 0o755 });
	}
	const kit = f.rel("config/simul/kit");
	fs.mkdirSync(kit, { recursive: true });
	f.grant(f.a);
	const mcp = json(f.rel("a/mcp.json"), { mcpServers: { tool: { command: "/bin/sh", args: ["-c", "true"], env } } });
	const item = { path: mcp, server: "tool", in: "env", key: "GITHUB_TOKEN" };
	const store = path.join(kit, "secrets.sops.yaml"), config = path.join(kit, ".sops.yaml");
	const outputs: string[] = [];
	const hostEnv = (state = "state") => ({ ...f.env, XDG_STATE_HOME: f.rel(state), PATH: `${shims}:${process.env.PATH}` });
	function run(args: string[], input?: unknown, { state, crash }: Options = {}) {
		const p = Bun.spawnSync([process.execPath, "-e", code, "--", ...args], { env: { ...hostEnv(state), SIMUL_KIT_TEST_CRASH: crash },
			stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe" });
		const stdout = p.stdout.toString();
		outputs.push(stdout, p.stderr.toString());
		if (p.signalCode) return { status: null, crash: p.signalCode, reply: null as Reply | null };
		if (!stdout) throw new Error(p.stderr.toString());
		return { status: p.exitCode, crash: null, reply: JSON.parse(stdout) as Reply };
	}
	function ok(args: string[], input?: unknown, options?: Options) {
		const p = run(args, input, options);
		if (p.status !== 0) throw new Error(JSON.stringify(p.reply));
		return p.reply!;
	}
	function refused(args: string[], input: unknown, codeName: string, options?: Options) {
		const p = run(args, input, options);
		expect(p.status).toBe(1);
		expect(p.reply?.code).toBe(codeName);
		return p.reply!;
	}
	/** The value the item field holds now. */
	const field = (key = "GITHUB_TOKEN") => JSON.parse(read(mcp)).mcpServers.tool.env?.[key] as string | undefined;
	/** Decrypt with a host's Kit key only; the value stays in this process. */
	function decrypt(name: string, state = "state") {
		const p = Bun.spawnSync([Bun.which("sops")!, "-d", "--extract", `["${name}"]`, store], { stdin: "ignore", stdout: "pipe", stderr: "ignore",
			env: { PATH: process.env.PATH!, HOME: f.root, XDG_CONFIG_HOME: f.rel("no-sops-keys"), SOPS_AGE_KEY_FILE: f.rel(state, "simul/kit-age.txt") } });
		return p.success ? p.stdout.toString() : undefined;
	}
	/** Every file under the scratch home and every CLI output that holds the token, apart from `allowed`. */
	function leaks(allowed: string[]) {
		const found: string[] = [];
		const walk = (dir: string) => {
			for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
				const file = path.join(dir, entry.name);
				if (entry.isDirectory()) walk(file);
				else if (entry.isFile() && !allowed.includes(file) && fs.readFileSync(file).includes(TOKEN)) found.push(file);
			}
		};
		walk(f.root);
		outputs.forEach((text, i) => { if (text.includes(TOKEN)) found.push(`output ${i}`); });
		return found;
	}
	/** Before: plaintext in the item, no name in the store. After: a reference in the item, the name decrypts to the token. */
	function moveState(name = "github_token") {
		const value = field(), stored = fs.existsSync(store) && read(store).split("\n").some(line => line.startsWith(`${name}:`));
		if (value === TOKEN && !stored) return "before";
		if (value?.startsWith("!SOPS_AGE_KEY_FILE=") && stored && decrypt(name) === TOKEN) return "after";
		return "mixed";
	}
	function scratchFiles() {
		return [kit, path.dirname(mcp)].flatMap(dir => fs.readdirSync(dir).filter(name => name.startsWith(".kit-")));
	}
	return { f, run, ok, refused, field, decrypt, leaks, moveState, scratchFiles, hostEnv, mcp, item, kit, store, config, argv, close: () => f.close() };
}

test.skipIf(!tools)(`Move to secrets stores the token, writes a reference, and Undo puts the value back${toolNote}`, () => {
	const h = harness();
	try {
		h.refused(["secret", "move", "-"], { item: h.item }, "no-key");
		const made = h.ok(["secret", "init-key", "-"], {});
		const key = h.f.rel("state/simul/kit-age.txt");
		expect(made).toMatchObject({ created: true, key: { path: key, present: true } });
		expect(made.key.recipient).toMatch(/^age1pq1/);
		expect(fs.statSync(key).mode & 0o777).toBe(0o600);
		expect(key.startsWith(h.kit)).toBe(false);
		expect(h.ok(["secret", "init-key", "-"], {}).created).toBe(false);

		const before = h.ok(["secret", "status", "-"], {});
		expect(before.findings).toContainEqual(expect.objectContaining({ path: h.mcp, server: "tool", in: "env", key: "GITHUB_TOKEN", category: "credential-token" }));
		expect(before.store.present).toBe(false);

		const { draft } = h.ok(["secret", "move", "-"], { item: h.item });
		expect(draft).toMatchObject({ op: "secret-move", phase: "planned", secret: { verb: "move", name: "github_token" } });
		expect(h.moveState()).toBe("before");
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.moveState()).toBe("after");
		expect(h.field()).toBe(`!SOPS_AGE_KEY_FILE="$HOME/state/simul/kit-age.txt" sops -d --extract '["github_token"]' "$HOME/config/simul/kit/secrets.sops.yaml"`);
		expect(h.field("MODE")).toBe("fast");
		expect(read(h.config)).toContain(made.key.recipient);

		const after = h.ok(["secret", "status", "-"], {});
		expect(after.items).toEqual([expect.objectContaining({ path: h.mcp, server: "tool", in: "env", key: "GITHUB_TOKEN", state: "set", name: "github_token" })]);
		expect(after.findings.filter((row: Reply) => row.path === h.mcp)).toEqual([]);
		expect(after.store).toMatchObject({ present: true, config: true, names: ["github_token"], recipients: [{ recipient: made.key.recipient, thisHost: true }] });
		expect(h.ok(["secret", "check", "-"], {}).names).toEqual([{ name: "github_token", state: "set" }]);
		expect(h.leaks([])).toEqual([]);
		expect(read(h.argv)).toContain("set --value-stdin");

		h.refused(["secret", "move", "-"], { item: h.item }, "not-plaintext");
		h.ok(["undo", draft.id, "--yes"]);
		expect(h.moveState()).toBe("before");
		expect(fs.existsSync(h.store) || fs.existsSync(h.config)).toBe(false);
		expect(h.leaks([h.mcp])).toEqual([]);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Store warns before it blocks Undo of another server's Delete in the same file${toolNote}`, () => {
	const h = harness({ MODE: "fast" });
	try {
		h.ok(["secret", "init-key", "-"], {});
		const config = JSON.parse(read(h.mcp));
		config.mcpServers.gone = { command: "x" };
		json(h.mcp, config);
		const deleted = h.f.plan({ op: "delete", path: h.mcp, name: "gone", kind: "mcp" });
		h.f.apply(deleted);
		const before = read(h.mcp);
		const { draft } = h.ok(["secret", "store", "-"], { name: "api_token", value: TOKEN, item: h.item });
		expect(draft.warnings).toContain("Delete · gone can no longer be undone");
		expect(read(h.mcp)).toBe(before);
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.field()).toStartWith("!SOPS_AGE_KEY_FILE=");
		h.f.refuse(["undo", deleted.id, "--yes"], /Changed again by secret-store/);
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Store as secret takes the value on stdin only and Undo removes it${toolNote}`, () => {
	const h = harness({ MODE: "fast" });
	try {
		h.ok(["secret", "init-key", "-"], {});
		const file = write(h.f.rel("request.json"), JSON.stringify({ name: "api_token", value: "not-on-disk" }));
		h.refused(["secret", "store", file], undefined, "stdin-required");
		h.refused(["secret", "store", "-"], { name: "bad name", value: TOKEN }, "bad-name");
		const target = { path: h.mcp, server: "tool", in: "env", key: "API_TOKEN" };
		const { draft } = h.ok(["secret", "store", "-"], { name: "api_token", value: TOKEN, item: target });
		expect(draft).toMatchObject({ op: "secret-store", secret: { verb: "store", name: "api_token", item: target } });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.field("API_TOKEN")).toBe(`!SOPS_AGE_KEY_FILE="$HOME/state/simul/kit-age.txt" sops -d --extract '["api_token"]' "$HOME/config/simul/kit/secrets.sops.yaml"`);
		expect(h.decrypt("api_token") === TOKEN).toBe(true);
		h.refused(["secret", "store", "-"], { name: "api_token", value: "another-value" }, "name-taken");
		expect(h.leaks([])).toEqual([]);

		h.ok(["undo", draft.id, "--yes"]);
		expect(h.field("API_TOKEN")).toBeUndefined();
		expect(h.field("MODE")).toBe("fast");
		expect(fs.existsSync(h.store)).toBe(false);
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

/** A scratch Keychain with one entry. The value goes to `security -i` on stdin, never as an argument. */
function scratchKeychain(file: string, service: string, account: string, value: string) {
	expect(Bun.spawnSync(["/usr/bin/security", "create-keychain", "-p", "kit-test", file], { stdout: "ignore", stderr: "ignore" }).success).toBe(true);
	const add = Bun.spawnSync(["/usr/bin/security", "-i"], { stdin: Buffer.from(`add-generic-password -s '${service}' -a '${account}' -w ${value} ${file}\n`), stdout: "ignore", stderr: "ignore" });
	expect(add.success).toBe(true);
	return () => { Bun.spawnSync(["/usr/bin/security", "delete-keychain", file], { stdout: "ignore", stderr: "ignore" }); };
}

test.skipIf(!mac || !tools)(`Use Keychain entry checks the entry, writes a reference, and Undo puts the old value back${toolNote}`, () => {
	const h = harness();
	const keychain = h.f.rel("scratch.keychain-db");
	const drop = scratchKeychain(keychain, "kit-s8", "fixture", TOKEN);
	try {
		h.ok(["secret", "init-key", "-"], {});
		h.refused(["secret", "keychain", "-"], { item: h.item, service: "kit-s8-absent", account: "fixture", keychain }, "no-entry");
		const { draft } = h.ok(["secret", "keychain", "-"], { item: h.item, service: "kit-s8", account: "fixture", keychain });
		expect(draft).toMatchObject({ op: "secret-keychain", secret: { verb: "keychain", keychain: { service: "kit-s8", account: "fixture", keychain } } });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.field()).toBe(`!security find-generic-password -s 'kit-s8' -a 'fixture' -w '${keychain}'`);
		expect(h.ok(["secret", "status", "-"], {}).items).toEqual([expect.objectContaining({ key: "GITHUB_TOKEN", state: "keychain",
			keychain: { service: "kit-s8", account: "fixture", keychain } })]);
		expect(h.leaks([keychain])).toEqual([]);

		h.ok(["undo", draft.id, "--yes"]);
		expect(h.field() === TOKEN).toBe(true);
		expect(h.leaks([keychain, h.mcp])).toEqual([]);

		drop();
		write(h.mcp, read(h.mcp).replace(TOKEN, `!security find-generic-password -s 'kit-s8' -a 'fixture' -w '${keychain}'`));
		const status = h.ok(["secret", "status", "-"], {});
		expect(status.items).toEqual([expect.objectContaining({ state: "not-readable", reason: "no-entry" })]);
	} finally { drop(); h.close(); }
});

test.skipIf(!tools)(`A changed item and a failed write leave one of the two states${toolNote}`, () => {
	const h = harness();
	try {
		h.ok(["secret", "init-key", "-"], {});
		const first = h.ok(["secret", "move", "-"], { item: h.item }).draft;
		const other = "ghp_" + "S8otherFixtureT0ken1q2w3e4r5t6y7";
		write(h.mcp, read(h.mcp).replace(TOKEN, other));
		h.refused(["apply", first.id, first.effect, "--yes"], undefined, "changed");
		expect(fs.existsSync(h.store) || fs.existsSync(h.config)).toBe(false);
		write(h.mcp, read(h.mcp).replace(other, TOKEN));

		const { draft } = h.ok(["secret", "move", "-"], { item: h.item });
		fs.chmodSync(h.kit, 0o500);
		let failed;
		try { failed = h.run(["apply", draft.id, draft.effect, "--yes"]); } finally { fs.chmodSync(h.kit, 0o700); }
		// Kit checks every step before the first write: a folder it cannot write refuses the whole change.
		expect(failed.status).toBe(1);
		expect(h.moveState()).toBe("before");
		expect(h.ok(["recover", draft.id])).toMatchObject({ phase: "planned", actions: [] });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.moveState()).toBe("after");
		expect(h.scratchFiles()).toEqual([]);
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

const crashPoints = ["pending", ...[0, 1, 2].flatMap(i => [`intent:${i}`, `scratch-written:${i}`, `effect:${i}`, `receipt:${i}`]), "done"];
for (const point of crashPoints) for (const choice of ["finish", "put-back"] as const) {
	test.skipIf(!tools)(`A crash at ${point} recovers with ${choice} to one of the two states${toolNote}`, () => {
		const h = harness();
		try {
			h.ok(["secret", "init-key", "-"], {});
			const { draft } = h.ok(["secret", "move", "-"], { item: h.item });
			expect(draft.steps.map((step: Reply) => step.type)).toEqual(["secret-file", "secret-file", "secret-ref"]);
			expect(h.run(["apply", draft.id, draft.effect, "--yes"], undefined, { crash: point }).crash).toBe("SIGKILL");
			expect(h.leaks([h.mcp])).toEqual([]);
			const view = h.ok(["recover", draft.id]);
			const putBack = choice === "put-back" && (view.actions ?? []).includes("put-back");
			h.ok(["recover", draft.id, ...(putBack ? ["put-back"] : view.phase === "done" ? [] : ["finish"]), "--yes"]);
			expect(h.moveState()).toBe(putBack ? "before" : "after");
			expect(h.scratchFiles()).toEqual([]);
			expect(h.leaks([h.mcp])).toEqual([]);
			if (!putBack) {
				h.ok(["undo", draft.id, "--yes"]);
				expect(h.moveState()).toBe("before");
			}
		} finally { h.close(); }
	});
}

test.skipIf(!tools)(`A host with a key adds a second host's key; the second host then reads the store${toolNote}`, () => {
	const h = harness({ MODE: "fast" });
	const b = { state: "state-b" };
	try {
		const a = h.ok(["secret", "init-key", "-"], {}).key.recipient;
		const stored = h.ok(["secret", "store", "-"], { name: "shared", value: TOKEN }).draft;
		h.ok(["apply", stored.id, stored.effect, "--yes"]);

		const second = h.ok(["secret", "init-key", "-"], {}, b).key.recipient;
		expect(second).not.toBe(a);
		expect(h.ok(["secret", "check", "-"], { names: ["shared"] }, b).names).toEqual([{ name: "shared", state: "not-readable", reason: "not-recipient" }]);
		h.refused(["secret", "store", "-"], { name: "from_b", value: "another-value" }, "not-recipient", b);
		h.refused(["secret", "add-recipient", "-"], { recipient: second }, "not-recipient", b);

		const { draft } = h.ok(["secret", "add-recipient", "-"], { recipient: second });
		expect(draft).toMatchObject({ op: "secret-add-recipient", secret: { verb: "add-recipient", recipient: second } });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(read(h.config)).toContain(`${a},${second}`);
		const recipients = h.ok(["secret", "status", "-"], {}, b).store.recipients;
		expect(recipients).toHaveLength(2);
		expect(recipients).toContainEqual({ recipient: a, thisHost: false });
		expect(recipients).toContainEqual({ recipient: second, thisHost: true });
		expect(h.ok(["secret", "check", "-"], { names: ["shared"] }, b).names).toEqual([{ name: "shared", state: "set" }]);
		expect(h.decrypt("shared", "state-b") === TOKEN).toBe(true);
		h.refused(["secret", "add-recipient", "-"], { recipient: second }, "recipient-present");

		h.ok(["undo", draft.id, "--yes"]);
		expect(h.ok(["secret", "check", "-"], { names: ["shared"] }, b).names).toEqual([{ name: "shared", state: "not-readable", reason: "not-recipient" }]);
		expect(h.decrypt("shared") === TOKEN).toBe(true);
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

// The test runs omp's own MCP manager inside the installed omp, as Kit's discovery worker does.
const host = installedOmp(os.homedir()), omp = host?.executable;
// The scratch home has no unpacked native addon; reuse the user's instead of unpacking 130 MB.
const natives = host && ompNativesDir(host.version);

test.skipIf(!tools || !omp)(`An MCP server in a scratch omp gets the value from SOPS and from a scratch Keychain${!tools || !omp ? " [skipped: needs sops, age and omp]" : ""}`, () => {
	const h = harness({ MODE: "fast" });
	const keychain = h.f.rel("scratch.keychain-db");
	// `$`, `{` and `}` are literal for omp (it replaces only `${…}`) and inside the shell's single quotes.
	const service = "kit-$HOME-{s8}";
	const drop = mac ? scratchKeychain(keychain, service, "fixture", TOKEN) : () => {};
	try {
		const mark = h.f.rel("mark");
		// The server records only a hash of what it received.
		const server = write(h.f.rel("server.ts"), `import { createHash } from "node:crypto";
import { appendFileSync } from "node:fs";
appendFileSync(process.env.KIT_MARK!, createHash("sha256").update(process.env.KIT_TOKEN ?? "").digest("hex") + "\\n");
let buffer = "";
process.stdin.on("data", chunk => {
	buffer += chunk;
	for (let at; (at = buffer.indexOf("\\n")) >= 0; ) {
		const line = buffer.slice(0, at); buffer = buffer.slice(at + 1);
		if (!line.trim()) continue;
		const message = JSON.parse(line);
		if (message.id === undefined) continue;
		const result = message.method === "initialize" ? { protocolVersion: message.params?.protocolVersion ?? "2025-06-18", capabilities: { tools: {} }, serverInfo: { name: "kit-s8", version: "1" } }
			: message.method === "tools/list" ? { tools: [] } : {};
		process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id: message.id, result }) + "\\n");
	}
});
`);
		json(h.mcp, { mcpServers: { tool: { command: process.execPath, args: [server], env: { KIT_TOKEN: TOKEN, KIT_MARK: mark } } } });
		const item = { path: h.mcp, server: "tool", in: "env", key: "KIT_TOKEN" };
		h.ok(["secret", "init-key", "-"], {});
		const { draft } = h.ok(["secret", "move", "-"], { item });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(read(h.mcp)).not.toContain(TOKEN);

		const deliver = write(h.f.rel("deliver.ts"), `import { createMCPManager } from "@oh-my-pi/pi-coding-agent/mcp/manager";
const { manager } = await createMCPManager(${JSON.stringify(h.f.aProject)}, { extensionRoots: { explicit: [${JSON.stringify(h.f.a)}], mode: "merge", configured: [], configuredLevel: "user" } });
// createMCPManager stops waiting after 250 ms, and a busy host needs longer to start the server.
// Wait for its first tools, as omp does before a turn, with a deadline well inside the test's.
const startup = await manager.waitForStartup(10_000);
await manager.disconnectAll?.();
await Bun.write(Bun.stdout, JSON.stringify(startup) + "\\n");
// omp refuses process.exit while it loads a module; end before it makes a session.
process.kill(process.pid, "SIGKILL");
`);
		const connect = () => {
			// The omp daemon caches results per home; a fresh cache makes the server start again.
			fs.rmSync(h.f.rel(".omp"), { recursive: true, force: true });
			fs.rmSync(mark, { force: true });
			const p = Bun.spawnSync([omp!, "--no-extensions", "-e", deliver, "--no-session", "--mode", "rpc", "--allow-home"],
				{ env: { ...h.hostEnv(), ...(natives && { PI_NATIVES_DIR: natives }) }, cwd: h.f.aProject, stdin: "ignore", stdout: "pipe", stderr: "pipe", timeout: HANG_MS });
			expect(p.stdout.toString() + p.stderr.toString()).not.toContain(TOKEN);
			// The reply also names pending and failed servers, with the error, so a failure shows its cause.
			expect(JSON.parse(p.stdout.toString().trim().split("\n").at(-1)!)).toMatchObject({ connected: expect.arrayContaining(["tool"]) });
			return read(mark).trim().split("\n");
		};
		const received = connect();
		expect(received.length).toBeGreaterThan(0);
		expect(received.every(line => line === sha(TOKEN))).toBe(true);

		if (mac) {
			const chain = h.ok(["secret", "keychain", "-"], { item, service, account: "fixture", keychain }).draft;
			h.ok(["apply", chain.id, chain.effect, "--yes"]);
			expect(connect().every(line => line === sha(TOKEN))).toBe(true);
		}
		expect(h.leaks([keychain])).toEqual([]);
	} finally { drop(); h.close(); }
});

test.skipIf(!tools)(`Kit encrypts a name with SOPS's unencrypted suffix and refuses a store with a plaintext value${toolNote}`, () => {
	const h = harness({ MODE: "fast" });
	try {
		h.ok(["secret", "init-key", "-"], {});
		const { draft } = h.ok(["secret", "store", "-"], { name: "api_unencrypted", value: TOKEN });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(read(h.store)).toContain("encrypted_regex: ^");
		expect(read(h.config)).toContain("encrypted_regex: '^'");
		expect(h.decrypt("api_unencrypted") === TOKEN).toBe(true);
		expect(h.leaks([])).toEqual([]);

		// A plaintext entry, as SOPS's default rule leaves for a name ending in `_unencrypted`, reaches no draft.
		write(h.store, read(h.store).replace("sops:\n", `note_unencrypted: ${TOKEN}\nsops:\n`));
		const second = h.ok(["secret", "init-key", "-"], {}, { state: "state-b" }).key.recipient;
		h.refused(["secret", "store", "-"], { name: "other", value: "another-value" }, "bad-store");
		h.refused(["secret", "add-recipient", "-"], { recipient: second }, "bad-store");
		expect(h.leaks([h.store])).toEqual([]);
	} finally { h.close(); }
});

/** A classic X25519 key, as Kit made before post-quantum keys, and its recipient. */
function classicKey(file: string) {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	const made = Bun.spawnSync(["age-keygen", "-pq=false", "-o", file], { stdout: "ignore", stderr: "ignore" });
	if (!made.success) throw new Error("age-keygen failed");
	fs.chmodSync(file, 0o600);
	return /^# public key: (.+)$/m.exec(read(file))![1];
}

test.skipIf(!tools)(`The advice for a classic key keeps it while the store holds secrets${toolNote}`, () => {
	const h = harness();
	try {
		const key = h.f.rel("state/simul/kit-age.txt");
		const classic = classicKey(key);
		const sops = (...args: string[]) => {
			const done = Bun.spawnSync([Bun.which("sops")!, ...args], { cwd: h.kit, stdout: "pipe", stderr: "pipe",
				env: { PATH: process.env.PATH!, HOME: h.f.root, XDG_CONFIG_HOME: h.f.rel("no-sops-keys"), SOPS_AGE_KEY_FILE: key } });
			if (!done.success) throw new Error(done.stderr.toString());
			return done.stdout.toString();
		};
		write(h.config, `creation_rules:\n  - path_regex: '(^|/)secrets\\.sops\\.yaml$'\n    encrypted_regex: '^'\n    age: "${classic}"\n`);
		write(h.store, "token: old-value\n");
		sops("-e", "-i", "secrets.sops.yaml");
		expect(h.ok(["secret", "status", "-"], {}).problem).toContain(`Do not move ${key}`);

		// The advised steps: the new key above the old one, its recipient in .sops.yaml, updatekeys, rotate.
		const made = Bun.spawnSync(["age-keygen", "-pq"], { stdout: "pipe", stderr: "ignore" }).stdout.toString();
		write(key, made + read(key));
		write(h.config, read(h.config).replace(classic, /^# public key: (.+)$/m.exec(made)![1]));
		sops("updatekeys", "-y", "secrets.sops.yaml");
		sops("rotate", "-i", "secrets.sops.yaml");
		expect(sops("-d", "--extract", '["token"]', "secrets.sops.yaml")).toBe("old-value");
		expect(h.ok(["secret", "status", "-"], {}).problem).toBeUndefined();
		h.ok(["secret", "store", "-"], { name: "two", value: "b-value" });

		// A classic key that the store does not name opens nothing there, so it need not stay.
		fs.rmSync(key);
		classicKey(key);
		expect(h.ok(["secret", "status", "-"], {}).problem).toContain(`Move ${key} away`);
		// Without a store, a `.sops.yaml` that also lists another host stays.
		fs.rmSync(h.store);
		const mine = /^# public key: (.+)$/m.exec(read(key))![1];
		write(h.config, read(h.config).replace('age: "', `age: "${mine},`));
		const problem = h.ok(["secret", "status", "-"], {}).problem;
		expect(problem).toContain(`Move ${key} away, then set up secrets again, then replace this host's recipient`);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Kit refuses a classic age key and classic recipients${toolNote}`, () => {
	const h = harness();
	try {
		const key = h.f.rel("state/simul/kit-age.txt");
		const classic = classicKey(key);
		expect(h.refused(["secret", "init-key", "-"], {}, "no-key").refused).toContain("classic age key");
		h.refused(["secret", "store", "-"], { name: "one", value: "a-value" }, "no-key");
		const old = h.ok(["secret", "status", "-"], {});
		expect(old.problem).toContain(`Move ${key} away`);
		expect(old.key.recipient).toBeNull();

		fs.rmSync(key);
		const ours = h.ok(["secret", "init-key", "-"], {}).key.recipient;
		h.refused(["secret", "add-recipient", "-"], { recipient: classic }, "bad-recipient");
		const { draft } = h.ok(["secret", "store", "-"], { name: "one", value: "a-value" });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.ok(["secret", "status", "-"], {}).problem).toBeUndefined();

		// A classic recipient added by hand to .sops.yaml, then carried into the store by sops itself.
		const second = h.ok(["secret", "init-key", "-"], {}, { state: "state-b" }).key.recipient;
		const config = read(h.config);
		const refusedAsIs = (file: string) => {
			const before = [read(h.config), read(h.store)];
			expect(h.refused(["secret", "store", "-"], { name: "two", value: "b-value" }, "bad-store").refused).toContain(`${file} has a classic age recipient`);
			h.refused(["secret", "add-recipient", "-"], { recipient: second }, "bad-store");
			expect(h.ok(["secret", "status", "-"], {}).problem).toContain(file);
			expect([read(h.config), read(h.store)]).toEqual(before);
		};
		write(h.config, config.replace(ours, `${ours},${classic}`));
		refusedAsIs(".sops.yaml");
		const updated = Bun.spawnSync([Bun.which("sops")!, "updatekeys", "-y", "secrets.sops.yaml"], { cwd: h.kit, stdout: "ignore", stderr: "ignore",
			env: { PATH: process.env.PATH!, HOME: h.f.root, XDG_CONFIG_HOME: h.f.rel("no-sops-keys"), SOPS_AGE_KEY_FILE: key } });
		expect(updated.success).toBe(true);
		write(h.config, config);
		refusedAsIs("secrets.sops.yaml");
	} finally { h.close(); }
});

test.skipIf(!tools)(`A .sops.yaml that Kit cannot read stops writes, not the status${toolNote}`, () => {
	const h = harness();
	try {
		const ours = h.ok(["secret", "init-key", "-"], {}).key.recipient;
		const { draft } = h.ok(["secret", "store", "-"], { name: "one", value: "a-value" });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.ok(["secret", "check", "-"], {}).names).toEqual([{ name: "one", state: "set" }]);
		const classic = classicKey(h.f.rel("classic.txt"));
		for (const config of [
			`creation_rules:\n  - age: ${ours}\n  - age: ${ours}\n`,
			// sops uses the groups, and so the classic key, over the post-quantum `age`.
			`creation_rules:\n  - age: ${ours}\n    key_groups:\n      - age: [${classic}, ${ours}]\n`,
		]) {
			write(h.config, config);
			const status = h.ok(["secret", "status", "-"], {});
			expect(status.problem).toContain(".sops.yaml");
			expect(status.findings).toContainEqual(expect.objectContaining({ path: h.mcp, key: "GITHUB_TOKEN" }));
			h.refused(["secret", "store", "-"], { name: "two", value: "b-value" }, "changed");
		}
		// A name that Kit already read needs no new run of sops, so a version run that fails changes nothing.
		fs.writeFileSync(h.f.rel("shims/sops"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
		expect(h.ok(["secret", "check", "-"], {}).names).toEqual([{ name: "one", state: "set" }]);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Two servers with one field name each have their own line and Move${toolNote}`, () => {
	const h = harness();
	const other = `${TOKEN}b`;
	try {
		h.ok(["secret", "init-key", "-"], {});
		const servers = { one: { command: "/bin/sh", env: { GITHUB_TOKEN: TOKEN } }, two: { command: "/bin/sh", env: { GITHUB_TOKEN: other } } };
		for (const [text, lines] of [
			[JSON.stringify({ mcpServers: servers }, null, 2), { one: 6, two: 12 }],
			// Compact JSON holds both fields on one line.
			[JSON.stringify({ mcpServers: servers }), { one: 1, two: 1 }],
		] as const) {
			write(h.mcp, text + "\n");
			const { findings } = h.ok(["secret", "status", "-"], {});
			for (const [server, line] of Object.entries(lines))
				expect(findings).toContainEqual(expect.objectContaining({ path: h.mcp, server, key: "GITHUB_TOKEN", line }));
		}
	} finally { h.close(); }
});

test("A file in single quotes, which the token reader cannot follow, is still scanned", () => {
	const text = `{'mcpServers':{'a':{'env':{'TOK':'${TOKEN}'}}}}\n`;
	expect(mcpFindings("mcp.json", text)).toEqual([{ path: "mcp.json", line: 1, category: "credential-token", server: "a", in: "env", key: "TOK" }]);
	expect(scanBlobs([{ path: "mcp.json", text }])).toEqual([{ path: "mcp.json", line: 1, category: "credential-token" }]);
});

test("An age or sops too old for post-quantum keys counts as not installed", () => {
	const h = harness();
	try {
		const old = h.f.rel("old-tools");
		fs.mkdirSync(old);
		for (const [tool, version] of [["sops", "sops 3.11.0"], ["age", "v1.2.1"], ["age-keygen", "v1.2.1"]])
			fs.writeFileSync(path.join(old, tool), `#!/bin/sh\ncase "$1" in --version) echo '${version}';; *) exit 1;; esac\n`, { mode: 0o755 });
		const env = { ...h.hostEnv(), PATH: `${old}:/usr/bin:/bin` };
		const run = (args: string[], input: unknown) => JSON.parse(Bun.spawnSync([process.execPath, "-e", code, "--", ...args],
			{ env, stdin: Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe" }).stdout.toString());
		expect(run(["secret", "status", "-"], {})).toMatchObject({ tools: { sops: false, age: false }, problem: expect.stringContaining("update sops") });
		expect(run(["secret", "init-key", "-"], {})).toMatchObject({ code: "no-age", refused: expect.stringContaining("update age") });
		expect(fs.existsSync(h.f.rel("state/simul/kit-age.txt"))).toBe(false);

		// A tool that gives no version number is not called old.
		fs.writeFileSync(path.join(old, "age-keygen"), "#!/bin/sh\necho '(devel)'\n", { mode: 0o755 });
		expect(run(["secret", "init-key", "-"], {}).refused).toContain("cannot read the version of age");
	} finally { h.close(); }
});

test.skipIf(!mac || !tools)(`Undo of a Keychain change puts back the old value from its sealed copy, whatever the entry holds${toolNote}`, () => {
	const h = harness();
	const keychain = h.f.rel("scratch.keychain-db");
	// The person picks an entry that holds another credential: Apply must not lose the old value.
	const drop = scratchKeychain(keychain, "kit-s8", "fixture", "rotated-credential-value");
	try {
		h.ok(["secret", "init-key", "-"], {});
		const { draft } = h.ok(["secret", "keychain", "-"], { item: h.item, service: "kit-s8", account: "fixture", keychain });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.field()).toStartWith("!security find-generic-password");
		expect(h.leaks([])).toEqual([]);
		h.ok(["undo", draft.id, "--yes"]);
		expect(h.field() === TOKEN).toBe(true);
		expect(h.leaks([h.mcp])).toEqual([]);
	} finally { drop(); h.close(); }
});

test.skipIf(!mac)("A Keychain reference refuses ${ in a field, which omp would replace before the shell runs", () => {
	const h = harness();
	try {
		h.refused(["secret", "keychain", "-"], { item: h.item, service: "kit-${HOME}", account: "fixture" }, "unsafe-path");
		h.refused(["secret", "keychain", "-"], { item: h.item, service: "kit-s8", account: "${USER:-fixture}" }, "unsafe-path");
		h.refused(["secret", "keychain", "-"], { item: h.item, service: "kit-s8", account: "fixture", keychain: h.f.rel("${HOME}.keychain-db") }, "unsafe-path");
		expect(h.field() === TOKEN).toBe(true);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Undo of Move refuses before any write when a later change wrote the store${toolNote}`, () => {
	const h = harness();
	try {
		h.ok(["secret", "init-key", "-"], {});
		const move = h.ok(["secret", "move", "-"], { item: h.item }).draft;
		h.ok(["apply", move.id, move.effect, "--yes"]);
		const later = h.ok(["secret", "store", "-"], { name: "later", value: "another-value" }).draft;
		h.ok(["apply", later.id, later.effect, "--yes"]);
		// The window clears its recovery for this code: nothing was written.
		h.refused(["undo", move.id, "--yes"], undefined, "undo-refused");
		expect(h.field()).toStartWith("!SOPS_AGE_KEY_FILE=");
		expect(h.ok(["recover", move.id])).toMatchObject({ phase: "done", undo: null });
		expect(h.scratchFiles()).toEqual([]);
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Put back after a crash in the field step keeps a later edit and takes the value out of the store${toolNote}`, () => {
	const h = harness();
	try {
		h.ok(["secret", "init-key", "-"], {});
		const { draft } = h.ok(["secret", "move", "-"], { item: h.item });
		expect(h.run(["apply", draft.id, draft.effect, "--yes"], undefined, { crash: "intent:2" }).crash).toBe("SIGKILL");
		write(h.mcp, read(h.mcp).replace(TOKEN, "edited-after-crash"));
		h.refused(["recover", draft.id, "finish", "--yes"], undefined, "changed");
		expect(h.ok(["recover", draft.id]).actions).toContain("put-back");
		h.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(h.field()).toBe("edited-after-crash");
		expect(fs.existsSync(h.store) || fs.existsSync(h.config)).toBe(false);
		expect(h.scratchFiles()).toEqual([]);
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

test.skipIf(!tools)(`Keep after a crash in Undo removes the scratch copy of the restored value${toolNote}`, () => {
	const h = harness();
	try {
		h.ok(["secret", "init-key", "-"], {});
		const { draft } = h.ok(["secret", "move", "-"], { item: h.item });
		h.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(h.run(["undo", draft.id, "--yes"], undefined, { crash: "scratch-written:0" }).crash).toBe("SIGKILL");
		// Undo's first step writes the value back: its scratch next to the MCP file holds it.
		expect(h.scratchFiles()).toHaveLength(1);
		expect(h.ok(["recover", draft.id]).actions).toContain("keep");
		h.ok(["recover", draft.id, "keep", "--yes"]);
		expect(h.scratchFiles()).toEqual([]);
		expect(h.leaks([])).toEqual([]);
		expect(h.moveState()).toBe("after");
	} finally { h.close(); }
});

test("An item edit refuses a plaintext secret before it reaches a draft or journal", () => {
	const h = harness();
	try {
		const reply = h.refused(["plan", "-"], { op: "edit", path: h.mcp, name: "tool", kind: "mcp", fields: { timeout: 5 } }, "plaintext-secret");
		const line = read(h.mcp).split("\n").findIndex(text => text.includes("GITHUB_TOKEN")) + 1;
		expect(reply.finding).toEqual({ path: h.mcp, line, category: "credential-token", server: "tool", in: "env", key: "GITHUB_TOKEN" });
		expect(reply.actions).toEqual(["Move to secrets", "Store as secret", "Open in editor"]);

		json(h.mcp, { mcpServers: { tool: { command: "/bin/sh", args: ["-c", "true"] } } });
		const typed = h.refused(["plan", "-"], { op: "edit", path: h.mcp, name: "tool", kind: "mcp", fields: { args: ["--token", TOKEN] } }, "plaintext-secret");
		expect(typed.finding).toMatchObject({ path: h.mcp, category: "credential-token" });
		expect(h.leaks([])).toEqual([]);
	} finally { h.close(); }
});

test("The outgoing scan names files and lines, never values", () => {
	const age = "AGE-SECRET-KEY-" + "1QFWZ7LJ4V0K9X8C6E5R3T2Y1U0I9O8P7A6S5D4F3G2H1J0K9L8Z7X6C5V4B3N";
	// Split so the release scan does not read the fixture as a live key.
	const value = "Payl04d8" + "zXTjC4Jikygcb3fQ";
	const rows = scanBlobs([
		{ path: "bundles/tool/mcp.json", text: `{\n  "mcpServers": {\n    "x": { "env": { "API_KEY": "${value}" } }\n  }\n}\n` },
		{ path: "notes.md", text: `# Notes\n${age}\n` },
		{ path: "bundles/tool/ok.json", text: `{ "env": { "TOKEN": "!sops -d --extract '[\\"t\\"]' secrets.sops.yaml" } }\n` },
	]);
	expect(rows).toEqual([
		{ path: "bundles/tool/mcp.json", line: 3, category: "credential-assignment" },
		{ path: "notes.md", line: 2, category: "private-key" },
	]);
	expect(JSON.stringify(rows)).not.toContain("Payl04d");
});

test("The outgoing scan finds a credential under a quoted key in YAML and JSON, and an escaped YAML value", () => {
	const value = "Payl04d8" + "zXTjC4Jikygcb3fQ";
	const rows = scanBlobs([
		{ path: "bundles/tool/config.yaml", text: `name: tool\n"password": "${value}"\n` },
		{ path: "bundles/tool/other.yml", text: `name: tool\n'access_token': '${value}'\n` },
		{ path: "bundles/tool/settings.json", text: `{\n  "api_key": "${value}"\n}\n` },
		{ path: "bundles/tool/plain.txt", text: `'api_key' = ${value}\n` },
		// The escape splits the raw line; only the decoded YAML value shows the credential.
		{ path: "bundles/tool/escaped.yaml", text: `name: tool\nauth_token: "Payl${"\\u0030"}d8zXTjC4Jikygcb3fQ"\n` },
	]);
	expect(rows).toEqual([
		{ path: "bundles/tool/config.yaml", line: 2, category: "credential-assignment" },
		{ path: "bundles/tool/other.yml", line: 2, category: "credential-assignment" },
		{ path: "bundles/tool/settings.json", line: 2, category: "credential-assignment" },
		{ path: "bundles/tool/plain.txt", line: 1, category: "credential-assignment" },
		{ path: "bundles/tool/escaped.yaml", line: 2, category: "credential-assignment" },
	]);
	expect(JSON.stringify(rows)).not.toContain("Payl04d");
});

test.skipIf(!tools)(`Finish still works after a second death while it writes a secret step${toolNote}`, () => {
	const h = harness();
	try {
		h.ok(["secret", "init-key", "-"], {});
		const { draft } = h.ok(["secret", "move", "-"], { item: h.item }) as unknown as { draft: { id: string; effect: string } };
		expect(h.run(["apply", draft.id, draft.effect, "--yes"], undefined, { crash: "scratch-written:0" }).crash).toBe("SIGKILL");
		expect(h.run(["recover", draft.id, "finish", "--yes"], undefined, { crash: "scratch-allocated:0" }).crash).toBe("SIGKILL");
		expect(h.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
	} finally { h.close(); }
}, 120_000);
