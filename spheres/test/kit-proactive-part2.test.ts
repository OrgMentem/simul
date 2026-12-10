import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, skill, write } from "./kit-engine-fixture";
import { kitSourceCli, sourceFixture, upstreamPath } from "./kit-source-fixture";
import type { KitNotice } from "../src/kit/types";

function scan(f: { aProject: string; env: Record<string, string | undefined> }, ...args: string[]) {
	const reply = Bun.spawnSync([process.execPath, kitSourceCli, "scan", ...args, "--json"], { cwd: f.aProject, env: f.env, stdout: "pipe", stderr: "pipe" });
	if (!reply.success) throw new Error(reply.stderr.toString());
	return JSON.parse(reply.stdout.toString());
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
		const rows = scan(f).notices.filter((row: KitNotice) => row.kind === "stack-skills");
		expect(rows).toEqual([
			expect.objectContaining({ project: workspace, sphere: "a", dependency: "next", packageVersion: "16.5.1", skills: [{ name: "next-routing", path: nextSkill }],
				action: expect.objectContaining({ label: "Review skills", request: expect.objectContaining({ input: "https://github.com/vercel/next.js/tree/v16.5.1/.agents/skills" }) }) }),
			expect.objectContaining({ project: workspace, sphere: "a", dependency: "@tanstack/react-router", packageVersion: "1.23.4", skills: [{ name: "typed-router", path: tanstackSkill }],
				action: expect.objectContaining({ request: expect.objectContaining({ input: "https://github.com/TanStack/router/tree/v1.23.4/packages/react-router/skills" }) }) }),
			expect.objectContaining({ dependency: "@tanstack/local", skills: [{ name: "local-router", path: localSkill }] }),
		]);
		expect(rows[2].action.request.input).toBeUndefined();
		expect(fs.existsSync(marker)).toBe(false);
	} finally { f.close(); }
});

test("The requested Git tree and explicit manifest evidence select suggested spheres", () => {
	const f = sourceFixture();
	try {
		const { rust, go, python } = scopes(f);
		const remote = f.remote("stacks"), source = ".agents/skills/example";
		fs.mkdirSync(path.join(remote.cwd, ".agents/skills"), { recursive: true });
		f.git(remote.cwd, "mv", upstreamPath, source);
		write(path.join(remote.cwd, source, "SKILL.md"), "---\nname: example\ndescription: Examples for several languages\nx-simul-stacks: [rust, go, python]\n---\nBody\n");
		write(remote.file("SKILL.md"), "---\nname: unrelated\ndescription: This mentions Python and Rust\n---\nBody\n");
		remote.publish("Add tagged skill and an unrelated skill");
		f.git(remote.cwd, "tag", "v1.2.3");
		f.git(remote.cwd, "push", "-q", "origin", "refs/tags/v1.2.3");
		f.gitConfig(`url.file://${remote.bare}.insteadOf`, "https://github.com/fixture/stacks.git");
		const result = f.source<{ skills: { name: string }[]; suggestedSpheres: { sphere: string; projects: string[]; stacks: string[] }[] }>("resolve", { input: "https://github.com/fixture/stacks/tree/v1.2.3/.agents/skills" });
		expect(result.skills.map(row => row.name)).toEqual(["example"]);
		expect(result.suggestedSpheres.map(row => ({ ...row, projects: row.projects.sort(), stacks: row.stacks.sort() }))).toEqual([
			{ sphere: "a", projects: [go, rust].sort(), stacks: ["go", "rust"] },
			{ sphere: "b", projects: [python], stacks: ["python"] },
		]);
		const unrelated = f.source<{ suggestedSpheres: unknown[] }>("resolve", { input: "https://github.com/fixture/stacks/tree/v1.2.3/skills" });
		expect(unrelated.suggestedSpheres).toEqual([]);
		json(path.join(f.aProject, "package.json"), { dependencies: { next: "^16" } });
		f.gitConfig(`url.file://${remote.bare}.insteadOf`, "https://github.com/vercel/next.js.git");
		const curated = f.source<{ suggestedSpheres: unknown[] }>("resolve", { input: "https://github.com/vercel/next.js/tree/v1.2.3/skills" });
		expect(curated.suggestedSpheres).toEqual([{ sphere: "a", projects: [f.aProject], stacks: ["nextjs"] }]);
	} finally { f.close(); }
});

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

test("Only verified successful omp skill reads use the cached observation, and append or replacement invalidates it", () => {
	const f = fixture();
	try {
		const age = 34 * 86_400_000, now = Date.now() + age, start = now - 86_400_000;
		const at = (delta: number) => new Date(start + delta).toISOString(), seal = new Date(start + 12_000);
		const newSkill = skill(f.a, "failed-read"), used = skill(f.a, "called"), shared = skill(f.rel("omp"), "shared");
		const otherClient = skill(f.a, "other-client");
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
		expect(scan(f).notices.some((n: KitNotice) => n.kind === "unused-skill")).toBe(false);
		const state = f.rel("state/simul/kit-usage");
		expect(fs.existsSync(state)).toBe(false);
		const code = `import {scanKit} from ${JSON.stringify(path.resolve(import.meta.dir, "../src/kit/scan.ts"))}; import {refreshSkillUsage,skillUsageNotices} from ${JSON.stringify(path.resolve(import.meta.dir, "../src/kit/skill-usage.ts"))}; const at=Number(process.argv[1]), scan=scanKit({chezmoi:false}); const out=refreshSkillUsage(scan,at); skillUsageNotices(scan,at); console.log(JSON.stringify({...out,notices:scan.notices}));`;
		const refresh = (at: number) => {
			const proc = Bun.spawnSync([process.execPath, "-e", code, "--", String(at)], { env: f.env, stdout: "pipe", stderr: "pipe" });
			if (!proc.success) throw new Error(proc.stderr.toString());
			return JSON.parse(proc.stdout.toString());
		};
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
	} finally { f.close(); }
}, 15_000);
