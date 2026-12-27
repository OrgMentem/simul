import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile } from "../anchors.ts";
import { kitPlan } from "./scan.ts";
import { spheresFileFrom, type Raw } from "../spheres-file.ts";
import { configuredPackages, projectBundleAccess } from "../source-generation.ts";
import { readMcpCosts } from "./mcp-cost.ts";
import type { KitKind } from "./types.ts";
import { under } from "./engine/disk.ts";
import { discoveryEntries } from "./preview-files.ts";
import type { StartupSource } from "../plan";
import { ruleSecrets, secretValue } from "./rule-secrets.ts";
import { WORKER_MARK } from "./discovery-isolation.ts";
import type { HostedRequest } from "./omp-host.ts";

// Kit loads this module into the installed omp with `omp -e` (omp-host.ts), so
// each `@oh-my-pi/...` import resolves to that omp's own code. omp rewrites only
// literal import specifiers: keep every one of them a plain string. They are
// dynamic, not static: a module that another omp version lacks then becomes the
// reason in the reply, where a static import would fail the whole module.

export interface WorkerRow {
	kind: KitKind;
	name: string;
	path: string;
	provider?: string;
	description?: string;
	tokens?: number;
	disabled?: boolean;
}

export interface WorkerResult {
	active: WorkerRow[];
	candidates: WorkerRow[];
	/** Rule and command files of providers that omp's settings switch off: omp finds them and does not load them. */
	switchedOff: string[];
	spheres: string[];
	allow: string[];
	deny: string[];
	bundles: string[];
	startupSources: StartupSource[];
	warnings: number;
	removals: { sphere?: string; id: string; value: string; list: string; setting: string }[];
	disabled: string[];
	ignoredSkills: string[];
	disabledAgents: string[];
}

async function provider(file: string, project: string): Promise<WorkerRow[]> {
	const { loadExtensions } = await import("@oh-my-pi/pi-coding-agent/extensibility/extensions/loader");
	const result = await loadExtensions([file], project);
	if (result.errors.length || result.extensions.length !== 1) throw new Error(result.errors[0]?.error ?? "Provider did not bind");
	// Do not report provider callbacks as facts about a real session.
	return [...result.extensions[0].commands].map(([name, command]) => ({
		kind: "command", name, path: file, description: command.description?.slice(0, 1024),
	}));
}

/** What Kit sends for one project: the spheres file, and a draft's planned files when it previews one. */
export interface DeclarativeInput {
	policy: Raw | null;
	remotes: string[];
	aliases?: [string, string][];
	plannedDirs?: string[];
	adopting?: boolean;
}

/**
 * Run the jobs one at a time until `deadline`, on this process's clock. A job
 * that fails gives its error text; a job still running at the deadline, and
 * every job after it, gives null. A job does not start with less time left
 * than the fastest finished job took. A result over `bytes` as JSON is an
 * error, so one large project does not cost the other projects their results.
 */
export async function runJobs<J, R>(jobs: readonly J[], run: (job: J) => Promise<R>, deadline: number, bytes: number): Promise<(R | string | null)[]> {
	const results: (R | string | null)[] = jobs.map(() => null);
	let fastest = 0;
	for (const [i, job] of jobs.entries()) {
		const started = performance.now(), left = deadline - started;
		if (left <= fastest) break;
		const expired = Promise.withResolvers<undefined>();
		const timer = setTimeout(expired.resolve, left);
		const outcome = await Promise.race([expired.promise, Promise.try(run, job).then(result => ({ result }),
			(error: unknown) => ({ error: error instanceof Error ? error.message : String(error) }))]);
		clearTimeout(timer);
		if (!outcome) break;
		results[i] = !("result" in outcome) ? outcome.error
			: Buffer.byteLength(JSON.stringify(outcome.result)) > bytes ? "Discovery reply exceeds the limit" : outcome.result;
		const took = performance.now() - started;
		fastest = i ? Math.min(fastest, took) : took;
	}
	return results;
}

async function declarative(agentDir: string, home: string, project: string, profile: string | undefined, input: DeclarativeInput): Promise<WorkerResult> {
	const { policy: rawPolicy, remotes, aliases = [], plannedDirs = [], adopting } = input;
	const mappings = (aliases as [string, string][]).sort((a, b) => b[0].length - a[0].length);
	function relocate(file: string, reverse = false) {
		for (const pair of mappings) {
			const [from, to] = reverse ? [pair[1], pair[0]] : pair;
			if (file === from || file.startsWith(from + path.sep)) return to + file.slice(from.length);
		}
		// Init can link the Kit path in the policy to a different physical
		// folder. New attachments in the mirror do not exist at either path yet.
		if (!reverse && mappings.length && path.isAbsolute(file)) {
			const physical = canonicalPath(file);
			if (physical !== file)
				for (const [from, to] of mappings) if (under(physical, from)) return to + physical.slice(from.length);
		}
		return file;
	}
	// Follow the live link names, including dangling links that the draft might repair.
	function markerTarget(file: string): string {
		let rest = file.split(path.sep), resolved = path.sep, links = 0, missing = false;
		while (rest.length) {
			const part = rest.shift()!;
			if (!part || part === ".") continue;
			if (part === "..") {
				if (missing) throw new Error("The marker traverses an unresolved folder");
				resolved = path.dirname(resolved);
				continue;
			}
			const next = path.join(resolved, part);
			const info = fs.lstatSync(next, { throwIfNoEntry: false });
			if (info?.isSymbolicLink()) {
				if (++links > 40) throw new Error("The marker has too many linked paths");
				const target = fs.readlinkSync(next);
				if (path.isAbsolute(target)) resolved = path.sep;
				rest = target.split(path.sep).concat(rest);
			} else if (info) {
				if (!info.isDirectory() && rest.length) throw new Error("The marker traverses a non-directory");
				resolved = fs.realpathSync(next);
			} else {
				resolved = next;
				missing = true;
			}
		}
		return resolved;
	}
	// omp started in a scratch folder with a scratch agent folder; discovery reads
	// the project and the real agent folder, or the named profile's, as a session would.
	const utils = await import("@oh-my-pi/pi-utils");
	utils.setProjectDir(project);
	const cwd = process.cwd();
	if (profile) utils.setProfile(profile);
	else utils.setAgentDir(agentDir);
	const [core, config, settingsApi, discovery, roots, ext, task, mcp, mcpSettings, buckets, ttsr, ttsrSettings] = await Promise.all([
		import("@oh-my-pi/pi-coding-agent"), import("@oh-my-pi/pi-coding-agent/config/registry"),
		import("@oh-my-pi/pi-coding-agent/config/settings"), import("@oh-my-pi/pi-coding-agent/discovery"),
		import("@oh-my-pi/pi-coding-agent/discovery/omp-extension-roots"), import("@oh-my-pi/pi-coding-agent/extensibility/settings"),
		import("@oh-my-pi/pi-coding-agent/task/discovery"), import("@oh-my-pi/pi-coding-agent/mcp/config"),
		import("@oh-my-pi/pi-coding-agent/mcp/settings"), import("@oh-my-pi/pi-coding-agent/capability/rule-buckets"),
		import("@oh-my-pi/pi-coding-agent/export/ttsr"), import("@oh-my-pi/pi-coding-agent/export/ttsr-settings"),
	]);
	const settings = await settingsApi.Settings.loadReadOnly({ cwd, agentDir });
	const hold = discovery.initializeWithSettings(settings);
	let body: WorkerResult;
	try {
		const override = (id: string, value: unknown) => config.lookup(id)?.override(settings, value);
		const get = (id: string) => config.lookup(id)?.get(settings);
		const baseline: string[] = get("disabledExtensions") ?? [];
		const policy = canonicalSpheresFile(spheresFileFrom(rawPolicy, home));
		const created = new Set<string>(plannedDirs);
		const plan = kitPlan(policy, home, cwd, {
			projectBundleAllowed: projectBundleAccess(home, () => agentDir, () => configuredPackages(get("extensions"), home)),
			read: id => {
				const setting = config.lookup(id);
				if (!setting) return;
				return { kind: setting.type === "array" ? "array" : setting.type === "record" ? "record" : "other", value: setting.get(settings) };
			},
			refuse: (id, value) => {
				try { config.lookup(id).assertWritable(value); return null; }
				catch { return "omp rejected this setting"; }
			},
		}, remotes, new Set([...created, ...mappings.map(([original]) => original)]), (file, root) => {
			if (!mappings.length && !created.size) return undefined;
			const target = markerTarget(file);
			if (!under(target, root)) return false;
			if (created.has(target)) return true;
			const draft = relocate(target);
			if (draft === target) return undefined;
			const base = mappings.find(([original]) => under(target, original))![0];
			const entry = path.relative(base, target).split(path.sep, 1)[0];
			if (entry && !discoveryEntries.includes(entry) && !mappings.some(([original]) => under(original, target)))
				throw new Error("The marker is outside the mirrored inventory");
			try { return under(relocate(fs.realpathSync(draft), true), root); }
			catch (error) {
				if (["ENOENT", "ENOTDIR"].includes((error as NodeJS.ErrnoException).code ?? "")) return false;
				throw error;
			}
		});
		for (const write of plan.writes) override(write.id, write.value);
		for (const id of ["extensions", "skills.customDirectories"]) {
			const entries = get(id);
			if (aliases.length && Array.isArray(entries))
				override(id, entries.map(value => typeof value === "string" ? relocate(value) : value));
		}
		const disabled: string[] = get("disabledExtensions") ?? [];
		const disabledAgents: string[] = get("task.disabledAgents") ?? [];
		const ignoredSkills: string[] = get("skills.ignoredSkills") ?? [];
		const rem = plan.sources.remove;
		const rootPaths = get("extensions") ?? [];
		const result = await settingsApi.withActiveSettings(settings, () => roots.withOmpExtensionRootScope(plan.sources.bundles.map(bundle => relocate(bundle.loadPath ?? bundle.path)), "merge", async () => {
			roots.setInvocationConfiguredExtensions(rootPaths);
			const skillOptions = ext.cfgSkills.get(settings);
			const loadCapability = discovery.loadCapability;
			const [skills, agents, rules, commands, slash, allMcp, activeMcp] = await Promise.all([
				core.discoverSkills(cwd, agentDir, { ...skillOptions, disabledExtensions: disabled }),
				task.discoverAgents(cwd, home),
				loadCapability("rules", { cwd, agentDir, disabledExtensions: [] }),
				loadCapability("slash-commands", { cwd, agentDir }),
				core.discoverSlashCommands(cwd),
				loadCapability("mcps", { cwd, agentDir, disabledExtensions: [] }),
				// Unlike discoverMCPServers(), this only reads config. It never makes a manager.
				mcp.loadAllMCPConfigs(cwd, { enableProjectConfig: mcpSettings.cfgMcpEnableProjectConfig.get(settings), allowedServers: mcpSettings.cfgMcpAllowedServers.get(settings) }),
			]);
			const active: WorkerRow[] = [], candidates: WorkerRow[] = [];
			function row(kind: KitKind, name: string, file: string, description?: string, provider?: string, tokens?: number): WorkerRow {
				if (adopting) {
					// Report the eventual physical item, even if a native project
					// provider found its old path before scanning the mirror.
					const projected = relocate(file);
					try { file = fs.realpathSync(projected); } catch { file = projected; }
				}
				return { kind, name, path: relocate(file, true), ...(description && { description: description.slice(0, 1024) }), ...(provider && { provider }), ...(tokens !== undefined && { tokens }) };
			}
			for (const skill of skills.skills) active.push(row("skill", skill.name, skill.filePath, skill.description, skill._source?.provider,
				skill.hide ? undefined : Math.ceil((skill.name.length + skill.description.length) / 4)));
			if (disabled.some(id => id.startsWith("skill:")) || ignoredSkills.length) {
				const unfiltered = await core.discoverSkills(cwd, agentDir, { ...skillOptions, disabledExtensions: [], ignoredSkills: [] });
				for (const skill of unfiltered.skills) candidates.push(row("skill", skill.name, skill.filePath, skill.description, skill._source?.provider));
			}
			for (const agent of agents.agents) if (agent.filePath) {
				const item = row("agent", agent.name, agent.filePath, agent.description, undefined, Math.ceil((agent.name.length + agent.description.length) / 4));
				candidates.push(item);
				if (!disabledAgents.includes(agent.name)) active.push(item);
			}
			const disabledRules = new Set(disabled.filter(id => id.startsWith("rule:")).map(id => id.slice(5)));
			const ttsrOptions = ttsrSettings.cfgTtsr.get(settings);
			const manager = new ttsr.TtsrManager(ttsrOptions);
			const admitted = buckets.bucketRules(rules.items.filter(rule => !disabledRules.has(rule.name)), manager, { ...ttsrOptions, agentName: "main" });
			const always = new Set(admitted.alwaysApplyRules);
			const safeRuleDescriptions = new Map<string, string | undefined>();
			for (const rule of rules.all) if (rule.description && !secretValue(rule.description) &&
				(typeof rule.content !== "string" || !ruleSecrets(rule.content.slice(0, 256 * 1024)).length))
				safeRuleDescriptions.set(rule.path, rule.description);
			for (const rule of rules.all) if (path.isAbsolute(rule.path)) candidates.push(row("rule", rule.name, rule.path, safeRuleDescriptions.get(rule.path), rule._source?.provider));
			for (const rule of [...admitted.alwaysApplyRules, ...admitted.rulebookRules, ...manager.getRules()]) if (path.isAbsolute(rule.path))
				active.push(row("rule", rule.name, rule.path, safeRuleDescriptions.get(rule.path), rule._source?.provider, always.has(rule) ? Math.ceil(rule.content.length / 4) : undefined));
			// Apart from `candidates`: Kit makes a row for each of those.
			const switchedOff: string[] = [];
			if ((get("disabledProviders") as string[] | undefined)?.length) for (const found of await Promise.all([
				loadCapability("rules", { cwd, agentDir, disabledExtensions: [], includeDisabledProviders: true }),
				loadCapability("slash-commands", { cwd, agentDir, includeDisabledProviders: true }),
			])) for (const item of found.all as { path?: string }[])
				if (item.path && path.isAbsolute(item.path)) switchedOff.push(row("rule", "", item.path).path);
			const commandDescription = new Map<string, string>(slash.map(command => [command.name, command.description]));
			for (const command of commands.all) if (command.path) candidates.push(row("command", command.name, command.path, undefined, command._source?.provider));
			for (const command of commands.items) if (command.path && commandDescription.has(command.name))
				active.push(row("command", command.name, command.path, commandDescription.get(command.name), command._source?.provider));
			for (const server of allMcp.all) if (path.isAbsolute(server._source?.path ?? "")) {
				const item = row("mcp", server.name, server._source.path, undefined, server._source.provider);
				candidates.push(server.enabled === false ? { ...item, disabled: true } : item);
			}
			// Opening the MCP host or resolving auth may start a process. Only use
			// identities that the already-loaded config can prove without either.
			const cacheApi = Object.keys(activeMcp.sources).length
				? await Promise.all([import("@oh-my-pi/pi-coding-agent/daemon/paths"), import("@oh-my-pi/pi-coding-agent/mcp/client"),
					import("@oh-my-pi/pi-coding-agent/mcp/host/contract")]).catch(() => undefined) : undefined;
			const costs = cacheApi && readMcpCosts(cacheApi[0].moduleStateDir(cacheApi[2].MCP_MODULE_KIND));
			try {
				for (const [name, source] of Object.entries(activeMcp.sources) as [string, {path: string; provider: string}][]) {
					if (!path.isAbsolute(source.path) || disabled.includes(`mcp:${name}`)) continue;
					let tokens: number | undefined;
					const server = activeMcp.configs[name];
					if (costs && cacheApi && (server?.type === "http" || server?.type === "sse" || server?.type === "stdio" || server?.command)) {
						const [, { buildServerSpec }, { mcpIdentity, mcpPublicIdentity }] = cacheApi;
						const spec = buildServerSpec(server, cwd);
						if (spec.transport !== "stdio") {
							if (!server.auth && !Object.keys(spec.headers).length) tokens = costs.get(mcpIdentity(spec));
							tokens ??= costs.get(mcpPublicIdentity(spec));
						} else if (!server.auth && !Object.keys(spec.env).length) tokens = costs.get(mcpIdentity(spec));
					}
					active.push(row("mcp", name, source.path, undefined, source.provider, tokens));
				}
			} finally { costs?.close(); }
			return { active, candidates, switchedOff, spheres: plan.spheres, allow: plan.allow, deny: plan.deny, bundles: plan.bundles, warnings: plan.warnings.length + skills.warnings.length,
				startupSources: plan.startupSources,
				removals: rem, disabled: [...new Set([...baseline, ...disabled])], ignoredSkills, disabledAgents } satisfies WorkerResult;
		}));
		body = result;
	} finally { hold(); }
	return body;
}

// Without a request this module was loaded some other way: do nothing.
const requestFile = process.env.SIMUL_KIT_REQUEST;
if (requestFile) {
	let reply: string;
	try {
		const request = JSON.parse(fs.readFileSync(requestFile, "utf8")) as HostedRequest;
		// A killed Kit process cannot remove the request or stop this process: do both here.
		fs.rmSync(requestFile);
		setTimeout(() => process.kill(process.pid, "SIGKILL"), request.ms).unref();
		// One omp start checks many projects in turn. Every check sets omp's project folder and process folder
		// itself, and binds its own settings only while it runs; omp's other caches key on the paths that they
		// read, which do not change during one Kit check. Reply before the deadline, with what is done.
		const result = request.mode === "provider" ? await provider(request.file, request.project)
			: request.mode === "declarative-batch"
				? await runJobs(request.jobs, job => declarative(request.agentDir, request.home, job.project, request.profile, job.input),
					request.ms - Math.min(750, Math.ceil(request.ms / 8)), request.jobBytes)
			: await declarative(request.agentDir, request.home, request.project, request.profile, request.input);
		reply = JSON.stringify({ result });
	} catch (error) {
		reply = JSON.stringify({ error: error instanceof Error ? error.message : String(error) });
	}
	// Bun.write drains the pipe before the process ends.
	await Bun.write(Bun.stdout, `${WORKER_MARK}${reply}\n`);
	// omp refuses process.exit while it loads a module, and it must not go on to
	// make a session. Stop here; Kit stops the process if this signal fails.
	process.kill(process.pid, "SIGKILL");
	await new Promise(() => {});
}

export default function () {}
