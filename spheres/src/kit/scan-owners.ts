import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { isMap } from "../spheres-file.ts";
import { discoveryEnv, discoveryLimit, isolatedCommand } from "./discovery-isolation.ts";
import { KitRefusal } from "./engine/disk";
import type { KitNotice, KitOwner } from "./types.ts";

type Managed = { absolute: string; sourceAbsolute: string; sourceRelative: string };
const ownerMaps = new Map<string, { until: number; rows: Map<string, Managed> | null }>();
const absolutePath = (value: unknown): value is string =>
	typeof value === "string" && path.isAbsolute(value) && path.resolve(value) === value && !value.includes("\0");
const relativePath = (value: unknown): value is string =>
	typeof value === "string" && !path.isAbsolute(value) && !value.includes("\0")
	&& (value === "" || path.relative("/", path.resolve("/", value)) === value);
const sameTree = (a: string, b: string) => isUnder(a, b) || isUnder(b, a);
const hasExact = (row: Managed) => row.sourceRelative.split(path.sep).some(part => /^(?:remove_)?(?:external_)?exact_/.test(part));
// Refuse case and normalization aliases on Mac, even on case-sensitive volumes.
const ownershipKey = (file: string) => file.normalize("NFD").toLowerCase();

function isolatedQuery(home: string, executable: string, env: NodeJS.ProcessEnv, args: string[], ms = discoveryLimit(900)) {
	// Do not hand off to a different executable or fall back to an unsandboxed query.
	if (process.platform !== "darwin") return null;
	try {
		const cmd = isolatedCommand([executable, "--refresh-externals=never", "--no-tty", "--no-pager", ...args]);
		if (!cmd) return null;
		const result = Bun.spawnSync(cmd, { cwd: home, env, stdin: "ignore", stderr: "pipe", stdout: "pipe",
			timeout: ms, killSignal: "SIGKILL", maxBuffer: 2 * 1024 * 1024 });
		if (!result.success || result.stderr.length) return null;
		return new TextDecoder("utf-8", { fatal: true }).decode(result.stdout);
	} catch { return null; }
}

type Roots = { source: string; dest: string; config: string };
type Query = (args: string[]) => string | null;
function readManaged(query: Query, roots?: Roots): Map<string, Managed> | null {
	const text = query(["managed", "--path-style=all", "--format=json", "--include=all", "--exclude=none"]);
	if (text === null) return null;
	try {
		const raw: unknown = JSON.parse(text);
		if (!isMap(raw)) return null;
		const rows = new Map<string, Managed>();
		for (const [key, value] of Object.entries(raw)) {
			if (!relativePath(key) || !isMap(value) || !absolutePath(value.absolute) ||
				!absolutePath(value.sourceAbsolute) || !relativePath(value.sourceRelative)) return null;
			if (roots && (path.join(roots.dest, key) !== value.absolute ||
				path.join(roots.source, value.sourceRelative) !== value.sourceAbsolute)) return null;
			rows.set(value.absolute, { absolute: value.absolute, sourceAbsolute: value.sourceAbsolute, sourceRelative: value.sourceRelative });
		}
		return rows;
	} catch { return null; }
}

function managedPaths(home: string, executable: string) {
	const env = discoveryEnv(home);
	if (process.platform !== "darwin") return null;
	const key = JSON.stringify([executable, home, env.XDG_CONFIG_HOME, env.XDG_DATA_HOME]);
	const cached = ownerMaps.get(key);
	if (cached && cached.until > Date.now()) return cached.rows;
	const managed = readManaged(args => isolatedQuery(home, executable, env, args));
	const rows = managed && new Map([...managed].map(([target, row]) => [canonicalPath(target), row]));
	if (ownerMaps.size >= 8) ownerMaps.clear();
	ownerMaps.set(key, { until: Date.now() + 15_000, rows });
	return rows;
}

export type ChezmoiOwner = { status: "managed"; path: string; source?: string } | { status: "unknown"; path: string };
export type HostOwnerCheck = (files: readonly string[]) => void;
export class ChezmoiOwnerRefusal extends KitRefusal {
	constructor(readonly owner: ChezmoiOwner, requested = owner.path) {
		super(owner.status === "managed"
			? `chezmoi owns ${owner.path}. Kit did not change ${requested}.`
			: `Kit could not safely check whether chezmoi owns ${requested}. Kit did not change it.`);
	}
}

function hasChezmoiSetup(home: string, env: NodeJS.ProcessEnv) {
	const XDG = (name: string, fallback: string) => env[name] || fallback;
	const dirs = [
		XDG("XDG_CONFIG_HOME", path.join(home, ".config")),
		...XDG("XDG_CONFIG_DIRS", "/etc/xdg").split(path.delimiter),
		XDG("XDG_DATA_HOME", path.join(home, ".local/share")),
		...XDG("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(path.delimiter),
	];
	return [...dirs.filter(Boolean).map(dir => path.join(dir, "chezmoi")), path.join(home, ".chezmoi.toml")].some(file => {
		try { fs.lstatSync(file); return true; }
		catch (error) { return (error as NodeJS.ErrnoException).code !== "ENOENT"; }
	});
}

function safeSource(row: Managed): string | undefined {
	const file = row.sourceAbsolute;
	// Only hand an ordinary text document to the native opener.
	if (!/\.(md|txt|json|jsonc|toml|yaml|yml)(\.tmpl)?$/i.test(file) ||
		/[:#?%\\\u0000-\u001f\u007f]/.test(file) || /\.(app|bundle|plugin|framework)\//i.test(file) ||
		row.sourceRelative.split(path.sep).some(part => part.startsWith(".chezmoi") ||
			/^(?:(?:dot|private|readonly|empty)_)*(executable|encrypted|external|modify|run|symlink|create|remove)_/.test(part))) return;
	try {
		const info = fs.lstatSync(file);
		if (info.isFile() && info.nlink === 1 && !(info.mode & 0o111) && fs.realpathSync(file) === file) return file;
	} catch { /* Ownership can be known even if the source cannot be opened. */ }
}

function readRoots(query: Query): Roots | null {
	const text = query(["execute-template", "{{ list .chezmoi.sourceDir .chezmoi.destDir .chezmoi.configFile | toJson }}"]);
	try {
		const value: unknown = text === null ? null : JSON.parse(text);
		if (Array.isArray(value) && value.length === 3 && value.every(absolutePath)) {
			const [source, dest, config] = value;
			return { source, dest, config };
		}
	} catch { /* An unsupported command or invalid roots prove nothing. */ }
	return null;
}

type Candidate = { path: string; physical: string };

function readRemoveControl(file: string, limit: number) {
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
	try {
		const info = fs.fstatSync(fd);
		if (!info.isFile() || info.size > limit) throw new Error("Unsupported chezmoi remove control");
		const buffer = Buffer.allocUnsafe(info.size + 1);
		if (fs.readSync(fd, buffer, 0, buffer.length, 0) !== info.size) throw new Error("Changed chezmoi remove control");
		return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(buffer.subarray(0, info.size));
	} finally { fs.closeSync(fd); }
}

/** `managed` only lists .chezmoiremove matches that already exist on disk. */
function checkProspectiveRemovals(roots: Roots, dest: string, candidates: readonly Candidate[], deadline: number) {
	if (!candidates.length) return;
	const rootKey = ownershipKey(roots.dest), destKey = ownershipKey(dest);
	const paths = candidates.flatMap(candidate => {
		const physical = ownershipKey(candidate.physical), address = ownershipKey(candidate.path);
		const logical = isUnder(address, rootKey) ? path.join(destKey, path.relative(rootKey, address)) : address;
		return physical === logical ? [{ path: candidate.path, key: physical }] :
			[{ path: candidate.path, key: physical }, { path: candidate.path, key: logical }];
	});
	let entries = 0, remainingBytes = 65536;
	const pending = [{ source: canonicalPath(roots.source), target: dest, paths }];
	while (pending.length) {
		const dir = pending.pop()!;
		try {
			if (performance.now() >= deadline) throw new Error("Chezmoi remove check timed out");
			const handle = fs.opendirSync(dir.source);
			try {
				for (let entry = handle.readSync(); entry; entry = handle.readSync()) {
					if (++entries > 20000 || performance.now() >= deadline) throw new Error("Chezmoi remove check exceeded its limit");
					if (entry.name === ".chezmoiremove" || entry.name === ".chezmoiremove.tmpl") {
						const text = readRemoveControl(path.join(dir.source, entry.name), remainingBytes);
						remainingBytes -= Buffer.byteLength(text);
						if (text.includes("{{")) throw new Error("Templated chezmoi remove control");
						for (let line of text.split("\n")) {
							line = line.replace(/(?:^|[ \t\f\r]+)#.*$/, "").replace(/^[ \t\f\r]+|[ \t\f\r]+$/g, "");
							if (!line || line.startsWith("!")) continue;
							const parts = line.split("/");
							const complex = parts.findIndex(part => part === "." || part === ".." || !/^[\p{L}\p{N}._ -]+$/u.test(part));
							const target = path.join(dir.target, ...(complex === -1 ? parts : parts.slice(0, complex)));
							const affected = dir.paths.find(candidate => sameTree(candidate.key, ownershipKey(target)));
							if (!affected) continue;
							if (complex !== -1) throw new ChezmoiOwnerRefusal({ status: "unknown", path: affected.path });
							throw new ChezmoiOwnerRefusal({ status: "managed", path: target }, affected.path);
						}
						continue;
					}
					if (entry.name.startsWith(".") || !entry.isDirectory() && !entry.isSymbolicLink()) continue;
					// These are the directory attributes that precede the destination name.
					const raw = entry.name.replace(/^(?:remove_)?(?:external_)?(?:exact_)?(?:private_)?(?:readonly_)?/, "");
					const name = raw.startsWith("dot_") ? `.${raw.slice(4)}` : raw.replace(/^literal_/, "");
					const target = path.join(dir.target, name), key = ownershipKey(target);
					const affected = dir.paths.filter(candidate => sameTree(candidate.key, key));
					if (!affected.length) continue;
					const file = path.join(dir.source, entry.name);
					if (entry.isSymbolicLink()) {
						if (!fs.statSync(file).isDirectory()) continue;
						throw new ChezmoiOwnerRefusal({ status: "unknown", path: affected[0].path });
					}
					pending.push({ source: file, target, paths: affected });
				}
			} finally { handle.closeSync(); }
		} catch (error) {
			if (error instanceof ChezmoiOwnerRefusal) throw error;
			throw new ChezmoiOwnerRefusal({ status: "unknown", path: dir.paths[0].path });
		}
	}
}

/** Check the paths of one plan or write preflight, with no reuse between calls. */
export function checkHostOwners(home: string, files: readonly string[]) {
	if (!files.length) return;
	const env: NodeJS.ProcessEnv = { ...process.env, HOME: home };
	if (!hasChezmoiSetup(home, env)) return;
	const executable = Bun.which("chezmoi");
	const unknown = (file: string): never => { throw new ChezmoiOwnerRefusal({ status: "unknown", path: file }); };
	if (!executable || Object.keys(env).some(key => /^(DYLD_|LD_)/.test(key) && env[key])) return unknown(files[0]);
	const deadline = performance.now() + discoveryLimit(3000);
	const query = (args: string[]) => {
		const ms = Math.floor(deadline - performance.now());
		return ms > 0 ? isolatedQuery(home, executable, env, args, ms) : null;
	};
	const roots = readRoots(query);
	const rows = roots && readManaged(query, roots);
	if (!roots || !rows) return unknown(files[0]);

	const destinations = new Map<string, Managed>(), descendants = new Map<string, Managed>();
	const key = ownershipKey;
	for (const [target, row] of rows) {
		const physical = canonicalPath(target);
		for (const address of physical === target ? [target] : [target, physical]) {
			destinations.set(key(address), row);
			for (let dir = path.dirname(address); ; dir = path.dirname(dir)) {
				const id = key(dir);
				if (descendants.has(id)) break;
				descendants.set(id, row);
				if (dir === path.dirname(dir)) break;
			}
		}
	}
	const match = (file: string, row: Managed) => {
		const source = safeSource(row);
		throw new ChezmoiOwnerRefusal({ status: "managed", path: row.absolute, ...(source && { source }) }, file);
	};
	const dest = canonicalPath(roots.dest), configDir = path.dirname(roots.config);
	const protectedRoots = [roots.source, canonicalPath(roots.source), configDir, canonicalPath(configDir)];
	const candidates: Candidate[] = [];
	for (const file of files) {
		const physical = canonicalPath(file);
		for (const address of file === physical ? [file] : [file, physical]) {
			const id = key(address), managed = destinations.get(id) ?? descendants.get(id);
			if (managed) match(file, managed);
			for (let dir = path.dirname(address); ; dir = path.dirname(dir)) {
				const row = destinations.get(key(dir));
				if (row && (hasExact(row) || !ordinaryDirectory(row))) match(file, row);
				if (dir === path.dirname(dir)) break;
			}
			for (const root of protectedRoots) {
				if (sameTree(id, key(root))) throw new ChezmoiOwnerRefusal({ status: "managed", path: root }, file);
			}
		}
		if (sameTree(key(file), key(roots.dest)) || sameTree(key(physical), key(dest))) candidates.push({ path: file, physical });
	}
	if (!candidates.length) return;

	// `managed` can silently stop when an entry cannot be built. For existing
	// files, `unmanaged` proves absence directly from the source-state tree.
	// Prove every unlisted ancestor as well, since it could be an exact directory.
	const unlisted = new Set<string>();
	const prospective: Candidate[] = [];
	for (const candidate of candidates) {
		const { path: file, physical } = candidate;
		try {
			if (physical === dest || !isUnder(physical, dest) || !fs.lstatSync(physical, { throwIfNoEntry: false })?.isFile()) {
				prospective.push(candidate);
				continue;
			}
		} catch { return unknown(file); }
		for (let dir = physical; dir !== dest; dir = path.dirname(dir)) {
			if (!destinations.has(key(dir))) unlisted.add(path.join(roots.dest, path.relative(dest, dir)));
		}
	}
	if (!prospective.length) {
		const output = query(["unmanaged", "--path-style=absolute", "-0", "--", ...unlisted]);
		if (output?.endsWith("\0")) {
			const proven = new Set(output.slice(0, -1).split("\0"));
			if (proven.size === unlisted.size && [...unlisted].every(file => proven.has(file))) return;
		}
	}
	checkProspectiveRemovals(roots, dest, prospective, deadline);
	// Missing paths and whole trees need a complete traversal. Do not infer
	// absence from an unsafe, incomplete or unsupported result.
	const status = query(["status", "--path-style=absolute", "--include=all", "--exclude=none"]);
	if (status === null || status.split("\n").some(line =>
		line && (!/^[ MARCD?]{2} /.test(line) || !rows.has(line.slice(3))))) unknown(candidates[0].path);
}

function ordinaryDirectory(row: Managed) {
	if (!row.sourceRelative || row.sourceRelative.split(path.sep).some(part =>
		/^(?:(?:private|readonly|dot)_)*(external|remove)_/.test(part))) return false;
	try { return fs.lstatSync(row.sourceAbsolute).isDirectory() && fs.statSync(row.absolute).isDirectory(); }
	catch { return false; }
}

function managedOwner(row: Managed): KitOwner {
	const parts = row.sourceRelative.split(path.sep);
	const file = parts.at(-1)!;
	let reason = file.endsWith(".tmpl") ? "chezmoi template"
		: parts.some(p => p.startsWith("exact_")) ? "chezmoi exact directory"
		: /^(?:(?:dot|private|executable|readonly|empty)_)*(encrypted|modify|run|symlink|create|remove)_/.test(file) ? "chezmoi special entry"
		: undefined;
	try {
		const stat = fs.lstatSync(row.sourceAbsolute);
		if (!stat.isFile() && !stat.isDirectory()) reason ??= "chezmoi does not own a plain source";
	} catch { reason ??= "chezmoi external or missing source"; }
	return { kind: "chezmoi", root: row.absolute, source: row.sourceAbsolute, writable: !reason, ...(reason && { reason }) };
}

export function ownerIndex(options: { home: string; kitFolder: string; kitTrusted: boolean; localShelf: string; consent(file: string): string | undefined; chezmoi?: string | false }, notices: KitNotice[]) {
	const executable = options.chezmoi === false ? undefined : options.chezmoi ?? Bun.which("chezmoi");
	const managed = executable ? managedPaths(options.home, executable) : undefined;
	if (managed === null) notices.push({ ownerCheckFailed: true, message: "Cannot check the chezmoi owner map without running outside the sandbox" });
	const managedRoots = new Map<string, Managed>();
	for (const [target, row] of managed ?? []) {
		try { if (fs.lstatSync(row.sourceAbsolute).isDirectory()) managedRoots.set(target, row); }
		catch { /* A stale source cannot establish directory ownership. */ }
	}
	const gitRoots = new Map<string, string | null>();
	function gitRoot(dir: string): string | null {
		const previous = gitRoots.get(dir);
		if (previous !== undefined) return previous;
		const parent = path.dirname(dir);
		const root = fs.existsSync(path.join(dir, ".git")) ? dir : parent !== dir ? gitRoot(parent) : null;
		gitRoots.set(dir, root);
		return root;
	}
	const kit = canonicalPath(options.kitFolder);
	return (target: string, bundle: string, isPackage = false): KitOwner => {
		if (isPackage) return { kind: "package", root: bundle, writable: false, reason: "Installed omp package" };
		const direct = managed?.get(target);
		if (direct) return managedOwner(direct);
		const real = canonicalPath(target);
		const linked = real !== target;
		for (let dir = path.dirname(target); dir !== path.dirname(dir); dir = path.dirname(dir)) {
			const row = managedRoots.get(dir);
			if (!row) continue;
			const owner = managedOwner(row);
			if (!owner.writable) return owner;
			break;
		}
		const realOwner = linked ? managed?.get(real) : undefined;
		if (realOwner) return managedOwner(realOwner);
		if (linked) {
			const stow = process.env.STOW_DIR;
			const stowRoot = stow && canonicalPath(path.resolve(stow));
			if (stowRoot && isUnder(real, stowRoot) && real !== stowRoot) {
				const name = path.relative(stowRoot, real).split(path.sep, 1)[0];
				return { kind: "stow", root: path.join(stowRoot, name), source: real, writable: true };
			}
			for (let dir = path.dirname(real); dir !== path.dirname(dir); dir = path.dirname(dir)) {
				if (path.basename(path.dirname(dir)) === "stow") return { kind: "stow", root: dir, source: real, writable: true };
			}
			if (!isUnder(real, kit)) return { kind: "unknown", root: bundle, source: real, writable: false, reason: "Link to an unverified owner" };
		}
		if (managed === null && isUnder(real, options.home)) return { kind: "unknown", root: bundle, writable: false, reason: "chezmoi ownership not checked" };
		if (isUnder(real, options.localShelf)) return { kind: "kit", root: options.localShelf, writable: true };
		const allowed = options.consent(real);
		if (isUnder(real, kit)) {
			if (options.kitTrusted) return { kind: "kit", root: kit, writable: true };
			return allowed ? { kind: "consented", root: allowed, writable: true }
				: { kind: "unmanaged", root: bundle, writable: false, reason: "No consent on this host" };
		}
		const git = gitRoot(target === bundle ? real : path.dirname(real));
		if (git) return { kind: "git", root: git, writable: true };
		return allowed ? { kind: "consented", root: allowed, writable: true }
			: { kind: "unmanaged", root: bundle, writable: false, reason: "No consent on this host" };
	};
}
