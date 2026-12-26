import { describe, expect, test } from "bun:test";
import { checkSpheresText, layoutJson } from "../src/index.ts";
import { spheresFileFrom } from "../src/spheres-file.ts";

const base = { version: 2, owner: "tools", spheres: [{ name: "source", projects_folder: "~/source" }] };
const text = (raw: unknown) => JSON.stringify(raw);

describe("validate an edit", () => {
	for (const [draft, prefix] of [
		["{ nope", "not JSON:"],
		["7", "the spheres file is not a JSON object"],
		['{"version":2,"version":2,"owner":"tools","spheres":[]}', 'the top level: the key "version" is there twice'],
		[text({ ...base, version: 100 }), "version is 100; it must be 2"],
		[text({ ...base, owner: "any" }), 'owner is "any"; it must be "tools" or "hand"'],
		[text({ ...base, owner: undefined }), 'owner is missing; it must be "tools" or "hand"'],
		[text({ ...base, spheres: false }), "spheres is not an array"],
		[text({ ...base, spheres: [null] }), "invalid_sphere_name at /spheres/0/name"],
		[text({ ...base, spheres: [{ name: "work?" }] }), "invalid_sphere_name at /spheres/0/name"],
		[text({ ...base, spheres: [...base.spheres, base.spheres[0]] }), "duplicate_sphere_name at /spheres/1/name"],
		[text({ ...base, spheres: [{ name: "work", projects_folder: "relative" }] }), "invalid_projects_folder at /spheres/0/projects_folder"],
		[text({ ...base, spheres: [{ name: "work", auto_adds: [{ kind: "folder", value: "x" }] }] }), "invalid_auto_add at /spheres/0/auto_adds/0"],
	]) test(`refuses ${prefix}`, () => {
		const res = checkSpheresText(draft, "/home/user");
		expect(res.text).toBeNull();
		expect(res.refusals[0]).toStartWith(prefix);
	});
	test("reports every envelope defect", () => {
		const res = checkSpheresText('{"version":0,"version":0,"owner":"x","spheres":4}', "/home/user");
		expect(res.refusals).toHaveLength(4);
		expect(res.text).toBeNull();
	});
	test("keeps unknown keys and warns about invalid entries without losing valid ones", () => {
		const raw = {
			...base,
			spheres: [{ name: "source", allow: ["none"], deny: ["missing"], "keep-me": 5 }],
			lists: { unused: { restricted: true, items: ["skill:review", "mcp:invalid*"] } },
			editors: { other: { selection: "work" } },
		};
		const out = checkSpheresText(text(raw), "/home/user");
		expect(out.refusals).toEqual([]);
		expect(JSON.parse(out.text!)).toEqual(raw);
		expect(out.warnings).toEqual([
			"exact_item_wildcard at /lists/unused/items/1",
			"unknown_list at /spheres/0/allow/0",
			"unknown_list at /spheres/0/deny/0",
			"restricted list unused: no sphere allows it, so its items are closed in every folder",
		]);
	});
});

test("warns about a linked sphere's own unreadable value", () => {
	const parent = "f31993bb-d9fb-4954-915c-c005ff93746f", child = "e89a7504-e2c1-4a48-a12c-96adc12044ec";
	const raw = {
		...base,
		spheres: [{ name: "source", template_id: parent, modes: ["w"] }, { name: "child", template_id: child, modes: "work" }],
		editors: { simul: { based_on: { child: { sphere: "source", template_id: parent, child_id: child } } } },
	};
	expect(checkSpheresText(text(raw), "/home/user").warnings).toContain("invalid_modes at /spheres/1/modes");
});

test("a list whose restriction cannot be read is an issue of every project", () => {
	const file = spheresFileFrom({ ...base, lists: { a: { restricted: "yes", items: [] } } }, "/home/user");
	expect(file.present && file.issues).toContainEqual({ code: "invalid_list", at: "/lists/a/restricted", project: "*" });
});

test("formatting keeps the order and scalar spelling and names nested duplicate keys", () => {
	const raw = '{ "z": [ { "field": 1.50, "fi\\u0065ld": 1e2 } ], "a":"\\u0061" }';
	const conventional = '{\n  "z": [\n    {\n      "field": 1.50,\n      "fi\\u0065ld": 1e2\n    }\n  ],\n  "a": "\\u0061"\n}\n';
	expect(layoutJson(raw)).toEqual({ text: conventional, duplicates: [{ where: "z[0]", key: "field" }] });
});
