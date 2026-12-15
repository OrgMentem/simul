import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isMap } from "../spheres-file.ts";
import { projectKit, type KitScan } from "./scan.ts";

/*
 * The project files that omp's own discovery reads for a projects folder, for
 * what a Kit check reports: skills, agents, rules, slash commands, MCP servers,
 * and the project settings that switch them. From omp 19.6.1,
 * packages/coding-agent/src:
 *   discovery/builtin.ts      .omp at the folder (rules, commands, extensions, mcp.json,
 *                             .mcp.json, settings.json); .omp/skills and the nearest
 *                             .omp/RULES.md from the folder up to the project root
 *   config/settings.ts        .omp/config.yml (and .yaml) at the folder
 *   extensibility/plugins/loader.ts   .omp/plugin-overrides.json at the folder
 *   discovery/helpers.ts      .omp/plugins/installed_plugins.json at the Git root
 *   task/discovery.ts         the nearest .omp/agents, from the folder up to /
 *   discovery/agents.ts       .agent and .agents: skills, rules, commands, up to the project root
 *   discovery/claude.ts       .claude/skills up to the project root; .claude/commands,
 *                             .claude/mcp.json and .claude/.mcp.json at the folder
 *   discovery/codex.ts        .codex/config.toml and .codex/skills at the folder
 *   discovery/opencode.ts     opencode.json[c] at the folder and in .opencode; .opencode/skills, commands
 *   discovery/mcp-json.ts     mcp.json and .mcp.json at the folder
 *   extensibility/skills.ts   each `skills.customDirectories` entry, relative to the folder
 *   discovery/omp-extension-roots.ts, discovery/omp-plugins.ts, task/discovery.ts
 *                             each `extensions` root, relative to the folder: its skills,
 *                             commands, rules, agents, mcp.json and .mcp.json
 * The project root is the Git root, or the highest folder below home. Context
 * files (AGENTS.md, CLAUDE.md, SYSTEM.md) are not here: a Kit check does not read them.
 */
const AT_FOLDER = [
	".omp/rules", ".omp/commands", ".omp/extensions", ".omp/mcp.json", ".omp/.mcp.json", ".omp/settings.json",
	".omp/config.yml", ".omp/config.yaml", ".omp/plugin-overrides.json",
	".claude/commands", ".claude/mcp.json", ".claude/.mcp.json", ".codex/config.toml", ".codex/skills",
	".opencode/skills", ".opencode/commands", ".opencode/opencode.json", ".opencode/opencode.jsonc",
	"mcp.json", ".mcp.json", "opencode.json", "opencode.jsonc",
];
const TO_PROJECT_ROOT = [
	".omp/skills", ".omp/RULES.md", ".omp/plugins/installed_plugins.json", ".claude/skills",
	".agent/skills", ".agent/rules", ".agent/commands", ".agents/skills", ".agents/rules", ".agents/commands",
];
const TO_FILESYSTEM_ROOT = [".omp/agents"];
const IN_EXTENSION_ROOT = ["package.json", "plugin.json", "skills", "commands", "rules", "agents", "mcp.json", ".mcp.json"];
const STAMP_LIMIT = 4_000;

export interface ProjectSources {
	stamps: string[];
	/** The stamps cannot show every change: the walk reached its limit, or a setting names folders Kit cannot read. */
	unverified: boolean;
}

/** The projects folders that exist: the folders that a check starts omp in. */
export function projectFolders(scan: KitScan): Set<string> {
	return new Set((scan.policy.present ? scan.policy.spheres : []).flatMap(({ projects_folder: folder }) => {
		try { return folder && fs.statSync(folder, { throwIfNoEntry: false })?.isDirectory() ? [folder] : []; }
		catch { return []; }
	}));
}

/** `dir` is home or a folder above it. */
function aboveProjects(dir: string, home: string) {
	const rest = path.relative(dir, home);
	return rest === "" || !rest.startsWith("..") && !path.isAbsolute(rest);
}

type Layer = { exists: false } | { exists: true; config?: Record<string, unknown> };

/** A config file as omp's settings read it; an unreadable one exists without a config. */
function layer(file: string, parse: (text: string) => unknown): Layer {
	let text: string;
	try { text = fs.readFileSync(file, "utf8"); }
	catch { return { exists: false }; }
	try {
		const config = parse(text);
		return { exists: true, config: isMap(config) ? config : undefined };
	} catch { return { exists: true }; }
}

/**
 * The persisted value of an array setting, with omp's precedence: the project's
 * .omp/config.yml, its .omp/settings.json, the user config.yml (or .yaml), and
 * the user settings.json only when no user YAML exists. `undefined` when a file
 * that could hold the value cannot be read.
 */
function configured(layers: Layer[], userYaml: Layer, read: (config: Record<string, unknown>) => unknown): string[] | undefined {
	for (const entry of layers) {
		if (!entry.exists) continue;
		if (!entry.config) return;
		const value = read(entry.config);
		if (Array.isArray(value)) return value.filter((item): item is string => typeof item === "string" && item.length > 0);
		if (entry === userYaml) return [];
	}
	return [];
}

/**
 * A stamp of each project source of each folder: its kind, and a file's size
 * and modification time. A missing source counts, so a new file changes the
 * stamp. Folders are read in name order without dot entries, as omp's own
 * scans skip them. After 4000 entries in all the stamp ends with a fixed mark
 * and is unverified.
 */
export function projectSources(scan: KitScan, folders: Iterable<string>): ProjectSources {
	const { home, agentDir } = scan;
	const sources = new Set<string>();
	let unverified = false;
	const yaml = (text: string) => Bun.YAML.parse(text), json = (text: string) => JSON.parse(text);
	let userYaml = layer(path.join(agentDir, "config.yml"), yaml);
	if (!userYaml.exists) userYaml = layer(path.join(agentDir, "config.yaml"), yaml);
	const userJson = layer(path.join(agentDir, "settings.json"), json);
	const bundles = new Set(scan.bundles.map(bundle => canonicalPath(bundle.path)));
	for (const folder of folders) {
		for (const name of AT_FOLDER) sources.add(path.join(folder, name));
		for (let dir = folder; !aboveProjects(dir, home); dir = path.dirname(dir)) {
			for (const name of TO_PROJECT_ROOT) sources.add(path.join(dir, name));
			if (fs.existsSync(path.join(dir, ".git")) || path.dirname(dir) === dir) break;
		}
		for (let dir = folder; ; dir = path.dirname(dir)) {
			for (const name of TO_FILESYSTEM_ROOT) sources.add(path.join(dir, name));
			if (path.dirname(dir) === dir) break;
		}
		// Folders that the settings name, as omp resolves them for this folder. Kit already reads its bundles.
		const layers = [layer(path.join(folder, ".omp", "config.yml"), yaml), layer(path.join(folder, ".omp", "settings.json"), json), userYaml, userJson];
		const resolve = (entry: string) => path.resolve(folder, entry.startsWith("~/") ? path.join(home, entry.slice(2)) : entry);
		const startup = projectKit(scan, folder).plan.startupSources;
		const skills = configured(layers, userYaml, config => isMap(config.skills) ? config.skills.customDirectories : undefined);
		const extensions = configured(layers, userYaml, config => config.extensions);
		if (!skills || !extensions) unverified = true;
		for (const entry of [...skills ?? [], ...startup.flatMap(source => source.setting === "skills.customDirectories" ? [source.path] : [])])
			sources.add(resolve(entry));
		for (const entry of [...extensions ?? [], ...startup.flatMap(source => source.setting === "extensions" ? [source.path] : [])]) {
			const root = resolve(entry);
			if (bundles.has(canonicalPath(root))) continue;
			if (fs.statSync(root, { throwIfNoEntry: false })?.isDirectory()) for (const name of IN_EXTENSION_ROOT) sources.add(path.join(root, name));
			else sources.add(root);
		}
	}
	const stamps: string[] = [];
	let left = STAMP_LIMIT;
	// Each source and each folder entry read takes one from the budget, so a huge folder cannot make the walk long.
	const visit = (file: string): boolean => {
		let stat: fs.Stats | undefined;
		try { stat = fs.statSync(file, { throwIfNoEntry: false }); }
		catch { stamps.push(`${file}\0?`); return true; }
		if (!stat) { stamps.push(`${file}\0-`); return true; }
		if (!stat.isDirectory()) { stamps.push(`${file}\0${stat.isFile() ? "f" : "o"}\0${stat.size}\0${stat.mtimeMs}`); return true; }
		stamps.push(`${file}\0d`);
		const names: string[] = [];
		let dir: fs.Dir;
		try { dir = fs.opendirSync(file); }
		catch { stamps.push(`${file}\0?`); return true; }
		try {
			for (let entry = dir.readSync(); entry; entry = dir.readSync()) {
				if (left-- <= 0) return false;
				if (!entry.name.startsWith(".")) names.push(entry.name);
			}
		} catch { stamps.push(`${file}\0?`); return true; }
		finally { dir.closeSync(); }
		for (const name of names.sort()) if (!visit(path.join(file, name))) return false;
		return true;
	};
	for (const file of [...sources].sort()) if (left-- <= 0 || !visit(file)) {
		stamps.push("\0limit");
		unverified = true;
		break;
	}
	return { stamps, unverified };
}
