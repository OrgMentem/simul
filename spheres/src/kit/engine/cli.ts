import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { ompProfile } from "../../move/common";
import { withLock } from "../../write";
import { linkTarget } from "../../paths";
import { isMap, kitItemName, readSpheresFile, type Raw } from "../../spheres-file";
import { checkpoint, entries, JournalBusy, journalPath, load, recordAdoptionRefusal, save, withJournal, withPolicyLease, type Journal } from "../journal";
import { CopyListEdit, requireRuleSupport } from "../deny";
import { readActivePolicy, ruleProfileSupport, selectRulePolicy } from "../deny-policy";
import { authorize, changeConsent, ConsentRequired, localState, undoConsent, type LocalState } from "../owners/index";
import { applyArgs, addArgs, forgetArgs } from "../owners/chezmoi";
import { checkStowLinks, stowArgs } from "../owners/stow";
import { equal, evidence, exists, hash, KitRefusal, matches, plainPath, readBytes, readText, real, refuse, renameNew, stat, sync, under } from "./disk";
import { buildPlan, type ProjectKit, type Request, type Scan, type ScanOptions } from "./plan";
import { clearWriteScratch, located, runStep, stepPaths, StepBuilder, type Plan, type Step } from "./steps";
import { document, editableFields, get, isRulePathFilter, ruleRegex } from "./fields";
import { isLink, sameInode } from "./folder-steps";
import { assertAdoptionUnmanaged } from "../scan-owners";
import { OpenFolderUndo } from "./folder-plan";
import { disposalProof, disposeEntries, originalManifest } from "./disposal";

export const KIT_PROTOCOL = 1;

function viewResult(result: unknown): unknown {
	if (!isMap(result)) return result;
	const compact = (part: unknown) => isMap(part) && Array.isArray(part.projects) ? {
		projects: part.projects.map(({ cells: _cells, ...totals }) => totals),
	} : undefined;
	return { ...result, before: compact(result.before), after: compact(result.after) };
}

function show(journal: Journal) {
	const { id, op, steps, before, after, warnings, reach, selection, destination, changes, kitFolder } = journal.plan;
	return { version: KIT_PROTOCOL, id, op, effect: journal.effect, phase: journal.phase, before, after, warnings, reach, selection, destination, changes, kitFolder, undo: journal.undo ?? null, parent: journal.parent,
		closed: journal.closed, remaining: journal.reachProgress?.remaining, kept: journal.retained?.map(notice => notice.path),
		steps: steps.map((step, index) => ({ type: step.type, paths: stepPaths(step), state: index < journal.cursor ? "done" : index === journal.intent ? "intent" : "pending",
			...(step.type === "link" && { target: path.resolve(path.dirname(step.path), step.target) }),
			...(step.type === "hold-original" && step.link !== undefined && { target: step.copy }), ...ownerCommand(step) })) };
}

class ChangedDraft extends KitRefusal {
	constructor(readonly replacement?: Journal, reason?: string) {
		super(reason ? `The draft changed: review it again. ${reason}` : "The draft changed: review it again", ["Review draft"]);
	}
}

function ownerCommand(step: Step) {
	if (step.type === "deploy" || step.type === "chez-add" || step.type === "chez-forget") {
		return { command: [step.config.binary, ...(step.type === "deploy" ? applyArgs(step.target) : step.type === "chez-add" ? addArgs(step.target) : forgetArgs(step.target))] };
	}
	if (step.type === "stow-check") return { command: stowArgs(step.config, true) };
	if (step.type === "link" && step.stow) return { command: stowArgs(step.stow) };
	return {};
}
function checked(ctx: LocalState, journal: Journal, fn: (policyFd?: number, verify?: () => void) => void, configParents = false) {
	const check = () => {
		for (const entry of journal.plan.access) {
			const current = authorize(ctx, entry.path, entry.use);
			const sameChez = current.kind === "chezmoi" && entry.owner.kind === "chezmoi" && equal(current.enrollment, entry.owner.enrollment);
			if (!sameChez && !equal(current, entry.owner)) refuse(`Ownership changed for ${entry.path}`, "Make a new plan", "Open source");
		}
	};
	check();
	if (configParents) { fn(); return; }
	const policy = journal.plan.access.find(access => access.use === "policy");
	const change = journal.plan.steps.find(step => (step.type === "file" || step.type === "link") && step.path === ctx.policy);
	if (!policy && !journal.request && !change) { fn(); return; }
	const previous = linkTarget(ctx.policy), next = change?.type === "link" && path.resolve(path.dirname(ctx.policy), change.target);
	const target = next ? linkTarget(next) : previous;
	const lock = `${target}.lock`;
	const write = () => withLock(lock, () => withPolicyLease(lock, policyFd => {
		if (linkTarget(ctx.policy) !== previous) refuse("The policy link changed");
		const verify = () => {
			check();
			const now = linkTarget(ctx.policy);
			const published = change?.type === "link" && journal.cursor > journal.plan.steps.indexOf(change)
				&& (change.create ? now === target && isLink(change.path, change.target) : now === entry && !exists(change.path));
			if (now !== previous && !published || next && linkTarget(next) !== target) refuse("The policy link changed");
			if (journal.plan.reach?.item.startsWith("rule:")) requireRuleSupport(os.homedir(), ompProfile());
		};
		verify();
		fn(policyFd, verify);
	}));
	// Creation and removal switch which lock ordinary writers select. Hold both names during the switch.
	const entry = change?.type === "link" ? path.join(linkTarget(path.dirname(ctx.policy)), path.basename(ctx.policy)) : target;
	if (entry !== target) withLock(`${entry}.lock`, write);
	else write();
}

function cleanup(j: Journal, persist: () => void) {
	const kept: string[] = [];
	for (const step of j.plan.steps) {
		if (step.type !== "retire") continue;
		if (exists(step.tomb) && matches(evidence(step.tomb), step.item)) { fs.rmSync(step.tomb, { recursive: true }); sync(path.dirname(step.tomb)); }
		if (stat(step.stage)?.isDirectory() && fs.readdirSync(step.stage).length === 0) fs.rmdirSync(step.stage);
	}
	for (const step of j.plan.steps) {
		if (step.type !== "drop-copy" && step.type !== "stage-tree" && step.type !== "restore-original") continue;
		if (step.type === "restore-original" && exists(`${step.from}-dispose`)) kept.push(`${step.from}-dispose`);
		const scratch = path.join(step.stage, "discard");
		if (step.type === "drop-copy" && exists(scratch)) {
			if (!step.disposalEntries) {
				const entries = originalManifest(scratch, step.item);
				if (!entries) { kept.push(scratch); continue; }
				step.disposalEntries = entries;
				persist();
			}
			const changed = {};
			try {
				disposeEntries(step.disposalEntries, scratch, i => path.join(scratch, `.kit-${j.plan.id}-${i}`),
					file => { kept.push(file); throw changed; }, () => {},
					name => checkpoint(`discarded:${path.join(path.basename(step.path), name)}`));
			} catch (error) { if (error !== changed) throw error; }
		}
		if (stat(step.stage)?.isDirectory() && !fs.readdirSync(step.stage).length) { fs.rmdirSync(step.stage); sync(path.dirname(step.stage)); }
	}
	return kept;
}

function checkFolderOwners(steps: readonly Step[]) {
	const paths = new Set<string>();
	for (const step of steps) {
		if (step.type === "check-staged" || step.type === "deploy" || step.type === "patch" && step.format === "policy") continue;
		for (const file of stepPaths(step)) paths.add(file);
	}
	assertAdoptionUnmanaged(os.homedir(), [...paths]);
}

function execute(ctx: LocalState, j: Journal, fd: number, recheck?: () => void) {
	const file = journalPath(ctx, j.plan.id), persist = () => save(file, j);
	let kept: string[] = [];
	const steps = j.plan.steps;
	let first = 0, last = steps.length;
	// The configured lock lives inside these directories. Create them under
	// the Kit journal lock first; remove only our own empty directories last.
	while (first < last) {
		const step = steps[first];
		if (step.type !== "mkdir" || !under(ctx.config, step.path)) break;
		first++;
	}
	while (last > first) {
		const step = steps[last - 1];
		if (step.type !== "rmdir" || !under(ctx.config, step.path)) break;
		last--;
	}
	const runThrough = (end: number, configParents = false) => checked(ctx, j, (policyFd, verify) => {
		if (j.phase === "planned") recheck?.();
		const fds = policyFd === undefined ? [fd] : [fd, policyFd];
		const folderWrite = folderOperations.includes(j.plan.op.startsWith("undo-") ? j.plan.op.slice(5) : j.plan.op);
		if (folderWrite) checkFolderOwners(j.plan.steps.slice(j.cursor));
		const adoption = j.plan.steps.find(step => step.type === "check-staged");
		if (j.phase === "planned") for (const step of j.plan.steps) {
			if (step.type === "stow-check") checkStowLinks(step.config, step.links, fds, false);
		}
		if (j.phase === "planned") {
			j.phase = "pending";
			persist();
			checkpoint("pending");
		}
		while (j.cursor < end) {
			const i = j.cursor, step = j.plan.steps[i], resumed = j.intent === i;
			j.intent = i;
			persist();
			if (step.type === "check-staged") verify?.();
			if (step.type === "publish-bundle" && adoption) {
				verify?.();
				checkFolderOwners(j.plan.steps.slice(j.cursor));
				if (exists(step.from)) runStep(adoption, false, "", fds, () => {}, () => {});
			}
			const writingPolicy = step.type === "deploy" || step.type === "patch" && step.format === "policy" && (!step.staged || !sameInode(step.path, step.staged));
			if (j.plan.op === "adopt-bundle" && writingPolicy) {
				for (const prior of j.plan.steps) {
					if (prior.type === "check-staged" && !equal((prior.sourceNames ? fs.readdirSync(prior.root) : fs.readdirSync(prior.root).filter(kitItemName)).sort(), prior.sourceNames ?? prior.names))
						refuse(`The bundle changed: ${prior.root}`, "Stage again", "Open in editor");
					if (prior.type === "hold-original" && (real(prior.from) !== prior.copy || !matches(evidence(prior.to), prior.item) || !matches(evidence(prior.copy), prior.item, true)))
						refuse(`The bundle changed: ${prior.from}`, "Stage again", "Open in editor");
				}
			}
			if (j.plan.op === "setup-folder" && j.plan.shelfRelocation &&
				(writingPolicy || step.type === "file" && step.path === ctx.policy && (!step.created || !sameInode(step.path, step.created)))) {
				const hold = j.plan.steps.find(step => step.type === "hold-original");
				if (hold?.type === "hold-original" && (exists(hold.from) || !matches(evidence(hold.to), hold.item) || !matches(evidence(hold.copy), hold.item, true)))
					refuse(`The Shelf changed: kept the original at ${hold.to}`, "Stage again", "Open in editor");
			}
			checkpoint(`intent:${i}`);
			const where = stepPaths(step).at(-1)!;
			j.inverse[i] = runStep(step, resumed, path.join(path.dirname(where), `.kit-write-${j.plan.id}-${i}`), fds, next => {
				j.plan.steps[i] = next;
				persist();
				checkpoint(`${(next.type === "file" && !next.created || next.type === "patch" && !next.staged) ? "scratch" : "prepared"}:${i}`);
			}, point => checkpoint(`${point ?? "staged"}:${i}`));
			const next = j.plan.steps[i + 1];
			const receipt = j.inverse[i];
			const shelf = j.plan.shelfRelocation;
			if (shelf && step.type === "stage-tree" && step.to === shelf.to) {
				for (const node of shelf.nodes) {
					const copy = evidence(path.join(shelf.to, path.relative(shelf.from, node.path)));
					if (!copy || !matches(copy, node.item, true)) refuse(`The staged Shelf differs at ${node.path}`);
					node.copy = copy;
				}
			}
			if (step.type === "patch" && receipt?.type === "patch" && receipt.deploy && next?.type === "deploy")
				next.expected = receipt.deploy.before;
			const rename = j.plan.refreshRename;
			if (rename?.after === i) {
				const group = j.plan.steps.slice(i + 1, rename.through);
				const move = group.find(row => "from" in row);
				const updated = move && evidence(move.from);
				if (!updated) refuse("The renamed item disappeared before the move");
				for (const row of group) {
					if ("from" in row && "item" in row) row.item = updated;
					if (row.type === "backup") {
						const manifest = evidence(row.source);
						if (!manifest) refuse(`The owner source disappeared: ${row.source}`);
						row.item = manifest;
					}
					if (row.type === "chez-add" || row.type === "chez-forget") row.targetDigest = updated.digest;
					if (row.type === "chez-forget") {
						const backup = group.find(candidate => candidate.type === "backup" && candidate.target === row.backup);
						if (backup?.type === "backup") row.manifest = backup.item.digest;
					}
				}
			}
			checkpoint(`effect:${i}`);
			if (step.type === "publish") {
				const retire = j.plan.steps[i + 1];
				const published = j.plan.steps[i];
				if (retire?.type === "retire" && published.type === "publish") retire.published = published.staged;
			}
			j.cursor++;
			delete j.intent;
			persist();
			checkpoint(`receipt:${i}`);
		}
		verify?.();
		if (end !== steps.length) return;
		j.phase = "done";
		persist();
		checkpoint("done");
		kept = cleanup(j, persist);
	}, configParents);
	if (j.cursor < first) runThrough(first, true);
	if (j.cursor < last || !steps.length) runThrough(last);
	if (j.cursor < steps.length) runThrough(steps.length, true);
	if (j.phase === "pending" && j.cursor === steps.length) runThrough(steps.length, last < steps.length);
	return completed(ctx, j, kept);
}

function completed(ctx: LocalState, j: Journal, kept: string[]) {
	if (j.parent) {
		const parent = load(ctx, j.parent);
		parent.phase = "undone";
		parent.undo = j.plan.id;
		if (kept.length && parent.plan.op === "adopt-bundle") parent.retained = kept.map(path => ({ path, message: `Kit kept this file during Undo: ${path}` }));
		save(journalPath(ctx, j.parent), parent);
	}
	return { ...show(j), kept };
}

function recoverDone(ctx: LocalState, j: Journal) {
	let kept: string[] = [];
	if (j.plan.steps.some(step => ["retire", "drop-copy", "restore-original", "stage-tree"].includes(step.type)))
		checked(ctx, j, () => { kept = cleanup(j, () => save(journalPath(ctx, j.plan.id), j)); });
	return completed(ctx, j, kept);
}

const folderOperations = ["setup-folder", "adopt-bundle", "init-existing"];
const folderOperation = (j: Journal) => folderOperations.includes(j.plan.op);

function rewindFolderIntent(ctx: LocalState, j: Journal, fd: number) {
	const i = j.intent;
	if (i === undefined) {
		// A crash after a receipt leaves no intent, but the policy locks can
		// still occupy the parent that Put back must remove.
		if (exists(`${ctx.policy}.lock`)) checked(ctx, j, () => {});
		return;
	}
	const step = j.plan.steps[i];
	if (step.type === "deploy" && deploymentRollback(j)) return;
	checked(ctx, j, policyFd => {
		const where = stepPaths(step).at(-1)!;
		const temp = path.join(path.dirname(where), `.kit-write-${j.plan.id}-${i}`);
		const ran = step.type === "mkdir" ? step.created && sameInode(step.path, step.created)
			: step.type === "stage-tree" ? step.staged && sameInode(step.to, step.staged)
			: step.type === "publish-bundle" ? step.staged && sameInode(step.to, step.staged)
			: step.type === "hold-original" || step.type === "move" ? sameInode(step.to, step.item)
			: step.type === "link" ? stat(step.path)?.isSymbolicLink() && fs.readlinkSync(step.path) === step.target
			: step.type === "patch" ? step.staged && sameInode(step.path, step.staged)
			: step.type === "file" ? step.created && sameInode(step.path, step.created)
			: step.type === "deploy" ? step.expected !== undefined && stat(step.target)?.isFile() && hash(readBytes(step.target)) === step.expected
			: step.type === "check-staged" ? false
			: refuse("Finish the owner step before putting it back", "Finish");
		if (ran) {
			checkFolderOwners([step]);
			j.inverse[i] = runStep(step, true, temp, policyFd === undefined ? [fd] : [fd, policyFd], () => {}, () => {});
			j.cursor++;
		} else if (step.type === "hold-original" && step.link !== undefined && exists(step.to)) {
			plainPath(path.dirname(step.to));
			if (!isLink(step.to, step.link)) refuse(`The staged link changed: ${step.to}`, "Open in editor");
			fs.unlinkSync(step.to); sync(path.dirname(step.to));
		} else if (step.type === "stage-tree" && stat(step.stage)?.isDirectory()) {
			const scratch = path.join(step.stage, "item");
			if (exists(scratch)) fs.rmSync(scratch, { recursive: true });
			fs.rmdirSync(step.stage); sync(path.dirname(step.stage));
		} else if (step.type === "mkdir" && exists(step.stage)) {
			fs.rmdirSync(step.stage); sync(path.dirname(step.stage));
		} else if (step.type === "file" || step.type === "patch") {
			clearWriteScratch(temp, step);
		} else if (step.type === "deploy") {
			refuse("Finish the owner step before putting it back", "Finish");
		}
		delete j.intent;
		save(journalPath(ctx, j.plan.id), j);
	}, step.type === "mkdir" && under(ctx.config, step.path));
}

function shelfUndo(ctx: LocalState, j: Journal) {
	const legacy = path.join(ctx.config, "shelf");
	if (ctx.shelf === legacy || j.plan.op === "setup-folder") return j;
	const moved = [...entries(ctx)].find(entry => entry.phase === "done" && entry.plan.op === "setup-folder"
		&& (!j.createdAt || !entry.createdAt || j.createdAt < entry.createdAt)
		&& entry.plan.shelfRelocation?.from === legacy && entry.plan.shelfRelocation.to === ctx.shelf)?.plan.shelfRelocation;
	if (!moved) return j;
	const relocate = (file: string) => under(file, legacy) ? ctx.shelf + file.slice(legacy.length) : file;
	const receipts = new Map(moved.nodes.map(node => [node.path, node]));
	const move = (step: Step | null) => {
		if (!step) return step;
		if (step.type === "rmdir" && step.path === legacy) return null;
		const next = { ...step };
		if (next.type === "move") {
			const node = receipts.get(next.from);
			if (node?.copy && matches(node.item, next.item)) next.item = node.copy;
		}
		if (next.type === "file" && next.created) {
			const node = receipts.get(next.path);
			if (node?.copy && matches(node.item, next.created)) next.created = node.copy;
		}
		if (next.type === "rmdir") {
			const node = receipts.get(next.path);
			if (node?.copy && node.item.dev === next.created.dev && node.item.ino === next.created.ino && node.item.birth === next.created.birth)
				next.created = { ...node.copy, digest: next.created.digest };
		}
		if ("from" in next) { next.from = relocate(next.from); next.to = relocate(next.to); }
		if ("path" in next) next.path = relocate(next.path);
		if ("stage" in next) next.stage = relocate(next.stage);
		if ("tomb" in next) next.tomb = relocate(next.tomb);
		return next;
	};
	const access = j.plan.access.map(entry => entry.owner.kind === "shelf" ? { ...entry, path: relocate(entry.path),
		owner: { ...entry.owner, physical: relocate(entry.owner.physical), base: ctx.shelf } } : entry);
	return { ...j, inverse: j.inverse.map(move), plan: { ...j.plan, access } };
}

interface ReachProof { policy: Raw; bundles: ReadonlySet<string>; adoptions: ReadonlySet<string>; only?: string; project?: string }

/** A successful reach scan may remove only unchanged originals from completed adoptions. */
export function checkRetained(profile: string, { policy, bundles, adoptions, only, project }: ReachProof) {
	const ctx = localState(profile), closed: string[] = [];
	const notices: { path: string; message: string }[] = [];
	if (!stat(ctx.dir)) return { notices, closed };
	let image: string | undefined;
	try {
		withJournal(ctx, () => {
			for (const j of entries(ctx)) {
				if (only && j.plan.id !== only) continue;
				if ((j.plan.op !== "adopt-bundle" && !(j.plan.op === "setup-folder" && j.closed && j.plan.shelfRelocation)) || j.phase !== "done" || j.undo) continue;
				if (j.plan.op === "adopt-bundle") {
					if (j.closed) {
						closed.push(j.plan.id);
						if (only) notices.push(...(j.retained ?? []));
						continue;
					}
					if (!adoptions.has(j.plan.id) || !j.plan.kitFolder || !bundles.has(j.plan.kitFolder.path)) continue;
					if (j.reachChecked && !only && (!project || j.checkedProject === project)) continue;
				}
				checked(ctx, j, () => {
					const live = readActivePolicy(ctx.policy, os.homedir(), () => profile).policy;
					if (!live.present || JSON.stringify(live.raw) !== (image ??= JSON.stringify(policy)))
						refuse("The spheres file changed. Check reach again.");
					if (j.reachChecked) {
						if (project) j.checkedProject = project;
						if (only) {
							j.closed = true;
							delete j.reachProgress;
							closed.push(j.plan.id);
							notices.push(...(j.retained ?? []).filter(notice => exists(notice.path)));
						}
						save(journalPath(ctx, j.plan.id), j);
						return;
					}
					const firstNotice = notices.length;
					for (const [i, step] of j.plan.steps.entries()) {
						if (step.type !== "hold-original") continue;
						const disposal = `${step.to}-dispose`;
						let held = exists(step.to) ? step.to : disposal;
						if (!exists(held)) continue;
						const restore = j.inverse[i];
						if (restore?.type !== "restore-original") refuse(`The original has no Undo record: ${held}`);
						if (restore.disposalStarted && !restore.disposalEntries) {
							notices.push({ path: held, message: `Original disposal did not finish. Kept at ${held}` });
							continue;
						}
						const verb = j.plan.op === "adopt-bundle" ? "Give to Simul" : "Set up Kit folder";
						const keep = (file = held) => notices.push({ path: file, message: `Original changed after ${verb}: ${step.from}. Kept at ${file}` });
						const manifest = restore.disposalEntries ?? originalManifest(held, step.item);
						if (!manifest) { keep(); continue; }
						if (!disposalProof(() => (j.plan.op === "adopt-bundle" ? real(step.from) === step.copy : !exists(step.from))
							&& matches(evidence(step.copy), step.item, true))) {
							notices.push({ path: held, message: `The Kit copy or its link changed. Kept the original at ${held}` });
							continue;
						}
						if (held !== disposal) { renameNew(held, disposal); held = disposal; }
						if (!restore.disposalEntries) {
							restore.disposalStarted = true;
							restore.disposalEntries = manifest;
							save(journalPath(ctx, j.plan.id), j);
							checkpoint(`dispose:${i}`);
						}
						const changed = {};
						try {
							disposeEntries(restore.disposalEntries, held, index => path.join(held, `.kit-${j.plan.id}-${index}`),
								file => { keep(file); throw changed; }, () => {}, () => checkpoint(`entry-disposed:${i}`));
						} catch (error) { if (error !== changed) throw error; }
					}
					if (j.plan.op === "adopt-bundle") {
						j.reachChecked = true;
						if (project) j.checkedProject = project;
						if (only) { j.closed = true; delete j.reachProgress; }
						j.retained = notices.slice(firstNotice);
						save(journalPath(ctx, j.plan.id), j);
						if (j.closed) closed.push(j.plan.id);
					}
				});
			}
		});
	} catch (error) {
		if (!(error instanceof JournalBusy)) notices.push({ path: ctx.dir, message: error instanceof Error ? error.message : String(error) });
	}
	return { notices, closed };
}

function inverse(ctx: LocalState, j: Journal) {
	const reversed = j.inverse.slice(0, j.cursor).reverse().filter((step): step is Step => step !== null);
	// A deployment follows its inverse source edit, not the reverse of their execution order.
	for (let i = 0; i < reversed.length; i++) {
		const deploy = reversed[i], edit = reversed[i + 1];
		if (deploy?.type === "deploy" && edit?.type === "patch" && edit.path === deploy.source) [reversed[i], reversed[++i]] = [edit, deploy];
	}
	for (const adapter of [...reversed]) {
		if (adapter.type !== "chez-add" && adapter.type !== "chez-forget") continue;
		const effect = reversed.find(step =>
			(step.type === "move" && (adapter.type === "chez-add" ? step.to : step.from) === adapter.target) ||
			(adapter.type === "chez-forget" && (step.type === "rmdir" || (step.type === "patch" && step.remove)) && step.path === adapter.target));
		if (!effect || reversed.indexOf(effect) < reversed.indexOf(adapter)) continue;
		reversed.splice(reversed.indexOf(adapter), 1);
		reversed.splice(reversed.indexOf(effect) + 1, 0, adapter);
	}
	const b = new StepBuilder();
	for (const step of reversed) {
		if (step.type === "move") b.move(step.from, step.to, step.item, under(step.from, ctx.shelf) ? ctx.shelf : undefined);
		else b.steps.push(step);
	}
	const id = randomUUID();
	const reach = j.plan.reach && { ...j.plan.reach, spheres: j.plan.reach.spheres.map(row => ({ ...row, before: row.after, after: row.before })) };
	const undo: Journal = { version: 1, host: ctx.host, plan: { ...j.plan, id, op: `undo-${j.plan.op}`, before: j.plan.after, after: j.plan.before, reach, steps: b.steps, refreshRename: undefined }, phase: "planned", cursor: 0, inverse: [], parent: j.plan.id };
	return undo;
}
function checkBeforeUndo(j: Journal) {
	const steps = j.inverse.filter((step): step is Step => step !== null);
	if (j.plan.op === "adopt-bundle") for (const step of j.plan.steps) {
		if (step.type === "publish-bundle" && (!step.staged || !matches(evidence(step.to), step.staged)))
			refuse(`The Kit bundle changed since Give to Simul: ${step.to}`, "Keep the disk as it is");
		if (step.type === "link" && (!stat(step.path)?.isSymbolicLink() || fs.readlinkSync(step.path) !== step.target))
			refuse(`The bundle link changed: ${step.path}`, "Keep the disk as it is");
		if (step.type === "hold-original" && step.link !== undefined && !isLink(step.from, step.link))
			refuse(`The bundle link changed: ${step.from}`, "Keep the disk as it is");
	}
	if (j.plan.op === "setup-folder") for (const step of j.plan.steps) {
		if ((step.type === "move" || step.type === "stage-tree") && !matches(evidence(step.to), step.item, step.type === "stage-tree"))
			refuse(`The Shelf changed since setup: ${step.to}`, "Keep the disk as it is");
	}
	for (const step of steps) {
		if (step.type === "move" && j.plan.op === "delete" && !located(step.from, step.to, step.item))
			refuse(`The disk does not match the recorded Trash item at ${step.from}`, "Keep the disk as it is");
		if (step.type === "chez-forget" && evidence(step.source)?.digest !== step.manifest)
			refuse(`The chezmoi source manifest changed: ${step.source}`, "Open source");
		if (step.type === "file" && !step.create && (!step.created || !matches(evidence(step.path), step.created)))
			refuse(`The recorded Trash or metadata entry is gone or changed: ${step.path}`, "Keep the disk as it is");
		if (step.type === "rmdir" && j.plan.op === "new-bundle" && !steps.some(other => other.type === "rmdir" && other.path !== step.path && under(other.path, step.path))) {
			if (!matches(evidence(step.path), step.created)) refuse(`The new bundle is not empty or changed: ${step.path}`, "Keep the disk as it is");
		}
	}
}
function deploymentRollback(j: Journal) {
	if (j.intent === undefined) return undefined;
	const step = j.plan.steps[j.intent], edit = j.inverse[j.cursor - 1];
	if (step.type !== "deploy" || !step.expected || edit?.type !== "patch" || edit.path !== step.source) return undefined;
	if (!stat(step.source)?.isFile() || hash(readBytes(step.source)) !== step.expected) return undefined;
	if (stat(step.target)?.isFile() && hash(readBytes(step.target)) === step.expected) return undefined;
	return { ...edit, deploy: undefined, restoreDigest: step.expected };
}

function readArgument(file: string | undefined) {
	if (file === undefined) throw new Error("Give the request JSON file, or - for stdin");
	const info = file === "-" ? fs.fstatSync(0) : fs.statSync(file);
	if (info.size > 1024 * 1024) refuse("The Kit request is too large");
	const input = fs.readFileSync(file === "-" ? 0 : file, "utf8");
	if (input.length > 1024 * 1024) refuse("The Kit request is too large");
	const raw: unknown = JSON.parse(input);
	if (!isMap(raw)) refuse("Expected a Kit request object");
	return raw;
}
function print(result: unknown) { console.log(JSON.stringify(result)); }

export function kitWriteCli<T extends Scan>(args: string[], scanKit: (options?: ScanOptions) => T, project: ProjectKit<T>, requestToken?: string): number {
	const [command, ...flags] = args;
	let active: string | undefined;
	let operation: Journal | undefined;
	try {
		if (command === "--version") { print({ version: KIT_PROTOCOL }); return 0; }
		const rest = flags.filter(flag => flag !== "--json" && flag !== "--yes" && flag !== "--view");
		const [arg, choice] = rest, yes = flags.includes("--yes");
		if (command === "regex") {
			const { condition, text, validate } = readArgument(arg);
			const patterns = Array.isArray(condition) ? condition : [condition];
			if (validate === true) {
				const invalid: number[] = [], filters: number[] = [];
				for (const [index, pattern] of patterns.entries()) {
					try {
						if (typeof pattern !== "string") invalid.push(index + 1);
						else if (isRulePathFilter(pattern)) filters.push(index + 1);
						else if (pattern) ruleRegex(pattern);
					} catch { invalid.push(index + 1); }
				}
				print({ version: KIT_PROTOCOL, invalid, filters });
				return 0;
			}
			if (typeof text !== "string") refuse("Give the text to check");
			const compiled = patterns.map(pattern => {
				if (typeof pattern !== "string") refuse("Give a regular expression");
				return isRulePathFilter(pattern) ? null : ruleRegex(pattern);
			});
			print({ version: KIT_PROTOCOL, match: compiled.some(regex => regex?.test(text)), pathFilters: compiled.some(regex => regex === null) });
			return 0;
		}
		if (command === "fields") {
			const { path: file, name, kind } = readArgument(arg);
			const item = scanKit({ chezmoi: false }).items.find(item => item.path === file && item.name === name && item.kind === kind);
			if (!item) refuse("Kit cannot find this item");
			const keys = editableFields(item.kind);
			if (!keys.length) refuse("Open this item in an editor");
			const mcp = item.kind === "mcp", data = document(readText(item.path), mcp ? "mcp" : "markdown").data;
			const fields = keys.map(key => ({ key, ...get(data, mcp ? ["mcpServers", item.name, key] : [key]),
				display: key === "name" ? item.name : undefined }));
			if (mcp) fields.unshift({ key: "name", present: false, value: undefined, display: item.name });
			print({ version: KIT_PROTOCOL, fields });
			return 0;
		}
		if (!command || command === "--help") {
			print({ version: KIT_PROTOCOL,
				usage: ["plan REQUEST.json|-", "apply PLAN_ID EFFECT_HASH --yes", "undo PLAN_ID --yes", "recover PLAN_ID [finish|put-back|keep] --yes",
					"done PLAN_ID --yes", "init --existing PATH", "rule-support", "consent prepare", "consent grant REQUEST.json|- --yes",
					"consent revoke PATH --yes", "consent undo RECEIPT --yes", "recover PLAN_ID --status"],
				requests: {
					"move|file-in|replace": ["path", "destination", "name (for a file with multiple items)"],
					"remove|delete": ["path", "name (for a file with multiple items)"],
					"edit|rename": ["path", "name (current item)", "fields (new values)"],
					"deny|lift": ["path", "name (for a file with multiple items)", "list (optional for one sphere)", "spheres"],
					"other-list": ["path", "name (for a file with multiple items)", "list", "action (add or remove; optional)", "spheres"],
					"new-list": ["path", "name (for a file with multiple items)", "list", "restricted (optional)", "spheres"],
					"setup-folder": ["destination (absolute path; optional)"],
					"adopt-bundle": ["path", "name (for a path bundle; optional)", "alsoUse (optional)"],
					"init-existing": ["destination (absolute path)"],
					"new-bundle": ["name (in the Kit folder) or destination (absolute path)", "spheres"],
				},
				consent: { plain: ["target", "config (optional trusted chezmoi read check)"],
					chezmoi: ["target", "source", "exact (required for policy)", "config: binary, source, destination, config, state, cache"],
					stow: ["target", "source", "exact (required for policy)", "config: binary, directory, target, package"],
					git: ["target", "source", "exact (required for policy)"] },
			});
			return 0;
		}
		const profile = ompProfile(), ctx = localState(profile);
		if (command === "rule-support") {
			if (rest.length) refuse("Use kit rule-support");
			const home = os.homedir(), support = ruleProfileSupport(home, profile);
			const { warnings } = selectRulePolicy(readSpheresFile(ctx.policy, home), home, () => support);
			print({ version: KIT_PROTOCOL, ...support, policyWarnings: warnings });
			return support.supported ? 0 : 1;
		}
		const run = (fd: number) => {
			const savePlan = (plan: Plan, request: Request, createdAt?: number, reservation?: string) => {
				const journal: Journal = { version: 1, host: ctx.host, plan, effect: hash(JSON.stringify(plan)), createdAt, reservation,
					phase: "planned", cursor: 0, inverse: [], request };
				save(journalPath(ctx, plan.id), journal);
				return journal;
			};
			const record = (request: Request) => {
				const id = randomUUID(), createdAt = Date.now();
				const scan = scanKit({ chezmoi: false });
				let plan;
				try { plan = buildPlan(ctx, request, scan, scanKit, project, id, createdAt); }
				catch (error) {
					if (!(error instanceof ConsentRequired)) throw error;
					const roots = scan.bundles.filter(bundle => under(error.file, bundle.path) && stat(bundle.path)?.isDirectory());
					roots.sort((a, b) => b.path.length - a.path.length);
					const folder = roots[0]?.path ?? path.dirname(error.file);
					throw new ConsentRequired(error.file, stat(folder)?.isDirectory() ? folder : undefined);
				}
				return savePlan(plan, request, createdAt);
			};
			if (command === "consent") {
				if (arg === "prepare" && choice === undefined) return { version: KIT_PROTOCOL, operation: randomUUID() };
				if (!yes || !["grant", "revoke", "undo"].includes(arg)) refuse("Confirm consent grant|revoke|undo with --yes");
				if (arg === "undo") return { version: KIT_PROTOCOL, ...undoConsent(ctx, choice, save) };
				return { version: KIT_PROTOCOL, ...changeConsent(ctx, arg === "grant" ? readArgument(choice) : { target: choice }, arg === "revoke", save) };
			}
			if (command === "plan") {
				const raw = readArgument(arg);
				if (raw.alsoUse !== undefined && typeof raw.alsoUse !== "boolean") refuse("Also use must be on or off");
				if (typeof raw.op !== "string" || [raw.fields, raw.expected, raw.expectedPresent].some(value => value !== undefined && !isMap(value)) ||
					[raw.projects, raw.spheres].some(value => value !== undefined && (!Array.isArray(value) || value.some(v => typeof v !== "string")))) refuse("Invalid Kit plan request");
				if (raw.items !== undefined && (!Array.isArray(raw.items) || raw.items.length < 2 || raw.items.length > 24 ||
					!["move", "remove", "file-in", "delete"].includes(raw.op) ||
					raw.items.some(item => !isMap(item) || typeof item.path !== "string" || typeof item.name !== "string" || typeof item.kind !== "string")))
					refuse("Pick two to twenty-four items for a batch move, filing, removal or deletion");
				return show(record(raw as Request));
			}
			if (command === "init" && arg === "--existing" && choice && rest.length === 2) {
				const j = record({ op: "init-existing", destination: choice });
				operation = j;
				active = j.plan.id;
				return execute(ctx, j, fd);
			}
			if (!["apply", "undo", "recover", "done"].includes(command) || !arg || rest.length > (command === "undo" || command === "done" ? 1 : 2)) refuse("Use kit plan, apply, undo or recover; see kit --help");
			const j = load(ctx, arg);
			operation = j;
			active = arg;
			if (requestToken) {
				if (j.plan.op !== "adopt-bundle" || j.parent) refuse("The request does not name an adoption");
				if (j.adoptionRefusals && Object.hasOwn(j.adoptionRefusals, requestToken)) refuse(j.adoptionRefusals[requestToken].why);
			}
			if (command === "recover" && !yes) {
				const actions = j.undo && (j.phase === "pending" || j.phase === "done") ? ["finish Undo"] : j.phase === "pending" ? ["finish", "keep"] : [];
				if (j.phase === "done" && j.plan.steps.some(step => step.type === "drop-copy" && exists(path.join(step.stage, "discard")))) actions.push("finish");
				if (j.phase === "pending" && !j.undo && (folderOperation(j) || j.intent === undefined || j.plan.steps[j.intent].type === "stow-check" || deploymentRollback(j)))
					actions.push("put-back");
				return { ...show(j), actions };
			}
			if (!yes) refuse(`Review operation ${arg}, then confirm with --yes`);
			if (command === "done") {
				if (j.phase !== "done" || j.undo || j.parent) refuse(`Operation ${arg} is not ready for Done`);
				if (j.plan.op === "adopt-bundle" && !j.closed) refuse("Check reach before closing this adoption", "Check reach");
				j.closed = true;
				save(journalPath(ctx, arg), j);
				return show(j);
			}
			if (command === "apply") {
				if (!j.effect || choice !== j.effect) refuse("Approve the plan ID and effect hash shown by kit plan");
				if (j.phase === "done" || j.phase === "undone") return show(j);
				if (j.phase === "planned" && hash(JSON.stringify(j.plan)) !== j.effect) throw new ChangedDraft();
				if (j.phase !== "planned") refuse(`Operation ${arg} is ${j.phase}; use kit recover`);
				return execute(ctx, j, fd, () => {
					if (!j.request) throw new ChangedDraft();
					let fresh;
					const reservation = j.reservation ?? j.plan.id;
					try { fresh = buildPlan(ctx, j.request, scanKit({ chezmoi: false }), scanKit, project, reservation, j.createdAt); }
					catch (error) {
						if (!(error instanceof KitRefusal)) throw error;
						throw new ChangedDraft(undefined, error.message);
					}
					fresh.id = j.plan.id;
					if (hash(JSON.stringify(fresh)) !== j.effect) {
						fresh.id = randomUUID();
						throw new ChangedDraft(savePlan(fresh, j.request, j.createdAt, reservation));
					}
				});
			}
			if (command === "undo") {
				if (j.phase === "undone") return show(j);
				if (j.phase !== "done" || j.parent || j.closed) refuse(`Operation ${arg} is not ready for Undo`);
				if (j.undo) {
					const previous = load(ctx, j.undo);
					active = j.undo;
					if (previous.phase === "pending") refuse(`Undo has an unfinished operation: ${j.undo}`, "Recover Undo");
					if (previous.phase === "done") return recoverDone(ctx, previous);
					if (previous.phase === "planned") return execute(ctx, previous, fd);
				}
				const source = shelfUndo(ctx, j);
				checkBeforeUndo(source);
				const undo = inverse(ctx, source);
				save(journalPath(ctx, undo.plan.id), undo);
				j.undo = undo.plan.id;
				save(journalPath(ctx, j.plan.id), j);
				active = undo.plan.id;
				return execute(ctx, undo, fd);
			}
			if (![undefined, "finish", "put-back", "keep"].includes(choice)) refuse("Use recover ID finish|put-back|keep --yes");
			if (j.undo && (j.phase === "pending" || j.phase === "done")) {
				const rollback = load(ctx, j.undo);
				active = rollback.plan.id;
				if (rollback.phase === "planned" || rollback.phase === "pending") return execute(ctx, rollback, fd);
				if (rollback.phase === "done") return recoverDone(ctx, rollback);
				refuse(`Recovery already stopped in ${rollback.plan.id}`, "Keep the disk as it is", "Open in editor");
			}
			if (j.phase === "done") return recoverDone(ctx, j);
			if (j.phase !== "pending") return show(j);
			if (choice === "keep") { j.phase = "kept"; save(journalPath(ctx, arg), j); return show(j); }
			if (choice === "put-back") {
				if (folderOperation(j)) rewindFolderIntent(ctx, j, fd);
				if (j.intent !== undefined && j.plan.steps[j.intent].type !== "stow-check") {
					const restore = deploymentRollback(j);
					if (!restore) refuse("The current step has an unconfirmed effect; finish it before putting back the completed steps", "Finish", "Keep the disk as it is");
					j.inverse[j.cursor - 1] = restore;
				}
				if (j.plan.steps.slice(0, j.cursor).some((step, i) => step.type === "copy" || step.type === "publish" ? j.plan.steps[i + (step.type === "copy" ? 2 : 1)]?.type !== "retire" || j.cursor <= i + (step.type === "copy" ? 2 : 1) : false))
					refuse("Finish the cross-volume move before putting it back", "Finish", "Keep the disk as it is");
				const undo = inverse(ctx, j);
				save(journalPath(ctx, undo.plan.id), undo);
				j.undo = undo.plan.id;
				save(journalPath(ctx, j.plan.id), j);
				active = undo.plan.id;
				return execute(ctx, undo, fd);
			}
			return execute(ctx, j, fd);
		};
		const result = withJournal(ctx, fd => {
			try { return run(fd); }
			catch (error) {
				if (requestToken && operation?.plan.op === "adopt-bundle" && !(error instanceof JournalBusy)) {
					const undo = command === "undo" || command === "recover" && (choice === "put-back" || operation.undo);
					recordAdoptionRefusal(ctx, operation.plan.id, requestToken, undo ? "undo" : "done", error instanceof Error ? error.message : String(error));
				}
				throw error;
			}
		});
		print(flags.includes("--view") ? viewResult(result) : result);
		if (command === "init" && !flags.includes("--json") && process.stdin.isTTY && operation?.plan.kitFolder?.consent) {
			const target = operation.plan.kitFolder.path;
			fs.writeSync(2, `Allow Kit on this host to change files in ${target}? [y/N] `);
			const answer = Buffer.alloc(16);
			const count = fs.readSync(0, answer, 0, answer.length, null);
			if (/^y(?:es)?$/i.test(answer.toString("utf8", 0, count).trim())) {
				const next = localState(profile);
				print(withJournal(next, () => changeConsent(next, { kind: "plain", target }, false, save)));
			}
		}
		return 0;
	} catch (error) {
		print({ version: KIT_PROTOCOL, id: active ?? null, refused: error instanceof Error ? error.message : String(error),
			retryable: error instanceof JournalBusy || undefined,
			openUndo: error instanceof OpenFolderUndo ? error.entry : undefined,
			actions: error instanceof KitRefusal ? error.actions : [], manualEdit: error instanceof CopyListEdit ? error.manualEdit : undefined,
			phase: operation?.phase, consentTarget: error instanceof ConsentRequired ? error.folder : undefined,
			draft: error instanceof ChangedDraft && error.replacement ? flags.includes("--view") ? viewResult(show(error.replacement)) : show(error.replacement) : undefined });
		return 1;
	}
}
