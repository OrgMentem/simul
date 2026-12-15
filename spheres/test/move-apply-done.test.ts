import * as fs from "node:fs";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { cli, fixture, put, type Fixture } from "./move-fixture.ts";
import { beginAdoption, kitCommand } from "./move-apply-fixture.ts";
import { installedOmp } from "../src/kit/omp-host.ts";
import { isolatedCommand } from "../src/kit/discovery-isolation.ts";
import { skill } from "./kit-engine-fixture.ts";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

const noOmp = !installedOmp(import.meta.dir) || !isolatedCommand([process.execPath]);
test.skipIf(noOmp).each(["original", "copy"])("Done keeps an unproved %s and closes the adoption", changed => {
	const d = f = fixture();
	const { kit, draft, file, bytes } = beginAdoption(d);
	const hold = draft.steps.find(step => step.type === "hold-original" && step.paths[0] === path.join(d.from, ".agents/skills"))!;
	const held = hold.paths[1], copy = path.dirname(path.dirname(fs.realpathSync(file)));
	const outside = path.join(d.root, "editor-note"), late = path.join(changed === "original" ? held : copy, "late-save");
	put(outside, "saved outside the bundle");
	fs.symlinkSync(outside, late);
	const answer = kit(["done", draft.id, "--project", d.from, "--yes"]);
	expect(answer).toMatchObject({ closed: true, kept: [held] });
	expect(fs.readFileSync(path.join(held, "move-adopted/SKILL.md"))).toEqual(bytes);
	expect(fs.readlinkSync(late)).toBe(outside);
	expect(fs.readFileSync(outside, "utf8")).toBe("saved outside the bundle");
	expect(kit(["recover", draft.id])).toMatchObject({ closed: true, kept: [held] });
	expect(d.plan().refuse).toBeNull();
	// 11 Kit and move runs with the adoption, 3 of them with omp discovery. Measured 2.7-8 s alone at load
	// average 45-140, where the gate's 30 s left under 4 times that.
}, 32_000);

test.skipIf(noOmp).each(["Done", "checked Done", "project check", "reach scan"])("%s does not use a policy replaced before cleanup acquires the lock", action => {
	const d = f = fixture(), kit = kitCommand(d), source = path.join(d.search, "shared");
	const item = skill(source, "last-attachment"), bytes = fs.readFileSync(item);
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from, bundles: [source] }] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	const project = ["discover", "--sphere", "work", "--project", d.from];
	const done = ["done", draft.id, "--project", d.from, "--yes"];
	if (action === "checked Done") expect(kit(project).bundles).toContain(draft.kitFolder.path);
	const held = draft.steps.find((step: { type: string }) => step.type === "hold-original").paths[1];
	const receipt = path.join(d.env.XDG_STATE_HOME, "simul/kit-journal", `${draft.id}.json`);
	const before = fs.readFileSync(receipt), policy = fs.readFileSync(d.spheres, "utf8"), without = JSON.parse(policy);
	without.spheres[0].bundles = [];
	const next = path.join(d.root, "edited.json"), editor = path.join(d.bin, "edit-policy");
	put(next, without); put(editor, '#!/bin/sh\ncat "$KIT_EDITED_POLICY" > "$1"\n', 0o700);
	const env = { ...d.env, EDITOR: editor, VISUAL: editor, KIT_EDITED_POLICY: next };
	const script = path.join(d.root, "schedule-edit.ts");
	// Let an ordinary writer take the lock after real discovery, immediately before the cleanup lock.
	put(script, `const spawn = Bun.spawnSync.bind(Bun); let edited = false;
		Bun.spawnSync = (args, options) => {
			if (!edited && args[2] === "--lock" && args[3] === ${JSON.stringify(`${d.spheres}.lock`)}) {
				edited = true;
				const out = spawn([process.execPath, ${JSON.stringify(cli)}, "edit"]);
				if (!out.success) throw new Error(out.stderr.toString());
			}
			return spawn(args, options);
		};`);
	const args = action === "project check" ? project : action === "reach scan" ? ["scan", "--reach"] : done;
	const run = Bun.spawnSync([process.execPath, "--preload", script, cli, "kit", ...args, "--json"], { env });
	const result = JSON.parse(run.stdout.toString());
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).spheres[0].bundles).toEqual([]);
	if (args === done) expect(result).toMatchObject({ closed: false, refused: expect.stringMatching(/spheres file changed/i) });
	else expect(result.notices).toContainEqual(expect.objectContaining({ message: expect.stringMatching(/spheres file changed/i) }));
	expect(fs.readFileSync(receipt)).toEqual(before);
	if (action !== "checked Done") expect(fs.readFileSync(path.join(held, "last-attachment/SKILL.md"))).toEqual(bytes);
	expect(fs.readFileSync(item)).toEqual(bytes);
	if (action === "Done") {
		expect(() => kit(done)).toThrow(/No checked project/);
		put(next, policy);
		expect(Bun.spawnSync([process.execPath, cli, "edit"], { env }).success).toBe(true);
		expect(kit(done).closed).toBe(true);
		expect(fs.existsSync(held)).toBe(false);
	}
	// A real adoption, then up to 3 Kit runs with omp discovery. Measured 2.8-9.9 s alone at load average 45-140,
	// where the gate's 30 s left 3 times that.
}, 40_000);

test.skipIf(noOmp)("Done rechecks a nested project that gets the adoption through a marker", () => {
	const d = f = fixture(), kit = kitCommand(d), source = path.join(d.from, "shared"), project = path.join(d.from, "project");
	put(path.join(project, ".get-kit"), "yes");
	skill(source, "marker-only");
	put(d.spheres, { version: 2, owner: "tools", spheres: [
		{ name: "other", projects_folder: d.search },
		{ name: "marked", auto_adds: [{ kind: "marker", value: ".get-kit" }], bundles: [source] },
	] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	expect(d.plan().refuse).toBe("kit_adoption");
	expect(() => kit(["done", draft.id, "--yes"])).toThrow(/No checked project/);
	const report = kit(["discover", "--sphere", "marked", "--project", project]);
	expect(report.status).toBe("checked");
	expect(report.bundles).toContain(draft.kitFolder.path);
	fs.unlinkSync(path.join(project, ".get-kit"));
	expect(() => kit(["done", draft.id, "--yes"])).toThrow(/No checked project/);
	put(path.join(project, ".get-kit"), "yes");
	expect(kit(["done", draft.id, "--yes"])).toMatchObject({ closed: true });
	expect(d.plan().refuse).toBeNull();
	// A real adoption, then 4 Kit runs with omp discovery in one sequence. Measured 4.3-11.3 s alone at load
	// average 45-140, where the gate's 30 s left 2.6 times that.
}, 46_000);

test.skipIf(noOmp)("Done starts at the moving project and resumes slow reach checks across CLI processes", () => {
	const d = f = fixture(), kit = kitCommand(d), source = path.join(d.from, "shared");
	// The moving project and five folders: the first process checks one project, and each later one a batch of
	// two, so a reply with projects left comes before and inside the loop. Kit's plan and apply check every folder.
	const folders = Array.from({ length: 5 }, (_, i) => path.join(d.root, `project-${String(i).padStart(2, "0")}`));
	for (const folder of folders) fs.mkdirSync(folder);
	const witness = folders.at(-1)!;
	skill(source, "last-project");
	put(d.spheres, { version: 2, owner: "tools", spheres: folders.map((folder, i) => ({
		name: `sphere-${i}`, projects_folder: folder, ...(folder === witness && { bundles: [source] }),
	})) });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const draft = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	const trace = path.join(d.root, "checked"), clock = path.join(d.root, "clock.ts");
	// Real workers and policy; only their charge against the command deadline changes. Each worker charges 11 s,
	// so one batch of two uses Done's 22 s and every process checks one batch, whatever the machine's load.
	put(clock, `import { appendFileSync, readFileSync } from "node:fs";
		const spawn = Bun.spawn.bind(Bun), now = performance.now.bind(performance); let spent = 0;
		performance.now = () => now() + spent;
		Bun.spawn = (cmd, opts) => {
			const worker = cmd.some(arg => arg.endsWith("/discovery-worker.ts"));
			// The worker deletes its request once it reads it: record the project first.
			if (worker) appendFileSync(${JSON.stringify(trace)}, JSON.parse(readFileSync(opts.env.SIMUL_KIT_REQUEST, "utf8")).project + "\\n");
			const child = spawn(cmd, opts);
			if (worker) child.exited.then(() => { spent += 11_000; });
			return child;
		};`);
	let request = 0;
	const done = (crash?: string) => {
		const run = Bun.spawnSync([process.execPath, "--preload", clock, cli, "kit", "done", draft.id, "--yes", "--project", d.from, "--request", `check-${++request}`, "--json"],
			{ env: { ...d.env, SIMUL_KIT_TEST_CRASH: crash } });
		if (crash) { expect(run.signalCode).toBe("SIGKILL"); return; }
		return JSON.parse(run.stdout.toString());
	};
	done("reach-progress");
	expect(kit(["recover", draft.id]).remaining).toBeGreaterThan(0);
	let reply = done();
	expect(reply.remaining).toBeGreaterThan(0);
	expect(reply.closed).toBe(false);
	expect(kit(["recover", draft.id, "--status"])).toMatchObject({ id: draft.id, phase: "done", remaining: reply.remaining,
		adoptionRefusals: { "check-2": { choice: "done", why: reply.refused } } });
	expect(fs.readFileSync(trace, "utf8").split("\n")[0]).toBe(d.from);
	while (!reply.closed) {
		const before = reply.remaining;
		expect(d.plan()).toMatchObject({ refuse: "kit_adoption", adoption: { id: draft.id, remaining: before } });
		reply = done();
		if (!reply.closed) expect(reply.remaining).toBeLessThan(before);
	}
	const visited = fs.readFileSync(trace, "utf8").trim().split("\n");
	expect(new Set(visited).size).toBe(visited.length);
	expect(visited).toContain(witness);
	expect(kit(["recover", draft.id]).closed).toBe(true);
	expect(kit(["recover", draft.id, "--status"])).toMatchObject({ id: draft.id, op: "adopt-bundle", closed: true });
	expect(d.plan().refuse).toBeNull();
	// One resume sequence: about 26 omp discovery workers in 13 Kit runs. Measured 7.3-18.6 s alone at load average
	// 45-200, where the gate's 30 s left 1.6 times that.
}, 75_000);

test.skipIf(noOmp).each(["done", "undo"])("A reach scan keeps the move blocked until %s", op => {
	f = fixture();
	const { kit, draft, file, bytes } = beginAdoption(f);
	const holds = draft.steps.filter(step => step.type === "hold-original");
	expect(kit(["scan", "--reach"]).closedAdoptions).not.toContain(draft.id);
	expect(f.plan()).toMatchObject({ refuse: "kit_adoption", adoption: { id: draft.id, phase: "done" } });
	if (op === "done") {
		expect(kit(["done", draft.id, "--yes"])).toMatchObject({ id: draft.id, closed: true, kept: [] });
		expect(kit(["scan", "--reach"]).closedAdoptions).toContain(draft.id);
	} else {
		expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
		for (const step of holds) expect(fs.existsSync(step.paths[1])).toBe(false);
	}
	const next = f.plan();
	expect(next.refuse).toBeNull();
	expect(f.apply(next, "after-reach")).toMatchObject({ outcome: "success", failed: [] });
	const moved = path.join(f.to, path.relative(f.from, file));
	expect(fs.readFileSync(moved)).toEqual(bytes);
	expect(fs.realpathSync(moved)).toBe(op === "done" ? path.join(f.config, "simul/kit/bundles/work/skills/move-adopted/SKILL.md") : moved);
	// A real adoption, then a move and up to 3 Kit runs with omp discovery. Measured 5.4-14.3 s alone at load
	// average 45-140, where the gate's 30 s left 2 times that.
}, 58_000);
