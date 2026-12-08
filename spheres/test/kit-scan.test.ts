import { afterAll, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath } from "../src/anchors.ts";
import { discoverKit } from "../src/kit/discover.ts";
import { boundedOutput, discoveryEnv, isolatedCommand } from "../src/kit/discovery-isolation.ts";
import { readActivePolicy } from "../src/kit/deny-policy.ts";
import type { WorkerResult } from "../src/kit/discovery-worker.ts";
import type { ListReach } from "../src/kit/deny.ts";
import { patch, type Edit } from "../src/kit/engine/fields";
import type { Plan } from "../src/kit/engine/steps";
import { installedOmpVersion, matchingSdk, updateKitSdkAfterUpgrade } from "../src/kit/discover-sdk.ts";
import { projectKit, scanKit } from "../src/kit/scan.ts";
import { rpcSession } from "../src/rpc.ts";
import { spheresFileFrom, type Raw } from "../src/spheres-file.ts";
import { basedOn, prepareBasedOn, stageBasedOn } from "../src/based-on.ts";
import { editSpheresFile } from "../src/edit.ts";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-scan-"));
afterAll(() => fs.rmSync(root, { recursive: true, force: true }));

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

async function oracle(f: { p: (...parts: string[]) => string; home: string; agentDir: string; oracle: string }, project: string, label: string) {
	const output = f.p(`${label}.json`);
	const rpc = await rpcSession({ omp: exec, cwd: project, env: {
		HOME: f.home, PATH: "/opt/homebrew/bin:/usr/bin:/bin", PI_CONFIG_DIR: ".omp", PI_CODING_AGENT_DIR: f.agentDir,
		XDG_CONFIG_HOME: f.p("cfg"), XDG_STATE_HOME: f.p("state"), XDG_DATA_HOME: f.p("data"), XDG_CACHE_HOME: f.p("cache"),
		KIT_OBSERVER: output, TMPDIR: f.home,
	}, args: ["--offline", "--no-ui", "--no-lsp", "--no-title", "--no-prewalk", "--no-session", "--model", "kit-fixture/fixture-model", "--only-mcp=off-in-file", "--extension", f.oracle],
	commands: [{ id: "state", type: "get_state" }, { id: "commands", type: "get_available_commands" }], until: () => fs.existsSync(output), timeoutMs: 10_000, settleMs: 0 });
	if (rpc.timedOut || !fs.existsSync(output) || !rpc.responses.state || !rpc.responses.commands) {
		throw new Error(`Scratch omp ${label} did not finish (ready=${rpc.ready}, exit=${rpc.exit}): ${rpc.stderr}`);
	}
	return { ...JSON.parse(fs.readFileSync(output, "utf8")), responses: rpc.responses };
}

function cells(discovery: Awaited<ReturnType<typeof discoverKit>>, kind: string) {
	return discovery.cells.filter(c => c.state === "open" && c.kind === kind).map(c => [c.loadedAs, canonicalPath(c.loadedFrom!)]).sort();
}

// Run with the matching SDK installed in the pinned fixture or supplied by the caller.
// Set SIMUL_KIT_REQUIRE_ORACLE=1 to make a missing dependency fail a release gate.
if (process.env.SIMUL_KIT_REQUIRE_ORACLE === "1") test("the installed omp has a matching, sandboxed SDK", () => expect(hasSdk).toBe(true));
test.if(hasSdk)("discovery does not start MCP or unapproved providers", async () => {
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
			discoverKit("alpha", { sdkDir }, kit),
			process.platform === "darwin" ? discoverKit("alpha", { sdkDir, trust: [executable] }, kit) : undefined,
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
}, 16_000);

// Give each live omp its own state and agent directory. Do not start the
// live process until the SDK worker finishes, so they do not compete at startup.
for (const name of ["alpha", "beta"] as const) {
	test.if(hasSdk)(`scratch omp and discovery agree for ${name}`, async () => {
		const f = fixture(`live-${name}`);
		put(path.join(f.also, "mcp.json"), JSON.stringify({ mcpServers: {
			"off-in-file": { command: f.mcpChild, enabled: false },
		} }));
		const kit = scanKit({ policy: spheresFileFrom(f.raw, f.home), home: f.home, agentDir: f.agentDir, chezmoi: false });
		const discovered = await discoverKit(name, { sdkDir }, kit);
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
	}, 16_000);
}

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
	const shelf = f.p("managed-kit", "shelf");
	const file = skill(shelf, "kit-on-shelf", "Staged item.");
	const kit = scanKit({ home: f.home, agentDir: f.agentDir, policy: spheresFileFrom(f.raw, f.home), kitFolder: path.dirname(shelf), chezmoi: false });
	expect(kit.items.find(i => i.path === file)?.owner?.kind).toBe("kit");
	expect(projectKit(kit, f.projects).items.some(i => i.name === "kit-on-shelf")).toBe(false);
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

test.if(hasSdk)("workers drain a large reply and exit with a live interval", async () => {
	const f = fixture("worker-exit"), worker = path.join(repo, "spheres/src/kit/discovery-worker.ts");
	// This real handle would keep the child alive. Nothing waits for it to fire.
	const hold = put(f.p("hold.ts"), "setInterval(() => {}, 60000);\n");
	const names = Array.from({ length: 150 }, (_, i) => `timer-${i}`);
	const description = "A".repeat(700);
	for (const name of names) skill(f.alpha, name, description);
	const env = discoveryEnv(f.home, f.agentDir);
	const command = [process.execPath, "--no-env-file", "--preload", hold, worker];
	const output = await boundedOutput(isolatedCommand([...command, "declarative", sdkDir, f.agentDir, f.home])!,
		{ cwd: f.projects, env, ms: 8000, bytes: 2_000_000, input: JSON.stringify({ policy: f.raw, remotes: [] }) });
	expect(output.length).toBeGreaterThan(65536);
	expect((JSON.parse(output) as WorkerResult).active.filter(row => row.kind === "skill" && row.name.startsWith("timer-")).map(row => row.name).sort())
		.toEqual(names.toSorted());
	if (process.platform !== "darwin") return; // Executable providers require a file-read allowlist.
	const provider = put(f.p("commands.ts"), `export default pi => {
		for (const name of ${JSON.stringify(names)}) pi.registerCommand(name, {description: ${JSON.stringify(description)}, handler() {}});
	};`);
	const cmd = isolatedCommand([...command, "provider", sdkDir, "/nonexistent", provider, f.projects],
		[process.execPath, path.dirname(path.dirname(worker)), sdkDir, hold, provider])!;
	const registered = await boundedOutput(cmd, { cwd: sdkDir, env: discoveryEnv("/nonexistent"), ms: 8000, bytes: 2_000_000 });
	expect(registered.length).toBeGreaterThan(65536);
	expect((JSON.parse(registered) as { name: string }[]).map(row => row.name).sort()).toEqual(names.toSorted());
}, 20_000);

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

const smokeModes = [0, 1, 2, 14, 7, 8, 15, 16, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29];
const smokeIndices = [14, 15, 2, 6, 7, 12, 17, 18];
const smoke = process.env.SIMUL_KIT_FUZZ_CASES === undefined && process.env.SIMUL_KIT_FUZZ_START === undefined;
const fuzzCases = Number(process.env.SIMUL_KIT_FUZZ_CASES ?? smokeIndices.length);
test.if(hasSdk)("seeded Kit writes match isolated omp before Apply, after Apply, and after Undo", async () => {
	const seed = Number(process.env.SIMUL_KIT_FUZZ_SEED ?? 741893);
	const first = Number(process.env.SIMUL_KIT_FUZZ_START ?? 0);
	const workers = Number(process.env.SIMUL_KIT_FUZZ_WORKERS ?? 2);
	const cli = path.join(repo, "bin", "simul");
	let next = 0, checked = 0, unchecked = 0, done = 0, failed = false;
	const results = await Promise.allSettled(Array.from({ length: workers }, async () => {
		while (!failed && next < fuzzCases) {
			const position = next++;
			const index = smoke ? smokeIndices[position] : first + position;
			let state = (seed ^ Math.imul(index + 1, 0x9e3779b9)) >>> 0;
			const bit = () => {
				state ^= state << 13; state ^= state >>> 17; state ^= state << 5;
				return Boolean(state & 1);
			};
			const mode = smokeModes[index] ?? state % 30;
			const markerMove = mode === 14 || mode === 20 || mode === 24;
			const markerRemove = mode === 21 || mode === 23;
			const marker = markerMove || mode === 19 || markerRemove;
			const home = path.join(canonicalPath(root), `fuzz-${index}`), p = (...parts: string[]) => path.join(home, ...parts);
			const agentDir = p("agent"), cfg = p("cfg"), stateDir = p("state");
			const parent = p("cfg/simul/kit/bundles/parent");
			const child = mode === 23 ? p("project/real/kitBundle") : mode === 24 ? p("project/real/nested/kitBundle")
				: markerMove || markerRemove ? p("project/kitBundle") : path.join(parent, index === 0 || mode === 13 ? "nested" : bit() ? bit() ? "nested" : "rules/nested" : "../sibling");
			const a = p("project"), b = bit() ? path.join(a, "overlap") : p("second"), outside = p("outside");
			const newProject = p("clients"), linked = mode >= 25, missing = mode >= 27;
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
			const global = skill(agentDir, "global-note", "Global skill.");
			put(path.join(child, "mcp.json"), JSON.stringify({ mcpServers: { sample: { url: "http://127.0.0.1:9/" } } }));
			const sampleRpc = linked && (index === 14 || index === 15 || !smoke && index === 18)
				|| !smoke && (index === 1 || index === 2 || fuzzCases > 4 && [3, 8, 11, 12].includes(index));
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
					{ name: "alpha", projects_folder: a, bundles: bit() ? [parent, child, untouched, third] : [child, parent, third, untouched],
						...(linked && index % 3 > 0 && { template_id: layerId(0) }),
						...(linked && { settings: { "skills.customDirectories": [path.join(settingsDir, "skills")] } }),
						allow: mode !== 16 && mode !== 17 && bit() ? ["Private"] : [], deny: mode === 1 ? ["Literal"] : mode === 16 ? ["Exact"] : [] },
					{ name: "beta", projects_folder: b, bundles: [child, third], allow: mode !== 16 && mode !== 17 && bit() ? ["Private"] : [] },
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
					...(marker ? { Global: { items: ["skill:global-note"] } } : {}),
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
			put(policyFile, `${JSON.stringify(starting, null, 2)}\n`);
			const stowSource = p("stow", "project-policy", "simul", "spheres.json");
			if (stowPolicy) {
				fs.mkdirSync(path.dirname(stowSource), { recursive: true });
				fs.renameSync(policyFile, stowSource);
				fs.symlinkSync(stowSource, policyFile);
				fs.symlinkSync(cfg, cfgAlias);
			}
			if (mode === 7 && inaccessible) fs.chmodSync(path.dirname(inaccessible), 0);
			const env = { HOME: home, XDG_CONFIG_HOME: cfgAlias, XDG_STATE_HOME: stateDir, PI_CODING_AGENT_DIR: agentDir, PATH: process.env.PATH };
			const oracleEnv = { ...discoveryEnv(home, agentDir), ...env };
			const worker = isolatedCommand([process.execPath, "--no-env-file", path.join(repo, "spheres/src/kit/discovery-worker.ts"), "declarative", sdkDir, agentDir, home])!;
			async function run<T>(cmd: string[], environment: typeof env, cwd: string, input?: unknown, expected = 0) {
				const child = Bun.spawn(cmd, { env: environment, cwd, stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore", stdout: "pipe", stderr: "pipe" });
				// Watchdog, not a wait: a discovery child that writes its result and then keeps a handle open
				// never ends, which stalled a 200-case run for 50 minutes. Killing it fails the case instead.
				const watchdog = setTimeout(() => child.kill(), 180_000);
				try {
					const [code, out, err] = await Promise.all([child.exited, child.stdout.text(), child.stderr.text()]);
					if (code !== expected) throw new Error(`${cmd.slice(-5).join(" ")}: ${code}: ${out} ${err}`);
					return JSON.parse(out) as T;
				} finally { clearTimeout(watchdog); }
			}
			type Cell = Pick<WorkerResult["active"][number], "kind" | "path" | "name"> & {
				open: boolean; tokens: number | null; loadedAs?: string; shadowedBy?: string; list?: string; member?: string; reason: string;
			};
			type Summary = { projects: { path: string; spheres: string[]; checked?: boolean; unchecked?: string; cells: Cell[]; count: number; tokens: number }[] };
			type Draft = { id: string; effect: string; before: Summary; after: Summary; proposal?: Plan["proposal"];
				reach: ListReach; phase: string; manualEdit?: { edits: Edit[]; reach: ListReach }; actions?: string[]; refused?: string; draft?: Draft; warnings: string[]; undo?: string };
			const invoke = (args: string[], input?: unknown, expected = 0) => run<Draft>([process.execPath, cli, "kit", ...args, "--json"], env, home, input, expected);
			const folders = missing ? [newProject, leaf, ...(mode === 27 ? [replacement] : [])] : linked ? [launch ?? newProject]
				: [a, b, ...(smoke || mode === 2 || mode === 22 ? [] : [outside]), ...(inaccessible ? [inaccessible] : []), ...(mode === 22 ? [checkedProject] : [])];
			// The oracle sees the real tree and on-disk policy. It never receives preview aliases.
			const discover = (paths = folders) => {
				const activePolicy = readActivePolicy(policyFile, home, () => agentDir).policy;
				const policy = activePolicy.present ? activePolicy.raw : null;
				return Promise.all(paths.map(async cwd => {
					if (cwd === inaccessible && mode === 7) {
						expect(() => fs.accessSync(cwd, fs.constants.R_OK | fs.constants.X_OK)).toThrow();
						return null;
					}
					return await run<WorkerResult>(worker, oracleEnv, cwd, { policy, remotes: [] });
				}));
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
				: { op: "move", path: moved, destination: path.normalize(child) };
			const ids = (rows: { kind: string; name: string; path: string }[]) =>
				rows.map(row => `${row.kind}:${row.name}:${row.path}`).sort();
			function compare(side: Summary, actual: (WorkerResult | null)[], projected: boolean, paths = folders) {
				for (const [i, dir] of paths.entries()) {
					const row = side.projects.find(project => project.path === dir)!;
					expect(row).toBeDefined();
					if (!actual[i] || symlink && projected) {
						expect(row.checked).not.toBe(true);
						expect(row.unchecked).toMatch(!actual[i] ? /not accessible/ : /symbolic link/);
						unchecked++;
						continue;
					}
					expect(row.unchecked).toBe(ruleSupport ? "Executable providers are not checked" : undefined);
					expect(row.checked).toBe(true);
					expect(row.spheres).toEqual(actual[i]!.spheres);
					const active = actual[i]!.active;
					expect(ids(row.cells.filter(cell => cell.open).map(cell => ({ ...cell, name: cell.loadedAs ?? cell.name })))).toEqual(ids(active));
					expect({ count: row.count, tokens: row.tokens }).toEqual({
						count: active.length, tokens: active.reduce((sum, item) => sum + (item.tokens ?? 0), 0),
					});
					for (const cell of row.cells) {
						if (cell.shadowedBy) expect(active.some(item => item.path === cell.shadowedBy && item.kind === cell.kind && item.name === cell.name)).toBe(true);
						if (cell.list) expect(actual[i]!.removals.some(item => item.list === cell.list && item.id === cell.member
							&& cell.reason === (item.sphere ? "deny" : "restricted"))).toBe(true);
					}
					checked++;
				}
			}
			function diskSnapshot(dir = home): [string, string][] {
				return fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => {
					const file = path.join(dir, entry.name), relative = path.relative(home, file);
					if (["state", "data", "cache", "Library", "sealed", "rpc-before.json", "rpc-after.json", "rpc-mutated.json", ".omp", ".local"].includes(relative)
						|| relative === "agent/codex-client-version.json" || entry.name.endsWith(".lock") || /^agent\/[^/]+\.db(?:-.*)?$/.test(relative)) return [];
					if (entry.isDirectory()) return diskSnapshot(file);
					if (entry.isSymbolicLink()) return [[relative, `link:${fs.readlinkSync(file)}`]];
					return [[relative, fs.readFileSync(file).toString("base64")]];
				}).sort(([a], [b]) => a.localeCompare(b));
			}
			async function compareRpc(snapshot: WorkerResult, label: string) {
				const observed = await oracle(rpcFixture, linked ? folders[0] : mode === 2 ? outside : mode === 22 ? checkedProject : a, label);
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
				const before = await discover();
				const rpcProject = mode === 22 ? folders.indexOf(checkedProject) : 0;
				if (sampleRpc) await compareRpc((mode === 2 ? (await discover([outside]))[0] : before[rpcProject])!, "rpc-before");
				if (marker) await invoke(["consent", "grant", "-", "--yes"], { kind: "plain", target: mode === 19 ? storage : child });
				if (stowPolicy) await invoke(["consent", "grant", "-", "--yes"], {
					kind: "stow", exact: true, target: path.join(cfgAlias, "simul/spheres.json"), source: stowSource,
					config: { binary: "/usr/bin/false", directory: p("stow"), package: "project-policy", target: cfgAlias },
				});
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
				if (mode === 25 && adjusted) draft = await invoke(["plan", "-"], { ...operation, projects: folders, adjusted, adjustFrom: draft.id });
				compare(draft.before, before, false);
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
					compare(draft.before, before, false);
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
					compare(draft.before, before, false);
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
				if (index === 0) expect(draft.after.projects.find(project => project.path === a)?.cells.find(cell => cell.path === path.join(child, "rules/moving.md"))).toMatchObject({ open: false, shadowedBy: duplicate });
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
				await invoke(["apply", draft.id, draft.effect, "--yes"]);
				const after = await discover();
				compare(draft.after, after, true);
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
					if (mode === 25) {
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
							compare(first.after, await discover(paths), true, paths);
							const other = await invoke(["plan", "-"], { op: "new-list", list: "Other attachment", path: clicked, spheres: [target], projects: paths });
							await invoke(["apply", other.id, other.effect, "--yes"]);
							compare(other.after, await discover(paths), true, paths);
							await invoke(["undo", first.id, "--yes"]);
							const undone = (await discover(paths))[0]!;
							expect(undone.active.some(row => row.path === global)).toBe(true);
							expect(undone.active.some(row => row.path === clicked)).toBe(false);
							expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).spheres.find(row => row.name === target).deny).toContain("Other attachment");
						} finally { fs.writeFileSync(policyFile, applied); }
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
				await invoke(undo ? ["recover", undo, "finish", "--yes"] : ["undo", draft.id, "--yes"]);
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
					unchecked++;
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
					unchecked++;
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
					const independent = await oracle(rpcFixture, projectFolder, "rpc-mutated");
					expect(independent.skills).toContainEqual(["global-note", global]);
					await invoke(["undo", replacement.id, "--yes"]);
					fs.rmSync(destination, { recursive: true });
					expect(diskSnapshot()).toEqual(saved);
					put(policyFile, initial);
				}
				if (++done % 25 === 0) console.log(`Kit fuzz: ${done}/${fuzzCases} cases, ${checked} checked and ${unchecked} unchecked snapshots`);
			} catch (error) {
				failed = true;
				throw new Error(`seed=${seed} case=${index} op=${JSON.stringify(operation)}`, { cause: error });
			} finally {
				if (inaccessible) fs.chmodSync(path.dirname(inaccessible), 0o700);
				fs.rmSync(home, { recursive: true, force: true });
			}
		}
	}));
	for (const result of results) if (result.status === "rejected") throw result.reason;
	console.log(`Kit fuzz: ${fuzzCases} cases, ${checked} checked and ${unchecked} unchecked project snapshots, seed ${seed}`);
}, fuzzCases > smokeIndices.length ? 14_400_000 : 59_000);
