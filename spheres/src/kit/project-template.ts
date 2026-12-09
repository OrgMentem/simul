import * as fs from "node:fs";
import * as path from "node:path";
import * as os from "node:os";
import { canonicalSpheresFile, projectFacts, type FactsCache } from "../anchors.ts";
import { files, normalize } from "../paths.ts";
import { readSpheresFile } from "../spheres-file.ts";
import { tied, whichExplain } from "../which.ts";

export function projectTemplate(folder: string) {
	const home = os.homedir(), dir = normalize(folder, home);
	if (!dir) throw new Error("Give the projects folder as an absolute path");
	const file = canonicalSpheresFile(readSpheresFile(files().spheresFile, home));
	const templates = file.present ? file.spheres.map(s => s.name) : [];
	const projects: string[] = [], counts = new Map<string, number>();
	const cache: FactsCache = new Map();
	const git = file.present && file.spheres.some(s => s.auto_adds.some(a => a.kind === "remote"));
	const match = (p: string) => whichExplain(projectFacts(p, cache, git), file, home);
	let capped = false;
	try {
		const dh = fs.opendirSync(dir);
		try {
			for (let i = 0; ; i++) {
				const entry = dh.readSync();
				if (!entry) break;
				if (i === 64) { capped = true; break; }
				if (entry.name.startsWith(".") || !entry.isDirectory()) continue;
				projects.push(entry.name);
				const membership = match(path.join(dir, entry.name));
				if (membership.in_sphere && !(membership.hits[1] && tied(membership.hits[0], membership.hits[1])))
					counts.set(membership.in_sphere, (counts.get(membership.in_sphere) ?? 0) + 1);
			}
		} finally { dh.closeSync(); }
	} catch (error) {
		if (!["ENOENT", "ENOTDIR", "EPERM", "EACCES"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
	}
	projects.sort();
	const { in_sphere, hits } = match(dir);
	const common = { version: 1, templates, projects, capped };
	if (in_sphere && hits[0].rank >= 1 && hits[0].rank <= 2 && !(hits[1] && tied(hits[0], hits[1])))
		return { ...common, template: in_sphere, reason: hits[0].rank === 2 ? "the Git remote matches" : `found ${hits[0].path}` };
	const sorted = [...counts].sort((a, b) => b[1] - a[1]);
	if (sorted.length && sorted[0][1] > (sorted[1]?.[1] ?? 0)) {
		const [template, n] = sorted[0];
		return { ...common, template, reason: `${n === 1 ? "1 neighbour is" : `${n} neighbours are`} in ${template}` };
	}
	return { ...common, reason: "No clear match" };
}
