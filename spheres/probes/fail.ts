#!/usr/bin/env bun
// Brief 4B2b probe (dev/spheres/design-history.md "When the extension did not load" §5): what a person sees in the four cases where the
// extension is not in force, over RPC and in a TUI launch, on launch 1 and launch 2 of the same scratch agent folder.
//   bun probes/fail.ts [a b c d] [rpc tui why]     (none given: all)
// Labs of probes/fail-lab.ts under /tmp/simul-spheres-probe, every omp with the lab environment (ompEnv). The only
// provider requests: one for each typed `/why` of the `why` blocks ((a) and (c)), on anthropic/claude-haiku-4-5.
// Premises come from records that do not depend on the extension (the observer, probes/settle-4a-ext.ts, omp's
// history.db, the trace of case (d)). A block whose premise is missing runs again, at most 3 times, then fails.
// Each check is printed PASS or FAIL; the script exits 1 on any failure. Writes $P/fail-report.md.
import { Database } from "bun:sqlite";
import * as fs from "node:fs";
import * as path from "node:path";
import { stop, track } from "../src/procs.ts";
import { NOT_LOADED } from "../src/why-cli.ts";
import { CASES, type Case, type FailLab, failLab, loadLine, SETTINGS, STRICT, TITLES } from "./fail-lab.ts";
import { lines, ompEnv, ROOT, rpc, screen, tui } from "./lab.ts";

const REPO = path.resolve(import.meta.dir, "..");
const BIN = path.join(REPO, "..", "bin", "simul");
const ATTEMPTS = 3;
const COLS = 240, ROWS = 60;
/** The text of /s-next's info notify (probes/settle-4a-ext.ts). */
const NEXT = "settle-4a MARKNEXT one more status";
/** A startup error of omp itself (for example the auth broker's): omp's TUI writes it at the start of a line. */
const OMP_ERROR = /^\s*Error: /m;
const ATTACH = ["extensions", "disabledExtensions", "skills.ignoredSkills", "task.disabledAgents", "skills.customDirectories"];
const args = process.argv.slice(2);
const onlyCases = CASES.filter(c => args.includes(c));
const onlyKinds = ["rpc", "tui", "why"].filter(k => args.includes(k));
const out: string[] = [];
const failures: string[] = [];
const say = (s = "") => (out.push(s), console.log(s));
const short = (s: string) => s.replaceAll(`/private${ROOT}`, "$P").replaceAll(ROOT, "$P");
const byModel: Record<string, number> = {};
type Rec = Record<string, any>;
interface Check {
	name: string;
	ok: boolean;
	detail: string;
}
interface Outcome {
	missing: string[];
	checks: Check[];
	notes: string[];
}
const check = (name: string, ok: boolean, detail: string): Check => ({ name, ok, detail });

const loadLines = (text: string) => text.split("\n").filter(l => l.includes("Failed to load extension"));
/** The `why` of this extension in a get_available_commands response (as src/why-cli.ts `listed`). */
const ourWhy = (r: unknown) => (((r as Rec | undefined)?.data?.commands ?? []) as Rec[]).filter(x => x.name === "why" && x.source === "extension" && String(x.description).startsWith("simul-spheres:"));
const count = (F: FailLab) => {
	for (const q of lines(F.lab.requests)) byModel[q.model] = (byModel[q.model] ?? 0) + 1;
};

async function block(key: string, title: string, once: () => Promise<Outcome>): Promise<void> {
	say(`\n## ${title}`);
	for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
		const o = await once();
		if (o.missing.length) {
			say(`- attempt ${attempt}: premise not met: ${short(o.missing.join("; "))}`);
			if (attempt === ATTEMPTS) failures.push(`${key}: premise not met after ${ATTEMPTS} attempts: ${o.missing.join("; ")}`);
			continue;
		}
		for (const n of o.notes) say(`- ${short(n)}`);
		for (const c of o.checks) {
			say(`- ${c.ok ? "PASS" : "FAIL"} ${c.name}: ${short(c.detail)}`);
			if (!c.ok) failures.push(`${key}: ${c.name}`);
		}
		return;
	}
}

/** Every process that `simul why` recorded has ended (same id and start time no longer in ps); [-1]: none recorded. */
function left(pidLog: string): number[] {
	const recs = fs.existsSync(pidLog) ? fs.readFileSync(pidLog, "utf8").split("\n").filter(Boolean).map(x => JSON.parse(x) as { pid: number; start: string }) : [];
	const t = new Map<number, string>();
	for (const line of Bun.spawnSync(["ps", "-A", "-o", "pid=,lstart="], { stdout: "pipe" }).stdout.toString().split("\n")) {
		const m = /^\s*(\d+)\s+(.+?)\s*$/.exec(line);
		if (m) t.set(Number(m[1]), m[2]);
	}
	return recs.length ? recs.filter(r => t.get(r.pid) === r.start).map(r => r.pid) : [-1];
}

/** One `bin/simul why` in the start folder with the lab environment; its own process log. */
async function why(F: FailLab, n: number) {
	const pidLog = path.join(F.lab.dir, `why-pids-${n}.jsonl`);
	fs.rmSync(pidLog, { force: true });
	const p = Bun.spawn([BIN, "why"], { cwd: F.work, env: ompEnv(F.lab, { ...F.env, SIMUL_SPHERES_PID_LOG: pidLog }), stdout: "pipe", stderr: "pipe" });
	track(p.pid);
	const [stdout, stderr] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text()]);
	const code = await p.exited;
	await stop(p.pid);
	return { code, stdout, stderr, left: left(pidLog) };
}

/** The observer's session_start values of the main session, one record per launch, in order. */
const starts = (F: FailLab) => lines(F.lab.observe).filter(x => x.agent?.kind === "main" && !x.event);

async function rpcBlock(c: Case): Promise<Outcome> {
	const F = failLab(`fail-${c}-rpc`, c);
	const want = c === "a" || c === "d" ? null : loadLine(F, c);
	const missing: string[] = [];
	const checks: Check[] = [];
	const notes: string[] = [];
	for (const n of [1, 2]) {
		const r = await rpc(F.lab, F.work, [{ id: "cmds", type: "get_available_commands" }], { env: F.env, timeoutMs: 60_000, until: () => starts(F).length >= n });
		const err = r.stderr.split("\n").find(l => OMP_ERROR.test(l));
		if (!r.ready || (r.responses.cmds as Rec | undefined)?.success !== true) missing.push(`launch ${n}: no ready frame or no command list${err ? ` (${err.trim()})` : ""}`);
		if (starts(F).length < n) missing.push(`launch ${n}: no session_start record of the observer`);
		const got = loadLines(r.stderr);
		checks.push(
			want
				? check(`launch ${n}: omp's stderr holds exactly omp's load line`, got.length === 1 && got[0] === want, `want ${JSON.stringify(want)}; got ${JSON.stringify(got)}`)
				: check(`launch ${n}: omp's stderr holds no load line`, got.length === 0, `got ${JSON.stringify(got)}`),
			check(`launch ${n}: /why stays available only when the extension reached planning`, ourWhy(r.responses.cmds).length === (c === "d" ? 1 : 0), `why commands: ${JSON.stringify(ourWhy(r.responses.cmds))}`),
		);
	}
	const failed = lines(F.lab.trace).filter(t => t.role === "main" && t.status === "failed");
	if (c === "d") {
		// The premise of (d): each launch wrote at least one attach setting and one policy setting, then failed.
		const wrote = failed.map(t => (Array.isArray(t.wrote) ? (t.wrote as string[]) : []));
		if (failed.length !== 2 || !wrote.every(w => w.some(id => ATTACH.includes(id)) && w.includes("disabledProviders")))
			missing.push(`case (d) wrote no attach and policy setting before its error: trace ${JSON.stringify(failed.map(t => t.wrote))}`);
		else notes.push(`trace of launch 1 and 2: status failed, undone ${failed.map(t => t.undone).join(", ")}, wrote ${JSON.stringify(wrote[0])}`);
	} else checks.push(check("no start record of the extension in the trace", lines(F.lab.trace).length === 0, `${lines(F.lab.trace).length} records`));
	if (missing.length) return { missing, checks: [], notes: [] };
	for (const n of [3, 4]) {
		const w = await why(F, n);
		const expect = want ? `${want}\n${NOT_LOADED}` : NOT_LOADED;
		checks.push(
			c === "d"
				? check(`launch ${n}: simul why reports an unavailable policy after a failed plan`, w.code === 1 && w.stdout.includes("unavailable (plan_failed)") && w.stderr.includes("unavailable (plan_failed)"), `exit ${w.code}; ${w.stdout}; ${w.stderr}`)
				: check(`launch ${n}: simul why exits 1, prints nothing on stdout, and its stderr is ${want ? "omp's load line, then the fixed line" : "the fixed line only"}`, w.code === 1 && w.stdout === "" && w.stderr.trimEnd() === expect, `exit ${w.code}; stdout ${JSON.stringify(w.stdout.slice(0, 200))}; stderr ${JSON.stringify(w.stderr)}`),
			check(`launch ${n}: no process of simul why is left`, w.left.length === 0, w.left[0] === -1 ? "the command recorded no process" : `left: ${w.left.join(", ") || "none"}`),
		);
	}
	if (c === "d") {
		// A lab with no extension file: the same agent folder, config, spheres file and variables, the link removed.
		const link = path.join(F.lab.agent, "extensions", "simul-spheres.ts");
		const target = fs.readlinkSync(link);
		const before = starts(F).length;
		fs.rmSync(link);
		try {
			await rpc(F.lab, F.work, [{ id: "s", type: "get_state" }], { env: F.env, timeoutMs: 60_000, until: () => starts(F).length > before });
		} finally {
			fs.symlinkSync(target, link);
		}
		const base = starts(F).at(-1);
		if (starts(F).length !== before + 1 || !base) return { missing: ["the launch with no extension file gave no session_start record"], checks: [], notes: [] };
		for (const [i, t] of failed.entries()) {
			const at = starts(F)[i];
			const ids = t.wrote as string[];
			const diff = ids.filter(id => !(id in (base.values ?? {})) || !Bun.deepEquals(at?.values?.[id], base.values[id]));
			checks.push(check(`launch ${i + 1}: every setting of the wrote list equals its value with no extension file (value, provenance, runtime override)`, diff.length === 0, `ids ${ids.join(", ")}; differ or not recorded: ${diff.map(id => `${id}: ${JSON.stringify(at?.values?.[id])} / no extension ${JSON.stringify(base.values?.[id])}`).join("; ") || "none"}`));
		}
	}
	count(F);
	checks.push(check("no provider request", lines(F.lab.requests).length === 0, `${lines(F.lab.requests).length} requests`));
	return { missing, checks, notes };
}

/** True once `fn` has held for `ms` without a break, and the terminal output has not grown in that time. */
function settled(fn: () => boolean, size: () => number, ms = 1500): () => boolean {
	let since = 0, last = -1;
	return () => {
		const n = size();
		if (!fn()) return (since = 0), false;
		if (!since || n !== last) return (since = Date.now()), (last = n), false;
		return Date.now() - since > ms;
	};
}

/** The startup verdicts in the lab's agent.db (extensibility/extensions/startup-deferral.ts): the keyed paths. */
function verdicts(F: FailLab): string[] {
	const db = new Database(path.join(F.lab.agent, "agent.db"), { readonly: true });
	try {
		return (db.query("select key from cache where key like 'extension_startup:%'").all() as { key: string }[]).map(r => r.key);
	} finally {
		db.close();
	}
}

async function tuiBlock(c: Case): Promise<Outcome> {
	const F = failLab(`fail-${c}-tui`, c);
	const want = c === "a" || c === "d" ? null : `Warning: ${loadLine(F, c)}`;
	const missing: string[] = [];
	const checks: Check[] = [];
	const notes: string[] = [];
	for (const n of [1, 2]) {
		fs.rmSync(F.settle, { force: true });
		const file = path.join(F.lab.dir, `tui-${n}.typescript`);
		const raw = () => (fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "");
		const size = () => raw().length;
		let first: string[] = [];
		let second: string[] = [];
		const started = settled(() => starts(F).length >= n, size);
		const nextDone = settled(() => lines(F.settle).some(x => x.cmd === "s-next") && raw().includes(NEXT), size);
		const r = await tui(F.lab, F.work, [{ label: "s-next", after: () => started() && ((first = screen(raw(), COLS, ROWS)), true), keys: "/s-next\r" }], {
			args: ["--no-session"],
			env: F.env,
			cols: COLS,
			rows: ROWS,
			timeoutMs: 90_000,
			until: () => nextDone() && ((second = screen(raw(), COLS, ROWS)), true),
			stop: text => OMP_ERROR.test(text),
			settleMs: 300,
		});
		const err = r.text.split("\n").find(l => OMP_ERROR.test(l));
		if (err) missing.push(`launch ${n}: omp's own startup error: ${err.trim()}`);
		if (r.sent.length !== 1) missing.push(`launch ${n}: /s-next not sent (the session did not start or the screen did not settle)`);
		if (!lines(F.settle).some(x => x.cmd === "s-next")) missing.push(`launch ${n}: /s-next did not run`);
		if (!second.length) missing.push(`launch ${n}: the screen after /s-next was never taken`);
		if (missing.length) return { missing, checks: [], notes: [] };
		const row = (s: string[], text: string) => s.findIndex(l => l.trim() === text);
		const nextRow = (s: string[]) => s.findIndex(l => l.includes(NEXT));
		notes.push(`launch ${n}: terminal ${COLS}x${ROWS}; output ${r.raw.length} bytes in ${path.basename(file)}; rows with "Failed to load extension": ${JSON.stringify(first.filter(l => l.includes("Failed to load extension")).map(l => l.trim()))}`);
		if (want) {
			checks.push(
				check(`launch ${n}: at the start, one row is the warning with the path and the error`, first.filter(l => l.trim() === want).length === 1, `want ${JSON.stringify(want)}`),
				check(`launch ${n}: after one more status notice, the warning is still on the screen, and that notice is below it`, row(second, want) >= 0 && nextRow(second) > row(second, want), `warning at row ${row(second, want)}, the notice at row ${nextRow(second)}`),
			);
		} else {
			const any = [...first, ...second].filter(l => l.includes("Failed to load extension"));
			checks.push(check(`launch ${n}: no load warning on the screen, at the start and after one more status notice`, any.length === 0 && nextRow(second) >= 0, `rows: ${JSON.stringify(any)}; the notice at row ${nextRow(second)}`));
		}
	}
	if (c !== "a") {
		const keys = verdicts(F);
		const has = (name: string) => keys.some(k => k.endsWith(`/extensions/${name}`));
		checks.push(check("after launch 2: agent.db records the extensions that bound", has("aa-settle.ts") && has("simul-spheres.ts") === (c === "d"), JSON.stringify(keys.map(k => path.basename(k)))));
	}
	count(F);
	checks.push(check("no provider request in launch 1 and launch 2", lines(F.lab.requests).length === 0, `${lines(F.lab.requests).length} requests`));
	return { missing, checks, notes };
}

/** omp's prompt history (agent folder `history.db`): every line the TUI took, also a slash command. */
function history(F: FailLab): string[] {
	const file = path.join(F.lab.agent, "history.db");
	if (!fs.existsSync(file)) return [];
	const db = new Database(file, { readonly: true });
	try {
		return (db.query("select prompt from history").all() as { prompt: string }[]).map(r => r.prompt);
	} finally {
		db.close();
	}
}

async function whyBlock(c: Case): Promise<Outcome> {
	const F = failLab(`fail-${c}-why`, c);
	// Without it the model may answer `/why` with a run of tool calls (13 requests in one run): the check is about
	// where the typed line goes, so the lab asks for a reply with no tool (omp's APPEND_SYSTEM.md of the agent folder).
	fs.writeFileSync(path.join(F.lab.agent, "APPEND_SYSTEM.md"), "Reply to every message with one short sentence. Do not call any tool.\n");
	const file = path.join(F.lab.dir, "tui-1.typescript");
	const raw = () => (fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "");
	const size = () => raw().length;
	const started = settled(() => starts(F).length >= 1, size);
	const turns = path.join(F.lab.dir, "turns.jsonl");
	const answered = settled(() => lines(turns).some(t => t.agent?.kind === "main"), size);
	let shown: string[] = [];
	// PI_NO_TITLE: omp's title request would be a second request on the same model (dev/spheres/design-history.md §5). The second marker
	// shows that the lab's APPEND_SYSTEM.md reached the request.
	const r = await tui(F.lab, F.work, [{ label: "why", after: started, keys: "/why\r" }], {
		args: ["--no-session"],
		env: { ...F.env, PI_NO_TITLE: "1", SIMUL_SPHERES_MARKERS: "/why,Do not call any tool", SIMUL_SPHERES_TURNS: turns },
		cols: COLS,
		rows: ROWS,
		timeoutMs: 120_000,
		until: () => answered() && ((shown = screen(raw(), COLS, ROWS)), true),
		stop: text => OMP_ERROR.test(text),
		// A request after the end of the turn (a title, a retry) would come within this time.
		settleMs: 3000,
	});
	count(F);
	const missing: string[] = [];
	const err = r.text.split("\n").find(l => OMP_ERROR.test(l));
	if (err) missing.push(`omp's own startup error: ${err.trim()}`);
	if (r.sent.length !== 1) missing.push("/why not typed (the session did not start or the screen did not settle)");
	else if (!history(F).includes("/why")) missing.push("omp did not take the typed line (history.db has no /why)");
	else if (!lines(turns).some(t => t.agent?.kind === "main")) missing.push("the turn of the typed line did not end before the timeout");
	else if (!lines(F.lab.requests).every(q => q.markers?.["Do not call any tool"] === true)) missing.push("the lab's APPEND_SYSTEM.md is not in the request");
	if (missing.length) return { missing, checks: [], notes: [] };
	const reqs = lines(F.lab.requests);
	return {
		missing,
		notes: [`output ${r.raw.length} bytes; requests: ${reqs.map(q => `${q.agent?.kind} ${q.model} holds /why ${q.markers?.["/why"]}`).join("; ") || "none"}`],
		checks: [
			check(`a typed /why is a prompt: exactly one provider request, on ${STRICT}, and its payload holds /why`, reqs.length === 1 && reqs[0].model === STRICT && reqs[0].markers?.["/why"] === true, `${reqs.length} requests: ${reqs.map(q => q.model).join(", ")}`),
			// The report's first line is a warning row `Warning: simul-spheres /why: …` (brief 4A); the model's answer may name the text.
			check("no report of /why on the screen", shown.length > 0 && !shown.some(l => l.includes("Warning: simul-spheres /why")), `rows with "Warning: simul-spheres /why": ${JSON.stringify(shown.filter(l => l.includes("Warning: simul-spheres /why")))}`),
		],
	};
}

say(`# simul-spheres brief-4B2b probe: when the extension did not load (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Labs $P/fail-<case>-<rpc|tui|why> under ${ROOT}: start folder @work/proj in sphere work (bundle, remove, settings ${Object.keys(SETTINGS).join(", ")}, deny nocursor). Default model ${STRICT}, empty default chain.`);
for (const c of onlyCases.length ? onlyCases : CASES) {
	if (!onlyKinds.length || onlyKinds.includes("rpc")) await block(`${c}_rpc`, `${TITLES[c]}: over RPC (launch 1 and 2: get_available_commands; 3 and 4: simul why)`, () => rpcBlock(c));
	if (!onlyKinds.length || onlyKinds.includes("tui")) await block(`${c}_tui`, `${TITLES[c]}: in a TUI launch (launch 1 and 2)`, () => tuiBlock(c));
	if ((c === "a" || c === "c") && (!onlyKinds.length || onlyKinds.includes("why"))) await block(`${c}_why`, `${TITLES[c]}: a typed /why in the TUI`, () => whyBlock(c));
}
say("\n## Model calls");
say(`- provider requests by model string: ${JSON.stringify(byModel)}`);
const strays = Object.keys(byModel).filter(k => k !== STRICT);
if (strays.length) failures.push(`model: a provider request on another model string: ${strays.join(", ")}`);
const typed = (onlyCases.length ? onlyCases : CASES).filter(c => (c === "a" || c === "c") && (!onlyKinds.length || onlyKinds.includes("why"))).length;
if ((byModel[STRICT] ?? 0) > typed) failures.push(`model: more provider requests than the typed /why lines: ${byModel[STRICT]} for ${typed}`);
say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "fail-report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
