#!/usr/bin/env bun
// Brief 3C1 follow-up: the fast plan equals the exact plan (dev/spheres/design-history.md "Restricted models" §8), on the touch
// lab's config, on the same with a wildcard chain entry (`openai-codex/*`, brief 4B2b: the only path that calls
// omp's parseRetryFallbackWildcard), and on a copy of `modelRoles` and `retry.fallbackChains` from
// ~/.omp/agent/config.yml when present (read only), for spheres files with no model policy, with patterns for muse and glm, for
// muse only, and the touch lab's (luna, deny). One `get_state` session per config, no model call. Exits 1 when
// a case differs. One of the checks to run after an omp update (dev/spheres/design-history.md "When the extension did not load" §7).
//   bun probes/oracle.ts
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { makeLab, oracle, write, type OracleCase } from "./lab.ts";

// The two model strings of probes/touch.ts (not imported: that module runs its probes when loaded).
const STRICT = "anthropic/claude-haiku-4-5";
const ALLOWED = "openai-codex/gpt-6-luna";
const MUSE_GLM = { version: 2, spheres: [], lists: { training: { restricted: true, items: ["model:*/meta/muse-spark-*-contributor", "model:*zai-glm-*"] } } };
const MUSE = { version: 2, spheres: [], lists: { training: { restricted: true, items: ["model:*/meta/muse-spark-*-contributor"] } } };
const LUNA = {
	version: 2,
	spheres: [],
	lists: { luna: { restricted: true, items: ["model:*/gpt-6-luna"] }, "deny-both": { items: ["provider:anthropic", "provider:openai-codex"] }, "no-astra": { items: ["model:openai-codex/gpt-6-astra"] }, "no-red": { items: ["provider:mistral"] } },
	
};
const cases: OracleCase[] = [
	{ name: "no model policy", spheresFile: { version: 2, spheres: [] }, allow: [], deny: [] },
	{ name: "muse+glm, in no sphere", spheresFile: MUSE_GLM, allow: [], deny: [] },
	{ name: "muse+glm, allowed", spheresFile: MUSE_GLM, allow: ["training"], deny: [] },
	{ name: "muse only, in no sphere", spheresFile: MUSE, allow: [], deny: [] },
	{ name: "muse only, allowed", spheresFile: MUSE, allow: ["training"], deny: [] },
	{ name: "luna, in no sphere", spheresFile: LUNA, allow: [], deny: [] },
	{ name: "luna, allowed", spheresFile: LUNA, allow: ["luna"], deny: [] },
	{ name: "luna, allowed, deny no-astra", spheresFile: LUNA, allow: ["luna"], deny: ["no-astra"] },
	{ name: "luna, in no sphere, deny deny-both", spheresFile: LUNA, allow: [], deny: ["deny-both"] },
	{ name: "luna, in no sphere, deny no-red", spheresFile: LUNA, allow: [], deny: ["no-red"] },
];
const configs: [string, Record<string, unknown>][] = [
	["touch lab", { modelRoles: { default: ALLOWED, task: STRICT, smol: STRICT }, retry: { fallbackChains: { default: [STRICT], task: [], smol: [] } } }],
	["touch lab, a wildcard chain entry", { modelRoles: { default: ALLOWED, task: STRICT, smol: STRICT }, retry: { fallbackChains: { default: [STRICT, "openai-codex/*"], task: [], smol: [] } } }],
];
const failures: string[] = [];
async function checkConfig(i: number, label: string, config: Record<string, unknown>, synthetic = false) {
	const lab = makeLab(`oracle-${i}`, { extension: false, config: synthetic ? { ...config, auth: undefined } : config });
	// Use a dummy key for get_state. Route startup discovery through loopback.
	if (synthetic) {
		const baseUrl = "http://127.0.0.1:9";
		// omp also fetches public catalogs for providers without credentials.
		Object.assign(lab.env, {
			HTTP_PROXY: baseUrl, HTTPS_PROXY: baseUrl, ALL_PROXY: baseUrl,
			http_proxy: baseUrl, https_proxy: baseUrl, all_proxy: baseUrl,
			NO_PROXY: "127.0.0.1", no_proxy: "127.0.0.1",
		});
		const provider = {
			apiKey: "simul-spheres-oracle-no-model-calls",
			baseUrl,
			transport: "pi-native",
		};
		write(path.join(lab.agent, "models.yml"), Bun.YAML.stringify({
			providers: { anthropic: provider, "openai-codex": provider },
		}));
	}
	const recs = await oracle(lab, cases);
	console.log(`\n## ${label}\n| case | fast ms | exact ms | roles written (fast) | equal |\n|---|---|---|---|---|`);
	for (const c of cases) {
		const r = recs.find(x => x.name === c.name);
		const equal = Boolean(r) && !r!.error && Bun.deepEquals(r!.fast, r!.exact) && r!.extraWrites.length === 0 && Bun.deepEquals(r!.after, r!.before);
		const written = r?.fast ? Object.keys(r.fast.modelRoles ?? {}).filter(k => !Bun.deepEquals(r.fast.modelRoles[k], r.before.modelRoles?.[k])) : [];
		console.log(`| ${c.name} | ${r?.fastMs ?? "-"} | ${r?.exactMs ?? "-"} | ${written.join(", ") || "none"} | ${equal ? "yes" : `NO${r?.error ? ` (${r.error})` : ""}`} |`);
		if (!equal) failures.push(`${label}: ${c.name}`);
	}
	if (label === "touch lab, a wildcard chain entry") {
		// The fast and the exact plan share the chain-entry check (roles.ts `entry`), so equality cannot show a changed
		// parseRetryFallbackWildcard. The behaviour itself: under the deny no-astra the entry `openai-codex/*` can reach
		// the denied openai-codex/gpt-6-astra, so it leaves the default chain, and the other entry stays.
		const chain = recs.find(x => x.name === "luna, allowed, deny no-astra")?.fast?.["retry.fallbackChains"]?.default;
		const ok = Bun.deepEquals(chain, [STRICT]);
		console.log(`- ${ok ? "PASS" : "FAIL"} the wildcard entry that reaches a denied model leaves the default chain: ${JSON.stringify(chain)}`);
		if (!ok) failures.push(`${label}: the wildcard entry that reaches a denied model leaves the default chain`);
	}
}
for (const [i, [label, config]] of configs.entries()) await checkConfig(i, label, config, true);

const configPath = path.join(os.homedir(), ".omp/agent/config.yml");
if (fs.existsSync(configPath)) {
	const real = Bun.YAML.parse(fs.readFileSync(configPath, "utf8")) as Record<string, any>;
	await checkConfig(configs.length, "The user's roles and chains", {
		modelRoles: real.modelRoles ?? {},
		retry: { fallbackChains: real.retry?.fallbackChains ?? {} },
	});
} else {
	console.log("Skipping the real-config cases: ~/.omp/agent/config.yml is missing.");
}
console.log(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
process.exit(failures.length ? 1 : 0);
