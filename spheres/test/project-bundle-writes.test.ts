import { randomUUID } from "node:crypto";
import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { fixture, json, manifest, read, skill, write } from "./kit-engine-fixture";

test("a project in Other gets only its own bundle; direct attach, detach and Undo touch only the spheres file", () => {
	const f = fixture();
	try {
		const one = f.rel("other/one"), two = f.rel("other/two");
		for (const dir of [one, two]) fs.mkdirSync(dir, { recursive: true });
		write(path.join(one, ".omp/config.yml"), "skills:\n  ignoredSkills: [quiet]\n");
		const notes = skill(f.a, "notes"), quiet = skill(f.a, "quiet");
		const original = read(f.policy), untouched = manifest([one, two, f.a]);
		const request = { op: "attach-bundle", destination: f.a, inProjects: [one], projects: [two] };
		const attach = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], request);
		expect(attach).toMatchObject({ phase: "done", surprises: [] });
		expect(attach.after.projects.find(row => row.path === one)).toMatchObject({ spheres: [], bundles: [f.a] });
		const cells = attach.after.projects.find(row => row.path === one)!.cells;
		expect(cells.find(cell => cell.path === notes)?.open).toBe(true);
		expect(cells.find(cell => cell.path === quiet)?.open).toBe(false);
		expect(attach.after.projects.find(row => row.path === two)?.cells.some(cell => cell.path === notes)).toBe(false);
		expect(JSON.parse(read(f.policy))).toEqual({ ...JSON.parse(original), projects: { "~/other/one": { bundles: ["~/a"] } } });
		expect(f.ok(["history"]).entries?.find(row => row.id === attach.id)).toMatchObject({ request: { inProjects: [one] } });
		const attached = read(f.policy);
		const detach = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], { op: "detach-bundle", destination: f.a, inProjects: [one] });
		expect(detach).toMatchObject({ phase: "done", surprises: [] });
		expect(detach.after.projects.find(row => row.path === one)?.cells.some(cell => cell.path === notes)).toBe(false);
		expect(read(f.policy)).toBe(original);
		f.undo(detach);
		expect(read(f.policy)).toBe(attached);
		f.undo(attach);
		expect(read(f.policy)).toBe(original);
		expect(manifest([one, two, f.a])).toEqual(untouched);
	} finally { f.close(); }
});

test("first attach can create a policy without a sphere, but cannot replace an invalid or hand-owned file", () => {
	const f = fixture();
	try {
		const project = f.rel("other"), destination = f.rel("config/simul/kit/bundles/notes");
		fs.mkdirSync(project);
		const item = skill(destination, "notes");
		const request = { op: "attach-bundle", destination, inProjects: [project] };
		fs.unlinkSync(f.policy);
		const draft = f.plan(request);
		expect(draft.after.projects.find(row => row.path === project)?.cells.find(cell => cell.path === item)?.open).toBe(true);
		f.apply(draft);
		expect(JSON.parse(read(f.policy))).toEqual({ version: 2, owner: "tools", spheres: [],
			projects: { "~/other": { bundles: ["~/config/simul/kit/bundles/notes"] } } });
		f.undo(draft);
		expect(fs.existsSync(f.policy)).toBe(false);
		for (const text of ["{", JSON.stringify({ version: 2, owner: "hand", spheres: [] })]) {
			write(f.policy, text);
			f.refuse(["plan", "-"], /spheres file|owner/i, request);
			expect(read(f.policy)).toBe(text);
		}
	} finally { f.close(); }
});

test("project bundle edits reuse the existing key, append in order and preserve denies and unrelated data", () => {
	const f = fixture();
	try {
		const one = f.rel("bp/one"), sibling = f.rel("bp/two"), alias = f.rel("alias"), first = f.rel("first");
		for (const dir of [one, sibling, first]) fs.mkdirSync(dir);
		fs.symlinkSync(one, alias);
		const extensions = path.join(f.env.PI_CODING_AGENT_DIR, "extensions");
		fs.mkdirSync(extensions);
		fs.symlinkSync(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"), path.join(extensions, "simul-spheres.ts"));
		const file = skill(f.a, "notes"), denied = skill(f.a, "publish");
		const raw = JSON.parse(read(f.policy));
		raw.lists.Local = { items: ["skill:publish"] };
		raw.projects = { [one]: { deny: ["Local"], bundles: [first], custom: { keep: 7 } }, "~/bp/two": { custom: true } };
		raw.extra = { label: "untouched" };
		json(f.policy, raw);
		const before = read(f.policy);
		const request = { op: "attach-bundle", destination: f.a, inProjects: [alias] };
		const attach = f.plan(request);
		const project = attach.after.projects.find(row => row.path === one)!;
		expect(project).toMatchObject({ bundles: [f.b, first, f.a] });
		expect(project.cells.find(cell => cell.path === denied)?.open).toBe(false);
		expect(project.cells.find(cell => cell.path === file)?.open).toBe(true);
		for (const dir of [f.bProject, sibling])
			expect(attach.after.projects.find(row => row.path === dir)?.cells.some(cell => cell.path === file)).toBe(false);
		f.apply(attach);
		raw.projects[one].bundles.push("~/a");
		expect(JSON.parse(read(f.policy))).toEqual(raw);
		f.refuse(["plan", "-"], /already has this project bundle/, { ...request, inProjects: [one] });
		const detach = f.plan({ ...request, op: "detach-bundle" });
		f.apply(detach);
		expect(read(f.policy)).toBe(before);
		f.undo(detach);
		expect(JSON.parse(read(f.policy))).toEqual(raw);
	} finally { f.close(); }
});

test("detaching a missing bundle removes only its assignment, including duplicate spellings, and Undo restores the original bytes", () => {
	const f = fixture();
	try {
		const folder = f.rel("bp/one"), missing = f.rel("missing");
		fs.mkdirSync(folder);
		const raw = JSON.parse(read(f.policy));
		raw.projects = { "~/bp/one": { bundles: ["~/missing", missing], other: 1 }, [folder]: { bundles: [f.a, "~/missing/."] },
			"~/elsewhere": { bundles: ["~/missing"] } };
		json(f.policy, raw);
		const original = read(f.policy);
		const request = { op: "detach-bundle", destination: missing, inProjects: [folder] };
		const detach = f.plan(request);
		f.apply(detach);
		expect(JSON.parse(read(f.policy)).projects).toEqual({ "~/bp/one": { other: 1 }, [folder]: { bundles: [f.a] },
			"~/elsewhere": { bundles: ["~/missing"] } });
		f.refuse(["plan", "-"], /does not have this project bundle/, request);
		f.refuse(["plan", "-"], /cannot use this bundle/, { ...request, op: "attach-bundle" });
		f.undo(detach);
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});

test("Undo restores a pruned project before its child after another policy edit", () => {
	const f = fixture();
	try {
		fs.mkdirSync(f.rel("app/sub"), { recursive: true });
		const raw = JSON.parse(read(f.policy));
		const projects = { "~/app": { bundles: ["~/a"] }, "~/app/sub": { bundles: ["~/b"] } };
		json(f.policy, { ...raw, projects });
		const draft = f.plan({ op: "detach-bundle", destination: f.a, inProjects: [f.rel("app")] });
		f.apply(draft);
		const after = JSON.parse(read(f.policy));
		expect(Object.keys(after.projects)).toEqual(["~/app/sub"]);
		after.projects["~/other"] = { note: "kept" };
		json(f.policy, after);
		f.undo(draft);
		const restored = JSON.parse(read(f.policy)).projects;
		expect(Object.keys(restored)).toEqual(["~/app", "~/app/sub", "~/other"]);
		expect(restored).toEqual({ ...projects, "~/other": { note: "kept" } });
	} finally { f.close(); }
});

test("Stop using can remove a link after the project becomes a sphere root", () => {
	const f = fixture();
	try {
		const raw = JSON.parse(read(f.policy));
		fs.symlinkSync(f.b, f.rel("alias"));
		json(f.policy, { ...raw, projects: { "~/ap": { bundles: ["~/alias"] } } });
		const request = { destination: f.rel("alias"), inProjects: [f.aProject] };
		f.refuse(["plan", "-"], /not home, a sphere folder/, { ...request, op: "attach-bundle" });
		const draft = f.plan({ ...request, op: "detach-bundle" });
		f.apply(draft);
		expect(JSON.parse(read(f.policy))).toEqual(raw);
		expect(fs.realpathSync(f.rel("alias"))).toBe(f.b);
	} finally { f.close(); }
});

test("a sphere attachment survives project detach and the draft explains why the bundle still loads", () => {
	const f = fixture();
	try {
		const folder = f.rel("ap/one"), file = skill(f.a, "notes");
		fs.mkdirSync(folder);
		const request = { op: "detach-bundle", destination: f.a, inProjects: [folder] };
		f.refuse(["plan", "-"], /does not have this project bundle/, request);
		const raw = JSON.parse(read(f.policy));
		json(f.policy, { ...raw, projects: { "~/ap/one": { bundles: ["~/a"] } } });
		const before = read(f.policy);
		const draft = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"], request);
		expect(draft.phase).toBe("planned");
		expect(draft.surprises?.some(line => line.includes("still gets"))).toBe(true);
		expect(draft.after.projects.find(row => row.path === folder)?.cells.find(cell => cell.path === file)?.open).toBe(true);
		expect(read(f.policy)).toBe(before);
		f.apply(draft);
		expect(JSON.parse(read(f.policy))).toEqual(raw);
	} finally { f.close(); }
});

test("a second project reached below the target requires review, and a stale draft cannot overwrite a changed assignment", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), nested = f.rel("app/tools");
		fs.mkdirSync(nested, { recursive: true });
		skill(f.a, "notes");
		const before = read(f.policy);
		const draft = f.ok(["plan", "-", `--direct=${randomUUID()}`, "--yes"],
			{ op: "attach-bundle", destination: f.a, inProjects: [folder], projects: [nested] });
		expect(draft.phase).toBe("planned");
		expect(draft.surprises?.some(line => line.includes(nested))).toBe(true);
		expect(read(f.policy)).toBe(before);
		const changed = { ...JSON.parse(before), projects: { "~/app": { bundles: [f.b] } } };
		json(f.policy, changed);
		f.refuse(["apply", draft.id, draft.effect, "--yes"], /draft changed/i);
		expect(JSON.parse(read(f.policy))).toEqual(changed);
	} finally { f.close(); }
});

test("Kit refuses broad, mixed or invalid scopes and unknown, managed or non-sphere bundles", () => {
	const f = fixture();
	try {
		const folder = f.rel("app"), alias = f.rel("root-link"), ancestor = f.rel("group");
		fs.mkdirSync(folder);
		fs.mkdirSync(ancestor);
		fs.symlinkSync(f.aProject, alias);
		const raw = JSON.parse(read(f.policy));
		raw.spheres[0].auto_adds = [{ kind: "folder", value: "~/group/sub" }];
		raw.spheres[0].bundles.push(f.aProject, ancestor);
		json(f.policy, raw);
		json(path.join(f.b, "kit-source.json"), { version: 1, kind: "kit-source", removed: true });
		const original = read(f.policy);
		const request = { op: "attach-bundle", destination: f.a, inProjects: [folder] };
		for (const inProjects of [[], [folder, folder], folder, null])
			f.refuse(["plan", "-"], /one project/, { ...request, inProjects });
		for (const op of ["attach-bundle", "detach-bundle"])
			f.refuse(["plan", "-"], /one project/, { ...request, op, spheres: ["b"] });
		f.refuse(["plan", "-"], /one project/, { op: "detach-bundle", destination: f.a, spheres: ["a"] });
		for (const dir of ["/", f.root, f.aProject, alias, ancestor])
			f.refuse(["plan", "-"], /not home, a sphere folder/, { ...request, inProjects: [dir] });
		f.refuse(["plan", "-"], /existing project folder/, { ...request, inProjects: [f.rel("missing")] });
		f.refuse(["plan", "-"], /absolute path/, { ...request, inProjects: ["app"] });
		f.refuse(["plan", "-"], /absolute path/, { ...request, destination: "~/a" });
		for (const destination of [f.shelf, f.env.PI_CODING_AGENT_DIR, folder, f.b, f.aProject, ancestor])
			f.refuse(["plan", "-"], /cannot use this bundle/, { ...request, destination });
		expect(read(f.policy)).toBe(original);
	} finally { f.close(); }
});
