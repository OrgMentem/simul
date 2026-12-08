import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { isMap } from "../spheres-file.ts";
import { discoveryEnv, isolatedCommand } from "./discovery-isolation.ts";
import { KitRefusal } from "./engine/disk";
import type { KitNotice, KitOwner } from "./types.ts";

type Managed = { absolute: string; sourceAbsolute: string; sourceRelative: string };
const ownerMaps = new Map<string, { until: number; rows: Map<string, Managed> | null }>();

function managedPaths(home: string, executable: string, fresh = false): Map<string, Managed> | null {
	const env = discoveryEnv(home);
	if (process.platform !== "darwin") return null;
	const key = JSON.stringify([executable, home, env.XDG_CONFIG_HOME, env.XDG_DATA_HOME]);
	const cached = ownerMaps.get(key);
	if (!fresh && cached && cached.until > Date.now()) return cached.rows;
	const cmd = isolatedCommand([executable, "--refresh-externals=never", "--no-tty", "--no-pager", "managed", "--path-style=all"]);
	let rows: Map<string, Managed> | null = null;
	if (cmd) {
		try {
			const result = Bun.spawnSync(cmd, { cwd: home, env, stdin: "ignore", stderr: "ignore", stdout: "pipe", timeout: 900, maxBuffer: 2 * 1024 * 1024 });
			if (result.success) {
				const raw: unknown = JSON.parse(result.stdout.toString());
				if (isMap(raw)) {
					rows = new Map();
					for (const v of Object.values(raw)) {
						if (!isMap(v) || typeof v.absolute !== "string" || typeof v.sourceAbsolute !== "string" || typeof v.sourceRelative !== "string") {
							rows = null;
							break;
						}
						rows.set(canonicalPath(v.absolute), v as Managed);
					}
				}
			}
		} catch { /* No writable owner follows an incomplete owner check. */ }
	}
	if (ownerMaps.size >= 8) ownerMaps.clear();
	ownerMaps.set(key, { until: Date.now() + 15_000, rows });
	return rows;
}

export function assertAdoptionUnmanaged(home: string, paths: string[]) {
	const affected = paths.filter(file => isUnder(file, home));
	if (!affected.length) return;
	const data = process.env.XDG_DATA_HOME || path.join(home, ".local/share");
	const config = process.env.XDG_CONFIG_HOME || path.join(home, ".config");
	const configured = fs.existsSync(path.join(data, "chezmoi")) || fs.existsSync(path.join(config, "chezmoi")) ||
		fs.existsSync(path.join(home, ".chezmoi.toml"));
	if (!configured) return;
	const exe = Bun.which("chezmoi");
	const rows = exe && managedPaths(home, exe, true);
	if (!rows) throw new KitRefusal("Cannot complete the chezmoi ownership check", ["Open source"]);
	for (const [target, row] of rows) for (const file of affected) {
		if (target === file || isUnder(target, file) || isUnder(file, target) && row.sourceRelative.split(path.sep).some(part => /(?:^|_)exact_/.test(part)))
			throw new KitRefusal(`chezmoi owns ${target}`, ["Open source", `chezmoi edit ${target}`]);
	}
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
