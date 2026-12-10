import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { dlopen } from "bun:ffi";
import { errno, KitRefusal, readText, refuse, stat, sync, under } from "./engine/disk";
import { stepPaths, type Plan, type Step } from "./engine/steps";
import { parseKitJson } from "./engine/fields";
import type { Request } from "./engine/plan";
import type { LocalState } from "./owners/index";

export interface Journal { version: 1; host: string; plan: Plan; phase: "planned" | "pending" | "done" | "undone" | "kept"; cursor: number; intent?: number; inverse: (Step | null)[]; parent?: string; undo?: string; request?: Request; effect?: string; createdAt?: number; reservation?: string; closed?: true;
	reachChecked?: true; checkedProject?: string; retained?: { path: string; message: string }[];
	adoptionRefusals?: Record<string, { choice: "done" | "undo"; why: string }>;
	reachProgress?: { key: string; remaining: number; unchecked: { path: string; message: string }[] };
	keptFolders?: string[]; returnFrom?: FolderReturn }
interface FolderReturn { steps: Step[]; cursor: number; intent?: number; inverse: (Step | null)[] }

export interface OpenAdoption { id: string; source: string; phase: "pending" | "done" | "undoing"; undo?: string; remaining?: number }
const kernel = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", { flock: { args: ["i32", "i32"], returns: "i32" } });
export class JournalBusy extends KitRefusal {
	constructor() {
		super("Another Kit command is writing on this host; try again");
	}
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

export function withJournal<T>(ctx: Pick<LocalState, "dir">, work: (fd: number) => T, move?: string): T {
	fs.mkdirSync(ctx.dir, { recursive: true, mode: 0o700 });
	const info = stat(ctx.dir);
	if (!info?.isDirectory() || Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) refuse(`Kit needs a private journal directory: ${ctx.dir}`);
	const fd = fs.openSync(path.join(ctx.dir, ".lock"), fs.constants.O_CREAT | fs.constants.O_NOFOLLOW | fs.constants.O_RDWR, 0o600);
	try {
		if (kernel.symbols.flock(fd, 2 | 4) !== 0) throw new JournalBusy();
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
export function load(ctx: LocalState, id: string): Journal {
	const file = journalPath(ctx, id);
	try {
		const info = stat(file);
		if (info && (Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!())) refuse(`The Kit journal is not private: ${file}`);
		const j = parseKitJson(readText(file), "The Kit journal is not valid JSON") as Journal;
		if (j.version !== 1 || j.host !== ctx.host || j.plan.id !== id) refuse(`The Kit journal is not for this host: ${file}`);
		return j;
	} catch (error) {
		if (errno(error) === "ENOENT") refuse(`No Kit operation with ID ${id} exists on this host`);
		throw error;
	}
}

export function* entries(ctx: LocalState) {
	if (!stat(ctx.dir)) return;
	for (const file of fs.readdirSync(ctx.dir)) {
		const hit = /^([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\.json$/.exec(file);
		if (hit) yield load(ctx, hit[1]);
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
