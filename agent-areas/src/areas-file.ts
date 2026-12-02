import * as fs from "node:fs";
import { normalize } from "./paths.ts";

export type Raw = Record<string, unknown>;

export interface Area {
	name: string;
	/** Valid paths in normal form, in file order. The first is the projects folder. */
	paths: string[];
	allow: string[];
	deny: string[];
	/** CONTRACT §2 `modes`: the names of the modes in which the area is in view; non-empty strings, each once. */
	modes: string[];
	raw: Raw;
}

export type AreasFile =
	| { present: false; reason: string }
	| { present: true; owner: "tools" | "hand"; areas: Area[]; raw: Raw };

export const NAME_RE = /^[a-z0-9][a-z0-9_-]{0,31}$/;

export const isMap = (v: unknown): v is Raw => typeof v === "object" && v !== null && !Array.isArray(v);

const strings = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

/** A list of names: entries that are not strings or are empty are ignored; each name once, in order. */
export const names = (v: unknown): string[] => [...new Set(strings(v).filter(s => s !== ""))];

/** CONTRACT §2 from already-parsed JSON (undefined = no file). */
export function areasFileFrom(raw: unknown, home: string): AreasFile {
	if (raw === undefined) return { present: false, reason: "no file" };
	if (!isMap(raw)) return { present: false, reason: "not a JSON object" };
	if (raw.version !== 1) return { present: false, reason: `version ${JSON.stringify(raw.version)} is not 1` };
	if (!Array.isArray(raw.areas)) return { present: false, reason: "areas is not an array" };
	const owner = raw.owner === "tools" ? "tools" : "hand";
	const seen = new Set<string>();
	const areas: Area[] = [];
	for (const d of raw.areas) {
		if (!isMap(d) || typeof d.name !== "string" || !NAME_RE.test(d.name) || seen.has(d.name)) continue;
		seen.add(d.name);
		const paths = (Array.isArray(d.paths) ? d.paths : []).map(p => normalize(p, home)).filter((p): p is string => p !== null);
		areas.push({ name: d.name, paths, allow: strings(d.allow), deny: strings(d.deny), modes: names(d.modes), raw: d });
	}
	return { present: true, owner, areas, raw };
}

/** CONTRACT §2 projects folder: the first valid path in normal form, or null for `"projects_folder": false` or no valid path. */
export function projectsFolderOf(area: Area): string | null {
	return area.raw.projects_folder === false ? null : (area.paths[0] ?? null);
}

/** CONTRACT §2 from file text (null = no file). */
export function parseAreasFile(text: string | null, home: string): AreasFile {
	if (text === null) return areasFileFrom(undefined, home);
	let raw: unknown;
	try {
		raw = JSON.parse(text);
	} catch {
		return { present: false, reason: "not JSON" };
	}
	return areasFileFrom(raw, home);
}

export function readAreasFile(file: string, home: string): AreasFile {
	let text: string | null;
	try {
		text = fs.readFileSync(file, "utf8");
	} catch (e) {
		if ((e as NodeJS.ErrnoException).code !== "ENOENT") return { present: false, reason: `cannot read: ${(e as Error).message}` };
		text = null;
	}
	return parseAreasFile(text, home);
}
