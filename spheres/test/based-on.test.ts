import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { prepareBasedOn, resolveBasedOn, stageBasedOn } from "../src/based-on";
import { checkSpheresText } from "../src/spheres-check";
import { editSpheresFile } from "../src/edit";
import { readSpheresFile, spheresFileFrom, type Raw } from "../src/spheres-file";
import { projectFacts } from "../src/anchors";
import { which } from "../src/which";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { patch } from "../src/kit/engine/fields";

test("an overlapping folder's startup block stays in the replacement review for a missing project", () => {
	const f = fixture();
	try {
		const region = f.rel("region"), root = path.join(region, "client"), project = path.join(root, "future");
		json(f.rel("omp", "mcp.json"), { mcpServers: { host: { url: "http://127.0.0.1:9/" } } });
		const overlay = { name: "overlay", auto_adds: [{ kind: "folder", value: region }], settings: { disabledExtensions: ["mcp:host"] } };
		const doc = { version: 2, owner: "tools", spheres: [f.spheres[0], overlay] };
		json(f.policy, doc);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination: root, projectFolder: project, template: "a" });
		overlay.settings.disabledExtensions = [];
		json(f.policy, doc);
		const result = f.cli(["apply", plan.id, plan.effect, "--yes"]);
		expect(result.reply?.draft?.proposal?.gains).toContain("mcp:host");
		expect(result.reply?.draft?.proposal?.summary).toMatchObject({ unknown: true });
		expect(fs.existsSync(project)).toBe(false);
	} finally { f.close(); }
});

test("a Git-only startup gain stays conditional when setup cannot check the launch folder", () => {
	const f = fixture();
	try {
		const root = f.rel("clients"), project = path.join(root, "future");
		const overlay = { name: "git-overlay", auto_adds: [{ kind: "marker", value: "./.git/HEAD" }],
			settings: { disabledExtensions: ["mcp:host"] } };
		const doc = { version: 2, owner: "tools", spheres: [f.spheres[0], overlay] };
		json(f.policy, doc);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination: root, projectFolder: project, template: "a" });
		expect(plan.proposal?.gitDifference).toMatchObject({ withoutGit: ["mcp:host"], withGit: [] });
		overlay.settings.disabledExtensions = [];
		json(f.policy, doc);
		const replacement = f.cli(["apply", plan.id, plan.effect, "--yes"]).reply?.draft;
		expect(replacement?.proposal?.gitGains).toEqual(["mcp:host"]);
		expect(replacement?.proposal?.gains ?? []).not.toContain("mcp:host");
		expect(replacement?.proposal?.summary).toMatchObject({ unknown: true });
		expect(fs.existsSync(project)).toBe(false);
	} finally { f.close(); }
});

test("a missing launch folder shows the kit estimate and gains from a changed template", () => {
	const f = fixture();
	try {
		const root = f.rel("client"), launch = path.join(root, "not-created");
		skill(f.a, "known");
		skill(f.a, "private");
		json(path.join(f.a, "mcp.json"), { mcpServers: { sample: { url: "http://127.0.0.1:9/" }, private: { url: "http://127.0.0.1:9/" } } });
		const file = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Closed"],
			settings: { disabledExtensions: ["mcp:private"], "task.disabledAgents": ["preset"], "skills.ignoredSkills": ["pending-*"] } }],
			lists: { Closed: { items: ["tool:write", "skill:private", "agent:hidden", "mcp:other", "extension:hidden"] } } };
		json(f.policy, file);
		const request = { op: "new-sphere", name: "clients", destination: root, projectFolder: launch, template: "a" };
		const before = f.plan(request);
		expect(before.proposal?.estimate).toMatchObject({ skills: 1, mcp: ["sample"] });
		file.spheres[0].deny = [];
		file.spheres[0].settings = { disabledExtensions: [], "task.disabledAgents": [], "skills.ignoredSkills": [] };
		json(f.policy, file);
		const next = f.cli(["apply", before.id, before.effect, "--yes"]).reply!.draft!;
		expect(next.proposal?.gains).toEqual(expect.arrayContaining(["tool:write", "skill:private", "agent:hidden", "mcp:other", "extension:hidden", "mcp:private", "agent:preset"]));
		expect(next.proposal?.reviewPatterns).toContainEqual(expect.objectContaining({ member: "skill:pending-*", added: false }));
		expect(next.proposal?.estimate).toMatchObject({ skills: 2, mcp: expect.arrayContaining(["sample", "private"]) });
		expect(next.proposal?.summary).toMatchObject({ project: launch, unknown: true });
		expect(fs.existsSync(launch)).toBe(false);
	} finally { f.close(); }
});

test("normalized Git markers cannot certify the pre-init state as the new project's kit", () => {
	const f = fixture();
	try {
		const root = f.rel("client"), launch = path.join(root, "alpha");
		fs.mkdirSync(launch, { recursive: true });
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], auto_adds: [{ kind: "marker", value: "./.git/HEAD" }] }] });
		const req = { op: "new-sphere", name: "clients", destination: root, projectFolder: launch };
		expect(f.plan(req).proposal?.summary).toMatchObject({ project: launch, unchecked: "Kit after git init is unchecked" });
		expect(Bun.spawnSync(["git", "init", "--quiet", launch]).exitCode).toBe(0);
		expect(f.plan(req).proposal?.summary?.also).toContain("a");
	} finally { f.close(); }
});

test("the enclosing Git remote cannot certify a project that Send initializes as its own repository", () => {
	const f = fixture();
	try {
		const root = f.rel("outer"), launch = path.join(root, "alpha");
		fs.mkdirSync(launch, { recursive: true });
		expect(Bun.spawnSync(["git", "init", "--quiet", root]).exitCode).toBe(0);
		expect(Bun.spawnSync(["git", "-C", root, "remote", "add", "origin", "https://example.invalid/outer"]).exitCode).toBe(0);
		json(f.policy, { version: 2, owner: "tools", spheres: [f.spheres[0], { name: "remote", auto_adds: [{ kind: "remote", value: "example.invalid/outer" }], deny: ["Closed"] }],
			lists: { Closed: { items: ["skill:private"] } } });
		const request = { op: "new-sphere", name: "clients", destination: root, projectFolder: launch, template: "a" };
		const draft = f.plan(request);
		expect(draft.proposal?.summary).toMatchObject({ project: launch, unknown: true, unchecked: "Kit after git init is unchecked", active: [] });
		expect(fs.existsSync(path.join(launch, ".git"))).toBe(false);
		expect(Bun.spawnSync(["git", "init", "--quiet", launch]).exitCode).toBe(0);
		const after = f.plan(request);
		expect(after.proposal?.summary).toMatchObject({ attached: true, unknown: false, deny: [] });
	} finally { f.close(); }
});

test("Other by hand keeps the selected template but contributes no sphere kit", () => {
	const f = fixture();
	try {
		const root = f.rel("client"), launch = path.join(root, "alpha");
		fs.mkdirSync(launch, { recursive: true });
		skill(f.a, "template-only");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, placements: { [launch]: null } });
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: root, projectFolder: launch, template: "a" });
		expect(draft.proposal?.link?.sphere).toBe("a");
		expect(draft.proposal?.summary).toMatchObject({ attached: false, also: [], skills: 0 });
	} finally { f.close(); }
});

test("Undo of a linked deny follows a renamed template without changing the rest of the restricted list", () => {
	const f = fixture();
	try {
		const item = skill(f.a, "renamed-template"), child = { name: "client", projects_folder: f.rel("client") };
		const file = { version: 2, owner: "tools", spheres: f.spheres, lists: { Tools: { restricted: true, items: [] } } };
		json(f.policy, prepareBasedOn(null, stageBasedOn(file, child, "a")));
		const attach = f.plan({ op: "other-list", action: "add", list: "Tools", path: item, spheres: ["client"] });
		f.apply(attach);
		const old = JSON.parse(read(f.policy)), next = structuredClone(old);
		next.spheres[0].name = next.editors.simul.based_on.client.sphere = "renamed";
		json(f.policy, prepareBasedOn(old, next, "effective", { rename: ["a", "renamed"] }));
		f.undo(attach);
		const restored = JSON.parse(read(f.policy));
		expect(restored.editors.simul.based_on.client.sphere).toBe("renamed");
		expect(restored.lists.Tools.items).toEqual([]);
		expect(resolveBasedOn(restored).states.client.state).toBe("linked");
	} finally { f.close(); }
});

test("setup checks the launch folder without placing the sphere at that child folder", () => {
	const f = fixture();
	try {
		const folder = f.rel("clients"), project = path.join(folder, "alpha");
		fs.mkdirSync(project, { recursive: true });
		skill(f.b, "launch-only");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[1], auto_adds: [{ kind: "folder", value: project }] }] });
		const plan = f.plan({ op: "new-sphere", name: "clients", destination: folder, projectFolder: project });
		expect(plan.proposal?.sphere.projects_folder).toBe("~/clients");
		expect(plan.proposal?.summary).toMatchObject({ project, also: ["b"], skills: 1 });
	} finally { f.close(); }
});

test("Undo of an unrelated sphere leaves an effective stored deny if its template later disappears", () => {
	const f = fixture();
	try {
		const before = JSON.parse(read(f.policy)), cp = f.rel("client");
		const file = prepareBasedOn(null, stageBasedOn(before, { name: "client", projects_folder: cp }, "a"));
		(file.spheres as Raw[])[0].deny = ["Closed"];
		file.lists = { Closed: { items: ["tool:write"] } };
		json(f.policy, file);
		const op = f.plan({ op: "new-sphere", name: "independent", destination: f.rel("independent") });
		f.apply(op); f.undo(op);
		const restored = JSON.parse(read(f.policy));
		restored.spheres = restored.spheres.filter(row => row.name !== "a");
		json(f.policy, restored);
		expect(which(projectFacts(cp), readSpheresFile(f.policy, f.root), f.root).deny).toEqual(["Closed"]);
	} finally { f.close(); }
});

test("Use discloses the access opened by a nested sphere's existing Allow", () => {
	const f = fixture();
	try {
		const client = f.rel("clients"), nested = path.join(client, "local");
		fs.mkdirSync(nested, { recursive: true });
		const file = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Tools"] }, f.spheres[1],
			{ name: "nested", projects_folder: nested, allow: ["Tools"] }], lists: { Tools: { restricted: true, items: ["tool:write"] } } };
		const graph = prepareBasedOn(null, stageBasedOn(file, { name: "clients", projects_folder: client }, "a"));
		json(f.policy, { ...graph, spheres: (graph.spheres as Raw[]).filter(s => s.name !== "a") });
		const result = f.plan({ op: "relink", name: "clients", template: "b", projects: [nested] });
		expect(result.warnings).toContain(`${nested}: allows tool:write · What loads is unchecked`);
		expect(result.warnings).toContain("clients: remove deny Tools · Other projects unchecked");
	} finally { f.close(); }
});

test("restoring an excluded inherited bundle at the end preserves the selected source order", () => {
	const f = fixture();
	try {
		const base = { version: 2, owner: "tools", spheres: [{ name: "a", bundles: [f.a, f.b] }] };
		const child = { name: "client", projects_folder: f.rel("client") };
		const saved = prepareBasedOn(null, stageBasedOn(base, child, "a", { ...child, bundles: [f.b] }));
		const edit = structuredClone(saved);
		(edit.spheres as Raw[])[1].bundles = [f.b, f.a];
		const result = prepareBasedOn(saved, edit);
		expect((resolveBasedOn(result).raw.spheres as Raw[])[1].bundles).toEqual([f.b, f.a]);
	} finally { f.close(); }
});

test("An outside deny reaches linked spheres in template order and keeps the local exception", () => {
	const f = fixture();
	try {
		const cp = f.rel("client"), sub = f.rel("branch");
		const initial = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], also_use: ["b"], deny: ["first"], settings: { first: true } }, f.spheres[1]],
			lists: Object.fromEntries(["first", "local", "second"].map(name => [name, { items: [`skill:${name}`] }])) };
		const parent = { name: "client", projects_folder: cp };
		const bundles = [path.join(f.aProject, ".agents"), f.a, path.join(f.bProject, ".agents"), f.b];
		const adjusted = { ...parent, bundles, deny: ["first", "local"], settings: { first: true } };
		const first = prepareBasedOn(initial, stageBasedOn(initial, parent, "a", adjusted));
		const ready = prepareBasedOn(first, stageBasedOn(first, { name: "branch", projects_folder: sub }, "client"));
		const later = JSON.parse(JSON.stringify(ready));
		later.spheres[0].deny = ["second", "first"];
		json(f.policy, later);
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(sub), file, f.root).deny).toEqual(["second", "first", "local"]);
		expect(file.spheres.find(s => s.name === "branch")?.bundles).toEqual([path.join(cp, ".agents"), ...bundles]);
		const editor = write(f.rel("editor"), '#!/bin/sh\nexec cp "$SOURCE" "$1"\n');
		fs.chmodSync(editor, 0o700);
		const source = json(f.rel("edited.json"), { ...later, spheres: later.spheres.slice(1) });
		const output: string[] = [];
		expect(editSpheresFile({ file: f.policy, editsDir: f.rel("edits"), home: f.root, env: { ...f.env, VISUAL: editor, SOURCE: source },
			out: () => {}, err: reason => output.push(reason) })).toBe(0);
		const deleted = readSpheresFile(f.policy, f.root);
		if (!deleted.present) throw new Error(output.join("\n"));
		expect(deleted.links.client).toMatchObject({ state: "missing", sphere: "a" });
		expect(deleted.spheres.find(s => s.name === "client")?.bundles).toEqual(bundles);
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

test("Deleting the template and editing the child in the same save keeps the new child policy", () => {
	const f = fixture();
	try {
		const origin = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] }, Closed: { items: ["skill:closed"] } } };
		const client = { name: "client", projects_folder: f.rel("client") }, leaf = { name: "leaf", projects_folder: f.rel("leaf") };
		const first = prepareBasedOn(origin, stageBasedOn(origin, client, "a"));
		const linked = prepareBasedOn(first, stageBasedOn(first, leaf, "client"));
		const before = JSON.parse(JSON.stringify(linked));
		before.spheres[0].deny = ["Closed"]; // New parent policy, not yet present in the stored child.
		for (const input of ["stored", "effective"] as const) {
			const shown = structuredClone(input === "effective" ? resolveBasedOn(before).raw : before);
			shown.spheres = shown.spheres.filter(row => row.name !== "a");
			const row = shown.spheres.find(s => s.name === "client");
			delete row.allow;
			row.also_use = ["b"];
			row.discover = "folders";
			const saved = prepareBasedOn(before, shown, input);
			const policy = resolveBasedOn(saved);
			expect(policy.states.client.state).toBe("missing");
			for (const name of ["client", "leaf"]) {
				const child = (policy.raw.spheres as Raw[]).find(s => s.name === name)!;
				expect(child.allow).toBeUndefined();
				expect(child.deny).toEqual(["Closed"]);
				expect(child.discover).toBe("folders");
			}
			expect((policy.raw.spheres as Raw[]).find(s => s.name === "client")?.also_use).toEqual(["b"]);
		}
	} finally { f.close(); }
});

test("The same resolver rejects a cycle in the edit check and at publication", () => {
	const rows = ["a", "b", "c"].map((name, i) => ({ name, template_id: `00000000-0000-4000-8000-00000000000${i}` }));
	const raw: Raw = { version: 2, owner: "tools", spheres: rows, editors: { simul: { based_on:
		Object.fromEntries(rows.map(({ name }, i) => {
			const parent = rows[(i + 2) % 3];
			return [name, { sphere: parent.name, template_id: parent.template_id, child_id: rows[i].template_id }];
		})) } } };
	expect(() => prepareBasedOn(null, raw)).toThrow("based_on_cycle");
	expect(checkSpheresText(JSON.stringify(raw), "/home/user").refusals).toContain("based_on_cycle at /editors/simul/based_on/a");
});

test("The shell writer saves child Off for a grant the parent now also gives", () => {
	const f = fixture();
	try {
		const privateList = { restricted: true, items: ["skill:private"] };
		const ownDeny = { items: ["skill:closed"] };
		const initial = { version: 2, owner: "tools", spheres: f.spheres, lists: { Private: privateList, Block: ownDeny } };
		const child = { name: "clients", projects_folder: f.rel("clients") };
		const fields = { ...child, bundles: [f.rel("ap/.agents"), f.a], allow: ["Private"], deny: ["Block"] };
		const stored = prepareBasedOn(null, stageBasedOn(initial, child, "a", fields));
		const raw = JSON.parse(JSON.stringify(stored));
		Object.assign(raw.spheres[0], { allow: ["Private"], deny: ["Block"] });
		json(f.policy, raw);
		const snapshot = read(f.policy);
		const script = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");
		const resolver = path.resolve(import.meta.dir, "../src/based-on-write.ts");
		const exe = f.rel(".bun/bin/bun");
		fs.mkdirSync(path.dirname(exe), { recursive: true });
		fs.symlinkSync(process.execPath, exe);
		const view = Bun.spawnSync([process.execPath, resolver, "--resolve"], { stdin: Buffer.from(snapshot) });
		expect(view.exitCode).toBe(0);
		const effective = JSON.parse(view.stdout.toString());
		const hand = Bun.spawnSync([process.execPath, resolver, "--resolve"], {
			stdin: Buffer.from(snapshot.replace('"owner": "tools"', '"owner": "hand", "exact": 9007199254740993')),
		});
		expect(hand.exitCode).toBe(0);
		expect(hand.stdout.toString()).toContain('"exact":9007199254740993');
		expect(JSON.parse(hand.stdout.toString()).spheres.at(-1)).toMatchObject({ allow: ["Private"], deny: ["Block"] });
		expect(effective.spheres.at(-1)).toMatchObject({ allow: ["Private"], deny: ["Block"] });
		delete effective.spheres.at(-1).allow;
		delete effective.spheres.at(-1).deny;
		const pending = json(f.rel("edit.tmp"), effective);
		const result = Bun.spawnSync(["/bin/sh", script, f.policy, `${f.policy}.lock`, pending, "present", resolver],
			{ env: f.env, stdin: Buffer.from(snapshot) });
		expect(result.stdout.toString()).toBe("");
		expect(result.exitCode).toBe(0);
		const saved = JSON.parse(read(f.policy));
		expect(saved.editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Private"] }, deny: { remove: ["Block"] } });
		const checked = readSpheresFile(f.policy, f.root);
		expect(which(projectFacts(child.projects_folder), checked, f.root)).toMatchObject({ allow: [], deny: [] });
		expect(which(projectFacts(f.aProject), checked, f.root)).toMatchObject({ allow: ["Private"], deny: ["Block"] });
	} finally { f.close(); }
});

test.each([undefined, "old-invalid-id"])("Undo keeps unrelated sphere edits, link entries, and list membership (prior ID: %s)", template_id => {
	const f = fixture();
	try {
		const file = skill(f.a, "sample");
		const base = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], template_id, deny: ["Block"] }, f.spheres[1]],
			lists: { Block: { items: ["skill:sample", "skill:second"] } } };
		json(f.policy, base);
		const cp = f.rel("clients");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" });
		f.apply(draft);
		const lift = f.plan({ op: "lift", list: "Block", path: file });
		f.apply(lift);
		const unrelated = JSON.parse(read(f.policy));
		unrelated.spheres[1].modes = ["Work"];
		unrelated.lists.Unrelated = { items: ["rule:other"] };
		unrelated.lists.Block.items.push("skill:third");
		json(f.policy, unrelated);
		f.undo(lift);
		const restored = JSON.parse(read(f.policy));
		expect(restored.lists).toEqual({ Block: { items: ["skill:sample", "skill:second", "skill:third"] }, Unrelated: { items: ["rule:other"] } });
		const broken = f.plan({ op: "break-link", name: "clients" });
		f.apply(broken);
		const other = JSON.parse(read(f.policy));
		const extra = { name: "extra", template_id: "5595b966-cde3-4664-8b09-2482dffdde73" };
		other.spheres.push(extra);
		const template = { sphere: "a", template_id: other.spheres[0].template_id, child_id: extra.template_id };
		expect(typeof template.template_id).toBe("string");
		other.editors.simul.based_on.extra = template;
		json(f.policy, other);
		f.undo(broken);
		const relinked = JSON.parse(read(f.policy));
		expect(relinked.editors.simul.based_on).toEqual({ clients: { ...template, child_id: other.spheres.find(row => row.name === "clients").template_id }, extra: template });
		f.undo(draft);
		const final = JSON.parse(read(f.policy));
		expect(final.spheres.map(row => [row.name, row.modes])).toEqual([["a", undefined], ["b", ["Work"]], ["extra", undefined]]);
		expect(final.editors.simul.based_on).toEqual({ extra: template });
		expect(final.spheres[0].template_id).toBe(template.template_id);
		expect(resolveBasedOn(final).states.extra.state).toBe("linked");
		expect(final.lists).toEqual(restored.lists);
	} finally { f.close(); }
});

test("Undo publishes the current inherited deny and the later template change", () => {
	const f = fixture();
	try {
		const id = "98825183-0cbd-4da4-91c1-a1bef1037449", existing = { name: "existing", projects_folder: f.rel("existing"), template_id: "6c794ea4-21f0-4198-a10b-7b20a8865d91" };
		const base = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], template_id: id, deny: ["Closed"], discover: "git" }, existing],
			lists: { Closed: { items: ["skill:private"] } }, editors: { simul: { based_on: {
				existing: { sphere: "a", template_id: id, child_id: existing.template_id }, archived: { sphere: "a", template_id: id },
			} } } };
		json(f.policy, base);
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" });
		f.apply(draft);
		const after = JSON.parse(read(f.policy));
		expect(after.spheres[1]).toMatchObject({ deny: ["Closed"], discover: "git" });
		after.spheres[0].discover = "folders";
		after.editors.simul.based_on.unrelated = { sphere: "b" };
		json(f.policy, after);
		f.undo(draft);
		const undone = JSON.parse(read(f.policy));
		expect(undone.spheres[1]).toMatchObject({ ...existing, deny: ["Closed"], discover: "folders" });
		expect(undone.editors.simul.based_on).toEqual({ ...base.editors.simul.based_on, unrelated: { sphere: "b" } });
		expect((resolveBasedOn(undone).raw.spheres as Raw[])[1]).toMatchObject({ deny: ["Closed"], discover: "folders" });
	} finally { f.close(); }
});

test("The resolver uses the first duplicate sphere, like the policy readers", () => {
	const id = "f31993bb-d9fb-4954-915c-c005ff93746f";
	const raw = { version: 2, spheres: [{ name: "a", template_id: id, bundles: ["/first"] }, { name: "a", bundles: ["/duplicate"] },
		{ name: "child", template_id: "e89a7504-e2c1-4a48-a12c-96adc12044ec" }], editors: { simul: { based_on: {
			child: { sphere: "a", template_id: id, child_id: "e89a7504-e2c1-4a48-a12c-96adc12044ec" } } } } };
	const effective = resolveBasedOn(raw).raw.spheres as Raw[];
	expect(effective[2].bundles).toEqual(["/first"]);
});

const PARENT = "f31993bb-d9fb-4954-915c-c005ff93746f", CHILD = "e89a7504-e2c1-4a48-a12c-96adc12044ec";
// `a` is the template and `child` is linked to it; the published child denies `d`.
function linkedPair(template: Raw, child: Raw = {}): Raw {
	return { version: 2, spheres: [{ name: "a", template_id: PARENT, deny: ["d"], ...template },
		{ name: "child", template_id: CHILD, deny: ["d"], ...child }, { name: "b" }],
		lists: { d: { items: ["tool:x"] }, e: { items: ["tool:y"] } },
		editors: { simul: { based_on: { child: { sphere: "a", template_id: PARENT, child_id: CHILD } } } } };
}
const childRow = (raw: Raw) => (raw.spheres as Raw[])[1];

test.each([
	["a bad child deny", { deny: ["d"] }, { deny: "e" }, ["d"]],
	["a bad child modes value", { deny: ["d", "e"] }, { modes: "work" }, ["d", "e"]],
	["a bad template modes value", { deny: ["d", "e"], modes: "work" }, {}, ["d", "e"]],
	["a bad template also_use", { deny: ["d", "e"], also_use: "b" }, {}, ["d", "e"]],
])("A session with %s keeps the template's denies", (_, template, child, deny) => {
	const raw = linkedPair(template, child);
	expect(childRow(resolveBasedOn(raw).raw).deny).toEqual(deny);
	// Publication keeps the value that no reader could read.
	const published = childRow(prepareBasedOn(raw, structuredClone(raw)));
	for (const [field, value] of Object.entries(child)) expect(published[field]).toEqual(value);
});

test("A bad template deny leaves the child's stored deny, and only the child's bad list is reported", () => {
	expect(childRow(resolveBasedOn(linkedPair({ deny: "d" })).raw).deny).toEqual(["d"]);
	const result = resolveBasedOn(linkedPair({}, { deny: "e" }));
	expect(result.bad).toEqual([{ code: "unknown_list", at: "/spheres/1/deny" }]);
	expect(result.problems).toEqual([]);
});

test("A child of a template with an unreadable deny starts degraded, and so does its own child", () => {
	const raw = linkedPair({ deny: "d" });
	const grand = "0b4a2c1e-3f5d-4a7b-8c9d-1e2f3a4b5c6d";
	(raw.spheres as Raw[]).push({ name: "grand", template_id: grand });
	Object.assign((raw.editors as { simul: { based_on: Raw } }).simul.based_on, { grand: { sphere: "child", template_id: CHILD, child_id: grand } });
	const file = spheresFileFrom(raw, "/Users/u");
	if (!file.present) throw Error("Missing policy");
	const missed = file.issues.filter(issue => issue.at.endsWith("/deny")).map(issue => issue.sphere);
	expect(missed).toEqual(expect.arrayContaining(["a", "child", "grand"]));
	expect(file.problems.map(problem => problem.at)).toEqual(["/spheres/0/deny"]);
});

test.each([
	["the child's deny", {}, { deny: "e" }, {}, { deny: ["d", "e"] }],
	["the template's deny", { deny: "d" }, {}, { deny: ["d"] }, { deny: ["d", "e"] }],
	["the template's modes", { modes: "w" }, {}, { modes: ["w"] }, { deny: ["d", "e"] }],
])("Repairing %s in the save that adds a deny keeps the deny", (_, template, child, fixedTemplate, edit) => {
	const before = linkedPair(template, child), after = structuredClone(before);
	Object.assign((after.spheres as Raw[])[0], fixedTemplate);
	Object.assign(childRow(after), edit);
	expect(childRow(prepareBasedOn(before, after)).deny).toEqual(["d", "e"]);
});

test.each([
	["modes", "Work"], ["settings", []], ["also_use", "b"],
])("A template's bad %s value does not stop a folder move", (field, value) => {
	const raw = linkedPair({ [field]: value });
	expect(() => prepareBasedOn(null, structuredClone(raw))).not.toThrow();
});

test("An effective draft cannot drop a child's unreadable list, and leaves its bad modes", () => {
	const effective = (raw: Raw) => structuredClone(resolveBasedOn(raw).raw);
	const bad = linkedPair({}, { deny: "e" });
	expect(() => prepareBasedOn(bad, effective(bad), "effective")).toThrow("unknown_list at /spheres/1/deny");
	const modes = linkedPair({ modes: ["w"] }, { modes: "work" });
	expect(childRow(prepareBasedOn(modes, effective(modes), "effective")).modes).toBe("work");
});

test.each([
	["the template's bad also_use", { also_use: "b" }, undefined],
	["an also-used sphere's bad bundles", { also_use: ["b"] }, "x"],
])("A linked child keeps its stored bundles past %s", (_, template, used) => {
	const raw = linkedPair(template, { bundles: ["/k"] });
	if (used !== undefined) (raw.spheres as Raw[])[2].bundles = used;
	expect(childRow(resolveBasedOn(raw).raw).bundles).toEqual(["/k"]);
});

test("Deleting the template keeps the child's unreadable modes", () => {
	const before = linkedPair({}, { modes: "work" }), after = structuredClone(before);
	(after.spheres as Raw[]).shift();
	expect((prepareBasedOn(before, after).spheres as Raw[])[0].modes).toBe("work");
});

test.each([
	["a rename keeps the unreadable value", { name: "kid" }, "work"],
	["a repair of it stays", { modes: ["x"] }, ["x"]],
])("In an effective draft of a child, %s", (_, edit, modes) => {
	const before = linkedPair({ modes: ["w"] }, { modes: "work" });
	const draft = structuredClone(resolveBasedOn(before).raw), child = childRow(draft);
	Object.assign(child, edit);
	const links = (draft.editors as { simul: { based_on: Raw } }).simul.based_on;
	if (child.name !== "child") { links[child.name as string] = links.child; delete links.child; }
	const rename = ["child", child.name as string] as const;
	expect(childRow(prepareBasedOn(before, draft, "effective", { rename })).modes).toEqual(modes);
});

test("Freezing a child keeps no value it cannot express", () => {
	const before = linkedPair({}, { deny: "e" }), after = structuredClone(before);
	(after.spheres as Raw[]).shift();
	expect(() => prepareBasedOn(before, after)).toThrow("Fix deny of child first");
});

test("A name-only link, a foreign ID and an ambiguous ID all keep the last published policy", () => {
	const id = "f31993bb-d9fb-4954-915c-c005ff93746f", other = "59e95341-3a07-438b-ad26-298744da8d84";
	for (const [parent, link, sibling] of [[undefined, undefined, undefined], [id, undefined, undefined], [other, id, undefined], [id, id, id]]) {
		const raw = { version: 2, spheres: [{ name: "a", template_id: parent }, { name: "b", template_id: sibling },
			{ name: "child", template_id: "7d00a424-f4c9-4230-9103-df424a115886", deny: ["Global"] }], editors: { simul: { based_on: {
				child: { sphere: "a", template_id: link, child_id: "7d00a424-f4c9-4230-9103-df424a115886" } } } } };
		const result = resolveBasedOn(raw);
		expect(result.states.child.state).toBe("missing");
		expect((result.raw.spheres as Raw[])[2].deny).toEqual(["Global"]);
	}
});

test.each(["a", "b", "clients"])("Kit Undo preserves a later deny attached to %s and live template changes", name => {
	const f = fixture();
	try {
		const one = skill(f.env.PI_CODING_AGENT_DIR, "one"), two = skill(f.env.PI_CODING_AGENT_DIR, "two");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres,
			lists: { First: { items: ["skill:one"] }, Other: { items: ["skill:two"] }, Parent: { items: ["skill:third"] } } });
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" }));
		const a = f.plan({ op: "deny", path: one, spheres: [name], list: "First" });
		f.apply(a);
		f.apply(f.plan({ op: "deny", path: two, spheres: [name], list: "Other" }));
		const changed = JSON.parse(read(f.policy));
		(changed.spheres[0].deny ??= []).push("Parent");
		json(f.policy, changed);
		if (name === "clients") {
			const conflict = structuredClone(changed);
			conflict.editors.simul.based_on.clients.overrides.allow = { add: ["First"] };
			json(f.policy, conflict);
			const bytes = read(f.policy), refused = f.cli(["undo", a.id, "--yes"]);
			expect(refused.reply?.refused).toContain("First");
			expect(read(f.policy)).toBe(bytes);
			json(f.policy, changed);
			// The refusal wrote nothing and left nothing to recover: Undo runs again.
			f.undo(a);
		} else f.undo(a);
		const parsed = readSpheresFile(f.policy, f.root);
		if (!parsed.present) throw Error("Missing policy");
		expect(parsed.spheres.find(row => row.name === name)!.deny).toContain("Other");
		expect(parsed.spheres.find(row => row.name === name)!.deny).not.toContain("First");
		expect(parsed.spheres.find(row => row.name === "clients")!.deny).toContain("Parent");
		if (name === "clients") expect(JSON.parse(read(f.policy)).editors.simul.based_on.clients.overrides.deny).toEqual({ add: ["Other"] });
	} finally { f.close(); }
});

test("A replan keeps the reviewed Adjust exception and asks for approval again", () => {
	const f = fixture();
	try {
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"], deny: ["Tools"] }, f.spheres[1]],
			lists: { Tools: { items: ["tool:write", "tool:remote-*"] }, Private: { restricted: true, items: ["skill:private"] }, Later: { restricted: true, items: ["skill:added-later"] } } });
		const child = { name: "clients", projects_folder: f.rel("clients") };
		const basis = resolveBasedOn(stageBasedOn(JSON.parse(read(f.policy)), child, "a")).bases.get("clients")!;
		const request = { op: "new-sphere", name: "clients", destination: child.projects_folder, template: "a",
			adjusted: { ...basis, allow: [] }, adjustFrom: f.plan({ op: "new-sphere", name: "clients", destination: child.projects_folder, template: "a" }).id };
		const draft = f.plan(request);
		// The template gains a skill and loses the allow before Apply, so the CLI makes a new plan.
		skill(path.join(f.aProject, ".agents"), "added-later");
		const changed = JSON.parse(read(f.policy));
		changed.spheres[0].allow = ["Later"];
		changed.spheres[0].deny = [];
		json(f.policy, changed);
		const stale = f.cli(["apply", draft.id, draft.effect, "--yes"]);
		expect(stale.status).toBe(1);
		expect(stale.reply?.refused).toBe("The draft changed: review it again");
		const replacement = stale.reply!.draft!;
		expect(replacement.effect).not.toBe(draft.effect);
		expect(JSON.parse(read(f.policy)).spheres.some(row => row.name === "clients")).toBe(false);
		const proposal = replacement.proposal!;
		expect(proposal.sphere.allow).toEqual(["Later"]);
		expect(proposal.gains).toEqual(["tool:write", "skill:added-later"]);
		expect(proposal.reviewPatterns).toContainEqual({ sphere: "clients", list: "Tools", member: "tool:remote-*", mode: "deny", added: false });
		const second = f.plan({ ...request, reviewFrom: replacement.id, adjustFrom: replacement.id, adjusted: { ...proposal.sphere, discover: "folders" } });
		expect(second.proposal?.gains).toEqual(["tool:write", "skill:added-later"]);
		f.apply(second);
		const saved = JSON.parse(read(f.policy));
		expect(saved.editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Private"] }, discover: "folders" });
		// With the template's allow back, the child keeps its Off choice.
		saved.spheres[0].allow = ["Private"];
		json(f.policy, saved);
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(child.projects_folder), file, f.root).allow).toEqual([]);
	} finally { f.close(); }
});

test("A linked adjustment without its reviewed template is refused", () => {
	const f = fixture();
	try {
		const child = f.rel("clients");
		f.refuse(["plan", "-"], /Adjust a linked sphere against its reviewed template/,
			{ op: "new-sphere", name: "clients", destination: child, template: "a", adjusted: { name: "clients", projects_folder: child } });
		expect(fs.existsSync(child)).toBe(false);
	} finally { f.close(); }
});

test("A rename in the same save keeps the child's exception", () => {
	const f = fixture();
	try {
		const initial = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] } } };
		json(f.policy, initial);
		const child = { name: "clients", projects_folder: f.rel("clients") };
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: child.projects_folder, template: "a" }));
		const before = read(f.policy);
		// A hand edit supplies no rename hint and can change both names and folders.
		const edited = JSON.parse(before);
		const row = edited.spheres.find((s: Raw) => s.name === "clients");
		row.name = "customers";
		row.projects_folder = f.rel("moved-customers");
		row.allow = (row.allow as string[]).filter(name => name !== "Private");
		edited.editors.simul.based_on.customers = edited.editors.simul.based_on.clients;
		delete edited.editors.simul.based_on.clients;
		const published = prepareBasedOn(JSON.parse(before), edited);
		expect(published.editors.simul.based_on.customers).toMatchObject({ sphere: "a", overrides: { allow: { remove: ["Private"] } } });
		json(f.policy, published);
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(row.projects_folder), file, f.root).allow).toEqual([]);
		expect(which(projectFacts(f.aProject), file, f.root).allow).toEqual(["Private"]);
	} finally { f.close(); }
});

test("A renamed child can change its folder and keep its exception through review and publication", () => {
	const f = fixture();
	try {
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] } } });
		const child = { name: "clients", projects_folder: f.rel("clients") };
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: child.projects_folder, template: "a" }));
		const before = read(f.policy);
		const edited = JSON.parse(before);
		const row = edited.spheres.find((s: Raw) => s.name === "clients");
		row.name = "customers";
		const nextFolder = f.rel("customers");
		fs.mkdirSync(nextFolder);
		row.projects_folder = nextFolder;
		row.allow = (row.allow as string[]).filter(name => name !== "Private");
		edited.editors.simul.based_on.customers = edited.editors.simul.based_on.clients;
		delete edited.editors.simul.based_on.clients;
		const script = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");
		const resolver = path.resolve(import.meta.dir, "../src/based-on-write.ts");
		const exe = f.rel(".bun/bin/bun");
		fs.mkdirSync(path.dirname(exe), { recursive: true });
		fs.symlinkSync(process.execPath, exe);
		const rename = ["clients", "customers"];
		const preview = Bun.spawnSync([process.execPath, resolver, "--preview"],
			{ env: f.env, stdin: Buffer.from(JSON.stringify({ before, after: JSON.stringify(edited), rename })) });
		if (!preview.success) throw new Error(preview.stdout.toString());
		const reviewed = JSON.parse(JSON.parse(preview.stdout.toString()).after);
		const pending = json(f.rel("edit.tmp"), edited);
		const result = Bun.spawnSync(["/bin/sh", script, f.policy, `${f.policy}.lock`, pending, "present", resolver, ...rename],
			{ env: f.env, stdin: Buffer.from(before) });
		expect(result.stdout.toString()).toBe("");
		expect(result.exitCode).toBe(0);
		const saved = JSON.parse(read(f.policy));
		expect(saved).toEqual(reviewed);
		expect(saved.editors.simul.based_on.customers).toMatchObject({ sphere: "a", overrides: { allow: { remove: ["Private"] } } });
		expect(saved.spheres.some((s: Raw) => s.name === "clients")).toBe(false);
		// A later parent edit reaches the renamed child through its new name.
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(nextFolder), file, f.root).allow).toEqual([]);
		saved.spheres[0].deny = ["Blocked"];
		saved.lists.Blocked = { items: ["skill:private"] };
		json(f.policy, saved);
		const after = readSpheresFile(f.policy, f.root);
		if (!after.present) throw new Error("Missing policy");
		expect(which(projectFacts(nextFolder), after, f.root).deny).toEqual(["Blocked"]);
	} finally { f.close(); }
});

test("A rename beside a new sphere still finds the renamed child", () => {
	const f = fixture();
	try {
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] } } });
		const child = { name: "clients", projects_folder: f.rel("clients") };
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: child.projects_folder, template: "a" }));
		const before = JSON.parse(read(f.policy)), edited = JSON.parse(read(f.policy));
		const row = edited.spheres.find((s: Raw) => s.name === "clients");
		row.name = "customers";
		row.allow = (row.allow as string[]).filter(name => name !== "Private");
		edited.editors.simul.based_on.customers = edited.editors.simul.based_on.clients;
		delete edited.editors.simul.based_on.clients;
		edited.spheres.push({ name: "extra", projects_folder: f.rel("extra") });
		const published = prepareBasedOn(before, edited, "stored", { rename: ["clients", "customers"] });
		expect(published.editors.simul.based_on.customers).toMatchObject({ sphere: "a", overrides: { allow: { remove: ["Private"] } } });
		expect(published.editors.simul.based_on.extra).toBeUndefined();
	} finally { f.close(); }
});

test("A new sphere that reuses a missing template's name stays detached", () => {
	const f = fixture();
	try {
		skill(path.join(f.aProject, ".agents"), "global-note");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Global"] }, f.spheres[1]],
			lists: { Global: { items: ["skill:global-note"] } } });
		const cp = f.rel("clients");
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" }));
		const applied = JSON.parse(read(f.policy));
		expect(applied.spheres.find((s: Raw) => s.name === "clients")?.deny).toEqual(["Global"]);
		// The template disappears by hand; its child keeps the last policy.
		const gone = JSON.parse(read(f.policy));
		gone.spheres = gone.spheres.filter((s: Raw) => s.name !== "a");
		json(f.policy, gone);
		const missing = read(f.policy);
		const newSphere = f.plan({ op: "new-sphere", name: "a", destination: f.rel("other"), template: null });
		f.apply(newSphere);
		const reusedByKit = readSpheresFile(f.policy, f.root);
		expect(which(projectFacts(cp), reusedByKit, f.root).deny).toEqual(["Global"]);
		expect(JSON.parse(read(f.policy)).editors.simul.based_on.clients.detached).toBe(true);
		f.undo(newSphere);
		expect(read(f.policy)).toBe(missing);
		// A new, unrelated sphere takes the name.
		const reused = JSON.parse(read(f.policy));
		reused.spheres.push({ name: "a", projects_folder: f.rel("other") });
		// No supported writer observes this replacement. Even a fresh reader
		// must keep the last deny until Use approves this new identity.
		json(f.policy, reused);
		const handBytes = read(f.policy);
		const frozen = readSpheresFile(f.policy, f.root);
		if (!frozen.present) throw new Error("Missing policy");
		expect(frozen.links.clients.state).toBe("missing");
		expect(which(projectFacts(cp), frozen, f.root).deny).toEqual(["Global"]);
		const sheet = Bun.spawnSync([process.execPath, path.resolve(import.meta.dir, "../src/based-on-write.ts"), "--resolve"],
			{ stdin: Buffer.from(handBytes) });
		expect(JSON.parse(sheet.stdout.toString()).editors.simul.based_on.clients.detached).toBe(true);
		const use = f.plan({ op: "relink", name: "clients", template: "a", projects: [cp] });
		expect(read(f.policy)).toBe(handBytes);
		f.apply(use);
		const approved = JSON.parse(read(f.policy));
		expect(approved.editors.simul.based_on.clients.template_id).not.toBe(applied.editors.simul.based_on.clients.template_id);
		expect(approved.editors.simul.based_on.clients.template_id).toBe(approved.spheres.find(s => s.name === "a").template_id);
		expect(which(projectFacts(cp), readSpheresFile(f.policy, f.root), f.root).deny).toEqual([]);
		f.undo(use);
		expect(read(f.policy)).toBe(handBytes);
		write(f.policy, missing);
		const before = read(f.policy), shadow = json(f.rel("shadow.json"), reused);
		const script = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");
		const resolver = path.resolve(import.meta.dir, "../src/based-on-write.ts");
		const exe = f.rel(".bun/bin/bun");
		fs.mkdirSync(path.dirname(exe), { recursive: true });
		fs.symlinkSync(process.execPath, exe);
		const result = Bun.spawnSync(["/bin/sh", script, f.policy, `${f.policy}.lock`, shadow, "present", resolver],
			{ env: f.env, stdin: Buffer.from(before) });
		expect(result.stdout.toString()).toBe("");
		const after = JSON.parse(read(f.policy));
		expect(after.editors.simul.based_on.clients.detached).toBe(true);
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(cp), file, f.root).deny).toEqual(["Global"]);
		// The new sphere has no list of its own.
		expect(which(projectFacts(f.rel("other")), file, f.root).deny).toEqual([]);
	} finally { f.close(); }
});

test("Reattaching on purpose takes the new template's policy", () => {
	const f = fixture();
	try {
		skill(path.join(f.aProject, ".agents"), "global-note");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Global"] }, f.spheres[1]],
			lists: { Global: { items: ["skill:global-note", "tool:write", "provider:local*", "model:local/test-*"] } } });
		const cp = f.rel("clients");
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" }));
		skill(f.b, "global-note");
		const gone = JSON.parse(read(f.policy));
		gone.spheres = gone.spheres.filter((s: Raw) => s.name !== "a");
		gone.spheres.push({ name: "dev", projects_folder: f.rel("dev"), bundles: [f.b] });
		const placed = f.rel("known-project"), matched = f.rel("auto-folder"), explicit = f.rel("requested");
		gone.spheres.push({ name: "leaf" }, { name: "via-folder", auto_adds: [{ kind: "folder", value: matched }] }, { name: "unmatched" });
		const id = gone.spheres.find(row => row.name === "clients").template_id;
		for (const [i, name] of ["leaf", "via-folder", "unmatched"].entries()) {
			const childId = `00000000-0000-4000-8000-00000000000${i}`;
			gone.spheres.find(row => row.name === name).template_id = childId;
			gone.editors.simul.based_on[name] = { sphere: "clients", template_id: id, child_id: childId };
		}
		gone.placements = { [placed]: "leaf" };
		json(f.policy, gone);
		const draft = f.plan({ op: "relink", name: "clients", template: "dev", projects: [explicit] });
		for (const sphere of ["clients", "leaf", "via-folder", "unmatched"]) {
			expect(draft.proposal?.policyChanges).toContainEqual(expect.objectContaining({ sphere, member: "tool:write", after: expect.objectContaining({ open: true }) }));
			for (const member of ["provider:local*", "model:local/test-*"]) expect(draft.proposal?.patternChanges)
				.toContainEqual({ sphere, list: "Global", mode: "deny", added: false, member });
		}
		expect(draft.before.projects.map(project => project.path)).toEqual(expect.arrayContaining([cp, placed, matched, explicit]));
		expect(draft.warnings).toContain("unmatched: no project checked");
		// The plan names the item that opens in the child, not only the new folder.
		expect(draft.changes).toContainEqual(expect.objectContaining({ project: cp,
			items: expect.arrayContaining([expect.objectContaining({ name: "global-note", path: path.join(f.b, "skills/global-note/SKILL.md"), after: "on" })]) }));
		f.apply(draft);
		const saved = JSON.parse(read(f.policy));
		expect(saved.editors.simul.based_on.clients).toEqual({ sphere: "dev", template_id: saved.spheres.find(s => s.name === "dev").template_id, child_id: id });
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(cp), file, f.root).deny).toEqual([]);
		expect(() => f.plan({ op: "relink", name: "clients", template: "b" })).toThrow("already has a live template");
	} finally { f.close(); }
});

test("The sheet undoes only its child exception through the writer after an independent parent or child edit", () => {
	const resolver = path.resolve(import.meta.dir, "../src/based-on-write.ts");
	const writer = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");
	const sheet = path.resolve(import.meta.dir, "../../tests/helpers/linked_undo.luau");
	const run = (args: string[], input?: string, env?: NodeJS.ProcessEnv) => {
		const result = Bun.spawnSync(args, { stdin: input === undefined ? undefined : Buffer.from(input), env });
		if (result.exitCode !== 0) throw new Error(`${result.stderr}\n${result.stdout}`);
		return result.stdout.toString();
	};
	for (const keepPrivate of [true, false]) {
		const f = fixture();
		try {
			const parent = { ...f.spheres[0], allow: ["Private", "Closed"] };
			const lists = Object.fromEntries(["Private", "Audit", "Closed"].map(name => [name, { restricted: true, items: [`skill:${name}`] }]));
			json(f.policy, { version: 2, owner: "tools", spheres: [parent, f.spheres[1]], lists });
			const cp = f.rel("clients");
			f.apply(f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" }));
			const exe = f.rel(".bun/bin/bun");
			fs.mkdirSync(path.dirname(exe), { recursive: true });
			fs.symlinkSync(process.execPath, exe);
			const publish = (draft: string) => {
				const previous = read(f.policy);
				const pending = write(f.rel("edit.json"), draft);
				run(["/bin/sh", writer, f.policy, `${f.policy}.lock`, pending, "present", resolver], previous, f.env);
				return read(f.policy);
			};
			const resolve = [process.execPath, resolver, "--resolve"];
			const initial = run(resolve, read(f.policy)), edit = [Bun.which("luau")!, sheet, "-a", initial, f.root];
			const published = publish(run(edit));
			expect(JSON.parse(published).editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Private"] } });
			const later = JSON.parse(published);
			const now = keepPrivate ? ["Private", "Closed", "Audit"] : ["Closed", "Audit"];
			later.spheres[0].allow = now;
			later.editors.simul.based_on.clients.overrides.allow.remove.push("Closed");
			// A hand edit keeps our Allow exception but changes the other half of
			// this same list's mode. Undo must refuse, even when the parent changed.
			const conflict = structuredClone(later);
			conflict.editors.simul.based_on.clients.overrides.deny = { add: ["Private"] };
			json(f.policy, conflict);
			const bytes = read(f.policy);
			expect(() => run([...edit, published, run(resolve, bytes)])).toThrow("List Private changed in clients");
			expect(read(f.policy)).toBe(bytes);
			json(f.policy, later);
			const saved = JSON.parse(publish(run([...edit, published, run(resolve, read(f.policy))])));
			expect(saved.spheres[0].allow).toEqual(now);
			expect(saved.editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Closed"] } });
			const file = readSpheresFile(f.policy, f.root);
			expect(which(projectFacts(cp), file, f.root).allow).toEqual(keepPrivate ? ["Private", "Audit"] : ["Audit"]);
		} finally { f.close(); }
	}
});

test("Nothing does not inherit an orphan link, and Undo restores the orphan without changing its template", () => {
	const f = fixture();
	try {
		const initial = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] } } };
		const live = prepareBasedOn(initial, stageBasedOn(initial, { name: "clients", projects_folder: f.rel("old") }, "a"));
		json(f.policy, { ...live, spheres: (live.spheres as Raw[]).filter(row => row.name !== "clients") });
		const before = read(f.policy), dest = f.rel("other");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: dest, template: null });
		expect(draft.proposal?.link).toBeUndefined();
		f.apply(draft);
		expect(which(projectFacts(dest), readSpheresFile(f.policy, f.root), f.root)).toMatchObject({ allow: [], deny: [] });
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("Renaming the template and changing the child in one save keeps its local exception", () => {
	const f = fixture();
	try {
		const initial = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] } } };
		const cp = f.rel("clients");
		const linked = prepareBasedOn(initial, stageBasedOn(initial, { name: "clients", projects_folder: cp }, "a"));
		const hand = JSON.parse(JSON.stringify(linked));
		hand.spheres[0].name = hand.editors.simul.based_on.clients.sphere = "renamed";
		delete hand.spheres.at(-1).allow;
		json(f.policy, prepareBasedOn(linked, hand));
		const file = readSpheresFile(f.policy, f.root);
		expect(which(projectFacts(cp), file, f.root).allow).toEqual([]);
		expect(which(projectFacts(f.aProject), file, f.root).allow).toEqual(["Private"]);
	} finally { f.close(); }
});

test.each(["tools", "hand"])("A Kit deny attaches to the effective policy under %s ownership", owner => {
	const f = fixture();
	try {
		const item = skill(f.a, "sample"), cp = f.rel("clients");
		const origin = { version: 2, owner, spheres: [{ ...f.spheres[0], deny: ["Block"] }, f.spheres[1]], lists: { Block: { items: [] } } };
		const linked = prepareBasedOn(origin, stageBasedOn(origin, { name: "clients", projects_folder: cp }, "a"));
		const hand = JSON.parse(JSON.stringify(linked));
		delete hand.spheres[0].deny; // The child row still carries yesterday's materialized deny.
		hand.spheres[0].settings = { disabledExtensions: ["mcp:private"] };
		json(f.policy, hand);
		const before = read(f.policy);
		const request = { op: "other-list", action: "add", path: item, list: "Block", spheres: ["clients"] };
		if (owner === "hand") {
			const answer = f.cli(["plan", "-"], request);
			const copy = answer.reply?.manualEdit;
			if (!copy) throw new Error("Kit did not return the hand edit");
			expect(answer.status).toBe(1);
			expect(copy.reach.attachments).toEqual(["clients"]);
			expect(read(f.policy)).toBe(before);
			patch(hand, copy.edits, f.policy);
			json(f.policy, hand);
		} else f.apply(f.plan(request));
		const file = readSpheresFile(f.policy, f.root);
		expect(which(projectFacts(cp), file, f.root).deny).toEqual(["Block"]);
		expect(which(projectFacts(f.aProject), file, f.root).deny).toEqual([]);
		const saved = JSON.parse(read(f.policy));
		expect(saved.editors.simul.based_on.clients.overrides.deny.add).toEqual(["Block"]);
		expect(saved.spheres.find((row: { name: string }) => row.name === "clients").settings).toEqual(hand.spheres[0].settings);
	} finally { f.close(); }
});

test("Undo removes a first sphere after normal use, but keeps newer editor metadata", () => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients") });
		f.apply(draft);
		const later = JSON.parse(read(f.policy));
		Object.assign(later.editors.simul, { last: "clients", other: "unchanged" });
		json(f.policy, later);
		f.undo(draft);
		expect(JSON.parse(read(f.policy))).toEqual({ version: 2, owner: "tools", spheres: [], editors: { simul: { other: "unchanged" } } });
		fs.unlinkSync(f.policy);
		const fresh = f.plan({ op: "new-sphere", name: "private", destination: f.rel("private") });
		f.apply(fresh);
		f.undo(fresh);
		expect(fs.existsSync(f.policy)).toBe(false);
	} finally { f.close(); }
});

test("Undo of Create clears only that sphere's choices before another sphere reuses the name", () => {
	const f = fixture();
	try {
		const request = { op: "new-sphere", name: "clients", destination: f.rel("clients") };
		const draft = f.plan(request);
		f.apply(draft);
		const later = JSON.parse(read(f.policy));
		Object.assign(later.editors.simul, {
			"pattern-kept:clients": true, "pattern-kept:a": true,
			source_skill_denies: { shared: { clients: ["one"], a: ["two"] }, own: { clients: ["three"] }, other: { b: ["four"] } },
		});
		json(f.policy, later);
		f.undo(draft);
		const kept = { "pattern-kept:a": true, source_skill_denies: { shared: { a: ["two"] }, other: { b: ["four"] } } };
		expect(JSON.parse(read(f.policy)).editors.simul).toEqual(kept);
		f.apply(f.plan({ ...request, destination: f.rel("new-clients") }));
		const editor = JSON.parse(read(f.policy)).editors.simul;
		expect(editor["pattern-kept:clients"]).toBeUndefined();
		expect(editor.source_skill_denies).toEqual(kept.source_skill_denies);
	} finally { f.close(); }
});

test("The reviewed seed rows and the child publish together; Undo keeps a later parent edit", () => {
	const f = fixture();
	try {
		const cp = f.rel("clients"), setup = { op: "new-sphere", name: "clients", destination: cp, template: "a",
			seeds: [{ name: "studio", projects_folder: "~/studio" }] };
		const draft = f.plan(setup);
		expect(draft.proposal?.seeded).toEqual(["studio"]);
		f.apply(draft);
		const applied = JSON.parse(read(f.policy));
		expect(applied.spheres.find(row => row.name === "studio")).toMatchObject({ from: "seed", projects_folder: "~/studio" });
		const edit = structuredClone(applied);
		edit.spheres[0].discover = "folders";
		json(f.policy, prepareBasedOn(applied, edit));
		f.undo(draft);
		const after = JSON.parse(read(f.policy));
		expect(after.spheres).toEqual([{ ...f.spheres[0], discover: "folders" }, f.spheres[1]]);
		expect(after.editors?.simul?.seeded).toBeUndefined();
	} finally { f.close(); }
});

test("Undo creation keeps the renamed template and removes the ID only if the first child still owns it", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" });
		f.apply(draft);
		const applied = JSON.parse(read(f.policy)), edit = structuredClone(applied);
		edit.spheres[0].name = edit.editors.simul.based_on.clients.sphere = "renamed";
		json(f.policy, prepareBasedOn(applied, edit, "effective", { rename: ["a", "renamed"] }));
		f.undo(draft);
		expect(JSON.parse(read(f.policy)).spheres).toEqual([{ ...f.spheres[0], name: "renamed" }, f.spheres[1]]);
		expect(fs.existsSync(f.rel("clients"))).toBe(false);
	} finally { f.close(); }
});

test("Nothing names an enclosing sphere and counts the skills its active bundle supplies", () => {
	const f = fixture();
	try {
		skill(f.a, "enclosing");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: path.join(f.aProject, "clients"), template: null });
		expect(draft.proposal?.summary).toMatchObject({ also: ["a"], skills: 1 });
		expect(draft.proposal?.link).toBeUndefined();
	} finally { f.close(); }
});

test("A subsequent placement protects a created sphere during Undo and recovery", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" });
		f.apply(draft);
		const applied = read(f.policy), later = JSON.parse(applied);
		later.placements = { [f.rel("outside")]: "clients" };
		json(f.policy, later);
		const before = read(f.policy), undo = f.cli(["undo", draft.id, "--yes"]);
		expect(undo.reply?.refused).toContain("new reference");
		expect(read(f.policy)).toBe(before);
		write(f.policy, applied);
		// The refusal wrote nothing and left nothing to recover: Undo runs again once the reference is gone.
		f.ok(["undo", draft.id, "--yes"]);
		expect(JSON.parse(read(f.policy)).spheres).toEqual(f.spheres);
	} finally { f.close(); }
});

test("Edit spheres cannot revive an orphan link when it reuses the child's name", () => {
	const f = fixture();
	try {
		const origin = JSON.parse(read(f.policy)), child = { name: "client", projects_folder: f.rel("old") };
		const graph = prepareBasedOn(origin, stageBasedOn(origin, child, "a"));
		const orphan = { ...graph, spheres: (graph.spheres as Raw[]).filter(row => row.name !== child.name) };
		const newRow = { ...child, projects_folder: f.rel("new") };
		for (const input of ["stored", "effective"] as const) {
			const rebuilt = prepareBasedOn(orphan, { ...orphan, spheres: [...orphan.spheres, newRow] }, input);
			expect((rebuilt.spheres as Raw[]).at(-1)).toEqual(newRow);
			expect(resolveBasedOn(rebuilt).states.client).toBeUndefined();
		}
		json(f.policy, orphan);
		const newLink = f.plan({ op: "new-sphere", name: "client", destination: newRow.projects_folder, template: "a" });
		f.apply(newLink);
		expect(resolveBasedOn(JSON.parse(read(f.policy))).bases.has("client")).toBe(true);
		f.undo(newLink);
		expect(JSON.parse(read(f.policy))).toEqual(orphan);
	} finally { f.close(); }
});

test("a list that a child turns off and on again is no conflict, and keeps the link's order", () => {
	const origin = { spheres: [{ name: "a", deny: ["closed", "quiet"], allow: ["private", "audit"] }] };
	const graph = prepareBasedOn(origin, stageBasedOn(origin, { name: "client" }, "a"));
	for (const field of ["deny", "allow"] as const) {
		const values = origin.spheres[0]![field];
		const off = JSON.parse(JSON.stringify(graph));
		off.spheres[1][field] = values.slice(1);
		off.editors.simul.based_on.client.overrides = { [field]: { remove: values.slice(0, 1) } };
		const without = prepareBasedOn(graph, off, "effective");
		const on = JSON.parse(JSON.stringify(without));
		on.spheres[1][field] = [values[1], values[0]];
		on.editors.simul.based_on.client.overrides = { [field]: { add: values.slice(0, 1) } };
		expect((prepareBasedOn(without, on, "effective").spheres as Raw[])[1]![field]).toEqual(values);
	}
});

test("a simultaneous local edit and a template exception keep each independent choice", () => {
	const origin = { spheres: [{ name: "a", allow: ["Private"], discover: "folders" }] };
	const graph = prepareBasedOn(origin, stageBasedOn(origin, { name: "client" }, "a"));
	for (const input of ["stored", "effective"] as const) {
		const hand = JSON.parse(JSON.stringify(graph));
		delete hand.spheres[1].allow;
		hand.editors.simul.based_on.client.overrides = { discover: null };
		const result = prepareBasedOn(graph, hand, input);
		expect((result.spheres as Raw[])[1]).not.toHaveProperty("allow");
		expect((result.spheres as Raw[])[1]).not.toHaveProperty("discover");
		hand.editors.simul.based_on.client.overrides.allow = { add: ["Other"] };
		expect(() => prepareBasedOn(graph, hand, input)).toThrow("Conflicting edits to client.allow");
	}
});

test("Undo Break cannot discard a frozen deny when its live template has disappeared", () => {
	const f = fixture();
	try {
		const original = JSON.parse(read(f.policy)), cp = f.rel("clients");
		const graph = prepareBasedOn(original, stageBasedOn(original, { name: "clients", projects_folder: cp }, "a"));
		const hand = JSON.parse(JSON.stringify(graph));
		hand.spheres[0].deny = ["Closed"];
		hand.lists.Closed = { items: ["tool:edit"] };
		json(f.policy, hand);
		const draft = f.plan({ op: "break-link", name: "clients" });
		f.apply(draft);
		const noParent = JSON.parse(read(f.policy));
		noParent.spheres = noParent.spheres.filter(row => row.name !== "a");
		json(f.policy, noParent);
		const before = read(f.policy);
		f.refuse(["undo", draft.id, "--yes"], /cannot restore the template/);
		expect(read(f.policy)).toBe(before);
		expect(which(projectFacts(cp), readSpheresFile(f.policy, f.root), f.root).deny).toEqual(["Closed"]);
	} finally { f.close(); }
});

test("Use names changed tool patterns even when both match a literal asterisk", () => {
	const f = fixture();
	try {
		const original = JSON.parse(read(f.policy));
		original.lists = { All: { items: ["tool:*"] }, Stars: { items: ["tool:*\\**"] }, Known: { items: ["tool:write", "tool:w\\*"] } };
		original.spheres[0].deny = ["All"];
		original.spheres[1].deny = ["Stars"];
		const graph = prepareBasedOn(original, stageBasedOn(original, { name: "clients", projects_folder: f.rel("clients") }, "a"));
		json(f.policy, { ...graph, spheres: (graph.spheres as Raw[]).filter(row => row.name !== "a") });
		const { proposal } = f.plan({ op: "relink", name: "clients", template: "b" });
		expect(proposal?.patternChanges).toEqual(expect.arrayContaining([
			{ sphere: "clients", mode: "deny", member: "tool:*", list: "All", added: false },
			{ sphere: "clients", mode: "deny", member: "tool:*\\**", list: "Stars", added: true }]));
		expect(proposal?.policyChanges?.map(change => change.member)).toEqual(["tool:write"]);
	} finally { f.close(); }
});

test("a folder auto-add without a projects folder blocks creation at that root", () => {
	const f = fixture();
	try {
		const folder = f.rel("clients"), alias = f.rel("alias");
		fs.mkdirSync(folder); fs.symlinkSync(folder, alias);
		const data = JSON.parse(read(f.policy));
		data.spheres.push({ name: "client", auto_adds: [{ kind: "folder", value: alias }] });
		json(f.policy, data);
		const before = read(f.policy);
		f.refuse(["plan", "-"], /projects folder for client in Edit spheres/, { op: "new-sphere", name: "other", destination: folder });
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("Keep closes an interrupted rollback and its parent without touching a newer placement", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const edited = JSON.parse(read(f.policy));
		edited.placements = { [f.rel("outside")]: "clients" };
		json(f.policy, edited);
		const bytes = read(f.policy), stopped = f.cli(["recover", draft.id, "put-back", "--yes"]);
		expect(stopped.reply?.refused).toContain("new reference");
		expect(f.ok(["recover", draft.id]).actions).toContain("keep");
		expect(f.cli(["recover", draft.id, "keep", "--yes"], undefined, "rollback-kept").crash).toBe("SIGKILL");
		expect(f.ok(["recover", draft.id]).actions).toEqual(["keep"]);
		expect(f.ok(["recover", stopped.reply!.id])).toMatchObject({ phase: "pending", actions: ["keep"] });
		expect(f.ok(["recover", draft.id, "keep", "--yes"]).phase).toBe("kept");
		expect(f.ok(["recover", stopped.reply!.id]).phase).toBe("kept");
		expect(read(f.policy)).toBe(bytes);
	} finally { f.close(); }
});

test("an outside replacement child cannot acquire its predecessor's access or overrides", () => {
	const f = fixture();
	try {
		const cp = f.rel("clients"), origin = { version: 2, owner: "hand", spheres: [{ ...f.spheres[0], allow: ["Private"] }],
			lists: { Private: { restricted: true, items: ["tool:write"] }, Other: { restricted: true, items: ["tool:edit"] } } };
		const graph = prepareBasedOn(origin, stageBasedOn(origin, { name: "clients", projects_folder: cp }, "a",
			{ allow: ["Private", "Other"] }));
		for (const id of [undefined, "9503cc23-2adf-4451-9513-f02900af8d61", (graph.spheres as Raw[])[0].template_id]) {
			const fresh = { ...graph, spheres: [(graph.spheres as Raw[])[0], { name: "clients", projects_folder: cp, template_id: id }] };
			json(f.policy, fresh);
			const file = readSpheresFile(f.policy, f.root);
			if (!file.present) throw new Error("Missing policy");
			expect(file.links.clients.state).toBe("missing");
			expect(which(projectFacts(cp), file, f.root).allow).toEqual([]);
			const saved = prepareBasedOn(graph, fresh);
			expect((saved.spheres as Raw[])[1]).not.toHaveProperty("allow");
		}
	} finally { f.close(); }
});

test("bundle exclusions survive tilde, absolute, and symlink spellings of the same path", () => {
	const f = fixture();
	try {
		const alias = f.rel("alias");
		fs.symlinkSync(f.aProject, alias);
		const origin = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], projects_folder: "~/ap" }] };
		const graph = prepareBasedOn(origin, stageBasedOn(origin, { name: "clients", projects_folder: f.rel("clients") }, "a",
			{ bundles: [f.a] }, undefined, undefined, f.root), "stored", { home: f.root });
		for (const folder of [f.aProject, alias, "~/ap/."]) {
			const hand = JSON.parse(JSON.stringify(graph));
			hand.spheres[0].projects_folder = folder;
			const next = resolveBasedOn(hand, f.root);
			expect((next.raw.spheres as Raw[])[1].bundles).toEqual([f.a]);
		}
	} finally { f.close(); }
});
