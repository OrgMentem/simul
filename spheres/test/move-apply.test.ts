import * as fs from "node:fs";
import * as path from "node:path";
import { spawnSync } from "node:child_process";
import { afterEach, expect, test } from "bun:test";
import { assertChanges, changesFixture, cli, fixture, git, manualFixture, moveClock, put, repo, type Fixture } from "./move-fixture.ts";
import type { Journal } from "../src/move/apply.ts";
import { digest, type Hit, type Manual, type Plan, type Search } from "../src/move/common.ts";
import { updateSpheresFile } from "../src/write.ts";
import { withJournal } from "../src/kit/journal";
import { installedOmpVersion, matchingSdk } from "../src/kit/discover-sdk.ts";
import { isolatedCommand } from "../src/kit/discovery-isolation.ts";
import { skill, type Reply } from "./kit-engine-fixture.ts";
import { planStartup } from "../src/plan.ts";
import { readSpheresFile } from "../src/spheres-file.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

test("real omp moves a throwaway XDG profile and the Git, link, and spheres edits", () => {
	f = fixture();
	const d = changesFixture(f), omp = Bun.which("omp");
	const env = omp ? { SIMUL_OMP_BIN: omp, OMP_PROFILE: "move-bun-fixture" } : {};
	const sessions = path.join(f.env.XDG_DATA_HOME, "omp/profiles/move-bun-fixture/sessions");
	const timestamp = "2026-01-01T00:00:00.000Z", id = "a123d2d1-baae-44a7-8621-2e2507219583";
	const name = `2026-01-01T00-00-00.000Z_${id}.jsonl`;
	const old = path.join(sessions, `--${f.from.slice(1).replaceAll("/", "-")}--`, name);
	if (omp) put(old, JSON.stringify({ type: "session", id, version: 3, cwd: f.from, timestamp }) + "\n");
	const plan = f.plan([d.other], env);
	const out = f.apply(plan, "real-move", env);
	expect(out).toMatchObject({ moved: true, refused: null, outcome: "success", failed: [], done: plan.changes.map(c => c.id) });
	assertChanges(f, d);
	if (omp) {
		const files = fs.readdirSync(sessions, { recursive: true, encoding: "utf8" });
		const moved = files.find(file => path.basename(file) === name);
		expect(moved).toBeDefined();
		expect(JSON.parse(fs.readFileSync(path.join(sessions, moved!), "utf8"))).toMatchObject({ cwd: f.to, id });
		expect(fs.existsSync(old)).toBe(false);
	}
	expect(f.apply(plan, "real-move", env).done).toEqual(out.done);
	if (!omp) expect(f.callsCount()).toBe(1);
}, 7500);

test.each(["refused", "unknown", "wrong", "gone"])("omp result %s stops all post-move edits and never relaunches", outcome => {
	f = fixture();
	const link = path.join(f.search, "link");
	fs.symlinkSync(f.from, link);
	const p = f.plan(), env = { MOVE_OUTCOME: outcome };
	const r = f.apply(p, "outcome", env);
	expect(r.outcome).toBe(outcome === "refused" ? "refused" : "unknown");
	expect(r.moved).toBe(false);
	expect(fs.readlinkSync(link)).toBe(f.from);
	if (outcome === "refused") expect(r.refused).toBe("busy session");
	if (outcome === "unknown") expect(fs.existsSync(r.marker)).toBe(true);
	expect(f.apply(p, "outcome", env).outcome).toBe(r.outcome);
	expect(f.apply(p, "outcome", env, [`link:${link}`]).outcome).toBe(r.outcome);
	expect(f.callsCount()).toBe(1);
});

test("retry has no precommit route and only applies the selected failed change", () => {
	f = fixture();
	const { link, abs, other } = changesFixture(f);
	const p = f.plan([other]);
	const id = `link:${link}`;
	expect(f.apply(p, "retry", undefined, [id]).moved).toBe(false);
	expect(f.callsCount()).toBe(0);
	fs.unlinkSync(link); fs.symlinkSync("bad", link);
	fs.unlinkSync(abs); fs.symlinkSync("other", abs);
	const r = f.apply(p, "retry");
	expect(r.failed.map(c => c.id)).toEqual([`link:${abs}`, id]);
	expect(r.moved).toBe(true);
	expect(fs.readlinkSync(link)).toBe("bad");
	fs.unlinkSync(link); fs.symlinkSync(path.relative(f.search, f.from), link);
	fs.unlinkSync(abs); fs.symlinkSync(path.join(f.from, "child"), abs);
	expect(f.apply(p, "retry", undefined, [id]).failed.map(c => c.id)).toEqual([`link:${abs}`]);
	expect(fs.realpathSync(link)).toBe(f.to);
	expect(fs.readlinkSync(abs)).toBe(path.join(f.from, "child"));
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "retry", "--only", "omp"], p).stderr).toContain("Cannot retry move change omp");
	expect(f.callsCount()).toBe(1);
});

test("retry repairs a completed ordinary move after Kit setup in its destination", () => {
	f = fixture();
	const link = path.join(f.search, "checkout"), id = "before-kit", change = `link:${link}`;
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	fs.symlinkSync(f.from, link);
	const plan = f.plan();
	fs.unlinkSync(link); fs.symlinkSync("changed", link);
	expect(f.apply(plan, id)).toMatchObject({ outcome: "success", failed: [{ id: change }] });
	const kit = kitCommand(f), dest = path.join(f.to, "Kit");
	kit(["consent", "grant", "-", "--yes"], { target: f.to });
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: dest });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const policy = fs.readFileSync(f.spheres);
	expect(f.json<Plan>(["plan", "--from", f.to, "--to", f.from]).refuse).toBe("The Kit folder must stay outside the move");
	fs.unlinkSync(link); fs.symlinkSync(f.from, link);
	expect(f.json(["apply", "--exec-id", id, "--only", change])).toMatchObject({ outcome: "success", failed: [], done: expect.arrayContaining([change]) });
	expect(fs.realpathSync(link)).toBe(f.to);
	expect(fs.readFileSync(f.spheres)).toEqual(policy);
	expect(fs.statSync(path.join(dest, "shelf")).isDirectory()).toBe(true);
	expect(f.callsCount()).toBe(1);
});

test("source replacement and concurrent changes never overwrite unexpected values", () => {
	f = fixture();
	const { wt, other } = changesFixture(f), p = f.plan([other]);
	fs.renameSync(f.from, path.join(f.root, "taken-away"));
	fs.mkdirSync(f.from);
	expect(f.apply(p, "replaced").outcome).toBe("refused");
	expect(f.callsCount()).toBe(0);
	fs.rmdirSync(f.from); fs.renameSync(path.join(f.root, "taken-away"), f.from);
	git(other, "remote", "set-url", "--push", "origin", "/unrelated");
	put(path.join(wt, ".git"), "gitdir: /do/not/overwrite\n");
	const data = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	data.placements[f.from] = null;
	put(f.spheres, data);
	const r = f.apply(p, "conflicts");
	expect(r.moved).toBe(true);
	expect(r.failed.map(c => c.id)).toEqual([`wt:${wt}`, `remote:${other}:origin:push`, "spheres"]);
	expect(git(other, "config", "--get", "remote.origin.pushurl")).toBe("/unrelated");
	expect(fs.readFileSync(path.join(wt, ".git"), "utf8")).toBe("gitdir: /do/not/overwrite\n");
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).placements[f.from]).toBeNull();
});

test("a repository in the moved folder keeps its remotes on the same places", () => {
	f = fixture();
	const { from, to } = f;
	const app = path.join(from, "app"), bare = path.join(from, "bare.git"), outside = path.join(path.dirname(from), "outside.git");
	repo(app);
	git(app, "remote", "add", "origin", bare);
	git(app, "remote", "add", "up", path.relative(app, outside));
	git(app, "remote", "add", "peer", "../bare.git");
	const p = f.plan();
	const ids = p.changes.map(c => c.id).filter(id => id.startsWith("remote:"));
	expect(ids.sort()).toEqual([`remote:${app}:origin:fetch`, `remote:${app}:up:fetch`]);
	expect(p.change_projects).toEqual([]);
	expect(f.apply(p, "inside-remotes")).toMatchObject({ outcome: "success", failed: [] });
	const moved = path.join(to, "app");
	expect(git(moved, "config", "--get", "remote.origin.url")).toBe(path.join(to, "bare.git"));
	expect(path.resolve(moved, git(moved, "config", "--get", "remote.up.url"))).toBe(outside);
	expect(git(moved, "config", "--get", "remote.peer.url")).toBe("../bare.git");
});

test("a relative remote that spells the old folder's name is rewritten", () => {
	f = fixture();
	const { from, root } = f, to = path.join(root, "new", "renamed");
	repo(from);
	git(from, "remote", "add", "origin", "../app/bare.git");
	git(from, "remote", "add", "peer", "./bare.git");
	const p = f.json<Plan>(["plan", "--from", from, "--to", to, "--projects", "-"], []);
	expect(p.changes.filter(c => c.kind === "remote").map(c => c.id)).toEqual([`remote:${from}:origin:fetch`]);
	expect(f.apply(p, "renamed")).toMatchObject({ outcome: "success", failed: [] });
	expect(path.resolve(to, git(to, "config", "--get", "remote.origin.url"))).toBe(path.join(to, "bare.git"));
	expect(git(to, "config", "--get", "remote.peer.url")).toBe("./bare.git");
});

test("a changed destination rule does not discard the hand placement", () => {
	f = fixture();
	const d = changesFixture(f), plan = f.plan([d.other]);
	const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	policy.spheres.push({ name: "newer", auto_adds: [{ kind: "folder", value: f.to }] });
	put(f.spheres, policy);
	expect(f.apply(plan).failed).toEqual([{ id: "spheres", why: `${f.to} no longer has the planned display sphere` }]);
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).placements[f.from]).toBe("work");
});

test("moving a linked checkout resumes its external backlink repair", () => {
	f = fixture();
	const primary = path.join(f.root, "primary");
	fs.rmdirSync(f.from);
	repo(primary);
	git(primary, "worktree", "add", "-qb", "linked", f.from);
	const plan = f.plan(), id = `wt:${f.from}`;
	const crashed = f.cmd(["apply", "--plan", "-", "--exec-id", "backlink"], plan, { SIMUL_MOVE_TEST_CRASH: `after:${id}:gitdir` });
	expect(crashed.signal).toBe("SIGKILL");
	expect(f.apply(plan, "backlink")).toMatchObject({ outcome: "success", failed: [], done: ["omp", id] });
	expect(git(primary, "worktree", "list", "--porcelain")).toContain(`worktree ${f.to}`);
	expect(git(f.to, "rev-parse", "--show-toplevel")).toBe(f.to);
	expect(f.callsCount()).toBe(1);
});

test("moving a sphere's projects folder keeps its adopted bundle attached", () => {
	f = fixture();
	const kit = path.join(f.config, "simul", "kit");
	const source = path.join(f.from, ".agents"), store = path.join(kit, "bundles", "app", "skills");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
		editors: { simul: { kit_folder: kit, adopted_bundles: { app: { source, entries: ["skills"], sphere: "work" } } } } });
	put(path.join(store, "kept", "SKILL.md"), "---\nname: kept\n---\n");
	fs.mkdirSync(source, { recursive: true });
	fs.symlinkSync(path.relative(source, store), path.join(source, "skills"));
	const p = f.plan();
	expect(p.refuse).toBeNull();
	const change = p.changes.find(c => c.kind === "spheres_file")!;
	expect(change.desired.adopted).toEqual({ app: { source: path.join(f.to, ".agents") } });
	expect(f.apply(p)).toMatchObject({ outcome: "success", failed: [] });
	const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	expect(policy.spheres[0].projects_folder).toBe(f.to);
	expect(policy.editors.simul.adopted_bundles.app.source).toBe(path.join(f.to, ".agents"));
	// The link moved with the folder and still names the Kit copy, at its new depth.
	expect(fs.realpathSync(path.join(f.to, ".agents", "skills"))).toBe(store);
	expect(fs.existsSync(path.join(f.from, ".agents"))).toBe(false);
	// Depth matters: the link is written relative to the folder it leaves.
	const deeper = path.join(f.root, "deeper", "one", "app");
	fs.mkdirSync(path.dirname(deeper), { recursive: true });
	const next = f.json<Plan>(["plan", "--from", f.to, "--to", deeper]);
	expect(f.apply(next, "deeper")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(path.join(deeper, ".agents", "skills"))).toBe(path.relative(path.join(deeper, ".agents"), store));
	expect(fs.realpathSync(path.join(deeper, ".agents", "skills"))).toBe(store);
	// A move back puts the record back with the folder.
	const back = f.json<Plan>(["plan", "--from", deeper, "--to", f.from]);
	expect(f.apply(back, "back")).toMatchObject({ outcome: "success", failed: [] });
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).editors.simul.adopted_bundles.app.source).toBe(source);
	expect(fs.realpathSync(path.join(source, "skills"))).toBe(store);
});

test.each(["kit", "policy", "policy link"])("move admission keeps the %s outside the moving tree", kind => {
	f = fixture();
	const initial = f.plan(), kit = path.join(f.from, "inside-kit");
	const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: kit } } };
	if (kind === "kit") { fs.mkdirSync(kit); put(f.spheres, policy); }
	else if (kind === "policy") {
		const inside = path.join(f.from, "policy.json");
		put(inside, policy);
		fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
		fs.symlinkSync(inside, f.spheres);
	} else {
		const outside = path.join(f.root, "outside.json");
		put(outside, policy);
		fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
		fs.symlinkSync(outside, f.spheres);
	}
	const bytes = fs.readFileSync(f.spheres), from = kind === "policy link" ? path.dirname(f.spheres) : f.from;
	const refused = kind === "kit" ? "The Kit folder must stay outside the move" : "The spheres file lock must stay outside the move";
	const plan = f.json<Plan>(["plan", "--from", from, "--to", f.to]);
	expect(plan).toMatchObject({ refuse: refused, changes: [] });
	expect(f.apply(plan)).toMatchObject({ outcome: "refused", moved: false, refused });
	if (kind !== "policy link") expect(f.apply(initial, "stale")).toMatchObject({ outcome: "refused", moved: false, refused });
	expect(f.callsCount()).toBe(0);
	expect(fs.readFileSync(f.spheres)).toEqual(bytes);
	expect(fs.existsSync(f.to)).toBe(false);
});

test.each(["written Kit", "relayed Kit", "relayed policy"])("a move cannot sever the path to the %s", protection => {
	f = fixture();
	const outside = path.join(f.root, "outside"), portal = path.join(f.from, "portal"), relay = path.join(f.root, "relay");
	fs.mkdirSync(path.join(outside, "kit"), { recursive: true });
	fs.symlinkSync(outside, portal);
	fs.symlinkSync(portal, relay);
	const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: path.join(protection === "written Kit" ? portal : relay, "kit") } } };
	if (protection === "relayed policy") {
		put(path.join(outside, "policy.json"), policy);
		fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
		fs.symlinkSync(path.join(relay, "policy.json"), f.spheres);
	} else put(f.spheres, policy);
	const bytes = fs.readFileSync(f.spheres);
	const plan = f.plan(), refused = protection === "relayed policy" ? "The spheres file lock must stay outside the move" : "The Kit folder must stay outside the move";
	expect(plan).toMatchObject({ refuse: refused, changes: [] });
	expect(f.apply(plan)).toMatchObject({ outcome: "refused", refused });
	expect(f.callsCount()).toBe(0);
	expect(fs.readFileSync(f.spheres)).toEqual(bytes);
});

test("the native worker checks the configured route again before dispatch", () => {
	f = fixture();
	const kit = path.join(f.root, "kit"), source = path.join(f.from, ".agents"), relay = path.join(f.root, "relay");
	const portal = path.join(f.from, "portal"), item = skill(path.join(kit, "bundles", "app"), "kept");
	fs.symlinkSync(kit, relay);
	fs.mkdirSync(source);
	fs.symlinkSync(path.relative(source, path.join(kit, "bundles/app/skills")), path.join(source, "skills"));
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
		editors: { simul: { kit_folder: relay, adopted_bundles: { app: { source, entries: ["skills"], sphere: "work" } } } } });
	const id = "native-route", to = path.join(path.dirname(f.to), "deeper/app");
	fs.mkdirSync(path.dirname(to));
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	expect(plan.refuse).toBeNull();
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "before-launch:omp" }).signal).toBe("SIGKILL");
	fs.symlinkSync(kit, portal);
	fs.unlinkSync(relay);
	fs.symlinkSync(portal, relay);
	const leases = [path.join(f.moves, ".lock"), `${f.spheres}.lock`, path.join(f.home, "state/simul/kit-journal/.lock")]
		.map(name => fs.openSync(name, fs.constants.O_RDONLY));
	try {
		const worker = spawnSync(process.execPath, [path.resolve(import.meta.dir, "../src/move/apply.ts"), id],
			{ env: f.env, stdio: ["ignore", "pipe", "pipe", ...leases], encoding: "utf8" });
		expect(worker.status, worker.stderr).toBe(0);
	} finally { for (const fd of leases) fs.closeSync(fd); }
	expect(JSON.parse(fs.readFileSync(path.join(f.moves, `${id}.json`), "utf8"))).toMatchObject({
		outcome: "refused", refused: "The Kit folder must stay outside the move", native_dispatch: "ready", moved: false,
	});
	expect(f.callsCount()).toBe(0);
	expect(fs.realpathSync(path.join(source, "skills/kept/SKILL.md"))).toBe(item);
});

test.each(["plan", "bridge"])("older Kit moves preserve their receipt and staged files on recovery and retry (%s)", evidence => {
	f = fixture();
	const id = "old-build", kit = path.join(f.from, "Kit"), policy = path.join(kit, "spheres.json");
	put(policy, { version: 2, owner: "tools", spheres: [] });
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "app", projects_folder: f.from }] });
	const p = f.plan(), change = p.changes.find(c => c.kind === "spheres_file")!;
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], p, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	const receipt = path.join(f.moves, `${id}.json`), launch = path.join(f.moves, `${id}.launch`), stored = path.join(f.moves, `${id}.plan`);
	const j: Journal = JSON.parse(fs.readFileSync(receipt, "utf8")), originalLaunch = fs.readFileSync(launch);
	const staged = path.join(f.moves, ".move-bridge-old"), retained = path.join(staged, "copy/provider.ts");
	put(retained, "bytes from the interrupted move");
	if (evidence === "plan") {
		// The previous writer permitted a policy inside the move. Its current host address is outside.
		change.target.path = policy;
		p.id = digest(p); put(stored, p); j.id = p.id;
	} else {
		const st = fs.statSync(path.join(f.to, "Kit"), { bigint: true });
		j.kit_bridge = { workspace: staged, from: kit, to: path.join(f.to, "Kit"), moveFrom: f.from,
			source: { dev: String(st.dev), ino: String(st.ino), birth: String(st.birthtimeNs) },
			copyRoot: true, policyLock: `${policy}.lock`, links: [] };
	}
	const checks = [["recover", "--exec-id", id], ["apply", "--exec-id", id, "--only", "spheres"], ["seal", "--exec-id", id]];
	for (const args of checks) {
		if (args[0] === "seal") j.outcome = "pending";
		put(receipt, j);
		const before = fs.readFileSync(receipt), policyBytes = fs.readFileSync(f.spheres);
		const result = f.cmd(args);
		expect(result.stderr).toContain("Keep the journal and staged files");
		expect(fs.readFileSync(receipt)).toEqual(before);
		expect(fs.readFileSync(launch)).toEqual(originalLaunch);
		expect(fs.readFileSync(f.spheres)).toEqual(policyBytes);
		expect(fs.readFileSync(retained, "utf8")).toBe("bytes from the interrupted move");
		expect(f.callsCount()).toBe(1);
	}
});

function kitCommand(f: Fixture) {
	const kit = (op: string[], input?: unknown, crash?: string) => {
		const run = Bun.spawnSync([process.execPath, cli, "kit", ...op, "--json"], { timeout: 20000,
			env: { ...f.env, SIMUL_KIT_TEST_CRASH: crash }, stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
		if (crash) { expect(run.signalCode).toBe("SIGKILL"); return; }
		if (!run.success) throw new Error(run.stdout.toString() || run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	return kit;
}

test.each([
	{ withKit: true, cut: "after:kit-policy-receipt" },
	{ withKit: false, cut: "prepared:kit-receipt" },
	{ withKit: false, cut: "written:kit-receipt" },
])("Move recovery relocates a template exception and the open New Project Undo (%j)", ({ withKit, cut }) => {
	const f = fixture();
	try {
		const kit = kitCommand(f), destination = path.join(f.from, "clients");
		const local = path.join(f.from, "local-kit");
		const item = skill(local, "client-note"), before = fs.readFileSync(item), inode = fs.statSync(item).ino;
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
		if (withKit) {
			const setup = kit(["plan", "-"], { op: "setup-folder" });
			kit(["apply", setup.id, setup.effect, "--yes"]);
		}
		const request = { op: "new-sphere", name: "clients", template: "work", destination, createFolder: true };
		const base = kit(["plan", "-"], request);
		const draft = kit(["plan", "-"], { ...request, adjustFrom: base.id,
			adjusted: { ...base.proposal.sphere, bundles: [local, ...(base.proposal.sphere.bundles ?? [])] } });
		kit(["apply", draft.id, draft.effect, "--yes"]);
		const move = f.plan(), id = "move-linked-project";
		expect(move.refuse).toBeNull();
		const interrupted = f.cmd(["apply", "--plan", "-", "--exec-id", id], move, { SIMUL_MOVE_TEST_CRASH: cut });
		expect(interrupted.signal, interrupted.stdout || interrupted.stderr).toBe("SIGKILL");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		const child = path.join(f.to, "clients"), bundle = path.join(f.to, "local-kit");
		const resolved = readSpheresFile(f.spheres, f.home);
		expect(resolved.present && resolved.spheres.find(s => s.name === "clients")?.bundles).toContain(bundle);
		expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
		expect(fs.existsSync(child)).toBe(false);
		const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
		expect(policy.spheres).toEqual([{ name: "work", projects_folder: f.to }]);
		expect(Boolean(policy.editors?.simul?.kit_folder)).toBe(withKit);
		const moved = path.join(bundle, "skills/client-note/SKILL.md");
		expect(fs.readFileSync(moved)).toEqual(before);
		expect(fs.statSync(moved).ino).toBe(inode);
	} finally { f.cleanup(); }
});

test("Move keeps a hand-owned policy unchanged when only a consent receipt needs repair", () => {
	const f = fixture();
	try {
		const folder = path.join(f.from, "external"), dest = path.join(f.to, "external");
		fs.mkdirSync(folder);
		put(f.spheres, { version: 2, owner: "hand", spheres: [] });
		const before = fs.readFileSync(f.spheres);
		const kit = kitCommand(f);
		const { receipt } = kit(["consent", "grant", "-", "--yes"], { target: folder });
		expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readFileSync(f.spheres)).toEqual(before);
		expect(kit(["consent", "undo", receipt, "--yes"])).toMatchObject({ target: dest, undone: true });
	} finally { f.cleanup(); }
});

test("Move recovery keeps the original source after Break link", () => {
	const f = fixture();
	try {
		const kit = kitCommand(f), child = path.join(f.root, "clients"), own = path.join(f.from, ".agents");
		const root = path.join(path.dirname(f.spheres), "kit"), adopted = path.join(root, "bundles/work");
		skill(adopted, "sample");
		put(path.join(own, "rules/local.md"), "Only in the original bundle.\n");
		const alias = path.join(root, "bundles/.attach/work/.agents");
		fs.mkdirSync(path.dirname(alias), { recursive: true });
		fs.symlinkSync(path.relative(path.dirname(alias), adopted), alias);
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
			editors: { simul: { kit_folder: root, adopted_bundles: { work: { source: own, entries: ["skills"], sphere: "work" } } } } });
		const apply = (request: object) => {
			const draft = kit(["plan", "-"], request);
			kit(["apply", draft.id, draft.effect, "--yes"]);
			return draft;
		};
		apply({ op: "new-sphere", name: "clients", template: "work", destination: child, createFolder: true });
		const unlink = apply({ op: "break-link", name: "clients" });
		const move = f.plan(), id = "move-frozen-bundle";
		const crashed = f.cmd(["apply", "--plan", "-", "--exec-id", id], move, { SIMUL_MOVE_TEST_CRASH: "written:kit-receipt" });
		expect(crashed.signal, crashed.stdout || crashed.stderr).toBe("SIGKILL");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		const start = () => planStartup({ spheresFile: readSpheresFile(f.spheres, f.home), home: f.home, anchors: [child],
			read: () => ({ kind: "array", value: [] }), refuse: () => null, pathKey: p => path.resolve(p),
			isDir: p => fs.statSync(p, { throwIfNoEntry: false })?.isDirectory() === true });
		expect(start().bundles).toEqual([path.join(f.to, ".agents"), adopted]);
		expect(kit(["undo", unlink.id, "--yes"])).toMatchObject({ phase: "done" });
		expect(start().bundles).toEqual([path.join(f.to, ".agents"), adopted]);
	} finally { f.cleanup(); }
});

test("moving a Kit bundle refuses the full copy bridge before staging but admits ordinary repair", () => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const bundle = kit(["plan", "-"], { op: "new-bundle", name: "library", spheres: ["work"] });
	kit(["apply", bundle.id, bundle.effect, "--yes"]);
	const from = path.join(setup.kitFolder.path, "bundles/library"), out = path.join(f.search, "uses-library");
	const args = ["plan", "--from", from, "--to", f.to];
	const before = fs.readFileSync(f.spheres);
	fs.symlinkSync(from, out);
	const blocked = f.json<Plan>(args), refused = "This move needs a copy of the Kit folder";
	expect(blocked).toMatchObject({ refuse: refused, changes: [] });
	expect(f.apply(blocked)).toMatchObject({ outcome: "refused", refused });
	expect(fs.realpathSync(out)).toBe(from);
	expect(fs.readFileSync(f.spheres)).toEqual(before);
	expect(f.callsCount()).toBe(0);
	expect(fs.readdirSync(path.join(f.home, "state/simul/kit-journal")).filter(name => name.startsWith(".move-bridge") || name === ".folder-move")).toEqual([]);
	fs.unlinkSync(out);
	const ordinary = f.json<Plan>(args);
	expect(ordinary.refuse).toBeNull();
	expect(f.apply(ordinary, "without-copy")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.statSync(f.to).isDirectory()).toBe(true);
	const back = f.json<Plan>(["plan", "--from", f.to, "--to", from]);
	expect(f.apply(back, "return-bundle")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readFileSync(f.spheres)).toEqual(before);
	kit(["undo", bundle.id, "--yes"]);
	expect(fs.existsSync(from)).toBe(false);
});

test("Undo of a bundle attach drops the moved path after a folder move", () => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const bundle = kit(["plan", "-"], { op: "new-bundle", name: "library", spheres: ["work"] });
	kit(["apply", bundle.id, bundle.effect, "--yes"]);
	const from = path.join(setup.kitFolder.path, "bundles/library"), to = path.join(setup.kitFolder.path, "bundles/shelved");
	const move = f.json<Plan>(["plan", "--from", from, "--to", to]);
	expect(move.refuse).toBeNull();
	expect(f.apply(move, "attached-bundle")).toMatchObject({ outcome: "success", failed: [] });
	const bundles = () => {
		const policy = readSpheresFile(f!.spheres, f!.home);
		return policy.present ? policy.spheres.find(row => row.name === "work")?.bundles ?? [] : [];
	};
	expect(bundles()).toContain(to);
	expect(kit(["undo", bundle.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(bundles()).not.toContain(to);
	expect(bundles()).not.toContain(from);
	expect(fs.existsSync(to)).toBe(false);
});

test.each(["folder rule", "hand placement", "link chain"])("an unrelated open adoption survives a source-only move with a %s", kind => {
	f = fixture();
	const kit = kitCommand(f), other = path.join(f.root, "other"), source = path.join(other, ".agents");
	const item = skill(source, "unrelated"), bytes = fs.readFileSync(item);
	const alias = path.join(f.search, "old-project");
	fs.symlinkSync(f.from, alias);
	put(f.spheres, { version: 2, owner: "tools", spheres: [
		{ name: "work", projects_folder: f.from, ...(kind === "folder rule" && { auto_adds: [{ kind: "folder", value: alias }] }) },
		{ name: "elsewhere", projects_folder: other },
	], ...(kind === "hand placement" && { placements: { [alias]: "elsewhere" } }) });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const adoption = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", adoption.id, adoption.effect, "--yes"]);
	const target = path.join(path.dirname(f.to), "deeper", "app");
	fs.mkdirSync(path.dirname(target));
	const relay = path.join(f.from, "relay"), dependent = path.join(f.from, "via-relay");
	const original = "./" + path.relative(f.from, adoption.kitFolder.path);
	fs.symlinkSync(original, relay);
	fs.symlinkSync("./relay", dependent);
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", target]);
	expect(plan.refuse).toBeNull();
	expect(f.apply(plan, "unrelated-forward")).toMatchObject({ outcome: "success", failed: [] });
	if (kind === "link chain") {
		const back = f.json<Plan>(["plan", "--from", target, "--to", f.from]);
		expect(f.apply(back, "unrelated-back")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(relay)).toBe(original);
		expect(fs.readlinkSync(dependent)).toBe("./relay");
	} else if (kind === "hand placement") {
		expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).placements).toEqual({ [target]: "elsewhere" });
	} else expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).spheres[0].auto_adds[0].value).toBe(target);
	expect(kit(["undo", adoption.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(fs.readFileSync(item)).toEqual(bytes);
});

function beginAdoption(f: Fixture, point?: string) {
	const kit = kitCommand(f);
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const source = path.join(f.from, ".agents"), file = skill(source, "move-adopted"), bytes = fs.readFileSync(file);
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const before = fs.readFileSync(f.spheres);
	const stale = f.plan(), draft: Reply = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"], undefined, point);
	const phase = point ? "pending" : "done";
	expect(f.plan()).toMatchObject({ refuse: "kit_adoption", adoption: { id: draft.id, source, phase } });
	expect(f.apply(stale, "stale-kit")).toMatchObject({ outcome: "refused", refused: "kit_adoption", adoption: { id: draft.id, phase } });
	expect(f.callsCount()).toBe(0);
	return { kit, draft, before, file, bytes };
}

test.each([undefined, "receipt:1"])("A folder move waits for adoption Undo (%s)", point => {
	f = fixture();
	const { kit, draft, file, bytes, before } = beginAdoption(f, point);
	if (point) kit(["recover", draft.id, "put-back", "--yes"]);
	else kit(["undo", draft.id, "--yes"]);
	expect(fs.readFileSync(file)).toEqual(bytes);
	expect(fs.readFileSync(f.spheres)).toEqual(before);
	const next = f.plan();
	expect(next.refuse).toBeNull();
	expect(f.apply(next, "after-Undo")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readFileSync(path.join(f.to, path.relative(f.from, file)))).toEqual(bytes);
});

test.each(["app", "renamed-store"])("A source rename keeps %s loadable on a host without the source", storeName => {
	f = fixture();
	const clone = path.join(f.root, "kit"), store = path.join(clone, "bundles", storeName), kit = kitCommand(f);
	const item = skill(store, "portable-rule"), to = path.join(path.dirname(f.to), "team");
	fs.mkdirSync(path.join(clone, "shelf"));
	if (storeName !== "app") fs.mkdirSync(path.join(clone, "bundles/.attach", storeName), { recursive: true });
	const raw = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.search, bundles: [f.from] }],
		editors: { simul: { kit_folder: clone, adopted_bundles: { [storeName]: { source: f.from, entries: ["skills"] } } } } };
	put(f.spheres, JSON.stringify(raw, null, 2) + "\n");
	kit(["init", "--existing", clone, "--yes"]);
	const original = fs.readFileSync(f.spheres);
	const forward = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	expect(f.apply(forward, "source-name")).toMatchObject({ outcome: "success", failed: [] });
	const view = planStartup({ spheresFile: readSpheresFile(f.spheres, f.home), home: f.home,
		anchors: [f.search], read: () => undefined, refuse: () => null, isDir: p => p !== to && Boolean(fs.statSync(p, { throwIfNoEntry: false })?.isDirectory()),
		pathKey: p => fs.existsSync(p) ? fs.realpathSync(p) : p });
	expect(view.sources.bundles, JSON.stringify({ spheres: view.spheres, warnings: view.warnings, raw: JSON.parse(fs.readFileSync(f.spheres, "utf8")) })).toHaveLength(1);
	const attachment = view.sources.bundles[0].loadPath ?? view.sources.bundles[0].path;
	expect(path.basename(attachment)).toBe("app");
	expect(fs.realpathSync(path.join(attachment, "skills/portable-rule/SKILL.md"))).toBe(item);
	const back = f.json<Plan>(["plan", "--from", to, "--to", f.from]);
	expect(f.apply(back, "return-name")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readFileSync(f.spheres)).toEqual(original);
});

test.each(["ordinary", "after:kit-policy-receipt", "fence:kit"])("A source-only move preserves the attachment and the older init Undo (%s)", point => {
	f = fixture();
	const kit = kitCommand(f);
	const clone = path.join(f.root, "kit"), alias = path.join(f.config, "simul/linked-kit");
	const source = path.join(f.from, "shared"), file = skill(path.join(clone, "bundles/shared"), "cloned");
	const retained = path.join(source, "rules/keep.md");
	put(retained, "Keep these bytes at the source.\n");
	fs.mkdirSync(path.join(clone, "shelf"));
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [source] }],
		editors: { simul: { kit_folder: alias, adopted_bundles: { shared: { source, entries: ["skills"],
			keep_source: true, source_entries: ["rules"] } } } } });
	const init = kit(["plan", "-"], { op: "init-existing", destination: clone });
	kit(["apply", init.id, init.effect, "--yes"]);
	const destination = path.join(f.to, "shared");
	const id = "source-only", plan = f.plan(), fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move");
	if (point !== "ordinary") {
		const crash = f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: point });
		expect(crash.signal).toBe("SIGKILL");
		expect(fs.existsSync(fence)).toBe(true);
		expect(f.json(["status", "--exec-id", id])).toMatchObject({ resume: { state: "blocked" } });
		if (point === "fence:kit") {
			expect(f.json(["seal", "--exec-id", id])).toMatchObject({ journal: { outcome: "refused" }, resume: { state: "blocked" } });
			expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "refused", resume: { state: "allowed" } });
			expect(fs.existsSync(fence)).toBe(false);
			expect(fs.existsSync(destination)).toBe(false);
			expect(f.callsCount()).toBe(0);
		} else {
			const bytes = fs.readFileSync(f.spheres);
			expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
			expect(fs.readFileSync(f.spheres)).toEqual(bytes);
			expect(fs.existsSync(fence)).toBe(false);
			expect(f.callsCount()).toBe(1);
		}
	}
	if (point !== "after:kit-policy-receipt")
		expect(f.apply(plan, "source-complete")).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
	const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	expect(policy.editors.simul.kit_folder).toBe(alias);
	expect(policy.spheres[0].bundles).toEqual([destination]);
	expect(policy.editors.simul.adopted_bundles.shared.source).toBe(destination);
	expect(fs.realpathSync(path.join(destination, "skills/cloned/SKILL.md"))).toBe(file);
	kit(["undo", init.id, "--yes"]);
	expect(fs.existsSync(path.join(destination, "skills"))).toBe(false);
	expect(fs.existsSync(alias)).toBe(false);
	expect(fs.readFileSync(path.join(destination, "rules/keep.md"), "utf8")).toBe("Keep these bytes at the source.\n");
	expect(fs.readFileSync(file, "utf8")).toContain("name: cloned");
});

// The link-first case makes two extra Retry calls and verifies a saved failure.
for (const scenario of ["ordinary", "interrupted", "conflict", "conflict after receipt", "parent replaced", "missing", "permission", "loop", "dependent permission",
	"foreign active fence", "foreign completed fence", "refused rollback", "refused replaced store", "refused link first", "refused provider first", "refused together", "refused neither", "refused crash between"])
test(`settles an outside relay before restoring its dependent Kit link (${scenario})`, () => {
	f = fixture();
	const kit = kitCommand(f), clone = path.join(f.root, "kit"), source = path.join(f.from, ".agents");
	const stored = skill(path.join(clone, "bundles/shared"), "relayed");
	fs.mkdirSync(source);
	fs.mkdirSync(path.join(clone, "shelf"));
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [source] }],
		editors: { simul: { kit_folder: clone, adopted_bundles: { shared: { source, entries: ["skills"], keep_source: true } } } } });
	const init = kit(["plan", "-"], { op: "init-existing", destination: clone });
	kit(["apply", init.id, init.effect, "--yes"]);
	const relay = path.join(f.search, "relay"), dependent = path.join(f.from, "via-relay");
	const originalRelay = path.join(source, "skills"), original = path.relative(f.from, relay);
	fs.symlinkSync(originalRelay, relay);
	fs.symlinkSync(original, dependent);
	const to = path.join(path.dirname(f.to), "deeper", "app");
	fs.mkdirSync(path.dirname(to));
	const events = path.join(f.root, "provider-events");
	const conflict = scenario !== "ordinary" && scenario !== "interrupted";
	if (conflict) put(path.join(f.config, "simul/layers/independent"), `#!${process.execPath}
import { appendFileSync } from "node:fs";
const { move } = JSON.parse(await Bun.stdin.text());
if (!move) console.log(JSON.stringify({ simul_layer: 3, label: "Independent", moves: true }));
else {
  if (move.phase !== "plan") appendFileSync(${JSON.stringify(events)}, move.phase + "\\n");
  if (move.phase === "release" && process.env.KEEP_HELD) process.exit(7);
  const moveReply = move.phase === "plan" ? { changes: [], manual: [], holds: true, refuse: null }
    : move.phase === "prepare" ? { held: true } : { released: true };
  console.log(JSON.stringify({ simul_layer: 4, move: moveReply }));
}`, 0o755);
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	const overlapping = scenario.startsWith("foreign ");
	const forward = f.apply(plan, "relay-forward", overlapping ? { KEEP_HELD: "yes" } : {});
	expect(forward).toMatchObject({ outcome: "success", failed: overlapping ? [{ id: "release:independent" }] : [] });
	const back = f.json<Plan>(["plan", "--from", to, "--to", f.from]), id = "relay-back";
	const exact = back.changes.find(row => row.kind === "link" && row.path === path.join(to, "via-relay"));
	expect(exact?.kind === "link" && exact.desired).toBe(original);
	if (overlapping) {
		const point = scenario === "foreign active fence" ? "fence:kit" : "after:kit-policy-receipt";
		const parked = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: point });
		expect(parked.signal, parked.stderr).toBe("SIGKILL");
		const fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move"), owner = path.join(f.moves, `${id}.json`);
		const bytes = fs.readFileSync(fence), receipt = fs.readFileSync(owner), policy = fs.readFileSync(f.spheres), calls = f.callsCount();
		expect(JSON.parse(bytes.toString()).file).toBe(owner);
		const older = f.json(["apply", "--exec-id", "relay-forward", "--only", "release:independent"]);
		expect(older).toMatchObject({ outcome: "success", failed: [], done: expect.arrayContaining(["release:independent"]),
			resume: { state: "blocked", reasons: [{ id: "fence" }] } });
		expect(fs.readFileSync(fence)).toEqual(bytes);
		expect(fs.readFileSync(owner)).toEqual(receipt);
		expect(fs.readFileSync(f.spheres)).toEqual(policy);
		expect(f.callsCount()).toBe(calls);
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: point === "fence:kit" ? "refused" : "success", resume: { state: "allowed" } });
		expect(fs.existsSync(fence)).toBe(false);
		expect(f.json(["status", "--exec-id", "relay-forward"])).toMatchObject({ resume: { state: "allowed" } });
		return;
	}
	if (scenario.startsWith("refused")) {
		put(events);
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { MOVE_OUTCOME: "refused", SIMUL_MOVE_TEST_CRASH: "after:omp" });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		const affected = path.join(to, "via-relay"), blockedId = `link:${affected}`, staged = fs.readlinkSync(affected);
		const fence = path.join(f.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move");
		fs.unlinkSync(affected);
		fs.symlinkSync("new-editor-target", affected);
		type Answer = { resume: { state: string; reasons?: { id: string; why: string }[] } };
		const verdict = (answer: Answer, reasons: string[]) => {
			expect(answer.resume?.state).toBe(reasons.length ? "blocked" : "allowed");
			expect(answer.resume.reasons?.map(row => row.id).sort() ?? []).toEqual(reasons.sort());
		};
		const release = "release:independent", hold = scenario !== "refused rollback";
		const status = () => f!.json<Answer>(["status", "--exec-id", id]);
		const recover = () => f!.json<Journal & Answer>(["recover", "--exec-id", id], undefined, { KEEP_HELD: hold ? "yes" : undefined });
		const retry = () => f!.json<Answer>(["apply", "--exec-id", id, "--only", release, "--request", "release-again"]);
		const before = status();
		verdict(before, ["rollback", release, "fence"]);
		for (let attempt = 0; attempt < 2; attempt++) {
			const result = f.json<Journal & Answer>(["recover", "--exec-id", id, "--request", `rollback-${attempt}`], undefined, { KEEP_HELD: hold ? "yes" : undefined });
			expect(result).toMatchObject({ outcome: "refused", kit_bridge: { relayBlocked: blockedId } });
			expect(result.failed.find(row => row.id === blockedId)?.why).toContain(affected);
			expect(status()).toMatchObject({ journal: { repairs: { [`rollback-${attempt}`]: { op: "rollback-retry", why: expect.stringContaining(affected) } } } });
			verdict(result, hold ? [release] : []);
			verdict(status(), hold ? [release] : []);
			expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
			expect(fs.readlinkSync(affected)).toBe("new-editor-target");
			expect(fs.existsSync(fence)).toBe(true);
		}
		if (scenario === "refused replaced store") {
			const saved = clone + "-original", moveFile = path.join(f.moves, id + ".json");
			const why = `The Kit move bridge changed: ${clone}`;
			fs.renameSync(clone, saved); fs.mkdirSync(clone); put(path.join(clone, "keep"), "not the original");
			for (const [token, args, scope] of [
				["kit-check", ["recover"], { op: "rollback-retry" }],
				["release-check", ["apply", "--only", release], { op: "retry", change: release }],
			] as const) {
				const command = [...args, "--exec-id", id, "--request", token];
				withJournal({ dir: path.dirname(fence) }, () => { f!.cmd(command); }, moveFile);
				expect(f.json<{ journal: Journal }>(["status", "--exec-id", id]).journal.repairs?.[token]).toBeUndefined();
				f.cmd(command); // Discard the worker's reply.
				expect(status()).toMatchObject({ journal: { repairs: { [token]: { ...scope, why } } } });
			}
			expect(fs.readFileSync(path.join(clone, "keep"), "utf8")).toBe("not the original");
			fs.renameSync(clone, clone + "-replacement"); fs.renameSync(saved, clone);
			expect(f.json(["recover", "--exec-id", id, "--request", "kit-check"])).toMatchObject({ repairs: { "kit-check": { why } } });
			expect(f.json(["apply", "--exec-id", id, "--only", release, "--request", "release-check"])).toMatchObject({ repairs: { "release-check": { why } } });
			expect(fs.readlinkSync(affected)).toBe("new-editor-target");
			expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
			fs.unlinkSync(affected); fs.symlinkSync(staged, affected);
			expect(f.json(["recover", "--exec-id", id, "--request", "new-check"])).toMatchObject({ kit_bridge: { done: true },
				repairs: { "new-check": { op: "rollback-retry" }, "kit-check": { why } } });
			verdict(retry(), []);
			expect(f.callsCount()).toBe(2);
			return;
		}
		if (scenario === "refused neither") {
			const contents = fs.readFileSync(fence);
			fs.unlinkSync(fence);
			verdict(status(), ["fence", release]);
			put(fence, { ...JSON.parse(contents.toString()), file: path.join(f.moves, "other.json") });
			verdict(status(), ["fence", release]);
			fs.writeFileSync(fence, contents);
			return;
		}
		if (!hold) {
			const original = fs.readFileSync(fence), saved = JSON.parse(original.toString());
			for (const policy of [{ ...saved.policy, from: f.from }, { ...saved.policy, before: {} }]) {
				put(fence, { ...saved, policy });
				verdict(status(), ["fence"]);
			}
			fs.writeFileSync(fence, original);
			verdict(status(), []);
		}
		if (scenario === "refused provider first") verdict(retry(), []);
		fs.unlinkSync(affected);
		if (!exact || exact.kind !== "link") throw new Error("Missing planned link");
		expect(staged).not.toBe(exact.expected);
		fs.symlinkSync(exact.expected, affected);
		if (scenario === "refused together") verdict(retry(), []);
		let result = recover();
		if (scenario === "refused link first" || scenario === "refused crash between") {
			verdict(result, [release]);
			verdict(status(), [release]);
			if (scenario === "refused link first") {
				const command = ["apply", "--exec-id", id, "--only", release, "--request", "release-fails"];
				f.json(command, undefined, { KEEP_HELD: "yes" });
				const first = fs.readFileSync(events, "utf8");
				f.json(command);
				expect(fs.readFileSync(events, "utf8")).toBe(first);
				expect(status()).toMatchObject({ journal: { repairs: { "release-fails": { op: "retry", change: release, why: expect.any(String) } } } });
			}
			if (scenario === "refused crash between") {
				const crash = f.cmd(["apply", "--exec-id", id, "--only", release], undefined, { SIMUL_MOVE_TEST_CRASH: `after:${release}` });
				expect(crash.signal).toBe("SIGKILL");
				verdict(status(), [release]);
				verdict(f.json<Answer>(["recover", "--exec-id", id]), []);
			} else verdict(retry(), []);
			result = recover();
		}
		verdict(result, []);
		expect(result).toMatchObject({ outcome: "refused", failed: [], kit_bridge: { done: true } });
		expect(result.done).not.toContain(blockedId);
		expect(fs.readlinkSync(affected)).toBe(exact.expected);
		expect(fs.realpathSync(path.join(affected, "relayed/SKILL.md"))).toBe(stored);
		expect(fs.existsSync(fence)).toBe(false);
		const releases = scenario === "refused crash between" || scenario === "refused link first" ? 3 : hold ? 2 : 1;
		expect(fs.readFileSync(events, "utf8")).toBe("prepare\n" + "release\n".repeat(releases));
		expect(f.callsCount()).toBe(2); // The forward move and the refused move.
		return;
	}
	if (conflict) {
		put(events);
		const crash = scenario === "conflict after receipt" ? "after:kit-relay-receipt" : "after:omp";
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: crash });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		const before = fs.readlinkSync(relay), blocked = scenario === "dependent permission" ? dependent : relay;
		let restore: () => void, reason: string;
		if (scenario === "parent replaced") {
			const saved = path.join(f.root, "saved-search"), elsewhere = path.join(f.root, "elsewhere");
			fs.mkdirSync(elsewhere);
			fs.renameSync(f.search, saved);
			fs.symlinkSync(elsewhere, f.search);
			restore = () => { fs.unlinkSync(f!.search); fs.renameSync(saved, f!.search); };
			reason = "no longer names the planned folder";
		} else if (scenario.endsWith("permission")) {
			const parent = path.dirname(blocked), mode = fs.statSync(parent).mode & 0o777;
			fs.chmodSync(parent, mode & ~0o222);
			restore = () => fs.chmodSync(parent, mode);
			reason = "EACCES";
		} else {
			fs.unlinkSync(relay);
			const alternative = scenario === "loop" ? path.basename(relay) : path.join(f.root, "elsewhere");
			if (scenario !== "missing") fs.symlinkSync(alternative, relay);
			restore = () => { if (scenario !== "missing") fs.unlinkSync(relay); fs.symlinkSync(before, relay); };
			reason = scenario === "missing" ? "is not the planned symbolic link"
				: scenario === "conflict after receipt" ? "changed after its repair" : "changed since the plan";
		}
		try {
			const first = f.json<{ outcome: string; done: string[]; failed: { id: string; why: string }[] }>(["recover", "--exec-id", id]);
			expect(first.outcome).toBe("success");
			expect(first.done).toContain("release:independent");
			const failedId = `link:${blocked === dependent ? path.join(to, "via-relay") : blocked}`;
			expect(first.failed.find(row => row.id === failedId)?.why).toContain(reason);
			expect(first.failed.some(row => row.id === "spheres" && row.why.includes(blocked))).toBe(true);
			expect(fs.realpathSync(path.join(dependent, "relayed/SKILL.md"))).toBe(stored);
			expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: first.failed });
			expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
		} finally { restore(); }
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readFileSync(events, "utf8")).toBe("prepare\nrelease\n");
	} else if (scenario === "interrupted") {
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], back, { SIMUL_MOVE_TEST_CRASH: `after:link:${relay}` });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	} else expect(f.apply(back, id)).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(relay)).toBe(originalRelay);
	expect(fs.readlinkSync(dependent)).toBe(original);
	expect(fs.realpathSync(path.join(dependent, "relayed/SKILL.md"))).toBe(stored);
}, scenario === "refused link first" ? 12000 : undefined);

test.each(["simul edit", "shell writer"])("%s waits for an interrupted policy and receipt repair", writer => {
	f = fixture();
	const kit = kitCommand(f);
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const plan = f.plan(), id = "policy-fence";
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "published:kit-policy" }).signal).toBe("SIGKILL");
	const policy = fs.readFileSync(f.spheres), after = JSON.parse(policy.toString());
	after.user_note = "This came from a different editor";
	const tmp = path.join(f.root, "new-policy"), editor = path.join(f.bin, "write-policy");
	fs.mkdirSync(path.join(f.home, ".bun/bin"), { recursive: true });
	fs.symlinkSync(process.execPath, path.join(f.home, ".bun/bin/bun"));
	put(editor, `#!/bin/sh\ncat '${tmp}' > \"$1\"\n`, 0o700);
	function writePolicy() {
		put(tmp, after);
		return writer === "simul edit" ? Bun.spawnSync([process.execPath, cli, "edit"], { env: { ...f!.env, EDITOR: editor, VISUAL: editor } })
			: Bun.spawnSync(["/bin/sh", path.join(import.meta.dir, "../tools/spheres-write.sh"), f!.spheres, `${f!.spheres}.lock`, tmp, "present"],
				{ env: f!.env, stdin: policy });
	}
	const blocked = writePolicy();
	expect(blocked.success).toBe(false);
	expect(blocked.stdout.toString() + blocked.stderr.toString()).toContain(id);
	expect(fs.readFileSync(f.spheres)).toEqual(policy);
	expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	expect(writePolicy().success).toBe(true);
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).user_note).toBe(after.user_note);
});

test.each(["success", "wrong"])("The Kit move worker records native %s after its caller dies", async outcome => {
	const d = f = fixture(), kit = kitCommand(d);
	kit(["consent", "grant", "-", "--yes"], { target: d.from });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const plan = d.plan(), id = "worker-owns-receipt", ready = path.join(d.root, "ready"), release = path.join(d.root, "release");
	const child = Bun.spawn([process.execPath, cli, "move", "apply", "--plan", "-", "--exec-id", id, "--json"], {
		env: { ...d.env, MOVE_READY: ready, MOVE_RELEASE: release, MOVE_OUTCOME: outcome }, stdin: new Blob([JSON.stringify(plan)]), stdout: "pipe", stderr: "pipe",
	});
	try {
		// Wait for the real native child and then for its inherited leases.
		const deadline = performance.now() + 4000;
		while (!fs.existsSync(ready) && performance.now() < deadline) await Bun.sleep(10);
		expect(fs.existsSync(ready)).toBe(true);
		child.kill("SIGKILL");
		await child.exited;
		expect(d.json(["recover", "--exec-id", id])).toMatchObject({ busy: true });
		put(release);
		let status;
		do { await Bun.sleep(10); status = d.json<{ live: boolean; journal: Journal }>(["status", "--exec-id", id]); }
		while (status.live && performance.now() < deadline);
		expect(status.live).toBe(false);
		// Both outcomes have the same destination inode. Only the native success
		// receipt proves that omp finished migrating its sessions.
		expect(fs.statSync(d.to).ino.toString()).toBe(plan.source!.ino);
		expect(status.journal.outcome).toBe(outcome === "success" ? "success" : "unknown");
		if (outcome === "success") {
			expect(d.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
			kit(["undo", setup.id, "--yes"]);
			expect(fs.existsSync(d.spheres)).toBe(false);
		} else expect(d.apply(plan, id).outcome).toBe("unknown");
		expect(d.callsCount()).toBe(1);
	} finally { put(release); await child.exited; }
}, 8000);

const ompVersion = installedOmpVersion(import.meta.dir);
const sdk = ompVersion && matchingSdk(import.meta.dir, ompVersion,
	process.env.SIMUL_TEST_OMP_SDK_DIR ?? path.join(import.meta.dir, "../src/kit/discovery-sdk"));
test.skipIf(!sdk || !isolatedCommand([process.execPath])).each(["original", "copy"])("Done keeps an unproved %s and closes the adoption", changed => {
	const d = f = fixture(), cached = path.join(d.env.XDG_STATE_HOME, "simul/kit-sdk", ompVersion!);
	fs.mkdirSync(path.dirname(cached), { recursive: true });
	fs.symlinkSync(sdk!, cached);
	const { kit, draft, file, bytes } = beginAdoption(d);
	const hold = draft.steps.find(step => step.type === "hold-original" && step.paths[0] === path.join(d.from, ".agents/skills"))!;
	const held = hold.paths[1], copy = path.dirname(path.dirname(fs.realpathSync(file)));
	const outside = path.join(d.root, "editor-note"), late = path.join(changed === "original" ? held : copy, "late-save");
	put(outside, "saved outside the bundle");
	fs.symlinkSync(outside, late);
	const answer = kit(["done", draft.id, "--project", d.from, "--yes"]);
	expect(answer).toMatchObject({ closed: true, kept: [held] });
	expect(fs.readFileSync(path.join(held, "move-adopted/SKILL.md"))).toEqual(bytes);
	expect(fs.readlinkSync(late)).toBe(outside);
	expect(fs.readFileSync(outside, "utf8")).toBe("saved outside the bundle");
	expect(kit(["recover", draft.id])).toMatchObject({ closed: true, kept: [held] });
	expect(d.plan().refuse).toBeNull();
}, 20_000);

test.skipIf(!sdk || !isolatedCommand([process.execPath])).each(["Done", "checked Done", "project check", "reach scan"])("%s does not use a policy replaced before cleanup acquires the lock", action => {
	const d = f = fixture(), kit = kitCommand(d), source = path.join(d.search, "shared");
	const cached = path.join(d.env.XDG_STATE_HOME, "simul/kit-sdk", ompVersion!);
	fs.mkdirSync(path.dirname(cached), { recursive: true });
	fs.symlinkSync(sdk!, cached);
	const item = skill(source, "last-attachment"), bytes = fs.readFileSync(item);
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from, bundles: [source] }] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	const project = ["discover", "--sphere", "work", "--project", d.from];
	const done = ["done", draft.id, "--project", d.from, "--yes"];
	if (action === "checked Done") expect(kit(project).bundles).toContain(draft.kitFolder.path);
	const held = draft.steps.find((step: { type: string }) => step.type === "hold-original").paths[1];
	const receipt = path.join(d.env.XDG_STATE_HOME, "simul/kit-journal", `${draft.id}.json`);
	const before = fs.readFileSync(receipt), policy = fs.readFileSync(d.spheres, "utf8"), without = JSON.parse(policy);
	without.spheres[0].bundles = [];
	const next = path.join(d.root, "edited.json"), editor = path.join(d.bin, "edit-policy");
	put(next, without); put(editor, '#!/bin/sh\ncat "$KIT_EDITED_POLICY" > "$1"\n', 0o700);
	const env = { ...d.env, EDITOR: editor, VISUAL: editor, KIT_EDITED_POLICY: next };
	const script = path.join(d.root, "schedule-edit.ts");
	// Let an ordinary writer take the lock after real discovery, immediately before the cleanup lock.
	put(script, `const spawn = Bun.spawnSync.bind(Bun); let edited = false;
		Bun.spawnSync = (args, options) => {
			if (!edited && args[2] === "--lock" && args[3] === ${JSON.stringify(`${d.spheres}.lock`)}) {
				edited = true;
				const out = spawn([process.execPath, ${JSON.stringify(cli)}, "edit"]);
				if (!out.success) throw new Error(out.stderr.toString());
			}
			return spawn(args, options);
		};`);
	const args = action === "project check" ? project : action === "reach scan" ? ["scan", "--reach"] : done;
	const run = Bun.spawnSync([process.execPath, "--preload", script, cli, "kit", ...args, "--json"], { env });
	const result = JSON.parse(run.stdout.toString());
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).spheres[0].bundles).toEqual([]);
	if (args === done) expect(result).toMatchObject({ closed: false, refused: expect.stringMatching(/spheres file changed/i) });
	else expect(result.notices).toContainEqual(expect.objectContaining({ message: expect.stringMatching(/spheres file changed/i) }));
	expect(fs.readFileSync(receipt)).toEqual(before);
	if (action !== "checked Done") expect(fs.readFileSync(path.join(held, "last-attachment/SKILL.md"))).toEqual(bytes);
	expect(fs.readFileSync(item)).toEqual(bytes);
	if (action === "Done") {
		expect(() => kit(done)).toThrow(/No checked project/);
		put(next, policy);
		expect(Bun.spawnSync([process.execPath, cli, "edit"], { env }).success).toBe(true);
		expect(kit(done).closed).toBe(true);
		expect(fs.existsSync(held)).toBe(false);
	}
}, 25_000);

test.skipIf(!sdk || !isolatedCommand([process.execPath]))("Done rechecks a nested project that gets the adoption through a marker", () => {
	const d = f = fixture(), kit = kitCommand(d), source = path.join(d.from, "shared"), project = path.join(d.from, "project");
	const cached = path.join(d.env.XDG_STATE_HOME, "simul/kit-sdk", ompVersion!);
	fs.mkdirSync(path.dirname(cached), { recursive: true });
	fs.symlinkSync(sdk!, cached);
	put(path.join(project, ".get-kit"), "yes");
	skill(source, "marker-only");
	put(d.spheres, { version: 2, owner: "tools", spheres: [
		{ name: "other", projects_folder: d.search },
		{ name: "marked", auto_adds: [{ kind: "marker", value: ".get-kit" }], bundles: [source] },
	] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	expect(d.plan().refuse).toBe("kit_adoption");
	expect(() => kit(["done", draft.id, "--yes"])).toThrow(/No checked project/);
	const report = kit(["discover", "--sphere", "marked", "--project", project]);
	expect(report.status).toBe("checked");
	expect(report.bundles).toContain(draft.kitFolder.path);
	fs.unlinkSync(path.join(project, ".get-kit"));
	expect(() => kit(["done", draft.id, "--yes"])).toThrow(/No checked project/);
	put(path.join(project, ".get-kit"), "yes");
	expect(kit(["done", draft.id, "--yes"])).toMatchObject({ closed: true });
	expect(d.plan().refuse).toBeNull();
}, 25_000);

test.skipIf(!sdk || !isolatedCommand([process.execPath]))("Done starts at the moving project and resumes slow reach checks across CLI processes", () => {
	const d = f = fixture(), kit = kitCommand(d), source = path.join(d.from, "shared");
	const cached = path.join(d.env.XDG_STATE_HOME, "simul/kit-sdk", ompVersion!);
	fs.mkdirSync(path.dirname(cached), { recursive: true });
	fs.symlinkSync(sdk!, cached);
	const folders = Array.from({ length: 11 }, (_, i) => path.join(d.root, `project-${String(i).padStart(2, "0")}`));
	for (const folder of folders) fs.mkdirSync(folder);
	const witness = folders.at(-1)!;
	skill(source, "last-project");
	put(d.spheres, { version: 2, owner: "tools", spheres: folders.map((folder, i) => ({
		name: `sphere-${i}`, projects_folder: folder, ...(folder === witness && { bundles: [source] }),
	})) });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	const trace = path.join(d.root, "checked"), clock = path.join(d.root, "clock.ts");
	// Real workers and policy; only their charge against the command deadline changes.
	put(clock, `import { appendFileSync } from "node:fs";
		const spawn = Bun.spawn.bind(Bun), now = performance.now.bind(performance); let spent = 0;
		performance.now = () => now() + spent;
		Bun.spawn = (cmd, opts) => {
			const child = spawn(cmd, opts);
			if (cmd.some(arg => arg.endsWith("/discovery-worker.ts"))) {
				appendFileSync(${JSON.stringify(trace)}, opts.cwd + "\\n");
				child.exited.then(() => { spent += 6000; });
			}
			return child;
		};`);
	let request = 0;
	const done = (crash?: string) => {
		const run = Bun.spawnSync([process.execPath, "--preload", clock, cli, "kit", "done", draft.id, "--yes", "--project", d.from, "--request", `check-${++request}`, "--json"],
			{ env: { ...d.env, SIMUL_KIT_TEST_CRASH: crash } });
		if (crash) { expect(run.signalCode).toBe("SIGKILL"); return; }
		return JSON.parse(run.stdout.toString());
	};
	done("reach-progress");
	expect(kit(["recover", draft.id]).remaining).toBeGreaterThan(0);
	let reply = done();
	expect(reply.remaining).toBeGreaterThan(0);
	expect(reply.closed).toBe(false);
	expect(kit(["recover", draft.id, "--status"])).toMatchObject({ id: draft.id, phase: "done", remaining: reply.remaining,
		adoptionRefusals: { "check-2": { choice: "done", why: reply.refused } } });
	expect(fs.readFileSync(trace, "utf8").split("\n")[0]).toBe(d.from);
	while (!reply.closed) {
		const before = reply.remaining;
		expect(d.plan()).toMatchObject({ refuse: "kit_adoption", adoption: { id: draft.id, remaining: before } });
		reply = done();
		if (!reply.closed) expect(reply.remaining).toBeLessThan(before);
	}
	const visited = fs.readFileSync(trace, "utf8").trim().split("\n");
	expect(new Set(visited).size).toBe(visited.length);
	expect(visited).toContain(witness);
	expect(kit(["recover", draft.id]).closed).toBe(true);
	expect(kit(["recover", draft.id, "--status"])).toMatchObject({ id: draft.id, op: "adopt-bundle", closed: true });
	expect(d.plan().refuse).toBeNull();
}, 50_000);

test.skipIf(!sdk || !isolatedCommand([process.execPath])).each(["done", "undo"])("A reach scan keeps the move blocked until %s", op => {
	f = fixture();
	const cached = path.join(f.env.XDG_STATE_HOME, "simul/kit-sdk", ompVersion!);
	fs.mkdirSync(path.dirname(cached), { recursive: true });
	fs.symlinkSync(sdk!, cached);
	const { kit, draft, file, bytes } = beginAdoption(f);
	const holds = draft.steps.filter(step => step.type === "hold-original");
	expect(kit(["scan", "--reach"]).closedAdoptions).not.toContain(draft.id);
	expect(f.plan()).toMatchObject({ refuse: "kit_adoption", adoption: { id: draft.id, phase: "done" } });
	if (op === "done") {
		expect(kit(["done", draft.id, "--yes"])).toMatchObject({ id: draft.id, closed: true, kept: [] });
		expect(kit(["scan", "--reach"]).closedAdoptions).toContain(draft.id);
	} else {
		expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
		for (const step of holds) expect(fs.existsSync(step.paths[1])).toBe(false);
	}
	const next = f.plan();
	expect(next.refuse).toBeNull();
	expect(f.apply(next, "after-reach")).toMatchObject({ outcome: "success", failed: [] });
	const moved = path.join(f.to, path.relative(f.from, file));
	expect(fs.readFileSync(moved)).toEqual(bytes);
	expect(fs.realpathSync(moved)).toBe(op === "done" ? path.join(f.config, "simul/kit/bundles/work/skills/move-adopted/SKILL.md") : moved);
}, 15_000);

test("edit discovery visits every folder and uses Git records for all three worktree layouts", () => {
	f = fixture();
	const hidden = path.join(f.from, "Cache"), nested = path.join(hidden, "nested");
	const stay = path.join(f.root, "outside"), wt = path.join(stay, "from-root"), wtNested = path.join(stay, "from-nested");
	const external = path.join(stay, "primary"), incoming = path.join(hidden, "incoming");
	repo(f.from);
	repo(nested);
	repo(external);
	git(f.from, "worktree", "add", "-qb", "from-root", wt);
	git(nested, "worktree", "add", "-qb", "from-nested", wtNested);
	git(external, "worktree", "add", "-qb", "incoming", incoming);
	const link = path.join(f.search, "Cache", "external-link"), internal = path.join(hidden, "internal-link");
	fs.mkdirSync(path.dirname(link), { recursive: true });
	for (const file of [link, internal]) fs.symlinkSync(f.from, file);
	// Exercise the records even when Git's list omits all linked checkouts.
	put(path.join(f.bin, "git"), `#!/bin/sh
if [ "$1" = worktree ] && [ "$2" = list ]; then
	printf 'worktree %s\\000\\000' "$(pwd -P)"
	exit 0
fi
exec "$MOVE_REAL_GIT" "$@"
`, 0o755);
	const p = f.plan([], { MOVE_REAL_GIT: Bun.which("git")! });
	expect(p).toMatchObject({ refuse: null, changes_complete: true });
	expect(p.changes.filter(c => c.kind === "worktree").map(c => c.path)).toEqual([incoming, wtNested, wt].sort());
	expect(p.changes.filter(c => c.kind === "link").map(c => c.path)).toEqual([link, internal].sort());
	expect(f.apply(p)).toMatchObject({ outcome: "success", failed: [] });
	expect(git(wt, "rev-parse", "--path-format=absolute", "--git-common-dir")).toBe(path.join(f.to, ".git"));
	expect(git(wtNested, "rev-parse", "--path-format=absolute", "--git-common-dir")).toBe(path.join(f.to, "Cache/nested/.git"));
	const moved = path.join(f.to, "Cache/incoming");
	expect(git(moved, "rev-parse", "--show-toplevel")).toBe(moved);
	expect(git(external, "worktree", "list", "--porcelain")).toContain(`worktree ${moved}`);
	expect(fs.realpathSync(link)).toBe(f.to);
	expect(fs.realpathSync(path.join(f.to, "Cache/internal-link"))).toBe(f.to);
});

for (const point of ["before:omp", "after:omp", "before:wt", "after:gitfile", "after:wt", "before:link", "after:link",
	"before:remote", "after:remote", "after:lock", "after:publish", "before:spheres", "after:spheres"]) {
	test(`crash and resume ${point}`, () => {
		f = fixture();
		const d = changesFixture(f), p = f.plan([d.other]);
		const [when, kind] = point.split(":");
		const name = kind === "omp" || kind === "spheres" ? kind : kind === "gitfile" ? `wt:${d.wt}:gitfile`
			: kind === "lock" || kind === "publish" ? `remote:${d.other}:origin:fetch:${kind}`
			: p.changes.find(c => c.id.startsWith(`${kind}:`))!.id;
		const crash = f.cmd(["apply", "--plan", "-", "--exec-id", "crash"], p, { SIMUL_MOVE_TEST_CRASH: `${when}:${name}` });
		expect(crash.signal).toBe("SIGKILL");
		const status = f.json<{ journal: Journal; live: boolean }>(["status", "--exec-id", "crash"]);
		expect(status.live).toBe(false);
		if (point === "before:omp") expect(status.journal.outcome).toBe("pending");
		else {
			expect(status.journal.outcome).toBe("success");
			expect(status.journal.failed.length).toBeGreaterThan(0);
		}
		const out = f.apply(p, "crash");
		expect(out.failed).toEqual([]);
		expect(out.done).toEqual(p.changes.map(c => c.id));
		assertChanges(f, d);
		expect(f.callsCount()).toBe(1);
	});
}

test.each(["before-launch:omp", "after-side-effect:omp"])("Recover resolves an unconfirmed omp intent at %s from disk evidence", (point) => {
	f = fixture();
	const p = f.plan(), r = f.cmd(["apply", "--plan", "-", "--exec-id", "uncertain"], p, { SIMUL_MOVE_TEST_CRASH: point });
	expect(r.signal).toBe("SIGKILL");
	expect(f.json<{ journal: Journal; live: boolean }>(["status", "--exec-id", "uncertain"]).journal.outcome).toBe("unknown");
	expect(f.apply(p, "uncertain").outcome).toBe("unknown");
	const recovered = f.json<Journal>(["recover", "--exec-id", "uncertain"]);
	if (point === "before-launch:omp") {
		expect(recovered).toMatchObject({ outcome: "refused", moved: false, done: [], refused: "The move stopped before the folder moved" });
		expect(fs.existsSync(f.from)).toBe(true);
		expect(fs.existsSync(f.to)).toBe(false);
	} else {
		expect(recovered).toMatchObject({ outcome: "unknown", moved: false, recovery: { state: "missing" } });
	}
	expect(f.callsCount()).toBe(point.startsWith("before") ? 0 : 1);
});

test("a surviving omp helper holds both the moves lock and the spheres file lock", async () => {
	const d = f = fixture(), ready = path.join(d.root, "ready"), release = path.join(d.root, "release");
	put(d.spheres, { version: 2, owner: "tools", spheres: [] });
	const p = d.plan();
	function editPolicy() {
		return updateSpheresFile(d.spheres, raw => ({ ...raw, editors: { test: true } }), { timeoutMs: 100 });
	}
	const earlier = path.join(d.root, "earlier"), moved = path.join(d.root, "earlier-destination");
	fs.mkdirSync(earlier);
	const done = d.json<Plan>(["plan", "--from", earlier, "--to", moved]);
	expect(d.apply(done, "completed").outcome).toBe("success");
	const running = Bun.spawn([process.execPath, cli, "move", "apply", "--plan", "-", "--exec-id", "active", "--json"], {
		env: { ...d.env, MOVE_READY: ready, MOVE_RELEASE: release }, stdin: new Blob([JSON.stringify(p)]), stdout: "pipe", stderr: "pipe",
	});
	try {
		// The subprocess holds the lock until its fixture receives release. Wait for that real handoff.
		const deadline = performance.now() + 3500;
		while (!fs.existsSync(ready) && running.exitCode === null && running.signalCode === null && performance.now() < deadline)
			await Bun.sleep(10);
		if (!fs.existsSync(ready)) {
			running.kill("SIGKILL");
			const stderr = await new Response(running.stderr).text();
			throw new Error(`The running test executor did not reach its gate: ${stderr}`);
		}
		const check = () => d.json<{ journal: Journal; live: boolean }>(["status", "--exec-id", "active"]);
		expect(check()).toMatchObject({ live: true, journal: { outcome: "pending", pid: running.pid } });
		expect(editPolicy).toThrow(/locked by process/);
		expect(d.apply(p, "second").refused).toBe("moves_locked");
		running.kill("SIGKILL");
		await running.exited;
		expect(check().live).toBe(true);
		expect(editPolicy).toThrow(/locked by process/);
		expect(d.apply(p, "second").refused).toBe("moves_locked");
		expect(d.json(["recover", "--exec-id", "completed"])).toMatchObject({ version: 1, exec_id: "completed", busy: true, resume: { state: "blocked" } });
		put(release);
		for (let i = 0; i < 60 && check().live; i++) await Bun.sleep(10);
		expect(check()).toMatchObject({ live: false, journal: { outcome: "unknown" } });
		expect(editPolicy().editors).toEqual({ test: true });
		expect(fs.existsSync(d.to)).toBe(true);
		expect(d.callsCount()).toBe(2);
	} finally {
		if (!fs.existsSync(release)) put(release);
		await running.exited;
	}
}, 8000);

test("omp confirmation preserves whitespace in the destination name", () => {
	f = fixture();
	const to = `${f.to} `;
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	expect(f.apply(plan)).toMatchObject({ outcome: "success", to });
	expect(fs.existsSync(to)).toBe(true);
});

test("check clears fixed evidence and reports current stale references at the new path", () => {
	f = fixture();
	const { dockerData } = manualFixture(f);
	const ref = path.join(f.from, "settings.json");
	put(ref, f.from);
	const p = f.plan();
	expect(f.apply(p).outcome).toBe("success");
	const check = () => f!.json<{ manual: Manual[]; found: Hit[]; searched: Search }>(["check", "--plan", "-"], p, moveClock());
	expect(check().found).toEqual([{ file: path.join(f.to, "settings.json"), lines: 1 }]);
	expect(check().manual.map(m => m.kind)).toEqual(p.manual.map(m => m.kind));
	put(path.join(f.to, "settings.json"), f.to);
	put(path.join(f.to, ".venv", "pyvenv.cfg"), `command = python -m venv ${f.to}/.venv\n`);
	put(path.join(f.to, "build", "CMakeCache.txt"), `CMAKE_HOME_DIRECTORY:INTERNAL=${f.to}`);
	put(dockerData, []);
	put(path.join(f.bin, "direnv"), `#!/bin/sh\nprintf '{"state":{"foundRC":{"path":"%s/.envrc","allowed":0}}}\n' "$PWD"\n`, 0o755);
	const after = check();
	expect(after.searched.complete).toBe(true);
	expect(after.found).toEqual([{ file: path.join(f.to, ".envrc"), lines: 1 }]);
	expect(after.manual.map(m => m.kind)).toEqual(["mise", "mise", "pipenv", "pipx", "poetry", "uv_tool"]);
	put(path.join(f.to, ".envrc"), `export APP=${f.to}\n`);
	expect(check().found).toEqual([]);
});

test("a timed-out direnv probe does not hide a stale reference", () => {
	f = fixture();
	const next = path.join(f.to, ".envrc");
	put(path.join(f.from, ".envrc"), `export APP=${f.from}\n`);
	const planned = f.plan();
	expect(planned.manual.map(row => row.kind)).toEqual(["direnv"]);
	expect(f.apply(planned).outcome).toBe("success");
	put(path.join(f.bin, "direnv"), "#!/bin/sh\nexec sleep 3\n", 0o755);
	const checked = f.json<{ manual: Manual[]; found: Hit[]; searched: Search }>(["check", "--plan", "-"], planned);
	expect({ found: checked.found, complete: checked.searched.complete }).toEqual({ found: [{ file: next, lines: 1 }], complete: false });
	expect(checked.searched.timed_out).toContain(next);
	expect(checked.manual.map(row => row.kind)).toEqual(["direnv"]);
});
