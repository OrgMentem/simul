import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { dlopen } from "bun:ffi";
import { canonicalPath } from "../anchors.ts";
import { files, isUnder } from "../paths.ts";
import { type Change, type Identity, type LinkChange, type Plan, digest, dirIdentity, endpoints, envPath, lstat, ompProfile, rebase, requireParent, run, sameIdentity, syncFile } from "./common.ts";
import { applyRemote, applyWorktree } from "./git.ts";
import { executionOrder } from "./plan.ts";
import { applySpheres } from "./spheres.ts";

type Outcome = "pending" | "success" | "refused" | "unknown";
export interface Result {
	version: 1; id: string; exec_id: string; moved: boolean; refused: string | null; done: string[];
	failed: { id: string; why: string }[]; outcome: Outcome; from: string; to: string; marker: string;
}
export interface Journal extends Result {
	pid: number; started: number; omp_profile: string; steps: string[];
	intent?: { source: Identity; parent: Identity; profile: string; started: number };
}

export const stateDir = () => canonicalPath(envPath(process.env.SIMUL_MOVES_DIR || path.join(path.dirname(files().focus), "moves")));
export function executionId(id: string): string {
	if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$/.test(id)) throw new Error("Invalid move execution id");
	return id;
}
export function journalFile(id: string): string { return path.join(stateDir(), `${executionId(id)}.json`); }

// flock uses an open file description. The omp child inherits it as fd 3, so the lock survives a lost executor.
// Never unlink this file: another process can already hold the open file description for its inode.
const kernel = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", {
	flock: { args: ["i32", "i32"], returns: "i32" },
});
const LOCK_SH = 1, LOCK_EX = 2, LOCK_NB = 4;
function lockPath(dir: string) { return path.join(dir, ".lock"); }

function readJournal(file: string): Journal | null {
	if (!lstat(file)) return null;
	if (!lstat(file)?.isFile()) throw new Error(`${file} is not a journal file`);
	const j = JSON.parse(fs.readFileSync(file, "utf8"));
	if (j.version !== 1 || j.exec_id !== path.basename(file, ".json") || !["pending", "success", "refused", "unknown"].includes(j.outcome))
		throw new Error(`${file} is not a valid move journal`);
	return j;
}

export function statusMove(id: string): { journal: Journal | null; live: boolean } {
	const file = journalFile(id);
	let fd: number;
	try { fd = fs.openSync(lockPath(path.dirname(file)), fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW); }
	catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return { journal: readJournal(file), live: false };
		throw error;
	}
	try {
		const live = kernel.symbols.flock(fd, LOCK_SH | LOCK_NB) !== 0;
		const journal = readJournal(file);
		if (!live && journal?.outcome === "pending" && journal.intent) {
			journal.outcome = "unknown";
			journal.refused = "omp did not leave a confirmed outcome";
			journal.marker = markerFor(journal) ?? journal.marker;
		}
		if (!live && journal?.outcome === "success") {
			const settled = new Set([...journal.done, ...journal.failed.map(row => row.id)]);
			for (const id of journal.steps) {
				if (!settled.has(id)) journal.failed.push({ id, why: "The move stopped before this repair finished" });
			}
		}
		return { live, journal };
	} finally { fs.closeSync(fd); }
}

function save(file: string, journal: Journal) {
	const tmp = path.join(path.dirname(file), `.${journal.exec_id}.${randomUUID()}.tmp`);
	const fd = fs.openSync(tmp, "wx", 0o600);
	try {
		try { fs.writeFileSync(fd, JSON.stringify(journal) + "\n"); fs.fsyncSync(fd); }
		finally { fs.closeSync(fd); }
		fs.renameSync(tmp, file);
		syncFile(path.dirname(file));
	} finally { fs.rmSync(tmp, { force: true }); }
}

const markerName = ".project-move-incomplete.json";
function markerFor(plan: Pick<Plan, "from" | "to" | "omp_profile">) {
	const paths = [path.join(plan.to, markerName), path.join(plan.from, markerName), path.join(plan.omp_profile, markerName)];
	return paths.find(p => lstat(p)) ?? null;
}

function hook(point: string) {
	if (process.env.SIMUL_MOVE_TEST_CRASH === point) process.kill(process.pid, "SIGKILL");
}
function effect(id: string, fn: () => void) {
	hook(`before:${id}`);
	fn();
	hook(`after:${id}`);
}
const why = (e: unknown) => e instanceof Error ? e.message : String(e);

function launchOmp(plan: Plan, journal: Journal, file: string, lock: number) {
	const { from, to, source, parent } = plan;
	if (!source || !parent) throw new Error("The plan has no folder identities");
	const current = endpoints(from, to);
	const marker = markerFor(plan);
	if (marker) {
		journal.outcome = "unknown";
		journal.refused = "omp has an incomplete move marker";
		journal.marker = marker;
	} else if (plan.refuse || current.refuse || current.from !== from || current.to !== to || !sameIdentity(source, current.source) || !sameIdentity(parent, current.parent)) {
		journal.outcome = "refused";
		journal.refused = plan.refuse ?? current.refuse ?? "The folder identities changed since the plan";
	} else if (ompProfile() !== plan.omp_profile || isUnder(plan.omp_profile, from) || isUnder(plan.omp_profile, to)) {
		journal.outcome = "refused";
		journal.refused = "The omp profile changed or lies inside the move";
	} else if (!(process.env.SIMUL_OMP_BIN || Bun.which("omp"))) {
		journal.outcome = "refused";
		journal.refused = "omp is not on PATH";
	} else {
		hook("before:omp");
		journal.intent = { source, parent, profile: plan.omp_profile, started: Date.now() };
		save(file, journal);
		hook("before-launch:omp");
		const r = run([process.env.SIMUL_OMP_BIN || "omp", "mv", from, to], 180_000, { cwd: path.dirname(file), fd: lock });
		hook("after-side-effect:omp");
		const sourceNow = dirIdentity(from), destNow = dirIdentity(to), incomplete = markerFor(plan);
		const sameParent = canonicalPath(path.dirname(to)) === path.dirname(to) && sameIdentity(parent, dirIdentity(path.dirname(to)));
		const printedDestination = r.stdout === to || r.stdout === `${to}\n`;
		if (r.status === 0 && printedDestination && !lstat(from) && sameIdentity(destNow, source) && sameParent && !incomplete) {
			journal.outcome = "success";
			journal.moved = true;
			journal.done.push("omp");
		} else if (r.status !== null && r.status !== 0 && sameIdentity(sourceNow, source) && canonicalPath(from) === from && !lstat(to) && sameParent && !incomplete) {
			journal.outcome = "refused";
			journal.refused = r.stderr?.trim().slice(0, 2048) || `omp mv exited with status ${r.status}`;
		} else {
			journal.outcome = "unknown";
			journal.refused = "omp did not leave a confirmed outcome";
			if (incomplete) journal.marker = incomplete;
		}
	}
	save(file, journal);
	hook("after:omp");
}

function applyLink(change: LinkChange, at: (p: string) => string) {
	const file = at(change.target.path), parent = change.target.parent;
	requireParent(file, parent);
	if (!lstat(file)?.isSymbolicLink()) throw new Error(`${file} is not the planned symbolic link`);
	const value = fs.readlinkSync(file);
	if (value === change.desired) return;
	if (value !== change.expected) throw new Error(`${file} changed since the plan`);
	const temp = path.join(path.dirname(file), `.simul-link-${randomUUID()}`);
	fs.symlinkSync(change.desired, temp);
	try {
		requireParent(file, parent);
		if (!lstat(file)?.isSymbolicLink() || fs.readlinkSync(file) !== change.expected) throw new Error(`${file} changed during repair`);
		fs.renameSync(temp, file);
		syncFile(path.dirname(file));
	} finally { fs.rmSync(temp, { force: true }); }
}

export function validatedPlan(value: unknown): Plan {
	const p = value as Plan;
	if (!p || p.version !== 1 || typeof p.id !== "string" || !path.isAbsolute(p.from) || !path.isAbsolute(p.to) || p.id !== digest(p))
		throw new Error("The move plan has a different consent digest");
	return p;
}

export function applyMove(plan: Plan, id: string, only: string[], givenJournal?: string): Result {
	const file = journalFile(id), dir = path.dirname(file);
	if (givenJournal && envPath(givenJournal) !== file && canonicalPath(envPath(givenJournal)) !== file)
		throw new Error(`The move journal must be ${file}`);
	if (isUnder(dir, plan.from) || isUnder(dir, plan.to)) throw new Error("The move journal must be outside both folders");
	const { from, to } = plan, fresh: Journal = { version: 1, id: plan.id, exec_id: id, from, to,
		marker: path.join(to, markerName), pid: process.pid, started: Math.floor(performance.timeOrigin), omp_profile: plan.omp_profile,
		moved: false, refused: null, outcome: "pending", done: [], failed: [], steps: plan.changes.filter(c => c.kind !== "omp_mv").map(c => c.id) };
	const selected = new Set(only);
	for (const change of selected) {
		if (change === "omp" || !plan.changes.some(c => c.id === change)) throw new Error(`Cannot retry move change ${change}`);
	}
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const lock = fs.openSync(lockPath(dir), fs.constants.O_CREAT | fs.constants.O_RDWR | fs.constants.O_NOFOLLOW, 0o600);
	try {
		if (kernel.symbols.flock(lock, LOCK_EX | LOCK_NB) !== 0) return { ...fresh, refused: "moves_locked" };
		const saved = readJournal(file);
		if (saved && (saved.id !== plan.id || saved.from !== from || saved.to !== to || saved.omp_profile !== plan.omp_profile))
			throw new Error("The execution id belongs to a different move plan");
		const j = saved ?? fresh;
		if (j.outcome === "pending" && j.intent) {
			j.outcome = "unknown";
			j.refused = "omp did not leave a confirmed outcome";
			j.marker = markerFor(plan) ?? j.marker;
			save(file, j);
		}
		if (only.length && j.outcome !== "success") return { ...j, refused: j.refused ?? "Retry needs a confirmed omp move" };
		if (j.outcome === "refused" || j.outcome === "unknown") return j;
		j.pid = fresh.pid; j.started = fresh.started;
		save(file, j);
		if (j.outcome === "pending") {
			if (plan.refuse) { j.outcome = "refused"; j.refused = plan.refuse; save(file, j); return j; }
			launchOmp(plan, j, file, lock);
			if (j.outcome !== "success") return j;
		}
		const at = (p: string) => rebase(p, from, to);
		const done = new Set(j.done);
		const runChange = (change: Exclude<Change, { kind: "omp_mv" }>) => {
			if (canonicalPath(to) !== to || !sameIdentity(dirIdentity(to), plan.source) || lstat(from) || markerFor(plan))
				throw new Error("The destination no longer proves this move");
			if (change.kind === "worktree") applyWorktree(change, at, effect);
			else if (change.kind === "link") applyLink(change, at);
			else if (change.kind === "remote") applyRemote(change, at, id, effect);
			else applySpheres(change, from, to, at);
		};
		for (const change of [...plan.changes].sort(executionOrder)) {
			if (change.kind === "omp_mv" || done.has(change.id) || (only.length && !selected.has(change.id))) continue;
			j.failed = j.failed.filter(row => row.id !== change.id);
			try {
				effect(change.id, () => runChange(change));
				done.add(change.id); j.done.push(change.id);
			} catch (e) { j.failed.push({ id: change.id, why: why(e) }); }
			save(file, j);
		}
		return j;
	} finally { fs.closeSync(lock); }
}
