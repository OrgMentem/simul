#!/usr/bin/env bun
// The screen canary's judge (tools/omp-canary-screen/run runs it): reads the
// probe's snapshots of what omp drew in the sandbox, runs lib/omp_words.luau
// on them through eval.luau (Simul's own code, not a copy), and prints one
// PASS, FAIL or NOT-COVERED line per OmpWords entry that Simul reads from
// omp's screen, with evidence. Exit 1 on any FAIL.
//
//   bun tools/omp-canary-screen/check.ts WORK
//
// WORK/marks.json, written by the runner: `values` (what it typed) and
// `steps` (the snapshot file that showed each step, or null when the step did
// not show).

import fs from "node:fs";
import path from "node:path";

// The parts of TSP nodes that the checks read. The files come from this
// canary's own probe (Tern's surface reads), so they are taken as this shape,
// and every read below still allows a missing field.
type Span = { t?: string; s?: string };
type Props = {
	role?: string; text?: string; title?: string; on?: boolean;
	spans?: Span[]; label?: Span[]; detail?: Span[]; decor?: { richAtom?: { type?: string } }[];
};
type Node = { id?: string; k?: string; p?: Props; c?: Node[] };
type Snap = { pane: number; dock?: Node; layer?: Node; rows?: Node[] };
// What the runner typed and counted (run, `values`).
type Values = {
	NOTE_OPTION: string; NOTE_TEXT: string; OTHER_TEXT: string; PASSWORD: string; LONG_LABEL: string;
	DECK_CARDS: number; deck_at: number; [notCovered: `no_${string}`]: string | undefined;
};
type Message = { role?: string; toolName?: string; timestamp?: number; content?: { type?: string; text?: string }[] };

const WORK = process.argv[2];
if (!WORK) {
	console.error("usage: bun tools/omp-canary-screen/check.ts WORK");
	process.exit(2);
}
const HERE = import.meta.dir;
const marks = JSON.parse(fs.readFileSync(path.join(WORK, "marks.json"), "utf8"));
const values: Values = marks.values;
const steps: Record<string, string | null> = marks.steps ?? {};

const snap = (step: string): Snap | null => {
	const file = steps[step];
	return file ? JSON.parse(fs.readFileSync(file, "utf8")) : null;
};
function* walk(node: Node | Node[] | undefined | null): Generator<Node> {
	if (Array.isArray(node)) {
		for (const kid of node) yield* walk(kid);
	} else if (node && typeof node === "object") {
		yield node;
		if (Array.isArray(node.c)) yield* walk(node.c);
	}
}
const all = (s: Snap | null) => (s ? [...walk(s.dock), ...walk(s.layer), ...walk(s.rows)] : []);
const role = (n: Node) => n.p?.role;
const spansText = (n: Node) => (n.p?.spans ?? []).map(x => x?.t ?? "").join("");
const textOf = (n: Node) => (typeof n.p?.text === "string" ? n.p.text : spansText(n));
const composer = (s: Snap | null) => {
	for (const n of walk(s?.dock)) if (role(n) === "omp.composer.line") return n.c?.find(k => k.k === "editor");
	return undefined;
};
// The open ask card of a snapshot: in the dock (omp 19.9), else the newest row.
const card = (s: Snap | null) => [...(s?.rows ?? []), ...walk(s?.dock)].filter(n => role(n) === "omp.ask.card").at(-1);
const q = (x: unknown) => JSON.stringify(x);

// lib/omp_words.luau on a batch of inputs, through eval.luau.
type Call = { fn: string; args?: unknown[] };
// What eval.luau gives for {"fn":"Ask.read_pane"}: lib/ask.luau's read of the
// pane, which finds the dialog where omp drew it, as the window does.
type Read = {
	deck?: { at: number; of: number; done: boolean }; step?: string; note_for?: string; field?: string;
	save?: string; keep?: string; notes?: Record<string, string>; editors?: Record<string, boolean>;
} | null;
const askRead = (s: Snap | null) =>
	(words([{ fn: "Ask.read_pane", args: [{ dock: s?.dock, layer: s?.layer, last: s?.rows?.at(-1) }] }]) as Read[])[0];
function words(calls: Call[]): unknown[] {
	const out = Bun.spawnSync(["luau", path.join(HERE, "eval.luau"), "-a", JSON.stringify(calls)]);
	if (out.exitCode !== 0) throw new Error(`eval.luau failed: ${out.stderr.toString().trim()}`);
	return out.stdout.toString().trimEnd().split("\n").map(line => JSON.parse(line));
}

let failed = 0;
function report(state: "PASS" | "FAIL" | "NOT-COVERED", entry: string, evidence: string) {
	if (state === "FAIL") failed++;
	console.log(`${state.padEnd(11)} ${entry}`);
	for (const line of evidence.split("\n")) console.log(`            ${line}`);
}
// A step that did not show is a FAIL of the entries it should show: a new omp
// that no longer draws the step's surface needs a look too.
function missing(entry: string, ...need: string[]): boolean {
	const gone = need.filter(s => !steps[s]);
	if (gone.length) report("FAIL", entry, `step ${gone.join(", ")} did not show (see the runner's log above)`);
	return gone.length > 0;
}

// Queue ----------------------------------------------------------------------
{
	const typed = textOf(composer(snap("steer_typed")) ?? {});
	const items = all(snap("steer_queued")).filter(n => role(n) === "omp.queue.item");
	const item = items.find(n => (n.c ?? []).some(k => k.k === "text" && String(k.p?.text ?? "").includes("steer line one")));
	const shown = item?.c?.find(k => k.k === "text")?.p?.text;
	const [steering, expected] = words([{ fn: "QUEUE_STEERING" }, { fn: "queue_text", args: [typed] }]);
	if (!missing("QUEUE_STEERING", "steer_queued")) {
		report(item?.p?.title === steering ? "PASS" : "FAIL", "QUEUE_STEERING",
			`queued steer row (omp.queue.item) title ${q(item?.p?.title)}; OmpWords ${q(steering)}; rows ${q(items.map(n => n.p?.title))}`);
	}
	if (!missing("queue_text", "steer_typed", "steer_queued")) {
		report(shown !== undefined && shown === expected ? "PASS" : "FAIL", "queue_text (\" ↵ \")",
			`composer held ${q(typed)}; queue_text gives ${q(expected)}; omp's row shows ${q(shown)}`);
	}
}

// Ask card -------------------------------------------------------------------
{
	const option = String(values.NOTE_OPTION);
	if (!missing("note_for", "note_open")) {
		// omp 19.0 to 19.6: a heading text (omp.ask.note); omp 19.7: the note
		// editor's title (omp.ask.note.editor).
		const nodes = [...walk(card(snap("note_open")))];
		const notes = [
			...nodes.filter(n => role(n) === "omp.ask.note").map(textOf),
			...nodes.filter(n => role(n) === "omp.ask.note.editor").map(n => String(n.p?.title ?? "")),
		];
		const got = words(notes.map(t => ({ fn: "note_for", args: [t] })));
		report(got.includes(option) ? "PASS" : "FAIL", "note_for (\"Note for <label>\")",
			`omp.ask.note texts and omp.ask.note.editor titles ${q(notes)}; note_for gives ${q(got)}; the highlighted option is ${q(option)}`);
		// Simul's reader on the drawn card: the note step, with the editor that
		// takes the note and the ids that Save and Keep go to.
		const read = askRead(snap("note_open"));
		const ok = read?.step === "note" && read.note_for === option && !!read.field && !!read.save && !!read.keep;
		report(ok ? "PASS" : "FAIL", "note step (lib/ask.luau Ask.read_pane reads omp's open note)", `Ask.read_pane gives ${q(read)}`);
	}
	if (!missing("note_mark (saved note)", "note_saved")) {
		const item = [...walk(card(snap("note_saved")))].find(n => n.k === "item"
			&& (n.p?.label ?? []).map(x => x?.t ?? "").join("").trim() === option);
		const detail = item?.p?.detail ?? [];
		const marks = words(detail.map(s => ({ fn: "note_mark", args: [String(s?.t ?? ""), String(s?.s ?? "")] })));
		// The first field's first option (lib/ask.luau option_note: after the
		// mark, or the whole detail when omp draws no mark).
		const note = askRead(snap("note_saved"))?.notes?.["1.1"] ?? null;
		report(note === values.NOTE_TEXT ? "PASS" : "FAIL", "note_mark (saved note)",
			`option ${q(option)} detail ${q(detail)}; note_mark per span ${q(marks)}; Ask.read_pane gives the note ${q(note)}, typed ${q(values.NOTE_TEXT)}`);
	}
	if (!missing("Other's editor (lib/ask.luau Ask.read_pane)", "other_input")) {
		const read = askRead(snap("other_input"));
		report(read?.editors?.["2"] ? "PASS" : "FAIL", "Other's editor (lib/ask.luau Ask.read_pane)",
			`the second field's Other is open; Ask.read_pane gives editors ${q(read?.editors ?? null)}`);
	}
	if (!missing("OTHER / other_typed", "other_done", "answered")) {
		const pills = [...walk(card(snap("other_done")))].filter(n => role(n) === "omp.ask.pill");
		const labels = pills.map(n => String(n.p?.text ?? "").trim());
		const typed = words(labels.map(t => ({ fn: "other_typed", args: [t] })));
		const own = typed.find(t => typeof t === "string") as string | undefined;
		const answers = all(snap("answered")).filter(n => role(n) === "omp.tool.answer")
			.map(n => [...walk(n)].map(spansText).join(""));
		const [other] = words([{ fn: "OTHER" }]);
		const row = `${other}${values.OTHER_TEXT}`;
		report(own?.trim() === values.OTHER_TEXT && answers.includes(row) ? "PASS" : "FAIL", "OTHER / other_typed (\"Other: \")",
			`pills ${q(labels)}; other_typed gives ${q(typed)}, typed ${q(values.OTHER_TEXT)}; `
				+ `answer rows (omp.tool.answer) ${q(answers)}, OTHER .. typed ${q(row)}`);
	}
	if (!missing("cut_head (…)", "form_start")) {
		const pill = [...walk(card(snap("form_start")))].find(n => role(n) === "omp.ask.pill" && n.p?.title === values.LONG_LABEL);
		const shown = String(pill?.p?.text ?? "");
		const [head] = words([{ fn: "cut_head", args: [shown] }]);
		const ok = typeof head === "string" && String(values.LONG_LABEL).startsWith(head);
		report(ok ? "PASS" : "FAIL", "cut_head (…)",
			`pill of ${q(values.LONG_LABEL)} shows ${q(pill ? shown : null)}; cut_head gives ${q(head)}`);
	}
	if (!missing("mask (•)", "masked")) {
		const fold = [...walk(card(snap("masked")))].find(n => role(n) === "omp.ask.fold.answer" && String(n.id).includes("/g2/"));
		const shown = fold ? spansText(fold) : null;
		const [mask] = words([{ fn: "mask", args: [values.PASSWORD] }]);
		const rows = steps.answered ? all(snap("answered")).filter(n => role(n) === "omp.tool.answer").map(n => [...walk(n)].map(spansText).join("")) : [];
		const row = rows.find(r => /^•+$/.test(r));
		report(shown === mask ? "PASS" : "FAIL", "mask (•)",
			`password ${q(values.PASSWORD)} (${[...String(values.PASSWORD)].length} characters): folded field (omp.ask.fold.answer) shows ${q(shown)}, mask gives ${q(mask)}`
				+ (row === undefined ? "" : `\nnote: the submitted answer row shows ${[...row].length} dots (omp caps it at 12); Simul does not read that row for a form`));
	}
	if (!missing("DECK_PIP (●)", "deck")) {
		const nodes = [...walk(card(snap("deck")))].filter(n => role(n) === "omp.swipe.pips");
		const spans = nodes.flatMap(n => n.p?.spans ?? []);
		const [pip] = words([{ fn: "DECK_PIP" }]);
		const count = spans.filter(s => s?.t === pip).length;
		report(count === values.DECK_CARDS ? "PASS" : "FAIL", "DECK_PIP (●)",
			`${values.DECK_CARDS} cards; ${count} spans ${q(pip)} in ${nodes.length} omp.swipe.pips node(s)`);
		// Simul's own deck reader (lib/ask.luau Ask.read_pane) on the pane: it
		// must count every pip omp drew and put the card on top at the accent pip.
		const pips = spans.filter(s => s?.t === pip);
		const accent = pips.findIndex(s => String(s?.s ?? "").includes("accent")) + 1;
		const deck = askRead(snap("deck"))?.deck ?? null;
		const ok = deck !== null && deck.of === count && count === values.DECK_CARDS && !deck.done && accent > 0 && deck.at === accent;
		report(ok ? "PASS" : "FAIL", "DECK_PIP layout (lib/ask.luau Ask.read_pane reads the drawn deck)",
			`omp drew ${count} pips in ${nodes.length} omp.swipe.pips node(s), accent pip ${accent || "none"} (styles ${q(pips.map(s => s?.s ?? null))}); Ask.read_pane gives deck ${q(deck)}`);
	}
}

// Cancelled ask: the card's Cancel ----------------------------------------------
if (!missing("ASK_CANCELLED", "deck", "deck_cancelled")) {
	const results: { text: string; at: number }[] = [];
	for (const name of fs.readdirSync(path.join(WORK, "sessions")).filter(n => n.endsWith(".jsonl"))) {
		for (const line of fs.readFileSync(path.join(WORK, "sessions", name), "utf8").split("\n")) {
			if (!line) continue;
			const m: Message | undefined = JSON.parse(line).message;
			if (m?.role !== "toolResult" || m.toolName !== "ask") continue;
			const text = (m.content ?? []).filter(p => p?.type === "text").map(p => p.text ?? "").join("\n").trim();
			results.push({ text, at: Number(m.timestamp) / 1000 });
		}
	}
	const result = results.filter(r => r.at >= Number(values.deck_at) - 1).at(-1);
	const [cancelled] = words([{ fn: "ASK_CANCELLED" }]);
	report(result?.text === cancelled ? "PASS" : "FAIL", "ASK_CANCELLED (the card's Cancel)",
		`deck ask toolResult text ${q(result?.text ?? null)}; OmpWords ${q(cancelled)}`);
}

// Composer attachments -------------------------------------------------------
{
	const plain = textOf(composer(snap("steer_typed")) ?? {});
	for (const kind of ["paste", "image", "video"]) {
		const entry = `has_attachment (${kind} chip)`;
		const why = values[`no_${kind}`];
		if (why) {
			report("NOT-COVERED", entry, why);
			continue;
		}
		if (missing(entry, `attach_${kind}`)) continue;
		const field = composer(snap(`attach_${kind}`));
		const text = String(field?.p?.text ?? "");
		const [got, control] = words([{ fn: "has_attachment", args: [text] }, { fn: "has_attachment", args: [plain] }]);
		report(got === true && control === false ? "PASS" : "FAIL", entry,
			`composer text ${q(text)} (decor ${q((field?.p?.decor ?? []).map(d => d?.richAtom?.type))}) gives ${q(got)}; a plain draft ${q(plain)} gives ${q(control)}`);
	}
	report("NOT-COVERED", "has_attachment ([Image #1], [Video #1], [Paste #1] text markers)",
		"omp's composer in Tern draws chips; it never showed these markers");
	report("NOT-COVERED", "has_attachment (emoji and ASCII chip presets)",
		"omp in Tern drew the Nerd Font chip even with `symbolPreset: ascii` in the --config overlay (2026-12-12), so the other presets cannot be shown here");
}

console.log(failed ? `\n${failed} FAIL` : "\nno FAIL");
process.exit(failed ? 1 : 0);
