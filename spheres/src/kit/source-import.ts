import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { isMap, type Raw } from "../spheres-file";
import { errno, KitRefusal, plainPath, readText, refuse, stat } from "./engine/disk";
import { parseKitJson } from "./engine/fields";
import { parseSource, OID } from "./source-git";

export interface Install {
	lock: string; name: string; scope: "project" | "global"; remote?: string; commit?: string; path?: string; problem?: string;
	entry: Raw; links: { path: string; target: string }[]; skill?: string;
}

function globalLocks(home: string) {
	return [path.join(process.env.XDG_STATE_HOME || path.join(home, ".local/state"), "skills", ".skill-lock.json"), path.join(home, ".agents", ".skill-lock.json")];
}

function installPaths(root: string, name: string, global: boolean) {
	const bases = new Set([path.join(root, ".agents"), path.join(root, ".agent"), root]);
	const slots = [root];
	if (global) slots.push(path.join(root, ".config"));
	for (const slot of slots) {
		if (!stat(slot)?.isDirectory()) continue;
		for (const child of fs.readdirSync(slot, { withFileTypes: true })) {
			if (slot === root && !child.name.startsWith(".") || child.name === ".git") continue;
			if (child.isDirectory()) bases.add(path.join(slot, child.name));
		}
	}
	const folders = new Set<string>(), links: Install["links"] = [];
	for (const base of bases) {
		const item = path.join(base, "skills", name);
		const info = stat(item);
		if (info?.isDirectory() && fs.realpathSync(item) === item && stat(path.join(item, "SKILL.md"))?.isFile()) folders.add(item);
		else if (info?.isSymbolicLink()) links.push({ path: item, target: fs.readlinkSync(item) });
	}
	if (folders.size !== 1) return { links: [], problem: folders.size ? "More than one installed copy" : "Skill path not found" };
	const folder = [...folders][0];
	// Follow the slot itself, including any directory links. Undo needs the original readlink text.
	const installed = links.filter(link => {
		try { return fs.realpathSync(link.path) === folder; }
		catch (error) {
			if (["ENOENT", "ENOTDIR", "ELOOP"].includes(errno(error) ?? "")) return false;
			throw error;
		}
	});
	return { path: folder, links: installed };
}

function readLock(file: string) {
	const info = stat(file);
	if (!info) return;
	plainPath(file);
	if (info.size > 1024n * 1024n) refuse(`The skills CLI lock exceeds Kit's size limit: ${file}`);
	const data = parseKitJson(readText(file), "The skills CLI lock is not valid JSON");
	if (!isMap(data) || !isMap(data.skills)) refuse("The skills CLI lock has no skill map");
	return { version: data.version, skills: data.skills };
}

// Ownership only needs the installation names. Import also verifies a Git revision and searches for links.
export function globalSkillNames(home: string) {
	const names = new Set<string>();
	for (const file of globalLocks(home)) {
		const data = readLock(file);
		if (data) for (const name of Object.keys(data.skills)) names.add(name);
	}
	return names;
}

/** A lock can appear after consent or while a write waits for recovery. */
export function checkSkillInstaller(file: string) {
	const home = os.homedir();
	if (path.dirname(file) === path.join(home, ".agents", "skills") && globalSkillNames(home).has(path.basename(file)))
		refuse("Installed by npx skills", "Open source");
}

function rows(file: string, home: string): Install[] {
	const global = globalLocks(home).includes(file);
	if (!global && path.basename(file) !== "skills-lock.json") refuse("Choose a project or global skills CLI lock");
	const root = global ? home : path.dirname(file);
	const data = readLock(file);
	if (!data || data.version !== (global ? 3 : 2)) return [];
	return Object.entries(data.skills).flatMap(([name, entry]): Install[] => {
		if (!isMap(entry) || !name || name.startsWith(".") || /[\\/\p{Cc}]/u.test(name)) return [];
		const install: Install = { lock: file, name, entry, scope: global ? "global" : "project", links: [] };
		try {
			if (!['git', 'github', 'gitlab'].includes(String(entry.sourceType))) return [{ ...install, problem: "Not a Git source" }];
			const address = typeof entry.sourceUrl === "string" ? entry.sourceUrl : entry.source;
			install.remote = parseSource(address).remote;
			if (typeof entry.commit !== "string" || !OID.test(entry.commit)) return [{ ...install, problem: "Commit unknown" }];
			install.commit = entry.commit;
			if (typeof entry.skillPath === "string" && path.posix.basename(entry.skillPath) === "SKILL.md") install.skill = path.posix.dirname(entry.skillPath);
			return [{ ...install, ...installPaths(root, name, global) }];
		} catch { return [{ ...install, problem: "Cannot verify this installed skill" }]; }
	}).slice(0, 256);
}

export function importInventory(home: string, projects: Iterable<string>) {
	const locks = new Set(globalLocks(home));
	for (const project of projects) if (path.isAbsolute(project)) locks.add(path.join(project, "skills-lock.json"));
	return [...locks].flatMap(file => {
		try { return rows(file, home); }
		catch (error) { return [{ lock: file, name: path.basename(file), scope: file.endsWith("/.skill-lock.json") ? "global" : "project",
			entry: {}, links: [], problem: error instanceof KitRefusal ? error.message : "Kit cannot read this skills CLI lock" } satisfies Install]; }
	});
}

export function installAt(file: string, home: string, name: string) {
	const hit = rows(file, home).find(entry => entry.name === name);
	if (!hit?.path || !hit.remote || !hit.commit || hit.problem) refuse(hit?.problem ?? "The installed skill is missing from its lock");
	return { ...hit, path: hit.path, remote: hit.remote, commit: hit.commit };
}
