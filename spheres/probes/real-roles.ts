#!/usr/bin/env bun
// Brief 3C1 follow-up (the orchestrator's gate script, taken in): a lab with a copy of only `modelRoles` and
// `retry.fallbackChains` of the active omp profile's main config (read only), four spheres files, a start in no sphere and an allowed
// start each; `get_state` only, no prompt and no model call. Prints the time of the policy replacement at
// session_start (`replaceMs` of the start record) and the roles and chains it changed. Brief 4C1: each session also
// waits for the job of omp's first model refresh (the `grow` record) and prints its cost (`checkMs`) and what it changed.
//   bun probes/real-roles.ts
import * as fs from "node:fs";
import * as path from "node:path";
import { ompConfigFile } from "../src/move/common.ts";
import { lines, makeLab, ompEnv, reset, rpc, write } from "./lab.ts";
const real = Bun.YAML.parse(fs.readFileSync(ompConfigFile(), "utf8")) as Record<string, any>;
const modelRoles = real.modelRoles ?? {};
const fallbackChains = real.retry?.fallbackChains ?? {};
const lab = makeLab("gate-user", { config: { modelRoles, retry: { fallbackChains } } });
const H = lab.home;
write(`${H}/@open/proj/README.md`, "open\n");
write(`${H}/private/x.txt`, "x\n");
const cases: [string, unknown][] = [
	["no model policy (Step A state)", { version: 2, owner: "tools", spheres: [{ name: "open", projects_folder: `${H}/@open` }] }],
	["muse+glm restricted", { version: 2, owner: "tools", spheres: [{ name: "open", projects_folder: `${H}/@open`, allow: ["training"] }], lists: { training: { restricted: true, items: ["model:*/meta/muse-spark-*-contributor", "model:*zai-glm-*"] } } }],
	// Brief 4C2B: the model of each of default, task, smol, judge (a custom role) and advisor restricted (dev/spheres/design-history.md "What a role
	// does when its model is blocked").
	["five roles restricted", { version: 2, owner: "tools", spheres: [{ name: "open", projects_folder: `${H}/@open`, allow: ["mine"] }], lists: { mine: { restricted: true, items: ["model:anthropic/claude-opus-5-5", "model:openai-codex/gpt-6-astra", "model:*zai-glm-*", "model:openrouter/typesafe/*"] } } }],
	["muse only restricted", { version: 2, owner: "tools", spheres: [{ name: "open", projects_folder: `${H}/@open`, allow: ["training"] }], lists: { training: { restricted: true, items: ["model:*/meta/muse-spark-*-contributor"] } } }],
];
const diff = (a: Record<string, unknown>, b: Record<string, unknown>) => {
	const out: string[] = [];
	for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) if (JSON.stringify(a[k]) !== JSON.stringify(b[k])) out.push(`${k}: ${JSON.stringify(a[k])} -> ${JSON.stringify(b[k])}`);
	return out;
};
for (const [name, reg] of cases) {
	fs.mkdirSync(path.dirname(lab.spheresFile), { recursive: true });
	fs.writeFileSync(lab.spheresFile, JSON.stringify(reg, null, 2));
	for (const [label, cwd] of [["in no sphere", `${H}/private`], ["allowed", `${H}/@open/proj`]] as const) {
		reset(lab);
		await rpc(lab, cwd, [{ id: "s", type: "get_state" }], { args: ["--no-session"], timeoutMs: 60_000, until: () => lines(lab.trace).some(t => t.event === "start") && lines(lab.trace).some(t => t.event === "grow") });
		const start = lines(lab.trace).find(t => t.event === "start");
		const grow = lines(lab.trace).find(t => t.event === "grow");
		console.log(`\n== ${name} / ${label} start: replaceMs ${start?.replaceMs}, allow ${JSON.stringify(start?.tree?.allow)}`);
		console.log(`after omp's model refresh: ${grow ? `checkMs ${grow.checkMs}, replaced ${grow.replaced}${grow.replaced ? `, replaceMs ${grow.replaceMs}, changed ${JSON.stringify(grow.changed)}` : ""}${grow.error ? `, error ${grow.error}` : ""}` : "no grow record"}`);
		if (!start) continue;
		const r = diff(modelRoles, start.settings.modelRoles ?? {});
		const c = diff(fallbackChains, start.settings["retry.fallbackChains"] ?? {});
		console.log(r.length ? `roles changed:\n  ${r.join("\n  ")}` : "roles: no change");
		console.log(c.length ? `chains changed:\n  ${c.map(x => x.length > 420 ? `${x.slice(0, 420)}…` : x).join("\n  ")}` : "chains: no change");
	}
}

// Brief 4B1 settle §1: the time of `simul why` with these roles (the last spheres file above), 3 runs each.
for (const [label, cwd] of [["in no sphere", `${H}/private`], ["allowed", `${H}/@open/proj`]] as const) {
	const ms: number[] = [];
	for (let i = 0; i < 3; i++) {
		const t0 = Date.now();
		const p = Bun.spawnSync([path.join(import.meta.dir, "..", "..", "bin", "simul"), "why", "--json"], { cwd, env: ompEnv(lab), stdout: "pipe", stderr: "pipe" });
		ms.push(Date.now() - t0);
		if (p.exitCode !== 0) {
			console.log(`FAIL simul why (${label}): exit ${p.exitCode}: ${p.stderr.toString().slice(0, 300)}`);
			process.exitCode = 1;
		}
	}
	console.log(`\nsimul why --json (${label}): ${ms.join(", ")} ms`);
}
