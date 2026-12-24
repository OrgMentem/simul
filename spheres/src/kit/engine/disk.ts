import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { CString, dlopen } from "bun:ffi";
import { linkTarget } from "../../paths";

export class KitRefusal extends Error {
	/** The file or folder that the refusal's action opens. */
	target?: string;
	constructor(message: string, readonly actions: string[] = []) { super(message); }
}

/** A refusal that one edited field caused: Kit shows it at that field. `changed`: the file on disk no longer holds
 * the value the field showed, so the view loads the values again. */
export class FieldRefusal extends KitRefusal {
	constructor(message: string, readonly field: string, readonly changed = false, actions: string[] = []) { super(message, actions); }
}

export function refuse(message: string, ...actions: string[]): never { throw new KitRefusal(message, actions); }
export function refuseAt(target: string, message: string, ...actions: string[]): never {
	const error = new KitRefusal(message, actions);
	error.target = target;
	throw error;
}
export const errno = (error: unknown) => (error as NodeJS.ErrnoException).code;
export function stat(file: string) {
	try { return fs.lstatSync(file, { bigint: true }); }
	catch (error) { if (errno(error) === "ENOENT") return null; throw error; }
}
export const hash = (bytes: string | Uint8Array) => createHash("sha256").update(bytes).digest("hex");
export const mode = (info: fs.BigIntStats) => Number(info.mode & 0o777n);
export const equal = (a: unknown, b: unknown) => Bun.deepEquals(a, b);
export const exists = (file: string) => stat(file) !== null;
/** Kit moves and copies only plain files and folders: say what else `file` is. */
export function refuseNotPlain(file: string, info: fs.BigIntStats | null): asserts info is fs.BigIntStats {
	if (info?.isDirectory() || info?.isFile() && info.nlink === 1n) return;
	if (info?.isSymbolicLink()) {
		const target = path.resolve(path.dirname(file), fs.readlinkSync(file));
		refuseAt(target, `${file} is a link to ${target}. Kit changes only plain files and folders.`, "Open source");
	}
	if (info?.isFile()) refuseAt(file, `${file} has other hard links. Kit changes only plain files and folders.`, "Open source");
	refuse(info ? `${file} is not a file or folder. Kit changes only plain files and folders.` : `${file} is missing`);
}
export const under = (file: string, root: string) => file === root || file.startsWith(root === "/" ? root : `${root}/`);
export function absolute(value: unknown): string {
	if (typeof value !== "string" || !path.isAbsolute(value) || value.includes("\0")) refuse("An absolute path is required");
	return path.resolve(value);
}
export function real(file: string): string {
	let dir = file;
	const tail: string[] = [];
	while (!exists(dir)) { tail.unshift(path.basename(dir)); dir = path.dirname(dir); }
	try { return path.join(fs.realpathSync(dir), ...tail); }
	catch (error) { if (errno(error) === "ENOENT") return path.join(linkTarget(dir), ...tail); throw error; }
}
export function plainPath(file: string): string {
	if (real(file) !== file) refuse(`A symbolic link changes the write path: ${file}`, "Open source");
	return file;
}

export interface NodeEvidence { dev: string; ino: string; birth: string; digest: string; type: "file" | "dir" }
interface Entry { name: string; type: "file" | "dir"; mode: number; digest?: string }
export function tree(file: string): Entry[] {
	const entries: Entry[] = [];
	const visit = (name: string) => {
		const target = path.join(file, name), before = stat(target);
		refuseNotPlain(target, before);
		if (before.isDirectory()) {
			entries.push({ name, type: "dir", mode: mode(before) });
			for (const entry of fs.readdirSync(target).sort()) {
				if (entry === ".git") refuse(`A Git checkout is inside ${target}`, "Open source");
				visit(path.join(name, entry));
			}
		} else entries.push({ name, type: "file", mode: mode(before), digest: hash(readBytes(target)) });
		const after = stat(target);
		if (!after || after.ino !== before.ino || after.dev !== before.dev || after.ctimeNs !== before.ctimeNs)
			refuse(`The item changed while reading it: ${target}`);
	};
	visit("");
	return entries;
}
export function evidence(file: string): NodeEvidence | null {
	const info = stat(file);
	if (!info) return null;
	const entries = tree(file);
	const after = stat(file);
	if (!after || after.ino !== info.ino || after.dev !== info.dev || after.ctimeNs !== info.ctimeNs) refuse(`The item changed: ${file}`);
	return { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs), digest: hash(JSON.stringify(entries)), type: entries[0].type };
}
export interface NodeId { dev: string; ino: string; birth?: string }
export const nodeId = (info: fs.BigIntStats) => ({ dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) });
/**
 * Whether a recorded identity still names the same file or folder. A record can outlive the boot that took it, and
 * macOS numbers devices at mount time, so `st_dev` can change across a restart. The inode and the birth time stay.
 * The device counts only when the record has no birth time.
 */
export function sameNode(actual: NodeId | null | undefined, expected: NodeId) {
	if (!actual || actual.ino !== expected.ino) return false;
	if (expected.birth && expected.birth !== "0") return actual.birth === expected.birth;
	return actual.dev === expected.dev && (expected.birth === undefined || actual.birth === expected.birth);
}
export function matches(actual: NodeEvidence | null, expected: NodeEvidence, byContent = false) {
	return Boolean(actual && actual.digest === expected.digest && (byContent || sameNode(actual, expected)));
}
export function readBytes(file: string): Buffer {
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
	try {
		const info = fs.fstatSync(fd);
		if (!info.isFile() || info.nlink !== 1) refuse(`Not a plain file: ${file}`, "Open source");
		return fs.readFileSync(fd);
	} finally { fs.closeSync(fd); }
}
/** A byte order mark stays in the text: a write and its Undo give back the file's own bytes. */
export function readText(file: string): string { return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(readBytes(file)); }
export function sync(file: string) {
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
	try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
}
const mac = process.platform === "darwin";
const relative = {
	mkdirat: { args: ["i32", "ptr", "u32"], returns: "i32" },
	openat: { args: ["i32", "ptr", "i32"], returns: "i32" },
	readlinkat: { args: ["i32", "ptr", "ptr", "usize"], returns: "i32" },
	symlinkat: { args: ["ptr", "i32", "ptr"], returns: "i32" },
	unlinkat: { args: ["i32", "ptr", "i32"], returns: "i32" },
} as const;
const renameAt = { args: ["i32", "ptr", "i32", "ptr", "u32"], returns: "i32" } as const;
const libc = mac ? dlopen("/usr/lib/libSystem.B.dylib", { ...relative, renameatx_np: renameAt, renamex_np: { args: ["ptr", "ptr", "u32"], returns: "i32" },
	listxattr: { args: ["ptr", "ptr", "usize", "i32"], returns: "i64" },
	acl_init: { args: ["i32"], returns: "ptr" }, acl_set_link_np: { args: ["ptr", "i32", "ptr"], returns: "i32" },
	copyfile: { args: ["ptr", "ptr", "ptr", "u32"], returns: "i32" },
	acl_get_link_np: { args: ["ptr", "i32"], returns: "ptr" }, acl_to_text: { args: ["ptr", "ptr"], returns: "ptr" }, acl_free: { args: ["ptr"], returns: "i32" } })
	: dlopen("libc.so.6", { ...relative, renameat2: renameAt, llistxattr: { args: ["ptr", "ptr", "usize"], returns: "i64" } });

/** One entry of a macOS access control list: who and what (`rule`), and its flags, such as `inherited`. */
export interface AccessEntry { rule: string; flags: string[] }

/** The access control list of `file` itself; empty without one, and on Linux, where it is an attribute. */
export function accessList(file: string): AccessEntry[] {
	if (!mac) return [];
	const sys = libc.symbols;
	// 0x100 is ACL_TYPE_EXTENDED; no list reads as no pointer.
	const acl = sys.acl_get_link_np!(Buffer.from(`${file}\0`), 0x100);
	if (!acl) return [];
	const text = sys.acl_to_text!(acl, null);
	// A list that cannot be written out reads as one no folder gives.
	const lines = text ? new CString(text).toString().split("\n").slice(1).filter(Boolean) : ["::::unreadable:"];
	if (text) sys.acl_free!(text);
	sys.acl_free!(acl);
	// `tag:uuid:name:id:allow[,flags]:permissions`
	return lines.map(line => {
		const [, uuid, , , flags, permissions] = line.split(":");
		const [kind, ...rest] = flags!.split(",");
		return { rule: `${uuid} ${kind} ${permissions}`, flags: rest };
	});
}

/** Takes the access list off a scratch file that goes: one that denies delete, copied from the file it was to
 * replace, would keep it. No file, no list, and Linux are no work. */
export function dropAccessList(file: string) {
	if (!mac || !exists(file)) return;
	const sys = libc.symbols, empty = sys.acl_init!(0);
	sys.acl_set_link_np!(Buffer.from(`${file}\0`), 0x100, empty);
	sys.acl_free!(empty);
}

/** The extended attributes of `file` itself (a link's own, never its target's), which a copy of it does not keep.
 * `com.apple.provenance` is macOS's own note on every file it writes. */
export function attributes(file: string): string[] {
	const sys = libc.symbols, name = Buffer.from(`${file}\0`);
	const list = (buffer: Buffer | null) => Number(mac
		? sys.listxattr!(name, buffer, buffer?.length ?? 0, 0x0001)
		: sys.llistxattr!(name, buffer, buffer?.length ?? 0));
	const size = list(null);
	if (size === 0) return [];
	const buffer = Buffer.alloc(Math.max(size, 0));
	if (size < 0 || list(buffer) !== size) return ["unreadable attributes"];
	return buffer.toString().split("\0").filter(found => found && found !== "com.apple.provenance");
}

export interface LinkEntries {
	identity(staged: boolean): Required<NodeId> | null;
	move(toStage: boolean): void;
	create(): void;
	remove(): void;
}

const directoryFlags = fs.constants.O_RDONLY | fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW;

function privateRoot(root: string) {
	const fd = fs.openSync(plainPath(root), directoryFlags);
	const info = fs.fstatSync(fd, { bigint: true });
	if (info.uid !== BigInt(process.geteuid!()) || mode(info) !== 0o700) {
		fs.closeSync(fd);
		refuse(`Kit needs a private staging root: ${root}`);
	}
	return fd;
}

/** The stage lives in the private journal, or under a permanent private root
 * on the item's volume. Never remove a directory in the shared parent. */
export function withLinkStage<T>(fd: number, file: string, temp: string, target: string, scratch: NodeId | undefined, resumed: boolean,
	run: (entries: LinkEntries, identity: Required<NodeId>) => T): T {
	const sys = libc.symbols, root = path.dirname(temp), folder = Buffer.from(`${path.basename(temp)}\0`);
	if (!scratch && path.dirname(root) === path.dirname(file) && !exists(root)) {
		if (sys.mkdirat(fd, Buffer.from(`${path.basename(root)}\0`), 0o700) !== 0) refuse(`Kit cannot create the staging root: ${root}`);
		fs.fsyncSync(fd);
	}
	const rootFd = privateRoot(root);
	try {
		// A crash before the first prepare may leave an empty directory, but
		// never an unrecorded nonempty one.
		const orphan = !scratch && resumed && exists(temp);
		if (!scratch && !orphan) {
			if (sys.mkdirat(rootFd, folder, 0o700) !== 0) refuse(`Kit cannot create the staging folder at ${temp}`);
			fs.fsyncSync(rootFd);
		}
		const stageFd = sys.openat(rootFd, folder, directoryFlags);
		if (stageFd < 0) refuse(`Kit cannot open the staging folder at ${temp}`);
		try {
			const info = fs.fstatSync(stageFd, { bigint: true }), identity = nodeId(info);
			if (info.uid !== BigInt(process.geteuid!()) || mode(info) !== 0o700 || scratch && !sameNode(identity, scratch)
				|| orphan && fs.readdirSync(temp).length) refuse(`The staging folder changed: ${temp}`);
			return run(linkEntries(fd, stageFd, file, path.join(temp, "link"), target), identity);
		} finally { fs.closeSync(stageFd); }
	} finally { fs.closeSync(rootFd); }
}

/** Only after the receipt is durable can a missing stage mean cleanup already ran. */
export function cleanLinkStage(temp: string, scratch: NodeId) {
	const rootFd = privateRoot(path.dirname(temp));
	try {
		const sys = libc.symbols, folder = Buffer.from(`${path.basename(temp)}\0`);
		if (!exists(temp)) return;
		const stageFd = sys.openat(rootFd, folder, directoryFlags);
		if (stageFd < 0) refuse(`Kit cannot open the staging folder at ${temp}`);
		try {
			if (!sameNode(nodeId(fs.fstatSync(stageFd, { bigint: true })), scratch)) refuse(`The staging folder changed: ${temp}`);
			if (sys.unlinkat(rootFd, folder, mac ? 0x80 : 0x200) !== 0) refuse(`Kit could not remove the empty staging folder: ${temp}`);
			fs.fsyncSync(rootFd);
		} finally { fs.closeSync(stageFd); }
	} finally { fs.closeSync(rootFd); }
}

function linkEntries(fd: number, stageFd: number, file: string, slot: string, target: string): LinkEntries {
	const sys = libc.symbols;
	const name = Buffer.from(`${path.basename(file)}\0`), stage = Buffer.from(`${path.basename(slot)}\0`);
	const expected = Buffer.from(`${target}\0`), actual = Buffer.allocUnsafe(expected.length);
	// Open the link itself: Darwin O_SYMLINK, Linux O_PATH | O_NOFOLLOW. Never open its target.
	const flags = mac ? 0x200000 | fs.constants.O_NONBLOCK : 0x200000 | fs.constants.O_NOFOLLOW;
	return {
		identity(staged: boolean) {
			const entry = staged ? stage : name, parent = staged ? stageFd : fd;
			const length = sys.readlinkat(parent, entry, actual, actual.length);
			if (length !== expected.length - 1 || !actual.subarray(0, length).equals(expected.subarray(0, length))) return null;
			const link = sys.openat(parent, entry, flags);
			if (link < 0) return null;
			try {
				const info = fs.fstatSync(link, { bigint: true });
				return info.isSymbolicLink() ? nodeId(info) : null;
			} finally { fs.closeSync(link); }
		},
		move(toStage: boolean) {
			const from = toStage ? name : stage, to = toStage ? stage : name;
			const src = toStage ? fd : stageFd, dest = toStage ? stageFd : fd;
			const result = "renameatx_np" in sys ? sys.renameatx_np(src, from, dest, to, 4) : sys.renameat2(src, from, dest, to, 1);
			if (result !== 0) refuse(`Kit cannot move the link between ${file} and ${slot} without replacing another entry`, "Open in editor");
			fs.fsyncSync(dest);
			fs.fsyncSync(src);
		},
		create() {
			if (sys.symlinkat(expected, stageFd, stage) !== 0) refuse(`Kit cannot stage the link at ${slot}`);
			fs.fsyncSync(stageFd);
		},
		remove() {
			if (sys.unlinkat(stageFd, stage, 0) !== 0) refuse(`Kit cannot remove the staged link at ${slot}`);
			fs.fsyncSync(stageFd);
		},
	};
}
export function renameNew(from: string, to: string) {
	const a = Buffer.from(`${from}\0`), b = Buffer.from(`${to}\0`);
	const result = "renamex_np" in libc.symbols ? libc.symbols.renamex_np(a, b, 4) : libc.symbols.renameat2(-100, a, -100, b, 1);
	if (result !== 0) refuse(`Could not move ${from} to ${to}${exists(to) ? ": the target already exists" : ""}`);
	sync(path.dirname(to));
	if (path.dirname(to) !== path.dirname(from)) sync(path.dirname(from));
}

/** Swap entries on one file system without making either path disappear. */
export function exchange(from: string, to: string) {
	const a = Buffer.from(`${from}\0`), b = Buffer.from(`${to}\0`);
	const result = "renamex_np" in libc.symbols ? libc.symbols.renamex_np(a, b, 2) : libc.symbols.renameat2(-100, a, -100, b, 2);
	if (result !== 0) refuse(`Could not exchange ${from} and ${to} on this file system`);
	sync(path.dirname(to));
	if (path.dirname(to) !== path.dirname(from)) sync(path.dirname(from));
}
/** The last step of a write computed from `expected` (null: no file): `temp` takes the place of `file` only while
 * `file` still holds it. An editor takes no lock, so call this after all other work. False: nothing was written. */
export function replaceFile(temp: string, file: string, expected: string | Uint8Array | null): boolean {
	if (expected === null) {
		// Neither an exclusive rename nor a link replaces a file that appeared. The rename comes first: a death
		// between a link and its unlink would leave a file with two names, which Kit refuses.
		try {
			renameNew(temp, file);
			return true;
		} catch (error) {
			if (!exists(temp)) throw error;
			if (exists(file)) return false;
		}
		try {
			fs.linkSync(temp, file);
			fs.unlinkSync(temp);
			return true;
		} catch (error) {
			// Else a volume that has neither.
			if (errno(error) === "EEXIST" || exists(file)) return false;
		}
	} else {
		let now: Buffer;
		try { now = fs.readFileSync(file, { flag: fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW }); }
		catch (error) {
			if (errno(error) === "ENOENT" || errno(error) === "ELOOP") return false;
			throw error;
		}
		if (!now.equals(Buffer.from(expected))) return false;
	}
	fs.renameSync(temp, file);
	return true;
}
export function publishText(file: string, temp: string, text: string, expected: string | undefined, perms: number, staged?: (path: string) => void,
	allocated?: (fd: number) => void) {
	const fd = fs.openSync(temp, "wx", 0o600);
	try {
		try {
			allocated?.(fd);
			fs.fchmodSync(fd, perms);
			fs.writeFileSync(fd, text);
			// The new file takes the old one's place, so it takes its extended attributes and access list too
			// (0x1 is COPYFILE_ACL, 0x4 COPYFILE_XATTR).
			if (mac && expected !== undefined && libc.symbols.copyfile!(Buffer.from(`${file}\0`), Buffer.from(`${temp}\0`), null, 0x5) !== 0)
				refuse(`Kit cannot keep the attributes of ${file}`, "Open in editor");
			fs.fsyncSync(fd);
		} finally { fs.closeSync(fd); }
		staged?.(temp);
		if (expected === undefined) renameNew(temp, file);
		else {
			if (readText(file) !== expected) return false;
			fs.renameSync(temp, file);
			sync(path.dirname(file));
		}
		return true;
	} finally {
		dropAccessList(temp);
		fs.rmSync(temp, { force: true });
	}
}
export function copyTree(from: string, to: string, preserveDates = false) {
	const entries = tree(from);
	for (const entry of entries) {
		const a = path.join(from, entry.name), b = path.join(to, entry.name);
		if (entry.type === "dir") { fs.mkdirSync(b, { mode: entry.mode | 0o700 }); continue; }
		fs.copyFileSync(a, b, fs.constants.COPYFILE_EXCL);
		fs.chmodSync(b, entry.mode);
		if (preserveDates) {
			const date = stat(a)!;
			fs.utimesSync(b, Number(date.atimeNs) / 1e9, Number(date.mtimeNs) / 1e9);
		}
		sync(b);
	}
	for (const entry of entries.reverse()) if (entry.type === "dir") {
		const dir = path.join(to, entry.name);
		fs.chmodSync(dir, entry.mode);
		if (preserveDates) {
			const date = stat(path.join(from, entry.name))!;
			fs.utimesSync(dir, Number(date.atimeNs) / 1e9, Number(date.mtimeNs) / 1e9);
		}
		sync(dir);
	}
	sync(path.dirname(to));
}

export function command(argv: string[], env = process.env, cwd?: string, fds: number[] = [], includeStderr = false) {
	const result = Bun.spawnSync(argv, { env, cwd, stdin: "ignore", stdout: "pipe", stderr: "pipe", timeout: 10_000, ...(fds.length ? { stdio: ["ignore", "pipe", "pipe", ...fds] } : {}) });
	if (!result.success) refuse(`${argv[0]} failed (${result.exitCode ?? result.signalCode ?? "no result"}): ${result.stderr.toString().trim().slice(0, 500)}`);
	return result.stdout.toString() + (includeStderr ? result.stderr.toString() : "");
}
