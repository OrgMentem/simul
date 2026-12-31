import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { hostId, withJournal } from "../src/kit/journal";
import { evidence, nodeId, stat } from "../src/kit/engine/disk";
import { runStep } from "../src/kit/engine/steps";

const exists = fs.existsSync;

test("Kit keeps loading journals and consent saved under this hostname before it stored a host ID", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "legacy"), text = read(file);
		const draft = f.plan({ op: "remove", path: file });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const dir = f.rel("state", "simul", "kit-journal"), consent = f.rel("state", "simul", "kit-consent.json");
		for (const saved of [consent, path.join(dir, `${draft.id}.json`)]) json(saved, { ...JSON.parse(read(saved)), host: os.hostname() });
		fs.rmSync(path.join(dir, ".host-id"));
		f.undo(draft);
		expect(read(file)).toBe(text);
		expect(read(path.join(dir, ".host-id")).trim()).toBe(os.hostname());
		expect(fs.statSync(path.join(dir, ".host-id")).nlink).toBe(1);
	} finally { f.close(); }
});

test("A new grant replaces consent saved for another host, which Kit never honours or revokes", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const consent = f.rel("state", "simul", "kit-consent.json");
		json(consent, { ...JSON.parse(read(consent)), host: "other-host" });
		const request = { op: "edit", path: skill(f.a, "foreign"), fields: { description: "New text" } };
		expect(f.cli(["plan", "-"], request).reply?.refused).toMatch(/Consent is not for this host/);
		expect(f.cli(["consent", "revoke", f.a, "--yes"]).reply?.refused).toMatch(/Consent is not for this host/);
		expect(JSON.parse(read(consent)).host).toBe("other-host");
		f.grant(f.a);
		f.plan(request);
		expect(JSON.parse(read(consent)).host).toBe(read(f.rel("state", "simul", "kit-journal", ".host-id")).trim());
	} finally { f.close(); }
});

test("Kit does not store its host ID through a linked journal directory", () => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "kit-host-"));
	try {
		const outside = path.join(root, "outside"), dir = path.join(root, "kit-journal");
		fs.mkdirSync(outside, { mode: 0o700 });
		fs.symlinkSync(outside, dir);
		expect(() => hostId(dir, path.join(root, "kit-consent.json"))).toThrow(/private journal directory/);
		expect(fs.readdirSync(outside)).toEqual([]);
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});

test("Kit adopts a legacy host only when it is this hostname", () => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "kit-host-"));
	const saved = (file: string, value: object) => { fs.writeFileSync(file, JSON.stringify(value), { mode: 0o600 }); };
	const journal = (dir: string, host: string, version = 1) => {
		const id = crypto.randomUUID();
		saved(path.join(dir, `${id}.json`), { version, host, plan: { id } });
	};
	const install = (name: string) => {
		const dir = path.join(root, name, "kit-journal");
		fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
		return { dir, consent: path.join(root, name, "kit-consent.json") };
	};
	const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
	try {
		const foreign = install("foreign");
		saved(foreign.consent, { version: 1, host: "other-host", grants: [] });
		journal(foreign.dir, "old-name");
		journal(foreign.dir, os.hostname(), 2);
		expect(hostId(foreign.dir, foreign.consent)).toMatch(uuid);
		const own = install("own");
		saved(own.consent, { version: 1, host: "other-host", grants: [] });
		journal(own.dir, "old-name");
		journal(own.dir, os.hostname());
		expect(hostId(own.dir, own.consent)).toBe(os.hostname());
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});

test("Apply refuses an old move preview after another sphere attaches the destination", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const file = skill(f.a, "reach"), target = path.join(f.b, "skills/reach/SKILL.md");
		const request = { op: "move", path: file, destination: f.b };
		const approved = f.plan(request);
		const changed = JSON.parse(read(f.policy));
		changed.spheres[0].bundles.push(f.b);
		json(f.policy, changed);
		f.refuse(["apply", approved.id, approved.effect, "--yes"], /The draft changed: review it again/);
		expect(exists(file)).toBe(true);
		expect(exists(target)).toBe(false);
		f.apply(f.plan(request));
		expect(exists(target)).toBe(true);
	} finally { f.close(); }
});

test("an exact allow cannot hide a late restricted glob in a Move draft", () => {
	const f = fixture();
	try {
		f.grant(f.b);
		const file = skill(f.shelf, "publish-docs"), target = path.join(f.b, "skills/publish-docs/SKILL.md");
		const policy = JSON.parse(read(f.policy));
		policy.spheres[1].allow = ["exact"];
		policy.lists.exact = { restricted: true, items: ["skill:publish-docs"] };
		json(f.policy, policy);
		const request = { op: "move", path: file, destination: f.b };
		const approved = f.plan(request);
		expect(approved.after.projects.find(p => p.path === f.bProject)?.cells).toContainEqual(expect.objectContaining({ path: target, open: true }));
		policy.lists.publishing = { restricted: true, items: ["skill:publish-*"] };
		json(f.policy, policy);
		f.refuse(["apply", approved.id, approved.effect, "--yes"], /The draft changed: review it again/);
		expect(exists(file)).toBe(true);
		expect(exists(target)).toBe(false);
		const revised = f.plan(request);
		expect(revised.after.projects.find(p => p.path === f.bProject)?.cells).toContainEqual(expect.objectContaining({ path: target, open: false, member: "skill:publish-*" }));
		f.apply(revised);
		f.undo(revised);
		expect(exists(file)).toBe(true);
	} finally { f.close(); }
});

test("a late deny for the new skill name invalidates the approved rename", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old"), target = path.join(f.a, "skills/new/SKILL.md");
		const request = { op: "edit", path: file, name: "old", kind: "skill", fields: { name: "new" } };
		const approved = f.plan(request);
		const changed = JSON.parse(read(f.policy));
		changed.lists = { quiet: { items: ["skill:new"] } };
		changed.spheres[0].deny = ["quiet"];
		json(f.policy, changed);
		f.refuse(["apply", approved.id, approved.effect, "--yes"], /The draft changed: review it again/);
		expect(exists(file)).toBe(true);
		expect(exists(target)).toBe(false);
		const updated = f.plan(request);
		f.apply(updated);
		expect(exists(target)).toBe(true);
		f.undo(updated);
		expect(exists(file)).toBe(true);
	} finally { f.close(); }
});

test("rule scope accepts a string and Undo restores its prior list", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "rules/rule.md"), '---\nscope: ["text"]\n---\nBody\n');
		const draft = f.plan({ op: "edit", path: file, name: "rule", kind: "rule", fields: { scope: "text, thinking" } });
		f.apply(draft);
		expect(read(file)).toContain('scope: "text, thinking"');
		f.undo(draft);
		expect(read(file)).toContain('scope: ["text"]');
	} finally { f.close(); }
});

test("a rule path filter does not block an unrelated edit or match the text input", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "rules/rule.md"), '---\ncondition: "*.ts"\ndescription: Before\n---\nBody\n');
		expect(f.ok(["regex", "-"], { condition: ["*.ts", "["], validate: true })).toMatchObject({ filters: [1], invalid: [2] });
		expect(f.ok(["regex", "-"], { condition: ["*.ts"], text: "main.ts" })).toMatchObject({ pathFilters: true, match: false });
		f.apply(f.plan({ op: "edit", path: file, name: "rule", kind: "rule", fields: { description: "After" } }));
		expect(read(file)).toContain('condition: "*.ts"');
		const draft = f.plan({ op: "edit", path: file, name: "rule", kind: "rule", fields: { condition: "src/**/*.ts" } });
		f.apply(draft);
		f.undo(draft);
		expect(read(file)).toContain('condition: "*.ts"');
	} finally { f.close(); }
});

test("field reads and edits distinguish an explicit null from an absent description", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "skills/nullable/SKILL.md"), '---\nname: nullable\ndescription: null\n---\nBody\n');
		const item = { path: file, name: "nullable", kind: "skill" };
		expect(f.ok(["fields", "-"], item)).toMatchObject({ fields: [{ key: "name", present: true }, { key: "description", present: true, value: null }] });
		const request = { op: "edit", ...item, fields: { description: "Added" }, expected: { description: null } };
		f.refuse(["plan", "-"], /description changed/, { ...request, expectedPresent: { description: false } });
		const draft = f.plan({ ...request, expectedPresent: { description: true } });
		f.apply(draft);
		expect(read(file)).toContain('description: "Added"');
		f.undo(draft);
		expect(read(file)).toContain("description: null");
	} finally { f.close(); }
});

test("Undo consent cannot remove a later grant and restores the grant it replaced", () => {
	const f = fixture();
	try {
		const grant = () => f.ok(["consent", "grant", "-", "--yes"], { target: f.a }) as unknown as { receipt: string };
		const first = grant(), next = grant();
		f.refuse(["consent", "undo", first.receipt, "--yes"], /grant changed/);
		f.ok(["consent", "undo", next.receipt, "--yes"]);
		const consent = f.rel("state/simul/kit-consent.json");
		expect(JSON.parse(read(consent)).grants[0].receipt).toBe(first.receipt);
		f.ok(["consent", "undo", first.receipt, "--yes"]);
		expect(JSON.parse(read(consent)).grants).toEqual([]);
	} finally { f.close(); }
});

test("Learned replacement checks the Shelf and Undo restores both sources", () => {
	const f = fixture();
	try {
		f.grant(f.b);
		const file = write(f.rel("omp/managed-skills/recent/SKILL.md"), "---\nname: recent\ndescription: Learned source\n---\n"),
			target = skill(f.b, "recent", "Previous source");
		const request = { op: "move", path: file, destination: f.b };
		f.refuse(["plan", "-"], /use Replace/, request);
		const shelved = write(path.join(f.shelf, "skills/other-path/SKILL.md"), "---\nname: recent\n---\nExisting Shelf source\n");
		const replace = { ...request, op: "replace" };
		f.refuse(["plan", "-"], /The Shelf already has recent/, replace);
		expect(read(shelved)).toContain("Existing Shelf source");
		expect(read(target)).toContain("Previous source");
		fs.rmSync(path.dirname(shelved), { recursive: true });
		const draft = f.plan(replace);
		expect(draft.warnings).toContain("New sessions that do not use this bundle may lose the moved Learned skills.");
		expect(draft.warnings.join(" ")).toContain("Shelf");
		f.apply(draft);
		expect(read(target)).toContain("Learned source");
		expect(exists(file)).toBe(false);
		f.undo(draft);
		expect(read(file)).toContain("Learned source");
		expect(read(target)).toContain("Previous source");
	} finally { f.close(); }
});

test("one approved plan moves two picked items and one Undo restores both", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const items = ["first", "second"].map(name => ({ path: skill(f.a, name), name, kind: "skill" }));
		const request = { op: "move", destination: f.b, items };
		f.refuse(["plan", "-"], /write paths overlap|separately/, { ...request, items: [items[0], items[0]] });
		const draft = f.plan(request);
		for (const item of items) expect(exists(item.path)).toBe(true);
		f.apply(draft);
		for (const item of items) {
			expect(exists(item.path)).toBe(false);
			expect(exists(path.join(f.b, "skills", item.name, "SKILL.md"))).toBe(true);
		}
		f.undo(draft);
		for (const item of items) {
			expect(exists(item.path)).toBe(true);
			expect(exists(path.join(f.b, "skills", item.name, "SKILL.md"))).toBe(false);
		}
	} finally { f.close(); }
});

test("the rule editor detects bad regexes and keeps concurrent field changes", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const original = "---\ndescription: before\ncondition: ['^a', '[']\n---\nBody\n";
		const file = write(path.join(f.a, "rules", "rule.md"), original);
		const item = { path: file, name: "rule", kind: "rule" };
		const stale = { op: "edit", ...item, fields: { description: "mine" }, expected: { description: "older" } };
		f.refuse(["plan", "-"], /description changed/, stale);
		const compiled = f.ok(["regex", "-"], { condition: ["(?i)^a", "^z"], text: "ABC" });
		expect(compiled).toMatchObject({ match: true });
		expect(f.ok(["regex", "-"], { condition: ["^a", "["], validate: true })).toMatchObject({ invalid: [2] });
		const draft = f.plan({ op: "edit", ...item, fields: { condition: ["(?i)^a"] }, expected: { condition: ["^a", "["] } });
		f.apply(draft);
		expect(read(file)).toContain('condition: ["(?i)^a"]');
		f.undo(draft);
		expect(read(file)).toBe(original);
	} finally { f.close(); }
});

test("plans refuse unconsented paths and Apply checks local consent again", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "skill");
		const request = { op: "move", path: file, destination: f.b };
		f.refuse(["plan", "-"], /No local consent/, request);
		f.grant(f.a); f.grant(f.b);
		const p = f.plan(request);
		f.ok(["consent", "revoke", f.b, "--yes"]);
		f.refuse(["apply", p.id, p.effect, "--yes"], /No local consent/);
		expect(exists(file)).toBe(true);
		expect(exists(path.join(f.b, "skills"))).toBe(false);
	} finally { f.close(); }
});

test("Move restores a name by identity and refuses a late collision without overwriting it", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const from = skill(f.a, "item"), dest = path.join(f.b, "skills/item/SKILL.md");
		const p = f.plan({ op: "move", path: from, destination: f.b });
		f.apply(p);
		expect(exists(from)).toBe(false);
		const renamed = path.join(f.b, "skills/renamed-by-hand");
		fs.renameSync(path.dirname(dest), renamed);
		f.undo(p);
		expect(read(from)).toContain("name: item");
		expect(exists(renamed)).toBe(false);
		const p2 = f.plan({ op: "move", path: from, destination: f.b });
		const collision = skill(f.b, "item", "Other writer");
		f.refuse(["apply", p2.id, p2.effect, "--yes"], /The draft changed: review it again/);
		expect(read(collision)).toContain("Other writer");
		expect(exists(from)).toBe(true);
	} finally { f.close(); }
});

test("field edits preserve atomic saves of unrelated fields before Apply and Undo", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item");
		const change = (a: string, b: string) => fs.renameSync(write(`${file}.editor`, read(file).replace(a, b)), file);
		const request = { op: "edit", path: file, fields: { description: "Kit's update" } };
		const p = f.plan(request);
		change("other: one", "other: two");
		f.apply(p);
		expect(read(file)).toContain("other: two");
		change("other: two", "other: three");
		f.undo(p);
		expect(read(file)).toContain("description: \"A short description\"");
		expect(read(file)).toContain("other: three");
		const next = f.plan(request);
		change("A short description", "Hand edit");
		f.refuse(["apply", next.id, next.effect, "--yes"], /The draft changed: review it again/);
		const done = f.plan(request); f.apply(done);
		change("Kit's update", "My last edit");
		f.refuse(["undo", done.id, "--yes"], /description changed/);
		expect(read(file)).toContain("My last edit");
	} finally { f.close(); }
});

test.each(["in place", "by replacement"])("Finish does not repeat a published edit after someone restores the old field %s", how => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item", "Original"), prior = read(file);
		const draft = f.plan({ op: "edit", path: file, fields: { description: "Kit text" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		expect(read(file)).toContain("Kit text");
		const edited = prior.replace("other: one", "other: later");
		if (how === "in place") write(file, edited);
		else fs.renameSync(write(`${file}.editor`, edited), file);
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(read(file)).toBe(edited);
	} finally { f.close(); }
});

test.each(["scratch-allocated", "scratch-written", "prepared"])("Put back after %s restores the projects folder without leaving a policy copy", point => {
	const f = fixture();
	try {
		const folder = f.rel("clients");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const before = read(f.policy), inode = fs.statSync(folder).ino;
		expect(f.cli(["undo", draft.id, "--yes"], undefined, `${point}:1`).crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		const temp = path.join(path.dirname(f.policy), `.kit-write-${undo}-1`);
		expect(exists(temp)).toBe(true);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(read(f.policy)).toBe(before);
		expect(fs.statSync(folder).ino).toBe(inode);
		expect(exists(temp)).toBe(false);
	} finally { f.close(); }
});

test("Put back retains a policy copy edited after staging and closes both journals", () => {
	const f = fixture();
	try {
		const folder = f.rel("clients");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const before = read(f.policy), inode = fs.statSync(folder).ino;
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "staged:1").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		const temp = path.join(path.dirname(f.policy), `.kit-write-${undo}-1`);
		write(temp, "changed before Put back");
		expect(f.ok(["recover", draft.id, "put-back", "--yes"])).toMatchObject({ undo: null, kept: [temp], actions: [] });
		expect(f.ok(["recover", undo, "finish", "--yes"])).toMatchObject({ phase: "done", kept: [temp] });
		expect(read(temp)).toBe("changed before Put back");
		expect(fs.statSync(folder).ino).toBe(inode);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

// Until the stage is recorded, the inode in the journal is the proof that the file is Kit's: a death inside
// the write leaves only the start of its text.
test.each(["finish", "put-back", "keep"])("%s clears a scratch file that Kit wrote only in part", choice => {
	const f = fixture();
	try {
		const folder = f.rel("clients");
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: folder, createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const before = read(f.policy);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "scratch-written:1").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		const temp = path.join(path.dirname(f.policy), `.kit-write-${undo}-1`);
		fs.truncateSync(temp, Math.floor(fs.statSync(temp).size / 2));
		// The text that Finish renders now differs from the one that was cut short.
		const live = JSON.parse(before);
		live.later = "another writer's";
		if (choice === "finish") write(f.policy, `${JSON.stringify(live, null, 2)}\n`);
		f.ok(["recover", choice === "put-back" ? draft.id : undo, choice, "--yes"]);
		expect(exists(temp)).toBe(false);
		if (choice === "finish") {
			const after = JSON.parse(read(f.policy));
			expect(after.later).toBe("another writer's");
			expect(after.spheres.some((row: { name: string }) => row.name === "clients")).toBe(false);
		} else expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("Keep during Put back cleans the unpublished copy without touching the live policy", () => {
	const f = fixture();
	try {
		const draft = f.plan({ op: "new-sphere", name: "clients", destination: f.rel("clients"), createFolder: true });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const before = read(f.policy);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "scratch-written:1").crash).toBe("SIGKILL");
		const undo = f.ok(["recover", draft.id]).undo!;
		expect(f.cli(["recover", undo, "put-back", "--yes"], undefined, "pending").crash).toBe("SIGKILL");
		const temp = path.join(path.dirname(f.policy), `.kit-write-${undo}-1`);
		expect(exists(temp)).toBe(true);
		f.ok(["recover", undo, "keep", "--yes"]);
		expect(exists(temp)).toBe(false);
		expect(read(f.policy)).toBe(before);
	} finally { f.close(); }
});

test("an edit picks the item it names when another bundle links to the same skill", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item");
		fs.mkdirSync(path.join(f.b, "skills"), { recursive: true });
		fs.symlinkSync(path.dirname(file), path.join(f.b, "skills/item"));
		const link = path.join(f.b, "skills/item");
		const p = f.plan({ op: "edit", path: file, fields: { description: "Kit's update" } });
		expect(p.warnings).toContain(`${link}/SKILL.md links to the same file and changes too`);
		f.apply(p);
		expect(read(file)).toContain("Kit's update");
		const away = f.plan({ op: "remove", path: file });
		expect(away.warnings).toContain(`The link ${link} to this skill breaks`);
		f.apply(away);
		expect(fs.lstatSync(link).isSymbolicLink()).toBe(true);
	} finally { f.close(); }
});

// Only a disk that ignores letter case, as a Mac's does by default, finds the item at its new name.
test.if(process.platform === "darwin")("a rename that changes only letter case says why and how to do it", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "Review");
		f.refuse(["plan", "-"], /treats Review and review as one name\. Rename it to another name first/,
			{ op: "rename", path: file, fields: { name: "review" } });
		expect(fs.readdirSync(path.join(f.a, "skills"))).toEqual(["Review"]);
	} finally { f.close(); }
});

test("a rename keeps an item whose skills folder links to the renamed item's folder", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old");
		fs.symlinkSync(path.join(f.a, "skills"), path.join(f.b, "skills"));
		const p = f.plan({ op: "rename", path: file, fields: { name: "new" } });
		expect(p.warnings).toContain(`${path.join(f.b, "skills/old/SKILL.md")} links to the same file and changes too`);
		f.apply(p);
		expect(read(path.join(f.b, "skills/new/SKILL.md"))).toContain('name: "new"');
	} finally { f.close(); }
});

test("Rename moves the skill folder and restores its file and its original name", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old"), original = read(file);
		const p = f.plan({ op: "rename", path: file, fields: { name: "new" } });
		f.apply(p);
		expect(read(file.replace("/old/", "/new/"))).toContain('name: "new"');
		f.undo(p);
		expect(read(file)).toBe(original);
		expect(exists(file.replace("/old/", "/new/"))).toBe(false);
	} finally { f.close(); }
});

test("Replace moves the old item to the Shelf and Undo moves both items back", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const replacement = skill(f.a, "item", "Replacement"), current = skill(f.b, "item", "Current"), shelved = path.join(f.shelf, "skills/item/SKILL.md");
		const p = f.plan({ op: "replace", path: replacement, destination: f.b }); f.apply(p);
		expect(read(current)).toContain("Replacement");
		expect(read(shelved)).toContain("Current");
		f.undo(p);
		expect(read(replacement)).toContain("Replacement");
		expect(read(current)).toContain("Current");
		expect(exists(shelved)).toBe(false);
	} finally { f.close(); }
});

test("Delete in ~/.agents asks once, warns about other readers and respects a new skills lock at Apply", () => {
	const f = fixture();
	try {
		const root = f.rel(".agents"), file = skill(root, "herdr");
		const request = { op: "delete", path: file };
		expect(f.refuse(["plan", "-"], /No local consent/, request).consentTarget).toBe(root);
		f.grant(root);
		const draft = f.plan(request);
		expect(draft.surprises).toContain("Codex and OpenCode also read this folder; they lose it too.");
		f.apply(draft);
		expect(exists(file)).toBe(false);
		f.undo(draft);
		expect(read(file)).toContain("name: herdr");
		const move = f.plan({ op: "remove", path: file });
		f.apply(move);
		expect(exists(path.join(f.shelf, "skills/herdr/SKILL.md"))).toBe(true);
		f.undo(move);
		const stale = f.plan(request);
		json(f.rel(".agents/.skill-lock.json"), { version: 3, skills: { herdr: {} } });
		f.refuse(["apply", stale.id, stale.effect, "--yes"], /Installed by npx skills/);
		f.refuse(["plan", "-"], /Installed by npx skills/, { op: "move", path: file, destination: f.b });
		expect(read(file)).toContain("name: herdr");
	} finally { f.close(); }
});

test("A move to a sphere's first own bundle asks once for both folders, and Allow makes the new one", () => {
	const f = fixture();
	try {
		const own = path.join(f.aProject, ".agents"), file = skill(f.b, "first");
		const request = { op: "move", path: file, destination: own };
		const refusal = f.refuse(["plan", "-"], /No local consent/, request);
		expect(refusal.consentTarget).toBe(f.b);
		expect(refusal.consentTargets).toEqual([f.b, own]);
		const { operation } = f.ok(["consent", "prepare"]) as unknown as { operation: string };
		const { receipt } = f.ok(["consent", "grant", "-", "--yes"], { target: f.b, with: [own], operation }) as unknown as { receipt: string };
		expect(fs.statSync(own).isDirectory()).toBe(true);
		// Undo of the Allow takes away the empty folder it made.
		f.ok(["consent", "undo", receipt, "--yes"]);
		expect(exists(own)).toBe(false);
		f.ok(["consent", "grant", "-", "--yes"], { target: f.b, with: [own] });
		const draft = f.plan(request);
		f.apply(draft);
		expect(read(path.join(own, "skills/first/SKILL.md"))).toContain("name: first");
		f.undo(draft);
		expect(read(file)).toContain("name: first");
	} finally { f.close(); }
});

test("Remove link keeps the repository, refuses an occupied path and restores the exact relative target", () => {
	const f = fixture();
	try {
		const root = f.rel(".agents"), link = path.join(root, "skills/linker");
		const file = skill(f.rel("linker"), "linker"), original = read(file);
		fs.mkdirSync(f.rel("linker/.git"));
		fs.mkdirSync(path.dirname(link), { recursive: true });
		const target = "../../linker/./skills/linker";
		fs.symlinkSync(target, link);
		const request = { op: "remove-link", path: path.join(link, "SKILL.md"), kind: "skill" };
		expect(f.refuse(["plan", "-"], /No local consent/, request).consentTarget).toBe(root);
		f.grant(root);
		const draft = f.plan(request);
		expect(draft.steps[0]).toMatchObject({ paths: [link], target });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(fs.lstatSync(link, { throwIfNoEntry: false })).toBeUndefined();
		expect(read(file)).toBe(original);
		write(link, "New occupant");
		f.refuse(["undo", draft.id, "--yes"], /occupies the link path/);
		expect(read(link)).toBe("New occupant");
		fs.unlinkSync(link);
		f.undo(draft);
		expect(fs.readlinkSync(link)).toBe(target);
		expect(read(file)).toBe(original);
		const next = f.plan(request);
		const lock = json(f.rel(".agents/.skill-lock.json"), { version: 3, skills: { linker: {} } });
		f.refuse(["apply", next.id, next.effect, "--yes"], /Installed by npx skills/);
		expect(fs.readlinkSync(link)).toBe(target);
		fs.unlinkSync(lock);
		fs.unlinkSync(link);
		fs.symlinkSync("../../elsewhere", link);
		f.refuse(["apply", next.id, next.effect, "--yes"], /draft changed/i);
		expect(fs.readlinkSync(link)).toBe("../../elsewhere");
	} finally { f.close(); }
});

for (const point of ["scratch:0", "prepared:0", "effect:0"]) test(`Remove link recovers both effects when the target is gone at ${point}`, () => {
	const f = fixture();
	try {
		const link = f.rel(".agents/skills/lost"), target = f.rel("missing/skills/lost");
		fs.mkdirSync(path.dirname(link), { recursive: true });
		fs.symlinkSync(target, link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", path: path.join(link, "SKILL.md") });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(fs.lstatSync(link, { throwIfNoEntry: false })).toBeUndefined();
		expect(f.cli(["undo", draft.id, "--yes"], undefined, point).crash).toBe("SIGKILL");
		f.ok(["recover", draft.id, "finish", "--yes"]);
		expect(fs.readlinkSync(link)).toBe(target);
		expect(exists(target)).toBe(false);
	} finally { f.close(); }
});

test("Delete in ~/.agents rechecks the installer before moving a pending skill on Finish", () => {
	const f = fixture();
	try {
		const root = f.rel(".agents"), file = skill(root, "herdr");
		f.grant(root);
		const draft = f.plan({ op: "delete", path: file });
		const move = draft.steps.findIndex(step => step.paths.includes(path.dirname(file)));
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${move}`).crash).toBe("SIGKILL");
		json(f.rel("state/skills/.skill-lock.json"), { version: 3, skills: { herdr: {} } });
		f.refuse(["recover", draft.id, "finish", "--yes"], /Installed by npx skills/);
		expect(read(file)).toContain("name: herdr");
	} finally { f.close(); }
});

test("Delete in ~/.agents settles a completed move even if the installer reuses the old name before Finish", () => {
	const f = fixture();
	try {
		const root = f.rel(".agents"), file = skill(root, "herdr", "Original");
		f.grant(root);
		const draft = f.plan({ op: "delete", path: file });
		const move = draft.steps.findIndex(step => step.type === "move" && step.paths[0] === path.dirname(file));
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `effect:${move}`).crash).toBe("SIGKILL");
		skill(root, "herdr", "Installed again");
		json(f.rel(".agents/.skill-lock.json"), { version: 3, skills: { herdr: {} } });
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(file)).toContain("Installed again");
		expect(read(path.join(draft.steps[move].paths[1], "SKILL.md"))).toContain("Original");
	} finally { f.close(); }
});

test("Delete in ~/.agents finishes an interrupted retirement through the CLI after a symlink reinstall", () => {
	const f = fixture();
	try {
		const root = f.rel(".agents"), file = skill(root, "herdr", "Original"), from = path.dirname(file);
		f.grant(root);
		const draft = f.plan({ op: "delete", path: file });
		const index = draft.steps.findIndex(step => step.type === "move" && step.paths[0] === from);
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${index}`).crash).toBe("SIGKILL");
		// Exercise the real copy/publish/retire sequence on hosts without a second volume.
		const pathToJournal = f.rel("state/simul/kit-journal", `${draft.id}.json`);
		const journal = JSON.parse(read(pathToJournal)), move = journal.plan.steps[index];
		const stage = path.join(path.dirname(move.to), ".kit-copy"), tomb = path.join(root, "skills/.kit-tomb");
		journal.plan.steps.splice(index, 1, { ...move, type: "copy", stage }, { ...move, type: "publish", stage },
			{ ...move, type: "retire", stage, tomb });
		json(pathToJournal, journal);
		expect(f.cli(["recover", draft.id, "finish", "--yes"], undefined, `effect:${index + 2}`).crash).toBe("SIGKILL");
		const installed = skill(f.rel("installer"), "herdr", "Installed again");
		fs.symlinkSync(path.dirname(installed), from);
		json(f.rel(".agents/.skill-lock.json"), { version: 3, skills: { herdr: {} } });
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(fs.readlinkSync(from)).toBe(path.dirname(installed));
		expect(read(installed)).toContain("Installed again");
		expect(read(path.join(move.to, "SKILL.md"))).toContain("Original");
		expect(exists(tomb)).toBe(false);
	} finally { f.close(); }
});

test("Delete in ~/.agents verifies the retirement tomb and copy before looking at a reinstalled symlink", () => {
	const f = fixture();
	try {
		const from = f.rel(".agents/skills/herdr"), to = write(f.rel("trash/herdr"), "Original");
		const tomb = write(f.rel(".agents/skills/.kit-tomb"), "Original"), stage = f.rel("trash/.kit-copy");
		const item = evidence(tomb)!, published = evidence(to)!;
		const installed = write(f.rel("new/SKILL.md"), "New install");
		fs.symlinkSync(path.dirname(installed), from);
		const unexpected = () => { throw new Error("Finish must not touch the source again"); };
		const finish = () => runStep({ type: "retire", from, to, tomb, stage, item, published }, true, "", [], unexpected, unexpected, unexpected);
		expect(finish()).toMatchObject({ type: "move", from: to, to: from, item: published });
		expect(fs.readlinkSync(from)).toBe(path.dirname(installed));
		expect(read(installed)).toBe("New install");
		write(tomb, "Not the retired item");
		expect(finish).toThrow(/disk does not match/);
		write(tomb, "Original");
		write(to, "Not the published copy");
		expect(finish).toThrow(/disk does not match/);
	} finally { f.close(); }
});

test("Remove link refuses Finish without its recorded private folder before the receipt", () => {
	const f = fixture();
	try {
		const link = f.rel(".agents/skills/lost");
		fs.mkdirSync(path.dirname(link), { recursive: true });
		fs.symlinkSync("../../missing", link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", path: link });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "prepared:0").crash).toBe("SIGKILL");
		const stage = f.rel("state/simul/kit-journal", `.kit-write-${draft.id}-0`);
		fs.renameSync(stage, f.rel("held"));
		f.refuse(["recover", draft.id, "finish", "--yes"], /cannot open the staging folder/);
		expect(fs.readlinkSync(f.rel("held/link"))).toBe("../../missing");
		fs.renameSync(f.rel("held"), stage);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(exists(stage)).toBe(false);
	} finally { f.close(); }
});

test("Remove link cleans the journal folder only after its receipt and leaves the shared parent alone", () => {
	const f = fixture();
	try {
		const dir = f.rel(".agents/skills"), link = path.join(dir, "lost");
		fs.mkdirSync(dir, { recursive: true });
		fs.symlinkSync("../../missing", link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", path: link });
		const name = `.kit-write-${draft.id}-0`, stage = f.rel("state/simul/kit-journal", name);
		const neighbor = path.join(dir, name);
		fs.mkdirSync(neighbor, { mode: 0o700 });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		expect(fs.readdirSync(stage)).toEqual([]);
		expect(f.ok(["recover", draft.id, "finish", "--yes"]).phase).toBe("done");
		expect(exists(stage)).toBe(false);
		expect(fs.readdirSync(dir)).toEqual([name]);
	} finally { f.close(); }
});

test("Remove link Undo resumes after creating the private link but before recording its inode", () => {
	const f = fixture();
	try {
		const dir = f.rel(".agents/skills"), link = path.join(dir, "lost");
		fs.mkdirSync(dir, { recursive: true });
		fs.symlinkSync("../../missing", link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", path: link });
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "scratch-written:0").crash).toBe("SIGKILL");
		const journal = f.rel("state/simul/kit-journal");
		const stage = path.join(journal, fs.readdirSync(journal).find(name => name.startsWith(".kit-write-"))!);
		expect(fs.lstatSync(stage).mode & 0o777).toBe(0o700);
		const inode = fs.lstatSync(path.join(stage, "link")).ino;
		f.ok(["recover", draft.id, "finish", "--yes"]);
		expect(fs.lstatSync(link).ino).toBe(inode);
		expect(fs.readlinkSync(link)).toBe("../../missing");
		expect(fs.readdirSync(dir)).toEqual(["lost"]);
	} finally { f.close(); }
});

test.if(process.platform === "darwin")("Remove link accepts a renumbered volume with unchanged inode and birth time", () => {
	const f = fixture();
	try {
		const dir = f.rel(".agents/skills"), link = path.join(dir, "lost");
		fs.mkdirSync(dir, { recursive: true });
		fs.symlinkSync("../../missing", link);
		const prior = (file: string) => ({ ...nodeId(stat(file)!), dev: "99999999" });
		const journal = f.rel("journal");
		fs.mkdirSync(journal, { mode: 0o700 });
		runStep({ type: "link", path: link, target: "../../missing", create: false,
			parent: prior(dir), original: prior(link) }, false, path.join(journal, ".kit-write-slot"), [],
			next => json(f.rel("prepared.json"), next), () => expect(stat(link)).toBeNull());
		expect(fs.readdirSync(dir)).toEqual([]);
	} finally { f.close(); }
});

test("Remove link rolls back inside the pinned parent when someone swaps the directory before disposal", () => {
	const f = fixture();
	try {
		const dir = f.rel(".agents/skills"), link = path.join(dir, "lost"), slot = f.rel("journal/.kit-write-slot");
		fs.mkdirSync(dir, { recursive: true });
		fs.mkdirSync(path.dirname(slot), { mode: 0o700 });
		fs.symlinkSync("../../missing", link);
		expect(() => runStep({ type: "link", path: link, target: "../../missing", create: false,
			parent: nodeId(stat(dir)!), original: nodeId(stat(link)!) }, false, slot, [], next => {
			json(f.rel("prepared.json"), next);
			if (next.type !== "link" || !next.staged) return;
			fs.renameSync(dir, f.rel("previous"));
			write(path.join(dir, ".kit-write-slot"), "New folder's file");
			write(link, "New folder's item");
		}, () => expect(fs.readlinkSync(path.join(slot, "link"))).toBe("../../missing"))).toThrow(/disk does not match/);
		expect(fs.readlinkSync(f.rel("previous/lost"))).toBe("../../missing");
		expect(read(path.join(dir, ".kit-write-slot"))).toBe("New folder's file");
		expect(read(link)).toBe("New folder's item");
	} finally { f.close(); }
});

test("Remove link restores a replacement found in the staging slot instead of unlinking it", () => {
	const f = fixture();
	try {
		const dir = f.rel(".agents/skills"), link = path.join(dir, "lost");
		fs.mkdirSync(dir, { recursive: true });
		fs.symlinkSync("../../missing", link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", path: link });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "staged:0").crash).toBe("SIGKILL");
		const slot = f.rel("state/simul/kit-journal", `.kit-write-${draft.id}-0`, "link");
		fs.renameSync(slot, f.rel("saved"));
		write(slot, "Someone else's file");
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(read(link)).toBe("Someone else's file");
		expect(fs.readlinkSync(f.rel("saved"))).toBe("../../missing");
	} finally { f.close(); }
});

test("Remove link never disposes an entry in a replacement staging directory", () => {
	const f = fixture();
	try {
		const dir = f.rel(".agents/skills"), link = path.join(dir, "lost");
		fs.mkdirSync(dir, { recursive: true });
		fs.symlinkSync("../../missing", link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", path: link });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "prepared:0").crash).toBe("SIGKILL");
		const stage = f.rel("state/simul/kit-journal", `.kit-write-${draft.id}-0`);
		fs.renameSync(stage, f.rel("saved"));
		fs.mkdirSync(stage, { mode: 0o700 });
		const occupant = write(path.join(stage, "link"), "Another file");
		f.refuse(["recover", draft.id, "finish", "--yes"], /staging folder changed/);
		expect(read(occupant)).toBe("Another file");
		expect(fs.readlinkSync(f.rel("saved/link"))).toBe("../../missing");
	} finally { f.close(); }
});

test("Remove link Undo refuses a different inode with the identical target after publication", () => {
	const f = fixture();
	try {
		const link = f.rel(".agents/rules/SKILL.md");
		fs.mkdirSync(path.dirname(link), { recursive: true });
		fs.symlinkSync("../no-such-rule", link);
		f.grant(f.rel(".agents"));
		const draft = f.plan({ op: "remove-link", kind: "rule", path: link });
		expect(draft.steps[0].paths).toEqual([link]);
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		fs.renameSync(link, f.rel("saved"));
		fs.symlinkSync("../no-such-rule", link);
		const occupant = fs.lstatSync(link).ino;
		f.refuse(["recover", draft.id, "finish", "--yes"], /disk does not match/);
		expect(fs.lstatSync(link).ino).toBe(occupant);
	} finally { f.close(); }
});

test("Delete uses the Trash and Undo refuses a missing or reused Trash name", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "item"), shelved = path.join(f.shelf, "skills/item/SKILL.md");
		const remove = f.plan({ op: "remove", path: file }); f.apply(remove);
		const p = f.plan({ op: "delete", path: shelved }); f.apply(p);
		const trashed = p.steps.find(s => s.type === "move")!.paths[1];
		expect(read(path.join(trashed, "SKILL.md"))).toContain("name: item");
		f.undo(p);
		expect(read(shelved)).toContain("name: item");
		const next = f.plan({ op: "delete", path: shelved }); f.apply(next);
		const target = next.steps.find(s => s.type === "move")!.paths[1];
		fs.rmSync(target, { recursive: true });
		f.refuse(["undo", next.id, "--yes"], /The Trash no longer holds item/);
		write(path.join(target, "SKILL.md"), "not the item");
		f.refuse(["undo", next.id, "--yes"], /does not match/);
		expect(read(path.join(target, "SKILL.md"))).toBe("not the item");
	} finally { f.close(); }
});

test("one Move takes two Learned skills out with provenance and Undo restores them", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const learned = f.rel("omp/managed-skills");
		const items = ["first", "second"].map(name => ({
			path: write(path.join(learned, name, "SKILL.md"), `---\nname: ${name}\nx-omp-provenance: fixture\n---\n${name} body\n`),
			name, kind: "skill",
		}));
		const sibling = write(path.join(path.dirname(items[0].path), "notes.txt"), "a sibling file");
		const deleted = f.plan({ op: "delete", ...items[0] });
		f.apply(deleted);
		expect(exists(sibling)).toBe(false);
		expect(exists(items[0].path)).toBe(false);
		f.undo(deleted);
		expect(read(sibling)).toBe("a sibling file");
		expect(read(items[0].path)).toContain("x-omp-provenance: fixture");
		for (const op of ["remove", "edit"]) f.refuse(["plan", "-"], /Kit can only move or delete Learned skills/, { op, path: items[0].path });
		for (const destination of [learned, f.shelf]) f.refuse(["plan", "-"], /Kit does not write to this bundle/, { op: "move", destination, items });
		const p = f.plan({ op: "move", destination: f.a, items });
		expect(p.warnings.filter(warning => warning.includes("moved Learned skills"))).toHaveLength(1);
		f.apply(p);
		for (const item of items) {
			expect(exists(item.path)).toBe(false);
			expect(read(path.join(f.a, "skills", item.name, "SKILL.md"))).toContain("x-omp-provenance: fixture");
		}
		expect(read(path.join(f.a, "skills/first/notes.txt"))).toBe("a sibling file");
		f.undo(p);
		for (const item of items) expect(read(item.path)).toContain(`${item.name} body`);
		expect(read(sibling)).toBe("a sibling file");
	} finally { f.close(); }
});

test("consent does not make a bundle inside Learned a move destination", () => {
	const f = fixture();
	try {
		const learned = f.rel("omp/managed-skills"), nested = path.join(learned, "holder");
		write(path.join(nested, "SKILL.md"), "---\nname: holder\n---\n");
		f.grant(f.a); f.grant(nested);
		const policy = JSON.parse(read(f.policy));
		policy.spheres[1].bundles.push(nested);
		json(f.policy, policy);
		const file = skill(f.a, "ordinary");
		f.refuse(["plan", "-"], /can only move learned skills out of Learned/, { op: "move", path: file, destination: nested });
		expect(exists(file)).toBe(true);
		expect(exists(path.join(nested, "skills"))).toBe(false);
	} finally { f.close(); }
});

test("one Move covers a Learned skill, a regular item and a Shelf item", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const items = [
			{ path: write(f.rel("omp/managed-skills/learned/SKILL.md"), "---\nname: learned\n---\n"), kind: "skill", name: "learned" },
			{ path: write(path.join(f.a, "rules/regular.md"), "Rule body\n"), kind: "rule", name: "regular" },
			{ path: skill(f.shelf, "shelved"), kind: "skill", name: "shelved" },
		];
		const targets = ["skills/learned/SKILL.md", "rules/regular.md", "skills/shelved/SKILL.md"].map(file => path.join(f.b, file));
		const request = { op: "move", destination: f.b, items };
		const contents = items.map(item => read(item.path));
		const draft = f.plan(request);
		write(targets[2], "---\nname: shelved\n---\nA later collision\n");
		f.refuse(["apply", draft.id, draft.effect, "--yes"], /The draft changed/);
		expect(items.map(item => read(item.path))).toEqual(contents);
		expect(exists(targets[0])).toBe(false);
		expect(exists(targets[1])).toBe(false);
		expect(read(targets[2])).toContain("A later collision");
		fs.rmSync(path.dirname(targets[2]), { recursive: true });
		const approved = f.plan(request);
		f.apply(approved);
		expect(targets.map(read)).toEqual(contents);
		for (const item of items) expect(exists(item.path)).toBe(false);
		f.undo(approved);
		expect(items.map(item => read(item.path))).toEqual(contents);
		for (const target of targets) expect(exists(target)).toBe(false);
	} finally { f.close(); }
});

test("batch Delete accepts Shelf and bundle items and one Undo restores the whole batch", () => {
	const f = fixture();
	try {
		const items = ["first", "second"].map(name => ({ path: skill(f.shelf, name), kind: "skill", name }));
		const regular = { path: skill(f.a, "regular"), kind: "skill", name: "regular" };
		f.grant(f.a);
		items.push(regular);
		const contents = items.map(item => read(item.path));
		const draft = f.plan({ op: "delete", items });
		expect(items.map(item => read(item.path))).toEqual(contents);
		f.apply(draft);
		for (const item of items) expect(exists(item.path)).toBe(false);
		f.undo(draft);
		expect(items.map(item => read(item.path))).toEqual(contents);
	} finally { f.close(); }
});

test("desktop Restore has a separate MCP export path and Kit Undo merges only the deleted entry", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const item = { command: "true" }, keep = { command: "false" };
		const file = json(path.join(f.a, "mcp.json"), { mcpServers: { item, keep } });
		const draft = f.plan({ op: "delete", path: file, name: "item", kind: "mcp" });
		f.apply(draft);
		const trash = process.platform === "darwin" ? f.rel(".Trash") : f.rel("data/Trash/files");
		const [exported] = fs.readdirSync(trash);
		expect(exported).toStartWith("mcp.json.item.json-");
		expect(JSON.parse(read(path.join(trash, exported)))).toEqual({ mcpServers: { item } });
		if (process.platform !== "darwin") {
			const info = read(f.rel("data/Trash/info", `${exported}.trashinfo`));
			expect(decodeURIComponent(/^Path=(.*)$/m.exec(info)![1])).toBe(`${file}.item.json`);
		}
		expect(JSON.parse(read(file))).toEqual({ mcpServers: { keep } });
		const later = { command: "pwd" };
		json(file, { mcpServers: { keep, later } });
		f.undo(draft);
		expect(JSON.parse(read(file))).toEqual({ mcpServers: { item, keep, later } });
	} finally { f.close(); }
});

test("MCP moves just one server between files and Undo preserves another writer's entries", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const a = json(path.join(f.a, "mcp.json"), { mcpServers: { item: { command: "true" }, keep: { command: "false" } }, untouched: 1 });
		const b = json(path.join(f.b, "mcp.json"), { mcpServers: { stay: { command: "false" } } });
		const p = f.plan({ op: "move", path: a, name: "item", destination: f.b }); f.apply(p);
		expect(JSON.parse(read(a))).toEqual({ mcpServers: { keep: { command: "false" } }, untouched: 1 });
		const target = JSON.parse(read(b));
		expect(target.mcpServers.item).toEqual({ command: "true" });
		target.mcpServers.also = { command: "pwd" }; json(b, target);
		f.undo(p);
		expect(JSON.parse(read(b))).toEqual({ mcpServers: { stay: { command: "false" }, also: { command: "pwd" } } });
		expect(JSON.parse(read(a)).mcpServers.item).toEqual({ command: "true" });
	} finally { f.close(); }
});

test("New bundle attaches selected spheres and only removes the bundle when empty", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const bundle = path.join(f.a, "new-bundle");
		const p = f.plan({ op: "new-bundle", destination: bundle, spheres: ["a", "b"] }); f.apply(p);
		// Below the home folder the spheres file keeps a path that another host can read.
		expect(JSON.parse(read(f.policy)).spheres.map((s: { bundles: string[] }) => s.bundles.at(-1))).toEqual(["~/a/new-bundle", "~/a/new-bundle"]);
		const later = write(path.join(bundle, "later"), "mine");
		f.refuse(["undo", p.id, "--yes"], /not empty/);
		expect(JSON.parse(read(f.policy)).spheres[0].bundles).toContain("~/a/new-bundle");
		fs.unlinkSync(later); f.undo(p);
		expect(exists(bundle)).toBe(false);
		expect(JSON.parse(read(f.policy)).spheres).toEqual(f.spheres);
	} finally { f.close(); }
});

test("Deny previews matching names; lifting with another deny warns and Undo preserves a concurrent field", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "same"), second = skill(f.b, "same");
		const p = f.plan({ op: "new-list", list: "one", path: file, spheres: ["a"] });
		expect(p).toMatchObject({ reach: { copies: [file, second] } });
		f.apply(p);
		f.apply(f.plan({ op: "new-list", list: "two", path: file, spheres: ["a"] }));
		const lift = f.plan({ op: "lift", list: "one", path: file });
		expect(lift.warnings.join(" ")).toContain("another list still denies");
		f.apply(lift);
		const raw = JSON.parse(read(f.policy)); raw.spheres[0].settings = { custom: true }; json(f.policy, raw);
		f.undo(lift);
		expect(JSON.parse(read(f.policy)).spheres[0].settings).toEqual({ custom: true });
		expect(JSON.parse(read(f.policy)).lists.one.items).toEqual(["skill:same"]);
	} finally { f.close(); }
});

const crashPoints = ["pending", "done", ...[0, 1].flatMap(i => ["intent", "effect", "receipt"].map(point => `${point}:${i}`)), "prepared:0"];
test.each(crashPoints)("Move and Undo recover the same inode and restore the name after %s", (point) => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const file = skill(f.a, "item"), identity = fs.statSync(path.dirname(file)).ino;
		const p = f.plan({ op: "move", path: file, destination: f.b });
		expect(f.cli(["apply", p.id, p.effect, "--yes"], undefined, point).crash).toBe("SIGKILL");
		expect(f.ok(["recover", p.id, "finish", "--yes"]).phase).toBe("done");
		const target = path.join(f.b, "skills/item");
		expect(fs.statSync(target).ino).toBe(identity);
		const undoPoint = point === "prepared:0" ? "effect:0" : point;
		expect(f.cli(["undo", p.id, "--yes"], undefined, undoPoint).crash).toBe("SIGKILL");
		const undo = f.ok(["recover", p.id]).undo!;
		f.ok(["recover", undo, "finish", "--yes"]);
		expect(fs.statSync(path.dirname(file)).ino).toBe(identity);
		expect(exists(target)).toBe(false);
	} finally { f.close(); }
});

test("Replacing from the Shelf swaps two items with the same name", () => {
	const f = fixture();
	try {
		f.grant(f.b);
		const source = skill(f.shelf, "item", "Shelf item"), target = skill(f.b, "item", "Active item");
		const other = write(path.join(f.shelf, "skills/other/SKILL.md"), "---\nname: item\n---\nUnrelated Shelf copy\n");
		const p = f.plan({ op: "replace", path: source, destination: f.b });
		f.apply(p);
		expect(read(source)).toContain("Active item");
		expect(read(target)).toContain("Shelf item");
		f.undo(p);
		expect(read(source)).toContain("Shelf item");
		expect(read(target)).toContain("Active item");
		expect(read(other)).toContain("Unrelated Shelf copy");
	} finally { f.close(); }
});

test("MCP field edits and Undo do not rewrite JSONC comments or other entries", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "mcp.jsonc"), '{\n  // Keep this comment\n  "mcpServers": {\n    "item": {"command": "old", /* keep */ "args": ["ok"]},\n    "other": {"command":"false"},\n  },\n}\n');
		const p = f.plan({ op: "edit", name: "item", path: file, fields: { command: "new" } });
		f.apply(p);
		expect(read(file)).toContain('"command": "new", /* keep */ "args": ["ok"]');
		expect(read(file)).toContain('"other": {"command":"false"}');
		f.undo(p);
		expect(read(file)).toContain('"command": "old", /* keep */ "args": ["ok"]');
		expect(read(file)).toContain("// Keep this comment");
	} finally { f.close(); }
});

test("Policy Undo leaves a later entry in the same list; a wider deny needs a new plan", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "same");
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["one"] }, f.spheres[1]], lists: { one: { items: ["skill:keep"] } } });
		const request = { op: "deny", path: file, list: "one", spheres: ["a"] };
		const p = f.plan(request); f.apply(p);
		const later = JSON.parse(read(f.policy));
		later.lists.one.items.push("skill:later"); json(f.policy, later);
		f.undo(p);
		expect(JSON.parse(read(f.policy)).lists.one.items).toEqual(["skill:keep", "skill:later"]);
		const old = f.plan(request), broader = JSON.parse(read(f.policy));
		broader.spheres[1].deny = ["one"]; json(f.policy, broader);
		f.refuse(["apply", old.id, old.effect, "--yes"], /The draft changed: review it again/);
		expect(JSON.parse(read(f.policy)).lists.one.items).toEqual(["skill:keep", "skill:later"]);
	} finally { f.close(); }
});

test("Apply requires the effect hash and requests approval again if a deny would affect a new copy", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres.map(sphere => ({ ...sphere, deny: ["Quiet"] })), lists: { Quiet: { items: [] } } });
		const approved = f.plan({ op: "other-list", path: file, list: "Quiet", action: "add" });
		f.refuse(["apply", approved.id, "--yes"], /effect hash/);
		f.refuse(["apply", approved.id, "0".repeat(64), "--yes"], /effect hash/);
		const copy = skill(f.b, "publish-docs");
		const stale = f.cli(["apply", approved.id, approved.effect, "--yes"]);
		expect(stale.status).toBe(1);
		expect(stale.reply?.refused).toBe("The draft changed: review it again");
		const replacement = stale.reply!.draft!;
		expect(replacement.id).not.toBe(approved.id);
		expect(replacement.effect).not.toBe(approved.effect);
		expect(replacement).toMatchObject({ reach: { copies: [file, copy] } });
		expect(JSON.parse(read(f.policy)).lists.Quiet.items).toEqual([]);
		f.apply(replacement);
		expect(JSON.parse(read(f.policy)).lists.Quiet.items).toEqual(["skill:publish-docs"]);
		f.undo(replacement);
		expect(JSON.parse(read(f.policy)).lists.Quiet.items).toEqual([]);
	} finally { f.close(); }
});

test("lifting an exact deny keeps the item off in the effective project settings", () => {
	const f = fixture();
	try {
		const file = skill(f.a, "publish-docs");
		write(path.join(f.aProject, ".omp/config.yml"), 'disabledExtensions: ["skill:publish-docs"]\n');
		json(f.policy, { version: 2, owner: "tools", spheres: [{ ...f.spheres[0], deny: ["Quiet"] }, f.spheres[1]],
			lists: { Quiet: { items: ["skill:publish-docs"] } } });
		const draft = f.plan({ op: "lift", path: file, list: "Quiet", spheres: ["a"] });
		expect(draft).toMatchObject({ reach: {
			spheres: [{ sphere: "a", after: { open: false, reason: "settings" } }],
			projects: [{ path: f.aProject, cells: [] }, { path: f.bProject, cells: [] }],
		} });
		expect(draft.warnings).toContain("a: skill:publish-docs stays off in omp settings");
		f.apply(draft);
		f.undo(draft);
	} finally { f.close(); }
});

test("attaching Other list shows every member it would close before Apply", () => {
	const f = fixture();
	try {
		const clicked = skill(f.a, "clicked"), existing = skill(f.a, "existing");
		json(f.policy, { version: 2, owner: "tools", spheres: f.spheres, lists: { Quiet: { items: ["skill:existing"] } } });
		const draft = f.ok(["plan", "-", "--view"], { op: "other-list", path: clicked, list: "Quiet", spheres: ["a"] });
		expect(draft).toMatchObject({ reach: { list: "Quiet", attachments: ["a"] } });
		expect(draft).toMatchObject({ changes: [{ project: f.aProject, items: [
			{ name: "clicked", path: clicked, before: "on", after: "deny" },
			{ name: "existing", path: existing, before: "on", after: "deny" },
		] }] });
		expect(JSON.parse(read(f.policy)).spheres[0].deny).toBeUndefined();
		f.ok(["apply", draft.id, draft.effect, "--yes"]);
		expect(JSON.parse(read(f.policy)).spheres[0].deny).toEqual(["Quiet"]);
		f.undo(draft);
	} finally { f.close(); }
});

test("Remove names the occupied Shelf item without offering Replace", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const first = skill(f.a, "busy"), shelf = skill(f.shelf, "busy");
		const result = f.cli(["plan", "-"], { op: "remove", path: first });
		expect(result.reply?.refused).toContain(`The Shelf already has busy at ${shelf}`);
		expect(result.reply?.refused).not.toContain("use Replace");
		expect(exists(first) && exists(shelf)).toBe(true);
	} finally { f.close(); }
});

test("retrying consent Grant and Undo after lost replies does not replay their effects", () => {
	const f = fixture();
	try {
		const { operation } = f.ok(["consent", "prepare"]) as { operation?: string };
		expect(operation).toBeTruthy();
		const input = { kind: "plain", target: f.a, operation };
		const first = f.ok(["consent", "grant", "-", "--yes"], input);
		const journal = { dir: f.rel("state", "simul", "kit-journal") };
		const blocked = withJournal(journal, () => f.cli(["consent", "grant", "-", "--yes"], input));
		expect(blocked).toMatchObject({ status: 1, reply: { retryable: true } });
		expect(f.ok(["consent", "grant", "-", "--yes"], input)).toEqual(first);
		expect(f.cli(["consent", "grant", "-", "--yes"], { ...input, target: f.b }).reply?.refused).toMatch(/different request/);
		const undo = f.ok(["consent", "undo", operation!, "--yes"]);
		const blockedUndo = withJournal(journal, () => f.cli(["consent", "undo", operation!, "--yes"]));
		expect(blockedUndo).toMatchObject({ status: 1, reply: { retryable: true } });
		expect(f.ok(["consent", "undo", operation!, "--yes"])).toEqual(undo);
		const file = skill(f.a, "busy");
		expect(f.cli(["plan", "-"], { op: "edit", path: file, fields: { description: "New text" } }).reply?.refused).toMatch(/No local consent/);
	} finally { f.close(); }
});

test("Undo restores exact skill front matter after a rename (seed 741893, case 21)", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "private-note"), original = read(file);
		const draft = f.plan({ op: "edit", path: file, fields: { name: "public-note" } });
		expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, "effect:0").crash).toBe("SIGKILL");
		f.ok(["recover", draft.id, "finish", "--yes"]);
		expect(exists(file)).toBe(false);
		f.undo(draft);
		expect(read(file)).toBe(original);
	} finally { f.close(); }
});

test("Use shows the startup blocks it lifts for a sphere with no project to check", () => {
	const f = fixture();
	try {
		const sphere = { name: "clients", auto_adds: [{ kind: "remote", value: "example.org/clients/*" }],
			settings: { disabledExtensions: ["mcp:private"], "skills.ignoredSkills": ["audit-*"], "task.disabledAgents": ["writer"] } };
		json(f.policy, { version: 2, owner: "tools", spheres: [...f.spheres, sphere], lists: {},
			editors: { simul: { based_on: { clients: { sphere: "gone", detached: true } } } } });
		const draft = f.plan({ op: "relink", name: "clients", template: "a" });
		expect(draft.warnings).toContain("clients: no project checked");
		expect(draft.proposal?.policyChanges).toEqual(expect.arrayContaining(["mcp:private", "agent:writer"].map(member =>
			expect.objectContaining({ sphere: "clients", member, before: expect.objectContaining({ open: false }), after: expect.objectContaining({ open: true }) }))));
		expect(draft.proposal?.patternChanges).toContainEqual({ sphere: "clients", list: "skills.ignoredSkills",
			member: "skill:audit-*", mode: "deny", added: false });
	} finally { f.close(); }
});

test("a replacement for an unchecked folder names new startup sources until the review removes them", () => {
	const f = fixture();
	try {
		const folder = f.rel("clients");
		const request = { op: "new-sphere", name: "clients", template: "a", destination: folder, projectFolder: path.join(folder, "future") };
		const approved = f.plan(request);
		const policy = JSON.parse(read(f.policy));
		policy.spheres[0].settings = { "skills.customDirectories": ["~/private-skills", "../relative-skills"], extensions: ["~/private-tools"] };
		json(f.policy, policy);
		const replacement = f.cli(["apply", approved.id, approved.effect, "--yes"]);
		expect(replacement.status).toBe(1);
		const gains = [
			{ setting: "skills.customDirectories", path: f.rel("private-skills") },
			{ setting: "skills.customDirectories", path: f.rel("clients", "relative-skills") },
			{ setting: "extensions", path: f.rel("private-tools") },
		];
		expect(replacement.reply?.draft?.proposal?.summary?.unknown).toBe(true);
		expect(replacement.reply?.draft?.proposal?.sourceChanges).toEqual(expect.arrayContaining(gains.map(gain =>
			expect.objectContaining({ ...gain, added: true, unchecked: true }))));
		expect(fs.existsSync(folder)).toBe(false);
		policy.spheres[0].settings["skills.customDirectories"] = [f.rel("private-skills")];
		json(f.policy, policy);
		const revised = f.plan({ ...request, reviewFrom: replacement.reply!.draft!.id });
		expect(revised.proposal?.sourceChanges).toEqual(expect.arrayContaining([
			expect.objectContaining({ ...gains[0], added: true, unchecked: true }),
			expect.objectContaining({ ...gains[1], added: false, unchecked: true }),
			expect.objectContaining({ ...gains[2], added: true, unchecked: true }),
		]));
	} finally { f.close(); }
});

test("Undo across volumes can remove the folders that the move made", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const file = skill(f.a, "item");
		const draft = f.plan({ op: "move", path: file, destination: f.b });
		f.apply(draft);
		// Another device number on record makes the Undo copy, as from a second volume.
		const pathToJournal = f.rel("state/simul/kit-journal", `${draft.id}.json`), journal = JSON.parse(read(pathToJournal));
		for (const step of journal.inverse) if (step?.type === "move") step.item.dev = "1";
		json(pathToJournal, journal);
		const undone = f.undo(draft);
		expect(undone.steps.map(step => step.type)).toContain("retire");
		expect(undone.phase).toBe("done");
		expect(read(file)).toContain("name: item");
		expect(fs.readdirSync(f.b)).toEqual([]);
	} finally { f.close(); }
});

/** An interrupted move that runs on as one across volumes: the real copy, publish and retire steps on one volume. */
function acrossVolumes(f: ReturnType<typeof fixture>, stop: (index: number) => string) {
	f.grant(f.a); f.grant(f.b);
	const file = skill(f.a, "item"), draft = f.plan({ op: "move", path: file, destination: f.b });
	const index = draft.steps.findIndex(step => step.type === "move");
	expect(f.cli(["apply", draft.id, draft.effect, "--yes"], undefined, `intent:${index}`).crash).toBe("SIGKILL");
	const pathToJournal = f.rel("state/simul/kit-journal", `${draft.id}.json`), journal = JSON.parse(read(pathToJournal));
	const move = journal.plan.steps[index];
	const stage = path.join(path.dirname(move.to), ".kit-copy"), tomb = path.join(path.dirname(move.from), ".kit-tomb");
	journal.plan.steps.splice(index, 1, { ...move, type: "copy", stage }, { ...move, type: "publish", stage }, { ...move, type: "retire", stage, tomb });
	json(pathToJournal, journal);
	expect(f.cli(["recover", draft.id, "finish", "--yes"], undefined, stop(index)).crash).toBe("SIGKILL");
	return { file, draft, tomb };
}
const hidden = (dir: string) => (fs.readdirSync(dir, { recursive: true }) as string[]).filter(name => path.basename(name).startsWith(".kit-"));

test("Put back of a finished move across volumes leaves no hidden copy and removes the folders it made", () => {
	const f = fixture();
	try {
		const { file, draft } = acrossVolumes(f, index => `receipt:${index + 2}`);
		f.ok(["recover", draft.id, "put-back", "--yes"]);
		expect(read(file)).toContain("name: item");
		expect(hidden(f.a)).toEqual([]);
		expect(fs.readdirSync(f.b)).toEqual([]);
	} finally { f.close(); }
});

test("Finish removes the rest of an original after a death inside its removal", () => {
	const f = fixture();
	try {
		const { draft, tomb } = acrossVolumes(f, () => "dropped:SKILL.md");
		expect(fs.existsSync(tomb)).toBe(true);
		expect(f.ok(["recover", draft.id]).actions).toContain("finish");
		f.ok(["recover", draft.id, "finish", "--yes"]);
		expect(fs.existsSync(tomb)).toBe(false);
	} finally { f.close(); }
});

test("Keep of a move across volumes names the hidden copy, and Put back is not offered while it is open", () => {
	const f = fixture();
	try {
		const { draft } = acrossVolumes(f, index => `receipt:${index}`);
		expect(f.ok(["recover", draft.id]).actions).not.toContain("put-back");
		const kept = f.ok(["recover", draft.id, "keep", "--yes"]) as unknown as { kept: string[] };
		expect(kept.kept).toEqual([expect.stringContaining(".kit-copy")]);
	} finally { f.close(); }
});

test("Keep of an interrupted Undo by the change's ID names the hidden copy", () => {
	const f = fixture();
	try {
		f.grant(f.a); f.grant(f.b);
		const file = skill(f.a, "item"), draft = f.plan({ op: "move", path: file, destination: f.b });
		f.apply(draft);
		const pathToJournal = f.rel("state/simul/kit-journal", `${draft.id}.json`), journal = JSON.parse(read(pathToJournal));
		for (const step of journal.inverse) if (step?.type === "move") step.item.dev = "1";
		json(pathToJournal, journal);
		expect(f.cli(["undo", draft.id, "--yes"], undefined, "receipt:0").crash).toBe("SIGKILL");
		const kept = f.ok(["recover", draft.id, "keep", "--yes"]) as unknown as { kept: string[] };
		expect(kept.kept).toEqual([expect.stringContaining(".kit-")]);
	} finally { f.close(); }
});
