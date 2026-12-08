import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { canonicalPath } from "../anchors";
import { files, isUnder, policyPaths } from "../paths";
import type { Journal } from "../move/apply";
import { type Budget, type Identity, type LinkChange, type Plan, digest, dirIdentity, envPath, rebase, requireParent, sameIdentity, text } from "../move/common";
import { linkChange, linkTargetAfterMove, linkTargetBeforeMove } from "../move/search";
import { evidence, hash, matches, mode, readBytes, readText, refuse, renameNew, stat, sync, type NodeEvidence } from "./engine/disk";
import { isLink, sameInode } from "./engine/folder-steps";
import { save as saveKitState } from "./journal";

type Inode = Pick<NodeEvidence, "dev" | "ino" | "birth">;
interface BridgeLink { change: LinkChange; movedPath: string; movedTarget: string; temporary: string; scratch: string }
export interface PolicyEntryMove {
	configured: string;
	entry: string;
	origin: string;
	parent: Identity;
	previous: string;
	next: string;
	stage: string;
	scratch: string;
	stageId?: Inode;
	staged?: NodeEvidence;
	done?: true;
}
export interface MoveBridge {
	workspace: string;
	from: string;
	to: string;
	moveFrom: string;
	copyKit?: string;
	source: Inode;
	copyRoot: boolean;
	policyLock: string;
	links: BridgeLink[];
	workspaceId?: Inode;
	copy?: NodeEvidence;
	policy?: PolicyEntryMove;
	disposing?: true;
	done?: true;
	discardEntries?: DisposalEntry[];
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

interface DisposalEntry extends Entry { identity: Inode }

function entryDigest(file: string, before: fs.BigIntStats) {
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
	try {
		const opened = fs.fstatSync(fd, { bigint: true });
		if (!opened.isFile() || opened.dev !== before.dev || opened.ino !== before.ino || opened.ctimeNs !== before.ctimeNs)
			changed(file);
		return hash(fs.readFileSync(fd));
	} finally { fs.closeSync(fd); }
}

function snapshot(root: string, policyLock?: string, identities?: Map<string, Inode>): Entry[] {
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
		} else if (before.isFile()) entries.push({ name, mode: perms, type: "file", value: entryDigest(file, before) });
		else if (before.isSymbolicLink()) entries.push({ name, mode: perms, type: "link", value: fs.readlinkSync(file) });
		else changed(file);
		const after = stat(file);
		if (!after || before.dev !== after.dev || before.ino !== after.ino || before.ctimeNs !== after.ctimeNs) changed(file);
		identities?.set(name, { dev: String(before.dev), ino: String(before.ino), birth: String(before.birthtimeNs) });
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

function disposeCopy(b: MoveBridge, discard: string, ops: BridgeOps) {
	if (!b.copy || !sameInode(discard, b.copy)) changed(discard);
	if (!b.discardEntries) {
		ops.hook("started:kit-bridge-disposal");
		const identities = new Map<string, Inode>(), entries = snapshot(discard, undefined, identities);
		if (hash(JSON.stringify(entries)) !== b.copy.digest) changed(discard);
		b.discardEntries = entries.map(entry => ({ ...entry, identity: identities.get(entry.name)! }));
		ops.save();
	}
	const children = new Map<string, { entry: DisposalEntry; slot: string }[]>();
	for (const [index, entry] of b.discardEntries.entries()) {
		if (!entry.name) continue;
		const parent = path.dirname(entry.name);
		const siblings = children.get(parent) ?? [];
		siblings.push({ entry, slot: path.join(b.workspace, `discard-${index}`) });
		children.set(parent, siblings);
	}
	const dispose = (entry: DisposalEntry, source: string, slot: string) => {
		if (source !== slot && !stat(slot)) {
			if (!stat(source)) return;
			if (!sameInode(source, entry.identity)) changed(source);
			if (entry.type === "dir") {
				// Moving a directory between parents can require write access to update "..".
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
		if (!sealed || !sameInode(slot, entry.identity)) changed(slot);
		const perms = mode(sealed);
		if (entry.type === "dir") {
			if (!sealed.isDirectory() || (perms !== entry.mode && perms !== (entry.mode | 0o200))) changed(slot);
			if (perms === entry.mode) fs.chmodSync(slot, perms | 0o200);
			ops.hook(entry.name ? "unsealed:kit-bridge-directory" : "deleting:kit-bridge-disposal");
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
			const value = entry.type === "file" && sealed.isFile() ? entryDigest(slot, sealed)
				: entry.type === "link" && sealed.isSymbolicLink() ? fs.readlinkSync(slot) : undefined;
			const after = stat(slot);
			if (perms !== entry.mode || value !== entry.value || !after || after.dev !== sealed.dev || after.ino !== sealed.ino
				|| after.ctimeNs !== sealed.ctimeNs) changed(slot);
			fs.unlinkSync(slot);
		}
		sync(path.dirname(slot));
		if (source !== slot && stat(source)) changed(source);
		ops.hook("after:kit-bridge-entry-disposal");
	};
	dispose(b.discardEntries[0], discard, discard);
}

function bridgeImage(base: string, roots: ReadonlyMap<string, Entry[]>) {
	const byName = new Map<string, Entry>();
	for (const [root, entries] of roots) {
		const name = path.relative(base, root);
		for (const entry of entries) {
			const key = entry.name && name ? `${name}/${entry.name}` : name || entry.name;
			byName.set(key, { ...entry, name: key });
		}
		for (let dir = root; dir !== base;) {
			dir = path.dirname(dir);
			const key = path.relative(base, dir);
			if (byName.has(key)) break;
			const info = stat(dir);
			if (!info?.isDirectory()) changed(dir);
			byName.set(key, { name: key, mode: mode(info), type: "dir" });
		}
	}
	const children = new Map<string, string[]>();
	for (const name of byName.keys()) {
		if (!name) continue;
		const parent = path.dirname(name);
		const names = children.get(parent) ?? [];
		names.push(name);
		children.set(parent, names);
	}
	const result: Entry[] = [];
	const visit = (name: string) => {
		result.push(byName.get(name)!);
		for (const child of children.get(name || ".")?.sort() ?? []) visit(child);
	};
	visit("");
	return result;
}

function stageCopy(b: MoveBridge, copy: string) {
	const roots = new Map([[b.from, snapshot(b.from, b.policyLock)]]), resolvedLinks = new Map<string, string>();
	// Follow links into this move without copying unrelated files in the same tree.
	for (const [root, entries] of roots) for (const entry of entries) {
		if (entry.type !== "link") continue;
		const source = path.join(root, entry.name);
		let resolved: string;
		try { resolved = fs.realpathSync(source); }
		catch (error) {
			const code = (error as NodeJS.ErrnoException).code;
			if (code === "ENOENT" || code === "ENOTDIR") continue;
			throw error;
		}
		resolvedLinks.set(source, resolved);
		if (isUnder(resolved, b.moveFrom) && ![...roots.keys()].some(root => isUnder(resolved, root)))
			roots.set(resolved, snapshot(resolved, b.policyLock));
	}
	const base = roots.size > 1 ? b.moveFrom : b.from;
	b.copyKit = path.relative(base, b.from);
	const entries = bridgeImage(base, roots), sourceDigest = hash(JSON.stringify(entries));
	for (const entry of entries) {
		const source = path.join(base, entry.name), target = path.join(copy, entry.name);
		if (entry.type === "dir") fs.mkdirSync(target, { mode: 0o700 });
		else if (entry.type === "file") {
			fs.copyFileSync(source, target, fs.constants.COPYFILE_EXCL);
			entry.mode &= ~0o222;
			fs.chmodSync(target, entry.mode);
			const date = stat(source);
			if (!date) changed(source);
			fs.utimesSync(target, Number(date.atimeNs) / 1e9, Number(date.mtimeNs) / 1e9);
			sync(target);
		} else {
			const resolved = resolvedLinks.get(source);
			if (resolved) entry.value = isUnder(resolved, base)
				? path.relative(path.dirname(target), rebase(resolved, base, copy)) || "."
				: resolved;
			fs.symlinkSync(entry.value, target);
			entry.mode = mode(stat(target)!);
		}
	}
	for (let i = entries.length - 1; i >= 0; i--) {
		const entry = entries[i];
		if (entry.type !== "dir") continue;
		const file = path.join(copy, entry.name);
		entry.mode &= ~0o222;
		fs.chmodSync(file, entry.mode);
		sync(file);
	}
	sync(b.workspace);
	const result = copyEvidence(copy);
	if (!result || result.digest !== hash(JSON.stringify(entries))
		|| !sameInode(b.from, b.source)) changed(b.from);
	for (const root of roots.keys()) roots.set(root, snapshot(root, b.policyLock));
	if (sourceDigest !== hash(JSON.stringify(bridgeImage(base, roots)))) changed(base);
	return result;
}

export function planKitBridge(dir: string, root: string, from: string, to: string, links: LinkChange[], policyLock: string, policy?: PolicyEntryMove): MoveBridge | undefined {
	const name = `.move-bridge-${randomUUID()}`, workspace = path.join(dir, name);
	const rows: BridgeLink[] = [];
	let copyRoot = false;
	for (const change of links) {
		let target: string;
		try { target = fs.realpathSync(change.path); }
		catch (error) {
			const code = (error as NodeJS.ErrnoException).code;
			if (code === "ENOENT" || code === "ENOTDIR") continue;
			throw error;
		}
		if (!isUnder(target, root) && !(isUnder(change.path, root) && isUnder(change.path, from) && isUnder(target, from))) continue;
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
	if (!rows.length && !policy) return;
	const info = stat(root);
	if (!info?.isDirectory()) changed(root);
	const source = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
	return { workspace, from: root, to: rebase(root, from, to), moveFrom: from, source, links: rows, copyRoot, policyLock, policy };
}

function unlockIncompleteCopy(dir: string) {
	const info = stat(dir);
	if (!info?.isDirectory()) return;
	fs.chmodSync(dir, mode(info) | 0o200);
	for (const child of fs.readdirSync(dir, { withFileTypes: true }))
		if (child.isDirectory()) unlockIncompleteCopy(path.join(dir, child.name));
}

/** Prefer the exact old text from the latest completed inverse move. */
export function restoreKitLinkText(profile: string, root: string, from: string, to: string, links: Map<string, LinkChange>, budget: Budget) {
	const dir = canonicalPath(envPath(process.env.SIMUL_MOVES_DIR || path.join(path.dirname(files().focus), "moves")));
	let names: string[];
	try { names = fs.readdirSync(dir); }
	catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return [];
		throw error;
	}
	let latest: Journal | undefined;
	for (const name of names) {
		if (!name.endsWith(".json")) continue;
		if (!budget.left) { budget.expire(dir); break; }
		const raw = text(path.join(dir, name));
		if (!raw) continue;
		try {
			const j: Journal = JSON.parse(raw);
			if (j.from !== to || j.to !== from || j.omp_profile !== profile || j.outcome !== "success"
				|| !j.moved || !j.done?.includes("omp") || !j.done.includes("spheres")
				|| name !== `${j.exec_id}.json` || latest && latest.started >= j.started) continue;
			latest = j;
		} catch { continue; }
	}
	if (!latest) return [];
	const j = latest;
	let plan: Plan | undefined;
	try {
		const raw = text(path.join(dir, `${j.exec_id}.plan`));
		if (raw) {
			const candidate: Plan = JSON.parse(raw);
			if (candidate.id === j.id && digest(candidate) === candidate.id && candidate.from === to
				&& candidate.to === from && candidate.omp_profile === profile) plan = candidate;
		}
	} catch { /* Use normal link text when a receipt cannot be verified. */ }
	const policy = plan?.changes.find(row => row.kind === "spheres_file");
	const kit = policy?.kind === "spheres_file" ? policy.kit : undefined;
	const proved = plan && kit && rebase(kit.root, to, from) === root
		&& sameIdentity(dirIdentity(from), plan.source) && sameInode(root, kit.identity)
		&& sameInode(path.dirname(to), kit.parents.before) && sameInode(path.dirname(from), kit.parents.after);
	const checked: string[] = [];
	const priorLinks = plan?.changes ?? j.kit_bridge?.links.map(row => row.change) ?? [];
	for (const prior of priorLinks) {
		if (prior.kind !== "link") continue;
		const movedPath = rebase(prior.path, to, from);
		if (!stat(movedPath)?.isSymbolicLink()) continue;
		const normal = links.get(movedPath) ?? linkChange(movedPath, from, to);
		const current = fs.readlinkSync(movedPath), parent = dirIdentity(path.dirname(movedPath));
		const target = linkTargetBeforeMove(movedPath, current, from);
		if (!target || !isUnder(target, root)) continue;
		if (proved && parent && sameIdentity(parent, prior.target.parent) && current === prior.desired && current !== prior.expected
			&& j.done.includes(prior.id) && linkTargetAfterMove(movedPath, prior.expected, from, to) === rebase(target, from, to)) {
			const id = `link:${movedPath}`;
			links.set(movedPath, { id, kind: "link", path: movedPath, old: current, new: prior.expected,
				target: { path: movedPath, parent }, expected: current, desired: prior.expected });
			checked.push(id);
		} else if (normal) {
			links.set(movedPath, { ...normal, notice: "Use normal link text because the previous move no longer matches." });
			checked.push(normal.id);
		}
	}
	return checked;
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

export function policyEntryMoves(file: string, target: string, from: string) {
	const parentEntry = path.join(canonicalPath(path.dirname(file)), path.basename(file));
	return isUnder(file, from) || isUnder(parentEntry, from) || isUnder(target, from);
}

export function planPolicyEntry(file: string, previous: string, from: string, to: string): PolicyEntryMove | undefined {
	if (!policyEntryMoves(file, previous, from)) return;
	const { configured, entry: location, origin: marker } = policyPaths();
	const dir = canonicalPath(path.dirname(location)), parent = dirIdentity(dir), id = randomUUID();
	const entry = path.join(dir, path.basename(location)), origin = path.join(dir, path.basename(marker));
	if (!parent || isUnder(dir, from) || isUnder(dir, to)) changed(dir);
	return { configured, entry, origin, parent, previous, next: rebase(previous, from, to),
		stage: `${entry}-${id}.copy`, scratch: `${entry}-${id}.link` };
}

export function stagePolicyEntry(p: PolicyEntryMove, ops: BridgeOps) {
	const parent = () => requireParent(p.entry, p.parent);
	parent();
	const published = stat(p.origin);
	if (published && JSON.parse(readText(p.origin)) !== p.configured) changed(p.origin);
	if ((published || stat(p.entry)) && !isLink(p.entry, p.previous)) changed(p.entry);
	const approved = readBytes(p.previous), fd = fs.openSync(p.stage, "wx", 0o400);
	try {
		const info = fs.fstatSync(fd, { bigint: true });
		p.stageId = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
		ops.save();
		fs.writeFileSync(fd, approved);
		fs.fsyncSync(fd);
	} finally { fs.closeSync(fd); }
	sync(path.dirname(p.stage));
	if (!approved.equals(readBytes(p.stage)) || !approved.equals(readBytes(p.previous))) changed(p.previous);
	p.staged = evidence(p.stage)!;
	ops.save();
	if (!stat(p.entry)) {
		fs.symlinkSync(p.stage, p.entry);
		sync(path.dirname(p.entry));
	} else replaceLink(p.entry, p.previous, p.stage, p.scratch, parent, ops, "kit-policy-entry-stage");
	if (!published) saveKitState(p.origin, p.configured);
}

export function finishPolicyEntry(p: PolicyEntryMove, moved: boolean, ops: BridgeOps) {
	if (p.done) return;
	const target = moved ? p.next : p.previous, parent = () => requireParent(p.entry, p.parent);
	parent();
	if (!moved && isLink(p.scratch, p.stage)) {
		if (!isLink(p.entry, p.previous)) changed(p.entry);
		fs.unlinkSync(p.scratch);
		sync(path.dirname(p.scratch));
	}
	if (moved || stat(p.entry)) {
		if (!stat(target)?.isFile()) changed(target);
		replaceLink(p.entry, p.stage, target, p.scratch, parent, ops, "kit-policy-entry-switch");
	}
	if (stat(p.stage)) {
		if (!p.stageId || !sameInode(p.stage, p.stageId) || p.staged && !matches(evidence(p.stage), p.staged)) changed(p.stage);
		fs.unlinkSync(p.stage);
		sync(path.dirname(p.stage));
	}
	p.done = true;
	ops.save();
}

function checkWorkspace(b: MoveBridge) {
	if (!b.workspaceId || !sameInode(b.workspace, b.workspaceId)) changed(b.workspace);
}

export function stageKitBridge(b: MoveBridge, ops: BridgeOps) {
	const { root, copy, switchLink } = items(b);
	ops.hook("before:kit-bridge-stage");
	fs.mkdirSync(b.workspace, { mode: 0o700 });
	sync(path.dirname(b.workspace));
	const info = stat(b.workspace)!;
	b.workspaceId = { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) };
	ops.save();
	if (b.copyRoot) {
		b.copy = stageCopy(b, copy);
		ops.save();
		fs.symlinkSync(b.from, root);
		sync(b.workspace);
		ops.publishRoot(root);
	}
	ops.hook("after:kit-bridge-stage");
	for (const { change, temporary, scratch } of b.links) {
		replaceLink(change.path, change.expected, temporary, path.join(path.dirname(change.path), scratch),
			() => requireParent(change.path, change.target.parent), ops, "kit-bridge-link");
	}
	if (b.copyRoot) {
		if (!b.copy || !matches(copyEvidence(copy), b.copy)) changed(copy);
		replaceLink(root, b.from, path.join(copy, b.copyKit ?? ""), switchLink, () => checkWorkspace(b), ops, "kit-bridge-copy-switch");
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
		const copyKit = path.join(copy, b.copyKit ?? "");
		if (!moved && isLink(root, b.from) && isLink(switchLink, copyKit)) {
			fs.unlinkSync(switchLink);
			sync(b.workspace);
		}
		if (isLink(root, copyKit) && (!b.copy || !matches(copyEvidence(copy), b.copy))) changed(copy);
		replaceLink(root, copyKit, destination, switchLink, () => checkWorkspace(b), ops, "kit-bridge-switch");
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
		if (moved && fs.realpathSync(path.isAbsolute(final) ? final : `${path.dirname(file)}/${final}`) !== movedTarget) changed(file);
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
			if (stat(discard)) disposeCopy(b, discard, ops);
		} else if (stat(copy)) {
			// No link can reference an incomplete, unpublished copy in this private workspace.
			unlockIncompleteCopy(copy);
			fs.rmSync(copy, { recursive: true });
		}
		fs.rmdirSync(b.workspace);
		sync(path.dirname(b.workspace));
		ops.hook("after:kit-bridge-disposal");
	}
	delete b.discardEntries;
	b.done = true;
	ops.save();
}
