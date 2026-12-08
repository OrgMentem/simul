import * as path from "node:path";
import { normalize } from "../../paths";
import { sphereFolders, type SpheresFile } from "../../spheres-file";
import { real, under } from "./disk";

/** Relative startup settings use a project's cwd, not its sphere's root. */
function relativeFolderReference(rel: string, roots: string[], places: string[], removed: string) {
	const resolves = (cwd: string) => !under(cwd, removed) && under(real(path.resolve(cwd, rel)), removed);
	if (roots.some(resolves) || places.some(resolves)) return true;
	const parts = path.normalize(rel).split(path.sep);
	let rise = 0;
	while (parts[rise] === "..") rise++;
	const tail = parts.slice(rise).join(path.sep);
	// Work back from the target instead of scanning the trees in the spheres file.
	// A cwd N levels below base resolves N parent steps to that base.
	for (let base = path.dirname(removed); ; base = path.dirname(base)) {
		if (under(real(path.resolve(base, tail)), removed) && roots.some(root => {
			if (under(base, root)) return true;
			return under(root, base) && path.relative(base, root).split(path.sep).length <= rise;
		})) return true;
		if (base === path.dirname(base)) return false;
	}
}

export function folderReferences(policy: SpheresFile, home: string, root: string, skip?: ReadonlySet<string>) {
	const refs = new Map<string, string>();
	if (!policy.present) return refs;
	const placements = Object.keys(policy.placements);
	for (const sphere of policy.spheres) {
		if (skip?.has(sphere.name)) continue;
		const roots = [...sphereFolders(sphere)].map(real);
		const found = (kind: string, file: string) => refs.set(JSON.stringify([sphere.name, kind, file]), `${sphere.name} still uses a folder this change would remove`);
		for (const folder of roots) if (under(folder, root)) found("folder", folder);
		for (const bundle of sphere.bundles) {
			const target = real(bundle);
			if (under(target, root)) found("bundle", target);
		}
		const places = placements.filter(folder => policy.placements[folder] === sphere.name).map(real);
		const cwdRoots = sphere.auto_adds.some(a => a.kind !== "folder") ? ["/"] : roots;
		for (const id of ["skills.customDirectories", "extensions"]) {
			const entries = sphere.settings[id];
			if (!Array.isArray(entries)) continue;
			for (const raw of entries) {
				if (typeof raw !== "string" || !raw) continue;
				const absolute = normalize(raw, home);
				if (absolute) {
					const target = real(absolute);
					if (under(target, root)) found(id, target);
				} else if (relativeFolderReference(raw, cwdRoots, places, root)) found(id, raw);
			}
		}
	}
	for (const folder of placements) {
		const target = real(folder);
		if (under(target, root)) refs.set(JSON.stringify(["placement", target, policy.placements[folder]]), `A placement still uses ${folder}`);
	}
	return refs;
}
