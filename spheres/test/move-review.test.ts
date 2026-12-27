import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import type { Journal, Result } from "../src/move/apply.ts";
import type { Hit, Manual, Plan, Search } from "../src/move/common.ts";
import { cli, fixture, git, put, repo, type Fixture } from "./move-fixture.ts";
import { HANG_MS } from "./scratch.ts";

interface Status { journal: Journal | null; launch: { pid: number; started: string } | null; live: boolean }
let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

test("a new unlinked sphere at the move source invalidates an earlier placement-only repair", () => {
	f = fixture();
	const policy = f.spheres;
	put(policy, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(f.to) }], placements: { [f.from]: "work" } });
	const plan = f.plan(), changed = JSON.parse(fs.readFileSync(policy, "utf8"));
	changed.spheres.push({ name: "late", projects_folder: f.from });
	put(policy, changed);
	const original = fs.readFileSync(policy);
	expect(f.apply(plan, "late-sphere")).toMatchObject({ outcome: "refused", moved: false });
	expect(fs.readFileSync(policy)).toEqual(original);
	expect(fs.existsSync(f.from)).toBe(true);
});

test("seal fences an execution when apply dies before it can enroll", () => {
	f = fixture();
	const plan = f.plan(), id = "missing-launch";
	const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "before:enroll" });
	expect(stopped.signal).toBe("SIGKILL");
	expect(f.json<Status>(["status", "--exec-id", id])).toEqual({ journal: null, launch: null, live: false, resume: { state: "allowed" } });
	expect(f.json<Status>(["seal", "--exec-id", id])).toMatchObject({ live: false, journal: { outcome: "refused", refused: "never_launched", id: null }, resume: { state: "allowed" } });
	expect(f.apply(plan, id)).toMatchObject({ outcome: "refused", refused: "never_launched", moved: false });
	expect(fs.existsSync(f.from)).toBe(true);
	expect(f.callsCount()).toBe(0);
});

test("status sees an enrolled process before it reads stdin or takes the moves lock", async () => {
	const fixtureData = f = fixture(), id = "waiting-stdin", plan = fixtureData.plan();
	const child = Bun.spawn([process.execPath, cli, "move", "apply", "--plan", "-", "--exec-id", id],
		{ env: fixtureData.env, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
	try {
		const file = path.join(fixtureData.moves, `${id}.launch`);
		// The OS starts a real worker. Leave stdin open as a gate before the worker can take the moves lock.
		const deadline = performance.now() + HANG_MS;
		while (!fs.existsSync(file) && performance.now() < deadline) await Bun.sleep(10);
		const active = fixtureData.json<Status>(["status", "--exec-id", id]);
		expect(active).toMatchObject({ journal: null, live: true, launch: { pid: child.pid, started: expect.any(String) }, resume: { state: "blocked" } });
		expect(fixtureData.json<Status>(["seal", "--exec-id", id]).live).toBe(true);
		child.kill("SIGKILL");
		await child.exited;
		expect(fixtureData.json<Status>(["status", "--exec-id", id])).toMatchObject({ journal: null, live: false, launch: active.launch });
		// A PID without its original start time does not prove that the executor still lives.
		put(file, { pid: process.pid, started: "reused-pid" });
		expect(fixtureData.json<Status>(["seal", "--exec-id", id])).toMatchObject({ live: false, journal: { refused: "never_launched" } });
		expect(fixtureData.apply(plan, id).refused).toBe("never_launched");
		expect(fixtureData.callsCount()).toBe(0);
	} finally {
		if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
		await child.exited;
	}
});

test("recover uses the saved plan and leaves recorded failures for explicit Retry", () => {
	f = fixture();
	const a = path.join(f.search, "a"), b = path.join(f.search, "b"), id = "recovery";
	fs.symlinkSync(f.from, a); fs.symlinkSync(f.from, b);
	const plan = f.plan();
	expect(f.cmd(["recover", "--exec-id", id]).status).toBeGreaterThan(0);
	expect(f.json<Status>(["status", "--exec-id", id])).toEqual({ journal: null, launch: null, live: false, resume: { state: "allowed" } });
	fs.unlinkSync(a); fs.symlinkSync("unrelated", a);
	const crash = f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: `after:link:${b}` });
	expect(crash.signal).toBe("SIGKILL");
	expect(fs.readlinkSync(b)).toBe(f.to);
	fs.unlinkSync(a); fs.symlinkSync(f.from, a);
	const r = f.json<Result>(["recover", "--exec-id", id]);
	expect(r).toMatchObject({ outcome: "success", done: ["omp", `link:${b}`], failed: [{ id: `link:${a}` }] });
	expect(fs.readlinkSync(a)).toBe(f.from);
	expect(f.json<Result>(["apply", "--exec-id", id, "--only", `link:${a}`])).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(a)).toBe(f.to);
	expect(f.json<{ id: string }>(["check", "--exec-id", id]).id).toBe(plan.id);
	expect(f.callsCount()).toBe(1);
});

test("the guide's move commands apply a saved plan for the work sphere", () => {
	f = fixture();
	const { root, env, from, to, spheres } = f;
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(to) }], placements: { [from]: "work" } });
	const run = (command: string) => {
		const r = Bun.spawnSync([process.execPath, cli, ...command.split(" ")], { cwd: root, env, timeout: HANG_MS });
		if (r.exitCode !== 0) throw new Error(r.stderr.toString());
		return r.stdout.toString();
	};
	const plan = run("move plan --from old/app --to new/app --sphere work --projects-folder new --json");
	put(path.join(root, "plan.json"), plan);
	expect(JSON.parse(plan)).toMatchObject({ sphere: "work", projects_folder: path.dirname(to) });
	expect(f.cmd(["apply", "--plan", path.join(root, "plan.json"), "--exec-id", "missing-context"]).stderr).toContain("sphere context does not match");
	expect(f.callsCount()).toBe(0);
	const result = run("move apply --plan plan.json --exec-id move-app --sphere work --projects-folder new --json");
	expect(JSON.parse(result)).toMatchObject({ outcome: "success", moved: true });
	expect(fs.existsSync(to)).toBe(true);
	expect(fs.existsSync(from)).toBe(false);
});

test("the sphere projects folder binds the consent digest and the apply flags", () => {
	f = fixture();
	const opts = ["--sphere", "work", "--projects-folder"], folder = path.dirname(f.to), other = f.root;
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: folder }], placements: { [f.from]: "work" } });
	const args = ["plan", "--from", f.from, "--to", f.to, ...opts];
	const one = f.json<Plan>([...args, folder]), two = f.json<Plan>([...args, other]);
	expect(one).toMatchObject({ sphere: "work", projects_folder: folder });
	expect(one.id).not.toBe(two.id);
	const apply = ["apply", "--plan", "-", "--exec-id", "sphere-context", ...opts];
	expect(f.cmd([...apply, other], one).stderr).toContain("sphere context does not match");
	expect(f.callsCount()).toBe(0);
	expect(f.json<Result>([...apply, folder], one).outcome).toBe("success");
});

test.each(["placement", "projects folder"])("apply refuses a stale %s before launching omp", changed => {
	f = fixture();
	const folder = path.dirname(f.to), opts = ["--sphere", "work", "--projects-folder", folder];
	const live = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: folder }, { name: "other", projects_folder: f.root }],
		placements: { [f.from]: "work" } };
	put(f.spheres, live);
	const p = f.json<Plan>(["plan", "--from", f.from, "--to", f.to, ...opts]);
	if (changed === "placement") live.placements[f.from] = "other";
	else live.spheres[0].projects_folder = f.root;
	put(f.spheres, live);
	const r = f.json<Result>(["apply", "--plan", "-", "--exec-id", "stale", ...opts], p);
	expect(r).toMatchObject({ outcome: "refused", refused: "stale_destination", moved: false, done: [] });
	expect(f.callsCount()).toBe(0);
	expect(fs.existsSync(f.from)).toBe(true);
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8"))).toEqual(live);
});

test("a confirmed move rebases a child's bundle exclusion without opening the bundle", () => {
	f = fixture();
	const ids = ["1c2fe928-f897-4c08-95d4-624d75ab04fa", "d6192e25-fce4-4df4-b8f9-b5efc57345ed"];
	const old = path.join(f.from, ".agents"), next = path.join(f.to, ".agents");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from, template_id: ids[0] },
		{ name: "clients", template_id: ids[1] }], editors: { simul: { based_on: { clients: { sphere: "work", template_id: ids[0],
			child_id: ids[1], overrides: { bundles: { remove: [old] } } } } } } });
	const plan = f.plan();
	expect(f.apply(plan, "move-template").outcome).toBe("success");
	const result = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	expect(result.spheres.find(row => row.name === "work").projects_folder).toBe(f.to);
	expect(result.editors.simul.based_on.clients.overrides.bundles.remove).toEqual([next]);
	expect(result.spheres.find(row => row.name === "clients").bundles ?? []).not.toContain(next);
});

test("a bundle exception added after move review cannot silently stop matching", () => {
	f = fixture();
	const parent = "1c2fe928-f897-4c08-95d4-624d75ab04fa", child = "d6192e25-fce4-4df4-b8f9-b5efc57345ed";
	const raw = { version: 2, owner: "tools", spheres: [{ name: "work", template_id: parent }, { name: "clients", template_id: child }],
		editors: { simul: { based_on: { clients: { sphere: "work", template_id: parent, child_id: child, overrides: { bundles: { remove: [] as string[] } } } } } } };
	put(f.spheres, raw);
	const plan = f.plan();
	raw.editors.simul.based_on.clients.overrides.bundles.remove.push(path.join(f.from, ".agents"));
	put(f.spheres, raw);
	expect(f.apply(plan, "new-exclusion")).toMatchObject({ outcome: "refused", refused: "stale_destination", moved: false });
	expect(f.callsCount()).toBe(0);
});

test("a linked policy cycle blocks a folder move during planning and final preflight", () => {
	f = fixture();
	const id = "bb6404bf-10ac-4ab4-a329-ba4e61ee37d5";
	const raw = { version: 2, owner: "tools", spheres: [{ name: "work", template_id: id, deny: ["Private"] }],
		placements: { [f.from]: "work" }, lists: { Private: { items: ["tool:edit"] } } };
	put(f.spheres, raw);
	const approved = f.plan();
	const cycle = { ...raw, editors: { simul: { based_on: { work: { sphere: "work", template_id: id, child_id: id } } } } };
	put(f.spheres, cycle);
	expect(f.plan().refuse).toBe("changes_incomplete");
	expect(f.apply(approved, "cycle-after-review")).toMatchObject({ outcome: "refused", refused: "stale_destination", moved: false });
	expect(fs.existsSync(f.from)).toBe(true);
	expect(f.callsCount()).toBe(0);
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8"))).toEqual(cycle);
});

test.each(["existing", "existing-xdg", "after-rename"])("an omp sessions marker stops a move, and only one that omp left is unknown: %s", when => {
	f = fixture();
	const named = when !== "existing";
	const env = named ? { OMP_PROFILE: "marker-fixture", MOVE_OUTCOME: "session-marker" } : {};
	const profile = named ? path.join(f.home, ".omp/profiles/marker-fixture/agent") : f.env.PI_CODING_AGENT_DIR;
	const sessions = named ? path.join(f.env.XDG_DATA_HOME, "omp/profiles/marker-fixture/sessions") : path.join(profile, "sessions");
	if (named) fs.mkdirSync(path.dirname(sessions), { recursive: true });
	const plan = f.plan([], env);
	expect(plan.omp_profile).toBe(profile);
	expect(plan.omp_sessions).toBe(sessions);
	const marker = path.join(sessions, ".project-move-incomplete.json");
	const before = when !== "after-rename", outcome = before ? "refused" : "unknown";
	if (before) {
		put(marker);
		expect(f.plan([], env).refuse).toBe(`omp has an incomplete move marker: ${marker}. Look at that interrupted omp move first, then delete this file`);
	}
	const r = f.apply(plan, "marked-session", env);
	expect(r).toMatchObject({ outcome, moved: false, marker, done: [], resume: { state: before ? "allowed" : "blocked" } });
	expect(fs.existsSync(f.from)).toBe(when !== "after-rename");
	expect(fs.existsSync(marker)).toBe(true);
	expect(f.apply(plan, "marked-session", env).outcome).toBe(outcome);
	expect(f.callsCount()).toBe(when === "after-rename" ? 1 : 0);
});

test.each(["agent-dir", "named-profile"])("apply pins %s and refuses a different profile", mode => {
	f = fixture();
	const agent = path.join(f.root, "custom-agent");
	const named = mode === "named-profile";
	const profile = named ? path.join(f.home, ".omp/profiles/work-fixture/agent") : agent;
	const env = { PI_CODING_AGENT_DIR: path.relative(process.cwd(), agent), OMP_PROFILE: named ? " work-fixture " : undefined,
		PI_PROFILE: named ? "other-fixture" : undefined,
		MOVE_OUTCOME: "pinned-profile", MOVE_EXPECT_AGENT_DIR: profile, MOVE_EXPECT_PROFILE: named ? "work-fixture" : "unset" };
	const p = f.plan([], env);
	expect(p.omp_profile).toBe(profile);
	const different = named ? { ...env, OMP_PROFILE: "other-fixture" } : { ...env, PI_CODING_AGENT_DIR: f.env.PI_CODING_AGENT_DIR };
	expect(f.apply(p, "profile-changed", different)).toMatchObject({ outcome: "refused", moved: false,
		refused: "The omp profile changed or lies inside the move" });
	expect(f.callsCount()).toBe(0);
	expect(f.apply(p, "profile-pinned", env)).toMatchObject({ outcome: "success", moved: true });
	expect(f.callsCount()).toBe(1);
});

test("link repair resolves symbolic link components before processing dot-dot", () => {
	f = fixture();
	const { from, to, search } = f;
	const inner = path.join(from, "sub", "inner"), elsewhere = path.join(path.dirname(from), "elsewhere"), outside = path.join(elsewhere, "inner");
	fs.mkdirSync(inner, { recursive: true }); fs.mkdirSync(outside, { recursive: true });
	put(path.join(from, "sub", "leaf"), "in"); put(path.join(elsewhere, "leaf"), "out");
	fs.symlinkSync(inner, path.join(search, "bridge"));
	const absolute = path.join(search, "absolute"), relative = path.join(search, "relative"), escaped = path.join(search, "escaped");
	fs.symlinkSync(`${search}/bridge/../leaf`, absolute);
	fs.symlinkSync("bridge/../leaf", relative);
	fs.symlinkSync(path.relative(from, outside), path.join(from, "portal"));
	fs.symlinkSync(`${from}/portal/../leaf`, escaped);
	const portal = path.join(search, "portal");
	fs.symlinkSync(path.relative(search, path.join(from, "portal")), portal);
	const missing = path.join(search, "missing");
	fs.symlinkSync(`${from}/not-there/../sub/leaf`, missing);
	const plain = path.join(search, "plain");
	fs.symlinkSync(`${from}/../elsewhere/leaf`, plain);
	const p = f.plan();
	expect(p.changes).toContainEqual(expect.objectContaining({ id: `link:${absolute}`, new: path.join(to, "sub", "leaf") }));
	expect(p.changes).toContainEqual(expect.objectContaining({ id: `link:${relative}`, new: path.relative(search, path.join(to, "sub", "leaf")) }));
	expect(p.changes).toContainEqual(expect.objectContaining({ id: `link:${escaped}`, new: `${to}/portal/../leaf` }));
	expect(p.changes).toContainEqual(expect.objectContaining({ id: `link:${portal}`, new: path.relative(search, path.join(to, "portal")) }));
	expect(p.changes).toContainEqual(expect.objectContaining({ id: `link:${plain}`, new: path.join(elsewhere, "leaf") }));
	expect(p.changes.some(c => c.id === `link:${missing}`)).toBe(false);
	expect(f.apply(p)).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.realpathSync(absolute)).toBe(fs.realpathSync(relative));
	expect(fs.readFileSync(relative, "utf8")).toBe("in");
	expect(fs.readFileSync(escaped, "utf8")).toBe("out");
	expect(fs.realpathSync(portal)).toBe(outside);
	expect(fs.readFileSync(plain, "utf8")).toBe("out");
});

test("an absolute link through an unaffected outside alias keeps its raw target", () => {
	f = fixture();
	const target = path.join(f.search, "outside"), alias = path.join(f.search, "outside-alias");
	put(target, "outside");
	fs.symlinkSync(target, alias);
	fs.symlinkSync(alias, path.join(f.from, "keep-link"));
	const p = f.plan();
	expect(p.changes.some(c => c.id === `link:${f.from}/keep-link`)).toBe(false);
	expect(f.apply(p).outcome).toBe("success");
	expect(fs.readlinkSync(path.join(f.to, "keep-link"))).toBe(alias);
});

test("plan and check omit absent optional roots without losing references", () => {
	f = fixture();
	const missing = path.join(f.root, "missing"), ref = path.join(f.search, "profile");
	put(ref, f.from);
	const env = { SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([missing, f.search]) }, p = f.plan([], env);
	expect(p.searched.complete).toBe(true);
	expect(p.searched.roots).not.toContain(missing);
	expect(p.searched.coverage).toContainEqual({ root: f.search, complete: true });
	expect(p.found).toEqual([{ file: ref, lines: 1 }]);
	expect(f.apply(p).outcome).toBe("success");
	const r = f.json<{ found: Hit[]; searched: Search }>(["check", "--exec-id", "test-exec"], undefined, env);
	expect(r.searched.complete).toBe(true);
	expect(r.searched.roots).not.toContain(missing);
	expect(r.searched.coverage).toContainEqual({ root: f.to, complete: true });
	expect(r.found).toEqual([{ file: ref, lines: 1 }]);
});

test("Git config origins separate included and shared URLs from editable local URLs", () => {
	f = fixture();
	const { from, to, root, search } = f, other = path.join(root, "other");
	const include = path.join(search, "include.cfg"), global = path.join(search, "shared.cfg");
	put(include, `[remote "included"]\nurl = ${from}\n`);
	put(global, `[remote "shared"]\npushurl = ${from}\n`);
	repo(other);
	git(other, "config", "include.path", include);
	git(other, "config", "remote.private.url", from);
	const env = { GIT_CONFIG_GLOBAL: global, GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "remote.command.url", GIT_CONFIG_VALUE_0: from };
	const p = f.plan([other], env);
	expect(p.changes.filter(c => c.kind === "remote").map(c => c.id)).toEqual([`remote:${other}:private:fetch`]);
	expect(p.manual.map(r => [r.kind, r.file])).toEqual([["remote_config", other], ["remote_config", include], ["remote_config", global]]);
	expect(p.found).toEqual([]);
	expect(f.apply(p, "remotes", env)).toMatchObject({ outcome: "success", failed: [] });
	expect(git(other, "config", "remote.private.url")).toBe(to);
	expect(fs.readFileSync(include, "utf8")).toContain(from);
	expect(fs.readFileSync(global, "utf8")).toContain(from);
	put(include, `[remote "included"]\nurl = ${to}\n`);
	const check = f.json<{ manual: Manual[] }>(["check", "--exec-id", "remotes"], undefined, env);
	expect(check.manual.map(r => r.file)).toEqual([other, global]);
});

test("the check after the move still names a nested repository's shared remote config", () => {
	f = fixture();
	const { from, search } = f, app = path.join(from, "app"), include = path.join(search, "include.cfg");
	put(include, `[remote "included"]\nurl = ${from}/bare.git\n`);
	repo(app);
	git(app, "config", "include.path", include);
	const p = f.plan();
	expect(p.manual.filter(r => r.kind === "remote_config").map(r => r.file)).toEqual([include]);
	expect(f.apply(p, "nested")).toMatchObject({ outcome: "success", failed: [] });
	const check = f.json<{ manual: Manual[] }>(["check", "--exec-id", "nested"]);
	expect(check.manual.filter(r => r.kind === "remote_config").map(r => r.file)).toEqual([include]);
});

test("a local Git config that another known project includes stays unchanged", () => {
	f = fixture();
	const a = path.join(f.root, "private"), b = path.join(f.root, "reader");
	repo(a); repo(b);
	const shared = path.join(a, ".git", "config");
	git(a, "config", "remote.origin.url", f.from);
	git(b, "config", "include.path", shared);
	const p = f.plan([a, b]);
	expect(p.changes.map(c => c.id)).toEqual(["omp"]);
	expect(p.manual.map(row => [row.kind, row.file])).toEqual([["remote_config", shared]]);
	expect(f.apply(p).outcome).toBe("success");
	expect(git(a, "config", "remote.origin.url")).toBe(f.from);
});

test("pip user-site finds editable direct URL, egg-link and path file evidence", () => {
	f = fixture();
	const base = path.join(f.home, "user-python"), site = path.join(base, "lib", "python3.13", "site-packages");
	const pth = path.join(site, "first.pth"), egg = path.join(site, "second.egg-link"), direct = path.join(site, "third-1.0.dist-info", "direct_url.json");
	put(pth, path.relative(site, f.from) + "\n");
	put(egg, f.from + "\n.\n");
	put(direct, { url: `file://${f.from}`, dir_info: { editable: true } });
	put(path.join(site, "regular-1.dist-info", "direct_url.json"), { url: `file://${f.from}`, dir_info: { editable: false } });
	put(path.join(site, "unrelated.pth"), `import arbitrary_code(${JSON.stringify(f.from)})\n`);
	const env = { PYTHONUSERBASE: base }, p = f.plan([], env);
	expect(p.manual.filter(r => r.kind === "pip").map(r => r.file)).toEqual([pth, egg, direct]);
	expect(f.apply(p).outcome).toBe("success");
	put(pth, f.to + "\n");
	const check = f.json<{ manual: Manual[] }>(["check", "--exec-id", "test-exec"], undefined, env);
	expect(check.manual.filter(r => r.kind === "pip").map(r => r.file)).toEqual([egg, direct]);
});

test("pip inspects the active and other projects' virtual environments or reports incomplete coverage", () => {
	f = fixture();
	const env = path.join(f.root, "active-env"), other = path.join(f.root, "other-project"), nested = path.join(other, "tools", "custom-env");
	const activePth = path.join(env, "lib/python3.13/site-packages/active.pth");
	const otherLink = path.join(nested, "lib/python3.12/site-packages/nested.egg-link");
	put(activePth, `${f.from}\n`);
	put(path.join(nested, "pyvenv.cfg"));
	put(otherLink, `${f.from}\n.\n`);
	const active = { VIRTUAL_ENV: env }, p = f.plan([other], active);
	expect(p.manual.filter(row => row.kind === "pip").map(row => row.file)).toEqual([activePth, otherLink]);
	const missing = path.join(f.root, "vanished-env");
	const incomplete = f.plan([other], { VIRTUAL_ENV: missing });
	expect(incomplete.searched.coverage).toContainEqual({ root: missing, complete: false });
	expect(incomplete.manual.filter(row => row.kind === "pip").map(row => row.file)).toEqual([otherLink]);
	expect(f.apply(p).outcome).toBe("success");
	put(activePth, `${f.to}\n`);
	const check = f.json<{ manual: Manual[] }>(["check", "--exec-id", "test-exec"], undefined, active);
	expect(check.manual.filter(row => row.kind === "pip").map(row => row.file)).toEqual([otherLink]);
});

test("Dropbox excludes ignored data and omits sizes when xattr cannot read it", () => {
	f = fixture();
	const cloud = path.join(f.home, "Library", "CloudStorage", "Dropbox-fixture"), to = path.join(cloud, "app");
	fs.mkdirSync(cloud, { recursive: true });
	const ignored = path.join(f.from, "node_modules");
	put(path.join(ignored, "payload"), "x".repeat(64 * 1024));
	put(path.join(f.from, ".venv", "payload"), "y".repeat(24 * 1024));
	if (process.platform === "darwin") expect(Bun.spawnSync(["/usr/bin/xattr", "-w", "com.dropbox.ignored", "1", ignored]).exitCode).toBe(0);
	else put(path.join(f.bin, "xattr"), `#!/bin/sh\nprintf '%s: com.dropbox.ignored\\n' '${ignored}'\n`, 0o755);
	const read = () => f!.json<Plan>(["plan", "--from", f!.from, "--to", to], undefined,
		{ SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS: "1" }).sync.find(row => row.service === "Dropbox")!;
	const row = read();
	expect(row).toMatchObject({ root: cloud, generated_names: [".venv"] });
	expect(row.size!).toBeLessThan(64 * 1024);
	put(path.join(f.bin, "xattr"), "#!/bin/sh\nexit 1\n", 0o755);
	const unknown = read();
	expect(unknown.end).toBe("into");
	expect(unknown).not.toHaveProperty("size");
	expect(unknown).not.toHaveProperty("generated");
});

test("a key written twice after the plan stops a move before the folder moves", () => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(f.to) }], placements: { [f.from]: "work" } });
	const plan = f.plan();
	put(f.spheres, fs.readFileSync(f.spheres, "utf8").replace('"version":2', '"version":2,"note":1,"note":2'));
	const r = f.apply(plan, "twice");
	expect(r).toMatchObject({ outcome: "refused", moved: false, resume: { state: "allowed" } });
	expect(r.refused).toStartWith("In the spheres file ");
	expect([fs.existsSync(f.from), f.callsCount()]).toEqual([true, 0]);
});
