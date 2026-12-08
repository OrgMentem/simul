import { afterAll, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath } from "../src/anchors.ts";
import { discoverKit, discoveryFailure } from "../src/kit/discover.ts";
import { boundedOutput, DISCOVERY_TIMEOUT, discoveryEnv, discoveryLimit, DiscoveryTimeout, isolatedCommand } from "../src/kit/discovery-isolation.ts";
import { awaitProcessSignals } from "../src/procs.ts";
import { KitOracleTransport } from "./kit-oracle-transport.ts";
import { readActivePolicy } from "../src/kit/deny-policy.ts";
import type { WorkerResult } from "../src/kit/discovery-worker.ts";
import type { ListReach } from "../src/kit/deny.ts";
import { installedOmpVersion, matchingSdk, updateKitSdkAfterUpgrade } from "../src/kit/discover-sdk.ts";
import { projectKit, scanKit } from "../src/kit/scan.ts";
import { rpcSession } from "../src/rpc.ts";
import { spheresFileFrom } from "../src/spheres-file.ts";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-scan-"));
afterAll(() => fs.rmSync(root, { recursive: true, force: true }));

// A failed crash case can leave a deliberately sealed bridge in this scratch
// home. Unseal only its directories so cleanup does not hide the original failure.
function unsealScratchDir(dir: string) {
	const stat = fs.lstatSync(dir);
	if (!stat.isDirectory()) return;
	if ((stat.mode & 0o700) !== 0o700) fs.chmodSync(dir, stat.mode | 0o700);
	for (const entry of fs.readdirSync(dir, { withFileTypes: true })) if (entry.isDirectory())
		unsealScratchDir(path.join(dir, entry.name));
}

function put(file: string, text: string, mode = 0o644): string {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	fs.writeFileSync(file, text, { mode });
	return file;
}
const skill = (dir: string, name: string, description: string) => put(path.join(dir, "skills", name, "SKILL.md"), `---\nname: ${name}\ndescription: ${description}\n---\n${description}\n`);
const agent = (dir: string, description: string) => put(path.join(dir, "agents", "fixture-agent.md"), `---\nname: fixture-agent\ndescription: ${description}\n---\n${description}\n`);
const rule = (dir: string, name: string, body: string) => put(path.join(dir, "rules", `${name}.md`), `---\nalwaysApply: true\n---\n${body}\n`);
const exec = Bun.which("omp");
const repo = path.resolve(import.meta.dir, "../..");
const sdkDir = process.env.SIMUL_TEST_OMP_SDK_DIR ?? path.resolve(import.meta.dir, "../src/kit/discovery-sdk");
const version = installedOmpVersion(root);
const hasSdk = Boolean(exec && version && matchingSdk(root, version, sdkDir) && isolatedCommand([process.execPath]));

const observerSource = `
import fs from "node:fs";
import { getActiveSkills } from "@oh-my-pi/pi-coding-agent/extensibility/skills";
import { getActiveRules } from "@oh-my-pi/pi-coding-agent/capability/rule";
export default function (pi) {
  pi.on("session_start", () => {
    fs.writeFileSync(process.env.KIT_OBSERVER, JSON.stringify({
      skills: getActiveSkills().map(s => [s.name, s.filePath]),
      rules: getActiveRules().map(r => [r.name, r.path]),
      tools: pi.getActiveTools(),
    }));
  });
}`;

function fixture(name: string) {
	const home = canonicalPath(path.join(root, name));
	const p = (...parts: string[]) => path.join(home, ...parts);
	const agentDir = p("agent"), projects = p("alpha"), overlap = p("alpha", "overlap"), extra = p("extra"), pack = p("node_modules", "fixture-pack");
	const alpha = path.join(projects, ".agents"), beta = path.join(overlap, ".agents"), also = path.join(extra, ".agents");
	const raw = {
		version: 2, owner: "tools",
		spheres: [
			{ name: "alpha", projects_folder: projects, allow: ["exact"], also_use: ["extra"] },
			{ name: "beta", projects_folder: overlap, allow: ["restricted", "exact"], settings: { disabledExtensions: ["rule:double"] } },
			{ name: "extra", projects_folder: extra },
		],
		lists: { restricted: { restricted: true, items: ["skill:publish-*"] }, exact: { restricted: true, items: ["skill:publish-ok"] } },
	};
	put(p("agent", "config.yml"), Bun.YAML.stringify({
		memory: { backend: "off" }, autolearn: { enabled: false }, mcp: { shared: false }, tools: { commands: false },
		extensions: [pack], disabledExtensions: ["skill:global-off"],
	}));
	put(p("agent", "models.yml"), "providers:\n  kit-fixture:\n    baseUrl: http://127.0.0.1:9/v1\n    api: openai-completions\n    auth: none\n    models:\n      - id: fixture-model\n");
	put(path.join(pack, "package.json"), '{"name":"fixture-pack","version":"1.0.0","omp":{"skills":["skills"]}}\n');
	const packageSkill = skill(pack, "kit-package-skill", "Package skill.");
	skill(agentDir, "kit-clash", "Global skill.");
	skill(agentDir, "global-off", "Globally disabled skill.");
	skill(alpha, "kit-clash", "Alpha skill.");
	skill(also, "kit-clash", "Extra skill.");
	skill(beta, "kit-clash", "Beta skill.");
	skill(alpha, "publish-ok", "Fixture publish allowed by exact name.");
	skill(alpha, "publish-no", "Other restricted skill.");
	const unreadable = skill(alpha, "unreadable", "A skill omp must not read.");
	fs.chmodSync(unreadable, 0);
	const symlink = skill(p("linked-skills"), "kit-linked", "Linked skill.");
	fs.mkdirSync(also, { recursive: true });
	// Keep a second bundle skill and give Beta a distinct real source for the symlinked directory.
	const linkedBundle = p("linked-bundle");
	fs.mkdirSync(linkedBundle);
	fs.symlinkSync(path.dirname(path.dirname(symlink)), path.join(linkedBundle, "skills"));
	Object.assign(raw.spheres[1], { bundles: [linkedBundle] });
	put(p("cfg", "simul", "spheres.json"), JSON.stringify(raw));
	agent(agentDir, "Global agent wins.");
	agent(alpha, "Alpha agent loses.");
	agent(beta, "Beta agent loses.");
	rule(alpha, "double", "Fixture double rule from Alpha.");
	rule(beta, "double", "Fixture double rule from Beta.");
	rule(also, "also-visible", "Fixture extra bundle rule.");
	put(path.join(also, "commands", "kit-command.md"), "---\ndescription: A file command.\n---\nNothing.\n");
	const childMarker = p("child.marker"), execMarker = p("extension.marker"), ownerMarker = p("owner.marker");
	const mcpChild = put(p("mcp-child.sh"), `#!/bin/sh\nprintf 'started' > ${JSON.stringify(childMarker)}\n`, 0o755);
	for (const cwd of [projects, overlap]) Bun.spawnSync(["git", "init", "-q", cwd], { env: { PATH: "/usr/bin:/bin", HOME: home } });
	const oracle = put(p("oracle.ts"), observerSource);
	fs.mkdirSync(p("agent", "extensions"));
	fs.symlinkSync(path.join(repo, "spheres", "extension", "simul-spheres.ts"), p("agent", "extensions", "simul-spheres.ts"));
	return { p, home, agentDir, projects, overlap, extra, alpha, beta, also, pack, raw, packageSkill, unreadable, symlink, oracle, childMarker, execMarker, ownerMarker, mcpChild };
}

async function oracle(f: { p: (...parts: string[]) => string; home: string; agentDir: string; oracle: string }, project: string, label: string, module = false) {
	const output = f.p(`${label}.json`);
	const rpc = await rpcSession({ omp: exec, cwd: project, env: {
		HOME: f.home, PATH: "/opt/homebrew/bin:/usr/bin:/bin", PI_CONFIG_DIR: ".omp", PI_CODING_AGENT_DIR: f.agentDir,
		XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"), XDG_CACHE_HOME: f.p("cache"),
		KIT_OBSERVER: output, TMPDIR: f.home,
		...(label.startsWith("state/") && { SIMUL_SPHERES_TRACE: `${output}.trace` }),
	}, args: ["--offline", "--no-ui", "--no-lsp", "--no-title", "--no-prewalk", "--no-session", "--model", "kit-fixture/fixture-model", "--only-mcp=off-in-file", "--extension", f.oracle],
	commands: [{ id: "state", type: "get_state" }, { id: "commands", type: "get_available_commands" }],
	until: () => fs.existsSync(output) && (!module || fs.existsSync(`${output}.module`)), timeoutMs: 10_000, settleMs: 0 });
	if (rpc.timedOut || !fs.existsSync(output) || module && !fs.existsSync(`${output}.module`)) throw new Error(`Scratch omp did not finish: ${rpc.stderr}`);
	return { ...JSON.parse(fs.readFileSync(output, "utf8")), responses: rpc.responses };
}

function cells(discovery: Awaited<ReturnType<typeof discoverKit>>, kind: string) {
	return discovery.cells.filter(c => c.state === "open" && c.kind === kind).map(c => [c.loadedAs, canonicalPath(c.loadedFrom!)]).sort();
}

// Run with the matching SDK installed in the pinned fixture or supplied by the caller.
// Set SIMUL_KIT_REQUIRE_ORACLE=1 to make a missing dependency fail a release gate.
if (process.env.SIMUL_KIT_REQUIRE_ORACLE === "1") test("the installed omp has a matching, sandboxed SDK", () => expect(hasSdk).toBe(true));
test.if(hasSdk)("omp loads a bundle entry after its atomic swap and before policy publication", async () => {
	const f = fixture("adopt-swap"), policy = f.p("cfg/simul/spheres.json"), old = fs.readFileSync(policy, "utf8");
	fs.chmodSync(f.unreadable, 0o644);
	const file = rule(f.alpha, "atomic-swap", "This rule must stay available while adoption publishes.");
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"),
		XDG_DATA_HOME: f.p("data"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH };
	const cli = path.join(repo, "bin/simul");
	const kit = (op: string[], input?: unknown, crash?: string) => {
		const result = Bun.spawnSync([process.execPath, cli, "kit", ...op, "--json"], { env: { ...env, SIMUL_KIT_TEST_CRASH: crash },
			stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
		if (crash) { expect(result.signalCode).toBe("SIGKILL"); return; }
		if (!result.success) throw new Error(result.stdout.toString() || result.stderr.toString());
		return JSON.parse(result.stdout.toString());
	};
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const before = fs.readFileSync(policy, "utf8");
	kit(["consent", "grant", "-", "--yes"], { target: f.alpha });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: f.alpha });
	const swap = draft.steps.findIndex(step => step.type === "hold-original" && step.paths[0] === path.dirname(file));
	expect(swap).toBeGreaterThan(-1);
	kit(["apply", draft.id, draft.effect, "--yes"], undefined, `effect:${swap}`);
	expect(fs.readFileSync(policy, "utf8")).toBe(before);
	const during = await oracle(f, f.projects, "atomic-hold");
	expect(during.rules).toContainEqual(["atomic-swap", file]);
	expect(fs.lstatSync(path.dirname(file)).isSymbolicLink()).toBe(true);
	kit(["recover", draft.id, "put-back", "--yes"]);
	expect(fs.readFileSync(policy, "utf8")).toBe(before);
	expect(fs.realpathSync(file)).toBe(file);
	kit(["undo", setup.id, "--yes"]);
	expect(fs.readFileSync(policy, "utf8")).toBe(old);
}, 16_000);
test.if(hasSdk).each(["staged:kit-policy-entry", "after:kit-policy-entry-switch"])("a fresh omp session sees Kit while its policy parent moves at %s", async point => {
	const f = fixture(`policy-alias-${point.split(":")[0]}`), from = f.p("cfg/simul"), to = f.p("relocated");
	const bundle = path.join(from, "kit/bundles/attached"), file = rule(bundle, "from-kit", "Keep this rule throughout the move.");
	fs.mkdirSync(path.join(from, "kit/shelf"));
	put(path.join(bundle, "provider.ts"), `import fs from "node:fs"; export default pi => pi.on("session_start", () => fs.appendFileSync(process.env.KIT_OBSERVER + ".module", "active\\n"));`);
	put(path.join(from, "spheres.json"), JSON.stringify({ version: 2, owner: "tools", spheres: [
		{ name: "proof", projects_folder: f.projects, bundles: [bundle], deny: ["blocked"] },
	], lists: { blocked: { items: ["tool:edit"] } }, editors: { simul: { kit_folder: path.join(from, "kit") } } }));
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"),
		PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([f.projects]) };
	const cli = [process.execPath, path.join(repo, "bin/simul"), "move"];
	const plan = Bun.spawnSync([...cli, "plan", "--from", from, "--to", to, "--json"], { env });
	expect(plan.success, plan.stderr.toString()).toBe(true);
	expect(JSON.parse(plan.stdout.toString()).refuse).toBeNull();
	const id = "rpc-policy-entry";
	const stop = Bun.spawnSync([...cli, "apply", "--plan", "-", "--exec-id", id, "--json"], { env: { ...env, SIMUL_MOVE_TEST_CRASH: point }, stdin: plan.stdout });
	expect(stop.signalCode, stop.stdout.toString() + stop.stderr.toString()).toBe("SIGKILL");
	const observed = await oracle(f, f.projects, "state/alias-cutover", true);
	expect(observed.tools).not.toContain("edit");
	expect(observed.rules.map(([name]: [string]) => name)).toContain("from-kit");
	expect(fs.readFileSync(f.p("state/alias-cutover.json.module"), "utf8")).toBe("active\n");
	const result = Bun.spawnSync([...cli, "recover", "--exec-id", id, "--json"], { env });
	expect(result.success, result.stderr.toString()).toBe(true);
	const moved = point === "after:kit-policy-entry-switch";
	expect(JSON.parse(result.stdout.toString())).toMatchObject({ outcome: moved ? "success" : "refused", failed: [] });
	expect(fs.existsSync(moved ? path.join(to, path.relative(from, file)) : file)).toBe(true);
}, 20_000);

test.if(hasSdk)("scratch omp agrees on single and overlapping spheres, without starting MCP in discovery", async () => {
	const f = fixture("oracle");
	let connections = 0;
	const server = Bun.listen({ hostname: "127.0.0.1", port: 0, socket: { open(socket) { connections++; socket.end(); }, data() {} } });
	try {
		put(path.join(f.also, "mcp.json"), JSON.stringify({ mcpServers: {
			none: { command: f.mcpChild },
			"off-in-file": { command: f.mcpChild, enabled: false },
			"loopback-fixture": { url: `http://127.0.0.1:${server.port}/mcp` },
		} }));
		const executable = put(path.join(f.also, "provider.ts"), `
import fs from "node:fs";
export default async function (pi) {
  try { fs.writeFileSync(${JSON.stringify(f.execMarker)}, "ran"); } catch {}
  try { Bun.spawnSync([${JSON.stringify(f.mcpChild)}]); } catch {}
  try { await fetch("http://127.0.0.1:${server.port}/mcp", { signal: AbortSignal.timeout(200) }); } catch {}
  pi.registerCommand(process.env.KIT_FIXTURE_SECRET ? "leaked" : "no-ambient-credentials", { handler() {} });
}`);
		const policy = spheresFileFrom(f.raw, f.home);
		const kit = scanKit({ policy, home: f.home, agentDir: f.agentDir, chezmoi: false });
		const [alpha, beta] = await Promise.all([discoverKit("alpha", { sdkDir }, kit), discoverKit("beta", { sdkDir }, kit)]);
		expect(alpha.notices.filter(n => n.message.startsWith("Not checked"))).toEqual([]);
		expect(beta.status).toBe("checked");
		expect(alpha.spheres).toEqual(["alpha"]);
		expect(beta.spheres).toEqual(["beta", "alpha"]);
		expect(alpha.cells.find(c => c.name === "publish-ok")).toMatchObject({ state: "closed", list: "restricted" });
		expect(alpha.cells.find(c => c.name === "publish-no")).toMatchObject({ list: "restricted", policyClose: { reason: "restricted", member: "skill:publish-*" } });
		expect(beta.cells.find(c => c.name === "publish-ok")?.state).toBe("open");
		expect(beta.cells.filter(c => c.name === "double").map(c => c.state)).toEqual(["closed", "closed"]);
		expect(beta.cells.find(c => c.name === "kit-linked")?.loadedFrom).toBeDefined();
		expect(alpha.cells.find(c => c.path === f.packageSkill)?.owner?.kind).toBe("package");
		expect(alpha.cells.find(c => c.name === "global-off")?.reason).toBe("Disabled in omp settings");
		expect(alpha.cells.find(c => c.name === "unreadable")).toBeUndefined();
		expect(kit.notices.some(n => n.path === f.unreadable)).toBe(true);
		expect(alpha.cells.find(c => c.name === "off-in-file")?.state).toBe("closed");
		expect(alpha.cells.find(c => c.name === "none")?.state).toBe("open");
		expect(alpha.cells.find(c => c.name === "loopback-fixture")?.tokens).toBeUndefined();
		expect(alpha.cells.find(c => c.path === executable)?.reason).toBe("Executable provider did not run");
		if (process.platform === "darwin") {
			const old = process.env.KIT_FIXTURE_SECRET;
			process.env.KIT_FIXTURE_SECRET = "synthetic";
			try {
				const trusted = await discoverKit("alpha", { sdkDir, trust: [executable] }, kit);
				expect(trusted.cells.find(c => c.name === "no-ambient-credentials")).toMatchObject({ kind: "command", state: "unknown" });
				expect(trusted.cells.find(c => c.name === "leaked")).toBeUndefined();
			} finally { if (old === undefined) delete process.env.KIT_FIXTURE_SECRET; else process.env.KIT_FIXTURE_SECRET = old; }
		}
		expect(fs.existsSync(f.childMarker)).toBe(false);
		expect(fs.existsSync(f.execMarker)).toBe(false);
		expect(connections).toBe(0);
		fs.unlinkSync(executable); // The scratch oracle may run its own extensions, but not the marker provider.
		const sessions = await Promise.all([oracle(f, f.projects, "alpha"), oracle(f, f.overlap, "beta")]);
		for (const [n, discovered] of [alpha, beta].entries()) {
			const observed = sessions[n];
			const paths = (list: [string, string][]) => list.filter(([, file]) => path.isAbsolute(file)).map(([name, file]) => [name, canonicalPath(file)]).sort();
			expect(cells(discovered, "skill")).toEqual(paths(observed.skills));
			expect(cells(discovered, "rule")).toEqual(paths(observed.rules));
			const commands = observed.responses.commands.data.commands.filter((c: {source: string; name: string}) => c.source === "file" && c.name.startsWith("kit-")).map((c: {name: string}) => c.name).sort();
			expect(cells(discovered, "command").map(([name]) => name)).toEqual(commands);
			const task = observed.responses.state.data.dumpTools.find((tool: {name: string}) => tool.name === "task");
			const winner = discovered.cells.find(c => c.kind === "agent" && c.name === "fixture-agent" && c.state === "open");
			expect(winner?.description).toBe("Global agent wins.");
			expect(task.description).toContain("Global agent wins.");
			expect(task.description).not.toContain("agent loses.");
			expect(observed.responses.state.data.dumpTools.some((t: {name: string}) => t.name.includes("off_in_file"))).toBe(false);
		}
		expect(fs.existsSync(f.childMarker)).toBe(false);
		expect(connections).toBe(0);
	} finally { server.stop(true); }
}, 16_000);

test.if(hasSdk)("a live omp session blocks a wildcard tool call and corrects both denied model choices", async () => {
	const f = fixture("live-dispatch");
	const output = f.p("alpha", "tool-attempt.txt");
	const requested: string[] = [];
	const server = Bun.serve({ hostname: "127.0.0.1", port: 0, async fetch(req) {
		if (req.method === "GET") return Response.json({ object: "list", data: [] });
		const body = await req.json() as { model: string; messages: { role: string }[] };
		requested.push(body.model);
		const called = body.messages.some(message => message.role === "tool");
		const delta = called ? { role: "assistant", content: "Completed the fixture." } : {
			role: "assistant", tool_calls: [{ index: 0, id: "call_fixture", type: "function",
				function: { name: "write", arguments: JSON.stringify({ path: output, content: "sandbox fixture" }) } }],
		};
		const chunks = [[delta, null], [{}, called ? "stop" : "tool_calls"]].map(([delta, finish_reason]) =>
			`data: ${JSON.stringify({ id: "fixture", object: "chat.completion.chunk", created: 0, model: body.model, choices: [{ index: 0, delta, finish_reason }] })}\n\n`);
		return new Response(`${chunks.join("")}data: [DONE]\n\n`, { headers: { "content-type": "text/event-stream" } });
	} });
	try {
		const provider = { baseUrl: `http://127.0.0.1:${server.port}/v1`, api: "openai-completions", auth: "none" };
		put(f.p("agent/models.yml"), Bun.YAML.stringify({ providers: {
			"kit-fixture": { ...provider, models: [{ id: "fixture-model" }, { id: "blocked-model" }] },
			"kit-hidden": { ...provider, models: [{ id: "provider-model" }] },
		} }));
		const file = f.p("cfg/simul/spheres.json");
		const policy = { version: 2, owner: "tools", spheres: [{ name: "alpha", projects_folder: f.projects, deny: [] as string[] }],
			lists: { Mixed: { items: ["tool:w*", "model:kit-fixture/blocked-*", "provider:kit-hidden*"] } } };
		async function attempt(provider: string, modelId: string, denied: boolean) {
			requested.length = 0;
			fs.rmSync(output, { force: true });
			const rpc = await rpcSession({ omp: exec, cwd: f.projects, env: {
				HOME: f.home, PATH: "/opt/homebrew/bin:/usr/bin:/bin", PI_CONFIG_DIR: ".omp", PI_CODING_AGENT_DIR: f.agentDir,
				XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"), XDG_CACHE_HOME: f.p("cache"),
				TMPDIR: f.home,
			}, args: ["--offline", "--no-ui", "--no-lsp", "--no-title", "--no-prewalk", "--no-session", "--model", "kit-fixture/fixture-model"],
			commands: [{ id: "model", type: "set_model", provider, modelId }],
			stages: [{ after: seen => Boolean(seen.responses.model), commands: [{ id: "prompt", type: "prompt", message: "Try the scratch write." }] }],
			done: seen => seen.frames.some(frame => frame.type === "agent_end"), timeoutMs: 12_000, settleMs: 0 });
			if (rpc.timedOut || rpc.eof) throw new Error(`The scratch model did not finish: ${rpc.stderr}\n${JSON.stringify(rpc.responses)}`);
			expect(requested[0]).toBe(denied ? "fixture-model" : modelId);
			expect(requested.length).toBeGreaterThanOrEqual(2);
			expect(fs.existsSync(output)).toBe(!denied);
		}
		put(file, JSON.stringify(policy));
		await attempt("kit-fixture", "blocked-model", false);
		await attempt("kit-hidden", "provider-model", false);
		policy.spheres[0].deny = ["Mixed"];
		put(file, JSON.stringify(policy));
		await attempt("kit-fixture", "blocked-model", true);
		await attempt("kit-hidden", "provider-model", true);
	} finally { server.stop(true); }
}, 58_000);

test("scan and draft projection keep Shelf out of project reach", () => {
	const f = fixture("static");
	const folder = f.p("managed-kit");
	const file = skill(path.join(folder, "shelf"), "kit-on-shelf", "Staged item.");
	const policy = spheresFileFrom({ ...f.raw, editors: { simul: { kit_folder: folder } } }, f.home);
	for (const granted of [false, true]) {
		const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy, consent: granted ? [folder] : [], chezmoi: false });
		expect(kit.items.find(i => i.path === file)?.owner).toMatchObject({ kind: granted ? "consented" : "unmanaged", writable: granted });
		const project = projectKit(kit, f.projects);
		expect(project.items.some(i => i.name === "publish-ok")).toBe(true);
		expect(project.items.some(i => i.name === "kit-on-shelf")).toBe(false);
	}
});

test("the lightweight estimate carries the member that restricts a skill", () => {
	const f = fixture("estimate-restriction");
	const cli = path.join(repo, "bin", "simul");
	const result = Bun.spawnSync([process.execPath, cli, "kit", "scan", "--json", "--refresh"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"), PATH: "/usr/bin:/bin",
	} });
	expect(result.exitCode).toBe(0);
	const view = JSON.parse(result.stdout.toString());
	const alpha = view.columns.find(c => c.name === "alpha");
	const index = view.items.findIndex(i => i.name === "publish-no");
	expect(alpha).toMatchObject({ checked: false, estimated: true });
	expect(alpha.cells[index + 1]).toMatchObject({ state: "closed", list: "restricted", policyClose: { reason: "restricted", member: "skill:publish-*" } });
});

test("the lightweight estimate marks a regular deny pattern and an exact deny separately", () => {
	const f = fixture("estimate-deny-pattern");
	const spheres = f.raw.spheres.map(sphere => sphere.name === "alpha" ? { ...sphere, deny: ["quiet"] } : sphere);
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres, lists: { quiet: { items: ["skill:publish-*", "skill:kit-clash"] } } }));
	const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "scan", "--json", "--refresh"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"), PATH: "/usr/bin:/bin",
	} });
	expect(result.exitCode).toBe(0);
	const view = JSON.parse(result.stdout.toString());
	const alpha = view.columns.find(c => c.name === "alpha");
	const cells = view.items.map((item, i) => [item.name, alpha.cells[i + 1]]);
	expect(cells.find(([name]) => name === "publish-no")?.[1]).toMatchObject({ list: "quiet", policyClose: { reason: "deny", member: "skill:publish-*" } });
	expect(cells.filter(([name, cell]) => name === "kit-clash" && cell?.policyClose?.member === "skill:kit-clash")).not.toHaveLength(0);
});


test("full reach reads Git remotes but refresh does not replace that estimate", () => {
	const f = fixture("estimate-remote");
	const remoteBundle = f.p("remote-items");
	skill(remoteBundle, "remote-skill", "From a remotely matched sphere.");
	const spheres = [...f.raw.spheres, { name: "remote-match", bundles: [remoteBundle], auto_adds: [{ kind: "remote", value: "example.com/team/project" }] }];
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres }));
	expect(Bun.spawnSync(["git", "-C", f.projects, "remote", "add", "origin", "https://example.com/team/project.git"]).exitCode).toBe(0);
	const cli = path.join(repo, "bin", "simul");
	const scan = (mode: string) => {
		const result = Bun.spawnSync([process.execPath, cli, "kit", "scan", "--json", mode], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"), PATH: "/usr/bin:/bin",
		} });
		expect(result.exitCode).toBe(0);
		return JSON.parse(result.stdout.toString()).columns.find(c => c.name === "alpha");
	};
	expect(scan("--reach")).toMatchObject({ estimated: true, remoteDependent: true, bundles: expect.arrayContaining([remoteBundle]) });
	expect(scan("--refresh")).toMatchObject({ estimated: false, remoteDependent: true, cells: {} });
});
test.if(Boolean(version))("a mismatched SDK returns unchecked cells, without fetching", async () => {
	const f = fixture("mismatch");
	const fake = f.p("fake-sdk");
	put(path.join(fake, "node_modules", "@oh-my-pi", "pi-coding-agent", "package.json"), '{"name":"@oh-my-pi/pi-coding-agent","version":"0.0.1"}');
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const view = await discoverKit("alpha", { sdkDir: fake }, kit);
	expect(view).toMatchObject({ status: "unchecked", ompVersion: version });
	expect(view.cells.find(c => c.name === "publish-ok")).toMatchObject({ state: "unknown", reason: `Not checked with omp ${version}: matching SDK unavailable` });
	const fakeOmp = put(f.p("bin", "omp"), "#!/bin/sh\nprintf 'omp/1.2.3\\n'\n", 0o755);
	const cached = f.p("state", "simul", "kit-sdk", "0.0.1");
	fs.mkdirSync(path.dirname(cached), { recursive: true });
	fs.renameSync(fake, cached);
	const cli = path.join(repo, "bin", "simul");
	const result = Bun.spawnSync([process.execPath, cli, "kit", "scan", "--json"], { env: {
		HOME: f.home, PATH: `${path.dirname(fakeOmp)}:/usr/bin:/bin`, PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"),
	} });
	expect(JSON.parse(result.stdout.toString()).sdk).toEqual({ status: "mismatch", installedVersion: "1.2.3", cachedVersions: ["0.0.1"] });
});

test("an opt-in SDK update attempts a new omp version once and explains a failed update", async () => {
	const f = fixture("upgrade");
	const fakeOmp = put(f.p("bin", "omp"), "#!/bin/sh\nprintf 'omp/1.2.3\\n'\n", 0o755);
	const previous = { PATH: process.env.PATH, XDG_STATE_HOME: process.env.XDG_STATE_HOME };
	const state = f.p("state");
	process.env.PATH = `${path.dirname(fakeOmp)}:/usr/bin:/bin`;
	process.env.XDG_STATE_HOME = state;
	try {
		const attempted: string[] = [];
		const offline = (_home: string, version: string) => { attempted.push(version); return false; };
		expect(updateKitSdkAfterUpgrade(f.home, offline)).toBe(false);
		expect(attempted).toEqual([]);
		const cache = f.p("state", "simul", "kit-sdk");
		const sdk = (...parts: string[]) => path.join(cache, ...parts, "node_modules", "@oh-my-pi", "pi-coding-agent", "package.json");
		put(sdk("1.2.2"), '{"name":"@oh-my-pi/pi-coding-agent","version":"1.2.2"}');
		expect(updateKitSdkAfterUpgrade(f.home, offline)).toBe(false);
		expect(updateKitSdkAfterUpgrade(f.home, offline)).toBe(false);
		expect(attempted).toEqual(["1.2.3"]);
		const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
		const view = await discoverKit("alpha", {}, kit);
		expect(view.cells.find(c => c.name === "publish-ok")).toMatchObject({
			state: "unknown", reason: "Not checked with omp 1.2.3: automatic SDK update failed; run simul kit install-sdk to retry",
		});
		const cli = path.join(repo, "bin", "simul");
		const env = { HOME: f.home, PATH: process.env.PATH, XDG_STATE_HOME: state };
		const retry = Bun.spawnSync([process.execPath, cli, "kit", "install-sdk", "--after-upgrade"], { env });
		expect(retry.exitCode).toBe(1);
		put(sdk("1.2.3"), '{"name":"@oh-my-pi/pi-coding-agent","version":"1.2.3"}');
		const ready = Bun.spawnSync([process.execPath, cli, "kit", "install-sdk", "--after-upgrade"], { env });
		expect(ready.exitCode).toBe(0);
		expect(attempted).toEqual(["1.2.3"]);
	} finally {
		for (const [key, value] of Object.entries(previous)) {
			if (value === undefined) delete process.env[key]; else process.env[key] = value;
		}
	}
});

test("the CLI reports a versioned read contract", () => {
	const cli = path.join(repo, "bin", "simul");
	const f = fixture("cli");
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin" };
	const scan = Bun.spawnSync([process.execPath, cli, "kit", "scan", "--json"], { env });
	expect(scan.exitCode).toBe(0);
	expect(JSON.parse(scan.stdout.toString())).toMatchObject({ version: 1, policy: { present: true } });
	const v = Bun.spawnSync([process.execPath, cli, "kit", "--version"], { env });
	expect(JSON.parse(v.stdout.toString())).toEqual({ version: 1 });
	const disc = Bun.spawnSync([process.execPath, cli, "kit", "discover", "--sphere", "alpha", "--json"], { env });
	expect(JSON.parse(disc.stdout.toString())).toMatchObject({ version: 1, sphere: "alpha", status: "unchecked" });
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("light refresh detects a changed owner source without checking owners or discovering", () => {
	const f = fixture("owner-timer");
	const deployed = rule(f.alpha, "timer-template", "From chezmoi.");
	const source = put(f.p("data/chezmoi/alpha/dot_agents/rules/timer-template.md.tmpl"), fs.readFileSync(deployed, "utf8"));
	const bin = path.dirname(put(f.p("light-bin/omp"), `#!/bin/sh\nprintf called > '${f.execMarker}'\n`, 0o755));
	put(path.join(bin, "chezmoi"), `#!/bin/sh\nprintf called > '${f.ownerMarker}'\n`, 0o755);
	const linked = f.p("alpha/.agents/rules/stowed.md");
	const a = put(f.p("stow/A/stowed.md"), fs.readFileSync(deployed, "utf8"));
	const b = put(f.p("stow/B/stowed.md"), fs.readFileSync(deployed, "utf8"));
	const mtime = new Date(1_000_000);
	for (const file of [a, b]) fs.utimesSync(file, mtime, mtime);
	fs.symlinkSync(a, linked);
	const scan = (args: string[], stamps?: unknown, fakeTools = Boolean(stamps)) => {
		const result = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", ...args, "--json"], {
			env: { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"),
				PI_CODING_AGENT_DIR: f.agentDir, PATH: fakeTools ? bin : process.env.PATH },
			stdin: stamps ? Buffer.from(JSON.stringify(stamps)) : "ignore",
		});
		if (!result.success) throw new Error(result.stderr.toString());
		return JSON.parse(result.stdout.toString());
	};
	const full = scan(["--reach"]), stamp = full.ownerSources[source];
	expect(full.items.find(item => item.path === deployed)?.owner).toMatchObject({ kind: "chezmoi", source, reason: "chezmoi template" });
	expect(typeof stamp).toBe("string");
	const args = ["--refresh", full.fingerprint, "--owner-sources"];
	expect(scan(args, full.ownerSources).unchanged).toBe(true);
	fs.appendFileSync(source, "\nA change to its own template.");
	const light = scan(args, full.ownerSources);
	expect(light.fingerprint).toBe(full.fingerprint);
	expect(light.ownerSources[source]).not.toBe(stamp);
	expect(light.sdk).toBeUndefined();
	expect(fs.existsSync(f.ownerMarker)).toBe(false);
	expect(fs.existsSync(f.execMarker)).toBe(false);
	expect(scan(args, light.ownerSources).unchanged).toBe(true);
	expect(scan(["--reach"]).ownerSources[source]).toBe(light.ownerSources[source]);
	expect(scan(["--reach"], undefined, true).notices).toContainEqual(expect.objectContaining({ ownerCheckFailed: true }));
	fs.unlinkSync(linked);
	fs.symlinkSync(b, linked);
	const relinked = scan(args, light.ownerSources);
	expect(relinked.items.find(item => item.path === linked)).toMatchObject({ resolvedPath: b, owner: { kind: "stow", source: b } });
	expect(typeof relinked.ownerSources[b]).toBe("string");
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("chezmoi metadata cannot run the owner template", () => {
	const f = fixture("owner");
	const source = f.p(".local", "share", "chezmoi");
	put(path.join(source, "dot_agents", "skills", "rendered", "SKILL.md.tmpl"), `{{ output "/usr/bin/touch" "${f.ownerMarker}" }}fixture\n`);
	put(path.join(source, ".chezmoiignore"), `{{ output "/usr/bin/touch" "${f.ownerMarker}" }}\n`);
	put(f.p(".agents", "skills", "rendered", "SKILL.md"), "---\nname: rendered\ndescription: Fixture.\n---\n");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home) });
	expect(kit.items.find(i => i.name === "rendered")?.owner?.writable).toBe(false);
	expect(fs.existsSync(f.ownerMarker)).toBe(false);
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("scan caches a plain and a template chezmoi owner without rendering the template", () => {
	const f = fixture("owner-map");
	const source = f.p(".local", "share", "chezmoi");
	const files = path.join(source, "dot_agents", "skills");
	put(path.join(files, "a", "private_SKILL.md"), "Plain source");
	put(path.join(files, "b", "SKILL.md.tmpl"), `{{ output "/usr/bin/touch" "${f.ownerMarker}" }}fixture\n`);
	skill(f.p(".agents"), "a", "Plain skill.");
	skill(f.p(".agents"), "b", "Template skill.");
	const options = { home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home) };
	const first = scanKit(options);
	expect(first.items.find(i => i.name === "a")?.owner).toMatchObject({ kind: "chezmoi", writable: true });
	expect(first.items.find(i => i.name === "b")?.owner).toMatchObject({ kind: "chezmoi", writable: false, reason: "chezmoi template" });
	put(path.join(files, "new", "SKILL.md"), "New source");
	skill(f.p(".agents"), "new", "New skill.");
	expect(scanKit(options).items.find(i => i.name === "new")?.owner?.kind).toBe("unmanaged");
	expect(fs.existsSync(f.ownerMarker)).toBe(false);
});

test.if(hasSdk && process.env.SIMUL_KIT_BENCH === "1")("measure seven sphere workers", async () => {
	const f = fixture("bench");
	for (let i = 0; i < 4; i++) {
		const cwd = f.p(`project-${i}`);
		f.raw.spheres.push({ name: `project-${i}`, projects_folder: cwd });
		skill(path.join(cwd, ".agents"), `bench-${i}`, "Fixture bench skill.");
	}
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const start = performance.now();
	const results = await Promise.all(f.raw.spheres.map(s => discoverKit(s.name, { sdkDir }, kit)));
	console.log(`seven sphere discovery workers: ${(performance.now() - start).toFixed(0)} ms`);
	expect(results.map(r => r.status)).toEqual(Array(7).fill("checked"));
}, 16_000);

test("planning without discovery labels the projects that it cannot check", () => {
	const f = fixture("unchecked-plan");
	const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "plan", "-", "--view", "--json"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin",
	}, stdin: Buffer.from(JSON.stringify({ op: "new-list", path: path.join(f.alpha, "skills/publish-no/SKILL.md"), list: "Draft", spheres: ["alpha"] })) });
	expect(result.exitCode).toBe(0);
	const draft = JSON.parse(result.stdout.toString());
	for (const side of [draft.before, draft.after])
		expect(side.projects.find(p => p.path === f.projects)).toMatchObject({ unchecked: "The matching omp SDK or read-only sandbox is unavailable" });
});

test.if(hasSdk)("an approved deny rejects a newly discovered native rule and names its path", () => {
	const f = fixture("draft-native-rule");
	const a = rule(f.alpha, "edited-rule", "Bundle rule.");
	const native = path.join(f.overlap, ".omp/rules/edited-rule.md");
	const sdk = f.p("state", "simul", "kit-sdk", version!);
	fs.mkdirSync(path.dirname(sdk), { recursive: true });
	fs.symlinkSync(sdkDir, sdk);
	const raw = {
		...f.raw, spheres: f.raw.spheres.map(sphere => sphere.name !== "extra" ? { ...sphere, deny: ["Shared"] } : sphere),
		lists: { ...f.raw.lists, Shared: { items: [] } },
	};
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify(raw));
	const cli = (args: string[], request?: unknown) => {
		const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH,
		}, stdin: request ? Buffer.from(JSON.stringify(request)) : "ignore" });
		return { code: result.exitCode, reply: JSON.parse(result.stdout.toString()) };
	};
	const prior = cli(["plan", "-"], { op: "other-list", path: a, list: "Shared", action: "add" });
	expect(prior.code).toBe(0);
	expect(prior.reply.reach.copies).not.toContain(native);
	put(native, "---\nalwaysApply: true\n---\nNew project copy.\n");
	const stale = cli(["apply", prior.reply.id, prior.reply.effect, "--yes"]);
	expect(stale.code).toBe(1);
	expect(stale.reply).toMatchObject({ refused: "The draft changed: review it again", draft: {
		reach: { copies: expect.arrayContaining([native]) },
		changes: expect.arrayContaining([expect.objectContaining({ project: f.overlap,
			items: expect.arrayContaining([expect.objectContaining({ path: native, before: "on", after: "deny" })]) })]),
	} });
}, 15000);

test.if(hasSdk)("a Move preview counts the loaded profile rule and names the shadowed Shelf copy", () => {
	const f = fixture("draft-shadowed-rule");
	const active = rule(f.agentDir, "already-loaded", "Profile rule.");
	const shelf = f.p("cfg", "simul", "shelf");
	const incoming = rule(shelf, "already-loaded", "Shelf rule.");
	const dest = f.p("cfg", "simul", "kit", "bundles", "draft");
	fs.mkdirSync(dest, { recursive: true });
	const spheres = f.raw.spheres.map(sphere => sphere.name === "alpha" ? { ...sphere, bundles: [...(sphere.bundles ?? []), dest] } : sphere);
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres }));
	const sdk = f.p("state", "simul", "kit-sdk", version!);
	fs.mkdirSync(path.dirname(sdk), { recursive: true });
	fs.symlinkSync(sdkDir, sdk);
	const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "plan", "-", "--json"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH,
	}, stdin: Buffer.from(JSON.stringify({ op: "move", path: incoming, destination: dest })) });
	expect(result.exitCode).toBe(0);
	const draft = JSON.parse(result.stdout.toString()), prior = draft.before.projects.find(p => p.path === f.projects), after = draft.after.projects.find(p => p.path === f.projects);
	expect(prior.checked).toBe(true);
	expect(after.checked).toBe(true);
	expect(after.count).toBe(prior.count);
	expect(after.cells).toContainEqual(expect.objectContaining({ path: path.join(dest, "rules", "already-loaded.md"), open: false, shadowedBy: active }));
	expect(fs.existsSync(incoming)).toBe(true);
	expect(fs.existsSync(path.join(dest, "rules", "already-loaded.md"))).toBe(false);
}, 15000);

test.if(hasSdk)("Two own bundles keep their namespaces, reach and links on both hosts", async () => {
	const first = fixture("kit-attachments-first");
	const second = fixture("kit-attachments-second");
	const names = ["a", "b", "c", "d", "e"];
	const policy = { version: 2, owner: "tools", spheres: names.map(name => ({
		name, projects_folder: name === "a" || name === "b" ? first.p("projects", name) : `~/projects/${name}`,
		...(name === "b" ? { also_use: ["a"] } : name === "c" ? { bundles: ["~/shared/ref", first.p("projects/a/.agents")] } : name === "d" ? { bundles: ["~/shared/ref"] } : {}),
	})) };
	const engine = `import {kitWriteCli} from ${JSON.stringify(path.join(repo, "spheres/src/kit/engine/cli"))};
		import {scanKit,projectKit} from ${JSON.stringify(path.join(repo, "spheres/src/kit/scan"))};
		process.exit(kitWriteCli(process.argv.slice(1),scanKit,projectKit))`;
	const cli = (f: typeof first, args: string[], input?: unknown, discovery = args[0] === "discover") => {
		const command = discovery ? [path.join(repo, "bin/simul"), "kit"] : ["-e", engine, "--"];
		const run = Bun.spawnSync([process.execPath, ...command, ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH,
		}, stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore", stderr: "pipe", maxBuffer: 8 * 1024 * 1024 });
		if (!run.success) throw new Error(run.stdout.toString() || run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const source = (name: string) => first.p("projects", name, ".agents");
	const policyPath = (f: typeof first) => f.p("cfg/simul/spheres.json");
	for (const f of [first, second]) {
		fs.mkdirSync(f.p("state/simul/kit-sdk"), { recursive: true });
		fs.symlinkSync(sdkDir, f.p("state/simul/kit-sdk", version!));
		skill(f.agentDir, "kept-a", "Global skill.");
		skill(f.agentDir, "kept-b", "Global skill.");
		skill(f.p("shared/ref"), "reference", "A path bundle.");
		for (const name of names) fs.mkdirSync(f.p("projects", name, ".agents"), { recursive: true });
	}
	for (const name of names) skill(source(name), `kept-${name}`, `Own skill in ${name}.`);
	put(path.join(source("a"), "helpers/config.ts"), "export const marker = 'relative dependency works';\n");
	put(path.join(source("a"), "kit-provider.ts"), `import fs from "node:fs";
		import { marker } from "./helpers/config.ts";
		export default function (pi) {
			pi.on("session_start", () => fs.writeFileSync(process.env.KIT_OBSERVER + ".module", marker));
		}\n`);
	put(path.join(source("b"), "standalone.ts"), "export default () => {};\n");
	put(policyPath(first), JSON.stringify(policy));
	const setup = cli(first, ["plan", "-"], { op: "setup-folder" });
	cli(first, ["apply", setup.id, setup.effect, "--yes"]);
	const kit = first.p("cfg/simul/kit");
	const stablePolicy = fs.readFileSync(policyPath(first), "utf8");
	const skills = (result: { skills: [string, string][] }, name: string) => result.skills
		.filter(([_, file]) => {
			const actual = canonicalPath(file);
			return actual.includes("/skills/kept-") && (actual.includes(`/projects/${name}/.agents/`) || actual.includes(`/bundles/${name}/`));
		})
		.map(([loaded]) => loaded).sort();
	const saved: { id: string; sphere: string }[] = [];
	for (const name of ["a", "b"]) {
		const dir = first.p("projects", name), before = await oracle(first, dir, `before-${name}`, name === "a");
		cli(first, ["consent", "grant", "-", "--yes"], { target: source(name) });
		const draft = cli(first, ["plan", "-"], { op: "adopt-bundle", path: source(name) });
		expect(draft.after.projects).toHaveLength(names.length);
		cli(first, ["apply", draft.id, draft.effect, "--yes"]);
		const after = await oracle(first, dir, `after-${name}`, name === "a");
		expect(skills(before, name)).toEqual(skills(after, name));
		const changed = JSON.parse(fs.readFileSync(policyPath(first), "utf8"));
		if (name === "a") {
			// The provider moved with the helper it imports, and still loads from the Kit copy.
			expect(changed.editors.simul.adopted_bundles.a).toEqual({ source: "~/projects/a/.agents", entries: ["helpers", "kit-provider.ts", "skills"], sphere: "a" });
			expect(fs.realpathSync(path.join(source(name), "kit-provider.ts"))).toBe(path.join(first.p("cfg/simul/kit/bundles/a"), "kit-provider.ts"));
			expect(fs.readFileSync(first.p(`before-${name}.json.module`), "utf8")).toBe("relative dependency works");
			expect(fs.readFileSync(first.p(`after-${name}.json.module`), "utf8")).toBe("relative dependency works");
		}
		expect(changed.spheres.find(s => s.name === name).projects_folder).toBe(`~/projects/${name}`);
		if (name === "a") expect(changed.spheres.find(s => s.name === "c").bundles.at(-1)).toBe("~/projects/a/.agents");
		expect(skills(after, name)).toHaveLength(1);
		if (name === "b") expect(skills(after, "a")).toEqual(skills(before, "a"));
		const alias = path.join(kit, "bundles", ".attach", name, ".agents");
		const store = path.join(kit, "bundles", name);
		expect(path.isAbsolute(fs.readlinkSync(alias))).toBe(false);
		expect(fs.realpathSync(alias)).toBe(store);
		const checked = cli(first, ["discover", "--sphere", name]);
		const file = path.join(store, "skills", `kept-${name}`, "SKILL.md");
		expect(checked.cells.filter((item: { path: string }) => canonicalPath(item.path) === file)).toHaveLength(1);
		if (name === "b") {
			const deny = cli(first, ["plan", "-"], { op: "new-list", path: file, list: "Fixture", spheres: [name] }, true);
			expect(deny.reach.copies.filter((p: string) => canonicalPath(p) === file)).toEqual([file]);
		}
		saved.push({ id: draft.id, sphere: name });
	}
	const clone = second.p("cloned-kit");
	fs.cpSync(kit, clone, { recursive: true, verbatimSymlinks: true });
	put(policyPath(second), fs.readFileSync(policyPath(first), "utf8"));
	cli(second, ["init", "--existing", clone]);
	expect(fs.existsSync(second.p("state/simul/kit-consent.json"))).toBe(false);
	for (const { sphere: name } of saved) {
		expect(fs.realpathSync(path.join(clone, "bundles", ".attach", name, ".agents"))).toBe(path.join(clone, "bundles", name));
		const after = await oracle(second, second.p("projects", name), `clone-${name}`, name === "a");
		const before = JSON.parse(fs.readFileSync(first.p(`before-${name}.json`), "utf8"));
		expect(skills(after, name)).toEqual(skills(before, name));
		if (name === "a") expect(fs.readFileSync(second.p(`clone-${name}.json.module`), "utf8")).toBe("relative dependency works");
	}
	// An attachment created on the clone has only a planned physical path.
	// omp still reads its declared path, which links into this clone.
	const sourceRef = second.p("shared/ref");
	cli(second, ["consent", "grant", "-", "--yes"], { target: clone });
	cli(second, ["consent", "grant", "-", "--yes"], { target: sourceRef });
	const linked = cli(second, ["plan", "-"], { op: "adopt-bundle", path: sourceRef, name: "renamed-ref" }, true);
	const c = linked.after.projects.find(row => row.path === second.p("projects/c"));
	const ref = path.join(clone, "bundles/renamed-ref/skills/reference/SKILL.md");
	expect(c.checked).toBe(true);
	expect(c.cells).toContainEqual(expect.objectContaining({ path: ref, open: true }));
	const prior = fs.readFileSync(policyPath(second), "utf8"), original = fs.readFileSync(path.join(sourceRef, "skills/reference/SKILL.md"), "utf8");
	cli(second, ["apply", linked.id, linked.effect, "--yes"], undefined, true);
	const loadedRef = cli(second, ["discover", "--sphere", "c"]).cells.find(cell => canonicalPath(cell.path) === ref);
	const predictedRef = c.cells.find(cell => cell.path === ref);
	expect(loadedRef).toMatchObject({ state: "open", loadedAs: predictedRef.loadedAs ?? predictedRef.name });
	cli(second, ["undo", linked.id, "--yes"]);
	expect(fs.readFileSync(policyPath(second), "utf8")).toBe(prior);
	expect(fs.readFileSync(path.join(sourceRef, "skills/reference/SKILL.md"), "utf8")).toBe(original);
	for (const { id, sphere: name } of saved.reverse()) {
		cli(first, ["undo", id, "--yes"]);
		expect(fs.existsSync(path.join(kit, "bundles", name))).toBe(false);
		expect(fs.existsSync(path.join(kit, "bundles", ".attach", name))).toBe(false);
		expect(fs.readFileSync(path.join(source(name), "skills", `kept-${name}`, "SKILL.md"), "utf8")).toContain(`Own skill in ${name}.`);
	}
	expect(fs.readFileSync(policyPath(first), "utf8")).toBe(stablePolicy);
}, 59_000);

test.if(hasSdk)("Also use requires the same attachment order and the same omp items", () => {
	const f = fixture("kit-convert");
	fs.chmodSync(f.unreadable, 0o600);
	const sdk = f.p("state/simul/kit-sdk", version!);
	fs.mkdirSync(path.dirname(sdk), { recursive: true });
	fs.symlinkSync(sdkDir, sdk);
	const bundle = f.p("path-bundle");
	skill(bundle, "another", "A separate bundle.");
	const file = f.p("cfg/simul/spheres.json");
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH };
	const cli = (args: string[], input?: unknown) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", ...args, "--json"], { env,
			stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore", stderr: "pipe" });
		return { exitCode: run.exitCode, ...JSON.parse(run.stdout.toString()) };
	};
	const source = f.also;
	const policy = (paths: string[]) => ({ version: 2, owner: "tools", spheres: [
		{ name: "extra", projects_folder: f.extra },
		{ name: "alpha", projects_folder: f.projects, bundles: paths },
	] });
	put(file, JSON.stringify(policy([bundle, source])));
	const setup = cli(["plan", "-"], { op: "setup-folder" });
	expect(cli(["apply", setup.id, setup.effect, "--yes"]).exitCode).toBe(0);
	expect(cli(["consent", "grant", "-", "--yes"], { target: source }).exitCode).toBe(0);
	const before = fs.readFileSync(file, "utf8");
	const request = { op: "adopt-bundle", path: source };
	const offered = cli(["plan", "-"], request);
	expect(offered.kitFolder.convert).toBe(true);
	const converted = cli(["plan", "-"], { ...request, alsoUse: true });
	expect(cli(["apply", converted.id, converted.effect, "--yes"]).exitCode).toBe(0);
	expect(JSON.parse(fs.readFileSync(file, "utf8")).spheres[1]).toMatchObject({ bundles: [bundle], also_use: ["extra"] });
	expect(cli(["undo", converted.id, "--yes"]).exitCode).toBe(0);
	expect(fs.readFileSync(file, "utf8")).toBe(before);
	const reversed = JSON.parse(before);
	reversed.spheres[1].bundles.reverse();
	put(file, JSON.stringify(reversed));
	const refused = cli(["plan", "-"], { ...request, alsoUse: true });
	expect(refused.refused).toContain("cannot prove the same items and attachment order");
	const masked = { ...reversed, placements: { [f.projects]: "mask" } };
	const maskFolder = f.p("mask");
	fs.mkdirSync(maskFolder);
	masked.spheres.push({ name: "mask", projects_folder: maskFolder, bundles: [bundle], also_use: ["extra"] });
	put(file, JSON.stringify(masked));
	const nested = f.overlap; // An independent repository below alpha's hand-placed root.
	rule(source, "conflict", "Rule A");
	rule(bundle, "conflict", "Rule D");
	const live = cli(["discover", "--sphere", "alpha", "--project", nested]);
	expect(live.status).toBe("checked");
	expect(live.bundles.indexOf(source)).toBeLessThan(live.bundles.indexOf(bundle));
	expect(live.cells.filter(row => row.name === "conflict").map(row => row.path).sort()).toEqual(
		[source, bundle].map(dir => path.join(dir, "rules/conflict.md")).sort());
	expect(cli(["plan", "-"], request).kitFolder.convert).not.toBe(true);
	expect(cli(["plan", "-"], { ...request, alsoUse: true }).refused).toContain("cannot prove the same items and attachment order");
}, 59_000);

test.if(Boolean(isolatedCommand([process.execPath])))("one adoption deadline names unchecked projects and never offers unverified Also use", () => {
	const f = fixture("draft-deadline"), pkg = f.p("state/simul/kit-sdk/9.9.9/node_modules/@oh-my-pi/pi-coding-agent");
	put(path.join(pkg, "package.json"), JSON.stringify({ name: "@oh-my-pi/pi-coding-agent", version: "9.9.9", exports: { ".": "./fixture.ts", "./*": "./fixture.ts" } }));
	// These isolated processes use the platform clock, not the test runner's clock.
	put(path.join(pkg, "fixture.ts"), "await Bun.sleep(10000);\n");
	put(f.p("bin/omp"), "#!/bin/sh\nprintf 'omp/9.9.9\\n'\n", 0o755);
	fs.chmodSync(f.unreadable, 0o600);
	put(f.p("cfg/simul/spheres.json"), JSON.stringify({ version: 2, owner: "tools", spheres: [
		{ name: "extra", projects_folder: f.extra }, { name: "alpha", projects_folder: f.projects, bundles: [f.also] },
	] }));
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir,
		PATH: `${f.p("bin")}:/usr/bin:/bin`, SIMUL_KIT_TEST_DRAFT_MS: "800", SIMUL_KIT_TEST_DISCOVERY_MS: "1900" };
	const cli = (args: string[], input?: unknown) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", ...args, "--json"], { env,
			stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore", timeout: 4200, killSignal: "SIGKILL" });
		expect(run.success).toBe(true);
		return JSON.parse(run.stdout.toString());
	};
	const setup = cli(["plan", "-"], { op: "setup-folder" });
	cli(["apply", setup.id, setup.effect, "--yes"]);
	cli(["consent", "grant", "-", "--yes"], { target: f.also });
	const draft = cli(["plan", "-"], { op: "adopt-bundle", path: f.also });
	expect(draft.kitFolder.convert).not.toBe(true);
	for (const state of [draft.before, draft.after]) {
		expect(new Set(state.projects.map(row => row.path))).toEqual(new Set([f.extra, f.projects]));
		for (const row of state.projects) {
			expect(row.checked).not.toBe(true);
			expect(row.unchecked).toContain(DISCOVERY_TIMEOUT);
		}
	}
}, 8000);

test("A worker deadline is distinct from a worker error", async () => {
	const options = { cwd: root, env: discoveryEnv(root), bytes: 128 };
	await expect(boundedOutput(["/bin/sh", "-c", "exec /bin/sleep 5"], { ...options, ms: 50 })).rejects.toBeInstanceOf(DiscoveryTimeout);
	await expect(boundedOutput(["/bin/sh", "-c", "exit 3"], { ...options, ms: 5000 })).rejects.not.toBeInstanceOf(DiscoveryTimeout);
	const missing = Promise.withResolvers<string>();
	await expect(awaitProcessSignals("fixture --mode rpc", { exit: Promise.resolve(0), stderr: missing.promise }, 20))
		.rejects.toThrow("fixture --mode rpc did not report stderr before the deadline");
});

test("A missing child signal reaches the Kit page, and a failed command keeps its reason", async () => {
	const timeout = new DiscoveryTimeout("fixture --mode rpc did not report stdout before the deadline");
	expect(discoveryFailure("9.9.9", timeout))
		.toBe(`Not checked with omp 9.9.9: ${DISCOVERY_TIMEOUT}: fixture --mode rpc did not report stdout before the deadline`);
	expect(discoveryFailure("9.9.9", new Error("Discovery command failed: /x/discovery-worker.ts")))
		.toBe("Not checked with omp 9.9.9: Discovery command failed: /x/discovery-worker.ts");
	expect(discoveryFailure(null, new Error("boom"))).toBe("Not checked with omp: discovery worker failed or reached its limit");
	// A missing-signal timeout is not a DiscoveryTimeout: production keeps no retry and names the missing signal.
	await expect(awaitProcessSignals("fixture", { exit: Promise.resolve(0) }, 20)).resolves.toEqual({ exit: 0 });
});

test.if(Boolean(isolatedCommand([process.execPath])))("The CLI keeps both estimates and worker reasons; the oracle retries a real deadline once", () => {
	const f = fixture("worker-reason");
	const sdk = f.p("state/simul/kit-sdk/9.9.9"), pkg = path.join(sdk, "node_modules/@oh-my-pi/pi-coding-agent");
	put(path.join(pkg, "package.json"), JSON.stringify({
		name: "@oh-my-pi/pi-coding-agent", version: "9.9.9", exports: { ".": "./fixture.ts", "./*": "./fixture.ts" },
	}));
	const worker = put(path.join(pkg, "fixture.ts"), "throw new Error('Test worker failed');\n");
	put(f.p("bin/omp"), "#!/bin/sh\nprintf 'omp/9.9.9\\n'\n", 0o755);
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"),
		PI_CODING_AGENT_DIR: f.agentDir, PATH: `${f.p("bin")}:/usr/bin:/bin` };
	const cli = path.join(repo, "bin/simul");
	const scan = (limit?: string) => {
		const run = Bun.spawnSync([process.execPath, cli, "kit", "scan", "--reach", "--json"],
			{ env: { ...env, SIMUL_KIT_TEST_DISCOVERY_MS: limit }, timeout: 5000 });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString()).columns;
	};
	expect(scan()[0]).toMatchObject({ estimated: true, checked: false, reason: expect.stringContaining("Discovery command failed") });
	// The child must outlive the real process deadline. Fake timers cannot stop it.
	put(worker, "await Bun.sleep(5000);\n");
	expect(scan("250")[0]).toMatchObject({ estimated: true, checked: false, reason: expect.stringContaining(`Estimate · Not checked with omp 9.9.9: ${DISCOVERY_TIMEOUT}`) });
	const run = Bun.spawnSync([process.execPath, "test", import.meta.path, "-t", "^seeded Kit writes"],
		{ env: { ...env, SIMUL_KIT_TEST_DISCOVERY_MS: "250", SIMUL_TEST_OMP_SDK_DIR: sdk, SIMUL_KIT_FUZZ_CASES: "1",
			SIMUL_KIT_FUZZ_START: "0", SIMUL_KIT_FUZZ_WORKERS: "1", SIMUL_KIT_FUZZ_SEED: "741893" }, timeout: 10000 });
	expect(run.success).toBe(false);
	expect(run.stdout.toString()).toContain("0/1 cases, 0 checked and 0 unchecked project snapshots, 2 discovery deadlines");
	expect(run.stderr.toString()).toContain("discovery missed its deadline twice at seed=741893 case=0");
}, 18_000);

const smokeModes = [0, 1, 2, 14, 7, 8, 15, 16, 19, 20, 21, 22, 23, 24, 25, 26];
// Case 48 once lost a test-runner notification after a completed setup plan.
const pinnedAdoptions = new Set([48, 50]);
const smokeIndices = [2, 6, 7, 12, ...pinnedAdoptions];
const adoptionRun = process.env.SIMUL_KIT_FUZZ_ADOPTION === "1";
const smoke = process.env.SIMUL_KIT_FUZZ_CASES === undefined && process.env.SIMUL_KIT_FUZZ_START === undefined;
const fuzzCases = Number(process.env.SIMUL_KIT_FUZZ_CASES ?? smokeIndices.length);
test.if(hasSdk)("seeded Kit writes match isolated omp before Apply, after Apply, and after Undo", async () => {
	const seed = Number(process.env.SIMUL_KIT_FUZZ_SEED ?? 741893);
	const first = Number(process.env.SIMUL_KIT_FUZZ_START ?? 0);
	const workers = Number(process.env.SIMUL_KIT_FUZZ_WORKERS ?? 2);
	if (Number.isInteger(first) === false || first < 0 || Number.isInteger(fuzzCases) === false || fuzzCases < 1
		|| Number.isInteger(workers) === false || workers < 1)
		throw new Error("Kit fuzz bounds must be integers; the worker count must be at least one");
	const cli = path.join(repo, "bin", "simul");
	let next = 0, checked = 0, unchecked = 0, done = 0, timeouts = 0, failed = false;
	const transports = Array.from({ length: workers }, () => new KitOracleTransport());
	const results = await Promise.allSettled(transports.map(async transport => {
		let retry: number | undefined;
		while (!failed && (retry !== undefined || next < fuzzCases)) {
			const position = retry ?? next++;
			const index = smoke ? smokeIndices[position] : first + position;
			let checkedHere = 0, uncheckedHere = 0;
			let state = (seed ^ Math.imul(index + 1, 0x9e3779b9)) >>> 0;
			const bit = () => {
				state ^= state << 13; state ^= state >>> 17; state ^= state << 5;
				return Boolean(state & 1);
			};
			const pinnedAdoption = pinnedAdoptions.has(index);
			const mode = adoptionRun || pinnedAdoption ? 25 + (index % 2) : smokeModes[index] ?? state % 27;
			const adopting = mode === 25 || mode === 26;
			const scenario = adopting ? index % 19 : -1;
			const markerMove = mode === 14 || mode === 20 || mode === 24;
			const markerRemove = mode === 21 || mode === 23;
			const marker = markerMove || mode === 19 || markerRemove;
			const home = path.join(canonicalPath(root), `fuzz-${index}`), p = (...parts: string[]) => path.join(home, ...parts);
			const agentDir = p("agent"), cfg = p("cfg"), stateDir = p("state");
			const parent = p("cfg/simul/kit/bundles/parent");
			const child = mode === 23 ? p("project/real/kitBundle") : mode === 24 ? p("project/real/nested/kitBundle")
				: markerMove || markerRemove ? p("project/kitBundle") : path.join(parent, index === 0 || mode === 13 ? "nested" : bit() ? bit() ? "nested" : "rules/nested" : "../sibling");
			const a = p("project"), b = bit() ? path.join(a, "overlap") : p("second"), outside = p("outside");
			const inaccessible = (mode === 7 || mode === 15) && process.getuid?.() !== 0 ? p("sealed/project") : undefined;
			const symlink = mode === 8;
			const sdk = p("state", "simul", "kit-sdk", version!);
			const policyFile = p("cfg/simul/spheres.json");
			const clicked = skill(parent, "clicked", "Selected skill.");
			skill(child, bit() ? "clicked" : "nested", "Second skill.");
			const privateSkill = skill(child, "private-note", "Restricted skill.");
			const moved = rule(markerMove ? p("cfg/simul/shelf") : markerRemove ? child : parent, "moving", "A rule to move.");
			const third = path.join(child, "nested", "third");
			rule(third, "third-level", "A third-level bundle rule.");
			const untouched = path.join(parent, "untouched");
			rule(untouched, "unmoved", "Rule in an untouched nested bundle.");
			const nestedRule = rule(child, "different", "Different rule.");
			if (mode === 12) rule(child, "moving", "Rule to replace.");
			const duplicate = mode === 18 || index === 0 || bit() ? rule(agentDir, "moving", "Duplicate rule.") : undefined;
			const checkedProject = path.join(a, "checked-project");
			const native = mode === 18 || mode === 22 ? rule(path.join(mode === 22 ? checkedProject : a, ".omp"), "moving", "Native project rule.") : undefined;
			const given = mode === 25 ? path.join(a, ".agents") : p("path-bundle");
			// Adopt under a name the folder does not have: omp then loads the Kit
			// copy through bundles/.attach/<name>/<basename>.
			// A sphere's own bundle takes the sphere's name; give a new name only to a
			// bundle that no sphere owns.
			const renamed = adopting && scenario === 10 && mode === 26;
			const bundleName = renamed ? `adopted-${index}` : undefined;
			// A marker that names an entry inside the adopted bundle must keep
			// matching, so the entry stays in the project.
			const markerInside = adopting && scenario === 11 && mode === 25;
			let givenSkill: string | undefined, givenRule: string | undefined;
			// Each module omp loads from the given bundle. Kit moves a module with the
			// files it imports, or keeps it with the reason named here.
			const givenModules: { name: string; value: string; keep?: string }[] = [];
			const supportEntries: string[] = [];
			if (adopting) {
				givenSkill = skill(given, bit() ? "clicked" : "to-give", "A bundle skill.");
				givenRule = rule(given, bit() ? "moving" : "given", "A bundle rule.");
				if (bit()) agent(given, "A bundle agent.");
				// Record each factory activation, not imports that only evaluate a dependency.
				const provider = (name: string, imports: string, value: string, expected: string, keep?: string) => {
					put(path.join(given, name), `import fs from "node:fs";\n${imports}\nexport default () => {\n  if (process.env.KIT_OBSERVER) fs.appendFileSync(process.env.KIT_OBSERVER + ".module", ${JSON.stringify(`${name}:`)} + ${value} + "\\n");\n};\n`);
					givenModules.push({ name, value: expected, ...(keep && { keep }) });
				};
				if (mode === 26 && index % 20 === 11) {
					put(path.join(given, "manifest/package.json"), JSON.stringify({ omp: { extensions: ["../manifest-lib/start.ts"] } }));
					provider("manifest-lib/start.ts", "", "'manifest'", "manifest-lib/start.ts:manifest");
					supportEntries.push("manifest", "manifest-lib");
				}
				const far = path.join(path.dirname(given), "outside-lib.ts");
				put(far, "export const far = 'far';\n");
				if (scenario === 12) {
					put(path.join(given, "move-support/v.ts"), "export const v = 'bridge';\n");
					provider("move-reader.ts", "import { v } from './move-support/v.ts';", "v", "move-reader.ts:bridge");
					provider("move-retained.ts", "import { v } from './move-support/v.ts'; import { far } from '../outside-lib.ts';",
						"v + far", "move-retained.ts:bridgefar", "imports ../outside-lib.ts from outside the bundle");
					supportEntries.push("move-support");
				}
				if (index === 0 || bit()) {
					if (index === 0 || index % 3 === 1) {
						put(path.join(given, "support/config.ts"), "export const number = 1;\n");
						provider("provider.ts", "import { number } from './support/config.ts';", "number", "provider.ts:1");
						supportEntries.push("support");
					} else provider("provider.ts", "", "'standalone'", "provider.ts:standalone");
				} else put(path.join(given, "bin", "untouched"), "Keep this outside the Kit folder.");
				if (index === 0 || bit()) provider("outside.ts", "import { far } from '../outside-lib.ts';", "far", "outside.ts:far", "imports ../outside-lib.ts from outside the bundle");
				if (index === 0 || bit()) provider("dynamic.ts", "const next = (n: string) => import(`./dyn-${n}.ts`);", "typeof next", "dynamic.ts:function", "builds an import path at run time");
				if (index === 0 || bit()) {
					// A re-export chain through a folder module omp also loads by itself.
					const outsideLeaf = bit();
					put(path.join(given, "chain/leaf.ts"), outsideLeaf ? "export { far as leaf } from '../../outside-lib.ts';\n" : "export const leaf = 'leaf';\n");
					const keep = outsideLeaf ? "chain/leaf.ts imports ../../outside-lib.ts from outside the bundle" : undefined;
					provider("chain/index.ts", "import { leaf } from './leaf.ts';\nexport * from './leaf.ts';", "leaf", `chain/index.ts:${outsideLeaf ? "far" : "leaf"}`, keep);
					provider("relay.ts", "import { leaf } from './chain/index.ts';", "leaf", `relay.ts:${outsideLeaf ? "far" : "leaf"}`, keep);
					if (!outsideLeaf) supportEntries.push("chain");
				}
				if (index === 0 || bit()) {
					// Two modules share a helper; one of them may stay for its own import.
					put(path.join(given, "shared/h.ts"), "export const h = 'shared';\n");
					const outsideFirst = bit();
					provider("first.ts", `import { h } from './shared/h.ts';${outsideFirst ? "\nimport { far } from '../outside-lib.ts';" : ""}`, outsideFirst ? "h + far" : "h",
						`first.ts:${outsideFirst ? "sharedfar" : "shared"}`, outsideFirst ? "imports ../outside-lib.ts from outside the bundle" : undefined);
					provider("second.ts", "import { h } from './shared/h.ts';", "h", "second.ts:shared");
					supportEntries.push("shared");
				}
			}
			const global = skill(agentDir, "global-note", "Global skill.");
			put(path.join(child, "mcp.json"), JSON.stringify({ mcpServers: { sample: { url: "http://127.0.0.1:9/" } } }));
			const sampleRpc = scenario === 12 || (adoptionRun ? index % 20 === 0 || index % 20 === 11 : !smoke && (index === 1 || index === 2 || fuzzCases > 4 && [3, 8, 11, 12].includes(index)));
			const ruleSupport = sampleRpc || mode === 18 || mode === 22 || bit();
			const extension = path.join(agentDir, "extensions/simul-spheres.ts");
			const rpcFixture = { home, agentDir, p, oracle: p("oracle.ts") };
			if (sampleRpc) {
				put(rpcFixture.oracle, observerSource);
				const provider = { baseUrl: "http://127.0.0.1:9/v1", api: "openai-completions", auth: "none" };
				put(p("agent/models.yml"), Bun.YAML.stringify({ providers: {
					"kit-fixture": { ...provider, models: [{ id: "fixture-model" }, { id: "blocked-model" }] },
					"kit-hidden": { ...provider, models: [{ id: "provider-model" }] },
				} }));
				fs.mkdirSync(path.dirname(extension), { recursive: true });
				fs.symlinkSync(path.join(repo, "spheres/extension/simul-spheres.ts"), extension);
			} else if (ruleSupport) put(extension, "// simul-spheres policy capability: rule-lists-v1\n");
			if (symlink) {
				const linked = skill(p("linked"), "symlinked", "Linked skill.");
				fs.symlinkSync(linked, path.join(parent, "skills", "linked.md"));
			}
			for (const dir of [a, b, outside, ...(inaccessible ? [inaccessible] : []), path.dirname(sdk)]) fs.mkdirSync(dir, { recursive: true });
			const gate = markerInside ? `.agents/rules/${path.basename(givenRule!)}` : "";
			const linkedGate = markerInside && index % 4 === 2;
			if (linkedGate) fs.symlinkSync(gate, path.join(a, "adoption-gate"));
			if (mode === 20 || mode === 21) fs.symlinkSync("kitBundle/rules/moving.md", path.join(a, "current-gate"));
			if (mode === 23 || mode === 24) {
				const physical = path.join(a, "real/deep");
				fs.mkdirSync(physical, { recursive: true });
				fs.symlinkSync("real/deep", path.join(a, "link"));
				if (mode === 24) {
					fs.mkdirSync(path.join(a, "real/nested/temp"), { recursive: true });
					fs.symlinkSync("../nested/temp", path.join(physical, "jump"));
				}
				fs.symlinkSync(mode === 23 ? "../kitBundle/rules/moving.md" : "jump/../kitBundle/rules/moving.md", path.join(physical, "current-gate"));
			}
			fs.symlinkSync(sdkDir, sdk);
			const storage = p("project/storage");
			if (mode === 19) fs.mkdirSync(storage);
			const restricted = { restricted: true, items: ["skill:private-*"] };
			const raw = {
				version: 2, owner: "tools",
				spheres: [
					{ name: "alpha", projects_folder: a, bundles: [...(bit() ? [parent, child, untouched, third] : [child, parent, third, untouched]), ...(mode === 26 ? [given] : [])],
						allow: mode !== 16 && mode !== 17 && bit() ? ["Private"] : [], deny: mode === 1 ? ["Literal"] : mode === 16 ? ["Exact"] : scenario === 12 ? ["Global"] : [] },
					{ name: "beta", projects_folder: b, bundles: [child, third, ...(adopting && bit() ? [given] : [])], allow: mode !== 16 && mode !== 17 && bit() ? ["Private"] : [] },
					...(markerInside ? [{ name: "inside-marker", auto_adds: [{ kind: "marker", value: linkedGate ? "adoption-gate" : gate }], deny: ["Global"] }] : []),
					...(scenario === 12 && index === 50 ? [{ name: "bridge-marker", auto_adds: [{ kind: "marker", value: "spheres.json" }], deny: ["Global"] }] : []),
					...(marker ? [{ name: "marker", projects_folder: null, auto_adds: [{ kind: "marker",
						value: mode === 19 ? "storage/fresh" : mode === 14 ? "kitBundle/rules/moving.md"
							: mode === 23 || mode === 24 ? "link/current-gate" : "current-gate" }], deny: ["Global"] }] : []),
					...(inaccessible ? [{ name: "sealed", projects_folder: inaccessible }] : []),
				],
				lists: { Private: restricted, Literal: { items: ["tool:w\\*"] },
					...(mode === 16 ? { Overlap: { restricted: true, items: ["skill:private-note*"] }, Exact: { items: ["skill:private-note"] } } : {}),
					...(marker || markerInside || scenario === 12 ? { Global: { items: ["skill:global-note", ...(scenario === 12 ? ["tool:edit"] : [])] } } : {}),
					Mixed: { items: ["tool:edit", "tool:w*", "model:kit-fixture/blocked-*", "provider:kit-hidden*", "mcp:sample", "skill:private-note", "rule:different"] } },
			};
			if (scenario === 12) {
				const clone = p("cfg/simul/kit");
				fs.mkdirSync(path.join(clone, "shelf"), { recursive: true });
				put(path.join(clone, "spheres.json"), JSON.stringify({ ...raw, editors: { simul: { kit_folder: clone } } }, null, 2) + "\n");
				fs.mkdirSync(p(".bun/bin"), { recursive: true });
				fs.symlinkSync(process.execPath, p(".bun/bin/bun"));
				if (index === 50) {
					fs.mkdirSync(p("marker-outside"), { recursive: true });
					fs.symlinkSync(policyFile, p("marker-outside/spheres.json"));
				}
			} else put(policyFile, `${JSON.stringify(raw, null, 2)}\n`);
			if (mode === 7 && inaccessible) fs.chmodSync(path.dirname(inaccessible), 0);
			const env = { HOME: home, XDG_CONFIG_HOME: cfg, XDG_STATE_HOME: stateDir, PI_CODING_AGENT_DIR: agentDir, PATH: process.env.PATH };
			const oracleEnv = { ...discoveryEnv(home, agentDir), ...env };
			const worker = isolatedCommand([process.execPath, "--no-env-file", path.join(repo, "spheres/src/kit/discovery-worker.ts"), "declarative", sdkDir, agentDir, home])!;
			type Cell = Pick<WorkerResult["active"][number], "kind" | "path" | "name"> & {
				open: boolean; tokens: number | null; loadedAs?: string; shadowedBy?: string; list?: string; member?: string; reason: string;
			};
			type Summary = { projects: { path: string; spheres: string[]; checked?: boolean; unchecked?: string; cells: Cell[]; count: number; tokens: number }[] };
			type Draft = { id: string; effect: string; before: Summary; after: Summary; reach: ListReach; warnings: string[] };
			type Reply = Draft & { draft?: Draft; refused?: string; phase?: string };
			const timedOut = (draft: Draft | undefined) => draft && [draft.before, draft.after].some(side => side.projects.some(item => item.unchecked?.startsWith(DISCOVERY_TIMEOUT)));
			async function run<T>(cmd: string[], environment: typeof env, cwd: string, input?: unknown) {
				const operation = input && typeof input === "object" && "op" in input ? ` (${input.op})` : "";
				const command = `${cmd.slice(-5).join(" ")}${operation}`;
				const { code, signal, stdout, stderr } = await transport.run({ cmd, cwd, env: environment,
					input: input === undefined ? undefined : JSON.stringify(input) }, command);
				if (code !== 0) {
					if (cmd.includes("apply") && stdout) {
						const result: Reply = JSON.parse(stdout);
						if (result.phase === "planned" && timedOut(result.draft)) throw new DiscoveryTimeout();
					}
					throw new Error(`${command}: ${code}${signal ? ` (${signal})` : ""}: ${stdout} ${stderr}`);
				}
				return JSON.parse(stdout) as T;
			}
			const invoke = (args: string[], input?: unknown) => run<Draft>([process.execPath, cli, "kit", ...args, "--json"], env, home, input);
			const folders = [a, b, ...((smoke && !pinnedAdoption) || mode === 2 || mode === 22 ? [] : [outside]),
				...(inaccessible ? [inaccessible] : []), ...(mode === 22 ? [checkedProject] : [])];
			// The oracle sees the real tree and on-disk policy. It never receives preview aliases.
			const discover = async (paths = folders) => {
				const activePolicy = readActivePolicy(policyFile, home, () => agentDir).policy;
				const policy = activePolicy.present ? activePolicy.raw : null;
				const results = await Promise.allSettled(paths.map(async cwd => {
					if (cwd === inaccessible && mode === 7) {
						expect(() => fs.accessSync(cwd, fs.constants.R_OK | fs.constants.X_OK)).toThrow();
						return null;
					}
					return JSON.parse(await boundedOutput(worker, { cwd, env: oracleEnv, ms: discoveryLimit(14_000), bytes: 2 * 1024 * 1024,
						input: JSON.stringify({ policy, remotes: [] }) })) as WorkerResult;
				}));
				return results.map(result => {
					if (result.status === "rejected") throw result.reason;
					return result.value;
				});
			};
			const operation = mode === 1 ? { op: "other-list", path: clicked, list: "Mixed", spheres: ["alpha"] }
				: mode === 2 ? { op: "new-list", path: p("agent/skills/global-note/SKILL.md"), list: "New", spheres: ["alpha"], restricted: true }
				: mode === 3 ? { op: "edit", path: moved, fields: { description: "Updated" } }
				: mode === 4 ? { op: "remove", path: clicked }
				: mode === 5 ? { op: "new-list", path: clicked, list: "New", spheres: ["beta"] }
				: mode === 9 ? { op: "new-bundle", name: "created", spheres: ["beta"] }
				: mode === 10 ? { op: "edit", path: clicked, fields: { name: "renamed" } }
				: mode === 13 ? { op: "edit", path: nestedRule, fields: { description: "Updated nested rule" } }
				: mode === 11 ? { op: "deny", path: clicked, spheres: ["alpha"] }
				: mode === 12 ? { op: "replace", path: moved, destination: path.normalize(child) }
				: mode === 16 ? { op: "lift", path: privateSkill, list: "Exact", spheres: ["alpha"] }
				: mode === 17 ? { op: "edit", path: privateSkill, fields: { name: "public-note" } }
				: mode === 18 || mode === 22 ? { op: "deny", path: moved, spheres: ["alpha"] }
				: mode === 19 ? { op: "new-bundle", destination: path.join(storage, "fresh/leaf"), spheres: ["alpha"] }
				: markerRemove ? { op: "remove", path: moved }
				: adopting ? { op: "adopt-bundle", path: given, ...(bundleName ? { name: bundleName } : {}) }
				: { op: "move", path: moved, destination: path.normalize(child) };
			const ids = (rows: { kind: string; name: string; path: string }[]) =>
				rows.map(row => `${row.kind}:${row.name}:${adopting ? canonicalPath(row.path) : row.path}`).sort();
			function compare(side: Summary, actual: (WorkerResult | null)[], projected: boolean) {
				for (const [i, dir] of folders.entries()) {
					const row = side.projects.find(project => project.path === dir)!;
					expect(row).toBeDefined();
					if (!actual[i] || symlink && projected) {
						expect(row.checked).not.toBe(true);
						expect(row.unchecked).toMatch(!actual[i] ? /not accessible/ : /symbolic link/);
						uncheckedHere++;
						continue;
					}
					const uncheckedProvider = ruleSupport || adopting && givenModules.length > 0 &&
						actual[i]!.bundles.some(bundle => bundle === given || bundle === p(`cfg/simul/kit/bundles/${bundleName ?? (mode === 25 ? "alpha" : "path-bundle")}`));
					expect(row.unchecked).toBe(uncheckedProvider ? "Executable providers are not checked" : undefined);
					expect(row.checked).toBe(true);
					expect(row.spheres).toEqual(actual[i]!.spheres);
					const active = actual[i]!.active;
					expect(ids(row.cells.filter(cell => cell.open).map(cell => ({ ...cell, name: cell.loadedAs ?? cell.name })))).toEqual(ids(active));
					expect({ count: row.count, tokens: row.tokens }).toEqual({
						count: active.length, tokens: active.reduce((sum, item) => sum + (item.tokens ?? 0), 0),
					});
					for (const cell of row.cells) {
						if (cell.shadowedBy) expect(active.some(item => (adopting ? canonicalPath(item.path) === canonicalPath(cell.shadowedBy!) : item.path === cell.shadowedBy)
							&& item.kind === cell.kind && item.name === cell.name)).toBe(true);
						if (cell.list) expect(actual[i]!.removals.some(item => item.list === cell.list && item.id === cell.member
							&& cell.reason === (item.sphere ? "deny" : "restricted"))).toBe(true);
					}
					checkedHere++;
				}
			}
			function diskSnapshot(dir = home): [string, string][] {
				return fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => {
					const file = path.join(dir, entry.name), relative = path.relative(home, file);
					if (["state", "data", "cache", "Library", "sealed", "rpc-before.json", "rpc-after.json", "rpc-before.json.module", "rpc-after.json.module",
						"rpc-moved.json", "rpc-moved.json.module", ".omp", ".local"].includes(relative)
						|| relative === "agent/codex-client-version.json" || relative === "agent/cache" || entry.name.endsWith(".lock") || /^agent\/[^/]+\.db(?:-.*)?$/.test(relative)) return [];
					if (entry.isDirectory()) return diskSnapshot(file);
					if (entry.isSymbolicLink()) return [[relative, `link:${fs.readlinkSync(file)}`]];
					return [[relative, fs.readFileSync(file).toString("base64")]];
				}).sort(([a], [b]) => a.localeCompare(b));
			}
			async function compareRpc(snapshot: WorkerResult, label: string) {
				const observed = await oracle(rpcFixture, mode === 2 ? outside : mode === 22 ? checkedProject : a, label, givenModules.length > 0);
				if (givenModules.length) {
					// Every module loads, moved or kept, and reads the same values through its imports.
					const lines = fs.readFileSync(p(`${label}.json.module`), "utf8").trim().split("\n");
					expect(lines.sort()).toEqual(givenModules.map(module => module.value).sort());
				}
				if (mode === 1) {
					expect((observed.tools as string[]).includes("write")).toBe(label === "rpc-before");
				}
				for (const [kind, rows] of [["skill", observed.skills], ["rule", observed.rules]] as const) {
					const active = rows as [string, string][];
					expect(ids(active.filter(([, file]) => path.isAbsolute(file)).map(([name, file]) => ({ name, kind, path: canonicalPath(file) })))).toEqual(
						ids(snapshot.active.filter(row => row.kind === kind)));
				}
			}
			try {
				const rpcProject = mode === 22 ? folders.indexOf(checkedProject) : 0;
				if (marker) await invoke(["consent", "grant", "-", "--yes"], { kind: "plain", target: mode === 19 ? storage : child });
				if (adopting) {
					const volume = process.env.SIMUL_KIT_TEST_OTHER_VOLUME;
					if (scenario === 9 && volume) {
						const otherDisk = fs.realpathSync(fs.mkdtempSync(path.join(volume, "kit-fuzz-")));
						const shelf = p("cfg/simul/shelf");
						const shelfItem = skill(shelf, "prior", "Save before selecting a copied Shelf.");
						const fd = fs.openSync(shelfItem, "a");
						try {
							const original = fs.readFileSync(shelfItem, "utf8"), policy = fs.readFileSync(policyFile, "utf8");
							await invoke(["consent", "grant", "-", "--yes"], { target: otherDisk });
							const setup = await invoke(["plan", "-"], { op: "setup-folder", destination: path.join(otherDisk, "kit") }) as Draft & { steps: { type: string }[] };
							const hold = setup.steps.findIndex(step => step.type === "hold-original");
							expect(hold).toBeGreaterThan(0);
							const stopped = await transport.run({ cmd: [process.execPath, cli, "kit", "apply", setup.id, setup.effect, "--yes", "--json"],
								env: { ...env, SIMUL_KIT_TEST_CRASH: `receipt:${hold}` }, cwd: home }, "Apply Shelf setup to a different disk");
							expect(stopped.signal).toBe("SIGKILL");
							fs.writeSync(fd, "\nHeld Shelf save.\n");
							await expect(invoke(["recover", setup.id, "finish", "--yes"])).rejects.toThrow("The Shelf changed");
							await invoke(["recover", setup.id, "put-back", "--yes"]);
							expect(fs.readFileSync(shelfItem, "utf8")).toBe(original + "\nHeld Shelf save.\n");
							expect(fs.readFileSync(policyFile, "utf8")).toBe(policy);
						} finally {
							fs.closeSync(fd);
							fs.rmSync(otherDisk, { recursive: true, force: true });
							fs.rmSync(shelf, { recursive: true, force: true });
						}
					}
					const setup = await invoke(["plan", "-"], scenario === 12
						? { op: "init-existing", destination: p("cfg/simul/kit") } : { op: "setup-folder" });
					await invoke(["apply", setup.id, setup.effect, "--yes"]);
					if (scenario === 12) await invoke(["consent", "grant", "-", "--yes"], { target: p("cfg/simul/kit") });
					await invoke(["consent", "grant", "-", "--yes"], { kind: "plain", target: given });
					if (scenario === 1) {
						const occupied = mode === 25 ? p("cfg/simul/kit/bundles/.attach/alpha/.agents") : p("cfg/simul/kit/bundles/path-bundle");
						put(path.join(occupied, "keep"), "occupied");
						const previous = diskSnapshot();
						await expect(invoke(["plan", "-"], operation)).rejects.toThrow(/attachment path is occupied|already in use/);
						expect(diskSnapshot()).toEqual(previous);
						fs.rmSync(occupied, { recursive: true });
						if (mode === 25) fs.rmdirSync(path.dirname(occupied));
					}
					if (scenario === 3) {
						const open = await invoke(["plan", "-"], { op: "edit", path: givenSkill, fields: { description: "Earlier edit" } });
						await invoke(["apply", open.id, open.effect, "--yes"]);
						await expect(invoke(["plan", "-"], operation)).rejects.toThrow(`Open Undo entry ${open.id}`);
						await invoke(["done", open.id, "--yes"]);
					}
				}
				const before = await discover();
				if (sampleRpc) await compareRpc((mode === 2 ? (await discover([outside]))[0] : before[rpcProject])!, "rpc-before");
				const disk = diskSnapshot();
				const draft = await invoke(["plan", "-"], mode === 2 ? operation
					: { ...operation, projects: mode === 22 ? [checkedProject] : folders });
				if (timedOut(draft)) throw new DiscoveryTimeout();
				compare(draft.before, before, false);
				if (adopting) expect(draft.warnings.filter(warning => warning.startsWith("Keep provider at")).sort()).toEqual(
					givenModules.filter(module => module.keep).map(module => `Keep provider at ${path.join(given, module.name)}: ${module.keep}`).sort());
				if (mode === 1) for (const member of ["tool:edit", "tool:w*", "model:kit-fixture/blocked-*", "provider:kit-hidden*"])
					expect(draft.reach.policyChanges).toContainEqual(expect.objectContaining({ sphere: "alpha", member, after: expect.objectContaining({ open: false }) }));
				if (mode === 2) {
					expect(draft.after.projects.some(project => project.path === outside)).toBe(false);
					expect(draft.reach.policyChanges).toContainEqual(expect.objectContaining({ sphere: null, member: "skill:global-note", after: expect.objectContaining({ open: false }) }));
				}
				if (marker) {
					const was = draft.before.projects.find(project => project.path === a), now = draft.after.projects.find(project => project.path === a);
					expect(was?.cells.find(cell => cell.path === global)?.open).toBe(!markerRemove);
					expect(now?.cells.find(cell => cell.path === global)?.open).toBe(markerRemove);
					expect(now?.spheres.includes("marker")).toBe(!markerRemove);
				}
				if (mode === 22) {
					expect(draft.reach.copies).toContain(native!);
					const noCheck = await invoke(["plan", "-"], operation);
					expect(noCheck.reach.copies).not.toContain(native!);
					const original = fs.readFileSync(native!);
					fs.unlinkSync(native!);
					const apply = [process.execPath, cli, "kit", "apply", draft.id, draft.effect, "--yes", "--json"];
					try { await expect(run(apply, env, home)).rejects.toThrow("The draft changed: review it again"); }
					finally { fs.writeFileSync(native!, original); }
				}
				if (mode === 16) expect(draft.after.projects.find(project => project.path === a)?.cells.find(cell => cell.path === privateSkill)).toMatchObject({ open: false, reason: "restricted", member: "skill:private-*" });
				if (mode === 18) expect(draft.reach.copies).toEqual([moved, duplicate!, native!].sort());
				if (index === 0 && !adopting) expect(draft.after.projects.find(project => project.path === a)?.cells.find(cell => cell.path === path.join(child, "rules/moving.md"))).toMatchObject({ open: false, shadowedBy: duplicate });
				if (mode === 15 && inaccessible) {
					const apply = [process.execPath, cli, "kit", "apply", draft.id, draft.effect, "--yes", "--json"];
					fs.chmodSync(path.dirname(inaccessible), 0);
					try { await expect(run(apply, env, home)).rejects.toThrow("The draft changed: review it again"); }
					finally { fs.chmodSync(path.dirname(inaccessible), 0o700); }
					expect(diskSnapshot()).toEqual(disk);
				}
				if (mode === 17) {
					const apply = [process.execPath, cli, "kit", "apply", draft.id, draft.effect, "--yes", "--json"];
					const original = fs.readFileSync(policyFile);
					restricted.items = ["skill:public-*"];
					put(policyFile, `${JSON.stringify(raw, null, 2)}\n`);
					try { await expect(run(apply, env, home)).rejects.toThrow("The draft changed: review it again"); }
					finally { fs.writeFileSync(policyFile, original); }
					expect(diskSnapshot()).toEqual(disk);
				}
				try { await invoke(["apply", draft.id, draft.effect, "--yes"]); }
				catch (error) {
					if (error instanceof DiscoveryTimeout) expect(diskSnapshot()).toEqual(disk);
					throw error;
				}
				const after = await discover();
				if (adopting) {
					const logical = (rows: WorkerResult["active"]) => rows.map(row => {
						const file = canonicalPath(row.path);
						const kit = p(`cfg/simul/kit/bundles/${bundleName ?? (mode === 25 ? "alpha" : "path-bundle")}`);
						return `${row.kind}:${row.name}:${file === kit || file.startsWith(kit + path.sep) ? given + file.slice(kit.length) : file}`;
					}).sort();
					for (const [i, snapshot] of after.entries()) if (snapshot && before[i]) expect(logical(snapshot.active)).toEqual(logical(before[i]!.active));
					if (mode === 25) expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).spheres[0].projects_folder).toBe("~/project");
					const record = JSON.parse(fs.readFileSync(policyFile, "utf8")).editors.simul.adopted_bundles[bundleName ?? (mode === 25 ? "alpha" : "path-bundle")];
					const kept = givenModules.filter(module => module.keep).map(module => module.name).sort();
					expect(record.source_modules?.toSorted()).toEqual(kept.length ? kept : undefined);
					expect(record.source_entries).toEqual(markerInside ? ["rules"] : undefined);
					expect(record.keep_source).toBe(kept.length || markerInside ? true : undefined);
					for (const module of givenModules) {
						const entry = module.name.split("/")[0];
						expect(record.entries.includes(entry)).toBe(!module.keep);
						expect(fs.lstatSync(path.join(given, entry)).isSymbolicLink()).toBe(!module.keep);
					}
					for (const entry of supportEntries) expect(record.entries).toContain(entry);
					if (renamed) {
						// The Kit copy sits under its new name; omp loads it through the attachment.
						const store = p(`cfg/simul/kit/bundles/${bundleName}`);
						const attachment = p(`cfg/simul/kit/bundles/.attach/${bundleName}/${path.basename(given)}`);
						expect(fs.realpathSync(attachment)).toBe(store);
						const policy = JSON.parse(fs.readFileSync(policyFile, "utf8"));
						expect(policy.editors.simul.adopted_bundles[bundleName!].entries).not.toContain("bin");
					}
					if (markerInside) {
						// The marker keeps a real file inside the project; the rule entry
						// that holds it stays, so the sphere and its denies keep matching.
						expect(fs.lstatSync(givenRule!).isSymbolicLink()).toBe(false);
						expect(fs.realpathSync(givenRule!)).toBe(givenRule);
						// Another rule of the same name may win the load; the marker only needs
						// the file to stay inside the project, where its sphere still matches.
						expect(after[0]?.spheres).toContain("inside-marker");
						expect(after[0]?.active.some(row => row.path === global)).toBe(false);
						expect(record.entries).not.toContain("rules");
					}
					if (scenario === 5) {
						const other = path.join(path.dirname(home), `clone-${index}`);
						try {
							const clone = path.join(other, "kit");
							fs.cpSync(p("cfg/simul/kit"), clone, { recursive: true, verbatimSymlinks: true });
							const cloneCfg = path.join(other, "cfg");
							fs.mkdirSync(path.join(cloneCfg, "simul"), { recursive: true });
							fs.mkdirSync(path.join(other, path.relative(home, given)), { recursive: true });
							fs.copyFileSync(policyFile, path.join(clone, "spheres.json"));
							const otherState = path.join(other, "state");
							const cloneEnv = { ...env, HOME: other, XDG_CONFIG_HOME: cloneCfg, XDG_STATE_HOME: otherState, PI_CODING_AGENT_DIR: path.join(other, "agent") };
							const cloneCli = (args: string[], input?: unknown) => run([process.execPath, cli, "kit", ...args, "--json"], cloneEnv, other, input);
							await cloneCli(["init", "--existing", clone]);
							const moved = path.join(clone, "bundles", mode === 25 ? "alpha" : "path-bundle", path.relative(given, givenSkill!));
							expect(fs.realpathSync(path.join(other, path.relative(home, givenSkill!)))).toBe(moved);
							for (const module of givenModules.filter(module => !module.keep))
								expect(fs.realpathSync(path.join(other, path.relative(home, given), module.name))).toBe(path.join(clone, "bundles", mode === 25 ? "alpha" : "path-bundle", module.name));
							await expect(cloneCli(["plan", "-"], { op: "new-list", path: moved, list: "No", spheres: ["alpha"] })).rejects.toThrow("No local consent");
							expect(fs.existsSync(path.join(otherState, "simul/kit-consent.json"))).toBe(false);
						} finally { fs.rmSync(other, { recursive: true, force: true }); }
					}
				}
				compare(draft.after, after, true);
				if (draft.reach) for (const snapshot of [...before, ...after]) if (snapshot) {
					for (const row of [...snapshot.active, ...snapshot.candidates])
						if (`${row.kind}:${row.name}` === draft.reach.item) expect(draft.reach.copies).toContain(row.path);
				}
				if (sampleRpc) {
					const observed = (mode === 2 ? (await discover([outside]))[0] : after[rpcProject])!;
					if (mode === 2) expect(observed.active.some(row => row.path === global)).toBe(false);
					await compareRpc(observed, "rpc-after");
				}
				if (scenario === 12) {
					await invoke(["done", draft.id, "--yes"]);
					const adoptedDisk = diskSnapshot();
					const remove = await invoke(["plan", "-"], { op: "remove", path: clicked, projects: folders });
					if (timedOut(remove)) throw new DiscoveryTimeout();
					await invoke(["apply", remove.id, remove.effect, "--yes"]);
					const shelved = await discover();
					compare(remove.after, shelved, true);
					const source = p("cfg/simul/kit"), target = p(index === 50 ? "cfg/simul/deeper/kit" : "relocated/deeper/kit"), original = fs.readFileSync(policyFile);
					fs.mkdirSync(path.dirname(target), { recursive: true });
					const moveEnv = { ...env, XDG_DATA_HOME: p("data"), SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([given]) };
					async function moveKit(from: string, to: string, id: string) {
						const args = [process.execPath, cli, "move"], plan = await run<{ refuse: string | null }>(
							[...args, "plan", "--from", from, "--to", to, "--projects", "-", "--json"], moveEnv, home, folders);
						expect(plan.refuse).toBeNull();
						const apply = [...args, "apply", "--plan", "-", "--exec-id", id, "--json"];
						const stages = ["fence:kit", "after:kit-bridge-stage", "after:kit-bridge-link", "worker-before-receipt:omp",
							"after-side-effect:omp", "after:kit-bridge-switch", "after:kit-bridge-final-link", "before:kit-bridge-disposal",
							"started:kit-bridge-disposal", "after:kit-bridge-disposal", "after:kit-bridge-copy-switch", "before-launch:omp"];
						const slot = (Math.floor(index / 19) + (id === "kit-back" ? 5 : 0) + 2) % stages.length, point = stages[slot];
						const beforeNative = slot < 3 || slot >= 10, lostReceipt = slot === 3;
						const sessions = path.join(agentDir, "sessions"), serial = `${String(index).padStart(11, "0")}${id === "kit-back" ? "2" : "1"}`;
						const sessionId = `00000000-0000-4000-a000-${serial}`, sessionName = `2026-01-01T00-00-00.000Z_${sessionId}.jsonl`;
						const tail = JSON.stringify({ type: "custom", id: "probe", data: "Trace the complete session." }) + "\n";
						if (lostReceipt) put(path.join(sessions, `--${from.slice(1).replaceAll("/", "-")}--`, sessionName),
							JSON.stringify({ type: "session", version: 3, id: sessionId, cwd: from, timestamp: "2026-01-01T00:00:00.000Z" }) + "\n" + tail);
						const stopped = await transport.run({ cmd: apply, env: { ...moveEnv, SIMUL_MOVE_TEST_CRASH: point },
							cwd: home, input: JSON.stringify(plan) }, "Stop move during policy cutover");
						if (lostReceipt) expect(JSON.parse(stopped.stdout).outcome).toBe("unknown");
						else expect(stopped.signal, stopped.stdout + stopped.stderr).toBe("SIGKILL");
						// A completely new omp process must load every provider exactly once
						// and retain the same declarative items and denies across the rename.
						const label = `state/rpc-${id}-${slot}`, expected = (id === "kit-back" ? after : shelved)[rpcProject]!;
						const started = await oracle(rpcFixture, a, label, true);
						const trace = fs.readFileSync(p(`${label}.json.trace`), "utf8");
						expect(fs.readFileSync(p(`${label}.json.module`), "utf8").trim().split("\n").sort(), trace)
							.toEqual(givenModules.map(module => module.value).sort());
						for (const [kind, rows] of [["skill", started.skills], ["rule", started.rules]] as const)
							expect(rows.filter(([, file]: [string, string]) => path.isAbsolute(file)).map(([name]: [string, string]) => name).sort(), trace)
								.toEqual(expected.active.filter(row => row.kind === kind).map(row => row.name).sort());
						expect(started.tools, trace).not.toContain("edit");
						if (index === 50 && id === "kit-forward") {
							for (const [dir, matches] of [[p("cfg/simul"), true], [p("marker-outside"), false]] as const) {
								const label = `state/rpc-containment-${matches}`, state = await oracle(rpcFixture, dir, label);
								const records = fs.readFileSync(p(`${label}.json.trace`), "utf8").trim().split("\n").map(line => JSON.parse(line));
								expect(records.find(row => row.role === "main")?.spheres?.includes("bridge-marker") ?? false).toBe(matches);
								expect(state.tools.includes("edit")).toBe(!matches);
								expect(state.skills.some(([name]: [string]) => name === "global-note")).toBe(!matches);
							}
							const dependency = path.join(path.dirname(given), "outside-lib.ts"), parked = `${dependency}.park`;
							fs.renameSync(dependency, parked);
							try {
								// Damage an unrelated, retained file. The move must not let a
								// failed module roll back the surviving declarative policy.
								const label = "state/rpc-missing", degraded = await oracle(rpcFixture, a, label, true);
								const records = fs.readFileSync(p(`${label}.json.trace`), "utf8").trim().split("\n").map(line => JSON.parse(line));
								const startup = records.find(row => row.role === "main");
								expect(startup.status).toBe("applied");
								expect(startup.warnings.some((s: string) => s.includes("move-retained.ts") && s.includes("outside-lib.ts"))).toBe(true);
								expect(degraded.tools).not.toContain("edit");
								expect(degraded.skills).toEqual(started.skills);
								expect(degraded.rules).toEqual(started.rules);
							} finally { fs.renameSync(parked, dependency); }
						}
						const temp = p("state/racing-edit.json");
						put(temp, JSON.stringify({ ...raw, racing_write: true }));
						const blocked = await transport.run({ cmd: ["/bin/sh", path.join(repo, "spheres/tools/spheres-write.sh"),
							policyFile, `${policyFile}.lock`, temp, "present"], env: moveEnv, cwd: home, input: original.toString() }, "Race policy cutover");
						expect(blocked.code).not.toBe(0);
						expect(blocked.stdout + blocked.stderr).toContain(`Finish the folder move ${id}`);
						expect(fs.existsSync(from)).toBe(beforeNative);
						const restored = await run([...args, "recover", "--exec-id", id, "--json"], moveEnv, home);
						if (beforeNative) {
							expect(restored).toMatchObject({ outcome: "refused", moved: false });
							expect(await run([...args, "apply", "--plan", "-", "--exec-id", `${id}-resume`, "--json"], moveEnv, home, plan))
								.toMatchObject({ outcome: "success", failed: [] });
						} else {
							expect(restored.outcome, JSON.stringify(restored.recovery)).toBe("success");
							expect(restored.failed).toEqual([]);
						}
						if (lostReceipt) {
							const matches = fs.readdirSync(sessions, { recursive: true, encoding: "utf8" }).filter(file => path.basename(file) === sessionName);
							expect(matches).toHaveLength(1);
							const file = path.join(sessions, matches[0]), contents = fs.readFileSync(file, "utf8");
							expect(JSON.parse(contents.split("\n", 1)[0])).toMatchObject({ id: sessionId, cwd: to });
							expect(contents.slice(contents.indexOf("\n") + 1)).toBe(tail);
							fs.unlinkSync(file);
						}
					}
					await moveKit(source, target, "kit-forward");
					const actual = await discover();
					const labels = (row: WorkerResult | null, root: string) => row?.active.map(item =>
						`${item.kind}:${item.name}:${item.path.startsWith(`${root}/`) ? item.path.slice(root.length) : item.path}`).sort();
					for (const [i, row] of actual.entries()) expect(labels(row, target)).toEqual(labels(shelved[i], source));
					if (sampleRpc) await compareRpc(actual[rpcProject]!, "rpc-moved");
					await invoke(["undo", remove.id, "--yes"]);
					for (const [i, row] of (await discover()).entries()) expect(labels(row, target)).toEqual(labels(after[i], source));
					await moveKit(target, source, "kit-back");
					expect(fs.readFileSync(policyFile)).toEqual(original);
					expect(diskSnapshot()).toEqual(adoptedDisk);
				} else if (scenario === 7) {
					const fd = fs.openSync(givenSkill!, "a");
					try {
						const stopped = await transport.run({ cmd: [process.execPath, cli, "kit", "undo", draft.id, "--yes", "--json"],
							env: { ...env, SIMUL_KIT_TEST_CRASH: "done" }, cwd: home }, "Undo adoption with an open handle");
						expect(stopped.signal).toBe("SIGKILL");
						const marker = "\nSave after Undo.\n";
						fs.writeSync(fd, marker);
						const parent = JSON.parse(fs.readFileSync(p("state/simul/kit-journal", `${draft.id}.json`), "utf8"));
						const result = await invoke(["recover", parent.undo, "finish", "--yes"]) as Draft & { kept: string[] };
						expect(result.kept).toHaveLength(1);
						expect(fs.readFileSync(path.join(result.kept[0], path.relative(path.join(given, "skills"), givenSkill!)), "utf8").endsWith(marker)).toBe(true);
						fs.rmSync(path.dirname(result.kept[0]), { recursive: true });
					} finally { fs.closeSync(fd); }
				} else await invoke(["undo", draft.id, "--yes"]);
				if (scenario !== 12) {
					const restored = await discover();
					expect(restored.map(value => value?.active.map(row => JSON.stringify(row)).sort())).toEqual(
						before.map(value => value?.active.map(row => JSON.stringify(row)).sort()));
					expect(diskSnapshot()).toEqual(disk);
				}
				if (mode === 19) expect(fs.existsSync(path.join(storage, "fresh"))).toBe(false);
				retry = undefined;
				checked += checkedHere;
				unchecked += uncheckedHere;
				if (++done % 25 === 0) console.log(`Kit fuzz: ${done}/${fuzzCases} cases, ${checked} checked and ${unchecked} unchecked snapshots`);
			} catch (error) {
				if (error instanceof DiscoveryTimeout) {
					timeouts++;
					if (retry === undefined) {
						retry = position;
						console.log(`Kit fuzz: discovery deadline at seed=${seed} case=${index}; retry this case once`);
						continue;
					}
					failed = true;
					throw new Error(`Kit oracle inconclusive: discovery missed its deadline twice at seed=${seed} case=${index}`, { cause: error });
				}
				failed = true;
				throw new Error(`seed=${seed} case=${index} op=${JSON.stringify(operation)}`, { cause: error });
			} finally {
				if (inaccessible) fs.chmodSync(path.dirname(inaccessible), 0o700);
				if (failed && scenario === 12) unsealScratchDir(home);
				fs.rmSync(home, { recursive: true, force: true });
			}
		}
	}));
	for (const transport of transports) transport.close();
	console.log(`Kit fuzz: ${done}/${fuzzCases} cases, ${checked} checked and ${unchecked} unchecked project snapshots, ${timeouts} discovery deadlines, seed ${seed}`);
	for (const result of results) if (result.status === "rejected") throw result.reason;
}, fuzzCases > smokeIndices.length ? 14_400_000 : 59_000);
