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

function server(bundle: string) {
	return { path: write(path.join(bundle, "mcp.json"), MCP), name: "sentry", kind: "mcp" };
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
		server(f.a),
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

test.each(["current", "legacy"])("A %s Undo keeps an empty MCP file that another writer created before Finish", version => {
	const { f } = home();
	try {
		const draft = f.plan({ op: "move", ...server(f.a), destination: f.b });
		const dest = path.join(f.b, "mcp.json"), original = '{"mcpServers":{}}';
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "intent:0").crash).toBe("SIGKILL");
		write(dest, original);
		f.ok(["recover", draft.id, "finish", "--yes"]);
		expect(read(dest)).toContain("sentry");
		if (version === "legacy") {
			const file = f.rel("state/simul/kit-journal", `${draft.id}.json`), receipt = JSON.parse(read(file));
			receipt.inverse[0].remove = true;
			write(file, JSON.stringify(receipt));
		}
		f.undo(draft);
		expect(read(dest)).toBe(original);
	} finally { f.close(); }
});

test("Finish of an MCP move checks legacy scratch bytes before replacing the stage", () => {
	const { f } = home();
	try {
		const entry = server(f.a), draft = f.plan({ op: "move", ...entry, destination: f.b });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "scratch-written:0").crash).toBe("SIGKILL");
		const file = f.rel("state/simul/kit-journal", `${draft.id}.json`), journal = JSON.parse(read(file));
		delete journal.plan.steps[0].scratch.digest;
		write(file, JSON.stringify(journal));
		const temp = path.join(f.b, `.kit-write-${draft.id}-0`), copy = read(temp);
		write(temp, "other contents");
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(read(temp)).toBe("other contents");
		expect(read(entry.path)).toBe(MCP);
		write(temp, copy);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(path.join(f.b, "mcp.json"))).toBe(copy);
	} finally { f.close(); }
});

test("Finish of an MCP move survives a second crash after discarding its verified stage", () => {
	const { f } = home();
	try {
		const entry = server(f.a), draft = f.plan({ op: "move", ...entry, destination: f.b });
		const dest = path.join(f.b, "mcp.json"), temp = path.join(f.b, `.kit-write-${draft.id}-0`);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		const copy = read(temp);
		expect(f.cli(["recover", draft.id, "finish", "--yes"], undefined, "scratch-discarded:0").crash).toBe("SIGKILL");
		expect(fs.existsSync(temp)).toBe(false);
		expect(fs.existsSync(dest)).toBe(false);
		expect(read(entry.path)).toBe(MCP);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(dest)).toBe(copy);
		expect(Bun.JSONC.parse(read(entry.path)).mcpServers.sentry).toBeUndefined();
		f.undo(draft);
		expect(fs.existsSync(dest)).toBe(false);
		expect(read(entry.path)).toBe(MCP);
	} finally { f.close(); }
});

test.each(["edited", "replaced"])("Finish preserves an MCP stage %s after the discard decision", change => {
	const { f } = home();
	try {
		const entry = server(f.a), draft = f.plan({ op: "move", ...entry, destination: f.b });
		const temp = path.join(f.b, `.kit-write-${draft.id}-0`);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		expect(f.cli(["recover", draft.id, "finish", "--yes"], undefined, "scratch-discarding:0").crash).toBe("SIGKILL");
		if (change === "edited") write(temp, "new contents");
		else fs.renameSync(write(f.rel("other"), read(temp)), temp);
		const saved = read(temp);
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(f.ok(["recover", draft.id, "keep", "--yes"]).kept).toEqual([temp]);
		expect(read(temp)).toBe(saved);
		expect(read(entry.path)).toBe(MCP);
		expect(fs.existsSync(path.join(f.b, "mcp.json"))).toBe(false);
	} finally { f.close(); }
});

test("Undo does not delete a later comment from an MCP file it created", () => {
	const { f } = home();
	try {
		const draft = f.plan({ op: "move", ...server(f.a), destination: f.b });
		f.apply(draft);
		const dest = path.join(f.b, "mcp.json");
		write(dest, `// kept by the owner\n${read(dest)}`);
		f.undo(draft);
		expect(read(dest)).toContain("// kept by the owner");
		expect(Bun.JSONC.parse(read(dest))).toEqual({ mcpServers: {} });
	} finally { f.close(); }
});

test("Undo refuses the whole move when a later server still needs the Shelf folder", () => {
	const { f, roots } = home();
	try {
		const draft = f.plan({ op: "remove", ...server(f.a) });
		f.apply(draft);
		const shelved = path.join(f.shelf, "mcp.json");
		const config = JSON.parse(read(shelved));
		config.mcpServers.other = { command: "other" };
		write(shelved, JSON.stringify(config));
		const saved = manifest(roots);
		f.refuse(["undo", draft.id, "--yes"], /Changed on disk/);
		expect(manifest(roots)).toEqual(saved);
		expect(f.ok(["recover", draft.id]).undo).toBeNull();
	} finally { f.close(); }
});

test("Undo checks that the second MCP file can be edited before restoring the first", () => {
	const { f } = home();
	try {
		const dest = write(path.join(f.b, "mcp.json"), '{"mcpServers":{"other":{"command":"kept"}}}');
		const entry = server(f.a), draft = f.plan({ op: "move", ...entry, destination: f.b });
		f.apply(draft);
		const source = read(entry.path), moved = read(dest);
		write(dest, "{");
		expect(f.ok(["history"]).entries?.find(row => row.id === draft.id)?.blocked).toBe("changed");
		const duplicate = moved.replace('"other":', '"other":{"command":"also kept"},"other":');
		write(dest, duplicate);
		f.refuse(["undo", draft.id, "--yes"], /More than one MCP field is named other/);
		expect(read(entry.path)).toBe(source);
		expect(read(dest)).toBe(duplicate);
		expect(f.ok(["recover", draft.id]).undo).toBeNull();
	} finally { f.close(); }
});

test("Finish of Undo leaves an identical MCP file recreated after unlink", () => {
	const { f } = home();
	try {
		const draft = f.plan({ op: "move", ...server(f.a), destination: f.b });
		f.apply(draft);
		const dest = path.join(f.b, "mcp.json"), contents = read(dest);
		// Reserve the replacement inode before Undo unlinks the file.
		const replacement = write(f.rel("another.json"), contents);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "effect:1").crash).toBe("SIGKILL");
		expect(fs.existsSync(dest)).toBe(false);
		fs.renameSync(replacement, dest);
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(read(dest)).toBe(contents);
	} finally { f.close(); }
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
