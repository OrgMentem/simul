import * as path from "node:path";
import { projectsFolderOf, isMap, type Area, type AreasFile } from "./areas-file.ts";
import { whichExplain, type Explained } from "./which.ts";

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
	/** A present areas file, paths already canonical (canonicalAreasFile). */
	areasFile: AreasFile;
	/** Anchors of the start folder (anchorsFor). */
	anchors: string[];
	home: string;
	/** The value of AGENT_AREAS, or undefined. */
	envAreas?: string;
	/** Effective value and kind of a setting; undefined when omp has no setting with this id. */
	read(id: string): SettingView | undefined;
	/** Why omp would refuse `value` for `id` (assertWritable), or null. */
	refuse(id: string, value: unknown): string | null;
	/** Whether a folder exists. */
	isDir(p: string): boolean;
	/** Compare key of an `extensions` or `skills.customDirectories` entry: `~` expanded, symlinks resolved. */
	pathKey(p: string): string;
}

export interface Write {
	id: string;
	value: unknown;
	/** The effective value the plan read for this setting before the write (the person's value, for a plan made over the baseline). */
	before: unknown;
}

/** What `AGENT_AREAS` changed at this start (dev/agent-areas/design-history.md "See the policy" §2). */
export interface AreasChange {
	/** The variable as given. */
	text: string;
	/** The `which` areas of the start folder. */
	start: string[];
	/** Areas the tokens added, in session order. */
	added: string[];
	/** `which` areas the tokens dropped, in `which` order. */
	dropped: string[];
	warnings: string[];
}

/** Which area gave each entry that the attach plan took (dev/agent-areas/design-history.md "See the policy" §2). */
export interface AttachSources {
	/** Each bundle of `Plan.bundles`, with the first area in session order that gave it. */
	bundles: { path: string; area: string }[];
	/** Each `remove` entry the plan took: its area, the id as written, the setting and the value it adds. */
	remove: { area: string; id: string; setting: string; value: string }[];
	/**
	 * Each `settings` block entry the plan took: an array, all its entries; a record, the keys this area won;
	 * any other type, the area that won.
	 */
	settings: { area: string; id: string; value: unknown }[];
}

export interface Plan {
	start: Explained;
	/** The attach set: the start folder's areas after AGENT_AREAS, in session order. */
	areas: string[];
	allow: string[];
	deny: string[];
	/** Bundle folders, in session order, each once. */
	bundles: string[];
	/** The `AGENT_AREAS` change; null when the variable is unset or empty. */
	envAreas: AreasChange | null;
	sources: AttachSources;
	/** Each deny of `deny`, with every area that gives it. */
	denyAreas: Record<string, string[]>;
	/** Attach and `settings` block overrides, in write order; only those whose value changes. */
	writes: Write[];
	/** The model policy for `allow` and `deny` against the values read now (planPolicy), in write order. */
	policy: Write[];
	warnings: string[];
}

/**
 * Settings an area's `settings` block cannot set: those that pick a model, a provider, an endpoint,
 * credentials, or that send text to another service. Allow and deny are the only model policy.
 * Wider than needed on purpose: a reserved harmless setting costs a warning; a missed one leaks text.
 */
export function reservedSetting(id: string): boolean {
	return (
		/model|provider|fallback|endpoint|url|apikey|backend|credential|account|remote|token$/i.test(id) ||
		/^(auth|memory|mnemopi|hindsight|advisor|prewalk|live|speech|tts|stt|collab|share|telemetry|exa|browser|web|search)(\.|$)/.test(id) ||
		["task.prewalk", "task.agentPrewalk", "task.agentAdvisor", "title.generator", "ttsr.judge"].includes(id)
	);
}

/** Write order: attach settings first, then other `settings` keys, then deny, then allow last. */
const ATTACH_IDS = ["extensions", "disabledExtensions", "skills.ignoredSkills", "task.disabledAgents", "skills.customDirectories"];
/** The model policy settings, in write order: deny, then allow. Only allow and deny write them. */
export const POLICY_IDS: readonly string[] = ["disabledProviders", "modelRoles", "retry.fallbackChains"];
const PATH_IDS: Record<string, true> = { extensions: true, "skills.customDirectories": true };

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
			if (Bun.deepEquals(s.value, s.base)) continue;
			out.push({ id, value: s.keep.length ? unite(s.value as unknown[], s.keep, x => JSON.stringify(x)) : s.value, before: s.base });
		}
		return out;
	};
	return { next, order, slot, writes };
}

export interface AreasOverride {
	/** Final membership after the tokens, by name. */
	member: Map<string, boolean>;
	warnings: string[];
}

/** AGENT_AREAS: `+name`, `-name`, `none`, split on `,` or white space, left to right; the last token for a name counts. */
export function parseEnvAreas(text: string | undefined, start: string[], known: Set<string>): AreasOverride {
	const member = new Map<string, boolean>(start.map(n => [n, true]));
	const warnings: string[] = [];
	for (const token of (text ?? "").split(/[\s,]+/).filter(Boolean)) {
		if (token === "none") {
			for (const n of member.keys()) member.set(n, false);
			continue;
		}
		const sign = token[0];
		const name = token.slice(1);
		if ((sign !== "+" && sign !== "-") || !name) {
			warnings.push(`AGENT_AREAS: "${token}" is not +name, -name or none; skipped`);
			continue;
		}
		if (!known.has(name)) {
			warnings.push(`AGENT_AREAS: no area "${name}" in the areas file; skipped`);
			continue;
		}
		member.set(name, sign === "+");
	}
	return { member, warnings };
}

/** Union of `add` into `base`, each entry once by `key`, base order first. */
function unite(base: unknown[], add: unknown[], key: (x: unknown) => string): unknown[] {
	const out = [...base];
	const seen = new Set(out.map(key));
	for (const x of add) {
		const k = key(x);
		if (seen.has(k)) continue;
		seen.add(k);
		out.push(x);
	}
	return out;
}

/** The startup plan for one start folder. Pure: every disk fact comes through the input functions. */
export function planStartup(input: PlanInput): Plan {
	const { areasFile, home } = input;
	const warnings: string[] = [];
	const start = whichExplain(input.anchors, areasFile, home);
	const empty: Plan = { start, areas: [], allow: [], deny: [], bundles: [], envAreas: null, sources: { bundles: [], remove: [], settings: [] }, denyAreas: {}, writes: [], policy: [], warnings };
	if (!areasFile.present) return empty;

	const byName = new Map<string, Area>(areasFile.areas.map(d => [d.name, d]));
	const override = parseEnvAreas(input.envAreas, start.areas, new Set(byName.keys()));
	warnings.push(...override.warnings);
	const isMember = (n: string) => override.member.get(n) === true;

	// Session order: the which areas (deepest first), then added areas in areas file order.
	const areas = [
		...start.areas.filter(isMember),
		...areasFile.areas.map(d => d.name).filter(n => isMember(n) && !start.areas.includes(n)),
	];

	// Allow: only the deepest which areas still in the set; never a shallower one in their place.
	const topDepth = start.hits.length ? start.hits[0].depth : -1;
	const allow = [...new Set(start.hits.filter(h => h.depth === topDepth && isMember(h.name)).flatMap(h => h.allow))];
	// Deny: every which deny, plus the deny rules of added areas. Dropping an area keeps its deny rules.
	const added = areas.filter(n => !start.areas.includes(n));
	const deny = [...new Set([...start.deny, ...added.flatMap(n => byName.get(n)!.deny)])];
	// A Map, so a deny named like an Object member (`constructor`) is a name like any other.
	const byDeny = new Map<string, string[]>();
	for (const [name, ls] of [...start.hits.map(h => [h.name, h.deny] as const), ...added.map(n => [n, byName.get(n)!.deny] as const)])
		for (const l of ls) {
			const ds = byDeny.get(l) ?? [];
			if (!ds.includes(name)) ds.push(name);
			byDeny.set(l, ds);
		}
	const denyAreas = Object.fromEntries(byDeny);
	const text = input.envAreas?.trim() ?? "";
	const envAreas: AreasChange | null = text ? { text, start: [...start.areas], added, dropped: start.areas.filter(n => !isMember(n)), warnings: [...override.warnings] } : null;
	const sources: AttachSources = { bundles: [], remove: [], settings: [] };

	const keyOf = (id: string) =>
		PATH_IDS[id]
			? (x: unknown) => (typeof x === "string" ? input.pathKey(x) : JSON.stringify(x))
			: (x: unknown) => (typeof x === "string" ? x : JSON.stringify(x));

	const { next, order, slot, writes } = slots(input.read);
	const addAll = (id: string, entries: unknown[]) => {
		const s = slot(id);
		if (!s || !entries.length) return;
		s.value = unite(s.value as unknown[], entries, keyOf(id));
	};

	// 1. settings blocks, in session order.
	const recordKeysSet = new Map<string, Set<string>>();
	const scalarSet = new Set<string>();
	for (const name of areas) {
		const block = byName.get(name)!.raw.settings;
		if (block === undefined) continue;
		if (!isMap(block)) {
			warnings.push(`area ${name}: settings is not an object; skipped`);
			continue;
		}
		for (const [id, value] of Object.entries(block)) {
			if (reservedSetting(id)) {
				warnings.push(`area ${name}: settings.${id} is model policy; use restricted, allow or deny; skipped`);
				continue;
			}
			const view = input.read(id);
			if (!view) {
				warnings.push(`area ${name}: omp has no setting ${id}; skipped`);
				continue;
			}
			const refused = input.refuse(id, value);
			if (refused) {
				warnings.push(`area ${name}: settings.${id}: ${refused}; skipped`);
				continue;
			}
			const s = slot(id)!;
			if (s.kind === "array") {
				addAll(id, value as unknown[]);
				sources.settings.push({ area: name, id, value });
			} else if (s.kind === "record") {
				const set = recordKeysSet.get(id) ?? new Set<string>();
				recordKeysSet.set(id, set);
				const won: Record<string, unknown> = {};
				for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
					if (set.has(k)) continue;
					set.add(k);
					(s.value as Record<string, unknown>)[k] = v;
					won[k] = v;
				}
				if (Object.keys(won).length) sources.settings.push({ area: name, id, value: won });
			} else if (!scalarSet.has(id)) {
				scalarSet.add(id);
				s.value = value;
				sources.settings.push({ area: name, id, value });
			}
		}
	}

	// 2. bundles and remove.
	const bundles: string[] = [];
	const bundleKeys = new Set<string>();
	const removeDisabled: string[] = [];
	const removeIgnored: string[] = [];
	const removeAgents: string[] = [];
	for (const name of areas) {
		const d = byName.get(name)!;
		const candidates: { path: string; listed: boolean }[] = [];
		const projects = projectsFolderOf(d);
		if (projects) candidates.push({ path: path.join(projects, ".agents"), listed: false });
		for (const raw of Array.isArray(d.raw.bundles) ? d.raw.bundles : []) {
			const p = typeof raw === "string" && (raw.startsWith("/") || raw.startsWith("~/")) ? (raw.startsWith("~/") ? home + raw.slice(1) : raw) : null;
			if (!p) {
				warnings.push(`area ${name}: bundle ${JSON.stringify(raw)} is not an absolute or ~/ path; skipped`);
				continue;
			}
			candidates.push({ path: p, listed: true });
		}
		for (const c of candidates) {
			if (!input.isDir(c.path)) {
				if (c.listed) warnings.push(`area ${name}: bundle ${c.path} is not a folder; skipped`);
				continue;
			}
			const key = input.pathKey(c.path);
			if (bundleKeys.has(key)) continue;
			bundleKeys.add(key);
			bundles.push(key);
			sources.bundles.push({ path: key, area: name });
		}
		for (const id of Array.isArray(d.raw.remove) ? d.raw.remove : []) {
			const m = typeof id === "string" ? /^(skill|mcp|agent|extension-module):(.+)$/.exec(id) : null;
			if (!m) {
				warnings.push(`area ${name}: remove ${JSON.stringify(id)} is not skill:, mcp:, agent: or extension-module:; skipped`);
				continue;
			}
			const [, kind, item] = m;
			if (kind === "agent") {
				removeAgents.push(item);
				sources.remove.push({ area: name, id: m[0], setting: "task.disabledAgents", value: item });
			} else if (kind === "skill" && /[*?[]/.test(item)) {
				removeIgnored.push(item);
				sources.remove.push({ area: name, id: m[0], setting: "skills.ignoredSkills", value: item });
			} else {
				removeDisabled.push(`${kind}:${item}`);
				sources.remove.push({ area: name, id: m[0], setting: "disabledExtensions", value: `${kind}:${item}` });
			}
		}
	}
	addAll("extensions", bundles);
	addAll("skills.customDirectories", bundles.map(b => path.join(b, "skills")).filter(input.isDir).map(input.pathKey));
	addAll("disabledExtensions", removeDisabled);
	addAll("skills.ignoredSkills", removeIgnored);
	addAll("task.disabledAgents", removeAgents);

	const policy = planPolicy({ areasFile, allow, deny, read: input.read });
	warnings.push(...policy.warnings);
	return {
		start,
		areas,
		allow,
		deny,
		bundles,
		envAreas,
		sources,
		denyAreas,
		writes: writes([...ATTACH_IDS.filter(id => next.has(id)), ...order.filter(id => !ATTACH_IDS.includes(id))]),
		policy: policy.writes,
		warnings,
	};
}

export interface PolicyInput {
	/** A present areas file. */
	areasFile: AreasFile;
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
	 * (dev/agent-areas/design-history.md "Restricted models" §8). Tests and probes only.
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

/** What a model must pass to stay or to be picked (modelAllowed). Patterns as written in the areas file. */
export interface ModelRule {
	/** The providers `disabledProviders` holds after the writes (the config's and every deny's). */
	disabledProviders: string[];
	/** The patterns of every restricted list the areas file defines. */
	restricted: string[];
	/** The patterns of the allowances in force. */
	allowed: string[];
	/** The patterns of the deny rules in force. */
	denied: string[];
}

/** A pattern of the rule, with every restricted list and every deny in force that holds it (dev/agent-areas/design-history.md "See the policy" §2). */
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
 * omp's role and chain resolution (dev/agent-areas/design-history.md "Restricted models" §3). Reads the settings live. `keep` filters
 * the model pools before omp resolves; a resolved model can still differ from every pool entry (omp adds an
 * `@upstream` pin), so the plan checks each result again.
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

/** The role value of a role with no allowed model: provider-qualified, so omp resolves it to nothing. */
export const NO_MODEL = "agent-areas/blocked";

const THINKING_RE = /:(?:off|minimal|low|medium|high|xhigh|max|auto)$/i;
const compiled = new Map<string, RegExp>();

/** An areas file pattern as a matcher: `*` any run (also `/`), every other character literal, any letter case, no thinking suffix. */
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

/** Whether an areas file pattern matches a model: its routed form or `provider/id`. The match of the rule, and of the report's counts. */
export function patternMatches(pattern: string, model: ModelName): boolean {
	const re = modelPattern(pattern);
	return re.test(model.routed) || re.test(model.plain);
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

/**
 * The `models` patterns of a restricted list or deny definition; an entry that blocks nothing gives a warning, and so
 * do the keys of the first shape (brief 2: `modelRoles`, `fallbackChains`), which block nothing.
 */
function patternsOf(def: Record<string, unknown>, what: string, warnings: string[]): string[] {
	const first = ["modelRoles", "fallbackChains"].filter(k => def[k] !== undefined);
	if (first.length)
		warnings.push(`${what}: ${first.join(" and ")} ${first.length > 1 ? "are the first shape and block" : "is the first shape and blocks"} nothing; give the patterns in models`);
	if (def.models === undefined) return [];
	if (!Array.isArray(def.models)) {
		warnings.push(`${what}: models is not a list; it blocks nothing`);
		return [];
	}
	const out: string[] = [];
	for (const p of def.models) {
		if (typeof p === "string" && p !== "") out.push(p);
		else warnings.push(`${what}: models entry ${JSON.stringify(p) ?? String(p)} is not a non-empty string; it blocks nothing`);
	}
	return out;
}

/**
 * The model policy for a set of allowances and deny rules (dev/agent-areas/design-history.md "Restricted models"): the rule, the deny rules'
 * `disabledProviders`, and with `roles` the role and chain writes that keep every blocked model out of
 * `modelRoles` and `retry.fallbackChains`. Startup and every touch use this one function, so a narrowed
 * session equals a fresh start with the same allow and deny. Pure: settings come through `read`, and
 * omp's resolution through `roles`.
 */
export function planPolicy(input: PolicyInput): PolicyPlan {
	const { areasFile } = input;
	const warnings: string[] = [];
	if (!areasFile.present) return { writes: [], warnings, sources: [], disabledProviders: [], restricted: [], allowed: [], denied: [] };
	const { next, slot, writes } = slots(input.read);

	// Every definition is checked, not only those in force: a lost pattern leaves a model open.
	const restrictedDefs = isMap(areasFile.raw.restricted) ? areasFile.raw.restricted : {};
	const denyDefs = isMap(areasFile.raw.deny) ? areasFile.raw.deny : {};
	const restrictedPatterns = new Map<string, string[]>();
	for (const [name, def] of Object.entries(restrictedDefs)) {
		if (!isMap(def)) warnings.push(`restricted ${name} is not an object; it restricts nothing`);
		else restrictedPatterns.set(name, patternsOf(def, `restricted ${name}`, warnings));
	}
	const denyPatterns = new Map<string, string[]>();
	for (const [name, def] of Object.entries(denyDefs)) {
		if (!isMap(def)) warnings.push(`deny ${name} is not an object; it blocks nothing`);
		else denyPatterns.set(name, patternsOf(def, `deny ${name}`, warnings));
	}
	for (const name of input.allow) if (!restrictedPatterns.has(name) && !Object.hasOwn(restrictedDefs, name)) warnings.push(`restricted ${name} is not defined in the areas file; nothing applied`);

	// Deny: providers, then patterns.
	const denyAdd: string[] = [];
	const denied: string[] = [];
	const inForce: string[] = [];
	for (const name of input.deny) {
		const def = denyDefs[name];
		if (!isMap(def)) {
			if (!Object.hasOwn(denyDefs, name)) warnings.push(`deny ${name} is not defined in the areas file; nothing applied`);
			continue;
		}
		inForce.push(name);
		denyAdd.push(...strings(def.disabledProviders));
		denied.push(...(denyPatterns.get(name) ?? []));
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
	// Fast path (dev/agent-areas/design-history.md "Restricted models" §8). No deny pattern, and every restricted pattern allowed (also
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
					const pick = a.pick && allowed(a.pick.name) ? a.pick : undefined;
					const rest = a.configured ? a.named : input.roles.chain(role, allowed);
					ok = pick ? [pick, ...rest.filter(c => allowed(c.name) && c.name.routed !== pick.name.routed)] : [];
				} else ok = input.roles.chain(role, allowed).filter(c => allowed(c.name));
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
