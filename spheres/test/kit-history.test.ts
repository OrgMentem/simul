import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, read, skill } from "./kit-engine-fixture";

import type { Fixture, HistoryRow } from "./kit-engine-fixture";

function history(f: Fixture): HistoryRow[] {
	const reply = f.ok(["history"]);
	expect(reply.entries).toBeArray();
	return reply.entries!;
}

/** Every file, folder mode and link below the fixture, without the journal, caches and lock files. */
function snapshot(f: Fixture) {
	const out: Record<string, string> = {};
	const visit = (dir: string) => {
		for (const name of fs.readdirSync(dir).sort()) {
			const file = path.join(dir, name), at = path.relative(f.root, file), info = fs.lstatSync(file);
			if (at === "state" || at === "cache" || name.endsWith(".lock")) continue;
			if (info.isSymbolicLink()) out[at] = `link ${fs.readlinkSync(file)}`;
			else if (info.isDirectory()) { out[at] = `dir ${info.mode & 0o777}`; visit(file); }
			else out[at] = `file ${info.mode & 0o777} ${fs.readFileSync(file, "utf8")}`;
		}
	};
	visit(f.root);
	return out;
}

function edit(f: Fixture, file: string, description: string) {
	const draft = f.plan({ op: "edit", path: file, fields: { description } });
	f.apply(draft);
	return draft;
}

test("An older change that no later one touched is undone exactly, and the newer change stays", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		const before = snapshot(f);
		const older = edit(f, first, "First edit");
		const newer = edit(f, second, "Second edit");
		const changed = read(second);
		expect(history(f).map(row => [row.id, row.name, row.blocked])).toEqual([[newer.id, "second", undefined], [older.id, "first", undefined]]);
		f.undo(older);
		expect(read(second)).toBe(changed);
		expect({ ...snapshot(f), "a/skills/second/SKILL.md": before["a/skills/second/SKILL.md"] }).toEqual(before);
		expect(history(f).map(row => row.id)).toEqual([newer.id]);
		f.undo(newer);
		expect(snapshot(f)).toEqual(before);
	} finally { f.close(); }
});

test("A later change to the same file blocks the older Undo and nothing changes", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "first");
		const older = edit(f, file, "First edit");
		const newer = edit(f, file, "Second edit");
		const after = snapshot(f);
		const rows = history(f);
		expect(rows[1]).toMatchObject({ id: older.id, blocked: "later", by: { id: newer.id, op: "edit", name: "first" } });
		f.refuse(["undo", older.id, "--yes"], /Changed again by edit · first/);
		expect(snapshot(f)).toEqual(after);
		// Once the newer change is undone, the older one is open again.
		f.undo(newer);
		expect(history(f)).toEqual([expect.objectContaining({ id: older.id })]);
		expect(history(f)[0].blocked).toBeUndefined();
		f.undo(older);
		expect(read(file)).toContain("A short description");
	} finally { f.close(); }
});

test("Denies of two items in one sphere share a list; denies in two spheres do not", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.b, "second");
		const pristine = read(f.policy);
		const inA = f.plan({ op: "deny", path: first, spheres: ["a"] });
		f.apply(inA);
		const inB = f.plan({ op: "deny", path: second, spheres: ["b"] });
		f.apply(inB);
		const both = read(f.policy);
		// The same deny in b alone, on the untouched file, is what Undo of the older one must leave.
		f.undo(inA);
		const rest = read(f.policy);
		f.undo(inB);
		expect(read(f.policy)).toBe(pristine);
		const alone = f.plan({ op: "deny", path: second, spheres: ["b"] });
		f.apply(alone);
		expect(read(f.policy)).toBe(rest);
		expect(rest).not.toBe(both);
		// Two items of one sphere edit one list, so the older deny is blocked.
		const other = f.plan({ op: "deny", path: skill(f.b, "third"), spheres: ["b"] });
		f.apply(other);
		const listed = read(f.policy);
		f.refuse(["undo", alone.id, "--yes"], /Changed again by deny · third/);
		expect(read(f.policy)).toBe(listed);
	} finally { f.close(); }
});

test("A hand edit after the change blocks an older Undo and an exact one, and nothing changes", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		const older = edit(f, first, "First edit");
		const hand = read(first) + "A line by hand\n";
		fs.writeFileSync(first, hand);
		// The newest change still keeps hand edits outside its fields; an exact Undo does not.
		f.refuse(["undo", older.id, "--if-exact", "--yes"], /Changed on disk/);
		expect(read(first)).toBe(hand);
		edit(f, second, "Second edit");
		expect(history(f)[1]).toMatchObject({ id: older.id, blocked: "changed" });
		const after = snapshot(f);
		f.refuse(["undo", older.id, "--yes"], /Changed on disk/);
		expect(snapshot(f)).toEqual(after);
	} finally { f.close(); }
});

test("An exact Undo of an unchanged disk runs, and a second one has nothing left to undo", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "first"), before = snapshot(f);
		const draft = edit(f, file, "First edit");
		expect(f.ok(["undo", draft.id, "--if-exact", "--yes"]).phase).toBe("done");
		expect(snapshot(f)).toEqual(before);
		expect(f.ok(["undo", draft.id, "--if-exact", "--yes"]).phase).toBe("undone");
		expect(history(f)).toEqual([]);
	} finally { f.close(); }
});

test("A deleted skill whose Trash copy is gone is not offered, and an older delete still is", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second"), before = snapshot(f);
		const older = f.plan({ op: "delete", path: first });
		f.apply(older);
		const newer = f.plan({ op: "delete", path: second });
		f.apply(newer);
		const trash = newer.steps.find(step => step.type === "move")!.paths[1];
		expect(history(f).map(row => row.id)).toEqual([newer.id, older.id]);
		fs.rmSync(trash, { recursive: true });
		expect(history(f).map(row => [row.id, row.blocked])).toEqual([[older.id, undefined]]);
		f.undo(older);
		expect(read(first)).toBe(before["a/skills/first/SKILL.md"].replace(/^file \d+ /, ""));
		expect(fs.existsSync(second)).toBe(false);
	} finally { f.close(); }
});

test("A kept change is closed: history does not offer it and its Undo refuses", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "first");
		const draft = edit(f, file, "First edit");
		f.ok(["done", draft.id, "--yes"]);
		expect(history(f)).toEqual([]);
		f.refuse(["undo", draft.id, "--yes"], /not ready for Undo/);
		expect(read(file)).toContain("First edit");
	} finally { f.close(); }
});
