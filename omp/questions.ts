// omp's questions as data (FEED.md §4.18): each question that omp puts to the
// person at its pane, and an answer from Simul's card as one message. omp's own
// dialog stays open beside it. The first answer wins and closes the other side.
//
// The hub stands behind the methods of omp's dialog controller, not behind
// `ctx.ui`: omp opens its settings prompts on the controller itself (omp 19.9.1).
// It holds no folder and no timer, and it subscribes to no event. The feed writer
// (simul-feed.ts) writes the record, hears the pastes and passes the approvals on.
//
// A fault in here must never stop omp's own dialog.

import { createHash, randomBytes } from "node:crypto";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { clip, line, obj, str, type Obj } from "./turns.ts";

// `ended` and `refused` keep this many entries each.
const KEEP = 64;
// A larger question is for the pane: the record is written whole at each change.
const QUESTION_MAX_BYTES = 64 * 1024;
const ANSWER_MAX_BYTES = 1 << 20;
const RECORD_MAX_BYTES = 1 << 20; // Simul reads no larger record (lib/question_view.luau)
const TITLE_CHARS = 600; // LIMIT.question of the feed: the title is also the wait's label
const MSG = /^[\w.-]{1,64}$/;
// omp or Tern can hold a paste (a stopped process, a pane that wakes), and an
// approval that comes late can meet a person who decided otherwise since.
const APPROVAL_MAX_AGE_S = 10;

type Call = (args: unknown[]) => unknown;
// What goes to omp, the questions with a part from the pane, and those where the card's answer replaced a different one.
type Result = { value: unknown; pane?: string[]; replaced?: string[] };
// Makes the value that omp's own dialog would give. `held`: what the pane's form held when it closed.
type Finish = (held?: Obj) => Result;
// One question read once: what its record says, and how an answer is read. `parse` refuses a wrong answer.
type Read = { data: Obj; parse(answer: unknown): Finish };
type Question = Obj & { id: string; at: number; kind: string; title: string };
type End = {
	by: "card" | "pane" | "omp"; how: "answered" | "cancelled" | "declined" | "timeout" | "closed" | "failed";
	msg?: string; pane?: string[]; replaced?: string[]; fault?: string;
};
// `fields`: each field's own reason, by its index. An answer with no valid `msg` or `id` has none here.
type Refusal = { msg?: string; id?: string; why: string; fields?: Record<string, string> };
type Open = {
	question: Question;
	// Gives the answer, sent at `at`, to omp whole, or throws and changes nothing.
	take(answer: unknown, at: unknown): Omit<End, "by" | "msg">;
	// A tool approval: omp's id for it (null before omp 19.6), its call, and the end of its abort listener.
	approval?: { id: string | null; call: string; over: AbortController };
};
type State = { open: Map<string, Open>; ended: (End & { id: string; at: number })[]; refused: (Refusal & { at: number })[] };
type Resolver = (approvalId: string, answer: unknown) => boolean;
// One of omp's dialogs with its question open. `given`: the dialog's own
// arguments, with a signal that also closes it for the card's answer.
type Asked = { given: unknown[]; promise: Promise<unknown>; settled(value: unknown): void; failed(err: unknown): void };

const now = () => Date.now() / 1000;
const words = (value: unknown): string => (typeof value === "string" ? value : "");
const isIndex = (value: unknown, count: number): value is number => Number.isInteger(value) && (value as number) >= 0 && (value as number) < count;

// Why an answer changed nothing. A question outlives a reload of this file, and
// its reader then throws the older file's class: tell it by its name.
class Refused extends Error {
	override name = "SimulRefused";
	constructor(why: string, readonly fields?: Record<string, string>) { super(why); }
}
const refuse = (why: string): never => { throw new Refused(why); };
const isRefused = (err: unknown): err is Refused => err instanceof Error && err.name === "SimulRefused";
const PANE_ONLY = "pane only";
const forPane = () => refuse(PANE_ONLY);

// The picks among `count` options, each once; null for anything else.
function picksOf(value: unknown, count: number): number[] | null {
	return Array.isArray(value) && new Set(value).size === value.length && value.every(pick => isIndex(pick, count)) ? value : null;
}

// The card's part for each of `own`, by position, with the name as a check.
function partsOf(value: unknown, own: { name: string }[]): Obj[] | null {
	if (!Array.isArray(value) || value.length !== own.length) return null;
	return value.every((part, i) => obj(part)?.name === own[i]!.name) ? value : null;
}

// Forms -----------------------------------------------------------------------

// omp's reading of a form, as far as the hub needs it (`tools/html-form`, omp 19.9.1).
type ChoiceField = { kind: "choice"; name: string; type?: undefined; multi: boolean; other: boolean; options: { value: string; label: unknown; checked: boolean }[] };
type TextField = { kind: "text"; name: string; type: string; multiline: boolean };
type FormField = ChoiceField | TextField;
type FormBlock = { kind: string; field?: FormField; src?: string; alt?: string };
type FormCard = { name: string; blocks: FormBlock[]; yes: string; no: string };
type Form = { sections: { title: unknown; blocks: FormBlock[] }[]; fields: FormField[]; hidden: [string, string][]; cards: FormCard[] };
type FormReader = {
	parseHtmlForm(html: string): Form;
	spansText(spans: unknown): string;
	choiceValue(field: ChoiceField, on: ReadonlySet<number>, other?: string): unknown;
	textValue(field: TextField, text: string): unknown;
	fieldError(field: FormField, value: unknown): string | undefined;
	fieldQuestions(form: Form): Map<FormField, string>;
	cardQuestion(card: FormCard): string;
	defaultFormData(form: Form): Obj;
};
const FORM_READER: (keyof FormReader)[] = ["parseHtmlForm", "spansText", "choiceValue", "textValue", "fieldError", "fieldQuestions", "cardQuestion", "defaultFormData"];

// Without omp's own reader a form is for the pane only.
let reader: FormReader | undefined;

// omp's prototypes that the hub stands behind: the dialog controller's, and the
// interactive mode's, whose `suspend` gives the terminal away. A missing one is undefined.
export type Seams = { controller?: Obj; mode?: Obj };

// Loads omp's modules once.
// `version`: omp's. Before 19.7 an answer cannot hold a note on an option that is
// not chosen: omp fails the whole answer (seen in 19.4.1). Its forms stay the pane's.
export async function load(version: string | null): Promise<Seams> {
	// Literal paths: omp 19.4.1 resolves no other in an extension. Not static
	// imports: an omp that lacks one would not load the feed.
	const [parse, data, ui, interactive] = await Promise.all([
		import("@oh-my-pi/pi-coding-agent/tools/html-form/parse").catch(() => undefined),
		import("@oh-my-pi/pi-coding-agent/tools/html-form/data").catch(() => undefined),
		import("@oh-my-pi/pi-coding-agent/modes/controllers/extension-ui-controller").catch(() => undefined),
		import("@oh-my-pi/pi-coding-agent/modes/interactive-mode").catch(() => undefined),
	]);
	const parts: Obj = { ...obj(parse), ...obj(data) };
	reader = !/^(19\.([0-6])|1[0-8]|\d)\./.test(version ?? "") && FORM_READER.every(name => typeof parts[name] === "function") ? parts as unknown as FormReader : undefined;
	return {
		controller: obj((ui as { ExtensionUiController?: { prototype?: unknown } } | undefined)?.ExtensionUiController?.prototype),
		mode: obj((interactive as { InteractiveMode?: { prototype?: unknown } } | undefined)?.InteractiveMode?.prototype),
	};
}

// One side's state of a field. `set`: what the person set on the card.
type Filled = { on: ReadonlySet<number>; other?: string; set?: unknown; value: unknown };
// A note on an option of a field, or on a card (`card` is -1 without one).
type Note = { card: number; field: number; option: number; text: string };

// The absolute path of a form's local picture, from `folder` as omp's form has
// it (`ui/forms/html-form/media.ts`). None for a web address or a `data:` one.
export function picturePath(src: string, folder: string | undefined): string | undefined {
	if (src === "" || /^(https?|data):/i.test(src)) return undefined;
	if (/^file:/i.test(src)) try { return fileURLToPath(src); } catch { return undefined; }
	const file = src === "~" || src.startsWith("~/") ? path.join(os.homedir(), src.slice(1)) : src;
	return path.isAbsolute(file) ? path.normalize(file) : folder === undefined ? undefined : path.resolve(folder, file);
}

function readForm(html: unknown, declinable: boolean, folder: string | undefined): Read {
	const { parseHtmlForm, spansText, choiceValue, textValue, fieldError, fieldQuestions, cardQuestion, defaultFormData } = reader ?? refuse("no form reader");
	const parsed = parseHtmlForm(typeof html === "string" ? html : refuse("no form"));
	const questions = fieldQuestions(parsed), cards = parsed.cards;
	// omp shows a deck alone: other controls beside it keep their defaults.
	const fields = cards.length > 0 ? [] : parsed.fields;
	const questionOf = (field: FormField | undefined) => (field === undefined ? "" : questions.get(field) ?? "");
	const title = questionOf(fields.find(field => field.name)) || (cards[0] ? cardQuestion(cards[0]) : "");
	// Nothing of a form with a password goes into a file, its prefilled values least of all.
	if (fields.some(field => field.type === "password")) return { data: { kind: "form", title, pane_only: "password" }, parse: forPane };
	// A field stands in its block by index. A drawing's markup and a picture's bytes stay out.
	const blocks = (list: FormBlock[]) => list.flatMap((block): unknown[] => {
		if (block.kind === "field") {
			const field = fields.findIndex(each => each === block.field);
			return field < 0 ? [] : [{ kind: "field", field }];
		}
		if (block.kind === "svg" || (block.kind === "image" && /^data:/i.test(block.src ?? ""))) return [{ kind: block.kind, alt: block.alt }];
		return [block.kind === "image" ? { ...block, path: picturePath(block.src ?? "", folder) } : block];
	});
	return {
		data: {
			kind: "form", title, declinable,
			sections: parsed.sections.map(section => ({ title: section.title, blocks: blocks(section.blocks) })),
			fields: fields.map(field => ({ ...field, question: questionOf(field) })),
			cards: cards.map(card => ({ ...card, question: cardQuestion(card), blocks: blocks(card.blocks) })),
		},
		parse(answer) {
			if (answer === "cancel") return () => ({ value: declinable ? "cancel" : undefined });
			if (answer === "decline" && declinable) return () => ({ value: "decline" });
			const given = obj(answer) ?? refuse("no answer");
			// The card sends the state of all it shows, so a part that it did not show cannot go out unseen.
			const sentFields = partsOf(given.fields, fields), sentCards = partsOf(given.cards, cards);
			if (sentFields === null || sentCards === null) return refuse("the card did not show the whole form");
			const own = fields.map((field, i): Filled => {
				const { on, other, text, set } = sentFields[i]!;
				if (field.kind === "text") {
					if (typeof text !== "string") return refuse(`field ${i} takes text`);
					return { on: new Set(), set, value: textValue(field, field.multiline ? text : text.replace(/[\r\n]+/g, " ")) };
				}
				const picks = picksOf(on, field.options.length);
				if (picks === null || (!field.multi && picks.length + (other === undefined ? 0 : 1) > 1)
					|| (other !== undefined && (typeof other !== "string" || !field.other))
					|| (set !== undefined && Array.isArray(set) !== field.multi)) return refuse(`field ${i} takes other picks`);
				const checked = new Set(picks);
				return { on: checked, other, set, value: choiceValue(field, checked, other) };
			});
			const verdicts = sentCards.map(({ to, set }, i) => (typeof to === "boolean" || to === null ? { to, skips: to === null && set === true } : refuse(`card ${i} takes true, false or null`)));
			const sentNotes = given.notes ?? [];
			const notes = (Array.isArray(sentNotes) ? sentNotes : refuse("the notes are no list")).map((value): Note => {
				const note = obj(value), text = note?.text;
				const field = isIndex(note?.field, fields.length) ? note.field : -1, target = fields[field];
				const option = target?.kind === "choice" && isIndex(note?.option, target.options.length) ? note.option : -1;
				const card = isIndex(note?.card, cards.length) ? note.card : -1;
				if (typeof text !== "string" || text.trim() === "" || (note?.card === undefined ? option : card) < 0) return refuse("a note without text or place");
				return { card, field, option, text };
			});
			// As in omp's dialog, a broken rule is flagged once and never blocks. The check knows the card's side alone.
			const broken: Record<string, string> = {};
			for (const [i, field] of fields.entries()) {
				const error = fieldError(field, own[i]!.value);
				if (error) broken[i] = error;
			}
			if (Object.keys(broken).length > 0 && given.flagged !== true) throw new Refused("check", broken);

			// What the person set on the card goes, in a checkbox group option by option. The rest goes as the pane's form had it.
			return held => {
				const theirData = obj(held?.data), theirImages = held?.images instanceof Map ? held.images : new Map<string, unknown>();
				const pane = new Set<string>(), replaced = new Set<string>(), images = new Map<string, unknown>();
				const final = fields.map((field, i): Filled => {
					const mine = own[i]!, value = theirData && Object.hasOwn(theirData, field.name) ? theirData[field.name] : undefined;
					if (!field.name || value === undefined) return mine;
					const question = questionOf(field), options = field.kind === "choice" ? field.options : [];
					const values: unknown[] = Array.isArray(value) ? value : [value];
					// omp lists ticks once each in form order, then appends Other.
					// A repeated or out-of-order value is therefore text too.
					const picked = new Set<number>();
					let next = 0, typed: string | undefined;
					for (const each of values) {
						const k = options.findIndex((option, index) => index >= next && option.value === each);
						if (k < 0) {
							if (typeof each === "string") typed = each;
							break;
						}
						picked.add(k);
						next = k + 1;
					}
					const theirs: Filled = { on: picked, other: typed, value };
					const turned: unknown[] | null = field.kind === "choice" && field.multi ? (Array.isArray(mine.set) ? mine.set : []) : null;
					let state: Filled, over: boolean, keepsImages: boolean;
					// omp appends Other as a plain value. If the card edits Other
					// and the pane's values all look like picks, one could be the
					// old text. Take the card's group rather than invent a tick.
					const ambiguousOther = turned?.includes("other") && theirs.other === undefined && values.length > 0;
					if (field.kind === "choice" && turned !== null && !ambiguousOther && new Set(options.map(option => option.value)).size === options.length) {
						const other = turned.includes("other") ? mine.other : theirs.other;
						const on = new Set(options.flatMap((_, k) => ((turned.includes(k) ? mine : theirs).on.has(k) ? [k] : [])));
						state = { on, other, value: choiceValue(field, on, other) };
						keepsImages = other === theirs.other;
						// A changed group contains untouched defaults too. Only report
						// a replacement when the pane changed that particular box.
						over = (!keepsImages && theirs.other !== undefined) || options.some((option, k) =>
							turned.includes(k) && theirs.on.has(k) !== option.checked && on.has(k) !== theirs.on.has(k));
					} else {
						const whole = turned !== null ? turned.length > 0 : mine.set === true;
						state = whole ? mine : theirs;
						keepsImages = !whole;
						over = whole && !Bun.deepEquals(value, mine.value);
					}
					if (!Bun.deepEquals(state.value, mine.value)) pane.add(question);
					if (over) replaced.add(question);
					if (keepsImages && theirImages.has(field.name)) images.set(field.name, theirImages.get(field.name));
					return state;
				});
				const to = cards.map((card, i) => {
					const theirs = theirData?.[card.name], { to: mine, skips } = verdicts[i]!;
					if (typeof theirs !== "boolean" || !card.name) return mine;
					if (mine === null && !skips) {
						pane.add(cardQuestion(card));
						return theirs;
					}
					if (mine !== theirs) replaced.add(cardQuestion(card));
					return mine;
				});
				// No prototype: a control named `__proto__` is an ordinary key, as in omp's own data.
				const data: Obj = cards.length > 0 ? defaultFormData(parsed) : Object.assign(Object.create(null), Object.fromEntries(parsed.hidden));
				for (const [i, field] of fields.entries()) if (field.name && final[i]!.value !== undefined) data[field.name] = final[i]!.value;
				for (const [i, card] of cards.entries()) if (card.name && to[i] !== null) data[card.name] = to[i];
				// A note says whether its option was chosen, so it is written for the final state, whoever wrote it.
				const onOption = (i: number, k: number, more: Obj): Obj => {
					const field = fields[i] as ChoiceField, option = field.options[k]!;
					return { name: field.name, question: questionOf(field), option: spansText(option.label), ...(final[i]!.on.has(k) ? { value: option.value } : { unchosen: true }), ...more };
				};
				const onCard = (i: number, more: Obj): Obj => {
					const card = cards[i]!, verdict = to[i]!;
					return { name: card.name, question: cardQuestion(card), option: verdict === null ? "Skip" : verdict ? card.yes : card.no, ...(verdict === null ? {} : { value: verdict }), ...more };
				};
				const all = notes.map(({ card, field, option, text }) => (card < 0 ? onOption(field, option, { text }) : onCard(card, { text })));
				for (const value of Array.isArray(held?.notes) ? held.notes : []) {
					const note = obj(value);
					if (note === undefined) continue;
					const more: Obj = { text: note.text, ...(note.images ? { images: note.images } : {}) };
					const c = cards.findIndex(card => card.name === note.name && cardQuestion(card) === note.question);
					const i = fields.findIndex(field => field.kind === "choice" && field.name === note.name && questionOf(field) === note.question), field = fields[i];
					const k = field?.kind === "choice" ? field.options.findIndex(option => spansText(option.label) === note.option) : -1;
					if (notes.some(mine => (c >= 0 ? mine.card === c : k >= 0 && mine.card < 0 && mine.field === i && mine.option === k))) continue;
					all.push(c >= 0 ? onCard(c, more) : k >= 0 ? onOption(i, k, more) : note);
					pane.add(words(note.question));
				}
				return { value: { data, ...(all.length > 0 ? { notes: all } : {}), ...(images.size > 0 ? { images } : {}) }, pane: [...pane], replaced: [...replaced] };
			};
		},
	};
}

// Other dialogs ----------------------------------------------------------------

const labelOf = (option: unknown): string => words(typeof option === "string" ? option : obj(option)?.label);

// For the kinds whose value is ready at once: omp says nothing about what the pane held.
const ready = (read: (answer: unknown) => unknown): Read["parse"] => answer => {
	const value = read(answer);
	return () => ({ value });
};
const typed = ready(answer => {
	if (answer === "cancel") return undefined;
	const text = obj(answer)?.text;
	return typeof text === "string" ? text : refuse("takes text");
});

function readSelect([title, list, extra]: unknown[]): Read {
	const options: unknown[] = Array.isArray(list) ? list : refuse("no options");
	return {
		data: { kind: "select", title: words(title), options: options.map(option => ({ label: labelOf(option), description: obj(option)?.description })), initial: obj(extra)?.initialIndex },
		parse: ready(answer => {
			if (answer === "cancel") return undefined;
			const on = obj(answer)?.on;
			return isIndex(on, options.length) ? labelOf(options[on]) : refuse("no such option");
		}),
	};
}

function readQuestions(list: unknown): Read {
	const questions = (Array.isArray(list) ? list : refuse("no questions")).map(value => {
		const question = obj(value) ?? refuse("no question");
		return { question, options: Array.isArray(question.options) ? question.options as unknown[] : [], multi: question.multi === true };
	});
	const said = (value: unknown): value is string => typeof value === "string" && value.trim() !== "";
	return {
		data: { kind: "questions", title: words(questions[0]?.question.question), questions: questions.map(({ question }) => question) },
		parse: ready(answer => {
			if (answer === "cancel") return undefined;
			if (answer === "chat") return { kind: "chat" };
			const answers = obj(answer)?.answers;
			if (!Array.isArray(answers) || answers.length !== questions.length) return refuse("one answer for each question");
			return { kind: "submit", results: questions.map(({ question, options, multi }, i) => {
				const given = obj(answers[i]), picks = picksOf(given?.on, options.length), other = given?.other;
				const note = given?.note === undefined ? undefined : obj(given.note) ?? refuse(`question ${i} takes another note`);
				if (picks === null || (!multi && picks.length + (other === undefined ? 0 : 1) > 1) || (other !== undefined && !said(other))
					|| (note !== undefined && !(said(note.text) && (note.option === undefined || isIndex(note.option, options.length))))) return refuse(`question ${i} takes other picks`);
				return {
					id: question.id, question: question.question, options: options.map(labelOf), multi, selectedOptions: picks.map(k => labelOf(options[k])), customInput: other,
					...(note === undefined ? {} : { note: note.text, ...(isIndex(note.option, options.length) ? { noteOption: labelOf(options[note.option]) } : {}) }),
				};
			}) };
		}),
	};
}

// omp's dialogs by their method on its controller: what they ask, where their
// options stand, and how to read one. `folder`: the session's.
const KINDS: Record<string, { kind: string; options: number; read(args: unknown[], folder?: string): Read }> = {
	showFormDialog: { kind: "form", options: 1, read: ([html], folder) => readForm(html, false, folder) },
	showDeclinableFormDialog: { kind: "form", options: 1, read: ([html], folder) => readForm(html, true, folder) },
	showCollabAwareSelector: { kind: "select", options: 2, read: readSelect },
	showHookSelector: { kind: "select", options: 2, read: readSelect },
	showHookConfirm: { kind: "confirm", options: 2, read: ([title, message]) => ({
		data: { kind: "confirm", title: words(title), message: words(message) },
		parse: ready(answer => (typeof answer === "boolean" ? answer : answer === "cancel" ? false : refuse("takes true or false"))),
	}) },
	showHookInput: { kind: "input", options: 2, read: ([title, placeholder, options]) => {
		const secret = Boolean(obj(options)?.secret);
		return { data: { kind: "input", title: words(title), placeholder: words(placeholder), pane_only: secret ? "password" : undefined }, parse: typed };
	} },
	showHookEditor: { kind: "editor", options: 2, read: ([title, text]) => ({ data: { kind: "editor", title: words(title), text: words(text) }, parse: typed }) },
	showAskDialog: { kind: "questions", options: 1, read: ([questions]) => readQuestions(questions) },
	showSearchSelector: { kind: "search", options: 2, read: ([title]) => ({ data: { kind: "search", title: words(title), pane_only: "search" }, parse: forPane }) },
};

// A question that is too large for the record keeps its title and is for the pane.
function fitted(data: Obj): Obj {
	return Buffer.byteLength(JSON.stringify(data)) <= QUESTION_MAX_BYTES ? data
		: { kind: data.kind, title: clip(words(data.title), TITLE_CHARS), pane_only: "size" };
}

// Approvals --------------------------------------------------------------------

type Grant = { scope: "folder" | "target"; label: string; alwaysLabel: string };
function grantsOf(value: unknown): Grant[] {
	return (Array.isArray(value) ? value : []).flatMap((each): Grant[] => {
		const grant = obj(each), scope = grant?.scope, label = str(grant?.label), alwaysLabel = str(grant?.alwaysLabel);
		return (scope === "folder" || scope === "target") && label !== null && alwaysLabel !== null ? [{ scope, label, alwaysLabel }] : [];
	});
}

// The card's answer in omp's words (`ExtensionApprovalAnswer`), only what the
// question offers, and the label of the button that gives it.
function approvalAnswer(answer: unknown, session: string | null, grants: Grant[]): { given: unknown; label: string } {
	const { approve, always, deny } = obj(answer) ?? {};
	if (deny === true && approve === undefined) return { given: "deny", label: "Deny" };
	if (deny === undefined) {
		if (approve === "once") return { given: approve, label: "Approve" };
		if (approve === "session" && session !== null) return { given: approve, label: session };
		const grant = grants.find(each => each.scope === approve);
		if (grant !== undefined && typeof always === "boolean") return { given: { grant: grant.scope, always }, label: always ? grant.alwaysLabel : grant.label };
	}
	return refuse("omp does not offer this answer for the call");
}

// One value in a call's input; an empty list or object is one too. `key`: its
// name, or for a list's item the name of the list. `text`: the value as it is.
type Value = { path: string; key: string; value: unknown; text: string };
function valuesOf(input: unknown, path = "", key = ""): Value[] {
	const parts = typeof input === "object" && input !== null ? Object.entries(input) : [];
	if (parts.length > 0) {
		const list = Array.isArray(input);
		return parts.flatMap(([name, value]) => {
			const at = list ? `${path}[${name}]` : !/^[\w$-]+$/.test(name) ? `${path}[${JSON.stringify(name)}]` : path === "" ? name : `${path}.${name}`;
			return valuesOf(value, at, list ? key : name);
		});
	}
	// An eval prelude's input can be one bare value.
	if (path === "") return input === undefined || typeof input === "object" ? [] : valuesOf({ input });
	if (input === undefined) return [];
	return [{ path, key, value: input, text: Array.isArray(input) ? "[]" : typeof input === "object" && input !== null ? "{}" : String(input) }];
}

// The values of a call's input that omp's prompt does not surely show, for the
// person: `<path>: <value>`. In doubt a value is here. It counts as shown only
// with lines of its own under its key: `Key: value`, `Key:` and then the value,
// or `"key": value` in omp's JSON. `shell`: the command, which the question
// always shows.
function hiddenIn(prompt: string, input: unknown, shell: string | null): string {
	const values = valuesOf(input), shown = new Set(values.filter(({ path, value }) => path === "command" && value === shell));
	const texts = values.flatMap(({ value }) => (typeof value === "string" ? [value] : [])).join("\n");
	// A cut prompt (`truncateForPrompt`, omp 19.9.1) proves nothing, nor does one
	// from which omp took characters that nobody sees: its lines are not those of the call.
	if (!/\[…\d+ch elided…\]/.test(prompt) && !/[^\P{C}\n\t]/u.test(texts)) {
		const json = /^Arguments:$/m.test(prompt);
		const lines = prompt.split("\n").map(row => (json ? row.trim().replace(/,$/, "") : row)), used = new Set<number>();
		// The longest first: a line of a long text is not free for another value.
		for (const each of values.toSorted((a, b) => b.text.length - a.text.length)) {
			const { key, value, text } = each, name = json ? JSON.stringify(key) : key;
			const spelled = json && typeof value === "string" ? JSON.stringify(text) : text;
			for (const [i, row] of lines.entries()) {
				const label = row.slice(0, name.length);
				if (row[name.length] !== ":" || (json ? label !== name : label.toLowerCase() !== name.toLowerCase())) continue;
				const block = [`${label}: ${spelled}`, `${label}:\n${spelled}`].find(own => lines.slice(i, i + own.split("\n").length).join("\n") === own);
				// A text in the call that holds the same lines can be what the prompt shows here.
				if (block === undefined || texts.includes(block)) continue;
				const own = Array.from(block.split("\n"), (_, k) => i + k);
				if (own.some(at => used.has(at))) continue;
				for (const at of own) used.add(at);
				shown.add(each);
				break;
			}
		}
	}
	return values.filter(each => !shown.has(each)).map(({ path, text }) => `${path}:${text.includes("\n") ? "\n" : " "}${text}`).join("\n");
}

// The hub ----------------------------------------------------------------------

// The hub of the moment and the methods it stands behind, for the whole process:
// `/reload` evaluates this file again, while omp's dialogs stay open and its
// methods stay wrapped. `away`: how many programs have omp's terminal now,
// undefined while no hub stands behind omp's `suspend`.
const HOST = Symbol.for("simul.questions");
type Host = { hub: Hub; seam: string[]; away?: number };
const globals = globalThis as typeof globalThis & { [HOST]?: Host };
const host = (): Host => globals[HOST]!;

export class Hub {
	state: State = { open: new Map(), ended: [], refused: [] };
	// Called after each change.
	changed: () => void = () => {};
	// omp's `resolveToolApproval`, when this omp has it.
	resolver: () => Resolver | undefined = () => undefined;
	// The session's folder, which omp's process can have left.
	folder: () => string | undefined = () => undefined;
	#inside = 0;

	// omp's methods that this hub stands behind.
	get seam(): readonly string[] { return globals[HOST]?.seam ?? []; }
	// Another program (the person's editor, the shell after Ctrl-Z) has omp's terminal, and would get a paste.
	get away(): boolean { return (globals[HOST]?.away ?? 0) > 0; }

	// Takes the place of the hub before a reload, with what is open and what
	// ended. Only the session that owns the pane may do this: omp binds the
	// extension again for each subagent.
	adopt(): void {
		const place = (globals[HOST] ??= { hub: this, seam: [] });
		this.state = place.hub.state;
		place.hub = this;
	}

	// Stands behind omp's dialogs and its `suspend`. A method is wrapped once for each process, by a step that calls the hub of the moment.
	wrap({ controller, mode }: Seams): void {
		const place = host(), suspend = mode?.suspend;
		if (mode !== undefined && typeof suspend === "function" && place.away === undefined) {
			place.away = 0;
			const move = (by: number) => {
				place.away = (place.away ?? 0) + by;
				// Not `#tell`: after a reload the hub is of a newer class than this step.
				try { place.hub.changed(); } catch { /* omp's `suspend` runs in any case */ }
			};
			mode.suspend = async function (this: unknown, ...args: unknown[]) {
				// The record says it before the terminal goes, and again after omp has it back.
				move(1);
				try { return await suspend.apply(this, args); } finally { move(-1); }
			};
		}
		if (controller === undefined) return;
		const { seam } = place;
		for (const name of Object.keys(KINDS)) {
			const original = controller[name];
			if (seam.includes(name) || typeof original !== "function") continue;
			controller[name] = function (this: unknown, ...args: unknown[]) {
				return host().hub.ask(name, given => original.apply(this, given), args);
			};
			seam.push(name);
		}
	}

	// Runs one of omp's dialogs, and lets an answer from the card end it.
	ask(name: string, call: Call, args: unknown[]): unknown {
		// One dialog of omp's can run through another: that is one question.
		const plain: Call = given => {
			this.#inside++;
			try { return call(given); } finally { this.#inside--; }
		};
		let asked: Asked | null = null;
		if (this.#inside === 0) try { asked = this.#begin(name, args); } catch { /* omp's dialog alone */ }
		if (asked === null) return plain(args);
		const { given, settled, failed, promise } = asked;
		Promise.try(plain, given).then(settled, failed);
		return promise;
	}

	// Opens the question of one dialog. Null for a dialog that needs no other place to answer.
	#begin(name: string, args: unknown[]): Asked | null {
		const { kind, options: at, read } = KINDS[name]!;
		const options = obj(args[at]) ?? {};
		const signal = options.signal instanceof AbortSignal ? options.signal : undefined;
		// omp marks a dialog that the person opened as `user`. A selector with
		// `approval` is a tool approval, which its own event has already told.
		if (obj(args[3])?.kind === "user" || options.approval === true || signal?.aborted) return null;
		let asked: Read;
		try {
			asked = read(args, this.folder());
			asked.data = fitted(asked.data);
		} catch {
			asked = { data: { kind, title: kind === "form" ? "" : clip(words(args[0]), TITLE_CHARS), pane_only: "unreadable" }, parse: forPane };
		}
		const id = randomBytes(8).toString("hex");
		const { promise, resolve, reject } = Promise.withResolvers<unknown>();
		const closer = new AbortController();
		let late = false, held: Obj | undefined;
		const given = [...args];
		given[at] = {
			...options,
			signal: signal ? AbortSignal.any([signal, closer.signal]) : closer.signal,
			onTimeout: () => {
				late = true;
				if (typeof options.onTimeout === "function") options.onTimeout();
			},
			// omp tells here what its form held when it closes unsent. Closed for the card's answer, that is for the hub alone.
			onAbandon: (left: unknown) => {
				if (closer.signal.aborted) held = obj(left);
				else if (typeof options.onAbandon === "function") options.onAbandon(left);
			},
		};
		this.#open({
			question: { ...asked.data, kind: words(asked.data.kind), title: words(asked.data.title), id, at: now(), ...(options.timeout ? { timeout: options.timeout } : {}) },
			take(answer) {
				const finish = asked.parse(answer);
				// The card's side alone must make a value before omp's dialog closes.
				let result = finish(), fault: string | undefined;
				closer.abort();
				if (held !== undefined) try { result = finish(held); } catch { fault = "the pane's part is lost"; }
				resolve(result.value);
				return {
					how: answer === "cancel" ? "cancelled" : answer === "decline" ? "declined" : "answered",
					pane: result.pane?.length ? result.pane : undefined, replaced: result.replaced?.length ? result.replaced : undefined, fault,
				};
			},
		});
		return {
			given, promise,
			settled(value) {
				if (closer.signal.aborted) return;
				// omp first, the record after: a full disk stops only the record.
				resolve(value);
				const nothing = value === undefined || value === false || value === "cancel";
				host().hub.end(id, late ? { by: "omp", how: "timeout" }
					: nothing && signal?.aborted ? { by: "omp", how: "closed" }
					: { by: "pane", how: value === "decline" ? "declined" : value === undefined || value === "cancel" ? "cancelled" : "answered" });
			},
			failed(err) {
				reject(err);
				host().hub.end(id, { by: "omp", how: "failed" });
			},
		};
	}

	// omp's `tool_approval_requested`. omp opens its dialog when the handler
	// returns, so the record is there first.
	approval(event: Obj): void {
		const signal = event.signal instanceof AbortSignal ? event.signal : undefined;
		if (signal?.aborted) return;
		const prompt = obj(event.prompt) ?? {}, approvalId = str(event.approvalId);
		const full = words(prompt.full), shell = str(prompt.shellCommand), session = str(prompt.session), grants = grantsOf(prompt.grants);
		// The card approves only what it shows, so the text holds the whole command.
		const text = shell === null || full.includes(shell) ? full : `${full}\n${shell}`;
		let data = fitted({
			kind: "approval", title: line(str(event.reason) ?? `${str(event.toolName) ?? "Tool"} approval`, TITLE_CHARS), tool: words(event.toolName), text,
			masked: event.masked === true ? true : undefined, session: session ?? undefined, grants: grants.length > 0 ? grants : undefined,
		});
		// omp's prompt cuts each value at 2000 characters, and some tools name only a part of the call (omp 19.9.1).
		const rest = data.pane_only === undefined ? hiddenIn(full, event.input, shell) : "";
		if (rest !== "") {
			const more = { ...data, rest };
			if (fitted(more) === more) data = more;
			else data.rest_chars = rest.length;
		}
		if (approvalId === null || event.answerable !== true || this.resolver() === undefined) data.pane_only = "host";
		// Nobody can approve a call that omp does not describe.
		else if (text === "") data.pane_only = "unreadable";
		const id = randomBytes(8).toString("hex"), over = new AbortController();
		const question: Question = { ...data, kind: "approval", title: words(data.title), id, at: now() };
		signal?.addEventListener("abort", () => host().hub.end(id, { by: "omp", how: "closed" }), { once: true, signal: over.signal });
		this.#open({
			question,
			approval: { id: approvalId, call: String(event.toolCallId ?? ""), over },
			take(answer, at) {
				const { given, label } = approvalAnswer(answer, session, grants);
				if (typeof at !== "number" || Math.abs(now() - at) > APPROVAL_MAX_AGE_S) return refuse("late");
				// The sum of what the card drew against the call in memory: a tool that changes the record cannot make the person approve another call.
				if (given !== "deny" && obj(answer)?.seen !== createHash("sha256").update(`${text}\0${words(question.rest)}\0${label}`).digest("hex")) return refuse("the card showed another call");
				if (approvalId === null || host().hub.resolver()?.(approvalId, given) !== true) return refuse("omp did not take the answer: the call no longer waits for it");
				return { how: given === "deny" ? "declined" : "answered" };
			},
		});
	}

	// omp's `tool_approval_resolved`. An omp without `approvalId` names only the call, whose id can repeat: the oldest one ends.
	resolved(event: Obj): void {
		const approvalId = str(event.approvalId), call = String(event.toolCallId ?? "");
		for (const [id, { approval }] of this.state.open) {
			if (approval === undefined || (approvalId !== null ? approval.id !== approvalId : approval.id !== null || approval.call !== call)) continue;
			// The card's own answer ended it already, so `extension` is another extension here.
			return this.end(id, { by: event.by === "extension" ? "omp" : "pane", how: event.approved === false ? "declined" : "answered" });
		}
	}

	// omp can leave an approval without a word when it replaces the session.
	// `unnamed`: only those of an omp without `approvalId`, which end with the turn.
	closeApprovals(unnamed = false): void {
		for (const [id, { approval }] of this.state.open) {
			if (approval !== undefined && (!unnamed || approval.id === null)) this.end(id, { by: "omp", how: "closed" });
		}
	}

	// The text of one paste from the card. It ends one question, or `refused` says why not.
	receive(text: string): void {
		let sent: Obj;
		// Without readable JSON nothing names the answer, so no entry could tell its sender.
		try { sent = obj(JSON.parse(text)) ?? {}; } catch { return; }
		const msg = typeof sent.msg === "string" && MSG.test(sent.msg) ? sent.msg : undefined;
		const id = typeof sent.id === "string" ? clip(sent.id, 64) : undefined;
		if (msg === undefined) return this.#refuse({ id, why: "the answer has no valid msg" });
		if (Buffer.byteLength(text) > ANSWER_MAX_BYTES) return this.#refuse({ msg, id, why: "the answer is too large" });
		const open = id === undefined ? undefined : this.state.open.get(id);
		if (id === undefined || open === undefined) return this.#refuse({ msg, id, why: "gone" });
		let end: Omit<End, "by" | "msg">;
		try {
			end = open.question.pane_only ? forPane() : open.take(sent.answer, sent.at);
		} catch (err) {
			return this.#refuse({ msg, id, why: isRefused(err) ? err.message : "omp could not take the answer", fields: isRefused(err) ? err.fields : undefined });
		}
		this.end(id, { by: "card", ...end, msg });
	}

	end(id: string, end: End): void {
		const open = this.state.open.get(id);
		if (open === undefined) return;
		this.state.open.delete(id);
		open.approval?.over.abort();
		this.state.ended = [...this.state.ended, { id, ...end, at: now() }].slice(-KEEP);
		this.#tell();
	}

	// The record's text: `head` and what the hub holds, never larger than Simul
	// reads. The newest questions give way first: each loses its `rest`, and when
	// that is not enough, all but its title. The hub's own questions change with
	// it, so `seen` stays the sum of what the record shows. Old receipts go last.
	record(head: Obj): string {
		const { open, ended, refused } = this.state;
		const text = () => JSON.stringify({ ...head, questions: Array.from(open.values(), each => each.question), ended, refused });
		const bytes = (value: unknown) => Buffer.byteLength(JSON.stringify(value));
		const whole = text();
		let over = Buffer.byteLength(whole) - RECORD_MAX_BYTES;
		if (over <= 0) return whole;
		const newest = Array.from(open.values(), each => each.question).reverse();
		const shrink = (question: Question, change: () => void) => {
			const before = bytes(question);
			change();
			over -= before - bytes(question);
		};
		for (const question of newest) {
			const rest = str(question.rest);
			if (over > 0 && rest !== null) shrink(question, () => {
				delete question.rest;
				question.rest_chars = rest.length;
			});
		}
		for (const question of newest) {
			if (over > 0 && question.pane_only !== "size") shrink(question, () => {
				for (const key of Object.keys(question)) if (!["id", "at", "kind", "title", "timeout"].includes(key)) delete question[key];
				question.title = clip(question.title, TITLE_CHARS);
				question.pane_only = "size";
			});
		}
		for (const list of [ended, refused]) while (over > 0 && list.length > 1) over -= bytes(list.shift()) + 1;
		return text();
	}

	#open(open: Open): void {
		this.state.open.set(open.question.id, open);
		this.#tell();
	}

	#refuse(refusal: Refusal): void {
		this.state.refused = [...this.state.refused, { ...refusal, at: now() }].slice(-KEEP);
		this.#tell();
	}

	// A fault in what the feed does with a change stops no dialog and no answer.
	#tell(): void {
		try { this.changed(); } catch { /* the feed reports its own */ }
	}
}
