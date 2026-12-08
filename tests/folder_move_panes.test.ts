import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";

const tool = fileURLToPath(new URL("../tools/folder-move-panes.ts", import.meta.url));

test("the host can discover a pending pane record, and stale writes cannot replace or reopen it", () => {
	const root = fs.mkdtempSync("/tmp/simul-move-panes-");
	const dir = path.join(root, "journal-override");
	const env = { ...process.env, SIMUL_MOVES_DIR: dir, XDG_STATE_HOME: root };
	const run = (args: string[], contents?: object) => {
		const result = Bun.spawnSync([process.execPath, tool, ...args], {
			env, stdin: contents ? Buffer.from(JSON.stringify(contents)) : null,
		});
		expect(result.stderr.toString()).toBe("");
		expect(result.exitCode).toBe(0);
		return JSON.parse(result.stdout.toString());
	};
	const first = { id: "one", revision: 1, checkpoint_token: "a", phase: "stopping", agents: [{ pane: 4, stop: "planned" }] };
	const second = { ...first, revision: 2, checkpoint_token: "b", phase: "moving", agents: [{ pane: 4, stop: "stopped" }] };
	try {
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

		const proof = { pane: 4, owner: "window", pid: 127, started: 42,
			session: "session-1", file: "/tmp/omp/sessions/session.jsonl" };
		const intent = { ...first, id: "receipt", agents: [{ ...proof, stop: "intent" }] };
		run(["checkpoint", "receipt", "1"], intent);
		expect(run(["verified-stop", "receipt"], { ...proof, pid: 128 })).toEqual({ stale: true });
		expect(run(["verified-stop", "receipt"], proof)).toEqual({ revision: 2 });
		expect(run(["verified-stop", "receipt"], proof)).toEqual({ revision: 2 });
		const staleWrite = { ...intent, revision: 2, checkpoint_token: "stale-view" };
		expect(run(["checkpoint", "receipt", "2"], staleWrite)).toEqual({ stale: true });
		expect(run(["discover"])).toEqual({ record: { ...intent, revision: 2, agents: [{ ...proof, stop: "stopped" }] } });
		const checking = { ...intent, phase: "resuming", revision: 3, checkpoint_token: "resume-check",
			from: "/old", to: "/new", dispatched: true, disk: { outcome: "success" },
			agents: [{ ...proof, stop: "stopped", resume: "checking" }] };
		run(["checkpoint", "receipt", "3"], checking);
		expect(run(["claim-resume", "receipt"], { ...proof, revision: 2 })).toEqual({ stale: true });
		// A new hold or a changed outcome between the window's check and the native claim cannot start a pane.
		const journal = path.join(dir, "receipt.json");
		const moved = { version: 1, exec_id: "receipt", id: "plan", from: "/old", to: "/new", outcome: "success", steps: [], done: ["omp"], failed: [] };
		for (const changed of [{ ...moved, steps: ["release:watcher"] }, { ...moved, to: "/elsewhere" }]) {
			fs.writeFileSync(journal, JSON.stringify(changed));
			expect(run(["claim-resume", "receipt"], { ...proof, revision: 3 })).toEqual({ stale: true });
			expect(run(["discover"]).record.agents[0].resume).toBe("checking");
		}
		fs.writeFileSync(journal, JSON.stringify(moved));
		expect(run(["claim-resume", "receipt"], { ...proof, revision: 3 })).toEqual({ revision: 4 });
		expect(run(["claim-resume", "receipt"], { ...proof, revision: 4 })).toEqual({ stale: true });
		expect(run(["verified-resume", "receipt"], { ...proof, revision: 3, resume: "failed", why: "old owner" })).toEqual({ stale: true });
		expect(run(["verified-resume", "receipt"], { ...proof, revision: 4, resume: "done" })).toEqual({ revision: 5 });
		expect(run(["discover"]).record.agents[0].resume).toBe("done");
	} finally { fs.rmSync(root, { force: true, recursive: true }); }
});
