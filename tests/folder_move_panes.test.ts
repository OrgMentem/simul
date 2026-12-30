import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";

const tool = fileURLToPath(new URL("../tools/folder-move-panes.ts", import.meta.url));
const command = fileURLToPath(new URL("./helpers/move_resume_command.luau", import.meta.url));

// Each call starts the tool as a new Bun process, as the host does. That
// start is nearly all of the run time, so each scenario is its own test with
// its own state folder: one slow machine cannot push all calls past one limit.
type Run = (args: string[], contents?: object) => any;
async function withPanes(body: (root: string, dir: string, run: Run) => void | Promise<void>) {
	const root = fs.mkdtempSync("/tmp/simul-move-panes-");
	const dir = path.join(root, "journal-override");
	const env = { ...process.env, SIMUL_MOVES_DIR: dir, XDG_STATE_HOME: root };
	const run: Run = (args, contents) => {
		const result = Bun.spawnSync([process.execPath, tool, ...args], {
			env, stdin: contents ? Buffer.from(JSON.stringify(contents)) : null,
		});
		expect(result.stderr.toString()).toBe("");
		expect(result.exitCode).toBe(0);
		return JSON.parse(result.stdout.toString());
	};
	try { await body(root, dir, run); } finally { fs.rmSync(root, { force: true, recursive: true }); }
}

const first = { id: "one", revision: 1, checkpoint_token: "a", phase: "stopping", agents: [{ pane: 4, stop: "planned" }] };
const second = { ...first, revision: 2, checkpoint_token: "b", phase: "moving", agents: [{ pane: 4, stop: "stopped" }] };
const proof = { pane: 4, owner: "window", pid: 127, started: 42,
	session: "session-1", file: "/tmp/omp/sessions/session.jsonl" };
const intent = { ...first, id: "receipt", agents: [{ ...proof, stop: "intent" }] };
const checking = { ...intent, phase: "resuming", revision: 3, checkpoint_token: "resume-check",
	from: "/old", to: "/new", dispatched: true, disk: { outcome: "success" },
	agents: [{ ...proof, stop: "stopped", resume: "checking" }] };
const moved = { version: 1, exec_id: "receipt", id: "plan", from: "/old", to: "/new", outcome: "success", steps: [], done: ["omp"], failed: [] };

test("pane records refuse stale owners and stay until a finished move retires", () => withPanes((root, dir, run) => {
	expect(run(["discover"])).toEqual({ record: null });
	run(["checkpoint", "one", "1"], first);
	expect(run(["discover"])).toEqual({ record: first });
	expect(run(["checkpoint", "two", "1"], { ...first, id: "two" })).toEqual({ stale: true });
	run(["checkpoint", "one", "2"], second);
	expect(run(["checkpoint", "one", "2"], second)).toEqual({});
	expect(run(["checkpoint", "one", "2"], { ...second, checkpoint_token: "old-owner" })).toEqual({ stale: true });
	expect(run(["checkpoint", "one", "1"], first)).toEqual({ stale: true });
	expect(run(["retire", "one", "2"])).toEqual({ stale: true });
	fs.writeFileSync(path.join(dir, ".panes-crash.tmp"), "uncommitted partial JSON");
	expect(run(["discover"])).toEqual({ record: second });
	expect(fs.statSync(path.join(dir, "one.panes")).mode & 0o777).toBe(0o600);
	const parked = { ...second, revision: 3, checkpoint_token: "c", phase: "rollback-blocked",
		agents: [{ pane: 4, stop: "stopped", resume: "done" }], disk: { rollback: { path: "/work/links/skills" } } };
	run(["checkpoint", "one", "3"], parked);
	expect(run(["retire", "one", "3"])).toEqual({ stale: true });
	expect(run(["discover"])).toEqual({ record: parked });
	const held = { ...second, revision: 4, checkpoint_token: "d", phase: "resume-blocked",
		disk: { resume: { state: "blocked", reasons: [{ id: "release:watcher", why: "Still held" }] } } };
	run(["checkpoint", "one", "4"], held);
	expect(run(["discover"])).toEqual({ record: held });
	expect(run(["retire", "one", "4"])).toEqual({ stale: true });
	run(["checkpoint", "one", "5"], { ...parked, revision: 5, checkpoint_token: "e", phase: "resuming", finishing: true });
	run(["retire", "one", "5"]);
	expect(run(["discover"])).toEqual({ record: null });
	expect(run(["checkpoint", "one", "1"], first)).toEqual({ stale: true });
	expect(run(["retire", "one", "5"])).toEqual({});
	// The archived receipt cannot block a different move in the same journal.
	run(["checkpoint", "receipt", "1"], intent);
	expect(run(["discover"])).toEqual({ record: intent });
}));

test("resume checks the sheet paths against the physical plan and journal", () => withPanes((root, dir, run) => {
	const parent = path.join(root, "parent"), alias = path.join(root, "alias");
	fs.mkdirSync(parent);
	fs.symlinkSync(parent, alias);
	const from = path.join(fs.realpathSync(parent), "old"), to = path.join(fs.realpathSync(parent), "new");
	fs.mkdirSync(to);
	const plan = { id: moved.id, from, to }, journal = path.join(dir, "receipt.json");
	const record = { ...checking, revision: 1, plan, from: path.join(alias, "old"), to: path.join(alias, "new") };
	run(["checkpoint", "receipt", "1"], record);
	const claim = () => run(["claim-resume", "receipt"], { ...proof, revision: 1, resume_token: "owner" });
	fs.writeFileSync(journal, JSON.stringify({ ...moved, from, to: `${to}-other` }));
	expect(claim()).toEqual({ stale: true });
	fs.writeFileSync(journal, JSON.stringify({ ...moved, from, to }));
	fs.unlinkSync(alias);
	fs.symlinkSync(root, alias);
	expect(claim()).toEqual({ stale: true });
	fs.unlinkSync(alias);
	fs.symlinkSync(parent, alias);
	expect(claim().revision).toBe(2);
}));

test("pane claims survive handoff without starting the agent twice", () => withPanes(async (root, dir, run) => {
	run(["checkpoint", "receipt", "1"], intent);
	expect(run(["verified-stop", "receipt"], { ...proof, pid: 128 })).toEqual({ stale: true });
	expect(run(["verified-stop", "receipt"], proof)).toEqual({ revision: 2 });
	expect(run(["verified-stop", "receipt"], proof)).toEqual({ revision: 2 });
	const staleWrite = { ...intent, revision: 2, checkpoint_token: "stale-view" };
	expect(run(["checkpoint", "receipt", "2"], staleWrite)).toEqual({ stale: true });
	expect(run(["discover"])).toEqual({ record: { ...intent, revision: 2, agents: [{ ...proof, stop: "stopped" }] } });
	run(["checkpoint", "receipt", "3"], checking);
	const claim = (revision: number, token: string, reclaim?: { token: string; pane: number }) =>
		run(["claim-resume", "receipt"], { ...proof, revision, resume_token: token, reclaim });
	expect(claim(2, "old")).toEqual({ stale: true });
	// A new hold or a changed outcome between the window's check and the native claim cannot start a pane.
	const journal = path.join(dir, "receipt.json");
	for (const changed of [{ ...moved, steps: ["release:watcher"] }, { ...moved, to: "/elsewhere" }]) {
		fs.writeFileSync(journal, JSON.stringify(changed));
		expect(claim(3, "old")).toEqual({ stale: true });
		expect(run(["discover"]).record.agents[0].resume).toBe("checking");
	}
	fs.writeFileSync(journal, JSON.stringify(moved));
	// The first window dies before its claim reply. A successor can replace
	// the unspent claim, but no delayed first split can then start the agent.
	const firstGate = claim(3, "first-owner").record.gate;
	const next = claim(4, "next-owner");
	expect(next.revision).toBe(5);
	const file = path.join(root, "calls"), agent = path.join(root, "fixture omp");
	fs.writeFileSync(agent, `#!/bin/sh\nprintf '%s\\n' "$*" >> '${file}'\n`, { mode: 0o700 });
	const info = fs.statSync(root);
	const pane = (gate: string[]) => {
		const gen = Bun.spawnSync(["luau", command, "-a", fs.realpathSync(root), `${info.dev}:${info.ino}`, agent, proof.file, ...gate]);
		expect(gen.exitCode).toBe(0);
		return gen.stdout.toString().trim();
	};
	// Tern starts the command in the pane, not in the host's environment.
	const paneEnv = { HOME: root, PATH: "/usr/bin:/bin", TERN_PANE: "33", TERN_WINDOW_KEY: "7" };
	const split = (text: string) => Bun.spawnSync(["/bin/sh", "-c", text], { cwd: root, env: paneEnv }).exitCode;
	const launch = pane(next.record.gate);
	expect(split(pane(firstGate))).not.toBe(0);
	fs.writeFileSync(journal, JSON.stringify({ ...moved, steps: ["release:watcher"] }));
	expect(split(launch)).not.toBe(0);
	expect(fs.existsSync(file)).toBe(false);
	fs.writeFileSync(journal, JSON.stringify(moved));
	const starter = Bun.spawn(["/bin/sh", "-ec", '"$@" >/dev/null; printf committed; read line',
		"sh", ...next.record.gate], { cwd: root, env: paneEnv, stdin: "pipe", stdout: "pipe" });
	const previous = { token: "next-owner", pane: 33 };
	try {
		const ready = await starter.stdout.getReader().read();
		expect(Buffer.from(ready.value ?? []).toString()).toBe("committed");
		expect(run(["discover"]).record.agents[0]).toMatchObject({
			resume: "consumed", replacement: 33, resume_window: "7", resume_starter: { pid: starter.pid },
		});
		expect(claim(6, "still-live", previous)).toEqual({ stale: true, record: { waiting: true } });
		expect(fs.existsSync(file)).toBe(false);
	} finally {
		if (starter.exitCode === null) starter.kill();
		await starter.exited;
	}
	expect(claim(6, "unproved")).toEqual({ stale: true });
	expect(claim(6, "wrong-pane", { ...previous, pane: 34 })).toEqual({ stale: true });
	expect(claim(6, "wrong-token", { ...previous, token: "first-owner" })).toEqual({ stale: true });
	fs.writeFileSync(journal, JSON.stringify({ ...moved, steps: ["release:watcher"] }));
	expect(claim(6, "held", previous)).toEqual({ stale: true });
	fs.writeFileSync(journal, JSON.stringify(moved));
	const replacement = claim(6, "replacement", previous);
	expect(replacement.revision).toBe(7);
	const recovered = pane(replacement.record.gate);
	expect(split(launch)).not.toBe(0);
	expect(split(recovered)).toBe(0);
	expect(split(recovered)).not.toBe(0);
	expect(fs.readFileSync(file, "utf8")).toBe(`--resume ${proof.file}\n`);
	expect(run(["discover"]).record.agents[0]).toMatchObject({ resume: "consumed", replacement: 33, resume_token: "replacement" });
	expect(claim(8, "excess", { pane: 33, token: "replacement" })).toEqual({ stale: true });
	expect(run(["verified-resume", "receipt"], { ...proof, revision: 7, resume_token: "next-owner", resume: "failed", why: "old owner" })).toEqual({ stale: true });
	expect(run(["verified-resume", "receipt"], { ...proof, revision: 7, resume_token: "replacement", resume: "done" })).toEqual({ revision: 9 });
	const complete = run(["discover"]).record;
	run(["checkpoint", "receipt", "10"], { ...complete, revision: 10, checkpoint_token: "finished", finishing: true });
	run(["retire", "receipt", "10"]);
	expect(split(recovered)).not.toBe(0);
	const flags = ["--restore", "--resume", "--fork"];
	const latest = "/tmp/omp/sessions/new session.jsonl";
	for (const flag of flags) expect(split(`${recovered} ${flag} '${latest}'`)).toBe(0);
	expect(split(`${recovered} --debug extra`)).not.toBe(0);
	expect(fs.readFileSync(file, "utf8").trim().split("\n")).toEqual([
		`--resume ${proof.file}`, ...flags.map(flag => `${flag} ${latest}`),
	]);
}));

// A second unconfirmed exit must not keep the move active. Only a new
// request can reopen the archived receipt, and it names just that pane.
test("only a new request for that pane reopens a deferred resume", () => withPanes((root, dir, run) => {
	const deferred = { ...checking, id: "deferred", generation: "deferred-preview", controller: "Simul", revision: 1,
		agents: [{ ...proof, stop: "stopped", resume: "intent", resume_reclaimed: true, resume_token: "not-started" }],
		failed: [] };
	const deferredJournal = path.join(dir, "deferred.json");
	const savedMove = { ...moved, exec_id: "deferred" };
	run(["checkpoint", "deferred", "1"], deferred);
	fs.writeFileSync(deferredJournal, JSON.stringify(savedMove));
	const reason = "The replacement pane exited before Tern could confirm the session.";
	expect(run(["verified-resume", "deferred"], { ...proof, revision: 1, resume_token: "not-started", resume: "deferred", why: reason })).toEqual({ revision: 2 });
	const parkedAgent = run(["discover"]).record;
	run(["checkpoint", "deferred", "3"], { ...parkedAgent, revision: 3, finishing: true,
		failed: [{ id: "agent:4", kind: "resume", why: reason }] });
	run(["retire", "deferred", "3"]);
	expect(run(["discover"])).toEqual({ record: null });
	const retry = (token: string, pane = 4, controller = "Simul", generation = deferred.generation) =>
		run(["retry-resume", "deferred"], { token, pane, controller, generation }).record;
	expect(retry("wrong-controller", 4, "Spheres").refused).toBeTruthy();
	expect(retry("wrong-pane", 5).refused).toBeTruthy();
	expect(retry("wrong-preview", 4, "Simul", "old-preview").refused).toBeTruthy();
	fs.writeFileSync(deferredJournal, JSON.stringify({ ...savedMove, steps: ["release:watcher"] }));
	expect(retry("held").refused).toBeTruthy();
	expect(run(["discover"])).toEqual({ record: null });
	fs.writeFileSync(deferredJournal, JSON.stringify(savedMove));
	const checkingAgain = retry("check-again");
	expect(checkingAgain).toMatchObject({ phase: "resuming", revision: 4, failed: [], resume_request: { token: "check-again", pane: 4 } });
	expect(checkingAgain.agents[0].resume).toBe("checking");
	expect(retry("check-again")).toEqual(checkingAgain);
	expect(run(["verified-resume", "deferred"], { ...proof, revision: 4, resume: "done" })).toEqual({ revision: 5 });
	const settledAgain = run(["discover"]).record;
	run(["checkpoint", "deferred", "6"], { ...settledAgain, revision: 6, finishing: true });
	run(["retire", "deferred", "6"]);
	expect(run(["discover"])).toEqual({ record: null });
	expect(retry("check-again")).toEqual({ done: true });
	expect(retry("later").refused).toBeTruthy();
	expect(fs.readFileSync(deferredJournal, "utf8")).toBe(JSON.stringify(savedMove));
}));
