import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile } from "../anchors.ts";
import { files, isUnder, normalize } from "../paths.ts";
import { array, isMap, parseSpheresFile, spheresFileFrom, type Raw } from "../spheres-file.ts";
import { which } from "../which.ts";
import { linkTarget, readForWrite, withLock, writeJsonAtomic } from "../write.ts";
import { basedOn, prepareBasedOn } from "../based-on.ts";
import { Budget, type Plan, type SphereOperands, type SpheresChange, dirIdentity, equal, home, lstat, rebase, requireParent, requireRegular, syncFile, text } from "./common.ts";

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
	return { placements, folders };
}

export function sphereContextMatches(plan: Plan, lockedFile: string): boolean {
	const repair = plan.changes.find((change): change is SpheresChange => change.kind === "spheres_file");
	if (!repair && plan.sphere === null && !lstat(lockedFile)) return true;
	try {
		const h = home(), bytes = text(lockedFile), raw = JSON.parse(bytes);
		if (basedOn(raw) || repair?.bundlePaths?.length) {
			// Another writer may have added an exclusion after review, even when
			// this move originally had no policy repair. Compare the whole repair.
			const budget = new Budget(3000);
			const live = sphereChange(plan.from, plan.to, budget);
			if (budget.incomplete.size || !equal(live, repair ?? null)) return false;
		}
		if (plan.sphere === null) return true;
		if (plan.projects_folder === null) return false;
		const live = canonicalSpheresFile(parseSpheresFile(bytes, h));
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
		const links = basedOn(raw), bundlePaths: NonNullable<SpheresChange["bundlePaths"]> = [];
		for (const sphere of raw.spheres) {
			if (!budget.left) { budget.mark(folder); return null; }
			if (!isMap(sphere) || typeof sphere.name !== "string") { nextSpheres.push(sphere); continue; }
			if (links) {
				const link = links[sphere.name], delta = isMap(link) && isMap(link.overrides) && link.overrides.bundles;
				for (const field of ["bundles", "add", "remove", "order"] as const) {
					const expected = field === "bundles" ? sphere.bundles : isMap(delta) ? delta[field] : undefined;
					if (!Array.isArray(expected)) continue;
					const desired = expected.map(shifted);
					if (!equal(expected, desired)) bundlePaths.push({ sphere: sphere.name, field, expected, desired,
						...(typeof sphere.template_id === "string" && { sphereId: sphere.template_id }),
						...(field !== "bundles" && isMap(link) && typeof link.template_id === "string" && { parentId: link.template_id }) });
				}
			}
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
		if (!movedKeys.size && !names.size && !bundlePaths.length) return null;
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
		const expected = operands(raw, from, to, known, names);
		const desired = operands({ ...raw, spheres: nextSpheres, placements: nextPlacements }, from, to, known, names);
		if (raw.owner !== "tools") conflict = `${file} has owner "hand"; programs do not write it`;
		const change: SpheresChange = { id: "spheres", kind: "spheres_file", file, target: { path: target, parent }, expected, desired, drops,
			...(bundlePaths.length && { bundlePaths }), ...(conflict && { conflict }) };
		if (links) try { folderPolicy(raw, change, from, to); }
		catch (error) { budget.mark(file); change.conflict = error instanceof Error ? error.message : String(error); }
		return change;
	} catch { budget.mark(folder); return null; }
}

function folderPolicy(raw: Raw, change: SpheresChange, from: string, to: string): Raw | undefined {
	const knownPlacements = new Set([...Object.keys(change.expected.placements), ...Object.keys(change.desired.placements)]);
	const names = new Set(Object.keys(change.expected.folders));
	const actual = operands(raw, from, to, knownPlacements, names);
	const foldersDone = equal(actual, change.desired);
	if (!foldersDone && !equal(actual, change.expected)) throw new Error(`${change.file} has different placement or folder rules`);
	let changedBundle = false;
	for (const edit of change.bundlePaths ?? []) {
		const row = array(raw.spheres).find(s => isMap(s) && s.name === edit.sphere);
		const link = basedOn(raw)?.[edit.sphere];
		const target = edit.field === "bundles" ? row : isMap(link) && isMap(link.overrides) && link.overrides.bundles;
		if (!isMap(row) || row.template_id !== edit.sphereId || !isMap(target) ||
			edit.field !== "bundles" && (!isMap(link) || link.template_id !== edit.parentId))
			throw new Error(`${edit.sphere} no longer owns the planned bundle paths`);
		if (equal(target[edit.field], edit.desired)) continue;
		if (!equal(target[edit.field], edit.expected)) throw new Error(`The bundle paths for ${edit.sphere} changed`);
		target[edit.field] = edit.desired;
		changedBundle = true;
	}
	if (foldersDone && !changedBundle) { prepareBasedOn(null, raw); return; }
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
		for (const drop of change.drops) if (which([drop.path], policy, home()).in_sphere !== drop.sphere)
			throw new Error(`${drop.path} no longer has the planned display sphere`);
	}
	return prepareBasedOn(null, raw);
}

export function applySpheres(change: SpheresChange, from: string, to: string, at: (p: string) => string) {
	if (change.conflict) throw new Error(change.conflict);
	const file = at(change.target.path);
	requireParent(file, change.target.parent);
	withLock(`${file}.lock`, () => {
		requireParent(file, change.target.parent);
		requireRegular(file);
		if (linkTarget(at(change.file)) !== file) throw new Error(`${change.file} no longer names ${file}`);
		const raw = readForWrite(file);
		if (!raw) throw new Error(`${file} is missing`);
		const next = folderPolicy(raw, change, from, to);
		if (!next) return;
		writeJsonAtomic(file, next);
		syncFile(file);
		syncFile(path.dirname(file));
	});
}
