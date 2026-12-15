import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write, type Reply } from "./kit-engine-fixture";
import { kitPlan, scanKit } from "../src/kit/scan.ts";
import { previewFiles } from "../src/kit/preview-files.ts";
import { bundleModules } from "../src/bundle";
import { parseSpheresFile } from "../src/spheres-file.ts";

function layout() {
	const f = fixture();
	const own = path.join(f.aProject, ".agents"), file = skill(own, "item");
	const module = write(path.join(own, "extra.ts"), "export default () => {};\n");
	f.grant(own);
	return { ...f, own, file, module, destination: f.rel("config/simul/kit/bundles/a"), applyPlan: (draft: Reply) => f.ok(["apply", draft.id, draft.effect, "--yes"]) };
}

function adopt(f: ReturnType<typeof layout>) {
	f.applyPlan(f.plan({ op: "setup-folder" }));
	return f.plan({ op: "adopt-bundle", path: f.own });
}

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

function checkOriginals(f: { env: NodeJS.ProcessEnv; policy: string; destination: string }, draft: Reply, crash?: string) {
	const cli = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
	const call = `import {checkRetained} from ${JSON.stringify(cli)};
		const [profile, policy, bundle, id] = JSON.parse(process.argv[1]);
		console.log(JSON.stringify(checkRetained(profile, { policy, bundles: new Set([bundle]), adoptions: new Set([id]) })));`;
	return Bun.spawnSync([process.execPath, "-e", call, "--", JSON.stringify([f.env.PI_CODING_AGENT_DIR, JSON.parse(read(f.policy)), f.destination, draft.id])],
		{ env: { ...f.env, SIMUL_KIT_TEST_CRASH: crash } });
}

test("second-host init follows a provider link and distinguishes a broken link from a missing file", () => {
	const first = layout(), second = fixture();
	try {
		json(first.policy, { version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "~/ap" }] });
		const contents = "export default () => {};\n", link = "../lib/relay.ts";
		function provider(source: string) {
			const lib = path.resolve(source, "../lib"), target = write(path.join(lib, "provider.ts"), contents);
			fs.mkdirSync(source, { recursive: true });
			fs.symlinkSync("provider.ts", path.join(lib, "relay.ts"));
			const index = path.join(source, "index.ts");
			fs.symlinkSync(link, index);
			return { target, index };
		}
		provider(first.own);
		first.applyPlan(adopt(first));
		const clone = second.rel("clone"), source = path.join(second.aProject, ".agents");
		fs.cpSync(first.rel("config/simul/kit"), clone, { recursive: true, verbatimSymlinks: true });
		fs.copyFileSync(first.policy, path.join(clone, "spheres.json"));
		fs.unlinkSync(second.policy);
		const { target, index } = provider(source);
		const plan = () => second.ok(["plan", "-"], { op: "init-existing", destination: clone });
		expect(bundleModules(source)).toEqual([index]);
		const working = plan();
		expect(working).toMatchObject({ kitFolder: { missing: [] } });
		expect(working.warnings.filter(text => text.startsWith("This host needs"))).toEqual([]);
		fs.unlinkSync(target);
		expect(bundleModules(source)).toEqual([]);
		const broken = plan();
		expect(broken).toMatchObject({ kitFolder: { missing: [target] } });
		expect(broken.warnings).toContain(`Broken provider link: ${index} → ${link}`);
		const relay = path.resolve(source, link);
		fs.unlinkSync(relay); fs.symlinkSync("../.agents/index.ts", relay);
		expect(plan().warnings).toContain(`Provider link loops: ${index}`);
		fs.unlinkSync(relay); fs.symlinkSync("provider.ts", relay);
		fs.mkdirSync(target);
		expect(plan().warnings).toContain(`Not a provider file: ${index}`);
		fs.rmdirSync(target);
		write(target, contents);
		fs.unlinkSync(index);
		const absent = plan();
		expect(absent).toMatchObject({ kitFolder: { missing: [index] } });
		expect(absent.warnings.some(text => text.startsWith("Broken provider link:"))).toBe(false);
		fs.symlinkSync(link, index);
		const draft = plan();
		second.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(bundleModules(source)).toEqual([index]);
		expect(read(index)).toBe(contents);
		expect(read(path.join(source, "skills/item/SKILL.md"))).toBe(read(first.file));
	} finally { first.close(); second.close(); }
});

test("second-host init checks retained files and folders, including the links it plans to create", () => {
	const first = layout(), second = fixture();
	try {
		json(first.policy, { version: 2, owner: "tools", spheres: [{ name: "a", projects_folder: "~/ap" }] });
		const source = `import * as fs from "node:fs";
			export default () => [fs.readFileSync(new URL("../lib/config.json", import.meta.url), "utf8"),
				fs.readdirSync(new URL("../lib/presets", import.meta.url)), fs.existsSync(new URL("../lib/optional", import.meta.url)),
				fs.readFileSync(new URL("./skills/item/SKILL.md", import.meta.url), "utf8").length];`;
		write(path.join(first.own, "index.ts"), source);
		write(path.join(first.aProject, "lib/config.json"), "{}");
		write(path.join(first.aProject, "lib/presets/fast"), "1");
		first.applyPlan(adopt(first));
		const clone = second.rel("clone"), policy = path.join(clone, "spheres.json"), own = path.join(second.aProject, ".agents");
		fs.cpSync(first.rel("config/simul/kit"), clone, { recursive: true, verbatimSymlinks: true });
		fs.copyFileSync(first.policy, policy);
		fs.unlinkSync(second.policy);
		const index = write(path.join(own, "index.ts"), source);
		const config = path.join(second.aProject, "lib/config.json"), presets = path.join(second.aProject, "lib/presets");
		const optional = path.join(second.aProject, "lib/optional"), item = path.join(own, "skills/item/SKILL.md");
		const projected = path.join(clone, "bundles/a/skills/item/SKILL.md");
		fs.mkdirSync(config, { recursive: true });
		write(presets, "not a folder");
		fs.mkdirSync(optional);
		fs.unlinkSync(projected); fs.mkdirSync(projected);
		const plan = () => second.plan({ op: "init-existing", destination: clone });
		const wrong = plan();
		expect(wrong.warnings).toContain(`This host needs a file at ${config}`);
		expect(wrong.warnings).toContain(`This host needs a folder at ${presets}`);
		expect(wrong.warnings).toContain(`This host needs a file at ${item}`);
		expect(wrong.kitFolder.missing.toSorted()).toEqual([config, presets, item].sort());
		expect(wrong.warnings).toContain(`Unchecked provider path: ${optional}`);
		fs.rmdirSync(config); fs.unlinkSync(presets); fs.rmdirSync(projected);
		fs.symlinkSync(write(second.rel("data/config"), "{}"), config);
		const fast = write(second.rel("data/presets/fast"), "1");
		fs.symlinkSync(path.dirname(fast), presets);
		fs.unlinkSync(config); fs.symlinkSync("config.json", config);
		expect(plan().warnings).toContain(`Unchecked provider path: ${config}`);
		fs.unlinkSync(config); fs.symlinkSync(second.rel("data/config"), config);
		write(projected, read(first.file));
		const raw = JSON.parse(read(policy)), saved = structuredClone(raw);
		// Receipts from before Kit recorded types cannot prove the type on another host.
		raw.editors.simul.adopted_bundles.a.source_imports.paths = ["../lib/config.json", "../lib/presets"];
		json(policy, raw);
		const legacy = plan();
		for (const file of [config, presets]) expect(legacy.warnings).toContain(`Unchecked provider path: ${file}`);
		json(policy, saved);
		const ready = plan();
		expect(ready.kitFolder.missing).toEqual([]);
		expect(ready.warnings.filter(w => w.startsWith("Unchecked provider path:"))).toEqual([`Unchecked provider path: ${optional}`]);
		second.ok(["apply", ready.id, ready.effect, "--yes"]);
		// Load the provider from the new fixture after init creates its links.
		const run = Bun.spawnSync([process.execPath, "-e", `console.log(JSON.stringify((await import(process.argv[1])).default()))`, index], { env: second.env });
		expect(run.stderr.toString()).toBe("");
		expect(JSON.parse(run.stdout.toString())).toEqual(["{}", ["fast"], true, read(first.file).length]);
	} finally { first.close(); second.close(); }
});

test("Set up keeps Shelf dates and Undo reaches a Shelf entry from before the move", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "shelf-date"), text = read(file);
		const remove = f.plan({ op: "remove", path: file });
		f.ok(["apply", remove.id, remove.effect, "--yes"]);
		const old = path.join(f.shelf, "skills/shelf-date/SKILL.md");
		fs.utimesSync(old, 1746831234, 1756831200);
		const before = fs.statSync(old);
		const init = f.plan({ op: "setup-folder" });
		f.ok(["apply", init.id, init.effect, "--yes"]);
		const moved = f.rel("config/simul/kit/shelf/skills/shelf-date/SKILL.md");
		expect(fs.statSync(moved).mtimeMs).toBe(before.mtimeMs);
		expect(fs.statSync(moved).ino).toBe(before.ino);
		expect(fs.existsSync(old)).toBe(false);
		f.undo(remove);
		expect(read(file)).toBe(text);
		expect(fs.existsSync(moved)).toBe(false);
	} finally { f.close(); }
});

test("Kit journals do not depend on the hostname, and a journal for another host blocks nothing", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const dir = f.rel("state/simul/kit-journal"), id = read(path.join(dir, ".host-id")).trim();
		expect(id).not.toBe(os.hostname());
		const file = skill(f.a, "hosted"), text = read(file);
		const remove = f.plan({ op: "remove", path: file });
		f.ok(["apply", remove.id, remove.effect, "--yes"]);
		const init = f.plan({ op: "setup-folder" });
		f.ok(["apply", init.id, init.effect, "--yes"]);
		const receipt = JSON.parse(read(path.join(dir, `${remove.id}.json`)));
		expect(receipt.host).toBe(id);
		const other = randomUUID(), foreign = path.join(dir, `${other}.json`);
		json(foreign, { ...receipt, host: "another-host", plan: { ...receipt.plan, id: other } });
		fs.chmodSync(foreign, 0o600);
		// The declared Kit folder and the Shelf Undo both read every journal.
		f.undo(remove);
		expect(read(file)).toBe(text);
		expect(f.cli(["undo", other, "--yes"]).reply?.refused).toMatch(/not for this host/);
	} finally { f.close(); }
});

test("Before setup, Kit shows the Shelf the writer uses", () => {
	const f = fixture();
	try {
		const shelf = f.rel("config/simul/kit/shelf");
		fs.mkdirSync(shelf, { recursive: true });
		f.grant(f.a);
		const original = skill(f.a, "to-shelf"), bytes = read(original), stored = path.join(shelf, path.relative(f.a, original));
		const remove = f.plan({ op: "remove", path: original });
		f.ok(["apply", remove.id, remove.effect, "--yes"]);
		const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", "scan", "--json"], { env: f.env });
		if (!run.success) throw new Error(run.stderr.toString());
		expect(JSON.parse(run.stdout.toString()).items).toContainEqual(expect.objectContaining({ path: stored, bundle: shelf }));
		f.undo(remove);
		expect(read(original)).toBe(bytes);
	} finally { f.close(); }
});

test("Give to Simul moves root modules with their import closure, keeps the rest, and undoes exact bytes", () => {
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
		expect(draft.warnings.filter(warning => warning.startsWith("Keep provider at"))).toEqual([
			`Keep provider at ${path.join(f.own, "dynamic.ts")}: builds an import path at run time`,
			`Keep provider at ${path.join(f.own, "external.ts")}: imports ../lib/outside.ts from outside the bundle`,
			`Keep provider at ${path.join(f.own, "package.ts")}: imports package zod`,
			`Keep provider at ${path.join(f.own, "uses-external.ts")}: external.ts imports ../lib/outside.ts from outside the bundle`,
		]);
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
		expect(draft.warnings).toContain("Executable providers are not checked");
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

function recoveryPoints(steps: Reply["steps"]) {
	return ["pending", ...steps.flatMap(({ type, target }, i) => ["intent", "effect", "receipt",
		...(["stage-tree", "publish-bundle", "patch", "mkdir", "file"].includes(type) ? ["prepared"] : []),
		...(["stage-tree", "patch"].includes(type) || type === "hold-original" && target ? ["staged"] : [])].map(point => `${point}:${i}`)), "done"];
}

// Each boundary and choice is its own test: one test over every boundary started
// five CLI processes per point (44 points) and ran past 59 s in a busy release gate.
// The test checks that the plan still has exactly these boundaries, so a new step
// fails here instead of going untested.
const adoptionPoints = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1", "staged:1",
	"intent:2", "effect:2", "receipt:2", "prepared:2", "staged:2", "intent:3", "effect:3", "receipt:3", "intent:4", "effect:4", "receipt:4", "prepared:4",
	"intent:5", "effect:5", "receipt:5", "prepared:5", "intent:6", "effect:6", "receipt:6", "intent:7", "effect:7", "receipt:7", "staged:7",
	"intent:8", "effect:8", "receipt:8", "staged:8", "intent:9", "effect:9", "receipt:9", "prepared:9", "staged:9", "done"];
const cloneInitPoints = ["pending", "intent:0", "effect:0", "receipt:0", "intent:1", "effect:1", "receipt:1", "done"];
const shelfSetupPoints = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1",
	"intent:2", "effect:2", "receipt:2", "prepared:2", "intent:3", "effect:3", "receipt:3", "intent:4", "effect:4", "receipt:4", "prepared:4", "staged:4", "done"];
const firstInitPoints = ["pending", "intent:0", "effect:0", "receipt:0", "prepared:0", "intent:1", "effect:1", "receipt:1", "prepared:1",
	"intent:2", "effect:2", "receipt:2", "intent:3", "effect:3", "receipt:3", "done"];
const choices = ["finish", "put-back"] as const;

for (const choice of choices) for (const point of adoptionPoints) test(`${choice} recovers adoption at every journal boundary (${point})`, () => {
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

for (const choice of choices) for (const point of cloneInitPoints) test(`${choice} recovers clone init at every journal boundary (${point})`, () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), old = f.rel("config/simul/kit"), source = path.join(f.aProject, ".agents");
		const copy = skill(path.join(clone, "bundles/a"), "cloned"), bytes = read(copy);
		const request = { op: "init-existing", destination: clone };
		fs.mkdirSync(source);
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, editors: { simul: { kit_folder: old,
			adopted_bundles: { a: { sphere: "a", source, entries: ["skills"] } } } } });
		const before = read(f.policy), draft = f.plan(request), link = path.join(source, "skills");
		expect(recoveryPoints(draft.steps)).toEqual(cloneInitPoints);
		{
			expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
			if (choice === "finish") {
				f.ok(["recover", draft.id, "finish", "--yes"]);
				expect(fs.realpathSync(link)).toBe(path.join(clone, "bundles/a/skills"));
				expect(fs.realpathSync(old)).toBe(clone);
				f.undo(draft);
			} else if (point === "done") f.undo(draft);
			else f.ok(["recover", draft.id, "put-back", "--yes"]);
			expect(fs.readdirSync(source)).toEqual([]);
			expect(fs.existsSync(old)).toBe(false);
			expect(read(copy)).toBe(bytes);
			expect(read(f.policy)).toBe(before);
			expect(fs.existsSync(f.rel("state/simul/kit-consent.json"))).toBe(false);
		}
	} finally { f.close(); }
});

test("an interrupted Undo of a Kit folder link must finish before Put back", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), old = f.rel("config/simul/kit");
		skill(path.join(clone, "bundles/a"), "cloned");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, editors: { simul: { kit_folder: old } } });
		const draft = f.plan({ op: "init-existing", destination: clone });
		expect(f.ok(["apply", draft.id, draft.effect, "--yes"]).phase).toBe("done");
		expect(fs.realpathSync(old)).toBe(clone);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "pending").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!, steps = f.ok(["recover", undo]).steps;
		const i = steps.findIndex(s => s.type === "link" && s.paths.includes(old));
		expect(i).toBeGreaterThanOrEqual(0);
		expect(f.cli(["recover", undo, "finish", "--yes"], undefined, `effect:${i}`).crash).toBe("SIGKILL");
		expect(f.ok(["recover", undo]).actions).not.toContain("put-back");
		f.refuse(["recover", undo, "put-back", "--yes"], /unconfirmed effect/);
		expect(f.ok(["recover", undo, "finish", "--yes"]).phase).toBe("done");
		expect(fs.existsSync(old)).toBe(false);
		expect(fs.existsSync(path.join(clone, "bundles/a/skills/cloned/SKILL.md"))).toBe(true);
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
		fs.symlinkSync(f.b, path.join(f.own, "rules"));
		f.refuse(["plan", "-"], /Not a plain item/, { op: "adopt-bundle", path: f.own });
		expect(fs.existsSync(f.destination)).toBe(false);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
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

test("Another host links the clone without granting consent or writing its policy", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), source = path.join(f.aProject, ".agents"), moved = skill(path.join(clone, "bundles", "a"), "cloned");
		fs.mkdirSync(path.join(clone, "shelf"));
		fs.mkdirSync(source);
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, editors: { simul: { kit_folder: "~/config/simul/kit",
			adopted_bundles: { a: { source: "~/ap/.agents", sphere: "a", entries: ["skills", "rules"] } } } } });
		const before = read(f.policy);
		const result = f.ok(["init", "--existing", clone]);
		expect(result.warnings).toContain(`This host needs ${path.join(clone, "bundles/a/rules")}`);
		expect(fs.realpathSync(path.join(source, "skills/cloned/SKILL.md"))).toBe(moved);
		expect(fs.existsSync(f.rel("state/simul/kit-consent.json"))).toBe(false);
		expect(read(f.policy)).toBe(before);
		f.refuse(["plan", "-"], /No local consent/, { op: "edit", path: moved, fields: { description: "Edited" } });
		f.undo(result);
		expect(fs.existsSync(path.join(source, "skills"))).toBe(false);
		expect(read(moved)).toContain("cloned");
	} finally { f.close(); }
});

test("Linking a clone keeps the local Shelf visible and does not redirect its older Undo", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const original = skill(f.a, "local"), bytes = read(original);
		const remove = f.plan({ op: "remove", path: original });
		f.ok(["apply", remove.id, remove.effect, "--yes"]);
		const clone = f.rel("clone"), remote = skill(path.join(clone, "shelf"), "local", "Clone copy.");
		const legacy = path.join(f.shelf, "skills/local/SKILL.md");
		fs.mkdirSync(path.join(clone, "bundles"));
		json(f.policy, { ...JSON.parse(read(f.policy)), editors: { simul: { kit_folder: "~/config/simul/kit" } } });
		const before = read(f.policy), remoteBytes = read(remote);
		f.ok(["init", "--existing", clone]);
		const scan = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", "scan", "--json"], { env: f.env });
		expect(scan.success).toBe(true);
		const shown = JSON.parse(scan.stdout.toString());
		expect(shown.bundles.filter(bundle => bundle.kind === "shelf")).toEqual([
			expect.objectContaining({ path: path.join(clone, "shelf") }),
			expect.objectContaining({ path: f.shelf, localShelf: true }),
		]);
		expect(shown.items.map(item => item.path)).toEqual(expect.arrayContaining([legacy, remote]));
		const next = skill(f.a, "picked"), copy = path.join(f.shelf, "skills/picked/SKILL.md");
		const cloned = path.join(clone, "shelf"), cloneFile = path.join(cloned, "skills/picked/SKILL.md");
		const selected = f.plan({ op: "remove", path: next, destination: f.shelf });
		expect(selected.destination).toBe(f.shelf);
		f.apply(selected);
		expect(fs.existsSync(copy)).toBe(true);
		expect(fs.existsSync(cloneFile)).toBe(false);
		f.refuse(["plan", "-"], /No local consent/, { op: "remove", path: copy, destination: cloned });
		f.refuse(["plan", "-"], /Shelf/, { op: "remove", path: copy, destination: f.a });
		f.grant(clone);
		const transfer = f.plan({ op: "remove", path: copy, destination: cloned });
		f.apply(transfer);
		expect(fs.existsSync(copy)).toBe(false);
		expect(fs.existsSync(cloneFile)).toBe(true);
		f.undo(transfer);
		f.undo(selected);
		expect(read(next)).toContain("picked");
		f.undo(remove);
		expect(read(original)).toBe(bytes);
		expect(fs.existsSync(legacy)).toBe(false);
		expect(read(remote)).toBe(remoteBytes);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test.each([false, true])("Setup grants only the folder it used (pre-existing folder: %s)", preexisting => {
	const f = fixture();
	try {
		const kit = f.rel("config/simul/kit"), other = f.rel("original-kit");
		if (preexisting) fs.mkdirSync(kit, { recursive: true });
		const setup = f.plan({ op: "setup-folder" });
		f.ok(["apply", setup.id, setup.effect, "--yes"]);
		const file = skill(path.join(kit, "bundles/new"), "scan-owner");
		const scanOwner = () => {
			const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", "scan", "--json"], { env: f.env });
			if (!run.success) throw new Error(run.stderr.toString());
			return JSON.parse(run.stdout.toString()).items.find(item => item.path === file)?.owner;
		};
		expect(scanOwner()).toMatchObject({ kind: "kit", writable: true });
		fs.renameSync(kit, other);
		fs.cpSync(other, kit, { recursive: true, verbatimSymlinks: true });
		expect(scanOwner()).toMatchObject({ kind: "unmanaged", writable: false });
		const request = { op: "edit", path: file, fields: { description: "After consent" } };
		f.refuse(["plan", "-"], /No local consent/, request);
		f.grant(kit);
		expect(scanOwner()).toMatchObject({ kind: "consented", writable: true });
		const edit = f.plan(request);
		f.ok(["apply", edit.id, edit.effect, "--yes"]);
		expect(read(file)).toContain("After consent");
	} finally { f.close(); }
});

test("Kit and the shell writer require host consent for the linked clone policy", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), policy = path.join(clone, "spheres.json"), source = path.join(f.aProject, ".agents");
		const item = skill(path.join(clone, "bundles", "a"), "cloned");
		fs.mkdirSync(path.join(clone, "shelf"));
		fs.mkdirSync(source);
		fs.unlinkSync(f.policy);
		const raw = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], projects_folder: "~/ap" }],
			editors: { simul: { kit_folder: "~/config/simul/kit", adopted_bundles: { a: { source: "~/ap/.agents", sphere: "a", entries: ["skills"] } } } } };
		json(policy, raw);
		f.ok(["init", "--existing", clone]);
		const original = read(policy);
		const request = { op: "new-list", path: item, list: "Denied", spheres: ["a"] };
		const refusal = f.cli(["plan", "-"], request);
		expect(refusal.reply?.consentTarget).toBe(clone);
		fs.mkdirSync(f.rel(".bun/bin"), { recursive: true });
		fs.symlinkSync(process.execPath, f.rel(".bun/bin/bun"));
		const shell = path.join(import.meta.dir, "../tools/spheres-write.sh");
		const edit = () => Bun.spawnSync(["/bin/sh", shell, f.policy, "-", json(f.rel("candidate.json"), { ...raw, note: "updated" }), "present"],
			{ env: f.env, stdin: Buffer.from(read(policy)), stderr: "pipe" });
		const blocked = edit();
		expect(blocked.exitCode).toBe(1);
		expect(blocked.stdout.toString()).toContain("No local consent");
		expect(read(policy)).toBe(original);
		f.grant(clone);
		expect(edit().exitCode).toBe(0);
		const plan = f.plan(request);
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(JSON.parse(read(policy)).lists.Denied.items).toEqual(["skill:cloned"]);
	} finally { f.close(); }
});

test.each(["first setup", "clone init"])("%s Undo waits for the writer's physical policy lock", origin => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		const clone = f.rel("clone");
		let applied: Reply;
		if (origin === "clone init") {
			fs.mkdirSync(path.join(clone, "shelf"), { recursive: true });
			fs.mkdirSync(path.join(clone, "bundles"));
			json(path.join(clone, "spheres.json"), { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: clone } } });
			applied = f.ok(["init", "--existing", clone]);
		} else {
			applied = f.plan({ op: "setup-folder" });
			f.ok(["apply", applied.id, applied.effect, "--yes"]);
		}
		const physical = fs.realpathSync(f.policy), bytes = read(physical), lock = `${physical}.lock`;
		const owner = Bun.spawnSync(["/bin/sh", path.join(import.meta.dir, "../tools/spheres-write.sh"), "--lock", lock, String(process.pid), "100"], { env: f.env });
		expect(owner.success).toBe(true);
		f.refuse(["undo", applied.id, "--yes"], /lock|busy/);
		expect(fs.realpathSync(f.policy)).toBe(physical);
		expect(read(physical)).toBe(bytes);
		fs.rmSync(lock, { recursive: true });
		f.undo(applied);
		expect(fs.existsSync(f.policy)).toBe(false);
		if (origin === "clone init") expect(read(physical)).toBe(bytes);
	} finally { f.close(); }
});

test("The Bun writer and the shell writer decide clone consent from the resolved path", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), policy = path.join(clone, "spheres.json"), source = path.join(f.aProject, ".agents");
		skill(path.join(clone, "bundles", "a"), "cloned");
		fs.mkdirSync(path.join(clone, "shelf"));
		fs.mkdirSync(source);
		fs.unlinkSync(f.policy);
		const raw = { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], projects_folder: "~/ap" }],
			editors: { simul: { kit_folder: clone, adopted_bundles: { a: { source: "~/ap/.agents", sphere: "a", entries: ["skills"] } } } } };
		json(policy, raw);
		// Write through a link to the clone's folder, then a link to the file itself.
		const folder = f.rel("config/simul/kit"), leaf = f.rel("config/simul/alias.json");
		fs.mkdirSync(f.rel("config/simul"), { recursive: true });
		fs.symlinkSync(clone, folder);
		fs.symlinkSync(policy, leaf);
		const write = path.join(import.meta.dir, "../src/write.ts");
		const attempt = (file: string) => Bun.spawnSync([process.execPath, "-e",
			`import {updateSpheresFile} from ${JSON.stringify(write)}; try { updateSpheresFile(${JSON.stringify(file)}, raw => ({...raw, note: "written"})); console.log("wrote"); } catch (e) { console.log(String(e.message)); }`],
			{ env: f.env, stdout: "pipe", stderr: "pipe" });
		for (const file of [path.join(folder, "spheres.json"), leaf]) {
			const out = attempt(file).stdout.toString();
			expect(out).toContain("No local consent");
			expect(read(policy)).toBe(JSON.stringify(raw, null, 2) + "\n");
		}
		f.grant(clone);
		expect(attempt(leaf).stdout.toString()).toContain("wrote");
		expect(JSON.parse(read(policy)).note).toBe("written");
	} finally { f.close(); }
});

test("An open Undo entry prevents Give to Simul until Done", () => {
	const f = layout();
	try {
		const edit = f.plan({ op: "edit", path: f.file, fields: { description: "Edited" } });
		f.applyPlan(edit);
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const request = { op: "adopt-bundle", path: f.own };
		f.grant(f.b);
		const b = skill(f.b, "second");
		f.applyPlan(f.plan({ op: "edit", path: b, fields: { description: "Other edit" } }));
		const refused = f.cli(["plan", "-"], request);
		expect(refused.reply).toMatchObject({ openUndo: { id: edit.id, op: "edit" }, actions: ["Review journal"] });
		f.ok(["done", edit.id, "--yes"]);
		f.refuse(["undo", edit.id, "--yes"], /not ready for Undo/);
		expect(f.plan(request).steps.some(step => step.type === "hold-original")).toBe(true);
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

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Give to Simul stops when chezmoi owns an item", () => {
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

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Finish checks ownership of links still to create on a second host", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), own = path.join(f.aProject, ".agents");
		const stored = skill(path.join(clone, "bundles/a"), "cloned");
		fs.mkdirSync(path.join(clone, "shelf"));
		fs.mkdirSync(own);
		const cfg = f.rel("config/simul/kit");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, editors: { simul: { kit_folder: cfg,
			adopted_bundles: { a: { source: own, sphere: "a", entries: ["skills"] } } } } });
		const draft = f.plan({ op: "init-existing", destination: clone });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		write(f.rel("custom/ap/dot_agents/skills/cloned/SKILL.md"), "Owner's copy\n");
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom"))}\n`);
		f.refuse(["recover", draft.id, "finish", "--yes"], /chezmoi owns/);
		expect(fs.existsSync(path.join(own, "skills"))).toBe(false);
		expect(read(stored)).toContain("cloned");
		f.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(fs.existsSync(cfg)).toBe(false);
	} finally { f.close(); }
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Finish setup leaves a newly managed Shelf in place", () => {
	const f = fixture();
	try {
		const file = skill(f.shelf, "owned"), bytes = read(file), before = read(f.policy);
		const draft = f.plan({ op: "setup-folder" });
		const move = draft.steps.findIndex(step => step.type === "move" && step.paths[0] === f.shelf);
		expect(move).toBeGreaterThan(-1);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${move}`).crash).toBe("SIGKILL");
		write(f.rel("custom/config/simul/shelf/skills/owned/SKILL.md"), "Owner's copy\n");
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom"))}\n`);
		f.refuse(["recover", draft.id, "finish", "--yes"], /chezmoi owns/);
		expect(read(file)).toBe(bytes);
		expect(read(f.policy)).toBe(before);
		expect(fs.existsSync(f.rel("config/simul/kit/shelf"))).toBe(false);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
	} finally { f.close(); }
});

test.if(process.platform === "darwin" && Boolean(Bun.which("chezmoi")))("Finish checks the owner of the first spheres file", () => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		const draft = f.plan({ op: "setup-folder" });
		const policy = draft.steps.findIndex(step => step.type === "file" && step.paths[0] === f.policy);
		expect(policy).toBeGreaterThan(-1);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${policy}`).crash).toBe("SIGKILL");
		const owned = write(f.rel("custom/config/simul/spheres.json"), "Owner's copy\n");
		write(f.rel("config/chezmoi/chezmoi.toml"), `sourceDir = ${JSON.stringify(f.rel("custom"))}\n`);
		f.refuse(["recover", draft.id, "finish", "--yes"], /chezmoi owns.*spheres\.json/);
		expect(fs.existsSync(f.policy)).toBe(false);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(read(owned)).toBe("Owner's copy\n");
		expect(fs.existsSync(f.rel("config/simul/kit"))).toBe(false);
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

const otherVolume = process.env.SIMUL_KIT_TEST_OTHER_VOLUME ?? (process.platform === "linux" && fs.existsSync("/dev/shm") ? "/dev/shm" : "");

for (const crossDisk of [false, true]) for (const choice of choices) for (const point of shelfSetupPoints) {
	test.skipIf(crossDisk && !otherVolume)(
		`${choice} recovers Shelf setup ${crossDisk ? "on another disk" : "on the same disk"} at every journal boundary (${point})`, () => {
			const f = fixture(), parent = crossDisk ? fs.realpathSync(fs.mkdtempSync(path.join(otherVolume, "kit-setup-oracle-"))) : f.rel("config/simul");
			try {
				const file = skill(f.shelf, "before-setup"), bytes = read(file), before = read(f.policy);
				fs.chmodSync(file, 0o640);
				fs.utimesSync(file, 1746831234, 1756831200);
				const original = fs.statSync(file);
				if (crossDisk) f.grant(parent);
				const dest = path.join(parent, "kit"), request = { op: "setup-folder", destination: dest };
				const draft = f.plan(request), relocated = path.join(dest, "shelf", path.relative(f.shelf, file));
				expect(recoveryPoints(draft.steps)).toEqual(shelfSetupPoints);
				{
					expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
					if (choice === "finish") {
						f.ok(["recover", draft.id, "finish", "--yes"]);
						expect(read(relocated)).toBe(bytes);
						expect(fs.statSync(relocated)).toMatchObject({ mode: original.mode, mtimeMs: original.mtimeMs });
						expect(JSON.parse(read(f.policy)).editors.simul.kit_folder).toBe(crossDisk ? dest : "~/config/simul/kit");
						f.undo(draft);
					} else if (point === "done") f.undo(draft);
					else f.ok(["recover", draft.id, "put-back", "--yes"]);
					expect(read(file)).toBe(bytes);
					expect(fs.statSync(file)).toMatchObject({ ino: original.ino, mode: original.mode, mtimeMs: original.mtimeMs });
					expect(fs.existsSync(dest)).toBe(false);
					expect(read(f.policy)).toBe(before);
				}
			} finally { if (crossDisk) fs.rmSync(parent, { recursive: true, force: true }); f.close(); }
		});
}
test.skipIf(!otherVolume)("A Shelf moved to another disk keeps dates and supports older Undo entries", () => {
	const f = fixture();
	const parent = fs.realpathSync(fs.mkdtempSync(path.join(otherVolume, "kit-folder-shelf-")));
	try {
		f.grant(f.a);
		f.grant(parent);
		const file = skill(f.a, "kept"), bytes = read(file);
		const remove = f.plan({ op: "remove", path: file });
		f.ok(["apply", remove.id, remove.effect, "--yes"]);
		const old = path.join(f.shelf, "skills/kept/SKILL.md");
		fs.utimesSync(old, 1700000000, 1700000001);
		const destination = path.join(parent, "kit");
		const setup = f.plan({ op: "setup-folder", destination });
		f.ok(["apply", setup.id, setup.effect, "--yes"]);
		const next = path.join(destination, "shelf/skills/kept/SKILL.md");
		expect(fs.statSync(next).mtimeMs).toBe(1700000001000);
		expect(fs.statSync(next).dev).not.toBe(fs.statSync(f.root).dev);
		f.undo(remove);
		expect(read(file)).toBe(bytes);
		expect(fs.existsSync(next)).toBe(false);
	} finally { fs.rmSync(parent, { recursive: true, force: true }); f.close(); }
});

test.skipIf(!otherVolume)("A cross-disk Shelf save before policy publication stops setup and keeps the edit", () => {
	const f = fixture(), parent = fs.realpathSync(fs.mkdtempSync(path.join(otherVolume, "kit-folder-stage-")));
	try {
		const file = skill(f.shelf, "kept"), before = read(f.policy);
		f.grant(parent);
		const fd = fs.openSync(file, "a"), bytes = read(file);
		try {
			const target = path.join(parent, "kit");
			const draft = f.plan({ op: "setup-folder", destination: target });
			const hold = draft.steps.findIndex(step => step.type === "hold-original");
			expect(hold).toBeGreaterThan(0);
			expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `receipt:${hold}`).crash).toBe("SIGKILL");
			fs.writeSync(fd, "saved during setup\n");
			const stopped = f.cli(["recover", draft.id, "finish", "--yes"]);
			expect(stopped.reply?.actions).toContain("Stage again");
			expect(read(f.policy)).toBe(before);
			f.ok(["recover", draft.id, "put-back", "--yes"]);
			expect(read(file)).toBe(bytes + "saved during setup\n");
			expect(fs.existsSync(target)).toBe(false);
		} finally { fs.closeSync(fd); }
	} finally { fs.rmSync(parent, { recursive: true, force: true }); f.close(); }
});
const volumeStats = otherVolume ? fs.statfsSync(otherVolume) : undefined;
const volumeBytes = volumeStats ? volumeStats.bavail * volumeStats.bsize : Infinity;
test.skipIf(volumeBytes > 128 * 1024 * 1024)("Give to Simul refuses a copy that cannot fit before it writes", () => {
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

test.each([false, true])("A preview reads the mirror through an attachment (linked clone: %s)", linked => {
	const f = fixture();
	try {
		const bundle = f.rel("path-bundle"), rule = write(path.join(bundle, "rules", "drop.md"), "---\nalwaysApply: true\n---\nDrop\n");
		const policy = JSON.parse(read(f.policy));
		policy.spheres[1].bundles.push(bundle);
		json(f.policy, policy);
		f.grant(bundle);
		const start = f.plan({ op: "setup-folder" });
		f.ok(["apply", start.id, start.effect, "--yes"]);
		// A name that differs from the folder's: omp loads the Kit copy through
		// bundles/.attach/renamed-bundle/path-bundle, while the sphere keeps the
		// old source path. The preview must follow that attachment, not the link.
		const adopt = f.plan({ op: "adopt-bundle", path: bundle, name: "renamed-bundle" });
		f.ok(["apply", adopt.id, adopt.effect, "--yes"]);
		const kit = f.rel("config/simul/kit"), attachment = path.join(kit, "bundles", ".attach", "renamed-bundle", "path-bundle");
		if (linked) {
			const clone = f.rel("clone");
			fs.cpSync(kit, clone, { recursive: true, verbatimSymlinks: true });
			fs.rmSync(kit, { recursive: true });
			fs.unlinkSync(path.join(bundle, "rules"));
			f.ok(["init", "--existing", clone]);
			f.grant(clone);
		}
		const plan = path.join(import.meta.dir, "../src/kit/engine/plan.ts");
		const probe = `
			import { buildPlan } from ${JSON.stringify(plan)};
			import { scanKit, projectKit } from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/scan.ts"))};
			import { previewFiles } from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/preview-files.ts"))};
			import { localState } from ${JSON.stringify(path.join(import.meta.dir, "../src/kit/owners/index.ts"))};
			import { ompProfile } from ${JSON.stringify(path.join(import.meta.dir, "../src/move/common.ts"))};
			import fs from "node:fs";
			const scan = scanKit();
			const request = ${JSON.stringify({ op: "remove", path: rule })};
			const plan = buildPlan(localState(ompProfile()), request, scan, scanKit, projectKit);
			const mirror = previewFiles(scan, { scan, access: plan.access, steps: plan.steps });
			if (!mirror || typeof mirror === "string") { console.log(JSON.stringify({ error: mirror ?? "no mirror" })); process.exit(0); }
			const alias = mirror.aliases.find(([original]) => original === ${JSON.stringify(attachment)});
			console.log(JSON.stringify({ alias: Boolean(alias), inMirror: alias ? fs.existsSync(alias[1] + "/rules/drop.md") : null }));
			fs.rmSync(mirror.root, { recursive: true, force: true });`;
		const run = Bun.spawnSync([process.execPath, "-e", probe], { env: f.env, stdout: "pipe", stderr: "pipe" });
		expect(run.stderr.toString()).toBe("");
		expect(JSON.parse(run.stdout.toString())).toEqual({ alias: true, inMirror: false });
		expect(read(rule)).toContain("Drop");
	} finally { f.close(); }
});

test("adoption Undo follows the own bundle source after Edit spheres renames its sphere", () => {
	const f = layout();
	try {
		const raw = JSON.parse(read(f.policy));
		raw.spheres[1].also_use = ["a"];
		raw.placements = { [f.aProject]: "a" };
		json(f.policy, raw);
		const draft = adopt(f), original = read(f.file), before = JSON.parse(read(f.policy));
		f.applyPlan(draft);
		const rename = (doc: typeof raw) => {
			doc.spheres[0].name = "renamed";
			doc.spheres[1].also_use = ["renamed"];
			doc.placements[f.aProject] = "renamed";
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

test("A second host links an own bundle after its sphere's old name is reused", () => {
	const f = layout();
	try {
		f.applyPlan(adopt(f));
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].name = "renamed";
		raw.spheres.push({ name: "a", projects_folder: "~/reuse" });
		json(f.policy, raw);
		const kit = f.rel("config/simul/kit"), clone = f.rel("clone");
		fs.cpSync(kit, clone, { recursive: true, verbatimSymlinks: true });
		fs.rmSync(kit, { recursive: true });
		for (const entry of ["extra.ts", "skills"]) fs.unlinkSync(path.join(f.own, entry));
		f.ok(["init", "--existing", clone]);
		expect(fs.realpathSync(f.file)).toBe(path.join(clone, "bundles/a/skills/item/SKILL.md"));
		expect(fs.existsSync(f.rel("reuse/.agents"))).toBe(false);
	} finally { f.close(); }
});

test.each([false, true])("Give to Simul keeps a marker deny (marker is a link: %s)", linked => {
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
		expect(draft.warnings).toContain(`Keep ${path.join(f.own, "rules")} for marker gated: ${marker}`);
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

test("A path bundle retains its marker rule in reach and names it on a second host", () => {
	const f = fixture();
	try {
		const source = path.join(f.aProject, "shared"), rules = path.join(source, "rules");
		const marker = write(path.join(rules, "gate.md"), "---\nalwaysApply: true\n---\nGate\n");
		skill(source, "shared");
		f.grant(source);
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].bundles = [source];
		raw.spheres.push({ name: "gated", auto_adds: [{ kind: "marker", value: "shared/rules/gate.md" }] });
		json(f.policy, raw);
		const setup = f.plan({ op: "setup-folder" });
		f.ok(["apply", setup.id, setup.effect, "--yes"]);
		const draft = f.plan({ op: "adopt-bundle", path: source });
		expect(draft.after.projects.find(row => row.path === f.aProject)?.cells).toContainEqual(expect.objectContaining({ path: marker, open: true }));
		f.apply(draft);
		const after = JSON.parse(read(f.policy));
		expect(after.editors.simul.adopted_bundles.shared).toEqual({
			source: "~/ap/shared", entries: ["skills"], keep_source: true, source_entries: ["rules"],
		});
		const store = f.rel("config/simul/kit"), clone = f.rel("clone");
		fs.cpSync(store, clone, { recursive: true, verbatimSymlinks: true });
		fs.rmSync(store, { recursive: true });
		fs.rmSync(path.join(source, "skills"));
		fs.rmSync(rules, { recursive: true });
		const link = f.ok(["init", "--existing", clone]);
		expect(link.warnings).toContain(`This host needs ${rules}`);
		expect(link.warnings.some(warning => warning.includes("provider files"))).toBe(false);
	} finally { f.close(); }
});

test("A retained provider stays in Kit at its original path, and the next host is told the layout", () => {
	const f = layout();
	try {
		write(path.join(f.aProject, "lib", "config.ts"), "export const number = 1;\n");
		const provider = path.join(f.own, "provider.ts");
		write(provider, "import { number } from '../lib/config.ts';\nexport default () => number;\n");
		const draft = adopt(f);
		expect(draft.warnings).toContain(`Keep provider at ${provider}: imports ../lib/config.ts from outside the bundle`);
		f.applyPlan(draft);
		const record = JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a;
		expect(record).toEqual({ source: "~/ap/.agents", entries: ["extra.ts", "skills"], sphere: "a", keep_source: true, source_modules: ["provider.ts"],
			source_imports: { paths: [["../lib/config.ts", "file"]], packages: [], unchecked: [] } });
		// Kit lists the provider where omp loads it, not in the Kit copy.
		const reader = path.join(import.meta.dir, "../src/kit/read-cli.ts");
		const run = Bun.spawnSync([process.execPath, "-e", `import {kitReadCli} from ${JSON.stringify(reader)}; process.exit(await kitReadCli(["scan", "--json"]));`],
			{ env: f.env, stdout: "pipe", stderr: "pipe" });
		expect(run.success).toBe(true);
		const scan = JSON.parse(run.stdout.toString());
		const cell = scan.items.find((item: { kind: string; path: string }) => item.kind === "extension" && item.path === provider);
		expect(cell).toMatchObject({ bundle: f.destination });
		// A second host reads the same record and is told the folder it must keep,
		// with the files the provider needs there. Its source has no links yet.
		const raw = JSON.parse(read(f.policy));
		const kit = f.rel("config/simul/kit"), clone = f.rel("config/simul/clone");
		for (const entry of ["extra.ts", "provider.ts", "skills"]) fs.rmSync(path.join(f.own, entry), { recursive: true, force: true });
		fs.cpSync(kit, clone, { recursive: true, verbatimSymlinks: true });
		fs.rmSync(kit, { recursive: true });
		raw.editors.simul.kit_folder = "~/config/simul/clone";
		json(f.policy, raw);
		const linked = f.ok(["plan", "-"], { op: "init-existing", destination: clone });
		expect(linked.warnings).toContain(`Keep provider files in ${f.own}: provider.ts`);
		expect(linked.warnings).toContain(`This host needs ${provider}`);
	} finally { f.close(); }
});

for (const choice of choices) for (const point of firstInitPoints) test(`first init creates the standard config parent and both links in one draft (${choice} at ${point})`, () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), config = path.dirname(f.policy), portable = path.join(config, "kit");
		for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(clone, dir), { recursive: true });
		const policy = json(path.join(clone, "spheres.json"), { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: portable } } });
		fs.rmSync(f.env.XDG_CONFIG_HOME, { recursive: true });
		const draft = f.plan({ op: "init-existing", destination: clone });
		expect(draft.steps.some(s => s.type === "mkdir" && s.paths[0] === config)).toBe(true);
		expect(draft.steps.filter(s => s.type === "link").map(s => s.paths[0]).sort()).toEqual([portable, f.policy].sort());
		expect(fs.existsSync(config)).toBe(false);
		expect(recoveryPoints(draft.steps)).toEqual(firstInitPoints);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
		if (choice === "finish" || point === "done") {
			f.ok(["recover", draft.id, "finish", "--yes"]);
			expect(fs.realpathSync(f.policy)).toBe(policy);
			expect(fs.realpathSync(portable)).toBe(clone);
			const undo = f.undo(draft);
			f.ok(["recover", undo.id, "finish", "--yes"]);
		} else {
			const result = f.cli(["recover", draft.id, choice, "--yes"]);
			expect(result.status, `${point}: ${JSON.stringify(result.reply)}`).toBe(0);
		}
		expect(fs.existsSync(f.env.XDG_CONFIG_HOME)).toBe(false);
		expect(read(policy)).toContain(portable);
	} finally { f.close(); }
});

test("second-host init names each missing import of a present retained provider", () => {
	const f = layout();
	try {
		const lib = path.join(f.aProject, "lib");
		const helper = write(path.join(lib, "helper.ts"), "export { text } from './data.ts';\n");
		const data = write(path.join(lib, "data.ts"), "export const text = 'note';\n");
		const more = write(path.join(lib, "other.ts"), "export const num = 3;\n");
		const linked = path.join(f.own, "imports/linked.ts");
		fs.mkdirSync(path.dirname(linked));
		fs.symlinkSync(path.relative(path.dirname(linked), helper), linked);
		const provider = write(path.join(f.own, "provider.ts"), "import { text } from './imports/linked'; import { num } from '../lib/other.ts'; export default (name: string) => import(name + text + num);\n");
		const draft = adopt(f);
		f.applyPlan(draft);
		expect(JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a.source_imports.paths).toEqual(expect.arrayContaining([["imports/linked.ts", "file"], ["../lib/helper.ts", "file"]]));
		const kit = f.rel("config/simul/kit"), clone = f.rel("clone");
		fs.cpSync(kit, clone, { recursive: true, verbatimSymlinks: true });
		fs.rmSync(kit, { recursive: true });
		for (const name of ["extra.ts", "skills"]) fs.unlinkSync(path.join(f.own, name));
		fs.unlinkSync(linked);
		fs.unlinkSync(data);
		fs.unlinkSync(more);
		const result = f.ok(["init", "--existing", clone]);
		expect(result.kitFolder.missing.toSorted()).toEqual([linked, data, more].sort());
		expect(result.warnings).toContain(`Other imports of ${provider} are unchecked`);
		expect(read(helper)).toContain("data.ts");
	} finally { f.close(); }
});

for (const choice of choices) for (const point of ["scratch-allocated", "scratch", "prepared", "effect"]) test(`${choice} recovers the first policy file before publication (${point})`, () => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		const config = path.dirname(f.policy), before = fs.readdirSync(config).sort();
		const draft = f.plan({ op: "setup-folder" });
		const policy = draft.steps.findIndex(step => step.type === "file" && step.paths[0] === f.policy);
		expect(policy).toBeGreaterThan(-1);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `${point}:${policy}`).crash).toBe("SIGKILL");
		if (point === "scratch") fs.writeFileSync(path.join(config, `.kit-write-${draft.id}-${policy}`), '{"version":');
		f.ok(["recover", draft.id, choice, "--yes"]);
		if (choice === "finish") {
			expect(JSON.parse(read(f.policy)).editors.simul.kit_folder).toBe("~/config/simul/kit");
			f.undo(draft);
		}
		expect(fs.readdirSync(config).sort()).toEqual(before);
	} finally { f.close(); }
});
