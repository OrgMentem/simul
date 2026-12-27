import { afterAll, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import { setImmediate as nextTurn } from "node:timers/promises";
import {
	canonicalSpheresFile, correct, type Entry, type ModelRef, type PolicyPlan, planPolicy, register, spheresFileFrom, ReplaceError, reset, modelAllowed,
	ruleOf, spawn, start, startState, touch, type Tree, type TraceEvent, unregister,
} from "../src/index.ts";

// The run-time decisions of the touch rule (dev/spheres/design-history.md "The touch rule at run time"), against a fake omp:
// sessions whose models, resolvers and setModel the test controls. Each guard has its own test
// (scripts/mutate.ts).

const tmp = fs.realpathSync(fs.mkdtempSync("/tmp/ad-tree-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));
for (const d of ["work/proj", "priv", "locked", "red", "blue"]) fs.mkdirSync(`${tmp}/${d}`, { recursive: true });
// A touch changes a session only for a path that exists and is in an sphere (dev/spheres/design-history.md "The touch rule, amended").
for (const f of ["work/proj/a", "work/proj/a.ts", "priv/x", "locked/f", "red/x", "blue/x"]) fs.writeFileSync(`${tmp}/${f}`, "");
const spheresFile = canonicalSpheresFile(spheresFileFrom({
	version: 2,
	spheres: [
		{ name: "work", projects_folder: `${tmp}/work`, allow: ["g"] },
		{ name: "priv", projects_folder: `${tmp}/priv` },
		{ name: "locked", projects_folder: `${tmp}/locked`, deny: ["lim"] },
		{ name: "red", projects_folder: `${tmp}/red`, deny: ["no-red"] },
		{ name: "blue", projects_folder: `${tmp}/blue`, deny: ["no-blue"] },
	],
	// The config's default role names g/allowed; the allow g allows it, and only while it is in force.
	lists: { g: { restricted: true, items: ["model:g/*"] }, lim: { items: ["provider:s", "provider:g"] }, "no-red": { items: ["provider:r"] }, "no-blue": { items: ["provider:b"] } },
	
}, "/h"));
const ALLOWED = { provider: "g", id: "allowed" };
const STRICT = { provider: "s", id: "strict" };
const modelString = (m: ModelRef | undefined) => (m ? `${m.provider}/${m.id}` : null);

interface Lab {
	tree: Tree;
	/** The policy in force: what the last replace wrote. */
	last: PolicyPlan;
	replaces: { allow: readonly string[]; deny: readonly string[] }[];
	traces: { event: TraceEvent; record: Record<string, unknown> }[];
	/** Make the next replaces throw a ReplaceError: true restored, false not. */
	failReplace: boolean[];
	session(id: string, model: ModelRef | undefined, o?: { main?: boolean; selector?: string; setModel?: (m: ModelRef) => Promise<boolean>; notify?: () => void }): Entry & { lines: string[]; kinds: string[]; current: ModelRef | undefined };
}

/** `reg`: the spheres file; `disabledProviders`: the person's own disabledProviders; `deny`: the start denies. */
function lab(allow = ["g"], o: { reg?: typeof spheresFile; disabledProviders?: string[]; deny?: string[] } = {}): Lab {
	const L = { replaces: [], traces: [], failReplace: [] } as unknown as Lab;
	const reg = o.reg ?? spheresFile;
	const plan = (allow: readonly string[], deny: readonly string[]) =>
		planPolicy({ spheresFile: reg, allow, deny, read: id => (id === "disabledProviders" ? { kind: "array", value: o.disabledProviders ?? [], keep: [] } : { kind: "record", value: {}, keep: [] }) });
	L.last = plan(allow, o.deny ?? []);
	L.tree = {
		state: startState(allow, o.deny ?? []),
		rule: ruleOf(L.last),
		sources: L.last.sources,
		written: () => L.last.writes,
		modelPolicy: true,
		broken: null,
		replace: (allow, deny) => {
			L.replaces.push({ allow: [...allow], deny: [...deny] });
			const fail = L.failReplace.shift();
			if (fail !== undefined) throw new ReplaceError(new Error("settings call failed"), fail);
			L.last = plan(allow, deny);
			return L.last;
		},
		check: (allow, deny) => plan(allow, deny),
		roles: null,
		listSize: null,
		checkedSize: null,
		name: m => ({ plain: `${m.provider}/${m.id}`, routed: `${m.provider}/${m.id}` }),
		classContext: { spheresFile: reg, home: "/h", bundles: [], taskCopies: null },
		home: "/h",
		sessions: new Map(),
		queue: Promise.resolve(),
		queueMs: 20000,
		pending: new Set(),
		setModelMs: 20,
		spawnMs: 20,
		trace: (event, record) => L.traces.push({ event, record }),
	};
	L.session = (id, model, o = {}) => {
		const e = {
			id, main: o.main ?? id === "Main", selector: o.selector ?? "@default", lines: [] as string[], kinds: [] as string[], current: model,
			model: () => e.current,
			// As omp after the role writes: a denied provider resolves to nothing; @default is the config's
			// g/allowed while the policy in force allows it, else its chain's s/strict.
			resolve: (spec: string) => {
				const m = spec === "@default" ? (modelAllowed(L.tree.name(ALLOWED), L.last) ? ALLOWED : STRICT) : spec === "g/allowed" ? ALLOWED : spec === "s/strict" ? STRICT : undefined;
				return m && !L.last.disabledProviders.includes(m.provider) ? m : undefined;
			},
			setModel: o.setModel ?? (async (m: ModelRef) => ((e.current = m), true)),
			// The kind of each line too: an info notice is replaced by the next status (dev/spheres/design-history.md "The lines that stay").
			notify: o.notify ?? ((line: string, kind: string) => void (e.lines.push(line), e.kinds.push(kind))),
		};
		L.tree.sessions.set(id, e);
		return e;
	};
	return L;
}

describe("tool_call", () => {
	test("a read in the start sphere changes nothing and shows no line", async () => {
		const L = lab();
		const main = L.session("Main", ALLOWED);
		expect(await touch(L.tree, "read", { path: `${tmp}/work/proj/a.ts` }, `${tmp}/work/proj`)).toBeUndefined();
		expect(L.replaces).toEqual([]);
		expect([main.lines, main.kinds]).toEqual([[], []]);
		expect(L.tree.state.touches).toEqual([]);
	});

	test("a commit keeps the time of the touch and the pattern sources of its plan with the rule (records for /why)", async () => {
		const L = lab();
		L.session("Main", STRICT);
		L.tree.sources = [];
		const t0 = Date.now();
		await touch(L.tree, "read", { path: `${tmp}/red/x` }, `${tmp}/work/proj`);
		expect(L.tree.state.touches).toHaveLength(1);
		expect(L.tree.state.touches[0].at).toBeGreaterThanOrEqual(t0);
		expect(L.tree.state.touches[0].at).toBeLessThanOrEqual(Date.now());
		expect(L.tree.state.touches[0].denySpheres).toEqual({ "no-red": ["red"] });
		expect(L.tree.sources).toEqual([{ pattern: "g/*", restricted: ["g"], deny: [] }]);
		expect(L.tree.sources).toBe(L.last.sources);
	});

	test("a touch narrows the policy, switches every blocked session and reports the change", async () => {
		const L = lab();
		const main = L.session("Main", ALLOWED);
		const child = L.session("Kid", ALLOWED, { selector: "@task" });
		child.resolve = spec => (spec === "@task" ? STRICT : undefined);
		const order: string[] = [];
		const slow = main.setModel;
		main.setModel = async m => {
			order.push(`switch ${L.tree.state.allow.length ? "before" : "after"} commit`);
			return slow(m);
		};
		expect(await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`)).toBeUndefined();
		expect(order).toEqual(["switch after commit"]);
		expect(modelString(main.current)).toBe("s/strict");
		expect(modelString(child.current)).toBe("s/strict");
		expect(L.tree.state.allow).toEqual([]);
		expect(L.tree.rule.allowed).toEqual([]);
		expect(L.tree.rule.restricted).toEqual(["g/*"]);
		expect(main.lines).toHaveLength(1);
		expect(main.kinds).toEqual(["warning"]);
		expect(main.lines[0]).toContain(`read ${tmp}/priv/x (in priv): dropped allow g; Main g/allowed → s/strict, Kid g/allowed → s/strict`);
		expect(child.lines).toEqual([]);
	});

	test("a class that cannot be found blocks and commits nothing", async () => {
		const L = lab();
		L.session("Main", ALLOWED);
		L.tree.classContext = { ...L.tree.classContext, bundles: null } as unknown as Tree["classContext"];
		const d = await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`);
		expect(d?.block).toBe(true);
		expect(L.replaces).toEqual([]);
		expect(L.tree.state.allow).toEqual(["g"]);
	});

	test("no allowed model: the narrower policy remains in force and the call stops", async () => {
		const L = lab();
		const main = L.session("Main", ALLOWED);
		const d = await touch(L.tree, "read", { path: `${tmp}/locked/f` }, `${tmp}/work/proj`);
		expect(d?.block).toBe(true);
		expect(L.replaces).toEqual([{ allow: [], deny: ["lim"] }]);
		expect(modelAllowed(L.tree.name(ALLOWED), L.tree.rule)).toBe(false);
		expect(modelString(main.current)).toBe("g/allowed");
		expect(main.lines[0]).toContain("added deny lim");
	});

	test("a failed model switch blocks the call without restoring an allowance", async () => {
		const L = lab();
		L.session("Main", ALLOWED, { setModel: async () => false });
		expect((await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`))?.block).toBe(true);
		expect(L.replaces).toEqual([{ allow: [], deny: [] }]);
		expect(L.tree.state.allow).toEqual([]);
	});

	test("a replace that cannot restore breaks the tree until /new", async () => {
		const L = lab();
		L.session("Main", ALLOWED);
		L.failReplace.push(false);
		expect((await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`))?.block).toBe(true);
		expect(L.tree.broken).not.toBeNull();
		const d = await touch(L.tree, "read", { path: `${tmp}/work/proj/a` }, `${tmp}/work/proj`);
		expect(d?.reason).toContain("broken");
		await reset(L.tree);
		expect(L.tree.broken).toBeNull();
	});

	test("two touches at once: the second starts from the first one's commit, so denies add up and no allow comes back", async () => {
		const L = lab();
		const gate = Promise.withResolvers<void>();
		const main = L.session("Main", STRICT);
		main.setModel = async m => {
			await gate.promise;
			main.current = m;
			return true;
		};
		const a = touch(L.tree, "read", { path: `${tmp}/red/x` }, `${tmp}/work/proj`);
		const b = touch(L.tree, "read", { path: `${tmp}/blue/x` }, `${tmp}/work/proj`);
		gate.resolve();
		expect(await a).toBeUndefined();
		expect(await b).toBeUndefined();
		expect(L.tree.state.allow).toEqual([]);
		expect(L.tree.state.deny).toEqual(["no-blue", "no-red"]);
		expect(L.replaces.at(-1)).toEqual({ allow: [], deny: ["no-blue", "no-red"] });
	});

	test("a touch that waited past its limit in the queue changes nothing", async () => {
		const L = lab();
		L.session("Main", ALLOWED);
		const real = Date.now;
		let calls = 0;
		Date.now = () => real() + (calls++ ? 20001 : 0);
		try {
			expect((await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`))?.block).toBe(true);
		} finally {
			Date.now = real;
		}
		expect(L.replaces).toEqual([]);
	});

	test("a switch that passes its limit breaks the tree, and /new waits until it settles", async () => {
		const L = lab();
		const hang = Promise.withResolvers<boolean>();
		L.session("Main", ALLOWED, { setModel: () => hang.promise });
		expect((await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`))?.block).toBe(true);
		expect(L.tree.broken).toContain("did not finish");
		await reset(L.tree);
		expect(L.tree.broken).not.toBeNull();
		hang.resolve(true);
		await hang.promise;
		await Promise.resolve();
		await reset(L.tree);
		expect(L.tree.broken).toBeNull();
	});

	test("a line that throws does not block a committed touch", async () => {
		const L = lab();
		L.session("Main", ALLOWED, {
			notify: () => {
				throw new Error("no ui");
			},
		});
		expect(await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`)).toBeUndefined();
		expect(L.tree.state.allow).toEqual([]);
	});

	test("a session that registers while a touch runs waits for it, and is checked by the next", async () => {
		const L = lab();
		const gate = Promise.withResolvers<void>();
		const main = L.session("Main", ALLOWED);
		main.setModel = async m => {
			await gate.promise;
			main.current = m;
			return true;
		};
		const t = touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`);
		const kid = { ...L.session("Kid", ALLOWED), id: "Kid2" };
		L.tree.sessions.delete("Kid");
		const reg = register(L.tree, kid);
		for (let i = 0; i < 10; i++) await Promise.resolve();
		expect(L.tree.sessions.has("Kid2")).toBe(false);
		gate.resolve();
		await t;
		await reg;
		expect(L.tree.sessions.has("Kid2")).toBe(true);
		await unregister(L.tree, "Kid2");
		expect(L.tree.sessions.has("Kid2")).toBe(false);
	});
});

describe("subagents, a model picked by hand, /new", () => {
	async function narrowed(): Promise<Lab> {
		const L = lab();
		L.session("Main", ALLOWED);
		await touch(L.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`);
		return L;
	}
	const resolve = (spec: string) => (spec === "g/allowed" ? ALLOWED : spec === "s/strict" ? STRICT : spec === "@task" ? STRICT : undefined);

	test("a spawn keeps only its allowed patterns, in order; with none it gets its role's model", async () => {
		const L = await narrowed();
		// As omp: a thinking suffix resolves to the base model.
		const r = (spec: string) => (spec === "o/other" ? { provider: "o", id: "other" } : resolve(spec.replace(/:high$/, "")));
		expect(await spawn(L.tree, { patterns: ["nothing/here", "g/allowed", "s/strict:high"], modelRole: "task" }, r)).toEqual({ model: "s/strict:high" });
		// A later blocked candidate would be the child's own retry chain.
		expect(await spawn(L.tree, { patterns: ["s/strict", "g/allowed", "o/other"] }, r)).toEqual({ model: ["s/strict", "o/other"] });
		expect(await spawn(L.tree, { patterns: ["g/allowed"], modelRole: "task" }, r)).toEqual({ model: "s/strict" });
		expect(await spawn(L.tree, { patterns: ["s/strict", "nothing/here"] }, r)).toBeUndefined();
	});

	test("a spawn's replacement keeps the @upstream pin of the model that was checked", async () => {
		const L = await narrowed();
		L.tree.name = m => ({ plain: `${m.provider}/${m.id}`, routed: m.provider === "s" ? `${m.provider}/${m.id}@up` : `${m.provider}/${m.id}` });
		expect(await spawn(L.tree, { patterns: ["g/allowed"], modelRole: "task" }, resolve)).toEqual({ model: "s/strict@up" });
	});

	test("a spawn that waits past its limit in the queue is blocked", async () => {
		const L = await narrowed();
		const hang = Promise.withResolvers<void>();
		const held = L.tree.queue.then(() => hang.promise);
		L.tree.queue = held;
		expect((await spawn(L.tree, { patterns: ["s/strict"] }, resolve))?.block).toBe(true);
		hang.resolve();
	});

	test("a spawn with no allowed model is blocked", async () => {
		const L = await narrowed();
		expect((await spawn(L.tree, { patterns: ["g/allowed"], modelRole: "task" }, s => (s === "g/allowed" ? ALLOWED : undefined)))?.block).toBe(true);
	});

	test("a model picked by hand that the rule refuses is switched before the prompt, with one warning line", async () => {
		const L = await narrowed();
		const main = L.tree.sessions.get("Main") as Entry & { current: ModelRef; lines: string[]; kinds: string[] };
		main.current = ALLOWED;
		const before = main.lines.length;
		await correct(L.tree, main);
		expect(modelString(main.current)).toBe("s/strict");
		expect(main.lines.length - before).toBe(1);
		expect(main.lines.at(-1)).toBe("simul-spheres: g/allowed is not allowed in this session tree; switched Main to s/strict");
		expect(main.kinds.at(-1)).toBe("warning");
		await correct(L.tree, main);
		expect(main.lines.length - before).toBe(1);
	});

	test("a refused model that no allowed model can take over stays, with one warning line", async () => {
		const L = await narrowed();
		const main = L.tree.sessions.get("Main") as Entry & { current: ModelRef; lines: string[]; kinds: string[] };
		main.current = ALLOWED;
		main.resolve = () => undefined;
		const before = main.lines.length;
		await correct(L.tree, main);
		expect(modelString(main.current)).toBe("g/allowed");
		expect(main.lines.slice(before)).toEqual(["simul-spheres: g/allowed is not allowed in this session tree, and no allowed model can take over"]);
		expect(main.kinds.slice(before)).toEqual(["warning"]);
	});

	test("a corrected child's line goes to the child's entry and to the main session's entry", async () => {
		const L = await narrowed();
		const main = L.tree.sessions.get("Main") as Entry & { lines: string[]; kinds: string[] };
		const kid = L.session("Kid", ALLOWED, { selector: "@task" });
		kid.resolve = spec => (spec === "@task" ? STRICT : undefined);
		const before = main.lines.length;
		await correct(L.tree, kid);
		const line = "simul-spheres: g/allowed is not allowed in this session tree; switched Kid to s/strict";
		expect([kid.lines, kid.kinds]).toEqual([[line], ["warning"]]);
		expect([main.lines.slice(before), main.kinds.slice(before)]).toEqual([[line], ["warning"]]);
		// A tree with the child alone: its entry gets the line once.
		L.tree.sessions.delete("Main");
		kid.current = ALLOWED;
		await correct(L.tree, kid);
		expect(kid.lines).toEqual([line, line]);
	});

	test("/new puts back the start state and the start rule, unless a child is still live", async () => {
		const L = await narrowed();
		L.session("Kid", STRICT);
		await reset(L.tree);
		expect(L.tree.state.allow).toEqual([]);
		L.tree.sessions.delete("Kid");
		await reset(L.tree);
		expect(L.tree.state).toEqual(startState(["g"], []));
		expect(L.tree.rule.allowed).toEqual(["g/*"]);
		expect(L.replaces.at(-1)).toEqual({ allow: ["g"], deny: [] });
	});
});

test("/new keeps the denies of a tree that two main sessions share, until one is left", async () => {
	const L = lab([]);
	L.session("acp:1", STRICT, { main: true });
	L.session("acp:2", STRICT, { main: true });
	await touch(L.tree, "read", { path: `${tmp}/red/x` }, `${tmp}/work/proj`);
	await reset(L.tree);
	expect(L.tree.state.deny).toEqual(["no-red"]);
	expect(L.tree.rule).toEqual(ruleOf(L.last));
	expect(L.replaces).toEqual([{ allow: [], deny: ["no-red"] }]);
	await unregister(L.tree, "acp:2");
	await reset(L.tree);
	expect(L.tree.state).toEqual(startState([], []));
});

describe("the main session's start", () => {
	const roles = () => ({ roles: () => [], chain: () => [], reach: () => [], entry: () => [], advisor: () => ({ pick: undefined, configured: false, named: [] }), universe: () => [] });

	test("a start writes the policy without selecting a model; the pre-prompt check switches it", async () => {
		const L = lab([]);
		const main = L.session("Main", ALLOWED);
		L.tree.sessions.delete("Main");
		await start(L.tree, main, roles, () => 1);
		expect(L.tree.roles).toBe(roles);
		expect(L.replaces).toEqual([{ allow: [], deny: [] }]);
		expect(L.tree.sessions.get("Main")).toBe(main);
		expect(modelString(main.current)).toBe("g/allowed");
		expect(main.lines).toEqual([]);
		await correct(L.tree, main);
		expect(modelString(main.current)).toBe("s/strict");
		expect(main.lines).toHaveLength(1);
		expect(L.traces.map(t => t.event)).toEqual(["start", "correct"]);
	});

	test("a start with an allow keeps the model the config names", async () => {
		const L = lab();
		const main = L.session("Main", ALLOWED);
		await start(L.tree, main, roles, () => 1);
		expect(modelString(main.current)).toBe("g/allowed");
		expect(main.lines).toEqual([]);
	});

	test("a rewrite that restores its baseline degrades the policy but leaves model checks in force", async () => {
		const L = lab([]);
		const main = L.session("Main", ALLOWED);
		const reasons: unknown[] = [];
		L.tree.onPolicy = (_, reason) => { reasons.push(reason); };
		L.failReplace.push(true);
		await start(L.tree, main, roles, () => 1);
		expect(L.tree.broken).toBeNull();
		expect(reasons).toEqual(["rewrite_failed"]);
		await correct(L.tree, main);
		expect(modelString(main.current)).toBe("s/strict");
	});
});

describe("a tree with nothing to change (brief 3B2a follow-up)", () => {
	const late = <T>(p: Promise<T>) => Promise.race([p, nextTurn("waited in the queue" as const)]);
	const ALL = ["lim", "no-blue", "no-red"]; // every deny that an sphere of the spheres file names

	test("a tree that no touch can change: no path is extracted, nothing is classed, queued or blocked", async () => {
		const L = lab([], { deny: ALL });
		L.session("Main", { provider: "unrestricted", id: "open" });
		let homeReads = 0; // toolPaths is the only reader of tree.home
		Object.defineProperty(L.tree, "home", { get: () => (homeReads++, "/h") });
		L.tree.classContext = { ...L.tree.classContext, bundles: null } as unknown as Tree["classContext"]; // classify would give unknown
		L.tree.queue = new Promise(() => {}); // a queue that never settles
		expect(await late(touch(L.tree, "read", { path: `${tmp}/locked/f` }, `${tmp}/work/proj`))).toBeUndefined();
		expect([homeReads, L.replaces, L.traces]).toEqual([0, [], []]);
		// No allow, but a deny not yet in force: the touch is checked and adds it.
		const M = lab([], { deny: ["no-blue"] });
		M.session("Main", STRICT);
		expect(await touch(M.tree, "read", { path: `${tmp}/red/x` }, `${tmp}/work/proj`)).toBeUndefined();
		expect(M.tree.state.deny).toEqual(["no-blue", "no-red"]);
		// An allow in force, every deny in force: the touch is checked and drops the allow.
		const K = lab(["g"], { deny: ALL });
		expect(await touch(K.tree, "read", { path: `${tmp}/priv/x` }, `${tmp}/work/proj`)).toBeUndefined();
		expect(K.tree.state.allow).toEqual([]);
	});

	test("with no model policy the model checks do nothing, also for a model the person's own disabledProviders denies", async () => {
		const plain = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "work", projects_folder: `${tmp}/work` }, { name: "priv", projects_folder: `${tmp}/priv` }] }, "/h"));
		const L = lab([], { reg: plain, disabledProviders: ["g"] });
		const main = L.session("Main", ALLOWED);
		let resolves = 0;
		main.resolve = () => (resolves++, STRICT);
		L.tree.queue = new Promise(() => {});
		expect(await late(correct(L.tree, main))).toBeUndefined();
		expect(await late(spawn(L.tree, { patterns: ["g/allowed"], agent: "task" }, () => (resolves++, ALLOWED)))).toBeUndefined();
		expect([resolves, modelString(main.current), L.traces]).toEqual([0, "g/allowed", []]);
		// A deny and no pattern, or a pattern and no deny: the checks run.
		const withDeny = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "locked", projects_folder: `${tmp}/locked`, deny: ["lim"] }], lists: { lim: { items: ["provider:g"] } } }, "/h"));
		const M = lab([], { reg: withDeny, deny: ["lim"] });
		const m = M.session("Main", ALLOWED);
		await correct(M.tree, m);
		expect(modelString(m.current)).toBe("s/strict");
		const withPattern = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [{ name: "work", projects_folder: `${tmp}/work`, allow: ["g"] }], lists: { g: { restricted: true, items: ["model:g/*"] } } }, "/h"));
		const N = lab([], { reg: withPattern });
		const n = N.session("Main", ALLOWED);
		await correct(N.tree, n);
		expect(modelString(n.current)).toBe("s/strict");
		// A project entry's model deny is model policy too.
		const projectDeny = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [], projects: { [`${tmp}/locked`]: { deny: ["lim"] } }, lists: { lim: { items: ["provider:g"] } } }, "/h"));
		const P = lab([], { reg: projectDeny, deny: ["lim"] });
		const q = P.session("Main", ALLOWED);
		await correct(P.tree, q);
		expect(modelString(q.current)).toBe("s/strict");
	});

	test("a project deny not yet in force keeps the tree checking: a read into the project, or a search from above it, adds it", async () => {
		const reg = canonicalSpheresFile(spheresFileFrom({ version: 2, spheres: [], projects: { [`${tmp}/locked`]: { deny: ["lim"] } }, lists: { lim: { items: ["tool:grep"] } } }, "/h"));
		const read = lab([], { reg });
		read.session("Main", { provider: "unrestricted", id: "open" });
		await touch(read.tree, "read", { path: `${tmp}/locked` }, `${tmp}/work/proj`);
		expect(read.tree.state.deny).toEqual(["lim"]);
		const search = lab([], { reg });
		search.session("Main", { provider: "unrestricted", id: "open" });
		await touch(search.tree, "grep", { pattern: "x", path: tmp }, `${tmp}/work/proj`);
		expect(search.tree.state.deny).toEqual(["lim"]);
	});
});
