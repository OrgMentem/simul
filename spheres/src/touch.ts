import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import { canonicalExisting, canonicalPath, projectFacts, type FactsCache } from "./anchors.ts";
import { depth, isUnder, normalize } from "./paths.ts";
import { sphereFolders, type SpheresFile } from "./spheres-file.ts";
import { PROJECT_DENY, whichExplain } from "./which.ts";

// The touch rule (R5, R6): what a tool call touches, what each touched path is, and how a touch
// changes the allow and deny of a session tree. dev/spheres/design-history.md "The touch rule" is the design.
// Brief 3B calls these from a `tool_call` handler, which blocks the tool on a throw: none of them throws.

/** One path a tool call touches. */
export interface ToolPath {
	/** Absolute, CONTRACT §3 normal form; not yet through realpath. */
	path: string;
	/** The tool reads the whole folder below the path (a search root). */
	tree: boolean;
	/** The input field it came from, for `/why`: `read.path`, `bash.command`, `mcp__x.args.file`. */
	field: string;
	/**
	 * `grep` `!glob` exclusions: the search visits nothing they match. An absolute pattern is anchored
	 * (resolved against the cwd, as omp does); a relative one matches at any depth below the root.
	 */
	exclude?: string[];
}

export interface PathsEnv {
	home: string;
	/** Whether an absolute path exists. The only disk fact `toolPaths` uses. */
	exists(abs: string): boolean;
}

const URL_RE = /^[a-z][a-z0-9+.-]*:\/\//i;
/** A read selector chunk: `N`, `N-`, `N-M`, `N+K`, `-N`, a comma list of them, `raw`, `conflicts`, `img`. */
const SEL_RE = /^(?:(?:\d+(?:-\d*|\+\d+)?|-\d+)(?:,(?:\d+(?:-\d*|\+\d+)?|-\d+))*,?|raw|conflicts|img)$/i;
const READ_QUERY_RE = /\?\w+=/;
const GLOB_CHARS = /[*?[{]/;
/** Free text names a path only in this shape: one line; `~`, `~/...`, or `/` and a name character. */
const FREE_PATH_RE = /^(?:~|~\/[^\n\r]*|\/[A-Za-z0-9._@~+-][^\n\r]*)$/;
/**
 * Built-in tools whose strings are code, prose or remote names, never local paths. Every other tool not
 * handled by name (custom, MCP, `ida`, `security_scan`) goes through the field search.
 */
const NO_PATHS: Record<string, true> = {
	eval: true, ask: true, task: true, wait: true, todo: true, web_search: true, github: true, memory_edit: true,
	retain: true, recall: true, reflect: true, learn: true, manage_skill: true, checkpoint: true, rewind: true,
	new_context: true, context_notes: true, yield: true, goal: true, think: true,
};
const MAX_DEPTH = 8;
const MAX_STRINGS = 2000;

/** Trim, drop outer double quotes, a stray leading `:` and a leading `@` (omp `normalizePathLikeInput`, `expandPath`). */
function clean(raw: string): string {
	let s = raw.trim();
	if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) s = s.slice(1, -1).trim();
	if (/^:(?=[/~]|\.\.?\/)/.test(s)) s = s.slice(1);
	if (/^@(?=\/|~$|~\/|[a-z][a-z0-9+.-]*:\/\/)/i.test(s)) s = s.slice(1);
	return s;
}

/** A field as a list of strings: a string, a JSON-encoded string array, or an array (omp `toPathList`). */
function entries(v: unknown): string[] {
	if (Array.isArray(v)) return v.filter((x): x is string => typeof x === "string");
	if (typeof v !== "string") return [];
	const t = v.trim();
	if (t.startsWith("[") && t.endsWith("]")) {
		try {
			const parsed: unknown = JSON.parse(t);
			if (Array.isArray(parsed) && parsed.every(x => typeof x === "string")) return parsed;
		} catch {}
	}
	return [v];
}

/** Peel trailing read selectors: `a.ts:50-80`, `a.ts:raw:1-5`, `a.ts:1-30,:-30`. */
function peelSelector(p: string): string {
	let s = p;
	for (let i = 0; i < 3; i++) {
		const colon = s.lastIndexOf(":");
		if (colon <= 0 || !SEL_RE.test(s.slice(colon + 1))) break;
		s = s.slice(0, colon);
	}
	return s;
}

/**
 * The folder a glob searches: the segments before the first one with a glob character (omp
 * `parseSearchPath`). `deep`: the `glob` tool reads below the folder's own entries: no pattern, a pattern
 * in the first segment, one with `**`, or one of more than one segment (`dir/{a,b}/f.ts`); `dir/*.ts` stays in `dir`.
 */
function globRoot(p: string): { root: string; deep: boolean } {
	const segments = p.split("/");
	const at = segments.findIndex(seg => GLOB_CHARS.test(seg));
	if (at === -1) return { root: p, deep: true };
	if (at === 0) return { root: ".", deep: true };
	const root = segments.slice(0, at).join("/");
	const rest = segments.slice(at);
	return { root: root === "" ? "/" : root, deep: rest.length > 1 || rest[0].includes("**") };
}

/**
 * Absolute normal form. `~` is the home folder; a relative path resolves against `cwd`; a bare `/`
 * is the cwd for a tool input (omp `resolveToCwd`) and the root for a shell folder.
 */
function resolve(p: string, cwd: string, home: string, rootIsCwd: boolean): string | null {
	if (p === "") return null;
	let s = p;
	if (s === "~") s = home;
	else if (s.startsWith("~/")) s = home + s.slice(1);
	if (/^\/+$/.test(s)) return rootIsCwd ? normalize(cwd, home) : "/";
	return normalize(s.startsWith("/") ? s : `${cwd}/${s}`, home);
}

/** Top-level parts of a list, outside `{}`, with `\` escapes kept (omp `splitTopLevelDelimitedPath`). */
function splitTop(entry: string, sep: (ch: string) => boolean): string[] {
	const parts: string[] = [];
	let depth = 0;
	let start = 0;
	for (let i = 0; i < entry.length; i++) {
		const ch = entry[i];
		if (ch === "\\" && i + 1 < entry.length) {
			i++;
			continue;
		}
		if (ch === "{") depth++;
		else if (ch === "}") {
			if (depth > 0) depth--;
		} else if (depth === 0 && sep(ch)) {
			parts.push(entry.slice(start, i));
			start = i + 1;
		}
	}
	parts.push(entry.slice(start));
	return parts;
}

interface EntryOpts {
	cwd: string;
	env: PathsEnv;
	tree: boolean;
	field: string;
	/** The tool reads lists: `a;b`, `a,b`, `a b` (omp `splitDelimitedPathEntry`). */
	list: boolean;
	/** `grep`: a `!glob` part that names no real path excludes and searches nothing; it goes here. */
	exclusions: string[] | null;
	/** `glob`: a one-level pattern (`dir/*.ts`) reads only the folder's own entries. */
	shallowGlob: boolean;
	/** `read` and the search tools: peel a read selector (`write` and `edit` take the name as written). */
	selectors: boolean;
	/** `read`: peel a `?q=` query. */
	query: boolean;
	/** `read`, `write`, `edit`: an archive member or a database row (`a.zip:dir/f`, `data.db:users`) is its file. */
	members: boolean;
	/** `write` and `edit`: unwrap a hashline `[PATH#TAG]` header. */
	hashline: boolean;
	rootIsCwd: boolean;
}

/** omp `unwrapHashlineHeaderPath`: `[PATH]` or `[PATH#XXXX]`; a `#` inside PATH only with a valid trailing tag. */
function unwrapHashline(entry: string): string {
	const t = entry.trimEnd();
	if (t.length < 3 || !t.startsWith("[") || !t.endsWith("]")) return entry;
	const inner = t.slice(1, -1);
	const tag = /#[0-9A-Fa-f]{4}$/.exec(inner);
	const p = tag ? inner.slice(0, tag.index) : inner;
	return p === "" || (!tag && p.includes("#")) ? entry : p;
}

/** One path-like entry to its absolute paths. */
function entryPaths(raw: string, o: EntryOpts, out: ToolPath[]): void {
	let entry = clean(raw);
	if (o.hashline) entry = unwrapHashline(entry);
	if (entry === "") return;
	const literal = (p: string) => {
		const a = resolve(p, o.cwd, o.env.home, o.rootIsCwd);
		return a !== null && o.env.exists(a);
	};
	/** The folder or file a part names: an existing literal path wins over a selector or a glob (omp `…PreferringLiteral`). */
	const base = (part: string): { root: string; deep: boolean } => {
		if (literal(part)) return { root: part, deep: true };
		let p = o.selectors ? peelSelector(part) : part;
		if (o.query) {
			const q = p.search(READ_QUERY_RE);
			if (q > 0) p = p.slice(0, q);
		}
		if (p !== part && literal(p)) return { root: p, deep: true };
		if (o.members)
			for (let i = p.lastIndexOf(":"); i > 0; i = p.lastIndexOf(":", i - 1)) if (literal(p.slice(0, i))) return { root: p.slice(0, i), deep: true };
		return o.tree ? globRoot(p) : { root: p, deep: true };
	};
	const abs = (part: string) => resolve(base(part).root, o.cwd, o.env.home, o.rootIsCwd);
	const exists = (part: string) => {
		const a = abs(part);
		return a !== null && o.env.exists(a);
	};
	const isExclusion = (part: string) => o.exclusions !== null && part.length > 1 && part.startsWith("!") && !exists(part);
	const push = (part: string) => {
		if (isExclusion(part)) {
			// omp `exclusionsForRoot`: a pattern with a `/` (not `**`) is anchored at the cwd; others match anywhere.
			const pattern = part.slice(1).trim().replace(/\\/g, "/").replace(/\/+$/, "");
			const anchored = pattern.includes("/") && !pattern.startsWith("**") ? resolve(pattern, o.cwd, o.env.home, true) : pattern;
			if (anchored) o.exclusions!.push(anchored);
			return;
		}
		let p = part;
		if (/^file:\/\//i.test(p)) {
			try {
				p = fileURLToPath(p);
			} catch {
				return;
			}
		} else if (URL_RE.test(p) || /^www\./i.test(p)) return; // an internal URL or a web URL is not a path
		const b = base(p);
		const a = resolve(b.root, o.cwd, o.env.home, o.rootIsCwd);
		if (a !== null) out.push({ path: a, tree: o.tree && !(o.shallowGlob && !b.deep), field: o.field });
	};
	const isUrl = (s: string) => URL_RE.test(s) && !/^file:\/\//i.test(s);
	if (o.list && isUrl(entry)) {
		// A `;` list of URLs and existing paths (omp `splitMixedUrlPathList`); a URL alone stays whole.
		const parts = splitTop(entry, ch => ch === ";").map(clean).filter(Boolean);
		if (parts.length > 1 && parts.every(part => isUrl(part) || isExclusion(part) || exists(part)))
			for (const part of parts) push(part);
		return;
	}
	if (!o.list || !/[;,\s]/.test(entry)) return push(entry);
	// The whole entry names a real path, as written or without its selector: keep it (`My Files/a;b.md`).
	if (literal(entry) || literal(peelSelector(entry))) return push(entry);
	const tries: [(ch: string) => boolean, "none" | "some" | "all"][] = [
		[ch => ch === ";", "none"],
		[ch => ch === ",", "some"],
		[ch => /\s/.test(ch), "all"],
		[ch => ch === "," || ch === ";" || /\s/.test(ch), "all"],
	];
	for (const [sep, need] of tries) {
		const raw = splitTop(entry, sep);
		if (raw.length < 2) continue;
		const parts = raw.map(clean).filter(Boolean);
		if (!parts.length || (parts.length < 2 && raw.length === parts.length)) continue;
		const real = parts.filter(part => !isExclusion(part));
		if (need === "some" && !real.some(exists)) continue;
		if (need === "all" && !real.every(exists)) continue;
		for (const part of parts) push(part);
		return;
	}
	push(entry);
}

/** A string field that is an absolute or `~` path by its shape alone (FREE_PATH_RE), as an absolute path. */
function shapedPath(raw: string, home: string): string | null {
	if (raw.length > 4096 || !FREE_PATH_RE.test(raw)) return null;
	const p = resolve(globRoot(peelSelector(raw)).root, "/", home, false);
	return p === "/" ? null : p;
}

/** Words of a shell command, quotes and `\` read as the shell reads them; operators split words. */
function shellWords(cmd: string): string[] {
	const out: string[] = [];
	let cur = "";
	let has = false;
	for (let i = 0; i < cmd.length; i++) {
		const ch = cmd[i];
		if (ch === "'") {
			const end = cmd.indexOf("'", i + 1);
			const stop = end === -1 ? cmd.length : end;
			cur += cmd.slice(i + 1, stop);
			has = true;
			i = stop;
		} else if (ch === '"') {
			let j = i + 1;
			for (; j < cmd.length && cmd[j] !== '"'; j++) {
				if (cmd[j] === "\\" && j + 1 < cmd.length && '$`"\\\n'.includes(cmd[j + 1])) j++;
				cur += cmd[j];
			}
			has = true;
			i = j;
		} else if (ch === "\\" && i + 1 < cmd.length) {
			if (cmd[i + 1] !== "\n") cur += cmd[i + 1];
			has = true;
			i++;
		} else if (/[\s;|&()<>`]/.test(ch)) {
			if (has) out.push(cur);
			cur = "";
			has = false;
		} else {
			cur += ch;
			has = true;
		}
	}
	if (has) out.push(cur);
	return out;
}

/**
 * `bash`: the `cwd` field (a tool input: a bare `/` is the session cwd, omp `resolveCommandCwd`) and the
 * absolute and `~` words of the command. A word counts only when it exists or its parent folder (not `/`)
 * exists: a command is full of regular expressions and URL paths (`grep '/api/v1'`) that are not paths.
 */
function bashPaths(input: Record<string, unknown>, cwd: string, env: PathsEnv, out: ToolPath[]): void {
	if (typeof input.cwd === "string")
		entryPaths(input.cwd, { cwd, env, tree: false, field: "bash.cwd", list: false, exclusions: null, shallowGlob: false, selectors: false, query: false, members: false, hashline: false, rootIsCwd: true }, out);
	if (typeof input.command !== "string") return;
	for (const word of shellWords(input.command)) {
		const eq = word.indexOf("=");
		for (const w of eq > 0 ? [word, word.slice(eq + 1)] : [word]) {
			const t = w.replace(/\$\{HOME\}|\$HOME(?![A-Za-z0-9_])/g, env.home);
			if (t.includes("$")) continue;
			const p = shapedPath(t, env.home);
			if (p === null) continue;
			const parent = path.dirname(p);
			if (env.exists(p) || (parent !== "/" && env.exists(parent))) out.push({ path: p, tree: false, field: "bash.command" });
		}
	}
}

/** Every string field, searched recursively, that is an absolute or `~` path by its shape. */
function walkStrings(v: unknown, field: string, home: string, out: ToolPath[], level: number, budget: { n: number }): void {
	if (budget.n <= 0 || level > MAX_DEPTH) return;
	if (typeof v === "string") {
		budget.n--;
		const p = shapedPath(v, home);
		if (p !== null) out.push({ path: p, tree: false, field });
	} else if (Array.isArray(v)) {
		for (let i = 0; i < v.length && budget.n > 0; i++) walkStrings(v[i], `${field}[${i}]`, home, out, level + 1, budget);
	} else if (v !== null && typeof v === "object") {
		for (const [k, x] of Object.entries(v)) {
			if (budget.n <= 0) break;
			walkStrings(x, `${field}.${k}`, home, out, level + 1, budget);
		}
	}
}

/**
 * The files a textual `edit` payload names. omp derives `path` from hashline headers only: the sloppy,
 * apply_patch and magic modes send `input` alone. The first non-blank row picks the dialect. A payload
 * that starts with `[` is hashline and names nothing here.
 */
function payloadPaths(input: string): string[] {
	const out: string[] = [];
	if (/^\s*@@:open /.test(input)) {
		for (const [, raw] of input.matchAll(/(?:^|\n)@@:open ([^\n]*)/g)) {
			const p = raw.trim();
			out.push(p.startsWith('"') ? JSON.parse(p) : p);
		}
	} else if (/^\s*# /.test(input)) {
		let fenced = false;
		for (const line of input.split("\n")) {
			const header = fenced ? null : /^# +(\S[^\n]*)/.exec(line);
			if (header) out.push(header[1]);
			else if (/^\s*```/.test(line)) fenced = !fenced;
		}
	} else if (!/^\s*\[/.test(input)) {
		// Inside an update, an indented header is a context line.
		let update = false;
		for (const [, indent, verb, p] of input.matchAll(/(?:^|\n)([ \t]*)\*\*\*[ \t]+(?:(Add|Update|Delete)[ \t]+File[ \t]*:|Move[ \t]+to:)([^\n]*)/g)) {
			if (indent && (update || !verb)) continue;
			if (verb) update = verb === "Update";
			out.push(p.trim());
		}
	}
	return out;
}

/**
 * The paths a tool call touches: a pure function of the tool name, its input and the session cwd
 * (disk facts come through `env.exists`). Malformed input gives `[]`; it never throws.
 * A nested `xd://` device event carries the inner tool's name, so it is read by that name.
 */
export function toolPaths(tool: string, input: unknown, cwd: string, env: PathsEnv): ToolPath[] {
	const out: ToolPath[] = [];
	try {
		if (typeof tool !== "string" || typeof cwd !== "string" || !cwd.startsWith("/")) return [];
		if (input === null || typeof input !== "object" || Array.isArray(input)) return [];
		const a = input as Record<string, unknown>;
		const opts = (field: string, o: Partial<EntryOpts>): EntryOpts => ({
			cwd, env, field, tree: false, list: false, exclusions: null, shallowGlob: false, selectors: false, query: false, members: false, hashline: false, rootIsCwd: true, ...o,
		});
		const each = (v: unknown, o: EntryOpts) => {
			for (const e of entries(v)) entryPaths(e, o, out);
		};
		// A search with no path, or with exclusions only, searches the cwd (omp grep, glob, find, ast_grep).
		const search = (v: unknown, o: EntryOpts) => {
			const from = out.length;
			const given = entries(v).some(e => clean(e) !== "");
			each(v, o);
			if (!given || (out.length === from && o.exclusions?.length)) out.push({ path: normalize(cwd, env.home)!, tree: true, field: o.field });
			if (o.exclusions?.length) for (const p of out.slice(from)) p.exclude = o.exclusions;
		};
		const walk = () => walkStrings(a, tool, env.home, out, 0, { n: MAX_STRINGS });
		const one = (v: unknown, o: EntryOpts) => {
			if (typeof v === "string") entryPaths(v, o, out);
		};
		// `lsp`, `debug` and `generate_image` resolve these fields against the session folder, as `read` does
		// its path (omp `resolveToCwd`); their other strings are searched as a custom tool's are.
		switch (tool) {
			case "lsp":
				// `diagnostics` takes a glob or a `;` list; `*` is the workspace and names no file.
				if (a.file !== "*") one(a.file, opts("lsp.file", { tree: a.action === "diagnostics", list: a.action === "diagnostics", shallowGlob: true }));
				// A bare `new_name` stays beside `file`; for a symbol rename it is no path.
				if (a.action === "rename_file" && typeof a.new_name === "string" && /[\\/]/.test(a.new_name)) one(a.new_name, opts("lsp.new_name", {}));
				walk();
				break;
			case "debug": {
				const at = typeof a.cwd === "string" ? resolve(clean(a.cwd), cwd, env.home, true) ?? cwd : cwd;
				one(a.cwd, opts("debug.cwd", {}));
				one(a.program, { ...opts("debug.program", {}), cwd: at });
				one(a.file, opts("debug.file", {}));
				walk();
				break;
			}
			case "generate_image":
				if (Array.isArray(a.input)) for (const image of a.input) one(image?.path, opts("generate_image.input", {}));
				walk();
				break;
			case "tts": one(a.output_path, opts("tts.output_path", {})); walk(); break;
			case "read":
				each(a.path, opts("read.path", { list: true, selectors: true, query: true, members: true }));
				break;
			case "write":
				if (typeof a.path === "string") entryPaths(a.path, opts("write.path", { hashline: true, members: true }), out);
				break;
			case "edit": {
				if (typeof a.path === "string") entryPaths(a.path, opts("edit.path", { hashline: true, members: true }), out);
				each(a.paths, opts("edit.paths", { members: true }));
				const payload = a.input ?? a._input;
				if (typeof payload === "string")
					for (const p of payloadPaths(payload)) entryPaths(p, opts("edit.input", { hashline: true, members: true }), out);
				if (Array.isArray(a.edits))
					for (const e of a.edits) if (typeof e?.rename === "string") entryPaths(e.rename, opts("edit.rename", { hashline: true, members: true }), out);
				break;
			}
			case "grep":
				search(a.path ?? a.paths, opts("grep.path", { tree: true, list: true, selectors: true, exclusions: [] }));
				break;
			case "glob":
				search(a.path, opts("glob.path", { tree: true, list: true, selectors: true, shallowGlob: true }));
				break;
			case "ast_grep":
				search(a.path, opts("ast_grep.path", { tree: true, list: true, selectors: true }));
				break;
			case "find":
				search(typeof a.path === "string" ? a.path : undefined, opts("find.path", { tree: true, selectors: true }));
				break;
			case "ast_edit":
				each(a.paths, opts("ast_edit.paths", { tree: true, list: true, selectors: true }));
				break;
			case "bash":
				bashPaths(a, cwd, env, out);
				break;
			default:
				if (!Object.hasOwn(NO_PATHS, tool)) walk();
		}
	} catch {
		return [];
	}
	// One entry per path and kind, first field wins.
	const seen = new Set<string>();
	return out.filter(p => {
		const key = `${p.tree ? "t" : "p"}${p.path}\0${p.exclude?.join("\0") ?? ""}`;
		if (seen.has(key)) return false;
		seen.add(key);
		return true;
	});
}

/** The name omp gives the ovnfs checkout of an isolated task (task/ovnfs.ts `checkoutName`). */
const TASK_CHECKOUT = /^omp-.*-[0-9a-f]{6}$/;

/** The checkouts that omp records as task copies, one record in each `<worktrees>/t<hex>/` (ovnfs/task-record.ts). */
function taskCheckouts(worktrees: string): Set<unknown> {
	const names = new Set<unknown>();
	let dirs: string[];
	try {
		dirs = fs.readdirSync(worktrees);
	} catch {
		return names;
	}
	for (const dir of dirs) {
		if (!dir.startsWith("t")) continue;
		try {
			names.add(JSON.parse(fs.readFileSync(path.join(worktrees, dir, ".omp-ovnfs-checkout.json"), "utf8")).checkout);
		} catch { /* A native task copy, or a dir with no record. */ }
	}
	return names;
}

/**
 * The place of `p` in a task copy, relative to the copy root ("" for the root); null for any other path.
 * A copy is `<worktrees>/t<hex>/m`, or an ovnfs checkout anywhere that a task record names. A checkout
 * with no record, such as one from `ovnfs new`, is an ordinary folder whose anchors include its source (anchors.ts).
 */
export function taskCopyRelative(p: string, worktrees: string): string | null {
	const parts = p.split("/");
	if (isUnder(p, worktrees) && p !== worktrees) {
		const [copy, mount, ...rest] = p.slice(worktrees === "/" ? 1 : worktrees.length + 1).split("/");
		if (/^t[0-9a-f]+$/.test(copy ?? "") && mount === "m") return rest.join("/");
	}
	let recorded: Set<unknown> | undefined;
	for (let i = 1; i < parts.length; i++) {
		if (TASK_CHECKOUT.test(parts[i]) && (recorded ??= taskCheckouts(worktrees)).has(parts[i])) return parts.slice(i + 1).join("/");
	}
	return null;
}

/**
 * `inSphere`: the path exists and is in an sphere; its allow and deny apply. `projectDeny`: the path exists and is
 * in no sphere, but its project has its own deny; that deny applies and every allowance stays. `unchanged`: no change
 * (see `PathClass.unchanged`). `unknown`: the class step threw; brief 3B blocks the tool call and commits nothing.
 */
export type Kind = "inSphere" | "projectDeny" | "unchanged" | "unknown";

/** Why an unchanged path changes nothing (dev/spheres/design-history.md "The touch rule, amended"). */
export type UnchangedReason = "no spheres file" | "missing" | "no sphere" | "bundle";

export interface PathClass {
	/** The touched path (ToolPath.path), or an sphere folder below a search root. */
	path: string;
	/** The search root an sphere folder below it came through; null for a touched path. */
	via: string | null;
	kind: Kind;
	/** realpath, task copy mapped to its source, plus the anchors of a linked worktree's primary checkout and of an ovnfs checkout's source. */
	anchors: string[];
	spheres: string[];
	/** inSphere: the path's allow (CONTRACT §3 rule 3); otherwise []. */
	allow: string[];
	/** inSphere and projectDeny: the path's deny (rule 4); otherwise []. */
	deny: string[];
	/** inSphere and projectDeny: each of `deny` with the path's spheres (or PROJECT_DENY) that give it; otherwise {}. A record for `/why`. */
	denySpheres: Record<string, string[]>;
	/** unchanged: why it changes nothing; otherwise null. */
	unchanged: UnchangedReason | null;
	/** unchanged by "bundle": the attached bundle. */
	unchangedBy: string | null;
	/** unknown: what the class step threw. */
	error?: string;
}

export interface ClassContext {
	/** canonicalSpheresFile: sphere paths through realpath. */
	spheresFile: SpheresFile;
	home: string;
	/** The attached bundles, canonical (plan.bundles). */
	bundles: readonly string[];
	/** Canonical getWorktreesDir() and the canonical source repo root of the session's task copies. */
	taskCopies: { worktrees: string; source: string } | null;
	facts?: FactsCache;
	remotes?: boolean;
}

/**
 * The class of `p`. `read`: the place the tool reads, which decides whether the path exists; for an sphere
 * folder below a search root it is that folder's place below the root as the tool sees it (in a task copy
 * or a linked worktree, not in the source checkout).
 */
function classOne(p: string, via: string | null, ctx: ClassContext, read = p, mapCopy = true): PathClass {
	const none = { path: p, via, spheres: [], allow: [], deny: [], denySpheres: {}, unchangedBy: null };
	if (!ctx.spheresFile.present) return { ...none, kind: "unchanged", unchanged: "no spheres file", anchors: [p] }; // R8: no spheres file, no change
	// Judged where the tool reads, before a task copy maps to its source: the copy is what the tool reads.
	const found = canonicalExisting(read);
	if (!found.exists) return { ...none, kind: "unchanged", unchanged: "missing", anchors: [found.path] };
	let real = read === p ? found.path : canonicalPath(p);
	const rel = mapCopy && ctx.taskCopies ? taskCopyRelative(real, ctx.taskCopies.worktrees) : null;
	if (rel !== null) real = canonicalPath(path.join(ctx.taskCopies!.source, rel));
	const facts = projectFacts(real, ctx.facts, ctx.remotes);
	const { anchors } = facts;
	const bundle = ctx.bundles.find(b => isUnder(anchors[0], b));
	const w = whichExplain(facts, ctx.spheresFile, ctx.home);
	if (bundle) {
		// An attached bundle changes no sphere's allow or deny, but a project entry around it still denies.
		if (!w.projectDeny.length) return { ...none, kind: "unchanged", unchanged: "bundle", anchors, unchangedBy: bundle };
		return { ...none, kind: "projectDeny", unchanged: null, anchors, deny: w.projectDeny,
			denySpheres: Object.fromEntries(w.projectDeny.map(l => [l, [PROJECT_DENY]])) };
	}
	const denySpheres = Object.fromEntries(w.deny.map(l => [l, [...w.hits.filter(h => h.deny.includes(l)).map(h => h.name),
		...(w.projectDeny.includes(l) ? [PROJECT_DENY] : [])]]));
	if (w.spheres.length) return { ...none, kind: "inSphere", unchanged: null, anchors, spheres: w.spheres, allow: w.allow, deny: w.deny, denySpheres };
	if (w.deny.length) return { ...none, kind: "projectDeny", unchanged: null, anchors, deny: w.deny, denySpheres };
	return { ...none, kind: "unchanged", unchanged: "no sphere", anchors };
}

function unknown(p: string, via: string | null, error: unknown): PathClass {
	return { path: p, via, kind: "unknown", anchors: [p], spheres: [], allow: [], deny: [], denySpheres: {}, unchanged: null, unchangedBy: null, error: String(error) };
}

/**
 * Whether a grep `!glob` exclusion keeps the search out of `folder`, an sphere folder below the search
 * root `root` (both canonical). An absolute pattern is anchored; a relative one matches at any depth,
 * as a gitignore line does. Any doubt (a pattern Bun.Glob refuses) counts as not excluded.
 */
function excluded(folder: string, root: string, patterns: readonly string[]): boolean {
	const segs = folder.slice(root === "/" ? 1 : root.length + 1).split("/");
	for (const raw of patterns) {
		try {
			if (raw.startsWith("/")) {
				const { root: fixed } = globRoot(raw);
				const anchored = canonicalPath(fixed) + raw.slice(fixed.length);
				if (!GLOB_CHARS.test(anchored)) {
					if (isUnder(folder, anchored)) return true;
					continue;
				}
				const prefix = folder.split("/").slice(0, depth(anchored) + 1).join("/");
				if (new Bun.Glob(anchored).match(prefix)) return true;
				continue;
			}
			const glob = new Bun.Glob(raw.replace(/^(\*\*\/)+/, ""));
			for (let i = 0; i < segs.length; i++)
				for (let j = i + 1; j <= segs.length; j++) if (glob.match(segs.slice(i, j).join("/"))) return true;
		} catch {}
	}
	return false;
}

/**
 * The class of each touched path: inSphere (it exists and is in an sphere: its allow and deny apply),
 * unchanged (no change: no spheres file, a path that does not exist, an attached bundle, a path in no sphere),
 * unknown (the class step threw). A search root (`tree`) also gives the class of each spheres file's sphere
 * folder strictly below it that its exclusions do not cover, with `via` set; the same rule applies to it.
 * Never throws.
 */
export function classify(paths: readonly ToolPath[], ctx: ClassContext): PathClass[] {
	const out: PathClass[] = [];
	for (const tp of paths) {
		let root: PathClass;
		try {
			root = classOne(tp.path, null, ctx);
		} catch (error) {
			out.push(unknown(tp.path, null, error));
			continue;
		}
		out.push(root);
		// A task record does not name the repository that its ovnfs checkout copies, and every session shares
		// the records. So class the checkout itself too: its own remotes and folder still apply.
		if (ctx.taskCopies && ctx.spheresFile.present) {
			try {
				const real = canonicalPath(tp.path);
				const { worktrees } = ctx.taskCopies;
				if (!isUnder(real, worktrees) && taskCopyRelative(real, worktrees) !== null) out.push(classOne(tp.path, null, ctx, tp.path, false));
			} catch (error) {
				out.push(unknown(tp.path, null, error));
			}
		}
		if (!tp.tree || !ctx.spheresFile.present) continue;
		const seen = new Set<string>();
		try {
			// The root as the tool reads it; an sphere folder below an anchor is read at the same place below it.
			// A project entry's folder is searched the same way, so its deny applies to a search from above it.
			const physical = canonicalPath(tp.path);
			const folders = [...ctx.spheresFile.spheres.flatMap(d => [...sphereFolders(d)]), ...Object.keys(ctx.spheresFile.projects)];
			for (const folder of folders) {
				if (seen.has(folder)) continue;
				const under = root.anchors.find(a => folder !== a && isUnder(folder, a));
				if (under === undefined || (tp.exclude?.length && excluded(folder, under, tp.exclude))) continue;
				seen.add(folder);
				try {
					out.push(classOne(folder, tp.path, ctx, path.join(physical, path.relative(under, folder))));
				} catch (error) {
					out.push(unknown(folder, tp.path, error));
				}
			}
		} catch (error) {
			out.push(unknown(tp.path, tp.path, error));
		}
	}
	return out;
}

/** A touch that changed the allow or deny in force: a path in an sphere (an unknown one only in a result that is never committed). */
export interface Touch {
	path: string;
	via: string | null;
	/** The spheres the path is in (PathClass.spheres). */
	spheres: string[];
	/** Allowances it removed, in start order. */
	dropped: string[];
	/** Deny rules it added, in name order. */
	added: string[];
	/** Each added deny with the path's spheres that give it. A record for `/why`. */
	denySpheres: Record<string, string[]>;
	/** When the touch was decided (epoch ms). */
	at: number;
}

/** The allow and deny of one session tree (R6: subagents share them). */
export interface TreeState {
	/** The startup plan's allow and deny; `/new` goes back to them. */
	start: { allow: readonly string[]; deny: readonly string[] };
	/** In force: a subsequence of start.allow, in start order. */
	allow: string[];
	/** In force: start.deny, then every added deny in name order. */
	deny: string[];
	/** The touches that changed something, oldest first. */
	touches: Touch[];
}

export function startState(allow: readonly string[], deny: readonly string[]): TreeState {
	const g = [...new Set(allow)];
	const l = [...new Set(deny)];
	return { start: { allow: g, deny: l }, allow: [...g], deny: [...l], touches: [] };
}

/**
 * R5 (amended 2026-11-13) and R6. For each class in order: unchanged changes nothing; inSphere keeps only the
 * allowances in force that the path also has and adds its deny rules; unknown keeps no allowance (brief 3B blocks the
 * tool call on it, so this result is not committed). Allowances never come back and deny rules never go away; two
 * touches in either order give equal allow and deny. Pure: returns a new state; `at` is the time of the decision, kept on each touch.
 */
export function transition(state: TreeState, classes: readonly PathClass[], at: number): { state: TreeState; changes: Touch[] } {
	let allow = state.allow;
	const deny = new Set(state.deny);
	const changes: Touch[] = [];
	for (const c of classes) {
		if (c.kind === "unchanged") continue;
		const keep = new Set(c.kind === "inSphere" ? c.allow : c.kind === "projectDeny" ? allow : []);
		const dropped = allow.filter(g => !keep.has(g));
		const added = [...new Set(c.kind === "inSphere" || c.kind === "projectDeny" ? c.deny : [])].filter(l => !deny.has(l)).sort();
		if (!dropped.length && !added.length) continue;
		allow = allow.filter(g => keep.has(g));
		for (const l of added) deny.add(l);
		changes.push({ path: c.path, via: c.via, spheres: [...c.spheres], dropped, added, denySpheres: Object.fromEntries(added.map(l => [l, [...(c.denySpheres[l] ?? [])]])), at });
	}
	if (!changes.length) return { state, changes };
	const startDeny = new Set(state.start.deny);
	return {
		state: {
			start: state.start,
			allow: [...allow],
			deny: [...state.start.deny, ...[...deny].filter(l => !startDeny.has(l)).sort()],
			touches: [...state.touches, ...changes],
		},
		changes,
	};
}
