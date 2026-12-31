// Synthetic settings handles only. All feed writes stay in one temp folder.
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { mock } from "bun:test";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-feed-settings-"));
const previous = process.env.SIMUL_FEED_DIR;
process.env.SIMUL_FEED_DIR = dir;
const listeners = new Map<string, Array<() => void>>();
const layers: Array<() => void> = [];
const settingsReady = Promise.withResolvers<void>();
const values = new Map<string, unknown>([
	["compaction.idleEnabled", false], ["compaction.idleThresholdTokens", 200000],
	["compaction.idleTimeoutSeconds", 300],
	// omp reads only known ids, once each (`resolveCompactionMethodOrder`).
	["compaction.idleMethodOrder", ["remote", "bogus", "smolscan", "snapcompact", "smolscan", "shake"]],
	["cycleOrder", []],
	// The merged layers: this omp's `--model` put `default` on fable.
	["modelRoles", { default: "fixture/fable", slow: "fixture/opus:max" }],
	["defaultThinkingLevel", "auto"],
	["models.noSpotlight", false], ["models.offline", false], ["spotlight.url", "https://cloud.stencil.so/v1/spotlight"],
]);
const stored = new Set<string>();
const globalRoles: Record<string, string> = { default: "fixture/opus", slow: "fixture/opus:max" };
mock.module("@oh-my-pi/pi-coding-agent/config/registry", () => ({
	lookup(id: string) {
		if (!values.has(id)) return undefined;
		return {
			get: () => values.get(id),
			listen(_scope: unknown, fn: () => void) {
				const callbacks = listeners.get(id) ?? [];
				callbacks.push(fn);
				listeners.set(id, callbacks);
				return () => {};
			},
		};
	},
}));
mock.module("@oh-my-pi/pi-coding-agent/config/keybindings/keybindings", () => ({ getKeybindings: () => ({ keysFor: () => [] }) }));
// omp's idle plan, as omp 19.5.1 makes it: the fixture provider runs server
// compaction, OpenAI Codex keeps its cache.
const WARM = new Set(["remote", "handoff", "soft"]);
const KNOWN = new Set([...WARM, "snapcompact", "spotlight", "shake", "smolscan"]);
let planCalls = 0;
const orderOf = (raw: unknown) => Array.isArray(raw) ? [...new Set(raw.filter((id): id is string => KNOWN.has(id)))] : [];
mock.module("@oh-my-pi/pi-coding-agent/session/context-settings", () => ({
	cfgCompaction: { get: () => ({ idleMethodOrder: values.get("compaction.idleMethodOrder") }) },
}));
mock.module("@oh-my-pi/pi-coding-agent/session/compaction/registry", () => ({
	resolveCompactionMethodOrder: orderOf,
	requiresWarmPrefix: (id: string) => WARM.has(id),
	resolveMethodSettings: (settings: object, method: string) => ({ ...settings, remoteEnabled: method === "remote" }),
	canUseRemoteCompaction: (model: { provider?: string }, settings: { remoteEnabled?: boolean }) => settings.remoteEnabled === true && model.provider !== "text",
	resolveIdleCompactionPlan(model: { provider?: string }, settings: { idleMethodOrder: unknown }) {
		planCalls += 1;
		const usable = orderOf(settings.idleMethodOrder).filter(id => id !== "remote" || model.provider !== "text");
		return { warmPrefixMethods: usable.filter(id => WARM.has(id)), coldResumeMethods: usable.filter(id => !WARM.has(id)), armsIdleTimer: WARM.has(usable[0] ?? "") };
	},
}));
mock.module("@oh-my-pi/pi-catalog/compat/prompt-cache-persistent", () => ({
	isPromptCachePersistent: (model: { provider?: string }) => model.provider === "openai-codex",
}));
let usage = { tokens: 460000, contextWindow: 1000000, percent: 46, thresholds: { warn: 0.1, bad: 0.45 } };
let reads = 0, serial = 0;
const timers = new Map<number, { fn: () => void; ms: number }>();
const intervals = new Map<number, { fn: () => void; ms: number }>();
const handlers = new Map<string, (event: unknown, ctx: typeof ctx) => unknown>();
const ctx = {
	mode: "tui", agent: { kind: "main" }, cwd: "/fixture",
	model: { provider: "fixture", id: "model", contextWindow: 1000000 },
	modelRegistry: { authStorage: { keys: { source: (id: string) => stored.has(id) ? "stored" : undefined } } },
	getContextUsage: () => { reads += 1; return usage; },
	getContextThresholds: () => usage.thresholds,
	setTimeout(fn: () => void, ms: number) { const id = ++serial; timers.set(id, { fn, ms }); return id; },
	setInterval(fn: () => void, ms: number) { const id = ++serial; intervals.set(id, { fn, ms }); return id; },
	clearTimer(id: number) { timers.delete(id); },
	sessionManager: {
		getSessionId: () => "settings", getSessionFile: () => "/fixture/time_settings.jsonl",
		getBranch: () => [], getLeafId: () => null,
	},
};
const emit = (name: string) => handlers.get(name)?.({}, ctx);
const flush = () => {
	for (let round = 0; round < 2; round += 1) {
		for (const [id, timer] of [...timers]) {
			if (timer.ms !== 250) continue;
			timers.delete(id);
			timer.fn();
		}
	}
	return JSON.parse(fs.readFileSync(path.join(dir, "settings.json"), "utf8"));
};
const change = (id: string) => {
	const callbacks = listeners.get(id);
	assert.ok(callbacks?.length, `listener for ${id}`);
	for (const fn of callbacks) fn();
};
const tick = () => {
	for (const interval of intervals.values()) if (interval.ms === 2000 || interval.ms === 250) interval.fn(); // the settings, then the model
};
try {
	// The extension captures its feed folder at import, after test env and mocks.
	const { default: install } = await import("../omp/simul-feed.ts");
	install({
		on(name, handler) { handlers.set(name, handler); },
		pi: { settings: {
			getGlobalSettings: () => ({ modelRoles: globalRoles }),
			onLayersChange(fn: () => void) { layers.push(fn); settingsReady.resolve(); return () => {}; },
			getModelRole: (role: string) => (values.get("modelRoles") as Record<string, string>)[role],
			getGlobalModelRole: (role: string) => globalRoles[role],
		} },
	});
	emit("session_start");
	await settingsReady.promise;
	let snapshot = flush();
	assert.deepEqual(snapshot.context.thresholds, { warn: 0.1, bad: 0.45 });
	assert.ok(![...listeners.keys()].some(id => id.startsWith("contextIndicators.")));
	console.log("ok   settings: indicator policy uses public session metadata without global indicator listeners");
	assert.deepEqual(snapshot.roles, globalRoles, "roles stay the global layer");
	assert.deepEqual(snapshot.role_overrides, { default: "fixture/fable" }, "only the session's own selector is an override");
	console.log("ok   settings: a --model default goes in role_overrides, not roles");
	assert.equal(snapshot.effort_configured, "auto", "a branch with no thinking_level_change runs the default level");
	values.set("defaultThinkingLevel", "low");
	change("defaultThinkingLevel");
	snapshot = flush();
	assert.equal(snapshot.effort_configured, "low", "a new default level shows at once");
	console.log("ok   settings: effort_configured falls back to defaultThinkingLevel and follows it");

	// Spotlight: off with no Stencil credential and no Tern pane, or when the
	// settings turn it off; may run with a stored `stencil` login.
	const env = { key: process.env.STENCIL_API_KEY, socket: process.env.TERN_PANE_SOCKET };
	delete process.env.STENCIL_API_KEY;
	delete process.env.TERN_PANE_SOCKET;
	try {
		change("models.offline");
		assert.equal(flush().spotlight, false, "no credential and no Tern pane: Spotlight cannot run");
		stored.add("stencil");
		change("models.offline");
		assert.equal(flush().spotlight, true, "a stored stencil login may run it");
		values.set("models.noSpotlight", true);
		change("models.noSpotlight");
		assert.equal(flush().spotlight, false, "models.noSpotlight turns it off");
		values.set("models.noSpotlight", false);
		change("models.noSpotlight");
	} finally {
		stored.clear();
		if (env.key !== undefined) process.env.STENCIL_API_KEY = env.key;
		if (env.socket !== undefined) process.env.TERN_PANE_SOCKET = env.socket;
	}
	console.log("ok   settings: spotlight follows the Stencil credential and omp's Spotlight settings");
	snapshot = flush();

	let before = reads;
	const firstSeq = snapshot.seq;
	tick();
	snapshot = flush();
	assert.equal(reads, before, "an unchanged tick never scans context");
	assert.equal(snapshot.seq, firstSeq, "an unchanged tick writes no feed");
	console.log("ok   settings: stable metadata causes no context scan or feed write");

	usage = { ...usage, thresholds: { warn: 0.2, bad: 0.4 } };
	before = reads;
	tick();
	assert.equal(reads, before, "metadata invalidation does not scan until the coalesced write");
	snapshot = flush();
	assert.equal(reads, before + 1);
	assert.deepEqual(snapshot.context.thresholds, usage.thresholds);
	console.log("ok   settings: a session override refreshes context once without a message or heartbeat");

	before = reads;
	values.set("compaction.idleThresholdTokens", 123456);
	change("compaction.idleThresholdTokens");
	snapshot = flush();
	assert.equal(reads, before, "an idle-only change does not recompute context");
	assert.equal(snapshot.idle_compaction.threshold, 123456);
	assert.equal(typeof snapshot.idle_compaction.changed_at, "number");
	assert.deepEqual(snapshot.context.thresholds, usage.thresholds);
	console.log("ok   settings: idle changes keep their snapshot and changed_at without invalidating context");

	// omp's idle order as omp reads it, and omp's plan for the session's model,
	// once omp's plan functions have loaded: the writer imports them and
	// exposes no promise, so one turn of the event loop lets the imports settle.
	await Bun.sleep(0);
	snapshot = flush();
	const idle = snapshot.idle_compaction;
	assert.deepEqual(idle.order, ["remote", "smolscan", "snapcompact", "shake"], "known ids, once each");
	assert.deepEqual(idle.warm, ["remote"]);
	assert.deepEqual(idle.plan, { timer: ["remote"], cold: ["smolscan", "snapcompact", "shake"], persistent: false, server: true });
	const calls = planCalls;
	usage = { ...usage, thresholds: { warn: 0.11, bad: 0.45 } };
	tick();
	assert.deepEqual(flush().context.thresholds, usage.thresholds, "a write for another reason");
	assert.equal(planCalls, calls, "an unchanged model and order reuse the plan");
	values.set("compaction.idleMethodOrder", ["smolscan", "remote"]);
	change("compaction.idleMethodOrder");
	snapshot = flush();
	assert.deepEqual(snapshot.idle_compaction.plan, { timer: [], cold: ["smolscan"], persistent: false, server: true }, "a cold method first arms no timer");
	values.set("compaction.idleMethodOrder", ["remote", "smolscan", "snapcompact", "shake"]);
	change("compaction.idleMethodOrder");
	ctx.model = { provider: "openai-codex", id: "gpt", contextWindow: 2000000 };
	tick();
	snapshot = flush();
	assert.equal(snapshot.idle_compaction.plan.persistent, true, "a new model gets its own plan");
	ctx.model = { provider: "text", id: "chat", contextWindow: 2000000 };
	tick();
	snapshot = flush();
	assert.deepEqual(snapshot.idle_compaction.plan, { timer: [], cold: ["smolscan", "snapcompact", "shake"], persistent: false, server: false }, "no server compaction: no timer");
	ctx.model = { provider: "fixture", id: "model", contextWindow: 1000000 };
	tick();
	flush();
	console.log("ok   settings: idle_compaction carries omp's order and its plan for the session's model");

	before = reads;
	ctx.model.contextWindow = 2000000;
	usage = { ...usage, contextWindow: 2000000, percent: 23 };
	tick();
	snapshot = flush();
	assert.equal(reads, before + 1);
	assert.equal(snapshot.model, "fixture/model", "extended context keeps the same model ID");
	assert.equal(snapshot.context.window, 2000000);
	assert.equal(snapshot.context.percent, 23);
	assert.deepEqual(snapshot.context.thresholds, usage.thresholds);
	console.log("ok   settings: same-ID window changes refresh usage even when threshold shares stay unchanged");

	before = reads;
	usage = { ...usage, thresholds: { warn: 0.05, bad: 0.225 } };
	assert.equal(layers.length, 1);
	layers[0]();
	tick();
	snapshot = flush();
	assert.equal(reads, before + 1);
	assert.deepEqual(snapshot.context.thresholds, usage.thresholds);
	console.log("ok   settings: session metadata refreshes policy while global settings and roles stay unchanged");

	values.set("modelRoles", { ...globalRoles });
	layers[0]();
	snapshot = flush();
	assert.deepEqual(snapshot.role_overrides, {}, "an override that matches the global layer is gone");
	console.log("ok   settings: a layers rebuild rereads role_overrides");
} finally {
	emit("session_shutdown");
	fs.rmSync(dir, { recursive: true, force: true });
	if (previous === undefined) delete process.env.SIMUL_FEED_DIR;
	else process.env.SIMUL_FEED_DIR = previous;
}
