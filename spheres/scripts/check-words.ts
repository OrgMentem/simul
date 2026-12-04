#!/usr/bin/env bun
import * as path from "node:path";

// These names belong to v1. Match words, environment keys, and names in identifiers.
const retired = /(?:agent[-_ ]areas|(?:^|[^a-z0-9])areas?(?=[^a-z0-9]|$))/i;
const camel = /(?:^|[a-z0-9])Areas?(?=[A-Z_]|\b)/;
const exempt = /^(?:spheres\/)?(?:src\/migrate\.ts|test\/(?:fixtures|migration|check-words)\.test\.ts|scripts\/check-words\.ts)$|^tests\/fixtures\/(?:spheres\/(?:migrate|spheres-file|focus|policy|projects-folder)\.json$|spheres\/fixtures\.luau$)/;

export function findWords(file: string, text: string): string[] {
	// The migration, its tests and fixtures name v1 inputs literally.
	// The checker and its tests name the words they check.
	if (exempt.test(file)) return [];
	const out: string[] = [];
	for (const [i, line] of text.split("\n").entries()) {
		// The installer must name the v1 links it removes.
		if (/^(?:spheres\/)?install\.sh$/.test(file) && /^legacy_(?:ext="\$ext_dir\/agent-areas\.ts"|bin="\$bin_dir\/agent-areas")$/.test(line)) continue;
		if (retired.test(line) || camel.test(line)) out.push(`${file}:${i + 1}: ${line.trim().slice(0, 160)}`);
	}
	return out;
}

if (import.meta.main) {
	const repo = path.resolve(process.argv[2] ?? path.join(import.meta.dir, ".."));
	const scan = Bun.spawnSync(["git", "ls-files", "-c", "-o", "--exclude-standard", "-z", "--", "."], { cwd: repo });
	if (scan.exitCode !== 0) throw new Error(scan.stderr.toString().trim());
	const files = new Set(scan.stdout.toString().split("\0").filter(Boolean));
	const hits: string[] = [];
	for (const f of files) {
		const file = Bun.file(path.join(repo, f));
		if (await file.exists()) hits.push(...findWords(f, await file.text()));
	}
	for (const h of hits) console.log(h);
	console.log(hits.length ? `${hits.length} lines hold a retired word` : "no retired word");
	process.exit(hits.length ? 1 : 0);
}
