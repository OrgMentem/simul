import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalSpheresFile } from "../src/anchors.ts";
import { isolatedCommand } from "../src/kit/discovery-isolation.ts";
import { kitPlan } from "../src/kit/scan.ts";
import type { KitBundle, KitCell } from "../src/kit/types.ts";
import { projectBundleAccess } from "../src/source-generation.ts";
import { spheresFileFrom } from "../src/spheres-file.ts";
import { whyReport, whyText } from "../src/why.ts";
import { fixture, json, skill, write, type Fixture } from "./kit-engine-fixture.ts";
import { HANG_MS } from "./scratch.ts";

const bin = path.resolve(import.meta.dir, "../../bin/simul");
const omp = Bun.which("omp");

function startup(f: Fixture, policy: object, folder: string, override?: string) {
	const file = canonicalSpheresFile(spheresFileFrom(policy, f.root));
	if (!file.present) throw new Error(file.reason);
	const plan = kitPlan(file, f.root, folder, {
		projectBundleAllowed: projectBundleAccess(f.root, () => f.env.PI_CODING_AGENT_DIR),
		read: id => id === "tui.maxFps" ? { kind: "other", value: 30 } : { kind: "array", value: [] },
		refuse: () => null,
	}, [], undefined, undefined, false, override);
	return { file, plan, writes: Object.fromEntries(plan.writes.map(w => [w.id, w.value])) };
}

function cli(f: Fixture, args: string[], installed = false) {
	const { HOME, XDG_CONFIG_HOME, XDG_STATE_HOME, XDG_DATA_HOME, XDG_CACHE_HOME, PI_CODING_AGENT_DIR, SIMUL_SPHERES_BUNDLE } = f.env;
	const run = Bun.spawnSync([process.execPath, bin, ...args], { env: {
		HOME, XDG_CONFIG_HOME, XDG_STATE_HOME, XDG_DATA_HOME, XDG_CACHE_HOME, PI_CODING_AGENT_DIR, SIMUL_SPHERES_BUNDLE,
		PATH: installed ? `${path.dirname(omp!)}:/usr/bin:/bin` : "/usr/bin:/bin", PI_NATIVES_DIR: process.env.PI_NATIVES_DIR,
	} });
	if (!run.success) throw new Error(run.stderr.toString());
	return args.includes("--json") ? JSON.parse(run.stdout.toString()) : run.stdout.toString();
}

test("project aliases unite bundle paths in file order and warnings name the original entries without losing denies", () => {
	const f = fixture();
	try {
		fs.symlinkSync(f.aProject, f.rel("alias"));
		skill(f.a, "first"); skill(f.b, "second");
		const policy = { version: 2, spheres: [], lists: { Off: { items: ["skill:first", "mcp:review"] } }, projects: {
			"~/ap": { bundles: ["~/b/./", "~/b", "relative"] },
			[`${f.aProject}/`]: { deny: ["Off"] },
			"~/alias": { bundles: ["~/b", "~/x/../a", "~/missing"] },
			"~/bp": { bundles: "~/a" },
		} };
		const { file, plan, writes } = startup(f, policy, f.aProject);
		expect(file.projects[f.aProject]).toEqual({ deny: ["Off"], bundles: [f.b, f.a, f.rel("missing")] });
		expect(file.projects[f.bProject]).toEqual({ deny: [] });
		expect(plan.problems).toEqual([
			{ code: "invalid_bundle", at: "/projects/~0~1ap/bundles/2" },
			{ code: "invalid_bundle", at: "/projects/~0~1bp/bundles" },
			{ code: "bundle_not_folder", at: "/projects/~0~1alias/bundles/2" },
		]);
		expect(plan.policyState).toEqual({ state: "applied" });
		expect(writes.extensions).toEqual([f.b, f.a]);
		expect(writes["skills.customDirectories"]).toEqual(expect.arrayContaining([f.rel("b/skills"), f.rel("a/skills")]));
		expect(writes.disabledExtensions).toEqual(["skill:first", "mcp:review"]);
		const report = whyReport({ status: "applied", policyState: plan.policyState, start: f.aProject, home: f.root, plan,
			attach: plan.writes, tree: null, model: null, children: [], pool: [], listLoading: false, models: false });
		expect(report.start.spheres).toEqual([]);
		expect(whyText(report, f.root)).toContain("bundle ~/b (project ~/ap)");
	} finally { f.close(); }
});

test("a symlink between two spellings of a project keeps its place at startup and in which", () => {
	const f = fixture();
	try {
		fs.symlinkSync(f.aProject, f.rel("alias"));
		fs.mkdirSync(f.rel("c"));
		const policy = { version: 2, spheres: [], lists: { A: { items: [] }, B: { items: [] }, C: { items: [] } }, projects: {
			"~/ap": { bundles: ["~/a"], deny: ["A"] },
			"~/alias": { bundles: ["~/b"], deny: ["B"] },
			"~/ap/.": { bundles: ["~/c", "~/b"], deny: ["C", "B"] },
		} };
		const bundles = [f.a, f.b, f.rel("c")], deny = ["A", "B", "C"];
		const { plan } = startup(f, policy, f.aProject);
		expect(plan.bundles).toEqual(bundles);
		expect(plan.deny).toEqual(deny);
		json(f.policy, policy);
		expect(cli(f, ["which", f.aProject, "--json"])).toMatchObject({ project_bundles: bundles, project_deny: deny });
	} finally { f.close(); }
}, HANG_MS);

test("a worktree inherits a project through a link in the primary checkout, including below a missing folder", () => {
	const f = fixture();
	try {
		const policy = { version: 2, spheres: [], projects: { "~/ap/src": { bundles: ["~/a"], deny: ["Off"] } }, lists: { Off: { items: ["mcp:test"] } } };
		json(f.policy, policy);
		const gitdir = f.rel("ap/.git/worktrees/branch"), project = f.rel("ap/real");
		fs.mkdirSync(project);
		fs.symlinkSync("real", f.rel("ap/src"));
		fs.mkdirSync(f.rel("branch/src"), { recursive: true });
		write(f.rel("branch/.git"), `gitdir: ${gitdir}\n`);
		write(path.join(gitdir, "commondir"), "../..\n");
		for (const folder of ["ap/src", "branch/src", "branch/src/missing/deep"]) {
			expect(startup(f, policy, f.rel(folder)).plan.sources.bundles).toEqual([{ path: f.a, project }]);
			expect(cli(f, ["which", f.rel(folder), "--json"])).toMatchObject({ project_bundles: [f.a], project_deny: ["Off"] });
		}
		fs.rmSync(gitdir, { recursive: true });
		const { plan, writes } = startup(f, policy, f.rel("branch/src/missing/deep"));
		expect(plan.bundles).toEqual([]);
		expect(writes.disabledExtensions).toEqual(["mcp:test"]);
	} finally { f.close(); }
}, HANG_MS);

test("a verified worktree inherits the project bundle, but a stale gitdir keeps only the deny", () => {
	const f = fixture();
	try {
		const policy = { version: 2, spheres: [], projects: { "~/ap": { bundles: ["~/a"], deny: ["Off"] } }, lists: { Off: { items: ["mcp:test"] } } };
		const gitdir = f.rel("ap/.git/worktrees/branch"), folder = f.rel("branch/src");
		fs.mkdirSync(folder, { recursive: true });
		write(f.rel("branch/.git"), `gitdir: ${gitdir}\n`);
		write(path.join(gitdir, "commondir"), "../..\n");
		expect(startup(f, policy, folder).plan.sources.bundles).toEqual([{ path: f.a, project: f.aProject }]);
		expect(startup(f, policy, f.rel("app")).plan.bundles).toEqual([]);
		fs.rmSync(gitdir, { recursive: true });
		const { plan, writes } = startup(f, policy, folder);
		expect(plan.bundles).toEqual([]);
		expect(writes.disabledExtensions).toEqual(["mcp:test"]);
	} finally { f.close(); }
});

test("sphere order wins over duplicate project paths and a project grants no settings or allowances", () => {
	const f = fixture();
	try {
		const project = f.rel("ap/one"), extra = f.rel("extra");
		fs.mkdirSync(project); fs.mkdirSync(extra); fs.symlinkSync(f.a, f.rel("alias"));
		const policy = { version: 2, spheres: [{ ...f.spheres[0], also_use: ["b"], deny: ["Off"] }, f.spheres[1]],
			projects: { "~/ap/one": { bundles: ["~/extra", "~/alias", "~/b"], allow: ["Restricted"], settings: { "tui.maxFps": 60 } } },
			lists: { Off: { items: ["mcp:one"] }, Restricted: { restricted: true, items: ["mcp:two"] } } };
		const { plan, writes } = startup(f, policy, project);
		expect(plan.sources.bundles).toEqual([{ path: f.a, sphere: "a" }, { path: f.b, sphere: "b" }, { path: extra, project }]);
		expect(plan.spheres).toEqual(["a"]);
		expect(writes.disabledExtensions).toEqual(["mcp:one", "mcp:two"]);
		expect(writes["tui.maxFps"]).toBeUndefined();
		expect(startup(f, policy, f.rel("ap/two")).plan.bundles).toEqual([f.a, f.b]);
		for (const other of [startup(f, { ...policy, placements: { [project]: null } }, project), startup(f, policy, project, "none")]) {
			expect(other.plan.spheres).toEqual([]);
			expect(other.plan.bundles).toEqual([extra, f.a, f.b]);
			expect(other.plan.deny).toEqual(["Off"]);
		}
	} finally { f.close(); }
});

test("a broad project entry cannot widen attachment scope and a managed source cannot supply a project bundle", () => {
	const f = fixture();
	try {
		json(f.rel("a/kit-source.json"), { kind: "kit-source", version: 1, removed: true });
		const policy = { version: 2, spheres: [{ name: "team", projects_folder: f.aProject }], projects: {
			"~/ap": { bundles: ["~/b"] }, "~/ap/one": { bundles: ["~/a", f.env.PI_CODING_AGENT_DIR, "~/ap"] },
		} };
		const { plan } = startup(f, policy, f.rel("ap/one"));
		expect(plan.bundles).toEqual([]);
		expect(plan.problems.map(p => p.at)).toEqual(["/projects/~0~1ap/bundles/0", "/projects/~0~1ap~1one/bundles/0",
			"/projects/~0~1ap~1one/bundles/1", "/projects/~0~1ap~1one/bundles/2"]);
	} finally { f.close(); }
});

test("scan, reach and refresh keep project-only roots and notice a changed alias and project settings", () => {
	const f = fixture();
	try {
		const alias = f.rel("alias");
		fs.symlinkSync(f.aProject, alias);
		fs.symlinkSync(f.a, f.rel("linked"));
		const skillPath = skill(f.a, "one");
		json(f.rel("a/mcp.json"), { mcpServers: { sample: { command: "/usr/bin/false" } } });
		json(f.policy, { version: 2, spheres: [], projects: { "~/alias": { bundles: ["~/a", "~/linked", "~/missing"] } } });
		const scan = (...flags: string[]) => cli(f, ["kit", "scan", ...flags, "--json"]);
		const first = scan("--reach");
		for (const view of [scan(), first]) {
			const bundles = view.bundles.filter((b: KitBundle) => b.kind === "sphere");
			expect(bundles).toHaveLength(2);
			expect(bundles[0]).toMatchObject({ path: f.a, spheres: [], projects: [f.aProject], plainDirectory: true });
			expect(bundles[1]).toMatchObject({ path: f.rel("missing"), projects: [f.aProject], plainDirectory: false });
			expect(view.items.filter((row: KitCell) => row.bundle === f.a).map((row: KitCell) => row.name).sort()).toEqual(["one", "sample"]);
		}
		expect(first.columns).toEqual([]);
		expect(scan("--refresh", first.fingerprint).unchanged).toBe(true);
		fs.unlinkSync(alias); fs.symlinkSync(f.bProject, alias);
		const next = scan("--refresh", first.fingerprint);
		expect(next.bundles.find((b: KitBundle) => b.path === f.a).projects).toEqual([f.bProject]);
		json(f.rel("bp/.omp/settings.json"), { disabledExtensions: ["mcp:sample"] });
		expect(scan("--refresh", next.fingerprint).unchanged).toBeUndefined();
		const report = cli(f, ["kit", "discover", "--project", f.bProject, "--json"]);
		expect(report).toMatchObject({ sphere: null, spheres: [], bundles: [f.a], status: "unchecked" });
		expect(report.cells.find((cell: KitCell) => cell.path === skillPath).state).toBe("unknown");
		expect(cli(f, ["explain", f.bProject])).toContain(`project   ${f.bProject}: bundles ${f.a}`);
		const checkout = f.rel("checkouts/topic/src");
		fs.mkdirSync(checkout, { recursive: true });
		json(f.rel("state/ovnfs/state.json"), { bases: [{ id: "base", dir: f.bProject }], checkouts: [{ name: "topic", base: "base" }] });
		expect(cli(f, ["which", checkout, "--json"]).project_bundles).toContain(f.a);
		const explanation = cli(f, ["explain", checkout]);
		expect(explanation).toContain(`anchor 2  ${f.rel("bp/src")}`);
		expect(explanation).not.toContain("no second anchor");
		// A linked source adds its primary checkout after the source itself.
		const gitdir = f.rel("ap/.git/worktrees/topic");
		write(f.rel("bp/.git"), `gitdir: ${gitdir}\n`);
		write(path.join(gitdir, "commondir"), "../..\n");
		const linked = cli(f, ["explain", checkout]);
		expect(linked).toContain(`anchor 2  ${f.rel("bp/src")}`);
		expect(linked).toContain(`anchor 3  ${f.rel("ap/src")}`);
	} finally { f.close(); }
}, HANG_MS);

test.if(Boolean(omp && isolatedCommand([process.execPath])))("omp discovery in Other loads a project skill and MCP server while enforcing the project deny", () => {
	const f = fixture();
	try {
		skill(f.a, "project-only");
		json(f.rel("a/mcp.json"), { mcpServers: { visible: { command: "/usr/bin/false" }, closed: { command: "/usr/bin/false" } } });
		json(f.policy, { version: 2, spheres: [], projects: { "~/ap": { bundles: ["~/a"], deny: ["Off"] } }, lists: { Off: { items: ["mcp:closed"] } } });
		const report = cli(f, ["kit", "discover", "--project", f.aProject, "--json"], true);
		expect(report).toMatchObject({ status: "checked", spheres: [], bundles: [f.a] });
		const cell = (name: string) => report.cells.find((row: KitCell) => row.name === name);
		expect(cell("project-only")).toMatchObject({ kind: "skill", state: "open" });
		expect(cell("visible")).toMatchObject({ kind: "mcp", state: "open" });
		expect(cell("closed")).toMatchObject({ kind: "mcp", state: "closed", list: "Off" });
	} finally { f.close(); }
}, HANG_MS);
