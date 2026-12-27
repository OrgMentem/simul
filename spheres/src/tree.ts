import * as fs from "node:fs";
import { ReplaceError } from "./apply.ts";
import { type ModelName, type PatternSource, type PolicyPlan, type RoleResolver, type ModelRule, itemDecision, modelAllowed, ruleOf, type Write } from "./plan.ts";
import { type ClassContext, classify, startState, type ToolPath, toolPaths, type Touch, transition, type TreeState } from "./touch.ts";
import type { DegradedReason, UnavailableReason } from "./policy-state.ts";

// The touch rule at run time (dev/spheres/design-history.md "The touch rule at run time (brief 3B1)"). One Tree per process,
// on globalThis, shared by the main session and its normal children. Every decision runs in its queue.

/** The part of an omp `Model` the tree uses. */
export interface ModelRef {
	provider: string;
	id: string;
}

/** One live normal session of the tree. */
export interface Entry {
	id: string;
	main: boolean;
	/** `@default` for a main session; `@<modelRole>` (latest session_init) or `@default` for a child. */
	selector: string;
	model(): ModelRef | undefined;
	resolve(spec: string): ModelRef | undefined;
	/** The role as the settings that the tree writes give it: an ACP session's own settings are a clone. */
	resolveWritten?(spec: string): ModelRef | undefined;
	setModel(model: ModelRef): Promise<boolean>;
	notify(line: string, kind: "info" | "warning"): void;
	filterTools?(): Promise<void>;
}

/** The tree state as a trace record shows it, with the terms of the spheres file. */
export interface TreeSnapshot {
	allow: string[];
	deny: string[];
	touches: TraceTouch[];
	broken: string | null;
}

/** A touch as a trace record shows it. */
export interface TraceTouch {
	path: string;
	via: string | null;
	spheres: string[];
	dropped: string[];
	added: string[];
	denySpheres: Record<string, string[]>;
	at: number;
}

export const traceTouch = (x: Touch): TraceTouch => ({ path: x.path, via: x.via, spheres: [...x.spheres], dropped: [...x.dropped], added: [...x.added], denySpheres: structuredClone(x.denySpheres), at: x.at });

export type TraceEvent = "start" | "commit" | "block" | "rollback" | "spawn" | "correct" | "reset" | "grow";

export interface Tree {
	state: TreeState;
	rule: ModelRule;
	/** Where each pattern of `rule` comes from; set with `rule` (adopt). A record for `/why`: no decision reads it. */
	sources: PatternSource[];
	onPolicy?(holding?: readonly string[], reason?: DegradedReason | UnavailableReason): void;
	/** The policy writes in force, each with the value before it (Overrides.current). A record for `/why`. */
	written(): Write[];
	/** The spheres file defines a model policy (not noModelPolicy), kept when the tree starts. A record for `/why`. */
	modelPolicy: boolean;
	broken: string | null;
	/**
	 * Restore the policy baseline and write the plan of this allow and deny (Overrides.replace), with the
	 * role writes once `roles` is set. Throws ReplaceError.
	 */
	replace(allow: readonly string[], deny: readonly string[]): PolicyPlan;
	/**
	 * One settle pass over the settings in force: the plan of this allow and deny with the role writes, no
	 * restore and no write (dev/spheres/design-history.md "A model list that grows" §2). Its writes are what a replace would still change;
	 * none: the policy in force blocks every model that the lists hold now.
	 */
	check(allow: readonly string[], deny: readonly string[]): PolicyPlan;
	/**
	 * Makes omp's role resolution for one plan (each plan resolves over the settings it reads, so it gets a
	 * fresh one); set by the main session's session_start (start); null before it.
	 */
	roles: (() => RoleResolver) | null;
	/**
	 * The number of models in omp's list now (`getAvailable("all")`); set by the main session's session_start with
	 * `roles`, null before it. A later refresh (dev/spheres/design-history.md "A model list that grows" §9): a prompt compares it with
	 * `checkedSize` and queues the check when it differs.
	 */
	listSize: (() => number) | null;
	/** `listSize()` when the last plan of the start or of a check read the lists; null before the start. */
	checkedSize: number | null;
	/** A model's name for the rule: `provider/id` and omp's formatModelStringWithRouting form. */
	name(model: ModelRef): ModelName;
	classContext: ClassContext;
	home: string;
	sessions: Map<string, Entry>;
	queue: Promise<unknown>;
	/** touchDeadline(omp's tool_call limit). */
	queueMs: number;
	/** SET_MODEL_MS and SPAWN_MS; fields, so a test can shorten them. */
	setModelMs: number;
	spawnMs: number;
	/** setModel calls that passed their limit and have not settled: one may still land. */
	pending: Set<Promise<unknown>>;
	/** Called after each decision that the probes compare (dev/spheres/design-history.md §8). */
	trace(event: TraceEvent, record: Record<string, unknown>): void;
}

export const TREE = Symbol.for("simul-spheres.tree");
/** The limit of one setModel await inside the queue. */
export const SET_MODEL_MS = 5000;
/**
 * The deadline of a touch, from omp's `extensionHandlers.toolCallTimeoutMs`: a touch that starts later than
 * this after its tool call is blocked before any change, so a job never changes the policy of a call that
 * omp already settled. The job itself takes at most one replace and SET_MODEL_MS of model changes.
 */
export function touchDeadline(toolCallTimeoutMs: number): number {
	return Math.max(0, toolCallTimeoutMs - SET_MODEL_MS - 2000);
}
/** omp's limit for `before_subagent_spawn` (runner.ts EXTENSION_HANDLER_TIMEOUT_MS, 30 s); past it omp keeps the child's model. */
export const SPAWN_MS = 20000;

export const modelString = (m: ModelRef | undefined): string | null => (m ? `${m.provider}/${m.id}` : null);

/** Commit a plan's rule, and the record of where its patterns come from. */
export function adopt(t: Tree, plan: PolicyPlan): void {
	t.rule = ruleOf(plan);
	t.sources = plan.sources;
}

export function snapshot(t: Tree): TreeSnapshot {
	return { allow: [...t.state.allow], deny: [...t.state.deny], touches: t.state.touches.map(traceTouch), broken: t.broken };
}

/** Run `fn` after every earlier call has settled. A failed call does not stop the chain. */
export function run<T>(t: Tree, fn: () => Promise<T> | T): Promise<T> {
	const next = t.queue.then(fn, fn);
	t.queue = next.catch(() => {});
	return next;
}

/**
 * A setModel with a limit. omp cannot cancel it: one that passes its limit may still switch the model
 * later, over a later decision. So it marks the tree broken, and stays in `pending` until it settles;
 * /new waits for no pending switch.
 */
async function limited(t: Tree, entry: Entry, model: ModelRef): Promise<boolean> {
	let settled = false;
	const call = Promise.resolve()
		.then(() => entry.setModel(model))
		.finally(() => {
			settled = true;
		});
	const { promise, resolve } = Promise.withResolvers<boolean>();
	const timer = setTimeout(() => resolve(false), t.setModelMs);
	try {
		const ok = await Promise.race([call.catch(() => false), promise]);
		if (!ok) {
			if (!settled) {
				t.pending.add(call);
				call.finally(() => t.pending.delete(call)).catch(() => {});
				t.broken ??= `the switch of ${entry.id} to ${modelString(model)} did not finish in ${t.setModelMs / 1000} s`;
			}
		}
		return ok;
	} finally {
		clearTimeout(timer);
	}
}

/** The allowed model of a selector under a rule, or null. A resolve that throws gives null. */
function strict(t: Tree, entry: Entry, rule: ModelRule): ModelRef | null {
	for (const resolve of [entry.resolve, entry.resolveWritten]) {
		let m: ModelRef | undefined;
		try {
			m = resolve?.(entry.selector);
		} catch {
			continue;
		}
		if (m && modelAllowed(t.name(m), rule)) return m;
	}
	return null;
}

function mainEntry(t: Tree): Entry | undefined {
	for (const e of t.sessions.values()) if (e.main) return e;
	return [...t.sessions.values()][0];
}

/** Add a session's entry, after every running decision (a decision sees a fixed set of sessions). */
export function register(t: Tree, entry: Entry): Promise<void> {
	return run(t, () => {
		t.sessions.set(entry.id, entry);
	});
}

export function unregister(t: Tree, id: string): Promise<void> {
	return run(t, () => {
		t.sessions.delete(id);
	});
}

/** One line or one record must not change a decision: their errors are dropped. */
function quiet(fn: () => void): void {
	try {
		fn();
	} catch {}
}

function replaceOrBreak(t: Tree, allow: readonly string[], deny: readonly string[]): PolicyPlan | string {
	try {
		return t.replace(allow, deny);
	} catch (error) {
		if (error instanceof ReplaceError && !error.restored) {
			t.broken = error.message;
			t.onPolicy?.(undefined, "rollback_failed");
		}
		return error instanceof Error ? error.message : String(error);
	}
}

export interface Decision {
	block?: true;
	reason?: string;
}

/**
 * No touch can change this tree: no allowance is in force, and every deny that an sphere names is in force.
 * R6 keeps it so until /new. dev/spheres/design-history.md "The touch rule, amended" §8.
 */
function idle(t: Tree): boolean {
	if (t.state.allow.length) return false;
	const reg = t.classContext.spheresFile;
	if (!reg.present) return true;
	const inForce = new Set(t.state.deny);
	return !reg.issues.some(i => i.sphere !== undefined || i.project !== undefined) && reg.spheres.every(d => d.deny.every(l => inForce.has(l)))
		&& Object.values(reg.projects).every(entry => entry.deny.every(l => inForce.has(l)));
}

/**
 * No model policy means no restricted model pattern and no sphere or project deny that names a model or provider.
 * In that case the model checks leave every model to omp.
 */
export function noModelPolicy(t: Tree): boolean {
	const reg = t.classContext.spheresFile;
	return t.rule.restricted.length === 0 && (!reg.present || [...reg.spheres, ...Object.values(reg.projects)].every(d =>
		d.deny.every(name => !reg.lists[name]?.items.some(item => item.startsWith("model:") || item.startsWith("provider:")))));
}

/**
 * A session that starts in a folder other than the tree's start folder counts as a touch of that folder:
 * the folder's denies join the tree, and an allow that the folder does not have drops.
 */
export function join(t: Tree, folder: string): Promise<Decision | undefined> {
	return touch(t, "session in", {}, folder, [{ path: folder, tree: false, field: "session.cwd" }]);
}

/** `tool_call`: dev/spheres/design-history.md §4. Never throws: a throw of its own blocks the tool with the message. */
export function touch(t: Tree, tool: string, input: unknown, cwd: string, touched?: readonly ToolPath[]): Promise<Decision | undefined> {
	const toolDecision = () => {
		const d = itemDecision(t.classContext.spheresFile, t.state.allow, t.state.deny, { kind: "tool", id: tool });
		return d.open ? undefined : { block: true as const, reason: `simul-spheres: ${tool} is closed by list ${d.list} (${d.reason})` };
	};
	const unchanged = async () => {
		const blocked = toolDecision();
		for (const entry of t.sessions.values()) if (t.modelPolicy && !await fix(t, entry))
			return blocked ?? { block: true as const, reason: `simul-spheres: no allowed model for ${entry.id}; the ${tool} call is blocked` };
		return blocked;
	};
	if (!t.broken && idle(t)) {
		const correction = t.modelPolicy && [...t.sessions.values()].some(entry => {
			const current = entry.model();
			return current && !modelAllowed(t.name(current), t.rule);
		});
		if (!correction) return Promise.resolve(toolDecision());
	}
	const queued = Date.now();
	return run(t, async () => {
		try {
			if (Date.now() - queued > t.queueMs) return { block: true, reason: `simul-spheres: the touch check waited more than ${t.queueMs / 1000} s for earlier checks; the ${tool} call is blocked` };
			if (t.broken) return { block: true, reason: `simul-spheres: the model policy of this session tree is broken (${t.broken}); every tool call is blocked until /new or a restart` };
			if (idle(t)) return unchanged();
			const paths = touched ?? toolPaths(tool, input, cwd, { home: t.home, exists: p => fs.existsSync(p) });
			const classes = classify(paths, t.classContext);
			const unknown = classes.find(c => c.kind === "unknown");
			if (unknown) {
				const reason = `simul-spheres: cannot class ${unknown.path} (${unknown.error ?? "unknown"}); the ${tool} call is blocked`;
				t.trace("block", { tool, path: unknown.path, reason });
				return { block: true, reason };
			}
			const old = t.state;
			const { state: next, changes } = transition(old, classes, Date.now());
			const holding = classes.flatMap(c => c.spheres);
			if (next === old) {
				if (holding.length) t.onPolicy?.(holding);
				return unchanged();
			}
			const began = performance.now();
			const plan = replaceOrBreak(t, next.allow, next.deny);
			const replaceMs = Math.round(performance.now() - began);
			if (typeof plan === "string") {
				if (!t.broken) t.onPolicy?.(holding, "rewrite_failed");
				const reason = `simul-spheres: ${plan}; the ${tool} call is blocked${t.broken ? "; every later tool call is blocked until /new or a restart" : ""}`;
				t.trace("block", { tool, reason });
				return { block: true, reason };
			}
			t.state = next;
			adopt(t, plan);
			t.onPolicy?.(holding);
			await Promise.all([...t.sessions.values()].map(entry => entry.filterTools?.()));
			const moves: { entry: Entry; from: string; to: ModelRef }[] = [];
			let failure: string | null = null;
			if (t.modelPolicy) for (const entry of t.sessions.values()) {
				const cur = entry.model();
				if (!cur || modelAllowed(t.name(cur), plan)) continue;
				const to = strict(t, entry, plan);
				if (!to) {
					const model = t.name(cur);
					const list = itemDecision(t.classContext.spheresFile, next.allow, next.deny, { kind: "model", id: model.plain, routed: model.routed }).list;
					failure ??= `no allowed model for ${entry.id} (${entry.selector}) after the touch of ${changes[0].path}${list ? `; list ${list} closes ${model.plain}` : ""}`;
					continue;
				}
				moves.push({ entry, from: modelString(cur)!, to });
			}
			// In parallel, so the job takes at most SET_MODEL_MS. A switch past its limit breaks the tree (limited).
			const done = await Promise.all(moves.map(m => limited(t, m.entry, m.to)));
			const bad = moves.filter((_, i) => !done[i]);
			if (bad.length) failure ??= `could not switch ${bad.map(m => `${m.entry.id} to ${modelString(m.to)}`).join(", ")}`;
			const switchedMoves = moves.filter((_, i) => done[i]);
			const line = changes
				.map(c => `${tool} ${c.via ? `${c.via} (below: ${c.path}, in ${c.spheres.join(", ")})` : `${c.path} (in ${c.spheres.join(", ")})`}${c.dropped.length ? `: dropped allow ${c.dropped.join(", ")}` : ""}${c.added.length ? `${c.dropped.length ? ";" : ":"} added deny ${c.added.join(", ")}` : ""}`)
				.join("; ");
			const switched = switchedMoves.map(m => `${m.entry.id} ${m.from} → ${modelString(m.to)}`).join(", ");
			// A warning: an info notice is a status line that the next status replaces (dev/spheres/design-history.md "The lines that stay").
			quiet(() => mainEntry(t)?.notify(`simul-spheres: ${line}${switched ? `; ${switched}` : ""}`, "warning"));
			quiet(() => t.trace("commit", { tool, changes: changes.map(traceTouch), moves: switchedMoves.map(m => ({ id: m.entry.id, from: m.from, to: modelString(m.to) })), replaceMs }));
			return toolDecision() ?? (failure ? { block: true, reason: `simul-spheres: ${failure}; the ${tool} call is blocked` } : undefined);
		} catch (error) {
			return { block: true, reason: `simul-spheres: the touch check failed (${error instanceof Error ? error.message : String(error)}); the ${tool} call is blocked` };
		}
	});
}

export interface SpawnEvent {
	patterns: readonly string[];
	modelRole?: string;
	agent?: string;
}

export type SpawnResult = { model?: string | string[]; block?: true; reason?: string } | undefined;

const THINKING_RE = /:(?:off|minimal|low|medium|high|xhigh|max|auto)$/i;

/**
 * `before_subagent_spawn`: dev/spheres/design-history.md §5 and "Restricted models" §4. `resolve` is the parent's. Every pattern
 * is resolved; when one is blocked, the allowed ones go back in order, else the role's model. Never throws: a throw blocks the spawn.
 * omp keeps the child's model when this handler passes its limit, so a decision that waits in the queue
 * longer than SPAWN_MS blocks the spawn instead.
 */
export async function spawn(t: Tree, event: SpawnEvent, resolve: (spec: string) => ModelRef | undefined): Promise<SpawnResult> {
	if (noModelPolicy(t)) return undefined;
	const late = Promise.withResolvers<SpawnResult>();
	const timer = setTimeout(() => late.resolve({ block: true, reason: `simul-spheres: the spawn check waited more than ${t.spawnMs / 1000} s for earlier checks` }), t.spawnMs);
	try {
		return await Promise.race([decideSpawn(t, event, resolve), late.promise]);
	} finally {
		clearTimeout(timer);
	}
}

function decideSpawn(t: Tree, event: SpawnEvent, resolve: (spec: string) => ModelRef | undefined): Promise<SpawnResult> {
	return run(t, () => {
		try {
			const tryResolve = (spec: string) => {
				try {
					return resolve(spec);
				} catch {
					return undefined;
				}
			};
			// Every candidate counts, not only the first: omp installs the later ones as the child's own retry
			// chain (task/executor.ts installSubagentRetryFallbackChain).
			const resolved = event.patterns.flatMap(p => {
				const m = tryResolve(p);
				return m ? [{ p, m }] : [];
			});
			const first = resolved[0]?.m;
			const ok = resolved.filter(x => modelAllowed(t.name(x.m), t.rule));
			if (ok.length && ok.length === resolved.length) {
				t.trace("spawn", { agent: event.agent, patterns: event.patterns, first: modelString(first) });
				return undefined;
			}
			if (ok.length) {
				// The allowed ones, in order, as the routed form with the pattern's thinking suffix.
				const model = [...new Set(ok.map(x => t.name(x.m).routed + (THINKING_RE.exec(x.p)?.[0] ?? "")))];
				t.trace("spawn", { agent: event.agent, patterns: event.patterns, first: modelString(first), model });
				return { model: model.length === 1 ? model[0] : model };
			}
			const selector = event.modelRole ? `@${event.modelRole}` : "@default";
			const role = tryResolve(selector);
			if (role && modelAllowed(t.name(role), t.rule)) {
				// The routed form keeps an @upstream pin, so the child gets the model that was checked.
				const model = t.name(role).routed;
				t.trace("spawn", { agent: event.agent, patterns: event.patterns, first: modelString(first), model });
				return { model };
			}
			const reason = `simul-spheres: no allowed model for subagent ${event.agent ?? ""} (${first ? modelString(first) : "no pattern resolves"}; ${selector} gives ${modelString(role) ?? "nothing"})`;
			t.trace("spawn", { agent: event.agent, patterns: event.patterns, first: modelString(first), block: reason });
			return { block: true as const, reason };
		} catch (error) {
			return { block: true as const, reason: `simul-spheres: the spawn check failed (${error instanceof Error ? error.message : String(error)})` };
		}
	});
}

/** A current model that fails the rule goes to the session's strict model, with one line. Runs inside the queue. */
async function fix(t: Tree, entry: Entry): Promise<boolean> {
	const cur = entry.model();
	if (!cur || modelAllowed(t.name(cur), t.rule)) return true;
	const to = strict(t, entry, t.rule);
	let ok = false;
	if (to) {
		try {
			ok = await limited(t, entry, to);
		} catch {}
	}
	const line = ok ? `simul-spheres: ${modelString(cur)} is not allowed in this session tree; switched ${entry.id} to ${modelString(to)}` : `simul-spheres: ${modelString(cur)} is not allowed in this session tree, and no allowed model can take over`;
	quiet(() => entry.notify(line, "warning"));
	// A task child has no UI (its line goes to omp's log only), so the main session shows the line too.
	const host = mainEntry(t);
	if (host && host !== entry) quiet(() => host.notify(line, "warning"));
	t.trace("correct", { id: entry.id, from: modelString(cur), to: ok ? modelString(to) : null });
	return ok;
}

/** `before_agent_start`: dev/spheres/design-history.md §6. A current model that fails the rule goes to the session's strict model. */
export function correct(t: Tree, entry: Entry): Promise<void> {
	if (noModelPolicy(t)) return Promise.resolve();
	return run(t, async () => { await fix(t, entry); });
}

/**
 * The main session's `session_start` (dev/spheres/design-history.md "Restricted models" §4): add its entry, set omp's role
 * resolution and the count of omp's list, write the whole policy of the start allow and deny (now with the role
 * writes), without changing the selected model.
 */
export function start(t: Tree, entry: Entry, roles: () => RoleResolver, listSize: () => number): Promise<void> {
	return run(t, async () => {
		t.sessions.set(entry.id, entry);
		t.roles = roles;
		t.listSize = listSize;
		const began = performance.now();
		const plan = replaceOrBreak(t, t.state.allow, t.state.deny);
		if (typeof plan === "string") {
			if (!t.broken) t.onPolicy?.(undefined, "rewrite_failed");
			await entry.filterTools?.();
			t.trace("start", { error: plan });
			return;
		}
		const replaceMs = Math.round(performance.now() - began);
		// In the same synchronous run as the plan, so the count is that of the lists the plan read.
		t.checkedSize = sizeOf(t);
		adopt(t, plan);
		t.trace("start", { replaceMs });
		await entry.filterTools?.();
	});
}

/** The count of omp's list now, or null without a count (before the start, or a count that threw). */
function sizeOf(t: Tree): number | null {
	try {
		return t.listSize ? t.listSize() : null;
	} catch {
		return null;
	}
}

/** The role and chain keys, and the other settings, whose value differs between two lists of the writes in force. */
function changedKeys(before: readonly Write[], after: readonly Write[]): string[] {
	const out: string[] = [];
	for (const id of new Set([...before, ...after].map(w => w.id))) {
		const a = before.find(w => w.id === id);
		const b = after.find(w => w.id === id);
		// A setting that one list does not hold has its baseline there: the `before` of the other list's write.
		const va = a ? a.value : b!.before;
		const vb = b ? b.value : a!.before;
		if (id !== "modelRoles" && id !== "retry.fallbackChains") {
			if (!Bun.deepEquals(va, vb)) out.push(id);
			continue;
		}
		const ra = (va ?? {}) as Record<string, unknown>;
		const rb = (vb ?? {}) as Record<string, unknown>;
		for (const key of new Set([...Object.keys(ra), ...Object.keys(rb)]))
			if (!Bun.deepEquals(Object.hasOwn(ra, key) ? ra[key] : undefined, Object.hasOwn(rb, key) ? rb[key] : undefined)) out.push(`${id}.${key}`);
	}
	return out;
}

/**
 * omp's model list may have changed (dev/spheres/design-history.md "A model list that grows" §2, §3, §9): after the first background refresh
 * (watchRefresh), or at a prompt whose count of the list differs from that of the last check (`prompt`, recount). In the
 * queue: one settle pass over the settings in force (`check`); when it would write, the same replace and undo as a
 * touch, with the allow and deny in force, and one warning line with the keys whose value changed. No model switch:
 * the rule does not read the list. A broken tree, a tree whose start has not set the role resolution, or an aborted
 * `signal` (the main session shut down while the job waited in the queue) does nothing; so does a `prompt` check
 * when a check since it was queued has read the same count. A check or a replacement that fails breaks the tree, as at
 * the start. Never rejects.
 */
export function grown(t: Tree, opts: { signal?: AbortSignal; prompt?: boolean } = {}): Promise<void> {
	const { signal, prompt = false } = opts;
	return run(t, () => {
		if (signal?.aborted || t.broken || !t.roles) return;
		// In the same synchronous run as the check, so the count is that of the lists the check reads.
		const size = sizeOf(t);
		if (prompt && size === t.checkedSize) return;
		t.checkedSize = size;
		const { allow, deny } = t.state;
		const began = performance.now();
		let found: PolicyPlan;
		try {
			found = t.check(allow, deny);
		} catch (error) {
			const message = `the check after omp's model refresh failed (${error instanceof Error ? error.message : String(error)})`;
			t.onPolicy?.(undefined, "rewrite_failed");
			quiet(() => t.trace("grow", { error: message }));
			return;
		}
		const checkMs = Math.round(performance.now() - began);
		const trigger = prompt ? "prompt" : "refresh";
		if (!found.writes.length) {
			quiet(() => t.trace("grow", { trigger, size, replaced: false, changed: [], checkMs }));
			return;
		}
		const held = t.written();
		const plan = replaceOrBreak(t, allow, deny);
		if (typeof plan === "string") {
			if (!t.broken) t.onPolicy?.(undefined, "rewrite_failed");
			quiet(() => t.trace("grow", { error: plan, checkMs }));
			return;
		}
		adopt(t, plan);
		// Never empty: the replace settles where a pass writes nothing, and the check over the values in force did write.
		const changed = changedKeys(held, t.written());
		quiet(() => mainEntry(t)?.notify(`simul-spheres: omp's model list changed after the start; the block rewrote ${changed.join(", ")} (see /why)`, "warning"));
		quiet(() => t.trace("grow", { trigger, size, replaced: true, changed, checkMs, replaceMs: Math.round(performance.now() - began) - checkMs }));
	}).catch(() => {});
}

/**
 * `before_agent_start` (dev/spheres/design-history.md "A model list that grows" §9): a later refresh of omp's list (`/login`, the picker's
 * refresh, a changed models.yml) shows as a changed count. With a model policy, one job in the queue, before the
 * correction of this prompt (which waits for it): the count of the list against that of the last check; different,
 * the check of `grown`; the same, no pass. The count is read in the queue, so it belongs to the lists the check reads.
 * A refresh that changes models and keeps their number is not seen.
 */
export function recount(t: Tree): void {
	// grown itself does nothing for a broken tree or before the start.
	if (t.modelPolicy) void grown(t, { prompt: true });
}

/**
 * Arms the plan of a grown list (dev/spheres/design-history.md "A model list that grows" §2). `wait` is omp's
 * `awaitInitialBackgroundRefresh`: it resolves when the first background refresh has ended, also one that had not
 * started when it was called, and on abort. The caller does not await it, so no start waits for discovery. `signal` is
 * aborted at the main session's shutdown; the caller makes it before it awaits the start, so a shutdown during the start
 * counts too. An aborted signal plans nothing, also when the job already waits in the queue.
 */
export function watchRefresh(t: Tree, wait: (signal: AbortSignal) => Promise<void>, signal: AbortSignal): void {
	wait(signal)
		.then(() => grown(t, { signal }))
		.catch(() => {});
}

/**
 * `/new`: dev/spheres/design-history.md §6. The tree goes back to the start allow and deny, unless another
 * session still uses it: a live child, or another main session of an ACP host.
 */
export function reset(t: Tree): Promise<void> {
	return run(t, async () => {
		const start = t.state.start;
		// R6: a child that outlives /new would get the start allowances back, and another main session would
		// lose the denies its folder added when it joined. Keep the tree narrow then.
		const sessions = [...t.sessions.values()];
		const shared = sessions.filter(e => e.main).length > 1;
		const live = sessions.filter(e => shared || !e.main).map(e => e.id);
		if (live.length || t.pending.size) {
			t.trace("reset", { kept: live.length ? `sessions still live: ${live.join(", ")}` : "a model switch has not settled" });
			return;
		}
		const plan = replaceOrBreak(t, start.allow, start.deny);
		if (typeof plan === "string") {
			t.broken ??= plan;
			t.trace("reset", { error: plan });
			return;
		}
		t.state = startState(start.allow, start.deny);
		adopt(t, plan);
		t.broken = null;
		t.onPolicy?.([]);
		await Promise.all([...t.sessions.values()].map(entry => entry.filterTools?.()));
		t.trace("reset", {});
	});
}
