import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { ompProfile } from "../../move/common";
import { withLock } from "../../write";
import { isMap, readSpheresFile } from "../../spheres-file";
import { checkpoint, JournalBusy, journalPath, load, save, withJournal, withPolicyLease, type Journal } from "../journal";
import { CopyListEdit, requireRuleSupport } from "../deny";
import { ruleProfileSupport, selectRulePolicy } from "../deny-policy";
import { authorize, changeConsent, ConsentRequired, localState, undoConsent, type LocalState } from "../owners/index";
import { applyArgs, addArgs, forgetArgs, recordedLastWrite } from "../owners/chezmoi";
import { checkStowLinks, stowArgs } from "../owners/stow";
import { equal, evidence, exists, hash, KitRefusal, matches, readBytes, readText, real, refuse, stat, sync, under } from "./disk";
import { buildPlan, compareSetup, type ProjectKit, type Request, type Scan, type ScanOptions } from "./plan";
import { folderReferences } from "./folders";
import { checkHeldFolders, checkReturnedFolder, checkedPatch, cleanHeldFolders, deploymentBytes, folderStillHeld, located, runStep, stepPaths, StepBuilder, type Plan, type Step } from "./steps";
import { document, editableFields, get, isRulePathFilter, ruleRegex } from "./fields";

export const KIT_PROTOCOL = 1;

function viewResult(result: unknown): unknown {
	if (!isMap(result)) return result;
	const compact = (part: unknown) => isMap(part) && Array.isArray(part.projects) ? {
		projects: part.projects.map(({ cells: _cells, ...totals }) => totals),
	} : undefined;
	return { ...result, before: compact(result.before), after: compact(result.after) };
}

function show(journal: Journal) {
	const { id, op, steps, before, after, warnings, reach, selection, destination, changes, proposal } = journal.plan;
	return { version: KIT_PROTOCOL, id, op, effect: journal.effect, phase: journal.phase, before, after, warnings, reach, selection, destination, changes, proposal, undo: journal.undo ?? null, parent: journal.parent,
		keptFolders: journal.keptFolders?.length ? journal.keptFolders : undefined,
		steps: steps.map((step, index) => ({ type: step.type, paths: stepPaths(step), state: index < journal.cursor ? "done" : index === journal.intent ? "intent" : "pending",
			...ownerCommand(step) })) };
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
function checked(ctx: LocalState, journal: Journal, fn: (policyFd?: number, verify?: () => void) => void) {
	const foldersOnly = (journal.plan.op === "restore-new-sphere-folders" &&
		journal.plan.steps.every((step, index) => index < journal.cursor || step.type === "return-folder")) ||
		(journal.plan.op === "undo-new-sphere" &&
			(journal.cursor >= journal.plan.steps.length || journal.plan.steps.every(step => step.type === "hold-folders")));
	const check = () => {
		for (const entry of journal.plan.access) {
			if (foldersOnly && entry.use === "policy") continue;
			const current = authorize(ctx, entry.path, entry.use);
			const sameChez = current.kind === "chezmoi" && entry.owner.kind === "chezmoi" && equal(current.enrollment, entry.owner.enrollment);
			if (!sameChez && !equal(current, entry.owner)) refuse(`Ownership changed for ${entry.path}`, "Make a new plan", "Open source");
		}
	};
	check();
	const policy = journal.plan.access.find(access => access.use === "policy");
	if (!policy && !journal.request && !foldersOnly) { fn(); return; }
	const lock = `${real(ctx.policy)}.lock`;
	withLock(lock, () => withPolicyLease(lock, policyFd => {
		const verify = () => {
			check();
			if (`${real(ctx.policy)}.lock` !== lock) refuse("The policy link changed");
			if (journal.plan.reach?.item.startsWith("rule:")) requireRuleSupport(os.homedir(), ompProfile());
		};
		verify();
		fn(policyFd, verify);
	}));
}

function tempFor(j: Journal, step: Step, index: number) {
	return path.join(path.dirname(stepPaths(step).at(-1)!), `.kit-write-${j.plan.id}-${index}`);
}

function cleanup(ctx: LocalState, j: Journal) {
	if (j.returnFrom) for (const [index, step] of j.returnFrom.steps.entries()) {
		if (step.type !== "patch" || !step.staged) continue;
		const temp = tempFor(j, step, index);
		if (matches(evidence(temp), step.staged)) { fs.unlinkSync(temp); sync(path.dirname(temp)); }
	}
	let kept: string[] | undefined;
	for (const step of j.plan.steps) {
		if (step.type === "hold-folders") {
			kept ??= [];
			if (exists(step.to) && (holdReferenceConflict(ctx, j, step) || !cleanHeldFolders(step))) kept.push(step.to);
			continue;
		}
		if (step.type !== "retire") continue;
		if (exists(step.tomb) && matches(evidence(step.tomb), step.item)) { fs.rmSync(step.tomb, { recursive: true }); sync(path.dirname(step.tomb)); }
		if (stat(step.stage)?.isDirectory() && fs.readdirSync(step.stage).length === 0) fs.rmdirSync(step.stage);
	}
	if (!kept || equal(kept, j.keptFolders)) return false;
	j.keptFolders = kept;
	return true;
}

function finishParent(ctx: LocalState, j: Journal) {
	if (!j.parent) return;
	const parent = load(ctx, j.parent);
	if (j.plan.op === "restore-new-sphere-folders") {
		if (parent.undo !== j.plan.id) return;
		delete parent.undo;
		if (j.phase === "kept" && parent.phase === "pending") {
			parent.phase = "kept";
			parent.keptFolders = j.keptFolders;
		}
	} else {
		parent.phase = "undone";
		parent.undo = j.plan.id;
	}
	save(journalPath(ctx, parent.plan.id), parent);
}

function recoverDone(ctx: LocalState, j: Journal) {
	checked(ctx, j, () => { if (cleanup(ctx, j)) save(journalPath(ctx, j.plan.id), j); });
	finishParent(ctx, j);
	return show(j);
}

function patchHasPublished(j: Journal, step: Extract<Step, { type: "patch" }>, index: number) {
	if (j.cursor > index) return true;
	if (j.intent !== index) return false;
	if (step.remove && !exists(step.path)) return true;
	if (!step.staged || matches(evidence(tempFor(j, step, index)), step.staged)) return false;
	return !step.reverseText || !exists(step.path) || readText(step.path) !== step.reverseText.text;
}

function execute(ctx: LocalState, j: Journal, fd: number, recheck?: () => void) {
	const file = journalPath(ctx, j.plan.id), persist = () => save(file, j);
	checked(ctx, j, (policyFd, verify) => {
		if (j.plan.op === "undo-new-sphere" && j.cursor < j.plan.steps.length) checkCreatedFolders(ctx, j);
		if (j.plan.op === "restore-new-sphere-folders") {
			for (const step of j.plan.steps.slice(j.cursor)) if (step.type === "return-folder") checkReturnedFolder(step);
			const patch = j.plan.steps[0];
			if (patch?.type === "patch" && !patchHasPublished(j, patch, 0)) {
				const prior = j.returnFrom!;
				const rollback = deploymentRollback(prior.steps, prior);
				if (!rollback) refuse("The source or deployment changed", "Open source");
				const { config, target, before } = rollback.deployment;
				const recorded = recordedLastWrite(config, target);
				if (recorded?.type !== "file" || recorded.contentsSHA256 !== before)
					refuse("The last deployment changed. Keep the disk as it is", "Open source");
				checkedPatch(patch, j.intent === 0);
			}
		}
		if (j.phase === "planned") recheck?.();
		const fds = policyFd === undefined ? [fd] : [fd, policyFd];
		if (j.phase === "planned") for (const step of j.plan.steps) {
			if (step.type === "stow-check") checkStowLinks(step.config, step.links, fds, false);
		}
		j.phase = "pending";
		persist();
		checkpoint("pending");
		while (j.cursor < j.plan.steps.length) {
			const i = j.cursor, step = j.plan.steps[i], resumed = j.intent === i;
			j.intent = i;
			persist();
			checkpoint(`intent:${i}`);
			j.inverse[i] = runStep(step, resumed, tempFor(j, step, i), fds, next => {
				j.plan.steps[i] = next;
				persist();
				checkpoint(`prepared:${i}`);
			}, () => checkpoint(`staged:${i}`));
			const next = j.plan.steps[i + 1];
			const receipt = j.inverse[i];
			if (step.type === "patch" && receipt?.type === "patch" && receipt.deploy && next?.type === "deploy")
				next.expected = receipt.deploy.before;
			const rename = j.plan.refreshRename;
			if (rename?.after === i) {
				const group = j.plan.steps.slice(i + 1, rename.through);
				const move = group.find(row => "from" in row);
				const updated = move && evidence(move.from);
				if (!updated) refuse("The renamed item disappeared before the move");
				for (const row of group) {
					if ("from" in row) row.item = updated;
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
		j.phase = "done";
		persist();
		checkpoint("done");
		if (cleanup(ctx, j)) persist();
	});
	finishParent(ctx, j);
	return show(j);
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
		if (step.type === "move") b.move(step.from, step.to, step.item);
		else b.steps.push(step);
	}
	const reach = j.plan.reach && { ...j.plan.reach, spheres: j.plan.reach.spheres.map(row => ({ ...row, before: row.after, after: row.before })) };
	const undo: Journal = { version: 1, host: ctx.host, plan: { ...j.plan, id, op: `undo-${j.plan.op}`, before: j.plan.after, after: j.plan.before, reach, steps: b.steps, refreshRename: undefined }, phase: "planned", cursor: 0, inverse: [], parent: j.plan.id };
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
	return { folders, source: source?.source };
}

function returnHeld(ctx: LocalState, j: Journal, fd: number) {
	const safe = restorableSetup(j);
	if (!safe) refuse("Finish Undo or keep the disk as it is");
	const steps: Step[] = safe.folders.map(step => ({ type: "return-folder", from: step.to, to: step.from, created: step.folders.at(-1)!.created }));
	if (safe.source) steps.unshift(safe.source);
	const restore: Journal = { ...j, plan: { ...j.plan, op: "restore-new-sphere-folders", steps },
		phase: "planned", cursor: 0, intent: undefined, inverse: [],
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
			if (step.type !== "patch" || !step.staged) continue;
			const temp = tempFor(j, step, index);
			if (matches(evidence(temp), step.staged)) { fs.unlinkSync(temp); sync(path.dirname(temp)); }
		}
		const { steps, ...progress } = j.returnFrom!;
		previous = { ...j, ...progress, plan: { ...j.plan, op: "undo-new-sphere", steps }, returnFrom: undefined };
		save(journalPath(ctx, j.plan.id), previous);
	});
	return previous!;
}

function canKeepReturn(j: Journal) {
	const step = j.plan.steps[0];
	return j.phase === "pending" && step?.type === "patch" && patchHasPublished(j, step, 0);
}

function keepReturnedSource(ctx: LocalState, j: Journal) {
	if (!canKeepReturn(j)) refuse("Finish putting back the folder");
	j.keptFolders = j.plan.steps.flatMap(step => step.type === "return-folder" && exists(step.from) ? [step.from] : []);
	j.phase = "kept";
	save(journalPath(ctx, j.plan.id), j);
	finishParent(ctx, j);
	return show(j);
}

function recoveryView(ctx: LocalState, j: Journal) {
	if ((j.phase === "done" || j.phase === "kept") && j.plan.op === "restore-new-sphere-folders" && j.parent && load(ctx, j.parent).undo === j.plan.id)
		return { ...show(j), phase: "pending", actions: ["finish"] };
	if (j.phase === "done" && j.keptFolders === undefined && j.plan.steps.some(step => step.type === "hold-folders"))
		return { ...show(j), phase: "pending", actions: ["finish"] };
	if (j.phase !== "pending") return { ...show(j), actions: [] };
	const undo = j.undo ? load(ctx, j.undo) : undefined;
	const returnable = restorableSetup(undo ?? j);
	const restoring = (undo ?? j).plan.op === "restore-new-sphere-folders";
	const actions = restoring ? ["finish"] : !undo ? ["finish", "keep"] : undo.phase === "done" ? ["finish Undo"]
		: undo.phase === "kept" ? ["keep"] : ["finish Undo", "keep"];
	if (returnable) return { ...show(j), actions: (returnable.source ? actions : actions.filter(choice => choice !== "keep")).concat("put-back") };
	if (restoring && canCancelReturn(undo ?? j)) actions.push("cancel-put-back");
	if (restoring && canKeepReturn(undo ?? j)) actions.push("keep");
	if (!undo && !restoring && j.plan.op !== "undo-new-sphere" &&
		(j.intent === undefined || j.plan.steps[j.intent].type === "stow-check" || deploymentRollback(j.plan.steps, j))) actions.push("put-back");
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
	if (!j.plan.steps.some(step => step.type === "hold-folders")) return;
	const patch = j.plan.steps.findIndex(step => step.type === "patch" && step.format === "policy");
	const policy = j.plan.steps[patch];
	if (patch >= j.cursor && policy.type === "patch") checkedPatch(policy, j.intent === patch);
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
function deploymentRollback(steps: Step[], progress: Pick<Journal, "cursor" | "intent" | "inverse">) {
	const step = steps[progress.intent ?? progress.cursor], edit = progress.inverse[progress.cursor - 1];
	if (step?.type !== "deploy" || !step.expected || edit?.type !== "patch" || edit.path !== step.source) return undefined;
	if (!stat(step.source)?.isFile() || hash(readBytes(step.source)) !== step.expected) return undefined;
	if (stat(step.target)?.isFile() && hash(readBytes(step.target)) === step.expected) return undefined;
	return { source: { ...edit, deploy: undefined, restoreDigest: step.expected }, deployment: step };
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

export function kitWriteCli<T extends Scan>(args: string[], scanKit: (options?: ScanOptions) => T, project: ProjectKit<T>): number {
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
					"rule-support", "consent prepare", "consent grant REQUEST.json|- --yes", "consent revoke PATH --yes", "consent undo RECEIPT --yes"],
				requests: {
					"move|file-in|replace": ["path", "destination", "name (for a file with multiple items)"],
					"remove|delete": ["path", "name (for a file with multiple items)"],
					"edit|rename": ["path", "name (current item)", "fields (new values)"],
					"deny|lift": ["path", "name (for a file with multiple items)", "list (optional for one sphere)", "spheres"],
					"other-list": ["path", "name (for a file with multiple items)", "list", "action (add or remove; optional)", "spheres"],
					"new-list": ["path", "name (for a file with multiple items)", "list", "restricted (optional)", "spheres"],
					"new-bundle": ["name (in the Kit folder) or destination (absolute path)", "spheres"],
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
		if (command === "rule-support") {
			if (rest.length) refuse("Use kit rule-support");
			const home = os.homedir(), support = ruleProfileSupport(home, profile);
			const { warnings } = selectRulePolicy(readSpheresFile(ctx.policy, home), home, () => support);
			print({ version: KIT_PROTOCOL, ...support, policyWarnings: warnings });
			return support.supported ? 0 : 1;
		}
		const result = withJournal(ctx, fd => {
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
				if (typeof raw.op !== "string" || [raw.fields, raw.expected, raw.expectedPresent].some(value => value !== undefined && !isMap(value)) ||
					[raw.projects, raw.spheres].some(value => value !== undefined && (!Array.isArray(value) || value.some(v => typeof v !== "string")))) refuse("Invalid Kit plan request");
				if (raw.items !== undefined && (!Array.isArray(raw.items) || raw.items.length < 2 || raw.items.length > 24 ||
					!["move", "remove", "file-in", "delete"].includes(raw.op) ||
					raw.items.some(item => !isMap(item) || typeof item.path !== "string" || typeof item.name !== "string" || typeof item.kind !== "string")))
					refuse("Pick two to twenty-four items for a batch move, filing, removal or deletion");
				return show(record(raw as Request));
			}
			if (!["apply", "undo", "recover"].includes(command) || !arg || rest.length > (command === "undo" ? 1 : 2)) refuse("Use kit plan, apply, undo or recover; see kit --help");
			const j = load(ctx, arg);
			operation = j;
			active = arg;
			const beginInverse = () => {
				const undo = inverse(ctx, j);
				return execute(ctx, undo, fd, () => {
					save(journalPath(ctx, undo.plan.id), undo);
					j.undo = undo.plan.id;
					save(journalPath(ctx, j.plan.id), j);
					active = undo.plan.id;
				});
			};
			if (command === "recover" && !yes) return recoveryView(ctx, j);
			if (!yes) refuse(`Review operation ${arg}, then confirm with --yes`);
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
						const request = fresh.op === "new-sphere" ? { ...j.request, reviewFrom: j.plan.id } : j.request;
						if (fresh.op === "new-sphere") compareSetup(fresh, j.plan);
						throw new ChangedDraft(savePlan(fresh, request, j.createdAt, reservation));
					}
				});
			}
			if (command === "undo") {
				if (j.phase === "undone") return show(j);
				if (j.phase !== "done" || j.parent) refuse(`Operation ${arg} is not ready for Undo`);
				if (j.undo) {
					const previous = load(ctx, j.undo);
					active = j.undo;
					if (previous.phase === "pending") refuse(`Undo has an unfinished operation: ${j.undo}`, "Recover Undo");
					if (previous.phase === "done") return recoverDone(ctx, previous);
					if (previous.phase === "planned") return execute(ctx, previous, fd);
				}
				checkBeforeUndo(j);
				return beginInverse();
			}
			if (![undefined, "finish", "put-back", "keep", "cancel-put-back"].includes(choice)) refuse("Use recover ID finish|put-back|keep --yes");
			if (j.phase === "done") return recoverDone(ctx, j);
			if (j.phase === "kept" && j.plan.op === "restore-new-sphere-folders") finishParent(ctx, j);
			if (j.phase !== "pending") return show(j);
			if (j.plan.op === "restore-new-sphere-folders") {
				if (choice === "cancel-put-back") return recoveryView(ctx, cancelReturn(ctx, j));
				if (choice === "keep") return keepReturnedSource(ctx, j);
				return execute(ctx, j, fd);
			}
			if (j.undo) {
				const rollback = load(ctx, j.undo);
				active = rollback.plan.id;
				if (rollback.plan.op === "restore-new-sphere-folders") {
					if (choice === "cancel-put-back") {
						cancelReturn(ctx, rollback);
						return recoveryView(ctx, j);
					}
					if (choice === "keep") keepReturnedSource(ctx, rollback);
					else if (rollback.phase === "done") recoverDone(ctx, rollback);
					else if (rollback.phase === "kept") finishParent(ctx, rollback);
					else execute(ctx, rollback, fd);
					return recoveryView(ctx, load(ctx, arg));
				}
				if (choice === "cancel-put-back") refuse("No folder return is in progress");
				const returnable = restorableSetup(rollback);
				if (returnable) {
					if (choice === "keep" && !returnable.source) refuse("Choose Finish Undo or Put back");
					if (choice === "put-back") {
						returnHeld(ctx, rollback, fd);
						return recoveryView(ctx, load(ctx, arg));
					}
				}
				if (choice === "keep" && rollback.phase !== "done") {
					if (rollback.phase !== "kept") {
						rollback.keptFolders = rollback.plan.steps.flatMap(step => step.type === "hold-folders" && exists(step.to) ? [step.to] : []);
						rollback.phase = "kept"; save(journalPath(ctx, rollback.plan.id), rollback);
						checkpoint("rollback-kept");
					}
					j.keptFolders = rollback.keptFolders;
					j.phase = "kept"; save(journalPath(ctx, j.plan.id), j);
					return show(j);
				}
				if (rollback.phase === "planned" || rollback.phase === "pending") return execute(ctx, rollback, fd);
				if (rollback.phase === "done") return recoverDone(ctx, rollback);
				refuse(`Recovery already stopped in ${rollback.plan.id}`, "Keep the disk as it is", "Open in editor");
			}
			if (choice === "cancel-put-back") refuse("No folder return is in progress");
			if (choice === "keep") {
				const returnable = restorableSetup(j);
				if (returnable && !returnable.source) refuse("Choose Finish Undo or Put back");
				j.phase = "kept";
				j.keptFolders = j.plan.steps.flatMap(step => step.type === "hold-folders" && exists(step.to) ? [step.to] : []);
				save(journalPath(ctx, arg), j);
				return show(j);
			}
			if (choice === "put-back") {
				if (j.plan.op === "undo-new-sphere") return returnHeld(ctx, j, fd);
				if (j.intent !== undefined && j.plan.steps[j.intent].type !== "stow-check") {
					const restore = deploymentRollback(j.plan.steps, j);
					if (!restore) refuse("The current step has an unconfirmed effect; finish it before putting back the completed steps", "Finish", "Keep the disk as it is");
					j.inverse[j.cursor - 1] = restore.source;
				}
				if (j.plan.steps.slice(0, j.cursor).some((step, i) => step.type === "copy" || step.type === "publish" ? j.plan.steps[i + (step.type === "copy" ? 2 : 1)]?.type !== "retire" || j.cursor <= i + (step.type === "copy" ? 2 : 1) : false))
					refuse("Finish the cross-volume move before putting it back", "Finish", "Keep the disk as it is");
				return beginInverse();
			}
			return execute(ctx, j, fd);
		});
		print(flags.includes("--view") ? viewResult(result) : result);
		return 0;
	} catch (error) {
		print({ version: KIT_PROTOCOL, id: active ?? null, refused: error instanceof Error ? error.message : String(error),
			retryable: error instanceof JournalBusy || undefined,
			actions: error instanceof KitRefusal ? error.actions : [], manualEdit: error instanceof CopyListEdit ? error.manualEdit : undefined,
			phase: operation?.phase, consentTarget: error instanceof ConsentRequired ? error.folder : undefined,
			draft: error instanceof ChangedDraft && error.replacement ? flags.includes("--view") ? viewResult(show(error.replacement)) : show(error.replacement) : undefined });
		return 1;
	}
}
