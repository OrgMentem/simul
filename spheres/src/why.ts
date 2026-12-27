import type { TreeState } from "./touch.ts";
import { type AttachSources, NO_MODEL, type SpheresChange, type ModelName, type PatternSource, type Plan, patternMatches, type ModelRule, modelAllowed, type Write } from "./plan.ts";
import type { PolicyState } from "./policy-state.ts";
import { PROJECT_DENY } from "./which.ts";

// The report of `/why` (dev/spheres/design-history.md "See the policy (brief 4A)" §3): one object built from the facts the session kept
// when it decided, and its two forms, text and JSON. Pure: no disk, no omp, no spheres file read.

export const WHY_VERSION = 2;
/**
 * The largest notify frame omp delivers whole over RPC in either protocol: 1 MiB (omp `rpc-frame.ts`
 * MAX_RPC_FRAME_BYTES). Protocol 2 reassembles up to 64 MiB, but a protocol-1 client gets a larger frame cut
 * down, and the extension cannot tell which protocol the client chose.
 */
export const MAX_REPORT_BYTES = 1024 * 1024;

export type WhyStatus = "pending" | "applied" | "failed" | "no spheres file";

export interface WhyInput {
	status: WhyStatus;
	policyState: PolicyState;
	warnings?: readonly string[];
	/** The start folder of the session, as the factory found it. */
	start: string;
	home: string;
	/** The startup plan; null with no spheres file. */
	plan: Plan | null;
	/** The attach writes in force, each with its `before`. */
	attach: readonly Write[];
	/** The tree's committed facts, read in its queue; null with no spheres file. */
	tree: {
		state: TreeState;
		rule: ModelRule;
		sources: readonly PatternSource[];
		broken: string | null;
		/** The policy writes in force, each with its `before`. */
		written: readonly Write[];
		/** The spheres file defines a model policy (noModelPolicy is false). */
		modelPolicy: boolean;
		toolPolicy?: boolean;
	} | null;
	/** The session's current model; null when it has none. */
	model: ModelName | null;
	/** The live child entries of the tree. */
	children: readonly { id: string; selector: string; model: ModelName | null }[];
	/** The session's pool: one call of ctx.models.list(). */
	pool: readonly ModelName[];
	/** isBackgroundRefreshPending(), read immediately before that call: omp's refresh can still add models to the pool. */
	listLoading: boolean;
	/** List the model strings each pattern matches. */
	models: boolean;
}

/** The pool models a pattern matches, by provider, and how many of them the rule allows in this tree now. */
export interface PatternCount {
	count: number;
	byProvider: Record<string, number>;
	/** Matched models that modelAllowed passes under the rule in force. */
	allowed: number;
	/** With `--models`: each matched model string (the routed form), in pool order. */
	models?: string[];
}

export interface WhyTouch {
	/** ISO time of the decision. */
	at: string;
	path: string;
	/** The search root the path came through; null for a touched path. */
	via: string | null;
	spheres: string[];
	dropped: string[];
	added: string[];
}

/** A role, a chain or `disabledProviders` whose value the extension changed: the value before and the value now. */
export interface WhyWrite {
	setting: string;
	/** The role or chain key; null for a whole setting. */
	key: string | null;
	before: unknown;
	now: unknown;
}

export type WhyPolicy = ({ modelPolicy: true } | { modelPolicy: false }) & WhyPolicyDetails;

interface WhyPolicyDetails {
	broken: string | null;
	/** The pool was read while omp's background model refresh ran: the counts can change (dev/spheres/design-history.md "A model list that grows" §4). */
	listLoading: boolean;
	allow: { start: string[]; now: string[] };
	deny: { start: string[]; now: string[] };
	/** `allowedHere`: an allow list in force holds this pattern. Whether a model is allowed is per model (`models.allowed`): another allowed pattern can allow it, a deny can block it. */
	restricted: { pattern: string; lists: string[]; allowedHere: boolean; models: PatternCount }[];
	denyInForce: { name: string; spheres: string[]; patterns: { pattern: string; models: PatternCount }[] }[];
	touches: WhyTouch[];
	writes: WhyWrite[];
}

export interface WhyReport {
	version: typeof WHY_VERSION;
	status: WhyStatus;
	state: PolicyState["state"];
	reason?: PolicyState["reason"];
	warnings: readonly string[];
	start: { folder: string; spheres: string[]; envSpheres: SpheresChange | null };
	attach: (AttachSources & { writes: { id: string; before: unknown; now: unknown }[]; warnings: string[] }) | null;
	/** Null when no policy applies; the short form means there are no live policy changes to report. */
	policy: WhyPolicy | { modelPolicy: false } | null;
	session: {
		model: { name: string; allowed: boolean | null } | null;
		children: { id: string; selector: string; model: string | null; allowed: boolean | null }[];
	};
}

/** A record's own value: a key named like an Object member (`constructor`) is a key like any other. */
const own = <T>(rec: Record<string, T>, key: string): T | undefined => (Object.hasOwn(rec, key) ? rec[key] : undefined);

function count(pattern: string, pool: readonly ModelName[], rule: ModelRule, list: boolean): PatternCount {
	const hits = pool.filter(m => patternMatches(pattern, m));
	const by = new Map<string, number>();
	for (const m of hits) {
		const p = m.plain.slice(0, m.plain.indexOf("/"));
		by.set(p, (by.get(p) ?? 0) + 1);
	}
	const c = { count: hits.length, byProvider: Object.fromEntries(by), allowed: hits.filter(m => modelAllowed(m, rule)).length };
	return list ? { ...c, models: hits.map(m => m.routed) } : c;
}

/** Each role or chain key whose value differs from its `before`, and every other written setting whole. */
function writesOf(written: readonly Write[]): WhyWrite[] {
	const out: WhyWrite[] = [];
	for (const w of written) {
		if (w.id === "modelRoles" || w.id === "retry.fallbackChains") {
			const before = (w.before ?? {}) as Record<string, unknown>;
			const now = (w.value ?? {}) as Record<string, unknown>;
			for (const key of new Set([...Object.keys(before), ...Object.keys(now)]))
				if (!Bun.deepEquals(own(before, key), own(now, key))) out.push({ setting: w.id, key, before: own(before, key), now: own(now, key) });
		} else if (!Bun.deepEquals(w.before, w.value)) out.push({ setting: w.id, key: null, before: w.before, now: w.value });
	}
	return out;
}

/** The report, from the kept facts. The only source of the text and of the JSON. */
export function whyReport(input: WhyInput): WhyReport {
	const { plan, tree } = input;
	const allowed = (m: ModelName | null) => (m && tree ? modelAllowed(m, tree.rule) : null);
	const session = {
		model: input.model ? { name: input.model.routed, allowed: allowed(input.model) } : null,
		children: input.children.map(c => ({ id: c.id, selector: c.selector, model: c.model?.routed ?? null, allowed: allowed(c.model) })),
	};
	const start = { folder: input.start, spheres: plan?.spheres ?? [], envSpheres: plan?.envSpheres ?? null };
	const base = { version: WHY_VERSION, status: input.status, ...input.policyState, warnings: input.warnings ?? [], start, session } as const;
	if (input.status !== "applied" || input.policyState.state === "unavailable" || !plan) return { ...base, attach: null, policy: null, session };
	const attach = {
		...plan.sources,
		writes: input.attach.map(w => ({ id: w.id, before: w.before, now: w.value })),
		warnings: [...plan.warnings],
	};
	let policy: WhyReport["policy"] = null;
	if (tree && !tree.modelPolicy && !tree.toolPolicy && !tree.state.touches.length) policy = { modelPolicy: false };
	else if (tree) {
		const { state, rule, sources } = tree;
		const spheresOf = (name: string) => [...new Set([...(own(plan.denySpheres, name) ?? []), ...state.touches.flatMap(t => own(t.denySpheres, name) ?? [])])];
		policy = {
			...(tree.modelPolicy ? { modelPolicy: true } : { modelPolicy: false }),
			broken: tree.broken,
			listLoading: input.listLoading,
			allow: { start: [...state.start.allow], now: [...state.allow] },
			deny: { start: [...state.start.deny], now: [...state.deny] },
			restricted: rule.restricted.map(pattern => ({
				pattern,
				lists: sources.find(s => s.pattern === pattern)?.restricted ?? [],
				allowedHere: rule.allowed.includes(pattern),
				models: count(pattern, input.pool, rule, input.models),
			})),
			denyInForce: state.deny.map(name => ({
				name,
				spheres: spheresOf(name),
				patterns: sources.filter(s => s.deny.includes(name)).map(s => ({ pattern: s.pattern, models: count(s.pattern, input.pool, rule, input.models) })),
			})),
			touches: state.touches.map(t => ({ at: new Date(t.at).toISOString(), path: t.path, via: t.via, spheres: [...t.spheres], dropped: [...t.dropped], added: [...t.added] })),
			writes: writesOf(tree.written),
		};
	}
	return { ...base, attach, policy };
}

const tilde = (p: string, home: string) => (p === home ? "~" : p.startsWith(`${home}/`) ? `~${p.slice(home.length)}` : p);
const list = (xs: readonly string[]) => (xs.length ? xs.join(", ") : "none");
const json = (v: unknown) => (v === undefined ? "unset" : JSON.stringify(v));

function counted(c: PatternCount): string {
	const by = Object.entries(c.byProvider).map(([p, n]) => `${p} ${n}`).join(", ");
	return `matches ${c.count} model${c.count === 1 ? "" : "s"} of this session${by ? ` (${by})` : ""}, ${c.allowed} allowed here${c.models?.length ? `:\n    ${c.models.join("\n    ")}` : ""}`;
}

/** A list (a chain, an attach setting): the entries it lost and gained; any other value: before → now. */
function changed(w: { before: unknown; now: unknown }): string {
	if (Array.isArray(w.before) && Array.isArray(w.now)) {
		const gone = w.before.filter(x => !(w.now as unknown[]).some(y => Bun.deepEquals(x, y)));
		const came = w.now.filter(x => !(w.before as unknown[]).some(y => Bun.deepEquals(x, y)));
		const parts = [gone.length ? `removed ${gone.map(json).join(", ")}` : "", came.length ? `added ${came.map(json).join(", ")}` : ""].filter(Boolean);
		return parts.length ? parts.join("; ") : `reordered: ${json(w.now)}`;
	}
	return `${json(w.before)} → ${json(w.now)}`;
}

/** The report as short text: a few lines per part, no part when it is empty. */
export function whyText(r: WhyReport, home: string): string {
	const out: string[] = [];
	if (r.status === "no spheres file") return "simul-spheres /why: no spheres file: no sphere setting and no model policy was applied";
	if (r.state === "unavailable" || r.status !== "applied")
		return [`simul-spheres /why: ${r.state}${r.reason ? ` (${r.reason})` : ""}: no policy applies`, ...r.warnings].join("\n");
	out.push(`simul-spheres /why: ${tilde(r.start.folder, home)}`);
	if (r.reason) out.push(`policy: ${r.state} (${r.reason})`);
	for (const w of r.warnings) out.push(`warning: ${w}`);
	out.push(`spheres: ${list(r.start.spheres)}`);
	const od = r.start.envSpheres;
	if (od) out.push(`SIMUL_SPHERES ${JSON.stringify(od.text)}: added ${list(od.added)}; dropped ${list(od.dropped)}${od.warnings.length ? `; ${od.warnings.join("; ")}` : ""}`);
	const a = r.attach;
	if (a) {
		for (const b of a.bundles) {
			const from = typeof b.project === "string" ? `project ${tilde(b.project, home)}` : b.sphere;
			out.push(`bundle ${tilde(b.path, home)} (${from})`);
		}
		for (const x of a.remove) out.push(`remove ${x.id} (${x.sphere ?? x.list}): ${x.setting} + ${x.value}`);
		for (const x of a.settings) out.push(`setting ${x.id} = ${JSON.stringify(x.value)} (${x.sphere})`);
		for (const w of a.writes) out.push(`${w.id}: ${changed(w)}`);
		for (const w of a.warnings) out.push(`warning: ${w}`);
	}
	const p = r.policy;
	if (p && !p.modelPolicy) out.push("model policy: none");
	if (p && "touches" in p) {
		if (p.broken) out.push(`BROKEN: ${p.broken}`);
		if (p.modelPolicy && p.listLoading) out.push("model list: omp's background refresh is still running; the counts below can change");
		out.push(`allow: ${list(p.allow.now)} (at start: ${list(p.allow.start)}); deny: ${list(p.deny.now)} (at start: ${list(p.deny.start)})`);
		for (const x of p.restricted) out.push(`restricted ${x.pattern} (${x.lists.join(", ")}): ${x.allowedHere ? "allowed here" : "not allowed here"}; ${counted(x.models)}`);
		for (const l of p.denyInForce) {
			const spheres = l.spheres.filter(s => s !== PROJECT_DENY);
			const from = [spheres.length ? `sphere ${spheres.join(", ")}` : "", l.spheres.includes(PROJECT_DENY) ? "project entry" : ""].filter(Boolean).join("; ");
			out.push(`deny ${l.name} (${from || "no sphere"})`);
			for (const x of l.patterns) out.push(`  blocks ${x.pattern}; ${counted(x.models)}`);
		}
		for (const t of p.touches) {
			const inside = t.spheres.join(", ") || "no sphere";
			const where = t.via ? `${tilde(t.via, home)} (below: ${tilde(t.path, home)}, in ${inside})` : `${tilde(t.path, home)} (in ${inside})`;
			const what = [t.dropped.length ? `dropped allow ${t.dropped.join(", ")}` : "", t.added.length ? `added deny ${t.added.join(", ")}` : ""].filter(Boolean).join("; ");
			out.push(`touch ${new Date(t.at).toTimeString().slice(0, 8)} ${where}: ${what}`);
		}
		for (const w of p.writes) {
			// A role the block leaves with no model: say what that means, not only the placeholder value.
			const none = w.setting === "modelRoles" && w.key !== null && w.now === NO_MODEL ? ` (no model: no ${w.key} runs)` : "";
			out.push(`${w.key === null ? w.setting : `${w.setting}.${w.key}`}: ${changed(w)}${none}`);
		}
	}
	const s = r.session;
	const verdict = (allowed: boolean | null) => (allowed === null ? "" : allowed ? " (allowed)" : " (NOT allowed)");
	out.push(`model: ${s.model ? `${s.model.name}${verdict(s.model.allowed)}` : "none"}`);
	for (const c of s.children) out.push(`child ${c.id} (${c.selector}): ${c.model ?? "no model"}${verdict(c.allowed)}`);
	return out.join("\n");
}

/**
 * Whether a message fits one notify over RPC; null when it does, else the error line. Measures the whole frame
 * omp writes (`rpc-mode.ts` notify: type, id, method, message, notifyType), with its JSON escapes and a longer id
 * than omp's.
 */
export function tooLarge(message: string, limit = MAX_REPORT_BYTES): string | null {
	const frame = { type: "extension_ui_request", id: "0".repeat(32), method: "notify", message, notifyType: "warning" };
	const bytes = Buffer.byteLength(JSON.stringify(frame), "utf8") + 1;
	return bytes > limit ? `simul-spheres /why: the report has ${bytes} bytes, more than the ${limit} that one notify carries; nothing shown` : null;
}
