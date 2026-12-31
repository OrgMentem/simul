import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { canonicalPath } from "../anchors";
import { normalize, portablePath } from "../paths";
import { itemDecision, skillMatches, startupRemovalApplies, type Plan as StartupPlan } from "../plan";
import { array, isMap, kitFolderOf, type Raw } from "../spheres-file";
import { createGenerationLease, GENERATION_ID, leaseGeneration, SOURCE_DRAFT_MARKER, SOURCE_RECORD, sourceDenies } from "../source-generation";
import { membership } from "./deny";
import { entries, journalPath, load, save, type Journal } from "./journal";
import { combine, discover, diskSkills, fingerprint, installedName, materialize, script, skillFiles, type Files, type Skill } from "./source-files";
import { descends, fetchSource, FetchFailure, gitFiles, loginConsent, LoginChanged, parseSource, type Ref, type SourceTrack } from "./source-git";
import { importInventory, installAt, type Install } from "./source-import";
import type { Health, SourceDraft, SourceRename } from "./source-plan";
import type { LocalState } from "./owners/index";
import { authorize } from "./owners/index";
import { commitRemoved } from "./kit-git";
import { absolute, equal, errno, evidence, exists, hash, KitRefusal, matches, plainPath, readText, real, refuse, stat, sync, under } from "./engine/disk";
import { compare, get, parseKitJson, value, type Edit, type Key } from "./engine/fields";
import { sourcePolicySteps, sphereStartup, trash, type Scan } from "./engine/plan";
import { checkedPatch, checkSourceMarker, StepBuilder, type Plan, type Step } from "./engine/steps";
import { suggestedSpheres } from "./stack";

const ID = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const DAY = 86_400_000;
const SETTINGS = ["off", "tell", "text", "everything"] as const;
type Setting = typeof SETTINGS[number];
type Resolved = { candidate: string; remote: string; name: string; ref: Ref; commit: string; skills: Skill[]; selected?: string; login: boolean; helpers?: string; archived: boolean; fellBack?: true };
interface Record {
	version: 1; kind: "kit-source"; id: string; name: string; remote: string; ref: Ref; commit: string; cache: string;
	generation: string; skills: string[]; receipt: string; removed?: true; updatedAt?: number; changedFiles?: number;
}
interface Pending {
	/** The record's commit when Check made this: another host can move the record, and the state of this one stays. */
	base: string;
	candidate: string; skills: string[]; changes: number; conflicts: number; rename: boolean; commit: string;
	/** The installed files used to count conflicts, which can change without either commit moving. */
	localDigest?: string;
	force?: true;
	renames?: SourceRename[];
	available?: string[];
}
interface Status {
	setting?: Setting; login?: boolean; helpers?: string; ref?: Ref; checkedAt?: number; health?: Health; pending?: Pending; skipped?: string; seen?: string;
	/** Old generations that stay because this host cannot show that their files are all Kit's. */
	kept?: string[];
	/** Those of them where it found a difference; of the others it knows nothing. */
	changed?: string[];
}
interface Managed { bundle: string; record: Record; status: Status }
interface Notice {
	kind: string; bundle: string; sphere: string | null; urgency: "info" | "review" | "warning"; message: string;
	action: { verb: string; request: Raw; label: string }; name?: string; winner?: string; other?: string;
}
interface Bridge {
	draft(j: Journal): unknown;
	apply(j: Journal): void;
}

function names(input: unknown, label: string) {
	if (!Array.isArray(input) || input.length > 256 || input.some(name => typeof name !== "string" || !name)) refuse(`Choose ${label}`);
	return [...new Set(input)] as string[];
}

function token(input: unknown) {
	if (typeof input !== "string" || !ID.test(input)) refuse("Choose a Kit source or draft from this host");
	return input;
}

/** The change now differs from the source draft the reader saw. */
export class SourceReview extends KitRefusal {
	constructor(readonly replacement: Journal) { super("Something changed since Kit checked this source: review it, then Apply"); }
}

const local = (ctx: LocalState) => path.join(path.dirname(ctx.dir), "kit-sources");
const candidates = (ctx: LocalState) => path.join(local(ctx), "fetches");
const candidateRoot = (ctx: LocalState, id: string) => path.join(candidates(ctx), token(id));
const statusPath = (ctx: LocalState, id: string) => path.join(local(ctx), "status", `${token(id)}.json`);
const marker = (bundle: string) => path.join(bundle, SOURCE_RECORD);
const generationRoot = (bundle: string, generation: string) => path.join(bundle, "generations", generation);

function readOptional<T>(file: string): T | undefined {
	return stat(file) ? parseKitJson(readText(file), "The Kit source state is not valid JSON") as T : undefined;
}

function statusOf(ctx: LocalState, id: string): Status {
	return readOptional<Status>(statusPath(ctx, id)) ?? {};
}

const addedSources = new WeakMap<Scan, Set<string>>();

/**
 * The setting in force. One that nobody chose is Text only just where the journals show that this host added the
 * source: the choices made on that host are not in the Kit folder, so no other host applies by itself. Never saved.
 */
function settingOf(ctx: LocalState, scan: Scan, id: string, { setting }: Status): Setting {
	if (setting) return setting;
	let added = addedSources.get(scan);
	if (!added) {
		added = new Set();
		// An unreadable journal throws here, so it can never make a source Text only.
		// Any phase counts: Kit writes this journal only for an Add that this host drafted.
		for (const { plan } of entries(ctx)) if (plan.source
			&& (plan.op === "source-add" || plan.op === "source-adopt" && !plan.source.previousGeneration)) added.add(plan.source.id);
		addedSources.set(scan, added);
	}
	return added.has(id) ? "text" : "tell";
}

function putStatus(ctx: LocalState, id: string, value: Status) {
	save(plainPath(statusPath(ctx, id)), value);
}

function spaces(ctx: LocalState, scan: Scan) {
	const result = new Set<string>([path.join(local(ctx), "bundles")]);
	if (kitFolderOf(scan.policy, scan.home)) result.add(path.join(ctx.kit, "bundles"));
	return result;
}

function managed(ctx: LocalState, scan: Scan, all = false): Managed[] {
	const bundles = new Set<string>();
	for (const parent of spaces(ctx, scan)) if (stat(parent)?.isDirectory()) {
		for (const name of fs.readdirSync(parent, { withFileTypes: true })) if (name.isDirectory()) bundles.add(path.join(parent, name.name));
	}
	for (const bundle of scan.bundles) bundles.add(canonicalPath(bundle.path));
	const sources: Managed[] = [];
	for (const bundle of bundles) {
		const file = marker(bundle), info = stat(file);
		if (!info?.isFile() || info.size > 64n * 1024n) continue;
		const record = readOptional<Record>(file);
		if (record?.kind !== "kit-source" || record?.version !== 1 || !ID.test(record.id) || !GENERATION_ID.test(record.generation) || record.removed && !all) continue;
		const status = statusOf(ctx, record.id);
		// An update made against another commit can take the source back: it is none until a check makes it again.
		if (status.pending && status.pending.base !== record.commit) {
			// A pending of an earlier Kit names no commit: the next daily check makes it again, not the one a day on.
			if (status.pending.base === undefined) delete status.checkedAt;
			delete status.pending;
			if (status.health?.kind === "ref-moved" || status.health?.kind === "renamed") delete status.health;
		}
		sources.push({ bundle, record, status });
	}
	return sources;
}

function candidate(ctx: LocalState, id: string): Resolved {
	const data = readOptional<Resolved>(path.join(candidateRoot(ctx, id), "candidate.json"));
	if (!data || data.candidate !== id) refuse("Find the skills again; this Git candidate is not available");
	return data;
}

const fetched = (ctx: LocalState, id: string) => !!stat(path.join(candidateRoot(ctx, id), "candidate.json"));

/**
 * The fetch of the installed commit. The record travels with the Kit folder and the fetch stays in the state of the
 * host that made it, so another host gets the commit again, with the checks of Add. Only for a verb that compares.
 */
function accepted(ctx: LocalState, { record, status }: Managed): Resolved {
	if (fetched(ctx, record.cache)) return candidate(ctx, record.cache);
	fs.rmSync(candidateRoot(ctx, record.cache), { recursive: true, force: true });
	try {
		return fetch(ctx, { name: record.name, remote: parseSource(record.remote).remote }, { kind: "commit", name: record.commit },
			consent(status), record.cache, record.ref);
	} catch (error) {
		if (!(error instanceof FetchFailure)) throw error;
		refuse(`Kit cannot get the installed commit of ${record.name}: ${error.message}`);
	}
}

/** The skills that a source's details show. Without its fetch, the installed files say what agents get. */
function shownSkills(ctx: LocalState, { bundle, record }: Managed) {
	if (fetched(ctx, record.cache)) return selectedSkills(candidate(ctx, record.cache), record.skills);
	const folder = path.join(generationRoot(bundle, record.generation), "skills");
	try { return stat(folder) ? liveSkills([], diskSkills(plainPath(folder))) : []; }
	// A damaged source stays listed, so that Remove can reach it.
	catch (error) { if (!(error instanceof KitRefusal)) throw error; return []; }
}

/** The approval that a fetch of this source holds. A grant without one is older than the list and matches none. */
const consent = (status: Status) => status.login ? status.helpers ?? "" : undefined;

/** The approval that a request with `login` names: the mark of the helper list that the user saw. */
function requested(request: Raw) {
	if (request.login !== true) return undefined;
	if (typeof request.helpers !== "string") refuse("Review your Git credential helpers first");
	return request.helpers;
}

function fetch(ctx: LocalState, address: { name: string; remote: string; selected?: string; prefix?: string }, tracking: SourceTrack | undefined, approved: string | undefined,
	id: string = randomUUID(), within?: Ref) {
	fs.mkdirSync(plainPath(candidates(ctx)), { recursive: true, mode: 0o700 });
	const root = candidateRoot(ctx, id), repo = path.join(root, "git");
	fs.mkdirSync(root, { mode: 0o700 });
	try {
		const revision = fetchSource(repo, address.remote, tracking, approved, undefined, undefined, within);
		let { skills } = discover(repo, revision.commit);
		if (address.prefix) {
			const prefix = address.prefix;
			skills = skills.filter(skill => skill.path === prefix || skill.path.startsWith(`${prefix}/`));
			if (!skills.length) refuse("This revision has no skills in the selected folder");
		}
		const selected = address.selected && skills.find(skill => skill.name === address.selected || path.posix.basename(skill.path) === address.selected)?.path;
		if (address.selected && !selected) refuse(`The source does not have the skill ${address.selected}`);
		const result: Resolved = { remote: address.remote, name: address.name, ...revision, candidate: id, skills, login: approved !== undefined, helpers: approved, selected };
		save(path.join(root, "candidate.json"), result);
		return result;
	} catch (error) { fs.rmSync(root, { recursive: true, force: true }); throw error; }
}

function selectedSkills(resolved: Resolved, paths: string[]) {
	return paths.map(file => {
		const skill = resolved.skills.find(skill => skill.path === file);
		if (!skill) refuse(`The source does not have the skill at ${file}`);
		return skill;
	});
}

function contents(ctx: LocalState, resolved: Resolved, skills: Skill[]) {
	const repo = path.join(candidateRoot(ctx, resolved.candidate), "git");
	return skillFiles(repo, gitFiles(repo, resolved.commit), skills);
}

function directSpheres(scan: Scan, bundle: string) {
	return scan.policy.present ? scan.policy.spheres.filter(sphere => sphere.bundles.some(root => canonicalPath(root) === bundle)).map(sphere => sphere.name) : [];
}

function spherePlan(scan: Scan, name: string) {
	return sphereStartup(scan.policy, scan.home, name, file => fs.existsSync(file));
}

export function reachSpheres(scan: Scan, bundle: string) {
	if (!scan.policy.present) return [];
	return scan.policy.spheres.filter(sphere => spherePlan(scan, sphere.name).bundles.includes(bundle)).map(sphere => sphere.name);
}

/** Why a source change has no Undo any more; undefined while it has one. */
export function undoGone(journal: Journal) {
	const draft = journal.plan.source;
	if (!draft) return;
	// Stop using wrote no source file, so updates since then are free to collect the version it left. Its Undo only
	// has to find the source still installed: a removed one gives a sphere nothing.
	if (journal.plan.op === "source-detach") {
		const record = readOptional<Record>(marker(draft.bundle));
		return record && !record.removed ? undefined : "Kit no longer has this source, so there is nothing to use again";
	}
	// The generation that Undo puts back in use: an update's previous one, or the one that Remove let go.
	const needed = journal.plan.op === "source-remove" ? draft.applyGeneration : draft.previousGeneration;
	if (needed && !stat(path.join(generationRoot(draft.bundle, needed), "skills"))?.isDirectory()) return "Kit no longer has the generation for this Undo";
}

export function requireSourceUndo(journal: Journal) {
	const gone = undoGone(journal);
	if (gone) refuse(gone);
	for (const step of journal.inverse) {
		if (step?.type === "patch") checkedPatch(step, false);
		if (step?.type === "source-marker") checkSourceMarker(step);
		if (journal.plan.op !== "source-adopt") continue;
		if (step?.type === "move") {
			if (!matches(evidence(plainPath(step.from)), step.item)) refuse("The recorded skill is missing or changed in the Trash", "Keep the disk as it is");
			if (exists(step.to) || !stat(plainPath(path.dirname(step.to)))?.isDirectory())
				refuse("Kit cannot restore the skill to its original folder", "Keep the disk as it is");
		}
		if (step?.type === "link" && step.create && (exists(step.path) || !stat(plainPath(path.dirname(step.path)))?.isDirectory()))
			refuse("Kit cannot restore an installed skill link", "Keep the disk as it is");
	}
}

function sourceInfo(ctx: LocalState, scan: Scan, source: Managed) {
	const { bundle, record, status } = source;
	const { id, name, remote, commit, receipt, updatedAt, changedFiles } = record;
	const generation = generationRoot(bundle, record.generation), ref = status.ref ?? record.ref;
	const journal = readOptional<Journal>(journalPath(ctx, receipt));
	const pending = status.pending;
	return { id, bundle, name, remote, ref, commit, generation, skills: shownSkills(ctx, source), spheres: reachSpheres(scan, bundle),
		attached: directSpheres(scan, bundle),
		setting: settingOf(ctx, scan, id, status), login: status.login ?? false, checkedAt: status.checkedAt, health: status.health,
		pending: pending && { commit: pending.commit, changes: pending.changes, conflicts: pending.conflicts },
		undo: journal?.phase === "done" && !journal.undo && !journal.closed && !undoGone(journal) ? receipt : undefined,
		log: updatedAt && { at: updatedAt, files: changedFiles, unread: status.seen !== record.generation } };
}

function notices(ctx: LocalState, scan: Scan, sources: Managed[], waiting = false) {
	const pending = new Map<string, Journal>();
	for (const journal of entries(ctx)) {
		const key = journal.plan.source?.id;
		if (journal.phase === "pending" && key && (!pending.has(key) || journal.parent)) pending.set(key, journal);
	}
	const rows: Notice[] = [];
	if (!waiting) for (const { plan } of pending.values()) {
		const { bundle, name } = plan.source!;
		rows.push({ kind: "recovery", bundle, name, sphere: null, urgency: "warning", message: "A source operation needs recovery",
			action: { verb: "recover", request: { id: plan.id }, label: "Recover" } });
	}
	for (const { bundle, record: { id, generation, commit, updatedAt, changedFiles }, status } of sources) {
		if (pending.has(id)) continue;
		const update = status.pending;
		const health = status.health;
		if (update) {
			const kind = update.rename ? "renamed" : update.force ? "ref-moved" : update.conflicts > 0 ? "conflict" : "update";
			const message = kind === "renamed" ? "A chosen skill moved upstream"
				: kind === "ref-moved" ? "The tracked ref no longer descends from the accepted commit"
				: kind === "conflict" ? "Update has local conflicts"
				: update.available?.length ? "New skills available" : "Update available";
			const action = kind === "renamed" ? { verb: "follow", label: "Follow rename" } : { verb: "review", label: "Review update" };
			rows.push({ kind, bundle, sphere: null, urgency: "review", message, action: { ...action, request: { id } } });
		}
		if (waiting) continue;
		for (const name of status.kept ?? []) {
			const folder = generationRoot(bundle, name);
			if (stat(folder)) rows.push({ kind: "kept", bundle, sphere: null, urgency: "warning",
				message: status.changed?.includes(name) ? `Local changes are kept in ${portablePath(folder, scan.home)}`
					: `Kit cannot check an older version, so it keeps it in ${portablePath(folder, scan.home)}`, action: { verb: "open", label: "Source details", request: { id } } });
		}
		if (health && health.kind !== "renamed" && health.kind !== "ref-moved") {
			const { kind, message } = health;
			const action = kind === "archived" || kind === "login-changed" ? { verb: "open", label: "Source details" } : { verb: "check", label: "Check now" };
			rows.push({ kind, bundle, sphere: null, urgency: "warning", message, action: { ...action, request: { id } } });
		}
		if (updatedAt && status.seen !== generation) rows.push({ kind: "updated", bundle, sphere: null, urgency: "info", message: `Updated · ${changedFiles} ${changedFiles === 1 ? "file" : "files"}`,
			action: { verb: "open", label: "Source details", request: { id } } });
	}
	return waiting ? rows : [...rows, ...clashes(scan, sources)];
}

export function waitingUpdates(ctx: LocalState, scan: Scan, roots: readonly string[], sphere: string | null) {
	const attached = new Set(roots);
	const sources = managed(ctx, scan).filter(({ bundle, status }) =>
		attached.has(bundle) && status.pending);
	if (!sources.length) return { count: 0, notices: [] };
	const rows = notices(ctx, scan, sources, true);
	return { count: rows.length, notices: rows.map(row => ({ ...row, sphere })) };
}

function clashes(scan: Scan, sources: Managed[]) {
	const rows: Notice[] = [];
	if (!scan.policy.present || !sources.length) return rows;
	const managed = new Map(sources.map(source => [source.bundle, source.record.id]));
	const scope = new Map<string, { bundle: string; folder: string; global: boolean }[]>();
	const bundles = new Map(scan.bundles.map(bundle => [bundle.path, bundle.kind]));
	for (const item of scan.items) {
		// omp skips a copy that its own file turns off, so it neither wins nor loses a clash.
		if (item.kind !== "skill" || !item.bundle || item.disabled) continue;
		const kind = bundles.get(item.bundle);
		if (kind && kind !== "sphere" && kind !== "global" && kind !== "external" && kind !== "learned") continue;
		const found = scope.get(item.name) ?? [];
		found.push({ bundle: canonicalPath(item.bundle), folder: path.basename(path.dirname(item.path)), global: kind !== "sphere" });
		scope.set(item.name, found);
	}
	for (const { name: sphere } of scan.policy.spheres) {
		const plan = spherePlan(scan, sphere), order = new Map(plan.bundles.map((bundle, i) => [bundle, i]));
		const denied = new Map([...managed].map(([bundle, id]) => [bundle, sourceDenies(scan.policy, id, [sphere])]));
		for (const [name, items] of scope) {
			if (items.length < 2 || plan.sources.remove.some(remove => startupRemovalApplies(remove, "skill", name))) continue;
			const eligible = [...new Set(items.filter(item => (item.global || order.has(item.bundle)) && !denied.get(item.bundle)?.has(item.folder)).map(item => item.bundle))]
				.sort((a, b) => (order.get(a) ?? Infinity) - (order.get(b) ?? Infinity));
			if (eligible.length < 2 || !eligible.some(bundle => managed.has(bundle))) continue;
			const [winner, ...others] = eligible;
			for (const other of others) {
				const bundle = managed.has(other) ? other : winner;
				const id = managed.get(bundle);
				if (!id) continue;
				rows.push({ kind: "clash", bundle, sphere, urgency: "info", name, winner, other,
					message: `${name}: agents load ${path.basename(winner)} first`,
					action: { verb: "clash", request: { id, sphere, name, winner: other }, label: `Use ${path.basename(other)}` } });
			}
		}
	}
	return rows;
}

function approvedSpheres(scan: Scan, requested: unknown) {
	const scopes = names(requested, "spheres");
	if (!scopes.length) refuse("Choose at least one sphere");
	for (const name of scopes) if (!scan.policy.present || !scan.policy.spheres.some(sphere => sphere.name === name)) refuse(`No such sphere: ${name}`);
	return scopes;
}

function attachments(ctx: LocalState, scan: Scan, id: string, bundle: string, spheres: string[], add: boolean) {
	if (!scan.policy.present) refuse("Configure spheres before attaching a source");
	const edits: Edit[] = [];
	for (const name of spheres) {
		const keys: Key[] = ["spheres", { sphere: name }, "bundles"];
		const members = add ? [portablePath(bundle, scan.home)] : array(get(scan.policy.raw, keys).value).filter((p): p is string =>
			typeof p === "string" && canonicalPath(normalize(p, scan.home) ?? p) === bundle);
		for (const member of members) {
			const edit = membership(scan.policy.raw, keys, member, add);
			if (edit) edits.push(edit);
		}
	}
	return edits.length ? sourcePolicySteps(ctx, scan, id, edits, { kind: "bundle", key: bundle })
		: { steps: [], access: [], warnings: [], routine: [], policy: scan.policy };
}

/**
 * What an Add source or a Use in does beyond the skills and spheres it named: a script or an executable file reaching
 * new agents, a sphere that gets the source without being ticked (a linked sphere), and, in each sphere that gets a
 * skill, another bundle that loads the same skill name or a list, an omp setting or a source deny that keeps it off.
 * Policy warnings that only restate the write are none. An empty list lets Kit apply at once; Undo takes it back.
 * `fresh`: the skill paths this write adds to a bundle that spheres already use (all of them for a new bundle).
 * `leaving`: the folder of an install that Move to Kit takes away, so it is no other copy.
 */
function sourceSurprises(scan: Scan, policy: Scan["policy"], id: string, folder: string, chosen: Skill[], files: Files, fresh: Set<string>,
	ticked: string[], policySteps: { warnings: string[]; routine: string[] }, leaving?: string) {
	const out = policySteps.warnings.filter(warning => !policySteps.routine.includes(warning));
	const skills = liveSkills(chosen, files);
	const bundle = canonicalPath(folder);
	const after = { ...scan, policy }, before = new Set(reachSpheres(scan, bundle)), reach = reachSpheres(after, bundle);
	const widened = reach.some(sphere => !before.has(sphere));
	for (const skill of skills) if (widened || fresh.has(skill.path)) for (const file of skill.files) {
		if (file.script) out.push(`${skill.name} has a script: ${file.path}`);
		else if (file.mode === "100755") out.push(`${skill.name} has an executable file: ${file.path}`);
	}
	if (!policy.present) return out;
	const kinds = new Map(scan.bundles.map(row => [row.path, row.kind]));
	const loaded = new Map(skills.map(skill => [skill.name, installedName(files.get(`${skill.name}/SKILL.md`), skill.name)]));
	for (const sphere of reach) {
		if (!before.has(sphere) && !ticked.includes(sphere)) out.push(`${sphere} gets this source too`);
		const plan = spherePlan(after, sphere), order = new Set(plan.bundles), denied = sourceDenies(policy, id, [sphere]);
		for (const skill of skills) {
			if (before.has(sphere) && !fresh.has(skill.path)) continue;
			const name = loaded.get(skill.name);
			if (!name) { out.push(`${sphere}: ${skill.name} is off in its file`); continue; }
			if (denied.has(skill.name)) { out.push(`${sphere}: ${name} stays off for this source`); continue; }
			const off = skillOff(policy, plan, name, scan.baseline);
			if (off) { out.push(`${sphere}: ${off}`); continue; }
			const others = new Set<string>();
			for (const item of scan.items) {
				if (item.kind !== "skill" || item.name !== name || !item.bundle || item.disabled || leaving && under(item.path, leaving)) continue;
				const other = canonicalPath(item.bundle), kind = kinds.get(item.bundle);
				if (other === bundle || kind === "shelf" || kind === "sphere" && !order.has(other)) continue;
				others.add(other);
			}
			for (const other of others) out.push(`${sphere}: ${name} also loads from ${path.basename(other)}`);
		}
	}
	return out;
}

/**
 * Stop using: the spheres file without the source in `spheres`, and what that does beyond the gesture. A chosen sphere
 * that keeps the source (through another sphere), a sphere outside `shown` that loses it with them, and in a sphere
 * that loses it another copy of one of its skills that agents get in its place (its name and bundle change).
 */
function detachPlan(ctx: LocalState, scan: Scan, id: string, sourceId: string, bundle: string, generation: string, spheres: string[], shown = spheres) {
	// The installed generation as it is on disk, local additions included: one of them can hide another copy too.
	// Its skills go by the names agents load them under (front matter, else the folder). Its proof makes Apply
	// refuse a later change, as for Use in.
	const live = path.join(generationRoot(bundle, generation), "skills"), files = diskSkills(plainPath(live));
	const proof: Step = { type: "source-proof", path: live, digest: fingerprint(files) };
	// A local copy can share a loaded name with a folder the sphere denies.
	const names = new Map<string, string[]>();
	// omp opens <folder>/SKILL.md, which a case-insensitive volume also finds as skill.md: ask the volume.
	for (const [key, file] of files) {
		const slash = key.indexOf("/");
		const folder = key.slice(0, slash);
		if (slash < 1 || key.slice(slash + 1).toLowerCase() !== "skill.md") continue;
		const name = installedName(file, folder);
		if (!name || !fs.existsSync(path.join(live, folder, "SKILL.md"))) continue;
		const folders = names.get(name);
		if (folders) folders.push(folder);
		else names.set(name, [folder]);
	}
	const policy = attachments(ctx, scan, id, bundle, spheres, false);
	const next = { ...scan, policy: policy.policy }, before = reachSpheres(scan, bundle), after = reachSpheres(next, bundle);
	const surprises = policy.warnings.filter(warning => !policy.routine.includes(warning));
	for (const name of before) {
		if (spheres.includes(name) && after.includes(name)) surprises.push(`${name} still gets this source through another sphere`);
		else if (!shown.includes(name) && !after.includes(name)) surprises.push(`${name} loses this source too`);
	}
	const kinds = new Map(scan.bundles.map(row => [row.path, row.kind]));
	for (const sphere of before) {
		if (after.includes(sphere) || !policy.policy.present) continue;
		const plan = spherePlan(next, sphere), order = new Set(plan.bundles), denied = sourceDenies(scan.policy, sourceId, [sphere]);
		for (const item of scan.items) {
			if (item.kind !== "skill" || !item.bundle || item.disabled) continue;
			if (!names.get(item.name)?.some(folder => !denied.has(folder)) || skillOff(scan.policy, plan, item.name, scan.baseline)) continue;
			const other = canonicalPath(item.bundle), kind = kinds.get(item.bundle);
			if (other === bundle || kind === "shelf" || kind === "sphere" && !order.has(other)) continue;
			surprises.push(`${sphere}: ${item.name} loads from ${path.basename(other)} instead`);
		}
	}
	return { steps: [proof, ...policy.steps], access: policy.access, warnings: policy.warnings, before, after, files, names, surprises: [...new Set(surprises)] };
}

/** The files of the installed generation that differ from the accepted commit: edited, added or removed here. */
function localChanges(ctx: LocalState, source: Managed, files: Files) {
	const base = accepted(ctx, source);
	const upstream = contents(ctx, base, selectedSkills(base, source.record.skills));
	if (fingerprint(files) === fingerprint(upstream)) return [];
	return [...new Set([...files.keys(), ...upstream.keys()])].filter(key => {
		const here = files.get(key), there = upstream.get(key);
		return !here || !there || here.mode !== there.mode || !here.bytes.equals(there.bytes);
	}).sort();
}

/**
 * Remove source: it leaves every sphere that attaches it, and Kit marks it removed; its files stay, so Undo puts it
 * back as it was. Beyond that gesture: a sphere outside `shown` (the spheres its details showed) that loses it, a
 * sphere that still gets it, another copy of one of its skills that takes its place, and local edits or additions.
 */
function removePlan(ctx: LocalState, scan: Scan, id: string, source: Managed, shown: string[] | undefined) {
	const { bundle, record } = source;
	const direct = directSpheres(scan, bundle);
	const mark: Step = { type: "patch", path: marker(bundle), format: "json", edits: [{ keys: ["removed"], before: { present: false }, after: value(true) }] };
	// A damaged source still goes, after its draft says why Kit cannot check it.
	if (!stat(path.join(generationRoot(bundle, record.generation), "skills"))?.isDirectory()) {
		const policy = attachments(ctx, scan, id, bundle, direct, false);
		return { steps: [...policy.steps, mark], access: policy.access, warnings: policy.warnings, before: reachSpheres(scan, bundle),
			surprises: ["The installed files are missing"], loses: [] };
	}
	const detach = detachPlan(ctx, scan, id, record.id, bundle, record.generation, direct, shown ?? direct);
	const surprises = [...detach.surprises];
	for (const name of detach.after) if (!direct.includes(name)) surprises.push(`${name} still gets this source through another sphere`);
	// Offline, or with the commit gone upstream, the files still prove what goes; only local changes stay unknown.
	try {
		const changed = localChanges(ctx, source, detach.files);
		if (changed.length) surprises.push(`Local changes in ${changed.slice(0, 3).join(", ")}${changed.length > 3 ? ` and ${changed.length - 3} more` : ""}`);
	} catch (error) {
		if (!(error instanceof KitRefusal || error instanceof FetchFailure)) throw error;
		surprises.push("Kit cannot compare the installed files with their Git commit");
	}
	// What each sphere that loses the source had of it: a skill that a list or omp setting keeps off there is no loss.
	const loses = !scan.policy.present ? [] : detach.before.filter(sphere => !detach.after.includes(sphere)).flatMap(sphere => {
		const plan = spherePlan(scan, sphere), denied = sourceDenies(scan.policy, record.id, [sphere]);
		let items = 0;
		for (const [name, folders] of detach.names)
			if (folders.some(folder => !denied.has(folder)) && !skillOff(scan.policy, plan, name, scan.baseline)) items++;
		return items ? [{ sphere, items }] : [];
	});
	return { steps: [...detach.steps, mark], access: detach.access, warnings: detach.warnings, before: detach.before, surprises: [...new Set(surprises)], loses };
}

/** What keeps skill `name` off in a sphere's startup plan, from the sphere's `settings` block and its lists alike:
 * its omp settings (the sphere's and, with `baseline`, the user's global config) or a list. Undefined when the skill loads. */
function skillOff(policy: Scan["policy"], plan: StartupPlan, name: string, baseline?: Scan["baseline"]) {
	const setting = (key: "skills.ignoredSkills" | "disabledExtensions") => [...array(plan.writes.find(write => write.id === key)?.value), ...baseline?.[key] ?? []];
	if (setting("skills.ignoredSkills").some(pattern => typeof pattern === "string" && skillMatches(pattern, name))
		|| setting("disabledExtensions").includes(`skill:${name}`)
		|| plan.sources.remove.some(remove => startupRemovalApplies(remove, "skill", name))) return `omp settings turn ${name} off`;
	if (!itemDecision(policy, plan.allow, plan.deny, { kind: "skill", id: name }).open) return `a list turns ${name} off`;
}

/** The spheres whose sessions get skill `name`: each must load `bundle` (none: a folder every session reads), keep the
 * skill on, and not deny it for the Kit source `id`. */
function skillSpheres(scan: Scan, name: string, bundle?: string, id?: string) {
	const policy = scan.policy;
	if (!policy.present) return [];
	return policy.spheres.filter(({ name: sphere }) => {
		const plan = spherePlan(scan, sphere);
		return (!bundle || plan.bundles.includes(bundle)) && !(id && sourceDenies(policy, id, [sphere]).has(name)) && !skillOff(policy, plan, name, scan.baseline);
	}).map(sphere => sphere.name);
}

/** The spheres that get a skills CLI install now: through the folder that holds the scan's copy of it, or, for a
 * project install, the spheres whose projects folder holds that project. Move to Kit starts with these ticked. */
function installSpheres(scan: Scan, install: Omit<Install, "entry" | "links">) {
	if (!install.path || !scan.policy.present) return [];
	if (install.scope === "project") {
		const project = path.dirname(install.lock);
		return scan.policy.spheres.filter(sphere => sphere.projects_folder && under(project, sphere.projects_folder)).map(sphere => sphere.name);
	}
	const folder = real(install.path);
	const item = scan.items.find(item => item.kind === "skill" && real(path.dirname(item.path)) === folder);
	const kind = item && scan.bundles.find(bundle => bundle.path === item.bundle)?.kind;
	if (!item || !kind || !["sphere", "global", "external", "learned"].includes(kind)) return [];
	return skillSpheres(scan, item.name, kind === "sphere" ? canonicalPath(item.bundle!) : undefined);
}

/** The skills as their files on disk hold them: a local generation can differ from the upstream metadata (a file
 * added or made executable by hand, a skill folder added beside the chosen ones). */
function liveSkills(skills: Skill[], files: Files): Skill[] {
	const byName = new Map(skills.map(skill => [skill.name, { ...skill, files: [] as Skill["files"] }]));
	for (const [key, file] of files) {
		const cut = key.indexOf("/");
		if (cut < 0) continue;
		const name = key.slice(0, cut), rel = key.slice(cut + 1);
		let skill = byName.get(name);
		if (!skill) byName.set(name, skill = { name, path: name, files: [] });
		skill.files.push({ path: rel, mode: file.mode, script: script(rel, file.mode) });
	}
	return [...byName.values()];
}

function store(ctx: LocalState, op: string, id: string, source: SourceDraft, steps: Step[], access: Plan["access"] = [], warnings: string[] = [],
	surprises?: string[], loses?: Plan["loses"]) {
	const plan: Plan = { version: 1, id, op: `source-${op}`, access, warnings, steps, before: source.before, after: source.commit, source,
		...(surprises && { surprises }), ...(loses?.length && { loses }) };
	const journal: Journal = { version: 1, host: ctx.host, plan, phase: "planned", cursor: 0, inverse: [], effect: hash(JSON.stringify(plan)), createdAt: Date.now() };
	save(journalPath(ctx, id), journal);
	return journal;
}

function stage(bundle: string, generation: string, files: Parameters<typeof materialize>[1]) {
	const root = generationRoot(bundle, generation), skills = path.join(root, "skills");
	fs.mkdirSync(plainPath(path.dirname(root)), { recursive: true, mode: 0o700 });
	fs.mkdirSync(root, { mode: 0o700 });
	try {
		fs.mkdirSync(skills, { mode: 0o700 });
		materialize(skills, files);
		createGenerationLease(root);
		sync(root);
		sync(path.dirname(root));
		return { type: "source-proof", path: skills, digest: fingerprint(files) } as const;
	} catch (error) { fs.rmSync(root, { recursive: true, force: true }); throw error; }
}

function sourceLabel(id: string, bundle: string, { name, remote, ref, commit }: Resolved | Record, spheres: string[], skills: Skill[]): SourceDraft {
	return { id, bundle, name, remote, ref, commit, spheres, skills, files: [], unresolved: 0 };
}

function startAdd(ctx: LocalState, scan: Scan, resolved: Resolved, paths: string[], spheres: string[], from?: Install & { path: string }) {
	if (!paths.length) refuse("Choose at least one skill");
	const previous = managed(ctx, scan).find(source => source.record.remote === resolved.remote);
	const older = [...entries(ctx)].filter(j => j.plan.source?.remote === resolved.remote && holdsDraft(j));
	if (previous && (!from || previous.record.commit !== resolved.commit) ||
		older.some(j => (j.phase === "pending" || j.parent) && (j.plan.source!.id === previous?.record.id || ["source-add", "source-adopt"].includes(j.plan.op))))
		refuse("This Git source already has a bundle or an open draft");
	const id = previous?.record.id ?? randomUUID(), receipt = randomUUID();
	const parent = kitFolderOf(scan.policy, scan.home) ? path.join(ctx.kit, "bundles") : path.join(local(ctx), "bundles");
	const bundle = previous?.bundle ?? plainPath(path.join(parent, `${resolved.name}-${id.slice(0, 8)}`));
	if (!previous && exists(bundle)) refuse(`A bundle already exists: ${bundle}`);
	const chosen = selectedSkills(resolved, paths);
	const oldPaths = previous?.record.skills ?? [];
	const allPaths = [...new Set([...oldPaths, ...paths])];
	const source = sourceLabel(id, bundle, previous?.record ?? resolved, [...new Set([...reachSpheres(scan, bundle), ...spheres])], selectedSkills(resolved, allPaths));
	const policy = attachments(ctx, scan, receipt, bundle, spheres, true);
	const storeAccess = !previous && parent.startsWith(`${ctx.kit}/`) ? [{ use: "create" as const, path: bundle, owner: authorize(ctx, bundle, "create") }] : [];
	let files = contents(ctx, resolved, chosen);
	const generation = `${resolved.commit}-${receipt}`;
	const record: Record = { ...previous?.record, version: 1, kind: "kit-source", id, name: source.name, remote: source.remote, ref: source.ref,
		commit: resolved.commit, cache: resolved.candidate, generation, skills: allPaths, receipt };
	const steps = new StepBuilder();
	if (from) {
		source.original = from.path;
		verifyInstall(from.path, chosen[0].name, files);
		const t = trash(from.path, receipt, new Date());
		const original = evidence(plainPath(from.path));
		if (!original) refuse("The CLI's skill copy no longer exists");
		for (const link of from.links) steps.steps.push({ type: "link", path: link.path, target: link.target, create: false });
		if (t.info) {
			steps.mkdir(path.dirname(t.info));
			steps.steps.push({ type: "file", path: t.info, text: t.text, create: true });
		}
		steps.move(from.path, t.target, original);
		steps.steps.push({ type: "patch", path: plainPath(from.lock), format: "json", edits: [{ keys: ["skills", from.name], before: value(from.entry), after: { present: false } }] });
	}
	const proofs: Step[] = [];
	let publish: Step;
	if (previous) {
		source.previousGeneration = previous.record.generation;
		const old = path.join(generationRoot(bundle, previous.record.generation), "skills"), localFiles = diskSkills(old);
		proofs.push({ type: "source-proof", path: old, digest: fingerprint(localFiles) });
		const added = new Set(chosen.filter(skill => !oldPaths.includes(skill.path)).map(skill => skill.name));
		const existing = new Set<string>();
		for (const key of localFiles.keys()) existing.add(key.split("/")[0].normalize("NFC").toLowerCase());
		for (const name of added) if (existing.has(name.normalize("NFC").toLowerCase())) refuse(`This bundle already has a skill named ${name}`);
		for (const [key, file] of files) if (added.has(key.split("/")[0])) localFiles.set(key, file);
		files = localFiles;
		const edits = ["cache", "generation", "skills", "receipt"].flatMap((key): Edit[] => {
			const keys = [key], before = get(previous.record as unknown as Raw, keys), after = get(record as unknown as Raw, keys);
			return compare(before, after) ? [] : [{ keys, before, after }];
		});
		publish = { type: "patch", path: marker(bundle), format: "json", edits };
	} else {
		fs.mkdirSync(path.dirname(bundle), { recursive: true, mode: 0o700 });
		fs.mkdirSync(bundle, { mode: 0o700 });
		fs.closeSync(fs.openSync(path.join(bundle, SOURCE_DRAFT_MARKER), "wx", 0o600));
		publish = { type: "source-marker", path: marker(bundle), text: JSON.stringify(record) + "\n", create: true };
	}
	const proof = stage(bundle, generation, files);
	source.generation = generation;
	source.candidate = resolved.candidate;
	if (!previous && (resolved.login || resolved.archived)) putStatus(ctx, id, { login: resolved.login || undefined, helpers: resolved.helpers,
		...(resolved.archived && { health: { kind: "archived", message: "GitHub archived this repository" } }) });
	// Move to Kit always drafts: it moves the original install to the Trash. The check reads the files this
	// generation holds, the local ones of an installed source included.
	const fresh = paths.filter(file => !oldPaths.includes(file));
	const surprises = sourceSurprises(scan, policy.policy, id, bundle, source.skills, files, new Set(fresh), spheres, policy, from?.path);
	if (from) {
		// Move to Kit always drafts. Its draft names an existing source it joins, and each sphere that loses the skill or
		// gets it without being ticked.
		const name = chosen[0].name, key = canonicalPath(bundle), before = installSpheres(scan, from);
		const reach = skillSpheres({ ...scan, policy: policy.policy }, name, key, id), used = new Set(previous ? reachSpheres(scan, key) : []);
		const lose = before.filter(sphere => !reach.includes(sphere));
		const gain = reach.filter(sphere => used.has(sphere) && !before.includes(sphere) && !spheres.includes(sphere));
		surprises.unshift(...previous ? [`Joins the ${previous.record.name} source`] : [],
			...lose.length ? [`${lose.join(", ")} ${lose.length === 1 ? "loses" : "lose"} ${name}`] : [],
			...gain.length ? [`${gain.join(", ")} ${gain.length === 1 ? "gets" : "get"} ${name} too`] : []);
	} else source.direct = { spheres, fresh };
	// Only a gesture whose own input passed replaces the drafts before it.
	closeDrafts(ctx, older);
	return store(ctx, from ? "adopt" : "add", receipt, source, [...proofs, proof, ...steps.steps, publish, ...policy.steps], [...storeAccess, ...policy.access],
		policy.warnings, surprises);
}

function verifyInstall(folder: string, skill: string, files: Parameters<typeof materialize>[1]) {
	const original = diskSkills(folder);
	const expected = [...files].filter(([name]) => !name.split("/").slice(1).some((part, i, parts) => part === "metadata.json" ||
		i < parts.length - 1 && [".git", "__pycache__", "__pypackages__"].includes(part)));
	if (original.size !== expected.length || expected.some(([name, file]) => {
		const installed = original.get(name.slice(skill.length + 1));
		return !installed || installed.mode !== file.mode || !installed.bytes.equals(file.bytes);
	})) refuse("The installed skill differs from the recorded Git commit", "Review the installed files");
}

function holdsDraft(j: Journal) {
	return j.phase === "pending" || j.phase === "planned" && !j.closed && Date.now() - (j.createdAt ?? 0) < DAY;
}

function openDrafts(ctx: LocalState, id: string) {
	return [...entries(ctx)].filter(j => j.plan.source?.id === id && holdsDraft(j));
}

/**
 * A draft that nobody applied holds its source for a day, also when its reply was lost and no page can close it, so a
 * new gesture closes it. An Apply holds the same lock as the gesture, so none is under way; a page that still shows
 * the draft gets "closed" from its Apply.
 */
function closeDrafts(ctx: LocalState, drafts: Journal[]) {
	for (const j of drafts) if (j.phase === "planned" && !j.parent) close(ctx, j);
}

function close(ctx: LocalState, j: Journal) {
	if (j.phase !== "planned" || j.parent || !j.plan.source) refuse("Recover the pending source operation instead");
	j.closed = true;
	save(journalPath(ctx, j.plan.id), j);
	const { bundle, generation, candidate } = j.plan.source;
	// Never the generation the source is installed as, whichever journal names it.
	if (generation && readOptional<Record>(marker(bundle))?.generation !== generation) {
		const dir = generationRoot(bundle, generation), fd = leaseGeneration(dir, true);
		if (fd !== undefined) {
			try { fs.rmSync(dir, { recursive: true }); sync(path.dirname(dir)); } finally { fs.closeSync(fd); }
		}
	}
	if (candidate) fs.rmSync(path.join(candidateRoot(ctx, candidate), "review", j.plan.id), { recursive: true, force: true });
}

function inspectUpdate(ctx: LocalState, source: Managed, next: Resolved) {
	const installed = accepted(ctx, source), old = selectedSkills(installed, source.record.skills);
	const replacements = new Map<string, string>();
	const renames: SourceRename[] = [];
	let missing = false;
	const used = new Set<string>();
	let beforeTree: Map<string, string> | undefined, afterTree: Map<string, string> | undefined;
	const treeIds = (res: Resolved) => new Map(gitFiles(path.join(candidateRoot(ctx, res.candidate), "git"), res.commit)
		.map(row => [row.path, `${row.mode}:${row.oid}`]));
	for (const skill of old) {
		let hit = next.skills.find(value => value.path === skill.path && value.name === skill.name);
		if (!hit) {
			const available = next.skills.filter(value => !used.has(value.path) && value.path !== skill.path);
			const sameName = available.filter(value => value.name === skill.name);
			if (sameName.length === 1) hit = sameName[0];
			else {
				beforeTree ??= treeIds(installed);
				afterTree ??= treeIds(next);
				const signature = (tree: Map<string, string>, entry: Skill) => entry.files.map(file => [file.path, tree.get(path.posix.join(entry.path, file.path))]);
				const previous = signature(beforeTree, skill);
				const identical = available.filter(entry => equal(signature(afterTree!, entry), previous));
				if (identical.length === 1) hit = identical[0];
			}
			if (!hit) {
				hit = next.skills.find(value => value.path === skill.path);
				missing ||= !hit;
			}
		}
		if (hit) {
			replacements.set(skill.path, hit.path);
			used.add(hit.path);
			if (hit.path !== skill.path) renames.push({ from: skill.name, to: hit.name, fromPath: skill.path, toPath: hit.path });
		}
	}
	const previousPaths = new Set(installed.skills.map(skill => skill.path));
	const available = next.skills.filter(skill => !used.has(skill.path) && !previousPaths.has(skill.path)).map(skill => skill.path);
	return { paths: [...replacements.values()], renames, missing, available };
}

interface MergedUpdate {
	files: Files; changes: SourceDraft["files"]; textOnly: boolean; unresolved: number;
	skills: Skill[]; before: string; digest: string;
}

function localUpdate({ bundle, record }: Managed) {
	const before = path.join(generationRoot(bundle, record.generation), "skills");
	let local: Files;
	try { local = diskSkills(plainPath(before)); }
	catch (error) {
		// A missing generation or a file lost during the walk stops this source, not the daily batch.
		const code = errno(error);
		if (code !== "ENOENT" && code !== "ENOTDIR" && code !== "EACCES" && code !== "EPERM") throw error;
		refuse(`Kit cannot read the installed skills of ${record.name}: ${before}`);
	}
	return { before, local, digest: fingerprint(local) };
}

function mergeUpdate(ctx: LocalState, source: Managed, next: Resolved, paths: string[], receipt: string, choices: Raw,
	showSides: boolean, { before, local, digest } = localUpdate(source), reviewed?: Journal): MergedUpdate {
	// A choice such as Take theirs must not discard an edit made after the reader saw Mine.
	if (reviewed && !reviewed.plan.steps.some(step => step.type === "source-proof" && step.path === before && step.digest === digest))
		refuse("The source files changed; close the draft and review the update again");
	const installed = accepted(ctx, source), old = selectedSkills(installed, source.record.skills);
	const base = contents(ctx, installed, old), skills = selectedSkills(next, paths);
	const scratch = path.join(candidateRoot(ctx, next.candidate), "review", receipt);
	const merge = combine(base, local, contents(ctx, next, skills), scratch, choices, showSides);
	return { ...merge, skills, before, digest };
}

function draftUpdate(ctx: LocalState, scan: Scan, source: Managed, next: Resolved, choices: Raw, additions: string[],
	{ prepared, reviewed }: { prepared?: { receipt: string; merge: MergedUpdate }; reviewed?: Journal }) {
	const { record, bundle, status } = source;
	const receipt = prepared?.receipt ?? randomUUID();
	// Move to Kit can add a skill while an update waits, so the waiting update's own skill list can be short.
	const current = inspectUpdate(ctx, source, next);
	const paths = [...current.paths, ...additions];
	const update = prepared?.merge ?? mergeUpdate(ctx, source, next, paths, receipt, choices, true, localUpdate(source), reviewed);
	const view = sourceLabel(record.id, bundle, next, reachSpheres(scan, bundle), update.skills);
	view.renames = current.renames.length ? current.renames : undefined;
	view.available = current.available.length ? selectedSkills(next, current.available) : undefined;
	view.additions = additions;
	if (prepared) view.auto = true;
	const generation = `${next.commit}-${receipt}`;
	Object.assign(view, { before: record.commit, files: update.changes, unresolved: update.unresolved, health: status.health,
		generation: update.unresolved ? undefined : generation, previousGeneration: record.generation, candidate: next.candidate });
	const nextRecord: Partial<Record> = { commit: next.commit, generation, cache: next.candidate, skills: paths, receipt,
		updatedAt: Date.now(), changedFiles: update.changes.length };
	const edits = Object.entries(nextRecord).flatMap(([key, after]): Edit[] => {
		const keys = [key], before = get(record as unknown as Raw, keys), next = value(after);
		return compare(before, next) ? [] : [{ keys, before, after: next }];
	});
	// Even an unresolved draft records the local files its conflict choices will replace.
	const steps: Step[] = [{ type: "source-proof", path: update.before, digest: update.digest }];
	if (!update.unresolved) steps.push(stage(bundle, generation, update.files), { type: "patch", path: marker(bundle), format: "json", edits });
	return store(ctx, "update", receipt, view, steps);
}

/** Move to Kit moves the install away, so its draft must name each link to it: one made since would dangle, and Undo
 * would not own it. The steps already prove the links that the draft names. */
function checkInstallLinks({ plan }: Journal, home: string) {
	const reviewed = new Map<string, string>();
	let install: Install | undefined;
	for (const step of plan.steps) {
		if (step.type === "link" && !step.create) reviewed.set(step.path, step.target);
		if (step.type !== "patch" || step.format !== "json") continue;
		// The lock's entry is at skills.NAME; a source record's own `skills` is a list.
		const [key, name] = step.edits[0]?.keys ?? [];
		if (key === "skills" && typeof name === "string") install = installAt(step.path, home, name);
	}
	if (!install || install.path !== plan.source!.original || install.links.length !== reviewed.size
		|| install.links.some(link => reviewed.get(link.path) !== link.target))
		refuse("The links to the installed skill changed; make a new adoption draft");
}

export function checkSourcePlan(ctx: LocalState, journal: Journal, scan: Scan) {
	const draft = journal.plan.source!;
	if (!holdsDraft(journal)) refuse("This source draft is closed or expired");
	if (draft.unresolved) refuse("Choose how to resolve each file conflict");
	const generation = readOptional<Record>(marker(draft.bundle));
	const expectedGeneration = draft.applyGeneration ?? draft.previousGeneration;
	if (journal.plan.op === "source-add" || journal.plan.op === "source-adopt" && !draft.previousGeneration) {
		if (generation) refuse("The source bundle already exists");
	} else if (generation?.id !== draft.id || generation.commit !== (draft.before ?? draft.commit) || generation.removed ||
		expectedGeneration && generation.generation !== expectedGeneration) refuse("The source changed; make a new draft");
	if (journal.plan.op === "source-update") {
		const status = statusOf(ctx, draft.id);
		if (status.pending?.candidate !== draft.candidate || status.skipped === draft.commit) refuse("The source candidate changed; review it again");
		if (!equal(draft.spheres, reachSpheres(scan, draft.bundle))) refuse("The spheres that use this source changed; review it again");
	}
	if (journal.plan.op === "source-attach") {
		const attached = new Set(reachSpheres(scan, draft.bundle));
		if (draft.attachSpheres?.some(name => attached.has(name))) refuse("A chosen sphere already uses this source");
	}
	if (journal.plan.op === "source-detach" || journal.plan.op === "source-remove") {
		// Under the lock, against the spheres file and the files as they are now: a sphere linked since, a copy that
		// takes the source's place, or an edit of its files makes a new draft to review.
		if (!draft.applyGeneration) refuse("The source changed; make a new draft");
		let fresh;
		if (journal.plan.op === "source-detach") {
			const direct = new Set(directSpheres(scan, draft.bundle)), chosen = draft.detachSpheres ?? [];
			if (chosen.some(name => !direct.has(name))) refuse("A chosen sphere no longer uses this source");
			const detach = detachPlan(ctx, scan, journal.plan.id, draft.id, draft.bundle, draft.applyGeneration, chosen);
			fresh = { ...detach, spheres: detach.after };
		} else {
			const source = managed(ctx, scan).find(source => source.record.id === draft.id);
			if (!source) refuse("The source changed; make a new draft");
			const remove = removePlan(ctx, scan, journal.plan.id, source, draft.shown);
			fresh = { ...remove, spheres: remove.before };
		}
		// A write or a proof that differs (a file edited, a list changed) makes the new draft too, though it reads the same.
		if (!equal(fresh.spheres, draft.spheres) || !equal(fresh.surprises, journal.plan.surprises ?? [])
			|| "loses" in fresh && !equal(fresh.loses, journal.plan.loses ?? [])
			|| !equal(JSON.parse(JSON.stringify(fresh.steps)), journal.plan.steps)) {
			// The new draft writes what its review shows: its own policy steps, access and warnings.
			draft.spheres = fresh.spheres;
			journal.plan.surprises = fresh.surprises;
			Object.assign(journal.plan, { steps: fresh.steps, access: fresh.access, warnings: fresh.warnings, loses: "loses" in fresh && fresh.loses.length ? fresh.loses : undefined });
			journal.effect = hash(JSON.stringify(journal.plan));
			save(journalPath(ctx, journal.plan.id), journal);
			throw new SourceReview(journal);
		}
	}
	let installed: Files | undefined;
	for (const step of journal.plan.steps) {
		if (step.type === "source-proof") {
			const files = diskSkills(plainPath(step.path));
			if (fingerprint(files) !== step.digest) refuse("The source files changed; make a new draft");
			if (draft.direct) installed = files;
		}
		if (step.type === "patch") checkedPatch(step, false);
		if (journal.plan.op === "source-adopt" && (step.type === "move" || step.type === "copy") && !matches(evidence(step.from), step.item))
			refuse("The installed skill changed; make a new adoption draft");
		if (journal.plan.op === "source-adopt" && step.type === "link" && (stat(step.path)?.isSymbolicLink() !== true || fs.readlinkSync(step.path) !== step.target))
			refuse("An installed skill link changed; make a new adoption draft");
	}
	if (journal.plan.op === "source-adopt") checkInstallLinks(journal, scan.home);
	// A linked sphere or an ignored skill can change again after the first review.
	const direct = draft.direct;
	if (direct) {
		if (!installed) refuse("The source changed; make a new draft");
		const policy = attachments(ctx, scan, journal.plan.id, draft.bundle, direct.spheres, true);
		const surprises = sourceSurprises(scan, policy.policy, draft.id, draft.bundle, draft.skills, installed, new Set(direct.fresh),
			direct.spheres, policy);
		// Git and the installed tree can list a folder and a similarly named file in different orders.
		if (!equal(surprises, journal.plan.surprises) && !equal(surprises.toSorted(), journal.plan.surprises?.toSorted())) {
			journal.plan.surprises = surprises;
			journal.effect = hash(JSON.stringify(journal.plan));
			save(journalPath(ctx, journal.plan.id), journal);
			throw new SourceReview(journal);
		}
	}
}

export function settleSource(ctx: LocalState, j: Journal) {
	if (j.plan.op !== "undo-source-update" && j.plan.op !== "source-update") return;
	const draft = j.plan.source!;
	const status = statusOf(ctx, draft.id);
	const current = status.pending?.candidate === draft.candidate;
	if (current) {
		delete status.pending;
		dropPendingHealth(status);
	}
	if (j.plan.op === "undo-source-update") status.skipped = draft.commit;
	putStatus(ctx, draft.id, status);
}

/** The warnings about a waiting update: they go when the person applies or skips it. */
function dropPendingHealth(status: Status) {
	if (status.health?.kind === "ref-moved" || status.health?.kind === "renamed" || status.health?.kind === "check-refused") delete status.health;
}

function collect(ctx: LocalState, source: Managed) {
	const { bundle, record: { id, generation, receipt } } = source;
	const parent = path.join(bundle, "generations");
	if (!stat(parent)?.isDirectory()) return;
	const keep = new Set<string>([generation]);
	const installed = new Map<string, Set<string>>();
	for (const journal of entries(ctx)) {
		const draft = journal.plan.source;
		if (draft?.id !== id) continue;
		// What Kit installed in a generation: the files it staged, or the edited ones that a done update merged into the next.
		if (!journal.parent) for (const name of [draft.generation, journal.phase === "done" ? draft.previousGeneration : undefined]) {
			if (!name) continue;
			const skills = path.join(generationRoot(bundle, name), "skills");
			for (const step of journal.plan.steps) if (step.type === "source-proof" && step.path === skills)
				installed.set(name, (installed.get(name) ?? new Set()).add(step.digest));
		}
		if (!(journal.plan.id === receipt || journal.phase === "pending" || journal.phase === "planned" && !journal.closed && !journal.parent)) continue;
		if (draft.generation) keep.add(draft.generation);
		if (draft.previousGeneration) keep.add(draft.previousGeneration);
	}
	const removed: string[] = [], kept: string[] = [], changed: string[] = [];
	const status = statusOf(ctx, id), known = new Set(status.kept);
	for (const name of fs.readdirSync(plainPath(parent))) {
		if (keep.has(name) || !GENERATION_ID.test(name)) continue;
		// Once kept it stays until the user deletes it. One not yet known to differ is compared again where this host has
		// its proof: an older Kit saved only the names.
		if (known.has(name)) {
			kept.push(name);
			const digests = installed.get(name);
			if (status.changed?.includes(name) || digests && difference(path.join(parent, name), digests) === "changed") changed.push(name);
			continue;
		}
		const old = path.join(parent, name), fd = leaseGeneration(old, true);
		if (fd === undefined) continue;
		try {
			const found = difference(old, installed.get(name));
			if (found === "none") { fs.rmSync(old, { recursive: true }); sync(parent); removed.push(old); continue; }
			kept.push(name);
			if (found === "changed") changed.push(name);
		} finally { fs.closeSync(fd); }
	}
	if (!equal(kept, status.kept ?? []) || !equal(changed, status.changed ?? [])) putStatus(ctx, id, { ...status, kept: kept.length ? kept : undefined,
		changed: changed.length ? changed : undefined });
	// Kit's own removal is no outside change: the Kit folder's history records it.
	if (removed.length) commitRemoved(ctx, removed, `Kit: remove old generations of ${source.record.name}\n`);
}

/** Whether a generation differs from what Kit installed, by the digests its journals recorded. Without a proof, as for
 * a version that another host installed, the answer is "unknown".
 * What a session or the Finder leaves there is no edit: a view of links, a Python cache, a `.DS_Store`. */
function difference(root: string, digests: Set<string> | undefined): "none" | "changed" | "unknown" {
	try {
		if (fs.readdirSync(root, { withFileTypes: true }).some(row => row.name !== "skills" && row.name !== ".lease" && row.name !== ".DS_Store"
			// scopedSourceSkills writes these for a sphere that denies a skill; a stopped write leaves the `.view-` one.
			&& !(/^(?:view-[0-9a-f]{64}|\.view-[0-9a-f-]{36})$/.test(row.name) && row.isDirectory()
				&& fs.readdirSync(path.join(root, row.name), { withFileTypes: true }).every(link => link.isSymbolicLink())))) return "changed";
		const skills = path.join(root, "skills");
		if (!exists(skills)) return "none";
		if (!digests) return "unknown";
		const files = diskSkills(skills);
		if (digests.has(fingerprint(files))) return "none";
		let dropped = false;
		for (const file of files.keys()) if (path.basename(file) === ".DS_Store" || /(?:^|\/)__pycache__\/.*\.pyc$/.test(file))
			dropped = files.delete(file);
		return dropped && digests.has(fingerprint(files)) ? "none" : "changed";
	} catch { return "unknown"; }
}

function collectFetches(ctx: LocalState, scan: Scan) {
	const dir = candidates(ctx);
	if (!stat(dir)?.isDirectory()) return;
	const used = new Set<string>();
	for (const { record, status } of managed(ctx, scan, true)) {
		used.add(record.cache);
		if (status.pending) used.add(status.pending.candidate);
	}
	for (const j of entries(ctx)) {
		const source = j.plan.source;
		if (!source) continue;
		// An Undo that was saved and never started is no draft: its generation is the installed one.
		if (j.phase === "planned" && !j.parent && !j.closed && !holdsDraft(j)) close(ctx, j);
		if (source.candidate && (holdsDraft(j) || source.generation && stat(generationRoot(source.bundle, source.generation))?.isDirectory()))
			used.add(source.candidate);
	}
	for (const bucket of fs.readdirSync(dir, { withFileTypes: true })) {
		if (!bucket.isDirectory() || !ID.test(bucket.name) || used.has(bucket.name)) continue;
		const root = candidateRoot(ctx, bucket.name);
		if (Date.now() - fs.statSync(root).mtimeMs > DAY) fs.rmSync(plainPath(root), { recursive: true });
	}
}

function check(ctx: LocalState, scan: Scan, source: Managed, bridge: Bridge, manual: boolean) {
	const { record, status } = source, ref = status.ref ?? record.ref;
	const priorHealth = status.health;
	const drafts = openDrafts(ctx, record.id);
	// A Check applies its own draft under the lock that made it: one still planned was left by a stopped run.
	closeDrafts(ctx, drafts.filter(j => j.plan.source!.auto));
	if (status.setting === "off" || drafts.some(j => !j.closed) || !manual && Date.now() - (status.checkedAt ?? 0) < DAY) return false;
	status.checkedAt = Date.now();
	let next: Resolved;
	try { next = fetch(ctx, record, ref, consent(status)); }
	catch (error) {
		if (!(error instanceof FetchFailure)) throw error;
		status.health = { kind: error instanceof LoginChanged ? "login-changed" : "unreachable", message: error.message };
		putStatus(ctx, record.id, status);
		return true;
	}
	const root = candidateRoot(ctx, next.candidate);
	let keep = false;
	try {
		status.health = next.archived ? { kind: "archived", message: "GitHub archived this repository" } : undefined;
		const waiting = status.pending?.commit === next.commit ? status.pending : undefined;
		const snapshot = waiting && localUpdate(source);
		if (next.commit === record.commit) delete status.pending;
		else if (!waiting || waiting.localDigest !== snapshot!.digest) {
			// Upstream moved on from the waiting commit: never offer what it withdrew, also when it went back to a skipped one.
			// The old one goes only once the new commit is read: a refusal of the new commit keeps it on offer.
			if (status.skipped === next.commit) delete status.pending;
			else {
				const { paths, renames, missing, available } = inspectUpdate(ctx, source, next);
				const renamed = renames.length > 0;
				const force = !descends(path.join(root, "git"), record.commit, next.commit);
				if (force) status.health = { kind: "ref-moved", message: "The tracked ref no longer descends from the accepted commit" };
				if (renamed) status.health = { kind: "renamed", message: "A chosen skill moved upstream" };
				const receipt = randomUUID(), merge = mergeUpdate(ctx, source, next, paths, receipt, {}, false, snapshot);
				if (merge.changes.length || renamed || missing || force || available.length) {
					status.pending = { base: record.commit, candidate: next.candidate, commit: next.commit, skills: paths, rename: renamed,
						force: force ? true : undefined,
						renames: renamed ? renames : undefined, available: available.length ? available : undefined,
						changes: merge.changes.length, conflicts: merge.unresolved, localDigest: merge.digest };
					putStatus(ctx, record.id, status);
					keep = true;
					// Recounting conflicts on a waiting commit never approves it.
					if (!waiting && !renamed && !force && !available.length && !merge.unresolved && (status.setting === "everything" || merge.textOnly && !missing && settingOf(ctx, scan, record.id, status) === "text")) {
						const draft = draftUpdate(ctx, scan, source, next, {}, [], { prepared: { receipt, merge } });
						bridge.apply(draft);
						delete status.pending;
					}
				} else delete status.pending;
			}
		} else {
			// Restore a lost fetch without applying a commit that already waits for review.
			if (!fetched(ctx, waiting.candidate) || !stat(path.join(candidateRoot(ctx, waiting.candidate), "git"))?.isDirectory()) {
				waiting.candidate = next.candidate;
				keep = true;
			}
			if (priorHealth?.kind === "ref-moved" || priorHealth?.kind === "renamed") status.health = priorHealth;
		}
		putStatus(ctx, record.id, status);
		return true;
	} finally { if (!keep) fs.rmSync(root, { recursive: true, force: true }); }
}

function list(ctx: LocalState, scan: Scan, sources: Managed[], projects: string[] = []) {
	const scope = scan.policy.present ? scan.policy.spheres : [];
	const roots = new Set(projects);
	for (const sphere of scope) if (sphere.projects_folder) roots.add(sphere.projects_folder);
	return { sources: sources.map(source => sourceInfo(ctx, scan, source)), notices: notices(ctx, scan, sources), spheres: scope.map(sphere => sphere.name),
		imports: importInventory(scan.home, roots).map(({ entry: _entry, links: _links, skill: _skill, ...record }) => ({ ...record, spheres: installSpheres(scan, record) })) };
}

export function sourceCommand(ctx: LocalState, scan: Scan, verb: string, request: Raw, bridge: Bridge) {
	if (verb === "resolve") {
		const source = parseSource(request.input);
		const hint = request.sourceHint;
		let track: SourceTrack | undefined = source.wanted;
		if (hint !== undefined) {
			if (track !== undefined || source.prefix || source.selected || !source.remote.startsWith("https://github.com/") ||
				!isMap(hint) || typeof hint.tag !== "string" || !/^v\d+\.\d+\.\d+(?:[-+][\w.-]+)?$/.test(hint.tag) ||
				typeof hint.prefix !== "string" || hint.prefix.length > 512 || hint.prefix.split("/").some(part => !/^\.?[\w-][\w.-]*$/.test(part)))
				refuse("The reviewed source hint is not valid");
			track = { kind: "prefer-tag", name: hint.tag };
			source.prefix = hint.prefix;
		}
		const resolved = fetch(ctx, source, track, requested(request));
		const tags = resolved.skills.filter(skill => !resolved.selected || resolved.selected === skill.path).flatMap(skill => skill.stacks ?? []);
		// A remote that Kit already has is no new source: Add offers Use in for its spheres instead.
		const known = managed(ctx, scan).find(source => source.record.remote === resolved.remote);
		return { ...resolved, suggestedSpheres: suggestedSpheres(scan, resolved.remote, tags), ...(known && { existing: known.record.id }) };
	}
	// The consent sheet of a new source names an address; the sheet of a known one names its ID.
	if (verb === "helpers" && request.id === undefined) return loginConsent(parseSource(request.input).remote);
	if (verb === "close") { close(ctx, load(ctx, token(request.draft))); return { closed: true }; }
	const sources = managed(ctx, scan);
	if (verb === "list") return list(ctx, scan, sources, request.projects === undefined ? [] : names(request.projects, "projects"));
	if (verb === "add") return { draft: bridge.draft(startAdd(ctx, scan, candidate(ctx, token(request.candidate)), names(request.skills, "skills"), approvedSpheres(scan, request.spheres))) };
	if (verb === "adopt") {
		const install = installAt(absolute(request.lock), scan.home, typeof request.name === "string" ? request.name : "");
		const address = parseSource(install.remote), resolved = fetch(ctx, address, install.commit, requested(request));
		const skills = resolved.skills.filter(skill => skill.path === install.skill || !install.skill && skill.name === install.name);
		if (skills.length !== 1) refuse("The lock does not identify one skill at the recorded commit");
		return { draft: bridge.draft(startAdd(ctx, scan, resolved, [skills[0].path], approvedSpheres(scan, request.spheres), install)) };
	}
	const chosen = request.id === undefined && verb === "check" ? undefined : sources.find(source => source.record.id === token(request.id));
	if (!chosen && !(verb === "check" && request.id === undefined)) refuse("Kit cannot find the selected source");
	if (verb === "check") {
		const checked: string[] = [], skipped: string[] = [];
		const queue = chosen ? [chosen] : sources.toSorted((a, b) =>
			(a.status.checkedAt ?? 0) - (b.status.checkedAt ?? 0) || a.bundle.localeCompare(b.bundle));
		for (const source of queue) {
			try {
				((chosen || checked.length < 4) && check(ctx, scan, source, bridge, !!chosen) ? checked : skipped).push(source.record.id);
			} catch (error) {
				if (chosen || !(error instanceof KitRefusal || error instanceof SyntaxError)) throw error;
				source.status.health = { kind: "check-refused", message: error instanceof KitRefusal ? error.message : "Kit could not read source data" };
				putStatus(ctx, source.record.id, source.status);
				checked.push(source.record.id);
			}
			const current = readOptional<Record>(marker(source.bundle));
			if (current) collect(ctx, { ...source, record: current });
		}
		if (!chosen) collectFetches(ctx, scan);
		const refreshed = managed(ctx, scan);
		return { checked, skipped, sources: refreshed.map(source => sourceInfo(ctx, scan, source)), notices: notices(ctx, scan, refreshed) };
	}
	const source = chosen!, { record, status, bundle } = source;
	if (request.generation !== undefined && request.generation !== generationRoot(bundle, record.generation))
		refuse("The source changed; check its details again");
	const active = openDrafts(ctx, record.id);
	if (verb === "helpers") return loginConsent(parseSource(record.remote).remote);
	const saveInfo = () => { putStatus(ctx, record.id, status); return { source: sourceInfo(ctx, scan, source) }; };
	if (verb === "configure") {
		if (request.setting !== undefined) {
			if (!SETTINGS.includes(request.setting as Setting)) refuse("Choose Off, Tell me, Text only, or Everything");
			status.setting = request.setting as Setting;
		}
		if (request.login !== undefined) {
			if (typeof request.login !== "boolean") refuse("Choose whether to use your Git login");
			if (request.login && requested(request) !== loginConsent(parseSource(record.remote).remote).approve)
				refuse("Your Git credential helpers changed. Review them again.");
			status.login = request.login;
			status.helpers = requested(request);
			if (status.health?.kind === "login-changed") {
				delete status.health;
				delete status.checkedAt;
			}
		}
		return saveInfo();
	}
	if (verb === "open") { status.seen = record.generation; return saveInfo(); }
	if (active.some(j => j.phase === "pending")) refuse("Recover the pending source operation first", "Recover");
	if (verb === "pin") {
		if (request.ref !== undefined && typeof request.ref !== "string") refuse("Choose a Git ref");
		const ref = request.ref && fetch(ctx, record, request.ref, consent(status));
		status.ref = ref ? ref.ref : { kind: "commit", name: record.commit };
		if (ref) fs.rmSync(candidateRoot(ctx, ref.candidate), { recursive: true, force: true });
		closeDrafts(ctx, active);
		delete status.pending;
		dropPendingHealth(status);
		delete status.skipped;
		delete status.checkedAt;
		return saveInfo();
	}
	let previous: Journal | undefined;
	for (const j of active) if (j.plan.op === "source-update" && (!previous || (j.createdAt ?? 0) > (previous.createdAt ?? 0))) previous = j;
	if (request.draft !== undefined && (!previous || previous.plan.id !== request.draft
		|| previous.plan.source?.previousGeneration !== record.generation || previous.plan.source?.candidate !== status.pending?.candidate))
		refuse("This update changed; close the draft and review the update again");
	if (verb === "skip") {
		if (status.pending) status.skipped = status.pending.commit;
		delete status.pending;
		dropPendingHealth(status);
		for (const j of active) if (j.plan.op === "source-update") close(ctx, j);
		return saveInfo();
	}
	if (verb === "review" || verb === "follow") {
		const pending = status.pending;
		if (!pending || verb === "follow" && !pending.rename) refuse("This source has no matching update");
		if (request.choices !== undefined && (!isMap(request.choices) || Object.values(request.choices).some(choice => choice !== "mine" && choice !== "theirs")))
			refuse("Choose Keep mine or Take theirs for each conflict");
		const additions = request.additions === undefined ? previous?.plan.source?.additions ?? [] : names(request.additions, "new skills");
		if (additions.some(file => !pending.available?.includes(file))) refuse("Choose from the new skills in this update");
		const reviewed = request.draft !== undefined || request.choices !== undefined ? previous : undefined;
		const draft = draftUpdate(ctx, scan, source, candidate(ctx, pending.candidate), request.choices as Raw ?? {}, additions, { reviewed });
		closeDrafts(ctx, active);
		return { draft: bridge.draft(draft) };
	}
	const receipt = randomUUID(), view = sourceLabel(record.id, bundle, record, reachSpheres(scan, bundle), shownSkills(ctx, source));
	if (verb === "attach") {
		const spheres = approvedSpheres(scan, request.spheres);
		if (spheres.some(name => view.spheres.includes(name))) refuse("A chosen sphere already uses this source");
		const policy = attachments(ctx, scan, receipt, bundle, spheres, true);
		view.spheres.push(...spheres);
		view.attachSpheres = spheres;
		view.applyGeneration = record.generation;
		// The installed generation as it is on disk, local edits included; its proof makes Apply refuse a later change.
		const live = path.join(generationRoot(bundle, record.generation), "skills"), files = diskSkills(plainPath(live));
		const proof: Step = { type: "source-proof", path: live, digest: fingerprint(files) };
		const surprises = sourceSurprises(scan, policy.policy, record.id, bundle, view.skills, files, new Set(), spheres, policy);
		view.direct = { spheres, fresh: [] };
		closeDrafts(ctx, active);
		return { draft: bridge.draft(store(ctx, "attach", receipt, view, [proof, ...policy.steps], policy.access, policy.warnings, surprises)) };
	}
	if (verb === "detach") {
		// Stop using: the source leaves the `bundles` of the chosen spheres.
		const spheres = approvedSpheres(scan, request.spheres), direct = directSpheres(scan, bundle);
		for (const name of spheres) if (!direct.includes(name))
			refuse(view.spheres.includes(name) ? `${name} gets this source through another sphere` : `${name} does not use this source`);
		const detach = detachPlan(ctx, scan, receipt, record.id, bundle, record.generation, spheres);
		view.detachSpheres = spheres;
		view.spheres = detach.after;
		view.applyGeneration = record.generation;
		closeDrafts(ctx, active);
		return { draft: bridge.draft(store(ctx, "detach", receipt, view, detach.steps, detach.access, detach.warnings, detach.surprises)) };
	}
	if (verb === "remove") {
		view.shown = request.spheres === undefined ? undefined : names(request.spheres, "spheres");
		const remove = removePlan(ctx, scan, receipt, source, view.shown);
		view.spheres = remove.before;
		view.applyGeneration = record.generation;
		closeDrafts(ctx, active);
		return { draft: bridge.draft(store(ctx, "remove", receipt, view, remove.steps, remove.access, remove.warnings, remove.surprises, remove.loses)) };
	}
	if (verb === "clash") {
		const notice = clashes(scan, sources).find(row => row.bundle === bundle && row.sphere === request.sphere && row.name === request.name && row.other === request.winner);
		if (!notice || !notice.sphere || !scan.policy.present) refuse("This skill clash changed; check the Kit row again");
		const keys: Key[] = ["spheres", { sphere: notice.sphere }, "bundles"];
		const before = get(scan.policy.raw, keys), paths = array(before.value);
		const index = (bundle: string | undefined) => paths.findIndex(file => typeof file === "string" && canonicalPath(normalize(file, scan.home) ?? file) === bundle);
		const first = index(notice.winner), second = index(notice.other);
		let policy;
		if (first >= 0 && second > first) {
			const reordered = paths.slice();
			reordered.splice(first, 0, ...reordered.splice(second, 1));
			policy = sourcePolicySteps(ctx, scan, receipt, [{ keys, before, after: value(reordered) }], { kind: "bundle", key: bundle });
		} else {
			const before = spherePlan(scan, notice.sphere).bundles;
			const winner = before.indexOf(notice.other!);
			const displaced = new Set(before.slice(0, winner < 0 ? before.length : winner));
			const losing = scan.items.filter(item => item.kind === "skill" && !item.disabled && item.name === notice.name && item.bundle && displaced.has(canonicalPath(item.bundle)));
			const edits: Edit[] = [];
			for (const item of losing) {
				const source = sources.find(row => row.bundle === canonicalPath(item.bundle!));
				if (!source) refuse("This sphere cannot change the order of these bundle skills");
				const keys = ["editors", "simul", "source_skill_denies", source.record.id, notice.sphere];
				const edit = membership(scan.policy.raw, keys, path.basename(path.dirname(item.path)), true, [0, 1, 2, 3]);
				if (edit) edits.push(edit);
			}
			if (!edits.length) refuse("This sphere cannot reorder these attachments directly");
			policy = sourcePolicySteps(ctx, scan, receipt, edits, { kind: "kit", key: bundle });
		}
		view.spheres = [notice.sphere];
		closeDrafts(ctx, active);
		return { draft: bridge.draft(store(ctx, "clash", receipt, view, policy.steps, policy.access, policy.warnings)) };
	}
	refuse("Use kit source list|resolve|add|adopt|attach|detach|check|configure|helpers|pin|remove|skip|review|follow|clash|open|close");
}
