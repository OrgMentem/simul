import * as fs from "node:fs";
import * as path from "node:path";
import { copyTree, evidence, exchange, exists, matches, plainPath, refuse, renameNew, stat, sync, type NodeEvidence } from "./disk";
import { kitItemName } from "../../spheres-file";
import type { DisposalEntry } from "./disposal";

interface Transfer { from: string; to: string; item: NodeEvidence }
export type FolderStep =
	| ({ type: "stage-tree"; stage: string; staged?: NodeEvidence } & Transfer)
	| { type: "drop-copy"; path: string; stage: string; item: NodeEvidence; disposalEntries?: DisposalEntry[] }
	| { type: "publish-bundle"; from: string; to: string; staged?: NodeEvidence }
	| ({ type: "hold-original"; copy: string; link?: string } & Transfer)
	| ({ type: "restore-original"; copy: string; stage: string; link?: string; staged?: NodeEvidence; disposalStarted?: true; disposalEntries?: DisposalEntry[] } & Transfer)
	| { type: "check-staged"; root: string; stagedRoot: string; sourceNames?: string[]; names: string[]; entries: { source: string; copy: string; item: NodeEvidence }[] };

export const sameInode = (file: string, item: Pick<NodeEvidence, "dev" | "ino" | "birth">) => {
	const info = stat(file);
	return Boolean(info && String(info.dev) === item.dev && String(info.ino) === item.ino && String(info.birthtimeNs) === item.birth);
};

export function isLink(file: string, target: string) {
	return stat(file)?.isSymbolicLink() === true && fs.readlinkSync(file) === target;
}

function removeSwapLink(file: string, target: string) {
	if (!exists(file)) return;
	if (!isLink(file, target)) changed(file);
	fs.unlinkSync(file);
	sync(path.dirname(file));
}

function changed(file: string): never {
	return refuse(`The bundle changed: ${file}`, "Stage again", "Open in editor");
}

function place(step: Extract<FolderStep, { type: "stage-tree" | "restore-original" }>, source: string, resumed: boolean,
	prepare: (step: FolderStep) => void, staged: () => void) {
	const { stage, to, item } = step;
	const link = step.type === "restore-original" ? step.link : undefined;
	const scratch = path.join(stage, "item");
	if (exists(to) && (link === undefined || !isLink(to, link))) {
		if (!resumed || !step.staged || !matches(evidence(to), step.staged)) changed(to);
		if (link !== undefined) removeSwapLink(scratch, link);
		return step.staged;
	}
	if (!matches(evidence(source), item, step.type === "restore-original")) changed(source);
	if (!exists(stage)) { fs.mkdirSync(stage, { mode: 0o700 }); sync(path.dirname(stage)); }
	else if (!resumed || !stat(stage)?.isDirectory() || Number(stat(stage)!.mode & 0o077n)) changed(stage);
	if (exists(scratch) && !matches(evidence(scratch), item, true)) fs.rmSync(scratch, { recursive: true });
	if (!exists(scratch)) copyTree(source, scratch, true);
	const copy = evidence(scratch)!;
	if (!matches(copy, item, true)) changed(scratch);
	prepare({ ...step, staged: copy });
	staged();
	if (link === undefined) renameNew(scratch, to);
	else {
		if (!isLink(to, link)) changed(to);
		exchange(scratch, to);
		removeSwapLink(scratch, link);
	}
	return copy;
}

export function runFolderStep(step: FolderStep, resumed: boolean, prepare: (step: FolderStep) => void, staged: () => void): FolderStep | ({ type: "move" } & Transfer) | null {
	switch (step.type) {
		case "stage-tree": {
			plainPath(step.stage);
			const copied = place(step, step.from, resumed, prepare, staged);
			return { type: "drop-copy", path: step.to, stage: step.stage, item: copied };
		}
		case "publish-bundle": {
			const item = step.staged ?? evidence(step.from);
			if (!item) changed(step.from);
			if (!resumed || !sameInode(step.to, item)) {
				if (!matches(evidence(step.from), item)) changed(step.from);
				prepare({ ...step, staged: item });
				renameNew(step.from, step.to);
			}
			return { type: "move", from: step.to, to: step.from, item };
		}
		case "drop-copy": {
			const discard = plainPath(path.join(step.stage, "discard"));
			if (exists(discard)) {
				if (!resumed || !sameInode(discard, step.item)) changed(discard);
			} else {
				if (!matches(evidence(step.path), step.item)) changed(step.path);
				if (!exists(step.stage)) { fs.mkdirSync(step.stage, { mode: 0o700 }); sync(path.dirname(step.stage)); }
				renameNew(step.path, discard);
			}
			return null;
		}
		case "check-staged":
			if (JSON.stringify((step.sourceNames ? fs.readdirSync(step.root) : fs.readdirSync(step.root).filter(kitItemName)).sort()) !== JSON.stringify(step.sourceNames ?? step.names)) changed(step.root);
			if (JSON.stringify(fs.readdirSync(step.stagedRoot).sort()) !== JSON.stringify(step.names)) changed(step.stagedRoot);
			for (const { source, copy, item } of step.entries) {
				if (!matches(evidence(source), item)) changed(source);
				if (!matches(evidence(copy), item, true)) changed(copy);
			}
			return null;
		case "hold-original": {
			const { from, to, item, copy, link } = step;
			if (link !== undefined) {
				if (!resumed || !sameInode(to, item)) {
					if (!matches(evidence(from), item) || !matches(evidence(copy), item, true)) changed(from);
					if (!exists(to)) { fs.symlinkSync(link, to); sync(path.dirname(to)); }
					else if (!resumed || !isLink(to, link)) changed(to);
					staged();
					if (!isLink(to, link) || !matches(evidence(from), item)) changed(from);
					exchange(from, to);
				}
				if (!isLink(from, link)) changed(from);
			} else if (!resumed || !sameInode(to, item)) {
				if (!matches(evidence(from), item)) changed(from);
				renameNew(from, to);
			}
			return { type: "restore-original", from: to, to: from, item, copy, stage: `${to}-undo`, link };
		}
		case "restore-original": {
			if (resumed && sameInode(step.to, step.item)) {
				if (step.link !== undefined) {
					if (isLink(step.from, step.link)) removeSwapLink(step.from, step.link);
					else if (isLink(`${step.from}-dispose`, step.link)) removeSwapLink(`${step.from}-dispose`, step.link);
				}
				return null;
			}
			// An interrupted recursive deletion can leave the original inode with
			// incomplete contents. Old journals also used this path for disposal.
			const disposal = `${step.from}-dispose`;
			const retained = step.disposalStarted ? null : exists(step.from) ? step.from
				: matches(evidence(disposal), step.item) ? disposal : null;
			if (retained) {
				if (!sameInode(retained, step.item)) changed(retained);
				if (step.link === undefined) renameNew(retained, step.to);
				else {
					if (!isLink(step.to, step.link)) changed(step.to);
					exchange(retained, step.to);
					removeSwapLink(retained, step.link);
				}
			} else place(step, plainPath(step.copy), resumed, prepare, staged);
			return null;
		}
	}
}
