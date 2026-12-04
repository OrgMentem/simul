#!/usr/bin/env bun
// Brief 3C1 "Settle first": two facts the restricted-model design rests on, each with the smallest probe.
//   bun probes/settle-3c1.ts [1|2|3]
// 1. After the write of work item 2 (each role that reaches a blocked model: its first allowed candidate
//    as the role, the rest as an explicit chain; a selector that resolves to nothing and [] when none is
//    left), what omp uses for default, task, smol, a custom role and advisor. Also: a null role alone.
//    No model calls.
// 2. The first provider request of a session whose modelRoles.default, or --model, names a restricted
//    model: which model the session holds at session_start, and whether a write and a setModel there land
//    before the first request (the handler sleeps 3 s first, so a prompt sent at once waits or not).
// 3. (follow-up) The advisor after the write of simul-spheres' plan: omp's advisor pick over the whole chat
//    pool equals omp's pick before the write over the chat pool without the blocked models (the oracle
//    extension, probes/oracle-ext.ts, runs the plan). No model calls.
// The probe extension is written into the lab; simul-spheres is not loaded. Two model strings only:
// RESTRICTED (never called when the probe works; called once in the baseline run 2c) and ALLOWED.
import * as fs from "node:fs";
import * as path from "node:path";
import { lines, makeLab, oracle, rpc, write } from "./lab.ts";

const ALLOWED = "anthropic/claude-haiku-4-5";
const RESTRICTED = "openai-codex/gpt-6-luna";
const NONE = "simul-spheres/blocked";
const failures: string[] = [];
const check = (name: string, ok: boolean, detail: string) => {
	console.log(`- ${ok ? "PASS" : "FAIL"} ${name}: ${detail}`);
	if (!ok) failures.push(name);
};

function lab(name: string, config: Record<string, unknown>) {
	const l = makeLab(name, { extension: false, config });
	const log = path.join(l.dir, "settle.jsonl");
	write(
		path.join(l.agent, "extensions", "settle.ts"),
		`import * as fs from "node:fs";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { formatModelStringWithRouting, resolveAdvisorRoleSelection, resolveModelFromSettings, resolveRoleChain } from "@oh-my-pi/pi-coding-agent/config/model-resolver";
import { roleCandidatePool } from "@oh-my-pi/pi-coding-agent/config/model-roles";
import { formatRetryFallbackSelector } from "@oh-my-pi/pi-coding-agent/session/retry-fallback-chains";
const out = (r: object) => fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify({ at: Date.now(), ...r }) + "\\n");
const modelString = (m: any) => (m ? m.provider + "/" + m.id : null);
const glob = (p: string) => new RegExp("^" + p.toLowerCase().split("*").map(s => s.replace(/[.+?^\${}()|[\\]\\\\]/g, "\\\\$&")).join(".*") + "$");
export default function (pi: any) {
	const s = pi.pi.settings;
	const mode = process.env.SETTLE_MODE ?? "none";
	out({ ev: "factory", default: s.getModelRole("default"), piModelKeys: Object.keys(pi.pi).filter(k => /model/i.test(k)).length });
	pi.on("before_provider_request", (_e: any, ctx: any) => out({ ev: "request", agent: ctx.agent?.kind, modelString: modelString(ctx.model) }));
	pi.on("session_start", async (_e: any, ctx: any) => {
		if (ctx.agent.kind !== "main") return;
		const reg = ctx.modelRegistry;
		out({ ev: "session_start", model: modelString(ctx.model) });
		if (mode.startsWith("roles:")) {
			const block = glob(mode.slice(6));
			const blocked = (m: any) => block.test(formatModelStringWithRouting(m).toLowerCase()) || block.test(modelString(m)!.toLowerCase());
			const ROLES = ["default", "task", "smol", "custom", "advisor"];
			const chain = (r: string, allowedOnly: boolean) => resolveRoleChain(r, s, roleCandidatePool(r, s, reg).filter((m: any) => !allowedOnly || !blocked(m)));
			const show = (cs: any[]) => cs.map(c => formatRetryFallbackSelector(c.model, c.thinkingLevel));
			const before = Object.fromEntries(ROLES.map(r => [r, show(chain(r, false))]));
			// Plan every role from the values read now, then write once (work item 2).
			const roles: Record<string, unknown> = { ...(lookup("modelRoles")!.get(s) as object) };
			const chains: Record<string, unknown> = { ...(lookup("retry.fallbackChains")!.get(s) as object) };
			for (const r of ROLES) {
				if (!chain(r, false).some(c => blocked(c.model))) continue;
				const ok = show(chain(r, true));
				roles[r] = ok[0] ?? ${JSON.stringify(NONE)};
				chains[r] = ok.slice(1);
			}
			lookup("modelRoles")!.override(s, roles);
			lookup("retry.fallbackChains")!.override(s, chains);
			const after = Object.fromEntries(ROLES.map(r => [r, { resolve: modelString(ctx.models.resolve("@" + r)), chain: show(chain(r, false)) }]));
			const advisor = modelString(resolveAdvisorRoleSelection(s, reg.getAvailable())?.model);
			const startup = modelString(resolveModelFromSettings({ settings: s, availableModels: reg.getAvailable() }));
			// A null role alone, in the runtime layer: what omp falls back to.
			lookup("modelRoles")!.override(s, { ...roles, default: null, advisor: null });
			const nulls = { default: show(chain("default", false)), advisor: modelString(resolveAdvisorRoleSelection(s, reg.getAvailable())?.model) };
			lookup("modelRoles")!.override(s, roles);
			out({ ev: "roles", before, written: { roles, chains }, after, advisor, startup, nulls });
		}
		if (mode === "start") {
			await Bun.sleep(3000);
			const roles = lookup("modelRoles")!;
			roles.override(s, { ...(roles.get(s) as object), default: ${JSON.stringify(ALLOWED)} });
			lookup("retry.fallbackChains")!.override(s, { ...(lookup("retry.fallbackChains")!.get(s) as object), default: [] });
			const cur = modelString(ctx.model);
			let switched = null;
			if (cur === ${JSON.stringify(RESTRICTED)}) switched = await pi.setModel(ctx.models.resolve("@default"));
			out({ ev: "written", from: cur, switched, now: modelString(ctx.model) });
		}
	});
}
`,
	);
	return { l, log };
}

// --- 1. roles after the write ------------------------------------------------------------------------
console.log("## 1. What omp uses for a role after the write");
// default: an exact model string with a chain; smol: a short name; custom: a comma list; advisor: a thinking
// suffix; task: not configured (it has no built-in defaults, so it resolves to nothing either way).
const config1 = {
	modelRoles: { default: RESTRICTED, smol: "gpt-6-luna", custom: `${RESTRICTED}, ${ALLOWED}`, advisor: `${RESTRICTED}:medium` },
	retry: { fallbackChains: { default: [ALLOWED] } },
};
const part = process.argv[2];
for (const [label, pattern] of part === "2" || part === "3" ? [] : ([["luna blocked", "*gpt-6-luna*"], ["every model blocked", "*"]] as const)) {
	const { l, log } = lab("settle-3c1-roles", config1);
	await rpc(l, l.home, [{ id: "state", type: "get_state" }], { env: { SETTLE_MODE: `roles:${pattern}` }, until: () => lines(log).some(x => x.ev === "roles"), timeoutMs: 60_000 });
	const r = lines(log).find(x => x.ev === "roles");
	console.log(`### ${label} (pattern ${pattern})`);
	if (!r) {
		check(`1 ${label}: the probe ran`, false, "no roles record");
		continue;
	}
	console.log(`- before: ${JSON.stringify(r.before)}`);
	console.log(`- written: ${JSON.stringify(r.written)}`);
	console.log(`- after: ${JSON.stringify(r.after)}; advisor ${r.advisor}; startup model ${r.startup}`);
	console.log(`- a null default and a null advisor alone: default chain ${JSON.stringify(r.nulls.default)}, advisor ${r.nulls.advisor}`);
	const isBlocked = (x: string | null) => x !== null && (pattern === "*" || /gpt-6-luna/i.test(x));
	const ROLES = ["default", "task", "smol", "custom", "advisor"];
	const CONFIGURED = ["default", "smol", "custom", "advisor"];
	check(`1 ${label}: the premise: every configured role reached the blocked model before the write`, CONFIGURED.every(k => r.before[k].some(isBlocked)), JSON.stringify(r.before));
	check(`1 ${label}: no role resolves to a blocked model, by @role or by its chain`, ROLES.every(k => !isBlocked(r.after[k].resolve) && !r.after[k].chain.some(isBlocked)), JSON.stringify(r.after));
	check(`1 ${label}: the advisor and the startup pick are not blocked`, !isBlocked(r.advisor) && !isBlocked(r.startup), `advisor ${r.advisor}, startup ${r.startup}`);
	if (pattern === "*") check(`1 ${label}: each role runs nothing`, ROLES.every(k => r.after[k].resolve === null && r.after[k].chain.length === 0) && r.advisor === null, JSON.stringify(r.after));
	else check(`1 ${label}: each configured role runs on an allowed model`, CONFIGURED.every(k => r.after[k].resolve !== null) && r.advisor !== null, JSON.stringify(r.after));
	check(`1 ${label}: a null advisor alone brings a built-in default back (not a block)`, r.nulls.advisor !== null, JSON.stringify(r.nulls));
}

// --- 2. the first request ----------------------------------------------------------------------------
console.log("\n## 2. The first provider request of a session that starts in no sphere");
const runs: { label: string; config: Record<string, unknown>; args: string[]; mode: string; want: string }[] = [
	{ label: "2a modelRoles.default restricted", config: { modelRoles: { default: RESTRICTED } }, args: [], mode: "start", want: ALLOWED },
	{ label: "2b --model restricted", config: { modelRoles: { default: ALLOWED } }, args: ["--model", RESTRICTED], mode: "start", want: ALLOWED },
	{ label: "2c baseline: no write", config: { modelRoles: { default: RESTRICTED } }, args: [], mode: "none", want: RESTRICTED },
];
for (const run of part === "1" || part === "3" ? [] : runs) {
	const { l, log } = lab("settle-3c1-start", run.config);
	fs.rmSync(log, { force: true });
	await rpc(l, l.home, [{ id: "p", type: "prompt", message: "Reply with the single word OK. Do not call any tool." }], {
		args: [...run.args, "--auto-approve"],
		env: { SETTLE_MODE: run.mode },
		until: () => lines(log).some(x => x.ev === "request"),
		timeoutMs: 120_000,
		settleMs: 4000,
	});
	const recs = lines(log);
	const start = recs.find(x => x.ev === "session_start");
	const w = recs.find(x => x.ev === "written");
	const reqs = recs.filter(x => x.ev === "request" && x.agent === "main");
	console.log(`### ${run.label}`);
	console.log(`- factory: modelRoles.default ${recs.find(x => x.ev === "factory")?.default}; session_start: model ${start?.model}; write: ${JSON.stringify(w ?? null)}; requests: ${reqs.map(x => `${x.modelString} (+${x.at - (start?.at ?? 0)} ms after session_start)`).join(", ")}`);
	if (run.mode === "start") {
		check(`${run.label}: the premise: the session held the restricted model at session_start`, start?.model === RESTRICTED, String(start?.model));
		check(`${run.label}: the write and setModel landed before the first request`, Boolean(w) && reqs.length > 0 && reqs[0].at > w.at, `written at +${w ? w.at - start.at : "-"} ms, first request at +${reqs[0] ? reqs[0].at - start.at : "-"} ms`);
	}
	check(`${run.label}: every request runs on ${run.want}`, reqs.length > 0 && reqs.every(x => x.modelString === run.want), reqs.map(x => x.modelString).join(", "));
}

// --- 3. the advisor after the write (follow-up) ------------------------------------------------------
if (!part || part === "3") {
	console.log("\n## 3. The advisor follows omp's advisor rule (glm restricted, a start in no sphere)");
	const GLM = { version: 2, spheres: [], lists: { training: { restricted: true, items: ["model:*zai-glm-*"] } } };
	// The third value: omp's pick that the orchestrator's table gives; undefined where it depends on omp's built-in defaults.
	const rows: [string, Record<string, string>, string | null | undefined][] = [
		["advisor: mistral/zai-glm-5-3:medium", { advisor: "mistral/zai-glm-5-3:medium" }, null],
		["advisor: mistral/zai-glm-5-3:medium, anthropic/claude-haiku-4-5", { advisor: "mistral/zai-glm-5-3:medium, anthropic/claude-haiku-4-5" }, "anthropic/claude-haiku-4-5"],
		["no advisor, slow: anthropic/claude-opus-5-5:max", { slow: "anthropic/claude-opus-5-5:max" }, "anthropic/claude-opus-5-5"],
		["no advisor, no slow", {}, undefined],
	];
	for (const [i, [label, roles, want]] of rows.entries()) {
		const lab = makeLab(`settle-3c1-advisor-${i}`, { extension: false, config: { modelRoles: { default: ALLOWED, ...roles } } });
		const [r] = await oracle(lab, [{ name: label, spheresFile: GLM, allow: [], deny: [] }]);
		const detail = `before the write over the allowed pool: ${r?.advisorBefore}; after the write over the whole pool: ${r?.advisorAfter}; modelRoles.advisor written: ${JSON.stringify(r?.fast?.modelRoles?.advisor)}, chain ${JSON.stringify(r?.fast?.["retry.fallbackChains"]?.advisor)}`;
		check(`3 ${label}: omp's advisor after the write equals its pick over the allowed models`, Boolean(r) && !r.error && r.advisorAfter === r.advisorBefore && (want === undefined || r.advisorAfter === want), detail);
	}
}

console.log(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
process.exit(failures.length ? 1 : 0);
