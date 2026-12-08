import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { canonicalJSON, cmp, identity, lstat, plannedSessions, rebase, sameIdentity, type Identity, type Plan } from "./common.ts";

type Side = "old" | "new";
type SessionFile = { name: string; id: string; cwd: string; size: string; mtime: string; body: string };
type Folder = { path: string; sides: Side[]; old: SessionFile[]; new: SessionFile[]; unchecked: number; readable: boolean };
export type SessionSnapshot = { old: string; new: string; folders: Folder[]; readable: boolean; store: Identity | null };
type FolderEvidence = { path: string; before: number; old: number; new: number; unchecked: number; readable: boolean };
export type SessionRecovery = {
	state: "complete" | "mixed" | "missing"; reason: string; snapshot: boolean; confirmation?: string;
	readable: boolean;
	old: { path: string; folders: FolderEvidence[] }; new: { path: string; folders: FolderEvidence[] };
	matched: number; expected: number;
};

// omp reads legacy --path-- directories; its current key uses the display
// path (without Darwin's /private alias for /tmp, /var and /etc).
function keys(cwd: string) {
	const display = process.platform === "darwin" ? cwd.replace(/^\/private(?=\/(?:tmp|var|etc)(?:\/|$))/, "") : cwd;
	const flat = (p: string) => p.replace(/[:/\\]/g, "-");
	return [flat(display), flat(cwd), `-${flat(cwd)}--`, `-${flat(display)}--`];
}

function inFolderFamily(name: string, keys: string[]) {
	return keys.some(stem => {
		const prefix = stem.startsWith("--") && stem.endsWith("--") ? stem.slice(0, -2) : stem;
		return name === stem || name.startsWith(`${prefix}-`);
	});
}

function candidates(root: string, old: string[], next: string[]) {
	try { return fs.readdirSync(root).filter(name => inFolderFamily(name, old) || inFolderFamily(name, next)).sort(cmp); }
	catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return []; throw error; }
}

function sessionHeader(file: string, name: string, buf: Buffer): SessionFile | undefined {
	try {
		const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		try {
			const stat = fs.fstatSync(fd, { bigint: true });
			if (!stat.isFile()) return;
			const length = fs.readSync(fd, buf, 0, buf.length, 0);
			const nl = buf.subarray(0, length).indexOf(10);
			if (nl < 0) return;
			const h = JSON.parse(buf.toString("utf8", 0, nl));
			const end = fs.fstatSync(fd, { bigint: true });
			if (end.size !== stat.size || end.mtimeNs !== stat.mtimeNs || h?.type !== "session" || typeof h.id !== "string"
				|| typeof h.cwd !== "string" || !path.isAbsolute(h.cwd)) return;
			return { name, id: h.id, cwd: h.cwd, size: String(stat.size), mtime: String(stat.mtimeNs), body: String(stat.size - BigInt(nl + 1)) };
		} finally { fs.closeSync(fd); }
	} catch { return; }
}

export function snapshotSessions(plan: Plan): SessionSnapshot {
	const root = plannedSessions(plan), old = keys(plan.from), next = keys(plan.to);
	const scan: SessionSnapshot = { old: path.join(root, old[0]), new: path.join(root, next[0]), folders: [], readable: true, store: null };
	let buffer: Buffer | undefined;
	const cwdKeys = new Map<string, { cwd: string; keys: string[] }>();
	try {
		const store = lstat(root);
		if (!store) return scan;
		if (!store.isDirectory() || canonicalPath(root) !== root) { scan.readable = false; return scan; }
		scan.store = identity(store);
		const names = candidates(root, old, next);
		for (const name of names) {
			const sides: Side[] = [];
			if (inFolderFamily(name, old)) sides.push("old");
			if (inFolderFamily(name, next)) sides.push("new");
			const folder: Folder = { path: path.join(root, name), sides, old: [], new: [], unchecked: 0, readable: true };
			scan.folders.push(folder);
			try {
				const before = lstat(folder.path);
				if (!before?.isDirectory()) { folder.readable = false; continue; }
				for (const file of fs.readdirSync(folder.path).sort(cmp)) {
					if (!file.endsWith(".jsonl")) continue;
					const s = sessionHeader(path.join(folder.path, file), file, buffer ??= Buffer.allocUnsafe(16 * 1024));
					if (!s) { folder.unchecked++; continue; }
					let at = cwdKeys.get(s.cwd);
					if (!at) {
						const cwd = canonicalPath(s.cwd);
						at = { cwd, keys: keys(cwd) };
						cwdKeys.set(s.cwd, at);
					}
					if (!at.keys.includes(name)) { folder.unchecked++; continue; }
					s.cwd = at.cwd;
					// An encoded name can also match an unrelated working directory.
					if (isUnder(s.cwd, plan.from)) folder.old.push(s);
					else if (isUnder(s.cwd, plan.to)) folder.new.push(s);
				}
				const after = lstat(folder.path);
				folder.readable = before.ino === after?.ino && before.mtimeNs === after.mtimeNs;
			} catch { folder.readable = false; }
		}
		const end = candidates(root, old, next);
		scan.readable = sameIdentity(scan.store, identity(lstat(root))) && names.length === end.length && names.every((name, i) => name === end[i]);
	} catch { scan.readable = false; }
	return scan;
}

function files(scan: SessionSnapshot | undefined, side: Side) { return scan?.folders.flatMap(folder => folder[side]) ?? []; }
function show(before: SessionSnapshot | undefined, now: SessionSnapshot, side: Side) {
	const prior = new Map(before?.folders.map(f => [f.path, f]));
	const folders: FolderEvidence[] = [];
	for (const folder of now.folders) {
		const saved = prior.get(folder.path);
		prior.delete(folder.path);
		if (folder[side].length || saved?.[side].length || folder.sides.includes(side) && (folder.unchecked || !folder.old.length && !folder.new.length)) {
			folders.push({ path: folder.path, before: (saved?.old.length ?? 0) + (saved?.new.length ?? 0) + (saved?.unchecked ?? 0),
				old: folder.old.length, new: folder.new.length, unchecked: folder.unchecked, readable: folder.readable });
		}
	}
	for (const folder of prior.values()) if (folder[side].length) {
		folders.push({ path: folder.path, before: folder[side].length + folder.unchecked, old: 0, new: 0, unchecked: 0, readable: now.readable });
	}
	return { path: now[side], folders };
}

export function sessionRecovery(plan: Plan, execution: string, before: SessionSnapshot | undefined, blocked: string | undefined): SessionRecovery {
	const now = snapshotSessions(plan), old = files(before, "old"), next = files(before, "new");
	const remains = files(now, "old"), arrived = files(now, "new");
	const key = (s: SessionFile, cwd = s.cwd) => JSON.stringify([cwd, s.name, s.id]);
	const present = new Map(arrived.map(s => [key(s), s]));
	const preserved = next.every(s => {
		const current = present.get(key(s));
		present.delete(key(s));
		return current && current.size === s.size && current.mtime === s.mtime;
	});
	let matched = 0;
	for (const s of old) {
		const id = key(s, rebase(s.cwd, plan.from, plan.to));
		const moved = present.get(id);
		present.delete(id);
		if (moved?.body === s.body) matched++;
	}
	const incomplete = (scan: SessionSnapshot) => !scan.readable || scan.folders.some(folder => !folder.readable || folder.unchecked > 0);
	const missing = !before || !old.length || !now.folders.length || !now.readable;
	const readable = !incomplete(now) && (!before || !incomplete(before));
	const sameStore = !before?.store || sameIdentity(before.store, now.store);
	const complete = !missing && readable && sameStore && preserved && !remains.length
		&& matched === old.length && !present.size && arrived.length === old.length + next.length;
	const reason = blocked ?? (!sameStore ? "The omp session store changed" : !readable ? "Could not verify every session" : !before ? "No pre-move session list"
		: !old.length ? "No old sessions in the pre-move list" : !now.folders.length ? "No session folders found"
			: complete ? "All old sessions have the new path" : "The session folders differ from the pre-move list");
	return { state: complete ? "complete" : missing ? "missing" : "mixed", reason, readable: now.readable, snapshot: Boolean(before), matched, expected: old.length,
		old: show(before, now, "old"), new: show(before, now, "new"),
		...(!complete && !blocked ? { confirmation: createHash("sha256").update(canonicalJSON([execution, plan.id, before, now])).digest("hex") } : {}) };
}
