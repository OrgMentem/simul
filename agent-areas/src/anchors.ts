import * as fs from "node:fs";
import * as path from "node:path";
import type { AreasFile } from "./areas-file.ts";

/**
 * realpath of the deepest ancestor that resolves, with the rest appended. Input must be absolute.
 * A path that exists and does not resolve (Bun opens a path to resolve it: a Unix socket, `/dev/stderr`, a
 * file with mode 000) takes the place of its deepest ancestor that resolves, as a missing path does.
 */
export function canonicalPath(p: string): string {
	const abs = path.resolve(p);
	const tail: string[] = [];
	let cur = abs;
	for (;;) {
		try {
			return path.join(fs.realpathSync(cur), ...tail.reverse());
		} catch {
			const parent = path.dirname(cur);
			if (parent === cur) return abs;
			tail.push(path.basename(cur));
			cur = parent;
		}
	}
}

/** The errors of `stat` that mean the path is not there. */
const NOT_THERE: Record<string, true> = { ENOENT: true, ENOTDIR: true, ENAMETOOLONG: true };

/**
 * canonicalPath, and whether the path exists. Existence comes from `stat`, which opens nothing and follows a
 * link: a socket, a device and a file with mode 000 exist; a link whose target is gone does not. A `stat` error
 * other than NOT_THERE (EACCES below a folder that cannot be searched, EBADF for `/dev/fd/N`) counts as
 * existing: the path is then classed at its deepest ancestor that resolves, as before brief 3B2a. Never throws.
 */
export function canonicalExisting(p: string): { path: string; exists: boolean } {
	let exists = true;
	try {
		fs.statSync(p);
	} catch (e) {
		exists = !Object.hasOwn(NOT_THERE, (e as NodeJS.ErrnoException).code ?? "");
	}
	return { path: canonicalPath(p), exists };
}

function readText(p: string): string | null {
	try {
		return fs.readFileSync(p, "utf8").trim();
	} catch {
		return null;
	}
}

function existingDir(p: string): string {
	let cur = p;
	while (!(fs.existsSync(cur) && fs.statSync(cur).isDirectory())) {
		const parent = path.dirname(cur);
		if (parent === cur) break;
		cur = parent;
	}
	return cur;
}

export interface Anchors {
	anchors: string[];
	/** Primary checkout and worktree top, when the path is in a linked git worktree. */
	worktree: { top: string; primary: string } | null;
}

/** git's own test for a folder that is a git dir (setup.c is_git_directory): `HEAD`, `objects/` and `refs/`. */
function isGitDir(dir: string): boolean {
	try {
		return fs.statSync(path.join(dir, "HEAD")).isFile() && fs.statSync(path.join(dir, "objects")).isDirectory() && fs.statSync(path.join(dir, "refs")).isDirectory();
	} catch {
		return false;
	}
}

/**
 * The linked git worktree that holds `dir`, found as git finds it, with no git process: the nearest
 * `.git` above `dir`; a linked worktree has a `.git` file (`gitdir: <common>/worktrees/<name>`) whose
 * gitdir holds a `commondir` file. The primary checkout is the parent of a common dir named `.git`
 * (a bare repo and a submodule have none). A folder that is itself a git dir (a bare repo, or a `.git`
 * folder) ends the search, as it ends git's.
 */
function linkedWorktree(dir: string): { top: string; primary: string } | null {
	let top = dir;
	for (;;) {
		const dotGit = path.join(top, ".git");
		let stat: fs.Stats | undefined;
		try {
			stat = fs.statSync(dotGit);
		} catch {}
		if (stat) {
			if (!stat.isFile()) return null;
			const m = /^gitdir:\s*(.+)$/m.exec(readText(dotGit) ?? "");
			if (!m) return null;
			const gitdir = path.resolve(top, m[1].trim());
			const common = readText(path.join(gitdir, "commondir"));
			if (!common) return null;
			const commonDir = path.resolve(gitdir, common);
			if (path.basename(commonDir) !== ".git") return null;
			const primary = canonicalPath(path.dirname(commonDir));
			const realTop = canonicalPath(top);
			return primary === realTop ? null : { top: realTop, primary };
		}
		if (isGitDir(top)) return null;
		const parent = path.dirname(top);
		if (parent === top) return null;
		top = parent;
	}
}

/** The path itself (symlinks resolved) and, in a linked git worktree, the same place in the primary checkout. */
export function anchorsFor(p: string): Anchors {
	return anchorsOfCanonical(canonicalPath(p));
}

/** anchorsFor for a path already through canonicalPath. */
export function anchorsOfCanonical(first: string): Anchors {
	const worktree = linkedWorktree(existingDir(first));
	if (!worktree) return { anchors: [first], worktree: null };
	const rel = path.relative(worktree.top, first);
	if (rel === ".." || rel.startsWith("../") || path.isAbsolute(rel)) return { anchors: [first], worktree: null };
	return { anchors: [first, path.join(worktree.primary, rel)], worktree };
}

/** The areas file with area paths through canonicalPath, so links on either side compare equal. */
export function canonicalAreasFile(r: AreasFile): AreasFile {
	if (!r.present) return r;
	return {
		...r,
		areas: r.areas.map(d => ({ ...d, paths: d.paths.map(canonicalPath) })),
	};
}
