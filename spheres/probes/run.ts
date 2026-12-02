#!/usr/bin/env bun
// The startup probe (brief 2), with the shape of today (dev/spheres/design-history.md "The README and the probes made true (brief 4C2B)" §2):
// sessions of the installed omp in the scratch lab $P/lab under /tmp/simul-spheres-probe, each checked against its
// expected value. Each check is printed PASS or FAIL with what was seen; the script exits 1 on any FAIL.
//   bun probes/run.ts [--model-calls] [KEY...]
// KEY runs only those sessions (the keys are printed in each heading). --model-calls adds a normal child and an
// isolated task in alpha-lite, with model calls on anthropic/claude-haiku-4-5 only. Writes $P/report.md.
import * as fs from "node:fs";
import * as path from "node:path";
import { modelAllowed, type ModelRule } from "../src/plan.ts";
import { spheresFile, type Lab, lines, makeLab, mcp, reset, ROOT, rpc, skill, write } from "./lab.ts";

const args = process.argv.slice(2);
const modelCalls = args.includes("--model-calls");
const only = args.filter(a => !a.startsWith("--"));
const TAG = "q7";
const SK = { alpha: `alpha-skill-${TAG}`, extra: `alpha-extra-${TAG}`, beta: `beta-skill-${TAG}` };
const HAIKU = "anthropic/claude-haiku-4-5";
const MUSE = "commandcode/meta/muse-spark-1.3-contributor";
const ASTRA = "openai-codex/gpt-6-astra";
const COMPOSER = "cursor/composer-2.5";
const SETTINGS_IDS = "skills.manualSkills,task.agentSoftRequestBudget";
const POLICY = ["modelRoles", "retry.fallbackChains", "disabledProviders"] as const;

// The config names the restricted model in one role and in two chains (a role chain and a model-key chain). The roles
// that a model call of this probe uses (`default`, and `task` for the child) are HAIKU with an empty chain, so no
// retry can go to another model: every provider request stays on HAIKU, and the probe counts them by model string.
const CONFIG_ROLES = { default: HAIKU, task: HAIKU, advisor: HAIKU, smol: HAIKU, designer: MUSE };
const CONFIG_CHAINS = { default: [], task: [], designer: [MUSE, HAIKU], [ASTRA]: [MUSE, COMPOSER] };
// The written policy where `training` is not allowed: the role takes the first allowed model of its chain, and the
// model-key chain loses the restricted entry ("Restricted models" §3).
const BLOCKED_ROLES = { ...CONFIG_ROLES, designer: HAIKU };
const BLOCKED_CHAINS = { ...CONFIG_CHAINS, designer: [], [ASTRA]: [COMPOSER] };

const out: string[] = [];
function say(s = ""): void {
	out.push(s);
	console.log(s);
}

const lab: Lab = makeLab("lab", { config: { modelRoles: CONFIG_ROLES, retry: { fallbackChains: CONFIG_CHAINS }, task: { isolation: { enabled: true } } } });
const H = lab.home;
const A = `${H}/@alpha`;
skill(`${A}/.agents`, SK.alpha);
skill(`${A}/.agents`, SK.extra);
mcp(lab, `${A}/.agents`, "alpha-mcp");
// A bundle module: it records each binding, so the probes see which sessions bind it.
const MODULES = path.join(lab.dir, "modules.jsonl");
write(
	`${A}/.agents/probe-module.ts`,
	`import * as fs from "node:fs";\nimport { threadId } from "node:worker_threads";\nexport default function (pi: any) {\n\tfs.appendFileSync(${JSON.stringify(MODULES)}, JSON.stringify({ pid: process.pid, thread: threadId }) + "\\n");\n}\n`,
);
skill(`${H}/@beta/.agents`, SK.beta);
mcp(lab, `${H}/@beta/.agents`, "beta-mcp");
for (const d of ["@alpha/proj", "@alpha/lite/proj", "@beta/proj", "@beta/loose", "@gamma/proj", "private/proj"]) fs.mkdirSync(`${H}/${d}`, { recursive: true });
// @alpha/proj is a git repo: a linked worktree and an isolated task copy come from it.
const git = (cwd: string, ...a: string[]) => {
	const r = Bun.spawnSync(["git", "-C", cwd, ...a], { stdout: "pipe", stderr: "pipe", env: { ...process.env, GIT_AUTHOR_NAME: "p", GIT_AUTHOR_EMAIL: "p@p", GIT_COMMITTER_NAME: "p", GIT_COMMITTER_EMAIL: "p@p" } });
	if (r.exitCode !== 0) throw new Error(`git ${a.join(" ")}: ${r.stderr}`);
};
// Project folders are git repos, as the user's are; omp's own project discovery stops at the repo root.
for (const repo of [`${A}/proj`, `${A}/lite/proj`, `${H}/@beta/proj`, `${H}/@gamma/proj`, `${H}/private/proj`]) {
	write(`${repo}/README.md`, "probe\n");
	git(repo, "init", "-q");
	git(repo, "add", ".");
	git(repo, "commit", "-qm", "probe");
}
const LINKED = `${ROOT}/linked-wt`;
fs.rmSync(LINKED, { recursive: true, force: true });
git(`${A}/proj`, "worktree", "add", "-q", LINKED);

const LISTS: Record<string, { restricted?: boolean; items: string[] }> = {
	training: { restricted: true, items: ["model:*/meta/muse-spark-*-contributor"] },
	"no-mistral": { items: ["provider:mistral"] },
	"no-composer": { items: ["model:cursor/composer-*"] },
	"alpha-lite-remove": { items: [`skill:${SK.extra}`, "mcp:alpha-mcp"] },
};
const REG = {
	version: 2,
	owner: "tools",
	spheres: [
		{ name: "alpha", projects_folder: A, allow: ["training"], settings: { "skills.manualSkills": ["probe-manual"], "task.agentSoftRequestBudget": { explore: 7 }, modelRoles: { default: "x/y" }, "mnemopi.mode": "remote" } },
		{ name: "alpha-lite", projects_folder: `${A}/lite`, deny: ["alpha-lite-remove"] },
		{ name: "beta", projects_folder: `${H}/@beta` },
		{ name: "gamma", projects_folder: `${H}/@gamma`, allow: ["training"], deny: ["no-mistral", "no-composer"] },
	],
	lists: LISTS,
};
spheresFile(lab, REG);
const ALPHA_WARNINGS = ["sphere alpha: settings.modelRoles is model policy; use lists, allow or deny; skipped", "sphere alpha: settings.mnemopi.mode is model policy; use lists, allow or deny; skipped"];

interface Seen {
	main: Record<string, any> | undefined;
	subs: Record<string, any>[];
	trace: Record<string, any>[];
	markers: string[];
	modules: Record<string, any>[];
	state: any;
	models: string[];
	requests: Record<string, any>[];
}

async function observe(cwd: string, env: Record<string, string | undefined> = {}, extra: { args?: string[]; commands?: any[]; until?: () => boolean; timeoutMs?: number } = {}): Promise<Seen> {
	reset(lab);
	fs.rmSync(MODULES, { force: true });
	const r = await rpc(
		lab,
		cwd,
		[{ id: "state", type: "get_state" }, { id: "models", type: "get_available_models" }, ...(extra.commands ?? [])],
		{ env: { SIMUL_SPHERES_OBSERVE_SKILLS: Object.values(SK).join(","), SIMUL_SPHERES_OBSERVE_IDS: SETTINGS_IDS, ...env }, args: extra.args, until: extra.until, timeoutMs: extra.timeoutMs },
	);
	const obs = lines(lab.observe);
	return {
		main: obs.find(o => o.agent?.kind === "main"),
		subs: obs.filter(o => o.agent?.kind === "sub"),
		trace: lines(lab.trace).filter(t => t.role !== "tree"), // brief 3B1 tree records: probes/touch.ts
		markers: fs.existsSync(lab.markers) ? fs.readFileSync(lab.markers, "utf8").split("\n").filter(Boolean).sort() : [],
		modules: lines(MODULES),
		state: (r.responses.state as any)?.data,
		models: ((r.responses.models as any)?.data?.models ?? []).map((m: any) => `${m.provider}/${m.id}`).sort(),
		requests: lines(lab.requests),
	};
}

// ---- checks ----

interface Check {
	name: string;
	ok: boolean;
	detail: string;
}
const failures: string[] = [];
const byModel: Record<string, number> = {};
const j = (x: unknown) => JSON.stringify(x);
const check = (name: string, ok: boolean, detail: string): Check => ({ name, ok, detail });
const same = (name: string, seen: unknown, want: unknown): Check => check(name, Bun.deepEquals(seen, want), `seen ${j(seen)}${Bun.deepEquals(seen, want) ? "" : `; want ${j(want)}`}`);

const v = (o: Record<string, any> | undefined, id: string) => o?.values?.[id]?.value;
const skillsOf = (o: Record<string, any> | undefined) => Object.entries(o?.skills ?? {}).filter(([, x]) => x).map(([k]) => k).sort();
const short = (p: string) => p.replace(`/private${ROOT}`, "$P").replace(ROOT, "$P");
const extsOf = (o: Record<string, any> | undefined) => ((v(o, "extensions") ?? []) as string[]).map(short);
const mainTrace = (s: Seen) => s.trace.find(x => x.role === "main");

/** The keys of `keys` from a role or chain record: omp adds keys of its own (`--model` writes `default`). */
const pick = (rec: Record<string, unknown> | undefined, keys: string[]) => Object.fromEntries(keys.map(k => [k, rec?.[k]]));

/** The rule of a session, from the spheres file and the allow and deny that the probe expects (not from the extension). */
function ruleFor(allow: string[], deny: string[]): ModelRule {
	const pats = (names: string[], kind: string) => names.flatMap(n => (LISTS[n]?.items ?? []).filter(p => p.startsWith(kind)).map(p => p.slice(kind.length)));
	return {
		disabledProviders: pats(deny, "provider:"),
		restricted: pats(Object.keys(LISTS).filter(n => LISTS[n].restricted), "model:"),
		allowed: pats(allow, "model:"),
		denied: pats(deny, "model:"),
	};
}
/** Every role value and chain entry that the rule blocks (a value as written, without its thinking suffix). */
function blockedNames(s: Seen, rule: ModelRule, o = s.main): string[] {
	const roles = Object.values(v(o, "modelRoles") ?? {}) as string[];
	const chains = Object.values(v(o, "retry.fallbackChains") ?? {}).flat() as string[];
	return [...roles, ...chains].filter(m => {
		const plain = String(m).replace(/:[a-z]+$/, "");
		return plain.includes("/") && plain !== "simul-spheres/blocked" && !modelAllowed({ plain, routed: plain }, rule);
	});
}

interface Want {
	spheres: string[];
	allow: string[];
	deny: string[];
	skills: string[];
	markers: string[];
	extensions: string[];
	warnings: string[];
	/** The policy settings that hold a runtime write after the start. */
	writes: string[];
	roles: Record<string, string>;
	chains: Record<string, string[]>;
}
const ALPHA_BUNDLE = "$P/lab/home/@alpha/.agents";
const BETA_BUNDLE = "$P/lab/home/@beta/.agents";
const W: Record<string, Want> = {
	alpha: { spheres: ["alpha"], allow: ["training"], deny: [], skills: [SK.extra, SK.alpha], markers: ["alpha-mcp"], extensions: [ALPHA_BUNDLE], warnings: ALPHA_WARNINGS, writes: [], roles: CONFIG_ROLES, chains: CONFIG_CHAINS },
	beta: { spheres: ["beta"], allow: [], deny: [], skills: [SK.beta], markers: ["beta-mcp"], extensions: [BETA_BUNDLE], warnings: [], writes: ["modelRoles", "retry.fallbackChains"], roles: BLOCKED_ROLES, chains: BLOCKED_CHAINS },
	lite: { spheres: ["alpha-lite", "alpha"], allow: [], deny: ["alpha-lite-remove"], skills: [SK.alpha], markers: [], extensions: [ALPHA_BUNDLE], warnings: ALPHA_WARNINGS, writes: ["modelRoles", "retry.fallbackChains"], roles: BLOCKED_ROLES, chains: BLOCKED_CHAINS },
	none: { spheres: [], allow: [], deny: [], skills: [], markers: [], extensions: [], warnings: [], writes: ["modelRoles", "retry.fallbackChains"], roles: BLOCKED_ROLES, chains: BLOCKED_CHAINS },
	gamma: { spheres: ["gamma"], allow: ["training"], deny: ["no-mistral", "no-composer"], skills: [], markers: [], extensions: [], warnings: [], writes: ["retry.fallbackChains", "disabledProviders"], roles: CONFIG_ROLES, chains: { ...CONFIG_CHAINS, [ASTRA]: [MUSE] } },
};

/** The checks of one start against its expected value; `o` is the session's observer record (main or child). */
function startChecks(s: Seen, w: Want, o = s.main, t = mainTrace(s)): Check[] {
	const rule = ruleFor(w.allow, w.deny);
	const roles = v(o, "modelRoles") ?? {};
	const chains = v(o, "retry.fallbackChains") ?? {};
	const writes = POLICY.filter(id => o?.values?.[id]?.runtime === true);
	return [
		same("spheres, allow and deny of the start folder", { spheres: t?.spheres, allow: t?.allow, deny: t?.deny }, { spheres: w.spheres, allow: w.allow, deny: w.deny }),
		same("skills in the system prompt", skillsOf(o), w.skills),
		same("MCP servers started", s.markers, w.markers),
		same("extensions", extsOf(o), w.extensions),
		same("warnings", t?.warnings ?? [], w.warnings),
		same("policy writes: the policy settings with a runtime write", writes, w.writes),
		same(`roles ${Object.keys(w.roles).join(", ")}`, pick(roles, Object.keys(w.roles)), w.roles),
		same(`chains ${Object.keys(w.chains).join(", ")}`, pick(chains, Object.keys(w.chains)), w.chains),
		same("no role value and no chain entry that the rule of the start blocks", blockedNames(s, rule, o), []),
	];
}

async function probe(key: string, title: string, run: () => Promise<Check[]>): Promise<void> {
	if (only.length && !only.includes(key)) return;
	say(`\n### ${title} (${key})`);
	let checks: Check[];
	try {
		checks = await run();
	} catch (e) {
		checks = [check("the session ran", false, String(e))];
	}
	for (const c of checks) {
		say(`- ${c.ok ? "PASS" : "FAIL"} ${c.name}: ${c.detail}`);
		if (!c.ok) failures.push(`${key}: ${c.name}`);
	}
}

say(`# simul-spheres startup probe (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Lab: $P = ${ROOT}; PI_CODING_AGENT_DIR, XDG_*_HOME, OMP_WORKTREE_DIR under $P/lab; spheres file $P/lab/config/simul/spheres.json.`);
say(`Config: modelRoles ${j(CONFIG_ROLES)}; retry.fallbackChains ${j(CONFIG_CHAINS)}. Lists ${j(LISTS)}.`);

await probe("alpha", "alpha: allows training", async () => startChecks(await observe(`${A}/proj`), W.alpha));
await probe("beta", "beta: allows nothing", async () => startChecks(await observe(`${H}/@beta/proj`), W.beta));
await probe("linked", "a linked worktree outside the tree counts as its primary checkout (alpha)", async () => startChecks(await observe(LINKED), W.alpha));
await probe("lite", "alpha-lite inside alpha: allows nothing; removes one skill and the MCP server", async () => startChecks(await observe(`${A}/lite/proj`), W.lite));
await probe("private", "a folder in no sphere", async () => startChecks(await observe(`${H}/private/proj`), W.none));
await probe("gamma", "gamma: allows training; denies the provider mistral and the models cursor/composer-*", async () => {
	const s = await observe(`${H}/@gamma/proj`);
	const beta = await observe(`${H}/@beta/proj`);
	return [
		...startChecks(s, W.gamma),
		same("providers: disabledProviders, and mistral among the available models and providers", { disabled: v(s.main, "disabledProviders"), models: s.models.filter(m => m.startsWith("mistral/")).length, providers: (s.main?.providers ?? []).includes("mistral") }, { disabled: ["mistral"], models: 0, providers: false }),
		check("providers: beta, with no deny, has mistral among its providers", (beta.main?.providers ?? []).includes("mistral") && beta.models.some(m => m.startsWith("mistral/")), `beta providers ${j(beta.main?.providers)}`),
	];
});

await probe("settings", "settings block: alpha vs beta", async () => {
	const a = await observe(`${A}/proj`);
	const b = await observe(`${H}/@beta/proj`);
	const row = (s: Seen) => ({
		manualSkills: [v(s.main, "skills.manualSkills"), s.main?.values?.["skills.manualSkills"]?.runtime],
		budget: [v(s.main, "task.agentSoftRequestBudget"), s.main?.values?.["task.agentSoftRequestBudget"]?.runtime],
		modelRolesDefault: v(s.main, "modelRoles")?.default,
	});
	return [
		same("alpha: the settings block is written; its two model-policy keys are not (modelRoles.default stays the config's)", row(a), { manualSkills: [["probe-manual"], true], budget: [{ explore: 7 }, true], modelRolesDefault: HAIKU }),
		same("beta: no settings block, so the defaults", row(b), { manualSkills: [[], false], budget: [{}, false], modelRolesDefault: HAIKU }),
	];
});

await probe("envspheres", "SIMUL_SPHERES", async () => {
	const cases: [string, string, Partial<Want>][] = [
		[`${H}/@beta/proj`, "+alpha", { spheres: ["beta", "alpha"], allow: [], skills: [SK.extra, SK.alpha, SK.beta], markers: ["alpha-mcp", "beta-mcp"], warnings: ALPHA_WARNINGS }],
		[`${H}/@beta/proj`, "-beta", { spheres: [], allow: [], skills: [], markers: [], warnings: [] }],
		[`${A}/proj`, "none", { spheres: [], allow: [], skills: [], markers: [], warnings: [] }],
		[`${A}/proj`, "-alpha", { spheres: [], allow: [], skills: [], markers: [], warnings: [] }],
		[`${H}/@beta/proj`, "+nope", { spheres: ["beta"], allow: [], skills: [SK.beta], markers: ["beta-mcp"], warnings: ['SIMUL_SPHERES: no sphere "nope" in the spheres file; skipped'] }],
		[`${H}/@beta/proj`, "+alpha,+alpha", { spheres: ["beta", "alpha"], allow: [], skills: [SK.extra, SK.alpha, SK.beta], markers: ["alpha-mcp", "beta-mcp"], warnings: ALPHA_WARNINGS }],
	];
	const checks: Check[] = [];
	for (const [cwd, value, w] of cases) {
		const s = await observe(cwd, { SIMUL_SPHERES: value });
		const t = mainTrace(s);
		const seen = { spheres: t?.spheres, allow: t?.allow, skills: skillsOf(s.main), markers: s.markers, warnings: t?.warnings ?? [], designer: v(s.main, "modelRoles")?.designer };
		checks.push(same(`SIMUL_SPHERES=${value} in ${short(cwd)}: spheres, allow, skills, MCP servers, warnings, and the role that no allowance blocks`, seen, { ...w, designer: HAIKU }));
	}
	return checks;
});

await probe("loose", "a folder outside any git repo, SIMUL_SPHERES=-beta", async () => {
	const s = await observe(`${H}/@beta/loose`, { SIMUL_SPHERES: "-beta" });
	// omp's own discovery walks up from a cwd outside a repo and finds <projects folder>/.agents/skills; the MCP server comes only through the extension.
	return [same("omp's own discovery finds the skill; no MCP server and no extension entry", { skills: skillsOf(s.main), markers: s.markers, extensions: extsOf(s.main) }, { skills: [SK.beta], markers: [], extensions: [] })];
});

for (const [key, fault] of [["faultfirst", "after-first-write"], ["faultall", "after-all-writes"]] as const) {
	await probe(key, `a failed start: SIMUL_SPHERES_TEST_FAULT=${fault} in alpha`, async () => {
		const reg = fs.readFileSync(lab.spheresFile, "utf8");
		fs.rmSync(lab.spheresFile);
		const base = await observe(`${A}/proj`);
		fs.writeFileSync(lab.spheresFile, reg);
		const s = await observe(`${A}/proj`, { SIMUL_SPHERES_TEST_FAULT: fault });
		const t = mainTrace(s);
		const differ = Object.keys(base.main?.values ?? {}).filter(id => !Bun.deepEquals(base.main!.values[id], s.main?.values?.[id]));
		return [
			same("the start failed and undid its writes", { status: t?.status, undone: t?.undone }, { status: "failed", undone: true }),
			same("every setting the extension can write equals its value with no spheres file (value, provenance, runtime override)", differ, []),
			same("no skill and no MCP server", { skills: skillsOf(s.main), markers: s.markers }, { skills: [], markers: [] }),
		];
	});
}

await probe("nofile", "no spheres file: the same as no extension", async () => {
	const reg = fs.readFileSync(lab.spheresFile, "utf8");
	fs.rmSync(lab.spheresFile);
	const link = path.join(lab.agent, "extensions", "simul-spheres.ts");
	const target = fs.readlinkSync(link);
	let withExt: Seen, without: Seen;
	try {
		withExt = await observe(`${A}/proj`);
		fs.rmSync(link);
		without = await observe(`${A}/proj`);
	} finally {
		if (!fs.existsSync(link)) fs.symlinkSync(target, link);
		fs.writeFileSync(lab.spheresFile, reg);
	}
	const norm = (st: any) => (st?.systemPrompt ?? []).join("\n").replace(/\d{4}-\d{2}-\d{2}[T ][\d:.]+Z?/g, "<time>");
	return [
		check("the system prompt is equal", norm(withExt.state) === norm(without.state) && norm(withExt.state).length > 0, `${norm(withExt.state).length} chars`),
		check("the tool list is equal", j(withExt.state?.dumpTools ?? null) === j(without.state?.dumpTools ?? null) && (withExt.state?.dumpTools?.length ?? 0) > 0, `${withExt.state?.dumpTools?.length} tools`),
		check("the available model ids are equal", Bun.deepEquals(withExt.models, without.models) && withExt.models.length > 0, `${withExt.models.length} models`),
		same("every setting the extension can write is equal", withExt.main?.values, without.main?.values),
		same("the extension's trace: no spheres file, nothing written", withExt.trace.map(t => ({ role: t.role, status: t.status, wrote: t.wrote })), [{ role: "main", status: "no spheres file", wrote: [] }]),
	];
});

if (modelCalls) {
	const prompt = (isolated: boolean) =>
		`Call the task tool exactly once, with one task: agent "task", ${isolated ? "isolated true, " : ""}solutionSpace "none", task "Reply with the single word OK. Do not call any tool." After it returns, reply DONE and stop.`;
	const IDS = ["extensions", "disabledExtensions", "modelRoles", "retry.fallbackChains", "disabledProviders"];
	for (const isolated of [false, true]) {
		const key = isolated ? "isolated" : "child";
		await probe(key, `${isolated ? "an isolated task (OMP_WORKTREE_DIR=$P/lab/wt)" : "a normal child"} of a session in alpha-lite, whose policy writes a role and two chains; --model haiku`, async () => {
			const lite = `${A}/lite/proj`;
			let s: Seen | null = null;
			// The model of every provider request of every attempt, also of an attempt that missed its premise.
			const models = new Set<string>();
			for (let attempt = 1; attempt <= 3 && !s?.subs.length; attempt++) {
				s = await observe(lite, {}, {
					args: ["--model", "haiku", "--auto-approve"],
					commands: [{ id: "prompt", type: "prompt", message: prompt(isolated) }],
					until: () => lines(lab.observe).some(o => o.agent?.kind === "sub") && lines(lab.trace).some(t => t.role !== "main" && t.role !== "tree"),
					timeoutMs: 240_000,
				});
				for (const q of s.requests) {
					byModel[q.model] = (byModel[q.model] ?? 0) + 1;
					models.add(q.model);
				}
				if (!s.subs.length) say(`- attempt ${attempt}: premise not met: no child started`);
			}
			const onHaiku = same("every provider request of every attempt runs on anthropic/claude-haiku-4-5", [...models], [HAIKU]);
			if (!s?.subs.length) return [check("premise: a child started", false, "no child in 3 attempts"), onHaiku];
			const sub = s.subs[0];
			const t = mainTrace(s);
			const ct = s.trace.find(x => x.role !== "main");
			const dups = Object.entries(sub.values).filter(([, x]: any) => Array.isArray(x.value) && new Set(x.value.map((e: unknown) => j(e))).size !== x.value.length).map(([k]) => k);
			const want = isolated
				? { role: "isolated-child", start: t?.start, spheres: t?.spheres, bound: [] }
				: { role: "child", start: t?.start, spheres: undefined, bound: t?.bound };
			return [
				...startChecks(s, W.lite),
				same("the child inherits the main session's extensions, removes, roles, chains and disabledProviders", Object.fromEntries(IDS.map(id => [id, v(sub, id)])), Object.fromEntries(IDS.map(id => [id, v(s!.main, id)]))),
				same("the child holds the written policy, not the config's", { roles: pick(v(sub, "modelRoles"), Object.keys(BLOCKED_ROLES)), chains: v(sub, "retry.fallbackChains") }, { roles: BLOCKED_ROLES, chains: BLOCKED_CHAINS }),
				same("the child sees the main session's skills", skillsOf(sub), skillsOf(s.main)),
				same("no array setting of the child holds an entry twice", dups, []),
				same(isolated ? "the isolated task binds no module itself (its discovery loads it) and maps its copy to the main start folder and spheres" : "the child binds the main session's bundle modules", { role: ct?.role, start: ct?.start, spheres: ct?.spheres, bound: ct?.bound }, want),
				same("the bundle module is bound once in the main session and once for the child", s.modules.length, 2),
				onHaiku,
			];
		});
	}
	say(`\n- provider requests by model string: ${j(byModel)}`);
}

say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
