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
let snapshot = { running: [] as Record<string, unknown>[], recent: [] as Record<string, unknown>[], delivery: {} };
const ctx = {
	mode: "tui", agent: { kind: "main" }, cwd: "/fixture",
	isIdle: () => true,
	getAsyncJobSnapshot: () => snapshot,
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
	return { tools: value.tools, jobs: value.jobs === undefined ? undefined : (value.jobs as unknown[]).map(record),
		turn: { working: turn.working as boolean, work, prompt: turn.prompt, started: turn.started_at, hands: (turn.hands as unknown[]).map(record), items: (turn.items as unknown[]).map(record),
			omitted: turn.items_omitted, whole: turn.items_whole }, seq: value.seq, rev: value.rev };
};
const flush = () => {
	// Poll timers and debounced writes can share a cadence. Two rounds let a
	// changed snapshot arm its write without draining the repeating job poll.
	assert.ok([...timers.values()].some(timer => timer.ms === 250), "a timer is pending");
	for (let round = 0; round < 2; round += 1) {
		for (const [id, timer] of [...timers]) {
			if (timer.ms !== 250) continue;
			timers.delete(id);
			timer.callback();
		}
	}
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
	message("user", "Fan out to two agents");
	message("assistant", [{ type: "toolCall", id: "fan-out", name: "bash",
		arguments: { command: "tern send 9 text first; tern send 11 text second" } }], { stopReason: "toolUse" });
	const fanout = flush().turn;
	assert.deepEqual(fanout.hands.map(hand => hand.to), [9, 11]);
	assert.equal(typeof fanout.started, "number");
	assert.ok(fanout.hands.every(hand => typeof hand.at === "number" && hand.at >= Number(fanout.started)));
	message("assistant", [{ type: "text", text: "I handed both tasks off and await their results." }], { stopReason: "stop" });
	assert.deepEqual(flush().turn.hands.map(hand => hand.to), [9, 11]);
	message("user", "New independent work");
	assert.deepEqual(flush().turn.hands, []);
	console.log("ok   writer: fan-out keeps every target, finished turns retain hands, prompts reset them");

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
	assert.equal(value.turn.whole, false);
	assert.equal(value.turn.prompt, undefined);
	assert.equal(value.tools.length, 1);
	console.log("ok   writer: replay without a prompt omits whole counts");

	branch = [{ type: "message", message: { role: "user", content: "Replay" } },
		{ type: "message", message: { role: "assistant", content: [{ type: "thinking" }, call("r", "read")], stopReason: "toolUse" } },
		{ type: "message", message: { role: "toolResult", toolCallId: "r", isError: true } }];
	emit("session_switch");
	assert.deepEqual(flush().turn.work, { kinds: [{ name: "read", n: 1 }], calls: 1, failed: 1, thoughts: 1 });
	assert.deepEqual(warnings, []);
	console.log("ok   writer: replay restores a whole turn");

	message("user", "Show the stream");
	message("assistant", [
		{ type: "text", text: "Checking the caller." },
		{ type: "thinking", thinking: "Before\n**Find the caller**\nThe body." },
		call("stream-read", "read"), call("stream-todo", "todo"), call("stream-ask", "ask"),
		{ type: "thinking", thinking: "First words\n without a heading" }, { type: "thinking" },
	], { stopReason: "toolUse" });
	emit("tool_execution_start", { toolCallId: "stream-read", toolName: "read" });
	emit("tool_execution_end", { toolCallId: "stream-read", toolName: "read", isError: true,
		result: { content: [{ type: "text", text: "prefix" + "界".repeat(605) + "END" }] } });
	value = flush();
	assert.deepEqual(value.turn.items.map(item => item.k), ["text", "think", "call", "think", "think"]);
	assert.equal(value.turn.prompt, "Show the stream");
	assert.equal(value.turn.whole, true);
	assert.equal(value.turn.items[1].title, "Find the caller");
	assert.equal(value.turn.items[3].title, "First words without a heading");
	assert.equal(value.turn.items[4].text, undefined);
	assert.equal(value.turn.items[4].title, "Thinking");
	assert.equal(value.turn.items[2].out, "界".repeat(597) + "END");
	assert.equal(value.turn.items[2].failed, true);
	assert.equal(typeof value.turn.items[2].started, "number");
	assert.equal(typeof value.turn.items[2].ended, "number");
	message("toolResult", [{ type: "text", text: "result fallback" }], { toolCallId: "stream-read" });
	assert.equal(flush().turn.items[2].out, "result fallback");
	console.log("ok   writer: ordered stream, title rules, exclusions, execution times and Unicode output tails");

	message("assistant", Array.from({ length: 65 }, (_, i) => ({ type: "text", text: `${i}` })), { stopReason: "toolUse" });
	value = flush();
	assert.equal(value.turn.items.length, 60);
	assert.equal(value.turn.omitted, 10);
	assert.equal(value.turn.items[0].text, "5");
	message("user", "Reset stream");
	value = flush();
	assert.equal(value.turn.items.length, 0);
	assert.equal(value.turn.omitted, 0);
	console.log("ok   writer: stream cap and new-prompt reset");

	const startTime = Date.now() - 10000;
	snapshot = {
		running: [{ id: "bg_1", type: "bash", status: "running", label: "Tests", intent: "Check tests",
			caption: "Running", command: "npm test", startTime }],
		recent: [{ id: "bg_0", type: "bash", status: "failed", label: "Install", caption: "Failed",
			command: "npm ci", startTime: startTime - 1000, endTime: startTime }],
		delivery: {},
	};
	emit("tool_execution_end", { toolCallId: "missing" });
	value = flush();
	assert.equal(value.jobs?.length, 2);
	assert.deepEqual(value.jobs?.map(job => job.id), ["bg_1", "bg_0"]);
	assert.deepEqual(value.jobs?.[0], { id: "bg_1", kind: "bash", label: "Tests", command: "npm test",
		status: "running", caption: "Running", started: startTime / 1000 });
	assert.equal(value.jobs?.[1].ended, startTime / 1000);
	const unchanged = value.seq;
	value = flush();
	assert.equal(value.seq, unchanged, "unchanged snapshot never rewrites");
	snapshot.running = [];
	snapshot.recent.unshift({ id: "bg_1", type: "bash", status: "completed", label: "Tests",
		startTime, endTime: startTime + 9000, caption: "Passed" });
	value = flush();
	assert.equal(value.jobs?.[0].status, "completed", "poll catches completion without another tool event");
	snapshot.recent = Array.from({ length: 20 }, (_, i) => ({ id: `b${i}`, status: "completed", intent: "Job" }));
	emit("tool_execution_end");
	assert.equal(flush().jobs?.length, 12);
	const jobsMethod = ctx.getAsyncJobSnapshot;
	// Simulate an older omp build without the optional context API.
	delete (ctx as Partial<typeof ctx>).getAsyncJobSnapshot;
	emit("tool_execution_end");
	assert.equal(flush().jobs, undefined);
	ctx.getAsyncJobSnapshot = jobsMethod;
	snapshot = { running: [], recent: [], delivery: {} };
	console.log("ok   writer: jobs mapping, cap, signature-only writes, polling and older omp");

	message("user", "Large stream");
	message("assistant", [
		{ type: "thinking", thinking: "**Heading**" + "界".repeat(1200) },
		...Array.from({ length: 35 }, (_, i) => ({ type: "text", text: `${i}` + "界".repeat(2000) })),
		...Array.from({ length: 20 }, (_, i) => ({ type: "toolCall", id: `large${i}`, name: "bash",
			arguments: { command: "界".repeat(600) } })),
	], { stopReason: "toolUse" });
	for (let i = 0; i < 20; i += 1) emit("tool_execution_end", {
		toolCallId: `large${i}`, result: { content: [{ type: "text", text: "界".repeat(600) }] },
	});
	value = flush();
	assert.ok(fs.statSync(path.join(dir, "fixture.json")).size <= 61440);
	assert.equal(value.turn.work?.calls, 20);
	assert.equal(value.turn.work?.thoughts, 1);
	assert.ok((value.turn.omitted as number) > 0);
	assert.ok(value.turn.items.every(item => item.out === undefined && item.full === undefined
		&& (item.k !== "think" || item.text === undefined)));
	console.log("ok   writer: size shedding removes stream detail before whole-turn work");
	assert.deepEqual(warnings, []);
} finally {
	if (handlers.has("session_shutdown")) emit("session_shutdown");
	fs.rmSync(dir, { recursive: true, force: true });
	if (previous === undefined) delete process.env.TERN_RADAR_FEED_DIR;
	else process.env.TERN_RADAR_FEED_DIR = previous;
}
