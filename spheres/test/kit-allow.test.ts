import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as path from "node:path";
import { readSpheresFile } from "../src/spheres-file.ts";
import { fixture, json, read, skill, write } from "./kit-engine-fixture.ts";

type Fixture = ReturnType<typeof fixture>;
const extension = path.resolve(import.meta.dir, "../extension/simul-spheres.ts");
function readPolicy(f: Fixture) { return JSON.parse(read(f.policy)); }
function linkExtension(f: Fixture) {
	const dir = path.join(f.env.PI_CODING_AGENT_DIR, "extensions");
	fs.mkdirSync(dir, { recursive: true });
	fs.symlinkSync(extension, path.join(dir, "simul-spheres.ts"));
}
/** Spheres a, b and c deny the list Shared; project entry ap/one denies it too. */
function shared(f: Fixture, items = ["skill:publish-docs", "skill:draft-notes"]) {
	const file = skill(f.a, "publish-docs");
	const one = f.rel("ap/one");
	fs.mkdirSync(one, { recursive: true });
	linkExtension(f);
	const raw = readPolicy(f);
	raw.spheres.push({ name: "c", bundles: [f.a], deny: ["Shared"] });
	raw.spheres[0].deny = ["Shared"];
	raw.spheres[1].deny = ["Shared"];
	raw.lists = { Shared: { items } };
	raw.projects = { "~/ap/one": { deny: ["Shared"] } };
	json(f.policy, raw);
	return { file, one };
}

test("allow in one sphere past a shared deny list keeps every other holder's deny, and Undo restores the file", () => {
	const f = fixture();
	try {
		const { file, one } = shared(f);
		const before = read(f.policy);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Shared" });
		// The tap named its result: the other holders keep the deny, so nothing surprises.
		expect(p.surprises).toEqual([]);
		expect(p).toMatchObject({ reach: { list: "Shared", item: "skill:publish-docs", kept: ["b", "c", one],
			spheres: expect.arrayContaining([expect.objectContaining({ sphere: "a", after: expect.objectContaining({ open: true }) })]) } });
		f.apply(p);
		const after = readPolicy(f);
		expect(after.lists.Shared.items).toEqual(["skill:draft-notes"]);
		expect(after.lists["Off in b"].items).toEqual(["skill:publish-docs"]);
		expect(after.lists["Off in c"].items).toEqual(["skill:publish-docs"]);
		expect(after.lists["Off in ~/ap/one"].items).toEqual(["skill:publish-docs"]);
		expect(after.spheres.map((s: { deny: string[] }) => s.deny)).toEqual([["Shared"], ["Shared", "Off in b"], ["Shared", "Off in c"]]);
		expect(after.projects["~/ap/one"].deny).toEqual(["Shared", "Off in ~/ap/one"]);
		f.undo(p);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("allow of a rule keeps the other holders' deny in the rule overlay", () => {
	const f = fixture();
	try {
		const file = write(path.join(f.a, "rules", "same.md"), "---\nalwaysApply: true\n---\nsame\n");
		linkExtension(f);
		const raw = readPolicy(f);
		raw.spheres.push({ name: "c", bundles: [f.a], deny: ["Shared"] });
		for (const sphere of raw.spheres) sphere.deny = ["Shared"];
		// A hand-written rule item in the root list, and no overlay yet: each holder's new list makes it.
		raw.lists = { Shared: { items: ["rule:same"] } };
		json(f.policy, raw);
		const before = read(f.policy);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Shared" });
		expect(p.surprises).toEqual([]);
		f.apply(p);
		const after = readPolicy(f);
		expect(after.lists.Shared.items).toEqual([]);
		expect(after.editors.simul.rule_items).toEqual({ "Off in b": ["rule:same"], "Off in c": ["rule:same"] });
		f.undo(p);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("allow in a template keeps the deny of a sphere based on it; the other way refuses", () => {
	const f = fixture();
	try {
		const file = skill(f.env.PI_CODING_AGENT_DIR, "publish-docs");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Shared"] }, f.spheres[1]],
			lists: { Shared: { items: ["skill:publish-docs", "skill:draft-notes"] } } });
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" }));
		const deny = (name: string) => {
			const parsed = readSpheresFile(f.policy, f.root);
			if (!parsed.present) throw Error("Missing policy");
			return parsed.spheres.find(row => row.name === name)!.deny;
		};
		const linked = read(f.policy);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Shared" });
		expect(p).toMatchObject({ reach: { kept: ["clients"] } });
		f.apply(p);
		expect(deny("a")).toEqual(["Shared"]);
		expect(deny("clients")).toEqual(["Shared", "Off in clients"]);
		const written = JSON.parse(read(f.policy));
		expect(written.lists["Off in clients"].items).toEqual(["skill:publish-docs"]);
		expect(written.editors.simul.based_on.clients.overrides.deny).toEqual({ add: ["Off in clients"] });
		f.undo(p);
		expect(read(f.policy)).toBe(linked);
		// The template's own list would reach clients too: Kit says so instead of writing a deny that holds there.
		f.refuse(["plan", "-"], /clients takes its denies from a, which also denies list Shared/,
			{ op: "allow", path: file, spheres: ["clients"], list: "Shared" });
	} finally { f.close(); }
});

test("allow past a deny list that only the sphere uses is the plain lift", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		const raw = readPolicy(f);
		raw.spheres[0].deny = ["Off in a"];
		raw.lists = { "Off in a": { items: ["skill:publish-docs"] } };
		json(f.policy, raw);
		const before = read(f.policy);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"] });
		expect(p.surprises).toEqual([]);
		f.apply(p);
		expect(readPolicy(f).lists["Off in a"].items).toEqual([]);
		f.undo(p);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("allow refuses what its edits cannot express exactly", () => {
	const f = fixture();
	try {
		const { file } = shared(f, ["skill:publish-*"]);
		f.refuse(["plan", "-"], /List Shared denies publish-docs through the pattern skill:publish-\*/, { op: "allow", path: file, spheres: ["a"] });
		const raw = readPolicy(f);
		raw.lists.Shared = { items: ["skill:publish-docs"] };
		// Another sphere also denies b's own list: adding the item there would reach it too.
		raw.lists["Off in b"] = { items: [] };
		raw.spheres[2].deny.push("Off in b");
		json(f.policy, raw);
		f.refuse(["plan", "-"], /List Off in b also applies in c/, { op: "allow", path: file, spheres: ["a"] });
		raw.spheres[2].deny = ["Shared"];
		raw.lists.Shared.restricted = true;
		json(f.policy, raw);
		f.refuse(["plan", "-"], /List Shared is restricted/, { op: "allow", path: file, spheres: ["a"] });
	} finally { f.close(); }
});

test("allow past a restricted pattern names the same pattern in the sphere's own allow list", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "deploy-preview");
		const raw = readPolicy(f);
		raw.lists = { Frontier: { restricted: true, items: ["skill:deploy-*", "mcp:prod-db"] } };
		raw.spheres[1].allow = ["Frontier"];
		json(f.policy, raw);
		const before = read(f.policy);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Frontier" });
		expect(p.surprises).toEqual([]);
		expect(p).toMatchObject({ reach: { list: "Allow in a", opens: ["skill:deploy-*"] } });
		f.apply(p);
		const after = readPolicy(f);
		expect(after.lists["Allow in a"]).toEqual({ restricted: true, items: ["skill:deploy-*"] });
		expect(after.spheres[0].allow).toEqual(["Allow in a"]);
		expect(after.lists.Frontier).toEqual(raw.lists.Frontier);
		f.undo(p);
		expect(read(f.policy)).toBe(before);
		// The pattern opens a second skill in the sphere: the draft names it.
		skill(f.a, "deploy-staging");
		const wider = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Frontier" });
		expect(wider.surprises).toContain("a: allows skill:deploy-staging");
	} finally { f.close(); }
});

test("allow names a sphere based on a holder that takes the holder's new Off list against its own exception", () => {
	const f = fixture();
	try {
		const file = skill(f.env.PI_CODING_AGENT_DIR, "docs");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Shared"] }, { ...f.spheres[1], deny: ["Shared"] }],
			lists: { Shared: { items: ["skill:docs", "skill:other"] } } });
		f.apply(f.plan({ op: "new-sphere", name: "c", destination: f.rel("c"), template: "b" }));
		const raw = readPolicy(f);
		raw.editors.simul.based_on.c.overrides = { deny: { remove: ["Shared"] } };
		json(f.policy, raw);
		const parsed = readSpheresFile(f.policy, f.root);
		if (!parsed.present) throw Error("Missing policy");
		expect(parsed.spheres.find(row => row.name === "c")!.deny).toEqual([]);
		// b keeps the deny through Off in b, which c inherits: c would start to deny docs.
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Shared" });
		expect(p.surprises).toContain("c: denies skill:docs");
	} finally { f.close(); }
});

test("allow past a restriction names a sphere based on the asked one that opens too", () => {
	const f = fixture();
	try {
		const file = skill(f.env.PI_CODING_AGENT_DIR, "deploy-preview");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, lists: { Frontier: { restricted: true, items: ["skill:deploy-*"] } } });
		f.apply(f.plan({ op: "new-sphere", name: "child", destination: f.rel("child"), template: "a" }));
		// No projects folder to check: only the policy shows what the child gets.
		const raw = readPolicy(f);
		delete raw.spheres.find((row: { name: string }) => row.name === "child").projects_folder;
		json(f.policy, raw);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Frontier" });
		expect(p.surprises).toContain("child: allows skill:deploy-preview");
		expect(p.surprises).not.toContain("b: allows skill:deploy-preview");
	} finally { f.close(); }
});

test("allow past a restricted pattern that startup keeps closed though an allowed list names the skill", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "docs");
		const raw = readPolicy(f);
		raw.lists = { Named: { restricted: true, items: ["skill:docs"] }, Pattern: { restricted: true, items: ["skill:doc*"] } };
		raw.spheres[0].allow = ["Named"];
		json(f.policy, raw);
		const before = read(f.policy);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Pattern" });
		expect(p).toMatchObject({ reach: { list: "Allow in a", opens: ["skill:doc*"] } });
		expect(p.surprises).toEqual([]);
		f.apply(p);
		const after = readPolicy(f);
		expect(after.lists["Allow in a"]).toEqual({ restricted: true, items: ["skill:doc*"] });
		expect(after.spheres[0].allow).toEqual(["Named", "Allow in a"]);
		f.undo(p);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("allow past a restricted pattern names each other skill it opens in a sphere based on the asked one", () => {
	const f = fixture();
	try {
		const file = skill(f.env.PI_CODING_AGENT_DIR, "docs");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres,
			lists: { Pattern: { restricted: true, items: ["skill:doc*"] }, "Own c": { items: ["skill:docs"] } } });
		f.apply(f.plan({ op: "new-sphere", name: "c", destination: f.rel("c"), template: "a" }));
		// c inherits a's allows and denies docs itself; documentation lives only in a bundle that c adds. c has no
		// projects folder, so no check shows what it gets: only the policy does.
		const extra = f.rel("extra");
		skill(extra, "documentation");
		const raw = readPolicy(f);
		raw.editors.simul.based_on.c.overrides = { deny: { add: ["Own c"] }, bundles: { add: [extra] } };
		delete raw.spheres.find((row: { name: string }) => row.name === "c").projects_folder;
		json(f.policy, raw);
		const p = f.plan({ op: "allow", path: file, spheres: ["a"], list: "Pattern" });
		expect(p.surprises).toContain("c: allows skill:documentation");
		expect(p.surprises).not.toContain("c: allows skill:docs");
	} finally { f.close(); }
});
