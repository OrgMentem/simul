import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { canonicalPath } from "../anchors";
import { isUnder } from "../paths";
import { rebase, requireParent, type LinkChange } from "../move/common";
import { copyTree, evidence, matches, refuse, renameNew, stat, sync, type NodeEvidence } from "./engine/disk";
import { isLink, sameInode } from "./engine/folder-steps";

type Inode = Pick<NodeEvidence, "dev" | "ino" | "birth">;
interface BridgeLink { change: LinkChange; suffix: string; scratch: string }
export interface MoveBridge {
	workspace: string;
	from: string;
	to: string;
	source: NodeEvidence;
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

export function planKitBridge(dir: string, root: string, from: string, to: string, links: LinkChange[]): MoveBridge | undefined {
	if (!isUnder(root, from)) return;
	const source = evidence(root);
	if (source?.type !== "dir") changed(root);
	const name = `.move-bridge-${randomUUID()}`;
	const rows: BridgeLink[] = [];
	for (const change of links) {
		if (isUnder(change.path, from) || isUnder(change.path, to)) continue;
		const target = canonicalPath(change.path);
		if (!isUnder(target, root)) continue;
		requireParent(change.path, change.target.parent);
		if (!isLink(change.path, change.expected)) changed(change.path);
		rows.push({ change, suffix: path.relative(root, target), scratch: path.join(path.dirname(change.path), `${name}-${rows.length}`) });
	}
	return { workspace: path.join(dir, name), from: root, to: rebase(root, from, to), source, links: rows };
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
	copyTree(b.from, copy, true);
	const copied = evidence(copy);
	if (!copied || !matches(copied, b.source, true) || !matches(evidence(b.from), b.source)) changed(b.from);
	b.copy = copied;
	ops.save();
	fs.symlinkSync(copy, root);
	sync(b.workspace);
	ops.publishRoot(root);
	ops.hook("after:kit-bridge-stage");
	for (const { change, suffix, scratch } of b.links) {
		replaceLink(change.path, change.expected, path.join(root, suffix), scratch,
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
		if (isLink(root, copy) && (!b.copy || !matches(evidence(copy), b.copy))) changed(copy);
		replaceLink(root, copy, destination, switchLink, () => checkWorkspace(b), ops, "kit-bridge-switch");
	}
	for (const { change, suffix, scratch } of b.links) {
		const parent = () => requireParent(change.path, change.target.parent);
		parent();
		const temporary = path.join(root, suffix);
		const final = moved ? change.desired : change.expected;
		if (!moved && isLink(scratch, temporary)) {
			if (!isLink(change.path, final)) changed(change.path);
			fs.unlinkSync(scratch);
			sync(path.dirname(scratch));
		}
		if (moved && fs.realpathSync(path.resolve(path.dirname(change.path), final)) !== path.join(destination, suffix)) changed(change.path);
		replaceLink(change.path, temporary, final, scratch, parent, ops, "kit-bridge-final-link");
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
					if (!matches(evidence(copy), b.copy)) changed(copy);
					renameNew(copy, discard);
				}
				if (!matches(evidence(discard), b.copy)) changed(discard);
				b.disposing = true;
				ops.save();
			}
			if (stat(discard)) {
				if (!b.deleting) {
					ops.hook("started:kit-bridge-disposal");
					if (!matches(evidence(discard), b.copy)) changed(discard);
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
