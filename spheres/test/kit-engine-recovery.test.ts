import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";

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
