import { isDeepStrictEqual } from "node:util";
import type { Problem, Raw } from "./spheres-file.ts";

const arrays = ["also_use", "bundles", "allow", "deny", "modes"] as const;
const fields = [...arrays, "settings", "discover"] as const;
const namePattern = /^[a-z0-9][a-z0-9_-]{0,31}$/;
const map = (v: unknown): v is Raw => v !== null && typeof v === "object" && !Array.isArray(v) && !JSON.isRawJSON(v);
const strings = (v: unknown): string[] => Array.isArray(v) ? v.filter(x => typeof x === "string") : [];
const entries = (raw: Raw) => new Map((Array.isArray(raw.spheres) ? raw.spheres : [])
	.filter((s): s is Raw & { name: string } => map(s) && typeof s.name === "string").map(s => [s.name, s]));

export function basedOn(raw: Raw): Raw | undefined {
	const editors = raw.editors;
	if (!map(editors) || !map(editors.simul)) return;
	return map(editors.simul.based_on) ? editors.simul.based_on : undefined;
}

function withLinks(raw: Raw, links: Raw): Raw {
	const editors = map(raw.editors) ? raw.editors : {};
	return { ...raw, editors: { ...editors, simul: { ...(map(editors.simul) ? editors.simul : {}), based_on: links } } };
}

function setField(target: Raw, field: string, value: unknown) {
	if (value === undefined) delete target[field];
	else target[field] = value;
}

function inherited(parent: Raw, overrides: Raw): Raw {
	const out: Raw = {};
	for (const field of arrays) {
		const base = field === "also_use" ? [parent.name as string, ...strings(parent[field])] : strings(parent[field]);
		const delta = overrides[field];
		const remove = map(delta) ? new Set(strings(delta.remove)) : new Set<string>();
		const values = [...new Set([...base.filter(v => !remove.has(v)), ...(map(delta) ? strings(delta.add) : [])])];
		if (map(delta) && Array.isArray(delta.order)) {
			const ordered = strings(delta.order).filter(v => values.includes(v));
			if (ordered.length) out[field] = [...new Set([...ordered, ...values])];
		}
		if (values.length && !out[field]) out[field] = values;
	}
	const settings = { ...(map(parent.settings) ? parent.settings : {}) };
	if (map(overrides.settings)) {
		for (const key of strings(overrides.settings.remove)) delete settings[key];
		if (map(overrides.settings.set)) for (const [key, value] of Object.entries(overrides.settings.set))
			Object.defineProperty(settings, key, { value, writable: true, enumerable: true, configurable: true });
	}
	if (Object.keys(settings).length) out.settings = settings;
	const discover = Object.hasOwn(overrides, "discover") ? overrides.discover : parent.discover;
	if (discover != null) out.discover = discover;
	return out;
}

function differences(base: Raw, next: Raw, prior: Raw): Raw {
	const out = { ...prior };
	for (const field of arrays) {
		const a = strings(base[field]), b = strings(next[field]);
		if (isDeepStrictEqual(a, b)) continue;
		const delta = map(prior[field]) ? prior[field] : {};
		const add = new Set(strings(delta.add)), remove = new Set(strings(delta.remove));
		for (const v of a) if (!b.includes(v) && !add.delete(v)) remove.add(v);
		for (const v of b) if (!a.includes(v) && !remove.delete(v)) add.add(v);
		const kept = a.filter(v => b.includes(v)), natural = [...kept, ...b.filter(v => !kept.includes(v))];
		const order = !isDeepStrictEqual(natural, b) ? b : strings(delta.order).filter(v => b.includes(v));
		setField(out, field, add.size || remove.size || order.length ?
			{ ...(remove.size && { remove: [...remove] }), ...(add.size && { add: [...add] }), ...(order.length && { order }) } : undefined);
	}
	const a = map(base.settings) ? base.settings : {}, b = map(next.settings) ? next.settings : {};
	const priorSettings = map(prior.settings) ? prior.settings : {};
	const changes = new Map(Object.entries(map(priorSettings.set) ? priorSettings.set : {}));
	const remove = new Set(strings(priorSettings.remove));
	for (const key of new Set([...Object.keys(a), ...Object.keys(b)])) {
		if (isDeepStrictEqual(a[key], b[key]) && Object.hasOwn(a, key) === Object.hasOwn(b, key)) continue;
		if (Object.hasOwn(b, key)) { remove.delete(key); changes.set(key, b[key]); }
		else if (!changes.delete(key)) remove.add(key);
	}
	setField(out, "settings", changes.size || remove.size ? { ...(remove.size && { remove: [...remove] }), ...(changes.size && { set: Object.fromEntries(changes) }) } : undefined);
	if (base.discover !== next.discover) out.discover = next.discover ?? null;
	return out;
}

function validOverrides(raw: unknown): boolean {
	if (raw === undefined) return true;
	if (!map(raw)) return false;
	const names = (value: unknown) => value === undefined || Array.isArray(value) && value.every(v => typeof v === "string" && v !== "");
	for (const field of arrays) {
		const value = raw[field];
		if (value !== undefined && (!map(value) || !names(value.add) || !names(value.remove) || !names(value.order))) return false;
	}
	const settings = raw.settings;
	return (settings === undefined || map(settings) && (settings.set === undefined || map(settings.set)) && names(settings.remove)) &&
		(raw.discover == null || ["none", "git", "folders"].includes(raw.discover as string));
}

export interface BasedOnState { sphere: string; state: "linked" | "missing" | "cycle"; changes: number }

/** Shared by startup, CLI, and validation before publishing a policy (including Sync). */
export function resolveBasedOn(raw: Raw): { raw: Raw; states: Record<string, BasedOnState>; problems: Problem[] } {
	const links = basedOn(raw), states: Record<string, BasedOnState> = Object.create(null), problems: Problem[] = [];
	if (!links || !Object.keys(links).length) return { raw, states, problems };
	const source = entries(raw), current = new Map<string, Raw>();
	const visiting = new Set<string>();
	const at = (name: string) => `/editors/simul/based_on/${name.replaceAll("~", "~0").replaceAll("/", "~1")}`;
	function visit(name: string): Raw | undefined {
		if (current.has(name)) return current.get(name);
		const child = source.get(name);
		if (!child) return;
		const link = Object.hasOwn(links!, name) ? links![name] : undefined;
		if (link === undefined) return child;
		if (!map(link) || typeof link.sphere !== "string" || !namePattern.test(link.sphere) ||
			!validOverrides(link.overrides)) {
			problems.push({ code: "invalid_based_on", at: at(name) });
			return child;
		}
		const overrides = map(link.overrides) ? link.overrides : {}, parent = link.sphere;
		if (visiting.has(name)) {
			problems.push({ code: "based_on_cycle", at: at(name) });
			states[name] = { sphere: parent, state: "cycle", changes: Object.keys(overrides).length };
			return child;
		}
		visiting.add(name);
		const base = link.detached === true ? undefined : visit(parent);
		visiting.delete(name);
		const state = states[parent]?.state === "cycle" && link.detached !== true ? "cycle" : base ? "linked" : "missing";
		states[name] = { sphere: parent, state, changes: Object.keys(overrides).length };
		const result = { ...child };
		if (state === "linked") {
			const values = inherited(base!, overrides);
			for (const field of fields) setField(result, field, values[field]);
		} else if (state === "missing") {
			const also = strings(child.also_use);
			if (!source.has(parent) || link.detached === true) {
				setField(result, "also_use", also.filter(n => n !== parent && source.has(n)));
				if (also.includes(parent) && typeof link.last_bundle === "string")
					result.bundles = [...new Set([...strings(child.bundles), link.last_bundle])];
			}
		}
		current.set(name, result);
		return result;
	}
	for (const name of Object.keys(links)) visit(name);
	return { raw: { ...raw, spheres: (raw.spheres as unknown[]).map(row => map(row) && typeof row.name === "string" ? current.get(row.name) ?? row : row) }, states, problems };
}

/** Validate a draft and publish the materialized graph in the same file replacement. */
export function prepareBasedOn(before: Raw | null, raw: Raw): Raw {
	const priorLinks = before && basedOn(before), links = basedOn(raw);
	if (!links && !priorLinks) return raw;
	const previous = before && resolveBasedOn(before);
	const priorRows = previous && entries(previous.raw), stored = before && entries(before);
	const nextLinks = Object.assign(Object.create(null), links);
	raw = { ...raw, spheres: (raw.spheres as unknown[]).map(row =>
		map(row) && typeof row.name === "string" && priorLinks && Object.hasOwn(priorLinks, row.name) ? { ...row } : row) };
	const chosen = entries(raw);
	let proposed: Map<string, Raw & { name: string }> | undefined;
	for (const [name, row] of chosen) {
		const link = nextLinks[name], prior = priorLinks && Object.hasOwn(priorLinks, name) ? priorLinks[name] : undefined;
		const baseline = priorRows?.get(name), old = stored?.get(name);
		if (!baseline || !old || !map(prior)) continue;
		if (link === undefined) {
			// A clean break keeps the last effective policy, not stale stored fields.
			for (const field of fields) if (isDeepStrictEqual(row[field], old[field])) setField(row, field, baseline[field]);
		} else if (map(link) && typeof link.sphere === "string" && link.sphere === prior.sphere) {
			if (!chosen.has(link.sphere) && previous?.states[name]?.state === "linked") {
				for (const field of fields) setField(row, field, baseline[field]);
				setField(row, "also_use", strings(baseline.also_use).filter(n => chosen.has(n)));
				const parent = priorRows?.get(link.sphere);
				if (strings(baseline.also_use).includes(link.sphere) && typeof parent?.projects_folder === "string")
					row.bundles = [...new Set([...strings(row.bundles), `${parent.projects_folder.replace(/\/$/, "")}/.agents`])];
				nextLinks[name] = { ...link, detached: true };
			} else if (link.detached !== true && prior.detached !== true && isDeepStrictEqual(link.overrides, prior.overrides)) {
				// Compare changes to the stored fields, not to a fresher parent. A stale
				// snapshot must not turn an unrelated local change into an inherited removal.
				const resolved = (proposed ??= entries(resolveBasedOn(raw).raw)).get(name)!;
				const edited = { ...old };
				for (const field of fields) if (!isDeepStrictEqual(row[field], resolved[field])) setField(edited, field, row[field]);
				const overrides = differences(old, edited, map(prior.overrides) ? prior.overrides : {});
				nextLinks[name] = { ...link };
				setField(nextLinks[name], "overrides", Object.keys(overrides).length ? overrides : undefined);
			}
		}
	}
	for (const name of Object.keys(nextLinks)) if (!chosen.has(name)) delete nextLinks[name];
	const resolved = resolveBasedOn(links || Object.keys(nextLinks).length ? withLinks(raw, nextLinks) : raw);
	if (resolved.problems.length) throw new Error(resolved.problems.map(p => `${p.code} at ${p.at}`).join("; "));
	for (const [name, state] of Object.entries(resolved.states)) if (state.state === "linked") {
		const parent = chosen.get(state.sphere)!;
		const bundle = typeof parent.projects_folder === "string" ? `${parent.projects_folder.replace(/\/$/, "")}/.agents` : undefined;
		const link = nextLinks[name] = { ...(nextLinks[name] as Raw) };
		setField(link, "last_bundle", bundle);
	}
	return resolved.raw;
}

/** Stage a new sphere or replace the proposed exceptions without writing the real file. */
export function stageBasedOn(raw: Raw, sphere: Raw & { name: string }, parent: string | null, adjusted?: Raw, adjustmentBase?: Raw): Raw {
	const resolved = resolveBasedOn(raw);
	if (resolved.problems.length) throw new Error("Fix the based on links in the spheres file first");
	const parents = entries(resolved.raw);
	if (parents.has(sphere.name)) throw new Error(`${sphere.name} is a sphere already`);
	const source = parent === null ? undefined : parents.get(parent);
	if (parent !== null && !source) throw new Error(`${parent} is no longer a sphere`);
	const basis = source ? inherited(source, {}) : {};
	const node: Raw = { ...sphere, ...basis };
	if (adjusted) for (const field of fields) setField(node, field, adjusted[field]);
	const draft = { ...raw, spheres: [...(raw.spheres as unknown[]), node] };
	if (parent === null) return draft;
	const overrides = adjusted ? differences(adjustmentBase ?? basis, node, {}) : {};
	return withLinks(draft, { ...basedOn(raw), [sphere.name]: { sphere: parent, ...(Object.keys(overrides).length && { overrides }) } });
}

export function breakBasedOn(raw: Raw, name: string): Raw {
	const links = basedOn(raw);
	if (!links || !Object.hasOwn(links, name)) throw new Error(`${name} has no based on link`);
	const next = { ...links };
	delete next[name];
	return withLinks(raw, next);
}

export function renameBasedOn(raw: Raw, from: string, to: string) {
	const links = basedOn(raw);
	if (!links) return;
	if (Object.hasOwn(links, from)) {
		links[to] = links[from];
		delete links[from];
	}
	for (const link of Object.values(links)) {
		if (!map(link)) continue;
		if (link.sphere === from && link.detached !== true) link.sphere = to;
		const delta = map(link.overrides) && link.overrides.also_use;
		if (map(delta)) for (const key of ["add", "remove", "order"]) {
			const refs = delta[key];
			if (Array.isArray(refs) && refs.includes(from)) delta[key] = refs.map(ref => ref === from ? to : ref);
		}
	}
}
