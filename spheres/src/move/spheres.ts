import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile } from "../anchors.ts";
import { files, isUnder, linkTarget, normalize } from "../paths.ts";
import { array, isMap, parseSpheresFile, spheresFileFrom, type Raw } from "../spheres-file.ts";
import { which } from "../which.ts";
import { readForWrite, withLock, writeJsonAtomic } from "../write.ts";
import { type Budget, type Plan, type SphereOperands, type SpheresChange, dirIdentity, equal, home, lstat, rebase, requireParent, requireRegular, syncFile, text } from "./common.ts";

function operands(raw: Raw, from: string, to: string, knownPlacements: Set<string>, names: Set<string>): SphereOperands {
	const h = home(), placements: SphereOperands["placements"] = Object.create(null), folders: SphereOperands["folders"] = Object.create(null);
	if (isMap(raw.placements)) for (const [key, value] of Object.entries(raw.placements)) {
		const local = normalize(key, h);
		if (knownPlacements.has(key) || (local && (isUnder(local, from) || isUnder(local, to)))) placements[key] = value;
	}
	for (const sphere of array(raw.spheres)) {
		if (!isMap(sphere) || typeof sphere.name !== "string" || !names.has(sphere.name)) continue;
		if (Object.hasOwn(folders, sphere.name)) throw new Error(`More than one sphere is named ${sphere.name}`);
		const part = folders[sphere.name] = {};
		if (Object.hasOwn(sphere, "projects_folder")) part.projects_folder = sphere.projects_folder;
		if (Object.hasOwn(sphere, "auto_adds")) part.auto_adds = sphere.auto_adds;
	}
	// An adopted bundle records its source. A move of the sphere's projects
	// folder changes that source, and the link from the old place must go with
	// it, or startup stops attaching the Kit copy.
	const adopted: NonNullable<SphereOperands["adopted"]> = Object.create(null);
	const editor = isMap(raw.editors) && isMap(raw.editors.simul) ? raw.editors.simul : undefined;
	if (isMap(editor?.adopted_bundles)) for (const [name, record] of Object.entries(editor.adopted_bundles)) {
		if (!isMap(record) || typeof record.source !== "string") continue;
		const local = normalize(record.source, h);
		if (!local || !(isUnder(local, from) || isUnder(local, to))) continue;
		adopted[name] = { source: record.source };
	}
	return { placements, folders, ...(Object.keys(adopted).length && { adopted }) };
}

export function sphereContextMatches(plan: Plan, lockedFile: string): boolean {
	if (plan.sphere === null) return true;
	if (plan.projects_folder === null) return false;
	try {
		const h = home(), live = canonicalSpheresFile(parseSpheresFile(text(lockedFile), h));
		if (!live.present || live.placements[plan.from] !== plan.sphere) return false;
		const folder = live.spheres.find(sphere => sphere.name === plan.sphere)?.projects_folder;
		return folder === canonicalPath(plan.projects_folder) && folder === path.dirname(plan.to);
	} catch { return false; }
}

export function sphereChange(from: string, to: string, budget: Budget): SpheresChange | null {
	const h = home(), file = files().spheresFile;
	const folder = path.dirname(file);
	try {
		const target = linkTarget(file), st = lstat(target), parent = dirIdentity(path.dirname(target));
		if (!st) return null;
		if (!parent || !st.isFile() || st.size > 2_000_000n || !budget.left) { budget.mark(folder); return null; }
		const raw = JSON.parse(fs.readFileSync(target, "utf8"));
		if (!isMap(raw) || raw.version !== 2 || !Array.isArray(raw.spheres)) { budget.mark(folder); return null; }
		const placements = isMap(raw.placements) ? raw.placements : {}, nextPlacements = { ...placements };
		const nextSpheres: unknown[] = [], movedKeys = new Map<string, string>(), names = new Set<string>();
		let conflict: string | undefined;
		function shifted(value: unknown) {
			const local = normalize(value, h);
			if (!local) return value;
			const abs = isUnder(local, from) ? local : canonicalPath(local);
			if (!isUnder(abs, from)) return value;
			const next = rebase(abs, from, to);
			return typeof value === "string" && value.startsWith("~/") && isUnder(next, h) ? `~/${path.relative(h, next)}` : next;
		}
		for (const sphere of raw.spheres) {
			if (!budget.left) { budget.mark(folder); return null; }
			if (!isMap(sphere) || typeof sphere.name !== "string") { nextSpheres.push(sphere); continue; }
			const projects_folder = shifted(sphere.projects_folder);
			const auto_adds = Array.isArray(sphere.auto_adds) ? sphere.auto_adds.map(add => {
				if (!isMap(add) || add.kind !== "folder") return add;
				const value = shifted(add.value);
				return value === add.value ? add : { ...add, value };
			}) : sphere.auto_adds;
			if (projects_folder === sphere.projects_folder && equal(auto_adds, sphere.auto_adds)) nextSpheres.push(sphere);
			else { names.add(sphere.name); nextSpheres.push({ ...sphere, projects_folder, auto_adds }); }
		}
		const normalizedKeys = new Set(Object.keys(placements).map(key => {
			const p = normalize(key, h);
			return p && canonicalPath(p);
		}));
		for (const [key, value] of Object.entries(placements)) {
			if (!budget.left) { budget.mark(folder); return null; }
			const nextKey = shifted(key) as string;
			if (nextKey === key) continue;
			const next = normalize(nextKey, h)!;
			if (normalizedKeys.has(next)) conflict = `A placement already names ${next}`;
			normalizedKeys.add(next);
			movedKeys.set(key, nextKey);
			delete nextPlacements[key];
			nextPlacements[nextKey] = value;
		}
		// Keep each adopted bundle's source with its sphere's projects folder.
		const nextRecords: Record<string, unknown> = {};
		let recordsMoved = false;
		if (isMap(raw.editors) && isMap(raw.editors.simul) && isMap(raw.editors.simul.adopted_bundles))
			for (const [name, record] of Object.entries(raw.editors.simul.adopted_bundles)) {
				if (!budget.left) { budget.mark(folder); return null; }
				if (!isMap(record)) { nextRecords[name] = record; continue; }
				const source = shifted(record.source);
				if (source === record.source) { nextRecords[name] = record; continue; }
				recordsMoved = true;
				nextRecords[name] = { ...record, source };
			}
		if (!movedKeys.size && !names.size && !recordsMoved) return null;
		const parsed = canonicalSpheresFile(spheresFileFrom({ ...raw, spheres: nextSpheres, placements: {} }, h));
		const drops: SpheresChange["drops"] = [];
		for (const nextKey of movedKeys.values()) {
			const value = nextPlacements[nextKey];
			const p = normalize(nextKey, h)!;
			if (typeof value === "string" && which([p], parsed, h).in_sphere === value) {
				delete nextPlacements[nextKey];
				drops.push({ path: p, sphere: value });
			}
		}
		const known = new Set([...movedKeys.keys(), ...movedKeys.values()]);
		const nextRaw = { ...raw, spheres: nextSpheres, placements: nextPlacements };
		if (recordsMoved) nextRaw.editors = { ...raw.editors, simul: { ...raw.editors.simul, adopted_bundles: nextRecords } };
		const expected = operands(raw, from, to, known, names);
		const desired = operands(nextRaw, from, to, known, names);
		if (raw.owner !== "tools") conflict = `${file} has owner "hand"; programs do not write it`;
		return { id: "spheres", kind: "spheres_file", file, target: { path: target, parent }, expected, desired, drops, ...(conflict ? { conflict } : {}) };
	} catch { budget.mark(folder); return null; }
}

export function applySpheres(change: SpheresChange, from: string, to: string, at: (p: string) => string) {
	if (change.conflict) throw new Error(change.conflict);
	const file = at(change.target.path);
	const knownPlacements = new Set([...Object.keys(change.expected.placements), ...Object.keys(change.desired.placements)]);
	const names = new Set(Object.keys(change.expected.folders));
	requireParent(file, change.target.parent);
	withLock(`${file}.lock`, () => {
		requireParent(file, change.target.parent);
		requireRegular(file);
		if (linkTarget(at(change.file)) !== file) throw new Error(`${change.file} no longer names ${file}`);
		const raw = readForWrite(file);
		if (!raw) throw new Error(`${file} is missing`);
		const actual = operands(raw, from, to, knownPlacements, names);
		if (equal(actual, change.desired)) return;
		if (!equal(actual, change.expected)) throw new Error(`${file} has different placement or folder rules`);
		if (Object.keys(actual.placements).length || Object.keys(change.desired.placements).length) {
			const next = { ...(isMap(raw.placements) ? raw.placements : {}) };
			for (const key of Object.keys(actual.placements)) delete next[key];
			raw.placements = Object.assign(next, change.desired.placements);
		}
		for (const sphere of array(raw.spheres)) {
			if (!isMap(sphere) || typeof sphere.name !== "string" || !names.has(sphere.name)) continue;
			const next = change.desired.folders[sphere.name];
			for (const field of ["projects_folder", "auto_adds"] as const) {
				if (Object.hasOwn(next, field)) sphere[field] = next[field];
				else delete sphere[field];
			}
		}
		if (change.drops.length) {
			const policy = canonicalSpheresFile(spheresFileFrom({ ...raw, placements: {} }, home()));
			for (const drop of change.drops) {
				if (which([drop.path], policy, home()).in_sphere !== drop.sphere)
					throw new Error(`${drop.path} no longer has the planned display sphere`);
			}
		}
		// Move each adopted bundle's source with its sphere's projects folder.
		const adopted = change.desired.adopted ?? {};
		if (Object.keys(adopted).length && isMap(raw.editors) && isMap(raw.editors.simul) && isMap(raw.editors.simul.adopted_bundles)) {
			for (const [name, record] of Object.entries(adopted)) {
				const current = raw.editors.simul.adopted_bundles[name];
				if (!isMap(current) || current.source !== change.expected.adopted?.[name]?.source)
					throw new Error(`The adopted bundle ${name} changed since the plan`);
				if (record.source !== undefined) current.source = record.source;
			}
		}
		writeJsonAtomic(file, raw);
		syncFile(file);
		syncFile(path.dirname(file));
	});
}
