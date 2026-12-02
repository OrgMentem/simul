import { describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import {
	bundleModules, modelPattern, moduleName, NO_MODEL, Overrides, parseEnvAreas, planPolicy, planStartup, areasFileFrom, reservedSetting, modelAllowed,
	type Plan, type PlanInput, type ModelRule, type SettingKind, type SettingView,
} from "../src/index.ts";
import { fakeRoles, name } from "./roles.ts";

const HOME = "/h";

/** omp settings the plan may read, with the lab's effective values. */
function settings(over: Record<string, unknown> = {}): Record<string, { kind: SettingKind; value: unknown }> {
	const base: Record<string, { kind: SettingKind; value: unknown }> = {
		extensions: { kind: "array", value: [] },
		disabledExtensions: { kind: "array", value: [] },
		"skills.ignoredSkills": { kind: "array", value: [] },
		"task.disabledAgents": { kind: "array", value: [] },
		"skills.customDirectories": { kind: "array", value: [] },
		disabledProviders: { kind: "array", value: [] },
		modelRoles: { kind: "record", value: { default: "anthropic/opus", advisor: "mistral/glm" } },
		"retry.fallbackChains": { kind: "record", value: { task: ["openai-codex/astra", "cursor/composer", "anthropic/opus"] } },
		"skills.manualSkills": { kind: "array", value: ["read"] },
		"task.agentSoftRequestBudget": { kind: "record", value: {} },
		"mnemopi.mode": { kind: "other", value: "local" },
		"tui.maxFps": { kind: "other", value: 30 },
	};
	for (const [id, value] of Object.entries(over)) base[id] = { ...base[id], value };
	return base;
}

const REG = {
	version: 1,
	owner: "tools",
	areas: [
		{ name: "dev", paths: ["/w/dev"] },
		{ name: "oss", paths: ["/w/dev/pub"], allow: ["training"] },
		{ name: "research", paths: ["/w/research", "/w/dev/pub"] },
		{ name: "clients", paths: ["/w/clients"], deny: ["student"], remove: ["skill:herdr", "skill:tern-*", "agent:explore", "mcp:zotero", "extension-module:rumen", "tool:x"] },
		{ name: "mixed", paths: ["/w/mixed"], allow: ["training", "mistral-roles"], deny: ["no-mistral"] },
		{ name: "two", paths: ["/w/two"], allow: ["training", "other-roles"] },
	],
	restricted: {
		training: { models: ["*/meta/muse-spark-*-contributor", "*zai-glm-*"] },
		"mistral-roles": { models: ["mistral/*"] },
		"other-roles": { models: ["commandcode/*"] },
	},
	deny: { student: { disabledProviders: ["openai-codex"] }, "no-mistral": { disabledProviders: ["mistral"] } },
};

const DIRS = new Set(["/w/dev/.agents", "/w/dev/pub/.agents", "/w/research/.agents", "/w/clients/.agents", "/x/extra"]);

function plan(anchor: string, opts: { reg?: unknown; envAreas?: string; over?: Record<string, unknown> } = {}) {
	const s = settings(opts.over);
	const input: PlanInput = {
		areasFile: areasFileFrom("reg" in opts ? opts.reg : REG, HOME),
		anchors: [anchor],
		home: HOME,
		envAreas: opts.envAreas,
		read: id => s[id],
		refuse: (id, value) => (s[id].kind === "array" && !Array.isArray(value) ? "not an array" : null),
		isDir: p => DIRS.has(p),
		pathKey: p => (p.startsWith("~/") ? HOME + p.slice(1) : p),
	};
	return planStartup(input);
}

const all = (p: Plan) => [...p.writes, ...p.policy];
const written = (p: Plan) => Object.fromEntries(all(p).map(w => [w.id, w.value]));

describe("attach", () => {
	test("no areas file: no write", () => {
		const p = plan("/w/dev/x", { reg: undefined });
		expect(all(p)).toEqual([]);
		expect(p.areas).toEqual([]);
	});

	test("a folder gets its area's bundle, and only that one", () => {
		expect(written(plan("/w/dev/x")).extensions).toEqual(["/w/dev/.agents"]);
		expect(written(plan("/w/research/x")).extensions).toEqual(["/w/research/.agents"]);
	});

	test("an entry another layer set stays, and the same bundle is not listed twice", () => {
		const p = plan("/w/dev/x", { over: { extensions: ["/opt/other", "~/../w/dev/.agents"] } });
		// pathKey maps "~/../w/dev/.agents" to "/h/../w/dev/.agents": not equal, so the canonical form is added.
		expect(written(p).extensions).toEqual(["/opt/other", "~/../w/dev/.agents", "/w/dev/.agents"]);
		const same = plan("/w/dev/x", { over: { extensions: ["/opt/other", "/w/dev/.agents"] } });
		expect(same.writes.find(w => w.id === "extensions")).toBeUndefined();
	});

	test("a folder in two areas gets both bundles, deepest first", () => {
		expect(written(plan("/w/dev/pub/r")).extensions).toEqual(["/w/dev/pub/.agents", "/w/research/.agents", "/w/dev/.agents"]);
	});

	test("a bundle's skills folder also goes into skills.customDirectories", () => {
		DIRS.add("/w/dev/.agents/skills");
		try {
			expect(written(plan("/w/dev/x"))["skills.customDirectories"]).toEqual(["/w/dev/.agents/skills"]);
		} finally {
			DIRS.delete("/w/dev/.agents/skills");
		}
	});

	test("projects_folder false: no default bundle; listed bundles still attach", () => {
		const reg = { ...REG, areas: [{ name: "oss", paths: ["/w/dev/pub"], projects_folder: false, bundles: ["/x/extra"] }] };
		expect(written(plan("/w/dev/pub/r", { reg })).extensions).toEqual(["/x/extra"]);
		const withBase = { ...REG, areas: [{ name: "oss", paths: ["/w/dev/pub"], bundles: ["/x/extra"] }] };
		expect(written(plan("/w/dev/pub/r", { reg: withBase })).extensions).toEqual(["/w/dev/pub/.agents", "/x/extra"]);
	});

	test("bundles adds folders; a missing listed bundle warns", () => {
		const reg = { ...REG, areas: [{ name: "dev", paths: ["/w/dev"], bundles: ["/x/extra", "/x/missing", "rel"] }] };
		const p = plan("/w/dev/x", { reg });
		expect(written(p).extensions).toEqual(["/w/dev/.agents", "/x/extra"]);
		expect(p.warnings.some(w => w.includes("/x/missing"))).toBe(true);
		expect(p.warnings.some(w => w.includes('"rel"'))).toBe(true);
	});

	test("remove ids map to their settings; an unknown id warns", () => {
		const p = plan("/w/clients/m");
		const w = written(p);
		expect(w.disabledExtensions).toEqual(["skill:herdr", "mcp:zotero", "extension-module:rumen"]);
		expect(w["skills.ignoredSkills"]).toEqual(["tern-*"]);
		expect(w["task.disabledAgents"]).toEqual(["explore"]);
		expect(p.warnings.some(x => x.includes("tool:x"))).toBe(true);
	});
});

describe("allows and denies at startup", () => {
	test("a folder with an allow gets the allows of its deepest area; the factory writes no role and no chain", () => {
		const p = plan("/w/dev/pub/r");
		expect(p.allow).toEqual(["training"]);
		for (const a of ["/w/dev/pub/r", "/elsewhere/x", "/w/dev/x", "/w/research/x", "/w/mixed/x"]) {
			const ids = all(plan(a)).map(w => w.id);
			expect(ids).not.toContain("retry.fallbackChains");
			expect(ids).not.toContain("modelRoles");
		}
	});

	test("a deny adds its providers to disabledProviders", () => {
		const w = written(plan("/w/mixed/x"));
		expect(w.disabledProviders).toEqual(["mistral"]);
	});

	test("a path-scoped entry of a list stays in the written value", () => {
		const scoped = { path: "/elsewhere", providers: ["x"] };
		const input = plan("/w/clients/m");
		const s2 = settings();
		const p = planStartup({
			areasFile: areasFileFrom(REG, HOME), anchors: ["/w/clients/m"], home: HOME,
			read: id => (id === "disabledProviders" ? { ...s2[id], keep: [scoped] } : s2[id]),
			refuse: () => null, isDir: x => DIRS.has(x), pathKey: x => x,
		});
		expect(written(input).disabledProviders).toEqual(["openai-codex"]);
		expect(written(p).disabledProviders).toEqual(["openai-codex", scoped]);
	});

	test("an undefined restricted list or deny warns and applies nothing", () => {
		const reg = { ...REG, restricted: {}, deny: {} };
		const p = plan("/w/clients/x", { reg });
		expect(all(p).map(w => w.id)).not.toContain("disabledProviders");
		expect(p.warnings.some(x => x.includes("deny student is not defined"))).toBe(true);
		expect(plan("/w/dev/pub/r", { reg }).warnings.some(x => x.includes("restricted training is not defined"))).toBe(true);
	});

	test("writes go in order: attach, settings blocks, denies", () => {
		const reg = { ...REG, areas: [{ ...REG.areas[4], settings: { "tui.maxFps": 60 }, remove: ["agent:a"] }] };
		const p = plan("/w/mixed/x", { reg });
		expect(all(p).map(w => w.id)).toEqual(["task.disabledAgents", "tui.maxFps", "disabledProviders"]);
	});

	test("planning again over the written values writes nothing (a child restates nothing)", () => {
		for (const a of ["/w/dev/pub/r", "/w/mixed/x", "/w/clients/m"]) {
			const first = plan(a);
			const again = plan(a, { over: written(first) });
			expect(all(again)).toEqual([]);
		}
	});
});

describe("restricted models (brief 3C1)", () => {
	const rule = (o: Partial<ModelRule>): ModelRule => ({ disabledProviders: [], restricted: [], allowed: [], denied: [], ...o });
	const blocks = (pattern: string, model: string) => !modelAllowed(name(model), rule({ restricted: [pattern] }));

	test("a * matches any run, also across /, at each end and in the middle", () => {
		expect(blocks("*/meta/muse-spark-*-contributor", "commandcode/meta/muse-spark-1.3-contributor")).toBe(true);
		expect(blocks("*/meta/muse-spark-*-contributor", "openrouter/meta/muse-spark-1.3")).toBe(false);
		expect(blocks("*zai-glm-*", "mistral/zai-glm-5-3")).toBe(true);
		expect(blocks("commandcode/*", "commandcode/meta/muse-spark-1.3")).toBe(true);
		expect(blocks("commandcode*contributor", "commandcode/meta/x-contributor")).toBe(true);
		expect(blocks("mistral/zai-glm-5-3", "mistral/zai-glm-5-3-flash")).toBe(false);
		// Every other character is literal.
		expect(blocks("a.b/c?", "axb/cd")).toBe(false);
		expect(blocks("a.b/[c]", "a.b/[c]")).toBe(true);
	});

	test("letter case does not count; a thinking suffix is not part of the model", () => {
		expect(blocks("*/Meta/MUSE-*", "openrouter/meta/muse-spark-1.3")).toBe(true);
		expect(blocks("mistral/zai-glm-5-3:medium", "mistral/zai-glm-5-3")).toBe(true);
		expect(blocks("mistral/zai-glm-5-3:AUTO", "mistral/zai-glm-5-3")).toBe(true);
		expect(modelPattern("x/y:high").test("x/y:high")).toBe(false);
	});

	test("a pinned route matches by its @upstream form and by provider/id", () => {
		expect(blocks("openrouter/z-ai/glm-5.3@cerebras", "openrouter/z-ai/glm-5.3@cerebras")).toBe(true);
		expect(blocks("openrouter/z-ai/glm-5.3@cerebras", "openrouter/z-ai/glm-5.3@fireworks")).toBe(false);
		expect(blocks("openrouter/z-ai/glm-5.3", "openrouter/z-ai/glm-5.3@fireworks")).toBe(true);
		expect(blocks("*@cerebras", "openrouter/z-ai/glm-5.3@cerebras")).toBe(true);
	});

	test("one pattern blocks one model through two providers; an unrelated model of the same provider stays allowed", () => {
		const reg = areasFileFrom({ ...REG, restricted: { training: REG.restricted.training } }, HOME);
		const r = planPolicy({ areasFile: reg, allow: [], deny: [], read: id => settings()[id] });
		expect(modelAllowed(name("commandcode/meta/muse-spark-1.3-contributor"), r)).toBe(false);
		expect(modelAllowed(name("openrouter/meta/muse-spark-1.3-contributor"), r)).toBe(false);
		expect(modelAllowed(name("commandcode/meta/muse-spark-1.3"), r)).toBe(true);
		expect(modelAllowed(name("openrouter/meta/muse-spark-1.3"), r)).toBe(true);
	});

	test("a model is allowed while one allow in force matches it, also when another allow names it too", () => {
		const reg = areasFileFrom(REG, HOME);
		const read = (id: string) => settings()[id];
		const muse = name("commandcode/meta/muse-spark-1.3-contributor");
		// training and other-roles both match it.
		expect(modelAllowed(muse, planPolicy({ areasFile: reg, allow: ["other-roles"], deny: [], read }))).toBe(true);
		expect(modelAllowed(muse, planPolicy({ areasFile: reg, allow: ["training"], deny: [], read }))).toBe(true);
		expect(modelAllowed(muse, planPolicy({ areasFile: reg, allow: ["mistral-roles"], deny: [], read }))).toBe(false);
		expect(modelAllowed(name("commandcode/other"), planPolicy({ areasFile: reg, allow: ["training"], deny: [], read }))).toBe(false);
	});

	test("a deny pattern wins over an allow; a deny's provider is denied", () => {
		const reg = areasFileFrom({ ...REG, deny: { ...REG.deny, "no-muse": { models: ["*muse*"], disabledProviders: ["cursor"] } } }, HOME);
		const r = planPolicy({ areasFile: reg, allow: ["training"], deny: ["no-muse"], read: id => settings()[id] });
		expect(modelAllowed(name("commandcode/meta/muse-spark-1.3-contributor"), r)).toBe(false);
		expect(modelAllowed(name("mistral/zai-glm-5-3"), r)).toBe(true);
		expect(modelAllowed(name("cursor/composer"), r)).toBe(false);
		expect(r.disabledProviders).toEqual(["cursor"]);
	});

	test("an entry that is not a non-empty string blocks nothing, and the plan names the restricted list or deny", () => {
		const reg = areasFileFrom({ ...REG, restricted: { bad: { models: ["x/*", 7, "", null] }, worse: { models: "x/*" } }, deny: { lim: { models: [{}] } } }, HOME);
		const p = planPolicy({ areasFile: reg, allow: [], deny: [], read: id => settings()[id] });
		expect(p.restricted).toEqual(["x/*"]);
		expect(p.warnings.filter(w => w.startsWith("restricted bad: models entry"))).toHaveLength(3);
		expect(p.warnings.some(w => w.startsWith("restricted worse: models is not a list"))).toBe(true);
		expect(p.warnings.some(w => w.startsWith("deny lim: models entry"))).toBe(true);
	});

	// The role writes, through a fake of omp's resolution (test/roles.ts).
	const POOL = [
		"anthropic/opus", "anthropic/haiku", "openai-codex/astra", "commandcode/meta/muse-spark-1.3-contributor", "openrouter/meta/muse-spark-1.3-contributor",
		"mistral/zai-glm-5-3", "cursor/composer", "openrouter/z-ai/glm-5.3@cerebras",
	];
	function policy(config: Record<string, unknown>, allow: string[], deny: string[] = [], defaults: Record<string, string[]> = {}) {
		const s = settings(config);
		const read = (id: string): SettingView | undefined => s[id];
		const roles = fakeRoles(read, POOL, defaults);
		const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow, deny, read, roles });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown> | undefined>;
		return { p, roles: w.modelRoles, chains: w["retry.fallbackChains"] };
	}
	const OWNER = {
		modelRoles: { default: "anthropic/opus", smol: "mistral/zai-glm-5-3:auto", advisor: "mistral/zai-glm-5-3:medium" },
		"retry.fallbackChains": { task: ["openai-codex/astra", "commandcode/meta/muse-spark-1.3-contributor", "cursor/composer", "anthropic/opus"] },
	};

	test("a role whose chain reaches a blocked model gets its first allowed candidate and the rest as an explicit chain", () => {
		const { roles, chains } = policy({ ...OWNER, modelRoles: { ...OWNER.modelRoles, task: "commandcode/meta/muse-spark-1.3-contributor" } }, []);
		expect(roles?.task).toBe("openai-codex/astra");
		expect(chains?.task).toEqual(["cursor/composer", "anthropic/opus"]);
		expect(roles?.default).toBe("anthropic/opus"); // a role that reaches no blocked model is not written
		expect(chains?.default).toBeUndefined();
	});

	test("with no allowed candidate the role resolves to nothing and its chain is empty", () => {
		const { roles, chains } = policy(OWNER, []);
		expect(roles?.smol).toBe(NO_MODEL);
		expect(chains?.smol).toEqual([]);
		expect(roles?.advisor).toBe(NO_MODEL);
		expect(chains?.advisor).toEqual([]);
	});

	test("a session with an allow writes nothing for the models its allows allow", () => {
		const { roles, chains } = policy(OWNER, ["training"]);
		expect(roles).toBeUndefined();
		expect(chains).toBeUndefined();
	});

	test("roles given as a short name, a comma list and a glob are resolved, never compared as text", () => {
		const { roles, chains } = policy(
			{ modelRoles: { default: "anthropic/opus", smol: "muse-spark-1.3-contributor", custom: "nothing/here, openrouter/meta/muse-spark-1.3-contributor, anthropic/haiku", plan: "*/meta/muse*" }, "retry.fallbackChains": { smol: ["anthropic/haiku"], custom: [], plan: ["cursor/composer"] } },
			[],
		);
		// The comma list: its first entry resolves to nothing, its second is blocked, its third is allowed.
		expect(roles).toMatchObject({ smol: "anthropic/haiku", custom: "anthropic/haiku", plan: "cursor/composer" });
		expect(chains).toMatchObject({ smol: [], custom: [], plan: [] });
	});

	test("a thinking suffix and an @upstream pin stay on the written selector", () => {
		const { roles, chains } = policy({ modelRoles: { default: "anthropic/opus", smol: "*zai-glm-5-3:high" }, "retry.fallbackChains": { smol: ["openrouter/z-ai/glm-5.3@cerebras:low", "anthropic/haiku:low"] } }, []);
		expect(roles?.smol).toBe("openrouter/z-ai/glm-5.3@cerebras:low");
		expect(chains?.smol).toEqual(["anthropic/haiku:low"]);
	});

	test("an unconfigured role whose built-in defaults reach a blocked model is written", () => {
		const s = settings({ modelRoles: { default: "anthropic/opus" }, "retry.fallbackChains": {} });
		const read = (id: string): SettingView | undefined => s[id];
		const r = fakeRoles(read, POOL, { slow: ["mistral/zai-glm-5-3", "anthropic/opus"] }, ["default", "slow"]);
		const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow: [], deny: [], read, roles: r });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
		expect(w.modelRoles.slow).toBe("anthropic/opus");
		expect(w["retry.fallbackChains"].slow).toEqual([]);
		expect(w.modelRoles.default).toBe("anthropic/opus");
	});

	test("every other chain drops each entry that can name a blocked model; an empty chain is written as []", () => {
		const { chains } = policy(
			{
				modelRoles: { default: "anthropic/opus" },
				"retry.fallbackChains": { "chatgpt-web/*": ["mistral/zai-glm-5-3", "anthropic/opus"], "anthropic/opus": ["commandcode/*"], "cursor/*": ["anthropic/haiku"] },
			},
			[],
		);
		expect(chains?.["chatgpt-web/*"]).toEqual(["anthropic/opus"]);
		expect(chains?.["anthropic/opus"]).toEqual([]);
		expect(chains?.["cursor/*"]).toEqual(["anthropic/haiku"]);
	});

	test("a model that omp pins to an @upstream after the pool filter is checked again", () => {
		const reg = areasFileFrom({ ...REG, restricted: { pin: { models: ["*@cerebras"] } } }, HOME);
		const pinned = "openrouter/z-ai/glm-5.3@cerebras";
		const s = settings({ modelRoles: { default: "anthropic/opus", plan: pinned, advisor: pinned }, "retry.fallbackChains": { plan: [], advisor: [] } });
		const read = (id: string): SettingView | undefined => s[id];
		const p = planPolicy({ areasFile: reg, allow: [], deny: [], read, roles: fakeRoles(read, ["anthropic/opus", "openrouter/z-ai/glm-5.3"]) });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
		expect(w.modelRoles.plan).toBe(NO_MODEL);
		expect(w.modelRoles.advisor).toBe(NO_MODEL);
	});

	test("whether a role needs a write is decided after the denies' providers are denied", () => {
		const reg = areasFileFrom({ ...REG, deny: { "no-anthropic": { disabledProviders: ["anthropic"] } } }, HOME);
		const s = settings({ modelRoles: { default: "cursor/composer", advisor: "anthropic/opus, mistral/zai-glm-5-3" }, "retry.fallbackChains": { advisor: [] } });
		const read = (id: string): SettingView | undefined => s[id];
		const p = planPolicy({ areasFile: reg, allow: [], deny: ["no-anthropic"], read, roles: fakeRoles(read, POOL) });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
		expect(w.modelRoles.advisor).toBe(NO_MODEL);
	});

	test("a role that resolves to a blocked model in any consumer's pool is written", () => {
		const s = settings({ modelRoles: { default: "anthropic/opus", tiny: "local/tiny-m, mistral/zai-glm-5-3" }, "retry.fallbackChains": { tiny: [] } });
		const read = (id: string): SettingView | undefined => s[id];
		// local/tiny-m is not in the chat pool: there the list resolves to the blocked model.
		const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow: [], deny: [], read, roles: fakeRoles(read, [...POOL, "local/tiny-m"], {}, ["default"], ["local/tiny-m"]) });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
		expect(w.modelRoles.tiny).toBe("local/tiny-m");
	});

	test("a chain entry that resolves to a blocked model in the chat pool is dropped", () => {
		const s = settings({ modelRoles: { default: "anthropic/opus" }, "retry.fallbackChains": { "anthropic/opus": ["local/tiny-m, mistral/zai-glm-5-3", "anthropic/haiku"] } });
		const read = (id: string): SettingView | undefined => s[id];
		const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow: [], deny: [], read, roles: fakeRoles(read, [...POOL, "local/tiny-m"], {}, ["default"], ["local/tiny-m"]) });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
		expect(w["retry.fallbackChains"]["anthropic/opus"]).toEqual(["anthropic/haiku"]);
	});

	test("the advisor follows omp's advisor rule: a configured advisor wins outright and gets no built-in default", () => {
		// The built-in advisor defaults start with a blocked model, so the advisor needs a write in each row.
		const defaults = { advisor: ["mistral/zai-glm-5-3", "openai-codex/astra", "anthropic/opus"] };
		const advisor = (roles: Record<string, string>, chains: Record<string, string[]> = {}) => {
			const s = settings({ modelRoles: { default: "anthropic/opus", ...roles }, "retry.fallbackChains": chains });
			const read = (id: string): SettingView | undefined => s[id];
			const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow: [], deny: [], read, roles: fakeRoles(read, POOL, defaults, ["default", "advisor"]) });
			const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
			return [w.modelRoles?.advisor, w["retry.fallbackChains"]?.advisor];
		};
		// A configured advisor whose model is blocked: no advisor.
		expect(advisor({ advisor: "mistral/zai-glm-5-3:medium" })).toEqual([NO_MODEL, []]);
		// A comma list: the next model the person named; its chain only what the person named.
		expect(advisor({ advisor: "mistral/zai-glm-5-3:medium, anthropic/haiku" })).toEqual(["anthropic/haiku", []]);
		expect(advisor({ advisor: "mistral/zai-glm-5-3:medium, anthropic/haiku" }, { advisor: ["cursor/composer", "mistral/zai-glm-5-3"] })).toEqual(["anthropic/haiku", ["cursor/composer"]]);
		// No advisor: the slow role, then the built-in defaults.
		expect(advisor({ slow: "anthropic/opus:max" })).toEqual(["anthropic/opus:max", ["openai-codex/astra"]]);
		expect(advisor({})).toEqual(["openai-codex/astra", ["anthropic/opus"]]);
	});

	test("with no pattern defined, the plan calls no method of the resolver", () => {
		const reg = areasFileFrom({ ...REG, restricted: {}, deny: { student: { disabledProviders: ["openai-codex"] } } }, HOME);
		const s = settings(OWNER);
		const read = (id: string): SettingView | undefined => s[id];
		const roles = fakeRoles(read, POOL);
		const p = planPolicy({ areasFile: reg, allow: [], deny: ["student"], read, roles });
		expect(roles.calls).toEqual({});
		expect(p.writes.map(w => w.id)).toEqual(["disabledProviders"]);
	});

	test("when the allows in force hold every restricting pattern and no deny names a model, no role is resolved", () => {
		const s = settings(OWNER);
		const read = (id: string): SettingView | undefined => s[id];
		const roles = fakeRoles(read, POOL);
		const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow: ["training", "mistral-roles", "other-roles"], deny: [], read, roles });
		expect(roles.calls).toEqual({});
		expect(p.writes).toEqual([]);
	});

	test("when no model the resolver can return is blocked, only that set is read", () => {
		const s = settings(OWNER);
		const read = (id: string): SettingView | undefined => s[id];
		const roles = fakeRoles(read, ["anthropic/opus", "anthropic/haiku", "cursor/composer"]);
		const p = planPolicy({ areasFile: areasFileFrom(REG, HOME), allow: [], deny: [], read, roles });
		expect(roles.calls).toEqual({ universe: 1 });
		expect(p.writes).toEqual([]);
	});

	test("the fast plan equals the full plan", () => {
		const cases: [Record<string, unknown>, string[], string[]][] = [
			[OWNER, [], []],
			[OWNER, ["training"], []],
			[OWNER, ["training", "mistral-roles", "other-roles"], []],
			[OWNER, [], ["student"]],
			[{ ...OWNER, modelRoles: { ...OWNER.modelRoles, task: "commandcode/meta/muse-spark-1.3-contributor", advisor: "mistral/zai-glm-5-3, anthropic/haiku" } }, [], []],
			[{ modelRoles: { default: "anthropic/opus", smol: "muse-spark-1.3-contributor", plan: "*/meta/muse*" }, "retry.fallbackChains": { "chatgpt-web/*": ["mistral/zai-glm-5-3"], plan: ["cursor/composer"] } }, [], []],
		];
		for (const [config, allow, deny] of cases)
			for (const pool of [POOL, ["anthropic/opus", "cursor/composer"]]) {
				const s = settings(config);
				const read = (id: string): SettingView | undefined => s[id];
				const plan = (full: boolean) => planPolicy({ areasFile: areasFileFrom(REG, HOME), allow, deny, read, roles: fakeRoles(read, pool, { advisor: ["mistral/zai-glm-5-3", "anthropic/opus"] }), full });
				expect(plan(false)).toEqual(plan(true));
			}
	});

	test("a provider that disabledProviders denies needs no write; a rewrite never picks one", () => {
		const { roles } = policy({ modelRoles: { default: "cursor/composer" } }, [], ["student"]);
		expect(roles).toBeUndefined();
		const reg = areasFileFrom({ ...REG, deny: { "no-cursor": { disabledProviders: ["cursor"] } } }, HOME);
		const s = settings({ modelRoles: { default: "anthropic/opus", task: "mistral/zai-glm-5-3" }, "retry.fallbackChains": { task: ["cursor/composer", "anthropic/haiku"] } });
		const read = (id: string): SettingView | undefined => s[id];
		const p = planPolicy({ areasFile: reg, allow: [], deny: ["no-cursor"], read, roles: fakeRoles(read, POOL) });
		const w = Object.fromEntries(p.writes.map(x => [x.id, x.value])) as Record<string, Record<string, unknown>>;
		expect(w.modelRoles.task).toBe("anthropic/haiku");
		expect(w["retry.fallbackChains"].task).toEqual([]);
	});
});

describe("settings blocks", () => {
	const reg = {
		...REG,
		areas: [
			{ name: "inner", paths: ["/w/a/in"], settings: { "skills.manualSkills": ["probe"], "task.agentSoftRequestBudget": { explore: 1 }, "tui.maxFps": 60 } },
			{ name: "outer", paths: ["/w/a"], settings: { "skills.manualSkills": ["probe", "other"], "task.agentSoftRequestBudget": { explore: 2, plan: 3 }, "tui.maxFps": 10, modelRoles: { default: "x/y" }, "mnemopi.mode": "remote", "no.such": 1, "skills.ignoredSkills": "bad" } },
		],
	};

	test("arrays unite; for a record key and a scalar the deepest area wins; reserved, unknown, refused skip", () => {
		const p = plan("/w/a/in/x", { reg });
		const w = written(p);
		expect(w["skills.manualSkills"]).toEqual(["read", "probe", "other"]);
		expect(w["task.agentSoftRequestBudget"]).toEqual({ explore: 1, plan: 3 });
		expect(w["tui.maxFps"]).toBe(60);
		expect(w.modelRoles).toBeUndefined();
		expect(p.warnings.some(x => x.includes("settings.modelRoles is model policy"))).toBe(true);
		expect(w["mnemopi.mode"]).toBeUndefined();
		expect(p.warnings.some(x => x.includes("settings.mnemopi.mode is model policy"))).toBe(true);
		expect(p.warnings.some(x => x.includes("no setting no.such"))).toBe(true);
		expect(p.warnings.some(x => x.includes("settings.skills.ignoredSkills: not an array"))).toBe(true);
	});

	test("a settings block applies only in its area", () => {
		const ids = plan("/w/b", { reg }).writes.map(w => w.id);
		expect(ids).toEqual([]);
	});
});

test("reserved settings: model, provider, endpoint, credential and memory settings", () => {
	for (const id of ["modelRoles", "retry.fallbackChains", "disabledProviders", "enabledModels", "task.agentModelOverrides", "mnemopi.mode", "memory.backend", "hindsight.apiUrl", "auth.broker.url", "compaction.remoteEndpoint", "task.agentAccountPools", "task.agentPrewalk", "advisor.enabled", "sharpshooter.model", "dev.autoqaPush.token", "prewalk.into", "prewalk.enabled", "task.prewalk", "live.voice", "speech.voice", "collab.autoStart", "share.store", "telemetry.otlpExportEnabled", "exa.enabled", "title.generator", "compaction.remoteStreamingV2Enabled"])
		expect(reservedSetting(id)).toBe(true);
	for (const id of ["skills.manualSkills", "task.agentSoftRequestBudget", "tui.maxFps", "extensions", "compaction.reserveTokens"]) expect(reservedSetting(id)).toBe(false);
});

describe("AGENT_AREAS", () => {
	test("tokens, left to right; the last token for a name counts; unknown names and tokens warn", () => {
		const o = parseEnvAreas("+research, -dev none +oss,+oss -nope ?x +", ["dev"], new Set(["dev", "oss", "research"]));
		expect([...o.member].filter(([, v]) => v).map(([k]) => k)).toEqual(["oss"]);
		expect(o.warnings.length).toBe(3);
	});

	test("+name attaches an area and its denies, never its allows", () => {
		const p = plan("/w/dev/x", { envAreas: "+clients,+oss" });
		expect(p.areas).toEqual(["dev", "oss", "clients"]);
		expect(p.allow).toEqual([]);
		expect(p.deny).toEqual(["student"]);
		expect(written(p).extensions).toEqual(["/w/dev/.agents", "/w/dev/pub/.agents", "/w/clients/.agents"]);
	});

	test("-name drops a bundle and the allows of a dropped deepest area; denies stay", () => {
		const p = plan("/w/dev/pub/r", { envAreas: "-oss" });
		expect(p.areas).toEqual(["research", "dev"]);
		expect(p.allow).toEqual([]);
		expect(written(p).extensions).toEqual(["/w/research/.agents", "/w/dev/.agents"]);
		const m = plan("/w/clients/m", { envAreas: "none" });
		expect(m.areas).toEqual([]);
		expect(written(m).disabledProviders).toEqual(["openai-codex"]);
		expect(written(m).extensions).toBeUndefined();
	});

	test("an equal-depth area still in the set keeps its allows", () => {
		const reg = { ...REG, areas: [...REG.areas, { name: "rs", paths: ["/w/dev/pub"], allow: ["mistral-roles"] }] };
		expect(plan("/w/dev/pub/x", { reg, envAreas: "-oss" }).allow).toEqual(["mistral-roles"]);
	});

	test("a repeated name counts once", () => {
		expect(plan("/w/dev/x", { envAreas: "+oss,+oss" }).areas).toEqual(["dev", "oss"]);
	});
});

describe("Overrides", () => {
	function fake(overrides: Record<string, unknown>, soft: string[] = []) {
		const calls: string[] = [];
		const layer = overrides;
		const handle = (id: string) => ({
			id,
			segments: id.split("."),
			override: (_s: unknown, v: unknown) => {
				calls.push(`override ${id} ${JSON.stringify(v)}`);
			},
			clearOverride: () => {
				calls.push(`clear ${id}`);
			},
			pinDefault: () => {
				calls.push(`pin ${id}`);
			},
		});
		const settings = {
			overlayLayers: () => ({ overrides: structuredClone(layer) }),
			hasRuntimeOverride: (h: { id: string }) => !soft.includes(h.id),
		};
		return { calls, settings, lookup: handle };
	}

	test("undo restores an earlier runtime value, clears when there was none, last first", () => {
		const f = fake({ modelRoles: { default: "cli/model" } });
		const o = new Overrides(f.settings, f.lookup, ["extensions", "modelRoles"]);
		o.write({ id: "extensions", value: ["/b"], before: [] });
		o.write({ id: "modelRoles", value: { default: "x" }, before: { default: "cli/model" } });
		o.undo();
		expect(f.calls).toEqual([
			'override extensions ["/b"]',
			'override modelRoles {"default":"x"}',
			'override modelRoles {"default":"cli/model"}',
			"clear extensions",
		]);
	});

	test("undo puts back a soft-pinned protocol default as a pin", () => {
		const f = fake({ task: { disabledAgents: [] } }, ["task.disabledAgents"]);
		const o = new Overrides(f.settings, f.lookup, ["task.disabledAgents"]);
		o.write({ id: "task.disabledAgents", value: ["x"], before: [] });
		o.undo();
		expect(f.calls).toEqual(['override task.disabledAgents ["x"]', "clear task.disabledAgents", "pin task.disabledAgents"]);
	});

	test("undo touches only what was written", () => {
		const f = fake({});
		const o = new Overrides(f.settings, f.lookup, ["extensions", "disabledProviders"]);
		o.write({ id: "extensions", value: ["/b"], before: [] });
		o.undo();
		expect(f.calls).toEqual(['override extensions ["/b"]', "clear extensions"]);
	});
});

describe("bundle modules", () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ad-bundle-"));
	const put = (rel: string, text = "export default () => {};\n") => {
		fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
		fs.writeFileSync(path.join(dir, rel), text);
	};

	test("direct files and child indexes; skills/ and other folders hold none", () => {
		put("b1/zeta.ts");
		put("b1/alpha.js");
		put("b1/notes.md");
		put("b1/tool/index.ts");
		put("b1/skills/s/SKILL.md", "x");
		expect(bundleModules(path.join(dir, "b1")).map(f => path.relative(dir, f))).toEqual(["b1/alpha.js", "b1/tool/index.ts", "b1/zeta.ts"]);
		expect(moduleName(path.join(dir, "b1/tool/index.ts"))).toBe("tool");
		expect(moduleName(path.join(dir, "b1/zeta.ts"))).toBe("zeta");
	});

	test("an index wins over the scan; a manifest wins over both", () => {
		put("b2/index.ts");
		put("b2/other.ts");
		expect(bundleModules(path.join(dir, "b2")).map(f => path.basename(f))).toEqual(["index.ts"]);
		put("b2/package.json", JSON.stringify({ omp: { extensions: ["./other.ts"] } }));
		expect(bundleModules(path.join(dir, "b2")).map(f => path.basename(f))).toEqual(["other.ts"]);
	});
});
