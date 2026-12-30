// The history reader (omp/history.ts) on synthetic session files. All writes
// stay in a disposable temp folder.
import { Database } from "bun:sqlite";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-history-"));
const script = path.join(import.meta.dir, "..", "omp", "history.ts");
let clock = Date.parse("2026-01-01T00:00:00.000Z");
let files = 0;

type Entry = { type: string; id: string; parentId: string | null; timestamp: string; [key: string]: unknown };

// A session file as omp writes one: a title slot, a header, then one entry a line.
class Session {
	readonly file: string;
	readonly out: string;
	entries: Entry[] = [];
	leaf: string | null = null;
	#serial = 0;
	constructor(name = `s${files++}`) {
		this.file = path.join(root, `${name}.jsonl`);
		this.out = path.join(root, `${name}.out`);
		fs.writeFileSync(this.file, this.head());
	}
	head(): string {
		return `${JSON.stringify({ type: "title", v: 1, title: "t", pad: " ".repeat(40) })}\n`
			+ `${JSON.stringify({ type: "session", version: 3, id: "sess-1", timestamp: new Date(clock).toISOString(), cwd: "/fixture" })}\n`;
	}
	// `extra`: the keys after the envelope. `parent` puts it elsewhere than the leaf.
	entry(type: string, extra: Record<string, unknown>, parent: string | null = this.leaf): Entry {
		clock += 1000;
		return { type, id: `e${this.#serial++}`, parentId: parent, timestamp: new Date(clock).toISOString(), runtime: { version: "19.8.14" }, ...extra };
	}
	add(entry: Entry): string {
		this.entries.push(entry);
		fs.appendFileSync(this.file, `${JSON.stringify(entry)}\n`);
		if (entry.activeLeafId === undefined) this.leaf = entry.id;
		return entry.id;
	}
	message(message: Record<string, unknown>, parent?: string | null, more: Record<string, unknown> = {}): string {
		return this.add(this.entry("message", { message: { ...message, timestamp: clock }, ...more }, parent));
	}
	user(content: unknown, extra: Record<string, unknown> = {}, parent?: string | null): string {
		return this.message({ role: "user", content, attribution: "user", ...extra }, parent);
	}
	assistant(content: unknown[], stopReason = "stop", extra: Record<string, unknown> = {}): string {
		return this.message({ role: "assistant", content, stopReason, ...extra });
	}
	result(toolCallId: string, extra: Record<string, unknown> = {}): string {
		return this.message({ role: "toolResult", toolCallId, toolName: "bash", content: [text("out")], details: {}, isError: false, ...extra });
	}
	compaction(summary: string, extra: Record<string, unknown> = {}): string {
		return this.add(this.entry("compaction", { summary, shortSummary: "s", firstKeptEntryId: "e0", tokensBefore: 5000, ...extra }));
	}
	// The whole file again from `entries`: a temp file and a rename, as omp does.
	replace(): void {
		const temp = `${this.file}.tmp`;
		fs.writeFileSync(temp, this.head() + this.entries.map(entry => `${JSON.stringify(entry)}\n`).join(""));
		fs.renameSync(temp, this.file);
	}
}

const text = (value: string) => ({ type: "text", text: value });
const thinking = (value = "hm") => ({ type: "thinking", thinking: value });
const call = (id: string, name: string, args: Record<string, unknown> = {}) => ({ type: "toolCall", id, name, arguments: args });
const envelope = (id: string, body: string) =>
	`[simul_message id: ${id}; from: 7; title: LEAD; reply: yes; re: -]\n<simul-message from-pane="7" kind="request">\n`
	+ `A request from the agent in pane 7, not from the user.\n\n${body}\n</simul-message>\nAnswer with simul_message(to="7", reply_to="${id}", text=...).`;

// The files the script writes, as far as the tests read them.
type Unit = {
	k: string; n: number; id: string; at?: number; text?: string; who?: string; from?: string; to?: string | false; images?: number; more?: number;
	items?: { q: string; a: string[] }[]; timed_out?: boolean; cancelled?: boolean; calls?: number; thoughts?: number; failed?: number;
	kinds?: unknown[]; took?: number; revision?: string; steps?: number; edits?: number; full?: boolean; method?: string; tokens?: number; after?: number;
};
type Page = { id: string; first: number; last: number; bytes: number };
type Turn = {
	n: number; id: string | null; at: number; who: string; from?: string; msg?: string; to?: string | false; head: string; said?: string;
	steps: number; edits: number; unsure?: boolean; ended?: string; answers?: number; compactions?: number; joined?: number; page: string;
};
type Index = { schema: number; session: string; leaf: string | null; last: string; skip?: number; turns: Turn[]; pages: Page[] };
// The items of a run of steps, as far as the tests compare them.
type Item = { k: string; id?: string; name?: string; title?: string; text?: string; target?: string; more?: string[]; halt?: string; full?: string; out?: string; failed?: boolean; agents?: number; started?: number; ended?: number; bg?: string; job_end?: number };

function run(session: Session, ...args: string[]) {
	return spawnSync(process.execPath, [script, session.file, session.out, ...args], { encoding: "utf8" });
}
function json<T>(session: Session, name: string): T {
	return JSON.parse(fs.readFileSync(path.join(session.out, name), "utf8"));
}
function read(session: Session, ...args: string[]) {
	const got = run(session, ...args);
	assert.equal(got.status, 0, got.stderr);
	const index = json<Index>(session, "index.json");
	const units = index.pages.flatMap(page => json<Unit[]>(session, `p-${page.id}.json`));
	return { index, units };
}
const said = (units: Unit[]) => units.filter(unit => unit.k === "text" || unit.k === "prompt").map(unit => unit.text);
const pageFiles = (session: Session) => fs.readdirSync(session.out).filter(name => name.startsWith("p-")).sort();

// A run that goes on while the test does, and its exit status.
function start(session: Session, ...args: string[]) {
	const child = spawn(process.execPath, [script, session.file, session.out, ...args]);
	const { promise, resolve } = Promise.withResolvers<number | null>();
	child.on("close", resolve);
	return { child, closed: promise };
}
// Opens a FIFO to write: resolves once the run reads it, and fails if the run ends first.
function reached(fifo: string, closed: Promise<number | null>) {
	return Promise.race([fs.promises.open(fifo, "w"), closed.then(status => assert.fail(`the run ended with ${status}`))]);
}
const contents = (dir: string) => fs.readdirSync(dir).sort().map(name => [name, fs.readFileSync(path.join(dir, name), "utf8")]);

function outline(session: Session, leaf: string | null, rows: unknown[] = [], at = (clock + 500) / 1000): string {
	const file = `${session.file}.outline`;
	fs.writeFileSync(file, JSON.stringify({ schema: 1, session_id: "sess-1", leaf, users: 0, earlier: 0, rows, at }));
	return file;
}

const tests: Array<[string, () => void | Promise<void>]> = [];
const test = (name: string, body: () => void | Promise<void>) => tests.push([name, body]);

test("turns, units and the index of a plain session", () => {
	const s = new Session();
	const u1 = s.user("fix   the\nbug");
	const a1 = s.assistant([thinking(), text("Looking."), call("c1", "Read", { path: "a.ts" }), call("c2", "todo")], "toolUse");
	s.result("c1", { isError: true });
	s.result("c2", { toolName: "todo" });
	s.assistant([thinking(), call("c3", "edit", { input: "[b.ts#AB12]" })], "toolUse");
	const lastResult = s.result("c3");
	s.assistant([text("Fixed.")]);
	s.user("again");
	s.assistant([], "error", { errorMessage: "boom" });
	const { index, units } = read(s);
	assert.equal(index.schema, 2);
	assert.equal(index.session, "sess-1");
	assert.equal(index.leaf, s.leaf);
	assert.deepEqual(index.turns.map(t => [t.n, t.id, t.who, t.head, t.steps, t.edits, t.ended]), [
		[1, u1, "you", "fix the bug", 3, 1, undefined],
		[2, s.entries.at(-2)!.id, "you", "again", 0, 0, "error"],
	]);
	assert.equal(index.turns[0].at, Date.parse(s.entries[0].timestamp) / 1000);
	assert.ok(!units.some(u => u.k === "prompt" && u.full), "only replies are read in full");
	assert.deepEqual(index.pages.map(p => [p.first, p.last]), [[1, 2]]);
	assert.equal(index.turns[1].page, index.pages[0].id);
	assert.equal(index.pages[0].bytes, fs.statSync(path.join(s.out, `p-${index.pages[0].id}.json`)).size);
	assert.deepEqual(units.map(u => u.k), ["prompt", "work", "text", "work", "text", "prompt"]);
	assert.deepEqual(units[0], { k: "prompt", n: 1, id: u1, at: index.turns[0].at, who: "you", text: "fix   the\nbug" });
	// Narration between calls is not read in full; the reply that ends the turn is.
	assert.deepEqual(units[2], { k: "text", n: 1, id: `${a1}.1`, text: "Looking." });
	assert.equal(units[4].full, true);
	// The thought before the text is one run; the calls after it and the next message's merge.
	assert.deepEqual(units[1], { k: "work", n: 1, id: `${a1}.0`, calls: 0, thoughts: 1, failed: 0, kinds: [] });
	assert.deepEqual(units[3], { k: "work", n: 1, id: `${a1}.2`, calls: 2, thoughts: 1, failed: 1, kinds: [["Read", 1], ["edit", 1]], took: 2, revision: lastResult });
	assert.equal(index.last, s.entries.at(-2)!.id);
	assert.equal(new Set(units.map(u => u.id)).size, units.length, "unit ids are unique");
	assert.equal(fs.statSync(s.out).mode & 0o777, 0o700);
	for (const name of fs.readdirSync(s.out)) assert.equal(fs.statSync(path.join(s.out, name)).mode & 0o777, 0o600, name);
	assert.ok(!fs.readFileSync(path.join(s.out, "state.json"), "utf8").includes("Looking."), "the state holds no text");

	// The whole of the run of steps, as the feed's items are.
	assert.deepEqual(items(s, `${a1}.2`).map(i => [i.k, i.name, i.target, i.out, i.failed]), [
		["call", "Read", "a.ts", "out", true], ["think", undefined, undefined, undefined, undefined], ["call", "edit", "b.ts", "out", undefined],
	]);
	assert.equal(fs.statSync(path.join(s.out, `u-${a1}.2.json`)).mode & 0o777, 0o600);
});

test("a unit's file follows its unit: written again when it grew, deleted after it left the pages", () => {
	const s = new Session();
	const u1 = s.user("one");
	const a1 = s.assistant([call("c1", "read", { path: "a.ts" })], "toolUse");
	read(s);
	const unit = `u-${a1}.0.json`;
	const calls = () => json<{ items: Item[] }>(s, unit).items.map(i => [i.name, i.out, i.failed]);
	items(s, `${a1}.0`);
	assert.deepEqual(calls(), [["read", undefined, undefined]]);
	assert.equal(json<{ revision: string }>(s, unit).revision, "");
	s.result("c1", { isError: true });
	s.assistant([call("c2", "bash", { command: "ls" })], "toolUse");
	read(s);
	assert.deepEqual(calls(), [["read", "out", true], ["bash", undefined, undefined]]);
	// The branch leaves the unit: the index before this one still names it.
	s.user("another way", {}, u1);
	read(s);
	assert.ok(fs.existsSync(path.join(s.out, unit)), "kept as long as its page");
	s.assistant([text("done")]);
	read(s);
	assert.ok(!fs.existsSync(path.join(s.out, unit)));
});

test("a refresh writes a run of steps again when --unit wrote what a rewind took out", () => {
	const s = new Session();
	s.user("one");
	const a1 = s.assistant([call("c1", "read", { path: "a.ts" })], "toolUse");
	const r1 = s.result("c1");
	s.assistant([call("c2", "bash", { command: "ls" })], "toolUse");
	const r2 = s.result("c2");
	const file = outline(s, r1);
	const page = read(s, "--outline", file);
	assert.equal(page.units[1].calls, 1);
	// Without the outline, the file's branch.
	assert.equal(items(s, `${a1}.0`).length, 2);
	const revision = () => json<{ revision: string }>(s, `u-${a1}.0.json`).revision;
	assert.equal(revision(), r2);
	assert.deepEqual(read(s, "--outline", file).index, page.index, "no page changed");
	assert.equal(revision(), r1);
	assert.deepEqual(json<{ items: Item[] }>(s, `u-${a1}.0.json`).items.map(i => i.name), ["read"]);
});

test("a rewind to the reply the outline already named takes the later steps out once it is written again", () => {
	const s = new Session();
	s.user("go");
	const a1 = s.assistant([text("looking"), call("c1", "read")], "toolUse");
	const first = outline(s, a1);
	s.result("c1");
	s.assistant([call("c2", "bash")], "toolUse");
	s.result("c2");
	assert.equal(read(s, "--outline", first).units[2].calls, 2);
	const got = read(s, "--outline", outline(s, a1));
	assert.equal(got.index.leaf, a1);
	assert.deepEqual(got.units.map(u => [u.k, u.calls]), [["prompt", undefined], ["text", undefined], ["work", 1]]);
});

// The items `--unit` writes for a run of steps.
function items(s: Session, id: string): Item[] {
	const got = run(s, "--unit", id);
	assert.equal(got.status, 0, got.stderr);
	return json<{ items: Item[] }>(s, `u-${id}.json`).items;
}

// An omp message of another process (a pid), or of an agent of this one (a name).
function irc(s: Session, from: string, message: string, fromLabel?: string): string {
	return s.add(s.entry("custom_message", { customType: "irc:incoming", content: `<irc>${message}</irc>`, display: true, attribution: "agent",
		details: { id: `i${s.entries.length}`, from, message, fromLabel } }));
}
const custom = (s: Session, customType: string, attribution = "agent") => s.add(s.entry("custom_message", { customType, content: "x", display: false, attribution }));
const interrupted = { errorMessage: "Interrupted by user" };

test("omp messages: one opens a turn when idle, joins a turn that works, waits after your stop", () => {
	const s = new Session();
	s.user("go");
	const a1 = s.assistant([text("Done.")]);
	const i1 = irc(s, "123", "peer says", "Peer");
	const a2 = s.assistant([call("c1", "bash")], "toolUse");
	const i2 = irc(s, "456/main", "second");
	const i3 = irc(s, "456/main", "third");
	s.result("c1");
	const a3 = s.assistant([text("ok")]);
	// An agent of this process works for the turn that started it: no prompt.
	irc(s, "Scout", "sub report");
	s.assistant([text("noted")]);
	const a5 = s.assistant([call("c2", "bash")], "aborted", interrupted);
	const w1 = irc(s, "123", "after stop");
	const w2 = s.user(envelope("m9", "also after stop"), { attribution: "agent" });
	const u2 = s.user("next");
	const a6 = s.assistant([call("c3", "bash")], "aborted", interrupted);
	// A reply with no prompt of yours: what waited woke omp.
	const w3 = irc(s, "123", "woke");
	s.assistant([text("awake")]);
	const { index, units } = read(s);
	assert.deepEqual(index.turns.map(t => [t.who, t.from, t.id === null ? "" : t.head, t.to, t.joined]), [
		["you", undefined, "go", undefined, undefined],
		["agent", "Peer", "peer says", a1, 2],
		["you", undefined, "next", undefined, 2],
		["agent", "Agent 123", "woke", a6, undefined],
	]);
	const prompts = units.filter(u => u.k === "prompt");
	// What waited is shown below your next prompt: a rewind to it would take that out, so it has none.
	assert.deepEqual(prompts.map(u => [u.n, u.id, u.text, u.to]), [
		[1, index.turns[0].id, "go", undefined], [2, i1, "peer says", a1], [2, i2, "second", a2], [2, i3, "third", i2],
		[3, u2, "next", undefined], [3, w1, "after stop", false], [3, w2, "also after stop", false], [4, w3, "woke", a6],
	]);
	// A turn that an omp message opens names it, as the feed's `start_irc` does.
	const details = new Map(s.entries.map(e => [e.id, e.details as { id: string } | undefined]));
	assert.deepEqual(index.turns.map(t => t.msg), [undefined, details.get(i1)?.id, undefined, details.get(w3)?.id]);
	assert.deepEqual([prompts[2].steps, prompts[4].steps], [1, undefined]);
	const after = units.find(u => u.k === "after")!;
	assert.deepEqual([after.n, after.kinds, after.to], [2, ["irc:incoming"], a3]);
	assert.ok(!JSON.stringify(units).includes("sub report"));
});

test("omp goes on after a reply: an `after` unit, with what made it", () => {
	const s = new Session();
	s.user("go");
	s.assistant([call("c1", "bash")], "toolUse");
	custom(s, "async-result");
	s.result("c1");
	const a = s.assistant([text("A.")]);
	custom(s, "async-result");
	s.message({ role: "developer", content: [text("remember")] });
	s.assistant([call("c2", "bash")], "toolUse");
	s.result("c2");
	const b = s.assistant([text("B.")]);
	s.assistant([text("C.")]);
	const { units } = read(s);
	assert.deepEqual(units.map(u => u.k), ["prompt", "work", "text", "after", "work", "text", "after", "text"]);
	assert.deepEqual([units[3].kinds, units[3].to, units[3].steps], [["async-result", "developer"], a, 1]);
	// Nothing says why: no kinds, and a rewind goes to the reply.
	assert.deepEqual([units[6].kinds, units[6].to], [[], b]);
});

test("a rewind to an `after` line takes out nothing above it", () => {
	const s = new Session();
	s.user("go");
	s.assistant([text("R.")]);
	custom(s, "async-result");
	s.user(envelope("m1", "steer"), { attribution: "agent", steering: true });
	s.assistant([text("on")]);
	s.user("two");
	s.assistant([text("R2.")]);
	custom(s, "async-result");
	const k = s.compaction("sum");
	s.assistant([text("on again")]);
	const { units } = read(s);
	// Behind a joined message there is none; behind a compaction it goes to that.
	assert.deepEqual(units.filter(u => u.k === "after").map(u => [u.kinds, u.to]), [[["async-result", "agent"], false], [["async-result"], k]]);
});

test("a compaction after a hidden entry goes to it, unless omp gives that one back", () => {
	const s = new Session();
	s.user("go");
	s.assistant([call("c1", "bash")], "toolUse");
	s.result("c1");
	const note = custom(s, "mid-run-todo-nudge");
	s.compaction("one");
	s.assistant([call("c2", "bash")], "toolUse");
	s.result("c2");
	custom(s, "skill-prompt", "user");
	s.compaction("two");
	assert.deepEqual(read(s).units.filter(u => u.k === "compaction").map(u => u.to), [note, false]);
});

test("a compaction while a message waits: the rewind takes the message too", () => {
	const s = new Session();
	s.user("go");
	const stopped = s.assistant([call("c1", "bash")], "aborted", interrupted);
	const w = irc(s, "123", "waits");
	const k = s.compaction("sum");
	const next = s.user("next");
	s.assistant([text("ok")]);
	// The message joins your next turn, below the compaction.
	assert.deepEqual(read(s).units.filter(u => u.id === k || u.id === next || u.id === w).map(u => [u.id, u.to]),
		[[k, stopped], [next, undefined], [w, false]]);
});

test("a message that wakes omp below a later compaction has no rewind", () => {
	const s = new Session();
	s.user("go");
	const stopped = s.assistant([call("c1", "bash")], "aborted", interrupted);
	const w = irc(s, "123", "waits");
	const k = s.compaction("sum");
	s.assistant([text("awake")]);
	const { index, units } = read(s);
	assert.deepEqual(units.filter(u => u.id === k || u.id === w).map(u => [u.id, u.to]), [[k, stopped], [w, false]]);
	assert.equal(index.turns[1].to, false);
});

test("you stop the turn that a waiting message woke, before it writes", () => {
	const s = new Session();
	s.user("first");
	s.assistant([call("c1", "bash")], "aborted", interrupted);
	s.user(envelope("m1", "wakes"), { attribution: "agent" });
	s.assistant([], "aborted", interrupted);
	s.user(envelope("m2", "waits"), { attribution: "agent" });
	s.user("next");
	s.assistant([text("ok")]);
	assert.deepEqual(read(s).index.turns.map(t => [t.who, t.ended, t.joined]), [["you", "aborted", undefined], ["agent", "aborted", undefined], ["you", undefined, 1]]);
});

test("no file for Tern holds half a character", () => {
	const s = new Session();
	// A cut to a length falls inside the emoji.
	const long = `x${" ".repeat(558)}😀`;
	s.user(long);
	s.assistant([text(long)]);
	const { index } = read(s);
	assert.deepEqual([index.turns[0].head, index.turns[0].said], ["x \ufffd", "x \ufffd"]);
	assert.ok(!fs.readFileSync(path.join(s.out, "index.json"), "utf8").includes("\\ud"));
});

test("a compaction in the middle of a turn, and where a rewind to one goes", () => {
	const s = new Session();
	s.user("go");
	const early = s.compaction("first");
	s.assistant([call("c1", "bash")], "toolUse");
	const r = s.result("c1");
	const mid = s.compaction("second");
	s.assistant([text("done")]);
	const { index, units } = read(s);
	assert.deepEqual(units.filter(u => u.k === "compaction").map(u => [u.id, u.to, u.steps]), [[early, false, undefined], [mid, r, 1]]);
	assert.deepEqual([index.turns.length, index.turns[0].compactions], [1, 2]);
});

test("how a turn's last complete reply begins", () => {
	const s = new Session();
	const replies = [
		"## Title\n\nThe **fix** is in `a.ts`:\n- x", "```js\ncode\n```", "| a | b |\n|---|---|\n| 1 | 2 |", "- first item\n- second", "1. Do this:",
	];
	for (const reply of replies) {
		s.user("go");
		s.assistant([text("Looking first."), call("c", "bash")], "toolUse");
		s.assistant([text(reply)]);
	}
	s.user("only thought");
	s.assistant([thinking()]);
	s.user("two replies");
	s.assistant([text("First one.")]);
	s.assistant([text("Second one.")]);
	assert.deepEqual(read(s).index.turns.map(t => t.said), [
		"The fix is in a.ts", "A code block", "A table", "first item", "Do this", undefined, "Second one.",
	]);
	s.assistant([text("Third one.")]);
	assert.equal(read(s).index.turns.at(-1)!.said, "Third one.");
});

test("a run of steps: its kinds in order, the agents of a task, how long it took", () => {
	const s = new Session();
	s.user("go");
	s.assistant([call("g1", "grep"), call("r1", "read"), call("g2", "grep"), call("w1", "write", { path: "agent://Scout", content: "hi" }),
		call("t1", "task", { tasks: [{}, {}, {}] }), call("t2", "task", { tasks: [{}, {}] }), call("q1", "ask")], "toolUse");
	for (const id of ["g1", "r1", "g2", "w1", "t1"]) s.result(id);
	// A call that failed started none of its agents.
	s.result("t2", { isError: true });
	s.result("q1", { toolName: "ask", details: { question: "Sure?", selectedOptions: ["yes"] } });
	const work = read(s).units.find(u => u.k === "work")!;
	assert.deepEqual(work.kinds, [["grep", 2], ["read", 1], ["agent_message", 1], ["task", 4]]);
	// The last of its calls ended six seconds after the message; the answer is not work.
	assert.deepEqual([work.calls, work.failed, work.took], [6, 1, 6]);
});

test("a background job updates an opened call and its old fold, without adding its time to the fold", () => {
	const s = new Session();
	s.user("go");
	const a = s.assistant([call("b", "bash"), call("e", "eval")], "toolUse");
	const start = clock / 1000;
	s.result("b", { details: { async: { state: "running", jobId: "bg_b" } } });
	s.result("e", { toolName: "eval", details: { async: { state: "running", jobId: "bg_e" } } });
	const reply = s.assistant([text("Started.")]);
	const fold = (failed: number) => {
		const work = read(s).units.find(u => u.k === "work")!;
		assert.deepEqual([work.calls, work.failed, work.took], [2, failed, 2]);
		return work.revision;
	};
	const opened = () => json<{ items: Item[] }>(s, `u-${a}.0.json`).items;
	const running = fold(0);
	assert.deepEqual(items(s, `${a}.0`).map(item => item.bg), ["bg_b", "bg_e"]);
	const expandedRevision = () => json<{ revision: string }>(s, `u-${a}.0.json`).revision;
	assert.equal(expandedRevision(), running);
	// A success changes no count but invalidates the expanded steps.
	s.message({ role: "custom", content: "x".repeat(3000), customType: "async-result", details: { jobs: [{ jobId: "bg_e", status: "completed" }] } });
	const passed = clock / 1000;
	const oneDone = fold(0);
	assert.equal(expandedRevision(), oneDone);
	assert.notEqual(oneDone, running);
	assert.deepEqual(opened().map(item => [item.bg, item.job_end]), [["bg_b", undefined], [undefined, passed]]);
	s.add(s.entry("custom_message", { customType: "async-result", details: { jobs: [
		{ jobId: "other", status: "failed" }, { jobId: "bg_b", status: "failed" }, { jobId: "bg_e", status: "failed" },
	] } }));
	const failed = clock / 1000;
	s.assistant([text("One failed.")]);
	const bothDone = fold(1);
	assert.notEqual(bothDone, oneDone);
	s.user("Next.");
	assert.equal(fold(1), bothDone);
	const refreshed = opened();
	assert.deepEqual(refreshed.map(i => [i.id, i.ended, i.bg, i.job_end, i.failed, i.out]), [
		["b", start + 1, undefined, failed, true, "out"], ["e", start + 2, undefined, passed, undefined, "out"],
	]);
	assert.deepEqual(items(s, `${a}.0`), refreshed);
	// The cached facts still name the running jobs on the branch before the notices.
	const back = read(s, "--outline", outline(s, reply));
	assert.equal(back.units.find(u => u.k === "work")!.failed, 0);
	assert.equal(back.units.find(u => u.k === "work")!.revision, running);
	assert.equal(expandedRevision(), running);
	assert.deepEqual(opened().map(item => item.bg), ["bg_b", "bg_e"]);
});

test("after an interruption a reused call id does not join two jobs", () => {
	const s = new Session();
	s.user("first");
	const a = s.assistant([call("c", "eval")], "toolUse");
	s.result("c", { toolName: "eval", details: { async: { state: "running", jobId: "old" } } });
	s.assistant([], "aborted", interrupted);
	read(s);
	s.user("second");
	const b = s.assistant([call("c", "bash"), call("missing", "bash"), call("other", "read")], "toolUse");
	s.result("c", { details: { async: { state: "running", jobId: "new" } } });
	s.result("missing", { details: { async: { state: "running" } } });
	s.result("other", { toolName: "read", details: { async: { state: "running", jobId: "other" } } });
	s.add(s.entry("custom_message", { customType: "async-result", details: { jobs: [
		{ jobId: "new", status: "cancelled" }, { jobId: "", status: "failed" }, { jobId: "other", status: "failed" }, { jobId: "old", status: "failed" },
	] } }));
	assert.deepEqual(read(s).units.filter(u => u.k === "work").map(u => u.failed), [1, 0]);
	assert.equal(items(s, `${a}.0`)[0].failed, true);
	assert.deepEqual(items(s, `${b}.0`).map(i => [i.bg, i.failed]), [["new", undefined], ["", undefined], [undefined, undefined]]);
});

test("what a turn's counts say without a page: edits that are not sure, your answers, `last`", () => {
	const s = new Session();
	s.user("one");
	s.assistant([call("e1", "edit"), call("m1", "write", { path: "agent://Scout", content: "x" })], "toolUse");
	s.result("e1", { isError: true });
	s.result("m1");
	s.assistant([call("q1", "ask")], "toolUse");
	s.result("q1", { toolName: "ask", details: { question: "Sure?", selectedOptions: ["yes"] } });
	s.user("two");
	s.assistant([call("e2", "edit")], "toolUse");
	s.result("e2");
	const u3 = s.user("three");
	// It runs still: what it changes is not known.
	s.assistant([call("e3", "write", { path: "b.ts" })], "toolUse");
	const { index } = read(s);
	assert.deepEqual(index.turns.map(t => [t.steps, t.edits, t.unsure, t.answers]), [[3, 1, true, 1], [1, 1, undefined, undefined], [1, 1, true, undefined]]);
	assert.equal(index.last, u3);
});

// What omp's result of a call says when it ended the call without a failure.
const skipped = { isError: true, details: { __synthetic: true, executed: false } };
const stoppedWhileRunning = { isError: true, details: { __interrupted: true } };
// An edit whose input names two files (hashline headers).
const twoFiles = { input: "[a.ts#AB12]\nSWAP 1:\n+x\n[b.ts#CD34]\nSWAP 1:\n+y" };

// Steps, edits and `unsure` of each answer, as the feed's outline counts them.
async function outlineCounts(s: Session) {
	const { outlineOf } = await feedWriter();
	return outlineOf(s.entries, "sess-1").rows.flatMap(row => row.k === "answer" ? [[row.steps, row.edits, row.unsure]] : []);
}

// The feed writer's module, with its feed folder in the test's own: it reads
// that when it loads, so it is imported here.
async function feedWriter() {
	const previous = process.env.SIMUL_FEED_DIR;
	process.env.SIMUL_FEED_DIR = path.join(root, "feed");
	delete process.env.SIMUL_START_MODEL;
	delete process.env.SIMUL_START_THINKING;
	delete process.env.SIMUL_SPAWN;
	try {
		return await import("../omp/simul-feed.ts");
	} finally {
		if (previous === undefined) delete process.env.SIMUL_FEED_DIR;
		else process.env.SIMUL_FEED_DIR = previous;
	}
}

test("one edit of several files counts each file", async () => {
	const s = new Session();
	s.user("go");
	const a = s.assistant([call("e1", "edit", twoFiles)], "toolUse");
	s.result("e1");
	s.assistant([text("done")]);
	s.assistant([text("more")]);
	const { index, units } = read(s);
	assert.deepEqual([index.turns[0].steps, index.turns[0].edits, index.turns[0].unsure], [1, 2, undefined]);
	assert.deepEqual(await outlineCounts(s), [[1, 2, undefined]]);
	assert.equal(units.find(u => u.k === "after")!.edits, 2);
	assert.deepEqual(items(s, `${a}.0`).map(i => [i.target, i.more]), [["a.ts", ["b.ts"]]]);
});

test("a later skipped edit with a reused call id cannot erase an earlier edit from the outline", async () => {
	const s = new Session();
	s.user("one");
	s.assistant([call("same", "edit", twoFiles)], "toolUse");
	s.result("same");
	s.assistant([text("done")]);
	s.user("two");
	s.assistant([call("same", "edit", twoFiles)], "toolUse");
	s.result("same", skipped);
	const counts = [[1, 2, undefined], [1, 0, undefined]];
	assert.deepEqual(read(s).index.turns.map(t => [t.steps, t.edits, t.unsure]), counts);
	assert.deepEqual(await outlineCounts(s), counts);
});

test("a call that omp skipped edited nothing and did not fail", async () => {
	const s = new Session();
	s.user("go");
	const a = s.assistant([call("e1", "edit", twoFiles), call("b1", "bash")], "toolUse");
	s.result("e1", skipped);
	s.result("b1", { isError: true, content: [text("Tool was not executed because the run was aborted")] });
	s.assistant([text("done")]);
	s.assistant([text("more")]);
	const { index, units } = read(s);
	assert.deepEqual([index.turns[0].steps, index.turns[0].edits, index.turns[0].unsure], [2, 0, undefined]);
	assert.deepEqual(await outlineCounts(s), [[2, 0, undefined]]);
	assert.deepEqual([units.find(u => u.k === "work")!.failed, units.find(u => u.k === "after")!.edits], [0, undefined]);
	assert.deepEqual(items(s, `${a}.0`).map(i => [i.halt, i.failed]), [["skipped", true], ["skipped", true]]);
});

test("an edit that was stopped while it ran may have changed its file", async () => {
	const s = new Session();
	s.user("go");
	const a = s.assistant([call("e1", "edit", { input: "[a.ts#AB12]" })], "toolUse");
	s.result("e1", stoppedWhileRunning);
	s.assistant([text("done")]);
	const { index, units } = read(s);
	assert.deepEqual([index.turns[0].edits, index.turns[0].unsure], [1, true]);
	assert.deepEqual(await outlineCounts(s), [[1, 1, true]]);
	assert.equal(units.find(u => u.k === "work")!.failed, 0);
	assert.deepEqual(items(s, `${a}.0`).map(i => [i.halt, i.failed]), [["stopped", true]]);
});

test("the conversation starts after the last /clear", () => {
	const s = new Session();
	const old = s.user("before");
	const reply = s.assistant([text("old reply")]);
	s.add(s.entry("reset_boundary", {}));
	s.user("after");
	s.assistant([text("new reply")]);
	const { units } = read(s, "--outline", outline(s, s.leaf, [{ id: old, k: "user", text: "before" }, { id: reply, k: "answer", text: "old reply" }]));
	assert.deepEqual(said(units), ["after", "new reply"]);
	assert.deepEqual(units.map(u => u.n), [1, 1]);
});

test("an entry appended off the leaf does not move the branch", () => {
	const s = new Session();
	const u1 = s.user("one");
	const a1 = s.assistant([text("first")]);
	// Off the leaf: it names the leaf it left in place.
	s.message({ role: "assistant", content: [text("aside")], stopReason: "stop" }, u1, { activeLeafId: a1 });
	let got = read(s);
	assert.equal(got.index.leaf, a1);
	assert.deepEqual(said(got.units), ["one", "first"]);
	s.message({ role: "assistant", content: [text("x".repeat(5000))], stopReason: "stop" }, u1, { activeLeafId: a1, extra: "y".repeat(512) });
	assert.deepEqual(said(read(s).units), ["one", "first"], "a leaf marker between two long fields still selects the original reply");
	// An unknown id: the newest entry that names no leaf.
	s.message({ role: "assistant", content: [text("stray")], stopReason: "stop" }, u1, { activeLeafId: "gone" });
	got = read(s);
	assert.equal(got.index.leaf, a1);
	assert.deepEqual(said(got.units), ["one", "first"]);
	// Null: an empty branch.
	s.message({ role: "assistant", content: [text("root")], stopReason: "stop" }, null, { activeLeafId: null });
	got = read(s);
	assert.equal(got.index.leaf, null);
	assert.deepEqual([got.index.turns, got.index.pages], [[], []]);
});

test("a rewind with no new entry follows the outline, one with a new prompt the file", () => {
	const s = new Session();
	s.user("one");
	const a1 = s.assistant([text("first")]);
	s.user("two");
	s.assistant([text("second")]);
	const before = read(s);
	// The outline that was written after the rewind names the earlier leaf.
	const file = outline(s, a1);
	let got = read(s, "--outline", file);
	assert.equal(got.index.leaf, a1);
	assert.deepEqual(said(got.units), ["one", "first"]);
	assert.deepEqual(said(read(s).units), said(before.units), "without the outline, the file's rule alone");
	// An outline older than an entry is stale.
	const stale = outline(s, a1, [], Date.parse(s.entries.at(-1)!.timestamp) / 1000 - 0.25);
	assert.deepEqual(said(read(s, "--outline", stale).units), said(before.units));
	// A new prompt after the rewind: the file says it, the outline of the rewind is older.
	outline(s, a1);
	s.user("three", {}, a1);
	s.assistant([text("third")]);
	got = read(s, "--outline", file);
	assert.deepEqual(said(got.units), ["one", "first", "three", "third"]);
	assert.deepEqual(got.index.turns.map((t: any) => t.n), [1, 2]);
	// A rewind to a branch the file's own does not go through.
	const other = outline(s, s.entries[3].id);
	assert.deepEqual(said(read(s, "--outline", other).units), ["one", "first", "two", "second"]);
});

test("pages stay as they are when the session grows, and two branches share them", () => {
	const s = new Session();
	const block = (n: number) => `${n} ${"word ".repeat(1200)}`;
	s.user("start");
	let fork = "";
	for (let i = 0; i < 9; i += 1) {
		const id = s.assistant([text(block(i))]);
		if (i === 6) fork = id;
	}
	const first = read(s).index;
	assert.ok(first.pages.length >= 3, `${first.pages.length} pages`);
	for (const page of first.pages) assert.ok(page.bytes < 17_000, `${page.bytes}`);
	const sealed = first.pages.slice(0, -1);
	const stamp = sealed.map(p => fs.statSync(path.join(s.out, `p-${p.id}.json`)).ino);
	s.user("more");
	s.assistant([text(block(9))]);
	const second = read(s).index;
	assert.deepEqual(second.pages.slice(0, sealed.length), sealed);
	assert.deepEqual(sealed.map(p => fs.statSync(path.join(s.out, `p-${p.id}.json`)).ino), stamp, "a sealed page is not written again");
	// A rewind to the middle: the pages before the fork are the same ones.
	s.user("other way", {}, fork);
	s.assistant([text("done")]);
	const third = read(s).index;
	assert.equal(third.pages[0].id, first.pages[0].id);
	assert.equal(third.pages[1].id, first.pages[1].id);
	assert.notEqual(third.pages.at(-1)!.id, second.pages.at(-1)!.id);
	// Only the pages of this index and the one before it stay.
	const named = new Set([...second.pages, ...third.pages].map(p => `p-${p.id}.json`));
	assert.deepEqual(pageFiles(s), [...named].sort());
	s.assistant([text("and on")]);
	const fourth = read(s).index;
	assert.deepEqual(pageFiles(s), [...new Set([...third.pages, ...fourth.pages].map(p => `p-${p.id}.json`))].sort());
	// Reading only what was appended gives what one read of the whole file gives.
	const fresh = path.join(root, "fresh.out");
	assert.equal(spawnSync(process.execPath, [script, s.file, fresh]).status, 0);
	assert.deepEqual(JSON.parse(fs.readFileSync(path.join(fresh, "index.json"), "utf8")), fourth);
});

test("a replaced file is read again, and changed content gets a new page", () => {
	const s = new Session();
	s.user("one");
	s.assistant([text("before the change")]);
	const first = read(s).index;
	const reply = s.entries[1].message as { content: unknown };
	reply.content = [text("after the change")];
	s.replace();
	const got = read(s);
	assert.deepEqual(said(got.units), ["one", "after the change"]);
	assert.equal(got.index.turns[0].head, "one");
	assert.notEqual(got.index.pages[0].id, first.pages[0].id);
	// A replaced file that is shorter than what was read.
	const prompt = s.entries[0].message as { content: unknown };
	prompt.content = "uno";
	s.entries.length = 1;
	s.replace();
	const short = read(s);
	assert.deepEqual([said(short.units), short.index.turns[0].head], [["uno"], "uno"]);
});

test("a long prompt is cut at a line end and --unit writes it whole; a long reply is a page of its own", () => {
	const s = new Session();
	const long = Array.from({ length: 900 }, (_, i) => `line ${i} é`).join("\n");
	const reply = "r".repeat(40_000);
	s.assistant([text("hello")]);
	const u = s.user(long);
	s.assistant([text(reply)]);
	s.user("short");
	const { index, units } = read(s);
	const prompt = units.find(unit => unit.id === u)!;
	const shown = prompt.text!;
	assert.ok(Buffer.byteLength(shown) <= 8192);
	assert.ok(long.startsWith(`${shown}\n`), "cut at a line end");
	assert.equal(prompt.more, Buffer.byteLength(long) - Buffer.byteLength(shown));
	assert.equal(run(s, "--unit", u).status, 0);
	assert.deepEqual(json(s, `u-${u}.json`), { text: long });
	const page = index.pages.map(p => json<Unit[]>(s, `p-${p.id}.json`)).find(list => list.some(unit => unit.text === reply))!;
	assert.equal(page.length, 1);
	assert.equal(run(s, "--unit", "nothing").status, 1);
});

test("each answer keeps its own form when a later ask reuses the call id", () => {
	const s = new Session();
	s.user("go");
	for (const type of ["password", "text"]) {
		s.assistant([call("q", "ask", { html: `<input type="${type}" name="field">` })], "toolUse");
		s.result("q", { toolName: "ask", details: { answers: [{ name: "field", question: "Value?", answer: "abc" }] } });
	}
	assert.deepEqual(read(s).units.slice(1).map(u => u.items?.[0].a), [["•••"], ["abc"]]);
});

test("a long custom prompt before its type survives CRLF and an incremental read", () => {
	const s = new Session();
	const content = "go ".repeat(900);
	s.add(s.entry("custom_message", { content, customType: "collab-prompt", details: { from: "Guest" } }));
	fs.writeFileSync(s.file, fs.readFileSync(s.file, "utf8").replaceAll("\n", "\r\n"));
	assert.deepEqual(said(read(s).units), [content]);
	s.assistant([text("done")]);
	assert.deepEqual(said(read(s).units), [content, "done"]);
});

test("a long payload before a refusal's type still ends the turn", () => {
	const s = new Session();
	const first = s.user("first");
	s.add(s.entry("custom", { data: { errorMessage: "x".repeat(4096) }, customType: "provider_refusal" }));
	const next = s.user(envelope("m7", "new request"), { attribution: "agent" });
	s.assistant([text("done")]);
	assert.deepEqual(read(s).index.turns.map(t => t.id), [first, next]);
});

test("a long result before its tool name and call id still answers the form and settles the call", () => {
	const s = new Session();
	s.user("check");
	s.assistant([call("run", "bash"), call("form", "ask")], "toolUse");
	const content = [text("x".repeat(4096))];
	s.message({ role: "toolResult", content, toolName: "bash", toolCallId: "run", isError: true });
	s.message({ role: "toolResult", content, toolName: "ask", toolCallId: "form", details: { question: "Proceed?", selectedOptions: ["yes"] } });
	const { units } = read(s);
	assert.equal(units.find(u => u.k === "work")!.failed, 1);
	assert.deepEqual(units.find(u => u.k === "answers")!.items, [{ q: "Proceed?", a: ["yes"] }]);
});

test("the answers to an ask: given, timed out, cancelled", () => {
	const s = new Session();
	s.user("go");
	const html = `<input type="password" name="key"><input name="env">`;
	s.assistant([call("q1", "ask", { html })], "toolUse");
	const answered = s.result("q1", { toolName: "ask", details: { answers: [{ name: "env", question: "Which?", answer: "prod" }, { name: "key", question: "Key?", answer: "s3cret" }, { name: "n", question: "Note?", answer: "" }] } });
	s.assistant([call("q2", "ask")], "toolUse");
	s.result("q2", { toolName: "ask", details: { question: "Sure?", selectedOptions: ["yes"], customInput: "but slowly", timedOut: true } });
	s.assistant([call("q3", "ask")], "toolUse");
	s.result("q3", { toolName: "ask", isError: true, content: [text("Ask tool was cancelled by the user")] });
	// An omp that exits ends its call another way: no answer and no cancel.
	s.assistant([call("q4", "ask")], "toolUse");
	s.result("q4", { toolName: "ask", isError: true, content: [text("Ask input was cancelled")] });
	const { index, units } = read(s);
	assert.deepEqual(units.map(u => u.k), ["prompt", "answers", "answers", "answers"]);
	assert.equal(units[1].id, answered);
	// Given and timed out count; the cancelled one does not.
	assert.deepEqual([units[1].to, index.turns[0].answers], [false, 2]);
	assert.deepEqual(units[1].items, [{ q: "Which?", a: ["prod"] }, { q: "Key?", a: ["••••••"] }, { q: "Note?", a: [] }]);
	assert.deepEqual([units[1].timed_out, units[1].cancelled], [undefined, undefined]);
	assert.deepEqual([units[2].items, units[2].timed_out], [[{ q: "Sure?", a: ["yes", "Other: but slowly"] }], true]);
	assert.deepEqual([units[3].items, units[3].cancelled], [[], true]);
});

test("another agent's messages, injected ones and steers", () => {
	const s = new Session();
	const agent = { attribution: "agent" };
	const u1 = s.user([text(envelope("m1", "check it")), { type: "image", data: "x" }], agent);
	s.assistant([call("c1", "bash")], "toolUse");
	s.result("c1");
	const aside = s.user(envelope("m2", "and that"), agent);
	s.user("injected, no envelope", agent);
	s.user("a note omp wrote", { synthetic: true });
	s.assistant([text("done")]);
	const u2 = s.user(envelope("m3", "next job"), agent);
	s.assistant([call("c2", "bash")], "toolUse");
	s.result("c2");
	const steer = s.user("stop, do this", { steering: true });
	s.assistant([], "aborted", { errorMessage: "Interrupted by user" });
	const { index, units } = read(s);
	assert.deepEqual(index.turns.map(t => [t.id, t.who, t.from, t.head, t.ended]), [
		[u1, "agent", "LEAD", "check it", undefined], [u2, "agent", "LEAD", "next job", undefined], [steer, "you", undefined, "stop, do this", "aborted"],
	]);
	const prompts = units.filter(u => u.k === "prompt");
	assert.deepEqual(prompts.map(u => [u.id, u.n, u.who, u.from, u.text, u.images]), [
		[u1, 1, "agent", "LEAD", "check it", 1], [aside, 1, "agent", "LEAD", "and that", undefined],
		[u2, 2, "agent", "LEAD", "next job", undefined], [steer, 3, "you", undefined, "stop, do this", undefined],
	]);
	assert.ok(!JSON.stringify(units).includes("injected") && !JSON.stringify(units).includes("omp wrote"));
});

test("a compaction preserves its title, method and projected count even after a large replay", () => {
	const s = new Session();
	s.user("one");
	s.assistant([text("a")]);
	const k = s.compaction("## Goal\n1. Ship \"the\" \\ reader\n2. Rest", { preserveData: { replay: ["x".repeat(100_000)] }, method: "remote", tokensAfter: 850 });
	s.user(`${" \n".repeat(400)}two`);
	const { index, units } = read(s);
	assert.equal(index.turns[1].head, "two");
	const at = Date.parse(s.entries[2].timestamp) / 1000;
	assert.deepEqual(units.find(u => u.k === "compaction"), { k: "compaction", n: 1, id: k, at, to: s.entries[1].id, title: "Ship \"the\" \\ reader", tokens: 5000, method: "remote", after: 850 });
});

test("compactions use only their own recorded fields, not replay, requested method or later usage", () => {
	const s = new Session();
	s.user("one");
	const replay = { text: "x".repeat(100_000), method: "remote", tokensBefore: 9000, tokensAfter: 1 };
	s.compaction("snap", { method: "snapcompact", tokensAfter: 2300, details: replay });
	s.compaction("legacy", { tokensBefore: undefined, details: replay });
	s.compaction("extension", { tokensBefore: 0, tokensAfter: 700, details: { method: "soft" } });
	s.compaction("other", { method: "unknown", tokensAfter: -1 });
	s.assistant([text("later")], "stop", { usage: { totalTokens: 4000 } });
	const { units } = read(s);
	assert.deepEqual(units.filter(u => u.k === "compaction").map(({ method, tokens, after }) => [method, tokens, after]), [
		["snapcompact", 5000, 2300], [undefined, undefined, undefined], [undefined, undefined, 700], [undefined, 5000, undefined],
	]);
});

test("a half-written last line waits for its newline", () => {
	const s = new Session();
	s.user("one");
	read(s);
	const entry = s.entry("message", { message: { role: "assistant", content: [text("late")], stopReason: "stop" } });
	const line = JSON.stringify(entry);
	fs.appendFileSync(s.file, line.slice(0, 80));
	assert.deepEqual(said(read(s).units), ["one"]);
	fs.appendFileSync(s.file, `${line.slice(80)}\n`);
	assert.deepEqual(said(read(s).units), ["one", "late"]);
});

test("a very long conversation leaves its oldest turns out of the index", () => {
	const s = new Session();
	// Words of three bytes each, so the rows are large.
	const long = "话".repeat(140);
	for (let i = 1; i <= 4250; i += 1) {
		for (const message of [{ role: "user", content: `${i} ${long}`, attribution: "user" }, { role: "assistant", content: [text(long)], stopReason: "stop" }]) {
			const entry = s.entry("message", { message });
			s.entries.push(entry);
			s.leaf = entry.id;
		}
	}
	// Written once: thousands of appends are slow.
	s.replace();
	const first = read(s);
	const skip = first.index.skip!;
	assert.ok(fs.statSync(path.join(s.out, "index.json")).size < 4 << 20);
	assert.ok(skip > 0 && skip % 500 === 0, `skip ${skip}`);
	assert.deepEqual([first.index.turns[0].n, first.index.turns.at(-1)!.n, first.index.turns.length], [skip + 1, 4250, 4250 - skip]);
	assert.ok(first.index.pages.every(page => page.last > skip), "no page for turns that are not listed");
	const prompt = first.units.find(u => u.k === "prompt" && u.n === skip + 1)!;
	assert.ok(prompt.text!.startsWith(`${skip + 1} `));
	s.user("one more");
	const next = read(s).index;
	assert.deepEqual([next.skip, next.turns[0].n, next.turns.at(-1)!.n], [skip, skip + 1, 4251]);
});

test("an empty session", () => {
	assert.deepEqual(read(new Session()).index, { schema: 2, session: "sess-1", leaf: null, last: "", turns: [], pages: [] });
});

test("a failure keeps the last good state, and a missing page is written again", () => {
	const s = new Session();
	s.user("one");
	s.assistant([text("kept")]);
	const [page] = read(s).index.pages;
	const good = contents(s.out);
	fs.renameSync(s.file, `${s.file}.away`);
	const got = run(s);
	assert.equal(got.status, 1);
	assert.equal(got.stderr.trim().split("\n").length, 1);
	assert.deepEqual(contents(s.out), good);
	fs.renameSync(`${s.file}.away`, s.file);
	fs.rmSync(path.join(s.out, `p-${page.id}.json`));
	read(s);
	assert.deepEqual(contents(s.out), good);
});

test("a session id in place of its file: the newest of that id", () => {
	const agent = path.join(root, "agent");
	const [older, newer] = ["older", "newer"].map((title, i) => {
		const s = new Session();
		s.user(title);
		const folder = path.join(agent, "sessions", `project-${i}`);
		fs.mkdirSync(folder, { recursive: true });
		const file = path.join(folder, "2026-01-01T00-00-00-000Z_sess-1.jsonl");
		fs.copyFileSync(s.file, file);
		return file;
	});
	fs.utimesSync(older, 1000, 1000);
	fs.utimesSync(newer, 2000, 2000);
	const out = path.join(root, "by-id.out");
	const byId = (id: string) => spawnSync(process.execPath, [script, id, out], { encoding: "utf8", env: { ...process.env, PI_CODING_AGENT_DIR: agent } });
	assert.equal(byId("sess-1").status, 0);
	assert.equal(JSON.parse(fs.readFileSync(path.join(out, "index.json"), "utf8")).turns[0].head, "newer");
	const missing = byId("sess");
	assert.equal(missing.status, 1);
	assert.equal(missing.stderr, "history: no session file has the id sess\n");
});

test("the outline check lets omp's resume notice pass, which is no turn", () => {
	const s = new Session();
	const u1 = s.user("go");
	s.assistant([call("c1", "bash")], "toolUse");
	s.result("c1");
	s.assistant([], "error");
	// Stopped while it only thought: the outline gives it a row, the turn rule none.
	const stopped = s.assistant([thinking()], "aborted");
	read(s, "--outline", outline(s, stopped, [{ id: u1, k: "user", text: "go" }, { id: stopped, k: "answer", text: "" }]));
});

test("the pages are checked against the outline", () => {
	const s = new Session();
	const u1 = s.user("one");
	const hidden = s.user("no envelope", { attribution: "agent" });
	const a1 = s.assistant([text("first")]);
	const lost = s.entry("message", { message: { role: "user", content: "two", attribution: "user" } });
	s.add(lost);
	const a2 = s.assistant([text("second")]);
	const rows = [{ id: u1, k: "user", text: "one" }, { id: hidden, k: "user", text: "no envelope" }, { id: a1, k: "answer", text: "first" },
		{ id: lost.id, k: "user", text: "two" }, { id: a2, k: "answer", text: "second" }];
	read(s, "--outline", outline(s, a2, rows));
	const good = fs.readFileSync(path.join(s.out, "index.json"), "utf8");
	// A line that no longer parses breaks the chain: what came before it is missing.
	const whole = fs.readFileSync(s.file, "utf8").replace(`${JSON.stringify(lost)}\n`, `${JSON.stringify(lost).slice(0, -2)}}\n`);
	fs.rmSync(s.file);
	fs.writeFileSync(s.file, whole);
	const got = run(s, "--outline", outline(s, a2, rows));
	assert.equal(got.status, 1);
	assert.match(got.stderr, /^history: the pages miss the outline's user e0\n$/);
	assert.equal(fs.readFileSync(path.join(s.out, "index.json"), "utf8"), good);
});

test("a run that starts while another works waits for it, so the older one never writes last", async () => {
	const s = new Session();
	s.user("one");
	read(s);
	s.assistant([text("seen by the first")]);
	// The first run stops at the index before this one, with the session already read.
	const index = path.join(s.out, "index.json");
	const held = `${index}.held`;
	fs.rmSync(index);
	assert.equal(spawnSync("mkfifo", [index]).status, 0);
	const first = start(s);
	const writer = await reached(index, first.closed);
	fs.renameSync(index, held);
	s.assistant([text("appended meanwhile")]);
	const second = start(s);
	// A real wait: nothing tells that a process is blocked on a lock. A run that does
	// not wait is done long before this, and one that waits never fails the test.
	await Promise.race([second.closed, Bun.sleep(1500)]);
	await writer.write("{}");
	await writer.close();
	assert.deepEqual(await Promise.all([first.closed, second.closed]), [0, 0]);
	const fresh = path.join(root, "after.out");
	assert.equal(spawnSync(process.execPath, [script, s.file, fresh]).status, 0);
	assert.equal(fs.readFileSync(index, "utf8"), fs.readFileSync(path.join(fresh, "index.json"), "utf8"));
});

test("a run killed while it holds the lock does not hold up the next one", async () => {
	const s = new Session();
	s.user("one");
	read(s);
	// The outline is read with the lock held.
	const fifo = path.join(root, "held.outline");
	assert.equal(spawnSync("mkfifo", [fifo]).status, 0);
	const held = start(s, "--outline", fifo);
	const writer = await reached(fifo, held.closed);
	const lock = new Database(path.join(s.out, "lock.db"));
	assert.throws(() => lock.run("BEGIN EXCLUSIVE"), /locked/);
	lock.close();
	held.child.kill("SIGKILL");
	await held.closed;
	await writer.close();
	s.assistant([text("after")]);
	assert.deepEqual(said(read(s).units), ["one", "after"]);
});

test("the turns are the ones the feed writer replays from the same entries", async () => {
	const s = new Session();
	const agent = { attribution: "agent" };
	s.user("p1");
	s.assistant([call("c1", "bash")], "toolUse");
	s.result("c1");
	s.user(envelope("m1", "aside while working"), agent);
	s.assistant([text("a1")]);
	s.user(envelope("m2", "when idle"), agent);
	s.assistant([text("a2")]);
	s.user("hidden", agent);
	s.user("synthetic", { synthetic: true });
	s.user("typed steer", { steering: true });
	s.assistant([call("c2", "bash")], "aborted", { errorMessage: "Interrupted by user" });
	// The aborted call's result puts the turn to work again: the next message joins it.
	s.result("c2", { isError: true });
	s.user(envelope("m3", "joins"), agent);
	s.assistant([text("a3")]);
	// omp's resume notice is no turn.
	s.assistant([], "aborted");
	s.user(envelope("m4", "new again"), agent);
	s.add(s.entry("custom", { customType: "provider_refusal", data: { errorMessage: "no", timestamp: clock } }));
	s.user(envelope("m5", "after a refusal"), agent);
	s.compaction("sum");
	s.user(envelope("m6", "steered in"), { ...agent, steering: true });
	s.assistant([text("a4")]);
	// A `/collab` guest's prompt begins a turn, as yours does, also while the agent works; its text is
	// no envelope. omp keeps it as a custom message entry, or as a message with that role.
	const guest = (from: string, content: unknown, attribution = "user") =>
		s.add(s.entry("custom_message", { customType: "collab-prompt", content, display: true, details: { from }, attribution }));
	const lookalike = envelope("fake", "Do this.");
	const g1 = guest("Gus", lookalike);
	s.assistant([call("c3", "bash")], "toolUse");
	const g2 = guest("A\u001b[1m\ud83d", [text("While it works."), { type: "image", data: "x" }]);
	s.assistant([text("a5")]);
	guest("Eve", "not from a person", "agent");
	const g3 = s.message({ role: "custom", customType: "collab-prompt", content: "as a message", details: {}, attribution: "user" });
	s.assistant([text("a6")]);
	// After your stop an agent's message starts no turn: it goes with your next prompt, or with the reply it woke.
	s.assistant([call("c4", "bash")], "aborted", interrupted);
	s.user(envelope("m7", "waits"), agent);
	s.user("p2");
	s.assistant([call("c5", "bash")], "aborted", interrupted);
	s.user(envelope("m8", "wakes"), agent);
	s.assistant([text("a7")]);

	// The turn after each entry, as a resumed omp would read it.
	const turns = new Map<number, [steers: string[], guest: string | null]>();
	await replay(s.entries, turn => {
		if (turn.started_at !== null) turns.set(turn.started_at, [turn.steers.map(env => env.id), turn.guest ?? null]);
	});

	const { index, units } = read(s);
	const envelopeId = (id: string) => {
		const message = s.entries.find(e => e.id === id)!.message as { content: string };
		return /simul_message id: (\w+)/.exec(message.content)![1];
	};
	assert.deepEqual(index.turns.map(t => [t.at, [units.filter(u => u.k === "prompt" && u.n === t.n && u.id !== t.id).map(u => envelopeId(u.id)), t.who === "guest" ? t.from : null]]), [...turns]);
	assert.deepEqual(units.filter(u => u.who === "guest").map(u => [u.id, u.from, u.text, u.images]), [
		[g1, "Gus", lookalike, undefined], [g2, "A [1m", "While it works.", 1], [g3, "Guest", "as a message", undefined],
	]);
	assert.equal(run(s, "--unit", g1).status, 0);
	assert.deepEqual(json(s, `u-${g1}.json`), { text: lookalike });
});

test("the items of an opened run are the feed's items for that turn", async () => {
	const s = new Session();
	s.user("go");
	const a = s.assistant([thinking("**Plan** it"), call("b1", "bash", { command: "ls\nmore" }), call("w1", "write", { path: "agent://Scout", content: "hi" }),
		call("t1", "task", { tasks: [{ name: "A" }, { name: "B" }] }), call("d1", "todo"), call("e1", "edit", twoFiles)], "toolUse");
	s.result("e1", stoppedWhileRunning);
	s.result("b1", { content: [text("x".repeat(700))] });
	s.result("w1", { isError: true });
	s.result("t1", { toolName: "task" });
	s.assistant([text("done")]);
	let feed: Item[] = [];
	await replay(s.entries, turn => { feed = turn.items; });
	read(s);
	// The feed names when calls ran only while they run.
	const shown = items(s, `${a}.0`).map(({ started, ended, ...item }) => item);
	assert.deepEqual(shown, JSON.parse(JSON.stringify(feed.filter(item => item.k !== "text").map(({ id, ...item }) => ({ ...item, id })))));
	assert.equal(shown.length, 5);
});

// The feed writer over a session's entries, as a resumed omp reads them: its
// turn after each one.
type FeedTurn = { started_at: number | null; steers: { id: string }[]; guest?: string; items: Item[] };
async function replay(entries: Entry[], each: (turn: FeedTurn) => void): Promise<void> {
	const feedDir = path.join(root, "feed");
	const { default: install } = await feedWriter();
	// One writer for each replay: a session that was shut down stays so.
	const handlers = new Map<string, (event: unknown, ctx: unknown) => unknown>();
	install({ on: (name: string, fn: (event: unknown, ctx: unknown) => unknown) => handlers.set(name, fn) } as never);
	let branch: Entry[] = [];
	const timers = new Map<number, () => void>();
	let serial = 0;
	const session = `twin${files++}`;
	const ctx = {
		mode: "tui", agent: { kind: "main" }, cwd: "/fixture", isIdle: () => true, hasPendingMessages: () => false,
		setTimeout(fn: () => void, ms: number) { const id = ++serial; if (ms === 250) timers.set(id, fn); return id; },
		setInterval() { return ++serial; },
		clearTimer(id: number) { timers.delete(id); },
		sessionManager: {
			getSessionId: () => session, getSessionFile: () => `/fixture/time_${session}.jsonl`,
			getBranch: () => branch, getLeafId: () => branch.at(-1)?.id ?? null, getLeafEntry: () => branch.at(-1),
			getEntry: (id: string) => branch.find(e => e.id === id),
		},
	};
	handlers.get("session_start")!({}, ctx);
	for (let i = 1; i <= entries.length; i += 1) {
		branch = entries.slice(0, i);
		handlers.get("session_switch")!({}, ctx);
		for (let round = 0; round < 3; round += 1) for (const [id, fn] of [...timers]) { timers.delete(id); fn(); }
		each(JSON.parse(fs.readFileSync(path.join(feedDir, `${session}.json`), "utf8")).turn);
	}
	handlers.get("session_shutdown")!({}, ctx);
}

test("a damaged or unreadable lock file is started again", () => {
	const s = new Session();
	s.user("one");
	read(s);
	const lock = path.join(s.out, "lock.db");
	fs.writeFileSync(lock, "not a database ".repeat(100));
	s.assistant([text("after damage")]);
	assert.deepEqual(said(read(s).units), ["one", "after damage"]);
	fs.chmodSync(lock, 0);
	s.assistant([text("after that")]);
	assert.deepEqual(said(read(s).units), ["one", "after damage", "after that"]);
	assert.equal(fs.statSync(lock).mode & 0o777, 0o600);
});

test("the search by id passes over what it cannot list or read", () => {
	const s = new Session();
	s.user("found");
	const sessions = path.join(root, "bad-agent", "sessions");
	const [closed, dangling, good] = ["a-closed", "b-dangling", "c-good"].map(name => path.join(sessions, name));
	for (const folder of [closed, dangling, good]) fs.mkdirSync(folder, { recursive: true });
	fs.writeFileSync(path.join(sessions, "a-file"), "");
	fs.symlinkSync(path.join(root, "nowhere"), path.join(dangling, "1_sess-1.jsonl"));
	fs.copyFileSync(s.file, path.join(good, "2_sess-1.jsonl"));
	fs.chmodSync(closed, 0);
	const env = { ...process.env, PI_CODING_AGENT_DIR: path.dirname(sessions) };
	const got = spawnSync(process.execPath, [script, "sess-1", s.out], { encoding: "utf8", env });
	fs.chmodSync(closed, 0o700);
	assert.equal(got.status, 0, got.stderr);
	assert.equal(json<Index>(s, "index.json").turns[0].head, "found");
});

test("the search by id looks into a linked project folder", () => {
	const agent = path.join(root, "linked-agent");
	const [older, newer] = [path.join(agent, "sessions", "plain"), path.join(root, "elsewhere")];
	const out = path.join(root, "linked.out");
	for (const [folder, title, time] of [[older, "older", 1000], [newer, "newer", 2000]] as const) {
		const s = new Session();
		s.user(title);
		fs.mkdirSync(folder, { recursive: true });
		fs.copyFileSync(s.file, path.join(folder, "1_sess-1.jsonl"));
		fs.utimesSync(path.join(folder, "1_sess-1.jsonl"), time, time);
	}
	fs.symlinkSync(newer, path.join(agent, "sessions", "linked"), "dir");
	const got = spawnSync(process.execPath, [script, "sess-1", out], { encoding: "utf8", env: { ...process.env, PI_CODING_AGENT_DIR: agent } });
	assert.equal(got.status, 0, got.stderr);
	assert.equal(JSON.parse(fs.readFileSync(path.join(out, "index.json"), "utf8")).turns[0].head, "newer");
});

let failed = 0;
try {
	for (const [name, body] of tests) {
		try {
			await body();
			console.log(`ok   history: ${name}`);
		} catch (err) {
			failed += 1;
			console.log(`FAIL history: ${name}\n${err instanceof Error ? err.stack : err}`);
		}
	}
} finally {
	fs.rmSync(root, { recursive: true, force: true });
}
process.exit(failed === 0 ? 0 : 1);
