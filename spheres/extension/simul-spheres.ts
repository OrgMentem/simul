// Apply sphere bundles, settings and policy to an omp session.
// simul-spheres policy capability: rule-lists-v1
// simul-spheres policy capability: project-deny-v1
//
// Install: a symbolic link in the agent folder's extensions/ to this file. omp follows only relative
// imports from an extension file when it rewrites `@oh-my-pi/*` imports, and it starts from the realpath,
// so the link keeps `../src/index.ts` inside the rewritten graph.
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { isMainThread, threadId } from "node:worker_threads";
import type { ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";
import { parseArgs } from "@oh-my-pi/pi-coding-agent/cli/args";
import { resolveCliArgv } from "@oh-my-pi/pi-coding-agent/cli-commands";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { injectOmpExtensionCliRoots } from "@oh-my-pi/pi-coding-agent/discovery/omp-extension-roots";
import { discoverExtensionPaths, importExtensionModule } from "@oh-my-pi/pi-coding-agent/extensibility/extensions/loader";
import { getAgentDir, getWorktreesDir } from "@oh-my-pi/pi-utils";
import {
	adopt, bundleModules, canonicalPath, canonicalSpheresFile, correct, type Entry, recount, register, unregister, files, isUnder, moduleName, type ModelRef,
	noModelPolicy, Overrides, planPolicy, planStartup, policyOverrides, reset, run, snapshot, spawn, start as startTree, startState,
	join, taskCopyRelative, tooLarge, touch, TREE, type Plan, type SettingHandle, type SettingView, type Tree, touchDeadline, SET_MODEL_MS, SPAWN_MS,
	watchRefresh, whyReport, whyText, type Write, type PolicyState, type PolicyBridge, type DegradedReason, type UnavailableReason,
	POLICY_BRIDGE, policyState, hasSkippedDeny, itemDecision, modelAllowed, restartItems, projectFacts, type FactsCache, ReplaceError, type RestartItem,
	type SpheresFile, spheresFileFrom, SPHERES_SKILLS,
} from "../src/index.ts";
import { modelName, roleResolver } from "./roles.ts";
import { readWorkerStartup, removeWorkerStartup, writeWorkerStartup, type WorkerStartup, type WorkerTools } from "./worker-startup.ts";
import type { ItemDecision } from "../src/plan.ts";
import { readActivePolicy } from "../src/kit/deny-policy.ts";
import { configuredPackages, projectBundleAccess, scopedSourceSkills } from "../src/source-generation.ts";

const STATE = Symbol.for("simul-spheres.startup");

interface StartupState {
	status: "pending" | "applied" | "failed" | "no spheres file";
	/** The start folder of the main session. */
	start: string;
	plan: Plan | null;
	/** The attach writes in force, each with the value before it (dev/spheres/design-history.md "See the policy" §2). */
	attach: Write[];
	/** Bundle modules the first call imported; a normal child binds the same. */
	modules: string[];
	policyState: PolicyState;
	warnings: string[];
	/** An ACP session of this process holds a deny that no settings write reaches. */
	acpSkipped?: boolean;
	/** Later ACP sessions in the same folder miss the same project bundles. */
	acpProjectBundlesSkipped?: boolean;
}

type Role = "main" | "child" | "isolated-child" | "worker";

const HOME = os.homedir();

function trace(record: Record<string, unknown>): void {
	const file = process.env.SIMUL_SPHERES_TRACE;
	if (!file) return;
	const line = `${JSON.stringify({ pid: process.pid, thread: threadId, at: Date.now(), ...record })}\n`;
	try {
		fs.appendFileSync(file, line);
	} catch (error) {
		// A missing trace folder must not roll back settings or interrupt a session.
		console.warn(`simul-spheres: cannot append to ${file}: ${(error as Error).message}`);
	}
}

function gitTop(dir: string): string | null {
	const run = Bun.spawnSync(["git", "-C", dir, "rev-parse", "--show-toplevel"], { stdout: "pipe", stderr: "ignore" });
	return run.exitCode === 0 ? run.stdout.toString().trim() : null;
}

/**
 * The start folder of a session. A task copy (taskCopyRelative) holds no source path: omp makes it
 * from the repo root of the settings cwd (task/isolation-runner.ts), so map it there.
 */
function startFolder(cwd: string, settingsCwd: string): { start: string; isolated: boolean } {
	const c = canonicalPath(path.resolve(cwd));
	const worktrees = canonicalPath(path.resolve(getWorktreesDir()));
	const rel = taskCopyRelative(c, worktrees);
	if (rel === null) return { start: c, isolated: false };
	// A task's settings cwd is its parent's folder. In the same copy, the user started omp in a copy that
	// omp kept: that session and its normal subagents are no isolated task.
	const s = canonicalPath(path.resolve(settingsCwd));
	const settingsRel = taskCopyRelative(s, worktrees);
	const copyRoot = (p: string, below: string) => (below ? p.slice(0, -below.length - 1) : p);
	if (settingsRel !== null && copyRoot(s, settingsRel) === copyRoot(c, rel)) return { start: c, isolated: false };
	const root = gitTop(settingsCwd) ?? settingsCwd;
	return { start: canonicalPath(path.join(root, rel)), isolated: true };
}

/** `omp --mode acp` or `omp acp`: one process serves sessions of many folders. */
function acpHost(): boolean {
	const routed = resolveCliArgv(process.argv.slice(2));
	if ("error" in routed) return false;
	const [command, ...args] = routed.argv;
	// `omp acp --terminal-auth` is the sign-in terminal UI, not a host.
	if (args.includes("--terminal-auth")) return false;
	return command === "acp" || (command === "launch" && parseArgs(args).mode === "acp");
}

/** The items that a plan closes through settings at startup only; tool, model and provider checks run at each call. */
function settingDenies(file: SpheresFile, { allow, deny }: Pick<Plan, "allow" | "deny">): string[] {
	if (!file.present) return [];
	return Object.entries(file.lists).flatMap(([name, list]) => deny.includes(name) || (list.restricted && !allow.includes(name))
		? list.items.filter(item => /^(skill|rule|agent|mcp|extension):/.test(item)) : []);
}

/**
 * omp clones an ACP session's settings before it binds extensions, so some of the plan never reaches that
 * session. Say what stays open in it, once: ACP mode drops `ctx.ui.notify`, and shows a displayed message.
 */
function acpNotice(pi: ExtensionAPI, open: readonly string[], unloaded: boolean, projectBundlesSkipped: boolean): void {
	const parts = [
		...(open.length ? [`these stay open: ${[...new Set(open)].join(", ")}`] : []),
		...(unloaded ? ["skills, rules, agents and commands of this folder's sphere bundles, and its sphere settings, do not load"] : []),
		...(projectBundlesSkipped ? ["project-only bundles from “Use in project” do not load"] : []),
	];
	if (!parts.length) return;
	const policy = open.length || unloaded ? " Tool denies and the check of the selected model stay on. Retry chains and model roles can still use a denied model." : "";
	const advice = projectBundlesSkipped ? " Start omp without ACP to use project-only bundles." : "";
	let told = false;
	pi.on("before_agent_start", (_event, ctx) => {
		if (told || ctx.agent.kind !== "main") return undefined;
		told = true;
		return { message: { customType: "simul-spheres", content: `simul-spheres: in this ACP session ${parts.join("; ")}.${policy}${advice}`, display: true } };
	});
}

function isDir(p: string): boolean {
	try {
		return fs.statSync(p).isDirectory();
	} catch {
		return false;
	}
}

/** Remember the contents of an array or a map (and of the arrays in it); the result puts them back in place. */
function keep(value: unknown): () => void {
	if (Array.isArray(value)) {
		const items = [...value];
		return () => void value.splice(0, value.length, ...items);
	}
	if (!(value instanceof Map)) return () => {};
	const entries = [...value].map(([key, item]) => ({ key, item, restore: keep(item) }));
	return () => {
		value.clear();
		for (const { key, item, restore } of entries) {
			restore();
			value.set(key, item);
		}
	};
}

/**
 * Remember what this extension has registered; the result drops every later registration. Bundle modules share
 * this extension's API object, and omp drops registrations only when the whole extension fails. That would also
 * drop `/why` and the policy bridge. The modules still register directly, so order, validation and `getFlag`
 * work as in omp. ConcreteExtensionAPI (loader.ts) keeps the runtime under `binding` in omp 19.8.15 and
 * directly on the API in older versions. Effects outside these fields, such as timers and event bus listeners, stay.
 */
function registrations(pi: ExtensionAPI): () => void {
	type Runtime = { flagValues?: unknown; pendingProviderRegistrations?: unknown };
	const { extension = {}, binding, runtime: legacy } = pi as unknown as {
		extension?: Record<string, unknown>;
		binding?: { runtime?: Runtime };
		runtime?: Runtime;
	};
	const runtime = binding?.runtime ?? legacy;
	const fields = { ...extension };
	const restores = [...Object.values(fields), runtime?.flagValues, runtime?.pendingProviderRegistrations].map(keep);
	return () => {
		for (const key of Object.keys(extension)) if (!Object.hasOwn(fields, key)) delete extension[key];
		Object.assign(extension, fields);
		for (const restore of restores) restore();
	};
}

async function bind(pi: ExtensionAPI, modules: string[], cwd: string, missing: (error: string) => boolean): Promise<string[]> {
	let kept: string[] | undefined;
	for (let i = 0; i < modules.length; i++) {
		const file = modules[i];
		const rollback = registrations(pi);
		// omp's own module loader: it rewrites `@oh-my-pi/*` imports in the module graph as for any extension.
		try {
			const prepared = await importExtensionModule(file, cwd);
			if (!prepared.factory) throw new Error(prepared.error);
			await prepared.factory(pi);
			kept?.push(file);
		} catch (error) {
			rollback();
			const message = `simul-spheres: bundle module ${file}: ${error}`;
			if (!missing(message)) throw new Error(message, { cause: error });
			// Do not publish a failed module to children. Keep the parent's list intact.
			kept ??= modules.slice(0, i);
		}
	}
	return kept ?? modules;
}

export default async function simulSpheres(pi: ExtensionAPI): Promise<void> {
	// Registrations come first, before any write. The renderer keeps the extension out of the
	// startup deferral on every launch (startup-deferral.ts canBindAfterStartup); no entry of this
	// type is written, so it never draws.
	pi.registerMessageRenderer("simul-spheres", () => undefined);

	const g = globalThis as Record<symbol, StartupState | undefined>;
	const gt = globalThis as Record<symbol, Tree | undefined>;
	const settings = pi.pi.settings;
	// The session cwd is a private field of omp's ExtensionAPI (loader.ts ConcreteExtensionAPI); no public getter at factory time.
	const apiCwd: unknown = "cwd" in pi ? pi.cwd : undefined;
	const cwd = typeof apiCwd === "string" ? apiCwd : process.cwd();
	const settingsCwd = settings.getCwd();
	const { start, isolated } = startFolder(cwd, settingsCwd);
	const prior = g[STATE];
	const role: Role = !isMainThread ? "worker" : !prior ? "main" : isolated ? "isolated-child" : "child";
	// omp's Setting class, narrowed to the members startup reads (config/registry.ts).
	const handle = (id: string) => lookup(id) as unknown as (SettingHandle & { type: string; definition: object; get(s: unknown): unknown; assertWritable(v: unknown): void }) | undefined;

	/**
	 * Path-scoped entries (`{ path, providers }` objects) of a list in the runtime, project and global
	 * layers. The effective value resolves them for the settings cwd only; an override must keep them,
	 * so that a later cwd change still finds them. A `--config` overlay layer has no public reader.
	 */
	const scopedEntries = (segments: readonly string[]): unknown[] => {
		const layers = [settings.overlayLayers().overrides, settings.getProjectSettings(), settings.getGlobalSettings()];
		return layers.flatMap(layer => {
			let cur: unknown = layer;
			for (const seg of segments) cur = cur && typeof cur === "object" ? (cur as Record<string, unknown>)[seg] : undefined;
			return Array.isArray(cur) ? cur.filter(x => x !== null && typeof x === "object") : [];
		});
	};

	/** Effective value and kind of a setting (lookup(id).get), with the path-scoped entries it must keep. */
	const read = (id: string): SettingView | undefined => {
		const h = handle(id);
		if (!h) return undefined;
		const kind = h.type === "array" ? "array" : h.type === "record" ? "record" : "other";
		// Only a pathScoped list (model-settings.ts disabledProviders) holds entries the effective value hides.
		const pathScoped = Boolean((h.definition as { pathScoped?: unknown }).pathScoped);
		return { kind, value: h.get(settings), keep: pathScoped ? scopedEntries(h.segments) : [] };
	};

	const facts: FactsCache = new Map();
	const generations = new Map<string, string | null>();
	/** `hosted`: the bundles that the first ACP session already gives to this one. */
	const plan = (acp = false, hosted: readonly string[] = []) => {
		const { policy, warnings } = readActivePolicy(files().spheresFile, HOME, getAgentDir, handle("disabledExtensions")?.type === "array");
		const spheresFile = canonicalSpheresFile(policy);
		if (!spheresFile.present) return { plan: null, spheresFile, remotes: false, projectBundlesSkipped: false };
		const remotes = spheresFile.spheres.some(s => s.auto_adds.some(a => a.kind === "remote"));
		const pathKey = (p: string) => canonicalPath(path.resolve(settingsCwd, p.startsWith("~/") || p === "~" ? HOME + p.slice(1) : p));
		const project = projectFacts(start, facts, remotes);
		// ACP shares settings, bound modules and CLI roots across projects. Omit project roots before
		// planning any of them, but keep project denies and roots supplied independently by a sphere.
		let startup = spheresFile;
		if (acp) for (const folder in spheresFile.projects) {
			const entry = spheresFile.projects[folder];
			if (!entry.bundles) continue;
			if (startup === spheresFile) startup = { ...spheresFile, projects: { ...spheresFile.projects } };
			startup.projects[folder] = { deny: entry.deny };
		}
		const p = planStartup({
			spheresFile: startup,
			anchors: project.anchors,
			project,
			home: HOME,
			envSpheres: process.env.SIMUL_SPHERES,
			read,
			refuse: (id, value) => {
				try {
					handle(id)!.assertWritable(value);
					return null;
				} catch (e) {
					return e instanceof Error ? e.message : String(e);
				}
			},
			isDir,
			pathKey,
			projectBundleAllowed: projectBundleAccess(HOME, getAgentDir, () => configuredPackages(read("extensions")?.value, HOME)),
			sourceSkills(bundle, spheres) {
				if (generations.has(bundle)) return generations.get(bundle);
				const skills = scopedSourceSkills(bundle, spheresFile, spheres, true);
				if (skills !== undefined) generations.set(bundle, skills);
				return skills;
			},
			ownSkills: SPHERES_SKILLS,
		});
		p.warnings.push(...warnings);
		const projectBundlesSkipped = acp && p.start.projectEntries.some(folder =>
			project.anchors.some(anchor => isUnder(anchor, folder))
			&& spheresFile.projects[folder].bundles?.some(bundle => {
				const root = pathKey(bundle);
				return !p.bundles.includes(root) && !hosted.includes(root);
			}));
		return { plan: p, spheresFile, remotes, projectBundlesSkipped };
	};

	/**
	 * Modules of the plan's bundles that omp's discovery did not load. Discovery read `extensions` before
	 * the writes: a listed folder gave its modules (bundleModules), a listed file itself. Compared by realpath,
	 * each module once (omp dedupes the same way, loader.ts discoverExtensionPaths).
	 */
	const newModules = (p: Plan, configured: unknown): string[] => {
		const resolve = (x: string) => canonicalPath(path.resolve(settingsCwd, x.startsWith("~/") ? HOME + x.slice(1) : x));
		const seen = new Set<string>();
		for (const entry of Array.isArray(configured) ? configured : []) {
			if (typeof entry !== "string") continue;
			const p2 = resolve(entry);
			for (const m of isDir(p2) ? bundleModules(p2) : [p2]) seen.add(canonicalPath(m));
		}
		const disabledWrite = p.writes.find(w => w.id === "disabledExtensions")?.value;
		const disabled = new Set(Array.isArray(disabledWrite) ? disabledWrite : ((handle("disabledExtensions")?.get(settings) as string[] | undefined) ?? []));
		const out: string[] = [];
		for (const m of p.sources.bundles.flatMap(bundle => bundleModules(bundle.loadPath ?? bundle.path))) {
			const real = canonicalPath(m);
			if (seen.has(real) || disabled.has(`extension-module:${moduleName(m)}`)) continue;
			seen.add(real);
			out.push(real);
		}
		return out;
	};

	// The touch handlers (dev/spheres/design-history.md "The touch rule at run time"), registered before any write: a throw here
	// ends the factory before the first allowance. A worker and an isolated child register none (brief 3B2).
	// A later session of the process, or a subagent, that starts in another folder than the tree joins it.
	let skipped = false;
	if (role === "child") registerTouch(pi, () => gt[TREE], undefined, async tree => {
		const current = g[STATE];
		if (!current || start === current.start) return;
		await join(tree, start);
		if (skipped || prior!.acpSkipped) {
			current.acpSkipped = true;
			tree.onPolicy?.(undefined, "deny_skipped");
		}
	});
	// An isolated task starts no touches, but its subagents must not get a model the tree denies.
	if (role === "isolated-child") registerSpawnCheck(pi, () => gt[TREE]);
	// `/why` (dev/spheres/design-history.md "See the policy" §4): the main call registers it before any write, also with no spheres file, so
	// the text `/why` never becomes a prompt to a model.
	if (role === "main") registerWhy(pi, () => g[STATE], () => gt[TREE]);

	if (role !== "main") {
		// A child writes no setting: the root's overrides already reach it, and a later narrowing
		// (brief 3) must not be put back.
		// A worker can start after its parent but before the move finishes.
		// Only consult the fence on failure; keep its inherited denies in force.
		const missing = (message: string) => {
			const { policy } = readActivePolicy(files().spheresFile, HOME, getAgentDir, handle("disabledExtensions")?.type === "array");
			if (!policy.present || !policy.movingKit) return false;
			const warning = `Folder move ${policy.movingKit.id}: ${message}`;
			pi.logger.warn(warning);
			trace({ role, cwd, start, warning });
			return true;
		};
		if (role === "worker") {
			if (isolated) {
				const fixed = plan();
				registerFixedTools(pi, fixed);
				trace({ role, cwd, start, status: fixed.plan ? "applied" : fixed.spheresFile.present ? "failed" : fixed.spheresFile.reason, wrote: [], bound: [] });
				return;
			}
			const cache: Parameters<typeof readWorkerStartup>[0] = {};
			let snapshot = readWorkerStartup(cache);
			const status = snapshot?.status ?? process.env.SIMUL_SPHERES_STARTUP ?? "unknown";
			let tools = snapshot?.tools;
			let modules = snapshot?.modules ?? [];
			if (!snapshot && status === "applied") try {
				modules = JSON.parse(process.env.SIMUL_SPHERES_MODULES ?? "[]");
			} catch { /* No modules to bind. */ }
			modules = await bind(pi, modules, cwd, missing);
			if (status !== "failed" && status !== "no spheres file") {
				const toolFile = () => tools && spheresFileFrom({ version: 2, spheres: [], lists: tools.lists }, HOME);
				let file = toolFile();
				registerToolChecks(pi, id => tools && file
					? itemDecision(file, tools.allow, tools.deny, { kind: "tool", id })
					: { open: false, reason: "deny", list: null }, () => {
						const current = readWorkerStartup(cache);
						if (current === snapshot) return;
						snapshot = current;
						tools = current?.tools;
						file = toolFile();
						return true;
					});
			}
			trace({ role, cwd, start, status, wrote: [], bound: modules });
			return;
		}
		const modules = await bind(pi, prior!.status === "applied" && role === "child" ? prior!.modules : [], cwd, missing);
		// A later session of the process (an ACP host opens several), or a subagent, in another folder.
		if (role === "child" && start === prior!.start && prior!.acpProjectBundlesSkipped) acpNotice(pi, [], false, true);
		if (role === "child" && start !== prior!.start) {
			const other = acpHost() ? plan(true, prior!.status === "applied" ? prior!.plan?.bundles : undefined) : null;
			if (other?.plan && prior!.plan) {
				const first = prior!.plan;
				const reached = new Set(settingDenies(other.spheresFile, first));
				const open = settingDenies(other.spheresFile, other.plan).filter(item => !reached.has(item));
				const bundles = new Set(first.bundles);
				const settings = new Set(first.sources.settings.map(s => JSON.stringify([s.id, s.value])));
				acpNotice(pi, open, other.plan.bundles.some(b => !bundles.has(b))
					|| other.plan.sources.settings.some(s => !settings.has(JSON.stringify([s.id, s.value]))), other.projectBundlesSkipped);
				if (open.length) skipped = prior!.acpSkipped = true;
			}
		}
		const fixed = role === "isolated-child" ? plan() : null;
		if (fixed) registerFixedTools(pi, fixed);
		trace({ role, cwd, start, status: prior!.status, wrote: [], bound: modules, ...(fixed?.plan ? { spheres: fixed.plan.start.spheres } : {}) });
		return;
	}

	const state: StartupState = { status: "pending", start, plan: null, attach: [], modules: [], policyState: { state: "not_configured" }, warnings: [] };
	type StartJob = Parameters<PolicyBridge["afterRoles"]>[0];
	let pendingStartJobs: StartJob[] | undefined = [];
	const runStartJob = async (job: StartJob) => {
		try { await job(); }
		catch (error) { pi.logger.warn(`simul-spheres: afterRoles job failed: ${String(error)}`); }
	};
	const afterRoles: PolicyBridge["afterRoles"] = job => {
		if (g[STATE] !== state) return;
		if (!pendingStartJobs) return runStartJob(job);
		pendingStartJobs.push(job);
	};
	let afterPolicyStart: ((ctx: ExtensionContext) => void) | undefined;
	registerTouch(pi, () => g[STATE] === state ? gt[TREE] : undefined, async ctx => {
		if (g[STATE] !== state) return;
		try { afterPolicyStart?.(ctx); }
		finally {
			if (pendingStartJobs) {
				for (const job of pendingStartJobs) await runStartJob(job);
				pendingStartJobs = undefined;
			}
		}
	});
	g[STATE] = state;
	const bridges = globalThis as Record<symbol, PolicyBridge | undefined>;
	const binding = crypto.randomUUID();
	let published: Tree["state"] | undefined;
	let restart: RestartItem[] = [];
	const clearSnapshot = () => {
		try { removeWorkerStartup(); }
		catch (error) { pi.logger.warn(`simul-spheres: cannot remove worker startup snapshot: ${String(error)}`); }
	};
	const publishSnapshot = (snapshot: WorkerStartup) => {
		try { writeWorkerStartup(snapshot); }
		catch (error) {
			clearSnapshot();
			pi.logger.warn(`simul-spheres: cannot publish worker startup snapshot: ${String(error)}`);
		}
	};
	process.once("exit", clearSnapshot);
	const publish = (tree?: Tree) => {
		// A bundle can report a warning during bind. The final module list and worker snapshot do not exist yet.
		if (g[STATE] !== state || state.status === "pending") return;
		const rule = tree?.rule;
		const live = state.policyState.state !== "unavailable";
		const file = tree?.classContext.spheresFile;
		if (state.status === "applied" && tree && published !== tree.state && file?.present) {
			const { allow, deny } = tree.state;
			const lists = Object.fromEntries(Object.entries(file.lists).flatMap(([name, list]) => {
				if (!list.restricted && !deny.includes(name)) return [];
				const items = list.items.filter(item => item.startsWith("tool:"));
				return items.length ? [[name, { restricted: list.restricted, items }]] : [];
			}));
			const tools: WorkerTools = { allow: [...allow], deny: [...deny], lists };
			publishSnapshot({ status: "applied", modules: state.modules, tools });
		} else if (state.status === "failed" || state.status === "no spheres file") {
			publishSnapshot({ status: state.status });
		}
		published = tree?.state;
		bridges[POLICY_BRIDGE] = {
			version: 1, binding, cwd, ...state.policyState, afterRoles,
			...(state.policyState.reason === "needs_restart" && restart.length ? { restart } : {}),
			modelAllowed: (plain, routed) => !rule || !live || modelAllowed({ plain, routed: routed ?? plain }, rule),
		};
	};
	// Two sets (dev/spheres/design-history.md "The touch rule" §4): the attach set, and the policy set that a touch replaces.
	let attach: Overrides | null = null;
	let policy: Overrides | null = null;
	const written = () => [...(attach?.written ?? []), ...(policy?.written ?? [])];
	const undo = () => {
		try { policy?.undo(); } finally { attach?.undo(); }
	};
	// Set before the bundle modules bind: a failed start keeps none of their registrations.
	let unbind: (() => void) | undefined;
	// Set once the tree exists: re-checks the restart items before each prompt, after a skill loaded mid-session.
	let refreshPolicy: (() => void) | undefined;
	const priorStartup = process.env.SIMUL_SPHERES_STARTUP;
	const priorModules = process.env.SIMUL_SPHERES_MODULES;
	pi.on("before_agent_start", (_event, ctx) => {
		if (ctx.agent.kind === "main" && g[STATE] === state && state.status === "applied") refreshPolicy?.();
	});
	pi.on("session_shutdown", (_event, ctx) => {
		if (ctx.agent.kind !== "main" || g[STATE] !== state) return;
		if (pendingStartJobs) pendingStartJobs.length = 0;
		pendingStartJobs = undefined;
		if (bridges[POLICY_BRIDGE]?.binding === binding) delete bridges[POLICY_BRIDGE];
		delete gt[TREE];
		delete g[STATE];
		process.off("exit", clearSnapshot);
		clearSnapshot();
		if (priorStartup === undefined) delete process.env.SIMUL_SPHERES_STARTUP;
		else process.env.SIMUL_SPHERES_STARTUP = priorStartup;
		if (priorModules === undefined) delete process.env.SIMUL_SPHERES_MODULES;
		else process.env.SIMUL_SPHERES_MODULES = priorModules;
		try { undo(); } catch (error) { pi.logger.warn(`simul-spheres: ${String(error)}`); }
	});
	try {
		const acp = acpHost();
		const { plan: p, spheresFile, remotes, projectBundlesSkipped } = plan(acp);
		if (!p) {
			state.policyState = policyState(spheresFile);
			state.status = spheresFile.present || spheresFile.reason !== "no file" ? "failed" : "no spheres file";
			process.env.SIMUL_SPHERES_STARTUP = state.status;
			delete process.env.SIMUL_SPHERES_MODULES;
			trace({ role, cwd, start, status: state.status, wrote: [], bound: [] });
			pendingStartJobs = undefined;
			publish();
			return;
		}
		state.plan = p;
		state.policyState = p.policyState;
		for (const w of p.warnings) pi.logger.warn(`simul-spheres: ${w}`);
		const reasons = new Set<UnavailableReason | DegradedReason>();
		const closedModules = new Set([...p.startOnly].filter(id => id.startsWith("extension:")).map(id => id.slice(10)));
		const extensions = read("extensions")?.value;
		const disabled = read("disabledExtensions")?.value;
		const discovered = closedModules.size ? await discoverExtensionPaths(
			Array.isArray(extensions) ? extensions : [], cwd, Array.isArray(disabled) ? disabled : [],
		) : [];
		const loaded = new Set(discovered.map(moduleName).filter(name => closedModules.has(name)));
		// omp has a runner inventory, but does not expose the runner to extension handlers.
		// Before claiming success, check explicit CLI paths too, even for hook-only modules.
		if (closedModules.size) {
			const args = parseArgs(process.argv.slice(2));
			const explicit = [...args.extensions ?? [], ...args.hooks ?? [], ...(args.trustedExtensions ?? []).map(file => path.resolve(file))];
			if (explicit.length) for (const file of await discoverExtensionPaths(explicit, cwd, Array.isArray(disabled) ? disabled : [], { ambient: false })) {
				if (!fs.statSync(file, { throwIfNoEntry: false })?.isFile()) continue;
				for (const name of [moduleName(file), moduleName(canonicalPath(file))]) if (closedModules.has(name)) loaded.add(name);
			}
		}
		for (const name of loaded) state.warnings.push(`extension ${name} was discovered before its deny applied`);
		if (loaded.size) reasons.add("deny_skipped");
		if (p.policyState.reason) reasons.add(p.policyState.reason);
		// The first ACP session: its settings were cloned before any write below.
		if (acp) {
			const open = settingDenies(spheresFile, p);
			state.acpProjectBundlesSkipped = projectBundlesSkipped;
			acpNotice(pi, open, p.bundles.length > 0 || p.sources.settings.length > 0, projectBundlesSkipped);
			if (open.length) {
				state.acpSkipped = true;
				reasons.add("deny_skipped");
			}
		}
		state.policyState = policyState(spheresFile, reasons);
		// A bundle module that failed to bind stays unbound for the life of the process; a reset must keep its restart.
		let bindFailed = false;
		// The main session's loaded skills, live; unset before its session_start and on an omp without `ctx.skills`.
		let skills: (() => string[] | undefined) | undefined;
		const update = (holding?: readonly string[], reason?: UnavailableReason | DegradedReason) => {
			if (reason) reasons.add(reason);
			else if (holding && !holding.length) {
				reasons.delete("needs_restart");
				reasons.delete("rewrite_failed");
				reasons.delete("rollback_failed");
				reasons.delete("deny_skipped");
				if (loaded.size || state.acpSkipped) reasons.add("deny_skipped");
				if (bindFailed) reasons.add("needs_restart");
				if (p.policyState.reason) reasons.add(p.policyState.reason);
			}
			if (hasSkippedDeny(spheresFile, tree.state.deny, holding ?? [])) reasons.add("deny_skipped");
			// Derived on each update, never kept in `reasons`: a skill loaded or dropped later changes it.
			const items = restartItems(spheresFile, p.startOnly, tree.state, skills?.());
			const next = policyState(spheresFile, items.length ? new Set<UnavailableReason | DegradedReason>([...reasons, "needs_restart"]) : reasons);
			const changed = next.state !== state.policyState.state || next.reason !== state.policyState.reason
				|| JSON.stringify(items) !== JSON.stringify(restart);
			state.policyState = next;
			restart = items;
			if (changed || published !== tree.state) publish(tree);
		};
		let modules = newModules(p, handle("extensions")?.get(settings));
		// Capture before any write: the policy set takes all three policy settings, also those this plan leaves alone.
		attach = new Overrides(settings, handle, p.writes.map(w => w.id));
		policy = policyOverrides(settings, handle);
		const pol = policy;
		const POLICY_VIEW = ["disabledProviders", "modelRoles", "retry.fallbackChains"];
		const tree: Tree = {
			state: startState(p.allow, p.deny),
			rule: { disabledProviders: [], restricted: [], allowed: [], denied: [] },
			sources: [],
			onPolicy: update,
			written: () => pol.current,
			modelPolicy: false,
			broken: null,
			// Without `roles` (until the main session_start) the plan writes only disabledProviders.
			replace: (allow, deny) => pol.replace(() => planPolicy({ spheresFile, allow, deny, read, roles: tree.roles?.() })),
			// The same plan over the values in force, with no restore: one more pass of the settle loop (dev/spheres/design-history.md "A model list that grows" §2).
			check: (allow, deny) => planPolicy({ spheresFile, allow, deny, read, roles: tree.roles?.() }),
			roles: null,
			listSize: null,
			checkedSize: null,
			name: modelName,
			classContext: {
				spheresFile,
				home: HOME,
				bundles: p.bundles.map(b => canonicalPath(b)),
				facts,
				remotes,
				taskCopies: { worktrees: canonicalPath(path.resolve(getWorktreesDir())), source: canonicalPath(gitTop(settingsCwd) ?? settingsCwd) },
			},
			home: HOME,
			sessions: new Map(),
			queue: Promise.resolve(),
			queueMs: touchDeadline(Number(handle("extensionHandlers.toolCallTimeoutMs")?.get(settings)) || 30_000),
			pending: new Set(),
			setModelMs: SET_MODEL_MS,
			spawnMs: SPAWN_MS,
			trace: (event, record) =>
				trace({ role: "tree", event, ...record, tree: snapshot(tree), settings: Object.fromEntries(POLICY_VIEW.map(id => [id, handle(id)?.get(settings)])) }),
		};
		gt[TREE] = tree;
		refreshPolicy = () => update();
		const fault = process.env.SIMUL_SPHERES_TEST_FAULT;
		if (fault === "plan_failed") throw new Error("simul-spheres: test plan fault");
		for (const w of p.writes) {
			attach.write(w);
			if (fault === "after-first-write") throw new Error("simul-spheres: test fault after the first write");
		}
		state.attach = attach.current;
		// The same path a touch takes: restore the policy baseline, plan from it, write.
		const first = tree.replace(p.allow, p.deny);
		adopt(tree, first);
		// Constant for this tree: every restricted list's patterns and every sphere's deny rules come from the spheres file read now.
		tree.modelPolicy = !noModelPolicy(tree);
		if (fault === "after-first-write" && policy.written.length) throw new Error("simul-spheres: test fault after the first write");
		if (fault === "after-all-writes") throw new Error("simul-spheres: test fault after every write");
		unbind = registrations(pi);
		modules = await bind(pi, modules, cwd, message => {
			if (!spheresFile.present || !spheresFile.movingKit) return false;
			const warning = `Folder move ${spheresFile.movingKit.id}: ${message}`;
			state.warnings.push(warning);
			p.warnings.push(warning);
			pi.logger.warn(warning);
			bindFailed = true;
			update(undefined, "needs_restart");
			return true;
		});
		// omp reads the rules again at each prompt and at `/new` (sdk.ts, rediscoverRules), outside the startup
		// discovery scope: it then takes extension packages from its CLI roots and the config on disk, not from the
		// `extensions` override, and a bundle's rules drop out. The bundles join the CLI roots (dev/spheres/design-history.md "Bundles and
		// `remove`"). Process state, and never undone: the attach set stays for the life of the process.
		injectOmpExtensionCliRoots(p.sources.bundles.map(bundle => bundle.loadPath ?? bundle.path), HOME, settingsCwd);
		state.modules = modules;
		state.status = "applied";
		process.env.SIMUL_SPHERES_STARTUP = "applied";
		process.env.SIMUL_SPHERES_MODULES = JSON.stringify(modules);
		if (!tree.modelPolicy) pendingStartJobs = undefined;
		publish(tree);
		// Explicit extensions also leave command and tool provenance in the live host.
		afterPolicyStart = ctx => {
			// omp before 19.4.3 has no `ctx.skills`: every closed skill then counts as loaded.
			if ("skills" in ctx && Array.isArray(ctx.skills)) skills = () => ctx.skills.map(skill => skill.name);
			if (closedModules.size) {
				const paths = [
					...pi.getCommands().filter(command => command.source === "extension").map(command => command.path),
					...pi.getAllTools().filter(tool => tool.sourceInfo?.source === "extension").map(tool => tool.sourceInfo?.path),
				];
				for (const name of new Set(paths.filter((p): p is string => Boolean(p && path.isAbsolute(p))).map(moduleName))) {
					if (!closedModules.has(name)) continue;
					if (loaded.has(name)) continue;
					loaded.add(name);
					const warning = `extension ${name} already loaded before its deny applied`;
					state.warnings.push(warning);
					pi.logger.warn(`simul-spheres: ${warning}`);
					update(undefined, "deny_skipped");
				}
			}
			if (ctx.hasUI && p.warnings.length) ctx.ui.notify(`simul-spheres: ${p.warnings.join("; ")}`, "warning");
		};
		trace({ role, cwd, start, status: state.status, spheres: p.spheres, allow: p.allow, deny: p.deny, bundles: p.bundles, wrote: written(), bound: modules, warnings: p.warnings });
	} catch (error) {
		state.status = "failed";
		unbind?.();
		delete gt[TREE];
		process.env.SIMUL_SPHERES_STARTUP = "failed";
		const wrote = written();
		let failedUndo = error instanceof ReplaceError && !error.restored;
		try { undo(); } catch (undoError) {
			failedUndo = true;
			pi.logger.warn(`simul-spheres: ${String(undoError)}`);
		}
		state.policyState = { state: "unavailable", reason: failedUndo ? "rollback_failed" : "plan_failed" };
		state.warnings.push(String(error));
		delete process.env.SIMUL_SPHERES_MODULES;
		pi.logger.warn(`simul-spheres: ${String(error)}`);
		trace({ role, cwd, start, status: state.status, wrote, undone: !failedUndo, error: String(error) });
		pendingStartJobs = undefined;
		publish();
	}
}

type Model = Parameters<ExtensionAPI["setModel"]>[0];
/** The model of a resolve result as omp's Model: every ModelRef the tree holds came from omp (ctx.model, ctx.models.resolve). */
const asModel = (m: ModelRef) => m as unknown as Model;

/** The latest `session_init.modelRole` of a child session, as a role selector. */
function childSelector(entries: readonly unknown[]): string {
	for (let i = entries.length - 1; i >= 0; i--) {
		const e = entries[i] as { type?: unknown; modelRole?: unknown };
		if (e?.type !== "session_init") continue;
		return typeof e.modelRole === "string" && e.modelRole ? `@${e.modelRole}` : "@default";
	}
	return "@default";
}

/**
 * The first available model that a glob pattern matches, as omp matches a glob scope (model-resolver.ts
 * matchingGlobModels): against `provider/id` and against `id`. `ctx.models.resolve` resolves no glob, and an
 * agent's `model` may be one; without this the spawn check would replace every glob with the role.
 */
function globModel(spec: string, models: readonly ModelRef[]): ModelRef | undefined {
	if (!/[*?[]/.test(spec)) return undefined;
	const glob = new Bun.Glob(spec.replace(/:[a-z]+$/, "").toLowerCase());
	return models.find(m => glob.match(`${m.provider}/${m.id}`.toLowerCase()) || glob.match(m.id.toLowerCase()));
}

/**
 * The tool rules of an isolated task, fixed when it starts. A call must pass what the session tree has in
 * force now, judged by the lists the tree started with, and the plan of the task's own folder. So the
 * parent's touches hold in the task (the parent can pass it text), and a later edit of the spheres file
 * opens nothing.
 */
function registerFixedTools(pi: ExtensionAPI, own: { spheresFile: SpheresFile; plan: Plan | null }): void {
	const rules: (Pick<Plan, "allow" | "deny"> & { file: SpheresFile })[] = [];
	if (own.plan) rules.push({ file: own.spheresFile, allow: own.plan.allow, deny: own.plan.deny });
	const tree = (globalThis as Record<symbol, Tree | undefined>)[TREE];
	// A worker thread has no tree: it reads the parent's published tool rules.
	const tools = tree ? undefined : readWorkerStartup({})?.tools;
	if (tree) rules.push({ file: tree.classContext.spheresFile, allow: tree.state.allow, deny: tree.state.deny });
	else if (tools) rules.push({ file: spheresFileFrom({ version: 2, spheres: [], lists: tools.lists }, HOME), allow: tools.allow, deny: tools.deny });
	// As for a normal worker: the parent applied a policy and this thread cannot read it.
	const lost = !isMainThread && !tree && !tools && process.env.SIMUL_SPHERES_STARTUP === "applied";
	if (!rules.length && !lost) return;
	registerToolChecks(pi, id => {
		let decision: ItemDecision = { open: false, reason: "deny", list: null };
		if (lost) return decision;
		for (const { file, allow, deny } of rules) {
			decision = itemDecision(file, allow, deny, { kind: "tool", id });
			if (!decision.open) break;
		}
		return decision;
	});
}

function activeToolFilter(pi: ExtensionAPI, open: (id: string) => boolean, order: string[] = []): () => Promise<void> {
	let hidden = new Set<string>();
	return async () => {
		const active = pi.getActiveTools();
		const available = new Set([...active, ...hidden]);
		order = [...order.filter(id => available.has(id)), ...active.filter(id => !order.includes(id))];
		const kept = order.filter(open);
		hidden = new Set(order.filter(id => !kept.includes(id)));
		if (!Bun.deepEquals(active, kept)) await pi.setActiveTools(kept);
	};
}

function registerToolChecks(pi: ExtensionAPI, decide: (id: string) => ItemDecision, refresh?: () => true | undefined): void {
	const filter = activeToolFilter(pi, id => decide(id).open);
	pi.on("session_start", async () => {
		refresh?.();
		await filter();
	});
	pi.on("tool_call", async event => {
		while (refresh?.()) await filter();
		const d = decide(event.toolName);
		if (!d.open) return { block: true, reason: d.list === null ? "simul-spheres: the worker tool policy is unavailable" : `simul-spheres: ${event.toolName} is closed by list ${d.list} (${d.reason})` };
	});
}

function registerSpawnCheck(pi: ExtensionAPI, tree: () => Tree | undefined): void {
	pi.on("before_subagent_spawn", async (event, ctx) => {
		const t = tree();
		if (!t) return undefined;
		return spawn(t, event, spec => ctx.models.resolve(spec) ?? globModel(spec, ctx.models.list()));
	});
}

/** `onTree`: runs once the session has its entry in a tree, also in a later tree (the first session closed, a new one started). */
function registerTouch(pi: ExtensionAPI, tree: () => Tree | undefined, finishStart?: (ctx: ExtensionContext) => Promise<void>, onTree?: (tree: Tree) => Promise<void>): void {
	let own: { tree: Tree; entry: Entry } | undefined;
	// The main session's wait for omp's first background model refresh (dev/spheres/design-history.md "A model list that grows" §2).
	let refresh: AbortController | null = null;
	pi.on("session_start", async (_event, ctx) => {
		const main = ctx.agent.kind === "main";
		try {
			const t = tree();
			if (!t) return;
			const filterTools = activeToolFilter(pi, id => {
				const current = own?.tree ?? t;
				return itemDecision(current.classContext.spheresFile, current.state.allow, current.state.deny, { kind: "tool", id }).open;
			}, pi.getActiveTools());
			const entry: Entry = {
				id: ctx.agent.id,
				main,
				selector: main ? "@default" : childSelector(ctx.sessionManager.getEntries()),
				model: () => ctx.models.current(),
				resolve: spec => ctx.models.resolve(spec),
				resolveWritten: spec => {
					const setting = lookup("modelRoles") as unknown as { get(s: unknown): Record<string, string> | undefined } | undefined;
					const value = setting?.get(pi.pi.settings)?.[spec.slice(1)];
					return value ? ctx.models.resolve(value) : undefined;
				},
				setModel: m => pi.setModel(asModel(m)),
				notify: (line, kind) => (ctx.hasUI ? ctx.ui.notify(line, kind) : pi.logger.warn(line)),
				filterTools,
			};
			if (main) {
				// Make the controller before awaiting the policy, so shutdown can abort the refresh.
				refresh?.abort();
				const ac = new AbortController();
				refresh = ac;
				await startTree(t, entry, () => roleResolver(pi.pi.settings, ctx.modelRegistry), () => ctx.modelRegistry.getAvailable("all").length);
				watchRefresh(t, signal => ctx.modelRegistry.awaitInitialBackgroundRefresh(signal), ac.signal);
			} else {
				await register(t, entry);
				await filterTools();
			}
			own = { tree: t, entry };
			await onTree?.(t);
			trace({ role: "tree", event: "session", id: entry.id, main, selector: entry.selector, sessions: t.sessions.size });
		} finally {
			if (main) await finishStart?.(ctx);
		}
	});
	pi.on("session_shutdown", async (_event, ctx) => {
		if (ctx.agent.kind === "main") refresh?.abort();
		const t = tree();
		if (t) await unregister(t, ctx.agent.id);
	});
	pi.on("tool_call", async (event, ctx) => {
		const t = tree();
		if (!t) return undefined;
		return touch(t, event.toolName, event.input, ctx.cwd);
	});
	registerSpawnCheck(pi, tree);
	pi.on("before_agent_start", async (_event, ctx) => {
		const t = tree();
		if (t && own && own.tree !== t) {
			own.tree = t;
			await register(t, own.entry);
			await onTree?.(t);
			await own.entry.filterTools?.();
		}
		const entry = t?.sessions.get(ctx.agent.id);
		if (t && entry) {
			// A later refresh of omp's list (dev/spheres/design-history.md "A model list that grows" §9): a changed count queues the check first.
			recount(t);
			await correct(t, entry);
		}
		return undefined;
	});
	pi.on("session_switch", async event => {
		const t = tree();
		if (t && event.reason === "new") await reset(t);
	});
}

/**
 * `/why [--json] [--models]` (dev/spheres/design-history.md "See the policy (brief 4A)"): the report of this session, from the facts kept
 * when each decision was made, as one warning notice (the surface that stays readable in the TUI and adds nothing
 * to the context). Reads in the tree's queue, so it sees one committed state; writes nothing and calls no model.
 */
function registerWhy(pi: ExtensionAPI, state: () => StartupState | undefined, tree: () => Tree | undefined): void {
	const USAGE = "simul-spheres /why: usage: /why [--json] [--models]";
	pi.registerCommand("why", {
		description: "simul-spheres: why this session has its bundles, settings and models (--json, --models)",
		handler: async (args, ctx) => {
			const flags = args.split(/\s+/).filter(Boolean);
			if (flags.some(f => f !== "--json" && f !== "--models")) return ctx.ui.notify(`${USAGE}; unknown argument ${flags.find(f => f !== "--json" && f !== "--models")}`, "error");
			const st = state();
			const t = tree();
			// In the queue only a copy of the committed tree, so /why never holds a later touch for long; the pool,
			// the matches and the text come after.
			// The session's model is read in the queue too (`ctx.models.current()` is live; `ctx.model` was copied
			// when the command started), so it belongs to the same committed state as the rule.
			const copy = (x: Tree) => ({
				model: ctx.models.current(),
				tree: {
					state: structuredClone(x.state), rule: x.rule, sources: x.sources, broken: x.broken, written: x.written(), modelPolicy: x.modelPolicy,
					toolPolicy: x.classContext.spheresFile.present && Object.values(x.classContext.spheresFile.lists)
						.some(list => list.items.some(item => item.startsWith("tool:"))),
				},
				children: [...x.sessions.values()].filter(e => !e.main).map(e => {
					const m = e.model();
					return { id: e.id, selector: e.selector, model: m ? modelName(m) : null };
				}),
			});
			const { model, ...kept } = t ? await run(t, () => copy(t)) : { model: ctx.models.current(), tree: null, children: [] };
			// dev/spheres/design-history.md "A model list that grows" §4: the reading immediately before the one list() call.
			const listLoading = ctx.modelRegistry.isBackgroundRefreshPending();
			const pool = ctx.models.list().map(modelName);
			const report = whyReport({
				status: st?.status ?? "pending",
				policyState: st?.policyState ?? { state: "not_configured" },
				warnings: st?.warnings ?? [],
				start: st?.start ?? ctx.cwd,
				home: HOME,
				plan: st?.plan ?? null,
				attach: st?.attach ?? [],
				...kept,
				model: model ? modelName(model) : null,
				pool,
				listLoading,
				models: flags.includes("--models"),
			});
			const message = flags.includes("--json") ? JSON.stringify(report) : whyText(report, HOME);
			const big = tooLarge(message);
			ctx.ui.notify(big ?? message, big ? "error" : "warning");
			trace({ role: "why", flags, message: big ?? message });
		},
	});
}
