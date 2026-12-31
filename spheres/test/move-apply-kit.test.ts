import * as fs from "node:fs";
import * as path from "node:path";
import { spawnSync } from "node:child_process";
import { afterEach, expect, test } from "bun:test";
import { cli, fixture, put, type Fixture } from "./move-fixture.ts";
import { beginAdoption, kitCommand } from "./move-apply-fixture.ts";
import type { Journal } from "../src/move/apply.ts";
import { digest, type Plan } from "../src/move/common.ts";
import { skill } from "./kit-engine-fixture.ts";
import { planStartup } from "../src/plan.ts";
import { readSpheresFile } from "../src/spheres-file.ts";
import { relocation } from "../src/kit/relocate.ts";
import { EMPTY_SPHERES_FILE } from "../src/edit.ts";
import { evidence } from "../src/kit/engine/disk.ts";
import { checkedPatch, type Step } from "../src/kit/engine/steps.ts";
import { toolProblem } from "../src/kit/secret-steps.ts";
import { randomUUID } from "node:crypto";

let f: Fixture | undefined;
afterEach(() => { f?.cleanup(); f = undefined; });

test("moving a sphere's projects folder keeps its adopted bundle attached", () => {
	f = fixture();
	const kit = path.join(f.config, "simul", "kit");
	const source = path.join(f.from, ".agents"), store = path.join(kit, "bundles", "app", "skills");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
		editors: { simul: { kit_folder: kit, adopted_bundles: { app: { source, entries: ["skills"], sphere: "work" } } } } });
	put(path.join(store, "kept", "SKILL.md"), "---\nname: kept\n---\n");
	fs.mkdirSync(source, { recursive: true });
	fs.symlinkSync(path.relative(source, store), path.join(source, "skills"));
	const p = f.plan();
	expect(p.refuse).toBeNull();
	const change = p.changes.find(c => c.kind === "spheres_file")!;
	expect(change.desired.adopted).toEqual({ app: { source: path.join(f.to, ".agents") } });
	expect(f.apply(p)).toMatchObject({ outcome: "success", failed: [] });
	const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	expect(policy.spheres[0].projects_folder).toBe(f.to);
	expect(policy.editors.simul.adopted_bundles.app.source).toBe(path.join(f.to, ".agents"));
	// The link moved with the folder and still names the Kit copy, at its new depth.
	expect(fs.realpathSync(path.join(f.to, ".agents", "skills"))).toBe(store);
	expect(fs.existsSync(path.join(f.from, ".agents"))).toBe(false);
	// Depth matters: the link is written relative to the folder it leaves.
	const deeper = path.join(f.root, "deeper", "one", "app");
	fs.mkdirSync(path.dirname(deeper), { recursive: true });
	const next = f.json<Plan>(["plan", "--from", f.to, "--to", deeper]);
	expect(f.apply(next, "deeper")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readlinkSync(path.join(deeper, ".agents", "skills"))).toBe(path.relative(path.join(deeper, ".agents"), store));
	expect(fs.realpathSync(path.join(deeper, ".agents", "skills"))).toBe(store);
	// A move back puts the record back with the folder.
	const back = f.json<Plan>(["plan", "--from", deeper, "--to", f.from]);
	expect(f.apply(back, "back")).toMatchObject({ outcome: "success", failed: [] });
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).editors.simul.adopted_bundles.app.source).toBe(source);
	expect(fs.realpathSync(path.join(source, "skills"))).toBe(store);
});

test.each(["kit", "policy", "policy link"])("move admission keeps the %s outside the moving tree", kind => {
	f = fixture();
	const initial = f.plan(), kit = path.join(f.from, "inside-kit");
	const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: kit } } };
	if (kind === "kit") { fs.mkdirSync(kit); put(f.spheres, policy); }
	else if (kind === "policy") {
		const inside = path.join(f.from, "policy.json");
		put(inside, policy);
		fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
		fs.symlinkSync(inside, f.spheres);
	} else {
		const outside = path.join(f.root, "outside.json");
		put(outside, policy);
		fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
		fs.symlinkSync(outside, f.spheres);
	}
	const bytes = fs.readFileSync(f.spheres), from = kind === "policy link" ? path.dirname(f.spheres) : f.from;
	const refused = kind === "kit" ? "The Kit folder must stay outside the move" : "The spheres file lock must stay outside the move";
	const plan = f.json<Plan>(["plan", "--from", from, "--to", f.to]);
	expect(plan).toMatchObject({ refuse: refused, changes: [] });
	expect(f.apply(plan)).toMatchObject({ outcome: "refused", moved: false, refused });
	if (kind !== "policy link") expect(f.apply(initial, "stale")).toMatchObject({ outcome: "refused", moved: false, refused });
	expect(f.callsCount()).toBe(0);
	expect(fs.readFileSync(f.spheres)).toEqual(bytes);
	expect(fs.existsSync(f.to)).toBe(false);
});

test.each(["written Kit", "relayed Kit", "relayed policy"])("a move cannot sever the path to the %s", protection => {
	f = fixture();
	const outside = path.join(f.root, "outside"), portal = path.join(f.from, "portal"), relay = path.join(f.root, "relay");
	fs.mkdirSync(path.join(outside, "kit"), { recursive: true });
	fs.symlinkSync(outside, portal);
	fs.symlinkSync(portal, relay);
	const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: path.join(protection === "written Kit" ? portal : relay, "kit") } } };
	if (protection === "relayed policy") {
		put(path.join(outside, "policy.json"), policy);
		fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
		fs.symlinkSync(path.join(relay, "policy.json"), f.spheres);
	} else put(f.spheres, policy);
	const bytes = fs.readFileSync(f.spheres);
	const plan = f.plan(), refused = protection === "relayed policy" ? "The spheres file lock must stay outside the move" : "The Kit folder must stay outside the move";
	expect(plan).toMatchObject({ refuse: refused, changes: [] });
	expect(f.apply(plan)).toMatchObject({ outcome: "refused", refused });
	expect(f.callsCount()).toBe(0);
	expect(fs.readFileSync(f.spheres)).toEqual(bytes);
});

test("the native worker checks the configured route again before dispatch", () => {
	f = fixture();
	const kit = path.join(f.root, "kit"), source = path.join(f.from, ".agents"), relay = path.join(f.root, "relay");
	const portal = path.join(f.from, "portal"), item = skill(path.join(kit, "bundles", "app"), "kept");
	fs.symlinkSync(kit, relay);
	fs.mkdirSync(source);
	fs.symlinkSync(path.relative(source, path.join(kit, "bundles/app/skills")), path.join(source, "skills"));
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
		editors: { simul: { kit_folder: relay, adopted_bundles: { app: { source, entries: ["skills"], sphere: "work" } } } } });
	const id = "native-route", to = path.join(path.dirname(f.to), "deeper/app");
	fs.mkdirSync(path.dirname(to));
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", to]);
	expect(plan.refuse).toBeNull();
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "before-launch:omp" }).signal).toBe("SIGKILL");
	fs.symlinkSync(kit, portal);
	fs.unlinkSync(relay);
	fs.symlinkSync(portal, relay);
	const leases = [path.join(f.moves, ".lock"), `${f.spheres}.lock`, path.join(f.home, "state/simul/kit-journal/.lock")]
		.map(name => fs.openSync(name, fs.constants.O_RDONLY));
	try {
		const worker = spawnSync(process.execPath, [path.resolve(import.meta.dir, "../src/move/apply.ts"), id],
			{ env: f.env, stdio: ["ignore", "pipe", "pipe", ...leases], encoding: "utf8" });
		expect(worker.status, worker.stderr).toBe(0);
	} finally { for (const fd of leases) fs.closeSync(fd); }
	expect(JSON.parse(fs.readFileSync(path.join(f.moves, `${id}.json`), "utf8"))).toMatchObject({
		outcome: "refused", refused: "The Kit folder must stay outside the move", native_dispatch: "ready", moved: false,
	});
	expect(f.callsCount()).toBe(0);
	expect(fs.realpathSync(path.join(source, "skills/kept/SKILL.md"))).toBe(item);
});

test.each(["plan", "bridge"])("older Kit moves preserve their receipt and staged files on recovery and retry (%s)", evidence => {
	f = fixture();
	const id = "old-build", kit = path.join(f.from, "Kit"), policy = path.join(kit, "spheres.json");
	put(policy, { version: 2, owner: "tools", spheres: [] });
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "app", projects_folder: f.from }] });
	const p = f.plan(), change = p.changes.find(c => c.kind === "spheres_file")!;
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], p, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	const receipt = path.join(f.moves, `${id}.json`), launch = path.join(f.moves, `${id}.launch`), stored = path.join(f.moves, `${id}.plan`);
	const j: Journal = JSON.parse(fs.readFileSync(receipt, "utf8")), originalLaunch = fs.readFileSync(launch);
	const staged = path.join(f.moves, ".move-bridge-old"), retained = path.join(staged, "copy/provider.ts");
	put(retained, "bytes from the interrupted move");
	if (evidence === "plan") {
		// The previous writer permitted a policy inside the move. Its current host address is outside.
		change.target.path = policy;
		p.id = digest(p); put(stored, p); j.id = p.id;
	} else {
		const st = fs.statSync(path.join(f.to, "Kit"), { bigint: true });
		j.kit_bridge = { workspace: staged, from: kit, to: path.join(f.to, "Kit"), moveFrom: f.from,
			source: { dev: String(st.dev), ino: String(st.ino), birth: String(st.birthtimeNs) },
			copyRoot: true, policyLock: `${policy}.lock`, links: [] };
	}
	const checks = [["recover", "--exec-id", id], ["apply", "--exec-id", id, "--only", "spheres"], ["seal", "--exec-id", id]];
	for (const args of checks) {
		if (args[0] === "seal") j.outcome = "pending";
		put(receipt, j);
		const before = fs.readFileSync(receipt), policyBytes = fs.readFileSync(f.spheres);
		const result = f.cmd(args);
		expect(result.stderr).toContain("Keep the journal and staged files");
		expect(fs.readFileSync(receipt)).toEqual(before);
		expect(fs.readFileSync(launch)).toEqual(originalLaunch);
		expect(fs.readFileSync(f.spheres)).toEqual(policyBytes);
		expect(fs.readFileSync(retained, "utf8")).toBe("bytes from the interrupted move");
		expect(f.callsCount()).toBe(1);
	}
});

test.each([
	{ withKit: true, cut: "after:kit-policy-receipt" },
	{ withKit: false, cut: "prepared:kit-receipt" },
	{ withKit: false, cut: "written:kit-receipt" },
])("Move recovery relocates a template exception and the open New Project Undo (%j)", ({ withKit, cut }) => {
	const f = fixture();
	try {
		const kit = kitCommand(f), destination = path.join(f.from, "clients");
		const local = path.join(f.from, "local-kit");
		const item = skill(local, "client-note"), before = fs.readFileSync(item), inode = fs.statSync(item).ino;
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
		if (withKit) {
			const setup = kit(["plan", "-"], { op: "setup-folder" });
			kit(["apply", setup.id, setup.effect, "--yes"]);
		}
		const request = { op: "new-sphere", name: "clients", template: "work", destination, createFolder: true };
		const base = kit(["plan", "-"], request);
		const draft = kit(["plan", "-"], { ...request, adjustFrom: base.id,
			adjusted: { ...base.proposal.sphere, bundles: [local, ...(base.proposal.sphere.bundles ?? [])] } });
		kit(["apply", draft.id, draft.effect, "--yes"]);
		const move = f.plan(), id = "move-linked-project";
		expect(move.refuse).toBeNull();
		const interrupted = f.cmd(["apply", "--plan", "-", "--exec-id", id], move, { SIMUL_MOVE_TEST_CRASH: cut });
		expect(interrupted.signal, interrupted.stdout || interrupted.stderr).toBe("SIGKILL");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		const child = path.join(f.to, "clients"), bundle = path.join(f.to, "local-kit");
		const resolved = readSpheresFile(f.spheres, f.home);
		expect(resolved.present && resolved.spheres.find(s => s.name === "clients")?.bundles).toContain(bundle);
		expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
		expect(fs.existsSync(child)).toBe(false);
		const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
		expect(policy.spheres).toEqual([{ name: "work", projects_folder: f.to }]);
		expect(Boolean(policy.editors?.simul?.kit_folder)).toBe(withKit);
		const moved = path.join(bundle, "skills/client-note/SKILL.md");
		expect(fs.readFileSync(moved)).toEqual(before);
		expect(fs.statSync(moved).ino).toBe(inode);
	} finally { f.cleanup(); }
});

test("Move keeps a hand-owned policy unchanged when only a consent receipt needs repair", () => {
	const f = fixture();
	try {
		const folder = path.join(f.from, "external"), dest = path.join(f.to, "external");
		fs.mkdirSync(folder);
		put(f.spheres, { version: 2, owner: "hand", spheres: [] });
		const before = fs.readFileSync(f.spheres);
		const kit = kitCommand(f);
		const { receipt } = kit(["consent", "grant", "-", "--yes"], { target: folder });
		expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readFileSync(f.spheres)).toEqual(before);
		expect(kit(["consent", "undo", receipt, "--yes"])).toMatchObject({ target: dest, undone: true });
	} finally { f.cleanup(); }
});

test("Move recovery keeps the original source after Break link", () => {
	const f = fixture();
	try {
		const kit = kitCommand(f), child = path.join(f.root, "clients"), own = path.join(f.from, ".agents");
		const root = path.join(path.dirname(f.spheres), "kit"), adopted = path.join(root, "bundles/work");
		skill(adopted, "sample");
		put(path.join(own, "rules/local.md"), "Only in the original bundle.\n");
		const alias = path.join(root, "bundles/.attach/work/.agents");
		fs.mkdirSync(path.dirname(alias), { recursive: true });
		fs.symlinkSync(path.relative(path.dirname(alias), adopted), alias);
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }],
			editors: { simul: { kit_folder: root, adopted_bundles: { work: { source: own, entries: ["skills"], sphere: "work" } } } } });
		const apply = (request: object) => {
			const draft = kit(["plan", "-"], request);
			kit(["apply", draft.id, draft.effect, "--yes"]);
			return draft;
		};
		apply({ op: "new-sphere", name: "clients", template: "work", destination: child, createFolder: true });
		const unlink = apply({ op: "break-link", name: "clients" });
		const move = f.plan(), id = "move-frozen-bundle";
		const crashed = f.cmd(["apply", "--plan", "-", "--exec-id", id], move, { SIMUL_MOVE_TEST_CRASH: "written:kit-receipt" });
		expect(crashed.signal, crashed.stdout || crashed.stderr).toBe("SIGKILL");
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
		const start = () => planStartup({ spheresFile: readSpheresFile(f.spheres, f.home), home: f.home, anchors: [child],
			read: () => ({ kind: "array", value: [] }), refuse: () => null, pathKey: p => path.resolve(p),
			isDir: p => fs.statSync(p, { throwIfNoEntry: false })?.isDirectory() === true });
		expect(start().bundles).toEqual([path.join(f.to, ".agents"), adopted]);
		expect(kit(["undo", unlink.id, "--yes"])).toMatchObject({ phase: "done" });
		expect(start().bundles).toEqual([path.join(f.to, ".agents"), adopted]);
	} finally { f.cleanup(); }
});

test("moving a Kit bundle refuses the full copy bridge before staging but admits ordinary repair", () => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const bundle = kit(["plan", "-"], { op: "new-bundle", name: "library", spheres: ["work"] });
	kit(["apply", bundle.id, bundle.effect, "--yes"]);
	const from = path.join(setup.kitFolder.path, "bundles/library"), out = path.join(f.search, "uses-library");
	const args = ["plan", "--from", from, "--to", f.to];
	const before = fs.readFileSync(f.spheres);
	fs.symlinkSync(from, out);
	const blocked = f.json<Plan>(args), refused = "This move needs a copy of the Kit folder";
	expect(blocked).toMatchObject({ refuse: refused, changes: [] });
	expect(f.apply(blocked)).toMatchObject({ outcome: "refused", refused });
	expect(fs.realpathSync(out)).toBe(from);
	expect(fs.readFileSync(f.spheres)).toEqual(before);
	expect(f.callsCount()).toBe(0);
	expect(fs.readdirSync(path.join(f.home, "state/simul/kit-journal")).filter(name => name.startsWith(".move-bridge") || name === ".folder-move")).toEqual([]);
	fs.unlinkSync(out);
	const ordinary = f.json<Plan>(args);
	expect(ordinary.refuse).toBeNull();
	expect(f.apply(ordinary, "without-copy")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.statSync(f.to).isDirectory()).toBe(true);
	const back = f.json<Plan>(["plan", "--from", f.to, "--to", from]);
	expect(f.apply(back, "return-bundle")).toMatchObject({ outcome: "success", failed: [] });
	// Outside the home folder the path became absolute, and the way back keeps that form of the same folder.
	const returned = JSON.parse(before.toString());
	expect(returned.spheres[0].bundles).toEqual([`~/${path.relative(f.home, from)}`]);
	returned.spheres[0].bundles = [from];
	expect(JSON.parse(fs.readFileSync(f.spheres, "utf8"))).toEqual(returned);
	kit(["undo", bundle.id, "--yes"]);
	expect(fs.existsSync(from)).toBe(false);
});

test("setup Undo keeps a placement whose dangling link starts resolving during the move", () => {
	f = fixture();
	const { from, to, spheres, root } = f, alias = path.join(root, "future");
	fs.symlinkSync(to, alias);
	const choices = { [`repo-out:${alias}`]: true, [`repo-in:${from}`]: true };
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work", [alias]: "work" },
		editors: { simul: choices } });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const id = "future-link";
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], f.plan(), { SIMUL_MOVE_TEST_CRASH: "prepared:kit-receipt" }).signal).toBe("SIGKILL");
	expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8")).placements).toEqual({ [to]: "work", [alias]: "work" });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8")).editors.simul).toEqual({ [`repo-out:${alias}`]: true, [`repo-in:${to}`]: true });
});

test("Recover preserves the old Discovery keys in a prepared setup receipt", () => {
	const d = f = fixture(), kit = kitCommand(d), id = "legacy-choices";
	const choice = `repo-out:${d.from}`;
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [d.from]: "work" },
		editors: { simul: { [choice]: true } } });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	// The choice survives only in the receipt. The current policy can still pass the pre-move review.
	const live = JSON.parse(fs.readFileSync(d.spheres, "utf8"));
	delete live.editors.simul[choice];
	put(d.spheres, live);
	const plan = d.plan(), change = plan.changes.find(row => row.kind === "spheres_file")!;
	delete change.kit!.receiptAliases;
	delete change.expected.choices;
	delete change.desired.choices;
	plan.id = digest(plan);
	expect(d.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "prepared:kit-receipt" }).signal).toBe("SIGKILL");
	expect(d.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	const saved = JSON.parse(fs.readFileSync(path.join(d.home, "state/simul/kit-journal", `${setup.id}.json`), "utf8"));
	const patch = saved.inverse.find((step: { type: string } | null) => step?.type === "patch");
	const policy = JSON.parse(patch.exact.text);
	expect(policy.placements).toEqual({ [d.to]: "work" });
	expect(policy.editors.simul).toEqual({ [choice]: true });
});

test("Recover finishes a setup receipt from a plan without alias or Discovery snapshots", () => {
	f = fixture();
	const { from, to, spheres } = f;
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" } });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const plan = f.plan(), change = plan.changes.find(row => row.kind === "spheres_file")!;
	delete change.kit!.receiptAliases;
	delete change.expected.choices;
	delete change.desired.choices;
	plan.id = digest(plan);
	const id = "older-setup";
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: "prepared:kit-receipt" }).signal).toBe("SIGKILL");
	expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: "success", failed: [] });
	expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8")).placements).toEqual({ [to]: "work" });
});

test("setup Undo keeps placement order and Discovery choices after a move", () => {
	f = fixture();
	const { from, to, spheres, root } = f, other = path.join(root, "other");
	const choices = { [`repo-out:${from}`]: true, [`repo-in:${from}/nested`]: true,
		[`repo-in:${from}/hidden`]: true, [`repo-out:${other}`]: true, [`repo-out:${to}/hidden`]: true };
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }],
		placements: { [from]: "work", [other]: "work" }, editors: { simul: choices } });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
	const moved = () => {
		const policy = JSON.parse(fs.readFileSync(spheres, "utf8"));
		expect(Object.entries(policy.placements)).toEqual([[to, "work"], [other, "work"]]);
		expect(Object.entries(policy.editors.simul).filter(([key]) => key.startsWith("repo-"))).toEqual([
			[`repo-out:${to}`, true], [`repo-in:${to}/nested`, true], [`repo-out:${other}`, true], [`repo-out:${to}/hidden`, true],
		]);
	};
	moved();
	expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	moved();
});

test.each(["after:omp", "published:kit-policy"])("Recover uses the planned home for Discovery and setup Undo (%s)", cut => {
	const d = f = fixture(), kit = kitCommand(d), id = "portable";
	const from = path.join(d.home, "old"), to = path.join(d.home, "new");
	fs.mkdirSync(from);
	const policy = (dir: string) => ({ version: 2, owner: "tools", spheres: [{ name: "work" }],
		placements: { [`~/${dir}`]: "work", "~/old-copy": "work" },
		editors: { simul: { [`repo-in:~/${dir}`]: true, "repo-out:~/old-copy": true, note: "~/old",
			[`repo-out:~/${dir}/nested`]: true, "repo-in:~/home/old": true } } });
	put(d.spheres, policy("old"));
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const plan = d.json<Plan>(["plan", "--from", from, "--to", to]);
	expect(d.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { SIMUL_MOVE_TEST_CRASH: cut }).signal).toBe("SIGKILL");
	for (let i = 0; i < 2; i++)
		expect(d.json(["recover", "--exec-id", id], undefined, { HOME: cut === "after:omp" ? to : d.root }))
			.toMatchObject({ outcome: "success", failed: [] });
	expect(d.callsCount()).toBe(1);
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toMatchObject(policy("new"));
	expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(policy("new"));
});

test("Recover waits for the planned Kit journal before writing the policy or its Undo record", () => {
	const d = f = fixture(), kit = kitCommand(d), id = "kit-state";
	put(d.spheres, { version: 2, owner: "tools", spheres: [], editors: { simul: { [`repo-out:${d.from}`]: true } } });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const before = fs.readFileSync(d.spheres);
	expect(d.cmd(["apply", "--plan", "-", "--exec-id", id], d.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	expect(d.json(["recover", "--exec-id", id], undefined, { XDG_STATE_HOME: path.join(d.home, "other-state") }))
		.toMatchObject({ failed: [{ id: "spheres" }], resume: { state: "blocked" } });
	expect(fs.readFileSync(d.spheres)).toEqual(before);
	expect(d.json(["apply", "--exec-id", id, "--only", "spheres"])).toMatchObject({ failed: [], resume: { state: "allowed" } });
	expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).editors.simul).toEqual({ [`repo-out:${d.to}`]: true });
	expect(d.callsCount()).toBe(1);
});

test("recover only clears the Kit fence after a cleanup failure, without a failed policy receipt", () => {
	const d = f = fixture(), id = "cleanup", hook = path.join(d.root, "cleanup.ts");
	const fence = path.join(d.env.XDG_STATE_HOME, "simul/kit-journal/.folder-move");
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: d.from }] });
	const plan = d.plan();
	put(hook, `const fs = require("node:fs"), unlink = fs.unlinkSync;
fs.unlinkSync = file => {
	if (file === ${JSON.stringify(fence)}) throw new Error("Could not remove the fence");
	return unlink(file);
};`);
	d.cmd(["apply", "--plan", "-", "--exec-id", id], plan, { BUN_OPTIONS: `--preload=${hook}` });
	expect(fs.existsSync(fence)).toBe(true);
	expect(d.json(["status", "--exec-id", id])).toMatchObject({ journal: { done: ["omp", "spheres"] }, resume: { state: "blocked" } });
	const published = fs.statSync(d.spheres).ino;
	expect(d.json(["recover", "--exec-id", id])).toMatchObject({ failed: [], done: ["omp", "spheres"], resume: { state: "allowed" } });
	expect(fs.existsSync(fence)).toBe(false);
	expect(fs.statSync(d.spheres).ino).toBe(published);
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).spheres[0].projects_folder).toBe(d.to);
	expect(d.callsCount()).toBe(1);
});

test("Retry preserves a first Discovery choice saved after a placement move", () => {
	f = fixture();
	const { from, spheres } = f;
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work" }], placements: { [from]: "work" } };
	put(spheres, policy);
	const plan = f.plan();
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "first-choice"], plan, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	const outside = { ...policy, editors: { simul: { [`repo-out:${from}`]: true } } };
	put(spheres, outside);
	expect(f.apply(plan, "first-choice", {}, ["spheres"])).toMatchObject({ failed: [{ id: "spheres" }], resume: { state: "blocked" } });
	expect(fs.readFileSync(spheres, "utf8")).toBe(JSON.stringify(outside));
});

test("a new destination choice after rename stops a choice-only repair", () => {
	f = fixture();
	const { from, to, spheres } = f;
	const policy = { version: 2, owner: "tools", spheres: [], editors: { simul: { [`repo-out:${from}`]: true } } };
	put(spheres, policy);
	const plan = f.plan();
	expect(f.cmd(["apply", "--plan", "-", "--exec-id", "choice"], plan, { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	policy.editors.simul[`repo-in:${to}`] = true;
	put(spheres, policy);
	expect(f.apply(plan, "choice", {}, ["spheres"])).toMatchObject({ failed: [{ id: "spheres" }] });
	expect(JSON.parse(fs.readFileSync(spheres, "utf8"))).toEqual(policy);
});

test("Setup Undo keeps moved Discovery choices in order and respects a destination choice", () => {
	const d = f = fixture(), kit = kitCommand(d);
	const choices = (dir: string) => ({
		[`repo-in:${dir}/active`]: true, note: d.from, [`repo-out:${dir}/hidden`]: true,
		[`repo-out:${d.to}/kept`]: true,
	});
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work" }],
		editors: { simul: { [`repo-in:${d.from}/kept`]: true, ...choices(d.from) } } });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
	const moved = JSON.parse(fs.readFileSync(d.spheres, "utf8")).editors.simul;
	expect(moved).toMatchObject(choices(d.to));
	expect(moved[`repo-in:${d.to}/kept`]).toBeUndefined();
	expect(kit(["undo", setup.id, "--yes"])).toMatchObject({ phase: "done" });
	const kept = JSON.parse(fs.readFileSync(d.spheres, "utf8")).editors.simul;
	expect(kept).toEqual(choices(d.to));
	expect(Object.keys(kept)).toEqual(Object.keys(choices(d.to)));
});

test("Undo of a bundle attach drops the moved path after a folder move", () => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const bundle = kit(["plan", "-"], { op: "new-bundle", name: "library", spheres: ["work"] });
	kit(["apply", bundle.id, bundle.effect, "--yes"]);
	const from = path.join(setup.kitFolder.path, "bundles/library"), to = path.join(setup.kitFolder.path, "bundles/shelved");
	const move = f.json<Plan>(["plan", "--from", from, "--to", to]);
	expect(move.refuse).toBeNull();
	expect(f.apply(move, "attached-bundle")).toMatchObject({ outcome: "success", failed: [] });
	const bundles = () => {
		const policy = readSpheresFile(f!.spheres, f!.home);
		return policy.present ? policy.spheres.find(row => row.name === "work")?.bundles ?? [] : [];
	};
	expect(bundles()).toContain(to);
	expect(kit(["undo", bundle.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(bundles()).not.toContain(to);
	expect(bundles()).not.toContain(from);
	expect(fs.existsSync(to)).toBe(false);
});

test.each(["folder rule", "hand placement", "link chain"])("an unrelated open adoption survives a source-only move with a %s", kind => {
	f = fixture();
	const kit = kitCommand(f), other = path.join(f.root, "other"), source = path.join(other, ".agents");
	const item = skill(source, "unrelated"), bytes = fs.readFileSync(item);
	const alias = path.join(f.search, "old-project");
	fs.symlinkSync(f.from, alias);
	put(f.spheres, { version: 2, owner: "tools", spheres: [
		{ name: "work", projects_folder: f.from, ...(kind === "folder rule" && { auto_adds: [{ kind: "folder", value: alias }] }) },
		{ name: "elsewhere", projects_folder: other },
	], ...(kind === "hand placement" && { placements: { [alias]: "elsewhere" } }) });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: f.from });
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const adoption = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", adoption.id, adoption.effect, "--yes"]);
	const target = path.join(path.dirname(f.to), "deeper", "app");
	fs.mkdirSync(path.dirname(target));
	const relay = path.join(f.from, "relay"), dependent = path.join(f.from, "via-relay");
	const original = "./" + path.relative(f.from, adoption.kitFolder.path);
	fs.symlinkSync(original, relay);
	fs.symlinkSync("./relay", dependent);
	const plan = f.json<Plan>(["plan", "--from", f.from, "--to", target]);
	expect(plan.refuse).toBeNull();
	expect(f.apply(plan, "unrelated-forward")).toMatchObject({ outcome: "success", failed: [] });
	if (kind === "link chain") {
		const back = f.json<Plan>(["plan", "--from", target, "--to", f.from]);
		expect(f.apply(back, "unrelated-back")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.readlinkSync(relay)).toBe(original);
		expect(fs.readlinkSync(dependent)).toBe("./relay");
	} else if (kind === "hand placement") {
		expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).placements).toEqual({ [target]: "elsewhere" });
	} else expect(JSON.parse(fs.readFileSync(f.spheres, "utf8")).spheres[0].auto_adds[0].value).toBe(target);
	expect(kit(["undo", adoption.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(fs.readFileSync(item)).toEqual(bytes);
});

test.each([undefined, "receipt:1"])("A folder move waits for adoption Undo (%s)", point => {
	f = fixture();
	const { kit, draft, file, bytes, before } = beginAdoption(f, point);
	if (point) kit(["recover", draft.id, "put-back", "--yes"]);
	else kit(["undo", draft.id, "--yes"]);
	expect(fs.readFileSync(file)).toEqual(bytes);
	expect(fs.readFileSync(f.spheres)).toEqual(before);
	const next = f.plan();
	expect(next.refuse).toBeNull();
	expect(f.apply(next, "after-Undo")).toMatchObject({ outcome: "success", failed: [] });
	expect(fs.readFileSync(path.join(f.to, path.relative(f.from, file)))).toEqual(bytes);
});

test("Undo detaches a project bundle after the project and bundle move together", () => {
	const d = f = fixture(), kit = kitCommand(d);
	const project = path.join(d.from, "client"), bundle = path.join(d.from, "review");
	fs.mkdirSync(project);
	skill(bundle, "review");
	const movedBundle = path.join(d.to, "review");
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [bundle] }] });
	const draft = kit(["plan", "-"], { op: "attach-bundle", destination: bundle, inProjects: [project] });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
	const moved = JSON.parse(fs.readFileSync(d.spheres, "utf8"));
	expect(moved.projects).toMatchObject({ [path.join(d.to, "client")]: { bundles: [movedBundle] } });
	expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual({
		version: 2, owner: "tools", spheres: [{ name: "work", bundles: [movedBundle] }],
	});
});

test("Undo of a project deny still works after its folder moves", () => {
	const d = f = fixture(), kit = kitCommand(d);
	const bundle = path.join(d.root, "bundle"), file = skill(bundle, "x");
	const extensions = path.join(d.env.PI_CODING_AGENT_DIR!, "extensions");
	fs.mkdirSync(extensions, { recursive: true });
	fs.symlinkSync(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"), path.join(extensions, "simul-spheres.ts"));
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(d.from), bundles: [bundle] }] });
	const deny = kit(["plan", "-"], { op: "deny", path: file, inProjects: [d.from] });
	kit(["apply", deny.id, deny.effect, "--yes"]);
	expect(d.apply(d.plan(), "moved")).toMatchObject({ outcome: "success", failed: [] });
	const list = `Off in ${d.from}`;
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).projects).toEqual({ [d.to]: { deny: [list] } });
	expect(kit(["undo", deny.id, "--yes"]).phase).toBe("done");
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).projects).toBeUndefined();
});

test.each([false, true])("a save from outside during the move's spheres write stays, and the step runs on it (Kit: %j)", withKit => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	if (withKit) {
		const kit = kitCommand(f), setup = kit(["plan", "-"], { op: "setup-folder" });
		kit(["apply", setup.id, setup.effect, "--yes"]);
	}
	const move = f.plan();
	const images = path.join(f.home, "state/simul/kit-journal/policy-images");
	if (withKit) put(path.join(images, "enabled"), { version: 1, snapshot: "start" });
	// An editor saves after the writer syncs its temp file, the last step before its compare.
	const save = path.join(f.root, "outside-save.ts");
	put(save, `const fs = require("node:fs"), path = require("node:path"), file = ${JSON.stringify(f.spheres)};
const sync = fs.fsyncSync;
let saved = false;
fs.fsyncSync = (fd: number) => {
	sync(fd);
	if (saved || !fs.readdirSync(path.dirname(file)).some((name: string) => name.endsWith(".tmp"))) return;
	saved = true;
	fs.writeFileSync(file + ".swp", JSON.stringify({ ...JSON.parse(fs.readFileSync(file, "utf8")), note: "typed" }));
	fs.renameSync(file + ".swp", file);
};`);
	f.env.BUN_OPTIONS = `--preload=${save}`;
	expect(f.apply(move)).toMatchObject({ outcome: "success", failed: [] });
	const policy = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
	expect(policy.note).toBe("typed");
	expect(policy.spheres[0].projects_folder).toBe(f.to);
	// The refused write leaves no record of a text that was never live.
	if (withKit) expect(fs.readdirSync(images).filter(name => /^\d+\.json$/.test(name))
		.map(name => JSON.parse(fs.readFileSync(path.join(images, name), "utf8")).state)).toEqual(["landed"]);
});

test("Kit does not rewrite a spheres file that holds a key twice", () => {
	f = fixture();
	const text = `{"version":2,"owner":"tools","spheres":[{"name":"work","projects_folder":${JSON.stringify(f.from)}}],"note":"a","note":"b"}`;
	fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
	fs.writeFileSync(f.spheres, text);
	expect(() => kitCommand(f)(["plan", "-"], { op: "new-sphere", name: "clients", template: "work",
		destination: path.join(f.root, "clients"), createFolder: true })).toThrow("is there twice");
	expect(fs.readFileSync(f.spheres, "utf8")).toBe(text);
});

/** A move whose omp runs `outside` on the spheres file just before it moves the folder. */
function duringOmp(outside: (policy: any) => void) {
	f = fixture();
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(f.from) }],
		projects: { [f.from]: { deny: ["kept"] } }, lists: { kept: { items: [] }, other: { items: [] } } };
	put(f.spheres, policy);
	const move = f.plan(), before = fs.readFileSync(f.spheres), changed = structuredClone(policy);
	outside(changed);
	const next = path.join(f.root, "next-policy.json");
	put(next, changed);
	const stub = fs.readFileSync(f.omp, "utf8"), saving = stub.replace(/\nmv "\$2" "\$3" &&/,
		`\ncp '${next}' '${f.spheres}.swp' && mv '${f.spheres}.swp' '${f.spheres}'\nmv "$2" "$3" &&`);
	expect(saving).not.toBe(stub);
	fs.writeFileSync(f.omp, saving);
	const restore = () => { fs.writeFileSync(`${f!.spheres}.swp`, before); fs.renameSync(`${f!.spheres}.swp`, f!.spheres); };
	return { move, restore, read: () => JSON.parse(fs.readFileSync(f!.spheres, "utf8")) };
}

test.each([["an edit elsewhere in the file", (policy: any) => { policy.note = "typed"; }], ["the same bytes", () => {}]])(
	"a save during omp mv does not stop the policy step: %s", (_name, outside) => {
		const d = duringOmp(outside);
		expect(f!.apply(d.move)).toMatchObject({ outcome: "success", failed: [] });
		expect(Object.keys(d.read().projects)).toEqual([f!.to]);
		expect(d.read().note).toBe(outside.length ? "typed" : undefined);
	});

test.each([
	["a changed deny", (policy: any) => { Object.values<any>(policy.projects)[0].deny = ["other"]; }],
	["a removed project entry", (policy: any) => { policy.projects = {}; }],
	["a new attachment under the old folder", (policy: { projects: Record<string, unknown> }) => {
		policy.projects["~/other"] = { bundles: [path.join(f!.from, "tools")] };
	}],
	["a new placement under the old folder", (policy: any) => { policy.placements = { [path.join(f!.from, "sub")]: "work" }; }],
	["a new sphere with a folder under the old folder", (policy: any) => { policy.spheres.push({ name: "late", projects_folder: f!.from }); }],
])("a save during omp mv that the move cannot follow stops the policy step until it is undone: %s", (_name, outside) => {
	const d = duringOmp(outside);
	const stopped = f!.apply(d.move);
	expect(stopped).toMatchObject({ outcome: "success", failed: [{ id: "spheres" }] });
	d.restore();
	expect(f!.apply(d.move, "test-exec", {}, ["spheres"])).toMatchObject({ failed: [] });
	expect(Object.keys(d.read().projects)).toEqual([f!.to]);
});

test.each(["bundle only", "project alias"])("a late rule under the old folder stops repair until corrected (%s)", kind => {
	const d = f = fixture(), id = "late-rule";
	const alias = path.join(d.root, "parent");
	fs.symlinkSync(path.dirname(d.from), alias);
	const policy = { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [d.from] }],
		...(kind === "project alias" && { placements: { [d.from]: "work" } }) };
	put(d.spheres, policy);
	expect(d.cmd(["apply", "--plan", "-", "--exec-id", id], d.plan(), { SIMUL_MOVE_TEST_CRASH: "after:omp" }).signal).toBe("SIGKILL");
	const changed = kind === "bundle only"
		? { ...policy, spheres: [...policy.spheres, { name: "late", projects_folder: d.from }] }
		: { ...policy, projects: { [path.join(alias, path.basename(d.from), "nested")]: { deny: [] } } };
	put(d.spheres, changed);
	expect(d.json(["recover", "--exec-id", id])).toMatchObject({ failed: [{ id: "spheres" }], resume: { state: "blocked" } });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8"))).toEqual(changed);
	put(d.spheres, policy);
	expect(d.json(["apply", "--exec-id", id, "--only", "spheres"])).toMatchObject({ failed: [], resume: { state: "allowed" } });
	expect(JSON.parse(fs.readFileSync(d.spheres, "utf8")).spheres[0].bundles).toEqual([d.to]);
	expect(d.callsCount()).toBe(1);
});

test.each([false, true])("a key held twice refuses the plan before the folder moves (project entry: %j)", projects => {
	f = fixture();
	const entry = projects ? `,"projects":{${JSON.stringify(f.from)}:{"deny":[]}}` : "";
	fs.mkdirSync(path.dirname(f.spheres), { recursive: true });
	fs.writeFileSync(f.spheres, `{"version":2,"owner":"tools","spheres":[{"name":"work","projects_folder":${JSON.stringify(f.from)}}],"note":"a","note":"b"${entry}}`);
	expect(f.plan()).toMatchObject({ refuse: 'In the spheres file the key "note" is there twice' });
});

test("a key that appears twice after the move's last check refuses the move and leaves nothing pending", () => {
	f = fixture();
	put(f.spheres, { version: 2, owner: "tools", spheres: [], projects: { [f.from]: { deny: [] } } });
	const move = f.plan(), save = path.join(f.root, "late-duplicate.ts");
	// Only the proof just before the fence sees the second key: the earlier checks passed.
	put(save, `const fs = require("node:fs"), read = fs.readFileSync;
fs.readFileSync = (file: any, ...rest: any[]) => {
	const out = read(file, ...rest);
	return file === ${JSON.stringify(f.spheres)} && typeof out === "string" && new Error().stack!.includes("proveKitMove")
		? out.replace('"owner"', '"note":"a","note":"b","owner"') : out;
};`);
	f.env.BUN_OPTIONS = `--preload=${save}`;
	expect(f.apply(move)).toMatchObject({ outcome: "refused", moved: false, refused: expect.stringContaining('the key "note" is there twice') });
	expect(fs.existsSync(f.from)).toBe(true);
});

test.each(["parent alias", "link to the bundle"])("Undo detaches a bundle after a move, attached by a %s", spelling => {
	const d = f = fixture(), kit = kitCommand(d);
	const source = path.join(d.from, ".agents"), alias = path.join(d.root, "alias");
	skill(source, "move-shared");
	fs.symlinkSync(path.dirname(d.from), alias);
	const linked = path.join(d.search, "tools");
	fs.symlinkSync(source, linked);
	const attached = spelling === "parent alias" ? path.join(alias, "app", ".agents") : linked;
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [attached] }, { name: "other", bundles: [] }] });
	const draft = kit(["plan", "-"], { op: "attach-bundle", destination: attached, spheres: ["other"] });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
	expect(kit(["undo", draft.id, "--yes"])).toMatchObject({ phase: "done" });
	const [work, other] = JSON.parse(fs.readFileSync(d.spheres, "utf8")).spheres;
	expect(other.bundles).toEqual([]);
	// The link moves with its target, so its text stays; the alias names nothing now.
	expect(work.bundles).toEqual([spelling === "parent alias" ? path.join(d.to, ".agents") : linked]);
});

const secretTools = !(["sops", "age", "age-keygen"] as const).some(toolProblem);

test.skipIf(!secretTools)("Undo of Move to secrets still works after its folder moves", () => {
	f = fixture();
	const kit = kitCommand(f), src = path.join(f.from, ".agents"), mcp = path.join(src, "mcp.json");
	const token = "ghp_" + "S8kitFixtureT0ken9w8e7r6t5y4u3i2";
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	skill(src, "one");
	put(mcp, { mcpServers: { tool: { command: "/bin/sh", env: { GITHUB_TOKEN: token } } } });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: src });
	kit(["secret", "init-key", "-"], {});
	const { draft } = kit(["secret", "move", "-"], { item: { path: mcp, server: "tool", in: "env", key: "GITHUB_TOKEN" } });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
	expect(kit(["undo", draft.id, "--yes"]).phase).toBe("done");
	expect(fs.readFileSync(path.join(f.to, ".agents", "mcp.json"), "utf8")).toContain(token);
}, 120_000);

test.each([true, false])("Undo of one Allow for two folders still works after one of them moves (operation ID: %s)", named => {
	f = fixture();
	const kit = kitCommand(f), one = path.join(f.root, "one"), two = path.join(f.from, ".agents");
	fs.mkdirSync(one);
	fs.mkdirSync(two);
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const operation = named ? randomUUID() : undefined;
	const { receipt } = kit(["consent", "grant", "-", "--yes"], { target: one, with: [two], operation });
	expect(f.apply(f.plan())).toMatchObject({ outcome: "success", failed: [] });
	expect(kit(["consent", "undo", operation ?? receipt, "--yes"])).toMatchObject({ undone: true });
}, 120_000);

test.each([false, true])("Finish after a failed Kit rename and a placement move (outside replacement: %j)", replaced => {
	const d = f = fixture(), kit = kitCommand(d), bundle = path.join(d.root, "shared");
	skill(bundle, "handbook");
	put(d.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", bundles: [bundle] }, { name: "other", bundles: [] }],
		placements: { [d.from]: "work" } });
	const draft = kit(["plan", "-"], { op: "attach-bundle", destination: bundle, spheres: ["other"] });
	const hook = path.join(d.root, "fail-rename.ts");
	put(hook, `const fs = require("node:fs"), rename = fs.renameSync;
fs.renameSync = (source, target) => {
	if (target === ${JSON.stringify(d.spheres)}) throw new Error("Interrupted policy rename");
	return rename(source, target);
};`);
	const result = Bun.spawnSync([process.execPath, "--preload", hook, cli, "kit", "apply", draft.id, draft.effect, "--yes", "--json"], { env: d.env });
	expect(result.success).toBe(false);
	expect(result.stdout.toString() + result.stderr.toString()).toContain("Interrupted policy rename");
	if (replaced) {
		fs.renameSync(d.spheres, `${d.spheres}.old`);
		fs.copyFileSync(`${d.spheres}.old`, d.spheres);
	}
	expect(d.apply(d.plan())).toMatchObject({ outcome: "success", failed: [] });
	const finish = ["recover", draft.id, "finish", "--yes"];
	if (replaced) expect(() => kit(finish)).toThrow(/disk does not match/);
	else expect(kit(finish)).toMatchObject({ phase: "done" });
	const policy = JSON.parse(fs.readFileSync(d.spheres, "utf8"));
	expect(policy.placements).toEqual({ [d.to]: "work" });
	expect(policy.spheres[1].bundles).toEqual(replaced ? [] : [bundle]);
});

test("a pending Kit removal follows only the policy that the move replaced", () => {
	const d = f = fixture(), old = { [d.from]: "work" };
	put(d.spheres, { ...JSON.parse(EMPTY_SPHERES_FILE), placements: old });
	const before = evidence(d.spheres)!;
	const next = `${d.spheres}.new`;
	put(next, { ...JSON.parse(EMPTY_SPHERES_FILE), placements: { [d.to]: "work" } });
	fs.renameSync(next, d.spheres);
	const after = evidence(d.spheres)!;
	const step: Extract<Step, { type: "patch" }> = {
		type: "patch", path: d.spheres, format: "policy", remove: true,
		edits: [{ keys: ["placements"], before: { present: true, value: old }, after: { present: false } }],
		removing: { dev: before.dev, ino: before.ino, birth: before.birth },
	};
	const stale = structuredClone(step);
	stale.removing!.ino = "0";
	const { journal } = relocation({ from: d.from, to: d.to, home: d.home, policy: d.spheres,
		parents: {} as never, links: [], drops: [] }, { before, after });
	journal({ plan: { steps: [step], access: [] }, inverse: [stale] } as never);
	expect(step.removing).toEqual({ dev: after.dev, ino: after.ino, birth: after.birth });
	expect(checkedPatch(step, true)?.removesFile).toBe(true);
	expect(() => checkedPatch(stale, true)).toThrow(d.spheres);
});

test("a folder move relocates the paths of every Kit step type", () => {
	// The union is the list: a new step type needs a sample here, and a case in relocate.ts.
	const declared = [["engine/steps.ts", "Step"], ["engine/steps.ts", "SourceMarker"], ["engine/folder-steps.ts", "FolderStep"], ["secret-steps.ts", "SecretStep"]]
		.flatMap(([file, name]) => {
			const source = fs.readFileSync(path.join(import.meta.dir, "../src/kit", file), "utf8");
			const block = source.match(new RegExp(`^(?:export )?type ${name} =[\\s\\S]*?\\n(?:\\n|(?=export|type|interface))`, "m"))![0];
			return [...block.matchAll(/\btype: "([a-z-]+)"/g)].map(match => match[1]);
		});
	const at = (name: string) => `/home/test/from/${name}`;
	const move = { from: at("a"), to: at("b") }, staged = { ...move, stage: at("s") };
	const side = { kind: "plain", mac: "m", key: at("key"), source: { sops: { name: "n", store: at("store") } } };
	const chez = { target: at("t"), source: at("s"), backup: at("k"), config: {} };
	const samples: Record<string, object> = {
		move, copy: staged, publish: staged, retire: { ...staged, tomb: at("tomb") }, "stage-tree": staged, "publish-bundle": move,
		"hold-original": { ...move, copy: at("c") }, "restore-original": { ...staged, copy: at("c") },
		"check-staged": { root: at("r"), stagedRoot: at("t"), entries: [{ source: at("s"), copy: at("c") }] },
		"drop-copy": { path: at("p"), stage: at("s") }, mkdir: { path: at("p"), stage: at("s") }, rmdir: { path: at("p") },
		"source-proof": { path: at("p") }, "source-marker": { path: at("p") }, file: { path: at("p") },
		"hold-folders": { ...move, folders: [{ path: at("p") }] }, "return-folder": move,
		patch: { path: at("p"), format: "json", edits: [] }, deploy: { source: at("s"), target: at("t"), config: {}, before: "d" },
		backup: { source: at("s"), target: at("t") }, "chez-add": chez, "chez-forget": chez,
		link: { path: at("p"), target: at("t") }, "stow-check": { config: {}, links: [{ path: at("p"), target: at("t") }] },
		"secret-file": { path: at("p") }, "secret-ref": { path: at("p"), before: side, after: { kind: "absent" } },
	};
	expect(Object.keys(samples).sort()).toEqual([...new Set(declared)].sort());
	const { journal } = relocation({ from: "/home/test/from", to: "/home/test/to", home: "/home/test", policy: "/home/test/spheres.json",
		parents: {} as never, links: [], drops: [] });
	for (const [type, sample] of Object.entries(samples)) {
		const record = { plan: { steps: [{ type, ...structuredClone(sample) }], access: [] }, inverse: [] };
		journal(record as never);
		expect(`${type} ${JSON.stringify(record.plan.steps)}`).not.toContain("/home/test/from/");
	}
});
