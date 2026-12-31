import { afterAll, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath } from "../src/anchors.ts";
import { discoverKit, discoveryFailure } from "../src/kit/discover.ts";
import { DISCOVERY_TIMEOUT, discoveryEnv, discoveryLimit, DiscoveryTimeout, isolatedCommand, workerReply } from "../src/kit/discovery-isolation.ts";
import { awaitProcessSignals } from "../src/procs.ts";
import { KitOracleTransport } from "./kit-oracle-transport.ts";
import { readActivePolicy } from "../src/kit/deny-policy.ts";
import { runJobs, type WorkerResult } from "../src/kit/discovery-worker.ts";
import type { ListReach } from "../src/kit/deny.ts";
import { patch, type Edit } from "../src/kit/engine/fields";
import type { Plan } from "../src/kit/engine/steps";
import { installedOmp, runHostedWorker } from "../src/kit/omp-host.ts";
import "./omp-natives.ts";
import { startOnce } from "./start-once.ts";
import { projectKit, scanKit, type KitScan } from "../src/kit/scan.ts";
import { markProjectDenies } from "../src/kit/read-cli.ts";
import { rpcSession } from "../src/rpc.ts";
import { spheresFileFrom, type Raw } from "../src/spheres-file.ts";
import { basedOn, prepareBasedOn, stageBasedOn } from "../src/based-on.ts";
import { editSpheresFile } from "../src/edit.ts";
import { HANG_MS, scratch } from "./scratch.ts";

const root = scratch("scan");
let stopFuzz: (() => Promise<unknown>) | undefined;
afterAll(async () => {
	// Bun can time out the test while an async discovery or RPC still runs.
	// Keep the scratch tree until that case finishes its own cleanup.
	await stopFuzz?.();
	fs.rmSync(root, { recursive: true, force: true });
}, 120_000);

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
// Checks take the omp profile from this process; a profile from the shell that runs the tests must not reach the fixtures.
delete process.env.OMP_PROFILE;
delete process.env.PI_PROFILE;
const repo = path.resolve(import.meta.dir, "../..");
const omp = installedOmp(root);
const hasOmp = Boolean(omp && isolatedCommand([process.execPath]));
// The CLI cases name their whole environment; give them the addon that omp-natives found.
const nativesEnv: Record<string, string> = process.env.PI_NATIVES_DIR ? { PI_NATIVES_DIR: process.env.PI_NATIVES_DIR } : {};

/**
 * A stand-in for omp at version 9.9.9: a compiled executable, since the sandbox
 * runs only the executable it names. `body` runs in place of omp's startup. The
 * empty natives folder stands for the addon that a real omp unpacks.
 *
 * The fake starts once here. In the CLI, the first start is the `omp --version`
 * probe of `installedOmp`, which gives up at 2.5 s: the scan then has no omp
 * and checks no project.
 */
function fakeOmp(dir: string, body: string): Record<string, string> {
	const source = put(path.join(dir, "fake-omp.ts"), `if (process.argv.includes("--version")) { console.log("omp/9.9.9"); process.exit(0); }\n${body}\n`);
	const executable = path.join(dir, "bin", "omp");
	const built = Bun.spawnSync([process.execPath, "build", "--compile", source, "--outfile", executable], { cwd: dir, stdout: "ignore", stderr: "pipe" });
	if (!built.success) throw new Error(built.stderr.toString());
	startOnce(executable);
	fs.mkdirSync(path.join(dir, "natives", "9.9.9"), { recursive: true });
	return { PATH: `${path.join(dir, "bin")}:/usr/bin:/bin`, PI_NATIVES_DIR: path.join(dir, "natives") };
}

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
	const symlink = skill(p("linkers"), "kit-linked", "Linked skill.");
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
		KIT_OBSERVER: output, TMPDIR: f.home, ...nativesEnv,
		...(label.startsWith("state/") && { SIMUL_SPHERES_TRACE: `${output}.trace` }),
	}, args: ["--offline", "--no-ui", "--no-lsp", "--no-title", "--no-prewalk", "--no-session", "--model", "kit-fixture/fixture-model", "--only-mcp=off-in-file", "--extension", f.oracle],
	commands: [{ id: "state", type: "get_state" }, { id: "commands", type: "get_available_commands" }],
	until: () => fs.existsSync(output) && (!module || fs.existsSync(`${output}.module`)), timeoutMs: HANG_MS, settleMs: 0 });
	if (rpc.timedOut || !fs.existsSync(output) || module && !fs.existsSync(`${output}.module`) || !rpc.responses.state || !rpc.responses.commands)
		throw new Error(`Scratch omp ${label} did not finish (ready=${rpc.ready}, deadline=${rpc.timedOut}, responses=${Object.keys(rpc.responses)}, exit=${rpc.exit}): ${rpc.stderr}`);
	return { ...JSON.parse(fs.readFileSync(output, "utf8")), responses: rpc.responses };
}

function cells(discovery: Awaited<ReturnType<typeof discoverKit>>, kind: string) {
	return discovery.cells.filter(c => c.state === "open" && c.kind === kind).map(c => [c.loadedAs, canonicalPath(c.loadedFrom!)]).sort();
}

// These cases run the omp on PATH, as Kit does.
// Set SIMUL_KIT_REQUIRE_ORACLE=1 to make a missing dependency fail a release gate.
if (process.env.SIMUL_KIT_REQUIRE_ORACLE === "1") test("omp is installed and the discovery sandbox works", () => expect(hasOmp).toBe(true));
test.if(hasOmp)("omp loads a bundle entry after its atomic swap and before policy publication", async () => {
	const f = fixture("adopt-swap"), policy = f.p("cfg/simul/spheres.json"), old = fs.readFileSync(policy, "utf8");
	fs.chmodSync(f.unreadable, 0o644);
	const file = rule(f.alpha, "atomic-swap", "This rule must stay available while adoption publishes.");
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"),
		XDG_DATA_HOME: f.p("data"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, ...nativesEnv };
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
	// One crash scenario: nine CLI runs (two of them check with omp) and one live omp, each step on the one before.
	// Measured 7.5-12 s alone at load average 50-140.
}, 120_000);
test.if(hasOmp)("scratch omp agrees on single and overlapping spheres, without starting MCP in discovery", async () => {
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
		const old = process.env.KIT_FIXTURE_SECRET;
		process.env.KIT_FIXTURE_SECRET = "synthetic";
		const [alpha, trusted] = await Promise.allSettled([
			discoverKit("alpha", {}, kit),
			process.platform === "darwin" ? discoverKit("alpha", { trust: [executable] }, kit) : undefined,
		]).finally(() => {
			if (old === undefined) delete process.env.KIT_FIXTURE_SECRET;
			else process.env.KIT_FIXTURE_SECRET = old;
		});
		if (alpha.status === "rejected") throw alpha.reason;
		if (trusted.status === "rejected") throw trusted.reason;
		const discovery = alpha.value;
		expect(discovery.notices.filter(n => n.message.startsWith("Not checked"))).toEqual([]);
		expect(discovery.cells.find(c => c.name === "off-in-file")?.state).toBe("closed");
		expect(discovery.cells.find(c => c.name === "none")?.state).toBe("open");
		expect(discovery.cells.find(c => c.name === "loopback-fixture")?.tokens).toBeUndefined();
		expect(discovery.cells.find(c => c.path === executable)?.reason).toBe("Executable provider did not run");
		if (trusted.value) {
			expect(trusted.value.cells.find(c => c.name === "no-ambient-credentials")).toMatchObject({ kind: "command", state: "unknown" });
			expect(trusted.value.cells.find(c => c.name === "leaked")).toBeUndefined();
		}
		expect(fs.existsSync(f.childMarker)).toBe(false);
		expect(fs.existsSync(f.execMarker)).toBe(false);
		expect(connections).toBe(0);
	} finally { server.stop(true); }
});

// Give each live omp its own state and agent directory. Do not start the
// live process until the SDK worker finishes, so they do not compete at startup.
for (const name of ["alpha", "beta"] as const) {
	test.if(hasOmp)(`scratch omp and discovery agree for ${name}`, async () => {
		const f = fixture(`live-${name}`);
		put(path.join(f.also, "mcp.json"), JSON.stringify({ mcpServers: {
			"off-in-file": { command: f.mcpChild, enabled: false },
		} }));
		const kit = scanKit({ policy: spheresFileFrom(f.raw, f.home), home: f.home, agentDir: f.agentDir, chezmoi: false });
		const discovered = await discoverKit(name, {}, kit);
		expect(discovered.notices.filter(n => n.message.startsWith("Not checked"))).toEqual([]);
		expect(discovered.status).toBe("checked");
		if (name === "alpha") {
			expect(discovered.spheres).toEqual(["alpha"]);
			expect(discovered.cells.find(c => c.name === "publish-ok")).toMatchObject({ state: "closed", list: "restricted" });
			expect(discovered.cells.find(c => c.name === "publish-no")).toMatchObject({ list: "restricted", policyClose: { reason: "restricted", member: "skill:publish-*" } });
			expect(discovered.cells.find(c => c.path === f.packageSkill)?.owner?.kind).toBe("package");
			expect(discovered.cells.find(c => c.name === "global-off")?.reason).toBe("Disabled in omp settings");
			expect(discovered.cells.find(c => c.name === "unreadable")).toBeUndefined();
			expect(kit.notices.some(n => n.path === f.unreadable)).toBe(true);
		} else {
			expect(discovered.spheres).toEqual(["beta", "alpha"]);
			expect(discovered.cells.find(c => c.name === "publish-ok")?.state).toBe("open");
			expect(discovered.cells.filter(c => c.name === "double").map(c => c.state)).toEqual(["closed", "closed"]);
			expect(discovered.cells.find(c => c.name === "kit-linked")?.loadedFrom).toBeDefined();
		}
		const observed = await oracle(f, name === "alpha" ? f.projects : f.overlap, name);
		const paths = (list: [string, string][]) => list.filter(([, file]) => path.isAbsolute(file)).map(([id, file]) => [id, canonicalPath(file)]).sort();
		expect(cells(discovered, "skill")).toEqual(paths(observed.skills));
		expect(cells(discovered, "rule")).toEqual(paths(observed.rules));
		const commands = observed.responses.commands.data.commands.filter((c: {source: string; name: string}) => c.source === "file" && c.name.startsWith("kit-")).map((c: {name: string}) => c.name).sort();
		expect(cells(discovered, "command").map(([id]) => id)).toEqual(commands);
		const task = observed.responses.state.data.dumpTools.find((tool: {name: string}) => tool.name === "task");
		const winner = discovered.cells.find(c => c.kind === "agent" && c.name === "fixture-agent" && c.state === "open");
		expect(winner?.description).toBe("Global agent wins.");
		expect(task.description).toContain("Global agent wins.");
		expect(task.description).not.toContain("agent loses.");
		expect(observed.responses.state.data.dumpTools.some((t: {name: string}) => t.name.includes("off_in_file"))).toBe(false);
		expect(fs.existsSync(f.childMarker)).toBe(false);
	});
}

// One test per model choice: each starts a live omp and runs a model turn.
for (const [provider, modelId, denied] of [["kit-fixture", "blocked-model", false], ["kit-hidden", "provider-model", false],
	["kit-fixture", "blocked-model", true], ["kit-hidden", "provider-model", true]] as const)
test.if(hasOmp)(`a live omp session blocks a wildcard tool call and corrects both denied model choices: ${provider}/${modelId} ${denied ? "denied" : "allowed"}`, async () => {
	const f = fixture(`live-dispatch-${provider}-${denied ? "denied" : "allowed"}`);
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
		const endpoint = { baseUrl: `http://127.0.0.1:${server.port}/v1`, api: "openai-completions", auth: "none" };
		put(f.p("agent/models.yml"), Bun.YAML.stringify({ providers: {
			"kit-fixture": { ...endpoint, models: [{ id: "fixture-model" }, { id: "blocked-model" }] },
			"kit-hidden": { ...endpoint, models: [{ id: "provider-model" }] },
		} }));
		put(f.p("cfg/simul/spheres.json"), JSON.stringify({ version: 2, owner: "tools",
			spheres: [{ name: "alpha", projects_folder: f.projects, deny: denied ? ["Mixed"] : [] }],
			lists: { Mixed: { items: ["tool:w*", "model:kit-fixture/blocked-*", "provider:kit-hidden*"] } } }));
		const rpc = await rpcSession({ omp: exec, cwd: f.projects, env: {
			HOME: f.home, PATH: "/opt/homebrew/bin:/usr/bin:/bin", PI_CONFIG_DIR: ".omp", PI_CODING_AGENT_DIR: f.agentDir,
			XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"), XDG_CACHE_HOME: f.p("cache"),
			TMPDIR: f.home, ...nativesEnv,
		}, args: ["--offline", "--no-ui", "--no-lsp", "--no-title", "--no-prewalk", "--no-session", "--model", "kit-fixture/fixture-model"],
		commands: [{ id: "model", type: "set_model", provider, modelId }],
		stages: [{ after: seen => Boolean(seen.responses.model), commands: [{ id: "prompt", type: "prompt", message: "Try the scratch write." }] }],
		done: seen => seen.frames.some(frame => frame.type === "agent_end"), timeoutMs: HANG_MS, settleMs: 0 });
		if (rpc.timedOut || rpc.eof) throw new Error(`The scratch model did not finish: ${rpc.stderr}\n${JSON.stringify(rpc.responses)}`);
		expect(requested[0]).toBe(denied ? "fixture-model" : modelId);
		expect(requested.length).toBeGreaterThanOrEqual(2);
		expect(fs.existsSync(output)).toBe(!denied);
	} finally { server.stop(true); }
});

test("global skill owners distinguish a plain folder, both npx skills locks and a repository link", () => {
	const f = fixture("skill-owners"), agents = f.p(".agents");
	const plain = skill(agents, "herdr", "Local skill.");
	const installed = skill(agents, "installed", "Installed skill.");
	const linked = skill(f.p("linker-tools"), "linker", "Repository skill.");
	fs.mkdirSync(f.p("linker-tools/.git"));
	fs.symlinkSync(path.dirname(linked), f.p(".agents/skills/linker"));
	const scan = () => scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), consent: [], chezmoi: false });
	const old = process.env.XDG_STATE_HOME;
	try {
		process.env.XDG_STATE_HOME = f.p("state");
		const lock = put(f.p(".agents/.skill-lock.json"), JSON.stringify({ version: 3, skills: { installed: {}, rules: {} } }));
		fs.mkdirSync(f.p(".agents/rules"), { recursive: true });
		fs.symlinkSync(linked, f.p(".agents/rules/SKILL.md"));
		const kit = scan();
		expect(kit.items.find(i => i.path === plain)?.owner?.kind).toBe("unmanaged");
		expect(kit.items.find(i => i.path === f.p(".agents/rules/SKILL.md"))?.owner)
			.toMatchObject({ link: f.p(".agents/rules/SKILL.md"), reason: "Link to the linker-tools repo" });
		expect(kit.items.find(i => i.path === installed)?.owner).toMatchObject({ kind: "skills-cli", reason: "Installed by npx skills", writable: false });
		expect(kit.items.find(i => i.path === f.p(".agents/skills/linker/SKILL.md"))?.owner)
			.toMatchObject({ link: f.p(".agents/skills/linker"), source: linked, reason: "Link to the linker-tools repo", writable: false });
		fs.symlinkSync("../../gone", f.p(".agents/skills/broken"));
		expect(scan().items.find(i => i.name === "broken")?.owner)
			.toMatchObject({ link: f.p(".agents/skills/broken"), reason: "Broken link" });
		fs.unlinkSync(lock);
		put(f.p("state/skills/.skill-lock.json"), JSON.stringify({ version: 3, skills: { herdr: {} } }));
		const next = scan();
		expect(next.items.find(i => i.path === plain)?.owner?.kind).toBe("skills-cli");
		expect(next.items.find(i => i.path === installed)?.owner?.kind).toBe("unmanaged");
	} finally {
		if (old === undefined) delete process.env.XDG_STATE_HOME; else process.env.XDG_STATE_HOME = old;
	}
});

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

test("Kit shows Spheres' own skill as a read-only bundle that every project reaches, only with a spheres file", () => {
	const f = fixture("spheres-bundle");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const bundle = kit.bundles.find(b => b.kind === "spheres");
	expect(bundle?.owner).toMatchObject({ writable: false });
	const own = kit.items.find(i => i.bundle === bundle?.path && i.name === "spheres-kit");
	expect(own?.owner).toMatchObject({ writable: false });
	const project = projectKit(kit, f.projects);
	expect(project.items).toContainEqual(own);
	expect(project.plan.writes.find(w => w.id === "skills.customDirectories")?.value).toContain(canonicalPath(path.join(bundle!.path, "skills")));
	const none = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(undefined, f.home), chezmoi: false });
	expect(none.bundles.some(b => b.kind === "spheres")).toBe(false);
});

test("an item that the user's omp settings switch off says so, also by a pattern", () => {
	const f = fixture("switched-off");
	const config = Bun.YAML.parse(fs.readFileSync(f.p("agent", "config.yml"), "utf8")) as Record<string, unknown>;
	put(f.p("agent", "config.yml"), Bun.YAML.stringify({ ...config, disabledExtensions: ["skill:global-off", "extension-module:helper"],
		skills: { ignoredSkills: ["publish-*"] }, task: { disabledAgents: ["fixture-agent"] }, mcp: { allowedServers: ["listed", "hidden"] } }));
	put(f.p("agent", "mcp.json"), JSON.stringify({ mcpServers: { listed: { command: "true" } }, disabledServers: ["hidden"] }));
	put(path.join(f.alpha, "mcp.json"), JSON.stringify({ mcpServers: { hidden: { command: "true" }, unlisted: { command: "true" } } }));
	put(path.join(f.alpha, "helper.ts"), "export default () => {};\n");
	agent(f.alpha, "An agent.");
	const { items } = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	expect([...new Set(items.filter(item => item.switchedOff).map(item => item.name))].sort())
		.toEqual(["fixture-agent", "global-off", "helper", "hidden", "publish-no", "publish-ok", "unlisted"]);
	for (const name of ["kit-clash", "listed"]) expect(items.find(item => item.name === name)?.switchedOff).toBeUndefined();
});

test("a bundle has the paths that the spheres file uses for it: before Move to Kit, and through links", () => {
	const f = fixture("bundle-names"), kit = f.p("real-kit"), shared = f.p("shared");
	for (const folder of [shared, path.join(kit, "bundles", "moved"), path.join(kit, "bundles", "tools")]) skill(folder, "item", "An item.");
	fs.symlinkSync(kit, f.p("kit"));
	fs.symlinkSync(shared, f.p("link"));
	fs.symlinkSync(f.projects, f.p("projects"));
	const policy = spheresFileFrom({ version: 2, owner: "tools", spheres: [
		{ name: "alpha", projects_folder: "~/projects", bundles: ["~/shared", "~/link", "~/kit/bundles/tools"] },
		{ name: "extra", projects_folder: "~/extra", bundles: ["~/before"] },
	], projects: { "~/app": { bundles: ["~/link", "~/before", "~/kit/bundles/moved"] } }, editors: { simul: { kit_folder: "~/kit",
		adopted_bundles: { moved: { source: "~/before", entries: ["skills"] } } } } }, f.home);
	const rows = scanKit({ policy, home: f.home, agentDir: f.agentDir, chezmoi: false }).bundles;
	const named = (at: string) => { const { movedFrom, names } = rows.find(b => b.path === at)!; return { movedFrom, names }; };
	expect(named(f.alpha)).toEqual({ movedFrom: undefined, names: [f.p("projects", ".agents")] });
	expect(named(f.also)).toEqual({ movedFrom: undefined, names: undefined });
	expect(named(shared)).toEqual({ movedFrom: undefined, names: [f.p("link")] });
	// The first path in the file is the bundle's own.
	expect(named(f.p("kit", "bundles", "tools"))).toEqual({ movedFrom: undefined, names: undefined });
	expect(named(path.join(kit, "bundles", "moved"))).toEqual({ movedFrom: f.p("before"), names: [f.p("kit", "bundles", "moved")] });
});

test("Kit lists only the skills that omp reads: a SKILL.md in a skill's own folders is not a skill", () => {
	const f = fixture("nested-skill");
	const outer = skill(f.agentDir, "writing", "Outer skill.");
	const inner = skill(path.join(f.agentDir, "skills", "writing", "scripts", "node_modules", "slopless"), "slopless", "Package skill.");
	const loose = put(path.join(f.alpha, "skills", "SKILL.md"), "---\nname: loose\ndescription: A skill file directly in skills.\n---\n");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	expect(kit.items.some(i => i.path === outer)).toBe(true);
	expect(kit.items.some(i => i.path === inner || i.path === loose)).toBe(false);
});

test.if(hasOmp)("a check names the file's own cause when omp skips it, and a skill that omp loads anyway stays open", async () => {
	const f = fixture("skipped");
	const front = (name: string, extra = "") => `---\nname: ${name}\n${extra}---\nBody.\n`;
	const off = put(path.join(f.alpha, "skills", "off", "SKILL.md"), front("off-skill", "description: Off.\nenabled: false\n"));
	const slash = put(path.join(f.alpha, "skills", "slash", "SKILL.md"), front("a/b", "description: Slash.\n"));
	const bundleBare = put(path.join(f.alpha, "skills", "bare", "SKILL.md"), front("bundle-bare"));
	const globalBare = put(path.join(f.agentDir, "skills", "bare", "SKILL.md"), front("global-bare"));
	const ignoredRule = rule(f.alpha, "ignored-rule", "Ignored rule.");
	const keptRule = rule(f.alpha, "kept-rule", "Kept rule.");
	const badRule = put(path.join(f.alpha, "rules", "bad-regex.md"), "---\ncondition: \"([\"\n---\nBad.\n");
	const ignoredCommand = put(path.join(f.alpha, "commands", "ignored-cmd.md"), "---\ndescription: Ignored.\n---\nx\n");
	put(path.join(f.projects, ".gitignore"), ".agents/rules/ignored-rule.md\n.agents/commands/ignored-cmd.md\n");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const { cells } = await discoverKit("alpha", {}, kit);
	const cell = (file: string) => cells.find(c => c.path === file);
	expect(cell(off)).toMatchObject({ state: "closed", reason: "Off in its source file" });
	expect(cell(slash)).toMatchObject({ state: "closed", cause: "name-separator" });
	expect(cell(globalBare)).toMatchObject({ state: "closed", cause: "no-description" });
	expect(cell(bundleBare)).toMatchObject({ state: "open" });
	expect(cell(ignoredRule)).toMatchObject({ state: "closed", cause: "git-ignored" });
	expect(cell(ignoredCommand)).toMatchObject({ state: "closed", cause: "git-ignored" });
	expect(cell(keptRule)).toMatchObject({ state: "open" });
	// omp finds a rule with a bad pattern and does not load it: that is not a file that Git ignores.
	expect(cell(badRule)).toMatchObject({ state: "closed" });
	expect(cell(badRule)?.cause).toBeUndefined();
}, 120_000);

test.if(hasOmp)("a rule or command of a provider that omp has switched off is not one that Git ignores", async () => {
	const f = fixture("provider-off");
	const config = path.join(f.agentDir, "config.yml");
	fs.writeFileSync(config, Bun.YAML.stringify({ ...Bun.YAML.parse(fs.readFileSync(config, "utf8")) as object, disabledProviders: ["agents", "cursor"] }));
	const offRule = rule(path.join(f.home, ".agents"), "off-rule", "Off rule.");
	const offCommand = put(path.join(f.home, ".agents", "commands", "off-cmd.md"), "---\ndescription: Off.\n---\nx\n");
	// A file that Kit's scan does not list gets no row from a provider that is off.
	const unlisted = put(path.join(f.projects, ".cursor", "rules", "unlisted.mdc"), "---\nalwaysApply: true\n---\nx\n");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const { cells } = await discoverKit("alpha", { project: f.projects }, kit);
	for (const file of [offRule, offCommand]) {
		const cell = cells.find(c => c.path === file);
		expect(cell).toMatchObject({ state: "closed", reason: "omp does not load it" });
		expect(cell?.cause).toBeUndefined();
	}
	expect(cells.some(c => c.path === unlisted)).toBe(false);
}, 120_000);

test("a startup failure names a file only when one MCP server matches the log", () => {
	const f = fixture("ambiguous-mcp"), before = new Date("2026-12-01T01:00:00Z");
	const alpha = put(path.join(f.alpha, "mcp.json"), JSON.stringify({ mcpServers: { shared: { command: "x" }, only: { command: "y" } } }));
	const beta = put(path.join(f.beta, "mcp.json"), JSON.stringify({ mcpServers: { shared: { command: "z" } } }));
	for (const file of [alpha, beta]) fs.utimesSync(file, before, before);
	put(path.join(f.agentDir, "omp-debug.log"), ["shared", "only"].map(name => JSON.stringify({
		timestamp: "2026-12-01T01:00:01Z", level: "error", message: "MCP tool load failed", path: `mcp:${name}`, error: "failed",
	})).join("\n") + "\n");
	const scan = (): KitScan => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin" } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const { items, notices } = scan();
	expect(items.filter(item => item.kind === "mcp" && item.name === "shared").map(item => item.path).sort()).toEqual([alpha, beta].sort());
	expect(notices.filter(notice => notice.kind === "mcp-start-failure")).toEqual([expect.objectContaining({ name: "only", path: alpha })]);

	const source = f.p("shared.json");
	fs.renameSync(alpha, source);
	fs.unlinkSync(beta);
	for (const file of [alpha, beta]) fs.symlinkSync(source, file);
	const aliases = scan();
	expect(aliases.items.filter(item => item.kind === "mcp" && item.name === "shared").map(item => item.path).sort()).toEqual([alpha, beta].sort());
	const failures = aliases.notices.filter(notice => notice.kind === "mcp-start-failure");
	expect(failures.map(notice => notice.name).sort()).toEqual(["only", "shared"]);
	for (const notice of failures) expect(canonicalPath(notice.path!)).toBe(source);

	const shelf = f.p("cfg", "simul", "shelf");
	fs.mkdirSync(shelf, { recursive: true });
	fs.symlinkSync(source, path.join(shelf, "mcp.json"));
	fs.unlinkSync(beta);
	const active = scan().notices.filter(notice => notice.kind === "mcp-start-failure");
	expect(active.map(notice => notice.name).sort()).toEqual(["only", "shared"]);
	for (const notice of active) expect(notice.path).toBe(alpha);
});

test("the light refresh finds a new file that has only a fault, and agrees with a check", () => {
	const f = fixture("broken-file");
	const kit = (args: string[]) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin" } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const before = kit(["--refresh"]);
	const bad = put(path.join(f.agentDir, "rules", "bad.md"), "---\nbad: [unclosed\n---\nx\n");
	const added = kit(["--refresh", before.fingerprint]);
	expect(added.notices).toContainEqual({ path: bad, message: "Cannot read frontmatter" });
	expect(kit(["--reach"]).fingerprint).toBe(added.fingerprint);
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

type Marked = { projectDeny?: number[]; projectLift?: number[]; projectDenyMore?: number };

/** Marks skills whose project entries deny them through `lists`; `grown` is what the entries past the first ones add. */
function marked(names: string[], lists: Record<string, string[]>, projects: Record<string, string[]>, room = Infinity) {
	const policy = spheresFileFrom({ version: 2, spheres: [], lists: Object.fromEntries(Object.entries(lists).map(([list, items]) => [list, { items }])),
		projects: Object.fromEntries(Object.entries(projects).map(([project, deny]) => [project, { deny }])) }, "/h");
	const items: (Marked & { kind: "skill"; name: string; path: string; bundle: string })[] =
		names.map(name => ({ kind: "skill", name, path: `/h/${name}`, bundle: "/h" }));
	const size = (projectEntries: unknown) => Buffer.byteLength(JSON.stringify({ items, projectEntries }));
	let first = 0;
	const table = markProjectDenies(policy, items, entries => { first = size(entries); return room; });
	return { items, table, grown: first && size(table) - first };
}
const many = <T>(count: number, make: (i: number) => T) => Array.from({ length: count }, (_, i) => make(i));

test("project denies name every project of a normal Kit, and a huge one keeps to the room its reply has", () => {
	const wide = (skills: number, projects: number, room?: number) => marked(many(skills, i => `s${i}`), { wide: ["skill:s*"] },
		Object.fromEntries(many(projects, i => [`/h/work/project-${i}`, ["wide"]])), room);
	const normal = wide(200, 40).items[199];
	expect([normal.projectDeny?.length, normal.projectDenyMore]).toEqual([40, undefined]);
	const some = wide(1250, 30, 60_000);
	expect(some.grown).toBeLessThanOrEqual(60_000);
	for (const item of some.items) expect((item.projectDeny?.length ?? 0) + (item.projectDenyMore ?? 0)).toBe(30);
	const full = wide(1250, 30, 0);
	expect([full.grown, full.items[1249].projectDeny?.length, full.items[1249].projectDenyMore]).toEqual([0, 8, 22]);
	const huge = wide(2800, 400);
	expect([huge.items[2799].projectDeny?.length, huge.items[2799].projectDenyMore]).toEqual([8, 392]);
	expect(huge.grown).toBeLessThan(512 * 1024);
});

test("an entry that Kit can lift for a later item keeps its place when earlier items fill the table", () => {
	const early = many(50, i => `s${i}`), lists: Record<string, string[]> = { shared: ["skill:*"], mine: ["skill:zeta"] };
	const projects: Record<string, string[]> = Object.fromEntries(many(800, i => [`/h/far/p${i}`, ["shared"]]));
	for (const name of early) for (let i = 0; i < 8; i++) {
		lists[`${name}-${i}`] = [`skill:${name}`];
		projects[`/h/own/${name}-${i}`] = [`${name}-${i}`];
	}
	projects["/h/own/zeta"] = ["mine"];
	const { items, table } = marked([...early, "zeta"], lists, projects);
	expect(items[50].projectLift?.map(i => table?.[i - 1])).toEqual([{ project: "/h/own/zeta", list: "mine" }]);
	expect(table).toHaveLength(400);
});

test("a scan whose items nearly fill the reply still succeeds when projects deny them all", () => {
	const f = fixture("project-room"), bundle = f.p("many"), names = many(1250, i => `many-${i}`);
	const write = (description: string) => { for (const name of names) skill(bundle, name, description); };
	const scan = (denies: boolean) => {
		put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres: [...f.raw.spheres, { name: "many", bundles: [bundle] }],
			...(denies && { lists: { ...f.raw.lists, Wide: { items: ["skill:many-*"] }, Own: { items: names.map(name => `skill:${name}`) } },
				projects: { ...Object.fromEntries(many(40, i => [`~/far/p${i}`, { deny: ["Wide"] }])), "~/far/own": { deny: ["Own"] } } }) }));
		const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "scan", "--json", "--refresh"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"), PATH: "/usr/bin:/bin",
		}, maxBuffer: 16 * 1024 * 1024 });
		expect(result.stderr.toString()).toBe("");
		return result.stdout;
	};
	const limit = 4 * 1024 * 1024;
	write("x");
	// 85 KB stay free: the first eight entries of each skill take most of it, and one more for each does not fit.
	write("字".repeat(Math.floor((limit - scan(false).length - 85_000) / names.length / 3)));
	const free = limit - scan(false).length;
	expect(free).toBeGreaterThan(75_000);
	expect(free).toBeLessThan(95_000);
	const items = JSON.parse(scan(true).toString()).items.filter((item: { name: string }) => item.name.startsWith("many-"));
	expect(items).toHaveLength(1250);
	for (const item of items) expect((item.projectDeny?.length ?? 0) + (item.projectDenyMore ?? 0)).toBe(41);
});

test("a scan names the project entries that deny each item and the folders to check, and a new folder changes it", () => {
	const f = fixture("project-entries");
	const one = f.p("alpha", "one"), two = f.p("alpha", "two");
	for (const dir of [one, two]) fs.mkdirSync(dir, { recursive: true });
	fs.symlinkSync(two, f.p("alpha", "linked"));
	// Nine more entries deny one list: a reply names every project of an item, so each deny can be lifted.
	const wide = Object.fromEntries(Array.from({ length: 9 }, (_, i) => [`~/far/p${i}`, { deny: ["Wide"] }]));
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw,
		lists: { ...f.raw.lists, "Off in ~/alpha/one": { items: ["skill:publish-*", "skill:publish-ok"] }, Shared: { items: ["skill:publish-ok"] },
			Wide: { items: ["skill:publish-no"] } },
		projects: { "~/alpha/one": { deny: ["Off in ~/alpha/one", "Shared"] }, "~/alpha/two": { deny: ["Shared"] }, ...wide } }));
	const scan = (...args: string[]) => {
		const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "scan", "--json", "--refresh", ...args], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"), PATH: "/usr/bin:/bin",
		} });
		expect(result.exitCode).toBe(0);
		return JSON.parse(result.stdout.toString());
	};
	const first = scan();
	type Row = { name: string; projectDeny?: number[]; projectLift?: number[]; projectDenyMore?: number };
	const row = (name: string): Row => first.items.find((item: Row) => item.name === name);
	const entries = (indexes: number[] = []) => indexes.map(i => first.projectEntries[i - 1]);
	// A list two entries deny is no one entry's own: Kit cannot lift it for one project.
	const ok = row("publish-ok");
	expect(entries(ok.projectDeny)).toEqual([{ project: one, list: "Off in ~/alpha/one" }, { project: one, list: "Shared" }, { project: two, list: "Shared" }]);
	expect(entries(ok.projectLift)).toEqual([{ project: one, list: "Off in ~/alpha/one" }]);
	// A pattern denies publish-no: no exact member to take out. Two lists of one project count as one project.
	const far = row("publish-no");
	expect(entries(far.projectDeny)[0]).toEqual({ project: one, list: "Off in ~/alpha/one" });
	expect([far.projectDeny?.length, far.projectLift, far.projectDenyMore]).toEqual([10, undefined, undefined]);
	expect(row("kit-clash").projectDeny).toBeUndefined();
	// Each named pair once; the two entries no item names are left out.
	expect(first.projectEntries).toHaveLength(12);
	const alpha = first.columns.find((col: { name: string }) => col.name === "alpha");
	// Not .agents: a hidden folder is no project.
	expect(alpha.folders).toEqual([f.p("alpha", "linked"), one, f.overlap, two]);
	fs.mkdirSync(f.p("alpha", "three"));
	expect(scan(first.fingerprint).unchanged).toBeUndefined();
});
test("without omp, discovery returns unchecked cells and the scan names the missing omp", async () => {
	const f = fixture("no-omp");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const saved = process.env.PATH;
	process.env.PATH = "/usr/bin:/bin";
	const view = await discoverKit("alpha", { omp: null }, kit).finally(() => { process.env.PATH = saved; });
	expect(view).toMatchObject({ status: "unchecked", ompVersion: null });
	expect(view.cells.find(c => c.name === "publish-ok")).toMatchObject({ state: "unknown", reason: "Not checked with omp: Kit cannot find omp on this host" });
	const cli = path.join(repo, "bin", "simul");
	const result = Bun.spawnSync([process.execPath, cli, "kit", "scan", "--json"], { env: {
		HOME: f.home, PATH: "/usr/bin:/bin", PI_CODING_AGENT_DIR: f.agentDir, XDG_STATE_HOME: f.p("state"),
	} });
	expect(JSON.parse(result.stdout.toString()).omp).toEqual({ status: "missing", version: null, reason: "Kit cannot find omp on this host" });
});

test.if(process.platform === "darwin")("a shell wrapper for omp shows that omp cannot run", () => {
	const f = fixture("omp-wrapper");
	const omp = put(f.p("wrapper/omp"), "#!/bin/sh\necho omp/9.9.9\n", 0o755);
	startOnce(omp);
	const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", "--reach", "--json"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: `${path.dirname(omp)}:/usr/bin:/bin` } });
	if (!run.success) throw new Error(run.stderr.toString());
	expect(JSON.parse(run.stdout.toString()).omp).toEqual({ status: "unusable", version: null,
		reason: `Kit cannot run omp at ${fs.realpathSync(omp)}. Kit needs the compiled omp, not a script that starts it` });
});

test("the omp version and omp's own project sources are part of the fingerprint, and a light refresh agrees with a check", () => {
	const f = fixture("omp-version");
	const kit = (version: string, args: string[]) => {
		const omp = put(f.p(`omp-${version}/omp`), `#!/bin/sh\necho omp/${version}\n`, 0o755), bin = path.dirname(omp);
		startOnce(omp);
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: `${bin}:/usr/bin:/bin` } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const light = kit("9.9.9", ["--refresh"]);
	expect(kit("9.9.9", ["--reach"]).fingerprint).toBe(light.fingerprint);
	expect(kit("9.9.9", ["--refresh", light.fingerprint]).unchanged).toBe(true);
	const upgraded = kit("9.9.10", ["--refresh", light.fingerprint]);
	expect(upgraded.unchanged).toBeUndefined();
	expect(upgraded.fingerprint).not.toBe(light.fingerprint);
	// omp reads a projects folder's .omp/rules; Kit does not list it as a bundle.
	rule(path.join(f.projects, ".omp"), "project-local", "A rule that only omp finds.");
	const added = kit("9.9.9", ["--refresh", light.fingerprint]);
	expect(added.unchanged).toBeUndefined();
	expect(added.fingerprint).not.toBe(light.fingerprint);
	expect(kit("9.9.9", ["--reach"]).fingerprint).toBe(added.fingerprint);
	expect(kit("9.9.9", ["--refresh", added.fingerprint]).unchanged).toBe(true);
});

test("a light refresh notices when an unchanged Kit becomes read-only on this host", () => {
	const f = fixture("kit-host-refresh");
	const owner = { id: "kit-host", name: "studio" };
	put(f.p("cfg/simul/spheres.json"), JSON.stringify({ ...f.raw, editors: { simul: { kit_owner: owner } } }));
	const id = f.p("state/simul/kit-journal/.host-id");
	put(id, owner.id, 0o600);
	const refresh = (...args: string[]) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", "--refresh", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin" } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const before = refresh();
	expect(before.managedOn).toBeUndefined();
	fs.rmSync(id);
	const after = refresh(before.fingerprint);
	expect(after.managedOn).toBe(owner.name);
	expect(after.reach).not.toBe(before.reach);
	expect(refresh(after.fingerprint).unchanged).toBe(true);
});

test("the fingerprint follows configured skill folders, and a source walk past its limit is unverified", () => {
	const f = fixture("source-walk");
	const kit = (args: string[]) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin" } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const config = path.join(f.agentDir, "config.yml");
	fs.writeFileSync(config, Bun.YAML.stringify({ ...Bun.YAML.parse(fs.readFileSync(config, "utf8")) as object, skills: { customDirectories: [f.p("custom-skills")] } }));
	const before = kit(["--refresh"]);
	expect(before.sourcesUnverified).toBeUndefined();
	skill(f.p("custom-skills"), "configured", "A skill in a configured folder.");
	const added = kit(["--refresh", before.fingerprint]);
	expect(added.unchanged).toBeUndefined();
	expect(added.fingerprint).not.toBe(before.fingerprint);
	expect(kit(["--reach"]).fingerprint).toBe(added.fingerprint);
	const loop = f.p("custom-skills", "loop");
	fs.symlinkSync(loop, loop);
	expect(kit(["--refresh", added.fingerprint]).sourcesUnverified).toBe(true);
	fs.rmSync(loop);
	const many = f.p("alpha", ".omp", "rules");
	fs.mkdirSync(many, { recursive: true });
	for (let i = 0; i < 4_000; i++) fs.writeFileSync(path.join(many, `r${i}.md`), "");
	const walked = kit(["--refresh"]);
	expect(walked.sourcesUnverified).toBe(true);
	expect(kit(["--reach"])).toMatchObject({ fingerprint: walked.fingerprint, sourcesUnverified: true });
	expect(kit(["--refresh", walked.fingerprint])).toMatchObject({ unchanged: true, sourcesUnverified: true });
});

test("the fingerprint follows the user sources that omp reads and Kit does not list", () => {
	const f = fixture("user-sources");
	let profile: Record<string, string> = {};
	const kit = (args: string[]) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin", ...profile } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	let last = kit(["--refresh"]).fingerprint;
	const changed = (what: string) => {
		const light = kit(["--refresh", last]);
		expect(light.unchanged, what).toBeUndefined();
		expect(light.fingerprint, what).not.toBe(last);
		expect(kit(["--reach"]).fingerprint, what).toBe(light.fingerprint);
		last = light.fingerprint;
	};
	// omp 19.6.1 reads ~/.agent (Kit lists ~/.agents only); it does not read ~/.claude for discovery.
	skill(f.p(".agent"), "user-agent-skill", "A user skill that only omp finds.");
	changed("a new skill in ~/.agent/skills");
	const config = path.join(f.agentDir, "config.yml");
	const edit = (change: object) => fs.writeFileSync(config, Bun.YAML.stringify({ ...Bun.YAML.parse(fs.readFileSync(config, "utf8")) as object, ...change }));
	edit({ skills: { enableAgentsUser: false } });
	changed("a provider switch in the user config.yml");
	// A saved model role is not something discovery reads.
	edit({ modelRoles: { default: "kit-fixture/fixture-model" } });
	expect(kit(["--refresh", last]).unchanged).toBe(true);
	profile = { OMP_PROFILE: "work" };
	last = kit(["--refresh"]).fingerprint;
	put(f.p(".omp", "profiles", "work", "plugins", "installed_plugins.json"), "{}\n");
	changed("a plugin registry in the named profile's plugins folder");
	expect(kit(["--refresh", last]).unchanged).toBe(true);
});

test("a project marker or an ignore rule alone changes the fingerprint", () => {
	const f = fixture("marker-ignore");
	const spheres = [...f.raw.spheres, { name: "guarded", auto_adds: [{ kind: "marker", value: "guard.toml" }], deny: ["quiet"] }];
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres, lists: { ...f.raw.lists, quiet: { items: ["skill:kit-clash"] } } }));
	const kit = (args: string[]) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin" } });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	let last = kit(["--refresh"]).fingerprint;
	for (const [file, text] of [
		[path.join(f.projects, "guard.toml"), ""],
		[path.join(f.projects, ".gitignore"), ".agents/rules/double.md\n"],
		[path.join(f.alpha, "rules", ".ignore"), "double.md\n"],
		[path.join(f.projects, ".git", "info", "exclude"), "double.md\n"],
		[f.p(".gitconfig"), "[core]\n\texcludesFile = ~/global-ignore\n"],
		[f.p("global-ignore"), "double.md\n"],
	]) {
		put(file, text);
		const light = kit(["--refresh", last]);
		expect(light.unchanged, file).toBeUndefined();
		expect(light.fingerprint, file).not.toBe(last);
		last = light.fingerprint;
	}
	expect(kit(["--reach"]).fingerprint).toBe(last);
	// No rule or command is below this folder, so its ignore file hides nothing that omp reads.
	put(path.join(f.projects, "docs", ".gitignore"), "*.md\n");
	last = kit(["--refresh"]).fingerprint;
	put(path.join(f.projects, "docs", ".gitignore"), "*.markdown\n");
	expect(kit(["--refresh", last]).unchanged).toBe(true);
});

test("a folder that Kit cannot read is no Move to Kit candidate and hides no other bundle", () => {
	const f = fixture("unreadable-candidate"), sealed = f.p("sealed"), inner = f.p("inner"), healthy = f.p("healthy");
	for (const dir of [sealed, inner, healthy]) skill(dir, `in-${path.basename(dir)}`, "A bundle skill.");
	const spheres = [{ name: "alpha", projects_folder: f.projects, bundles: [sealed, inner] }, { name: "extra", projects_folder: f.extra, bundles: [sealed, healthy] }];
	const policy = spheresFileFrom({ version: 2, owner: "tools", spheres, editors: { simul: { kit_folder: f.p("managed-kit") } } }, f.home);
	// The first has no list of names; the second lists its names but not the skills.
	fs.chmodSync(sealed, 0o300);
	fs.chmodSync(path.join(inner, "skills"), 0);
	try {
		const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy, chezmoi: false });
		const bundle = (dir: string) => kit.bundles.find(b => b.path === dir);
		expect([sealed, inner, healthy].map(dir => bundle(dir)?.adoptable)).toEqual([false, false, true]);
		for (const dir of [sealed, inner]) expect(kit.notices.filter(n => n.path === dir)).toHaveLength(1);
		expect(kit.items.some(item => item.name === "in-healthy" && item.bundle === healthy)).toBe(true);
	} finally {
		fs.chmodSync(sealed, 0o755);
		fs.chmodSync(path.join(inner, "skills"), 0o755);
	}
});

test.if(Boolean(isolatedCommand([process.execPath])))("each sphere shows a shared file under its own bundle, and an adopted bundle's old path stays one item", () => {
	const f = fixture("shared-links"), a = f.p("a-links"), b = f.p("b-links"), kitFolder = f.p("managed-kit"), old = f.p("moved-source");
	const store = path.join(kitFolder, "bundles", "moved");
	const shared = path.dirname(skill(f.p("store"), "shared", "One file that two bundles link to."));
	for (const dir of [a, b]) {
		fs.mkdirSync(path.join(dir, "skills"), { recursive: true });
		fs.symlinkSync(shared, path.join(dir, "skills", "shared"));
	}
	// Only a project's own link reaches b's skill from alpha.
	const solo = path.dirname(skill(b, "solo", "A skill of one bundle.")), native = path.join(f.projects, ".claude", "skills", "solo");
	fs.mkdirSync(path.dirname(native), { recursive: true });
	fs.symlinkSync(solo, native);
	skill(store, "moved", "A skill that moved to Kit.");
	fs.mkdirSync(old);
	fs.symlinkSync(path.join(store, "skills"), path.join(old, "skills"));
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ version: 2, owner: "tools", spheres: [
		{ name: "alpha", projects_folder: f.projects, bundles: [a, old] },
		{ name: "beta", projects_folder: f.overlap, bundles: [b] },
		{ name: "extra", projects_folder: f.extra, bundles: [b] },
	], editors: { simul: { kit_folder: kitFolder, adopted_bundles: { moved: { source: old, entries: ["skills"] } } } } }));
	const checked = (spheres: string[], bundles: string[], files: string[]): WorkerResult => ({
		active: files.map(dir => ({ kind: "skill", name: path.basename(dir), path: path.join(dir, "SKILL.md"), tokens: 7 })),
		candidates: [], switchedOff: [], spheres, allow: [], deny: [], bundles, startupSources: [], warnings: 0,
		removals: [], disabled: [], ignoredSkills: [], disabledAgents: [] });
	const skillAt = (dir: string, name: string) => path.join(dir, "skills", name);
	const result = [
		checked(["alpha"], [a, store], [skillAt(a, "shared"), native, skillAt(store, "moved")]),
		// Inventory sees b last, but omp loaded the shared skill through a.
		checked(["beta", "alpha"], [b, a, store], [skillAt(a, "shared"), skillAt(b, "solo"), skillAt(store, "moved")]),
		checked(["extra"], [b], [skillAt(b, "shared"), skillAt(b, "solo"), skillAt(old, "moved")]),
	];
	const fake = fakeOmp(f.p("fake"), `await Bun.write(Bun.stdout, ${JSON.stringify(`\u001esimul-kit ${JSON.stringify({ result })}\n`)});`);
	const scan = (mode: string, env: Record<string, string>) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", mode, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, ...env }, timeout: HANG_MS });
		if (!run.success) throw new Error(run.stderr.toString());
		const view = JSON.parse(run.stdout.toString());
		const open = (sphere: string, name: string) => Object.entries<{ state: string; tokens?: number; alias?: boolean }>(view.columns.find(c => c.name === sphere).cells)
			.flatMap(([index, cell]) => view.items[Number(index) - 1].name === name && cell.state === "open"
				? [{ bundle: view.items[Number(index) - 1].bundle, path: view.items[Number(index) - 1].path, tokens: cell.tokens, alias: cell.alias }] : []);
		return { view, open };
	};
	const light = scan("--refresh", { PATH: "/usr/bin:/bin" }), full = scan("--reach", fake);
	expect(full.view.columns.map(c => c.checked)).toEqual([true, true, true]);
	for (const { open } of [light, full]) {
		expect(open("alpha", "shared").map(row => row.bundle)).toEqual([a]);
		expect(open("extra", "shared").map(row => row.bundle)).toEqual([b]);
		// Both links reach a project of both spheres, which loads the file once.
		const both = open("beta", "shared");
		expect(both.map(row => row.bundle).sort()).toEqual([a, b]);
		expect(both.filter(row => row.tokens !== undefined)).toHaveLength(1);
		expect(both.filter(row => !row.alias)).toEqual(both.filter(row => row.tokens !== undefined));
	}
	expect(full.open("beta", "shared").filter(row => !row.alias)).toMatchObject([{ bundle: a, tokens: 7 }]);
	expect(full.open("alpha", "solo")).toMatchObject([{ bundle: null, path: path.join(native, "SKILL.md") }]);
	expect(full.open("extra", "solo")).toMatchObject([{ bundle: b, path: path.join(solo, "SKILL.md") }]);
	expect(full.view.items.filter((item: { name: string }) => item.name === "moved")).toHaveLength(1);
	for (const sphere of ["alpha", "beta", "extra"]) expect(full.open(sphere, "moved").map(row => row.bundle)).toEqual([store]);
}, 120_000);

test.if(Boolean(isolatedCommand([process.execPath])))("a project check shows every attached skill link and charges only the loaded link", () => {
	const f = fixture("project-links"), bundles = ["a", "b", "c"].map(name => f.p(name));
	const shared = path.dirname(skill(f.p("store"), "shared", "A linked skill."));
	for (const dir of [...bundles, f.p("detached"), f.p("cfg", "simul", "shelf")]) {
		fs.mkdirSync(path.join(dir, "skills"), { recursive: true });
		fs.symlinkSync(shared, path.join(dir, "skills", "shared"));
	}
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ version: 2, owner: "tools", spheres: [
		{ name: "alpha", projects_folder: f.projects, bundles },
		{ name: "extra", projects_folder: f.extra, bundles: [f.p("detached")] },
	] }));
	const paths = bundles.map(dir => path.join(dir, "skills", "shared", "SKILL.md"));
	const result: WorkerResult = {
		active: [{ kind: "skill", name: "shared", path: paths[0], tokens: 7 }],
		candidates: [], switchedOff: [], spheres: ["alpha"], allow: [], deny: [], bundles, startupSources: [], warnings: 0,
		removals: [], disabled: [], ignoredSkills: [], disabledAgents: [] };
	const fake = fakeOmp(f.p("fake"), `await Bun.write(Bun.stdout, ${JSON.stringify(`\u001esimul-kit ${JSON.stringify({ result })}\n`)});`);
	const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "discover", "--project", f.projects, "--json"], {
		env: { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, ...fake }, timeout: HANG_MS });
	if (!run.success) throw new Error(run.stderr.toString());
	const cells: { name: string; path: string; tokens?: number; alias?: boolean }[] = JSON.parse(run.stdout.toString()).cells;
	const links = cells.filter(cell => cell.name === "shared");
	expect(links.map(cell => cell.path).sort()).toEqual(paths);
	for (const cell of links) expect(cell).toMatchObject({ state: "open", loadedFrom: paths[0], loadedAs: "shared" });
	expect(links.filter(cell => !cell.alias)).toMatchObject([{ path: paths[0], tokens: 7 }]);
	expect(links.filter(cell => cell.tokens !== undefined)).toHaveLength(1);
}, 120_000);

test("a batch check keeps each finished job, the error of a failed job, and null for jobs past its deadline", async () => {
	// The worker races a job that never settles against the platform clock inside omp, where fake timers do not reach.
	const started = performance.now();
	const results = await runJobs(["ok", "fails", "hangs", "never"], async job => {
		if (job === "fails") throw new Error("boom");
		if (job === "hangs") await new Promise(() => {});
		return job.toUpperCase();
	}, started + 100, 1024);
	expect(results).toEqual(["OK", "boom", null, null]);
	expect(performance.now() - started).toBeLessThan(20_000);
});

test("a batch job over the reply limit gets an error, and the other jobs keep their results", async () => {
	const results = await runJobs(["large", "small"], async job => job === "large" ? "x".repeat(2048) : job, performance.now() + 60_000, 1024);
	expect(results).toEqual(["Discovery reply exceeds the limit", "small"]);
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
	// A light refresh asks only the omp version, which the full scans got from the real omp.
	const bin = path.dirname(put(f.p("light-bin/omp"), `#!/bin/sh\n[ "$1" = --version ] && ${exec ? `exec '${exec}' --version` : "exit 1"}\nprintf called > '${f.execMarker}'\n`, 0o755));
	if (exec) startOnce(path.join(bin, "omp"));
	put(path.join(bin, "chezmoi"), `#!/bin/sh\nprintf called > '${f.ownerMarker}'\n`, 0o755);
	const linked = f.p("alpha/.agents/rules/stowed.md");
	const a = put(f.p("stow/A/stowed.md"), fs.readFileSync(deployed, "utf8"));
	const b = put(f.p("stow/B/stowed.md"), fs.readFileSync(deployed, "utf8"));
	const mtime = new Date(1_000_000);
	for (const file of [a, b]) fs.utimesSync(file, mtime, mtime);
	fs.symlinkSync(a, linked);
	// chezmoi also manages a bundle that a consent grant covers. Only a full scan asks chezmoi, so the two scans name
	// different owners for it, and the light refresh after a check must still find nothing changed.
	const managedRule = path.join(f.also, "rules", "also-visible.md");
	put(f.p("data/chezmoi/extra/dot_agents/rules/also-visible.md"), fs.readFileSync(managedRule, "utf8"));
	const kit = (op: string[], input?: unknown, fakeTools = false) => {
		const result = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", ...op, "--json"], {
			env: { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"),
				PI_CODING_AGENT_DIR: f.agentDir, PATH: fakeTools ? bin : process.env.PATH, ...nativesEnv },
			stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore",
		});
		if (!result.success) throw new Error(result.stderr.toString());
		return JSON.parse(result.stdout.toString());
	};
	const scan = (args: string[], stamps?: unknown, fakeTools = Boolean(stamps)) => kit(["scan", ...args], stamps, fakeTools);
	// Kit gives chezmoi 900 ms and then leaves the owner unchecked, which a busy machine can cause: these
	// scans need the answer.
	const checked = () => {
		let result = scan(["--reach"]);
		for (let i = 0; i < 5 && result.notices.some(notice => notice.ownerCheckFailed); i++) result = scan(["--reach"]);
		return result;
	};
	kit(["consent", "grant", "-", "--yes"], { target: f.also });
	const full = checked(), stamp = full.ownerSources[source];
	expect(full.items.find(item => item.path === deployed)?.owner).toMatchObject({ kind: "chezmoi", source, reason: "chezmoi template" });
	expect(full.bundles.find(bundle => bundle.path === f.also)?.owner.kind).toBe("chezmoi");
	expect(typeof stamp).toBe("string");
	const args = ["--refresh", full.fingerprint, "--owner-sources"];
	expect(scan(args, full.ownerSources).unchanged).toBe(true);
	fs.appendFileSync(source, "\nA change to its own template.");
	const light = scan(args, full.ownerSources);
	expect(light.fingerprint).toBe(full.fingerprint);
	expect(light.bundles.find(bundle => bundle.path === f.also)?.owner.kind).toBe("consented");
	expect(light.ownerSources[source]).not.toBe(stamp);
	expect(light.sdk).toBeUndefined();
	expect(fs.existsSync(f.ownerMarker)).toBe(false);
	expect(fs.existsSync(f.execMarker)).toBe(false);
	expect(scan(args, light.ownerSources).unchanged).toBe(true);
	expect(checked().ownerSources[source]).toBe(light.ownerSources[source]);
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

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("an entry chezmoi cannot build does not fail the scan's owner check", () => {
	const f = fixture("owner-bad-entry");
	fs.mkdirSync(f.p("0-bad-entry"));
	put(f.p(".local", "share", "chezmoi", "create_0-bad-entry"), "Cannot create this over a directory.\n");
	skill(f.p(".agents"), "plain", "Plain skill.");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home) });
	expect(kit.notices.filter(notice => notice.ownerCheckFailed)).toEqual([]);
	expect(kit.items.find(i => i.name === "plain")?.owner?.kind).toBe("unmanaged");
});

test.if(hasOmp)("hosted workers return a large reply, and a provider with a live interval still ends", async () => {
	const f = fixture("worker-exit");
	const names = Array.from({ length: 150 }, (_, i) => `timer-${i}`);
	const description = "A".repeat(700);
	for (const name of names) skill(f.alpha, name, description);
	const started = performance.now();
	const result = await runHostedWorker<WorkerResult>(omp!, { mode: "declarative", agentDir: f.agentDir, home: f.home, project: f.projects, input: { policy: f.raw, remotes: [] } },
		{ env: discoveryEnv(f.home, f.agentDir), ms: 8000, bytes: 2_000_000 });
	expect(JSON.stringify(result).length).toBeGreaterThan(65536);
	expect(result.active.filter(row => row.kind === "skill" && row.name.startsWith("timer-")).map(row => row.name).sort()).toEqual(names.toSorted());
	if (process.platform !== "darwin") return; // Executable providers require a file-read allowlist.
	// This real handle would keep the process alive. Nothing waits for it to fire.
	const provider = put(f.p("commands.ts"), `setInterval(() => {}, 60000);
	export default pi => {
		for (const name of ${JSON.stringify(names)}) pi.registerCommand(name, {description: ${JSON.stringify(description)}, handler() {}});
	};`);
	const registered = await runHostedWorker<{ name: string }[]>(omp!, { mode: "provider", file: provider, project: f.projects }, {
		env: { HOME: "/nonexistent", PATH: "/usr/bin:/bin", LC_ALL: "C" }, read: [path.join(repo, "spheres/src"), provider], ms: 8000, bytes: 2_000_000 });
	expect(JSON.stringify(registered).length).toBeGreaterThan(65536);
	expect(registered.map(row => row.name).sort()).toEqual(names.toSorted());
	expect(performance.now() - started).toBeLessThan(8000);
});

// One test per profile setting: each starts omp once.
for (const [i, [profile, named]] of ([[{}, false], [{ OMP_PROFILE: "default" }, false], [{ OMP_PROFILE: "", PI_PROFILE: "work" }, false],
	[{ OMP_PROFILE: "work" }, true], [{ PI_PROFILE: "work" }, true]] as const).entries())
test.if(hasOmp)(`a hosted check reads the named omp profile and ignores the project .env: ${JSON.stringify(profile)}`, async () => {
	const f = fixture(`worker-profile-${i}`);
	skill(path.join(f.home, ".omp", "profiles", "work", "agent"), "profile-skill", "Fixture profile skill.");
	skill(f.agentDir, "default-skill", "Fixture default skill.");
	// omp loads .env from the folder it starts in. A named profile there would move omp out of its scratch folder.
	put(path.join(f.projects, ".env"), "OMP_PROFILE=dotenv\n");
	// Kit takes the profile from its own environment, as a session started here would.
	const saved = { OMP_PROFILE: process.env.OMP_PROFILE, PI_PROFILE: process.env.PI_PROFILE };
	const skills = async (profile: { OMP_PROFILE?: string; PI_PROFILE?: string }) => {
		delete process.env.OMP_PROFILE;
		delete process.env.PI_PROFILE;
		Object.assign(process.env, profile);
		try {
			const result = await runHostedWorker<WorkerResult>(omp!, { mode: "declarative", agentDir: f.agentDir, home: f.home, project: f.projects,
				input: { policy: f.raw, remotes: [] } }, { env: discoveryEnv(f.home, f.agentDir), ms: 8000, bytes: 2_000_000 });
			return result.active.filter(row => row.kind === "skill").map(row => row.name);
		} finally {
			for (const [key, value] of Object.entries(saved)) if (value === undefined) delete process.env[key]; else process.env[key] = value;
		}
	};
	const names = await skills(profile);
	expect(names).toContain(named ? "profile-skill" : "default-skill");
	expect(names).not.toContain(named ? "default-skill" : "profile-skill");
});

test.if(hasOmp && process.env.SIMUL_KIT_BENCH === "1")("measure seven sphere workers", async () => {
	const f = fixture("bench");
	for (let i = 0; i < 4; i++) {
		const cwd = f.p(`project-${i}`);
		f.raw.spheres.push({ name: `project-${i}`, projects_folder: cwd });
		skill(path.join(cwd, ".agents"), `bench-${i}`, "Fixture bench skill.");
	}
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), chezmoi: false });
	const start = performance.now();
	const results = await Promise.all(f.raw.spheres.map(s => discoverKit(s.name, {}, kit)));
	console.log(`seven sphere discovery workers: ${(performance.now() - start).toFixed(0)} ms`);
	expect(results.map(r => r.status)).toEqual(Array(7).fill("checked"));
});

test("planning without discovery labels the projects that it cannot check", () => {
	const f = fixture("unchecked-plan");
	const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "plan", "-", "--view", "--json"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: "/usr/bin:/bin",
	}, stdin: Buffer.from(JSON.stringify({ op: "new-list", path: path.join(f.alpha, "skills/publish-no/SKILL.md"), list: "Draft", spheres: ["alpha"] })) });
	expect(result.exitCode).toBe(0);
	const draft = JSON.parse(result.stdout.toString());
	for (const side of [draft.before, draft.after])
		expect(side.projects.find(p => p.path === f.projects)).toMatchObject({ unchecked: "Kit cannot find omp on this host" });
});

test.if(hasOmp)("an approved deny rejects a newly discovered native rule and names its path", () => {
	const f = fixture("draft-native-rule");
	const a = rule(f.alpha, "edited-rule", "Bundle rule.");
	const native = path.join(f.overlap, ".omp/rules/edited-rule.md");
	const raw = {
		...f.raw, spheres: f.raw.spheres.map(sphere => sphere.name !== "extra" ? { ...sphere, deny: ["Shared"] } : sphere),
		lists: { ...f.raw.lists, Shared: { items: [] } },
	};
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify(raw));
	const cli = (args: string[], request?: unknown) => {
		const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", ...args, "--json"], { env: {
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, ...nativesEnv,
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
});

test.if(hasOmp)("a Move preview counts the loaded profile rule and names the shadowed Shelf copy", () => {
	const f = fixture("draft-shadowed-rule");
	const active = rule(f.agentDir, "already-loaded", "Profile rule.");
	const shelf = f.p("cfg", "simul", "shelf");
	const incoming = rule(shelf, "already-loaded", "Shelf rule.");
	const dest = f.p("cfg", "simul", "kit", "bundles", "draft");
	fs.mkdirSync(dest, { recursive: true });
	const spheres = f.raw.spheres.map(sphere => sphere.name === "alpha" ? { ...sphere, bundles: [...(sphere.bundles ?? []), dest] } : sphere);
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres }));
	const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "plan", "-", "--json"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, ...nativesEnv,
	}, stdin: Buffer.from(JSON.stringify({ op: "move", path: incoming, destination: dest })) });
	expect(result.exitCode).toBe(0);
	const draft = JSON.parse(result.stdout.toString()), prior = draft.before.projects.find(p => p.path === f.projects), after = draft.after.projects.find(p => p.path === f.projects);
	expect(prior.checked).toBe(true);
	expect(after.checked).toBe(true);
	expect(after.count).toBe(prior.count);
	expect(after.cells).toContainEqual(expect.objectContaining({ path: path.join(dest, "rules", "already-loaded.md"), open: false, shadowedBy: active }));
	// The moved rule will not load: Kit keeps the draft open for that, not a silent move.
	expect(draft.surprises.some((text: string) => text.includes(active))).toBe(true);
	expect(fs.existsSync(incoming)).toBe(true);
	expect(fs.existsSync(path.join(dest, "rules", "already-loaded.md"))).toBe(false);
});

// A bundle whose inventory links to another folder (a dotfiles checkout, say) used to leave every
// project unchecked after the change, and the draft listed each item omp alone decides as a change.
test.if(hasOmp)("a Shelf draft in a bundle with linked inventory checks what loads and names only the moved server", () => {
	const f = fixture("draft-linked-inventory");
	const dest = f.p("cfg", "simul", "kit", "bundles", "linked");
	const servers = put(path.join(dest, "mcp.json"), JSON.stringify({ mcpServers: {
		kept: { command: "/bin/true" }, leaving: { command: "/bin/echo" } } }));
	fs.symlinkSync(path.dirname(path.dirname(f.symlink)), path.join(dest, "skills"));
	// A project's own source that links to the changed files: omp would read them live.
	fs.mkdirSync(f.p("extra", ".claude", "skills"), { recursive: true });
	fs.symlinkSync(path.dirname(f.symlink), f.p("extra", ".claude", "skills", "kit-linked"));
	const spheres = f.raw.spheres.map(sphere => sphere.name === "alpha" ? { ...sphere, bundles: [...(sphere.bundles ?? []), dest] } : sphere);
	put(f.p("cfg", "simul", "spheres.json"), JSON.stringify({ ...f.raw, spheres }));
	const result = Bun.spawnSync([process.execPath, path.join(repo, "bin", "simul"), "kit", "plan", "-", "--json"], { env: {
		HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, ...nativesEnv,
	}, stdin: Buffer.from(JSON.stringify({ op: "remove", path: servers, name: "leaving", kind: "mcp" })) });
	expect(result.exitCode).toBe(0);
	const draft = JSON.parse(result.stdout.toString());
	const row = (side: "before" | "after", dir: string) => draft[side].projects.find((p: { path: string }) => p.path === dir);
	expect(row("before", f.projects).checked).toBe(true);
	expect(row("after", f.projects).checked).toBe(true);
	expect(row("after", f.projects).count).toBe(row("before", f.projects).count - 1);
	expect(row("after", f.extra).unchecked).toBe("A project source links to the changed files; its planned files are unchecked");
	expect(draft.changes).toContainEqual({ project: f.projects, items: [expect.objectContaining({ name: "leaving", before: "on", after: "not present" })] });
	expect(draft.changes.flatMap((change: { items: { name: string }[] }) => change.items.map(item => item.name))
		.every((name: string) => name === "leaving")).toBe(true);
	expect(JSON.parse(fs.readFileSync(servers, "utf8")).mcpServers.leaving).toBeDefined();
});

// One scenario in steps: about thirty CLI runs and six live omps, 17 s alone. One test runs them all.
function ownBundles(step: string) {
	const first = fixture(`kit-attachments-${step}-first`);
	const second = fixture(`kit-attachments-${step}-second`);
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
			HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, ...nativesEnv,
		}, stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore", stderr: "pipe", maxBuffer: 8 * 1024 * 1024 });
		if (!run.success) throw new Error(run.stdout.toString() || run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	const source = (name: string) => first.p("projects", name, ".agents");
	const policyPath = (f: typeof first) => f.p("cfg/simul/spheres.json");
	for (const f of [first, second]) {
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
	return { first, second, names, cli, source, policyPath, kit, stablePolicy, skills, saved, clone: second.p("cloned-kit") };
}
type OwnBundles = ReturnType<typeof ownBundles>;
async function adoptOwnBundle(state: OwnBundles, name: "a" | "b") {
	const { first, names, cli, source, policyPath, kit, skills, saved } = state;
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
async function adoptedOwnB(step: string) {
	const state = ownBundles(step);
	await adoptOwnBundle(state, "a");
	await adoptOwnBundle(state, "b");
	return state;
}
async function clonedOwnBundles(step: string) {
	const state = await adoptedOwnB(step);
	const { first, second, cli, policyPath, kit, skills, saved, clone } = state;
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
	// The first host manages this Kit; the second host takes it over before it changes anything.
	expect(() => cli(second, ["plan", "-"], { op: "new-bundle", name: "early", spheres: ["c"] })).toThrow("managed-elsewhere");
	return state;
}
/** The clone's host claims the Kit, attaches a path bundle, checks omp loads it, and undoes it. */
async function attachedOnClone(step: string) {
	const state = await clonedOwnBundles(step);
	const { second, cli, policyPath, clone } = state;
	cli(second, ["owner", "claim", "--yes"]);
	expect(JSON.parse(fs.readFileSync(policyPath(second), "utf8")).editors.simul.kit_owner.id)
		.toBe(fs.readFileSync(second.p("state/simul/kit-journal/.host-id"), "utf8").trim());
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
	return state;
}
// Undo runs after the clone's change, so a clone change that damages the first host's Undo state fails here.
test.if(hasOmp)("Two own bundles keep their namespaces, reach and links on both hosts, through Undo on the first host", async () => {
	const { first, cli, source, policyPath, kit, stablePolicy, saved } = await attachedOnClone("undo");
	for (const { id, sphere: name } of saved.toReversed()) {
		cli(first, ["undo", id, "--yes"]);
		expect(fs.existsSync(path.join(kit, "bundles", name))).toBe(false);
		expect(fs.existsSync(path.join(kit, "bundles", ".attach", name))).toBe(false);
		expect(fs.readFileSync(path.join(source(name), "skills", `kept-${name}`, "SKILL.md"), "utf8")).toContain(`Own skill in ${name}.`);
	}
	expect(fs.readFileSync(policyPath(first), "utf8")).toBe(stablePolicy);
}, 120_000);

/**
 * A Kit folder, consent for extra's bundle, and alpha with a path bundle before it. "reversed" puts extra's bundle
 * first; "masked" also hand-places alpha's folder, adds a mask sphere and gives both bundles a rule of one name.
 */
function alsoUseCase(layout: "same" | "reversed" | "masked", name: string) {
	const f = fixture(`kit-convert-${name}`);
	fs.chmodSync(f.unreadable, 0o600);
	const bundle = f.p("path-bundle");
	skill(bundle, "another", "A separate bundle.");
	const file = f.p("cfg/simul/spheres.json");
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir, PATH: process.env.PATH, ...nativesEnv };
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
	if (layout !== "same") {
		const reversed = JSON.parse(before);
		reversed.spheres[1].bundles.reverse();
		put(file, JSON.stringify(reversed));
		if (layout === "masked") {
			const masked = { ...reversed, placements: { [f.projects]: "mask" } };
			const maskFolder = f.p("mask");
			fs.mkdirSync(maskFolder);
			masked.spheres.push({ name: "mask", projects_folder: maskFolder, bundles: [bundle], also_use: ["extra"] });
			put(file, JSON.stringify(masked));
			rule(source, "conflict", "Rule A");
			rule(bundle, "conflict", "Rule D");
		}
	}
	return { f, bundle, file, cli, source, before, request: { op: "adopt-bundle", path: source } };
}
const alsoUseRefusal = "cannot confirm that Also use keeps the same items and attachment order";

// One test per policy layout and request: each Kit plan checks the projects with omp.
test.if(hasOmp)("Also use requires the same attachment order and the same omp items: the same order offers it", () => {
	const { cli, request } = alsoUseCase("same", "offered");
	const offered = cli(["plan", "-"], request).kitFolder;
	expect(offered.convert).toBe(true);
	expect(offered.alsoUse).toBeUndefined();
});

test.if(hasOmp)("Also use requires the same attachment order and the same omp items: the same order converts and Undo restores it", () => {
	const { bundle, file, cli, before, request } = alsoUseCase("same", "converted");
	const converted = cli(["plan", "-"], { ...request, alsoUse: true });
	expect(converted.kitFolder.alsoUse).toBe(true);
	expect(cli(["apply", converted.id, converted.effect, "--yes"]).exitCode).toBe(0);
	expect(JSON.parse(fs.readFileSync(file, "utf8")).spheres[1]).toMatchObject({ bundles: [bundle], also_use: ["extra"] });
	expect(cli(["undo", converted.id, "--yes"]).exitCode).toBe(0);
	expect(fs.readFileSync(file, "utf8")).toBe(before);
});

test.if(hasOmp)("Also use requires the same attachment order and the same omp items: a reversed order refuses", () => {
	const { cli, request } = alsoUseCase("reversed", "reversed");
	expect(cli(["plan", "-"], { ...request, alsoUse: true }).refused).toContain(alsoUseRefusal);
});

test.if(hasOmp)("Also use requires the same attachment order and the same omp items: a masked nested project loads both bundles in order", () => {
	const { f, bundle, cli, source } = alsoUseCase("masked", "masked-discover");
	const nested = f.overlap; // An independent repository below alpha's hand-placed root.
	const live = cli(["discover", "--sphere", "alpha", "--project", nested]);
	expect(live.status).toBe("checked");
	expect(live.bundles.indexOf(source)).toBeLessThan(live.bundles.indexOf(bundle));
	expect(live.cells.filter(row => row.name === "conflict").map(row => row.path).sort()).toEqual(
		[source, bundle].map(dir => path.join(dir, "rules/conflict.md")).sort());
});

test.if(hasOmp)("Also use requires the same attachment order and the same omp items: a masked nested project gets no offer and a refusal", () => {
	const { cli, request } = alsoUseCase("masked", "masked-plan");
	expect(cli(["plan", "-"], request).kitFolder.convert).not.toBe(true);
	expect(cli(["plan", "-"], { ...request, alsoUse: true }).refused).toContain(alsoUseRefusal);
});

test.if(Boolean(isolatedCommand([process.execPath])))("one adoption deadline names unchecked projects and never offers unverified Also use", () => {
	const f = fixture("draft-deadline");
	// These isolated processes use the platform clock, not the test runner's clock.
	const fake = fakeOmp(f.p("fake"), "await Bun.sleep(10000);");
	fs.chmodSync(f.unreadable, 0o600);
	put(f.p("cfg/simul/spheres.json"), JSON.stringify({ version: 2, owner: "tools", spheres: [
		{ name: "extra", projects_folder: f.extra }, { name: "alpha", projects_folder: f.projects, bundles: [f.also] },
	] }));
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), PI_CODING_AGENT_DIR: f.agentDir,
		...fake, SIMUL_KIT_TEST_DRAFT_MS: "800" };
	const cli = (args: string[], input?: unknown) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", ...args, "--json"], { env,
			stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore", timeout: 9000, killSignal: "SIGKILL" });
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
});

test("A worker deadline is distinct from a worker error, and a reply ends a process that does not exit", async () => {
	const options = { cwd: root, env: discoveryEnv(root), bytes: 128 };
	await expect(workerReply(["/bin/sh", "-c", "exec /bin/sleep 5"], { ...options, ms: 50 })).rejects.toBeInstanceOf(DiscoveryTimeout);
	await expect(workerReply(["/bin/sh", "-c", "exit 3"], { ...options, ms: 5000 })).rejects.not.toBeInstanceOf(DiscoveryTimeout);
	const reply = (line: string) => ["/bin/sh", "-c", `printf 'omp noise\\n${line}\\n'; exec /bin/sleep 5`];
	const started = performance.now();
	await expect(workerReply(reply('\\036simul-kit {"result":[1]}'), { ...options, ms: 4000 })).resolves.toEqual([1]);
	expect(performance.now() - started).toBeLessThan(2000);
	await expect(workerReply(reply('\\036simul-kit {"error":"no module"}'), { ...options, ms: 4000 })).rejects.toThrow("Discovery command failed: no module");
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
	// Only a refused exec means that omp is a script.
	const exec = "Discovery command failed: sandbox-exec: execvp() of '/x/omp' failed: No such file or directory";
	expect(discoveryFailure("9.9.9", new Error(exec))).toBe(`Not checked with omp 9.9.9: ${exec}`);
	// A missing-signal timeout is not a DiscoveryTimeout: production keeps no retry and names the missing signal.
	await expect(awaitProcessSignals("fixture", { exit: Promise.resolve(0) }, 20)).resolves.toEqual({ exit: 0 });
});

/** A fixture whose omp is a fake that runs `body`, and a reach scan through the CLI with that omp. */
function fakeOmpScan(name: string, body: string) {
	const f = fixture(`worker-reason-${name}`);
	const env = { HOME: f.home, XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"),
		PI_CODING_AGENT_DIR: f.agentDir, ...fakeOmp(f.p("fake"), body) };
	const scan = (limit?: string) => {
		const run = Bun.spawnSync([process.execPath, path.join(repo, "bin/simul"), "kit", "scan", "--reach", "--json"],
			{ env: { ...env, SIMUL_KIT_TEST_DISCOVERY_MS: limit }, timeout: HANG_MS });
		if (!run.success) throw new Error(run.stderr.toString());
		return JSON.parse(run.stdout.toString()).columns;
	};
	return { env, scan };
}

// One test per fake omp: each compiles its omp and starts the CLI.
test.if(Boolean(isolatedCommand([process.execPath])))("The CLI keeps both estimates and worker reasons; the oracle retries a real deadline once: a failed worker", () => {
	const { scan } = fakeOmpScan("failed", "throw new Error('Test worker failed');");
	expect(scan()[0]).toMatchObject({ estimated: true, checked: false, reason: expect.stringContaining("Discovery command failed") });
});

test.if(Boolean(isolatedCommand([process.execPath])))("The CLI keeps both estimates and worker reasons; the oracle retries a real deadline once: one omp start for three projects", () => {
	// One omp start checks the three projects. A failed job and the jobs past the deadline keep their estimates.
	const checked: WorkerResult = { active: [], candidates: [], switchedOff: [], spheres: ["alpha"], allow: [], deny: [], bundles: [], startupSources: [], warnings: 0,
		removals: [], disabled: [], ignoredSkills: [], disabledAgents: [] };
	const { scan } = fakeOmpScan("batch", `process.stdout.write(${JSON.stringify(`\u001esimul-kit ${JSON.stringify({ result: [checked, "boom", null] })}\n`)}); await Bun.sleep(5000);`);
	expect(scan()).toMatchObject([
		{ name: "alpha", checked: true, estimated: false },
		{ name: "beta", checked: false, estimated: true, reason: "Estimate · Not checked with omp 9.9.9: Discovery command failed: boom" },
		{ name: "extra", checked: false, estimated: true, reason: expect.stringContaining(`Estimate · Not checked with omp 9.9.9: ${DISCOVERY_TIMEOUT}`) },
	]);
});

// The child must outlive the real process deadline. Fake timers cannot stop it.
const lateOmp = "await Bun.sleep(5000);";

test.if(Boolean(isolatedCommand([process.execPath])))("The CLI keeps both estimates and worker reasons; the oracle retries a real deadline once: a worker past its deadline", () => {
	const { scan } = fakeOmpScan("late", lateOmp);
	for (const column of scan("250"))
		expect(column).toMatchObject({ estimated: true, checked: false, reason: expect.stringContaining(`Estimate · Not checked with omp 9.9.9: ${DISCOVERY_TIMEOUT}`) });
});

test.if(Boolean(isolatedCommand([process.execPath])))("The CLI keeps both estimates and worker reasons; the oracle retries a real deadline once: the oracle retry", () => {
	const { env } = fakeOmpScan("oracle-retry", lateOmp);
	const run = Bun.spawnSync([process.execPath, "test", import.meta.path, "-t", "^seeded Kit writes"],
		{ env: { ...env, SIMUL_KIT_TEST_DISCOVERY_MS: "250", SIMUL_KIT_FUZZ_CASES: "1",
			SIMUL_KIT_FUZZ_START: "0", SIMUL_KIT_FUZZ_WORKERS: "1", SIMUL_KIT_FUZZ_SEED: "741893" }, timeout: HANG_MS });
	expect(run.success).toBe(false);
	expect(run.stdout.toString()).toContain("0/1 cases, 0 checked and 0 unchecked project snapshots, 2 discovery deadlines");
	expect(run.stderr.toString()).toContain("discovery missed its deadline twice at seed=741893 case=0");
});

const smokeModes = [0, 1, 2, 14, 7, 8, 15, 16, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29];
// Start the two long adoption cases first. Keep the linked setup case in the
// default run along with the list, folder and reach cases.
const pinnedAdoptions = new Set([50, 48]);
const smokeIndices = [...pinnedAdoptions, 14, 2, 6, 7, 12];
const defaultExtendedCases = 10;
const adoptionRun = process.env.SIMUL_KIT_FUZZ_ADOPTION === "1";
const smoke = process.env.SIMUL_KIT_FUZZ_CASES === undefined && process.env.SIMUL_KIT_FUZZ_START === undefined;
const fuzzCases = Number(process.env.SIMUL_KIT_FUZZ_CASES ?? (smoke ? smokeIndices.length : defaultExtendedCases));
test.if(hasOmp)("seeded Kit writes match isolated omp before Apply, after Apply, and after Undo", async () => {
	const seed = Number(process.env.SIMUL_KIT_FUZZ_SEED ?? 741893);
	const first = Number(process.env.SIMUL_KIT_FUZZ_START ?? 0);
	const workers = Number(process.env.SIMUL_KIT_FUZZ_WORKERS ?? (smoke ? 5 : 2));
	if (Number.isInteger(first) === false || first < 0 || Number.isInteger(fuzzCases) === false || fuzzCases < 1
		|| Number.isInteger(workers) === false || workers < 1)
		throw new Error("Kit fuzz bounds must be integers; the worker count must be at least one");
	const cli = path.join(repo, "bin", "simul");
	let next = 0, checked = 0, unchecked = 0, done = 0, timeouts = 0, failed = false;
	const transports = Array.from({ length: Math.min(workers, fuzzCases) }, () => new KitOracleTransport());
	let stopping = false;
	function running() {
		if (stopping) throw new Error("The seeded Kit oracle stopped");
	}
	const batch = Promise.allSettled(transports.map(async transport => {
		let retry: number | undefined;
		while (!failed && !stopping && (retry !== undefined || next < fuzzCases)) {
			const position = retry ?? next++;
			const index = smoke ? smokeIndices[position] : first + position;
			let checkedHere = 0, uncheckedHere = 0;
			let state = (seed ^ Math.imul(index + 1, 0x9e3779b9)) >>> 0;
			const bit = () => {
				state ^= state << 13; state ^= state >>> 17; state ^= state << 5;
				return Boolean(state & 1);
			};
			const pinnedAdoption = pinnedAdoptions.has(index);
			const mode = adoptionRun || pinnedAdoption ? 30 + (index % 2) : smokeModes[index] ?? state % 32;
			const ownAdoption = mode === 30, adopting = ownAdoption || mode === 31;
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
			const newProject = p("clients"), linked = mode >= 25 && !adopting, missing = linked && mode >= 27;
			const launch = mode === 25 && index % 2 === 1 ? path.join(newProject, "alpha") : undefined;
			if (launch) fs.mkdirSync(launch, { recursive: true });
			const overlapGrant = mode === 28 || mode === 29;
			const layerId = (i: number) => `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`;
			const leaf = p("leaf");
			const stowPolicy = linked && index % 5 === 0;
			const cfgAlias = stowPolicy ? p("cfg-alias") : cfg;
			const replacement = p("replacement");
			const inheritedWinner = linked ? skill(path.join(a, ".agents"), "source-order", "The template's own skill.") : undefined;
			const settingsDir = p("configured-skills");
			if (linked) {
				skill(parent, "source-order", "A later copy.");
				skill(settingsDir, "from-settings", "A skill outside every bundle.");
				skill(child, "drop-custom", "This bundle is off in the child.");
				skill(path.join(a, ".agents"), "always-quiet", "A denied skill.");
				skill(path.join(a, ".agents"), "new-access", "Allowed only while its template grants the new list.");
				skill(path.join(a, ".agents"), "external-change", "A newly denied skill.");
				skill(path.join(a, ".agents"), "private-check", "Restricted skill in a kept bundle.");
				skill(path.join(replacement, ".agents"), "new-template", "An outside template change.");
			}
			if (linked) skill(path.join(newProject, ".agents"), "own", "The sphere's own skill.");
			const inaccessible = (mode === 7 || mode === 15) && process.getuid?.() !== 0 ? p("sealed/project") : undefined;
			const symlink = mode === 8;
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
			const given = ownAdoption ? path.join(a, ".agents") : p("path-bundle");
			// Adopt under a name the folder does not have: omp then loads the Kit
			// copy through bundles/.attach/<name>/<basename>.
			// A sphere's own bundle takes the sphere's name; give a new name only to a
			// bundle that no sphere owns.
			const renamed = adopting && scenario === 10 && !ownAdoption;
			const bundleName = renamed ? `adopted-${index}` : undefined;
			// A marker that names an entry inside the adopted bundle must keep
			// matching, so the entry stays in the project.
			const markerInside = ownAdoption && scenario === 11;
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
				if (!ownAdoption && index % 20 === 11) {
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
			const nativeSample = linked && (index === 14 || index === 15 || !smoke && index === 18)
				|| scenario === 12 || (adoptionRun ? index % 20 === 0 || index % 20 === 11 : !smoke && (index === 1 || index === 2 || fuzzCases > 4 && [3, 8, 11, 12].includes(index)));
			const sampleRpc = !smoke && nativeSample;
			const ruleSupport = nativeSample || mode === 18 || mode === 22 || bit();
			const extension = path.join(agentDir, "extensions/simul-spheres.ts");
			const rpcFixture = { home, agentDir, p, oracle: p("oracle.ts") };
			if (sampleRpc) {
				fs.mkdirSync(p("cache"), { recursive: true });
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
			for (const dir of [a, b, outside, ...(inaccessible ? [inaccessible] : [])]) fs.mkdirSync(dir, { recursive: true });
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
			const storage = p("project/storage");
			if (mode === 19) fs.mkdirSync(storage);
			const restricted = { restricted: true, items: ["skill:private-*"] };
			const raw = {
				version: 2, owner: "tools",
				spheres: [
					{ name: "alpha", projects_folder: a, bundles: [...(bit() ? [parent, child, untouched, third] : [child, parent, third, untouched]), ...(mode === 31 ? [given] : [])],
						...(linked && index % 3 > 0 && { template_id: layerId(0) }),
						...(linked && { settings: { "skills.customDirectories": [path.join(settingsDir, "skills")] } }),
						allow: mode !== 16 && mode !== 17 && bit() ? ["Private"] : [], deny: mode === 1 ? ["Literal"] : mode === 16 ? ["Exact"] : scenario === 12 ? ["Global"] : [] },
					{ name: "beta", projects_folder: b, bundles: [child, third, ...(adopting && bit() ? [given] : [])], allow: mode !== 16 && mode !== 17 && bit() ? ["Private"] : [] },
					...(markerInside ? [{ name: "inside-marker", auto_adds: [{ kind: "marker", value: linkedGate ? "adoption-gate" : gate }], deny: ["Global"] }] : []),
					...(scenario === 12 && index === 50 ? [{ name: "bridge-marker", auto_adds: [{ kind: "marker", value: "spheres.json" }], deny: ["Global"] }] : []),
					...(marker ? [{ name: "marker", projects_folder: null, auto_adds: [{ kind: "marker",
						value: mode === 19 ? "storage/fresh" : mode === 14 ? "kitBundle/rules/moving.md"
							: mode === 23 || mode === 24 ? "link/current-gate" : "current-gate" }], deny: ["Global"] }] : []),
					...(inaccessible ? [{ name: "sealed", projects_folder: inaccessible }] : []),
					...(overlapGrant ? [{ name: "overlap-grant", auto_adds: [{ kind: "folder", value: newProject }], allow: ["OverlapOnly"] }] : []),
					...(linked ? Array.from({ length: index % 3 }, (_, i) => {
						const folder = p(`layer-${i}`);
						skill(path.join(folder, ".agents"), `from-layer-${i}`, "Skill from another template.");
						return { name: `layer-${i}`, template_id: layerId(i + 1), projects_folder: folder };
					}) : []),
				],
				...(linked && index % 3 > 0 ? { editors: { simul: { based_on: Object.fromEntries(Array.from({ length: index % 3 }, (_, i) =>
					[`layer-${i}`, { sphere: i === 0 ? "alpha" : `layer-${i - 1}`, template_id: layerId(i), child_id: layerId(i + 1) }])) } } } : {}),
				lists: { Private: restricted, Literal: { items: ["tool:w\\*", ...(missing ? ["tool:write"] : [])] },
					...(missing ? { Stars: { items: ["tool:*\\**"] } } : {}),
					...(overlapGrant ? { OverlapOnly: { restricted: true, items: ["model:kit-fixture/overlap"] } } : {}),
					...(mode === 16 ? { Overlap: { restricted: true, items: ["skill:private-note*"] }, Exact: { items: ["skill:private-note"] } } : {}),
					...(marker || markerInside || scenario === 12 ? { Global: { items: ["skill:global-note", ...(scenario === 12 ? ["tool:edit"] : [])] } } : {}),
					...(linked ? { Later: { restricted: true, items: ["skill:new-access", "tool:fixture-launch"] } } : {}),
					...(linked ? { Quiet: { items: ["skill:always-quiet", ...(missing ? ["skill:global-note"] : [])] }, NewDeny: { items: ["skill:external-change"] } } : {}),
					Mixed: { items: ["tool:edit", "tool:w*", ...(missing ? ["tool:*"] : []), "model:kit-fixture/blocked-*", "provider:kit-hidden*", "mcp:sample", "skill:private-note", "rule:different"] } },
			};
			const template = missing || index % 3 === 0 ? "alpha" : `layer-${index % 3 - 1}`;
			const newSphere = { name: "clients", projects_folder: newProject };
			if (linked) {
				raw.spheres[0].allow = ["Private"];
				raw.spheres[0].deny = ["Mixed", "Quiet", ...(overlapGrant ? ["OverlapOnly"] : [])];
			}
			const resolved = linked ? prepareBasedOn(null, stageBasedOn(raw, newSphere, template)) : raw;
			const basis = linked ? (resolved.spheres as { name: string; bundles: string[] }[]).find(row => row.name === "clients")! : undefined;
			const reorder = linked && index % 4 === 0;
			const keepBundles = basis?.bundles.filter(dir => dir !== child);
			if (reorder && keepBundles) {
				const i = keepBundles.indexOf(parent);
				keepBundles.splice(i, 1);
				keepBundles.unshift(parent);
			}
			const adjusted = linked && (index === 14 || index % 2 === 0)
				? { ...basis, bundles: keepBundles, allow: [], deny: ["Mixed"] } : undefined;
			let starting = mode === 26 ? resolved : linked ? prepareBasedOn(null, raw, "published") : raw;
			if (missing) {
				fs.mkdirSync(leaf);
				const graph = prepareBasedOn(null, stageBasedOn(resolved, { name: "leaf", projects_folder: leaf }, "clients"));
				const remaining = (graph.spheres as Raw[]).filter(row => row.name !== template);
				if (mode === 28) remaining.find(row => row.name === "beta")!.deny = ["Stars"];
				if (mode === 29) remaining.push({ name: template, projects_folder: replacement, deny: ["Stars"], ...(bit() && { template_id: layerId(8) }) });
				starting = { ...graph, spheres: remaining };
				if (mode === 27) {
					// The deleted template can itself have been a child. Its name is now free.
					const links = basedOn(graph)!, owner = remaining.find(row => row.name === "beta")!;
					owner.template_id = layerId(11);
					links[template] = { sphere: "beta", template_id: owner.template_id };
				}
			}
			if (scenario !== 12) put(policyFile, `${JSON.stringify(starting, null, 2)}\n`);
			const stowSource = p("stow", "project-policy", "simul", "spheres.json");
			if (stowPolicy) {
				fs.mkdirSync(path.dirname(stowSource), { recursive: true });
				fs.renameSync(policyFile, stowSource);
				fs.symlinkSync(stowSource, policyFile);
				fs.symlinkSync(cfg, cfgAlias);
			}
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
			}
			if (mode === 7 && inaccessible) fs.chmodSync(path.dirname(inaccessible), 0);
			const env = { HOME: home, XDG_CONFIG_HOME: cfgAlias, XDG_STATE_HOME: stateDir, PI_CODING_AGENT_DIR: agentDir, PATH: process.env.PATH, ...nativesEnv };
			const oracleEnv = { ...discoveryEnv(home, agentDir), ...env };
			type Cell = Pick<WorkerResult["active"][number], "kind" | "path" | "name"> & {
				open: boolean; tokens: number | null; loadedAs?: string; shadowedBy?: string; list?: string; member?: string; reason: string;
			};
			type Summary = { projects: { path: string; spheres: string[]; checked?: boolean; unchecked?: string; cells: Cell[]; count: number; tokens: number }[] };
			type Draft = { id: string; effect: string; before: Summary; after: Summary; proposal?: Plan["proposal"];
				reach: ListReach; phase: string; manualEdit?: { edits: Edit[]; reach: ListReach }; actions?: string[]; refused?: string; draft?: Draft; warnings: string[]; undo?: string };
			const timedOut = (draft: Draft | undefined) => draft && [draft.before, draft.after].some(side => side.projects.some(item => item.unchecked?.startsWith(DISCOVERY_TIMEOUT)));
			async function run<T>(cmd: string[], environment: typeof env, cwd: string, input?: unknown, expected = 0) {
				running();
				const operation = input && typeof input === "object" && "op" in input ? ` (${input.op})` : "";
				const command = `${cmd.slice(-5).join(" ")}${operation}`;
				const { code, signal, stdout, stderr } = await transport.run({ cmd, cwd, env: environment,
					input: input === undefined ? undefined : JSON.stringify(input) }, command);
				if (code !== 0 && cmd.includes("apply") && stdout) {
					const result: Draft = JSON.parse(stdout);
					if (result.phase === "planned" && timedOut(result.draft)) throw new DiscoveryTimeout();
				}
				if (code !== expected)
					throw new Error(`${command}: ${code}${signal ? ` (${signal})` : ""}: ${stdout} ${stderr}`);
				return JSON.parse(stdout) as T;
			}
			const invoke = (args: string[], input?: unknown, expected = 0) => run<Draft>([process.execPath, cli, "kit", ...args, "--json"], env, home, input, expected);
			const folders = missing ? [newProject, leaf, ...(mode === 27 ? [replacement] : [])] : linked ? [launch ?? newProject]
				: [a, b, ...(smoke || mode === 2 || mode === 22 ? [] : [outside]),
					...(inaccessible ? [inaccessible] : []), ...(mode === 22 ? [checkedProject] : [])];
			// The oracle sees the real tree and on-disk policy. It never receives preview aliases.
			const discover = async (paths = folders) => {
				running();
				const activePolicy = readActivePolicy(policyFile, home, () => agentDir).policy;
				const policy = activePolicy.present ? activePolicy.raw : null;
				const results = await Promise.allSettled(paths.map(async cwd => {
					if (cwd === inaccessible && mode === 7) {
						expect(() => fs.accessSync(cwd, fs.constants.R_OK | fs.constants.X_OK)).toThrow();
						return null;
					}
					return await runHostedWorker<WorkerResult>(omp!, { mode: "declarative", agentDir, home, project: cwd, input: { policy, remotes: [] } },
						{ env: oracleEnv, ms: discoveryLimit(14_000), bytes: 2 * 1024 * 1024 });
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
				: mode === 25 ? { op: "new-sphere", destination: newProject, projectFolder: launch, name: "clients", template }
				: mode === 26 ? { op: "break-link", name: "clients" }
				: mode === 27 ? { op: "new-sphere", name: template, destination: replacement, template: null,
					seeds: [{ name: "seeded", projects_folder: p("seed-root") }] }
				: mode === 28 ? { op: "relink", name: "clients", template: "beta" }
				: mode === 29 ? { op: "relink", name: "clients", template }
				: markerRemove ? { op: "remove", path: moved }
				: adopting ? { op: "adopt-bundle", path: given, ...(bundleName ? { name: bundleName } : {}) }
				: { op: "move", path: moved, destination: path.normalize(child) };
			const ids = (rows: { kind: string; name: string; path: string }[]) =>
				rows.map(row => `${row.kind}:${row.name}:${adopting ? canonicalPath(row.path) : row.path}`).sort();
			function compare(side: Summary, actual: (WorkerResult | null)[], paths = folders) {
				for (const [i, dir] of paths.entries()) {
					const row = side.projects.find(project => project.path === dir)!;
					expect(row).toBeDefined();
					if (!actual[i]) {
						expect(row.checked).not.toBe(true);
						expect(row.unchecked).toMatch(/not accessible/);
						uncheckedHere++;
						continue;
					}
					const uncheckedProvider = ruleSupport || adopting && givenModules.length > 0 &&
						actual[i]!.bundles.some(bundle => bundle === given || bundle === p(`cfg/simul/kit/bundles/${bundleName ?? (ownAdoption ? "alpha" : "path-bundle")}`));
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
					if (["state", "data", "cache", "Library", "sealed", ".omp", ".local"].includes(relative)
						|| relative === "agent/codex-client-version.json" || relative === "agent/cache" || entry.name.endsWith(".lock") || /^agent\/[^/]+\.db(?:-.*)?$/.test(relative)) return [];
					if (entry.isDirectory()) return diskSnapshot(file);
					if (entry.isSymbolicLink()) return [[relative, `link:${fs.readlinkSync(file)}`]];
					return [[relative, fs.readFileSync(file).toString("base64")]];
				}).sort(([a], [b]) => a.localeCompare(b));
			}
			async function compareRpc(snapshot: WorkerResult, label: string) {
				running();
				const report = `cache/${label}`;
				const observed = await oracle(rpcFixture, linked ? folders[0] : mode === 2 ? outside : mode === 22 ? checkedProject : a, report, givenModules.length > 0);
				if (givenModules.length) {
					// Every module loads, moved or kept, and reads the same values through its imports.
					const lines = fs.readFileSync(p(`${report}.json.module`), "utf8").trim().split("\n");
					expect(lines.sort()).toEqual(givenModules.map(module => module.value).sort());
				}
				if (mode === 1) {
					expect((observed.tools as string[]).includes("write")).toBe(label === "rpc-before");
				}
				if (mode === 28 || mode === 29) expect((observed.tools as string[]).includes("write")).toBe(label === "rpc-after");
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
						const occupied = ownAdoption ? p("cfg/simul/kit/bundles/.attach/alpha/.agents") : p("cfg/simul/kit/bundles/path-bundle");
						put(path.join(occupied, "keep"), "occupied");
						const previous = diskSnapshot();
						await expect(invoke(["plan", "-"], operation)).rejects.toThrow(/attachment path is occupied|already in use/);
						expect(diskSnapshot()).toEqual(previous);
						fs.rmSync(occupied, { recursive: true });
						if (ownAdoption) fs.rmdirSync(path.dirname(occupied));
					}
				}
				if (stowPolicy) await invoke(["consent", "grant", "-", "--yes"], {
					kind: "stow", exact: true, target: path.join(cfgAlias, "simul/spheres.json"), source: stowSource,
					config: { binary: "/usr/bin/false", directory: p("stow"), package: "project-policy", target: cfgAlias },
				});
				const before = await discover();
				if (sampleRpc) await compareRpc((mode === 2 ? (await discover([outside]))[0] : before[rpcProject])!, "rpc-before");
				let disk = diskSnapshot();
				if (mode === 27) {
					// A stopped Create must not force publication over another editor.
					const probe = await invoke(["plan", "-"], { ...operation, projects: folders });
					const child = Bun.spawn([process.execPath, cli, "kit", "apply", probe.id, probe.effect, "--yes", "--json"],
						{ cwd: home, env: { ...env, SIMUL_KIT_TEST_CRASH: bit() ? "pending" : "intent:0" }, stdout: "ignore", stderr: "ignore" });
					expect(await child.exited).not.toBe(0);
					const hand = JSON.parse(fs.readFileSync(policyFile, "utf8"));
					hand.editors.simul.concurrent = index;
					const bytes = JSON.stringify(hand);
					put(policyFile, bytes);
					expect((await invoke(["recover", probe.id, "finish", "--yes"], undefined, 1)).refused).toContain("changed before publication");
					const choices = await invoke(["recover", probe.id]);
					expect(choices.actions).toContain("keep");
					expect((await invoke(["recover", probe.id, "keep", "--yes"])).phase).toBe("kept");
					expect(fs.readFileSync(policyFile, "utf8")).toBe(bytes);
					expect((await discover()).map(row => row?.active)).toEqual(before.map(row => row?.active));
					disk = diskSnapshot();
				}
				let draft = await invoke(["plan", "-"], mode === 2 ? operation
					: { ...operation, projects: mode === 22 ? [checkedProject] : folders });
				if (timedOut(draft)) throw new DiscoveryTimeout();
				if (mode === 25 && adjusted) draft = await invoke(["plan", "-"], { ...operation, projects: folders, adjusted, adjustFrom: draft.id });
				if (timedOut(draft)) throw new DiscoveryTimeout();
				compare(draft.before, before);
				if (stowPolicy) expect(draft.warnings).toContain("Stow package: project-policy. Kit writes the package source.");
				const replanning = mode === 25 && Boolean(adjusted) && (index === 14 || index % 4 === 0);
				if (replanning) {
					const externallyChanged = JSON.parse(fs.readFileSync(policyFile, "utf8"));
					externallyChanged.spheres[0].allow = ["Later"];
					externallyChanged.spheres[0].bundles.push(path.join(replacement, ".agents"));
					put(policyFile, JSON.stringify(prepareBasedOn(null, externallyChanged, "published")));
					disk = diskSnapshot();
					const stale = await invoke(["apply", draft.id, draft.effect, "--yes"], undefined, 1);
					expect(stale.refused).toBe("The draft changed: review it again");
					expect(stale.draft?.effect).not.toBe(draft.effect);
					expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).spheres.some(row => row.name === "clients")).toBe(false);
					draft = stale.draft!;
					compare(draft.before, before);
					expect(draft.proposal?.sphere.allow).toEqual(["Later"]);
					expect(draft.proposal?.gains).toContain("tool:fixture-launch");
					draft = await invoke(["plan", "-"], { ...operation, projects: folders, reviewFrom: draft.id, adjustFrom: draft.id,
						adjusted: { ...draft.proposal!.sphere, discover: bit() ? "folders" : "none" } });
				}
				if (mode === 29) {
					// The hand editor replaces the proposed template again before Apply.
					const hand = JSON.parse(fs.readFileSync(policyFile, "utf8"));
					hand.spheres.find(row => row.name === template).template_id = layerId(9);
					put(policyFile, JSON.stringify(hand));
					disk = diskSnapshot();
					const stale = await invoke(["apply", draft.id, draft.effect, "--yes"], undefined, 1);
					expect(stale.refused).toBe("The draft changed: review it again");
					draft = stale.draft!;
					compare(draft.before, before);
					expect((await discover())[0]!.active.some(item => item.path === global)).toBe(false);
				}
				if (mode === 27) expect(draft.proposal?.seeded).toEqual(["seeded"]);
				if (mode === 28 || mode === 29) for (const sphere of ["clients", "leaf"]) {
					for (const member of ["tool:edit", "tool:write"]) expect(draft.proposal?.policyChanges)
						.toContainEqual(expect.objectContaining({ sphere, member, after: expect.objectContaining({ open: true }) }));
					expect(draft.proposal?.policyChanges?.some(change => change.member === "tool:w*")).toBe(false);
					for (const member of ["tool:*", "tool:w*", "model:kit-fixture/blocked-*", "provider:kit-hidden*"])
						expect(draft.proposal?.patternChanges).toContainEqual(expect.objectContaining({ sphere, member, added: false }));
					expect(draft.proposal?.patternChanges).toContainEqual(expect.objectContaining({ sphere, member: "tool:*\\**", added: true }));
				}
				if (adopting) expect(draft.kitFolder.stays.map(({ path: file, why }) => `${file}: ${why}`).sort()).toEqual(
					givenModules.filter(module => module.keep).map(module => `${path.join(given, module.name)}: ${module.keep}`).sort());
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
						const kit = p(`cfg/simul/kit/bundles/${bundleName ?? (ownAdoption ? "alpha" : "path-bundle")}`);
						return `${row.kind}:${row.name}:${file === kit || file.startsWith(kit + path.sep) ? given + file.slice(kit.length) : file}`;
					}).sort();
					for (const [i, snapshot] of after.entries()) if (snapshot && before[i]) expect(logical(snapshot.active)).toEqual(logical(before[i]!.active));
					if (ownAdoption) expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).spheres[0].projects_folder).toBe("~/project");
					const record = JSON.parse(fs.readFileSync(policyFile, "utf8")).editors.simul.adopted_bundles[bundleName ?? (ownAdoption ? "alpha" : "path-bundle")];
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
							const moved = path.join(clone, "bundles", ownAdoption ? "alpha" : "path-bundle", path.relative(given, givenSkill!));
							expect(fs.realpathSync(path.join(other, path.relative(home, givenSkill!)))).toBe(moved);
							for (const module of givenModules.filter(module => !module.keep))
								expect(fs.realpathSync(path.join(other, path.relative(home, given), module.name))).toBe(path.join(clone, "bundles", ownAdoption ? "alpha" : "path-bundle", module.name));
							await expect(cloneCli(["plan", "-"], { op: "new-list", path: moved, list: "No", spheres: ["alpha"] })).rejects.toThrow("No local consent");
							expect(fs.existsSync(path.join(otherState, "simul/kit-consent.json"))).toBe(false);
						} finally { fs.rmSync(other, { recursive: true, force: true }); }
					}
				}
				compare(draft.after, after);
				if (missing) {
					const saved = JSON.parse(fs.readFileSync(policyFile, "utf8"));
					const parentName = mode === 28 ? "beta" : template;
					const parent = saved.spheres.find(row => row.name === parentName);
					const link = saved.editors.simul.based_on.clients;
					expect(link.sphere).toBe(parentName);
					if (mode === 27) {
						expect(link.detached).toBe(true);
						expect(link.template_id).not.toBe(parent.template_id);
						expect(saved.editors.simul.based_on[template]).toBeUndefined();
						expect(parent.bundles).toBeUndefined();
						expect(saved.spheres.find(row => row.name === "seeded").from).toBe("seed");
					} else {
						expect(link.template_id).toBe(parent.template_id);
						expect(typeof link.template_id).toBe("string");
					}
					if (overlapGrant) {
						// The independent omp worker obtains the lists from the active startup plan.
						expect(before[0]!.allow).toContain("OverlapOnly");
						expect(before[0]!.deny).toContain("OverlapOnly");
						expect(after[0]!.allow).toContain("OverlapOnly");
						expect(after[0]!.deny).not.toContain("OverlapOnly");
						expect(after[1]!.allow).not.toContain("OverlapOnly");
						expect(draft.warnings).toContain(`${newProject}: allows model:kit-fixture/overlap`);
						expect(draft.warnings).not.toContain(`${leaf}: allows model:kit-fixture/overlap`);
					}
					for (let i = 0; i < 2; i++) {
						expect(before[i]!.active.some(item => item.path === global)).toBe(false);
						expect(after[i]!.active.some(item => item.path === global)).toBe(mode !== 27);
						if (mode === 27) expect(ids(after[i]!.active)).toEqual(ids(before[i]!.active));
						else expect(draft.warnings).toContain(`Affected sphere: ${i === 0 ? "clients" : "leaf"}`);
					}
					if (mode === 29) {
						const bytes = fs.readFileSync(policyFile);
						try {
							// Immediately after publication, replace the new template by
							// name alone. A missing link now keeps its last *open* state.
							delete parent.template_id;
							parent.deny = ["Quiet"];
							put(policyFile, JSON.stringify(saved));
							expect((await discover()).map(row => row!.active.some(item => item.path === global))).toEqual([true, true]);
						} finally { fs.writeFileSync(policyFile, bytes); }
					}
				} else if (linked) {
					const policy = JSON.parse(fs.readFileSync(policyFile, "utf8"));
					const row = policy.spheres.find(row => row.name === "clients");
					const usesExceptions = mode === 25 && adjusted;
					expect(row.deny).toEqual(usesExceptions ? ["Mixed"] : ["Mixed", "Quiet"]);
					expect(policy.editors.simul.based_on.clients?.sphere).toBe(mode === 25 ? template : undefined);
					if (replanning) expect(policy.editors.simul.based_on.clients.overrides.allow.remove).toEqual(["Private"]);
					if (stowPolicy) expect(fs.readlinkSync(policyFile)).toBe(stowSource);
					const sources = after[0]!.active;
					if (mode === 25) {
						const observed = after[0]!, dirs = [...observed.bundles, settingsDir].map(canonicalPath);
						expect(draft.proposal?.summary?.also).toEqual(observed.spheres.filter(name => name !== "clients"));
						expect(sources.some(item => item.name === "from-settings")).toBe(true);
						expect(draft.proposal?.summary?.skills).toBe(sources.filter(item => item.kind === "skill" &&
							dirs.some(dir => canonicalPath(item.path).startsWith(dir + "/"))).length);
					}
					expect(sources.find(item => item.name === "source-order")?.path).toBe(usesExceptions && reorder
						? path.join(parent, "skills/source-order/SKILL.md") : inheritedWinner);
					expect(sources.some(item => item.name === "drop-custom")).toBe(!usesExceptions);
					expect(sources.some(item => item.name === "private-check")).toBe(!usesExceptions);
					expect(sources.some(item => item.name === "always-quiet")).toBe(Boolean(usesExceptions));
					if (replanning) expect(sources.some(item => item.name === "new-access")).toBe(true);
					// Change the template by hand without publishing fresh child rows.
					const applied = fs.readFileSync(policyFile);
					try {
						if (mode === 25 && usesExceptions) policy.spheres[0].bundles = policy.spheres[0].bundles.map(dir =>
							dir === child ? "~/" + path.relative(home, child) : dir);
						policy.spheres[0].deny.push("NewDeny");
						if (replanning) policy.spheres[0].allow = ["Private"];
						if (mode === 26) policy.spheres[0].projects_folder = replacement;
						put(policyFile, JSON.stringify(policy));
						const updated = (await discover())[0]!;
						if (mode === 25 && usesExceptions) expect(updated.active.some(item => item.name === "drop-custom")).toBe(false);
						expect(updated.active.some(item => item.name === "external-change")).toBe(mode === 26);
						expect(updated.active.some(item => item.name === "new-template")).toBe(replanning);
						if (replanning) expect(updated.active.some(item => item.name === "private-check")).toBe(false);
						if (replanning) expect(updated.active.some(item => item.name === "new-access")).toBe(false);
						if (sampleRpc) await compareRpc(updated, "rpc-mutated");
					} finally { fs.writeFileSync(policyFile, applied); }
					if (mode === 25 && !smoke) {
						try {
							const target = index % 2 === 0 ? "clients" : "beta", paths = [target === "clients" ? newProject : b];
							const request = { op: target === "clients" ? "other-list" : "new-list", list: "First attachment", path: global, spheres: [target], projects: paths };
							if (target === "clients") {
								const stale = JSON.parse(applied.toString());
								stale.lists[request.list] = { items: [] };
								stale.spheres.find(row => row.name === target).deny.push(request.list);
								if (!stowPolicy && !smoke) {
									stale.owner = "hand"; put(policyFile, JSON.stringify(stale));
									const copy = (await invoke(["plan", "-"], request, 1)).manualEdit!;
									expect(copy.reach.attachments).toContain(target);
									const pasted = structuredClone(stale);
									patch(pasted, copy.edits, policyFile); put(policyFile, JSON.stringify(pasted));
									expect((await discover(paths))[0]!.active.some(row => row.path === global)).toBe(false);
									stale.owner = "tools";
								}
								put(policyFile, JSON.stringify(stale));
							}
							const first = await invoke(["plan", "-"], request);
							await invoke(["apply", first.id, first.effect, "--yes"]);
							compare(first.after, await discover(paths), paths);
							const other = await invoke(["plan", "-"], { op: "new-list", list: "Other attachment", path: clicked, spheres: [target], projects: paths });
							await invoke(["apply", other.id, other.effect, "--yes"]);
							compare(other.after, await discover(paths), paths);
							await invoke(["undo", first.id, "--yes"]);
							const undone = (await discover(paths))[0]!;
							expect(undone.active.some(row => row.path === global)).toBe(true);
							expect(undone.active.some(row => row.path === clicked)).toBe(false);
							expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).spheres.find(row => row.name === target).deny).toContain("Other attachment");
						} finally { fs.writeFileSync(policyFile, applied); }
					}
					if (mode === 25) {
						// Remove or rename the template and change this child's policy in one save.
						const hand = JSON.parse(applied.toString());
						if (index % 3 === 0) {
							hand.spheres.find(s => s.name === template).name = "renamed";
							const links = hand.editors.simul.based_on;
							if (links[template]) { links.renamed = links[template]; delete links[template]; }
							for (const child of Object.keys(links)) if (links[child].sphere === template) links[child].sphere = "renamed";
							const link = links.clients;
							link.overrides = { ...link.overrides, discover: "git" };
						} else hand.spheres = hand.spheres.filter(s => s.name !== template);
						const local = hand.spheres.find(s => s.name === "clients");
						delete local.allow;
						local.deny = ["NewDeny", "Quiet"];
						const source = p("state/hand.json");
						put(source, JSON.stringify(hand));
						try {
							const errors: string[] = [];
							const status = editSpheresFile({ file: policyFile, editsDir: p("state/edits"), home,
								env: { ...env, VISUAL: 'cp "$SOURCE"', SOURCE: source }, out() {}, err(line) { errors.push(line); } });
							if (status) throw new Error(errors.join("\n"));
							const detached = (await discover())[0]!;
							if (index % 3 === 0) expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).spheres.find(row => row.name === "clients").discover).toBe("git");
							for (const skill of ["private-check", "external-change", "always-quiet"])
								expect(detached.active.some(item => item.name === skill)).toBe(false);
							if (sampleRpc) await compareRpc(detached, "rpc-mutated");
						} finally { fs.writeFileSync(policyFile, applied); }
					}
				}
				if (draft.reach) for (const snapshot of [...before, ...after]) if (snapshot) {
					for (const row of [...snapshot.active, ...snapshot.candidates])
						if (`${row.kind}:${row.name}` === draft.reach.item) expect(draft.reach.copies).toContain(row.path);
				}
				if (sampleRpc) {
					const observed = (mode === 2 ? (await discover([outside]))[0] : after[rpcProject])!;
					if (mode === 2) expect(observed.active.some(row => row.path === global)).toBe(false);
					await compareRpc(observed, "rpc-after");
				}
				let undo: string | undefined;
				if (mode === 29) {
					const saved = fs.readFileSync(policyFile);
					const hand = JSON.parse(saved.toString());
					hand.editors.simul.based_on.clients.template_id = layerId(10);
					const changed = JSON.stringify(hand);
					put(policyFile, changed);
					const conflict = await invoke(["undo", draft.id, "--yes"], undefined, 1);
					expect(conflict.refused).toContain("editors / simul / based_on / clients");
					expect(fs.readFileSync(policyFile, "utf8")).toBe(changed);
					undo = conflict.id;
					fs.writeFileSync(policyFile, saved);
				}
				const unrelated = linked && (mode === 29 || index % 7 === 0);
				if (unrelated) {
					const policy = JSON.parse(fs.readFileSync(policyFile, "utf8"));
					policy.lists.Unrelated = { items: ["tool:not-part-of-this-plan"] };
					if (mode === 25) policy.editors.simul.last = "clients";
					put(policyFile, JSON.stringify(policy));
				}
				if (scenario === 12) {
					await invoke(["done", draft.id, "--yes"]);
					if (!smoke) {
						const adoptedDisk = diskSnapshot();
						const remove = await invoke(["plan", "-"], { op: "remove", path: clicked, projects: folders });
						if (timedOut(remove)) throw new DiscoveryTimeout();
						await invoke(["apply", remove.id, remove.effect, "--yes"]);
						const shelved = await discover();
						compare(remove.after, shelved);
						const source = p("cfg/simul/kit"), target = p(index === 50 ? "cfg/simul/deeper/kit" : "relocated/deeper/kit"), original = fs.readFileSync(policyFile);
						fs.mkdirSync(path.dirname(target), { recursive: true });
						const moveEnv = { ...env, XDG_DATA_HOME: p("data"), SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([given]) };
						const args = [process.execPath, cli, "move"], plan = await run<{ refuse: string | null }>(
							[...args, "plan", "--from", source, "--to", target, "--projects", "-", "--json"], moveEnv, home, folders);
						expect(plan).toMatchObject({ refuse: "The spheres file lock must stay outside the move", changes: [] });
						const result = await run([...args, "apply", "--plan", "-", "--exec-id", "store-stays", "--json"], moveEnv, home, plan);
						expect(result).toMatchObject({ moved: false, outcome: "refused", refused: plan.refuse });
						const actual = await discover();
						expect(actual.map(x => x?.active)).toEqual(shelved.map(x => x?.active));
						if (sampleRpc) await compareRpc(actual[rpcProject]!, "rpc-refused");
						await invoke(["undo", remove.id, "--yes"]);
						expect(fs.readFileSync(policyFile)).toEqual(original);
						expect(diskSnapshot()).toEqual(adoptedDisk);
					}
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
				} else await invoke(undo ? ["recover", undo, "finish", "--yes"] : ["undo", draft.id, "--yes"]);
				if (scenario !== 12) {
					const restored = await discover();
					expect(restored.map(value => value?.active.map(row => JSON.stringify(row)).sort())).toEqual(
						before.map(value => value?.active.map(row => JSON.stringify(row)).sort()));
					if (unrelated) {
						const key = path.relative(home, stowPolicy ? stowSource : policyFile);
						const prior = JSON.parse(Buffer.from(disk.find(([name]) => name === key)![1], "base64").toString());
						prior.lists.Unrelated = { items: ["tool:not-part-of-this-plan"] };
						expect(JSON.parse(fs.readFileSync(policyFile, "utf8"))).toEqual(prior);
						expect(diskSnapshot().filter(([name]) => name !== key)).toEqual(disk.filter(([name]) => name !== key));
					} else expect(diskSnapshot()).toEqual(disk);
				}
				if (mode === 19) expect(fs.existsSync(path.join(storage, "fresh"))).toBe(false);
				if (mode === 25 && !smoke && (index === 14 || index % 3 === 0)) {
					const original = fs.readFileSync(policyFile, "utf8"), destination = p("new-parent/standalone-projects");
					fs.mkdirSync(path.dirname(destination));
					const doc = JSON.parse(original), parent = doc.spheres.find(row => row.name === "alpha");
					parent.settings.disabledExtensions = ["skill:source-order"];
					const overlap = { name: "future-overlap", auto_adds: [{ kind: "folder", value: path.dirname(destination) }],
						settings: { disabledExtensions: ["skill:global-note"] } };
					doc.spheres.push(overlap);
					put(policyFile, JSON.stringify(prepareBasedOn(null, doc, "published")));
					const setup = await invoke(["plan", "-"], { op: "new-sphere", destination, name: "standalone", template, createFolder: true });
					expect(setup.proposal?.summary).toMatchObject({ project: destination, unknown: true, unchecked: "New folder unchecked" });
					expect(setup.proposal?.estimate?.skills).toBeGreaterThan(0);
					expect(fs.existsSync(destination)).toBe(false);
					uncheckedHere++;
					delete parent.settings.disabledExtensions;
					overlap.settings.disabledExtensions = [];
					put(policyFile, JSON.stringify(prepareBasedOn(null, doc, "published")));
					const saved = diskSnapshot();
					const replacement = (await invoke(["apply", setup.id, setup.effect, "--yes"], undefined, 1)).draft!;
					expect(replacement.proposal?.gains).toContain("skill:source-order");
					expect(replacement.proposal?.gains).toContain("skill:global-note");
					expect(fs.existsSync(destination)).toBe(false);
					await invoke(["apply", replacement.id, replacement.effect, "--yes"]);
					const startup = (await discover([destination]))[0]!;
					expect(startup.spheres).toContain("standalone");
					expect(startup.active.some(item => item.name === "source-order" && item.path === inheritedWinner)).toBe(true);
					expect(startup.active.some(item => item.path === global)).toBe(true);
					if (index === 14) {
						const interrupt = Bun.spawnSync([process.execPath, cli, "kit", "undo", replacement.id, "--yes", "--json"],
							{ cwd: home, env: { ...env, SIMUL_KIT_TEST_CRASH: "intent:1" }, stdout: "ignore", stderr: "ignore" });
						expect(interrupt.signalCode).toBe("SIGKILL");
						const undo = (await invoke(["recover", replacement.id])).undo!;
						expect((await invoke(["recover", undo])).actions).toContain("put-back");
						await invoke(["recover", undo, "put-back", "--yes"]);
						const returned = (await discover([destination]))[0]!;
						expect(ids(returned.active)).toEqual(ids(startup.active));
					}
					await invoke(["undo", replacement.id, "--yes"]);
					expect(fs.existsSync(destination)).toBe(false);
					expect(diskSnapshot()).toEqual(saved);
					put(policyFile, original);
				}
				if (mode === 25 && !smoke && index === 14) {
					const initial = fs.readFileSync(policyFile, "utf8"), destination = p("git-decision"), projectFolder = path.join(destination, "work");
					const doc = JSON.parse(initial);
					const overlay = { name: "git-overlap", auto_adds: [{ kind: "marker", value: "./.git/HEAD" }],
						settings: { disabledExtensions: ["skill:global-note"] } };
					doc.spheres.push(overlay);
					put(policyFile, JSON.stringify(prepareBasedOn(null, doc, "published")));
					const draft = await invoke(["plan", "-"], { op: "new-sphere", name: "git-choice", destination, projectFolder });
					expect(draft.proposal?.summary).toMatchObject({ unknown: true, project: projectFolder });
					expect(draft.proposal?.gitDifference?.withoutGit).toContain("skill:global-note");
					uncheckedHere++;
					overlay.settings.disabledExtensions = [];
					put(policyFile, JSON.stringify(prepareBasedOn(null, doc, "published")));
					const saved = diskSnapshot();
					const replacement = (await invoke(["apply", draft.id, draft.effect, "--yes"], undefined, 1)).draft!;
					expect(replacement.proposal?.gains ?? []).not.toContain("skill:global-note");
					expect(replacement.proposal?.gitGains).toContain("skill:global-note");
					await invoke(["apply", replacement.id, replacement.effect, "--yes"]);
					fs.mkdirSync(projectFolder, { recursive: true });
					expect(Bun.spawnSync(["git", "init", "--quiet", projectFolder], { env }).exitCode).toBe(0);
					const startup = (await discover([projectFolder]))[0]!;
					expect(startup.spheres).toContain("git-overlap");
					expect(startup.active.some(item => item.path === global)).toBe(true);
					const independent = await oracle(rpcFixture, projectFolder, "cache/rpc-mutated");
					expect(independent.skills).toContainEqual(["global-note", global]);
					await invoke(["undo", replacement.id, "--yes"]);
					fs.rmSync(destination, { recursive: true });
					expect(diskSnapshot()).toEqual(saved);
					put(policyFile, initial);
				}
				retry = undefined;
				checked += checkedHere;
				unchecked += uncheckedHere;
				if (++done % 25 === 0) console.log(`Kit fuzz: ${done}/${fuzzCases} cases, ${checked} checked and ${unchecked} unchecked snapshots`);
			} catch (error) {
				if (stopping) return;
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
				if ((failed || stopping) && scenario === 12) unsealScratchDir(home);
				fs.rmSync(home, { recursive: true, force: true });
			}
		}
	})).finally(() => { for (const transport of transports) transport.close(); });
	stopFuzz = () => { stopping = true; return batch; };
	const results = await batch;
	stopFuzz = undefined;
	console.log(`Kit fuzz: ${done}/${fuzzCases} cases, ${checked} checked and ${unchecked} unchecked project snapshots, ${timeouts} discovery deadlines, seed ${seed}`);
	for (const result of results) if (result.status === "rejected") throw result.reason;
}, fuzzCases > defaultExtendedCases ? 14_400_000 : 59_000);
