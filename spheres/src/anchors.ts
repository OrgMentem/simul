import * as fs from "node:fs";
import * as path from "node:path";
import { ANY_PROJECT, type ProjectPolicy, type SpheresFile } from "./spheres-file.ts";
import { isUnder } from "./paths.ts";
import type { ProjectFacts } from "./which.ts";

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

const FACT_BYTES = 128 * 1024;

// Undefined means absent. Null means the file exists but cannot safely supply facts.
export function readText(p: string, limit = FACT_BYTES, within?: string): string | null | undefined {
	let fd: number | undefined, found = false;
	try {
		let info = fs.lstatSync(p, { throwIfNoEntry: false });
		if (!info) return undefined;
		found = true;
		if (info.isSymbolicLink()) {
			p = fs.realpathSync(p);
			if (within && !isUnder(p, within)) return null;
			info = fs.lstatSync(p);
		}
		if (!info.isFile() || info.size > limit) return null;
		fd = fs.openSync(p, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		info = fs.fstatSync(fd);
		if (!info.isFile() || info.size > limit) return null;
		const bytes = Buffer.allocUnsafe(info.size);
		return bytes.toString("utf8", 0, fs.readSync(fd, bytes));
	} catch (e) { return !found && Object.hasOwn(NOT_THERE, (e as NodeJS.ErrnoException).code ?? "") ? undefined : null; }
	finally { if (fd !== undefined) fs.closeSync(fd); }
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
	repo: { top: string; common: string } | null;
	/**
	 * In a worktree whose gitdir is gone, the same place in the primary checkout that its `.git` file still names.
	 * Unverified, so it only keeps a project deny: it never places the path or grants an allow.
	 */
	denyAnchor?: string;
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
function repository(dir: string): { top: string; common: string; worktree: Anchors["worktree"]; stale?: { top: string; primary: string } } | null {
	let top = dir;
	for (;;) {
		const dotGit = path.join(top, ".git");
		let stat: fs.Stats | undefined;
		try {
			stat = fs.statSync(dotGit);
		} catch {}
		if (stat) {
			if (stat.isDirectory() && isGitDir(dotGit)) return { top, common: dotGit, worktree: null };
			if (!stat.isFile()) return null;
			const m = /^gitdir:\s*(.+)$/m.exec(readText(dotGit, 8192)?.trim() ?? "");
			if (!m) return null;
			const gitdir = path.resolve(top, m[1].trim());
			const common = readText(path.join(gitdir, "commondir"), 8192)?.trim();
			const commonDir = path.resolve(gitdir, common ?? ".");
			const primary = common && path.basename(commonDir) === ".git" ? canonicalPath(path.dirname(commonDir)) : null;
			// A primary checkout that moved leaves its worktrees naming the old gitdir until their Git repair.
			const gone = common === undefined && !fs.existsSync(gitdir) ? /^(.+)\/\.git\/worktrees\/[^/]+$/.exec(gitdir) : null;
			const stale = gone && canonicalPath(gone[1]) !== top ? { top, primary: canonicalPath(gone[1]) } : undefined;
			return { top, common: commonDir, worktree: primary && primary !== top ? { top, primary } : null, ...(stale && { stale }) };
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
	const repo = repository(existingDir(first));
	const worktree = repo?.worktree ?? null;
	const stale = repo?.stale;
	if (stale) return { anchors: [first], worktree: null, repo, denyAnchor: path.join(stale.primary, path.relative(stale.top, first)) };
	if (!worktree) return { anchors: [first], worktree: null, repo };
	const rel = path.relative(worktree.top, first);
	return { anchors: [first, path.join(worktree.primary, rel)], worktree, repo };
}

/** The spheres file with sphere paths through canonicalPath, so links on either side compare equal. */
export function canonicalSpheresFile(r: SpheresFile): SpheresFile {
	if (!r.present) return r;
	return {
		...r,
		spheres: r.spheres.map(d => ({
			...d, projects_folder: d.projects_folder === null ? null : canonicalPath(d.projects_folder),
			auto_adds: d.auto_adds.map(a => a.kind === "folder" ? { ...a, value: canonicalPath(a.value) } : a),
		})),
		placements: Object.fromEntries(Object.entries(r.placements).reverse().map(([p, value]) => [canonicalPath(p), value])),
		projects: canonicalProjects(r.projects),
		issues: r.issues.map(issue => issue.project === undefined || issue.project === ANY_PROJECT ? issue : { ...issue, project: canonicalPath(issue.project) }),
	};
}

/** Two spellings of one project folder unite their denies. */
function canonicalProjects(projects: Record<string, ProjectPolicy>): Record<string, ProjectPolicy> {
	const out: Record<string, ProjectPolicy> = Object.create(null);
	for (const [p, entry] of Object.entries(projects)) {
		const key = canonicalPath(p);
		out[key] = { deny: [...new Set([...(out[key]?.deny ?? []), ...entry.deny])] };
	}
	return out;
}

type RootFacts = Omit<ProjectFacts, "anchors"> & { kataUnavailable?: true };
export type FactsCache = Map<string, RootFacts>;

function gitRemotes(common: string): string[] {
	const config = readText(path.join(common, "config"));
	if (config == null) return [];
	const git = Bun.spawnSync(["git", "config", "--no-includes", "--file", "-", "-z", "--get-regexp", "^remote\\..*\\.url$"],
		{ stdin: Buffer.from(config), stderr: "ignore", timeout: 1000, maxBuffer: FACT_BYTES });
	if (git.exitCode !== 0) return [];
	return git.stdout.toString().split("\0").filter(Boolean).map(entry => entry.slice(entry.indexOf("\n") + 1));
}

// A plain git init creates these paths without depending on the template directory.
const initMarkers: Record<string, true> = { ".git": true, ".git/HEAD": true, ".git/config": true, ".git/objects": true, ".git/refs": true };

export function projectFacts(p: string, cache?: FactsCache, git = true, newRepo = false): ProjectFacts & { worktree: Anchors["worktree"]; kataUnavailable?: true } {
	const real = canonicalPath(p);
	const { anchors, repo, worktree, denyAnchor } = newRepo ? { anchors: [real], repo: null, worktree: null, denyAnchor: undefined } : anchorsOfCanonical(real);
	let root = repo?.top ?? real;
	if (!repo) {
		try {
			if (fs.statSync(real, { throwIfNoEntry: false })?.isFile()) root = path.dirname(real);
		} catch { /* The anchor still applies when permissions hide the path type. */ }
	}
	let facts = cache?.get(root);
	if (!facts) {
		let kata_project: string | null = null;
		const kata = readText(path.join(root, ".kata.toml"), FACT_BYTES, root);
		let kataUnavailable = kata === null;
		if (typeof kata === "string") try {
			const toml = Bun.TOML.parse(kata) as { project?: { name?: unknown } };
			if (typeof toml.project?.name === "string") kata_project = toml.project.name;
		} catch { kataUnavailable = true; }
		const markers = new Map<string, string | null>();
		facts = {
			project_keys: worktree ? [root, worktree.primary] : [root],
			remotes: git && repo ? gitRemotes(repo.common) : [],
			kata_project,
			...(kataUnavailable && { kataUnavailable: true as const }),
			markerExists: (relative, bridge) => {
				if (newRepo && Object.hasOwn(initMarkers, path.relative(root, path.resolve(root, relative)))) return true;
				let target = markers.get(relative);
				if (target === undefined) {
					const marker = canonicalExisting(path.resolve(root, relative));
					target = marker.exists ? marker.path : null;
					markers.set(relative, target);
				}
				if (target === null) return false;
				// Read the staged bytes, but test containment at the verified Kit location.
				// A link to that same copy from another project must still fail its test.
				if (bridge && isUnder(target, bridge.copy)) target = path.join(bridge.kit, path.relative(bridge.copy, target));
				return isUnder(target, root);
			},
		};
		cache?.set(root, facts);
	}
	return { ...facts, anchors, worktree, ...(denyAnchor && { deny_anchors: [denyAnchor] }) };
}
