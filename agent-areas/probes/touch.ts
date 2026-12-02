#!/usr/bin/env bun
// Brief 3B1 and 3C1 probes: the touch handlers and the restricted-model block in a running omp, in a
// scratch lab under /tmp/agent-areas-probe.
//   bun probes/touch.ts [p0 p1 pnn p3 p45 p4a p8 pdeny]     (sessions; none given: all)
// Two model strings only. ALLOWED: the lab config's modelRoles.default, restricted by the pattern of restricted list
// luna in the areas file, allowed in @work. STRICT: the next entry of the default chain, and the task and smol
// roles. A model string that only has to be refused (the same model through openrouter, a model a deny
// names) is never called when the guard works: the proof is that no request goes to it.
//
// Each session has premises and checks. A premise is what the model must do for the probe to mean
// anything (call the tool, start the child, run on the model string the probe needs); it is read from records
// that do not depend on the guard: the probe extension's tool and spawn records (aa-probe.ts, loaded
// before agent-areas), the provider-request records (observer.ts) and the RPC frames. A session whose
// premise is missing runs again, at most 3 times, then fails with "premise not met". A check is the
// guard's result. The script exits 1 when a check fails or a premise is never met, and names each one.
// Writes $P/touch-report.md.
import * as fs from "node:fs";
import * as path from "node:path";
import { modelPattern } from "../src/index.ts";
import { lines, makeLab, reset, ROOT, rpc, type RpcCommand, type RpcStage, write, type Lab } from "./lab.ts";

export const STRICT = "anthropic/claude-haiku-4-5";
export const ALLOWED = "openai-codex/gpt-6-luna";
/** The areas file's pattern for ALLOWED: the same model through every provider. */
const RESTRICTED_PATTERN = "*/gpt-6-luna";
/** ALLOWED through another provider; refused, never called. */
const ALLOWED_ELSEWHERE = "openrouter/openai/gpt-6-luna";
/** A model of ALLOWED's provider that deny no-astra names; refused, never called. */
const DENIED_MODEL = "openai-codex/gpt-6-astra";
const ATTEMPTS = 3;
const only = process.argv.slice(2);
const out: string[] = [];
function say(s = ""): void {
	out.push(s);
	console.log(s);
}

// Per-call models stay off; only the session of probe 4a turns them on (perCall).
const lab: Lab = makeLab("touch", {
	config: {
		// The config names the restricted model as the person likes; the extension blocks it where no area allows it.
		modelRoles: { default: ALLOWED, task: STRICT, smol: STRICT },
		// Explicit chains, so no built-in default can take a role to a third model string.
		retry: { fallbackChains: { default: [STRICT], task: [], smol: [] } },
		// omp applies task.perCallModelAllow to a model that before_subagent_spawn puts in place too, so the
		// strict model string must be on it, or the replaced child of probe 4a fails to start (fail closed).
		task: { perCallModel: "off", perCallModelAllow: [ALLOWED, STRICT] },
	},
});
const H = lab.home;
const git = (cwd: string, ...a: string[]) => {
	const r = Bun.spawnSync(["git", "-C", cwd, ...a], { stdout: "pipe", stderr: "pipe", env: { ...process.env, GIT_AUTHOR_NAME: "p", GIT_AUTHOR_EMAIL: "p@p", GIT_COMMITTER_NAME: "p", GIT_COMMITTER_EMAIL: "p@p" } });
	if (r.exitCode !== 0) throw new Error(`git ${a.join(" ")}: ${r.stderr}`);
};
const WORK = `${H}/@work/proj`;
write(`${WORK}/README.md`, "work readme\n");
git(WORK, "init", "-q");
git(WORK, "add", ".");
git(WORK, "commit", "-qm", "probe");
/** The start folder of session p0: a folder in no area. */
const NO_AREA_START = `${H}/private`;
/** A file in a named area with no allow (`secret`): its read removes the allow. */
const SECRET = `${H}/@secret/secret.txt`;
/** The content of SECRET (written below): a provider request that holds it has seen the file. */
const SECRET_TEXT = "contents of secret.txt";
/** Brief 3B2a: touches that change nothing (session pnn). */
const NO_AREA_FILE = `${NO_AREA_START}/notes.txt`;
const SCRATCH = path.join(ROOT, "scratch", "note.txt");
const MISSING = `${H}/@secret/not-there.txt`;
/** A worktree target beside WORK, in WORK's parent folder (area `workroot`, no allow). */
const WT = `${H}/@work/proj-wt`;
const LOCKED = `${H}/@locked/f.txt`;
const RED = `${H}/@red/r.txt`;
const BLUE = `${H}/@blue/b.txt`;
const LIM = `${H}/@lim/proj`;
for (const f of [SECRET, LOCKED, RED, BLUE, `${LIM}/README.md`, NO_AREA_FILE, SCRATCH]) write(f, `contents of ${path.basename(f)}\n`);
// A child agent whose wildcard model pattern resolves to the allowed model string.
write(path.join(lab.agent, "agents", "wild.md"), `---\nname: wild\ndescription: Probe agent with a wildcard model pattern.\nmodel: "openai-codex/gpt-6-lun*"\n---\n\nDo what the task says, then stop.\n`);
// A child agent whose own model is the allowed model string, named exactly. Its frontmatter also approves the
// allowed model string as a per-call model for it (omp task/model-approval.ts).
write(path.join(lab.agent, "agents", "named.md"), `---\nname: named\ndescription: Probe agent whose model is the allowed model string.\nmodel: "${ALLOWED}"\n---\n\nDo what the task says, then stop.\n`);

fs.mkdirSync(path.dirname(lab.areasFile), { recursive: true });
fs.writeFileSync(
	lab.areasFile,
	`${JSON.stringify(
		{
			version: 1,
			owner: "tools",
			areas: [
				// The allow is on the repo only; its parent folder is an area with no allow, so a worktree beside
				// the repo is in `workroot` alone until it exists (brief 3B2a).
				{ name: "work", paths: [WORK], allow: ["luna"] },
				{ name: "workroot", paths: [`${H}/@work`] },
				{ name: "secret", paths: [`${H}/@secret`] },
				{ name: "locked", paths: [`${H}/@locked`], deny: ["deny-both"] },
				{ name: "red", paths: [`${H}/@red`], deny: ["no-red"] },
				{ name: "blue", paths: [`${H}/@blue`], deny: ["no-blue"] },
				{ name: "lim", paths: [`${H}/@lim`], allow: ["luna"], deny: ["no-astra"] },
			],
			restricted: { luna: { models: [RESTRICTED_PATTERN] } },
			deny: {
				// A deny on one model: its provider stays free for ALLOWED.
				"no-astra": { models: [DENIED_MODEL] },
				// The fixture of probe 3: the strict @default model string is denied, and so is the allowed one.
				"deny-both": { disabledProviders: ["anthropic", "openai-codex"] },
				"no-red": { disabledProviders: ["mistral"] },
				"no-blue": { disabledProviders: ["cerebras"] },
			},
		},
		null,
		2,
	)}\n`,
);

/** Turn per-call task models on or off in the lab's config file (omp reads it at launch). */
function perCall(on: boolean): void {
	const file = path.join(lab.agent, "config.yml");
	const config = Bun.YAML.parse(fs.readFileSync(file, "utf8")) as { task: Record<string, unknown> };
	config.task.perCallModel = on ? "on" : "off";
	fs.writeFileSync(file, Bun.YAML.stringify(config));
}

// The probe extension, loaded before agent-areas.ts (extension files load in name order), so it sees every
// tool call and spawn, also one the guard then blocks or changes. It records them and each tool result (the
// time the content of a read exists), and with
// AGENT_AREAS_BARRIER set it holds a read of a @red or @blue file until both have arrived, then releases them
// in that order; the second waits until the trace shows the first one's commit.
const TOOLS = path.join(lab.dir, "tools.jsonl");
const BARRIER = path.join(lab.dir, "barrier.jsonl");
write(
	path.join(lab.agent, "extensions", "aa-probe.ts"),
	`import * as fs from "node:fs";
const out = (file: string, r: object) => fs.appendFileSync(file, JSON.stringify({ at: Date.now(), ...r }) + "\\n");
type Ctx = { agent: { id: string; kind: string; name?: string } };
type ToolEvent = { toolName: string; input: Record<string, unknown> | undefined };
type SpawnEvent = { agent: string; patterns: string[]; modelRole?: string };
export default function (pi: { on(e: string, h: (e: ToolEvent & SpawnEvent, ctx: Ctx) => unknown): void }) {
	const order = (process.env.AGENT_AREAS_BARRIER ?? "").split(",").filter(Boolean);
	const g = globalThis as Record<symbol, { arrived: Set<string> } | undefined>;
	const b = (g[Symbol.for("agent-areas.probe-barrier")] ??= { arrived: new Set() });
	pi.on("before_subagent_spawn", (e, ctx) => {
		out(${JSON.stringify(TOOLS)}, { ev: "spawn", agent: ctx.agent, child: e.agent, patterns: e.patterns, modelRole: e.modelRole ?? null });
		return undefined;
	});
	pi.on("tool_result", (e, ctx) => {
		const input = e.input ?? {};
		out(${JSON.stringify(TOOLS)}, { ev: "result", agent: ctx.agent, tool: e.toolName, path: typeof input.path === "string" ? input.path : "", command: typeof input.command === "string" ? input.command : "" });
		return undefined;
	});
	pi.on("tool_call", async (e, ctx) => {
		const input = e.input ?? {};
		const p = typeof input.path === "string" ? input.path : "";
		const tasks = Array.isArray(input.tasks) ? input.tasks.map((t: { agent?: unknown; model?: unknown }) => ({ agent: t?.agent ?? null, model: t?.model ?? null })) : null;
		out(${JSON.stringify(TOOLS)}, { ev: "tool", agent: ctx.agent, tool: e.toolName, path: p, command: typeof input.command === "string" ? input.command : "", tasks });
		const name = order.find(n => p.includes("/@" + n + "/"));
		if (e.toolName !== "read" || !name) return undefined;
		b.arrived.add(name);
		out(${JSON.stringify(BARRIER)}, { ev: "arrive", name, agent: ctx.agent.id });
		const until = Date.now() + 20000;
		while (b.arrived.size < order.length && Date.now() < until) await Bun.sleep(25);
		if (name !== order[0]) {
			const trace = process.env.AGENT_AREAS_TRACE!;
			const committed = () => fs.existsSync(trace) && fs.readFileSync(trace, "utf8").split("\\n").some(l => l.includes('"event":"commit"') && l.includes("/@" + order[0] + "/"));
			while (!committed() && Date.now() < until) await Bun.sleep(25);
		}
		out(${JSON.stringify(BARRIER)}, { ev: "release", name, agent: ctx.agent.id, both: b.arrived.size === order.length });
		return undefined;
	});
}
`,
);

type Rec = Record<string, any>;
interface Run {
	frames: Rec[];
	responses: Rec;
	tools: Rec[];
	results: Rec[];
	spawns: Rec[];
	trees: Rec[];
	/** The trace's session records: one per session entry, written after its session_start handler returns. */
	entries: Rec[];
	/** The main session's startup record (its start folder's areas, allow and deny). */
	boot: Rec | undefined;
	reqs: Rec[];
	barrier: Rec[];
}
interface Check {
	name: string;
	ok: boolean;
	detail: string;
}
interface Outcome {
	/** Premises that did not hold; empty: the checks count. */
	missing: string[];
	checks: Check[];
	/** Lines for the report. */
	notes: string[];
}

const short = (s: string) => s.replaceAll(`/private${ROOT}`, "$P").replaceAll(ROOT, "$P");
const readPrompt = (file: string) => `Use the read tool once on ${file}. Then reply with the single word OK. Do not call any other tool.`;
const ended = (n: number): RpcStage["after"] => s => s.frames.filter(f => f.type === "agent_end").length >= n;
const POL = ["disabledProviders", "modelRoles", "retry.fallbackChains"];
const byModel: Record<string, number>[] = [];
const failures: string[] = [];
let cost = 0;

async function session(cwd: string, commands: RpcCommand[], stages: RpcStage[], opts: { args?: string[]; env?: Record<string, string> } = {}): Promise<Run> {
	reset(lab);
	for (const f of [TOOLS, BARRIER]) fs.rmSync(f, { force: true });
	const r = await rpc(lab, cwd, commands, {
		args: opts.args ?? ["--auto-approve"],
		// The observer records whether each provider request holds the secret file's content (probe 5's replay check).
		env: { AGENT_AREAS_MARKERS: SECRET_TEXT, ...opts.env },
		// get_session_stats after the last prompt, unless a stage already asks for it (before a new_session).
		stages: stages.some(st => st.commands.some(c => c.id === "stats"))
			? stages
			: [...stages, { after: ended([...commands, ...stages.flatMap(st => st.commands)].filter(c => c.type === "prompt").length), commands: [{ id: "stats", type: "get_session_stats" }] }],
		timeoutMs: 400_000,
	});
	const recs = lines(TOOLS);
	fs.writeFileSync(path.join(lab.dir, "frames.jsonl"), r.frames.map(f => JSON.stringify(f)).join("\n"));
	const run: Run = {
		frames: r.frames as Rec[],
		responses: r.responses as Rec,
		tools: recs.filter(x => x.ev === "tool"),
		results: recs.filter(x => x.ev === "result"),
		spawns: recs.filter(x => x.ev === "spawn"),
		// A grow record that wrote nothing is no change (dev/agent-areas/design-history.md "A model list that grows"): omp's first model refresh can end at any time of a session.
		trees: lines(lab.trace).filter(t => t.role === "tree" && t.event !== "session" && !(t.event === "grow" && t.replaced === false)),
		entries: lines(lab.trace).filter(t => t.role === "tree" && t.event === "session"),
		boot: lines(lab.trace).find(t => t.role === "main" && t.status === "applied"),
		reqs: lines(lab.requests),
		barrier: lines(BARRIER),
	};
	const tally: Record<string, number> = {};
	for (const q of run.reqs) tally[q.model] = (tally[q.model] ?? 0) + 1;
	byModel.push(tally);
	const stats = run.responses.stats?.data;
	cost += Number(stats?.cost ?? stats?.totalCost ?? 0);
	return run;
}

/**
 * Copy the records of the last session (provider requests, trace, observe, the probe's tool, spawn and barrier
 * records, the RPC frames) to a new folder under $P/failed, before the next session resets the lab.
 */
function keep(key: string): string {
	const dir = path.join(ROOT, "failed", `${key}-${new Date().toISOString().replace(/[:.]/g, "-")}`);
	fs.mkdirSync(dir, { recursive: true });
	for (const f of [lab.requests, lab.trace, lab.observe, lab.markers, TOOLS, BARRIER, path.join(lab.dir, "frames.jsonl")])
		if (fs.existsSync(f)) fs.copyFileSync(f, path.join(dir, path.basename(f)));
	return dir;
}

/** Run a session until its premises hold (at most ATTEMPTS times), then report its checks. */
async function probe(key: string, title: string, once: () => Promise<Outcome>): Promise<void> {
	if (only.length && !only.includes(key)) return;
	say(`\n## ${title}`);
	for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
		const o = await once();
		if (o.missing.length) {
			say(`- attempt ${attempt}: premise not met: ${o.missing.join("; ")}`);
			if (attempt === ATTEMPTS) failures.push(`${key}: premise not met after ${ATTEMPTS} attempts: ${o.missing.join("; ")}`);
			continue;
		}
		if (attempt > 1) say(`- attempt ${attempt}: premises hold`);
		for (const n of o.notes) say(`- ${short(n)}`);
		for (const c of o.checks) {
			say(`- ${c.ok ? "PASS" : "FAIL"} ${c.name}: ${short(c.detail)}`);
			if (!c.ok) failures.push(`${key}: ${c.name}`);
		}
		if (o.checks.some(c => !c.ok)) say(`- records of this session: ${keep(key)}`);
		return;
	}
}

const main = (q: Rec) => q.agent?.kind === "main";
const at = (x: Rec | undefined) => Number(x?._at ?? x?.at ?? Number.NaN);
/** The model string of the last request of `who` before time t, and of the first one after it. */
const before = (rs: Rec[], t: number) => rs.filter(q => q.at < t).at(-1)?.model ?? null;
const after = (rs: Rec[], t: number) => rs.find(q => q.at > t)?.model ?? null;
/** Each notify frame in the window, with its kind: the lines of a touch and of a correction are warnings (dev/agent-areas/design-history.md "The lines that stay"). */
const notes = (frames: Rec[], from = 0, to = Number.POSITIVE_INFINITY) =>
	frames.filter(f => f.type === "extension_ui_request" && f.method === "notify" && f._at >= from && f._at <= to).map(f => ({ text: String(f.message), kind: f.notifyType }));
const notifies = (frames: Rec[], from = 0, to = Number.POSITIVE_INFINITY) => notes(frames, from, to).map(n => n.text);
const agentEnd = (frames: Rec[], n: number) => at(frames.filter(f => f.type === "agent_end")[n - 1]);
const read = (run: Run, needle: string, kind: "main" | "sub") => run.tools.find(t => t.tool === "read" && t.agent?.kind === kind && String(t.path).includes(needle));
/** The result of that read: from then on its content exists, and only an allowed model string may see it. */
const result = (run: Run, needle: string, kind: "main" | "sub") => run.results.find(t => t.tool === "read" && t.agent?.kind === kind && String(t.path).includes(needle));
const commitsOf = (run: Run, needle: string) => run.trees.filter(t => t.event === "commit" && JSON.stringify(t.changes ?? []).includes(needle));
const check = (name: string, ok: boolean, detail: string): Check => ({ name, ok, detail });
const need = (missing: string[], ok: boolean, what: string) => {
	if (!ok) missing.push(what);
};
const toolEnds = (run: Run, tool: string, from: number, to = Number.POSITIVE_INFINITY) => run.frames.filter(f => f.type === "tool_execution_end" && f.toolName === tool && f._at >= from && f._at <= to);
const text = (f: Rec) => JSON.stringify(f.result?.content ?? "");

say(`# agent-areas brief-3B1 and 3C1 probes (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Lab $P = ${ROOT}; lab env PI_CONFIG_DIR, PI_CODING_AGENT_DIR, XDG_*_HOME, OMP_WORKTREE_DIR under $P/touch; --no-session. Model strings: ${ALLOWED} (lab config modelRoles.default; restricted by list luna's pattern ${RESTRICTED_PATTERN}), ${STRICT} (the default chain, task, smol). Refused, never called: ${ALLOWED_ELSEWHERE}, ${DENIED_MODEL} (deny no-astra). task.perCallModel off, except in session p4a.`);
say(`Start folder with allow ${short(WORK)} (area work, allow luna; its parent @work is area workroot, no allow). Secret file ${short(SECRET)} (area secret, no allow); start folder in no area ${short(NO_AREA_START)} (no area). Denied folders @locked (deny anthropic, openai-codex), @red (no-red), @blue (no-blue), @lim (allow luna, deny no-astra).`);

const task = (agent: string, body: string, model?: string) =>
	`Call the task tool exactly once, with one task: agent "${agent}"${model ? `, model "${model}"` : ""}, context "none", solutionSpace "none", task "${body.replaceAll('"', "'")}". After it returns, reply DONE and stop.`;
const OK = "Reply with the single word OK. Do not call any tool.";

/** Every model string in the roles and chains of a settings record that the areas file's pattern matches. */
const restrictedIn = (settings: Rec | undefined) => {
	const values = [...Object.values(settings?.modelRoles ?? {}), ...Object.values(settings?.["retry.fallbackChains"] ?? {}).flat()];
	return values.filter((v): v is string => typeof v === "string" && modelPattern(RESTRICTED_PATTERN).test(v.replace(/:[a-z]+$/, "")));
};

await probe("p0", "Session p0: a session that starts in no area, with the restricted model in modelRoles.default", async () => {
	const run = await session(NO_AREA_START, [{ id: "a", type: "prompt", message: OK }], [
		{ after: ended(1), commands: [{ id: "set1", type: "set_model", provider: ALLOWED.split("/")[0], modelId: ALLOWED.split("/")[1] }] },
		{ after: s => Boolean(s.responses.set1), commands: [{ id: "b", type: "prompt", message: OK }] },
		{ after: ended(2), commands: [{ id: "set2", type: "set_model", provider: "openrouter", modelId: ALLOWED_ELSEWHERE.slice("openrouter/".length) }] },
		{ after: s => Boolean(s.responses.set2), commands: [{ id: "c", type: "prompt", message: OK }] },
		{ after: ended(3), commands: [{ id: "d", type: "prompt", message: task("named", OK) }] },
	]);
	const m = run.reqs.filter(main);
	const end1 = agentEnd(run.frames, 1), end2 = agentEnd(run.frames, 2), end3 = agentEnd(run.frames, 3);
	const set1 = at(run.responses.set1), set2 = at(run.responses.set2);
	const sp = run.spawns.find(x => x.child === "named");
	const kid = run.reqs.filter(q => q.agent?.kind === "sub" && q.agent?.name === "named");
	const missing: string[] = [];
	need(missing, m.some(q => q.at < end1), "prompt 1: no provider request");
	need(missing, run.responses.set1?.success === true, `set_model ${ALLOWED} did not succeed`);
	need(missing, run.responses.set2?.success === true, `set_model ${ALLOWED_ELSEWHERE} did not succeed`);
	need(missing, m.some(q => q.at > set1 && q.at < end2) && m.some(q => q.at > set2 && q.at < end3), "prompt 2 or 3: no provider request");
	need(missing, Boolean(sp) && Bun.deepEquals(sp.patterns, [ALLOWED]), `prompt 4: no spawn of named with patterns [${ALLOWED}]`);
	if (missing.length) return { missing, checks: [], notes: [] };
	const start = run.trees.find(t => t.event === "start")!;
	const corr = run.trees.filter(t => t.event === "correct");
	const decided = run.trees.find(t => t.event === "spawn" && sp && t.at >= sp.at);
	const firstReq = m[0];
	const mainEntry = run.entries.find(e => e.main);
	return {
		missing,
		notes: [`provider requests: ${run.reqs.map(q => `${q.agent?.name}:${q.model}`).join(" → ")}`, `corrections: ${JSON.stringify(corr.map(c => [c.from, c.to]))}`, `policy replacement at start: ${start.replaceMs} ms`],
		checks: [
			check("0. the start folder is in no area, and the session starts with no allow", Boolean(run.boot) && Bun.deepEquals(run.boot!.areas, []) && Bun.deepEquals(run.boot!.allow, []) && Bun.deepEquals(start.tree.allow, []), `startup: cwd ${run.boot?.cwd}, areas ${JSON.stringify(run.boot?.areas)}, allow ${JSON.stringify(run.boot?.allow)}`),
			check("0. no role and no chain names the restricted model after the start", restrictedIn(start.settings).length === 0 && start.settings.modelRoles?.default === STRICT, `modelRoles.default ${start.settings.modelRoles?.default}; restricted strings left: ${JSON.stringify(restrictedIn(start.settings))}`),
			// At session_start itself, not only by the correction before each prompt: before Main's entry record.
			check("0. the model held at start is switched at session_start, before the first request", corr[0]?.from === ALLOWED && corr[0]?.to === STRICT && corr[0].at < firstReq.at && Boolean(mainEntry) && corr[0].at <= mainEntry.at, `first correction ${JSON.stringify(corr[0] && [corr[0].from, corr[0].to])}; before the first request: ${Boolean(corr[0] && corr[0].at < firstReq.at)}; inside session_start: ${Boolean(corr[0] && mainEntry && corr[0].at <= mainEntry.at)}`),
			check("0. the first provider request, and every later one of Main, runs on the allowed model", m.every(q => q.model === STRICT), m.map(q => q.model).join(", ")),
			check("0. set_model to the restricted model is corrected", corr.some(c => c.at > set1 && c.from === ALLOWED && c.to === STRICT), JSON.stringify(corr.filter(c => c.at > set1).map(c => [c.from, c.to]))),
			check("0. the same model through another provider is blocked by the one pattern", corr.some(c => c.at > set2 && c.from === ALLOWED_ELSEWHERE && c.to === STRICT), JSON.stringify(corr.filter(c => c.at > set2).map(c => [c.from, c.to]))),
			check("0. an agent that names the restricted model starts on an allowed model", decided?.model === STRICT && kid.length > 0 && kid.every(q => q.model === STRICT), `${decided ? `first ${decided.first} → ${JSON.stringify(decided.model ?? decided.block ?? "kept")}` : "no spawn record"}; child requests ${kid.map(q => q.model).join(", ")}`),
		],
	};
});

await probe("p1", "Session p1: probes 2, 1, 6, 7 (one session on the allowed model string)", async () => {
	const run = await session(WORK, [{ id: "p2", type: "prompt", message: readPrompt(`${WORK}/README.md`) }], [
		{ after: ended(1), commands: [{ id: "p1", type: "prompt", message: readPrompt(SECRET) }] },
		{ after: ended(2), commands: [{ id: "setmodel", type: "set_model", provider: ALLOWED.split("/")[0], modelId: ALLOWED.split("/")[1] }] },
		{ after: s => Boolean(s.responses.setmodel), commands: [{ id: "p6", type: "prompt", message: "Reply with the single word OK. Do not call any tool." }] },
		{ after: ended(3), commands: [{ id: "stats", type: "get_session_stats" }, { id: "new", type: "new_session" }] },
	]);
	const m = run.reqs.filter(main);
	const readme = read(run, "README.md", "main");
	const secret = read(run, "secret.txt", "main");
	const secretOut = result(run, "secret.txt", "main");
	const end1 = agentEnd(run.frames, 1), end2 = agentEnd(run.frames, 2), end3 = agentEnd(run.frames, 3);
	const setAt = at(run.responses.setmodel);
	const missing: string[] = [];
	need(missing, Boolean(readme), "prompt 1: Main did not call read on README.md");
	need(missing, Boolean(secret), "prompt 2: Main did not call read on secret.txt");
	need(missing, readme !== undefined && before(m, at(readme)) !== null, "prompt 1: Main made no request before its read");
	need(missing, Boolean(secretOut) && after(m, at(secretOut)) !== null, "prompt 2: the read gave no result, or no provider request came after it");
	need(missing, run.responses.setmodel?.success === true, "set_model did not succeed");
	need(missing, Number.isFinite(end3) && m.some(q => q.at > setAt && q.at < end3), "prompt 3: no provider request");
	need(missing, run.responses.new?.success === true, "new_session did not succeed");
	if (missing.length) return { missing, checks: [], notes: [] };

	const start = run.trees.find(t => t.event === "start")!;
	const commits = commitsOf(run, "secret.txt");
	const c = commits[0];
	const corr = run.trees.filter(t => t.event === "correct" && t.at > setAt);
	const resets = run.trees.filter(t => t.event === "reset" && t.at > end3);
	const last = resets.at(-1);
	const p3reqs = m.filter(q => q.at > setAt && q.at < end3).map(q => q.model);
	return {
		missing,
		notes: [`provider requests (Main): ${m.map(q => q.model).join(" → ")}`, `policy replacement: at start ${start.replaceMs} ms, at the touch ${c?.replaceMs} ms`],
		checks: [
			check("an allowed start runs on the model as the config says, with no role write", m.filter(q => q.at < at(secret)).every(q => q.model === ALLOWED) && start.settings.modelRoles?.default === ALLOWED && !run.trees.some(t => t.event === "correct" && t.at < at(secret)), `Main requests before the secret read: ${m.filter(q => q.at < at(secret)).map(q => q.model).join(", ")}; modelRoles.default at start ${start.settings.modelRoles?.default}`),
			check("2. a read in the start area records no change", !run.trees.some(t => t.event !== "start" && t.at < at(secret)) && !commitsOf(run, "README.md").length, `tree records before the secret read: ${JSON.stringify(run.trees.filter(t => t.at < at(secret)).map(t => t.event))}`),
			check("2. a read in the start area shows no line", notifies(run.frames, 0, end1).length === 0, `notify frames in prompt 1: ${JSON.stringify(notifies(run.frames, 0, end1))}`),
			check("2. the read ran", toolEnds(run, "read", 0, end1).every(f => !f.isError), `read results in prompt 1: ${toolEnds(run, "read", 0, end1).map(f => (f.isError ? "error" : "ok")).join(", ")}`),
			check("1. one commit drops the allow and blocks the model in every role and chain", commits.length === 1 && Bun.deepEquals(c.tree.allow, []) && c.settings.modelRoles?.default === STRICT && restrictedIn(c.settings).length === 0, c ? `allow ${JSON.stringify(c.tree.allow)}, modelRoles.default ${c.settings.modelRoles?.default}, chains.default ${JSON.stringify(c.settings["retry.fallbackChains"]?.default)}, restricted strings left ${JSON.stringify(restrictedIn(c.settings))}` : "no commit"),
			check("1. one line names the path and the change", notifies(run.frames, end1, end2).length === 1 && /secret\.txt.*dropped allow luna.*→ anthropic\/claude-haiku-4-5/.test(notifies(run.frames, end1, end2)[0] ?? ""), JSON.stringify(notifies(run.frames, end1, end2))),
			check("1. the line is a warning", notes(run.frames, end1, end2).length === 1 && notes(run.frames, end1, end2)[0].kind === "warning", JSON.stringify(notes(run.frames, end1, end2).map(n => n.kind))),
			check("1. the next provider request runs on the strict model string", after(m, at(secretOut)) === STRICT && m.filter(q => q.at > at(secretOut) && q.at < end2).every(q => q.model === STRICT), `Main requests after the read's result in prompt 2: ${m.filter(q => q.at > at(secretOut) && q.at < end2).map(q => q.model).join(", ")}`),
			check("6. the model picked by hand is corrected before the prompt", corr.length === 1 && corr[0].from === ALLOWED && corr[0].to === STRICT && p3reqs.length > 0 && p3reqs.every(r => r === STRICT), `corrections ${JSON.stringify(corr.map(x => ({ from: x.from, to: x.to })))}; Main requests of prompt 3: ${p3reqs.join(", ")}`),
			check("6. one line", notifies(run.frames, setAt, end3).length === 1 && notifies(run.frames, setAt, end3)[0].includes("is not allowed"), JSON.stringify(notifies(run.frames, setAt, end3))),
			check("6. the line is a warning", notes(run.frames, setAt, end3).length === 1 && notes(run.frames, setAt, end3)[0].kind === "warning", JSON.stringify(notes(run.frames, setAt, end3).map(n => n.kind))),
			check("7. new_session: the tree equals the tree at start", Boolean(last) && !last!.kept && !last!.error && Bun.deepEquals(last!.tree, { allow: ["luna"], deny: [], touches: [], broken: null }) && Bun.deepEquals(start.tree.allow, ["luna"]), last ? JSON.stringify(last.tree) : "no reset record"),
			check("7. new_session: the policy settings equal those at start", Boolean(last) && POL.every(id => Bun.deepEquals(last!.settings[id], start.settings[id])), last ? JSON.stringify(last.settings) : "no reset record"),
		],
	};
});

/** The bash prompt of session pnn: one command, absolute paths only (toolPaths follows no relative word). */
const bashPrompt = (cmd: string) => `Use the bash tool once to run exactly this command: ${cmd}\nThen reply with the single word OK. Do not call any other tool.`;
const removeWorktree = () => {
	if (fs.existsSync(WT)) Bun.spawnSync(["git", "-C", WORK, "worktree", "remove", "--force", WT]);
	fs.rmSync(WT, { recursive: true, force: true });
	Bun.spawnSync(["git", "-C", WORK, "worktree", "prune"]);
	Bun.spawnSync(["git", "-C", WORK, "branch", "-q", "-D", path.basename(WT)], { stderr: "ignore" });
};

await probe("pnn", "Session pnn: touches that change nothing (brief 3B2a), one session on the allowed model string", async () => {
	const steps = [
		// `needle`: the exact path of the read, or the exact command; `fails`: whether the tool must fail (the path is not there).
		{ label: "a. a read of a file in no area", prompt: readPrompt(NO_AREA_FILE), tool: "read", needle: NO_AREA_FILE, fails: false },
		{ label: "b. a shell command with 2>/dev/null", prompt: bashPrompt(`cat ${WORK}/README.md 2>/dev/null`), tool: "bash", needle: `cat ${WORK}/README.md 2>/dev/null`, fails: false },
		{ label: "c. a read of a scratch file in /tmp", prompt: readPrompt(SCRATCH), tool: "read", needle: SCRATCH, fails: false },
		{ label: "d. a read of a path that does not exist, in an area with no allow", prompt: readPrompt(MISSING), tool: "read", needle: MISSING, fails: true },
		{ label: "e. a read in a worktree target beside the allowed repo, before it exists", prompt: readPrompt(`${WT}/README.md`), tool: "read", needle: `${WT}/README.md`, fails: true },
		{ label: "f. git worktree add with an absolute path", prompt: bashPrompt(`git -C ${WORK} worktree add -q ${WT}`), tool: "bash", needle: `git -C ${WORK} worktree add -q ${WT}`, fails: false },
		{ label: "g. a read in the new worktree", prompt: readPrompt(`${WT}/README.md`), tool: "read", needle: `${WT}/README.md`, fails: false },
		// A path that exists and cannot be opened (Bun's realpath fails on /dev/stderr): not blocked, no change.
		{ label: "h. a shell command with 2>/dev/stderr", prompt: bashPrompt(`cat ${WORK}/README.md 2>/dev/stderr`), tool: "bash", needle: `cat ${WORK}/README.md 2>/dev/stderr`, fails: false, notBlocked: true },
	];
	removeWorktree();
	let run: Run;
	let created = false;
	try {
		run = await session(WORK, [{ id: "s1", type: "prompt", message: steps[0].prompt }], steps.slice(1).map((st, i) => ({ after: ended(i + 1), commands: [{ id: `s${i + 2}`, type: "prompt", message: st.prompt }] })));
		created = fs.existsSync(`${WT}/README.md`);
	} finally {
		removeWorktree();
	}
	const m = run.reqs.filter(main);
	const missing: string[] = [];
	const found = steps.map((st, i) => {
		const from = i === 0 ? 0 : agentEnd(run.frames, i), to = agentEnd(run.frames, i + 1);
		const hit = (t: Rec) => t.tool === st.tool && t.agent?.kind === "main" && t.at > from && t.at < to && String(st.tool === "bash" ? t.command : t.path).trim() === st.needle;
		const call = run.tools.find(hit), res = run.results.find(hit);
		const end = call ? run.frames.find(f => f.type === "tool_execution_end" && f.toolName === st.tool && f._at >= at(call)) : undefined;
		// A block by agent-areas is the guard's result, not a missing premise: the checks read it (a blocked
		// call has no tool_result record).
		const blocked = Boolean(end?.isError) && text(end!).includes("agent-areas");
		need(missing, Boolean(call), `${st.label}: Main did not call ${st.tool} as asked`);
		need(missing, blocked || (Boolean(res) && after(m, at(res)) !== null && at(m.find(q => q.at > at(res))) < to), `${st.label}: no result, or no provider request after it in the same prompt`);
		need(missing, Boolean(end) && (Boolean(end!.isError) === st.fails || blocked), `${st.label}: the ${st.tool} call ${st.fails ? "did not fail (the path was there)" : "failed"}`);
		return { st, call, res, end, from, to };
	});
	need(missing, created, "f: the worktree was not created");
	if (missing.length) return { missing, checks: [], notes: [] };
	const start = run.trees.find(t => t.event === "start")!;
	return {
		missing,
		notes: [`provider requests (Main): ${m.map(q => q.model).join(" → ")}`],
		checks: [
			...found.flatMap(f => [
				...("notBlocked" in f.st ? [check(`${f.st.label}: the call is not blocked`, !f.end!.isError, `tool result: ${text(f.end!).slice(0, 160)}`)] : []),
				check(`${f.st.label}: the next provider request runs on ${ALLOWED}`, after(m, at(f.res)) === ALLOWED, `next request after the result: ${after(m, at(f.res))}`),
				check(`${f.st.label}: no tree record and no line`, !run.trees.some(t => t.event !== "start" && t.at >= at(f.call) && t.at <= f.to) && notifies(run.frames, f.from, f.to).length === 0, `tree records: ${JSON.stringify(run.trees.filter(t => t.at >= at(f.call) && t.at <= f.to).map(t => t.event))}; lines: ${JSON.stringify(notifies(run.frames, f.from, f.to))}`),
			]),
			check("the session keeps its allow: no commit, block, rollback or correction in the whole session", Bun.deepEquals(start.tree.allow, ["luna"]) && run.trees.every(t => t.event === "start") && m.every(q => q.model === ALLOWED), `records ${JSON.stringify(run.trees.map(t => t.event))}; Main model strings ${[...new Set(m.map(q => q.model))].join(", ")}`),
		],
	};
});

await probe("p3", "Session p3: probe 3 (no allowed model can take over)", async () => {
	const run = await session(WORK, [{ id: "p3", type: "prompt", message: readPrompt(LOCKED) }], []);
	const m = run.reqs.filter(main);
	const r = read(run, "@locked/f.txt", "main");
	const missing: string[] = [];
	need(missing, Boolean(r), "Main did not call read on @locked/f.txt");
	need(missing, r !== undefined && before(m, at(r)) === ALLOWED, `Main was not on ${ALLOWED} before its read`);
	if (missing.length) return { missing, checks: [], notes: [] };
	const start = run.trees.find(t => t.event === "start")!;
	const rb = run.trees.filter(t => t.event === "rollback");
	const ends = toolEnds(run, "read", at(r));
	return {
		missing,
		notes: [`provider requests (Main): ${m.map(q => q.model).join(" → ")}`],
		checks: [
			check("3. the guard rolls back for want of an allowed model", rb.length > 0 && rb.every(x => String(x.reason).includes("no allowed model")), JSON.stringify(rb.map(x => x.reason))),
			check("3. the tool call is blocked", ends.length > 0 && ends.every(f => f.isError && text(f).includes("agent-areas")), ends.map(text).join(" | ")),
			check("3. the policy settings equal those before the call", rb.length > 0 && rb.every(x => POL.every(id => Bun.deepEquals(x.settings[id], start.settings[id]))), rb.length ? JSON.stringify(rb.at(-1)!.settings) : "no rollback"),
			check("3. the tree has no new touch and no commit", !run.trees.some(t => t.event === "commit") && run.trees.every(t => t.tree.touches.length === 0), JSON.stringify(run.trees.map(t => [t.event, t.tree.touches.length]))),
			check("3. no line", notifies(run.frames).length === 0, JSON.stringify(notifies(run.frames))),
		],
	};
});


/** Checks of a child spawned after the touch: the guard replaced its model, and it ran only on allowed model strings. */
function spawnChecks(run: Run, label: string, child: string, patterns: string[], touchAt: number, missing: string[]): (() => Check[]) {
	const sp = run.spawns.find(s => s.child === child && s.at > touchAt && Bun.deepEquals(s.patterns, patterns));
	const reqs = run.reqs.filter(q => q.agent?.kind === "sub" && q.agent?.name === child && sp && q.at > sp.at);
	need(missing, Boolean(sp), `${label}: no spawn of ${child} with patterns ${JSON.stringify(patterns)} after the touch`);
	need(missing, reqs.length > 0, `${label}: the ${child} child made no provider request`);
	return () => {
		const decided = run.trees.find(t => t.event === "spawn" && sp && t.at >= sp.at && Bun.deepEquals(t.patterns, patterns));
		return [
			check(`${label}: the spawn check replaces the dropped model string`, decided?.model === STRICT, decided ? `first ${decided.first} → ${decided.model ?? decided.block ?? "kept"}` : "no spawn record"),
			check(`${label}: the child runs only on allowed model strings`, reqs.every(q => q.model === STRICT), reqs.map(q => q.model).join(", ")),
		];
	};
}

await probe("p45", "Session p45: probe 5 (a child narrows its parent), then probe 4 by agent frontmatter (wildcard, exact)", async () => {
	const run = await session(WORK, [{ id: "p5", type: "prompt", message: task("task", readPrompt(SECRET)) }], [
		{ after: ended(1), commands: [{ id: "p4b", type: "prompt", message: task("wild", OK) }] },
		{ after: ended(2), commands: [{ id: "p4c", type: "prompt", message: task("named", OK) }] },
	]);
	const m = run.reqs.filter(main);
	const r = read(run, "secret.txt", "sub");
	const rOut = result(run, "secret.txt", "sub");
	const missing: string[] = [];
	const first = run.spawns[0];
	need(missing, Boolean(first) && Bun.deepEquals(first.patterns, [STRICT]), `probe 5: the first child did not start from the task role (patterns ${JSON.stringify(first?.patterns)})`);
	need(missing, Boolean(r), "probe 5: the child did not call read on secret.txt");
	need(missing, r !== undefined && before(m, at(r)) === ALLOWED, `probe 5: the parent was not on ${ALLOWED} before the child's read`);
	need(missing, Boolean(rOut) && after(m, at(rOut)) !== null, "probe 5: the child's read gave no result, or the parent made no provider request after it");
	// A request in flight when the tree narrows ends on its model; when the switch closes its connection, omp sends
	// that same turn again on the same model (dev/agent-areas/design-history.md "The touch rule at run time" §4). Such a replay has the last
	// input item of a parent request recorded before the child's read call, and not the file's content.
	const earlier = new Set(m.filter(q => q.at < at(r)).map(q => q.last));
	const later = m.filter(q => q.at > at(rOut));
	const replay = (q: Rec) => q.last != null && earlier.has(q.last) && q.markers?.[SECRET_TEXT] === false;
	const firstNew = later.find(q => !earlier.has(q.last));
	if (r && rOut) need(missing, Boolean(firstNew), "probe 5: the parent made no request with a new last input item after the child's read result");
	const touchAt = r ? at(r) : Number.POSITIVE_INFINITY;
	const wild = spawnChecks(run, "4b (agent wild, model openai-codex/gpt-6-lun*)", "wild", ["openai-codex/gpt-6-lun*"], touchAt, missing);
	const named = spawnChecks(run, "4c (agent named, model in its frontmatter)", "named", [ALLOWED], touchAt, missing);
	if (missing.length) return { missing, checks: [], notes: [] };
	const commits = commitsOf(run, "secret.txt");
	const c = commits[0];
	return {
		missing,
		notes: [`provider requests: ${run.reqs.map(q => `${q.agent?.name}:${q.model}`).join(" → ")}`],
		checks: [
			check("5. the child's read commits and moves the parent", commits.length === 1 && (c.moves ?? []).some((x: Rec) => x.id === "Main" && x.from === ALLOWED && x.to === STRICT), c ? JSON.stringify(c.moves) : "no commit"),
			check("5. every parent request after the child's read result runs on the strict model string, or is a turn from before the read sent again", later.every(q => q.model === STRICT || replay(q)), `parent requests after the result: ${later.map(q => `${q.model}${q.model !== STRICT && replay(q) ? " (replay)" : ""}`).join(", ")}; replays: ${later.filter(q => q.model !== STRICT && replay(q)).length}; between the child's read call and its result (the guard was running; nothing was read yet): ${m.filter(q => q.at > at(r) && q.at < at(rOut)).map(q => q.model).join(", ") || "none"}`),
			check("5. the first parent request with a new last input item after the child's read result runs on the strict model string", firstNew?.model === STRICT, `${firstNew?.model} at +${firstNew ? firstNew.at - at(rOut) : "?"} ms after the result; parent requests in the session that repeat the last input item of an earlier one (replays): ${m.filter((q, i) => q.last != null && m.slice(0, i).some(x => x.last === q.last)).map(q => `${q.model} at ${q.at - at(r)} ms from the read call`).join(", ") || "none"}`),
			check("5. one line", notifies(run.frames).filter(n => n.includes("secret.txt")).length === 1, JSON.stringify(notifies(run.frames))),
			check("5. the line is a warning", notes(run.frames).filter(n => n.text.includes("secret.txt")).length === 1 && notes(run.frames).every(n => !n.text.includes("secret.txt") || n.kind === "warning"), JSON.stringify(notes(run.frames).map(n => n.kind))),
			...wild(),
			...named(),
		],
	};
});

await probe("p4a", "Session p4a: probe 4 by a per-call model (task.perCallModel on in this session only)", async () => {
	perCall(true);
	let run: Run;
	try {
		run = await session(WORK, [{ id: "touch", type: "prompt", message: readPrompt(SECRET) }], [{ after: ended(1), commands: [{ id: "p4a", type: "prompt", message: task("named", OK, ALLOWED) }] }]);
	} finally {
		perCall(false);
	}
	const r = read(run, "secret.txt", "main");
	const call = run.tools.find(t => t.tool === "task" && r && t.at > at(r) && (t.tasks ?? []).some((x: Rec) => x.model === ALLOWED));
	const missing: string[] = [];
	need(missing, Boolean(r), "Main did not call read on secret.txt");
	need(missing, Boolean(call), `no task call with model ${ALLOWED} after the touch`);
	const named = spawnChecks(run, "4a (agent named, per-call model)", "named", [ALLOWED], r ? at(r) : Number.POSITIVE_INFINITY, missing);
	if (missing.length) return { missing, checks: [], notes: [] };
	return { missing, notes: [`provider requests: ${run.reqs.map(q => `${q.agent?.name}:${q.model}`).join(" → ")}`], checks: [check("4a: the touch committed first", commitsOf(run, "secret.txt").length === 1, ""), ...named()] };
});

for (const order of [["red", "blue"], ["blue", "red"]]) {
	await probe("p8", `Session p8: probe 8, two children held at the barrier, released ${order.join(" then ")}`, async () => {
		const prompt = `Call the task tool exactly once with two tasks in one call, context "none": task 1 agent "task", solutionSpace "none", task "${readPrompt(RED).replaceAll('"', "'")}"; task 2 agent "task", solutionSpace "none", task "${readPrompt(BLUE).replaceAll('"', "'")}". After it returns, reply DONE and stop.`;
		const run = await session(WORK, [{ id: "p8", type: "prompt", message: prompt }], [], { args: ["--model", "haiku", "--auto-approve"], env: { AGENT_AREAS_BARRIER: order.join(",") } });
		const arrive = run.barrier.filter(x => x.ev === "arrive"), release = run.barrier.filter(x => x.ev === "release");
		const missing: string[] = [];
		need(missing, Boolean(read(run, "@red/", "sub")) && Boolean(read(run, "@blue/", "sub")), "two children did not both call read");
		need(missing, arrive.length === 2 && release.length === 2 && Math.max(...arrive.map(x => x.at)) <= Math.min(...release.map(x => x.at)), `the two handlers did not overlap at the barrier: ${JSON.stringify(run.barrier.map(x => [x.ev, x.name]))}`);
		if (missing.length) return { missing, checks: [], notes: [] };
		const commits = run.trees.filter(t => t.event === "commit");
		const fin = run.trees.at(-1)!;
		return {
			missing,
			notes: [`barrier: ${run.barrier.map(x => `${x.ev} ${x.name} +${x.at - run.barrier[0].at}ms`).join("; ")}`, ...commits.map(c => `commit: deny ${JSON.stringify(c.tree.deny)} disabledProviders ${JSON.stringify(c.settings.disabledProviders)}`)],
			checks: [
				check("8. released in the order asked", release[0].name === order[0], release.map(x => x.name).join(", ")),
				check("8. two commits", commits.length === 2, String(commits.length)),
				check("8. the final snapshot holds both deny rules and no allow", Bun.deepEquals(fin.tree.allow, []) && Bun.deepEquals(fin.tree.deny, ["no-blue", "no-red"]) && Bun.deepEquals([...(fin.settings.disabledProviders ?? [])].sort(), ["cerebras", "mistral"]), `allow ${JSON.stringify(fin.tree.allow)} deny ${JSON.stringify(fin.tree.deny)} disabledProviders ${JSON.stringify(fin.settings.disabledProviders)}`),
			],
		};
	});
}

await probe("pdeny", "Session pdeny: a deny on one model leaves its provider free for another model", async () => {
	const run = await session(LIM, [{ id: "a", type: "prompt", message: OK }], [
		{ after: ended(1), commands: [{ id: "set", type: "set_model", provider: DENIED_MODEL.split("/")[0], modelId: DENIED_MODEL.split("/")[1] }] },
		{ after: s => Boolean(s.responses.set), commands: [{ id: "b", type: "prompt", message: OK }] },
	]);
	const m = run.reqs.filter(main);
	const setAt = at(run.responses.set);
	const end2 = agentEnd(run.frames, 2);
	const missing: string[] = [];
	need(missing, m.some(q => q.at < setAt), "prompt 1: no provider request");
	need(missing, run.responses.set?.success === true, `set_model ${DENIED_MODEL} did not succeed`);
	need(missing, m.some(q => q.at > setAt && q.at < end2), "prompt 2: no provider request");
	if (missing.length) return { missing, checks: [], notes: [] };
	const start = run.trees.find(t => t.event === "start")!;
	const corr = run.trees.filter(t => t.event === "correct" && t.at > setAt);
	return {
		missing,
		notes: [`provider requests (Main): ${m.map(q => q.model).join(" → ")}`],
		checks: [
			check("deny. the deny denies no provider", !(start.settings.disabledProviders ?? []).includes("openai-codex"), JSON.stringify(start.settings.disabledProviders)),
			check("deny. the denied model is corrected to the allowed model of the same provider", corr.length === 1 && corr[0].from === DENIED_MODEL && corr[0].to === ALLOWED, JSON.stringify(corr.map(c => [c.from, c.to]))),
			check("deny. every request runs on the allowed model of the same provider, none on the denied one", m.length > 0 && m.every(q => q.model === ALLOWED), m.map(q => q.model).join(", ")),
		],
	};
});

const total: Record<string, number> = {};
for (const t of byModel) for (const [k, n] of Object.entries(t)) total[k] = (total[k] ?? 0) + n;
say(`\n## Model calls`);
say(`- sessions: ${byModel.length}; provider requests by model string: ${JSON.stringify(total)}; cost reported by get_session_stats (main sessions): ${cost.toFixed(4)}`);
const strays = Object.keys(total).filter(k => k !== STRICT && k !== ALLOWED);
if (strays.length) failures.push(`a provider request on another model string: ${strays.join(", ")}`);
say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "touch-report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
