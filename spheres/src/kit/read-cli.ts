import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash, randomUUID } from "node:crypto";
import { canonicalPath, projectFacts } from "../anchors.ts";
import { takeOpt, Usage } from "../cli-args.ts";
import { isMap, projectOwnLists, readSpheresFile, type SpheresFile } from "../spheres-file.ts";
import { itemMatches, type ItemKind } from "../plan.ts";
import { discoverKit, discoveryFailure, DISCOVERY_WORKER_MS, startDiscoveryBatch, type DiscoveryBatch } from "./discover.ts";
import { installedOmp, installedOmpVersion, ompAbsence, ompState, type OmpHost } from "./omp-host.ts";
import { ompProfileName } from "../move/common.ts";
import { kitLocation, kitPolicy, projectKit, scanKit, type KitScan } from "./scan.ts";
import { discoveryEnv, DISCOVERY_TIMEOUT } from "./discovery-isolation.ts";
import { summarize, type FileProjection, type ProjectKit } from "./engine/plan.ts";
import { linksIntoMirror, nativeSources, previewFiles } from "./preview-files.ts";
import { projectFolders, projectSources, type ProjectSources } from "./project-sources.ts";
import type { DeclarativeInput, WorkerResult } from "./discovery-worker.ts";
import { KitRefusal, under } from "./engine/disk.ts";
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
type CellFacts = Pick<KitCell, "state" | "list" | "reason" | "policyClose" | "loadedAs" | "loadedFrom" | "tokens">;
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

interface AdoptionSnapshot { ids: Set<string>; closed: Set<string>; kept: NonNullable<Journal["retained"]> }

function adoptionSnapshot(profile: string): AdoptionSnapshot {
	const ids = new Set<string>(), closed = new Set<string>();
	const kept: AdoptionSnapshot["kept"] = [];
	for (const j of entries(localState(profile))) {
		if (j.plan.op !== "adopt-bundle" || j.phase !== "done" || j.undo) continue;
		if (j.closed) closed.add(j.plan.id);
		else ids.add(j.plan.id);
		for (const notice of j.retained ?? []) if (fs.existsSync(notice.path)) kept.push(notice);
	}
	return { ids, closed, kept };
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
 * On an item: the `projectEntries` (1-based) that deny it, at most PROJECT_DENY_SHOWN of them, with
 * `projectDenyMore` projects that none of them names. `projectLift`: those Kit can lift here, because only that
 * entry uses the list and the list names the item itself, not a pattern.
 */
type ProjectDenied = KitItem & { projectDeny?: number[]; projectLift?: number[]; projectDenyMore?: number };
/** Entries per item in a reply: every item can match lists that many entries deny. */
const PROJECT_DENY_SHOWN = 8;
/** Entries in a reply's table: only those an item names, and at most this many, so folder paths stay bounded. */
const PROJECT_ENTRIES_SHOWN = 400;

/**
 * Records on each item the project entries that deny it, and returns the entries; nothing when no entry denies.
 * The sphere columns check the projects folders, not these.
 */
function markProjectDenies(policy: SpheresFile, items: ProjectDenied[]): ProjectEntry[] | undefined {
	if (!policy.present) return undefined;
	const table: ProjectEntry[] = [];
	const rows: { project: string; list: string; own: boolean; index?: number }[] = Object.entries(policy.projects).flatMap(([project, entry]) => {
		const own = projectOwnLists(policy, project);
		return entry.deny.map(list => ({ project, list, own: own.includes(list) }));
	});
	if (!rows.length) return undefined;
	for (const item of items) {
		const target = { kind: item.kind as ItemKind, id: item.name }, label = `${item.kind}:${item.name}`;
		const shown = new Set<string>(), left = new Set<string>();
		for (const row of rows) {
			const members = policy.lists[row.list]?.items;
			if (!members?.some(text => itemMatches(text, target))) continue;
			if ((item.projectDeny?.length ?? 0) === PROJECT_DENY_SHOWN
				|| row.index === undefined && table.length === PROJECT_ENTRIES_SHOWN) { left.add(row.project); continue; }
			row.index ??= table.push({ project: row.project, list: row.list });
			shown.add(row.project);
			(item.projectDeny ??= []).push(row.index);
			if (row.own && members.includes(label)) (item.projectLift ??= []).push(row.index);
		}
		for (const project of shown) left.delete(project);
		if (left.size) item.projectDenyMore = left.size;
	}
	return table.length ? table : undefined;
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

/** A full scan's omp check, and the project sources as they were before it started. */
interface ReachCheck { batch: DiscoveryBatch; sources: ProjectSources }

// `check` is undefined for a light refresh, which checks nothing; its `omp` is null when omp is not installed.
async function reach(scan: KitScan, adoptions: AdoptionSnapshot, { startBudget, probes }: ReturnType<typeof startContext>,
	check?: ReachCheck, since?: string, watched?: Record<string, string>) {
	const { policy, home, bundles, notices } = scan;
	const omp = check?.batch.omp;
	const absent = omp === null ? ompAbsence() : undefined;
	notices.push(...adoptions.kept);
	mcpStartupNotices(scan);
	stackNotices(scan);
	skillUsageNotices(scan);
	const costs = contextCosts(scan, projectKit, startBudget, probes);
	const items: (ProjectDenied & SourceFacts)[] = [];
	const identities = new Map<string, number>();
	const facts = new Map<string, SourceFacts>();
	let capped = false;
	function add(item: KitItem, discovered = false) {
		const resolved = canonicalPath(item.path), id = key(item, resolved), old = identities.get(id);
		if (old !== undefined) return old;
		if (items.length >= ITEM_LIMIT) { capped = true; return; }
		const index = items.length;
		identities.set(id, index);
		if (!facts.has(item.path)) facts.set(item.path, sourceFacts(item.path));
		items.push({ ...item, ...facts.get(item.path), ...(resolved !== item.path && { resolvedPath: resolved }), ...(discovered && { discovered }) });
		return index;
	}
	for (const item of scan.items) add(item);
	const spheres = policy.present ? policy.spheres : [];
	const bundleInfo = bundles.map(bundleFacts);
	const projects = projectFolders(scan), sources = check?.sources ?? projectSources(scan, projects);
	const choices = spheres.map(sphere => projectChoices(sphere.projects_folder));
	// `reach`: what omp loads depends on these. The fingerprint adds the start context, which a probe changes alone.
	let reach = createHash("sha256").update(JSON.stringify([policy.present && policy.raw, [...projects],
		// Both scans read the skills CLI locks. A lock-only change must update the available actions.
		items.map(({ owner, ...item }, index) => owner?.kind === "skills-cli" ? items[index] : item), scan.baseline,
		[...adoptions.closed], adoptions.kept,
		// The owner depends on chezmoi, which only a full scan asks; the grant reads the same in both scans.
		bundleInfo.map(b => [b.path, b.consent === true, b.exists, b.other]),
		// A cost warning follows the start context, which the fingerprint adds below.
		notices.filter(n => n.kind && n.kind !== "high-context-cost" || n.path && n.message.includes("regular expression")),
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
	check?.batch.attach(scan);
	const results = await Promise.all(spheres.map(sphere => omp
		? discoverKit(sphere.name, { omp }, scan).catch((error: unknown) => error instanceof Error ? error : new Error(String(error))) : null));
	// A project source that changed while omp checked: no later refresh may match this reply.
	if (check && JSON.stringify(projectSources(scan, projects)) !== JSON.stringify(check.sources)) {
		reach = createHash("sha256").update(reach + randomUUID()).digest("hex");
		fingerprint = createHash("sha256").update(reach + context).digest("hex");
	}
	const columns = [];
	for (const [i, result] of results.entries()) {
		const sphere = spheres[i], failure = result instanceof Error ? discoveryFailure(omp?.version ?? null, result)
			: result?.status === "unchecked" ? result.notices.at(-1)?.message : undefined;
		const report = result instanceof Error ? null : result;
		const cells: Record<number, CellFacts> = {};
		for (const { state, list, reason, policyClose, loadedAs, loadedFrom, ...item } of report?.cells ?? []) {
			const index = add(item, true);
			if (index !== undefined) cells[index + 1] = { state, list, reason, policyClose, loadedAs, loadedFrom, tokens: item.tokens };
		}
		const checked = report?.status === "checked" && report.ompVersion === omp?.version;
		const folder = sphere.projects_folder;
		const needsRemote = omp === undefined && remoteDependent;
		const estimate = !needsRemote && !checked && folder && projects.has(folder)
			? summarize(scan, [folder], projectKit).projects[0] : undefined;
		if (estimate) for (const cell of estimate.cells) {
			const index = identities.get(key(cell));
			if (index === undefined) continue;
			cells[index + 1] = { state: cell.kind === "extension" ? "unknown" : cell.open ? "open" : "closed", list: cell.list ?? undefined,
				reason: cell.reason === "disabled in file" ? "Off in its source file" : cell.reason === "disabled in settings" ? "Disabled in omp settings"
					: cell.reason === "unavailable" ? UNAVAILABLE_REASON
					: cell.list ? cell.reason : "Estimate of what loads",
				policyClose: cell.member ? { reason: cell.reason === "restricted" ? "restricted" : "deny", member: cell.member } : undefined,
				tokens: cell.tokens ?? undefined };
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
	const projectEntries = markProjectDenies(policy, items);
	if (omp && scan.kitFolder && policy.present) {
		const checked = columns.filter(col => col.checked);
		if (checked.length) {
			const cleanup = checkRetained(ompProfile(), { policy: policy.raw, bundles: new Set(checked.flatMap(col => col.bundles ?? [])), adoptions: adoptions.ids });
			notices.push(...cleanup.notices);
			for (const id of cleanup.closed) adoptions.closed.add(id);
		}
	}
	const ownerSources = ownerSourceStamps([...items, ...bundleInfo].flatMap(({ owner }) => owner?.source ? [owner.source] : []), refreshedSources);
	return { version: KIT_VERSION, sourceSupport: true, home, bundles: bundleInfo, items, notices, contextCosts: costs, startBudget, fingerprint, reach, ...unverified, ownerSources, closedAdoptions: [...adoptions.closed],
		kitFolder: scan.kitFolder, defaultKitFolder: scan.defaultKitFolder, managedOn: managedOn(policy, home),
		deliveredCopy: scan.kitFolder ? deliveredCopy(scan.kitFolder, home) : false,
		policyFile: scan.policyFile,
		lists: policy.present ? Object.keys(policy.lists) : [], ...(projectEntries && { projectEntries }),
		omp: omp === undefined ? undefined : absent ?? ompState(omp ?? undefined), columns };
}

// A folder check from a plan, kept for the Apply that follows it: Apply rebuilds the plan and every check of
// files, owners, journals and secrets, and reuses omp's answer for a folder only when everything that answer
// read is the same. One file per host; entries older than this go.
const CHECK_CACHE_MS = 2 * 60 * 1000;
const CHECK_CACHE_MAX = 64;
type CheckCache = Record<string, { at: number; result: WorkerResult }>;
function checkCachePath(home: string) {
	return path.join(kitLocation(home).stateDir, "kit-check-cache.json");
}
function readCheckCache(home: string): CheckCache {
	try {
		const raw = JSON.parse(fs.readFileSync(checkCachePath(home), "utf8"));
		return isMap(raw) ? raw as CheckCache : {};
	} catch { return {}; }
}
function writeCheckCache(home: string, cache: CheckCache) {
	const now = Date.now();
	const kept = Object.entries(cache).filter(([, entry]) => now - entry.at < CHECK_CACHE_MS)
		.sort((a, b) => b[1].at - a[1].at).slice(0, CHECK_CACHE_MAX);
	const file = checkCachePath(home), temp = `${file}.${process.pid}.tmp`;
	try {
		fs.mkdirSync(path.dirname(file), { recursive: true });
		fs.writeFileSync(temp, JSON.stringify(Object.fromEntries(kept)), { mode: 0o600 });
		fs.renameSync(temp, file);
	} catch { fs.rmSync(temp, { force: true }); }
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
	let cache: CheckCache | undefined;
	const prepareAll = (groups: { scan: KitScan; folders: string[]; files?: FileProjection }[]) => {
		const expired = `${DISCOVERY_TIMEOUT}: no time remained in this draft`;
		const work: { map: Map<string, WorkerResult | string>; scan: KitScan;
			jobs: { folder: string; input: DeclarativeInput; key?: string; stamp?: string }[] }[] = [];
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
			if (!jobs.length) continue;
			// What omp's answer for a folder depends on: the scan (policy, items, bundles), the job's input with the
			// mirror's own folder left out, the planned files, what omp reads in the folder, and omp itself. A marker
			// rule reads files the stamp does not cover: those folders are always checked.
			const marker = scan.policy.present && scan.policy.spheres.some(sphere => sphere.auto_adds.some(rule => rule.kind === "marker"));
			const base = marker ? undefined : JSON.stringify([JSON.stringify(scan), files && { steps: files.steps, access: files.access },
				(omp as OmpHost).executable, (omp as OmpHost).version]);
			const keyed = jobs.map(job => {
				if (base === undefined) return { ...job };
				const sources = projectSources(scan, [job.folder]);
				if (sources.unverified) return { ...job };
				const stamp = JSON.stringify(sources.stamps);
				const aliases = job.input.aliases?.map(([original, copy]) => [original, mirror ? copy.replace(mirror.root, "\0mirror") : copy]);
				const key = createHash("sha256").update(JSON.stringify([base, job.folder, { ...job.input, aliases }, stamp])).digest("hex");
				return { ...job, key, stamp };
			});
			cache ??= readCheckCache(scan.home);
			const misses = keyed.filter(job => {
				const hit = job.key ? cache![job.key] : undefined;
				if (!hit || Date.now() - hit.at >= CHECK_CACHE_MS) return true;
				map.set(job.folder, hit.result);
				return false;
			});
			if (misses.length) work.push({ map, jobs: misses, scan });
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
		let stored = false;
		for (const [g, { map, jobs, scan }] of work.entries()) for (const [i, { folder, key, stamp }] of jobs.entries()) {
			const result = replies[g]?.[i] ?? "The isolated omp discovery check did not report a result";
			map.set(folder, result);
			// Keep an answer only when what omp read did not change while it checked.
			if (key && typeof result !== "string" && JSON.stringify(projectSources(scan, [folder]).stamps) === stamp) {
				cache![key] = { at: Date.now(), result };
				stored = true;
			}
		}
		if (stored) writeCheckCache(groups[0].scan.home, cache!);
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
	const omp = installedOmp(scan.home);
	const ctx = localState(profile), reply = { version: KIT_VERSION, id: j.plan.id, op: j.plan.op, phase: j.phase };
	const refused = (message: string, extra?: object) => {
		if (request) withJournal(ctx, () => recordAdoptionRefusal(ctx, j.plan.id, request, "done", message));
		console.log(JSON.stringify({ ...reply, closed: false, refused: message, ...extra }));
		return 1;
	};
	if (request && j.adoptionRefusals && Object.hasOwn(j.adoptionRefusals, request)) return refused(j.adoptionRefusals[request].why);
	if (!scan.policy.present || !sphere || !omp) return refused("Kit needs omp to check the projects first");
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
			const results = await Promise.all(batch.map(project => discoverKit(sphere.name, { project, omp }, scan)));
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
	if (["--version", "--help", "plan", "apply", "undo", "recover", "done", "consent", "rule-support", "fields", "regex", "init", "owner", "source", "git", "secret"].includes(op)) {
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
				const policy = kitPolicy(), light = scanKit({ ...policy, chezmoi: false });
				const sources = projectSources(light, projectFolders(light));
				check = { batch: startDiscoveryBatch(light, installedOmp(light.home) ?? null), sources };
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
		if (!sphere) throw new Usage("--sphere needs a sphere name");
		const profile = ompProfile(), adoptions = project ? adoptionSnapshot(profile).ids : undefined;
		const scan = scanKit(), report = await discoverKit(sphere, { project, trust }, scan);
		if (adoptions?.size && scan.policy.present && report.project && report.status === "checked" && report.ompVersion === installedOmpVersion(scan.home)) {
			const cleanup = checkRetained(profile, { policy: scan.policy.raw, bundles: new Set(report.bundles), adoptions, project: report.project });
			report.notices.push(...cleanup.notices);
		}
		result = report;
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
