import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { assertChanges, changesFixture, cli, fixture, git, manualFixture, moveClock, put, repo, type Fixture } from "./move-fixture.ts";
import { kitCommand } from "./move-apply-fixture.ts";
import type { Journal, Result } from "../src/move/apply.ts";
import { digest, type Hit, type Manual, type Plan, type Search } from "../src/move/common.ts";
import { updateSpheresFile } from "../src/write.ts";
import { HANG_MS } from "./scratch.ts";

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
}, 120_000);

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
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "conflicts"], p, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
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
	expect(f.apply(plan).outcome).toBe("success");
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).placements[f.to]).toBe("work");
});

test("a sphere's logo inside the moved folder keeps its file; another logo stays", () => {
	f = fixture();
	put(path.join(f.from, "mark.png"), "png");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(f.to), logo: path.join(f.from, "mark.png") },
		{ name: "aux", projects_folder: path.join(f.from, "notes"), logo: "/art/aux.png" }, { name: "bare", projects_folder: path.join(f.from, "bare") }] });
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
	const [work, aux, bare] = JSON.parse(fs.readFileSync(f.spheres, "utf8")).spheres;
	expect(work.logo).toBe(path.join(f.to, "mark.png"));
	expect(fs.existsSync(work.logo)).toBe(true);
	expect(aux).toMatchObject({ projects_folder: path.join(f.to, "notes"), logo: "/art/aux.png" });
	expect(bare).toEqual({ name: "bare", projects_folder: path.join(f.to, "bare") });
});

test("a worktree repair preserves a pointer replaced after the temporary file syncs", () => {
	f = fixture();
	const { root, from } = f, wt = path.join(root, "linked"), pointer = path.join(wt, ".git");
	repo(from);
	git(from, "worktree", "add", "-qb", "linked", wt);
	const plan = f.plan(), save = path.join(root, "save-pointer.ts"), outside = `gitdir: ${path.join(root, "other")}\n`;
	put(`${pointer}.swp`, outside);
	put(save, `const fs = require("node:fs"), wt = ${JSON.stringify(wt)}, pointer = ${JSON.stringify(pointer)};
const sync = fs.fsyncSync;
fs.fsyncSync = (fd: number) => {
	sync(fd);
	if (!fs.readdirSync(wt).some((name: string) => name.endsWith(".tmp"))) return;
	fs.fsyncSync = sync;
	fs.renameSync(pointer + ".swp", pointer);
};`);
	const result = f.apply(plan, "pointer-save", { BUN_OPTIONS: `--preload=${save}` });
	expect(result.failed).toContainEqual({ id: `wt:${wt}`, why: `${pointer} changed during the write; nothing written` });
	expect(fs.readFileSync(pointer, "utf8")).toBe(outside);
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
		const deadline = performance.now() + HANG_MS;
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
}, 120_000);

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

test("a project entry follows its folder, and a start during the move still gets its deny", async () => {
	const d = f = fixture(), ready = path.join(d.root, "ready"), release = path.join(d.root, "release");
	put(d.spheres, { version: 2, owner: "tools", spheres: [], lists: { Private: { items: ["tool:edit"] } }, projects: { [d.from]: { deny: ["Private"] } } });
	const which = (dir: string) => JSON.parse(Bun.spawnSync([process.execPath, cli, "which", dir, "--json"], { env: d.env }).stdout.toString());
	const p = d.plan();
	// The fenced (Kit) path publishes the before and after policy for the move.
	expect(JSON.parse(JSON.stringify(p)).changes.some((change: { kind: string; kit?: unknown }) => change.kind === "spheres_file" && change.kit)).toBe(true);
	const running = Bun.spawn([process.execPath, cli, "move", "apply", "--plan", "-", "--exec-id", "fenced", "--json"], {
		env: { ...d.env, MOVE_READY: ready, MOVE_RELEASE: release }, stdin: new Blob([JSON.stringify(p)]), stdout: "pipe", stderr: "pipe",
	});
	const deadline = performance.now() + HANG_MS;
	while (!fs.existsSync(ready) && running.exitCode === null && performance.now() < deadline) await Bun.sleep(10);
	expect(fs.existsSync(ready)).toBe(true);
	expect(which(d.from).project_deny).toEqual(["Private"]);
	put(release);
	await running.exited;
	expect(JSON.parse(await new Response(running.stdout).text())).toMatchObject({ outcome: "success", failed: [] });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).projects).toEqual({ [d.to]: { deny: ["Private"] } });
	expect(which(d.to).project_deny).toEqual(["Private"]);
});

test("a move that stops after the rename and before its repair still denies at the new folder", () => {
	const d = f = fixture();
	put(d.spheres, { version: 2, owner: "tools", spheres: [], lists: { Private: { items: ["tool:edit"] } }, projects: { [d.from]: { deny: ["Private"] } } });
	expect(d.apply(d.plan(), "interrupted", { MOVE_OUTCOME: "unknown" }).outcome).toBe("unknown");
	expect(fs.existsSync(d.to)).toBe(true);
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).projects).toEqual({ [d.from]: { deny: ["Private"] } });
	const which = JSON.parse(Bun.spawnSync([process.execPath, cli, "which", d.to, "--json"], { env: d.env }).stdout.toString());
	expect(which.project_deny).toEqual(["Private"]);
});

test("project bundles follow a move without changing project order, denies or unrelated data", () => {
	const d = f = fixture(), from = path.join(d.home, "old"), to = path.join(d.home, "new");
	fs.mkdirSync(path.join(from, "tools"), { recursive: true });
	const policy = (folder: string) => ({ version: 2, owner: "tools", spheres: [], lists: { Private: { items: ["tool:edit"] } },
		projects: {
			[`~/${folder}`]: { bundles: ["~/shared", `~/${folder}/tools`], deny: ["Private"], note: "~/old/tools" },
			"~/other": { bundles: [path.join(d.home, folder, "tools")] },
			"~/untouched": { bundles: ["~/oldest/tools"], note: "kept" },
		} });
	put(d.spheres, policy("old"));
	const forward = d.json<Plan>(["plan", "--from", from, "--to", to]);
	expect(d.apply(forward)).toMatchObject({ outcome: "success", failed: [] });
	const moved = JSON.parse(fs.readFileSync(d.spheres, "utf8"));
	expect(moved).toEqual(policy("new"));
	expect(Object.keys(moved.projects)).toEqual(Object.keys(policy("new").projects));
	const back = d.json<Plan>(["plan", "--from", to, "--to", from]);
	expect(d.apply(back, "back")).toMatchObject({ outcome: "success", failed: [] });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(policy("old"));
});

test("moving only a project's bundle repairs its path and refuses an attachment collision", () => {
	const d = f = fixture(), old = path.join(d.from, "tools"), next = path.join(d.to, "tools");
	fs.mkdirSync(old);
	const policy = (bundles: string[]) => ({ version: 2, owner: "tools", spheres: [], projects: { "~/other": { bundles } } });
	put(d.spheres, policy([old, next]));
	expect(d.apply(d.plan(), "conflict")).toMatchObject({ outcome: "refused", moved: false });
	expect(d.callsCount()).toBe(0);
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(policy([old, next]));
	const split = { ...policy([old]), projects: { "~/other": { bundles: [next] }, [path.join(d.home, "other")]: { bundles: [old] } } };
	put(d.spheres, split);
	expect(d.apply(d.plan(), "alias-conflict")).toMatchObject({ outcome: "refused", moved: false });
	expect(d.callsCount()).toBe(0);
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(split);
	put(d.spheres, policy([old]));
	expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(policy([next]));
});

test("a project entry that the destination already has refuses the move before the rename", () => {
	const d = f = fixture();
	const policy = { version: 2, owner: "tools", spheres: [], lists: { Private: { items: ["tool:edit"] } },
		projects: { [d.from]: { deny: ["Private"] }, [d.to]: { deny: [] } } };
	put(d.spheres, policy);
	expect(d.apply(d.plan(), "conflict")).toMatchObject({ outcome: "refused", refused: `A project entry already names ${d.to}` });
	expect([fs.existsSync(d.from), d.callsCount()]).toEqual([true, 0]);
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(policy);
});

test.each(["removed", "unmounted"])("a move that stopped before the repair of a %s worktree", state => {
	f = fixture();
	const { from, to, spheres, root } = f, wt = path.join(root, "linked");
	repo(from);
	git(from, "worktree", "add", "-qb", "linked", wt);
	put(spheres, { version: 2, owner: "tools", spheres: [], lists: { Private: { items: ["tool:edit"] } }, projects: { [from]: { deny: ["Private"] } } });
	const plan = f.plan();
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", state], plan, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	if (state === "removed") {
		git(to, "worktree", "repair", wt);
		git(to, "worktree", "remove", "--force", wt);
	} else fs.renameSync(wt, `${wt}-away`);
	const result = f.json<Result & { resume: { state: string } }>(["recover", "--exec-id", state]);
	if (state === "removed") {
		expect(result).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
		expect(result.done).toEqual(expect.arrayContaining([`wt:${wt}`, "spheres"]));
		expect(JSON.parse(fs.readFileSync(spheres, "utf8")).projects).toEqual({ [to]: { deny: ["Private"] } });
	} else {
		expect(result.failed.map(row => row.id)).toEqual(expect.arrayContaining([`wt:${wt}`, "spheres"]));
		expect(result.resume.state).toBe("blocked");
	}
});

test("Git pointers that no change repairs are work for after the move, until fixed", () => {
	f = fixture();
	const { from, to, root } = f, clone = path.join(root, "clone"), sub = path.join(from, "sub"), away = path.join(root, "usb", "wt");
	repo(from);
	git(root, "clone", "-q", "--shared", from, clone);
	git(from, "init", "-q", "--separate-git-dir", path.join(from, "store.git"), sub);
	git(from, "worktree", "add", "-qb", "usb", away);
	git(from, "worktree", "lock", away);
	fs.renameSync(path.dirname(away), `${path.dirname(away)}-unmounted`);
	const ids = [`git_pointer:${path.join(clone, ".git/objects/info/alternates")}`, `git_pointer:${path.join(sub, ".git")}`, `git_pointer:${away}`].sort();
	const rows = (manual: Manual[]) => manual.filter(row => row.kind === "git_pointer").map(row => row.id).sort();
	const plan = f.plan([clone]);
	expect(rows(plan.manual)).toEqual(ids);
	for (const file of [path.join(clone, ".git/objects/info/alternates"), path.join(to, "sub/.git")])
		expect(plan.manual.map(row => row.todo)).toContain(`Change ${from} to ${to} in ${file}`);
	expect(f.apply(plan, "pointers")).toMatchObject({ outcome: "success", failed: [] });
	const check = () => f!.json<{ manual: Manual[] }>(["check", "--exec-id", "pointers"]).manual;
	expect(rows(check())).toEqual(ids);
	for (const file of [path.join(clone, ".git/objects/info/alternates"), path.join(to, "sub/.git")])
		put(file, fs.readFileSync(file, "utf8").replace(from, to));
	fs.renameSync(`${path.dirname(away)}-unmounted`, path.dirname(away));
	expect(rows(check())).toEqual([`git_pointer:${away}`]);
	git(to, "worktree", "repair", away);
	expect(rows(check())).toEqual([]);
});

test("bundles, logo and adopted sources follow a folder that an alias names", () => {
	f = fixture();
	const { from, to, root, spheres } = f, alias = path.join(root, "alias");
	fs.symlinkSync(path.dirname(from), alias);
	const spelled = path.join(alias, "app", ".agents");
	fs.mkdirSync(path.join(from, ".agents"));
	put(path.join(from, "logo.png"), "png");
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [spelled], logo: path.join(alias, "app", "logo.png") }],
		editors: { simul: { adopted_bundles: { tool: { source: spelled } } } } });
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
	const after = JSON.parse(fs.readFileSync(spheres, "utf8"));
	expect(after.spheres[0]).toMatchObject({ bundles: [path.join(to, ".agents")], logo: path.join(to, "logo.png") });
	expect(after.editors.simul.adopted_bundles.tool.source).toBe(path.join(to, ".agents"));
});

test("another letter case of the folder follows the move where the volume ignores case", () => {
	f = fixture();
	const { from, to, search, spheres } = f, upper = path.join(path.dirname(from), "APP");
	put(path.join(from, ".agents", "file"), "x");
	// A case-sensitive volume names a different folder with these letters.
	if (!fs.existsSync(upper)) return;
	const link = path.join(search, "case-link");
	fs.symlinkSync(path.join(upper, ".agents", "file"), link);
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: upper, bundles: [path.join(upper, ".agents")] }] });
	const plan = f.plan();
	expect(plan.changes.map(row => row.id)).toContain(`link:${link}`);
	expect(f.apply(plan)).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(link)).toBe(path.join(to, ".agents", "file"));
	expect(JSON.parse(fs.readFileSync(spheres, "utf8")).spheres[0]).toMatchObject({ projects_folder: to, bundles: [path.join(to, ".agents")] });
});

test("an unfinished move refuses another over its folders until recover settles it", () => {
	f = fixture();
	const { from, to, root, search } = f, third = path.join(root, "third"), link = path.join(search, "link");
	fs.symlinkSync(from, link);
	const first = f.plan();
	// Approved before the first move started: only the check at apply can refuse it.
	const early = f.json<Plan>(["plan", "--from", path.dirname(to), "--to", path.join(root, "elsewhere")]);
	expect(early.refuse).toBeNull();
	const onward = () => f!.json<Plan>(["plan", "--from", to, "--to", third]);
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "first"], first, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	const refusal = "Finish move first first: run `simul move recover --exec-id first`";
	expect(onward().refuse).toBe(refusal);
	expect(f.apply(onward(), "second")).toMatchObject({ outcome: "refused", refused: refusal, moved: false });
	expect(f.apply(early, "early")).toMatchObject({ outcome: "refused", refused: refusal, moved: false });
	expect(f.json<Result>(["recover", "--exec-id", "first"])).toMatchObject({ outcome: "success", failed: [] });
	expect(f.apply(onward(), "third")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(link)).toBe(third);
});

test("relative Git pointers that leave the folder are listed until fixed", () => {
	f = fixture();
	const { from, root } = f, outside = path.join(root, "store"), child = path.join(from, "child"), moved = path.join(root, "new", "deep", "app");
	repo(from);
	repo(outside);
	fs.mkdirSync(path.join(root, "modules"));
	git(root, "init", "-q", "--separate-git-dir", path.join(root, "modules", "child"), child);
	put(path.join(child, ".git"), `gitdir: ${path.relative(child, path.join(root, "modules", "child"))}\n`);
	const objects = path.join(from, ".git/objects"), alternates = path.join(objects, "info/alternates");
	put(alternates, `${path.relative(objects, path.join(outside, ".git/objects"))}\n`);
	fs.mkdirSync(path.dirname(moved), { recursive: true });
	const plan = f.json<Plan>(["plan", "--from", from, "--to", moved]);
	const rows = (manual: Manual[]) => manual.filter(row => row.kind === "git_pointer");
	const ids = [`git_pointer:${alternates}`, `git_pointer:${path.join(child, ".git")}`].sort();
	expect(rows(plan.manual).map(row => row.id).sort()).toEqual(ids);
	// The row and the agent's brief show only this text, so it names the file, where it is after the move.
	expect(rows(plan.manual).map(row => row.todo.split(" so that")[0]).sort()).toEqual(
		[alternates, path.join(child, ".git")].map(file => `Change the relative path in ${moved}${file.slice(from.length)}`).sort());
	expect(f.apply(plan, "relative")).toMatchObject({ outcome: "success", failed: [] });
	const check = () => f!.json<{ manual: Manual[] }>(["check", "--exec-id", "relative"]).manual;
	expect(rows(check()).map(row => row.id).sort()).toEqual(ids);
	const next = path.join(moved, ".git/objects");
	put(path.join(next, "info/alternates"), `${path.relative(next, path.join(outside, ".git/objects"))}\n`);
	put(path.join(moved, "child/.git"), `gitdir: ${path.relative(path.join(moved, "child"), path.join(root, "modules", "child"))}\n`);
	expect(rows(check())).toEqual([]);
});

test("a bundle path that still reaches the moved folder keeps its text", () => {
	f = fixture();
	const { from, search, spheres } = f, tools = path.join(search, "tools");
	fs.mkdirSync(path.join(from, ".agents"), { recursive: true });
	fs.symlinkSync(path.join(from, ".agents"), tools);
	const policy = { version: 2, owner: "hand", spheres: [{ name: "work", bundles: [tools] }] };
	put(spheres, policy);
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8"))).toEqual(policy);
	expect(fs.existsSync(tools)).toBe(true);
});

test("a plan without records of aliased adopted sources still recovers", () => {
	f = fixture();
	const { from, root, spheres, moves } = f, alias = path.join(root, "alias");
	fs.symlinkSync(path.dirname(from), alias);
	fs.mkdirSync(path.join(from, ".agents"));
	put(spheres, { version: 2, owner: "tools", spheres: [], lists: { Private: { items: ["tool:edit"] } }, projects: { [from]: { deny: ["Private"] } },
		editors: { simul: { adopted_bundles: { tool: { source: path.join(alias, "app", ".agents") } } } } });
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "older"], f.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	// An earlier release planned neither the record nor its new path.
	const file = path.join(moves, "older.plan"), plan = JSON.parse(fs.readFileSync(file, "utf8")) as Plan;
	const change = plan.changes.find(row => row.kind === "spheres_file")!;
	delete change.expected.adopted;
	delete change.desired.adopted;
	delete change.kit!.aliasPaths;
	plan.id = digest(plan);
	put(file, plan);
	const journal = path.join(moves, "older.json");
	put(journal, { ...JSON.parse(fs.readFileSync(journal, "utf8")), id: plan.id });
	expect(f.json<Result>(["recover", "--exec-id", "older"])).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
});

test.each(["a missing plan", "a new parent folder"])("an unknown move that recover cannot settle holds no other: %s", state => {
	f = fixture();
	const { from, to, root, moves } = f, third = path.join(root, "third");
	expect(f.apply(f.plan(), "lost", { MOVE_OUTCOME: "unknown" }).outcome).toBe("unknown");
	fs.rmSync(path.join(to, ".project-move-incomplete.json"));
	const onward = () => f!.json<Plan>(["plan", "--from", to, "--to", third]).refuse;
	expect(onward()).toStartWith("Finish move lost first");
	if (state === "a missing plan") fs.rmSync(path.join(moves, "lost.plan"));
	else {
		// The moved folder is still at the new path, under a parent that was made again.
		fs.renameSync(path.dirname(to), `${path.dirname(to)}-was`);
		fs.mkdirSync(path.dirname(to));
		fs.renameSync(path.join(`${path.dirname(to)}-was`, "app"), to);
		fs.mkdirSync(from);
	}
	expect(onward()).toBeNull();
});

test("a hard-linked spheres file names the hard link before the folder moves", () => {
	f = fixture();
	const { from, spheres, root } = f;
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" } });
	const other = path.join(root, "policy-copy");
	fs.linkSync(spheres, other);
	const plan = f.plan();
	expect(plan.refuse).toContain(`${spheres} has other hard links`);
	expect(f.apply(plan)).toMatchObject({ outcome: "refused", moved: false, refused: plan.refuse });
	expect(fs.statSync(spheres).ino).toBe(fs.statSync(other).ino);
	expect(f.callsCount()).toBe(0);
});

test("equal placement aliases move once in the first position; conflicting aliases stop the move", () => {
	f = fixture();
	const { from, to, spheres, root } = f, other = path.join(root, "other"), alias = path.join(root, "alias");
	fs.symlinkSync(from, alias);
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work" }],
		placements: { [alias]: "work", [other]: "work", [from]: "work" } };
	put(spheres, { ...policy, placements: { ...policy.placements, [from]: null } });
	const conflict = f.plan();
	expect(conflict.refuse).toContain(alias);
	expect(conflict.refuse).toContain(from);
	expect(f.apply(conflict, "conflict")).toMatchObject({ outcome: "refused", moved: false });
	expect(f.callsCount()).toBe(0);
	put(spheres, policy);
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
	expect(Object.entries(JSON.parse(fs.readFileSync(spheres, "utf8")).placements)).toEqual([[to, "work"], [other, "work"]]);
});

test.each(["hand-owned file", "old placement"])("a spheres repair that cannot be written refuses the move before the rename: %s", state => {
	f = fixture();
	const { from, to, spheres } = f, hand = state === "hand-owned file";
	const policy = { version: 2, owner: hand ? "hand" : "tools", lists: { S: { items: ["tool:edit"] } }, spheres: [{ name: "work", deny: ["S"] }],
		placements: { [from]: "work", ...(!hand && { [to]: "work" }) } };
	put(spheres, policy);
	const plan = f.plan(), why = hand ? `${spheres} has owner "hand"; programs do not write it` : `A placement already names ${to}`;
	expect(plan.refuse as string).toBe(why);
	expect(f.apply(plan)).toMatchObject({ outcome: "refused", moved: false, refused: why });
	// A plan of an older version holds the conflict and no refusal.
	plan.refuse = null;
	plan.id = digest(plan);
	expect(f.apply(plan, "older")).toMatchObject({ outcome: "refused", moved: false, refused: why });
	expect([fs.existsSync(from), f.callsCount()]).toEqual([true, 0]);
	expect(JSON.parse(fs.readFileSync(spheres, "utf8"))).toEqual(policy);
});

test("Retry accepts only a complete hand repair on a current plan and never writes the policy", () => {
	f = fixture();
	const { from, to, spheres } = f;
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" },
		editors: { simul: { [`repo-out:${from}`]: true } } };
	put(spheres, policy);
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "current"], f.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	const retry = () => f!.json<Result>(["apply", "--exec-id", "current", "--only", "spheres"]);
	const partial = { ...policy, owner: "hand", placements: { [to]: "work" } };
	for (const data of [{ ...policy, owner: "hand" }, partial]) {
		put(spheres, data);
		expect(retry()).toMatchObject({ failed: [{ id: "spheres" }], resume: { state: "blocked" } });
		expect(fs.readFileSync(spheres, "utf8")).toBe(JSON.stringify(data));
	}
	const corrected = { ...partial, editors: { simul: { [`repo-out:${to}`]: true } } };
	put(spheres, corrected);
	const inode = fs.statSync(spheres).ino;
	expect(retry()).toMatchObject({ failed: [], done: expect.arrayContaining(["spheres"]), resume: { state: "allowed" } });
	expect(fs.statSync(spheres).ino).toBe(inode);
	expect(fs.readFileSync(spheres, "utf8")).toBe(JSON.stringify(corrected));
});

test("Retry ends a move whose spheres conflict someone corrected by hand", () => {
	f = fixture();
	const { from, to, spheres, moves } = f;
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" } };
	put(spheres, policy);
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "older"], f.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	// An older version moved the folder with a conflict in its plan.
	const why = `${spheres} has owner "hand"; programs do not write it`;
	const file = path.join(moves, "older.plan"), plan = JSON.parse(fs.readFileSync(file, "utf8")) as Plan;
	plan.changes.find(row => row.kind === "spheres_file")!.conflict = why;
	plan.id = digest(plan);
	put(file, plan);
	const journal = path.join(moves, "older.json");
	put(journal, { ...JSON.parse(fs.readFileSync(journal, "utf8")), id: plan.id });
	const retry = () => f!.json<Result & { resume: { state: string } }>(["apply", "--exec-id", "older", "--only", "spheres"]);
	put(spheres, { ...policy, owner: "hand" });
	expect(retry().failed).toContainEqual({ id: "spheres", why });
	const corrected = { ...policy, owner: "hand", placements: { [to]: "work" } };
	put(spheres, corrected);
	expect(retry()).toMatchObject({ failed: [], done: expect.arrayContaining(["spheres"]), resume: { state: "allowed" } });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8"))).toEqual(corrected);
});

test.each(["placement", "projects folder", "folder rule"])("a session that starts before the spheres repair keeps the deny of a moved %s", kind => {
	f = fixture();
	const { from, to, spheres, root } = f, wt = path.join(root, "linked");
	repo(from);
	git(from, "worktree", "add", "-qb", "linked", wt);
	const rules = (folder: string) => ({ version: 2, owner: "tools", lists: { Private: { items: ["tool:edit"] } },
		spheres: [{ name: "work", deny: ["Private"], ...(kind === "projects folder" && { projects_folder: folder }),
			...(kind === "folder rule" && { auto_adds: [{ kind: "folder", value: folder }] }) }],
		...(kind === "placement" && { placements: { [folder]: "work" } }) });
	put(spheres, rules(from));
	const deny = (dir: string) => JSON.parse(Bun.spawnSync([process.execPath, cli, "which", dir, "--json"], { env: f!.env }).stdout.toString()).deny;
	const plan = f.plan();
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "stopped"], plan, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	expect(deny(to)).toEqual(["Private"]);
	// The linked worktree names the old checkout until its repair.
	expect(deny(wt)).toEqual(["Private"]);
	// A worktree that the move cannot repair holds the spheres repair, so the deny stays.
	fs.renameSync(wt, `${wt}-away`);
	const held = f.json<Result & { resume: { state: string } }>(["recover", "--exec-id", "stopped"]);
	expect(held.failed).toContainEqual({ id: "spheres", why: `Repair the worktree first: ${wt}` });
	expect(held.resume.state).toBe("blocked");
	fs.renameSync(`${wt}-away`, wt);
	expect(deny(wt)).toEqual(["Private"]);
	for (const id of [`wt:${wt}`, "spheres"]) f.json(["apply", "--exec-id", "stopped", "--only", id]);
	expect(f.json<{ journal: Journal }>(["status", "--exec-id", "stopped"]).journal).toMatchObject({ outcome: "success", failed: [] });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8"))).toEqual(rules(to));
	expect([deny(to), deny(wt)]).toEqual([["Private"], ["Private"]]);
});

test("a move journal of an older version, with no fence for its placement, still recovers", () => {
	f = fixture();
	const { from, to, spheres, moves } = f;
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" } });
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "older"], f.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	// That version planned a plain spheres repair and published no fence.
	const file = path.join(moves, "older.plan"), plan = JSON.parse(fs.readFileSync(file, "utf8")) as Plan;
	delete plan.changes.find(row => row.kind === "spheres_file")!.kit;
	plan.id = digest(plan);
	put(file, plan);
	const journal = path.join(moves, "older.json"), saved = JSON.parse(fs.readFileSync(journal, "utf8"));
	put(journal, { ...saved, id: plan.id });
	fs.unlinkSync(path.join(f.env.XDG_STATE_HOME!, "simul", "kit-journal", ".folder-move"));
	expect(f.json<Result>(["recover", "--exec-id", "older"])).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8")).placements).toEqual({ [to]: "work" });
});

test("Recover accepts a worktree pointer that git worktree repair wrote", () => {
	f = fixture();
	const { from, to, spheres, root } = f, wt = path.join(root, "linked");
	repo(from);
	git(from, "worktree", "add", "-qb", "linked", wt);
	put(path.join(wt, ".git"), `gitdir: ${path.relative(wt, path.join(from, ".git", "worktrees", "linked"))}\n`);
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" } });
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "repaired"], f.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	git(to, "worktree", "repair", wt);
	expect(f.json<Result>(["recover", "--exec-id", "repaired"])).toMatchObject({ outcome: "success", failed: [], resume: { state: "allowed" } });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8")).placements).toEqual({ [to]: "work" });
});
