import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, projectFacts } from "../anchors.ts";
import { skillMatches, startupRemovalApplies } from "../plan.ts";
import { installedOmpVersion, kitSdkUnavailableReason, matchingSdk } from "./discover-sdk.ts";
import { boundedOutput, discoveryEnv, discoveryLimit, DISCOVERY_TIMEOUT, isolatedCommand } from "./discovery-isolation.ts";
import type { WorkerResult, WorkerRow } from "./discovery-worker.ts";
import { projectKit, scanKit, sourceBundle, type KitScan } from "./scan.ts";
import { KIT_VERSION, type KitCell, type KitItem, type KitNotice } from "./types.ts";
import { UNAVAILABLE_REASON } from "./devbox-unavailable";

const WORKER = path.join(import.meta.dir, "discovery-worker.ts");
const MAX_OUTPUT = 2 * 1024 * 1024;
const packageProvider = /^(?:agent-plugins|claude-plugins|skillshare)$/;
const key = (item: Pick<KitItem, "kind" | "path" | "name">) => `${item.kind}\0${canonicalPath(item.path)}\0${["mcp", "command"].includes(item.kind) ? item.name : ""}`;

export interface DiscoveryOptions {
	project?: string;
	trust?: readonly string[];
	sdkDir?: string;
}

export interface KitDiscovery {
	version: number;
	sphere: string;
	project: string | null;
	ompVersion: string | null;
	status: "checked" | "unchecked";
	cells: KitCell[];
	spheres: string[];
	bundles: string[];
	notices: KitNotice[];
}

export const DISCOVERY_WORKER_MS = 6_000;
let workers = 0;
const waiting: Array<() => void> = [];
async function runWorker<T>(cmd: string[], cwd: string, env: Record<string, string>, input?: string): Promise<T> {
	if (workers >= 2) {
		const { promise, resolve } = Promise.withResolvers<void>();
		waiting.push(resolve);
		await promise;
	} else workers++;
	try { return JSON.parse(await boundedOutput(cmd, { cwd, env, ms: discoveryLimit(DISCOVERY_WORKER_MS), bytes: MAX_OUTPUT, input })) as T; }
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
	const other = result.active.find(candidate => candidate.kind === item.kind && candidate.name === item.name);
	return { ...item, state: "closed", reason: other ? `Shadowed by ${other.path}` : "Not loaded by omp for this project" };
}

/** Keep the child's own reason (a missing signal or a failed command) for the Kit page. Never retry here. */
export function discoveryFailure(version: string | null, error: unknown): string {
	const detail = error instanceof Error ? error.message : "";
	const omp = version ? `omp ${version}` : "omp";
	if (detail.startsWith(DISCOVERY_TIMEOUT)) return `Not checked with ${omp}: ${detail}`;
	if (detail.startsWith("Discovery command failed")) return `Not checked with ${omp}: ${detail}`;
	return `Not checked with ${omp}: discovery worker failed or reached its limit`;
}

/** Cache only within an immutable static snapshot. A new scan always reads new disk facts. */
const snapshotResults = new WeakMap<KitScan, Map<string, Promise<KitDiscovery>>>();
export function discoverKit(sphere: string, options: DiscoveryOptions = {}, kit = scanKit()): Promise<KitDiscovery> {
	let cache = snapshotResults.get(kit);
	if (!cache) snapshotResults.set(kit, cache = new Map());
	const cacheKey = JSON.stringify([sphere, options.project, options.trust, options.sdkDir]);
	let result = cache.get(cacheKey);
	if (!result) {
		result = discoverSnapshot(sphere, options, kit);
		cache.set(cacheKey, result);
	}
	return result;
}

async function discoverSnapshot(sphere: string, options: DiscoveryOptions, kit: KitScan): Promise<KitDiscovery> {
	const spec = kit.policy.present && kit.policy.spheres.find(s => s.name === sphere);
	if (!spec) throw new Error(`Unknown sphere: ${sphere}`);
	const project = options.project ? path.resolve(options.project) : spec.projects_folder;
	const notices = [...kit.notices];
	const version = installedOmpVersion(kit.home);
	const sdk = version && matchingSdk(kit.home, version, options.sdkDir);
	const projection = project ? projectKit(kit, project) : undefined;
	const staticItems = projection?.items ?? kit.items.filter(item => kit.bundles.some(b => b.path === item.bundle && ["global", "learned", "external"].includes(b.kind)));
	const fallback = (reason: string): KitDiscovery => ({
		version: KIT_VERSION, sphere, project, ompVersion: version ?? null, status: "unchecked", notices: [...notices, { message: reason }],
		cells: staticItems.map(item => ({ ...item, state: "unknown", reason })), spheres: projection?.plan.spheres ?? [sphere], bundles: projection?.plan.bundles ?? [],
	});
	if (!project || !fs.existsSync(project)) return fallback("Varies by project; choose an existing project folder");
	if (!version || !sdk) return fallback(version ? `Not checked with omp ${version}: ${kitSdkUnavailableReason(kit.home, version)}` : "Not checked with omp: cannot read the installed version");
	const command = isolatedCommand([process.execPath, "--no-env-file", WORKER, "declarative", sdk, kit.agentDir, kit.home]);
	if (!command) return fallback(`Not checked with omp ${version}: no read-only discovery sandbox on this host`);
	const env = discoveryEnv(kit.home, kit.agentDir);
	const policy = kit.policy.present ? kit.policy.raw : null;
	const remotes = kit.policy.present && kit.policy.spheres.some(s => s.auto_adds.some(a => a.kind === "remote"))
		? projectFacts(project).remotes : [];
	let result: WorkerResult;
	try { result = await runWorker<WorkerResult>(command, project, env, JSON.stringify({ policy, remotes })); }
	catch (error) { return fallback(discoveryFailure(version, error)); }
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
		const bundle = sourceBundle(kit.bundles, row.path);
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
		const provider = [process.execPath, "--no-env-file", WORKER, "provider", sdk, "/nonexistent", file, project];
		const isolated = isolatedCommand(provider, [process.execPath, path.resolve(import.meta.dir, ".."), sdk, file]);
		if (!isolated) { cell.reason = "No supported provider sandbox on this host"; continue; }
		try {
			const commands = await runWorker<WorkerRow[]>(isolated, sdk, { HOME: "/nonexistent", PATH: "/usr/bin:/bin", LC_ALL: "C", DO_NOT_TRACK: "1", BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0" });
			cell.reason = "Checked static registration in isolation; session hooks can vary";
			for (const command of commands) if (typeof command.name === "string") cells.push({
				kind: "command", name: command.name.slice(0, 512), path: file, bundle: cell.bundle, state: "unknown",
				description: typeof command.description === "string" ? command.description.slice(0, 1024) : undefined,
				reason: "Provider registered this command in isolation; session hooks can vary",
			});
		} catch { cell.reason = "Provider could not run in isolation or reached its limit"; }
	}
	return { version: KIT_VERSION, sphere, project, ompVersion: version, status: "checked", cells, spheres: result.spheres, bundles: result.bundles, notices };
}
