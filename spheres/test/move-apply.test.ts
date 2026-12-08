import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { assertChanges, changesFixture, cli, fixture, git, manualFixture, moveClock, put, repo, type Fixture } from "./move-fixture.ts";
import type { Journal } from "../src/move/apply.ts";
import type { Hit, Manual, Plan, Search } from "../src/move/common.ts";
import { updateSpheresFile } from "../src/write.ts";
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

test.each(["folder rule", "link chain"])("an unrelated open adoption survives a source-only move with a %s", kind => {
	f = fixture();
	const kit = kitCommand(f), other = path.join(f.root, "other"), source = path.join(other, ".agents");
	const item = skill(source, "unrelated"), bytes = fs.readFileSync(item);
	const alias = path.join(f.search, "old-project");
	fs.symlinkSync(f.from, alias);
	put(f.spheres, { version: 2, owner: "tools", spheres: [
		{ name: "work", projects_folder: f.from, ...(kind === "folder rule" && { auto_adds: [{ kind: "folder", value: alias }] }) },
		{ name: "elsewhere", projects_folder: other },
	] });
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

test.each(["after:omp", "before:spheres", "allocated:kit-policy", "prepared:kit-policy", "published:kit-policy",
	"prepared:kit-receipt", "written:kit-receipt", "after:spheres"])("Move a Kit folder and keep older Undo across %s", point => {
	f = fixture();
	const kit = kitCommand(f);
	const source = path.join(f.from, ".agents"), root = path.join(f.from, "kit");
	const items = ["first", "second"].map(name => skill(source, name));
	const bytes = items.map(file => fs.readFileSync(file));
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] };
	put(f.spheres, JSON.stringify(policy, null, 2) + "\n");
	const before = fs.readFileSync(f.spheres);
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: root });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const removed = items.map(file => {
		const draft = kit(["plan", "-"], { op: "remove", path: file });
		kit(["apply", draft.id, draft.effect, "--yes"]);
		return draft.id;
	});
	const plan = f.plan();
	expect(plan.refuse).toBeNull();
	const projected = plan.changes.find(row => row.kind === "spheres_file")!;
	expect(projected.desired.kit_folder).toBe(path.join(f.to, "kit"));
	const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", "kit-forward"], plan, { SIMUL_MOVE_TEST_CRASH: point });
	expect(stopped.signal).toBe("SIGKILL");
	const pending = Bun.spawnSync([process.execPath, cli, "kit", "undo", removed[0], "--yes", "--json"], { env: f.env });
	expect(pending.success).toBe(false);
	expect(pending.stdout.toString() + pending.stderr.toString()).toContain("Finish the folder move kit-forward");
	expect(f.json(["recover", "--exec-id", "kit-forward"])).toMatchObject({ outcome: "success", failed: [], done: ["omp", "spheres"] });
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).editors.simul.kit_folder).toBe(path.join(f.to, "kit"));
	const receipt = path.join(f.env.XDG_STATE_HOME, "simul", "kit-journal", `${setup.id}.json`);
	expect(JSON.parse(fs.readFileSync(receipt, "utf8")).plan.kitFolder.path).toBe(path.join(f.to, "kit"));
	kit(["undo", removed[1], "--yes"]);
	expect(fs.readFileSync(path.join(f.to, path.relative(f.from, items[1])))).toEqual(bytes[1]);
	const back = f.json<Plan>(["plan", "--from", f.to, "--to", f.from]);
	expect(f.apply(back, "kit-back")).toMatchObject({ outcome: "success", failed: [] });
	expect(f.callsCount()).toBe(2);
	expect(JSON.parse(fs.readFileSync(receipt, "utf8")).plan.kitFolder.path).toBe(root);
	kit(["undo", removed[0], "--yes"]);
	expect(fs.readFileSync(items[0])).toEqual(bytes[0]);
	expect(fs.readFileSync(items[1])).toEqual(bytes[1]);
	kit(["undo", setup.id, "--yes"]);
	expect(fs.readFileSync(f.spheres)).toEqual(before);
	expect(fs.existsSync(root)).toBe(false);
}, 8000);

test.skipIf(!Bun.which("omp"))("Recover a Kit move after its native worker loses the success receipt", () => {
	f = fixture();
	const kit = kitCommand(f), root = path.join(f.from, "kit");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: root });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const env = { SIMUL_OMP_BIN: Bun.which("omp")!, SIMUL_MOVE_TEST_CRASH: "worker-before-receipt:omp" };
	const sessions = path.join(f.env.PI_CODING_AGENT_DIR, "sessions");
	const timestamp = "2026-01-01T00:00:00.000Z", id = "a123d2d1-baae-44a7-8621-2e2507219585";
	put(path.join(sessions, `--${f.from.slice(1).replaceAll("/", "-")}--`, `2026-01-01T00-00-00.000Z_${id}.jsonl`),
		JSON.stringify({ type: "session", id, version: 3, cwd: f.from, timestamp }) + "\n");
	expect(f.apply(f.plan(), "kit-no-receipt", env)).toMatchObject({ outcome: "unknown", done: [] });
	expect(f.json<{ journal: Journal }>(["status", "--exec-id", "kit-no-receipt"]).journal.native_dispatch).toBe("started");
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).editors.simul.kit_folder).toBe(root);
	expect(f.json(["recover", "--exec-id", "kit-no-receipt"])).toMatchObject({ outcome: "success", failed: [], done: ["omp", "spheres"] });
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).editors.simul.kit_folder).toBe(path.join(f.to, "kit"));
}, 8000);

test.each([false, true])("Recover a Kit move after an old session appends (dispatched: %s)", dispatched => {
	f = fixture();
	const kit = kitCommand(f), root = path.join(f.from, "kit");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: root });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const link = path.join(f.search, "kit-link");
	fs.symlinkSync(root, link);
	const sessionPath = path.join(f.env.PI_CODING_AGENT_DIR, "sessions", `--${f.from.slice(1).replaceAll("/", "-")}--`, "test.jsonl");
	const header = JSON.stringify({ type: "session", id: "fixture", cwd: f.from }) + "\n";
	put(sessionPath, header);
	const id = "kit-before-dispatch";
	const point = dispatched ? "worker-before-receipt:omp" : "worker-before-launch:omp";
	expect(f.apply(f.plan(), id, { SIMUL_MOVE_TEST_CRASH: point, MOVE_OUTCOME: "gone" })).toMatchObject({ outcome: "unknown", done: [] });
	const status = f.json<{ journal: Journal }>(["status", "--exec-id", id]);
	expect(status.journal.native_dispatch).toBe(dispatched ? "started" : "ready");
	expect(status.journal.kit_bridge?.done).toBeUndefined();
	expect(fs.readlinkSync(link)).not.toBe(root);
	const appended = '{"type":"message","fixture":2}\n';
	fs.appendFileSync(sessionPath, appended);
	const command = ["recover", "--exec-id", id];
	const inspected = f.json<Journal>(command);
	if (dispatched) {
		expect(inspected).toMatchObject({ outcome: "unknown", recovery: { choice: "keep-old" } });
		expect(fs.readlinkSync(link)).not.toBe(root);
		command.push("--confirm", inspected.recovery!.confirmation!);
	}
	const result = dispatched ? f.json<Journal>(command) : inspected;
	expect(result).toMatchObject({ outcome: "refused", moved: false, done: [], failed: [], kit_bridge: { done: true } });
	expect(fs.readlinkSync(link)).toBe(root);
	expect(fs.existsSync(path.join(f.env.XDG_STATE_HOME, "simul", "kit-journal", ".folder-move"))).toBe(false);
	expect(fs.readFileSync(sessionPath, "utf8")).toBe(header + appended);
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).editors.simul.kit_folder).toBe(root);
	expect(fs.existsSync(f.to)).toBe(false);
	expect(f.callsCount()).toBe(dispatched ? 1 : 0);
}, 8000);

test("Moving a linked Kit clone repairs the policy link and preserves local consent", () => {
	f = fixture();
	const kit = kitCommand(f);
	const root = path.join(f.from, "kit"), clone = path.join(f.to, "kit"), portable = path.join(f.config, "simul/linked-kit");
	fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
	for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(root, dir), { recursive: true });
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
		editors: { simul: { kit_folder: portable } } };
	put(path.join(root, "spheres.json"), JSON.stringify(policy, null, 2) + "\n");
	kit(["init", "--existing", root, "--yes"]);
	const grant = kit(["consent", "grant", "-", "--yes"], { target: root });
	expect(fs.realpathSync(f.spheres)).toBe(path.join(root, "spheres.json"));
	const plan = f.plan();
	expect(plan.refuse).toBeNull();
	expect(f.apply(plan, "move-clone")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.realpathSync(portable)).toBe(clone);
	expect(fs.realpathSync(f.spheres)).toBe(path.join(clone, "spheres.json"));
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).spheres[0].projects_folder).toBe(f.to);
	expect(fs.existsSync(`${f.spheres}.lock`)).toBe(false);
	const returned = f.json<Plan>(["plan", "--from", f.to, "--to", f.from]);
	expect(f.apply(returned, "return-clone")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.realpathSync(f.spheres)).toBe(path.join(root, "spheres.json"));
	expect(fs.readFileSync(f.spheres, "utf8")).toBe(JSON.stringify(policy, null, 2) + "\n");
	expect(kit(["consent", "undo", grant.receipt, "--yes"])).toMatchObject({ target: root, undone: true });
}, 8000);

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

test.each(["shell", "TypeScript"])("%s cannot recreate a moving clone through the dangling policy link", writer => {
	f = fixture();
	const kit = kitCommand(f), root = f.from, portable = path.join(f.config, "simul/kit");
	fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
	for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(root, dir));
	const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: portable } } };
	put(path.join(root, "spheres.json"), policy);
	kit(["init", "--existing", root, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: root });
	const p = f.plan(), id = "no-ghost-source";
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], p, { SIMUL_MOVE_TEST_CRASH: "after-side-effect:omp" }).signal).toBe("SIGKILL");
	const tmp = path.join(f.home, "edit.json");
	put(tmp, { ...policy, overwritten: true });
	fs.mkdirSync(path.join(f.home, ".bun/bin"), { recursive: true });
	fs.symlinkSync(process.execPath, path.join(f.home, ".bun/bin/bun"));
	const cmd = writer === "shell" ? ["/bin/sh", path.join(import.meta.dir, "../tools/spheres-write.sh"), f.spheres, `${f.spheres}.lock`, tmp, "present"]
		: [process.execPath, "-e", `import {updateSpheresFile} from ${JSON.stringify(path.join(import.meta.dir, "../src/write.ts"))};
			updateSpheresFile(process.argv[1], raw => ({...raw, overwritten:true}));`, f.spheres];
	const r = Bun.spawnSync(cmd, { env: f.env, stdin: Buffer.from(JSON.stringify(policy)) });
	expect(r.success).toBe(false);
	expect(r.stdout.toString() + r.stderr.toString()).toContain(`Finish the folder move ${id}`);
	expect(fs.existsSync(f.from)).toBe(false);
	expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
});

test.each(["after-side-effect:omp", "after:omp", "published:kit-policy"])("Startup keeps the moving clone's live deny at %s", point => {
	f = fixture();
	const kit = kitCommand(f), root = path.join(f.from, "kit"), portable = path.join(f.config, "simul/linked-kit");
	fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
	for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(root, dir), { recursive: true });
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from, deny: ["blocked"] }],
		lists: { blocked: { items: ["tool:bash"] } }, editors: { simul: { kit_folder: portable } } };
	put(path.join(root, "spheres.json"), policy);
	kit(["init", "--existing", root, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: root });
	expect(fs.realpathSync(f.spheres)).toBe(path.join(root, "spheres.json"));
	const p = f.plan(), id = "live-clone";
	const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], p, { SIMUL_MOVE_TEST_CRASH: point });
	expect(stopped.signal, stopped.stdout + stopped.stderr).toBe("SIGKILL");
	// Start a fresh process, not a session with an already loaded policy.
	const run = Bun.spawnSync([process.execPath, "-e", `import {readActivePolicy} from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/deny-policy.ts"))};
		console.log(JSON.stringify(readActivePolicy(process.argv[1], process.env.HOME, () => process.env.PI_CODING_AGENT_DIR).policy))`, f.spheres], { env: f.env });
	expect(JSON.parse(run.stdout.toString())).toMatchObject({ present: true, spheres: [{ name: "work", projects_folder: f.to, deny: ["blocked"] }], lists: { blocked: { items: ["tool:bash"] } } });
	expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.realpathSync(f.spheres)).toBe(path.join(f.to, "kit/spheres.json"));
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).spheres[0].projects_folder).toBe(f.to);
});

test("Moving Kit preserves Undo for a setup that made the first spheres file", () => {
	f = fixture();
	const kit = kitCommand(f), folder = path.join(f.from, "kit");
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: folder });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const move = f.plan();
	expect(f.apply(move, "kit-first-policy")).toMatchObject({ outcome: "success", failed: [] });
	kit(["undo", setup.id, "--yes"]);
	expect(fs.existsSync(f.spheres)).toBe(false);
	expect(fs.existsSync(path.join(f.to, "kit"))).toBe(false);
}, 8000);

test("A source-only move preserves the attachment and the older init Undo", () => {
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
	expect(f.apply(f.plan(), "source-only")).toMatchObject({ outcome: "success", failed: [] });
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

test("A consented clone keeps the proven new parent, not the empty old one", () => {
	f = fixture();
	const kit = kitCommand(f);
	for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(f.from, dir));
	put(f.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: f.from } } });
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	expect(f.apply(f.plan(), "clone-parents")).toMatchObject({ outcome: "success", failed: [] });
	fs.rmdirSync(path.dirname(f.from));
	const draft = kit(["plan", "-"], { op: "new-bundle", destination: path.join(f.to, "bundles/new") });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	expect(fs.statSync(path.join(f.to, "bundles/new")).isDirectory()).toBe(true);
	kit(["undo", draft.id, "--yes"]);
	// The anchor still belongs to this clone, not a replacement at the same path.
	fs.renameSync(f.to, path.join(path.dirname(f.to), "replaced"));
	fs.mkdirSync(path.join(f.to, "bundles"), { recursive: true });
	const run = Bun.spawnSync([process.execPath, cli, "kit", "plan", "-", "--json"], { env: f.env,
		stdin: Buffer.from(JSON.stringify({ op: "new-bundle", destination: path.join(f.to, "bundles/not-mine") })) });
	expect(run.success).toBe(false);
	expect(run.stdout.toString()).toContain("changed identity");
});

test.each(["simul edit", "shell writer"])("%s waits for an interrupted policy and receipt repair", writer => {
	f = fixture();
	const root = path.join(f.from, "kit"), kit = kitCommand(f);
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: root });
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
	const setup = kit(["plan", "-"], { op: "setup-folder", destination: path.join(d.from, "kit") });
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
		expect(d.json(["recover", "--exec-id", "completed"])).toEqual({ version: 1, exec_id: "completed", busy: true });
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
