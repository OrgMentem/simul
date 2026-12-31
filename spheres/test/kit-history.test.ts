import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { adopt, layout } from "./kit-folder-fixture";
import { sourceFixture, type SourceDraft } from "./kit-source-fixture";
import { fileURLToPath } from "node:url";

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

const named = (row: HistoryRow) => row.draft.selection?.[0]?.name;

/** The spheres file with one more list member taken out of its text, to compare bytes. */
const without = (text: string, member: string) => text.replace(new RegExp(`\\n[ \\t]*"${member}",?`), "").replace(/,(\s*\])/g, "$1");

function lists(f: { policy: string }) {
	const policy = JSON.parse(read(f.policy)) as { lists: Record<string, { items: string[] }>; spheres: { name: string; deny?: string[] }[] };
	return { items: Object.fromEntries(Object.entries(policy.lists).map(([name, list]) => [name, list.items])),
		deny: Object.fromEntries(policy.spheres.map(sphere => [sphere.name, sphere.deny ?? []])) };
}

function deny(f: Fixture, path: string, sphere: string) {
	const draft = f.plan({ op: "deny", path, spheres: [sphere] });
	f.apply(draft);
	return draft;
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
		expect(history(f).map(row => [row.id, named(row), row.blocked])).toEqual([[newer.id, "second", undefined], [older.id, "first", undefined]]);
		f.undo(older);
		expect(read(second)).toBe(changed);
		expect({ ...snapshot(f), "a/skills/second/SKILL.md": before["a/skills/second/SKILL.md"] }).toEqual(before);
		expect(history(f).map(row => row.id)).toEqual([newer.id]);
		f.undo(newer);
		expect(snapshot(f)).toEqual(before);
	} finally { f.close(); }
});

test("A field edit and its Undo keep a byte order mark, extended attributes and an access list", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "first"), servers = path.join(f.a, ".mcp.json");
		write(file, `\uFEFF${read(file).replaceAll("\n", "\r\n")}`);
		write(servers, '\uFEFF{\n  "mcpServers": { "one": { "command": "run" } }\n}\n');
		const run = (...argv: string[]) => {
			const p = Bun.spawnSync(argv, { stdout: "pipe", stderr: "pipe" });
			expect(p.exitCode).toBe(0);
			return p.stdout.toString();
		};
		const mac = process.platform === "darwin";
		if (mac) for (const target of [file, servers]) {
			run("/usr/bin/xattr", "-w", "user.kit-test", "kept", target);
			run("/bin/chmod", "+a", "everyone allow read", target);
		}
		const kept = () => mac ? [file, servers].map(target => [run("/usr/bin/xattr", "-p", "user.kit-test", target),
			run("/bin/ls", "-le", target).includes("everyone allow read")]) : [];
		const before = snapshot(f), attributes = kept();
		const skillEdit = edit(f, file, "Changed");
		const serverEdit = f.plan({ op: "edit", path: servers, name: "one", kind: "mcp", fields: { command: "other" } });
		f.apply(serverEdit);
		for (const changed of [file, servers]) expect(fs.readFileSync(changed).subarray(0, 3)).toEqual(Buffer.from([0xef, 0xbb, 0xbf]));
		expect(read(file)).toContain('description: "Changed"');
		expect(kept()).toEqual(attributes);
		f.undo(serverEdit);
		f.undo(skillEdit);
		expect(snapshot(f)).toEqual(before);
		expect(kept()).toEqual(attributes);
	} finally { f.close(); }
});

test("A spheres file with a byte order mark takes a new sphere, and Undo gives its bytes back", () => {
	const f = fixture();
	try {
		write(f.policy, `\uFEFF${read(f.policy)}`);
		const before = read(f.policy);
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		// The loaders refuse a byte order mark, so the write leaves none.
		expect(JSON.parse(read(f.policy)).spheres.map((sphere: { name: string }) => sphere.name)).toContain("clients");
		f.undo(draft);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test.skipIf(process.platform !== "darwin")("An access list that denies delete leaves no scratch file, and Finish runs without it", () => {
	const f = fixture();
	const chmod = (...argv: string[]) => expect(Bun.spawnSync(["/bin/chmod", ...argv]).exitCode).toBe(0);
	const file = skill(f.a, "first"), dir = path.dirname(file);
	const scratch = () => fs.readdirSync(dir).filter(name => name.startsWith(".kit-write-"));
	try {
		f.grant(f.a);
		chmod("+a", "everyone deny delete", file);
		const draft = f.plan({ op: "edit", path: file, fields: { description: "Changed" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"]).status).toBe(1);
		expect(scratch()).toEqual([]);
		// A death after the copy leaves the scratch file with the list: Finish removes it.
		chmod("-N", file);
		f.ok(["recover", draft.id, "finish", "--yes"]);
		chmod("+a", "everyone deny delete", file);
		const next = f.plan({ op: "edit", path: file, fields: { description: "Again" } });
		expect(f.cli(["apply", next.id, next.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		expect(scratch()).toHaveLength(1);
		chmod("-N", file);
		expect(f.ok(["recover", next.id, "finish", "--yes"]).phase).toBe("done");
		expect(scratch()).toEqual([]);
		expect(read(file)).toContain('description: "Again"');
	} finally {
		for (const name of [file, ...scratch().map(name => path.join(dir, name))]) Bun.spawnSync(["/bin/chmod", "-N", name]);
		f.close();
	}
});

test("A spheres file with a byte order mark and a key twice stays as it is", () => {
	const f = fixture();
	try {
		const text = `\uFEFF${read(f.policy).replace("{", '{ "note": 1, "note": 2,')}`;
		write(f.policy, text);
		f.refuse(["plan", "-"], /is there twice/, { op: "new-sphere", name: "clients", destination: f.rel("clients"), createFolder: true });
		expect(read(f.policy)).toBe(text);
	} finally { f.close(); }
});

test("Undo distinguishes a renamed sphere from two spheres with the same name", () => {
	const f = fixture();
	try {
		skill(f.a, "shared-notes");
		const attach = f.plan({ op: "attach-bundle", destination: f.a, spheres: ["b"] });
		f.apply(attach);
		const raw = JSON.parse(read(f.policy));
		raw.spheres[1].name = "renamed";
		json(f.policy, raw);
		const renamed = read(f.policy);
		f.refuse(["undo", attach.id, "--yes"], /sphere is missing or has a new name: b/);
		expect(read(f.policy)).toBe(renamed);
		raw.spheres[0].name = raw.spheres[1].name = "b";
		json(f.policy, raw);
		const duplicate = read(f.policy);
		f.refuse(["undo", attach.id, "--yes"], /sphere is not unique: b/);
		expect(read(f.policy)).toBe(duplicate);
	} finally { f.close(); }
});

test("Undo of Create checks the whole row and its ID before moving the projects folder", () => {
	const f = fixture();
	try {
		const destination = f.rel("clients");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination, createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const applied = read(f.policy), inode = fs.statSync(destination).ino;
		const check = (bytes: string, reason: RegExp) => {
			write(f.policy, bytes);
			f.refuse(["undo", draft.id, "--yes"], reason);
			expect(read(f.policy)).toBe(bytes);
			expect(fs.statSync(destination).ino).toBe(inode);
			expect(f.ok(["recover", draft.id]).undo).toBeNull();
		};
		const raw = JSON.parse(applied), created = raw.spheres.at(-1);
		created.name = "renamed";
		check(JSON.stringify(raw), /sphere is missing or has a new name: clients/);
		created.name = raw.spheres[0].name = "clients";
		check(JSON.stringify(raw), /sphere is not unique: clients/);
		raw.spheres[0].name = "a";
		raw.spheres[0].template_id = created.template_id;
		check(JSON.stringify(raw), /does not match this Create/);
		check(applied.replace("{", '{ "note": 1, "note": 2,'), /is there twice/);
	} finally { f.close(); }
});

test.each(["current", "legacy"])("A %s Undo cannot take a bundle from a replacement sphere with the same name", version => {
	const f = fixture();
	try {
		skill(f.a, "shared-notes");
		const create = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients") });
		f.ok(["apply", create.id, create.effect, "--yes"]);
		const attach = f.plan({ op: "attach-bundle", destination: f.a, spheres: ["clients"] });
		f.apply(attach);
		if (version === "legacy") {
			const file = f.rel("state/simul/kit-journal", `${attach.id}.json`), receipt = JSON.parse(read(file));
			delete receipt.inverse[0].policyGuard.sphereIds;
			json(file, receipt);
		}
		const raw = JSON.parse(read(f.policy));
		delete raw.spheres.at(-1).template_id;
		json(f.policy, raw);
		const saved = read(f.policy);
		expect(history(f).find(row => row.id === attach.id)?.blocked).toBe("changed");
		f.refuse(["undo", attach.id, "--yes"], /sphere clients.*ID/);
		expect(read(f.policy)).toBe(saved);
	} finally { f.close(); }
});

test.each(["intent:0", "prepared:0"])("Undo of Create keeps earlier choices and never claims a new choice after %s", point => {
	const f = fixture();
	try {
		const initial = JSON.parse(read(f.policy));
		initial.editors = { simul: { last: "b", source_skill_denies: { shared: { a: ["kept"], clients: ["old"] } } } };
		json(f.policy, initial);
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients") });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const raw = JSON.parse(read(f.policy)), editor = raw.editors.simul;
		editor.last = "clients";
		editor.source_skill_denies.shared.clients = ["new"];
		editor.source_skill_denies.own = { clients: ["one"] };
		json(f.policy, raw);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, point).crash).toBe("SIGKILL");
		editor["pattern-kept:clients"] = true;
		editor.source_skill_denies.shared.a.push("later");
		json(f.policy, raw);
		const saved = read(f.policy);
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(read(f.policy)).toBe(saved);
		delete editor["pattern-kept:clients"];
		editor["pattern-kept:a"] = true;
		json(f.policy, raw);
		expect(f.cli(["recover", draft.id, "finish", "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		const restored = JSON.parse(read(f.policy));
		expect(restored.editors.simul).toEqual({ last: "b", "pattern-kept:a": true,
			source_skill_denies: { shared: { a: ["kept", "later"], clients: ["old"] } } });
		restored.editors.simul.source_skill_denies.other = { clients: ["after publication"] };
		json(f.policy, restored);
		const later = read(f.policy);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(f.policy)).toBe(later);
	} finally { f.close(); }
});

test("Undo of Move to Kit accepts a rename that left the old pattern note in place", () => {
	const f = layout();
	try {
		const raw = JSON.parse(read(f.policy));
		raw.editors = { simul: { "pattern-kept:a": true, "pattern-kept:b": true } };
		json(f.policy, raw);
		const draft = adopt(f), before = JSON.parse(read(f.policy));
		f.applyPlan(draft);
		const renamed = JSON.parse(read(f.policy));
		before.spheres[0].name = renamed.spheres[0].name = renamed.editors.simul.adopted_bundles.a.sphere = "renamed";
		json(f.policy, renamed);
		f.undo(draft);
		expect(JSON.parse(read(f.policy))).toEqual(before);
		expect(fs.realpathSync(f.file)).toBe(f.file);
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
		expect(rows[1]).toMatchObject({ id: older.id, blocked: "later", by: { id: newer.id, op: "edit", draft: { selection: [{ name: "first" }] } } });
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

test("A renamed or duplicated holder of a deny is a sphere conflict, not a change to the list", () => {
	const f = fixture();
	try {
		const draft = deny(f, skill(f.a, "first"), "a");
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].name = "renamed";
		json(f.policy, raw);
		f.refuse(["undo", draft.id, "--yes"], /sphere is missing or has a new name: a/);
		raw.spheres[0].name = raw.spheres[1].name = "a";
		json(f.policy, raw);
		const edited = read(f.policy);
		f.refuse(["undo", draft.id, "--yes"], /sphere is not unique: a/);
		expect(read(f.policy)).toBe(edited);
	} finally { f.close(); }
});

test("Undo of Create leaves an ambiguous parent ID and both spheres alone", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", template: "a", name: "clients", destination: f.rel("clients") });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const raw = JSON.parse(read(f.policy));
		raw.spheres[1].template_id = raw.spheres[0].template_id;
		json(f.policy, raw);
		const edited = read(f.policy);
		f.refuse(["undo", draft.id, "--yes"], /sphere a.*unique ID/);
		expect(read(f.policy)).toBe(edited);
	} finally { f.close(); }
});

test("An old receipt without the pre-Create file cannot prove which choices to remove", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients") });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const journal = f.rel("state/simul/kit-journal", `${draft.id}.json`), saved = JSON.parse(read(journal));
		delete saved.inverse.find((step: { type: string }) => step.type === "patch").exact;
		json(journal, saved);
		const raw = JSON.parse(read(f.policy));
		raw.editors.simul["pattern-kept:clients"] = true;
		json(f.policy, raw);
		const edited = read(f.policy);
		f.refuse(["undo", draft.id, "--yes"], /cannot prove which sphere/);
		expect(read(f.policy)).toBe(edited);
	} finally { f.close(); }
});

test("Undo of a deny gives back the original spheres file bytes when nothing else changed", () => {
	const f = fixture();
	try {
		const compact = JSON.stringify(JSON.parse(read(f.policy)));
		write(f.policy, compact);
		const draft = deny(f, skill(f.a, "first"), "a");
		f.undo(draft);
		expect(read(f.policy)).toBe(compact);
	} finally { f.close(); }
});

test("Undoing the older of two denies in one sphere takes back only its own member", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		const older = deny(f, first, "a");
		deny(f, second, "a");
		const both = read(f.policy);
		expect(history(f).map(row => row.blocked)).toEqual([undefined, undefined]);
		f.undo(older);
		// Every other byte stays: the list the older deny made, and its attachment, hold the later member.
		expect(read(f.policy)).toBe(without(both, "skill:first"));
		expect(lists(f)).toEqual({ items: { "Off in a": ["skill:second"] }, deny: { a: ["Off in a"], b: [] } });
		expect(history(f).map(row => [named(row), row.blocked])).toEqual([["second", undefined]]);
		f.undo({ ...older, id: history(f)[0].id });
		expect(lists(f).items["Off in a"]).toEqual([]);
	} finally { f.close(); }
});

test("A later deny of the same item elsewhere leaves the older deny its Undo", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const first = skill(f.a, "first");
		json(f.policy, { version: 2, owner: "tools", lists: {},
			spheres: f.spheres.map(sphere => ({ ...sphere, bundles: [f.a] })) });
		const older = deny(f, first, "a");
		deny(f, first, "b");
		expect(history(f).map(row => row.blocked)).toEqual([undefined, undefined]);
		f.undo(older);
		expect(lists(f)).toEqual({ items: { "Off in b": ["skill:first"] }, deny: { a: [], b: ["Off in b"] } });
	} finally { f.close(); }
});

test("A later sphere deny leaves an older project deny its Undo, and stays itself", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const installed = path.join(f.env.PI_CODING_AGENT_DIR, "extensions/simul-spheres.ts");
		fs.mkdirSync(path.dirname(installed), { recursive: true });
		fs.symlinkSync(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"), installed);
		const first = skill(f.a, "first");
		fs.mkdirSync(`${f.root}/ap/x`);
		const older = f.plan({ op: "deny", path: first, inProjects: [`${f.root}/ap/x`] });
		f.apply(older);
		deny(f, first, "a");
		f.undo(older);
		const policy = JSON.parse(read(f.policy));
		expect(Object.keys(policy.lists)).toEqual(["Off in a"]);
		expect(policy.projects ?? {}).toEqual({});
		expect(lists(f).deny).toEqual({ a: ["Off in a"], b: [] });
	} finally { f.close(); }
});

test("An older deny stays refused when its sphere or a restriction got another list with the item", () => {
	for (const change of [
		(raw: { spheres: { deny?: string[] }[]; lists: Record<string, unknown> }) => {
			raw.lists.Also = { items: ["skill:first"] };
			raw.spheres[0].deny!.push("Also");
		},
		(raw: { spheres: { deny?: string[] }[]; lists: Record<string, unknown> }) => {
			raw.lists.Only = { restricted: true, items: ["skill:first"] };
		},
	]) {
		const f = fixture();
		try {
			f.grant(f.a);
			const older = deny(f, skill(f.a, "first"), "a");
			const raw = JSON.parse(read(f.policy));
			change(raw);
			json(f.policy, raw);
			const before = read(f.policy);
			expect(history(f)[0]).toMatchObject({ id: older.id, blocked: "changed" });
			f.refuse(["undo", older.id, "--yes"], /decide first changed/);
			expect(read(f.policy)).toBe(before);
		} finally { f.close(); }
	}
});

test("An older deny that only attached a list is refused once the list holds a later member", () => {
	// A: the sphere's own Off list, through the cell's Deny. B: a list that another sphere uses, through Other list.
	for (const list of ["Off in a", "Shared"]) {
		const f = fixture();
		try {
			f.grant(f.a);
			const first = skill(f.a, "first"), second = skill(f.a, "second");
			json(f.policy, { version: 2, owner: "tools", lists: { [list]: { items: ["skill:first"] } },
				spheres: f.spheres.map(sphere => sphere.name === "b" && list === "Shared" ? { ...sphere, deny: [list] } : sphere) });
			const request = (file: string) => list === "Shared" ? { op: "other-list", list, action: "add", path: file, spheres: ["a"] }
				: { op: "deny", path: file, spheres: ["a"] };
			const older = f.plan(request(first));
			f.apply(older);
			f.apply(f.plan(request(second)));
			const before = read(f.policy);
			expect(history(f)[1]).toMatchObject({ id: older.id, blocked: "changed" });
			f.refuse(["undo", older.id, "--yes"], /decide first changed/);
			expect(read(f.policy)).toBe(before);
		} finally { f.close(); }
	}
});

test("An older deny that only attached a list is refused when another list of the sphere keeps the item closed", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres,
			lists: { Shared: { items: ["skill:first"] }, L2: { items: ["skill:first"] } } });
		const older = f.plan({ op: "other-list", list: "Shared", action: "add", path: first, spheres: ["a"] });
		f.apply(older);
		f.apply(f.plan({ op: "other-list", list: "L2", action: "add", path: second, spheres: ["a"] }));
		const before = read(f.policy);
		f.refuse(["undo", older.id, "--yes"], /decide first changed/);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("Undoing an allow keeps a later deny in a sphere that the allow gave a list", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres.map(sphere => ({ ...sphere, deny: ["Shared"] })),
			lists: { Shared: { items: ["skill:first"] }, "Off in b": { items: ["skill:first"] } } });
		const allow = f.plan({ op: "allow", path: first, spheres: ["a"] });
		f.apply(allow);
		deny(f, second, "b");
		f.undo(allow);
		expect(lists(f)).toEqual({ items: { Shared: ["skill:first"], "Off in b": ["skill:first", "skill:second"] },
			deny: { a: ["Shared"], b: ["Shared", "Off in b"] } });
	} finally { f.close(); }
});

test("An older allow is undone while a later deny holds a list that it made", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres.map(sphere => ({ ...sphere, deny: ["Shared"] })),
			lists: { Shared: { items: ["skill:first"] } } });
		const allow = f.plan({ op: "allow", path: first, spheres: ["a"] });
		f.apply(allow);
		expect(lists(f).items).toEqual({ Shared: [], "Off in b": ["skill:first"] });
		deny(f, second, "b");
		const later = read(f.policy);
		expect(history(f)[1]).toMatchObject({ id: allow.id });
		expect(history(f)[1].blocked).toBeUndefined();
		f.undo(allow);
		expect(lists(f)).toEqual({ items: { Shared: ["skill:first"], "Off in b": ["skill:second"] }, deny: { a: ["Shared"], b: ["Shared", "Off in b"] } });
		expect(read(f.policy)).not.toBe(later);
	} finally { f.close(); }
});

test("An older deny is refused once its member, its list's flag or a pattern that matches it changed", () => {
	for (const [name, change] of [
		["restricted", (raw: { lists: Record<string, { items: string[]; restricted?: boolean }> }) => { raw.lists["Off in a"].restricted = true; }],
		["pattern", (raw: { lists: Record<string, { items: string[] }> }) => { raw.lists["Off in a"].items.push("skill:fir*"); }],
		["lifted", (raw: { lists: Record<string, { items: string[] }> }) => { raw.lists["Off in a"].items.shift(); }],
	] as const) {
		const f = fixture();
		try {
			f.grant(f.a);
			const older = deny(f, skill(f.a, "first"), "a");
			deny(f, skill(f.a, "second"), "a");
			const raw = JSON.parse(read(f.policy));
			change(raw);
			json(f.policy, raw);
			const bytes = read(f.policy);
			expect(history(f)[1].blocked, name).toBeDefined();
			f.refuse(["undo", older.id, "--yes"], /Changed|changed/);
			expect(read(f.policy)).toBe(bytes);
		} finally { f.close(); }
	}
	// Lifted by a later Kit change, the row names it.
	const g = fixture();
	try {
		g.grant(g.a);
		const file = skill(g.a, "first");
		const older = deny(g, file, "a");
		const lift = g.plan({ op: "lift", path: file, spheres: ["a"] });
		g.apply(lift);
		expect(history(g)[1]).toMatchObject({ id: older.id, blocked: "later", by: { id: lift.id, op: "lift" } });
		g.refuse(["undo", older.id, "--yes"], /Changed again by lift · first/);
	} finally { g.close(); }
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
		f.refuse(["undo", older.id, "--if-exact", "--yes"], /Something changed/);
		expect(read(first)).toBe(hand);
		edit(f, second, "Second edit");
		expect(history(f)[1]).toMatchObject({ id: older.id, blocked: "changed" });
		const after = snapshot(f);
		f.refuse(["undo", older.id, "--yes"], /Changed on disk/);
		expect(snapshot(f)).toEqual(after);
	} finally { f.close(); }
});

test("An exact Undo of an unchanged disk runs, and a second one refuses", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "first"), before = snapshot(f);
		const draft = edit(f, file, "First edit");
		expect(f.ok(["undo", draft.id, "--if-exact", "--yes"]).phase).toBe("done");
		expect(snapshot(f)).toEqual(before);
		// Another window can have undone it already: the gesture must plan again, not count this as done.
		expect(f.refuse(["undo", draft.id, "--if-exact", "--yes"], /not ready for Undo/).code).toBe("undo-refused");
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

test("A reverse gesture's Undo refuses once what decides loading changed; the Undo button does not", () => {
	for (const change of [
		(f: Fixture) => { skill(f.b, "moved"); },
		(f: Fixture) => { fs.chmodSync(write(f.rel("b/skills/other/run.sh"), "#!/bin/sh\n"), 0o755); },
		(f: Fixture) => { write(f.rel("omp/config.yml"), "disabledExtensions:\n  - skill:moved\n"); },
	]) {
		const f = fixture();
		try {
			f.grant(f.a);
			f.grant(f.b);
			skill(f.a, "other");
			const file = skill(f.b, "other"), moved = skill(f.a, "moved");
			const draft = f.plan({ op: "move", path: moved, destination: f.b });
			f.apply(draft);
			change(f);
			const after = snapshot(f);
			const refused = f.refuse(["undo", draft.id, "--if-exact", "--yes"], /Something changed|Changed/);
			expect(refused.code).toBe("undo-refused");
			expect(snapshot(f)).toEqual(after);
			expect(fs.existsSync(file)).toBe(true);
		} finally { f.close(); }
	}
});

test("Two incomplete source scans cannot authorize a reverse gesture, but explicit Undo still works", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		write(path.join(f.aProject, ".omp", "settings.json"), "{");
		const moved = skill(f.a, "moved");
		const draft = f.plan({ op: "move", path: moved, destination: f.b });
		f.apply(draft);
		expect(f.refuse(["undo", draft.id, "--if-exact", "--yes"], /Something changed/).code).toBe("undo-refused");
		expect(fs.existsSync(moved)).toBe(false);
		f.undo(draft);
		expect(fs.existsSync(moved)).toBe(true);
	} finally { f.close(); }
});

test("Every Undo checks every step first: an occupied place or a folder without write access changes nothing", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		const alpha = skill(f.a, "alpha"), zeta = skill(f.b, "zeta");
		const draft = f.plan({ op: "delete", items: [{ path: alpha, name: "alpha", kind: "skill" }, { path: zeta, name: "zeta", kind: "skill" }] });
		f.apply(draft);
		for (const [folder, block, lift] of [
			[path.dirname(path.dirname(zeta)), (dir: string) => fs.chmodSync(dir, 0o500), (dir: string) => fs.chmodSync(dir, 0o700)],
			[path.dirname(path.dirname(alpha)), (dir: string) => fs.chmodSync(dir, 0o500), (dir: string) => fs.chmodSync(dir, 0o700)],
			[path.dirname(alpha), (dir: string) => write(path.join(dir, "new"), "new"), (dir: string) => fs.rmSync(dir, { recursive: true })],
		] as const) {
			block(folder);
			const before = snapshot(f);
			expect(f.refuse(["undo", draft.id, "--yes"], /cannot write|Changed|occup|disk/).code).toBe("undo-refused");
			expect(snapshot(f)).toEqual(before);
			lift(folder);
		}
		expect(history(f)).toEqual([expect.objectContaining({ id: draft.id })]);
		f.undo(draft);
		expect(fs.existsSync(alpha) && fs.existsSync(zeta)).toBe(true);
	} finally { f.close(); }
});

test("No Undo starts while another change waits for recovery", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		const done = edit(f, first, "First edit");
		const draft = f.plan({ op: "edit", path: second, fields: { description: "Second edit" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "pending").crash).toBe("SIGKILL");
		const before = read(first);
		expect(f.refuse(["undo", done.id, "--yes"], /Finish the last change first/).code).toBe("undo-refused");
		expect(read(first)).toBe(before);
	} finally { f.close(); }
});

test("A deleted MCP server is not offered once the Trash lost its entry", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "mcp.json"), `{ "mcpServers": { "gone": { "command": "x" }, "kept": { "command": "y" } } }\n`);
		const draft = f.plan({ op: "delete", path: file, name: "gone", kind: "mcp" });
		f.apply(draft);
		expect(history(f).map(row => row.id)).toEqual([draft.id]);
		for (const name of fs.readdirSync(f.rel(".Trash"))) fs.rmSync(f.rel(".Trash", name), { recursive: true });
		expect(history(f)).toEqual([]);
	} finally { f.close(); }
});

test("A change that would leave a Delete without Undo says so in its draft", () => {
	const f = layout();
	try {
		const old = skill(f.own, "old");
		f.applyPlan(f.plan({ op: "delete", path: old }));
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const adopt = f.plan({ op: "adopt-bundle", path: f.own });
		expect(adopt.surprises).toContain("Delete · old can no longer be undone");
		f.applyPlan(adopt);
		expect(history(f).find(row => row.op === "delete")).toMatchObject({ blocked: "later", by: { op: "adopt-bundle" } });
	} finally { f.close(); }
});

test("Attaching another source warns before it blocks Undo of Remove in the same sphere", () => {
	const f = sourceFixture();
	try {
		const first = f.install(f.remote("first").url, ["a"]), second = f.install(f.remote("second").url, ["b"]);
		const removed = f.source<{ draft: SourceDraft & { source: { name: string } } }>("remove", { id: first.id, spheres: ["a"] }).draft;
		f.apply(removed);
		const attach = f.source<{ draft: SourceDraft & { surprises: string[] } }>("attach", { id: second.id, spheres: ["a"] }).draft;
		expect(attach.surprises).toContain(`Remove · ${removed.source.name} can no longer be undone`);
		f.apply(attach);
		const { entries } = f.ok<{ entries: HistoryRow[] }>(["history", "--json"]);
		expect(entries.find(row => row.id === removed.id)).toMatchObject({ blocked: "later", by: { id: attach.id } });
	} finally { f.close(); }
});

test("Undoing a template's allow keeps a later deny that its linked sphere made in its own list", () => {
	const f = fixture();
	try {
		const first = skill(f.env.PI_CODING_AGENT_DIR, "first"), second = skill(f.env.PI_CODING_AGENT_DIR, "second");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Shared"] }, f.spheres[1]],
			lists: { Shared: { items: ["skill:first"] } } });
		f.apply(f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" }));
		const allow = f.plan({ op: "allow", path: first, spheres: ["a"], list: "Shared" });
		f.apply(allow);
		deny(f, second, "clients");
		f.undo(allow);
		const raw = JSON.parse(read(f.policy));
		const clients = raw.spheres.find((sphere: { name: string }) => sphere.name === "clients");
		expect(clients.deny).toEqual(["Shared", "Off in clients"]);
		expect(raw.editors.simul.based_on.clients.overrides.deny).toEqual({ add: ["Off in clients"] });
		expect(raw.lists["Off in clients"].items).toEqual(["skill:second"]);
		expect(raw.lists.Shared.items).toEqual(["skill:first"]);
		expect(raw.spheres.find((sphere: { name: string }) => sphere.name === "a").deny).toEqual(["Shared"]);
	} finally { f.close(); }
});

test("A file named like the spheres file lock is not Kit's lock: the Undo that would remove its folder refuses", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const setup = f.plan({ op: "setup-folder" });
		f.apply(setup);
		write(f.rel("config/simul/kit/bundles/spheres.json.lock"), "mine");
		const after = snapshot(f);
		f.refuse(["undo", setup.id, "--yes"], /Changed on disk/);
		expect(snapshot(f)).toEqual(after);
		expect(history(f).some(row => row.id === setup.id)).toBe(true);
	} finally { f.close(); }
});

test("A move back onto a place that Git now ignores is not taken as the move's Undo", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		const git = (...args: string[]) => Bun.spawnSync(["git", "-C", f.a, ...args], { env: f.env });
		git("init", "-q");
		const file = skill(f.a, "moved");
		const move = f.plan({ op: "move", path: file, destination: f.b });
		f.apply(move);
		write(path.join(f.a, ".git/info/exclude"), "skills/moved/\n");
		const after = snapshot(f);
		f.refuse(["undo", move.id, "--if-exact", "--yes"], /ignore rule hides/);
		expect(snapshot(f)).toEqual(after);
	} finally { f.close(); }
});

test("A saved Undo that never started is checked again before it runs", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		const moved = skill(f.a, "moved");
		const move = f.plan({ op: "move", path: moved, destination: f.b });
		f.apply(move);
		expect(f.cli(["undo", move.id, "--yes"], undefined, "pending").crash).toBe("SIGKILL");
		// The crash can also come before the inverse turns pending: saved and linked, not started.
		const journal = f.rel("state/simul/kit-journal", `${move.id}.json`);
		const inverse = f.rel("state/simul/kit-journal", `${JSON.parse(read(journal)).undo}.json`);
		json(inverse, { ...JSON.parse(read(inverse)), phase: "planned" });
		skill(f.a, "moved", "Another one");
		const after = snapshot(f);
		f.refuse(["undo", move.id, "--if-exact", "--yes"], /Something changed|Changed/);
		expect(snapshot(f)).toEqual(after);
		f.refuse(["recover", move.id, "finish", "--yes"], /Changed/);
		expect(snapshot(f)).toEqual(after);
	} finally { f.close(); }
});

type Loose = Record<string, any>;
// A list, its attachment and the containers that a deny makes go only while they hold what Kit wrote: a key or
// member added by hand stays.
test.each([
	["a created list", "skill", (raw: Loose) => { raw.lists["Off in a"].description = "mine"; },
		(raw: Loose) => {
			expect(raw.lists["Off in a"]).toEqual({ items: [], description: "mine" });
			expect(raw.spheres[0].deny).toEqual(["Off in a"]);
		}],
	["a created list's rule overlay entry", "rule", (raw: Loose) => { raw.editors.simul.rule_items["Off in a"].push("rule:hand"); },
		(raw: Loose) => {
			expect(raw.editors.simul.rule_items).toEqual({ "Off in a": ["rule:hand"] });
			expect(raw.lists["Off in a"]).toEqual({ items: [] });
			expect(raw.spheres[0].deny).toEqual(["Off in a"]);
		}],
	["the rule overlay map", "rule", (raw: Loose) => { raw.editors.simul.rule_items.Hand = ["rule:hand"]; },
		(raw: Loose) => {
			expect(raw.editors.simul.rule_items).toEqual({ Hand: ["rule:hand"] });
			expect(raw.lists).toEqual({});
		}],
	["a created overrides map", "linked", (raw: Loose) => { raw.editors.simul.based_on.clients.overrides.discover = "folders"; },
		(raw: Loose) => {
			expect(raw.editors.simul.based_on.clients.overrides).toEqual({ discover: "folders" });
			expect(raw.lists).toEqual({});
		}],
	["a created project entry", "project", (raw: Loose) => { Object.values<Loose>(raw.projects)[0].note = "mine"; },
		(raw: Loose) => {
			expect(Object.values(raw.projects)).toEqual([{ note: "mine" }]);
			expect(raw.lists).toEqual({});
		}],
] as const)("Undo of a deny keeps what a hand added to %s", (_name, kind, change, check) => {
	const f = fixture();
	try {
		f.grant(f.a);
		// Rule lists and project denies need the Spheres extension on the host.
		const extension = fileURLToPath(new URL("../extension/simul-spheres.ts", import.meta.url));
		fs.mkdirSync(f.rel("omp/extensions"), { recursive: true });
		fs.symlinkSync(extension, f.rel("omp/extensions/simul-spheres.ts"));
		const file = kind === "rule" ? write(path.join(f.a, "rules/quiet.md"), "---\nalwaysApply: true\n---\nQuiet\n")
			: kind === "linked" ? skill(f.env.PI_CODING_AGENT_DIR, "first") : skill(f.a, "first");
		if (kind === "linked") f.apply(f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), template: "a" }));
		const folder = f.rel("ap/one");
		fs.mkdirSync(folder, { recursive: true });
		const draft = f.plan({ op: "deny", path: file, ...(kind === "project" ? { inProjects: [folder] } : { spheres: [kind === "linked" ? "clients" : "a"] }) });
		f.apply(draft);
		const raw = JSON.parse(read(f.policy));
		change(raw);
		json(f.policy, raw);
		f.undo(draft);
		check(JSON.parse(read(f.policy)));
	} finally { f.close(); }
});

test("A change or an Undo that stopped part way is a row that says Recover, and the other rows wait", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "first"), second = skill(f.a, "second");
		const older = edit(f, first, "First edit");
		const stop = (args: string[]) => expect(f.cli(args, undefined, "effect:0").crash).toBe("SIGKILL");
		const recover = (id: string) => f.ok(["recover", id, "finish", "--yes"]);
		const rows = () => history(f).map(row => [row.id, row.recover, row.blocked]);

		const draft = f.plan({ op: "edit", path: second, fields: { description: "Second edit" } });
		stop(["apply", draft.id, draft.effect, "--yes"]);
		expect(rows()).toEqual([[draft.id, "apply", undefined], [older.id, undefined, "recovery"]]);
		recover(draft.id);
		expect(rows()).toEqual([[draft.id, undefined, undefined], [older.id, undefined, undefined]]);

		stop(["undo", draft.id, "--yes"]);
		expect(rows()).toEqual([[draft.id, "undo", undefined], [older.id, undefined, "recovery"]]);
		recover(draft.id);
		expect(rows()).toEqual([[older.id, undefined, undefined]]);
	} finally { f.close(); }
});

test.each(["done", "rollback-kept"])("Recent changes offers recovery until Undo finishes its parent after %s", point => {
	const f = fixture();
	try {
		f.grant(f.a);
		const older = edit(f, skill(f.a, "first"), "First edit");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const keep = point === "rollback-kept";
		expect(f.cli(["undo", draft.id, "--yes"], undefined, keep ? "receipt:0" : "done").crash).toBe("SIGKILL");
		if (keep) expect(f.cli(["recover", draft.id, "keep", "--yes"], undefined, point).crash).toBe("SIGKILL");
		expect(history(f).map(row => [row.id, row.recover, row.blocked])).toEqual([[draft.id, "undo", undefined], [older.id, undefined, "recovery"]]);
		f.refuse(["undo", older.id, "--yes"], /Finish the last change first/);
		const parent = f.ok(["recover", draft.id]);
		expect(parent.actions).toEqual([keep ? "keep" : "finish Undo"]);
		const held = f.ok(["recover", parent.undo!]).steps.find(step => step.type === "hold-folders")!.paths[1];
		expect(fs.statSync(held).isDirectory()).toBe(true);
		f.ok(["recover", draft.id, keep ? "keep" : "finish", "--yes"]);
		expect(fs.existsSync(held)).toBe(keep);
		expect(f.ok(["recover", draft.id]).phase).toBe(keep ? "kept" : "undone");
		expect(history(f).map(row => [row.id, row.recover, row.blocked])).toEqual([[older.id, undefined, undefined]]);
	} finally { f.close(); }
});

test("A host that does not manage the Kit may recover its own link to it, and no other change", () => {
	const f = fixture();
	const owned = () => {
		const policy = JSON.parse(read(f.policy));
		json(f.policy, { ...policy, editors: { simul: { ...policy.editors?.simul, kit_owner: { id: "another-host", name: "other" } } } });
	};
	const stop = (args: string[]) => expect(f.cli(args, undefined, "effect:0").crash).toBe("SIGKILL");
	const rows = () => history(f).map(row => [row.recover, row.blocked]);
	try {
		f.grant(f.a);
		const draft = f.plan({ op: "edit", path: skill(f.a, "mine"), fields: { description: "Edited" } });
		stop(["apply", draft.id, draft.effect, "--yes"]);
		owned();
		expect(rows()).toEqual([["apply", "managed"]]);
	} finally { f.close(); }
	const g = fixture();
	try {
		const clone = g.rel("clone");
		fs.mkdirSync(path.join(clone, "shelf"), { recursive: true });
		fs.mkdirSync(path.join(clone, "bundles"));
		json(g.policy, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: g.rel("kit"),
			kit_owner: { id: "another-host", name: "other" } } } });
		expect(g.cli(["init", "--existing", clone], undefined, "effect:0").crash).toBe("SIGKILL");
		expect(history(g).map(row => [row.recover, row.blocked])).toEqual([["apply", undefined]]);
	} finally { g.close(); }
});
