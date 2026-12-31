import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { ompProfile } from "../../move/common";
import { Refused, withLock } from "../../write";
import { linkTarget, normalize } from "../../paths";
import { canonicalPath } from "../../anchors";
import { isMap, kitFolderOf, kitItemName, parseSpheresFile, readSpheresFile, type Raw } from "../../spheres-file";
import { ClaimedSphereName, MissingTemplate } from "../../based-on";
import { checkpoint, entries, JournalBusy, JournalMissing, journalPath, load, recordAdoptionRefusal, save, withJournal, withPolicyLease, type Journal } from "../journal";
import { CopyListEdit, holdsProjectDenies, requireProjectDenySupport, requireRuleSupport } from "../deny";
import { readActivePolicy, ruleProfileSupport, selectRulePolicy } from "../deny-policy";
import { authorize, changeConsent, ConsentRequired, localState, undoConsent, type LocalState, type Owner } from "../owners/index";
import { applyArgs, addArgs, forgetArgs } from "../owners/chezmoi";
import { checkStowLinks, stowArgs } from "../owners/stow";
import { cleanLinkStage, equal, evidence, exists, FieldRefusal, hash, KitRefusal, matches, plainPath, readBytes, readText, real, refuse, renameNew, publishText, sameNode, stat, sync, under } from "./disk";
import { buildPlan, checkExtraOwners, checkNewProject, ClaimedProjectsFolder, compareSetup, consentFolder, CopyPolicyEdit, folderOwnerChecks, trash, type ProjectKit, type Request, type Scan, type ScanOptions } from "./plan";
import { folderReferences } from "./folders";
import { checkHeldFolders, checkReturnedFolder, checkedPatch, cleanHeldFolders, clearWriteScratch, completedMove, completedPatch, deploymentBytes, folderStillHeld, located, runStep, stepPaths, StepBuilder, type Plan, type Step } from "./steps";
import { checkRuleEdit, document, editableFields, get, isRulePathFilter, parseKitJson, ruleRegex } from "./fields";
import { isLink, sameInode } from "./folder-steps";
import { checkHostOwners, ChezmoiOwnerRefusal, type HostOwnerCheck } from "../scan-owners";
import { blockedUndos, ChangedSince, describe, laterChange, loadStamp, pendingRecovery, proveSteps, rebaseListUndo, recentChanges, RestoreGone, reverseRefusal } from "./history";
import { disposalProof, disposeEntries, originalManifest } from "./disposal";
import { checkSourcePlan, requireSourceUndo, settleSource, sourceCommand, SourceReview, undoGone } from "../source-cli";
import { checkSkillInstaller } from "../source-import";
import { SOURCE_RECORD } from "../../source-generation";
import { checkSecretPlan, SECRET_READS, secretDraft, secretRead } from "../secrets";
import { checkSecretUndo, clearSecretScratch, PlaintextSecret, rewindSecretStep, SecretRefusal, type SecretStep } from "../secret-steps";
import { captureApply, commitApply, gitCommand, gitView, GitRefusal, policyStep, recordAfter } from "../kit-git";
import { ClaimInSource, KitManagedElsewhere, managedOn, refuseElsewhere } from "../kit-owner";

export const KIT_PROTOCOL = 1;

function viewResult(result: unknown): unknown {
	if (!isMap(result)) return result;
	const compact = (part: unknown) => isMap(part) && Array.isArray(part.projects) ? {
		projects: part.projects.map(({ cells: _cells, ...totals }) => totals),
	} : undefined;
	return { ...result, before: compact(result.before), after: compact(result.after) };
}

function show(journal: Journal) {
	const { id, op, steps, before, after, warnings, reach, selection, destination, changes, proposal, kitFolder } = journal.plan;
	return { version: KIT_PROTOCOL, id, op, effect: journal.effect, phase: journal.phase, before, after, warnings, reach, selection, destination, changes, proposal, kitFolder, undo: journal.undo ?? null, parent: journal.parent,
		source: journal.plan.source, secret: journal.plan.secret, git: gitView(journal.git),
		lostReach: journal.plan.lostReach, shadowing: journal.plan.shadowing, loses: journal.plan.loses, surprises: journal.plan.surprises, restore: journal.plan.restore,
		renamed: journal.plan.renamed,
		keptFolders: journal.keptFolders?.length ? journal.keptFolders : undefined,
		closed: journal.closed, remaining: journal.reachProgress?.remaining, kept: journal.retained?.map(notice => notice.path), retained: journal.retained,
		steps: steps.map((step, index) => ({ type: step.type, paths: stepPaths(step), state: index < journal.cursor ? "done" : index === journal.intent ? "intent" : "pending",
			...(step.type === "link" && { target: step.original ? step.target : path.resolve(path.dirname(step.path), step.target) }),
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
/**
 * Whether this write meets project denies that an older extension would skip: the live file has one, or a step
 * still to run can write a deny (a project bundle field alone cannot). This also
 * covers a journal from an earlier version, which has no `projectDeny` record.
 */
function meetsProjectDenies(ctx: LocalState, journal: Journal) {
	if (holdsProjectDenies(readSpheresFile(ctx.policy, os.homedir()))) return true;
	for (const step of journal.plan.steps.slice(journal.cursor)) {
		if (step.type === "patch" && step.format === "policy" && step.edits.some(edit =>
			edit.keys[0] === "projects" && edit.keys[2] !== "bundles" && edit.after.present)) return true;
		// A deployment of the spheres file from its source (chezmoi): the source text is what lands.
		if (step.type === "deploy" && real(step.target) === real(ctx.policy) && exists(step.source)
			&& holdsProjectDenies(parseSpheresFile(readText(step.source), os.homedir()))) return true;
		if ((step.type !== "file" && step.type !== "link") || step.path !== ctx.policy) continue;
		const linked = step.type === "link" ? path.resolve(path.dirname(step.path), step.target) : undefined;
		const source = step.type === "file" ? step.text : linked && exists(linked) ? readText(linked) : null;
		if (source !== null && holdsProjectDenies(parseSpheresFile(source, os.homedir()))) return true;
	}
	return false;
}

/** The spheres file that a write of these steps locks: the link's target, and the link itself (`entry`) while a step
 * creates or removes it. */
function policyTargets(ctx: LocalState, steps: readonly Step[]) {
	const change = steps.find(step => (step.type === "file" || step.type === "link") && step.path === ctx.policy);
	const previous = linkTarget(ctx.policy), next = change?.type === "link" && path.resolve(path.dirname(ctx.policy), change.target);
	const target = next ? linkTarget(next) : previous;
	const entry = change?.type === "link" ? path.join(linkTarget(path.dirname(ctx.policy)), path.basename(ctx.policy)) : target;
	return { change, previous, next, target, entry };
}

function checked(ctx: LocalState, journal: Journal, fn: (policyFd?: number, verify?: () => void) => void, configParents = false) {
	const foldersOnly = (journal.plan.op === "restore-new-sphere-folders" &&
		journal.plan.steps.every((step, index) => index < journal.cursor || step.type === "return-folder")) ||
		(journal.plan.op === "undo-new-sphere" &&
			(journal.cursor >= journal.plan.steps.length || journal.plan.steps.every(step => step.type === "hold-folders")));
	const check = () => {
		const paths = new Set<string>(), through = new Set<string>();
		const checkHost: HostOwnerCheck | false = folderOwnerChecks(journal.plan.op) ? false : (files, behind = []) => {
			for (const file of files) paths.add(file);
			for (const file of behind) through.add(file);
		};
		const remaining = journal.plan.steps.slice(journal.cursor);
		const effects = journal.cursor ? remaining.flatMap(stepPaths) : undefined;
		for (const entry of journal.plan.access) {
			if (foldersOnly && entry.use === "policy") continue;
			// A completed move is not a write target when Finish resumes the next one.
			const needed = !effects || effects.some(file => [entry.path, entry.owner.physical].some(
				target => under(file, target) || under(target, file)));
			// A receipt releases the old source name. Its new occupant has no part
			// in this operation unless a later step still needs that path.
			if (!needed && entry.use === "item" && journal.plan.steps.some((step, i) => i < journal.cursor &&
				(step.type === "move" || step.type === "retire") && under(entry.owner.physical, step.from))) continue;
			// Compare other completed entries without repeating their host check.
			let current: Owner;
			try { current = authorize(ctx, entry.path, entry.use, checkHost && (needed ? checkHost : () => {}), entry.use === "policy" && ownerOnly(journal)); }
			catch (error) {
				// The folder the plan had consent for: Allow can grant it again.
				if (!(error instanceof ConsentRequired) || error.folders.length) throw error;
				const base = entry.owner.base;
				throw new ConsentRequired(error.file, stat(base)?.isDirectory() && under(entry.path, base) ? base : undefined);
			}
			const sameChez = current.kind === "chezmoi" && entry.owner.kind === "chezmoi" && equal(current.enrollment, entry.owner.enrollment);
			if (!sameChez && !equal(current, entry.owner)) refuse(`Ownership changed for ${entry.path}`, "Make a new plan", "Open source");
		}
		if (checkHost) {
			checkExtraOwners(checkHost, ctx, journal.plan.op, journal.plan.access, remaining);
			const entriesOnly = journal.plan.op === "remove-link" || journal.plan.op === "undo-remove-link";
			checkHostOwners(os.homedir(), [...paths], [...through], entriesOnly);
		}
	};
	// Another host can claim the Kit while this run waits for its lock: the spheres file as it is now says who writes.
	const owned = () => {
		if (ownerOnly(journal) || managedOn(readSpheresFile(ctx.policy, os.homedir()), os.homedir()) === undefined) return;
		if (journal.plan.op.replace(/^undo-/, "") === "init-existing") checkHostLocal(ctx, journal);
		else refuseElsewhere(readSpheresFile(ctx.policy, os.homedir()), os.homedir());
	};
	check();
	if (configParents) { owned(); fn(); return; }
	const policy = journal.plan.access.find(access => access.use === "policy");
	const change = journal.plan.steps.find(step => (step.type === "file" || step.type === "link") && step.path === ctx.policy);
	// Every write of a spheres file's Kit takes its lock, so the owner it names cannot change under the write.
	if (!policy && !journal.request && !journal.plan.source && !change && !foldersOnly && !fs.existsSync(ctx.policy)) { owned(); fn(); return; }
	const { previous, next, target, entry } = policyTargets(ctx, journal.plan.steps);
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
			// The draft's own check, and the live file: a journal from an earlier version, or a policy that changed
			// since the draft, can hold project denies that an older extension would skip.
			if (journal.plan.projectDeny?.forward || (policy || change) && meetsProjectDenies(ctx, journal)) requireProjectDenySupport(os.homedir(), ompProfile());
		};
		owned();
		verify();
		fn(policyFd, verify);
	}), journal.request?.newProject && journal.phase === "planned" ? { timeoutMs: 100 } : undefined);
	// Creation and removal switch which lock ordinary writers select. Hold both names during the switch.
	if (entry !== target) withLock(`${entry}.lock`, write);
	else write();
}

function tempFor(j: Journal, step: Step, index: number, journal?: string) {
	const name = `.kit-write-${j.plan.id}-${index}`;
	if (step.type === "link" && step.original) {
		if (!journal) refuse("An item link needs a private journal");
		return path.join(step.localStage ? path.join(path.dirname(step.path), ".kit-link-stage") : journal, name);
	}
	return path.join(path.dirname(stepPaths(step).at(-1)!), name);
}

function removeEmpty(dir: string) {
	if (stat(dir)?.isDirectory() && !fs.readdirSync(dir).length) { fs.rmdirSync(dir); sync(path.dirname(dir)); }
}

function clearLeftoverWrite(temp: string, step: Extract<Step, { type: "patch" | "file" | "source-marker" }>) {
	if (exists(temp)) checkHostOwners(os.homedir(), [temp]);
	clearWriteScratch(temp, step);
}

/** Put back replaces the Undo steps. Its interrupted policy write can still own a scratch file.
 * Once the folder is back, an owner refusal or a changed scratch file must not strand either journal. */
function clearReturnScratch(j: Journal) {
	const previous = j.returnFrom;
	if (previous?.intent === undefined) return;
	const step = previous.steps[previous.intent];
	if (step.type !== "patch") return;
	const temp = tempFor(j, step, previous.intent);
	if (j.retained?.some(notice => notice.path === temp)) return temp;
	try { clearLeftoverWrite(temp, step); }
	catch { return temp; }
}

/** Remove the original that a move across volumes kept. The journal names each entry before the removal starts, so a
 * death inside it can finish, and nothing that it does not name goes. False: what is there is not what Kit kept. */
function dropOriginal(j: Journal, step: Extract<Step, { type: "retire" }>, persist: () => void) {
	if (!exists(step.tomb)) return true;
	if (!step.disposalEntries) {
		const entries = originalManifest(step.tomb, step.item);
		if (!entries) return false;
		step.disposalEntries = entries;
		persist();
	}
	const changed = {};
	try {
		disposeEntries(step.disposalEntries, step.tomb, i => path.join(step.tomb, `.kit-${j.plan.id}-${i}`),
			() => { throw changed; }, () => {}, name => checkpoint(`dropped:${name}`));
	} catch (error) { if (error !== changed) throw error; return false; }
	return true;
}

function cleanup(ctx: LocalState, j: Journal, persist: () => void) {
	// Done recovery can resume here after every step already has a receipt.
	// Check the actual cleanup targets, not the paths of completed moves.
	const removals = new Set<string>();
	for (const step of j.plan.steps) {
		if (step.type === "hold-folders") removals.add(step.to);
		if (step.type === "retire") { removals.add(step.tomb); removals.add(step.stage); }
		if (step.type === "drop-copy" || step.type === "stage-tree" || step.type === "restore-original") removals.add(step.stage);
	}
	checkHostOwners(os.homedir(), [...removals].filter(exists));
	let keptFolders: string[] | undefined;
	const kept: string[] = [];
	const leftover = clearReturnScratch(j);
	if (leftover) {
		kept.push(leftover);
		if (!j.retained?.some(notice => notice.path === leftover)) {
			retain(j, leftover, `Kit kept a hidden file: ${leftover}`);
			persist();
		}
	}
	for (const step of j.plan.steps) {
		if (step.type === "hold-folders") {
			keptFolders ??= [];
			if (exists(step.to) && (holdReferenceConflict(ctx, j, step) || !cleanHeldFolders(step))) keptFolders.push(step.to);
			continue;
		}
		if (step.type !== "retire") continue;
		if (!dropOriginal(j, step, persist)) kept.push(step.tomb);
		removeEmpty(step.stage);
	}
	if (keptFolders && !equal(keptFolders, j.keptFolders)) {
		j.keptFolders = keptFolders;
		persist();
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

function checkFolderOwners(ctx: LocalState, op: string, steps: readonly Step[]) {
	checkExtraOwners(files => checkHostOwners(os.homedir(), files), ctx, op, [], steps);
}

function protectLegacyRulePatch(plan: Plan, step: Step): Step {
	if (step.type !== "patch" || step.format !== "markdown" || !plan.selection?.some(item => item.kind === "rule" &&
		(item.path === step.path || item.path === step.deploy?.target || plan.access.some(entry => entry.path === item.path && entry.owner.physical === step.path))))
		return step;
	// Old drafts and their inverse steps used the same format for rules and skills.
	checkRuleEdit(step.exact?.text ?? "", step.edits);
	if (step.reverseText) checkRuleEdit(step.reverseText.text);
	return { ...step, format: "rule" };
}

function execute(ctx: LocalState, j: Journal, fd: number, recheck?: () => void) {
	const file = journalPath(ctx, j.plan.id), persist = () => save(file, j);
	let kept: string[] = [];
	const steps = j.plan.steps;
	// A change takes each item where its plan saw it. Recover and Undo also find one renamed beside its place.
	const forward = !j.parent && j.phase === "planned";
	const recordReceipt = (resumed: boolean) => {
		const i = j.cursor++;
		delete j.intent;
		// The after-image belongs in the last receipt. A resumed step cannot prove that image.
		if (j.cursor === steps.length && !resumed) recordAfter(ctx, j);
		persist();
		checkpoint(`receipt:${i}`);
	};
	// Under the journal lock, settle an interrupted move before checked() can
	// follow a replacement at its old name. An unproven move still needs its owner.
	if (j.phase === "pending" && j.intent === j.cursor) {
		const receipt = completedMove(steps[j.cursor]);
		if (receipt) {
			j.inverse[j.cursor] = receipt;
			recordReceipt(true);
		}
	}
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
		const undoCreate = j.plan.op === "undo-new-sphere" && j.cursor < j.plan.steps.length;
		const holdsFolders = undoCreate && j.plan.steps.some(step => step.type === "hold-folders");
		if (holdsFolders) checkCreatedFolders(ctx, j);
		if (j.plan.op === "restore-new-sphere-folders") {
			for (const step of j.plan.steps.slice(j.cursor)) if (step.type === "return-folder") checkReturnedFolder(step);
			const patch = j.plan.steps[0];
			if (patch?.type === "patch" && !patchHasPublished(j, patch, 0)) checkedPatch(patch, j.intent === 0);
		}
		if (j.plan.source && j.phase === "planned" && j.parent) requireSourceUndo(load(ctx, j.parent));
		if (j.phase === "planned") {
			recheck?.();
			// With no folder to protect, register the rollback before checking its choices. Keep can then close
			// both journals if a new reference prevents Put back. Save the choices before the pending checkpoint.
			if (undoCreate && !holdsFolders) checkCreatedFolders(ctx, j);
		}
		// Every step of a change is checked before its first write: one that no longer fits the disk refuses it whole.
		if (forward && j.phase === "planned") proveSteps(j.plan.steps, true, false, () => {
			const { target, entry } = policyTargets(ctx, j.plan.steps);
			return new Set([`${target}.lock`, `${entry}.lock`]);
		}, true);
		const fds = policyFd === undefined ? [fd] : [fd, policyFd];
		const folderWrite = folderOwnerChecks(j.plan.op);
		if (folderWrite) checkFolderOwners(ctx, j.plan.op, j.plan.steps.slice(j.cursor));
		if (j.plan.op === "adopt-bundle" || j.plan.op === "undo-adopt-bundle") {
			const index = steps.findIndex((step, i) => i >= j.cursor && step.type === "patch" && step.format === "policy");
			const policy = steps[index];
			if (policy?.type === "patch") checkedPatch(policy, j.intent === index);
		}
		const adoption = j.plan.steps.find(step => step.type === "check-staged");
		if (j.phase === "planned") for (const step of j.plan.steps) {
			if (step.type === "stow-check") checkStowLinks(step.config, step.links, fds, false);
		}
		if (j.phase === "planned") {
			captureApply(ctx, j);
			j.phase = "pending";
			persist();
		}
		checkpoint("pending");
		let checkSetup = j.plan.op === "undo-setup-folder" && !configParents;
		while (j.cursor < end) {
			const i = j.cursor, step = protectLegacyRulePatch(j.plan, steps[i]), resumed = j.intent === i;
			// Put back can start before the policy intent, or resume after the inverse policy receipt.
			// Check the live file under its lock before moving the Shelf or removing any Kit folder.
			if (checkSetup && step.type !== "patch" && step.type !== "deploy" && step.type !== "file") {
				const home = os.homedir(), policy = readSpheresFile(ctx.policy, home);
				if (policy.present ? kitFolderOf(policy, home) : policy.reason !== "no file")
					refuse(`Cannot confirm that the spheres file no longer uses the Kit folder: ${ctx.policy}`, "Keep the disk as it is", "Open in editor");
				checkSetup = false;
			}
			if (!forward && unwrittenStart(j)) refuse("The start that chose these bundles ended before Kit wrote them", "Put back");
			j.intent = i;
			persist();
			if (step.type === "check-staged") verify?.();
			if (step.type === "publish-bundle" && adoption) {
				verify?.();
				checkFolderOwners(ctx, j.plan.op, j.plan.steps.slice(j.cursor));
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
			// Remove source proves its files once, before its first write: a later edit must not strand it with the
			// spheres detached and the source kept (it moves no file, and Undo puts back both writes). The other
			// source writes prove again before their marker.
			const sourceMarker = j.plan.source && path.join(j.plan.source.bundle, SOURCE_RECORD);
			const proveHere = j.plan.op === "source-remove"
				? i === steps.findIndex(other => other.type !== "source-proof" && other.type !== "mkdir") && !(step.type === "patch" && patchHasPublished(j, step, i))
				: sourceMarker && "path" in step && step.path === sourceMarker && (step.type === "patch" && step.format === "json" && !patchHasPublished(j, step, i) ||
					step.type === "source-marker" && step.create && (!step.created || !sameInode(step.path, step.created)));
			if (proveHere) for (const proof of steps) if (proof.type === "source-proof") runStep(proof, false, "", fds, () => {}, () => {});
			checkpoint(`intent:${i}`);
			j.inverse[i] = policyStep(ctx, j, step, () => runStep(step, resumed, tempFor(j, step, i, ctx.dir), fds, next => {
				j.plan.steps[i] = next;
				persist();
				const scratch = (next.type === "file" || next.type === "source-marker") && !next.created
					|| next.type === "patch" && !next.staged && !next.removing || next.type === "link" && !next.staged;
				const point = next.type === "patch" && next.discarding ? "scratch-discarding" : scratch ? "scratch" : "prepared";
				checkpoint(`${point}:${i}`);
			}, point => checkpoint(`${point ?? "staged"}:${i}`), j.plan.source ? undefined : checkSkillInstaller, !forward));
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
			recordReceipt(resumed);
		}
		verify?.();
		if (end !== steps.length) return;
		// Keep the stage as evidence until the receipt. A crash during cleanup
		// resumes here with the cursor past the link, never by replaying it.
		for (const [index, step] of steps.entries()) if (step.type === "link" && step.scratch)
			cleanLinkStage(tempFor(j, step, index, ctx.dir), step.scratch);
		j.phase = "done";
		j.appliedAt = Date.now();
		// A reverse gesture needs a load stamp, including omp's version. A first start has only explicit Undo.
		if (!j.parent && !j.request?.newProject) j.loads = "";
		persist();
		checkpoint("done");
		kept = cleanup(ctx, j, persist);
	}, configParents);
	if (j.cursor < first) runThrough(first, true);
	if (j.cursor < last || !steps.length) runThrough(last);
	if (j.cursor < steps.length) runThrough(steps.length, true);
	if (j.phase === "pending" && j.cursor === steps.length) runThrough(steps.length, last < steps.length);
	return completed(ctx, j, kept);
}

function finishParent(ctx: LocalState, j: Journal, kept: string[] = []) {
	if (!j.parent) return;
	const parent = load(ctx, j.parent);
	if (j.plan.op === "restore-new-sphere-folders" || j.phase === "kept") {
		if (parent.undo !== j.plan.id) return;
		if (j.plan.op === "restore-new-sphere-folders") delete parent.undo;
		if (j.phase === "kept") {
			parent.phase = "kept";
			parent.keptFolders = j.keptFolders;
		}
		// Keep and Put back can both reply by the change's own ID. Name what the inverse left there too.
		for (const notice of j.retained ?? []) retain(parent, notice.path, notice.message);
	} else {
		parent.phase = "undone";
		parent.undo = j.plan.id;
		if (kept.length && parent.plan.op === "adopt-bundle") parent.retained = kept.map(path => ({ path, message: `Kit kept this file during Undo: ${path}` }));
	}
	save(journalPath(ctx, parent.plan.id), parent);
}

function completed(ctx: LocalState, j: Journal, kept: string[]) {
	settleSource(ctx, j);
	finishParent(ctx, j, kept);
	if (commitApply(ctx, j)) save(journalPath(ctx, j.plan.id), j);
	return { ...show(j), kept };
}

function recoverDone(ctx: LocalState, j: Journal) {
	let kept: string[] = [];
	if (j.returnFrom || j.plan.steps.some(step => ["hold-folders", "retire", "drop-copy", "restore-original", "stage-tree"].includes(step.type)))
		checked(ctx, j, () => { kept = cleanup(ctx, j, () => save(journalPath(ctx, j.plan.id), j)); });
	return completed(ctx, j, kept);
}

function patchHasPublished(j: Journal, step: Extract<Step, { type: "patch" }>, index: number) {
	if (j.cursor > index) return true;
	if (j.intent !== index || step.discarding) return false;
	if (step.remove && (!exists(step.path) || step.removing && !sameInode(step.path, step.removing))) return true;
	if (!step.staged || matches(evidence(tempFor(j, step, index)), step.staged)) return false;
	return !step.reverseText || !exists(step.path) || readText(step.path) !== step.reverseText.text;
}

/** The spheres file as a change reads it: nothing when there is none. */
const policyText = (ctx: LocalState) => exists(ctx.policy) ? readText(real(ctx.policy)) : undefined;

/** A gesture's change writes at once when its plan names nothing beyond the gesture. A project verb also needs omp's
 * check of that folder to show the item turned the way it asked: the page reports the change otherwise. */
function appliesAtOnce(plan: Plan, request: Request) {
	if (plan.surprises?.length !== 0) return false;
	const dir = request.inProjects?.[0];
	// Bundle plans check the folder's bundle paths, not an individual item's on/off state.
	if (dir === undefined || request.op === "attach-bundle" || request.op === "detach-bundle") return true;
	const folder = (file: string) => canonicalPath(normalize(file, os.homedir()) ?? file);
	const wanted = folder(dir);
	return (plan.changes ?? []).some(change => folder(change.project) === wanted && change.items.some(item =>
		item.path === request.path && item.kind === request.kind && item.name === request.name && (item.after === "on") === (request.op === "lift")));
}

/** A move across volumes that has copied but not yet set its original aside. */
const crossVolumeOpen = (j: Journal) => j.plan.steps.slice(0, j.cursor).some((step, i) => {
	if (step.type !== "copy" && step.type !== "publish") return false;
	const retire = i + (step.type === "copy" ? 2 : 1);
	return j.plan.steps[retire]?.type !== "retire" || j.cursor <= retire;
});

const folderOperation = (j: Journal) => !j.plan.op.startsWith("undo-") && folderOwnerChecks(j.plan.op);

function rewindFolderIntent(ctx: LocalState, j: Journal, fd: number) {
	const i = j.intent;
	if (i === undefined) {
		// A crash after a receipt leaves no intent, but the policy locks can
		// still occupy the parent that Put back must remove.
		if (exists(`${ctx.policy}.lock`)) checked(ctx, j, () => {});
		return;
	}
	const step = j.plan.steps[i];
	if (step.type === "deploy" && deploymentRollback(j.plan.steps, j)) return;
	checked(ctx, j, policyFd => {
		const temp = tempFor(j, step, i, ctx.dir);
		let patch: Extract<Step, { type: "patch" }> | undefined;
		if (step.type === "patch") {
			if (j.plan.op !== "setup-folder" || step.format !== "policy") patch = completedPatch(step);
			else if (!step.staged) {
				// Before staging, unrelated editor settings need not match the plan.
				// Still require the original fields: a legacy intent alone cannot prove publication.
				plainPath(temp);
				patch = completedPatch({ ...step, policyGuard: undefined });
			} else if (sameInode(plainPath(temp), step.staged)) {
				// Publication renames this inode. clearWriteScratch verifies its contents below.
				plainPath(step.path);
			} else patch = completedPatch(step);
		}
		const ran = step.type === "mkdir" ? step.created && sameInode(step.path, step.created)
			: step.type === "stage-tree" ? step.staged && sameInode(step.to, step.staged)
			: step.type === "publish-bundle" ? step.staged && sameInode(step.to, step.staged)
			: step.type === "hold-original" || step.type === "move" ? sameInode(step.to, step.item)
			: step.type === "link" ? stat(step.path)?.isSymbolicLink() && fs.readlinkSync(step.path) === step.target
			: step.type === "patch" ? patch !== undefined
			: step.type === "file" ? exists(step.path)
			: step.type === "deploy" ? step.expected !== undefined && stat(step.target)?.isFile() && hash(readBytes(step.target)) === step.expected
			: step.type === "check-staged" ? false
			: refuse("Finish the owner step before putting it back", "Finish");
		if (ran) {
			checkFolderOwners(ctx, j.plan.op, [step]);
			j.inverse[i] = patch ?? runStep(step, true, temp, policyFd === undefined ? [fd] : [fd, policyFd], () => {}, () => {});
			const next = j.plan.steps[i + 1];
			if (patch?.deploy && next?.type === "deploy") next.expected = patch.deploy.before;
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
			if (node?.copy && sameNode(node.item, next.created))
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

/**
 * `init --existing`, its draft, Apply, Undo and Done only link this host to a copied Kit: local links,
 * never the Kit contents, the policy or the owner record. A host that does not manage the Kit may run them.
 */
function linksHost(ctx: LocalState, command: string, id: string | undefined) {
	if (command === "init") return id === "--existing";
	if (!id || !["apply", "undo", "recover", "done"].includes(command)) return false;
	// Reading the journal names this host; a host with no journal has not linked anything yet.
	try { return !!stat(journalPath(ctx, id)) && load(ctx, id).plan.op.replace(/^undo-/, "") === "init-existing"; }
	catch { return false; }
}

/** A claim and its Undo patch only the owner record (`editors.simul.kit_owner`) of the spheres file. */
function ownerOnly(j: Journal) {
	const record = (v: { present: boolean; value?: unknown }) => !v.present || isMap(v.value) && typeof v.value.id === "string" && typeof v.value.name === "string";
	return j.plan.op.replace(/^undo-/, "") === "claim-owner" && j.plan.steps.length > 0 && j.plan.steps.every(step =>
		step.type === "patch" && step.format === "policy" && step.edits.every(edit =>
			equal(edit.keys, ["editors", "simul", "kit_owner"]) && record(edit.before) && record(edit.after)));
}

/** The host that made a claim may finish, put back or undo that journal even while another host manages the Kit. */
function claimJournal(ctx: LocalState, command: string, id: string | undefined) {
	if (!id || !["apply", "undo", "recover", "done"].includes(command)) return false;
	try { return !!stat(journalPath(ctx, id)) && ownerOnly(load(ctx, id)); }
	catch { return false; }
}

/** On a host that does not manage the Kit, a link draft writes only this host's links, never inside the Kit folder. */
function checkHostLocal(ctx: LocalState, j: Journal) {
	const home = os.homedir(), kit = kitFolderOf(readSpheresFile(ctx.policy, home), home)?.path;
	// The alias step names the configured path below its resolved parent.
	const alias = kit && path.join(real(path.dirname(kit)), path.basename(kit));
	const roots = [kit, j.plan.kitFolder?.path].flatMap(root => root ? [root, real(root)] : []);
	const copy = j.plan.kitFolder?.path;
	for (const step of j.plan.steps) {
		const at = "path" in step && typeof step.path === "string" ? step.path : undefined;
		// Making or removing the configured Kit path as this host's alias to a copy elsewhere touches no Kit.
		if (step.type === "link" && alias && at === alias && copy && !under(copy, alias) && !under(alias, copy) && path.resolve(path.dirname(at), step.target) === copy) continue;
		// Setup copies the clone's snapshot as this host's own spheres file, outside the Kit. Its Undo removes only the
		// file that step created: the inverse checks the recorded identity and bytes.
		if (step.type === "file" && at === ctx.policy && (j.plan.op === "init-existing" ? step.create : j.plan.op === "undo-init-existing" && !step.create && step.created) &&
			!roots.some(root => under(at, root) || under(real(path.dirname(at)), root))) continue;
		if (!["link", "mkdir", "rmdir"].includes(step.type) || !at || roots.some(root => under(at, root) || under(real(path.dirname(at)), root)))
			refuse(`This Kit is managed on another host; this host writes only its own links, not ${at ?? step.type}`);
	}
}

/** `adoptions` and `relocations`: the receipts that can need work. Kit reads no other journal. */
interface ReachProof { policy: Raw; bundles: ReadonlySet<string>; adoptions: ReadonlySet<string>; relocations?: ReadonlySet<string>; only?: string; project?: string }

/** A successful reach scan may remove only unchanged originals from completed adoptions. */
export function checkRetained(profile: string, { policy, bundles, adoptions, relocations, only, project }: ReachProof) {
	const closed: string[] = [], notices: { path: string; message: string }[] = [];
	const receipts = only ? [only] : [...adoptions, ...relocations ?? []];
	if (!receipts.length) return { notices, closed };
	const ctx = localState(profile);
	if (!stat(ctx.dir)) return { notices, closed };
	let image: string | undefined;
	try {
		withJournal(ctx, () => {
			// Disposal deletes originals and moves the journal on: only the managing host does it. Checked under
			// the journal lock, because a synced spheres file can hand the Kit to another host at any time.
			if (managedOn(readSpheresFile(ctx.policy, os.homedir()), os.homedir()) !== undefined) return;
			for (const id of receipts) {
				// The caller's snapshot is older than this lock: read each receipt again.
				const j = load(ctx, id);
				if ((j.plan.op !== "adopt-bundle" && !(j.plan.op === "setup-folder" && j.closed && j.plan.shelfRelocation)) || j.phase !== "done" || j.undo) continue;
				if (j.plan.op === "adopt-bundle") {
					if (j.closed) {
						closed.push(j.plan.id);
						if (only) notices.push(...(j.retained ?? []));
						continue;
					}
					if (!j.plan.kitFolder || !bundles.has(j.plan.kitFolder.path)) continue;
					if (j.reachChecked && !only && (!project || j.checkedProject === project)) continue;
				}
				checked(ctx, j, () => {
					const live = readActivePolicy(ctx.policy, os.homedir(), () => profile).policy;
					if (!live.present || JSON.stringify(live.raw) !== (image ??= JSON.stringify(policy)))
						refuse("The spheres file changed. Check what loads again.");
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
						const verb = j.plan.op === "adopt-bundle" ? "Move to Kit" : "Set up Kit folder";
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
	if (j.plan.op === "source-adopt") {
		const restore = reversed.filter(step => step.type === "move" || step.type === "link" && step.create);
		const rest = reversed.filter(step => !restore.includes(step));
		reversed.splice(0, reversed.length, ...restore, ...rest);
	}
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
	const removed = new Set(reversed.flatMap(step => step.type === "rmdir" ? [step.path] : []));
	const id = randomUUID();
	if (j.plan.op === "new-sphere") {
		const folders = reversed.filter(step => step.type === "rmdir");
		const paths = new Set(folders.map(folder => folder.path));
		const roots = folders.filter(folder => !paths.has(path.dirname(folder.path)));
		for (const [index, root] of roots.entries()) {
			const to = path.join(path.dirname(root.path), `.kit-held-${id}-${index}`);
			b.steps.push({ type: "hold-folders", from: root.path, to, folders: folders.filter(folder => under(folder.path, root.path)) });
		}
	}
	for (const step of reversed) {
		if (step.type === "rmdir" && j.plan.op === "new-sphere") continue;
		if (step.type === "move") {
			// A later step removes the folders that the change made: across volumes the original waits above them.
			let hold = under(step.from, ctx.shelf) ? ctx.shelf : path.dirname(step.from);
			while (removed.has(hold)) hold = path.dirname(hold);
			b.move(step.from, step.to, step.item, hold);
		}
		else b.steps.push(protectLegacyRulePatch(j.plan, step));
	}
	const reach = j.plan.reach && { ...j.plan.reach, spheres: j.plan.reach.spheres.map(row => ({ ...row, before: row.after, after: row.before })) };
	const projectDeny = j.plan.projectDeny && { forward: j.plan.projectDeny.inverse, inverse: j.plan.projectDeny.forward };
	const undo: Journal = { version: 1, host: ctx.host, plan: { ...j.plan, id, op: `undo-${j.plan.op}`, before: j.plan.after, after: j.plan.before, reach, steps: b.steps, refreshRename: undefined, projectDeny }, phase: "planned", cursor: 0, inverse: [], parent: j.plan.id };
	return undo;
}
function restorableSetup(j: Journal) {
	if (j.plan.op !== "undo-new-sphere" || j.phase !== "pending") return null;
	const source = deploymentRollback(j.plan.steps, j);
	const intent = j.intent === undefined ? undefined : j.plan.steps[j.intent];
	let through = j.cursor;
	if (source) through--;
	else if (intent?.type === "hold-folders") through++;
	else if (intent && (intent.type !== "patch" || patchHasPublished(j, intent, j.intent!))) return null;
	const folders = j.plan.steps.slice(0, through);
	if ((!source && !folders.length) || !folders.every(step => step.type === "hold-folders")) return null;
	return { folders, source };
}

function returnHeld(ctx: LocalState, j: Journal, fd: number) {
	const safe = restorableSetup(j);
	if (!safe) refuse("Finish Undo or keep the disk as it is");
	const steps: Step[] = safe.folders.map(step => ({ type: "return-folder", from: step.to, to: step.from, created: step.folders.at(-1)!.created }));
	if (safe.source) steps.unshift(safe.source);
	const restore: Journal = { ...j, plan: { ...j.plan, op: "restore-new-sphere-folders", steps },
		phase: "planned", cursor: 0, intent: undefined, inverse: [], git: undefined,
		returnFrom: { steps: j.plan.steps, cursor: j.cursor, intent: j.intent, inverse: j.inverse } };
	return execute(ctx, restore, fd);
}

function canCancelReturn(j: Journal) {
	if (!j.returnFrom || j.cursor > 0 || j.phase !== "pending") return false;
	if (j.intent === undefined) return true;
	const step = j.plan.steps[j.intent];
	if (step.type === "patch") return !patchHasPublished(j, step, j.intent);
	return step.type === "return-folder" && folderStillHeld(step);
}

function cancelReturn(ctx: LocalState, j: Journal) {
	let previous: Journal | undefined;
	checked(ctx, j, () => {
		if (!canCancelReturn(j)) refuse("Finish putting back the folder");
		for (const [index, step] of j.plan.steps.entries()) {
			if (step.type === "patch") clearWriteScratch(tempFor(j, step, index), step);
		}
		const { steps, ...progress } = j.returnFrom!;
		previous = { ...j, ...progress, plan: { ...j.plan, op: "undo-new-sphere", steps }, returnFrom: undefined };
		save(journalPath(ctx, j.plan.id), previous);
	});
	return previous!;
}

function retain(j: Journal, file: string, message: string) {
	if (!j.retained?.some(notice => notice.path === file && notice.message === message)) (j.retained ??= []).push({ path: file, message });
}

/** An MCP server that the change took out of a file, and that no file of the change holds, lives only in the journal.
 * Keep leaves the files as they are, so it puts that entry in the Trash, as Delete does. */
function exportDisplaced(ctx: LocalState, j: Journal) {
	const servers = (file: string): unknown[] => {
		try {
			const found = stat(file)?.isFile() ? document(readText(file), "mcp").data.mcpServers : undefined;
			return isMap(found) ? Object.values(found) : [];
		} catch { return []; }
	};
	// A disk that cannot say keeps the entry: an extra copy loses nothing.
	const published = (step: Extract<Step, { type: "patch" }>, i: number) => {
		try { return patchHasPublished(j, step, i); } catch { return true; }
	};
	const taken = j.plan.steps.flatMap((step, i) => step.type === "patch" && step.format === "mcp" && published(step, i) ? step.edits.flatMap(edit =>
		edit.keys.length === 2 && edit.keys[0] === "mcpServers" && edit.before.present ? [{ file: step.path, name: String(edit.keys[1]), value: edit.before.value }] : []) : []);
	if (!taken.length) return;
	const held = j.plan.steps.flatMap(step => step.type === "patch" && step.format === "mcp" || step.type === "file" ? servers(step.path) : []);
	for (const [i, { file, name, value }] of taken.entries()) {
		if (held.some(other => equal(other, value))) continue;
		try {
			const t = trash(`${file}.${name.replace(/[^a-zA-Z0-9_-]/g, "_").slice(0, 80)}.json`, `${j.plan.id.slice(0, 8)}-${i}`, new Date(j.createdAt ?? Date.now()));
			for (const [target, text] of [[t.info, t.text], [t.target, `${JSON.stringify({ mcpServers: { [name]: value } })}\n`]]) {
				if (!target || exists(target)) continue;
				fs.mkdirSync(path.dirname(target), { recursive: true, mode: 0o700 });
				publishText(target, path.join(path.dirname(target), `.kit-write-${randomUUID()}`), text!, undefined, 0o600);
			}
			retain(j, t.target, `Kit put the replaced MCP server ${name} in the Trash: ${t.target}`);
		} catch {
			const journal = journalPath(ctx, j.plan.id);
			retain(j, journal, `Kit could not put the replaced MCP server ${name} in the Trash. Its entry is in ${journal}`);
		}
	}
}

/** Keep ends the change where it is. Kit's own scratch files go, by the identity that the journal records; a hidden
 * copy that can hold the person's files stays, and the reply names it. */
function keepLeftovers(ctx: LocalState, j: Journal) {
	const left = new Set<string>();
	// Keep is the last way out of a change: what goes wrong at one leftover names it and never stops Keep.
	const guard = (files: string[], work: () => void) => {
		try { work(); } catch { for (const file of files) left.add(file); }
	};
	for (const [i, step] of j.plan.steps.entries()) {
		if (step.type === "patch" || step.type === "file" || step.type === "source-marker") {
			const temp = tempFor(j, step, i, ctx.dir);
			guard([temp], () => clearLeftoverWrite(temp, step));
		} else if (step.type === "secret-file" || step.type === "secret-ref") {
			// A secret step's scratch can hold the restored plaintext of an interrupted Undo.
			const temp = tempFor(j, step, i, ctx.dir);
			guard([temp], () => clearSecretScratch(temp, step));
		} else if (step.type === "copy" || step.type === "publish" || step.type === "retire") {
			for (const file of [step.stage, ...step.type === "retire" ? [step.tomb] : []]) guard([file], () => {
				if (file === step.stage) removeEmpty(file);
				if (exists(file)) left.add(file);
			});
		} else if (step.type === "move" && path.basename(step.to).startsWith(".kit-")) guard([step.to], () => {
			if (sameInode(step.to, step.item)) left.add(step.to);
		});
	}
	const leftover = clearReturnScratch(j);
	if (leftover) left.add(leftover);
	for (const file of left) retain(j, file, `Kit kept a hidden file: ${file}`);
}

function keepRecovery(ctx: LocalState, j: Journal) {
	if (j.phase !== "kept") {
		j.keptFolders = j.plan.steps.flatMap(step =>
			step.type === "hold-folders" && exists(step.to) ? [step.to]
				: step.type === "return-folder" && folderStillHeld(step) ? [step.from] : []);
		exportDisplaced(ctx, j);
		keepLeftovers(ctx, j);
		j.phase = "kept";
		j.appliedAt = Date.now();
		save(journalPath(ctx, j.plan.id), j);
		if (j.parent && j.plan.op !== "restore-new-sphere-folders") checkpoint("rollback-kept");
	}
	finishParent(ctx, j);
	return show(j);
}

/** A project's first start that Kit stopped before the spheres file had its list, also when the owner's source has
 * it. The start has failed by now, its retry makes its own plan, and this plan checked an empty folder: recovery
 * only settles what the spheres file has already. */
function unwrittenStart(j: Journal) {
	const step = j.request?.newProject ? j.plan.steps[j.cursor] : undefined;
	if (step?.type === "deploy") return deploymentBytes(step).needsApply;
	if (step?.type !== "patch" || step.format !== "policy") return false;
	// An expired start can never install the list, even if a later writer put back the original text.
	return !patchHasPublished(j, step, j.cursor) || checkedPatch(step, j.intent === j.cursor)?.side === "before";
}

function recoveryView(ctx: LocalState, j: Journal) {
	if (j.parent && (j.phase === "kept" || j.phase === "done")) {
		const parent = load(ctx, j.parent);
		if (parent.undo === j.plan.id && (parent.phase === "pending" || parent.phase === "done"))
			return { ...show(j), phase: "pending", actions: [j.phase === "kept" ? "keep" : "finish"] };
	}
	if (j.phase === "done" && j.keptFolders === undefined && j.plan.steps.some(step => step.type === "hold-folders"))
		return { ...show(j), phase: "pending", actions: ["finish"] };
	const undo = j.undo && (j.phase === "pending" || j.phase === "done") ? load(ctx, j.undo) : undefined;
	if (j.phase !== "pending" && !undo) {
		const finish = j.phase === "done" && j.plan.steps.some(step => step.type === "drop-copy" && exists(path.join(step.stage, "discard"))
			|| step.type === "retire" && step.disposalEntries !== undefined && exists(step.tomb));
		return { ...show(j), actions: finish ? ["finish"] : [] };
	}
	const returnable = restorableSetup(undo ?? j);
	const restoring = (undo ?? j).plan.op === "restore-new-sphere-folders";
	const actions = restoring ? ["finish", "keep"] : !undo ? ["finish", "keep"] : undo.phase === "done" ? ["finish Undo"]
		: undo.phase === "kept" ? ["keep"] : ["finish Undo", "keep"];
	if (returnable) actions.push("put-back");
	if (restoring && canCancelReturn(undo ?? j)) actions.push("cancel-put-back");
	try { if (!undo && unwrittenStart(j)) actions.shift(); }
	catch { /* The spheres file changed since, or is gone. Finish says why it cannot go on. */ }
	const next = j.plan.steps[j.intent ?? j.cursor];
	if (!undo && !restoring && j.plan.op !== "undo-new-sphere" && !crossVolumeOpen(j) &&
		(folderOperation(j) && j.intent !== undefined || j.plan.secret !== undefined && !j.parent ||
			next?.type === "patch" && j.intent !== undefined && !patchHasPublished(j, next, j.intent) ||
			(next?.type === "deploy" ? deploymentRollback(j.plan.steps, j) : j.intent === undefined || next?.type === "stow-check"))) actions.push("put-back");
	return { ...show(j), actions };
}

// Check every directory and every policy side before saving the first inverse.
function holdReferenceConflict(ctx: LocalState, j: Journal, hold: Extract<Step, { type: "hold-folders" }>) {
	const index = j.plan.steps.findIndex(step => step.type === "patch" && step.format === "policy");
	const patch = j.plan.steps[index];
	const removing = new Set(patch?.type === "patch" ? patch.edits.flatMap(edit =>
		edit.sphere && edit.before.present && !edit.after.present ? [edit.sphere] : []) : []);
	const home = os.homedir(), before = new Set(j.plan.folderRefs?.[hold.from]);
	for (const file of new Set([real(ctx.policy), ...(patch?.type === "patch" ? [patch.path] : [])])) {
		if (!exists(file)) continue;
		// Once the inverse has removed its row, the same name no longer identifies it.
		const deploy = patch?.type === "patch" && patch.deploy?.target === file ? j.plan.steps[index + 1] : undefined;
		const willRemove = patch?.type === "patch" && (file === patch.path ? !patchHasPublished(j, patch, index)
			: deploy?.type === "deploy" && index + 1 >= j.cursor && hash(readBytes(file)) === deploy.before);
		const removed = willRemove ? removing : undefined;
		const live = readSpheresFile(file, home);
		if (!live.present || live.problems.length) return `Cannot check the current sphere folders: ${file}`;
		for (const [key, message] of folderReferences(live, home, hold.from, removed)) if (!before.has(key)) return message;
		if (exists(hold.to)) for (const message of folderReferences(live, home, hold.to, removed).values()) return message;
	}
}

function checkCreatedFolders(ctx: LocalState, j: Journal) {
	const patch = j.plan.steps.findIndex(step => step.type === "patch" && step.format === "policy");
	const policy = j.plan.steps[patch];
	if (patch >= j.cursor && policy.type === "patch") {
		const checked = checkedPatch(policy, j.intent === patch);
		if (j.phase === "planned" && checked) {
			// Save the choices with the intent, before even the first folder moves.
			policy.edits = checked.owned;
			policy.choicesRecorded = true;
		}
	}
	const next = j.plan.steps[j.cursor];
	if (patch < j.cursor && next?.type === "deploy") deploymentBytes(next);
	for (const [index, step] of j.plan.steps.entries()) {
		if (step.type !== "hold-folders") continue;
		if (index >= j.cursor) checkHeldFolders(step, j.intent === index);
		const conflict = holdReferenceConflict(ctx, j, step);
		if (conflict) refuse(conflict, "Keep the disk as it is");
	}
}

function checkBeforeUndo(j: Journal) {
	const steps = j.inverse.filter((step): step is Step => step !== null);
	if (j.plan.op === "adopt-bundle") for (const step of j.plan.steps) {
		if (step.type === "publish-bundle" && (!step.staged || !matches(evidence(step.to), step.staged)))
			refuse(`The Kit bundle changed since Move to Kit: ${step.to}`, "Keep the disk as it is");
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
		if (step.type === "link" && step.create && j.plan.op === "remove-link") {
			plainPath(path.dirname(step.path));
			if (exists(step.path)) refuse(`Another item occupies the link path: ${step.path}`, "Keep the disk as it is");
		}
		if (step.type === "move" && j.plan.op === "delete" && !located(step.from, step.to, step.item)) {
			if (!exists(step.from)) refuse(`The Trash no longer holds ${path.basename(step.to)}, so Undo cannot put it back`, "Keep the disk as it is");
			refuse(`The disk does not match the recorded Trash item at ${step.from}`, "Keep the disk as it is");
		}
		if (step.type === "chez-forget" && evidence(step.source)?.digest !== step.manifest)
			refuse(`The chezmoi source manifest changed: ${step.source}`, "Open source");
		if (step.type === "file" && !step.create && j.plan.op === "delete" && !exists(step.path))
			refuse(`The Trash no longer holds ${path.basename(step.path)}, so Undo cannot put it back`, "Keep the disk as it is");
		if (step.type === "file" && !step.create && (!step.created || !matches(evidence(step.path), step.created)))
			refuse(`The recorded Trash or metadata entry is gone or changed: ${step.path}`, "Keep the disk as it is");
		if (step.type === "rmdir" && j.plan.op === "new-bundle" && !steps.some(other => other.type === "rmdir" && other.path !== step.path && under(other.path, step.path))) {
			if (!matches(evidence(step.path), step.created)) refuse(`The new bundle is not empty or changed: ${step.path}`, "Keep the disk as it is");
		}
	}
}
function deploymentRollback(steps: Step[], progress: Pick<Journal, "cursor" | "intent" | "inverse">) {
	const step = steps[progress.intent ?? progress.cursor], edit = progress.inverse[progress.cursor - 1];
	if (step?.type !== "deploy" || !step.expected || edit?.type !== "patch" || edit.path !== step.source) return undefined;
	if (!stat(step.source)?.isFile() || hash(readBytes(step.source)) !== step.expected) return undefined;
	if (stat(step.target)?.isFile() && hash(readBytes(step.target)) === step.expected) return undefined;
	return { ...edit, deploy: undefined, sourceRollback: step };
}

function readArgument(file: string | undefined) {
	if (file === undefined) throw new Error("Give the request JSON file, or - for stdin");
	const info = file === "-" ? fs.fstatSync(0) : fs.statSync(file);
	if (info.size > 1024 * 1024) refuse("The Kit request is too large");
	const input = fs.readFileSync(file === "-" ? 0 : file, "utf8");
	if (input.length > 1024 * 1024) refuse("The Kit request is too large");
	const raw = parseKitJson(input, "The Kit request is not valid JSON");
	if (!isMap(raw)) refuse("Expected a Kit request object");
	return raw;
}
function print(result: unknown) { console.log(JSON.stringify(result)); }

export function kitWriteCli<T extends Scan>(args: string[], scanKit: (options?: ScanOptions) => T, project: ProjectKit<T>, requestToken?: string, inlinePlan?: Request): number {
	const [command, ...flags] = args;
	let active: string | undefined;
	let operation: Journal | undefined;
	// Only the journal the caller named can be reported missing; a linked journal that is gone is a different fault.
	let requested: string | undefined;
	// The Undo refused before its first write.
	let unstarted = false;
	try {
		if (command === "--version") { print({ version: KIT_PROTOCOL }); return 0; }
		const direct = flags.find(flag => flag.startsWith("--direct="))?.slice("--direct=".length);
		const rest = flags.filter(flag => flag !== "--json" && flag !== "--yes" && flag !== "--view" && flag !== "--if-exact" && !flag.startsWith("--direct="));
		const arg = rest[0], yes = flags.includes("--yes"), exact = flags.includes("--if-exact");
		let choice = rest[1];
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
			const scan = scanKit({ chezmoi: false });
			const item = scan.items.find(item => item.path === file && item.name === name && item.kind === kind);
			if (!item) refuse("Kit cannot find this item");
			const keys = editableFields(item.kind);
			if (!keys.length) refuse("Open this item in an editor");
			const mcp = item.kind === "mcp", data = document(readText(item.path), mcp ? "mcp" : item.kind === "rule" ? "rule" : "markdown").data;
			const fields = keys.map(key => ({ key, ...get(data, mcp ? ["mcpServers", item.name, key] : [key]),
				display: key === "name" ? item.name : undefined }));
			if (mcp) fields.unshift({ key: "name", present: false, value: undefined, display: item.name });
			print({ version: KIT_PROTOCOL, fields });
			return 0;
		}
		if (!command || command === "--help") {
			print({ version: KIT_PROTOCOL,
				usage: ["plan REQUEST.json|-", "plan REQUEST.json|- --direct=NEW_PLAN_ID --yes", "apply PLAN_ID EFFECT_HASH --yes", "undo PLAN_ID [--if-exact] --yes", "history", "recover PLAN_ID [finish|put-back|keep] --yes",
					"done PLAN_ID [--project PATH] --yes", "init --existing PATH", "owner claim --yes", "rule-support", "consent prepare", "consent grant REQUEST.json|- --yes",
					"consent revoke PATH --yes", "consent undo RECEIPT --yes", "move-learned --skill NAME --sphere NAME --json", "recover PLAN_ID --status"],
				source: "kit source list|resolve|add|adopt|attach|detach|check|configure|helpers|pin|remove|skip|review|follow|clash|open|close REQUEST.json|- --json",
				secret: "kit secret status|init-key|check|store|move|keychain|add-recipient|scan REQUEST.json|- --json (store reads its request from stdin)",
				git: "kit git status|init|retry PLAN_ID|outside [TOKEN]|remote set URL|remote remove|push|policy [start|stop|log] --json (--yes to change)",
				requests: {
					move: ["path and name (or items)", "destination"],
					replace: ["path", "name (for a file with multiple items)", "destination"],
					"remove|delete": ["path and name (or items)"],
					"edit|rename": ["path", "name (current item)", "fields (new values)"],
					"deny|lift": ["path", "name (for a file with multiple items)", "list (optional for one sphere or one project)", "spheres", "inProjects (project folders; optional)"],
					allow: ["path", "name (for a file with multiple items)", "spheres (one sphere)", "list (the list that closes it now; optional)"],
					"other-list": ["path", "name (for a file with multiple items)", "list", "action (add or remove; optional)", "spheres", "inProjects (project folders; optional)"],
					"new-list": ["path", "name (for a file with multiple items)", "list", "restricted (optional)", "spheres", "inProjects (project folders; optional)"],
					"setup-folder": ["destination (absolute path; optional)"],
					"adopt-bundle": ["path", "name (optional)", "alsoUse (optional)"],
					"init-existing": ["destination (absolute path)"],
					"new-bundle": ["name (in the Kit folder) or destination (absolute path)", "spheres"],
					"attach-bundle": ["destination (absolute path of a bundle Kit shows)", "spheres or inProjects (one absolute project path)",
						"or newProject: true, inProjects (one empty project folder), destinations (absolute bundle paths to add), without (bundle paths to take off; optional)"],
					"detach-bundle": ["destination (absolute path of a project bundle)", "inProjects (one absolute project path)"],
					"new-sphere": ["name", "destination", "template (optional)", "adjusted (optional)", "adjustFrom (plan ID shown in Adjust for a linked sphere)"],
					"break-link": ["name"],
					"relink": ["name", "template"],
				},
				consent: { plain: ["target", "config (optional trusted chezmoi read check)"],
					chezmoi: ["target", "source", "exact (required for policy)", "config: binary, source, destination, config, state, cache"],
					stow: ["target", "source", "exact (required for policy)", "config: binary, directory, target, package"],
					git: ["target", "source", "exact (required for policy)"] },
			});
			return 0;
		}
		const profile = ompProfile(), ctx = localState(profile);
		if (command === "git") {
			// Only status reads; every other git verb commits, pushes or drafts one.
			if (arg !== "status" && !(arg === "policy" && choice === "log")) refuseElsewhere(readSpheresFile(ctx.policy, os.homedir()), os.homedir());
			print({ version: KIT_PROTOCOL, ...gitCommand(ctx, rest, yes, show) });
			return 0;
		}
		// Both only read. `helpers` takes no lock, so Turn off on its sheet never meets it.
		if (command === "source" && (arg === "list" || arg === "helpers") && choice && rest.length === 2) {
			const result = sourceCommand(ctx, scanKit({ chezmoi: false }), arg, readArgument(choice), { draft: show, apply: () => refuse("List does not apply a draft") });
			print({ version: KIT_PROTOCOL, ...result });
			return 0;
		}
		if (command === "secret" && arg && choice && rest.length === 2 && Object.hasOwn(SECRET_READS, arg)) {
			print({ version: KIT_PROTOCOL, ...secretRead(ctx, arg, readArgument(choice), () => scanKit({ chezmoi: false }).items.flatMap(item => item.kind === "mcp" ? [item.path] : [])) });
			return 0;
		}
		if (command === "rule-support") {
			if (rest.length) refuse("Use kit rule-support");
			const home = os.homedir(), support = ruleProfileSupport(home, profile);
			const { warnings } = selectRulePolicy(readSpheresFile(ctx.policy, home), home, () => support);
			print({ version: KIT_PROTOCOL, ...support, policyWarnings: warnings });
			return support.supported ? 0 : 1;
		}
		if (command === "history") {
			if (rest.length) refuse("Use kit history");
			const home = os.homedir();
			const tools = {
				home,
				locks: (steps: readonly Step[]) => {
					const { target, entry } = policyTargets(ctx, steps);
					return new Set([`${target}.lock`, `${entry}.lock`]);
				},
				inverse: (j: Journal) => inverse(ctx, shelfUndo(ctx, j)).plan.steps,
				check(j: Journal) {
					const gone = undoGone(j);
					if (gone) throw new RestoreGone(gone);
					checkBeforeUndo(shelfUndo(ctx, j));
				},
				recovers: (j: Journal) => ownerOnly(j) || linksHost(ctx, "recover", j.plan.id) || managedOn(readSpheresFile(ctx.policy, home), home) === undefined,
			};
			const rows = () => recentChanges(ctx, tools, managedOn(readSpheresFile(ctx.policy, home), home));
			print({ version: KIT_PROTOCOL, entries: stat(ctx.dir) ? withJournal(ctx, rows) : [] });
			return 0;
		}
		// Every verb below writes, or drafts a write: another host's Kit is read-only here. The secret reads
		// above stay open: a host key belongs to this host, and the owner adds its recipient. So does
		// linking this host to a copied Kit, so the plan request is read first.
		const planned = command !== "plan" ? undefined : inlinePlan ?? (arg === "restore-policy"
			? rest[1] === "--commit" && rest[2] && rest.length === 3 ? { op: "restore-policy", commit: rest[2] } : refuse("Use kit plan restore-policy --commit COMMIT")
			: readArgument(arg));
		// `owner claim` is how a host that does not manage the Kit takes it over (after a confirm).
		if (planned ? planned.op !== "init-existing" : !linksHost(ctx, command, arg) && !(command === "owner" && arg === "claim") && !claimJournal(ctx, command, arg)) refuseElsewhere(readSpheresFile(ctx.policy, os.homedir()), os.homedir());
		const hostLocal = managedOn(readSpheresFile(ctx.policy, os.homedir()), os.homedir()) !== undefined;
		/** An older open Delete or Remove source that the change would leave without Undo: its draft says so. */
		const warnBlocked = (plan: Plan) => {
			const lines = blockedUndos(ctx, plan);
			if (!lines.length) return plan;
			return plan.surprises ? { ...plan, surprises: plan.surprises.concat(lines) } : { ...plan, warnings: plan.warnings.concat(lines) };
		};
		// Source drafts already have a saved effect. Add the warning to the review only:
		// Apply compares the source's own surprises with a fresh plan under the lock.
		const sourceReview = (journal: Journal) => {
			const plan = warnBlocked(journal.plan);
			return plan === journal.plan ? journal : { ...journal, plan };
		};
		const run = (fd: number) => {
			if (command === "source" && arg && choice && rest.length === 2) {
				const result = sourceCommand(ctx, scanKit({ chezmoi: false }), arg, readArgument(choice), {
					draft: journal => show(sourceReview(journal)),
					apply(j) {
						operation = j;
						active = j.plan.id;
						execute(ctx, j, fd, () => checkSourcePlan(ctx, j, scanKit({ chezmoi: false })));
					},
				});
				return { version: KIT_PROTOCOL, ...result };
			}
			if (command === "secret" && arg && choice && rest.length === 2) {
				return { version: KIT_PROTOCOL, ...secretDraft(ctx, arg, readArgument(choice), choice === "-", draft => {
					const plan = warnBlocked(draft);
					const journal: Journal = { version: 1, host: ctx.host, plan, effect: hash(JSON.stringify(plan)), createdAt: Date.now(), phase: "planned", cursor: 0, inverse: [] };
					save(journalPath(ctx, plan.id), journal);
					return show(journal);
				}) };
			}
			const journalFor = (plan: Plan, request: Request, createdAt?: number, reservation?: string): Journal => ({
				version: 1, host: ctx.host, plan, effect: hash(JSON.stringify(plan)), createdAt, reservation,
				phase: "planned", cursor: 0, inverse: [], request,
			});
			const savePlan = (journal: Journal) => {
				save(journalPath(ctx, journal.plan.id), journal);
				return journal;
			};
			const scanForPlan = (request: Request) => scanKit({ chezmoi: false, items: request.op === "remove-link" || request.newProject ? [] : undefined });
			const draft = (request: Request, id: string = randomUUID()) => {
				const createdAt = Date.now();
				const scan = scanForPlan(request);
				let plan;
				try { plan = buildPlan(ctx, request, scan, scanKit, project, id, createdAt); }
				catch (error) {
					if (!(error instanceof ConsentRequired) || error.folders.length) throw error;
					throw new ConsentRequired(error.file, consentFolder(scan, error.file));
				}
				if (request.newProject && !plan.steps.length) return;
				return journalFor(warnBlocked(plan), request, createdAt);
			};
			if (command === "consent") {
				if (arg === "prepare" && choice === undefined) return { version: KIT_PROTOCOL, operation: randomUUID() };
				if (!yes || !["grant", "revoke", "undo"].includes(arg)) refuse("Confirm consent grant|revoke|undo with --yes");
				if (arg === "undo") return { version: KIT_PROTOCOL, ...undoConsent(ctx, choice, save) };
				return { version: KIT_PROTOCOL, ...changeConsent(ctx, arg === "grant" ? readArgument(choice) : { target: choice }, arg === "revoke", save) };
			}
			if (command === "plan") {
				const raw = planned!;
				if (raw.alsoUse !== undefined && typeof raw.alsoUse !== "boolean") refuse("Also use must be on or off");
				if (typeof raw.op !== "string" || [raw.fields, raw.expected, raw.expectedPresent].some(value => value !== undefined && !isMap(value)) ||
					[raw.projects, raw.spheres].some(value => value !== undefined && (!Array.isArray(value) || value.some(v => typeof v !== "string")))) refuse("Invalid Kit plan request");
				if (raw.items !== undefined && (!Array.isArray(raw.items) || raw.items.length < 2 || raw.items.length > 24 ||
					!["move", "remove", "file-in", "delete"].includes(raw.op) ||
					raw.items.some(item => !isMap(item) || typeof item.path !== "string" || typeof item.name !== "string" || typeof item.kind !== "string")))
					refuse("Pick two to twenty-four items for a batch move, removal or deletion");
				const request = raw as Request;
				if (direct !== undefined && !yes) refuse("Confirm a direct change with --yes");
				const occupied = direct !== undefined && stat(journalPath(ctx, direct));
				if (occupied && !request.newProject) refuse("Kit already has a change with this ID");
				// The roster can save the last sphere during a start. Rebuild only the empty project's plan,
				// and save it only once the policy lock protects the text it saw. Never retry a started write.
				const attempts = direct !== undefined && request.newProject ? 3 : 1;
				for (let attempt = 1; ; attempt++) {
					const policy = direct === undefined ? undefined : policyText(ctx);
					const unchangedPolicy = () => {
						if (policyText(ctx) !== policy) refuse("The spheres file changed during the check. Try again");
					};
					try {
						const j = draft(request, direct);
						// A repeat of the same completed start may report no change, never replace a journal.
						if (occupied) {
							if (j) refuse("Kit already has a change with this ID");
							const previous = load(ctx, direct!);
							if (previous.phase !== "done" || !equal(previous.request, request)) refuse("Kit already has a change with this ID");
						}
						if (!j) {
							if (direct !== undefined) unchangedPolicy();
							return { version: KIT_PROTOCOL, phase: "done", unchanged: true, id: null };
						}
						if (direct === undefined || !appliesAtOnce(j.plan, request)) return show(savePlan(j));
						const start = () => {
							savePlan(j);
							if (hostLocal && !ownerOnly(j)) checkHostLocal(ctx, j);
							operation = j;
							active = direct;
						};
						if (!request.newProject) start();
						return execute(ctx, j, fd, () => {
							unchangedPolicy();
							if (request.newProject) {
								checkNewProject(request.inProjects![0]);
								start();
							}
						});
					} catch (error) {
						if (attempt >= attempts || operation) throw error;
						// withLock sleeps between attempts to acquire the lock.
						if (!(error instanceof Refused && error.code === "lock-busy") &&
							(!(error instanceof KitRefusal) || policyText(ctx) === policy)) throw error;
					}
				}
			}
			if (command === "owner" && arg === "claim" && rest.length === 1) {
				if (!yes) refuse("Confirm kit owner claim with --yes");
				const j = savePlan(draft({ op: "claim-owner" })!);
				operation = j;
				active = j.plan.id;
				return execute(ctx, j, fd);
			}
			if (command === "init" && arg === "--existing" && choice && rest.length === 2) {
				const j = savePlan(draft({ op: "init-existing", destination: choice })!);
				if (hostLocal) checkHostLocal(ctx, j);
				operation = j;
				active = j.plan.id;
				return execute(ctx, j, fd);
			}
			if (!["apply", "undo", "recover", "done"].includes(command) || !arg || rest.length > (command === "undo" || command === "done" ? 1 : 2)) refuse("Use kit plan, apply, undo or recover; see kit --help");
			requested = arg;
			const j = load(ctx, arg);
			if (hostLocal && !ownerOnly(j)) checkHostLocal(ctx, j);
			operation = j;
			active = arg;
			if (requestToken) {
				if (j.plan.op !== "adopt-bundle" || j.parent) refuse("The request does not name an adoption");
				if (j.adoptionRefusals && Object.hasOwn(j.adoptionRefusals, requestToken)) refuse(j.adoptionRefusals[requestToken].why);
			}
			const beginInverse = (source = j, rebase = false) => {
				const undo = inverse(ctx, source);
				// Later members of the same list stay as they are.
				if (rebase) undo.plan.steps = rebaseListUndo(undo.plan.steps, os.homedir());
				// Every secret step is checked, and every removed value proven recoverable, before the first write.
				if (source.plan.secret) checkSecretUndo(undo.plan.steps);
				return execute(ctx, undo, fd, () => {
					save(journalPath(ctx, undo.plan.id), undo);
					checkpoint("undo-saved");
					j.undo = undo.plan.id;
					save(journalPath(ctx, j.plan.id), j);
					active = undo.plan.id;
				});
			};
			if (command === "recover" && !yes) return recoveryView(ctx, j);
			if (!yes) refuse(`Review operation ${arg}, then confirm with --yes`);
			if (command === "done") {
				if (j.phase !== "done" || j.undo || j.parent) refuse(`Operation ${arg} is not ready to close`);
				if (j.plan.op === "adopt-bundle" && !j.closed) refuse("Check what loads before closing this adoption", "Check what loads");
				j.closed = true;
				save(journalPath(ctx, arg), j);
				return show(j);
			}
			if (command === "apply") {
				if (!j.effect || choice !== j.effect) refuse("Approve the plan ID and effect hash shown by kit plan");
				if (j.phase === "done" || j.phase === "undone") return show(j);
				if (j.phase === "planned" && hash(JSON.stringify(j.plan)) !== j.effect) throw new ChangedDraft();
				if (j.phase !== "planned") refuse(`Operation ${arg} is ${j.phase}; use kit recover`);
				if (j.plan.secret) return execute(ctx, j, fd, () => checkSecretPlan(j));
				if (j.plan.source) return execute(ctx, j, fd, () => checkSourcePlan(ctx, j, scanKit({ chezmoi: false })));
				return execute(ctx, j, fd, () => {
					if (!j.request) throw new ChangedDraft();
					let fresh;
					const reservation = j.reservation ?? j.plan.id;
					try { fresh = warnBlocked(buildPlan(ctx, j.request, scanForPlan(j.request), scanKit, project, reservation, j.createdAt)); }
					catch (error) {
						if (error instanceof ChezmoiOwnerRefusal || error instanceof PlaintextSecret) throw error;
						// Consent withdrawn since the draft: the refusal asks for it again, so Allow applies this draft.
						if (error instanceof ConsentRequired) throw error.folders.length ? error : new ConsentRequired(error.file, consentFolder(scan, error.file));
						if (!(error instanceof KitRefusal)) throw error;
						throw new ChangedDraft(undefined, error.message);
					}
					if (j.request.newProject && !fresh.steps.length) throw new ChangedDraft(undefined, "The project already has these bundles");
					fresh.id = j.plan.id;
					if (hash(JSON.stringify(fresh)) !== j.effect) {
						fresh.id = randomUUID();
						const request = fresh.op === "new-sphere" ? { ...j.request, reviewFrom: j.plan.id } : j.request;
						if (fresh.op === "new-sphere") compareSetup(fresh, j.plan);
						throw new ChangedDraft(savePlan(journalFor(fresh, request, j.createdAt, reservation)));
					}
				});
			}
			/** Checks every step, then starts the inverse of a done change. `gesture`: a reverse gesture asked it, which
			 * also needs what decides loading as the change left it. */
			const startUndo = (gesture: boolean) => {
				// Starting the inverse names it as active: until then, a refusal wrote nothing.
				const before = active;
				try {
					if (j.phase !== "done" || j.parent || j.closed) refuse(`Operation ${arg} is not ready for Undo`);
					if (pendingRecovery([...entries(ctx)])) refuse("Finish the last change first", "Recover…");
					const source = shelfUndo(ctx, j);
					const { newest, conflict } = laterChange(ctx, j);
					if (conflict) {
						const { op, draft } = describe(conflict);
						const name = draft.selection?.[0]?.name ?? draft.source?.name;
						throw new ChangedSince(`Changed again by ${op}${name ? ` · ${name}` : ""}`);
					}
					// A reverse gesture stands for a new plan only while what decides loading is as the change left it.
					if (gesture) {
						const scan = scanKit({ chezmoi: false });
						if (!j.loads || j.loads !== loadStamp(scan)) throw new ChangedSince("Something changed since that change");
						const why = reverseRefusal(ctx, scan, j, inverse(ctx, source).plan.steps);
						if (why) throw new ChangedSince(why);
					}
					// Every step of every Undo is checked before the first write.
					checkBeforeUndo(source);
					if (source.plan.source) requireSourceUndo(source);
					const steps = rebaseListUndo(inverse(ctx, source).plan.steps, os.homedir());
					proveSteps(steps, newest, !newest || gesture, () => {
						const { target, entry } = policyTargets(ctx, steps);
						return new Set([`${target}.lock`, `${entry}.lock`]);
					});
					return beginInverse(source, true);
				} catch (error) {
					unstarted = active === before;
					throw error;
				}
			};
			if (command === "undo") {
				// A gesture's Undo of a change that is undone already: nothing runs, and the gesture plans.
				if (j.phase === "undone" && !exact) return show(j);
				if (j.phase === "done" && !j.parent && !j.closed && j.undo) {
					const previous = load(ctx, j.undo);
					active = j.undo;
					if (previous.phase === "pending") refuse(`Undo has an unfinished operation: ${j.undo}`, "Recover Undo");
					if (previous.phase === "done") return recoverDone(ctx, previous);
					// A saved inverse that never started is built and checked again below.
				}
				return startUndo(exact);
			}
			if (![undefined, "finish", "put-back", "keep", "cancel-put-back"].includes(choice)) refuse("Use recover ID finish|put-back|keep --yes");
			if (j.phase === "kept") return keepRecovery(ctx, j);
			if (j.phase !== "pending" && j.phase !== "done") return show(j);
			if (j.plan.op === "restore-new-sphere-folders") {
				if (choice === "cancel-put-back") return recoveryView(ctx, cancelReturn(ctx, j));
				if (j.phase === "done") return recoverDone(ctx, j);
				if (choice === "keep") return keepRecovery(ctx, j);
				return execute(ctx, j, fd);
			}
			// An inverse that was saved and never started may no longer fit the disk: it is built and checked again.
			let rollback = j.undo ? load(ctx, j.undo) : undefined;
			if (rollback?.phase === "planned" && rollback.plan.op !== "restore-new-sphere-folders" && choice !== "keep" && choice !== "cancel-put-back") {
				if (j.phase === "done") return startUndo(false);
				rollback = undefined;
				choice = "put-back";
			}
			if (rollback) {
				active = rollback.plan.id;
				if (rollback.plan.op === "restore-new-sphere-folders") {
					if (choice === "cancel-put-back") {
						cancelReturn(ctx, rollback);
						return recoveryView(ctx, j);
					}
					if (rollback.phase === "done") recoverDone(ctx, rollback);
					else if (choice === "keep" || rollback.phase === "kept") keepRecovery(ctx, rollback);
					else execute(ctx, rollback, fd);
					return recoveryView(ctx, load(ctx, arg));
				}
				if (choice === "cancel-put-back") refuse("No folder return is in progress");
				if (choice === "put-back" && restorableSetup(rollback)) {
					returnHeld(ctx, rollback, fd);
					return recoveryView(ctx, load(ctx, arg));
				}
				if (choice === "keep" && rollback.phase !== "done") {
					keepRecovery(ctx, rollback);
					return show(load(ctx, arg));
				}
				if (rollback.phase === "pending") return execute(ctx, rollback, fd);
				if (rollback.phase === "done") return recoverDone(ctx, rollback);
				refuse(`Recovery already stopped in ${rollback.plan.id}`, "Keep the disk as it is", "Open in editor");
			}
			if (j.phase === "done") return recoverDone(ctx, j);
			if (choice === "cancel-put-back") refuse("No folder return is in progress");
			if (choice === "keep") return keepRecovery(ctx, j);
			if (choice === "put-back") {
				if (j.plan.op === "undo-new-sphere") return returnHeld(ctx, j, fd);
				if (folderOperation(j)) rewindFolderIntent(ctx, j, fd);
				if (j.plan.secret && j.intent !== undefined) {
					const i = j.intent, step = j.plan.steps[i] as SecretStep;
					checked(ctx, j, () => {
						j.inverse[i] = rewindSecretStep(step, tempFor(j, step, i));
						if (j.inverse[i]) j.cursor++;
						delete j.intent;
						save(journalPath(ctx, j.plan.id), j);
					});
				}
				// A patch that has not published left only its scratch file.
				const at = j.intent, present = at === undefined ? undefined : j.plan.steps[at];
				if (present?.type === "patch" && !patchHasPublished(j, present, at!)) checked(ctx, j, () => {
					clearWriteScratch(tempFor(j, present, at!), present);
					delete j.intent;
					save(journalPath(ctx, j.plan.id), j);
				});
				const source = deploymentRollback(j.plan.steps, j);
				if (!source && j.plan.steps[j.intent ?? j.cursor]?.type === "deploy")
					refuse("Finish the owner deployment before putting it back", "Finish", "Keep the disk as it is");
				if (!source && j.intent !== undefined && j.plan.steps[j.intent].type !== "stow-check")
					refuse("The current step has an unconfirmed effect; finish it before putting back the completed steps", "Finish", "Keep the disk as it is");
				if (crossVolumeOpen(j)) refuse("Finish the cross-volume move before putting it back", "Finish", "Keep the disk as it is");
				// The originals that completed moves across volumes kept go now, as at Done: Put back copies each item
				// back, and a folder that the change made must be empty to go. One goes only while its copy is whole.
				const retired = j.plan.steps.slice(0, j.cursor).filter(step => step.type === "retire");
				const unproven: string[] = [];
				if (retired.length) checked(ctx, j, () => {
					for (const step of retired) {
						if (!(step.published && matches(evidence(step.to), step.published) && dropOriginal(j, step, () => save(journalPath(ctx, j.plan.id), j)))
							&& exists(step.tomb)) unproven.push(step.tomb);
						removeEmpty(step.stage);
					}
				});
				const rolled = j.inverse.slice();
				if (source) rolled[j.cursor - 1] = source;
				const back = beginInverse(source ? { ...j, inverse: rolled } : j);
				back.kept.push(...unproven);
				return back;
			}
			return execute(ctx, j, fd);
		};
		const result = withJournal(ctx, fd => {
			const started = Date.now();
			try {
				const out = run(fd);
				// What decides loading as this change left it, for a later reverse gesture.
				if (operation?.loads === "" && operation.appliedAt! >= started) {
					operation.loads = loadStamp(scanKit({ chezmoi: false }));
					save(journalPath(ctx, operation.plan.id), operation);
				}
				return out;
			}
			catch (error) {
				if (error instanceof SourceReview) throw new SourceReview(sourceReview(error.replacement));
				if (requestToken && operation?.plan.op === "adopt-bundle" && !(error instanceof JournalBusy)) {
					const undo = command === "undo" || command === "recover" && (choice === "put-back" || operation.undo);
					recordAdoptionRefusal(ctx, operation.plan.id, requestToken, undo ? "undo" : "done", error instanceof Error ? error.message : String(error));
				}
				throw error;
			}
			// A start does not fail because Kit finishes something else at this moment.
		}, undefined, planned?.newProject ? 5000 : 0);
		print(flags.includes("--view") ? viewResult(result) : result);
		// Consent lets this host change the Kit, which only the managing host does.
		if (command === "init" && !flags.includes("--json") && process.stdin.isTTY && operation?.plan.kitFolder?.consent
			&& managedOn(readSpheresFile(localState(profile).policy, os.homedir()), os.homedir()) === undefined) {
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
		const sourceParse = error instanceof SyntaxError && (command === "source" || operation?.plan.source);
		print({ version: KIT_PROTOCOL, id: active ?? null, refused: sourceParse ? "Kit could not read source data" : error instanceof Error ? error.message : String(error),
			retryable: error instanceof JournalBusy || undefined,
			missing: error instanceof JournalMissing && error.id === requested || undefined,
			missingTemplate: error instanceof MissingTemplate ? error.sphere : undefined,
			folderClaimedBy: error instanceof ClaimedProjectsFolder ? error.sphere : undefined,
			nameClaimed: error instanceof ClaimedSphereName ? error.sphere : undefined,
			field: error instanceof FieldRefusal ? error.field : undefined,
			fieldChanged: error instanceof FieldRefusal && error.changed || undefined,
			chezmoiOwner: error instanceof ChezmoiOwnerRefusal ? error.owner : undefined,
			actions: error instanceof KitRefusal ? error.actions : [], target: error instanceof KitRefusal ? error.target : undefined, code: unstarted && !(error instanceof JournalBusy) ? "undo-refused" : error instanceof SecretRefusal || error instanceof KitManagedElsewhere || error instanceof ClaimInSource ? error.code : undefined, finding: error instanceof PlaintextSecret ? error.finding : undefined,
			manualEdit: error instanceof CopyListEdit || error instanceof CopyPolicyEdit ? error.manualEdit : undefined,
			secrets: error instanceof GitRefusal ? error.detail.secrets : undefined, push: error instanceof GitRefusal ? error.detail.push : undefined,
			phase: operation?.phase, consentTarget: error instanceof ConsentRequired ? error.folder : undefined,
			consentTargets: error instanceof ConsentRequired && error.folders.length > 1 ? error.folders : undefined,
			draft: (error instanceof ChangedDraft || error instanceof SourceReview) && error.replacement
				? flags.includes("--view") ? viewResult(show(error.replacement)) : show(error.replacement) : undefined,
			managedOn: error instanceof KitManagedElsewhere ? error.host : undefined });
		return 1;
	}
}
