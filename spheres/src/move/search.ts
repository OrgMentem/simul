import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { type Budget, type Hit, type LinkChange, dirIdentity, envPath, home, lstat, ompProfile, ordered, rebase, run } from "./common.ts";

const excludedDirs = [".git", "node_modules", "sessions", "blobs", "log", "logs", "cache", "caches", ".cache", "backup", "backups", ".backup", ".backups"];
export const generatedNames = ["node_modules", ".venv", "venv", "env", ".env", "target", "build", "dist", "out", "DerivedData", ".build", ".next", ".turbo", ".tox", ".nox", "__pycache__", "CMakeFiles"];
const excludedFiles = ["*.db*", "*.jsonl", "*.log*", "*.bak", "*.backup", "*~"];
const excludes = [...excludedDirs.flatMap(x => [`!**/${x}`, `!**/${x}/**`]), ...excludedFiles.map(x => `!${x}`)];
const manifests = ["package.json", "deno.json*", "bunfig.toml", "pyproject.toml", "uv.toml", "Pipfile*", "Cargo.toml", "go.mod", "go.work", "Makefile*", "Justfile", "justfile", "Taskfile*", "*.toml", "*.yaml", "*.yml", "Dockerfile*", "Containerfile*", "CMakeLists.txt", "CMakePresets.json", "pom.xml", "build.gradle*", "settings.gradle*", "*.csproj", "*.sln", ".env*", ".gitmodules", "AGENTS.md", "CLAUDE.md", "*.code-workspace"];

export interface Root { path: string; project?: boolean }
export function searchRoots(project: string, projects: string[], syncthing: string[], budget: Budget, originalProject = project): Root[] {
	const roots = new Map<string, Root>();
	function add(p: string, required: boolean, manifestsOnly?: boolean) {
		try {
			// Keep a symbolic link as a search item, not an unbounded directory to follow.
			const abs = envPath(p);
			const root = rebase(path.join(canonicalPath(path.dirname(abs)), path.basename(abs)), originalProject, project);
			if (!lstat(root)) { if (required) budget.mark(root); return; }
			if (!roots.has(root)) roots.set(root, { path: root, project: manifestsOnly });
		} catch { budget.mark(p); }
	}
	const h = home(), override = process.env.SIMUL_MOVE_SEARCH_ROOTS;
	if (override !== undefined) {
		const list: string[] = override.startsWith("[") ? JSON.parse(override) : override.split(path.delimiter).filter(Boolean);
		for (const p of list) add(envPath(p), true);
	} else {
		const support = path.join(h, "Library", "Application Support");
		for (const p of [process.env.XDG_CONFIG_HOME || path.join(h, ".config"), path.join(h, "Library", "LaunchAgents"),
			path.join(support, "obsidian"), path.join(h, ".local", "share", "chezmoi"), ompProfile(), path.join(h, "bin")]) add(p, false);
		try {
			for (const entry of fs.readdirSync(h, { withFileTypes: true })) {
				if (!budget.left) { budget.mark(h); break; }
				if (entry.name.startsWith(".") && (entry.isFile() || entry.isSymbolicLink())) add(path.join(h, entry.name), false);
			}
		} catch { budget.mark(h); }
	}
	for (const config of syncthing) add(config, false);
	add(project, true);
	for (const p of projects) if (!isUnder(p, project)) add(p, true, true);
	return [...roots.values()];
}

export function walk(roots: Root[], project: string, budget: Budget, visit: (file: string, kind: fs.Dirent | fs.BigIntStats) => void) {
	const visited = new Set<string>();
	for (const root of roots) {
		if (!budget.left) { budget.mark(root.path); continue; }
		try {
			const st = lstat(root.path);
			if (!st) { budget.mark(root.path); continue; }
			visit(root.path, st);
			if (!st.isDirectory()) continue;
			const pending = [root.path];
			while (pending.length && budget.left) {
				const dir = pending.pop()!;
				if (visited.has(dir)) continue;
				visited.add(dir);
				try {
					for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
						if (!budget.left) { budget.mark(root.path); break; }
						const file = path.join(dir, entry.name);
						try { visit(file, entry); } catch { budget.mark(file); }
						if (!entry.isDirectory() || excludedDirs.includes(entry.name)) continue;
						if (dir === project && generatedNames.includes(entry.name)) continue;
						pending.push(file);
					}
				} catch { budget.mark(dir); }
			}
			if (pending.length) budget.mark(root.path);
		} catch { budget.mark(root.path); }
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
	const parent = dirIdentity(path.dirname(file));
	if (!parent) return null;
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
	return { id: `link:${file}`, kind: "link", path: file, old, new: desired, target: { path: file, parent }, expected: old, desired };
}

export function searchReferences(roots: Root[], project: string, needles: string[], covered: Set<string>, budget: Budget): Hit[] {
	const hits = new Map<string, number>();
	const binary = Bun.which("rg");
	const options = ["--no-config", "--hidden", "--no-ignore", "--count-matches", "--fixed-strings", "--null", "--with-filename", "--max-filesize", "1M"];
	function include(file: string) {
		if (covered.has(file)) return false;
		if (!isUnder(file, project)) return true;
		const rel = path.relative(project, file).split("/");
		return rel.length <= 1 || !generatedNames.includes(rel[0]);
	}
	function rg(root: string, globs: string[], cwd?: string) {
		if (!binary) return;
		const where = path.resolve(cwd ?? "", root);
		if (!budget.left) { budget.mark(where); return; }
		const r = run([binary, ...options, ...globs.flatMap(g => ["--glob", g]), ...needles.flatMap(needle => ["-e", needle]), "--", root], budget.left, { cwd });
		if (r.status !== 0 && r.status !== 1) budget.mark(where);
		for (const m of (r.stdout || "").matchAll(/([^\0]+)\0(\d+)\r?\n/g)) {
			const file = path.resolve(cwd ?? "", m[1]);
			if (include(file)) hits.set(file, Number(m[2]));
		}
	}
	const regular = [], others = [];
	for (const { path: p, project: other } of roots) {
		if (!budget.left) { budget.mark(p); continue; }
		try {
			const st = lstat(p);
			if ((st?.isDirectory() || st?.isFile()) && p !== project) (other ? others : regular).push(p);
			else if (!st) budget.mark(p);
		} catch { budget.mark(p); }
	}
	if (binary) {
		const generated = generatedNames.map(name => `!/${name}/**`);
		const projectGlobs = [...excludes, ...generated], manifestGlobs = [...manifests, ...excludes];
		if (roots.some(root => root.path === project)) rg(".", projectGlobs, project);
		for (const root of regular) rg(root, excludes);
		for (const root of others) rg(root, manifestGlobs);
	} else {
		// Tern does not ship a standalone rg. Use the same limits on installations without it.
		const glob = (pattern: string) => new RegExp(`^${pattern.split("*").map(p => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join(".*")}$`);
		const wanted = manifests.map(glob), unwanted = excludedFiles.map(glob);
		const bytes = needles.map(needle => Buffer.from(needle));
		function read(paths: Root[], onlyManifests: boolean) {
			walk(paths, project, budget, (file, entry) => {
				if (!entry.isFile() || !include(file)) return;
				const name = path.basename(file);
				if (unwanted.some(re => re.test(name)) || (onlyManifests && !wanted.some(re => re.test(name)))) return;
				const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
				try {
					const st = fs.fstatSync(fd);
					if (!st.isFile() || !st.size || st.size > 1024 * 1024) return;
					const data = Buffer.allocUnsafe(st.size), n = fs.readSync(fd, data);
					const content = data.subarray(0, n);
					if (content.includes(0)) return;
					let count = 0;
					for (const needle of bytes) {
						for (let i = content.indexOf(needle); i >= 0; i = content.indexOf(needle, i + needle.length)) count++;
					}
					if (count) hits.set(file, count);
				} finally { fs.closeSync(fd); }
			});
		}
		read(roots.filter(r => r.path === project || !r.project), false);
		read(others.map(p => ({ path: p })), true);
	}
	if (process.env.SIMUL_MOVE_SEARCH_ROOTS === undefined) {
		if (!budget.left) budget.mark("crontab");
		else {
			const r = run(["crontab", "-l"], budget.left, { env: { ...process.env, LC_ALL: "C" } });
			if (r.status === 0) {
				const n = needles.reduce((count, needle) => count + r.stdout.split(needle).length - 1, 0);
				if (n) hits.set("crontab", n);
			} else if (!r.stderr?.includes("no crontab")) budget.mark("crontab");
		}
	}
	return ordered(hits.keys()).map(file => ({ file, lines: hits.get(file)! }));
}
