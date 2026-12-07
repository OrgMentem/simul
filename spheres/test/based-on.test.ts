import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { prepareBasedOn, stageBasedOn } from "../src/based-on";
import { checkSpheresText } from "../src/spheres-check";
import { editSpheresFile } from "../src/edit";
import { readSpheresFile, type Raw } from "../src/spheres-file";
import { projectFacts } from "../src/anchors";
import { which } from "../src/which";
import { fixture, json, read, write } from "./kit-engine-fixture";

test("An outside deny reaches linked spheres in template order and keeps the local exception", () => {
	const f = fixture();
	try {
		const cp = f.rel("client"), sub = f.rel("branch");
		const initial = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], also_use: ["b"], deny: ["first"], settings: { first: true } }, f.spheres[1]],
			lists: Object.fromEntries(["first", "local", "second"].map(name => [name, { items: [`skill:${name}`] }])) };
		const parent = { name: "client", projects_folder: cp };
		const adjusted = { ...parent, also_use: ["a", "b"], bundles: [f.a], deny: ["first", "local"], settings: { first: true } };
		const first = prepareBasedOn(initial, stageBasedOn(initial, parent, "a", adjusted));
		const ready = prepareBasedOn(first, stageBasedOn(first, { name: "branch", projects_folder: sub }, "client"));
		const later = JSON.parse(JSON.stringify(ready));
		later.spheres[0].deny = ["second", "first"];
		json(f.policy, later);
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(sub), file, f.root).deny).toEqual(["second", "first", "local"]);
		expect(file.spheres.find(s => s.name === "branch")?.also_use).toEqual(["client", "a", "b"]);
		const editor = write(f.rel("editor"), '#!/bin/sh\nexec cp "$SOURCE" "$1"\n');
		fs.chmodSync(editor, 0o700);
		const source = json(f.rel("edited.json"), { ...later, spheres: later.spheres.slice(1) });
		const output: string[] = [];
		expect(editSpheresFile({ file: f.policy, editsDir: f.rel("edits"), home: f.root, env: { ...f.env, VISUAL: editor, SOURCE: source },
			out: () => {}, err: reason => output.push(reason) })).toBe(0);
		const deleted = readSpheresFile(f.policy, f.root);
		if (!deleted.present) throw new Error(output.join("\n"));
		expect(deleted.links.client).toMatchObject({ state: "missing", sphere: "a" });
		expect(deleted.spheres.find(s => s.name === "client")?.bundles).toEqual([f.a, path.join(f.aProject, ".agents")]);
		expect(which(projectFacts(sub), deleted, f.root).deny).toEqual(["second", "first", "local"]);
		const beforeBreak = read(f.policy);
		const draft = f.plan({ op: "break-link", name: "client", projects: [cp] });
		f.apply(draft);
		const breakResult = readSpheresFile(f.policy, f.root);
		if (!breakResult.present) throw new Error("Missing policy");
		expect(breakResult.links.client).toBeUndefined();
		expect(which(projectFacts(cp), breakResult, f.root).deny).toEqual(["second", "first", "local"]);
		f.undo(draft);
		expect(read(f.policy)).toBe(beforeBreak);
	} finally { f.close(); }
});

test("The same resolver rejects a cycle in the edit check and at publication", () => {
	const raw: Raw = { version: 2, owner: "tools", spheres: [{ name: "a" }, { name: "b" }, { name: "c" }],
		editors: { simul: { based_on: { a: { sphere: "c" }, b: { sphere: "a" }, c: { sphere: "b" } } } } };
	expect(() => prepareBasedOn(null, raw)).toThrow("based_on_cycle");
	expect(checkSpheresText(JSON.stringify(raw), "/home/user").refusals).toContain("based_on_cycle at /editors/simul/based_on/a");
});
