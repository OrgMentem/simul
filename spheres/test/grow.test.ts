import { describe, expect, test } from "bun:test";
import {
	adopt, type Entry, grown, planPolicy, policyOverrides, recount, spheresFileFrom, ReplaceError, run, type SettingHandle, type SettingKind, start, startState,
	type Tree, type TraceEvent, watchRefresh,
} from "../src/index.ts";
import { fakeRoles } from "./roles.ts";

// A model list that grows (dev/spheres/design-history.md "A model list that grows (brief 4C1)"): the plan of the tree runs again when omp's
// first background refresh has ended. Each tree is made as the extension makes it: the policy set (Overrides), planPolicy
// with a RoleResolver (the fake of test/roles.ts) over a pool that the test grows, and the main session's start.

const STRICT = "anthropic/haiku";
const GROWN = "mistral/zai-glm-latest";
const BUNDLED = "mistral/zai-glm-5-3"; // blocked, in the list from the start: the plan resolves the roles
const G1 = `${GROWN}, ${STRICT}`; // a comma list: STRICT until the list holds GROWN
const CONFIG: Record<string, unknown> = { disabledProviders: [], modelRoles: { default: STRICT, g1: G1 }, "retry.fallbackChains": { g1: [] } };
const KIND: Record<string, SettingKind> = { disabledProviders: "array", modelRoles: "record", "retry.fallbackChains": "record" };
const SPHERES_FILE = spheresFileFrom({ version: 2, spheres: [{ name: "open", projects_folder: "/h/open", allow: ["glm"] }], lists: { glm: { restricted: true, items: ["model:*zai-glm-*"] } } }, "/h");

/** One turn of the event loop: every microtask queued before it has run. */
function tick(): Promise<void> {
	const { promise, resolve } = Promise.withResolvers<void>();
	setImmediate(resolve);
	return promise;
}

/** omp's settings, reduced as in test/why.test.ts; `overrides()` counts every write and clear of a runtime override. */
function omp() {
	const layer = new Map<string, unknown>();
	let overrides = 0;
	const get = (id: string) => structuredClone(layer.has(id) ? layer.get(id) : CONFIG[id]);
	const lookup = (id: string): SettingHandle | undefined =>
		id in CONFIG
			? { id, segments: [id], override: (_s, v) => void (overrides++, layer.set(id, structuredClone(v))), clearOverride: () => void (overrides++, layer.delete(id)), pinDefault: () => {} }
			: undefined;
	const settings = { overlayLayers: () => ({ overrides: Object.fromEntries(layer) }), hasRuntimeOverride: () => true };
	const read = (id: string) => (id in CONFIG ? { kind: KIND[id], value: get(id), keep: [] } : undefined);
	return { get, lookup, settings, read, overrides: () => overrides };
}

/** A started tree over `pool`; push to `models` to grow the list. */
async function lab(allow: string[], pool: string[]) {
	const o = omp();
	const policy = policyOverrides(o.settings, o.lookup);
	const models = [...pool];
	const lines: string[] = [];
	const kinds: string[] = [];
	const traces: { event: TraceEvent; record: Record<string, unknown> }[] = [];
	const plan = (allow: readonly string[], deny: readonly string[]) => planPolicy({ spheresFile: SPHERES_FILE, allow, deny, read: o.read, roles: t.roles?.() });
	const t: Tree = {
		state: startState(allow, []),
		rule: { disabledProviders: [], restricted: [], allowed: [], denied: [] },
		sources: [],
		written: () => policy.current,
		modelPolicy: true,
		broken: null,
		replace: (allow, deny) => policy.replace(() => plan(allow, deny)),
		check: (allow, deny) => plan(allow, deny),
		roles: null,
		listSize: null,
		checkedSize: null,
		name: m => ({ plain: `${m.provider}/${m.id}`, routed: `${m.provider}/${m.id}` }),
		classContext: { spheresFile: SPHERES_FILE, home: "/h", bundles: [], taskCopies: null },
		home: "/h",
		sessions: new Map(),
		queue: Promise.resolve(),
		queueMs: 20000,
		pending: new Set(),
		setModelMs: 20,
		spawnMs: 20,
		trace: (event, record) => void traces.push({ event, record }),
	};
	const main: Entry = {
		id: "Main", main: true, selector: "@default",
		model: () => ({ provider: "anthropic", id: "haiku" }),
		resolve: () => undefined,
		setModel: async () => true,
		notify: (line, kind) => void (lines.push(line), kinds.push(kind)),
	};
	// A new resolver for each plan, over the list as it is then (the extension's roleResolver); `counts` counts the reads of the list's size.
	const counts = { n: 0 };
	await start(t, main, () => fakeRoles(o.read, models), () => (counts.n++, models.length));
	// The passes of the check since the start.
	const passes = { n: 0 };
	const check = t.check;
	t.check = (g, l) => (passes.n++, check(g, l));
	return { t, o, models, lines, kinds, traces, counts, passes, g1: () => (o.get("modelRoles") as Record<string, unknown>).g1 };
}

describe("a model list that grows (brief 4C1)", () => {
	test("a role that the start plan left alone is written when the list grows, with one warning line", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		expect(L.g1()).toBe(G1);
		L.models.push(GROWN);
		await grown(L.t);
		expect(L.g1()).toBe(STRICT);
		expect((L.o.get("retry.fallbackChains") as Record<string, unknown>).g1).toEqual([]);
		expect(L.lines).toEqual(["simul-spheres: omp's model list changed after the start; the block rewrote modelRoles.g1 (see /why)"]);
		expect(L.kinds).toEqual(["warning"]);
		expect(L.traces.map(x => [x.event, x.record.replaced, x.record.changed])).toEqual([["start", undefined, undefined], ["grow", true, ["modelRoles.g1"]]]);
	});

	test("a role that the start plan wrote keeps its value when the list did not change, or grew by a model no role reaches: no second write, no line", async () => {
		const L = await lab([], [STRICT, BUNDLED, GROWN]);
		expect(L.g1()).toBe(STRICT);
		const writes = L.o.overrides();
		await grown(L.t);
		L.models.push("openai/other");
		await grown(L.t);
		expect([L.o.overrides(), L.g1(), L.lines]).toEqual([writes, STRICT, []]);
		expect(L.traces.filter(x => x.event === "grow").map(x => [x.record.replaced, x.record.changed])).toEqual([[false, []], [false, []]]);
	});

	test("a narrowed tree plans with the allows it has left", async () => {
		const L = await lab(["glm"], [STRICT, BUNDLED]);
		// A touch dropped the allow: the policy of no allow is in force (the comma list still reaches STRICT only).
		L.t.state = { ...L.t.state, allow: [] };
		adopt(L.t, L.t.replace([], []));
		expect(L.g1()).toBe(G1);
		L.models.push(GROWN);
		await grown(L.t);
		expect(L.g1()).toBe(STRICT);
		expect([L.t.state.allow, L.t.rule.allowed]).toEqual([[], []]);
	});

	test("a broken tree does nothing", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		L.models.push(GROWN);
		L.t.broken = "broken for the test";
		let checks = 0;
		const check = L.t.check;
		L.t.check = (g, l) => (checks++, check(g, l));
		const writes = L.o.overrides();
		await grown(L.t);
		expect([checks, L.o.overrides(), L.g1(), L.lines]).toEqual([0, writes, G1, []]);
	});

	test("the plan of a grown list waits for a decision that runs in the one queue", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		L.models.push(GROWN);
		const gate = Promise.withResolvers<void>();
		const busy = run(L.t, () => gate.promise);
		const done = grown(L.t);
		await tick();
		expect(L.g1()).toBe(G1);
		gate.resolve();
		await busy;
		await done;
		expect(L.g1()).toBe(STRICT);
	});

	test("a check or a replacement that fails reports a rewrite failure", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		L.models.push(GROWN);
		const reasons: unknown[] = [];
		L.t.onPolicy = (_, reason) => { reasons.push(reason); };
		L.t.check = () => {
			throw new Error("resolver failed");
		};
		await grown(L.t);
		expect(L.t.broken).toBeNull();
		const M = await lab([], [STRICT, BUNDLED]);
		M.models.push(GROWN);
		M.t.onPolicy = (_, reason) => { reasons.push(reason); };
		// restored: the policy in force before holds again, and it does not block the grown list.
		M.t.replace = () => {
			throw new ReplaceError(new Error("settings call failed"), true);
		};
		await grown(M.t);
		expect(M.t.broken).toBeNull();
		expect(reasons).toEqual(["rewrite_failed", "rewrite_failed"]);
		expect([L.lines, M.lines]).toEqual([[], []]);
	});

	test("the wait: one plan when the refresh ends; none when the main session shut down first, also during the start or with the job already in the queue", async () => {
		// omp's awaitInitialBackgroundRefresh: resolves when the first refresh ends, and on abort (also an abort before the call).
		const refresh = () => {
			const ended = Promise.withResolvers<void>();
			const wait = (signal: AbortSignal) => {
				const done = Promise.withResolvers<void>();
				ended.promise.then(() => done.resolve());
				if (signal.aborted) done.resolve();
				signal.addEventListener("abort", () => done.resolve(), { once: true });
				return done.promise;
			};
			return { end: () => ended.resolve(), wait };
		};
		const L = await lab([], [STRICT, BUNDLED]);
		L.models.push(GROWN);
		const r = refresh();
		watchRefresh(L.t, r.wait, new AbortController().signal);
		await tick();
		expect(L.g1()).toBe(G1);
		r.end();
		await tick();
		await L.t.queue;
		expect(L.g1()).toBe(STRICT);
		// Shut down before the refresh ends.
		const M = await lab([], [STRICT, BUNDLED]);
		M.models.push(GROWN);
		const s = refresh();
		const m = new AbortController();
		watchRefresh(M.t, s.wait, m.signal);
		m.abort();
		s.end();
		await tick();
		await M.t.queue;
		expect([M.g1(), M.traces.some(x => x.event === "grow")]).toEqual([G1, false]);
		// Shut down while the start still ran: the signal is aborted before the wait is armed.
		const N = await lab([], [STRICT, BUNDLED]);
		N.models.push(GROWN);
		const n = new AbortController();
		n.abort();
		watchRefresh(N.t, refresh().wait, n.signal);
		await tick();
		await N.t.queue;
		expect([N.g1(), N.traces.some(x => x.event === "grow")]).toEqual([G1, false]);
		// Shut down while the job waits behind a running decision.
		const K = await lab([], [STRICT, BUNDLED]);
		K.models.push(GROWN);
		const q = refresh();
		const gate = Promise.withResolvers<void>();
		const busy = run(K.t, () => gate.promise);
		const k = new AbortController();
		watchRefresh(K.t, q.wait, k.signal);
		q.end();
		await tick();
		k.abort();
		gate.resolve();
		await busy;
		await tick();
		await K.t.queue;
		expect([K.g1(), K.traces.some(x => x.event === "grow")]).toEqual([G1, false]);
	});
});

describe("a later refresh, seen at a prompt (brief 4C1 follow-up)", () => {
	test("a prompt whose count of the list differs from the last check's runs the check before its own correction; the same count runs no pass", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		// The same count as at the start: no pass.
		recount(L.t);
		await L.t.queue;
		expect([L.passes.n, L.traces.some(x => x.event === "grow")]).toEqual([0, false]);
		// A later refresh adds a model: the next prompt's job checks, and a decision queued after it (the correction) sees the write.
		L.models.push(GROWN);
		recount(L.t);
		const seen = await run(L.t, () => L.g1());
		expect([seen, L.passes.n]).toEqual([STRICT, 1]);
		expect(L.traces.filter(x => x.event === "grow").map(x => [x.record.trigger, x.record.size, x.record.replaced])).toEqual([["prompt", 3, true]]);
		expect(L.lines).toEqual(["simul-spheres: omp's model list changed after the start; the block rewrote modelRoles.g1 (see /why)"]);
		// The count is now the checked one: the next prompt runs no pass.
		recount(L.t);
		await L.t.queue;
		expect(L.passes.n).toBe(1);
	});

	test("two prompts that see the same new count run one pass", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		L.models.push(GROWN);
		recount(L.t);
		recount(L.t);
		await L.t.queue;
		expect([L.passes.n, L.g1()]).toEqual([1, STRICT]);
	});

	test("a list of the same size after the refresh's check runs no pass at the prompt: that check already read it", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		L.models.push(GROWN);
		await grown(L.t);
		recount(L.t);
		await L.t.queue;
		expect([L.passes.n, L.traces.filter(x => x.event === "grow").map(x => x.record.trigger)]).toEqual([1, ["refresh"]]);
	});

	test("no model policy or a broken tree: a prompt reads no count", async () => {
		const L = await lab([], [STRICT, BUNDLED]);
		const read = L.counts.n;
		L.t.modelPolicy = false;
		recount(L.t);
		await L.t.queue;
		L.t.modelPolicy = true;
		L.t.broken = "broken for the test";
		recount(L.t);
		await L.t.queue;
		expect([L.counts.n - read, L.passes.n]).toEqual([0, 0]);
	});
});
