import * as fs from "node:fs";
import * as path from "node:path";
import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { fixture, json, skill, write } from "./kit-engine-fixture";
import { kitSourceCli, sourceFixture, upstreamPath, type SourceDraft } from "./kit-source-fixture";
import type { KitNotice } from "../src/kit/types";
import { HANG_MS } from "./scratch";

// A child that runs out of its time fails with no message. The cap matches the fixture's CLI runs: a scan or a usage
// refresh took up to 1 s alone at load average 160.
function scan(f: { aProject: string; env: Record<string, string | undefined> }, ...args: string[]) {
	const reply = Bun.spawnSync([process.execPath, kitSourceCli, "scan", ...args, "--json"], { cwd: f.aProject, env: f.env, stdout: "pipe", stderr: "pipe", timeout: HANG_MS });
	if (!reply.success) throw new Error(reply.stderr.toString());
	return JSON.parse(reply.stdout.toString());
}

function refreshUsage(f: { env: Record<string, string | undefined> }, at: number, budget?: number) {
	const code = `import {scanKit} from ${JSON.stringify(path.resolve(import.meta.dir, "../src/kit/scan.ts"))}; import {refreshSkillUsage,skillUsageNotices} from ${JSON.stringify(path.resolve(import.meta.dir, "../src/kit/skill-usage.ts"))}; const at=Number(process.argv[1]), scan=scanKit({chezmoi:false}); const out=refreshSkillUsage(scan,at,process.argv[2] ? Number(process.argv[2]) : undefined); skillUsageNotices(scan,at); console.log(JSON.stringify({...out,notices:scan.notices}));`;
	const proc = Bun.spawnSync([process.execPath, "-e", code, "--", String(at), ...(budget === undefined ? [] : [String(budget)])], { env: f.env, stdout: "pipe", stderr: "pipe", timeout: HANG_MS });
	if (!proc.success) throw new Error(proc.stderr.toString());
	return JSON.parse(proc.stdout.toString()) as { complete: boolean; bytes: number; notices: KitNotice[] };
}

function scopes(f: ReturnType<typeof fixture>) {
	const rust = path.join(f.aProject, "rust-project"), go = path.join(f.aProject, "go-project"), python = path.join(f.bProject, "python-project");
	write(path.join(rust, "Cargo.toml"), '[package]\nname="rust-project"\nversion="0.1.0"\n');
	write(path.join(go, "go.mod"), "module example.invalid/go-project\n\ngo 1.25\n");
	write(path.join(python, "pyproject.toml"), '[project]\nname="python-project"\nversion="0.1.0"\n');
	return { rust, go, python };
}

test("Package review reads declared npm metadata and local skills without executing code", () => {
	const f = fixture();
	try {
		const project = f.aProject, workspace = path.join(project, "apps", "web"), marker = f.rel("exec-marker");
		const run = `touch '${marker}'`;
		json(path.join(project, "package.json"), { workspaces: ["apps/*"], scripts: { prepare: run } });
		json(path.join(workspace, "package.json"), { dependencies: { next: "^16", "@tanstack/react-router": "^1", "@tanstack/outside": "^1", "@tanstack/local": "^1" } });
		write(path.join(workspace, "next.config.js"), `require('node:fs').writeFileSync(${JSON.stringify(marker)}, 'ran');`);
		const next = path.join(project, "node_modules", "next"), tanstack = path.join(workspace, "node_modules", "@tanstack/react-router");
		json(path.join(next, "package.json"), { name: "next", version: "16.5.1", scripts: { postinstall: run } });
		const nextSkill = skill(path.join(next, ".agents"), "next-routing");
		skill(path.join(next, ".agents"), "already-open");
		skill(f.a, "already-open");
		json(path.join(tanstack, "package.json"), { name: "@tanstack/react-router", version: "1.23.4", main: "code.js", scripts: { install: run },
			repository: { url: "git+https://github.com/TanStack/router.git", directory: "packages/react-router" } });
		write(path.join(tanstack, "code.js"), `require('node:fs').writeFileSync(${JSON.stringify(marker)}, 'ran');`);
		const tanstackSkill = skill(tanstack, "typed-router");
		const local = path.join(workspace, "node_modules", "@tanstack/local");
		json(path.join(local, "package.json"), { name: "@tanstack/local", version: "2.1.0", repository: "https://github.com/untrusted/lookalike" });
		const localSkill = skill(local, "local-router");
		const outside = f.rel("outside");
		json(path.join(outside, "package.json"), { name: "@tanstack/outside", version: "2.1.0" });
		skill(outside, "outside");
		fs.symlinkSync(outside, path.join(workspace, "node_modules", "@tanstack/outside"), "dir");
		expect(Bun.spawnSync(["mkfifo", path.join(workspace, ".kata.toml")]).success).toBe(true);
		const rows = scan(f).notices.filter((row: KitNotice) => row.kind === "stack-skills");
		expect(rows).toEqual([
			expect.objectContaining({ project: workspace, sphere: "a", dependency: "next", packageVersion: "16.5.1", skills: [{ name: "next-routing", path: nextSkill }],
				action: expect.objectContaining({ label: "Review skills", request: expect.objectContaining({
					input: "https://github.com/vercel/next.js.git", sourceHint: { tag: "v16.5.1", prefix: ".agents/skills" },
				}) }) }),
			expect.objectContaining({ project: workspace, sphere: "a", dependency: "@tanstack/react-router", packageVersion: "1.23.4", skills: [{ name: "typed-router", path: tanstackSkill }],
				action: expect.objectContaining({ request: expect.objectContaining({
					input: "https://github.com/TanStack/router.git", sourceHint: { tag: "v1.23.4", prefix: "packages/react-router/skills" },
				}) }) }),
			expect.objectContaining({ dependency: "@tanstack/local", skills: [{ name: "local-router", path: localSkill }] }),
		]);
		expect(rows[2].action.request.input).toBeUndefined();
		expect(fs.existsSync(marker)).toBe(false);
		// A glob that turns the sphere's copy off makes the project lack that skill.
		const config = write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), "skills:\n  ignoredSkills: [already-*]\n");
		expect(scan(f).notices.find((n: KitNotice) => n.kind === "stack-skills" && n.dependency === "next").skills
			.map((row: { name: string }) => row.name).sort()).toEqual(["already-open", "next-routing"]);
		fs.rmSync(config);
		const policy = JSON.parse(fs.readFileSync(f.policy, "utf8"));
		policy.spheres.push({ name: "kata", auto_adds: [{ kind: "marker", value: "kata:fixture" }] });
		json(f.policy, policy);
		const kata = path.join(workspace, ".kata.toml");
		expect(scan(f).notices.filter((n: KitNotice) => n.kind === "stack-skills")).toEqual([]);
		fs.unlinkSync(kata);
		const markerText = '[project]\nname = "fixture"\n';
		write(path.join(outside, ".kata.toml"), markerText);
		fs.symlinkSync(path.join(outside, ".kata.toml"), kata);
		expect(scan(f).notices.filter((n: KitNotice) => n.kind === "stack-skills")).toEqual([]);
		fs.unlinkSync(kata);
		expect(Bun.spawnSync(["mkfifo", path.join(workspace, "kata-pipe")]).success).toBe(true);
		fs.symlinkSync("kata-pipe", kata);
		expect(scan(f).notices.filter((n: KitNotice) => n.kind === "stack-skills")).toEqual([]);
		fs.unlinkSync(kata);
		write(kata, markerText + "#".repeat(128 * 1024));
		expect(scan(f).notices.filter((n: KitNotice) => n.kind === "stack-skills")).toEqual([]);
		write(kata, markerText);
		expect(scan(f).notices.filter((n: KitNotice) => n.kind === "stack-skills")).toEqual(rows);
	} finally { f.close(); }
});

// One test per resolve: each one fetches the source (about 1 s under load, up to 2.5 s seen), and five in one test
// took 5-15 s. A resolve changes nothing that another one reads, so the tests share one remote.
describe("The requested Git tree and explicit manifest evidence select suggested spheres", () => {
	type Resolved = { skills: { name: string }[]; suggestedSpheres: { sphere: string; projects: string[]; stacks: string[] }[] };
	const input = "https://github.com/fixture/stacks.git";
	let f: ReturnType<typeof sourceFixture> | undefined, projects: ReturnType<typeof scopes>;
	const resolve = (request: object) => f!.source<Resolved>("resolve", request);
	beforeAll(() => {
		f = sourceFixture();
		projects = scopes(f);
		const remote = f.remote("stacks"), source = ".agents/skills/example";
		fs.mkdirSync(path.join(remote.cwd, ".agents/skills"), { recursive: true });
		f.git(remote.cwd, "mv", upstreamPath, source);
		write(path.join(remote.cwd, source, "SKILL.md"), "---\nname: example\ndescription: Examples for several languages\nx-simul-stacks: [rust, go, python]\n---\nBody\n");
		write(remote.file("SKILL.md"), "---\nname: unrelated\ndescription: This mentions Python and Rust\n---\nBody\n");
		remote.publish("Add tagged skill and an unrelated skill");
		f.git(remote.cwd, "tag", "v1.2.3");
		f.git(remote.cwd, "push", "-q", "origin", "refs/tags/v1.2.3");
		f.gitConfig(`url.file://${remote.bare}.insteadOf`, input);
		f.gitConfig(`url.file://${remote.bare}.insteadOf`, "https://github.com/vercel/next.js.git");
		json(path.join(f.aProject, "package.json"), { dependencies: { next: "^16" } });
	});
	afterAll(() => f?.close());

	test("(tree)", () => {
		const { rust, go, python } = projects;
		const result = resolve({ input: "https://github.com/fixture/stacks/tree/v1.2.3/.agents/skills" });
		expect(result.skills.map(row => row.name)).toEqual(["example"]);
		expect(result.suggestedSpheres.map(row => ({ ...row, projects: row.projects.sort(), stacks: row.stacks.sort() }))).toEqual([
			{ sphere: "a", projects: [go, rust].sort(), stacks: ["go", "rust"] },
			{ sphere: "b", projects: [python], stacks: ["python"] },
		]);
	});

	test("(tag hint)", () => {
		expect(resolve({ input, sourceHint: { tag: "v1.2.3", prefix: ".agents/skills" } }))
			.toMatchObject({ ref: { kind: "tag", name: "v1.2.3" }, skills: [expect.objectContaining({ name: "example" })] });
	});

	test("(missing tag hint)", () => {
		expect(resolve({ input, sourceHint: { tag: "v9.9.9", prefix: ".agents/skills" } }))
			.toMatchObject({ fellBack: true, ref: { kind: "branch", name: "main" }, skills: [expect.objectContaining({ name: "example" })] });
	});

	test("(unrelated tree)", () => {
		expect(resolve({ input: "https://github.com/fixture/stacks/tree/v1.2.3/skills" }).suggestedSpheres).toEqual([]);
	});

	test("(curated remote)", () => {
		expect(resolve({ input: "https://github.com/vercel/next.js/tree/v1.2.3/skills" }).suggestedSpheres)
			.toEqual([{ sphere: "a", projects: [f!.aProject], stacks: ["nextjs"] }]);
	});
});

/** The next.js source installed in sphere a, and a project in sphere b whose next package ships the same skill. */
function installedNext() {
	const f = sourceFixture();
	try {
		const remote = f.remote("next"),
			input = "https://github.com/vercel/next.js.git", project = f.bProject;
		f.gitConfig(`url.file://${remote.bare}.insteadOf`, input);
		const installed = f.install(input, ["a"]);
		json(path.join(project, "package.json"), { dependencies: { next: "^16" } });
		const pkg = path.join(project, "node_modules/next");
		json(path.join(pkg, "package.json"), { name: "next", version: "16.5.1" });
		skill(path.join(pkg, ".agents"), "fixture-skill");
		const notices = () => scan(f).notices.filter((n: KitNotice) => n.kind === "stack-skills");
		return { f, remote, installed, pkg, notices };
	} catch (error) {
		f.close();
		throw error;
	}
}

// Two tests, each with its own install: as one test they took 6-16 s under load.
test("A matching installed source offers Attach instead of Add, and Undo removes only the new attachment (Attach)", () => {
	const { f, installed, pkg, notices } = installedNext();
	try {
		const offer = notices();
		expect(offer).toEqual([expect.objectContaining({ existingBundle: installed.bundle, existingSource: installed.id })]);
		expect(offer[0].action.request.input).toBeUndefined();
		skill(path.join(pkg, ".agents"), "not-installed");
		const local = notices()[0];
		expect(local.skills.map((row: { name: string }) => row.name).sort()).toEqual(["fixture-skill", "not-installed"]);
		expect(local.existingSource).toBeUndefined();
		expect(local.action.request.input).toBeUndefined();
	} finally { f.close(); }
});

test("A matching installed source offers Attach instead of Add, and Undo removes only the new attachment (Undo)", () => {
	const { f, remote, installed, notices } = installedNext();
	try {
		const repeated = f.run(["source", "attach", "-", "--json"], { id: installed.id, spheres: ["a", "b"] });
		expect(JSON.parse(repeated.stdout).refused).toContain("already uses this source");
		const { draft } = f.source<{ draft: SourceDraft }>("attach", { id: installed.id, spheres: ["b"] });
		expect(f.current(installed.id).spheres).toEqual(["a"]);
		f.apply(draft);
		expect(f.current(installed.id).spheres.sort()).toEqual(["a", "b"]);
		expect(notices()).toEqual([]);
		for (const body of ["First automatic update.", "Second automatic update."]) {
			const commit = remote.markdown(body);
			const { row } = f.check(installed.id);
			expect(row.commit).toBe(commit);
		}
		expect(fs.existsSync(installed.generation)).toBe(false);
		const updated = f.current(installed.id);
		f.undo(draft.id);
		const after = f.current(installed.id);
		expect(after.spheres).toEqual(["a"]);
		expect(after.commit).toBe(updated.commit);
		expect(fs.readFileSync(path.join(updated.generation, upstreamPath, "SKILL.md"), "utf8")).toContain("Second automatic update.");
	} finally { f.close(); }
	// One install, Attach, two automatic updates (each a Git push and a source check) and Undo, each step on the one
	// before. Measured 7-15 s alone at load average 95-145.
}, 120_000);

test("The context estimate counts the attached Git skill instead of its same-named Global skill", () => {
	const f = sourceFixture();
	try {
		skill(f.rel("omp"), "fixture-skill", "tiny");
		const remote = f.remote("winner", "x".repeat(128));
		f.install(remote.url, ["a"]);
		const costs = scan(f).contextCosts;
		expect(costs.find((row: { sphere: string }) => row.sphere === "a")).toMatchObject({ skills: 1, descriptionTokens: 32 });
		expect(costs.find((row: { sphere: string }) => row.sphere === "b")).toMatchObject({ skills: 1, descriptionTokens: 1 });
	} finally { f.close(); }
});

test("Updating a source keeps verified reads from its earlier skill generation", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote("usage"), before = f.install(remote.url);
		skill(f.a, "unread-control");
		const earlier = path.join(before.generation, upstreamPath, "SKILL.md");
		const now = Date.now() + 35 * 86_400_000, timestamp = new Date(now - 60_000).toISOString();
		for (const id of ["read", "other"]) {
			const header = { type: "session", version: 3, id, cwd: f.aProject, timestamp };
			const rows = id === "other" ? [header] : [header,
				{ type: "custom_message", id: "observed", timestamp, customType: "skill-prompt", attribution: "user",
					details: { name: "fixture-skill", path: earlier } }];
			const file = write(f.rel("omp/sessions/cwd", `${id}.jsonl`), rows.map(row => JSON.stringify(row)).join("\n") + "\n");
			fs.utimesSync(file, new Date(timestamp), new Date(timestamp));
		}
		const first = refreshUsage(f, now);
		expect(first.complete).toBe(true);
		expect(first.notices.filter(n => n.kind === "unused-skill").map(n => n.skill)).toEqual(["unread-control"]);
		write(remote.file("SKILL.md"), remote.base.replace("Fixture instructions.", "Updated instructions."));
		const commit = remote.publish("Revise the skill instructions");
		expect(f.check(before.id).row.pending?.commit).toBe(commit);
		f.apply(f.source<{ draft: SourceDraft }>("review", { id: before.id }).draft);
		const after = f.current(before.id);
		expect(after.commit).toBe(commit);
		expect(after.generation).not.toBe(before.generation);
		const refreshed = refreshUsage(f, now + 1_000);
		expect(refreshed).toMatchObject({ complete: true, bytes: 0 });
		expect(refreshed.notices.filter(n => n.kind === "unused-skill").map(n => n.skill)).toEqual(["unread-control"]);
		const cache = f.rel("state/simul/kit-usage"), subdir = fs.readdirSync(cache).find(name => !name.startsWith("."))!;
		const result = JSON.parse(fs.readFileSync(path.join(cache, subdir, "snapshot.json"), "utf8"));
		expect(result.rows).toEqual([{ path: path.join(after.generation, upstreamPath, "SKILL.md"), sphere: "a", reads: 1 }]);
	} finally { f.close(); }
	// One install, then an update (a Git push, a source check, review and apply) between two usage refreshes, each step
	// on the one before. Measured 3.6-12 s alone at load average 95-150.
}, 120_000);

test("A skill read with a selector or by its file path counts as a read", () => {
	const f = fixture();
	try {
		const age = 34 * 86_400_000, now = Date.now() + age, start = new Date(now - 86_400_000).toISOString();
		const selected = skill(f.a, "selected"), byFile = skill(f.a, "by-file"), relative = skill(f.a, "relative"), other = skill(f.a, "unread");
		const read = (id: string, asked: string, type: string, value: string, resolvedPath?: string) => [
			{ type: "message", timestamp: start, message: { role: "assistant", content: [{ type: "toolCall", id, name: "read", arguments: { path: asked } }] } },
			{ type: "message", timestamp: start, message: { role: "toolResult", toolName: "read", toolCallId: id, isError: false, details: { resolvedPath, meta: { source: { type, value } } } } },
		];
		// The result shapes of omp 19.8.14: a file read names its path in `meta.source` alone.
		const rows = [
			...read("url", "skill://selected:raw:1-50", "internal", "skill://selected", selected),
			...read("file", `${byFile}:1-5`, "path", byFile),
			...read("rel", "skills/relative/SKILL.md", "path", relative),
		];
		for (const id of ["first", "second"]) {
			const file = write(f.rel("omp/sessions/cwd", `${id}.jsonl`), [{ type: "session", version: 3, id, cwd: f.aProject, timestamp: start }, ...rows].map(row => JSON.stringify(row)).join("\n") + "\n");
			// The clock of this test runs ahead: an older file is out of the window.
			fs.utimesSync(file, new Date(start), new Date(start));
		}
		const result = refreshUsage(f, now);
		expect(result.complete).toBe(true);
		expect(result.notices.filter(n => n.kind === "unused-skill").map(n => n.path)).toEqual([other]);
	} finally { f.close(); }
});

test("Only verified successful omp skill reads use the cached observation, and append or replacement invalidates it", () => {
	const f = fixture();
	try {
		const age = 34 * 86_400_000, now = Date.now() + age, start = now - 86_400_000;
		const at = (delta: number) => new Date(start + delta).toISOString(), seal = new Date(start + 12_000);
		const newSkill = skill(f.a, "failed-read"), used = skill(f.a, "called"), shared = skill(f.rel("omp"), "shared");
		const otherClient = skill(f.a, "other-client");
		// Spheres' own skill is never "not read": the rare task that needs it may come after a month.
		skill(f.rel("spheres-bundle"), "spheres-kit");
		const header = (id: string, cwd: string) => ({ type: "session", version: 3, id, cwd, timestamp: at(0) });
		const request = (id: string, name: string) => ({ type: "message", timestamp: at(1), message: { role: "assistant", content: [{ type: "toolCall", id, name: "read", arguments: { path: `skill://${name}` } }] } });
		const response = (id: string, name: string, file: string, isError = false) => ({ type: "message", timestamp: at(2), message: { role: "toolResult", toolName: "read", toolCallId: id, isError,
			details: { resolvedPath: file, meta: { source: { type: "internal", value: `skill://${name}` } } }, content: [{ type: "text", text: "Private fixture message" }] } });
		const prompt = (id: string, name: string, file: string) => ({ type: "custom_message", id, timestamp: at(3), customType: "skill-prompt", attribution: "user", details: { name, path: file } });
		const log = (name: string, ...rows: object[]) => {
			const file = write(f.rel("omp/sessions/cwd", name), rows.map(row => JSON.stringify(row)).join("\n") + "\n");
			fs.utimesSync(file, seal, seal);
			return file;
		};
		const first = log("one.jsonl", { type: "title", title: "Private fixture message" }, header("first", f.aProject), request("ok", "called"), response("ok", "called", used),
			request("again", "called"), response("again", "called", used), request("bad", "failed-read"), response("bad", "failed-read", newSkill, true));
		log("two.jsonl", header("second", f.aProject), response("not-requested", "failed-read", newSkill));
		log("three.jsonl", header("third", f.bProject), prompt("prompt", "shared", shared));
		log("other-client.jsonl", { type: "session_meta", cwd: f.aProject }, prompt("not-omp", "other-client", otherClient));
		log("two/unrelated/artifact.jsonl", header("artifact", f.aProject), prompt("not-a-child", "other-client", otherClient));
		expect(scan(f).notices.some((n: KitNotice) => n.kind === "unused-skill")).toBe(false);
		const state = f.rel("state/simul/kit-usage");
		expect(fs.existsSync(state)).toBe(false);
		const refresh = (at: number, budget?: number) => refreshUsage(f, at, budget);
		const initial = refresh(now);
		expect(initial.complete).toBe(true);
		const unused = (result: { notices: KitNotice[] }) => result.notices.filter(n => n.kind === "unused-skill");
		expect(unused(initial).map(n => n.skill).sort()).toEqual(["failed-read", "other-client", "shared"]);
		expect(unused(initial)[0].action).toMatchObject({ verb: "turn-off", request: { op: "deny", spheres: ["a"] } });
		const subdir = path.join(state, fs.readdirSync(state).find(name => !name.startsWith("."))!);
		const cached = () => JSON.parse(fs.readFileSync(path.join(subdir, "snapshot.json"), "utf8"));
		expect(cached().rows).toEqual(expect.arrayContaining([{ path: used, sphere: "a", reads: 2 }, { path: shared, sphere: "b", reads: 1 }]));
		expect(fs.readFileSync(path.join(subdir, "cursors.json"), "utf8")).not.toContain("Private fixture message");
		expect(refresh(now + 7 * 3_600_000).bytes).toBe(0);
		const added = JSON.stringify(prompt("added", "failed-read", newSkill)) + "\n";
		fs.appendFileSync(first, added);
		fs.utimesSync(first, new Date(+seal + 1), new Date(+seal + 1));
		const appended = refresh(now + 14 * 3_600_000);
		expect(appended.bytes).toBe(Buffer.byteLength(added));
		expect(unused(appended).map(n => n.skill)).not.toContain("failed-read");
		log("one.jsonl", header("replacement", f.aProject));
		const replaced = refresh(now + 21 * 3_600_000);
		expect(unused(replaced).map(n => n.skill).sort()).toEqual(["called", "failed-read", "other-client", "shared"]);
		const policy = JSON.parse(fs.readFileSync(f.policy, "utf8")), kata = path.join(f.aProject, ".kata.toml");
		policy.spheres.push({ name: "kata", auto_adds: [{ kind: "marker", value: "kata:fixture" }] });
		json(f.policy, policy);
		expect(Bun.spawnSync(["mkfifo", kata]).success).toBe(true);
		const unknownScope = refresh(now + 22 * 3_600_000);
		expect(unknownScope.complete).toBe(false);
		expect(unused(unknownScope)).toEqual([]);
		// One file failed, not a limit: the next call scans again.
		expect(refresh(now + 22 * 3_600_000 + 300_000)).toMatchObject({ complete: false });
		fs.unlinkSync(kata);
		// The same-stem directories hold transcripts; unrelated artifact trees do not.
		let folder = "two";
		for (let index = 0; index < 5; index++) {
			log(`${folder}/child.jsonl`, header(`child-${index}`, f.aProject), prompt(`deep-${index}`, "shared", shared));
			folder += "/child";
		}
		const deep = refresh(now + 28 * 3_600_000);
		expect(deep.complete).toBe(false);
		expect(unused(deep)).toEqual([]);
		expect(cached().rows).toContainEqual({ path: shared, sphere: "a", reads: 4 });
		fs.rmSync(f.rel("omp/sessions/cwd/two"), { recursive: true });
		const huge = "q".repeat(24_000), calls = Array.from({ length: 64 }, (_, i) => request(`waiting-${i}`, huge));
		const pending = log("pending.jsonl", header("pending", f.aProject), ...calls);
		const limited = refresh(now + 35 * 3_600_000, 4096);
		const cursorPath = path.join(subdir, "cursors.json");
		const cursorText = fs.readFileSync(cursorPath, "utf8");
		expect(limited.complete).toBe(false);
		expect(Buffer.byteLength(cursorText)).toBeLessThanOrEqual(4096);
		expect(cursorText).not.toContain(huge);
		const cursor = JSON.parse(cursorText).cursors[pending];
		expect(cursor.offset).toBe(fs.statSync(pending).size);
		expect(cursor.compacted).toBe(true);
		expect(unused(limited)).toEqual([]);
		// A limit stopped that scan: the next one waits an hour.
		expect(refresh(now + 35 * 3_600_000 + 300_000, 4096)).toMatchObject({ unchanged: true });
		expect(refresh(now + 42 * 3_600_000, 4096).bytes).toBe(0);
	} finally { f.close(); }
});

test("A session folder with a long history is walked whole", () => {
	const f = fixture();
	try {
		const now = Date.now() + 34 * 86_400_000, start = new Date(now - 86_400_000);
		skill(f.a, "unread");
		for (const id of ["first", "second"]) {
			const header = { type: "session", version: 3, id, cwd: f.aProject, timestamp: start.toISOString() };
			fs.utimesSync(write(f.rel("omp/sessions/cwd", `${id}.jsonl`), JSON.stringify(header) + "\n"), start, start);
		}
		// Old transcripts outnumber any round entry cap after some months.
		const old = f.rel("omp/sessions/old");
		fs.mkdirSync(old, { recursive: true });
		for (let index = 0; index < 60_001; index++) fs.closeSync(fs.openSync(`${old}/${index}.jsonl`, "w"));
		const whole = refreshUsage(f, now);
		expect(whole.complete).toBe(true);
		expect(whole.notices.filter(n => n.kind === "unused-skill").map(n => n.skill)).toEqual(["unread"]);
	} finally { f.close(); }
}, 120_000);
