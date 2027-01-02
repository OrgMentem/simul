#!/usr/bin/env bun
// The questions canary (dev/notes/omp-canary.md). Simul's extension puts a hub
// behind omp's dialogs (omp/questions.ts): what omp asks becomes a record, and
// one paste into omp's terminal answers it (omp/FEED.md). omp promises neither
// the methods it wraps, nor the form reader it uses, nor when a listener of the
// terminal's input ends. This script runs a real omp in a pseudo-terminal with
// Simul's extension from this checkout and a fake model (stub.ts), so a run
// costs nothing. It is the card: it reads the record, answers with a paste, and
// checks what the asker got. Tern's own `tern.pane.write` is not part of it.
//
// Every file is under one fresh folder in /tmp, also omp's home and agent
// folder. It goes at the end, also on a failure or a signal.

import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const HERE = import.meta.dir;
const EXTENSION = path.resolve(HERE, "..", "..", "omp", "simul-feed.ts");
// omp takes keys for a dialog, and Enter as an approval, only some time after it opened (500 ms in omp 19.9.1).
const DIALOG_READY_MS = 700;
const DRAFT = "half a thought";
const LONG_TEXT_BYTES = 200 * 1024;

// What the record holds (omp/FEED.md), as far as this script reads it.
type Option = { label: unknown; description?: string; checked?: boolean };
type Field = { name: string; kind: string; question: string; value: string; options: Option[]; min?: number; other?: unknown };
type Block = { kind: string; field?: number; spans?: { text?: string }[] };
type Question = {
	id: string; kind: string; title: string; pane_only?: string; timeout?: number;
	declinable?: boolean; sections: { blocks: Block[] }[]; fields: Field[]; cards: { name: string }[];
	options: Option[]; initial?: number; message?: string;
	tool?: string; text?: string; rest?: string; session?: string;
};
type Ended = { id: string; by: string; how: string; msg?: string; pane?: string[]; replaced?: string[]; fault?: unknown };
type Refused = { msg?: string; id?: string; why: string; fields?: Record<string, string> };
type RecordFile = { v?: number; pid?: number; session?: string | null; seam?: string[]; listening?: boolean; questions: Question[]; ended: Ended[]; refused: Refused[] };
type Outcome = Partial<Ended & Refused> & { ok: boolean };
type FeedFile = { pid?: number; bound_at?: number; updated_at?: number; wait?: { ids?: string[] } | null };
type ModelRow = { name: string; results: string[] };

type Launch = "main" | "approvals" | "timeout" | "mcp";
type Case = { about: string; launch?: Launch; run: (check: Check) => Promise<void> };
type Check = (what: string, ok: unknown, evidence: unknown) => void;

// Cases -------------------------------------------------------------------------
// They run in this order; an omp of its own for each launch. A case ends with
// omp idle and its composer empty. A case that fails gets a new omp after it.

const CASES: Record<string, Case> = {
	form: {
		about: "the record of a form, its wait in the feed, refused answers, every value and note",
		async run(check) {
			await say("CASE MIXED");
			const q = await question("form");
			check("the record is omp's own reading", q.fields.length === 4 && q.fields[0].question === "Database" && q.fields[0].other === true
				&& q.sections[0].blocks[0].spans?.[0].text === "Intro text." && q.fields[2].min === 1, q.fields.map(f => [f.name, f.kind, f.question]));
			await waitNames(check, q);
			const whole = card(q);
			const wrong: [string, unknown][] = [
				["part of the form", { ...whole, fields: whole.fields.slice(1) }],
				["an option that is not there", card(q, { db: { on: [7] } })],
				["two picks for one", card(q, { db: { on: [0, 1] } })],
				["a wrong name", card(q, { why: { name: "x", text: "" } })],
				["no text", card(q, { why: { text: 5 } })],
				["nothing", null],
			];
			for (const [what, answer] of wrong) {
				const o = await outcome(send(q.id, answer));
				check(`${what} is refused and the form stays`, !o.ok && isOpen(q.id), o.why);
			}
			const sent = performance.now();
			const msg = send(q.id, card(q, { db: { on: [1] }, checks: { on: [1], other: "docs too" }, days: { text: "5" }, why: { text: "two\nlines" } },
				{ notes: [{ field: 0, option: 1, text: "we run it already" }, { field: 0, option: 0, text: "too small" }] }));
			const o = await outcome(msg);
			check("the answer is taken and `ended` names its message", o.ok && o.by === "card" && o.how === "answered", `${Math.round(performance.now() - sent)} ms ${JSON.stringify(o)}`);
			const [r] = await results("MIXED", 1);
			check("the model gets every value and note", [/"db": "pg"/, /"docs too"/, /"days": 5/, /two\\nlines/, /"v": "7"/, /we run it already/, /too small/].every(x => x.test(r)), r);
		},
	},
	same: {
		about: "the fields and defaults in the record equal those of omp's form",
		async run(check) {
			const from = others().length;
			await say("/samefields");
			const q = await question("form");
			const o = await outcome(send(q.id, card(q, {}, { flagged: true })));
			const got = await until("the asker's answer", () => others()[from]) as { fields: object[]; defaults: object; answer: object };
			const fields = q.fields.map(({ question: _question, ...field }) => field);
			check("the record's fields equal the fields of omp's form", fields.length > 0 && Bun.deepEquals(fields, got.fields), { record: fields, omp: got.fields });
			const placed = q.sections.flatMap(s => s.blocks).filter(b => b.kind === "field").map(b => b.field);
			check("each field has one place in the sections", Bun.deepEquals(placed, q.fields.map((_, i) => i)), placed);
			check("an answer that changes nothing gives omp's defaults", o.ok && Bun.deepEquals(got.answer, got.defaults), { answer: got.answer, defaults: got.defaults });
		},
	},
	rules: {
		about: "a broken rule is flagged once by its field, then the answer goes",
		async run(check) {
			await say("CASE RULES");
			const q = await question("form");
			const o = await outcome(send(q.id, card(q)));
			check("a broken rule is named by its field", !o.ok && o.why === "check" && o.fields?.[0] === "Required" && /Must match/.test(o.fields[1] ?? ""), o);
			const again = await outcome(send(q.id, card(q, {}, { flagged: true })));
			const [r] = await results("RULES", 1);
			check("a second Submit sends it, as in the pane", again.ok && /"code": "abc"/.test(r), r);
		},
	},
	odd: {
		about: "equal values, two fields of one name, a prefilled text",
		async run(check) {
			await say("CASE ODD");
			const q = await question("form");
			const o = await outcome(send(q.id, card(q, { 0: { on: [0, 2] }, 1: { on: [1] }, 2: { text: "the attic" } })));
			const [r] = await results("ODD", 1);
			check("each value arrives", o.ok && /"c": \[\s*"on",\s*"on"\s*\]/.test(r) && /"w": "the attic"/.test(r) && /"keep": "as it was"/.test(r), r);
		},
	},
	names: {
		about: "a field named like a member of every object; a text typed in the pane",
		async run(check) {
			await say("CASE NAMES");
			const q = await question("form");
			await Bun.sleep(DIALOG_READY_MS);
			key("hi"); // into the first field, in the pane
			await Bun.sleep(400);
			const o = await outcome(send(q.id, card(q)));
			const [r] = await results("NAMES", 1);
			check("both values arrive, and `pane` names the typed one", o.ok && /"b": "hi"/.test(r) && /"constructor": "kept"/.test(r) && Bun.deepEquals(o.pane, ["B"]), { pane: o.pane, r });
		},
	},
	both_sides: {
		about: "a pick made in the pane goes with the card's answer",
		async run(check) {
			const q = await pickedPostgres();
			const o = await outcome(send(q.id, card(q, { why: { text: "from the card", set: true } })));
			const [r] = await results("MIXED", 1);
			check("omp gets both parts", o.ok && /from the card/.test(r) && /"db": "pg"/.test(r), r);
			check("`pane` names what came from the pane", Bun.deepEquals(o.pane, ["Database"]), o);
		},
	},
	card_wins: {
		about: "what the person set on the card beats the pane, and `replaced` says so",
		async run(check) {
			const q = await pickedPostgres();
			const o = await outcome(send(q.id, card(q, { db: { on: [], other: "DuckDB", set: true } })));
			const [r] = await results("MIXED", 1);
			check("the card's pick goes, and `replaced` names the question", o.ok && !o.pane && Bun.deepEquals(o.replaced, ["Database"]) && /"db": "DuckDB"/.test(r), { replaced: o.replaced, r });
		},
	},
	group: {
		about: "a checkbox group joins the ticks of both sides",
		async run(check) {
			await say("CASE MIXED");
			const q = await question("form");
			await Bun.sleep(DIALOG_READY_MS);
			key("\t");
			await Bun.sleep(200);
			key(" "); // ticks Lint in the pane
			await Bun.sleep(400);
			const o = await outcome(send(q.id, card(q, { checks: { on: [1], set: [1] } })));
			const [r] = await results("MIXED", 1);
			check("a tick on the card keeps the tick made in the pane", o.ok && /"checks": \[\s*"lint",\s*"tests"\s*\]/.test(r) && o.pane?.[0] === "Checks" && !o.replaced, { pane: o.pane, replaced: o.replaced, r });
		},
	},
	group_clear: {
		about: "clearing a box ticked in the pane reports the replacement",
		async run(check) {
			await say("CASE MIXED");
			const q = await question("form");
			await Bun.sleep(DIALOG_READY_MS);
			key("\t");
			await Bun.sleep(200);
			key(" ");
			await Bun.sleep(400);
			const o = await outcome(send(q.id, card(q, { checks: { on: [], set: [0] } })));
			const [r] = await results("MIXED", 1);
			check("Lint is off and the receipt names Checks", o.ok && /"checks": \[\s*\]/.test(r) && Bun.deepEquals(o.replaced, ["Checks"]), { replaced: o.replaced, r });
		},
	},
	group_other: {
		about: "Other text equal to an option value is not an extra tick",
		async run(check) {
			const q = await paneOther();
			const o = await outcome(send(q.id, card(q, { checks: { on: [], other: "docs", set: ["other"] } })));
			const [r] = await results("MIXED", 1);
			check("only docs goes and the receipt names Checks", o.ok && /"checks": \[\s*"docs"\s*\]/.test(r) && Bun.deepEquals(o.replaced, ["Checks"]), { o, r });
		},
	},
	group_match: {
		about: "a lone pane value matching the card's tick counts as one pick",
		async run(check) {
			const q = await paneOther();
			const o = await outcome(send(q.id, card(q, { checks: { on: [0], set: [0] } })));
			const [r] = await results("MIXED", 1);
			check("Lint goes once", o.ok && /"checks": \[\s*"lint"\s*\]/.test(r) && !o.replaced && !o.pane, { o, r });
		},
	},
	group_repeat: {
		about: "a pane tick and matching Other text both survive an unrelated card tick",
		async run(check) {
			const q = await paneOther("lint");
			const o = await outcome(send(q.id, card(q, { checks: { on: [1], set: [1] } })));
			const [r] = await results("MIXED", 1);
			check("the two lint values survive", o.ok && /"checks": \[\s*"lint",\s*"tests",\s*"lint"\s*\]/.test(r)
				&& !o.replaced && o.pane?.[0] === "Checks", { o, r });
		},
	},
	group_order: {
		about: "Other matching an earlier checkbox stays text when the card edits Other",
		async run(check) {
			const q = await paneOther("tests");
			const o = await outcome(send(q.id, card(q, { checks: { on: [], other: "docs", set: ["other"] } })));
			const [r] = await results("MIXED", 1);
			check("Tests stays on and docs replaces lint", o.ok && /"checks": \[\s*"tests",\s*"docs"\s*\]/.test(r)
				&& o.replaced?.[0] === "Checks" && o.pane?.[0] === "Checks", { o, r });
		},
	},
	note_only: {
		about: "a note on the card does not undo the pane's pick",
		async run(check) {
			const q = await pickedPostgres();
			const o = await outcome(send(q.id, card(q, {}, { notes: [{ field: 0, option: 0, text: "too small" }] })));
			const [r] = await results("MIXED", 1);
			check("the pick and the note arrive", o.ok && /"db": "pg"/.test(r) && /SQLite \[db\] \(not chosen\) — too small/.test(r), r);
		},
	},
	deck: {
		about: "one answer for all cards of a deck",
		async run(check) {
			await say("CASE DECK");
			const q = await question("form");
			const o = await outcome(send(q.id, card(q, { a: true, b: false }, { notes: [{ card: 2, text: "ask me later" }] })));
			const [r] = await results("DECK", 1);
			check("two verdicts, a skipped card and a note arrive", o.ok && /"a": true/.test(r) && /"b": false/.test(r) && !/"c":/.test(r) && /ask me later/.test(r), r);
		},
	},
	deck_shared: {
		about: "a deck begun in the pane and finished on the card",
		async run(check) {
			await say("CASE DECK");
			const q = await question("form");
			await Bun.sleep(DIALOG_READY_MS);
			key("\x1b[C"); // the first card, in the pane
			await Bun.sleep(900);
			const o = await outcome(send(q.id, card(q, { b: false }, { notes: [{ card: 0, text: "soon" }] })));
			const [r] = await results("DECK", 1);
			check("omp gets both parts", o.ok && /"a": true/.test(r) && /"b": false/.test(r) && /First\?: Fix \[a=true\] — soon/.test(r) && o.pane?.[0] === "First?", { pane: o.pane, r });
		},
	},
	deck_skip: {
		about: "a Skip on the card beats the pane's verdict, and `replaced` says so",
		async run(check) {
			await say("CASE DECK");
			const q = await question("form");
			await Bun.sleep(DIALOG_READY_MS);
			key("\x1b[C"); // the first card, in the pane
			await Bun.sleep(900);
			const o = await outcome(send(q.id, card(q, { a: { to: null, set: true }, b: false })));
			const [r] = await results("DECK", 1);
			check("the first card has no verdict", o.ok && !/"a":/.test(r) && /"b": false/.test(r) && !o.pane && Bun.deepEquals(o.replaced, ["First?"]), { pane: o.pane, replaced: o.replaced, r });
		},
	},
	pane: {
		about: "omp's own form still answers; a later answer is refused at once",
		async run(check) {
			const q = await radio();
			await Bun.sleep(DIALOG_READY_MS);
			key("\r");
			const e = await end(q.id);
			check("Enter in the pane answers", e.by === "pane" && e.how === "answered", e);
			const late = await outcome(send(q.id, card(q)));
			check("an answer after it is refused", !late.ok && late.why === "gone", late);
			await Bun.sleep(500);
			const next = await radio();
			const o = await outcome(send(q.id, card(q)));
			check("nor does it reach the next, equal form", o.why === "gone" && isOpen(next.id), o);
			await outcome(send(next.id, card(next)));
		},
	},
	twice: {
		about: "two equal forms in a row: each gets its own answer",
		async run(check) {
			await say("CASE TWICE");
			const first = await question("form");
			await outcome(send(first.id, card(first, { go: { on: [1] } })));
			const second = await question("form", [first.id]);
			const again = await outcome(send(first.id, card(first, { go: { on: [1] } })));
			check("the first answer again does not reach the second", again.why === "gone" && isOpen(second.id), again);
			await outcome(send(second.id, card(second)));
			const r = await results("TWICE", 2);
			check("each got its own", /"no"/.test(r[0]) && /"yes"/.test(r[1]), r);
		},
	},
	race: {
		about: "two answers at once: one goes, the other learns that it did not",
		async run(check) {
			const q = await radio();
			const a = send(q.id, card(q, { go: { on: [1] } }));
			const b = send(q.id, card(q));
			const [x, y] = [await outcome(a), await outcome(b)];
			check("the first is taken, the second refused", x.ok && !y.ok && y.why === "gone" && endedOf(q.id).length === 1, [x, y]);
		},
	},
	cell: {
		about: "tool.ask in an eval cell",
		async run(check) {
			await say("CASE CELL");
			const q = await question("form");
			await outcome(send(q.id, card(q, { go: { on: [1] } })));
			const [r] = await results("CELL", 1);
			check("the cell gets the answer", /CELL GOT/.test(r) && /no/.test(r), r);
		},
	},
	config: {
		about: "omp's prompt before an agent changes a setting",
		async run(check) {
			await say("CASE CONFIG");
			const q = await question("select");
			check("it is a selector in the record", /wants to change/.test(q.title) && q.options.length === 3 && q.initial === 1, [q.title, q.options.map(o => o.label)]);
			const o = await outcome(send(q.id, { on: 1 }));
			const [r] = await results("CONFIG", 1);
			check("the answer lets omp change the setting", o.ok && !/denied|not approved/i.test(r), r);
		},
	},
	secret: {
		about: "a form with a password is for the pane only, and no value of it is in the record",
		async run(check) {
			await say("CASE SECRET");
			const q = await question("form");
			const o = await outcome(send(q.id, "cancel"));
			check("no answer is taken", q.pane_only === "password" && o.why === "pane only" && isOpen(q.id), { q, o });
			const file = fs.readFileSync(recordPath(), "utf8");
			check("the prefilled password is not in the record", !file.includes("hunter2"), `${file.length} characters read`);
			await Bun.sleep(400);
			await escTwice();
			await end(q.id);
		},
	},
	stop: {
		about: "Esc in the pane ends the question",
		async run(check) {
			const q = await radio();
			await Bun.sleep(500);
			await escTwice();
			const e = await end(q.id);
			check("it ends, and not by the card", e.by !== "card", e);
		},
	},
	message: {
		about: "a message in the pane ends the form",
		async run(check) {
			const q = await radio();
			await toComposer();
			await say("never mind, go on");
			const e = await end(q.id);
			check("omp closed it", e.by === "omp" && e.how === "closed", e);
		},
	},
	other: {
		about: "every dialog of ctx.ui, asked by another extension",
		async run(check) {
			const from = others().length;
			await say("/asks");
			const s = await question("select");
			check("the selector's options are in the record", s.options.length === 2 && s.options[1].description === "calm", s.options);
			const wrong = await outcome(send(s.id, { on: 5 }));
			check("an option that is not there is refused", !wrong.ok && isOpen(s.id), wrong);
			await outcome(send(s.id, { on: 1 }));
			const c = await question("confirm");
			check("a confirm is one question, not two", record().questions.length === 1 && c.message === "To production?", record().questions.map(q => q.kind));
			await outcome(send(c.id, true));
			await outcome(send((await question("input")).id, { text: "fix/x" }));
			await outcome(send((await question("editor")).id, { text: "a\nb" }));
			await outcome(send((await question("questions")).id, { answers: [{ on: [1] }] }));
			const got = await until("five answers", () => others().length >= from + 5 && others().slice(from));
			const asked = got[4].questions as { results: { selectedOptions: string[] }[] };
			check("select, confirm, input, editor and askDialog get their answers", got[0].select === "Blue" && got[1].confirm === true && got[2].input === "fix/x"
				&& got[3].editor === "a\nb" && asked.results[0].selectedOptions[0] === "No", got);
		},
	},
	early: {
		about: "an extension that loaded first and kept its context",
		async run(check) {
			const from = others().length;
			await say("/early");
			const q = await question("form");
			await outcome(send(q.id, card(q, { say: { text: "hello" } })));
			const got = await until("the asker's answer", () => others()[from]);
			check("it gets the card's answer", said(got) === "hello", got);
		},
	},
	both: {
		about: "two dialogs at once",
		async run(check) {
			const from = others().length;
			await say("/both");
			await until("two open questions", () => record().questions.length === 2);
			const [a, b] = record().questions;
			await outcome(send(b.id, { on: 1 }));
			check("the one behind can go first", isOpen(a.id) && !isOpen(b.id), [a.title, b.title]);
			await outcome(send(a.id, { on: 0 }));
			const got = await until("the asker's answers", () => others()[from]);
			check("each gets its own", Bun.deepEquals(got.both, ["1", "4"]), got);
		},
	},
	long: {
		about: "a text of 200 KB, with control characters, in one paste",
		async run(check) {
			const from = others().length;
			await say("/longtext");
			const q = await question("form");
			// The end of a paste, inside the text: JSON escapes it.
			const unit = "é\n\x1b[201~ 😀 \"q\" ";
			const text = unit.repeat(Math.ceil(LONG_TEXT_BYTES / Buffer.byteLength(unit)));
			const sent = performance.now();
			const o = await outcome(send(q.id, card(q, { text: { text, set: true } })));
			const ms = Math.round(performance.now() - sent);
			const got = await until("the asker's answer", () => others()[from]);
			check("it arrives whole", o.ok && got.sha === createHash("sha256").update(text).digest("hex"), `${Buffer.byteLength(text)} bytes sent, ${got.bytes} arrived, ${ms} ms`);
		},
	},
	bad_paste: {
		about: "a bad paste is consumed: the composer's draft and the open form stay",
		async run(check) {
			await say("CASE NAMES");
			const q = await question("form");
			await Bun.sleep(DIALOG_READY_MS);
			key("hi"); // the form has the keys: a paste that is not consumed goes into this field
			await Bun.sleep(400);
			await badPastes();
			check("the form stays open", isOpen(q.id), record().questions.map(x => x.id));
			const o = await outcome(send(q.id, card(q)));
			const [r] = await results("NAMES", 1);
			check("the text in the form's field is as it was", o.ok && /"b": "hi"/.test(r), r);

			await Bun.sleep(500);
			const next = await radio();
			await toComposer();
			key(DRAFT);
			await until("the draft", () => draft() === DRAFT);
			await badPastes();
			check("the composer's draft is as it was", draft() === DRAFT, draft());
			const gone = await outcome(send("0000000000000000", "cancel"));
			check("an answer to an unknown question is refused", gone.why === "gone" && draft() === DRAFT && isOpen(next.id), gone);
			const good = await outcome(send(next.id, card(next)));
			check("the next good answer goes", good.ok, good);
			await clearDraft();
		},
	},
	draft: {
		about: "an answer leaves the text in the pane's composer",
		async run(check) {
			const q = await radio();
			await toComposer();
			key(DRAFT);
			await until("the draft", () => draft() === DRAFT);
			const o = await outcome(send(q.id, card(q, { go: { on: [1] } })));
			await Bun.sleep(700);
			check("the draft stays", o.ok && draft() === DRAFT, draft());
			await clearDraft();
		},
	},
	editor: {
		about: "the person's editor has the terminal: the record says that nobody listens",
		async run(check) {
			const q = await radio();
			await toComposer();
			key("\x07"); // Ctrl+G, omp's external editor
			await until("the editor", () => fs.existsSync(`${EDITOR}.open`));
			check("`listening` is false while it runs, and the form stays", record().listening === false && isOpen(q.id), record().listening);
			key("typed in the editor\n"); // its only line: it ends then
			const typed = await until("the editor's input", () => fs.existsSync(`${EDITOR}.input`) && fs.readFileSync(`${EDITOR}.input`, "utf8"));
			check("it had the terminal: what the pane gets is its input", typed.includes("typed in the editor"), typed);
			await until("a record that listens again", () => record().listening === true);
			const o = await outcome(send(q.id, card(q, { go: { on: [1] } })));
			const [r] = await results("RADIO", 1);
			check("an answer goes after it ended", o.ok && /"no"/.test(r), { o, r });
		},
	},
	own: {
		about: "a dialog that the person opens is no question",
		async run(check) {
			await say("/goal");
			await until("omp's dialog", () => /Goal objective/.test(Bun.stripANSI(omp!.raw)));
			await Bun.sleep(500);
			check("the record stays empty", record().questions.length === 0, record().questions);
			await escTwice();
		},
	},
	sub: {
		about: "a subagent does not take the questions over",
		async run(check) {
			const { session } = record();
			await say("CASE SUB");
			const q = await question("form");
			await until("the subagent's turn", () => modelRows().slice(modelFrom).some(r => r.name === "CHILD"));
			await Bun.sleep(1500);
			const o = await outcome(send(q.id, card(q, { go: { on: [1], set: true } })));
			const r = await results("SUB", 2);
			check("an answer goes while it runs, and the record keeps its session", o.ok && /"no"/.test(r[1]) && record().session === session, [session, record().session].map(s => path.basename(String(s))));
			await Bun.sleep(1500);
			await answersOne(check, "an answer goes after it ended");
		},
	},
	full: {
		about: "a record that cannot be written stops nothing, and is written later",
		async run(check) {
			const known = record().questions.map(q => q.id);
			fs.chmodSync(QUESTIONS, 0o500);
			try {
				await say("CASE RADIO");
				await until("omp's dialog", () => /Go\?/.test(Bun.stripANSI(omp!.raw)));
				await Bun.sleep(900);
				key("\r");
				const [r] = await results("RADIO", 1);
				check("the pane works as always", /yes/.test(r), r);
			} finally { fs.chmodSync(QUESTIONS, 0o700); }
			await Bun.sleep(600);
			await say("CASE RADIO");
			const q = await question("form", known);
			fs.chmodSync(QUESTIONS, 0o500);
			let msg: string;
			try {
				msg = send(q.id, card(q, { go: { on: [1] } }));
				const [r] = await results("RADIO", 1);
				check("the answer reaches omp", /"no"/.test(r), r);
			} finally { fs.chmodSync(QUESTIONS, 0o700); }
			const o = await outcome(msg);
			check("`ended` comes when the folder takes files again", o.ok, o);
		},
	},
	new: {
		about: "/new ends an open question, and the next session's takes an answer",
		async run(check) {
			const { session } = record();
			const q = await radio();
			await toComposer();
			await say("/new");
			const e = await end(q.id);
			check("/new ends it", e.by === "omp", e);
			await until("the new session in the record", () => record().session !== session);
			await Bun.sleep(1500);
			await answersOne(check, "an answer goes after /new");
		},
	},
	resume: {
		about: "an answer after /resume in the same omp",
		async run(check) {
			await answersOne(check, "an answer goes before it"); // a session without a message has no file
			const first = String(record().session);
			await say("/new");
			const second = await until("the new session in the record", () => record().session !== first && record().session);
			await Bun.sleep(1500);
			// `<time>_<session id>.jsonl`
			await say(`/resume ${path.basename(first, ".jsonl").split("_").at(-1)}`);
			await until("the resumed session in the record", () => record().session !== second);
			check("the record names the resumed session", record().session === first, path.basename(String(record().session)));
			await Bun.sleep(1500);
			await answersOne(check, "an answer goes after /resume");
		},
	},
	fork: {
		about: "one answer after /fork gives one `ended` entry",
		async run(check) {
			await answersOne(check, "an answer goes before it");
			const { session } = record();
			await say("/fork");
			await until("the fork in the record", () => record().session !== session);
			await Bun.sleep(1500);
			await answersOne(check, "one answer, one `ended`, none refused");
		},
	},
	reload: {
		about: "one answer after two reloads gives one `ended` entry",
		async run(check) {
			for (let i = 0; i < 2; i++) {
				const bound = feed()?.bound_at;
				await say("/reload");
				await until("the reloaded extension's feed", () => feed()?.bound_at !== undefined && feed()?.bound_at !== bound);
				await Bun.sleep(1500);
			}
			await answersOne(check, "one answer, one `ended`, none refused");
		},
	},
	across: {
		about: "omp keeps a /reload until the open form ended",
		async run(check) {
			const from = others().length;
			const bound = feed()?.bound_at;
			await say("/early");
			const q = await question("form");
			await toComposer();
			await say("/reload");
			await Bun.sleep(1500);
			check("the form stays open and the extension stays", feed()?.bound_at === bound && isOpen(q.id), feed()?.bound_at);
			await outcome(send(q.id, card(q, { say: { text: "first this", set: true } })));
			const got = await until("the asker's answer", () => others()[from]);
			await until("the reloaded extension's feed", () => feed()?.bound_at !== undefined && feed()?.bound_at !== bound);
			check("the answer goes, then omp reloads", said(got) === "first this", got);
			await Bun.sleep(800);
		},
	},
	restore: {
		about: "an omp that died leaves its question; the restored one refuses the old answer",
		async run(check) {
			const q = await radio();
			const old = recordPath();
			const { session } = record();
			await Bun.sleep(DIALOG_READY_MS);
			await stopOmp("SIGKILL");
			const left = JSON.parse(fs.readFileSync(old, "utf8")) as RecordFile;
			check("the record of a dead omp stays, so its reader must look at the pid", left.questions.some(x => x.id === q.id), left.pid);
			await startOmp("main", ["--restore", String(session)]);
			const next = await radio();
			const o = await outcome(send(q.id, card(q)));
			check("an answer to the old question is refused", o.why === "gone" && isOpen(next.id), o);
			const good = await outcome(send(next.id, card(next)));
			check("the next question takes an answer", good.ok, good);
		},
	},
	approve: {
		about: "an approval in the record; a wrong answer is refused; Approve once runs the call",
		launch: "approvals",
		async run(check) {
			await say("CASE BASH");
			const q = await question("approval");
			check("the record holds the tool, the whole command and the session's label", !q.pane_only && q.tool === "bash" && q.text?.includes(COMMAND) && q.rest === undefined && q.session, q);
			await waitNames(check, q);
			for (const [what, answer] of [["a folder that omp does not offer", { approve: "folder", always: false, seen: seen(q, "Approve") }], ["a word that is no answer", { approve: "always", seen: seen(q, "Approve") }], ["cancel", "cancel"]] as const) {
				const o = await outcome(send(q.id, answer));
				check(`${what} is refused and the call waits`, !o.ok && isOpen(q.id), o.why);
			}
			const o = await outcome(send(q.id, approveOnce(q)));
			const [r] = await results("BASH", 1);
			check("the call runs", o.ok && o.by === "card" && RAN.test(r), { o, r });
		},
	},
	approve_guard: {
		about: "an approval of another text, or an answer that is 20 s old, is refused and the call waits",
		launch: "approvals",
		async run(check) {
			await say("CASE BASH");
			const q = await question("approval");
			const another = await outcome(send(q.id, approveOnce({ ...q, text: `${q.text} ` })));
			check("a wrong `seen` is refused and the call waits", !another.ok && another.why === "the card showed another call" && isOpen(q.id), another);
			const none = await outcome(send(q.id, { approve: "once" }));
			check("so is an approval without `seen`", !none.ok && isOpen(q.id), none);
			// The label is a part of it: a tap on Approve is no approval for the session.
			const label = await outcome(send(q.id, { approve: "session", seen: seen(q, "Approve") }));
			check("so is one for another button", !label.ok && isOpen(q.id), label);
			const old = Date.now() / 1000 - 20;
			for (const [what, answer] of [["approval", approveOnce(q)], ["denial", { deny: true }]] as const) {
				const o = await outcome(send(q.id, answer, old));
				check(`an ${what === "approval" ? "approval" : "answer that denies"}, 20 s old, is refused and the call waits`, !o.ok && o.why === "late" && isOpen(q.id), o);
			}
			const o = await outcome(send(q.id, approveOnce(q)));
			const [r] = await results("BASH", 1);
			check("a good approval then runs the call", o.ok && RAN.test(r), { o, r });
		},
	},
	approve_rest: {
		about: "omp's prompt cuts a value of 3,000 characters, and `rest` has it whole",
		launch: "approvals",
		async run(check) {
			await say("CASE WRITE");
			const q = await question("approval");
			check("`text` is cut, and `rest` holds the cut value whole", q.tool === "write" && !q.text?.includes(LONG_VALUE) && q.rest?.split("\n").includes(`content: ${LONG_VALUE}`),
				`text ${q.text?.length} characters, rest ${q.rest?.length}: ${q.rest?.slice(0, 60)}`);
			const { rest: _rest, ...cut } = q;
			const unseen = await outcome(send(q.id, approveOnce(cut)));
			check("an approval from a card that had no `rest` is refused", !unseen.ok && isOpen(q.id), unseen);
			const o = await outcome(send(q.id, approveOnce(q)));
			await results("WRITE", 1);
			const written = fs.existsSync(path.join(WORK, "long.txt")) ? fs.readFileSync(path.join(WORK, "long.txt"), "utf8") : "";
			check("the approved call writes the whole value", o.ok && written.trimEnd() === LONG_VALUE, { o, written: written.length });
		},
	},
	deny: {
		about: "Deny stops the call",
		launch: "approvals",
		async run(check) {
			await say("CASE BASH");
			const q = await question("approval");
			const o = await outcome(send(q.id, { deny: true }));
			const [r] = await results("BASH", 1);
			check("the call does not run, and the model learns it", o.ok && o.by === "card" && o.how === "declined" && !RAN.test(r) && /denied/.test(r), { o, r });
		},
	},
	approve_pane: {
		about: "omp's own approval dialog answers first",
		launch: "approvals",
		async run(check) {
			await say("CASE BASH");
			const q = await question("approval");
			await Bun.sleep(DIALOG_READY_MS);
			key("\r");
			const e = await end(q.id);
			const [r] = await results("BASH", 1);
			check("Enter in the pane approves", e.by === "pane" && e.how === "answered" && RAN.test(r), { e, r });
			const o = await outcome(send(q.id, { deny: true }));
			check("an answer after it is refused", o.why === "gone", o);
		},
	},
	approve_twice: {
		about: "two approvals in a row with equal commands have different ids",
		launch: "approvals",
		async run(check) {
			await say("CASE BASHTWICE");
			const first = await question("approval");
			await outcome(send(first.id, approveOnce(first)));
			const second = await question("approval", [first.id]);
			const again = await outcome(send(first.id, approveOnce(first)));
			check("the first approval again does not approve the second", second.text === first.text && again.why === "gone" && isOpen(second.id), { ids: [first.id, second.id], again });
			await outcome(send(second.id, { deny: true }));
			const r = await results("BASHTWICE", 2);
			check("each call got its own answer", RAN.test(r[0]) && !RAN.test(r[1]), r);
		},
	},
	// Last of its launch: omp asks for no bash call of this session after it.
	approve_session: {
		about: "Approve for this session: the next equal call does not ask",
		launch: "approvals",
		async run(check) {
			await say("CASE BASH");
			const q = await question("approval");
			const o = await outcome(send(q.id, { approve: "session", seen: seen(q, q.session!) }));
			const [r] = await results("BASH", 1);
			check("the call runs", o.ok && o.by === "card" && RAN.test(r), { o, r });
			await Bun.sleep(500);
			const before = record().ended.length;
			await say("CASE BASH");
			const [next] = await results("BASH", 1);
			check("the next call runs and asks nothing", RAN.test(next) && record().ended.length === before && record().questions.length === 0, next);
		},
	},
	timeout: {
		about: "omp's time limit ends a question, not the person (ask.timeout 3 s)",
		launch: "timeout",
		async run(check) {
			const q = await radio();
			const e = await end(q.id);
			check("a form ends by omp", e.by === "omp" && e.how === "timeout" && (q.timeout ?? 0) > 0, { timeout: q.timeout, e });
			await Bun.sleep(500);
			await say("CASE CONFIG");
			const s = await question("select");
			const picked = await end(s.id);
			check("a selector that picks by itself does too", picked.by === "omp" && picked.how === "timeout", picked);
		},
	},
	mcp: {
		about: "the form of an MCP server (mcp.ts), asked again after a wrong value",
		launch: "mcp",
		async run(check) {
			await say("CASE MCP");
			const q = await question("form");
			check("it can be declined", q.declinable === true, q.fields.map(f => f.question));
			await outcome(send(q.id, card(q, { people: { text: "0" } }, { flagged: true })));
			const again = await question("form", [q.id]);
			check("omp asks again with its reason", /Please fix/.test(JSON.stringify(again.sections)), again.sections);
			await outcome(send(again.id, card(again, { people: { text: "4" } }, { flagged: true })));
			const [r] = await results("MCP", 1);
			check("the server gets the answer", /ELICITED .*"people":4/.test(r), r);
		},
	},
};

// stub.ts's BASH, and what only a shell that ran it prints.
const COMMAND = "echo approved-$((40+2))";
const RAN = /approved-42/;
// The content of stub.ts's WRITE: longer than the 2,000 characters that omp's prompt shows of a value.
const LONG_VALUE = "0123456789".repeat(300);

// Options -----------------------------------------------------------------------

const LAUNCHES: Record<Launch, string> = {
	main: "omp with ask, eval, bash, write and task",
	approvals: "omp with --approval-mode always-ask",
	timeout: "omp with ask.timeout 3",
	mcp: "omp with an MCP server",
};

const HELP = `Usage: bun tools/omp-canary-questions/run.ts [options]

Runs a real omp in a pseudo-terminal with Simul's extension (omp/simul-feed.ts
of this checkout) and a fake model, reads omp's questions from the extension's
record, and answers them with a paste, as Simul's card does. Prints PASS or
FAIL with evidence for each check and exits 1 on any FAIL. It uses no real
model. See dev/notes/omp-canary.md.

Options:
  --omp PATH     the omp to check (default: omp on PATH)
  --only LIST    run only these cases: comma-separated names (default: all)
  --keep         keep the temporary folder (record, feed, sessions, model.jsonl,
                 screen.log) and print its path
  -h, --help     show this help

Cases:
${(Object.keys(LAUNCHES) as Launch[]).map(launch => `  ${LAUNCHES[launch]}:\n${casesOf(launch).map(name => `    ${name.padEnd(16)} ${CASES[name].about}`).join("\n")}`).join("\n")}`;

function casesOf(launch: Launch): string[] {
	return Object.keys(CASES).filter(name => (CASES[name].launch ?? "main") === launch);
}

function usage(message: string): never {
	console.error(`omp-canary-questions: ${message}\n\n${HELP}`);
	process.exit(2);
}

const opts = { omp: "omp", only: null as Set<string> | null, keep: false };
{
	const argv = process.argv.slice(2);
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i];
		const eq = arg.startsWith("--") ? arg.indexOf("=") : -1;
		const flag = eq < 0 ? arg : arg.slice(0, eq);
		const value = () => (eq < 0 ? argv[++i] : arg.slice(eq + 1)) ?? usage(`${flag} needs a value`);
		switch (flag) {
			case "-h":
			case "--help":
				console.log(HELP);
				process.exit(0);
			case "--omp": opts.omp = value(); break;
			case "--keep": opts.keep = true; break;
			case "--only": {
				const list = value().split(",").map(s => s.trim());
				const unknown = list.find(name => !Object.hasOwn(CASES, name));
				if (unknown !== undefined) usage(`no case ${JSON.stringify(unknown)}`);
				opts.only = new Set(list);
				break;
			}
			default: usage(`unknown option ${arg}`);
		}
	}
}
const OMP = opts.omp.includes("/") ? path.resolve(opts.omp) : Bun.which(opts.omp);
if (OMP === null || !fs.existsSync(OMP)) usage(`no omp at ${opts.omp}`);

// The temporary folder: everything this script and its omp write.
const TMP = fs.mkdtempSync(path.join(fs.realpathSync("/tmp"), "simul-omp-questions-"));
const FEED_DIR = path.join(TMP, "feed");
const QUESTIONS = path.join(FEED_DIR, "questions");
const AGENT = path.join(TMP, "agent");
const HOME = path.join(TMP, "home");
const WORK = path.join(TMP, "work");
const SCREEN_LOG = path.join(TMP, "screen.log");
// The person's editor: it says that it runs, waits for one line, and keeps it.
const EDITOR = path.join(TMP, "editor");

// Results -----------------------------------------------------------------------

let passed = 0;
let failed = 0;
function report(name: string, ok: unknown, evidence: unknown) {
	if (ok) passed++;
	else failed++;
	const text = (typeof evidence === "string" ? evidence : JSON.stringify(evidence)) ?? "none";
	console.log(`${ok ? "PASS" : "FAIL"} ${name} | ${text.replaceAll("\n", " ").slice(0, ok ? 330 : 2000)}`);
}

// omp in a pseudo-terminal --------------------------------------------------------

class Omp {
	readonly proc;
	// What omp drew since the last prompt (`say`).
	raw = "";
	exited = false;
	readonly #decoder = new TextDecoder();

	constructor(args: string[], env: Record<string, string>) {
		this.proc = Bun.spawn([OMP!, ...args], {
			cwd: WORK,
			env,
			terminal: {
				cols: 150,
				rows: 45,
				data: (_terminal, data) => {
					this.raw = (this.raw + this.#decoder.decode(data, { stream: true })).slice(-300_000);
					fs.appendFileSync(SCREEN_LOG, data);
				},
			},
		});
		void this.proc.exited.then(() => { this.exited = true; });
	}
}

let omp: Omp | null = null;
let stub: Bun.Subprocess | null = null;

const ENV: Record<string, string> = {
	// Nothing of the caller's: no TERN_* (its panes and sockets), no home, no agent folder.
	PATH: process.env.PATH ?? "",
	HOME,
	LANG: "en_US.UTF-8",
	TERM: "xterm-256color",
	PI_CODING_AGENT_DIR: AGENT,
	EDITOR,
	OMP_SKIP_SETUP: "1",
	PI_TEST_RUNTIME: "1",
	SIMUL_FEED_DIR: FEED_DIR,
	SIMUL_CANARY_DIR: TMP,
};

// The process ids below `root`, deepest last.
function descendants(root: number): number[] {
	const ps = Bun.spawnSync(["ps", "-A", "-o", "pid=,ppid="]).stdout.toString();
	const children = new Map<number, number[]>();
	for (const line of ps.split("\n")) {
		const [pid, ppid] = line.trim().split(/\s+/).map(Number);
		if (!pid || !ppid) continue;
		children.set(ppid, [...(children.get(ppid) ?? []), pid]);
	}
	const out: number[] = [];
	for (let queue = [root]; queue.length;) {
		const next = children.get(queue.shift()!) ?? [];
		out.push(...next);
		queue.push(...next);
	}
	return out;
}

async function stopOmp(signal: "SIGTERM" | "SIGKILL" = "SIGTERM") {
	if (omp === null) return;
	const { proc } = omp;
	if (!omp.exited) {
		const pids = [proc.pid, ...descendants(proc.pid)];
		for (const pid of pids) try { process.kill(pid, signal); } catch {}
		await Promise.race([proc.exited, Bun.sleep(3000)]);
		for (const pid of pids) try { process.kill(pid, "SIGKILL"); } catch {}
		await proc.exited;
	}
	try { proc.terminal?.close(); } catch {}
	omp = null;
}

async function startOmp(launch: Launch, more: string[] = []) {
	// Written again for each omp: the `config` case changes it.
	fs.writeFileSync(path.join(AGENT, "config.yml"), [
		"modelRoles:", "  default: smoke/alpha", "  smol: smoke/alpha",
		"memory:", '  backend: "off"',
		"autolearn:", "  enabled: false",
		"goal:", "  enabled: true",
		"startup:", "  checkUpdate: false",
		"ask:", '  notify: "off"', ...(launch === "timeout" ? ["  timeout: 3"] : []),
		"",
	].join("\n"));
	if (launch === "mcp") {
		fs.mkdirSync(path.join(WORK, ".omp"), { recursive: true });
		const probe = { type: "stdio", command: process.execPath, args: [path.join(HERE, "mcp.ts")] };
		fs.writeFileSync(path.join(WORK, ".omp", "mcp.json"), JSON.stringify({ mcpServers: { probe } }));
	}
	omp = new Omp([
		"--no-skills", "--no-rules", "--no-lsp", "--no-context-files", "--no-title",
		...(launch === "mcp" ? [] : ["--only-mcp=none", "--tools", "ask,eval,bash,write,task"]),
		...(launch === "approvals" ? ["--approval-mode", "always-ask"] : []),
		"--model", "smoke/alpha", "--session-dir", path.join(TMP, "sessions"),
		"-e", path.join(HERE, "other.ts"), "-e", EXTENSION, ...more,
	], ENV);
	await until("the record of the started omp", () => record().listening === true, 60);
	await Bun.sleep(1500);
}

// What omp and the asker hold -------------------------------------------------------

const recordPath = () => path.join(QUESTIONS, `${omp!.proc.pid}.json`);
function record(): RecordFile {
	try { return JSON.parse(fs.readFileSync(recordPath(), "utf8")); } catch { return { questions: [], ended: [], refused: [] }; }
}
const isOpen = (id: string) => record().questions.some(q => q.id === id);
const endedOf = (id: string) => record().ended.filter(e => e.id === id);

// The newest feed of this omp: a new session has a new file.
function feed(): FeedFile | undefined {
	let best: FeedFile | undefined;
	for (const name of fs.readdirSync(FEED_DIR)) {
		if (!name.endsWith(".json") || name.startsWith(".")) continue;
		try {
			const f = JSON.parse(fs.readFileSync(path.join(FEED_DIR, name), "utf8")) as FeedFile;
			if (f.pid === omp!.proc.pid && (f.updated_at ?? 0) >= (best?.updated_at ?? 0)) best = f;
		} catch { /* removed or rewritten between the listing and the read */ }
	}
	return best;
}

function rows<T>(name: string): T[] {
	let text: string;
	try { text = fs.readFileSync(path.join(TMP, name), "utf8"); } catch { return []; }
	// The last part is empty, or a line that is not whole yet.
	return text.split("\n").slice(0, -1).map(line => JSON.parse(line) as T);
}
const modelRows = () => rows<ModelRow>("model.jsonl");
const others = () => rows<Record<string, unknown>>("other.jsonl");
const said = (row: Record<string, unknown>) => (row.early as { data?: { say?: unknown } } | undefined)?.data?.say;
const draft = () => { try { return fs.readFileSync(path.join(TMP, "draft"), "utf8"); } catch { return ""; } };

function screen(): string {
	const text = Bun.stripANSI(omp?.raw.slice(-6000) ?? "").replace(/[^\x20-\x7e\n]/g, "");
	return text.split("\n").map(l => l.trim()).filter(Boolean).slice(-16).join(" / ");
}

async function until<T>(what: string, probe: () => T | undefined | null | false, seconds = 30): Promise<T> {
	const limit = Date.now() + seconds * 1000;
	for (;;) {
		const value = probe();
		if (value) return value;
		if (omp === null || omp.exited) throw new Error(`omp exited while waiting for ${what}; screen: ${screen()}`);
		if (Date.now() >= limit) {
			throw new Error(`no ${what} within ${seconds} s; record: ${JSON.stringify(record()).slice(0, 700)}; model: ${JSON.stringify(modelRows().at(-1))?.slice(0, 300)}; screen: ${screen()}`);
		}
		await Bun.sleep(20);
	}
}

const question = (kind: string, not: string[] = []) => until(`question of kind ${kind}`, () => record().questions.find(q => q.kind === kind && !not.includes(q.id)));
const end = (id: string) => until(`end of question ${id}`, () => endedOf(id)[0]);

// The rows of model.jsonl before the last case prompt.
let modelFrom = 0;
// The results of the last case prompt's tool calls, once the model has `count` of them.
const results = async (name: string, count: number) =>
	(await until(`${count} results of ${name} at the model`, () => modelRows().slice(modelFrom).findLast(r => r.name === name && r.results.length === count))).results;

// The person ------------------------------------------------------------------------

const key = (keys: string) => { omp!.proc.terminal!.write(keys); };

async function say(text: string) {
	if (text.startsWith("CASE")) modelFrom = modelRows().length;
	omp!.raw = "";
	key(text);
	await Bun.sleep(250);
	key("\r");
}

// Esc in a form hands the keys to the composer; a second one stops the turn.
async function toComposer() {
	await Bun.sleep(500);
	key("\x1b");
	await Bun.sleep(300);
}
async function escTwice() {
	key("\x1b");
	await Bun.sleep(400);
	key("\x1b");
	await Bun.sleep(400);
}
async function clearDraft() {
	key("\x15");
	await until("an empty composer", () => draft() === "");
}

async function radio(): Promise<Question> {
	const known = record().questions.map(q => q.id);
	await say("CASE RADIO");
	return question("form", known);
}

async function paneOther(tick?: "lint" | "tests"): Promise<Question> {
	await say("CASE MIXED");
	const q = await question("form");
	await Bun.sleep(DIALOG_READY_MS);
	for (const k of ["\t", tick === "lint" && " ", "\x1b[B", tick === "tests" && " ", "\x1b[B", " ", "lint"]) {
		if (!k) continue;
		key(k);
		await Bun.sleep(200);
	}
	return q;
}

// The MIXED form with its second option picked in the pane.
async function pickedPostgres(): Promise<Question> {
	await say("CASE MIXED");
	const q = await question("form");
	await Bun.sleep(DIALOG_READY_MS);
	key("\x1b[B");
	await Bun.sleep(150);
	key(" ");
	await Bun.sleep(400);
	return q;
}

// The card --------------------------------------------------------------------------

// The state of all that the card shows, with the person's changes by field name or index, and verdicts (or `{ to, set }`) by card name.
function card(q: Question, change: Record<string, object | boolean> = {}, more: object = {}) {
	return {
		fields: q.fields.map((f, i) => ({
			name: f.name,
			...(f.kind === "text" ? { text: f.value } : { on: f.options.flatMap((o, k) => (o.checked ? [k] : [])) }),
			...(change[i] ?? change[f.name] ?? {}) as object,
		})),
		cards: q.cards.map(c => {
			const own = change[c.name] ?? null;
			return { name: c.name, ...(own !== null && typeof own === "object" ? own : { to: own }) };
		}),
		...more,
	};
}

const paste = (body: string) => key(`\x1b[200~simul-answer:${body}\x1b[201~`);

let messages = 0;
function send(id: string, answer: unknown, at = Date.now() / 1000): string {
	const msg = `m${++messages}`;
	paste(JSON.stringify({ msg, id, at, answer }));
	return msg;
}

// What the card drew of an approval and the label of the button: the hub makes the same sum from its own question.
const seen = (q: Question, label: string) => createHash("sha256").update(`${q.text}\0${q.rest ?? ""}\0${label}`).digest("hex");
const approveOnce = (q: Question) => ({ approve: "once", seen: seen(q, "Approve") });

const outcome = (msg: string) => until(`outcome of ${msg}`, (): Outcome | undefined => {
	const { ended, refused } = record();
	const taken = ended.find(e => e.msg === msg);
	if (taken) return { ok: true, ...taken };
	const no = refused.find(r => r.msg === msg);
	return no && { ok: false, ...no };
});

async function badPastes() {
	for (const body of ["{nonsense", "", "null", "[]", '{"answer":"cancel"}']) {
		paste(body);
		await Bun.sleep(200);
	}
	await Bun.sleep(300); // the draft's file is up to 100 ms old
}

// One form, one answer: it is taken once, however many listeners omp holds.
async function answersOne(check: Check, what: string) {
	const q = await radio();
	const msg = send(q.id, card(q, { go: { on: [1] } }));
	const o = await outcome(msg);
	const [r] = await results("RADIO", 1);
	await Bun.sleep(500);
	const { ended, refused } = record();
	const count = [ended.filter(e => e.id === q.id).length, refused.filter(e => e.msg === msg).length];
	check(what, o.ok && /"no"/.test(r) && count[0] === 1 && count[1] === 0, { by: o.by, how: o.how, ended: count[0], refused: count[1] });
}

// The feed names the open question by the record's id, once: a card's dismissal ends when one id of `wait.ids` goes.
async function waitNames(check: Check, q: Question) {
	await Bun.sleep(700); // the feed follows within 250 ms
	const ids = feed()?.wait?.ids;
	check("the feed's `wait.ids` holds the record's id, and nothing else", Bun.deepEquals(ids, [q.id]), { ids, id: q.id });
}

// Run -------------------------------------------------------------------------------

async function startStub() {
	const proc = Bun.spawn([process.execPath, path.join(HERE, "stub.ts")], { env: { ...ENV }, stdout: "pipe", stderr: "inherit" });
	stub = proc;
	const { value } = await proc.stdout.getReader().read();
	const port = Number(new TextDecoder().decode(value).trim());
	if (!port) throw new Error("the fake model gave no port");
	const alpha = { id: "alpha", name: "Smoke alpha", input: ["text"], contextWindow: 200_000, maxTokens: 4096 };
	const smoke = { baseUrl: `http://127.0.0.1:${port}/v1`, apiKey: "unused", api: "openai-completions", models: [alpha] };
	fs.writeFileSync(path.join(AGENT, "models.yml"), JSON.stringify({ providers: { smoke } }));
}

async function main() {
	for (const dir of [FEED_DIR, AGENT, HOME, WORK]) fs.mkdirSync(dir, { mode: 0o700 });
	fs.writeFileSync(EDITOR, `#!/bin/sh\n: > '${EDITOR}.open'\nIFS= read -r typed\nprintf '%s' "$typed" > '${EDITOR}.input'\n`, { mode: 0o700 });
	const version = Bun.spawnSync([OMP!, "--version"], { env: ENV }).stdout.toString().trim();
	console.log(`omp questions canary: ${OMP} (${version})\nextension: ${EXTENSION}\nfolder: ${TMP}`);
	await startStub();

	for (const launch of Object.keys(LAUNCHES) as Launch[]) {
		const names = casesOf(launch).filter(name => opts.only === null || opts.only.has(name));
		if (names.length === 0) continue;
		console.log(`\n== ${LAUNCHES[launch]}`);
		for (const name of names) {
			try {
				if (omp === null) {
					await startOmp(launch);
					const { v, pid, seam } = record();
					const mode = fs.statSync(recordPath()).mode & 0o777;
					report("start: the hub is behind omp's dialogs and writes its record", v === 1 && pid === omp!.proc.pid && mode === 0o600 && (seam?.length ?? 0) >= 8, { v, pid, mode: mode.toString(8), seam });
				}
				await CASES[name].run((what, ok, evidence) => report(`${name}: ${what}`, ok, evidence));
				await Bun.sleep(700); // the turn ends
			} catch (err) {
				report(`${name}: the case ran to its end`, false, err instanceof Error ? err.message : String(err));
				await stopOmp(); // the next case gets a new one
			}
		}
		await stopOmp();
	}
}

// Cleanup on every way out: omp, its children and the fake model stop, the folder goes.
let cleaning: Promise<void> | null = null;
const cleanup = () => cleaning ??= (async () => {
	await stopOmp();
	stub?.kill();
	await stub?.exited;
	if (opts.keep) console.log(`\nkept ${TMP}`);
	else fs.rmSync(TMP, { recursive: true, force: true });
})();
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) {
	process.on(signal, () => { void cleanup().finally(() => process.exit(130)); });
}

try {
	await main();
} catch (err) {
	report("canary error", false, err instanceof Error ? err.stack ?? err.message : String(err));
} finally {
	await cleanup();
}
console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed > 0 ? 1 : 0);
