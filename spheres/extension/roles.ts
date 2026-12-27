// omp's role and chain resolution for planPolicy (dev/spheres/design-history.md "Restricted models" §3 and §8).
// Imported by extension/simul-spheres.ts and by the oracle probe (probes/oracle-ext.ts) through relative
// specifiers, so omp rewrites its `@oh-my-pi/*` imports.
import type { ThinkingLevel } from "@oh-my-pi/pi-agent-core";
import type { Api, Model as AiModel } from "@oh-my-pi/pi-ai";
import type { ModelRegistry } from "@oh-my-pi/pi-coding-agent/config/model-registry";
import {
	formatModelStringWithRouting, normalizeModelPatternList, resolveAdvisorRoleSelection, resolveConfiguredModelPatterns, resolveModelRoleValue, resolveRoleChain,
	rolePriorityDefaults,
} from "@oh-my-pi/pi-coding-agent/config/model-resolver";
import { getKnownRoleIds, getRoleInfo, isKindRole, MODEL_ROLE_IDS, roleCandidatePool } from "@oh-my-pi/pi-coding-agent/config/model-roles";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import type { Settings } from "@oh-my-pi/pi-coding-agent/config/settings";
import {
	formatRetryFallbackSelector, isRetryFallbackWildcardKey, parseRetryFallbackSelector, parseRetryFallbackWildcard,
} from "@oh-my-pi/pi-coding-agent/session/retry-fallback-chains";
import { splitUpstreamRouting } from "@oh-my-pi/pi-coding-agent/config/model-selector";
import { allowedRoute, type ModelName, type ModelRef, type RoleCandidate, type RoleResolver } from "../src/index.ts";

type Model = AiModel<Api>;
type Keep = (model: ModelName) => boolean;

/** A model's name for the rule: `provider/id`, and omp's own form with an `@upstream` pin. */
export function modelName(m: ModelRef): ModelName {
	return { plain: `${m.provider}/${m.id}`, routed: formatModelStringWithRouting(m as unknown as Model) };
}

/**
 * omp's role and chain resolution over the process-wide settings and omp's `ModelRegistry`, for one plan: make a
 * new one for each plan, so it reads the settings as they are then (a plan made after the baseline is
 * restored resolves the baseline).
 *
 * `exact: true` is the oracle (dev/spheres/design-history.md §8): every call asks omp again (`roleCandidatePool`,
 * `resolveRoleChain`). The default caches, inside this one plan, the pools, each pool filtered by a `keep`,
 * each model's name and each selector resolved over a pool, and walks a role chain itself with omp's
 * `resolveModelRoleValue`, as `resolveRoleChain` does (`config/model-resolver.ts:1646-1690`). omp's functions
 * see only the filtered pool, so a selector with an `@upstream` pin goes through `allowedRoute` in both.
 */
export function roleResolver(settings: Settings, modelRegistry: ModelRegistry, opts: { exact?: boolean } = {}): RoleResolver {
	const exact = opts.exact === true;
	function memo<K, V>(map: Map<K, V>, key: K, make: () => V): V {
		if (exact) return make();
		let v = map.get(key);
		if (v === undefined) {
			v = make();
			map.set(key, v);
		}
		return v;
	}
	const names = new WeakMap<object, ModelName>();
	const nameOf = (m: Model): ModelName => {
		if (exact) return modelName(m);
		let n = names.get(m);
		if (!n) {
			n = modelName(m);
			names.set(m, n);
		}
		return n;
	};
	const once = new Map<string, unknown>();
	const chains = () => memo(once, "chains", () => (lookup("retry.fallbackChains")?.get(settings) ?? {}) as Record<string, unknown>);
	const all = () => memo(once, "all", () => modelRegistry.getAvailable("all")) as Model[];
	const chat = () => memo(once, "chat", () => modelRegistry.getAvailable()) as Model[];
	const rolePools = new Map<unknown, Model[]>();
	// roleCandidatePool is getAvailable("all") filtered by the role's `accepts` (config/model-roles.ts).
	const rolePool = (role: string) =>
		exact ? roleCandidatePool(role, settings, modelRegistry) : memo(rolePools, getRoleInfo(role, settings).accepts, () => all().filter(getRoleInfo(role, settings).accepts));
	const filtered = new Map<Model[], Map<Keep, Model[]>>();
	const filter = (pool: Model[], keep: Keep) => {
		const byKeep = memo(filtered, pool, () => new Map<Keep, Model[]>());
		return memo(byKeep, keep, () => pool.filter(m => keep(nameOf(m))));
	};
	type Resolved = { model?: Model; thinkingLevel?: unknown };
	const resolved = new Map<Model[], Map<string, Resolved>>();
	const resolve = (selector: string, pool: Model[]): Resolved => {
		const bySelector = memo(resolved, pool, () => new Map<string, Resolved>());
		return memo(bySelector, selector, () => resolveModelRoleValue(selector, pool, { settings }));
	};
	const expanded = new Map<string, string[]>();
	/** A selector's patterns in order: its comma list, with every role alias expanded. */
	const patterns = (selector: string) => memo(expanded, selector, () => resolveConfiguredModelPatterns(selector, settings));
	const pinned = (selector: string) => patterns(selector).some(p => p.includes("@"));
	const picked = new Map<Model[], Map<string, Resolved>>();
	/** The model a selector gives among those that pass `keep`; `ask` is omp's own answer over the filtered pool. */
	const pick = (selector: string, pool: Model[], keep: Keep, ask: (kept: Model[]) => Resolved | undefined = kept => resolve(selector, kept)): Resolved => {
		const kept = filter(pool, keep);
		const bySelector = memo(picked, kept, () => new Map<string, Resolved>());
		return memo(bySelector, selector, () => {
			if (!pinned(selector)) {
				const r = ask(kept);
				if (!r?.model) return {};
				if (keep(nameOf(r.model))) return r;
			}
			return allowedRoute(patterns(selector), (p, whole) => {
				const { model, thinkingLevel } = resolve(p, whole ? pool : kept);
				return model && { model, thinkingLevel };
			}, r => keep(nameOf(r.model))) ?? {};
		});
	};

	/**
	 * A role's candidates over one pool that pass `keep`, each route once, in attempt order. omp's retry gives a chat role
	 * with no chain of its own the `default` chain (expandDefaultRetryFallbackChains); resolveRoleChain gives
	 * it the built-in defaults. Both views count: the role's value, the default chain, then the rest.
	 */
	const ordered = (role: string, pool: Model[], keep: Keep) => {
		const out: { model: Model; level: unknown; routed: string }[] = [];
		const add = (model: Model, level: unknown) => {
			const routed = nameOf(model).routed;
			if (!out.some(c => c.routed === routed)) out.push({ model, level, routed });
		};
		const addAll = (selectors: unknown[]) => {
			for (const selector of selectors) {
				if (typeof selector !== "string") continue;
				const r = pick(selector, pool, keep);
				if (r.model) add(r.model, r.thinkingLevel);
			}
		};
		const cs = chains();
		const own = cs[role];
		const primary = settings.getModelRole(role)?.trim() || `@${role}`;
		if (!Array.isArray(own) && role !== "default" && !isKindRole(role) && Array.isArray(cs.default)) addAll([primary, ...cs.default]);
		const selectors: unknown[] = [primary, ...(Array.isArray(own) ? own : rolePriorityDefaults(role))];
		if (exact && !selectors.some(s => typeof s === "string" && pinned(s))) {
			const chain = resolveRoleChain(role, settings, filter(pool, keep));
			if (chain.every(c => keep(nameOf(c.model)))) {
				for (const c of chain) add(c.model, c.thinkingLevel);
				return out;
			}
		}
		addAll(selectors);
		return out;
	};
	const candidate = (model: Model, level: unknown): RoleCandidate => ({ name: nameOf(model), selector: formatRetryFallbackSelector(model, level as ThinkingLevel | undefined) });
	const roles = () => [...new Set<string>([...MODEL_ROLE_IDS, ...getKnownRoleIds(settings), ...Object.keys(chains()).filter(k => !k.includes("/"))])];

	return {
		roles,
		chain: (role, keep) => ordered(role, rolePool(role), keep).map(c => candidate(c.model, c.level)),
		// The role's own pool, the chat pool (`getAvailable()`: ctx.models, the advisor, skill descriptions) and
		// every kind (`getAvailable("all")`): a comma list can resolve to another model in each.
		reach: (role, keep) => [rolePool(role), chat(), all()].flatMap(pool => ordered(role, pool, keep).map(c => nameOf(c.model))),
		entry: (selector, keep) => {
			if (isRetryFallbackWildcardKey(selector)) {
				// A `provider/*` entry swaps the failing model's provider: it can reach any model of that provider under the prefix.
				const { provider, idPrefix } = parseRetryFallbackWildcard(selector, p => modelRegistry.hasProvider(p));
				return filter(all(), keep).filter(m => m.provider === provider && (idPrefix === undefined || m.id.startsWith(`${idPrefix}/`))).map(nameOf);
			}
			// Retry parses an entry as an exact model, and resolves its text over the chat pool; a role chain
			// resolves it as a pattern over every kind. Each counts.
			const parsed = parseRetryFallbackSelector(selector, modelRegistry);
			const found = parsed ? modelRegistry.find(parsed.provider, parsed.id) : undefined;
			const hit = found && keep(nameOf(found)) ? found : undefined;
			const matched = [all(), chat()].map(pool => pick(selector, pool, keep).model);
			return [hit, ...matched].filter((m): m is Model => m !== undefined).map(nameOf);
		},
		advisor: keep => {
			// The advisor consumer resolves over the chat pool (session/session-advisors.ts:1194).
			const pool = chat();
			const sel = pick("@advisor", pool, keep, kept => resolveAdvisorRoleSelection(settings, kept));
			const first = sel.model ? candidate(sel.model, sel.thinkingLevel) : undefined;
			const value = settings.getModelRole("advisor")?.trim();
			const own = chains().advisor;
			const named: RoleCandidate[] = [];
			if (value) {
				for (const selector of [...normalizeModelPatternList(value), ...(Array.isArray(own) ? own : [])]) {
					if (typeof selector !== "string") continue;
					const r = pick(selector, pool, keep);
					if (!r.model) continue;
					const c = candidate(r.model, r.thinkingLevel);
					if (c.name.routed !== first?.name.routed && !named.some(x => x.name.routed === c.name.routed)) named.push(c);
				}
			}
			return { pick: first, configured: Boolean(value), named };
		},
		universe: () => {
			const cs = chains();
			const entries = Object.values(cs).flatMap(c => (Array.isArray(c) ? c.filter((e): e is string => typeof e === "string") : []));
			const models = new Set<Model>([...all(), ...chat()]);
			// modelRegistry.find, which retry and `entry` use, looks a provider's whole catalog up, credentials ignored.
			for (const provider of new Set(entries.flatMap(e => parseRetryFallbackSelector(e, modelRegistry)?.provider ?? []))) for (const m of modelRegistry.getProviderModels(provider)) models.add(m);
			// omp pins a model to an upstream only for a selector that names one (matchPatternWithContext).
			const texts = [
				...Object.values(settings.getModelRoles()).filter((v): v is string => typeof v === "string"),
				...entries,
				...roles().flatMap(r => rolePriorityDefaults(r)),
			];
			const pins = new Set(texts.flatMap(t => normalizeModelPatternList(t)).flatMap(p => splitUpstreamRouting(p)?.upstream ?? []));
			const out: ModelName[] = [];
			for (const m of models) {
				const n = nameOf(m);
				out.push(n);
				for (const u of pins) out.push({ plain: n.plain, routed: `${n.plain}@${u}` });
			}
			return out;
		},
	};
}
