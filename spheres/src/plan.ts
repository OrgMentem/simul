import * as path from "node:path";
import { array, folderPath, kitAttachmentPath, kitFolderOf, projectBundleScope, projectsFolderOf, isMap, pointer, spherePointer, splitItem, startOnly, type ItemKind, type Problem, type Sphere, type SphereList, type SpheresFile } from "./spheres-file.ts";
import { PROJECT_DENY, starPattern, tied, whichExplain, type Explained, type ProjectFacts } from "./which.ts";
import { hasSkippedDeny, policyState, type PolicyState, type RestartItem } from "./policy-state.ts";
import type { TreeState } from "./touch.ts";

/** How the plan merges a setting's value: arrays unite, records merge by key, the rest replace. */
export type SettingKind = "array" | "record" | "other";

export interface SettingView {
	kind: SettingKind;
	/** The effective value across every layer, as `lookup(id).get(settings)` gives it. */
	value: unknown;
	/**
	 * Entries the effective value does not show but a write must keep: the path-scoped entries
	 * (`{ path, providers }`) of a pathScoped list, which resolve for another cwd after a move.
	 */
	keep?: unknown[];
}

export interface PlanInput {
	/** A present spheres file, paths already canonical (canonicalSpheresFile). */
	spheresFile: SpheresFile;
	/** Anchors of the start folder (anchorsFor). */
	anchors: string[];
	project?: ProjectFacts;
	home: string;
	/** The value of SIMUL_SPHERES, or undefined. */
	envSpheres?: string;
	/** Effective value and kind of a setting; undefined when omp has no setting with this id. */
	read(id: string): SettingView | undefined;
	/** Why omp would refuse `value` for `id` (assertWritable), or null. */
	refuse(id: string, value: unknown): string | null;
	/** Whether a folder exists. */
	isDir(p: string): boolean;
	/** Compare key of an `extensions` or `skills.customDirectories` entry: `~` expanded, symlinks resolved. */
	pathKey(p: string): string;
	/** Reject managed sources and roots reserved for another kind of Kit bundle. */
	projectBundleAllowed?(bundle: string, kitFolder?: string): boolean;
	/** Resolve a managed bundle's active skill generation for this start. */
	sourceSkills?(bundle: string, spheres: readonly string[]): string | null | undefined;
	/** Spheres' own skills folder (SPHERES_SKILLS). It joins `skills.customDirectories` at every start, after the spheres' bundles. */
	ownSkills?: string;
	loadedExtensions?: ReadonlySet<string>;
}

export interface Write {
	id: string;
	value: unknown;
	/** The effective value the plan read for this setting before the write (the person's value, for a plan made over the baseline). */
	before: unknown;
}

/** What `SIMUL_SPHERES` changed at this start (dev/spheres/design-history.md "See the policy" §2). */
export interface SpheresChange {
	/** The variable as given. */
	text: string;
	/** The `which` spheres of the start folder. */
	start: string[];
	/** Spheres the tokens added, in session order. */
	added: string[];
	/** `which` spheres the tokens dropped, in `which` order. */
	dropped: string[];
	warnings: string[];
}

export interface StartupRemoval { sphere?: string; list: string; id: string; setting: string; value: string }
export interface StartupSource { setting: "bundles" | "skills.customDirectories" | "extensions"; path: string }

type BundleOrigin = { sphere: string; project?: never } | { project: string; sphere?: never };

/** The source of each entry that the attach plan took (dev/spheres/design-history.md "See the policy" §2). */
export interface AttachSources {
	/** Each bundle of `Plan.bundles`, with the first sphere or project entry that gave it. */
	bundles: (BundleOrigin & { path: string; loadPath?: string })[];
	/** Each start-only item and the setting that enforces it. */
	remove: StartupRemoval[];
	/**
	 * Each `settings` block entry the plan took: an array, all its entries; a record, the keys this sphere won;
	 * any other type, the sphere that won.
	 */
	settings: { sphere: string; id: string; value: unknown }[];
}

export interface Plan {
	start: Explained;
	/** The attach set: the start folder's spheres after SIMUL_SPHERES, in session order. */
	spheres: string[];
	allow: string[];
	deny: string[];
	/** Bundle folders, in session order, each once. */
	bundles: string[];
	/** The skills folder that this start loads for each bundle of `bundles` that has one: a managed bundle gives its generation or its per-sphere view. */
	skillDirs: ReadonlyMap<string, string>;
	/** The `SIMUL_SPHERES` change; null when the variable is unset or empty. */
	envSpheres: SpheresChange | null;
	sources: AttachSources;
	/** Paths the spheres supply to startup, before executable providers run. */
	startupSources: StartupSource[];
	/** Each deny of `deny`, with every sphere that gives it. */
	denySpheres: Record<string, string[]>;
	/** Attach and `settings` block overrides, in write order; only those whose value changes. */
	writes: Write[];
	/** The model policy for `allow` and `deny` against the values read now (planPolicy), in write order. */
	policy: Write[];
	warnings: string[];
	problems: Problem[];
	policyState: PolicyState;
	startOnly: Set<string>;
}

/**
 * Settings an sphere's `settings` block cannot set: those that pick a model, a provider, an endpoint,
 * credentials, or that send text to another service. Allow and deny are the only model policy.
 * Wider than needed on purpose: a reserved harmless setting costs a warning; a missed one leaks text.
 */
export function reservedSetting(id: string): boolean {
	return (
		/model|provider|fallback|endpoint|url|apikey|backend|credential|account|remote|username|password|spotlight|token$/i.test(id) ||
		/^(auth|memory|mnemopi|hindsight|advisor|prewalk|live|speech|tts|stt|collab|share|telemetry|exa|browser|web|search|searxng)(\.|$)|^dev\.autoqaConsent$/.test(id) ||
		["task.prewalk", "task.agentPrewalk", "task.agentAdvisor", "title.generator", "ttsr.judge",
			// Each can choose a compaction method that a service runs.
			"compaction.methodOrder", "compaction.idleMethodOrder"].includes(id)
	);
}

/** Write order: attach settings first, then other `settings` keys, then deny, then allow last. */
const ATTACH_IDS = ["extensions", "disabledExtensions", "skills.ignoredSkills", "task.disabledAgents", "skills.customDirectories"];
/** The model policy settings, in write order: deny, then allow. Only allow and deny write them. */
export const POLICY_IDS: readonly string[] = ["disabledProviders", "modelRoles", "retry.fallbackChains"];
const pathSetting = (id: string): id is Exclude<StartupSource["setting"], "bundles"> => id === "extensions" || id === "skills.customDirectories";

const strings = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

interface Slot {
	kind: SettingKind;
	base: unknown;
	value: unknown;
	keep: unknown[];
}

/** The next value of each setting a plan touches, starting from its effective value. */
function slots(read: (id: string) => SettingView | undefined) {
	const next = new Map<string, Slot>();
	const order: string[] = [];
	const slot = (id: string): Slot | undefined => {
		let s = next.get(id);
		if (!s) {
			const view = read(id);
			if (!view) return undefined;
			const value =
				view.kind === "array"
					? Array.isArray(view.value) ? [...view.value] : []
					: view.kind === "record" ? structuredClone(isMap(view.value) ? view.value : {}) : view.value;
			s = { kind: view.kind, base: view.value, value, keep: view.keep ?? [] };
			next.set(id, s);
			order.push(id);
		}
		return s;
	};
	/** One write per setting whose value changed, in `ids` order; kept entries go after the value. */
	const writes = (ids: readonly string[]): Write[] => {
		const out: Write[] = [];
		for (const id of ids) {
			const s = next.get(id)!;
			// An empty merge must not pin an unset list or role map to an empty override.
			if (s.base === undefined && s.kind !== "other" && !Object.keys(s.value as object).length) continue;
			if (Bun.deepEquals(s.value, s.base)) continue;
			out.push({ id, value: s.keep.length ? unite(s.value as unknown[], s.keep, x => JSON.stringify(x)) : s.value, before: s.base });
		}
		return out;
	};
	return { next, order, slot, writes };
}

export interface SpheresOverride {
	/** Final membership after the tokens, by name. */
	member: Map<string, boolean>;
	warnings: string[];
	problems: Problem[];
}

/** SIMUL_SPHERES: `+name`, `-name`, `none`, split on `,` or white space, left to right; the last token for a name counts. */
export function parseEnvSpheres(text: string | undefined, start: string[], known: Set<string>): SpheresOverride {
	const member = new Map<string, boolean>(start.map(n => [n, true]));
	const warnings: string[] = [];
	const problems: Problem[] = [];
	for (const [i, token] of (text ?? "").split(/[\s,]+/).filter(Boolean).entries()) {
		if (token === "none") {
			for (const n of member.keys()) member.set(n, false);
			continue;
		}
		const sign = token[0];
		const name = token.slice(1);
		if ((sign !== "+" && sign !== "-") || !name) {
			warnings.push(`SIMUL_SPHERES: "${token}" is not +name, -name or none; skipped`);
			problems.push({ code: "invalid_env_token", at: `/SIMUL_SPHERES/${i}` });
			continue;
		}
		if (!known.has(name)) {
			warnings.push(`SIMUL_SPHERES: no sphere "${name}" in the spheres file; skipped`);
			problems.push({ code: "unknown_env_sphere", at: `/SIMUL_SPHERES/${i}` });
			continue;
		}
		member.set(name, sign === "+");
	}
	return { member, warnings, problems };
}

/** Union of `add` into `base`, each entry once by `key`, base order first. */
function unite(base: unknown[], add: unknown[], key: (x: unknown) => string, added?: (x: unknown, key: string) => void): unknown[] {
	const out = [...base];
	const seen = new Set(out.map(key));
	for (const x of add) {
		const k = key(x);
		if (seen.has(k)) continue;
		seen.add(k);
		out.push(x);
		added?.(x, k);
	}
	return out;
}

/** The startup plan for one start folder. Pure: every disk fact comes through the input functions. */
export function planStartup(input: PlanInput): Plan {
	const { spheresFile, home } = input;
	const problems = [...spheresFile.problems];
	const warnings = problems.map(({ code, at }) => `${code}${at ? ` at ${at}` : ""}`);
	const start = whichExplain(input.project ?? input.anchors, spheresFile, home);
	const empty: Plan = { start, spheres: [], allow: [], deny: [], bundles: [], skillDirs: new Map(), envSpheres: null, sources: { bundles: [], remove: [], settings: [] }, startupSources: [], denySpheres: {}, writes: [], policy: [], warnings, problems, policyState: policyState(spheresFile), startOnly: new Set() };
	if (!spheresFile.present) return empty;

	const byName = new Map<string, Sphere>(spheresFile.spheres.map(d => [d.name, d]));
	const natural = start.otherByHand ? [] : start.spheres;
	const override = parseEnvSpheres(input.envSpheres, natural, new Set(byName.keys()));
	warnings.push(...override.warnings);
	problems.push(...override.problems);
	const isMember = (n: string) => override.member.get(n) === true;

	const added = spheresFile.spheres.map(d => d.name).filter(n => isMember(n) && !natural.includes(n));
	const spheres = [...natural.filter(isMember), ...added];
	const allow = start.otherByHand ? [] : [...new Set(start.hits.filter(h => tied(h, start.hits[0]) && isMember(h.name)).flatMap(h => h.allow))];
	const deny = [...new Set([...start.deny, ...added.flatMap(n => byName.get(n)!.deny)])];
	// A Map, so a deny named like an Object member (`constructor`) is a name like any other.
	const byDeny = new Map<string, string[]>();
	for (const [name, ls] of [...start.hits.map(h => [h.name, h.deny] as const), ...added.map(n => [n, byName.get(n)!.deny] as const), [PROJECT_DENY, start.projectDeny] as const])
		for (const l of ls) {
			const ds = byDeny.get(l) ?? [];
			if (!ds.includes(name)) ds.push(name);
			byDeny.set(l, ds);
		}
	const denySpheres = Object.fromEntries(byDeny);
	const text = input.envSpheres?.trim() ?? "";
	const envSpheres: SpheresChange | null = text ? { text, start: natural, added, dropped: natural.filter(n => !isMember(n)), warnings: override.warnings } : null;
	const sources: AttachSources = { bundles: [], remove: [], settings: [] };
	const startupSources: StartupSource[] = [];

	const keyOf = (id: string) =>
		pathSetting(id)
			? (x: unknown) => (typeof x === "string" ? input.pathKey(x) : JSON.stringify(x))
			: (x: unknown) => (typeof x === "string" ? x : JSON.stringify(x));

	const { next, order, slot, writes } = slots(input.read);
	const addAll = (id: string, entries: unknown[], explicit = false) => {
		if (!entries.length) return;
		const s = slot(id);
		if (!s) return;
		s.value = unite(s.value as unknown[], entries, keyOf(id), explicit && pathSetting(id) ? (entry, key) => {
			if (typeof entry === "string" && entry) startupSources.push({ setting: id, path: key });
		} : undefined);
	};

	// 1. settings blocks, in session order.
	const recordKeysSet = new Map<string, Set<string>>();
	const scalarSet = new Set<string>();
	for (const name of spheres) {
		const block = byName.get(name)!.settings;
		for (const [id, value] of Object.entries(block)) {
			const at = `${spherePointer(spheresFile, name)}/settings/${pointer(id)}`;
			if (reservedSetting(id)) {
				warnings.push(`sphere ${name}: settings.${id} is model policy; use lists, allow or deny; skipped`);
				problems.push({ code: "reserved_setting", at });
				continue;
			}
			const view = input.read(id);
			if (!view) {
				warnings.push(`sphere ${name}: omp has no setting ${id}; skipped`);
				problems.push({ code: "unknown_setting", at });
				continue;
			}
			const shape = view.kind === "array" && !Array.isArray(value) || view.kind === "record" && !isMap(value);
			const refused = shape ? `expected ${view.kind}` : input.refuse(id, value);
			if (refused) {
				warnings.push(`sphere ${name}: settings.${id}: ${refused}; skipped`);
				problems.push({ code: "invalid_setting", at });
				continue;
			}
			const s = slot(id)!;
			if (s.kind === "array") {
				addAll(id, value as unknown[], true);
				sources.settings.push({ sphere: name, id, value });
			} else if (s.kind === "record") {
				const set = recordKeysSet.get(id) ?? new Set<string>();
				recordKeysSet.set(id, set);
				const won: Record<string, unknown> = Object.create(null);
				for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
					if (set.has(k)) continue;
					set.add(k);
					Object.defineProperty(s.value, k, { value: v, writable: true, enumerable: true, configurable: true });
					won[k] = v;
				}
				if (Object.keys(won).length) sources.settings.push({ sphere: name, id, value: won });
			} else if (!scalarSet.has(id)) {
				scalarSet.add(id);
				s.value = value;
				sources.settings.push({ sphere: name, id, value });
			}
		}
	}

	const bundles: string[] = [];
	const bundleKeys = new Set<string>();
	const missingBundles = new Set<string>();
	const canonicalHome = start.projectBundles ? input.pathKey(home) : home;
	const kit = kitFolderOf(spheresFile, home);
	type Adoption = { source: string; path: string; loadPath: string; keepSource?: true };
	const adopted = new Map<string, Adoption>();
	// Use in project stores the Kit copy, while the original sphere still names the source.
	const projectCopies = start.projectBundles && new Map<string, Adoption>();
	if (kit) for (const [name, record] of Object.entries(kit.bundles)) {
		const copy = path.join(kit.path, "bundles", name);
		const entry: Adoption = { source: record.source, path: copy, keepSource: record.keepSource,
			loadPath: kitAttachmentPath(kit.path, name, record.attachmentBase ?? record.source) };
		adopted.set(input.pathKey(record.source), entry);
		projectCopies?.set(input.pathKey(copy), entry);
	}
	// Look up the original spelling and index only on a warning. Parsing can have merged several project keys.
	const problemAt = (from: BundleOrigin, p: string, i: number) => {
		if (from.sphere !== undefined) return `${spherePointer(spheresFile, from.sphere)}/bundles/${i}`;
		const projects = spheresFile.raw.projects;
		if (isMap(projects)) for (const [key, entry] of Object.entries(projects)) {
			if (!isMap(entry)) continue;
			const index = array(entry.bundles).findIndex(value => folderPath(value, home) === p);
			const folder = index < 0 ? null : folderPath(key, home);
			if (folder && input.pathKey(folder) === from.project) return `/projects/${pointer(key)}/bundles/${index}`;
		}
		return `/projects/${pointer(from.project)}/bundles/${i}`;
	};
	const attach = (from: BundleOrigin, p: string, own: boolean, i?: number) => {
		const key = input.pathKey(p);
		const warn = (code: string, why: string) => {
			if (i === undefined) return;
			const at = problemAt(from, p, i);
			if (missingBundles.has(at)) return;
			missingBundles.add(at);
			const label = from.sphere !== undefined ? `sphere ${from.sphere}` : `project ${from.project}`;
			warnings.push(`${label}: bundle ${p} ${why}; skipped`);
			problems.push({ code, at });
		};
		const take = (folder: string, real: string, loadPath?: string) => {
			if (bundleKeys.has(real)) return;
			if (!input.isDir(folder)) return warn("bundle_not_folder", "is not a folder");
			// An attached root is exempt from sphere touch checks. It cannot cover home or a whole sphere.
			if (from.project !== undefined && (!projectBundleScope(spheresFile, real, canonicalHome)
				|| input.projectBundleAllowed?.(real, kit?.path) === false))
				return warn("invalid_bundle", "is not a plain project bundle");
			bundleKeys.add(real);
			bundles.push(real);
			sources.bundles.push({ path: real, ...from, ...(loadPath && loadPath !== folder && { loadPath }) });
			startupSources.push({ setting: "bundles", path: loadPath ?? real });
		};
		const copy = from.project !== undefined ? projectCopies?.get(key) : undefined;
		if (copy) {
			if (copy.keepSource) take(copy.source, input.pathKey(copy.source));
			const alias = copy.loadPath !== copy.path && input.isDir(copy.loadPath) && input.pathKey(copy.loadPath) === key;
			return take(copy.path, key, alias ? copy.loadPath : undefined);
		}
		const given = adopted.get(key);
		const copied = given && input.isDir(given.loadPath);
		if (!copied || own || given.keepSource) take(p, key);
		if (copied) take(given.path, input.pathKey(given.path), given.loadPath);
	};
	const takeBundles = (sphere: Sphere) => {
		const at = spherePointer(spheresFile, sphere.name);
		const from = { sphere: sphere.name };
		const projects = projectsFolderOf(sphere);
		if (projects !== null) attach(from, path.join(projects, ".agents"), true);
		const raw = array(spheresFile.raw.spheres)[Number(at.slice("/spheres/".length))];
		const refs = isMap(raw) ? array(raw.bundles) : [];
		if (sphere.bundleRoles) {
			const indices = new Map<string, number>();
			for (const [i, value] of refs.entries()) if (typeof value === "string") indices.set(value, i);
			for (const source of sphere.bundleRoles) {
				const p = folderPath(source.path, home);
				if (p !== null) attach(from, p, source.role === "own", indices.get(source.path));
			}
		} else for (const [i, value] of refs.entries()) {
			const p = folderPath(value, home);
			if (p !== null) attach(from, p, false, i);
		}
	};
	for (const name of spheres) {
		const sphere = byName.get(name)!;
		takeBundles(sphere);
		for (const also of sphere.also_use) takeBundles(byName.get(also)!);
	}
	// A project adds roots after every sphere, even in Other. It never joins the membership or settings loops.
	if (start.projectBundles) {
		for (const [project, paths] of Object.entries(start.projectBundles)) {
			const from = { project };
			if (!projectBundleScope(spheresFile, project, canonicalHome)) {
				warnings.push(`project ${project}: cannot use project bundles for home or a whole sphere; skipped`);
				problems.push({ code: "invalid_bundle", at: problemAt(from, paths[0], 0) });
				continue;
			}
			for (const [i, p] of paths.entries()) attach(from, p, false, i);
		}
	}
	const removeDisabled: string[] = [], removeIgnored: string[] = [], removeAgents: string[] = [];
	const closed = startOnlyItems(spheresFile, allow, deny);
	let skipped = hasSkippedDeny(spheresFile, deny, [...start.spheres, ...added], start.projectEntries);
	for (const [id, { list, at }] of closed) {
		const [kind, name] = splitItem(id)!;
		if (kind === "extension" && input.loadedExtensions?.has(name)) {
			skipped = true;
			problems.push({ code: "extension_already_loaded", at });
			warnings.push(`extension ${name} already loaded before list ${list} could disable it`);
		}
		const { setting, value } = startupRemoval(id, kind, name);
		(setting === "task.disabledAgents" ? removeAgents : setting === "skills.ignoredSkills" ? removeIgnored : removeDisabled).push(value);
		sources.remove.push({ sphere: denySpheres[list]?.[0], list, id, setting, value });
	}
	addAll("extensions", sources.bundles.map(root => root.loadPath ?? root.path));
	const skillDirs = new Map<string, string>();
	for (const bundle of bundles) {
		const generation = input.sourceSkills?.(bundle, spheres);
		const dir = generation === undefined ? path.join(bundle, "skills") : generation;
		if (dir !== null && input.isDir(dir)) skillDirs.set(bundle, input.pathKey(dir));
	}
	const { ownSkills } = input;
	addAll("skills.customDirectories", [...skillDirs.values(), ...(ownSkills !== undefined && input.isDir(ownSkills) ? [input.pathKey(ownSkills)] : [])]);
	addAll("disabledExtensions", removeDisabled);
	addAll("skills.ignoredSkills", removeIgnored);
	addAll("task.disabledAgents", removeAgents);

	const policy = planPolicy({ spheresFile, allow, deny, read: input.read });
	warnings.push(...policy.warnings);
	return {
		start,
		spheres,
		allow,
		deny,
		bundles,
		skillDirs,
		envSpheres,
		sources,
		startupSources,
		denySpheres,
		writes: writes([...ATTACH_IDS.filter(id => next.has(id)), ...order.filter(id => !ATTACH_IDS.includes(id))]),
		policy: policy.writes,
		warnings,
		problems,
		policyState: policyState(spheresFile, skipped ? new Set(["deny_skipped"]) : undefined),
		startOnly: new Set(closed.keys()),
	};
}

export interface PolicyInput {
	/** A present spheres file. */
	spheresFile: SpheresFile;
	/** The allowances in force, in `which` order. */
	allow: readonly string[];
	/** The deny rules in force. */
	deny: readonly string[];
	/** Effective value of a policy setting, read after the policy baseline is restored. */
	read(id: string): SettingView | undefined;
	/**
	 * omp's role resolution, made in handler context. Absent (the factory has no `ModelRegistry`): the plan
	 * writes only `disabledProviders`; the main session's `session_start` writes the rest (README
	 * "Restricted models" §4).
	 */
	roles?: RoleResolver;
	/**
	 * Resolve every role even when the rule can block no model: the exact path, the oracle of the fast one
	 * (dev/spheres/design-history.md "Restricted models" §8). Tests and probes only.
	 */
	full?: boolean;
}

/**
 * A resolved omp model as the rule matches it: `provider/id`, and omp's `formatModelStringWithRouting`
 * form (`provider/id@upstream` for a pinned route, else the same as `plain`).
 */
export interface ModelName {
	plain: string;
	routed: string;
}

/** What a model must pass to stay or to be picked (modelAllowed). Patterns as written in the spheres file. */
export interface ModelRule {
	/** The providers `disabledProviders` holds after the writes (the config's and every deny's). */
	disabledProviders: string[];
	/** The patterns of every restricted list the spheres file defines. */
	restricted: string[];
	/** The patterns of the allowances in force. */
	allowed: string[];
	/** The patterns of the deny rules in force. */
	denied: string[];
}

/** A pattern of the rule, with every restricted list and every deny in force that holds it (dev/spheres/design-history.md "See the policy" §2). */
export interface PatternSource {
	pattern: string;
	restricted: string[];
	deny: string[];
}

export interface PolicyPlan extends ModelRule {
	writes: Write[];
	warnings: string[];
	/** Each pattern of `restricted` and `denied`, in that order, each once. */
	sources: PatternSource[];
}

/** One candidate of a role chain: the model's name and its selector (`provider/id[@upstream][:thinking]`). */
export interface RoleCandidate {
	name: ModelName;
	selector: string;
}

/**
 * omp's role and chain resolution (dev/spheres/design-history.md "Restricted models" §3). Reads the settings live. Every model
 * that a method returns passes its `keep`. A resolved model can differ from every pool entry (omp adds an
 * `@upstream` pin), so a filter of the pools is not enough: see allowedRoute.
 */
export interface RoleResolver {
	/** Every built-in role, every role the config names, every role key of `retry.fallbackChains`. */
	roles(): string[];
	/** The role's complete chain in attempt order, over its candidate pool: what a rewrite writes. */
	chain(role: string, keep: (model: ModelName) => boolean): RoleCandidate[];
	/** Every model the role can resolve to in any consumer's view (each pool omp resolves it over, the retry chain). */
	reach(role: string, keep: (model: ModelName) => boolean): ModelName[];
	/** The models a chain entry can name at retry time; for a `provider/*` entry every model it can reach. */
	entry(selector: string, keep: (model: ModelName) => boolean): ModelName[];
	/**
	 * omp's advisor rule (resolveAdvisorRoleSelection over the chat pool that `keep` passes): a configured
	 * advisor wins outright, else a configured `slow` role, else the built-in defaults. `configured`: the
	 * config names an advisor. `named`: the models the config names for it after the pick, in order: the
	 * rest of its comma list, then its configured chain.
	 */
	advisor(keep: (model: ModelName) => boolean): { pick: RoleCandidate | undefined; configured: boolean; named: RoleCandidate[] };
	/**
	 * A superset of every model that `chain`, `reach`, `entry` and `advisor` can return in this pass: the
	 * available models of every kind, the catalog of each provider an exact chain entry names, and each of
	 * those with every `@upstream` pin that a role value, a chain entry or a built-in default names.
	 */
	universe(): ModelName[];
}

/**
 * What the first of a selector's `patterns` (role aliases expanded) with an allowed result resolves to. A pattern
 * with an `@` resolves over the whole pool first: the rule decides about the pinned route, and can allow it
 * while it blocks the unpinned model. Every other pattern resolves over the models that pass the rule.
 */
export function allowedRoute<T>(patterns: readonly string[], resolve: (pattern: string, whole: boolean) => T | undefined, allowed: (found: T) => boolean): T | undefined {
	for (const pattern of patterns) {
		for (const whole of pattern.includes("@") ? [true, false] : [false]) {
			const found = resolve(pattern, whole);
			if (found !== undefined && allowed(found)) return found;
		}
	}
	return undefined;
}

/** The role value of a role with no allowed model: provider-qualified, so omp resolves it to nothing. */
export const NO_MODEL = "simul-spheres/blocked";

const THINKING_RE = /:(?:off|minimal|low|medium|high|xhigh|max|auto)$/i;
const compiled = new Map<string, RegExp>();
const providers = new Map<string, { re: RegExp; exact: string | null }>();
const tools = new Map<string, RegExp>();
const skills = new Map<string, Bun.Glob>();

function providerPattern(p: string) {
	let pattern = providers.get(p);
	if (!pattern) { pattern = starPattern(p, true); providers.set(p, pattern); }
	return pattern;
}

/** An spheres file pattern as a matcher: `*` any run (also `/`), every other character literal, any letter case, no thinking suffix. */
export function modelPattern(pattern: string): RegExp {
	let re = compiled.get(pattern);
	if (!re) {
		const body = pattern
			.replace(THINKING_RE, "")
			.split("*")
			.map(part => part.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&"))
			.join(".*");
		re = new RegExp(`^${body}$`, "is");
		compiled.set(pattern, re);
	}
	return re;
}

/** Match a compiled rule item against the plain and routed names. */
export function patternMatches(pattern: string, model: ModelName): boolean {
	const plain = model.plain.replace(THINKING_RE, "");
	if (pattern.startsWith("provider:")) return providerPattern(pattern.slice(9)).re.test(plain.split("/", 1)[0]);
	const re = modelPattern(pattern.startsWith("model:") ? pattern.slice(6) : pattern);
	return re.test(model.routed.replace(THINKING_RE, "")) || re.test(plain);
}

function matchesAny(patterns: readonly string[], model: ModelName): boolean {
	for (const p of patterns) if (patternMatches(p, model)) return true;
	return false;
}

/**
 * Whether a model may stay or be picked: its provider is not denied, no deny in force matches it, and no
 * restricted list matches it unless an allowance in force allows it. The one function that decides about a model: the
 * role writes of planPolicy, the current model at a touch and at start, a spawn, a model picked by hand.
 */
export function modelAllowed(model: ModelName, rule: ModelRule): boolean {
	if (rule.disabledProviders.includes(model.plain.slice(0, model.plain.indexOf("/")))) return false;
	if (matchesAny(rule.denied, model)) return false;
	return !matchesAny(rule.restricted, model) || matchesAny(rule.allowed, model);
}

/** The rule part of a plan. */
export const ruleOf = (p: ModelRule): ModelRule => ({ disabledProviders: p.disabledProviders, restricted: p.restricted, allowed: p.allowed, denied: p.denied });

export interface Item { kind: ItemKind; id: string; routed?: string }
export interface ItemDecision { open: boolean; reason: "deny" | "allow" | "restricted" | "unlisted"; list: string | null }

const skillPattern = (id: string) => /[*?[]/.test(id);

export function startupRemoval(id: string, kind: ItemKind, name: string) {
	if (kind === "agent") return { setting: "task.disabledAgents", value: name };
	if (kind === "skill" && skillPattern(name)) return { setting: "skills.ignoredSkills", value: name };
	return { setting: "disabledExtensions", value: kind === "extension" ? `extension-module:${name}` : id };
}

export function skillMatches(pattern: string, name: string) {
	let glob = skills.get(pattern);
	if (!glob) { glob = new Bun.Glob(pattern); skills.set(pattern, glob); }
	return glob.match(name);
}

export function startupRemovalApplies(remove: Pick<StartupRemoval, "setting" | "value">, kind: string, name: string) {
	if (remove.setting === "skills.ignoredSkills") return kind === "skill" && skillMatches(remove.value, name);
	if (remove.setting === "task.disabledAgents") return kind === "agent" && remove.value === name;
	return remove.value === `${kind === "extension" ? "extension-module" : kind}:${name}`;
}

export function itemMatches(text: string, item: Item): boolean {
	const parsed = splitItem(text);
	if (!parsed) return false;
	const [kind, pat] = parsed;
	if (item.kind === "model" && kind === "provider") return patternMatches(text, { plain: item.id, routed: item.routed ?? item.id });
	if (kind !== item.kind) return false;
	if (kind === "model") return patternMatches(text, { plain: item.id, routed: item.routed ?? item.id });
	if (kind === "provider") return providerPattern(pat).re.test(item.id);
	if (kind === "tool") {
		let re = tools.get(pat);
		if (!re) { re = starPattern(pat, true).re; tools.set(pat, re); }
		return re.test(item.id);
	}
	if (kind === "skill") return skillMatches(pat, item.id);
	return pat === item.id;
}

export function itemDecision(file: { present: false } | { present: true; lists: Record<string, SphereList> }, allow: readonly string[], deny: readonly string[], item: Item): ItemDecision {
	if (file.present) {
		const takes = (name: string) => file.lists[name]?.items.some(text => itemMatches(text, item));
		const denied = deny.find(takes);
		if (denied !== undefined) return { open: false, reason: "deny", list: denied };
		const allowed = allow.find(takes);
		if (allowed !== undefined) return { open: true, reason: "allow", list: allowed };
		for (const [name, list] of Object.entries(file.lists))
			if (list.restricted && takes(name)) return { open: false, reason: "restricted", list: name };
	}
	return { open: true, reason: "unlisted", list: null };
}

export function startOnlyItems(file: SpheresFile, allow: readonly string[], deny: readonly string[]) {
	const closed = new Map<string, { list: string; at: string }>();
	if (!file.present) return closed;
	const allowed = new Set(allow.flatMap(name => file.lists[name]?.items ?? []));
	const append = (name: string, restricted: boolean) => {
		const list = file.lists[name];
		if (!list) return;
		const defs = isMap(file.raw.lists) ? file.raw.lists : {};
		const def = defs[name];
		const raw = isMap(def) ? array(def.items) : [];
		for (const text of list.items) {
			const [kind, id] = splitItem(text)!;
			if (!startOnly(kind) || closed.has(text)) continue;
			if (restricted) {
				const glob = kind === "skill" && skillPattern(id);
				if (glob ? allowed.has(text) : itemDecision(file, allow, deny, { kind, id }).open) continue;
			}
			closed.set(text, { list: name, at: `/lists/${pointer(name)}/items/${raw.indexOf(text)}` });
		}
	};
	for (const name of deny) append(name, false);
	for (const [name, list] of Object.entries(file.lists)) if (list.restricted) append(name, true);
	return closed;
}

/**
 * The start-only items that touches closed after startup: omp loaded them at the start, and the session keeps them.
 * `start`: the items startup closed (Plan.startOnly). `skills`: the names of the skills the session loaded; a closed
 * skill it never loaded is left out. Without `skills` (an omp that does not report them) every closed skill counts.
 * Replays the touches in order, so each item names the touch that closed it: the spheres (or PROJECT_DENY) that
 * gave its deny, else the touched path's spheres when the touch dropped the allowance that kept it open.
 */
export function restartItems(file: SpheresFile, start: ReadonlySet<string>, state: TreeState, skills?: readonly string[]): RestartItem[] {
	const found = new Map<string, string[]>();
	let allow = [...state.start.allow];
	const deny = [...state.start.deny];
	for (const t of state.touches) {
		if (t.dropped.length) allow = allow.filter(name => !t.dropped.includes(name));
		for (const name of t.added) if (!deny.includes(name)) deny.push(name);
		for (const [item, { list }] of startOnlyItems(file, allow, deny)) {
			if (start.has(item) || found.has(item)) continue;
			const [kind, id] = splitItem(item)!;
			if (kind === "skill" && skills && !skills.some(name => startupRemovalApplies(startupRemoval(item, kind, id), kind, name))) continue;
			const by = t.added.includes(list) && t.denySpheres[list]?.length ? t.denySpheres[list] : t.spheres;
			found.set(item, [...by]);
		}
	}
	return [...found].map(([item, spheres]) => ({ item, spheres }));
}

/**
 * The model policy for a set of allowances and deny rules (dev/spheres/design-history.md "Restricted models"): the rule, the deny rules'
 * `disabledProviders`, and with `roles` the role and chain writes that keep every blocked model out of
 * `modelRoles` and `retry.fallbackChains`. Startup and every touch use this one function, so a narrowed
 * session equals a fresh start with the same allow and deny. Pure: settings come through `read`, and
 * omp's resolution through `roles`.
 */
export function planPolicy(input: PolicyInput): PolicyPlan {
	const { spheresFile } = input;
	const warnings: string[] = [];
	if (!spheresFile.present) return { writes: [], warnings, sources: [], disabledProviders: [], restricted: [], allowed: [], denied: [] };
	const { next, slot, writes } = slots(input.read);

	const patterns = (items: string[]) => items.flatMap(text => {
		const [kind, p] = splitItem(text)!;
		return kind === "model" ? [p.startsWith("provider:") || p.startsWith("model:") ? text : p] : kind === "provider" ? [text] : [];
	});
	const restrictedPatterns = new Map(Object.entries(spheresFile.lists).filter(([, l]) => l.restricted).map(([n, l]) => [n, patterns(l.items)]));
	const inForce = input.deny.filter(n => Object.hasOwn(spheresFile.lists, n));
	const denyPatterns = new Map(inForce.map(n => [n, patterns(spheresFile.lists[n].items)]));
	const denyAdd: string[] = [];
	const denied: string[] = [];
	for (const ps of denyPatterns.values()) for (const p of ps) {
		if (p.startsWith("provider:")) {
			const exact = providerPattern(p.slice(9)).exact;
			if (exact !== null && input.read("disabledProviders")) { denyAdd.push(exact); continue; }
		}
		denied.push(p);
	}
	if (denyAdd.length) {
		const s = slot("disabledProviders");
		if (s) s.value = unite(s.value as unknown[], denyAdd, x => (typeof x === "string" ? x : JSON.stringify(x)));
	}
	const disabledProviders = strings(next.get("disabledProviders")?.value ?? input.read("disabledProviders")?.value);
	const rule: ModelRule = {
		disabledProviders,
		restricted: [...new Set([...restrictedPatterns.values()].flat())],
		allowed: [...new Set(input.allow.flatMap(n => restrictedPatterns.get(n) ?? []))],
		denied: [...new Set(denied)],
	};

	// A provider that disabledProviders denies is omp's own block (omp's ModelRegistry refuses it); the
	// writes are for blocked models. So whether a role or an entry needs a write resolves over the pools
	// after the provider writes (`live`), and checks the models only.
	const allowedByPatterns = (m: ModelName) => modelAllowed(m, { ...rule, disabledProviders: [] });
	// Fast path (dev/spheres/design-history.md "Restricted models" §8). No deny pattern, and every restricted pattern allowed (also
	// when there is none): no model can be blocked, and the resolver is not called. Else a model must be
	// blocked in the superset of every model the resolver can return, or no role is resolved.
	const blocks = (r: RoleResolver) =>
		input.full ||
		(!(rule.denied.length === 0 && rule.restricted.every(p => rule.allowed.includes(p))) && r.universe().some(m => !allowedByPatterns(m)));
	if (input.roles && blocks(input.roles)) {
		const allowed = (m: ModelName) => modelAllowed(m, rule);
		const live = (m: ModelName) => modelAllowed(m, { disabledProviders: rule.disabledProviders, restricted: [], allowed: [], denied: [] });
		const rs = slot("modelRoles");
		const cs = slot("retry.fallbackChains");
		if (rs && cs) {
			const roles = rs.value as Record<string, unknown>;
			const chains = cs.value as Record<string, unknown>;
			const baseline = structuredClone(chains);
			const written = new Set<string>();
			for (const role of input.roles.roles()) {
				if (input.roles.reach(role, live).every(allowedByPatterns)) continue;
				let ok: RoleCandidate[];
				if (role === "advisor") {
					// omp's advisor rule (resolveAdvisorRoleSelection): a configured advisor wins outright and gets
					// no built-in default; with no allowed model omp runs no advisor.
					const a = input.roles.advisor(allowed);
					const pick = a.pick;
					const rest = a.configured ? a.named : input.roles.chain(role, allowed);
					ok = pick ? [pick, ...rest.filter(c => c.name.routed !== pick.name.routed)] : [];
				} else ok = input.roles.chain(role, allowed);
				roles[role] = ok[0]?.selector ?? NO_MODEL;
				chains[role] = ok.slice(1).map(c => c.selector);
				written.add(role);
			}
			// Every other chain: model keys, provider/* keys, roles that needed no write.
			for (const [key, chain] of Object.entries(baseline)) {
				if (written.has(key) || !Array.isArray(chain)) continue;
				const kept = chain.filter(e => typeof e !== "string" || input.roles!.entry(e, live).every(allowedByPatterns));
				if (kept.length !== chain.length) chains[key] = kept;
			}
		}
	}

	// A record of where each pattern comes from; no decision reads it.
	const sources = [...new Set([...rule.restricted, ...rule.denied])].map(pattern => ({
		pattern,
		restricted: [...restrictedPatterns].filter(([, ps]) => ps.includes(pattern)).map(([n]) => n),
		deny: inForce.filter(n => denyPatterns.get(n)?.includes(pattern)),
	}));
	return { writes: writes(POLICY_IDS.filter(id => next.has(id))), warnings, sources, ...rule };
}
