import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { kitSourceCli, sourceFixture } from "./kit-source-fixture";
import type { KitNotice } from "../src/kit/types";

function run(f: ReturnType<typeof fixture>, args: string[], crash?: string) {
	const p = Bun.spawnSync([process.execPath, kitSourceCli, ...args, "--json"], {
		cwd: f.aProject, env: { ...f.env, TMPDIR: f.root, SIMUL_SPHERES: undefined, SIMUL_KIT_TEST_CRASH: crash }, stdout: "pipe", stderr: "pipe",
	});
	return { status: p.exitCode, signal: p.signalCode, stdout: p.stdout.toString(), stderr: p.stderr.toString() };
}

function movedSkill(f: ReturnType<typeof fixture>, name: string, projects: string[]) {
	return write(f.rel("omp/managed-skills", name, "SKILL.md"),
		`---\nname: ${name}\ndescription: Learned skill\nx-omp-provenance:\n  projects: ${JSON.stringify(projects)}\n---\nPrivate instructions\n`);
}

test("Kit shows bounded detector and provenance evidence without exporting credentials or skill bodies", () => {
	const f = fixture();
	try {
		const secret = "ghp_" + "Z2y3x4w5v6u7t8s9r0q1p2o3n4m5";
		const rule = write(f.rel("a/rules/key.md"), `---\ndescription: ${secret}\n---\npassword: \${RULE_PASSWORD}\n`);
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
			expect(p.stdout + p.stderr).not.toContain(secret);
			expect(p.stdout).not.toContain("Private instructions");
			const { notices } = JSON.parse(p.stdout) as { notices: KitNotice[] };
			expect(notices.filter(n => n.kind === "broken-skill").map(n => [path.basename(path.dirname(n.path!)), n.category]).sort()).toEqual([
				["blank", "blank-description"], ["invalid", "front-matter"], ["missing", "front-matter"],
			]);
			expect(notices.filter(n => n.kind === "rule-secret")).toEqual([
				expect.objectContaining({ path: rule, line: 2, category: "credential-token", action: expect.objectContaining({ verb: "review-rule" }) }),
			]);
			expect(notices.filter(n => n.kind === "learned-skill")).toEqual([
				expect.objectContaining({ path: learned, sphere: "a", message: "Learned in projects in a" }),
			]);
			expect(notices.some(n => n.kind?.includes("mcp"))).toBe(false);
		}
		f.refuse(["fields", "-"], /Review this rule in an editor/, { path: rule, kind: "rule", name: "key" });
		expect(fs.existsSync(marker)).toBe(false);
		for (const dir of [f.rel("state"), f.rel("cache"), f.rel("data"), f.rel("omp")]) {
			if (!fs.existsSync(dir)) continue;
			for (const entry of fs.readdirSync(dir, { recursive: true, withFileTypes: true })) if (entry.isFile())
				expect(fs.readFileSync(path.join(entry.parentPath, entry.name)).includes(secret)).toBe(false);
		}
	} finally { f.close(); }
});

test("Context cost counts reachable skills and excludes hidden descriptions; only the outlier warns", () => {
	const f = fixture();
	try {
		skill(f.a, "large", "abcdefghijklmnopqrstuvwx1234567");
		skill(f.b, "small", "tiny");
		write(f.rel("b/skills/manual/SKILL.md"), "---\nname: manual\ndescription: 1234 times a thousand\ndisableModelInvocation: true\n---\n");
		const p = run(f, ["scan"]);
		expect(p.status).toBe(0);
		const rows = JSON.parse(p.stdout);
		expect(rows.contextCosts).toEqual([{ sphere: "a", skills: 1, descriptionTokens: 8 }, { sphere: "b", skills: 2, descriptionTokens: 1 }]);
		expect(rows.notices.filter((n: KitNotice) => n.kind === "high-context-cost")).toEqual([
			expect.objectContaining({ sphere: "a", bundle: f.a, medianDescriptionTokens: 1, descriptionTokens: 8 }),
		]);
	} finally { f.close(); }
});

test("Waiting updates follow the actual launch attachments, and the check changes no candidate", () => {
	const f = sourceFixture();
	try {
		const a = f.remote("alpha"), b = f.remote("beta");
		const first = f.install(a.url, ["a"]), second = f.install(b.url, ["b"]);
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
		expect(f.current(first.id).pending).toEqual(firstUpdate);
		expect(f.current(second.id).pending).toEqual(secondUpdate);
	} finally { f.close(); }
}, 15_000);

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

for (const undo of [false, true]) test(`Learned ${undo ? "Undo" : "move"} can finish after a crash at each journal step`, () => {
	for (const boundary of ["intent", "effect", "receipt"]) for (let index = 0;; index++) {
		const { f, destination, source, target } = moveFixture();
		try {
			f.grant(destination);
			const before = read(source);
			const draft = f.plan({ op: "file-in", name: "learned", learnedSphere: "a" });
			if (undo) f.ok(["apply", draft.id, draft.effect, "--yes"]);
			const command = undo ? ["undo", draft.id, "--yes"] : ["apply", draft.id, draft.effect, "--yes"];
			const crash = f.cli(command, undefined, `${boundary}:${index}`);
			if (!crash.crash) {
				expect(crash.status).toBe(0);
				expect(crash.reply!.steps.length).toBe(index);
				break;
			}
			expect(crash.crash).toBe("SIGKILL");
			const id = undo ? f.ok(["recover", draft.id]).undo! : draft.id;
			expect(f.ok(["recover", id, "finish", "--yes"]).phase).toBe("done");
			expect(read(undo ? source : target)).toBe(before);
			expect(fs.existsSync(undo ? target : source)).toBe(false);
		} finally { f.close(); }
	}
}, 15_000);
