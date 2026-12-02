#!/usr/bin/env bun
// Brief 4B1 probes: `simul why [DIR]` outside a session, every run with the lab environment under
// /tmp/simul-spheres-probe (ompEnv): the command never sees ~/.omp. No prompt to a model: every check of that
// reads the observer's provider-request records. After each probe, no process that the command recorded
// (SIMUL_SPHERES_PID_LOG) is left. Each check is printed PASS or FAIL; the script exits 1 on any failure.
//   bun probes/why-cli.ts [same none nosphere nofile noext timeout]     (none given: all)
import * as fs from "node:fs";
import * as path from "node:path";
import { stop, track } from "../src/procs.ts";
import { NOT_LOADED } from "../src/why-cli.ts";
import { type WhyReport, whyText } from "../src/why.ts";
import { type Lab, lines, makeLab, ompEnv, reset, ROOT, rpc, write } from "./lab.ts";

const REPO = path.resolve(import.meta.dir, "..");
const BIN = path.join(REPO, "..", "bin", "simul");
const ALLOWED = "openai-codex/gpt-6-luna";
const STRICT = "anthropic/claude-haiku-4-5";
const only = process.argv.slice(2);
const failures: string[] = [];
type Rec = Record<string, any>;
const check = (key: string, name: string, ok: boolean, detail: string) => {
	console.log(`- ${ok ? "PASS" : "FAIL"} ${name}: ${detail.replaceAll(ROOT, "$P")}`);
	if (!ok) failures.push(`${key}: ${name}`);
};
const config = { modelRoles: { default: ALLOWED, task: STRICT }, retry: { fallbackChains: { default: [STRICT], task: [] } } };
const lab = makeLab("why-cli", { config });
const H = lab.home;
const WORK = `${H}/@work/proj`, LOOSE = `${H}/loose`;
for (const d of [WORK, LOOSE]) write(`${d}/README.md`, "x\n");
const SPHERES_FILE = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: `${H}/@work`, allow: ["luna"] }], lists: { luna: { restricted: true, items: ["model:*/gpt-6-luna"] } } };
const setSpheresFile = (l: Lab, reg: unknown) => (reg === undefined ? fs.rmSync(l.spheresFile, { force: true }) : write(l.spheresFile, `${JSON.stringify(reg, null, 2)}\n`));

let runs = 0;
/** One `bin/simul why` with the lab environment; each run has its own process log. */
async function why(l: Lab, cwd: string, args: string[], env: Record<string, string> = {}) {
	const pidLog = path.join(l.dir, `why-pids-${++runs}.jsonl`);
	fs.rmSync(pidLog, { force: true });
	const t0 = Date.now();
	const p = Bun.spawn([BIN, "why", ...args], { cwd, env: ompEnv(l, { ...env, SIMUL_SPHERES_PID_LOG: pidLog }), stdout: "pipe", stderr: "pipe" });
	track(p.pid);
	const [stdout, stderr] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text()]);
	const code = await p.exited;
	const ms = Date.now() - t0;
	await stop(p.pid);
	return { code, stdout, stderr, ms, pidLog };
}

/** Every process the command recorded has ended (same id and start time no longer in ps). */
function left(pidLog: string): number[] {
	const recs = fs.existsSync(pidLog) ? fs.readFileSync(pidLog, "utf8").split("\n").filter(Boolean).map(x => JSON.parse(x) as { pid: number; start: string }) : [];
	const t = new Map<number, string>();
	for (const line of Bun.spawnSync(["ps", "-A", "-o", "pid=,lstart="], { stdout: "pipe" }).stdout.toString().split("\n")) {
		const m = /^\s*(\d+)\s+(.+?)\s*$/.exec(line);
		if (m) t.set(Number(m[1]), m[2]);
	}
	return recs.length ? recs.filter(r => t.get(r.pid) === r.start).map(r => r.pid) : [-1];
}
const procsCheck = (key: string, pidLog: string) => {
	const l = left(pidLog);
	check(key, "no process of the run is left", l.length === 0, l[0] === -1 ? "the command recorded no process" : `left: ${l.join(", ") || "none"}`);
};
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
/** The header names the folder as given or as omp's cwd (symbolic links resolved: /tmp is /private/tmp). */
const header = (dir: string) => new RegExp(`^simul why: a new omp start in (${esc(dir)}|${esc(fs.realpathSync(dir))}) \\(omp/[^)]+\\); not a running session$`);
const noRequests = (key: string, l: Lab) => check(key, "no provider request", lines(l.requests).length === 0, `${lines(l.requests).length} requests`);

async function probe(key: string, title: string, fn: () => Promise<void>) {
	if (only.length && !only.includes(key)) return;
	console.log(`\n## ${title}`);
	await fn();
}

await probe("same", "simul why WORK equals /why --json of an RPC session started in WORK", async () => {
	setSpheresFile(lab, SPHERES_FILE);
	reset(lab);
	// A cold model cache for each run of the command, so omp's refresh runs while it starts (dev/spheres/design-history.md "A model list that
	// grows" §9): a command that did not wait for it would report a loading list, and the text run the same one.
	const cold = () => {
		for (const f of fs.readdirSync(lab.agent)) if (f.startsWith("models.db")) fs.rmSync(path.join(lab.agent, f), { force: true });
	};
	cold();
	const j = await why(lab, H, ["--json", WORK]);
	cold();
	const t = await why(lab, H, [WORK]);
	// The session asks as the command does: get_available_models (omp answers after its refresh), then /why --json.
	const r = await rpc(lab, WORK, [{ id: "cmds", type: "get_available_commands" }], {
		stages: [
			{ after: s => ((s.responses.cmds as Rec)?.data?.commands ?? []).some((c: Rec) => c.name === "why"), commands: [{ id: "models", type: "get_available_models" }] },
			{ after: s => Boolean(s.responses.models), commands: [{ id: "why", type: "prompt", message: "/why --json" }] },
		],
		done: s => s.frames.some(f => f.type === "prompt_result" && f.id === "why"),
		settleMs: 0,
		timeoutMs: 60_000,
	});
	const f = r.frames.find(x => x.type === "extension_ui_request" && x.method === "notify" && String(x.message).startsWith("{"));
	const session = f ? JSON.parse(String(f.message)) : null;
	check("same", "the RPC session ends at its prompt_result, before the timeout", !r.timedOut && !r.eof, `timedOut ${r.timedOut}; eof ${r.eof}`);
	const cli = JSON.parse(j.stdout || "null");
	console.log(`- time of the command on a cold model cache: ${j.ms} ms (--json), ${t.ms} ms (text, with omp --version for its header)`);
	check("same", "the command's report counts a final list, also on a cold model cache: listLoading false", cli?.policy?.listLoading === false, `listLoading ${cli?.policy?.listLoading}`);
	// Nothing differs by run in these reports (no touch, so no time); nothing is removed before the comparison.
	check("same", "exit 0 and the JSON report equals the session's /why --json (nothing removed)", j.code === 0 && cli?.state === "applied" && Bun.deepEquals(cli, session), `exit ${j.code}; state ${cli?.state}; equal ${Bun.deepEquals(cli, session)}; stderr ${JSON.stringify(j.stderr.slice(0, 200))}`);
	const [first, ...rest] = t.stdout.replace(/\n$/, "").split("\n");
	check("same", "the text is the header line and whyText of that report", t.code === 0 && header(WORK).test(first) && rest.join("\n") === whyText(cli as WhyReport, H), `exit ${t.code}; header ${JSON.stringify(first)}`);
	check("same", "the report holds the allow and the allowed model", Bun.deepEquals(cli?.policy?.allow?.now, ["luna"]) && cli?.session?.model?.name === ALLOWED && cli.session.model.allowed === true, JSON.stringify({ allow: cli?.policy?.allow, model: cli?.session?.model }));
	noRequests("same", lab);
	procsCheck("same", j.pidLog);
	procsCheck("same", t.pidLog);
});

await probe("none", "SIMUL_SPHERES=none simul why WORK: a start in no sphere", async () => {
	setSpheresFile(lab, SPHERES_FILE);
	reset(lab);
	const j = await why(lab, WORK, ["--json"], { SIMUL_SPHERES: "none" });
	const t = await why(lab, WORK, [], { SIMUL_SPHERES: "none" });
	const r = JSON.parse(j.stdout || "null");
	check("none", "exit 0, no sphere and no allow", j.code === 0 && Bun.deepEquals(r?.start?.spheres, []) && Bun.deepEquals(r?.policy?.allow?.now, []) && r?.start?.envSpheres?.text === "none", JSON.stringify({ code: j.code, start: r?.start, allow: r?.policy?.allow }));
	check("none", "the role that names the restricted model is in the writes", (r?.policy?.writes ?? []).some((w: Rec) => w.setting === "modelRoles" && w.key === "default" && w.before === ALLOWED && w.now !== ALLOWED), JSON.stringify(r?.policy?.writes));
	check("none", "the text says the same", t.code === 0 && t.stdout.includes(`modelRoles.default: "${ALLOWED}" → `) && t.stdout.includes("allow: none"), t.stdout.split("\n").slice(0, 3).join(" | "));
	noRequests("none", lab);
	procsCheck("none", j.pidLog);
});

await probe("nosphere", "an spheres file and a folder in no sphere", async () => {
	setSpheresFile(lab, SPHERES_FILE);
	reset(lab);
	const j = await why(lab, LOOSE, ["--json"]);
	const t = await why(lab, LOOSE, []);
	const r = JSON.parse(j.stdout || "null");
	const [first, ...rest] = t.stdout.replace(/\n$/, "").split("\n");
	check("nosphere", "exit 0; the header line and the exact whyText of the report", j.code === 0 && t.code === 0 && r?.state === "applied" && Bun.deepEquals(r.start.spheres, []) && header(LOOSE).test(first) && rest.join("\n") === whyText(r, H), `exit ${j.code}/${t.code}; ${JSON.stringify(t.stdout.slice(0, 300))}`);
	noRequests("nosphere", lab);
	procsCheck("nosphere", t.pidLog);
});

await probe("nofile", "no spheres file", async () => {
	setSpheresFile(lab, undefined);
	reset(lab);
	const t = await why(lab, WORK, []);
	const lines2 = t.stdout.replace(/\n$/, "").split("\n");
	check("nofile", "exit 0; the header line and the one line of that state", t.code === 0 && lines2.length === 2 && header(WORK).test(lines2[0]) && lines2[1] === "simul-spheres /why: no spheres file: no sphere setting and no model policy was applied", `exit ${t.code}; ${JSON.stringify(t.stdout)}`);
	noRequests("nofile", lab);
	procsCheck("nofile", t.pidLog);
	setSpheresFile(lab, SPHERES_FILE);
});

await probe("noext", "no extension file in the lab", async () => {
	const bare = makeLab("why-cli-noext", { extension: false, config });
	write(`${bare.home}/w/README.md`, "x\n");
	setSpheresFile(bare, SPHERES_FILE);
	const t = await why(bare, `${bare.home}/w`, []);
	check("noext", "exit 1, the exact line on stderr, nothing on stdout", t.code === 1 && t.stderr.trimEnd() === NOT_LOADED && t.stdout === "", `exit ${t.code}; stderr ${JSON.stringify(t.stderr)}`);
	noRequests("noext", bare);
	procsCheck("noext", t.pidLog);
});

await probe("timeout", "--omp on a script that never gives ready", async () => {
	const fake = path.join(lab.dir, "silent-omp.sh");
	write(fake, "#!/bin/sh\nsleep 600 &\nwait\n");
	fs.chmodSync(fake, 0o755);
	const t = await why(lab, WORK, ["--omp", fake, "--timeout", "3"]);
	check("timeout", "exit 2 within the timeout plus 3 s", t.code === 2 && t.ms < 6000 && t.stderr.includes("no ready frame"), `exit ${t.code} after ${t.ms} ms; ${JSON.stringify(t.stderr.split("\n")[0])}`);
	procsCheck("timeout", t.pidLog);
});

console.log(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
process.exit(failures.length ? 1 : 0);
