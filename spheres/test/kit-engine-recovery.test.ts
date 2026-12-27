import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { readSpheresFile } from "../src/spheres-file";
import { prepareBasedOn } from "../src/based-on";

for (const op of ["edit", "rename", "remove", "delete", "replace", "file-in", "mcp-move", "new-bundle", "new-list", "deny", "lift", "other-list"]) {
	test(`${op} recovers at each effect boundary`, () => {
		for (let index = 0;; index++) {
			const f = fixture();
			try {
				f.grant(f.a); f.grant(f.b);
				const file = skill(f.a, "item"), to = path.join(f.b, "skills/item/SKILL.md");
				let request: Record<string, unknown> = { op, path: file };
				if (op === "edit") request.fields = { description: "Edited" };
				if (op === "rename") request.fields = { name: "moved-name" };
				if (op === "replace") { skill(f.b, "item", "Old item"); request.destination = f.b; }
				if (op === "delete") request.path = skill(f.shelf, "item");
				if (op === "file-in") {
					request.path = write(f.rel("omp/managed-skills/learned/SKILL.md"), "---\nname: learned\n---\nLearned content\n");
					request.destination = f.b;
				}
				if (op === "mcp-move") request = { op: "move", name: "item", destination: f.b, path: json(path.join(f.a, "mcp.json"), { mcpServers: { item: { command: "true" } } }) };
				if (op === "new-bundle") request = { op, destination: path.join(f.a, "bundle"), spheres: ["a"] };
				if (["new-list", "deny", "lift", "other-list"].includes(op)) {
					request.list = op === "new-list" ? "new" : "one";
					request.spheres = ["a"];
					json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["one"] }, f.spheres[1]],
						lists: { one: { items: op === "lift" ? ["skill:item"] : ["skill:other"] } } });
				}
				const p = f.plan(request);
				if (index >= p.steps.length) break;
				expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, `effect:${index}`).crash).toBe("SIGKILL");
				expect(f.ok(["recover", p.id, "--yes"]).phase).toBe("done");
				f.compareDraft(p);
				const u = f.undo(p);
				expect(u.phase).toBe("done");
				f.compareDraft(u);
				if (op === "replace") expect(read(to)).toContain("Old item");
			} finally { f.close(); }
		}
	});
}

test("Put back reverses a mixed Move after it moves the Learned skill but not the regular item", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const learned = write(f.rel("omp/managed-skills/first/SKILL.md"), "---\nname: first\n---\nLearned contents\n");
		const regular = skill(f.a, "second");
		const target = path.join(f.b, "skills/first/SKILL.md"), regularTarget = path.join(f.b, "skills/second/SKILL.md");
		const items = [{ path: learned, name: "first", kind: "skill" }, { path: regular, name: "second", kind: "skill" }];
		const before = items.map(item => read(item.path));
		const draft = f.plan({ op: "move", destination: f.b, items });
		const firstMove = draft.steps.findIndex(step => step.type === "move");
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `receipt:${firstMove}`).crash).toBe("SIGKILL");
		expect(fs.existsSync(learned)).toBe(false);
		expect(read(target)).toBe(before[0]);
		expect(read(regular)).toBe(before[1]);
		expect(fs.existsSync(regularTarget)).toBe(false);
		expect(f.ok(["recover", draft.id, "put-back", "--yes"]).phase).toBe("done");
		expect(items.map(item => read(item.path))).toEqual(before);
		expect(fs.existsSync(target)).toBe(false);
		expect(fs.existsSync(regularTarget)).toBe(false);
	} finally { f.close(); }
});

const hostChez = process.platform === "darwin" && Bun.which("chezmoi") && fs.existsSync("/usr/bin/sandbox-exec");

test.if(Boolean(hostChez))("Finish leaves a completed move alone when chezmoi starts managing its destination", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const items = ["first", "second"].map(name => ({ name, kind: "skill", path: skill(f.a, name) }));
		const draft = f.plan({ op: "move", destination: f.b, items });
		const first = draft.steps.findIndex(s => s.type === "move");
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `receipt:${first}`).crash).toBe("SIGKILL");
		const dest = draft.steps[first].paths[1], file = path.join(dest, "SKILL.md"), before = read(file);
		write(f.rel("data/chezmoi", path.relative(f.root, file)), before);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(file)).toBe(before);
		for (const { name } of items) expect(read(path.join(f.b, "skills", name, "SKILL.md"))).toContain(`name: ${name}`);
	} finally { f.close(); }
});

test.if(Boolean(hostChez))("Undo leaves a Trash entry that chezmoi now manages", () => {
	const f = fixture();
	try {
		const file = skill(f.shelf, "item"), draft = f.plan({ op: "delete", path: file });
		f.apply(draft);
		const trash = draft.steps.find(s => s.type === "move")!.paths[1], target = path.join(trash, "SKILL.md");
		const before = read(target);
		write(f.rel("data/chezmoi", path.relative(f.root, target).replace(/^\.Trash\//, "dot_Trash/")), before);
		const result = f.cli(["undo", draft.id, "--yes"]);
		expect(result.reply?.chezmoiOwner?.status).toBe("managed");
		expect(read(target)).toBe(before);
		expect(fs.existsSync(file)).toBe(false);
	} finally { f.close(); }
});

test.if(Boolean(hostChez))("Done recovery keeps a held folder which chezmoi now manages", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), createFolder: true });
		expect(f.ok(["apply", draft.id, draft.effect, "--yes"]).phase).toBe("done");
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "done").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		const held = f.ok(["recover", undo]).steps.find(s => s.type === "hold-folders")!.paths[1];
		fs.mkdirSync(f.rel("data/chezmoi", path.basename(held).replace(/^\./, "dot_")), { recursive: true });
		expect(f.cli(["recover", undo, "finish", "--yes"]).reply?.chezmoiOwner).toEqual({ status: "managed", path: held });
		expect(fs.statSync(held).isDirectory()).toBe(true);
	} finally { f.close(); }
});

// Each crash point is its own test. A point starts four to eight CLI processes
// (0.4-2.2 s at load 65); one test over all points took over 15 s in a busy release gate.
for (const point of ["intent:0", "prepared:0", "staged:0", "effect:0", "receipt:0",
	"intent:1", "prepared:1", "staged:1", "effect:1", "receipt:1", "done"]) {
	test(`standalone setup recovers its folder and policy through publication and Undo after a crash at ${point}`, () => {
		const f = fixture();
		try {
			const dest = f.rel("clients"), request = { op: "new-sphere", name: "clients", destination: dest, template: "a", createFolder: true };
			const bytes = read(f.policy), plan = f.plan(request);
			expect(fs.existsSync(dest)).toBe(false);
			expect(read(f.policy)).toBe(bytes);
			expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
			expect(f.ok(["recover", plan.id, "finish", "--yes"]).phase).toBe("done");
			expect(fs.statSync(dest).isDirectory()).toBe(true);
			expect(JSON.parse(read(f.policy)).spheres.find(row => row.name === "clients").projects_folder).toBe("~/clients");
			f.undo(plan);
			expect(fs.existsSync(dest)).toBe(false);
			expect(read(f.policy)).toBe(bytes);
		} finally { f.close(); }
	});
}

for (const point of ["pending", "intent:0", "effect:0", "receipt:0", "intent:1", "prepared:1", "staged:1", "effect:1", "receipt:1", "done"]) {
	test(`standalone Undo resumes staging and policy reversal at the retained directory boundary ${point}`, () => {
		const f = fixture();
		try {
			const parent = f.rel("first"), dest = path.join(parent, "projects"), bytes = read(f.policy);
			const plan = f.plan({ op: "new-sphere", name: "clients", destination: dest, createFolder: true });
			f.ok(["apply", plan.id, plan.effect, "--yes"]);
			expect(f.cli(["undo", plan.id, "--yes"], undefined, point).crash).toBe("SIGKILL");
			const undo = f.ok(["recover", plan.id]).undo!;
			const done = point === "done" ? f.undo(plan) : f.ok(["recover", undo, "finish", "--yes"]);
			expect(done.phase).toBe("done");
			expect(fs.existsSync(parent)).toBe(false);
			expect(fs.readdirSync(f.root).filter(name => name.startsWith(".kit-held-"))).toEqual([]);
			expect(read(f.policy)).toBe(bytes);
		} finally { f.close(); }
	});
}

test("Undo can finish after policy publication without touching a replacement projects folder", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients"), bytes = read(f.policy);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
		expect(read(f.policy)).toBe(bytes);
		expect(fs.existsSync(destination)).toBe(false);
		const file = write(path.join(destination, "later.txt"), "User file");
		const undo = f.ok(["recover", plan.id]).undo!;
		expect(f.ok(["recover", undo, "finish", "--yes"]).phase).toBe("done");
		expect(read(file)).toBe("User file");
		expect(fs.readdirSync(f.root).filter(name => name.startsWith(".kit-held-"))).toEqual([]);
	} finally { f.close(); }
});

test("Create Undo refuses to remove a replacement sphere with the same name and folder", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients"), setup = { op: "new-sphere", name: "clients", destination, createFolder: true };
		const first = f.plan(setup);
		f.ok(["apply", first.id, first.effect, "--yes"]);
		// A hand edit replaces the sphere: same name and folder, another identity.
		const replaced = JSON.parse(read(f.policy)), inode = fs.statSync(destination).ino;
		replaced.spheres.at(-1).template_id = crypto.randomUUID();
		json(f.policy, replaced);
		const bytes = read(f.policy);
		f.refuse(["undo", first.id, "--yes"], /The sphere clients does not match this Create/);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.statSync(destination).ino).toBe(inode);
		expect(fs.readdirSync(f.root).filter(name => name.startsWith(".kit-held-"))).toEqual([]);
	} finally { f.close(); }
});

for (const point of ["pending", "intent:0", "effect:0", "receipt:0", "done"]) {
	test(`Put back can restore the staged directory before Undo writes policy after Put back stops at ${point}`, () => {
		const f = fixture();
		try {
			const destination = f.rel("clients");
			const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
			f.ok(["apply", plan.id, plan.effect, "--yes"]);
			const bytes = read(f.policy), inode = fs.statSync(destination).ino;
			expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
			const undo = f.ok(["recover", plan.id]).undo!;
			expect(f.ok(["recover", undo]).actions).toContain("put-back");
			expect(f.cli(["recover", undo, "put-back", "--yes"], undefined, point).crash).toBe("SIGKILL");
			expect(f.ok(["recover", undo, "finish", "--yes"]).phase).toBe("done");
			expect(fs.statSync(destination).ino).toBe(inode);
			expect(read(f.policy)).toBe(bytes);
			expect(f.ok(["recover", plan.id]).undo).toBeNull();
			expect(f.undo(plan).phase).toBe("done");
			expect(fs.existsSync(destination)).toBe(false);
		} finally { f.close(); }
	});
}

test("returning a held directory lets the original interrupted Apply finish", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
		const applied = read(f.policy), inode = fs.statSync(destination).ino;
		expect(f.cli(["recover", plan.id, "put-back", "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		expect(f.ok(["recover", plan.id]).actions).toContain("put-back");
		expect(f.ok(["recover", plan.id, "put-back", "--yes"]).actions).toContain("finish");
		expect(fs.statSync(destination).ino).toBe(inode);
		expect(f.ok(["recover", plan.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(f.policy)).toBe(applied);
	} finally { f.close(); }
});

test("Undo reports the retained path when a process adds files through the staged directory", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", plan.id]).undo!;
		const staged = f.ok(["recover", undo]).steps[0].paths[1];
		const file = write(path.join(staged, "from-open-file.txt"), "Contents");
		expect(f.ok(["recover", undo, "finish", "--yes"]).keptFolders).toEqual([staged]);
		expect(f.ok(["recover", undo]).keptFolders).toEqual([staged]);
		expect(read(file)).toBe("Contents");
		expect(fs.existsSync(destination)).toBe(false);
	} finally { f.close(); }
});

test("Put back restores a folder without permission to edit the policy", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const bytes = read(f.policy).replace('"owner": "tools"', '"owner": "hand"');
		write(f.policy, bytes);
		const undo = f.ok(["recover", plan.id]).undo!;
		f.ok(["recover", undo, "put-back", "--yes"]);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.statSync(destination).isDirectory()).toBe(true);
	} finally { f.close(); }
});

test("a refused policy intent does not prevent Put back from restoring the folder", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "intent:1").crash).toBe("SIGKILL");
		const doc = JSON.parse(read(f.policy));
		doc.spheres.at(-1).discover = "folders";
		json(f.policy, doc);
		const undo = f.ok(["recover", plan.id]).undo!, bytes = read(f.policy);
		expect(f.cli(["recover", undo, "finish", "--yes"]).status).toBe(1);
		expect(f.ok(["recover", undo]).actions).toContain("put-back");
		f.ok(["recover", undo, "put-back", "--yes"]);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.statSync(destination).isDirectory()).toBe(true);
	} finally { f.close(); }
});

test("a replacement folder can block Put back without losing the Undo route", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients"), original = read(f.policy);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", plan.id]).undo!;
		expect(f.cli(["recover", undo, "put-back", "--yes"], undefined, "pending").crash).toBe("SIGKILL");
		const replacement = write(path.join(destination, "user-file"), "Do not overwrite");
		f.refuse(["recover", undo, "finish", "--yes"], /disk does not match/);
		expect(f.ok(["recover", undo]).actions).toContain("cancel-put-back");
		expect(f.ok(["recover", undo, "cancel-put-back", "--yes"]).actions).toContain("finish");
		expect(f.ok(["recover", undo, "finish", "--yes"]).phase).toBe("done");
		expect(read(f.policy)).toBe(original);
		expect(read(replacement)).toBe("Do not overwrite");
	} finally { f.close(); }
});

test("Keep leaves both folders and the policy alone when neither Undo nor Put back can finish", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		const inode = fs.statSync(destination).ino;
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", plan.id]).undo!;
		const staged = f.ok(["recover", undo]).steps[0].paths[1];
		const project = path.join(destination, "project");
		const file = write(path.join(project, "user-file"), "Do not overwrite");
		const doc = JSON.parse(read(f.policy));
		doc.placements = { [project]: "a" };
		json(f.policy, doc);
		const bytes = read(f.policy);
		f.refuse(["recover", plan.id, "finish", "--yes"], /A placement still uses/);
		f.refuse(["recover", plan.id, "put-back", "--yes"], /disk does not match/);
		expect(f.ok(["recover", plan.id]).actions).toContain("keep");
		expect(f.ok(["recover", undo]).actions).toContain("keep");
		expect(f.cli(["recover", undo, "keep", "--yes"], undefined, "rollback-kept").crash).toBe("SIGKILL");
		expect(f.ok(["recover", plan.id, "keep", "--yes"])).toMatchObject({ phase: "kept", keptFolders: [staged] });
		expect(f.ok(["recover", plan.id]).actions).toEqual([]);
		expect(read(f.policy)).toBe(bytes);
		expect(read(file)).toBe("Do not overwrite");
		expect(fs.statSync(staged).ino).toBe(inode);
	} finally { f.close(); }
});

test("Undo checks new folder references even after staging", () => {
	for (const point of ["receipt:0", "done"]) {
		const f = fixture();
		try {
			const destination = f.rel("clients");
			const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
			f.ok(["apply", plan.id, plan.effect, "--yes"]);
			expect(f.cli(["undo", plan.id, "--yes"], undefined, point).crash).toBe("SIGKILL");
			const undo = f.ok(["recover", plan.id]).undo!;
			const staged = f.ok(["recover", undo]).steps[0].paths[1];
			const doc = JSON.parse(read(f.policy));
			doc.spheres[0].bundles.push(destination);
			json(f.policy, doc);
			const bytes = read(f.policy);
			if (point === "receipt:0") {
				f.refuse(["recover", undo, "finish", "--yes"], /a still uses a folder/);
				f.ok(["recover", undo, "put-back", "--yes"]);
				expect(fs.statSync(destination).isDirectory()).toBe(true);
			} else {
				expect(f.ok(["recover", undo, "finish", "--yes"]).keptFolders).toEqual([staged]);
				expect(fs.statSync(staged).isDirectory()).toBe(true);
			}
			expect(read(f.policy)).toBe(bytes);
		} finally { f.close(); }
	}
});

test("Undo cleanup preserves the held folder if a new sphere reuses the removed name", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients"), setup = { op: "new-sphere", name: "clients", destination, createFolder: true, template: "a" };
		const plan = f.plan(setup);
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", plan.id]).undo!;
		const staged = f.ok(["recover", undo]).steps[0].paths[1];
		const doc = JSON.parse(read(f.policy));
		doc.spheres.push({ name: "clients", projects_folder: destination });
		json(f.policy, doc);
		const bytes = read(f.policy);
		const finished = f.ok(["recover", undo, "finish", "--yes"]);
		expect(finished.phase).toBe("done");
		expect(finished.keptFolders).toEqual([staged]);
		expect(fs.statSync(staged).isDirectory()).toBe(true);
		expect(read(f.policy)).toBe(bytes);
	} finally { f.close(); }
});

test("Finish checks and removes the held folder after policy writes end and the owner changes", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients"), setup = { op: "new-sphere", name: "clients", destination, createFolder: true, template: "a" };
		const plan = f.plan(setup);
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		expect(f.cli(["undo", plan.id, "--yes"], undefined, "done").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", plan.id]).undo!;
		const staged = f.ok(["recover", undo]).steps[0].paths[1];
		const bytes = read(f.policy).replace('"owner": "tools"', '"owner": "hand"');
		write(f.policy, bytes);
		expect(f.ok(["recover", undo, "finish", "--yes"]).phase).toBe("done");
		expect(fs.existsSync(staged)).toBe(false);
		expect(read(f.policy)).toBe(bytes);
	} finally { f.close(); }
});

test("Keep reports held files when it stops an interrupted Put back", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
		expect(f.cli(["recover", plan.id, "put-back", "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", plan.id]).undo!;
		const staged = f.ok(["recover", undo]).steps[0].paths[1];
		const file = write(path.join(staged, "retained"), "User file");
		expect(f.cli(["recover", plan.id, "keep", "--yes"], undefined, "rollback-kept").crash).toBe("SIGKILL");
		expect(f.ok(["recover", plan.id, "keep", "--yes"]).keptFolders).toEqual([staged]);
		expect(read(file)).toBe("User file");
	} finally { f.close(); }
});

test("Undo of standalone setup leaves the policy and a now populated folder intact", () => {
	const f = fixture();
	try {
		const folder = f.rel("new-parent", "projects");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		const bytes = read(f.policy), later = path.join(path.dirname(folder), "kept.txt");
		write(later, "Do not remove this");
		f.refuse(["undo", plan.id, "--yes"], /new folder is not empty or changed/);
		expect(fs.statSync(folder).isDirectory()).toBe(true);
		expect(read(later)).toBe("Do not remove this");
		expect(read(f.policy)).toBe(bytes);
	} finally { f.close(); }
});

test("Put back and Undo both check newly occupied folders before changing the policy", () => {
	for (const changed of ["contents", "mode"]) {
		const f = fixture();
		try {
			const folder = f.rel("clients");
			const plan = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
			expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:1").crash).toBe("SIGKILL");
			const bytes = read(f.policy);
			if (changed === "mode") fs.chmodSync(folder, 0o755);
			else write(path.join(folder, "file"), "Later file");
			f.refuse(["recover", plan.id, "put-back", "--yes"], /new folder is not empty or changed/);
			expect(read(f.policy)).toBe(bytes);
			expect(fs.existsSync(folder)).toBe(true);
		} finally { f.close(); }
	}
});

test("a refused Put back still lets Finish publish a sphere around the populated folder", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients"), bytes = read(f.policy);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const content = path.join(destination, "later");
		write(content, "User file");
		f.refuse(["recover", plan.id, "put-back", "--yes"], /new folder is not empty or changed/);
		expect(read(f.policy)).toBe(bytes);
		expect(f.ok(["recover", plan.id]).actions).toContain("finish");
		expect(f.ok(["recover", plan.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(content)).toBe("User file");
	} finally { f.close(); }
});

test("forward recovery recognizes its published directory before receipt even after a user adds files", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		const content = path.join(destination, "later");
		write(content, "User file");
		expect(f.ok(["recover", plan.id, "finish", "--yes"]).phase).toBe("done");
		const bytes = read(f.policy);
		f.refuse(["undo", plan.id, "--yes"], /new folder is not empty or changed/);
		expect(read(content)).toBe("User file");
		expect(read(f.policy)).toBe(bytes);
	} finally { f.close(); }
});

test("Undo preserves a new folder that another sphere uses as a startup source", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		const doc = JSON.parse(read(f.policy));
		doc.spheres[0].settings = { "skills.customDirectories": [destination] };
		json(f.policy, doc);
		const bytes = read(f.policy);
		f.refuse(["undo", plan.id, "--yes"], /a still uses a folder/);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.existsSync(destination)).toBe(true);
	} finally { f.close(); }
});

test("Undo checks a relative extension from a project nested under the sphere root", () => {
	const f = fixture();
	try {
		const cwd = path.join(f.aProject, "demo", "work"), destination = path.join(f.aProject, "new-kit");
		fs.mkdirSync(cwd, { recursive: true });
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		const doc = JSON.parse(read(f.policy));
		doc.spheres[0].settings = { extensions: ["../../new-kit"] };
		json(f.policy, doc);
		const bytes = read(f.policy);
		f.refuse(["undo", plan.id, "--yes"], /a still uses a folder/);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.existsSync(destination)).toBe(true);
	} finally { f.close(); }
});

test("Undo restores exact policy and absence when a bundle reference predates setup", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const doc = JSON.parse(read(f.policy));
		doc.spheres[0].bundles.push(destination);
		json(f.policy, doc);
		const bytes = read(f.policy);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		f.undo(plan);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.existsSync(destination)).toBe(false);
	} finally { f.close(); }
});

test("Put back checks a new live reference even if Apply never wrote its policy", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		expect(f.cli(["apply", plan.id, plan.effect, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const doc = JSON.parse(read(f.policy));
		doc.spheres[0].bundles.push(destination);
		json(f.policy, doc);
		const bytes = read(f.policy);
		f.refuse(["recover", plan.id, "put-back", "--yes"], /a still uses a folder/);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.statSync(destination).isDirectory()).toBe(true);
		expect(f.ok(["recover", plan.id]).actions).toContain("finish");
	} finally { f.close(); }
});

test("Undo checks a bundle alias against its target before Apply", () => {
	const f = fixture();
	try {
		const alias = f.rel("alias"), destination = f.rel("clients");
		fs.symlinkSync(f.b, alias);
		const doc = JSON.parse(read(f.policy));
		doc.spheres[0].bundles.push(alias);
		json(f.policy, doc);
		const plan = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		const bytes = read(f.policy);
		fs.unlinkSync(alias);
		fs.symlinkSync(destination, alias);
		f.refuse(["undo", plan.id, "--yes"], /a still uses a folder/);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.realpathSync(alias)).toBe(destination);
	} finally { f.close(); }
});

test("Undo refuses to remove a parent projects folder that a later sphere uses", () => {
	const f = fixture();
	try {
		const parent = f.rel("parent"), folder = path.join(parent, "projects");
		const plan = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
		f.ok(["apply", plan.id, plan.effect, "--yes"]);
		// A sphere added by hand: the journal has no later change, so the folder check itself must refuse.
		const policy = JSON.parse(read(f.policy));
		policy.spheres.push({ name: "later", projects_folder: parent });
		json(f.policy, policy);
		const bytes = read(f.policy);
		f.refuse(["undo", plan.id, "--yes"], /later still uses a folder/);
		expect(read(f.policy)).toBe(bytes);
		expect(fs.existsSync(folder)).toBe(true);
	} finally { f.close(); }
});

test("the policy lock does not claim the shared parent in the standalone setup journal", () => {
	for (const same of [false, true]) {
		const f = fixture();
		try {
			const parent = f.rel("parent"), folder = same ? parent : path.join(parent, "projects");
			f.env.XDG_CONFIG_HOME = path.join(parent, "config");
			const policy = path.join(f.env.XDG_CONFIG_HOME, "simul/spheres.json");
			const plan = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
			expect(fs.existsSync(parent)).toBe(false);
			f.ok(["apply", plan.id, plan.effect, "--yes"]);
			expect(fs.statSync(folder).isDirectory()).toBe(true);
			f.undo(plan);
			expect(fs.existsSync(folder)).toBe(same);
			expect(fs.existsSync(policy)).toBe(false);
			expect(fs.statSync(path.dirname(policy)).isDirectory()).toBe(true);
		} finally { f.close(); }
	}
});

for (const op of ["new-sphere", "break-link", "relink"]) {
	for (const boundary of ["pending", "intent:0", "prepared:0", "staged:0", "effect:0"]) {
		test(`${op} recovers through the policy replacement boundary ${boundary} and Undo restores exact bytes`, () => {
			const f = fixture();
			try {
				const dest = f.rel("client");
				fs.mkdirSync(dest);
				const doc = { version: 2, owner: "tools", lists: { one: { items: ["skill:private"] } },
					spheres: [{ ...f.spheres[0], template_id: "6a6beae6-a029-42a3-96f7-447ee7ffcfcc", deny: ["one"] }, f.spheres[1]],
					editors: { simul: { seeded: 1, based_on: {} } } };
				if (op !== "new-sphere") {
					const childId = "75ad5c43-ab50-4391-8ea1-88b03004d5a9";
					doc.spheres.push({ name: "client", template_id: childId, projects_folder: dest, bundles: [], deny: [] });
					Object.assign(doc.editors.simul.based_on, { client: { sphere: "a", template_id: doc.spheres[0].template_id, child_id: childId,
						...(op === "relink" && { detached: true }) } });
				}
				write(f.policy, JSON.stringify(prepareBasedOn(null, doc, "published")) + "\n");
				skill(f.a, "private");
				const bytes = read(f.policy);
				const draft = f.plan({ op, name: "client", destination: dest, template: "a", projects: [dest] });
				expect(read(f.policy)).toBe(bytes);
				expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, boundary).crash).toBe("SIGKILL");
				expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
				const effective = JSON.parse(read(f.policy));
				expect(effective.spheres.find(row => row.name === "client").deny).toEqual(["one"]);
				expect(effective.editors.simul.based_on.client?.sphere).toBe(op === "break-link" ? undefined : "a");
				f.compareDraft(draft);
				f.undo(draft);
				expect(read(f.policy)).toBe(bytes);
			} finally { f.close(); }
		});
	}
}

for (const point of ["pending", "intent:0", "prepared:0", "staged:0", "effect:0", "receipt:0", "done"]) {
	test(`A hand edit at the link publication boundary ${point} cannot inherit an unapproved replacement`, () => {
		const f = fixture();
		try {
			const id = "b6316fc5-e501-414e-9012-495c4d30887c";
			const child = f.rel("clients");
			fs.mkdirSync(child);
			const base = { version: 2, owner: "tools", lists: { Closed: { items: ["skill:global"] } },
				spheres: [f.spheres[0], { name: "clients", projects_folder: child, deny: ["Closed"] }],
				editors: { simul: { based_on: { clients: { sphere: "a", template_id: id } } } } };
			json(f.policy, base);
			const original = read(f.policy), use = f.plan({ op: "relink", name: "clients", template: "a" });
			expect(f.cli(["apply", use.id, use.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
			const interrupted = read(f.policy), hand = JSON.parse(interrupted);
			const published = ["effect:0", "receipt:0", "done"].includes(point);
			hand.spheres[0] = { ...f.spheres[0], deny: ["Closed"], settings: { replacement: true } };
			json(f.policy, hand);
			const bytes = read(f.policy), frozen = readSpheresFile(f.policy, f.root);
			if (!frozen.present) throw new Error("Missing policy");
			expect(frozen.links.clients.state).toBe("missing");
			expect(frozen.spheres.find(s => s.name === "clients")!.deny).toEqual(published ? [] : ["Closed"]);
			if (!published) f.refuse(["recover", use.id, "finish", "--yes"], /changed before publication/);
			else if (point === "effect:0") f.refuse(["recover", use.id, "finish", "--yes"], /Only some approved fields match/);
			else expect(f.ok(["recover", use.id, "finish", "--yes"]).phase).toBe("done");
			expect(read(f.policy)).toBe(bytes);
			write(f.policy, interrupted);
			expect(f.ok(["recover", use.id, "finish", "--yes"]).phase).toBe("done");
			f.undo(use);
			expect(read(f.policy)).toBe(original);
		} finally { f.close(); }
	});
}

test("The first sphere can recover before publication and Undo removes the new file", () => {
	const f = fixture();
	try {
		fs.unlinkSync(f.policy);
		fs.rmdirSync(path.dirname(f.policy));
		const draft = f.plan({ op: "new-sphere", name: "a", destination: f.aProject });
		expect(fs.existsSync(f.policy)).toBe(false);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		expect(fs.existsSync(f.policy)).toBe(false);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		const policy = JSON.parse(read(f.policy));
		expect(policy.spheres).toEqual([expect.objectContaining({ name: "a", projects_folder: "~/ap" })]);
		expect(policy.editors.simul.sphere_creations[policy.spheres[0].template_id]).toBe(true);
		f.undo(draft);
		expect(fs.existsSync(f.policy)).toBe(false);
	} finally { f.close(); }
});

test.each(["intent", "prepared"])("Finish cannot claim a matching description an editor saved after %s", point => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item", "Original");
		const draft = f.plan({ op: "edit", path: file, fields: { description: "Matching edit" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `${point}:0`).crash).toBe("SIGKILL");
		const saved = read(file).replace("description: Original", 'description: "Matching edit"');
		write(file, saved);
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		f.refuse(["undo", draft.id, "--yes"], /not ready for Undo/);
		expect(f.ok(["recover", draft.id, "keep", "--yes"]).phase).toBe("kept");
		expect(f.ok(["history"]).entries).toEqual([]);
		expect(read(file)).toBe(saved);
	} finally { f.close(); }
});

test("A save between field staging and publish does not overwrite either writer", () => {
	for (const key of ["other", "description"]) {
		const f = fixture();
		try {
			f.grant(f.a);
			const file = skill(f.a, "item"), p = f.plan({ op: "edit", path: file, fields: { description: "Kit text" } });
			expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
			fs.renameSync(write(`${file}.editor`, read(file).replace(new RegExp(`^${key}:.*$`, "m"), `${key}: Other text`)), file);
			if (key === "other") {
				f.ok(["recover", p.id, "--yes"]);
				expect(read(file)).toContain('description: "Kit text"');
				expect(read(file)).toContain("other: Other text");
			} else {
				f.refuse(["recover", p.id, "--yes"], /description changed/);
				expect(read(file)).toContain("description: Other text");
			}
		} finally { f.close(); }
	}
});

const volume = process.env.SIMUL_KIT_TEST_OTHER_VOLUME ?? (process.platform === "linux" && fs.existsSync("/dev/shm") ? "/dev/shm" : "");
test.skipIf(!volume)("cross-volume copy, publish and source retirement recover and Undo by destination identity", () => {
	for (const index of [0, 1, 2]) {
		const f = fixture();
		const dest = fs.realpathSync(fs.mkdtempSync(path.join(volume, "kit-tmp-")));
		try {
			expect(fs.statSync(dest).dev).not.toBe(fs.statSync(f.a).dev);
			f.grant(f.a); f.grant(dest);
			fs.mkdirSync(path.join(dest, "skills"));
			json(f.policy, { version: 2, owner: "tools", spheres: [f.spheres[0], { ...f.spheres[1], bundles: [dest] }], lists: {} });
			const file = skill(f.a, "item"), asset = write(path.join(path.dirname(file), "asset"), "other file");
			fs.chmodSync(asset, 0o640);
			const p = f.plan({ op: "move", path: file, destination: dest });
			expect(p.steps.map(step => step.type)).toEqual(["copy", "publish", "retire"]);
			expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, `effect:${index}`).crash).toBe("SIGKILL");
			f.ok(["recover", p.id, "--yes"]);
			f.compareDraft(p);
			expect(read(path.join(dest, "skills/item/asset"))).toBe("other file");
			expect(fs.existsSync(file)).toBe(false);
			f.undo(p);
			expect(fs.statSync(asset).mode & 0o777).toBe(0o640);
			expect(read(asset)).toBe("other file");
			expect(fs.existsSync(path.join(dest, "skills/item"))).toBe(false);
		} finally { fs.rmSync(dest, { recursive: true, force: true }); f.close(); }
	}
});

test("recover marks a journal that is gone as missing so the page can release it", () => {
	const f = fixture();
	try {
		const id = "00000000-0000-4000-8000-000000000000";
		const result = f.cli(["recover", id]);
		expect(result).toMatchObject({ status: 1, reply: { missing: true, refused: `No Kit operation with ID ${id} exists on this host` } });
		expect(result.reply?.phase).toBeUndefined();
	} finally { f.close(); }
});

test("recover does not call the requested journal missing when only its linked Undo is gone", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const p = f.plan({ op: "edit", path: skill(f.a, "item"), fields: { description: "Edited" } });
		f.apply(p);
		const file = f.rel("state", "simul", "kit-journal", `${p.id}.json`);
		json(file, { ...JSON.parse(read(file)), undo: "00000000-0000-4000-8000-000000000001" });
		fs.chmodSync(file, 0o600);
		const result = f.cli(["recover", p.id]);
		expect(result.reply?.refused).toContain("00000000-0000-4000-8000-000000000001");
		expect(result.reply?.missing).toBeUndefined();
	} finally { f.close(); }
});

for (const kind of ["a patch", "a new file"]) test(`Finish still works after a second death while it writes ${kind}`, () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item"), mcp = json(path.join(f.a, "mcp.json"), { mcpServers: { item: { command: "true" } } });
		const draft = f.plan(kind === "a patch" ? { op: "edit", path: file, fields: { description: "Kit value" } } : { op: "delete", path: mcp, name: "item", kind: "mcp" });
		const i = draft.steps.findIndex(step => step.type === (kind === "a patch" ? "patch" : "file"));
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `staged:${i}`).crash).toBe("SIGKILL");
		expect(f.cli(["recover", draft.id, "finish", "--yes"], undefined, `scratch-allocated:${i}`).crash).toBe("SIGKILL");
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(f.undo(draft).phase).toBe("done");
	} finally { f.close(); }
}, 120_000);

test("Keep puts no MCP server in the Trash that the change never took out", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const server = (arg: string) => ({ mcpServers: { one: { command: "/bin/sh", args: [arg] } } });
		const from = json(path.join(f.a, "mcp.json"), server("first"));
		const draft = f.plan({ op: "move", path: from, name: "one", kind: "mcp", destination: f.b });
		const i = draft.steps.findIndex(step => step.type === "patch");
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${i}`).crash).toBe("SIGKILL");
		json(from, server("edited"));
		const kept = f.ok(["recover", draft.id, "keep", "--yes"]) as unknown as { phase: string; kept?: string[] };
		expect(kept.phase).toBe("kept");
		expect(kept.kept).toBeUndefined();
		expect(fs.readdirSync(f.rel(".Trash"))).toEqual([]);
	} finally { f.close(); }
}, 120_000);

test("Keep ends a Replace when the Trash takes nothing, and names the journal that holds the server", () => {
	const f = fixture();
	try {
		const server = (arg: string) => ({ mcpServers: { one: { command: "/bin/sh", args: [arg] } } });
		const shelf = json(path.join(f.shelf, "mcp.json"), server("SHELF"));
		json(path.join(f.b, "mcp.json"), server("REPLACED"));
		f.grant(f.b);
		const draft = f.plan({ op: "replace", path: shelf, name: "one", kind: "mcp", destination: f.b });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "intent:1").crash).toBe("SIGKILL");
		// A file where each platform's Trash folder goes.
		fs.rmSync(f.rel(".Trash"), { recursive: true });
		write(f.rel(".Trash"), "");
		write(f.rel("data/Trash"), "");
		const kept = f.ok(["recover", draft.id, "keep", "--yes"]) as unknown as { phase: string; kept: string[] };
		expect(kept.phase).toBe("kept");
		expect(kept.kept).toEqual([f.rel("state/simul/kit-journal", `${draft.id}.json`)]);
		expect(read(kept.kept[0])).toContain("REPLACED");
	} finally { f.close(); }
}, 120_000);

for (const choice of ["put-back", "keep"]) test(`${choice} after an interrupted Replace from the Shelf does not lose the replaced server`, () => {
	const f = fixture();
	try {
		const server = (arg: string) => ({ mcpServers: { one: { command: "/bin/sh", args: [arg] } } });
		const shelf = json(path.join(f.shelf, "mcp.json"), server("SHELF")), live = json(path.join(f.b, "mcp.json"), server("REPLACED"));
		f.grant(f.b);
		const draft = f.plan({ op: "replace", path: shelf, name: "one", kind: "mcp", destination: f.b });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "intent:1").crash).toBe("SIGKILL");
		// An edit of the second file before the user recovers: Finish can no longer run.
		json(shelf, server("EDITED"));
		if (choice === "put-back") {
			expect(f.ok(["recover", draft.id]).actions).toContain("put-back");
			f.ok(["recover", draft.id, "put-back", "--yes"]);
			expect(read(live)).toContain("REPLACED");
		} else {
			const kept = f.ok(["recover", draft.id, "keep", "--yes"]) as unknown as { phase: string; kept: string[] };
			expect(kept.phase).toBe("kept");
			expect(kept.kept).toHaveLength(1);
			expect(JSON.parse(read(kept.kept[0])).mcpServers.one.args).toEqual(["REPLACED"]);
		}
	} finally { f.close(); }
}, 120_000);

test("Keep removes the scratch file of an interrupted edit", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item"), draft = f.plan({ op: "edit", path: file, fields: { description: "Kit value" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		f.ok(["recover", draft.id, "keep", "--yes"]);
		expect(fs.readdirSync(path.dirname(file))).toEqual(["SKILL.md"]);
	} finally { f.close(); }
}, 120_000);

test("Keep ends a change whose item folder is now a file, and names what it could not reach", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item"), draft = f.plan({ op: "edit", path: file, fields: { description: "Kit value" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		fs.rmSync(path.dirname(file), { recursive: true });
		write(path.dirname(file), "not a folder");
		const kept = f.ok(["recover", draft.id, "keep", "--yes"]) as unknown as { phase: string; kept: string[] };
		expect(kept.phase).toBe("kept");
		expect(kept.kept).toEqual([expect.stringContaining(".kit-write-")]);
	} finally { f.close(); }
}, 120_000);
