/**
 * Recent changes on this host, from the journal. A change stays open to Undo until something closes it (`done`).
 * An older one can be undone only when no later change touched what it touched, and the disk still holds what it
 * wrote: `proveUndo` checks every inverse step before the first write, so an Undo is exact or changes nothing.
 */
import * as fs from "node:fs";
import * as path from "node:path";
import { isMap, type Raw } from "../../spheres-file";
import { entries, type Journal } from "../journal";
import type { LocalState } from "../owners/index";
import { checkSourceMarker, checkedPatch, folderMode, stepPaths, type Step } from "./steps";
import { isLink } from "./folder-steps";
import { diskSkills, fingerprint } from "../source-files";
import { evidence, exists, hash, KitRefusal, matches, nodeId, readBytes, readText, real, sameNode, stat, under } from "./disk";
import type { Key } from "./fields";

export const HISTORY_LIMIT = 10;

/** The disk, the spheres file or a later change no longer lets this change be undone as it was. */
export class ChangedSince extends KitRefusal {
	readonly code = "changed-since";
}
/** What the Undo needs is gone (an emptied Trash, a collected generation): the change is not offered. */
export class RestoreGone extends KitRefusal {}
/** An older change of this kind has steps that only the newest change proves safe to run. */
export class NewestOnly extends KitRefusal {}

/** Order by the time a change was applied. A journal from an earlier version has only its draft's time. */
const when = (j: Journal) => j.appliedAt ?? j.createdAt ?? 0;

interface Footprint { files: string[]; keys: Key[][]; policy: boolean }

/** The files and spheres-file keys a change wrote. `policy`: it wrote the whole spheres file. */
function footprint(ctx: LocalState, j: Journal): Footprint {
	const policy = real(ctx.policy), files: string[] = [], keys: Key[][] = [];
	let whole = false;
	for (const step of j.plan.steps) {
		if (step.type === "source-proof" || step.type === "check-staged" || step.type === "stow-check") continue;
		if (step.type === "patch" && step.format === "policy") { keys.push(...step.edits.map(edit => edit.keys)); continue; }
		// A deployment of the spheres file from its source writes what its patch's keys name.
		if (step.type === "deploy" && (step.target === policy || step.target === ctx.policy)) continue;
		for (const file of stepPaths(step)) {
			if (file === policy || file === ctx.policy) whole = true;
			else files.push(file);
		}
	}
	return { files, keys, policy: whole };
}

/** Whether `a` starts with every key of `b`; a sphere row is its sphere's name. */
const prefix = (a: Key[], b: Key[]) => b.every((key, i) => {
	const other = a[i];
	return typeof key === "string" || typeof other !== "object" ? other === key : other.sphere === key.sphere;
});

function overlaps(a: Footprint, b: Footprint) {
	if (a.files.some(file => b.files.some(other => under(file, other) || under(other, file)))) return true;
	if (a.policy && (b.policy || b.keys.length) || b.policy && a.keys.length) return true;
	return a.keys.some(keys => b.keys.some(other => prefix(keys, other) || prefix(other, keys)));
}

/** The newest change applied after `j` that wrote something `j` wrote. */
export function laterChange(ctx: LocalState, j: Journal, all: Journal[] = [...entries(ctx)]) {
	const later = all.filter(other => other.plan.id !== j.plan.id && !other.parent && when(other) >= when(j)
		&& (other.phase === "done" || other.phase === "pending" || other.phase === "kept"))
		.sort((a, b) => when(b) - when(a));
	const mine = footprint(ctx, j);
	return { newest: later.length === 0, conflict: later.find(other => {
		const theirs = footprint(ctx, other);
		// A Shelf that moved with the Kit folder keeps its items: their Undo follows them (`shelfUndo`).
		const moved = other.plan.op === "setup-folder" ? other.plan.shelfRelocation?.from : undefined;
		if (moved) theirs.files = theirs.files.filter(file => !under(file, moved) && !under(moved, file));
		return overlaps(mine, theirs);
	}) };
}

/**
 * Checks each step of an Undo against the disk, in order, without writing: a later step sees what the earlier
 * ones would leave. Throws `ChangedSince`, `RestoreGone` or `NewestOnly`.
 */
export function proveUndo(steps: Step[]) {
	const moved: [string, string][] = [], added = new Set<string>(), removed = new Set<string>(), patched = new Set<string>();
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
	const add = (file: string) => { removed.delete(file); added.add(file); };
	const drop = (file: string) => { added.delete(file); removed.add(file); };
	for (const step of steps) {
		switch (step.type) {
			case "patch": {
				const now = at(step.path) ?? (added.has(step.path) ? step.path : changed(step.path));
				// A second edit of one file builds on the first, which has not run.
				if (patched.has(step.path)) break;
				patched.add(step.path);
				// A file other than the spheres file must hold exactly what the change wrote, so its old bytes return.
				if (step.format !== "policy" && step.exact && (!exists(now) || hash(readBytes(now)) !== step.exact.digest)) changed(step.path);
				try { checkedPatch(now === step.path ? step : { ...step, path: now }, false); }
				catch (error) { if (error instanceof KitRefusal) throw new ChangedSince(error.message); throw error; }
				if (step.remove) drop(step.path); else add(step.path);
				break;
			}
			case "move": case "copy": {
				const now = at(step.from);
				if (now === null || !exists(now)) throw new RestoreGone(`Kit no longer has ${step.from}`);
				if (!matches(evidence(now), step.item) || present(step.to)) changed(step.from);
				if (step.type === "move") moved.push([now, step.to]);
				add(step.to);
				break;
			}
			case "publish": break;
			case "retire": drop(step.from); break;
			case "file": {
				const now = at(step.path);
				if (step.create) { if (present(step.path)) changed(step.path); add(step.path); break; }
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
				if (fs.readdirSync(now!).some(name => present(path.join(step.path, name)))) changed(step.path);
				drop(step.path);
				break;
			}
			// The patch before it proves the source, and the deployment proves itself before it writes.
			case "deploy": case "stow-check": break;
			default: throw new NewestOnly("Undo only as the newest change");
		}
	}
}

/** What a history row names: the op, the item or source, and where. The window words it. */
export function describe(j: Journal) {
	const request = j.request as (Raw & { name?: unknown; items?: unknown; path?: unknown; spheres?: unknown; destination?: unknown;
		inProjects?: unknown; fields?: unknown }) | undefined;
	const source = j.plan.source;
	const items = Array.isArray(request?.items) ? request.items.length : undefined;
	const text = (value: unknown) => typeof value === "string" ? value : undefined;
	const names = (value: unknown) => Array.isArray(value) ? value.filter((v): v is string => typeof v === "string") : undefined;
	const fields = isMap(request?.fields) ? Object.keys(request.fields) : [];
	const verb = j.plan.op === "edit" && fields.length === 1 && fields[0] === "enabled" ? (request!.fields as Raw).enabled === false ? "Turn off" : "Turn on"
		: j.plan.op === "edit" && fields.length === 1 && fields[0] === "alwaysApply" ? (request!.fields as Raw).alwaysApply === true ? "Always on" : "Always off"
		: undefined;
	const at = source?.attachSpheres ?? source?.detachSpheres ?? names(request?.spheres) ?? names(request?.inProjects)?.map(p => path.basename(p));
	const to = text(request?.destination) ?? (j.plan.op === "remove" ? j.plan.destination : undefined);
	const from = text(request?.path);
	return {
		id: j.plan.id, op: j.plan.op, verb, count: items,
		name: items ? undefined : text(request?.name) ?? j.plan.selection?.[0]?.name ?? source?.name ?? (from && path.basename(from)),
		where: at && at.length ? at : undefined,
		to: j.plan.op === "move" || j.plan.op === "remove" || j.plan.op === "file-in" ? to : undefined,
		remaining: j.reachProgress?.remaining,
	};
}

interface Tools {
	/** The Undo's steps for `j`, as Undo would run them. */
	inverse(j: Journal): Step[];
	/** Every refusal of `j`'s Undo that needs no write: managed host, source generation, folder rules. */
	check(j: Journal): void;
}

/** The last changes that Kit can still undo, newest first. `blocked` says why a row has no Undo. */
export function recentChanges(ctx: LocalState, tools: Tools, managed?: string) {
	const all = [...entries(ctx)];
	const byId = new Map(all.map(j => [j.plan.id, j]));
	// An unfinished change or Undo is recovered before anything else is undone.
	const pending = all.some(j => j.phase === "pending" || j.undo && byId.get(j.undo)?.phase === "pending");
	const open = all.filter(j => !j.parent && j.phase === "done" && !j.closed && !(j.undo && byId.get(j.undo)?.phase === "done"))
		.sort((a, b) => when(b) - when(a));
	const rows: object[] = [];
	for (const j of open) {
		if (rows.length >= HISTORY_LIMIT) break;
		const row = describe(j);
		if (pending) { rows.push({ ...row, blocked: "recovery" }); continue; }
		if (managed !== undefined) { rows.push({ ...row, blocked: "managed", host: managed }); continue; }
		const { newest, conflict } = laterChange(ctx, j, all);
		if (conflict) { rows.push({ ...row, blocked: "later", by: describe(conflict) }); continue; }
		try {
			// The steps first: an item that is gone reads as such, not as a changed one.
			proveUndo(tools.inverse(j));
			tools.check(j);
			rows.push(row);
		} catch (error) {
			if (error instanceof RestoreGone) continue;
			// The newest change runs its own checks as it undoes: a kind that only it proves stays offered.
			if (newest) { rows.push(row); continue; }
			if (error instanceof NewestOnly) rows.push({ ...row, blocked: "newest" });
			else if (error instanceof KitRefusal) rows.push({ ...row, blocked: "changed" });
			else throw error;
		}
	}
	return rows;
}
