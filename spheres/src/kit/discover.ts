import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors.ts";
import { skillMatches, startupRemovalApplies } from "../plan.ts";
import { discoveryEnv, discoveryLimit, DISCOVERY_TIMEOUT, DiscoveryTimeout, NO_SANDBOX } from "./discovery-isolation.ts";
import type { DeclarativeInput, WorkerResult, WorkerRow } from "./discovery-worker.ts";
import { installedOmp, ompAbsence, runHostedWorker, type OmpHost } from "./omp-host.ts";
import { projectKit, scanKit, sourceBundle, type KitScan } from "./scan.ts";
import { KIT_VERSION, type KitCell, type KitItem, type KitNotice } from "./types.ts";
import { projectOwnLists } from "../spheres-file.ts";
import { UNAVAILABLE_REASON } from "./devbox-unavailable";

const MAX_OUTPUT = 2 * 1024 * 1024;
/** omp checked the folder and did not load the item, for no reason that Kit can name. The view names the folder. */
const NOT_LOADED = "omp does not load it";
const SKIPPED = {
	"no-description": "omp skips this skill because it has no description",
	"name-separator": "omp skips this skill because its name contains / or \\",
	"git-ignored": "omp skips this file because Git ignores it",
} as const;
const BATCH_OVERHEAD = 64 * 1024;
const packageProvider = /^(?:agent-plugins|claude-plugins|skillshare)$/;
const key = (item: Pick<KitItem, "kind" | "path" | "name">) => `${item.kind}\0${canonicalPath(item.path)}\0${["mcp", "command"].includes(item.kind) ? item.name : ""}`;

export interface DiscoveryOptions {
	project?: string;
	trust?: readonly string[];
	/** The installed omp when the caller has looked it up already; `null` when there is none. */
	omp?: OmpHost | null;
}

export interface KitDiscovery {
	version: number;
	/** Null for a check of a project without a named sphere. */
	sphere: string | null;
	project: string | null;
	ompVersion: string | null;
	status: "checked" | "unchecked";
	cells: KitCell[];
	spheres: string[];
	bundles: string[];
	notices: KitNotice[];
	/** The lists of the project's own entry that nothing else uses (projectOwnLists): Kit can lift these for it alone. */
	projectLists?: string[];
}

export const DISCOVERY_WORKER_MS = 6_000;
let workers = 0;
const waiting: Array<() => void> = [];
async function limited<T>(job: () => Promise<T>): Promise<T> {
	if (workers >= 2) {
		const { promise, resolve } = Promise.withResolvers<void>();
		waiting.push(resolve);
		await promise;
	} else workers++;
	try { return await job(); }
	finally {
		const next = waiting.shift();
		if (next) next();
		else workers--;
	}
}

function checkedCell(item: KitItem, row: WorkerRow | undefined, result: WorkerResult): KitCell {
	if (row) return { ...item, state: "open", loadedAs: row.name, loadedFrom: row.path, tokens: row.tokens };
	if (item.kind === "extension") return { ...item, state: "unknown", reason: "Executable provider did not run" };
	if (item.disabled) return { ...item, state: "closed", reason: "Off in its source file" };
	if (item.unavailable) return { ...item, state: "closed", reason: UNAVAILABLE_REASON };
	const remove = result.removals.find(entry => startupRemovalApplies(entry, item.kind, item.name));
	if (remove) {
		return { ...item, state: "closed", list: remove.list,
			reason: remove.sphere ? `Closed by list ${remove.list}` : `Restricted list ${remove.list} closes ${remove.id}`,
			policyClose: { reason: remove.sphere ? "deny" : "restricted", member: remove.id } };
	}
	if (result.disabled.includes(`${item.kind}:${item.name}`) || item.kind === "agent" && result.disabledAgents.includes(item.name)
		|| item.kind === "skill" && result.ignoredSkills.some(glob => skillMatches(glob, item.name))) {
		return { ...item, state: "closed", reason: "Disabled in omp settings" };
	}
	if (item.skip) return { ...item, state: "closed", reason: SKIPPED[item.skip], cause: item.skip };
	// omp reads rule and command files with the same pattern as the scan, but leaves out the files that Git ignores:
	// a file that omp did not even find is one of those.
	if ((item.kind === "rule" || item.kind === "command") && !result.candidates.some(candidate =>
		candidate.kind === item.kind && canonicalPath(candidate.path) === canonicalPath(item.path))
		&& !result.switchedOff.some(file => canonicalPath(file) === canonicalPath(item.path))) {
		return { ...item, state: "closed", reason: SKIPPED["git-ignored"], cause: "git-ignored" };
	}
	const other = result.active.find(candidate => candidate.kind === item.kind && candidate.name === item.name);
	return { ...item, state: "closed", reason: other ? `Shadowed by ${other.path}` : NOT_LOADED };
}

/** An omp on PATH that starts another program cannot do so in the sandbox, which runs only the file it was given. */
export const NEEDS_COMPILED = "Kit needs the compiled omp, not a script that starts it";

/** Keep the child's own reason (a missing signal or a failed command) for the Kit page. Never retry here. */
export function discoveryFailure(version: string | null, error: unknown): string {
	const detail = error instanceof Error ? error.message : "";
	const omp = version ? `omp ${version}` : "omp";
	if (/sandbox-exec: execvp\(\) of .* failed: Operation not permitted/.test(detail)) return `Not checked with ${omp}: ${NEEDS_COMPILED}`;
	if (detail.startsWith(DISCOVERY_TIMEOUT)) return `Not checked with ${omp}: ${detail}`;
	if (detail.startsWith("Discovery command failed") || detail === NO_SANDBOX) return `Not checked with ${omp}: ${detail}`;
	return `Not checked with ${omp}: discovery worker failed or reached its limit`;
}

/** Cache only within an immutable static snapshot. A new scan always reads new disk facts. */
const snapshotResults = new WeakMap<KitScan, Map<string, Promise<KitDiscovery>>>();
function snapshotCache(kit: KitScan) {
	let cache = snapshotResults.get(kit);
	if (!cache) snapshotResults.set(kit, cache = new Map());
	return cache;
}
const cacheKey = (sphere: string | null, options: DiscoveryOptions) => JSON.stringify([sphere, options.project, options.trust, options.omp]);

export function discoverKit(sphere: string | null, options: DiscoveryOptions = {}, kit = scanKit()): Promise<KitDiscovery> {
	const cache = snapshotCache(kit), id = cacheKey(sphere, options);
	let result = cache.get(id);
	if (!result) {
		result = discoverSnapshot(sphere, options, kit);
		cache.set(id, result);
	}
	return result;
}

interface WorkerJob { omp: OmpHost; project: string; input: DeclarativeInput }
type WorkerOutcome = { result: WorkerResult } | { error: unknown };

/** The worker job that checks a project with omp, or why the static scan alone answers for it. */
function workerJob(project: string | null, omp: OmpHost | undefined, kit: KitScan): WorkerJob | string {
	if (!project || !fs.existsSync(project)) return "Varies by project; choose an existing project folder";
	if (!omp) return `Not checked with omp: ${ompAbsence().reason}`;
	const policy = kit.policy.present ? kit.policy.raw : null;
	const remotes = kit.policy.present && kit.policy.spheres.some(s => s.auto_adds.some(a => a.kind === "remote"))
		? projectFacts(project).remotes : [];
	return { omp, project, input: { policy, remotes } };
}

/** One sphere's check as the static scan sees it, and its report when omp does not check the project. */
interface SphereCheck {
	sphere: string | null;
	project: string | null;
	omp: OmpHost | undefined;
	notices: KitNotice[];
	fallback(reason: string): KitDiscovery;
}

function sphereCheck(sphere: string | null, options: DiscoveryOptions, kit: KitScan): SphereCheck {
	const spec = sphere !== null && kit.policy.present ? kit.policy.spheres.find(s => s.name === sphere) : undefined;
	if (sphere !== null && !spec) throw new Error(`Unknown sphere: ${sphere}`);
	if (sphere === null && !options.project) throw new Error("Give a project folder or a sphere");
	const project = options.project ? path.resolve(options.project) : spec?.projects_folder ?? null;
	const notices = [...kit.notices];
	const omp = options.omp === undefined ? installedOmp(kit.home) : options.omp ?? undefined;
	const version = omp?.version;
	const projection = project ? projectKit(kit, project) : undefined;
	const staticItems = projection?.items ?? kit.items.filter(item => kit.bundles.some(b => b.path === item.bundle && ["global", "learned", "external", "spheres"].includes(b.kind)));
	const fallback = (reason: string): KitDiscovery => ({
		version: KIT_VERSION, sphere, project, ompVersion: version ?? null, status: "unchecked", notices: [...notices, { message: reason }],
		cells: staticItems.map(item => ({ ...item, state: "unknown", reason })), spheres: projection?.plan.spheres ?? (spec ? [spec.name] : []),
		bundles: projection?.plan.bundles ?? [],
	});
	return { sphere, project, omp, notices, fallback };
}

async function discoverSnapshot(sphere: string | null, options: DiscoveryOptions, kit: KitScan): Promise<KitDiscovery> {
	const check = sphereCheck(sphere, options, kit), job = workerJob(check.project, check.omp, kit);
	if (typeof job === "string") return check.fallback(job);
	let outcome: WorkerOutcome;
	try {
		outcome = { result: await limited(() => runHostedWorker<WorkerResult>(job.omp,
			{ mode: "declarative", agentDir: kit.agentDir, home: kit.home, project: job.project, input: job.input },
			{ env: discoveryEnv(kit.home, kit.agentDir), ms: discoveryLimit(DISCOVERY_WORKER_MS), bytes: MAX_OUTPUT })) };
	} catch (error) { outcome = { error }; }
	return finishCheck(check, job, options, kit, outcome);
}

/** One omp start for many projects: the time for one check and 1.5 s for each other project, at most 20 s. */
function batchLimit(jobs: number) {
	return discoveryLimit(Math.min(20_000, DISCOVERY_WORKER_MS + 1_500 * (jobs - 1)));
}

export interface DiscoveryBatch {
	omp: OmpHost | null;
	/**
	 * Give `discoverKit(sphere, { omp }, kit)` this batch's report for each
	 * sphere. `kit` is a scan that read the same spheres file as the batch's
	 * scan; owners and notices come from `kit`, as for a check of `kit` itself.
	 */
	attach(kit: KitScan): void;
}

/**
 * Check the project of every sphere in one omp start. The child process starts
 * before this returns, so a caller can do slow synchronous work while omp runs.
 */
export function startDiscoveryBatch(kit: KitScan, omp: OmpHost | null): DiscoveryBatch {
	const spheres = kit.policy.present ? kit.policy.spheres : [];
	const jobs = spheres.map(spec => workerJob(spec.projects_folder, omp ?? undefined, kit));
	const run = jobs.filter(job => typeof job !== "string");
	const replies = omp && run.length ? runHostedWorker<(WorkerResult | string | null)[]>(omp,
		{ mode: "declarative-batch", agentDir: kit.agentDir, home: kit.home, jobBytes: MAX_OUTPUT, jobs: run.map(({ project, input }) => ({ project, input })) },
		// The worker holds each job to the limit of one project's check; the rest is room for omp's own lines.
		{ env: discoveryEnv(kit.home, kit.agentDir), ms: batchLimit(run.length), bytes: MAX_OUTPUT * run.length + BATCH_OVERHEAD }) : Promise.resolve([]);
	// A failed batch fails each check; a job that the deadline stopped, or that never started, timed out.
	const outcomes: Promise<WorkerOutcome[]> = replies.then(results => results.map(result => result === null
		? { error: new DiscoveryTimeout("the batch reached its deadline before this project's check finished") }
		: typeof result === "string" ? { error: new Error(`Discovery command failed: ${result}`) } : { result }),
		(error: unknown) => run.map(() => ({ error })));
	return { omp, attach(scan) {
		const cache = snapshotCache(scan), options: DiscoveryOptions = { omp };
		for (const [i, spec] of spheres.entries()) {
			const id = cacheKey(spec.name, options), job = jobs[i];
			if (cache.has(id)) continue;
			cache.set(id, (async () => {
				const check = sphereCheck(spec.name, options, scan);
				if (typeof job === "string") return check.fallback(job);
				return finishCheck(check, job, options, scan, (await outcomes)[run.indexOf(job)]);
			})());
		}
	} };
}

async function finishCheck(check: SphereCheck, { omp, project }: WorkerJob, options: DiscoveryOptions, kit: KitScan, outcome: WorkerOutcome): Promise<KitDiscovery> {
	if ("error" in outcome) return check.fallback(discoveryFailure(omp.version, outcome.error));
	const { result } = outcome, { sphere, notices } = check;
	const limits = { ms: discoveryLimit(DISCOVERY_WORKER_MS), bytes: MAX_OUTPUT };
	if (result.warnings) notices.push({ message: `omp reported ${result.warnings} discovery or policy warning(s)` });
	const attached = new Set(result.bundles);
	const known = new Map<string, KitItem>();
	for (const item of kit.items) {
		const bundle = kit.bundles.find(b => b.path === item.bundle);
		if (bundle && (bundle.kind === "shelf" || bundle.kind === "sphere" && !attached.has(canonicalPath(bundle.path)))) continue;
		known.set(key(item), item);
	}
	for (const row of [...result.candidates, ...result.active]) {
		const id = key(row);
		if (known.has(id)) continue;
		const bundle = sourceBundle(kit, row.path, attached);
		const packageItem = packageProvider.test(row.provider ?? "") || !bundle && row.provider === "omp-plugins";
		known.set(id, { kind: row.kind, name: row.name, path: row.path, bundle: bundle?.path ?? null, description: row.description,
			tokens: row.tokens, disabled: row.disabled, owner: packageItem ? { kind: "package", root: bundle?.path ?? row.path, writable: false, reason: "Installed omp package" } : bundle?.owner });
	}
	const loaded = new Map(result.active.map(row => [key(row), row]));
	const cells = [...known].map(([id, item]) => checkedCell(item, loaded.get(id), result));
	const trusted = [...new Set((options.trust ?? []).map(p => canonicalPath(path.resolve(p))))];
	for (const file of trusted) {
		const cell = cells.find(cell => cell.kind === "extension" && canonicalPath(cell.path) === file);
		if (!cell) { notices.push({ path: file, message: "Trusted file is not a discovered executable provider for this project" }); continue; }
		if (result.disabled.includes(`extension-module:${cell.name}`)) {
			cell.state = "closed"; cell.reason = "Disabled in omp settings"; continue;
		}
		try {
			// No home and no reads beyond omp, this worker and the trusted file.
			const commands = await limited(() => runHostedWorker<WorkerRow[]>(omp, { mode: "provider", file, project }, {
				env: { HOME: "/nonexistent", PATH: "/usr/bin:/bin", LC_ALL: "C", DO_NOT_TRACK: "1", BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0" },
				read: [path.resolve(import.meta.dir, ".."), file], ...limits }));
			cell.reason = "Checked static registration in isolation; session hooks can vary";
			for (const command of commands) if (typeof command.name === "string") cells.push({
				kind: "command", name: command.name.slice(0, 512), path: file, bundle: cell.bundle, state: "unknown",
				description: typeof command.description === "string" ? command.description.slice(0, 1024) : undefined,
				reason: "Provider registered this command in isolation; session hooks can vary",
			});
		} catch (error) {
			cell.reason = error instanceof Error && error.message === NO_SANDBOX ? "No supported provider sandbox on this host"
				: "Provider could not run in isolation or reached its limit";
		}
	}
	const own = options.project && kit.policy.present ? projectOwnLists(kit.policy, canonicalPath(path.resolve(options.project))) : [];
	return { version: KIT_VERSION, sphere, project, ompVersion: omp.version, status: "checked", cells, spheres: result.spheres, bundles: result.bundles, notices,
		...(own.length && { projectLists: own }) };
}
