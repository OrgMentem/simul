import * as fs from "node:fs";
import * as path from "node:path";
import { isMap, type Raw } from "./spheres-file.ts";
import { numericValue, parseWriterJson } from "./json-text.ts";

export type RefusedCode = "owner-hand" | "unreadable" | "lock-busy" | "target-changed";

export class Refused extends Error {
	constructor(readonly code: RefusedCode, message: string) {
		super(message);
		this.name = "Refused";
	}
}

/** Two-space JSON with a final newline, via a temp file in the same folder and a rename. */
export function writeJsonAtomic(file: string, value: unknown): void {
	writeTextAtomic(file, JSON.stringify(value, null, 2) + "\n");
}

/** Publish a new file without replacing a destination that appeared after the locked read. */
export function createJsonAtomic(file: string, value: unknown): "created" | "exists" | "unsupported" {
	const text = JSON.stringify(value, null, 2) + "\n";
	const tmp = path.join(path.dirname(file), `.${path.basename(file)}.${process.pid}.${Date.now()}.tmp`);
	const fd = fs.openSync(tmp, "wx");
	try {
		try { fs.writeFileSync(fd, text); } finally { fs.closeSync(fd); }
		try {
			fs.linkSync(tmp, file);
		} catch (error) {
			const { code } = error as NodeJS.ErrnoException;
			if (code === "EEXIST") return "exists";
			if (code === "ENOSYS" || code === "ENOTSUP" || code === "EOPNOTSUPP") return "unsupported";
			throw error;
		}
		return "created";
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
 * The real destination, including when the leaf is missing. Resolve each parent before following its leaf link,
 * so a relative link is interpreted from its physical folder, as in the shell writer.
 */
export function linkTarget(file: string): string {
	const resolve = (p: string, depth: number): string => {
		if (depth >= 40) throw new Error(`${file}: too many symbolic links or missing parents`);
		const slash = p.lastIndexOf("/");
		let parent = p.slice(0, slash) || "/";
		// Like cd -P: keep ".." until the filesystem has followed the preceding links.
		parent = fs.statSync(parent, { throwIfNoEntry: false })?.isDirectory()
			? fs.realpathSync.native(parent)
			: resolve(parent, depth + 1);
		const target = `${parent.replace(/\/$/, "")}/${p.slice(slash + 1)}`;
		if (!fs.lstatSync(target, { throwIfNoEntry: false })?.isSymbolicLink()) return target;
		const next = fs.readlinkSync(target);
		return resolve(next.startsWith("/") ? next : `${parent.replace(/\/$/, "")}/${next}`, depth + 1);
	};
	return resolve(file.startsWith("/") ? file : `${process.cwd()}/${file}`, 0);
}

export function pidAlive(pid: number): boolean {
	try {
		process.kill(pid, 0);
		return true;
	} catch (e) {
		return (e as NodeJS.ErrnoException).code !== "ESRCH";
	}
}

const lockHelper = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");

/** CONTRACT §5 lock. Use the same atomic owner publication and reaping as the shell writer. */
export function withLock<T>(lockDir: string, fn: () => T, opts: { timeoutMs?: number } = {}): T {
	const timeout = Math.max(0, opts.timeoutMs ?? 2000);
	fs.mkdirSync(path.dirname(lockDir), { recursive: true });
	const acquired = Bun.spawnSync(["/bin/sh", lockHelper, "--lock", lockDir, String(process.pid), String(timeout)]);
	if (acquired.exitCode === 3) {
		const message = acquired.stdout.toString().trim();
		throw new Refused("lock-busy", !message || message === "?" ? `The spheres file lock ${lockDir} is busy`
			: /^\d+$/.test(message) ? `The spheres file is locked by process ${message} (${lockDir})` : message);
	}
	if (acquired.exitCode !== 0) throw new Error(acquired.stderr.toString().trim() || `Could not lock ${lockDir}`);
	try {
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
		raw = parseWriterJson(text);
	} catch {
		throw new Refused("unreadable", `${file} is not JSON; not writing`);
	}
	if (!isMap(raw) || numericValue(raw.version) !== 2 || !Array.isArray(raw.spheres))
		throw new Refused("unreadable", `${file} is not a version 2 spheres file; not writing`);
	if (raw.owner !== "tools") throw new Refused("owner-hand", `${file} has owner "${raw.owner ?? "hand"}"; programs do not write it`);
	return raw;
}

/** Update under the target lock, preserving unchanged raw number values. */
export function updateSpheresFile(file: string, change: (raw: Raw | null) => Raw, opts: { timeoutMs?: number } = {}): Raw {
	const target = linkTarget(file);
	return withLock(`${target}.lock`, () => {
		if (linkTarget(file) !== target)
			throw new Refused("target-changed", `${file} changed destination while taking the lock; nothing written`);
		const start = readForWrite(target);
		const next = change(start);
		const text = JSON.stringify(next, null, 2);
		rawForWrite(target, text);
		writeTextAtomic(target, text + "\n");
		return next;
	}, opts);
}

/** Exported for tests only. */
export function breakStaleForTest(lockDir: string, deadPid: number): boolean {
	return Bun.spawnSync(["/bin/sh", lockHelper, "--lock", lockDir, String(process.pid), "200", String(deadPid)]).exitCode === 0;
}
