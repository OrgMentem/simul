import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { anchorsOfCanonical, canonicalPath, canonicalSpheresFile, projectFacts } from "../../anchors";
import { parseSpheresFile, isMap, kitFolderOf, NAME_RE, splitItem, startOnly, sphereFolders, projectsFolderOf, projectBundleScope, type ItemKind, type SpheresFile, type Raw } from "../../spheres-file";
import { normalize, portablePath } from "../../paths";
import { starPattern, which } from "../../which";
import { basedOn, breakBasedOn, bundleSources, hasBasedOnPolicy, isInheritedField, prepareBasedOn, recordSphereCreations, relinkBasedOn, resolveBasedOn, sphereCreations, stageBasedOn, type Adjustment } from "../../based-on";
import { EMPTY_SPHERES_FILE } from "../../edit";
import { itemDecision, itemMatches, planStartup, skillMatches, startupRemoval, startupRemovalApplies, type Plan as StartupPlan, type StartupSource } from "../../plan";
import { authorize, ConsentRequired, type LocalState, type Owner } from "../owners/index";
import { allowEdits, allowEffects, CopyListEdit, draftPolicy, listEdits, listReach, membership, projectDenyGrows, requireProjectDenySupport, requireRuleSupport, type DenyRequest, type ListChange, type ListImpact, type ListReach } from "../deny";
import { RULE_ITEMS, ruleOverlayProblem, ruleProfileSupport, selectRulePolicy } from "../deny-policy";
import { lastWrite, managed, moveSource, plainEntry } from "../owners/chezmoi";
import { checkStowLinks, type StowLink } from "../owners/stow";
import { absolute, equal, evidence, exists, FieldRefusal, hash, KitRefusal, nodeId, plainPath, readBytes, readText, real, refuse, stat, tree, under, type NodeEvidence } from "./disk";
import { checkRuleEdit, compare, document, get, patch, validField, value, type Edit, type Format, type Value } from "./fields";
import { folderReferences } from "./folders";
import { policyFootprint, policySphereIds, stepPaths, StepBuilder, type Access, type PatternChange, type Plan, type PolicyGuard, type RuntimeScope, type SphereReach, type SourceChange, type SourceOrder, type SourceScope, type StartupFilters, type Step } from "./steps";
import { load } from "../journal";
import type { WorkerResult, WorkerRow } from "../discovery-worker";
import { adoptFolder, claimOwner, linkExisting, setupFolder } from "./folder-plan";
import { checkHostOwners, ChezmoiOwnerRefusal, deployedLink, type HostOwnerCheck } from "../scan-owners";
import type { KitBundle, KitItem } from "../types";
import { profileConfig, projectKit, type ItemSettings } from "../scan";
import { offSettings } from "../project-sources";
import { managedSourceAt } from "../../source-generation";
import { refusePlaintextWrites, scanBlobs } from "../secrets";
import { PlaintextSecret } from "../secret-steps";
import { snapshotOf } from "../kit-git";
import { SNAPSHOT } from "../policy-image";
import { duplicateKey, parseWriterJson } from "../../json-text";

/** Refuse spheres file text with a secret the scan finds, before a draft or a response holds any of it. `file` keeps
 * its `.json` name so the scan also decodes the JSON (a `\u005f` escape inside a token); `commit` names a snapshot. */
export function refuseSecret(file: string, text: string, commit?: string) {
	const [hit] = scanBlobs([{ path: file, text }]);
	if (hit) throw new PlaintextSecret({ ...hit, ...(commit && { commit }) });
}

type Bundle = Pick<KitBundle, "path" | "kind" | "managedSource" | "ownSphere">;

export type Item = KitItem;
export interface Scan { home: string; agentDir: string; policy: SpheresFile; bundles: Bundle[]; items: Item[]; baseline?: ItemSettings }
export interface ScanOptions { policy?: SpheresFile; items?: Item[]; chezmoi?: false }
export interface FileProjection { scan: Scan; access: Access[]; steps: Step[] }
export interface ProjectKit<T extends Scan> {
	(scan: T, project: string, plannedDirs?: ReadonlySet<string>, files?: FileProjection, forecast?: "folder" | "init"): {
		plan: Pick<StartupPlan, "bundles" | "spheres" | "allow" | "deny" | "sources" | "startupSources">;
		filters: StartupFilters;
		items: Item[];
		discovery?: WorkerResult;
		unchecked?: string;
	};
	prepare?(scan: T, folders: string[], files?: FileProjection): void;
	/** Check several scans' folders at once; a later `prepare` with the same scan, folders and files reuses the result. */
	prepareAll?(groups: { scan: T; folders: string[]; files?: FileProjection }[]): void;
}
type ItemRef = { path?: string; name?: string; kind?: string };
export interface Request extends Raw, DenyRequest, ItemRef {
	destination?: string; projectFolder?: string; createFolder?: true; fields?: Raw; expected?: Raw; expectedPresent?: Raw; projects?: string[]; items?: ItemRef[]; replace?: true;
	/** The first start of a project: the bundles to add to its folder's entry, and the ones to take off it. */
	newProject?: true; destinations?: string[]; without?: string[];
	alsoUse?: boolean;
	learnedSphere?: string;
	/** The page saw another skill of this name where omp looked: compare what loads, whatever the edit. */
	checkLoads?: true;
}

export class ClaimedProjectsFolder extends Error {
	constructor(readonly sphere: string, folder: string) {
		super(`A sphere already uses ${folder}`);
	}
}
const absent: Value = { present: false };
const allowedMoves = ["skill", "agent", "rule", "command", "mcp"];

/** The item the request names. Its spelling decides first: bundles that link to one file (a bundle's `skills`
 * folder linked into a source repo, and another bundle that links to that skill) give several items one real path.
 * The real path finds the item only when no item has the spelling. */
function itemAt(scan: Scan, request: Request) {
	const file = absolute(request.path);
	const candidates = scan.items.filter(item => (request.name === undefined || request.name === item.name) &&
		(request.kind === undefined || item.kind === request.kind));
	const spelled = candidates.filter(item => path.resolve(item.path) === file);
	const target = real(file);
	const found = spelled.length ? spelled : candidates.filter(item => real(item.path) === target);
	if (found.length === 0) refuse(`No Kit item at ${request.path}`);
	if (found.length > 1) refuse(`Several Kit items share ${request.path}: ${found.map(item => item.path).join(", ")}`);
	return found[0];
}
function itemRoot(item: Item) {
	const file = absolute(item.path);
	return item.kind === "skill" && path.basename(file) === "SKILL.md" ? path.dirname(file) : file;
}
/** The draft for the items that reach the changed item's file through a link: an edit changes them too, and a move
 * or a delete takes the file away from them. After a rename (`next` at a new path), an item stays only when its folder
 * is the renamed item's folder through a link; a link to the item's own folder breaks, and the scan keeps a broken
 * link as an item with no description. */
function previewAliases(p: Planner, scan: Scan, item: Item, next?: Item) {
	const file = real(item.path), parent = real(path.dirname(itemRoot(item)));
	for (const alias of scan.items) {
		const at = p.preview.indexOf(alias);
		if (alias === item || at < 0 || alias.kind !== item.kind || alias.name !== item.name || real(alias.path) !== file) continue;
		const root = itemRoot(alias);
		if (next && (next.path === item.path || real(path.dirname(root)) === parent)) {
			const to = next.path === item.path ? alias.path : path.join(path.dirname(root), path.basename(itemRoot(next)), path.relative(root, alias.path));
			p.preview.splice(at, 1, { ...alias, path: to, name: next.name, description: next.description, tokens: next.tokens });
			p.warnings.add(`${alias.path} links to the same file and changes too`);
		} else if (item.kind !== "mcp" && deployedLink(root)) {
			const name = item.kind === "skill" ? path.basename(root) : path.parse(root).name;
			p.preview.splice(at, 1, { kind: alias.kind, name, path: alias.path, bundle: alias.bundle, owner: alias.owner });
			p.warnings.add(`The link ${root} to this ${item.kind} breaks`);
		} else {
			p.preview.splice(at, 1);
			p.warnings.add(`${alias.path} links to this ${item.kind} and loses it`);
		}
	}
}
function bundleAt(scan: Scan, item: Item, op: string) {
	const bundle = scan.bundles.find(bundle => bundle.path === item.bundle);
	// Apply rebuilds the plan from a fresh scan. A new lock or link overrides an earlier grant.
	if (item.owner?.kind === "skills-cli" || item.owner?.link || (bundle?.kind === "external" && item.owner?.kind === "unknown"))
		refuse(item.owner.reason ?? "Kit cannot verify the owner", "Open source");
	const external = bundle?.kind === "external" && ["move", "remove", "replace", "delete"].includes(op);
	if (!bundle || (!external && !["sphere", "global", "learned", "shelf"].includes(bundle.kind)) || !under(item.path, bundle.path))
		refuse(`${item.name} is managed elsewhere`, "Open source", "Ask an agent");
	if (bundle.managedSource) refuse("Kit manages this skill through its Git source", "Open source");
	if (!allowedMoves.includes(item.kind)) refuse(`Kit cannot move or edit ${item.kind} items`, "Open source");
	return bundle;
}
function destination(scan: Scan, file: unknown, shelf = false) {
	const root = absolute(file);
	const bundle = scan.bundles.find(b => b.path === root);
	if (shelf) {
		if (bundle?.kind !== "shelf") refuse(`Select a Shelf in Kit: ${root}`);
		return bundle;
	}
	if (!bundle || !["sphere", "global"].includes(bundle.kind)) refuse(`Kit does not write to this bundle: ${root}`, "Open source");
	if (bundle.managedSource) refuse("Kit manages this bundle through its Git source", "Open source");
	return bundle;
}
function targetOf(item: Item, from: Bundle, to: string) {
	const root = itemRoot(item);
	if (item.kind === "mcp") return path.join(to, path.basename(item.path));
	if (from.kind === "learned") return path.join(to, "skills", path.basename(root));
	return path.join(to, path.relative(from.path, root));
}
function newName(item: Item, request: Request) {
	const raw = request.fields?.name;
	if (raw === undefined) return item.name;
	if (typeof raw !== "string" || !/^[\p{L}\p{N}][\p{L}\p{N}_.-]*$/u.test(raw) || raw.length > 128 || raw.includes(".."))
		throw new FieldRefusal(raw === null || raw === "" ? "Enter a name" : "Use a name with letters, numbers, dots, underscores or dashes", "name");
	return raw;
}
/** A field's own refusal (a bad regex, a list that is not text): Kit shows it at the field. */
function fieldCheck(key: string, check: () => void) {
	try { check(); }
	catch (error) {
		if (error instanceof KitRefusal && !(error instanceof FieldRefusal)) throw new FieldRefusal(error.message, key, false, error.actions);
		throw error;
	}
}
/** What a rename does beyond the new name: every used list (a sphere's allow or deny, a project entry, a
 * restriction) that matches one name and not the other, and every other item of the kind that has the old or the
 * new name, which then loads in place of the other or stops doing so. */
function renameSurprises(scan: Scan, item: Item, name: string): string[] {
	const out: string[] = [];
	const policy = scan.policy;
	if (policy.present) {
		const used = new Set<string>();
		for (const sphere of policy.spheres) for (const list of [...sphere.allow, ...sphere.deny]) used.add(list);
		for (const entry of Object.values(policy.projects)) for (const list of entry.deny) used.add(list);
		const kind = item.kind as Parameters<typeof itemMatches>[1]["kind"];
		for (const [list, entry] of Object.entries(policy.lists)) {
			if (!used.has(list) && !entry.restricted) continue;
			const was = entry.items.some(text => itemMatches(text, { kind, id: item.name }));
			const is = entry.items.some(text => itemMatches(text, { kind, id: name }));
			if (was && !is) out.push(`List ${list} matches ${item.kind}:${item.name} but not ${item.kind}:${name}`);
			else if (is && !was) out.push(`List ${list} matches ${item.kind}:${name} but not ${item.kind}:${item.name}`);
		}
	}
	for (const other of scan.items) {
		if (other === item || other.kind !== item.kind || (other.name !== name && other.name !== item.name)) continue;
		if (scan.bundles.find(bundle => bundle.path === other.bundle)?.kind === "shelf") continue;
		out.push(other.name === name ? `Another ${item.kind} named ${name}: ${other.path}` : `Another ${item.kind} keeps the name ${item.name}: ${other.path}`);
	}
	return out;
}
/** omp's "off" settings name an item, and a rename leaves them as they are. In each place that gets the item (no
 * sphere, each sphere, each checked project): the settings a session there reads, lists left out, and whether they
 * turn off one name and not the other. */
function renameSettingSurprises(scan: Scan, item: Item, name: string, rows: readonly ProjectReach[]): string[] {
	const root = item.bundle && scan.bundles.find(bundle => bundle.path === item.bundle)?.kind === "sphere" ? canonicalPath(item.bundle) : undefined;
	const reaches = (bundles: readonly string[]) => !root || bundles.some(bundle => canonicalPath(bundle) === root);
	const was: string[] = [], is: string[] = [], unread: string[] = [];
	const look = (where: string, files: ReturnType<typeof offSettings>, own: StartupPlan["sources"]["settings"]) => {
		if (!files) return void unread.push(where);
		const read = (id: keyof typeof files) => [...files[id], ...own.flatMap(entry => entry.id === id && Array.isArray(entry.value)
			? entry.value.filter((value): value is string => typeof value === "string") : [])];
		const filters = { disabled: read("disabledExtensions"), ignoredSkills: read("skills.ignoredSkills"), disabledAgents: read("task.disabledAgents") };
		const old = blockedAtStart(filters, item.kind, item.name);
		if (old !== blockedAtStart(filters, item.kind, name)) (old ? was : is).push(where);
	};
	const user = offSettings(scan.agentDir), policy = scan.policy;
	if (!root) look("global", user, []);
	if (policy.present) for (const sphere of policy.spheres) {
		const plan = sphereStartup(policy, scan.home, sphere.name, () => true);
		if (reaches(plan.bundles)) look(`sphere ${sphere.name}`, user, plan.sources.settings);
	}
	for (const row of rows) if (reaches(row.bundles))
		look(portablePath(row.path, scan.home), offSettings(scan.agentDir, row.path), projectKit(scan, row.path).plan.sources.settings);
	// What holds everywhere is said once: the global settings, else the spheres, else the projects of no named sphere.
	const places = (found: string[]) => found.includes("global") ? "global" : [...new Set(found.filter(where => {
		const row = rows.find(row => portablePath(row.path, scan.home) === where);
		return !row?.spheres.some(sphere => found.includes(`sphere ${sphere}`));
	}))].join(", ");
	const line = (off: string, on: string, found: string[]) => `omp settings turn off ${item.kind}:${off} but not ${item.kind}:${on} (${places(found)})`;
	return [...was.length ? [line(item.name, name, was)] : [], ...is.length ? [line(name, item.name, is)] : [],
		...unread.length ? [`Kit cannot read omp's settings (${places(unread)})`] : []];
}
function renameTarget(item: Item, name: string) {
	const root = itemRoot(item);
	return path.join(path.dirname(root), name + (root === item.path ? path.extname(root) : ""));
}
function prospectiveGit(folder: string, policy: SpheresFile): string | undefined {
	const real = canonicalPath(folder);
	try {
		if (!fs.statSync(real).isDirectory()) return "The project path is not a folder";
		const top = anchorsOfCanonical(real).repo?.top;
		if (top === real) return;
		const git = path.join(real, ".git");
		if (top || (policy.present && policy.spheres.some(row => row.auto_adds.some(add =>
			add.kind === "marker" && under(path.resolve(real, add.value), git))))) return "Kit after git init is unchecked";
	} catch (error) {
		if (!["ENOENT", "EACCES", "EPERM", "ENOTDIR"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
		return "The project folder is not accessible";
	}
}

export function summarize<T extends Scan>(scan: T, projects: string[], project: ProjectKit<T>, plannedDirs?: ReadonlySet<string>, files?: FileProjection,
	capture?: (dir: string, scope: RuntimeScope, checked: boolean) => void, uncertain?: { folder: string; reason: string }) {
	project.prepare?.(scan, uncertain ? projects.filter(dir => dir !== uncertain.folder) : projects, files);
	const count = new Map(scan.bundles.map(bundle => [bundle.path, { items: 0, tokens: 0, unknown: 0 }]));
	const spellings = new Map(scan.bundles.map(bundle => [canonicalPath(bundle.path), bundle.path]));
	for (const item of scan.items) {
		const row = item.bundle === null ? undefined : count.get(item.bundle);
		if (!row) continue;
		row.items++;
		if (item.tokens === undefined) row.unknown++;
		else row.tokens += item.tokens;
	}
	return { bundles: Object.fromEntries(count), projects: projects.map(dir => {
		if (uncertain?.folder === dir) return { path: dir, spheres: [], bundles: [], cells: [], count: 0, tokens: 0, unchecked: uncertain.reason };
		const { plan, items, filters, discovery, unchecked } = project(scan, dir, plannedDirs, files);
		if (capture) capture(dir, { allow: plan.allow, deny: plan.deny, lists: scan.policy.present ? scan.policy.lists : {},
			startup: filters, sources: plan.startupSources }, Boolean(discovery && !unchecked));
		const remove = discovery?.removals ?? plan.sources.remove;
		const disabledItems = new Set(discovery?.disabled ?? filters.disabled), disabledAgents = new Set(discovery?.disabledAgents ?? filters.disabledAgents);
		const ignored = discovery?.ignoredSkills ?? filters.ignoredSkills;
		const paths = new Map<string, string>();
		const index = ({ path, kind, name }: Pick<Item, "path" | "kind" | "name">) => {
			let canonical = paths.get(path);
			if (canonical === undefined) { canonical = canonicalPath(path); paths.set(path, canonical); }
			return `${kind}\0${canonical}\0${kind === "mcp" || kind === "command" ? name : ""}`;
		};
		const known = new Map<string, Pick<Item, "path" | "kind" | "name" | "tokens" | "disabled" | "unavailable">>();
		const loaded = new Map<string, WorkerRow>();
		const winner = new Map<string, string>();
		for (const item of items) known.set(index(item), item);
		if (discovery) {
			for (const item of discovery.candidates) {
				const id = index(item);
				if (!known.has(id)) known.set(id, item);
			}
			for (const item of discovery.active) {
				const id = index(item);
				if (!known.has(id)) known.set(id, item);
				loaded.set(id, item);
				winner.set(`${item.kind}:${item.name}`, item.path);
			}
		}
		const cells = [...known].map(([id, { path, name, kind, tokens, disabled, unavailable }]) => {
			// Only in the devbox record: omp has no definition for it, so it never loads here.
			if (unavailable) return { path, name, kind, tokens: null, open: false, reason: "unavailable", list: null };
			const live = loaded.get(id);
			const removal = disabled || live ? undefined : remove.find(entry => startupRemovalApplies(entry, kind, name));
			const setting = kind === "extension" ? `extension-module:${name}` : `${kind}:${name}`;
			const disabledBySetting = !disabled && !removal && (disabledItems.has(setting) || kind === "agent" && disabledAgents.has(name)
				|| kind === "skill" && ignored.some(glob => skillMatches(glob, name)));
			const shadowedBy = discovery && !live && !disabled && !removal && !disabledBySetting ? winner.get(setting) : undefined;
			const reason = live ? "unlisted" : disabled ? "disabled in file" : removal ? removal.sphere ? "deny" : "restricted"
				: disabledBySetting ? "disabled in settings" : shadowedBy ? "shadowed" : discovery ? "not loaded" : "unlisted";
			return { path, name, kind, tokens: (discovery ? live?.tokens : tokens) ?? null, open: reason === "unlisted",
				reason, list: removal?.list ?? null, member: removal?.id, ...(shadowedBy && { shadowedBy }), ...(live?.name !== undefined && live.name !== name && { loadedAs: live.name }) };
		}).sort((a, b) => a.path.localeCompare(b.path) || a.name.localeCompare(b.name) || a.kind.localeCompare(b.kind));
		return { path: dir, spheres: discovery?.spheres ?? plan.spheres ?? [], bundles: (discovery?.bundles ?? plan.bundles).map(bundle => spellings.get(bundle) ?? bundle),
			cells, count: cells.filter(cell => cell.open).length, ...(unchecked && { unchecked }),
			...(discovery && { checked: true, ...(items.some(item => item.kind === "extension") && { unchecked: "Executable providers are not checked" }) }),
			tokens: cells.reduce((n, cell) => n + (cell.open ? cell.tokens ?? 0 : 0), 0) };
	}) };
}
/** The folders a draft checks. `previous`: the policy before the write, so a project entry the write removes is checked too. */
function targets(policy: SpheresFile, approved?: string[], previous?: SpheresFile) {
	const result = new Set(approved?.map(absolute));
	if (policy.present) {
		for (const sphere of policy.spheres) for (const dir of sphereFolders(sphere)) result.add(dir);
		for (const dir of Object.keys(policy.placements)) result.add(dir);
	}
	// A project entry adds its folder once: the policy before the write can spell it as its real path (/private/tmp
	// for /tmp), and a check or a sphere can name it already. Sphere folders and approved paths keep every spelling,
	// as the adoption and draft-marker checks compare them literally.
	const real = new Set([...result].map(canonicalPath));
	const entries = [...(policy.present ? Object.keys(policy.projects) : []), ...(previous?.present ? Object.keys(previous.projects) : [])];
	for (const dir of entries) {
		const key = canonicalPath(dir);
		if (!real.has(key)) { real.add(key); result.add(dir); }
	}
	return [...result].sort();
}

class Planner {
	readonly builder: StepBuilder;
	private allocation = 0;
	readonly reserve = () => `${this.id}-${++this.allocation}`;
	readonly access: Access[] = [];
	readonly warnings = new Set<string>();
	/** Warnings that only restate what the request asked for: they are no surprise (`Plan.surprises`). */
	readonly routine = new Set<string>();
	readonly ownerWarnings = new Set<string>();
	readonly preview: Item[];
	reach?: ListReach;
	listLift?: boolean;
	seeded?: { name: string; projects_folder: string }[];
	folderFromLock = false;
	policy: SpheresFile;
	shelfRelocation?: Plan["shelfRelocation"];
	readonly chezmoiPaths = new Set<string>();
	readonly chezmoiThrough = new Set<string>();
	readonly checkChezmoi: HostOwnerCheck = (files, through = []) => {
		for (const file of files) this.chezmoiPaths.add(file);
		for (const file of through) this.chezmoiThrough.add(file);
	};
	/** Set by `claimOwner`: the one policy edit is the owner record (authorize's `ownerField`). */
	ownerField = false;
	/** Set by `buildPlan`: the files whose folder lacks consent, so one ask names every folder the plan needs. */
	consentMissing?: ConsentRequired[];
	constructor(readonly ctx: LocalState, readonly scan: Scan, readonly id: string, private readonly folderAuthorization: boolean) {
		this.preview = scan.items.slice();
		this.policy = scan.policy;
		this.builder = new StepBuilder(this.reserve);
	}
	owner(file: string, use: Access["use"] = "item") {
		if (use === "item" && under(file, this.ctx.learned)) refuse("Kit can only move learned skills out of Learned");
		const physical = use !== "policy" ? real(file) : undefined;
		if (physical && managedSourceAt(physical)) refuse("Kit manages this path through its Git source", "Open source");
		let owner: Owner;
		try { owner = authorize(this.ctx, file, use, this.folderAuthorization ? false : this.checkChezmoi, use === "policy" && this.ownerField); }
		catch (error) {
			// Plan on as if the folder had consent; `buildPlan` asks for all of them before it checks anything with omp.
			if (!(error instanceof ConsentRequired) || !this.consentMissing || !physical) throw error;
			this.consentMissing.push(error);
			return { kind: "plain", base: file, physical } satisfies Owner;
		}
		if (physical && owner.physical !== physical && managedSourceAt(owner.physical))
			refuse("Kit manages this path through its Git source", "Open source");
		if (use === "item" && under(owner.physical, this.ctx.learned)) refuse("Kit can only move learned skills out of Learned");
		if (!this.access.some(x => x.path === file && x.use === use)) this.access.push({ path: file, use, owner });
		const warning = owner.kind === "git" ? `Git: ${owner.git}. Kit leaves changes uncommitted.`
			: owner.kind === "chezmoi" ? `chezmoi: ${owner.enrollment.source}. Kit runs targeted apply, add or forget as shown in the steps.`
			: owner.kind === "stow" ? `Stow package: ${owner.enrollment.config.package}. Kit writes the package source.` : undefined;
		if (warning) {
			this.ownerWarnings.add(warning);
			this.warnings.add(warning);
			this.routine.add(warning);
		}
		return owner;
	}
	patch(file: string, owner: Owner, format: Format, edits: Edit[], create = false, policyGuard?: PolicyGuard) {
		const physical = owner.kind === "chezmoi" && !create ? plainEntry(owner.enrollment.config, file).source : owner.physical;
		if (physical !== owner.physical) refuse(`The chezmoi source changed: ${file}, ${physical}`);
		const twice = format === "policy" && exists(physical) && duplicateKey(readText(physical));
		if (twice) refuse(`${file}: ${twice}`, "Open source");
		// Apply takes the policy lock in this directory before rebuilding the draft.
		if ((owner.kind !== "chezmoi" || !create) && !(format === "policy" && path.dirname(physical) === path.dirname(real(this.ctx.policy))))
			this.builder.mkdir(path.dirname(physical));
		const step: Step = { type: "patch", path: physical, format, edits, create, policyGuard };
		if (owner.kind === "chezmoi" && !create) {
			const config = owner.enrollment.config, bytes = readBytes(physical);
			lastWrite(config, file, bytes);
			step.deploy = { config, target: file, source: physical, before: hash(bytes) };
			this.builder.steps.push(step, { ...step.deploy, type: "deploy" });
		} else if (owner.kind === "chezmoi") {
			const doc = document(format === "policy" ? EMPTY_SPHERES_FILE : '{"mcpServers":{}}', format);
			patch(doc.data, edits, file);
			const targetDigest = hash(JSON.stringify([{ name: "", type: "file", mode: 0o600, digest: hash(doc.render()) }]));
			if (!stat(path.dirname(file))?.isDirectory() || !stat(path.dirname(physical))?.isDirectory())
				refuse(`Create the managed parent through chezmoi before adding ${file}`, "Open source");
			const privateSource = path.join(path.dirname(physical), `private_${path.basename(physical)}`);
			if (exists(privateSource) || Object.keys(managed(owner.enrollment.config, file)).length) refuse(`chezmoi already manages ${file}`);
			this.builder.steps.push({ ...step, path: file }, { type: "chez-add", config: owner.enrollment.config, target: file, source: privateSource, targetDigest });
		} else {
			this.builder.steps.push(step);
			if (owner.kind === "stow" && !exists(file) && real(file) === file) this.stowLink(owner, file);
		}
		return step;
	}
	stowLink(owner: Owner & { kind: "stow" }, file: string) {
		const { config } = owner.enrollment;
		const dir = path.dirname(file);
		if (!stat(dir)?.isDirectory()) refuse(`Create the shared Stow destination folder first: ${dir}`, "Open source");
		this.builder.steps.push({ type: "link", path: file, target: path.relative(dir, owner.physical), create: true, stow: config });
	}
	splitStowLinks(owner: Owner & { kind: "stow" }, to: string, incoming: string) {
		const unlinked = new Set(this.builder.steps.flatMap(step => step.type === "link" && !step.create ? [step.path] : []));
		const links: StowLink[] = [];
		for (const entry of tree(incoming)) {
			const file = path.join(to, entry.name);
			if (links.some(link => under(file, link.path))) continue;
			const info = unlinked.has(file) ? null : stat(file);
			if (entry.type === "dir" && info?.isDirectory()) continue;
			if (info) refuse(`A file outside the Stow item occupies ${file}`, "Open source");
			links.push({ path: file, target: path.relative(path.dirname(file), path.join(owner.physical, entry.name)) });
		}
		const { config } = owner.enrollment;
		// Reject unrelated pending package changes before any part of Replace moves.
		checkStowLinks(config, links, [], false);
		this.builder.steps.push({ type: "stow-check", config, links });
		for (const link of links) this.builder.steps.push({ type: "link", ...link, create: true });
	}
	moveFile(from: string, to: string, source: Owner, dest: Owner, occupied = false, stagedItem?: NodeEvidence) {
		if (from === to || under(to, from)) refuse(`The target is inside the source: ${to}`);
		// A disk that ignores letter case finds the source itself at the new name.
		if (path.dirname(from) === path.dirname(to) && from !== to && stat(to) && stat(to)!.ino === stat(from)?.ino)
			refuse(`This disk treats ${path.basename(from)} and ${path.basename(to)} as one name. Rename it to another name first, then to ${path.basename(to)}.`);
		if ((exists(to) || exists(dest.physical)) && !occupied) refuse(`The target already exists: ${to}`);
		const splitStow = dest.kind === "stow" && occupied && real(to) === to && stat(to)?.isDirectory();
		const srcChez = source.kind === "chezmoi" ? source.enrollment.config : null;
		const dstChez = dest.kind === "chezmoi" ? dest.enrollment.config : null;
		const fromDisk = srcChez || stagedItem ? from : source.physical, toDisk = dstChez ? to : dest.physical;
		// A link can put the target inside the source on disk even when the paths differ.
		if (fromDisk === toDisk || under(toDisk, fromDisk)) refuse(`The target is inside the source: ${to}`);
		// Moving the file behind a link would leave the link pointing at nothing.
		if ((source.kind === "plain" || source.kind === "git") && !stagedItem && stat(from)?.isSymbolicLink())
			refuse(`${from} is a link. Change the folder that it reaches instead.`, "Open source");
		const item = stagedItem ?? evidence(plainPath(fromDisk));
		if (!item) refuse(`The source no longer exists: ${from}`);
		let forget: Step | undefined;
		if (srcChez) {
			const ownerSource = moveSource(srcChez, from);
			const manifest = evidence(ownerSource)!;
			const backup = path.join(this.ctx.dir, `.owner-${this.reserve()}`);
			this.builder.steps.push({ type: "backup", source: ownerSource, target: backup, item: manifest });
			forget = { type: "chez-forget", config: srcChez, target: from, source: ownerSource, manifest: manifest.digest, targetDigest: item.digest, backup };
		}
		if (dstChez && Object.keys(managed(dstChez, to)).length && !occupied) refuse(`chezmoi already has a target entry: ${to}`);
		this.builder.move(fromDisk, toDisk, item);
		if (source.kind === "stow") {
			const addUnlink = (file: string) => this.builder.steps.push({ type: "link", path: file, target: fs.readlinkSync(file), create: false });
			if (stat(from)?.isSymbolicLink()) addUnlink(from);
			else if (real(from) !== fromDisk) {
				const folded: string[] = [];
				for (const entry of tree(fromDisk)) {
					if (folded.some(parent => under(entry.name, parent))) continue;
					const file = path.join(from, entry.name), info = stat(file);
					if (info?.isSymbolicLink() && real(file) === path.join(fromDisk, entry.name)) {
						addUnlink(file);
						folded.push(entry.name);
					} else if (entry.type === "file" || !info?.isDirectory()) {
						refuse(`The Stow link does not match its package: ${file}`, "Open source");
					}
				}
			}
		}
		if (dest.kind === "stow" && real(to) === to) {
			if (splitStow) this.splitStowLinks(dest, to, stagedItem ? source.physical : fromDisk);
			else this.stowLink(dest, to);
		}
		if (dstChez) this.builder.steps.push({ type: "chez-add", config: dstChez, target: to, source: dest.physical, targetDigest: item.digest });
		if (forget) this.builder.steps.push(forget);
	}
	previewMove(item: Item, to: string, root: string) {
		const next = { ...item, path: path.join(to, path.relative(itemRoot(item), item.path)), bundle: root };
		this.preview.splice(this.preview.indexOf(item), 1, next);
		return next;
	}
	mcpMove(item: Item, to: string, src: Owner, dest: Owner, replacement?: Value) {
		const source = document(readText(src.physical), "mcp"), dstPresent = exists(dest.physical);
		const destDoc = document(dstPresent ? readText(dest.physical) : '{"mcpServers":{}}', "mcp");
		const keys = ["mcpServers", item.name], before = get(source.data, keys), there = get(destDoc.data, keys);
		if (!before.present || (!replacement && there.present) || (replacement && !compare(replacement, there)))
			refuse(`The MCP entry collides or is missing: ${item.name} (${item.path}, ${to})`);
		this.patch(to, dest, "mcp", [{ keys, before: there, after: before }], !dstPresent);
		this.patch(item.path, src, "mcp", [{ keys, before, after: absent }]);
	}
	policyEdit(edits: Edit[], guard: Omit<PolicyGuard, "before" | "after">, create = false) {
		if (!edits.length) refuse("The policy already has this value");
		const owner = this.owner(this.ctx.policy, "policy");
		if (create && exists(owner.physical)) refuse("The spheres file changed. Make a new plan");
		const doc = document(create ? EMPTY_SPHERES_FILE : readText(owner.physical), "policy");
		const original = doc.data;
		const linked = hasBasedOnPolicy(original);
		if (guard.kind !== "kit") guard.sphereIds = policySphereIds(original, edits);
		if (linked) guard.locals = [...new Set(edits.flatMap(e => typeof e.keys[1] === "object" ? [e.keys[1].sphere] : []))];
		const before = policyFootprint(original, guard);
		const requested = linked ? document(JSON.stringify(resolveBasedOn(original, this.scan.home).raw), "policy").data : original;
		if (patch(requested, edits, this.ctx.policy) !== "before") refuse("The policy already has this value");
		const next = linked ? prepareBasedOn(original, requested, "effective", { home: this.scan.home }) : requested;
		const candidate = parseSpheresFile(JSON.stringify(next), this.scan.home);
		if (!candidate.present || candidate.problems.length) refuse(`The policy candidate is invalid: ${JSON.stringify(candidate.problems)}`);
		if (guard.kind === "list") {
			const issue = ruleOverlayProblem(candidate, guard.key);
			if (issue) refuse(issue);
		}
		this.policy = selectRulePolicy(candidate, this.scan.home, () => ruleProfileSupport(this.scan.home, this.scan.agentDir)).policy;
		const writes = linked ? policyMembershipEdits(original, next, edits, candidate.links) : edits;
		this.patch(this.ctx.policy, owner, "policy", writes, create, { ...guard, before, after: policyFootprint(next, guard) });
	}
	updateBasedOn(request: Request) {
		const owner = this.owner(this.ctx.policy, "policy");
		const present = exists(owner.physical);
		const bytes = present ? readText(owner.physical) : EMPTY_SPHERES_FILE;
		const doc = document(bytes, "policy");
		const name = request.name;
		if (typeof name !== "string" || !NAME_RE.test(name)) refuse("Use 1 to 32 lowercase letters, numbers, hyphens or underscores");
		const before = doc.data;
		let draft: Raw;
		if (request.op === "break-link") draft = breakBasedOn(before, name);
		else if (request.op === "relink") {
			// Reattaching a detached child is the person's choice, never a side effect.
			if (typeof request.template !== "string") refuse("Choose the sphere to link to");
			draft = relinkBasedOn(before, name, request.template, this.id);
		} else {
			const folder = absolute(request.destination), key = canonicalPath(folder);
			if (folder === "/" || key === canonicalPath(this.scan.home) || /[\x00-\x1f\x7f]/.test(folder))
				refuse("Choose a projects folder below the home or root folder");
			const parent = request.template ?? null;
			if (parent !== null && typeof parent !== "string" || request.adjusted !== undefined && !isMap(request.adjusted))
				refuse("Choose a template and valid sphere settings");
			let review: Adjustment | undefined;
			if (parent !== null && request.adjusted !== undefined) {
				if (typeof request.adjustFrom !== "string") refuse("Adjust a linked sphere against its reviewed template");
				const prior = load(this.ctx, request.adjustFrom);
				if (prior.phase !== "planned" || prior.plan.op !== "new-sphere" || prior.plan.proposal?.link?.sphere !== parent ||
					!prior.plan.proposal.adjustment || hash(JSON.stringify(prior.plan)) !== prior.effect)
					refuse("Open Adjust from the current template draft");
				review = prior.plan.proposal.adjustment;
			}
			const baseline = parseSpheresFile(doc.render(), this.scan.home);
			const auto = baseline.present && baseline.spheres.find(row => !row.projects_folder && row.auto_adds.some(add => add.kind === "folder" &&
				canonicalPath(add.value) === key));
			if (auto) refuse(`Set the projects folder for ${auto.name} in Edit spheres`);
			const seed = seedProjectRoots(before, request.seeds, this.scan.home);
			this.seeded = seed.rows;
			const claim = baseline.present && baseline.spheres.find(sphere => sphere.projects_folder && canonicalPath(sphere.projects_folder) === key)
				|| seed.rows?.find(row => canonicalPath(normalize(row.projects_folder, this.scan.home)!) === key);
			if (claim) throw new ClaimedProjectsFolder(claim.name, folder);
			draft = stageBasedOn(seed.raw, { name, projects_folder: portablePath(folder, this.scan.home) }, parent as string | null, request.adjusted as Raw | undefined,
				review, this.id, this.scan.home);
			draft = recordSphereCreations(draft, new Set([name, ...(seed.rows ?? []).map(row => row.name)]), this.id);
			if (request.createFolder === true) {
				if (request.projectFolder !== undefined) refuse("Create the project folder when you send the message");
				const target = fs.statSync(folder, { throwIfNoEntry: false });
				if (target && !target.isDirectory()) refuse(`Not a directory: ${folder}`);
				const lockParent = path.dirname(real(this.ctx.policy));
				this.folderFromLock = !present && under(lockParent, folder);
				if (!target || this.folderFromLock) {
					const folderOwner = this.owner(folder, "projects-folder");
					if (folderOwner.kind === "chezmoi" || folderOwner.kind === "stow")
						refuse(`Create this projects folder through ${folderOwner.kind}: ${folder}`, "Open source");
					this.builder.mkdir(folderOwner.physical, lockParent);
				}
			}
		}
		const next = prepareBasedOn(before, draft, "stored", { home: this.scan.home, createLink: request.op === "new-sphere" && request.template ? name : undefined });
		this.setPolicy(next);
		const links = this.policy.present ? this.policy.links : {};
		const edits = changesToGraph(before, next, links, request.op === "relink" ? name : undefined).filter(({ keys: [, row, field] }) =>
			typeof row !== "object" || row.sphere === name || links[row.sphere]?.state !== "linked" || typeof field !== "string" || !isInheritedField(field));
		const step = this.patch(this.ctx.policy, owner, "policy", edits, !present);
		if (present) step.templateDigest = hash(bytes);
	}
	setPolicy(next: Raw) {
		const candidate = parseSpheresFile(JSON.stringify(next), this.scan.home);
		if (!candidate.present || candidate.problems.length) refuse(`The policy candidate is invalid: ${JSON.stringify(candidate.problems)}`);
		this.policy = selectRulePolicy(candidate, this.scan.home, () => ruleProfileSupport(this.scan.home, this.scan.agentDir)).policy;
	}
}

/** A hand-owned spheres file: programs never write it, so Restore shows the restored text for the person to copy. */
export class CopyPolicyEdit extends KitRefusal {
	constructor(message: string, readonly manualEdit: { target?: string; text: string }, actions = ["Copy edit", "Open in editor"]) { super(message, actions); }
}

function sphereReach(file: SpheresFile, name: string): SphereReach | undefined {
	const row = file.present ? file.spheres.find(sphere => sphere.name === name) : undefined;
	return row && { ...(row.projects_folder && { projects_folder: row.projects_folder }), bundles: row.bundles, allow: row.allow, deny: row.deny };
}

/** What a sphere gets, beyond the names it lists: the members of its lists and of the restricted lists, and what
 * each of its bundles holds. A snapshot that changes only these still changes the sphere. */
function effectiveReach(file: SpheresFile, name: string, home: string) {
	if (!file.present) return undefined;
	const row = file.spheres.find(sphere => sphere.name === name);
	if (!row) return undefined;
	const lists = Object.keys(file.lists).filter(list => file.lists[list].restricted || row.allow.includes(list) || row.deny.includes(list)).sort();
	const kit = kitFolderOf(file, home);
	return { row: sphereReach(file, name), lists: lists.map(list => [list, file.lists[list]]), bundles: row.bundles.map(bundle => kit?.bundles[bundle] ?? null) };
}

/** `restore-policy`: the snapshot of a commit becomes the live spheres file, written through its owner like any policy
 * edit. Git never writes the live file; this draft does, after review (slice 15). */
function restorePolicy(p: Planner, request: Request): NonNullable<Plan["restore"]> {
	const { ctx, scan } = p;
	const { commit, text } = snapshotOf(ctx, request.commit);
	const short = commit.slice(0, 7);
	// The draft holds whole top-level values, both the restored ones and the live ones for Undo, and the manual edit
	// returns the whole text: a secret on either side refuses before any of it leaves this function.
	refuseSecret(SNAPSHOT, text, short);
	const restored = parseSpheresFile(text, scan.home);
	if (!restored.present || restored.problems.length) refuse(`The spheres file in ${short} is not a valid spheres file`);
	if (!scan.policy.present) refuse("There is no spheres file to restore into", "Open in editor");
	// Also a restore that the person pastes: an older extension would load what the restored entries deny.
	const restoredPolicy = draftPolicy(restored, scan.home);
	if (projectDenyGrows(scan.policy, restoredPolicy)) requireProjectDenySupport(scan.home, scan.agentDir);
	// What each project folder denies in force, with the facts a start there reads (worktree, remotes, markers):
	// the items and patterns of every list that its spheres and its entry deny.
	const views = [canonicalSpheresFile(scan.policy), canonicalSpheresFile(restoredPolicy)];
	for (const dir of new Set([...Object.keys(scan.policy.projects), ...Object.keys(restored.projects)])) {
		const facts = projectFacts(dir);
		const [was, now] = views.map(file => new Set(file.present ? which(facts, file, scan.home).deny.flatMap(list => file.lists[list]?.items ?? []) : []));
		const added = [...now].filter(member => !was.has(member)), removed = [...was].filter(member => !now.has(member));
		if (added.length) p.warnings.add(`Project ${dir}: denies ${added.join(", ")}`);
		if (removed.length) p.warnings.add(`Project ${dir}: stops denying ${removed.join(", ")}`);
	}
	// A manual Restore goes where the person can edit it: a file chezmoi deploys is overwritten by the next apply, so
	// the text goes to its verified source, or the person uses `chezmoi edit` when Kit cannot verify one.
	const handoff = (message: string): never => {
		let source: string | undefined, unverified = false;
		try { checkHostOwners(scan.home, [ctx.policy]); }
		catch (error) {
			if (!(error instanceof ChezmoiOwnerRefusal)) throw error;
			if (error.owner.status === "managed" && error.owner.source) source = error.owner.source;
			else unverified = true;
		}
		if (unverified) throw new CopyPolicyEdit(`${message}. chezmoi may deploy this file, and Kit cannot verify its source: run chezmoi edit ${ctx.policy} and paste the version there`,
			{ text }, ["Copy edit"]);
		throw new CopyPolicyEdit(source ? `${message}. chezmoi deploys it: copy the version into its chezmoi source` : message, { target: source ?? ctx.policy, text });
	};
	let owner: Owner;
	// An enrolled owner (chezmoi, Stow, a Git link) deploys the file, whatever its `owner` key says; an unenrolled
	// hand-owned file gets the text to copy.
	try { owner = p.owner(ctx.policy, "policy"); }
	catch (error) {
		if (!(error instanceof KitRefusal) || scan.policy.owner === "tools") throw error;
		handoff(`The spheres file has owner "hand", so programs do not write it. Copy the version from ${short} into it`);
	}
	if (owner.kind === "policy") {
		// Without an enrollment only `owner: "tools"` lets Kit write the file, so Kit cannot write and then check a
		// version that gives the file to the person; that person copies it in.
		if (restored.owner !== "tools") handoff(`The version from ${short} gives the spheres file to you (owner "hand"), so Kit does not write it. Copy it into the file`);
		// A file chezmoi deploys without an exact enrollment (a template has none) is written in its source.
		try { checkHostOwners(scan.home, [ctx.policy]); }
		catch (error) {
			if (!(error instanceof ChezmoiOwnerRefusal) || error.owner.status !== "managed") throw error;
			handoff(`chezmoi deploys the spheres file, so Kit does not write it. Copy the version from ${short}`);
		}
	}
	const live = readText(owner.physical);
	refuseSecret(ctx.policy, live);
	// The lossless reader keeps a number's digits from the snapshot through the draft, Apply and Undo.
	const doc = document(live, "policy"), next = parseWriterJson(text) as Raw;
	// Which host manages the Kit is not part of a Restore: the live manager stays, so Undo and recovery stay on this
	// host. `kit owner claim` changes it.
	const manager = (raw: Raw) => isMap(raw.editors) && isMap(raw.editors.simul) ? raw.editors.simul.kit_owner : undefined;
	const current = manager(doc.data as Raw);
	if (!equal(manager(next), current)) {
		if (!isMap(next.editors)) next.editors = {};
		const editors = next.editors as Raw;
		if (!isMap(editors.simul)) editors.simul = {};
		const simul = editors.simul as Raw;
		if (current === undefined) delete simul.kit_owner; else simul.kit_owner = current;
	}
	const edits: Edit[] = [];
	for (const key of new Set([...Object.keys(doc.data), ...Object.keys(next)])) {
		const before = get(doc.data, [key]), after = Object.hasOwn(next, key) ? value(next[key]) : { present: false };
		if (!compare(before, after)) edits.push({ keys: [key], before, after });
	}
	if (!edits.length) refuse(`The spheres file already matches ${short}`);
	p.setPolicy(next);
	p.patch(ctx.policy, owner, "policy", edits);
	const names = new Set([...scan.policy.spheres, ...restored.spheres].map(sphere => sphere.name));
	const spheres: NonNullable<Plan["restore"]>["spheres"] = [];
	for (const name of names) {
		const before = sphereReach(scan.policy, name), after = sphereReach(restored, name);
		if (!equal(effectiveReach(scan.policy, name, scan.home), effectiveReach(restored, name, scan.home)))
			spheres.push({ name, ...(before && { before }), ...(after && { after }) });
	}
	p.warnings.add(`Restore the spheres file from ${short}`);
	return { commit, spheres };
}

export function sourcePolicySteps(ctx: LocalState, scan: Scan, id: string, edits: Edit[], guard: Omit<PolicyGuard, "before" | "after">) {
	const plan = new Planner(ctx, scan, id);
	plan.policyEdit(edits, guard);
	return { steps: plan.builder.steps, access: plan.access, warnings: [...plan.warnings], routine: [...plan.routine], policy: plan.policy };
}

/** Include the pending roots the projects page shows in its first write. */
function seedProjectRoots(raw: Raw, seeds: unknown, home: string): { raw: Raw; rows?: { name: string; projects_folder: string }[] } {
	const editor = isMap(raw.editors) && isMap(raw.editors.simul) ? raw.editors.simul : {};
	if (seeds === undefined || Object.hasOwn(editor, "seeded")) return { raw };
	if (!Array.isArray(seeds)) refuse("Expected the pending projects folders");
	const existing = new Map((raw.spheres as Raw[]).map(row => [row.name, row]));
	const folders = new Set([...existing.values()].flatMap(row => typeof row.projects_folder === "string" ? [normalize(row.projects_folder, home)] : []));
	const rows: { name: string; projects_folder: string }[] = [];
	for (const seed of seeds) {
		if (!isMap(seed) || typeof seed.name !== "string" || !NAME_RE.test(seed.name) || typeof seed.projects_folder !== "string")
			refuse("Review the pending projects folders again");
		const folder = normalize(seed.projects_folder, home);
		if (!folder || folder === "/" || folder === home) refuse("Choose a projects folder below the home or root folder");
		if (folders.has(folder)) continue;
		if (existing.has(seed.name)) refuse(`A pending sphere name changed: ${seed.name}. Review the folders again.`);
		const row = { name: seed.name, projects_folder: seed.projects_folder, from: "seed" };
		folders.add(folder); existing.set(row.name, row); rows.push(row);
		if (Object.hasOwn(basedOn(raw) ?? {}, row.name)) raw = breakBasedOn(raw, row.name);
	}
	if (!rows.length) return { raw };
	const editors = isMap(raw.editors) ? raw.editors : {};
	return { rows, raw: { ...raw, spheres: [...raw.spheres as Raw[], ...rows], editors: { ...editors,
		simul: { ...(isMap(editors.simul) ? editors.simul : {}), seeded: 1 } } } };
}

function changesToGraph(before: Raw, after: Raw, links: Readonly<Record<string, { state: string }>>, relink?: string): Edit[] {
	const edits: Edit[] = [];
	const sphereRows = (raw: Raw) => new Map((raw.spheres as (Raw & { name: string })[]).map((row, position) => [row.name, { row, position }]));
	const a = sphereRows(before), b = sphereRows(after);
	const derived = new Set<unknown>();
	for (const [name, { row }] of b) if (name !== relink && links[name]?.state === "linked") derived.add(row.template_id);
	for (const [name, next] of b) {
		const prior = a.get(name);
		if (!prior) {
			edits.push({ keys: ["spheres"], sphere: name, position: next.position, before: absent, after: value(next.row) });
			continue;
		}
		for (const key of new Set([...Object.keys(prior.row), ...Object.keys(next.row)])) {
			const oldField = get(prior.row, [key]), newField = get(next.row, [key]);
			if (!compare(oldField, newField)) edits.push({ keys: ["spheres", { sphere: name }, key], before: oldField, after: newField });
		}
	}
	const seedKey = ["editors", "simul", "seeded"];
	const oldSeed = get(before, seedKey), newSeed = get(after, seedKey);
	const parents = [0, 1].filter(i => !get(before, seedKey.slice(0, i + 1)).present);
	if (!compare(oldSeed, newSeed)) edits.push({ keys: seedKey, before: oldSeed, after: newSeed, parents });
	for (const [field, read] of [["based_on", basedOn], ["bundle_sources", bundleSources], ["sphere_creations", sphereCreations]] as const) {
		const prev = read(before), next = read(after);
		for (const key of new Set([...Object.keys(prev ?? {}), ...Object.keys(next ?? {})])) {
			if (field === "bundle_sources" && derived.has(key)) continue;
			const a = prev ? get(prev, [key]) : absent, b = next ? get(next, [key]) : absent;
			if (!compare(a, b)) edits.push({ keys: ["editors", "simul", field, key], before: a, after: b, parents: prev ? parents : [...parents, 2] });
		}
	}
	return edits;
}

/** Journal stored edits and exceptions. The resolver republishes linked fields. */
export function policyMembershipEdits(before: Raw, after: Raw, requested: Edit[], links: Record<string, { state: string }>, copy = false) {
	const writes: Edit[] = [];
	const local = new Set<string>();
	for (const edit of requested) {
		const row = edit.keys[1], field = edit.keys[2], member = edit.member;
		if (typeof row !== "object" || links[row.sphere]?.state !== "linked" || typeof field !== "string" || !isInheritedField(field)) {
			if (member !== undefined) writes.push(edit);
			else {
				const prior = get(before, edit.keys), next = get(after, edit.keys);
				if (!compare(prior, next)) writes.push({ ...edit, before: prior, after: next });
			}
			continue;
		}
		if (member === undefined) continue;
		local.add(row.sphere);
		const root = ["editors", "simul", "based_on", row.sphere, "overrides", field];
		const parents = [4, 5].filter(i => !get(before, root.slice(0, i + 1)).present || !get(after, root.slice(0, i + 1)).present);
		for (const key of ["add", "remove", "order"]) {
			const keys = [...root, key], next = get(after, keys);
			const position = Array.isArray(next.value) ? next.value.indexOf(member) : -1;
			const change = membership(before, keys, member, position >= 0, parents);
			if (change) writes.push({ ...change, position: position >= 0 ? position : change.position, omitEmpty: change.omitEmpty || !next.present });
		}
	}
	for (const change of changesToGraph(before, after, links)) {
		if (change.keys[0] === "editors" && (change.keys[2] !== "based_on" || !local.has(change.keys[3] as string))) writes.push(change);
		else if (copy) {
			const [, row, field] = change.keys;
			if (typeof row === "object" && links[row.sphere]?.state === "linked" && typeof field === "string" && isInheritedField(field))
				writes.push(change);
		}
	}
	return writes;
}

/** Name every sphere that inherits the changed template or uses one of its bundles. */
function relinkDependants(policy: Extract<SpheresFile, { present: true }>, name: string) {
	const children = new Map<string, string[]>();
	function uses(child: string, parent: string) {
		const group = children.get(parent);
		if (group) group.push(child);
		else children.set(parent, [child]);
	}
	for (const [child, link] of Object.entries(policy.links)) if (link.state === "linked") uses(child, link.sphere);
	for (const sphere of policy.spheres) for (const other of sphere.also_use) uses(sphere.name, other);
	const affected = new Set([name]);
	for (const parent of affected) for (const child of children.get(parent) ?? []) affected.add(child);
	return affected;
}

function blockedAtStart(scope: StartupFilters, kind: string, id: string) {
	const key = `${kind === "extension" ? "extension-module" : kind}:${id}`;
	return scope.disabled.includes(key) || (kind === "agent" && scope.disabledAgents.includes(id))
		|| (kind === "skill" && scope.ignoredSkills.some(pattern => skillMatches(pattern, id)));
}

/** Compare the exact decisions. A change to a wildcard names the pattern, not an invented tool. */
function scopeChanges(sphere: string, a: RuntimeScope, b: RuntimeScope, extra: readonly string[] = []) {
	const items = new Map<string, Parameters<typeof itemDecision>[3]>();
	const patterns = (scope: RuntimeScope) => {
		const found = new Map<string, Omit<PatternChange, "added">>();
		for (const [list, definition] of Object.entries(scope.lists)) for (const member of definition.items) {
			const [kind, id] = splitItem(member)!;
			const startup = startOnly(kind);
			if (startup && !(a.startup && b.startup)) continue;
			const exact = startup ? startupRemoval(member, kind, id).setting === "skills.ignoredSkills" ? null : id
				: starPattern(id, kind !== "model").exact;
			if (exact !== null) { items.set(`${kind}:${exact}`, { kind, id: exact }); continue; }
			for (const mode of ["allow", "deny", "restricted"] as const)
				if (mode === "restricted" ? definition.restricted : scope[mode].includes(list))
					found.set(JSON.stringify([list, mode, member]), { sphere, list, mode, member });
		}
		if (a.startup && b.startup && scope.startup) {
			for (const value of scope.startup.disabled) {
				const parsed = splitItem(value.startsWith("extension-module:") ? `extension:${value.slice(17)}` : value);
				if (parsed && startOnly(parsed[0])) items.set(`${parsed[0]}:${parsed[1]}`, { kind: parsed[0], id: parsed[1] });
			}
			for (const id of scope.startup.disabledAgents) items.set(`agent:${id}`, { kind: "agent", id });
			for (const id of scope.startup.ignoredSkills) {
				const member = `skill:${id}`;
				if (startupRemoval(member, "skill", id).setting === "skills.ignoredSkills") {
					const list = "skills.ignoredSkills";
					if (![...found.values()].some(change => change.member === member && change.mode !== "allow"))
						found.set(JSON.stringify([list, "deny", member]), { sphere, list, mode: "deny", member });
				} else items.set(member, { kind: "skill", id });
			}
		}
		return found;
	};
	for (const member of extra) {
		const split = splitItem(member);
		if (split) items.set(member, { kind: split[0], id: split[1] });
	}
	const old = patterns(a), live = patterns(b), patternChanges: PatternChange[] = [];
	for (const [id, entry] of old) if (!live.has(id)) patternChanges.push({ ...entry, added: false });
	for (const [id, entry] of live) if (!old.has(id)) patternChanges.push({ ...entry, added: true });
	const policyChanges: ListReach["policyChanges"] = [], open = new Set<string>();
	for (const [member, item] of items) {
		const decision = (scope: RuntimeScope) => {
			if (!startOnly(item.kind)) return itemDecision({ present: true, lists: scope.lists }, scope.allow, scope.deny, item);
			return scope.startup && blockedAtStart(scope.startup, item.kind, item.id)
				? { open: false, reason: "deny" as const, list: null } : { open: true, reason: "unlisted" as const, list: null };
		};
		const before = decision(a), after = decision(b);
		if (after.open) open.add(member);
		if (before.open !== after.open) policyChanges.push({ sphere, member, before, after });
	}
	return { policyChanges, patternChanges, open, live };
}


const sourceKey = ({ setting, path }: StartupSource) => `${setting}\0${path}`;

function changedSources(before: RuntimeScope | undefined, after: RuntimeScope) {
	const old = new Map(before?.sources?.map(source => [sourceKey(source), source]));
	const changes: SourceChange[] = [];
	for (const source of after.sources ?? []) {
		if (!old.delete(sourceKey(source))) changes.push({ ...source, added: true });
	}
	for (const source of old.values()) changes.push({ ...source, added: false });
	return changes;
}

function sourcePaths(scope: RuntimeScope | undefined) {
	const paths = new Map<StartupSource["setting"], string[]>();
	for (const source of scope?.sources ?? []) {
		const group = paths.get(source.setting);
		if (group) group.push(source.path);
		else paths.set(source.setting, [source.path]);
	}
	return paths;
}

function changedSourceOrders(before: RuntimeScope | undefined, after: RuntimeScope): SourceOrder[] {
	if (!before?.sources?.length) return [];
	const old = sourcePaths(before), orders: SourceOrder[] = [];
	for (const [setting, next] of sourcePaths(after)) {
		const prior = old.get(setting);
		if (!prior || prior.length !== next.length || equal(prior, next)) continue;
		const names = new Set(prior);
		if (next.every(file => names.has(file))) orders.push({ setting, before: prior, after: next });
	}
	return orders;
}

function setupSourceRows<T extends SourceScope>(base: T[], git: T[] | undefined, context: SourceScope): T[] {
	const detail = ({ sphere: _sphere, project: _project, git: _git, unchecked: _unchecked, ...row }: T) => row;
	if (!git) return base.map(change => ({ ...detail(change), ...context }) as T);
	const onlyWithGit = new Map(git.map(change => [JSON.stringify(detail(change)), change]));
	const changes = base.map(entry => {
		const change = detail(entry);
		return { ...change, ...context, ...(onlyWithGit.delete(JSON.stringify(change)) ? {} : { git: "without" as const }) } as T;
	});
	for (const entry of onlyWithGit.values()) changes.push({ ...detail(entry), ...context, git: "with" } as T);
	return changes;
}

function linkedPolicyChanges(before: SpheresFile, after: SpheresFile, names: Set<string>, home: string, startup: boolean) {
	const policyChanges: ListReach["policyChanges"] = [], patternChanges: PatternChange[] = [], sourceChanges: SourceChange[] = [];
	const sourceOrders: SourceOrder[] = [];
	for (const name of names) {
		const scope = (file: SpheresFile): RuntimeScope => {
			const row = file.present && file.spheres.find(sphere => sphere.name === name);
			const base = { lists: file.present ? file.lists : {}, allow: row ? row.allow : [], deny: row ? row.deny : [] };
			if (!startup || !file.present || !row) return base;
			// Check the decision for this sphere alone. Remote and marker matches
			// need not have a local folder, and other matches can change the result.
			const plan = planStartup({ spheresFile: { ...file, placements: { [home]: name } }, home, anchors: [],
				project: { anchors: [], project_keys: [home], remotes: [], kata_project: null, markerExists: () => false },
				isDir: () => true, pathKey: p => { const local = normalize(p, home); return local === null ? p : canonicalPath(local); }, refuse: () => null,
				read: id => ["disabledExtensions", "skills.ignoredSkills", "task.disabledAgents", "extensions", "skills.customDirectories"].includes(id)
					? { kind: "array", value: [] } : undefined });
			const filter = (id: string) => (plan.writes.find(write => write.id === id)?.value as string[] | undefined) ?? [];
			return { ...base, sources: plan.startupSources, startup: { disabled: filter("disabledExtensions"),
				ignoredSkills: filter("skills.ignoredSkills"), disabledAgents: filter("task.disabledAgents") } };
		};
		const old = scope(before), next = scope(after), delta = scopeChanges(name, old, next);
		for (const change of changedSources(old, next)) sourceChanges.push({ ...change, sphere: name, unchecked: true });
		for (const order of changedSourceOrders(old, next)) sourceOrders.push({ ...order, sphere: name, unchecked: true });
		policyChanges.push(...delta.policyChanges);
		patternChanges.push(...delta.patternChanges);
	}
	return { policyChanges, patternChanges, sourceChanges, sourceOrders };
}
/** A count of known bundle contents, not a simulation of startup in a missing folder. */
function setupEstimate(items: readonly Item[], bundles: string[], filters: StartupFilters) {
	const dirs = new Set(bundles.map(canonicalPath));
	const skills = new Set<string>(), mcp = new Set<string>();
	let tokens = 0;
	for (const item of items) {
		const names = item.kind === "skill" ? skills : item.kind === "mcp" ? mcp : undefined;
		if (!names || item.disabled || item.unavailable || names.has(item.name) || !item.bundle || !dirs.has(canonicalPath(item.bundle))
			|| blockedAtStart(filters, item.kind, item.name)) continue;
		names.add(item.name);
		tokens += item.tokens ?? 0;
	}
	return { skills: skills.size, mcp: [...mcp], tokens };
}

function replacementAccess(name: string, prior: RuntimeScope, next: RuntimeScope, oldGains?: string[], oldPatterns?: PatternChange[]) {
	const delta = scopeChanges(name, prior, next, oldGains);
	const gains = new Set(oldGains?.filter(member => delta.open.has(member)));
	for (const change of delta.policyChanges) if (change.after.open) gains.add(change.member);
	const changes = new Map<string, PatternChange>();
	for (const change of [...(oldPatterns ?? []), ...delta.patternChanges]) {
		const key = JSON.stringify([change.list, change.mode, change.member]);
		if (delta.live.has(key) === change.added) changes.set(key, change);
	}
	return { gains: gains.size ? [...gains] : undefined, patterns: changes.size ? [...changes.values()] : undefined };
}

function reviewedSources(prior: RuntimeScope, next: RuntimeScope, ...reviews: SourceChange[][]) {
	const available = new Set(next.sources?.map(sourceKey));
	const changes = new Map<string, SourceChange>();
	for (const group of [...reviews, changedSources(prior, next)]) for (const change of group) {
		const key = sourceKey(change);
		if (available.has(key) === change.added) changes.set(key, change);
	}
	return [...changes.values()];
}

function reviewedOrders(prior: RuntimeScope, next: RuntimeScope, ...reviews: SourceOrder[][]) {
	const found = new Map(changedSourceOrders(prior, next).map(order => [order.setting, order]));
	const live = sourcePaths(next);
	for (const group of reviews) for (const order of group) {
		if (!order.forecast && !found.has(order.setting) && equal(order.after, live.get(order.setting))) found.set(order.setting, order);
	}
	return [...found.values()];
}

export function compareSetup(plan: Plan, prior: Plan) {
	const current = plan.proposal, previous = prior.proposal;
	if (!current?.scope || !previous?.scope || plan.op !== "new-sphere" || prior.op !== "new-sphere") return;
	const name = String(current.sphere.name);
	const base = replacementAccess(name, previous.scope, current.scope, previous.gains, previous.reviewPatterns);
	current.gains = base.gains;
	current.reviewPatterns = base.patterns;
	const project = current.summary?.project, previousProject = previous.summary?.project;
	const review = (proposal: NonNullable<Plan["proposal"]>, folder: string | undefined, git: boolean) =>
		(proposal.sourceChanges ?? []).filter(change => change.project === folder && change.git !== (git ? "without" : "with"));
	const baseSources = reviewedSources(previous.scope, current.scope, review(current, project, false), review(previous, previousProject, false));
	const orderReview = (proposal: NonNullable<Plan["proposal"]>, folder: string | undefined, git: boolean) =>
		(proposal.sourceOrders ?? []).filter(order => order.project === folder && order.git !== (git ? "without" : "with"));
	const baseOrders = reviewedOrders(previous.scope, current.scope, orderReview(current, project, false), orderReview(previous, previousProject, false));
	let gitOrders: SourceOrder[] | undefined;
	let gitSources: SourceChange[] | undefined;
	if (current.gitScope || previous.gitScope) {
		current.gitScope ??= current.scope;
		const git = replacementAccess(name, previous.gitScope ?? previous.scope, current.gitScope, previous.gitGains, previous.gitReviewPatterns);
		current.gitGains = git.gains;
		current.gitReviewPatterns = git.patterns;
		gitSources = reviewedSources(previous.gitScope ?? previous.scope, current.gitScope,
			review(current, project, true), review(previous, previousProject, true));
		gitOrders = reviewedOrders(previous.gitScope ?? previous.scope, current.gitScope,
			orderReview(current, project, true), orderReview(previous, previousProject, true));
	}
	const checked = [current.summary, previous.summary].every(summary => summary?.checked !== false && !summary?.unchecked);
	const context = { sphere: name, project, ...(!checked && { unchecked: true as const }) };
	current.sourceChanges = [
		...(current.sourceChanges?.filter(change => change.project !== project) ?? []),
		...setupSourceRows(baseSources, gitSources, context),
	];
	current.sourceOrders = [
		...(current.sourceOrders?.filter(order => order.project !== project || order.forecast) ?? []),
		...setupSourceRows(baseOrders, gitOrders, context),
	];
}

export function trash(file: string, suffix: string, timestamp: Date) {
	const mac = process.platform === "darwin", home = real(os.homedir());
	const dir = mac ? path.join(home, ".Trash") : path.join(real(process.env.XDG_DATA_HOME || path.join(home, ".local/share")), "Trash");
	const name = `${path.basename(file)}-${suffix}`;
	const target = path.join(dir, ...(mac ? [] : ["files"]), name);
	const info = mac ? null : path.join(dir, "info", `${name}.trashinfo`);
	const local = new Date(timestamp.getTime() - timestamp.getTimezoneOffset() * 60_000).toISOString().slice(0, 19);
	return { target, info, text: `[Trash Info]\nPath=${encodeURIComponent(file).replaceAll("%2F", "/")}\nDeletionDate=${local}\n` };
}

interface ProjectCell {
	path: string; name: string; kind: Item["kind"]; open: boolean; reason: string; list: string | null;
	tokens?: number | null; loadedAs?: string; shadowedBy?: string;
}
interface ProjectReach { path: string; cells: ProjectCell[]; checked?: boolean; unchecked?: string }

function comparable(row: { checked?: boolean; unchecked?: string }) {
	return row.checked && (!row.unchecked || row.unchecked === "Executable providers are not checked");
}

/** A converted attachment may rename a source, but it must not change winners or order. */
function sameAdoptionReach(prior: ReturnType<typeof summarize>["projects"], next: ReturnType<typeof summarize>["projects"], source: string, dest: string) {
	const normalize = (file: string) => under(file, dest) ? source + file.slice(dest.length) : file;
	const facts = (row: typeof prior[number]) => JSON.stringify([
		[...new Set(row.bundles.map(normalize))], row.spheres,
		[...new Set(row.cells.map(cell => JSON.stringify([cell.kind, cell.name, normalize(cell.path), cell.open,
			cell.reason, cell.list, cell.loadedAs, cell.shadowedBy && normalize(cell.shadowedBy)])))].sort(),
	]);
	return prior.length > 0 && prior.every((row, i) => comparable(row) && next[i] && comparable(next[i]) && facts(row) === facts(next[i]));
}

/** Placements can hide a different order in a nested project. Compare the
 * declared roots for each sphere alone, including folders absent on this host. */
function sameAttachmentOrder(before: SpheresFile, after: SpheresFile, home: string, source: string, dest: string) {
	if (!before.present || !after.present) return false;
	const roots = (spheresFile: SpheresFile, name: string) => {
		const plan = planStartup({ spheresFile, home, anchors: [], envSpheres: `none,+${name}`,
			isDir: () => true, pathKey: canonicalPath, read: () => undefined, refuse: () => null });
		return [...new Set(plan.bundles.map(root => root === dest ? source : root))];
	};
	return before.spheres.every(({ name }) => {
		const a = roots(before, name), b = roots(after, name);
		return a.length === b.length && a.every((entry, i) => entry === b[i]);
	});
}

/** An estimate: Kit's own reading of what loads, without omp's check. */
const estimated = (row: { checked?: boolean; unchecked?: string }) => !row.checked && row.unchecked !== undefined;

/** The items whose state changes in each project. The rows of one project come from the same kind
 * of check (`comparableRows`), so a missing cell is an item that is not there. A token count
 * alone is no item change: the project's count line shows it. */
export function projectChanges(before: ProjectReach[], after: ProjectReach[], adoption?: { source: string; dest: string }, estimates?: ReadonlySet<string>) {
	const priorPath = (file: string) => adoption && under(file, adoption.dest) ? adoption.source + file.slice(adoption.dest.length) : file;
	// One item can show at two spellings: through a project's link and at its bundle.
	const physical = new Map<string, string>();
	const canonical = (file: string) => {
		let found = physical.get(file);
		if (found === undefined) { found = canonicalPath(file); physical.set(file, found); }
		return found;
	};
	const key = (cell: ProjectCell, file: string) => `${cell.kind}\0${canonical(file)}\0${cell.name}`;
	return before.flatMap((prior, i) => {
		const next = after[i];
		if (!next) return [];
		const old = new Map(prior.cells.map(cell => [key(cell, cell.path), cell]));
		const current = new Map(next.cells.map(cell => [key(cell, priorPath(cell.path)), cell]));
		const items = [...new Set([...old.keys(), ...current.keys()])].flatMap(id => {
			const was = old.get(id), now = current.get(id);
			if (was && now && was.open === now.open && was.reason === now.reason && was.list === now.list
				&& (was.shadowedBy && canonical(was.shadowedBy)) === (now.shadowedBy && canonical(priorPath(now.shadowedBy)))
				&& was.loadedAs === now.loadedAs) return [];
			const { kind, name, path } = (now ?? was)!;
			const loadedBefore = was?.open ? was.loadedAs ?? name : undefined, loadedAfter = now?.open ? now.loadedAs ?? name : undefined;
			// A name change while it loads (`docs` → `a/docs`), or an item that starts to load under another name.
			const renamed = loadedBefore && loadedAfter ? loadedBefore !== loadedAfter : loadedAfter !== undefined && loadedAfter !== name;
			return [{ kind, name, path, before: was?.open ? "on" : was?.reason ?? "not present",
				after: now?.open ? "on" : now?.reason ?? "not present", shadowedBy: now?.shadowedBy,
				...(renamed && { ...(loadedBefore && { loadedBefore }), loadedAfter }) }];
		});
		const estimate = estimates?.has(prior.path) || estimated(prior) || estimated(next);
		return items.length ? [{ project: prior.path, ...(estimate && { estimate: true as const }), items }] : [];
	});
}

/** Rows to compare for each project. omp's check and Kit's estimate disagree on every item that
 * only omp decides (built-in agents, what an extension loads, live token counts), so a project with
 * one checked row and one estimate compares two estimates. A folder with no forecast (`skip`) has
 * nothing to compare. Returns the rows and the projects that compare estimates. */
function comparableRows(before: ProjectReach[], after: ProjectReach[],
	estimateRows: (side: "before" | "after", dirs: string[]) => ProjectReach[], skip?: string) {
	const mixed = before.flatMap((row, i) => row.path !== skip && after[i] && Boolean(row.checked) !== Boolean(after[i].checked) ? [i] : []);
	const fresh = (side: "before" | "after", rows: ProjectReach[]) => {
		const dirs = mixed.filter(i => rows[i].checked).map(i => rows[i].path);
		const byPath = new Map((dirs.length ? estimateRows(side, dirs) : []).map(row => [row.path, row]));
		// The folder with no forecast keeps no cells on either side: no item change.
		return rows.map(row => row.path === skip ? { ...row, cells: [] } : byPath.get(row.path) ?? row);
	};
	return { before: fresh("before", before), after: fresh("after", after), estimates: new Set(mixed.map(i => before[i].path)) };
}

function projectListReach(reach: ListReach, policy: SpheresFile, before: ProjectReach[], after: ProjectReach[]) {
	const copies = new Set(reach.copies);
	for (const project of [...before, ...after]) for (const cell of project.cells)
		if (`${cell.kind}:${cell.name}` === reach.item) copies.add(cell.path);
	reach.copies = [...copies].sort();
	const impact = (cells: ProjectCell[]): ListImpact | undefined => {
		if (!cells.length) return undefined;
		if (cells.some(cell => cell.open)) return { open: true, reason: "unlisted", list: null };
		const first = cells[0];
		if (first.list) return { open: false, reason: first.reason === "deny" ? "deny" : "restricted", list: first.list };
		return { open: false, reason: first.reason === "disabled in file" ? "file" : "settings", list: null };
	};
	const byProject = new Map<string, { before: ProjectCell[]; after: ProjectCell[] }>();
	reach.projects = before.map((old, i) => {
		const was = old.cells.filter(cell => copies.has(cell.path) && `${cell.kind}:${cell.name}` === reach.item);
		const now = after[i].cells.filter(cell => copies.has(cell.path) && `${cell.kind}:${cell.name}` === reach.item);
		byProject.set(old.path, { before: was, after: now });
		const open = new Map(now.map(cell => [cell.path, cell.open]));
		return { path: old.path, cells: was.flatMap(cell => open.has(cell.path) && cell.open !== open.get(cell.path)
			? [{ path: cell.path, before: cell.open, after: open.get(cell.path)! }] : []) };
	});
	if (policy.present) for (const entry of reach.spheres) {
		const sphere = policy.spheres.find(sphere => sphere.name === entry.sphere);
		const folder = sphere && projectsFolderOf(sphere);
		const result = folder && byProject.get(folder);
		if (result) {
			entry.before = impact(result.before);
			entry.after = impact(result.after);
		}
	}
}

/**
 * The items an allow can turn: the asked one, then each other item on this host (not on the Shelf) that an entry of
 * `opens` matches. A copied pattern opens all of them in every sphere that gets the new allow list, inherited too.
 */
function allowTargets(scan: Scan, item: Item, opens: readonly string[]): string[] {
	const out = new Set([`${item.kind}:${item.name}`]);
	for (const other of scan.items) {
		if (other.bundle !== null && scan.bundles.find(b => b.path === other.bundle)?.kind === "shelf") continue;
		if (opens.some(entry => itemMatches(entry, { kind: other.kind as ItemKind, id: other.name }))) out.add(`${other.kind}:${other.name}`);
	}
	const [asked, ...others] = out;
	return [asked, ...others.sort()];
}

function planList<T extends Scan>(p: Planner, req: Request, item: Item,
	scan: T, scanKit: (options?: ScanOptions) => T, project: ProjectKit<T>) {
	if (item.kind === "rule") requireRuleSupport(p.scan.home, p.scan.agentDir);
	const copies = p.scan.items.filter(other => other.kind === item.kind && other.name === item.name).map(other => other.path).sort();
	let allowed: string[] = [];
	const draftEdits = (raw: Raw, policy: SpheresFile): ListChange => {
		if (req.op !== "allow") return listEdits(raw, policy, req, item, p.scan.home);
		const draft = allowEdits(raw, policy, req, item, p.scan.home);
		for (const note of draft.notes) p.warnings.add(note);
		allowed = allowTargets(p.scan, item, draft.opens ?? []);
		return draft;
	};
	let owner: Owner;
	try {
		owner = p.owner(p.ctx.policy, "policy");
	} catch (error) {
		if (!(error instanceof KitRefusal) || !error.actions.includes("Enroll source, target and adapter") ||
			!p.scan.policy.present || p.scan.policy.owner !== "hand") throw error;
		const doc = document(readText(real(p.ctx.policy)), "policy");
		const original = doc.data, linked = hasBasedOnPolicy(original);
		const shown = linked ? document(JSON.stringify(resolveBasedOn(original, p.scan.home).raw), "policy").data : original;
		const draft = draftEdits(shown, p.scan.policy);
		if (!draft.edits.length) refuse("The policy already has this value");
		patch(shown, draft.edits, p.ctx.policy);
		const next = linked ? prepareBasedOn(original, shown, "effective", { home: p.scan.home }) : shown;
		const candidate = parseSpheresFile(JSON.stringify(next), p.scan.home);
		if (!candidate.present || candidate.problems.length) refuse(`The policy candidate is invalid: ${JSON.stringify(candidate.problems)}`);
		const issue = ruleOverlayProblem(candidate, draft.list);
		if (issue) refuse(issue);
		const policy = selectRulePolicy(candidate, p.scan.home, () => ruleProfileSupport(p.scan.home, p.scan.agentDir)).policy;
		if (req.op === "allow") for (const line of allowEffects(p.scan.policy, policy, req.spheres![0], allowed)) p.warnings.add(line);
		// The person pastes this edit: an older extension on the host would load what it denies.
		if (projectDenyGrows(p.scan.policy, policy)) requireProjectDenySupport(p.scan.home, p.scan.agentDir);
		const reach = listReach(p.scan.policy, policy, draft, copies, p.scan.home);
		const changed = scanKit({ policy, items: scan.items, chezmoi: false });
		const folders = targets(policy, req.projects, p.scan.policy);
		projectListReach(reach, changed.policy, summarize(scan, folders, project).projects, summarize(changed, folders, project).projects);
		// A pasted patch has no journal step to publish materialized fields.
		const edits = linked ? policyMembershipEdits(original, next, draft.edits, candidate.links, true) : draft.edits;
		throw new CopyListEdit(error, { target: p.ctx.policy, edits, reach });
	}
	const source = document(readText(owner.physical), "policy");
	const baseline = parseSpheresFile(source.render(), p.scan.home);
	const policy = draftPolicy(baseline, p.scan.home);
	const draft = draftEdits(basedOn(source.data) ? resolveBasedOn(source.data, p.scan.home).raw : source.data, policy);
	p.policyEdit(draft.edits, { kind: "list", key: draft.list, item: { kind: draft.kind, id: draft.id }, touchesReferences: draft.touchesReferences });
	// Templates resolved: a sphere based on a holder or on the asked sphere takes the new list unless its own
	// exceptions stop it. Each sphere whose startup access turns, other than the asked one, is a surprise.
	if (req.op === "allow") for (const line of allowEffects(p.scan.policy, p.policy, req.spheres![0], allowed)) p.warnings.add(line);
	p.reach = listReach(p.scan.policy, p.policy, draft, copies, p.scan.home);
	p.listLift = !draft.adding;
}

export const folderOwnerChecks = (op: string) => ["setup-folder", "init-existing", "adopt-bundle"].includes(op.replace(/^undo-/, ""));

export function checkExtraOwners(check: HostOwnerCheck, ctx: LocalState, op: string, access: readonly Access[], steps: readonly Step[]) {
	const files = new Set<string>();
	if (folderOwnerChecks(op)) {
		for (const step of steps) {
			if (step.type === "check-staged" || step.type === "deploy" || step.type === "patch" && step.format === "policy") continue;
			for (const file of stepPaths(step)) files.add(file);
		}
	} else {
		const explicit = access.filter(({ owner, use }) => owner.kind === "chezmoi" || owner.kind === "stow" ||
			"checkConfig" in owner && owner.checkConfig || use === "policy");
		for (const step of steps) {
			// Access already covers the main item paths. These effects can write
			// other paths without granting permission to edit items there.
			const extra = step.type === "hold-folders" || step.type === "return-folder" || step.type === "mkdir" || step.type === "rmdir"
				|| (op === "delete" || op === "undo-delete") && (step.type === "file" || step.type === "move" || step.type === "copy" || step.type === "publish" || step.type === "retire");
			if (!extra) continue;
			for (const file of stepPaths(step)) {
				if (under(ctx.config, file) || explicit.some(({ path, owner }) => under(file, path) || under(file, owner.physical) ||
					"checkConfig" in owner && owner.checkConfig && under(file, owner.base))) continue;
				files.add(file);
			}
		}
	}
	check([...files]);
}

// A link is identified by its spelling, not itemAt's real path. No inventory or
// project preview: those would read the target and collapse aliases of one skill.
function removeLink(ctx: LocalState, request: Request, scan: Scan, id: string): Plan {
	const file = absolute(request.path);
	const manifest = (request.kind === undefined || request.kind === "skill") && path.basename(file) === "SKILL.md"
		&& scan.bundles.some(bundle => path.dirname(path.dirname(file)) === path.join(bundle.path, "skills"));
	const link = manifest ? path.dirname(file) : file;
	const parent = path.dirname(link), name = path.basename(link);
	const bundle = scan.bundles.find(b => b.path === path.dirname(parent));
	const folder = path.basename(parent);
	const kind = folder === "skills" ? "skill" : folder === "agents" ? "agent" : folder === "rules" ? "rule" : folder === "commands" ? "command" : undefined;
	if (!bundle || bundle.managedSource || !["sphere", "global", "external", "shelf"].includes(bundle.kind)
		|| !kind || name.startsWith(".") || (request.kind !== undefined && request.kind !== kind)
		|| kind !== "skill" && (file !== link || !name.endsWith(".md") && !(kind === "rule" && name.endsWith(".mdc"))))
		refuse(`Choose a Kit item link: ${file}`);
	const dir = stat(plainPath(parent));
	if (!dir?.isDirectory() || managedSourceAt(parent)) refuse(`Kit cannot change this folder: ${parent}`);
	const info = stat(link);
	if (!info?.isSymbolicLink()) refuse(`This item is not a link: ${link}`);
	const owner = authorize(ctx, link, "link", files => checkHostOwners(scan.home, files, [], true));
	const bytes = fs.readlinkSync(link, { encoding: "buffer" }), target = bytes.toString();
	if (!bytes.equals(Buffer.from(target))) refuse(`Kit cannot record the exact link target: ${link}`);
	const selection = [{ kind, path: file, name: kind === "skill" ? name : path.parse(name).name }];
	const warnings = owner.kind === "git" ? [`Git: ${owner.git}. Kit leaves changes uncommitted.`] : [];
	return { version: 1, id, op: request.op, selection, warnings, surprises: warnings, before: { projects: [] }, after: { projects: [] },
		access: [{ path: link, use: "link", owner }],
		steps: [{ type: "link", path: link, target, create: false, parent: nodeId(dir), original: nodeId(info),
			...(dir.dev !== stat(ctx.dir)?.dev && { localStage: true as const }) }] };
}

export function buildPlan<T extends Scan>(ctx: LocalState, request: Request, scan: T, scanKit: (options?: ScanOptions) => T, project: ProjectKit<T>,
	id = randomUUID(), createdAt = Date.now()): Plan {
	if (request.newProject !== undefined || request.destinations !== undefined || request.without !== undefined) {
		if (request.op !== "attach-bundle" || request.newProject !== true || !Array.isArray(request.inProjects) || request.inProjects.length !== 1 ||
			!Array.isArray(request.destinations) || !Array.isArray(request.without ?? []) ||
			Object.keys(request).some(key => !["op", "newProject", "inProjects", "destinations", "without"].includes(key)))
			refuse("Use attach-bundle with newProject, one project, and lists of bundle paths in destinations and without");
	}
	if (request.op === "remove-link") return removeLink(ctx, request, scan, id);
	const p = new Planner(ctx, scan, id, folderOwnerChecks(request.op));
	p.consentMissing = [];
	// A folder without consent comes first: another refusal can follow from planning on without it.
	try { return planWith(p, ctx, request, scan, scanKit, project, id, createdAt); }
	catch (error) { throw consentAsk(p) ?? error; }
}

/** One ask for every folder the plan writes without consent; `ConsentRequired.folders` names them in plan order. */
function consentAsk(p: Planner) {
	const missing = p.consentMissing;
	if (!missing?.length) return;
	const folders = [...new Set(missing.flatMap(error => error.folders.length ? error.folders : consentFolder(p.scan, error.file) ?? []))];
	return new ConsentRequired(missing[0].file, folders[0], folders);
}

/**
 * The folder to ask consent for when Kit writes `file`: its bundle, or behind a link the folder that holds the bytes.
 * A bundle that does not exist yet (a sphere's first own item) counts when its parent does: Allow makes it empty.
 * Undefined when there is no folder to allow.
 */
export function consentFolder(scan: Scan, file: string) {
	const roots = scan.bundles.filter(bundle => under(file, bundle.path) && stat(exists(bundle.path) ? bundle.path : path.dirname(bundle.path))?.isDirectory());
	roots.sort((a, b) => b.path.length - a.path.length);
	let folder = roots[0]?.path ?? path.dirname(file);
	if (!exists(folder)) return roots.length ? folder : undefined;
	// Behind a link, ask for the folder that holds the bytes: the first link at or below the bundle.
	const physical = real(file);
	if (physical !== file && !under(physical, folder)) {
		let dir = folder;
		for (const part of ["", ...path.relative(folder, file).split(path.sep)]) {
			dir = path.join(dir, part);
			const reached = real(dir);
			if (reached === dir) continue;
			folder = stat(reached)?.isDirectory() ? reached : path.dirname(reached);
			break;
		}
		// A second link can lead out of that folder. Consent must cover where the bytes are.
		if (!under(physical, folder)) folder = path.dirname(physical);
	}
	return stat(folder)?.isDirectory() ? folder : undefined;
}

/** Only the empty folder at first start can skip the check of existing items and nested projects. */
export function checkNewProject(folder: string) {
	if (fs.readdirSync(folder).some(name => name !== ".git" && name !== ".DS_Store"))
		refuse(`The project folder is not empty: ${folder}`);
}

/** A project attachment changes only its own bundles field. Keep the raw spellings and order of the other
 * entries, even when several keys or bundle paths resolve to the same folder on this host. A first start can
 * add and take off several bundles, and the ones that the entry already has as asked need no write. */
function projectBundle(p: Planner, request: Request) {
	const { home, bundles } = p.scan;
	if (request.spheres !== undefined || !Array.isArray(request.inProjects) || request.inProjects.length !== 1)
		refuse("Choose one project in inProjects and no spheres");
	const adding = request.op === "attach-bundle", starting = request.newProject === true;
	const create = adding && !p.scan.policy.present && p.scan.policy.reason === "no file";
	const policy = create ? parseSpheresFile(EMPTY_SPHERES_FILE, home) : p.scan.policy;
	if (!policy.present || policy.problems.length) refuse("Check the spheres file before changing project bundles", "Open in editor");
	const folder = canonicalPath(absolute(request.inProjects[0])), canonicalHome = canonicalPath(home);
	if (adding && !projectBundleScope(policy, folder, canonicalHome))
		refuse("Choose a project, not home, a sphere folder or an ancestor of either");
	if (adding && !stat(folder)?.isDirectory()) refuse(`Choose an existing project folder: ${folder}`);
	if (starting) checkNewProject(folder);
	const kit = kitFolderOf(policy, home);
	// A path kept by Move to Kit still names the bundle that the scan shows at its new location.
	const moved = new Map(Object.entries(kit?.bundles ?? {}).map(([name, record]) =>
		[canonicalPath(record.source), canonicalPath(path.join(kit!.path, "bundles", name))]));
	const place = (file: string) => { const at = canonicalPath(file); return moved.get(at) ?? at; };
	/** The bundles at these paths, and the one of them that an entry of the list names. */
	const named = (inputs: readonly unknown[], attach: boolean) => {
		const roots = new Map<string, string>();
		for (const input of inputs) {
			const target = absolute(input), real = place(target);
			const bundle = bundles.find(row => row.path === target) ?? bundles.find(row => canonicalPath(row.path) === real);
			if (attach && (bundle?.kind !== "sphere" || bundle.managedSource || !projectBundleScope(policy, real, canonicalHome)
				|| !stat(bundle.path)?.isDirectory())) refuse(`This project cannot use this bundle: ${target}`);
			roots.set(real, bundle?.path ?? target);
		}
		return { dirs: [...roots.values()], of(entry: unknown) {
			const file = normalize(entry, home);
			return file === null ? undefined : roots.get(place(file));
		} };
	};
	const use = named(starting ? request.destinations! : adding ? [request.destination] : [], true);
	const stop = named(starting ? request.without ?? [] : adding ? [] : [request.destination], false);
	const had = new Set<string>(), removed = new Set<string>();
	const lists = new Map<string, { before: Value; entries: unknown[] }>();
	let key = portablePath(folder, home);
	if (isMap(policy.raw.projects)) for (const spelling of Object.keys(policy.raw.projects)) {
		const local = normalize(spelling, home);
		if (local === null || canonicalPath(local) !== folder) continue;
		key = spelling;
		const before = get(policy.raw, ["projects", key, "bundles"]);
		if (!before.present) continue;
		if (!Array.isArray(before.value)) refuse(`The bundles of ${key} are not a list`);
		const entries = before.value.filter(entry => {
			const on = use.of(entry), off = on ? undefined : stop.of(entry);
			if (on) had.add(on);
			if (off) removed.add(off);
			return !off;
		});
		if (entries.length !== before.value.length) lists.set(key, { before, entries });
	}
	if (adding && !starting && had.size) refuse(`${folder} already has this project bundle`);
	const added = use.dirs.filter(dir => !had.has(dir));
	if (added.length) {
		const before = get(policy.raw, ["projects", key, "bundles"]);
		const entries = lists.get(key)?.entries ?? (Array.isArray(before.value) ? before.value : []);
		lists.set(key, { before, entries: [...entries, ...added.map(dir => portablePath(dir, home))] });
	}
	const edits: Edit[] = [...lists].map(([key, { before, entries }]) => {
		const keys = ["projects", key, "bundles"];
		return entries.length ? { keys, before, after: value(entries), parents: [0, 1].filter(i => !get(policy.raw, keys.slice(0, i + 1)).present) }
			: { keys, before, after: absent, parents: [0, 1] };
	});
	if (edits.length) p.policyEdit(edits, { kind: "bundle", key: starting ? folder : added[0] ?? stop.dirs[0] }, create);
	else if (!starting) refuse(`${folder} does not have this project bundle`);
	for (const [verb, dirs] of [["Use", added], ["Stop using", [...removed]]] as const) for (const dir of dirs) {
		const warning = `${verb} ${dir} in ${folder}`;
		p.warnings.add(warning);
		p.routine.add(warning);
	}
	return { folder, added, removed: [...removed] };
}

function planWith<T extends Scan>(p: Planner, ctx: LocalState, request: Request, scan: T, scanKit: (options?: ScanOptions) => T, project: ProjectKit<T>,
	id: string, createdAt: number): Plan {
	const op = request.op;
	const selection: NonNullable<Plan["selection"]> = [];
	let destinationLabel: string | undefined;
	// The verb that Recent changes shows for a first start.
	let startOp = op;
	let refreshRename: Plan["refreshRename"], renamed: Plan["renamed"];
	const editSurprises: string[] = [];
	// Each item a move or a delete takes, as it is and as it then is (none once deleted).
	const moved: [Item, Item | undefined][] = [];
	// An edit that cannot change what loads (`loadsTheSame`).
	let inert = false;
	let learnedMove: { name: string; path: string; destination: string } | undefined;
	if (request.learnedSphere !== undefined) {
		if (op !== "file-in" || request.items || request.replace || typeof request.learnedSphere !== "string")
			refuse("Choose one learned skill and one sphere");
		const root = scan.bundles.find(bundle => bundle.kind === "learned")?.path;
		const skills = scan.items.filter(item => item.bundle === root && item.kind === "skill" && item.name === request.name);
		const dest = scan.bundles.find(bundle => bundle.kind === "sphere" && bundle.ownSphere === request.learnedSphere);
		if (!dest || skills.length !== 1) refuse("Choose one learned skill and a sphere with a bundle");
		if (!stat(plainPath(skills[0].path))?.isFile()) refuse("Choose a regular managed SKILL.md file");
		learnedMove = { name: skills[0].name, path: skills[0].path, destination: dest.path };
		request = { ...request, path: learnedMove.path, kind: "skill", destination: dest.path };
	}
	let kitFolder: Plan["kitFolder"], adoption: ReturnType<typeof adoptFolder> | undefined, restore: Plan["restore"];
	if (op === "restore-policy") restore = restorePolicy(p, request);
	else if (op === "setup-folder") kitFolder = setupFolder(p, request);
	else if (op === "init-existing") kitFolder = linkExisting(p, request);
	else if (op === "claim-owner") claimOwner(p);
	else if (op === "adopt-bundle") {
		adoption = adoptFolder(p, request);
		kitFolder = { path: adoption.dest, source: adoption.source, moves: adoption.moves, stays: adoption.stays, unchecked: adoption.unchecked };
		destinationLabel = adoption.dest;
		selection.push({ kind: "bundle", path: adoption.source, name: path.basename(adoption.dest) });
	} else if (op === "new-sphere" || op === "break-link" || op === "relink") {
		p.updateBasedOn(request);
		destinationLabel = request.destination;
	} else if (op === "detach-bundle" || op === "attach-bundle" && request.inProjects !== undefined) {
		const { folder, added, removed } = projectBundle(p, request), dirs = added.length ? added : removed;
		if (!added.length) startOp = "detach-bundle";
		// A start's row in Recent changes has only these names: a sphere's own bundle takes the name of its folder.
		for (const dir of dirs) selection.push({ kind: "bundle", path: dir,
			name: request.newProject && path.basename(dir) === ".agents" ? path.basename(path.dirname(dir)) : path.basename(dir) });
		if (!request.newProject) {
			destinationLabel = dirs[0];
			request = { ...request, destination: dirs[0], inProjects: [folder], projects: [...(request.projects ?? []), folder] };
		}
	} else if (op === "attach-bundle") {
		// Also use: a bundle that Kit already shows joins one sphere's `bundles`, and its items reach that sphere.
		if (!scan.policy.present) refuse("Configure spheres before attaching a bundle");
		const dir = absolute(request.destination);
		const bundle = scan.bundles.find(row => row.path === dir);
		if (!bundle || bundle.kind !== "sphere") refuse(`Kit does not attach this bundle: ${dir}`);
		if (bundle.managedSource) refuse("Use this Git source in a sphere from its details", "Open source");
		if (!request.spheres?.length) refuse("Choose at least one sphere");
		destinationLabel = dir;
		selection.push({ kind: "bundle", path: dir, name: path.basename(dir) });
		const edits: Edit[] = [];
		for (const name of new Set(request.spheres)) {
			const sphere = scan.policy.spheres.find(s => s.name === name);
			if (!sphere) refuse(`No such sphere: ${name}`);
			if (sphere.bundles.some(root => canonicalPath(root) === canonicalPath(dir))) refuse(`${name} already uses this bundle`);
			const edit = membership(scan.policy.raw, ["spheres", { sphere: name }, "bundles"], portablePath(dir, scan.home), true);
			if (edit) edits.push(edit);
			p.warnings.add(`Attach ${dir} to ${name}`);
			p.routine.add(`Attach ${dir} to ${name}`);
		}
		p.policyEdit(edits, { kind: "bundle", key: dir });
		// Every other sphere that gets the bundle through this one (Also use, a template): from the spheres file,
		// so a sphere with no project to check counts too.
		for (const sphere of bundleReach(p.policy, scan.home, dir)) {
			if (!request.spheres.includes(sphere) && !bundleReach(scan.policy, scan.home, dir).includes(sphere))
				p.warnings.add(`${sphere} also gets ${path.basename(dir)}`);
		}
	} else if (op === "new-bundle") {
		const dir = request.destination === undefined && typeof request.name === "string" && NAME_RE.test(request.name)
			? path.join(ctx.kit, "bundles", request.name) : absolute(request.destination);
		destinationLabel = dir;
		const owner = p.owner(dir, "create");
		if (exists(dir) || exists(owner.physical)) refuse(`The bundle already exists: ${dir}`);
		if (owner.kind === "chezmoi") {
			const config = owner.enrollment.config;
			const source = path.join(path.dirname(owner.physical), `private_${path.basename(owner.physical)}`);
			if (exists(source) || Object.keys(managed(config, dir)).length) refuse(`chezmoi already owns a bundle at ${dir}`);
			if (!stat(path.dirname(dir))?.isDirectory() || !stat(path.dirname(owner.physical))?.isDirectory())
				refuse(`Create the managed parent through chezmoi before adding ${dir}`, "Open source");
			p.builder.mkdir(dir);
			const targetDigest = hash(JSON.stringify([{ name: "", type: "dir", mode: 0o700 }]));
			p.builder.steps.push({ type: "chez-add", config, target: dir, source, targetDigest });
		} else {
			p.builder.mkdir(owner.physical);
			if (owner.kind === "stow") {
				if (real(dir) === dir) p.stowLink(owner, dir);
				p.builder.made.add(dir);
			}
		}
		// A bundle with no sphere, or attached to the spheres the request names, is what was asked.
		if (!request.spheres?.length) {
			p.warnings.add("This bundle has no sphere attachments");
			p.routine.add("This bundle has no sphere attachments");
		}
		if (request.spheres?.length) {
			if (!scan.policy.present) refuse("Configure spheres before attaching a bundle");
			const edits: Edit[] = [];
			for (const name of new Set(request.spheres)) {
				const sphere = scan.policy.spheres.find(s => s.name === name);
				if (!sphere) refuse(`No such sphere: ${name}`);
				const keys = ["spheres", { sphere: name }, "bundles"];
				const edit = membership(scan.policy.raw, keys, portablePath(dir, scan.home), true);
				if (edit) edits.push(edit);
				p.warnings.add(`Attach ${dir} to ${name}`);
				p.routine.add(`Attach ${dir} to ${name}`);
			}
			if (edits.length) p.policyEdit(edits, { kind: "bundle", key: dir });
		}
	} else {
		const planOne = (request: Request) => {
			const item = itemAt(scan, request);
			selection.push({ path: item.path, name: item.name, kind: item.kind });
			if (["deny", "lift", "allow", "other-list", "new-list"].includes(op)) planList(p, request, item, scan, scanKit, project);
			else {
				const from = bundleAt(scan, item, op);
				const sourcePath = op === "edit" || item.kind === "mcp" ? item.path : itemRoot(item);
				const learned = from.kind === "learned";
				if (learned && op !== "move" && op !== "replace" && op !== "file-in" && op !== "delete") refuse("Kit can only move or delete Learned skills");
				// Keep the old request readable so an approved draft can still be rebuilt.
				if (op === "file-in" && !learned) refuse("This legacy operation only moves items out of Learned");
				const src = p.owner(sourcePath, learned ? "learned" : "item");
				if (op === "edit" || op === "rename") {
					if (from.kind === "shelf") refuse("Move the item out of the Shelf before editing");
					const name = newName(item, request), format = item.kind === "mcp" ? "mcp" : item.kind === "rule" ? "rule" : "markdown";
					const editOwner = sourcePath === item.path ? src : p.owner(item.path);
					if (format === "rule") checkRuleEdit("", request);
					const doc = document(readText(editOwner.physical), format);
					const edits: Edit[] = [];
					for (const [key, field] of Object.entries(request.fields ?? {})) {
						if (item.kind === "mcp" && key === "name") continue;
						fieldCheck(key, () => validField(item.kind, key, field));
						const keys = item.kind === "mcp" ? ["mcpServers", item.name, key] : [key];
						const before = get(doc.data, keys), after = field === null ? absent : value(field);
						if ((request.expected && Object.hasOwn(request.expected, key)) || (request.expectedPresent && Object.hasOwn(request.expectedPresent, key))) {
							const expected = request.expected?.[key];
							const present = request.expectedPresent?.[key] ?? (expected !== null);
							if (!compare(before, present ? value(expected ?? null) : absent))
								throw new FieldRefusal(`The field ${key} changed in ${item.path}`, key, true);
						}
						if (!compare(before, after)) edits.push({ keys, before, after });
					}
					inert = op === "edit" && !request.items && !request.checkLoads && name === item.name && loadsTheSame(scan, item, edits);
					let next = { ...item, name };
					if (name !== item.name && scan.items.some(other => other.bundle === item.bundle && other.kind === item.kind && other.name === name))
						throw new FieldRefusal(`An item with the new name is already in ${from.path}`, "name");
					if (name !== item.name) editSurprises.push(...renameSurprises(scan, item, name));
					if (name !== item.name && item.kind === "mcp") {
						patch(doc.data, edits, item.path);
						const old = get(document(readText(editOwner.physical), format).data, ["mcpServers", item.name]);
						p.patch(item.path, editOwner, format, [{ keys: ["mcpServers", item.name], before: old, after: absent },
							{ keys: ["mcpServers", name], before: absent, after: get(doc.data, ["mcpServers", item.name]) }]);
					} else {
						if (name !== item.name) {
							const root = renameTarget(item, name);
							if (edits.length) p.patch(item.path, editOwner, format, edits);
							const lastEdit = p.builder.steps.length - 1;
							p.moveFile(itemRoot(item), root, p.owner(itemRoot(item)), p.owner(root));
							if (edits.length) refreshRename = { after: lastEdit, through: p.builder.steps.length };
							next.path = path.join(root, path.relative(itemRoot(item), item.path));
						} else if (edits.length) p.patch(item.path, editOwner, format, edits);
					}
					if (Object.hasOwn(request.fields ?? {}, "description"))
						next.description = typeof request.fields!.description === "string" && request.fields!.description ? request.fields!.description.slice(0, 1024) : undefined;
					// Turn on: the file no longer turns the item off.
					if (Object.hasOwn(request.fields ?? {}, "enabled")) {
						if (request.fields!.enabled === false) next.disabled = true;
						else delete next.disabled;
					}
					// A rule's text counts at the start of a session only while Always is on.
					if (item.kind === "rule" && Object.hasOwn(request.fields ?? {}, "alwaysApply")) {
						const body = request.fields!.alwaysApply === true ? ruleBodyLength(readText(editOwner.physical)) : 0;
						if (body) next.tokens = Math.ceil(body / 4);
						else delete next.tokens;
					}
					if (item.kind === "skill" || item.kind === "agent") next.tokens = Math.ceil((next.name.length + (next.description?.length ?? 0)) / 4);
					p.preview.splice(p.preview.indexOf(item), 1, next);
					previewAliases(p, scan, item, next);
					if (name !== item.name) renamed = { path: next.path, name };
					// The item already reaches every agent: an edit does not change who gets it.
					if (from.kind === "global") { p.warnings.add("Every agent on this host gets this"); p.routine.add("Every agent on this host gets this"); }
				} else if (op === "delete") {
					destinationLabel = "Trash";
					if (item.kind === "skill" && path.dirname(itemRoot(item)) === path.join(scan.home, ".agents", "skills"))
						p.warnings.add("Codex and OpenCode also read this folder; they lose it too.");
					// Desktop Restore writes the whole exported file, unlike Kit Undo's entry patch.
					// Give it a sibling name, never the live config or a path supplied by a server name.
					const original = item.kind === "mcp"
						? `${item.path}.${item.name.replace(/[^a-zA-Z0-9_-]/g, "_").slice(0, 80)}.json`
						: itemRoot(item);
					const t = trash(original, p.reserve(), new Date(createdAt));
					p.warnings.add(`Move ${item.name} to the Trash at ${t.target}`);
					p.routine.add(`Move ${item.name} to the Trash at ${t.target}`);
					if (t.info) { p.builder.mkdir(path.dirname(t.info)); p.builder.steps.push({ type: "file", path: t.info, text: t.text, create: true }); }
					if (item.kind === "mcp") {
						const keys = ["mcpServers", item.name], field = get(document(readText(src.physical), "mcp").data, keys);
						p.builder.mkdir(path.dirname(t.target));
						p.builder.steps.push({ type: "file", path: t.target, text: JSON.stringify({ mcpServers: { [item.name]: field.value } }) + "\n", create: true });
						p.patch(item.path, src, "mcp", [{ keys, before: field, after: absent }]);
					} else {
						p.moveFile(sourcePath, t.target, src, { kind: "plain", base: path.dirname(t.target), physical: t.target });
					}
					p.preview.splice(p.preview.indexOf(item), 1);
					previewAliases(p, scan, item);
					moved.push([item, undefined]);
				} else if (["move", "remove", "file-in", "replace"].includes(op)) {
					const defaultShelf = op === "remove" && request.destination === undefined;
					const dest = defaultShelf ? { path: ctx.shelf, kind: "shelf" } : destination(scan, request.destination, op === "remove");
					destinationLabel = defaultShelf ? "Shelf" : dest.path;
					if (dest.path === from.path) refuse("Select a different bundle");
					const conflict = p.preview.find(other => other.bundle === dest.path && other.kind === item.kind && other.name === item.name);
					if (conflict && op === "remove") refuse(`The Shelf already has ${item.name} at ${conflict.path}. Move or delete that copy first.`);
					const replace = op === "replace" || op === "file-in" && request.replace === true;
					if (replace !== Boolean(conflict)) refuse(conflict
						? `This bundle already has ${item.name}; ${request.items ? "move this item separately to use Replace" : "use Replace"}`
						: `The bundle has no ${item.name} to replace`);
					const to = conflict ? (item.kind === "mcp" ? conflict.path : itemRoot(conflict)) : targetOf(item, from, dest.path);
					const dst = p.owner(to);
					if (dest.kind === "global") p.warnings.add("Every agent on this host gets this");
					if (learned) {
						const left = op === "file-in" ? "This leaves Learned. Every sphere that did not deny it had it."
							: "New sessions that do not use this bundle may lose the moved Learned skills.";
						p.warnings.add(left);
						// Leaving Learned is what the move does: the spheres that lose it are in `loses`.
						p.routine.add(left);
					}
					if (conflict) {
						const fromShelf = from.kind === "shelf";
						const onShelf = !fromShelf && p.preview.find(other => other.bundle === ctx.shelf && other.kind === item.kind && other.name === item.name);
						if (onShelf) refuse(`The Shelf already has ${item.name} at ${onShelf.path}. Move or delete that copy first.`);
						const shelved = fromShelf ? sourcePath : targetOf(conflict, dest as Bundle, ctx.shelf), shelvedOwner = p.owner(shelved);
						p.warnings.add(`Replace moves ${conflict.path} to the Shelf`);
						if (item.kind === "mcp") {
							const keys = ["mcpServers", item.name];
							const replaced = get(document(readText(dst.physical), "mcp").data, keys);
							if (fromShelf) {
								const incoming = get(document(readText(src.physical), "mcp").data, keys);
								p.patch(to, dst, "mcp", [{ keys, before: replaced, after: incoming }]);
								p.patch(shelved, src, "mcp", [{ keys, before: incoming, after: replaced }]);
							} else {
								const toShelf = exists(shelvedOwner.physical);
								if (toShelf && get(document(readText(shelvedOwner.physical), "mcp").data, keys).present) refuse(`The Shelf already holds ${item.name}`);
								p.patch(shelved, shelvedOwner, "mcp", [{ keys, before: absent, after: replaced }], !toShelf);
								p.mcpMove(item, to, src, dst, replaced);
							}
						} else if (fromShelf) {
							const itemIdentity = evidence(src.physical)!;
							const staged = path.join(path.dirname(shelved), `.kit-replace-${p.reserve()}`);
							p.builder.move(src.physical, staged, itemIdentity);
							p.moveFile(itemRoot(conflict), shelved, dst, shelvedOwner, true);
							p.moveFile(staged, to, src, dst, true, itemIdentity);
						} else {
							p.moveFile(itemRoot(conflict), shelved, dst, shelvedOwner);
							p.moveFile(itemRoot(item), to, src, dst, true);
						}
						p.previewMove(conflict, shelved, fromShelf ? from.path : ctx.shelf);
					} else if (item.kind === "mcp") p.mcpMove(item, to, src, dst);
					else p.moveFile(itemRoot(item), to, src, dst);
					moved.push([item, p.previewMove(item, to, dest.path)]);
					previewAliases(p, scan, item);
				} else refuse(`Unknown Kit operation: ${op}`);
			}
		};
		if (!request.items) planOne(request);
		else {
			if (!["move", "remove", "file-in", "delete"].includes(op)) refuse("Pick one item for this operation");
			const touched = new Set<string>();
			for (const item of request.items) {
				const first = p.builder.steps.length;
				planOne({ ...request, path: item.path, name: item.name, kind: item.kind });
				const paths = new Set(p.builder.steps.slice(first).filter(s => s.type !== "mkdir").flatMap(stepPaths));
				for (const file of paths) for (const earlier of touched) {
					if (under(file, earlier) || under(earlier, file)) refuse(`Plan the items at ${file} separately. Their write paths overlap.`);
				}
				for (const file of paths) touched.add(file);
			}
		}
	}
	const ask = consentAsk(p);
	if (ask) throw ask;
	if (!p.builder.steps.length && op !== "init-existing" && !request.newProject) refuse("There is no change to apply");
	checkExtraOwners(p.checkChezmoi, ctx, op, p.access, p.builder.steps);
	checkHostOwners(scan.home, [...p.chezmoiPaths], [...p.chezmoiThrough]);
	if (request.newProject) {
		// Only this empty project's bundle list changes. No existing project needs an omp check.
		const plan: Plan = { version: 1, id, op: startOp, selection, access: p.access, steps: p.builder.steps, warnings: [...p.warnings],
			before: { projects: [] }, after: { projects: [] }, changes: [] };
		plan.surprises = attachSurprises(plan, p.routine, [], request);
		refusePlaintextWrites(plan.steps);
		return plan;
	}
	// A first policy also makes the Spheres bundle available.
	const rescan = op === "new-sphere" || op === "attach-bundle" && !scan.policy.present;
	const after = scanKit({ policy: p.policy, items: rescan ? undefined : p.preview, chezmoi: false });
	const launch = op === "new-sphere" && request.projectFolder !== undefined ? absolute(request.projectFolder) : undefined;
	if (launch && path.dirname(launch) !== absolute(request.destination)) refuse("Choose a project directly inside the projects folder");
	const sampleFolder = launch ?? request.destination;
	const lockForecast = p.folderFromLock && sampleFolder ? { folder: sampleFolder, reason: "Kit after setup is unchecked" } : undefined;
	const uncertain = lockForecast ?? (launch ? { folder: launch, reason: prospectiveGit(launch, p.policy) }
		: op === "new-sphere" && sampleFolder && p.builder.made.has(sampleFolder)
			? { folder: sampleFolder, reason: "New folder unchecked" } : undefined);
	const unchecked = uncertain?.reason;
	const linked = op === "new-sphere" || op === "break-link" || op === "relink";
	// Reattaching a sphere changes every sphere based on it. Approve those effects,
	// not only the one folder the person named.
	const paths = op === "init-existing" || op === "setup-folder" || op === "claim-owner" ? [] : !linked || op === "relink" || p.seeded ? targets(p.policy, request.projects, scan.policy)
		: request.projects ? [...request.projects] : (sampleFolder ? [sampleFolder] : []);
	if (op === "new-sphere" && sampleFolder && !paths.includes(sampleFolder)) paths.push(sampleFolder);
	if (paths.length) {
		p.warnings.add("Other projects are unchecked");
		p.routine.add("Other projects are unchecked");
	}
	const scopes = linked ? new Map<string, { scope: RuntimeScope; checked: boolean }>() : undefined;
	const projectSources: SourceChange[] = [];
	const projectOrders: SourceOrder[] = [];
	const planned: FileProjection = { scan, access: p.access, steps: p.builder.steps };
	const afterUncertain = uncertain && unchecked ? { folder: uncertain.folder, reason: unchecked } : undefined;
	// An edit that cannot change what loads needs no omp: Kit compares no folder, and `changes` stays empty.
	const checks = inert ? [] : paths;
	// omp checks the folders before and after the change at the same time; `summarize` then reuses each result.
	project.prepareAll?.([{ scan, folders: lockForecast ? checks.filter(dir => dir !== lockForecast.folder) : checks },
		{ scan: after, folders: afterUncertain ? checks.filter(dir => dir !== afterUncertain.folder) : checks, files: planned }]);
	const before = summarize(scan, checks, project, undefined, undefined,
		scopes ? (dir, scope, checked) => { scopes.set(dir, { scope, checked }); } : undefined, lockForecast);
	let setupScope: RuntimeScope | undefined;
	const projected = summarize(after, checks, project, p.builder.made, planned,
		scopes ? (dir, scope, checked) => {
			if (op === "new-sphere" && dir === sampleFolder) { setupScope = scope; return; }
			const old = scopes.get(dir);
			if (!old) return;
			const unchecked = !checked || !old.checked;
			for (const change of changedSources(old.scope, scope))
				projectSources.push({ ...change, project: dir, ...(unchecked && { unchecked: true }) });
			for (const order of changedSourceOrders(old.scope, scope))
				projectOrders.push({ ...order, project: dir, ...(unchecked && { unchecked: true }) });
			if (op !== "relink") return;
			const delta = scopeChanges(dir, old.scope, scope);
			const note = unchecked ? " · What loads is unchecked" : "";
			for (const change of delta.policyChanges) p.warnings.add(`${dir}: ${change.after.open ? "allows" : "denies"} ${change.member}${note}`);
			for (const change of delta.patternChanges) p.warnings.add(`${dir}: ${change.added ? "add" : "remove"} ${change.mode} pattern ${change.member} · What loads is unchecked`);
		} : undefined, afterUncertain);
	if ((op === "attach-bundle" || op === "detach-bundle") && request.inProjects && destinationLabel) {
		const folder = request.inProjects[0], key = canonicalPath(destinationLabel);
		for (const [i, next] of projected.projects.entries()) {
			const old = before.projects[i];
			const loaded = old.bundles.some(dir => canonicalPath(dir) === key);
			const loads = next.bundles.some(dir => canonicalPath(dir) === key);
			if (next.path === folder) {
				if (estimated(old) || estimated(next)) p.warnings.add(`${folder}: omp did not check the project bundle`);
				else if (op === "detach-bundle" && loads) p.warnings.add(`${folder}: still gets ${destinationLabel} from another source`);
				else if (op === "attach-bundle" && !loads) p.warnings.add(`${folder}: does not load ${destinationLabel}`);
			} else if (loaded !== loads && canonicalPath(next.path) !== folder)
				p.warnings.add(`${next.path}: also ${loads ? "gets" : "loses"} ${destinationLabel}`);
		}
	}
	if (op === "relink" && p.policy.present) {
		const checked = new Set(projected.projects.filter(row => row.checked).flatMap(row => row.spheres));
		for (const sphere of relinkDependants(p.policy, request.name as string)) {
			p.warnings.add(checked.has(sphere) ? `Affected sphere: ${sphere}` : `${sphere}: no project checked`);
			const old = scan.policy.present && scan.policy.spheres.find(row => row.name === sphere);
			const next = p.policy.spheres.find(row => row.name === sphere);
			for (const side of ["allow", "deny"] as const) {
				const a = old ? old[side] : [], b = next?.[side] ?? [];
				for (const list of new Set([...a, ...b])) if (a.includes(list) !== b.includes(list))
					p.warnings.add(`${sphere}: ${b.includes(list) ? "add" : "remove"} ${side} ${list} · Other projects unchecked`);
			}
		}
	}
	if (adoption && kitFolder && adoption.converts.length) {
		const { source, dest, converts } = adoption;
		const canCheckAll = p.policy.present && p.policy.spheres.every(s => [...sphereFolders(s)].some(dir => paths.includes(dir)))
			&& before.projects.every(comparable) && projected.projects.every(comparable);
		if (request.alsoUse) {
			if (!canCheckAll || !sameAttachmentOrder(scan.policy, p.policy, scan.home, source, dest) || !sameAdoptionReach(before.projects, projected.projects, source, dest))
				refuse("Kit cannot confirm that Also use keeps the same items and attachment order", "Keep the paths");
			kitFolder.convert = kitFolder.alsoUse = true;
		} else if (canCheckAll && p.policy.present) {
			const previous = p.policy.raw, doc = document(JSON.stringify(previous), "policy");
			patch(doc.data, converts, ctx.policy);
			const converted = parseSpheresFile(hasBasedOnPolicy(previous)
				? JSON.stringify(prepareBasedOn(previous, doc.data, "effective", { home: scan.home }))
				: doc.render(), scan.home);
			if (converted.present && !converted.problems.length && sameAttachmentOrder(scan.policy, converted, scan.home, source, dest)) {
				const other = scanKit({ policy: converted, items: p.preview, chezmoi: false });
				const candidate = summarize(other, paths, project, p.builder.made, { scan, access: p.access, steps: p.builder.steps });
				kitFolder.convert = sameAdoptionReach(before.projects, candidate.projects, source, dest);
			}
		}
	}
	if (adoption && p.policy.present) for (const sphere of p.policy.spheres) {
		if (![...sphereFolders(sphere)].some(folder => paths.includes(folder))) p.warnings.add(`${sphere.name}: no projects folder to check what loads`);
	}
	// Kit's estimate of a folder: the same reading `project` falls back to when omp's check fails.
	const estimateKit: ProjectKit<T> = (candidate, dir, planned) => project(candidate, dir, planned, undefined, "folder");
	const compared = comparableRows(before.projects, projected.projects, (side, dirs) => side === "before"
		? summarize(scan, dirs, estimateKit).projects : summarize(after, dirs, estimateKit, p.builder.made).projects, uncertain?.folder);
	const changes = projectChanges(compared.before, compared.after, adoption, compared.estimates);
	if (p.reach) {
		projectListReach(p.reach, p.policy, compared.before, compared.after);
		// One copy is the item itself; more copies are files the person may not expect the name to match.
		const count = p.reach.copies.length;
		if (count > 1) p.warnings.add(`List ${p.reach.list} matches ${p.reach.item} in ${count} files`);
		for (const { sphere, before: prior, after: next } of p.reach.spheres) {
			if (!next || !prior) continue;
			const name = sphere ?? "Outside spheres";
			// An allow opens the item in the sphere it names; every other holder of the list keeps its state.
			const asked = sphere !== null && request.spheres?.includes(sphere);
			if (op === "allow" && asked && !next.open) {
				if (next.list) p.warnings.add(`${name}: another list still closes ${p.reach.item} (${next.list})`);
				else p.warnings.add(`${name}: ${p.reach.item} stays off ${next.reason === "file" ? "in its source file" : "in omp settings"}`);
			} else if (op === "allow") {
				if (prior.open === next.open) continue;
				const warning = `${name}: ${next.open ? "allows" : "denies"} ${p.reach.item}`;
				p.warnings.add(warning);
				if (asked) p.routine.add(warning);
			} else if (p.listLift && !next.open) {
				if (next.list) p.warnings.add(`${name}: another list still denies ${p.reach.item} (${next.list})`);
				else p.warnings.add(`${name}: ${p.reach.item} stays off ${next.reason === "file" ? "in its source file" : "in omp settings"}`);
			} else if (prior.open !== next.open) {
				const warning = `${name}: ${next.open ? "allows" : "denies"} ${p.reach.item}`;
				p.warnings.add(warning);
				// The sphere the request named, turned the way it asked: the draft's headline already says it.
				if (sphere !== null && request.spheres?.includes(sphere) && next.open === (op === "lift")) p.routine.add(warning);
			}
		}
		// A list with other members brings them into the entry. A list with only the item repeats the project's row
		// in `changes`.
		const reach = p.reach;
		// An allow gives a project entry the item in its own new list: the entry keeps the same deny.
		if (op !== "allow" && scan.policy.present && scan.policy.lists[reach.list]?.items.some(member => member !== reach.item))
			for (const dir of p.reach.projectAttachments ?? []) p.warnings.add(`Project ${dir}: its entry denies list ${p.reach.list}`);
		// Members that omp decides at startup (models, tools) have no project row; the others show in `changes`.
		for (const change of p.reach.policyChanges) if (change.project) {
			// An entry that keeps the item off through its own list instead of the shared one: no change in access.
			if (op === "allow" && change.before?.open === change.after.open) continue;
			const warning = `Project ${change.project}: ${change.after.open ? "allows" : "denies"} ${change.member}`;
			p.warnings.add(warning);
			if (request.inProjects?.length && change.member === p.reach.item && !change.pattern && change.after.open === (op === "lift"))
				p.routine.add(warning);
		}
	}
	const sphere = linked && p.policy.present && Array.isArray(p.policy.raw.spheres)
		? p.policy.raw.spheres.find(row => isMap(row) && row.name === request.name) as Raw | undefined : undefined;
	const link = linked && p.policy.present && request.name !== undefined ? p.policy.links[request.name] : undefined;
	const sample = sphere && projected.projects.find(row => row.path === sampleFolder);
	const dirs = (sample?.bundles ?? []).map(canonicalPath);
	for (const source of setupScope?.sources ?? []) if (source.setting !== "bundles") dirs.push(source.path);
	const kit = sample?.cells.filter(cell => {
		if (!cell.open) return false;
		const file = canonicalPath(cell.path);
		return dirs.some(dir => under(file, dir));
	}) ?? [];
	const metadata = sphere && p.policy.present ? basedOn(p.policy.raw)?.[sphere.name as string] : undefined;
	const inherited = op === "new-sphere" && link && p.policy.present ? resolveBasedOn(p.policy.raw, scan.home).bases.get(request.name!) : undefined;
	const adjustment = inherited ? { inherited, overrides: isMap(metadata) && isMap(metadata.overrides) ? metadata.overrides : undefined } : undefined;
	// Disk access can be unknown while the new sphere's inherited policy is known.
	// Keep those exact decisions for replacement reviews without claiming a checked launch.
	let estimate: NonNullable<Plan["proposal"]>["estimate"], gitEstimate: typeof estimate;
	let gitScope: RuntimeScope | undefined, gitDifference: NonNullable<Plan["proposal"]>["gitDifference"];
	let forecastOrders: SourceOrder[] = [];
	let priorSetup = sampleFolder ? scopes?.get(sampleFolder)?.scope : undefined;
	if (unchecked && sphere && after.policy.present) {
		const forecast = (candidate: T, mode: "folder" | "init", planned?: ReadonlySet<string>) => {
			const { plan, items, filters } = project(candidate, sampleFolder!, planned, undefined, mode);
			const scope = { allow: plan.allow, deny: plan.deny, lists: candidate.policy.present ? candidate.policy.lists : {},
				startup: filters, sources: plan.startupSources };
			return { scope, plan, items, filters };
		};
		const base = forecast(after, "folder", p.builder.made);
		const git = launch ? forecast(after, "init", p.builder.made) : undefined;
		priorSetup ??= forecast(scan, "folder").scope;
		setupScope = base.scope;
		gitScope = git?.scope;
		estimate = setupEstimate(base.items, base.plan.bundles, base.filters);
		if (git) {
			const chosen = setupEstimate(git.items, git.plan.bundles, git.filters);
			const changes = scopeChanges(request.name!, base.scope, git.scope);
			forecastOrders = changedSourceOrders(base.scope, git.scope);
			if (!equal(estimate, chosen) || changes.policyChanges.length || changes.patternChanges.length ||
				forecastOrders.length || changedSources(base.scope, git.scope).length) {
				gitEstimate = chosen;
				gitDifference = {
					withGit: changes.policyChanges.filter(item => item.after.open).map(item => item.member),
					withoutGit: changes.policyChanges.filter(item => !item.after.open).map(item => item.member),
					patterns: changes.patternChanges,
				};
			}
		}
	}
	const summary = sample ? { skills: kit.filter(cell => cell.kind === "skill").length,
		attached: sample.spheres.includes(request.name!), also: sample.spheres.filter(name => name !== request.name), deny: setupScope?.deny,
		mcp: kit.filter(cell => cell.kind === "mcp").map(cell => cell.name),
		tokens: kit.reduce((n, cell) => n + (cell.tokens ?? 0), 0),
		active: op === "new-sphere" ? sample.cells.filter(cell => cell.open).map(cell => [`${cell.kind}:${cell.loadedAs ?? cell.name}`, cell.path] as const) : undefined,
		project: sampleFolder, unknown: unchecked !== undefined, checked: sample.checked === true && scopes?.get(sampleFolder!)?.checked === true,
		unchecked: sample.unchecked } : undefined;
	const ownFolder = sphere && normalize(sphere.projects_folder, scan.home);
	const proposal = sphere ? { sphere, link, adjustment, summary, scope: setupScope, ownerWarnings: [...p.ownerWarnings],
		own: Boolean(ownFolder && stat(path.join(ownFolder, ".agents"))?.isDirectory()) } : undefined;
	if (proposal && p.policy.present) {
		const reach = linkedPolicyChanges(scan.policy, p.policy, relinkDependants(p.policy, request.name as string), scan.home, op === "relink");
		const sourceChanges = [...reach.sourceChanges, ...projectSources];
		const sourceOrders = [...reach.sourceOrders, ...projectOrders];
		if (setupScope && sampleFolder) {
			const context = { sphere: request.name, project: sampleFolder, ...(!summary?.checked && { unchecked: true as const }) };
			sourceChanges.push(...setupSourceRows(changedSources(priorSetup, setupScope), gitScope && changedSources(priorSetup, gitScope), context));
			sourceOrders.push(...setupSourceRows(changedSourceOrders(priorSetup, setupScope), gitScope && changedSourceOrders(priorSetup, gitScope), context));
			for (const order of forecastOrders) if (!sourceOrders.some(entry => entry.project === sampleFolder && entry.git === "with" &&
				entry.setting === order.setting && equal(entry.before, order.before) && equal(entry.after, order.after)))
				sourceOrders.push({ ...order, ...context, git: "with", forecast: true });
		}
		Object.assign(proposal, { seeded: p.seeded?.map(row => row.name), ...reach, sourceChanges, sourceOrders, estimate, gitScope, gitEstimate, gitDifference });
	}
	const plan: Plan = { version: 1, id, op, access: p.access, steps: p.builder.steps, warnings: [...p.warnings], refreshRename, renamed, reach: p.reach,
		selection, destination: destinationLabel, before, after: projected, changes, proposal, kitFolder, shelfRelocation: p.shelfRelocation, restore };
	// Any write that adds a project deny needs an extension that reads it, also an item added to a list an entry denies.
	const forward = projectDenyGrows(scan.policy, p.policy), inverse = projectDenyGrows(p.policy, scan.policy);
	if (forward) requireProjectDenySupport(scan.home, scan.agentDir);
	if (forward || inverse) plan.projectDeny = { forward, inverse };
	if (learnedMove && scan.policy.present) {
		const destination = learnedMove.destination, name = learnedMove.name;
		const lostReach: string[] = [], shadowing = new Set<string>();
		for (const sphere of scan.policy.spheres) {
			const startup = sphereStartup(scan.policy, scan.home, sphere.name, () => true);
			if (!itemDecision(scan.policy, startup.allow, startup.deny, { kind: "skill", id: name }).open) continue;
			if (!startup.bundles.includes(canonicalPath(destination))) { lostReach.push(sphere.name); continue; }
			for (const item of scan.items) {
				if (item.kind !== "skill" || item.name !== name || item.path === learnedMove.path || !item.bundle) continue;
				const bundle = scan.bundles.find(bundle => bundle.path === item.bundle);
				if (bundle && bundle.kind !== "shelf" && (bundle.kind !== "sphere" || startup.bundles.includes(canonicalPath(bundle.path))))
					shadowing.add(item.path);
			}
		}
		for (const row of projected.projects) for (const cell of row.cells)
			if (cell.kind === "skill" && cell.name === name && cell.shadowedBy) shadowing.add(cell.shadowedBy);
		plan.lostReach = [...lostReach, "Other"];
		plan.shadowing = [...shadowing].sort();
	}
	if (op === "new-sphere" && p.builder.made.size) plan.folderRefs = Object.fromEntries(
		[...p.builder.made].map(dir => [dir, [...folderReferences(scan.policy, scan.home, dir).keys()]]));
	if (op === "new-sphere" && typeof request.reviewFrom === "string") {
		const previous = load(ctx, request.reviewFrom);
		if (previous.plan.op !== op || hash(JSON.stringify(previous.plan)) !== previous.effect) refuse("Choose the reviewed setup draft");
		compareSetup(plan, previous.plan);
	}
	// A move or a delete, checked in every sphere. A sphere whose projects folder omp checked before and after shows
	// its effects in `changes`; the others are read from the spheres file.
	let reach: ReturnType<typeof itemReach> | undefined, proves: ((index: number) => boolean) | undefined;
	if (moved.length && scan.policy.present && p.policy.present) {
		const views = sphereViews(p.policy, scan.home, scan.bundles, scan.baseline);
		const proven = provenSpheres(p.policy, before.projects, projected.projects);
		reach = itemReach(sphereViews(scan.policy, scan.home, scan.bundles, scan.baseline), views, scan.items, moved, proven,
			checkedSpheres(scan.policy, before.projects));
		reach.surprises.push(...markerSurprises([scan.policy, p.policy], moved));
		proves = index => policyProves(views, scan.agentDir, scan.items, moved, index, before.projects, projected.projects);
		if (reach.loses.length) plan.loses = reach.loses;
	}
	// A new Kit folder applies at once; a Shelf that moves with it, and a link to an existing folder, keep a draft.
	const direct = DIRECT_OPS[op] && !restore && (!kitFolder || op === "setup-folder" && !p.shelfRelocation);
	if (direct && (op === "edit" || op === "rename")) {
		// An edit changes one file: its surprises are the warnings and what a new name matches or shadows. An edit of
		// `enabled` (Turn on) changes what loads: every other item it turns, shadows or renames is a surprise too.
		if (Object.hasOwn(request.fields ?? {}, "enabled")) {
			editSurprises.push(...enableSurprises(plan, request));
			if (request.fields!.enabled !== false) editSurprises.push(...nameCollisions(scan, itemAt(scan, request)));
		}
		if (renamed) editSurprises.push(...renameSettingSurprises(scan, itemAt(scan, request), renamed.name, before.projects));
		plan.surprises = [...new Set([...plan.warnings.filter(warning => !p.routine.has(warning)), ...editSurprises])];
	} else if (direct && (op === "attach-bundle" || op === "detach-bundle")) {
		plan.surprises = attachSurprises(plan, p.routine, projected.projects, request);
	} else if (direct) {
		const list = p.reach?.list;
		const listProjects = new Set<string>();
		if (list) for (const policy of [scan.policy, p.policy]) if (policy.present)
			for (const [dir, entry] of Object.entries(policy.projects)) if (entry.deny.includes(list)) listProjects.add(normalize(dir, scan.home) ?? dir);
		// Members the file declared for the list before this write, rule overlay included (a host without rule
		// support reads none, but a capable host does): attaching the list turns them off too.
		const declared: unknown[] = [];
		if (list && scan.policy.present) {
			const lists = scan.policy.raw.lists, editors = scan.policy.raw.editors;
			const entry = isMap(lists) ? lists[list] : undefined;
			if (isMap(entry) && Array.isArray(entry.items)) declared.push(...entry.items);
			const overlay = isMap(editors) && isMap(editors.simul) ? editors.simul[RULE_ITEMS] : undefined;
			if (isMap(overlay) && Array.isArray(overlay[list])) declared.push(...overlay[list]);
		}
		const others = [...new Set(declared.filter((member): member is string => typeof member === "string" && member !== p.reach!.item))];
		plan.surprises = surprises(plan, p.routine, request, scan.home, [...listProjects], others, proves);
		if (reach) plan.surprises = [...new Set([...plan.surprises, ...reach.surprises, ...(plan.shadowing ?? []).map(file => `Another skill shadows it: ${file}`)])];
	} else if (adoption && kitFolder && !request.alsoUse && !kitFolder.convert) {
		// Move to Kit with a clean proof applies at once. A paths draft that offers Also use keeps its draft.
		const views = sphereViews(scan.policy, scan.home, scan.bundles, scan.baseline);
		plan.surprises = adoptSurprises(plan, p.routine, [...p.ownerWarnings], views, adoption, kitFolder,
			provenSpheres(p.policy, before.projects, projected.projects),
			p.policy.present && sameAttachmentOrder(scan.policy, p.policy, scan.home, adoption.source, adoption.dest));
	}
	refusePlaintextWrites(plan.steps);
	return plan;
}

/**
 * An edit of these fields cannot change what omp or Kit loads, so its plan needs no omp check. From omp's loading
 * code (19.8): a skill or an agent loads only while its description is not blank (discovery/helpers.ts
 * `scanSkillsFromDir`, `parseAgentFields`), and a rule's description only places it in the rulebook while it is not
 * blank (capability/rule-buckets.ts); a rule's globs and interrupt mode never decide whether it loads. omp merges two
 * skills of one name only while their text and front matter are equal (extensibility/skills.ts `resolveCollision`),
 * so a skill with a namesake is checked. A blank value, or any other field, is checked.
 */
function loadsTheSame(scan: Scan, item: Item, edits: readonly Edit[]) {
	const filled = ({ present, value }: Value) => present && typeof value === "string" && value.trim() !== "";
	return edits.every(({ keys, before, after }) => {
		const key = keys.at(-1);
		if (item.kind === "rule" && (key === "globs" || key === "interruptMode")) return true;
		if (key !== "description" || !filled(before) || !filled(after)) return false;
		if (item.kind === "rule" || item.kind === "agent") return true;
		const file = canonicalPath(item.path);
		return item.kind === "skill" && !scan.items.some(other => other.kind === "skill" && other.name === item.name && canonicalPath(other.path) !== file);
	});
}

/** Turn on: the changes to items other than the one turned on (another loads under a new name, is shadowed or goes),
 * and the item itself when it does not load under its own name. */
export function enableSurprises(plan: Pick<Plan, "changes">, request: Pick<Request, "path" | "kind" | "name">): string[] {
	const out: string[] = [];
	for (const change of plan.changes ?? []) for (const item of change.items) {
		const asked = item.path === request.path && item.kind === request.kind && item.name === request.name;
		if (asked && item.after === "on" && !item.shadowedBy && !item.loadedAfter) continue;
		// A rename reads as the names: "docs → a/docs"; an item that starts to load under another name says so.
		const how = item.loadedBefore && item.loadedAfter ? `${item.loadedBefore} → ${item.loadedAfter}`
			: item.loadedAfter ? `${item.name} ${item.before} → on as ${item.loadedAfter}` : `${item.name} ${item.before} → ${item.after}`;
		out.push(`${change.project}: ${change.estimate ? "Estimate · " : ""}${how}${item.shadowedBy ? ` by ${item.shadowedBy}` : ""}`);
	}
	return out;
}

/** What one sphere loads, read from the spheres file alone, so a sphere with no project to check counts too. */
interface SphereView { name: string; roots: ReadonlySet<string>; folder?: string; writes: StartupPlan["writes"]; loads(item: Item): boolean }

/** The startup plan of a session that is in sphere `name` alone, by its folder: its allow lists hold, as they do not
 * for a sphere that `SPHERES` only adds. */
export function sphereStartup(policy: SpheresFile, home: string, name: string, isDir: (file: string) => boolean) {
	return planStartup({ spheresFile: policy.present ? { ...policy, placements: { [home]: name } } : policy, home, anchors: [],
		project: { anchors: [], project_keys: [home], remotes: [], kata_project: null, markerExists: () => false },
		isDir, pathKey: canonicalPath, read: () => ({ kind: "array", value: [] }), refuse: () => null });
}

/** A sphere's bundle reaches the spheres that attach it (the startup plan); every other kind (Global, Learned, the
 * home `~/.agents`, packages, Spheres' own) reaches every sphere. The Shelf reaches none. A package's reach can be
 * narrower: counting it everywhere errs toward a draft, never toward a silent change. Then the sphere's lists and
 * its settings decide. */
function sphereViews(policy: SpheresFile, home: string, bundles: readonly Bundle[], baseline?: Scan["baseline"]): SphereView[] {
	if (!policy.present) return [];
	const kinds = new Map(bundles.map(bundle => [canonicalPath(bundle.path), bundle.kind]));
	return policy.spheres.map(({ name }) => {
		const plan = sphereStartup(policy, home, name, () => true);
		const roots = new Set(plan.bundles.map(root => canonicalPath(root)));
		// The sphere's own settings and the user's global omp config, as a session in it reads them.
		const setting = (id: keyof NonNullable<Scan["baseline"]>) =>
			[...(plan.writes.find(write => write.id === id)?.value as string[] | undefined) ?? [], ...baseline?.[id] ?? []];
		const filters = { disabled: setting("disabledExtensions"), ignoredSkills: setting("skills.ignoredSkills"), disabledAgents: setting("task.disabledAgents") };
		const sphere = policy.spheres.find(row => row.name === name)!;
		return { name, roots, folder: projectsFolderOf(sphere) ?? undefined, writes: plan.writes, loads(item) {
			if (item.disabled) return false;
			const root = item.bundle ? canonicalPath(item.bundle) : undefined;
			const kind = root === undefined ? undefined : kinds.get(root);
			if (kind === "shelf" || kind === "sphere" && !roots.has(root!)) return false;
			return itemDecision(policy, plan.allow, plan.deny, { kind: item.kind as ItemKind, id: item.name }).open
				&& !blockedAtStart(filters, item.kind, item.name)
				&& !plan.sources.remove.some(remove => startupRemovalApplies(remove, item.kind, item.name));
		} };
	});
}

const sameName = (a: Item, b: Item) => a.kind === b.kind && a.name === b.name;

/** omp's check of each sphere's own projects folder, where one is comparable. */
function checkedSpheres(policy: SpheresFile, rows: ProjectReach[]) {
	const checked = new Map<string, ProjectReach>();
	if (!policy.present) return checked;
	const folders = new Map(policy.spheres.flatMap(sphere => {
		const folder = projectsFolderOf(sphere);
		return folder ? [[canonicalPath(folder), sphere.name] as const] : [];
	}));
	for (const row of rows) {
		const sphere = folders.get(canonicalPath(row.path));
		if (sphere && row.spheres.length === 1 && row.spheres[0] === sphere && comparable(row)) checked.set(sphere, row);
	}
	return checked;
}

/** A move or a delete can create or remove a file that a sphere's marker auto-add names, in any folder above it: that
 * changes which projects get the sphere, checked or not. */
function markerSurprises(policies: SpheresFile[], moved: readonly [Item, Item | undefined][]) {
	const touched = new Set<string>();
	for (const [item, after] of moved) {
		if (item.kind === "mcp") {
			// Kit keeps a server's file when an entry leaves it; the destination file can be new.
			if (after && !exists(after.path)) touched.add(after.path);
			continue;
		}
		const from = itemRoot(item), to = after && itemRoot(after);
		if (to) for (let dir = path.dirname(to); !exists(dir); dir = path.dirname(dir)) touched.add(dir);
		const walk = (relative: string) => {
			const file = path.join(from, relative);
			touched.add(file);
			if (to) touched.add(path.join(to, relative));
			if (stat(file)?.isDirectory()) for (const entry of fs.readdirSync(file)) walk(path.join(relative, entry));
		};
		walk("");
	}
	// Case-insensitive volumes find a marker by any spelling.
	const changed = [...touched].flatMap(file => [file, canonicalPath(file)]).map(file => file.toLowerCase());
	const out = new Set<string>();
	for (const policy of policies) if (policy.present) for (const sphere of policy.spheres) for (const add of sphere.auto_adds) {
		if (add.kind !== "marker" || add.value.startsWith("kata:")) continue;
		const marker = path.normalize(add.value).replace(/(?<=.)\/$/, "").toLowerCase();
		if (changed.some(file => file.endsWith(`/${marker}`)))
			out.add(`${sphere.name}: this changes which projects its marker ${add.value} matches`);
	}
	return [...out];
}

/** The spheres whose own projects folder omp checked, before and after the change: `changes` shows their effects. */
function provenSpheres(policy: SpheresFile, before: ReturnType<typeof summarize>["projects"], after: ReturnType<typeof summarize>["projects"]) {
	const proven = new Set<string>();
	if (!policy.present) return proven;
	const folders = new Map(policy.spheres.flatMap(sphere => {
		const folder = projectsFolderOf(sphere);
		return folder ? [[canonicalPath(folder), sphere.name] as const] : [];
	}));
	for (const [index, row] of after.entries()) {
		const sphere = folders.get(canonicalPath(row.path));
		if (sphere && row.spheres.length === 1 && row.spheres[0] === sphere && comparable(row) && comparable(before[index])) proven.add(sphere);
	}
	return proven;
}

/**
 * A move or a delete in every sphere, from the spheres file. `loses`: each sphere that loads named items now and none
 * of their new places, with how many (omp's own check in `checked` says what it loads now). `surprises`: a copy of a
 * named item's kind and name that loads in a sphere with it (omp then renames or hides one, or the copy takes its
 * place), and a list or setting that keeps a moved item off where its new bundle loads. A sphere in `proven` shows
 * both in its checked project.
 */
function itemReach(was: SphereView[], now: SphereView[], items: readonly Item[], moved: readonly [Item, Item | undefined][],
	proven: ReadonlySet<string>, checked: ReadonlyMap<string, ProjectReach>) {
	const named = new Set(moved.map(([item]) => item));
	const others = moved.map(([item]) => items.filter(other => !named.has(other) && sameName(other, item)));
	const loses: { sphere: string; items: number }[] = [], out: string[] = [];
	for (const [at, view] of was.entries()) {
		const next = now[at], row = checked.get(view.name);
		let lost = 0;
		for (const [index, [item, after]] of moved.entries()) {
			const had = view.loads(item), has = after !== undefined && next.loads(after);
			const got = row ? row.cells.some(cell => cell.open && sameName(cell as Item, item) && canonicalPath(cell.path) === canonicalPath(item.path)) : had;
			if (got && !moved.some(([other, copy]) => copy && sameName(other, item) && next.loads(copy))) lost++;
			if (proven.has(view.name)) continue;
			if (after?.bundle && !has && next.roots.has(canonicalPath(after.bundle)))
				out.push(`${view.name}: a list or omp setting keeps ${item.name} off`);
			if (!had && !has) continue;
			const clash = others[index].find(other => view.loads(other));
			if (clash) out.push(`${view.name}: another ${item.kind} named ${item.name} loads there (${clash.path})`);
		}
		if (lost) loses.push({ sphere: view.name, items: lost });
	}
	return { loses, surprises: [...new Set(out)] };
}

/** An omp setting that the views do not read and that keeps a skill out of a session in this sphere: in the user's
 * config, the project config of the sphere's folder or the sphere's own settings. */
function skillKeptOut(name: string, agentDir: string, { folder, writes }: SphereView) {
	// omp merges this file into the project config too, and this proof does not read it.
	if (folder && exists(path.join(folder, ".omp", "settings.json"))) return true;
	const configs = [profileConfig(agentDir, []), folder ? profileConfig(path.join(folder, ".omp"), []) : undefined];
	const values = (id: string) => [writes.find(write => write.id === id)?.value,
		...configs.map(config => id.split(".").reduce<unknown>((at, key) => isMap(at) ? at[key] : undefined, config))].filter(value => value !== undefined);
	const lists = (id: string) => values(id).filter(Array.isArray).map(list => list.filter((entry): entry is string => typeof entry === "string"));
	const matches = (patterns: string[]) => patterns.some(pattern => new Bun.Glob(pattern).match(name));
	return values("skills.enabled").includes(false) || values("skills.enableAgentsProject").includes(false)
		|| lists("disabledProviders").flat().some(id => id === "agents" || id === "native" || id === "omp-plugins")
		|| lists("disabledExtensions").flat().includes(`skill:${name}`)
		|| matches(lists("skills.ignoredSkills").flat())
		|| lists("skills.includeSkills").some(patterns => patterns.length > 0 && !matches(patterns));
}

/**
 * omp could not check any project that gets a moved skill's new bundle (a sphere's own `.agents` in its projects folder
 * is a native source of that folder, which the preview mirror cannot stand in for). The spheres file and omp's settings
 * prove the move instead: omp loads this very file now, every sphere with the bundle keeps it on under its lists and
 * settings, no other item there has its name, and no ignore file hides it at its new path. Only a skill: omp filters
 * the other kinds by settings this proof does not read (`mcp.allowedServers`, `commands.*`, `ttsr.*`).
 */
function policyProves(views: SphereView[], agentDir: string, items: readonly Item[], moved: readonly [Item, Item | undefined][], index: number,
	before: ProjectReach[], after: ProjectReach[]) {
	const [item, next] = moved[index] ?? [];
	if (item?.kind !== "skill" || !next?.bundle) return false;
	const target = canonicalPath(next.bundle);
	const at = views.filter(view => view.roots.has(target));
	if (!at.length || !at.every(view => view.loads(next) && !skillKeptOut(next.name, agentDir, view))) return false;
	if (items.some(other => !moved.some(([named]) => named === other) && sameName(other, item) && at.some(view => view.loads(other)))) return false;
	// A checked project that gets the bundle and does not show the item arriving is omp's answer.
	if (after.some(row => comparable(row) && row.bundles.some(bundle => canonicalPath(bundle) === target))) return false;
	const file = canonicalPath(item.path);
	if (!before.some(row => comparable(row) && row.cells.some(cell => cell.open && sameName(cell as Item, item) && canonicalPath(cell.path) === file))) return false;
	return !ignored(next.path, next.bundle);
}

/** Does a Git ignore file hide `file`, which is not there yet? Outside a Git repository, any ignore file between the
 * bundle's parent and the file counts. */
export function ignored(file: string, bundle: string) {
	let dir = path.dirname(file);
	while (!exists(dir)) dir = path.dirname(dir);
	const run = Bun.spawnSync(["git", "-C", real(dir), "-c", "core.fsmonitor=false", "check-ignore", "-q", "--", path.join(real(dir), path.relative(dir, file))],
		{ stdout: "ignore", stderr: "ignore" });
	if (run.exitCode === 0 || run.exitCode === 1) return run.exitCode === 0;
	for (let at = path.dirname(file); ; at = path.dirname(at)) {
		if ([".gitignore", ".ignore"].some(name => exists(path.join(at, name)))) return true;
		if (at === path.dirname(bundle) || at === path.dirname(at)) return false;
	}
}

/**
 * What Move to Kit does beyond keeping what loads: an item that stays or that the check does not read, a file another
 * tool owns, a change in what a checked project loads, a new attachment order, or a sphere with this bundle that omp
 * did not check. An empty list lets Kit apply at once.
 */
function adoptSurprises(plan: Plan, routine: ReadonlySet<string>, owners: string[], views: SphereView[],
	{ source, stays, unchecked }: { source: string; stays: { path: string; why: string }[]; unchecked: string[] },
	kitFolder: NonNullable<Plan["kitFolder"]>, proven: ReadonlySet<string>, sameOrder: boolean): string[] {
	const root = canonicalPath(source);
	const users = views.filter(view => view.roots.has(root)).map(view => view.name);
	// A sphere without a projects folder that does not use the bundle keeps what it has.
	const out = plan.warnings.filter(warning => !routine.has(warning) && !warning.endsWith(": no projects folder to check what loads"));
	out.push(...owners);
	for (const stay of stays) out.push(`${path.basename(stay.path)} stays: ${stay.why}`);
	for (const kind of unchecked) out.push(`Kit's check does not read ${kind}`);
	for (const change of plan.changes ?? []) for (const item of change.items) out.push(`${change.project}: ${item.name} ${item.before} → ${item.after}`);
	for (const sphere of users) if (!proven.has(sphere)) out.push(`${sphere}: omp did not check what loads`);
	if (!sameOrder) out.push(`The attachment order of ${kitFolder.path} changes`);
	return [...new Set(out)];
}

/** Turn on: when a sphere loads the item and already loads another item of its kind and name, omp renames or shadows
 * one of them. */
export function nameCollisions(scan: Scan, item: Item): string[] {
	const out: string[] = [];
	const others = scan.items.filter(other => sameName(other, item) && other.path !== item.path);
	if (!others.length) return out;
	for (const view of sphereViews(scan.policy, scan.home, scan.bundles, scan.baseline)) {
		if (!view.loads({ ...item, disabled: undefined })) continue;
		const clash = others.find(other => view.loads(other));
		if (clash) out.push(`${view.name}: another ${item.kind} named ${item.name} loads there (${clash.path})`);
	}
	return out;
}

/** The characters of a rule after its front matter: what an always-loaded rule adds to the start of a session. */
function ruleBodyLength(text: string) {
	const head = /^(?:\uFEFF)?---\r?\n[\s\S]*?^---[ \t]*(?:\r?\n|$)/m.exec(text);
	return text.length - (head?.index === 0 ? head[0].length : 0);
}

/** The ops whose gesture names their result: Kit applies them at once when their plan has no surprise. */
const DIRECT_OPS: Record<string, true> = { deny: true, lift: true, allow: true, remove: true, move: true, "file-in": true, edit: true, rename: true,
	"other-list": true, "new-list": true, "new-bundle": true, delete: true, "setup-folder": true, "attach-bundle": true, "detach-bundle": true };

/**
 * What a one-item change does beyond what its gesture said: warnings that do not restate the request, other items
 * (another server in the same file, another copy) that change, a moved item that does not load at its destination,
 * a shadowed result, list effects on other spheres, project entries, members or patterns, a project deny or lift
 * that omp's check does not show turned the way it asked, and a move that no checked project shows loading.
 * An empty list lets Kit apply without a draft. `listProjects`: the folders whose entry denies the edited list;
 * `listOthers`: the other members the list held before.
 */
function surprises(plan: Plan, routine: Set<string>, request: Request, home: string, listProjects: string[], listOthers: string[],
	proves?: (index: number) => boolean): string[] {
	const out = plan.warnings.filter(warning => !routine.has(warning));
	const reach = plan.reach;
	// The asked items by kind, name and path, as the plan found them: an MCP server shares its file with others.
	const refs = plan.selection ?? [];
	const destination = typeof request.destination === "string" ? request.destination : undefined;
	const moving = request.op === "move" || request.op === "file-in";
	// A move needs omp's check of a project that loads each item from its destination.
	const loaded = new Set<number>();
	for (const change of plan.changes ?? []) for (const item of change.items) {
		const arrived = destination !== undefined && under(item.path, destination);
		const index = refs.findIndex(ref => ref.kind === item.kind && ref.name === item.name && (ref.path === item.path || arrived));
		const asked = index >= 0;
		if (asked && arrived && item.after === "on" && !item.shadowedBy && !change.estimate) loaded.add(index);
		// An item that arrives under another loaded name (its front matter's, against a namesake) is no plain arrival.
		if (asked && !item.shadowedBy && !(moving && arrived && (item.after !== "on" || item.loadedAfter))) continue;
		out.push(`${change.project}: ${change.estimate ? "Estimate · " : ""}${item.name} ${item.before} → ${item.after}${item.loadedAfter ? ` as ${item.loadedAfter}` : ""}${item.shadowedBy ? ` by ${item.shadowedBy}` : ""}`);
	}
	if (moving) {
		const missing = refs.filter((_, index) => !loaded.has(index) && !proves?.(index));
		if (missing.length) out.push(`No project that omp checked loads ${missing.map(ref => ref.name).join(", ")} from ${destination ?? "its new bundle"}`);
	}
	const projects = (request.inProjects ?? []).map(dir => canonicalPath(normalize(dir, home) ?? dir));
	if (reach) {
		for (const change of reach.policyChanges) {
			if (change.member === reach.item && !change.pattern) continue;
			const scope = change.project ?? change.sphere ?? "Outside spheres";
			out.push(`${scope}: ${change.pattern ? "adds deny pattern" : change.after.open ? "allows" : "denies"} ${change.member}`);
		}
	}
	// An allow keeps every other holder's deny by its own list, exactly: its effects show as changed decisions above,
	// in the planner's warnings and in the checked projects, not as the list's other users.
	if (reach && request.op !== "allow") {
		// The list holds for every sphere and project entry that uses it, checked or not.
		for (const { sphere } of reach.spheres) {
			if (sphere === null) out.push(`List ${reach.list} is restricted: it also decides access outside the spheres you chose`);
			else if (!request.spheres?.includes(sphere)) out.push(`${sphere}: also uses list ${reach.list}`);
		}
		for (const folder of listProjects) if (!projects.includes(canonicalPath(folder))) out.push(`Project ${folder}: its entry also denies list ${reach.list}`);
		// A list this write attaches brings its other members along, whether or not a checked project has them.
		if (listOthers.length && (reach.attachments?.length || reach.projectAttachments?.length))
			out.push(`List ${reach.list} also holds ${listOthers.join(", ")}`);
	}
	// A project deny or lift: omp's check of that folder shows the item turned the way the request asked. Kit's
	// estimate can miss what only omp sees, so it shows a mismatch but proves nothing.
	const rows = (plan.after as { projects?: ProjectReach[] } | undefined)?.projects ?? [];
	const want = request.op === "lift", ref = refs[0];
	for (const dir of request.inProjects ?? []) {
		const folder = normalize(dir, home) ?? dir;
		const row = rows.find(entry => canonicalPath(entry.path) === canonicalPath(folder));
		const cells = row?.cells.filter(cell => cell.path === ref.path && cell.kind === ref.kind && cell.name === ref.name) ?? [];
		if (cells.some(cell => cell.open !== want)) out.push(`${folder}: ${comparable(row!) ? "" : "Estimate · "}${ref.name} stays ${want ? "off" : "on"}`);
		else if (!row || !cells.length || !comparable(row)) out.push(`${folder}: omp did not check ${ref.name} after this change`);
	}
	return [...new Set(out)];
}

/** The spheres whose sessions load `bundle`, as the spheres file decides: its own `bundles` and what it takes from others. */
function bundleReach(policy: SpheresFile, home: string, bundle: string) {
	if (!policy.present) return [];
	const key = canonicalPath(bundle);
	return policy.spheres.filter(sphere => planStartup({ spheresFile: policy, home, anchors: [], envSpheres: `none,+${sphere.name}`,
		isDir: () => true, pathKey: canonicalPath, read: () => ({ kind: "array", value: [] }), refuse: () => null }).bundles.includes(key))
		.map(sphere => sphere.name);
}

/**
 * Only this bundle's own items in the chosen project or spheres are routine. A project in Other has no sphere.
 * Check it by folder, and show changes in other projects, including nested projects and linked worktrees.
 */
function attachSurprises(plan: Plan, routine: ReadonlySet<string>, rows: readonly { path: string; spheres: readonly string[] }[], request: Request) {
	const out = plan.warnings.filter(warning => !routine.has(warning));
	const folder = request.inProjects?.[0];
	for (const change of plan.changes ?? []) {
		const chosen = folder ? canonicalPath(change.project) === folder : rows.some(row => row.path === change.project
			&& row.spheres.length && row.spheres.every(sphere => request.spheres?.includes(sphere)));
		for (const item of change.items) {
			if (plan.destination && under(item.path, plan.destination) && chosen && !change.estimate
				&& (!folder || !item.shadowedBy && !item.loadedAfter)) continue;
			out.push(`${change.project}: ${change.estimate ? "Estimate · " : ""}${item.name} ${item.before} → ${item.after}${item.shadowedBy ? ` by ${item.shadowedBy}` : ""}`);
		}
	}
	return [...new Set(out)];
}
