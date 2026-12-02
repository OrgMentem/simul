#!/usr/bin/env bun
// Brief 4C1 probe: the model block follows a model list that grows (dev/spheres/design-history.md "A model list that grows"). One lab,
// $P/grow under /tmp/simul-spheres-probe:
//   bun probes/grow.ts [cold warm tui later]     (sessions; none given: all, in that order)
// cold: RPC on a cold model cache (`<agent folder>/models.db*` removed). warm: RPC on the cache that a launch left (one
// plain launch first when there is none). tui: a TUI launch on a cold cache, where omp starts its refresh only after
// the first frame. The roles g1, g2, g3 (dev/spheres/design-history.md §1) resolve to STRICT before omp's first background refresh and to GROWN
// after it; restricted list glm matches GROWN. The start folder does not allow glm. These three sessions send
// no prompt to a model. later (follow-up, dev/spheres/design-history.md §9): RPC on a warm cache; a prompt, then a models.yml that adds
// LATER and omp's refresh of it (/grow-refresh, as the model picker runs it), then a second prompt: role g4 resolves to
// LATER after that refresh, and the second prompt's count of the list must queue the check. Its two prompts are the only
// provider requests of the probe, on STRICT; every request is counted by model string. The premises come from
// probes/grow-early.ts (aa-grow.ts: before simul-spheres, the list at session_start and the end of the refresh) and
// probes/grow-ext.ts (zz-grow.ts: after simul-spheres' session_start returned; /grow-roles; /grow-refresh), which read
// omp only, and from the start record of the trace; a missing premise runs the session again, at most 3 times, then
// fails as "premise not met". Each check is printed PASS or FAIL; the script exits 1 on any failure. Writes
// $P/grow-report.md.
import * as fs from "node:fs";
import * as path from "node:path";
import { modelPattern } from "../src/index.ts";
import { lines, makeLab, spheresFile, reset, ROOT, rpc, type RpcCommand, tui, write } from "./lab.ts";

const STRICT = "anthropic/claude-haiku-4-5";
const GROWN = "mistral/zai-glm-latest";
const PATTERN = "*zai-glm-*";
const ROLES: Record<string, string> = { g1: `${GROWN}, ${STRICT}`, g2: `zai-glm-latest, ${STRICT}`, g3: GROWN };
/** A model that only a models.yml written during the session brings (session later), and the role that names it. */
const LATER = "later-co/zai-glm-later";
const G4 = `${LATER}, ${STRICT}`;
const LINE = "omp's model list changed after the start";
const LOADING = "model list: omp's background refresh is still running";
const OK = "Reply with the single word OK. Do not call any tool.";
const ATTEMPTS = 3;
const COLS = 240, ROWS = 60;
const only = process.argv.slice(2);
const out: string[] = [];
const failures: string[] = [];
const say = (s = "") => (out.push(s), console.log(s));

const lab = makeLab("grow", {
	config: { startup: { setupWizard: false }, modelRoles: { default: STRICT, ...ROLES, g4: G4 }, retry: { fallbackChains: { default: [], g1: [], g2: [], g3: [STRICT], g4: [] } } },
});
fs.symlinkSync(path.join(import.meta.dir, "grow-early.ts"), path.join(lab.agent, "extensions", "aa-grow.ts"));
fs.symlinkSync(path.join(import.meta.dir, "grow-ext.ts"), path.join(lab.agent, "extensions", "zz-grow.ts"));
const H = lab.home;
const NO_SPHERE_START = `${H}/private`;
write(`${H}/@open/README.md`, "open\n");
write(`${NO_SPHERE_START}/x.txt`, "x\n");
spheresFile(lab, { version: 2, owner: "tools", spheres: [{ name: "open", projects_folder: `${H}/@open`, allow: ["glm"] }], lists: { glm: { restricted: true, items: [`model:${PATTERN}`] } } });
const GROW = path.join(lab.dir, "grow.jsonl");
const env = { SIMUL_SPHERES_GROW: GROW, SIMUL_SPHERES_GROW_ROLES: JSON.stringify(ROLES), SIMUL_SPHERES_GROW_MODEL: GROWN, SIMUL_SPHERES_GROW_LATER: JSON.stringify({ text: G4, model: LATER }), PI_NO_TITLE: "1" };
const MODELS_YML = path.join(lab.agent, "models.yml");
/** A provider of omp's models.yml with one model and no credential (`auth: none`): no request reaches it. */
const LATER_YML = `providers:\n  later-co:\n    baseUrl: http://127.0.0.1:9/v1\n    api: openai-completions\n    auth: none\n    models:\n      - id: zai-glm-later\n`;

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
		for (const n of o.notes) say(`- ${n}`);
		for (const c of o.checks) {
			say(`- ${c.ok ? "PASS" : "FAIL"} ${c.name}: ${c.detail}`);
			if (!c.ok) failures.push(`${key}: ${c.name}`);
		}
		return;
	}
}

const cache = () => fs.readdirSync(lab.agent).filter(f => f.startsWith("models.db"));
const coldCache = () => {
	for (const f of cache()) fs.rmSync(path.join(lab.agent, f), { force: true });
};
const fresh = () => {
	reset(lab);
	fs.rmSync(GROW, { force: true });
	fs.rmSync(MODELS_YML, { force: true });
};
const grow = () => lines(GROW);
const event = (name: string) => grow().find(r => r.event === name);
const tree = (name: string) => lines(lab.trace).filter(t => t.role === "tree" && t.event === name);
const listed = (r: unknown, name: string) => (((r as Rec | undefined)?.data?.commands ?? []) as Rec[]).some(c => c.name === name);
const prompt = (id: string, message: string): RpcCommand => ({ id, type: "prompt", message });
const parse = (s: unknown) => {
	try {
		return JSON.parse(String(s));
	} catch {
		return undefined;
	}
};
const blocked = (s: unknown) => typeof s === "string" && modelPattern(PATTERN).test(s);
const relative = (x: Rec | undefined, base: Rec | undefined) => (x && base ? `${x.at >= base.at ? "+" : ""}${x.at - base.at} ms` : "none");

/**
 * The common premises of a cold session: the list at session_start lacked GROWN, the start plan left the roles alone and
 * ran before the refresh ended, and the refresh changed the roles. `start` and `settled` are aa-grow's records.
 */
function coldPremises(missing: string[], start: Rec | undefined, settled: Rec | undefined, plan: Rec | undefined): void {
	need(missing, Boolean(start && settled), `no ${start ? "settled" : "start"} record of aa-grow (the refresh did not end in time)`);
	need(missing, Boolean(plan), "no start record in the trace");
	if (!start || !settled || !plan) return;
	need(missing, !start.hasModel, `the list at session_start already held ${GROWN}`);
	need(missing, Object.entries(ROLES).every(([r, v]) => plan.settings.modelRoles?.[r] === v), `the start plan wrote a role (its list already held ${GROWN}): ${JSON.stringify(Object.keys(ROLES).map(r => plan.settings.modelRoles?.[r]))}`);
	need(missing, plan.at < settled.at, `the start plan ran ${plan.at - settled.at} ms after the refresh ended`);
	need(missing, settled.hasModel && Object.values(settled.resolved).every(m => m === GROWN), `after the refresh a role text does not resolve to ${GROWN} (the role did not change): ${JSON.stringify(settled.resolved)}`);
}

/** The checks that every cold session shares: the start did not wait, the one job wrote, omp resolves nothing restricted. */
function coldChecks(returned: Rec | undefined, settled: Rec, roles: Rec | undefined): Check[] {
	const grows = tree("grow");
	const g = grows[0];
	const hits = roles
		? Object.entries(roles.roles as Rec).flatMap(([r, x]) => [x.at, ...x.chain, ...x.chatChain].filter(blocked).map(m => `${r}: ${m}`)).concat(blocked(roles.advisor) ? [`advisor: ${roles.advisor}`] : [])
		: ["no /grow-roles record"];
	return [
		check(
			"simul-spheres' session_start returned before the refresh ended: the start does not wait for discovery",
			Boolean(returned) && returned!.at < settled.at,
			returned ? `zz-grow's session_start ${relative(returned, settled)} from the end of the refresh` : "no returned record of zz-grow",
		),
		check(
			`after the refresh, one job in the queue rewrote g1, g2 and g3 to ${STRICT}, each with an empty chain`,
			grows.length === 1 && g.replaced === true && Object.keys(ROLES).every(r => g.settings.modelRoles?.[r] === STRICT && Bun.deepEquals(g.settings["retry.fallbackChains"]?.[r], []) && g.changed.includes(`modelRoles.${r}`)),
			grows.length ? `${grows.length} grow record(s); replaced ${g.replaced}; changed ${JSON.stringify(g.changed)}; roles ${JSON.stringify(Object.keys(ROLES).map(r => g.settings.modelRoles?.[r]))}; checkMs ${g.checkMs}, replaceMs ${g.replaceMs}` : "no grow record",
		),
		check(`after it, omp resolves no role, no chain and no advisor to a model that ${PATTERN} matches (@role, resolveRoleChain over the role's pool and the chat pool, the advisor pick)`, hits.length === 0, hits.length ? hits.join(", ") : `${Object.keys(roles?.roles ?? {}).length} roles, advisor ${roles?.advisor}`),
	];
}

/** The times of one session, from aa-grow's record of session_start. */
const timeline = (start: Rec, plan: Rec, returned: Rec | undefined, settled: Rec) =>
	`times from session_start (aa-grow): start plan ${relative(plan, start)}, simul-spheres' session_start returned ${relative(returned, start)}, refresh ended ${relative(settled, start)}; models ${start.models} → ${settled.models}; pending at session_start ${start.pending}`;

say(`# simul-spheres brief-4C1 probe: a model list that grows (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Lab $P/grow under ${ROOT}; start folder in no sphere (allow glm, which holds ${PATTERN}, is not in force). Roles: ${JSON.stringify(ROLES)}; chains g1 [], g2 [], g3 [${STRICT}]; default ${STRICT}. ${GROWN} comes only with omp's refresh on a cold cache.`);

await probe("cold", "Session cold: RPC on a cold model cache", async () => {
	coldCache();
	fresh();
	const notified = (s: { frames: Rec[] }) => s.frames.filter(f => f.type === "extension_ui_request" && f.method === "notify" && /^(simul-spheres \/why|\{)/.test(String(f.message)));
	const r = await rpc(lab, NO_SPHERE_START, [{ id: "cmds", type: "get_available_commands" }], {
		env,
		stages: [
			// While the refresh runs: /why in both forms, once the list has the commands.
			{ after: s => listed(s.responses.cmds, "why") && listed(s.responses.cmds, "grow-roles"), commands: [prompt("why0", "/why"), prompt("json0", "/why --json")] },
			// The refresh ended (zz-grow); get_available_models waits for it on omp's side too.
			{ after: s => notified(s).length >= 2 && Boolean(event("settled")), commands: [{ id: "models", type: "get_available_models" }] },
			{ after: s => Boolean(s.responses.models), commands: [prompt("why1", "/why"), prompt("json1", "/why --json --models")] },
			// /why waits for the tree's queue, so after its two reports the job of the refresh has run.
			{ after: s => notified(s).length >= 4, commands: [prompt("roles", "/grow-roles")] },
		],
		until: () => Boolean(event("roles")),
		timeoutMs: 120_000,
		settleMs: 1000,
	}).catch(e => ({ responses: {}, frames: [], stderr: String(e), exit: null }));
	count();
	const frames = r.frames as Rec[];
	const [start, settled, returned, roles] = [event("start"), event("settled"), event("returned"), event("roles")];
	const plan = tree("start")[0];
	const whys = lines(lab.trace).filter(t => t.role === "why");
	const missing: string[] = [];
	coldPremises(missing, start, settled, plan);
	need(missing, whys.length === 4, `${whys.length} /why records, not 4`);
	// A premise only when simul-spheres' session_start returned before the refresh ended: a start that waited for the refresh
	// also holds back the first /why, and that is a wrong result, which the checks report.
	const returnedEarly = Boolean(returned && settled && returned.at < settled.at);
	need(missing, !returnedEarly || (whys.length === 4 && whys[0].at < settled!.at && whys[1].at < settled!.at), "the first two /why ran after the refresh had ended");
	if (missing.length) return { missing, checks: [], notes: [] };
	const notes = frames.filter(f => f.type === "extension_ui_request" && f.method === "notify");
	const reports = notes.filter(f => /^(simul-spheres \/why|\{)/.test(String(f.message)));
	const [t0, j0, t1, j1] = [reports[0]?.message, parse(reports[1]?.message), reports[2]?.message, parse(reports[3]?.message)];
	const lineNotes = notes.filter(f => String(f.message).includes(LINE));
	const grown = (j: Rec | undefined) => j?.policy?.restricted?.find((p: Rec) => p.pattern === PATTERN)?.models;
	const writes = (j: Rec | undefined) => Object.entries(ROLES).every(([r, v]) => (j?.policy?.writes ?? []).some((w: Rec) => w.setting === "modelRoles" && w.key === r && w.before === v && w.now === STRICT));
	return {
		missing,
		notes: [
			timeline(start!, plan, returned, settled!),
			`the line: ${JSON.stringify(lineNotes.map(f => String(f.message)))}`,
		],
		checks: [
			...coldChecks(returned, settled!, roles),
			check("one warning line names the rewritten roles", lineNotes.length === 1 && lineNotes[0].notifyType === "warning" && Object.keys(ROLES).every(r => String(lineNotes[0].message).includes(`modelRoles.${r}`)), `${lineNotes.length} line(s), type ${lineNotes[0]?.notifyType}`),
			check(
				"/why during the refresh says that the list is loading, in the JSON and in the text, and counts fewer models for the pattern",
				j0?.policy?.listLoading === true && String(t0).includes(LOADING) && grown(j0)?.count < grown(j1)?.count,
				`listLoading ${j0?.policy?.listLoading}; text line ${String(t0).includes(LOADING)}; ${PATTERN} counts ${grown(j0)?.count} then ${grown(j1)?.count}`,
			),
			check(
				`/why after the refresh: not loading; ${PATTERN} counts ${GROWN}; the writes show g1, g2 and g3 before and now`,
				j1?.policy?.listLoading === false && !String(t1).includes(LOADING) && grown(j1)?.models?.includes(GROWN) && writes(j1),
				`listLoading ${j1?.policy?.listLoading}; text line ${String(t1).includes(LOADING)}; models ${JSON.stringify(grown(j1)?.models)}; writes ${writes(j1)}`,
			),
			check("no provider request", lines(lab.requests).length === 0, `${lines(lab.requests).length} requests`),
		],
	};
});

await probe("warm", "Session warm: RPC on the cache a launch left", async () => {
	fresh();
	if (!cache().length) await rpc(lab, NO_SPHERE_START, [{ id: "s", type: "get_state" }], { env, until: () => Boolean(event("settled")), timeoutMs: 120_000 });
	fresh();
	const r = await rpc(lab, NO_SPHERE_START, [{ id: "cmds", type: "get_available_commands" }], {
		env,
		stages: [
			{ after: s => listed(s.responses.cmds, "why") && Boolean(event("settled")), commands: [{ id: "models", type: "get_available_models" }] },
			{ after: s => Boolean(s.responses.models), commands: [prompt("json1", "/why --json")] },
		],
		until: () => lines(lab.trace).some(t => t.role === "why"),
		timeoutMs: 120_000,
		settleMs: 1000,
	}).catch(e => ({ responses: {}, frames: [], stderr: String(e), exit: null }));
	count();
	const [start, settled, returned] = [event("start"), event("settled"), event("returned")];
	const plan = tree("start")[0];
	const grows = tree("grow");
	const why = parse(lines(lab.trace).find(t => t.role === "why")?.message);
	const missing: string[] = [];
	need(missing, Boolean(start && settled && plan), "no start or settled record");
	need(missing, Boolean(start?.hasModel), `the start list does not hold ${GROWN} (the cache is not warm)`);
	if (missing.length) return { missing, checks: [], notes: [] };
	const lineNotes = (r.frames as Rec[]).filter(f => f.type === "extension_ui_request" && f.method === "notify" && String(f.message).includes(LINE));
	return {
		missing,
		notes: [`${timeline(start!, plan, returned, settled!)}; the check took ${grows[0]?.checkMs} ms`],
		checks: [
			check(`the start plan wrote g1, g2 and g3 to ${STRICT}`, Object.keys(ROLES).every(r => plan.settings.modelRoles?.[r] === STRICT), JSON.stringify(Object.keys(ROLES).map(r => plan.settings.modelRoles?.[r]))),
			check("after the refresh, one check and no second write", grows.length === 1 && grows[0].replaced === false && grows[0].changed.length === 0, grows.length ? `replaced ${grows[0].replaced}; changed ${JSON.stringify(grows[0].changed)}` : "no grow record"),
			check("no line", lineNotes.length === 0, `${lineNotes.length} line(s)`),
			check("/why after the refresh: not loading; the writes are those of the start", why?.policy?.listLoading === false && Object.entries(ROLES).every(([k, v]) => why.policy.writes.some((w: Rec) => w.key === k && w.before === v && w.now === STRICT)), `listLoading ${why?.policy?.listLoading}`),
			check("no provider request", lines(lab.requests).length === 0, `${lines(lab.requests).length} requests`),
		],
	};
});

await probe("tui", "Session tui: a TUI launch on a cold model cache (omp starts its refresh after the first frame)", async () => {
	coldCache();
	fresh();
	const why = () => lines(lab.trace).find(t => t.role === "why");
	const r = await tui(lab, NO_SPHERE_START, [
		// /why waits for the tree's queue, so after it the job of the refresh has run.
		{ label: "why", after: () => Boolean(event("settled")), keys: "/why --json\r" },
		{ label: "roles", after: () => Boolean(why()), keys: "/grow-roles\r" },
	], { args: ["--no-session"], env, cols: COLS, rows: ROWS, timeoutMs: 120_000, until: () => Boolean(event("roles")), settleMs: 1500 });
	count();
	const [start, settled, returned, roles] = [event("start"), event("settled"), event("returned"), event("roles")];
	const plan = tree("start")[0];
	const missing: string[] = [];
	coldPremises(missing, start, settled, plan);
	need(missing, start?.pending === false, "the refresh had started at session_start (the TUI did not defer it)");
	need(missing, r.sent.length === 2, `steps sent: ${r.sent.map(s => s.label).join(", ") || "none"}`);
	if (missing.length) return { missing, checks: [], notes: [] };
	const j = parse(why()?.message);
	const text = r.text.replace(/\s+/g, " ");
	return {
		missing,
		notes: [timeline(start!, plan, returned, settled!)],
		checks: [
			...coldChecks(returned, settled!, roles),
			check("the line is in the terminal and names the rewritten roles", text.includes(LINE) && Object.keys(ROLES).every(k => text.includes(`modelRoles.${k}`)), `line ${text.includes(LINE)}`),
			check("/why after the refresh: not loading; the writes show g1, g2 and g3 before and now", j?.policy?.listLoading === false && Object.entries(ROLES).every(([k, v]) => j.policy.writes.some((w: Rec) => w.key === k && w.before === v && w.now === STRICT)), `listLoading ${j?.policy?.listLoading}`),
			check("no provider request", lines(lab.requests).length === 0, `${lines(lab.requests).length} requests`),
		],
	};
});

await probe("later", "Session later: RPC on a warm cache; a models.yml that adds a model after the first refresh, seen at the next prompt (follow-up)", async () => {
	fresh();
	if (!cache().length) await rpc(lab, NO_SPHERE_START, [{ id: "s", type: "get_state" }], { env, until: () => Boolean(event("settled")), timeoutMs: 120_000 });
	fresh();
	const ended = (n: number) => (s: { frames: Rec[] }) => s.frames.filter(f => f.type === "agent_end").length >= n;
	const r = await rpc(lab, NO_SPHERE_START, [{ id: "cmds", type: "get_available_commands" }], {
		env,
		stages: [
			// The first refresh ended (aa-grow), and omp's side agrees (get_available_models waits for it).
			{ after: s => listed(s.responses.cmds, "grow-refresh") && Boolean(event("settled")), commands: [{ id: "models", type: "get_available_models" }] },
			{ after: s => Boolean(s.responses.models), commands: [prompt("p1", OK)] },
			// A later change of omp's list: models.yml gains a provider, and omp reads it again.
			{ after: s => ended(1)(s) && (fs.writeFileSync(MODELS_YML, LATER_YML), true), commands: [prompt("refresh", "/grow-refresh")] },
			{ after: () => Boolean(event("refreshed")), commands: [prompt("p2", OK)] },
			{ after: s => ended(2)(s), commands: [prompt("roles", "/grow-roles")] },
		],
		until: () => Boolean(event("roles")),
		timeoutMs: 180_000,
		settleMs: 1000,
	}).catch(e => ({ responses: {}, frames: [], stderr: String(e), exit: null }));
	count();
	const [settled, refreshed, roles] = [event("settled"), event("refreshed"), event("roles")];
	const plan = tree("start")[0];
	const grows = tree("grow");
	const frames = r.frames as Rec[];
	const reqs = lines(lab.requests).filter(q => q.agent?.kind === "main");
	const sentP2 = Number((r.responses as Rec).p2?._at ?? Number.NaN);
	const missing: string[] = [];
	need(missing, Boolean(settled && refreshed && roles && plan), `records: settled ${Boolean(settled)}, refreshed ${Boolean(refreshed)}, roles ${Boolean(roles)}, start ${Boolean(plan)}`);
	need(missing, plan?.settings?.modelRoles?.g4 === G4, `the start plan wrote g4 (${plan?.settings?.modelRoles?.g4})`);
	need(missing, Boolean(refreshed?.changed && refreshed.after !== refreshed.before && refreshed.hasModel && refreshed.resolved === LATER), `omp's refresh of models.yml: changed ${refreshed?.changed}, models ${refreshed?.before} → ${refreshed?.after}, holds ${LATER} ${refreshed?.hasModel}, g4 resolves to ${refreshed?.resolved}`);
	need(missing, reqs.some(q => q.at > sentP2), "the second prompt made no provider request");
	if (missing.length) return { missing, checks: [], notes: [] };
	const before = grows.filter(g => g.at < refreshed!.at);
	const atPrompt = grows.filter(g => g.at > refreshed!.at);
	const g = atPrompt[0];
	const firstP2 = reqs.find(q => q.at > sentP2);
	const hits = Object.entries(roles!.roles as Rec).flatMap(([k, x]) => [x.at, ...x.chain, ...x.chatChain].filter(blocked).map(m => `${k}: ${m}`)).concat(blocked(roles!.advisor) ? [`advisor: ${roles!.advisor}`] : []);
	const lineNotes = frames.filter(f => f.type === "extension_ui_request" && f.method === "notify" && String(f.message).includes(LINE));
	return {
		missing,
		notes: [`omp's list: ${refreshed!.before} → ${refreshed!.after} models after models.yml changed; one count of the list (getAvailable("all").length) took ${refreshed!.countMs} ms`, `grow records: ${JSON.stringify(grows.map(x => ({ trigger: x.trigger, replaced: x.replaced, size: x.size, checkMs: x.checkMs })))}`],
		checks: [
			check("before the later change: only the check of the first refresh, none at the first prompt (the same count)", before.length === 1 && before[0].trigger === "refresh" && before[0].replaced === false, JSON.stringify(before.map(x => [x.trigger, x.replaced]))),
			check(
				`the prompt after the later change runs one check that rewrites g4 to ${STRICT}, before its first provider request`,
				atPrompt.length === 1 && g.trigger === "prompt" && g.replaced === true && g.changed.includes("modelRoles.g4") && g.settings.modelRoles?.g4 === STRICT && Boolean(firstP2) && g.at <= firstP2!.at,
				g ? `trigger ${g.trigger}; replaced ${g.replaced}; changed ${JSON.stringify(g.changed)}; g4 ${g.settings.modelRoles?.g4}; ${firstP2 ? `the first request ${firstP2.at - g.at} ms after it` : "no request"}` : "no grow record after the change",
			),
			check("one warning line names g4", lineNotes.length === 1 && lineNotes[0].notifyType === "warning" && String(lineNotes[0].message).includes("modelRoles.g4"), JSON.stringify(lineNotes.map(f => f.message))),
			check(`after it, omp resolves no role, no chain and no advisor to a model that ${PATTERN} matches`, hits.length === 0, hits.join(", ") || `${Object.keys(roles!.roles).length} roles`),
			check(`every provider request runs on ${STRICT}, none on ${LATER}`, reqs.length > 0 && reqs.every(q => q.model === STRICT), JSON.stringify(reqs.map(q => q.model))),
		],
	};
});

say("\n## Model calls");
say(`- provider requests by model string: ${JSON.stringify(byModel)}`);
const strays = Object.keys(byModel).filter(k => k !== STRICT && k !== "openai-codex/gpt-6-luna");
if (strays.length) failures.push(`a provider request on another model string: ${strays.join(", ")}`);
say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "grow-report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
