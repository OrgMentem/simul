import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { ANY_PROJECT, mergeProject, type ProjectPolicy, type SpheresFile } from "./spheres-file.ts";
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
const OVNFS_BYTES = 4 * 1024 * 1024;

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
	/** In an ovnfs checkout, the same place in the folder it was opened on. */
	source?: string;
	/**
	 * In a worktree whose gitdir is gone, the same place in the primary checkout that its `.git` file still names,
	 * for the path and for its ovnfs source. Unverified, so it only keeps a project deny: it never places the path or grants an allow.
	 */
	denyAnchors?: string[];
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

/**
 * The place of `p` in the folder that its ovnfs checkout was opened on, from ovnfs's own state file; null for
 * any other path. The state is the only evidence: a name or a file in the checkout could claim another folder.
 */
export function ovnfsSource(p: string, mount: string, sources: ReadonlyMap<string, string>): string | null {
	if (p === mount || !isUnder(p, mount)) return null;
	const [name, ...rest] = path.relative(mount, p).split("/");
	const source = sources.get(name);
	return source === undefined || isUnder(source, mount) ? null : path.join(source, ...rest);
}

/** The source folder of each checkout in an ovnfs state file, by checkout name. */
export function ovnfsSources(text: string): Map<string, string> {
	const out = new Map<string, string>();
	try {
		const state = JSON.parse(text);
		const rows = (x: unknown): Record<string, unknown>[] => Array.isArray(x) ? x.filter(row => typeof row === "object" && row !== null) : [];
		const dirs = new Map<unknown, string>();
		for (const { id, dir } of rows(state?.bases)) if (typeof id === "string" && typeof dir === "string" && dir.startsWith("/")) dirs.set(id, path.resolve(dir));
		for (const { name, base } of rows(state?.checkouts)) {
			const dir = dirs.get(base);
			if (typeof name === "string" && dir !== undefined) out.set(name, dir);
		}
	} catch { /* Text that is not JSON names no source. */ }
	return out;
}

let ovnfsState: { file: string; stamp: string; sources: Map<string, string> } | undefined;

/** ovnfsSource with this machine's ovnfs folders; null also when the source folder is gone. */
function checkoutSource(real: string): string | null {
	const env = process.env, home = os.homedir();
	const file = path.join(env.OVNFS_STATE || path.join(env.XDG_STATE_HOME || path.join(home, ".local", "state"), "ovnfs"), "state.json");
	let info: fs.Stats;
	// Without a state that can be read, the checkout keeps its own spheres and denies.
	try { info = fs.statSync(file); } catch { return null; }
	const stamp = `${info.ino} ${info.size} ${info.mtimeMs}`;
	if (ovnfsState?.file !== file || ovnfsState.stamp !== stamp) {
		const text = readText(file, OVNFS_BYTES);
		if (typeof text !== "string") return null;
		ovnfsState = { file, stamp, sources: ovnfsSources(text) };
	}
	const raw = path.resolve(env.OVNFS_MOUNT || path.join(home, "checkouts"));
	// Only the parent is resolved: this spelling asks the mount nothing.
	let mount = path.join(canonicalPath(path.dirname(raw)), path.basename(raw));
	if (!isUnder(real, mount)) {
		// Only a linked mount can hold the path: its target is the part before a checkout's name, and no
		// checkout's source lies in the mount. So a source folder named as its checkout asks nothing.
		const { sources } = ovnfsState, parts = real.split("/");
		if (!parts.some((part, i) => {
			const source = sources.get(part);
			return source !== undefined && !isUnder(source, parts.slice(0, i).join("/") || "/");
		})) return null;
		// Not kept: a failed call or a new target must not decide for the whole session.
		mount = canonicalPath(raw);
		if (!isUnder(real, mount)) return null;
	}
	const root = ovnfsSource(path.join(mount, path.relative(mount, real).split("/")[0]), mount, ovnfsState.sources);
	if (root === null) return null;
	try {
		if (!fs.statSync(root).isDirectory()) return null;
	} catch { return null; }
	return canonicalPath(ovnfsSource(real, mount, ovnfsState.sources)!);
}

/**
 * The path itself (symlinks resolved); in a linked git worktree, the same place in the primary checkout; and in
 * an ovnfs checkout, the anchors of the same place in its source folder.
 */
export function anchorsFor(p: string): Anchors {
	return anchorsOfCanonical(canonicalPath(p));
}

/** anchorsFor for a path already through canonicalPath. */
export function anchorsOfCanonical(first: string): Anchors {
	const own = gitAnchors(first);
	const source = checkoutSource(first);
	if (source === null) return own;
	const from = gitAnchors(source);
	return { ...own, source, anchors: [...new Set([...own.anchors, ...from.anchors])], denyAnchors: [...(own.denyAnchors ?? []), ...(from.denyAnchors ?? [])] };
}

function gitAnchors(first: string): Anchors {
	const repo = repository(existingDir(first));
	const worktree = repo?.worktree ?? null;
	const link = worktree ?? repo?.stale;
	if (!link) return { anchors: [first], worktree: null, repo };
	// A folder in the worktree can be a link in the primary checkout, even above a missing suffix.
	const primary = first === link.top ? link.primary : canonicalPath(path.join(link.primary, path.relative(link.top, first)));
	if (!worktree) return { anchors: [first], worktree: null, repo, denyAnchors: [primary] };
	return { anchors: [first, primary], worktree, repo };
}

/** The spheres file with sphere paths through canonicalPath, so links on either side compare equal. */
export function canonicalSpheresFile(r: SpheresFile): SpheresFile {
	if (!r.present) return r;
	const file = {
		...r,
		spheres: r.spheres.map(d => ({
			...d, projects_folder: d.projects_folder === null ? null : canonicalPath(d.projects_folder),
			auto_adds: d.auto_adds.map(a => a.kind === "folder" ? { ...a, value: canonicalPath(a.value) } : a),
		})),
		placements: Object.fromEntries(Object.entries(r.placements).reverse().map(([p, value]) => [canonicalPath(p), value])),
		projects: canonicalProjects(r),
		issues: r.issues.map(issue => issue.project === undefined || issue.project === ANY_PROJECT ? issue : { ...issue, project: canonicalPath(issue.project) }),
	};
	if (r.projectRows) delete file.projectRows;
	return file;
}

/** Two spellings of one project folder unite denies and bundle paths in file order. */
function canonicalProjects({ projects, projectRows }: Extract<SpheresFile, { present: true }>): Record<string, ProjectPolicy> {
	const out: Record<string, ProjectPolicy> = Object.create(null);
	const keys = projectRows && new Map<string, string>();
	for (const [p, entry] of projectRows ?? Object.entries(projects)) {
		const key = keys?.get(p) ?? canonicalPath(p);
		keys?.set(p, key);
		out[key] = mergeProject(out[key], entry);
	}
	return out;
}

type RootFacts = Omit<ProjectFacts, "anchors" | "project_keys"> & { kataUnavailable?: true };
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

/** The project root of a path outside Git: the folder itself, or the folder of a file. */
function plainRoot(real: string): string {
	try {
		if (fs.statSync(real, { throwIfNoEntry: false })?.isFile()) return path.dirname(real);
	} catch { /* The anchor still applies when permissions hide the path type. */ }
	return real;
}

export function projectFacts(p: string, cache?: FactsCache, git = true, newRepo = false): ProjectFacts & { worktree: Anchors["worktree"]; kataUnavailable?: true } {
	const real = canonicalPath(p);
	const { anchors, repo, worktree, denyAnchors, source }: Anchors = newRepo ? { anchors: [real], repo: null, worktree: null } : anchorsOfCanonical(real);
	const root = repo?.top ?? plainRoot(real);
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
	// Outside the cache: a checkout's name can come back with another source. The source comes before a primary
	// checkout, because a worktree copied inside the checkout still names the source's primary checkout.
	const keys = [root];
	if (source !== undefined) {
		// The checkout's root has no source when a repository around the mount holds a checkout without Git.
		const sourceRoot = checkoutSource(root) ?? checkoutSource(plainRoot(real)) ?? source;
		const from = gitAnchors(sourceRoot);
		keys.push(from.repo?.top ?? sourceRoot, ...(from.worktree ? [from.worktree.primary] : []));
	}
	if (worktree) keys.push(worktree.primary);
	return { ...facts, project_keys: [...new Set(keys)], anchors, worktree, ...(denyAnchors?.length && { deny_anchors: denyAnchors }) };
}
