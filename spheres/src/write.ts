import * as fs from "node:fs";
import * as path from "node:path";
import { isMap, type Raw } from "./spheres-file.ts";
import { duplicateKey, numericValue, parseWriterJson } from "./json-text.ts";
import { prepareBasedOn } from "./based-on.ts";
import { assertKitPolicyConsent, ConsentRequired, localState } from "./kit/owners/index.ts";
import { activePolicyFile, files, linkTarget } from "./paths.ts";
import { checkMoveFence } from "./kit/journal";
import { KitRefusal, replaceFile, sync } from "./kit/engine/disk";
import { withImage } from "./kit/policy-image";

export type RefusedCode = "owner-hand" | "unreadable" | "lock-busy" | "target-changed" | "consent";

export class Refused extends Error {
	constructor(readonly code: RefusedCode, message: string) {
		super(message);
		this.name = "Refused";
	}
}

/** Two-space JSON with a final newline, via a temp file in the same folder and a rename. */
export function writeJsonAtomic(file: string, value: unknown, beforeRename?: (temp: string) => (() => void) | void,
	expected?: string | Uint8Array | null): void {
	writeTextAtomic(file, JSON.stringify(value, null, 2) + "\n", beforeRename, expected);
}

/** Text via a durable temp file in the same folder and a rename. The file keeps its mode; a new file gets 0600.
 * `beforeRename` sees the durable temp file (the spheres file history records it) and can return an abort step,
 * which runs before a failed write deletes the temp file. `expected` is what the change was computed from (null: no
 * file): after `beforeRename`, the write is refused when the file no longer holds it. */
export function writeTextAtomic(file: string, text: string, beforeRename?: (temp: string) => (() => void) | void,
	expected?: string | Uint8Array | null): void {
	const dir = path.dirname(file);
	fs.mkdirSync(dir, { recursive: true });
	const mode = (fs.statSync(file, { throwIfNoEntry: false })?.mode ?? 0o600) & 0o7777;
	const tmp = path.join(dir, `.simul-${crypto.randomUUID()}.tmp`);
	const fd = fs.openSync(tmp, "wx", 0o600);
	let abort: (() => void) | void = undefined;
	try {
		try {
			fs.fchmodSync(fd, mode);
			fs.writeFileSync(fd, text);
			fs.fsyncSync(fd);
		} finally { fs.closeSync(fd); }
		abort = beforeRename?.(tmp);
		if (expected === undefined) fs.renameSync(tmp, file);
		else if (!replaceFile(tmp, file, expected))
			throw new Refused("target-changed", `${file} changed during the write; nothing written`);
	} catch (e) {
		abort?.();
		fs.rmSync(tmp, { force: true });
		throw e;
	}
	// The parent can be a link (a linked state folder); sync the folder it names.
	sync(fs.realpathSync(dir));
}

export function pidAlive(pid: number): boolean {
	try {
		process.kill(pid, 0);
		return true;
	} catch (e) {
		return (e as NodeJS.ErrnoException).code !== "ESRCH";
	}
}

const lockHelper = path.resolve(import.meta.dir, "../tools/spheres-write.sh");

/** The refusal for a lock that stays held. `words` is what the lock helper printed: the holder's process ID, nothing,
 * or a sentence of its own. */
export function lockHeld(words: string, what: string, lockDir: string): Refused {
	return new Refused("lock-busy", !words || words === "?" ? `The ${what} lock ${lockDir} is busy`
		: /^\d+$/.test(words) ? `The ${what} is locked by process ${words} (${lockDir})` : words);
}

/** CONTRACT §5 lock. Use the same atomic owner publication and reaping as the shell writer. */
export function withLock<T>(lockDir: string, fn: () => T, opts: { timeoutMs?: number; movedTo?: string; move?: string } = {}): T {
	const timeout = opts.timeoutMs === undefined ? "" : String(Math.max(0, opts.timeoutMs));
	const parent = path.dirname(lockDir), fenceDir = path.join(path.dirname(files().focus), "kit-journal");
	function checkFence() {
		try { checkMoveFence(fenceDir, opts.move); }
		catch (error) { if (error instanceof KitRefusal) throw new Refused("lock-busy", error.message); throw error; }
	}
	// A published bridge can point to a sealed copy. Refuse before creating
	// a lock there or recreating a moved parent; check again under the lock.
	checkFence();
	if (!fs.existsSync(parent)) fs.mkdirSync(parent, { recursive: true });
	const acquired = Bun.spawnSync(["/bin/sh", lockHelper, "--lock", lockDir, String(process.pid), timeout]);
	if (acquired.exitCode === 3) throw lockHeld(acquired.stdout.toString().trim(), "spheres file", lockDir);
	if (acquired.exitCode !== 0) throw new Error(acquired.stderr.toString().trim() || `Could not lock ${lockDir}`);
	const identity = opts.movedTo && fs.lstatSync(lockDir, { bigint: true });
	try {
		checkFence();
		const out = fn();
		if (out instanceof Promise) throw new TypeError("withLock takes a synchronous function");
		return out;
	} finally {
		for (const file of opts.movedTo ? [lockDir, opts.movedTo] : [lockDir]) {
			const current = fs.lstatSync(file, { bigint: true, throwIfNoEntry: false });
			if (!current || (identity && (current.dev !== identity.dev || current.ino !== identity.ino || current.birthtimeNs !== identity.birthtimeNs))) continue;
			fs.rmSync(file, { recursive: true, force: true });
			break;
		}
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

/** The raw spheres file from its text, for writing. Refused when a program cannot write it. `duplicates: "keep"`:
 * `simul edit` opens a file with a repeated key so that the person can remove it. */
export function rawForWrite(file: string, text: string, duplicates: "refuse" | "keep" = "refuse"): Raw {
	let raw: unknown;
	try {
		raw = parseWriterJson(text);
	} catch {
		throw new Refused("unreadable", `${file} is not JSON; not writing`);
	}
	if (!isMap(raw) || numericValue(raw.version) !== 2 || !Array.isArray(raw.spheres))
		throw new Refused("unreadable", `${file} is not a version 2 spheres file; not writing`);
	if (raw.owner !== "tools") throw new Refused("owner-hand", `${file} has owner ${JSON.stringify(raw.owner ?? "hand")}; programs do not write it`);
	const twice = duplicates === "refuse" && duplicateKey(text);
	if (twice) throw new Refused("unreadable", `${file}: ${twice}; not writing`);
	if (isMap(raw.editors) && isMap(raw.editors.simul) && typeof raw.editors.simul.kit_folder === "string") {
		const physical = linkTarget(file);
		try { assertKitPolicyConsent(localState(physical, file), physical); }
		catch (error) {
			if (error instanceof ConsentRequired) throw new Refused("consent", error.message);
			throw error;
		}
	}
	return raw;
}

/** Update under the target lock, preserving unchanged raw number values. `writer` names the change in the spheres
 * file history (slice 15). */
export function updateSpheresFile(file: string, change: (raw: Raw | null) => Raw, opts: { timeoutMs?: number; writer?: string } = {}): Raw {
	const target = linkTarget(activePolicyFile(file));
	return withLock(`${target}.lock`, () => {
		if (linkTarget(activePolicyFile(file)) !== target)
			throw new Refused("target-changed", `${file} changed destination while taking the lock; nothing written`);
		let before: Buffer | null = null;
		try { before = fs.readFileSync(target); }
		catch (e) { if ((e as NodeJS.ErrnoException).code !== "ENOENT") throw e; }
		const start = before && rawForWrite(target, before.toString("utf8"));
		const next = prepareBasedOn(start, change(start));
		const text = JSON.stringify(next, null, 2);
		rawForWrite(target, text);
		withImage(target, text + "\n", opts.writer ?? "Simul", temp => writeTextAtomic(target, text + "\n", temp, before));
		return next;
	}, opts);
}

/** Exported for tests only. */
export function breakStaleForTest(lockDir: string, deadPid: number): boolean {
	return Bun.spawnSync(["/bin/sh", lockHelper, "--lock", lockDir, String(process.pid), "200", String(deadPid)]).exitCode === 0;
}
