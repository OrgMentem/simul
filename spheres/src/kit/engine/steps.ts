import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { isMap, spheresFileFrom, type Raw } from "../../spheres-file";
import { itemMatches, type Item } from "../../plan";
import { draftPolicy, type ListReach } from "../deny";
import { ruleOverlayProblem } from "../deny-policy";
import { applyArgs, addArgs, chez, forgetArgs, lastWrite, managed, plainEntry, type ChezmoiConfig } from "../owners/chezmoi";
import { checkStowLinks, stowOne, type StowConfig, type StowLink } from "../owners/stow";
import type { Owner } from "../owners/index";
import { copyTree, evidence, exists, hash, matches, mode, plainPath, publishText, readBytes, readText, real, refuse, renameNew, stat, sync, tree, type NodeEvidence } from "./disk";
import { document, patch, type Edit, type Format } from "./fields";
import { runFolderStep, sameInode, type FolderStep } from "./folder-steps";

export interface Access { path: string; use: "item" | "policy" | "learned" | "create"; owner: Owner }
export interface Plan { version: 1; id: string; op: string; access: Access[]; steps: Step[]; warnings: string[]; before: unknown; after: unknown; reach?: ListReach;
	refreshRename?: { after: number; through: number }; kitFolder?: { path: string; source?: string; portable?: string; convert?: boolean; missing?: string[]; consent?: boolean;
		identity?: Pick<NodeEvidence, "dev" | "ino" | "birth"> };
	shelfRelocation?: { from: string; to: string; nodes: { path: string; item: NodeEvidence; copy?: NodeEvidence }[] };
	selection?: { kind: string; path: string; name: string }[]; destination?: string;
	changes?: { project: string; items: { kind: string; name: string; path: string; before: string; after: string; shadowedBy?: string }[] }[] }
interface Deploy { config: ChezmoiConfig; target: string; source: string; before: string; expected?: string }
export interface PolicyGuard { kind: "list" | "bundle" | "kit"; key: string; before: string; after: string; item?: Item; touchesReferences?: boolean }

export function policyFootprint(data: Raw, guard: Omit<PolicyGuard, "before" | "after">) {
	const { kind, key, item, touchesReferences } = guard;
	const home = os.homedir(), parsed = draftPolicy(spheresFileFrom(JSON.parse(JSON.stringify(data)), home), home);
	if (!parsed.present) refuse("The policy is not a version 2 spheres file");
	if (kind === "kit") return JSON.stringify([data.spheres, data.placements, data.lists, data.owner, data.editors]);
	if (kind === "bundle") return JSON.stringify(parsed.spheres.filter(sphere => sphere.bundles.includes(key)).map(sphere => sphere.name).sort());
	const list = parsed.lists[key];
	const relevant = new Set([key]);
	if (item) for (const [name, list] of Object.entries(parsed.lists))
		if (list.items.some(text => itemMatches(text, item))) relevant.add(name);
	const listState = [...relevant].sort().map(name => [name, parsed.lists[name]?.restricted ?? null]);
	const global = listState.some(([, restricted]) => restricted === true);
	const refs = parsed.spheres.flatMap(({ name, allow, deny, settings }) => {
		const allowed = allow.filter(n => relevant.has(n)), denied = deny.filter(n => relevant.has(n));
		return global || allowed.length || denied.length ? [[name, allowed, denied, item?.kind === "rule" &&
			Array.isArray(settings.disabledExtensions) && settings.disabledExtensions.includes(`rule:${item.id}`)]] : [];
	});
	return JSON.stringify([listState, refs.sort((a, b) => String(a[0]).localeCompare(String(b[0]))), touchesReferences ? list?.items : undefined]);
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
	const footprint = (image: string) => {
		const parts = JSON.parse(image), [spheres, placements, , , editors] = parts;
		for (const sphere of spheres) {
			if (sphere.name === old) { sphere.name = name; delete sphere.from; }
			if (Array.isArray(sphere.also_use)) sphere.also_use = sphere.also_use.map(rename);
		}
		if (isMap(placements)) for (const key of Object.keys(placements)) placements[key] = rename(placements[key]);
		const editor = editors?.simul;
		if (editor) {
			for (const bundle of Object.values(editor.adopted_bundles ?? {})) if (isMap(bundle) && bundle.sphere === old) bundle.sphere = name;
			const kept = `pattern-kept:${old}`;
			if (Object.hasOwn(editor, kept)) { editor[`pattern-kept:${name}`] = editor[kept]; delete editor[kept]; }
		}
		return JSON.stringify(parts);
	};
	const edits = step.edits.map(edit => {
		const keys = edit.keys.map(key => typeof key !== "string" && key.sphere === old ? { sphere: name } : key);
		const side = (v: typeof edit.before) => {
			if (v.value === record) return { ...v, value: { ...record, sphere: name } };
			if (keys.at(-1) === "also_use" && Array.isArray(v.value)) return { ...v, value: v.value.map(rename) };
			return v;
		};
		return { ...edit, keys, before: side(edit.before), after: side(edit.after) };
	});
	return { ...step, edits, policyGuard: { ...guard, before: footprint(guard.before), after: footprint(guard.after) } };
}
interface PatchText { digest: string; text: string }
type Scratch = Pick<NodeEvidence, "dev" | "ino" | "birth">;
export type Step = FolderStep
	| ({ type: "move" } & Move)
	| ({ type: "copy"; stage: string } & Move)
	| ({ type: "publish"; stage: string; staged?: NodeEvidence } & Move)
	| ({ type: "retire"; stage: string; tomb: string; published?: NodeEvidence } & Move)
	| { type: "mkdir"; path: string; stage: string; created?: NodeEvidence }
	| { type: "rmdir"; path: string; created: NodeEvidence }
	| { type: "patch"; path: string; format: Format; edits: Edit[]; create?: boolean; remove?: boolean; deploy?: Deploy; nextDigest?: string; policyGuard?: PolicyGuard; restoreDigest?: string; staged?: NodeEvidence; exact?: PatchText; reverseText?: PatchText; scratch?: Scratch }
	| ({ type: "deploy" } & Deploy)
	| { type: "backup"; source: string; target: string; item: NodeEvidence }
	| { type: "chez-add"; config: ChezmoiConfig; target: string; source: string; targetDigest: string; manifest?: string; backup?: string }
	| { type: "chez-forget"; config: ChezmoiConfig; target: string; source: string; manifest: string; targetDigest: string; backup?: string }
	| { type: "file"; path: string; text: string; create: boolean; created?: NodeEvidence; scratch?: Scratch }
	| { type: "stow-check"; config: StowConfig; links: StowLink[] }
	| { type: "link"; path: string; target: string; create: boolean; stow?: StowConfig; attachment?: true };

function changed(...paths: string[]): never {
	refuse(`The disk does not match the operation at ${paths.join(", ")}`, "Keep the disk as it is", "Open in editor");
}

export function located(from: string, to: string, item: NodeEvidence): string | null {
	if (matches(evidence(from), item)) return from;
	for (const dir of new Set([path.dirname(from), path.dirname(to)])) {
		if (!exists(dir)) continue;
		for (const name of fs.readdirSync(dir)) {
			const file = path.join(dir, name), info = stat(file);
			if (info && String(info.dev) === item.dev && String(info.ino) === item.ino && matches(evidence(file), item)) return file;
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

export function clearWriteScratch(temp: string, step: Extract<Step, { type: "file" | "patch" }>) {
	const info = stat(temp);
	if (!info) return;
	const prepared = step.type === "file" ? step.created : step.staged, owned = prepared ?? step.scratch;
	// Only the empty, private slot can exist before the allocation receipt.
	if (!info.isFile() || info.nlink !== 1n || (owned ? !sameInode(temp, owned)
		: info.size !== 0n || info.uid !== BigInt(process.getuid!()) || (info.mode & 0o077n) !== 0n)
		|| (prepared && !matches(evidence(temp), prepared))) changed(temp);
	fs.unlinkSync(temp);
	sync(path.dirname(temp));
}

export function runStep(step: Step, resumed: boolean, temp: string, fds: number[], prepare: (next: Step) => void,
	staged: (point?: "scratch-allocated" | "scratch-written") => void): Step | null {
	const writesLink = step.type === "link" || (step.type === "hold-original" || step.type === "restore-original") && step.link !== undefined;
	for (const file of stepPaths(step)) plainPath(writesLink ? path.dirname(file) : file);
	switch (step.type) {
		case "move": {
			const { from, to, item } = step;
			const at = located(from, to, item);
			if (!at) changed(from, to);
			if (at === to) { if (!resumed) changed(from, to); return inverseMove(step, item); }
			if (exists(to)) changed(at, to);
			renameNew(at, to);
			return inverseMove(step, item);
		}
		case "copy": {
			const { from, to, stage, item } = step;
			const at = located(from, to, item);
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
		case "retire": {
			const { from, to, tomb, item } = step;
			const copied = evidence(to);
			if (!copied || !step.published || !matches(copied, step.published)) changed(from, to);
			if (!exists(tomb)) {
				const at = located(from, to, item);
				if (!at) changed(from, to);
				renameNew(at, tomb);
			} else if (!resumed || !matches(evidence(tomb), item) || exists(from)) changed(from, tomb);
			return inverseMove(step, copied);
		}
		case "mkdir": {
			if (resumed && step.created && matches(evidence(step.path), step.created))
				return { type: "rmdir", path: step.path, created: step.created };
			if (exists(step.path)) changed(step.path);
			if (!exists(step.stage)) fs.mkdirSync(step.stage, { mode: 0o700 });
			else if (!resumed || !stat(step.stage)?.isDirectory() || fs.readdirSync(step.stage).length) changed(step.stage);
			const created = evidence(step.stage)!;
			prepare({ ...step, created });
			renameNew(step.stage, step.path);
			return { type: "rmdir", path: step.path, created };
		}
		case "rmdir": {
			const current = evidence(step.path);
			if (current === null && resumed) return null;
			if (!matches(current, step.created)) refuse(`The new bundle or parent is not empty: ${step.path}`, "Keep the disk as it is", "Open in editor");
			fs.rmdirSync(step.path);
			sync(path.dirname(step.path));
			return null;
		}
		case "patch": {
			const original = step;
			for (let attempt = 0; attempt < 3; attempt++) {
				let step = original;
				const info = stat(step.path);
				if (!info && step.remove && resumed) return null;
				if (!info && !step.create) changed(step.path);
				const baseline = info ? readText(step.path) : undefined;
				const doc = document(baseline ?? '{"mcpServers":{}}', step.format);
				step = renamedAdoptionUndo(step, doc.data);
				const guard = step.policyGuard;
				const footprint = guard && policyFootprint(doc.data, guard);
				const side = patch(doc.data, step.edits, step.path);
				if (guard && footprint !== (side === "before" ? guard.before : guard.after))
					refuse(`The policy reach changed for ${guard.key}: ${step.path}`, "Make a new plan", "Open in editor");
				if (side === "after" && !resumed) changed(step.path);
				let nextDigest = step.nextDigest;
				let reverseText = step.reverseText;
				if (side === "after" && step.deploy && hash(baseline!) !== nextDigest) changed(step.path, step.deploy.target);
				if (side === "before") {
					if (step.restoreDigest && hash(baseline!) !== step.restoreDigest) changed(step.path);
					if (step.deploy) {
						if (plainEntry(step.deploy.config, step.deploy.target).source !== step.path) changed(step.path, step.deploy.target);
						if (hash(baseline!) !== step.deploy.before) changed(step.path);
						lastWrite(step.deploy.config, step.deploy.target, Buffer.from(baseline!));
					}
					if (step.remove && Object.keys(doc.data).length === 1 && Object.keys(doc.data.mcpServers as object).length === 0) {
						if (readText(step.path) !== baseline) continue;
						fs.unlinkSync(step.path); sync(path.dirname(step.path));
					} else {
						const candidate = step.exact && baseline !== undefined && step.exact.digest === hash(baseline)
							? step.exact.text : doc.render();
						reverseText = baseline === undefined ? undefined : { digest: hash(candidate), text: baseline };
						if (step.format === "policy") {
							const result = spheresFileFrom(JSON.parse(candidate), os.homedir());
							if (!result.present || result.problems.length) refuse(`The policy edit is invalid: ${step.path}`);
							if (guard?.kind === "list") {
								const issue = ruleOverlayProblem(result, guard.key);
								if (issue) refuse(issue);
							}
						}
						if (resumed) clearWriteScratch(temp, step);
						if (!publishText(step.path, temp, candidate, baseline, info ? mode(info) : 0o600, stagedFile => {
							staged("scratch-written");
							if (step.deploy) nextDigest = reverseText?.digest ?? hash(candidate);
							prepare({ ...step, nextDigest, reverseText, staged: evidence(stagedFile)! });
							staged();
						}, fd => {
							staged("scratch-allocated");
							prepare({ ...step, staged: undefined, scratch: scratchInode(fd) });
						})) continue;
					}
				}
				const edits = step.edits.map(e => ({ ...e, before: e.after, after: e.before }));
				return { ...step, edits, create: false, remove: step.create, nextDigest: undefined, staged: undefined, scratch: undefined, exact: reverseText, reverseText: undefined,
					policyGuard: guard && { ...guard, before: guard.after, after: guard.before },
					deploy: step.deploy && { ...step.deploy, before: nextDigest! } };
			}
			refuse(`The file keeps changing during Apply: ${step.path}`, "Retry when the other editor is idle");
		}
		case "deploy": {
			const source = readBytes(step.source), target = readBytes(step.target), desired = hash(source);
			if (step.expected !== desired || plainEntry(step.config, step.target).source !== step.source) changed(step.source, step.target);
			if (hash(target) !== step.before && hash(target) !== desired) changed(step.source, step.target);
			if (hash(target) !== desired) {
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
		case "file": {
			const before = exists(step.path) ? readText(step.path) : undefined;
			if (step.create && before === undefined) {
				if (resumed) clearWriteScratch(temp, step);
				publishText(step.path, temp, step.text, undefined, 0o600, stagedFile => {
					if (!step.scratch || !sameInode(stagedFile, step.scratch)) changed(stagedFile);
					step = { ...step, created: evidence(stagedFile)! };
					prepare(step);
				}, fd => {
					staged("scratch-allocated");
					step = { ...step, created: undefined, scratch: scratchInode(fd) };
					prepare(step);
				});
			} else if (!step.create && before === step.text && step.created && matches(evidence(step.path), step.created)) {
				fs.unlinkSync(step.path); sync(path.dirname(step.path));
			} else if (!resumed || (step.create ? !step.created || !matches(evidence(step.path), step.created) : before !== undefined)) changed(step.path);
			return { ...step, create: !step.create, scratch: undefined };
		}
		case "stow-check":
			checkStowLinks(step.config, step.links, fds, true);
			return null;
		case "link": {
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
	mkdir(dir: string) {
		if (this.made.has(dir)) return;
		const info = stat(dir);
		if (info?.isDirectory()) return;
		if (info) refuse(`Not a directory: ${dir}`);
		this.mkdir(path.dirname(dir));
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
