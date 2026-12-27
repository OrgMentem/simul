import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write, type Reply } from "./kit-engine-fixture";
import { recoveryPoints, shelfSetupPoints, shelfSetupPointsOtherDisk, choices, otherVolume } from "./kit-folder-fixture";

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

test("A spheres file that is not JSON is named as the thing to fix", () => {
	const f = fixture();
	try {
		fs.writeFileSync(f.policy, "{ // a comment\n}");
		f.refuse(["plan", "-"], /Fix the spheres file: it is not valid JSON/, { op: "setup-folder" });
		const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", "scan", "--json"], { env: f.env });
		if (!run.success) throw new Error(run.stderr.toString());
		expect(JSON.parse(run.stdout.toString()).notices).toContainEqual(expect.objectContaining({ message: expect.stringMatching(/^Fix the spheres file/) }));
	} finally { f.close(); }
});

test("A sphere link that is not valid is named as such", () => {
	const f = fixture();
	try {
		json(f.policy, { ...JSON.parse(read(f.policy)), editors: { simul: { based_on: { b: { sphere: 5 } } } } });
		const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", "scan", "--json"], { env: f.env });
		if (!run.success) throw new Error(run.stderr.toString());
		expect(JSON.parse(run.stdout.toString()).notices).toContainEqual(expect.objectContaining({ message: "A sphere link is not valid at /editors/simul/based_on/b" }));
	} finally { f.close(); }
});

test.each(["sphere", "placement", "project entry", "roster"])("Setup warns before it prevents a project move (%s)", source => {
	const f = fixture();
	try {
		const project = source === "sphere" ? f.aProject : f.rel("outside");
		fs.mkdirSync(project, { recursive: true });
		const policy = JSON.parse(read(f.policy));
		if (source === "placement") policy.placements = { [project]: "a" };
		if (source === "project entry") policy.projects = { [project]: { deny: [] } };
		json(f.policy, policy);
		f.grant(project);
		const destination = path.join(project, "kit"), before = read(f.policy);
		const draft = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], {
			op: "setup-folder", destination, ...(source === "roster" && { projects: [project] }),
		});
		expect(draft.phase).toBe("planned");
		const warning = draft.warnings.find(line => line.includes(project) && /cannot move.*Kit folder/.test(line));
		expect(warning).toBeDefined();
		expect(draft.surprises).toContain(warning);
		expect(read(f.policy)).toBe(before);
		expect(fs.existsSync(destination)).toBe(false);
		if (source === "sphere") {
			f.ok(["apply", draft.id, draft.effect, "--yes"]);
			expect(fs.statSync(path.join(destination, "shelf")).isDirectory()).toBe(true);
			f.undo(draft);
			expect(read(f.policy)).toBe(before);
			expect(fs.existsSync(destination)).toBe(false);
		}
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

for (const crossDisk of [false, true]) for (const choice of choices) for (const point of crossDisk ? shelfSetupPointsOtherDisk : shelfSetupPoints) {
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
				expect(recoveryPoints(draft.steps)).toEqual(crossDisk ? shelfSetupPointsOtherDisk : shelfSetupPoints);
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

test.each(["intent", "scratch-allocated", "scratch", "scratch-written", "prepared"])("Put back discards an unpublished setup patch at %s and keeps a later editor setting", point => {
	const f = fixture();
	try {
		const original = skill(f.shelf, "unpublished"), bytes = read(original);
		const draft = f.plan({ op: "setup-folder" });
		const index = draft.steps.findIndex(step => step.type === "patch" && step.paths[0] === f.policy);
		expect(index).toBeGreaterThan(-1);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `${point}:${index}`).crash).toBe("SIGKILL");
		const temp = path.join(path.dirname(f.policy), `.kit-write-${draft.id}-${index}`);
		if (point === "prepared") expect(JSON.parse(read(temp)).editors.simul.kit_folder).toBe("~/config/simul/kit");
		json(f.policy, { ...JSON.parse(read(f.policy)), editors: { simul: { last: "b" } } });
		const edited = read(f.policy);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(read(f.policy)).toBe(edited);
		expect(read(original)).toBe(bytes);
		expect(fs.existsSync(temp)).toBe(false);
		expect(fs.existsSync(f.rel("config/simul/kit"))).toBe(false);
	} finally { f.close(); }
});

test("Put back refuses a published setup policy without a staged inode in a legacy journal", () => {
	const f = fixture();
	try {
		const original = skill(f.shelf, "legacy"), bytes = read(original);
		const draft = f.plan({ op: "setup-folder" });
		const index = draft.steps.findIndex(step => step.type === "patch" && step.paths[0] === f.policy);
		expect(index).toBeGreaterThan(-1);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `effect:${index}`).crash).toBe("SIGKILL");
		const file = f.rel(`state/simul/kit-journal/${draft.id}.json`), journal = JSON.parse(read(file));
		delete journal.plan.steps[index].staged;
		delete journal.plan.steps[index].scratch;
		json(file, journal);
		const published = read(f.policy);
		f.refuse(["recover", draft.id, "put-back", "--yes"], /disk does not match/);
		expect(read(f.policy)).toBe(published);
		expect(read(f.rel("config/simul/kit/shelf", path.relative(f.shelf, original)))).toBe(bytes);
		expect(f.ok(["recover", draft.id]).phase).toBe("pending");
	} finally { f.close(); }
});

test.each(["patch", "file"])("Put back preserves the Kit folder when an editor replaces the published policy before its %s receipt", type => {
	const f = fixture();
	try {
		if (type === "file") fs.unlinkSync(f.policy);
		const original = skill(f.shelf, "kept"), bytes = read(original);
		const draft = f.plan({ op: "setup-folder" });
		const index = draft.steps.findIndex(step => step.type === type && step.paths[0] === f.policy);
		expect(index).toBeGreaterThan(-1);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `effect:${index}`).crash).toBe("SIGKILL");
		const published = read(f.policy);
		expect(JSON.parse(published).editors.simul.kit_folder).toBe("~/config/simul/kit");
		fs.renameSync(write(`${f.policy}.editor`, published), f.policy);
		f.refuse(["recover", draft.id, "put-back", "--yes"], /disk does not match/);
		expect(read(f.policy)).toBe(published);
		expect(read(f.rel("config/simul/kit/shelf", path.relative(f.shelf, original)))).toBe(bytes);
		expect(fs.existsSync(original)).toBe(false);
		expect(f.ok(["recover", draft.id]).phase).toBe("pending");
	} finally { f.close(); }
});

test("Finish Undo checks the live Kit path again after the policy receipt", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "setup-folder" });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const published = read(f.policy);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const restored = read(f.policy);
		expect(JSON.parse(restored).editors?.simul?.kit_folder).toBeUndefined();
		fs.renameSync(write(`${f.policy}.editor`, published), f.policy);
		f.refuse(["recover", draft.id, "finish", "--yes"], /still uses|no longer uses/);
		expect(read(f.policy)).toBe(published);
		expect(fs.statSync(f.rel("config/simul/kit/shelf")).isDirectory()).toBe(true);
		write(f.policy, restored);
		f.ok(["recover", draft.id, "finish", "--yes"]);
		expect(fs.existsSync(f.rel("config/simul/kit"))).toBe(false);
	} finally { f.close(); }
});

test("Undo of Set up Kit folder moves nothing after a Shelf file changed", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const remove = f.plan({ op: "remove", path: skill(f.a, "shelved") });
		f.ok(["apply", remove.id, remove.effect, "--yes"]);
		const init = f.plan({ op: "setup-folder" });
		f.ok(["apply", init.id, init.effect, "--yes"]);
		const moved = f.rel("config/simul/kit/shelf/skills/shelved/SKILL.md");
		fs.appendFileSync(moved, "Edited on the Shelf\n");
		const policy = read(f.policy), text = read(moved);
		f.refuse(["undo", init.id, "--yes"], /The Shelf changed since setup/);
		expect(read(moved)).toBe(text);
		expect(read(f.policy)).toBe(policy);
	} finally { f.close(); }
});
