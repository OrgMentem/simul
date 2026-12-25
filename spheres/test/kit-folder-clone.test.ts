import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { bundleModules } from "../src/bundle";
import { layout, adopt, recoveryPoints, cloneInitPoints, firstInitPoints, choices } from "./kit-folder-fixture";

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
test.each(["linked", "real"])("init --existing takes a path through a linked parent folder (Kit path written %s)", written => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		const clone = f.rel("dot/kit"), linked = f.rel("linked/kit");
		fs.mkdirSync(path.join(clone, "shelf"), { recursive: true });
		fs.mkdirSync(path.join(clone, "bundles"));
		fs.symlinkSync(f.rel("dot"), f.rel("linked"));
		json(path.join(clone, "spheres.json"), { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: written === "linked" ? linked : clone } } });
		f.ok(["init", "--existing", linked]);
		expect(fs.realpathSync(f.policy)).toBe(fs.realpathSync(path.join(clone, "spheres.json")));
		expect(fs.lstatSync(clone).isSymbolicLink()).toBe(false);
	} finally { f.close(); }
});

test.each([false, true])("init --existing puts the configured Kit link below a linked parent folder (managed elsewhere: %s)", elsewhere => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		const clone = f.rel("clone"), configured = f.rel("linked/kit");
		fs.mkdirSync(path.join(clone, "shelf"), { recursive: true });
		fs.mkdirSync(path.join(clone, "bundles"));
		fs.mkdirSync(f.rel("dot"));
		fs.symlinkSync(f.rel("dot"), f.rel("linked"));
		const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: configured,
			...(elsewhere && { kit_owner: { id: "another-host", name: "other" } }) } } };
		// A host that another one manages already has the spheres file.
		json(elsewhere ? f.policy : path.join(clone, "spheres.json"), policy);
		f.ok(["init", "--existing", clone]);
		expect(fs.realpathSync(configured)).toBe(fs.realpathSync(clone));
	} finally { f.close(); }
});

test("init --existing on a host that another one manages puts no alias inside the copy", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone"), configured = path.join(clone, "in/kit");
		fs.mkdirSync(path.join(clone, "shelf"), { recursive: true });
		fs.mkdirSync(path.join(clone, "bundles"));
		fs.mkdirSync(path.join(clone, "in"));
		json(f.policy, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: configured,
			kit_owner: { id: "another-host", name: "other" } } } });
		f.cli(["init", "--existing", clone]);
		expect(fs.existsSync(configured)).toBe(false);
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

test("Another host takes the spheres file from a clone whose copy starts with a byte order mark", () => {
	const f = fixture();
	try {
		const clone = f.rel("clone");
		skill(path.join(clone, "shelf"), "kept");
		fs.mkdirSync(path.join(clone, "bundles"));
		const text = JSON.stringify({ version: 2, owner: "tools", spheres: f.spheres, editors: { simul: { kit_folder: "~/config/simul/kit" } } });
		write(path.join(clone, "policy/spheres.json"), `\uFEFF${text}`);
		fs.rmSync(f.policy);
		f.ok(["init", "--existing", clone]);
		expect(read(f.policy)).toBe(text);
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
		expect(draft.kitFolder?.stays).toContainEqual({ path: provider, why: "imports ../lib/config.ts from outside the bundle" });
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
