import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, manifest, read, skill, write } from "./kit-engine-fixture";

// Delete and a move apply at once with Undo as the only protection: these tests pin that Undo restores every file
// exactly (type, mode, bytes, link target) in every place Kit reads.

const MCP = `{
  // Servers for a
  "mcpServers": {
    /* stays first */
    "alpha": { "command": "npx" },
    // the one that goes
    "sentry": {
      "command": "npx",
      "args": ["-y", "sentry"] // pinned
    },
    "github": {"command":"gh"}
  },
  "other": [1, 2,   3]
}
`;

/** A skill folder with nested files, an executable and a private folder. */
function fullSkill(bundle: string, name: string) {
	const file = skill(bundle, name);
	const dir = path.dirname(file);
	fs.chmodSync(write(path.join(dir, "scripts/deep/run.sh"), "#!/bin/sh\necho hi\n"), 0o755);
	fs.chmodSync(write(path.join(dir, "data/private.bin"), "\0\x01\x02"), 0o600);
	fs.chmodSync(path.join(dir, "data"), 0o700);
	return file;
}

function home() {
	const f = fixture();
	f.grant(f.a);
	f.grant(f.b);
	const learned = f.rel("omp/managed-skills");
	const roots = [f.a, f.b, f.shelf, f.rel("omp"), f.policy];
	const items = () => [
		{ path: fullSkill(f.a, "nested"), name: "nested", kind: "skill" },
		{ path: write(path.join(f.a, "rules/quiet.md"), "---\ndescription: Quiet\n---\nBe quiet.\n"), name: "quiet", kind: "rule" },
		{ path: write(path.join(f.a, "agents/helper.md"), "---\nname: helper\ndescription: Helps\n---\nHelp.\n"), name: "helper", kind: "agent" },
		{ path: write(path.join(f.a, "mcp.json"), MCP), name: "sentry", kind: "mcp" },
	];
	return { f, learned, roots, items };
}

test("a mixed batch Delete and a single MCP Delete have no surprise, and Undo restores every file exactly", () => {
	const { f, roots, items } = home();
	try {
		const picked = items();
		fs.chmodSync(picked[1].path, 0o640);
		const before = manifest(roots);
		const draft = f.plan({ op: "delete", items: picked });
		expect(draft.surprises).toEqual([]);
		expect(draft.loses).toEqual([{ sphere: "a", items: 4 }]);
		f.apply(draft);
		expect(fs.existsSync(path.dirname(picked[0].path))).toBe(false);
		expect(read(picked[3].path)).not.toContain("sentry");
		f.undo(draft);
		expect(manifest(roots)).toEqual(before);
		const one = f.plan({ op: "delete", ...picked[3] });
		expect(one.surprises).toEqual([]);
		f.apply(one);
		f.undo(one);
		expect(manifest(roots)).toEqual(before);
	} finally { f.close(); }
});

test("a mixed batch Move has no surprise, and Undo restores every file exactly, with and without a file at the target", () => {
	for (const target of [undefined, '{\n  // b keeps its own\n  "mcpServers": { "own": { "command": "x" } }\n}\n']) {
		const { f, roots, items } = home();
		try {
			const picked = items();
			if (target) write(path.join(f.b, "mcp.json"), target);
			const before = manifest(roots);
			const draft = f.plan({ op: "move", items: picked, destination: f.b });
			expect(draft.surprises).toEqual([]);
			expect(draft.loses).toEqual([{ sphere: "a", items: 4 }]);
			f.apply(draft);
			expect(fs.existsSync(path.join(f.b, "skills/nested/scripts/deep/run.sh"))).toBe(true);
			f.undo(draft);
			expect(manifest(roots)).toEqual(before);
		} finally { f.close(); }
	}
});

test("a learned skill filed to a sphere has no surprise, names who loses it, and Undo restores it exactly", () => {
	const { f, learned, roots } = home();
	try {
		const file = write(path.join(learned, "csv/SKILL.md"), "---\nname: csv\ndescription: Tidy CSV\nx-omp-provenance:\n  projects: []\n---\nBody\n");
		fs.chmodSync(write(path.join(learned, "csv/clean.py"), "print(1)\n"), 0o755);
		// b's own bundle, where a learned skill is filed.
		fs.mkdirSync(path.join(f.bProject, ".agents"));
		f.grant(path.join(f.bProject, ".agents"));
		const own = [...roots, path.join(f.bProject, ".agents")];
		const before = manifest(own);
		const draft = f.plan({ op: "file-in", name: "csv", learnedSphere: "b" });
		expect(draft.surprises).toEqual([]);
		expect(draft.loses).toEqual([{ sphere: "a", items: 1 }]);
		f.apply(draft);
		expect(fs.existsSync(file)).toBe(false);
		f.undo(draft);
		expect(manifest(own)).toEqual(before);
		// Move to a bundle, the other way out of Learned.
		const move = f.plan({ op: "move", path: file, name: "csv", kind: "skill", destination: f.a });
		expect(move.surprises).toEqual([]);
		f.apply(move);
		f.undo(move);
		expect(manifest(own)).toEqual(before);
	} finally { f.close(); }
});

test("a skill folder that is a link or holds one, alone or in a batch, is refused and changes nothing", () => {
	const { f, roots, items } = home();
	try {
		const picked = items();
		const real = skill(f.rel("elsewhere"), "linked");
		fs.symlinkSync(path.dirname(real), path.join(f.a, "skills/linked"));
		const link = { path: path.join(f.a, "skills/linked/SKILL.md"), name: "linked", kind: "skill" };
		const holds = { path: skill(f.a, "holds"), name: "holds", kind: "skill" };
		fs.symlinkSync("SKILL.md", path.join(path.dirname(holds.path), "alias"));
		const before = manifest([...roots, f.rel("elsewhere")]);
		for (const item of [link, holds]) {
			f.refuse(["plan", "-"], /link|managed elsewhere|owner/i, { op: "delete", ...item });
			f.refuse(["plan", "-"], /link|managed elsewhere|owner/i, { op: "delete", items: [picked[0], item] });
		}
		expect(manifest([...roots, f.rel("elsewhere")])).toEqual(before);
	} finally { f.close(); }
});

test("after the Trash is emptied Undo refuses and changes nothing, for a skill folder and for an MCP entry", () => {
	const { f, roots, items } = home();
	try {
		const picked = items();
		const draft = f.plan({ op: "delete", items: picked });
		f.apply(draft);
		const after = manifest(roots);
		for (const name of fs.readdirSync(f.rel(".Trash"))) fs.rmSync(f.rel(".Trash", name), { recursive: true, force: true });
		f.refuse(["undo", draft.id, "--yes"], /The Trash no longer holds/);
		expect(manifest(roots)).toEqual(after);
		const one = f.plan({ op: "delete", path: path.join(f.a, "mcp.json"), name: "alpha", kind: "mcp" });
		f.apply(one);
		const emptied = manifest(roots);
		for (const name of fs.readdirSync(f.rel(".Trash"))) fs.rmSync(f.rel(".Trash", name), { recursive: true, force: true });
		f.refuse(["undo", one.id, "--yes"], /The Trash no longer holds/);
		expect(manifest(roots)).toEqual(emptied);
	} finally { f.close(); }
});

test("in a Kit folder with Git, Delete and its Undo leave the files and the work tree as they were", () => {
	const f = fixture();
	try {
		const setup = f.plan({ op: "setup-folder" });
		f.apply(setup);
		const kit = f.rel("config/simul/kit"), bundle = path.join(kit, "bundles/team");
		f.grant(kit);
		f.apply(f.plan({ op: "new-bundle", name: "team", spheres: ["a"] }));
		fullSkill(bundle, "nested");
		const git = (...args: string[]) => Bun.spawnSync(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-C", kit, ...args], { env: f.env }).stdout.toString();
		f.ok(["git", "init", "--yes"]);
		git("add", "-A");
		git("commit", "-m", "Team skill");
		const roots = [bundle, f.policy];
		const before = manifest(roots), status = git("status", "--porcelain");
		const draft = f.plan({ op: "delete", path: path.join(bundle, "skills/nested/SKILL.md"), name: "nested", kind: "skill" });
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		f.undo(draft);
		expect(manifest(roots)).toEqual(before);
		expect(git("status", "--porcelain")).toBe(status);
	} finally { f.close(); }
});
