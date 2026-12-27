import * as fs from "node:fs";
import * as path from "node:path";
import { activePolicyFile, files, isUnder, normalize } from "./paths.ts";
import { resolveBasedOn, type BasedOnState, type BundleRole } from "./based-on.ts";
import { canonicalPath } from "./anchors.ts";

export type Raw = Record<string, unknown>;
export type ItemKind = "model" | "provider" | "tool" | "skill" | "rule" | "mcp" | "agent" | "extension";
export interface Problem { code: string; at: string }
/** `project`: the project entry's folder, or ANY_PROJECT when the reader cannot tell which entries it lost. */
export interface Issue extends Problem { sphere?: string; list?: string; project?: string }
export const ANY_PROJECT = "*";
export interface AutoAdd { kind: "folder" | "remote" | "marker"; value: string }
export interface Sphere {
	name: string;
	projects_folder: string | null;
	auto_adds: AutoAdd[];
	modes: string[];
	also_use: string[];
	bundles: string[];
	bundleRoles?: readonly BundleRole[];
	allow: string[];
	deny: string[];
	settings: Raw;
	from: "seed" | "pattern" | null;
}
export interface SphereList { restricted: boolean; items: string[] }
export interface MarkerRoots { copy: string; kit: string }
/** A project adds denies and startup bundles, never allowances or settings. */
export interface ProjectPolicy { deny: string[]; bundles?: string[] }
export interface Parsed {
	owner: "tools" | "hand";
	spheres: Sphere[];
	placements: Record<string, string | null>;
	projects: Record<string, ProjectPolicy>;
	/** Original order for canonicalisation, only when normalising merged two project keys. */
	projectRows?: [string, ProjectPolicy][];
	lists: Record<string, SphereList>;
	movingKit?: { id: string; markers?: MarkerRoots };
}
export type FileReason = "unreadable" | "invalid_file" | "wrong_version";
/** A problem in words for a person, with the wording of Edit spheres. */
export function problemText({ code, at }: Problem): string {
	if (code === "unreadable") return "Kit cannot read the spheres file";
	if (code === "invalid_file") return "Fix the spheres file: it is not valid JSON, or it has no spheres list";
	if (code === "wrong_version") return "Fix the spheres file: its version is not 2";
	const what = code === "based_on_cycle" ? "Sphere links form a cycle at"
		: code === "invalid_based_on" ? "A sphere link is not valid at" : "The spheres file has an invalid value at";
	return `${what} ${at}`;
}
export type SpheresFile =
	| (Parsed & { present: true; raw: Raw; links: Record<string, BasedOnState>; problems: Problem[]; issues: Issue[] })
	| { present: false; reason: FileReason | "no file"; problems: Problem[] };

const LIST_KEYS = [["auto_adds", "invalid_auto_add"], ["bundles", "invalid_bundle"],
	["also_use", "unknown_sphere"], ["allow", "unknown_list"], ["deny", "unknown_list"]] as const;

export const NAME_RE = /^[a-z0-9][a-z0-9_-]{0,31}$/;
export const isMap = (v: unknown): v is Raw => typeof v === "object" && v !== null && !Array.isArray(v) && !JSON.isRawJSON(v);
export const array = (v: unknown): unknown[] => Array.isArray(v) ? v : [];
export const names = (v: unknown): string[] => [...new Set(array(v).filter((x): x is string => typeof x === "string" && x !== ""))];
export const pointer = (part: string) => part.replaceAll("~", "~0").replaceAll("/", "~1");
export const listName = (name: string) => name.length > 0 && Array.from(name).length <= 64;
export const itemKind = (kind: string): kind is ItemKind => ["model", "provider", "tool", "skill", "rule", "mcp", "agent", "extension"].includes(kind);
export const startOnly = (kind: ItemKind) => kind === "skill" || kind === "rule" || kind === "mcp" || kind === "agent" || kind === "extension";
export function splitItem(text: string): [ItemKind, string] | null {
	const i = text.indexOf(":");
	const kind = text.slice(0, i);
	return i > 0 && i < text.length - 1 && itemKind(kind) ? [kind, text.slice(i + 1)] : null;
}
export const folderPath = (value: unknown, home: string) => value === "~" ? null : normalize(value, home);

export const KIT_ITEMS = ["skills", "rules", "agents", "commands", "prompts", "mcp.json", ".mcp.json", "mcp.jsonc", ".mcp.jsonc"] as const;
export const kitItemName = (name: string) => (KIT_ITEMS as readonly string[]).includes(name) || /^[^./\\][^/\\]*\.[jt]s$/.test(name);
export interface RetainedImports { paths: (string | [string, "file" | "dir"])[]; packages: [string, string][]; unchecked: string[] }
export interface AdoptedBundle { source: string; attachmentBase?: string; entries: string[]; sphere?: string; keepSource?: true; sourceModules?: string[]; sourceEntries?: string[]; imports?: RetainedImports }
export interface KitFolder { path: string; bundles: Record<string, AdoptedBundle> }

function isRetainedImports(data: unknown): data is RetainedImports {
	const name = (v: unknown) => typeof v === "string" && v.length > 0 && !v.includes("\0");
	return isMap(data) && Array.isArray(data.paths) && data.paths.every(entry => name(entry)
		|| Array.isArray(entry) && entry.length === 2 && name(entry[0]) && (entry[1] === "file" || entry[1] === "dir"))
		&& Array.isArray(data.unchecked) && data.unchecked.every(name)
		&& Array.isArray(data.packages) && data.packages.every(pair => Array.isArray(pair) && pair.length === 2 && pair.every(name));
}

/** omp uses the attachment's basename when it gives a colliding skill a name. */
export function kitAttachmentPath(folder: string, name: string, source: string) {
	const base = path.basename(source);
	return base === name ? path.join(folder, "bundles", name) : path.join(folder, "bundles", ".attach", name, base);
}

/** These records belong to Simul. Other editors keep their own keys. */
export function kitFolderOf(file: SpheresFile, home: string): KitFolder | undefined {
	if (!file.present) return;
	const editor = isMap(file.raw.editors) && file.raw.editors.simul;
	if (!isMap(editor)) return;
	const folder = folderPath(editor.kit_folder, home);
	if (!folder) return;
	const bundles: KitFolder["bundles"] = Object.create(null);
	if (isMap(editor.adopted_bundles)) for (const [name, record] of Object.entries(editor.adopted_bundles)) {
		if (!NAME_RE.test(name) || !isMap(record)) continue;
		const source = folderPath(record.source, home);
		// Entries are the top-level names that moved: Kit items, and the files and
		// folders their providers import.
		const entries = record.entries;
		if (!source || !Array.isArray(entries) || !entries.length
			|| entries.some(entry => typeof entry !== "string" || entry === "" || entry === "." || entry === ".." || /[/\\\0]/.test(entry))) continue;
		if (record.sphere !== undefined && typeof record.sphere !== "string") continue;
		// The source names the owner, also through a link: a reused name does not make that sphere the owner of the
		// old bundle. A record that no sphere owns now stays one, because its content is in the Kit folder.
		const ownedBy = (is: (own: string) => boolean) => file.spheres.find(s => s.projects_folder && is(path.join(s.projects_folder, ".agents")));
		let owner: Sphere | undefined;
		if (record.sphere !== undefined) {
			owner = ownedBy(own => own === source);
			if (!owner) { const real = canonicalPath(source); owner = ownedBy(own => canonicalPath(own) === real); }
		}
		const modules = Array.isArray(record.source_modules) ? record.source_modules : [];
		if (modules.some(file => typeof file !== "string" || file.split("/").some(part => part === "" || part === "." || part === ".." || part.includes("\\") || part.includes("\0")))) continue;
		const retained = record.source_entries ?? [];
		if (!Array.isArray(retained) || retained.some(entry => typeof entry !== "string" || !(KIT_ITEMS as readonly string[]).includes(entry) || entries.includes(entry))) continue;
		const base = record.attachment_base;
		if (base !== undefined && (typeof base !== "string" || !base || base === "." || base === ".." || /[/\\\0]/.test(base))) continue;
		const imports = record.source_imports;
		if (imports !== undefined && !isRetainedImports(imports)) continue;
		bundles[name] = { source, ...(typeof base === "string" && { attachmentBase: base }), entries: [...new Set(entries as string[])], ...(owner && { sphere: owner.name }),
			...(record.keep_source === true || retained.length > 0 ? { keepSource: true, ...(modules.length && { sourceModules: modules as string[] }),
				...(imports && { imports }), ...(retained.length && { sourceEntries: [...new Set(retained as string[])] }) } : {}) };
	}
	return { path: folder, bundles };
}

function autoAdd(entry: unknown, home: string): AutoAdd | null {
	if (!isMap(entry) || typeof entry.value !== "string" || !entry.value) return null;
	const { kind, value } = entry;
	if (kind === "folder") {
		const p = folderPath(value, home);
		return p === null ? null : { kind, value: p };
	}
	if (kind === "remote") {
		const slash = value.indexOf("/");
		if (slash <= 0 || slash === value.length - 1 || /[\s@:\\]/.test(value.slice(0, slash)) || value.includes("//")) return null;
		return { kind, value: value.slice(0, slash).toLowerCase() + value.slice(slash) };
	}
	if (kind !== "marker") return null;
	if (value.startsWith("kata:")) return value.length > 5 ? { kind, value } : null;
	if (value.startsWith("/") || value.startsWith("~/") || value.includes("\0")) return null;
	let depth = 0;
	for (const part of value.split("/")) {
		if (part === "..") { if (--depth < 0) return null; }
		else if (part !== "" && part !== ".") depth++;
	}
	return depth ? { kind, value } : null;
}

function union(first: string[], next: string[]): string[] {
	if (!first.length) return next;
	if (!next.length) return first;
	const values = new Set(first);
	for (const value of next) values.add(value);
	return values.size === first.length ? first : [...values];
}

/** Both lexical and physical aliases keep the first occurrence of each list and bundle. */
export function mergeProject(prior: ProjectPolicy | undefined, entry: ProjectPolicy): ProjectPolicy {
	if (!prior) return entry;
	const merged: ProjectPolicy = { deny: union(prior.deny, entry.deny) };
	if (prior.bundles && entry.bundles) merged.bundles = union(prior.bundles, entry.bundles);
	else if (prior.bundles || entry.bundles) merged.bundles = prior.bundles ?? entry.bundles;
	return merged;
}

export function unavailable(reason: FileReason, at = ""): SpheresFile {
	return { present: false, reason, problems: [{ code: reason, at }] };
}
export function spheresFileFrom(raw: unknown, home: string): SpheresFile {
	if (!isMap(raw)) return unavailable("invalid_file");
	if (raw.version !== 2) return unavailable("wrong_version", "/version");
	if (!Array.isArray(raw.spheres)) return unavailable("invalid_file", "/spheres");
	const resolved = resolveBasedOn(raw, home);
	const effective = resolved.raw;
	const problems: Problem[] = resolved.problems;
	const issues: Issue[] = [];
	const report = (code: string, at: string, source?: { sphere: string } | { list: string } | { project: string }) => {
		problems.push({ code, at });
		if (source) issues.push({ code, at, ...source });
	};
	for (const { code, at } of resolved.bad) {
		const [, , index, field] = at.split("/");
		const name = (raw.spheres as Raw[])[Number(index)].name as string;
		report(code, at, field === "deny" ? { sphere: name } : undefined);
	}
	// No problem of its own: the template's row already has it.
	for (const name of resolved.missed) {
		const index = (raw.spheres as unknown[]).findIndex(row => isMap(row) && row.name === name);
		issues.push({ code: "unknown_list", at: `/spheres/${index}/deny`, sphere: name });
	}
	const lists: Parsed["lists"] = Object.create(null);
	if (isMap(effective.lists)) for (const [name, def] of Object.entries(effective.lists)) {
		const at = `/lists/${pointer(name)}`;
		if (!listName(name)) { report("invalid_list_name", at); continue; }
		if (!isMap(def)) { report("invalid_list", at); continue; }
		// It reads as open, so every start reports it.
		if (def.restricted != null && typeof def.restricted !== "boolean") report("invalid_list", `${at}/restricted`, { project: ANY_PROJECT });
		const items: string[] = [];
		if (def.items !== undefined && !Array.isArray(def.items)) report("invalid_list_item", `${at}/items`, { list: name });
		for (const [i, text] of array(def.items).entries()) {
			const p = typeof text === "string" ? splitItem(text) : null;
			const loc = `${at}/items/${i}`;
			if (!p) report("invalid_list_item", loc, { list: name });
			else if (p[0] !== "skill" && startOnly(p[0]) && p[1].includes("*")) report("exact_item_wildcard", loc, { list: name });
			else items.push(text as string);
		}
		lists[name] = { restricted: def.restricted === true, items };
	}
	const seen = new Set<string>();
	const entries: [number, Raw & { name: string }][] = [];
	for (const [i, entry] of (effective.spheres as unknown[]).entries()) {
		const at = `/spheres/${i}/name`;
		if (!isMap(entry) || typeof entry.name !== "string" || !NAME_RE.test(entry.name)) report("invalid_sphere_name", at);
		else if (seen.has(entry.name)) report("duplicate_sphere_name", at);
		else { seen.add(entry.name); entries.push([i, entry as Raw & { name: string }]); }
	}
	const spheres: Sphere[] = entries.map(([index, entry]) => {
		const { name } = entry;
		const base = `/spheres/${index}`;
		const refs = (key: "also_use" | "allow" | "deny") => {
			const out = new Set<string>();
			for (const [i, v] of array(entry[key]).entries()) {
				const at = `${base}/${key}/${i}`;
				if (key === "also_use") {
					if (typeof v !== "string" || !seen.has(v)) { report("unknown_sphere", at); continue; }
				} else {
					if (typeof v !== "string" || !Object.hasOwn(lists, v)) { report("unknown_list", at, key === "deny" ? { sphere: name } : undefined); continue; }
					if (key === "allow" && !lists[v].restricted) { report("allow_open_list", at); continue; }
				}
				out.add(v as string);
			}
			return [...out];
		};
		// A writer replaces a list it cannot read: report it, so that editors make no change.
		// Null holds nothing to lose. allow and deny report it, so that both readers say what this one always said.
		for (const [key, code] of LIST_KEYS)
			if (entry[key] !== undefined && !Array.isArray(entry[key]) && (entry[key] !== null || code === "unknown_list"))
				report(code, `${base}/${key}`, key === "deny" ? { sphere: name } : undefined);
		const projects_folder = folderPath(entry.projects_folder, home);
		if (entry.projects_folder != null && projects_folder === null) report("invalid_projects_folder", `${base}/projects_folder`);
		const auto_adds = array(entry.auto_adds).flatMap((v, i) => {
			const x = autoAdd(v, home);
			if (x) return [x];
			report("invalid_auto_add", `${base}/auto_adds/${i}`);
			return [];
		});
		const bundles = array(entry.bundles).flatMap((v, i) => {
			const x = folderPath(v, home);
			if (x !== null) return [x];
			report("invalid_bundle", `${base}/bundles/${i}`);
			return [];
		});
		const bundleRoles = resolved.bundleRoles.get(name);
		return { name, projects_folder, auto_adds, modes: names(entry.modes), also_use: refs("also_use"), bundles,
			...(bundleRoles && { bundleRoles }), allow: refs("allow"), deny: refs("deny"), settings: isMap(entry.settings) ? entry.settings : {},
			from: entry.from === "seed" || entry.from === "pattern" ? entry.from : null };
	});
	const placements: Parsed["placements"] = Object.create(null);
	if (effective.placements != null && !isMap(effective.placements)) report("invalid_placement_path", "/placements");
	if (isMap(effective.placements)) for (const [key, value] of Object.entries(effective.placements)) {
		const at = `/placements/${pointer(key)}`;
		const p = folderPath(key, home);
		if (p === null) report("invalid_placement_path", at);
		else if (value !== null && (typeof value !== "string" || !seen.has(value))) report("unknown_sphere", at);
		else if (!Object.hasOwn(placements, p)) placements[p] = value as string | null;
	}
	const projects: Parsed["projects"] = Object.create(null);
	let projectRows: Parsed["projectRows"];
	const addProject = (p: string, project: ProjectPolicy) => {
		// A symlink to this folder may occur between its two spellings.
		if (projects[p]) projectRows ??= Object.entries(projects);
		projectRows?.push([p, project]);
		projects[p] = mergeProject(projects[p], project);
	};
	if (effective.projects !== undefined && !isMap(effective.projects)) report("invalid_projects", "/projects", { project: ANY_PROJECT });
	if (isMap(effective.projects)) for (const [key, entry] of Object.entries(effective.projects)) {
		const at = `/projects/${pointer(key)}`;
		const p = folderPath(key, home);
		if (p === null) { report("invalid_project_path", at); continue; }
		// A broken entry still matches its project, so a start there reports the skipped deny.
		if (!isMap(entry)) { report("invalid_project", at, { project: p }); addProject(p, { deny: [] }); continue; }
		if (entry.deny !== undefined && !Array.isArray(entry.deny)) report("unknown_list", `${at}/deny`, { project: p });
		const deny = new Set<string>();
		for (const [i, v] of array(entry.deny).entries()) {
			if (typeof v !== "string" || !Object.hasOwn(lists, v)) { report("unknown_list", `${at}/deny/${i}`, { project: p }); continue; }
			deny.add(v);
		}
		const project: ProjectPolicy = { deny: [...deny] };
		if (entry.bundles !== undefined && !Array.isArray(entry.bundles)) report("invalid_bundle", `${at}/bundles`);
		if (Array.isArray(entry.bundles) && entry.bundles.length) {
			const bundles = new Set<string>();
			for (const [i, value] of array(entry.bundles).entries()) {
				const folder = folderPath(value, home);
				if (folder === null || folder.includes("\0")) report("invalid_bundle", `${at}/bundles/${i}`);
				else bundles.add(folder);
			}
			if (bundles.size) project.bundles = [...bundles];
		}
		addProject(p, project);
	}
	return { present: true, raw: effective, links: resolved.states, owner: effective.owner === "tools" ? "tools" : "hand", spheres, placements,
		projects, ...(projectRows && { projectRows }), lists, problems, issues };
}

/**
 * The lists a project entry denies that nothing else uses: no sphere names them, no other entry denies them, and
 * none is restricted. A change to such a list changes this project alone. `folder`: the entry's normalised key.
 */
export function projectOwnLists(file: SpheresFile, folder: string): string[] {
	if (!file.present) return [];
	return (file.projects[folder]?.deny ?? []).filter(list => !file.lists[list]?.restricted
		&& !file.spheres.some(s => s.deny.includes(list) || s.allow.includes(list))
		&& !Object.entries(file.projects).some(([dir, entry]) => dir !== folder && entry.deny.includes(list)));
}

export const projectsFolderOf = (sphere: Sphere) => sphere.projects_folder;
export function* sphereFolders(sphere: Sphere): Iterable<string> {
	if (sphere.projects_folder !== null) yield sphere.projects_folder;
	for (const a of sphere.auto_adds) if (a.kind === "folder") yield a.value;
}
/** Canonical paths on all three inputs. A project cannot attach a bundle for a whole sphere or home. */
export function projectBundleScope(policy: SpheresFile, folder: string, home: string): boolean {
	if (!policy.present || isUnder(home, folder)) return false;
	for (const sphere of policy.spheres) for (const root of sphereFolders(sphere)) if (isUnder(root, folder)) return false;
	return true;
}
export function spherePointer(file: Extract<SpheresFile, { present: true }>, name: string): string {
	return `/spheres/${array(file.raw.spheres).findIndex(x => isMap(x) && x.name === name)}`;
}
export function parseSpheresFile(text: string | null, home: string): SpheresFile {
	if (text === null) return { present: false, reason: "no file", problems: [] };
	try { return spheresFileFrom(JSON.parse(text), home); }
	catch { return unavailable("invalid_file"); }
}
/** A linked Kit policy can disappear between the native rename and link repair.
 * Only the host's configured reader uses the approved snapshot in the move fence.
 * The directory identity selects the read view; it never confirms a native move. */
function movingPolicy(file: string, home: string): SpheresFile | undefined {
	const configured = files(process.env, home);
	if (configured.spheresFile !== file) return;
	const fence = path.join(path.dirname(configured.focus), "kit-journal", ".folder-move");
	let move;
	try { move = JSON.parse(fs.readFileSync(fence, "utf8")); }
	catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return; throw error; }
	const p = move.policy;
	if (!p || p.configured !== file) return;
	const dest = fs.lstatSync(p.to, { bigint: true, throwIfNoEntry: false });
	const journal = JSON.parse(fs.readFileSync(move.file, "utf8"));
	const bridging = journal.kit_bridge && !journal.kit_bridge.done;
	if (!bridging && (journal.outcome === "refused" || journal.done.includes("spheres"))) return;
	const atDestination = dest?.isDirectory() && String(dest.dev) === p.source.dev && String(dest.ino) === p.source.ino;
	const image = atDestination ? p.after : p.before;
	if (image === undefined) return;
	const policy = spheresFileFrom(image, home);
	if (!policy.present) return policy;
	const b = journal.kit_bridge;
	let markers: MarkerRoots | undefined;
	if (bridging && b.copy) {
		const copy = path.join(b.workspace, "copy");
		const verified = (p: string, identity: { dev: string; ino: string; birth: string }) => {
			const s = fs.lstatSync(p, { bigint: true, throwIfNoEntry: false });
			return s?.isDirectory() && String(s.dev) === identity.dev && String(s.ino) === identity.ino && String(s.birthtimeNs) === identity.birth;
		};
		if (verified(copy, b.copy)) {
			// The native rename can land between reading the destination and reading
			// its Kit directory. Probe the source first, then the destination.
			const kit = !atDestination && verified(b.from, b.source) ? b.from : verified(b.to, b.source) ? b.to : undefined;
			if (kit) markers = { copy: path.join(copy, b.copyKit ?? ""), kit };
		}
	}
	return { ...policy, movingKit: { id: journal.exec_id, markers } };
}

export function readSpheresFile(file: string, home: string): SpheresFile {
	try {
		const active = activePolicyFile(file, process.env, home);
		return movingPolicy(active, home) ?? parseSpheresFile(fs.readFileSync(active, "utf8"), home);
	}
	catch (e) {
		if ((e as NodeJS.ErrnoException).code !== "ENOENT") return unavailable("unreadable");
		// A move can publish its fence and rename the tree between the two reads.
		try { return movingPolicy(activePolicyFile(file, process.env, home), home) ?? parseSpheresFile(null, home); }
		catch { return unavailable("unreadable"); }
	}
}
