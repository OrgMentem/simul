import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { afterEach, expect, test } from "bun:test";
import { fixture, json, read, skill, write } from "./kit-engine-fixture";
import { kitCommand } from "./move-apply-fixture.ts";
import { writeSnapshot } from "../src/kit/kit-git";
import { fixture as moveFixture, put, type Fixture as MoveFixture } from "./move-fixture.ts";

// Slice 15 gate 1, findings 10 to 14 and 17 and the Restore preview: Restore, second-host setup, Start and the folder move.

type Reply = { id: string; effect: string; refused?: string; actions?: string[]; steps: { type: string }[]; manualEdit?: { target: string; text: string };
	restore?: { commit: string; spheres: { name: string }[] }; policy?: { policy?: { enabled: boolean } } };
const SNAPSHOT = "policy/spheres.json";

function history(start = true) {
	const f = fixture();
	for (const key of Object.keys(f.env)) if (key.startsWith("GIT_")) delete f.env[key];
	Object.assign(f.env, { GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: f.rel(".gitconfig") });
	write(f.rel(".gitconfig"), "[user]\n\tname = Kit Test\n\temail = kit@example.invalid\n[init]\n\tdefaultBranch = main\n");
	const kit = f.rel("config/simul/kit");
	const setup = f.plan({ op: "setup-folder" });
	f.ok(["apply", setup.id, setup.effect, "--yes"]);
	const sh = (args: string[]) => {
		const p = Bun.spawnSync(["git", ...args], { cwd: kit, env: f.env, stdout: "pipe", stderr: "pipe" });
		if (!p.success) throw new Error(`git ${args.join(" ")}: ${p.stderr.toString()}`);
		return p.stdout.toString();
	};
	if (start) expect((f.ok(["git", "init", "--yes"]) as unknown as Reply).policy?.policy?.enabled).toBe(true);
	/** A snapshot the person committed by hand. */
	const commitSnapshot = (value: unknown) => {
		const file = path.join(kit, SNAPSHOT);
		fs.chmodSync(file, 0o644);
		write(file, JSON.stringify(value, null, 2) + "\n");
		sh(["add", SNAPSHOT]);
		sh(["commit", "-q", "-m", "hand snapshot"]);
		return sh(["rev-parse", "HEAD"]).trim();
	};
	const restore = (commit: string) => f.cli(["plan", "restore-policy", "--commit", commit]) as unknown as { status: number; reply: Reply };
	return { ...f, kit, sh, commitSnapshot, restore };
}

test("Restore of a version that gives the file to the person is Copy edit, and the live file stays (10)", () => {
	const f = history();
	try {
		const live = read(f.policy), hand = { ...JSON.parse(read(f.policy)), owner: "hand" };
		const commit = f.commitSnapshot(hand);
		const copy = f.restore(commit);
		expect(copy.status).toBe(1);
		expect(copy.reply.actions).toEqual(["Copy edit", "Open in editor"]);
		expect(copy.reply.manualEdit).toEqual({ target: f.policy, text: JSON.stringify(hand, null, 2) + "\n" });
		expect(read(f.policy)).toBe(live);
	} finally { f.close(); }
}, 120_000);

test("the Restore preview names a sphere whose deny list changes members only", () => {
	const f = history();
	try {
		const next = JSON.parse(read(f.policy));
		next.lists = { later: { items: ["skill:later"] } };
		next.spheres[0].deny = ["later"];
		write(f.policy, JSON.stringify(next, null, 2) + "\n");
		const old = { ...next, lists: { later: { items: ["skill:other"] } } };
		const draft = f.restore(f.commitSnapshot(old));
		expect(draft.reply.refused).toBeUndefined();
		expect(draft.reply.restore?.spheres.map(row => row.name)).toEqual(["a"]);
	} finally { f.close(); }
}, 120_000);

test("Start refuses an untracked file at the snapshot path and keeps it (13)", () => {
	const f = history(false);
	try {
		const mine = write(path.join(f.kit, SNAPSHOT), "my notes\n");
		const init = f.ok(["git", "init", "--yes"]) as unknown as Reply & { policy?: { reason?: string } };
		expect(init.policy).toMatchObject({ policy: { enabled: false }, reason: expect.stringContaining(SNAPSHOT) });
		expect(read(mine)).toBe("my notes\n");
		// Moved away, Start works.
		fs.rmSync(mine);
		expect((f.ok(["git", "policy", "start", "--yes"]) as unknown as { policy?: { enabled?: boolean } }).policy?.enabled).toBe(true);
		expect(read(path.join(f.kit, SNAPSHOT))).toBe(read(f.policy));
	} finally { f.close(); }
}, 120_000);

function clone(f: { rel(p: string): string; policy: string; spheres: unknown[] }, owner?: unknown) {
	const dir = f.rel("clone");
	fs.mkdirSync(path.join(dir, "bundles"), { recursive: true });
	fs.mkdirSync(path.join(dir, "shelf"));
	const simul = { kit_folder: "~/config/simul/kit", ...(owner ? { kit_owner: owner } : {}) };
	const snapshot = json(path.join(dir, SNAPSHOT), { version: 2, owner: "tools", spheres: f.spheres, editors: { simul } });
	fs.rmSync(f.policy);
	return { dir, snapshot };
}

test("a second host prefers the clone's snapshot over the old root spheres file (12)", () => {
	const f = fixture();
	try {
		const { dir, snapshot } = clone(f);
		json(path.join(dir, "spheres.json"), { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: "~/config/simul/kit" } } });
		const result = f.ok(["init", "--existing", dir]) as unknown as Reply;
		expect(result.steps).toContainEqual(expect.objectContaining({ type: "file" }));
		expect(fs.lstatSync(f.policy).isSymbolicLink()).toBe(false);
		expect(read(f.policy)).toBe(read(snapshot));
	} finally { f.close(); }
}, 120_000);

test("a second host that copies a snapshot naming another manager can undo the copy (11)", () => {
	const f = fixture();
	try {
		const { dir, snapshot } = clone(f, { id: "another-host", name: "other" });
		const result = f.ok(["init", "--existing", dir]) as unknown as Reply;
		expect(read(f.policy)).toBe(read(snapshot));
		f.undo(result as never);
		expect(fs.existsSync(f.policy)).toBe(false);
	} finally { f.close(); }
}, 120_000);

let mf: MoveFixture | undefined;
afterEach(() => { mf?.cleanup(); mf = undefined; });

test("a folder move that repairs Kit links records the spheres file image (14)", () => {
	mf = moveFixture();
	const f = mf, kit = kitCommand(f), destination = path.join(f.from, "clients"), local = path.join(f.from, "local-kit");
	skill(local, "client-note");
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	const request = { op: "new-sphere", name: "clients", template: "work", destination, createFolder: true };
	const base = kit(["plan", "-"], request);
	const draft = kit(["plan", "-"], { ...request, adjustFrom: base.id,
		adjusted: { ...base.proposal.sphere, bundles: [local, ...(base.proposal.sphere.bundles ?? [])] } });
	kit(["apply", draft.id, draft.effect, "--yes"]);
	const images = path.join(f.home, "state", "simul", "kit-journal", "policy-images");
	put(path.join(images, "enabled"), { version: 1, snapshot: "start" });
	const p = f.plan();
	expect((p.changes.find(c => c.kind === "spheres_file") as { kit?: unknown } | undefined)?.kit).toBeDefined();
	expect(f.apply(p)).toMatchObject({ outcome: "success", failed: [] });
	const records = fs.readdirSync(images).filter(name => /^\d+\.json$/.test(name)).map(name => JSON.parse(fs.readFileSync(path.join(images, name), "utf8")));
	expect(records).toEqual([expect.objectContaining({ writer: "folder move", state: "landed", image: fs.readFileSync(f.spheres, "utf8") })]);
});

test.if(Boolean(Bun.which("chezmoi")))("Restore of a spheres file a chezmoi template deploys is Copy edit for the template (17)", () => {
	const f = history();
	try {
		const commit = f.sh(["rev-parse", "HEAD"]).trim(), text = f.sh(["show", `HEAD:${SNAPSHOT}`]);
		const next = JSON.parse(read(f.policy));
		next.spheres[0].deny = ["later"];
		next.lists = { later: { items: ["skill:later"] } };
		const template = write(f.rel("data/chezmoi/config/simul/spheres.json.tmpl"), JSON.stringify(next, null, 2) + "\n");
		const applied = Bun.spawnSync([Bun.which("chezmoi")!, "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		expect(applied.stderr.toString()).toBe("");
		const live = read(f.policy);
		expect(JSON.parse(live).lists.later).toBeDefined();
		const copy = f.restore(commit);
		expect(copy.reply.actions).toEqual(["Copy edit", "Open in editor"]);
		expect(copy.reply.manualEdit).toEqual({ target: template, text });
		expect(read(f.policy)).toBe(live);
	} finally { f.close(); }
}, 120_000);

test("Restore keeps this host as the Kit manager, so Undo stays on this host (gate 2 R10)", () => {
	const f = history();
	try {
		const other = JSON.parse(read(f.policy));
		other.editors.simul.kit_owner = { id: "another-host", name: "other" };
		other.spheres[0].deny = ["later"];
		other.lists = { later: { items: ["skill:later"] } };
		const live = JSON.parse(read(f.policy));
		const draft = f.restore(f.commitSnapshot(other)).reply;
		expect(draft.refused).toBeUndefined();
		const done = f.ok(["apply", draft.id, draft.effect, "--yes"]);
		const restored = JSON.parse(read(f.policy));
		expect(restored.editors.simul.kit_owner).toEqual(live.editors.simul.kit_owner);
		expect(restored.spheres[0].deny).toEqual(["later"]);
		f.undo(done as never);
		expect(JSON.parse(read(f.policy))).toEqual(live);
	} finally { f.close(); }
}, 120_000);

test("Start keeps a snapshot entry that an editor puts in place after the last check (gate 2 R13)", () => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-snapshot-"));
	try {
		const file = path.join(root, SNAPSHOT), approved = Buffer.from("old\n"), next = Buffer.from("next\n");
		write(file, "editor\n");
		expect(() => writeSnapshot(root, next, [approved])).toThrow(/kept that version/);
		expect(fs.readFileSync(file)).toEqual(next);
		const kept = fs.readdirSync(path.dirname(file)).filter(name => name.startsWith("spheres.kept-"));
		expect(kept.map(name => read(path.join(root, "policy", name)))).toEqual(["editor\n"]);
		// The approved entry is replaced; an absent one is created.
		fs.rmSync(file);
		write(file, "old\n");
		writeSnapshot(root, next, [approved]);
		fs.rmSync(file);
		writeSnapshot(root, next, [approved]);
		expect(fs.readFileSync(file)).toEqual(next);
		expect(fs.readdirSync(path.dirname(file)).filter(name => name.startsWith("spheres.kept-"))).toHaveLength(1);
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});

test.if(Boolean(Bun.which("chezmoi")))("every manual Restore of a template-deployed file goes to the template (gate 2 R17)", () => {
	const f = history();
	try {
		const commit = f.sh(["rev-parse", "HEAD"]).trim(), text = f.sh(["show", `HEAD:${SNAPSHOT}`]);
		const hand = { ...JSON.parse(read(f.policy)), owner: "hand", lists: { later: { items: ["skill:later"] } } };
		const template = write(f.rel("data/chezmoi/config/simul/spheres.json.tmpl"), JSON.stringify(hand, null, 2) + "\n");
		const applied = Bun.spawnSync([Bun.which("chezmoi")!, "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		expect(applied.stderr.toString()).toBe("");
		// The deployed file says "hand".
		expect(f.restore(commit).reply.manualEdit).toEqual({ target: template, text });
		// The snapshot says "hand".
		const handSnapshot = f.commitSnapshot({ ...hand, lists: {} });
		write(template, JSON.stringify({ ...hand, owner: "tools" }, null, 2) + "\n");
		Bun.spawnSync([Bun.which("chezmoi")!, "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore" });
		expect(f.restore(handSnapshot).reply.manualEdit?.target).toBe(template);
	} finally { f.close(); }
}, 120_000);

test("Start keeps a displaced snapshot entry that it cannot read (gate 3 R13)", () => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-snapshot-"));
	try {
		const file = path.join(root, SNAPSHOT);
		write(file, "editor\n");
		fs.chmodSync(file, 0o000);
		expect(() => writeSnapshot(root, Buffer.from("next\n"), [Buffer.from("editor\n")])).toThrow(/kept that version/);
		const kept = fs.readdirSync(path.dirname(file)).filter(name => name.startsWith("spheres.kept-"));
		expect(kept).toHaveLength(1);
		fs.chmodSync(path.join(root, "policy", kept[0]), 0o600);
		expect(read(path.join(root, "policy", kept[0]))).toBe("editor\n");
		expect(read(file)).toBe("next\n");
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});

test.if(Boolean(Bun.which("chezmoi")))("a Restore whose chezmoi source Kit cannot verify is copy-only, with no editor target (gate 3 R17)", () => {
	const f = history();
	try {
		const commit = f.sh(["rev-parse", "HEAD"]).trim(), text = f.sh(["show", `HEAD:${SNAPSHOT}`]);
		const hand = { ...JSON.parse(read(f.policy)), owner: "hand", lists: { later: { items: ["skill:later"] } } };
		const template = write(f.rel("data/chezmoi/config/simul/spheres.json.tmpl"), JSON.stringify(hand, null, 2) + "\n");
		fs.linkSync(template, f.rel("template-link"));
		const applied = Bun.spawnSync([Bun.which("chezmoi")!, "--no-tty", "--force", "apply"], { env: f.env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
		expect(applied.stderr.toString()).toBe("");
		const copy = f.restore(commit).reply;
		expect(copy.actions).toEqual(["Copy edit"]);
		expect(copy.manualEdit).toEqual({ text });
		expect(copy.refused).toMatch(/chezmoi edit/);
	} finally { f.close(); }
}, 120_000);
