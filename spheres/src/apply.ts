import { POLICY_IDS, type Write } from "./plan.ts";

/** The most plans of one replacement: each pass after the first rewrites at least one more role. */
export const SETTLE_PASSES = 32;

/** The part of an omp setting handle (`lookup(id)`, config/registry.ts) that startup uses. */
export interface SettingHandle {
	readonly id: string;
	readonly segments: readonly string[];
	override(scope: unknown, value: unknown): void;
	clearOverride(scope: unknown): void;
	/** Hold the default as a soft runtime override (an rpc/acp protocol default, config/registry.ts pinDefault). */
	pinDefault(scope: unknown): void;
}

/** The part of omp's `Settings` that startup uses. */
export interface SettingsScope {
	/** Own layers of this instance; `overrides` is the runtime-override layer (config/settings.ts overlayLayers). */
	overlayLayers(): { overrides: Record<string, unknown> };
	/** Whether a runtime override that is not a soft-pinned default sets the setting (config/settings.ts). */
	hasRuntimeOverride(setting: never): boolean;
}

interface Captured {
	handle: SettingHandle;
	/** Whether the runtime layer held a value before the write, that value, and whether it was a soft-pinned default. */
	had: boolean;
	value: unknown;
	soft: boolean;
}

function getByPath(obj: unknown, segments: readonly string[]): unknown {
	let cur = obj;
	for (const s of segments) {
		if (typeof cur !== "object" || cur === null) return undefined;
		cur = (cur as Record<string, unknown>)[s];
	}
	return cur;
}

/**
 * Runtime overrides of a fixed set of settings that can be taken back. Each setting's runtime value is
 * captured when the set is made, before any write; `undo` restores that value, puts back a soft-pinned
 * default, or clears the override when there was none, last write first.
 *
 * Startup keeps two sets: the attach set (the settings the attach plan writes) and the policy set
 * (all of POLICY_IDS, also those the first plan does not write). Only the policy set is replaced.
 */
export class Overrides {
	#captured = new Map<string, Captured>();
	/**
	 * The settings that hold a write of ours or whose restore failed, in first-write order: the value written, and the `before` of the
	 * first write since the last restore (dev/spheres/design-history.md "See the policy" §2). A record; no decision reads `before`.
	 */
	#current = new Map<string, Write>();

	constructor(
		private readonly settings: SettingsScope,
		private readonly lookup: (id: string) => SettingHandle | undefined,
		ids: readonly string[],
	) {
		const layer = settings.overlayLayers().overrides;
		for (const id of ids) {
			const handle = lookup(id);
			if (!handle) throw new Error(`simul-spheres: omp has no setting ${id}`);
			const value = getByPath(layer, handle.segments);
			const had = value !== undefined;
			const soft = had && !settings.hasRuntimeOverride(handle as never);
			this.#captured.set(id, { handle, had, value: structuredClone(value), soft });
		}
	}

	/** Write one override of a captured setting. */
	write(w: Write): void {
		const c = this.#captured.get(w.id);
		if (!c) throw new Error(`simul-spheres: ${w.id} was not captured before the writes`);
		const held = this.#current.get(w.id);
		this.#current.set(w.id, { id: w.id, value: w.value, before: held ? held.before : w.before });
		c.handle.override(this.settings, w.value);
	}

	get written(): string[] {
		return [...this.#current.keys()];
	}

	/** The writes in force, in first-write order, each with its `before`. */
	get current(): Write[] {
		return [...this.#current.values()].map(w => ({ ...w }));
	}

	/**
	 * Take back every write, last first. Tries all, then throws the first error. A setting whose restore failed
	 * stays recorded, so a later undo tries it again.
	 */
	undo(): void {
		let first: unknown;
		for (const id of [...this.#current.keys()].reverse()) {
			const c = this.#captured.get(id)!;
			try {
				if (c.soft) {
					c.handle.clearOverride(this.settings);
					c.handle.pinDefault(this.settings);
				} else if (c.had) c.handle.override(this.settings, structuredClone(c.value));
				else c.handle.clearOverride(this.settings);
				this.#current.delete(id);
			} catch (e) {
				first ??= e;
			}
		}
		if (first !== undefined) throw first;
	}

	/**
	 * Restore the captured baseline, then write the writes of `make()`. `make` runs after the restore, so it
	 * reads the baseline and plans from it; then it runs again over the written values until it writes
	 * nothing (dev/spheres/design-history.md "Restricted models" §3). All of it is synchronous. So a write of ours that the new plan
	 * does not make (a dropped allowance) cannot stay. Every restore and every write is inside the error path.
	 *
	 * On a throw: the set goes back to the baseline, every write in force before the call is written again
	 * (each is tried, in first-write order, so `disabledProviders` and its deny rules come first), and the
	 * runtime layer is read back to check them. Then a ReplaceError is thrown: `restored` says whether the
	 * policy in force before the call holds again. When it is false the caller must treat the tree as broken
	 * (brief 3B blocks every later tool call). This assumes one override of one setting is atomic.
	 */
	replace<P extends { writes: readonly Write[] }>(make: () => P): P {
		const before = this.current;
		try {
			this.undo();
			const plan = make();
			for (const w of plan.writes) this.write(w);
			// A plan made over its own writes can find more: a role that names a rewritten role (`@tiny`) now
			// resolves to another model. Plan again over the written values until a plan writes nothing. A
			// pass that wrote nothing left the values as they were, so the next would plan the same: stop.
			let last: { writes: readonly Write[] } = plan;
			for (let pass = 1; last.writes.length > 0; pass++) {
				if (pass >= SETTLE_PASSES) throw new Error(`simul-spheres: the policy did not settle in ${SETTLE_PASSES} passes`);
				last = make();
				for (const w of last.writes) this.write(w);
			}
			return plan;
		} catch (error) {
			try {
				this.undo();
			} catch {}
			for (const w of before) {
				try {
					this.write(w);
				} catch {}
			}
			// The runtime layer decides: each setting holds its earlier write, or its captured baseline.
			let restored = true;
			try {
				const layer = this.settings.overlayLayers().overrides;
				const earlier = new Map(before.map(w => [w.id, w.value]));
				for (const [id, c] of this.#captured) {
					const want = earlier.has(id) ? earlier.get(id) : c.had ? c.value : undefined;
					if (!Bun.deepEquals(getByPath(layer, c.handle.segments), want)) restored = false;
					// A new write that was refused, as was its restore, left the baseline: there is nothing to take back,
					// and a later failed replacement must not write it as an earlier policy.
					else if (!earlier.has(id) && c.soft === (c.had && !this.settings.hasRuntimeOverride(c.handle as never))) this.#current.delete(id);
				}
			} catch {
				restored = false;
			}
			throw new ReplaceError(error, restored);
		}
	}
}

/** A policy replacement failed. `restored`: the policy in force before the call holds again. */
export class ReplaceError extends Error {
	constructor(
		cause: unknown,
		readonly restored: boolean,
	) {
		super(`simul-spheres: policy replacement failed${restored ? "" : "; the earlier policy could not be restored"}: ${cause instanceof Error ? cause.message : String(cause)}`, { cause });
		this.name = "ReplaceError";
	}
}

/** The policy set: all three policy settings, captured now, also those the first plan does not write. */
export function policyOverrides(settings: SettingsScope, lookup: (id: string) => SettingHandle | undefined): Overrides {
	return new Overrides(settings, lookup, POLICY_IDS);
}
