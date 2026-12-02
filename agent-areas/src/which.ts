import { depth, isUnder, normalize } from "./paths.ts";
import type { AreasFile } from "./areas-file.ts";

/** CONTRACT §3: the result of `which`, with the keys of the contract. */
export interface Which {
	areas: string[];
	allow: string[];
	deny: string[];
	in_area: boolean;
}

export interface Hit {
	name: string;
	anchor: string;
	path: string;
	depth: number;
	allow: string[];
	deny: string[];
}

export interface Explained extends Which {
	anchors: string[];
	hits: Hit[];
}

/** CONTRACT §3, with the reason for each match. Pure: reads no disk. */
export function whichExplain(anchors: string[], areasFile: AreasFile, home: string): Explained {
	const valid = anchors.map(a => normalize(a, home)).filter((a): a is string => a !== null);
	const hits: Hit[] = [];
	if (areasFile.present) {
		for (const d of areasFile.areas) {
			let best: Hit | null = null;
			for (const p of d.paths)
				for (const a of valid)
					if (isUnder(a, p) && (!best || depth(p) > best.depth))
						best = { name: d.name, anchor: a, path: p, depth: depth(p), allow: d.allow, deny: d.deny };
			if (best) hits.push(best);
		}
	}
	hits.sort((x, y) => y.depth - x.depth); // stable: equal depth keeps areas file order
	let allow: string[] = [];
	if (hits.length) {
		const top = hits.filter(h => h.depth === hits[0].depth);
		allow = [...new Set(top.flatMap(h => h.allow))];
	}
	const deny = [...new Set(hits.flatMap(h => h.deny))];
	return { anchors: valid, hits, areas: hits.map(h => h.name), allow, deny, in_area: hits.length > 0 };
}

export function which(anchors: string[], areasFile: AreasFile, home: string): Which {
	const { areas, allow, deny, in_area } = whichExplain(anchors, areasFile, home);
	return { areas, allow, deny, in_area };
}
