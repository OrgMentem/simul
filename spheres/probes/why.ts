#!/usr/bin/env bun
// Brief 4A probes: `/why` in a running omp, in a scratch lab under /tmp/simul-spheres-probe.
//   bun probes/why.ts [rpc nofile tui]     (sessions; none given: all)
// Model strings: ALLOWED (the lab config's modelRoles.default, restricted by the restricted list's pattern, allowed in
// WORK) and STRICT (the default chain). The command itself must make no provider request: every check of that
// reads the observer's provider-request records. A command is sent only after get_available_commands lists it
// (an unknown slash command is a prompt to a model). The report's marker is the restricted list's name, which only the
// spheres file and the report hold; the observer records whether each provider request's payload holds it.
// Each check is printed PASS or FAIL; the script exits 1 on any failure. Writes $P/why-report.md.
import * as fs from "node:fs";
import * as path from "node:path";
import { modelPattern } from "../src/index.ts";
import { lines, makeLab, plain, reset, ROOT, rpc, type RpcCommand, screen, tui, write } from "./lab.ts";

export const STRICT = "anthropic/claude-haiku-4-5";
export const ALLOWED = "openai-codex/gpt-6-luna";
const RESTRICTED_PATTERN = "*/gpt-6-luna";
/** The restricted list's name: in the spheres file and in the report, nowhere else the model can see. */
const MARK = "lunaallow7f3a";
const ATTEMPTS = 3;
const COLS = 240, ROWS = 60;
const only = process.argv.slice(2);
const out: string[] = [];
const failures: string[] = [];
const say = (s = "") => (out.push(s), console.log(s));

const lab = makeLab("why", {
	config: {
		startup: { setupWizard: false },
		modelRoles: { default: ALLOWED, task: STRICT, smol: STRICT },
		retry: { fallbackChains: { default: [STRICT], task: [], smol: [] } },
		task: { perCallModel: "off" },
	},
});
const H = lab.home;
const WORK = `${H}/@work/proj`;
const SECRET = `${H}/@secret/secret.txt`;
const BUNDLE = `${H}/@work/.agents`;
for (const f of [`${WORK}/README.md`, SECRET]) write(f, `contents of ${path.basename(f)}\n`);
write(path.join(BUNDLE, "skills", "why-probe-skill", "SKILL.md"), "---\nname: why-probe-skill\ndescription: Probe skill. Use for nothing.\n---\n\n# x\n");
const SPHERES_FILE = {
	version: 2,
	owner: "tools",
	spheres: [
		{ name: "workroot", projects_folder: `${H}/@work`, deny: ["workroot-remove"] },
		{ name: "work", projects_folder: WORK, allow: [MARK] },
		{ name: "secret", projects_folder: `${H}/@secret`, deny: ["no-astra"] },
	],
	lists: { [MARK]: { restricted: true, items: [`model:${RESTRICTED_PATTERN}`] }, "no-astra": { items: ["model:openai-codex/gpt-6-astra"] }, "workroot-remove": { items: ["skill:never-there"] } },
	
};
const writeSpheresFile = (reg: unknown) => {
	fs.mkdirSync(path.dirname(lab.spheresFile), { recursive: true });
	if (reg === undefined) fs.rmSync(lab.spheresFile, { force: true });
	else fs.writeFileSync(lab.spheresFile, `${JSON.stringify(reg, null, 2)}\n`);
};
const env = { SIMUL_SPHERES_MARKERS: MARK };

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
const need = (missing: string[], ok: boolean, what: string) => void (ok || missing.push(what));
const short = (s: string) => s.replaceAll(`/private${ROOT}`, "$P").replaceAll(ROOT, "$P");
const byModel: Record<string, number> = {};
const count = () => {
	for (const q of lines(lab.requests)) byModel[q.model] = (byModel[q.model] ?? 0) + 1;
};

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
		for (const n of o.notes) say(`- ${short(n)}`);
		for (const c of o.checks) {
			say(`- ${c.ok ? "PASS" : "FAIL"} ${c.name}: ${short(c.detail)}`);
			if (!c.ok) failures.push(`${key}: ${c.name}`);
		}
		return;
	}
}

const readPrompt = (file: string) => `Use the read tool once on ${file}. Then reply with the single word OK. Do not call any other tool.`;
const OK = "Reply with the single word OK. Do not call any tool.";
const ended = (n: number) => (s: { frames: Rec[] }) => s.frames.filter(f => f.type === "agent_end").length >= n;
const at = (x: Rec | undefined) => Number(x?._at ?? x?.at ?? Number.NaN);
const listed = (r: Rec | undefined, name: string) => ((r?.data?.commands ?? []) as Rec[]).some(c => c.name === name);
const prompt = (id: string, message: string): RpcCommand => ({ id, type: "prompt", message });
const json = (f: Rec | undefined) => {
	try {
		return JSON.parse(String(f?.message));
	} catch {
		return undefined;
	}
};
/** The pool models a pattern matches, from get_available_models (`provider/id`, as the rule matches a pool model). */
const matched = (models: Rec[], pattern: string) => models.map(m => `${m.provider}/${m.id}`).filter(s => modelPattern(pattern).test(s));

say(`# simul-spheres brief-4A probes: /why (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Lab $P/why under ${ROOT}; start folder @work/proj (sphere work, allow ${MARK} allows ${RESTRICTED_PATTERN}); @secret is sphere secret (no allow, deny no-astra). Models: ${ALLOWED} (config default, restricted), ${STRICT} (default chain).`);

await probe("rpc", "Session rpc: /why, /why --json and /why --models over RPC, before and after a touch", async () => {
	writeSpheresFile(SPHERES_FILE);
	reset(lab);
	const cmds = ["why1", "json1", "models1", "obs2", "state1"];
	const late = ["why2", "json2"];
	let okSent = 0;
	const r = await rpc(lab, WORK, [{ id: "cmds", type: "get_available_commands" }, { id: "models", type: "get_available_models" }, { id: "state0", type: "get_state" }], {
		args: ["--auto-approve"],
		env,
		stages: [
			// Only after get_available_commands lists `why` and the observer's `observe`.
			{ after: s => listed(s.responses.cmds as Rec, "why") && listed(s.responses.cmds as Rec, "observe") && Boolean(s.responses.models && s.responses.state0), commands: [prompt("obs1", "/observe")] },
			{ after: s => Boolean(s.responses.obs1), commands: [prompt("why1", "/why"), prompt("json1", "/why --json"), prompt("models1", "/why --models --json"), prompt("obs2", "/observe"), { id: "state1", type: "get_state" }] },
			{ after: s => cmds.every(c => s.responses[c]), commands: [prompt("touch", readPrompt(SECRET))] },
			{ after: ended(1), commands: [prompt("why2", "/why"), prompt("json2", "/why --json")] },
			{ after: s => late.every(c => s.responses[c]) && ((okSent = Date.now()), true), commands: [prompt("ok", OK)] },
		],
		// The ordinary prompt's first provider request; then settleMs lets its run end.
		until: () => okSent > 0 && lines(lab.requests).some(q => q.agent?.kind === "main" && q.at > okSent),
		timeoutMs: 240_000,
		settleMs: 4000,
	}).catch(e => ({ responses: {}, frames: [], stderr: String(e), exit: null }));
	count();
	const res = r.responses as Rec;
	const frames = r.frames as Rec[];
	const reqs = lines(lab.requests).filter(q => q.agent?.kind === "main");
	// A grow record that wrote nothing is no change (dev/spheres/design-history.md "A model list that grows").
	const trees = lines(lab.trace).filter(t => t.role === "tree" && t.event !== "session" && !(t.event === "grow" && t.replaced === false));
	const whys = lines(lab.trace).filter(t => t.role === "why");
	const sent1 = at(res.obs1);
	const missing: string[] = [];
	need(missing, ["obs1", ...cmds, "touch", ...late, "ok"].every(id => res[id]?.success === true), `a command did not succeed: ${["obs1", ...cmds, "touch", ...late, "ok"].filter(id => res[id]?.success !== true).join(", ")}`);
	need(missing, trees.some(t => t.event === "commit"), "the read of the secret file made no commit (the model did not call read)");
	need(missing, reqs.some(q => q.at > at(res.ok)), "the ordinary prompt made no provider request");
	if (missing.length) return { missing, checks: [], notes: [] };
	// The /why notifies in arrival order: why1, json1, models1, why2, json2 (frames of one millisecond keep their order).
	const notes = frames.filter(f => f.type === "extension_ui_request" && f.method === "notify" && /^(simul-spheres \/why|\{)/.test(String(f.message)));
	const [n1, n2] = [notes[0], notes[3]];
	const [j1, m1, j2] = [notes[1], notes[2], notes[4]].map(json);
	const obs = lines(lab.observe).filter(x => x.event === "command");
	const models = (res.models?.data?.models ?? []) as Rec[];
	const commit = trees.find(t => t.event === "commit")!;
	// The commands run only outside the two agent runs (the read prompt and the ordinary prompt).
	const starts = frames.filter(f => f.type === "agent_start").map(at), ends = frames.filter(f => f.type === "agent_end").map(at);
	const outside = reqs.filter(q => q.at < starts[0] || (q.at > ends[0] && q.at < starts[1]));
	return {
		missing,
		notes: [`provider requests (Main): ${reqs.map(q => q.model).join(" → ")}`, `/why before the touch:\n${String(n1?.message).split("\n").map(l => `    ${l}`).join("\n")}`, `/why after the touch:\n${String(n2?.message).split("\n").map(l => `    ${l}`).join("\n")}`],
		checks: [
			check("get_available_commands lists why before it is sent", listed(res.cmds, "why") && at(res.cmds) < sent1, JSON.stringify(((res.cmds?.data?.commands ?? []) as Rec[]).filter(c => c.name === "why"))),
			check("no provider request for the commands, before or after the touch", starts.length === 2 && outside.length === 0, `agent runs ${starts.length}; requests outside them: ${outside.length}`),
			check("each /why gives one warning notify", [n1, n2].every(f => f?.notifyType === "warning") && [j1, j2, m1].every(Boolean), `types ${n1?.notifyType} ${n2?.notifyType}; JSON parsed: ${[j1, j2, m1].map(Boolean).join(", ")}`),
			check("the JSON report has a version, the start, its spheres and the bundle with its sphere", j1?.version === 2 && j1.state === "applied" && Bun.deepEquals(j1.start.spheres, ["work", "workroot"]) && j1.attach.bundles.some((b: Rec) => b.sphere === "workroot" && b.path.endsWith("/@work/.agents")) && j1.attach.remove.some((x: Rec) => x.id === "skill:never-there" && x.sphere === "workroot"), JSON.stringify({ start: j1?.start, bundles: j1?.attach?.bundles, remove: j1?.attach?.remove })),
			check("before the touch: the restricted list is allowed and holds the pattern, every model it matches is allowed; the model is allowed; no touch, no role write", Bun.deepEquals(j1?.policy?.allow, { start: [MARK], now: [MARK] }) && j1.policy.restricted[0]?.allowedHere === true && j1.policy.restricted[0].models.allowed === j1.policy.restricted[0].models.count && j1.policy.touches.length === 0 && j1.policy.writes.length === 0 && j1.session.model?.name === ALLOWED && j1.session.model.allowed === true, JSON.stringify({ allow: j1?.policy?.allow, restricted: j1?.policy?.restricted, model: j1?.session?.model })),
			check("after the touch: the pattern is not allowed and allows no model; the touch with its time and path, the dropped allow, the added deny with its sphere, the role write with the value before, the model now", Bun.deepEquals(j2?.policy?.allow, { start: [MARK], now: [] }) && j2.policy.restricted[0]?.allowedHere === false && j2.policy.restricted[0].models.allowed === 0 && j2.policy.touches.length === 1 && j2.policy.touches[0].path.endsWith("/@secret/secret.txt") && Math.abs(Date.parse(j2.policy.touches[0].at) - commit.at) < 5000 && Bun.deepEquals(j2.policy.touches[0].dropped, [MARK]) && Bun.deepEquals(j2.policy.denyInForce.map((l: Rec) => [l.name, l.spheres]), [["no-astra", ["secret"]]]) && j2.policy.writes.some((w: Rec) => w.setting === "modelRoles" && w.key === "default" && w.before === ALLOWED && w.now === STRICT) && j2.session.model?.name === STRICT && j2.session.model.allowed === true, JSON.stringify({ touches: j2?.policy?.touches, deny: j2?.policy?.denyInForce?.map((l: Rec) => [l.name, l.spheres]), writes: j2?.policy?.writes?.filter((w: Rec) => w.key === "default"), model: j2?.session?.model })),
			check("the text gives the facts of the JSON", [j1?.start?.spheres?.join(", "), `restricted ${RESTRICTED_PATTERN} (${MARK}): allowed here`, `model: ${ALLOWED} (allowed)`].every(x => String(n1?.message).includes(x)) && [`dropped allow ${MARK}`, "deny no-astra (sphere secret)", `modelRoles.default: "${ALLOWED}" → "${STRICT}"`, `model: ${STRICT} (allowed)`].every(x => String(n2?.message).includes(x)), "text before and after the touch"),
			check("/why --models: each pattern's count and list equal get_available_models filtered by the pattern", models.length > 0 && [...m1.policy.restricted, ...m1.policy.denyInForce.flatMap((l: Rec) => l.patterns)].every((p: Rec) => Bun.deepEquals([...p.models.models].sort(), matched(models, p.pattern).sort()) && p.models.count === matched(models, p.pattern).length) && m1.policy.restricted.length === 1, m1 ? m1.policy.restricted.map((p: Rec) => `${p.pattern}: ${p.models.count} (${JSON.stringify(p.models.byProvider)}); expected ${matched(models, p.pattern).length} of ${models.length}`).join("; ") : "no report"),
			check("/why changes no setting, no tree field and no model", obs.length === 2 && Bun.deepEquals(obs[0].values, obs[1].values) && res.state0?.data?.model?.id === res.state1?.data?.model?.id && !trees.some(t => t.at >= sent1 && t.at <= at(res.obs2)), `observe before and after equal: ${obs.length === 2 && Bun.deepEquals(obs[0].values, obs[1].values)}; model ${res.state0?.data?.model?.id} → ${res.state1?.data?.model?.id}; tree records during the commands: ${trees.filter(t => t.at >= sent1 && t.at <= at(res.obs2)).length}`),
			check("the report holds the marker; no provider request holds it", String(n1?.message).includes(MARK) && reqs.length > 0 && reqs.every(q => q.markers?.[MARK] === false), `requests: ${reqs.map(q => q.markers?.[MARK]).join(", ")}`),
			check("the trace holds each /why message as sent", whys.length === 5 && notes.length === 5 && whys.every((w, i) => w.message === notes[i].message), `${whys.length} why records, ${notes.length} notifies`),
		],
	};
});

await probe("nofile", "Session nofile: /why with no spheres file (no model call)", async () => {
	writeSpheresFile(undefined);
	reset(lab);
	try {
		const r = await rpc(lab, WORK, [{ id: "cmds", type: "get_available_commands" }], {
			env,
			stages: [{ after: s => listed(s.responses.cmds as Rec, "why"), commands: [prompt("why", "/why"), prompt("json", "/why --json")] }],
			timeoutMs: 60_000,
			settleMs: 1500,
		});
		count();
		const res = r.responses as Rec;
		const missing: string[] = [];
		need(missing, Boolean(res.cmds), "no get_available_commands response");
		if (missing.length) return { missing, checks: [], notes: [] };
		const frames = r.frames as Rec[];
		const notes = frames.filter(f => f.type === "extension_ui_request" && f.method === "notify");
		const [n, j] = [notes[0], json(notes[1])];
		return {
			missing,
			notes: [],
			checks: [
				check("with no spheres file, get_available_commands lists why", listed(res.cmds, "why"), JSON.stringify(((res.cmds?.data?.commands ?? []) as Rec[]).map(c => c.name).filter((x: string) => x === "why"))),
				check("with no spheres file, /why gives one line", n?.message === "simul-spheres /why: no spheres file: no sphere setting and no model policy was applied" && j?.state === "not_configured", `${JSON.stringify(n?.message)}; json state ${j?.state}`),
				check("with no spheres file, no provider request", lines(lab.requests).length === 0, `${lines(lab.requests).length} requests`),
			],
		};
	} finally {
		writeSpheresFile(SPHERES_FILE);
	}
});

await probe("tui", "Session tui: /why in the TUI, then one ordinary prompt", async () => {
	writeSpheresFile(SPHERES_FILE);
	reset(lab);
	const started = () => lines(lab.observe).some(x => x.agent?.kind === "main" && !x.event);
	const whyDone = () => lines(lab.trace).some(t => t.role === "why");
	const settled = (fn: () => boolean) => {
		let since = 0;
		return () => (fn() ? ((since ||= Date.now()), Date.now() - since > 1500) : ((since = 0), false));
	};
	let atWhy: string[] = [];
	const whySettled = settled(whyDone);
	const file = () => fs.readdirSync(lab.dir).filter(f => f.endsWith(".typescript")).map(f => path.join(lab.dir, f)).sort().at(-1)!;
	const r = await tui(lab, WORK, [
		{ label: "why", after: settled(started), keys: "/why\r" },
		{ label: "prompt", after: () => whySettled() && ((atWhy = screen(fs.readFileSync(file(), "utf8"), COLS, ROWS)), true), keys: `${OK}\r` },
	], { args: ["--no-session"], env, cols: COLS, rows: ROWS, timeoutMs: 120_000, until: () => lines(lab.requests).some(q => q.agent?.kind === "main") && /\bOK\b/.test(plain(fs.readFileSync(file(), "utf8")).split("Reply with the single word").at(-1) ?? ""), settleMs: 2000 });
	count();
	const why = lines(lab.trace).find(t => t.role === "why");
	const reqs = lines(lab.requests).filter(q => q.agent?.kind === "main");
	const promptAt = r.sent.find(s => s.label === "prompt")?.at ?? Number.POSITIVE_INFINITY;
	const missing: string[] = [];
	need(missing, r.sent.length === 2, `steps sent: ${r.sent.map(s => s.label).join(", ") || "none"}`);
	need(missing, Boolean(why), "no /why record in the trace");
	need(missing, reqs.some(q => q.at > promptAt), "the ordinary prompt made no provider request");
	if (missing.length) return { missing, checks: [], notes: [] };
	const want = String(why!.message).split("\n");
	const shown = want.filter((l, i) => atWhy.some(s => s.includes(i === 0 ? `Warning: ${l}` : l)));
	return {
		missing,
		notes: [`terminal ${COLS}x${ROWS}; output ${r.raw.length} bytes in ${path.basename(file())}`],
		checks: [
			check("the whole report is on the screen after /why, as one warning notice", shown.length === want.length, `${shown.length} of ${want.length} lines; missing: ${JSON.stringify(want.filter(l => !shown.includes(l)))}`),
			check("no provider request for the command", reqs.every(q => q.at > promptAt), `requests before the ordinary prompt: ${reqs.filter(q => q.at <= promptAt).length}`),
			check("the next provider request does not hold the report's marker", String(why!.message).includes(MARK) && reqs.every(q => q.markers?.[MARK] === false), `requests: ${reqs.map(q => `${q.model} ${q.markers?.[MARK]}`).join(", ")}`),
		],
	};
});

say("\n## Model calls");
say(`- provider requests by model string: ${JSON.stringify(byModel)}`);
const strays = Object.keys(byModel).filter(k => k !== STRICT && k !== ALLOWED);
if (strays.length) failures.push(`a provider request on another model string: ${strays.join(", ")}`);
say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "why-report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
