import * as fs from "node:fs";
import * as path from "node:path";
import { anchorsOfCanonical, canonicalPath, readText } from "../anchors.ts";
import { isMap } from "../spheres-file.ts";
import { projectKit, type KitScan } from "./scan.ts";
import { ompProfileName } from "../move/common.ts";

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
 *
 * The user sources that omp 19.6.1 reads for the same items and that Kit's own
 * scan does not read (Kit reads the items in the agent folder, managed-skills,
 * ~/.agents and the configured extension packages):
 *   config/settings.ts, discovery/builtin.ts, discovery/omp-extension-roots.ts
 *                             the agent folder's config.yml, config.yaml and settings.json:
 *                             only the settings in DISCOVERY_SETTINGS, so that saving a model
 *                             role or a theme does not count as a change
 *   discovery/builtin.ts      the agent folder's RULES.md
 *   discovery/skillshare.ts   the agent folder's skills.lock.json
 *   discovery/agents.ts       ~/.agent: skills, rules, commands
 *   discovery/helpers.ts, extensibility/plugins/loader.ts (via utils dirs.ts getPluginsDir)
 *                             the plugins folder's installed_plugins.json, omp-plugins.lock.json
 *                             and package.json, which name the installed plugins. The folder is
 *                             <data root>/plugins: the config root ~/<PI_CONFIG_DIR or .omp>, under
 *                             profiles/<name> for a named profile, or $XDG_DATA_HOME/omp (and the
 *                             same profile folder) when that exists. Kit stamps both candidates.
 * omp 19.6.1 does not read ~/.claude, ~/.codex or ~/.config/opencode for discovery
 * (discovery/claude.ts, codex.ts and opencode.ts read only project folders).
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
const IN_AGENT_DIR = ["RULES.md", "skills.lock.json"];
const SETTINGS_FILES = ["config.yml", "config.yaml", "settings.json"];
/*
 * The settings that change what a check finds, from omp 19.6.1: extensibility/settings.ts
 * (extensions, disabledExtensions, enabledExtensions, skills.*, commands.*),
 * config/model-settings.ts (disabledProviders, the provider switches of capability/index.ts),
 * mcp/settings.ts (mcp.enableProjectConfig, mcp.allowedServers), task/settings.ts
 * (task.disabledAgents) and export/ttsr-settings.ts (ttsr.*, which places the rules). A
 * sphere's own settings block adds the ids that it names, as Kit's plan reads them.
 * A policy warning can depend on the model roles; that warning count alone is not followed.
 */
const DISCOVERY_SETTINGS = ["extensions", "disabledExtensions", "enabledExtensions", "disabledProviders", "skills.*", "commands.*",
	"mcp.enableProjectConfig", "mcp.allowedServers", "task.disabledAgents", "ttsr.*"];
const IN_HOME = [".agent/skills", ".agent/rules", ".agent/commands"];
const IN_PLUGINS_DIR = ["installed_plugins.json", "omp-plugins.lock.json", "package.json"];
const IN_EXTENSION_ROOT = ["package.json", "plugin.json", "skills", "commands", "rules", "agents", "mcp.json", ".mcp.json"];
/** The folders that omp lists with its ignore-aware walk (preview-files.ts), and the ignore files that the walk reads. */
const WALKED = ["rules", "commands"], IGNORE_FILES = [".gitignore", ".ignore"];
const STAMP_LIMIT = 4_000;

export interface ProjectSources {
	stamps: string[];
	/** The stamps cannot show every change: the walk reached its limit, or a setting names folders Kit cannot read. */
	unverified: boolean;
}

/** Also watch the project sources that can change a project-only attachment, even with no sphere column. */
export function projectFolders(scan: KitScan): Set<string> {
	const folders = new Set<string>();
	if (!scan.policy.present) return folders;
	const add = (folder: string) => {
		try { if (fs.statSync(folder, { throwIfNoEntry: false })?.isDirectory()) folders.add(folder); }
		catch { /* The folder is not accessible. */ }
	};
	for (const sphere of scan.policy.spheres) if (sphere.projects_folder) add(sphere.projects_folder);
	for (const bundle of scan.bundles) if (bundle.projects) for (const project of bundle.projects) if (!folders.has(project)) add(project);
	return folders;
}

/** `dir` is home or a folder above it. */
function aboveProjects(dir: string, home: string) {
	const rest = path.relative(dir, home);
	return rest === "" || !rest.startsWith("..") && !path.isAbsolute(rest);
}

type Layer = { exists: false } | { exists: true; config?: Record<string, unknown> };

/** The values of `ids` in a config, nested or written as a dotted key; `prefix.*` takes the whole group. */
function pickSettings(config: Record<string, unknown>, ids: readonly string[]) {
	const picked: Record<string, unknown> = {};
	for (const id of ids) {
		const group = id.endsWith(".*"), parts = (group ? id.slice(0, -2) : id).split(".");
		let value: unknown = config;
		for (const part of parts) value = isMap(value) ? value[part] : undefined;
		if (value !== undefined) picked[id] = value;
		for (const [key, flat] of Object.entries(config))
			if (group ? key.startsWith(`${parts.join(".")}.`) : key === id && parts.length > 1) picked[key] = flat;
	}
	return picked;
}

/** A config file as omp's settings read it; an unreadable one exists without a config. */
function layer(file: string, parse: (text: string) => unknown): Layer {
	// The bounded reader: a plain read of a FIFO here would block Kit.
	const text = readText(file, 1 << 20);
	// A dangling link reads as null too; it names no config.
	if (typeof text !== "string") return { exists: text === null && fs.existsSync(file) };
	try {
		// An empty or comment-only file sets nothing.
		const config = parse(text) ?? {};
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

/** omp's three "off" item settings as its files give them, for a session in `folder` or, without one, anywhere.
 * `undefined` when a file that could hold one cannot be read. */
export function offSettings(agentDir: string, folder?: string) {
	const yaml = (text: string) => Bun.YAML.parse(text), json = (text: string) => JSON.parse(text);
	let userYaml = layer(path.join(agentDir, "config.yml"), yaml);
	if (!userYaml.exists) userYaml = layer(path.join(agentDir, "config.yaml"), yaml);
	const layers = [...folder ? [layer(path.join(folder, ".omp", "config.yml"), yaml), layer(path.join(folder, ".omp", "settings.json"), json)] : [],
		userYaml, layer(path.join(agentDir, "settings.json"), json)];
	const disabledExtensions = configured(layers, userYaml, config => config.disabledExtensions);
	const ignoredSkills = configured(layers, userYaml, config => isMap(config.skills) ? config.skills.ignoredSkills : undefined);
	const disabledAgents = configured(layers, userYaml, config => isMap(config.task) ? config.task.disabledAgents : undefined);
	if (disabledExtensions && ignoredSkills && disabledAgents)
		return { "disabledExtensions": disabledExtensions, "skills.ignoredSkills": ignoredSkills, "task.disabledAgents": disabledAgents };
}

/** The global excludes file, as omp's walk finds it: the first `excludesFile` in Git's config files, else Git's default. */
function globalExcludes(home: string): string {
	const config = process.env.XDG_CONFIG_HOME || path.join(home, ".config");
	for (const file of [path.join(home, ".gitconfig"), path.join(config, "git", "config"), "/etc/gitconfig"]) {
		const named = /^[ \t]*excludesfile[ \t]*=[ \t]*"?[ \t]*(\S+?)[ \t]*"?[ \t\r]*$/im.exec(readText(file) ?? "");
		if (named) return named[1].replaceAll("~", home);
	}
	return path.join(config, "git", "ignore");
}

/**
 * The files whose rules can hide a rule or command in `dirs`: the ignore files beside the items and, inside a
 * repository, those of each folder up to its root, its `info/exclude` and the global excludes file.
 */
function ignoreSources(dirs: Iterable<string>, home: string) {
	const files = new Set<string>(), held = new Map<string, boolean>();
	let left = STAMP_LIMIT;
	const add = (dir: string) => { for (const name of IGNORE_FILES) files.add(path.join(dir, name)); };
	/** `dir` is a repository's root. */
	const marked = (dir: string) => {
		const git = path.join(dir, ".git"), found = fs.existsSync(git);
		if (!found && !fs.existsSync(path.join(dir, ".jj"))) return false;
		// A linked worktree and a submodule keep the file in the Git folder that `.git` names.
		const repo = found ? anchorsOfCanonical(dir).repo : null;
		files.add(path.join(repo?.top === dir ? repo.common : git, "info", "exclude"));
		return true;
	};
	/** `dir` is in a repository. Each folder is looked at once, however many of `dirs` it holds. */
	const inside = (dir: string): boolean => {
		let known = held.get(dir);
		if (known === undefined) {
			if (left-- <= 0) return false;
			const parent = path.dirname(dir);
			held.set(dir, known = marked(dir) || parent !== dir && inside(parent));
			if (known) add(dir);
		}
		return known;
	};
	const walked = new Set<string>();
	let repository = false;
	for (const source of dirs) {
		if (left-- <= 0) break;
		// The walk starts at the folder's real path. A missing folder has no items to hide.
		try { if (!fs.statSync(source, { throwIfNoEntry: false })?.isDirectory()) continue; }
		catch { continue; }
		const dir = canonicalPath(source);
		if (walked.has(dir)) continue;
		walked.add(dir);
		add(dir);
		const own = marked(dir), above = inside(path.dirname(dir));
		repository ||= own || above;
	}
	if (repository) files.add(globalExcludes(home));
	return { files, limited: left < 0 };
}

/**
 * A stamp of each project source of each folder: its kind, and a file's size
 * and modification time. A missing source counts, so a new file changes the
 * stamp. Folders are read in name order without dot entries, as omp's own
 * scans skip them. The ignore files that can hide a source count too, and so do
 * the spheres that each folder matches, which a project marker can change.
 * After 4000 entries in all the stamp ends with a fixed mark and is unverified.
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
	const stamps: string[] = [];
	const ids = [...new Set([...DISCOVERY_SETTINGS, ...(scan.policy.present ? scan.policy.spheres.flatMap(sphere => Object.keys(sphere.settings)) : [])])].sort();
	for (const name of SETTINGS_FILES) {
		const file = path.join(agentDir, name), read = layer(file, name.endsWith(".json") ? json : yaml);
		if (read.exists && !read.config) unverified = true;
		stamps.push(`${file}\0${!read.exists ? "-" : read.config ? JSON.stringify(pickSettings(read.config, ids)) : "?"}`);
	}
	// Both folders that omp could keep plugins in (utils dirs.ts DirResolver); a missing one stamps as missing.
	const profile = ompProfileName(), named = profile && profile !== "default" ? ["profiles", profile] : [];
	const data = process.env.XDG_DATA_HOME;
	const pluginDirs = [path.join(home, process.env.PI_CONFIG_DIR || ".omp", ...named, "plugins"), ...(data ? [path.join(data, "omp", ...named, "plugins")] : [])];
	for (const name of IN_AGENT_DIR) sources.add(path.join(agentDir, name));
	for (const name of IN_HOME) sources.add(path.join(home, name));
	for (const dir of pluginDirs) for (const name of IN_PLUGINS_DIR) sources.add(path.join(dir, name));
	// A lone sphere always matches its own folder. Keep the old receipt when no other
	// sphere, placement or project entry can change that match through a second anchor.
	const variableMatch = scan.policy.present && (scan.policy.spheres.length > 1 ||
		Object.keys(scan.policy.placements).length > 0 || Object.keys(scan.policy.projects).length > 0);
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
		const { plan } = projectKit(scan, folder), startup = plan.startupSources;
		if (variableMatch) stamps.push(`${folder}\0spheres\0${JSON.stringify([plan.spheres, plan.allow, plan.deny])}`);
		// Retargeting a link can change the winner without changing the policy, inventory or set of roots.
		if (scan.policy.present && scan.policy.projects[folder]?.bundles) stamps.push(`${folder}\0bundles\0${JSON.stringify(startup)}`);
		const skills = configured(layers, userYaml, config => isMap(config.skills) ? config.skills.customDirectories : undefined);
		const extensions = configured(layers, userYaml, config => config.extensions);
		if (!skills || !extensions) unverified = true;
		for (const entry of [...skills ?? [], ...startup.flatMap(source => source.setting === "skills.customDirectories" ? [source.path] : [])])
			sources.add(resolve(entry));
		for (const entry of [...extensions ?? [], ...startup.flatMap(source => source.setting === "extensions" ? [source.path] : [])]) {
			const root = resolve(entry);
			if (bundles.has(canonicalPath(root))) continue;
			try {
				if (fs.statSync(root, { throwIfNoEntry: false })?.isDirectory()) for (const name of IN_EXTENSION_ROOT) sources.add(path.join(root, name));
				else sources.add(root);
			} catch { stamps.push(`${root}\0?`); unverified = true; }
		}
	}
	function* walked() {
		for (const file of sources) if (WALKED.includes(path.basename(file))) yield file;
		for (const bundle of scan.bundles) if (bundle.kind !== "shelf") for (const name of WALKED) {
			const file = path.join(bundle.path, name);
			if (!sources.has(file)) yield file;
		}
	}
	const ignores = ignoreSources(walked(), home);
	for (const file of ignores.files) sources.add(file);
	if (ignores.limited) {
		stamps.push("\0ignore-limit");
		unverified = true;
	}
	let left = STAMP_LIMIT;
	// Each source and each folder entry read takes one from the budget, so a huge folder cannot make the walk long.
	const visit = (file: string): boolean => {
		let stat: fs.Stats | undefined;
		try { stat = fs.statSync(file, { throwIfNoEntry: false }); }
		catch { stamps.push(`${file}\0?`); unverified = true; return true; }
		if (!stat) { stamps.push(`${file}\0-`); return true; }
		if (!stat.isDirectory()) { stamps.push(`${file}\0${stat.isFile() ? "f" : "o"}\0${stat.size}\0${stat.mtimeMs}`); return true; }
		stamps.push(`${file}\0d`);
		const names: string[] = [];
		let dir: fs.Dir;
		try { dir = fs.opendirSync(file); }
		catch { stamps.push(`${file}\0?`); unverified = true; return true; }
		try {
			for (let entry = dir.readSync(); entry; entry = dir.readSync()) {
				if (left-- <= 0) return false;
				if (!entry.name.startsWith(".")) names.push(entry.name);
			}
		} catch { stamps.push(`${file}\0?`); unverified = true; return true; }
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
