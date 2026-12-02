import * as fs from "node:fs";
import * as path from "node:path";
import { isMap, type Raw } from "./spheres-file.ts";
import { parseJsonSources, stringifyJsonSources, trackJsonWrites } from "./json-text.ts";

export type RefusedCode = "owner-hand" | "unreadable" | "lock-busy";

export class Refused extends Error {
	constructor(readonly code: RefusedCode, message: string) {
		super(message);
		this.name = "Refused";
	}
}

/** Two-space JSON with a final newline, via a temp file in the same folder and a rename. */
export function writeJsonAtomic(file: string, value: unknown): void {
	writeTextAtomic(file, stringifyJsonSources(value, 2) + "\n");
}

/** Publish a new file without replacing a destination that appeared after the locked read. */
export function createJsonAtomic(file: string, value: unknown): boolean {
	const text = stringifyJsonSources(value, 2) + "\n";
	const tmp = path.join(path.dirname(file), `.${path.basename(file)}.${process.pid}.${Date.now()}.tmp`);
	const fd = fs.openSync(tmp, "wx");
	try {
		try { fs.writeFileSync(fd, text); } finally { fs.closeSync(fd); }
		try {
			fs.linkSync(tmp, file);
		} catch (error) {
			const { code } = error as NodeJS.ErrnoException;
			if (code === "EEXIST") return false;
			if (code !== "ENOSYS" && code !== "ENOTSUP" && code !== "EOPNOTSUPP") throw error;
			if (fs.lstatSync(file, { throwIfNoEntry: false })) return false;
			const staged = fs.lstatSync(tmp);
			const moved = Bun.spawnSync(["mv", process.platform === "darwin" ? "-nh" : "-nT", tmp, file]);
			const destination = fs.lstatSync(file, { throwIfNoEntry: false });
			if (fs.lstatSync(tmp, { throwIfNoEntry: false }) && destination) return false;
			// Darwin mv can move into a directory that appeared after the check.
			if (destination?.isDirectory()) {
				const inside = path.join(file, path.basename(tmp));
				const entry = fs.lstatSync(inside, { throwIfNoEntry: false });
				if (entry?.dev === staged.dev && entry.ino === staged.ino) fs.unlinkSync(inside);
				return false;
			}
			if (moved.exitCode !== 0 || destination?.dev !== staged.dev || destination.ino !== staged.ino)
				throw new Error(`could not create ${file}: ${moved.stderr.toString().trim()}`);
		}
		return true;
	} finally {
		fs.rmSync(tmp, { force: true });
	}
}

/** Text via a temp file in the same folder and a rename. */
export function writeTextAtomic(file: string, text: string): void {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	const tmp = path.join(path.dirname(file), `.${path.basename(file)}.${process.pid}.${Date.now()}.tmp`);
	try {
		fs.writeFileSync(tmp, text);
		fs.renameSync(tmp, file);
	} catch (e) {
		fs.rmSync(tmp, { force: true });
		throw e;
	}
}

/**
 * The file that `file` names: `file` itself, or the end of its chain of symbolic links (also when that end is
 * missing). A writer locks, reads and renames there, so a link stays a link and the writers of one file take one lock.
 */
export function linkTarget(file: string): string {
	let p = file;
	for (let hops = 0; hops <= 40; hops++) {
		let st: fs.Stats;
		try {
			st = fs.lstatSync(p);
		} catch (e) {
			if ((e as NodeJS.ErrnoException).code === "ENOENT") return p;
			throw e;
		}
		if (!st.isSymbolicLink()) return p;
		p = path.resolve(path.dirname(p), fs.readlinkSync(p));
	}
	throw new Error(`${file}: more than 40 symbolic links`);
}

export function pidAlive(pid: number): boolean {
	try {
		process.kill(pid, 0);
		return true;
	} catch (e) {
		return (e as NodeJS.ErrnoException).code !== "ESRCH";
	}
}

function lockPid(lockDir: string): number | null {
	try {
		const n = Number.parseInt(fs.readFileSync(path.join(lockDir, "pid"), "utf8").trim(), 10);
		return Number.isInteger(n) && n > 0 ? n : null;
	} catch {
		return null;
	}
}

const sleep = (ms: number) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

/**
 * Remove a lock whose pid is dead. A second lock (`.break`) makes the re-check and removal one step,
 * so a writer acting on an old reading cannot remove a lock that another writer took meanwhile.
 * The `.break` lock follows the same rule: removed only when its own pid is dead.
 */
function breakStale(lockDir: string, deadPid: number): boolean {
	const brk = `${lockDir}.break`;
	try {
		fs.mkdirSync(brk);
	} catch (e) {
		if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e;
		const holder = lockPid(brk);
		if (holder !== null && !pidAlive(holder)) fs.rmSync(brk, { recursive: true, force: true });
		return false;
	}
	try {
		fs.writeFileSync(path.join(brk, "pid"), `${process.pid}\n`);
		if (lockPid(lockDir) !== deadPid) return false;
		fs.rmSync(lockDir, { recursive: true, force: true });
		return true;
	} finally {
		fs.rmSync(brk, { recursive: true, force: true });
	}
}

/** CONTRACT §5 lock. Retries for timeoutMs; removes another lock only when its pid is dead; never by age. */
export function withLock<T>(lockDir: string, fn: () => T, opts: { timeoutMs?: number } = {}): T {
	const deadline = Date.now() + (opts.timeoutMs ?? 2000);
	fs.mkdirSync(path.dirname(lockDir), { recursive: true });
	for (;;) {
		try {
			fs.mkdirSync(lockDir);
			break;
		} catch (e) {
			if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e;
		}
		const pid = lockPid(lockDir);
		if (pid !== null && !pidAlive(pid) && breakStale(lockDir, pid)) continue;
		if (Date.now() >= deadline)
			throw new Refused("lock-busy", `the spheres file is locked by ${pid === null ? "another program" : `process ${pid}`} (${lockDir})`);
		sleep(50);
	}
	try {
		fs.writeFileSync(path.join(lockDir, "pid"), `${process.pid}\n`);
		const out = fn();
		if (out instanceof Promise) throw new TypeError("withLock takes a synchronous function");
		return out;
	} finally {
		fs.rmSync(lockDir, { recursive: true, force: true });
	}
}

/** Read the raw spheres file for writing: null = no file. Refused when it exists but cannot be written by a program. */
export function readForWrite(file: string): Raw | null {
	let text: string;
	try {
		text = fs.readFileSync(file, "utf8");
	} catch (e) {
		if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
		throw e;
	}
	return rawForWrite(file, text);
}

/** The raw spheres file from its text, for writing. Refused when a program cannot write it. */
export function rawForWrite(file: string, text: string): Raw {
	let raw: unknown;
	try {
		raw = parseJsonSources(text);
	} catch {
		throw new Refused("unreadable", `${file} is not JSON; not writing`);
	}
	if (!isMap(raw) || raw.version !== 2 || !Array.isArray(raw.spheres))
		throw new Refused("unreadable", `${file} is not a version 2 spheres file; not writing`);
	if (raw.owner !== "tools") throw new Refused("owner-hand", `${file} has owner "${raw.owner ?? "hand"}"; programs do not write it`);
	return raw;
}

/** Update under the target lock. Change the original objects in place, or copy known unchanged fields before editing. */
export function updateSpheresFile(file: string, change: (raw: Raw | null) => Raw, opts: { timeoutMs?: number } = {}): Raw {
	const target = linkTarget(file);
	return withLock(`${target}.lock`, () => {
		const start = readForWrite(target);
		trackJsonWrites(start);
		const next = change(start);
		const text = stringifyJsonSources(next, 2);
		rawForWrite(target, text);
		writeTextAtomic(target, text + "\n");
		return next;
	}, opts);
}

/** Exported for tests only. */
export const breakStaleForTest = breakStale;
