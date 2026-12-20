import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";

type Refusal = { refused: string; field?: string; fieldChanged?: boolean };
const refusal = (reply: unknown) => reply as Refusal;

test("an edit applies without a draft, and Undo restores the file", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), text = read(file);
		const p = f.plan({ op: "edit", path: file, name: "notes", kind: "skill", fields: { description: "Edited in place" },
			expected: { description: "A short description" }, expectedPresent: { description: true } });
		expect(p).toMatchObject({ surprises: [] });
		f.apply(p);
		expect(read(file)).toContain("description: \"Edited in place\"");
		f.undo(p);
		expect(read(file)).toBe(text);
	} finally { f.close(); }
});

test("a field that changed on disk, an empty name and a taken name refuse at their field", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes");
		skill(f.a, "taken");
		write(file, read(file).replace("A short description", "Changed by hand"));
		const changed = refusal(f.refuse(["plan", "-"], /The field description changed/, { op: "edit", path: file, name: "notes", kind: "skill",
			fields: { description: "Mine" }, expected: { description: "A short description" }, expectedPresent: { description: true } }));
		expect(changed).toMatchObject({ field: "description", fieldChanged: true });
		expect(refusal(f.refuse(["plan", "-"], /Enter a name/, { op: "edit", path: file, name: "notes", kind: "skill", fields: { name: "" } })))
			.toMatchObject({ field: "name" });
		const taken = refusal(f.refuse(["plan", "-"], /already in/, { op: "edit", path: file, name: "notes", kind: "skill", fields: { name: "taken" } }));
		expect(taken.field).toBe("name");
		expect(taken.fieldChanged).toBeUndefined();
		const rule = write(path.join(f.a, "rules/rule.md"), '---\ncondition: "a"\n---\nBody\n');
		expect(refusal(f.refuse(["plan", "-"], /regular expression/, { op: "edit", path: rule, name: "rule", kind: "rule", fields: { condition: ["("] } })))
			.toMatchObject({ field: "condition" });
	} finally { f.close(); }
});

test("a rename that a used list matches, or that shares a name, is a surprise", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old"), other = skill(f.b, "rival");
		expect(f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "plain" } }).surprises).toEqual([]);
		const raw = JSON.parse(read(f.policy));
		raw.lists = { quiet: { items: ["skill:new"] }, unused: { items: ["skill:old"] } };
		raw.spheres[0].deny = ["quiet"];
		json(f.policy, raw);
		expect(f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "new" } }).surprises)
			.toEqual(["List quiet matches skill:new but not skill:old"]);
		expect(f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "rival" } }).surprises)
			.toEqual([`Another skill named rival: ${other}`]);
	} finally { f.close(); }
});

test("Delete sends a bundle skill straight to the Trash and Undo restores its folder", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), text = read(file);
		const draft = f.plan({ op: "delete", path: file, name: "notes", kind: "skill" });
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		expect(fs.existsSync(path.dirname(file))).toBe(false);
		expect(fs.existsSync(f.shelf)).toBe(false);
		f.undo(draft);
		expect(read(file)).toBe(text);
	} finally { f.close(); }
});

test("New bundle, New list, Delete and a Kit folder without a Shelf apply without a draft", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const bundle = path.join(f.a, "fresh");
		const created = f.plan({ op: "new-bundle", destination: bundle, spheres: ["a"] });
		expect(created.surprises).toEqual([]);
		f.apply(created);
		expect(fs.statSync(bundle).isDirectory()).toBe(true);
		const file = skill(f.a, "listed");
		expect(f.plan({ op: "new-list", path: file, list: "Quiet", spheres: ["a"] }).surprises).toEqual([]);
		expect(f.plan({ op: "new-list", path: file, list: "Quiet", spheres: ["a"], restricted: true }).surprises?.length).toBeGreaterThan(0);
		const raw = JSON.parse(read(f.policy));
		raw.lists = { Shared: { items: [] } };
		raw.spheres[1].deny = ["Shared"];
		json(f.policy, raw);
		expect(f.plan({ op: "other-list", path: file, list: "Shared", spheres: ["a"] }).surprises).toContain("b: also uses list Shared");
		const remove = f.plan({ op: "remove", path: file });
		f.apply(remove);
		const shelved = path.join(f.shelf, "skills/listed/SKILL.md"), text = read(shelved);
		const trashed = f.plan({ op: "delete", path: shelved });
		expect(trashed.surprises).toEqual([]);
		f.apply(trashed);
		expect(fs.existsSync(shelved)).toBe(false);
		f.undo(trashed);
		expect(read(shelved)).toBe(text);
		// A Shelf moves with the folder: that keeps its draft.
		expect(f.plan({ op: "setup-folder" }).surprises).toBeUndefined();
	} finally { f.close(); }
});

test("a Kit folder with no Shelf to move has no surprise", () => {
	const f = fixture();
	try {
		const setup = f.plan({ op: "setup-folder" });
		expect(setup.surprises).toEqual([]);
		f.apply(setup);
		expect(fs.statSync(f.rel("config/simul/kit/shelf")).isDirectory()).toBe(true);
	} finally { f.close(); }
});
