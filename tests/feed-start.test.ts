// A start on a model (FEED.md §9.1) with synthetic omp objects only. All feed
// writes stay in one temp folder.
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { mock } from "bun:test";

// Standalone Bun has no omp runtime. Give the formatter omp's model shape.
mock.module("@oh-my-pi/pi-coding-agent/config/model-resolver", () => ({
	formatModelStringWithRouting(model: Model) {
		const upstream = model.compat?.openRouterRouting.only[0];
		return `${model.provider}/${model.id}${upstream ? `@${upstream}` : ""}`;
	},
}));

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-feed-start-"));
const previous = process.env.SIMUL_FEED_DIR;
const previousConfig = process.env.XDG_CONFIG_HOME;
const config = path.join(dir, "config");
process.env.XDG_CONFIG_HOME = config;
const policyKey = Symbol.for("simul-spheres.policy");
type AfterRoles = (job: () => Promise<void>) => Promise<void> | undefined;
const globals = globalThis as typeof globalThis & { [policyKey]?: {
	version: number; binding: object; cwd: string; state: string; reason?: string;
	afterRoles?: AfterRoles;
	modelAllowed(plain: string, routed?: string): boolean;
} };
const previousPolicy = globals[policyKey];
delete globals[policyKey];
function publishPolicy(
	state: string,
	reason?: string,
	modelAllowed: (plain: string, routed?: string) => boolean = () => true,
	afterRoles?: AfterRoles,
	restart?: unknown,
) {
	globals[policyKey] = { version: 1, binding: {}, cwd: dir, state, reason, modelAllowed, afterRoles, restart };
}

function policyStartup() {
	let ready = false;
	let queued: (() => Promise<void>) | undefined;
	return {
		afterRoles(job: () => Promise<void>) {
			if (ready) return job();
			queued = job;
			return undefined;
		},
		async sessionStart(rewrittenRole?: string) {
			try {
				if (rewrittenRole !== undefined) roles[rewrittenRole] = "fixture/sol";
			} finally {
				ready = true;
				const job = queued;
				queued = undefined;
				await job?.();
			}
		},
	};
}
process.env.SIMUL_FEED_DIR = dir;
// The pane's start: smol at a level that is no level, which is ignored.
process.env.SIMUL_START_MODEL = "smol";
process.env.SIMUL_START_THINKING = "bogus";

type Entry = { type: string; role?: string; model?: string; customType?: string };
const roles: Record<string, string> = {
	default: "fixture/opus", smol: "fixture/sol:auto", slow: "fixture/opus:max",
	// The first selector has no key; the second runs.
	fast: "fixture/nokey:low,fixture/sol:medium",
	// An upstream pin, which omp's own entry for the model keeps.
	routed: "router/sonnet@anthropic:high",
	policy: "router/sonnet@anthropic:high,fixture/glm:max",
};
type Model = { provider: string; id: string; compat?: { openRouterRouting: { only: string[] } } };
const catalog: Record<string, Model> = {
	"fixture/opus": { provider: "fixture", id: "opus" },
	"fixture/sol": { provider: "fixture", id: "sol" },
	"fixture/nokey": { provider: "fixture", id: "nokey" },
	"fixture/fable": { provider: "fixture", id: "fable" },
	"fixture/model@rev": { provider: "fixture", id: "model@rev" },
	"test/~atlas(large)": { provider: "test", id: "~atlas(large)" },
	"pi/my-model": { provider: "pi", id: "my-model" },
	"local/custom:latest": { provider: "local", id: "custom:latest" },
	// A literal id that ends like a thinking level.
	"fixture/glm:max": { provider: "fixture", id: "glm:max" },
	"router/sonnet@anthropic": { provider: "router", id: "sonnet", compat: { openRouterRouting: { only: ["anthropic"] } } },
	"openrouter/vendor/sonnet@anthropic": { provider: "openrouter", id: "vendor/sonnet", compat: { openRouterRouting: { only: ["anthropic"] } } },
	"openrouter/vendor/model@rev@anthropic": { provider: "openrouter", id: "vendor/model@rev", compat: { openRouterRouting: { only: ["anthropic"] } } },
};

function harness(branch: Entry[] = []) {
	const calls: string[] = [];
	const notes: string[] = [];
	let current: Model = catalog["fixture/opus"];
	const api = {
		on() {},
		pi: { settings: { getModelRole: (role: string) => roles[role] } },
		// omp's setModel records the model under role `default`.
		async setModel(model: Model) {
			calls.push(`model ${model.provider}/${model.id}`);
			if (model.id === "nokey") return false;
			current = model;
			const upstream = model.compat?.openRouterRouting.only[0];
			branch.push({ type: "model_change", role: "default", model: `${model.provider}/${model.id}${upstream ? `@${upstream}` : ""}` });
			// The pinned fixture model cannot run the session's level: omp records a thinking change after the model.
			if (upstream !== undefined) branch.push({ type: "thinking_level_change" });
			return true;
		},
		setThinkingLevel(level: string) { calls.push(`level ${level}`); },
		appendEntry(customType: string) { branch.push({ type: "custom", customType }); },
	};
	const ctx = {
		get model() { return current; },
		models: { resolve: (spec: string) => spec === "@smol" && roles.smol === undefined ? catalog["fixture/fable"] : catalog[spec] },
		sessionManager: {
			getBranch: () => branch,
			appendModelChange(model: string, role?: string) { calls.push(`entry ${model} ${role}`); branch.push({ type: "model_change", role, model }); },
		},
		ui: { notify(text: string) { notes.push(text); } },
	};
	return { api, ctx, calls, notes };
}

try {
	// After the env above: the module reads its feed folder and start once, at load.
	const { default: install, startOn } = await import("../omp/simul-feed.ts");
	assert.equal(process.env.SIMUL_START_MODEL, undefined, "the start model leaves the environment at load");
	assert.equal(process.env.SIMUL_START_THINKING, undefined, "so does the start level");

	// The pane's own start, through the session_start handler omp awaits.
	{
		const { api, ctx, calls } = harness([{ type: "model_change" }]);
		let started: ((event: unknown, ctx: unknown) => unknown) | undefined;
		install({
			...api,
			on(name: string, handler: (event: unknown, ctx: unknown) => unknown) { if (name === "session_start") started = handler; },
		} as Parameters<typeof install>[0]);
		const live = { ...ctx, mode: "tui", agent: { kind: "main" }, cwd: dir, setTimeout: () => 0, setInterval: () => 0, clearTimer() {} };
		await started?.({}, live);
		assert.deepEqual(calls, ["model fixture/sol", "entry fixture/sol smol", "level auto"],
			"a role's name runs that role at its own level; a bad start level is ignored");
		await started?.({}, live);
		assert.equal(calls.length, 3, "only the first session_start applies it");
		console.log("ok   start: the pane's start model applies once, at the first session_start");
	}

	const run = async (start: { model: string | null; thinking: string | null }, branch: Entry[] = []) => {
		const h = harness(branch);
		await startOn(h.api as never, h.ctx as never, start);
		return h;
	};

	let h = await run({ model: "slow", thinking: "low" });
	assert.deepEqual(h.calls, ["model fixture/opus", "entry fixture/opus slow", "level low"], "a chosen level wins over the role's");
	h = await run({ model: "default", thinking: null });
	assert.deepEqual(h.calls, ["model fixture/opus", "entry fixture/opus default"], "a role with no level keeps the session's level");
	console.log("ok   start: a role runs its selector; a chosen level wins over the role's");

	h = await run({ model: "fixture/fable:high", thinking: null });
	assert.deepEqual(h.calls, ["model fixture/fable", "entry fixture/fable temporary", "level high"],
		"a model selector runs as omp's temporary pick, with its suffix's level");
	h = await run({ model: "local/custom:latest", thinking: null });
	assert.deepEqual(h.calls, ["model local/custom:latest", "entry local/custom:latest temporary"], "a suffix that is no level is part of the id");
	h = await run({ model: "fixture/glm:max", thinking: null });
	assert.deepEqual(h.calls, ["model fixture/glm:max", "entry fixture/glm:max temporary"], "a literal id that ends like a level runs as it is");
	console.log("ok   start: a model runs as omp's temporary pick");
	h = await run({ model: "slow:low", thinking: null });
	assert.deepEqual(h.calls, ["model fixture/opus", "entry fixture/opus slow", "level low"], "a role's name with a level, as --model takes it");
	h = await run({ model: "slow:low", thinking: "high" });
	assert.deepEqual(h.calls.at(-1), "level high", "a chosen level wins over the name's");
	h = await run({ model: "slow:med", thinking: null });
	assert.deepEqual(h.calls, ["model fixture/opus", "entry fixture/opus slow", "level medium"], "a level's unique prefix, as omp reads it");
	h = await run({ model: "routed", thinking: null });
	assert.deepEqual(h.calls, ["model router/sonnet", "entry router/sonnet@anthropic routed", "level high"], "the role's entry names the model as omp wrote it");
	console.log("ok   start: a role with a level in its name; an upstream pin stays");

	h = await run({ model: "fast", thinking: null });
	assert.deepEqual(h.calls, ["model fixture/nokey", "model fixture/sol", "entry fixture/sol fast", "level medium"],
		"the first selector that has a key runs, at its own level");
	h = await run({ model: "fixture/missing", thinking: "low" });
	assert.deepEqual(h.calls, ["level low"], "nothing resolves: no model change, the level still applies");
	assert.match(h.notes[0] ?? "", /could not start on fixture\/missing/);

	const smol = roles.smol;
	delete roles.smol;
	roles.quick = "@smol";
	h = await run({ model: "quick", thinking: null });
	roles.smol = smol;
	assert.deepEqual(h.calls, ["model fixture/fable", "entry fixture/fable quick"],
		"omp resolves an unconfigured built-in alias with no policy bridge");
	h = await run({ model: "pi/my-model", thinking: null });
	assert.deepEqual(h.calls, ["model pi/my-model", "entry pi/my-model temporary"],
		"omp resolves a literal provider/id that has the legacy alias prefix");

	// The bridge writes no branch entry. omp's own initial entries are enough.
	for (const allowed of ["router/sonnet@anthropic", "fixture/glm:max", null]) {
		const checked: string[] = [];
		publishPolicy("applied", undefined, (plain, routed) => {
			const ref = routed ?? plain;
			checked.push(ref);
			return ref === allowed;
		});
		h = await run({ model: "policy", thinking: null }, [{ type: "model_change" }, { type: "thinking_level_change" }]);
		assert.deepEqual(checked, allowed === "router/sonnet@anthropic" ? [allowed] : ["router/sonnet@anthropic", "fixture/glm:max"]);
		assert.deepEqual(h.calls, allowed === "router/sonnet@anthropic"
			? ["model router/sonnet", "entry router/sonnet@anthropic policy", "level high"]
			: allowed === "fixture/glm:max" ? ["model fixture/glm:max", "entry fixture/glm:max policy"] : []);
		if (allowed === null) assert.match(h.notes[0] ?? "", /sphere policy denies all resolved candidates/);
	}
	for (const ref of ["router/sonnet@anthropic", "openrouter/vendor/sonnet@anthropic"]) {
		publishPolicy("applied", undefined, (_plain, routed) => routed !== ref);
		h = await run({ model: `${ref}:high`, thinking: null });
		assert.deepEqual(h.calls, [], `a deny for ${ref} alone stops the start`);
	}

	{
		const checked: [plain: string, routed?: string][] = [];
		publishPolicy("applied", undefined, (...names) => {
			checked.push(names);
			return !names[0].endsWith("@rev");
		});
		h = await run({ model: "openrouter/vendor/model@rev@anthropic:high", thinking: null });
		assert.deepEqual(h.calls, [], "a deny of the model ID, including its revision, also denies the pinned model");
		h = await run({ model: "fixture/model@rev", thinking: null });
		assert.deepEqual(h.calls, [], "a deny of a literal ID does not split it at the at-sign");
		assert.deepEqual(checked, [
			["openrouter/vendor/model@rev", "openrouter/vendor/model@rev@anthropic"],
			["fixture/model@rev"],
		]);
	}

	const bindStart = async (tag: string, model: string, resolve?: (spec: string) => Model | undefined, beforeSet?: () => Promise<void>) => {
		process.env.SIMUL_START_MODEL = model;
		// The module reads the start model at load. Each session has its own module.
		const { default: installFresh } = await import(`../omp/simul-feed.ts?start=${tag}`);
		const { api, ctx, calls, notes } = harness([{ type: "model_change" }]);
		const handlers = new Map<string, (event: unknown, ctx: unknown) => unknown>();
		let flush: (() => void) | undefined;
		installFresh({
			...api,
			on(name: string, handler: (event: unknown, ctx: unknown) => unknown) { handlers.set(name, handler); },
			async setModel(model: Model) {
				if (beforeSet !== undefined) await beforeSet();
				return api.setModel(model);
			},
		});
		const live = {
			...ctx, get model() { return ctx.model; },
			models: resolve ? { resolve } : ctx.models, mode: "tui", agent: { kind: "main" }, cwd: dir,
			sessionManager: { ...ctx.sessionManager, getSessionId: () => tag },
			setTimeout(fn: () => void, ms: number) { if (ms === 250) flush = fn; return ms; },
			setInterval: () => 0,
			clearTimer() {},
		};
		const write = () => {
			assert.ok(flush, "a feed write must be pending");
			const run = flush;
			flush = undefined;
			run();
		};
		return { calls, notes, write, emit: (event: string) => handlers.get(event)!({}, live), file: path.join(dir, `${tag}.json`) };
	};

	delete globals[policyKey];
	{
		const pick = await bindStart("catalogue", "test/~atlas(large)");
		await pick.emit("session_start");
		assert.deepEqual(pick.calls, ["model test/~atlas(large)", "entry test/~atlas(large) temporary"],
			"the start environment preserves the picker's catalogue alias and parentheses");
		for (const [i, model] of ["test/~atlas(large)?", "test/~atlas(large),fixture/sol", `test/~${"a".repeat(155)}`].entries()) {
			const rejected = await bindStart(`unsupported-${i}`, model, () => catalog["fixture/sol"]);
			await rejected.emit("session_start");
			assert.deepEqual(rejected.calls, [], `the picker grammar does not admit ${model}`);
		}
	}
	for (const nested of [false, true]) {
		for (const policyFirst of [true, false]) {
			const smol = roles.smol;
			delete roles.smol;
			roles.quick = nested ? "@indirect" : "@smol";
			roles.indirect = "@chooser";
			roles.chooser = "fixture/opus";
			// An unset @smol falls back to omp's built-in default. A configured alias follows the live role.
			const resolve = (spec: string): Model | undefined => spec.startsWith("@")
				? resolve(roles[spec.slice(1)] ?? "fixture/opus") : catalog[spec];
			const settingModel = Promise.withResolvers<void>();
			const release = Promise.withResolvers<void>();
			const p = await bindStart(`order-${nested}-${policyFirst}`, "quick", resolve, () => {
				settingModel.resolve();
				return release.promise;
			});
			const policy = policyStartup();
			publishPolicy("applied", undefined, plain => plain !== "fixture/opus", policy.afterRoles);
			const rewrittenRole = nested ? "chooser" : "smol";
			let last: unknown;
			if (policyFirst) {
				await policy.sessionStart(rewrittenRole);
				last = p.emit("session_start");
			} else {
				assert.equal(p.emit("session_start"), undefined, "the feed must let the policy's handler run");
				assert.deepEqual(p.calls, [], "the feed waits for the policy to rewrite the role");
				last = policy.sessionStart(rewrittenRole);
			}
			assert.ok(last instanceof Promise, "the last startup handler awaits the model choice");
			let finished = false;
			const done = last.then(() => { finished = true; });
			await Promise.race([settingModel.promise, done]);
			assert.equal(finished, false, "startup does not return while setModel is in flight");
			p.write();
			assert.equal(fs.existsSync(p.file), false, "the first write waits for the model choice");
			release.resolve();
			await done;
			assert.deepEqual(p.calls, ["model fixture/sol", "entry fixture/sol quick"], `nested: ${nested}, policy first: ${policyFirst}`);
			assert.deepEqual(p.notes, []);
			p.write();
			assert.equal(JSON.parse(fs.readFileSync(p.file, "utf8")).model, "fixture/sol", "the first write has the chosen model");
			roles.smol = smol;
		}
	}

	for (const event of ["session_shutdown", "session_switch"]) {
		const closing = await bindStart(`cancel-${event}`, "smol");
		const policy = policyStartup();
		publishPolicy("applied", undefined, undefined, policy.afterRoles);
		assert.equal(closing.emit("session_start"), undefined);
		closing.emit(event);
		await policy.sessionStart();
		assert.deepEqual(closing.calls, [], `a choice cannot run after ${event}`);
		assert.equal(fs.existsSync(closing.file), false);
	}

	const oldBridge = await bindStart("old-bridge", "routed");
	publishPolicy("applied");
	await oldBridge.emit("session_start");
	assert.deepEqual(oldBridge.calls, ["model router/sonnet", "entry router/sonnet@anthropic routed", "level high"],
		"a bridge without afterRoles does not defer a pinned start");
	delete globals[policyKey];

	const startFeed = async () => {
		const { api, ctx } = harness();
		const handlers = new Map<string, (event: unknown, ctx: unknown) => unknown>();
		const timeouts = new Map<number, () => void>();
		const intervals = new Map<number, () => void>();
		install({
			...api,
			on(name: string, handler: (event: unknown, ctx: unknown) => unknown) { handlers.set(name, handler); },
		} as Parameters<typeof install>[0]);
		const live = {
			...ctx, mode: "tui", agent: { kind: "main" }, cwd: dir,
			sessionManager: { ...ctx.sessionManager, getSessionId: () => "policy" },
			setTimeout(fn: () => void, ms: number) { timeouts.set(ms, fn); return ms; },
			setInterval(fn: () => void, ms: number) { intervals.set(ms, fn); return ms; },
			clearTimer() {},
		};
		await handlers.get("session_start")!({}, live);
		const file = path.join(dir, "policy.json");
		const read = (): { sphere_policy: unknown; rev: number } => JSON.parse(fs.readFileSync(file, "utf8"));
		timeouts.get(250)!();
		return { read, heartbeat: intervals.get(60000)! };
	};

	// A role or an effort that you pick on a card (FEED.md §9.2).
	{
		const { api, ctx, calls } = harness([{ type: "model_change" }, { type: "message" }]);
		const branch = ctx.sessionManager.getBranch() as Array<Entry & { configured?: string }>;
		const entryAt = (n: number) => n > 0 ? { ...branch[n - 1], id: String(n), parentId: n > 1 ? String(n - 1) : null } : undefined;
		api.setThinkingLevel = (level: string) => {
			calls.push(`level ${level}`);
			// omp runs another level, without a word, when the model lacks this one.
			branch.push({ type: "thinking_level_change", configured: level === "xhigh" ? "off" : level === "medium" ? undefined : level });
		};
		const handlers = new Map<string, (event: unknown, ctx: unknown) => unknown>();
		const timeouts = new Map<number, () => void>();
		const intervals = new Map<number, () => void>();
		const omp = {
			...api,
			on(name: string, handler: (event: unknown, ctx: unknown) => unknown) { if (!handlers.has(name)) handlers.set(name, handler); },
		};
		install(omp as Parameters<typeof install>[0]);
		const live = {
			...ctx, get model() { return ctx.model; }, mode: "tui", agent: { kind: "main" }, cwd: dir,
			sessionManager: {
				...ctx.sessionManager, getSessionId: () => "picks", getLeafId: () => String(branch.length),
				getLeafEntry: () => entryAt(branch.length), getEntry: (id: string) => entryAt(Number(id)),
			},
			setTimeout(fn: () => void, ms: number) { timeouts.set(ms, fn); return ms; },
			setInterval(fn: () => void, ms: number) { intervals.set(ms, fn); return ms; },
			clearTimer() {},
		};
		await handlers.get("session_start")!({}, live);
		const folder = path.join(dir, "picks", String(process.pid));
		const put = (name: string, row: object) => fs.writeFileSync(path.join(folder, `${name}.json`), JSON.stringify({ schema: 1, id: name, session: "picks", at: Date.now() / 1000, until: Date.now() / 1000 + 10, ...row }));
		const poll = async () => { intervals.get(250)!(); for (let i = 0; i < 5; i += 1) await new Promise(resolve => setImmediate(resolve)); };
		const results = () => {
			timeouts.get(250)!();
			return (JSON.parse(fs.readFileSync(path.join(dir, "picks.json"), "utf8")).picks as Array<{ id: string; error?: string }>).map(each => `${each.id}: ${each.error ?? "done"}`);
		};
		assert.deepEqual(results(), [], "the feed says that this omp takes picks");

		put("1", { role: "slow" });
		put("2", { effort: "low" });
		await poll();
		assert.deepEqual(calls, ["model fixture/opus", "entry fixture/opus slow", "level max"], "one pick at a time, the oldest first, in a session with messages");
		await poll();
		assert.deepEqual(calls.splice(0), ["model fixture/opus", "entry fixture/opus slow", "level max", "level low"]);
		assert.deepEqual(results(), ["1: done", "2: done"]);
		const kept = JSON.parse(fs.readFileSync(path.join(dir, "picks.json"), "utf8")).picks[1];
		assert.deepEqual([kept.model, kept.model_role, kept.effort_configured], ["fixture/opus", "slow", "low"], "a result says what it left");
		assert.deepEqual(fs.readdirSync(folder), [], "a pick runs once");

		put("3", { effort: "xhigh" });
		await poll();
		assert.deepEqual(calls.splice(0), ["level xhigh", "level low"], "an effort that the model lacks goes back to the one before");
		put("3b", { effort: "medium" });
		await poll();
		assert.deepEqual(calls.splice(0), ["level medium", "level low"], "so does one on a model that does not think");
		put("4", { role: "nothing" });
		await poll();
		put("5", { effort: "bogus" });
		await poll();
		put("6", { role: "slow", session: "other" });
		await poll();
		assert.deepEqual(results(), ["3b: this model has no medium effort", "4: omp has no nothing role", "5: omp has no such effort", "6: its session changed"]);
		put("6b", { effort: "low", from_model: "fixture/sol" });
		await poll();
		put("6c", { effort: "low", from_model: "fixture/opus", from_role: "smol" });
		await poll();
		assert.deepEqual(calls, [], "an effort for another model or role than the session's does nothing");
		assert.deepEqual(results().slice(-2), ["6b: the model changed in its pane", "6c: the model changed in its pane"]);
		put("6d", { effort: "low", from_model: "fixture/opus", from_role: "slow" });
		await poll();
		assert.deepEqual(calls.splice(0), ["level low"]);
		put("7", { role: "slow", until: Date.now() / 1000 - 1 });
		await poll();
		assert.equal(results().length, 4, "a pick that came too late gets no result");
		roles.broken = "fixture/nokey,fixture/missing";
		put("8", { role: "broken" });
		await poll();
		assert.deepEqual(calls.splice(0), ["model fixture/nokey"], "nothing but what has no key was tried");
		assert.equal(results().at(-1), "8: omp can run no model of broken");

		fs.writeFileSync(path.join(folder, "9.json"), '{"id":"9","ro');
		await poll();
		assert.deepEqual(fs.readdirSync(folder), ["9.json"], "a file half written stays for the next look");
		fs.rmSync(path.join(folder, "9.json"));
		// omp changes the session while it looks up the key for a pick.
		const setModel = omp.setModel;
		let found = () => {};
		omp.setModel = async model => { await new Promise<void>(resolve => { found = resolve; }); return setModel(model); };
		put("8b", { role: "smol" });
		await poll();
		let left = false;
		const leaves = Promise.resolve(handlers.get("session_before_switch")!({}, live)).then(() => { left = true; });
		await poll();
		assert.equal(left, false, "the change waits for the pick");
		found();
		await leaves;
		assert.deepEqual(calls.splice(0), ["model fixture/sol", "entry fixture/sol smol", "level auto"], "which ends in its own session");
		assert.equal(await handlers.get("session_before_switch")!({}, live), undefined, "with no pick under way nothing holds it");
		handlers.get("session_switch")!({}, live);
		// You take another model in the pane while omp looks up the key.
		put("8c0", { role: "smol" });
		await poll();
		omp.setModel = async model => { const done = await setModel(model); await setModel(catalog["fixture/fable"]!); return done; };
		found();
		await poll();
		assert.equal(results().at(-1), "8c0: done", "with no other model it is done");
		calls.splice(0);
		put("8c1", { role: "smol" });
		await poll();
		assert.deepEqual(calls.splice(0), ["model fixture/sol", "model fixture/fable"], "the other model keeps its own role and level");
		assert.equal(results().at(-1), "8c1: the model changed in its pane");
		omp.setModel = async model => { await new Promise<void>(resolve => { found = resolve; }); return setModel(model); };
		// One that takes too long cancels the change: omp would set the next session's model.
		put("8c", { role: "slow" });
		await poll();
		const sleep = Bun.sleep;
		Bun.sleep = (async () => {}) as typeof Bun.sleep;
		try { assert.deepEqual(await handlers.get("session_before_switch")!({}, live), { cancel: true }); } finally { Bun.sleep = sleep; }
		found();
		await poll();
		assert.deepEqual(calls.splice(0), ["model fixture/opus", "entry fixture/opus slow", "level max"]);
		omp.setModel = setModel;
		put("9", { role: "smol" });
		handlers.get("session_before_switch")!({}, live);
		await poll();
		assert.deepEqual(calls, [], "no pick runs while omp changes the session");
		const told = results();
		handlers.get("session_shutdown")!({}, live);
		assert.equal(fs.existsSync(folder), false, "the folder goes with the feed");
		handlers.clear();
		install(omp as Parameters<typeof install>[0]);
		await handlers.get("session_start")!({}, live);
		assert.deepEqual(results(), told, "a reload of the extension keeps the results");
		handlers.get("session_shutdown")!({}, live);
		console.log("ok   picks: a role or an effort from a card, once, with its result in the feed");
	}

	const fallback = { state: "unavailable", reason: "extension_unavailable" };
	const absent = { state: "not_configured" };
	const feed = await startFeed();
	assert.deepEqual(feed.read().sphere_policy, absent);
	const spheresFile = path.join(config, "simul", "spheres.json");
	fs.mkdirSync(path.dirname(spheresFile), { recursive: true });
	fs.writeFileSync(spheresFile, "not JSON");
	feed.heartbeat();
	assert.deepEqual(feed.read().sphere_policy, fallback);
	fs.unlinkSync(spheresFile);
	feed.heartbeat();
	assert.deepEqual(feed.read().sphere_policy, absent, "the feed sees the file disappear too");
	const active = await startFeed();
	let rev = active.read().rev;
	for (const [state, reason] of [
		["applied", undefined], ["degraded", "needs_restart"],
		["unavailable", "invalid_file"], ["not_configured", undefined],
	] as const) {
		publishPolicy(state, reason);
		active.heartbeat();
		const doc = active.read();
		assert.deepEqual(doc.sphere_policy, reason === undefined ? { state } : { state, reason });
		assert.equal(doc.rev, ++rev, "a policy state change advances rev");
	}
	active.heartbeat();
	assert.equal(active.read().rev, rev, "an unchanged policy does not advance rev");
	publishPolicy("degraded", "needs_restart", undefined, undefined, [{ item: "skill:spheres-kit", spheres: ["orgmentem"] }, { item: 5, spheres: [] }]);
	active.heartbeat();
	assert.deepEqual(active.read().sphere_policy, { state: "degraded", reason: "needs_restart", restart: [{ item: "skill:spheres-kit", spheres: ["orgmentem"] }] },
		"the feed names the items a restart would close and drops a malformed one");
	delete globals[policyKey];
	console.log("ok   sphere policy: start candidates, file fallback, and live status revisions");
	console.log("ok   start: selectors in order; a model that does not resolve says so in the pane");

	for (const [what, branch] of [
		["a message", [{ type: "model_change" }, { type: "message" }]],
		["a role's model change", [{ type: "model_change" }, { type: "model_change", role: "slow" }]],
		["Simul's start entry", [{ type: "model_change" }, { type: "custom", customType: "simul-start" }]],
	] as Array<[string, Entry[]]>) {
		h = await run({ model: "smol", thinking: "low" }, branch);
		assert.deepEqual(h.calls, [], `a branch with ${what} keeps its own model and level`);
	}
	h = await run({ model: "smol", thinking: null }, [{ type: "model_change" }]);
	h = harness(h.ctx.sessionManager.getBranch());
	await startOn(h.api as never, h.ctx as never, { model: "slow", thinking: null });
	assert.deepEqual(h.calls, [], "a second start of the same session (a restore before any prompt) does nothing");
	console.log("ok   start: a restore, resume or fork keeps the session's own model and level");
	h = await run({ model: "smol", thinking: "high" }, [{ type: "model_change" }, { type: "thinking_level_change" }]);
	assert.deepEqual(h.calls, ["model fixture/sol", "entry fixture/sol smol", "level high"],
		"omp's own level entry at a new session's start (a `default` with a level) does not stop the start");
	console.log("ok   start: a new session's own thinking entry does not count as a restore");
} finally {
	fs.rmSync(dir, { recursive: true, force: true });
	if (previous === undefined) delete process.env.SIMUL_FEED_DIR;
	else process.env.SIMUL_FEED_DIR = previous;
	if (previousConfig === undefined) delete process.env.XDG_CONFIG_HOME;
	else process.env.XDG_CONFIG_HOME = previousConfig;
	if (previousPolicy === undefined) delete globals[policyKey];
	else globals[policyKey] = previousPolicy;
}
