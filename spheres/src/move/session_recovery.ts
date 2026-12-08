import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { canonicalJSON, cmp, equal, identity, lstat, plannedSessions, rebase, sameIdentity, type Identity, type Plan } from "./common.ts";

type Side = "old" | "new";
type SessionFile = { name: string; id: string; cwd: string; size: string; mtime: string; body_hash: string; header_hash: string };
type Folder = { path: string; sides: Side[]; old: SessionFile[]; new: SessionFile[]; unchecked: number; readable: boolean };
type Roots = { home: string; tmp: string };
type Location = { cwd: string; keys: string[]; side?: Side };
export type SessionSnapshot = { old: string; new: string; folders: Folder[]; readable: boolean; store: Identity | null; roots: Roots };
type FolderEvidence = { path: string; before: number; old: number; new: number; unchecked: number; readable: boolean };
export type RecoveryPosition = "moved" | "stayed" | { blocked: string };
export type SessionRecovery = {
	state: "complete" | "mixed" | "missing"; reason: string; snapshot: boolean; confirmation?: string;
	choice?: "keep-old" | "finish-move";
	readable: boolean;
	old: { path: string; folders: FolderEvidence[] }; new: { path: string; folders: FolderEvidence[] };
	matched: number; expected: number;
};

// omp's session-paths.ts uses the physical cwd and tests its temp root before HOME.
// Keep legacy absolute names as well as the current scoped name.
const flat = (p: string) => p.replace(/[:/\\]/g, "-");
const legacy = (p: string) => `--${flat(p.replace(/^[/\\]/, ""))}--`;
const hashed = /^(?:home|tmp|abs)-.+-[a-f0-9]{64}$/;

function keys(cwd: string, roots: Roots) {
	const names: string[] = [];
	if (isUnder(cwd, roots.tmp)) names.push(cwd === roots.tmp ? "-tmp" : `-tmp-${flat(path.relative(roots.tmp, cwd))}`);
	if (isUnder(cwd, roots.home)) names.push(cwd === roots.home ? "-" : `-${flat(path.relative(roots.home, cwd))}`);
	names.push(legacy(cwd));
	// Older absolute buckets can use a Darwin alias rather than the physical path.
	if (process.platform === "darwin" && /^\/private\/(?:tmp|var|etc)(?:\/|$)/.test(cwd)) names.push(legacy(cwd.slice(8)));
	return names;
}

function matchesHashedBucket(name: string, cwd: string, roots: Roots) {
	const scope = name.slice(0, name.indexOf("-"));
	if (scope === "tmp" && !isUnder(cwd, roots.tmp) || scope === "home" && !isUnder(cwd, roots.home)) return false;
	const readable = path.basename(cwd).replace(/[^a-zA-Z0-9._-]+/g, "-").replace(/^-+|-+$/g, "").slice(-80) || "project";
	return name === `${scope}-${readable}-${createHash("sha256").update(cwd.replaceAll("\\", "/")).digest("hex")}`;
}

function inFolderFamily(name: string, keys: string[]) {
	return keys.some(stem => {
		const prefix = stem.startsWith("--") && stem.endsWith("--") ? stem.slice(0, -2) : stem;
		return name === stem || name.startsWith(`${prefix}-`);
	});
}

function candidates(root: string, old: string[], next: string[]) {
	try { return fs.readdirSync(root).filter(name => inFolderFamily(name, old) || inFolderFamily(name, next) || hashed.test(name)).sort(cmp); }
	catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return []; throw error; }
}

function readSession(file: string, name: string, buf: Buffer, locate: (cwd: string) => Location | undefined) {
	try {
		const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		try {
			const stat = fs.fstatSync(fd, { bigint: true });
			if (!stat.isFile()) return;
			const length = fs.readSync(fd, buf, 0, buf.length, null);
			const nl = buf.subarray(0, length).indexOf(10);
			if (nl < 0) return;
			const header = JSON.parse(buf.toString("utf8", 0, nl));
			if (header?.type !== "session" || typeof header.id !== "string"
				|| typeof header.cwd !== "string" || !path.isAbsolute(header.cwd)) return;
			const at = locate(header.cwd);
			if (!at) return;
			if (!at.side) return false;
			const header_hash = createHash("sha256").update(buf.subarray(0, nl + 1)).digest("hex");
			const hash = createHash("sha256").update(buf.subarray(nl + 1, length));
			// omp may rewrite the header. It must leave the transcript after it intact.
			let remaining = stat.size - BigInt(length);
			for (const capacity = BigInt(buf.length); remaining > 0n;) {
				const read = fs.readSync(fd, buf, 0, Number(remaining < capacity ? remaining : capacity), null);
				if (!read) return;
				remaining -= BigInt(read);
				hash.update(buf.subarray(0, read));
			}
			const end = fs.fstatSync(fd, { bigint: true });
			if (end.size !== stat.size || end.mtimeNs !== stat.mtimeNs || end.ctimeNs !== stat.ctimeNs) return;
			const session: SessionFile = { name, id: header.id, cwd: at.cwd, size: String(stat.size),
				mtime: String(stat.mtimeNs), body_hash: hash.digest("hex"), header_hash };
			return { session, side: at.side };
		} finally { fs.closeSync(fd); }
	} catch { return; }
}

export function snapshotSessions(plan: Plan, roots: Roots = {
	home: canonicalPath(plan.omp_env?.HOME ?? os.homedir()), tmp: canonicalPath(os.tmpdir()),
}): SessionSnapshot {
	const root = plannedSessions(plan), old = keys(plan.from, roots), next = keys(plan.to, roots);
	const scan: SessionSnapshot = { old: path.join(root, old[0]), new: path.join(root, next[0]), folders: [], readable: true, store: null, roots };
	let buffer: Buffer | undefined;
	const cwdKeys = new Map<string, Location>();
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
			const isHashed = hashed.test(name);
			const locate = (raw: string) => {
				let at = cwdKeys.get(raw);
				if (!at) {
					const cwd = canonicalPath(raw);
					at = { cwd, keys: keys(cwd, roots), side: isUnder(cwd, plan.from) ? "old" : isUnder(cwd, plan.to) ? "new" : undefined };
					if (raw !== cwd) at.keys.push(legacy(raw));
					cwdKeys.set(raw, at);
				}
				// A flattened name can also match an unrelated working directory.
				if (isHashed && !at.side) return at;
				if (at.keys.includes(name) || isHashed && matchesHashedBucket(name, at.cwd, roots)) return at;
			};
			scan.folders.push(folder);
			try {
				const before = lstat(folder.path);
				if (!before?.isDirectory()) { folder.readable = false; continue; }
				for (const file of fs.readdirSync(folder.path).sort(cmp)) {
					if (file.startsWith(".") || !file.endsWith(".jsonl")) continue;
					const row = readSession(path.join(folder.path, file), file, buffer ??= Buffer.allocUnsafe(128 * 1024), locate);
					if (row) folder[row.side].push(row.session);
					else if (row === undefined) folder.unchecked++;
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

export function sessionRecovery(plan: Plan, execution: string, before: SessionSnapshot | undefined, position: RecoveryPosition) {
	const now = snapshotSessions(plan, before?.roots), old = files(before, "old"), next = files(before, "new");
	const remains = files(now, "old"), arrived = files(now, "new");
	const key = (s: SessionFile, cwd = s.cwd) => JSON.stringify([cwd, s.name, s.id]);
	const present = new Map(arrived.map(s => [key(s), s]));
	const preserved = next.every(s => {
		const current = present.get(key(s));
		present.delete(key(s));
		return current && current.body_hash === s.body_hash && current.header_hash === s.header_hash;
	});
	let matched = 0;
	for (const s of old) {
		const id = key(s, rebase(s.cwd, plan.from, plan.to));
		const moved = present.get(id);
		present.delete(id);
		if (moved && moved.body_hash === s.body_hash) matched++;
	}
	const incomplete = (scan: SessionSnapshot) => !scan.readable || scan.folders.some(folder => !folder.readable || folder.unchecked > 0);
	const missingHashes = old.some(s => !s.body_hash) || next.some(s => !s.body_hash || !s.header_hash);
	const missing = !before || !old.length || !now.folders.length || !now.readable || missingHashes;
	const readable = !incomplete(now) && (!before || !incomplete(before));
	const sameStore = !before?.store || sameIdentity(before.store, now.store);
	const complete = !missing && readable && sameStore && preserved && !remains.length
		&& matched === old.length && !present.size && arrived.length === old.length + next.length;
	const automatic = position === "stayed" ? before !== undefined && readable && !missingHashes && equal(before, now)
		: position === "moved" && complete;
	const reason = typeof position === "object" ? position.blocked : position === "stayed" ? "The original folder is still at the old path"
		: !sameStore ? "The omp session store changed" : !readable ? "Could not verify every session" : !before ? "No pre-move session list"
			: missingHashes ? "No pre-move session hashes" : !old.length ? "No old sessions in the pre-move list" : !now.folders.length ? "No session folders found"
				: complete ? "All old sessions have the new path" : "The session folders differ from the pre-move list";
	const recovery: SessionRecovery = {
		state: complete ? "complete" : missing ? "missing" : "mixed", reason, readable: now.readable,
		snapshot: Boolean(before), matched, expected: old.length, old: show(before, now, "old"), new: show(before, now, "new"),
		...(!automatic && typeof position === "string" ? {
			choice: position === "stayed" ? "keep-old" : "finish-move",
			confirmation: createHash("sha256").update(canonicalJSON([execution, plan.id, position, before, now])).digest("hex"),
		} : {}),
	};
	return { recovery, automatic };
}
