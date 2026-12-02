import { describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { areasFileFrom } from "../src/areas-file.ts";
import { checkAreasText } from "../src/areas-check.ts";
import { layoutJson } from "../src/json-text.ts";
import { planPolicy } from "../src/plan.ts";

const HOME = "/h";
const BASE = { version: 1, owner: "tools", areas: [{ name: "oss", paths: ["~/@oss"], allow: ["my-no-train"] }], restricted: { "my-no-train": { models: ["*/meta/muse-*"] } } };
const check = (v: unknown) => checkAreasText(typeof v === "string" ? v : JSON.stringify(v), HOME);
const area = (over: Record<string, unknown>) => ({ ...BASE, areas: [{ ...BASE.areas[0], ...over }] });

describe("the check of a person's text (brief 4C2A)", () => {
	test("a good text passes with no warning, in the contract's format", () => {
		const c = check(BASE);
		expect(c).toEqual({ refusals: [], warnings: [], text: `${JSON.stringify(BASE, null, 2)}\n` });
	});

	const refusals: [string, string, string][] = [
		["text that is not JSON", '{ "version": 1, ', "not JSON: "],
		["JSON that is not an object", "[1]", "the areas file is not a JSON object"],
		["a key twice in one object", '{"version":1,"owner":"tools","areas":[{"name":"a","paths":["/a"],"allow":[],"allow":["x"]}]}', 'areas[0]: the key "allow" is there twice'],
		["another version", JSON.stringify({ ...BASE, version: 2 }), "version is 2; it must be 1"],
		["an owner that is neither tools nor hand", JSON.stringify({ ...BASE, owner: "radar" }), 'owner is "radar"; it must be "tools" or "hand"'],
		["no owner", JSON.stringify({ ...BASE, owner: undefined }), 'owner is missing; it must be "tools" or "hand"'],
		["areas that is not an array", JSON.stringify({ ...BASE, areas: {} }), "areas is not an array"],
		["an area that is not an object", JSON.stringify({ ...BASE, areas: ["oss"] }), "areas[0] is not an object"],
		["a name that is not valid", JSON.stringify(area({ name: "Oss" })), 'areas[0]: the name "Oss" is not valid'],
		["a name that an earlier area has", JSON.stringify({ ...BASE, areas: [BASE.areas[0], { name: "oss", paths: ["/x"] }] }), 'areas[1]: the name "oss" is also the name of areas[0]'],
		["paths that is not an array", JSON.stringify(area({ paths: "~/@oss" })), "area oss: paths must be a list of one or more folders"],
		["paths that is empty", JSON.stringify(area({ paths: [] })), "area oss: paths must be a list of one or more folders"],
		["a path that is not valid", JSON.stringify(area({ paths: ["~/@oss", "rel/x"] })), 'area oss: the path "rel/x" is not valid'],
	];
	for (const [what, text, line] of refusals)
		test(`refused: ${what}`, () => {
			const c = checkAreasText(text, HOME);
			expect(c.text).toBeNull();
			expect(c.refusals.length).toBe(1);
			expect(c.refusals[0]).toStartWith(line);
		});

	test("every refusal is reported, not only the first", () => {
		const c = check({ version: 2, owner: "x", areas: [{ name: "A", paths: [] }] });
		expect(c.refusals.length).toBe(4);
	});

	test("a text with owner hand passes", () => {
		expect(check({ ...BASE, owner: "hand" }).refusals).toEqual([]);
	});

	const warnings: [string, unknown, string][] = [
		["an allow that the top level does not define", area({ allow: ["my-no-train", "client-x-only"] }), 'area oss allows client-x-only, which "restricted" does not define; it allows nothing'],
		["a deny that the top level does not define", area({ deny: ["clients-only"] }), 'area oss denies clients-only, which "deny" does not define; it blocks nothing'],
		["a restricted list that no area allows", { ...BASE, restricted: { ...BASE.restricted, "client-x-only": { models: ["*glm*"] } } }, "restricted client-x-only: no area allows it, so its models are blocked in every folder"],
		["a models value that is not a list", { ...BASE, restricted: { "my-no-train": { models: "*/meta/muse-*" } } }, "restricted my-no-train: models is not a list; it blocks nothing"],
		["a models entry that is not a non-empty string", { ...BASE, restricted: { "my-no-train": { models: [""] } } }, 'restricted my-no-train: models entry "" is not a non-empty string; it blocks nothing'],
		["a definition that is not an object", { ...BASE, restricted: { "my-no-train": [] } }, "restricted my-no-train is not an object; it restricts nothing"],
		["a restricted list in the first shape", { ...BASE, restricted: { "my-no-train": { modelRoles: { smol: "a/b" }, fallbackChains: {} } } }, "restricted my-no-train: modelRoles and fallbackChains are the first shape and block nothing; give the patterns in models"],
		["a deny in the first shape", { ...area({ deny: ["d"] }), deny: { d: { modelRoles: {} } } }, "deny d: modelRoles is the first shape and blocks nothing; give the patterns in models"],
		["an old key at the top level", { ...BASE, grants: {} }, 'the old key "grants" has no meaning; the key is now "restricted"; it is kept as written'],
		["an old key of the areas", { ...BASE, domains: [] }, 'the old key "domains" has no meaning; the key is now "areas"; it is kept as written'],
		["an old key at the top level for a deny", { ...BASE, limits: {} }, 'the old key "limits" has no meaning; the key is now "deny"; it is kept as written'],
		["an old key on an area", area({ grants: ["x"] }), 'area oss: the old key "grants" has no meaning; the key is now "allow"; it is kept as written'],
		["an old key on an area for a deny", area({ limits: ["x"] }), 'area oss: the old key "limits" has no meaning; the key is now "deny"; it is kept as written'],
		["an old key on an area for the projects folder", area({ base: false }), 'area oss: the old key "base" has no meaning; the key is now "projects_folder"; it is kept as written'],
	];
	for (const [what, v, line] of warnings)
		test(`warned, and written: ${what}`, () => {
			const c = check(v);
			expect(c.refusals).toEqual([]);
			expect(c.warnings).toEqual([line]);
			expect(c.text).toBe(`${JSON.stringify(v, null, 2)}\n`);
		});

	test("keys of other programs and keys that nobody knows: kept, each key and value in the person's order and spelling", () => {
		const text = `{"x-first":{"b":1,"a":2},"version":1,"areas":[{"paths":["/w"],"name":"w","x-area":{"2026":"y","1":1.50}}],
			"editors":{"simul":{"view":"All","shown":["w"]}},"owner":"tools","x-last":["\\u00e9",1e3,null,true,{}, []]}`;
		const c = checkAreasText(text, HOME);
		expect(c.refusals).toEqual([]);
		expect(c.warnings).toEqual([]);
		expect(c.text).toBe(`{
  "x-first": {
    "b": 1,
    "a": 2
  },
  "version": 1,
  "areas": [
    {
      "paths": [
        "/w"
      ],
      "name": "w",
      "x-area": {
        "2026": "y",
        "1": 1.50
      }
    }
  ],
  "editors": {
    "simul": {
      "view": "All",
      "shown": [
        "w"
      ]
    }
  },
  "owner": "tools",
  "x-last": [
    "\\u00e9",
    1e3,
    null,
    true,
    {},
    []
  ]
}
`);
		expect(JSON.parse(c.text!)).toEqual(JSON.parse(text));
	});
});

describe("the layout of a JSON text", () => {
	test("equals JSON.stringify with two spaces for every fixture file of the contract, from any spacing", () => {
		const dir = path.join(import.meta.dir, "../../tests/fixtures/agent-areas");
		for (const f of fs.readdirSync(dir)) {
			if (!f.endsWith(".json")) continue;
			const value = JSON.parse(fs.readFileSync(path.join(dir, f), "utf8"));
			const want = `${JSON.stringify(value, null, 2)}\n`;
			expect(layoutJson(JSON.stringify(value)).text).toBe(want);
			expect(layoutJson(JSON.stringify(value, null, "\t\n ")).text).toBe(want);
		}
	});
	test("a key twice is found with its place, also when nested", () => {
		expect(layoutJson('{"a":{"b":[{"c":1,"c":2}]},"a":0}').duplicates).toEqual([{ where: "a.b[0]", key: "c" }, { where: "", key: "a" }]);
	});
});

describe("the plan of a session: the one new warning (brief 4C2A)", () => {
	test("a definition in the first shape gives a warning, and its models patterns keep their meaning", () => {
		const reg = areasFileFrom({ version: 1, owner: "tools", areas: [], restricted: { r: { models: ["a/*"], fallbackChains: {} } }, deny: { d: { modelRoles: {} } } }, HOME);
		const p = planPolicy({ areasFile: reg, allow: [], deny: ["d"], read: () => undefined });
		expect(p.warnings).toEqual([
			"restricted r: fallbackChains is the first shape and blocks nothing; give the patterns in models",
			"deny d: modelRoles is the first shape and blocks nothing; give the patterns in models",
		]);
		expect(p.restricted).toEqual(["a/*"]);
	});
});
