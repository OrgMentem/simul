import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath, canonicalSpheresFile } from "../anchors.ts";
import { kitPlan } from "./scan.ts";
import { spheresFileFrom } from "../spheres-file.ts";
import { readMcpCosts } from "./mcp-cost.ts";
import type { KitKind } from "./types.ts";
import { under } from "./engine/disk.ts";
import { discoveryEntries } from "./preview-files.ts";
import type { StartupSource } from "../plan";
import { ruleSecrets, secretValue } from "./rule-secrets.ts";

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

const [mode, dir, agentDir, ...args] = process.argv.slice(2);
const sdk = (name = "") => import(Bun.resolveSync(`@oh-my-pi/pi-coding-agent${name && `/${name}`}`, dir));

if (mode === "provider") {
	const [file, project] = args;
	const { bindPreparedExtensions } = await sdk("extensibility/extensions/loader");
	// The regular loader rewrites extension imports into a persistent cache; this worker has no writes.
	Bun.plugin({ name: "kit-omp-sdk", setup(builder) {
		builder.onResolve({ filter: /^@oh-my-pi\// }, ({ path: specifier }) => ({ path: Bun.resolveSync(specifier, dir) }));
	} });
	const factory = (await import(file)).default;
	if (typeof factory !== "function") process.exit(1);
	const result = await bindPreparedExtensions([{ path: file, resolvedPath: file, factory, error: null }], project);
	if (result.errors.length || result.extensions.length !== 1) throw new Error(result.errors[0]?.error ?? "Provider did not bind");
	const commands = [...result.extensions[0].commands].map(([name, command]) => ({
		kind: "command", name, path: file, description: command.description?.slice(0, 1024),
	}));
	// Do not report provider callbacks as facts about a real session.
	// Write and exit: the SDK can leave timers or sockets that keep the process alive.
	await Bun.write(Bun.stdout, JSON.stringify(commands));
	process.exit(0);
} else if (mode === "declarative") {
	const [home] = args;
	const { policy: rawPolicy, remotes, aliases = [], plannedDirs = [], adopting } = JSON.parse(await Bun.stdin.text());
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
	const cwd = process.cwd();
	const [core, config, settingsApi, discovery, roots, ext, task, mcp, mcpSettings, buckets, ttsr, ttsrSettings] = await Promise.all([
		sdk(), sdk("config/registry"), sdk("config/settings"), sdk("discovery"), sdk("discovery/omp-extension-roots"),
		sdk("extensibility/settings"), sdk("task/discovery"), sdk("mcp/config"), sdk("mcp/settings"),
		sdk("capability/rule-buckets"), sdk("export/ttsr"), sdk("export/ttsr-settings"),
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
				? await Promise.all([sdk("daemon/paths"), sdk("mcp/client"), sdk("mcp/host/contract")]).catch(() => undefined) : undefined;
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
			return { active, candidates, spheres: plan.spheres, allow: plan.allow, deny: plan.deny, bundles: plan.bundles, warnings: plan.warnings.length + skills.warnings.length,
				startupSources: plan.startupSources,
				removals: rem, disabled: [...new Set([...baseline, ...disabled])], ignoredSkills, disabledAgents } satisfies WorkerResult;
		}));
		body = result;
	} finally { hold(); }
	// A discovery child must end once its answer is written. SDK watchers and
	// timers can keep the event loop alive, which stalled a whole fuzz run.
	// Bun.write drains the pipe; an early process.exit would cut a pending write short.
	await Bun.write(Bun.stdout, JSON.stringify(body));
	process.exit(0);
}
