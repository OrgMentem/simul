// Synthetic extension events only. All writes stay in a disposable temp folder.
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "radar-feed-test-"));
const previous = process.env.TERN_RADAR_FEED_DIR;
process.env.TERN_RADAR_FEED_DIR = dir;
const handlers = new Map<string, (event: unknown, context: typeof ctx) => unknown>();
const timers = new Map<number, { callback: () => void; ms: number }>();
type Entry = { type: string; id?: string; timestamp?: string; message?: Record<string, unknown> };
let serial = 0;
let branch: Entry[] = [];
const ctx = {
	mode: "tui", agent: { kind: "main" }, cwd: "/fixture",
	isIdle: () => true,
	setTimeout(callback: () => void, ms: number) {
		const id = ++serial;
		timers.set(id, { callback, ms });
		return id;
	},
	setInterval: () => ++serial,
	clearTimer(id: number) { timers.delete(id); },
	sessionManager: {
		getSessionId: () => "fixture",
		getSessionFile: () => "/fixture/time_fixture.jsonl",
		getBranch: () => branch,
		getLeafEntry: () => branch.at(-1),
		getEntry: (id: string) => branch.find(entry => entry.id === id),
	},
};
const emit = (name: string, event: Record<string, unknown> = {}) => {
	const handler = handlers.get(name);
	assert.ok(handler, name);
	handler(event, ctx);
};
const message = (role: string, content: unknown, extra: Record<string, unknown> = {}) => {
	const msg = { role, content, timestamp: Date.now() + branch.length, ...extra };
	branch.push({ type: "message", id: `m${branch.length}`, timestamp: new Date().toISOString(), message: msg });
	emit("message_end", { message: msg });
};
const record = (value: unknown): Record<string, unknown> => {
	assert.ok(value !== null && typeof value === "object" && !Array.isArray(value));
	return value as Record<string, unknown>;
};
const document = (raw: string) => {
	const value = record(JSON.parse(raw));
	const turn = record(value.turn);
	assert.equal(typeof turn.working, "boolean");
	assert.ok(Array.isArray(value.tools));
	let work;
	if (turn.work !== undefined) {
		const tally = record(turn.work);
		assert.ok(Array.isArray(tally.kinds));
		const kinds = tally.kinds.map(item => {
			const kind = record(item);
			assert.equal(typeof kind.name, "string");
			assert.equal(typeof kind.n, "number");
			return { name: kind.name as string, n: kind.n as number };
		});
		for (const key of ["calls", "failed", "thoughts"]) assert.equal(typeof tally[key], "number");
		work = { kinds, calls: tally.calls as number, failed: tally.failed as number, thoughts: tally.thoughts as number };
	}
	return { tools: value.tools, turn: { working: turn.working as boolean, work } };
};
const flush = () => {
	const pending = [...timers].find(([, timer]) => timer.ms === 250);
	assert.ok(pending, "a write is pending");
	timers.delete(pending[0]);
	pending[1].callback();
	return document(fs.readFileSync(path.join(dir, "fixture.json"), "utf8"));
};
const call = (id: string, name: string) => ({ type: "toolCall", id, name, arguments: { path: "a.ts" } });

try {
	// Import after setting the test folder: the module captures its path at load time.
	const { default: install } = await import("../omp/tern-radar-feed.ts");
	const warnings: unknown[] = [];
	install({ on(name, handler) { handlers.set(name, handler); }, logger: { warn: (...args) => { warnings.push(args); } } });
	emit("session_start");
	assert.equal(flush().turn.work, undefined);
	console.log("ok   writer: no whole tally before a prompt");

	message("user", "Count this turn");
	message("assistant", [
		{ type: "thinking" }, call("first", "bash"),
		...Array.from({ length: 12 }, (_, i) => call(`read${i}`, "read")),
		call("todo", "todo"), call("ask", "ask"), { type: "thinking" },
	], { stopReason: "toolUse" });
	emit("tool_execution_end", { toolCallId: "first", isError: true });
	message("toolResult", [], { toolCallId: "first", isError: true });
	message("toolResult", [], { toolCallId: "first", isError: true });
	message("toolResult", [], { toolCallId: "todo", toolName: "todo", isError: true });
	let value = flush();
	assert.equal(value.tools.length, 8);
	assert.deepEqual(value.turn.work, {
		kinds: [{ name: "bash", n: 1 }, { name: "read", n: 12 }], calls: 13, failed: 1, thoughts: 2,
	});
	console.log("ok   writer: full counts, first-call order, thinking, excluded tools and deduplicated failures");

	message("assistant", [{ type: "thinking" }, { type: "text", text: "Done" }], { stopReason: "stop" });
	value = flush();
	assert.equal(value.turn.working, false);
	assert.equal(value.turn.work.thoughts, 3);
	assert.equal(value.turn.work.calls, 13);
	console.log("ok   writer: finished turn retains its tally");

	message("user", "Next turn");
	value = flush();
	assert.deepEqual(value.turn.work, { kinds: [], calls: 0, failed: 0, thoughts: 0 });
	message("assistant", [call("first", "edit")], { stopReason: "toolUse" });
	emit("tool_execution_end", { toolCallId: "first", isError: true });
	value = flush();
	assert.equal(value.turn.work.failed, 1);
	assert.equal(value.turn.work.kinds[0].name, "edit");
	console.log("ok   writer: prompt resets counts and failure ids");

	message("user", "Many kinds");
	message("assistant", Array.from({ length: 32 }, (_, i) => call(`k${i}`, `tool${i}`)), { stopReason: "toolUse" });
	assert.equal(flush().turn.work.kinds.length, 32);
	message("assistant", [call("overflow", "tool32")], { stopReason: "toolUse" });
	assert.equal(flush().turn.work, undefined);
	console.log("ok   writer: kind overflow never claims a whole tally");

	message("user", "Nameless call");
	message("assistant", [call("blank", "   ")], { stopReason: "toolUse" });
	assert.equal(flush().turn.work, undefined);
	console.log("ok   writer: a call with an empty name drops the tally, not the payload");

	branch = [{ type: "message", message: { role: "user", content: "Outside replay" } },
		...Array.from({ length: 4000 }, () => ({ type: "custom" })),
		{ type: "message", message: { role: "assistant", content: [call("partial", "read")], stopReason: "toolUse" } }];
	emit("session_switch");
	value = flush();
	assert.equal(value.turn.work, undefined);
	assert.equal(value.tools.length, 1);
	console.log("ok   writer: replay without a prompt omits whole counts");

	branch = [{ type: "message", message: { role: "user", content: "Replay" } },
		{ type: "message", message: { role: "assistant", content: [{ type: "thinking" }, call("r", "read")], stopReason: "toolUse" } },
		{ type: "message", message: { role: "toolResult", toolCallId: "r", isError: true } }];
	emit("session_switch");
	assert.deepEqual(flush().turn.work, { kinds: [{ name: "read", n: 1 }], calls: 1, failed: 1, thoughts: 1 });
	assert.deepEqual(warnings, []);
	console.log("ok   writer: replay restores a whole turn");
} finally {
	if (handlers.has("session_shutdown")) emit("session_shutdown");
	fs.rmSync(dir, { recursive: true, force: true });
	if (previous === undefined) delete process.env.TERN_RADAR_FEED_DIR;
	else process.env.TERN_RADAR_FEED_DIR = previous;
}
