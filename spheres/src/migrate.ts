import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { canonicalPath } from "./anchors.ts";
import { layoutJson, numericValue, parseWriterJson } from "./json-text.ts";
import { folderPath, isMap, array, listName, NAME_RE, pointer, type FileReason, type Raw, type Problem, type SpheresFile, readSpheresFile, spheresFileFrom } from "./spheres-file.ts";
import { createJsonAtomic, linkTarget, withLock } from "./write.ts";

export interface MigrationChange { code: string; from: string; to: string | null }
export interface Source { path: string; text: string | Uint8Array }
export type Conversion = { file: Raw; report: MigrationChange[] } | { file: null; problems: Problem[] };
export type Migration = { effect: "existing" | "memory" | "written" | "none" | "refused"; file: SpheresFile; report: MigrationChange[]; warnings: string[]; conflict_paths?: string[] };

export function legacySphereSources(env = process.env, home = os.homedir()): string[] {
	const config = env.XDG_CONFIG_HOME || path.join(home, ".config");
	// The two v1 locations, in provenance order.
	return [path.join(config, "simul", "areas.json"), path.join(config, "agent-areas", "areas.json")];
}

/** Convert a v1 file without changing the source. Pointers on the left describe the v1 keys. */
export function convertLegacy(text: string, home: string, forWrite = false): Conversion {
	let raw: unknown;
	const refuse = (code: string, at = ""): Conversion => ({ file: null, problems: [{ code, at }] });
	try { raw = forWrite ? parseWriterJson(text) : JSON.parse(text); } catch { return refuse("invalid_json"); }
	const { duplicates } = layoutJson(text, true);
	if (duplicates.length) return { file: null, problems: duplicates.map(({ where, key }) => ({ code: "duplicate_json_key", at: `${where}/${pointer(key)}` })) };
	if (!isMap(raw) || numericValue(raw.version) !== 1) return refuse("wrong_version", "/version");
	if (!Array.isArray(raw.areas)) return refuse("invalid_areas", "/areas");
	for (const key of ["spheres", "placements", "lists"]) if (Object.hasOwn(raw, key)) return refuse("v2_key_present", `/${key}`);
	const { areas, restricted, deny, ...rest } = raw;
	const spheres: Raw[] = [];
	const lists: Record<string, Raw> = Object.create(null);
	const file: Raw = { ...rest, version: 2, spheres };
	const report: MigrationChange[] = [];
	const note = (code: string, from: string, to: string | null = null) => report.push({ code, from, to });
	note("version_changed", "/version", "/version");
	note("key_renamed", "/areas", "/spheres");
	const restrictedDefs = isMap(restricted) ? Object.entries(restricted) : [];
	const denyDefs = isMap(deny) ? Object.entries(deny) : [];
	const reserved = new Set([...restrictedDefs, ...denyDefs].map(([name]) => name));
	const generated = (base: string, suffix: string) => {
		for (let n = 1; ; n++) {
			const end = ` (${suffix}${n === 1 ? "" : ` ${n}`})`;
			const name = Array.from(base).slice(0, 64 - end.length).join("") + end;
			if (!reserved.has(name)) { reserved.add(name); return name; }
		}
	};
	const converted = (kind: "restricted" | "deny", defs: [string, unknown][]) => {
		const refs = new Map<string, string>();
		for (const [name, def] of defs) {
			const src = `/${kind}/${pointer(name)}`;
			if (!listName(name) || !isMap(def)) { note(!listName(name) ? "invalid_list_name" : "invalid_list", src); continue; }
			const dest = Object.hasOwn(lists, name) ? generated(name, "deny") : name;
			const loc = `/lists/${pointer(dest)}`;
			const items: string[] = [];
			lists[dest] = { restricted: kind === "restricted", items };
			refs.set(name, dest);
			note(dest === name ? "list_converted" : "list_renamed", src, loc);
			for (const key of kind === "restricted" ? ["models"] : ["models", "disabledProviders"]) {
				if (def[key] !== undefined && !Array.isArray(def[key])) note("invalid_list_item", `${src}/${key}`);
				for (const [i, p] of array(def[key]).entries()) {
					const from = `${src}/${key}/${i}`;
					if (typeof p !== "string" || !p) { note("invalid_list_item", from); continue; }
					note("item_converted", from, `${loc}/items/${items.length}`);
					items.push(key === "models" ? `model:${p}` : `provider:${p.replace(/[\\*]/g, "\\$&")}`);
				}
			}
			for (const key of Object.keys(def)) if (key !== "models" && !(kind === "deny" && key === "disabledProviders")) note("obsolete_list_key", `${src}/${pointer(key)}`);
		}
		return refs;
	};
	const allows = converted("restricted", restrictedDefs);
	const denies = converted("deny", denyDefs);
	if (restricted !== undefined && !isMap(restricted)) note("invalid_list", "/restricted");
	if (deny !== undefined && !isMap(deny)) note("invalid_list", "/deny");
	const seen = new Set<string>();
	for (const [i, entry] of areas.entries()) {
		const from = `/areas/${i}`;
		if (!isMap(entry) || typeof entry.name !== "string" || !NAME_RE.test(entry.name)) { note("invalid_sphere_name", `${from}/name`); continue; }
		const { name, paths, projects_folder, allow, deny, remove, auto_adds: _adds, also_use: _also, ...extra } = entry;
		if (seen.has(name)) { note("duplicate_sphere_name", `${from}/name`); continue; }
		seen.add(name);
		for (const key of ["auto_adds", "also_use"]) if (Object.hasOwn(entry, key)) note("v1_key_dropped", `${from}/${key}`);
		const to = `/spheres/${spheres.length}`;
		const sphere: Raw = { name, ...extra, projects_folder: null };
		spheres.push(sphere);
		if (projects_folder !== undefined) note(projects_folder === false ? "projects_folder_disabled" : "obsolete_projects_folder", `${from}/projects_folder`, projects_folder === false ? `${to}/projects_folder` : null);
		const adds: Raw[] = [];
		if (paths !== undefined && !Array.isArray(paths)) note("invalid_path", `${from}/paths`);
		for (const [n, original] of array(paths).entries()) {
			const at = `${from}/paths/${n}`;
			const p = original === "~" ? "~/" : original;
			if (!folderPath(p, home)) { note("invalid_path", at); continue; }
			const primary = projects_folder !== false && sphere.projects_folder === null;
			const dest = primary ? `${to}/projects_folder` : `${to}/auto_adds/${adds.length}/value`;
			if (original === "~") note("path_spelling_changed", at, dest);
			if (primary) sphere.projects_folder = p;
			else adds.push({ kind: "folder", value: p });
			note(primary ? "path_became_projects_folder" : "path_became_auto_add", at, dest);
		}
		if (adds.length) sphere.auto_adds = adds;
		const refs = (key: "allow" | "deny", source: unknown, names: Map<string, string>) => {
			const out: string[] = [];
			if (source !== undefined && !Array.isArray(source)) note("unknown_list", `${from}/${key}`);
			for (const [i, n] of array(source).entries()) {
				const old = `${from}/${key}/${i}`;
				const mapped = typeof n === "string" ? names.get(n) : undefined;
				if (!mapped) { note("unknown_list", old); continue; }
				if (n !== mapped) note("reference_renamed", old, `${to}/${key}/${out.length}`);
				out.push(mapped);
			}
			return out;
		};
		const a = refs("allow", allow, allows), d = refs("deny", deny, denies);
		if (a.length) sphere.allow = a;
		if (remove !== undefined && !Array.isArray(remove)) note("invalid_remove_item", `${from}/remove`);
		const items = array(remove).flatMap((value, i) => {
			if (typeof value === "string" && /^(skill|mcp|agent|extension-module):.+$/s.test(value)) return [{ value: value.replace(/^extension-module:/, "extension:"), i }];
			note("invalid_remove_item", `${from}/remove/${i}`);
			return [];
		});
		if (items.length) {
			const nameOfList = generated(name, "remove");
			const loc = `/lists/${pointer(nameOfList)}`;
			note("remove_became_deny", `${from}/remove`, `${to}/deny/${d.length}`);
			lists[nameOfList] = { restricted: false, items: items.map(({ value, i }, n) => {
				note("item_converted", `${from}/remove/${i}`, `${loc}/items/${n}`);
				return value;
			}) };
			note("deny_survives_env_drop", `${from}/remove`, loc);
			d.push(nameOfList);
		}
		if (d.length) sphere.deny = d;
	}
	if (Object.keys(lists).length) file.lists = lists;
	return { file, report };
}

export const sha256 = (text: string | Uint8Array) => createHash("sha256").update(text).digest("hex");
const bytes = (source: Source) => typeof source.text === "string" ? Buffer.from(source.text) : Buffer.from(source.text.buffer, source.text.byteOffset, source.text.byteLength);

export function chooseLegacy(sources: Source[]): Source | string[] | null {
	const [first, ...others] = sources;
	if (!first) return null;
	if (others.some(src => src.path !== first.path && !bytes(src).equals(bytes(first)))) return sources.map(s => s.path);
	return first;
}
export function recordMigration(file: Raw, source: Source, at: number): Raw {
	const editors = isMap(file.editors) ? file.editors : {};
	const simul = isMap(editors.simul) ? editors.simul : {};
	return { ...file, editors: { ...editors, simul: { ...simul, migrated_from: { path: source.path, sha256: sha256(source.text), at } } } };
}
function migrationHash(file: SpheresFile): { path: string; digest: string; changed: boolean } | null {
	if (!file.present || !isMap(file.raw.editors) || !isMap(file.raw.editors.simul)) return null;
	const recorded = file.raw.editors.simul.migrated_from;
	if (!isMap(recorded) || typeof recorded.path !== "string" || typeof recorded.sha256 !== "string") return null;
	let raw: Buffer;
	try { raw = fs.readFileSync(recorded.path); }
	catch { return null; }
	const digest = sha256(raw);
	return { path: recorded.path, digest, changed: digest !== recorded.sha256 };
}

const seenDivergence = new Map<string, string>();
const missing = (file: SpheresFile) => !file.present && file.reason === "no file";
function existing(file: SpheresFile): Migration {
	const change = migrationHash(file);
	const warnings: string[] = [];
	if (change && !change.changed) seenDivergence.delete(change.path);
	else if (change && seenDivergence.get(change.path) !== change.digest) {
		seenDivergence.set(change.path, change.digest);
		warnings.push(`legacy_changed: ${change.path} changed after migration; using the spheres file`);
	}
	return { effect: "existing", file, report: [], warnings };
}
function sourcesAt(paths: readonly string[]): Source[] {
	const sources: Source[] = [];
	for (const file of paths) {
		let real: string;
		try { real = fs.realpathSync(file); }
		catch (e) { if ((e as NodeJS.ErrnoException).code === "ENOENT") continue; throw e; }
		if (!sources.some(s => s.path === real)) sources.push({ path: real, text: fs.readFileSync(real) });
	}
	return sources;
}
function refusal(reason: FileReason, message: string, problems: Problem[] = [{ code: reason, at: "" }]): Migration {
	return { effect: "refused", file: { present: false, reason, problems }, warnings: [message], report: [] };
}
function resolveSource(src: Source | string[] | null, empty: SpheresFile, home: string, options: {
	write?: (raw: Raw) => Migration | undefined; at?: number; preview?: boolean;
} = {}): Migration {
	const { write, at = Math.floor(Date.now() / 1000), preview } = options;
	if (!src) return { effect: "none", file: empty, report: [], warnings: [] };
	if (Array.isArray(src)) return { ...refusal("v1_conflict", `v1 spheres sources differ: ${src.join(" and ")}`), conflict_paths: src };
	const converted = convertLegacy(bytes(src).toString("utf8"), home, Boolean(write || preview));
	if (!converted.file) return refusal("migration_refused", `${src.path}: ${converted.problems.map(p => `${p.code}${p.at ? ` at ${p.at}` : ""}`).join("; ")}`, converted.problems);
	const file = write ? recordMigration(converted.file, src, at) : converted.file;
	const raced = write?.(file);
	if (raced) return raced;
	const parsed = write ? JSON.parse(JSON.stringify(file)) : file;
	return { effect: write ? "written" : "memory", file: spheresFileFrom(parsed, home), report: converted.report, warnings: [] };
}

/** Read only. Recheck the destination after conversion so a concurrent migration wins. */
export function readSpherePolicy(file: string, paths: readonly string[], home: string, readSources = sourcesAt): Migration {
	return readPolicy(file, paths, home, readSources, false);
}

/** Convert v1 in memory for a writer preview, without taking locks or creating v2. */
export function previewSpherePolicy(file: string, paths: readonly string[], home: string): Migration {
	return readPolicy(file, paths, home, sourcesAt, true);
}

function readPolicy(file: string, paths: readonly string[], home: string, readSources: typeof sourcesAt, preview: boolean): Migration {
	const before = readSpheresFile(file, home);
	if (!missing(before)) return existing(before);
	let result: Migration;
	try { result = resolveSource(chooseLegacy(readSources(paths)), before, home, { preview }); }
	catch (e) { result = refusal("unreadable", String(e)); }
	const after = readSpheresFile(file, home);
	return missing(after) ? result : existing(after);
}

/** Creators lock the real v1 source first, then the destination. The v1 bytes never change here. */
export function migrateSpheresFile(file: string, paths: readonly string[], home: string, at?: number): Migration {
	const before = readSpheresFile(file, home);
	if (!missing(before)) return existing(before);
	let source: Source | string[] | null;
	try { source = chooseLegacy(sourcesAt(paths)); }
	catch (e) { return refusal("unreadable", String(e)); }
	if (!source || Array.isArray(source)) {
		const after = readSpheresFile(file, home);
		return missing(after) ? resolveSource(source, before, home) : existing(after);
	}
	const target = canonicalPath(linkTarget(file));
	return withLock(`${source.path}.lock`, () => withLock(`${target}.lock`, () => {
		if (canonicalPath(linkTarget(file)) !== target)
			return refusal("migration_refused", "the spheres file target changed while taking the locks");
		const after = readSpheresFile(target, home);
		if (!missing(after)) return existing(after);
		let locked: Source | string[] | null;
		try { locked = chooseLegacy(sourcesAt(paths)); }
		catch (e) { return refusal("unreadable", String(e)); }
		if (locked && !Array.isArray(locked) && locked.path !== source.path) return refusal("migration_refused", "the v1 source changed while taking the lock");
		return resolveSource(locked, after, home, { at, write: raw => {
			if (canonicalPath(linkTarget(file)) !== target)
				return refusal("migration_refused", "the spheres file target changed before publication");
			const result = createJsonAtomic(target, raw);
			if (result === "unsupported") return refusal("migration_refused", "no_exclusive_create: the spheres file volume does not support exclusive creation", [{ code: "no_exclusive_create", at: "" }]);
			return result === "exists" ? existing(readSpheresFile(target, home)) : undefined;
		} });
	}));
}
