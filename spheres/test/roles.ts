// A fake of omp's role resolution (RoleResolver) for the plan and policy tests. It resolves config text as
// omp does in the cases the tests need: an exact model string, a short name (the id, or the id after its
// last `/`), a glob (`*`), a comma list (first match), a role alias (`@role`), a thinking suffix (kept on the selector), an
// `@upstream` pin (added to the resolved model, as omp's applyUpstreamRouting does). The plan sees only its
// resolved candidates, never the text.
import { allowedRoute, type ModelName, type RoleCandidate, type RoleResolver, type SettingView } from "../src/index.ts";

/** A model from the fake of omp's model list: `provider/id`, or `provider/id@upstream` for a pinned route. */
export const name = (routed: string): ModelName => ({ plain: routed.replace(/@[^/]*$/, ""), routed });

const LEVEL_RE = /:(off|minimal|low|medium|high|xhigh|max|auto)$/;

type Expand = (role: string) => string | undefined;
type Keep = (model: ModelName) => boolean;

/** The patterns of a comma list, in order; a role alias expands to that role's value, read live. */
function patterns(text: string, expand: Expand, depth = 0): string[] {
	return text.split(",").map(s => s.trim()).filter(Boolean).flatMap(raw => {
		if (!raw.startsWith("@")) return [raw];
		const value = depth < 8 ? expand(raw.slice(1)) : undefined;
		return value === undefined ? [] : patterns(value, expand, depth + 1);
	});
}

function match(raw: string, pool: readonly ModelName[]): { model: ModelName; level?: string } | undefined {
	const level = LEVEL_RE.exec(raw)?.[1];
	const [p, pin] = raw.replace(LEVEL_RE, "").split("@");
	const glob = p.includes("*") ? new RegExp(`^${p.split("*").map(x => x.replace(/[.+?^${}()|[\]\\]/g, "\\$&")).join(".*")}$`) : null;
	const m = pool.find(m =>
		glob ? glob.test(m.plain) : p.includes("/") ? m.plain === p : m.plain.slice(m.plain.indexOf("/") + 1) === p || m.plain.endsWith(`/${p}`),
	);
	return m && { model: pin ? name(`${m.plain}@${pin}`) : m, level };
}

function resolve(text: string, pool: readonly ModelName[], keep: Keep, expand: Expand) {
	const kept = pool.filter(keep);
	return allowedRoute(patterns(text, expand), (p, whole) => match(p, whole ? pool : kept), r => keep(r.model));
}

/**
 * The resolver over `pool`, reading `modelRoles` and `retry.fallbackChains` through `read` (live, as omp
 * reads its settings). `defaults` are the built-in priority lists of roles with no configured chain;
 * `builtIn` the roles omp knows without config. A model in `tiny` is not in the chat pool: `reach` resolves
 * over the whole pool and over the chat pool, as omp's consumers do. The advisor follows omp's advisor
 * rule: a configured advisor (a comma list) wins outright; else the `slow` role; else `defaults.advisor`.
 * `calls` counts every call of each method.
 */
export function fakeRoles(
	read: (id: string) => SettingView | undefined,
	pool: readonly string[],
	defaults: Record<string, string[]> = {},
	builtIn: string[] = ["default", "smol", "task"],
	tiny: readonly string[] = [],
): RoleResolver & { calls: Record<string, number> } {
	const models = pool.map(name);
	const calls: Record<string, number> = {};
	const count = (k: string) => void (calls[k] = (calls[k] ?? 0) + 1);
	const record = (id: string) => (read(id)?.value ?? {}) as Record<string, unknown>;
	const expand = (role: string) => {
		const v = record("modelRoles")[role];
		return typeof v === "string" ? v : undefined;
	};
	const chat = (p: readonly ModelName[]) => p.filter(m => !tiny.includes(m.plain));
	const ordered = (role: string, pool: readonly ModelName[], keep: Keep): RoleCandidate[] => {
		const value = record("modelRoles")[role];
		const chain = record("retry.fallbackChains")[role];
		const selectors = [...(typeof value === "string" ? [value] : []), ...(Array.isArray(chain) ? (chain as string[]) : (defaults[role] ?? []))];
		const out: RoleCandidate[] = [];
		for (const s of selectors) {
			const r = resolve(s, pool, keep, expand);
			if (!r || out.some(c => c.name.routed === r.model.routed)) continue;
			out.push({ name: r.model, selector: r.level ? `${r.model.routed}:${r.level}` : r.model.routed });
		}
		return out;
	};
	const candidate = (r: { model: ModelName; level?: string }): RoleCandidate => ({ name: r.model, selector: r.level ? `${r.model.routed}:${r.level}` : r.model.routed });
	const texts = () => [
		...Object.values(record("modelRoles")).filter((v): v is string => typeof v === "string"),
		...Object.values(record("retry.fallbackChains")).flatMap(c => (Array.isArray(c) ? c.filter((e): e is string => typeof e === "string") : [])),
		...Object.values(defaults).flat(),
	];
	return {
		calls,
		roles: () => (count("roles"), [...new Set([...builtIn, ...Object.keys(record("modelRoles")), ...Object.keys(record("retry.fallbackChains")).filter(k => !k.includes("/"))])]),
		chain: (role, keep) => (count("chain"), ordered(role, models, keep)),
		reach: (role, keep) => (count("reach"), [models, chat(models)].flatMap(p => ordered(role, p, keep).map(c => c.name))),
		entry: (s, keep) => {
			count("entry");
			if (s.endsWith("/*")) return models.filter(m => keep(m) && m.plain.startsWith(s.slice(0, -1)));
			return [models, chat(models)].flatMap(p => resolve(s, p, keep, expand)?.model ?? []);
		},
		advisor: keep => {
			count("advisor");
			const p = chat(models);
			const value = expand("advisor");
			const slow = expand("slow");
			const first = value ? resolve(value, p, keep, expand) : slow ? resolve(slow, p, keep, expand) : (defaults.advisor ?? []).map(d => resolve(d, p, keep, expand)).find(Boolean);
			const pick = first ? candidate(first) : undefined;
			const own = record("retry.fallbackChains").advisor;
			const named: RoleCandidate[] = [];
			if (value)
				for (const t of [...value.split(",").map(x => x.trim()), ...(Array.isArray(own) ? (own as string[]) : [])]) {
					const r = resolve(t, p, keep, expand);
					if (r && r.model.routed !== pick?.name.routed && !named.some(c => c.name.routed === r.model.routed)) named.push(candidate(r));
				}
			return { pick, configured: Boolean(value), named };
		},
		universe: () => {
			count("universe");
			const pins = new Set(texts().flatMap(t => t.split(",")).flatMap(t => /@([a-z0-9/-]+)(?::[a-z]+)?$/i.exec(t.trim())?.[1] ?? []));
			return models.flatMap(m => [m, ...[...pins].map(u => name(`${m.plain}@${u}`))]);
		},
	};
}
