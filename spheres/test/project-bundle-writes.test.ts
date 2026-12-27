import { dlopen } from "bun:ffi";
import { randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, manifest, read, skill, write } from "./kit-engine-fixture";

const start = (folder: string, ...destinations: string[]) => ({ op: "attach-bundle", newProject: true, inProjects: [folder], destinations });
const direct = (id = randomUUID()) => ["plan", "-", `--direct=${id}`, "--yes", "--json", "--view"];
const cli = path.resolve(import.meta.dir, "../../bin/simul");

test("one start sets the ordered bundles without starting omp, and one Undo restores the exact file", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), alias = f.rel("alias"), id = randomUUID();
		fs.mkdirSync(path.join(folder, ".git"), { recursive: true });
		write(path.join(folder, ".DS_Store"), "");
		fs.symlinkSync(f.b, alias);
		skill(f.a, "one");
		skill(f.b, "two");
		const original = JSON.stringify(JSON.parse(read(f.policy)));
		write(f.policy, original);
		// Exercise the CLI that normally asks omp for its version and then checks the projects.
		fs.chmodSync(write(f.rel("bin/omp"), '#!/bin/sh\n: > "$HOME/omp-started"\nexit 1\n'), 0o755);
		const result = Bun.spawnSync([process.execPath, cli, "kit", ...direct(id)], {
			env: { ...f.env, PATH: `${f.rel("bin")}:/usr/bin:/bin` }, stdin: Buffer.from(JSON.stringify(start(folder, alias, f.a, f.b))),
		});
		expect(result.exitCode).toBe(0);
		const done = JSON.parse(result.stdout.toString());
		expect(done).toMatchObject({ id, phase: "done", surprises: [], selection: [{ name: "b", path: f.b }, { name: "a", path: f.a }] });
		expect(done.warnings).not.toContain("Other projects are unchecked");
		expect(fs.existsSync(f.rel("omp-started"))).toBe(false);
		expect(JSON.parse(read(f.policy)).projects).toEqual({ "~/app": { bundles: ["~/b", "~/a"] } });
		expect(f.ok(["history"]).entries).toMatchObject([{ id, request: { op: "attach-bundle", inProjects: [folder] },
			draft: { selection: [{ name: "b" }, { name: "a" }] } }]);
		f.undo(done);
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});

test("a start takes off only what it names and keeps the rest of an old entry, across aliases and moved bundles", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), kit = f.rel("config/simul/kit"), docs = path.join(kit, "bundles/docs");
		fs.mkdirSync(folder);
		fs.symlinkSync(folder, f.rel("alias"));
		fs.symlinkSync(f.a, f.rel("link"));
		skill(docs, "notes");
		const extensions = path.join(f.env.PI_CODING_AGENT_DIR, "extensions");
		fs.mkdirSync(extensions);
		fs.symlinkSync(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"), path.join(extensions, "simul-spheres.ts"));
		const raw = JSON.parse(read(f.policy));
		raw.editors = { simul: { kit_folder: "~/config/simul/kit", adopted_bundles: { docs: { source: "~/source", entries: ["skills"] } } } };
		raw.lists.Local = { items: ["skill:notes"] };
		raw.projects = { [folder]: { deny: ["Local"], custom: 7, bundles: ["~/old", "~/source", "~/link"] },
			"~/alias": { bundles: [f.a, "~/stale"], extra: true }, "~/other": { bundles: ["~/old"] } };
		json(f.policy, raw);
		const original = read(f.policy);
		// The start names the project by its link. `a` is there by two spellings, `docs` by the path before its move.
		const done = f.ok(direct(), { ...start(f.rel("alias"), f.a, f.b), without: [f.rel("source"), f.rel("stale")] });
		expect(done).toMatchObject({ phase: "done", op: "attach-bundle", selection: [{ name: "b" }], warnings: [`Use ${f.b} in ${folder}`,
			`Stop using ${docs} in ${folder}`, `Stop using ${f.rel("stale")} in ${folder}`] });
		expect(JSON.parse(read(f.policy)).projects).toEqual({ [folder]: { deny: ["Local"], custom: 7, bundles: ["~/old", "~/link"] },
			"~/alias": { bundles: [f.a, "~/b"], extra: true }, "~/other": { bundles: ["~/old"] } });
		f.undo(done);
		expect(read(f.policy)).toBe(original);
		// Either path of the moved bundle adds it once, at its place now.
		const fresh = f.rel("fresh");
		fs.mkdirSync(fresh);
		for (const paths of [[f.rel("source")], [docs, f.rel("source")]]) {
			f.ok(direct(), start(fresh, ...paths));
			expect(JSON.parse(read(f.policy)).projects["~/fresh"]).toEqual({ bundles: ["~/config/simul/kit/bundles/docs"] });
		}
	} finally { f.close(); }
});

test("a start that only takes off prunes the entry, and one with nothing to change writes no file; the first bundle can create one", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), bundle = f.rel("config/simul/kit/bundles/notes");
		fs.mkdirSync(folder);
		skill(bundle, "notes");
		const original = read(f.policy);
		json(f.policy, { ...JSON.parse(original), projects: { "~/app": { bundles: ["~/missing"] } } });
		const held = read(f.policy);
		expect(f.ok(direct(), { ...start(folder), without: [f.a] })).toMatchObject({ unchanged: true });
		expect(read(f.policy)).toBe(held);
		const draft = f.plan({ ...start(folder), without: [f.rel("missing")] });
		expect(draft.phase).toBe("planned");
		expect(f.ok(["apply", draft.id, draft.effect, "--yes"])).toMatchObject({ phase: "done", after: { projects: [] }, changes: [] });
		expect(read(f.policy)).toBe(original);
		expect(f.ok(["history"]).entries).toMatchObject([{ draft: { op: "detach-bundle", selection: [{ name: "missing" }] } }]);
		fs.unlinkSync(f.policy);
		expect(f.ok(direct(), start(folder))).toEqual({ version: 1, phase: "done", unchanged: true, id: null });
		expect(fs.existsSync(f.policy)).toBe(false);
		const created = f.ok(direct(), start(folder, bundle));
		expect(JSON.parse(read(f.policy))).toEqual({ version: 2, owner: "tools", spheres: [],
			projects: { "~/app": { bundles: ["~/config/simul/kit/bundles/notes"] } } });
		f.undo(created);
		expect(fs.existsSync(f.policy)).toBe(false);
	} finally { f.close(); }
});

test("a retry leaves the policy file and its one Undo alone and records no new draft", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), retry = randomUUID();
		fs.mkdirSync(folder);
		const request = start(folder, f.b, f.a);
		const done = f.ok(direct(), request), before = fs.statSync(f.policy, { bigint: true });
		for (const id of [done.id, retry])
			expect(f.ok(direct(id), request)).toEqual({ version: 1, phase: "done", unchanged: true, id: null });
		f.refuse(direct(done.id), /already has a change/, start(folder, f.a));
		expect(fs.statSync(f.policy, { bigint: true })).toMatchObject({ ino: before.ino, mtimeNs: before.mtimeNs });
		expect(f.ok(["history"]).entries?.map(row => row.id)).toEqual([done.id]);
		f.refuse(["recover", retry], /No Kit operation/);
	} finally { f.close(); }
});

test("the new project shortcut refuses other operations, mixed scopes and invalid bundle lists", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), original = read(f.policy);
		fs.mkdirSync(folder);
		const request = start(folder, f.a);
		for (const fields of [{ op: "detach-bundle" }, { newProject: false }, { newProject: undefined }, { spheres: [] }, { destination: f.a },
			{ inProjects: [] }, { inProjects: [folder, folder] }, { destinations: undefined }, { destinations: f.a }, { without: f.a }])
			f.refuse(direct(), /attach-bundle/, { ...request, ...fields });
		for (const destinations of [["~/a"], [f.a, null], [7]]) f.refuse(direct(), /absolute path/, { ...request, destinations });
		f.refuse(direct(), /not home, a sphere folder/, start(f.aProject, f.a));
		f.refuse(direct(), /existing project folder/, start(f.rel("missing"), f.a));
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});

test("a nonempty project or one unavailable bundle refuses the whole start without writing", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), original = read(f.policy);
		fs.mkdirSync(folder);
		for (const invalid of [f.env.PI_CODING_AGENT_DIR, f.rel("missing")])
			f.refuse(direct(), /This project cannot use this bundle/, start(folder, f.a, invalid));
		write(path.join(folder, ".env"), "test");
		f.refuse(direct(), /project folder is not empty/, start(folder, f.a, f.b));
		expect(read(f.policy)).toBe(original);
		expect(f.ok(["history"]).entries).toEqual([]);
	} finally { f.close(); }
});

test("a roster write while the start takes the policy lock survives both the new list and Undo", async () => {
	const f = fixture();
	const gate = f.rel("gate"), folder = f.rel("app");
	fs.mkdirSync(gate);
	const changed = { ...JSON.parse(read(f.policy)), editors: { simul: { last: "b" } }, projects: { "~/app": { bundles: ["~/old"] } } };
	// The shell lock stops just before publication. Change the same field too, so a stale patch cannot apply.
	const watcher = fs.watch(gate, () => {
		if (!fs.existsSync(f.rel("gate/staged")) || fs.existsSync(f.rel("gate/publish"))) return;
		json(f.policy, changed);
		write(f.rel("gate/publish"), "");
	});
	try {
		fs.mkdirSync(folder);
		const run = Bun.spawn([process.execPath, cli, "kit", ...direct()], {
			env: { ...f.env, SIMUL_SPHERES_LOCK_TEST_GATE: gate }, stdin: Buffer.from(JSON.stringify(start(folder, f.a, f.b))), stdout: "pipe",
		});
		const done = await new Response(run.stdout).json();
		expect(await run.exited).toBe(0);
		expect(done.phase).toBe("done");
		expect(JSON.parse(read(f.policy))).toEqual({ ...changed, projects: { "~/app": { bundles: ["~/old", "~/a", "~/b"] } } });
		f.undo(done);
		expect(JSON.parse(read(f.policy))).toEqual(changed);
	} finally { watcher.close(); f.close(); }
});

test("recovery settles a list that the start wrote as one change with one Undo, also once the project has files", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), original = read(f.policy);
		fs.mkdirSync(folder);
		for (const point of ["effect:0", "receipt:0", "done"]) {
			const id = randomUUID();
			expect(f.cli(direct(id), start(folder, f.a, f.b), point).crash).toBe("SIGKILL");
			const file = write(path.join(folder, "README.md"), "# App\n");
			const done = f.ok(["recover", id, "finish", "--yes"]);
			expect(done.phase).toBe("done");
			expect(JSON.parse(read(f.policy)).projects).toEqual({ "~/app": { bundles: ["~/a", "~/b"] } });
			f.undo(done);
			expect(read(f.policy)).toBe(original);
			fs.unlinkSync(file);
		}
	} finally { f.close(); }
});

test("recovery never writes the list of a start that is over: it only puts the change back", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), original = read(f.policy);
		fs.mkdirSync(folder);
		for (const point of ["pending", "intent:0", "scratch-written:0", "prepared:0", "staged:0"]) {
			const id = randomUUID();
			expect(f.cli(direct(id), start(folder, f.a), point).crash).toBe("SIGKILL");
			expect(f.ok(["recover", id]).actions).toEqual(["keep", "put-back"]);
			f.refuse(["recover", id, "finish", "--yes"], /start that chose these bundles ended/);
			expect(read(f.policy)).toBe(original);
			expect(f.ok(["recover", id, "put-back", "--yes"]).phase).toBe("done");
			expect(f.ok(["history"]).entries).toEqual([]);
			expect(fs.readdirSync(path.dirname(f.policy)).filter(name => name.startsWith(".kit-write"))).toEqual([]);
		}
		// Someone took the list out again, in the same file, before the recovery.
		const id = randomUUID();
		expect(f.cli(direct(id), start(folder, f.a), "effect:0").crash).toBe("SIGKILL");
		fs.writeFileSync(f.policy, original);
		f.refuse(["recover", id, "finish", "--yes"], /start that chose these bundles ended/);
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});

test.if(Boolean(Bun.which("chezmoi")))("recovery does not deploy the list of a start that is over, and takes it out of the chezmoi source", () => {
	const f = fixture();
	try {
		const chez = Bun.which("chezmoi")!, root = f.rel("chez-source"), destination = f.rel("config");
		const config = { binary: chez, source: root, destination, config: write(f.rel("chez-conf/config.toml"), ""),
			state: f.rel("chez-state.db"), cache: f.rel("chez-cache") };
		const folder = f.rel("app"), original = read(f.policy), source = write(path.join(root, path.relative(destination, f.policy)), original);
		fs.mkdirSync(folder);
		Bun.spawnSync([chez, "-S", root, "-D", destination, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
			"--refresh-externals=never", "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: f.policy, source, exact: true, config });
		for (const point of ["effect:0", "receipt:0", "intent:1"]) {
			const id = randomUUID();
			expect(f.cli(direct(id), start(folder, f.a), point).crash).toBe("SIGKILL");
			expect(read(source)).not.toBe(original);
			f.refuse(["recover", id, "finish", "--yes"], /start that chose these bundles ended/);
			expect(read(f.policy)).toBe(original);
			expect(f.ok(["recover", id]).actions).toEqual(["keep", "put-back"]);
			expect(f.ok(["recover", id, "put-back", "--yes"]).phase).toBe("done");
			expect([read(source), read(f.policy)]).toEqual([original, original]);
		}
		// The list reached the spheres file: recovery only records it.
		const id = randomUUID();
		expect(f.cli(direct(id), start(folder, f.a), "effect:1").crash).toBe("SIGKILL");
		const done = f.ok(["recover", id, "finish", "--yes"]);
		expect(JSON.parse(read(f.policy)).projects).toEqual({ "~/app": { bundles: ["~/a"] } });
		f.undo(done);
		expect([read(source), read(f.policy)]).toEqual([original, original]);
		// Recovery still opens when the source is gone.
		const lost = randomUUID();
		expect(f.cli(direct(lost), start(folder, f.a), "intent:1").crash).toBe("SIGKILL");
		fs.unlinkSync(source);
		expect(f.ok(["recover", lost]).actions).toEqual(["finish", "keep"]);
		expect(f.ok(["recover", lost, "keep", "--yes"]).phase).toBe("kept");
	} finally { f.close(); }
}, 60_000);

test("a start waits for another Kit command, and another change does not", async () => {
	const f = fixture();
	const libc = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", { flock: { args: ["i32", "i32"], returns: "i32" } });
	const folder = f.rel("app");
	fs.mkdirSync(folder);
	f.ok(["history"]);
	fs.mkdirSync(f.rel("state/simul/kit-journal"), { recursive: true, mode: 0o700 });
	const fd = fs.openSync(f.rel("state/simul/kit-journal/.lock"), fs.constants.O_CREAT | fs.constants.O_RDWR, 0o600);
	try {
		expect(libc.symbols.flock(fd, 2 | 4)).toBe(0);
		f.refuse(direct(), /Another Kit command/, { op: "attach-bundle", destination: f.a, inProjects: [folder] });
		const preload = write(f.rel("waits.ts"), 'const nap = Bun.sleepSync; Bun.sleepSync = ms => { process.stderr.write("waits\\n"); nap(ms); };\n');
		const run = Bun.spawn([process.execPath, "--preload", preload, cli, "kit", ...direct()], { env: f.env,
			stdin: Buffer.from(JSON.stringify(start(folder, f.a))), stdout: "pipe", stderr: "pipe" });
		const { value } = await run.stderr.getReader().read();
		expect(new TextDecoder().decode(value)).toStartWith("waits\n");
		expect(libc.symbols.flock(fd, 8)).toBe(0);
		expect((await new Response(run.stdout).json()).phase).toBe("done");
	} finally { fs.closeSync(fd); f.close(); }
});

test("a project in Other gets only its own bundle; direct attach, detach and Undo touch only the spheres file", () => {
	const f = fixture();
	try {
		const one = f.rel("other/one"), two = f.rel("other/two");
		for (const dir of [one, two]) fs.mkdirSync(dir, { recursive: true });
		write(path.join(one, ".omp/config.yml"), "skills:\n  ignoredSkills: [quiet]\n");
		const notes = skill(f.a, "notes"), quiet = skill(f.a, "quiet");
		const original = read(f.policy), untouched = manifest([one, two, f.a]);
		const request = { op: "attach-bundle", destination: f.a, inProjects: [one], projects: [two] };
		const attach = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], request);
		expect(attach).toMatchObject({ phase: "done", surprises: [] });
		expect(attach.after.projects.find(row => row.path === one)).toMatchObject({ spheres: [], bundles: [f.a] });
		const cells = attach.after.projects.find(row => row.path === one)!.cells;
		expect(cells.find(cell => cell.path === notes)?.open).toBe(true);
		expect(cells.find(cell => cell.path === quiet)?.open).toBe(false);
		expect(attach.after.projects.find(row => row.path === two)?.cells.some(cell => cell.path === notes)).toBe(false);
		expect(JSON.parse(read(f.policy))).toEqual({ ...JSON.parse(original), projects: { "~/other/one": { bundles: ["~/a"] } } });
		expect(f.ok(["history"]).entries?.find(row => row.id === attach.id)).toMatchObject({ request: { inProjects: [one] } });
		const attached = read(f.policy);
		const detach = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], { op: "detach-bundle", destination: f.a, inProjects: [one] });
		expect(detach).toMatchObject({ phase: "done", surprises: [] });
		expect(detach.after.projects.find(row => row.path === one)?.cells.some(cell => cell.path === notes)).toBe(false);
		expect(read(f.policy)).toBe(original);
		f.undo(detach);
		expect(read(f.policy)).toBe(attached);
		f.undo(attach);
		expect(read(f.policy)).toBe(original);
		expect(manifest([one, two, f.a])).toEqual(untouched);
	} finally { f.close(); }
});

test("first attach can create a policy without a sphere, but cannot replace an invalid or hand-owned file", () => {
	const f = fixture();
	try {
		const project = f.rel("other"), destination = f.rel("config/simul/kit/bundles/notes");
		fs.mkdirSync(project);
		const item = skill(destination, "notes");
		const request = { op: "attach-bundle", destination, inProjects: [project] };
		fs.unlinkSync(f.policy);
		const draft = f.plan(request);
		expect(draft.after.projects.find(row => row.path === project)?.cells.find(cell => cell.path === item)?.open).toBe(true);
		f.apply(draft);
		expect(JSON.parse(read(f.policy))).toEqual({ version: 2, owner: "tools", spheres: [],
			projects: { "~/other": { bundles: ["~/config/simul/kit/bundles/notes"] } } });
		f.undo(draft);
		expect(fs.existsSync(f.policy)).toBe(false);
		for (const text of ["{", JSON.stringify({ version: 2, owner: "hand", spheres: [] })]) {
			write(f.policy, text);
			f.refuse(["plan", "-"], /spheres file|owner/i, request);
			expect(read(f.policy)).toBe(text);
		}
	} finally { f.close(); }
});

test("project bundle edits reuse the existing key, append in order and preserve denies and unrelated data", () => {
	const f = fixture();
	try {
		const one = f.rel("bp/one"), sibling = f.rel("bp/two"), alias = f.rel("alias"), first = f.rel("first");
		for (const dir of [one, sibling, first]) fs.mkdirSync(dir);
		fs.symlinkSync(one, alias);
		const extensions = path.join(f.env.PI_CODING_AGENT_DIR, "extensions");
		fs.mkdirSync(extensions);
		fs.symlinkSync(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"), path.join(extensions, "simul-spheres.ts"));
		const file = skill(f.a, "notes"), denied = skill(f.a, "publish");
		const raw = JSON.parse(read(f.policy));
		raw.lists.Local = { items: ["skill:publish"] };
		raw.projects = { [one]: { deny: ["Local"], bundles: [first], custom: { keep: 7 } }, "~/bp/two": { custom: true } };
		raw.extra = { label: "untouched" };
		json(f.policy, raw);
		const before = read(f.policy);
		const request = { op: "attach-bundle", destination: f.a, inProjects: [alias] };
		const attach = f.plan(request);
		const project = attach.after.projects.find(row => row.path === one)!;
		expect(project).toMatchObject({ bundles: [f.b, first, f.a] });
		expect(project.cells.find(cell => cell.path === denied)?.open).toBe(false);
		expect(project.cells.find(cell => cell.path === file)?.open).toBe(true);
		for (const dir of [f.bProject, sibling])
			expect(attach.after.projects.find(row => row.path === dir)?.cells.some(cell => cell.path === file)).toBe(false);
		f.apply(attach);
		raw.projects[one].bundles.push("~/a");
		expect(JSON.parse(read(f.policy))).toEqual(raw);
		f.refuse(["plan", "-"], /already has this project bundle/, { ...request, inProjects: [one] });
		const detach = f.plan({ ...request, op: "detach-bundle" });
		f.apply(detach);
		expect(read(f.policy)).toBe(before);
		f.undo(detach);
		expect(JSON.parse(read(f.policy))).toEqual(raw);
	} finally { f.close(); }
});

test("detaching a missing bundle removes only its assignment, including duplicate spellings, and Undo restores the original bytes", () => {
	const f = fixture();
	try {
		const folder = f.rel("bp/one"), missing = f.rel("missing");
		fs.mkdirSync(folder);
		const raw = JSON.parse(read(f.policy));
		raw.projects = { "~/bp/one": { bundles: ["~/missing", missing], other: 1 }, [folder]: { bundles: [f.a, "~/missing/."] },
			"~/elsewhere": { bundles: ["~/missing"] } };
		json(f.policy, raw);
		const original = read(f.policy);
		const request = { op: "detach-bundle", destination: missing, inProjects: [folder] };
		const detach = f.plan(request);
		f.apply(detach);
		expect(JSON.parse(read(f.policy)).projects).toEqual({ "~/bp/one": { other: 1 }, [folder]: { bundles: [f.a] },
			"~/elsewhere": { bundles: ["~/missing"] } });
		f.refuse(["plan", "-"], /does not have this project bundle/, request);
		f.refuse(["plan", "-"], /cannot use this bundle/, { ...request, op: "attach-bundle" });
		f.undo(detach);
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});

test("Undo restores a pruned project before its child after another policy edit", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("app/sub"), { recursive: true });
		const raw = JSON.parse(read(f.policy));
		const projects = { "~/app": { bundles: ["~/a"] }, "~/app/sub": { bundles: ["~/b"] } };
		json(f.policy, { ...raw, projects });
		const draft = f.plan({ op: "detach-bundle", destination: f.a, inProjects: [f.rel("app")] });
		f.apply(draft);
		const after = JSON.parse(read(f.policy));
		expect(Object.keys(after.projects)).toEqual(["~/app/sub"]);
		after.projects["~/other"] = { note: "kept" };
		json(f.policy, after);
		f.undo(draft);
		const restored = JSON.parse(read(f.policy)).projects;
		expect(Object.keys(restored)).toEqual(["~/app", "~/app/sub", "~/other"]);
		expect(restored).toEqual({ ...projects, "~/other": { note: "kept" } });
	} finally { f.close(); }
});

test("Stop using can remove a link after the project becomes a sphere root", () => {
	const f = fixture();
	try {
		const raw = JSON.parse(read(f.policy));
		fs.symlinkSync(f.b, f.rel("alias"));
		json(f.policy, { ...raw, projects: { "~/ap": { bundles: ["~/alias"] } } });
		const request = { destination: f.rel("alias"), inProjects: [f.aProject] };
		f.refuse(["plan", "-"], /not home, a sphere folder/, { ...request, op: "attach-bundle" });
		const draft = f.plan({ ...request, op: "detach-bundle" });
		f.apply(draft);
		expect(JSON.parse(read(f.policy))).toEqual(raw);
		expect(fs.realpathSync(f.rel("alias"))).toBe(f.b);
	} finally { f.close(); }
});

test("a sphere attachment survives project detach and the draft explains why the bundle still loads", () => {
	const f = fixture();
	try {
		const folder = f.rel("ap/one"), file = skill(f.a, "notes");
		fs.mkdirSync(folder);
		const request = { op: "detach-bundle", destination: f.a, inProjects: [folder] };
		f.refuse(["plan", "-"], /does not have this project bundle/, request);
		const raw = JSON.parse(read(f.policy));
		json(f.policy, { ...raw, projects: { "~/ap/one": { bundles: ["~/a"] } } });
		const before = read(f.policy);
		const draft = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], request);
		expect(draft.phase).toBe("planned");
		expect(draft.surprises?.some(line => line.includes("still gets"))).toBe(true);
		expect(draft.after.projects.find(row => row.path === folder)?.cells.find(cell => cell.path === file)?.open).toBe(true);
		expect(read(f.policy)).toBe(before);
		f.apply(draft);
		expect(JSON.parse(read(f.policy))).toEqual(raw);
	} finally { f.close(); }
});

test("a second project reached below the target requires review, and a stale draft cannot overwrite a changed assignment", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), nested = f.rel("app/tools");
		fs.mkdirSync(nested, { recursive: true });
		skill(f.a, "notes");
		const before = read(f.policy);
		const draft = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"],
			{ op: "attach-bundle", destination: f.a, inProjects: [folder], projects: [nested] });
		expect(draft.phase).toBe("planned");
		expect(draft.surprises?.some(line => line.includes(nested))).toBe(true);
		expect(read(f.policy)).toBe(before);
		const changed = { ...JSON.parse(before), projects: { "~/app": { bundles: [f.b] } } };
		json(f.policy, changed);
		f.refuse(["apply", draft.id, draft.effect, "--yes"], /draft changed/i);
		expect(JSON.parse(read(f.policy))).toEqual(changed);
	} finally { f.close(); }
});

test("Kit refuses broad, mixed or invalid scopes and unknown, managed or non-sphere bundles", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), alias = f.rel("root-link"), ancestor = f.rel("group");
		fs.mkdirSync(folder);
		fs.mkdirSync(ancestor);
		fs.symlinkSync(f.aProject, alias);
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].auto_adds = [{ kind: "folder", value: "~/group/sub" }];
		raw.spheres[0].bundles.push(f.aProject, ancestor);
		json(f.policy, raw);
		json(path.join(f.b, "kit-source.json"), { version: 1, kind: "kit-source", removed: true });
		const original = read(f.policy);
		const request = { op: "attach-bundle", destination: f.a, inProjects: [folder] };
		for (const inProjects of [[], [folder, folder], folder, null])
			f.refuse(["plan", "-"], /one project/, { ...request, inProjects });
		for (const op of ["attach-bundle", "detach-bundle"])
			f.refuse(["plan", "-"], /one project/, { ...request, op, spheres: ["b"] });
		f.refuse(["plan", "-"], /one project/, { op: "detach-bundle", destination: f.a, spheres: ["a"] });
		for (const dir of ["/", f.root, f.aProject, alias, ancestor])
			f.refuse(["plan", "-"], /not home, a sphere folder/, { ...request, inProjects: [dir] });
		f.refuse(["plan", "-"], /existing project folder/, { ...request, inProjects: [f.rel("missing")] });
		f.refuse(["plan", "-"], /absolute path/, { ...request, inProjects: ["app"] });
		f.refuse(["plan", "-"], /absolute path/, { ...request, destination: "~/a" });
		for (const destination of [f.shelf, f.env.PI_CODING_AGENT_DIR, folder, f.b, f.aProject, ancestor])
			f.refuse(["plan", "-"], /cannot use this bundle/, { ...request, destination });
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});
