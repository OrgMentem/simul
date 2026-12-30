// The conversation of an omp session, as a small index and pages that Simul
// reads with `tern.fs.read`. A card must not read a session file itself: it can
// hold hundreds of megabytes, most of it tool output.
//
//   BUN_BE_BUN=1 omp omp/history.ts SESSION OUTDIR [--outline FILE]
//   BUN_BE_BUN=1 omp omp/history.ts SESSION OUTDIR --unit ID --outline FILE
//
// SESSION is the session file's path, or its id (no `/`). FILE is the feed's
// outline of the session: give it with every call that has one, as only it
// knows a rewind that nothing followed yet.
//
// OUTDIR holds `index.json`, the pages `p-<page id>.json` it names,
// `state.json`, which lets the next run read only what was appended and holds no
// conversation text, and `lock.db`, held while a run works. `--unit` adds the
// whole of one unit (`u-<unit id>.json`); a later refresh writes it again when
// the unit changed, and drops it with its unit.
// The conversation starts after the last `/clear`, and its turns follow the
// feed writer's rules (turns.ts, FEED.md §4.3), with one more: an omp message
// from another process opens a turn also when nothing tells that it woke omp.
//
// index.json: { schema, session, leaf, last, skip?, turns, pages: { id, first,
// last, bytes }[] }. `last` is the newest user-role message on the branch, "" for
// none. `skip`: how many of the oldest turns a very long conversation leaves out
// of `turns`; `pages` then holds only what a listed turn needs, and every `n`
// stays as it is.
// A turn: { n, id, at, who, from?, msg?, to?, head, said?, steps, edits,
// unsure?, ended?, answers?, compactions?, joined?, page }. `who` is "you",
// "agent" or "guest"; `from` names the agent or the guest; `msg` is the id of
// the omp message that opened it, the feed's `turn.start_irc.id`; `said` is how
// its last complete reply begins; `answers`, `compactions` and `joined`
// (prompts of other agents that it took while it ran) count its units, each
// absent for 0.
// A page is a list of units { k, n, id }:
//   prompt { at, who, from?, to?, text, images?, more?, steps?, edits? }
//   answers { at, to, items: { q, a[] }[], timed_out?, cancelled?, steps?, edits? }
//   text { text, full? } (`full`: the reply that ends the turn, or that asks)
//   work { calls, thoughts, failed, kinds: [name, count][], took?, revision? }
//     `revision`: the last entry that changed the steps after the first message
//   compaction { at, title, method?, tokens?, after?, to?, steps?, edits? }
//     `tokens`: before; `after`: omp's estimate after the rewrite
//   after { at, kinds, to?, steps?, edits? }: omp went on after a complete reply
// `steps` and `edits` are those of the turn before the unit, absent for 0.
// `edits` counts edited files, as the outline does: one call can edit several,
// and a call that omp skipped edited none.
// `to` is where a rewind to the item goes: absent for the item itself (omp
// goes before a message of yours and gives it back), else the entry to go to,
// or false when there is none.
//
// Every file but state.json is for Tern, whose reader refuses half a character.

import { Database } from "bun:sqlite";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash } from "node:crypto";
import {
	addKind, agentsOf, answerRows, ASK_CANCELLED, callItem, compactionFields, compactionTitle, countKind, editOf, endsTurn, entryAt, guestOf, haltOf, hiddenPrompt,
	inputPaths, ircOpening, isEmpty, joinsTurn, line, narrationOf, NON_WS, num, obj, OMP_USER_INTERRUPT, outputTail, passwordNames, promptEnv,
	PROVIDER_REFUSAL, str, targetOf, textOf, thoughtItem, TOOL_CHARS,
	type AnswerRow, type CompactionFields, type Halt, type Obj, type StreamItem,
} from "./turns.ts";

const SCHEMA = 2; // index.json
const STATE_VERSION = 9; // state.json: raise it when a fact or a page's shape changes
const PAGE_BYTES = 16384;
// What a unit weighs on a page besides its text, so runs of steps fill pages too.
const UNIT_BYTES = 64;
const PROMPT_BYTES = 8192;
// The rows of the turns and their share of the page list, above which the oldest
// turns leave the index, SKIP_STEP at a time so that the cut moves seldom. A
// shorter conversation than ROWS_MEASURED cannot reach it and is not measured.
const INDEX_BYTES = 3 << 20;
const SKIP_STEP = 500;
const ROWS_MEASURED = 2000;
const PAGE_ID_BYTES = 48; // a row's `page`
const PAGE_ENTRY_BYTES = 96; // a page in the list
const HEAD_CHARS = 140;
const ITEMS_MAX = 200; // the items of a run of steps that `--unit` writes
const CHUNK = 4 << 20;
const TAIL_BYTES = 1024; // the bytes before the offset that must not change between runs
const LOCK_WAIT_MS = 10_000;

type Author = "you" | "agent" | "guest"; // who wrote a prompt
type Flags = { attribution?: "agent"; synthetic?: true; steering?: true }; // what the turn rule reads of a message
// A call of an assistant message: its short id and the kind it counts as, then
// the agents it starts when more than one.
type Call = [key: string, kind: string, agents?: number];
// One block of an assistant message: a text (its block number and bytes), or a
// run of thinking and tool calls (block number, thoughts, calls).
type Part = [block: number, bytes: number] | [block: number, thoughts: number, calls: Call[]];
// A tool result: the short id of its call, when it came (ms), then 1 for
// an error (with how omp stopped it), or the job id if it runs on.
type Result = [key: string, at: number, outcome?: 1 | string, halt?: Halt];
// The call's own result stays at `node` even after its job ends.
type Outcome = { node: number; at: number; failed: boolean; halt?: Halt; bg?: string; job_end?: number; jobNode?: number };
// Where a rewind goes: an entry, or nowhere.
type To = string | false;

// What one entry means for the pages, without its texts. 0: an entry that is no
// message.
type Fact =
	| 0
	| Result
	| { k: "user"; at: number | null; bytes: number; m: Flags; env?: 1; guest?: 1; irc?: 1; role?: 1; msg?: string }
	| { k: "assistant"; at: number | null; stop: unknown; byUser?: 1; empty?: 1; full?: 1; parts: Part[]; calls: number; steps: number; edits?: [key: string, files: number][]; asks?: [string, string[]][] }
	| { k: "answers"; at: number | null; key: string; bytes: number; cancelled?: 1 }
	| { k: "compaction"; at: number | null; bytes: number }
	// A message that is no prompt: `kind` says why omp went on; `join`: you told
	// omp to go on, so what waited goes with it.
	// `user`: a custom message that omp gives you, so a rewind to it goes before it.
	| { k: "hidden"; kind?: string; join?: 1; user?: 1; jobs?: [id: string, failed: boolean][]; at?: number }
	| { k: "refusal" }
	| { k: "reset" };

// The texts of one entry, read from its line when a page needs them.
type Body =
	| { k: "user"; text: string; who: Author; from?: string; images: number }
	| { k: "assistant"; texts: Map<number, string> }
	| { k: "answers"; details: unknown }
	| ({ k: "compaction"; title: string } & CompactionFields);

type Node = [id: string, parent: string | null, offset: number, length: number, fact: Fact];

type State = {
	v: number; ino: number; offset: number; tail: string; session: string;
	leaf: string | null; // where the file's branch ends, by omp's rule
	own: string | null; // the newest entry that names no other leaf: omp's fallback
	newest: string; // the latest entry timestamp (ISO)
	nodes: Node[];
	pages: [signature: string, id: string, bytes: number][];
	said: [turn: string, entry: string][]; // the reply each turn's `said` came from
	index: string; // the hash of the index these go with
};

// The calls and thoughts of one message in a run of steps.
type Run = { node: number; block: number; thoughts: number; calls: Call[] };

type Unit = {
	k: "prompt" | "answers" | "text" | "work" | "compaction" | "after";
	n: number; id: string;
	node: number; // the first entry it comes from
	block: number;
	bytes: number; // its weight on a page
	steps: number; edits: number; // of its turn, before it
	at?: number | null;
	to?: To;
	full?: 1;
	kinds?: string[];
	work?: Run[];
	passwords?: string[]; // the form in effect when these answers arrived
	revision?: string; // for a requested run, from the page tally
};

type Turn = {
	n: number; node: number; // its prompt's entry; -1 for what came before the first prompt
	at: number | null; who: Author; to?: To;
	steps: number; editCalls: [call: Call, node: number, files: number][];
	edits: number; // edited files, once every result is in
	ended?: "aborted" | "error";
	said: number; // the entry of its last complete reply with text, -1 for none
	answers: number; compactions: number; joined: number;
	unit: number; // its first unit
};

type IndexTurn = {
	n: number; id: string | null; at: number | null; who: Author; from?: string; msg?: string; to?: To;
	head: string; said?: string; steps: number; edits: number; unsure?: true; ended?: "aborted" | "error";
	answers?: number; compactions?: number; joined?: number; page: string;
};
type IndexPage = { id: string; first: number; last: number; bytes: number };
type Index = { schema: number; session: string; leaf: string | null; last: string; skip?: number; turns: IndexTurn[]; pages: IndexPage[] };

// Reading the session ---------------------------------------------------------

const TYPE_KEY = Buffer.from('{"type":"');
const COMPACTION = Buffer.from('compaction"');
const ID_KEY = Buffer.from(',"id":"');
const PARENT_KEY = Buffer.from(',"parentId":');
const STAMP_KEY = Buffer.from(',"timestamp":"');
const ACTIVE_KEY = Buffer.from('"activeLeafId":');
const ROLE_KEY = Buffer.from('"message":{"role":"');
const TOOL_KEY = Buffer.from('"toolName":"');
const ASYNC_KEY = Buffer.from('"async":');
const CALL_KEY = Buffer.from('"toolCallId":"');
const ERROR_KEY = Buffer.from('"isError":');
// What `haltOf` reads: a failed result with none of these is a failure.
const HALT_MARKS = ['"__synthetic":true', '"__interrupted":true', "Tool was not executed because the run was aborted"].map(mark => Buffer.from(mark));
const CUSTOM_KEY = Buffer.from('"customType":"');
const USER_GOES_ON = Buffer.from('"userInitiated":true');
const USER_MESSAGE = Buffer.from('"attribution":"user"');
const PRESERVE_KEY = Buffer.from(',"preserveData":');
const DETAILS_KEY = Buffer.from(',"details":');
const BEFORE_KEY = Buffer.from(',"tokensBefore":');
const METHOD_KEY = Buffer.from(',"method":');
const AFTER_KEY = Buffer.from(',"tokensAfter":');

function has(b: Buffer, at: number, key: Buffer): boolean {
	return at >= 0 && at + key.length <= b.length && b.compare(key, 0, key.length, at, at + key.length) === 0;
}

type Envelope = { type: string; id: string; parent: string | null; stamp: string };

// The type, id, parent and time of an entry without parsing it. omp writes them
// at the head of a message line and after the data of a custom one. Null for a
// line that is no entry (the title slot, the header).
function envelope(b: Buffer): Envelope | null {
	if (has(b, 0, TYPE_KEY)) {
		const quote = b.indexOf(34, TYPE_KEY.length);
		const type = b.toString("latin1", TYPE_KEY.length, quote);
		if (type === "session" || type === "title") return null;
		let idAt = quote + 1;
		let idEnd = has(b, idAt, ID_KEY) ? b.indexOf(34, idAt + ID_KEY.length) : -1;
		let parentAt = idEnd + 1;
		if (idEnd < 0 || !has(b, parentAt, PARENT_KEY)) {
			// The last `parentId`: data before the envelope may hold the same keys.
			parentAt = b.lastIndexOf(PARENT_KEY);
			if (parentAt < 0) return null;
			idEnd = parentAt - 1;
			idAt = b.lastIndexOf(34, idEnd - 1) + 1 - ID_KEY.length;
		}
		if (b[idEnd] === 34 && has(b, idAt, ID_KEY)) {
			const value = parentAt + PARENT_KEY.length;
			const parent = b[value] === 34 ? b.toString("latin1", value + 1, b.indexOf(34, value + 1)) : null;
			const after = parent === null ? value + 4 : value + parent.length + 2;
			const stamp = has(b, after, STAMP_KEY) ? b.toString("latin1", after + STAMP_KEY.length, after + STAMP_KEY.length + 24) : "";
			return { type, id: b.toString("latin1", idAt + ID_KEY.length, idEnd), parent, stamp };
		}
	}
	const entry = parse(b);
	const type = str(entry?.type), id = str(entry?.id);
	return entry !== undefined && type !== null && id !== null && "parentId" in entry
		? { type, id, parent: str(entry.parentId), stamp: str(entry.timestamp) ?? "" } : null;
}

function parse(b: Buffer): Obj | undefined {
	try {
		return obj(JSON.parse(b.toString()));
	} catch {
		return undefined;
	}
}

// Calls `each` for every whole line from `from`; returns where the last one
// ends. A line still being written has no newline and waits for the next run.
function scan(fd: number, from: number, size: number, each: (line: Buffer, offset: number) => void): number {
	let buffer = Buffer.allocUnsafe(Math.max(1, Math.min(CHUNK, size - from)));
	let have = 0, pos = from, offset = from;
	while (pos < size) {
		if (have === buffer.length) {
			const grown = Buffer.allocUnsafe(buffer.length * 2);
			buffer.copy(grown, 0, 0, have);
			buffer = grown;
		}
		const got = fs.readSync(fd, buffer, have, Math.min(buffer.length - have, size - pos), pos);
		if (got <= 0) break;
		pos += got;
		have += got;
		let start = 0;
		for (;;) {
			const end = buffer.indexOf(10, start);
			if (end < 0 || end >= have) break;
			each(buffer.subarray(start, end > start && buffer[end - 1] === 13 ? end - 1 : end), offset);
			offset += end + 1 - start;
			start = end + 1;
		}
		if (start > 0) {
			buffer.copy(buffer, 0, start, have);
			have -= start;
		}
	}
	return offset;
}

// A call id, short enough to keep many in the state.
function short(id: string): string {
	return id.length <= 40 ? id : Bun.hash(id).toString(36);
}

// A prompt's text without the transport around another agent's message
// (FEED.md §9, lib/transcript.luau message_body).
function messageBody(text: string): string {
	const newline = text.indexOf("\n");
	const rest = newline < 0 ? "" : text.slice(newline + 1);
	const open = /^<simul-message [^\n]*>\n[^\n]*\n\n/.exec(rest);
	if (open === null) return rest;
	const body = rest.slice(open[0].length);
	const close = body.lastIndexOf("\n</simul-message>");
	return close < 0 ? body : body.slice(0, close);
}

// A prompt cut at a line or word end, and the bytes left out.
function cut(text: string): { text: string; more?: number } {
	if (Buffer.byteLength(text) <= PROMPT_BYTES) return { text };
	const bytes = Buffer.from(text);
	let end = bytes.lastIndexOf(10, PROMPT_BYTES);
	// A break far back would drop most of what fits.
	if (end < PROMPT_BYTES / 2) end = bytes.lastIndexOf(32, PROMPT_BYTES);
	if (end < PROMPT_BYTES / 2) {
		end = PROMPT_BYTES;
		while ((bytes[end] & 0xc0) === 0x80) end -= 1;
	}
	return { text: bytes.toString("utf8", 0, end), more: bytes.length - end };
}

// One row of a reply without its Markdown marks.
function plain(row: string): string {
	return line(row.replace(/^(?:#{1,6}|[-*+>]|\d{1,3}[.)])\s+/, "").replace(/\*\*|`/g, "").replace(/:\s*$/, ""), HEAD_CHARS);
}

// How a reply begins, the line of a turn that is closed: its first line of
// prose, else of a list or a heading. A reply with only code or only a table
// says which.
function gist(reply: string): string | undefined {
	let fence = "", code = false, table = false, other: string | undefined;
	for (let at = 0, end = 0; at < reply.length; at = end + 1) {
		end = reply.indexOf("\n", at);
		if (end < 0) end = reply.length;
		const row = reply.slice(at, Math.min(end, at + 4 * HEAD_CHARS)).trim();
		const mark = /^(?:`{3,}|~{3,})/.exec(row)?.[0];
		if (fence !== "") {
			if (mark !== undefined && mark.startsWith(fence)) fence = "";
		} else if (mark !== undefined) {
			fence = mark;
			code = true;
		} else if (row.startsWith("|")) table = true;
		else if (/^(?:#{1,6}|[-*+]|\d{1,3}[.)])\s/.test(row)) other ??= row;
		else if (row !== "" && !/^([-*_])\1{2,}$/.test(row)) {
			const said = plain(row);
			if (said !== "") return said;
		}
	}
	const said = other === undefined ? "" : plain(other);
	return said !== "" ? said : code ? "A code block" : table ? "A table" : undefined;
}

function rowBytes(rows: AnswerRow[]): number {
	let bytes = 0;
	for (const row of rows) {
		bytes += Buffer.byteLength(row.q);
		for (const answer of row.a) bytes += Buffer.byteLength(answer);
	}
	return bytes;
}

type Read = { fact: Fact; body?: Body };

// A message that opens a turn or joins one, with the words to show.
function prompt(entry: Obj, message: Obj, flags: { env?: 1; guest?: 1; irc?: 1; role?: 1; msg?: string }, text: string, who: Author, from?: string): Read {
	const m: Flags = {};
	if (message.attribution === "agent" || flags.irc) m.attribution = "agent";
	if (message.synthetic === true) m.synthetic = true;
	if (message.steering === true) m.steering = true;
	const images = Array.isArray(message.content) ? message.content.filter(part => obj(part)?.type === "image").length : 0;
	return {
		fact: { k: "user", at: entryAt(entry), bytes: Buffer.byteLength(cut(text).text), m, ...flags },
		body: { k: "user", text, who, from, images },
	};
}

function decode(entry: Obj): Read {
	if (entry.type === "compaction") {
		const title = compactionTitle(typeof entry.summary === "string" ? entry.summary : "");
		return { fact: { k: "compaction", at: entryAt(entry), bytes: Buffer.byteLength(title) },
			body: { k: "compaction", title, ...compactionFields(entry) } };
	}
	// omp's custom messages have an entry type of their own.
	const message = entry.type === "custom_message" ? entry : entry.type === "message" ? obj(entry.message) : undefined;
	if (message === undefined) {
		return { fact: entry.type === "reset_boundary" ? { k: "reset" } : entry.type === "custom" && entry.customType === PROVIDER_REFUSAL ? { k: "refusal" } : 0 };
	}
	// A guest's text is never read as an envelope.
	const guest = guestOf(message);
	if (guest !== undefined) return prompt(entry, message, { guest: 1 }, textOf(message.content), "guest", guest);
	if (message.role === "user") {
		const raw = textOf(message.content);
		const env = promptEnv(raw);
		return env === undefined ? prompt(entry, message, { role: 1 }, raw, "you")
			: prompt(entry, message, { env: 1, role: 1 }, messageBody(raw), "agent", env.from_title || `pane ${env.from_pane}`);
	}
	const irc = ircOpening(message);
	if (irc !== undefined) return prompt(entry, message, { irc: 1, msg: irc.origin.id }, irc.body, "agent", irc.origin.label ?? `Agent ${irc.origin.from}`);
	if (message.role === "assistant") return decodeAssistant(entry, message);
	if (message.role === "toolResult") return decodeResult(entry, message);
	if (message.role === "developer") return { fact: { k: "hidden", kind: "developer", ...(message.userInitiated === true ? { join: 1 } : {}) } };
	// Every custom message says why omp went on.
	const custom = entry.type === "custom_message" || message.role === "custom";
	if (!custom) return { fact: { k: "hidden" } };
	const fact: Extract<Fact, { k: "hidden" }> = { k: "hidden", kind: str(message.customType) ?? "custom" };
	if (message.attribution === "user") fact.user = 1;
	const jobs = fact.kind === "async-result" ? obj(message.details)?.jobs : undefined;
	if (Array.isArray(jobs)) {
		for (const value of jobs) {
			const job = obj(value);
			const id = str(job?.jobId);
			if (id === null || (job?.status !== "completed" && job?.status !== "failed")) continue;
			(fact.jobs ??= []).push([id, job.status === "failed"]);
		}
		if (fact.jobs !== undefined) fact.at = entryAt(entry) ?? undefined;
	}
	return { fact };
}

// A result that is no answer of yours says when its call ended, and how.
function decodeResult(entry: Obj, message: Obj): Read {
	const key = short(str(message.toolCallId) ?? "");
	const at = Date.parse(str(entry.timestamp) ?? "");
	const halt = message.isError === true ? haltOf(message.details, message.content) : undefined;
	const result: Result = message.isError !== true ? [key, at] : halt === undefined ? [key, at, 1] : [key, at, 1, halt];
	if (message.toolName !== "ask") {
		const job = obj(obj(message.details)?.async);
		if (message.isError !== true && job?.state === "running") result[2] = str(job.jobId) ?? "";
		return { fact: result };
	}
	if (message.isError === true) {
		if (textOf(message.content).trim() !== ASK_CANCELLED) return { fact: result };
		return { fact: { k: "answers", at: entryAt(entry), key, bytes: 0, cancelled: 1 }, body: { k: "answers", details: undefined } };
	}
	const rows = answerRows(message.details, new Set());
	if (rows === null) return { fact: result };
	return { fact: { k: "answers", at: entryAt(entry), key, bytes: rowBytes(rows) }, body: { k: "answers", details: message.details } };
}

function contentOf(message: Obj): unknown[] {
	return typeof message.content === "string" ? [{ type: "text", text: message.content }]
		: Array.isArray(message.content) ? message.content : [];
}

// The words of one block that omp shows you: a text, or narration.
function saidOf(part: Obj): string | null {
	return narrationOf(part) ?? (part.type === "text" && typeof part.text === "string" ? part.text : null);
}

// Whether a call shows in a run of steps: the to-do list and your answers show
// on their own, as in the feed's tally.
function counted(name: string): boolean {
	const kind = name.toLowerCase();
	return name !== "" && kind !== "todo" && kind !== "ask";
}

function decodeAssistant(entry: Obj, message: Obj): Read {
	const content = contentOf(message);
	const parts: Part[] = [];
	const texts = new Map<number, string>();
	const asks: [string, string[]][] = [];
	const editCalls: [string, number][] = [];
	let run: [number, number, Call[]] | undefined;
	let calls = 0, steps = 0, asked = false;
	for (let block = 0; block < content.length; block += 1) {
		const part = obj(content[block]);
		if (part === undefined) continue;
		const said = saidOf(part);
		if (said !== null) {
			if (!NON_WS.test(said)) continue;
			parts.push([block, Buffer.byteLength(said)]);
			texts.set(block, said);
			run = undefined;
			continue;
		}
		if (part.type === "thinking") {
			if (run === undefined) parts.push(run = [block, 0, []]);
			run[1] += 1;
			continue;
		}
		if (part.type !== "toolCall") continue;
		// Steps and edits as the outline counts them: every call.
		steps += 1;
		const key = short(str(part.id) ?? "");
		if (editOf(part, undefined, false) !== "none") editCalls.push([key, Math.max(1, inputPaths(part.arguments).length)]);
		if (typeof part.name !== "string") continue;
		calls += 1;
		const name = line(part.name, TOOL_CHARS);
		const args = obj(part.arguments);
		if (name.toLowerCase() === "ask") {
			asked = true;
			if (typeof part.id === "string") asks.push([key, [...passwordNames(args)]]);
		}
		if (!counted(name)) continue;
		if (run === undefined) parts.push(run = [block, 0, []]);
		const kind = countKind(name, name.toLowerCase() === "write" ? targetOf(args) : null);
		const agents = agentsOf(name, args);
		run[2].push(agents > 1 ? [key, kind, agents] : [key, kind]);
	}
	const stop = message.stopReason;
	return {
		fact: {
			k: "assistant", at: entryAt(entry), stop, parts, calls, steps,
			...(editCalls.length > 0 ? { edits: editCalls } : {}),
			// Read in full: a message that ends the turn, or one that asks you.
			...(endsTurn(stop, calls) || asked ? { full: 1 } : {}),
			...(stop === "aborted" && message.errorMessage === OMP_USER_INTERRUPT ? { byUser: 1 } : {}),
			...(stop === "aborted" && isEmpty(message.content) ? { empty: 1 } : {}),
			...(asks.length > 0 ? { asks } : {}),
		},
		body: { k: "assistant", texts },
	};
}

// omp writes the counts and method before `details` and `preserveData`,
// which can hold megabytes of replay. Parse just the header in that case.
// If a writer put fields later, parse the object rather than mistaking
// nested keys (even another compaction's) for this entry's metadata.
function entryOf(b: Buffer): Obj | undefined {
	if (!has(b, TYPE_KEY.length, COMPACTION) || b.length <= 65536) return parse(b);
	const replay = b.indexOf(PRESERVE_KEY);
	const details = (replay < 0 ? b : b.subarray(0, replay)).indexOf(DETAILS_KEY);
	const cut = details < 0 ? replay : details;
	if (cut < 0) return parse(b);
	try {
		const head = JSON.parse(b.toString("utf8", 0, cut) + "}");
		if (typeof head.summary === "string"
			&& (head.method !== undefined || !b.includes(METHOD_KEY, cut))
			&& (head.tokensAfter !== undefined || !b.includes(AFTER_KEY, cut))
			&& (head.tokensBefore !== undefined || !b.includes(BEFORE_KEY, cut))) return head;
	} catch {
		// A nonstandard entry can have a nested `details` before the summary.
	}
	return parse(b);
}

// The string after `key` in the head of a line, or undefined.
function headString(b: Buffer, key: Buffer): string | undefined {
	const at = b.subarray(0, 2048).indexOf(key);
	if (at < 0) return undefined;
	return b.toString("utf8", at + key.length, b.indexOf(34, at + key.length));
}

// The fact of one line, its texts when the line had to be parsed. Undefined
// for a line that does not parse. Tool output is most of a session file, so a
// line that gives no unit is read by its keys only.
function factOf(b: Buffer, type: string, stamp: string): Read | undefined {
	let custom: string | undefined;
	if (type === "message") {
		const role = b.subarray(0, 600).indexOf(ROLE_KEY);
		// "user", "assistant", "toolResult", "custom", "developer", …
		const first = role < 0 ? "" : String.fromCharCode(b[role + ROLE_KEY.length]);
		// Output can precede the tool name or call id. Only take the fast
		// path when the head actually identifies a non-ask result.
		const tool = first === "t" ? headString(b, TOOL_KEY) : undefined;
		const call = tool !== undefined && tool !== "ask" ? headString(b, CALL_KEY) : undefined;
		if (call !== undefined && !b.includes(ASYNC_KEY)) {
			const key = short(call);
			// The last one is the message's own: `details` comes before it.
			const error = b.lastIndexOf(ERROR_KEY);
			const failed = error >= 0 && b[error + ERROR_KEY.length] === 116; // "true"
			// How omp ended a call that is no failure is in the parsed line only.
			if (!failed) return { fact: [key, Date.parse(stamp)] };
			if (!HALT_MARKS.some(mark => b.includes(mark))) return { fact: [key, Date.parse(stamp), 1] };
		}
		if (first === "d") return { fact: { k: "hidden", kind: "developer", ...(b.includes(USER_GOES_ON) ? { join: 1 } : {}) } };
		if (first === "c") custom = headString(b, CUSTOM_KEY) ?? "custom";
		else if (first === "f" || first === "b") return { fact: { k: "hidden" } };
	} else if (type === "custom_message") custom = headString(b, CUSTOM_KEY) ?? "custom";
	else if (type === "reset_boundary") return { fact: { k: "reset" } };
	else if (type === "custom") {
		// A refusal can follow a long payload. Decode candidates to check
		// the top-level type, not a field of the payload.
		if (!b.includes(PROVIDER_REFUSAL)) return { fact: 0 };
	} else if (type !== "compaction") return { fact: 0 };
	// Found anywhere on the line: a false hit only takes a button away.
	// A custom message can put its output before the type, beyond headString.
	if (custom !== undefined && custom !== "collab-prompt" && custom !== "irc:incoming" && custom !== "async-result"
		&& custom !== "custom") {
		return { fact: { k: "hidden", kind: custom, ...(b.includes(USER_MESSAGE) ? { user: 1 } : {}) } };
	}
	const entry = entryOf(b);
	return entry === undefined ? undefined : decode(entry);
}

// The state -------------------------------------------------------------------

function sha1(data: string | Buffer): string {
	return createHash("sha1").update(data).digest("hex");
}

function tailHash(fd: number, offset: number): string {
	const bytes = Buffer.allocUnsafe(Math.min(TAIL_BYTES, offset));
	fs.readSync(fd, bytes, 0, bytes.length, offset - bytes.length);
	return sha1(bytes);
}

function readIfThere(file: string): string | undefined {
	try {
		return fs.readFileSync(file, "utf8");
	} catch (err) {
		if ((err as NodeJS.ErrnoException).code === "ENOENT") return undefined;
		throw err;
	}
}

function readJson<T>(text: string | undefined): T | undefined {
	if (text === undefined) return undefined;
	try {
		return JSON.parse(text) as T;
	} catch {
		return undefined;
	}
}

// The last run's state when the file is still the one it read: omp replaces the
// file after a compaction (a temp file and a rename), and then all is read again.
function loadState(out: string, fd: number, stat: fs.Stats): State {
	const state = readJson<State>(readIfThere(path.join(out, "state.json")));
	if (state?.v === STATE_VERSION && state.ino === stat.ino && state.offset <= stat.size && state.tail === tailHash(fd, state.offset)) return state;
	return { v: STATE_VERSION, ino: stat.ino, offset: 0, tail: "", session: "", leaf: null, own: null, newest: "", nodes: [], pages: [], said: [], index: "" };
}

// Reads what was appended into `state`. `bodies` keeps the texts of the lines
// parsed now, so a first run parses each line once.
function readAppended(fd: number, size: number, state: State, bodies: Map<number, Body>): void {
	const end = scan(fd, state.offset, size, (b, offset) => {
		if (b[b.length - 1] !== 125 /* } */) return;
		const entry = envelope(b);
		if (entry === null) {
			if (state.session === "" && has(b, 0, TYPE_KEY) && b.toString("latin1", TYPE_KEY.length, TYPE_KEY.length + 8) === 'session"') {
				state.session = str(parse(b)?.id) ?? "";
			}
			return;
		}
		// A large message and its metadata can straddle the leaf marker.
		let active: unknown;
		let read: Read | undefined;
		if (b.includes(ACTIVE_KEY)) {
			const whole = parse(b);
			if (whole === undefined) return;
			active = whole.activeLeafId;
			read = decode(whole);
		} else read = factOf(b, entry.type, entry.stamp);
		if (read === undefined) return;
		if (read.body !== undefined) bodies.set(state.nodes.length, read.body);
		state.nodes.push([entry.id, entry.parent, offset, b.length, read.fact]);
		if (entry.stamp > state.newest) state.newest = entry.stamp;
		// omp's rule: an entry appended off the leaf names the leaf it left in
		// place (null for an empty branch); any other entry is the leaf.
		if (active === undefined) state.leaf = state.own = entry.id;
		else {
			state.leaf = str(active);
			if (active === entry.id) state.own = entry.id;
		}
	});
	if (end !== state.offset) {
		state.offset = end;
		state.tail = tailHash(fd, end);
	}
}

// The branch ------------------------------------------------------------------

type Outline = { session_id?: unknown; leaf?: unknown; at?: unknown; rows?: unknown };

// Where the branch ends. omp writes nothing when you move to an earlier point,
// but the feed's outline file names the leaf then. The outline is written
// after the writer read the branch, so an entry as new as its `at` came later
// and the file knows better; an older one the writer had seen.
function leafOf(state: State, ids: Map<string, number>, outline: Outline | undefined): string | null {
	const leaf = state.leaf !== null && !ids.has(state.leaf) ? state.own : state.leaf;
	if (outline === undefined || (outline.leaf !== null && !(typeof outline.leaf === "string" && ids.has(outline.leaf)))) return leaf;
	const at = num(outline.at);
	return at !== null && !(Date.parse(state.newest) >= Math.round(at * 1000)) ? outline.leaf as string | null : leaf;
}

function branchOf(state: State, ids: Map<string, number>, leaf: string | null): { branch: number[]; broken: boolean } {
	const branch: number[] = [];
	let broken = false;
	for (let id = leaf; id !== null; id = state.nodes[branch[branch.length - 1]][1]) {
		const i = ids.get(id);
		if (i === undefined) {
			broken = true;
			break;
		}
		if (branch.push(i) > state.nodes.length) throw new Error("the session's parent links form a loop");
	}
	return { branch: branch.reverse(), broken };
}

// Turns and units -------------------------------------------------------------

type Built = {
	turns: Turn[]; units: Unit[];
	from: number; // where the conversation starts on the branch
	covered: Set<number>; // entries that gave a unit
	results: Map<Call, Outcome>;
	newest: number; // the last assistant entry: only its calls can still run
	last: string; // the newest user-role message
};

function build(nodes: Node[], branch: number[]): Built {
	const turns: Turn[] = [];
	const units: Unit[] = [];
	const covered = new Set<number>();
	const passwords = new Map<string, string[]>();
	const results: Built["results"] = new Map();
	// A later turn can reuse a call id while an earlier job still runs.
	// Keep each result with its own call, and only pending jobs by job id.
	const waiting = new Map<string, Call>();
	const jobs = new Map<string, Outcome>();
	let turn: Turn | undefined;
	let prompted = false, working = false, newest = -1, last = "", from = 0;
	// You stopped omp: another agent's message starts no turn; it waits for
	// the one that gives it to the model (the writer's `userStopped`, `owed`).
	let stopped = false;
	const owed: { node: number; to: To }[] = [];
	// Where a rewind to what comes next goes: the last entry, unless omp would
	// give that one back instead, as it does a message of yours.
	let point: To = false;
	// The newest entry that has a unit. A rewind takes out its target and all
	// after it in the file, and a message that waited is shown below entries
	// that came after it: it has no rewind then.
	let highest = -1;
	const target = (node: number, to: To | undefined) => highest > node ? false : to;
	// A complete reply of the turn has come: what omp does next is going on.
	let replied = false, after = false, pending: string[] = [], cause: To | undefined;

	for (let at = branch.length - 1; at >= 0; at -= 1) {
		const fact = nodes[branch[at]][4];
		if (typeof fact !== "object" || Array.isArray(fact)) continue;
		if (fact.k === "reset" && from === 0) from = at + 1;
		if (fact.k === "assistant" && newest < 0) newest = branch[at];
		if (fact.k === "user" && fact.role && last === "") last = nodes[branch[at]][0];
		if (from > 0 && newest >= 0 && last !== "") break;
	}

	const open = (node: number, when: number | null, who: Author, to?: To): Turn => {
		turns.push(turn = { n: turns.length + 1, node, at: when, who, to, steps: 0, editCalls: [], edits: 0, said: -1, answers: 0, compactions: 0, joined: 0, unit: units.length });
		replied = after = false;
		pending = [];
		cause = undefined;
		return turn;
	};
	const add = (k: Unit["k"], node: number, id: string, block: number, bytes: number): Unit => {
		const unit: Unit = { k, n: turn!.n, id, node, block, bytes: bytes + UNIT_BYTES, steps: turn!.steps, edits: turn!.editCalls.length };
		units.push(unit);
		covered.add(node);
		highest = Math.max(highest, node);
		// What came before this unit stands above it: a rewind to what omp does
		// next must not take it out.
		cause = undefined;
		return unit;
	};
	const userOf = (node: number) => nodes[node][4] as Extract<Fact, { k: "user" }>;
	const addPrompt = (node: number, to: To | undefined) => {
		const own = target(node, to);
		add("prompt", node, nodes[node][0], 0, userOf(node).bytes).to = own;
	};
	// A message of another agent that the running turn takes.
	const join = (node: number, to: To | undefined) => {
		addPrompt(node, to);
		turn!.joined += 1;
	};
	const opening = (node: number, to: To) => {
		const fact = userOf(node);
		// omp goes before a message of yours, or of an envelope, and gives it back.
		const own = target(node, fact.role ? undefined : to);
		open(node, fact.at, fact.guest ? "guest" : fact.env || fact.irc ? "agent" : "you", own);
		addPrompt(node, own);
		prompted = true;
	};
	const takeOwed = () => {
		stopped = false;
		if (turn === undefined) return;
		for (const wait of owed.splice(0)) join(wait.node, userOf(wait.node).role ? undefined : wait.to);
	};
	const wentOn = (kind: string, to: To) => {
		if (!replied) return;
		addKind(pending, kind);
		cause ??= to;
	};
	// What waits opens the turn when a reply comes with no prompt since: it woke omp.
	const woke = () => {
		const first = owed.shift();
		if (first === undefined) return;
		opening(first.node, first.to);
		takeOwed();
		working = true;
	};

	for (let at = from; at < branch.length; at += 1) {
		const i = branch[at];
		const [id, , , , fact] = nodes[i];
		if (fact === 0) continue;
		const before = point;
		if (Array.isArray(fact)) {
			const [key, ended, outcome, halt] = fact;
			const call = waiting.get(key);
			if (call !== undefined) {
				waiting.delete(key);
				const result: Outcome = { node: i, at: ended, failed: outcome === 1, halt };
				results.set(call, result);
				if (key !== "" && typeof outcome === "string") {
					const name = call[1].toLowerCase();
					if (name === "bash" || name === "eval") {
						result.bg = outcome;
						if (outcome !== "") jobs.set(outcome, result);
					}
				}
			}
			point = id;
			working = true;
			continue;
		}
		if (fact.k === "user") {
			// omp gives back a message of yours; to one of its own it goes.
			point = fact.irc ? id : false;
			const env = fact.env ?? fact.irc;
			if (stopped && env !== undefined && fact.m.attribution === "agent" && !fact.m.steering) {
				owed.push({ node: i, to: before });
				continue;
			}
			if (joinsTurn(fact.m, env, prompted, working)) {
				wentOn(fact.irc ? "irc:incoming" : "agent", before);
				join(i, fact.role ? undefined : before);
				working = true;
			} else if (hiddenPrompt(fact.m, env)) {
				wentOn(fact.m.attribution === "agent" ? "agent" : "custom", before);
			} else {
				opening(i, before);
				takeOwed();
				working = true;
			}
		} else if (fact.k === "assistant") {
			point = id;
			for (const [key, names] of fact.asks ?? []) passwords.set(key, names);
			// omp's resume notice is no reply: it wakes nothing.
			if (!(fact.stop === "aborted" && !fact.byUser && fact.empty)) woke();
			// The empty aborted message omp writes when it resumes a session
			// whose process exited is not a turn.
			if (fact.stop === "aborted" && !working && fact.empty) continue;
			if (turn === undefined && fact.parts.length > 0) open(-1, fact.at, "agent", false);
			if (replied && !after && fact.parts.length > 0) {
				const to = cause ?? before;
				const unit = add("after", i, `${id}.after`, 0, 0);
				unit.at = fact.at;
				unit.to = to;
				unit.kinds = pending;
				after = true;
			}
			for (const part of fact.parts) {
				if (part.length === 2) {
					const unit = add("text", i, `${id}.${part[0]}`, part[0], part[1]);
					if (fact.full) unit.full = 1;
					continue;
				}
				const [block, thoughts, calls] = part;
				for (const call of calls) waiting.set(call[0], call);
				let unit = units.at(-1);
				if (unit?.work === undefined || unit.n !== turn!.n) {
					unit = add("work", i, `${id}.${block}`, block, 0);
					unit.work = [];
				}
				unit.work!.push({ node: i, block, thoughts, calls });
				covered.add(i);
				highest = i;
			}
			working = !endsTurn(fact.stop, fact.calls);
			stopped = fact.byUser === 1;
			if (turn === undefined) continue;
			turn.steps += fact.steps;
			for (const [key, files] of fact.edits ?? []) turn.editCalls.push([waiting.get(key)!, i, files]);
			turn.ended = fact.stop === "error" ? "error" : fact.byUser ? "aborted" : undefined;
			if (!working && (fact.stop === undefined || fact.stop === "stop" || fact.stop === "length")) {
				replied = true;
				after = false;
				pending = [];
				cause = undefined;
				if (fact.parts.some(part => part.length === 2)) turn.said = i;
			}
		} else if (fact.k === "answers") {
			point = id;
			working = true;
			// Only a call of this branch: its form says which answers to mask.
			const fields = passwords.get(fact.key);
			if (fields !== undefined) {
				if (turn === undefined) open(-1, fact.at, "agent", false);
				// No rewind, for good: an extension cannot make omp ask again (`allowAskReopen`).
				const unit = add("answers", i, id, 0, fact.bytes);
				unit.to = false;
				unit.passwords = fields;
				if (!fact.cancelled) turn!.answers += 1;
			}
		} else if (fact.k === "compaction") {
			point = id;
			if (turn === undefined) open(-1, fact.at, "agent", false);
			// A message that waits is shown below this: the rewind takes it too.
			const to = owed.length > 0 ? target(owed[0].node, owed[0].to) : before;
			const unit = add("compaction", i, id, 0, fact.bytes);
			unit.at = fact.at;
			unit.to = to;
			turn!.compactions += 1;
		} else if (fact.k === "hidden") {
			point = fact.user ? false : id;
			if (fact.jobs !== undefined) {
				for (const [job, failed] of fact.jobs) {
					const result = jobs.get(job);
					if (result === undefined) continue;
					jobs.delete(job);
					delete result.bg;
					result.jobNode = i;
					result.job_end = fact.at;
					result.failed = failed;
				}
			}
			if (fact.join) takeOwed();
			if (fact.kind !== undefined) wentOn(fact.kind, before);
		} else if (fact.k === "refusal") {
			woke();
			working = stopped = false;
			if (turn !== undefined) turn.ended = "error";
		}
	}
	// Still waiting: shown with the turn they came after.
	if (turn === undefined) woke();
	else takeOwed();
	// A unit counted the edit calls before it: they become files, less those of
	// a call that omp skipped, which only its result says.
	const sums = turns.map(turn => {
		const before = [0];
		for (const [call, , files] of turn.editCalls) before.push(turn.edits += results.get(call)?.halt === "skipped" ? 0 : files);
		return before;
	});
	for (const unit of units) unit.edits = sums[unit.n - 1][unit.edits];
	return { turns, units, from, covered, results, newest, last };
}

// A wrong history is worse than none: every prompt and answer of the outline
// that is on the branch must be in the pages.
function checkOutline(outline: Outline, nodes: Node[], ids: Map<string, number>, branch: number[], broken: boolean, covered: Set<number>): void {
	const onBranch = new Set(branch);
	for (const item of Array.isArray(outline.rows) ? outline.rows : []) {
		const row = obj(item);
		if (row === undefined || (row.k !== "user" && row.k !== "answer") || typeof row.id !== "string") continue;
		const i = ids.get(row.id);
		if (i === undefined || covered.has(i)) continue;
		if (onBranch.has(i)) {
			const fact = nodes[i][4];
			const user = typeof fact === "object" && !Array.isArray(fact) && fact.k === "user" ? fact : undefined;
			const reply = typeof fact === "object" && !Array.isArray(fact) && fact.k === "assistant" ? fact : undefined;
			// No unit comes from a prompt the turn rule hides, from an answer that ran
			// nothing and said nothing, or from omp's resume notice, which is no turn.
			if (row.k === "user" && user !== undefined && hiddenPrompt(user.m, user.env)) continue;
			if (row.k === "answer" && row.text === "" && reply !== undefined && (reply.parts.length === 0 || reply.empty)) continue;
		} else if (!broken) continue; // the file went on to another branch since the outline
		throw new Error(`the pages miss the outline's ${row.k} ${row.id}`);
	}
}

// Writing ---------------------------------------------------------------------

// A name from the session file, safe inside a file name.
function safe(id: string): string {
	return id.replace(/[^A-Za-z0-9_.-]/g, "_");
}

function write(target: string, text: string): void {
	const temp = `${target}.${process.pid}.tmp`;
	try {
		fs.writeFileSync(temp, text, { mode: 0o600 });
		fs.renameSync(temp, target);
	} catch (err) {
		fs.rmSync(temp, { force: true });
		throw err;
	}
}

// The entry at `node`, read again from its line.
function reread(fd: number, [id, , offset, length]: Node): Obj {
	const bytes = Buffer.allocUnsafe(length);
	fs.readSync(fd, bytes, 0, length, offset);
	const entry = entryOf(bytes);
	if (entry === undefined) throw new Error(`entry ${id} changed while it was read`);
	return entry;
}

type Steps = { calls: number; thoughts: number; failed: number; kinds: [string, number][]; took?: number; revision?: string };

// The tally of a run of steps. `took`: for each message, from the message to
// the last result of its calls.
function tally(runs: Run[], nodes: Node[], results: Built["results"]): Steps {
	const kinds = new Map<string, number>();
	let calls = 0, thoughts = 0, failed = 0, took = 0;
	// Entries are immutable and follow their parents. The newest contributing
	// entry identifies the whole run, even when a job ends without a failure.
	let latest = runs[runs.length - 1].node;
	for (const run of runs) {
		thoughts += run.thoughts;
		const started = (nodes[run.node][4] as Extract<Fact, { k: "assistant" }>).at;
		let ended = 0;
		for (const call of run.calls) {
			calls += 1;
			const [, kind, agents] = call;
			const result = results.get(call);
			// A refused call started none of its agents (lib/v_stream.luau).
			const refused = result !== undefined && result.failed && result.halt === undefined;
			kinds.set(kind, (kinds.get(kind) ?? 0) + (refused ? 1 : agents ?? 1));
			if (result === undefined) continue;
			latest = Math.max(latest, result.jobNode ?? result.node);
			if (refused) failed += 1;
			if (result.at > ended) ended = result.at;
		}
		if (started !== null && ended > 0) took += Math.max(0, ended - started * 1000);
	}
	const revision = latest === runs[0].node ? undefined : nodes[latest][0];
	return { calls, thoughts, failed, kinds: [...kinds], took: took > 0 ? Math.round(took) / 1000 : undefined, revision };
}

// The fields of a unit that are not text.
function frame(unit: Unit): Obj {
	const { k, n, id, at, to, kinds } = unit;
	return { k, n, id, at, to, kinds, steps: unit.steps || undefined, edits: unit.edits || undefined, full: unit.full ? true : undefined };
}

function unitJson(unit: Unit, nodes: Node[], steps: Steps | undefined, body: (node: number) => Body): Obj {
	const out = frame(unit);
	if (steps !== undefined) return { ...out, steps: undefined, edits: undefined, ...steps };
	if (unit.k === "after") return out;
	if (unit.k === "text") return { ...out, steps: undefined, edits: undefined, text: (body(unit.node) as Extract<Body, { k: "assistant" }>).texts.get(unit.block) };
	const fact = nodes[unit.node][4] as Extract<Fact, { k: string }>;
	const read = body(unit.node);
	if (read.k === "user") {
		const { text, more } = cut(read.text);
		return { ...out, at: (fact as Extract<Fact, { k: "user" }>).at, who: read.who, from: read.from, text, images: read.images || undefined, more };
	}
	if (read.k === "compaction") return { ...out, ...read };
	const answers = fact as Extract<Fact, { k: "answers" }>;
	const { details } = read as Extract<Body, { k: "answers" }>;
	const items = answers.cancelled ? [] : answerRows(details, new Set(unit.passwords)) ?? [];
	return { ...out, at: answers.at, items, timed_out: obj(details)?.timedOut === true || undefined, cancelled: answers.cancelled ? true : undefined };
}

// The items of a run of steps as the feed's `turn.items` has them, the newest
// ITEMS_MAX, so the card draws an old run as it draws the live one.
function runItems(fd: number, nodes: Node[], runs: Run[], results: Built["results"]): { items: StreamItem[]; omitted?: number } {
	let total = 0;
	for (const run of runs) total += run.thoughts + run.calls.length;
	let skip = Math.max(0, total - ITEMS_MAX);
	const omitted = skip || undefined;
	const items: StreamItem[] = [];
	for (const run of runs) {
		if (skip >= run.thoughts + run.calls.length) {
			skip -= run.thoughts + run.calls.length;
			continue;
		}
		const entry = reread(fd, nodes[run.node]);
		const content = contentOf(obj(entry.message) ?? {});
		const started = entryAt(entry) ?? undefined;
		let next = 0;
		for (let block = run.block; block < content.length; block += 1) {
			const part = obj(content[block]);
			if (part === undefined) continue;
			const said = saidOf(part);
			if (said !== null && NON_WS.test(said)) break;
			let item: StreamItem;
			if (said === null && part.type === "thinking") item = thoughtItem(part);
			else if (part.type === "toolCall" && typeof part.name === "string" && counted(line(part.name, TOOL_CHARS))) {
				const args = obj(part.arguments);
				item = callItem(str(part.id), line(part.name, TOOL_CHARS), args, targetOf(args));
				item.started = started;
				const result = results.get(run.calls[next++]);
				if (result !== undefined) {
					item.out = outputTail(obj(reread(fd, nodes[result.node]).message)?.content);
					item.ended = result.at / 1000;
					if (result.bg !== undefined) item.bg = result.bg;
					if (result.job_end !== undefined) item.job_end = result.job_end;
					if (result.halt !== undefined) item.halt = result.halt;
					if (result.failed) item.failed = true;
				}
			} else continue;
			if (skip > 0) skip -= 1;
			else items.push(item);
		}
	}
	return { items, omitted };
}

// JSON for Tern to read: its reader refuses half a character, which a cut to
// a length can leave.
function json(value: unknown): string {
	const text = JSON.stringify(value);
	if (!text.includes("\\ud")) return text;
	return JSON.stringify(value, (_key, held: unknown) => typeof held === "string" ? held.toWellFormed() : held);
}

// What `u-<id>.json` holds: the items and revision of a run of steps, else the
// whole text of the prompt at `node`.
function wholeUnit(fd: number, nodes: Node[], node: number, unit: Unit | undefined, results: Built["results"]): string {
	if (unit?.work === undefined) return json({ text: (decode(reread(fd, nodes[node])).body as Extract<Body, { k: "user" }>).text });
	// The first message alone has revision "". Older readers omit the field.
	const revision = unit.revision ?? tally(unit.work, nodes, results).revision ?? "";
	return json({ revision, ...runItems(fd, nodes, unit.work, results) });
}

function writeUnit(out: string, asked: string, fd: number, nodes: Node[], ids: Map<string, number>, built: Built): void {
	const i = ids.get(asked);
	const fact = i === undefined ? undefined : nodes[i][4];
	// A prompt is found on any branch, a run of steps on this one.
	const isPrompt = typeof fact === "object" && !Array.isArray(fact) && fact.k === "user";
	const unit = isPrompt ? undefined : built.units.find(u => u.id === asked && u.work !== undefined);
	if (!isPrompt && unit === undefined) throw new Error(`no prompt or run of steps has the id ${safe(asked)}`);
	write(path.join(out, `u-${safe(asked)}.json`), wholeUnit(fd, nodes, unit?.node ?? i!, unit, built.results));
}

// Writes the pages that are new, then the state, then the index, so the index
// never names a page that is missing.
function writeOutput(out: string, fd: number, state: State, leaf: string | null, built: Built, body: (node: number) => Body, grew: boolean): void {
	const { turns, units, results, newest } = built;
	const nodes = state.nodes;
	const indexFile = path.join(out, "index.json");
	const before = readIfThere(indexFile);
	const previous = readJson<Index>(before);
	// A turn's texts are taken from the last index when that is the one this state wrote.
	const rowsBefore = new Map<string | null, IndexTurn>();
	if (before !== undefined && sha1(before) === state.index) for (const row of previous?.turns ?? []) rowsBefore.set(row.id, row);
	const saidBefore = new Map(state.said);
	// A turn's row, its page not yet known.
	const rowOf = (turn: Turn): IndexTurn => {
		const id = turn.node < 0 ? null : nodes[turn.node][0];
		const kept = rowsBefore.get(id);
		let head = "", from: string | undefined;
		if (turn.node >= 0) {
			if (kept !== undefined) ({ head, from } = kept);
			else {
				const read = body(turn.node) as Extract<Body, { k: "user" }>;
				const start = Math.max(0, read.text.search(NON_WS));
				head = line(read.text.slice(start, start + 4 * HEAD_CHARS), HEAD_CHARS);
				from = read.from;
			}
		}
		let reply: string | undefined;
		if (turn.said >= 0) {
			reply = kept !== undefined && saidBefore.get(id ?? "") === nodes[turn.said][0] ? kept.said
				: gist([...(body(turn.said) as Extract<Body, { k: "assistant" }>).texts.values()].join("\n"));
		}
		const unsure = turn.editCalls.some(([call, node]) => {
			// lib/steps.luau's rules, as `editOf` has them.
			const result = results.get(call);
			return result === undefined ? node === newest : result.failed && result.halt !== "skipped";
		});
		const msg = turn.node < 0 ? undefined : (nodes[turn.node][4] as Extract<Fact, { k: "user" }>).msg;
		return {
			n: turn.n, id, at: turn.at, who: turn.who, from, msg, to: turn.to, head, said: reply,
			steps: turn.steps, edits: turn.edits, unsure: unsure || undefined, ended: turn.ended,
			answers: turn.answers || undefined, compactions: turn.compactions || undefined, joined: turn.joined || undefined,
			page: "",
		};
	};

	// A very long conversation would make an index too large to read: from the
	// newest turn, find how many fit.
	let skip = 0;
	const measured: IndexTurn[] = [];
	if (turns.length > ROWS_MEASURED) {
		const weight = new Array<number>(turns.length).fill(0);
		for (const unit of units) weight[unit.n - 1] += unit.bytes;
		for (let i = turns.length - 1, bytes = 0; i >= 0; i -= 1) {
			measured[i] = rowOf(turns[i]);
			bytes += Buffer.byteLength(JSON.stringify(measured[i])) + PAGE_ID_BYTES + weight[i] / PAGE_BYTES * PAGE_ENTRY_BYTES;
			if (bytes > INDEX_BYTES) {
				skip = Math.min(Math.ceil((i + 1) / SKIP_STEP) * SKIP_STEP, turns.length - 1);
				break;
			}
		}
	}

	const known = new Map(state.pages.map(([signature, id, bytes]) => [signature, { id, bytes }]));
	const pages: IndexPage[] = [];
	const signatures: State["pages"] = [];
	const firstUnits: number[] = [];
	// Cut from the oldest unit, so a page depends only on what came before it
	// and a full one stays as it is when the session grows.
	for (let start = 0, end = 0; start < units.length; start = end) {
		let bytes = 0;
		while (end < units.length && (end === start || bytes + units[end].bytes <= PAGE_BYTES)) bytes += units[end++].bytes;
		// Pages are cut from the oldest unit all the same, so the cut moves none.
		if (units[end - 1].n <= skip) continue;
		const held = units.slice(start, end);
		const steps = held.map(unit => {
			if (unit.work === undefined) return undefined;
			const step = tally(unit.work, nodes, results);
			unit.revision = step.revision ?? "";
			return step;
		});
		// Entries never change in one file, so what is not text names the content.
		const signature = sha1(JSON.stringify(held.map((unit, i) => [frame(unit), steps[i]])));
		let page = known.get(signature);
		if (page === undefined || !fs.existsSync(path.join(out, `p-${page.id}.json`))) {
			const text = json(held.map((unit, i) => unitJson(unit, nodes, steps[i], body)));
			page = { id: `${safe(held[held.length - 1].id)}.${sha1(text).slice(0, 8)}`, bytes: Buffer.byteLength(text) };
			const file = path.join(out, `p-${page.id}.json`);
			if (!fs.existsSync(file)) write(file, text);
		}
		pages.push({ id: page.id, first: held[0].n, last: held[held.length - 1].n, bytes: page.bytes });
		signatures.push([signature, page.id, page.bytes]);
		firstUnits.push(start);
	}

	const said: State["said"] = [];
	let page = 0;
	const rows = turns.slice(skip).map((turn, i): IndexTurn => {
		while (page + 1 < firstUnits.length && firstUnits[page + 1] <= turn.unit) page += 1;
		const row = measured[skip + i] ?? rowOf(turn);
		row.page = pages[page].id;
		if (turn.said >= 0) said.push([row.id ?? "", nodes[turn.said][0]]);
		return row;
	});
	const index: Index = { schema: SCHEMA, session: state.session, leaf, last: built.last, skip: skip || undefined, turns: rows, pages };
	const text = json(index);
	const changed = text !== before;
	const hash = sha1(text);
	if (grew || hash !== state.index) {
		state.pages = signatures;
		state.said = said;
		state.index = hash;
		write(path.join(out, "state.json"), JSON.stringify(state));
	}

	const names = fs.readdirSync(out);
	// The unit files a reader asked for, by name, less those of this index's units.
	const gone = new Set(names.filter(name => name.startsWith("u-") && name.endsWith(".json")));
	if (gone.size > 0) {
		const stayed = new Set(previous?.pages.map(p => p.id));
		let at = 0;
		for (let i = firstUnits[0] ?? units.length; i < units.length; i += 1) {
			while (at + 1 < firstUnits.length && firstUnits[at + 1] <= i) at += 1;
			const name = `u-${safe(units[i].id)}.json`;
			if (!gone.delete(name)) continue;
			// A run of steps can also differ from a page that stayed: `--unit` may
			// have written it for another branch. Before the index: a run stopped
			// here does it again.
			const unit = units[i];
			const file = path.join(out, name);
			if (!stayed.has(pages[at].id) || (unit.work !== undefined && readJson<{ revision?: string }>(readIfThere(file))?.revision !== unit.revision)) {
				write(file, wholeUnit(fd, nodes, unit.node, unit, results));
			}
		}
	}
	if (!changed) return;
	write(indexFile, text);

	// A reader may still hold the index before this one: its pages and their units stay.
	const current = new Set(pages.map(p => p.id));
	for (const page of previous?.pages ?? []) {
		if (gone.size === 0) break;
		if (current.has(page.id)) continue;
		for (const unit of readJson<{ id: string }[]>(readIfThere(path.join(out, `p-${page.id}.json`))) ?? []) gone.delete(`u-${safe(unit.id)}.json`);
	}
	const keep = new Set([...pages, ...previous?.pages ?? []].map(p => `p-${p.id}.json`));
	for (const name of names) {
		if ((name.startsWith("p-") && !keep.has(name)) || gone.has(name) || name.endsWith(".tmp")) fs.rmSync(path.join(out, name), { force: true });
	}
}

// One run at a time: two would delete each other's files. The lock is a SQLite
// transaction, which the system releases when its process ends, however it ends.
function locked(out: string, run: () => void): void {
	const file = path.join(out, "lock.db");
	let db: Database;
	try {
		db = hold(file);
	} catch (err) {
		if (err instanceof Error && "code" in err && err.code === "SQLITE_BUSY") throw new Error("another run holds the lock");
		// A damaged or unreadable file would stop every later run: start it again.
		fs.rmSync(file, { force: true });
		db = hold(file);
	}
	try {
		run();
	} finally {
		db.close();
	}
}

function hold(file: string): Database {
	// SQLite would make the file readable by others.
	fs.closeSync(fs.openSync(file, "a", 0o600));
	const db = new Database(file);
	try {
		db.run(`PRAGMA busy_timeout = ${LOCK_WAIT_MS}`);
		db.run("BEGIN EXCLUSIVE");
	} catch (err) {
		db.close();
		throw err;
	}
	return db;
}

// The newest session file with the id `id`: a pane that Tern hibernated has no
// feed that names its file.
function sessionFile(id: string): string {
	const sessions = path.join(process.env.PI_CODING_AGENT_DIR || path.join(os.homedir(), ".omp", "agent"), "sessions");
	let found: string | undefined;
	let newest = -1;
	for (const project of fs.existsSync(sessions) ? fs.readdirSync(sessions) : []) {
		// A project folder can be a link; what cannot be listed or read is passed over.
		const folder = path.join(sessions, project);
		let names: string[];
		try {
			names = fs.readdirSync(folder);
		} catch {
			continue;
		}
		for (const name of names) {
			if (!name.endsWith(`_${id}.jsonl`)) continue;
			const file = path.join(folder, name);
			try {
				const { mtimeMs } = fs.statSync(file);
				if (mtimeMs > newest) {
					found = file;
					newest = mtimeMs;
				}
			} catch {}
		}
	}
	if (found === undefined) throw new Error(`no session file has the id ${safe(id)}`);
	return found;
}

function run(session: string, out: string, outlineFile: string | undefined, asked: string | undefined): void {
	const refresh = () => {
		// Read before the file is measured: what the outline saw is then in the bytes read,
		// and whatever is appended later is newer than it.
		let outline = outlineFile === undefined ? undefined : readJson<Outline>(readIfThere(outlineFile));
		const fd = fs.openSync(session, "r");
		try {
			const stat = fs.fstatSync(fd);
			const state = loadState(out, fd, stat);
			const bodies = new Map<number, Body>();
			const read = state.offset;
			readAppended(fd, stat.size, state, bodies);
			if (outline?.session_id !== state.session) outline = undefined;
			const ids = new Map<string, number>();
			for (let i = 0; i < state.nodes.length; i += 1) ids.set(state.nodes[i][0], i);
			const leaf = leafOf(state, ids, outline);
			const { branch, broken } = branchOf(state, ids, leaf);
			const built = build(state.nodes, branch);
			if (asked !== undefined) return writeUnit(out, asked, fd, state.nodes, ids, built);
			// A first run has every text already; a later one reads the few lines its new pages need.
			const body = (node: number): Body => {
				let found = bodies.get(node);
				if (found === undefined) bodies.set(node, found = decode(reread(fd, state.nodes[node])).body!);
				return found;
			};
			if (outline !== undefined) checkOutline(outline, state.nodes, ids, branch.slice(built.from), broken, built.covered);
			writeOutput(out, fd, state, leaf, built, body, state.offset !== read);
		} finally {
			fs.closeSync(fd);
		}
	};
	fs.mkdirSync(out, { recursive: true, mode: 0o700 });
	fs.chmodSync(out, 0o700);
	locked(out, refresh);
}

function main(args: string[]): void {
	const positional: string[] = [];
	const options: Record<string, string> = {};
	for (let i = 0; i < args.length; i += 1) {
		if ((args[i] === "--outline" || args[i] === "--unit") && i + 1 < args.length) options[args[i]] = args[++i];
		else positional.push(args[i]);
	}
	if (positional.length !== 2) throw new Error("usage: history.ts SESSION OUTDIR [--outline FILE] [--unit ID]");
	const session = positional[0].includes("/") ? positional[0] : sessionFile(positional[0]);
	run(session, positional[1], options["--outline"], options["--unit"]);
}

try {
	main(process.argv.slice(2));
} catch (err) {
	// One line, and only our own words and the system's: never a session's text.
	console.error(`history: ${(err instanceof Error ? err.message : String(err)).split("\n")[0]}`);
	process.exitCode = 1;
}
