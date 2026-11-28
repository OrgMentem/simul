// A start on a model (FEED.md §9.1) with synthetic omp objects only. All feed
// writes stay in one temp folder.
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-feed-start-"));
const previous = process.env.SIMUL_FEED_DIR;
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
};
const catalog: Record<string, { provider: string; id: string; pin?: string }> = {
	"fixture/opus": { provider: "fixture", id: "opus" },
	"fixture/sol": { provider: "fixture", id: "sol" },
	"fixture/nokey": { provider: "fixture", id: "nokey" },
	"fixture/fable": { provider: "fixture", id: "fable" },
	"local/custom:latest": { provider: "local", id: "custom:latest" },
	// A literal id that ends like a thinking level.
	"fixture/glm:max": { provider: "fixture", id: "glm:max" },
	"router/sonnet@anthropic": { provider: "router", id: "sonnet", pin: "@anthropic" },
};

function harness(branch: Entry[] = []) {
	const calls: string[] = [];
	const notes: string[] = [];
	const api = {
		on() {},
		pi: { settings: { getModelRole: (role: string) => roles[role] } },
		// omp's setModel records the model under role `default`.
		async setModel(model: { provider: string; id: string; pin?: string }) {
			calls.push(`model ${model.provider}/${model.id}`);
			if (model.id === "nokey") return false;
			branch.push({ type: "model_change", role: "default", model: `${model.provider}/${model.id}${model.pin ?? ""}` });
			// The pinned fixture model cannot run the session's level: omp records a thinking change after the model.
			if (model.pin !== undefined) branch.push({ type: "thinking_level_change" });
			return true;
		},
		setThinkingLevel(level: string) { calls.push(`level ${level}`); },
		appendEntry(customType: string) { branch.push({ type: "custom", customType }); },
	};
	const ctx = {
		models: { resolve: (spec: string) => catalog[spec] },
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
}
