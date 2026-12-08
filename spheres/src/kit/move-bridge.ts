import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { canonicalPath } from "../anchors";
import { isUnder } from "../paths";
import { rebase, requireParent, type LinkChange } from "../move/common";
import { hash, matches, mode, readBytes, refuse, renameNew, stat, sync, type NodeEvidence } from "./engine/disk";
import { isLink, sameInode } from "./engine/folder-steps";

type Inode = Pick<NodeEvidence, "dev" | "ino" | "birth">;
interface BridgeLink { change: LinkChange; movedPath: string; movedTarget: string; temporary: string; scratch: string }
export interface MoveBridge {
	workspace: string;
	from: string;
	to: string;
	source: Inode;
	copyRoot: boolean;
	policyLock: string;
	links: BridgeLink[];
	workspaceId?: Inode;
	copy?: NodeEvidence;
	disposing?: true;
	done?: true;
	deleting?: true;
}

export interface BridgeOps {
	save(): void;
	hook(point: string): void;
	publishRoot(root?: string): void;
}

const items = (b: MoveBridge) => ({
	root: path.join(b.workspace, "root"),
	copy: path.join(b.workspace, "copy"),
	switchLink: path.join(b.workspace, "switch"),
	discard: path.join(b.workspace, "discard"),
});

function changed(file: string): never {
	return refuse(`The Kit move bridge changed: ${file}`, "Recover move");
}

interface Entry { name: string; mode: number; type: "dir" | "file" | "link"; value?: string }

function snapshot(root: string, policyLock?: string): Entry[] {
	const entries: Entry[] = [];
	const visit = (name: string) => {
		const file = path.join(root, name);
		if (file === policyLock) return;
		const before = stat(file);
		if (!before) changed(file);
		const perms = mode(before);
		if (before.isDirectory()) {
			entries.push({ name, mode: perms, type: "dir" });
			for (const child of fs.readdirSync(file).sort()) visit(path.join(name, child));
		} else if (before.isFile()) entries.push({ name, mode: perms, type: "file", value: hash(readBytes(file)) });
		else if (before.isSymbolicLink()) entries.push({ name, mode: perms, type: "link", value: fs.readlinkSync(file) });
		else changed(file);
		const after = stat(file);
		if (!after || before.dev !== after.dev || before.ino !== after.ino || before.ctimeNs !== after.ctimeNs) changed(file);
	};
	visit("");
	return entries;
}

function copyEvidence(root: string): NodeEvidence | null {
	const info = stat(root);
	if (!info?.isDirectory()) return null;
	const node = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs), digest: hash(JSON.stringify(snapshot(root))), type: "dir" as const };
	if (!sameInode(root, node)) changed(root);
	return node;
}

function stageCopy(b: MoveBridge, copy: string) {
	const entries = snapshot(b.from, b.policyLock), sourceDigest = hash(JSON.stringify(entries));
	for (const entry of entries) {
		const source = path.join(b.from, entry.name), target = path.join(copy, entry.name);
		if (entry.type === "dir") fs.mkdirSync(target, { mode: 0o700 });
		else if (entry.type === "file") {
			fs.copyFileSync(source, target, fs.constants.COPYFILE_EXCL);
			fs.chmodSync(target, entry.mode);
			const date = stat(source);
			if (!date) changed(source);
			fs.utimesSync(target, Number(date.atimeNs) / 1e9, Number(date.mtimeNs) / 1e9);
			sync(target);
		} else {
			const resolved = fs.realpathSync(source);
			entry.value = isUnder(resolved, b.from)
				? path.relative(path.dirname(target), rebase(resolved, b.from, copy)) || "."
				: resolved;
			fs.symlinkSync(entry.value, target);
			entry.mode = mode(stat(target)!);
		}
	}
	for (let i = entries.length - 1; i >= 0; i--) {
		const entry = entries[i];
		if (entry.type !== "dir") continue;
		const file = path.join(copy, entry.name);
		fs.chmodSync(file, entry.mode);
		sync(file);
	}
	sync(b.workspace);
	const result = copyEvidence(copy);
	if (!result || result.digest !== hash(JSON.stringify(entries))
		|| !sameInode(b.from, b.source) || sourceDigest !== hash(JSON.stringify(snapshot(b.from, b.policyLock)))) changed(b.from);
	return result;
}

export function planKitBridge(dir: string, root: string, from: string, to: string, links: LinkChange[], policyLock: string): MoveBridge | undefined {
	const name = `.move-bridge-${randomUUID()}`, workspace = path.join(dir, name);
	const rows: BridgeLink[] = [];
	let copyRoot = false;
	for (const change of links) {
		const target = canonicalPath(change.path);
		if (!isUnder(target, root)) continue;
		const movedPath = rebase(change.path, from, to), movedTarget = rebase(target, from, to);
		if (movedPath === change.path && movedTarget === target) continue;
		requireParent(change.path, change.target.parent);
		if (!isLink(change.path, change.expected)) changed(change.path);
		const parent = path.dirname(change.path);
		let temporary: string;
		if (movedPath === change.path) {
			copyRoot = true;
			temporary = path.join(workspace, "root", path.relative(root, target));
		} else if (movedTarget === target) temporary = target;
		else temporary = path.relative(parent, target) || ".";
		if (movedPath !== change.path && canonicalPath(path.resolve(parent, temporary)) !== target) changed(change.path);
		rows.push({ change, movedPath, movedTarget, temporary, scratch: `${name}-${rows.length}` });
	}
	if (!rows.length) return;
	const info = stat(root);
	if (!info?.isDirectory()) changed(root);
	const source = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
	return { workspace, from: root, to: rebase(root, from, to), source, links: rows, copyRoot, policyLock };
}

function replaceLink(file: string, old: string, next: string, scratch: string, checkParent: () => void, ops: BridgeOps, point: string) {
	checkParent();
	if (isLink(file, next)) {
		if (stat(scratch)) changed(scratch);
		return;
	}
	if (!isLink(file, old)) changed(file);
	ops.hook(`before:${point}`);
	if (!stat(scratch)) {
		fs.symlinkSync(next, scratch);
		sync(path.dirname(scratch));
	}
	if (!isLink(scratch, next)) changed(scratch);
	checkParent();
	if (!isLink(file, old)) changed(file);
	fs.renameSync(scratch, file);
	sync(path.dirname(file));
	ops.hook(`after:${point}`);
}

function checkWorkspace(b: MoveBridge) {
	if (!b.workspaceId || !sameInode(b.workspace, b.workspaceId)) changed(b.workspace);
}

export function stageKitBridge(b: MoveBridge, ops: BridgeOps) {
	const { root, copy } = items(b);
	ops.hook("before:kit-bridge-stage");
	fs.mkdirSync(b.workspace, { mode: 0o700 });
	sync(path.dirname(b.workspace));
	const info = stat(b.workspace)!;
	b.workspaceId = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
	ops.save();
	if (b.copyRoot) {
		b.copy = stageCopy(b, copy);
		ops.save();
		fs.symlinkSync(copy, root);
		sync(b.workspace);
		ops.publishRoot(root);
	}
	ops.hook("after:kit-bridge-stage");
	for (const { change, temporary, scratch } of b.links) {
		replaceLink(change.path, change.expected, temporary, path.join(path.dirname(change.path), scratch),
			() => requireParent(change.path, change.target.parent), ops, "kit-bridge-link");
	}
}

/** Settle only after the native outcome is known. The link text is the redo receipt for a rename. */
export function finishKitBridge(b: MoveBridge, moved: boolean, ops: BridgeOps) {
	if (b.done) return;
	const { root, copy, switchLink, discard } = items(b);
	const destination = moved ? b.to : b.from;
	if (!sameInode(destination, b.source)) changed(destination);
	const workspace = stat(b.workspace);
	if (workspace && !b.workspaceId) {
		// A stop between mkdir and the identity receipt can only leave an empty directory.
		if (!workspace.isDirectory() || workspace.uid !== BigInt(process.getuid!()) || (workspace.mode & 0o077n) || fs.readdirSync(b.workspace).length)
			changed(b.workspace);
		b.workspaceId = { dev: String(workspace.dev), ino: String(workspace.ino), birth: String(workspace.birthtimeNs) };
		ops.save();
	}
	if (workspace) checkWorkspace(b);
	if (stat(root)) {
		if (isLink(root, copy) && (!b.copy || !matches(copyEvidence(copy), b.copy))) changed(copy);
		replaceLink(root, copy, destination, switchLink, () => checkWorkspace(b), ops, "kit-bridge-switch");
	}
	for (const { change, movedPath, movedTarget, temporary, scratch: name } of b.links) {
		const file = moved ? movedPath : change.path, scratch = path.join(path.dirname(file), name);
		const parent = () => requireParent(file, change.target.parent);
		parent();
		const final = moved ? change.desired : change.expected;
		if (!moved && isLink(scratch, temporary)) {
			if (!isLink(file, final)) changed(file);
			fs.unlinkSync(scratch);
			sync(path.dirname(scratch));
		}
		if (moved && fs.realpathSync(path.resolve(path.dirname(file), final)) !== movedTarget) changed(file);
		replaceLink(file, temporary, final, scratch, parent, ops, "kit-bridge-final-link");
	}
	ops.publishRoot();
	if (stat(root)) {
		if (!isLink(root, destination)) changed(root);
		fs.unlinkSync(root);
		sync(b.workspace);
	}
	if (workspace) {
		ops.hook("before:kit-bridge-disposal");
		if (b.copy) {
			if (!b.disposing) {
				if (stat(copy)) {
					if (!matches(copyEvidence(copy), b.copy)) changed(copy);
					renameNew(copy, discard);
				}
				if (!matches(copyEvidence(discard), b.copy)) changed(discard);
				b.disposing = true;
				ops.save();
			}
			if (stat(discard)) {
				if (!b.deleting) {
					ops.hook("started:kit-bridge-disposal");
					if (!matches(copyEvidence(discard), b.copy)) changed(discard);
					b.deleting = true;
					ops.save();
				}
				if (!sameInode(discard, b.copy)) changed(discard);
				fs.rmSync(discard, { recursive: true });
			}
		} else if (stat(copy)) {
			// No link can reference an incomplete, unpublished copy in this private workspace.
			fs.rmSync(copy, { recursive: true });
		}
		fs.rmdirSync(b.workspace);
		sync(path.dirname(b.workspace));
		ops.hook("after:kit-bridge-disposal");
	}
	b.done = true;
	ops.save();
}
