import { array, folderPath, isMap, NAME_RE, type Raw } from "./spheres-file.ts";
import { copyUnchangedJsonSources } from "./json-text.ts";
import { Refused } from "./write.ts";

export interface Entry extends Raw { name: string; projects_folder: string | null; auto_adds?: unknown[] }
export type Change =
	| { kind: "add"; name: string }
	| { kind: "extend"; name: string; paths: string[]; keys: string[] }
	| { kind: "rename"; from: string; to: string }
	| { kind: "unmark"; name: string };

/** Seed or import by projects folder, or by the first folder auto-add when it is null. */
export function seedMerge(start: Raw | null, source: "seed" | "import", entries: Entry[], home: string): { raw: Raw; changes: Change[] } {
	if (start && start.owner !== "tools") throw new Refused("owner-hand", "programs do not write a hand-owned spheres file");
	const raw: Raw = start ? structuredClone(start) : { version: 2, owner: "tools", spheres: [] };
	// This is a copy of the input, before applying any changes.
	copyUnchangedJsonSources(start, raw);
	const spheres = array(raw.spheres);
	const changes: Change[] = [];
	const taken = (n: string, except?: Raw) => spheres.some(d => isMap(d) && d !== except && d.name === n);
	const mergeKey = (sphere: Raw) => {
		const p = folderPath(sphere.projects_folder, home);
		if (p !== null || sphere.projects_folder !== null) return p;
		for (const add of array(sphere.auto_adds)) {
			if (!isMap(add) || add.kind !== "folder") continue;
			const folder = folderPath(add.value, home);
			if (folder !== null) return folder;
		}
		return null;
	};
	for (const e of entries) {
		const first = mergeKey(e);
		if (first === null || !NAME_RE.test(e.name)) continue;
		const found = spheres.find((d): d is Raw => isMap(d) && mergeKey(d) === first);
		if (!found) {
			let name = e.name;
			for (let i = 2; taken(name); i++) {
				const suffix = `-${i}`;
				name = `${e.name.slice(0, 32 - suffix.length)}${suffix}`;
			}
			const { from: _, ...rest } = e;
			spheres.push({ ...structuredClone(rest), name, ...(source === "seed" ? { from: "seed" } : {}) });
			changes.push({ kind: "add", name });
			continue;
		}
		const addKeys: string[] = [], addPaths: string[] = [];
		if (source === "import") {
			const oldAdds = array(found.auto_adds);
			const have = new Set(oldAdds.map(a => isMap(a) && a.kind === "folder" ? folderPath(a.value, home) : null));
			have.add(first);
			const added = array(e.auto_adds).filter(a => {
				if (!isMap(a) || a.kind !== "folder") return !oldAdds.some(b => Bun.deepEquals(a, b));
				const p = folderPath(a.value, home);
				if (!p || have.has(p)) return false;
				have.add(p);
				addPaths.push(a.value as string);
				return true;
			});
			if (added.length) {
				found.auto_adds = [...oldAdds, ...structuredClone(added)];
				copyUnchangedJsonSources(oldAdds, found.auto_adds);
			}
			for (const [key, value] of Object.entries(e)) {
				if (["name", "projects_folder", "auto_adds", "from"].includes(key) || Object.hasOwn(found, key)) continue;
				Object.defineProperty(found, key, { value: structuredClone(value), writable: true, enumerable: true, configurable: true });
				addKeys.push(key);
			}
		}
		if (addPaths.length || addKeys.length) changes.push({ kind: "extend", name: String(found.name), paths: addPaths, keys: addKeys });
		if (source === "import" && found.from === "seed") {
			const old = String(found.name);
			if (old !== e.name && !taken(e.name, found)) {
				found.name = e.name;
				for (const sphere of spheres) if (isMap(sphere) && Array.isArray(sphere.also_use)) {
					const oldRefs = sphere.also_use;
					sphere.also_use = oldRefs.map(n => n === old ? e.name : n);
					copyUnchangedJsonSources(oldRefs, sphere.also_use);
				}
				if (isMap(raw.placements)) for (const [key, value] of Object.entries(raw.placements)) if (value === old) raw.placements[key] = e.name;
				if (isMap(raw.editors) && isMap(raw.editors.simul)) for (const prefix of ["pattern-kept:", "repos:"]) {
					const fields = raw.editors.simul;
					if (!Object.hasOwn(fields, prefix + old)) continue;
					fields[prefix + e.name] = fields[prefix + old];
					delete fields[prefix + old];
				}
				changes.push({ kind: "rename", from: old, to: e.name });
			}
			delete found.from;
			changes.push({ kind: "unmark", name: String(found.name) });
		}
	}
	return { raw, changes };
}
