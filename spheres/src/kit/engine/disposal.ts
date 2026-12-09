import * as fs from "node:fs";
import * as path from "node:path";
import { errno, hash, KitRefusal, mode, renameNew, stat, sync, tree, type NodeEvidence } from "./disk";
import { sameInode } from "./folder-steps";

type Inode = Pick<NodeEvidence, "dev" | "ino" | "birth">;
export interface DisposalEntry { name: string; mode: number; type: "dir" | "file" | "link"; value?: string; identity: Inode }
type Changed = (file: string) => never;
export function entryDigest(file: string, before: fs.BigIntStats, changed: Changed) {
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
	try {
		const opened = fs.fstatSync(fd, { bigint: true });
		if (!opened.isFile() || opened.dev !== before.dev || opened.ino !== before.ino || opened.ctimeNs !== before.ctimeNs) changed(file);
		return hash(fs.readFileSync(fd));
	} finally { fs.closeSync(fd); }
}

/** An editor may replace, link or remove an entry during either proof. Keep it if we cannot prove it. */
export function disposalProof<T>(read: () => T): T | undefined {
	try { return read(); }
	catch (error) {
		if (error instanceof KitRefusal || ["ENOENT", "ENOTDIR", "ELOOP", "EACCES", "EPERM"].includes(errno(error) ?? "")) return;
		throw error;
	}
}

export function originalManifest(root: string, expected: NodeEvidence): DisposalEntry[] | undefined {
	return disposalProof(() => {
		if (!sameInode(root, expected)) return;
		const entries = tree(root);
		if (hash(JSON.stringify(entries)) !== expected.digest) return;
		const manifest: DisposalEntry[] = [];
		for (const { name, type, mode, digest } of entries) {
			const info = fs.lstatSync(path.join(root, name), { bigint: true });
			const identity = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
			if (!name && (identity.dev !== expected.dev || identity.ino !== expected.ino || identity.birth !== expected.birth)) return;
			manifest.push({ name, type, mode, value: digest, identity });
		}
		return manifest;
	});
}

/** Resume from the journal's manifest, not from a fresh list containing an editor's later saves. */
export function disposeEntries(entries: DisposalEntry[], root: string, slotFor: (i: number) => string, changed: Changed,
	opened: (name: string) => void, removed: (name: string) => void) {
	const children = new Map<string, { entry: DisposalEntry; slot: string }[]>();
	for (const [i, entry] of entries.entries()) {
		if (!entry.name) continue;
		const parent = path.dirname(entry.name), siblings = children.get(parent) ?? [];
		siblings.push({ entry, slot: slotFor(i) });
		children.set(parent, siblings);
	}
	function dispose(entry: DisposalEntry, source: string, slot: string) {
		if (source !== slot && !stat(slot)) {
			if (!stat(source)) return;
			if (!sameInode(source, entry.identity)) changed(source);
			if (entry.type === "dir") {
				const fd = fs.openSync(source, fs.constants.O_RDONLY | fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW);
				try {
					const info = fs.fstatSync(fd, { bigint: true }), id = entry.identity, perms = mode(info);
					if (String(info.dev) !== id.dev || String(info.ino) !== id.ino || String(info.birthtimeNs) !== id.birth
						|| (perms !== entry.mode && perms !== (entry.mode | 0o200))) changed(source);
					fs.fchmodSync(fd, perms | 0o200);
					fs.fsyncSync(fd);
				} finally { fs.closeSync(fd); }
			}
			renameNew(source, slot);
		}
		const sealed = stat(slot);
		if (!sealed || !sameInode(slot, entry.identity)) return changed(slot);
		const perms = mode(sealed);
		if (entry.type === "dir") {
			if (!sealed.isDirectory() || (perms !== entry.mode && perms !== (entry.mode | 0o200))) changed(slot);
			if (perms === entry.mode) fs.chmodSync(slot, perms | 0o200);
			opened(entry.name);
			for (const child of children.get(entry.name || ".") ?? [])
				dispose(child.entry, path.join(slot, path.basename(child.entry.name)), child.slot);
			if (!sameInode(slot, entry.identity)) changed(slot);
			try { fs.rmdirSync(slot); }
			catch (error) {
				const code = (error as NodeJS.ErrnoException).code;
				if (code !== "ENOTEMPTY" && code !== "EEXIST") throw error;
				const remaining = fs.readdirSync(slot)[0];
				changed(remaining ? path.join(slot, remaining) : slot);
			}
		} else {
			const value = entry.type === "file" && sealed.isFile() ? entryDigest(slot, sealed, changed)
				: entry.type === "link" && sealed.isSymbolicLink() ? fs.readlinkSync(slot) : undefined;
			const after = stat(slot);
			if (perms !== entry.mode || value !== entry.value || !after || after.dev !== sealed.dev || after.ino !== sealed.ino
				|| after.ctimeNs !== sealed.ctimeNs) changed(slot);
			fs.unlinkSync(slot);
		}
		sync(path.dirname(slot));
		if (source !== slot && stat(source)) changed(source);
		removed(entry.name);
	}
	dispose(entries[0], root, root);
}
