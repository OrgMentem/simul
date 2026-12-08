import * as fs from "node:fs";
import * as path from "node:path";
import { copyTree, evidence, exists, matches, plainPath, refuse, renameNew, stat, sync, type NodeEvidence } from "./disk";
import { kitItemName } from "../../spheres-file";

interface Transfer { from: string; to: string; item: NodeEvidence }
export type FolderStep =
	| ({ type: "stage-tree"; stage: string; staged?: NodeEvidence } & Transfer)
	| { type: "drop-copy"; path: string; stage: string; item: NodeEvidence }
	| { type: "publish-bundle"; from: string; to: string; staged?: NodeEvidence }
	| ({ type: "hold-original"; copy: string } & Transfer)
	| ({ type: "restore-original"; copy: string; stage: string; staged?: NodeEvidence; disposalStarted?: true } & Transfer)
	| { type: "check-staged"; root: string; stagedRoot: string; sourceNames?: string[]; names: string[]; entries: { source: string; copy: string; item: NodeEvidence }[] };

export const sameInode = (file: string, item: Pick<NodeEvidence, "dev" | "ino" | "birth">) => {
	const info = stat(file);
	return Boolean(info && String(info.dev) === item.dev && String(info.ino) === item.ino && String(info.birthtimeNs) === item.birth);
};

function changed(file: string): never {
	return refuse(`The bundle changed: ${file}`, "Stage again", "Open in editor");
}

function place(step: Extract<FolderStep, { type: "stage-tree" | "restore-original" }>, source: string, resumed: boolean,
	prepare: (step: FolderStep) => void, staged: () => void) {
	const { stage, to, item } = step;
	if (exists(to)) {
		if (!resumed || !step.staged || !matches(evidence(to), step.staged)) changed(to);
		return step.staged;
	}
	if (!matches(evidence(source), item, step.type === "restore-original")) changed(source);
	const scratch = path.join(stage, "item");
	if (!exists(stage)) { fs.mkdirSync(stage, { mode: 0o700 }); sync(path.dirname(stage)); }
	else if (!resumed || !stat(stage)?.isDirectory() || Number(stat(stage)!.mode & 0o077n)) changed(stage);
	if (exists(scratch) && !matches(evidence(scratch), item, true)) fs.rmSync(scratch, { recursive: true });
	if (!exists(scratch)) copyTree(source, scratch, true);
	const copy = evidence(scratch)!;
	if (!matches(copy, item, true)) changed(scratch);
	prepare({ ...step, staged: copy });
	staged();
	renameNew(scratch, to);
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
			if (!resumed || !sameInode(step.to, step.item)) {
				if (!matches(evidence(step.from), step.item)) changed(step.from);
				renameNew(step.from, step.to);
			}
			return { type: "restore-original", from: step.to, to: step.from, item: step.item, copy: step.copy, stage: `${step.to}-undo` };
		}
		case "restore-original": {
			if (resumed && sameInode(step.to, step.item)) return null;
			// An interrupted recursive deletion can leave the original inode with
			// incomplete contents. Old journals also used this path for disposal.
			const disposal = `${step.from}-dispose`;
			const retained = step.disposalStarted ? null : exists(step.from) ? step.from
				: matches(evidence(disposal), step.item) ? disposal : null;
			if (retained) {
				if (!sameInode(retained, step.item)) changed(retained);
				renameNew(retained, step.to);
			} else place(step, plainPath(step.copy), resumed, prepare, staged);
			return null;
		}
	}
}
