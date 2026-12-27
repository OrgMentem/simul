import * as fs from "node:fs";
import { isMap, names, type SpheresFile } from "./spheres-file.ts";
import { writeJsonAtomic } from "./write.ts";

export interface FocusFile {
	version: 2;
	/** A direct focus; absent when a writer of the mode wrote the file. */
	spheres?: string[] | null;
	mode?: string | null;
	/** The mode names that the writer knows (for an editor); no effect on the view. */
	modes?: string[];
	/** The look of each mode in the words of the writer's system (amendment 5); no effect on the view. */
	looks?: Record<string, Look>;
	at: number;
	by: string;
}

/** CONTRACT §4 `looks`: the glyph and the tint of a mode, each a non-empty string when present. */
export interface Look {
	symbol?: string;
	tint?: string;
}

export const validFocus = (file: unknown): file is Record<string, unknown> => isMap(file) && (file.version === 1 || file.version === 2);
const valid = validFocus;

/**
 * CONTRACT §4 `looks` (amendment 5): the map from a mode name to its look, with only the keys that count. An empty
 * name, an entry that is not a map, and an entry with no non-empty string `symbol` or `tint` are ignored; names are
 * exact. A value that is not a map, or no usable file, means none.
 */
export function focusLooks(file: unknown): Record<string, Look> {
	return valid(file) ? looksOf(file.looks) : {};
}

function looksOf(raw: unknown): Record<string, Look> {
	if (!isMap(raw)) return {};
	const out: [string, Look][] = [];
	for (const [name, entry] of Object.entries(raw)) {
		if (name === "" || !isMap(entry)) continue;
		const look: Look = {};
		if (typeof entry.symbol === "string" && entry.symbol !== "") look.symbol = entry.symbol;
		if (typeof entry.tint === "string" && entry.tint !== "") look.tint = entry.tint;
		if (look.symbol !== undefined || look.tint !== undefined) out.push([name, look]);
	}
	// fromEntries makes own properties, so a name such as `__proto__` stays a name.
	return Object.fromEntries(out);
}

/**
 * CONTRACT §4 view: null for everything. The first rule that applies decides alone: an `spheres` list
 * (known names in spheres file order); otherwise a non-empty string `mode` (the spheres whose `modes`
 * hold it exactly, in spheres file order). No name left means everything.
 */
export function focusView(file: unknown, spheresFile: SpheresFile): string[] | null {
	if (!valid(file) || !spheresFile.present) return null;
	let view: string[];
	if (file.version === 2 && Array.isArray(file.spheres)) {
		const want = new Set(file.spheres);
		view = spheresFile.spheres.map(d => d.name).filter(n => want.has(n));
	} else if (typeof file.mode === "string" && file.mode !== "") {
		const mode = file.mode;
		view = spheresFile.spheres.filter(d => d.modes.includes(mode)).map(d => d.name);
	} else return null;
	return view.length ? view : null;
}

/** The mode of a valid focus file: a non-empty string, else null. */
export function focusMode(file: unknown): string | null {
	return valid(file) && typeof file.mode === "string" && file.mode !== "" ? file.mode : null;
}

/** CONTRACT §4 `modes`: the mode names the writer knows, in its order, each once; none for no usable file. */
export function knownModes(file: unknown): string[] {
	return valid(file) ? names(file.modes) : [];
}

export function focusMatches(view: string[] | null, sphere: string | null): boolean {
	return view === null || (sphere !== null && view.includes(sphere));
}

/** Parsed focus file, or null when it is missing or not JSON. */
export function readFocus(file: string): unknown {
	try {
		return JSON.parse(fs.readFileSync(file, "utf8"));
	} catch {
		return null;
	}
}

/** What a writer keeps from: null for no file or no JSON. An existing file that cannot be read throws, so it is not replaced. */
function focusForWrite(file: string): unknown {
	let text: string;
	try {
		text = fs.readFileSync(file, "utf8");
	} catch (e) {
		if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
		throw e;
	}
	try {
		return JSON.parse(text);
	} catch {
		return null;
	}
}

/**
 * The `spheres` writer (CONTRACT §4): keeps the `mode`, `modes` and `looks` that the file has.
 * Temp file in the same folder and a rename; no lock (last writer wins).
 */
export function writeFocus(file: string, spheres: string[] | null, by: string, now = Date.now()): FocusFile {
	const old = focusForWrite(file);
	const body = { version: 2, spheres } as FocusFile;
	if (valid(old)) {
		if (typeof old.mode === "string" || old.mode === null) body.mode = old.mode;
		if (Array.isArray(old.modes)) body.modes = names(old.modes);
		if (isMap(old.looks)) body.looks = looksOf(old.looks);
	}
	body.at = Math.floor(now / 1000);
	body.by = by;
	writeJsonAtomic(file, body);
	return body;
}

/**
 * The `mode` writer (CONTRACT §4): writes no `spheres`, so a new mode ends a direct focus. `known` is
 * the list of mode names the writer knows, and `looks` the look of each mode it knows; when one is not given,
 * the file's stays.
 */
export function writeMode(file: string, mode: string | null, by: string, known?: readonly string[], looks?: Readonly<Record<string, Look>>, now = Date.now()): FocusFile {
	const old = focusForWrite(file);
	const body = { version: 2, mode } as FocusFile;
	const list = known ? names([...known]) : valid(old) && Array.isArray(old.modes) ? names(old.modes) : undefined;
	if (list) body.modes = list;
	const kept = looks ? looksOf(looks) : valid(old) && isMap(old.looks) ? looksOf(old.looks) : undefined;
	if (kept) body.looks = kept;
	body.at = Math.floor(now / 1000);
	body.by = by;
	writeJsonAtomic(file, body);
	return body;
}
