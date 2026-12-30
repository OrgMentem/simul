import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { isMap, spheresFileFrom, type SphereList, type Raw } from "../../spheres-file";
import { basedOn, hasBasedOnPolicy, isInheritedField, prepareBasedOn, renameBasedOn, renameEditorKeys, resolveBasedOn, sphereCreations, sphereNamesById, type Adjustment, type BasedOnState } from "../../based-on";
import { EMPTY_SPHERES_FILE } from "../../edit";
import { itemMatches, type Item, type StartupSource } from "../../plan";
import { draftPolicy, type ListReach } from "../deny";
import { ruleOverlayProblem } from "../deny-policy";
import { applyArgs, addArgs, chez, forgetArgs, lastWrite, managed, plainEntry, recordedLastWrite, type ChezmoiConfig } from "../owners/chezmoi";
import { checkStowLinks, stowOne, type StowConfig, type StowLink } from "../owners/stow";
import type { Owner } from "../owners/index";
import { copyTree, dropAccessList, equal, evidence, exists, hash, matches, mode, nodeId, plainPath, publishText, readBytes, readText, real, refuse, renameNew, sameNode, stat, sync, tree, under, withLinkStage, type NodeEvidence } from "./disk";
import { duplicateKey } from "../../json-text";
import { checkRuleEdit, compare, document, get, parseKitJson, patch, sphereRow, value, type Edit, type Format } from "./fields";
import { runFolderStep, sameInode, type FolderStep } from "./folder-steps";
import type { DisposalEntry } from "./disposal";
import { diskSkills, fingerprint } from "../source-files";
import type { SourceDraft } from "../source-plan";
import { runSecretStep, type SecretStep } from "../secret-steps";
import type { SecretDraft } from "../secrets";

export interface Access { path: string; use: "item" | "link" | "policy" | "learned" | "create" | "projects-folder"; owner: Owner }
export type StartupFilters = { disabled: readonly string[]; ignoredSkills: readonly string[]; disabledAgents: readonly string[] };
export interface SourceScope { sphere?: string; project?: string; git?: "with" | "without"; unchecked?: true }
export interface SourceChange extends StartupSource, SourceScope { added: boolean }
export interface SourceOrder extends SourceScope { setting: StartupSource["setting"]; before: string[]; after: string[]; forecast?: true }
export interface RuntimeScope {
	allow: string[]; deny: string[]; lists: Record<string, SphereList>; startup?: StartupFilters;
	sources?: StartupSource[];
}
export interface PatternChange { sphere: string; list: string; member: string; mode: "allow" | "deny" | "restricted"; added: boolean }
/** One sphere's reach in a spheres file Restore preview (slice 15). */
export interface SphereReach { projects_folder?: string; bundles: string[]; allow: string[]; deny: string[] }
export interface Plan { version: 1; id: string; op: string; access: Access[]; steps: Step[]; warnings: string[]; before: unknown; after: unknown; reach?: ListReach;
	source?: SourceDraft;
	secret?: SecretDraft;
	folderRefs?: Record<string, string[]>;
	refreshRename?: { after: number; through: number };
	/** An edit that renames the item: where it is and what it is called after the change. */
	renamed?: { path: string; name: string };
	kitFolder?: { path: string; source?: string; portable?: string; convert?: boolean; missing?: string[]; consent?: boolean;
		/** An adoption: the entries that move, the files that stay and why, the kinds Kit's check cannot read. */
		moves?: string[]; stays?: { path: string; why: string }[]; unchecked?: string[]; alsoUse?: boolean;
		identity?: Pick<NodeEvidence, "dev" | "ino" | "birth"> };
	shelfRelocation?: { from: string; to: string; nodes: { path: string; item: NodeEvidence; copy?: NodeEvidence }[] };
	selection?: { kind: string; path: string; name: string }[]; destination?: string;
	/** The write adds a project deny (`forward`), or its Undo does (`inverse`): the host needs project-deny-v1 for it. */
	projectDeny?: { forward: boolean; inverse: boolean };
	lostReach?: string[]; shadowing?: string[];
	/** A move or a delete: the spheres that lose named items, with how many, for the draft and the Undo line. */
	loses?: { sphere: string; items: number }[];
	/** A change whose gesture names its result (`DIRECT_OPS`): what it does beyond that. Empty: Kit applies at once. */
	surprises?: string[];
	restore?: { commit: string; spheres: { name: string; before?: SphereReach; after?: SphereReach }[] };
	proposal?: { sphere: Raw; link?: BasedOnState; adjustment?: Adjustment; own: boolean; ownerWarnings: string[]; seeded?: string[]; policyChanges?: ListReach["policyChanges"];
		scope?: RuntimeScope; gains?: string[]; reviewPatterns?: PatternChange[]; patternChanges?: PatternChange[];
		gitScope?: RuntimeScope; gitGains?: string[]; gitReviewPatterns?: PatternChange[];
		sourceChanges?: SourceChange[];
		sourceOrders?: SourceOrder[];
		summary?: { skills: number; mcp: string[]; tokens: number; project?: string; attached?: boolean; deny?: string[]; unknown?: boolean; also?: string[]; active?: (readonly [string, string])[]; checked?: boolean; unchecked?: string };
		estimate?: { skills: number; mcp: string[]; tokens: number };
		gitEstimate?: { skills: number; mcp: string[]; tokens: number };
		gitDifference?: { withGit: string[]; withoutGit: string[]; patterns: PatternChange[] } };
	changes?: { project: string; estimate?: true; items: { kind: string; name: string; path: string; before: string; after: string; shadowedBy?: string;
		/** The names omp loads the item under, before and after, when the change renames it (a namespace such as `b/docs`). */
		loadedBefore?: string; loadedAfter?: string }[] }[] }
interface Deploy { config: ChezmoiConfig; target: string; source: string; before: string; expected?: string }
export interface PolicyGuard { kind: "list" | "bundle" | "kit"; key: string; before: string; after: string; item?: Item; touchesReferences?: boolean; locals?: string[]; sphereIds?: Record<string, string> }

/** A name still selects a row in an older file. Where the row has an ID, a new sphere cannot take its place. */
export function policySphereIds(data: Raw, edits: Edit[]) {
	const names = new Set(edits.flatMap(e => typeof e.keys[1] === "object" ? [e.keys[1].sphere] : []));
	if (!names.size) return;
	let ids: Record<string, string> | undefined;
	for (const [id, name] of sphereNamesById(data)) if (name && names.has(name)) (ids ??= {})[name] = id;
	return ids;
}

/** Project entries in key order: a folder move re-adds the keys it moves, which changes the file's own order. */
export function sortedProjects(projects: unknown) {
	return isMap(projects) ? Object.fromEntries(Object.entries(projects).sort(([a], [b]) => a.localeCompare(b))) : projects;
}

function kitFootprint({ spheres, placements, lists, owner, editors, projects }: Raw) {
	return JSON.stringify([spheres, placements, lists, owner, editors, ...(projects !== undefined ? [sortedProjects(projects)] : [])]);
}

export function policyFootprint(data: Raw, guard: Omit<PolicyGuard, "before" | "after">) {
	const { kind, key, item, touchesReferences } = guard;
	const home = os.homedir(), file = spheresFileFrom(JSON.parse(JSON.stringify(data)), home);
	if (!file.present) refuse("The policy is not a version 2 spheres file");
	if (kind === "kit") return kitFootprint(file.raw);
	const parsed = draftPolicy(file, home);
	if (!parsed.present) refuse("The policy is not a version 2 spheres file");
	const links = basedOn(data);
	const identities = new Map<string, string>();
	const locals = guard.locals?.map(name => {
		const link = links?.[name];
		if (!isMap(link)) return null;
		const overrides = isMap(link.overrides) ? link.overrides : {};
		const live = parsed.links[name]?.state === "linked" && typeof link.template_id === "string" && typeof link.sphere === "string";
		if (live) identities.set(link.sphere as string, `#${link.template_id}`);
		return [live ? `#${link.template_id}` : link.sphere, link.template_id, link.child_id, parsed.links[name]?.state, link.detached, ...(kind === "bundle" ? ["bundles"] : ["allow", "deny"]).flatMap(field => {
			const delta = overrides[field];
			return ["add", "remove"].map(keyName => isMap(delta) && Array.isArray(delta[keyName]) && delta[keyName].includes(key));
		})];
	});
	if (kind === "bundle") {
		const names = parsed.spheres.filter(sphere => sphere.bundles.includes(key)).map(sphere => identities.get(sphere.name) ?? sphere.name).sort();
		return JSON.stringify(locals ? [names, locals] : names);
	}
	const list = parsed.lists[key];
	const relevant = new Set([key]);
	if (item) for (const [name, list] of Object.entries(parsed.lists))
		if (list.items.some(text => itemMatches(text, item))) relevant.add(name);
	const listState = [...relevant].sort().map(name => [name, parsed.lists[name]?.restricted ?? null]);
	const global = listState.some(([, restricted]) => restricted === true);
	const refs = parsed.spheres.flatMap(({ name, allow, deny, settings }) => {
		const allowed = allow.filter(n => relevant.has(n)), denied = deny.filter(n => relevant.has(n));
		return global || allowed.length || denied.length ? [[identities.get(name) ?? name, allowed, denied, item?.kind === "rule" &&
			Array.isArray(settings.disabledExtensions) && settings.disabledExtensions.includes(`rule:${item.id}`)]] : [];
	});
	const projectRefs = Object.entries(parsed.projects).flatMap(([folder, { deny }]) => {
		const denied = deny.filter(n => relevant.has(n));
		return global || denied.length ? [[folder, denied]] : [];
	}).sort((a, b) => String(a[0]).localeCompare(String(b[0])));
	return JSON.stringify([listState, refs.sort((a, b) => String(a[0]).localeCompare(String(b[0]))), touchesReferences ? list?.items : undefined,
		...(locals ? [locals] : []), ...(projectRefs.length ? [{ projects: projectRefs }] : [])]);
}

/** The adoption key stays fixed. Edit spheres renames references, not the bundle source. */
function renamedAdoptionUndo(step: Extract<Step, { type: "patch" }>, data: Raw) {
	const guard = step.policyGuard;
	if (guard?.kind !== "kit") return step;
	const record = step.edits.find(e => e.keys[2] === "adopted_bundles" && !e.after.present)?.before.value;
	if (!isMap(record) || typeof record.sphere !== "string") return step;
	const parsed = spheresFileFrom(data, os.homedir());
	if (!parsed.present) return step;
	const own = parsed.spheres.filter(s => s.projects_folder && real(path.join(s.projects_folder, ".agents")) === guard.key);
	if (own.length !== 1 || own[0].name === record.sphere) return step;
	const old = record.sphere, name = own[0].name;
	const rename = (value: unknown) => value === old ? name : value;
	const savedBefore = JSON.parse(guard.before), savedAfter = JSON.parse(guard.after);
	const id = savedBefore[0].find((row: Raw) => row.name === old)?.template_id;
	if (typeof id === "string" && sphereNamesById(data).get(id) !== name) return step;
	const footprint = (parts: unknown[]) => {
		const [spheres, placements, , , editors] = parts as [Raw[], unknown, unknown, unknown, Raw | undefined];
		for (const sphere of spheres) {
			if (sphere.name === old) { sphere.name = name; delete sphere.from; }
			if (Array.isArray(sphere.also_use)) sphere.also_use = sphere.also_use.map(rename);
		}
		if (isMap(placements)) for (const key of Object.keys(placements)) placements[key] = rename(placements[key]);
		renameBasedOn({ spheres, editors }, old, name);
		const editor = editors?.simul;
		const denies = isMap(editor) && isMap(editor.source_skill_denies) ? editor.source_skill_denies : {};
		const saved = { ...denies };
		// Older renames left some choices under the old name. Follow the live file without accepting changed values.
		const live = isMap(data.editors) ? data.editors.simul : undefined;
		const kept = isMap(live) && Object.hasOwn(live, `pattern-kept:${old}`);
		renameEditorKeys(kept && isMap(editor) ? { adopted_bundles: editor.adopted_bundles, source_skill_denies: denies } : editor, old, name);
		if (isMap(live) && isMap(live.source_skill_denies)) for (const [source, rows] of Object.entries(live.source_skill_denies))
			if (isMap(rows) && Object.hasOwn(rows, old) && Object.hasOwn(saved, source)) denies[source] = saved[source];
		if (isMap(editor) && editor.last === old && isMap(live) && live.last === name) editor.last = name;
		return { editors };
	};
	const prior = footprint(savedBefore), next = footprint(savedAfter);
	const edits = step.edits.map(edit => {
		const keys = edit.keys.map(key => typeof key !== "string" && key.sphere === old ? { sphere: name } : key);
		if (keys[0] === "editors" && keys[1] === "simul" && keys[2] === "based_on" && typeof keys[3] === "string") {
			if (keys[3] === old) keys[3] = name;
			return { ...edit, keys, before: get(prior, keys), after: get(next, keys) };
		}
		const side = (v: typeof edit.before) => {
			if (v.value === record) return { ...v, value: { ...record, sphere: name } };
			if (keys.at(-1) === "also_use" && Array.isArray(v.value)) return { ...v, value: v.value.map(rename) };
			return v;
		};
		return { ...edit, keys, before: side(edit.before), after: side(edit.after) };
	});
	return { ...step, edits, policyGuard: { ...guard, before: JSON.stringify(savedBefore), after: JSON.stringify(savedAfter) } };
}
interface PatchText { digest: string; text: string }
type CreatedFolder = { path: string; created: NodeEvidence };
type Scratch = Pick<NodeEvidence, "dev" | "ino" | "birth">;
type FileWrite = { path: string; text: string; create: boolean; created?: NodeEvidence; scratch?: Scratch };
type SourceMarker = { type: "source-marker" } & FileWrite;
export type Step = FolderStep
	| ({ type: "move" } & Move)
	| ({ type: "copy"; stage: string } & Move)
	| ({ type: "publish"; stage: string; staged?: NodeEvidence } & Move)
	| ({ type: "retire"; stage: string; tomb: string; published?: NodeEvidence; disposalEntries?: DisposalEntry[] } & Move)
	| { type: "mkdir"; path: string; stage: string; created?: NodeEvidence }
	| ({ type: "rmdir" } & CreatedFolder)
	| { type: "hold-folders"; from: string; to: string; folders: CreatedFolder[] }
	| { type: "return-folder"; from: string; to: string; created: NodeEvidence }
	| { type: "patch"; path: string; format: Format; edits: Edit[]; create?: boolean; remove?: boolean; deploy?: Deploy; nextDigest?: string; policyGuard?: PolicyGuard; templateDigest?: string; sourceRollback?: Deploy; staged?: NodeEvidence; exact?: PatchText; reverseText?: PatchText; scratch?: Scratch & { digest?: string };
		/** The verified stage will not be published. Keep its evidence until the unlink is durable. */
		discarding?: true;
		/** Undo of Create has already selected the sphere-specific choices it will restore. */
		choicesRecorded?: true;
		/** The original file a staged rename must replace. A failed rename can leave no scratch file. */
		replacing?: Scratch;
		/** Identity before unlinking a file that the forward patch created. */
		removing?: Scratch;
		/** A folder move made this step unsafe to run (relocate.ts): the reason it refuses. */
		unsafe?: string }
	| ({ type: "deploy" } & Deploy)
	| { type: "backup"; source: string; target: string; item: NodeEvidence }
	| { type: "chez-add"; config: ChezmoiConfig; target: string; source: string; targetDigest: string; manifest?: string; backup?: string }
	| { type: "chez-forget"; config: ChezmoiConfig; target: string; source: string; manifest: string; targetDigest: string; backup?: string }
	| ({ type: "file" } & FileWrite)
	| SourceMarker
	| { type: "stow-check"; config: StowConfig; links: StowLink[] }
	| { type: "link"; path: string; target: string; create: boolean; stow?: StowConfig; attachment?: true; parent?: Scratch; original?: Scratch; localStage?: true; scratch?: Scratch; staged?: Scratch }
	| { type: "source-proof"; path: string; digest: string }
	| SecretStep;

function changed(...paths: string[]): never {
	refuse(`The disk does not match the operation at ${paths.join(", ")}`, "Keep the disk as it is", "Open in editor");
}

/** The item's path: `from`, or with `sibling` the name it has now beside `from` or `to`, found by its inode. */
export function located(from: string, to: string, item: NodeEvidence, sibling = true): string | null {
	if (matches(evidence(from), item)) return from;
	if (!sibling) return null;
	for (const dir of new Set([path.dirname(from), path.dirname(to)])) {
		if (!exists(dir)) continue;
		for (const name of fs.readdirSync(dir)) {
			const file = path.join(dir, name), info = stat(file);
			if (info && String(info.ino) === item.ino && matches(evidence(file), item)) return file;
		}
	}
	return null;
}
const inverseMove = (step: Move, item: NodeEvidence): Step => ({ type: "move", from: step.to, to: step.from, item });

export function stepPaths(step: Step): string[] {
	if (step.type === "stow-check") return step.links.map(link => link.path);
	if (step.type === "check-staged") return step.entries.flatMap(entry => [entry.source, entry.copy]);
	if ("from" in step) return [step.from, step.to];
	if ("source" in step) return [step.source, step.target];
	return [step.path];
}

function scratchInode(fd: number): Scratch {
	const info = fs.fstatSync(fd, { bigint: true });
	return { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
}

// A second child can start using an ID after the first child created it.
// Undo keeps that ID while restoring the first child's entry. Recovery must
// check the same set of entries before and after publication.
function ownedTemplateEdits(data: Raw, edits: Edit[], previous: Raw) {
	const linkEntry = (e: Edit) => e.keys.length === 4 && e.keys[0] === "editors" && e.keys[1] === "simul" && e.keys[2] === "based_on";
	if (!edits.some(e => linkEntry(e) || e.keys[2] === "template_id" && typeof e.before.value === "string")) return edits;
	const owners = sphereNamesById(data), links: Raw = Object.assign(Object.create(null), basedOn(data));
	let historical: Map<string, Raw> | undefined;
	edits = edits.map(e => {
		const [root, row, key, child] = e.keys;
		if (root === "spheres" && typeof row === "object" && key === "template_id" && typeof e.before.value === "string") {
			const name = owners.get(e.before.value);
			if (name === null) refuse(`The sphere ${row.sphere} no longer has a unique ID`, "Keep the disk as it is", "Open in editor");
			if (name && name !== row.sphere) return { ...e, keys: [root, { sphere: name }, key] };
		}
		if (!linkEntry(e) || typeof child !== "string") return e;
		let before = e.before, after = e.after;
		for (const side of ["before", "after"] as const) {
			const link = e[side].value;
			if (!isMap(link) || link.detached === true || typeof link.template_id !== "string" || typeof link.child_id !== "string" ||
				owners.get(link.child_id) !== child) continue;
			const parent = owners.get(link.template_id);
			if (!parent || parent === link.sphere) continue;
			const changed = value({ ...link, sphere: parent });
			if (side === "before" && compare(get(data, e.keys), changed)) before = changed;
			if (side === "after" && (historical ??= resolveBasedOn(previous).bases).has(child)) after = changed;
		}
		return before === e.before && after === e.after ? e : { ...e, before, after };
	});
	for (const e of edits) {
		const [editors, simul, field, name] = e.keys;
		if (editors !== "editors" || simul !== "simul" || field !== "based_on" || typeof name !== "string") continue;
		if (e.after.present) links[name] = e.after.value;
		else delete links[name];
	}
	return edits.filter(e => {
		const [root, row, key] = e.keys;
		return root !== "spheres" || typeof row !== "object" || key !== "template_id" || typeof e.before.value !== "string" ||
			get(data, e.keys).value !== e.before.value ||
			!Object.values(links).some(link => isMap(link) && link.sphere === row.sphere && link.template_id === e.before.value);
	});
}

function referencesTo(data: Raw, removed: Set<string>) {
	const refs = new Set<string>();
	const put = (key: string[], target: unknown) => { if (typeof target === "string" && removed.has(target)) refs.add(JSON.stringify([...key, target])); };
	if (isMap(data.placements)) for (const [folder, name] of Object.entries(data.placements)) put(["placement", folder], name);
	for (const row of Array.isArray(data.spheres) ? data.spheres : []) if (isMap(row) && typeof row.name === "string" && !removed.has(row.name))
		for (const target of Array.isArray(row.also_use) ? row.also_use : []) put(["also_use", row.name], target);
	for (const [child, link] of Object.entries(basedOn(data) ?? {})) if (!removed.has(child) && isMap(link)) {
		put(["based_on", child], link.sphere);
		const also = isMap(link.overrides) && link.overrides.also_use;
		if (isMap(also)) for (const [side, names] of Object.entries(also))
			if (Array.isArray(names)) for (const target of names) put(["also_use", child, side], target);
	}
	return refs;
}

/** Remove only the spheres the draft added. Concurrent template publication
 * may change their materialized fields but not their local fields or links. */
function ownRemovedSpheres(data: Raw, edits: Edit[], before: Raw, step: Extract<Step, { type: "patch" }>) {
	const file = step.path;
	const removed = new Set(edits.flatMap(e => e.sphere && e.before.present && !e.after.present ? [e.sphere] : []));
	if (!removed.size) return edits;
	const known = referencesTo(before, removed);
	for (const ref of referencesTo(data, removed)) if (!known.has(ref))
		refuse(`A new reference uses the sphere in ${file}: ${ref}`, "Keep the disk as it is", "Open in editor");
	const resolved = resolveBasedOn(data);
	const effective = Array.isArray(resolved.raw.spheres) ? resolved.raw.spheres : [];
	const created = sphereCreations(data), owners = sphereNamesById(data);
	const result = edits.map(e => {
		if (!e.sphere || !removed.has(e.sphere)) return e;
		const name = e.sphere, { rows, index } = sphereRow(data.spheres, name), row = rows[index];
		const id = isMap(e.before.value) ? e.before.value.template_id : undefined;
		if (typeof id !== "string" || owners.get(id) !== name || created?.[id] !== true)
			refuse(`The sphere ${name} does not match this Create`, "Keep the disk as it is", "Open in editor");
		const linkKey = ["editors", "simul", "based_on", name];
		const linkEdit = edits.find(e => e.keys.length === 4 && e.keys.every((k, i) => k === linkKey[i]));
		if (!compare(get(data, linkKey), linkEdit?.before ?? get(before, linkKey))) changed(file);
		if (!resolved.bases.has(name) || !isMap(e.before.value)) return e;
		const actual = effective.find(row => isMap(row) && row.name === name);
		for (const field of new Set([...Object.keys(e.before.value), ...Object.keys(row)])) {
			const stored = get(row, [field]);
			if (!compare(stored, get(e.before.value, [field])) &&
				(!isInheritedField(field) || !compare(stored, get(actual, [field])))) changed(file);
		}
		return { ...e, before: value(row) };
	});
	const editor = get(data, ["editors", "simul"]).value;
	if (!isMap(editor)) return result;
	// Restore only the entries for the removed sphere, never a whole source.
	const restore = (keys: string[], current: unknown) => {
		if (edits.some(e => e.keys.length === keys.length && e.keys.every((k, i) => k === keys[i]))) return;
		const prior = get(before, keys), live = value(current);
		if (compare(live, prior)) return;
		// An older journal has only the scratch or stage to show that the choice set is fixed.
		if (step.choicesRecorded || step.staged || step.scratch || step.reverseText) changed(file);
		const parents: number[] = [];
		for (let i = 0; i < keys.length - 1; i++) if (!get(before, keys.slice(0, i + 1)).present) parents.push(i);
		result.push({ keys, before: live, after: prior, parents });
	};
	if (typeof editor.last === "string" && removed.has(editor.last)) restore(["editors", "simul", "last"], editor.last);
	for (const name of removed) {
		const key = `pattern-kept:${name}`;
		if (Object.hasOwn(editor, key)) restore(["editors", "simul", key], editor[key]);
	}
	if (isMap(editor.source_skill_denies)) for (const [source, choices] of Object.entries(editor.source_skill_denies)) {
		if (!isMap(choices)) continue;
		for (const name of Object.keys(choices)) if (removed.has(name))
			restore(["editors", "simul", "source_skill_denies", source, name], choices[name]);
	}
	return result;
}

function folderIdentity(info: fs.BigIntStats | null, created: NodeEvidence): info is fs.BigIntStats {
	return Boolean(info?.isDirectory() && sameNode(nodeId(info), created));
}

export function folderMode(info: fs.BigIntStats) {
	return hash(JSON.stringify([{ name: "", type: "dir", mode: mode(info) }]));
}

export function checkHeldFolders(step: Extract<Step, { type: "hold-folders" }>, resumed: boolean) {
	const root = step.folders.at(-1)!;
	if (resumed && folderIdentity(stat(step.to), root.created)) return false;
	if (exists(step.to)) changed(step.to);
	const dirs = new Set(step.folders.map(folder => folder.path));
	for (const { path: file, created } of step.folders) {
		const info = stat(file);
		if (!folderIdentity(info, created) || folderMode(info) !== created.digest ||
			fs.readdirSync(file).some(name => !dirs.has(path.join(file, name))))
			refuse(`The new folder is not empty or changed: ${file}`, "Keep the disk as it is", "Open in editor");
	}
	fs.accessSync(path.dirname(step.from), fs.constants.W_OK | fs.constants.X_OK);
	return true;
}

export function folderStillHeld(step: Extract<Step, { type: "return-folder" }>) {
	return folderIdentity(stat(step.from), step.created);
}

export function checkReturnedFolder(step: Extract<Step, { type: "return-folder" }>) {
	if (!exists(step.from) && folderIdentity(stat(step.to), step.created)) return false;
	if (!folderStillHeld(step) || exists(step.to)) changed(step.from, step.to);
	fs.accessSync(path.dirname(step.to), fs.constants.W_OK | fs.constants.X_OK);
	return true;
}

export function cleanHeldFolders(step: Extract<Step, { type: "hold-folders" }>) {
	if (!exists(step.to)) return true;
	for (const { path: original, created } of step.folders) {
		const file = path.join(step.to, path.relative(step.from, original));
		const info = stat(file);
		if (!folderIdentity(info, created) || folderMode(info) !== created.digest || real(file) !== file) continue;
		try { fs.rmdirSync(file); sync(path.dirname(file)); }
		catch (error) {
			if (!["ENOENT", "ENOTEMPTY", "EEXIST"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
		}
	}
	return !exists(step.to);
}

// Patch recreates pruned project entries at the end. On a non-exact Undo that
// would change which bundle wins in a nested project. Insert just those entries
// before their next surviving neighbour, leaving other edits in their new order.
function restoreProjectOrder(data: Raw, previous: Raw, missing: Set<string>) {
	const projects = data.projects;
	if (!isMap(projects) || !isMap(previous.projects)) return;
	const before = new Map<string, string[]>();
	let pending: string[] = [];
	for (const key of Object.keys(previous.projects)) {
		if (missing.has(key)) pending.push(key);
		else if (pending.length && Object.hasOwn(projects, key)) {
			before.set(key, pending);
			pending = [];
		}
	}
	const ordered: Raw = Object.create(null);
	for (const key of Object.keys(projects)) {
		if (missing.has(key)) continue;
		for (const earlier of before.get(key) ?? []) ordered[earlier] = projects[earlier];
		ordered[key] = projects[key];
	}
	for (const key of pending) ordered[key] = projects[key];
	data.projects = ordered;
}

const emptyMcp = '{"mcpServers":{}}';

export function checkedPatch(step: Extract<Step, { type: "patch" }>, resumed: boolean) {
	if (step.unsafe) refuse(step.unsafe, "Open in editor");
	const info = stat(step.path);
	if (!info && step.remove && resumed) return null;
	if (!info && !step.create) changed(step.path);
	if (step.removing && (!info || !sameNode(nodeId(info), step.removing))) changed(step.path);
	const baseline = info ? readText(step.path) : undefined;
	const doc = document(baseline ?? (step.format === "policy" ? EMPTY_SPHERES_FILE : emptyMcp), step.format);
	step = renamedAdoptionUndo(step, doc.data);
	const guard = step.policyGuard;
	const previous = step.format === "policy" && step.exact ? document(step.exact.text, "policy").data : undefined;
	const ids = guard?.sphereIds ?? (previous && guard && guard.kind !== "kit" ? policySphereIds(previous, step.edits) : undefined);
	if (ids) {
		const owners = sphereNamesById(doc.data);
		for (const [name, id] of Object.entries(ids)) if (owners.get(id) !== name) {
			sphereRow(doc.data.spheres, name);
			refuse(`The sphere ${name} no longer has the same unique ID`, "Keep the disk as it is", "Open in editor");
		}
	}
	const footprint = guard && policyFootprint(doc.data, guard);
	const original = step.format === "policy" && hasBasedOnPolicy(doc.data) ? document(baseline!, "policy").data : undefined;
	// Once the staged inode arrived, check the edits that actually reached disk. Never claim later choices.
	const published = resumed && !step.discarding && step.staged && info && sameNode(nodeId(info), step.staged);
	if (!published && !previous && step.format === "policy" && step.edits.some(e => e.sphere && e.before.present && !e.after.present))
		refuse(`Undo cannot prove which sphere this Create added: ${step.path}`, "Keep the disk as it is", "Open in editor");
	const owned = previous && !published ? ownRemovedSpheres(doc.data, ownedTemplateEdits(doc.data, step.edits, previous), previous, step) : step.edits;
	let missing: Set<string> | undefined;
	if (previous && isMap(doc.data.projects)) for (const edit of owned) {
		const [root, key, field] = edit.keys;
		if (root === "projects" && typeof key === "string" && field === "bundles" && edit.after.present &&
			!Object.hasOwn(doc.data.projects, key) && isMap(previous.projects) && Object.hasOwn(previous.projects, key))
			(missing ??= new Set()).add(key);
	}
	const side = patch(doc.data, owned, step.path);
	if (previous && missing && side === "before") restoreProjectOrder(doc.data, previous, missing);
	if (guard && footprint !== (side === "before" ? guard.before : guard.after))
		refuse(`The policy now loads different items for ${guard.key}: ${step.path}`, "Make a new plan", "Open in editor");
	if (side === "after") {
		// An intent alone proves nothing. The prepared file must have reached the destination.
		// A later in-place edit outside the approved fields can stay there.
		if (!published || !step.staged) changed(step.path);
		if (step.deploy && hash(baseline!) !== step.nextDigest) changed(step.path, step.deploy.target);
		if (step.create && step.format === "policy" && !matches(evidence(step.path), step.staged)) changed(step.path);
	} else if (published || step.create && step.format === "policy" && baseline !== undefined) changed(step.path);
	if (side === "before") {
		const twice = step.format === "policy" && baseline !== undefined && duplicateKey(baseline);
		if (twice) refuse(`${step.path}: ${twice}`, "Open source");
		if (step.templateDigest && hash(baseline!) !== step.templateDigest)
			refuse(`The spheres file changed before publication: ${step.path}`, "Keep the disk as it is", "Make a new plan");
		if (step.sourceRollback) {
			const { config, target, expected, before } = step.sourceRollback;
			if (!expected || hash(baseline!) !== expected || plainEntry(config, target).source !== step.path ||
				stat(target)?.isFile() && hash(readBytes(target)) === expected) changed(step.path, target);
			const recorded = recordedLastWrite(config, target);
			if (recorded?.type !== "file" || recorded.contentsSHA256 !== before)
				refuse("The last deployment changed. Keep the disk as it is", "Open source");
		}
		if (step.deploy) {
			if (plainEntry(step.deploy.config, step.deploy.target).source !== step.path) changed(step.path, step.deploy.target);
			if (hash(baseline!) !== step.deploy.before) changed(step.path);
			lastWrite(step.deploy.config, step.deploy.target, Buffer.from(baseline!));
		}
	}
	// The JSONC writer can detect duplicate fields that the reader cannot. Check before moving either entry.
	const mcpText = step.format === "mcp" && side === "before" ? doc.render() : undefined;
	// The folder check and the writer must agree on whether Undo leaves a file. Older receipts mark even an
	// existing MCP file for removal, but only an existing one has prior bytes. Keep any later comments too.
	const removesFile = step.remove && side === "before" && (step.format === "policy"
		? compare(value(doc.data), value(JSON.parse(EMPTY_SPHERES_FILE))) : !step.exact && mcpText === `${emptyMcp}\n`);
	return { step, info, baseline, doc, guard, original, previous, owned, side, removesFile, mcpText };
}

function patchReceipt(step: Extract<Step, { type: "patch" }>, owned: Edit[], guard = step.policyGuard,
	nextDigest = step.nextDigest, reverseText = step.reverseText): Extract<Step, { type: "patch" }> {
	const edits = owned.map(e => ({ ...e, before: e.after, after: e.before }));
	// A writer may have created the MCP file before Finish merged our entry. Its original bytes belong to it.
	return { ...step, edits, create: false, remove: step.create && (step.format === "policy" || !reverseText), nextDigest: undefined, staged: undefined, scratch: undefined,
		templateDigest: undefined, sourceRollback: undefined, exact: reverseText, reverseText: undefined, removing: undefined, replacing: undefined, choicesRecorded: undefined,
		policyGuard: guard && { ...guard, before: guard.after, after: guard.before },
		deploy: step.deploy && { ...step.deploy, before: nextDigest! } };
}

/** Put back can recover a missing receipt, but must never run a forward patch to obtain it. */
export function completedPatch(step: Extract<Step, { type: "patch" }>) {
	plainPath(step.path);
	const current = checkedPatch(step, true);
	if (current?.side === "after") return patchReceipt(current.step, current.owned);
}

export function deploymentBytes(step: Extract<Step, { type: "deploy" }>) {
	const source = readBytes(step.source), desired = hash(source), target = hash(readBytes(step.target));
	if (step.expected !== desired || (target !== step.before && target !== desired)) changed(step.source, step.target);
	return { source, desired, needsApply: target !== desired };
}

export function clearWriteScratch(temp: string, step: Extract<Step, { type: "file" | "source-marker" | "patch" }>) {
	const info = stat(temp);
	if (!info) return;
	const prepared = step.type === "patch" ? step.staged : step.created, owned = prepared ?? step.scratch;
	// Only the empty, private slot can exist before the allocation receipt.
	if (!info.isFile() || info.nlink !== 1n || (owned ? !sameInode(temp, owned)
		: info.size !== 0n || info.uid !== BigInt(process.getuid!()) || (info.mode & 0o077n) !== 0n)
		|| (prepared && !matches(evidence(temp), prepared))) changed(temp);
	// The writer can die with the contents in place before it records the full stage evidence.
	if (!prepared && step.type === "patch" && info.size > 0n && step.scratch?.digest !== hash(readBytes(temp))) changed(temp);
	dropAccessList(temp);
	fs.unlinkSync(temp);
	sync(path.dirname(temp));
	return true;
}

function sameSourceRecord(before: string, approved: string) {
	return equal(document(before, "json").data, document(approved, "json").data);
}

export function checkSourceMarker(step: SourceMarker) {
	const present = exists(plainPath(step.path));
	if (step.create ? present : !present || !sameSourceRecord(readText(step.path), step.text)) changed(step.path);
}

// Record the private folder before creating or moving anything into it, and
// the link itself before publication or disposal. Finish can resume either.
function runItemLink(step: Extract<Step, { type: "link" }>, resumed: boolean, temp: string,
	prepare: (next: Step) => void, staged: (point?: "scratch-written") => void): Step {
	const { path: file, original, parent, target } = step;
	const dir = path.dirname(file), slot = path.join(temp, "link");
	if (!original || !parent || path.dirname(temp) === dir) changed(file);
	const fd = fs.openSync(dir, fs.constants.O_RDONLY | fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW);
	try {
		if (!sameNode(nodeId(fs.fstatSync(fd, { bigint: true })), parent)) changed(dir);
		const inverse = { ...step, create: !step.create, staged: undefined, scratch: undefined };
		return withLinkStage(fd, file, temp, target, step.scratch, resumed, (entries, scratch) => {
			if (!step.scratch) prepare({ ...step, scratch });
			if (step.create) {
				let created = step.staged;
				if (!created) {
					if (exists(file)) changed(file);
					if (!exists(slot)) {
						entries.create();
						staged("scratch-written");
					}
					created = entries.identity(true) ?? changed(slot);
					prepare({ ...step, scratch, staged: created });
					staged();
				}
				if (exists(slot)) {
					if (!sameInode(dir, parent) || !sameInode(temp, scratch) || !sameNode(entries.identity(true), created)) changed(slot);
					entries.move(false);
				} else if (!resumed) changed(slot);
				if (!sameNode(entries.identity(false), created)) changed(file);
				inverse.original = created;
				return inverse;
			}
			if (!exists(slot)) {
				if (step.staged && resumed && !exists(file) && sameInode(temp, scratch)) return inverse;
				if (step.staged || !sameNode(entries.identity(false), original)) changed(file);
				entries.move(true);
				staged();
			}
			const verifySlot = () => {
				if (!sameInode(dir, parent) || !sameInode(temp, scratch) || !sameNode(entries.identity(true), original)) {
					entries.move(false);
					changed(file);
				}
				if (exists(file)) changed(file, slot);
			};
			if (!step.staged) {
				verifySlot();
				prepare({ ...step, scratch, staged: original });
			}
			verifySlot();
			entries.remove();
			return inverse;
		});
	} finally { fs.closeSync(fd); }
}

/** An interrupted move has already run only if its recorded inode and bytes
 * arrived. A retirement also needs the published copy. Never open the old name. */
export function completedMove(step: Step): Step | undefined {
	if (step.type === "move") {
		if (!sameInode(plainPath(step.to), step.item)) return;
		if (!matches(evidence(step.to), step.item)) changed(step.to);
		return inverseMove(step, step.item);
	}
	if (step.type !== "retire" || !exists(plainPath(step.tomb))) return;
	if (!matches(evidence(step.tomb), step.item)) changed(step.tomb);
	const copied = evidence(plainPath(step.to));
	if (!copied || !step.published || !matches(copied, step.published)) changed(step.to);
	return inverseMove(step, copied);
}

export function runStep(step: Step, resumed: boolean, temp: string, fds: number[], prepare: (next: Step) => void,
	staged: (point?: "scratch-allocated" | "scratch-written" | "scratch-discarded") => void, beforeMove?: (source: string) => void, sibling = true): Step | null {
	if (resumed) {
		const receipt = completedMove(step);
		if (receipt) return receipt;
	}
	if (step.type === "retire") {
		const { from, to, tomb, item } = step;
		const copied = evidence(plainPath(to));
		if (!copied || !step.published || !matches(copied, step.published)) changed(from, to);
		if (exists(plainPath(tomb))) changed(from, tomb);
		const at = located(plainPath(from), to, item, sibling);
		if (!at) changed(from, to);
		beforeMove?.(at);
		renameNew(at, tomb);
		return inverseMove(step, copied);
	}
	const writesLink = step.type === "link" || (step.type === "hold-original" || step.type === "restore-original") && step.link !== undefined;
	for (const file of stepPaths(step)) plainPath(writesLink ? path.dirname(file) : file);
	switch (step.type) {
		case "secret-file": case "secret-ref":
			return runSecretStep(step, resumed, temp, prepare, staged);
		case "source-proof":
			if (fingerprint(diskSkills(step.path)) !== step.digest) changed(step.path);
			return null;
		case "move": {
			const { from, to, item } = step;
			const at = located(from, to, item, sibling);
			if (!at) changed(from, to);
			if (at === to) { if (!resumed) changed(from, to); return inverseMove(step, item); }
			if (exists(to)) changed(at, to);
			beforeMove?.(at);
			renameNew(at, to);
			return inverseMove(step, item);
		}
		case "copy": {
			const { from, to, stage, item } = step;
			const at = located(from, to, item, sibling);
			if (!at || exists(to)) changed(from, to);
			if (!exists(stage)) { fs.mkdirSync(stage, { mode: 0o700 }); sync(path.dirname(stage)); }
			else if (!resumed || !stat(stage)?.isDirectory() || real(stage) !== stage) changed(stage);
			const copy = path.join(stage, "item");
			if (exists(copy) && !matches(evidence(copy), item, true)) fs.rmSync(copy, { recursive: true });
			if (!exists(copy)) copyTree(at, copy);
			if (!matches(evidence(copy), item, true) || !matches(evidence(at), item)) changed(at, copy);
			return null;
		}
		case "publish": {
			const copy = path.join(step.stage, "item");
			if (exists(copy)) {
				if (!matches(evidence(copy), step.item, true) || exists(step.to)) changed(copy, step.to);
				// Record the staged inode before publication so identical later files are not accepted.
				const next = { ...step, staged: evidence(copy)! };
				prepare(next);
				renameNew(copy, step.to);
			} else if (!resumed || !step.staged || !matches(evidence(step.to), step.staged)) changed(copy, step.to);
			return null;
		}
		case "mkdir": {
			const info = stat(step.path);
			if (resumed && step.created && folderIdentity(info, step.created))
				return { type: "rmdir", path: step.path, created: step.created };
			if (info) changed(step.path);
			if (!exists(step.stage)) fs.mkdirSync(step.stage, { mode: 0o700 });
			else if (!resumed || !stat(step.stage)?.isDirectory() || fs.readdirSync(step.stage).length) changed(step.stage);
			const created = evidence(step.stage)!;
			prepare({ ...step, created });
			staged();
			renameNew(step.stage, step.path);
			return { type: "rmdir", path: step.path, created };
		}
		case "hold-folders": {
			if (checkHeldFolders(step, resumed)) renameNew(step.from, step.to);
			return null;
		}
		case "return-folder": {
			if (checkReturnedFolder(step)) renameNew(step.from, step.to);
			return null;
		}
		case "rmdir": {
			const current = evidence(step.path);
			if (current === null && resumed) return null;
			if (!matches(current, step.created)) refuse(`The new folder is not empty or changed: ${step.path}`, "Keep the disk as it is", "Open in editor");
			fs.rmdirSync(step.path);
			sync(path.dirname(step.path));
			return null;
		}
		case "patch": {
			const restart = (pending: Extract<Step, { type: "patch" }>, candidate?: string) => {
				if (!resumed) return pending;
				// Older journals only recorded the inode before staging. A newly rendered candidate can still
				// prove the scratch bytes, but a changed file stays in place.
				if (pending.scratch && !pending.staged && !pending.scratch.digest && candidate !== undefined)
					pending = { ...pending, scratch: { ...pending.scratch, digest: hash(candidate) } };
				if (pending.staged && !pending.discarding && exists(temp)) {
					if (!matches(evidence(temp), pending.staged)) changed(temp);
					// Save the decision while the verified stage still proves we did not publish it.
					prepare({ ...pending, discarding: true });
				}
				// Recheck after saving. Recovery must never unlink a replacement in the same slot.
				if (clearWriteScratch(temp, pending)) staged("scratch-discarded");
				if (!pending.staged && !pending.scratch) return pending;
				const next = { ...pending, discarding: undefined, staged: undefined, scratch: undefined, replacing: undefined };
				prepare(next);
				return next;
			};
			let original = step;
			for (let attempt = 0; attempt < 3; attempt++) {
				const current = checkedPatch(original, resumed);
				if (current === null) return null;
				const { info, baseline, doc, original: source, previous, owned, side } = current;
				let { guard, step } = current;
				let nextDigest = step.nextDigest;
				let reverseText = step.reverseText;
				if (side === "before") {
					// A failed rename also removes the stage. Retry without it only if the original inode and all
					// its bytes remain. A later save that restored just the old fields is not this proof.
					if (resumed && !attempt && step.staged && !step.discarding && !exists(temp) &&
						(!step.replacing || !info || !sameNode(nodeId(info), step.replacing) || baseline !== step.reverseText?.text)) changed(step.path);
					if (current.removesFile) {
						// After a crash between unlink and receipt, identical bytes can belong to a new file.
						step = restart(step);
						const removing = step.removing ?? nodeId(info!);
						if (!step.removing) prepare({ ...step, removing, staged: undefined, scratch: undefined });
						if (readText(step.path) !== baseline || !sameInode(step.path, removing)) changed(step.path);
						fs.unlinkSync(step.path); sync(path.dirname(step.path));
					} else {
						let exact = step.exact && baseline !== undefined && step.exact.digest === hash(baseline) ? step.exact.text : undefined;
						if (exact !== undefined && previous && basedOn(previous)) {
							const effective = resolveBasedOn(previous).raw;
							if (!compare(value(effective), value(previous)))
								exact = `${JSON.stringify(prepareBasedOn(null, previous, "published"), null, 2)}\n`;
						}
						const undoSnapshot = exact === undefined ? previous : undefined;
						if (undoSnapshot) {
							const restored = owned.filter(e => e.keys.length === 4 && e.keys[0] === "editors" && e.keys[1] === "simul" &&
								e.keys[2] === "based_on" && typeof e.keys[3] === "string" && isMap(e.after.value));
							if (restored.length) {
								const old = resolveBasedOn(undoSnapshot).bases, next = resolveBasedOn(doc.data).bases;
								for (const entry of restored) {
									const child = entry.keys[3] as string;
									if (old.has(child) && !next.has(child)) refuse(`Undo cannot restore the template for ${child}`,
										"Keep the disk as it is", "Open in editor");
								}
							}
						}
						const candidate = exact ?? current.mcpText ?? (step.format === "policy" && (source || hasBasedOnPolicy(doc.data))
							? `${JSON.stringify(prepareBasedOn(source ?? null, doc.data, "published"), null, 2)}\n`
							: doc.render());
						if (step.format === "rule") checkRuleEdit(candidate);
						reverseText = baseline !== undefined ? { digest: hash(candidate), text: baseline }
							: step.format === "policy" ? { digest: hash(candidate), text: EMPTY_SPHERES_FILE } : undefined;
						if (step.format === "policy") {
							const result = spheresFileFrom(parseKitJson(candidate, "The spheres file is not valid JSON") as Raw, os.homedir());
							if (!result.present || result.problems.length) refuse(`The policy edit is invalid: ${step.path}`);
							// Undo can refresh stale linked rows. Save the footprint of
							// the policy we publish before recovery can see these rows.
							if (guard?.kind === "kit") guard = { ...guard, after: kitFootprint(result.raw) };
							if (guard?.kind === "list") {
								const issue = ruleOverlayProblem(result, guard.key);
								if (issue) refuse(issue);
							}
						}
						step = restart(step, candidate);
						if (!publishText(step.path, temp, candidate, baseline, info ? mode(info) : 0o600, stagedFile => {
							staged("scratch-written");
							if (step.deploy) nextDigest = reverseText?.digest ?? hash(candidate);
							original = { ...step, edits: owned, policyGuard: guard, nextDigest, reverseText, removing: undefined,
								replacing: info ? nodeId(info) : undefined, staged: evidence(stagedFile)! };
							prepare(original);
							staged();
						}, fd => {
							staged("scratch-allocated");
							prepare({ ...step, edits: owned, staged: undefined, removing: undefined,
								scratch: { ...scratchInode(fd), digest: reverseText?.digest ?? hash(candidate) } });
						})) continue;
					}
				}
				return patchReceipt(step, owned, guard, nextDigest, reverseText);
			}
			refuse(`The file keeps changing during Apply: ${step.path}`, "Retry when the other editor is idle");
		}
		case "deploy": {
			const { source, desired, needsApply } = deploymentBytes(step);
			if (plainEntry(step.config, step.target).source !== step.source) changed(step.source, step.target);
			if (needsApply) {
				lastWrite(step.config, step.target);
				chez(step.config, applyArgs(step.target), fds);
			}
			lastWrite(step.config, step.target, source);
			if (hash(readBytes(step.source)) !== desired) changed(step.source, step.target);
			return { ...step, before: desired };
		}
		case "backup": {
			if (!matches(evidence(step.source), step.item)) changed(step.source);
			if (exists(step.target) && !resumed) changed(step.target);
			if (exists(step.target) && !matches(evidence(step.target), step.item, true))
				fs.rmSync(step.target, { recursive: true });
			if (!exists(step.target)) copyTree(step.source, step.target);
			if (!matches(evidence(step.target), step.item, true)) changed(step.source, step.target);
			return null;
		}
		case "chez-add": {
			if (evidence(step.target)?.digest !== step.targetDigest) changed(step.target);
			const nodes = tree(step.target);
			const keepMarker = (entry: typeof nodes[number]) => entry.type === "file" && path.basename(entry.name) === ".keep" &&
				entry.digest === hash("") && nodes.some(node => node.type === "dir" && (node.name || ".") === path.dirname(entry.name)) &&
				!nodes.some(node => node.name === entry.name);
			const existing = exists(step.source) ? tree(step.source).filter(entry => !keepMarker(entry)) : [];
			const matchesContent = (entry: typeof nodes[number]) => nodes.some(node => node.name === entry.name && node.type === entry.type && node.digest === entry.digest);
			if (existing.length && (!resumed || !existing.every(matchesContent))) changed(step.source);
			if (existing.length !== nodes.length) chez(step.config, addArgs(step.target), fds);
			const sources = tree(step.source), entries = managed(step.config, step.target);
			const content = sources.filter(entry => !keepMarker(entry));
			if (nodes.length !== content.length || !content.every(matchesContent) || nodes.some(entry =>
				!Object.hasOwn(entries, path.relative(step.config.destination, path.join(step.target, entry.name))))) changed(step.source, step.target);
			if (step.backup) {
				if (evidence(step.backup)?.digest !== step.manifest) changed(step.backup);
				for (const entry of tree(step.backup).reverse()) {
					const dest = path.join(step.source, entry.name);
					const actual = sources.find(node => node.name === entry.name);
					if (!actual || actual.type !== entry.type || actual.digest !== entry.digest) changed(dest, step.backup);
					if (actual.mode !== entry.mode) { fs.chmodSync(dest, entry.mode); sync(dest); }
				}
			}
			const actual = evidence(step.source);
			if (!actual || (step.manifest && actual.digest !== step.manifest)) changed(step.source, step.target);
			return { type: "chez-forget", config: step.config, target: step.target, source: step.source, manifest: actual.digest, targetDigest: step.targetDigest, backup: step.backup };
		}
		case "chez-forget": {
			if (exists(step.source)) {
				if (exists(step.target)) changed(step.source, step.target);
				if (evidence(step.source)?.digest !== step.manifest) {
					if (!resumed || !step.backup || evidence(step.backup)?.digest !== step.manifest) changed(step.source);
					const saved = tree(step.backup);
					if (!tree(step.source).every(entry => saved.some(node => JSON.stringify(node) === JSON.stringify(entry)))) changed(step.source, step.backup);
				}
				chez(step.config, forgetArgs(step.target), fds);
			} else if (!resumed) changed(step.source);
			if (exists(step.source)) changed(step.source);
			return { type: "chez-add", config: step.config, target: step.target, source: step.source, targetDigest: step.targetDigest, manifest: step.manifest, backup: step.backup };
		}
		case "file": case "source-marker": {
			const before = exists(step.path) ? readText(step.path) : undefined;
			const approved = before !== undefined && (step.type === "source-marker"
				? sameSourceRecord(before, step.text) : before === step.text && step.created && matches(evidence(step.path), step.created));
			if (step.create && before === undefined) {
				if (resumed) {
					clearWriteScratch(temp, step);
					if (step.created || step.scratch) prepare(step = { ...step, created: undefined, scratch: undefined });
				}
				publishText(step.path, temp, step.text, undefined, 0o600, stagedFile => {
					if (!step.scratch || !sameInode(stagedFile, step.scratch)) changed(stagedFile);
					step = { ...step, created: evidence(stagedFile)! };
					prepare(step);
					staged();
					staged("scratch-written");
				}, fd => {
					staged("scratch-allocated");
					step = { ...step, created: undefined, scratch: scratchInode(fd) };
					prepare(step);
				});
			} else if (!step.create && approved) {
				fs.unlinkSync(step.path); sync(path.dirname(step.path));
			} else if (!resumed || (step.create ? !approved : before !== undefined)) changed(step.path);
			return { ...step, create: !step.create, scratch: undefined };
		}
		case "stow-check":
			checkStowLinks(step.config, step.links, fds, true);
			return null;
		case "link": {
			if (step.original) return runItemLink(step, resumed, temp, prepare, staged);
			const info = stat(step.path), target = info?.isSymbolicLink() ? fs.readlinkSync(step.path) : null;
			if (step.create && !info) {
				if (step.stow) stowOne(step.stow, step.path, step.target, fds);
				else fs.symlinkSync(step.target, step.path);
				sync(path.dirname(step.path));
			} else if (!step.create && target === step.target) { fs.unlinkSync(step.path); sync(path.dirname(step.path)); }
			else if (!resumed || (step.create ? target !== step.target : info !== null)) changed(step.path);
			return { ...step, create: !step.create, stow: undefined };
		}
		case "stage-tree": case "publish-bundle": case "drop-copy": case "hold-original": case "restore-original": case "check-staged":
			return runFolderStep(step, resumed, prepare, staged);
	}
}

export class StepBuilder {
	readonly steps: Step[] = [];
	readonly made = new Set<string>();
	constructor(private readonly reserve: () => string = randomUUID) {}
	mkdir(dir: string, lockParent?: string) {
		if (this.made.has(dir) || (lockParent && under(lockParent, dir))) return;
		const info = stat(dir);
		if (info?.isDirectory()) return;
		if (info) refuse(`Not a directory: ${dir}`);
		this.mkdir(path.dirname(dir), lockParent);
		this.made.add(dir);
		this.steps.push({ type: "mkdir", path: dir, stage: path.join(path.dirname(dir), `.kit-${this.reserve()}`) });
	}
	move(from: string, to: string, item: NodeEvidence, retainIn = path.dirname(from)) {
		this.mkdir(path.dirname(to));
		let parent = path.dirname(to);
		while (!exists(parent)) parent = path.dirname(parent);
		if (String(stat(parent)!.dev) === item.dev) { this.steps.push({ type: "move", from, to, item }); return; }
		const stage = path.join(path.dirname(to), `.kit-${this.reserve()}`), tomb = path.join(retainIn, `.kit-${this.reserve()}`);
		this.steps.push({ type: "copy", from, to, item, stage }, { type: "publish", from, to, item, stage }, { type: "retire", from, to, item, stage, tomb });
	}
}
