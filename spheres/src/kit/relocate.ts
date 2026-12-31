import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors";
import { sortedProjects } from "./engine/steps";
import { isMap, type Raw } from "../spheres-file";
import { normalize } from "../paths";
import type { LinkChange } from "../move/common";
import { document } from "./engine/fields";
import { hash, matches, readText, refuse, sameNode, stat, under, type NodeEvidence } from "./engine/disk";
import type { Step } from "./engine/steps";
import { entries, journalPath, load, save, type Journal } from "./journal";
import type { LocalState } from "./owners/index";

export interface KitReceipt { key: string; digest: string }
type ParentAnchor = Pick<NodeEvidence, "dev" | "ino" | "birth"> & { path: string };
type MoveParents = { before: ParentAnchor; after: ParentAnchor };

export function moveParents(from: string, to: string): MoveParents {
	const anchor = (folder: string) => {
		const parent = path.dirname(folder), info = stat(parent);
		if (!info?.isDirectory()) refuse(`The move parent changed: ${parent}`);
		return { path: parent, dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
	};
	return { before: anchor(from), after: anchor(to) };
}
export type KitRelocation = {
	files: string[];
	links: string[];
	policy: NodeEvidence;
	parents: MoveParents;
	receipts: KitReceipt[];
	readOnlyPolicy?: true;
	/** A placement, a projects folder or a folder rule moves. A plan of an older version does not say so. */
	rules?: true;
	folderPaths?: Record<string, string>;
	/** Canonical exceptions to normalized receipt keys before the rename. Absent on older plans. */
	receiptAliases?: Record<string, string>;
	/** Bundle, logo and adopted-source paths that named the folder by another path and no longer reach it. */
	aliasPaths?: Record<string, string>;
} & ({ root: string; identity: Pick<NodeEvidence, "dev" | "ino" | "birth"> } | { root?: never; identity?: never });

export const kitReceiptPaths = (ctx: LocalState, receipts: KitReceipt[]) => receipts.map(row =>
	row.key.startsWith("consent") ? consentFile(ctx, row.key) : journalPath(ctx, row.key));
interface Route {
	from: string;
	to: string;
	home: string;
	policy: string;
	parents: MoveParents;
	links: readonly LinkChange[];
	drops: readonly { path: string; sphere: string }[];
	folderPath?(file: string): string;
	/** Plans before Discovery relocation prepared receipts with the original policy edit rules. */
	legacyPolicy?: boolean;
	receiptAliases?: Record<string, string>;
	/** The rule for bundle, logo and adopted-source paths. */
	bundlePath?(file: string): string;
}

/** Preserve the spelling of paths portable within the same home. */
function relocateNormalizedPath(file: string, local: string | null, from: string, to: string, home: string): string {
	if (!local || !under(local, from)) return file;
	const next = to + local.slice(from.length);
	return file.startsWith("~/") && under(next, home) ? `~/${path.relative(home, next)}` : next;
}

export function relocatedPath(file: string, from: string, to: string, home: string): string {
	return relocateNormalizedPath(file, normalize(file, home), from, to, home);
}

export function relocatedFolderPath(file: string, from: string, to: string, home: string): string {
	const local = normalize(file, home);
	return relocateNormalizedPath(file, local && (under(local, from) ? local : canonicalPath(local)), from, to, home);
}

function folderIdentity(key: string, home: string) {
	const local = normalize(key, home);
	return local === null ? key : canonicalPath(local);
}

/** Rename in file order. Only aliases of the source with the same placement can merge.
 * A refused live move and an unsafe historical image both keep the conflicting entries. */
export function relocatePlacements(raw: Raw, folder: (key: string) => string, home: string, conflict: (why: string) => void,
	identity = (key: string) => folderIdentity(key, home)): Raw {
	const keys = Object.keys(raw), moved = new Map<string, string>();
	for (const key of keys) {
		const next = folder(key);
		if (next !== key) moved.set(key, next);
	}
	if (!moved.size) return raw;
	const fixed = new Set<string>(), first = new Map<string, string>();
	for (const key of keys) if (!moved.has(key)) fixed.add(identity(key));
	const result: Raw = Object.create(null);
	for (const key of keys) {
		const next = moved.get(key);
		if (next === undefined) { result[key] = raw[key]; continue; }
		const target = identity(next), prior = first.get(target);
		if (prior !== undefined && raw[prior] === raw[key]) continue;
		if (fixed.has(target) || prior !== undefined) {
			conflict(prior === undefined ? `A placement already names ${normalize(next, home) ?? next}`
				: `The placements for ${prior} and ${key} disagree`);
			result[key] = raw[key];
		} else {
			first.set(target, key);
			result[next] = raw[key];
		}
	}
	return result;
}

const choicePrefix = (key: string) => key.startsWith("repo-in:") ? "repo-in:" : key.startsWith("repo-out:") ? "repo-out:" : "";

/** Discovery reads both choices by folder. A choice already there wins, even over the other kind. */
export function relocateChoices(editor: Raw, folder: (key: string) => string, home: string,
	identity = (key: string) => folderIdentity(key, home)): Raw {
	const keys = Object.keys(editor);
	let moved: Map<string, string> | undefined;
	for (const key of keys) {
		const prefix = choicePrefix(key);
		if (!prefix) continue;
		const file = key.slice(prefix.length), next = folder(file);
		if (next !== file) (moved ??= new Map()).set(key, next);
	}
	if (!moved) return editor;
	const fixed = new Set<string>();
	for (const key of keys) {
		const prefix = choicePrefix(key);
		if (prefix && !moved.has(key)) fixed.add(identity(key.slice(prefix.length)));
	}
	const result: Raw = Object.create(null);
	for (const key of keys) {
		const next = moved.get(key);
		if (next === undefined) result[key] = editor[key];
		else if (!fixed.has(identity(next))) {
			const target = choicePrefix(key) + next;
			if (!Object.hasOwn(result, target)) result[target] = editor[key];
		}
	}
	return result;
}

export function relocateBundleRoles(roles: unknown[], move: (file: string) => string) {
	return roles.map(entry => {
		if (!isMap(entry) || typeof entry.path !== "string") return entry;
		const next = move(entry.path);
		return next === entry.path ? entry : { ...entry, path: next };
	});
}

/** Keep omp's original load name when the source folder changes its basename. */
export function moveBundleSource(record: Raw, source: string): void {
	if (typeof record.source !== "string" || record.source === source) return;
	const base = record.attachment_base ?? path.basename(record.source);
	record.source = source;
	if (path.basename(source) === base) delete record.attachment_base;
	else record.attachment_base = base;
}

// Migrate only schema paths. User descriptions, list names, commands, item
// bytes and the text of unmanaged files are never search-and-replace inputs.
export function relocation(route: Route, movedPolicy?: { before: NodeEvidence; after: NodeEvidence }) {
	const at = (file: string) => relocatedPath(file, route.from, route.to, route.home);
	const folder = route.folderPath ?? at;
	const bundle = route.bundlePath ?? at;
	const folderRules = (value: unknown) => {
		if (Array.isArray(value)) for (const rule of value)
			if (isMap(rule) && rule.kind === "folder" && typeof rule.value === "string") rule.value = folder(rule.value);
	};
	const bundleSource = (record: unknown) => { if (isMap(record) && typeof record.source === "string") moveBundleSource(record, bundle(record.source)); };
	const fields = (obj: unknown, ...keys: string[]) => {
		if (isMap(obj)) for (const key of keys) if (typeof obj[key] === "string") obj[key] = at(obj[key]);
	};
	const paths = (obj: unknown, ...keys: string[]) => {
		if (isMap(obj)) for (const key of keys) {
			const values = obj[key];
			if (Array.isArray(values)) obj[key] = values.map(value => typeof value === "string" ? bundle(value) : value);
		}
	};
	const linkChanges = new Map(route.links.map(change => [change.path, change]));
	const link = (file: string, target: string) => {
		const change = linkChanges.get(file);
		if (change?.expected === target) return change.desired;
		if (path.isAbsolute(target)) return at(target);
		const original = path.resolve(path.dirname(file), target), next = at(original), parent = path.dirname(at(file));
		return next === original && parent === path.dirname(file) ? target : path.relative(parent, next) || ".";
	};
	const config = (value: unknown) => fields(value, "binary", "source", "destination", "config", "state", "cache", "directory", "target");
	const enrollment = (value: unknown) => {
		fields(value, "source", "target", "root");
		if (isMap(value)) config(value.config);
	};
	const grant = (value: unknown) => {
		if (!isMap(value)) return;
		if (isMap(value.enrollment) && Array.isArray(value.anchors)) {
			// Grant creation anchors the target parent and the source parent, in that order.
			const { before, after } = route.parents;
			for (const [i, scope] of [value.enrollment.target, value.enrollment.source].entries()) {
				const prior = value.anchors[i];
				if (scope === route.from && isMap(prior) && prior.path === before.path && prior.dev === before.dev && prior.ino === before.ino
					&& (prior.birth === undefined || prior.birth === before.birth)) value.anchors[i] = after;
			}
		}
		enrollment(value.enrollment);
		if (Array.isArray(value.anchors)) for (const anchor of value.anchors) fields(anchor, "path");
	};
	// The other folders of one Allow.
	const others = (rows: unknown) => {
		if (Array.isArray(rows)) for (const row of rows) {
			fields(row, "target");
			if (isMap(row)) grant(row.before);
		}
	};
	const consent = (value: Raw) => {
		if (Array.isArray(value.grants)) for (const row of value.grants) grant(row);
		if (isMap(value.receipts)) for (const row of Object.values(value.receipts)) {
			if (!isMap(row)) continue;
			fields(row, "target");
			grant(row.before);
			others(row.with);
			fields(row.request, "target", "source");
			paths(row.request, "with");
			if (isMap(row.request)) config(row.request.config);
			fields(row.result, "target", "source");
		}
		if (isMap(value.undone)) fields(value.undone, ...Object.keys(value.undone));
		fields(value, "target"); // consent-<id>.json receipts
		grant(value.before);
		others(value.with);
	};
	const basedOnEntry = (entry: unknown) => {
		if (isMap(entry) && isMap(entry.overrides)) paths(entry.overrides.bundles, "add", "remove", "order");
	};
	const sphereRow = (sphere: unknown) => {
		if (!isMap(sphere)) return;
		if (typeof sphere.projects_folder === "string") sphere.projects_folder = folder(sphere.projects_folder);
		paths(sphere, "bundles");
		if (typeof sphere.logo === "string") sphere.logo = bundle(sphere.logo);
		folderRules(sphere.auto_adds);
	};
	// The live policy refuses a collision before the rename (move/spheres.ts). An older record, such as a Restore's
	// Undo, can still hold both folders: its moved entry keeps the old key, and the step that holds it refuses to run.
	let collision: string | undefined;
	// A dangling link can start resolving at the rename. Replay even the negative
	// alias decisions from the plan instead of consulting the new filesystem.
	const identity = (key: string) => {
		const aliases = route.receiptAliases;
		if (!aliases) return folderIdentity(key, route.home);
		const local = normalize(key, route.home);
		if (local === null) return key;
		if (movedPolicy) return aliases[local] ?? local;
		const real = canonicalPath(local);
		if (real !== local) aliases[local] = real;
		return real;
	};
	const projectMap = (value: unknown) => {
		if (!isMap(value)) return value;
		const keys = Object.keys(value), taken = new Set(keys.filter(key => folder(key) === key).map(identity));
		const projects: Raw = Object.create(null);
		for (const key of keys) {
			const next = folder(key);
			const moved = next !== key;
			const kept = moved && taken.has(identity(next)) ? key : next;
			if (moved && kept === key) collision = `A folder move gave two project entries in this change one folder (${route.to})`;
			taken.add(identity(kept));
			paths(value[key], "bundles");
			projects[kept] = value[key];
		}
		return projects;
	};
	// A list guard ends with the project rows that deny the list: folders in their normalised form, sorted.
	const listGuard = (value: string) => {
		const parts = JSON.parse(value) as unknown[], last = parts.at(-1);
		if (!isMap(last) || !Array.isArray(last.projects)) return value;
		last.projects = (last.projects as [string, unknown][]).map(([dir, denied]) => [normalize(folder(dir), route.home) ?? dir, denied] as [string, unknown])
			.sort((a, b) => a[0].localeCompare(b[0]));
		return JSON.stringify(parts);
	};
	const simul = (editor: Raw) => {
		fields(editor, "kit_folder");
		if (isMap(editor.adopted_bundles)) for (const record of Object.values(editor.adopted_bundles)) bundleSource(record);
		if (isMap(editor.based_on)) for (const entry of Object.values(editor.based_on)) basedOnEntry(entry);
		const roles = editor.bundle_sources;
		if (isMap(roles)) for (const [id, list] of Object.entries(roles))
			if (Array.isArray(list)) roles[id] = relocateBundleRoles(list, bundle);
		return route.legacyPolicy ? editor : relocateChoices(editor, folder, route.home, identity);
	};
	// Restore keeps each changed top-level field on both sides of an edit. The exact text and Kit guard
	// must apply the same rules to those fields, including the spelling and order of map keys.
	const policy = (raw: Raw) => {
		if (Array.isArray(raw.spheres)) for (const sphere of raw.spheres) sphereRow(sphere);
		if (route.legacyPolicy && isMap(raw.placements)) {
			const placements: Raw = Object.create(null);
			for (const [key, value] of Object.entries(raw.placements)) {
				const next = folder(key);
				if (Object.hasOwn(placements, next)) refuse(`A placement already names ${next}`);
				if (!route.drops.some(drop => drop.path === normalize(next, route.home) && drop.sphere === value)) placements[next] = value;
			}
			raw.placements = placements;
		} else if (isMap(raw.placements)) {
			const placements = relocatePlacements(raw.placements, folder, route.home, why => { collision = why; }, identity);
			if (route.drops.length) for (const key of Object.keys(placements))
				if (route.drops.some(drop => drop.path === normalize(key, route.home) && drop.sphere === placements[key])) delete placements[key];
			raw.placements = placements;
		}
		if (isMap(raw.projects)) raw.projects = projectMap(raw.projects);
		if (isMap(raw.editors) && isMap(raw.editors.simul)) raw.editors.simul = simul(raw.editors.simul);
	};
	const policyText = (text: string) => {
		const doc = document(text, "policy"), before = JSON.stringify(doc.data);
		policy(doc.data);
		return before === JSON.stringify(doc.data) ? text : doc.render();
	};
	const footprint = (value: string) => {
		const [spheres, placements, lists, owner, editors, ...rest] = JSON.parse(value);
		const snapshot: Raw = { spheres, placements, lists, owner, editors, ...(rest.length && { projects: rest[0] }) };
		policy(snapshot);
		return JSON.stringify([snapshot.spheres, snapshot.placements, snapshot.lists, snapshot.owner, snapshot.editors, ...(rest.length ? [sortedProjects(snapshot.projects)] : [])]);
	};
	const effect = (step: Step, digests: ReadonlyMap<string, string>) => {
		switch (step.type) {
			case "move": case "copy": case "publish": case "retire": case "stage-tree": case "publish-bundle":
				fields(step, "from", "to", "stage", "tomb");
				break;
			case "hold-original": case "restore-original":
				if (step.link !== undefined) step.link = link(step.type === "hold-original" ? step.from : step.to, step.link);
				fields(step, "from", "to", "copy", "stage");
				break;
			case "check-staged":
				fields(step, "root", "stagedRoot");
				for (const entry of step.entries) fields(entry, "source", "copy");
				break;
			case "drop-copy": case "mkdir": case "rmdir": case "source-proof": case "source-marker": fields(step, "path", "stage"); break;
			case "hold-folders":
				fields(step, "from", "to");
				for (const folder of step.folders) fields(folder, "path");
				break;
			case "return-folder": fields(step, "from", "to"); break;
			case "file":
				if (step.path === route.policy) {
					step.text = policyText(step.text);
					if (movedPolicy && matches(step.created ?? null, movedPolicy.before)) step.created = movedPolicy.after;
				}
				fields(step, "path");
				break;
			case "patch":
				fields(step, "path");
				if (step.format === "policy") {
					collision = undefined;
					for (const edit of step.edits) {
						const [root, row, field, , overrides, setting] = edit.keys;
						// Replay the old writer's exact selection of fields. Even one extra path
						// changes the digest that an interrupted move has already committed to.
						if (route.legacyPolicy) {
							const leaf = edit.keys.at(-1);
							if (typeof edit.member === "string" && (leaf === "bundles" ||
								(root === "editors" && field === "based_on" && overrides === "overrides" && setting === "bundles")))
								edit.member = bundle(edit.member);
							if (root === "projects" && typeof row === "string") edit.keys[1] = folder(row);
							for (const side of [edit.before, edit.after]) {
								if (edit.keys.length === 1 && root === "projects") side.value = projectMap(side.value);
								else if (leaf === "projects_folder" && typeof side.value === "string") side.value = folder(side.value);
								else if (leaf === "auto_adds") folderRules(side.value);
								else if (leaf === "kit_folder") fields(side, "value");
								else if (leaf === "bundles") paths(side, "value");
								else if (root === "editors" && field === "adopted_bundles") bundleSource(side.value);
								else if (root === "editors" && field === "based_on") basedOnEntry(side.value);
								else if (root === "editors" && field === "bundle_sources" && Array.isArray(side.value))
									side.value = relocateBundleRoles(side.value, bundle);
								else if (edit.sphere) sphereRow(side.value);
							}
							continue;
						}
						const editor = root === "editors" && row === "simul";
						const bundleDelta = editor && field === "based_on" && overrides === "overrides" && setting === "bundles";
						if ((root === "projects" || root === "placements") && typeof row === "string") edit.keys[1] = folder(row);
						if (editor && typeof field === "string") {
							const prefix = choicePrefix(field);
							if (prefix) {
								edit.keys[2] = prefix + folder(field.slice(prefix.length));
								continue; // Only the key holds a path.
							}
						}
						// A list membership edit keeps the bundle path in its member. Its sides hold only true or false.
						if (edit.member !== undefined) {
							if (((root === "spheres" || root === "projects") && field === "bundles") || bundleDelta)
								edit.member = bundle(edit.member);
							continue;
						}
						for (const side of [edit.before, edit.after]) {
							if (!side.present) continue;
							if (edit.sphere !== undefined) sphereRow(side.value);
							else if (edit.keys.length === 1 && typeof root === "string") {
								const raw = { [root]: side.value };
								policy(raw);
								side.value = raw[root];
							} else if (root === "spheres" && typeof field === "string") {
								const sphere = { [field]: side.value };
								sphereRow(sphere);
								side.value = sphere[field];
							} else if (root === "projects") {
								if (edit.keys.length === 2) paths(side.value, "bundles");
								else if (field === "bundles") paths(side, "value");
							} else if (editor) {
								if (edit.keys.length === 2 && isMap(side.value)) side.value = simul(side.value);
								else if (edit.keys.length === 3 && field === "kit_folder") fields(side, "value");
								else if (edit.keys.length === 3 && (field === "adopted_bundles" || field === "based_on" || field === "bundle_sources"))
									simul({ [field]: side.value });
								else if (field === "adopted_bundles" && edit.keys[4] === "source" && typeof side.value === "string")
									side.value = bundle(side.value);
								else if (field === "adopted_bundles") bundleSource(side.value);
								else if (bundleDelta) {
									if (edit.keys.length === 6) paths(side.value, "add", "remove", "order");
									else paths(side, "value");
								} else if (field === "based_on" && edit.keys.length === 5 && overrides === "overrides")
									basedOnEntry({ overrides: side.value });
								else if (field === "based_on") basedOnEntry(side.value);
								else if (field === "bundle_sources" && Array.isArray(side.value)) side.value = relocateBundleRoles(side.value, bundle);
							}
						}
					}
					if (step.policyGuard) {
						const guard = step.policyGuard;
						if (guard.kind === "kit") {
							guard.before = footprint(guard.before);
							guard.after = footprint(guard.after);
						} else if (guard.kind === "list") {
							guard.before = listGuard(guard.before);
							guard.after = listGuard(guard.after);
						}
						if (guard.kind !== "list" && typeof guard.key === "string") guard.key = bundle(guard.key);
					}
					for (const image of [step.exact, step.reverseText]) if (image) {
						image.text = policyText(image.text);
						image.digest = digests.get(image.digest) ?? image.digest;
					}
					if (step.nextDigest) step.nextDigest = digests.get(step.nextDigest) ?? step.nextDigest;
					if (step.templateDigest) step.templateDigest = digests.get(step.templateDigest) ?? step.templateDigest;
					if (movedPolicy && matches(step.staged ?? null, movedPolicy.before)) step.staged = movedPolicy.after;
					// Only a verified policy publication can carry a pending unlink or rename to a new inode.
					if (movedPolicy && !sameNode(movedPolicy.after, movedPolicy.before)) {
						for (const slot of ["removing", "replacing"] as const) {
							if (!sameNode(step[slot], movedPolicy.before)) continue;
							const { dev, ino, birth } = movedPolicy.after;
							step[slot] = { dev, ino, birth };
						}
					}
					if (collision) step.unsafe = `${collision}. Edit the spheres file by hand.`;
				}
				for (const deploy of [step.deploy, step.sourceRollback]) if (deploy) {
					fields(deploy, "target", "source");
					config(deploy.config);
					deploy.before = digests.get(deploy.before) ?? deploy.before;
					if (deploy.expected) deploy.expected = digests.get(deploy.expected) ?? deploy.expected;
				}
				break;
			case "deploy":
				if (step.expected) step.expected = digests.get(step.expected) ?? step.expected;
				step.before = digests.get(step.before) ?? step.before;
				fields(step, "source", "target"); config(step.config);
				break;
			case "backup": fields(step, "source", "target"); break;
			case "chez-add": case "chez-forget": fields(step, "target", "source", "backup"); config(step.config); break;
			case "link":
				// A removed item link has no live target to relocate. Undo restores its exact spelling.
				if (!step.original) step.target = link(step.path, step.target);
				fields(step, "path");
				config(step.stow);
				break;
			case "secret-file": fields(step, "path"); break;
			case "secret-ref":
				fields(step, "path");
				// Undo gets the removed value back from the store, with this host's key.
				for (const side of [step.before, step.after]) if (side.kind === "plain") {
					fields(side, "key");
					fields(side.source.sops, "store");
				}
				break;
			case "stow-check":
				config(step.config);
				for (const row of step.links) {
					row.target = link(row.path, row.target);
					fields(row, "path");
				}
				break;
			// A step this leaves behind names the old folder: refuse the move instead.
			default: refuse(`Kit cannot move the record of a ${(step satisfies never as Step).type} step`);
		}
	};
	const summary = (value: unknown) => {
		if (!isMap(value)) return;
		if (isMap(value.bundles)) value.bundles = Object.fromEntries(Object.entries(value.bundles).map(([key, count]) => [at(key), count]));
		if (Array.isArray(value.projects)) for (const project of value.projects) {
			if (!isMap(project)) continue;
			fields(project, "path");
			paths(project, "bundles");
			if (Array.isArray(project.cells)) for (const cell of project.cells) fields(cell, "path", "bundle", "shadowedBy", "loadedFrom");
		}
	};
	const journal = (j: Journal) => {
		const { plan } = j, digests = new Map<string, string>();
		const steps = [...plan.steps, ...j.inverse];
		if (j.returnFrom) steps.push(...j.returnFrom.steps, ...j.returnFrom.inverse);
		// The two receipts carry the exact policy images. Derive digests from
		// those images, never from an unproved live policy after the move.
		for (const step of steps) {
			if (step?.type !== "patch" || step.format !== "policy") continue;
			for (const image of [step.exact, step.reverseText]) if (image) digests.set(hash(image.text), hash(policyText(image.text)));
		}
		for (const step of steps) if (step) effect(step, digests);
		for (const access of plan.access) {
			fields(access, "path");
			const { owner } = access;
			fields(owner, "base", "physical", "git");
			if ("enrollment" in owner) enrollment(owner.enrollment);
			else config(owner.checkConfig);
		}
		const attachment = /^(?:undo-)?(?:attach|detach)-bundle$/.test(plan.op);
		if (attachment && plan.destination) plan.destination = bundle(plan.destination);
		else fields(plan, "destination");
		if (plan.folderRefs) {
			plan.folderRefs = Object.fromEntries(Object.entries(plan.folderRefs).map(([root, refs]) => [at(root), refs.map(ref => {
				const [a, b, c] = JSON.parse(ref);
				return JSON.stringify(a === "placement" ? [a, folder(b), c] : [a, b, folder(c)]);
			})]));
		}
		sphereRow(plan.proposal?.sphere);
		sphereRow(plan.proposal?.adjustment?.inherited);
		paths(plan.proposal?.adjustment?.overrides?.bundles, "add", "remove", "order");
		fields(plan.proposal?.summary, "project");
		for (const scope of [plan.proposal?.scope, plan.proposal?.gitScope]) {
			for (const source of scope?.sources ?? []) if (source.setting === "bundles") fields(source, "path");
		}
		for (const change of plan.proposal?.sourceChanges ?? []) {
			fields(change, "project");
			if (change.setting === "bundles") fields(change, "path");
		}
		for (const order of plan.proposal?.sourceOrders ?? []) {
			fields(order, "project");
			if (order.setting === "bundles") paths(order, "before", "after");
		}
		const active = plan.proposal?.summary?.active;
		if (active) plan.proposal!.summary!.active = active.map(([name, file]) => [name, at(file)] as const);
		fields(plan.kitFolder, "path", "source", "portable");
		paths(plan.kitFolder, "missing");
		fields(plan.shelfRelocation, "from", "to");
		for (const row of plan.shelfRelocation?.nodes ?? []) fields(row, "path");
		fields(plan.secret?.item, "path");
		fields(plan.secret?.keychain, "keychain");
		for (const image of Object.keys(j.git?.images ?? {})) fields(j.git!.images, image);
		fields(plan.source, "bundle", "original");
		for (const row of plan.source?.files ?? []) fields(row, "mine", "theirs");
		for (const row of plan.selection ?? []) {
			if (attachment) row.path = bundle(row.path);
			else fields(row, "path");
		}
		for (const row of plan.changes ?? []) {
			fields(row, "project");
			for (const item of row.items) fields(item, "path", "shadowedBy");
		}
		paths(plan.reach, "copies", "attachments");
		for (const row of plan.reach?.projects ?? []) {
			fields(row, "path");
			for (const cell of row.cells) fields(cell, "path");
		}
		summary(plan.before);
		summary(plan.after);
		fields(j.request, "path", "projectFolder");
		if (attachment && j.request?.destination) j.request.destination = bundle(j.request.destination);
		else fields(j.request, "destination");
		sphereRow(j.request?.adjusted);
		if (Array.isArray(j.request?.seeds)) for (const sphere of j.request.seeds) sphereRow(sphere);
		paths(j, "keptFolders");
		if (Array.isArray(j.request?.projects)) j.request.projects = j.request.projects.map(folder);
		if (Array.isArray(j.request?.inProjects)) j.request.inProjects = j.request.inProjects.map(folder);
		for (const item of j.request?.items ?? []) fields(item, "path");
		fields(j, "checkedProject");
		for (const notice of j.retained ?? []) fields(notice, "path");
	};
	return { journal, consent };
}

function consentFile(ctx: LocalState, key: string) {
	if (key === "consent") return ctx.consent;
	if (!/^consent-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\.json$/.test(key)) refuse("Invalid Kit consent receipt");
	return path.join(ctx.dir, key);
}

function readConsent(file: string) {
	const info = stat(file);
	if (!info?.isFile() || info.uid !== BigInt(process.getuid!()) || (info.mode & 0o077n) !== 0n) refuse(`Kit consent is not private: ${file}`);
	const raw = JSON.parse(readText(file));
	if (!isMap(raw)) refuse(`Invalid Kit consent: ${file}`);
	return raw;
}

export function kitMoveReceipts(ctx: LocalState, route: Route): KitReceipt[] {
	const rebase = relocation(route), receipts: KitReceipt[] = [];
	for (const j of entries(ctx)) {
		// A review draft has no disk effects. It cannot require a repair during Move.
		if (j.phase === "planned" && !j.parent) continue;
		const before = JSON.stringify(j);
		rebase.journal(j);
		if (before !== JSON.stringify(j)) receipts.push({ key: j.plan.id, digest: hash(before) });
	}
	const keys = stat(ctx.dir) ? fs.readdirSync(ctx.dir).filter(key => key.startsWith("consent-") && key.endsWith(".json")) : [];
	if (stat(ctx.consent)) keys.push("consent");
	for (const key of keys) {
		const value = readConsent(consentFile(ctx, key)), before = JSON.stringify(value);
		rebase.consent(value);
		if (before !== JSON.stringify(value)) receipts.push({ key, digest: hash(before) });
	}
	return receipts.sort((a, b) => a.key.localeCompare(b.key));
}

/** Replay each receipt once, even if the process stops after its rename. `proofs`: every policy evidence that an
 * interrupted run can have prepared a receipt with. A save of the spheres file between the two runs changes which one
 * a new receipt takes, never what an already prepared digest says. */
export function rebaseKitReceipts(ctx: LocalState, route: Route, planned: KitRelocation, currentPolicy: NodeEvidence,
	proofs: readonly NodeEvidence[], prepared: Record<string, string>, mark: (key: string, digest: string) => void, written: (key: string) => void) {
	if (planned.receiptAliases) route = { ...route, receiptAliases: planned.receiptAliases };
	for (const row of planned.receipts) {
		const consent = row.key.startsWith("consent");
		const file = consent ? consentFile(ctx, row.key) : journalPath(ctx, row.key);
		const value = consent ? readConsent(file) : load(ctx, row.key);
		const digest = hash(JSON.stringify(value));
		if (digest === prepared[row.key]) continue;
		if (digest !== row.digest) refuse(`The Kit receipt changed: ${file}`);
		const rebased = (policy: NodeEvidence) => {
			const next = structuredClone(value), rebase = relocation(route, { before: planned.policy, after: policy });
			if (consent) rebase.consent(next as Raw); else rebase.journal(next as Journal);
			return { next, digest: hash(JSON.stringify(next)) };
		};
		const want = prepared[row.key];
		let found = rebased(currentPolicy);
		for (let i = 0; want && found.digest !== want && i < proofs.length; i++) found = rebased(proofs[i]);
		if (want && found.digest !== want) refuse(`The move no longer proves the Kit receipt: ${file}`);
		mark(row.key, found.digest);
		save(file, found.next);
		written(row.key);
	}
}
