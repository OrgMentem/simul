import { createHash, randomUUID } from "node:crypto";
import { homedir } from "node:os";
import { canonicalPath } from "./anchors.ts";
import { normalize } from "./paths.ts";
import { isDeepStrictEqual } from "node:util";
import type { Problem, Raw } from "./spheres-file.ts";

const arrays = ["also_use", "bundles", "allow", "deny", "modes"] as const;
const fields = [...arrays, "settings", "discover"] as const;
const namePattern = /^[a-z0-9][a-z0-9_-]{0,31}$/;
const map = (v: unknown): v is Raw => v !== null && typeof v === "object" && !Array.isArray(v) && !JSON.isRawJSON(v);
const strings = (v: unknown): string[] => Array.isArray(v) ? v.filter(x => typeof x === "string") : [];
// A value that reads as empty only because of its type. Publication must not write over it.
const unreadable = (row: Raw, field: string) => field !== "discover" && row[field] != null &&
	!(field === "settings" ? map(row[field]) : Array.isArray(row[field]));
// The readers' codes. A bad `modes` or `settings` value changes no access, so it blocks nothing.
const listCodes: Partial<Record<string, string>> = { also_use: "unknown_sphere", bundles: "invalid_bundle", allow: "unknown_list", deny: "unknown_list" };
export function isInheritedField(field: string) { return fields.some(key => key === field); }

function entries(raw: Raw) {
	const byName = new Map<string, Raw & { name: string }>();
	for (const row of Array.isArray(raw.spheres) ? raw.spheres : []) {
		if (map(row) && typeof row.name === "string" && namePattern.test(row.name) && !byName.has(row.name)) {
			byName.set(row.name, row as Raw & { name: string });
		}
	}
	return byName;
}

const isId = (v: unknown): v is string => typeof v === "string" && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(v);
function templateOwners(rows: ReadonlyMap<string, Raw & { name: string }>) {
	const owners = new Map<string, string | null>();
	for (const { name, template_id: id } of rows.values()) if (isId(id)) owners.set(id, owners.has(id) ? null : name);
	return owners;
}
export function sphereNamesById(raw: Raw) {
	return templateOwners(entries(raw));
}
function sameTemplate(link: Raw, owners: ReadonlyMap<string, string | null>) {
	return typeof link.sphere === "string" && isId(link.template_id) && owners.get(link.template_id) === link.sphere;
}
function sameChild(name: string, link: Raw, owners: ReadonlyMap<string, string | null>) {
	return isId(link.child_id) && owners.get(link.child_id) === name;
}

// Only New sphere and Use issue identities, as part of their approved policy
// replacement. Rebuilding the same Kit plan must use the same reservation.
function bindTemplate(raw: Raw, child: string, link: Raw & { sphere: string }, reservation?: string) {
	const rows = entries(raw), parent = rows.get(link.sphere), own = rows.get(child);
	if (!parent || !own) throw new Error(`${!parent ? link.sphere : child} is no longer a sphere`);
	if (parent === own) throw new Error(`based_on_cycle at /editors/simul/based_on/${child}`);
	const owners = templateOwners(rows), replacements = new Map<Raw, Raw>();
	const identity = (row: Raw & { name: string }, childId: boolean) => {
		if (isId(row.template_id)) {
			if (owners.get(row.template_id) !== row.name) throw new Error(`Fix the duplicate template ID for ${row.name} first`);
			return row.template_id;
		}
		// Reserve two distinct UUIDs from one immutable plan ID. Neither ID is a credential.
		const id = !reservation ? randomUUID() : childId
			? reservation.slice(0, -1) + (parseInt(reservation.slice(-1), 16) ^ 1).toString(16) : reservation;
		if (owners.has(id)) throw new Error("The sphere ID is in use; make a new plan");
		owners.set(id, row.name);
		replacements.set(row, { ...row, template_id: id });
		return id;
	};
	link.template_id = identity(parent, false);
	link.child_id = identity(own, true);
	if (replacements.size) raw = { ...raw, spheres: (raw.spheres as Raw[]).map(row => replacements.get(row) ?? row) };
	return withLinks(raw, { ...basedOn(raw), [child]: link });
}

function simulEditor(raw: Raw) {
	const editors = raw.editors;
	return map(editors) && map(editors.simul) ? editors.simul : undefined;
}

export function basedOn(raw: Raw): Raw | undefined {
	const links = simulEditor(raw)?.based_on;
	return map(links) ? links : undefined;
}

export function bundleSources(raw: Raw): Raw | undefined {
	const sources = simulEditor(raw)?.bundle_sources;
	return map(sources) ? sources : undefined;
}

export function sphereCreations(raw: Raw): Raw | undefined {
	const created = simulEditor(raw)?.sphere_creations;
	return map(created) ? created : undefined;
}

export const hasBasedOnPolicy = (raw: Raw) => basedOn(raw) !== undefined || bundleSources(raw) !== undefined;

function withSimulField(raw: Raw, field: string, value: Raw): Raw {
	const editors = map(raw.editors) ? raw.editors : {};
	return { ...raw, editors: { ...editors, simul: { ...simulEditor(raw), [field]: value } } };
}

/** Bind a creation receipt to the row's stable ID, not to its name or path. */
export function recordSphereCreations(raw: Raw, names: ReadonlySet<string>, reservation: string): Raw {
	const created = { ...sphereCreations(raw) }, owners = templateOwners(entries(raw));
	const spheres = (raw.spheres as Raw[]).map(row => {
		if (typeof row.name !== "string" || !names.has(row.name)) return row;
		let id = row.template_id;
		if (!isId(id)) {
			// Reserve a distinct UUID for each row, including the pending roots.
			const h = createHash("sha256").update(`${reservation}:${row.name}`).digest("hex");
			id = `${h.slice(0, 8)}-${h.slice(8, 12)}-8${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;
		}
		if (owners.has(id) && owners.get(id) !== row.name || Object.hasOwn(created, id))
			throw new Error("The sphere ID is in use; make a new plan");
		owners.set(id, row.name);
		created[id] = true;
		return id === row.template_id ? row : { ...row, template_id: id };
	});
	return withSimulField({ ...raw, spheres }, "sphere_creations", created);
}

function withLinks(raw: Raw, links: Raw): Raw {
	return withSimulField(raw, "based_on", links);
}

function setField(target: Raw, field: string, value: unknown) {
	if (value === undefined) delete target[field];
	else target[field] = value;
}

function bundleKeys(home: string) {
	const cache = new Map<string, string>();
	return (text: string) => {
		const saved = cache.get(text);
		if (saved !== undefined) return saved;
		const path = normalize(text, home), key = path ? canonicalPath(path) : text;
		cache.set(text, key);
		return key;
	};
}
const plainKey = (text: string) => text;

export interface BundleRole { path: string; role: "own" | "extra" }
type BundleKey = (text: string) => string;

const extraRoles = (paths: unknown): BundleRole[] => strings(paths).map(path => ({ path, role: "extra" }));
const roleEntries = (value: unknown): BundleRole[] => Array.isArray(value) ? value.filter((entry): entry is BundleRole =>
	map(entry) && typeof entry.path === "string" && (entry.role === "own" || entry.role === "extra")) : [];

function rolePaths(roles: readonly BundleRole[], key: BundleKey) {
	const paths = new Map<string, string>();
	for (const source of roles) {
		const id = key(source.path);
		if (!paths.has(id)) paths.set(id, source.path);
	}
	return paths;
}

function orderRoles(roles: BundleRole[], first: Iterable<string>, key: BundleKey) {
	const groups = new Map<string, BundleRole[]>();
	for (const id of first) if (!groups.has(id)) groups.set(id, []);
	if (!groups.size) return roles;
	const rest: BundleRole[] = [];
	for (const source of roles) (groups.get(key(source.path)) ?? rest).push(source);
	return [...Array.from(groups.values()).flat(), ...rest];
}

function bundleOverrides(roles: BundleRole[], delta: unknown, key: BundleKey) {
	if (!map(delta)) return roles;
	const removed = new Set(strings(delta.remove).map(key));
	const kept = roles.filter(source => !removed.has(key(source.path)));
	const selected = new Set(rolePaths(kept, key).keys());
	for (const path of strings(delta.add)) {
		const id = key(path);
		if (selected.has(id)) continue;
		selected.add(id);
		kept.push({ path, role: "extra" });
	}
	return orderRoles(kept, strings(delta.order).map(key), key);
}

/** A hand edit can remove or reorder paths. Keep the recorded roles that still apply. */
function restoreRoles(paths: unknown, published: unknown, key: BundleKey) {
	const desired = rolePaths(extraRoles(paths), key);
	let roles = roleEntries(published).filter(source => desired.has(key(source.path)));
	const prior = rolePaths(roles, key), overlap = [...desired.keys()].filter(id => prior.has(id));
	if (!isDeepStrictEqual(overlap, [...prior.keys()])) roles = orderRoles(roles, overlap, key);
	if (desired.size === prior.size) return roles;
	// Insert new paths without grouping repeated roles of an unchanged path.
	let pending: BundleRole[] = [];
	const insertions = new Map<string, BundleRole[]>();
	for (const [id, path] of desired) {
		if (!prior.has(id)) pending.push({ path, role: "extra" });
		else if (pending.length) { insertions.set(id, pending); pending = []; }
	}
	const next: BundleRole[] = [];
	for (const source of roles) {
		const id = key(source.path), insert = insertions.get(id);
		if (insert) { next.push(...insert); insertions.delete(id); }
		next.push(source);
	}
	next.push(...pending);
	return next;
}

function withOverrides(basis: Raw, overrides: Raw, bundleKey: BundleKey,
	bundles = rolePaths(bundleOverrides(extraRoles(basis.bundles), overrides.bundles, bundleKey), bundleKey)) {
	const out: Raw = {};
	for (const field of arrays) {
		if (field === "bundles") {
			if (bundles.size) out.bundles = [...bundles.values()];
			continue;
		}
		const base = strings(basis[field]);
		const delta = overrides[field];
		if (!base.length && !map(delta)) continue;
		const remove = new Set(map(delta) ? strings(delta.remove) : []);
		const values = new Set(base.filter(value => !remove.has(value)));
		if (map(delta)) for (const v of strings(delta.add)) values.add(v);
		if (!values.size) continue;
		const ordered: string[] = [];
		if (map(delta)) for (const v of strings(delta.order)) {
			if (values.delete(v)) ordered.push(v);
		}
		out[field] = [...ordered, ...values.values()];
	}
	const settings = { ...(map(basis.settings) ? basis.settings : {}) };
	if (map(overrides.settings)) {
		for (const key of strings(overrides.settings.remove)) delete settings[key];
		if (map(overrides.settings.set)) for (const [key, value] of Object.entries(overrides.settings.set))
			Object.defineProperty(settings, key, { value, writable: true, enumerable: true, configurable: true });
	}
	if (Object.keys(settings).length) out.settings = settings;
	const discover = Object.hasOwn(overrides, "discover") ? overrides.discover : basis.discover;
	if (discover != null) out.discover = discover;
	return out;
}

function differences(base: Raw, next: Raw, prior: Raw, basis: Raw, bundleKey: (text: string) => string): Raw {
	const out = { ...prior };
	for (const field of arrays) {
		const key = field === "bundles" ? bundleKey : plainKey;
		const original = new Map<string, string>();
		const keys = (v: unknown) => strings(v).map(text => { const k = key(text); original.set(k, text); return k; });
		const a = keys(base[field]), b = keys(next[field]);
		if (isDeepStrictEqual(a, b)) continue;
		const delta = map(prior[field]) ? prior[field] : {};
		const add = new Set(keys(delta.add)), remove = new Set(keys(delta.remove));
		const inherited = keys(basis[field]);
		for (const v of a) if (!b.includes(v)) {
			add.delete(v);
			if (inherited.includes(v)) remove.add(v);
		}
		for (const v of b) if (!a.includes(v)) {
			remove.delete(v);
			if (!inherited.includes(v)) add.add(v);
		}
		const retained = keys(delta.order).filter(v => b.includes(v));
		const available = new Set([...inherited.filter(v => !remove.has(v)), ...add]);
		const natural = [...new Set([...retained.filter(v => available.has(v)), ...available])].filter(v => b.includes(v));
		const order = isDeepStrictEqual(natural, b) ? retained : b;
		const spelled = (values: Iterable<string>) => Array.from(values, k => original.get(k)!);
		setField(out, field, add.size || remove.size || order.length ?
			{ ...(remove.size && { remove: spelled(remove) }), ...(add.size && { add: spelled(add) }), ...(order.length && { order: spelled(order) }) } : undefined);
	}
	const a = map(base.settings) ? base.settings : {}, b = map(next.settings) ? next.settings : {};
	const priorSettings = map(prior.settings) ? prior.settings : {};
	const inheritedSettings = map(basis.settings) ? basis.settings : {};
	const changes = new Map(Object.entries(map(priorSettings.set) ? priorSettings.set : {}));
	const remove = new Set(strings(priorSettings.remove));
	for (const key of new Set([...Object.keys(a), ...Object.keys(b)])) {
		if (isDeepStrictEqual(a[key], b[key]) && Object.hasOwn(a, key) === Object.hasOwn(b, key)) continue;
		if (Object.hasOwn(b, key)) {
			remove.delete(key);
			if (Object.hasOwn(inheritedSettings, key) && isDeepStrictEqual(inheritedSettings[key], b[key])) changes.delete(key);
			else changes.set(key, b[key]);
		} else {
			changes.delete(key);
			if (Object.hasOwn(inheritedSettings, key)) remove.add(key);
		}
	}
	setField(out, "settings", changes.size || remove.size ? { ...(remove.size && { remove: [...remove] }), ...(changes.size && { set: Object.fromEntries(changes) }) } : undefined);
	if (base.discover !== next.discover) setField(out, "discover", next.discover === basis.discover ? undefined : next.discover ?? null);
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
export function resolveBasedOn(raw: Raw, home = homedir()) {
	const links = basedOn(raw), states: Record<string, BasedOnState> = Object.create(null), problems: Problem[] = [];
	const bases = new Map<string, Raw>(), bundleRoles = new Map<string, BundleRole[]>();
	// A linked child's own values that the resolved row replaces: `bad` for access lists, `notes` for the rest.
	const bad: Problem[] = [], notes: Problem[] = [];
	// Linked children whose template's deny cannot be read: their own sessions miss it.
	const missed = new Set<string>();
	const published = bundleSources(raw);
	if (!Array.isArray(raw.spheres) || !Object.keys(links ?? {}).length && !Object.keys(published ?? {}).length)
		return { raw, states, problems, bases, bundleRoles, bad, notes, missed };
	const source = entries(raw), current = new Map<string, Raw>();
	const owners = templateOwners(source);
	const bundleKey = bundleKeys(home);
	const visiting = new Set<string>();
	const at = (name: string) => `/editors/simul/based_on/${name.replaceAll("~", "~0").replaceAll("/", "~1")}`;
	function inherit(row: Raw, roles: BundleRole[]) {
		const root = row.projects_folder;
		if (typeof root === "string" && (root.startsWith("/") || root.startsWith("~/")))
			roles.push({ path: `${root.replace(/\/+$/, "")}/.agents`, role: "own" });
		roles.push(...(bundleRoles.get(row.name as string) ?? extraRoles(row.bundles)));
	}
	function visit(name: string): Raw | undefined {
		if (current.has(name)) return current.get(name);
		const child = source.get(name);
		if (!child) return;
		const id = child.template_id;
		if (published && isId(id) && owners.get(id) === name && Object.hasOwn(published, id))
			bundleRoles.set(name, restoreRoles(child.bundles, published[id], bundleKey));
		const link = links && Object.hasOwn(links, name) ? links[name] : undefined;
		if (link === undefined) { current.set(name, child); return child; }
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
		const connected = link.detached !== true && sameChild(name, link, owners) && sameTemplate(link, owners);
		const base = connected ? visit(parent) : undefined;
		const roles: BundleRole[] = [];
		// Fields that the child keeps as stored, because the template's side cannot be read.
		const held = new Set<string>();
		if (base) {
			for (const field of ["allow", "deny", "modes", "settings", "bundles"]) if (unreadable(base, field)) held.add(field);
			if (unreadable(base, "also_use")) held.add("bundles");
			inherit(base, roles);
			for (const other of strings(base.also_use)) {
				const row = visit(other);
				if (!row) continue;
				if (unreadable(row, "bundles")) held.add("bundles");
				inherit(row, roles);
			}
		}
		visiting.delete(name);
		const state = connected && (states[name]?.state === "cycle" || states[parent]?.state === "cycle")
			? "cycle" : base ? "linked" : "missing";
		states[name] = { sphere: parent, state, changes: Object.keys(overrides).length };
		const result = { ...child };
		if (base && state === "linked") {
			const basis: Raw = { bundles: [...rolePaths(roles, bundleKey).values()], allow: base.allow, deny: base.deny, modes: base.modes,
				settings: base.settings, discover: base.discover };
			bases.set(name, basis);
			const selected = bundleOverrides(roles, overrides.bundles, bundleKey);
			const values = withOverrides(basis, overrides, bundleKey, rolePaths(selected, bundleKey));
			if (held.has("deny") || missed.has(parent)) missed.add(name);
			const index = (raw.spheres as unknown[]).indexOf(child);
			for (const field of fields) {
				setField(result, field, held.has(field) ? child[field] : values[field]);
				if (held.has(field) || !unreadable(child, field)) continue;
				const code = listCodes[field];
				(code ? bad : notes).push({ code: code ?? `invalid_${field}`, at: `/spheres/${index}/${field}` });
			}
			if (!held.has("bundles")) bundleRoles.set(name, selected);
		}
		current.set(name, result);
		return result;
	}
	for (const name of Object.keys(links ?? {})) visit(name);
	if (published) for (const id of Object.keys(published)) {
		const name = owners.get(id);
		if (name !== undefined && name !== null && !current.has(name)) visit(name);
	}
	return { raw: { ...raw, spheres: raw.spheres.map(row => map(row) && source.get(row.name as string) === row
		? current.get(row.name as string) ?? row : row) }, states, problems, bases, bundleRoles, bad, notes, missed };
}

export interface PrepareOptions {
	inspect?(states: Readonly<Record<string, BasedOnState>>): void;
	home?: string;
	/** The identity carried by one Edit spheres save, including when its projects folder changes. */
	rename?: readonly [from: string, to: string];
	/** A setup draft explicitly attached this new child, even if its name had an orphan entry. */
	createLink?: string;
}

// Only bundles have an order that a sphere's choice decides. A list that the
// person turns back on goes to the end of the row; the link keeps its place.
function sameChoice(field: string, row: unknown, link: unknown) {
	return field === "allow" || field === "deny" || field === "modes" || field === "also_use"
		? isDeepStrictEqual(new Set(strings(row)), new Set(strings(link))) : isDeepStrictEqual(row, link);
}

// Keep an explicit edit to the child when its template disappears in the same
// save. Unedited fields keep the policy the child actually had before the save.
function freezeChild(row: Raw, shown: Raw, effective: Raw) {
	const frozen = { ...row };
	for (const field of fields) {
		// Freezing can neither keep the value and the template's policy, nor drop the value.
		if (unreadable(row, field) && listCodes[field]) throw new Error(`Fix ${field} of ${row.name} first`);
		if (!unreadable(row, field) && isDeepStrictEqual(row[field], shown[field])) setField(frozen, field, effective[field]);
	}
	return frozen;
}

/** Validate a draft and publish the materialized graph in the same file replacement. */
export function prepareBasedOn(before: Raw | null, raw: Raw, input: "stored" | "effective" | "published" = "stored", options: PrepareOptions = {}): Raw {
	const priorLinks = before && basedOn(before), links = basedOn(raw);
	const sources = bundleSources(raw);
	if ((!links && !priorLinks && !sources) || !Array.isArray(raw.spheres)) return raw;
	// Journal entries already carry the approved materialized fields. Replaying
	// an inverse must not freeze the policy it is undoing over those fields.
	const home = options.home ?? homedir(), bundleKey = bundleKeys(home);
	const previous = before && input !== "published" ? resolveBasedOn(before, home) : null;
	// An effective draft never held a child's own unreadable list, so writing it would drop the value.
	if (input === "effective" && previous?.bad.length) throw new Error(previous.bad.map(p => `${p.code} at ${p.at}`).join("; "));
	const priorRows = previous && entries(previous.raw), stored = previous && before && entries(before);
	const nextLinks = Object.assign(Object.create(null), links);
	const chosen = entries(raw), replacements = new Map<Raw, Raw>();
	const owners = templateOwners(chosen), priorOwners = stored && templateOwners(stored);
	const [from, to] = options.rename ?? [];
	const nextSources: Raw = { ...sources };
	let freezing = false;
	function freeze(name: string, was: string, row: Raw, shown: Raw, baseline: Raw) {
		const result = freezeChild(row, shown, baseline), id = row.template_id;
		if (isId(id) && owners.get(id) === name) {
			setField(nextSources, id, previous?.bundleRoles.get(was));
			freezing = true;
		}
		return result;
	}
	for (const [name, row] of chosen) {
		let was = name === to && from !== undefined ? from : name;
		const link = nextLinks[name];
		// A text editor can change the child's name, folder and policy in one save.
		// An ID must identify exactly one row on both sides of that save.
		if (!options.rename && priorOwners && isId(row.template_id) && owners.get(row.template_id) === name)
			was = priorOwners.get(row.template_id) ?? was;
		const prior = priorLinks && Object.hasOwn(priorLinks, was) ? priorLinks[was] : undefined;
		const baseline = priorRows?.get(was), old = stored?.get(was);
		if (stored && !old && prior !== undefined && options.createLink !== name && isDeepStrictEqual(link, prior)) {
			delete nextLinks[name];
			continue;
		}
		if (!baseline || !old || !map(prior)) continue;
		// Recreating the child is not a deletion of its template. Never freeze the old child's policy onto the new row.
		if (isId(prior.child_id) && prior.child_id !== row.template_id) continue;
		const shown = input === "effective" ? baseline : old;
		if (link === undefined) {
			replacements.set(row, freeze(name, was, row, shown, baseline));
		} else if (map(link) && typeof link.sphere === "string" && (link.sphere === prior.sphere ||
			link.template_id === prior.template_id && previous?.states[was]?.state === "linked" && sameTemplate(link, owners))) {
			const previousState = previous?.states[was]?.state;
			const materialize = !sameTemplate(link, owners) && (previousState === "linked" ||
				previousState === "missing" && chosen.has(link.sphere) && prior.detached !== true && link.detached !== true);
			if (materialize) {
				if (previousState === "linked") {
					const frozen = freeze(name, was, row, shown, baseline);
					if (Array.isArray(frozen.also_use)) frozen.also_use = frozen.also_use.filter(name => chosen.has(name));
					replacements.set(row, frozen);
				}
				nextLinks[name] = { ...link, detached: true };
			} else if (input !== "published" && link.template_id === prior.template_id && link.detached !== true &&
				prior.detached !== true && validOverrides(link.overrides)) {
				// Do not turn stale fields from a stored row into local exceptions.
				const basis = previous!.bases.get(was);
				if (!basis) continue;
				const previousOverrides = map(prior.overrides) ? prior.overrides : {};
				const derived = differences(shown, row, previousOverrides, basis, bundleKey);
				const overrides = map(link.overrides) ? { ...link.overrides } : {};
				for (const field of fields) {
					if (isDeepStrictEqual(previousOverrides[field], overrides[field])) setField(overrides, field, derived[field]);
					else if (!isDeepStrictEqual(shown[field], row[field]) && !isDeepStrictEqual(derived[field], overrides[field]) &&
						!sameChoice(field, withOverrides(basis, derived, bundleKey)[field], withOverrides(basis, overrides, bundleKey)[field]))
						throw new Error(`Conflicting edits to ${name}.${field} and its template exception`);
				}
				nextLinks[name] = { ...link };
				setField(nextLinks[name], "overrides", Object.keys(overrides).length ? overrides : undefined);
			}
		}
	}
	if (replacements.size) raw = { ...raw, spheres: (raw.spheres as Raw[]).map(row => replacements.get(row) ?? row) };
	// A journal patch already contains individual link additions and removals.
	if (input !== "published") for (const name of Object.keys(nextLinks)) if (!chosen.has(name)) delete nextLinks[name];
	if (links || Object.keys(nextLinks).length) raw = withLinks(raw, nextLinks);
	if (freezing) raw = withSimulField(raw, "bundle_sources", nextSources);
	const resolved = resolveBasedOn(raw, home);
	if (resolved.problems.length) throw new Error(resolved.problems.map(p => `${p.code} at ${p.at}`).join("; "));
	options.inspect?.(resolved.states);
	// The resolved rows replace a linked child's unreadable values. Write them back as stored.
	const entered = entries(raw), linked = basedOn(raw);
	const written = (resolved.raw.spheres as unknown[]).map(value => {
		if (!map(value) || typeof value.name !== "string" || !linked || !Object.hasOwn(linked, value.name)) return value;
		const own = entered.get(value.name);
		const was = value.name === to && from !== undefined ? from : value.name;
		const kept = input === "effective" ? stored?.get(was) : own;
		if (!own || !kept) return value;
		const row = { ...value };
		for (const field of fields) if (unreadable(kept, field) &&
			// An effective draft that changed the field is the person's repair.
			(input !== "effective" || isDeepStrictEqual(own[field], priorRows?.get(was)?.[field]))) row[field] = kept[field];
		return row;
	});
	const published: Raw = {};
	for (const [name, roles] of resolved.bundleRoles) {
		const id = chosen.get(name)?.template_id;
		if (isId(id) && owners.get(id) === name && roles.some(entry => entry.role === "own")) published[id] = roles;
	}
	const result = { ...resolved.raw, spheres: written };
	return sources || freezing || Object.keys(published).length
		? withSimulField(result, "bundle_sources", published) : result;
}

export interface Adjustment { inherited: Raw; overrides?: Raw }

export class MissingTemplate extends Error {
	constructor(readonly sphere: string) { super(`${sphere} is no longer a sphere`); }
}

export class ClaimedSphereName extends Error {
	constructor(readonly sphere: string) { super(`${sphere} is a sphere already`); }
}

/** Stage a new sphere or replace the proposed exceptions without writing the real file. */
export function stageBasedOn(raw: Raw, sphere: Raw & { name: string }, parent: string | null, adjusted?: Raw, review?: Adjustment, reservation?: string, home = homedir()): Raw {
	const resolved = resolveBasedOn(raw, home);
	if (resolved.problems.length) throw new Error("Fix the based on links in the spheres file first");
	const parents = entries(resolved.raw);
	if (parents.has(sphere.name)) throw new ClaimedSphereName(sphere.name);
	if (parent !== null && !parents.has(parent)) throw new MissingTemplate(parent);
	const draft = { ...raw, spheres: [...(raw.spheres as unknown[]), { ...sphere }] };
	const node = draft.spheres.at(-1) as Raw;
	if (parent === null) {
		if (adjusted) for (const field of fields) setField(node, field, adjusted[field]);
		const links = basedOn(raw);
		return links && Object.hasOwn(links, sphere.name) ? breakBasedOn(draft, sphere.name) : draft;
	}
	const link: Raw & { sphere: string } = { sphere: parent };
	const candidate = bindTemplate(draft, sphere.name, link, reservation);
	if (!adjusted) return candidate;
	// Only changes to the effective row in this Adjust become new exceptions.
	// Reuse prior exceptions even if the current template no longer needs them.
	const current = resolveBasedOn(candidate, home).bases.get(sphere.name)!;
	const inherited = review?.inherited ?? current;
	const prior = review?.overrides ?? {};
	const key = bundleKeys(home);
	const overrides = differences(withOverrides(inherited, prior, key), adjusted, prior, inherited, key);
	if (review && map(overrides.bundles) && strings(overrides.bundles.remove).length) {
		const shown = new Set(strings(inherited.bundles).map(key)), live = new Set(strings(current.bundles).map(key));
		if (strings(overrides.bundles.remove).some(path => shown.has(key(path)) && !live.has(key(path))) && [...live].some(path => !shown.has(path)))
			throw new Error("The template's bundle paths changed. Choose the template and adjust again");
	}
	if (Object.keys(overrides).length) link.overrides = overrides;
	return candidate;
}

export function breakBasedOn(raw: Raw, name: string): Raw {
	const links = basedOn(raw);
	if (!links || !Object.hasOwn(links, name)) throw new Error(`${name} has no based on link`);
	const next = { ...links };
	delete next[name];
	return withLinks(raw, next);
}

/**
 * Reattach a detached link on purpose. The child adopts the template's policy;
 * its effect on every sphere based on the child is the plan's to show.
 */
export function relinkBasedOn(raw: Raw, name: string, template: string, reservation?: string): Raw {
	const links = basedOn(raw);
	const link = links && Object.hasOwn(links, name) ? links[name] : undefined;
	if (!map(link)) throw new Error(`${name} has no based on link`);
	const owners = templateOwners(entries(raw)), same = sameChild(name, link, owners);
	if (link.detached !== true && same && sameTemplate(link, owners))
		throw new Error(`${name} already has a live template`);
	const next = { ...link, sphere: template };
	if (!same) delete (next as Raw).overrides;
	delete (next as Raw).detached;
	return bindTemplate(raw, name, next, reservation);
}

/** What `editors.simul` keys by a sphere's name beside `based_on`, moved to its new name as Edit spheres does: the
 * refused skills keep their place (a row that the new name had goes), adopted bundles and the pattern note follow. */
export function renameEditorKeys(editor: unknown, from: string, to: string) {
	if (!map(editor)) return;
	const denies = editor.source_skill_denies;
	if (map(denies)) for (const [id, rows] of Object.entries(denies)) if (map(rows))
		denies[id] = Object.fromEntries(Object.entries(rows).filter(([key]) => key !== to).map(([key, row]) => [key === from ? to : key, row]));
	for (const bundle of Object.values(map(editor.adopted_bundles) ? editor.adopted_bundles : {}))
		if (map(bundle) && bundle.sphere === from) bundle.sphere = to;
	const kept = `pattern-kept:${from}`;
	if (Object.hasOwn(editor, kept)) { editor[`pattern-kept:${to}`] = editor[kept]; delete editor[kept]; }
}

export function renameBasedOn(raw: Raw, from: string, to: string) {
	const links = basedOn(raw);
	if (!links) return;
	if (Object.hasOwn(links, from)) {
		links[to] = links[from];
		delete links[from];
	}
	const id = entries(raw).get(to)?.template_id;
	for (const link of Object.values(links)) {
		if (!map(link)) continue;
		if (link.sphere === from && isId(id) && link.template_id === id && link.detached !== true) link.sphere = to;
		const delta = map(link.overrides) && link.overrides.also_use;
		if (map(delta)) for (const key of ["add", "remove", "order"]) {
			const refs = delta[key];
			if (Array.isArray(refs) && refs.includes(from)) delta[key] = refs.map(ref => ref === from ? to : ref);
		}
	}
}
