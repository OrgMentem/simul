import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { kitPlan } from "../src/kit/scan.ts";
import { parseSpheresFile } from "../src/spheres-file.ts";
import { layout, adopt, checkOriginals, recoveryPoints, adoptionPoints, choices, otherVolume } from "./kit-folder-fixture";

test("linked projects keep the template's own source after adoption and respect its removal", () => {
	const f = layout();
	try {
		const data = JSON.parse(read(f.policy));
		data.spheres[0].projects_folder = "~/ap";
		json(f.policy, data);
		const child = { op: "new-sphere", name: "child", destination: f.rel("child"), template: "a", createFolder: true };
		f.applyPlan(f.plan(child));
		const without = { ...child, name: "without", destination: f.rel("without") };
		const basis = f.plan(without);
		f.applyPlan(f.plan({ ...without, adjustFrom: basis.id, adjusted: { bundles: [f.a] } }));
		f.applyPlan(adopt(f));
		const rule = path.join(f.own, "rules", "late.md");
		write(rule, "New local rule\n");
		const policy = parseSpheresFile(read(f.policy), f.root);
		const roots = (folder: string) => kitPlan(policy, f.root, folder, { read: () => undefined, refuse: () => null }).bundles;
		for (const folder of [f.aProject, child.destination]) {
			const bundles = roots(folder);
			expect(bundles).toEqual([f.own, f.destination, f.a]);
			expect(bundles.filter(root => fs.existsSync(path.join(root, "rules/late.md")))).toEqual([f.own]);
		}
		expect(roots(without.destination)).toEqual([f.a]);
	} finally { f.close(); }
});

test.each(["prepared:0", "effect:0"])("adoption and its inverse refresh a linked row with a stale stored path (%s)", checkpoint => {
	const f = fixture();
	try {
		const next = f.rel("new-a"), own = path.join(next, ".agents"), file = skill(own, "kept");
		f.grant(own);
		const setup = f.plan({ op: "setup-folder" });
		f.ok(["apply", setup.id, setup.effect, "--yes"]);
		const child = f.plan({ op: "new-sphere", name: "child", destination: f.rel("child"), template: "a" });
		f.ok(["apply", child.id, child.effect, "--yes"]);
		const stale = JSON.parse(read(f.policy));
		stale.spheres[0].projects_folder = next;
		json(f.policy, stale);
		const linked = stale.editors.simul.based_on.child;
		const draft = f.plan({ op: "adopt-bundle", path: own });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(JSON.parse(read(f.policy)).spheres.find((row: { name: string }) => row.name === "child").bundles).toEqual(["~/new-a/.agents", f.a]);
		expect(fs.lstatSync(path.dirname(path.dirname(file))).isSymbolicLink()).toBe(true);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, checkpoint).crash).toBe("SIGKILL");
		if (checkpoint === "effect:0") {
			const published = read(f.policy), changed = JSON.parse(published);
			changed.spheres[1].restricted = true;
			json(f.policy, changed);
			f.refuse(["recover", draft.id, "finish", "--yes"], /The policy now loads different items/);
			expect(JSON.parse(read(f.policy))).toEqual(changed);
			write(f.policy, published);
		}
		f.ok(["recover", draft.id, "finish", "--yes"]);
		const restored = JSON.parse(read(f.policy));
		expect(restored.editors.simul.based_on.child).toEqual(linked);
		expect(restored.spheres[0].projects_folder).toBe(next);
		expect(restored.spheres.find((row: { name: string }) => row.name === "child").bundles).toEqual([own, f.a]);
		expect(fs.lstatSync(path.dirname(path.dirname(file))).isDirectory()).toBe(true);
		expect(read(file)).toContain("name: kept");
	} finally { f.close(); }
});

test("Move to Kit moves root modules with their import closure, keeps the rest, and undoes exact bytes", () => {
	const f = layout();
	try {
		write(path.join(f.aProject, "lib", "outside.ts"), "export const far = 2;\n");
		const files = [
			write(path.join(f.own, "helpers", "shared.ts"), "export const number = 1;\n"),
			// A re-export chain, and a folder module omp loads on its own too.
			write(path.join(f.own, "helpers", "index.ts"), "export { number } from './shared.ts';\nexport const label = 'deep';\n"),
			write(path.join(f.own, "provider.ts"), "import { number } from './helpers/shared.ts';\nexport { label } from './helpers/index.ts';\nexport const value = number;\n"),
			// A second module uses the same helper and reads a file by a fixed path.
			write(path.join(f.own, "second.ts"), "import fs from 'node:fs';\nimport path from 'node:path';\nimport { number } from './helpers/shared.ts';\n"
				+ "export const prompt = fs.readFileSync(path.join(import.meta.dir, 'assets', 'prompt.md'), 'utf8') + number;\n"),
			write(path.join(f.own, "assets", "prompt.md"), "Prompt "),
			write(path.join(f.own, "host.ts"), "import { Type } from '@sinclair/typebox';\nimport { Database } from 'bun:sqlite';\nexport const kinds = [typeof Type, typeof Database];\n"),
			write(path.join(f.own, "external.ts"), "import { far } from '../lib/outside.ts';\nexport default () => far;\n"),
			write(path.join(f.own, "uses-external.ts"), "export { default } from './external.ts';\n"),
			write(path.join(f.own, "dynamic.ts"), "const next = (n: string) => import(`./dyn-${n}.ts`);\nexport default next;\n"),
			write(path.join(f.own, "package.ts"), "import { z } from 'zod';\nexport default () => z;\n"),
		];
		const bytes = new Map([...files, f.module, f.file].map(file => [file, read(file)]));
		const draft = adopt(f);
		expect(draft.kitFolder?.stays).toEqual([
			{ path: path.join(f.own, "dynamic.ts"), why: "builds an import path at run time" },
			{ path: path.join(f.own, "external.ts"), why: "imports ../lib/outside.ts from outside the bundle" },
			{ path: path.join(f.own, "package.ts"), why: "imports package zod" },
			{ path: path.join(f.own, "uses-external.ts"), why: "external.ts imports ../lib/outside.ts from outside the bundle" },
		]);
		expect(draft.kitFolder?.moves).toEqual(["assets", "extra.ts", "helpers", "host.ts", "provider.ts", "second.ts", "skills"]);
		f.applyPlan(draft);
		expect(JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a).toEqual({ source: "~/ap/.agents", sphere: "a",
			entries: ["assets", "extra.ts", "helpers", "host.ts", "provider.ts", "second.ts", "skills"],
			keep_source: true, source_modules: ["dynamic.ts", "external.ts", "package.ts", "uses-external.ts"],
			source_imports: { paths: [["../lib/outside.ts", "file"], ["external.ts", "file"]], packages: [["package.ts", "zod"]], unchecked: ["dynamic.ts"] } });
		for (const entry of ["assets", "helpers", "host.ts", "provider.ts", "second.ts"]) {
			expect(fs.lstatSync(path.join(f.own, entry)).isSymbolicLink()).toBe(true);
			expect(fs.realpathSync(path.join(f.own, entry))).toBe(path.join(f.destination, entry));
		}
		for (const entry of ["dynamic.ts", "external.ts", "package.ts", "uses-external.ts"])
			expect(fs.lstatSync(path.join(f.own, entry)).isSymbolicLink()).toBe(false);
		// Bun imports a module by its real path, as omp does: the moved modules
		// find their helpers and their file in the Kit copy.
		const load = Bun.spawnSync([process.execPath, "-e", `const p = await import(${JSON.stringify(path.join(f.own, "provider.ts"))});
			const s = await import(${JSON.stringify(path.join(f.own, "second.ts"))}); console.log(p.value, p.label, s.prompt);`], { stdout: "pipe", stderr: "pipe" });
		expect(load.stderr.toString()).toBe("");
		expect(load.stdout.toString()).toBe("1 deep Prompt 1\n");
		f.undo(draft);
		for (const [file, text] of bytes) {
			expect(read(file)).toBe(text);
			expect(fs.lstatSync(file).isSymbolicLink()).toBe(false);
		}
		for (const entry of ["assets", "helpers"]) expect(fs.lstatSync(path.join(f.own, entry)).isDirectory()).toBe(true);
		expect(fs.existsSync(f.destination)).toBe(false);
	} finally { f.close(); }
});

test("Adoption links only Kit entries, uses the same attachment roots in the next plan, and undoes exact bytes", () => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy), content = read(f.file), module = read(f.module);
		expect(draft.kitFolder?.unchecked).toEqual(["providers"]);
		expect(fs.existsSync(f.destination)).toBe(false);
		f.applyPlan(draft);
		expect(fs.lstatSync(path.join(f.own, "skills")).isSymbolicLink()).toBe(true);
		expect(fs.lstatSync(f.module).isSymbolicLink()).toBe(true);
		expect(fs.realpathSync(f.file)).toBe(path.join(f.destination, "skills/item/SKILL.md"));
		expect(read(f.module)).toBe(module);
		expect(JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a).toEqual({ source: "~/ap/.agents", entries: ["extra.ts", "skills"], sphere: "a" });
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
		expect(read(f.module)).toBe(module);
		expect(fs.lstatSync(f.module).isSymbolicLink()).toBe(false);
		expect(fs.existsSync(f.destination)).toBe(false);
	} finally { f.close(); }
});

// The finish half of this loop runs in kit-folder-adoption-finish.test.ts, so neither file bounds the release gate.
for (const choice of choices.slice(1)) for (const point of adoptionPoints) test(`${choice} recovers adoption at every journal boundary (${point})`, () => {
	const f = layout();
	try {
		const draft = adopt(f);
		expect(recoveryPoints(draft.steps)).toEqual(adoptionPoints);
		{
			const before = read(f.policy), bytes = read(f.file), info = fs.statSync(f.file);
			expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
			if (choice === "finish") {
				f.ok(["recover", draft.id, "finish", "--yes"]);
				expect(fs.realpathSync(f.file)).toBe(path.join(f.destination, "skills/item/SKILL.md"));
				expect(read(f.file)).toBe(bytes);
				f.undo(draft);
			} else if (point === "done") f.undo(draft);
			else f.ok(["recover", draft.id, "put-back", "--yes"]);
			expect(read(f.policy)).toBe(before);
			expect(read(f.file)).toBe(bytes);
			expect(fs.statSync(f.file).ino).toBe(info.ino);
			expect(fs.existsSync(f.destination)).toBe(false);
		}
	} finally { f.close(); }
});

test("A staged edit stops adoption and Put back keeps the editor's save", () => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy);
		const guard = draft.steps.findIndex(step => step.type === "check-staged");
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${guard}`).crash).toBe("SIGKILL");
		fs.renameSync(write(`${f.file}.new`, "saved by editor\n"), f.file);
		f.refuse(["recover", draft.id, "--yes"], /bundle changed/);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe("saved by editor\n");
		expect(fs.existsSync(f.destination)).toBe(false);
	} finally { f.close(); }
});

test("A successful reach scan keeps a changed open inode and Undo restores the edit", () => {
	const f = layout();
	try {
		const draft = adopt(f), fd = fs.openSync(f.file, "a"), original = read(f.file);
		try {
			f.applyPlan(draft);
			fs.writeSync(fd, "saved through an open file\n");
			const cmd = checkOriginals(f, draft);
			expect(cmd.success).toBe(true);
			expect(JSON.parse(cmd.stdout.toString()).notices).toContainEqual(expect.objectContaining({ message: expect.stringContaining("Original changed") }));
			expect(read(f.file)).toBe(original);
			f.undo(draft);
			expect(read(f.file)).toBe(original + "saved through an open file\n");
		} finally { fs.closeSync(fd); }
	} finally { f.close(); }
});

test("disposal keeps a later file saved through an open handle after it removed the first file", () => {
	const f = layout();
	try {
		const later = skill(f.own, "z-last"), before = read(later), fd = fs.openSync(later, "a");
		try {
			const draft = adopt(f);
			f.applyPlan(draft);
			const hold = draft.steps.findIndex(s => s.type === "hold-original" && s.paths[0] === path.join(f.own, "skills"));
			expect(checkOriginals(f, draft, `entry-disposed:${hold}`).signalCode).toBe("SIGKILL");
			fs.writeSync(fd, "saved during disposal\n");
			const finish = checkOriginals(f, draft);
			expect(finish.success).toBe(true);
			const [kept] = JSON.parse(finish.stdout.toString()).notices;
			expect(read(kept.path)).toBe(before + "saved during disposal\n");
			f.undo(draft);
			expect(read(later)).toBe(before);
			expect(read(kept.path)).toBe(before + "saved during disposal\n");
		} finally { fs.closeSync(fd); }
	} finally { f.close(); }
});

test.each(["Finish Undo", "retry Undo"])("%s from the adoption receipt cleans the discarded copies and reports an editor's save", action => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy), original = read(f.file);
		const lastCopy = draft.steps.findLastIndex(step => step.type === "stage-tree");
		let copy: string;
		if (action === "Finish Undo") {
			expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `receipt:${lastCopy}`).crash).toBe("SIGKILL");
			copy = draft.steps.find(step => step.type === "stage-tree" && step.paths[0] === path.join(f.own, "skills"))!.paths[1];
		} else {
			f.applyPlan(draft);
			copy = path.join(f.destination, "skills");
		}
		const fd = fs.openSync(path.join(copy, "item/SKILL.md"), "a");
		try {
			const rollback = action === "Finish Undo" ? ["recover", draft.id, "put-back", "--yes"] : ["undo", draft.id, "--yes"];
			expect(f.cli(rollback, undefined, "done").crash).toBe("SIGKILL");
			fs.writeSync(fd, "later save\n");
		} finally { fs.closeSync(fd); }
		const parent = f.ok(["recover", draft.id]);
		if (action === "Finish Undo") expect(parent.actions).toContain("finish Undo");
		const undo = JSON.parse(read(f.rel("state/simul/kit-journal", `${parent.undo}.json`)));
		const discarded = (name: string) => path.join(undo.plan.steps.find((s: { type: string; path: string }) =>
			s.type === "drop-copy" && path.basename(s.path) === name).stage, "discard");
		const result = f.ok(action === "Finish Undo" ? ["recover", draft.id, "finish", "--yes"] : ["undo", draft.id, "--yes"]);
		expect(result.kept).toEqual([discarded("skills")]);
		expect(read(path.join(discarded("skills"), "item/SKILL.md"))).toBe(original + "later save\n");
		expect(fs.existsSync(discarded("extra.ts"))).toBe(false);
		expect(f.ok(["recover", draft.id]).phase).toBe("undone");
		expect(f.ok(["recover", parent.undo!, "finish", "--yes"]).kept).toEqual(result.kept);
		expect(read(f.file)).toBe(original);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("Recovering Undo keeps an edit saved through an open handle to a discarded copy", () => {
	const f = layout();
	try {
		const draft = adopt(f), original = read(f.file);
		f.applyPlan(draft);
		const fd = fs.openSync(f.file, "a");
		try {
			expect(f.cli(["undo", draft.id, "--yes"], undefined, "done").crash).toBe("SIGKILL");
			fs.writeSync(fd, "saved in the discarded copy\n");
			const parent = JSON.parse(read(f.rel("state/simul/kit-journal", `${draft.id}.json`)));
			expect(f.ok(["recover", parent.undo]).actions).toEqual(["finish"]);
			const undone = f.ok(["recover", parent.undo, "finish", "--yes"]);
			expect(undone.kept?.map(dir => read(path.join(dir, "item/SKILL.md")))).toEqual([original + "saved in the discarded copy\n"]);
			expect(read(f.file)).toBe(original);
		} finally { fs.closeSync(fd); }
	} finally { f.close(); }
});

test("Undo finishes and keeps the whole discarded tree when an editor adds a link", () => {
	const f = layout();
	try {
		const draft = adopt(f), original = read(f.file), policy = read(f.policy);
		f.applyPlan(draft);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "done").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		const journal = JSON.parse(read(f.rel("state/simul/kit-journal", `${undo}.json`)));
		const step = journal.plan.steps.find((s: { type: string; path: string }) => s.type === "drop-copy" && path.basename(s.path) === "skills");
		const discard = path.join(step.stage, "discard"), outside = f.rel("work/kept"), link = path.join(discard, "new-link");
		write(outside, "outside bytes");
		expect(Bun.spawnSync(["ln", "-s", outside, "new-link"], { cwd: discard }).success).toBe(true);
		for (let i = 0; i < 2; i++) {
			const recovered = f.ok(["recover", undo, "finish", "--yes"]);
			expect(recovered.kept).toEqual([discard]);
			expect(f.ok(["recover", draft.id]).phase).toBe("undone");
			expect(fs.readlinkSync(link)).toBe(outside);
			expect(read(path.join(discard, "item/SKILL.md"))).toBe(original);
		}
		expect(read(f.file)).toBe(original);
		expect(read(outside)).toBe("outside bytes");
		expect(read(f.policy)).toBe(policy);
		f.applyPlan(f.plan({ op: "new-bundle", name: "next", spheres: ["a"] }));
	} finally { f.close(); }
});

test("Undo does not discard a replacement folder with the same bytes", () => {
	const f = layout();
	try {
		const draft = adopt(f), bytes = read(f.file);
		f.applyPlan(draft);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "done").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		const journal = JSON.parse(read(f.rel("state/simul/kit-journal", `${undo}.json`)));
		const step = journal.plan.steps.find((s: { type: string; path: string }) => s.type === "drop-copy" && path.basename(s.path) === "skills");
		const discard = path.join(step.stage, "discard"), replacement = f.rel("replacement"), old = f.rel("original");
		fs.cpSync(discard, replacement, { recursive: true });
		// Schedule the editor's two ordinary renames while Undo examines the discard.
		const schedule = write(f.rel("editor.ts"), `import fs from "node:fs"; import { mock } from "bun:test";
			const stat = fs.lstatSync, root = ${JSON.stringify(discard)}; let reads = 0;
			mock.module("node:fs", () => ({ ...fs, lstatSync(file, options) {
				const info = stat(file, options);
				if (file === root && ++reads === 2) { fs.renameSync(root, ${JSON.stringify(old)}); fs.renameSync(${JSON.stringify(replacement)}, root); }
				return info;
			} }));`);
		const result = Bun.spawnSync([process.execPath, "--preload", schedule, path.join(import.meta.dir, "../../bin/simul"),
			"kit", "recover", undo, "finish", "--yes", "--json"], { env: f.env });
		expect(result.exitCode, result.stderr.toString()).toBe(0);
		expect(JSON.parse(result.stdout.toString()).kept).toEqual([discard]);
		expect(read(path.join(discard, "item/SKILL.md"))).toBe(bytes);
		expect(read(path.join(old, "item/SKILL.md"))).toBe(bytes);
		expect(f.ok(["recover", draft.id]).phase).toBe("undone");
	} finally { f.close(); }
});

test("Undo checks a discarded file after deleting its sibling", () => {
	const f = layout();
	try {
		const last = skill(f.own, "z-last"), original = read(last), draft = adopt(f);
		f.applyPlan(draft);
		const fd = fs.openSync(last, "a");
		try {
			const stop = f.cli(["undo", draft.id, "--yes"], undefined, "discarded:skills/item/SKILL.md");
			expect(stop.crash).toBe("SIGKILL");
			fs.writeSync(fd, "saved after sibling removal\n");
			const undo = f.ok(["recover", draft.id]).undo!;
			const result = f.ok(["recover", undo, "finish", "--yes"]);
			expect(result.kept?.map(read)).toEqual([original + "saved after sibling removal\n"]);
			expect(read(last)).toBe(original);
		} finally { fs.closeSync(fd); }
	} finally { f.close(); }
});

test("A refused adoption leaves the source and policy as they were", () => {
	const f = layout();
	try {
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const before = read(f.policy), content = read(f.file);
		const link = path.join(path.dirname(f.file), "linked.md");
		fs.symlinkSync(f.b, link);
		const reply = f.refuse(["plan", "-"], /is a link to .*Kit changes only plain files and folders/, { op: "adopt-bundle", path: f.own });
		expect(reply).toMatchObject({ target: f.b, actions: ["Open source"] });
		expect(fs.existsSync(f.destination)).toBe(false);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
	} finally { f.close(); }
});

test("An own bundle can use a free Kit name without taking the existing bundle or losing its sphere", () => {
	const f = layout();
	try {
		const other = skill(f.a, "existing"), bytes = read(other), original = read(f.file);
		f.grant(f.a);
		f.applyPlan(f.plan({ op: "setup-folder" }));
		f.applyPlan(f.plan({ op: "adopt-bundle", path: f.a }));
		const before = read(f.policy), existing = fs.realpathSync(other);
		expect(existing).toBe(path.join(f.destination, "skills/existing/SKILL.md"));
		const request = { op: "adopt-bundle", path: f.own };
		expect(f.refuse(["plan", "-"], /already in use/, request)).toMatchObject({ field: "name" });
		f.refuse(["plan", "-"], /sphere.*changed/, { ...request, ownSphere: "old", name: "alternate" });
		const draft = f.plan({ ...request, ownSphere: "a", name: "alternate" });
		const dest = f.rel("config/simul/kit/bundles/alternate");
		expect(draft.kitFolder?.path).toBe(dest);
		expect(read(f.policy)).toBe(before);
		f.applyPlan(draft);
		const records = JSON.parse(read(f.policy)).editors.simul.adopted_bundles;
		expect(records.a).toEqual(JSON.parse(before).editors.simul.adopted_bundles.a);
		expect(records.alternate).toMatchObject({ sphere: "a", source: "~/ap/.agents" });
		expect(fs.realpathSync(f.file)).toBe(path.join(dest, "skills/item/SKILL.md"));
		expect(fs.realpathSync(f.rel("config/simul/kit/bundles/.attach/alternate/.agents"))).toBe(dest);
		expect(kitPlan(parseSpheresFile(read(f.policy), f.root), f.root, f.aProject, { read: () => undefined, refuse: () => null }).bundles)
			.toEqual([f.own, dest, f.destination]);
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
		expect(fs.existsSync(dest)).toBe(false);
		expect(fs.realpathSync(f.file)).toBe(f.file);
		expect(read(f.file)).toBe(original);
		expect(fs.realpathSync(other)).toBe(existing);
		expect(read(existing)).toBe(bytes);
	} finally { f.close(); }
});

test("An occupied basename attachment blocks adoption without touching the store or source", () => {
	const f = layout();
	try {
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const policy = read(f.policy), bytes = read(f.file);
		const occupied = write(f.rel("config/simul/kit/bundles/.attach/a/.agents/keep"), "Do not replace this.");
		f.refuse(["plan", "-"], /attachment path is occupied/, { op: "adopt-bundle", path: f.own });
		expect(read(occupied)).toBe("Do not replace this.");
		expect(read(f.file)).toBe(bytes);
		expect(read(f.policy)).toBe(policy);
		expect(fs.existsSync(f.destination)).toBe(false);
	} finally { f.close(); }
});

test("Move to Kit goes through with earlier changes open, and their Undo waits for its own", () => {
	const f = layout();
	try {
		const edit = f.plan({ op: "edit", path: f.file, fields: { description: "Edited" } });
		f.applyPlan(edit);
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const request = { op: "adopt-bundle", path: f.own };
		f.grant(f.b);
		const b = skill(f.b, "second");
		f.applyPlan(f.plan({ op: "edit", path: b, fields: { description: "Other edit" } }));
		const adopt = f.plan(request);
		f.applyPlan(adopt);
		const moved = read(f.file);
		f.refuse(["undo", edit.id, "--yes"], /Changed again by adopt-bundle/);
		expect(read(f.file)).toBe(moved);
		f.ok(["undo", adopt.id, "--yes"]);
		f.ok(["undo", edit.id, "--yes"]);
		expect(read(f.file)).not.toContain("Edited");
	} finally { f.close(); }
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Give refuses chezmoi's custom destination outside home", () => {
	const f = layout(), outside = fs.mkdtempSync(path.join(path.dirname(f.root), "external-kit-"));
	try {
		const bundle = path.join(outside, "notes"), item = skill(bundle, "managed");
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].bundles.push(bundle);
		json(f.policy, raw);
		f.grant(bundle);
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const policy = read(f.policy), bytes = read(item);
		write(f.rel("custom/notes/skills/managed/SKILL.md"), bytes);
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom"))}\ndestDir = ${JSON.stringify(outside)}\n`);
		f.refuse(["plan", "-"], /chezmoi owns.*notes/, { op: "adopt-bundle", path: bundle });
		expect(read(f.policy)).toBe(policy);
		expect(read(item)).toBe(bytes);
		expect(fs.lstatSync(path.join(bundle, "skills")).isDirectory()).toBe(true);
	} finally { f.close(); fs.rmSync(outside, { recursive: true, force: true }); }
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Move to Kit stops when chezmoi owns an item", () => {
	const f = layout();
	try {
		f.applyPlan(f.plan({ op: "setup-folder" }));
		write(f.rel("data/chezmoi/ap/dot_agents/skills/item/SKILL.md"), read(f.file));
		const before = read(f.policy);
		f.refuse(["plan", "-"], /chezmoi/, { op: "adopt-bundle", path: f.own });
		expect(read(f.policy)).toBe(before);
		expect(fs.lstatSync(path.dirname(path.dirname(f.file))).isSymbolicLink()).toBe(false);
		expect(fs.existsSync(f.destination)).toBe(false);
	} finally { f.close(); }
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Finish rechecks a newly configured chezmoi source before giving a bundle", () => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy), bytes = read(f.file);
		const checked = draft.steps.findIndex(step => step.type === "check-staged");
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `receipt:${checked}`).crash).toBe("SIGKILL");
		write(f.rel("custom-source/ap/dot_agents/skills/item/SKILL.md"), "Owner's copy\n");
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom-source"))}\n`);
		f.refuse(["recover", draft.id, "finish", "--yes"], /chezmoi owns/);
		expect(fs.existsSync(f.destination)).toBe(false);
		expect(read(f.file)).toBe(bytes);
		expect(read(f.policy)).toBe(before);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
	} finally { f.close(); }
});

test.each(["finish", "put-back"])("%s recovers a written policy patch scratch", choice => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy), original = read(f.file);
		const index = draft.steps.findIndex(step => step.type === "patch" && step.paths[0] === f.policy);
		expect(index).toBeGreaterThan(-1);
		const scratch = path.join(path.dirname(f.policy), `.kit-write-${draft.id}-${index}`);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `scratch-written:${index}`).crash).toBe("SIGKILL");
		expect(read(f.policy)).toBe(before);
		expect(JSON.parse(read(scratch)).editors.simul.adopted_bundles.a.source).toBe("~/ap/.agents");
		f.ok(["recover", draft.id, choice, "--yes"]);
		if (choice === "finish") f.undo(draft);
		expect(fs.existsSync(scratch)).toBe(false);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(original);
	} finally { f.close(); }
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Undo adoption stops before changing newly managed files or policy", () => {
	const f = layout();
	try {
		const draft = adopt(f);
		f.applyPlan(draft);
		const after = read(f.policy), bytes = read(f.file), linked = fs.realpathSync(f.file);
		write(f.rel("custom/ap/dot_agents/skills/item/SKILL.md"), "Owner's copy\n");
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom"))}\n`);
		f.refuse(["undo", draft.id, "--yes"], /chezmoi owns/);
		expect(fs.realpathSync(f.file)).toBe(linked);
		expect(read(f.file)).toBe(bytes);
		expect(read(f.policy)).toBe(after);
	} finally { f.close(); }
});

test("Undo restores exact bytes after a successful check clears the originals", () => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy), content = read(f.file);
		f.applyPlan(draft);
		const proc = checkOriginals(f, draft);
		expect(proc.success).toBe(true);
		expect(JSON.parse(proc.stdout.toString()).notices).toEqual([]);
		for (const step of draft.steps.filter(s => s.type === "hold-original")) expect(fs.existsSync(step.paths[1])).toBe(false);
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
		expect(fs.existsSync(f.destination)).toBe(false);
		expect(fs.existsSync(f.rel("config/simul/kit/bundles/.attach/a"))).toBe(false);
	} finally { f.close(); }
});

test("Undo uses the verified copy after an interrupted disposal removes only part of an original", () => {
	const f = layout();
	try {
		const second = skill(f.own, "second");
		const draft = adopt(f), before = read(f.policy), firstBytes = read(f.file), secondBytes = read(second);
		f.applyPlan(draft);
		const skills = path.join(f.own, "skills");
		const hold = draft.steps.findIndex(step => step.type === "hold-original" && step.paths[0] === skills);
		expect(hold).toBeGreaterThan(-1);
		const remnant = `${draft.steps[hold].paths[1]}-dispose`;
		const stopped = checkOriginals(f, draft, `dispose:${hold}`);
		expect(stopped.signalCode).toBe("SIGKILL");
		// Model death midway through rm: one file is gone but the tree's inode is unchanged.
		fs.unlinkSync(path.join(remnant, path.relative(skills, f.file)));
		expect(f.undo(draft).kept).toContain(remnant);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(firstBytes);
		expect(read(second)).toBe(secondBytes);
		expect(read(path.join(remnant, path.relative(skills, second)))).toBe(secondBytes);
	} finally { f.close(); }
});

const volumeStats = otherVolume ? fs.statfsSync(otherVolume) : undefined;
const volumeBytes = volumeStats ? volumeStats.bavail * volumeStats.bsize : Infinity;
test.skipIf(volumeBytes > 128 * 1024 * 1024)("Move to Kit refuses a copy that cannot fit before it writes", () => {
	const f = layout(), parent = fs.realpathSync(fs.mkdtempSync(path.join(otherVolume, "kit-folder-space-")));
	try {
		f.grant(parent);
		const target = path.join(parent, "kit");
		f.applyPlan(f.plan({ op: "setup-folder", destination: target }));
		const before = read(f.policy), bytes = read(f.file);
		const large = write(path.join(f.own, "skills/item/large.bin"), "");
		fs.truncateSync(large, volumeBytes + 1024 * 1024);
		f.refuse(["plan", "-"], /Not enough space/, { op: "adopt-bundle", path: f.own });
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(bytes);
		expect(fs.statSync(large).size).toBe(volumeBytes + 1024 * 1024);
		expect(fs.readdirSync(path.join(target, "bundles"))).toEqual([".attach"]);
	} finally { fs.rmSync(parent, { recursive: true, force: true }); f.close(); }
});

test("adoption Undo follows the own bundle source after Edit spheres renames its sphere", () => {
	const f = layout();
	try {
		const raw = JSON.parse(read(f.policy));
		raw.spheres[1].also_use = ["a"];
		raw.placements = { [f.aProject]: "a" };
		// Skills refused for a source, with a leftover row under the name that the sphere gets.
		((raw.editors ??= {}).simul ??= {}).source_skill_denies = { source: { renamed: ["stale"], a: ["review"], other: ["kept"] }, unmoved: { a: ["review"] } };
		json(f.policy, raw);
		const draft = adopt(f), original = read(f.file), before = JSON.parse(read(f.policy));
		f.applyPlan(draft);
		const rename = (doc: typeof raw) => {
			doc.spheres[0].name = "renamed";
			doc.spheres[1].also_use = ["renamed"];
			doc.placements[f.aProject] = "renamed";
			// An older Simul's rename left the rows of `unmoved` under the old name: Undo takes them as they are.
			doc.editors.simul.source_skill_denies = { source: { renamed: ["review"], other: ["kept"] }, unmoved: { a: ["review"] } };
			if (doc.editors.simul.adopted_bundles) doc.editors.simul.adopted_bundles.a.sphere = "renamed";
			return doc;
		};
		json(f.policy, rename(JSON.parse(read(f.policy))));
		f.undo(draft);
		expect(JSON.parse(read(f.policy))).toEqual(rename(before));
		expect(fs.realpathSync(f.file)).toBe(f.file);
		expect(read(f.file)).toBe(original);
	} finally { f.close(); }
});

test("Use in project in Other loads retained rules before the Kit copy and loads the skill once", () => {
	const f = layout();
	try {
		const project = f.rel("other"), rules = f.rel("shared/rules");
		fs.mkdirSync(project);
		write(path.join(rules, "linked.md"), "Linked\n");
		fs.symlinkSync(rules, path.join(f.own, "rules"));
		f.applyPlan(adopt(f));
		f.applyPlan(f.plan({ op: "attach-bundle", destination: f.destination, inProjects: [project] }));
		const data = JSON.parse(read(f.policy));
		const start = () => kitPlan(parseSpheresFile(JSON.stringify(data), f.root), f.root, project, {
			read: id => id === "extensions" || id === "skills.customDirectories" ? { kind: "array", value: [] } : undefined,
			refuse: () => null, projectBundleAllowed: () => true,
		});
		const plan = start();
		const loadPath = f.rel("config/simul/kit/bundles/.attach/a/.agents");
		expect(plan.spheres).toEqual([]);
		expect(plan.sources.bundles).toEqual([{ project, path: f.own }, { project, path: f.destination, loadPath }]);
		expect(plan.writes.find(w => w.id === "extensions")?.value).toEqual([f.own, loadPath]);
		const skills = path.join(f.destination, "skills");
		expect((plan.writes.find(w => w.id === "skills.customDirectories")?.value as string[]).filter(p => p === skills)).toEqual([skills]);
		data.projects["~/other"].bundles.push(f.own);
		expect(start().sources.bundles).toEqual(plan.sources.bundles);
	} finally { f.close(); }
});

test("Move to Kit leaves a linked entry where it is, and names where a bundle of links lives", () => {
	const f = layout();
	try {
		const elsewhere = f.rel("dotfiles/bundle");
		write(path.join(elsewhere, "rules", "linked.md"), "Linked\n");
		write(path.join(elsewhere, "mcp.json"), "{}\n");
		fs.symlinkSync(path.join(elsewhere, "rules"), path.join(f.own, "rules"));
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const scan = () => {
			const code = `import { scanKit } from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/scan.ts"))};
				console.log(JSON.stringify(scanKit({ chezmoi: false }).bundles.find(b => b.path === ${JSON.stringify(f.own)})));`;
			const run = Bun.spawnSync([process.execPath, "-e", code], { env: f.env, stdout: "pipe", stderr: "pipe" });
			return JSON.parse(run.stdout.toString() || "null") as { adoptable?: boolean; adoptBlock?: unknown } | null;
		};
		expect(scan()).toMatchObject({ adoptable: true });
		expect(scan()?.adoptBlock).toBeUndefined();
		const draft = f.plan({ op: "adopt-bundle", path: f.own });
		expect(draft.kitFolder?.stays).toContainEqual({ path: path.join(f.own, "rules"), why: `link to ${path.join(elsewhere, "rules")}` });
		expect(draft.kitFolder?.moves).toEqual(["extra.ts", "skills"]);
		// Only links left: the picker says so, and the plan names their folder.
		fs.rmSync(path.join(f.own, "skills"), { recursive: true });
		fs.rmSync(f.module);
		fs.symlinkSync(path.join(elsewhere, "mcp.json"), path.join(f.own, "mcp.json"));
		expect(scan()?.adoptBlock).toEqual({ why: "links", target: elsewhere });
		const reply = f.refuse(["plan", "-"], /are links into .*Edit them there/, { op: "adopt-bundle", path: f.own });
		expect(reply).toMatchObject({ target: elsewhere, actions: ["Open source"] });
		fs.rmSync(path.join(f.own, "rules"));
		fs.rmSync(path.join(f.own, "mcp.json"));
		expect(scan()?.adoptBlock).toEqual({ why: "empty" });
		// A plain skills/ folder whose every skill is a link: links, too.
		for (const name of ["one", "two"]) write(path.join(elsewhere, "skills", name, "SKILL.md"), "Skill\n");
		fs.mkdirSync(path.join(f.own, "skills"));
		for (const name of ["one", "two"]) fs.symlinkSync(path.join(elsewhere, "skills", name), path.join(f.own, "skills", name));
		expect(scan()?.adoptBlock).toEqual({ why: "links", target: path.join(elsewhere, "skills") });
		// Finder's .DS_Store beside them is not an item.
		write(path.join(f.own, "skills", ".DS_Store"), "x");
		expect(scan()?.adoptBlock).toEqual({ why: "links", target: path.join(elsewhere, "skills") });
		// One plain skill among them: offered.
		write(path.join(f.own, "skills", "own", "SKILL.md"), "Own\n");
		expect(scan()?.adoptBlock).toBeUndefined();
	} finally { f.close(); }
});

test.each([false, true])("Move to Kit keeps a marker deny (marker is a link: %s)", linked => {
	const f = layout();
	try {
		const held = path.join(f.own, "rules", "gate.md");
		write(held, "---\nalwaysApply: true\n---\nGate\n");
		const marker = linked ? "current-gate" : ".agents/rules/gate.md";
		if (linked) fs.symlinkSync(".agents/rules/gate.md", path.join(f.aProject, marker));
		const denied = skill(f.env.PI_CODING_AGENT_DIR, "marker-denies");
		const raw = JSON.parse(read(f.policy));
		raw.spheres.push({ name: "gated", auto_adds: [{ kind: "marker", value: marker }], deny: ["Gate"] });
		raw.lists.Gate = { items: ["skill:marker-denies"] };
		json(f.policy, raw);
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const draft = f.plan({ op: "adopt-bundle", path: f.own });
		expect(draft.kitFolder?.stays).toContainEqual({ path: path.join(f.own, "rules"), why: `marker gated: ${marker} points into it` });
		const project = draft.after.projects.find(row => row.path === f.aProject);
		expect(project?.cells.find(cell => cell.path === denied)).toMatchObject({ open: false, reason: "deny", list: "Gate" });
		f.apply(draft);
		// The marker's path stays a real file inside the project, not a link to the Kit copy.
		expect(fs.lstatSync(held).isSymbolicLink()).toBe(false);
		expect(fs.realpathSync(held)).toBe(held);
		expect(fs.lstatSync(path.join(f.own, "skills")).isSymbolicLink()).toBe(true);
		expect(JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a.entries).toEqual(["extra.ts", "skills"]);
	} finally { f.close(); }
});

test.each([
	["a Kit bundle file", /The Kit bundle changed since Move to Kit/, (f: ReturnType<typeof layout>) => fs.appendFileSync(path.join(f.destination, "skills/item/SKILL.md"), "Edited after the move\n")],
	["a bundle link", /The bundle link changed/, (f: ReturnType<typeof layout>) => { fs.unlinkSync(f.module); fs.symlinkSync("elsewhere.ts", f.module); }],
	["the attachment link", /The bundle link changed/, (f: ReturnType<typeof layout>) => { const link = f.rel("config/simul/kit/bundles/.attach/a/.agents"); fs.unlinkSync(link); fs.symlinkSync("elsewhere", link); }],
])("Undo of Move to Kit moves nothing after %s changed", (_what, refusal, change) => {
	const f = layout();
	try {
		const draft = adopt(f);
		f.applyPlan(draft);
		change(f);
		const policy = read(f.policy);
		f.refuse(["undo", draft.id, "--yes"], refusal);
		expect(read(f.policy)).toBe(policy);
		expect(fs.existsSync(path.join(f.destination, "skills/item/SKILL.md"))).toBe(true);
	} finally { f.close(); }
});

test.each(["changed projects folder", "linked own folder"])("an adoption keeps the spheres file valid for Kit: %s", state => {
	const f = layout(), linked = state === "linked own folder";
	try {
		let source = f.own;
		if (linked) {
			source = f.rel("dot/agents");
			fs.mkdirSync(path.dirname(source));
			fs.renameSync(f.own, source);
			fs.symlinkSync(source, f.own);
			f.grant(source);
			const raw = JSON.parse(read(f.policy));
			raw.spheres[1].bundles.push(source);
			json(f.policy, raw);
		}
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const first = f.plan({ op: "adopt-bundle", path: source });
		f.applyPlan(first);
		if (!linked) {
			const raw = JSON.parse(read(f.policy));
			raw.spheres[0].projects_folder = f.rel("moved");
			fs.mkdirSync(f.rel("moved"));
			json(f.policy, raw);
		}
		skill(f.b, "other");
		f.grant(f.b);
		const second = f.plan({ op: "adopt-bundle", path: f.b });
		f.applyPlan(second);
		f.undo(second);
		expect(Object.keys(JSON.parse(read(f.policy)).editors.simul.adopted_bundles)).toEqual(["a"]);
	} finally { f.close(); }
});
