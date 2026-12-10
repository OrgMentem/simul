import { createHash } from "node:crypto";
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

for (const op of ["add", "update", "adopt"] as const) {
	test(`An interrupted source ${op} recovers at every Apply boundary and can Undo`, () => {
		const points = ["pending", "done"];
		for (const [index, point] of points.entries()) {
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
				if (index === 0) {
					const { steps } = f.ok<SourceReceipt>(["recover", draft.id, "--json"]);
					expect(steps.length).toBeGreaterThan(0);
					for (const [step] of steps.entries()) points.push(`intent:${step}`, `effect:${step}`, `receipt:${step}`);
				}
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
		}
	}, 25_000);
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
		f.source("configure", { id: installed.id, login: true });
		const next = remote.markdown("A file fixture still does not need a login.");
		fs.rmSync(hookMarker, { force: true });
		expect(f.check(installed.id).row.commit).toBe(next);
		expect(called()).toEqual([]);
	} finally { f.close(); }
});
