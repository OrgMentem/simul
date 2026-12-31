import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash, randomUUID } from "node:crypto";
import { canonicalPath, projectFacts } from "../anchors.ts";
import { takeOpt, Usage } from "../cli-args.ts";
import { isMap, projectOwnLists, readSpheresFile, type SpheresFile } from "../spheres-file.ts";
import { itemMatches, type ItemKind } from "../plan.ts";
import { discoverKit, discoveryFailure, DISCOVERY_WORKER_MS, startDiscoveryBatch, type DiscoveryBatch, NEEDS_COMPILED } from "./discover.ts";
import { installedOmp, installedOmpVersion, ompAbsence, ompState, type OmpHost } from "./omp-host.ts";
import { ompProfileName } from "../move/common.ts";
import { attachedBundle, kitLocation, kitPolicy, projectKit, scanKit, type KitScan } from "./scan.ts";
import { discoveryEnv, DISCOVERY_TIMEOUT } from "./discovery-isolation.ts";
import { summarize, type FileProjection, type ProjectKit } from "./engine/plan.ts";
import { linksIntoMirror, nativeSources, previewFiles } from "./preview-files.ts";
import { projectFolders, projectSources, type ProjectSources } from "./project-sources.ts";
import type { DeclarativeInput, WorkerResult } from "./discovery-worker.ts";
import { exists, KitRefusal, under } from "./engine/disk.ts";
import { checkRetained, kitWriteCli } from "./engine/cli.ts";
import { ompProfile } from "../move/common";
import { KIT_VERSION, type KitCell, type KitItem } from "./types.ts";
import { projectTemplate } from "./project-template.ts";
import { checkpoint, entries, journalPath, load, recordAdoptionRefusal, save, withJournal, type Journal } from "./journal";
import { localState } from "./owners/index";
import { policyHistory } from "./kit-git";
import { sourceGeneration } from "../source-generation";
import { contextCosts, DEFAULT_START_BUDGET, type StartProbe } from "./proactive";
import { mcpStartupNotices } from "./mcp-startup";
import { waitingUpdates } from "./source-cli";
import { stackNotices } from "./stack";
import { refreshSkillUsage, skillUsageNotices } from "./skill-usage";
import { deliveredCopy, managedOn } from "./kit-owner";
import { UNAVAILABLE_REASON } from "./devbox-unavailable";

const OUTPUT_LIMIT = 4 * 1024 * 1024;
const ITEM_LIMIT = 3_000;
interface SourceFacts { bytes?: number; mtime?: number; resolvedPath?: string }
type CellFacts = Pick<KitCell, "state" | "list" | "reason" | "policyClose" | "loadedAs" | "loadedFrom" | "tokens"> & { alias?: true };
const ITEM_DIRS: Record<string, true> = { skills: true, rules: true, agents: true, commands: true, "mcp.json": true, "mcp.jsonc": true };

const key = (item: Pick<KitItem, "kind" | "path" | "name">, resolved = canonicalPath(item.path)) => JSON.stringify([item.kind, resolved, item.name]);

function sourceFacts(file: string): SourceFacts {
	if (!file.startsWith("/")) return {};
	try {
		const stat = fs.statSync(file, { throwIfNoEntry: false });
		if (stat?.isFile()) return { bytes: stat.size, mtime: stat.mtimeMs };
	} catch { /* A missing or inaccessible source has no file facts. */ }
	return {};
}

function bundleFacts(bundle: KitScan["bundles"][number]) {
	if (bundle.kind !== "sphere") return bundle;
	if (sourceGeneration(bundle.path)) return { ...bundle, exists: true };
	let exists: boolean | undefined, other = false;
	try {
		const dir = fs.opendirSync(bundle.path);
		exists = true;
		try {
			for (let i = 0; i < 128; i++) {
				const entry = dir.readSync();
				if (!entry) break;
				if (!entry.name.startsWith(".") && !Object.hasOwn(ITEM_DIRS, entry.name) && !/\.[cm]?[jt]s$/.test(entry.name)) {
					other = true;
					break;
				}
			}
		} finally { dir.closeSync(); }
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") exists = false;
	}
	return { ...bundle, exists, other };
}

/** `relocations`: closed Kit folder setups that moved the Shelf and can still hold its original. */
interface AdoptionSnapshot { ids: Set<string>; closed: Set<string>; relocations: Set<string>; kept: NonNullable<Journal["retained"]> }

function adoptionSnapshot(profile: string): AdoptionSnapshot {
	const ids = new Set<string>(), closed = new Set<string>(), relocations = new Set<string>();
	const kept: AdoptionSnapshot["kept"] = [];
	for (const j of entries(localState(profile), ["adopt-bundle", "setup-folder"])) {
		if (j.phase !== "done" || j.undo) continue;
		if (j.plan.op === "setup-folder" && j.closed && j.plan.shelfRelocation &&
			j.plan.steps.some(step => step.type === "hold-original" && (exists(step.to) || exists(`${step.to}-dispose`)))) relocations.add(j.plan.id);
		if (j.plan.op !== "adopt-bundle") continue;
		if (j.closed) closed.add(j.plan.id);
		else ids.add(j.plan.id);
		for (const notice of j.retained ?? []) if (fs.existsSync(notice.path)) kept.push(notice);
	}
	return { ids, closed, relocations, kept };
}

function ownerSourceStamps(paths: Iterable<string>, stamps: Record<string, string> = {}) {
	for (const file of paths) {
		if (Object.hasOwn(stamps, file)) continue;
		stamps[file] = "";
		try {
			const stat = fs.statSync(file, { throwIfNoEntry: false });
			if (stat) stamps[file] = stat.isDirectory() ? `${stat.dev}:${stat.ino}`
				: `${stat.dev}:${stat.ino}:${stat.size}:${stat.mtimeMs}:${stat.ctimeMs}`;
		} catch { /* Include missing and inaccessible sources in the result. */ }
	}
	return stamps;
}

function startContext(flags: string[]) {
	const budget = takeOpt(flags, "--start-budget"), raw = takeOpt(flags, "--start-probes");
	if (budget !== undefined && !["16000", "24000", "32000", "48000", "off"].includes(budget))
		throw new Usage("--start-budget takes 16000, 24000, 32000, 48000 or off");
	const startBudget = budget === "off" ? null : budget === undefined ? DEFAULT_START_BUDGET : Number(budget);
	const probes = new Map<string, StartProbe>();
	if (raw !== undefined) {
		let data: unknown;
		try { if (raw.length <= 32_768) data = JSON.parse(raw); } catch { /* Refuse malformed probe input below. */ }
		if (!isMap(data)) throw new Usage("--start-probes takes project start estimates keyed by sphere name");
		for (const [name, row] of Object.entries(data)) {
			if (!isMap(row) || typeof row.startTokens !== "number" || !Number.isSafeInteger(row.startTokens) || row.startTokens < 0 ||
				row.baseTokens !== undefined && (typeof row.baseTokens !== "number" || !Number.isSafeInteger(row.baseTokens) || row.baseTokens < 0 || row.baseTokens > row.startTokens))
				throw new Usage("Expected valid start and optional base token counts");
			probes.set(name, { startTokens: row.startTokens, baseTokens: row.baseTokens as number | undefined });
		}
	}
	return { startBudget, probes };
}

/** A list that a project entry denies. The reply holds each pair once, in `projectEntries`. */
interface ProjectEntry { project: string; list: string }
/**
 * On an item: the `projectEntries` (1-based) that deny it, with `projectDenyMore` projects that none of them
 * names. `projectLift`: those Kit can lift here, because only that entry uses the list and the list names the
 * item itself, not a pattern.
 */
type ProjectDenied = KitItem & { projectDeny?: number[]; projectLift?: number[]; projectDenyMore?: number };
/**
 * Entries that every item names in a reply, and the references that all items may add to them while the reply has
 * room: a list that many entries deny can match every item. An item counts what it leaves out, which a check of
 * the folder still lifts.
 */
const PROJECT_DENY_SHOWN = 8, PROJECT_REFERENCES_MORE = 40_000;
/** Entries in a reply's table: only those an item names, and at most this many, so folder paths stay bounded. */
const PROJECT_ENTRIES_SHOWN = 400;

/** A project entry's list. `at`: its place in the spheres file; `bytes`: its size in the table, where `index` is its place. */
interface ProjectRow extends ProjectEntry { at: number; bytes: number; index?: number }

/**
 * Records on each item the project entries that deny it, and returns the entries; nothing when no entry denies.
 * Past each item's first entries, those that Kit can lift come next, one for each item before any gets a second:
 * only a named one has its Allow without a check. `room` is what the reply has left in bytes with the first ones.
 * The sphere columns check the projects folders, not these.
 */
export function markProjectDenies(policy: SpheresFile, items: ProjectDenied[], room: (table: ProjectEntry[]) => number): ProjectEntry[] | undefined {
	if (!policy.present) return undefined;
	const rows: ProjectRow[] = [], own = new Map<string, { row: ProjectRow; members: Set<string> }>();
	for (const [project, entry] of Object.entries(policy.projects)) {
		const owned = projectOwnLists(policy, project);
		for (const list of entry.deny) {
			const row = { project, list, at: rows.length, bytes: Buffer.byteLength(JSON.stringify({ project, list })) + 1 };
			rows.push(row);
			if (owned.includes(list)) own.set(list, { row, members: new Set(policy.lists[list]?.items) });
		}
	}
	const lists = [...new Set(rows.map(row => row.list))].filter(list => policy.lists[list]);
	// Items that the same lists match share their rows.
	const matches = new Map<string, { hits: ProjectRow[]; projects: number }>();
	const denied = items.flatMap(item => {
		const target = { kind: item.kind as ItemKind, id: item.name }, label = `${item.kind}:${item.name}`;
		const matched = lists.filter(list => policy.lists[list].items.some(text => itemMatches(text, target)));
		if (!matched.length) return [];
		const id = JSON.stringify(matched);
		let match = matches.get(id);
		if (!match) {
			const names = new Set(matched), hits = rows.filter(row => names.has(row.list));
			matches.set(id, match = { hits, projects: new Set(hits.map(row => row.project)).size });
		}
		const lifts = new Set(matched.flatMap(list => own.get(list)?.members.has(label) ? [own.get(list)!.row] : []));
		return [{ item, match, lifts, shown: new Set<ProjectRow>() }];
	});
	if (!denied.length) return undefined;
	const table: ProjectEntry[] = [];
	const show = ({ shown }: typeof denied[number], row: ProjectRow) => {
		if (row.index === undefined && table.length === PROJECT_ENTRIES_SHOWN) return;
		row.index ??= table.push({ project: row.project, list: row.list });
		shown.add(row);
	};
	const record = () => {
		for (const { item, match, lifts, shown } of denied) {
			const indexes = (from: ProjectRow[]) => from.sort((a, b) => a.at - b.at).map(row => row.index!);
			if (shown.size) item.projectDeny = indexes([...shown]);
			const lift = [...lifts].filter(row => shown.has(row));
			if (lift.length) item.projectLift = indexes(lift);
			item.projectDenyMore = match.projects - new Set([...shown].map(row => row.project)).size || undefined;
		}
	};
	for (const each of denied) for (const row of each.match.hits) {
		if (each.shown.size === PROJECT_DENY_SHOWN) break;
		show(each, row);
	}
	record();
	const waiting = denied.filter(({ match, shown }) => shown.size < match.hits.length);
	if (waiting.length) {
		let left = room(table), more = PROJECT_REFERENCES_MORE;
		const add = (each: typeof denied[number], row: ProjectRow) => {
			if (each.shown.has(row)) return;
			// At most: the entry in the table, then `"projectDeny":[400],` or `,400`, and the same for `projectLift`.
			const bytes = (row.index === undefined ? row.bytes : 0) + (each.shown.size ? 4 : 21) + (each.lifts.has(row) ? 21 : 0);
			if (bytes > left) return;
			const before = each.shown.size;
			show(each, row);
			if (each.shown.size > before) { left -= bytes; more--; }
		};
		for (const each of waiting) if (![...each.lifts].some(row => each.shown.has(row))) for (const row of each.lifts) { add(each, row); break; }
		for (const wanted of ["lifts", "hits"] as const) for (const each of waiting) for (const row of wanted === "lifts" ? each.lifts : each.match.hits) {
			if (more <= 0 || left < 4) break;
			add(each, row);
		}
		record();
	}
	return table.length ? table : undefined;
}

/**
 * The lists that Other list… offers a sphere: not a project's own list (one that only project entries deny, or a
 * cell's `Off in ~/…`), which a sphere would share with that project. The page leaves out the other spheres' own
 * `Off in <sphere>` lists by column.
 */
function otherListChoices(policy: SpheresFile): string[] {
	if (!policy.present) return [];
	return Object.keys(policy.lists).filter(list => !/^Off in [~/]/.test(list) && !(policy.lists[list].restricted !== true
		&& Object.values(policy.projects).some(entry => entry.deny.includes(list))
		&& !policy.spheres.some(sphere => sphere.deny.includes(list) || sphere.allow.includes(list))));
}

/** The project folders Kit offers to check in a sphere: the folders directly inside its projects folder, by name. */
function projectChoices(folder: string | null): string[] {
	if (!folder) return [];
	try {
		return fs.readdirSync(folder, { withFileTypes: true }).filter(entry => !entry.name.startsWith(".")
			&& (entry.isDirectory() || entry.isSymbolicLink() && fs.statSync(path.join(folder, entry.name), { throwIfNoEntry: false })?.isDirectory()))
			.map(entry => path.join(folder, entry.name)).sort().slice(0, PROJECT_CHOICES);
	} catch { return []; }
}
const PROJECT_CHOICES = 50;

/**
 * An item's row in the reply. `link`: the real path of the attached sphere bundle that holds it; such a bundle keeps its
 * own row for a file that other bundles link to. `common`: every project can get it, with no attachment.
 */
interface ItemRow { index: number; link?: string; common: boolean }

/** A full scan's omp check, and the project sources as they were before it started. */
interface ReachCheck { omp: OmpHost | null; batch?: DiscoveryBatch; sources?: ProjectSources }

// `check` is undefined for a light refresh, which checks nothing; its `omp` is null when omp is not installed.
async function reach(scan: KitScan, adoptions: AdoptionSnapshot, { startBudget, probes }: ReturnType<typeof startContext>,
	check?: ReachCheck, since?: string, watched?: Record<string, string>) {
	const { policy, home, bundles, notices } = scan;
	const omp = check?.omp;
	const absent = omp === null ? ompAbsence() : undefined;
	notices.push(...adoptions.kept);
	mcpStartupNotices(scan);
	stackNotices(scan);
	skillUsageNotices(scan);
	const costs = contextCosts(scan, projectKit, startBudget, probes);
	const items: (ProjectDenied & SourceFacts)[] = [];
	const rows = new Map<string, ItemRow[]>();
	const origins = new Map(bundles.map(bundle => {
		const attached = attachedBundle(bundle), stored = !attached && (bundle.kind === "sphere" || bundle.kind === "shelf");
		return [bundle.path, { link: attached ? canonicalPath(bundle.path) : undefined, stored, common: !attached && !stored }];
	}));
	const facts = new Map<string, SourceFacts>();
	let capped = false;
	function add(item: KitItem, discovered = false) {
		const resolved = canonicalPath(item.path), id = key(item, resolved);
		const origin = item.bundle === null ? undefined : origins.get(item.bundle);
		let same = rows.get(id);
		// A copy that nothing attaches, such as an adoption that stopped part way, is the item that links to it.
		const old = same?.find(row => row.link === origin?.link) ?? (origin?.stored ? same?.[0] : undefined);
		if (old) return old.index;
		if (items.length >= ITEM_LIMIT) { capped = true; return; }
		const index = items.length;
		if (!same) rows.set(id, same = []);
		same.push({ index, link: origin?.link, common: origin?.common === true });
		if (!facts.has(item.path)) facts.set(item.path, sourceFacts(item.path));
		items.push({ ...item, ...facts.get(item.path), ...(resolved !== item.path && { resolvedPath: resolved }), ...(discovered && { discovered }) });
		return index;
	}
	/** Sets a file's cell on each row that the project gets it through, or on `other`. One row counts the tokens. */
	function place(cells: Record<number, CellFacts>, attached: ReadonlySet<string>, item: Pick<KitItem, "kind" | "path" | "name">, cell: CellFacts, other?: () => number | undefined) {
		const found = rows.get(key(item))?.filter(row => row.link === undefined ? row.common : attached.has(row.link)) ?? [];
		if (!found.length) {
			const index = other?.();
			if (index !== undefined) cells[index + 1] = cell;
			return;
		}
		// Discovery matches by real path, so its inventory item can differ from the link omp loaded.
		const loaded = cell.loadedFrom && cell.loadedFrom !== item.path ? found.find(row => items[row.index].path === cell.loadedFrom) : undefined;
		const counted = loaded ?? found.find(row => items[row.index].path === item.path) ?? found[0];
		for (const row of found) cells[row.index + 1] = row === counted ? cell : { ...cell, alias: true, tokens: undefined };
	}
	for (const item of scan.items) add(item);
	const spheres = policy.present ? policy.spheres : [];
	const bundleInfo = bundles.map(bundleFacts);
	const projects = projectFolders(scan), sources = check?.sources ?? projectSources(scan, projects);
	const choices = spheres.map(sphere => projectChoices(sphere.projects_folder));
	const manager = managedOn(policy, home), delivered = scan.kitFolder ? deliveredCopy(scan.kitFolder, home) : false;
	// A change of host or delivered copy changes the rows' actions even with an identical spheres file.
	let reach = createHash("sha256").update(JSON.stringify([policy.present && policy.raw, manager, delivered, [...projects],
		// Both scans read the skills CLI locks. A lock-only change must update the available actions.
		items.map(({ owner, ...item }, index) => owner?.kind === "skills-cli" ? items[index] : item), scan.baseline,
		[...adoptions.closed], adoptions.kept,
		// The owner depends on chezmoi, which only a full scan asks; the grant reads the same in both scans.
		bundleInfo.map(b => [b.path, b.consent === true, b.exists, b.other, b.plainDirectory, b.managedSource,
			b.projects, b.projects && canonicalPath(b.path), b.movedFrom, b.names]),
		// A cost warning follows the start context, which the fingerprint adds below. Only a full scan asks chezmoi.
		notices.filter(n => !n.ownerCheckFailed && n.kind !== "high-context-cost"),
		// A light refresh after an omp upgrade must find a change, so it asks the version that a check would use.
		omp === undefined ? installedOmpVersion(home) ?? null : omp?.version ?? null,
		// omp also reads project sources that are not Kit items, such as .omp/rules in a projects folder.
		sources.stamps])).digest("hex");
	// The folders to pick from change the page, not what omp loads.
	const context = JSON.stringify([startBudget, costs, notices.filter(n => n.kind === "high-context-cost"), choices]);
	let fingerprint = createHash("sha256").update(reach + context).digest("hex");
	const unverified = sources.unverified && { sourcesUnverified: true };
	const refreshedSources = watched && ownerSourceStamps(Object.keys(watched));
	if (since === fingerprint && (!refreshedSources || Object.entries(refreshedSources).every(([file, stamp]) => stamp === watched![file])))
		return { version: KIT_VERSION, unchanged: true, sourceSupport: true, startBudget, ...unverified };
	const remoteDependent = policy.present && policy.spheres.some(sphere => sphere.auto_adds.some(rule => rule.kind === "remote"));
	// One omp start checks every project; consume results in policy order so row IDs and the limit stay stable.
	check?.batch?.attach(scan);
	const results = await Promise.all(spheres.map(sphere => omp
		? discoverKit(sphere.name, { omp }, scan).catch((error: unknown) => error instanceof Error ? error : new Error(String(error))) : null));
	// A project source that changed while omp checked: no later refresh may match this reply.
	if (check?.sources && JSON.stringify(projectSources(scan, projects)) !== JSON.stringify(check.sources)) {
		reach = createHash("sha256").update(reach + randomUUID()).digest("hex");
		fingerprint = createHash("sha256").update(reach + context).digest("hex");
	}
	const columns = [];
	for (const [i, result] of results.entries()) {
		const sphere = spheres[i], failure = result instanceof Error ? discoveryFailure(omp?.version ?? null, result)
			: result?.status === "unchecked" ? result.notices.at(-1)?.message : undefined;
		const report = result instanceof Error ? null : result;
		const cells: Record<number, CellFacts> = {}, attached = new Set(report?.bundles.map(canonicalPath));
		for (const { state, list, reason, policyClose, loadedAs, loadedFrom, ...item } of report?.cells ?? [])
			place(cells, attached, item, { state, list, reason, policyClose, loadedAs, loadedFrom, tokens: item.tokens }, () => add(item, true));
		const checked = report?.status === "checked" && report.ompVersion === omp?.version;
		const folder = sphere.projects_folder;
		const needsRemote = omp === undefined && remoteDependent;
		const estimate = !needsRemote && !checked && folder && projects.has(folder)
			? summarize(scan, [folder], projectKit).projects[0] : undefined;
		const estimated = new Set(estimate?.bundles.map(canonicalPath));
		if (estimate) for (const cell of estimate.cells) {
			place(cells, estimated, cell, { state: cell.kind === "extension" ? "unknown" : cell.open ? "open" : "closed", list: cell.list ?? undefined,
				reason: cell.reason === "disabled in file" ? "Off in its source file" : cell.reason === "disabled in settings" ? "Disabled in omp settings"
					: cell.reason === "unavailable" ? UNAVAILABLE_REASON
					: cell.list ? cell.reason : "Estimate of what loads",
				policyClose: cell.member ? { reason: cell.reason === "restricted" ? "restricted" : "deny", member: cell.member } : undefined,
				tokens: cell.tokens ?? undefined });
		}
		const reason = checked ? undefined : estimate ? "Estimate · " + (failure ?? "omp has not checked what loads")
			: needsRemote ? "Check what loads to read this project's Git remote"
			: failure ?? (omp === undefined ? "Varies by project; choose an existing project folder"
			: omp ? "The check did not complete for this sphere"
			: absent!.reason);
		columns.push({ name: sphere.name, project: report?.project ?? sphere.projects_folder, checked,
			basedOn: policy.present ? policy.links[sphere.name] : undefined, folders: choices[i],
			estimated: !!estimate, remoteDependent, reason, bundles: report?.bundles ?? estimate?.bundles, cells: checked || estimate ? cells : {} });
	}
	if (capped) notices.push({ message: "Kit reached its item limit" });
	if (omp && scan.kitFolder && policy.present) {
		const checked = columns.filter(col => col.checked);
		if (checked.length) {
			const cleanup = checkRetained(ompProfile(), { policy: policy.raw, bundles: new Set(checked.flatMap(col => col.bundles ?? [])),
				adoptions: adoptions.ids, relocations: adoptions.relocations });
			notices.push(...cleanup.notices);
			for (const id of cleanup.closed) adoptions.closed.add(id);
		}
	}
	const ownerSources = ownerSourceStamps([...items, ...bundleInfo].flatMap(({ owner }) => owner?.source ? [owner.source] : []), refreshedSources);
	const reply = { version: KIT_VERSION, sourceSupport: true, home, bundles: bundleInfo, items, notices, contextCosts: costs, startBudget, fingerprint, reach, ...unverified, ownerSources, closedAdoptions: [...adoptions.closed],
		kitFolder: scan.kitFolder, defaultKitFolder: scan.defaultKitFolder, managedOn: manager, deliveredCopy: delivered,
		policyFile: scan.policyFile,
		lists: otherListChoices(policy), omp: omp === undefined ? undefined : absent ??
			// The version ran outside the sandbox; only a check shows that omp cannot run in it.
			(omp && columns.some(col => col.reason?.endsWith(NEEDS_COMPILED))
				? { status: "unusable" as const, version: null, reason: `Kit cannot run omp at ${omp.executable}. ${NEEDS_COMPILED}` }
				: ompState(omp ?? undefined)), columns };
	const projectEntries = markProjectDenies(policy, items, table =>
		OUTPUT_LIMIT - Buffer.byteLength(JSON.stringify({ ...reply, projectEntries: table })));
	return projectEntries ? { ...reply, projectEntries } : reply;
}

/** Discovery returns one cell per file. A project check looks up each row by its exact path. */
function projectCells(scan: KitScan, cells: KitCell[], bundles: string[]) {
	const attached = new Set(bundles);
	const visible = new Set(scan.bundles.filter(bundle => bundle.kind !== "shelf" &&
		(bundle.kind !== "sphere" || attached.has(canonicalPath(bundle.path)))).map(bundle => bundle.path));
	const byFile = new Map(cells.map((cell, index) => [key(cell), index]));
	const result: (KitCell & { alias?: true })[] = [];
	for (const item of scan.items) {
		if (item.bundle && !visible.has(item.bundle)) continue;
		const index = byFile.get(key(item));
		if (index === undefined) continue;
		const cell = cells[index];
		if (cell.path === item.path) continue;
		if (!result.length) result.push(...cells);
		// Keep the one charge on the link omp loaded, even when discovery kept another spelling.
		if (cell.loadedFrom === item.path) {
			result[index] = { ...cell, ...item, tokens: cell.tokens };
			result.push({ ...cell, alias: true, tokens: undefined });
		} else result.push({ ...cell, ...item, alias: true, tokens: undefined });
	}
	return result.length ? result : cells;
}

function effectiveProjection() {
	// Leave time for policy planning, journal writes and the reply within the page's 60 s limit.
	const shortened = Number(process.env.SIMUL_KIT_TEST_DRAFT_MS);
	const deadline = performance.now() + (Number.isSafeInteger(shortened) && shortened > 0 ? Math.min(36_000, shortened) : 36_000);
	let omp: OmpHost | null | undefined, env: Record<string, string>;
	const snapshots = new WeakMap<KitScan, Map<string, WorkerResult | string>>();
	const temporary = new Set<string>();
	const project: ProjectKit<KitScan> = (scan, folder, plannedDirs, _files, forecast) => {
		if (forecast) return projectKit(scan, folder, plannedDirs, undefined, forecast === "init");
		const result = snapshots.get(scan)?.get(folder);
		if (!result || typeof result === "string") return { ...projectKit(scan, folder, plannedDirs),
			unchecked: result ?? "The isolated omp discovery check did not complete" };
		const bundles = new Set(result.bundles);
		const visible = new Set(scan.bundles.filter(bundle => bundle.kind !== "shelf" && bundle.kind !== "sphere").map(bundle => bundle.path));
		return { plan: { spheres: result.spheres, allow: result.allow, deny: result.deny, bundles: result.bundles,
			startupSources: result.startupSources, sources: { bundles: [], remove: result.removals, settings: [] } },
			items: scan.items.filter(item => !item.bundle || visible.has(item.bundle) || bundles.has(canonicalPath(item.bundle))),
			filters: { disabled: result.disabled, ignoredSkills: result.ignoredSkills, disabledAgents: result.disabledAgents }, discovery: result };
	};
	// Folders that a scan's checks already cover: the same folders and the same planned files reuse them.
	const prepared = new WeakMap<KitScan, { folders: string; files?: FileProjection }>();
	const prepareAll = (groups: { scan: KitScan; folders: string[]; files?: FileProjection }[]) => {
		const expired = `${DISCOVERY_TIMEOUT}: no time remained in this draft`;
		const work: { map: Map<string, WorkerResult | string>; jobs: { folder: string; input: DeclarativeInput }[] }[] = [];
		for (const { scan, folders, files } of groups) {
			if (!folders.length) continue;
			const key = folders.join("\0"), seen = prepared.get(scan);
			if (seen && seen.folders === key && seen.files === files) continue;
			prepared.set(scan, { folders: key, files });
			const map = new Map<string, WorkerResult | string>();
			snapshots.set(scan, map);
			if (performance.now() >= deadline) {
				for (const folder of folders) map.set(folder, expired);
				continue;
			}
			if (omp === undefined) {
				omp = installedOmp(scan.home) ?? null;
				env = discoveryEnv(scan.home, scan.agentDir);
				if (process.env.PI_CONFIG_FILES) env.PI_CONFIG_FILES = process.env.PI_CONFIG_FILES;
			}
			if (!omp) {
				for (const folder of folders) map.set(folder, ompAbsence().reason);
				continue;
			}
			const mirror = files && previewFiles(scan, files);
			if (typeof mirror === "string") {
				for (const folder of folders) map.set(folder, mirror);
				continue;
			}
			if (mirror) temporary.add(mirror.root);
			const plannedDirs = files?.steps.flatMap(step => step.type === "mkdir" ? [step.path] : step.type === "publish-bundle" ? [step.to]
				: step.type === "link" && step.attachment ? [step.path]
				: step.type === "hold-original" && step.item.type === "dir" ? [step.copy] : []);
			const adopting = files?.steps.some(step => step.type === "hold-original");
			const remote = scan.policy.present && scan.policy.spheres.some(sphere => sphere.auto_adds.some(rule => rule.kind === "remote"));
			const policy = scan.policy.present ? scan.policy.raw : null;
			const jobs = folders.flatMap(folder => {
				try {
					fs.accessSync(folder, fs.constants.R_OK | fs.constants.X_OK);
					if (!fs.statSync(folder).isDirectory()) {
						map.set(folder, "This projects folder is not a directory");
						return [];
					}
				} catch (error) {
					if (!["EACCES", "EPERM", "ENOENT", "ENOTDIR"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
					map.set(folder, "This projects folder is not accessible");
					return [];
				}
				if (!adopting && mirror?.aliases.some(([original]) =>
					nativeSources.includes(path.basename(original)) && under(folder, path.dirname(original)))) {
					map.set(folder, "The planned change touches a native project source");
					return [];
				}
				if (!adopting && mirror && linksIntoMirror(folder, scan.home, mirror.sources)) {
					map.set(folder, "A project source links to the changed files; its planned files are unchecked");
					return [];
				}
				return [{ folder, input: { policy, remotes: remote ? projectFacts(folder).remotes : [], aliases: mirror?.aliases, plannedDirs, adopting } }];
			});
			if (jobs.length) work.push({ map, jobs });
		}
		if (!work.length || !omp) return;
		const started = performance.now(), timeout = Math.min(24_000, Math.floor(deadline - started));
		const fail = (reason: string) => { for (const { map, jobs } of work) for (const { folder } of jobs) map.set(folder, reason); };
		if (timeout < 1) return fail(expired);
		const budget = Math.max(1, timeout - Math.min(1500, Math.ceil(timeout / 8)));
		const run = Bun.spawnSync([process.execPath, "--no-env-file", path.join(import.meta.dir, "preview-runner.ts")], {
			env, stdin: Buffer.from(JSON.stringify({ omp, agentDir: groups[0].scan.agentDir, home: groups[0].scan.home, profile: ompProfileName(),
				groups: work.map(({ jobs }) => jobs), budget })), stdout: "pipe", stderr: "ignore", timeout, killSignal: "SIGKILL", maxBuffer: 32 * 1024 * 1024,
		});
		// Keep the child's own reason when it gives one; never report a missing result as checked.
		if (!run.success) return fail(run.signalCode === "SIGKILL" && performance.now() - started >= timeout
			? `${DISCOVERY_TIMEOUT}: the preview runner did not finish`
			: `The isolated omp discovery runner failed (${run.signalCode ?? run.exitCode})`);
		let replies: (WorkerResult | string | null)[][];
		try { replies = JSON.parse(run.stdout.toString()); }
		catch { return fail("The isolated omp discovery check did not report a result"); }
		for (const [g, { map, jobs }] of work.entries()) for (const [i, { folder }] of jobs.entries())
			map.set(folder, replies[g]?.[i] ?? "The isolated omp discovery check did not report a result");
	};
	project.prepare = (scan, folders, files) => prepareAll([{ scan, folders, files }]);
	project.prepareAll = prepareAll;
	return { project, cleanup: () => { for (const root of temporary) fs.rmSync(root, { recursive: true, force: true }); } };
}

async function finishAdoption(profile: string, j: Journal, preferred?: string, request?: string) {
	// Both sheets allow 30 seconds. Leave time to close the journal after the final worker.
	const deadline = performance.now() + 22_000;
	const scan = scanKit({ chezmoi: false }), bundle = j.plan.kitFolder!.path;
	const sphere = scan.policy.present ? scan.policy.spheres[0] : undefined;
	const projects = new Set<string>(preferred ? [preferred] : []);
	if (j.checkedProject) projects.add(j.checkedProject);
	if (isMap(j.plan.after) && Array.isArray(j.plan.after.projects))
		for (const row of j.plan.after.projects) if (isMap(row) && typeof row.path === "string") projects.add(row.path);
	if (scan.policy.present)
		for (const row of scan.policy.spheres) if (row.projects_folder) projects.add(row.projects_folder);
	for (const project of scan.bundles.find(row => row.path === bundle)?.projects ?? []) projects.add(project);
	const omp = installedOmp(scan.home);
	const ctx = localState(profile), reply = { version: KIT_VERSION, id: j.plan.id, op: j.plan.op, phase: j.phase };
	const refused = (message: string, extra?: object) => {
		if (request) withJournal(ctx, () => recordAdoptionRefusal(ctx, j.plan.id, request, "done", message));
		console.log(JSON.stringify({ ...reply, closed: false, refused: message, ...extra }));
		return 1;
	};
	if (request && j.adoptionRefusals && Object.hasOwn(j.adoptionRefusals, request)) return refused(j.adoptionRefusals[request].why);
	if (!scan.policy.present || !omp) return refused("Kit needs omp to check the projects first");
	const dirs = [...projects];
	const key = createHash("sha256").update(JSON.stringify([omp.version, bundle, dirs, scan.policy.raw])).digest("hex");
	const previous = j.reachProgress?.key === key ? j.reachProgress : undefined;
	const unchecked = previous?.unchecked ?? [];
	let next = previous ? dirs.length - previous.remaining : 0;
	// Only negative attempts cross calls. Closing always needs a fresh, positive omp result.
	const record = () => withJournal(ctx, () => {
		const live = load(ctx, j.plan.id);
		if (live.closed || live.undo || live.phase !== "done") throw new KitRefusal("The adoption changed. Check it again.");
		const remaining = dirs.length - next;
		if (remaining) {
			if (live.reachProgress?.key === key && live.reachProgress.remaining <= remaining) return;
			live.reachProgress = { key, remaining, unchecked };
		} else {
			if (!live.reachProgress) return;
			delete live.reachProgress;
		}
		save(journalPath(ctx, j.plan.id), live);
		checkpoint("reach-progress");
	});
	try {
		while (next < dirs.length) {
			if (performance.now() + DISCOVERY_WORKER_MS > deadline) {
				record();
				const remaining = dirs.length - next;
				return refused(`${remaining} ${remaining === 1 ? "project" : "projects"} left to check`, { remaining, unchecked });
			}
			const batch = dirs.slice(next, next + (next === 0 && preferred ? 1 : 2));
			const results = await Promise.all(batch.map(project => discoverKit(sphere?.name ?? null, { project, omp }, scan)));
			for (const [i, result] of results.entries()) {
				if (result.status !== "checked" || result.ompVersion !== omp.version) {
					unchecked.push({ path: batch[i], message: result.notices.at(-1)?.message ?? "omp could not check this project" });
					continue;
				}
				if (!result.bundles.includes(bundle)) continue;
				const cleanup = checkRetained(profile, { policy: scan.policy.raw, bundles: new Set(result.bundles), adoptions: new Set([j.plan.id]),
					only: j.plan.id, project: batch[i] });
				if (!cleanup.closed.includes(j.plan.id)) return refused(cleanup.notices[0]?.message ?? "Kit could not close the adoption. Check again.");
				console.log(JSON.stringify({ ...reply, closed: true, project: batch[i], kept: cleanup.notices.flatMap(notice => notice.path ? [notice.path] : []) }));
				return 0;
			}
			next += batch.length;
			record();
		}
	} catch (error) {
		if (error instanceof KitRefusal) return refused(error.message);
		throw error;
	}
	return refused(unchecked[0]?.message ?? "No checked project gets this bundle. Check another project or use Undo.", { unchecked });
}

export async function kitReadCli(args: string[]): Promise<number> {
	const [op, ...options] = args;
	if (op === "move-learned") {
		const flags = options.filter(flag => flag !== "--json" && flag !== "--view");
		const name = takeOpt(flags, "--skill"), learnedSphere = takeOpt(flags, "--sphere");
		if (!name || !learnedSphere || flags.length || !options.includes("--json"))
			throw new Usage("Use kit move-learned --skill NAME --sphere NAME --json");
		const { project, cleanup } = effectiveProjection();
		try { return kitWriteCli(["plan", ...options.filter(flag => flag === "--json" || flag === "--view")], scanKit, project, undefined, { op: "file-in", name, learnedSphere }); }
		finally { cleanup(); }
	}
	if (["--version", "--help", "plan", "apply", "undo", "history", "recover", "done", "consent", "rule-support", "fields", "regex", "init", "owner", "source", "git", "secret"].includes(op)) {
		const request = takeOpt(options, "--request");
		if (request !== undefined && (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$/.test(request) || !["done", "undo", "recover"].includes(op) || !options.includes("--yes")))
			throw new Usage("--request needs a confirmed adoption action and its request ID");
		if (request !== undefined) args = [op, ...options];
		if (op === "recover" && options.includes("--status")) {
			const operands = options.filter(flag => flag !== "--json" && flag !== "--status");
			if (operands.length !== 1 || request) throw new Usage("Use kit recover PLAN_ID --status");
			const id = operands[0], ctx = localState(ompProfile());
			if (!fs.lstatSync(journalPath(ctx, id), { throwIfNoEntry: false })) { console.log(JSON.stringify({ id, missing: true })); return 0; }
			const j = load(ctx, id);
			console.log(JSON.stringify({ id, op: j.plan.op, phase: j.phase, closed: j.closed, undo: j.undo, source: j.plan.kitFolder?.source,
				remaining: j.reachProgress?.remaining, kept: j.retained?.map(row => row.path), adoptionRefusals: j.adoptionRefusals }));
			return 0;
		}
		if (op === "done" && options.includes("--yes")) {
			const preferred = takeOpt(options, "--project");
			if (preferred !== undefined && !path.isAbsolute(preferred)) throw new Usage("--project needs an absolute folder path");
			args = [op, ...options];
			const operands = options.filter(flag => flag !== "--yes" && flag !== "--json" && flag !== "--view");
			if (operands.length === 1) {
				const profile = ompProfile();
				let j: Journal | undefined;
				try { j = load(localState(profile), operands[0]); }
				catch (error) { if (!(error instanceof KitRefusal)) throw error; }
				// On a host that does not manage the Kit, the write CLI refuses Done before any check or progress record.
				if (j?.plan.op === "adopt-bundle" && j.phase === "done" && !j.closed && !j.undo && managedOn(readSpheresFile(localState(profile).policy, os.homedir()), os.homedir()) === undefined)
					return finishAdoption(profile, j, preferred, request);
			}
		}
		if (op === "source" || op === "git" || op === "secret") return kitWriteCli(args, scanKit, projectKit);
		const { project, cleanup } = effectiveProjection();
		try { return kitWriteCli(args, scanKit, project, request); } finally { cleanup(); }
	}
	if (op === "usage-refresh") {
		if (options.length !== 1 || options[0] !== "--json") throw new Usage("Use kit usage-refresh --json");
		const scan = scanKit({ chezmoi: false });
		console.log(JSON.stringify(refreshSkillUsage(scan)));
		return 0;
	}
	if (!options.includes("--json")) throw new Usage("Kit scan and discover require --json");
	const flags = options.filter(option => option !== "--json");
	let result: unknown;
	if (op === "project-template") {
		const operands = flags.filter(flag => flag !== "--view");
		if (operands.length !== 1) throw new Usage("Use kit project-template FOLDER --json");
		result = projectTemplate(operands[0]);
	} else if (op === "scan") {
		const context = startContext(flags);
		const adoptions = adoptionSnapshot(ompProfile());
		if (flags[0] === "--refresh") {
			const watchOwners = flags.at(-1) === "--owner-sources";
			if (watchOwners) flags.pop();
			if (flags.length > 2 || flags[1] && !/^[a-f0-9]{64}$/.test(flags[1])) throw new Usage("Use kit scan --refresh [fingerprint] --json");
			const watched: unknown = watchOwners ? await Bun.stdin.json() : undefined;
			if (watchOwners && (!isMap(watched) || Object.entries(watched).some(([file, stamp]) => !path.isAbsolute(file) || typeof stamp !== "string")))
				throw new Usage("Expected owner source stamps keyed by absolute path");
			result = await reach(scanKit({ chezmoi: false }), adoptions, context, undefined, flags[1], watched as Record<string, string> | undefined);
		} else {
			if (flags.length > 1 || flags.length === 1 && flags[0] !== "--reach") throw new Usage("Use kit scan [--reach | --refresh] --json");
			let scan: KitScan, check: ReachCheck | undefined;
			if (flags.length) {
				// omp checks the projects while the chezmoi owner check (synchronous, about 0.5 s) runs here.
				// Both scans read one spheres file; the reply takes owners and notices from the full scan.
				const policy = kitPolicy(), omp = installedOmp(os.homedir()) ?? null;
				check = { omp };
				// Only a running discovery needs a second inventory and before/after source stamps.
				if (omp && policy.policy?.present && policy.policy.spheres.some(sphere => sphere.projects_folder)) {
					const light = scanKit({ ...policy, chezmoi: false });
					check.sources = projectSources(light, projectFolders(light));
					check.batch = startDiscoveryBatch(light, omp);
				}
				scan = scanKit(policy);
			} else scan = scanKit();
			// Kit 0.411.1 and older kept an omp SDK copy here for each omp version, about 350 MB each.
			fs.rmSync(path.join(kitLocation(scan.home).stateDir, "kit-sdk"), { recursive: true, force: true });
			if (check) result = await reach(scan, adoptions, context, check);
			else {
				mcpStartupNotices(scan);
				stackNotices(scan);
				skillUsageNotices(scan);
				const costs = contextCosts(scan, projectKit, context.startBudget, context.probes), omp = installedOmp(scan.home);
				const { policy, home: _home, baseline: _baseline, ...base } = scan;
				result = { ...base, contextCosts: costs, startBudget: context.startBudget, sourceSupport: true, omp: ompState(omp), closedAdoptions: [...adoptions.closed], notices: [...base.notices, ...adoptions.kept], managedOn: managedOn(policy, scan.home),
					deliveredCopy: scan.kitFolder ? deliveredCopy(scan.kitFolder, scan.home) : false,
					// Spheres file history: a write made outside Kit shows here without any writer running (slice 15).
					policyHistory: policyHistory(localState(ompProfile())),
					policy: policy.present ? { present: true, owner: policy.owner,
						spheres: policy.spheres.map(({ settings: _settings, ...sphere }) => sphere), lists: policy.lists, placements: policy.placements, projects: policy.projects } : policy };
			}
		}
	} else if (op === "waiting-updates") {
		const project = takeOpt(flags, "--project"), sphere = takeOpt(flags, "--sphere");
		if (!project || !path.isAbsolute(project) || flags.length) throw new Usage("Use kit waiting-updates --project PATH [--sphere NAME] --json");
		const scan = scanKit({ items: [], chezmoi: false });
		const { plan } = projectKit(scan, project, undefined, undefined, false, process.env.SIMUL_SPHERES);
		result = waitingUpdates(localState(scan.agentDir), scan, plan.bundles, sphere ?? null);
	} else if (op === "discover") {
		let sphere: string | undefined, project: string | undefined;
		const trust: string[] = [];
		for (let i = 0; i < flags.length; i += 2) {
			const flag = flags[i], value = flags[i + 1];
			if (!value || value.startsWith("-")) throw new Usage(`${flag} needs a value`);
			if (flag === "--sphere" && !sphere) sphere = value;
			else if (flag === "--project" && !project) project = value;
			else if (flag === "--trust-provider") trust.push(value);
			else throw new Usage(`Unexpected argument: ${flag}`);
		}
		if (!sphere && !project) throw new Usage("Give --sphere NAME or --project DIR");
		const profile = ompProfile(), adoptions = project ? adoptionSnapshot(profile) : undefined;
		const scan = scanKit(), report = await discoverKit(sphere ?? null, { project, trust }, scan);
		if (adoptions && (adoptions.ids.size || adoptions.relocations.size) && scan.policy.present && report.project
			&& report.status === "checked" && report.ompVersion === installedOmpVersion(scan.home)) {
			const cleanup = checkRetained(profile, { policy: scan.policy.raw, bundles: new Set(report.bundles),
				adoptions: adoptions.ids, relocations: adoptions.relocations, project: report.project });
			report.notices.push(...cleanup.notices);
		}
		result = project && report.status === "checked"
			? { ...report, cells: projectCells(scan, report.cells, report.bundles) } : report;
	} else throw new Usage("Kit scan|discover|plan|apply|undo|recover|consent|rule-support");
	const text = JSON.stringify(result);
	if (Buffer.byteLength(text) > OUTPUT_LIMIT) throw new Error("Kit output exceeds the limit");
	console.log(text);
	return 0;
}

if (import.meta.main) {
	try { process.exit(await kitReadCli(process.argv.slice(2))); }
	catch (error) { console.error(error instanceof Error ? error.message : String(error)); process.exit(1); }
}
