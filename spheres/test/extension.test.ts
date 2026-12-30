import { expect, mock, spyOn, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import * as workerThreads from "node:worker_threads";
import { modelAllowed, planPolicy, POLICY_BRIDGE, restartItems, spheresFileFrom, startState, whyText, type PolicyBridge, type Raw, type Touch, type WhyReport } from "../src/index.ts";
import { fakeRoles } from "./roles.ts";
import { isReport } from "../src/why-cli.ts";
import { readWorkerStartup, workerStartupPath } from "../extension/worker-startup.ts";
import { cases, graphSequence, runCases } from "./based-on-oracle.ts";
import { HANG_MS } from "./scratch.ts";

const pool = ["studio/locked", "studio/open", "local/safe"];
const models = pool.map(ref => {
	const [provider, id] = ref.split("/");
	return { provider, id };
});
const modelRef = (m: { provider: string; id: string }) => `${m.provider}/${m.id}`;
const bindings = globalThis as Record<symbol, PolicyBridge | undefined>;
const kind = (id: string) => id === "modelRoles" || id === "retry.fallbackChains" ? "record" : "array";
const settingsRead = (settings: FakeSettings, id: string) => ({ kind: kind(id), value: settings.overlay[id] ?? settings.base[id] });
let worktreesRoot = "/no-task-copies";
let fault = "";
let movingKit: { id: string } | undefined;
interface FakeSettings {
	base: Raw;
	overlay: Raw;
	getCwd(): string;
	getProjectSettings(): Raw;
	getGlobalSettings(): Raw;
	overlayLayers(): { overrides: Raw };
	hasRuntimeOverride(): boolean;
}

mock.module("@oh-my-pi/pi-coding-agent/config/registry", () => ({
	lookup: (id: string) => ({
		id, segments: [id], type: kind(id), definition: {},
		get: (s: FakeSettings) => settingsRead(s, id).value,
		override(s: FakeSettings, value: unknown) {
			if (fault === "rewrite_failed" && id === "modelRoles") throw new Error("the role setting refused the write");
			s.overlay[id] = value;
		},
		clearOverride: (s: FakeSettings) => { if (fault === "rollback_failed") throw new Error("cannot undo setting"); delete s.overlay[id]; },
		pinDefault() {}, assertWritable() {},
	}),
}));
mock.module("@oh-my-pi/pi-coding-agent/cli-commands", () => ({
	resolveCliArgv: (argv: string[]) => ({ argv: argv[0] === "acp" ? argv : ["launch", ...argv] }),
}));
mock.module("@oh-my-pi/pi-coding-agent/cli/args", () => ({
	parseArgs(args: string[]) {
		const mode = args.includes("--mode") ? args[args.indexOf("--mode") + 1] : undefined;
		const result = { mode, extensions: [] as string[], hooks: [] as string[], trustedExtensions: [] as string[] };
		for (let i = 0; i < args.length; i++) {
			const match = /^(-e|--extension|--hook|--trusted-extension)(?:=(.*))?$/.exec(args[i]);
			if (!match) continue;
			const field = match[1] === "--hook" ? "hooks" : match[1] === "--trusted-extension" ? "trustedExtensions" : "extensions";
			result[field].push(match[2] ?? args[++i]);
		}
		return result;
	},
}));
const injectedRoots: string[] = [];
const fixtureModules = new Set<string>();
mock.module("@oh-my-pi/pi-coding-agent/discovery/omp-extension-roots", () => ({
	injectOmpExtensionCliRoots(roots: string[]) { injectedRoots.push(...roots); },
}));
mock.module("@oh-my-pi/pi-coding-agent/extensibility/extensions/loader", () => ({
	discoverExtensionPaths: async (paths: string[], _cwd: string, _disabled: string[], options?: { ambient: boolean }) => options?.ambient === false ? paths : [],
	async importExtensionModule(file: string) {
		if (!fixtureModules.has(file)) throw new Error("this fixture should not load a bundle module");
		// Each test creates its extension module in a fresh scratch folder at runtime.
		return { factory: (await import(file)).default };
	},
}));
mock.module("@oh-my-pi/pi-utils", () => ({ getAgentDir: () => process.env.PI_CODING_AGENT_DIR ?? "", getWorktreesDir: () => worktreesRoot }));
mock.module("../extension/roles.ts", () => ({
	modelName(m: Parameters<typeof modelRef>[0]) { const ref = modelRef(m); return { plain: ref, routed: ref }; },
	roleResolver: (settings: FakeSettings) => fakeRoles(id => settingsRead(settings, id), pool),
}));
const denyPolicy = await import("../src/kit/deny-policy.ts");
const { readActivePolicy } = denyPolicy;
mock.module("../src/kit/deny-policy.ts", () => ({
	...denyPolicy,
	readActivePolicy(...args: Parameters<typeof readActivePolicy>) {
		const read = readActivePolicy(...args);
		return movingKit && read.policy.present ? { ...read, policy: { ...read.policy, movingKit } } : read;
	},
}));
// Load the extension after installing the isolated host module mocks.
const { default: extension } = await import("../extension/simul-spheres.ts");

type Handler = (event: Raw, ctx: object) => unknown;
function host(cwd: string, opts: { loaded?: boolean; child?: boolean; id?: string; skills?: string[]; settingsCwd?: string; root?: FakeSettings } = {}) {
	const settings: FakeSettings = {
		base: {
			modelRoles: { default: "studio/locked" }, "retry.fallbackChains": { default: ["studio/open", "local/safe"] },
			extensions: [], disabledExtensions: [], "skills.ignoredSkills": [], "task.disabledAgents": [], "skills.customDirectories": [], disabledProviders: [],
		},
		overlay: {}, getCwd: () => opts.settingsCwd ?? cwd, getProjectSettings: () => ({}), getGlobalSettings: () => ({}),
		overlayLayers: () => ({ overrides: settings.overlay }), hasRuntimeOverride: () => true,
	};
	const events = new Map<string, Handler[]>();
	const notices: string[] = [];
	const warnings: string[] = [];
	const changes: string[] = [];
	const toolChanges: string[][] = [];
	let active = ["read", "write", "grep"];
	let current = models[0];
	// As omp: registrations go to the extension object that the API holds.
	const commands = new Map<string, { handler(args: string, ctx: object): Promise<void> }>();
	const registered = { handlers: events, commands };
	const ctx = {
		cwd, sessionManager: { getEntries: () => [] }, agent: { id: opts.id ?? (opts.child ? "child" : "main"), kind: opts.child ? "sub" : "main" }, hasUI: true, ui: { notify: (line: string) => notices.push(line) },
		...(opts.skills ? { skills: opts.skills.map(name => ({ name })) } : {}),
		modelRegistry: { getAvailable: () => models, awaitInitialBackgroundRefresh: () => Promise.resolve(), isBackgroundRefreshPending: () => false },
		models: { current: () => current, list: () => models, resolve: (s: string) => {
			const ref = s === "@default" ? (settingsRead(settings, "modelRoles").value as Record<string, string>).default : s;
			return models.find(m => modelRef(m) === ref);
		} },
	};
	const pi = {
		extension: registered, pi: { settings: opts.root ?? settings }, logger: { warn: (message: string) => warnings.push(message) }, cwd, registerMessageRenderer() {},
		on(name: string, f: Handler) { const list = events.get(name) ?? []; list.push(f); events.set(name, list); },
		registerCommand(name: string, config: { handler(args: string, ctx: object): Promise<void> }) { commands.set(name, config); },
		getActiveTools: () => {
			if (fault === "session_start") throw new Error("session start failed");
			return [...active];
		},
		getAllTools: () => [],
		getCommands: () => opts.loaded ? [{ name: "runner", source: "extension", path: path.join(cwd, "runner.ts") }] : [],
		async setActiveTools(names: string[]) { active = [...names]; toolChanges.push(names); },
		async setModel(model: typeof current) { current = model; changes.push(modelRef(model)); return true; },
	};
	return {
		pi, settings, changes, toolChanges, warnings,
		/** The commands of bundle modules. */
		get commands() { return [...commands.keys()].filter(name => name !== "why"); },
		bind: () => extension(pi as unknown as Parameters<typeof extension>[0]),
		async emit(name: string, event: Raw = {}) {
			let result: unknown;
			for (const f of events.get(name) ?? []) result = (await f(event, ctx)) ?? result;
			return result;
		},
		async report(): Promise<WhyReport> {
			await commands.get("why")!.handler("--json", ctx);
			return JSON.parse(notices.at(-1)!);
		},
	};
}

async function startWorker(cwd: string, settingsCwd?: string) {
	const child = host(cwd, { child: true, settingsCwd });
	const actual = { ...workerThreads };
	mock.module("node:worker_threads", () => ({ ...actual, isMainThread: false }));
	try { await child.bind(); }
	finally { mock.module("node:worker_threads", () => actual); }
	await child.emit("session_start");
	return child;
}

async function scratch(run: (dir: string, file: string) => Promise<void>) {
	const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "spheres-extension-")));
	const prior = new Map(["HOME", "XDG_CONFIG_HOME", "SIMUL_SPHERES", "SIMUL_SPHERES_STARTUP", "SIMUL_SPHERES_MODULES", "SIMUL_SPHERES_TEST_FAULT"].map(key => [key, process.env[key]]));
	delete process.env.SIMUL_SPHERES;
	delete process.env.SIMUL_SPHERES_TEST_FAULT;
	const file = path.join(dir, "simul", "spheres.json");
	fs.mkdirSync(path.dirname(file));
	process.env.XDG_CONFIG_HOME = dir;
	process.env.HOME = dir;
	try { await run(dir, file); }
	finally {
		for (const [key, value] of prior) if (value === undefined) delete process.env[key]; else process.env[key] = value;
		fault = "";
		movingKit = undefined;
		injectedRoots.length = 0;
		fixtureModules.clear();
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

async function checkState(h: ReturnType<typeof host>, state: PolicyBridge["state"], reason?: PolicyBridge["reason"]) {
	expect(bindings[POLICY_BRIDGE]).toBeDefined();
	expect([bindings[POLICY_BRIDGE]?.state, bindings[POLICY_BRIDGE]?.reason]).toEqual([state, reason]);
	const why = await h.report();
	expect([why.state, why.reason]).toEqual([state, reason]);
}

test("a real worker started before the first publish can read the new policy", () => scratch(async () => {
	const moduleURL = JSON.stringify(new URL("../extension/worker-startup.ts", import.meta.url).href);
	const workerSource = `
		import { readWorkerStartup } from ${moduleURL};
		const cache = {};
		onmessage = () => postMessage(readWorkerStartup(cache)?.tools?.deny ?? null);
	`;
	// Use a fresh process so another test cannot publish a snapshot or install the counter first.
	const child = Bun.spawnSync([process.execPath, "-e", `
		import { writeWorkerStartup, removeWorkerStartup } from ${moduleURL};
		const source = URL.createObjectURL(new Blob([${JSON.stringify(workerSource)}], { type: "application/javascript" }));
		const worker = new Worker(source);
		const read = () => {
			const { promise, resolve, reject } = Promise.withResolvers();
			worker.onmessage = event => resolve(event.data);
			worker.onerror = reject;
			worker.postMessage(null);
			return promise;
		};
		try {
			const before = await read();
			writeWorkerStartup({ status: "applied", modules: [], tools: { allow: [], deny: ["no-read"], lists: {} } });
			console.log(JSON.stringify([before, await read()]));
		} finally {
			worker.terminate();
			URL.revokeObjectURL(source);
			removeWorkerStartup();
		}
	`], { timeout: HANG_MS });
	if (child.exitCode !== 0) throw new Error(child.stderr.toString());
	expect(JSON.parse(child.stdout.toString())).toEqual([null, ["no-read"]]);
}));

test("a missing trace folder cannot undo the startup policy or interrupt /why", () => scratch(async (dir, file) => {
	const prior = process.env.SIMUL_SPHERES_TRACE;
	const trace = path.join(dir, "missing", "trace");
	fs.writeFileSync(file, JSON.stringify({ version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: dir, deny: ["no-grep"] }],
		lists: { "no-grep": { items: ["tool:grep"] } } }));
	const h = host(dir);
	const warnings = spyOn(console, "warn").mockImplementation(() => {});
	process.env.SIMUL_SPHERES_TRACE = trace;
	try {
		await h.bind();
		await h.emit("session_start");
		await checkState(h, "applied");
		expect(await h.emit("tool_call", { toolName: "grep", input: {} })).toMatchObject({ block: true });
		expect(warnings).toHaveBeenCalledWith(expect.stringContaining(trace));
	} finally {
		if (prior === undefined) delete process.env.SIMUL_SPHERES_TRACE;
		else process.env.SIMUL_SPHERES_TRACE = prior;
		warnings.mockRestore();
		await h.emit("session_shutdown");
	}
}));

test("publishes the start rule, filters and refuses tools, then replaces the bridge and narrows", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client");
	fs.mkdirSync(cwd); fs.mkdirSync(other);
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	fs.writeFileSync(file, JSON.stringify({ version: 2, owner: "tools",
		spheres: [{ name: "work", projects_folder: cwd, allow: ["allowed"], deny: ["no-grep"] }, { name: "client", projects_folder: other, deny: ["client-data"] }],
		lists: { closed: { restricted: true, items: ["provider:studio"] }, allowed: { restricted: true, items: ["model:studio/open"] }, "no-grep": { items: ["tool:grep"] }, "client-data": { items: ["tool:read", "skill:publish-*"] } },
	}));
	const h = host(cwd);
	await h.bind();
	const firstAfterRoles = bindings[POLICY_BRIDGE]!.afterRoles;
	try {
		const start = bindings[POLICY_BRIDGE]!;
		expect([start.version, start.cwd, start.state]).toEqual([1, cwd, "applied"]);
		expect(typeof start.binding).toBe("string");
		expect(start.modelAllowed("studio/locked", "studio/locked:low")).toBe(false);
		expect(start.modelAllowed("studio/open", "studio/open@pin:medium")).toBe(true);
		await h.emit("session_start");
		let called = false;
		const job = start.afterRoles(() => {
			expect(settingsRead(h.settings, "modelRoles").value).toMatchObject({ default: "studio/open" });
			called = true;
		});
		expect(called).toBe(true);
		expect(job).toBeInstanceOf(Promise);
		await job;
		expect(h.changes).toEqual([]);
		expect(h.toolChanges).toEqual([["read", "write"]]);
		await checkState(h, "applied");
		await h.emit("before_agent_start");
		expect(h.changes).toEqual(["studio/open"]);
		expect(await h.emit("tool_call", { toolName: "grep", input: {} })).toMatchObject({ block: true, reason: expect.stringContaining("no-grep") });
		expect(await h.emit("tool_call", { toolName: "read", input: { path: touched } })).toMatchObject({ block: true, reason: expect.stringContaining("client-data") });
		expect(h.changes).toEqual(["studio/open", "local/safe"]);
		expect(h.toolChanges).toEqual([["read", "write"], ["write"]]);
		const narrowed = bindings[POLICY_BRIDGE]!;
		expect(narrowed).not.toBe(start);
		expect(narrowed.binding).toBe(start.binding);
		expect(narrowed.afterRoles).toBe(firstAfterRoles);
		expect(narrowed.modelAllowed("studio/open")).toBe(false);
		await checkState(h, "degraded", "needs_restart");
		expect(bindings[POLICY_BRIDGE]?.restart).toEqual([{ item: "skill:publish-*", spheres: ["client"] }]);
		expect(h.settings.overlay["skills.ignoredSkills"]).toBeUndefined();
	} finally { await h.emit("session_shutdown"); }
	expect(bindings[POLICY_BRIDGE]).toBeUndefined();
	const next = host(cwd);
	await next.bind();
	try {
		expect(bindings[POLICY_BRIDGE]?.binding).not.toBeUndefined();
		expect(bindings[POLICY_BRIDGE]?.afterRoles).not.toBe(firstAfterRoles);
		expect(bindings[POLICY_BRIDGE]?.modelAllowed("studio/open")).toBe(true);
	} finally { await next.emit("session_shutdown"); }
}));

test("an edit that sends its input alone narrows the models and tools on its first call", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client");
	fs.mkdirSync(cwd); fs.mkdirSync(other);
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "one\n");
	fs.writeFileSync(file, JSON.stringify({ version: 2, owner: "tools",
		spheres: [{ name: "work", projects_folder: cwd, allow: ["allowed"] }, { name: "client", projects_folder: other, deny: ["client-data"] }],
		lists: { closed: { restricted: true, items: ["provider:studio"] }, allowed: { restricted: true, items: ["model:studio/open"] }, "client-data": { items: ["tool:read"] } },
	}));
	const h = host(cwd);
	await h.bind();
	try {
		await h.emit("session_start");
		await h.emit("before_agent_start");
		expect(h.changes).toEqual(["studio/open"]);
		expect(await h.emit("tool_call", { toolName: "edit", input: { input: `@@:open ${touched}\n@@:find\none\n@@:rep\ntwo\n` } })).toBeUndefined();
		expect(h.changes).toEqual(["studio/open", "local/safe"]);
		expect(h.toolChanges.at(-1)).toEqual(["write", "grep"]);
	} finally { await h.emit("session_shutdown"); }
}));

test("a touch that closes a skill asks for a restart only when the session loaded the skill", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client");
	fs.mkdirSync(cwd); fs.mkdirSync(other);
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: cwd }, { name: "client", projects_folder: other, deny: ["client-skills"] }],
		lists: { "client-skills": { items: ["skill:publish-*"] } },
	}));
	for (const [skills, restart] of [
		[["notes"], undefined],
		[["notes", "publish-site"], [{ item: "skill:publish-*", spheres: ["client"] }]],
	] as const) {
		const h = host(cwd, { skills: [...skills] });
		await h.bind();
		try {
			await h.emit("session_start");
			await h.emit("tool_call", { toolName: "read", input: { path: touched } });
			if (restart) await checkState(h, "degraded", "needs_restart");
			else await checkState(h, "applied");
			expect(bindings[POLICY_BRIDGE]?.restart).toEqual(restart);
		} finally { await h.emit("session_shutdown"); }
	}
}));

test("restart items name the touch that closed each item, and exact skill names match exactly", () => {
	const file = spheresFileFrom({ version: 2,
		spheres: [{ name: "a", projects_folder: "/a" }, { name: "b", projects_folder: "/b" }],
		lists: {
			"open-mail": { items: ["mcp:mail"] }, "open-notes": { items: ["mcp:notes"] },
			servers: { restricted: true, items: ["mcp:mail", "mcp:notes"] }, retired: { items: ["skill:!retired", "skill:draft-*"] },
		},
	}, "/home");
	const touch = (spheres: string[], dropped: string[], added: string[] = []): Touch =>
		({ path: `/${spheres[0]}/x`, via: null, spheres, dropped, added, denySpheres: Object.fromEntries(added.map(l => [l, spheres])), at: 0 });
	const state = { ...startState(["open-mail", "open-notes"], []), touches: [touch(["a"], ["open-notes"]), touch(["b"], ["open-mail"], ["retired"])] };
	expect(restartItems(file, new Set(), state)).toEqual([
		{ item: "mcp:notes", spheres: ["a"] },
		{ item: "skill:!retired", spheres: ["b"] },
		{ item: "skill:draft-*", spheres: ["b"] },
		{ item: "mcp:mail", spheres: ["b"] },
	]);
	expect(restartItems(file, new Set(["mcp:notes"]), state, ["notes", "draft-one"]).map(r => r.item)).toEqual(["skill:draft-*", "mcp:mail"]);
	expect(restartItems(file, new Set(), state, ["!retired"]).map(r => r.item)).toEqual(["mcp:notes", "skill:!retired", "mcp:mail"]);
});

test("a bundle module that failed to bind during a folder move keeps needs_restart after /new", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), bundle = path.join(dir, "bundle");
	fs.mkdirSync(cwd); fs.mkdirSync(bundle);
	fs.writeFileSync(path.join(bundle, "index.ts"), "export default () => {};");
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "work", projects_folder: cwd, bundles: [bundle] }], lists: {} }));
	movingKit = { id: "move-1" };
	const h = host(cwd);
	await h.bind();
	try {
		await h.emit("session_start");
		await checkState(h, "degraded", "needs_restart");
		expect(bindings[POLICY_BRIDGE]?.restart).toBeUndefined();
		const worker = await startWorker(cwd);
		expect(await worker.emit("tool_call", { toolName: "read", input: {} })).toBeUndefined();
		await h.emit("session_switch", { reason: "new" });
		await checkState(h, "degraded", "needs_restart");
	} finally { await h.emit("session_shutdown"); }
}));

for (const failure of ["import", "factory"]) for (const moving of [false, true])
	test(`a bundle module with a failed ${failure} leaves no registration (${moving ? "folder move: the others stay" : "failed startup: none stays"})`, () => scratch(async (dir, file) => {
		const cwd = path.join(dir, "work");
		fs.mkdirSync(cwd);
		const bundle = (name: string, end = "") => {
			const root = path.join(dir, name), module = path.join(root, "index.ts");
			fs.mkdirSync(root);
			fs.writeFileSync(module, `export default pi => {
				pi.registerCommand("${name}", { handler() {} });
				pi.registerProvider("${name}", {});
				pi.on("tool_call", () => ({ from: "${name}" }));
				pi.on("bundle_event", () => "${name}");
				${end}
			};`);
			return { root, module };
		};
		const good = bundle("a-good"), bad = bundle("b-bad", 'throw new Error("factory failed");');
		fixtureModules.add(good.module);
		if (failure === "factory") fixtureModules.add(bad.module);
		fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "work", projects_folder: cwd, bundles: [good.root, bad.root] }], lists: {} }));
		if (moving) movingKit = { id: "move-1" };
		const h = host(cwd);
		const runtime = { pendingProviderRegistrations: ["existing"] };
		// Exercise both host layouts. omp consumes this queue when the extension returns.
		Object.assign(h.pi, failure === "factory" ? { binding: { runtime } } : { runtime }, {
			registerProvider(name: string) { runtime.pendingProviderRegistrations.push(name); },
		});
		await h.bind();
		try {
			expect(runtime.pendingProviderRegistrations).toEqual(moving ? ["existing", "a-good"] : ["existing"]);
			await h.emit("session_start");
			expect(h.warnings).toContainEqual(expect.stringContaining(bad.module));
			expect(h.commands).toEqual(moving ? ["a-good"] : []);
			expect(await h.emit("tool_call", { toolName: "read", input: {} })).toEqual(moving ? { from: "a-good" } : undefined);
			expect(await h.emit("bundle_event")).toBe(moving ? "a-good" : undefined);
			await h.emit("before_agent_start");
			if (moving) await checkState(h, "degraded", "needs_restart");
			else await checkState(h, "unavailable", "plan_failed");
		} finally { await h.emit("session_shutdown"); }
	}));

/** The task record omp keeps for an ovnfs checkout, in a scratch worktrees dir. */
function taskRecord(dir: string, checkout: string) {
	worktreesRoot = path.join(dir, "wt");
	const record = path.join(worktreesRoot, "t00c4f3a1b2d9e8f7");
	fs.mkdirSync(record, { recursive: true });
	fs.writeFileSync(path.join(record, ".omp-ovnfs-checkout.json"), JSON.stringify({ command: "ovnfs", checkout }));
}

test("an isolated task starts under the denies its parent's touches added", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client"), copy = path.join(dir, "checkouts", "omp-s-ae5e40");
	for (const folder of [cwd, other, copy]) fs.mkdirSync(folder, { recursive: true });
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	taskRecord(dir, "omp-s-ae5e40");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: cwd }, { name: "client", projects_folder: other, deny: ["no-grep"] }],
		lists: { "no-grep": { items: ["tool:grep"] } },
	}));
	const parent = host(cwd);
	await parent.bind();
	try {
		await parent.emit("session_start");
		await parent.emit("tool_call", { toolName: "read", input: { path: touched } });
		const child = host(copy, { child: true, settingsCwd: cwd });
		await child.bind();
		await child.emit("session_start");
		expect(await child.emit("tool_call", { toolName: "grep", input: {} })).toMatchObject({ block: true });
		const worker = await startWorker(copy, cwd);
		expect(await worker.emit("tool_call", { toolName: "grep", input: {} })).toMatchObject({ block: true });
	} finally {
		worktreesRoot = "/no-task-copies";
		await parent.emit("session_shutdown");
	}
}));

test("a normal subagent of a session started in a kept task checkout still narrows its parent", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "checkouts", "omp-s-ae5e40"), other = path.join(dir, "client");
	for (const folder of [cwd, other]) fs.mkdirSync(folder, { recursive: true });
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	taskRecord(dir, "omp-s-ae5e40");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "client", projects_folder: other, deny: ["no-write"] }],
		lists: { "no-write": { items: ["tool:write"] } },
	}));
	const parent = host(cwd);
	await parent.bind();
	try {
		await parent.emit("session_start");
		const child = host(cwd, { child: true });
		await child.bind();
		await child.emit("session_start");
		await child.emit("tool_call", { toolName: "read", input: { path: touched } });
		expect(await parent.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
	} finally {
		worktreesRoot = "/no-task-copies";
		await parent.emit("session_shutdown");
	}
}));

for (const [change, edit] of [
	["emptied list", (file: string, doc: Raw) => fs.writeFileSync(file, JSON.stringify({ ...doc, lists: { "no-write": { items: [] } } }))],
	["broken file", (file: string) => fs.writeFileSync(file, "{")],
	["removed file", (file: string) => fs.rmSync(file)],
] as const) test(`an isolated task keeps its parent's denies after an edit of the spheres file: ${change}`, () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), copy = path.join(dir, "checkouts", "omp-s-ae5e40");
	for (const folder of [cwd, copy]) fs.mkdirSync(folder, { recursive: true });
	taskRecord(dir, "omp-s-ae5e40");
	const doc = { version: 2, spheres: [{ name: "work", projects_folder: cwd, deny: ["no-write"] }], lists: { "no-write": { items: ["tool:write"] } } };
	fs.writeFileSync(file, JSON.stringify(doc));
	const parent = host(cwd);
	await parent.bind();
	try {
		await parent.emit("session_start");
		edit(file, doc);
		const child = host(copy, { child: true, settingsCwd: cwd });
		await child.bind();
		await child.emit("session_start");
		expect(await child.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
		const worker = await startWorker(copy, cwd);
		expect(await worker.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
	} finally {
		worktreesRoot = "/no-task-copies";
		await parent.emit("session_shutdown");
	}
}));

test("an isolated task cannot start a subagent on a model the tree denies", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), copy = path.join(dir, "checkouts", "omp-s-ae5e40");
	for (const folder of [cwd, copy]) fs.mkdirSync(folder, { recursive: true });
	taskRecord(dir, "omp-s-ae5e40");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: cwd, deny: ["no-model"] }],
		lists: { "no-model": { items: ["model:studio/locked"] } },
	}));
	const parent = host(cwd);
	await parent.bind();
	try {
		await parent.emit("session_start");
		const child = host(copy, { child: true, settingsCwd: cwd });
		await child.bind();
		await child.emit("session_start");
		expect(await child.emit("before_subagent_spawn", { patterns: ["studio/locked", "studio/open"], agent: "pinned" })).toEqual({ model: "studio/open" });
	} finally {
		worktreesRoot = "/no-task-copies";
		await parent.emit("session_shutdown");
	}
}));

test("an ACP session joins again the tree that a new first session starts", () => scratch(async (dir, file) => {
	const work = path.join(dir, "work"), sec = path.join(dir, "sec");
	fs.mkdirSync(work); fs.mkdirSync(sec);
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "sec", projects_folder: sec, deny: ["no-sec"] }],
		lists: { "no-sec": { items: ["tool:write", "model:studio/locked"] } },
	}));
	const realArgv = process.argv;
	process.argv = [...realArgv.slice(0, 2), "acp"];
	// omp's `pi.pi.settings` is one object for every session of the process.
	const first = host(work, { id: "acp:1" }), next = host(work, { id: "acp:3", root: first.settings });
	try {
		await first.bind();
		await first.emit("session_start");
		const other = host(sec, { id: "acp:2", root: first.settings });
		await other.bind();
		await other.emit("session_start");
		await first.emit("session_shutdown");
		await next.bind();
		await next.emit("session_start");
		await other.pi.setModel({ provider: "studio", id: "locked" });
		await other.emit("before_agent_start");
		expect(other.changes.at(-1)).toBe("studio/open");
		expect(await other.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
	} finally {
		process.argv = realArgv;
		await next.emit("session_shutdown");
	}
}));

test("/new in either ACP session keeps the denies of the other open session's folder", () => scratch(async (dir, file) => {
	const work = path.join(dir, "work"), sec = path.join(dir, "sec");
	fs.mkdirSync(work); fs.mkdirSync(sec);
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [], projects: { [sec]: { deny: ["no-sec"] } }, lists: { "no-sec": { items: ["tool:write"] } } }));
	const realArgv = process.argv;
	process.argv = [...realArgv.slice(0, 2), "acp"];
	const first = host(work, { id: "acp:1" }), other = host(sec, { id: "acp:2", root: first.settings });
	try {
		for (const h of [first, other]) {
			await h.bind();
			await h.emit("session_start");
		}
		for (const h of [first, other]) {
			await h.emit("session_switch", { reason: "new" });
			for (const open of [first, other]) expect(await open.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
		}
		await other.emit("session_shutdown");
		await first.emit("session_switch", { reason: "new" });
		expect(await first.emit("tool_call", { toolName: "write", input: {} })).toBeUndefined();
	} finally {
		process.argv = realArgv;
		await first.emit("session_shutdown");
	}
}));

test("an ACP session hears nothing about a project bundle that the first session's sphere supplies", () => scratch(async (dir, file) => {
	const work = path.join(dir, "work"), project = path.join(dir, "project"), shared = path.join(dir, "shared");
	for (const folder of [work, project, shared]) fs.mkdirSync(folder);
	const module = path.join(shared, "index.ts");
	fs.writeFileSync(module, 'export default pi => pi.registerCommand("shared", { handler() {} });');
	fixtureModules.add(module);
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: work, bundles: [shared] }],
		projects: { [project]: { bundles: [shared] } }, lists: {},
	}));
	const realArgv = process.argv;
	process.argv = [...realArgv.slice(0, 2), "acp"];
	const first = host(work, { id: "acp:1" }), other = host(project, { id: "acp:2", root: first.settings });
	try {
		for (const h of [first, other]) {
			await h.bind();
			await h.emit("session_start");
		}
		expect(other.commands).toEqual(["shared"]);
		expect(await other.emit("before_agent_start")).toBeUndefined();
	} finally {
		process.argv = realArgv;
		await first.emit("session_shutdown");
	}
}));

// omp 19.8 with ovnfs: the copy is a checkout outside the worktrees dir, and the settings stay the parent's.
test("an isolated task in an ovnfs checkout takes the parent folder's denies and its touches stay its own", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client"), copy = path.join(dir, "checkouts", "omp-s-ae5e40");
	for (const folder of [cwd, other, copy]) fs.mkdirSync(folder, { recursive: true });
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	worktreesRoot = path.join(dir, "wt");
	const record = path.join(worktreesRoot, "t00c4f3a1b2d9e8f7");
	fs.mkdirSync(record, { recursive: true });
	fs.writeFileSync(path.join(record, ".omp-ovnfs-checkout.json"), JSON.stringify({ command: "ovnfs", checkout: "omp-s-ae5e40" }));
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: cwd, deny: ["no-grep"] }, { name: "client", projects_folder: other, deny: ["no-write"] }],
		lists: { "no-grep": { items: ["tool:grep"] }, "no-write": { items: ["tool:write"] } },
	}));
	const parent = host(cwd);
	await parent.bind();
	try {
		await parent.emit("session_start");
		const child = host(copy, { child: true, settingsCwd: cwd });
		await child.bind();
		await child.emit("session_start");
		expect(await child.emit("tool_call", { toolName: "grep", input: {} })).toMatchObject({ block: true });
		await child.emit("tool_call", { toolName: "read", input: { path: touched } });
		expect(await parent.emit("tool_call", { toolName: "write", input: { path: path.join(cwd, "new.txt"), content: "" } })).toBeUndefined();
		// A deny added after the parent started: only the task's own plan holds it.
		const policy = JSON.parse(fs.readFileSync(file, "utf8"));
		policy.lists["no-find"] = { items: ["tool:find"] };
		policy.spheres[0].deny.push("no-find");
		fs.writeFileSync(file, JSON.stringify(policy));
		const later = host(copy, { child: true, settingsCwd: cwd });
		await later.bind();
		await later.emit("session_start");
		expect(await later.emit("tool_call", { toolName: "find", input: {} })).toMatchObject({ block: true });
		expect(await child.emit("tool_call", { toolName: "find", input: {} })).toBeUndefined();
	} finally {
		worktreesRoot = "/no-task-copies";
		await parent.emit("session_shutdown");
	}
}));

for (const inherited of [false, true]) test(`ACP excludes project-only commands and roots but keeps project denies (${inherited ? "inherited sphere bundle" : "no spheres"})`, () => scratch(async (dir, file) => {
	const work = path.join(dir, "work"), a = path.join(work, "a"), b = path.join(work, "b");
	for (const folder of [a, b]) fs.mkdirSync(folder, { recursive: true });
	const bundle = (name: string) => {
		const root = path.join(dir, name), module = path.join(root, "index.ts");
		fs.mkdirSync(path.join(root, "skills"), { recursive: true });
		fs.writeFileSync(module, `export default pi => pi.registerCommand("${name}", { handler() {} });`);
		fixtureModules.add(module);
		return root;
	};
	const local = bundle("project-only"), shared = inherited ? [bundle("shared")] : [];
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: inherited ? [{ name: "work", projects_folder: work, also_use: ["common"] }, { name: "common", bundles: shared }] : [],
		projects: { [a]: { bundles: [local, ...shared], deny: ["no-write"] } },
		lists: { "no-write": { items: ["tool:write"] } },
	}));
	const realArgv = process.argv;
	process.argv = [...realArgv.slice(0, 2), ...(inherited ? ["--mode", "acp"] : ["acp"])];
	const first = host(a, { id: "acp:1" });
	try {
		const sibling = host(b, { id: "acp:2", root: first.settings });
		const same = host(a, { id: "acp:3", root: first.settings });
		for (const h of [first, sibling, same]) {
			await h.bind();
			await h.emit("session_start");
			expect(h.commands).toEqual(inherited ? ["shared"] : []);
			expect(await h.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
			const notice = await h.emit("before_agent_start");
			if (h === sibling) expect(notice).toBeUndefined();
			else expect(notice).toMatchObject({ message: { display: true, content: expect.stringContaining("Use in project") } });
		}
		expect(injectedRoots).toEqual(shared);
		expect(first.settings.overlay.extensions ?? []).toEqual(shared);
		expect(first.settings.overlay["skills.customDirectories"] ?? []).not.toContain(path.join(local, "skills"));
		expect(readWorkerStartup()?.modules).toEqual(shared.map(root => path.join(root, "index.ts")));
	} finally {
		process.argv = realArgv;
		await first.emit("session_shutdown");
	}
}));

// An ACP host opens sessions of several folders in one process. omp names each `acp:<session id>`.
for (const argv of [["acp"], ["--mode", "acp"]]) test(`omp ${argv.join(" ")}: a session of another folder joins like a touch, and each session hears what stays open`, () => scratch(async (dir, file) => {
	const work = path.join(dir, "work"), sec = path.join(dir, "sec");
	fs.mkdirSync(work); fs.mkdirSync(sec);
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: work, deny: ["no-work"] }, { name: "sec", projects_folder: sec, deny: ["no-sec"] }],
		lists: { "no-work": { items: ["skill:w"] }, "no-sec": { items: ["tool:write", "model:studio/locked", "skill:s"] } },
	}));
	const realArgv = process.argv;
	process.argv = [...realArgv.slice(0, 2), ...argv];
	type Notice = { message?: { content: string; display: boolean } } | undefined;
	const call = (h: ReturnType<typeof host>, toolName: string) => h.emit("tool_call", { toolName, input: {} });
	const notice = async (h: ReturnType<typeof host>) => (await h.emit("before_agent_start") as Notice)?.message;
	const first = host(work, { id: "acp:1" });
	try {
		await first.bind();
		await first.emit("session_start");
		expect([bindings[POLICY_BRIDGE]?.state, bindings[POLICY_BRIDGE]?.reason]).toEqual(["degraded", "deny_skipped"]);
		const told = await notice(first);
		expect([told?.display, told?.content.includes("skill:w"), told?.content.includes("skill:s")]).toEqual([true, true, false]);
		expect(await notice(first)).toBeUndefined();

		// The same folder: the settings writes reach its clone, and nothing changes.
		const same = host(work, { id: "acp:2" });
		await same.bind();
		await same.emit("session_start");
		expect(await notice(same)).toBeUndefined();
		expect(await call(first, "write")).toBeUndefined();

		// Its own settings are a clone that the tree's writes do not reach, as in omp.
		const other = host(sec, { id: "acp:3", root: first.settings });
		await other.bind();
		await other.emit("session_start");
		for (const h of [other, first, same]) expect(await call(h, "write")).toMatchObject({ block: true });
		expect(other.changes).toEqual(["studio/open"]);
		expect(readWorkerStartup()?.tools?.deny).toContain("no-sec");
		const heard = await notice(other);
		expect([heard?.content.includes("skill:s"), heard?.content.includes("skill:w")]).toEqual([true, false]);
		expect([bindings[POLICY_BRIDGE]?.state, bindings[POLICY_BRIDGE]?.reason]).toEqual(["degraded", "deny_skipped"]);
	} finally {
		process.argv = realArgv;
		await first.emit("session_shutdown");
	}
}));

test("a subagent in another folder joins that folder, and one outside an ACP host hears nothing", () => scratch(async (dir, file) => {
	const work = path.join(dir, "work"), sec = path.join(dir, "sec");
	fs.mkdirSync(work); fs.mkdirSync(sec);
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "sec", projects_folder: sec, deny: ["no-sec"] }],
		lists: { "no-sec": { items: ["tool:write", "skill:s"] } },
	}));
	const parent = host(work);
	try {
		await parent.bind();
		await parent.emit("session_start");
		const same = host(work, { child: true });
		await same.bind();
		await same.emit("session_start");
		expect(await parent.emit("tool_call", { toolName: "write", input: {} })).toBeUndefined();
		const away = host(sec, { child: true, id: "away" });
		await away.bind();
		await away.emit("session_start");
		expect(await parent.emit("tool_call", { toolName: "write", input: {} })).toMatchObject({ block: true });
		expect(await away.emit("before_agent_start")).toBeUndefined();
		// As after any touch: the skill loaded at startup, and no ACP session is here to skip a deny.
		expect([bindings[POLICY_BRIDGE]?.state, bindings[POLICY_BRIDGE]?.reason]).toEqual(["degraded", "needs_restart"]);
	} finally {
		await parent.emit("session_shutdown");
	}
}));

test("running and new workers follow parent narrowing but worker touches do not narrow", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client");
	fs.mkdirSync(cwd); fs.mkdirSync(other);
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "work", projects_folder: cwd, deny: ["no-grep"] }, { name: "client", projects_folder: other, deny: ["no-read"] }],
		lists: { "no-grep": { items: ["tool:grep"] }, "no-read": { items: ["tool:read"] } },
	}));
	const parent = host(cwd);
	const snapshotPath = workerStartupPath();
	const dead = Bun.spawn(["true"]);
	expect(await dead.exited).toBe(0);
	const abandoned = path.join(path.dirname(snapshotPath), `${dead.pid}-Abandoned.json`);
	fs.mkdirSync(path.dirname(snapshotPath), { mode: 0o700, recursive: true });
	fs.writeFileSync(snapshotPath, '{"key":"stale","state":{"status":"no spheres file"}}', { mode: 0o600 });
	fs.writeFileSync(abandoned, "old", { mode: 0o600 });
	await parent.bind();
	try {
		expect(fs.existsSync(abandoned)).toBe(false);
		expect(readWorkerStartup()?.status).toBe("applied");
		const snapshotCache = {};
		const before = readWorkerStartup(snapshotCache);
		expect(readWorkerStartup(snapshotCache)).toBe(before);
		await parent.emit("session_start");
		const early = await startWorker(other);
		expect(early.toolChanges).toEqual([["read", "write"]]);
		expect(await early.emit("tool_call", { toolName: "grep", input: {} })).toMatchObject({ block: true, reason: expect.stringContaining("no-grep") });
		expect(await early.emit("tool_call", { toolName: "read", input: { path: touched } })).toBeUndefined();
		expect(await parent.emit("tool_call", { toolName: "read", input: { path: touched } })).toMatchObject({ block: true });
		const snapshot = workerStartupPath();
		expect(readWorkerStartup(snapshotCache)?.tools?.deny).toEqual(["no-grep", "no-read"]);
		expect(fs.statSync(path.dirname(snapshot)).mode & 0o777).toBe(0o700);
		expect(fs.statSync(snapshot).mode & 0o777).toBe(0o600);
		expect(path.basename(snapshot)).toMatch(new RegExp(`^${process.pid}-[A-Za-z0-9]+\\.json$`));
		const moduleURL = new URL("../extension/worker-startup.ts", import.meta.url).href;
		const source = URL.createObjectURL(new Blob([`
			import { readWorkerStartup } from ${JSON.stringify(moduleURL)};
			process.env.HOME = ${JSON.stringify(dir)};
			postMessage(readWorkerStartup()?.tools?.deny ?? []);
		`], { type: "application/javascript" }));
		const worker = new Worker(source);
		try {
			const { promise, resolve, reject } = Promise.withResolvers<unknown>();
			worker.onmessage = event => resolve(event.data);
			worker.onerror = reject;
			expect(await promise).toEqual(["no-grep", "no-read"]);
		} finally {
			worker.terminate();
			URL.revokeObjectURL(source);
		}
		const late = await startWorker(other);
		expect(late.toolChanges).toEqual([["write"]]);
		expect(await late.emit("tool_call", { toolName: "read", input: { path: touched } })).toMatchObject({ block: true, reason: expect.stringContaining("no-read") });
		expect(await early.emit("tool_call", { toolName: "read", input: { path: touched } })).toMatchObject({ block: true, reason: expect.stringContaining("no-read") });
		expect(early.toolChanges).toEqual([["read", "write"], ["write"]]);
		const valid = fs.readFileSync(snapshot, "utf8");
		const foreign = { ...JSON.parse(valid), key: "foreign-process" };
		fs.writeFileSync(snapshot, JSON.stringify(foreign));
		expect(readWorkerStartup()).toBeUndefined();
		fs.writeFileSync(snapshot, valid);
		fs.renameSync(snapshot, `${snapshot}.real`);
		fs.symlinkSync(`${snapshot}.real`, snapshot);
		expect(readWorkerStartup()).toBeUndefined();
		fs.unlinkSync(snapshot);
		fs.renameSync(`${snapshot}.real`, snapshot);
		fs.chmodSync(path.dirname(snapshot), 0o770);
		expect(readWorkerStartup()).toBeUndefined();
		fs.chmodSync(path.dirname(snapshot), 0o700);
		fs.chmodSync(snapshot, 0o644);
		const unavailable = await startWorker(other);
		expect(unavailable.toolChanges).toEqual([[]]);
		expect(await unavailable.emit("tool_call", { toolName: "read", input: { path: touched } })).toEqual({
			block: true, reason: "simul-spheres: the worker tool policy is unavailable",
		});
	} finally { await parent.emit("session_shutdown"); }
	expect(fs.existsSync(workerStartupPath())).toBe(false);
}));

test("running and new workers block tools after a touch cannot publish the narrowed policy", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client");
	fs.mkdirSync(cwd); fs.mkdirSync(other);
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "client", projects_folder: other, deny: ["no-read"] }],
		lists: { "no-read": { items: ["tool:read"] } },
	}));
	const parent = host(cwd);
	const workers = path.dirname(workerStartupPath());
	const snapshot = workerStartupPath();
	await parent.bind();
	try {
		await parent.emit("session_start");
		const early = await startWorker(cwd);
		expect(await early.emit("tool_call", { toolName: "read", input: {} })).toBeUndefined();
		const original = fs.readFileSync(snapshot, "utf8");
		fs.chmodSync(workers, 0o755);
		expect(await parent.emit("tool_call", { toolName: "read", input: { path: touched } })).toMatchObject({
			block: true, reason: expect.stringContaining("no-read"),
		});
		expect(parent.warnings).toContainEqual(expect.stringContaining("cannot publish worker startup snapshot"));
		const call = async (worker: ReturnType<typeof host>) => ({
			result: await worker.emit("tool_call", { toolName: "read", input: {} }),
			changes: worker.toolChanges,
		});
		const results = [await call(early), await call(await startWorker(cwd))];
		fs.chmodSync(workers, 0o700);
		expect(fs.readFileSync(snapshot, "utf8")).toBe(original);
		results.push(await call(await startWorker(cwd)));
		const closed = { result: { block: true, reason: "simul-spheres: the worker tool policy is unavailable" }, changes: [[]] };
		expect(results).toEqual([closed, closed, closed]);
	} finally {
		fs.chmodSync(workers, 0o700);
		await parent.emit("session_shutdown");
	}
}));

test("a worker checks the policy again after changing its active tools", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), first = path.join(dir, "first"), second = path.join(dir, "second");
	fs.mkdirSync(cwd); fs.mkdirSync(first); fs.mkdirSync(second);
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "first", projects_folder: first, deny: ["no-grep"] }, { name: "second", projects_folder: second, deny: ["no-read"] }],
		lists: { "no-grep": { items: ["tool:grep"] }, "no-read": { items: ["tool:read"] } },
	}));
	const parent = host(cwd);
	await parent.bind();
	try {
		await parent.emit("session_start");
		const worker = await startWorker(cwd);
		await parent.emit("tool_call", { toolName: "read", input: { path: first } });
		const setActiveTools = worker.pi.setActiveTools;
		worker.pi.setActiveTools = async names => {
			worker.pi.setActiveTools = setActiveTools;
			await setActiveTools(names);
			await parent.emit("tool_call", { toolName: "read", input: { path: second } });
		};
		expect(await worker.emit("tool_call", { toolName: "read", input: {} })).toMatchObject({
			block: true, reason: expect.stringContaining("no-read"),
		});
		expect(worker.toolChanges).toEqual([["read", "write"], ["write"]]);
	} finally { await parent.emit("session_shutdown"); }
}));

test("a worker ignores modules and tools in a failed startup snapshot", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, "{");
	const parent = host(dir);
	await parent.bind();
	try {
		const snapshot = workerStartupPath();
		const doc = JSON.parse(fs.readFileSync(snapshot, "utf8"));
		expect(doc.state.status).toBe("failed");
		doc.state.modules = ["not-a-bundle.ts"];
		doc.state.tools = { lists: { "no-read": { items: ["tool:read"], restricted: true } }, allow: [], deny: [] };
		fs.writeFileSync(snapshot, JSON.stringify(doc));
		const worker = await startWorker(dir);
		expect(worker.toolChanges).toEqual([]);
		expect(await worker.emit("tool_call", { toolName: "read", input: {} })).toBeUndefined();
	} finally { await parent.emit("session_shutdown"); }
}));

test("an isolated worker without a snapshot or spheres file keeps its tools", () => scratch(async (dir) => {
	worktreesRoot = path.join(dir, "copies");
	const cwd = path.join(worktreesRoot, "tabc", "m");
	fs.mkdirSync(cwd, { recursive: true });
	delete process.env.SIMUL_SPHERES_STARTUP;
	const child = host(cwd, { child: true, settingsCwd: dir });
	const actual = { ...workerThreads };
	mock.module("node:worker_threads", () => ({ ...actual, isMainThread: false }));
	try {
		await child.bind();
		await child.emit("session_start");
		expect(child.toolChanges).toEqual([]);
		expect(await child.emit("tool_call", { toolName: "grep", input: {} })).toBeUndefined();
	} finally {
		worktreesRoot = "/no-task-copies";
		mock.module("node:worker_threads", () => actual);
	}
}));

test("a Kata link inside the checkout applies its sphere at startup", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work");
	fs.mkdirSync(cwd);
	fs.writeFileSync(path.join(cwd, "kata-project.toml"), '[project]\nname = "client"\n');
	fs.symlinkSync("kata-project.toml", path.join(cwd, ".kata.toml"));
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "client", auto_adds: [{ kind: "marker", value: "kata:client" }], deny: ["no-read"] }],
		lists: { "no-read": { items: ["tool:read"] } },
	}));
	const h = host(cwd);
	await h.bind();
	try {
		await h.emit("session_start");
		expect(h.toolChanges).toEqual([["write", "grep"]]);
		expect((await h.report()).policy).toMatchObject({ deny: { start: ["no-read"], now: ["no-read"] } });
	} finally { await h.emit("session_shutdown"); }
}));

test("a file touch finds its folder marker and /why reports tool-only narrowing", () => scratch(async (dir, file) => {
	const cwd = path.join(dir, "work"), other = path.join(dir, "client");
	fs.mkdirSync(cwd); fs.mkdirSync(other);
	const touched = path.join(other, "input.txt");
	fs.writeFileSync(touched, "");
	fs.writeFileSync(path.join(other, "project.marker"), "");
	fs.writeFileSync(file, JSON.stringify({ version: 2,
		spheres: [{ name: "client", projects_folder: null, auto_adds: [{ kind: "marker", value: "project.marker" }], deny: ["no-read"] }],
		lists: { "no-read": { items: ["tool:read"] } },
	}));
	const h = host(cwd);
	await h.bind();
	try {
		await h.emit("session_start");
		expect(await h.emit("tool_call", { toolName: "read", input: { path: touched } })).toMatchObject({ block: true, reason: expect.stringContaining("no-read") });
		const report = await h.report();
		expect(isReport(report)).toBe(true);
		expect(report.policy).toMatchObject({
			modelPolicy: false, deny: { start: [], now: ["no-read"] },
			touches: [{ path: touched, spheres: ["client"], dropped: [], added: ["no-read"] }],
		});
		expect(whyText(report, dir)).toContain("added deny no-read");
		expect(h.toolChanges).toEqual([["write", "grep"]]);
	} finally { await h.emit("session_shutdown"); }
}));

for (const [reason, state, input] of [
	[undefined, "not_configured", null],
	["wrong_version", "unavailable", { version: 3, spheres: [] }],
	["invalid_file", "unavailable", "{"],
	["deny_skipped", "degraded", { version: 2, spheres: [], lists: { bad: { restricted: true, items: ["mcp:b*"] } } }],
] as const) test(`the bridge and /why agree: ${reason ?? state}`, () => scratch(async (dir, file) => {
	if (input !== null) fs.writeFileSync(file, typeof input === "string" ? input : JSON.stringify(input));
	const h = host(dir);
	await h.bind();
	try { await h.emit("session_start"); await checkState(h, state, reason); }
	finally { await h.emit("session_shutdown"); }
}));

test("a loaded extension keeps deny_skipped even when start-only settings change", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["x"] }], lists: { x: { items: ["extension:runner"] } } }));
	const h = host(dir, { loaded: true });
	await h.bind();
	try {
		await h.emit("session_start");
		await checkState(h, "degraded", "deny_skipped");
		expect(h.settings.overlay.disabledExtensions).toEqual(["extension-module:runner"]);
	} finally { await h.emit("session_shutdown"); }
}));

for (const flag of ["-e", "--extension", "--hook", "--trusted-extension"])
	test(`${flag}: an explicit hook-only module degrades the policy`, () => scratch(async (dir, file) => {
	const hook = path.join(dir, "hooks-only.ts");
	fs.writeFileSync(hook, 'export default pi => pi.on("session_start", () => {});');
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["x"] }], lists: { x: { items: ["extension:hooks-only"] } } }));
	const h = host(dir);
	const n = process.argv.length;
	if (flag === "-e") process.argv.push(flag, hook);
	else process.argv.push(`${flag}=${hook}`);
	try { await h.bind(); }
	finally { process.argv.length = n; }
	try {
		await h.emit("session_start");
		await checkState(h, "degraded", "deny_skipped");
	} finally { await h.emit("session_shutdown"); }
}));

test("the bridge and session policy match the same IDs and thinking suffixes", () => scratch(async (dir, file) => {
	const raw = { version: 2, spheres: [{ name: "work", projects_folder: dir, deny: ["closed"] }],
		lists: { closed: { items: ["model:openrouter/vendor/model@rev", "model:openrouter/vendor/other@rev@anthropic", "model:fixture/glm:max"] } } };
	fs.writeFileSync(file, JSON.stringify(raw));
	const rule = planPolicy({ spheresFile: spheresFileFrom(raw, dir), allow: [], deny: ["closed"], read: () => undefined });
	const h = host(dir);
	await h.bind();
	try {
		const bridge = bindings[POLICY_BRIDGE]!;
		for (const [plain, routed, allowed] of [
			["openrouter/vendor/model@rev", "openrouter/vendor/model@rev@anthropic", false],
			["openrouter/vendor/model@rev@anthropic", undefined, true],
			["openrouter/vendor/other@rev", "openrouter/vendor/other@rev@anthropic:low", false],
			["openrouter/vendor/other@rev", "openrouter/vendor/other@rev@google", true],
			["fixture/glm:max", undefined, false],
			["fixture/glm:low", "fixture/glm:low", false],
		] as const) {
			expect(modelAllowed({ plain, routed: routed ?? plain }, rule)).toBe(allowed);
			expect(bridge.modelAllowed(plain, routed)).toBe(allowed);
		}
	} finally { await h.emit("session_shutdown"); }
}));

test("session_start rewrites roles, then runs and awaits queued jobs in order", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["closed"] }],
		lists: { closed: { items: ["model:studio/locked"] } } }));
	const h = host(dir);
	await h.bind();
	const entered = Promise.withResolvers<void>(), release = Promise.withResolvers<void>();
	const calls: string[] = [];
	let rewrittenRoles: unknown;
	try {
		const bridge = bindings[POLICY_BRIDGE]!;
		expect(bridge.afterRoles(async () => {
			rewrittenRoles = settingsRead(h.settings, "modelRoles").value;
			calls.push("first");
			entered.resolve();
			await release.promise;
			calls.push("finished");
		})).toBeUndefined();
		expect(bridge.afterRoles(() => { calls.push("second"); })).toBeUndefined();
		expect(calls).toEqual([]);
		let returned = false;
		const start = h.emit("session_start").then(() => { returned = true; });
		await entered.promise;
		expect(rewrittenRoles).toMatchObject({ default: "studio/open" });
		expect(calls).toEqual(["first"]);
		expect(returned).toBe(false);
		release.resolve();
		await start;
		expect(calls).toEqual(["first", "finished", "second"]);
	} finally {
		release.resolve();
		await h.emit("session_shutdown");
	}
}));

test("startup logs job errors and still runs later jobs", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["closed"] }],
		lists: { closed: { items: ["model:studio/locked"] } } }));
	const h = host(dir);
	await h.bind();
	try {
		const bridge = bindings[POLICY_BRIDGE]!;
		let later = false;
		bridge.afterRoles(async () => { throw new Error("queued job failed"); });
		bridge.afterRoles(() => { later = true; });
		await h.emit("session_start");
		expect(later).toBe(true);
		await bridge.afterRoles(() => { throw new Error("immediate job failed"); });
		expect(h.warnings).toEqual([
			expect.stringContaining("queued job failed"), expect.stringContaining("immediate job failed"),
		]);
	} finally { await h.emit("session_shutdown"); }
}));

test("a failed session start still runs the queued jobs", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["closed"] }],
		lists: { closed: { items: ["model:studio/locked"] } } }));
	const h = host(dir);
	await h.bind();
	try {
		const bridge = bindings[POLICY_BRIDGE]!;
		let called = false;
		expect(bridge.afterRoles(() => { called = true; })).toBeUndefined();
		fault = "session_start";
		await expect(h.emit("session_start")).rejects.toThrow("session start failed");
		expect(called).toBe(true);
	} finally { await h.emit("session_shutdown"); }
}));

for (const configured of [false, true])
	test(`afterRoles runs at once with no model rules (file: ${configured})`, () => scratch(async (dir, file) => {
		if (configured) fs.writeFileSync(file, '{"version":2,"spheres":[],"lists":{"tools":{"items":["tool:grep"],"restricted":true}}}');
		const h = host(dir);
		await h.bind();
		try {
			const bridge = bindings[POLICY_BRIDGE]!;
			let called = false;
			const job = bridge.afterRoles(() => { called = true; });
			expect(called).toBe(true);
			expect(job).toBeInstanceOf(Promise);
			await job;
			expect(bridge.state).toBe(configured ? "applied" : "not_configured");
		} finally { await h.emit("session_shutdown"); }
	}));

test("shutdown before session start drops jobs and closes the old bridge", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["closed"] }],
		lists: { closed: { items: ["model:studio/locked"] } } }));
	const h = host(dir);
	await h.bind();
	const bridge = bindings[POLICY_BRIDGE]!;
	const calls: string[] = [];
	expect(bridge.afterRoles(() => { calls.push("queued"); })).toBeUndefined();
	await h.emit("session_shutdown");
	expect(bridge.afterRoles(() => { calls.push("after shutdown"); })).toBeUndefined();
	const next = host(dir);
	await next.bind();
	try {
		await h.emit("session_start");
		await next.emit("session_start");
		expect(calls).toEqual([]);
	} finally { await next.emit("session_shutdown"); }
}));

test("shutdown restores the worker environment before a later task starts", () => scratch(async (dir, file) => {
	delete process.env.SIMUL_SPHERES_STARTUP;
	delete process.env.SIMUL_SPHERES_MODULES;
	fs.writeFileSync(file, '{"version":2,"spheres":[]}');
	const parent = host(dir);
	await parent.bind();
	await parent.emit("session_shutdown");
	expect(process.env.SIMUL_SPHERES_STARTUP).toBeUndefined();
	expect(process.env.SIMUL_SPHERES_MODULES).toBeUndefined();

	process.env.SIMUL_SPHERES_STARTUP = "applied";
	process.env.SIMUL_SPHERES_MODULES = '["outer.ts"]';
	fs.unlinkSync(file);
	const next = host(dir);
	await next.bind();
	await next.emit("session_shutdown");
	expect(process.env.SIMUL_SPHERES_STARTUP).toBe("applied");
	expect(process.env.SIMUL_SPHERES_MODULES).toBe('["outer.ts"]');
}));

test("a non-array deny on the start sphere degrades the policy", () => scratch(async (dir, file) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: "x" }], lists: { x: { items: ["tool:grep"] } } }));
	const h = host(dir);
	await h.bind();
	try { await h.emit("session_start"); await checkState(h, "degraded", "deny_skipped"); }
	finally { await h.emit("session_shutdown"); }
}));

for (const reason of ["plan_failed", "rewrite_failed", "rollback_failed"] as const)
	test(`the bridge and /why agree after ${reason}`, () => scratch(async (dir, file) => {
		fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "x", projects_folder: dir, deny: ["closed"] }], lists: { closed: { items: ["model:studio/locked", "skill:publish"] } } }));
		fault = reason;
		if (reason !== "rewrite_failed") process.env.SIMUL_SPHERES_TEST_FAULT = "after-first-write";
		const h = host(dir);
		await h.bind();
		try {
			if (reason !== "rewrite_failed") {
				let called = false;
				const job = bindings[POLICY_BRIDGE]!.afterRoles(() => { called = true; });
				expect(called).toBe(true);
				await job;
			}
			await h.emit("session_start");
			await checkState(h, reason === "rewrite_failed" ? "degraded" : "unavailable", reason);
			expect(bindings[POLICY_BRIDGE]?.modelAllowed("studio/locked")).toBe(reason !== "rewrite_failed");
		} finally { await h.emit("session_shutdown"); }
	}));

test("based-on oracle: omp's extension applies the modeled policy at each step", async () => {
	const { start, count } = cases("SIMUL_BASED_ON_EXTENSION_CASES", 5);
	await runCases(start, count, (seed, trace) => graphSequence(seed, trace, async (dir, probes) => {
		const file = path.join(dir, ".startup-trace");
		const prior = process.env.SIMUL_SPHERES_TRACE;
		process.env.SIMUL_SPHERES_TRACE = file;
		const h = host(dir);
		try {
			await h.bind();
			const observed = fs.readFileSync(file, "utf8").trim().split("\n").map(line => JSON.parse(line)).findLast(entry => entry.role === "main");
			expect(observed?.status).toBe("applied");
			const { bundles, allow, deny, spheres } = observed;
			await h.emit("session_start");
			const tools: Record<string, boolean> = {};
			for (const toolName of probes) {
				const result = await h.emit("tool_call", { toolName, input: {} });
				tools[toolName] = !(result as { block?: boolean } | undefined)?.block;
			}
			return { bundles, allow, deny, spheres, tools };
		} finally {
			try { await h.emit("session_shutdown"); }
			finally {
				if (prior === undefined) delete process.env.SIMUL_SPHERES_TRACE; else process.env.SIMUL_SPHERES_TRACE = prior;
				fs.rmSync(file, { force: true });
			}
		}
	}));
}, 120_000);
