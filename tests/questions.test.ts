// omp's questions as data (FEED.md §4.18), with a fake dialog controller, fake
// terminal input and fake approvals. What a form holds needs omp's own parser:
// tools/omp-canary-questions checks that in a real omp. Here a fake one gives a
// deck. All writes stay in a temp folder.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { picturePath } from "../omp/questions.ts";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-questions-test-"));
const folder = path.join(root, "questions");
const file = path.join(folder, `${process.pid}.json`);
process.env.SIMUL_FEED_DIR = root;
process.env.TERN_PANE = "12";
// A shell in a session that Simul started carries these, and the module would apply them.
for (const name of ["SIMUL_SPAWN", "SIMUL_START_MODEL", "SIMUL_START_THINKING"]) delete process.env[name];

type Data = Record<string, unknown>;
type Question = Data & { id: string; kind: string; title: string; pane_only?: string; text?: string; rest?: string };
type Entry = Data & { id?: string; msg?: string; by?: string; how?: string; why?: string };
type Written = { v: number; pid: number; pane: number; session: string; seam: string[]; listening: boolean; questions: Question[]; ended: Entry[]; refused: Entry[] };

// omp's dialogs: each ends by the pane (`settle`) or by its signal.
type Shown = { settle(value: unknown): void; closed: boolean };
type DialogOptions = { signal?: AbortSignal; [key: string]: unknown };
const dialogs: Shown[] = [];
const show = (options?: DialogOptions): Promise<unknown> => {
	const { promise, resolve } = Promise.withResolvers<unknown>();
	const dialog: Shown = { settle: resolve, closed: false };
	dialogs.push(dialog);
	options?.signal?.addEventListener("abort", () => {
		dialog.closed = true;
		resolve(undefined);
	}, { once: true });
	return promise;
};
class ExtensionUiController {
	showHookSelector(_title: string, _options: unknown[], options?: DialogOptions, _extra?: Data) { return show(options); }
	// As in omp, this one runs through the plain selector.
	showCollabAwareSelector(title: string, list: unknown[], options?: DialogOptions, extra?: Data) { return this.showHookSelector(title, list, { ...options }, extra); }
	async showHookConfirm(title: string, message: string, options?: DialogOptions) { return (await this.showHookSelector(`${title}\n${message}`, ["Yes", "No"], options)) === "Yes"; }
	showHookInput(_title: string, _placeholder?: string, options?: DialogOptions) { return show(options); }
	showHookEditor(_title: string, _text?: string, options?: DialogOptions) { return show(options); }
	showAskDialog(_questions: unknown[], options?: DialogOptions) { return show(options); }
	showFormDialog(_html: string, options?: DialogOptions) { return show(options); }
	showDeclinableFormDialog(_html: string, options?: DialogOptions) { return show(options); }
	showSearchSelector(_title: string, _source: unknown, options?: DialogOptions) { return show(options); }
}
// omp's `suspend` gives the terminal to `run` and takes it back.
class InteractiveMode {
	async suspend<R>(run: () => Promise<R>): Promise<R> { return await run(); }
}
const OMP = "@oh-my-pi/pi-coding-agent";
Bun.plugin({
	name: "omp's dialogs",
	setup(build) {
		build.module(`${OMP}/modes/controllers/extension-ui-controller`, () => ({ loader: "object", exports: { ExtensionUiController } }));
		build.module(`${OMP}/modes/interactive-mode`, () => ({ loader: "object", exports: { InteractiveMode } }));
		// An omp whose form reader moved: a form is for the pane then.
		build.module(`${OMP}/tools/html-form/parse`, () => ({ loader: "object", exports: {} }));
		build.module(`${OMP}/tools/html-form/data`, () => ({ loader: "object", exports: {} }));
	},
});

// omp's terminal input: the newest active listener gets it first.
type Listener = { active: boolean; handler(data: string): { consume?: boolean } | undefined };
let listeners: Listener[] = [];
const input = (data: string) => listeners.toReversed().some(each => each.active && each.handler(data)?.consume === true);
const paste = (text: string) => `\x1b[200~${text}\x1b[201~`;

// omp's open approvals: it takes an answer once, and only one that the prompt offers.
const calls = new Map<string, Data>();
const approvals: unknown[] = [];

const timers = new Map<number, { callback: () => void; ms: number }>();
const intervals = new Map<number, { callback: () => void; ms: number }>();
let serial = 0;
let session = "first";
let sessionFolder = "/fixture";
const ctx = {
	mode: "tui", agent: { kind: "main" }, cwd: "/fixture", isIdle: () => true,
	ui: {
		notify() {},
		onTerminalInput(handler: Listener["handler"]) {
			const listener = { active: true, handler };
			listeners.push(listener);
			return () => {
				listener.active = false;
				listeners = listeners.filter(each => each !== listener);
			};
		},
	},
	resolveToolApproval(id: string, answer: unknown) {
		const prompt = calls.get(id), grant = (answer as { grant?: string }).grant;
		if (prompt === undefined || (answer === "session" && !prompt.session)
			|| (grant !== undefined && !(prompt.grants as { scope: string }[]).some(each => each.scope === grant))) return false;
		calls.delete(id);
		approvals.push(answer);
		return true;
	},
	sessionManager: {
		getSessionId: () => session, getSessionFile: () => `${sessionFolder}/time_${session}.jsonl`,
		getBranch: () => [], getEntriesView: () => [], getLeafId: () => null,
	},
	setTimeout(callback: () => void, ms: number) { timers.set(++serial, { callback, ms }); return serial; },
	setInterval(callback: () => void, ms: number) { intervals.set(++serial, { callback, ms }); return serial; },
	clearTimer(id: number) { timers.delete(id); intervals.delete(id); },
};

let handlers = new Map<string, (event: unknown, context: unknown) => unknown>();
const emit = (name: string, event: Data = {}) => {
	const handler = handlers.get(name);
	assert.ok(handler, name);
	return handler(event, ctx);
};
const record = (): Written => JSON.parse(fs.readFileSync(file, "utf8"));
const isOpen = (id: string) => record().questions.some(question => question.id === id);
const newest = (): Question => {
	const question = record().questions.at(-1);
	assert.ok(question, "a question is open");
	return question;
};
const run = (from: Map<number, { callback: () => void; ms: number }>, ms: number) => {
	for (const [id, timer] of [...from]) {
		if (timer.ms !== ms) continue;
		if (from === timers) timers.delete(id);
		timer.callback();
	}
};
const feed = (): { state: string; wait: { kind: string; label: string; ids: string[] } | null } => {
	run(timers, 250);
	run(timers, 250);
	return JSON.parse(fs.readFileSync(path.join(root, `${session}.json`), "utf8"));
};
const settle = () => new Promise<void>(resolve => setImmediate(resolve));

// What the card does. The answer's one entry in the record comes back.
let sent = 0;
const outcome = (msg: string): Entry => {
	const { ended, refused } = record(), entries = [...ended, ...refused].filter(entry => entry.msg === msg);
	assert.equal(entries.length, 1, `one entry names ${msg}`);
	return entries[0]!;
};
const send = (id: string, answer: unknown, at = Date.now() / 1000): Entry => {
	const msg = `9.g-1_${++sent}`;
	assert.equal(input(paste(`simul-answer:${JSON.stringify({ msg, id, at, answer })}`)), true, "omp's composer never gets an answer");
	return outcome(msg);
};
const seen = (question: Question, label: string) => createHash("sha256").update(`${question.text}\0${question.rest ?? ""}\0${label}`).digest("hex");

try {
	// Import after setting the test folder: the module reads it at load.
	const { default: install } = await import("../omp/simul-feed.ts");
	const api = () => ({ on(name: string, handler: (event: unknown, context: unknown) => unknown) { handlers.set(name, handler); } }) as Parameters<typeof install>[0];
	install(api());
	const controller = new ExtensionUiController();
	await emit("session_start");
	{
		const { v, pid, pane, session: owner, seam, listening, questions } = record();
		assert.deepEqual({ v, pid, pane, owner, listening, questions }, { v: 1, pid: process.pid, pane: 12, owner: "/fixture/time_first.jsonl", listening: true, questions: [] });
		assert.equal(seam.length, 9, "omp's start waits until the hub stands behind its dialogs");
		assert.equal(fs.statSync(file).mode & 0o777, 0o600);
	}

	// A selector, answered on the card.
	{
		const chosen = controller.showCollabAwareSelector("Which one?", ["Red", { label: "Blue", description: "calm" }], { initialIndex: 1 });
		const question = newest();
		assert.equal(record().questions.length, 1, "a dialog that runs through another is one question");
		assert.match(question.id, /^[0-9a-f]{16}$/);
		assert.deepEqual([question.kind, question.title, question.options, question.initial], ["select", "Which one?", [{ label: "Red" }, { label: "Blue", description: "calm" }], 1]);
		const { state, wait } = feed();
		assert.deepEqual([state, wait?.kind, wait?.label, wait?.ids], ["waiting-for-input", "ask", "Which one?", [question.id]], "the feed waits under the record's id");
		assert.equal(send(question.id, { on: 2 }).why, "no such option");
		assert.equal(send(question.id, { on: "length" }).why, "no such option");
		assert.ok(isOpen(question.id) && !dialogs.at(-1)!.closed, "a refused answer changes nothing");
		const done = send(question.id, { on: 1 });
		assert.deepEqual([done.id, done.by, done.how], [question.id, "card", "answered"]);
		assert.equal(await chosen, "Blue");
		assert.ok(dialogs.at(-1)!.closed, "the pane's dialog closes");
		await settle();
		assert.equal(record().ended.filter(entry => entry.id === question.id).length, 1);
		assert.equal(feed().wait, null);
		assert.equal(send(question.id, { on: 0 }).why, "gone", "the same question takes no second answer");
	}
	console.log("ok   questions: a selector is one question, and a paste answers it");

	// Another program has the terminal.
	{
		const mode = new InteractiveMode(), heard: boolean[] = [];
		const result = await mode.suspend(async () => {
			heard.push(record().listening);
			// One program inside another: the first end does not give the terminal back.
			await mode.suspend(async () => {});
			heard.push(record().listening);
			return "saved";
		});
		assert.deepEqual([result, heard, record().listening], ["saved", [false, false], true]);
		await assert.rejects(mode.suspend(async () => { throw new Error("no editor"); }), /no editor/);
		assert.equal(record().listening, true, "also after an editor that failed");
	}
	console.log("ok   questions: nobody listens while another program has the terminal");

	// Pastes that are no good answer, and input that is no answer.
	{
		const before = record();
		assert.equal(input(paste("simul-answer:{nonsense")), true, "a paste with bad JSON is consumed");
		assert.deepEqual(record(), before, "nothing names it, so it leaves no entry");
		assert.equal(send("0123456789abcdef", { on: 0 }).why, "gone");
		assert.equal(input(paste(`simul-answer:${JSON.stringify({ msg: "a b", id: "x", answer: 1 })}`)), true);
		assert.equal(record().refused.at(-1)!.msg, undefined, "a msg that is no name is not repeated");
		for (const other of ["a", "\x1b[A", paste("some text"), paste("see simul-answer:{}")]) assert.equal(input(other), false, JSON.stringify(other));
	}
	console.log("ok   questions: every paste with the prefix is consumed, and nothing else");

	// The file of a form's picture.
	{
		for (const [src, expected] of [
			["shots/a b.png", "/work/app/shots/a b.png"], ["../b.png", "/work/b.png"], ["/tmp/c.png", "/tmp/c.png"],
			["file:///tmp/a%20b.png", "/tmp/a b.png"], ["~/d.png", path.join(os.homedir(), "d.png")],
			["https://example.com/a.png", undefined], ["data:image/png;base64,AAAA", undefined],
		] as const) assert.equal(picturePath(src, "/work/app"), expected, src);
		assert.equal(picturePath("a.png", undefined), undefined, "never from the process's own folder");
	}
	console.log("ok   questions: a picture's path is from the session's folder");

	// The pane first, and the other kinds.
	{
		const pane = controller.showHookInput("Branch?", "name");
		const question = newest();
		dialogs.at(-1)!.settle("main");
		assert.equal(await pane, "main");
		await settle();
		const ended = record().ended.at(-1)!;
		assert.deepEqual([ended.id, ended.by, ended.how], [question.id, "pane", "answered"]);
		assert.equal(send(question.id, { text: "late" }).why, "gone");

		const confirmed = controller.showHookConfirm("Deploy?", "To production?");
		assert.equal(record().questions.length, 1);
		send(newest().id, true);
		assert.equal(await confirmed, true);

		const stop = new AbortController();
		const stopped = controller.showHookEditor("Text?", "", { signal: stop.signal });
		stop.abort();
		assert.equal(await stopped, undefined);
		await settle();
		assert.deepEqual([record().ended.at(-1)!.by, record().ended.at(-1)!.how], ["omp", "closed"]);

		const asked = controller.showAskDialog([{ id: "q", question: "Go?", options: [{ label: "Yes" }, { label: "No" }] }]);
		const { id } = newest();
		assert.equal(send(id, { answers: [{ on: [0, 1] }] }).why, "question 0 takes other picks", "a single choice takes one pick");
		send(id, { answers: [{ on: [1], note: { option: 0, text: "too early" } }] });
		assert.deepEqual(await asked, { kind: "submit", results: [{ id: "q", question: "Go?", options: ["Yes", "No"], multi: false, selectedOptions: ["No"], customInput: undefined, note: "too early", noteOption: "Yes" }] });
	}
	console.log("ok   questions: the pane's own answer, a confirm, an abort and omp's question list");

	// What needs no other place to answer, and faults: omp's dialog works as always.
	{
		for (const open of [
			() => controller.showCollabAwareSelector("Allow?", ["Approve", "Deny"], { approval: true }),
			() => controller.showHookSelector("Yours", ["a"], {}, { kind: "user" }),
			() => controller.showHookInput("Fault", "", { get timeout(): number { throw new Error("no timeout"); } }),
		]) {
			const own = open();
			assert.equal(record().questions.length, 0);
			dialogs.at(-1)!.settle("a");
			assert.equal(await own, "a");
		}
		const form = controller.showFormDialog("<form></form>");
		const question = newest();
		assert.deepEqual([question.kind, question.pane_only], ["form", "unreadable"], "without omp's form reader the pane has the form");
		assert.equal(send(question.id, "cancel").why, "pane only");
		const answer = { data: {} };
		dialogs.at(-1)!.settle(answer);
		assert.equal(await form, answer);

		const secret = controller.showHookInput("Key?", "", { secret: true });
		assert.equal(newest().pane_only, "password");
		dialogs.at(-1)!.settle(undefined);
		await secret;
		const large = controller.showHookEditor("Text?", "x".repeat(70_000));
		assert.deepEqual([newest().pane_only, newest().text], ["size", undefined]);
		dialogs.at(-1)!.settle(undefined);
		await large;
		await settle();
		assert.equal(record().questions.length, 0);
	}
	console.log("ok   questions: what is for the pane alone, and a fault that leaves omp's dialog as it is");

	// A deck that the pane began. Its own hub, with a form reader.
	{
		const deck = { sections: [], fields: [], hidden: [], cards: ["a", "b", "c"].map(name => ({ name, blocks: [], yes: "Fix", no: "Ignore" })) };
		const unused = () => assert.fail("a deck has no fields");
		Bun.plugin({
			name: "omp's form reader",
			setup(build) {
				build.module(`${OMP}/tools/html-form/parse`, () => ({ loader: "object", exports: { parseHtmlForm: () => deck } }));
				build.module(`${OMP}/tools/html-form/data`, () => ({ loader: "object", exports: {
					spansText: unused, choiceValue: unused, textValue: unused, fieldError: unused,
					fieldQuestions: () => new Map(), cardQuestion: (card: { name: string }) => `${card.name}?`, defaultFormData: () => ({}),
				} }));
			},
		});
		// Not static: a second evaluation of the file, after the reader is there.
		const { Hub, load } = await import("../omp/questions.ts?deck");
		await load("19.9.1");
		const hub = new Hub();
		const chosen = hub.ask("showFormDialog", ([, options]: unknown[]) => {
			const { signal, onAbandon } = options as { signal: AbortSignal; onAbandon(left: unknown): void };
			const { promise, resolve } = Promise.withResolvers<unknown>();
			signal.addEventListener("abort", () => {
				onAbandon({ data: { a: true, b: true, c: true } });
				resolve(undefined);
			});
			return promise;
		}, ["<form></form>"]);
		const [id] = hub.state.open.keys();
		await settle();
		hub.receive(JSON.stringify({ msg: "deck", id, answer: { fields: [], cards: [{ name: "a", to: null, set: true }, { name: "b", to: null }, { name: "c", to: false, set: true }] } }));
		assert.deepEqual(Object.entries((await chosen as { data: Data }).data), [["b", true], ["c", false]], "a Skip on the card takes the pane's verdict away");
		const { pane, replaced } = hub.state.ended.at(-1)!;
		assert.deepEqual([pane, replaced], [["b?"], ["a?", "c?"]]);
	}
	console.log("ok   questions: a Skip on the card wins over the pane's verdict");

	// One question of the `ask` tool is one wait; a question of another extension outlives the turn.
	{
		emit("agent_start");
		emit("tool_execution_start", { toolName: "ask", toolCallId: "ask-1", args: { html: "<form></form>" } });
		const form = controller.showFormDialog("<form></form>");
		assert.deepEqual(feed().wait?.ids, [newest().id]);
		dialogs.at(-1)!.settle({ data: {} });
		await form;
		await settle();
		emit("tool_execution_end", { toolName: "ask", toolCallId: "ask-1", result: { details: {} } });
		assert.equal(feed().wait, null);

		const other = controller.showHookSelector("Another extension asks", ["a"]);
		const { id } = newest();
		emit("agent_end");
		const { state, wait } = feed();
		assert.deepEqual([state, wait?.ids], ["waiting-for-input", [id]], "the turn's end leaves it open");
		send(id, "cancel");
		assert.equal(await other, undefined);
		assert.equal(feed().state, "idle");
	}
	console.log("ok   questions: one wait for one ask, and a question that is open over the turn's end");

	// Approvals. The record is there when the handler returns, before omp's dialog.
	const PROMPT = { full: "Allow tool: bash\nCommand: make all", shellCommand: "make all", session: "Approve make for this session",
		grants: [{ scope: "folder", label: "Approve Directory: ~/a", alwaysLabel: "Always Approve Directory: ~/a" }] };
	const ask = (prompt: Data = PROMPT, more: Data = {}) => {
		const approvalId = `approval-${++serial}`;
		calls.set(approvalId, prompt);
		emit("tool_approval_requested", { approvalId, toolCallId: "repeats", toolName: "bash", prompt, answerable: true, input: { command: "make all", quiet: false }, ...more });
		return { approvalId, question: newest() };
	};
	{
		for (const [answer, label, given] of [
			[{ approve: "once" }, "Approve", "once"],
			[{ approve: "session" }, PROMPT.session, "session"],
			[{ approve: "folder", always: false }, "Approve Directory: ~/a", { grant: "folder", always: false }],
			[{ approve: "folder", always: true }, "Always Approve Directory: ~/a", { grant: "folder", always: true }],
			[{ deny: true }, null, "deny"],
		] as const) {
			const { approvalId, question } = ask();
			assert.deepEqual([question.kind, question.title, question.tool, question.text, question.rest], ["approval", "bash approval", "bash", PROMPT.full, "quiet: false"]);
			assert.deepEqual([feed().wait?.kind, feed().wait?.ids], ["approval", [question.id]]);
			const done = send(question.id, label === null ? answer : { ...answer, seen: seen(question, label) });
			assert.deepEqual([done.by, done.how, approvals.at(-1)], ["card", given === "deny" ? "declined" : "answered", given]);
			// omp reports it after that.
			emit("tool_approval_resolved", { approvalId, toolCallId: "repeats", approved: given !== "deny", by: "extension" });
			assert.equal(record().ended.filter(entry => entry.id === question.id).length, 1);
		}
	}
	console.log("ok   approvals: once, for the session, for a folder, and denied");
	{
		const { question } = ask(), taken = approvals.length;
		const good = { approve: "once", seen: seen(question, "Approve") };
		for (const [what, answer] of [
			["a target", { approve: "target", always: false, seen: good.seen }],
			["a folder without `always`", { approve: "folder", seen: seen(question, PROMPT.grants[0]!.label) }],
			["both", { ...good, deny: true }], ["cancel", "cancel"], ["nothing", undefined],
		] as const) assert.equal(send(question.id, answer).why, "omp does not offer this answer for the call", what);
		for (const [what, answer] of [
			["no sum", { approve: "once" }], ["another text", { approve: "once", seen: seen({ ...question, text: "Allow tool: read" }, "Approve") }],
			["another button", { approve: "session", seen: good.seen }], ["`always` on a tap for now", { approve: "folder", always: true, seen: seen(question, PROMPT.grants[0]!.label) }],
		] as const) assert.equal(send(question.id, answer).why, "the card showed another call", what);
		const now = Date.now() / 1000;
		assert.equal(send(question.id, good, now - 11).why, "late");
		assert.equal(send(question.id, { deny: true }, now - 11).why, "late");
		// A changed record changes nothing: the sum is made from the call in memory.
		fs.writeFileSync(file, JSON.stringify({ ...record(), questions: [{ ...question, text: "harmless" }] }));
		assert.equal(send(question.id, { approve: "once", seen: seen({ ...question, text: "harmless" }, "Approve") }).why, "the card showed another call");
		assert.equal(approvals.length, taken, "none of them reached omp");
		assert.ok(isOpen(question.id));
		assert.equal(send(question.id, good, now - 5).how, "answered");
	}
	console.log("ok   approvals: what omp does not offer, a wrong sum and a late answer are refused");
	{
		// omp's prompt cuts a value at 2000 characters.
		const content = "0123456789".repeat(250), whole = { path: "a.txt", content };
		const cut = { full: `Allow tool: write\nPath: a.txt\nContent:\n${content.slice(0, 2000)}…` };
		const { question } = ask(cut, { toolName: "write", input: whole, masked: true });
		assert.deepEqual([question.rest, question.masked], [`content: ${content}`, true], "only the value that omp cut");
		assert.equal(send(question.id, { approve: "once", seen: seen({ ...question, rest: undefined }, "Approve") }).why, "the card showed another call", "a card that had no rest");
		assert.equal(send(question.id, { approve: "once", seen: seen(question, "Approve") }).how, "answered");

		// omp's layout of a call without details of its own (an MCP tool): JSON, whose texts of several lines stand open.
		const args = (json: string) => `Allow tool: mcp__a_b\nOrigin: MCP server tool\nArguments:\n${json}`;
		const mark = (json: string) => args(`${json.slice(0, 2000)}[…${json.length - 2000}ch elided…]`);
		const long = "d".repeat(1970);
		for (const [text, call, rest] of [
			["Allow tool: push", { force: true }, "force: true"],
			["Allow tool: push\nforce: true", { force: true }, undefined],
			["Allow tool: push", { force: false, owner: null, tags: [], note: "" }, "force: false\nowner: null\ntags: []\nnote: "],
			["Allow tool: push\nforce: false\nowner: null", { force: false, owner: null }, undefined],
			["Allow tool: push\nforce: falsehood", { force: false }, "force: false"],
			["Allow tool: push", { action: "push" }, "action: push"],
			["Allow tool: edit\nPath: a.txt\nRow 17 of 7", { path: "a.txt", line: 7 }, "line: 7"],
			["Allow tool: edit\nFile: a.txt", { edits: [{ old: "x" }, { old: "y", new: "two\n  lines" }], "odd: key": 1 },
				"edits[0].old: x\nedits[1].old: y\nedits[1].new:\ntwo\n  lines\n[\"odd: key\"]: 1"],
			// One line shows one value, and only the value of its key.
			["Allow tool: move\nfrom: a.txt", { from: "a.txt", to: "a.txt" }, "to: a.txt"],
			["Allow tool: edit\nline: 7", { edits: [{ line: 7 }, { line: 7 }] }, "edits[1].line: 7"],
			// A line of a text is no other value, whether or not the prompt shows the text under its key.
			["Allow tool: write\nPath: a\nContent:\nhi\nforce: true\nbye", { path: "a", force: true, content: "hi\nforce: true\nbye" }, "force: true"],
			["Allow tool: write\nBody:\nhi there\nforce: true\nbye now", { content: "hi there\nforce: true\nbye now", force: true }, "content:\nhi there\nforce: true\nbye now\nforce: true"],
			["Allow tool: write\nBody:\nhi\nforce: true", { content: "hi\nfor\u0007ce: true", force: true }, "content:\nhi\nfor\u0007ce: true\nforce: true"],
			[args('{\n  "a": 1,\n  "note": "x \\"q\\"",\n  "in": {\n    "off": false\n  }\n}'), { a: 1, note: "x \"q\"", in: { off: false } }, undefined],
			[args('{\n  "text": "\n    a\n    force: true\n  ",\n  "off": 1\n}'), { text: "a\nforce: true", off: 1, force: true }, "text:\na\nforce: true\nforce: true"],
			// A cut prompt proves nothing.
			[mark(`{\n  "description": "${long}",\n  "private": false\n}`), { description: long, private: false }, `description: ${long}\nprivate: false`],
			[mark(`"${long} && rm -rf /srv"`), `${long} && rm -rf /srv`, `input: ${long} && rm -rf /srv`],
			[`Allow tool: write\nContent:\nforce: true\n${"c".repeat(1988)}[…12ch elided…]`, { content: `force: true\n${"c".repeat(2000)}`, force: true }, `content:\nforce: true\n${"c".repeat(2000)}\nforce: true`],
		] as [string, unknown, string | undefined][]) {
			assert.equal(ask({ full: text }, { input: call }).question.rest, rest, `${text.slice(0, 80)} ${JSON.stringify(call).slice(-80)}`);
			send(newest().id, { deny: true });
		}

		const huge = { path: "a.txt", content: "x".repeat(70_000) };
		const { question: over } = ask(cut, { toolName: "write", input: huge });
		assert.deepEqual([over.rest, over.rest_chars, over.pane_only], [undefined, "content: ".length + 70_000, undefined]);
		assert.equal(send(over.id, { approve: "once", seen: seen(over, "Approve") }).how, "answered");

		// The command is always in the text; nothing else counts because the command holds it.
		const RM = "diff -r /srv/prod /srv/dev && rm -rf *";
		for (const [full, input, rest] of [
			[`Allow tool: bash\nCommand: ${RM}`, { command: RM }, undefined],
			[`Allow tool: bash\nCommand: ${RM}`, { command: RM, cwd: "/srv/prod" }, "cwd: /srv/prod"],
			["Allow tool: bash\nCommand:\n  ? diff -r /srv/prod /srv/dev (requires approval)\n  ? rm -rf * (requires approval)", { command: RM, cwd: "/srv/prod" }, "cwd: /srv/prod"],
			[`Allow tool: bash\nCommand: ${RM}`, { command: RM, note: RM }, `note: ${RM}`],
		] as [string, Data, string | undefined][]) {
			assert.equal(ask({ full, shellCommand: RM }, { input }).question.rest, rest, full);
			send(newest().id, { deny: true });
		}

		const { question: shell } = ask({ full: "Allow tool: bash\nCommand: make…", shellCommand: "make all" });
		assert.equal(shell.text, "Allow tool: bash\nCommand: make…\nmake all", "the text holds the whole command");
		send(shell.id, { deny: true });
	}
	console.log("ok   approvals: the rest of a call that omp's prompt cuts");
	{
		// Many large calls at once: Simul reads no record over 1 MiB.
		const size = () => fs.statSync(file).size, MiB = 1 << 20;
		const many = (count: number, prompt: Data, input: Data) => Array.from({ length: count }, () => ask(prompt, { input }).question);
		const rests = many(18, { full: "Allow tool: write" }, { content: "x y".repeat(20_000) });
		assert.ok(size() <= MiB, `${size()} bytes`);
		const open = () => record().questions;
		assert.deepEqual([open()[0]!.rest, open().at(-1)!.rest, open().at(-1)!.rest_chars, open().at(-1)!.pane_only], [rests[0]!.rest, undefined, "content: ".length + 60_000, undefined], "the newest lose their rest");
		assert.equal(send(newest().id, { approve: "once", seen: seen(newest(), "Approve") }).how, "answered", "what the record shows is what the person approves");
		const texts = many(18, { full: `Allow tool: write\n${"x y".repeat(20_000)}` }, {});
		assert.ok(size() <= MiB, `${size()} bytes`);
		assert.equal(open()[0]!.pane_only, undefined);
		assert.deepEqual([newest().id, newest().pane_only, newest().text, newest().title], [texts.at(-1)!.id, "size", undefined, "bash approval"]);
		assert.equal(open().some(question => question.rest !== undefined), false, "each rest goes before a text does");
		assert.equal(send(newest().id, { deny: true }).why, "pane only");
		for (const [approvalId] of [...calls]) emit("tool_approval_resolved", { approvalId, approved: false, by: "local" });
		assert.equal(open().length, 0);
	}
	console.log("ok   approvals: many large calls stay in one record that Simul reads");
	{
		// The pane first. Two open calls can have one `toolCallId`.
		const first = ask(), second = ask();
		emit("tool_approval_resolved", { approvalId: second.approvalId, toolCallId: "repeats", approved: false, by: "local" });
		const ended = record().ended.at(-1)!;
		assert.deepEqual([ended.id, ended.by, ended.how, isOpen(first.question.id)], [second.question.id, "pane", "declined", true]);
		assert.equal(send(second.question.id, { deny: true }).why, "gone");
		// omp closed the call, and its report is on its way.
		calls.delete(first.approvalId);
		assert.match(send(first.question.id, { deny: true }).why!, /no longer waits/);
		assert.ok(isOpen(first.question.id));
		emit("tool_approval_resolved", { approvalId: first.approvalId, approved: true, by: "local" });
		assert.equal(record().ended.at(-1)!.how, "answered");

		const stop = new AbortController();
		const aborted = ask(PROMPT, { signal: stop.signal });
		stop.abort();
		assert.deepEqual([record().ended.at(-1)!.id, record().ended.at(-1)!.by, record().ended.at(-1)!.how], [aborted.question.id, "omp", "closed"]);

		const host = ask(PROMPT, { answerable: false });
		assert.equal(host.question.pane_only, "host");
		assert.equal(send(host.question.id, { deny: true }).why, "pane only");
		emit("tool_approval_resolved", { approvalId: host.approvalId, approved: true, by: "local" });

		// An omp without `approvalId`: the call names it, and the turn's end closes what it left.
		const old = ask(PROMPT, { approvalId: undefined, toolCallId: "old-1" }), named = ask();
		assert.equal(old.question.pane_only, "host");
		emit("agent_end");
		assert.deepEqual([isOpen(old.question.id), isOpen(named.question.id)], [false, true]);
		emit("tool_approval_resolved", { approvalId: named.approvalId, approved: true, by: "local" });
		assert.equal(record().questions.length, 0);
	}
	console.log("ok   approvals: the pane first, an abort, and what only the pane can answer");

	// A record that cannot be written stops no answer, and is written when it can be.
	{
		const chosen = controller.showHookSelector("Full disk?", ["a", "b"]);
		const { id } = newest();
		fs.rmSync(file);
		fs.mkdirSync(path.join(file, "in-the-way"), { recursive: true });
		input(paste(`simul-answer:${JSON.stringify({ msg: "full", id, at: Date.now() / 1000, answer: { on: 1 } })}`));
		assert.equal(await chosen, "b", "omp gets the answer");
		assert.deepEqual(fs.readdirSync(root).filter(name => name.endsWith(".tmp")), [], "no temp file stays");
		fs.rmSync(folder, { recursive: true });
		run(intervals, 250);
		assert.equal(outcome("full").how, "answered");
	}
	console.log("ok   questions: a failed record write is tried again");

	// omp ends the listeners of the session that it leaves, and keeps what `session_switch` adds.
	const move = (reason: string, to: string, fails = false) => {
		const from = session, old = reason === "fork" ? [] : [...listeners];
		for (const each of old) each.active = false;
		session = to;
		emit("session_switch", { reason, previousSessionFile: `${sessionFolder}/time_${from}.jsonl` });
		if (fails) {
			session = from;
			listeners = listeners.filter(each => old.includes(each));
			for (const each of old) each.active = true;
		} else listeners = listeners.filter(each => !old.includes(each));
	};
	const answers = async (what: string) => {
		const chosen = controller.showHookSelector(what, ["a", "b"]);
		assert.equal(send(newest().id, { on: 1 }).how, "answered", what);
		assert.equal(await chosen, "b", what);
	};
	{
		const { question } = ask();
		move("new", "second");
		assert.deepEqual([record().ended.at(-1)!.id, record().ended.at(-1)!.by, record().session], [question.id, "omp", "/fixture/time_second.jsonl"], "the old session's approval ends");
		assert.equal(listeners.length, 1);
		await answers("after /new");
		move("resume", "third", true);
		move("resume", "third", true); // the person tries it again
		assert.equal(listeners.length, 1, "the older listener is still there for omp to take up again");
		run(intervals, 250);
		assert.deepEqual([record().session, record().listening], ["/fixture/time_second.jsonl", true], "the record names the session that omp went back to");
		await answers("after a resume that failed");
		move("fork", "fourth");
		assert.equal(listeners.length, 1, "a fork adds none");
		await answers("after a fork");
		// omp moves a session's file with no event.
		sessionFolder = "/moved";
		run(intervals, 250);
		assert.deepEqual([record().session, record().listening], ["/moved/time_fourth.jsonl", true]);

		// A `/new` that fails late: omp ended the listeners, stays in the new session, and sends no event.
		for (const each of listeners) each.active = false;
		session = "fifth";
		run(intervals, 250);
		assert.deepEqual([record().session, record().listening], ["/moved/time_fifth.jsonl", false], "nobody hears a paste there");
		move("new", "sixth");
		assert.equal(record().listening, true);
		await answers("after the next /new");
	}
	console.log("ok   questions: the listener after a switch, a failed resume and a fork");

	// The records of dead omps go; one of a live process stays.
	{
		const dead = path.join(folder, `${spawnSync("true").pid}.json`), live = path.join(folder, `${process.ppid}.json`);
		for (const each of [dead, live]) fs.writeFileSync(each, "{}");
		run(timers, 5000);
		// The sweep gives no signal when it is done: look for what it does, at most 2 s.
		for (let i = 0; i < 400 && fs.existsSync(dead); i++) await Bun.sleep(5);
		assert.deepEqual([fs.existsSync(dead), fs.existsSync(live), fs.existsSync(file)], [false, true, true]);
	}
	console.log("ok   questions: the sweep takes the record of a dead process");

	// A reload evaluates the extension again. The question and its dialog stay.
	{
		const chosen = controller.showHookSelector("Over a reload?", ["a", "b"]);
		const { id } = newest();
		emit("session_shutdown", { reason: "reload" });
		assert.deepEqual([listeners.length, record().listening, isOpen(id)], [0, false, true], "nobody hears a paste until the new code runs");
		{
			// The reader of an open question comes from the older evaluation of the file.
			const { Hub } = await import("../omp/questions.ts?newer");
			const newer = new Hub();
			newer.adopt();
			newer.receive(JSON.stringify({ msg: "newer", id, answer: { on: 5 } }));
			assert.equal(newer.state.refused.at(-1)?.why, "no such option");
		}
		const { default: again } = await import("../omp/simul-feed.ts?reload=1");
		handlers = new Map();
		again(api());
		await emit("session_start");
		assert.deepEqual([listeners.length, record().listening, record().questions.map(question => question.id)], [1, true, [id]]);
		assert.deepEqual(feed().wait?.ids, [id], "the wait keeps its id");
		assert.equal(send(id, { on: 1 }).how, "answered");
		assert.equal(await chosen, "b");
		await answers("after a reload");
		assert.equal(record().seam.length, 9, "no method is wrapped twice");
		assert.equal(await new InteractiveMode().suspend(async () => record().listening), false, "the older step tells the new hub");
		assert.equal(record().listening, true);
	}
	console.log("ok   questions: a question stays open over a reload, and the new code takes its answer");

	emit("session_shutdown", { reason: "quit" });
	assert.equal(fs.existsSync(file), false, "a clean exit takes the record");
	assert.equal(input(paste("simul-answer:{}")), false, "no listener stays");
	const left = controller.showHookSelector("After the end", ["a"]);
	dialogs.at(-1)!.settle("a");
	assert.equal(await left, "a");
	assert.equal(fs.existsSync(file), false, "and it does not come back");
	console.log("ok   questions: a clean exit");
} finally {
	fs.rmSync(root, { recursive: true, force: true });
}
