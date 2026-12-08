import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { canonicalPath, projectFacts } from "../anchors.ts";
import { Usage } from "../cli-args.ts";
import { discoverKit, discoveryFailure } from "./discover.ts";
import { installKitSdk, installedOmpVersion, KIT_SDK_DOWNLOAD_MB, kitSdkState, matchingSdk, updateKitSdkAfterUpgrade, type KitSdkState } from "./discover-sdk.ts";
import { projectKit, scanKit, type KitScan } from "./scan.ts";
import { discoveryEnv, DISCOVERY_TIMEOUT, isolatedCommand } from "./discovery-isolation.ts";
import { summarize, type ProjectKit } from "./engine/plan.ts";
import { previewFiles } from "./preview-files.ts";
import type { WorkerResult } from "./discovery-worker.ts";
import { under } from "./engine/disk.ts";
import { checkRetained, kitWriteCli } from "./engine/cli.ts";
import { ompProfile } from "../move/common";
import { KIT_VERSION, type KitCell, type KitItem } from "./types.ts";

const OUTPUT_LIMIT = 4 * 1024 * 1024;
const ITEM_LIMIT = 3_000;
interface SourceFacts { bytes?: number; mtime?: number }
type CellFacts = Pick<KitCell, "state" | "list" | "reason" | "policyClose" | "loadedAs" | "loadedFrom" | "tokens">;
const ITEM_DIRS: Record<string, true> = { skills: true, rules: true, agents: true, commands: true, "mcp.json": true, "mcp.jsonc": true };

const key = (item: Pick<KitItem, "kind" | "path" | "name">) => JSON.stringify([item.kind, canonicalPath(item.path), item.name]);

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

async function reach(scan: KitScan, sdk?: KitSdkState, since?: string) {
	const { policy, home, bundles, notices } = scan;
	const items: (KitItem & SourceFacts)[] = [];
	const identities = new Map<string, number>();
	const facts = new Map<string, SourceFacts>();
	let capped = false;
	function add(item: KitItem, discovered = false) {
		const id = key(item), old = identities.get(id);
		if (old !== undefined) return old;
		if (items.length >= ITEM_LIMIT) { capped = true; return; }
		const index = items.length;
		identities.set(id, index);
		if (!facts.has(item.path)) facts.set(item.path, sourceFacts(item.path));
		items.push({ ...item, ...facts.get(item.path), ...(discovered && { discovered }) });
		return index;
	}
	for (const item of scan.items) add(item);
	const spheres = policy.present ? policy.spheres : [];
	const bundleInfo = bundles.map(bundleFacts);
	const projects = new Set(spheres.flatMap(({ projects_folder: folder }) => {
		try { return folder && fs.statSync(folder, { throwIfNoEntry: false })?.isDirectory() ? [folder] : []; }
		catch { return []; }
	}));
	const fingerprint = createHash("sha256").update(JSON.stringify([policy.present && policy.raw, [...projects],
		items.map(({ owner: _owner, ...item }) => item), scan.baseline,
		bundleInfo.map(b => [b.path, b.owner?.kind === "consented", b.exists, b.other]),
		notices.filter(n => n.path && n.message.includes("regular expression"))])).digest("hex");
	if (since === fingerprint) return { version: KIT_VERSION, unchanged: true };
	const remoteDependent = policy.present && policy.spheres.some(sphere => sphere.auto_adds.some(rule => rule.kind === "remote"));
	// Consume results in policy order so row IDs and the limit stay stable.
	const columns = [];
	for (let i = 0; i < spheres.length; i += 2) {
		const results = await Promise.all(spheres.slice(i, i + 2).map(sphere => sdk?.status === "ready"
			? discoverKit(sphere.name, {}, scan).catch((error: unknown) => error instanceof Error ? error : new Error(String(error))) : null));
		for (const [offset, result] of results.entries()) {
			const sphere = spheres[i + offset], failure = result instanceof Error ? discoveryFailure(sdk?.installedVersion ?? null, result)
				: result?.status === "unchecked" ? result.notices.at(-1)?.message : undefined;
			const report = result instanceof Error ? null : result;
			const cells: Record<number, CellFacts> = {};
			for (const { state, list, reason, policyClose, loadedAs, loadedFrom, ...item } of report?.cells ?? []) {
				const index = add(item, true);
				if (index !== undefined) cells[index + 1] = { state, list, reason, policyClose, loadedAs, loadedFrom, tokens: item.tokens };
			}
			const checked = report?.status === "checked" && report.ompVersion === sdk?.installedVersion;
			const folder = sphere.projects_folder;
			const needsRemote = !sdk && remoteDependent;
			const estimate = !needsRemote && !checked && folder && projects.has(folder)
				? summarize(scan, [folder], projectKit).projects[0] : undefined;
			if (estimate) for (const cell of estimate.cells) {
				const index = identities.get(key(cell));
				if (index === undefined) continue;
				cells[index + 1] = { state: cell.kind === "extension" ? "unknown" : cell.open ? "open" : "closed", list: cell.list ?? undefined,
					reason: cell.reason === "disabled in file" ? "Off in its source file" : cell.reason === "disabled in settings" ? "Disabled in omp settings"
						: cell.list ? cell.reason : "Reach estimate from the files",
					policyClose: cell.member ? { reason: cell.reason === "restricted" ? "restricted" : "deny", member: cell.member } : undefined,
					tokens: cell.tokens ?? undefined };
			}
			const reason = checked ? undefined : estimate ? "Estimate · " + (failure ?? "omp has not checked reach")
				: needsRemote ? "Check reach to read this project's Git remote"
				: failure ?? (!sdk ? "Varies by project; choose an existing project folder"
				: sdk.status === "ready" ? "The check did not complete for this sphere"
				: sdk.status === "omp_unavailable" ? "Kit cannot read the installed omp version"
				: `Kit does not have the check for omp ${sdk.installedVersion}`);
			columns.push({ name: sphere.name, project: report?.project ?? sphere.projects_folder, checked,
				estimated: !!estimate, remoteDependent, reason, bundles: report?.bundles ?? estimate?.bundles, cells: checked || estimate ? cells : {} });
		}
	}
	if (capped) notices.push({ message: "Kit reached its item limit" });
	if (sdk?.status === "ready" && scan.kitFolder) {
		const checked = columns.filter(col => col.checked);
		if (checked.length) notices.push(...checkRetained(ompProfile(), new Set(checked.flatMap(col => col.bundles ?? []))));
	}
	return { version: KIT_VERSION, home, bundles: bundleInfo, items, notices, fingerprint,
		kitFolder: scan.kitFolder, defaultKitFolder: scan.defaultKitFolder,
		policyFile: scan.policyFile,
		lists: policy.present ? Object.keys(policy.lists) : [],
		sdk: sdk && { ...sdk, downloadMB: KIT_SDK_DOWNLOAD_MB }, columns };
}

function effectiveProjection() {
	let worker: string[] | null | undefined, env: Record<string, string>;
	const snapshots = new WeakMap<KitScan, Map<string, WorkerResult | string>>();
	const temporary = new Set<string>();
	const project: ProjectKit<KitScan> = (scan, folder, plannedDirs) => {
		const result = snapshots.get(scan)?.get(folder);
		if (!result || typeof result === "string") return { ...projectKit(scan, folder, plannedDirs),
			unchecked: result ?? "The isolated omp discovery check did not complete" };
		const bundles = new Set(result.bundles);
		const visible = new Set(scan.bundles.filter(bundle => bundle.kind !== "shelf" && bundle.kind !== "sphere").map(bundle => bundle.path));
		return { plan: { spheres: result.spheres, bundles: result.bundles, sources: { bundles: [], remove: result.removals, settings: [] } },
			items: scan.items.filter(item => !item.bundle || visible.has(item.bundle) || bundles.has(canonicalPath(item.bundle))),
			filters: { disabled: result.disabled, ignoredSkills: result.ignoredSkills, disabledAgents: result.disabledAgents }, discovery: result };
	};
	project.prepare = (scan, folders, files) => {
		if (!folders.length) return;
		if (worker === undefined) {
			const version = installedOmpVersion(scan.home);
			const sdk = version && matchingSdk(scan.home, version);
			const source = path.join(import.meta.dir, "discovery-worker.ts");
			worker = sdk ? isolatedCommand([process.execPath, "--no-env-file", source, "declarative", sdk, scan.agentDir, scan.home]) : null;
			env = discoveryEnv(scan.home, scan.agentDir);
			if (process.env.PI_CONFIG_FILES) env.PI_CONFIG_FILES = process.env.PI_CONFIG_FILES;
		}
		const map = new Map<string, WorkerResult | string>();
		snapshots.set(scan, map);
		if (!worker) {
			for (const folder of folders) map.set(folder, "The matching omp SDK or read-only sandbox is unavailable");
			return;
		}
		const mirror = files && previewFiles(scan, files);
		if (typeof mirror === "string") {
			for (const folder of folders) map.set(folder, mirror);
			return;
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
				[".agents", ".agent", ".omp", ".claude", ".cursor", ".codex"].includes(path.basename(original)) && under(folder, path.dirname(original)))) {
				map.set(folder, "The planned change touches a native project source");
				return [];
			}
			return [{ folder, input: JSON.stringify({ policy, remotes: remote ? projectFacts(folder).remotes : [], aliases: mirror?.aliases, plannedDirs, adopting }) }];
		});
		if (!jobs.length) return;
		const timeout = 24_000, started = performance.now();
		const run = Bun.spawnSync([process.execPath, "--no-env-file", path.join(import.meta.dir, "preview-runner.ts")], {
			env, stdin: Buffer.from(JSON.stringify({ worker, jobs })), stdout: "pipe", stderr: "ignore", timeout, killSignal: "SIGKILL", maxBuffer: 16 * 1024 * 1024,
		});
		// Keep the child's own reason when it gives one; never report a missing result as checked.
		if (!run.success) {
			const failure = run.signalCode === "SIGKILL" && performance.now() - started >= timeout
				? `${DISCOVERY_TIMEOUT}: the preview runner did not finish`
				: `The isolated omp discovery runner failed (${run.signalCode ?? run.exitCode})`;
			for (const { folder } of jobs) map.set(folder, failure);
			return;
		}
		try {
			const results = JSON.parse(run.stdout.toString()) as (WorkerResult | string | null)[];
			for (const [i, result] of results.entries()) if (result) map.set(jobs[i].folder, result);
				else map.set(jobs[i].folder, "The isolated omp discovery check did not report a result");
		} catch {
			for (const { folder } of jobs) map.set(folder, "The isolated omp discovery check did not report a result");
		}
	};
	return { project, cleanup: () => { for (const root of temporary) fs.rmSync(root, { recursive: true, force: true }); } };
}

export async function kitReadCli(args: string[]): Promise<number> {
	const [op, ...options] = args;
	if (["--version", "--help", "plan", "apply", "undo", "recover", "done", "consent", "rule-support", "fields", "regex", "init"].includes(op)) {
		const { project, cleanup } = effectiveProjection();
		try { return kitWriteCli(args, scanKit, project); } finally { cleanup(); }
	}
	if (op === "install-sdk") {
		if (!options.length) return installKitSdk() ? 0 : 1;
		if (options.length === 1 && options[0] === "--after-upgrade") return updateKitSdkAfterUpgrade() ? 0 : 1;
		if (options.length === 2 && options[0] === "--omp-version" && options[1]) return installKitSdk(undefined, options[1]) ? 0 : 1;
		throw new Usage("Use kit install-sdk [--after-upgrade | --omp-version VERSION]");
	}
	if (!options.includes("--json")) throw new Usage("Kit scan and discover require --json");
	const flags = options.filter(option => option !== "--json");
	let result: unknown;
	if (op === "scan") {
		if (flags[0] === "--refresh") {
			if (flags.length > 2 || flags[1] && !/^[a-f0-9]{64}$/.test(flags[1])) throw new Usage("Use kit scan --refresh [fingerprint] --json");
			result = await reach(scanKit({ chezmoi: false }), undefined, flags[1]);
		} else {
			if (flags.length > 1 || flags.length === 1 && flags[0] !== "--reach") throw new Usage("Use kit scan [--reach | --refresh] --json");
			const scan = scanKit(), sdk = kitSdkState(scan.home);
			const { policy, home: _home, baseline: _baseline, ...base } = scan;
			result = flags.length ? await reach(scan, sdk) : { ...base, sdk,
				policy: policy.present ? { present: true, owner: policy.owner,
					spheres: policy.spheres.map(({ settings: _settings, ...sphere }) => sphere), lists: policy.lists, placements: policy.placements } : policy };
		}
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
		result = await discoverKit(sphere, { project, trust });
	} else throw new Usage("Kit scan|discover|install-sdk|plan|apply|undo|recover|consent|rule-support");
	const text = JSON.stringify(result);
	if (Buffer.byteLength(text) > OUTPUT_LIMIT) throw new Error("Kit output exceeds the limit");
	console.log(text);
	return 0;
}

if (import.meta.main) {
	try { process.exit(await kitReadCli(process.argv.slice(2))); }
	catch (error) { console.error(error instanceof Error ? error.message : String(error)); process.exit(1); }
}
