// The outline file (Simul's rewind page) and its rewind shortcut, on
// synthetic branches. All writes stay in a disposable temp folder.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-feed-outline-"));
const previous = process.env.SIMUL_FEED_DIR;
process.env.SIMUL_FEED_DIR = dir;
delete process.env.SIMUL_START_MODEL;
delete process.env.SIMUL_START_THINKING;
delete process.env.SIMUL_SPAWN;

type Entry = { type: string; id: string; parentId?: string | null; timestamp?: string; [key: string]: unknown };
let branch: Entry[] = [];
// Every entry added, so a tree move can go back to a branch it left.
const all: Entry[] = [];
let clock = Date.parse("2026-12-15T00:00:00.000Z");
const add = (entry: Omit<Entry, "id" | "parentId" | "timestamp"> & { id?: string }) => {
	const id = entry.id ?? `e${all.length}`;
	clock += 1000;
	const made = { ...entry, id, parentId: branch.at(-1)?.id ?? null, timestamp: new Date(clock).toISOString() };
	branch.push(made);
	all.push(made);
	return id;
};
const user = (content: unknown, id?: string) => add({ type: "message", id, message: { role: "user", content } });
const assistant = (content: unknown[], id?: string) => add({ type: "message", id, message: { role: "assistant", content } });
const text = (value: string) => ({ type: "text", text: value });
const call = (name: string) => ({ type: "toolCall", id: `c${branch.length}`, name, arguments: {} });
const at = (id: string) => Date.parse(branch.find(e => e.id === id)!.timestamp!) / 1000;

const handlers = new Map<string, (event: unknown, ctx: unknown) => unknown>();
const shortcuts = new Map<string, { handler(ctx: unknown): Promise<void> }>();
const timers = new Map<number, { fn: () => void; ms: number }>();
let serial = 0;
const notes: Array<[string, string | undefined]> = [];
let editor = "";
let ompFills = false;
let typedMeanwhile = "";
let idle = true;
let queued = false;
// What happens in omp while a stopped turn winds down (`waitForIdle`).
let meanwhile: (() => void) | undefined;
const calls: string[] = [];
const ctx = {
	mode: "tui", agent: { kind: "main" }, cwd: "/fixture",
	isIdle: () => idle,
	hasPendingMessages: () => queued,
	abort() { calls.push("abort"); },
	async waitForIdle() { calls.push("waitForIdle"); idle = true; meanwhile?.(); meanwhile = undefined; },
	ui: {
		notify(message: string, type?: string) { notes.push([message, type]); },
		getEditorText: () => editor,
		setEditorText(value: string) { editor = value; },
	},
	async navigateTree(id: string) {
		calls.push(`navigate ${id}`);
		const target = all.find(e => e.id === id)!;
		// omp: a user message moves the leaf to its parent; another entry stays the leaf.
		let leaf = (target.message as { role?: string } | undefined)?.role === "user" ? target.parentId : id;
		const trail: Entry[] = [];
		while (leaf) {
			const entry = all.find(e => e.id === leaf)!;
			trail.unshift(entry);
			leaf = entry.parentId;
		}
		branch = trail;
		// omp itself puts a rewound user message in an empty composer.
		const message = target.message as { role?: string; content?: unknown } | undefined;
		if (typedMeanwhile) editor = typedMeanwhile;
		if (ompFills && message?.role === "user" && !editor.trim()) editor = String(message.content).replace(/agent:\/\/(\w+)/g, "$1"); // a link shows by its label
		return { cancelled: false };
	},
	setTimeout(fn: () => void, ms: number) { const id = ++serial; timers.set(id, { fn, ms }); return id; },
	setInterval(_fn: () => void, _ms: number) { return ++serial; },
	clearTimer(id: number) { timers.delete(id); },
	sessionManager: {
		getSessionId: () => "outline", getSessionFile: () => "/fixture/time_outline.jsonl",
		getBranch: () => branch,
		getLeafId: () => branch.at(-1)?.id ?? null,
		getLeafEntry: () => branch.at(-1),
		getEntry: (id: string) => branch.find(e => e.id === id),
	},
};
const flush = () => {
	for (let round = 0; round < 3; round += 1) {
		for (const [id, timer] of [...timers]) {
			if (timer.ms !== 250) continue;
			timers.delete(id);
			timer.fn();
		}
	}
};
const outlinePath = path.join(dir, "outline.outline");
const readOutline = () => JSON.parse(fs.readFileSync(outlinePath, "utf8"));

try {
	// omp loads the extension through the installer's link, in a folder without
	// the files it imports: they are found beside the file the link names.
	const extensions = path.join(dir, "extensions");
	const env = { ...process.env, OMP_EXTENSIONS_DIR: extensions };
	const installed = spawnSync("/bin/sh", [path.join(import.meta.dir, "..", "omp", "install.sh")], { env, encoding: "utf8" });
	assert.equal(installed.status, 0, installed.stderr);
	// The path is known only here, so the import is dynamic.
	const load = spawnSync(process.execPath, ["-e", "process.stdout.write(typeof (await import(process.env.LINK)).default)"],
		{ cwd: dir, env: { ...env, LINK: path.join(extensions, "simul-feed.ts") }, encoding: "utf8" });
	assert.equal(load.stdout, "function", load.stderr);
	console.log("ok   extension: loads through the installer's link from another folder");

	// Import after setting the test folder: the module captures its path at load time.
	const { default: install, outlineOf } = await import("../omp/simul-feed.ts");

	// A turn with tool steps and a final answer; a user message as parts.
	const u1 = user([text("fix the bug"), { type: "image", data: "x" }]);
	assistant([{ type: "thinking", thinking: "hmm" }, text("Looking."), call("read")]);
	assistant([call("edit"), call("write")]);
	add({ type: "message", message: { role: "toolResult", content: "ok" } });
	add({ type: "message", message: { role: "developer", content: "a note" } });
	const a1 = assistant([text("  Fixed it.  "), call("ast_edit")]);
	assistant([{ type: "thinking", thinking: "done" }]);
	// A turn with steps but no text; a user message as a string.
	const u2 = user("run the tests");
	assistant([call("bash")]);
	const a2 = assistant([call("bash"), { type: "text", text: "  \n " }]);
	// A compaction inside a turn, before the rest of its rows.
	const u3 = user("go on");
	const c1 = add({ type: "compaction", summary: "\n\n  ## Goal  \nmore", firstKeptEntryId: u3 });
	const a3 = assistant([text("x".repeat(32100))]);
	let outline = outlineOf(branch, "outline");
	assert.deepEqual(outline, {
		schema: 1, session_id: "outline", leaf: a3, users: 3, earlier: 0,
		rows: [
			{ id: u1, k: "user", text: "fix the bug", at: at(u1) },
			{ id: a1, k: "answer", text: "Fixed it.", steps: 4, edits: 3, tail: 1, tail_edits: 1, at: at(a1) },
			{ id: u2, k: "user", text: "run the tests", at: at(u2) },
			{ id: a2, k: "answer", text: "", steps: 2, edits: 0, tail: 1, at: at(a2) },
			{ id: u3, k: "user", text: "go on", at: at(u3) },
			{ id: c1, k: "compaction", text: "more" },
			{ id: a3, k: "answer", text: `${"x".repeat(31999)}…`, more: true, steps: 0, edits: 0, at: at(a3) },
		],
	});
	console.log("ok   outline: user rows, final answers with steps and edits, a text-less turn, a compaction row, clipping");

	// A compaction splits its turn: the answer row of the part before it,
	// its own row (with the point just before it when that answer does not
	// stand for it), then the rest. One right after an answer has no `before`.
	{
		const saved = branch;
		branch = [];
		const v1 = user("long task");
		const h1 = assistant([text("Half done."), call("read")]);
		const r1 = add({ type: "message", message: { role: "toolResult", content: "ok" } });
		const k1 = add({ type: "compaction", summary: "## Goal\n1. Finish the long task\n2. Other", tokensBefore: 182400 });
		assistant([call("edit")]);
		const h2 = assistant([text("All done.")]);
		add({ type: "model_change", provider: "x", modelId: "y" });
		assistant([]); // an aborted turn's empty reply
		const k2 = add({ type: "compaction", summary: "plain first line" });
		// A second one with no message between: the band above stands for the point before it.
		add({ type: "model_change", provider: "x", modelId: "z" });
		const k3 = add({ type: "compaction", summary: "again" });
		const split = outlineOf(branch, "outline").rows;
		assert.deepEqual(split, [
			{ id: v1, k: "user", text: "long task", at: at(v1) },
			{ id: h1, k: "answer", text: "Half done.", steps: 1, edits: 0, tail: 1, at: at(h1) },
			{ id: k1, k: "compaction", text: "Finish the long task", before: r1, tokens: 182400 },
			{ id: h2, k: "answer", text: "All done.", steps: 1, edits: 1, at: at(h2) },
			{ id: k2, k: "compaction", text: "plain first line" },
			{ id: k3, k: "compaction", text: "again" },
		]);
		branch = saved;
	}
	console.log("ok   outline: a compaction splits its turn; the point before it unless an answer row stands for it");

	// Entries before the first user message form a turn with no user row; a turn with neither text nor steps gives no answer.
	const lead = [
		{ type: "compaction", id: "c0", summary: "old summary" },
		{ type: "message", id: "a0", message: { role: "assistant", content: [text("hello")] } },
		{ type: "message", id: "u9", message: { role: "user", content: "x".repeat(32100) } },
		{ type: "message", id: "a9", message: { role: "assistant", content: [text("y".repeat(20000))] } },
		{ type: "message", id: "t9", message: { role: "assistant", content: [{ type: "thinking", thinking: "…" }] } },
	];
	outline = outlineOf(lead, "outline");
	assert.deepEqual(outline.rows, [
		{ id: "c0", k: "compaction", text: "old summary" },
		{ id: "a0", k: "answer", text: "hello", steps: 0, edits: 0, at: null },
		{ id: "u9", k: "user", text: `${"x".repeat(31999)}…`, at: null },
		{ id: "a9", k: "answer", text: "y".repeat(20000), steps: 0, edits: 0, at: null },
	]);
	console.log("ok   outline: a turn before the first user message; a long answer whole; a user text clipped at 32000");

	// Messages edit nothing; a failed call may have landed, and a call of the
	// newest reply without a result still runs.
	{
		const saved = branch;
		branch = [];
		const made = (name: string, id: string, path: string) => ({ type: "toolCall", id, name, arguments: { path } });
		const result = (toolCallId: string, isError: boolean) => add({ type: "message", message: { role: "toolResult", toolCallId, isError, content: "" } });
		user("one");
		assistant([made("write", "m1", "agent://FixA"), made("write", "m2", "proc://bash-1/kill"), made("write", "m3", "a.luau")]);
		result("m1", false); result("m2", false); result("m3", true);
		const n1 = assistant([text("Nothing changed.")]);
		user("two");
		assistant([made("edit", "p1", "a.luau"), made("write", "p2", "b.luau")]);
		result("p1", true); result("p2", false);
		const n2 = assistant([text("Partly.")]);
		user("three");
		const n3 = assistant([made("edit", "r1", "c.luau")]);
		const rows = outlineOf(branch, "outline").rows.filter(row => row.k === "answer");
		assert.deepEqual(rows, [
			{ id: n1, k: "answer", text: "Nothing changed.", steps: 3, edits: 1, unsure: true, at: at(n1) },
			{ id: n2, k: "answer", text: "Partly.", steps: 2, edits: 2, unsure: true, at: at(n2) },
			{ id: n3, k: "answer", text: "", steps: 1, edits: 1, unsure: true, tail: 1, tail_edits: 1, tail_unsure: true, at: at(n3) },
		]);
		branch = saved;
	}
	console.log("ok   outline: messages are no edits, and a call that may have changed nothing is marked");

	// The newest 60 turns with a user row; `earlier` counts the dropped user messages.
	const long: Entry[] = [{ type: "message", id: "a-lead", message: { role: "assistant", content: [text("lead")] } }];
	for (let i = 0; i < 70; i += 1) {
		long.push({ type: "message", id: `u${i}`, message: { role: "user", content: `ask ${i}` } });
		long.push({ type: "message", id: `a${i}`, message: { role: "assistant", content: [text(`answer ${i}`)] } });
	}
	outline = outlineOf(long, "outline");
	assert.equal(outline.users, 70);
	assert.equal(outline.earlier, 10);
	assert.equal(outline.rows.length, 120);
	assert.equal(outline.rows[0].id, "u10");
	assert.equal(outline.leaf, "a69");
	// Over 524288 bytes: the oldest kept turns go until the file fits.
	const big: Entry[] = [];
	for (let i = 0; i < 60; i += 1) {
		big.push({ type: "message", id: `u${i}`, message: { role: "user", content: "é".repeat(4000) } });
		big.push({ type: "message", id: `a${i}`, message: { role: "assistant", content: [text("a".repeat(6000))] } });
	}
	outline = outlineOf(big, "outline");
	const bytes = Buffer.byteLength(JSON.stringify({ ...outline, at: 1765756800.123 }));
	assert.ok(bytes <= 524288, `${bytes} bytes`);
	// The newest turn always fits, at the clip in the worst case (3-byte code points).
	const huge: Entry[] = [
		{ type: "message", id: "uh", message: { role: "user", content: "中".repeat(40000) } },
		{ type: "message", id: "ah", message: { role: "assistant", content: [text("中".repeat(40000))] } },
	];
	assert.equal(outlineOf(huge, "outline").rows.length, 2);
	assert.ok(outline.earlier > 0 && outline.rows.length === (60 - outline.earlier) * 2);
	assert.equal(outline.rows[0].id, `u${outline.earlier}`);
	console.log("ok   outline: the 60-turn cap and the byte cap move the first row on and count `earlier`");

	// A message another agent or omp wrote is no message of yours: its row
	// names the sender and holds the words without the transport.
	const envelope = (title: string) => `[simul_message id: m1; from: 7; title: ${title}; reply: no; re: -]\n<simul-message from-pane="7" kind="report">\nThe result of the agent in pane 7, not from the user.\n\nAll done.\n</simul-message>`;
	const sent = (id: string, content: string, extra: Record<string, unknown>) => ({ type: "message", id, message: { role: "user", content, ...extra } });
	const others = outlineOf([
		sent("m0", "start", { attribution: "user" }),
		sent("m1", envelope("LEAD: x"), { attribution: "agent" }),
		sent("m2", envelope(""), { attribution: "user", steering: true }),
		sent("m3", "no envelope", { attribution: "agent" }),
		sent("m4", "go on", { synthetic: true }),
	], "outline");
	assert.equal(others.users, 1);
	assert.deepEqual(others.rows.map(row => [row.id, (row as { from?: string }).from, row.text]), [
		["m0", undefined, "start"],
		["m1", "LEAD: x", "All done."],
		["m2", "Pane 7", "All done."],
		["m3", "Agent", "no envelope"],
		["m4", "omp", "go on"],
	]);
	console.log("ok   outline: another sender's message names it, without the transport, and is not counted as yours");

	// The writer: beside the feed file, debounced, skipped when unchanged.
	branch = [];
	user("first");
	assistant([text("one")]);
	install({
		on(name: string, handler: (event: unknown, ctx: unknown) => unknown) { handlers.set(name, handler); },
		registerShortcut(name: string, options: { handler(ctx: unknown): Promise<void> }) { shortcuts.set(name, options); },
	});
	handlers.get("session_start")!({}, ctx);
	flush();
	assert.ok(fs.existsSync(path.join(dir, "outline.json")));
	let file = readOutline();
	assert.equal(file.leaf, branch.at(-1)!.id);
	assert.equal(typeof file.at, "number");
	assert.equal((fs.statSync(outlinePath).mode & 0o777), 0o600);
	const written = fs.statSync(outlinePath).mtimeMs;
	fs.utimesSync(outlinePath, 0, 0);
	handlers.get("agent_end")!({}, ctx);
	flush();
	assert.equal(fs.statSync(outlinePath).mtimeMs, 0, "an unchanged outline is not written again");
	assert.ok(written > 0);
	const u = user("second");
	handlers.get("message_end")!({ message: branch.at(-1)!.message }, ctx);
	assert.equal(readOutline().leaf, file.leaf, "the write waits for the debounce");
	flush();
	file = readOutline();
	assert.equal(file.leaf, u);
	assert.equal(file.users, 2);
	console.log("ok   writer: atomic 0600 file beside the feed file, debounced, skipped when unchanged");

	// A rewind can end where the outline already says: to the last reply with text, while only tool calls
	// followed it. The outline is written again, so its `at` tells the history reader the move is newer.
	assistant([call("bash")]);
	handlers.get("message_end")!({ message: branch.at(-1)!.message }, ctx);
	flush();
	const left = branch.at(-1)!.id;
	branch = branch.slice(0, -1);
	fs.writeFileSync(outlinePath, JSON.stringify({ ...file, at: 0 }));
	handlers.get("session_tree")!({ oldLeafId: left, newLeafId: u }, ctx);
	flush();
	file = readOutline();
	assert.equal(file.leaf, u);
	assert.ok(file.at > 0, "written again, with a new time");
	console.log("ok   writer: a tree move writes the outline also when it says the same");

	// The shortcut: reads and removes the window's request, answers beside the feed file.
	const shortcut = shortcuts.get("alt+z")!;
	const requestPath = path.join(dir, "outline.rewind");
	const answerPath = path.join(dir, "outline.rewound");
	const ask = async (fields: Record<string, unknown>) => {
		fs.writeFileSync(requestPath, JSON.stringify({ nonce: `n${++serial}`, at: Date.now() / 1000, ...fields }));
		await shortcut.handler(ctx);
		assert.ok(!fs.existsSync(requestPath), "the request is taken");
		const answer = JSON.parse(fs.readFileSync(answerPath, "utf8"));
		assert.equal(answer.nonce, `n${serial}`);
		return answer;
	};
	let answer = await ask({ target: "nope" });
	assert.deepEqual([answer.ok, answer.why], [false, "that point is not on this branch"]);
	fs.writeFileSync(requestPath, JSON.stringify({ nonce: "old", at: Date.now() / 1000 - 60, target: u }));
	fs.rmSync(answerPath);
	await shortcut.handler(ctx);
	assert.ok(!fs.existsSync(answerPath) && calls.length === 0, "a stale request does nothing");
	const two = assistant([text("two")]);
	answer = await ask({ target: u, last: "e0" });
	assert.deepEqual([answer.ok, answer.why, calls.length], [false, "the session moved on since the card read it", 0], "a message the card did not show stops it");
	queued = true;
	answer = await ask({ target: u, last: u });
	assert.deepEqual([answer.ok, answer.why, calls.length], [false, "omp holds queued messages: let them go first", 0], "omp's queue stops it");
	queued = false;
	idle = false;
	meanwhile = () => { queued = true; };
	answer = await ask({ target: u, last: u });
	assert.deepEqual([answer.ok, answer.why, calls], [false, "omp holds queued messages: let them go first", ["abort", "waitForIdle"]], "a prompt queued while the turn stops stops it");
	queued = false;
	calls.length = 0;
	idle = false;
	editor = "";
	answer = await ask({ target: u, last: u });
	assert.deepEqual(calls, ["abort", "waitForIdle", `navigate ${u}`]);
	assert.deepEqual([answer.ok, answer.gave, answer.attached, answer.kept, answer.leaf], [true, "second", false, undefined, branch.at(-1)!.id]);
	assert.equal(editor, "second", "an empty composer gets the message");
	file = readOutline();
	assert.equal(file.leaf, branch.at(-1)!.id, "written at once, no debounce");
	assert.equal(file.users, 1);
	console.log("ok   shortcut: request taken, branch check, stale request ignored, abort before the move, composer text, outline at once");

	// Undo returns to the leaf the rewind left, and takes the message out of the composer.
	const made = answer.nonce;
	answer = await ask({ undo: true, of: "another" });
	assert.deepEqual([answer.ok, answer.why], [false, "the session moved on since the rewind"], "only the rewind its row stands for");
	answer = await ask({ undo: true, of: made });
	assert.deepEqual([answer.ok, answer.undo], [true, true]);
	assert.equal(calls.at(-1), `navigate ${two}`);
	assert.equal(branch.at(-1)!.id, two);
	assert.equal(editor, "", "the given-back message leaves the composer");
	answer = await ask({ undo: true, of: made });
	assert.deepEqual([answer.ok, answer.why], [false, "the session moved on since the rewind"], "one undo per rewind");
	console.log("ok   shortcut: Undo returns to the old leaf once, for its own rewind, and clears the given-back message");

	// A second rewind replaces the first one's untouched message in the composer.
	answer = await ask({ target: u });
	assert.equal(editor, "second");
	answer = await ask({ target: branch[0].id });
	assert.deepEqual([answer.ok, answer.gave, answer.kept], [true, "first", undefined]);
	assert.equal(editor, "first", "the first rewind's message made room");
	editor = "";
	console.log("ok   shortcut: a second rewind replaces the first one's untouched message");
	// A draft typed in the pane stays; the message comes back in the answer for the card.
	const u4 = user("third");
	assistant([text("three")]);
	editor = "my draft";
	answer = await ask({ target: u4 });
	assert.deepEqual([answer.ok, answer.gave, answer.kept], [true, "third", true]);
	assert.equal(editor, "my draft", "the pane's draft stays");
	console.log("ok   shortcut: a draft in omp's composer stays, the answer carries the message for the card");

	editor = "";
	answer = await ask({ target: user([text("look"), { type: "image", data: "", mimeType: "image/png" }]) });
	assert.deepEqual([answer.ok, answer.gave, answer.attached], [true, "look", true]);
	console.log("ok   shortcut: a message with an image says so in the answer");

	// A rewind to another sender's message gives the composer nothing, also
	// where omp itself put the message there.
	editor = "";
	ompFills = true;
	const report = add({ type: "message", message: { role: "user", content: envelope("W"), attribution: "agent" } });
	assistant([text("noted")]);
	answer = await ask({ target: report, last: report });
	assert.deepEqual([answer.ok, answer.gave, answer.kept, editor], [true, undefined, undefined, ""]);
	ompFills = false;
	console.log("ok   shortcut: a rewind to another sender's message leaves the composer empty");

	const linked = add({ type: "message", message: { role: "user", content: envelope("W").replace("All done.", "All done, see agent://Worker."), attribution: "agent" } });
	ompFills = true;
	await ask({ target: linked, last: linked });
	ompFills = false;
	assert.equal(editor, "", "also when omp shows a link in it by its label");

	// What you type while omp redraws stays: only the message's own text goes.
	const late = add({ type: "message", message: { role: "user", content: envelope("V"), attribution: "agent" } });
	typedMeanwhile = "typed while omp redraws";
	await ask({ target: late, last: late });
	assert.equal(editor, "typed while omp redraws");
	typedMeanwhile = "";
	editor = "";
	console.log("ok   shortcut: text typed during the rewind stays in the composer");

	// What history.ts writes for Simul lies in a folder of the session's own.
	const history = path.join(dir, "history", "outline");
	const orphan = path.join(dir, "history", "gone");
	for (const folder of [history, orphan]) {
		fs.mkdirSync(folder, { recursive: true });
		fs.writeFileSync(path.join(folder, "index.json"), "{}");
	}
	// A fresh request mark inside an existing .requests directory does not
	// advance the inbox directory's timestamp. Only the old files can go.
	const inbox = path.join(dir, "inbox", "gone");
	const marks = path.join(inbox, ".requests");
	fs.mkdirSync(marks, { recursive: true });
	const stale = [path.join(inbox, "old.json"), path.join(marks, "old.sender")];
	for (const file of stale) {
		fs.writeFileSync(file, "");
		fs.utimesSync(file, 0, 0);
	}
	fs.utimesSync(inbox, 0, 0);
	const fresh = path.join(marks, "new.sender");
	fs.writeFileSync(fresh, "");
	for (const [id, timer] of [...timers]) {
		if (timer.ms !== 5000) continue;
		timers.delete(id);
		timer.fn();
	}
	// The sweep is not awaited: its file calls take a few turns of the loop.
	for (let i = 0; i < 1000 && fs.existsSync(orphan); i += 1) await fs.promises.stat(dir);
	assert.ok(!fs.existsSync(orphan), "a sweep removes the history of a session with no feed file");
	assert.ok(fs.existsSync(history));
	console.log("ok   writer: a sweep removes a history folder that has no feed file");
	for (let i = 0; i < 1000 && stale.some(file => fs.existsSync(file)); i++) await fs.promises.stat(dir);
	assert.ok(stale.every(file => !fs.existsSync(file)), "the sweep removes expired messages and marks");
	assert.ok(fs.existsSync(fresh), "a new request mark survives a sweep of its old inbox");

	handlers.get("session_shutdown")!({}, ctx);
	assert.ok(!fs.existsSync(outlinePath), "the outline goes with the feed file");
	assert.ok(!fs.existsSync(history), "and so does its history folder");
	console.log("ok   writer: shutdown removes the outline and the history folder with the feed file");
} finally {
	fs.rmSync(dir, { recursive: true, force: true });
	if (previous === undefined) delete process.env.SIMUL_FEED_DIR;
	else process.env.SIMUL_FEED_DIR = previous;
}
