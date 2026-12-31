/**
 * Recent changes on this host, from the journal. A change stays open to Undo until something closes it (`done`).
 * An older one can be undone only when no later change touched what it touched; in a list, that is the same member.
 * `proveSteps` checks every step of a change or of its Undo against the disk before the first write, so it runs whole
 * or changes nothing.
 */
import * as fs from "node:fs";
import * as path from "node:path";
import { hasBasedOnPolicy, prepareBasedOn, resolveBasedOn } from "../../based-on";
import { isMap, kitItemName, parseSpheresFile, type Raw } from "../../spheres-file";
import { itemMatches } from "../../plan";
import { RULE_ITEMS } from "../deny-policy";
import { entries, type Journal } from "../journal";
import type { LocalState } from "../owners/index";
import { installedOmpVersion } from "../omp-host";
import { projectFolders, projectSources } from "../project-sources";
import type { KitScan } from "../scan";
import { checkHeldFolders, checkReturnedFolder, checkSourceMarker, checkedPatch, folderMode, located, policyFootprint, policySphereIds, stepPaths, type Plan, type Step } from "./steps";
import { isLink, sameInode } from "./folder-steps";
import { diskSkills, fingerprint } from "../source-files";
import { equal, evidence, exists, hash, KitRefusal, matches, nodeId, readBytes, readText, real, sameNode, stat, under } from "./disk";
import { document, get, patch, sphereRow, value, type Edit, type Key } from "./fields";
import { ignored, policyMembershipEdits } from "./plan";
import { canonicalSpheresFile } from "../../anchors";
import { reachSpheres } from "../source-cli";

export const HISTORY_LIMIT = 10;

/** The disk, the spheres file or a later change no longer lets this change be undone as it was. */
export class ChangedSince extends KitRefusal {}
/** What the Undo needs is gone (an emptied Trash, a collected generation): the change is not offered. */
export class RestoreGone extends KitRefusal {}
/** An older change of this kind has steps that only the newest change proves safe to run. */
export class NewestOnly extends KitRefusal {}
/** A folder that the Undo writes does not allow it. */
export class NoAccess extends KitRefusal {}

/** Order by the time a change was applied. A journal from an earlier version has only its draft's time. */
const when = (j: Journal) => j.appliedAt ?? j.createdAt ?? 0;

/** The list a policy edit of a list change writes: its members, its rule members, or the list it creates. */
function editedList({ keys }: Edit): { list: string; part: "items" | "rules" | "list" } | undefined {
	if (keys[0] === "lists" && typeof keys[1] === "string") return { list: keys[1], part: keys.length === 2 ? "list" : "items" };
	if (keys[0] === "editors" && keys[1] === "simul" && keys[2] === RULE_ITEMS && typeof keys[3] === "string") return { list: keys[3], part: "rules" };
}

/** The members of the list that a creating edit (or its Undo) holds. */
function createdMembers({ before, after }: Edit): string[] {
	const list = after.value ?? before.value;
	return isMap(list) && Array.isArray(list.items) ? list.items.filter(member => typeof member === "string") : [];
}

interface Footprint { files: string[]; keys: Key[][]; policy: boolean; members?: Set<string> }

/** The files and spheres-file keys a change wrote. `policy`: it wrote the whole spheres file. `members`: the list
 * members a list change wrote. */
function footprint(ctx: LocalState, steps: readonly Step[]): Footprint {
	const files: string[] = [], keys: Key[][] = [];
	// A policy link that no longer resolves is still the spheres file.
	let policy = ctx.policy;
	try { policy = real(ctx.policy); }
	catch (error) { if (!(error instanceof KitRefusal) && (error as NodeJS.ErrnoException).code !== "ELOOP") throw error; }
	// A change to a list for one item: a cell's deny or allow, Other list, New list.
	const members = steps.some(step => step.type === "patch" && step.policyGuard?.kind === "list") ? new Set<string>() : undefined;
	let whole = false;
	for (const step of steps) {
		if (step.type === "source-proof" || step.type === "check-staged" || step.type === "stow-check") continue;
		if (step.type === "patch" && step.format === "policy") {
			for (const edit of step.edits) {
				keys.push(edit.sphere === undefined ? edit.keys : [...edit.keys, { sphere: edit.sphere }]);
				const at = members && editedList(edit);
				if (!at) continue;
				for (const member of at.part === "list" ? createdMembers(edit) : [edit.member!]) members!.add(`${at.list}\0${member}`);
			}
			continue;
		}
		// A deployment of the spheres file from its source writes what its patch's keys name.
		if (step.type === "deploy" && (step.target === policy || step.target === ctx.policy)) continue;
		for (const file of stepPaths(step)) {
			if (file === policy || file === ctx.policy) whole = true;
			else files.push(file);
		}
	}
	return { files, keys, policy: whole, members };
}

/** Whether `a` starts with every key of `b`; a sphere row is its sphere's name. */
const prefix = (a: Key[], b: Key[]) => b.every((key, i) => {
	const other = a[i];
	return typeof key === "string" || typeof other !== "object" ? other === key : other.sphere === key.sphere;
});

const sharesFile = (a: Footprint, b: Footprint) => a.files.some(file => b.files.some(other => under(file, other) || under(other, file)));

function overlaps(a: Footprint, b: Footprint) {
	if (sharesFile(a, b)) return true;
	if (a.policy && (b.policy || b.keys.length) || b.policy && a.keys.length) return true;
	return a.keys.some(keys => b.keys.some(other => prefix(keys, other) || prefix(other, keys)));
}

/** What a later change wrote over earlier ones. A Shelf that moved with the Kit folder keeps its items: their Undo
 * follows them (`shelfUndo`). */
function written(ctx: LocalState, plan: Pick<Plan, "op" | "steps" | "shelfRelocation">) {
	const out = footprint(ctx, plan.steps);
	const moved = plan.op === "setup-folder" ? plan.shelfRelocation?.from : undefined;
	if (moved) out.files = out.files.filter(file => !under(file, moved) && !under(moved, file));
	return out;
}

/**
 * The changes applied after `j`. `conflict`: the newest that wrote what `j` wrote, so `j` cannot be undone. Two list
 * changes conflict only on the same member. `related`: the newest that wrote near it, to name when the check of the
 * steps refuses.
 */
export function laterChange(ctx: LocalState, j: Journal, all: Journal[] = [...entries(ctx)]) {
	const later = all.filter(other => other.plan.id !== j.plan.id && !other.parent && when(other) >= when(j)
		&& (other.phase === "done" || other.phase === "pending" || other.phase === "kept"))
		.sort((a, b) => when(b) - when(a));
	const mine = footprint(ctx, j.plan.steps);
	let related: Journal | undefined;
	const conflict = later.find(other => {
		const theirs = written(ctx, other.plan);
		if (!overlaps(mine, theirs)) return false;
		related ??= other;
		if (!mine.members || !theirs.members) return true;
		return sharesFile(mine, theirs) || [...mine.members].some(member => theirs.members!.has(member));
	});
	return { newest: later.length === 0, conflict, related };
}

const strings = (value: unknown) => Array.isArray(value) ? value.filter(member => typeof member === "string") : [];

/** The rule members that Kit writes beside the lists (`editors.simul`), by list name. */
function ruleOverlay(data: Raw) {
	const simul = isMap(data.editors) ? data.editors.simul : undefined;
	const overlay = isMap(simul) ? simul[RULE_ITEMS] : undefined;
	return isMap(overlay) ? overlay : undefined;
}

/**
 * Drops from both copies each list that decides only for others: it is not restricted or allowed, the change did not
 * write it, and no sphere or project entry that uses it uses a list that the change wrote. Such a list has no part in
 * what the Undo gives back.
 */
function dropOtherLists(copies: Raw[], made: ReadonlySet<string>) {
	const rows = (data: Raw) => data.spheres as Raw[];
	const entries = (data: Raw) => Object.entries(isMap(data.projects) ? data.projects : {}) as [string, Raw][];
	const users = (list: string) => copies.flatMap(data => [
		...rows(data).filter(row => strings(row.deny).includes(list) || strings(row.allow).includes(list)).map(row => String(row.name)),
		...entries(data).filter(([, entry]) => strings(entry?.deny).includes(list)).map(([folder]) => folder)]);
	const mine = new Set([...made].flatMap(users));
	const names = new Set(copies.flatMap(data => Object.keys(isMap(data.lists) ? data.lists : {})));
	for (const list of names) {
		if (made.has(list) || users(list).some(user => mine.has(user)) || copies.some(data =>
			(data.lists as Raw | undefined)?.[list] !== undefined && ((data.lists as Record<string, Raw>)[list]?.restricted === true)
			|| rows(data).some(row => strings(row.allow).includes(list)))) continue;
		for (const data of copies) {
			delete (data.lists as Raw | undefined)?.[list];
			delete ruleOverlay(data)?.[list];
			for (const row of [...rows(data), ...entries(data).map(([, entry]) => entry)])
				if (strings(row?.deny).includes(list)) row.deny = strings(row.deny).filter(name => name !== list);
		}
	}
}

/**
 * The Undo of a list change after its list got other members or keys: it takes back only its own member. A list that
 * it created goes only while it is exactly as the change made it, its rule members too; else the list and the
 * attachments stay. An attachment to an older list stays while that list holds later members. A sphere based on a
 * template keeps its own override. Refuses when the same member, a restricted flag, a pattern that matches the item or
 * an attachment changed. While its lists are as it made them, the step is as it was, and Undo restores the old bytes.
 */
export function rebaseListUndo(steps: Step[], home: string): Step[] {
	return steps.map(step => {
		if (step.type !== "patch" || step.format !== "policy" || step.policyGuard?.kind !== "list") return step;
		const guard = step.policyGuard, item = guard.item;
		// A spheres file that chezmoi deploys proves the whole file: only the exact Undo can run.
		if (!item || !step.exact || step.deploy || !stat(step.path)) return step;
		const now = document(readText(step.path), "policy").data;
		const prior = document(step.exact.text, "policy").data;
		// The file as the change left it: its own edits on the bytes it replaced.
		const left = structuredClone(prior);
		try { patch(left, step.edits.map(edit => ({ ...edit, before: edit.after, after: edit.before })), step.path); }
		catch (error) { if (error instanceof KitRefusal) return step; throw error; }
		const made = new Map<string, Set<string>>();
		/** The override entries that the change wrote for a sphere based on a template. */
		const overridden = new Set<string>();
		for (const edit of step.edits) {
			const [root, row, key, sphere, , field] = edit.keys;
			// Say which sphere went away before a changed set of list holders hides the reason.
			if (root === "spheres" && typeof row === "object") sphereRow(now.spheres, row.sphere);
			if (root === "editors" && key === "based_on" && typeof sphere === "string") {
				sphereRow(now.spheres, sphere);
				overridden.add(`${sphere}\0${String(field)}\0${edit.member}`);
			}
			// An attachment is part of the change too, also when the list held the item already.
			if ((root === "spheres" || root === "projects") && edit.member !== undefined && !made.has(edit.member)) made.set(edit.member, new Set());
			const at = editedList(edit);
			if (!at) continue;
			const own = made.get(at.list) ?? new Set<string>();
			made.set(at.list, own);
			if (at.part !== "list") own.add(edit.member!);
			else for (const member of createdMembers(edit)) own.add(member);
		}
		const view = (data: Raw, list: string) => {
			const found = isMap(data.lists) ? data.lists[list] : undefined, entry = isMap(found) ? found : undefined;
			const overlay = ruleOverlay(data)?.[list];
			return { entry, restricted: entry?.restricted === true, items: strings(entry?.items), rules: strings(overlay) };
		};
		// The exact Undo can run while the lists and what decides the item are as the change left them.
		if ([...made.keys()].every(list => equal(view(now, list), view(left, list))) && policyFootprint(now, guard) === guard.before) return step;
		const changed = (): never => { throw new ChangedSince(`The lists that decide ${item.id} changed since Kit's change with ${guard.key}`); };
		/** The lists that stay, with their attachments: they hold what the change did not write. */
		const kept = new Set<string>();
		const normal = structuredClone(now);
		for (const [list, own] of made) {
			const a = view(now, list), b = view(left, list);
			if (!a.entry || !b.entry || a.restricted !== b.restricted) changed();
			const decides = (members: string[]) => members.filter(member => own.has(member) || itemMatches(member, item)).sort();
			if (!equal(decides(a.items), decides(b.items)) || !equal(decides(a.rules), decides(b.rules))) changed();
			const created = !isMap(prior.lists) || !Object.hasOwn(prior.lists, list);
			if (created ? !equal(a.entry, b.entry) || !equal(a.rules, b.rules)
				: a.items.some(member => !b.items.includes(member)) || a.rules.some(member => !b.rules.includes(member))) kept.add(list);
			view(normal, list).entry!.items = b.items;
			const overlay = ruleOverlay(normal);
			if (overlay && Object.hasOwn(overlay, list)) overlay[list] = b.rules;
		}
		// With the other members as the change left them, the lists must decide the item as they did then.
		const linked = hasBasedOnPolicy(now) || hasBasedOnPolicy(left);
		const compared = [normal, structuredClone(left)] as const;
		// A linked sphere takes lists from its template, so its own rows do not name all that it uses.
		if (!linked) dropOtherLists([...compared], new Set(made.keys()));
		if (policyFootprint(compared[0], guard) !== policyFootprint(compared[1], guard)) changed();

		// Take back what the change did to the spheres as they load them, so each sphere based on a template keeps
		// its own later overrides; the writer then stores the result as it stores any Kit edit.
		const loads = (data: Raw) => linked ? document(JSON.stringify(resolveBasedOn(data, home).raw), "policy").data : data;
		const was = loads(prior), then = loads(left), current = loads(now);
		const links = linked ? resolveBasedOn(left, home).states : {};
		const missing = (keys: string[]) => keys.map((_, i) => i).filter(i => !get(was, keys.slice(0, i + 1)).present);
		const requested: Edit[] = [];
		const member = (keys: Key[], name: string, before: boolean, order: string[], parents?: number[], omitEmpty?: boolean) => {
			const position = order.indexOf(name);
			requested.push({ keys, member: name, before: value(before), after: value(!before), ...(position >= 0 && { position }), parents, omitEmpty });
		};
		for (const [list, own] of made) {
			if (!get(was, ["lists", list]).present && !kept.has(list)) {
				requested.push({ keys: ["lists", list], before: get(current, ["lists", list]), after: { present: false }, parents: missing(["lists"]) });
				continue;
			}
			const a = view(was, list), b = view(then, list);
			for (const name of own) {
				if (a.items.includes(name) !== b.items.includes(name)) member(["lists", list, "items"], name, b.items.includes(name), a.items);
			}
		}
		for (const [list, own] of made) {
			const a = view(was, list), b = view(then, list);
			const container = ["editors", "simul", RULE_ITEMS];
			for (const name of own) if (a.rules.includes(name) !== b.rules.includes(name))
				member([...container, list], name, b.rules.includes(name), a.rules, missing(container), !get(was, [...container, list]).present);
		}
		const row = (data: Raw, name: string) => (data.spheres as Raw[]).find(row => row.name === name);
		for (const after of then.spheres as Raw[]) {
			const name = String(after.name), before = row(was, name);
			for (const field of ["deny", "allow"]) {
				const a = strings(before?.[field]), b = strings(after[field]);
				for (const list of new Set([...a, ...b])) {
					if (a.includes(list) === b.includes(list) || b.includes(list) && kept.has(list)) continue;
					// A sphere based on a template takes the template's change unless the change wrote its own override.
					if (links[name]?.state === "linked" && !overridden.has(`${name}\0${field}\0${list}`)) continue;
					member(["spheres", { sphere: name }, field], list, b.includes(list), a, undefined, !before || !Object.hasOwn(before, field));
				}
			}
		}
		for (const folder of Object.keys(isMap(then.projects) ? then.projects : {})) {
			const keys = ["projects", folder, "deny"];
			const a = strings(get(was, keys).value), b = strings(get(then, keys).value);
			for (const list of new Set([...a, ...b])) {
				if (a.includes(list) === b.includes(list) || b.includes(list) && kept.has(list)) continue;
				member(keys, list, b.includes(list), a, missing(["projects", folder]), !get(was, keys).present);
			}
		}
		// Each attachment stays for a later member: an Undo that writes nothing is no Undo.
		if (!requested.length) changed();
		const next = structuredClone(current);
		if (patch(next, requested, step.path) !== "before") changed();
		let edits = requested;
		if (linked) {
			const stored = prepareBasedOn(now, next, "effective", { home });
			const parsed = parseSpheresFile(JSON.stringify(stored), home);
			if (!parsed.present) changed();
			else edits = policyMembershipEdits(now, stored, requested, parsed.links);
		}
		const written = structuredClone(now);
		if (patch(written, edits, step.path) !== "before") changed();
		const sphereIds = guard.sphereIds ?? policySphereIds(prior, step.edits);
		return { ...step, edits, exact: undefined, policyGuard: { ...guard, sphereIds, before: policyFootprint(now, guard), after: policyFootprint(written, guard) } };
	});
}

/** Refuses when a folder that the step writes does not allow it. `now`: where a path's content is before the step. */
function checkAccess(step: Step, now: (file: string) => string, forward: boolean) {
	if (step.type === "source-proof" || step.type === "stow-check" || step.type === "check-staged" || step.type === "publish") return;
	const paths = stepPaths(step).map(now);
	if (step.type === "restore-original" || step.type === "drop-copy") paths.push(step.stage);
	const folders = new Set(paths.map(file => path.dirname(file)));
	// A folder that changes parents writes its own entry too.
	if (step.type === "move" && stat(paths[0])?.isDirectory() && path.dirname(paths[0]) !== path.dirname(step.to)) folders.add(paths[0]);
	for (let folder of folders) {
		while (!exists(folder)) folder = path.dirname(folder);
		try { fs.accessSync(folder, fs.constants.W_OK | fs.constants.X_OK); }
		catch { throw new NoAccess(`Kit cannot write in ${folder}, so ${forward ? "the change" : "Undo"} would stop part way`, "Keep the disk as it is"); }
	}
}

/**
 * Checks each step against the disk, in order, without writing: a later step sees what the earlier ones would
 * leave. Throws `ChangedSince`, `RestoreGone`, `NoAccess` or, for an older change, `NewestOnly`.
 * `strict`: a file other than the spheres file must hold exactly what the change wrote, so its old bytes return.
 * `forward`: a change's first write takes each item where its plan saw it; Undo also finds one renamed beside it.
 */
export function proveSteps(steps: Step[], newest: boolean, strict: boolean, locks: () => ReadonlySet<string>, forward = false) {
	const moved: [string, string][] = [], added = new Set<string>(), removed = new Set<string>(), patched = new Set<string>();
	/** The chezmoi sources that an earlier step adds back. */
	const restored: string[] = [];
	const changed = (file: string): never => { throw new ChangedSince(`Changed on disk: ${file}`); };
	/** Where the content that will be at `file` is now; null: nothing will be there. */
	const at = (file: string): string | null => {
		if (removed.has(file)) return null;
		for (let i = moved.length - 1; i >= 0; i--) {
			const [from, to] = moved[i];
			if (under(file, to)) file = from + file.slice(to.length);
			else if (under(file, from)) return null;
		}
		return file;
	};
	const present = (file: string) => { if (added.has(file)) return true; const now = at(file); return now !== null && exists(now); };
	// Content that an earlier step of the change writes or creates is not on the disk yet; its own step checks it.
	const written = (file: string) => {
		const now = at(file);
		return forward && now !== null && (patched.has(file) || patched.has(now) || added.has(file) && !exists(now));
	};
	const add = (file: string) => { removed.delete(file); added.add(file); };
	const drop = (file: string) => { added.delete(file); removed.add(file); };
	for (const step of steps) {
		checkAccess(step, file => at(file) ?? file, forward);
		switch (step.type) {
			case "patch": {
				const now = at(step.path) ?? (added.has(step.path) ? step.path : changed(step.path));
				// A second edit of one file builds on the first, which has not run.
				if (patched.has(step.path)) break;
				patched.add(step.path);
				// The Undo of a chezmoi rename adds the old source back before it takes the edit out of it: the patch
				// checks that file as it runs.
				if (!exists(now) && restored.some(source => under(step.path, source))) break;
				if (strict && step.format !== "policy" && step.exact && (!exists(now) || hash(readBytes(now)) !== step.exact.digest)) changed(step.path);
				try {
					const checked = checkedPatch(now === step.path ? step : { ...step, path: now }, false);
					if (checked?.removesFile) drop(step.path); else add(step.path);
				} catch (error) { if (error instanceof KitRefusal) throw new ChangedSince(error.message); throw error; }
				break;
			}
			case "move": case "copy": {
				// A folder renamed beside its place is still this item (`located`, which Undo uses too).
				const now = at(step.from);
				const found = now === null ? null : matches(evidence(now), step.item) ? now : forward ? null : located(now, step.to, step.item);
				if (!found) {
					if (!forward && (now === null || !exists(now))) throw new RestoreGone(`Kit no longer has ${step.from}`);
					changed(step.from);
				}
				if (present(step.to)) changed(step.to);
				if (step.type === "move") { moved.push([found!, step.to]); drop(step.from); }
				add(step.to);
				break;
			}
			case "publish": break;
			case "retire": {
				const now = at(step.from);
				if (forward && (now === null || !matches(evidence(now), step.item))) changed(step.from);
				drop(step.from);
				break;
			}
			case "file": {
				const now = at(step.path);
				if (step.create) { if (present(step.path)) changed(step.path); add(step.path); break; }
				if (now !== null && !exists(now)) throw new RestoreGone(`Kit no longer has ${step.path}`);
				if (now === null || !step.created || !matches(evidence(now), step.created) || readText(now) !== step.text) changed(step.path);
				drop(step.path);
				break;
			}
			case "source-marker":
				try { checkSourceMarker(step); }
				catch (error) { if (error instanceof KitRefusal) changed(step.path); throw error; }
				if (step.create) add(step.path); else drop(step.path);
				break;
			case "source-proof":
				if (fingerprint(diskSkills(step.path)) !== step.digest) changed(step.path);
				break;
			case "link": {
				const now = at(step.path);
				if (step.create) { if (present(step.path)) changed(step.path); add(step.path); break; }
				if (now === null || !isLink(now, step.target)) changed(step.path);
				drop(step.path);
				break;
			}
			case "mkdir":
				if (present(step.path)) changed(step.path);
				add(step.path);
				break;
			case "rmdir": {
				const now = at(step.path);
				const info = now === null ? null : stat(now);
				if (!info?.isDirectory() || !sameNode(nodeId(info), step.created) || folderMode(info) !== step.created.digest) changed(step.path);
				// The Undo takes the spheres file lock and releases it, which removes the lock file before the folder goes.
				const released = locks();
				if (fs.readdirSync(now!).some(name => !released.has(path.join(now!, name)) && present(path.join(step.path, name)))) changed(step.path);
				drop(step.path);
				break;
			}
			// The patch before a deployment proves its source and the deployed file. `execute` checks Stow's links and a
			// secret draft's values before either writes (`checkSecretPlan`, `checkSecretUndo`).
			case "deploy": case "stow-check": case "secret-file": case "secret-ref": break;
			default: {
				if (!newest) throw new NewestOnly("Undo only as the newest change");
				switch (step.type) {
					case "hold-folders": checkHeldFolders(step, false); drop(step.from); add(step.to); break;
					case "drop-copy": {
						const now = at(step.path);
						if (now === null || !matches(evidence(now), step.item)) changed(step.path);
						drop(step.path);
						break;
					}
					case "restore-original": {
						const original = at(step.from);
						if (original !== null && exists(original)) { if (!sameInode(original, step.item)) changed(step.from); }
						else if (!matches(evidence(`${step.from}-dispose`), step.item) && !matches(evidence(step.copy), step.item, true)) {
							if (!exists(step.copy)) throw new RestoreGone(`Kit no longer has ${step.from}`);
							changed(step.copy);
						}
						const to = at(step.to);
						if (present(step.to) && !(step.link !== undefined && to !== null && isLink(to, step.link))) changed(step.to);
						drop(step.from); add(step.to);
						break;
					}
					case "publish-bundle": if (present(step.to)) changed(step.to); add(step.to); break;
					case "return-folder": checkReturnedFolder(step); drop(step.from); add(step.to); break;
					case "hold-original": {
						const now = at(step.from);
						if (now === null || !matches(evidence(now), step.item)) changed(step.from);
						if (present(step.to)) changed(step.to);
						if (step.link === undefined) drop(step.from);
						add(step.to);
						break;
					}
					// The staged copies come from the steps before; the originals are there to check.
					case "check-staged": {
						const names = step.sourceNames ? fs.readdirSync(step.root) : fs.readdirSync(step.root).filter(kitItemName);
						if (!equal(names.sort(), step.sourceNames ?? step.names)) changed(step.root);
						for (const { source, item } of step.entries) if (!matches(evidence(at(source) ?? source), item)) changed(source);
						break;
					}
					case "stage-tree": {
						const now = at(step.from);
						if (now === null || !matches(evidence(now), step.item)) changed(step.from);
						if (present(step.to)) changed(step.to);
						add(step.to);
						break;
					}
					case "backup":
						if (!written(step.source) && !matches(evidence(at(step.source) ?? step.source), step.item)) changed(step.source);
						add(step.target);
						break;
					case "chez-add":
						if (!written(step.target) && evidence(at(step.target) ?? step.target)?.digest !== step.targetDigest) changed(step.target);
						if (present(step.source)) changed(step.source);
						// The step gives the source its modes from Kit's copy, after it wrote it.
						if (step.backup && !added.has(step.backup) && evidence(at(step.backup) ?? step.backup)?.digest !== step.manifest) changed(step.backup);
						add(step.source);
						restored.push(step.source);
						break;
					case "chez-forget":
						if (!written(step.source) && evidence(at(step.source) ?? step.source)?.digest !== step.manifest) changed(step.source);
						if (present(step.target)) changed(step.target);
						drop(step.source);
						break;
					default: throw new ChangedSince(`Kit cannot check this Undo step: ${step.type}`);
				}
			}
		}
	}
}

/**
 * Why the reverse of `j`'s gesture would do more than the gesture named, on the files as they are: an ignore rule that
 * now hides where a moved item goes back, or a source that would reach or leave more than the one sphere. `steps`:
 * `j`'s Undo. A reverse gesture then plans as any other.
 */
export function reverseRefusal(ctx: LocalState, scan: KitScan, j: Journal, steps: Step[]) {
	const { op, selection, source } = j.plan;
	if (op === "move" || op === "remove" || op === "file-in") for (const item of selection ?? []) {
		const bundle = scan.bundles.find(bundle => under(item.path, bundle.path))?.path ?? path.dirname(path.dirname(item.path));
		if (ignored(item.path, bundle)) return `An ignore rule hides ${item.path}`;
	}
	if (source && (op === "source-attach" || op === "source-detach")) {
		const data = document(readText(real(ctx.policy)), "policy").data;
		for (const step of steps) if (step.type === "patch" && step.format === "policy") patch(data, step.edits, step.path);
		const policy = canonicalSpheresFile(parseSpheresFile(JSON.stringify(data), scan.home));
		const was = reachSpheres(scan, source.bundle), will = reachSpheres({ ...scan, policy }, source.bundle);
		const turned = [...was.filter(name => !will.includes(name)), ...will.filter(name => !was.includes(name))];
		const named = source.attachSpheres ?? source.detachSpheres ?? [];
		if (turned.length !== 1 || turned[0] !== named[0]) return `This changes more than ${named.join(", ")}`;
	}
}

/** The list members, a rule's too, the sphere files and source records: every file omp reads for an item. */
export function loadStamp(scan: KitScan) {
	const sources = projectSources(scan, projectFolders(scan));
	// Two partial walks can look identical even when a source outside the walk changed.
	if (sources.unverified) return;
	const files: string[] = [];
	const walk = (file: string) => {
		const info = stat(file);
		if (!info) return void files.push(`${file}\0-`);
		if (info.isSymbolicLink()) files.push(`${file}\0${fs.readlinkSync(file)}`);
		else if (!info.isDirectory()) files.push(`${file}\0${info.size}\0${info.mtimeNs}\0${info.mode}`);
		else for (const name of fs.readdirSync(file).sort()) walk(path.join(file, name));
	};
	for (const item of scan.items) walk(item.kind === "skill" ? path.dirname(item.path) : item.path);
	// An ignore file beside or above a bundle's items hides them from omp.
	for (const bundle of scan.bundles) for (const dir of [bundle.path, path.dirname(bundle.path)])
		for (const name of [".gitignore", ".ignore"]) walk(path.join(dir, name));
	const { policy, home } = scan;
	return hash(JSON.stringify([policy.present && policy.raw, scan.items, scan.bundles.map(bundle => [bundle.path, bundle.kind]),
		scan.baseline, sources.stamps, installedOmpVersion(home) ?? null, files]));
}

/** What a history row names: the parts of the plan and request that the window words its line from. */
export function describe(j: Journal) {
	const request = j.request;
	const { plan } = j, { source, reach, restore, secret, kitFolder, proposal } = plan;
	const path = typeof request?.path === "string" ? request.path : undefined;
	// The verb a field's control named: a value set to null would not survive the window's JSON.
	const fields = plan.op === "edit" && isMap(request?.fields) ? Object.entries(request.fields) : [];
	const [field, set] = fields.length === 1 ? fields[0] : [];
	const verb = field === "enabled" ? set === false ? "Turn off" : "Turn on" : field === "alwaysApply" ? set === true ? "Always on" : "Always off" : undefined;
	return {
		id: plan.id, op: plan.op,
		request: request && { op: request.op, spheres: request.spheres, inProjects: request.inProjects, path, verb },
		draft: {
			op: plan.op,
			selection: plan.selection?.map(({ name }) => ({ name })) ?? (typeof request?.name === "string" ? [{ name: request.name }] : undefined),
			destination: plan.destination, loses: plan.loses,
			reach: reach && { item: reach.item, allowIn: reach.allowIn, kept: reach.kept, opens: reach.opens, spheres: reach.spheres },
			restore: restore && { commit: restore.commit },
			source: source && { name: source.name, spheres: source.spheres, attachSpheres: source.attachSpheres, detachSpheres: source.detachSpheres,
				skills: source.skills.map(({ name }) => ({ name })) },
			secret: secret && { name: secret.name, item: secret.item },
			kitFolder: kitFolder && { path: kitFolder.path },
			proposal: proposal && { sphere: { name: proposal.sphere.name }, link: proposal.link && { sphere: proposal.link.sphere } },
		},
		remaining: j.reachProgress?.remaining,
	};
}

interface Tools {
	home: string;
	/** The lock files that an Undo of these steps takes and releases. */
	locks(steps: readonly Step[]): ReadonlySet<string>;
	/** The Undo's steps for `j`, as Undo would run them. */
	inverse(j: Journal): Step[];
	/** Every refusal of `j`'s Undo that needs no write: managed host, source generation, folder rules. */
	check(j: Journal): void;
	/** Whether this host may recover `j`: on a host that does not manage the Kit, only an owner claim or this host's links. */
	recovers(j: Journal): boolean;
}

/**
 * Recovery runs on the change, also for its Undo. A child records Done or Keep before cleanup and the parent receipt.
 * Until that receipt, its parent still needs recovery. The caller holds the journal lock, so no write still runs.
 */
function stoppedChanges(all: Journal[]) {
	const byId = new Map(all.map(j => [j.plan.id, j]));
	const stopped = new Set<Journal>();
	for (const j of all) {
		const parent = j.parent ? byId.get(j.parent) : undefined;
		if (j.phase === "pending") stopped.add(parent?.undo === j.plan.id ? parent : j);
		else if ((j.phase === "done" || j.phase === "kept") && parent?.phase === "done" && parent.undo === j.plan.id)
			stopped.add(parent);
	}
	return stopped;
}

/** Done changes that an Undo can still take back, newest first. */
function openChanges(all: Journal[]) {
	const byId = new Map(all.map(j => [j.plan.id, j]));
	return all.filter(j => !j.parent && j.phase === "done" && !j.closed && !(j.undo && byId.get(j.undo)?.phase === "done"))
		.sort((a, b) => when(b) - when(a));
}

/** An unfinished change or Undo is recovered before anything else is undone. */
export function pendingRecovery(all: Journal[]) {
	return stoppedChanges(all).size > 0;
}

/** The open Deletes and Remove sources that this change would leave no Undo for, as surprise lines of its draft. */
export function blockedUndos(ctx: LocalState, plan: Pick<Plan, "op" | "steps" | "shelfRelocation">) {
	const all = [...entries(ctx)];
	const mine = written(ctx, plan);
	return openChanges(all).filter(j => (j.plan.op === "delete" || j.plan.op === "source-remove") && overlaps(footprint(ctx, j.plan.steps), mine)
		&& !laterChange(ctx, j, all).conflict)
		.map(j => {
			const names = j.plan.selection?.map(item => item.name) ?? [];
			const what = names.length > 1 ? `${names.length} items` : names[0] ?? j.plan.source?.name ?? "item";
			return `${j.plan.op === "delete" ? "Delete" : "Remove"} · ${what} can no longer be undone`;
		});
}

/** The changes that wait for recovery, then the last changes that Kit can still undo, newest first. `recover`: what
 * stopped, the change or its Undo. `blocked` says why a row has no button. */
export function recentChanges(ctx: LocalState, tools: Tools, managed?: string) {
	const all = [...entries(ctx)];
	const stopped = stoppedChanges(all);
	const rows: object[] = [...stopped].sort((a, b) => when(b) - when(a)).map(j => ({ ...describe(j), recover: j.phase === "pending" ? "apply" : "undo",
		...(!tools.recovers(j) && { blocked: "managed", host: managed }) }));
	for (const j of openChanges(all)) {
		if (rows.length >= HISTORY_LIMIT) break;
		if (stopped.has(j)) continue;
		const row = describe(j);
		if (stopped.size) { rows.push({ ...row, blocked: "recovery" }); continue; }
		if (managed !== undefined) { rows.push({ ...row, blocked: "managed", host: managed }); continue; }
		const { newest, conflict, related } = laterChange(ctx, j, all);
		if (conflict) { rows.push({ ...row, blocked: "later", by: describe(conflict) }); continue; }
		try {
			// The steps first: an item that is gone reads as such, not as a changed one.
			const steps = rebaseListUndo(tools.inverse(j), tools.home);
			proveSteps(steps, newest, !newest, () => tools.locks(steps));
			tools.check(j);
			rows.push(row);
		} catch (error) {
			if (error instanceof RestoreGone) continue;
			if (error instanceof NewestOnly) rows.push({ ...row, blocked: "newest" });
			else if (error instanceof NoAccess) rows.push({ ...row, blocked: "access" });
			else if (error instanceof KitRefusal) rows.push(related ? { ...row, blocked: "later", by: describe(related) } : { ...row, blocked: "changed" });
			else throw error;
		}
	}
	return rows;
}
