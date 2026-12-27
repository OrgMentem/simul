import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { adopt, layout } from "./kit-folder-fixture";
import { kitSourceCli, skillName, sourceFixture } from "./kit-source-fixture";
import type { KitNotice } from "../src/kit/types";
import type { Journal } from "../src/kit/journal";
import { ruleSecrets } from "../src/kit/rule-secrets";
import { heaviest } from "../src/kit/proactive";
import { installedOmp } from "../src/kit/omp-host";
import { isolatedCommand } from "../src/kit/discovery-isolation";

function run(f: { aProject: string; env: Record<string, string | undefined>; root: string }, args: string[], input?: unknown) {
	const p = Bun.spawnSync([process.execPath, kitSourceCli, ...args, "--json"], {
		cwd: f.aProject, env: { ...f.env, TMPDIR: f.root, SIMUL_SPHERES: undefined, SIMUL_KIT_TEST_CRASH: undefined },
		stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe",
	});
	return { status: p.exitCode, signal: p.signalCode, stdout: p.stdout.toString(), stderr: p.stderr.toString() };
}

function movedSkill(f: ReturnType<typeof fixture>, name: string, projects: string[]) {
	return write(f.rel("omp/managed-skills", name, "SKILL.md"),
		`---\nname: ${name}\ndescription: Learned skill\nx-omp-provenance:\n  projects: ${JSON.stringify(projects)}\n---\nPrivate instructions\n`);
}

function expectNoStoredSecret(root: string, ...secrets: string[]) {
	const dirs = ["state", "cache", "data", "config", "omp"].map(dir => path.join(root, dir));
	while (dirs.length) {
		const dir = dirs.pop()!;
		if (!fs.existsSync(dir)) continue;
		for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
			const file = path.join(dir, entry.name);
			if (entry.isDirectory()) dirs.push(file);
			else if (entry.isFile()) {
				const payload = fs.readFileSync(file);
				for (const secret of secrets) expect(payload.includes(secret)).toBe(false);
			}
		}
	}
}

test("Rule secret detection catches credential names with an underscore prefix", () => {
	const value = "Pr3fixed_Secr3t_vAlu3_9xk2";
	for (const line of [`export DB_PASSWORD=${value}`, `STRIPE_API_KEY: ${value}`, `OPENAI_API_KEY="${value}"`, `AWS_SECRET_ACCESS_KEY=${value}`,
		`EXAMPLE_PASSWORD=abcdefghijklmnopqrst PASSWORD=${value}`])
		expect(ruleSecrets(`# Rule\n${line}\n`)).toEqual([{ line: 2, category: "credential-assignment" }]);
	expect(ruleSecrets(`---\ndb_password: ${value}\n---\nBody\n`)).toContainEqual({ line: 2, category: "credential-assignment" });
	expect(ruleSecrets(`mypassword=${value}\n`)).toEqual([]);
});

test("Kit shows bounded detector and provenance evidence without exporting credentials or skill bodies", () => {
	const f = fixture();
	try {
		const checks = Boolean(installedOmp(f.root) && isolatedCommand([process.execPath]));
		const secret = "ghp_" + "Z2y3x4w5v6u7t8s9r0q1p2o3n4m5";
		const rule = write(f.rel("a/rules/key.md"), `---\ndescription: ${secret}\n---\npassword: \${RULE_PASSWORD}\n`);
		const bodySecret = "fixtUR3_07bhF0xWJcn_b0dY";
		const bodyRule = write(f.rel("a/rules/body-key.md"), `---\ndescription: Local configuration\n---\nclient_secret: ${bodySecret}\n`);
		const foldedSecret = "Fold3d_kJ4G9hE8w9Qe_24TwN";
		const folded = write(f.rel("a/rules/folded.md"), `---\ndescription: >-\n  password:\n  ${foldedSecret}\n---\n`);
		const escaped = write(f.rel("a/rules/escaped.md"), `---\ndescription: "gh\\u0070${secret.slice(3)}"\n---\n`);
		write(f.rel("a/rules/example.md"), "Use password: ${RULE_PASSWORD} or an example placeholder.\n");
		write(f.rel("a/skills/missing/SKILL.md"), "No front matter\n");
		write(f.rel("a/skills/invalid/SKILL.md"), "---\nname: [invalid\n---\n");
		write(f.rel("a/skills/blank/SKILL.md"), "---\nname: blank\ndescription: '  '\n---\n");
		write(f.rel("a/skills/hidden/SKILL.md"), "---\nname: hidden\ndescription: Valid but never listed\nhide: true\n---\n");
		const marker = f.rel("mcp-started");
		json(f.rel("a/mcp.json"), { mcpServers: { absent: { command: "/bin/sh", args: ["-c", `touch '${marker}'`] } } });
		const learned = movedSkill(f, "learned", [f.aProject]), other = f.rel("other");
		fs.mkdirSync(other);
		movedSkill(f, "conflict", [f.aProject, f.bProject]);
		movedSkill(f, "missing-origin", [f.aProject, f.rel("not-present")]);
		movedSkill(f, "outside", [f.aProject, other]);
		for (const flags of [[], ["--refresh"], ["--reach"]]) {
			const p = run(f, ["scan", ...flags]);
			expect(p.status).toBe(0);
			for (const value of [secret, bodySecret, foldedSecret]) expect(p.stdout + p.stderr).not.toContain(value);
			expect(p.stdout).not.toContain("Private instructions");
			const { notices, columns } = JSON.parse(p.stdout) as { notices: KitNotice[]; columns?: { name: string; checked: boolean }[] };
			if (checks && flags.includes("--reach")) expect(columns?.find(col => col.name === "a")?.checked).toBe(true);
			expect(notices.filter(n => n.kind === "broken-skill").map(n => [path.basename(path.dirname(n.path!)), n.category]).sort()).toEqual([
				["blank", "blank-description"], ["invalid", "front-matter"], ["missing", "front-matter"],
			]);
			expect(notices.filter(n => n.kind === "rule-secret")).toEqual(expect.arrayContaining([
				expect.objectContaining({ path: rule, line: 2, category: "credential-token", action: expect.objectContaining({ verb: "review-rule" }) }),
				expect.objectContaining({ path: bodyRule, line: 4, category: "credential-assignment" }),
				expect.objectContaining({ path: folded, line: 2, category: "credential-assignment" }),
				expect.objectContaining({ path: escaped, line: 2, category: "credential-token" }),
			]));
			expect(notices.filter(n => n.kind === "rule-secret")).toHaveLength(4);
			expect(notices.filter(n => n.kind === "learned-skill")).toEqual([
				expect.objectContaining({ path: learned, sphere: "a", message: "Learned in projects in a" }),
			]);
			expect(notices.some(n => n.kind?.includes("mcp"))).toBe(false);
		}
		for (const [file, name, value] of [[rule, "key", secret], [folded, "folded", foldedSecret], [escaped, "escaped", secret]]) {
			const fields = run(f, ["fields", "-"], { path: file, kind: "rule", name });
			expect(fields.status).toBe(1);
			expect(JSON.parse(fields.stdout).refused).toContain("Review this rule in an editor");
			expect(fields.stdout + fields.stderr).not.toContain(value);
		}
		const ownBundle = path.join(f.aProject, ".agents");
		fs.mkdirSync(ownBundle);
		f.grant(ownBundle);
		const view = run(f, ["move-learned", "--skill", "learned", "--sphere", "a", "--view"]);
		expect(view.status).toBe(0);
		expect(typeof JSON.parse(view.stdout).effect).toBe("string");
		for (const value of [secret, bodySecret, foldedSecret]) expect(view.stdout + view.stderr).not.toContain(value);
		expect(fs.existsSync(marker)).toBe(false);
		expectNoStoredSecret(f.root, secret, bodySecret, foldedSecret);
	} finally { f.close(); }
});

test("Planning and recovery refuse a secret-bearing rule before saving its contents in a journal", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const clean = "---\ndescription: Local rule\n---\nSafe rule body\n";
		const file = write(f.rel("a/rules/local.md"), clean);
		const secret = "Payl04d_8zXTjC4Jikygcb3f";
		const request = { op: "edit", path: file, fields: { description: "Changed rule description" } };
		f.refuse(["plan", "-"], /Review this rule in an editor/, { ...request, fields: { description: `password: ${secret}` } });
		const first = f.plan(request), guarded = `${clean}password: ${secret}\n`;
		write(file, guarded);
		f.refuse(["plan", "-"], /Review this rule in an editor/, request);
		f.refuse(["apply", first.id, first.effect, "--yes"], /Review this rule in an editor/);
		expect(read(file)).toBe(guarded);
		write(file, clean);
		const second = f.plan(request);
		expect(f.cli(["apply", second.id, second.effect, "--yes"], undefined, "intent:0").crash).toBe("SIGKILL");
		write(file, guarded);
		const result = run(f, ["recover", second.id, "finish", "--yes"]);
		expect(result.status).toBe(1);
		expect(JSON.parse(result.stdout).refused).toContain("Review this rule in an editor");
		expect(result.stdout + result.stderr).not.toContain(secret);
		expect(read(file)).toBe(guarded);
		expectNoStoredSecret(f.root, secret);
	} finally { f.close(); }
});

for (const undo of [false, true]) test(`Legacy rule ${undo ? "Undo" : "recovery"} refuses an added secret and can resume after removal`, () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const clean = "---\ndescription: Local rule\n---\nBody\n";
		const file = write(f.rel("a/rules/local.md"), clean);
		const draft = f.plan({ op: "edit", path: file, fields: { description: "Changed rule description" } });
		const apply = ["apply", draft.id, draft.effect, "--yes"];
		if (undo) f.ok(apply);
		else expect(f.cli(apply, undefined, "intent:0").crash).toBe("SIGKILL");
		const receipt = f.rel("state", "simul", "kit-journal", `${draft.id}.json`);
		const legacy = JSON.parse(read(receipt)) as Journal;
		for (const step of [...legacy.plan.steps, ...legacy.inverse]) if (step?.type === "patch" && step.path === file) step.format = "markdown";
		json(receipt, legacy);
		const before = read(file), secret = "AddeD_Secr3t_4rU3v9ewnUu3";
		const guarded = `${before}client_secret: ${secret}\n`;
		write(file, guarded);
		const recovery = ["recover", draft.id, "finish", "--yes"];
		const result = run(f, undo ? ["undo", draft.id, "--yes"] : recovery);
		expect(result.status).toBe(1);
		expect(JSON.parse(result.stdout).refused).toContain("Review this rule in an editor");
		expect(result.stdout + result.stderr).not.toContain(secret);
		expect(read(file)).toBe(guarded);
		expectNoStoredSecret(f.root, secret);
		write(file, before);
		// A refused Undo wrote nothing and left nothing to recover: it runs again as it was asked.
		expect(run(f, undo ? ["undo", draft.id, "--yes"] : recovery).status).toBe(0);
		if (undo) expect(read(file)).toBe(clean);
		else {
			const fields = run(f, ["fields", "-"], { path: file, name: "local", kind: "rule" });
			expect(fields.status).toBe(0);
			expect(JSON.parse(fields.stdout).fields).toContainEqual(expect.objectContaining({ key: "description", value: "Changed rule description" }));
			expect(read(file)).toEndWith("\nBody\n");
		}
		expectNoStoredSecret(f.root, secret);
	} finally { f.close(); }
});

test("Undo does not copy a secret already stored in a legacy rule receipt", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(f.rel("a/rules/local.md"), "---\ndescription: Local rule\n---\nBody\n");
		const draft = f.plan({ op: "edit", path: file, fields: { description: "Changed rule description" } });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const journals = f.rel("state", "simul", "kit-journal"), receipt = path.join(journals, `${draft.id}.json`);
		const legacy = JSON.parse(read(receipt)) as Journal;
		const step = legacy.inverse.find(step => step?.type === "patch" && step.path === file);
		if (step?.type !== "patch" || !step.exact) throw new Error("Expected the saved inverse rule patch");
		const secret = "KePt_0ldS3cret_tHtYwkw3Wn2";
		step.format = "markdown";
		step.exact.text += `client_secret: ${secret}\n`;
		json(receipt, legacy);
		const before = read(file), saved = read(receipt), files = fs.readdirSync(journals).sort();
		const result = run(f, ["undo", draft.id, "--yes"]);
		expect(result.status).toBe(1);
		expect(JSON.parse(result.stdout).refused).toContain("Review this rule in an editor");
		expect(result.stdout + result.stderr).not.toContain(secret);
		expect(read(file)).toBe(before);
		expect(fs.readdirSync(journals).sort()).toEqual(files);
		expect(read(receipt)).toBe(saved);
	} finally { f.close(); }
});

test("Only newer MCP startup failures for the same server show a notice, without error text", () => {
	const f = fixture();
	try {
		const marker = f.rel("mcp-started"), config = json(f.rel("a/mcp.json"), {
			mcpServers: { same: { command: "/bin/sh", args: ["-c", `touch '${marker}'`] } },
		});
		fs.utimesSync(config, new Date("2026-12-01T01:00:00Z"), new Date("2026-12-01T01:00:00Z"));
		const timestamp = "2026-12-01T01:00:01.000Z";
		const secret = "ghp_" + "Test77Mcp0X1x2x3x4x5x6x7x8";
		const log = f.rel("omp/omp-debug.log"), rotating = f.rel(".omp/logs/omp.2026-12-01.42.log");
		const entry = (name: string, message = "MCP tool load failed") => JSON.stringify({
			timestamp, level: "error", pid: 42, message, path: `mcp:${name}`, error: `upstream failed: ${secret}\nserver stderr`,
		}) + "\n";
		function notices(...args: string[]) {
			const reply = run(f, ["scan", ...args]);
			expect(reply.status).toBe(0);
			for (const text of [secret, "upstream failed", "server stderr"]) expect(reply.stdout + reply.stderr).not.toContain(text);
			const result = JSON.parse(reply.stdout);
			expect(result.items).toContainEqual(expect.objectContaining({ kind: "mcp", name: "same" }));
			return result.notices.filter((n: KitNotice) => n.kind === "mcp-start-failure");
		}
		expect(notices()).toEqual([]);
		write(log, entry("other") + entry("same", "MCP reconnect failed"));
		expect(notices()).toEqual([]);
		write(log, entry("same"));
		const want = [expect.objectContaining({ name: "same", path: config, bundle: f.a, sphere: "a",
			message: "MCP server failed to start", action: { verb: "review-server", label: "View error", request: { path: config, name: "same" } } })];
		expect(notices()).toEqual(want);
		fs.mkdirSync(path.dirname(rotating), { recursive: true });
		fs.renameSync(log, rotating);
		expect(notices("--refresh")).toEqual(want);
		fs.utimesSync(config, new Date("2026-12-01T01:00:02Z"), new Date("2026-12-01T01:00:02Z"));
		expect(notices("--refresh")).toEqual([]);
		expect(fs.existsSync(marker)).toBe(false);
	} finally { f.close(); }
});

test("Start cost uses the requested budget and labels an estimate with no probe", () => {
	const f = fixture();
	try {
		skill(f.a, "large", "x".repeat(64_000));
		write(f.rel("a/rules/always.md"), `---\nalwaysApply: true\n---\n${"r".repeat(12)}`);
		skill(f.b, "small", "tiny");
		write(f.rel("b/skills/manual/SKILL.md"), "---\nname: manual\ndescription: Valid but never listed\ndisableModelInvocation: true\n---\n");
		function scan(...args: string[]) {
			const p = run(f, ["scan", ...args]);
			expect(p.status).toBe(0);
			return JSON.parse(p.stdout);
		}
		const warnings = (rows: { notices: KitNotice[] }) => rows.notices.filter(n => n.kind === "high-context-cost");
		const plain = scan();
		expect(plain.startBudget).toBe(32000);
		expect(plain.contextCosts).toEqual([
			{ sphere: "a", skills: 1, descriptionTokens: 16000, startTokens: 16005, estimateOnly: true },
			{ sphere: "b", skills: 2, descriptionTokens: 1, startTokens: 3, estimateOnly: true },
		]);
		expect(warnings(plain)).toEqual([]);
		// The warning names the item that puts the sphere over the budget, not the rule that is not needed to get under it.
		expect(warnings(scan("--start-budget", "16000"))).toEqual([
			expect.objectContaining({ sphere: "a", bundle: f.a, startTokens: 16005, startBudget: 16000, message: expect.stringContaining("items only, no probe"),
				heavy: [{ kind: "skill", name: "large", path: f.rel("a/skills/large/SKILL.md"), tokens: 16002 }] }),
		]);
		skill(f.rel("omp"), "shared", "tiny");
		const probes = ["--start-probes", JSON.stringify({ a: { baseTokens: 20_000, startTokens: 28_000 }, b: { startTokens: 32_000 } })];
		const compared = scan("--refresh", ...probes);
		expect(compared.contextCosts.map((row: { startTokens: number }) => row.startTokens)).toEqual([36005, 32000]);
		expect(warnings(compared)).toEqual([
			expect.objectContaining({ sphere: "a", startTokens: 36005, startBudget: 32000, estimateOnly: false, message: "High context cost: 36,005 tokens vs. 32,000 budget" }),
		]);
		expect(scan("--refresh", compared.fingerprint, ...probes).unchanged).toBe(true);
		const off = scan("--refresh", compared.fingerprint, "--start-budget", "off", ...probes);
		expect(off.startBudget).toBeNull();
		expect(warnings(off)).toEqual([]);
		expect(warnings(scan("--start-budget", "48000", ...probes))).toEqual([]);
	} finally { f.close(); }
});

test("Move to Kit keeps the start cost and the unused-skill notice of a bundle", () => {
	const f = layout();
	try {
		const draft = adopt(f);
		const costs = () => {
			const p = run(f, ["scan"]);
			expect(p.status).toBe(0);
			return JSON.parse(p.stdout).contextCosts;
		};
		const before = costs();
		expect(before).toContainEqual(expect.objectContaining({ sphere: "a", skills: 1 }));
		f.applyPlan(draft);
		// The attachment has another name than the Kit bundle, so omp reads the bundle through an alias.
		expect(fs.existsSync(f.rel("config/simul/kit/bundles/.attach/a/.agents"))).toBe(true);
		expect(costs()).toEqual(before);

		const now = Date.now() + 34 * 86_400_000, start = new Date(now - 86_400_000);
		for (const id of ["first", "second"]) {
			const session = write(f.rel("omp/sessions/cwd", `${id}.jsonl`),
				JSON.stringify({ type: "session", version: 3, id, cwd: f.aProject, timestamp: start.toISOString() }) + "\n");
			fs.utimesSync(session, start, start);
		}
		const code = `import {scanKit} from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/scan.ts"))};
			import {refreshSkillUsage,skillUsageNotices} from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/skill-usage.ts"))};
			const scan = scanKit({ chezmoi: false }); refreshSkillUsage(scan, ${now}); skillUsageNotices(scan, ${now}); console.log(JSON.stringify(scan.notices));`;
		const usage = Bun.spawnSync([process.execPath, "-e", code], { env: f.env, stdout: "pipe", stderr: "pipe" });
		if (!usage.success) throw new Error(usage.stderr.toString());
		expect((JSON.parse(usage.stdout.toString()) as KitNotice[]).filter(n => n.kind === "unused-skill").map(n => n.path))
			.toEqual([path.join(f.destination, "skills/item/SKILL.md")]);
	} finally { f.close(); }
});

test("A source skill that one sphere denies costs nothing in that sphere only", () => {
	const f = sourceFixture();
	try {
		const source = f.install(f.remote().url, ["a", "b"]);
		const costs = () => Object.fromEntries(f.ok<{ contextCosts: { sphere: string; skills: number; startTokens: number }[] }>(["scan", "--json"])
			.contextCosts.map(row => [row.sphere, row]));
		const before = costs();
		expect(before.a.skills).toBe(1);
		expect(before.b.skills).toBe(1);
		const policy = JSON.parse(read(f.policy));
		((policy.editors ??= {}).simul ??= {}).source_skill_denies = { [source.id]: { a: [skillName] } };
		json(f.policy, policy);
		const after = costs();
		expect(after.a).toMatchObject({ skills: 0, startTokens: 0 });
		expect(after.b).toEqual(before.b);
	} finally { f.close(); }
});

test("A skill that an ignored-skills glob turns off costs nothing", () => {
	const f = fixture();
	try {
		skill(f.a, "quiet-one", "x".repeat(400));
		skill(f.a, "heard", "tiny");
		write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), "skills:\n  ignoredSkills: [quiet-*]\n");
		const p = run(f, ["scan"]);
		expect(p.status).toBe(0);
		expect(JSON.parse(p.stdout).contextCosts).toContainEqual(expect.objectContaining({ sphere: "a", skills: 1 }));
	} finally { f.close(); }
});

test("The heavy items are the fewest heaviest that bring a session under the budget, at most three", () => {
	const weights = [{ kind: "skill", name: "a", path: "/a", tokens: 10 }, { kind: "rule", name: "b", path: "/b", tokens: 30 },
		{ kind: "skill", name: "c", path: "/c", tokens: 5 }, { kind: "skill", name: "d", path: "/d", tokens: 20 }];
	expect(heaviest(weights, 65, 20).map(w => w.name)).toEqual(["b", "d"]);
	expect(heaviest(weights, 65, 0).map(w => w.name)).toEqual(["b", "d", "a"]);
	expect(heaviest(weights, 65, 65)).toEqual([]);
});

test("Waiting updates follow the actual launch attachments, and the check changes no candidate", () => {
	const f = sourceFixture();
	try {
		const a = f.remote("alpha"), b = f.remote("beta");
		const first = f.install(a.url, ["a"]), second = f.install(b.url, ["b"]);
		for (const source of [first, second]) f.source("configure", { id: source.id, setting: "tell" });
		a.markdown(); b.markdown();
		const firstUpdate = f.check(first.id).row.pending, secondUpdate = f.check(second.id).row.pending;
		expect(firstUpdate).toBeDefined(); expect(secondUpdate).toBeDefined();
		for (const [project, id] of [[f.aProject, first.id], [f.bProject, second.id]]) {
			const result = f.ok<{ count: number; notices: KitNotice[] }>(["waiting-updates", "--project", project, "--json"]);
			expect(result.count).toBe(1);
			expect(result.notices[0].action?.request.id).toBe(id);
		}
		const other = f.rel("other"); fs.mkdirSync(other);
		expect(f.ok(["waiting-updates", "--project", other, "--json"])).toEqual({ count: 0, notices: [] });
		for (const [project, override, ids] of [
			[f.aProject, "none", []], [f.aProject, "none,+b", [second.id]], [f.aProject, "+b", [first.id, second.id]],
		] as const) {
			const reply = f.run(["waiting-updates", "--project", project, "--sphere", "a", "--json"], undefined, { SIMUL_SPHERES: override });
			expect(reply.status).toBe(0);
			const result = JSON.parse(reply.stdout);
			expect(result.count).toBe(ids.length);
			expect(result.notices.map((n: KitNotice) => n.action?.request.id).sort()).toEqual([...ids].sort());
		}
		expect(f.current(first.id).pending).toEqual(firstUpdate);
		expect(f.current(second.id).pending).toEqual(secondUpdate);
	} finally { f.close(); }
	// Two Git sources with a waiting update before the first query: two installs, two checks and 24 Git commands.
	// Measured 5.8-8 s alone at load average 115-160 (12 s once).
}, 120_000);

function moveFixture() {
	const f = fixture(), destination = path.join(f.aProject, ".agents");
	fs.mkdirSync(destination);
	const source = movedSkill(f, "learned", [f.aProject]);
	return { f, destination, source, target: path.join(destination, "skills/learned/SKILL.md") };
}

test("Learned move checks ownership and previews lost scope and name clashes before writing", () => {
	const { f, destination, source, target } = moveFixture();
	try {
		const clash = skill(f.a, "learned");
		const args = ["move-learned", "--skill", "learned", "--sphere", "a"];
		expect(run(f, args).status).toBe(1);
		f.grant(destination);
		const reply = run(f, args);
		expect(reply.status).toBe(0);
		const draft = JSON.parse(reply.stdout);
		expect(draft.lostReach).toEqual(["b", "Other"]);
		expect(draft.shadowing).toContain(clash);
		const original = read(source);
		expect(fs.existsSync(target)).toBe(false);
		write(source, original + "Changed after review\n");
		expect(run(f, ["apply", draft.id, draft.effect, "--yes"]).status).toBe(1);
		expect(fs.existsSync(target)).toBe(false);
	} finally { f.close(); }
});

// One test per crash point: the points start about 110 CLI runs, and two tests with a loop each took 7-18 s
// under load. The Learned move and its Undo each have two steps. A crash point at index 2 must not fire: that
// test proves the other points cover every step.
const learnedSteps = 2;
for (const undo of [false, true]) {
	const boundaries = ["intent", "effect", "receipt"].flatMap(boundary => Array.from({ length: learnedSteps + 1 }, (_, index) => `${boundary}:${index}`));
	for (const point of ["pending", "done", ...(undo ? [] : ["prepared:0", "staged:0"]), ...boundaries]) {
		test(`Learned ${undo ? "Undo" : "move"} can finish after a crash at each journal step (${point})`, () => {
			const { f, destination, source, target } = moveFixture();
			try {
				f.grant(destination);
				const before = read(source);
				const draft = f.plan({ op: "file-in", name: "learned", learnedSphere: "a" });
				if (undo) f.ok(["apply", draft.id, draft.effect, "--yes"]);
				if (point === "prepared:0" || point === "staged:0") expect(draft.steps[0].type).toBe("mkdir");
				const command = undo ? ["undo", draft.id, "--yes"] : ["apply", draft.id, draft.effect, "--yes"];
				const crash = f.cli(command, undefined, point);
				if (point.endsWith(`:${learnedSteps}`)) {
					expect(crash.crash).toBeNull();
					expect(crash.status).toBe(0);
					expect(crash.reply!.steps.length).toBe(learnedSteps);
					return;
				}
				expect(crash.crash).toBe("SIGKILL");
				const id = undo ? f.ok(["recover", draft.id]).undo! : draft.id;
				expect(f.ok(["recover", id, "finish", "--yes"]).phase).toBe("done");
				expect(read(undo ? source : target)).toBe(before);
				expect(fs.existsSync(undo ? target : source)).toBe(false);
			} finally { f.close(); }
		});
	}
}
