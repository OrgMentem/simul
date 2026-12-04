#!/usr/bin/env bun
// Lab safety (brief 3B2a, work item 1): a run stops only the processes that it started.
//   bun probes/safety.ts
// A sentinel omp in RPC mode runs in the lab, started by this script and by no run: a name pattern
// (`pkill -f "omp --mode rpc"`) would match it. Then, for `rpc()` (probes/lab.ts) and for `doctor`, a run
// starts with SIMUL_SPHERES_PID_LOG set, gets SIGTERM while its omp runs, and must leave every process it
// recorded gone and the sentinel alive. Last, the sentinel is stopped by its process id. No model call.
import * as fs from "node:fs";
import * as path from "node:path";
import { makeLab, ompEnv, ROOT, rpc } from "./lab.ts";

const REPO = path.resolve(import.meta.dir, "..");

if (process.argv[2] === "--run-rpc") {
	// The run under test: one rpc() that waits until it is stopped.
	const lab = makeLab("safety-run", { extension: false });
	await rpc(lab, lab.home, [{ id: "state", type: "get_state" }], { until: () => false, timeoutMs: 120_000 });
	process.exit(0);
}

type Row = { command: string; start: string };
function ps(): Map<number, Row> {
	const r = Bun.spawnSync(["ps", "-A", "-o", "pid=,lstart=,command="], { stdout: "pipe" });
	const out = new Map<number, Row>();
	// lstart is five words: "Fri Nov 13 10:00:00 2026".
	for (const line of r.stdout.toString().split("\n")) {
		const m = /^\s*(\d+)\s+(\S+\s+\S+\s+\S+\s+\S+\s+\S+)\s+(.*)$/.exec(line);
		if (m) out.set(Number(m[1]), { start: m[2], command: m[3] });
	}
	return out;
}

const failures: string[] = [];
function check(name: string, ok: boolean, detail: string): void {
	console.log(`- ${ok ? "PASS" : "FAIL"} ${name}: ${detail}`);
	if (!ok) failures.push(name);
}

const lab = makeLab("safety", { extension: false });
const sentinel = Bun.spawn(["omp", "--mode", "rpc", "--no-session"], { cwd: lab.home, env: ompEnv(lab), stdin: "pipe", stdout: "ignore", stderr: "ignore" });
const sentinelStart = async () => {
	for (let i = 0; i < 100; i++) {
		const row = ps().get(sentinel.pid);
		if (row) return row;
		await Bun.sleep(100);
	}
	return undefined;
};

/** Start a run, wait until it has recorded `want` processes, SIGTERM it, and check what it leaves. */
async function scenario(label: string, argv: string[], want: number, sentinelRow: Row): Promise<void> {
	const log = path.join(ROOT, `safety-${label}.pids.jsonl`);
	fs.rmSync(log, { force: true });
	const run = Bun.spawn(argv, { cwd: REPO, env: { ...process.env, SIMUL_SPHERES_PID_LOG: log }, stdout: "pipe", stderr: "pipe" });
	const recs = () => (fs.existsSync(log) ? fs.readFileSync(log, "utf8").split("\n").filter(Boolean).map(l => JSON.parse(l) as { pid: number; start: string; root: number }) : []);
	const until = Date.now() + 60_000;
	// Signal as soon as the run has recorded `want` processes and its omp runs: a doctor launch ends in about 1 s.
	const ompLive = () => {
		const t = ps();
		return recs().some(r => t.get(r.pid)?.start === r.start && /\bomp\b/.test(t.get(r.pid)!.command));
	};
	while ((recs().length < want || !ompLive()) && Date.now() < until) await Bun.sleep(50);
	const before = recs();
	const table = ps();
	const live = before.filter(r => table.get(r.pid)?.start === r.start);
	run.kill("SIGTERM");
	const code = await run.exited;
	const after = ps();
	const left = recs().filter(r => after.get(r.pid)?.start === r.start);
	console.log(`\n## ${label}`);
	check(`${label}: the run recorded its processes`, before.length >= want && live.some(r => /\bomp\b/.test(table.get(r.pid)?.command ?? "")), `${before.length} recorded: ${before.map(r => `${r.pid} ${(table.get(r.pid)?.command ?? "(ended)").slice(0, 60)}`).join(" | ")}`);
	check(`${label}: the script ends on SIGTERM`, code === 143, `exit ${code}`);
	check(`${label}: every recorded process is gone`, left.length === 0, left.length ? `still running: ${left.map(r => `${r.pid} ${after.get(r.pid)?.command}`).join(" | ")}` : `${recs().length} recorded, none running`);
	check(`${label}: the sentinel is alive`, after.get(sentinel.pid)?.start === sentinelRow.start, `${sentinel.pid} ${after.get(sentinel.pid)?.command ?? "(gone)"}`);
}

try {
	const row = await sentinelStart();
	if (!row) throw new Error("the sentinel did not start");
	console.log(`# lab safety (${new Date().toISOString()})\n- sentinel ${sentinel.pid}: ${row.command}`);
	check("the sentinel is an omp in RPC mode, as a name pattern would match it", /omp.*--mode rpc/.test(row.command), row.command);
	await scenario("rpc", ["bun", path.join(import.meta.dir, "safety.ts"), "--run-rpc"], 1, row);
	await scenario("doctor", ["bun", path.join(REPO, "..", "bin", "simul"), "doctor", "--timeout", "60"], 4, row);
} finally {
	sentinel.kill("SIGTERM");
	await sentinel.exited;
}
console.log(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
process.exit(failures.length ? 1 : 0);
