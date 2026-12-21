import * as fs from "node:fs";
import { expect, test } from "bun:test";
import * as path from "node:path";
import { read } from "./kit-engine-fixture";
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
		expect(JSON.parse(refused.stdout).draft?.surprises ?? JSON.parse(refused.stdout).surprises).toContain("b loses this source too");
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
