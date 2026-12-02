import { normalize } from "./paths.ts";
import { isMap, type Raw } from "./areas-file.ts";

export interface Entry {
	name: string;
	paths: string[];
	[key: string]: unknown;
}

export type Change =
	| { kind: "add"; name: string }
	| { kind: "extend"; name: string; paths: string[]; keys: string[] }
	| { kind: "rename"; from: string; to: string }
	| { kind: "unmark"; name: string };

const firstPath = (d: Raw, home: string): string | null =>
	Array.isArray(d.paths) && d.paths.length ? normalize(d.paths[0], home) : null;

/** CONTRACT §6. Pure: returns a new raw areas file; `start` null means no file. */
export function seedMerge(start: Raw | null, source: "seed" | "import", entries: Entry[], home: string): { raw: Raw; changes: Change[] } {
	const raw: Raw = start ? structuredClone(start) : { version: 1, owner: "tools", areas: [] };
	if (!Array.isArray(raw.areas)) raw.areas = [];
	const areas = raw.areas as unknown[];
	const changes: Change[] = [];
	const taken = (n: string, except?: Raw) => areas.some(d => isMap(d) && d !== except && d.name === n);
	for (const e of entries) {
		const first = normalize(e.paths[0], home);
		if (first === null) continue;
		const found = areas.find((d): d is Raw => isMap(d) && firstPath(d, home) === first);
		if (!found) {
			let name = e.name;
			for (let i = 2; taken(name); i++) name = `${e.name}-${i}`;
			const { name: _n, paths, from: _f, ...rest } = e;
			const d: Raw = { name, paths: [...paths], ...structuredClone(rest) };
			if (source === "seed") d.from = "seed";
			areas.push(d);
			changes.push({ kind: "add", name });
			continue;
		}
		const have = new Set((Array.isArray(found.paths) ? found.paths : []).map(p => normalize(p, home)));
		const addPaths = e.paths.filter(p => {
			const n = normalize(p, home);
			if (n === null || have.has(n)) return false;
			have.add(n);
			return true;
		});
		if (addPaths.length) found.paths = [...(Array.isArray(found.paths) ? found.paths : []), ...addPaths];
		const addKeys: string[] = [];
		for (const [k, v] of Object.entries(e)) {
			if (k === "name" || k === "paths" || k === "from" || k in found) continue;
			found[k] = structuredClone(v);
			addKeys.push(k);
		}
		if (addPaths.length || addKeys.length) changes.push({ kind: "extend", name: String(found.name), paths: addPaths, keys: addKeys });
		if (source === "import" && found.from === "seed") {
			const old = String(found.name);
			if (old !== e.name && !taken(e.name, found)) {
				found.name = e.name;
				changes.push({ kind: "rename", from: old, to: e.name });
			}
			delete found.from;
			changes.push({ kind: "unmark", name: String(found.name) });
		}
	}
	return { raw, changes };
}
