import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { activePolicyFile, linkTarget, policyPaths } from "../paths";
import { hash, stat, sync } from "./engine/disk";
import { checkpoint } from "./journal";
import { scanBlobs } from "./secrets";
import { parseWriterJson } from "../json-text";
import { lockHeld } from "../write";

/** Spheres file history (slice 15, design option D). The live spheres file never moves. Each program writer records
 * an ordered after-image under its policy lock in `kit-journal/policy-images/<seq>.json`, and Kit publishes one
 * snapshot commit per image to `policy/spheres.json` in the Kit repository (kit-git.ts). Old Kit versions read only
 * `<uuid>.json` files directly in `kit-journal`, so they never see this folder. See dev/kit/spheres-file-in-kit.md. */

export const SNAPSHOT = "policy/spheres.json";

/** `before` and `after` are SHA-256 hashes of the file bytes (`before` null: no file). `image` is the after text,
 * absent when the secret scan hit (`secret`). `editorOnly` marks a write that changes only editor keys, which folds
 * into the next commit. `publishing` names the commit the sweep built before it moved the ref. */
export interface PolicyImage { version: 1; seq: number; intent: string; writer: string; before: string | null; after: string;
	state: "intent" | "landed"; editorOnly?: true; secret?: true; image?: string; publishing?: { ref: string; old?: string; commit: string; batch?: number[] };
	/** The physical file the writer renames onto: its resolved path and its folder's identity. */
	dest?: string;
	/** A random ID made with the record: `seq` starts again after Stop, the ID never repeats. */
	id?: string;
	/** The temp file the writer renames and its `device:inode`. A rename keeps the inode: the live file with that inode
	 * means the rename happened, and the temp file still there with it means it did not. */
	afterPath?: string; afterIno?: string }
/** The host flag: snapshots are on for this host. `snapshot` is the hash Start committed. */
export interface PolicyFlag { version: 1; snapshot: string }
export interface ImageFile { file: string; record: PolicyImage }

const recordName = /^(\d+)\.json$/;
export const imagesDir = (journal: string) => path.join(journal, "policy-images");
const flagFile = (journal: string) => path.join(imagesDir(journal), "enabled");
const counterFile = (journal: string) => path.join(imagesDir(journal), "seq");

function writePrivate(file: string, text: string) {
	fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
	const temp = path.join(path.dirname(file), `.kit-image-${randomUUID()}.tmp`);
	try {
		const fd = fs.openSync(temp, "wx", 0o600);
		try { fs.writeFileSync(fd, text); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
		fs.renameSync(temp, file);
		sync(path.dirname(file));
	} finally { fs.rmSync(temp, { force: true }); }
}

export function readFlag(journal: string): PolicyFlag | undefined {
	try {
		const value = JSON.parse(fs.readFileSync(flagFile(journal), "utf8"));
		return value?.version === 1 && typeof value.snapshot === "string" ? value : undefined;
	} catch { return undefined; }
}

export function writeFlag(journal: string, flag: PolicyFlag) { writePrivate(flagFile(journal), JSON.stringify(flag) + "\n"); }

/** Stop history: remove the flag and every open record. */
export function clearImages(journal: string) {
	const dir = imagesDir(journal);
	fs.rmSync(flagFile(journal), { force: true });
	for (const { file } of listImages(journal)) fs.rmSync(file, { force: true });
	fs.rmSync(counterFile(journal), { force: true });
	if (stat(dir)) sync(dir);
}

export function saveImage(file: string, record: PolicyImage) { writePrivate(file, JSON.stringify(record) + "\n"); }

export function dropImage(file: string) {
	fs.rmSync(file, { force: true });
	sync(path.dirname(file));
}

/** Open records in `seq` order. A record that cannot be read counts as missing: its change shows as an outside row. */
export function listImages(journal: string): ImageFile[] {
	const dir = imagesDir(journal);
	if (!stat(dir)?.isDirectory()) return [];
	const out: ImageFile[] = [];
	for (const name of fs.readdirSync(dir)) {
		if (!recordName.test(name)) continue;
		const file = path.join(dir, name);
		try {
			const record = JSON.parse(fs.readFileSync(file, "utf8")) as PolicyImage;
			if (record?.version === 1 && typeof record.seq === "number" && typeof record.after === "string") out.push({ file, record });
		} catch { /* A torn or foreign file is not a record. */ }
	}
	return out.sort((a, b) => a.record.seq - b.record.seq);
}

const EDITOR_KEYS: Record<string, true> = { last: true, seeded: true, mode: true, pattern: true };
const isMap = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);

function parsed(text: string | null) {
	if (text === null) return undefined;
	// The lossless reader: a number that does not round-trip keeps its digits, so 2^53 and 2^53 + 1 differ.
	try { const value = parseWriterJson(text); return isMap(value) ? value : undefined; } catch { return undefined; }
}

function withoutEditorKeys(raw: Record<string, unknown>) {
	const editors = raw.editors;
	if (!isMap(editors) || !isMap(editors.simul)) return raw;
	const simul = Object.fromEntries(Object.entries(editors.simul).filter(([key]) => !Object.hasOwn(EDITOR_KEYS, key) && !key.startsWith("pattern-kept:")));
	return { ...raw, editors: { ...editors, simul } };
}

/** Whether a write changes only `editors.simul.last`, `seeded`, `mode`, `pattern` or `pattern-kept:*`.
 * `repo-in:` and `repo-out:` change what a sphere matches, so they are policy. */
export function editorOnly(before: string | null, after: string) {
	const a = parsed(before), b = parsed(after);
	return !!a && !!b && Bun.deepEquals(withoutEditorKeys(a), withoutEditorKeys(b), true);
}

const changed = (a: unknown, b: unknown) => !Bun.deepEquals(a, b, true);

/** `intent` when the secret scan finds nothing in it; else the writer with a safe label. A sphere or list name can hold
 * a token, and an intent reaches the journal, the outside review and commit messages. */
export function safeIntent(intent: string, writer: string) {
	if (!scanBlobs([{ path: "intent", text: intent }]).length) return intent;
	return scanBlobs([{ path: "intent", text: writer }]).length ? "spheres file change" : `${writer}: spheres file change`;
}

/** The change in words: the writer, then the spheres, lists and keys it touched. Never a value. */
export function intentOf(writer: string, before: string | null, after: string) {
	const a = parsed(before), b = parsed(after);
	if (!b) return writer;
	if (!a) return `${writer}: new spheres file`;
	const parts: string[] = [];
	const byName = (raw: Record<string, unknown>) => new Map((Array.isArray(raw.spheres) ? raw.spheres : [])
		.filter(isMap).filter(row => typeof row.name === "string").map(row => [row.name as string, row]));
	const was = byName(a), now = byName(b);
	for (const [name, row] of now) {
		const old = was.get(name);
		if (!old) { parts.push(`new sphere ${name}`); continue; }
		const fields = [...new Set([...Object.keys(old), ...Object.keys(row)])].filter(key => changed(old[key], row[key]));
		if (fields.length) parts.push(`sphere ${name} (${fields.join(", ")})`);
	}
	for (const name of was.keys()) if (!now.has(name)) parts.push(`removed sphere ${name}`);
	if (!parts.length && changed([...was.keys()], [...now.keys()])) parts.push("sphere order");
	const lists = (raw: Record<string, unknown>) => isMap(raw.lists) ? raw.lists : {};
	const la = lists(a), lb = lists(b);
	for (const name of [...new Set([...Object.keys(la), ...Object.keys(lb)])]) {
		if (!changed(la[name], lb[name])) continue;
		parts.push(`${!(name in la) ? "new list" : !(name in lb) ? "removed list" : "list"} ${name}`);
	}
	const simul = (raw: Record<string, unknown>) => isMap(raw.editors) && isMap(raw.editors.simul) ? raw.editors.simul : {};
	const ea = simul(a), eb = simul(b);
	const keys = new Set<string>();
	for (const key of new Set([...Object.keys(ea), ...Object.keys(eb)])) {
		if (!changed(ea[key], eb[key])) continue;
		// A key such as `repo-in:/folder` names a folder; keep only its kind.
		keys.add(key.includes(":") ? key.slice(0, key.indexOf(":") + 1) : key);
	}
	if (keys.size) parts.push(`editor ${[...keys].join(", ")}`);
	for (const key of new Set([...Object.keys(a), ...Object.keys(b)])) {
		if (["spheres", "lists", "editors"].includes(key) || !changed(a[key], b[key])) continue;
		parts.push(key);
	}
	if (isMap(a.editors) && isMap(b.editors) && changed({ ...a.editors, simul: null }, { ...b.editors, simul: null })) parts.push("editors");
	return parts.length ? `${writer}: ${parts.join("; ")}` : writer;
}

/** Whether this host keeps history for `target`: the flag is on and `target` is the configured spheres file. */
function recording(target: string) {
	const journal = path.dirname(policyPaths().entry);
	if (!readFlag(journal)) return undefined;
	return linkTarget(activePolicyFile(policyPaths().configured)) === linkTarget(target) ? journal : undefined;
}

function readOrNull(file: string) {
	try { return fs.readFileSync(file); }
	catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return null; throw error; }
}

const LOCK_HELPER = path.join(import.meta.dir, "../../tools/spheres-write.sh");

/** The image queue lock: one lock in `policy-images/`, whatever file the spheres file link names now. Each image
 * writer holds it from its record to its mark, and the publisher while it lists, classifies and removes records, so a
 * retargeted link cannot split them across two writer locks. A process that holds it already reuses it. */
export function withQueue<T>(journal: string, fn: () => T): T {
	const lock = path.join(imagesDir(journal), "queue.lock"), owner = path.join(lock, "pid");
	const mine = () => { try { return fs.readFileSync(owner, "utf8").trim() === String(process.pid); } catch { return false; } };
	if (mine()) return fn();
	fs.mkdirSync(imagesDir(journal), { recursive: true, mode: 0o700 });
	const got = Bun.spawnSync(["/bin/sh", LOCK_HELPER, "--lock", lock, String(process.pid), ""], { stdout: "pipe", stderr: "pipe" });
	if (got.exitCode === 3) throw lockHeld(got.stdout.toString().trim(), "spheres file history queue", lock);
	if (got.exitCode !== 0) throw new Error(got.stderr.toString().trim() || `Could not lock ${lock}`);
	try { return fn(); }
	finally { if (mine()) fs.rmSync(lock, { recursive: true, force: true }); }
}

/** The physical destination of a write through `target`: the resolved file path with its folder's device and inode,
 * so a link that names another file (or a folder replaced at the same path) reads as a different destination. */
export function destinationOf(target: string) {
	const file = linkTarget(target), dir = fs.statSync(path.dirname(file), { bigint: true });
	return `${file}\0${dir.dev}:${dir.ino}`;
}

/** `fn` under the image queue lock when this host keeps history for `target`. */
export function withImageQueue<T>(target: string, fn: () => T): T {
	const journal = recording(target);
	return journal ? withQueue(journal, fn) : fn();
}

export function inodeOf(info: { dev: bigint; ino: bigint } | undefined) { return info && `${info.dev}:${info.ino}`; }

/** Writer step 1, under the policy lock with the durable `temp` file in place, just before the rename: record the
 * after-image with state `intent`. Returns undefined when this host keeps no history for `target` or the bytes do not change. */
export function recordIntent(target: string, after: string | Uint8Array, writer: string, temp: string): ImageFile | undefined {
	const journal = recording(target);
	if (!journal) return;
	const before = readOrNull(target), next = Buffer.from(after);
	if (before?.equals(next)) return;
	const text = next.toString("utf8"), beforeText = before?.toString("utf8") ?? null;
	const counter = counterFile(journal);
	const last = Math.max(Number(readOrNull(counter)?.toString().trim()) || 0, ...listImages(journal).map(row => row.record.seq));
	const seq = last + 1;
	writePrivate(counter, `${seq}\n`);
	const secret = scanBlobs([{ path: "spheres.json", text }]).length > 0;
	const afterPath = path.resolve(temp), afterIno = inodeOf(fs.lstatSync(afterPath, { bigint: true }));
	const record: PolicyImage = { version: 1, seq, id: randomUUID(), afterPath, afterIno, dest: destinationOf(target), intent: safeIntent(intentOf(writer, beforeText, text), writer), writer,
		before: before ? hash(before) : null, after: hash(next), state: "intent",
		...(editorOnly(beforeText, text) && { editorOnly: true as const }), ...(secret ? { secret: true as const } : { image: text }) };
	const file = path.join(imagesDir(journal), `${String(seq).padStart(12, "0")}.json`);
	saveImage(file, record);
	checkpoint("policy-image:intent");
	return { file, record };
}

/** Writer step 3, still under the lock: the rename happened. A record the sweep already published stays gone. */
export function recordLanded(image: ImageFile | undefined) {
	if (!image || !stat(image.file)) return;
	image.record.state = "landed";
	saveImage(image.file, image.record);
}

/** A writer's failed step: remove its own record only when its temp file is still at its path with its inode, the
 * proof that the rename did not happen. After a rename (a sync that failed later) the record stays. */
export function abortIntent(image: ImageFile | undefined) {
	const { afterPath, afterIno } = image?.record ?? {};
	if (image && afterPath && afterIno && inodeOf(fs.lstatSync(afterPath, { bigint: true, throwIfNoEntry: false })) === afterIno) dropImage(image.file);
}

/** Steps 1 to 3 around one write of `target`. Call it under the policy lock. */
export function withImage<T>(target: string, after: string | Uint8Array, writer: string, write: (beforeRename: (temp: string) => () => void) => T): T {
	return withImageQueue(target, () => {
		let image: ImageFile | undefined;
		// A failed rename removes its own record before the temp file goes.
		const out = write(temp => { image = recordIntent(target, after, writer, temp); return () => { abortIntent(image); image = undefined; }; });
		checkpoint("policy-image:renamed");
		recordLanded(image);
		return out;
	});
}

// The shell writer (tools/spheres-write.sh) runs `intent REG CANDIDATE` before its rename (stdout: the record path,
// empty for none) and `landed RECORD` after it.
if (import.meta.main) {
	const [verb, first, second] = process.argv.slice(2);
	try {
		if (verb === "intent" && first && second) {
			const image = recordIntent(first, fs.readFileSync(second), "Edit spheres", second);
			if (image) console.log(image.file);
		} else if (verb === "abort" && first && !second) {
			abortIntent({ file: first, record: JSON.parse(fs.readFileSync(first, "utf8")) as PolicyImage });
		} else if (verb === "abort" && first && second) {
			// The intent step failed, maybe after its record: drop the record that names this temp file.
			const journal = recording(first), temp = path.resolve(second);
			if (journal) for (const row of listImages(journal)) if (row.record.state === "intent" && row.record.afterPath === temp) abortIntent(row);
		} else if (verb === "landed" && first) {
			const record = JSON.parse(fs.readFileSync(first, "utf8")) as PolicyImage;
			recordLanded({ file: first, record });
		} else throw new Error("Use policy-image.ts intent REG CANDIDATE | landed RECORD | abort RECORD | abort REG CANDIDATE");
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT" && verb === "landed") process.exit(0);
		console.log(error instanceof Error ? error.message : String(error));
		process.exit(1);
	}
}
