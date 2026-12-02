#!/usr/bin/env bun
// The check fails when a tracked file uses a word the areas contract retired.
// It does not check plain English words such as "base", "limit", "route",
// "listed" and "private", which also have a plain meaning.
// Brief 4C2B: it also fails when README.md, probes/ or src/ describe a restricted list in the first shape, outside the
// notices that say that this shape was replaced (`findShape`, dev/agent-areas/design-history.md "The README and the probes made true" §3).
//   bun scripts/check-words.ts [REPO]      exit 0: no retired word and no first shape; 1: each such line is printed
import * as path from "node:path";

/** The retired words, matched in any letter case and inside a longer word. */
export const RETIRED = ["domain", "grant", "registry", "neutral", "prohibit", "omp_domains", "agent_domains", "agent-domains"];

/**
 * The exceptions, each with its reason. A `strip` text is removed from each line before the match; a `line`
 * pattern exempts the whole line; `from` exempts the rest of a file after the first line that matches it.
 */
export const EXCEPTIONS: { reason: string; file?: RegExp; strip?: RegExp; line?: RegExp; from?: RegExp }[] = [
	{ reason: "omp's own names: its model registry object and type, and its module paths", strip: /\bmodelRegistry\b|\bModelRegistry\b|model-registry|config\/registry/g },
	{ reason: "the old import file `domains.yml` keeps its name and its keys `domains`, `root` and `also` (the old input format)", line: /domains\.yml|\bparsed\.domains\b|["`]domains["`] mapping|"domains:\\n/ },
	{ reason: "a case or a mutation that names an old key to forbid it (CONTRACT amendment 7: no alias for an old key)", line: /\bold keys?\b|"old-keys"/ },
	{ reason: "doctor's scratch folder `domain` is a path that doctor makes, a public name that part B does not change", file: /^src\/doctor\.ts$/, strip: /"domain[/"]/g },
	{ reason: "this check and its test hold the list of the retired words", file: /^scripts\/check-words\.ts$|^test\/check-words\.test\.ts$/, line: /.*/ },
];

const RE = new RegExp(RETIRED.join("|"), "i");

/** Each line of one file that holds a retired word, after the exceptions. */
export function findWords(file: string, text: string): string[] {
	const rules = EXCEPTIONS.filter(e => !e.file || e.file.test(file));
	const out: string[] = [];
	let skip = false;
	text.split("\n").forEach((line, i) => {
		if (rules.some(e => e.from?.test(line))) skip = true;
		if (skip || rules.some(e => e.line?.test(line))) return;
		const rest = rules.reduce((s, e) => (e.strip ? s.replace(e.strip, "") : s), line);
		if (RE.test(rest)) out.push(`${file}:${i + 1}: ${line.trim().slice(0, 160)}`);
	});
	return out;
}

// ---- the first shape (brief 4C2B) ----

/** The files that `findShape` reads: the README, the probes and the library. Tests keep first-shape cases on purpose. */
export const SHAPE_FILES = /^(README\.md|probes\/.+\.ts|src\/.+\.ts)$/;

/**
 * A notice that the first shape was replaced: one line, or one sentence, that holds both "first shape" and a form of
 * "replace". Only the notice itself is exempt, not the lines around it.
 */
export const NOTICE = (s: string) => /first shape/i.test(s) && /\breplac(ed|es)\b/i.test(s);

/** The word of the first API of the rule for its list of blocked model strings. */
const OLD_LIST = new RegExp(["with", "held"].join(""), "i");

/** Sentences that describe a restricted list or an allowance as model strings put into roles or chains. */
const ADDS: RegExp[] = [
	/\b(restricted lists?|allowances?|first shape)\b[^.;]*?\b(adds?|added|puts?|put back|sets?|writes?|inserts?)\b[^.;]*?\b(model strings?|roles?|chains?)\b/i,
	/\bmodel strings?\b[^.;]*?\b(go|goes|are added|are put)\b[^.;]*?\b(into|in|to)\b[^.;]*?\b(roles?|chains?)\b/i,
	/\bchains? (take|takes|get|gets)\b[^.;]*?\bmodel strings?\b/i,
	/\b(two|several) (restricted )?lists set the same role\b/i,
	/\ballowance wins a role\b/i,
];

/** The keys of a definition in the first shape. */
const FIRST_KEYS = new Set(["modelRoles", "fallbackChains"]);
/** The objects whose children are definitions. */
const DEFS = new Set(["restricted", "deny"]);

/** The mark on the brace stack of an open `${` of a template literal: its `}` goes back to the template's text. */
const TEMPLATE = "\0${";

/**
 * Each first-shape key inside a definition of `code` (JSON or TypeScript): a key `modelRoles` or `fallbackChains` of
 * an object that is the value of a key of an object that is the value of `restricted` or `deny`. A small scanner: it
 * reads keys (quoted or bare, followed by `:`, also across lines), counts braces and brackets, and skips strings,
 * comments, regular expression literals and the text of template literals (it reads their `${…}` as code). Returns
 * the 0-based offsets of the keys.
 */
export function firstShapeKeys(code: string): number[] {
	const out: number[] = [];
	// Each open brace or bracket with the key whose value it is (null for an array or a value with no key).
	const stack: (string | null)[] = [];
	let key: string | null = null;
	// The last character of code before `i` that is not white space, a comment or a string: it tells a regular
	// expression (after an operator or at the start) from a division (after a name, a number or a closing bracket).
	let prev = "";
	let i = 0;
	const after = (k: number) => {
		while (k < code.length && /\s/.test(code[k])) k++;
		return code[k];
	};
	const isKey = (word: string, start: number, end: number) => {
		key = after(end) === ":" ? word : null;
		if (key !== null && FIRST_KEYS.has(key) && DEFS.has(stack.at(-2) ?? "")) out.push(start);
	};
	/** The text of a template from `k` to its end (past the backtick) or to a `${` (past it, and pushed). */
	const template = (k: number) => {
		while (k < code.length && code[k] !== "`") {
			if (code[k] === "\\") k += 2;
			else if (code[k] === "$" && code[k + 1] === "{") {
				stack.push(TEMPLATE);
				return k + 2;
			} else k++;
		}
		return k + 1;
	};
	while (i < code.length) {
		const c = code[i];
		if (/\s/.test(c)) {
			i++;
			continue;
		}
		if (c === "/" && code[i + 1] === "/") {
			while (i < code.length && code[i] !== "\n") i++;
			continue;
		}
		if (c === "/" && code[i + 1] === "*") {
			const end = code.indexOf("*/", i + 2);
			i = end < 0 ? code.length : end + 2;
			continue;
		}
		if (c === "/" && (/^[(,=:[!&|?{};+\-*%<>~^]?$/.test(prev) || /\b(return|typeof|case|in|of)\s*$/.test(code.slice(Math.max(0, i - 10), i)))) {
			// A regular expression literal: to its closing `/` outside a character class, then its flags.
			let cls = false;
			i++;
			while (i < code.length && code[i] !== "\n" && (cls || code[i] !== "/")) {
				if (code[i] === "\\") i++;
				else if (code[i] === "[") cls = true;
				else if (code[i] === "]") cls = false;
				i++;
			}
			i++;
			while (i < code.length && /[a-z]/i.test(code[i])) i++;
			prev = "/";
			key = null;
			continue;
		}
		if (c === '"' || c === "'") {
			const start = i;
			i++;
			while (i < code.length && code[i] !== c && code[i] !== "\n") i += code[i] === "\\" ? 2 : 1;
			const word = code.slice(start + 1, i);
			i++;
			isKey(word, start, i);
			prev = c;
			continue;
		}
		if (c === "`") {
			i = template(i + 1);
			prev = c;
			key = null;
			continue;
		}
		if (/[A-Za-z_$]/.test(c)) {
			const start = i;
			while (i < code.length && /[\w$]/.test(code[i])) i++;
			isKey(code.slice(start, i), start, i);
			prev = "a";
			continue;
		}
		if (c === "}" && stack.at(-1) === TEMPLATE) {
			stack.pop();
			i = template(i + 1);
			prev = "`";
			key = null;
			continue;
		}
		if (c === "{") stack.push(key);
		else if (c === "[") stack.push(null);
		else if (c === "}" || c === "]") stack.pop();
		if (c !== ":") key = null;
		prev = c;
		i++;
	}
	return out;
}

/** The code of a file for `firstShapeKeys`: a TypeScript file whole; a Markdown file's fenced blocks and inline code spans. */
function codeParts(file: string, text: string): { code: string; at: number }[] {
	if (!file.endsWith(".md")) return [{ code: text, at: 0 }];
	const fence = /^```[^\n]*\n([\s\S]*?)^```/gm;
	const parts = [...text.matchAll(fence)].map(m => ({ code: m[1], at: m.index! + m[0].indexOf("\n") + 1 }));
	// The prose: the text with each fenced block blanked, so an inline span keeps its offset.
	const prose = text.replace(fence, m => m.replace(/[^\n]/g, " "));
	for (const s of prose.matchAll(/`([^`\n]+)`/g)) parts.push({ code: s[1], at: s.index! + 1 });
	return parts;
}

/** Each line of one file that describes the first shape, outside the notices. */
export function findShape(file: string, text: string): string[] {
	if (!SHAPE_FILES.test(file)) return [];
	const lines = text.split("\n");
	const starts: number[] = [];
	let n = 0;
	for (const l of lines) (starts.push(n), (n += l.length + 1));
	const lineOf = (offset: number) => {
		let lo = 0;
		while (lo + 1 < starts.length && starts[lo + 1] <= offset) lo++;
		return lo;
	};
	const hits = new Map<number, string>();
	const hit = (i: number, why: string) => {
		if (!NOTICE(lines[i]) && !hits.has(i)) hits.set(i, why);
	};
	lines.forEach((l, i) => OLD_LIST.test(l) && hit(i, "the word of the first API"));
	for (const { code, at } of codeParts(file, text)) for (const k of firstShapeKeys(code)) hit(lineOf(at + k), "a definition in the first shape");
	// Sentences: a paragraph's lines joined, split after `.`, `!` or `?` and white space.
	const re = /[^.!?]+(?:[.!?]+(?=\s|$)|$)/g;
	let para = { text: "", at: 0 };
	const flush = () => {
		for (const m of para.text.matchAll(re)) {
			const s = m[0];
			if (ADDS.some(r => r.test(s)) && !NOTICE(s)) {
				const i = lineOf(para.at + m.index! + (s.length - s.trimStart().length));
				if (!hits.has(i)) hits.set(i, "a restricted list described as model strings added to roles");
			}
		}
	};
	lines.forEach((l, i) => {
		if (!l.trim()) {
			flush();
			para = { text: "", at: starts[i + 1] ?? n };
			return;
		}
		if (!para.text) para.at = starts[i];
		// Each line keeps its length in the joined text, so an offset maps back to its line.
		para.text += `${l} `;
	});
	flush();
	return [...hits].sort(([a], [b]) => a - b).map(([i, why]) => `${file}:${i + 1}: ${why}: ${lines[i].trim().slice(0, 140)}`);
}

if (import.meta.main) {
	const repo = path.resolve(process.argv[2] ?? path.join(import.meta.dir, ".."));
	const list = Bun.spawnSync(["git", "ls-files", "-z"], { cwd: repo }).stdout.toString().split("\0").filter(Boolean);
	const hits: string[] = [];
	const shapes: string[] = [];
	for (const f of list) {
		const file = Bun.file(path.join(repo, f));
		if (!(await file.exists())) continue;
		const text = await file.text();
		hits.push(...findWords(f, text));
		shapes.push(...findShape(f, text));
	}
	for (const h of [...hits, ...shapes]) console.log(h);
	console.log(hits.length ? `${hits.length} lines hold a retired word` : `no retired word in ${list.length} tracked files`);
	console.log(shapes.length ? `${shapes.length} lines describe the first shape of a restricted list` : "no first shape outside its notices");
	process.exit(hits.length || shapes.length ? 1 : 0);
}
