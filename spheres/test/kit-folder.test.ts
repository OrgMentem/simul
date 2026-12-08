import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write, type Reply } from "./kit-engine-fixture";

function layout() {
	const f = fixture();
	const own = path.join(f.aProject, ".agents"), file = skill(own, "item");
	const module = write(path.join(own, "extra.ts"), "export default () => {};\n");
	const extra = write(path.join(own, "bin", "tool"), "leave me\n");
	f.grant(own);
	return { ...f, own, file, module, extra, destination: f.rel("config/simul/kit/bundles/a"), applyPlan: (draft: Reply) => f.ok(["apply", draft.id, draft.effect, "--yes"]) };
}

function adopt(f: ReturnType<typeof layout>) {
	f.applyPlan(f.plan({ op: "setup-folder" }));
	return f.plan({ op: "adopt-bundle", path: f.own });
}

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
		expect(read(f.extra)).toBe("leave me\n");
		expect(JSON.parse(read(f.policy)).editors.simul.adopted_bundles.a).toEqual({ source: "~/ap/.agents", entries: ["extra.ts", "skills"], sphere: "a" });
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
		expect(read(f.module)).toBe(module);
		expect(fs.lstatSync(f.module).isSymbolicLink()).toBe(false);
		expect(fs.existsSync(f.destination)).toBe(false);
	} finally { f.close(); }
});

test("Put back recovers adoption at every journal boundary", () => {
	const starting = layout();
	const base = adopt(starting);
	const steps = base.steps;
	const points = ["pending", ...steps.flatMap(({ type }, i) => ["intent", "effect", "receipt", ...
		(["stage-tree", "publish-bundle", "patch", "mkdir"].includes(type) ? ["prepared"] : []), ...(["stage-tree", "patch"].includes(type) ? ["staged"] : [])].map(point => `${point}:${i}`))];
	try {
		for (const [index, point] of points.entries()) {
			const f = starting;
			const draft = index === 0 ? base : f.plan({ op: "adopt-bundle", path: f.own });
			const before = read(f.policy), bytes = read(f.file), info = fs.statSync(f.file);
			expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
			f.ok(["recover", draft.id, "put-back", "--yes"]);
			expect(read(f.policy)).toBe(before);
			expect(read(f.file)).toBe(bytes);
			expect(fs.statSync(f.file).ino).toBe(info.ino);
			expect(fs.existsSync(f.destination)).toBe(false);
		}
	} finally { starting.close(); }
}, 59_000);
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
			const cli = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
			const cmd = Bun.spawnSync([process.execPath, "-e", `import {checkRetained} from ${JSON.stringify(cli)}; console.log(JSON.stringify(checkRetained(process.env.PI_CODING_AGENT_DIR)));`], { env: f.env });
			expect(cmd.success).toBe(true);
			expect(JSON.parse(cmd.stdout.toString())).toContainEqual(expect.objectContaining({ message: expect.stringContaining("Original changed") }));
			expect(read(f.file)).toBe(original);
			f.undo(draft);
			expect(read(f.file)).toBe(original + "saved through an open file\n");
		} finally { fs.closeSync(fd); }
	} finally { f.close(); }
});

test("A refused adoption leaves the source and policy as they were", () => {
	const f = layout();
	try {
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const before = read(f.policy), content = read(f.file);
		fs.symlinkSync(f.extra, path.join(f.own, "rules"));
		f.refuse(["plan", "-"], /Not a plain item/, { op: "adopt-bundle", path: f.own });
		expect(fs.existsSync(f.destination)).toBe(false);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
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

test("An open Undo entry prevents Give to Simul until Done", () => {
	const f = layout();
	try {
		const edit = f.plan({ op: "edit", path: f.file, fields: { description: "Edited" } });
		f.applyPlan(edit);
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const request = { op: "adopt-bundle", path: f.own };
		f.refuse(["plan", "-"], /Open Undo entry/, request);
		f.ok(["done", edit.id, "--yes"]);
		f.refuse(["undo", edit.id, "--yes"], /not ready for Undo/);
		expect(f.plan(request).steps.some(step => step.type === "hold-original")).toBe(true);
	} finally { f.close(); }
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

test("Undo restores exact bytes after a successful check clears the originals", () => {
	const f = layout();
	try {
		const draft = adopt(f), before = read(f.policy), content = read(f.file);
		f.applyPlan(draft);
		const cli = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
		const proc = Bun.spawnSync([process.execPath, "-e", `import {checkRetained} from ${JSON.stringify(cli)}; console.log(JSON.stringify(checkRetained(process.env.PI_CODING_AGENT_DIR)));`], { env: f.env });
		expect(proc.success).toBe(true);
		expect(JSON.parse(proc.stdout.toString())).toEqual([]);
		for (const step of draft.steps.filter(s => s.type === "hold-original")) expect(fs.existsSync(step.paths[1])).toBe(false);
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
		expect(read(f.file)).toBe(content);
		expect(fs.existsSync(f.destination)).toBe(false);
		expect(fs.existsSync(f.rel("config/simul/kit/bundles/.attach/a"))).toBe(false);
	} finally { f.close(); }
});

const otherVolume = process.env.SIMUL_KIT_TEST_OTHER_VOLUME ?? (process.platform === "linux" && fs.existsSync("/dev/shm") ? "/dev/shm" : "");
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
