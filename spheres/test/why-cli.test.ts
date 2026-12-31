import { afterAll, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { spawnSync } from "node:child_process";
import { NO_MODEL, type WhyReport, whyText } from "../src/index.ts";
import { rpcSession } from "../src/rpc.ts";
import { launchEnv, NOT_LOADED, whyCli } from "../src/why-cli.ts";

// `simul why` against a fake omp (test/fake-omp.ts), one way to answer per FAKE_MODE; the argument parsing
// of bin/simul; the text of a blocked role; the RPC helper stops the process tree on a timeout, a throw
// and a signal (dev/spheres/design-history.md "See the policy outside a session (brief 4B1)" §5).

const tmp = fs.realpathSync(fs.mkdtempSync("/tmp/ad-why-cli-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));
const FAKE = path.join(import.meta.dir, "fake-omp.ts");
const BIN = path.join(import.meta.dir, "..", "..", "bin", "simul");
let n = 0;

const alive = (pid: number) => {
	try {
		process.kill(pid, 0);
		return true;
	} catch {
		return false;
	}
};

async function run(mode: string, opts: { json?: boolean; models?: boolean; timeoutMs?: number; env?: Record<string, string> } = {}) {
	const dir = path.join(tmp, `run${++n}`);
	fs.mkdirSync(dir);
	const log = path.join(dir, "log"), pids = path.join(dir, "pids");
	const out: string[] = [], err: string[] = [];
	const code = await whyCli({
		dir, json: opts.json ?? false, models: opts.models ?? false, timeoutMs: opts.timeoutMs ?? 10_000, omp: FAKE, home: tmp,
		env: { ...process.env, FAKE_MODE: mode, FAKE_LOG: log, FAKE_PIDS: pids, ...opts.env },
		out: l => out.push(l), err: l => err.push(l),
	});
	const sent = fs.existsSync(log) ? fs.readFileSync(log, "utf8").split("\n").filter(Boolean) : [];
	const procs = fs.existsSync(pids) ? fs.readFileSync(pids, "utf8").trim().split(/\s+/).map(Number) : [];
	return { code, out: out.join("\n"), err: err.join("\n"), sent, prompts: sent.filter(l => l.includes('"type":"prompt"')), procs, dir };
}

describe("simul why against a fake omp", () => {
	test("no ready frame: exit 2 at the timeout, and the process tree is stopped", async () => {
		const r = await run("noready", { timeoutMs: 1500 });
		expect(r.code).toBe(2);
		expect(r.err).toContain("no ready frame");
		expect(r.procs.length).toBe(2);
		expect(r.procs.some(alive)).toBe(false);
	});
	test("JSON values before the ready frame do not interrupt /why", async () => {
		const r = await run("startup-output", { json: true });
		expect(r.code).toBe(0);
		expect(JSON.parse(r.out).status).toBe("applied");
		expect(r.procs.some(alive)).toBe(false);
	});
	test("omp ends before ready: exit 2", async () => {
		const r = await run("early-before-ready");
		expect(r.code).toBe(2);
		expect(r.err).toContain("omp ended early");
	});
	test("omp ends after ready: exit 2", async () => {
		const r = await run("early");
		expect(r.code).toBe(2);
		expect(r.err).toContain("omp ended early");
	});
	test("no why command: exit 1, the line, no prompt sent", async () => {
		const r = await run("nowhy");
		expect(r.code).toBe(1);
		expect(r.err).toBe(NOT_LOADED);
		expect(r.prompts).toEqual([]);
		expect(r.out).toBe("");
	});
	test("no why command with a Failed to load extension line: that line first, then the line", async () => {
		const r = await run("nowhy-err");
		expect(r.code).toBe(1);
		expect(r.err.split("\n")).toEqual(["Failed to load extension ~/.omp/agent/extensions/simul-spheres.ts: boom", NOT_LOADED]);
		expect(r.prompts).toEqual([]);
	});
	for (const [mode, state, code] of [["report-applied", "applied", 0], ["report-no_spheres file", "no spheres file", 0], ["report-failed", "failed", 1], ["report-pending", "pending", 1]] as const)
		test(`a report with the state ${state}: exit ${code}, the header line and the text`, async () => {
			const r = await run(mode);
			expect(r.code).toBe(code);
			const lines = r.out.split("\n");
			expect(lines[0]).toBe(`simul why: a new omp start in ${r.dir} (fake-omp 0.0.1); not a running session`);
			const report: WhyReport = {
				version: 2, status: state, state: state === "no spheres file" ? "not_configured" : state === "applied" ? "applied" : "unavailable",
				...(code === 1 ? { reason: "plan_failed" as const } : {}), warnings: [],
				start: { folder: r.dir, spheres: [], envSpheres: null }, attach: null, policy: null, session: { model: null, children: [] },
			};
			expect(lines.slice(1).join("\n")).toBe(whyText(report, tmp));
			expect(r.prompts.length).toBe(1);
			expect(JSON.parse(r.prompts[0]).message).toBe("/why --json");
			if (code === 1) expect(r.err).toContain("unavailable (plan_failed)");
		});
	test("a rejected prompt reports the RPC error instead of waiting for a prompt_result", async () => {
		const r = await run("prompt-error", { timeoutMs: 1500 });
		expect(r.code).toBe(2);
		expect(r.err).toContain('/why failed: "session stopped"');
		expect(r.out).toBe("");
		expect(r.procs.some(alive)).toBe(false);
	});
	test("a failed version probe cannot replace the version with an error or keep signal handlers", async () => {
		const counts = () => ["SIGINT", "SIGTERM", "exit"].map(name => process.listenerCount(name));
		const before = counts();
		const r = await run("version-error");
		expect(r.code).toBe(0);
		expect(r.out).toContain("(omp version unknown)");
		expect(r.out).not.toContain("could not load omp");
		expect(counts()).toEqual(before);
	});
	test("a failed model refresh stops before the prompt", async () => {
		const r = await run("failedmodels");
		expect(r.code).toBe(2);
		expect(r.err).toContain('get_available_models failed: "refresh failed"');
		expect(r.prompts).toEqual([]);
		expect(r.out).toBe("");
	});
	test("--json prints the report object only; --models goes to /why", async () => {
		const r = await run("report-applied", { json: true, models: true });
		expect(r.code).toBe(0);
		expect(JSON.parse(r.out).state).toBe("applied");
		expect(JSON.parse(r.prompts[0]).message).toBe("/why --json --models");
	});
	test("/why goes out only after omp answered get_available_models (its model refresh ended); with no answer, exit 2 at the timeout and no prompt", async () => {
		const r = await run("report-applied");
		const types = r.sent.filter(l => l.startsWith("{")).map(l => JSON.parse(l).type);
		expect(types.filter(t => t !== "negotiate_protocol")).toEqual(["get_available_commands", "get_available_models", "prompt"]);
		const stuck = await run("nomodels", { timeoutMs: 1500 });
		expect(stuck.code).toBe(2);
		expect(stuck.err).toContain("no response to get_available_models");
		expect(stuck.prompts).toEqual([]);
		expect(stuck.procs.some(alive)).toBe(false);
	});
	test("a prompt response and no prompt_result: exit 2 at the timeout, not the response as the end", async () => {
		const r = await run("noresult", { timeoutMs: 1500 });
		expect(r.code).toBe(2);
		expect(r.err).toContain("no prompt_result");
		expect(r.procs.some(alive)).toBe(false);
	});
	test("a prompt_result and no report: exit 2", async () => {
		const r = await run("noreport");
		expect(r.code).toBe(2);
		expect(r.err).toContain("no report came");
	});
	test("a report notify before /why was sent does not count", async () => {
		const r = await run("stale");
		expect(r.code).toBe(2);
		expect(r.err).toContain("no report came");
	});
	test("a file command named why is not this extension's: exit 1, no prompt sent", async () => {
		const r = await run("filewhy");
		expect(r.code).toBe(1);
		expect(r.err).toBe(NOT_LOADED);
		expect(r.prompts).toEqual([]);
	});
	test("another extension's why is not this extension's: exit 1, no prompt sent", async () => {
		const r = await run("otherwhy");
		expect(r.code).toBe(1);
		expect(r.err).toBe(NOT_LOADED);
		expect(r.prompts).toEqual([]);
	});
	test("a report whose fields do not hold what the text reads: exit 2, in text and in JSON", async () => {
		for (const json of [false, true]) {
			const r = await run("badattach", { json });
			expect(r.code).toBe(2);
			expect(r.err).toContain("not one valid report");
			expect(r.out).toBe("");
		}
	});
	test.each(["badbundle", "noverdict"])("a report without a bundle path or model verdict is incomplete: %s", async mode => {
		for (const json of [false, true]) {
			const r = await run(mode, { json });
			expect(r.code).toBe(2);
			expect(r.err).toContain("not one valid report");
			expect(r.out).toBe("");
		}
	});
	test("a notify that is not JSON: exit 2", async () => {
		const r = await run("badjson");
		expect(r.code).toBe(2);
		expect(r.err).toContain("not one valid report");
	});
	test("JSON of another version: exit 2", async () => {
		const r = await run("badversion");
		expect(r.code).toBe(2);
		expect(r.err).toContain("not one valid report");
	});
	test("two reports: exit 2", async () => {
		const r = await run("two");
		expect(r.code).toBe(2);
	});
	test("a /why that went to a model (agentInvoked): exit 2", async () => {
		const r = await run("agent");
		expect(r.code).toBe(2);
		expect(r.err).toContain("did not complete as a local command");
	});
	test("the launch: --no-session --no-lsp, in DIR, without the terminal's variables, with every other one", async () => {
		const r = await run("report-applied", { env: { TERN_PANE: "p1", SIMUL_SPHERES: "none", KEEP_ME: "yes" } });
		expect(r.sent[0]).toBe(`argv ["--mode","rpc","--no-session","--no-lsp"] cwd ${r.dir} env {"TERN_PANE":null,"SIMUL_SPHERES":"none","KEEP_ME":"yes"}`);
	});
	test("launchEnv removes only the terminal's variables", () => {
		expect(launchEnv({ TERM_PROGRAM: "x", TERN_PANE_SOCKET: "x", KITTY_WINDOW_ID: "1", TMUX: "x", TMUX_PANE: "x", HERDR_ENV: "1", COLORTERM: "x", TERM: "xterm", PATH: "/bin", SIMUL_SPHERES: "none", PI_CODING_AGENT_DIR: "/a", TERMINAL_EMULATOR: "y" })).toEqual({ TERM: "xterm", PATH: "/bin", SIMUL_SPHERES: "none", PI_CODING_AGENT_DIR: "/a", TERMINAL_EMULATOR: "y" });
	});
});

describe("bin/simul why: arguments", () => {
	const cli = (args: string[], env: Record<string, string> = {}) => {
		const p = Bun.spawnSync([BIN, "why", ...args], { cwd: tmp, env: { ...process.env, ...env }, stdout: "pipe", stderr: "pipe" });
		return { code: p.exitCode, out: p.stdout.toString(), err: p.stderr.toString() };
	};
	test("usage errors exit 2", () => {
		expect(cli(["--timeout", "0"]).code).toBe(2);
		expect(cli(["--timeout"]).code).toBe(2);
		expect(cli(["--bogus"]).code).toBe(2);
		expect(cli(["--omp", FAKE, ""], { FAKE_MODE: "report-applied" }).code).toBe(2);
		expect(cli(["a", "b"]).code).toBe(2);
		expect(cli(["--omp", path.join(tmp, "no-such-omp")]).err).toContain("no omp file");
		expect(cli(["--omp", FAKE, path.join(tmp, "no-such-dir")], { FAKE_MODE: "report-applied" }).code).toBe(2);
	});
	test("DIR, --json, --omp and --timeout reach the command", () => {
		const dir = path.join(tmp, "argdir");
		fs.mkdirSync(dir, { recursive: true });
		const r = cli(["--json", "--omp", FAKE, "--timeout", "5", dir], { FAKE_MODE: "report-applied" });
		expect(r.code).toBe(0);
		expect(JSON.parse(r.out).start.folder).toBe(dir);
	});
	test("no DIR: the current folder", () => {
		const r = cli(["--json", "--omp", FAKE], { FAKE_MODE: "report-applied" });
		expect(JSON.parse(r.out).start.folder).toBe(tmp);
	});
	test("--help gives one example for each need", () => {
		const p = Bun.spawnSync([BIN, "--help"], { stdout: "pipe" });
		const help = p.stdout.toString();
		expect(help).toContain("simul why ~/@dev/zotio");
		expect(help).toContain("SIMUL_SPHERES=none simul why ");
	});
	test("no why command: exit 1 from the binary too", () => {
		expect(cli(["--omp", FAKE], { FAKE_MODE: "nowhy" }).code).toBe(1);
	});
});

describe("the text of a role the block leaves with no model", () => {
	test("a blocked advisor: the JSON keeps the value, the text says no advisor runs", () => {
		const report = {
			version: 2, status: "applied", state: "applied", warnings: [], start: { folder: "/w", spheres: [], envSpheres: null },
			attach: { bundles: [], remove: [], settings: [], writes: [], warnings: [] },
			policy: { modelPolicy: true, broken: null, allow: { start: [], now: [] }, deny: { start: [], now: [] }, restricted: [], denyInForce: [], touches: [], writes: [{ setting: "modelRoles", key: "advisor", before: "openai/luna", now: NO_MODEL }, { setting: "modelRoles", key: "default", before: "openai/luna", now: "anthropic/haiku" }] },
			session: { model: null, children: [] },
		} as unknown as WhyReport;
		const text = whyText(report, "/h");
		expect(text).toContain(`modelRoles.advisor: "openai/luna" → "${NO_MODEL}" (no model: no advisor runs)`);
		expect(text).toContain('modelRoles.default: "openai/luna" → "anthropic/haiku"\n');
	});
});

describe("the RPC helper stops the process tree", () => {
	const pidsOf = (file: string) => (fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split(/\s+/).map(Number) : []);
	for (const miss of ["first", "every"]) test(`RPC ends when ps misses the child ${miss === "first" ? "once" : "each time"}`, async () => {
		const dir = path.join(tmp, `missed-root-${miss}`);
		fs.mkdirSync(dir);
		fs.writeFileSync(path.join(dir, "ps"), `#!/bin/sh
if [ "${miss}" = every ] || [ ! -f missed ]; then
	: > missed
	exit 1
fi
exec /bin/ps "$@"
`, { mode: 0o755 });
		fs.writeFileSync(path.join(dir, "omp"), `#!/bin/bash
trap 'echo stopped >&2; exit 0' TERM
echo '{"type":"ready"}'
while :; do
	read -r -t 10 line || { [ "$?" -eq 1 ] || exit 2; break; }
done
echo eof >&2
`, { mode: 0o755 });
		const script = `import { rpcSession } from ${JSON.stringify(path.join(import.meta.dir, "..", "src", "rpc.ts"))};
const counts = () => ["SIGINT", "SIGTERM", "exit"].map(name => process.listenerCount(name));
const before = counts();
const result = await rpcSession({ omp: "./omp", cwd: process.cwd(), env: {}, commands: [], done: s => s.frames.some(f => f.type === "ready"), timeoutMs: 3000 });
console.log(JSON.stringify({ ...result, leaks: counts().some((n, i) => n !== before[i]) }));`;
		const run = Bun.spawnSync([process.execPath, "-e", script], {
			cwd: dir, env: { PATH: `${dir}:/bin:/usr/bin`, HOME: dir }, timeout: 12_000, killSignal: "SIGKILL",
		});
		expect(run.exitCode).toBe(0);
		expect(JSON.parse(run.stdout.toString())).toMatchObject({ ready: true, stderr: miss === "first" ? "stopped\n" : "eof\n", exit: 0, leaks: false });
	}, 15_000);
	for (const [signal, code] of [["INT", 130], ["TERM", 143]] as const) test(`on SIG${signal} during a stalled first ps`, () => {
		const dir = path.join(tmp, `stalled-${signal}`);
		fs.mkdirSync(dir);
		expect(spawnSync("mkfifo", ["ready"], { cwd: dir }).status).toBe(0);
		fs.writeFileSync(path.join(dir, "omp"), `#!/bin/sh
echo $$ > child
echo ready > ready
exec sleep 10
`, { mode: 0o755 });
		// The FIFO ensures both children exist before ps signals the driver.
		fs.writeFileSync(path.join(dir, "ps"), `#!/bin/sh
if [ ! -f lookup ]; then
	read -r line < ready || exit 1
	echo $$ > lookup
	kill -${signal} "$PPID"
fi
exec sleep 10
`, { mode: 0o755 });
		const script = `import { rpcSession } from ${JSON.stringify(path.join(import.meta.dir, "..", "src", "rpc.ts"))};
await rpcSession({ omp: "./omp", cwd: process.cwd(), env: process.env, commands: [], done: () => false });`;
		// A blocked synchronous lookup cannot meet this deadline, even on its first pass.
		const run = Bun.spawnSync([process.execPath, "-e", script], {
			cwd: dir, env: { PATH: `${dir}:/bin:/usr/bin`, HOME: dir }, timeout: 1700, killSignal: "SIGKILL",
		});
		expect(run.exitCode).toBe(code);
		for (const file of ["lookup", "child"]) {
			const [pid] = pidsOf(path.join(dir, file));
			expect(pid).toBeGreaterThan(1);
			const state = spawnSync("/bin/ps", ["-p", String(pid), "-o", "state="], { encoding: "utf8" }).stdout;
			expect(state.trim().split(/\s+/).filter(s => s && !s.startsWith("Z"))).toEqual([]);
		}
	});
	test("on SIGTERM when neither ps snapshot sees the RPC child", () => {
		const dir = path.join(tmp, "missed-signal");
		fs.mkdirSync(dir);
		fs.writeFileSync(path.join(dir, "ps"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
		fs.writeFileSync(path.join(dir, "omp"), `#!/bin/sh
echo $$ > child
echo '{"type":"ready"}'
exec sleep 10
`, { mode: 0o755 });
		const script = `import { rpcSession } from ${JSON.stringify(path.join(import.meta.dir, "..", "src", "rpc.ts"))};
await rpcSession({ omp: "./omp", cwd: process.cwd(), env: process.env, commands: [], done: s => {
	if (s.frames.some(f => f.type === "ready")) process.kill(process.pid, "SIGTERM");
	return false;
} });`;
		const run = Bun.spawnSync([process.execPath, "-e", script], {
			cwd: dir, env: { PATH: `${dir}:/bin:/usr/bin`, HOME: dir }, timeout: 8000, killSignal: "SIGKILL",
		});
		expect(run.exitCode).toBe(143);
		const [pid] = pidsOf(path.join(dir, "child"));
		expect(pid).toBeGreaterThan(1);
		const state = spawnSync("/bin/ps", ["-p", String(pid), "-o", "state="], { encoding: "utf8" }).stdout;
		expect(state.trim().split(/\s+/).filter(s => s && !s.startsWith("Z"))).toEqual([]);
	}, 10_000);
	test("on a throw", async () => {
		const pids = path.join(tmp, "throw.pids");
		const p = rpcSession({
			omp: FAKE, cwd: tmp, env: { ...process.env, FAKE_MODE: "noresult", FAKE_PIDS: pids } as Record<string, string>,
			commands: [{ id: "cmds", type: "get_available_commands" }],
			stages: [{ after: s => { if (s.responses.cmds) throw new Error("boom"); return false; }, commands: [] }],
			timeoutMs: 10_000,
		});
		await expect(p).rejects.toThrow("boom");
		expect(pidsOf(pids).length).toBe(2);
		expect(pidsOf(pids).some(alive)).toBe(false);
	});
	test("on SIGTERM of the script", async () => {
		const pids = path.join(tmp, "sig.pids");
		const script = path.join(tmp, "sig.ts");
		const children = Promise.withResolvers<void>();
		const watcher = fs.watch(tmp, (_, file) => {
			if (file === path.basename(pids) && pidsOf(pids).length === 2) children.resolve();
		});
		fs.writeFileSync(script, `import { rpcSession } from ${JSON.stringify(path.join(import.meta.dir, "..", "src", "rpc.ts"))};
const running = rpcSession({ omp: ${JSON.stringify(FAKE)}, cwd: ${JSON.stringify(tmp)}, env: { ...process.env, FAKE_MODE: "noready", FAKE_PIDS: ${JSON.stringify(pids)} }, commands: [], done: () => false, timeoutMs: 4000 });
console.log("watching");
await running;
`);
		const p = Bun.spawn(["bun", script], { stdout: "pipe", stderr: "ignore" });
		try {
			// rpcSession installs its signal handler before it yields to the event loop.
			const { value } = await p.stdout.getReader().read();
			expect(new TextDecoder().decode(value).trim()).toBe("watching");
			await Promise.race([children.promise, p.exited]);
			const ids = pidsOf(pids);
			expect(ids.length).toBe(2);
			p.kill("SIGTERM");
			expect(await p.exited).toBe(143);
			const state = spawnSync("/bin/ps", ["-p", ids.join(","), "-o", "state="], { encoding: "utf8" }).stdout;
			expect(state.trim().split(/\s+/).filter(s => s && !s.startsWith("Z"))).toEqual([]);
		} finally {
			watcher.close();
			if (p.exitCode === null && p.signalCode === null) p.kill("SIGTERM");
			await p.exited;
		}
	});
});
