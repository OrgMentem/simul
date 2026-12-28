import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile, projectFacts } from "../anchors.ts";
import { bundleModules, moduleName, SPHERES_BUNDLE, SPHERES_SKILLS } from "../bundle.ts";
import { ompProfile } from "../move/common.ts";
import { files, isUnder, linkedEntries, linkFolder, policyAddress } from "../paths.ts";
import { planStartup, skillMatches, type PlanInput } from "../plan.ts";
import { array, isMap, KIT_ITEMS, kitFolderOf, kitItemName, projectBundleScope, projectsFolderOf, type SpheresFile, problemText } from "../spheres-file.ts";
import { readActivePolicy } from "./deny-policy.ts";
import { isRulePathFilter, ruleRegex } from "./engine/fields.ts";
import { deployedLink, ownerIndex } from "./scan-owners.ts";
import { localState, plainConsent } from "./owners/index.ts";
import { KIT_VERSION, type KitBundle, type KitItem, type KitKind, type KitNotice, type KitOwner } from "./types.ts";
import { configuredPackages, managedSourceAt, projectBundleAccess, scopedSourceSkills, sourceGeneration } from "../source-generation.ts";
import { itemNotice, provenanceSphere } from "./proactive.ts";
import { ruleSecrets } from "./rule-secrets.ts";
import { unavailableServers } from "./devbox-unavailable";

const MAX_ITEMS = 3_000;
const MAX_FILE = 256 * 1024;
const MAX_ENTRIES = 12_000;
const MCP_FILES = ["mcp.json", ".mcp.json", "mcp.jsonc", ".mcp.jsonc"];

export interface ScanOptions {
	home?: string;
	agentDir?: string;
	policy?: SpheresFile;
	/** What reading `policy` reported; only with `policy`. */
	policyWarnings?: string[];
	items?: KitItem[];
	consent?: readonly string[];
	chezmoi?: string | false;
}

export interface KitScan {
	version: number;
	home: string;
	agentDir: string;
	policyFile: string;
	policy: SpheresFile;
	bundles: KitBundle[];
	baseline: ItemSettings;
	items: KitItem[];
	notices: KitNotice[];
	kitFolder?: string;
	defaultKitFolder: string;
}

export interface ItemSettings {
	disabledExtensions: string[];
	"skills.ignoredSkills": string[];
	"task.disabledAgents": string[];
}


export function kitLocation(home: string) {
	const { spheresFile, focus } = files(process.env, home);
	return { policyFile: spheresFile, kitFolder: path.join(path.dirname(policyAddress(spheresFile, process.env, home)), "kit"), stateDir: path.dirname(focus) };
}

function* directory(dir: string, notices: KitNotice[], budget: { left: number }) {
	try {
		const handle = fs.opendirSync(dir);
		try {
			const entries: string[] = [];
			for (; budget.left > 0; budget.left--) {
				const entry = handle.readSync();
				if (!entry) break;
				if (!entry.name.startsWith(".")) entries.push(entry.name);
			}
			yield* entries.sort();
		} finally { handle.closeSync(); }
	} catch (e) {
		const code = (e as NodeJS.ErrnoException).code;
		if (code !== "ENOENT" && code !== "ENOTDIR") notices.push({ path: dir, message: "Cannot read folder" });
	}
}

function metadata(file: string, notices: KitNotice[]): string | undefined {
	let fd: number | undefined;
	try {
		fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
		const stat = fs.fstatSync(fd);
		if (!stat.isFile()) return;
		if (stat.size > MAX_FILE) { notices.push({ path: file, message: "File exceeds the metadata limit" }); return; }
		const bytes = Buffer.allocUnsafe(stat.size);
		return bytes.toString("utf8", 0, fs.readSync(fd, bytes));
	} catch (e) {
		const code = (e as NodeJS.ErrnoException).code;
		if (code !== "ENOENT" && code !== "ENOTDIR") notices.push({ path: file, message: "Cannot read file" });
	} finally { if (fd !== undefined) fs.closeSync(fd); }
}

type AddItem = (item: KitItem, brokenLink?: boolean) => void;
function manifest(root: KitBundle, file: string, kind: KitKind, notices: KitNotice[], add: AddItem, origins?: Map<string, string[]>) {
	const text = metadata(file, notices);
	if (text === undefined) {
		const link = kind === "skill" ? path.dirname(file) : file;
		if (deployedLink(link) && !fs.existsSync(link))
			add({ kind, name: kind === "skill" ? path.basename(link) : path.parse(link).name, path: file, bundle: root.path }, true);
		return;
	}
	const matches = kind === "rule" ? ruleSecrets(text) : [];
	for (const { line, category } of matches)
		notices.push(itemNotice(root, file, "rule-secret", "Possible secret in a rule", "review-rule", "Review rule", { line, category }));
	const head = /^(?:\uFEFF)?---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(text);
	let fields: unknown;
	try { fields = head && Bun.YAML.parse(head[1]); }
	catch { if (kind !== "skill") { notices.push({ path: file, message: "Cannot read frontmatter" }); return; } }
	const shape = isMap(fields) ? fields : {};
	if (kind === "skill") {
		const category = !isMap(fields) ? "front-matter"
			: typeof shape.description !== "string" || !shape.description.trim() ? "blank-description" : undefined;
		if (category) notices.push(itemNotice(root, file, "broken-skill", category === "front-matter" ? "Missing or invalid front matter" : "Blank skill description",
			"open-skill", "Open skill", { category }));
		const raw = shape["x-omp-provenance"];
		if (!category && root.kind === "learned" && isMap(raw) && Array.isArray(raw.projects) && raw.projects.length <= 20 &&
			raw.projects.every(project => typeof project === "string")) origins?.set(file, raw.projects as string[]);
	}
	if (kind === "rule" && shape.condition != null) {
		const patterns = Array.isArray(shape.condition) ? shape.condition : [shape.condition];
		try {
			for (const pattern of patterns) {
				if (typeof pattern !== "string") throw new Error("Expected text");
				if (!isRulePathFilter(pattern)) ruleRegex(pattern);
			}
		} catch {
			notices.push({ path: file, message: "The rule has an invalid regular expression" });
		}
	}
	const name = (kind === "agent" || kind === "skill") && typeof shape.name === "string" && shape.name.trim()
		? shape.name.trim() : kind === "skill" ? path.basename(path.dirname(file)) : path.basename(file).replace(/\.(md|mdc)$/, "");
	// What omp rejects in a skill's front matter. A description is optional in a bundle, so the check says why only when omp did not load it.
	const skip: KitItem["skip"] = kind !== "skill" ? undefined : /[\\/]/.test(name) ? "name-separator" : !shape.description ? "no-description" : undefined;
	const fullDescription = typeof shape.description === "string" && !matches.length ? shape.description : undefined;
	const description = fullDescription?.slice(0, 1024);
	const descriptionTokens = kind === "skill" ? Math.ceil((fullDescription?.replace(/\s+/g, " ").trim().length ?? 0) / 4) : undefined;
	const chars = kind === "rule" && shape.alwaysApply === true ? text.length - (head?.[0].length ?? 0)
		: kind === "skill" || kind === "agent" ? name.length + (description?.length ?? 0) : 0;
	add({ kind, name, path: file, bundle: root.path, ...(description && { description }), ...(chars && { tokens: Math.ceil(chars / 4) }),
		...((kind === "rule" || kind === "skill") && shape.enabled === false && { disabled: true }),
		...(skip && { skip }),
		...(descriptionTokens !== undefined && { descriptionTokens }),
		...(kind === "skill" && (shape.hide === true || shape.disableModelInvocation === true) && { hidden: true }) });
}

function readMcp(root: KitBundle, file: string, notices: KitNotice[], add: (i: KitItem) => void) {
	const text = metadata(file, notices);
	if (text === undefined) return;
	try {
		const parsed: unknown = Bun.JSONC.parse(text);
		if (!isMap(parsed) || !isMap(parsed.mcpServers)) return;
		for (const [name, value] of Object.entries(parsed.mcpServers)) if (isMap(value))
			add({ kind: "mcp", name, path: file, bundle: root.path, ...(value.enabled === false && { disabled: true }) });
		// A server the devbox copy left out still shows in Kit, off; its secret status says why.
		for (const { server, reason } of unavailableServers(file)) if (!Object.hasOwn(parsed.mcpServers, server))
			add({ kind: "mcp", name: server, path: file, bundle: root.path, unavailable: reason });
	} catch { notices.push({ path: file, message: "Cannot read MCP configuration" }); }
}

function inventory(root: KitBundle, notices: KitNotice[], budget: { left: number }, add: AddItem, selected?: readonly string[], origins?: Map<string, string[]>) {
	const dir = root.path;
	if (root.kind === "learned") {
		for (const name of directory(dir, notices, budget)) manifest(root, path.join(dir, name, "SKILL.md"), "skill", notices, add, origins);
		return;
	}
	const generation = sourceGeneration(dir);
	if (generation !== undefined) {
		if (generation) for (const name of directory(generation, notices, budget))
			manifest(root, path.join(generation, name, "SKILL.md"), "skill", notices, add);
		return;
	}
	const includes = (name: string) => !selected || selected.includes(name);
	// omp reads only skills/<name>/SKILL.md: not a SKILL.md in skills/ itself, and not the
	// folders inside a skill (scripts, node_modules), which hold its own files.
	const skills = path.join(dir, "skills");
	if (includes("skills")) for (const name of directory(skills, notices, budget))
		if (name !== "SKILL.md") manifest(root, path.join(skills, name, "SKILL.md"), "skill", notices, add);
	for (const [sub, kind] of [["agents", "agent"], ["rules", "rule"], ["commands", "command"]] as const) {
		if (!includes(sub)) continue;
		const folder = path.join(dir, sub);
		for (const name of directory(folder, notices, budget)) if (/\.md$/.test(name) || kind === "rule" && /\.mdc$/.test(name))
			manifest(root, path.join(folder, name), kind, notices, add);
	}
	for (const name of MCP_FILES) if (includes(name)) readMcp(root, path.join(dir, name), notices, add);
	if (!selected && root.kind !== "external") for (const file of bundleModules(root.kind === "global" ? path.join(dir, "extensions") : dir)) {
		add({ kind: "extension", name: moduleName(file), path: file, bundle: dir });
	}
}

export function profileConfig(agentDir: string, notices: KitNotice[]) {
	const text = metadata(path.join(agentDir, "config.yml"), notices) ?? metadata(path.join(agentDir, "config.yaml"), notices);
	if (text === undefined) return;
	try {
		const config: unknown = Bun.YAML.parse(text);
		if (isMap(config)) return config;
	} catch { notices.push({ path: agentDir, message: "Cannot read omp's configuration" }); }
}

/** The servers that `/mcp disable` hides, whatever source defines them. */
function userDisabledServers(agentDir: string): unknown[] {
	try {
		const file: unknown = Bun.JSONC.parse(metadata(path.join(agentDir, "mcp.json"), []) ?? "{}");
		return array(isMap(file) && file.disabledServers);
	} catch { return []; }
}

const SPHERES_OWNER: KitOwner = { kind: "unmanaged", root: SPHERES_BUNDLE, writable: false, reason: "Spheres ships this; a release updates it" };

/** What the Move to Kit picker says instead of offering `root`: the plan would refuse it. */
function adoptBlock(root: string, home: string): KitBundle["adoptBlock"] {
	let names: string[];
	try { names = fs.readdirSync(root).filter(kitItemName); }
	catch (error) {
		const code = (error as NodeJS.ErrnoException).code;
		if (code === "ENOENT" || code === "ENOTDIR") return undefined;
		throw error;
	}
	if (!names.length) return { why: "empty" };
	// An item is a top-level entry, or one entry inside a plain kind folder such as skills/.
	const targets: string[] = [];
	const top = linkedEntries(root, names);
	for (const name of names) {
		const link = top.get(name);
		if (link) { targets.push(link); continue; }
		const folder = path.join(root, name);
		if (!fs.lstatSync(folder).isDirectory() || !(KIT_ITEMS as readonly string[]).includes(name)) return undefined;
		// Dotfiles such as .DS_Store are not items; skill discovery skips them too.
		const inner = fs.readdirSync(folder).filter(entry => !entry.startsWith("."));
		const links = linkedEntries(folder, inner);
		if (links.size < inner.length) return undefined;
		targets.push(...links.values());
	}
	if (!targets.length) return { why: "empty" };
	const target = linkFolder(targets, home);
	return { why: "links", ...(target && { target }) };
}

function itemSettings(config?: Record<string, unknown>, base?: ItemSettings): ItemSettings {
	const strings = (value: unknown, previous?: string[]) => Array.isArray(value)
		? value.filter((entry): entry is string => typeof entry === "string") : previous ?? [];
	return {
		disabledExtensions: strings(config?.disabledExtensions, base?.disabledExtensions),
		"skills.ignoredSkills": strings(isMap(config?.skills) ? config.skills.ignoredSkills : undefined, base?.["skills.ignoredSkills"]),
		"task.disabledAgents": strings(isMap(config?.task) ? config.task.disabledAgents : undefined, base?.["task.disabledAgents"]),
	};
}


/** Read the spheres file once for two scans that must see the same one. */
export function kitPolicy(): Pick<ScanOptions, "policy" | "policyWarnings"> {
	const home = os.homedir(), agentDir = ompProfile();
	const { policy, warnings } = readActivePolicy(kitLocation(home).policyFile, home, () => agentDir);
	return { policy, policyWarnings: warnings };
}

function plainDirectory(folder: string): boolean {
	try { return fs.lstatSync(folder, { throwIfNoEntry: false })?.isDirectory() === true; }
	catch { return false; }
}

export function scanKit(options: ScanOptions = {}): KitScan {
	const home = options.home ?? os.homedir();
	const agentDir = options.agentDir ?? ompProfile();
	const { policyFile, kitFolder } = kitLocation(home);
	const selected = options.policy ? { policy: options.policy, warnings: options.policyWarnings ?? [] } : readActivePolicy(policyFile, home, () => agentDir);
	const policy = canonicalSpheresFile(selected.policy);
	const state = localState(agentDir, policyFile, home);
	const notices: KitNotice[] = [
		...policy.problems.map(problem => ({ path: state.policy, message: problemText(problem) })),
		...selected.warnings.map(message => ({ path: state.policy, message })),
	];
	const configured = kitFolderOf(policy, home);
	const selectedFolder = configured ? canonicalPath(configured.path) : kitFolder;
	const consent = options.consent;
	const writable = consent ? (file: string) => consent.find(root => isUnder(file, root)) : plainConsent(state);
	const localShelf = path.join(path.dirname(kitFolder), "shelf");
	const own = ownerIndex({ home, kitFolder: selectedFolder, kitTrusted: selectedFolder === state.kit && !state.kitNeedsConsent,
		localShelf, consent: writable, chezmoi: options.chezmoi }, notices);
	const roots = new Map<string, KitBundle>();
	const addRoot = (raw: string, kind: KitBundle["kind"], sphere?: string) => {
		const root = path.resolve(raw);
		const key = canonicalPath(root);
		const entry = roots.get(key);
		if (entry) { if (sphere && !entry.spheres.includes(sphere)) entry.spheres.push(sphere); return entry; }
		const managedSource = managedSourceAt(key);
		const bundle: KitBundle = { path: root, kind, spheres: sphere ? [sphere] : [],
			...(kind === "sphere" && { plainDirectory: plainDirectory(root) }),
			owner: own(root, root, kind === "package"), ...(managedSource && { managedSource: true }),
			...(writable(key) !== undefined && { consent: true }) };
		roots.set(key, bundle);
		return bundle;
	};
	addRoot(agentDir, "global");
	addRoot(path.join(agentDir, "managed-skills"), "learned");
	addRoot(path.join(home, ".agents"), "external");
	if (policy.present && fs.existsSync(SPHERES_SKILLS)) {
		addRoot(SPHERES_BUNDLE, "spheres");
		roots.get(canonicalPath(SPHERES_BUNDLE))!.owner = SPHERES_OWNER;
	}
	const shelf = configured ? path.join(selectedFolder, "shelf") : state.shelf;
	addRoot(shelf, "shelf");
	if (fs.existsSync(localShelf) && canonicalPath(shelf) !== canonicalPath(localShelf)) {
		addRoot(localShelf, "shelf");
		roots.get(canonicalPath(localShelf))!.localShelf = true;
	}
	const adoptedSources = new Map<string, string>();
	for (const [name, record] of Object.entries(configured?.bundles ?? {})) {
		const root = path.join(selectedFolder, "bundles", name);
		adoptedSources.set(canonicalPath(record.source), root);
		addRoot(root, "sphere").movedFrom = record.source;
	}
	const addName = (bundle: KitBundle, name: string) => {
		if (name !== bundle.path && name !== bundle.movedFrom && !bundle.names?.includes(name)) (bundle.names ??= []).push(name);
	};
	/** The bundle that a path in the spheres file means. */
	const addNamed = (root: string, sphere?: string) => {
		const bundle = addRoot(adoptedSources.get(canonicalPath(root)) ?? root, "sphere", sphere);
		addName(bundle, path.resolve(root));
		return bundle;
	};
	if (policy.present && selected.policy.present) for (const [i, sphere] of policy.spheres.entries()) {
		const folder = projectsFolderOf(sphere), written = projectsFolderOf(selected.policy.spheres[i]);
		for (const root of [...(folder ? [path.join(folder, ".agents")] : []), ...sphere.bundles]) {
			const real = canonicalPath(root);
			const bundle = addNamed(root, sphere.name);
			if (folder && root === path.join(folder, ".agents")) {
				bundle.ownSphere = sphere.name;
				addName(bundle, path.join(written!, ".agents"));
			}
			// Several spheres can name one bundle: probe it once.
			if (configured && bundle.adoptable === undefined && !bundle.managedSource && !adoptedSources.has(real) && !isUnder(real, selectedFolder) && real === root) {
				try {
					const block = adoptBlock(root, home);
					bundle.adoptable = true;
					if (block) bundle.adoptBlock = block;
				} catch (error) {
					if (!(error as NodeJS.ErrnoException).code) throw error;
					// Kit cannot offer this folder for Move to Kit; the other bundles still show.
					bundle.adoptable = false;
					notices.push({ path: root, message: "Cannot read folder" });
				}
			}
		}
	}
	const kitBundles = path.join(selectedFolder, "bundles");
	for (const name of directory(kitBundles, notices, { left: MAX_ENTRIES })) {
		const root = path.join(kitBundles, name);
		try { if (fs.lstatSync(root).isDirectory() && sourceGeneration(root) !== null) addRoot(root, "sphere"); }
		catch { /* The folder disappeared while scanning. */ }
	}
	const localSources = path.join(path.dirname(state.dir), "kit-sources", "bundles");
	for (const name of directory(localSources, notices, { left: MAX_ENTRIES })) {
		const root = path.join(localSources, name);
		if (sourceGeneration(root)) addRoot(root, "sphere");
	}
	const config = profileConfig(agentDir, notices);
	for (const pkg of configuredPackages(config?.extensions, home)) addRoot(pkg, "package");
	// A project can be the only reference. Keep the kind and spelling of any root Kit already knows.
	let canonicalHome: string | undefined;
	if (policy.present) for (const [project, entry] of Object.entries(policy.projects)) {
		if (!entry.bundles) continue;
		canonicalHome ??= canonicalPath(home);
		if (!projectBundleScope(policy, project, canonicalHome)) {
			notices.push({ project, message: "Home and whole spheres cannot use project bundles" });
			continue;
		}
		for (const root of entry.bundles) {
			const real = canonicalPath(root);
			if (!projectBundleScope(policy, real, canonicalHome)) {
				notices.push({ path: root, project, message: "A bundle cannot cover home or a whole sphere" });
				continue;
			}
			const bundle = addNamed(root);
			if (bundle.kind !== "sphere" || bundle.managedSource) {
				notices.push({ path: root, project, message: "A project can only use a plain bundle" });
				continue;
			}
			// All references from one project are consecutive, including aliases for the same bundle.
			if (bundle.projects?.at(-1) !== project) (bundle.projects ??= []).push(project);
		}
	}
	const bundles = [...roots.values()];
	const items: KitItem[] = [];
	const origins = new Map<string, string[]>();
	const budget = { left: MAX_ENTRIES };
	let capped = false;
	for (const bundle of bundles) {
		if (options.items || capped || budget.left === 0) break;
		inventory(bundle, notices, budget, (item, brokenLink) => {
			if (items.length >= MAX_ITEMS) { capped = true; return; }
			item.owner = bundle.kind === "learned" ? { kind: "unmanaged", root: bundle.path, writable: false, reason: "omp owns Learned" }
				: bundle.kind === "spheres" ? SPHERES_OWNER : own(item.path, bundle.path, bundle.kind === "package", item.kind, brokenLink);
			items.push(item);
		}, undefined, origins);
	}
	// Retained items load from the source, but Kit groups them with their bundle.
	if (!options.items) for (const [name, record] of Object.entries(configured?.bundles ?? {})) {
		if (!record.keepSource) continue;
		const root = path.join(selectedFolder, "bundles", name);
		const bundle = roots.get(canonicalPath(root));
		if (!bundle) continue;
		if (record.sourceEntries?.length && !capped) inventory({ ...bundle, path: record.source }, notices, budget, (item, brokenLink) => {
			if (items.length >= MAX_ITEMS) { capped = true; return; }
			items.push({ ...item, bundle: root, owner: own(item.path, record.source, false, item.kind, brokenLink) });
		}, record.sourceEntries);
		for (const entry of record.sourceModules ?? []) {
			const file = path.join(record.source, entry);
			if (!fs.existsSync(file)) continue;
			if (items.length >= MAX_ITEMS) { capped = true; break; }
			items.push({ kind: "extension", name: moduleName(file), path: file, bundle: root, owner: own(file, root) });
		}
	}
	if (capped || budget.left === 0) notices.push({ message: "Static scan reached its item or folder limit" });
	const baseline = itemSettings(config), allowedServers = array(isMap(config?.mcp) && config.mcp.allowedServers), disabledServers = userDisabledServers(agentDir);
	for (const item of items) {
		const { kind, name } = item;
		if (baseline.disabledExtensions.includes(kind === "extension" ? `extension-module:${name}` : `${kind}:${name}`)
			|| kind === "skill" && baseline["skills.ignoredSkills"].some(glob => skillMatches(glob, name))
			|| kind === "agent" && baseline["task.disabledAgents"].includes(name)
			|| kind === "mcp" && (disabledServers.includes(name) || allowedServers.length > 0 && !allowedServers.includes(name))) item.switchedOff = true;
	}
	const scan: KitScan = { version: KIT_VERSION, home, agentDir, policyFile: state.policy, policy, bundles, items: options.items ?? items, notices, baseline,
		defaultKitFolder: kitFolder, kitFolder: configured?.path };
	const learned = bundles.find(bundle => bundle.kind === "learned");
	if (learned) for (const item of items) {
		const projects = origins.get(item.path);
		const sphere = projects && provenanceSphere(scan, projects);
		if (sphere) notices.push(itemNotice(learned, item.path, "learned-skill", `Learned in projects in ${sphere}`, "move-learned", "Review move",
			{ sphere, skill: item.name, urgency: "review" }));
	}
	return scan;
}

export function kitPlan(policy: SpheresFile, home: string, project: string, settings: Pick<PlanInput, "read" | "refuse" | "projectBundleAllowed">, remotes?: string[], plannedDirs?: ReadonlySet<string>,
	previewMarker?: (file: string, root: string) => boolean | undefined, newRepo = false, envSpheres?: string) {
	const facts = projectFacts(project, undefined, remotes === undefined && policy.present &&
		policy.spheres.some(s => s.auto_adds.some(a => a.kind === "remote")), newRepo);
	if (remotes) facts.remotes = remotes;
	if (previewMarker) {
		const live = facts.markerExists, root = facts.project_keys[0];
		facts.markerExists = (relative, bridge) => previewMarker(path.resolve(root, relative), root) ?? live?.(relative, bridge) ?? false;
	}
	return planStartup({
		spheresFile: policy, home, anchors: facts.anchors, project: facts, envSpheres,
		isDir: p => {
			if (plannedDirs?.size && (plannedDirs.has(p) || plannedDirs.has(canonicalPath(p)))) return true;
			try { return fs.statSync(p, { throwIfNoEntry: false })?.isDirectory() === true; }
			catch { return false; }
		},
		pathKey: p => canonicalPath(path.resolve(project, p === "~" ? home : p.startsWith("~/") ? home + p.slice(1) : p)),
		sourceSkills: (bundle, spheres) => scopedSourceSkills(bundle, policy, spheres),
		ownSkills: SPHERES_SKILLS,
		...settings,
		projectBundleAllowed: settings.projectBundleAllowed ?? projectBundleAccess(home, ompProfile, () => configuredPackages(settings.read("extensions")?.value, home)),
	});
}

/** A draft may supply changed policy and item overlays without writing either. */
export function projectKit(kit: KitScan, project: string, plannedDirs?: ReadonlySet<string>, remotes?: string[], newRepo = false, envSpheres?: string) {
	const baseline = itemSettings(profileConfig(path.join(project, ".omp"), []), kit.baseline);
	const plan = kitPlan(kit.policy, kit.home, project, {
		projectBundleAllowed: projectBundleAccess(kit.home, () => kit.agentDir, function* () {
			for (const bundle of kit.bundles) if (bundle.kind === "package") yield bundle.path;
		}),
		read: id => id === "extensions" || id === "skills.customDirectories" ? { kind: "array", value: [] }
			: Object.hasOwn(baseline, id) ? { kind: "array", value: baseline[id as keyof ItemSettings] } : undefined,
		refuse: () => null,
	}, remotes, plannedDirs, undefined, newRepo, envSpheres);
	const bundles = new Set(plan.bundles);
	const visible = new Set(kit.bundles.filter(b => b.kind !== "shelf" && b.kind !== "sphere").map(b => b.path));
	const setting = (id: keyof ItemSettings) => (plan.writes.find(w => w.id === id)?.value as string[] | undefined) ?? baseline[id];
	return { plan, filters: { disabled: setting("disabledExtensions"), ignoredSkills: setting("skills.ignoredSkills"), disabledAgents: setting("task.disabledAgents") },
		items: kit.items.filter(item => !item.bundle || visible.has(item.bundle) || bundles.has(canonicalPath(item.bundle))) };
}

/** A sphere or a project uses this bundle, so its link to a file is an item of its own. */
export const attachedBundle = (bundle: KitBundle) => bundle.kind === "sphere" && (bundle.spheres.length > 0 || bundle.projects !== undefined);

/**
 * The bundle of a file that omp found. `attached`: the real paths of the bundles that the checked project uses. A link
 * from elsewhere into another sphere's bundle is not that bundle's item, but a path in an adopted bundle's old folder
 * is still the Kit copy's.
 */
export function sourceBundle(kit: KitScan, file: string, attached: ReadonlySet<string>): KitBundle | undefined {
	if (!path.isAbsolute(file)) return;
	const real = canonicalPath(file);
	const found = kit.bundles.findLast(bundle => {
		if (isUnder(file, bundle.path)) return true;
		const root = canonicalPath(bundle.path);
		return isUnder(file, root) || isUnder(real, root) && (!attachedBundle(bundle) || attached.has(root));
	});
	if (found) return found;
	const folder = kitFolderOf(kit.policy, kit.home);
	if (folder) for (const [name, { source }] of Object.entries(folder.bundles)) {
		if (!isUnder(file, source) && !isUnder(file, canonicalPath(source))) continue;
		const copy = canonicalPath(path.join(folder.path, "bundles", name));
		if (isUnder(real, copy)) return kit.bundles.find(bundle => canonicalPath(bundle.path) === copy);
	}
}
