import * as fs from "node:fs";
import * as path from "node:path";
import type { SpawnSyncReturns } from "node:child_process";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { type Budget, type Hit, type LinkChange, cmp, dirIdentity, envPath, home, lstat, managedDirectoryNames, ompProfile, ordered, pythonVenvLabel, rebase, run } from "./common.ts";

const excludedDirs = [".git", "node_modules", "sessions", "blobs", "log", "logs", "cache", "caches", ".cache", "backup", "backups", ".backup", ".backups",
	"indexeddb", "code cache", "gpucache"];
const configStores = ["*-cache", "*_cache", "*-sessions", "*-session-files", "*-session-snapshots", "*-session-history",
	"*-session-store", "*-session-data", "session-files", "session-snapshots", "session-history", "session-store", "session-data"];
export const generatedNames = ["node_modules", ".venv", "venv", "env", ".env", "target", "build", "dist", "out", "DerivedData", ".build", ".next", ".turbo", ".tox", ".nox", "__pycache__", "CMakeFiles"];
const excludedFiles = ["*.db*", "*.sqlite*", "*.mdb", "*.ldb", "*.rdb", "*.sst", "*.duckdb", "*.jsonl", "*.ndjson", "*.log*", "*.bak", "*.backup", "*~"];
const binaryFiles = ["*.a", "*.o", "*.so", "*.dylib", "*.dll", "*.exe", "*.wasm", "*.pyc", "*.zip", "*.gz", "*.xz",
	"*.zst", "*.tar", "*.7z", "*.png", "*.jpg", "*.jpeg", "*.gif", "*.ico", "*.webp", "*.pdf", "*.woff", "*.woff2",
	"*.ttf", "*.otf", "*.mp3", "*.mp4", "*.mov"];
function glob(patterns: readonly string[]) {
	return new RegExp(`^(?:${patterns.map(pattern => pattern.split("*").map(p => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join(".*")).join("|")})$`, "i");
}
const unwanted = glob([...excludedFiles, ...binaryFiles]);
const stores = glob(configStores);
const excludes = [...excludedDirs.flatMap(x => [`!**/${x}`, `!**/${x}/**`]), ...[...excludedFiles, ...binaryFiles].map(x => `!${x}`)];
const releaseName = /^v?\d+\.\d+(?:[.+-][\w.+-]+)?$/;
const manifests = ["package.json", "deno.json*", "bunfig.toml", "pyproject.toml", "uv.toml", "Pipfile*", "Cargo.toml", "go.mod", "go.work", "Makefile*", "Justfile", "justfile", "Taskfile*", "*.toml", "*.yaml", "*.yml", "Dockerfile*", "Containerfile*", "CMakeLists.txt", "CMakePresets.json", "pom.xml", "build.gradle*", "settings.gradle*", "*.csproj", "*.sln", ".env*", ".gitmodules", "AGENTS.md", "CLAUDE.md", "*.code-workspace"];
const manifestNames = glob(manifests);

export interface Root { path: string; project?: boolean; crontab?: boolean; configuration?: boolean }
export function searchRoots(project: string, projects: string[], syncthing: string[], budget: Budget, originalProject = project): Root[] {
	const roots = new Map<string, Root>();
	function add(p: string, options?: Pick<Root, "project" | "configuration">) {
		try {
			// Keep a symbolic link as a search item, not an unbounded directory to follow.
			const abs = envPath(p);
			const root = rebase(path.join(canonicalPath(path.dirname(abs)), path.basename(abs)), originalProject, project);
			if (!lstat(root)) { if (root === project) budget.mark(root); return; }
			if (!roots.has(root)) roots.set(root, { path: root, ...options });
		} catch { budget.unread(p); }
	}
	const h = home(), override = process.env.SIMUL_MOVE_SEARCH_ROOTS;
	add(project);
	if (override !== undefined) {
		const list: string[] = override.startsWith("[") ? JSON.parse(override) : override.split(path.delimiter).filter(Boolean);
		for (const p of list) add(envPath(p));
	} else {
		const support = path.join(h, "Library", "Application Support");
		try {
			const entries = fs.readdirSync(h, { withFileTypes: true }).sort((a, b) => cmp(a.name, b.name));
			for (const entry of entries) {
				if (!budget.left) { budget.expire(h); break; }
				if (entry.name.startsWith(".") && (entry.isFile() || entry.isSymbolicLink())) add(path.join(h, entry.name));
			}
		} catch { budget.unread(h); }
		roots.set("crontab", { path: "crontab", crontab: true });
		add(path.join(h, "Library", "LaunchAgents"));
		for (const config of syncthing) add(config);
		add(path.join(h, ".local", "share", "chezmoi"));
		add(path.join(support, "obsidian"));
		add(path.join(h, "bin"));
	}
	if (override !== undefined) for (const config of syncthing) add(config);
	for (const p of projects) if (!isUnder(p, project)) add(p, { project: true });
	if (override === undefined) {
		add(process.env.XDG_CONFIG_HOME || path.join(h, ".config"), { configuration: true });
		add(ompProfile(), { configuration: true });
	}
	return [...roots.values()];
}

// Search the selected release, not the old copies in an installation archive.
function activeRelease(archive: string) {
	const current = path.join(path.dirname(archive), "current");
	if (!lstat(current)?.isSymbolicLink()) return undefined;
	const selected = path.resolve(path.dirname(current), fs.readlinkSync(current)), name = path.basename(selected);
	if (path.dirname(selected) !== archive || !releaseName.test(name)) return undefined;
	return lstat(selected)?.isDirectory() ? name : undefined;
}

function skipConfigDir(name: string, active: string | undefined) {
	return stores.test(name) || (active && name !== active && releaseName.test(name));
}

function ripgrepGlob(relative: string) {
	return relative.replace(/[?*[\]{}\\]/g, "\\$&");
}

export function walk(roots: Root[], project: string, budget: Budget, visit: (file: string, kind: fs.Dirent | fs.BigIntStats, root: Root) => void,
	referenceScan?: { onPruned?: (file: string) => void; acceptName?: (name: string) => boolean }) {
	const visited = new Set<string>(), history = path.join(ompProfile(), "terminal-sessions");
	for (const root of roots) {
		if (root.crontab || isUnder(root.path, history)) continue;
		try {
			const st = lstat(root.path);
			if (!st) { if (root.path === project) budget.mark(root.path); continue; }
			if (!budget.left) { budget.expire(root.path); continue; }
			visit(root.path, st, root);
			if (!st.isDirectory()) continue;
			const pending = [root.path];
			while (pending.length && budget.left) {
				const dir = pending.pop()!;
				if (visited.has(dir)) continue;
				visited.add(dir);
				try {
					const name = path.basename(dir);
					if (dir !== project && Object.hasOwn(managedDirectoryNames, name)) {
						if (referenceScan) { budget.skipped.add(name); referenceScan.onPruned?.(dir); }
						continue;
					}
					const active = referenceScan && root.configuration && name === "versions" ? activeRelease(dir) : undefined;
					const entries = fs.readdirSync(dir, { withFileTypes: true });
					if (referenceScan && dir !== project && entries.some(entry => entry.name === "pyvenv.cfg" && entry.isFile())) {
						budget.skipped.add(pythonVenvLabel);
						referenceScan.onPruned?.(dir);
						continue;
					}
					if (!referenceScan) entries.sort((a, b) => cmp(a.name, b.name));
					for (const entry of entries) {
						if (!budget.left) { budget.expire(root.path); break; }
						if (entry.isFile() && referenceScan?.acceptName && !referenceScan.acceptName(entry.name)) continue;
						const file = path.join(dir, entry.name);
						if (file === history) continue;
						try { visit(file, entry, root); } catch { budget.unread(file); }
						if (!entry.isDirectory() || excludedDirs.includes(entry.name.toLowerCase())) continue;
						if (dir === project && generatedNames.includes(entry.name)) continue;
						if (referenceScan && root.configuration && skipConfigDir(entry.name, active)) {
							referenceScan.onPruned?.(file);
							continue;
						}
						pending.push(file);
					}
				} catch { budget.unread(dir); }
			}
			if (pending.length) budget.expire(root.path);
		} catch { budget.unread(root.path); }
	}
}

// Scan the entire source. In other roots, tool-managed trees are not edit targets.
export function scanEditRoots(roots: Root[], source: string, budget: Budget, repos: Set<string>,
	symlink: (file: string, root: Root) => void, venv: (dir: string) => void, manifestIndex?: Map<string, string[]>) {
	const visited = new Set<string>();
	for (const root of roots) {
		if (root.crontab) continue;
		if (visited.has(root.path)) {
			if (root.project && manifestIndex) {
				for (const dir of manifestIndex.keys()) {
					if (isUnder(root.path, dir)) { manifestIndex.set(root.path, []); break; }
				}
			}
			continue;
		}
		try {
			const st = lstat(root.path);
			if (!st) { if (root.path === source) budget.mark(root.path); continue; }
			if (!budget.left) { budget.expire(root.path); return; }
			if (st.isSymbolicLink()) symlink(root.path, root);
			if (!st.isDirectory()) continue;
			const findRepos = root.path === source, pending = [root.path];
			// Reuse the names only when this walk covers the whole manifest root.
			let indexed: string[] | undefined;
			if (manifestIndex && root.project && !roots.some(other => !other.project && !other.crontab &&
				(isUnder(other.path, root.path) || isUnder(root.path, other.path)))) {
				indexed = [];
				manifestIndex.set(root.path, indexed);
			}
			while (pending.length) {
				const dir = pending.pop()!;
				if (visited.has(dir)) continue;
				if (!budget.left) { budget.expire(dir); return; }
				visited.add(dir);
				try {
					if (!findRepos) {
						const name = path.basename(dir);
						if (Object.hasOwn(managedDirectoryNames, name)) { budget.skipped.add(name); continue; }
					}
					const entries = fs.readdirSync(dir, { withFileTypes: true });
					if (!findRepos && entries.some(entry => entry.name === "pyvenv.cfg" && entry.isFile())) {
						budget.skipped.add(pythonVenvLabel);
						venv(dir);
						continue;
					}
					const children: string[] = [];
					let includeManifests: boolean | undefined;
					for (let i = 0; i < entries.length; i++) {
						if ((i & 127) === 0 && !budget.left) { budget.expire(dir); return; }
						const entry = entries[i];
						if (findRepos && entry.name === ".git" && (entry.isDirectory() || entry.isFile() || entry.isSymbolicLink()))
							repos.add(dir);
						if (entry.isDirectory()) children.push(path.join(dir, entry.name));
						else if (entry.isSymbolicLink()) {
							const file = path.join(dir, entry.name);
							try { symlink(file, root); } catch { budget.unread(dir); }
						} else if (indexed && entry.isFile() && manifestNames.test(entry.name) && !unwanted.test(entry.name)) {
							includeManifests ??= dir === root.path || !path.relative(root.path, dir).split(path.sep)
								.some(name => excludedDirs.includes(name.toLowerCase()));
							if (includeManifests) indexed.push(path.join(dir, entry.name));
						}
					}
					children.sort((a, b) => cmp(b, a));
					for (const child of children) pending.push(child);
				} catch { budget.unread(dir); }
			}
		} catch { budget.unread(root.path); }
	}
}

// Resolve each link before consuming the next "..". Preserve the first address through
// the source as well: the final target can be outside, through a portal in the source.
interface LinkRoute { destination: string; through?: { path: string; tail: string; portal: boolean } }
function resolveLink(base: string, raw: string, from: string, future?: string, track = future === undefined,
	projected?: ReadonlyMap<string, string>, followedLink?: (file: string) => void): LinkRoute | null {
	let dir = path.isAbsolute(raw) ? "/" : base, followed = 0;
	let through: LinkRoute["through"];
	const pending = raw.split("/").reverse(), root = future ?? from;
	while (pending.length) {
		const part = pending.pop()!;
		if (!part || part === ".") continue;
		if (part === "..") { dir = path.dirname(dir); continue; }
		const next = path.join(dir, part);
		if (track && !through && isUnder(next, root))
			through = { path: next, tail: pending.length ? `/${[...pending].reverse().join("/")}` : "", portal: false };
		const physical = future ? rebase(next, future, from) : next;
		const projectedText = projected?.get(next);
		const st = projectedText !== undefined || (future && isUnder(next, from)) ? undefined : lstat(physical);
		if (projectedText !== undefined || st?.isSymbolicLink()) {
			if (++followed > 40) return null;
			if (projectedText !== undefined) followedLink?.(next);
			const target = projectedText ?? fs.readlinkSync(physical);
			if (through && !through.portal && isUnder(next, root)) {
				const end = resolveLink(dir, target, from, future, false, projected);
				through.portal = end !== null && !isUnder(end.destination, root);
			}
			if (path.isAbsolute(target)) dir = "/";
			pending.push(...target.split("/").reverse());
		} else {
			if (st && !st.isDirectory() && pending.length) return null;
			if (!st && pending.includes("..")) return null;
			dir = next;
		}
	}
	return { destination: dir, through };
}

export function linkTargetAfterMove(file: string, target: string, from: string, to: string, projected?: ReadonlyMap<string, string>): string | undefined {
	return resolveLink(path.dirname(rebase(file, from, to)), target, from, to, false, projected)?.destination;
}

export function linkTargetBeforeMove(file: string, target: string, from: string): string | undefined {
	return resolveLink(path.dirname(file), target, from)?.destination;
}

/** Collect approved links on a route, starting with the last link it needs. */
export function projectedRelays(file: string, raw: string, destination: string, projected: ReadonlyMap<string, string>,
	move?: { from: string; to: string }): string[] {
	const links: string[] = [];
	const base = path.dirname(move ? rebase(file, move.from, move.to) : file);
	const resolved = resolveLink(base, raw, move?.from ?? "/", move?.to, false, projected, link => links.push(link));
	return resolved?.destination === destination ? links.reverse() : [];
}

export function linkChange(file: string, from: string, to: string): LinkChange | null {
	const old = fs.readlinkSync(file);
	const resolved = resolveLink(path.dirname(file), old, from);
	if (!resolved) return null;
	let inside = isUnder(resolved.destination, from);
	if (!inside && !resolved.through) {
		// A volume that ignores case reaches the folder through another spelling of its name.
		const fold = (p: string) => `${p.normalize("NFC").toLowerCase()}/`;
		if (fold(resolved.destination).startsWith(fold(from))) {
			resolved.destination = canonicalPath(resolved.destination);
			inside = isUnder(resolved.destination, from);
		}
	}
	if (!inside && !resolved.through && (path.isAbsolute(old) || !isUnder(file, from))) return null;
	const nextFile = rebase(file, from, to), nextTarget = rebase(resolved.destination, from, to);
	const portal = inside ? undefined : resolved.through;
	const nextAddress = portal?.portal ? rebase(portal.path, from, to) : nextTarget;
	const tail = portal?.portal ? portal.tail : "";
	const desired = (path.isAbsolute(old) ? nextAddress : path.relative(path.dirname(nextFile), nextAddress) || ".") + tail;
	if (old === desired || (!path.isAbsolute(old) && resolveLink(path.dirname(nextFile), old, from, to)?.destination === nextTarget)) return null;
	const parent = dirIdentity(path.dirname(file));
	if (!parent) throw new Error(`The parent of ${file} changed during edit discovery`);
	return { id: `link:${file}`, kind: "link", path: file, old, new: desired, target: { path: file, parent }, expected: old, desired };
}

// What a move can break lives outside the folder, so the search looks there
// first and in the folder last: the folder's files move with it. Single files
// and small folders go first, so the time they leave passes to the larger
// roots after them; each root gets an equal part of the time still left.
function searchRank(root: Root, project: string) {
	if (root.path === project) return 5;
	if (root.project) return 4;
	if (root.configuration) return 3;
	if (root.crontab) return 1;
	try { return lstat(root.path)?.isDirectory() ? 2 : 0; } catch { return 2; }
}

// A dotfile at the top of the project, a file in a tool's settings folder, or
// a settings or manifest file anywhere in it can stop working at the new
// place. Other files inside keep the old path as history: the plan counts them.
const settingsFolders: Readonly<Record<string, true>> = { ".agents": true, ".claude": true, ".config": true, ".cursor": true,
	".devcontainer": true, ".github": true, ".gitlab": true, ".idea": true, ".omp": true, ".vscode": true, ".zed": true };
const settingsNames = /(?:^|[._-])(?:config|settings|conf)(?:[._-]|$)/i;
function settingsFile(file: string, project: string) {
	const rel = path.relative(project, file).split(path.sep), name = rel[rel.length - 1];
	return (rel.length === 1 ? name.startsWith(".") : Object.hasOwn(settingsFolders, rel[0])) || manifestNames.test(name) || settingsNames.test(name);
}

export interface References { found: Hit[]; inside: Hit[] }

export function searchReferences(roots: Root[], project: string, needles: string[], covered: Set<string>, budget: Budget,
	manifestIndex?: ReadonlyMap<string, string[]>): References {
	const hits = new Map<string, number>();
	const binary = Bun.which("rg"), history = path.join(ompProfile(), "terminal-sessions");
	const options = ["--no-config", "--hidden", "--no-ignore", "--count-matches", "--fixed-strings", "--null", "--with-filename", "--max-filesize", "1M"];
	const env = { ...process.env, LC_ALL: "C" };
	function include(file: string) {
		if (covered.has(file) || isUnder(file, history)) return false;
		if (!isUnder(file, project)) return true;
		const rel = path.relative(project, file).split("/");
		return rel.length <= 1 || !generatedNames.includes(rel[0]);
	}
	function failed(slice: Budget, result: SpawnSyncReturns<string>, root: string, cwd?: string) {
		if ((result.error as NodeJS.ErrnoException | undefined)?.code === "ETIMEDOUT" || result.signal === "SIGKILL") slice.expire(root);
		else if (result.status !== 0 && result.status !== 1) {
			const errors = result.stderr?.matchAll(/^rg: (.*): (?:Permission denied|Operation not permitted|Input\/output error|Is a directory)\b/gm);
			let unreadable = false;
			if (errors) for (const [, file] of errors) {
				slice.unread(path.resolve(cwd ?? "", file));
				unreadable = true;
			}
			if (!unreadable) slice.mark(root);
		}
	}
	// Use the same file and time bounds when Tern has no standalone rg.
	const bytes = binary ? [] : needles.map(needle => Buffer.from(needle)), maxBytes = 1024 * 1024;
	let data: Buffer | undefined;
	function read(file: string) {
		if (!include(file)) return;
		const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		try {
			const st = fs.fstatSync(fd);
			if (!st.isFile() || !st.size || st.size > maxBytes) return;
			data ??= Buffer.allocUnsafe(maxBytes);
			const n = fs.readSync(fd, data, 0, st.size);
			const content = data.subarray(0, n);
			if (content.includes(0)) return;
			let count = 0;
			for (const needle of bytes) {
				for (let i = content.indexOf(needle); i >= 0; i = content.indexOf(needle, i + needle.length)) count++;
			}
			if (count) hits.set(file, count);
		} finally { fs.closeSync(fd); }
	}
	function searchRoot(root: Root, slice: Budget) {
		if (root.crontab) {
			if (!slice.left) { slice.expire(root.path); return; }
			const r = run(["crontab", "-l"], slice.left, { env });
			if (r.status === 0) {
				const n = needles.reduce((count, needle) => count + r.stdout.split(needle).length - 1, 0);
				if (n) hits.set(root.path, n);
			} else if (!r.stderr?.includes("no crontab")) failed(slice, r, root.path);
		} else if (binary) {
			try {
				const st = lstat(root.path);
				if (!st) { if (root.path === project) slice.mark(root.path); return; }
				if (!st.isDirectory() && !st.isFile()) return;
				if (st.isFile() && (!include(root.path) || unwanted.test(path.basename(root.path)))) return;
				const cwd = st.isDirectory() ? root.path : undefined;
				const globs = (root.project ? manifests : []).flatMap(glob => ["--iglob", glob]);
				if (cwd) {
					let skipRoot = false;
					walk([root], project, slice, () => {}, { onPruned(file) {
						if (file === cwd) { skipRoot = true; return; }
						const match = ripgrepGlob(path.relative(cwd, file));
						globs.push("--glob", `!/${match}`, "--glob", `!/${match}/**`);
					} });
					if (skipRoot) return;
				}
				if (cwd && isUnder(history, cwd)) globs.push("--glob", `!/${ripgrepGlob(path.relative(cwd, history))}/**`);
				if (cwd === project) for (const name of generatedNames) globs.push("--glob", `!/${name}/**`);
				for (const g of excludes) globs.push("--iglob", g);
				if (!slice.left) { slice.expire(root.path); return; }
				const r = run([binary, ...options, ...globs, ...needles.flatMap(needle => ["-e", needle]),
					"--", cwd ? "." : root.path], slice.left, { cwd, env });
				failed(slice, r, root.path, cwd);
				for (const m of (r.stdout || "").matchAll(/([^\0]+)\0(\d+)\r?\n/g)) {
					const file = path.resolve(cwd ?? "", m[1]);
					if (include(file)) hits.set(file, Number(m[2]));
				}
			} catch { slice.unread(root.path); }
		} else {
			const indexed = manifestIndex?.get(root.path);
			if (indexed) {
				for (const file of indexed) {
					if (!slice.left) { slice.expire(root.path); break; }
					try { read(file); } catch (error) {
						if ((error as NodeJS.ErrnoException).code !== "ENOENT") slice.unread(file);
					}
				}
				return;
			}
			const acceptName = (name: string) => !unwanted.test(name) && (!root.project || manifestNames.test(name));
			walk([root], project, slice, (file, entry) => {
				if (entry.isFile() && (file !== root.path || acceptName(path.basename(file)))) read(file);
			}, { acceptName });
		}
	}
	const order = roots.filter(root => !isUnder(root.path, history))
		.map((root, i) => ({ root, i, rank: searchRank(root, project) }))
		.sort((a, b) => a.rank - b.rank || a.i - b.i);
	order.forEach(({ root }, i) => {
		const slice = budget.share(order.length - i);
		try { searchRoot(root, slice); } finally { budget.merge(slice); }
	});
	const references: References = { found: [], inside: [] };
	for (const file of ordered(hits.keys())) {
		const hit = { file, lines: hits.get(file)! };
		(isUnder(file, project) && !settingsFile(file, project) ? references.inside : references.found).push(hit);
	}
	return references;
}
