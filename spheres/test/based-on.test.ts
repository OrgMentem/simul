import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { prepareBasedOn, resolveBasedOn, stageBasedOn } from "../src/based-on";
import { checkSpheresText } from "../src/spheres-check";
import { editSpheresFile } from "../src/edit";
import { readSpheresFile, type Raw } from "../src/spheres-file";
import { projectFacts } from "../src/anchors";
import { which } from "../src/which";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";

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

test("The same resolver rejects a cycle in the edit check and at publication", () => {
	const raw: Raw = { version: 2, owner: "tools", spheres: [{ name: "a" }, { name: "b" }, { name: "c" }],
		editors: { simul: { based_on: { a: { sphere: "c" }, b: { sphere: "a" }, c: { sphere: "b" } } } } };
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

test("Undo keeps unrelated sphere edits, link entries, and list membership", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "sample");
		const base = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Block"] }, f.spheres[1]],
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
		other.spheres.push({ name: "extra" });
		other.editors.simul.based_on.extra = { sphere: "a" };
		json(f.policy, other);
		f.undo(broken);
		const relinked = JSON.parse(read(f.policy));
		expect(relinked.editors.simul.based_on).toEqual({ clients: { sphere: "a" }, extra: { sphere: "a" } });
		f.undo(draft);
		const final = JSON.parse(read(f.policy));
		expect(final.spheres.map(row => [row.name, row.modes])).toEqual([["a", undefined], ["b", ["Work"]], ["extra", undefined]]);
		expect(final.editors.simul.based_on).toEqual({ extra: { sphere: "a" } });
		expect(final.lists).toEqual(restored.lists);
	} finally { f.close(); }
});

test("The resolver uses the first duplicate sphere, like the policy readers", () => {
	const raw = { version: 2, spheres: [{ name: "a", bundles: ["/first"] }, { name: "a", bundles: ["/duplicate"] },
		{ name: "child" }], editors: { simul: { based_on: { child: { sphere: "a" } } } } };
	const effective = resolveBasedOn(raw).raw.spheres as Raw[];
	expect(effective[2].bundles).toEqual(["/first"]);
});

test("A replan keeps the reviewed Adjust exception and asks for approval again", () => {
	const f = fixture();
	try {
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] } } });
		const child = { name: "clients", projects_folder: f.rel("clients") };
		const basis = resolveBasedOn(stageBasedOn(JSON.parse(read(f.policy)), child, "a")).bases.get("clients")!;
		const request = { op: "new-sphere", name: "clients", destination: child.projects_folder, template: "a",
			adjusted: { ...basis, allow: [] }, adjustmentBase: basis };
		const draft = f.plan(request);
		// The template gains a skill and loses the allow before Apply, so the CLI makes a new plan.
		skill(path.join(f.aProject, ".agents"), "added-later");
		const changed = JSON.parse(read(f.policy));
		changed.spheres[0].allow = [];
		json(f.policy, changed);
		const stale = f.cli(["apply", draft.id, draft.effect, "--yes"]);
		expect(stale.status).toBe(1);
		expect(stale.reply?.refused).toBe("The draft changed: review it again");
		const replacement = stale.reply!.draft!;
		expect(replacement.effect).not.toBe(draft.effect);
		expect(JSON.parse(read(f.policy)).spheres.some(row => row.name === "clients")).toBe(false);
		f.apply(replacement);
		const saved = JSON.parse(read(f.policy));
		expect(saved.editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Private"] } });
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
		// One Edit spheres save: rename the child and turn the inherited list Off.
		const edited = JSON.parse(before);
		const row = edited.spheres.find((s: Raw) => s.name === "clients");
		row.name = "customers";
		row.allow = (row.allow as string[]).filter(name => name !== "Private");
		edited.editors.simul.based_on.customers = edited.editors.simul.based_on.clients;
		delete edited.editors.simul.based_on.clients;
		const published = prepareBasedOn(JSON.parse(before), edited);
		expect(published.editors.simul.based_on.customers).toMatchObject({ sphere: "a", overrides: { allow: { remove: ["Private"] } } });
		json(f.policy, published);
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(child.projects_folder), file, f.root).allow).toEqual([]);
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
		// A new, unrelated sphere takes the name.
		const reused = JSON.parse(read(f.policy));
		reused.spheres.push({ name: "a", projects_folder: f.rel("other") });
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
			lists: { Global: { items: ["skill:global-note"] } } });
		const cp = f.rel("clients");
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" }));
		skill(f.b, "global-note");
		const gone = JSON.parse(read(f.policy));
		gone.spheres = gone.spheres.filter((s: Raw) => s.name !== "a");
		gone.spheres.push({ name: "dev", projects_folder: f.rel("dev"), bundles: [f.b] });
		json(f.policy, gone);
		const draft = f.plan({ op: "relink", name: "clients", template: "dev" });
		// The plan shows the child's folder, where the policy changes.
		expect(draft.before.projects.map(project => project.path)).toContain(cp);
		// The plan names the item that opens in the child, not only the new folder.
		expect(draft.changes).toContainEqual(expect.objectContaining({ project: cp,
			items: expect.arrayContaining([expect.objectContaining({ name: "global-note", path: path.join(f.b, "skills/global-note/SKILL.md"), after: "on" })]) }));
		f.apply(draft);
		const saved = JSON.parse(read(f.policy));
		expect(saved.editors.simul.based_on.clients).toEqual({ sphere: "dev" });
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(cp), file, f.root).deny).toEqual([]);
	} finally { f.close(); }
});

test("A child's Undo keeps an Allow the parent gained after its edit", () => {
	const f = fixture();
	try {
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private"] }, Other: { restricted: true, items: ["skill:other"] } } });
		const cp = f.rel("clients");
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" }));
		// The child turns its inherited Allow Off; that edit's Undo is written down.
		const before = read(f.policy), edited = JSON.parse(before);
		const child = edited.spheres.find((s: Raw) => s.name === "clients");
		child.allow = [];
		const inverse = prepareBasedOn(JSON.parse(before), edited, "effective") as Raw;
		// Publication derives the exception and records the same inverse.
		const published = inverse;
		json(f.policy, published);
		const withException = JSON.parse(read(f.policy));
		expect(withException.editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Private"] } });
		// The parent gains another Allow from another window.
		withException.spheres[0].allow = ["Private", "Other"];
		json(f.policy, withException);
		// Undo removes the child's exception only; the parent's new Allow stays.
		const undone = JSON.parse(read(f.policy));
		delete undone.editors.simul.based_on.clients.overrides;
		undone.spheres.find((s: Raw) => s.name === "clients").allow = ["Private", "Other"];
		json(f.policy, prepareBasedOn(JSON.parse(read(f.policy)), undone, "effective"));
		const saved = JSON.parse(read(f.policy));
		expect(saved.spheres[0].allow).toEqual(["Private", "Other"]);
		expect(saved.editors.simul.based_on.clients.overrides).toBeUndefined();
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(cp), file, f.root).allow).toEqual(["Private", "Other"]);
	} finally { f.close(); }
});

test("A child's Undo through the real writer keeps a later parent Allow", () => {
	const f = fixture();
	try {
		skill(path.join(f.b, "skills"), "private-note");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], allow: ["Private"] }, f.spheres[1]],
			lists: { Private: { restricted: true, items: ["skill:private-note"] }, Audit: { restricted: true, items: ["skill:private-note"] } } });
		const cp = f.rel("clients");
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: cp, template: "a" }));
		const script = path.resolve(import.meta.dir, "../../tools/spheres-write.sh");
		const resolver = path.resolve(import.meta.dir, "../src/based-on-write.ts");
		const exe = f.rel(".bun/bin/bun");
		fs.mkdirSync(path.dirname(exe), { recursive: true });
		fs.symlinkSync(process.execPath, exe);
		const publish = (draft: Raw, before: string) => {
			const pending = json(f.rel(`draft-${Math.random()}.json`), draft);
			const result = Bun.spawnSync(["/bin/sh", script, f.policy, `${f.policy}.lock`, pending, "present", resolver],
				{ env: f.env, stdin: Buffer.from(before) });
			expect(result.stdout.toString()).toBe("");
			expect(result.exitCode).toBe(0);
			return JSON.parse(read(f.policy));
		};
		// The Edit spheres save: the child turns its inherited Allow Off.
		const before = read(f.policy), edited = JSON.parse(before);
		const row = edited.spheres.find((s: Raw) => s.name === "clients");
		row.allow = [];
		publish(edited, before);
		expect(JSON.parse(read(f.policy)).editors.simul.based_on.clients.overrides).toEqual({ allow: { remove: ["Private"] } });
		// Another window gives the parent a second restricted Allow.
		const hand = JSON.parse(read(f.policy));
		hand.spheres[0].allow = ["Private", "Audit"];
		json(f.policy, hand);
		// Undo the child's edit through the same writer: it must not compare the array.
		const undo = JSON.parse(read(f.policy));
		delete undo.editors.simul.based_on.clients.overrides;
		undo.spheres.find((s: Raw) => s.name === "clients").allow = ["Private", "Audit"];
		const saved = publish(undo, read(f.policy));
		expect(saved.spheres[0].allow).toEqual(["Private", "Audit"]);
		expect(saved.editors.simul.based_on.clients.overrides).toBeUndefined();
		const file = readSpheresFile(f.policy, f.root);
		if (!file.present) throw new Error("Missing policy");
		expect(which(projectFacts(cp), file, f.root).allow).toEqual(["Private", "Audit"]);
	} finally { f.close(); }
});
