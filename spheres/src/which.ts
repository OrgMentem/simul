import { depth, isUnder, normalize } from "./paths.ts";
import { sphereFolders, type MarkerRoots, type SpheresFile } from "./spheres-file.ts";

export interface ProjectFacts {
	anchors: readonly string[];
	project_keys: readonly string[];
	remotes: readonly string[];
	root_entries?: readonly string[];
	markerExists?(relative: string, bridge?: MarkerRoots): boolean;
	kata_project: string | null;
	/** Unverified anchors that can keep project denies but cannot supply bundles (Anchors.denyAnchors). */
	deny_anchors?: readonly string[];
}
export interface Which {
	spheres: string[];
	allow: string[];
	deny: string[];
	in_sphere: string | null;
}
export interface Hit {
	name: string;
	rank: number;
	depth: number;
	anchor: string;
	path: string;
	allow: string[];
	deny: string[];
}
export interface Explained extends Which {
	hits: Hit[];
	otherByHand: boolean;
	/** The lists the project entries deny, for every entry whose folder holds an anchor. */
	projectDeny: string[];
	/** The project entries that matched, as the spheres file names them after normalising. */
	projectEntries: string[];
	/** Ordered bundle paths by project folder, through verified anchors only. */
	projectBundles?: Record<string, string[]>;
}
export const tied = (a: Hit, b: Hit) => a.rank === b.rank && a.depth === b.depth;
/** The source of a project's own deny where a record names the spheres that give a deny. Not a valid sphere name. */
export const PROJECT_DENY = "@project";

export function normalizeRemote(raw: string): string | null {
	const url = raw.trim();
	if (url.startsWith("/") || url.startsWith(".") || url.includes("\0")) return null;
	const scheme = /^[a-z][a-z0-9+.-]*:\/\//i.exec(url);
	let host: string, pathname: string;
	if (scheme) {
		const rest = url.slice(scheme[0].length);
		const slash = rest.indexOf("/");
		if (slash < 0) return null;
		host = rest.slice(0, slash).replace(/^.*@/, "").replace(/:\d+$/, "");
		pathname = rest.slice(slash + 1);
	} else {
		const m = /^(?:[^/@:]+@)?(\[[^\]]+\]|[^/:\s]+):\/?(.+)$/.exec(url);
		if (!m || /^[a-z]:/i.test(url)) return null;
		[, host, pathname] = m;
	}
	pathname = pathname.replace(/\/+$/, "").replace(/\.git$/, "");
	return host && pathname ? `${host.toLowerCase()}/${pathname}` : null;
}

// In provider and tool items, a backslash escapes a star or another backslash.
export function starPattern(text: string, escape = false): { re: RegExp; exact: string | null } {
	let source = "", exact = "", wildcard = false;
	for (let i = 0; i < text.length; i++) {
		let c = text[i];
		if (escape && c === "\\" && (text[i + 1] === "*" || text[i + 1] === "\\")) c = text[++i];
		else if (c === "*") { wildcard = true; source += ".*"; continue; }
		exact += c;
		source += c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
	}
	return { re: new RegExp(`^${source}$`, "s"), exact: wildcard ? null : exact };
}

export function whichExplain(input: readonly string[] | ProjectFacts, file: SpheresFile, home: string): Explained {
	const facts: ProjectFacts = "anchors" in input ? input : { anchors: input, project_keys: input, remotes: [], kata_project: null };
	const hits: Hit[] = [];
	// `placedAt`: the key that holds the entry, which in a linked worktree is its primary checkout.
	let placement: string | null | undefined, placedAt = "";
	const projectDeny = new Set<string>(), projectEntries: string[] = [];
	let projectBundles: Explained["projectBundles"];
	if (file.present) {
		const anchors = facts.anchors.map(p => normalize(p, home)).filter(p => p !== null);
		for (const key of facts.project_keys) {
			const p = normalize(key, home);
			if (p !== null && Object.hasOwn(file.placements, p)) { placement = file.placements[p]; placedAt = p; break; }
		}
		// A deny holds in the whole folder: any subfolder, and a linked worktree through its primary-checkout anchor.
		const denyOnly = facts.deny_anchors?.map(p => normalize(p, home)).filter(p => p !== null);
		for (const [folder, entry] of Object.entries(file.projects)) {
			const verified = anchors.some(a => isUnder(a, folder));
			if (!verified && !denyOnly?.some(a => isUnder(a, folder))) continue;
			projectEntries.push(folder);
			for (const list of entry.deny) projectDeny.add(list);
			if (verified && entry.bundles) (projectBundles ??= {})[folder] = entry.bundles;
		}
		let remotes: (string | null)[] | undefined;
		for (const sphere of file.spheres) {
			const { name, allow, deny } = sphere;
			let hit: Hit | undefined;
			const match = (rank: number, anchor: string, path: string, d = 0) => {
				if (!hit || hit.rank < rank || (hit.rank === rank && hit.depth < d)) hit = { name, rank, depth: d, anchor, path, allow, deny };
			};
			if (placement === name) match(4, placedAt, name);
			else {
				for (const folder of sphereFolders(sphere)) {
					const anchor = anchors.find(a => isUnder(a, folder));
					if (anchor !== undefined) match(3, anchor, folder, depth(folder));
				}
				if (!hit) for (const a of sphere.auto_adds) {
					if (a.kind !== "remote") continue;
					remotes ??= facts.remotes.map(normalizeRemote);
					const re = starPattern(a.value).re;
					const raw = remotes.find(x => x !== null && re.test(x));
					if (raw) { match(2, raw, a.value); break; }
				}
				if (!hit) for (const a of sphere.auto_adds) {
					if (a.kind !== "marker") continue;
					if (a.value.startsWith("kata:") ? a.value.slice(5) === facts.kata_project : facts.markerExists?.(a.value, file.movingKit?.markers) ?? facts.root_entries?.includes(a.value)) {
						match(1, facts.project_keys[0], a.value);
						break;
					}
				}
			}
			if (hit) hits.push(hit);
		}
	}
	hits.sort((a, b) => b.rank - a.rank || b.depth - a.depth);
	const otherByHand = placement === null;
	return {
		hits, otherByHand,
		spheres: hits.map(h => h.name),
		in_sphere: otherByHand ? null : hits[0]?.name ?? null,
		allow: otherByHand ? [] : [...new Set(hits.filter(h => tied(h, hits[0])).flatMap(h => h.allow))],
		deny: [...new Set([...hits.flatMap(h => h.deny), ...projectDeny])],
		projectDeny: [...projectDeny], projectEntries, ...(projectBundles && { projectBundles }),
	};
}

export function which(facts: readonly string[] | ProjectFacts, file: SpheresFile, home: string): Which {
	const { spheres, allow, deny, in_sphere } = whichExplain(facts, file, home);
	return { spheres, allow, deny, in_sphere };
}
