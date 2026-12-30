import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { read, skill } from "./kit-engine-fixture";
import { skillFile, skillName, sourceFixture, upstreamPath, write, type Source, type SourceDraft } from "./kit-source-fixture";
import { scopedSourceSkills } from "../src/source-generation";
import type { SpheresFile } from "../src/spheres-file";

const additionalName = "additional-skill", additionalPath = `skills/${additionalName}`;

test("Text only applies a Markdown body, logs the update, and Undo restores the previous generation", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url, ["a", "b"]);
		const policy = read(f.policy), next = remote.markdown();
		const { row, notices } = f.check(before.id);
		expect(row.commit).toBe(next);
		expect(row.generation).not.toBe(before.generation);
		expect(row.spheres.slice().sort()).toEqual(["a", "b"]);
		expect(read(f.policy)).toBe(policy);
		expect(read(skillFile(row))).toBe(read(remote.file("SKILL.md")));
		expect(row.log).toMatchObject({ files: 1, unread: true });
		expect(notices).toContainEqual(expect.objectContaining({ kind: "updated", bundle: before.bundle }));
		expect(row.undo).toBeTruthy();
		f.undo(row.undo!);
		const restored = f.current(before.id);
		expect(restored.commit).toBe(remote.initial);
		expect(read(skillFile(restored))).toBe(remote.base);
		expect(read(f.policy)).toBe(policy);
	} finally { f.close(); }
});

const waitingChanges = [
	{ title: "script contents", file: "run.sh", fields: { script: true, status: "changed" } },
	{ title: "mode only", file: "guide.txt", fields: { beforeMode: "100644", mode: "100755", status: "changed" } },
	{ title: "a link", file: "guide-link.txt", fields: { mode: "120000", status: "added" } },
	{ title: "front matter", file: "SKILL.md", fields: { script: false, status: "changed" } },
] as const;

for (const change of waitingChanges) {
	test(`Text only waits for ${change.title}`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), before = f.install(remote.url);
			const target = remote.file(change.file), live = skillFile(before, change.file);
			const existed = fs.existsSync(live), previous = existed ? read(live) : undefined;
			const mode = existed ? fs.statSync(live).mode : undefined;
			switch (change.title) {
				case "script contents": write(target, "#!/bin/sh\nprintf 'different fixture\\n'\n"); break;
				case "mode only": fs.chmodSync(target, 0o755); break;
				case "a link": fs.symlinkSync("guide.txt", target); break;
				case "front matter": write(target, remote.base.replace("Fixture instructions.", "Changed description.")); break;
			}
			const commit = remote.publish(change.title);
			const { row, notices } = f.check(before.id);
			expect(row.commit).toBe(remote.initial);
			expect(row.pending?.commit).toBe(commit);
			expect(notices).toContainEqual(expect.objectContaining({ kind: "update", bundle: before.bundle }));
			expect(fs.existsSync(live)).toBe(existed);
			if (existed) {
				expect(read(live)).toBe(previous!);
				expect(fs.statSync(live).mode).toBe(mode!);
			}
			const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
			expect(draft.source.spheres).toEqual(["a"]);
			expect(draft.source.files).toContainEqual(expect.objectContaining({ path: change.file, ...change.fields }));
			f.apply(draft);
			const applied = f.current(before.id), updated = skillFile(applied, change.file);
			expect(applied.commit).toBe(commit);
			if (change.title === "a link") expect(fs.readlinkSync(updated)).toBe("guide.txt");
			else if (change.title === "mode only") expect(fs.statSync(updated).mode & 0o111).not.toBe(0);
			else expect(read(updated)).toBe(read(target));
		} finally { f.close(); }
	});
}

for (const setting of ["off", "tell"]) {
	test(`${setting === "off" ? "Off" : "Tell me"} never applies a Markdown update`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), before = f.install(remote.url);
			f.source("configure", { id: before.id, setting });
			const commit = remote.markdown();
			const { checked, row } = f.check(before.id);
			expect(row.commit).toBe(remote.initial);
			expect(read(skillFile(row))).toBe(remote.base);
			if (setting === "off") {
				expect(checked).not.toContain(before.id);
				expect(row.pending).toBeUndefined();
			} else {
				expect(checked).toContain(before.id);
				expect(row.pending?.commit).toBe(commit);
			}
		} finally { f.close(); }
	});
}

test("A force-pushed ref waits for review even under Everything", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "everything" });
		write(remote.file("SKILL.md"), remote.base.replace("Original first paragraph.", "Rewritten history."));
		remote.save("Markdown in a replacement history");
		const commit = f.git(remote.cwd, "commit-tree", "HEAD^{tree}", "-m", "Unrelated root");
		f.git(remote.cwd, "push", "-q", "--force", "origin", `${commit}:refs/heads/main`);
		const { row, notices } = f.check(before.id);
		expect(row.commit).toBe(remote.initial);
		expect(row.pending?.commit).toBe(commit);
		expect(read(skillFile(row))).toBe(remote.base);
		expect(notices).toContainEqual(expect.objectContaining({ kind: "ref-moved", bundle: before.bundle }));
		expect(f.ok(["waiting-updates", "--project", f.aProject, "--json"])).toEqual({
			count: 1, notices: [expect.objectContaining({ kind: "ref-moved", action: expect.objectContaining({ verb: "review", request: { id: before.id } }) })],
		});
		expect(f.ok(["waiting-updates", "--project", f.bProject, "--json"])).toEqual({ count: 0, notices: [] });
		fs.renameSync(remote.bare, `${remote.bare}.removed`);
		expect(f.check(before.id).row.health?.kind).toBe("unreachable");
		expect(f.ok(["waiting-updates", "--project", f.aProject, "--json"])).toEqual({
			count: 1, notices: [expect.objectContaining({ kind: "ref-moved", action: expect.objectContaining({ verb: "review" }) })],
		});
	} finally { f.close(); }
});

test("A deleted remote reports unreachable and keeps the accepted skill", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		fs.renameSync(remote.bare, `${remote.bare}.removed`);
		const { row, notices } = f.check(before.id);
		expect(row.commit).toBe(remote.initial);
		expect(read(skillFile(row))).toBe(remote.base);
		expect(notices).toContainEqual(expect.objectContaining({ kind: "unreachable", bundle: before.bundle }));
	} finally { f.close(); }
});

test("Follow adopts an upstream folder rename and keeps the same spheres", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url, ["a", "b"]);
		const renamed = "skills/renamed-folder", originalPolicy = read(f.policy);
		f.git(remote.cwd, "mv", upstreamPath, renamed);
		const commit = remote.publish("Move the skill to a different folder");
		const { row, notices } = f.check(before.id);
		expect(row.commit).toBe(remote.initial);
		expect(notices).toContainEqual(expect.objectContaining({ kind: "renamed", bundle: before.bundle }));
		fs.renameSync(remote.bare, `${remote.bare}.removed`);
		expect(f.check(before.id).row.health?.kind).toBe("unreachable");
		expect(f.ok(["waiting-updates", "--project", f.bProject, "--json"])).toEqual({
			count: 1, notices: [expect.objectContaining({ kind: "renamed", action: expect.objectContaining({ verb: "follow", request: { id: before.id } }) })],
		});
		const { draft } = f.source<{ draft: SourceDraft }>("follow", { id: before.id });
		expect(draft.source.skills).toContainEqual(expect.objectContaining({ name: skillName, path: renamed }));
		expect(draft.source.renames).toContainEqual({
			from: skillName, to: skillName, fromPath: upstreamPath, toPath: renamed,
		});
		expect(draft.source.spheres.slice().sort()).toEqual(["a", "b"]);
		f.apply(draft);
		const followed = f.current(before.id);
		expect(followed.commit).toBe(commit);
		expect(followed.skills).toContainEqual(expect.objectContaining({ name: skillName, path: renamed }));
		expect(read(skillFile(followed))).toBe(remote.base);
		expect(read(f.policy)).toBe(originalPolicy);
	} finally { f.close(); }
});

test("Text only waits for a new upstream skill and Review installs it only after selection", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		const extra = skill(remote.cwd, additionalName, "New upstream skill.");
		skill(remote.cwd, "unselected-skill", "Another available skill.");
		const commit = remote.publish("Add a skill without changing the installed skill");
		const { row } = f.check(before.id);
		expect(row.commit).toBe(remote.initial);
		expect(row.pending?.commit).toBe(commit);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
		expect(draft.source.available).toContainEqual(expect.objectContaining({ name: additionalName, path: additionalPath }));
		expect(draft.source.skills.map(skill => skill.path)).toEqual([upstreamPath]);
		const { draft: selected } = f.source<{ draft: SourceDraft }>("review", { id: before.id, additions: [additionalPath] });
		expect(selected.source.additions).toEqual([additionalPath]);
		expect(selected.source.skills.map(skill => skill.path).sort()).toEqual([additionalPath, upstreamPath]);
		expect(fs.existsSync(path.join(before.generation, additionalPath))).toBe(false);
		f.apply(selected);
		const applied = f.current(before.id);
		expect(applied.commit).toBe(commit);
		expect(read(path.join(applied.generation, additionalPath, "SKILL.md"))).toBe(read(extra));
		expect(fs.existsSync(path.join(applied.generation, "skills/unselected-skill"))).toBe(false);
		expect(read(skillFile(applied))).toBe(remote.base);
	} finally { f.close(); }
});

test("Text only merges independent local and upstream Markdown edits", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		const local = remote.base.replace("Original final paragraph.", "Local final paragraph.");
		write(skillFile(before), local);
		const commit = remote.markdown();
		const { row } = f.check(before.id);
		expect(row.commit).toBe(commit);
		expect(read(skillFile(row))).toBe(local.replace("Original first paragraph.", "Published paragraph."));
		f.undo(row.undo!);
		expect(read(skillFile(f.current(before.id)))).toBe(local);
	} finally { f.close(); }
});

test("Review shows the merged Markdown that Apply writes, including the local edit", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		const local = remote.base.replace("Original final paragraph.", "Local final paragraph.");
		write(skillFile(before), local);
		remote.markdown();
		f.check(before.id);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
		const file = draft.source.files.find(file => file.path === "SKILL.md")!;
		expect(read(file.mine!)).toBe(local);
		const preview = read(file.theirs!);
		expect(preview).toBe(local.replace("Original first paragraph.", "Published paragraph."));
		f.apply(draft);
		expect(read(skillFile(f.current(before.id)))).toBe(preview);
	} finally { f.close(); }
});

test("A conflict choice cannot replace a later local edit or act on a replacement draft", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url), id = before.id;
		write(skillFile(before), remote.base.replace("Original first paragraph.", "Mine."));
		remote.markdown();
		f.check(id);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id });
		const file = draft.source.files.find(file => file.conflict)!;
		const later = remote.base.replace("Original first paragraph.", "Another edit.");
		write(skillFile(before), later);
		const choices = { [file.key]: "theirs" };
		const changed = f.run(["source", "review", "-", "--json"], { id, draft: draft.id, choices });
		expect(changed.status, changed.detail).toBe(1);
		expect(JSON.parse(changed.stdout).refused).toContain("source files changed");
		const { draft: fresh } = f.source<{ draft: SourceDraft }>("review", { id });
		expect(read(fresh.source.files.find(row => row.key === file.key)!.mine!)).toBe(later);
		for (const verb of ["review", "skip"]) {
			const stale = f.run(["source", verb, "-", "--json"], { id, draft: draft.id, choices });
			expect(stale.status, stale.detail).toBe(1);
			expect(JSON.parse(stale.stdout).refused).toContain("update changed");
		}
		const { draft: mine } = f.source<{ draft: SourceDraft }>("review", { id, draft: fresh.id, choices: { [file.key]: "mine" } });
		f.apply(mine);
		expect(read(skillFile(f.current(id)))).toBe(later);
	} finally { f.close(); }
});

test("Check now recounts conflicts after local edits without accepting a waiting commit", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url), id = before.id;
		f.source("configure", { id, setting: "tell" });
		const commit = remote.markdown();
		expect(f.check(id).row.pending).toMatchObject({ commit, conflicts: 0 });
		write(skillFile(before), remote.base.replace("Original first paragraph.", "Changed locally."));
		const conflict = f.check(id);
		expect(conflict.row.pending).toMatchObject({ commit, conflicts: 1 });
		expect(conflict.notices.some(row => row.kind === "conflict")).toBe(true);
		write(skillFile(before), remote.base);
		f.source("configure", { id, setting: "text" });
		const clean = f.check(id);
		expect(clean.row.pending).toMatchObject({ commit, conflicts: 0 });
		expect(clean.row.commit).toBe(before.commit);
		expect(clean.notices.some(row => row.kind === "conflict")).toBe(false);
	} finally { f.close(); }
});

test("Check now restores the fetch of an update that still waits for review", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url), id = before.id;
		f.source("configure", { id, setting: "tell" });
		const commit = remote.markdown();
		f.check(id);
		const status = () => JSON.parse(read(f.rel("state/simul/kit-sources/status", `${id}.json`)));
		const first = status().pending.candidate;
		fs.rmSync(f.rel("state/simul/kit-sources/fetches", first, "git"), { recursive: true });
		f.check(id);
		const second = status().pending.candidate;
		expect(second).not.toBe(first);
		fs.rmSync(f.rel("state/simul/kit-sources/fetches", second), { recursive: true });
		const { row } = f.check(id);
		expect(row.pending?.commit).toBe(commit);
		expect(row.commit).toBe(before.commit);
		f.apply(f.source<{ draft: SourceDraft }>("review", { id }).draft);
		expect(f.current(id).commit).toBe(commit);
	} finally { f.close(); }
});

test("Conflict choices keep an earlier skill selection and publish the chosen versions", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		const local = remote.base.replace("Original first paragraph.", "Local first paragraph.");
		write(skillFile(before), local);
		const extra = skill(remote.cwd, additionalName, "Selected with a conflicting update.");
		const commit = remote.markdown();
		const { row, notices } = f.check(before.id);
		expect(row.commit).toBe(remote.initial);
		expect(row.pending).toMatchObject({ commit, conflicts: 1 });
		expect(notices).toContainEqual(expect.objectContaining({ kind: "conflict", bundle: before.bundle }));
		expect(read(skillFile(row))).toBe(local);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id, additions: [additionalPath] });
		expect(draft.source.additions).toEqual([additionalPath]);
		const file = draft.source.files.find(file => file.path === "SKILL.md" && file.conflict)!;
		expect(draft.source.unresolved).toBe(1);
		expect(read(file.mine!)).toBe(local);
		expect(read(file.theirs!)).toBe(read(remote.file("SKILL.md")));
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		if (refused.status === 0 || refused.stdout.length === 0) throw new Error(refused.detail);
		expect(JSON.parse(refused.stdout).refused).toMatch(/conflict|resolve/i);
		expect(read(skillFile(f.current(before.id)))).toBe(local);
		const { draft: resolved } = f.source<{ draft: SourceDraft }>("review", { id: before.id, choices: { [file.key]: "mine" } });
		expect(resolved.source.additions).toEqual([additionalPath]);
		f.apply(resolved);
		const after = f.current(before.id);
		expect(after.commit).toBe(commit);
		expect(read(skillFile(after))).toBe(local);
		expect(read(path.join(after.generation, additionalPath, "SKILL.md"))).toBe(read(extra));
	} finally { f.close(); }
});

test("An open source draft stops Check now until the draft closes", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		const first = remote.markdown("First candidate.");
		f.check(before.id);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
		const second = remote.markdown("Second candidate.");
		const skipped = f.check(before.id);
		expect(skipped.skipped).toContain(before.id);
		expect(skipped.checked).not.toContain(before.id);
		expect(skipped.row.pending?.commit).toBe(first);
		expect(read(skillFile(skipped.row))).toBe(remote.base);
		f.source("close", { draft: draft.id });
		const checked = f.check(before.id);
		expect(checked.checked).toContain(before.id);
		expect(checked.row.pending?.commit).toBe(second);
		const { draft: secondDraft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
		remote.markdown("Third candidate arrived after review.");
		f.apply(secondDraft);
		const applied = f.current(before.id);
		expect(applied.commit).toBe(second);
		expect(read(skillFile(applied))).toBe(remote.base.replace("Original first paragraph.", "Second candidate."));
	} finally { f.close(); }
});

test("An existing omp session keeps its skill generation while a new session loads the update", async () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		const previous = await f.session(f.aProject, (loaded) => {
			expect(loaded).toBe(skillFile(before));
			expect(fs.realpathSync(loaded)).toBe(loaded);
			const next = remote.markdown();
			const { row } = f.check(before.id);
			expect(row.commit).toBe(next);
			expect(read(loaded)).toBe(remote.base);
			const latest = remote.markdown("A second update while the original session is open.");
			expect(f.check(before.id).row.commit).toBe(latest);
			expect(read(loaded)).toBe(remote.base);
		});
		expect(previous).not.toBeNull();
		const loaded = await f.session(f.aProject);
		expect(loaded).not.toBe(previous);
		expect(loaded).toBe(skillFile(f.current(before.id)));
		expect(read(loaded!)).toBe(read(remote.file("SKILL.md")));
	} finally { f.close(); }
	// An install and two omp sessions, the first open across two checks. Measured 7.9-13.2 s alone at load
	// average 45-176.
}, 240_000);

test("A same-name skill clash reports the loaded bundle and can change the winner in one sphere", async () => {
	const f = sourceFixture();
	try {
		const first = f.install(f.remote("first", "First bundle.").url, ["a", "b"]);
		const second = f.install(f.remote("second", "Second bundle.").url, ["a"]);
		const aPath = await f.session(f.aProject);
		const winner = aPath === skillFile(first) ? first : second;
		const other = winner === first ? second : first;
		expect(aPath).toBe(skillFile(winner));
		const notice = f.list().notices.find(notice => notice.kind === "clash" && notice.sphere === "a" && notice.name === skillName);
		expect(notice).toMatchObject({ winner: winner.bundle, other: other.bundle, action: { verb: "clash" } });
		const { draft } = f.source<{ draft: SourceDraft }>(notice!.action.verb, notice!.action.request);
		f.apply(draft);
		expect(await f.session(f.aProject)).toBe(skillFile(other));
		expect(await f.session(f.bProject)).toBe(skillFile(first));
	} finally { f.close(); }
	// Two installs and three omp sessions. Measured 6.7-16.8 s alone at load average 45-176.
}, 240_000);

test("A skill copy turned off in its file is no clash", () => {
	const f = sourceFixture();
	try {
		const first = f.install(f.remote("first", "First bundle.").url, ["a"]);
		const second = f.install(f.remote("second", "Second bundle.").url, ["a"]);
		const clash = () => f.list().notices.find(notice => notice.kind === "clash" && notice.name === skillName);
		const notice = clash();
		const winner = [first, second].find(source => source.bundle === notice?.winner);
		if (!notice || !winner) throw new Error("The two copies did not clash");
		const file = skillFile(winner), text = read(file);
		write(file, text.replace("description:", "enabled: false\ndescription:"));
		expect(clash()).toBeUndefined();
		const stale = f.run(["source", notice.action.verb, "-", "--json"], notice.action.request);
		expect(JSON.parse(stale.stdout).refused).toMatch(/clash changed/);
		write(file, text);
		expect(clash()).toMatchObject({ winner: notice.winner, other: notice.other });
	} finally { f.close(); }
});

test("A bundle copy turned off in its file does not stop a clash change between the copies that load", () => {
	const f = sourceFixture();
	try {
		const off = skill(f.a, skillName, "Off in its file.");
		write(off, read(off).replace("description:", "enabled: false\ndescription:"));
		skill(f.env.PI_CODING_AGENT_DIR, skillName, "Global skill.");
		const installed = f.install(f.remote().url, ["a"]);
		const clashes = () => f.list().notices.filter(notice => notice.kind === "clash" && notice.sphere === "a" && notice.name === skillName);
		const [notice, ...rest] = clashes();
		expect(rest).toEqual([]);
		expect(notice).toMatchObject({ winner: installed.bundle, other: f.env.PI_CODING_AGENT_DIR });
		const { draft } = f.source<{ draft: SourceDraft }>(notice.action.verb, notice.action.request);
		f.apply(draft);
		expect(clashes()).toEqual([]);
	} finally { f.close(); }
});

test("A clash with a global skill can make it win in just one sphere", async () => {
	const f = sourceFixture();
	try {
		const global = skill(f.env.PI_CODING_AGENT_DIR, skillName, "Global skill.");
		const installed = f.install(f.remote().url, ["a", "b"]);
		expect(await f.session(f.aProject)).toBe(skillFile(installed));
		const globalBundle = path.resolve(global, "../../..");
		const notice = f.list().notices.find(notice => notice.kind === "clash" && notice.sphere === "a" && notice.name === skillName);
		expect(notice).toMatchObject({ winner: installed.bundle, other: globalBundle, action: { verb: "clash" } });
		const { draft } = f.source<{ draft: SourceDraft }>(notice!.action.verb, notice!.action.request);
		f.apply(draft);
		expect(await f.session(f.aProject)).toBe(global);
		expect(await f.session(f.bProject)).toBe(skillFile(installed));
	} finally { f.close(); }
	// An install and three omp sessions. Measured 6.4-13.3 s alone at load average 45-176.
}, 240_000);

test("Text only waits when upstream would replace a locally executable text file", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		fs.chmodSync(skillFile(before, "guide.txt"), 0o755);
		write(remote.file("guide.txt"), "New reference text.\n");
		const commit = remote.publish("Change the text, not its Git mode");
		const { row } = f.check(before.id);
		expect(row.commit).toBe(before.commit);
		expect(row.pending?.commit).toBe(commit);
		expect(read(skillFile(row, "guide.txt"))).toBe("Fixture reference.\n");
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
		expect(draft.source.files).toContainEqual(expect.objectContaining({ path: "guide.txt", beforeMode: "100755", mode: "100755", script: true }));
		f.apply(draft);
		const after = skillFile(f.current(before.id), "guide.txt");
		expect(read(after)).toBe("New reference text.\n");
		expect(fs.statSync(after).mode & 0o111).not.toBe(0);
	} finally { f.close(); }
});

test("Ordinary Kit writes leave source bundles and their running generations alone", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), installed = f.install(remote.url), live = skillFile(installed);
		const move = skill(f.a, "ordinary"), replace = skill(f.a, skillName);
		f.grant(f.a);
		const scan = f.ok<{ bundles: { path: string; managedSource?: true }[] }>(["scan", "--json"]);
		expect(scan.bundles).toContainEqual(expect.objectContaining({ path: installed.bundle, managedSource: true }));
		f.refuse(["plan", "-"], /through its Git source/, { op: "move", path: move, destination: installed.bundle });
		f.refuse(["plan", "-"], /through its Git source/, { op: "replace", path: replace, destination: installed.bundle });
		f.refuse(["plan", "-"], /through its Git source/, { op: "move", path: live, destination: f.a });
		f.refuse(["plan", "-"], /through its Git source/, { op: "new-bundle", destination: path.join(installed.generation, "extra"), spheres: ["a"] });
		expect(read(live)).toBe(remote.base);
		expect(fs.existsSync(move)).toBe(true);
		expect(fs.existsSync(replace)).toBe(true);
	} finally { f.close(); }
});

test("A daily check keeps a waiting update with missing installed skills and continues to the next source", () => {
	const f = sourceFixture();
	try {
		const bad = f.remote("aaa-damaged"), good = f.remote("zzz-update");
		const broken = f.install(bad.url), healthy = f.install(good.url);
		f.source("configure", { id: broken.id, setting: "tell" });
		const waiting = bad.markdown();
		expect(f.check(broken.id).row.pending?.commit).toBe(waiting);
		const status = f.rel("state/simul/kit-sources/status", `${broken.id}.json`);
		write(status, JSON.stringify({ ...JSON.parse(read(status)), checkedAt: 0 }));
		fs.rmSync(path.join(broken.generation, "skills"), { recursive: true });
		const commit = good.markdown();
		const daily = f.source<{ checked: string[]; notices: { kind: string; bundle: string; message: string }[] }>("check");
		expect(daily.checked).toEqual([broken.id, healthy.id]);
		expect(daily.notices).toContainEqual(expect.objectContaining({ kind: "check-refused", bundle: broken.bundle,
			message: expect.stringContaining("cannot read the installed skills") }));
		expect(f.current(broken.id)).toMatchObject({ commit: bad.initial, pending: { commit: waiting } });
		expect(f.current(healthy.id).commit).toBe(commit);
		fs.rmSync(path.dirname(broken.generation), { recursive: true });
		expect(f.source<{ checked: string[] }>("check").checked).toEqual([]);
	} finally { f.close(); }
});

test("A daily check records a refused source and continues to the next source", () => {
	const f = sourceFixture();
	try {
		const bad = f.remote("aaa-refuse"), good = f.remote("zzz-apply");
		const broken = f.install(bad.url), healthy = f.install(good.url);
		f.git(bad.cwd, "update-index", "--add", "--cacheinfo", `160000,${bad.initial},${upstreamPath}/submodule`);
		f.git(bad.cwd, "commit", "-qm", "Add a submodule inside the chosen skill");
		f.git(bad.cwd, "push", "-q", "origin", "main");
		const commit = good.markdown();
		const daily = f.source<{ checked: string[]; notices: { kind: string; bundle: string; message: string }[] }>("check");
		expect(daily.checked).toEqual([broken.id, healthy.id]);
		expect(daily.notices).toContainEqual(expect.objectContaining({ kind: "check-refused", bundle: broken.bundle, message: expect.stringContaining("submodule") }));
		expect(f.current(broken.id).commit).toBe(bad.initial);
		expect(f.current(healthy.id).commit).toBe(commit);
		expect(f.source<{ checked: string[] }>("check").checked).toEqual([]);
	} finally { f.close(); }
});

test("An update keeps a skill that Move to Kit added while it waited", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote();
		write(path.join(remote.cwd, additionalPath, "SKILL.md"), `---\nname: ${additionalName}\ndescription: Added later.\n---\nText.\n`);
		const accepted = remote.publish("Add a second skill");
		const before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		remote.markdown();
		f.check(before.id);
		const installed = f.rel(".agents/skills", additionalName), lock = f.rel(".agents/.skill-lock.json");
		fs.cpSync(path.join(remote.cwd, additionalPath), installed, { recursive: true });
		write(lock, JSON.stringify({ version: 3, skills: { [additionalName]: { source: remote.url, sourceType: "git", sourceUrl: remote.url,
			commit: accepted, skillPath: `${additionalPath}/SKILL.md`, ref: "main", installedAt: "2026-01-01T00:00:00.000Z",
			updatedAt: "2026-01-01T00:00:00.000Z", skillFolderHash: f.git(remote.cwd, "rev-parse", `${accepted}:${additionalPath}`) } } }));
		f.apply(f.source<{ draft: SourceDraft }>("adopt", { lock, name: additionalName, spheres: ["a"] }).draft);
		f.apply(f.source<{ draft: SourceDraft }>("review", { id: before.id }).draft);
		const row = f.current(before.id);
		expect(row.skills.map(entry => entry.name)).toEqual([skillName, additionalName]);
		expect(fs.existsSync(path.join(row.generation, "skills", additionalName, "SKILL.md"))).toBe(true);
	} finally { f.close(); }
});

test("A check drops a waiting update that upstream withdrew", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		remote.markdown("Withdrawn text.");
		f.check(before.id);
		write(remote.file("SKILL.md"), remote.base);
		remote.publish("Revert");
		expect(f.check(before.id).row.pending).toBeUndefined();

		// Upstream goes back to a commit that the person skipped.
		const skipped = remote.markdown("Skipped text.");
		f.check(before.id);
		f.source("skip", { id: before.id });
		remote.markdown("Another withdrawn text.");
		f.check(before.id);
		f.git(remote.cwd, "push", "-q", "--force", "origin", `${skipped}:refs/heads/main`);
		expect(f.check(before.id).row.pending).toBeUndefined();
	} finally { f.close(); }
});

test("A warning from an earlier check goes when the waiting update is checked again, skipped or applied", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		remote.markdown();
		f.check(before.id);
		// What a daily check records when it cannot apply an update, or for a repository that was archived then.
		const file = f.rel("state/simul/kit-sources/status", `${before.id}.json`);
		const warn = (kind: string) => write(file, JSON.stringify({ ...JSON.parse(read(file)), health: { kind, message: "Earlier warning" } }));
		for (const kind of ["check-refused", "archived"]) {
			warn(kind);
			expect(f.check(before.id).row.health).toBeUndefined();
		}
		warn("check-refused");
		f.apply(f.source<{ draft: SourceDraft }>("review", { id: before.id }).draft);
		expect(f.current(before.id).health).toBeUndefined();
		remote.markdown("A later update.");
		f.check(before.id);
		warn("check-refused");
		f.source("skip", { id: before.id });
		expect(f.current(before.id).health).toBeUndefined();
		remote.markdown("A third update.");
		f.check(before.id);
		warn("renamed");
		f.source("pin", { id: before.id });
		expect(f.current(before.id).health).toBeUndefined();
	} finally { f.close(); }
});

test("A daily check that refuses a newer commit keeps the waiting update", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		const waiting = remote.markdown();
		f.check(before.id);
		f.git(remote.cwd, "update-index", "--add", "--cacheinfo", `160000,${remote.initial},${upstreamPath}/submodule`);
		f.git(remote.cwd, "commit", "-qm", "Add a submodule inside the chosen skill");
		f.git(remote.cwd, "push", "-q", "origin", "main");
		const status = f.rel("state/simul/kit-sources/status", `${before.id}.json`);
		write(status, JSON.stringify({ ...JSON.parse(read(status)), checkedAt: 0 }));
		const daily = f.source<{ notices: { kind: string }[] }>("check");
		expect(daily.notices).toContainEqual(expect.objectContaining({ kind: "check-refused" }));
		expect(f.current(before.id).pending?.commit).toBe(waiting);
		f.apply(f.source<{ draft: SourceDraft }>("review", { id: before.id }).draft);
		expect(f.current(before.id).commit).toBe(waiting);
	} finally { f.close(); }
});

test("A host without a source's fetch lists it, attaches, updates and undoes", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		// What another host, or one that lost Kit's state, has: the Kit record and the installed files, no fetch.
		const fetches = f.rel("state/simul/kit-sources/fetches");
		const forget = () => fs.rmSync(fetches, { recursive: true, force: true });
		forget();
		expect(f.current(before.id).skills.map(entry => entry.name)).toEqual([skillName]);
		expect(fs.existsSync(fetches)).toBe(false);
		f.apply(f.source<{ draft: SourceDraft }>("attach", { id: before.id, spheres: ["b"] }).draft);
		expect(fs.existsSync(fetches)).toBe(false);
		f.source("configure", { id: before.id, setting: "tell" });
		const next = remote.markdown();
		expect(f.check(before.id).row.pending?.commit).toBe(next);
		forget();
		// The waiting update's own fetch is gone too, so Check makes it again.
		f.source("pin", { id: before.id, ref: "main" });
		f.check(before.id);
		f.apply(f.source<{ draft: SourceDraft }>("review", { id: before.id }).draft);
		const applied = f.current(before.id);
		expect(applied.commit).toBe(next);
		f.undo(applied.undo!);
		expect(f.current(before.id).commit).toBe(remote.initial);
		expect(read(skillFile(f.current(before.id)))).toBe(remote.base);
	} finally { f.close(); }
});

test("A host that did not add a source offers its updates and applies none by itself", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		// Pinned and off where it was added. The other host has the Kit record and files, and no state or journal of that.
		f.source("pin", { id: before.id });
		f.source("configure", { id: before.id, setting: "off" });
		for (const part of ["kit-sources/status", "kit-sources/fetches", `kit-journal/${before.undo}.json`])
			fs.rmSync(f.rel("state/simul", part), { recursive: true, force: true });
		const next = remote.markdown();
		// The second check reads what the first one saved.
		for (const { row } of [f.check(before.id), f.check(before.id)]) {
			expect(row).toMatchObject({ setting: "tell", commit: remote.initial });
			expect(row.pending?.commit).toBe(next);
		}
		expect(read(skillFile(f.current(before.id)))).toBe(remote.base);
		f.source("configure", { id: before.id, setting: "text" });
		remote.markdown("Chosen here.");
		expect(f.check(before.id).row.commit).not.toBe(remote.initial);
	} finally { f.close(); }
});

// An older Kit saved no status at Add, and no setting in the status that its checks saved.
for (const { title, status } of [{ title: "no status", status: undefined }, { title: "a status without a setting", status: `{"checkedAt":1}` }]) {
	test(`With ${title}, only the host that added a source applies a text update`, () => {
		const f = sourceFixture();
		try {
			const remote = f.remote(), before = f.install(remote.url);
			const file = f.rel("state/simul/kit-sources/status", `${before.id}.json`);
			const older = () => status ? write(file, status) : fs.rmSync(file, { force: true });
			older();
			const next = remote.markdown();
			const added = f.check(before.id).row;
			expect(added).toMatchObject({ setting: "text", commit: next });
			older();
			// The other host has no journal of the Add.
			fs.rmSync(f.rel("state/simul/kit-journal", `${before.undo}.json`));
			remote.markdown("Elsewhere.");
			expect(f.check(before.id).row).toMatchObject({ setting: "tell", commit: next });
		} finally { f.close(); }
	});
}

test("Without its fetch and its remote a source still lists, and Remove and its Undo work", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		fs.rmSync(f.rel("state/simul/kit-sources/fetches"), { recursive: true, force: true });
		fs.renameSync(remote.bare, `${remote.bare}.gone`);
		expect(f.current(before.id).skills.map(entry => entry.name)).toEqual([skillName]);
		expect(f.check(before.id).row.health).toMatchObject({ kind: "unreachable" });
		const { draft } = f.source<{ draft: SourceDraft }>("remove", { id: before.id });
		f.apply(draft);
		expect(f.list().sources).toEqual([]);
		f.undo(draft.id);
		expect(read(skillFile(f.current(before.id)))).toBe(remote.base);
	} finally { f.close(); }
});

test("A commit that upstream no longer has gives a reason for that source alone", () => {
	const f = sourceFixture();
	try {
		const gone = f.remote("gone"), good = f.remote("good");
		const broken = f.install(gone.url), healthy = f.install(good.url);
		fs.rmSync(f.rel("state/simul/kit-sources/fetches"), { recursive: true, force: true });
		write(gone.file("SKILL.md"), gone.base.replace("Original first paragraph.", "Replaced history."));
		gone.save("Replace");
		const root = f.git(gone.cwd, "commit-tree", "HEAD^{tree}", "-m", "Unrelated root");
		f.git(gone.cwd, "push", "-q", "--force", "origin", `${root}:refs/heads/main`);
		f.git(gone.bare, "reflog", "expire", "--expire=now", "--all");
		f.git(gone.bare, "gc", "-q", "--prune=now");
		const daily = f.source<{ sources: { id: string }[]; notices: { bundle: string; message: string }[] }>("check");
		expect(daily.sources.map(row => row.id).sort()).toEqual([broken.id, healthy.id].sort());
		expect(daily.notices).toContainEqual(expect.objectContaining({ bundle: broken.bundle, message: expect.stringContaining("cannot get the installed commit") }));
	} finally { f.close(); }
});

test("Kit gets the installed commit again from a branch other than the default one", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote();
		write(remote.file("SKILL.md"), remote.base.replace("Original first paragraph.", "On a side branch."));
		const side = remote.save("Side");
		f.git(remote.cwd, "push", "-q", "origin", `${side}:refs/heads/side`);
		const before = f.install(`${remote.url}#side`);
		f.source("configure", { id: before.id, setting: "tell" });
		// The branch moves on, so no ref names the installed commit any more.
		write(remote.file("SKILL.md"), remote.base.replace("Original first paragraph.", "Later on the side branch."));
		const next = remote.save("Later side");
		f.git(remote.cwd, "push", "-q", "origin", `${next}:refs/heads/side`);
		fs.rmSync(f.rel("state/simul/kit-sources/fetches"), { recursive: true, force: true });
		expect(f.check(before.id).row.pending?.commit).toBe(next);
	} finally { f.close(); }
});

test("A waiting update made against an older record is gone until a check makes it again", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		const first = remote.markdown("First.");
		f.check(before.id);
		const file = f.rel("state/simul/kit-sources/status", `${before.id}.json`), firstHost = read(file);
		// A pending of an earlier Kit names no record commit: stale too, and the next check makes it again at the same tip.
		const earlier = JSON.parse(firstHost);
		delete earlier.pending.base;
		write(file, JSON.stringify({ ...earlier, skipped: before.commit }));
		expect(f.current(before.id).pending).toBeUndefined();
		// The daily check, which would else wait a day after the last one.
		expect(f.source<{ checked: string[] }>("check").checked).toEqual([before.id]);
		expect(f.current(before.id).pending?.commit).toBe(first);

		// Another host updates further and the Kit folder syncs back; this host still holds the first update.
		const second = remote.markdown("Second.");
		f.check(before.id);
		f.apply(f.source<{ draft: SourceDraft }>("review", { id: before.id }).draft);
		write(file, firstHost);
		fs.rmSync(f.rel("state/simul/kit-sources/fetches"), { recursive: true, force: true });
		expect(f.current(before.id).pending).toBeUndefined();
		expect(f.list().notices.filter(row => row.kind === "update")).toEqual([]);
		expect(f.ok(["waiting-updates", "--project", f.aProject, "--json"])).toEqual({ count: 0, notices: [] });
		expect(f.run(["source", "review", "-", "--json"], { id: before.id }).stdout).toContain("no matching update");
		expect(f.check(before.id).row).toMatchObject({ commit: second });
		expect(f.current(before.id).pending).toBeUndefined();
	} finally { f.close(); }
});

test("A gesture that Kit refuses leaves the draft before it", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), lost = f.prepare(remote.url);
		const resolved = f.source<{ candidate: string }>("resolve", { input: remote.url });
		expect(f.run(["source", "add", "-", "--json"], { candidate: resolved.candidate, skills: ["skills/none"], spheres: ["a"] }).status).toBe(1);
		f.apply(lost);
		const id = lost.source.id;
		const { draft } = f.source<{ draft: SourceDraft }>("attach", { id, spheres: ["b"] });
		expect(f.run(["source", "attach", "-", "--json"], { id, spheres: ["a"] }).status).toBe(1);
		f.apply(draft);
	} finally { f.close(); }
});

test("A new gesture closes a draft that nobody applied", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote();
		// Add whose reply was lost.
		const lost = f.prepare(remote.url);
		const added = f.prepare(remote.url);
		expect(f.run(["apply", lost.id, lost.effect, "--yes", "--json"]).stdout).toContain("closed");
		f.apply(added);
		const id = added.source.id;
		for (const gesture of [["attach", { spheres: ["b"] }], ["remove", {}]] as const) {
			const stale = f.source<{ draft: SourceDraft }>(gesture[0], { id, ...gesture[1] }).draft;
			f.source(gesture[0], { id, ...gesture[1] });
			expect(f.run(["apply", stale.id, stale.effect, "--yes", "--json"]).stdout).toContain("closed");
		}
		f.source("pin", { id });
		f.source("pin", { id, ref: "main" });

		// A stopped Check leaves its own draft planned; the next one does not wait for it.
		f.source("configure", { id, setting: "tell" });
		remote.markdown();
		f.check(id);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id });
		const journal = f.rel("state/simul/kit-journal", `${draft.id}.json`), saved = JSON.parse(read(journal));
		saved.plan.source.auto = true;
		write(journal, JSON.stringify(saved));
		expect(f.check(id).checked).toContain(id);
	} finally { f.close(); }
});

test("A source's add and update commit their generation in the Kit folder's Git, and Undo and cleanup leave it clean", () => {
	const f = sourceFixture();
	try {
		f.gitConfig("user.name", "Kit fixture");
		f.gitConfig("user.email", "fixture@example.invalid");
		const setup = f.ok<{ id: string; effect: string }>(["plan", "-", "--json"], { op: "setup-folder" });
		f.ok(["apply", setup.id, setup.effect, "--yes", "--json"]);
		const kit = f.rel("config/simul/kit");
		f.ok(["git", "init", "--yes", "--json"]);
		const outside = () => f.ok<{ token: string; files: { path: string }[] }>(["git", "outside", "--json"]);
		const first = outside();
		if (first.files.length) f.ok(["git", "outside", first.token, "--yes", "--json"]);
		const tracked = (dir: string) => f.git(kit, "ls-files", "--", path.relative(kit, dir)).split("\n").filter(Boolean);

		const once = f.remote("once"), dropped = f.prepare(once.url);
		f.apply(dropped);
		f.undo(dropped.id);
		expect(outside().files).toEqual([]);

		const remote = f.remote(), draft = f.prepare(remote.url);
		// A draft's staged generation is Kit's own file, not an outside change.
		expect(outside().files).toEqual([]);
		f.apply(draft);
		const added = f.current(draft.source.id);
		expect(added.bundle.startsWith(`${kit}/`)).toBe(true);
		expect(tracked(added.generation)).toContain(path.relative(kit, path.join(added.generation, ".lease")));
		expect(outside().files).toEqual([]);

		remote.markdown();
		const { row } = f.check(added.id);
		expect(tracked(row.generation)).toContain(path.relative(kit, skillFile(row)));
		expect(outside().files).toEqual([]);
		f.undo(row.undo!);
		expect(outside().files).toEqual([]);
		// The next check removes the generation Undo left behind, and commits that removal.
		f.check(added.id);
		expect(fs.existsSync(row.generation)).toBe(false);
		expect(tracked(row.generation)).toEqual([]);
		expect(outside().files).toEqual([]);
		expect(f.git(kit, "status", "--porcelain", "--untracked-files=all")).toBe("");
	} finally { f.close(); }
}, 120_000);

const holds = (dir: string, text: string) => fs.readdirSync(dir, { recursive: true, withFileTypes: true })
	.filter(entry => entry.isFile() && fs.readFileSync(path.join(entry.parentPath, entry.name)).includes(text)).length;

test("A check keeps an old generation with local edits and names it, and removes an unedited one", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		remote.markdown("one");
		const { row } = f.check(before.id);
		// An editor still has the file of the replaced generation open and saves it.
		fs.writeFileSync(skillFile(before), read(skillFile(before)) + "\nLATE SAVE\n");
		remote.markdown("two");
		f.check(before.id);
		// The Finder's file in an unedited generation is no edit.
		fs.writeFileSync(path.join(row.generation, "skills", ".DS_Store"), "finder");
		remote.markdown("three");
		f.check(before.id);
		const third = f.check(before.id);
		expect(read(skillFile(before))).toContain("LATE SAVE");
		expect(fs.existsSync(row.generation)).toBe(false);
		expect(third.notices).toContainEqual(expect.objectContaining({ kind: "kept", message: expect.stringMatching(new RegExp(`^Local changes are kept in .*${path.basename(before.generation)}`)) }));
		// An older Kit saved the kept names alone: the next check compares again where this host has the proof.
		const saved = f.rel("state/simul/kit-sources/status", `${before.id}.json`);
		const { changed: _, ...older } = JSON.parse(read(saved));
		write(saved, JSON.stringify(older));
		expect(f.check(before.id).notices).toContainEqual(expect.objectContaining({ kind: "kept", message: expect.stringMatching(/^Local changes are kept in /) }));
		fs.rmSync(before.generation, { recursive: true });
		expect(f.check(before.id).notices.some(notice => notice.kind === "kept")).toBe(false);
	} finally { f.close(); }
}, 120_000);

test("A host without the journals of an old version keeps it and claims no local changes", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		remote.markdown();
		const { row } = f.check(before.id);
		for (const part of ["kit-sources/status", `kit-journal/${before.undo}.json`, `kit-journal/${row.undo}.json`])
			fs.rmSync(f.rel("state/simul", part), { recursive: true, force: true });
		// The second check lists the folder from the saved status.
		for (const { notices } of [f.check(before.id), f.check(before.id)]) {
			const kept = notices.filter(notice => notice.kind === "kept");
			expect(kept).toHaveLength(1);
			expect(kept[0]!.message).toStartWith("Kit cannot check an older version");
			expect(kept[0]!.message).toContain(path.basename(before.generation));
		}
		expect(fs.existsSync(before.generation)).toBe(true);
	} finally { f.close(); }
});

test("A check after Undo of an update keeps the generation with a later local edit", () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		remote.markdown();
		const { row } = f.check(before.id);
		fs.writeFileSync(skillFile(row), read(skillFile(row)) + "\nMY LOCAL NOTE\n");
		f.undo(row.undo!);
		f.check(before.id);
		expect(holds(row.generation, "MY LOCAL NOTE")).toBe(1);
	} finally { f.close(); }
}, 120_000);

for (const [left, replaced, leave] of [
	["a sphere's view of a source with a denied skill", false, (before: Source, f: ReturnType<typeof sourceFixture>) => {
		const policy = { present: true, raw: { editors: { simul: { source_skill_denies: { [before.id]: { a: ["denied"] } } } } } };
		expect(path.basename(scopedSourceSkills(before.bundle, policy as unknown as SpheresFile, ["a"])!)).toStartWith("view-");
		// A stopped write of a view leaves this one.
		fs.mkdirSync(path.join(before.generation, ".view-00000000-0000-4000-8000-000000000000"));
	}],
	// Written after the update, so no recorded digest names it.
	["a Python cache", true, (before: Source) => write(skillFile(before, "__pycache__/tool.cpython-313.pyc"), "cache")],
] as const) test(`A check removes an old generation that holds ${left}`, () => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		if (!replaced) leave(before, f);
		remote.markdown("one");
		f.check(before.id);
		if (replaced) leave(before, f);
		remote.markdown("two");
		f.check(before.id);
		const { notices } = f.check(before.id);
		expect(fs.existsSync(before.generation)).toBe(false);
		expect(notices.some(notice => notice.kind === "kept")).toBe(false);
	} finally { f.close(); }
}, 300_000);

test.each([
	["the waiting commit was skipped", /The source candidate changed; review it again/,
		(f: ReturnType<typeof sourceFixture>, draft: SourceDraft & { source: { id: string; commit: string } }) => {
			const file = f.rel("state/simul/kit-sources/status", `${draft.source.id}.json`);
			write(file, JSON.stringify({ ...JSON.parse(read(file)), skipped: draft.source.commit }));
		}],
	["another sphere took the bundle", /The spheres that use this source changed; review it again/,
		(f: ReturnType<typeof sourceFixture>, draft: SourceDraft & { source: { bundle: string } }) => {
			const raw = JSON.parse(read(f.policy));
			raw.spheres[1].bundles.push(draft.source.bundle);
			write(f.policy, JSON.stringify(raw));
		}],
])("A reviewed update does not apply after %s", (_what, refusal, change) => {
	const f = sourceFixture();
	try {
		const remote = f.remote(), before = f.install(remote.url);
		f.source("configure", { id: before.id, setting: "tell" });
		remote.markdown();
		f.check(before.id);
		const { draft } = f.source<{ draft: SourceDraft }>("review", { id: before.id });
		change(f, draft as never);
		const result = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(result.stdout).toMatch(refusal);
		expect(f.current(before.id).commit).toBe(remote.initial);
	} finally { f.close(); }
});
