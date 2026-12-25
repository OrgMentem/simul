import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { readActivePolicy } from "../src/kit/deny-policy.ts";
import { rpcSession } from "../src/rpc.ts";
import { fixture, json, read, skill, write } from "./kit-engine-fixture.ts";
import { HANG_MS } from "./scratch.ts";

type Fixture = ReturnType<typeof fixture>;
const extension = path.resolve(import.meta.dir, "../extension/simul-spheres.ts");
const omp = Bun.which("omp");
const previous = process.env.SIMUL_KIT_PREVIOUS_EXTENSION;
const bin = path.resolve(import.meta.dir, "../../bin/simul");
const rule = (dir: string, name: string) => write(path.join(dir, "rules", `${name}.md`), `---\nname: not-the-stem\nalwaysApply: true\n---\n${name} at ${dir}\n`);
function link(agent: string, source = extension) {
	const dir = path.join(agent, "extensions");
	fs.mkdirSync(dir, { recursive: true });
	const file = path.join(dir, "simul-spheres.ts");
	fs.symlinkSync(source, file);
	return file;
}
function readPolicy(f: Fixture) { return JSON.parse(read(f.policy)); }
function scan(f: Fixture) { return readActivePolicy(f.policy, f.root, () => f.env.PI_CODING_AGENT_DIR, true); }

function setup(f: Fixture) {
	const a = rule(f.a, "same"), b = rule(f.b, "same");
	const extra = rule(f.a, "untouched");
	const installed = link(f.env.PI_CODING_AGENT_DIR);
	return { a, b, extra, installed };
}

function newList(a: string) { return { op: "new-list", path: a, list: "One", spheres: ["a"] }; }

test("a cell denies by stem; other-list and lift report the remaining deny", () => {
	const f = fixture();
	try {
		const { a, b } = setup(f);
		const raw = readPolicy(f);
		raw.spheres[0].also_use = ["b"];
		raw.lists.Shared = { items: [] };
		raw.spheres[0].deny = ["Shared"];
		raw.spheres[1].deny = ["Shared"];
		json(f.policy, raw);
		const p = f.plan({ op: "deny", path: a, spheres: ["a"] });
		expect(p).toMatchObject({ reach: { list: "Off in a", item: "rule:same", copies: [a, b],
			spheres: [{ sphere: "a", before: { open: true }, after: { open: false, list: "Off in a" } }] } });
		// The name matches a second file: Kit cannot apply this tap without a draft.
		expect(p.surprises).toContain("List Off in a matches rule:same in 2 files");
		expect(p.after.projects).toEqual(expect.arrayContaining([expect.objectContaining({ path: f.aProject,
			cells: expect.arrayContaining([a, b].map(file => expect.objectContaining({ path: file, open: false, list: "Off in a" }))) })]));
		f.apply(p);
		expect(readPolicy(f).lists["Off in a"].items).toEqual([]);
		expect(readPolicy(f).editors.simul.rule_items).toEqual({ "Off in a": ["rule:same"] });
		const other = f.plan({ op: "other-list", path: a, list: "Shared" });
		expect(other).toMatchObject({ reach: { spheres: [{ sphere: "a", after: { open: false } }, { sphere: "b", after: { open: false } }] } });
		f.apply(other);
		const lift = f.plan({ op: "lift", path: a, spheres: ["a"] });
		expect(lift.warnings).toContain("a: another list still denies rule:same (Shared)");
		expect(lift.surprises).toContain("a: another list still denies rule:same (Shared)");
		f.apply(lift);
		const concurrent = readPolicy(f);
		concurrent.spheres[0].settings = { untouched: 1 };
		concurrent.lists.Unrelated = { items: ["rule:untouched"] };
		json(f.policy, concurrent);
		f.undo(lift);
		expect(readPolicy(f).spheres[0].settings).toEqual({ untouched: 1 });
		expect(readPolicy(f).lists.Unrelated).toEqual({ items: ["rule:untouched"] });
		expect(readPolicy(f).editors.simul.rule_items["Off in a"]).toEqual(["rule:same"]);
		f.apply(f.plan({ op: "other-list", path: a, list: "Shared", action: "remove" }));
		expect(readPolicy(f).editors.simul.rule_items.Shared).toEqual([]);
	} finally { f.close(); }
});

test("lifting an exact deny still reports a restriction from an unmatched allow glob", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const raw = readPolicy(f);
		raw.spheres[0].allow = ["Allow exact"];
		raw.spheres[0].deny = ["Deny exact"];
		raw.lists = { "Allow exact": { restricted: true, items: ["skill:publish-docs"] }, "Deny exact": { items: ["skill:publish-docs"] },
			"Restricted glob": { restricted: true, items: ["skill:publish-*"] } };
		json(f.policy, raw);
		const lift = f.plan({ op: "lift", path: file, spheres: ["a"], list: "Deny exact" });
		expect(lift.reach.spheres).toContainEqual({ sphere: "a", before: { open: false, reason: "deny", list: "Deny exact" },
			after: { open: false, reason: "restricted", list: "Restricted glob" } });
		f.apply(lift);
		expect(readPolicy(f).lists["Deny exact"].items).toEqual([]);
		f.undo(lift);
		expect(readPolicy(f).lists["Deny exact"].items).toEqual(["skill:publish-docs"]);
	} finally { f.close(); }
});

test("a rule deny is refused at plan and at apply when the extension reads no rule lists", () => {
	const f = fixture();
	try {
		const file = rule(f.a, "same"), policy = read(f.policy);
		const stale = write(f.rel("old/simul-spheres.ts"), "export default () => {};\n");
		const old = link(f.env.PI_CODING_AGENT_DIR, stale);
		const request = { op: "deny", path: file, spheres: ["a"] };
		f.refuse(["plan", "-"], /Rule lists are not active/, request);
		fs.unlinkSync(old);
		const current = link(f.env.PI_CODING_AGENT_DIR);
		const p = f.plan(request);
		fs.unlinkSync(current);
		link(f.env.PI_CODING_AGENT_DIR, stale);
		f.refuse(["apply", p.id, p.effect, "--yes"], /Rule lists are not active/);
		expect(read(f.policy)).toBe(policy);
	} finally { f.close(); }
});

test("a project cell denies an item in one project only, and an old extension refuses it", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const one = f.rel("ap/one"), two = f.rel("ap/two");
		for (const dir of [one, two]) fs.mkdirSync(dir, { recursive: true });
		const stale = write(f.rel("old/simul-spheres.ts"), "// simul-spheres policy capability: rule-lists-v1\nexport default () => {};\n");
		const old = link(f.env.PI_CODING_AGENT_DIR, stale);
		f.refuse(["plan", "-"], /Project denies are not active.*Update the extension/, { op: "deny", path: file, inProjects: [one] });
		fs.unlinkSync(old);
		link(f.env.PI_CODING_AGENT_DIR);
		f.refuse(["plan", "-"], /one sphere or one project/, { op: "deny", path: file, spheres: ["a"], inProjects: [one] });
		const p = f.plan({ op: "deny", path: file, inProjects: [one], projects: [one, two] });
		expect(p).toMatchObject({ reach: { list: "Off in ~/ap/one", item: "skill:publish-docs", projectAttachments: [one] } });
		const cell = (j: typeof p, dir: string) => j.after.projects.find(row => row.path === dir)?.cells.find(c => c.path === file);
		expect([cell(p, one)?.open, cell(p, two)?.open, cell(p, f.aProject)?.open]).toEqual([false, true, true]);
		// The project's row in `changes` is the whole story: no line repeats it. Its worktrees elsewhere stay unchecked.
		expect(p.warnings.filter(w => /Project |matches/.test(w))).toEqual([]);
		expect(p.warnings).toContain("Other projects are unchecked");
		// Kit's estimate shows the item off there, but only omp's check proves it: the draft waits.
		expect(p.surprises).toEqual([`${one}: omp did not check publish-docs after this change`]);
		const rows = JSON.parse(JSON.stringify(p.changes)) as { project: string; items: { path: string; before: string; after: string }[] }[];
		expect(rows.map(row => [row.project, row.items.map(entry => [entry.path, entry.before, entry.after])]))
			.toEqual([[one, [[file, "on", "deny"]]]]);
		f.apply(p);
		expect(readPolicy(f).projects).toEqual({ "~/ap/one": { deny: ["Off in ~/ap/one"] } });
		const which = Bun.spawnSync([process.execPath, bin, "which", "--json", one], { env: f.env });
		expect(JSON.parse(which.stdout.toString())).toMatchObject({ spheres: ["a"], deny: ["Off in ~/ap/one"], project_deny: ["Off in ~/ap/one"] });
		f.undo(p);
		expect(readPolicy(f).projects).toBeUndefined();
		// A list with other members brings them into the entry: the draft names the list.
		const raw = readPolicy(f);
		raw.lists.Team = { items: ["skill:draft-notes"] };
		json(f.policy, raw);
		const team = f.plan({ op: "other-list", path: file, list: "Team", action: "add", inProjects: [one] });
		expect(team.warnings).toContain(`Project ${one}: its entry denies list Team`);
	} finally { f.close(); }
});

test("a sphere deny and lift of one skill have no surprise; a lift that another list blocks has one", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const p = f.plan({ op: "deny", path: file, spheres: ["a"] });
		expect(p.warnings).toContain("a: denies skill:publish-docs");
		expect(p.surprises).toEqual([]);
		f.apply(p);
		const lift = f.plan({ op: "lift", path: file, spheres: ["a"], list: "Off in a" });
		expect(lift.surprises).toEqual([]);
		// Another list that also denies the item: the lift does not turn it on, so it waits for the reader.
		const raw = readPolicy(f);
		raw.lists.Shared = { items: ["skill:publish-docs"] };
		raw.spheres[0].deny = [...raw.spheres[0].deny, "Shared"];
		json(f.policy, raw);
		const blocked = f.plan({ op: "lift", path: file, spheres: ["a"], list: "Off in a" });
		expect(blocked.surprises).toContain("a: another list still denies skill:publish-docs (Shared)");
	} finally { f.close(); }
});

test("a deny in a list that another sphere also uses waits for review, checked or not", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const raw = readPolicy(f);
		raw.lists["Off in a"] = { items: [] };
		raw.spheres[0].deny = ["Off in a"];
		// A sphere with no projects folder: Kit cannot check it, and the list still holds there.
		raw.spheres.push({ name: "remote", bundles: [f.a], deny: ["Off in a"] });
		json(f.policy, raw);
		expect(f.plan({ op: "deny", path: file, spheres: ["a"] }).surprises).toContain("remote: also uses list Off in a");
	} finally { f.close(); }
});

test("a project lift that a second list in the entry still blocks waits for review", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const one = f.rel("ap/one");
		fs.mkdirSync(one, { recursive: true });
		link(f.env.PI_CODING_AGENT_DIR);
		const raw = readPolicy(f);
		raw.lists = { "Off in ~/ap/one": { items: ["skill:publish-docs"] }, Team: { items: ["skill:publish-docs"] } };
		raw.projects = { "~/ap/one": { deny: ["Off in ~/ap/one", "Team"] } };
		json(f.policy, raw);
		const lift = f.plan({ op: "lift", path: file, inProjects: [one], projects: [one], list: "Off in ~/ap/one" });
		expect(lift.surprises).toContain(`${one}: Estimate · publish-docs stays off`);
	} finally { f.close(); }
});

test("a move into a bundle whose sphere denies the item waits for review", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const raw = readPolicy(f);
		raw.lists.Quiet = { items: ["skill:publish-docs"] };
		raw.spheres[1].deny = ["Quiet"];
		json(f.policy, raw);
		f.grant(f.a);
		f.grant(f.b);
		const p = f.plan({ op: "move", kind: "skill", name: "publish-docs", path: file, destination: f.b });
		expect(p.surprises?.some(text => text.startsWith(`${f.bProject}: `) && text.includes("publish-docs"))).toBe(true);
	} finally { f.close(); }
});

test("a deny that attaches a list names the rules its overlay declares, with or without rule support", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const raw = readPolicy(f);
		raw.lists["Off in a"] = { items: [] };
		raw.editors = { simul: { rule_items: { "Off in a": ["rule:same"] } } };
		json(f.policy, raw);
		expect(f.plan({ op: "deny", path: file, spheres: ["a"] }).surprises).toContain("List Off in a also holds rule:same");
	} finally { f.close(); }
});

test("a deny names another server in the same file and a project entry that shares the list", () => {
	const f = fixture();
	try {
		const servers = json(path.join(f.a, "mcp.json"), { mcpServers: { item: { command: "true" }, keep: { command: "false" } } });
		const one = f.rel("bp/one");
		fs.mkdirSync(one, { recursive: true });
		link(f.env.PI_CODING_AGENT_DIR);
		const raw = readPolicy(f);
		// An Off list that no sphere uses yet, which already holds the other server; a project of b denies it.
		raw.lists["Off in a"] = { items: ["mcp:keep"] };
		raw.projects = { "~/bp/one": { deny: ["Off in a"] } };
		json(f.policy, raw);
		const p = f.plan({ op: "deny", kind: "mcp", name: "item", path: servers, spheres: ["a"] });
		expect(p.surprises).toContain(`Project ${one}: its entry also denies list Off in a`);
		// The list's other member goes off with the attachment, even where no checked project has it.
		expect(p.surprises).toContain("List Off in a also holds mcp:keep");
	} finally { f.close(); }
});

test("a host whose extension cannot read project entries gets no policy write while an entry denies", () => {
	const f = fixture();
	try {
		const first = skill(f.a, "publish-docs"), second = skill(f.a, "draft-notes");
		const one = f.rel("ap/one");
		fs.mkdirSync(one, { recursive: true });
		const current = link(f.env.PI_CODING_AGENT_DIR);
		f.apply(f.plan({ op: "deny", path: first, inProjects: [one] }));
		fs.unlinkSync(current);
		link(f.env.PI_CODING_AGENT_DIR, write(f.rel("old/simul-spheres.ts"), "// simul-spheres policy capability: rule-lists-v1\nexport default () => {};\n"));
		f.refuse(["plan", "-"], /Project denies are not active/, { op: "other-list", path: second, list: "Off in ~/ap/one" });
		const lift = f.plan({ op: "lift", path: first, inProjects: [one] });
		f.refuse(["apply", lift.id, lift.effect, "--yes"], /Project denies are not active/);
		expect(readPolicy(f).lists["Off in ~/ap/one"].items).toEqual(["skill:publish-docs"]);
		// A change that does not write the spheres file goes on.
		f.grant(f.a);
		f.apply(f.plan({ op: "edit", path: second, fields: { description: "Notes in draft" }, expected: { description: "A short description" } }));
		expect(read(second)).toContain("Notes in draft");
	} finally { f.close(); }
});

test("a project lift leaves a list that also denies elsewhere", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const one = f.rel("ap/one");
		fs.mkdirSync(one, { recursive: true });
		link(f.env.PI_CODING_AGENT_DIR);
		const raw = readPolicy(f);
		raw.lists = { "Off in ~/ap/one": { items: ["skill:publish-docs"] } };
		raw.projects = { "~/ap/one": { deny: ["Off in ~/ap/one"] }, "~/ap": { deny: ["Off in ~/ap/one"] } };
		json(f.policy, raw);
		f.refuse(["plan", "-"], /also applies in .*\/ap.*Other list/, { op: "lift", path: file, inProjects: [one], list: "Off in ~/ap/one" });
	} finally { f.close(); }
});

test("a project's Off cell keeps its own list, and never shares another project's list", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const one = f.rel("ap/one");
		fs.mkdirSync(one, { recursive: true });
		link(f.env.PI_CODING_AGENT_DIR);
		const raw = readPolicy(f);
		raw.lists = { "Off in ~/ap/one": { items: [] }, "Off in ~/ap/old": { items: [] } };
		// After a move, the entry keeps the list named for the old folder; another project uses this folder's name.
		raw.projects = { "~/ap/one": { deny: ["Off in ~/ap/old"] }, "~/ap/two": { deny: ["Off in ~/ap/one"] } };
		json(f.policy, raw);
		expect(f.plan({ op: "deny", path: file, inProjects: [one] }).reach?.list).toBe("Off in ~/ap/old");
		raw.projects = { "~/ap/two": { deny: ["Off in ~/ap/one"] } };
		json(f.policy, raw);
		expect(f.plan({ op: "deny", path: file, inProjects: [one] }).reach?.list).toBe("Off in ~/ap/one 2");
	} finally { f.close(); }
});

test("a clone, a named profile downgrade, and recovery all keep the compatible root", () => {
	const f = fixture(), clone = fixture();
	try {
		const { a } = setup(f);
		const p = f.plan(newList(a));
		const named = f.rel(".omp/profiles/old/agent");
		const stale = write(f.rel("old/simul-spheres.ts"), "export default () => {};\n");
		const old = link(named, previous ?? stale);
		const baseline = read(f.policy);
		f.refuse(["apply", p.id, p.effect, "--yes"], /old.*Update the extension/);
		expect(read(f.policy)).toBe(baseline);
		fs.unlinkSync(old);
		const next = link(named);
		expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		f.ok(["recover", p.id, "finish", "--yes"]);
		write(clone.policy, read(f.policy));
		const fallback = scan(clone);
		expect(fallback.policy).toMatchObject({ lists: { One: { items: [] } } });
		expect(fallback.warnings.join(" ")).toContain("keeps the compatible policy");
		link(clone.env.PI_CODING_AGENT_DIR);
		expect(scan(clone).policy).toMatchObject({ lists: { One: { items: ["rule:same"] } } });
		fs.unlinkSync(next);
		link(named, previous ?? stale);
		expect(scan(f).policy).toMatchObject({ lists: { One: { items: [] } } });
		const report = kit(f, "rule-support");
		expect(report.exitCode).toBe(1);
		expect(JSON.parse(report.stdout.toString())).toMatchObject({ supported: false,
			profiles: expect.arrayContaining([expect.objectContaining({ profile: "old", supported: false })]) });
	} finally { clone.close(); f.close(); }
});

test("Sync rebases the rule list on hand edits and reports an orphan", () => {
	const f = fixture();
	try {
		const { a } = setup(f);
		f.apply(f.plan(newList(a)));
		const synced = readPolicy(f);
		synced.lists.One.items.push("skill:keep-closed");
		synced.spheres[0].settings = { disabledExtensions: ["rule:keep-disabled"] };
		json(f.policy, synced);
		expect(scan(f).policy).toMatchObject({ lists: { One: { items: ["skill:keep-closed", "rule:same"] } },
			spheres: [{ settings: { disabledExtensions: ["rule:keep-disabled"] } }, {}] });
		delete synced.lists.One;
		delete synced.spheres[0].deny;
		json(f.policy, synced);
		const result = scan(f);
		expect(result.policy).toMatchObject({ lists: {} });
		expect(result.warnings).toContain("Kit ignores the rule overlay for missing list One");
	} finally { f.close(); }
});

test("Undo of a new list preserves a concurrent sibling container edit", () => {
	const f = fixture();
	try {
		const { a } = setup(f);
		const raw = readPolicy(f);
		delete raw.lists;
		json(f.policy, raw);
		const p = f.plan(newList(a));
		raw.lists = { Unrelated: { items: ["skill:untouched"] } };
		raw.editors = { simul: { mode: "list" }, other: { data: "keep" } };
		json(f.policy, raw);
		const changed = f.cli(["apply", p.id, p.effect, "--yes"]);
		expect(changed.reply?.refused).toBe("The draft changed: review it again");
		const approved = changed.reply!.draft!;
		f.apply(approved);
		f.undo(approved);
		expect(readPolicy(f)).toEqual(raw);
	} finally { f.close(); }
});

test("an enrolled Git policy link uses only its exact source", () => {
	const f = fixture();
	try {
		const { a } = setup(f);
		const source = json(f.rel("dotfiles/spheres.json"), { ...readPolicy(f), owner: "hand" });
		if (!Bun.spawnSync(["git", "init", "-q", path.dirname(source)], { env: f.env }).success) throw new Error("Cannot make the fixture repository");
		fs.unlinkSync(f.policy);
		fs.symlinkSync(source, f.policy);
		f.refuse(["plan", "-"], /exact owner enrollment/, newList(a));
		f.ok(["consent", "grant", "-", "--yes"], { kind: "git", target: f.policy, source, exact: true });
		const p = f.plan(newList(a));
		f.apply(p);
		expect(JSON.parse(read(source)).editors.simul.rule_items.One).toEqual(["rule:same"]);
		expect(fs.readlinkSync(f.policy)).toBe(source);
		const other = json(f.rel("dotfiles/other.json"), JSON.parse(read(source)));
		fs.unlinkSync(f.policy);
		fs.symlinkSync(other, f.policy);
		f.refuse(["undo", p.id, "--yes"], /enrolled Git policy link changed/);
		expect(JSON.parse(read(other)).editors.simul.rule_items.One).toEqual(["rule:same"]);
		fs.unlinkSync(f.policy);
		fs.symlinkSync(source, f.policy);
		f.undo(p);
		expect(JSON.parse(read(source)).editors).toBeUndefined();
	} finally { f.close(); }
});

const kit = (f: Fixture, ...args: string[]) => Bun.spawnSync([process.execPath, bin, "kit", ...args], { env: f.env });

async function boot(f: Fixture, cwd: string, label: string) {
	const output = f.rel(`${label}.json`);
	const input = write(f.rel("observe.ts"), `
import { writeFileSync } from "node:fs";
import { getActiveRules } from "@oh-my-pi/pi-coding-agent/capability/rule";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
export default function (pi) {
  pi.registerMessageRenderer("fixture", () => undefined);
  pi.on("session_start", () => writeFileSync(process.env.KIT_RULE_OUT, JSON.stringify({
    rules: getActiveRules().map(r => r.name), disabled: lookup("disabledExtensions").get(pi.pi.settings)
  })));
}`);
	const r = await rpcSession({ omp: omp!, cwd, env: {
		HOME: f.root, PATH: process.env.PATH ?? "/usr/bin:/bin", TMPDIR: f.root, PI_CONFIG_DIR: ".omp", PI_CODING_AGENT_DIR: f.env.PI_CODING_AGENT_DIR,
		XDG_CONFIG_HOME: f.env.XDG_CONFIG_HOME, XDG_STATE_HOME: f.env.XDG_STATE_HOME, XDG_DATA_HOME: f.env.XDG_DATA_HOME, XDG_CACHE_HOME: f.rel("cache"), KIT_RULE_OUT: output,
		// The user's unpacked omp addon (./omp-natives): without it the first start in each fixture unpacks 130 MB, about 2 s.
		...(f.env.PI_NATIVES_DIR && { PI_NATIVES_DIR: f.env.PI_NATIVES_DIR }),
	}, args: ["--offline", "--no-ui", "--no-lsp", "--no-prewalk", "--no-session", "--model", "fixture/fixture-model", "--extension", input],
	commands: [{ id: "state", type: "get_state" }], until: () => fs.existsSync(output), timeoutMs: HANG_MS, settleMs: 0 });
	if (!fs.existsSync(output)) throw new Error(`Scratch omp did not finish: ${r.stderr}`);
	return JSON.parse(read(output)) as { rules: string[]; disabled: string[] };
}

function configure(f: Fixture) {
	write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), 'memory:\n  backend: "off"\nautolearn:\n  enabled: false\nmcp:\n  shared: false\ndisabledExtensions: ["rule:base-off"]\n');
	write(path.join(f.env.PI_CODING_AGENT_DIR, "models.yml"), "providers:\n  fixture:\n    baseUrl: http://127.0.0.1:9/v1\n    api: openai-completions\n    auth: none\n    models:\n      - id: fixture-model\n");
	rule(f.env.PI_CODING_AGENT_DIR, "base-off");
}

test.if(Boolean(omp))("scratch omp applies direct rule lists, restrictions and overlap without replacing configured disables", async () => {
	const f = fixture();
	try {
		setup(f);
		configure(f);
		const overlap = f.rel("ap", "overlap"), raw = readPolicy(f);
		fs.mkdirSync(overlap);
		raw.spheres[0].allow = ["Restricted"];
		raw.spheres[0].also_use = ["b"];
		raw.spheres[1].auto_adds = [{ kind: "folder", value: overlap }];
		raw.spheres[1].deny = ["Closed"];
		raw.lists = { Restricted: { restricted: true, items: ["rule:untouched"] }, Closed: { items: ["rule:same"] } };
		json(f.policy, raw);
		const normal = await boot(f, f.aProject, "a");
		expect(normal.rules).toContain("same");
		expect(normal.rules).toContain("untouched");
		expect(normal.rules).not.toContain("base-off");
		const denied = await boot(f, overlap, "overlap");
		expect(denied.rules).not.toContain("same");
		expect(denied.disabled).toEqual(expect.arrayContaining(["rule:same", "rule:base-off"]));
		const restricted = await boot(f, f.bProject, "b");
		expect(restricted.disabled).toEqual(expect.arrayContaining(["rule:same", "rule:untouched", "rule:base-off"]));
	} finally { f.close(); }
}, 120_000);

test.if(Boolean(omp && previous))("the previous extension loads the compatible policy after an actual package rollback", async () => {
	const f = fixture();
	try {
		const { a, installed } = setup(f);
		configure(f);
		const raw = readPolicy(f);
		raw.spheres[0].settings = { disabledExtensions: ["rule:untouched"] };
		json(f.policy, raw);
		const p = f.plan(newList(a));
		f.apply(p);
		const before = await boot(f, f.aProject, "new-package");
		expect(before.rules).not.toContain("same");
		expect(before.rules).not.toContain("untouched");
		fs.unlinkSync(installed);
		link(f.env.PI_CODING_AGENT_DIR, previous);
		const after = await boot(f, f.aProject, "previous-package");
		expect(after.rules).toContain("same");
		expect(after.rules).not.toContain("untouched");
		expect(after.disabled).toEqual(expect.arrayContaining(["rule:untouched", "rule:base-off"]));
		expect(JSON.parse(kit(f, "rule-support").stdout.toString())).toMatchObject({ supported: false,
			policyWarnings: expect.arrayContaining(["Rule lists are not active. This host keeps the compatible policy."]) });
		fs.unlinkSync(installed);
		link(f.env.PI_CODING_AGENT_DIR);
		f.undo(p);
		const undone = await boot(f, f.aProject, "undo");
		expect(undone.rules).toContain("same");
		expect(undone.rules).not.toContain("untouched");
	} finally { f.close(); }
}, 120_000);
