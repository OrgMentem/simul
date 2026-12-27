import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { dlopen } from "bun:ffi";
import { errno, KitRefusal, readText, refuse, renameNew, stat, sync, under } from "./engine/disk";
import { stepPaths, type Plan, type Step } from "./engine/steps";
import { parseKitJson } from "./engine/fields";
import { parseWriterJson } from "../json-text";
import type { Request } from "./engine/plan";
import type { LocalState } from "./owners/index";

export interface Journal { version: 1; host: string; plan: Plan; phase: "planned" | "pending" | "done" | "undone" | "kept"; cursor: number; intent?: number; inverse: (Step | null)[]; parent?: string; undo?: string; request?: Request; effect?: string; createdAt?: number; reservation?: string; closed?: true;
	/** When the change finished: Recent changes and "later than" order by it. */
	appliedAt?: number;
	/** What decided loading as this change left it (`loadStamp`): a reverse gesture runs its Undo only while it holds. */
	loads?: string;
	git?: KitCommit;
	reachChecked?: true; checkedProject?: string; retained?: { path: string; message: string }[];
	adoptionRefusals?: Record<string, { choice: "done" | "undo"; why: string }>;
	reachProgress?: { key: string; remaining: number; unchecked: { path: string; message: string }[] };
	keptFolders?: string[]; returnFrom?: FolderReturn }
interface FolderReturn { steps: Step[]; cursor: number; intent?: number; inverse: (Step | null)[] }
/** A blob Kit recorded in the Kit folder's repository: Git's mode string and object ID. */
export interface GitBlob { mode: string; oid: string }
/** A plaintext secret found before a commit or push: never the value. */
/** `server`, `in` and `key` name the MCP field when a current hit is exactly one such field. */
export interface SecretHit { path: string; line: number; category: string; commit?: string; server?: string; in?: "env" | "headers"; key?: string }
/** One operation's commit in a Kit folder with Git. `before` is recorded before the first write and `after` with the last
 * step's receipt, both relative to `root`; an absent `before` or `after` means Kit could not record it, never an
 * empty folder. Their contents live only in `images`: files sealed to the host's Kit key (without a key, only in the
 * process that ran the operation). Kit rebuilds Git objects from them in a temporary store for each commit.
 * `publishing` names the commit and the exact ref before Kit moves the ref, so recovery can finish it.
 * "not-committed" is "applied, not committed": a retry commits `after` onto the current HEAD and never applies the
 * operation again. `policy` marks an operation that writes the spheres file while its history is on: its images hold
 * the live file as `policy/spheres.json` (slice 15). Spheres file images of other writers live in `policy-images/`,
 * which `entries` never reads. */
/** `folded`: the editor-only spheres file records this Apply's commit carries; Kit drops them once the commit lands. */
export interface KitCommit { root: string; paths: string[]; before?: Record<string, GitBlob>; after?: Record<string, GitBlob>; policy?: true; folded?: string[];
	images?: { before?: string; after?: string };
	publishing?: { ref: string; old?: string; commit: string; changes: { path: string; to: GitBlob | null }[] };
	state: "applying" | "committed" | "unchanged" | "not-committed"; commit?: string; reason?: string; secrets?: SecretHit[]; notices?: string[] }

export interface OpenAdoption { id: string; source: string; phase: "pending" | "done" | "undoing"; undo?: string; remaining?: number }
const kernel = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", { flock: { args: ["i32", "i32"], returns: "i32" } });
export class JournalBusy extends KitRefusal {
	constructor() {
		super("Another Kit command is writing on this host; try again");
	}
}
/** The journal for this ID does not exist here or belongs to another host; retrying cannot load it. */
export class JournalMissing extends KitRefusal {
	constructor(readonly id: string, message: string) { super(message); }
}
/** A move owns the policy and the Kit receipts until it records both repairs. */
export function checkMoveFence(dir: string, move?: string): string | undefined {
	const fence = path.join(dir, ".folder-move");
	if (!stat(fence)) return;
	const { file } = parseKitJson(readText(fence), "The folder move fence is not valid JSON") as { file: string };
	if (file === move) return;
	// Only the owner can settle another part of this move, even after its final policy receipt.
	if (move !== undefined) refuse(`Finish the folder move ${path.basename(file, ".json")} before changing Kit`, "Recover move");
	const j = parseKitJson(readText(file), "The folder move journal is not valid JSON") as {
		kit_bridge?: { done?: boolean }; exec_id: string; intent?: { source: { dev: string; ino: string } };
		from: string; to: string; marker?: string; outcome?: string; done: string[];
	};
	if (j.kit_bridge && !j.kit_bridge.done)
		refuse(`Finish the folder move ${j.exec_id} before changing Kit`, "Recover move");
	const untouched = j.intent && j.from && stat(j.from);
	if (j.intent && j.outcome !== "refused" && !j.done.includes("spheres") &&
		(!untouched?.isDirectory() || String(untouched.dev) !== j.intent.source.dev || String(untouched.ino) !== j.intent.source.ino
			|| stat(j.to) || (j.marker && stat(j.marker)))) refuse(`Finish the folder move ${j.exec_id} before changing Kit`, "Recover move");
	return fence;
}

function privateDir(dir: string) {
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const info = stat(dir);
	if (!info?.isDirectory() || Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) refuse(`Kit needs a private journal directory: ${dir}`);
}

export function withJournal<T>(ctx: Pick<LocalState, "dir">, work: (fd: number) => T, move?: string, waitMs = 0): T {
	privateDir(ctx.dir);
	const fd = fs.openSync(path.join(ctx.dir, ".lock"), fs.constants.O_CREAT | fs.constants.O_NOFOLLOW | fs.constants.O_RDWR, 0o600);
	try {
		const until = Date.now() + waitMs;
		while (kernel.symbols.flock(fd, 2 | 4) !== 0) {
			if (Date.now() >= until) throw new JournalBusy();
			Bun.sleepSync(50);
		}
		const stale = checkMoveFence(ctx.dir, move);
		if (stale) { fs.unlinkSync(stale); sync(ctx.dir); }
		return work(fd);
	} finally { fs.closeSync(fd); }
}

export function withPolicyLease<T>(lock: string, work: (fd: number) => T): T {
	const fd = fs.openSync(lock, fs.constants.O_RDONLY | fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW);
	try {
		if (kernel.symbols.flock(fd, 2 | 4) !== 0) refuse(`Could not lease the policy lock: ${lock}`);
		return work(fd);
	} finally { fs.closeSync(fd); }
}

export function save(file: string, value: unknown) {
	fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
	const temp = path.join(path.dirname(file), `.kit-journal-${randomUUID()}.tmp`);
	try {
		const fd = fs.openSync(temp, "wx", 0o600);
		try { fs.writeFileSync(fd, JSON.stringify(value) + "\n"); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
		fs.renameSync(temp, file);
		sync(path.dirname(file));
	} finally { fs.rmSync(temp, { force: true }); }
}
export function journalPath(ctx: LocalState, id: string) {
	if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(id)) refuse("Expected a plan ID from this host");
	return path.join(ctx.dir, `${id}.json`);
}
const journalFile = /^([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\.json$/;

function legacyRecord(file: string): { host: string; plan?: { id?: unknown }; grants?: unknown } | undefined {
	const info = stat(file);
	if (!info?.isFile() || Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) return;
	try {
		const value = JSON.parse(readText(file));
		if (value?.version === 1 && typeof value.host === "string" && value.host) return value;
	} catch { /* An unreadable record names no host. */ }
}

/** Journals and consent saved before the host ID carry the hostname. Keep this host's own records loading.
 * A record under another hostname may be another host's in shared state, so it never names this install. */
function legacyHost(dir: string, consent: string) {
	const hostname = os.hostname();
	const granted = legacyRecord(consent);
	if (granted?.host === hostname && Array.isArray(granted.grants)) return hostname;
	for (const name of fs.readdirSync(dir)) {
		const id = journalFile.exec(name)?.[1];
		const j = id ? legacyRecord(path.join(dir, name)) : undefined;
		if (j && j.host === hostname && j.plan?.id === id) return hostname;
	}
}

/** Kit marks journals and consent with an ID stored once per install, because the hostname can change. */
export function hostId(dir: string, consent: string): string {
	const file = path.join(dir, ".host-id");
	for (;;) {
		privateDir(dir);
		const info = stat(file);
		if (info) {
			if (!info.isFile() || Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) refuse(`The Kit host ID is not private: ${file}`);
			const id = readText(file).trim();
			if (!id) refuse(`The Kit host ID is empty: ${file}`);
			return id;
		}
		const temp = path.join(dir, `.host-id-${randomUUID()}.tmp`);
		try {
			const fd = fs.openSync(temp, "wx", 0o600);
			try { fs.writeFileSync(fd, `${legacyHost(dir, consent) ?? randomUUID()}\n`); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
			// Another process may store its ID first. Then both use that one.
			try { renameNew(temp, file); } catch (error) { if (!stat(file)) throw error; }
		} finally { fs.rmSync(temp, { force: true }); }
	}
}

function read(id: string, file: string) {
	const info = stat(file);
	if (info && (Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!())) refuse(`The Kit journal is not private: ${file}`);
	// The lossless reader: a policy value such as 2^53 + 1 in a Restore draft keeps its digits for Apply and Undo.
	// Read outside the parse: a missing file stays ENOENT, which load reports as a missing journal.
	const text = readText(file);
	let j: Journal;
	try { j = parseWriterJson(text) as Journal; }
	catch { refuse("The Kit journal is not valid JSON"); }
	if (j.version !== 1 || j.plan.id !== id) throw new JournalMissing(id, `The Kit journal is not valid: ${file}`);
	return j;
}

export function load(ctx: LocalState, id: string): Journal {
	const file = journalPath(ctx, id);
	try {
		const j = read(id, file);
		if (j.host !== ctx.host) throw new JournalMissing(id, `The Kit journal is not for this host: ${file}`);
		return j;
	} catch (error) {
		if (errno(error) === "ENOENT") throw new JournalMissing(id, `No Kit operation with ID ${id} exists on this host`);
		throw error;
	}
}

/** A journal for another host cannot be resumed here, so it must not block this host's work. */
export function* entries(ctx: LocalState, op?: Journal["plan"]["op"] | readonly Journal["plan"]["op"][]) {
	if (!stat(ctx.dir)) return;
	const names = op === undefined ? undefined : (typeof op === "string" ? [op] : op).map(name => `"${name}"`);
	for (const file of fs.readdirSync(ctx.dir)) {
		const hit = journalFile.exec(file);
		if (!hit) continue;
		const at = path.join(ctx.dir, file);
		// No journal is removed, and a parse costs far more than a read. `save` writes an operation's name as it is,
		// so a walk for some operations parses no journal that names none of them. Only a reader may ask for these.
		if (names) {
			const text = readText(at);
			if (!names.some(name => text.includes(name))) continue;
		}
		const j = read(hit[1], at);
		if (j.host === ctx.host) yield j;
	}
}

/** Caller holds the journal lock. Preserve a refusal even if the window never gets its reply. */
export function recordAdoptionRefusal(ctx: LocalState, id: string, token: string, choice: "done" | "undo", why: string) {
	const j = load(ctx, id);
	if (j.plan.op !== "adopt-bundle" || j.phase === "undone" || j.closed || (j.adoptionRefusals && Object.hasOwn(j.adoptionRefusals, token))) return;
	(j.adoptionRefusals ??= {})[token] = { choice, why };
	save(journalPath(ctx, id), j);
}

/** A move must leave the paths in an open adoption or its Undo intact. */
export function adoptionInMove(ctx: LocalState, from: string, to: string): OpenAdoption | undefined {
	for (const j of entries(ctx)) {
		const source = j.plan.kitFolder?.source;
		if (!source || j.plan.op !== "adopt-bundle" || j.closed || (j.phase !== "pending" && j.phase !== "done")) continue;
		if ([source, ...j.plan.steps.flatMap(stepPaths)].some(file => under(file, from) || under(file, to) || under(from, file) || under(to, file))) {
			return { id: j.plan.id, source, phase: j.undo ? "undoing" : j.phase, undo: j.undo, remaining: j.reachProgress?.remaining };
		}
	}
}
export function checkpoint(point: string) {
	if (process.env.SIMUL_KIT_TEST_CRASH === point) process.kill(process.pid, "SIGKILL");
}
