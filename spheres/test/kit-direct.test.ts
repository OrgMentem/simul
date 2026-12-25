import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { enableSurprises, projectChanges } from "../src/kit/engine/plan";

type Refusal = { refused: string; field?: string; fieldChanged?: boolean };
const refusal = (reply: unknown) => reply as Refusal;

test("an edit applies without a draft, and Undo restores the file", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), text = read(file);
		const p = f.plan({ op: "edit", path: file, name: "notes", kind: "skill", fields: { description: "Edited in place" },
			expected: { description: "A short description" }, expectedPresent: { description: true } });
		expect(p).toMatchObject({ surprises: [] });
		f.apply(p);
		expect(read(file)).toContain("description: \"Edited in place\"");
		f.undo(p);
		expect(read(file)).toBe(text);
	} finally { f.close(); }
});

test("a field that changed on disk, an empty name and a taken name refuse at their field", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes");
		skill(f.a, "taken");
		write(file, read(file).replace("A short description", "Changed by hand"));
		const changed = refusal(f.refuse(["plan", "-"], /The field description changed/, { op: "edit", path: file, name: "notes", kind: "skill",
			fields: { description: "Mine" }, expected: { description: "A short description" }, expectedPresent: { description: true } }));
		expect(changed).toMatchObject({ field: "description", fieldChanged: true });
		expect(refusal(f.refuse(["plan", "-"], /Enter a name/, { op: "edit", path: file, name: "notes", kind: "skill", fields: { name: "" } })))
			.toMatchObject({ field: "name" });
		const taken = refusal(f.refuse(["plan", "-"], /already in/, { op: "edit", path: file, name: "notes", kind: "skill", fields: { name: "taken" } }));
		expect(taken.field).toBe("name");
		expect(taken.fieldChanged).toBeUndefined();
		const rule = write(path.join(f.a, "rules/rule.md"), '---\ncondition: "a"\n---\nBody\n');
		expect(refusal(f.refuse(["plan", "-"], /regular expression/, { op: "edit", path: rule, name: "rule", kind: "rule", fields: { condition: ["("] } })))
			.toMatchObject({ field: "condition" });
	} finally { f.close(); }
});

test("a rename that a used list matches, or that shares a name, is a surprise", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old"), other = skill(f.b, "rival");
		expect(f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "plain" } }).surprises).toEqual([]);
		const raw = JSON.parse(read(f.policy));
		raw.lists = { quiet: { items: ["skill:new"] }, unused: { items: ["skill:old"] } };
		raw.spheres[0].deny = ["quiet"];
		json(f.policy, raw);
		expect(f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "new" } }).surprises)
			.toEqual(["List quiet matches skill:new but not skill:old"]);
		expect(f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "rival" } }).surprises)
			.toEqual([`Another skill named rival: ${other}`]);
	} finally { f.close(); }
});

test("a rename that omp's off settings name is a surprise, either way", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old");
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].settings = { disabledExtensions: ["skill:old"], "skills.ignoredSkills": ["gone-*"] };
		json(f.policy, raw);
		const rename = (name: string) => f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name } }).surprises;
		expect(rename("new")).toEqual([`omp settings turn off skill:old but not skill:new (sphere ${raw.spheres[0].name})`]);
		// Off under both names: nothing changes.
		expect(rename("gone-new")).toEqual([]);
		delete raw.spheres[0].settings.disabledExtensions;
		json(f.policy, raw);
		expect(rename("gone-new")).toEqual([`omp settings turn off skill:gone-new but not skill:old (sphere ${raw.spheres[0].name})`]);
	} finally { f.close(); }
});

test("a rename asks about omp's off settings only where they change what a session with the item gets", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "old"), initial = JSON.parse(read(f.policy));
		const surprises = (edit?: (raw: typeof initial) => void) => {
			const raw = structuredClone(initial);
			edit?.(raw);
			json(f.policy, raw);
			return f.plan({ op: "edit", path: file, name: "old", kind: "skill", fields: { name: "new" } }).surprises;
		};
		const off = { disabledExtensions: ["skill:old"] };
		const line = `omp settings turn off skill:old but not skill:new`;
		// Sphere b does not get the bundle of sphere a.
		expect(surprises(raw => { raw.spheres[1].settings = off; })).toEqual([]);
		// A list alone says its own line, and no omp setting does.
		expect(surprises(raw => { raw.lists = { quiet: { items: ["skill:old"] } }; raw.spheres[0].deny = ["quiet"]; }))
			.toEqual(["List quiet matches skill:old but not skill:new"]);
		// Off under both names: the global settings turn both off, and the sphere the old one again.
		const config = write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), "disabledExtensions: ['skill:old', 'skill:new']\n");
		expect(surprises(raw => { raw.spheres[0].settings = off; })).toEqual([]);
		fs.rmSync(config);
		const project = write(path.join(f.aProject, ".omp/settings.json"), JSON.stringify(off));
		expect(surprises()).toEqual([expect.stringContaining(line)]);
		fs.rmSync(project);
		// An empty and a comment-only config set nothing.
		write(config, "");
		write(path.join(f.aProject, ".omp/config.yml"), "# nothing here\n");
		expect(surprises()).toEqual([]);
		fs.rmSync(config);
		write(path.join(f.aProject, ".omp/config.yml"), "disabledExtensions: [");
		expect(surprises()).toEqual([expect.stringMatching(/^Kit cannot read omp's settings /)]);
	} finally { f.close(); }
});

test("Delete sends a bundle skill straight to the Trash and Undo restores its folder", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), text = read(file);
		const draft = f.plan({ op: "delete", path: file, name: "notes", kind: "skill" });
		expect(draft.surprises).toEqual([]);
		f.apply(draft);
		expect(fs.existsSync(path.dirname(file))).toBe(false);
		expect(fs.existsSync(f.shelf)).toBe(false);
		f.undo(draft);
		expect(read(file)).toBe(text);
	} finally { f.close(); }
});

test("New bundle, New list, Delete and a Kit folder without a Shelf apply without a draft", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const bundle = path.join(f.a, "fresh");
		const created = f.plan({ op: "new-bundle", destination: bundle, spheres: ["a"] });
		expect(created.surprises).toEqual([]);
		f.apply(created);
		expect(fs.statSync(bundle).isDirectory()).toBe(true);
		const file = skill(f.a, "listed");
		expect(f.plan({ op: "new-list", path: file, list: "Quiet", spheres: ["a"] }).surprises).toEqual([]);
		expect(f.plan({ op: "new-list", path: file, list: "Quiet", spheres: ["a"], restricted: true }).surprises?.length).toBeGreaterThan(0);
		const raw = JSON.parse(read(f.policy));
		raw.lists = { Shared: { items: [] } };
		raw.spheres[1].deny = ["Shared"];
		json(f.policy, raw);
		expect(f.plan({ op: "other-list", path: file, list: "Shared", spheres: ["a"] }).surprises).toContain("b: also uses list Shared");
		const remove = f.plan({ op: "remove", path: file });
		f.apply(remove);
		const shelved = path.join(f.shelf, "skills/listed/SKILL.md"), text = read(shelved);
		const trashed = f.plan({ op: "delete", path: shelved });
		expect(trashed.surprises).toEqual([]);
		f.apply(trashed);
		expect(fs.existsSync(shelved)).toBe(false);
		f.undo(trashed);
		expect(read(shelved)).toBe(text);
		// A Shelf moves with the folder: that keeps its draft.
		expect(f.plan({ op: "setup-folder" }).surprises).toBeUndefined();
	} finally { f.close(); }
});

test("a Kit folder with no Shelf to move has no surprise", () => {
	const f = fixture();
	try {
		const setup = f.plan({ op: "setup-folder" });
		expect(setup.surprises).toEqual([]);
		f.apply(setup);
		expect(fs.statSync(f.rel("config/simul/kit/shelf")).isDirectory()).toBe(true);
	} finally { f.close(); }
});

test("Turn on takes enabled: false out of a skill and an MCP server at once, and Undo restores each file byte for byte", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "skills/legacy/SKILL.md"), "---\nname: legacy\ndescription: Old setup\n# kept off on purpose\nenabled: false\n---\nContent\n");
		const text = read(file);
		const on = f.plan({ op: "edit", path: file, name: "legacy", kind: "skill", fields: { enabled: null },
			expected: { enabled: false }, expectedPresent: { enabled: true } });
		expect(on.surprises).toEqual([]);
		f.apply(on);
		expect(read(file)).toBe("---\nname: legacy\ndescription: Old setup\n# kept off on purpose\n---\nContent\n");
		f.undo(on);
		expect(read(file)).toBe(text);
		const config = write(path.join(f.a, "mcp.json"), '{\n  // Servers for a\n  "mcpServers": {\n    "sentry": { "command": "npx", "enabled": false },\n'
			+ '    "github": { "command": "gh", "enabled": false }\n  }\n}\n');
		const before = read(config);
		const server = f.plan({ op: "edit", path: config, name: "sentry", kind: "mcp", fields: { enabled: null },
			expected: { enabled: false }, expectedPresent: { enabled: true } });
		expect(server.surprises).toEqual([]);
		f.apply(server);
		const after = Bun.JSONC.parse(read(config)) as { mcpServers: Record<string, Record<string, unknown>> };
		expect(after.mcpServers.sentry).toEqual({ command: "npx" });
		// The other server in the file stays off.
		expect(after.mcpServers.github).toEqual({ command: "gh", enabled: false });
		expect(read(config)).toContain("// Servers for a");
		f.undo(server);
		expect(read(config)).toBe(before);
		// A file someone turned on by hand meanwhile: the field changed, and nothing is written.
		write(file, text.replace("enabled: false\n", ""));
		expect(refusal(f.refuse(["plan", "-"], /The field enabled changed/, { op: "edit", path: file, name: "legacy", kind: "skill",
			fields: { enabled: null }, expected: { enabled: false }, expectedPresent: { enabled: true } }))).toMatchObject({ field: "enabled", fieldChanged: true });
		expect(refusal(f.refuse(["plan", "-"], /enabled must be true or false/, { op: "edit", path: file, name: "legacy", kind: "skill", fields: { enabled: "no" } })))
			.toMatchObject({ field: "enabled" });
	} finally { f.close(); }
});

test("Always is a rule's switch: off takes alwaysApply out, on writes it, and Undo restores the file", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const rule = write(path.join(f.a, "rules/corpus.md"), "---\nalwaysApply: true\nglobs: [\"corpus/**\"]\n---\nEvery corpus note\n");
		const text = read(rule);
		const off = f.plan({ op: "edit", path: rule, name: "corpus", kind: "rule", fields: { alwaysApply: null },
			expected: { alwaysApply: true }, expectedPresent: { alwaysApply: true } });
		expect(off.surprises).toEqual([]);
		f.apply(off);
		expect(read(rule)).toBe("---\nglobs: [\"corpus/**\"]\n---\nEvery corpus note\n");
		f.undo(off);
		expect(read(rule)).toBe(text);
		const plain = write(path.join(f.a, "rules/plain.md"), "---\ndescription: Plain\n---\nBody\n");
		const on = f.plan({ op: "edit", path: plain, name: "plain", kind: "rule", fields: { alwaysApply: true }, expectedPresent: { alwaysApply: false } });
		f.apply(on);
		expect(read(plain)).toBe("---\ndescription: Plain\nalwaysApply: true\n---\nBody\n");
		expect(refusal(f.refuse(["plan", "-"], /alwaysApply must be true or false/, { op: "edit", path: plain, name: "plain", kind: "rule",
			fields: { alwaysApply: "yes" } }))).toMatchObject({ field: "alwaysApply" });
	} finally { f.close(); }
});

test("Also use attaches a bundle to one sphere at once, a sphere linked to it is a surprise, and Undo restores the spheres file", () => {
	const f = fixture();
	try {
		skill(f.a, "shared-notes");
		const before = read(f.policy);
		const attach = f.plan({ op: "attach-bundle", destination: f.a, spheres: ["b"] });
		expect(attach.surprises).toEqual([]);
		f.apply(attach);
		expect(JSON.parse(read(f.policy)).spheres[1].bundles).toEqual([f.b, "~/a"]);
		f.undo(attach);
		expect(read(f.policy)).toBe(before);
		f.refuse(["plan", "-"], /a already uses this bundle/, { op: "attach-bundle", destination: f.a, spheres: ["a"] });
		f.refuse(["plan", "-"], /does not attach this bundle/, { op: "attach-bundle", destination: f.shelf, spheres: ["b"] });
		// A sphere that also uses b gets the bundle too: that is no part of the gesture.
		const linked = f.rel("cp");
		fs.mkdirSync(linked);
		const raw = JSON.parse(before);
		raw.spheres.push({ name: "c", projects_folder: linked, bundles: [], also_use: ["b"] });
		json(f.policy, raw);
		const widened = f.plan({ op: "attach-bundle", destination: f.a, spheres: ["b"] });
		expect(widened.surprises?.some(line => line.startsWith(`${linked}: shared-notes`))).toBe(true);
	} finally { f.close(); }
});

test("Turn on is a surprise when it renames, shadows or turns off another item", () => {
	const cell = (path: string, extra: Record<string, unknown> = {}) =>
		({ path, name: "docs", kind: "skill" as const, open: true, reason: "", list: null, ...extra });
	const before = [{ path: "/p", checked: true, cells: [cell("/a/skills/docs/SKILL.md"), cell("/b/skills/docs/SKILL.md", { open: false, reason: "disabled in file" })] }];
	const after = [{ path: "/p", checked: true, cells: [cell("/a/skills/docs/SKILL.md", { loadedAs: "a/docs" }), cell("/b/skills/docs/SKILL.md")] }];
	const changes = projectChanges(before, after);
	// The skill that already loaded now loads under another name: the change says so.
	expect(changes[0].items).toContainEqual(expect.objectContaining({ path: "/a/skills/docs/SKILL.md", loadedBefore: "docs", loadedAfter: "a/docs" }));
	const asked = { path: "/b/skills/docs/SKILL.md", kind: "skill", name: "docs" };
	expect(enableSurprises({ changes }, asked)).toEqual(["/p: docs → a/docs"]);
	// The item turned on alone, under its own name: no surprise, and Kit applies at once.
	expect(enableSurprises({ changes: [{ project: "/p", items: [{ ...asked, before: "disabled in file", after: "on" }] }] }, asked)).toEqual([]);
	// Turned on but shadowed: a surprise.
	expect(enableSurprises({ changes: [{ project: "/p", items: [{ ...asked, before: "disabled in file", after: "shadowed", shadowedBy: "/a/skills/docs/SKILL.md" }] }] }, asked))
		.toEqual(["/p: docs disabled in file → shadowed by /a/skills/docs/SKILL.md"]);
});

test("Also use names a sphere that gets the bundle through the chosen one even when it has no project to check", () => {
	const f = fixture();
	try {
		skill(f.a, "shared-notes");
		const raw = JSON.parse(read(f.policy));
		raw.spheres.push({ name: "marker", bundles: [], also_use: ["b"] });
		json(f.policy, raw);
		const attach = f.plan({ op: "attach-bundle", destination: f.a, spheres: ["b"] });
		expect(attach.surprises).toContain("marker also gets a");
		expect(f.plan({ op: "attach-bundle", destination: f.a, spheres: ["b", "marker"] }).surprises).not.toContain("marker also gets a");
	} finally { f.close(); }
});

test("Turn on of an item that starts to load under another name is a surprise", () => {
	const cell = (path: string, extra: Record<string, unknown> = {}) =>
		({ path, name: "docs", kind: "skill" as const, open: true, reason: "", list: null, ...extra });
	const asked = { path: "/b/skills/docs/SKILL.md", kind: "skill", name: "docs" };
	const changes = projectChanges([{ path: "/p", checked: true, cells: [cell(asked.path, { open: false, reason: "disabled in file" })] }],
		[{ path: "/p", checked: true, cells: [cell(asked.path, { loadedAs: "b/docs" })] }]);
	expect(enableSurprises({ changes }, asked)).toEqual(["/p: docs disabled in file → on as b/docs"]);
});

test("Turn on names each sphere where another item of the same name already loads, checked or marker-only", () => {
	const f = fixture();
	try {
		const hidden = f.rel("hidden-kit");
		fs.mkdirSync(hidden, { recursive: true });
		for (const dir of [f.a, f.b, hidden, f.rel("omp")]) f.grant(dir);
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].bundles = [f.a, f.b];
		// A sphere that only a marker selects: no projects folder for Kit to check.
		raw.spheres.push({ name: "marked", bundles: [hidden], auto_adds: [{ kind: "marker", value: "marked" }] });
		json(f.policy, raw);
		skill(f.a, "docs");
		const off = write(path.join(f.b, "skills/docs/SKILL.md"), "---\nname: docs\ndescription: Docs in b\nenabled: false\n---\nContent\n");
		const turnOn = (file: string, name: string) => f.plan({ op: "edit", path: file, name, kind: "skill", fields: { enabled: null },
			expected: { enabled: false }, expectedPresent: { enabled: true } });
		expect(turnOn(off, "docs").surprises).toContain(`a: another skill named docs loads there (${path.join(f.a, "skills/docs/SKILL.md")})`);
		skill(hidden, "docs-global");
		const global = write(f.rel("omp/skills/docs-global/SKILL.md"), "---\nname: docs-global\ndescription: Global docs\nenabled: false\n---\nContent\n");
		expect(turnOn(global, "docs-global").surprises).toContain(`marked: another skill named docs-global loads there (${path.join(hidden, "skills/docs-global/SKILL.md")})`);
		// Alone, under its own name: no surprise, so Kit applies at once.
		const alone = write(path.join(f.b, "skills/solo/SKILL.md"), "---\nname: solo\ndescription: Solo\nenabled: false\n---\nContent\n");
		expect(turnOn(alone, "solo").surprises).toEqual([]);
	} finally { f.close(); }
});

test("Turn on counts the home ~/.agents skills in every sphere, a marker-only one too", () => {
	const f = fixture();
	try {
		f.grant(f.rel("omp"));
		const raw = JSON.parse(read(f.policy));
		raw.spheres.push({ name: "marked", bundles: [], auto_adds: [{ kind: "marker", value: "marked" }] });
		json(f.policy, raw);
		const home = skill(f.rel(".agents"), "docs");
		const global = write(f.rel("omp/skills/docs/SKILL.md"), "---\nname: docs\ndescription: Global docs\nenabled: false\n---\nContent\n");
		const on = f.plan({ op: "edit", path: global, name: "docs", kind: "skill", fields: { enabled: null },
			expected: { enabled: false }, expectedPresent: { enabled: true } });
		expect(on.surprises).toContain(`marked: another skill named docs loads there (${home})`);
	} finally { f.close(); }
});

/** Sphere c has no projects folder, so no project is checked for it: it gets `bundle` and b's bundle. */
function addMarkerSphere(f: ReturnType<typeof fixture>, bundles: string[]) {
	const raw = JSON.parse(read(f.policy));
	raw.spheres.push({ name: "c", bundles });
	json(f.policy, raw);
}

test("a Delete or a Move that lets another copy take over in a sphere with no project is a surprise", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		const first = skill(f.a, "one"), second = skill(f.a, "two"), copy = skill(f.b, "two", "The other copy");
		addMarkerSphere(f, [f.a, f.b]);
		const items = [{ path: first, name: "one", kind: "skill" }, { path: second, name: "two", kind: "skill" }];
		const surprise = `c: another skill named two loads there (${copy})`;
		expect(f.plan({ op: "delete", items }).surprises).toEqual([surprise]);
		expect(f.plan({ op: "delete", ...items[1] }).surprises).toEqual([surprise]);
		expect(f.plan({ op: "delete", ...items[0] }).surprises).toEqual([]);
		expect(f.plan({ op: "remove", path: second }).surprises).toContain(surprise);
	} finally { f.close(); }
});

test("a Move into a bundle that a list keeps off in a sphere is a surprise, and each losing sphere is named", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		const one = skill(f.a, "one"), two = skill(f.a, "two");
		addMarkerSphere(f, [f.b]);
		const raw = JSON.parse(read(f.policy));
		raw.lists = { quiet: { items: ["skill:two"] } };
		raw.spheres[2].deny = ["quiet"];
		json(f.policy, raw);
		const draft = f.plan({ op: "move", items: [{ path: one, name: "one", kind: "skill" }, { path: two, name: "two", kind: "skill" }], destination: f.b });
		expect(draft.surprises).toEqual(["c: a list or omp setting keeps two off"]);
		expect(draft.loses).toEqual([{ sphere: "a", items: 2 }]);
	} finally { f.close(); }
});

test("filing a learned skill is a surprise when a same-named skill loads where it went or stayed", () => {
	const f = fixture();
	try {
		fs.mkdirSync(path.join(f.bProject, ".agents"));
		f.grant(path.join(f.bProject, ".agents"));
		write(f.rel("omp/managed-skills/csv/SKILL.md"), "---\nname: csv\ndescription: Learned\n---\nBody\n");
		const plain = f.plan({ op: "file-in", name: "csv", learnedSphere: "b" });
		expect(plain.surprises).toEqual([]);
		const copy = skill(f.a, "csv", "A written one");
		const draft = f.plan({ op: "file-in", name: "csv", learnedSphere: "b" });
		expect(draft.surprises).toContain(`a: another skill named csv loads there (${copy})`);
		expect(draft.loses).toEqual([{ sphere: "a", items: 1 }]);
	} finally { f.close(); }
});

test("a move or a delete that adds or removes a file a marker names is a surprise", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		f.grant(f.b);
		const file = skill(f.a, "notes"), arrived = path.join(path.basename(f.b), "skills/notes");
		const raw = JSON.parse(read(f.policy));
		raw.spheres.push({ name: "c", auto_adds: [{ kind: "marker", value: arrived }] });
		json(f.policy, raw);
		const request = { path: file, name: "notes", kind: "skill" };
		const line = `c: this changes which projects its marker ${arrived} matches`;
		expect(f.plan({ ...request, op: "move", destination: f.b }).surprises).toContain(line);
		expect(f.plan({ ...request, op: "delete" }).surprises).toEqual([]);
		raw.spheres.at(-1).auto_adds = [{ kind: "marker", value: path.join(path.basename(f.a), "skills/notes/SKILL.md") }];
		json(f.policy, raw);
		expect(f.plan({ ...request, op: "delete" }).surprises).toEqual([`c: this changes which projects its marker ${path.basename(f.a)}/skills/notes/SKILL.md matches`]);
	} finally { f.close(); }
});

test("a Delete counts no loss for a skill that the global omp config keeps off", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		write(path.join(f.env.PI_CODING_AGENT_DIR, "config.yml"), "skills:\n  ignoredSkills: [quiet-*]\n");
		const items = ["quiet-one", "quiet-two"].map(name => ({ name, path: skill(f.a, name), kind: "skill" }));
		expect(f.plan({ op: "delete", items }).loses).toBeUndefined();
		const heard = skill(f.a, "heard");
		expect(f.plan({ op: "delete", path: heard, name: "heard", kind: "skill" }).loses).toEqual([{ sphere: "a", items: 1 }]);
	} finally { f.close(); }
});

test("Apply refuses when another host claims the Kit while it waits for the lock", async () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), lock = `${f.policy}.lock`;
		const draft = f.plan({ op: "delete", path: file, name: "notes", kind: "skill" });
		const helper = path.join(import.meta.dir, "../tools/spheres-write.sh");
		expect(Bun.spawnSync(["/bin/sh", helper, "--lock", lock, String(process.pid), ""]).exitCode).toBe(0);
		const child = Bun.spawn([process.execPath, "-e", `const { kitWriteCli } = await import(${JSON.stringify(path.join(import.meta.dir, "../src/kit/engine/cli"))}); process.exit(kitWriteCli(process.argv.slice(1), true))`,
			"--", "apply", draft.id, draft.effect, "--yes"], { env: f.env, stdout: "pipe", stderr: "pipe" });
		// The apply's own lock helper waits for ours: it has passed every check that runs before the lock.
		while (Bun.spawnSync(["pgrep", "-f", `spheres-write.sh --lock ${lock} ${child.pid}`]).exitCode !== 0 && child.exitCode === null) await Bun.sleep(20);
		const raw = JSON.parse(read(f.policy));
		raw.editors = { simul: { kit_owner: { id: "another-host-id", name: "studio" } } };
		json(f.policy, raw);
		fs.rmSync(lock, { recursive: true });
		const reply = JSON.parse(await new Response(child.stdout).text()) as Refusal;
		expect(reply.refused).toBe("This Kit is managed on studio");
		expect(fs.existsSync(file)).toBe(true);
	} finally { f.close(); }
}, 120_000);

test.if(process.platform === "darwin")("Move to Kit names an extended attribute and a plaintext secret, which Undo or Git would not keep safe", () => {
	const f = fixture();
	try {
		const own = path.join(f.aProject, ".agents"), file = skill(own, "item");
		f.grant(own);
		f.apply(f.plan({ op: "setup-folder" }));
		expect(f.plan({ op: "adopt-bundle", path: own }).surprises?.join("\n")).not.toMatch(/attributes|secret/);
		expect(Bun.spawnSync(["xattr", "-w", "com.example.note", "1", file]).exitCode).toBe(0);
		const token = "ghp_" + "S8kitFixtureT0ken9w8e7r6t5y4u3i2";
		write(path.join(own, "skills/item/run.sh"), `export GITHUB_TOKEN=${token}\n`);
		const draft = f.plan({ op: "adopt-bundle", path: own });
		expect(draft.surprises).toContain("Undo cannot put back extended attributes or access lists: skills/item/SKILL.md (com.example.note)");
		expect(draft.surprises?.join("\n")).toMatch(/Possible plaintext secret moves to the Kit folder: skills\/item\/run\.sh line 1 /);
		expect(JSON.stringify(draft)).not.toContain(token);
	} finally { f.close(); }
});

test.if(process.platform === "darwin")("Move to Kit keeps its draft for an access control list and for a secret in text it has to decode or cannot read", () => {
	const f = fixture();
	try {
		const own = path.join(f.aProject, ".agents"), file = skill(own, "item"), dir = path.dirname(file);
		f.grant(own);
		f.apply(f.plan({ op: "setup-folder" }));
		const warned = () => (f.plan({ op: "adopt-bundle", path: own }).surprises ?? []).filter(line => /put back|secret/.test(line));
		// An image holds zero bytes and no text to check.
		fs.writeFileSync(path.join(dir, "logo.png"), Buffer.from("\x89PNG\r\n\x1a\n\0\0\0\rIHDR", "latin1"));
		expect(warned()).toEqual([]);
		expect(Bun.spawnSync(["/bin/chmod", "+a", "everyone allow read", file]).exitCode).toBe(0);
		const token = "ghp_" + "S8kitFixtureT0ken9w8e7r6t5y4u3i2";
		fs.writeFileSync(path.join(dir, "run.ps1"), Buffer.from(`\ufeff$env:GITHUB_TOKEN = "${token}"\n`, "utf16le"));
		// A PDF and a zip hold zero bytes and are known binary files.
		fs.writeFileSync(path.join(dir, "guide.pdf"), Buffer.from("%PDF-1.7\n\0\0", "latin1"));
		fs.writeFileSync(path.join(dir, "assets.zip"), Buffer.from("PK\x03\x04\x14\0\0\0", "latin1"));
		// A zip keeps a small file as it is: the scan reads its bytes.
		fs.writeFileSync(path.join(dir, "stored.zip"), Buffer.from(`PK\x03\x04\x14\0\0\0\nGITHUB_TOKEN=${token}\n`, "latin1"));
		// The same text with no byte-order mark: the scan cannot tell what it reads.
		fs.writeFileSync(path.join(dir, "notes.txt"), Buffer.from(token, "utf16le"));
		expect(warned()).toEqual([
			"Undo cannot put back extended attributes or access lists: skills/item/SKILL.md (an access control list)",
			expect.stringMatching(/^Possible plaintext secret moves to the Kit folder: skills\/item\/run\.ps1 line 1 .*, skills\/item\/stored\.zip line 2 /),
			"Kit cannot check for a secret in: skills/item/notes.txt",
		]);
	} finally { f.close(); }
});

test("a Delete sees the namesake that a sphere's own allow list keeps on", () => {
	const f = fixture();
	try {
		const other = f.rel("other");
		const file = skill(f.a, "review-note"), copy = skill(other, "review-note");
		f.grant(f.a);
		const raw = JSON.parse(read(f.policy));
		raw.lists = { reviews: { restricted: true, items: ["skill:review-*"] } };
		raw.spheres.push({ name: "c", auto_adds: [{ kind: "marker", value: ".reviews" }], bundles: [f.a, other], allow: ["reviews"] });
		json(f.policy, raw);
		expect(f.plan({ op: "delete", path: file, name: "review-note", kind: "skill" }).surprises)
			.toContain(`c: another skill named review-note loads there (${copy})`);
	} finally { f.close(); }
});

test.if(process.platform === "darwin")("Move to Kit takes an inherited access list that the Kit folder passes on too", () => {
	const f = fixture();
	const inherit = (folder: string) => expect(Bun.spawnSync(["/bin/chmod", "+a", "everyone allow read,file_inherit,directory_inherit", folder]).exitCode).toBe(0);
	try {
		const own = path.join(f.aProject, ".agents");
		inherit(f.aProject);
		const file = skill(own, "item");
		f.grant(own);
		const flagged = () => (f.plan({ op: "adopt-bundle", path: own }).surprises ?? []).filter(line => /access lists/.test(line));
		f.apply(f.plan({ op: "setup-folder" }));
		// Only the source folder passes it on: the copy would lose it.
		inherit(own);
		expect(flagged()).toEqual([expect.stringContaining("skills (an access control list)")]);
		const kit = path.join(f.rel("config/simul/kit"), "bundles");
		inherit(kit);
		fs.rmSync(path.join(own, "skills"), { recursive: true });
		expect(Bun.spawnSync(["/bin/chmod", "-N", own]).exitCode).toBe(0);
		inherit(own);
		skill(own, "item");
		expect(Bun.spawnSync(["/bin/ls", "-le", file]).stdout.toString()).toContain("inherited allow read");
		expect(flagged()).toEqual([]);
		// Undo stages its copy beside the source folder: without the entry there, the copy would lose it.
		expect(Bun.spawnSync(["/bin/chmod", "-N", f.aProject]).exitCode).toBe(0);
		expect(flagged()).not.toEqual([]);
	} finally { f.close(); }
});
