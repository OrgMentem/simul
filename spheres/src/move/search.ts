import * as fs from "node:fs";
import * as path from "node:path";
import type { SpawnSyncReturns } from "node:child_process";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { type Budget, type Hit, type LinkChange, cmp, dirIdentity, envPath, home, lstat, ompProfile, ordered, rebase, run } from "./common.ts";

const excludedDirs = [".git", "node_modules", "sessions", "blobs", "log", "logs", "cache", "caches", ".cache", "backup", "backups", ".backup", ".backups"];
const configStores = ["*-cache", "*_cache", "*-sessions", "*-session-files", "*-session-snapshots", "*-session-history",
	"*-session-store", "*-session-data", "session-files", "session-snapshots", "session-history", "session-store", "session-data"];
export const generatedNames = ["node_modules", ".venv", "venv", "env", ".env", "target", "build", "dist", "out", "DerivedData", ".build", ".next", ".turbo", ".tox", ".nox", "__pycache__", "CMakeFiles"];
const excludedFiles = ["*.db*", "*.sqlite*", "*.mdb", "*.ldb", "*.rdb", "*.sst", "*.duckdb", "*.jsonl", "*.ndjson", "*.log*", "*.bak", "*.backup", "*~"];
const binaryFiles = ["*.a", "*.o", "*.so", "*.dylib", "*.dll", "*.exe", "*.wasm", "*.pyc", "*.zip", "*.gz", "*.xz",
	"*.zst", "*.tar", "*.7z", "*.png", "*.jpg", "*.jpeg", "*.gif", "*.ico", "*.webp", "*.pdf", "*.woff", "*.woff2",
	"*.ttf", "*.otf", "*.mp3", "*.mp4", "*.mov"];
const glob = (pattern: string) => new RegExp(`^${pattern.split("*").map(p => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join(".*")}$`, "i");
const unwanted = [...excludedFiles, ...binaryFiles].map(glob);
const stores = configStores.map(glob);
const excludes = [...excludedDirs.flatMap(x => [`!**/${x}`, `!**/${x}/**`]), ...[...excludedFiles, ...binaryFiles].map(x => `!${x}`)];
const releaseName = /^v?\d+\.\d+(?:[.+-][\w.+-]+)?$/;
const manifests = ["package.json", "deno.json*", "bunfig.toml", "pyproject.toml", "uv.toml", "Pipfile*", "Cargo.toml", "go.mod", "go.work", "Makefile*", "Justfile", "justfile", "Taskfile*", "*.toml", "*.yaml", "*.yml", "Dockerfile*", "Containerfile*", "CMakeLists.txt", "CMakePresets.json", "pom.xml", "build.gradle*", "settings.gradle*", "*.csproj", "*.sln", ".env*", ".gitmodules", "AGENTS.md", "CLAUDE.md", "*.code-workspace"];

export interface Root { path: string; project?: boolean; crontab?: boolean; configuration?: boolean }
export function searchRoots(project: string, projects: string[], syncthing: string[], budget: Budget, originalProject = project): Root[] {
	const roots = new Map<string, Root>();
	function add(p: string, required: boolean, options?: Pick<Root, "project" | "configuration">) {
		try {
			// Keep a symbolic link as a search item, not an unbounded directory to follow.
			const abs = envPath(p);
			const root = rebase(path.join(canonicalPath(path.dirname(abs)), path.basename(abs)), originalProject, project);
			if (!lstat(root)) { if (required) budget.mark(root); return; }
			if (!roots.has(root)) roots.set(root, { path: root, ...options });
		} catch { budget.unread(p); }
	}
	const h = home(), override = process.env.SIMUL_MOVE_SEARCH_ROOTS;
	add(project, true);
	if (override !== undefined) {
		const list: string[] = override.startsWith("[") ? JSON.parse(override) : override.split(path.delimiter).filter(Boolean);
		for (const p of list) add(envPath(p), true);
	} else {
		const support = path.join(h, "Library", "Application Support");
		try {
			const entries = fs.readdirSync(h, { withFileTypes: true }).sort((a, b) => cmp(a.name, b.name));
			for (const entry of entries) {
				if (!budget.left) { budget.expire(h); break; }
				if (entry.name.startsWith(".") && (entry.isFile() || entry.isSymbolicLink())) add(path.join(h, entry.name), false);
			}
		} catch { budget.unread(h); }
		roots.set("crontab", { path: "crontab", crontab: true });
		add(path.join(h, "Library", "LaunchAgents"), false);
		for (const config of syncthing) add(config, false);
		add(path.join(h, ".local", "share", "chezmoi"), false);
		add(path.join(support, "obsidian"), false);
		add(path.join(h, "bin"), false);
	}
	if (override !== undefined) for (const config of syncthing) add(config, false);
	for (const p of projects) if (!isUnder(p, project)) add(p, true, { project: true });
	if (override === undefined) {
		add(process.env.XDG_CONFIG_HOME || path.join(h, ".config"), false, { configuration: true });
		add(ompProfile(), false, { configuration: true });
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

function skipConfigDir(file: string, name: string, active: string | undefined) {
	if (stores.some(re => re.test(name))) return true;
	if (active && name !== active && releaseName.test(name)) return true;
	return name.endsWith("venv") && !!lstat(path.join(file, "pyvenv.cfg"))?.isFile();
}

function ripgrepGlob(relative: string) {
	return relative.replace(/[?*[\]{}\\]/g, "\\$&");
}

export function walk(roots: Root[], project: string, budget: Budget, visit: (file: string, kind: fs.Dirent | fs.BigIntStats, root: Root) => void,
	referenceScan?: (file: string) => void) {
	const visited = new Set<string>(), history = path.join(ompProfile(), "terminal-sessions");
	for (const root of roots) {
		if (root.crontab || isUnder(root.path, history)) continue;
		if (!budget.left) { budget.expire(root.path); continue; }
		try {
			const st = lstat(root.path);
			if (!st) { budget.mark(root.path); continue; }
			visit(root.path, st, root);
			if (!st.isDirectory()) continue;
			const pending = [root.path];
			while (pending.length && budget.left) {
				const dir = pending.pop()!;
				if (visited.has(dir)) continue;
				visited.add(dir);
				try {
					const active = referenceScan && root.configuration && path.basename(dir) === "versions" ? activeRelease(dir) : undefined;
					const entries = fs.readdirSync(dir, { withFileTypes: true });
					if (!referenceScan) entries.sort((a, b) => cmp(a.name, b.name));
					for (const entry of entries) {
						if (!budget.left) { budget.expire(root.path); break; }
						const file = path.join(dir, entry.name);
						if (file === history) continue;
						try { visit(file, entry, root); } catch { budget.unread(file); }
						if (!entry.isDirectory() || excludedDirs.includes(entry.name.toLowerCase())) continue;
						if (dir === project && generatedNames.includes(entry.name)) continue;
						if (referenceScan && root.configuration && skipConfigDir(file, entry.name, active)) {
							referenceScan(file);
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

// This walk protects edits. The reference scan's content and directory filters do not apply.
export function scanEditRoots(roots: Root[], source: string, budget: Budget, repos: Set<string>,
	symlink: (file: string, root: Root) => void) {
	const visited = new Set<string>();
	for (const root of roots) {
		if (root.crontab || visited.has(root.path)) continue;
		if (!budget.left) { budget.expire(root.path); return; }
		try {
			const st = lstat(root.path);
			if (!st) { budget.mark(root.path); continue; }
			if (st.isSymbolicLink()) symlink(root.path, root);
			if (!st.isDirectory()) continue;
			const findRepos = root.path === source, pending = [root.path];
			while (pending.length) {
				const dir = pending.pop()!;
				if (visited.has(dir)) continue;
				if (!budget.left) { budget.expire(dir); return; }
				visited.add(dir);
				try {
					const entries = fs.readdirSync(dir, { withFileTypes: true });
					const children: string[] = [];
					for (let i = 0; i < entries.length; i++) {
						if ((i & 127) === 0 && !budget.left) { budget.expire(dir); return; }
						const entry = entries[i];
						if (findRepos && entry.name === ".git" && (entry.isDirectory() || entry.isFile() || entry.isSymbolicLink()))
							repos.add(dir);
						if (entry.isDirectory()) children.push(path.join(dir, entry.name));
						else if (entry.isSymbolicLink()) {
							const file = path.join(dir, entry.name);
							try { symlink(file, root); } catch { budget.unread(dir); }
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
function resolveLink(base: string, raw: string, from: string, future?: string, track = future === undefined): LinkRoute | null {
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
		const st = future && isUnder(next, from) ? undefined : lstat(physical);
		if (st?.isSymbolicLink()) {
			if (++followed > 40) return null;
			const target = fs.readlinkSync(physical);
			if (through && !through.portal && isUnder(next, root)) {
				const end = resolveLink(dir, target, from, future, false);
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

export function linkChange(file: string, from: string, to: string): LinkChange | null {
	const old = fs.readlinkSync(file);
	const resolved = resolveLink(path.dirname(file), old, from);
	if (!resolved) return null;
	const inside = isUnder(resolved.destination, from);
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

export function searchReferences(roots: Root[], project: string, needles: string[], covered: Set<string>, budget: Budget): Hit[] {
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
	function failed(result: SpawnSyncReturns<string>, root: string, cwd?: string) {
		if ((result.error as NodeJS.ErrnoException | undefined)?.code === "ETIMEDOUT" || result.signal === "SIGKILL") budget.expire(root);
		else if (result.status !== 0 && result.status !== 1) {
			const errors = result.stderr?.matchAll(/^rg: (.*): (?:Permission denied|Operation not permitted|Input\/output error|Is a directory)\b/gm);
			let unreadable = false;
			if (errors) for (const [, file] of errors) {
				budget.unread(path.resolve(cwd ?? "", file));
				unreadable = true;
			}
			if (!unreadable) budget.mark(root);
		}
	}
	// Use the same file and time bounds when Tern has no standalone rg.
	const wanted = binary ? [] : manifests.map(glob);
	const bytes = binary ? [] : needles.map(needle => Buffer.from(needle)), maxBytes = 1024 * 1024;
	let data: Buffer | undefined;
	function read(file: string, entry: fs.Dirent | fs.BigIntStats, root: Root) {
		if (!entry.isFile() || !include(file)) return;
		const name = path.basename(file);
		if (unwanted.some(re => re.test(name)) || (root.project && !wanted.some(re => re.test(name)))) return;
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
	for (const root of roots) {
		if (isUnder(root.path, history)) continue;
		if (!budget.left) { budget.expire(root.path); continue; }
		if (root.crontab) {
			const r = run(["crontab", "-l"], budget.left, { env });
			if (r.status === 0) {
				const n = needles.reduce((count, needle) => count + r.stdout.split(needle).length - 1, 0);
				if (n) hits.set(root.path, n);
			} else if (!r.stderr?.includes("no crontab")) failed(r, root.path);
		} else if (binary) {
			try {
				const st = lstat(root.path);
				if (!st) { budget.mark(root.path); continue; }
				if (!st.isDirectory() && !st.isFile()) continue;
				if (st.isFile() && (!include(root.path) || unwanted.some(re => re.test(path.basename(root.path))))) continue;
				const cwd = st.isDirectory() ? root.path : undefined;
				const globs = (root.project ? manifests : []).flatMap(glob => ["--iglob", glob]);
				if (cwd && root.configuration) {
					walk([root], project, budget, () => {}, file => {
						const match = ripgrepGlob(path.relative(cwd, file));
						globs.push("--glob", `!/${match}`, "--glob", `!/${match}/**`);
					});
				}
				if (cwd && isUnder(history, cwd)) globs.push("--glob", `!/${ripgrepGlob(path.relative(cwd, history))}/**`);
				if (cwd === project) for (const name of generatedNames) globs.push("--glob", `!/${name}/**`);
				for (const g of excludes) globs.push("--iglob", g);
				if (!budget.left) { budget.expire(root.path); continue; }
				const r = run([binary, ...options, ...globs, ...needles.flatMap(needle => ["-e", needle]),
					"--", cwd ? "." : root.path], budget.left, { cwd, env });
				failed(r, root.path, cwd);
				for (const m of (r.stdout || "").matchAll(/([^\0]+)\0(\d+)\r?\n/g)) {
					const file = path.resolve(cwd ?? "", m[1]);
					if (include(file)) hits.set(file, Number(m[2]));
				}
			} catch { budget.unread(root.path); }
		} else walk([root], project, budget, read, () => {});
	}
	return ordered(hits.keys()).map(file => ({ file, lines: hits.get(file)! }));
}
