import { afterAll, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import {
	canonicalSpheresFile, classify, type ModelName, Overrides, type PatternSource, type Plan, planPolicy, planStartup, policyOverrides, spheresFileFrom,
	type ModelRule, ruleOf, type SettingHandle, type SettingKind, startState, tooLarge, transition, type TreeState, type WhyInput, whyReport, whyText,
} from "../src/index.ts";
import { fakeRoles, name } from "./roles.ts";

// The kept facts (dev/spheres/design-history.md "See the policy (brief 4A)" §2) and the report built from them (§3). Each session is
// made as the extension makes it: planStartup, the attach writes, the policy replacement through Overrides,
// and a touch through classify, transition and a second replacement.

const tmp = fs.realpathSync(fs.mkdtempSync("/tmp/ad-why-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));
const H = `${tmp}/home`;
for (const d of ["work/proj", "work/.agents/skills", "secret", "lim/in", "extra", "private", "both"]) fs.mkdirSync(`${H}/${d}`, { recursive: true });
for (const f of ["secret/s.txt", "lim/l.txt", "lim/in/i.txt", "private/p.txt", "both/b.txt"]) fs.writeFileSync(`${H}/${f}`, "");

const POOL = ["openai/luna", "openrouter/openai/luna", "openrouter/~openai/luna-latest", "anthropic/haiku", "openai/astra", "mistral/small", "xai/grok"];
const CONFIG: Record<string, unknown> = {
	extensions: [],
	disabledExtensions: ["skill:old"],
	"skills.ignoredSkills": [],
	"task.disabledAgents": [],
	"skills.customDirectories": [],
	"skills.manualSkills": ["read"],
	disabledProviders: [],
	modelRoles: { default: "openai/luna", smol: "anthropic/haiku" },
	"retry.fallbackChains": { default: ["anthropic/haiku"], task: ["openai/luna", "anthropic/haiku"] },
};
const KIND: Record<string, SettingKind> = { modelRoles: "record", "retry.fallbackChains": "record" };

const REG = {
	version: 2,
	owner: "tools",
	spheres: [
		{ name: "work", projects_folder: `${H}/work`, allow: ["luna"], deny: ["work-remove"], settings: { "skills.manualSkills": ["work-skill"] } },
		{ name: "secret", projects_folder: `${H}/secret` },
		{ name: "lim", projects_folder: `${H}/lim`, deny: ["no-astra"] },
		{ name: "limin", projects_folder: `${H}/lim/in`, allow: ["luna"] },
		{ name: "both", projects_folder: `${H}/both`, deny: ["no-astra", "no-xai"] },
		{ name: "extra", projects_folder: null, auto_adds: [{ kind: "folder", value: `${H}/extra` }],  deny: ["no-xai"] },
	],
	lists: { luna: { restricted: true, items: ["model:*/luna"] }, wide: { restricted: true, items: ["model:*/luna", "model:mistral/*"] }, "no-astra": { items: ["model:openai/astra"] }, "no-xai": { items: ["provider:xai"] }, "work-remove": { items: ["skill:foo", "skill:x-*", "agent:bar", "mcp:zot"] } },
	
};

/** omp's settings, reduced: the config and a runtime-override layer, as test/touch.test.ts. */
function omp() {
	const layer = new Map<string, unknown>();
	const get = (id: string) => structuredClone(layer.has(id) ? layer.get(id) : CONFIG[id]);
	const lookup = (id: string): SettingHandle | undefined =>
		id in CONFIG ? { id, segments: [id], override: (_s, v) => void layer.set(id, structuredClone(v)), clearOverride: () => void layer.delete(id), pinDefault: () => {} } : undefined;
	const settings = { overlayLayers: () => ({ overrides: Object.fromEntries(layer) }), hasRuntimeOverride: () => true };
	const read = (id: string) => (id in CONFIG ? { kind: KIND[id] ?? ("array" as const), value: get(id), keep: [] } : undefined);
	return { get, lookup, settings, read };
}

interface Session {
	start: string;
	plan: Plan;
	attach: Overrides;
	policy: Overrides;
	state: TreeState;
	rule: ModelRule;
	sources: PatternSource[];
	o: ReturnType<typeof omp>;
	spheresFile: ReturnType<typeof canonicalSpheresFile>;
	touch(path: string, at: number): void;
}

/** A session as the extension starts it: plan, attach writes, the policy replacement with the role writes. */
function session(start: string, opts: { reg?: unknown; envSpheres?: string } = {}): Session {
	const o = omp();
	const spheresFile = canonicalSpheresFile(spheresFileFrom(opts.reg ?? REG, H));
	const plan = planStartup({ spheresFile, anchors: [start], home: H, envSpheres: opts.envSpheres, read: o.read, refuse: () => null, isDir: p => fs.existsSync(p), pathKey: p => p });
	const attach = new Overrides(o.settings, o.lookup, plan.writes.map(w => w.id));
	for (const w of plan.writes) attach.write(w);
	const policy = policyOverrides(o.settings, o.lookup);
	const replace = (allow: readonly string[], deny: readonly string[]) => policy.replace(() => planPolicy({ spheresFile, allow, deny, read: o.read, roles: fakeRoles(o.read, POOL) }));
	const first = replace(plan.allow, plan.deny);
	const s: Session = {
		start, plan, attach, policy, o, spheresFile,
		state: startState(plan.allow, plan.deny),
		rule: ruleOf(first),
		sources: first.sources,
		touch(path, at) {
			const classes = classify([{ path, tree: false, field: "read.path" }], { spheresFile, home: H, bundles: plan.bundles, taskCopies: null });
			const { state } = transition(s.state, classes, at);
			if (state === s.state) return;
			const p = replace(state.allow, state.deny);
			s.state = state;
			s.rule = ruleOf(p);
			s.sources = p.sources;
		},
	};
	return s;
}

function input(s: Session, o: { model?: string; children?: { id: string; selector: string; model: string | null }[]; models?: boolean; pool?: ModelName[]; modelPolicy?: boolean; listLoading?: boolean } = {}): WhyInput {
	return {
		status: "applied",
		policyState: s.plan.policyState,
		start: s.start,
		home: H,
		plan: s.plan,
		attach: s.attach.current,
		tree: { state: s.state, rule: s.rule, sources: s.sources, broken: null, written: s.policy.current, modelPolicy: o.modelPolicy ?? true },
		model: o.model ? name(o.model) : null,
		children: (o.children ?? []).map(c => ({ ...c, model: c.model ? name(c.model) : null })),
		pool: o.pool ?? POOL.map(name),
		listLoading: o.listLoading ?? false,
		models: o.models ?? false,
	};
}

describe("kept facts", () => {
	test("a startup plan keeps the sphere of each bundle, remove entry and settings entry, the deny spheres, and the value before each write", () => {
		const s = session(`${H}/work/proj`);
		expect(s.plan.sources.bundles).toEqual([{ path: `${H}/work/.agents`, sphere: "work" }]);
		expect(s.plan.sources.remove).toEqual([
			{ sphere: "work", list: "work-remove", id: "skill:foo", setting: "disabledExtensions", value: "skill:foo" },
			{ sphere: "work", list: "work-remove", id: "skill:x-*", setting: "skills.ignoredSkills", value: "x-*" },
			{ sphere: "work", list: "work-remove", id: "agent:bar", setting: "task.disabledAgents", value: "bar" },
			{ sphere: "work", list: "work-remove", id: "mcp:zot", setting: "disabledExtensions", value: "mcp:zot" },
		]);
		expect(s.plan.sources.settings).toEqual([{ sphere: "work", id: "skills.manualSkills", value: ["work-skill"] }]);
		expect(s.plan.envSpheres).toBeNull();
		const attach = Object.fromEntries(s.attach.current.map(w => [w.id, w]));
		expect(attach.disabledExtensions).toEqual({ id: "disabledExtensions", before: ["skill:old"], value: ["skill:old", "skill:foo", "mcp:zot"] });
		expect(attach.extensions.before).toEqual([]);
		// The allow allows the configured model: no policy write.
		expect(s.policy.current).toEqual([]);
		const lim = session(`${H}/both/b.txt`);
		expect(lim.plan.denySpheres).toEqual({ "no-astra": ["both"], "no-xai": ["both"] });
	});

	test("a pattern keeps every restricted list and every deny in force that holds it", () => {
		const s = session(`${H}/lim/l.txt`);
		expect(s.sources).toEqual([
			{ pattern: "*/luna", restricted: ["luna", "wide"], deny: [] },
			{ pattern: "mistral/*", restricted: ["wide"], deny: [] },
			{ pattern: "openai/astra", restricted: [], deny: ["no-astra"] },
		]);
	});

	test("a touch keeps its time and the spheres of each deny it adds; the value before stays the person's across replacements", () => {
		const s = session(`${H}/work/proj`);
		s.touch(`${H}/secret/s.txt`, 1_000);
		s.touch(`${H}/private/p.txt`, 2_000); // in no sphere: no touch
		s.touch(`${H}/both/b.txt`, 3_000);
		expect(s.state.touches.map(t => [t.path, t.at, t.dropped, t.added, t.denySpheres])).toEqual([
			[`${H}/secret/s.txt`, 1_000, ["luna"], [], {}],
			[`${H}/both/b.txt`, 3_000, [], ["no-astra", "no-xai"], { "no-astra": ["both"], "no-xai": ["both"] }],
		]);
		const w = Object.fromEntries(s.policy.current.map(x => [x.id, x]));
		expect(w.modelRoles.before).toEqual(CONFIG.modelRoles);
		expect((w.modelRoles.value as Record<string, unknown>).default).toBe("anthropic/haiku");
		expect(w.disabledProviders).toEqual({ id: "disabledProviders", before: [], value: ["xai"] });
		expect(w["retry.fallbackChains"].before).toEqual(CONFIG["retry.fallbackChains"]);
	});

	test("a replacement that writes a setting twice keeps the value before its first write", () => {
		const o = omp();
		const policy = policyOverrides(o.settings, o.lookup);
		const passes = [[{ id: "modelRoles", value: { default: "a" }, before: { default: "person" } }], [{ id: "modelRoles", value: { default: "b" }, before: { default: "a" } }], []];
		let n = 0;
		policy.replace(() => ({ writes: passes[n++] }));
		expect(policy.current).toEqual([{ id: "modelRoles", value: { default: "b" }, before: { default: "person" } }]);
		// A later replacement restores the baseline first: its own first write sets `before` again.
		const again = [[{ id: "modelRoles", value: { default: "c" }, before: { default: "person" } }], []];
		policy.replace(() => ({ writes: again.shift()! }));
		expect(policy.current).toEqual([{ id: "modelRoles", value: { default: "c" }, before: { default: "person" } }]);
	});

	test("SIMUL_SPHERES: the change, and the spheres of the denies it adds", () => {
		const s = session(`${H}/work/proj`, { envSpheres: "+extra -work +nope" });
		expect(s.plan.envSpheres).toEqual({ text: "+extra -work +nope", start: ["work"], added: ["extra"], dropped: ["work"], warnings: ['SIMUL_SPHERES: no sphere "nope" in the spheres file; skipped'] });
		expect(s.plan.denySpheres).toEqual({ "work-remove": ["work"], "no-xai": ["extra"] });
		expect(session(`${H}/work/proj`, { envSpheres: "  " }).plan.envSpheres).toBeNull();
	});
});

describe("the report", () => {
	test("a start with an allow, before and after a touch", () => {
		const s = session(`${H}/work/proj`);
		const before = whyReport(input(s, { model: "openai/luna" }));
		expect(before.start).toEqual({ folder: `${H}/work/proj`, spheres: ["work"], envSpheres: null });
		expect(before.attach?.bundles).toEqual([{ path: `${H}/work/.agents`, sphere: "work" }]);
		const p0 = before.policy as Extract<typeof before.policy, { modelPolicy: true }>;
		expect(p0.allow).toEqual({ start: ["luna"], now: ["luna"] });
		expect(p0.restricted.map(x => [x.pattern, x.lists, x.allowedHere, x.models.count, x.models.allowed])).toEqual([["*/luna", ["luna", "wide"], true, 2, 2], ["mistral/*", ["wide"], false, 1, 0]]);
		expect(p0.touches).toEqual([]);
		expect(p0.writes).toEqual([]);
		expect(before.session.model).toEqual({ name: "openai/luna", allowed: true });

		s.touch(`${H}/secret/s.txt`, Date.UTC(2026, 10, 13, 9, 30, 5));
		const after = whyReport(input(s, { model: "openai/luna" }));
		const p1 = after.policy as typeof p0;
		expect(p1.allow).toEqual({ start: ["luna"], now: [] });
		expect([p1.restricted[0].allowedHere, p1.restricted[0].models.allowed]).toEqual([false, 0]);
		expect(p1.touches).toEqual([{ at: "2026-11-13T09:30:05.000Z", path: `${H}/secret/s.txt`, via: null, spheres: ["secret"], dropped: ["luna"], added: [] }]);
		expect(p1.writes).toContainEqual({ setting: "modelRoles", key: "default", before: "openai/luna", now: "anthropic/haiku" });
		// A role that reached the blocked model gets its first allowed candidate, and its chain the rest (none here).
		expect(p1.writes).toContainEqual({ setting: "modelRoles", key: "task", before: undefined, now: "anthropic/haiku" });
		expect(p1.writes).toContainEqual({ setting: "retry.fallbackChains", key: "task", before: ["openai/luna", "anthropic/haiku"], now: [] });
		// A role the touch did not change is not listed.
		expect(p1.writes.some(w => w.key === "smol")).toBe(false);
		expect(after.session.model).toEqual({ name: "openai/luna", allowed: false });
	});

	test("a start in no sphere with role writes", () => {
		const s = session(`${H}/private`);
		const r = whyReport(input(s, { model: "anthropic/haiku" }));
		const p = r.policy as Extract<typeof r.policy, { modelPolicy: true }>;
		expect(r.start.spheres).toEqual([]);
		expect(p.allow).toEqual({ start: [], now: [] });
		expect(p.writes).toContainEqual({ setting: "modelRoles", key: "default", before: "openai/luna", now: "anthropic/haiku" });
		expect(r.session.model).toEqual({ name: "anthropic/haiku", allowed: true });
		expect(whyText(r, H)).toContain('modelRoles.default: "openai/luna" → "anthropic/haiku"');
		expect(whyText(r, H)).toContain('retry.fallbackChains.task: removed "openai/luna"');
	});

	test("a start with a deny: its spheres, its pattern and its providers", () => {
		const s = session(`${H}/both/b.txt`);
		const r = whyReport(input(s, { model: "openai/astra" }));
		const p = r.policy as Extract<typeof r.policy, { modelPolicy: true }>;
		expect(p.denyInForce).toEqual([
			{ name: "no-astra", spheres: ["both"], patterns: [{ pattern: "openai/astra", models: { count: 1, byProvider: { openai: 1 }, allowed: 0 } }] },
			{ name: "no-xai", spheres: ["both"], patterns: [] },
		]);
		expect(p.writes).toContainEqual({ setting: "disabledProviders", key: null, before: [], now: ["xai"] });
		expect(r.session.model).toEqual({ name: "openai/astra", allowed: false });
	});

	test("a deny added by a touch names the sphere of the path that gives it, not every sphere of the path", () => {
		const s = session(`${H}/work/proj`);
		s.touch(`${H}/lim/in/i.txt`, 5);
		expect(s.state.touches.map(t => [t.spheres, t.denySpheres])).toEqual([[["limin", "lim"], { "no-astra": ["lim"] }]]);
		const r = whyReport(input(s));
		expect((r.policy as Extract<typeof r.policy, { modelPolicy: true }>).denyInForce.map(l => [l.name, l.spheres])).toEqual([["work-remove", ["work"]], ["no-astra", ["lim"]]]);
	});

	test("no model policy: one line", () => {
		const reg = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: `${H}/work`, allow: ["g"] }], lists: { g: { restricted: true, items: [] } } };
		const r = whyReport(input(session(`${H}/work/proj`, { reg }), { modelPolicy: false }));
		expect(r.policy).toEqual({ modelPolicy: false });
		expect(whyText(r, H).split("\n").filter(l => l.startsWith("model policy"))).toEqual(["model policy: none (no restricted list names a model, no sphere names a deny); the extension acted at startup only"]);
	});

	test("no spheres file: one line", () => {
		const r = whyReport({ status: "no spheres file", policyState: { state: "not_configured" }, start: `${H}/work/proj`, home: H, plan: null, attach: [], tree: null, model: name("openai/luna"), children: [], pool: [], listLoading: false, models: false });
		expect(r).toMatchObject({ version: 2, status: "no spheres file", state: "not_configured", attach: null, policy: null });
		expect(whyText(r, H)).toBe("simul-spheres /why: no spheres file: no sphere setting and no model policy was applied");
	});

	test("SIMUL_SPHERES in the report and in the text", () => {
		const r = whyReport(input(session(`${H}/work/proj`, { envSpheres: "+extra -work" })));
		expect(r.start).toEqual({ folder: `${H}/work/proj`, spheres: ["extra"], envSpheres: { text: "+extra -work", start: ["work"], added: ["extra"], dropped: ["work"], warnings: [] } });
		expect(whyText(r, H)).toContain('SIMUL_SPHERES "+extra -work": added extra; dropped work');
	});

	test("a tree with a live child: its selector, its model and the rule's verdict", () => {
		const s = session(`${H}/private`);
		const r = whyReport(input(s, { model: "anthropic/haiku", children: [{ id: "Task-1", selector: "@task", model: "openai/luna" }, { id: "Task-2", selector: "@default", model: null }] }));
		expect(r.session.children).toEqual([
			{ id: "Task-1", selector: "@task", model: "openai/luna", allowed: false },
			{ id: "Task-2", selector: "@default", model: null, allowed: null },
		]);
		expect(whyText(r, H)).toContain("child Task-1 (@task): openai/luna (NOT allowed)");
	});

	test("counts by provider; a pattern on a model id does not match an alias id; --models lists them", () => {
		const s = session(`${H}/work/proj`);
		const r = whyReport(input(s, { models: true }));
		const p = r.policy as Extract<typeof r.policy, { modelPolicy: true }>;
		expect(p.restricted[0].models).toEqual({ count: 2, byProvider: { openai: 1, openrouter: 1 }, allowed: 2, models: ["openai/luna", "openrouter/openai/luna"] });
		expect(whyText(r, H)).toContain("restricted */luna (luna, wide): allowed here; matches 2 models of this session (openai 1, openrouter 1), 2 allowed here:\n    openai/luna\n    openrouter/openai/luna");
		// The match is the rule's: a pinned model matches by its routed form too.
		const pinned = whyReport(input(s, { pool: [name("openrouter/x/luna-pro@openai")] }));
		expect((pinned.policy as typeof p).restricted[0].models.count).toBe(0);
	});

	test("a report counted while omp's model refresh runs says so, in the JSON and in the text (brief 4C1)", () => {
		const s = session(`${H}/work/proj`);
		const loading = whyReport(input(s, { listLoading: true }));
		const done = whyReport(input(s));
		const LINE = "model list: omp's background refresh is still running; the counts below can change";
		expect([(loading.policy as Extract<typeof loading.policy, { modelPolicy: true }>).listLoading, (done.policy as Extract<typeof done.policy, { modelPolicy: true }>).listLoading]).toEqual([true, false]);
		// One line, before the counts it qualifies; none when the reading is false.
		const lines = whyText(loading, H).split("\n");
		expect(lines.filter(l => l === LINE)).toHaveLength(1);
		expect(lines.indexOf(LINE)).toBeLessThan(lines.findIndex(l => l.startsWith("restricted ")));
		expect(whyText(done, H)).not.toContain("model list:");
	});

	test("whether a model is allowed is the rule's, per model: a pattern no allow in force holds can still match allowed models", () => {
		// The allow in force (wide) allows mistral/* and */luna; luna's own pattern */luna is held by wide too.
		const reg = { ...REG, spheres: [{ name: "work", projects_folder: `${H}/work`, allow: ["wide"] }], lists: { ...REG.lists, luna: { restricted: true, items: ["model:openai/luna"] }, wide: { restricted: true, items: ["model:openai/*"] } } };
		const r = whyReport(input(session(`${H}/work/proj`, { reg })));
		const p = r.policy as Extract<typeof r.policy, { modelPolicy: true }>;
		expect(p.restricted.map(x => [x.pattern, x.allowedHere, x.models.count, x.models.allowed])).toEqual([["openai/luna", false, 1, 1], ["openai/*", true, 2, 2]]);
		expect(whyText(r, H)).toContain("restricted openai/luna (luna): not allowed here; matches 1 model of this session (openai 1), 1 allowed here");
	});

	test("a deny or a role named like an Object member is a name like any other", () => {
		const reg = { ...REG, spheres: [{ name: "c", projects_folder: `${H}/both`, deny: ["constructor", "toString"] }], lists: { ...REG.lists, constructor: { items: ["model:xai/*"] }, toString: { items: ["provider:mistral"] } } };
		const s = session(`${H}/both/b.txt`, { reg });
		expect(s.plan.denySpheres).toEqual({ constructor: ["c"], toString: ["c"] });
		const r = whyReport(input(s));
		const p = r.policy as Extract<typeof r.policy, { modelPolicy: true }>;
		expect(p.denyInForce.map(l => [l.name, l.spheres, l.patterns.map(x => x.models.count)])).toEqual([["constructor", ["c"], [1]], ["toString", ["c"], []]]);
		s.touch(`${H}/secret/s.txt`, 1);
		expect((whyReport(input(s)).policy as typeof p).denyInForce.map(l => l.spheres)).toEqual([["c"], ["c"]]);
	});

	test("the text and the JSON give the same facts", () => {
		const s = session(`${H}/work/proj`, { envSpheres: "+extra" });
		s.touch(`${H}/both/b.txt`, Date.now());
		const r = whyReport(input(s, { model: "openai/luna", children: [{ id: "Task-1", selector: "@task", model: "anthropic/haiku" }] }));
		const back = JSON.parse(JSON.stringify(r)) as typeof r;
		expect(back).toEqual(r);
		const text = whyText(back, H);
		const p = back.policy as Extract<typeof r.policy, { modelPolicy: true }>;
		const tilde = (x: string) => x.replace(H, "~");
		const facts = [
			tilde(back.start.folder), ...back.start.spheres,
			...back.attach!.bundles.flatMap(b => [tilde(b.path), b.sphere]), ...back.attach!.remove.map(x => x.id), ...back.attach!.settings.map(x => x.id),
			...p.allow.now, ...p.allow.start, ...p.deny.now,
			...p.restricted.flatMap(x => [x.pattern, `matches ${x.models.count} model`, `${x.models.allowed} allowed here`, x.allowedHere ? "allowed here" : "not allowed here"]),
			...back.attach!.writes.map(w => `${w.id}: `),
			...p.denyInForce.flatMap(l => [`deny ${l.name}`, ...l.spheres, ...l.patterns.map(x => x.pattern)]),
			...p.touches.flatMap(t => [tilde(t.path), ...t.added, new Date(t.at).toTimeString().slice(0, 8)]),
			...p.writes.map(w => (w.key === null ? w.setting : `${w.setting}.${w.key}`)),
			back.session.model!.name, ...back.session.children.flatMap(c => [c.id, c.selector, c.model!]),
		];
		expect(facts.filter(f => !text.includes(f))).toEqual([]);
		// Each part of the text comes from one part of the report: as many touch and write lines as the report holds.
		expect(text.split("\n").filter(l => l.startsWith("touch ")).length).toBe(p.touches.length);
		expect(text.split("\n").filter(l => /^(modelRoles|retry\.fallbackChains|disabledProviders)/.test(l)).length).toBe(p.writes.length);
	});

	test("the largest report fits one notify; a larger one gives one error line", () => {
		const s = session(`${H}/work/proj`);
		for (let i = 0; i < 40; i++) s.touch(i % 2 ? `${H}/lim/l.txt` : `${H}/secret/s.txt`, i);
		// A pool as large as the user's (about 2,500 models), every one matched, listed with --models.
		const pool = Array.from({ length: 3000 }, (_, i) => name(`openrouter/vendor-${i}/some-long-model-name-${i}/luna`));
		const r = whyReport(input(s, { pool, models: true, children: Array.from({ length: 20 }, (_, i) => ({ id: `Task-${i}`, selector: "@task", model: "anthropic/haiku" })) }));
		for (const m of [JSON.stringify(r), whyText(r, H)]) {
			expect(m.length).toBeGreaterThan(100_000);
			expect(tooLarge(m)).toBeNull();
		}
		// The frame counts, with its escapes: a JSON report is escaped once more inside the notify frame.
		const quoted = JSON.stringify({ path: '"\\'.repeat(200) });
		const frame = Buffer.byteLength(JSON.stringify({ type: "extension_ui_request", id: "0".repeat(32), method: "notify", message: quoted, notifyType: "warning" })) + 1;
		expect(quoted.length).toBeLessThan(1024);
		expect(frame).toBeGreaterThan(1024);
		expect(tooLarge(quoted, 1024)).toBe(`simul-spheres /why: the report has ${frame} bytes, more than the 1024 that one notify carries; nothing shown`);
		expect(tooLarge(quoted, frame)).toBeNull();
	});
});
