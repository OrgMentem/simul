import * as fs from "node:fs";
import { expect, test } from "bun:test";
import * as path from "node:path";
import { manifest, read, skill, write } from "./kit-engine-fixture";
import { json, skillName, sourceFixture, type SourceDraft } from "./kit-source-fixture";

type Draft = SourceDraft & { surprises?: string[] };

// Add source and Use in apply at once when their draft has no surprise (Simul's Kit sheet):
// these tests pin what counts as one.
function plain<T extends { file(...parts: string[]): string; publish(message: string): string }>(remote: T) {
	fs.rmSync(remote.file("run.sh"));
	remote.publish("Text only");
	return remote;
}

test("Adding one plain skill to one sphere has no surprise, and Undo takes the source back out", () => {
	const f = sourceFixture();
	try {
		const policy = read(f.policy);
		const draft = f.prepare(plain(f.remote()).url, ["a"]) as Draft;
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		expect(f.current(draft.source.id).spheres).toEqual(["a"]);
		f.undo(draft.id);
		expect(f.list().sources.some(row => row.id === draft.source.id)).toBe(false);
		expect(read(f.policy)).toBe(policy);
	} finally { f.close(); }
});

test("A script in the skill and a skill another bundle already loads are surprises", () => {
	const f = sourceFixture();
	try {
		const scripted = f.prepare(f.remote().url, ["a"]) as Draft;
		expect(scripted.surprises).toEqual([`${skillName} has a script: run.sh`]);
		f.apply(scripted);
		const clash = f.prepare(plain(f.remote("second")).url, ["a"]) as Draft;
		expect(clash.surprises).toEqual([`a: ${skillName} also loads from ${scripted.source.bundle.split("/").pop()}`]);
	} finally { f.close(); }
});

test("Use in for a plain source has no surprise; for a scripted source it names the script", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("attach", { id: installed.id, spheres: ["b"] });
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		expect(f.current(installed.id).spheres.slice().sort()).toEqual(["a", "b"]);
		f.undo(draft.id);
		expect(f.current(installed.id).spheres).toEqual(["a"]);
	} finally { f.close(); }
	const g = sourceFixture();
	try {
		const scripted = g.install(g.remote().url, ["a"]);
		const { draft } = g.source<{ draft: Draft }>("attach", { id: scripted.id, spheres: ["b"] });
		expect(draft.surprises).toEqual([`${skillName} has a script: run.sh`]);
	} finally { g.close(); }
});

function editPolicy(file: string, change: (raw: { spheres: Record<string, unknown>[] }) => void) {
	const raw = JSON.parse(read(file));
	change(raw);
	json(file, raw);
}

test("Use in reads the installed generation: an executable added there is a surprise, and a later one makes Apply refuse", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const folder = path.join(installed.generation, "skills", skillName);
		fs.writeFileSync(path.join(folder, "helper"), "#!/bin/sh\n", { mode: 0o755 });
		const { draft } = f.source<{ draft: Draft }>("attach", { id: installed.id, spheres: ["b"] });
		expect(draft.surprises).toEqual([`${skillName} has a script: helper`]);
	} finally { f.close(); }
	const g = sourceFixture();
	try {
		const installed = g.install(plain(g.remote()).url, ["a"]);
		const { draft } = g.source<{ draft: Draft }>("attach", { id: installed.id, spheres: ["b"] });
		expect(draft.surprises).toEqual([]);
		fs.writeFileSync(path.join(installed.generation, "skills", skillName, "helper"), "#!/bin/sh\n", { mode: 0o755 });
		const refused = g.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		expect(g.current(installed.id).spheres).toEqual(["a"]);
	} finally { g.close(); }
});

test("A direct Add rechecks reach under the Apply lock: a sphere linked since turns it into a draft to review", () => {
	const f = sourceFixture();
	try {
		const draft = f.prepare(plain(f.remote()).url, ["a"]) as Draft;
		expect(draft.surprises).toEqual([]);
		editPolicy(f.policy, raw => { raw.spheres[1].also_use = ["a"]; });
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		const review = JSON.parse(refused.stdout).draft as Draft;
		expect(review.id).toBe(draft.id);
		expect(review.surprises).toEqual(["b gets this source too"]);
		expect(f.list().sources.some(row => row.id === draft.source.id)).toBe(false);
		f.apply(review);
		expect(f.current(draft.source.id).spheres.slice().sort()).toEqual(["a", "b"]);
	} finally { f.close(); }
});

test("An Add with a script rechecks each change to the spheres even after review", () => {
	const f = sourceFixture();
	try {
		const draft = f.prepare(f.remote().url, ["a"]) as Draft;
		editPolicy(f.policy, raw => { raw.spheres[1].also_use = ["a"]; });
		const retry = (plan: Draft) => {
			const refused = f.run(["apply", plan.id, plan.effect, "--yes", "--json"]);
			expect(refused.status, refused.detail).toBe(1);
			return JSON.parse(refused.stdout).draft as Draft;
		};
		const linked = retry(draft);
		expect(linked.surprises).toContain("b gets this source too");
		editPolicy(f.policy, raw => { raw.spheres[1].settings = { "skills.ignoredSkills": [skillName] }; });
		const ignored = retry(linked);
		expect(ignored.surprises).toContain(`b: omp settings turn ${skillName} off`);
		f.apply(ignored);
		expect(f.current(draft.source.id).spheres.slice().sort()).toEqual(["a", "b"]);
	} finally { f.close(); }
});

test("Use in checks the locally edited skill name and Remove skips a disabled copy", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const file = path.join(installed.generation, "skills", skillName, "SKILL.md");
		write(file, read(file).replace(`name: ${skillName}`, "name: retitled"));
		skill(f.b, "retitled");
		const { draft } = f.source<{ draft: Draft }>("attach", { id: installed.id, spheres: ["b"] });
		expect(draft.surprises).toContain(`b: retitled also loads from ${path.basename(f.b)}`);
		f.source("close", { draft: draft.id });
		write(file, read(file).replace("description:", "enabled: false\ndescription:"));
		skill(f.a, "retitled");
		const { draft: remove } = f.source<{ draft: Draft & { loses?: unknown } }>("remove", { id: installed.id, spheres: ["a"] });
		expect(remove.loses).toBeUndefined();
		expect(remove.surprises).toEqual([`Local changes in ${skillName}/SKILL.md`]);
	} finally { f.close(); }
});

test("A sphere's own skills.ignoredSkills setting is a surprise for Add, and Apply checks it again", () => {
	const f = sourceFixture();
	try {
		editPolicy(f.policy, raw => { raw.spheres[0].settings = { "skills.ignoredSkills": ["fixture-*"] }; });
		const ignored = f.prepare(plain(f.remote()).url, ["a"]) as Draft;
		expect(ignored.surprises).toEqual([`a: omp settings turn ${skillName} off`]);
	} finally { f.close(); }
	const g = sourceFixture();
	try {
		const draft = g.prepare(plain(g.remote()).url, ["a"]) as Draft;
		expect(draft.surprises).toEqual([]);
		editPolicy(g.policy, raw => { raw.spheres[0].settings = { "skills.ignoredSkills": [skillName] }; });
		const refused = g.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		expect((JSON.parse(refused.stdout).draft as Draft).surprises).toEqual([`a: omp settings turn ${skillName} off`]);
	} finally { g.close(); }
});

test("Stop using takes the source out of one sphere at once, names a sphere that keeps it through a link, and Undo restores the spheres file", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a", "b"]);
		const policy = read(f.policy);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["b"] });
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		expect(f.current(installed.id).spheres).toEqual(["a"]);
		f.undo(draft.id);
		expect(read(f.policy)).toBe(policy);
		expect(f.run(["source", "detach", "-", "--json"], { id: installed.id, spheres: ["c"] }).status).toBe(1);
		editPolicy(f.policy, raw => { raw.spheres[1].also_use = ["a"]; });
		const linked = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["b"] }).draft;
		expect(linked.surprises).toEqual(["b still gets this source through another sphere"]);
	} finally { f.close(); }
});

test("Stop using can still be undone after two updates collect the version it left", () => {
	const f = sourceFixture();
	try {
		const remote = plain(f.remote()), installed = f.install(remote.url, ["a", "b"]);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["b"] });
		f.apply(draft);
		for (const text of ["One.", "Two."]) {
			remote.markdown(text);
			f.check(installed.id);
		}
		expect(fs.existsSync(installed.generation)).toBe(false);
		const history = JSON.parse(f.run(["history", "--json"]).stdout) as { entries: { id: string; blocked?: string }[] };
		expect(history.entries.find(row => row.id === draft.id)).toEqual(expect.objectContaining({ id: draft.id }));
		expect(history.entries.find(row => row.id === draft.id)?.blocked).toBeUndefined();
		f.undo(draft.id);
		expect(f.current(installed.id).spheres.slice().sort()).toEqual(["a", "b"]);
	} finally { f.close(); }
});

test("Undo of Stop using is gone once the source is removed", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a", "b"]);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["b"] });
		f.apply(draft);
		f.apply(f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a"] }).draft);
		const policy = read(f.policy);
		const history = JSON.parse(f.run(["history", "--json"]).stdout) as { entries: { id: string; blocked?: string }[] };
		// The later Remove changed the same list, so the row can stay, but with no Undo.
		expect(history.entries.some(row => row.id === draft.id && !row.blocked)).toBe(false);
		const refused = f.run(["undo", draft.id, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		expect(refused.stdout).toContain("Kit no longer has this source");
		expect(read(f.policy)).toBe(policy);
	} finally { f.close(); }
});

test("Add source names a remote that Kit already has, so the sheet offers Use in instead of a refusal", () => {
	const f = sourceFixture();
	try {
		const remote = plain(f.remote());
		const installed = f.install(remote.url, ["a"]);
		expect(f.source<{ existing?: string }>("resolve", { input: remote.url }).existing).toBe(installed.id);
	} finally { f.close(); }
});

test("Stop using checks again under the Apply lock: a sphere linked since turns it into a draft that names the loss", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["a"] });
		expect(draft.surprises).toEqual([]);
		editPolicy(f.policy, raw => { raw.spheres[1].also_use = ["a"]; });
		const policy = read(f.policy);
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		expect(read(f.policy)).toBe(policy);
		expect(f.current(installed.id).spheres.slice().sort()).toEqual(["a", "b"]);
		const reply = JSON.parse(refused.stdout), fresh = (reply.draft ?? reply) as Draft;
		expect(fresh.surprises).toContain("b loses this source too");
		// The refreshed draft writes what it shows: its Apply takes the source out of both.
		expect(f.run(["apply", fresh.id, fresh.effect, "--yes", "--json"]).status).toBe(0);
		expect(f.list().sources.find(row => row.id === installed.id)?.spheres).toEqual([]);
	} finally { f.close(); }
});

test("Stop using names the other copy of a skill that agents get in its place", () => {
	const f = sourceFixture();
	try {
		const first = f.install(plain(f.remote()).url, ["a"]);
		const second = f.install(plain(f.remote("second")).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: first.id, spheres: ["a"] });
		expect(draft.surprises).toEqual([`a: ${skillName} loads from ${second.bundle.split("/").pop()} instead`]);
	} finally { f.close(); }
});

test("Stop using reads the installed generation: a skill added there that hides another copy is a surprise", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const added = path.join(installed.generation, "skills", "local-docs");
		fs.mkdirSync(added, { recursive: true });
		fs.writeFileSync(path.join(added, "SKILL.md"), "---\nname: local-docs\ndescription: Local docs\n---\nBody\n");
		const regular = path.join(f.a, "skills", "local-docs");
		fs.mkdirSync(regular, { recursive: true });
		fs.writeFileSync(path.join(regular, "SKILL.md"), "---\nname: local-docs\ndescription: Regular docs\n---\nBody\n");
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["a"] });
		expect(draft.surprises).toContain(`a: local-docs loads from ${path.basename(f.a)} instead`);
	} finally { f.close(); }
});

test("A detach draft refreshed under the lock writes its new policy: Apply on it succeeds for a sphere based on the chosen one", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["a"] });
		editPolicy(f.policy, raw => {
			const id = (n: number) => `00000000-0000-4000-8000-00000000000${n}`;
			(raw.spheres[0] as Record<string, unknown>).template_id = id(1);
			(raw.spheres[1] as Record<string, unknown>).template_id = id(2);
			(raw.spheres[1] as Record<string, unknown>).bundles = (raw.spheres[0] as Record<string, unknown>).bundles;
			(raw as Record<string, unknown>).editors = { simul: { based_on: { b: { sphere: "a", template_id: id(1), child_id: id(2) } } } };
		});
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		const reply = JSON.parse(refused.stdout), fresh = (reply.draft ?? reply) as Draft;
		expect(fresh.surprises?.length).toBeGreaterThan(0);
		const second = f.run(["apply", fresh.id, fresh.effect, "--yes", "--json"]);
		expect(second.stdout).not.toContain("loads different items");
		expect(second.status).toBe(0);
	} finally { f.close(); }
});

test("Stop using goes by the installed front-matter name: a regular copy under that name is a surprise", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const file = path.join(installed.generation, "skills", skillName, "SKILL.md");
		fs.writeFileSync(file, read(file).replace(`name: ${skillName}`, "name: retitled"));
		const regular = path.join(f.a, "skills", "retitled");
		fs.mkdirSync(regular, { recursive: true });
		fs.writeFileSync(path.join(regular, "SKILL.md"), "---\nname: retitled\ndescription: Regular copy\n---\nBody\n");
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["a"] });
		expect(draft.surprises).toContain(`a: retitled loads from ${path.basename(f.a)} instead`);
	} finally { f.close(); }
});

test("Stop using warns when a second folder supplies the name of a denied source skill", () => {
	const f = sourceFixture();
	try {
		const global = f.env.PI_CODING_AGENT_DIR;
		skill(global, skillName, "Global copy.");
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const clash = f.list().notices.find(row => row.kind === "clash" && row.sphere === "a" && row.other === global)!;
		f.apply(f.source<{ draft: Draft }>(clash.action.verb, clash.action.request).draft);
		const input = { id: installed.id, spheres: ["a"] };
		const remove = () => f.source<{ draft: Draft & { loses?: unknown } }>("remove", input).draft;
		const denied = remove();
		expect(denied.loses).toBeUndefined();
		expect(denied.surprises).toEqual([]);
		f.source("close", { draft: denied.id });
		// The denied folder sorts last. It must not hide an earlier, enabled copy.
		write(path.join(installed.generation, "skills", "aaa-local", "SKILL.md"),
			`---\nname: ${skillName}\ndescription: Local copy\n---\nBody\n`);
		const detach = f.source<{ draft: Draft }>("detach", input).draft;
		expect(detach.surprises).toContain(`a: ${skillName} loads from ${path.basename(global)} instead`);
		f.source("close", { draft: detach.id });
		expect(remove().loses).toEqual([{ sphere: "a", items: 1 }]);
	} finally { f.close(); }
});

test("Stop using finds an installed skill.md that a case-insensitive volume opens as SKILL.md", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const dir = path.join(installed.generation, "skills", skillName);
		fs.renameSync(path.join(dir, "SKILL.md"), path.join(dir, "skill.md"));
		// omp opens <folder>/SKILL.md: only a volume that finds skill.md under that name loads it.
		const opens = fs.existsSync(path.join(dir, "SKILL.md"));
		const regular = path.join(f.a, "skills", skillName);
		fs.mkdirSync(regular, { recursive: true });
		fs.writeFileSync(path.join(regular, "SKILL.md"), `---\nname: ${skillName}\ndescription: Regular copy\n---\nBody\n`);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["a"] });
		const line = `a: ${skillName} loads from ${path.basename(f.a)} instead`;
		if (opens) expect(draft.surprises).toContain(line);
		else expect(draft.surprises).not.toContain(line);
	} finally { f.close(); }
});

test("Remove source with two spheres has no surprise, and Undo restores the source and the spheres file exactly", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a", "b"]);
		const roots = [installed.bundle, f.policy, f.a, f.b];
		const before = manifest(roots);
		const { draft } = f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a", "b"] });
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		expect(f.list().sources.some(row => row.id === installed.id)).toBe(false);
		f.undo(draft.id);
		expect(manifest(roots)).toEqual(before);
		expect(f.current(installed.id).spheres.slice().sort()).toEqual(["a", "b"]);
	} finally { f.close(); }
});

test("Remove source names local edits, a sphere its details did not show, and a copy that takes a skill's place", () => {
	const f = sourceFixture();
	try {
		const first = f.install(plain(f.remote()).url, ["a"]);
		editPolicy(f.policy, raw => { raw.spheres[1].also_use = ["a"]; });
		const hidden = f.source<{ draft: Draft }>("remove", { id: first.id, spheres: ["a"] }).draft;
		expect(hidden.surprises).toEqual(["b loses this source too"]);
		f.source("close", { draft: hidden.id });
		editPolicy(f.policy, raw => { delete raw.spheres[1].also_use; });
		const added = path.join(first.generation, "skills", skillName, "notes.md");
		fs.writeFileSync(added, "Mine\n");
		const edited = f.source<{ draft: Draft }>("remove", { id: first.id, spheres: ["a"] }).draft;
		expect(edited.surprises).toEqual([`Local changes in ${skillName}/notes.md`]);
		f.source("close", { draft: edited.id });
		fs.rmSync(added);
		const second = f.install(plain(f.remote("second")).url, ["a"]);
		const fallback = f.source<{ draft: Draft }>("remove", { id: first.id, spheres: ["a"] }).draft;
		expect(fallback.surprises).toEqual([`a: ${skillName} loads from ${path.basename(second.bundle)} instead`]);
	} finally { f.close(); }
});

test("Remove source checks again under the Apply lock: a sphere linked since turns it into a draft to review", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a"] });
		expect(draft.surprises).toEqual([]);
		editPolicy(f.policy, raw => { raw.spheres[1].also_use = ["a"]; });
		const policy = read(f.policy);
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		expect(read(f.policy)).toBe(policy);
		const reply = JSON.parse(refused.stdout), fresh = (reply.draft ?? reply) as Draft;
		expect(fresh.surprises).toEqual(["b loses this source too"]);
		expect(f.run(["apply", fresh.id, fresh.effect, "--yes", "--json"]).status).toBe(0);
		expect(f.list().sources.some(row => row.id === installed.id)).toBe(false);
	} finally { f.close(); }
});

test("Remove source names a package skill that takes its skill's name back", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const pack = f.rel("pack");
		write(path.join(pack, "package.json"), '{"name":"fixture-pack","version":"1.0.0","omp":{"skills":["skills"]}}\n');
		skill(pack, skillName);
		write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), `extensions: [${JSON.stringify(pack)}]\n`);
		const { draft } = f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a"] });
		expect(draft.surprises).toEqual([`a: ${skillName} loads from pack instead`]);
	} finally { f.close(); }
});

test("Remove source refuses details from before an update and still offers review without the cached Git tree", () => {
	const f = sourceFixture();
	try {
		const remote = plain(f.remote()), before = f.install(remote.url, ["a"]);
		const commit = remote.markdown();
		const { row } = f.check(before.id);
		expect(row.commit).toBe(commit);
		const stale = f.run(["source", "remove", "-", "--json"], { id: before.id, generation: before.generation, spheres: ["a"] });
		expect(stale.status, stale.detail).toBe(1);
		expect(JSON.parse(stale.stdout).refused).toContain("source changed");
		const marker = JSON.parse(read(path.join(row.bundle, "kit-source.json")));
		fs.rmSync(f.rel("state/simul/kit-sources/fetches", marker.cache, "git"), { recursive: true });
		const { draft } = f.source<{ draft: Draft }>("remove", { id: row.id, generation: row.generation, spheres: ["a"] });
		expect(draft.surprises).toContain("Kit cannot compare the installed files with their Git commit");
		f.apply(draft);
		expect(f.list().sources.some(source => source.id === row.id)).toBe(false);
	} finally { f.close(); }
});

test("Remove source counts a loss only where a sphere had the skill", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a", "b"]);
		editPolicy(f.policy, raw => { raw.spheres[1].settings = { "skills.ignoredSkills": [skillName] }; });
		const { draft } = f.source<{ draft: Draft & { loses?: unknown } }>("remove", { id: installed.id, spheres: ["a", "b"] });
		expect(draft.loses).toEqual([{ sphere: "a", items: 1 }]);
		write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), `skills:\n  ignoredSkills: [${skillName}]\n`);
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status, refused.detail).toBe(1);
		const fresh = JSON.parse(refused.stdout).draft;
		expect(fresh.loses).toBeUndefined();
		f.apply(fresh);
		expect(f.list().sources.some(row => row.id === installed.id)).toBe(false);
	} finally { f.close(); }
});

test("An interrupted Remove source finishes although a file changed after its first write", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a"] });
		// The proof is step 0, the spheres file step 1: stop after that write.
		expect(f.run(["apply", draft.id, draft.effect, "--yes", "--json"], undefined, { SIMUL_KIT_TEST_CRASH: "receipt:1" }).signal).toBe("SIGKILL");
		fs.writeFileSync(path.join(installed.generation, "skills", skillName, "notes.md"), "Mine\n");
		const done = f.run(["recover", draft.id, "finish", "--yes", "--json"]);
		expect(done.status, done.detail).toBe(0);
		expect(f.list().sources.some(row => row.id === installed.id)).toBe(false);
	} finally { f.close(); }
});

test("Remove source returns a fresh draft when a file it already listed changes again", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const added = path.join(installed.generation, "skills", skillName, "notes.md");
		fs.writeFileSync(added, "Mine\n");
		const { draft } = f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a"] });
		fs.writeFileSync(added, "Mine, again\n");
		const refused = f.run(["apply", draft.id, draft.effect, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		const fresh = JSON.parse(refused.stdout).draft as Draft | undefined;
		expect(fresh?.surprises).toEqual([`Local changes in ${skillName}/notes.md`]);
		expect(f.run(["apply", fresh!.id, fresh!.effect, "--yes", "--json"]).status).toBe(0);
	} finally { f.close(); }
});

test("A removed source whose files are gone is not offered and its Undo changes nothing", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("remove", { id: installed.id, spheres: ["a"] });
		f.apply(draft);
		fs.rmSync(installed.generation, { recursive: true });
		const after = manifest([installed.bundle, f.policy]);
		const history = JSON.parse(f.run(["history", "--json"]).stdout) as { entries: { id: string }[] };
		expect(history.entries.some(row => row.id === draft.id)).toBe(false);
		const refused = f.run(["undo", draft.id, "--yes", "--json"]);
		expect(refused.status).toBe(1);
		expect(manifest([installed.bundle, f.policy])).toEqual(after);
	} finally { f.close(); }
});

test("A source gesture's Undo refuses once a file of the source changed; the Undo button does not", () => {
	const f = sourceFixture();
	try {
		const installed = f.install(plain(f.remote()).url, ["a"]);
		const { draft } = f.source<{ draft: Draft }>("attach", { id: installed.id, spheres: ["b"] });
		f.apply(draft);
		const script = path.join(installed.generation, "skills", skillName, "run.sh");
		fs.writeFileSync(script, "#!/bin/sh\n", { mode: 0o755 });
		const exact = f.run(["undo", draft.id, "--if-exact", "--yes", "--json"]);
		expect(exact.status).toBe(1);
		expect(JSON.parse(exact.stdout)).toMatchObject({ code: "undo-refused" });
		expect(f.current(installed.id).spheres.slice().sort()).toEqual(["a", "b"]);
		fs.rmSync(script);
		f.undo(draft.id);
		expect(f.current(installed.id).spheres).toEqual(["a"]);
	} finally { f.close(); }
});

test("A source chip turned back is no Undo when it would also turn another sphere", () => {
	const f = sourceFixture();
	try {
		editPolicy(f.policy, raw => { raw.spheres.push({ name: "c", bundles: [], also_use: ["b"] }); });
		const installed = f.install(plain(f.remote()).url, ["a", "b"]);
		const { draft } = f.source<{ draft: Draft }>("detach", { id: installed.id, spheres: ["b"] });
		expect(draft.surprises).toEqual(["c loses this source too"]);
		f.apply(draft);
		const after = read(f.policy);
		const exact = f.run(["undo", draft.id, "--if-exact", "--yes", "--json"]);
		expect(exact.status).toBe(1);
		expect(JSON.parse(exact.stdout)).toMatchObject({ code: "undo-refused", refused: "This changes more than b" });
		expect(read(f.policy)).toBe(after);
		f.undo(draft.id);
		expect(f.current(installed.id).spheres.slice().sort()).toEqual(["a", "b", "c"]);
	} finally { f.close(); }
});
