import * as fs from "node:fs";
import { expect, test } from "bun:test";
import { read } from "./kit-engine-fixture";
import { skillName, sourceFixture, type SourceDraft } from "./kit-source-fixture";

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
