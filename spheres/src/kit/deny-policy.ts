import * as fs from "node:fs";
import * as path from "node:path";
import { array, isMap, pointer, readSpheresFile, spheresFileFrom, splitItem, type SpheresFile } from "../spheres-file.ts";

export const RULE_ITEMS = "rule_items";
export type PolicyCapability = "rule-lists-v1" | "project-deny-v1";
const DISABLE = "extension-module:simul-spheres";

export interface RuleSupport {
	supported: boolean;
	profiles: { profile: string; dir: string; extension: string; supported: boolean; reason?: string }[];
	warnings: string[];
}

/**
 * Whether the extension of every omp profile on this host reads `capability`.
 * This check reads installed files. It does not start omp or load a profile's code.
 */
export function ruleProfileSupport(home: string, agentDir: string, env = process.env, runtime = true, capability: PolicyCapability = "rule-lists-v1"): RuleSupport {
	const line = new RegExp(`^// simul-spheres policy capability: ${capability}$`, "m");
	const root = path.join(home, env.PI_CONFIG_DIR || ".omp");
	const profiles = new Map<string, string>();
	const add = (dir: string, label: string) => {
		let key = dir;
		try { key = fs.realpathSync(dir); } catch { /* Missing is a failed check. */ }
		if (!profiles.has(key)) profiles.set(key, label);
	};
	const defaultDir = path.join(root, "agent");
	if (fs.existsSync(defaultDir)) add(defaultDir, "default");
	const named = path.join(root, "profiles");
	let incomplete = false;
	try {
		for (const entry of fs.readdirSync(named, { withFileTypes: true })) {
			if (!/^[a-z0-9][a-z0-9._-]{0,63}$/.test(entry.name) || entry.name === "default") continue;
			if (entry.isDirectory() || entry.isSymbolicLink()) add(path.join(named, entry.name, "agent"), entry.name);
		}
	} catch (error) { incomplete = (error as NodeJS.ErrnoException).code !== "ENOENT"; }
	add(agentDir, "current");
	const results = [...profiles].map(([dir, profile]) => {
		const extension = path.join(dir, "extensions", "simul-spheres.ts");
		let reason: string | undefined;
		try {
			if (!fs.statSync(extension).isFile() || !line.test(fs.readFileSync(extension, "utf8"))) reason = "Update the extension";
			else {
				const config = ["config.yml", "config.yaml"].map(name => path.join(dir, name)).find(file => fs.existsSync(file));
				if (config && array((Bun.YAML.parse(fs.readFileSync(config, "utf8")) as { disabledExtensions?: unknown } | null)?.disabledExtensions).includes(DISABLE))
					reason = "Enable the extension";
			}
		} catch { reason = "Check the profile and install the extension"; }
		return { profile, dir, extension, supported: reason === undefined, reason };
	});
	const warnings = results.filter(result => !result.supported).map(result => `${result.profile} (${result.dir}): ${result.reason}`);
	if (incomplete) warnings.push(`Cannot read the omp profiles in ${named}`);
	if (!runtime) warnings.push("Update omp: the startup rule filter is not available");
	return { supported: warnings.length === 0, profiles: results, warnings };
}

function ruleOverlay(file: SpheresFile): unknown {
	if (!file.present) return;
	const { editors } = file.raw;
	return isMap(editors) && isMap(editors.simul) ? editors.simul[RULE_ITEMS] : undefined;
}

const isRule = (item: unknown): item is string => typeof item === "string" && item.startsWith("rule:");
function validRuleItems(items: unknown): items is string[] {
	return Array.isArray(items) && items.every(item => isRule(item) && Boolean(splitItem(item)) && !item.includes("*"));
}

/** The compatible root is the only policy an earlier reader sees. Rebase the rule items on that root on every read. */
export function selectRulePolicy(root: SpheresFile, home: string, check: () => RuleSupport) {
	const warnings: string[] = [];
	if (!root.present) return { policy: root, warnings };
	const overlay = ruleOverlay(root);
	const entries = new Map<string, string[]>();
	if (overlay !== undefined && !isMap(overlay)) warnings.push("Invalid rule list overlay. Kit ignores it.");
	for (const [name, items] of Object.entries(isMap(overlay) ? overlay : {})) {
		if (Array.isArray(items) && !items.length) continue;
		if (!Object.hasOwn(root.lists, name)) {
			warnings.push(`Kit ignores the rule overlay for missing list ${name}`);
			continue;
		}
		if (!validRuleItems(items)) {
			warnings.push(`Invalid rule overlay for list ${name}. Kit ignores it.`);
			continue;
		}
		entries.set(name, items);
	}
	const rawRules = Object.values(root.lists).some(list => list.items.some(isRule));
	if (!rawRules && !entries.size) return { policy: root, warnings };
	const support = check();
	if (!support.supported) {
		warnings.push("Rule lists are not active. This host keeps the compatible policy.", ...support.warnings);
		if (!rawRules) return { policy: root, warnings };
	} else if (!entries.size) return { policy: root, warnings };
	const lists = { ...(isMap(root.raw.lists) ? root.raw.lists : {}) };
	for (const [name, list] of Object.entries(root.lists)) {
		const definition = lists[name];
		if (!isMap(definition)) continue;
		const items = array(definition.items);
		if (support.supported) {
			const extra = entries.get(name);
			if (extra) lists[name] = { ...definition, items: [...new Set([...items, ...extra])] };
		} else if (list.items.some(isRule)) lists[name] = { ...definition, items: items.filter(item => !isRule(item)) };
	}
	const policy = spheresFileFrom({ ...root.raw, lists }, home);
	return { policy: policy.present ? { ...policy, ...(root.movingKit && { movingKit: root.movingKit }), problems: root.problems, issues: root.issues } : policy, warnings };
}

/** Validate newly written overlay entries against the candidate root, without changing the compatible policy. */
export function ruleOverlayProblem(file: SpheresFile, name: string): string | undefined {
	const overlay = ruleOverlay(file);
	if (overlay === undefined) return;
	const at = `/editors/simul/${RULE_ITEMS}/${pointer(name)}`;
	if (!isMap(overlay)) return `Invalid rule overlay at ${at}`;
	const items = Object.hasOwn(overlay, name) ? overlay[name] : undefined;
	if (items === undefined) return;
	if (!validRuleItems(items) || (items.length && (!file.present || !Object.hasOwn(file.lists, name)))) return `Invalid rule overlay at ${at}`;
}

export function readActivePolicy(file: string, home: string, agentDir: () => string, runtime = true) {
	return selectRulePolicy(readSpheresFile(file, home), home, () => ruleProfileSupport(home, agentDir(), process.env, runtime));
}
