import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { digest, type Plan } from "../src/move/common.ts";
import { changesFixture, fixture, git, manualFixture, moveClock, put, repo, type Fixture } from "./move-fixture.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

test("plan refuses unsafe endpoints without writing state", () => {
	f = fixture();
	const { from, to, root, moves, json } = f;
	const get = (from: string, to: string) => json<Plan>(["plan", "--from", from, "--to", to]);
	const taken = path.join(root, "taken"), link = path.join(root, "link"), file = path.join(root, "file");
	fs.mkdirSync(taken); fs.symlinkSync(from, link); put(file);
	expect(get(from, taken).refuse).toBe("exists");
	expect(get(file, to).refuse).toBe("not_dir");
	expect(get(link, to).refuse).toBe("symlink");
	expect(get(from, link).refuse).toBe("symlink");
	expect(get(from, path.join(from, "child")).refuse).toBe("inside");
	expect(get(from, from).refuse).toBe("same");
	expect(get(from, path.join(root, "missing", "app")).refuse).toBe("no_parent");
	const remoteFs = ["/dev/shm", "/dev"].find(p => fs.existsSync(p) && fs.statSync(p).dev !== fs.statSync(from).dev);
	if (remoteFs) expect(get(from, path.join(remoteFs, path.basename(root))).refuse).toBe("cross_fs");
	expect(fs.existsSync(moves)).toBe(false);
	expect(f.callsCount()).toBe(0);
});

test("plan finds edits, F's file search, and manual rows without duplicate references", () => {
	f = fixture();
	const { other, wt, link, abs } = changesFixture(f);
	manualFixture(f);
	const { from, to, root, search } = f;
	const config = path.join(search, "has:colon.json"), make = path.join(other, "sub", "Makefile");
	put(config, `${from} ${from}\n${from}\n`);
	put(make, from);
	put(path.join(other, "sub", "notes.txt"), from);
	for (const p of ["backups/settings", "logs/settings", "sessions/settings", "blobs/settings", "store.db-shm", "x.jsonl", "x.log", "node_modules/cache"])
		put(path.join(search, p), from);
	put(path.join(from, "build", "ignored.txt"), from);
	put(path.join(search, "huge.txt"), from + "x".repeat(1024 * 1024));
	// This checks the Docker result, not how fast the fixture commands run.
	const p = f.plan([other], moveClock());
	expect(p.refuse).toBeNull();
	expect(p.searched.complete).toBe(true);
	expect(p.changes.map(c => c.id)).toEqual(["omp", `wt:${wt}`, `link:${abs}`, `link:${path.join(from, "self")}`, `link:${link}`,
		`remote:${other}:origin:fetch`, `remote:${other}:origin:push`, "spheres"].sort((a, b) => {
		const kinds = ["omp", "wt:", "link:", "remote:", "spheres"];
		return kinds.findIndex(k => a.startsWith(k)) - kinds.findIndex(k => b.startsWith(k)) || (a < b ? -1 : 1);
	}));
	expect(p.manual.map(row => row.kind)).toEqual(["cmake", "direnv", "docker", "mise", "mise", "pipenv", "pipx", "poetry", "uv_tool", "venv"]);
	expect(p.manual.find(m => m.kind === "docker")?.compose).toEqual([{ project: "real-name", files: [`${to}/compose.yaml`, `${root}/extra.yaml`], cwd: to }]);
	expect(p.found).toEqual([{ file: make, lines: 1 }, { file: config, lines: 3 }]);
	expect(fs.existsSync(f.moves)).toBe(false);
	expect(fs.readlinkSync(abs)).toBe(`${from}/child`);
});

test("consent binds the edits but not findings, manual rows or search coverage", () => {
	f = fixture();
	const { other } = changesFixture(f);
	put(path.join(f.search, "one"), f.from);
	put(path.join(f.search, "two"), f.from);
	const p = f.plan([other, f.from]);
	expect(f.plan([f.from, other, other]).id).toBe(p.id);
	expect(digest({ ...p, changes: [...p.changes].reverse() })).toBe(p.id);
	put(path.join(f.search, "one"), `${f.from}\n${f.from}`);
	put(path.join(f.from, ".envrc"), "# a newly discovered manual row\n");
	const revised = f.plan([other, f.from]);
	expect(revised.found).not.toEqual(p.found);
	expect(revised.manual).not.toEqual(p.manual);
	expect(revised.id).toBe(p.id);
	const cut = f.plan([other, f.from], { SIMUL_MOVE_TEST_SEARCH_MS: "0" });
	expect(cut.searched.complete).toBe(false);
	expect(cut.found).toEqual([]);
	expect(cut.id).toBe(p.id);
	const altered = { ...p, changes: p.changes.map(c => c.kind === "link" ? { ...c, desired: "/wrong" } : c) };
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "tamper"], altered).stderr).toContain("different consent digest");
	expect(f.callsCount()).toBe(0);
});

test("a reference-search budget cut keeps links, remotes and other planned edits", () => {
	f = fixture();
	const { other } = changesFixture(f);
	const idle = path.join(f.root, "idle");
	fs.mkdirSync(idle);
	const normal = f.plan([other]);
	const tight = { SIMUL_MOVE_TEST_SEARCH_MS: "0" };
	const cut = f.plan([idle, other], tight);
	expect(cut).toMatchObject({ id: normal.id, changes: normal.changes, changes_complete: true, change_projects: [other] });
	expect(cut.projects).toContain(idle);
	expect(cut.searched.timed_out).toContain(f.from);
	const added = path.join(idle, "new-link");
	fs.symlinkSync(f.from, added);
	const next = f.plan([idle, other], tight);
	expect(next.change_projects).toEqual([idle, other]);
	expect(next.changes).toContainEqual(expect.objectContaining({ id: `link:${added}` }));
	expect(next.id).not.toBe(normal.id);
});

test("edit discovery repairs ordinary links but leaves marked environments alone outside the source", () => {
	f = fixture();
	const other = path.join(f.root, "other"), ordinary = path.join(other, "Cache", "link");
	const venv = path.join(other, "unusual-name"), managed = path.join(venv, "link");
	const sourceManaged = path.join(f.from, ".uv-cache", "link"), cache = path.join(other, ".uv-cache", "link");
	const editable = path.join(venv, "lib/python3.13/site-packages/sample-1.dist-info/direct_url.json");
	put(path.join(venv, "pyvenv.cfg"), "home = /usr/bin\n");
	put(editable, { url: `file://${f.from}`, dir_info: { editable: true } });
	for (const link of [ordinary, managed, sourceManaged, cache]) {
		fs.mkdirSync(path.dirname(link), { recursive: true });
		fs.symlinkSync(f.from, link);
	}
	const p = f.plan([other]);
	expect(p).toMatchObject({ refuse: null, changes_complete: true, searched: { complete: true, skipped: [".uv-cache", "Python virtual environments"] } });
	expect(p.changes.filter(change => change.kind === "link").map(change => change.path)).toEqual([ordinary, sourceManaged].sort());
	expect(p.manual).toContainEqual(expect.objectContaining({ kind: "pip", file: editable }));
	expect(f.apply(p)).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.realpathSync(ordinary)).toBe(f.to);
	expect(fs.realpathSync(path.join(f.to, ".uv-cache", "link"))).toBe(f.to);
	for (const link of [managed, cache]) expect(fs.readlinkSync(link)).toBe(f.from);
});

test("sync distinguishes roots, excludes ignored content, and honors the Mac switch", () => {
	f = fixture();
	const { home, from, to, root, json } = f;
	const config = path.join(root, "syncthing.xml"), out = path.dirname(from), into = path.dirname(to);
	put(config, `<?xml version="1.0"?><configuration><!-- <folder path="/wrong"/> -->
	<folder id="out" path="${out}"><device id="self"/><device id="tablet"/></folder>
	<folder id="in" path="${into}"><device id="self"/><device id="tablet"/><device id="laptop"/></folder>
	<device id="unrelated"/></configuration>`);
	put(path.join(into, ".stignore"), "// user file\n#include extras.ignore\n");
	put(path.join(into, "extras.ignore"), "node_modules\n");
	put(path.join(from, "node_modules", "payload"), "y".repeat(20_000));
	put(path.join(from, ".venv", "payload"), "x".repeat(20_000));
	put(path.join(from, "archive.nosync", "payload"), "z".repeat(20_000));
	const env = { SIMUL_MOVE_SYNCTHING_CONFIG: config, SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS: "1" };
	const p = f.plan([], env);
	expect(p.sync).toEqual([
		{ service: "Syncthing", identity: `Syncthing:${config}:out`, root: out, devices: 1, end: "out" },
		{ service: "Syncthing", identity: `Syncthing:${config}:in`, root: into, devices: 2, end: "into", size: expect.any(Number), generated: expect.any(Number), generated_names: [".venv"] },
	]);
	expect(json<Plan>(["plan", "--from", from, "--to", path.join(out, "next")], undefined, env).sync).toEqual([]);
	const drive = path.join(home, "Library/Mobile Documents/com~apple~CloudDocs");
	const desktop = path.join(home, "Desktop"), docs = path.join(home, "Documents");
	for (const dir of [drive, desktop, docs]) fs.mkdirSync(dir, { recursive: true });
	const planTo = (p: string, e = env) => json<Plan>(["plan", "--from", from, "--to", p], undefined, e);
	const iCloud = planTo(path.join(desktop, "app")).sync.find(r => r.service === "iCloud Drive")!;
	expect(iCloud).toMatchObject({ end: "into", root: drive, generated_names: [".venv", "node_modules"] });
	expect(iCloud.size!).toBeLessThan(60_000);
	expect(planTo(path.join(desktop, "app"), { ...env, SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS: "0" }).sync.some(r => r.service === "iCloud Drive")).toBe(false);
	const cloud = path.join(home, "Library/CloudStorage/GoogleDrive-fixture");
	fs.mkdirSync(cloud, { recursive: true });
	expect(planTo(path.join(cloud, "app")).sync).toContainEqual(expect.objectContaining({ service: "Google Drive", end: "into", root: cloud }));
	expect(json<Plan>(["plan", "--from", desktop, "--to", path.join(docs, "next")], undefined, env).sync).toEqual([]);
});

test("search skips a missing optional root and reports a subprocess timeout", () => {
	f = fixture();
	const missing = path.join(f.root, "not-there");
	const pMissing = f.plan([], { SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([missing]) });
	expect(pMissing.searched.complete).toBe(true);
	expect(pMissing.searched.roots).not.toContain(missing);
	expect(pMissing).toMatchObject({ changes_complete: true, refuse: null });
	put(path.join(f.bin, "rg"), "#!/bin/sh\nexec sleep 30\n", 0o755);
	// A child that never returns a result exercises the real subprocess timeout.
	const p = f.plan([], { SIMUL_MOVE_TEST_SEARCH_MS: "400" });
	expect(p.searched.complete).toBe(false);
	expect(p.searched.incomplete).toContain(f.from);
	expect(p.searched.timed_out).toContain(f.from);
	expect(p.searched.unreadable).toBeUndefined();
}, 120_000);

test("a move back accepts a roster with the destination and another absent project", () => {
	f = fixture();
	const { other } = changesFixture(f);
	const missing = path.join(f.root, "missing-project");
	expect(f.apply(f.plan([f.from, other]), "out")).toMatchObject({ outcome: "success", failed: [] });
	const p = f.json<Plan>(["plan", "--from", f.to, "--to", f.from, "--projects", "-"], [f.to, f.from, missing, other]);
	expect(p).toMatchObject({ refuse: null, changes_complete: true });
	expect(p.searched.complete).toBe(true);
	expect(p.projects).toContain(f.from);
	expect(p.projects).toContain(missing);
	expect(p.searched.roots).not.toContain(f.from);
	expect(p.searched.roots).not.toContain(missing);
	expect(f.apply(p, "back")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.existsSync(f.from)).toBe(true);
	expect(fs.existsSync(f.to)).toBe(false);
});

test("an edit-discovery timeout refuses to move without invoking omp", () => {
	f = fixture();
	const link = path.join(f.search, "late-link");
	fs.symlinkSync(f.from, link);
	expect(f.plan().changes).toContainEqual(expect.objectContaining({ kind: "link", path: link }));
	const p = f.plan([], { SIMUL_MOVE_TEST_DISCOVERY_MS: "0" });
	expect(p).toMatchObject({ changes_complete: false, refuse: "changes_incomplete", refuse_at: f.from });
	const tampered = { ...p, refuse: null };
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "invalid-coverage"], { ...tampered, id: digest(tampered) }).stderr)
		.toContain("different consent digest");
	expect(f.apply(p)).toMatchObject({ moved: false, outcome: "refused", refused: "changes_incomplete" });
	expect(fs.realpathSync(link)).toBe(f.from);
	expect(fs.existsSync(f.to)).toBe(false);
	expect(f.callsCount()).toBe(0);
});

test("search reports the path of an unreadable file without reporting a timeout", () => {
	f = fixture();
	const file = path.join(f.home, ".viminfo");
	put(file, f.from);
	put(path.join(f.bin, "rg"), `#!/bin/sh
for arg; do last=$arg; done
if [ "$last" = '${file}' ]; then printf 'rg: %s: Permission denied (os error 13)\\n' "$last" >&2; exit 2; fi
exit 1
`, 0o755);
	const p = f.plan([], { SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([file]) });
	expect(p.searched.unreadable).toEqual([file]);
	expect(p.searched.timed_out).toBeUndefined();
	expect(p.searched.coverage).toContainEqual({ root: file, complete: false });
	expect(p.changes_complete).toBe(true);
});

test("search omits omp terminal breadcrumbs, not similarly named folders elsewhere", () => {
	f = fixture();
	const agent = f.env.PI_CODING_AGENT_DIR;
	const note = path.join(agent, "notes.txt"), projectFile = path.join(f.from, "terminal-sessions", "notes.txt");
	for (const file of [note, projectFile, path.join(agent, "terminal-sessions", "ttys004")]) put(file, f.from);
	const p = f.plan([], { SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([agent]) });
	expect(p.found).toEqual([{ file: note, lines: 1 }]);
	expect(p.inside).toEqual({ count: 1, lines: 1, files: [{ file: projectFile, lines: 1 }] });
	expect(p.searched.complete).toBe(true);
});

test("search lists settings files inside the folder and only counts its other files", () => {
	f = fixture();
	const before = f.plan();
	const history = path.join(f.from, "notes", "history.md"), settings = path.join(f.from, "config", "app.toml");
	const rule = path.join(f.from, ".agents", "rules", "paths.md"), outside = path.join(f.search, "launch.txt");
	put(history, `${f.from}\n${f.from}\n`);
	for (const file of [settings, rule, outside]) put(file, f.from);
	const p = f.plan();
	expect(p.found).toEqual([rule, settings, outside].sort().map(file => ({ file, lines: 1 })));
	expect(p.inside).toEqual({ count: 1, lines: 2, files: [{ file: history, lines: 2 }] });
	expect(p.id).toBe(before.id);
	expect(f.cmd(["plan", "--from", f.from, "--to", f.to, "--search-ms", "30001"]).stderr).toContain("--search-ms");
	expect(f.json<Plan>(["plan", "--from", f.from, "--to", f.to, "--search-ms", "0"]).searched.complete).toBe(false);
});

test("a slow root cannot use up the search, and the folder itself comes last", () => {
	f = fixture();
	const slow = path.join(f.root, "slow"), fast = path.join(f.root, "fast");
	const trace = path.join(f.root, "search-order");
	put(path.join(slow, "big.txt"), f.from);
	put(path.join(fast, "hit.conf"), f.from);
	put(path.join(f.bin, "rg"), `#!/bin/sh
if [ "$PWD" = '${fast}' ]; then printf 'hit.conf\\000%s\\n' 1; exit 0; fi
exit 1
`, 0o755);
	const p = f.plan([], { SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([slow, fast]), SIMUL_MOVE_TEST_SEARCH_MS: "600",
		...moveClock({ [slow]: 900, [fast]: 100, [f.from]: 900 }, trace) });
	expect(p.found).toEqual([{ file: path.join(fast, "hit.conf"), lines: 1 }]);
	expect(fs.readFileSync(trace, "utf8").trimEnd().split("\n")).toEqual([slow, fast, f.from]);
	expect(p.searched.timed_out).toEqual([f.from, slow].sort());
});

test("plan reports its checks for the sheet while it runs", () => {
	f = fixture();
	const file = path.join(f.root, "progress.json");
	f.json<Plan>(["plan", "--from", f.from, "--to", f.to, "--progress", file]);
	expect(JSON.parse(fs.readFileSync(file, "utf8"))).toEqual({ links: "done", search: "done" });
	expect(fs.readdirSync(f.root).filter(name => name.startsWith("progress.json."))).toEqual([]);
});

test("configuration search skips stores and inactive releases but keeps live references", () => {
	f = fixture();
	const config = f.env.XDG_CONFIG_HOME, agent = f.env.PI_CODING_AGENT_DIR;
	const live = ["app/settings.toml", "app/versions/v2.0.0-edge.1/config.yml", "app/samples/versions/v1.0/real.ini", "session-tools/launch.sh"];
	for (const file of live) put(path.join(config, file), f.from);
	for (const file of ["app/versions/v1.0.0/config.yml", "app/session-snapshots/state", "app/node-compile-cache/entry",
		"app/stream.ndjson", "app/state.SQLITE3-wal", "app/lookup.dbm", "app/backup/state.txt", "app/events.LOG", "app/asset.WASM",
		"sample-venv/pyvenv.cfg", "sample-venv/lib/unused.py"])
		put(path.join(config, file), f.from);
	put(path.join(config, "app/binary-config"), `\0${f.from}`);
	put(path.join(config, "app/large.txt"), `${f.from}${"x".repeat(1024 * 1024)}`);
	put(path.join(agent, "custom-session-files", "extensionless"), f.from);
	put(path.join(agent, "rules", "live.md"), f.from);
	fs.symlinkSync("versions/v2.0.0-edge.1", path.join(config, "app/current"));
	const p = f.plan([], { SIMUL_MOVE_SEARCH_ROOTS: undefined });
	const found = p.found.filter(row => row.file.startsWith(`${config}/`) || row.file.startsWith(`${agent}/`));
	expect(found.map(row => row.file)).toEqual([...live.map(file => path.join(config, file)), path.join(agent, "rules", "live.md")].sort());
	expect(p.searched.coverage).toEqual(expect.arrayContaining([{ root: agent, complete: true }, { root: config, complete: true }]));
});

test("an ordinary project's remotes cost one git call, and other shapes still ask git where they are", () => {
	f = fixture();
	const { from, root, bin } = f;
	repo(from);
	const plain = path.join(root, "plain"), main = path.join(root, "main"), linked = path.join(root, "linked-wt"), damaged = path.join(root, "damaged");
	for (const dir of [plain, main]) { repo(dir); git(dir, "remote", "add", "origin", from); }
	git(main, "worktree", "add", "-qb", "linked-wt", linked);
	fs.mkdirSync(path.join(damaged, ".git"), { recursive: true });
	const log = path.join(root, "git-calls"), real = Bun.which("git")!;
	put(path.join(bin, "git"), `#!/bin/sh\nprintf '%s %s\\n' "$PWD" "$1" >> '${log}'\nexec '${real}' "$@"\n`, 0o755);
	const plan = f.plan([plain, linked, damaged]);
	expect(plan.changes_complete).toBe(true);
	expect(plan.changes.filter(change => change.kind === "remote").map(change => change.repo)).toContain(plain);
	const calls = (dir: string) => fs.readFileSync(log, "utf8").trim().split("\n").filter(line => line.startsWith(`${dir} `)).map(line => line.slice(dir.length + 1));
	expect(calls(plain)).toEqual(["config"]);
	expect(calls(linked)).toContain("rev-parse");
	expect(calls(damaged)).toEqual(["rev-parse"]);
});

test("a project whose repository Git does not open leaves the plan incomplete", () => {
	f = fixture();
	const { from, root, bin } = f;
	const newer = path.join(root, "newer");
	repo(newer);
	git(newer, "remote", "add", "origin", from);
	git(newer, "config", "core.repositoryformatversion", "99");
	const refused = f.plan([newer]);
	expect(refused.changes_complete).toBe(false);
	expect(refused.refuse).toBe("changes_incomplete");
	// A Git that cannot run (a Mac without its developer tools) exits 1 too.
	const plain = path.join(root, "plain");
	repo(plain);
	git(plain, "remote", "add", "origin", from);
	put(path.join(bin, "git"), "#!/bin/sh\necho 'xcrun: error: invalid active developer path' >&2\nexit 1\n", 0o755);
	const broken = f.plan([plain]);
	expect(broken.changes_complete).toBe(false);
	expect(broken.refuse).toBe("changes_incomplete");
});

test("a repository Git passes over does not take the remotes of the one above it", () => {
	f = fixture();
	const { from, root } = f;
	const outer = path.join(root, "outer"), inner = path.join(outer, "inner");
	repo(outer); repo(inner);
	for (const dir of [outer, inner]) git(dir, "remote", "add", "origin", from);
	const objects = path.join(inner, ".git", "objects");
	fs.chmodSync(objects, 0o600);
	try {
		const plan = f.plan([inner]);
		expect(plan.changes.filter(change => change.kind === "remote")).toEqual([]);
	} finally { fs.chmodSync(objects, 0o755); }
});

test("plan keeps a placement while the folder rules would give other allows or another display", () => {
	f = fixture();
	const { from, to, spheres } = f;
	const move = (allow: string) => {
		put(spheres, { version: 2, owner: "tools", lists: { a: { restricted: true, items: [] }, b: { restricted: true, items: [] } },
			spheres: [{ name: "one", projects_folder: path.dirname(to), allow: ["a"] }, { name: "two", projects_folder: path.dirname(to), allow: [allow] }],
			placements: { [from]: "one" } });
		const change = f!.plan().changes.find(c => c.kind === "spheres_file")!;
		return { placements: change.desired.placements, drops: change.drops };
	};
	// The tie gives both spheres' allows; only the placement holds the project to one's.
	expect(move("b")).toEqual({ placements: { [to]: "one" }, drops: [] });
	expect(move("a")).toEqual({ placements: {}, drops: [{ path: to, sphere: "one" }] });
});
