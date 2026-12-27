import { createCipheriv, createHash } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { read } from "./kit-engine-fixture";
import { json, skillFile, skillName, sourceFixture, upstreamPath, write, type SourceDraft, type SourceReceipt } from "./kit-source-fixture";

interface InstallLock {
	lock: string;
	installed: string;
	original: object;
	remaining: object;
}

function makeInstall(f: { rel: (...p: string[]) => string; aProject: string; env: { XDG_STATE_HOME: string }; git: (cwd: string, ...args: string[]) => string },
	remote: { url: string; initial: string; cwd: string; file: (...p: string[]) => string }, scope: "project" | "global" | "legacy global"): InstallLock {
	const project = scope === "project";
	const lock = project ? path.join(f.aProject, "skills-lock.json") : scope === "global" ?
		path.join(f.env.XDG_STATE_HOME, "skills/.skill-lock.json") : f.rel(".agents/.skill-lock.json");
	const installed = project ? path.join(f.aProject, ".agents/skills", skillName) : f.rel(".agents/skills", skillName);
	fs.mkdirSync(path.dirname(installed), { recursive: true });
	fs.cpSync(path.dirname(remote.file("SKILL.md")), installed, { recursive: true });
	let lockHash: { computedHash: string } | { skillFolderHash: string; installedAt: string; updatedAt: string };
	if (project) {
		// Vercel v2 frames fixture files as path, NUL, byte count, NUL, and contents.
		const hash = createHash("sha256");
		for (const name of fs.readdirSync(installed).sort()) {
			const bytes = fs.readFileSync(path.join(installed, name));
			hash.update(`${name}\0${bytes.length}\0`).update(bytes);
		}
		lockHash = { computedHash: hash.digest("hex") };
	} else lockHash = {
		skillFolderHash: f.git(remote.cwd, "rev-parse", `HEAD:${upstreamPath}`),
		installedAt: "2026-01-01T00:00:00.000Z", updatedAt: "2026-01-01T00:00:00.000Z",
	};
	const entry = { source: remote.url, sourceType: "git", sourceUrl: remote.url, commit: remote.initial,
		skillPath: `${upstreamPath}/SKILL.md`, ref: "main",
		...lockHash,
	};
	const sibling = { ...entry, skillPath: "skills/other/SKILL.md" };
	const original = { version: project ? 2 : 3, skills: { [skillName]: entry, other: sibling } };
	json(lock, original);
	return { lock, installed, original, remaining: { ...original, skills: { other: sibling } } };
}

for (const scope of ["project", "global", "legacy global"] as const) {
	test(`Adopt a ${scope} lock entry at its recorded commit and Undo the adoption`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), setup = makeInstall(f, remote, scope);
			const later = remote.markdown("A newer upstream commit is not the install.");
			const untouchedPolicy = read(f.policy), installed = path.join(setup.installed, "SKILL.md");
			expect(f.list([f.aProject]).imports).toContainEqual(expect.objectContaining({
				lock: setup.lock, scope: scope === "project" ? "project" : "global", name: skillName, commit: remote.initial,
			}));
			const { draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] });
			expect(read(installed)).toBe(remote.base);
			expect(JSON.parse(read(setup.lock))).toEqual(setup.original);
			f.apply(draft);
			const accepted = f.current(draft.source.id);
			expect(accepted.commit).not.toBe(later);
			expect(accepted.commit).toBe(remote.initial);
			expect(read(skillFile(accepted))).toBe(remote.base);
			expect(fs.existsSync(setup.installed)).toBe(false);
			expect(JSON.parse(read(setup.lock))).toEqual(setup.remaining);
			f.undo(draft.id);
			expect(read(installed)).toBe(remote.base);
			expect(read(path.join(setup.installed, "guide.txt"))).toBe("Fixture reference.\n");
			expect(JSON.parse(read(setup.lock))).toEqual(setup.original);
			expect(f.list([f.aProject]).sources).toEqual([]);
			expect(JSON.parse(read(f.policy))).toEqual(JSON.parse(untouchedPolicy));
		} finally { f.close(); }
	});
}

test("Adopt removes an indirect agent link and Undo restores its relative target", () => {
	const f = sourceFixture();
	try {
		const setup = makeInstall(f, f.remote(), "global");
		const slots = f.rel(".claude/skills"), alias = path.join(slots, skillName), target = `shared/${skillName}`;
		fs.mkdirSync(slots, { recursive: true });
		fs.symlinkSync(path.dirname(setup.installed), path.join(slots, "shared"));
		fs.symlinkSync(target, alias);
		const { draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a", "b"] });
		f.apply(draft);
		expect(fs.readdirSync(slots)).not.toContain(skillName);
		f.undo(draft.id);
		expect(fs.readlinkSync(alias)).toBe(target);
		expect(fs.realpathSync(alias)).toBe(setup.installed);
	} finally { f.close(); }
});

test("Adopt refuses a changed install without trashing it or changing the lock", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), setup = makeInstall(f, remote, "project");
		const installed = write(path.join(setup.installed, "guide.txt"), "A local edit not from the lock.\n");
		const result = f.run(["source", "adopt", "-", "--json"], { lock: setup.lock, name: skillName, spheres: ["a"] });
		if (result.status === 0 || !result.stdout) throw new Error(result.detail);
		expect(JSON.parse(result.stdout).refused).toBeTruthy();
		expect(read(installed)).toBe("A local edit not from the lock.\n");
		expect(JSON.parse(read(setup.lock))).toEqual(setup.original);
		expect(f.list([f.aProject]).sources).toEqual([]);
	} finally { f.close(); }
});

test.each([
	["the installed skill", /The installed skill changed; make a new adoption draft/,
		(installed: string) => write(path.join(installed, "guide.txt"), "Edited after the draft.\n")],
	["a link to the installed skill", /An installed skill link changed; make a new adoption draft/,
		(_installed: string, alias: string) => { fs.unlinkSync(alias); fs.symlinkSync("elsewhere", alias); }],
	["the set of links to the installed skill", /The links to the installed skill changed; make a new adoption draft/,
		(installed: string, alias: string) => {
			const added = path.resolve(path.dirname(alias), "../../.codex/skills", skillName);
			fs.mkdirSync(path.dirname(added), { recursive: true });
			fs.symlinkSync(installed, added);
		}],
	["an indirect link to the installed skill", /The links to the installed skill changed; make a new adoption draft/,
		(installed: string, alias: string) => {
			const slots = path.resolve(path.dirname(alias), "../../.codex/skills");
			fs.mkdirSync(slots, { recursive: true });
			fs.symlinkSync(path.dirname(installed), path.join(slots, "shared"));
			fs.symlinkSync(`shared/${skillName}`, path.join(slots, skillName));
		}],
])("Adopt moves nothing after %s changed since the draft", (_what, refusal, change) => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), setup = makeInstall(f, remote, "global");
		const alias = f.rel(".claude/skills", skillName);
		fs.mkdirSync(path.dirname(alias), { recursive: true });
		fs.symlinkSync(setup.installed, alias);
		const { draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a", "b"] });
		change(setup.installed, alias);
		const result = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(result.stdout).toMatch(refusal);
		expect(fs.existsSync(path.join(setup.installed, "SKILL.md"))).toBe(true);
		expect(JSON.parse(read(setup.lock))).toEqual(setup.original);
	} finally { f.close(); }
});

test("Move to Kit starts with each sphere that has the install ticked, and its draft names a sphere that loses it", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), setup = makeInstall(f, remote, "global");
		const row = f.list().imports.find(row => row.lock === setup.lock && row.name === skillName);
		expect(row?.spheres.slice().sort()).toEqual(["a", "b"]);
		const narrow = f.source<{ draft: SourceDraft & { surprises?: string[] } }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] }).draft;
		expect(narrow.surprises).toContain(`b loses ${skillName}`);
		f.source("close", { draft: narrow.id });
		const all = f.source<{ draft: SourceDraft & { surprises?: string[] } }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a", "b"] }).draft;
		expect(all.surprises?.filter(line => line.includes("lose"))).toEqual([]);
	} finally { f.close(); }
});

// One test per crash point: each case restarts the real CLI several times, so a
// loop over every boundary in one test adds up past the gate's limit under load.
// The step count is fixed per operation; the "pending" case checks it against
// the plan, so a new step fails here instead of going untested.
const applySteps = { add: 3, update: 3, adopt: 5 } as const;
for (const op of ["add", "update", "adopt"] as const) {
	const steps = applySteps[op];
	const points = ["pending", "done", ...Array.from({ length: steps }, (_, step) => [`intent:${step}`, `effect:${step}`, `receipt:${step}`]).flat()];
	for (const point of points) test(`An interrupted source ${op} recovers at every Apply boundary and can Undo (${point})`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), policy = JSON.parse(read(f.policy));
			let draft: SourceDraft;
			let expectedCommit = remote.initial;
			let setup: InstallLock | undefined;
			if (op === "update") {
				const installed = f.install(remote.url);
				f.source("configure", { id: installed.id, setting: "tell" });
				expectedCommit = remote.markdown();
				f.check(installed.id);
				({ draft } = f.source<{ draft: SourceDraft }>("review", { id: installed.id }));
			} else if (op === "adopt") {
				setup = makeInstall(f, remote, "project");
				({ draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] }));
			} else draft = f.prepare(remote.url);
			if (point === "pending") expect(f.ok<SourceReceipt>(["recover", draft.id, "--json"]).steps.length).toBe(steps);
			const interrupted = f.run(["apply", draft.id, draft.effect, "--yes", "--json"], undefined, { SIMUL_KIT_TEST_CRASH: point });
			if (interrupted.signal !== "SIGKILL") throw new Error(`Expected a crash at ${point}: ${interrupted.detail}`);
			expect(f.ok<SourceReceipt>(["recover", draft.id, "finish", "--yes", "--json"]).phase).toBe("done");
			const installed = f.current(draft.source.id);
			expect(installed.commit).toBe(expectedCommit);
			expect(read(skillFile(installed))).toBe(read(remote.file("SKILL.md")));
			expect(f.list().sources.map(source => source.id)).toEqual([installed.id]);
			if (setup) {
				expect(fs.existsSync(setup.installed)).toBe(false);
				expect(JSON.parse(read(setup.lock))).toEqual(setup.remaining);
			}
			expect(f.undo(draft.id).phase).toBe("done");
			if (setup) {
				expect(read(path.join(setup.installed, "SKILL.md"))).toBe(remote.base);
				expect(JSON.parse(read(setup.lock))).toEqual(setup.original);
			}
			if (op === "update") {
				const restored = f.current(installed.id);
				expect(restored.commit).toBe(remote.initial);
				expect(read(skillFile(restored))).toBe(remote.base);
			} else {
				expect(f.list().sources).toEqual([]);
				expect(JSON.parse(read(f.policy))).toEqual(policy);
			}
		} catch (error) {
			throw new Error(`${op}, crash at ${point}: ${error instanceof Error ? error.message : error}`, { cause: error });
		} finally { f.close(); }
	});
}

test("Source fetches do not run a fixture hook, Git filter, or credential helper", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote();
		const hooks = f.rel("hooks"), hookMarker = f.rel("hook-ran"), helperMarker = f.rel("helper-ran"), filterMarker = f.rel("filter-ran");
		const marker = (file: string, target: string) => {
			write(file, `#!/bin/sh\nprintf 'called\\n' >> '${target}'\n`);
			fs.chmodSync(file, 0o755);
			return file;
		};
		for (const hook of ["post-checkout", "reference-transaction"]) {
			marker(path.join(remote.bare, "hooks", hook), hookMarker);
			marker(path.join(hooks, hook), hookMarker);
		}
		f.gitConfig("core.hooksPath", hooks);
		f.gitConfig("filter.fixture.smudge", marker(f.rel("filter.sh"), filterMarker));
		const helper = marker(f.rel("helper.sh"), helperMarker);
		f.gitConfig("credential.helper", helper);
		f.gitConfig(`credential.${new URL(remote.url).origin}.helper`, helper);
		f.gitConfig("credential.https://different.example.invalid.helper", helper);
		const markers = [hookMarker, helperMarker, filterMarker];
		const called = () => markers.filter(file => fs.existsSync(file)).map(file => path.basename(file));
		const installed = f.install(remote.url);
		expect(called()).toEqual([]);
		write(path.join(remote.cwd, ".gitattributes"), "*.md filter=fixture\n");
		const commit = remote.markdown();
		// Publishing the fixture itself can run a receive-side hook. Clear its marker before Kit reads the remote.
		fs.rmSync(hookMarker, { force: true });
		expect(f.check(installed.id).row.commit).toBe(commit);
		expect(called()).toEqual([]);
		f.useLogin(installed.id);
		const next = remote.markdown("A file fixture still does not need a login.");
		fs.rmSync(hookMarker, { force: true });
		expect(f.check(installed.id).row.commit).toBe(next);
		expect(called()).toEqual([]);
	} finally { f.close(); }
});

test("A fetch refuses several individually small objects that exceed the cache budget together", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), cache = f.rel("bounded-cache");
		const git = path.join(import.meta.dir, "../src/kit/source-git.ts"), budget = 8 * 1024 * 1024;
		const run = () => Bun.spawnSync([process.execPath, "-e", `
			import { fetchSource, FetchFailure } from ${JSON.stringify(git)};
			try { console.log(fetchSource(process.argv[1], process.argv[2], "refs/heads/main", undefined, ${budget}).commit); }
			catch (error) { if (!(error instanceof FetchFailure)) throw error; console.error(error.message); process.exit(1); }
		`, cache, remote.url], { env: f.env, stdout: "pipe", stderr: "pipe" });
		const small = run();
		if (!small.success) throw new Error(small.stderr.toString());
		expect(small.stdout.toString().trim()).toBe(remote.initial);
		fs.rmSync(cache, { recursive: true });
		const bytes = Buffer.alloc(1536 * 1024);
		for (let i = 0; i < 6; i++) {
			const cipher = createCipheriv("aes-256-ctr", Buffer.alloc(32, i), Buffer.alloc(16));
			fs.writeFileSync(path.join(remote.cwd, `object-${i}.bin`), cipher.update(bytes));
		}
		remote.publish("Several large objects outside the selected skill");
		const large = run();
		expect(large.exitCode).toBe(1);
		expect(large.stderr.toString()).toContain("exceeds Kit's size or time limit");
		expect(fs.existsSync(path.join(cache, "refs/kit/candidate"))).toBe(false);
		let stored = 0;
		for (const entry of fs.readdirSync(cache, { recursive: true, withFileTypes: true })) {
			if (entry.isFile()) stored += fs.statSync(path.join(entry.parentPath, entry.name)).size;
		}
		expect(stored).toBeLessThanOrEqual(budget);
	} finally { f.close(); }
});

for (const op of ["Add", "Adopt"] as const) {
	test(`${op} Undo still works after Undo replaces the source marker`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), setup = op === "Adopt" ? makeInstall(f, remote, "project") : undefined;
			const draft = setup ? f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] }).draft : f.prepare(remote.url);
			f.apply(draft);
			const before = f.current(draft.source.id);
			if (setup) f.source("pin", { id: before.id, ref: "refs/heads/main" });
			const commit = remote.markdown();
			const { row } = f.check(before.id);
			expect(row.commit).toBe(commit);
			f.undo(row.undo!);
			expect(f.current(before.id).undo).toBe(draft.id);
			f.undo(draft.id);
			expect(f.list().sources).toEqual([]);
			if (setup) expect(JSON.parse(read(setup.lock))).toEqual(setup.original);
		} finally { f.close(); }
	});
}

for (const obstruction of ["missing Trash item", "occupied original folder", "occupied link"] as const) {
	test(`Adopt Undo refuses an ${obstruction} before it writes`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), setup = makeInstall(f, remote, "project");
			const link = path.join(f.aProject, ".claude", "skills", skillName);
			fs.mkdirSync(path.dirname(link), { recursive: true });
			fs.symlinkSync(path.relative(path.dirname(link), setup.installed), link);
			const { draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] });
			f.apply(draft);
			const policy = read(f.policy), lock = read(setup.lock);
			const receipt = f.ok<{ steps: { type: string; paths: string[] }[] }>(["recover", draft.id, "--json"]);
			const trash = receipt.steps.find(step => step.type === "move" || step.type === "retire")?.paths[1];
			if (!trash) throw new Error("The adoption did not record a Trash path");
			if (obstruction === "missing Trash item") fs.rmSync(trash, { recursive: true });
			else if (obstruction === "occupied original folder") write(path.join(setup.installed, "SKILL.md"), "Reinstalled by the operator.\n");
			else fs.symlinkSync(path.dirname(link), link);
			const undo = f.run(["undo", draft.id, "--yes", "--json"]);
			expect(undo.status).toBe(1);
			expect(JSON.parse(undo.stdout).refused).toMatch(/Trash|restore/);
			expect(read(f.policy)).toBe(policy);
			expect(read(setup.lock)).toBe(lock);
			expect(f.current(draft.source.id).commit).toBe(remote.initial);
		} finally { f.close(); }
	});
}

test("The source list offers recovery after an automatic Apply crash", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url), commit = remote.markdown();
		const run = f.run(["source", "check", "-", "--json"], {}, { SIMUL_KIT_TEST_CRASH: "effect:2" });
		if (run.signal !== "SIGKILL") throw new Error(run.detail);
		const notice = f.list().notices.find(row => row.kind === "recovery");
		const id = (notice?.action.request as { id: string } | undefined)?.id;
		expect(notice).toMatchObject({ bundle: before.bundle, name: "upstream", action: { verb: "recover" } });
		if (!id) throw new Error("The recovery notice did not name a journal");
		expect(f.ok<SourceReceipt>(["recover", id, "finish", "--yes", "--json"]).phase).toBe("done");
		expect(f.current(before.id).commit).toBe(commit);
		expect(f.list().notices.some(row => row.kind === "recovery")).toBe(false);
	} finally { f.close(); }
});

test("The source list offers recovery before an interrupted Add publishes a row", () => {
	const f = sourceFixture();
	try {
		const draft = f.prepare(f.remote().url);
		const run = f.run(["apply", draft.id, draft.effect, "--yes", "--json"], undefined, { SIMUL_KIT_TEST_CRASH: "pending" });
		if (run.signal !== "SIGKILL") throw new Error(run.detail);
		const list = f.list();
		expect(list.sources).toEqual([]);
		expect(list.notices).toContainEqual(expect.objectContaining({ kind: "recovery", name: "upstream", bundle: draft.source.bundle,
			action: expect.objectContaining({ verb: "recover", request: { id: draft.id } }) }));
	} finally { f.close(); }
});

test("Invalid lock JSON does not expose the parser token in Import or Apply", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), setup = makeInstall(f, remote, "project");
		const { draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] });
		const token = "fixture_private_token_not_for_output";
		write(setup.lock, `{"version":2,"skills":${token}}\n`);
		expect(f.list([f.aProject]).imports).toContainEqual(expect.objectContaining({ lock: setup.lock, problem: "The skills CLI lock is not valid JSON" }));
		const apply = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(apply.status).toBe(1);
		expect(JSON.parse(apply.stdout).refused).toBe("The source record or skills CLI lock is not valid JSON");
		expect(apply.stdout + apply.stderr).not.toContain(token);
		expect(read(path.join(setup.installed, "SKILL.md"))).toBe(remote.base);
	} finally { f.close(); }
});

test("Move to Kit keeps the exact number in a sibling lock entry", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), setup = makeInstall(f, remote, "project");
		const lock = read(setup.lock).replace('"other": {', '"other": {\n      "exactId": 9007199254740993,');
		write(setup.lock, lock);
		const { draft } = f.source<{ draft: SourceDraft }>("adopt", { lock: setup.lock, name: skillName, spheres: ["a"] });
		f.apply(draft);
		const after = read(setup.lock);
		expect(Object.keys(JSON.parse(after).skills)).toEqual(["other"]);
		expect(/"exactId": (\d+)/.exec(after)?.[1]).toBe("9007199254740993");
		f.undo(draft.id);
		expect(read(setup.lock)).toBe(lock);
	} finally { f.close(); }
});

for (const kind of ["update", "add"]) test(`A check after an Undo of a source ${kind} that stopped before it started keeps the installed generation`, () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		let row = before;
		if (kind === "update") { remote.markdown(); row = f.check(before.id).row; }
		fs.writeFileSync(skillFile(row), read(skillFile(row)) + "\nMY LOCAL NOTE\n");
		const run = f.run(["undo", row.undo!, "--yes", "--json"], undefined, { SIMUL_KIT_TEST_CRASH: "undo-saved" });
		if (run.signal !== "SIGKILL") throw new Error(run.detail);
		f.source("check", {});
		expect(read(skillFile(row))).toContain("MY LOCAL NOTE");
	} finally { f.close(); }
}, 120_000);

test("An Undo that stopped before it started holds no old generation after later updates", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		remote.markdown("one");
		const { row } = f.check(before.id);
		const run = f.run(["undo", row.undo!, "--yes", "--json"], undefined, { SIMUL_KIT_TEST_CRASH: "undo-saved" });
		if (run.signal !== "SIGKILL") throw new Error(run.detail);
		remote.markdown("two");
		f.check(before.id);
		remote.markdown("three");
		f.check(before.id);
		f.check(before.id);
		expect(fs.existsSync(before.generation)).toBe(false);
		expect(fs.existsSync(row.generation)).toBe(false);
	} finally { f.close(); }
}, 300_000);
