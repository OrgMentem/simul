// What a session's messages mean: which one begins a turn, what another
// agent's envelope says, what a tool call points at, how a compaction is
// named. The feed writer (simul-feed.ts) and the history reader (history.ts)
// share these rules, so both show the same turns. Keep it small: history.ts
// loads it on each run.

export type Obj = Record<string, unknown>;

export function obj(value: unknown): Obj | undefined {
	return value !== null && typeof value === "object" && !Array.isArray(value) ? (value as Obj) : undefined;
}

export function str(value: unknown): string | null {
	return typeof value === "string" && value !== "" ? value : null;
}

export function num(value: unknown): number | null {
	return typeof value === "number" && Number.isFinite(value) ? value : null;
}

// Text ------------------------------------------------------------------------

export const WS = "[ \\t\\n\\v\\f\\r]";
const WS_RUN = new RegExp(`${WS}+`, "g");
export const NON_WS = /[^ \t\n\v\f\r]/;

// Progress.clip: at most `limit` code points; a cut ends in "…". Walks only
// as far as the cut, so a long text costs no more than a short one.
export function clip(text: string, limit: number): string {
	if (text.length <= limit) return text;
	let count = 0;
	let keep = 0; // end of the first limit - 1 code points
	let full = 0; // end of the first limit code points
	for (const ch of text) {
		count += 1;
		if (count > limit) return limit <= 1 ? text.slice(0, full) : `${text.slice(0, keep)}…`;
		full += ch.length;
		if (count < limit) keep = full;
	}
	return text;
}

// Progress.line: one line, whitespace runs as one space, trimmed by one space.
export function line(text: string, limit: number): string {
	const flat = text.replace(WS_RUN, " ");
	const m = /^ ?([\s\S]*?) ?$/.exec(flat);
	return clip(m ? m[1] : flat, limit);
}

// transcript.luau narration: the text of a thinking block omp marks
// `narration` (Claude's words to the user between calls, not its reasoning),
// which Simul treats as the agent's text. Null for any other block.
export function narrationOf(part: Obj | null | undefined): string | null {
	return part?.type === "thinking" && part.narration === true && typeof part.thinking === "string" && part.thinking
		? part.thinking : null;
}

export function textOf(content: unknown): string {
	if (typeof content === "string") return content;
	const parts: string[] = [];
	if (Array.isArray(content)) {
		for (const item of content) {
			const part = obj(item);
			const text = part?.type === "text" && typeof part.text === "string" ? part.text : narrationOf(part);
			if (text !== null) parts.push(text);
		}
	}
	return parts.join("\n");
}

// Whether an assistant message holds no text and no tool call.
export function isEmpty(content: unknown): boolean {
	if (typeof content === "string") return !NON_WS.test(content);
	if (Array.isArray(content)) {
		for (const item of content) {
			const part = obj(item);
			if (part?.type === "toolCall") return false;
			if (part?.type === "text" && typeof part.text === "string" && NON_WS.test(part.text)) return false;
			if (NON_WS.test(narrationOf(part) ?? "")) return false;
		}
	}
	return true;
}

// Time ------------------------------------------------------------------------

// omp's message timestamps are milliseconds; seconds pass through.
export function msToS(value: unknown): number | null {
	const n = num(value);
	if (n === null) return null;
	return n > 1e11 ? n / 1000 : n;
}

export function isoToS(value: unknown): number | null {
	if (typeof value !== "string") return null;
	const ms = Date.parse(value);
	return Number.isFinite(ms) ? ms / 1000 : null;
}

// Epoch seconds with millisecond precision, or null.
export function round3(value: number | null | undefined): number | null {
	return typeof value === "number" && Number.isFinite(value) ? Math.round(value * 1000) / 1000 : null;
}

export function entryAt(entry: Obj): number | null {
	return round3(isoToS(entry.timestamp) ?? msToS(obj(entry.message)?.timestamp));
}

// Turns (FEED.md §4.3) --------------------------------------------------------

export type PromptEnv = { id: string; from_pane: number; from_title: string; expects_reply: boolean; reply_to?: string };
export const ENVELOPE = /^\[simul_message id: ([A-Za-z0-9_-]{1,64}); from: ([0-9]+); title: ([^;\]\r\n]*); reply: (yes|no); re: (-|[A-Za-z0-9_-]{1,64})\](?:\r?\n|$)/;

export function promptEnv(text: string): PromptEnv | undefined {
	const match = ENVELOPE.exec(text);
	if (!match) return;
	const pane = Number(match[2]);
	if (!Number.isSafeInteger(pane) || pane <= 0) return;
	return { id: match[1], from_pane: pane, from_title: clip(match[3], 200),
		expects_reply: match[4] === "yes", ...(match[5] === "-" ? {} : { reply_to: match[5] }) };
}

// The longest `/collab` guest name shown (Contracts.read_guest).
const GUEST_CHARS = 64;

// The name of the `/collab` guest who wrote a prompt (omp's custom message or
// its session entry), undefined for every other message. omp attributes it to
// the user. The guest chose the name, so it proves nothing.
export function guestOf(message: Obj | undefined): string | undefined {
	if (message?.customType !== "collab-prompt" || message.attribution === "agent") return;
	const name = str(obj(message.details)?.from);
	// omp cuts a name at 64 UTF-16 units, which can leave half a character;
	// the reader rejects a feed with one, or with a control character.
	return (name === null ? "" : line(name.replace(/[\u0000-\u001f\u007f]|[\ud800-\udfff]/gu, " "), GUEST_CHARS)) || "Guest";
}

export type IrcStart = { id: string; from: string; label?: string };

// omp names a sender of another omp process `<pid>` or `<pid>/<agent id>`. A
// sender of this process (a subagent's report, an advisor) works for the turn
// that started it, so its wake goes on with that turn (FEED.md §4.3).
const PEER = /^\d+(?:\/[A-Za-z0-9_.-]+)?$/;

// An omp message from another process (a custom message, or its session
// entry): who sent it and its words. Undefined for every other one.
export function ircOpening(message: Obj): { origin: IrcStart; body: string } | undefined {
	if (message.customType !== "irc:incoming") return;
	const details = obj(message.details);
	const id = str(details?.id), from = str(details?.from), body = details?.message;
	if (id === null || clip(id, 64) !== id || from === null || clip(from, 64) !== from || !PEER.test(from) || typeof body !== "string") return;
	const label = typeof details?.fromLabel === "string" ? clip(details.fromLabel.replace(/[\s\u0085]+/g, " ").trim(), 200) : "";
	return { origin: label === "" ? { id, from } : { id, from, label }, body };
}

// The kinds of hidden message that made omp go on after a complete reply
// (FEED.md §4.3 "replies", lib/contracts.luau AFTER): each once, few and short.
const AFTER_KINDS = 4;
const AFTER_KIND_CHARS = 40;

export function addKind(kinds: string[], kind: unknown): void {
	const name = typeof kind === "string" && kind !== "" ? line(kind, AFTER_KIND_CHARS) : "custom";
	if (kinds.length < AFTER_KINDS && !kinds.includes(name)) kinds.push(name);
}

// Whether a user-role message joins the turn that runs instead of beginning
// one: a message with an envelope that omp took as a steer, or another agent's
// that arrived while the turn works.
export function joinsTurn(message: Obj, env: unknown, hasTurn: boolean, running: boolean): boolean {
	return hasTurn && env !== undefined && (message.steering === true || (running && message.attribution === "agent"));
}

// A message that omp or an agent injected with no envelope is no prompt.
export function hiddenPrompt(message: Obj, env: unknown): boolean {
	return message.synthetic === true || (message.attribution === "agent" && env === undefined);
}

// Whether an assistant message ends its turn. `calls`: its tool calls that have a name.
export function endsTurn(stop: unknown, calls: number): boolean {
	return stop !== "toolUse" && (typeof stop === "string" || calls === 0);
}

// omp's errorMessage on a turn the user stopped (USER_INTERRUPT_LABEL in omp;
// Simul's lib/omp_words.luau OmpWords.USER_INTERRUPT). Other aborts are omp's own: its resume
// notice after a process exit, a failed streaming edit preview.
export const OMP_USER_INTERRUPT = "Interrupted by user";

// omp's session entry for a refused message (omp 19.4.10 PROVIDER_REFUSAL_CUSTOM_TYPE):
// it keeps no assistant message for it.
export const PROVIDER_REFUSAL = "provider_refusal";

// Tool calls ------------------------------------------------------------------

export const EDIT_TOOLS: Record<string, true> = { edit: true, write: true, ast_edit: true };
// The longest tool name or target shown.
export const TOOL_CHARS = 120;

// The most files one edit call is read to name (Contracts.LIMIT.edit_files).
const EDIT_FILES = 50;

// transcript.luau edit_paths: the files an edit's `input` names in its
// headers, each once: sloppy mode's `@@:open path` (the path may be a JSON
// string), else apply_patch's `*** … File:`, else hashline's `[path#TAG]`.
function editPaths(input: string): string[] {
	const paths = new Set<string>();
	const sloppy = /^\s*@@:open[ \r\n]/.test(input);
	if (sloppy) {
		for (const match of input.matchAll(/(?:^|\n)@@:open ([^\n]*)/g)) {
			const path = match[1].trim();
			// As omp reads it: `… all` is no path, a quoted one is a JSON string.
			if (/(?:^|\s)all$/i.test(path)) continue;
			if (!path.startsWith('"')) paths.add(path);
			else try {
				const decoded = JSON.parse(path);
				if (typeof decoded === "string") paths.add(decoded);
			} catch {}
		}
	} else {
		// apply_patch: a header may be indented, but not inside an update's body,
		// where such a line is context.
		let updating = false;
		for (const match of input.matchAll(/(?:^|\n)([ \t]*)\*\*\* ([A-Za-z]+) File: ([^\r\n]+)/g)) {
			if (match[1] && updating) continue;
			updating = match[2] === "Update";
			paths.add(match[3].trim());
		}
		if (paths.size === 0) for (const match of input.matchAll(/(?:^|\n)\[([^\]\n]*?)#[0-9A-Fa-f]+\]/g)) paths.add(match[1]);
	}
	paths.delete("");
	return [...paths].slice(0, EDIT_FILES);
}

// The files of a call that names them only in its `input`, else none.
export function inputPaths(value: unknown): string[] {
	const args = obj(value);
	if (!args || typeof args.input !== "string" || ["path", "file_path", "pattern", "query", "url"].some(key => typeof args[key] === "string")) return [];
	return editPaths(args.input);
}

// transcript.luau target_of's second result: the other files of an edit that
// names several.
export function moreOf(value: unknown): string[] | undefined {
	const paths = inputPaths(value);
	return paths.length > 1 ? paths.slice(1).map(path => line(path, TOOL_CHARS)) : undefined;
}

// transcript.luau halt_of: how omp ended a call that is no failure.
export type Halt = "skipped" | "stopped";
export function haltOf(details: unknown, content: unknown): Halt | undefined {
	const d = obj(details);
	if (d?.__synthetic === true && d.executed === false) return "skipped";
	if (d?.__interrupted === true) return "stopped";
	return textOf(content).startsWith("Tool was not executed because the run was aborted") ? "skipped" : undefined;
}

// transcript.luau target_of: a command's first line, else a path, pattern,
// query or URL, else the first file an edit's input names.
export function targetOf(value: unknown): string | null {
	const args = obj(value);
	if (!args) return null;
	let found: string | null = null;
	if (typeof args.command === "string") {
		for (const l of args.command.split("\n")) {
			if (NON_WS.test(l)) {
				found = l;
				break;
			}
		}
	}
	for (const key of ["path", "file_path", "pattern", "query", "url"]) {
		const v = args[key];
		if (found === null && typeof v === "string") found = v;
	}
	if (found === null && typeof args.input === "string") found = editPaths(args.input)[0] ?? null;
	if (found === null || found === "") return null;
	return line(found, TOOL_CHARS);
}

// What a call changed, by lib/steps.luau's rules: an edit, nothing, or not
// known. `failed`: its result's error flag, or how omp ended it, undefined
// while it has no result.
export function editOf(part: Obj, failed: boolean | Halt | undefined, running: boolean): "edit" | "none" | "unsure" {
	const name = part.name;
	if (typeof name !== "string" || !Object.hasOwn(EDIT_TOOLS, name)) return "none";
	const path = str(obj(part.arguments)?.path);
	// A write to agent:// is a message, one to proc:// stops or feeds a job.
	if (failed === "skipped" || (name === "write" && path !== null && /^(agent|proc):\/\//.test(path))) return "none";
	// A failed call may have landed: a part of an `edit`, a `write` stopped
	// after the file was written.
	return failed === true || failed === "stopped" || (failed === undefined && running) ? "unsure" : "edit";
}

// The kind a fold counts a call as (lib/steps.luau `count_kind`): its tool's
// name, or `agent_message` for a message to a subagent, which is a `write` or
// `read` of omp's `agent://`.
export function countKind(name: string, target: string | null): string {
	const tool = name.toLowerCase();
	if (tool !== "write" || target === null) return name;
	const [, host, rest] = /^agent:\/\/([^/?#\s]+)([^?#]*)/.exec(target) ?? [];
	if (host === undefined) return name;
	const path = rest.split("/").filter(part => part !== "");
	// Another omp's agent: its pid, then the agent's id.
	if (/^\d+$/.test(host)) path.shift();
	return path.length === 1 && (path[0] === "model" || path[0] === "effort") ? name : "agent_message";
}

// How many agents a call starts: a `task` call's list.
export function agentsOf(name: string, args: Obj | undefined): number {
	return name.toLowerCase() === "task" && Array.isArray(args?.tasks) ? args.tasks.length : 1;
}

// Stream items ----------------------------------------------------------------

// One line of a turn's stream (FEED.md `turn.items`, Contracts.StreamItem).
export type StreamItem = {
	k: "text" | "think" | "call";
	text?: string; title?: string; id?: string; name?: string; target?: string;
	// Assistant entry id and one-based position among its text and narration blocks.
	message?: string; block?: number;
	// The other files of an edit that names several, and how omp ended a call
	// that is no failure.
	more?: string[]; halt?: Halt;
	full?: string; out?: string; failed?: boolean; started?: number; ended?: number;
	// How many agents a `task` call starts, when more than one.
	agents?: number;
	// The job of a command omp moved to the background, until its end is known.
	bg?: string;
	// When that job ended; `ended` stays the time the call left the turn.
	job_end?: number;
};

const STREAM_TITLE_CHARS = 120;
const STREAM_THINK_CHARS = 1200;
// A call's whole argument, and the end of its result, as a stream shows them.
export const FULL_CHARS = 600;
export const OUT_CHARS = 600;

export function thoughtItem(part: Obj): StreamItem {
	const text = typeof part.thinking === "string" ? part.thinking : "";
	return { k: "think", title: text ? line(/\*\*([\s\S]*?)\*\*/.exec(text)?.[1] ?? text, STREAM_TITLE_CHARS) : "Thinking",
		...(text ? { text: clip(text, STREAM_THINK_CHARS) } : {}) };
}

// transcript.luau full_of: the first non-blank text argument, cut; a write to
// an omp `agent://` URL (a message to a subagent) gives its text or nothing,
// never its address.
export function fullOf(value: unknown): string | null {
	const args = obj(value);
	if (!args) return null;
	if (typeof args.path === "string" && args.path.startsWith("agent://") && args.content !== undefined) {
		return typeof args.content === "string" && NON_WS.test(args.content) ? clip(args.content, FULL_CHARS) : null;
	}
	for (const key of ["command", "input", "path", "file_path", "pattern", "query", "url", "task"]) {
		const v = args[key];
		if (typeof v === "string" && NON_WS.test(v)) return clip(v, FULL_CHARS);
	}
	return null;
}

// The stream's line for a tool call; its result fills in `out` and `failed`.
export function callItem(id: string | null, name: string, args: Obj | undefined, target: string | null): StreamItem {
	const agents = agentsOf(name, args);
	return { k: "call", id: id ?? undefined, name,
		target: target ?? undefined, more: moreOf(args), full: fullOf(args) ?? undefined, agents: agents > 1 ? agents : undefined };
}

export function outputTail(content: unknown): string | undefined {
	const text = textOf(content);
	if (!text) return undefined;
	// Walk back at most the visible tail, preserving Unicode code points.
	let at = text.length, count = 0;
	while (at > 0 && count < OUT_CHARS) {
		at -= 1;
		const unit = text.charCodeAt(at);
		if (unit >= 0xdc00 && unit <= 0xdfff && at > 0) {
			const previous = text.charCodeAt(at - 1);
			if (previous >= 0xd800 && previous <= 0xdbff) at -= 1;
		}
		count += 1;
	}
	return text.slice(at);
}

// `ask` -----------------------------------------------------------------------

// omp's `ask` result when you cancelled the question (Esc, or the drawer's
// Cancel). An omp that exits ends the call with "Ask input was cancelled"
// instead, and its restore asks again: that one is no cancel of yours. Simul
// keeps the same words in lib/omp_words.luau.
export const ASK_CANCELLED = "Ask tool was cancelled by the user";

// transcript.luau password_names: the names of an `ask` form's password
// fields, whose answers the card masks as omp's own result does.
export function passwordNames(args: Obj | undefined): Set<string> {
	const names = new Set<string>();
	const html = args?.html;
	if (typeof html !== "string") return names;
	for (const tag of html.match(/<input\b[^>]*>/gi) ?? []) {
		if (!/\btype\s*=\s*["']?password\b/i.test(tag)) continue;
		const name = /\bname\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/i.exec(tag);
		if (name) names.add(name[1] ?? name[2] ?? name[3] ?? "");
	}
	return names;
}

export type AnswerRow = { q: string; a: string[] };

// transcript.luau answers_of: the user's answers to an `ask` call, from its
// result details: each named field's question and answer (omp's HTML forms:
// `answers` of `{ name, question, answer }`, "" when left empty), or from an
// omp before HTML forms (`{ question, selectedOptions, customInput }`, or
// `results` of those). Password answers are masked; null when nothing is
// shaped like an answer.
export function answerRows(value: unknown, passwords: Set<string>): AnswerRow[] | null {
	const details = obj(value);
	if (!details) return null;
	const out: AnswerRow[] = [];
	if (Array.isArray(details.answers)) {
		for (const entry of details.answers) {
			const one = obj(entry);
			if (!one || typeof one.question !== "string" || typeof one.answer !== "string") continue;
			const masked = typeof one.name === "string" && passwords.has(one.name);
			const answer = masked ? "•".repeat(Math.min(one.answer.length, 12)) : one.answer;
			out.push({ q: one.question, a: answer === "" ? [] : [answer] });
		}
	} else {
		for (const part of Array.isArray(details.results) ? details.results : [details]) {
			const one = obj(part);
			if (!one || typeof one.question !== "string") continue;
			const picked = Array.isArray(one.selectedOptions) ? one.selectedOptions.filter((o): o is string => typeof o === "string") : [];
			if (typeof one.customInput === "string" && one.customInput.trim() !== "") picked.push(`Other: ${one.customInput}`);
			out.push({ q: one.question, a: picked });
		}
	}
	return out.length > 0 ? out : null;
}

// Compaction ------------------------------------------------------------------

const TITLE_CHARS = 200;

// omp's method ids. Only the committed entry says which method ran: a
// requested method can fall back, and legacy and extension entries omit it.
const COMPACTION_METHODS = { remote: true, snapcompact: true, handoff: true, spotlight: true, shake: true, smolscan: true, soft: true };
type Method = keyof typeof COMPACTION_METHODS;
export function compactionMethod(value: unknown): Method | undefined {
	return typeof value === "string" && Object.hasOwn(COMPACTION_METHODS, value) ? value as Method : undefined;
}

// `tokens` is the pre-compaction count. omp can report zero when it has no
// usage yet. `after` is its projection, not the usage of a subsequent turn.
export type CompactionFields = { method?: Method; tokens?: number; after?: number };
export function compactionFields(entry: Obj): CompactionFields {
	const fields: CompactionFields = {};
	const method = compactionMethod(entry.method);
	const before = num(entry.tokensBefore), after = num(entry.tokensAfter);
	if (method !== undefined) fields.method = method;
	if (before !== null && Number.isSafeInteger(before) && before > 0) fields.tokens = before;
	if (after !== null && Number.isSafeInteger(after) && after >= 0) fields.after = after;
	return fields;
}

export function summaryGoals(summary: string): string[] {
	const section = /^##[ \t]+Goal[ \t]*\r?\n([\s\S]*?)(?=^#{1,2}[ \t]|(?![\s\S]))/m.exec(summary)?.[1];
	if (section === undefined) return [];
	const numbered = [...section.matchAll(/^[ \t]*\d+[.)][ \t]+(.+)(?:\r?$)/gm)]
		.slice(0, 3).map(match => line(match[1], 160));
	if (numbered.length > 0) return numbered;
	for (const raw of section.split(/\r?\n/)) {
		const goal = raw.trim();
		if (goal === "" || /^#{1,6}(?:[ \t]|$)/.test(goal)) continue;
		return [line(goal.replace(/^[-*][ \t]+/, ""), 160)];
	}
	return [];
}

// A compaction row's title: the summary's first goal, else its first line
// that is not a heading.
export function compactionTitle(summary: string): string {
	const goal = summaryGoals(summary)[0];
	if (goal !== undefined) return clip(goal, TITLE_CHARS);
	const first = summary.split("\n").find(l => NON_WS.test(l) && !/^\s*#{1,6}(?:\s|$)/.test(l));
	return line(first ?? "", TITLE_CHARS);
}
