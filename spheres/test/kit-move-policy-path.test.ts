import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import type { Plan } from "../src/move/common.ts";
import { fixture, put, type Fixture } from "./move-fixture.ts";

const reader = path.join(import.meta.dir, "../src/kit/deny-policy.ts");
const paths = path.join(import.meta.dir, "../src/paths.ts");
const writer = path.join(import.meta.dir, "../src/write.ts");
const shells = ["../tools/spheres-write.sh", "../../tools/spheres-write.sh"].map(script => path.join(import.meta.dir, script));

function kitCommand(f: Fixture, args: string[], input?: object) {
	const proc = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../../bin/simul"), "kit", ...args, "--json"],
		{ env: f.env, stdin: input ? Buffer.from(JSON.stringify(input)) : "ignore" });
	if (!proc.success) throw new Error(proc.stdout.toString() || proc.stderr.toString());
	return JSON.parse(proc.stdout.toString());
}

test.each(["staged:kit-policy-entry", "after:omp", "published:kit-policy", "after:kit-policy-entry-switch"])(
	"the configured policy parent can move across %s", point => {
	const f = fixture();
	try {
		const from = path.dirname(f.spheres), to = f.to, kit = path.join(from, "kit"), id = "move-policy-parent";
		const bunBin = path.join(f.home, ".bun", "bin");
		fs.mkdirSync(bunBin, { recursive: true });
		fs.symlinkSync(process.execPath, path.join(bunBin, "bun"));
		for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(kit, dir), { recursive: true });
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: from, deny: ["blocked"] }],
			lists: { blocked: { items: ["tool:bash"] } }, editors: { simul: { kit_folder: kit } } });
		const p = f.json<Plan>(["plan", "--from", from, "--to", to]);
		const stopped = f.cmd(["apply", "--plan", "-", "--exec-id", id], p, { SIMUL_MOVE_TEST_CRASH: point });
		expect(stopped.signal, stopped.stderr).toBe("SIGKILL");
		const moved = point !== "staged:kit-policy-entry";
		const root = moved ? to : from, policyFile = path.join(root, "spheres.json");
		const startup = (folder: string) => {
			const r = Bun.spawnSync([process.execPath, "-e", `import { readFileSync } from 'node:fs';
				import { files } from ${JSON.stringify(paths)}; import { readActivePolicy } from ${JSON.stringify(reader)};
				const config = files().spheresFile;
				const { policy } = readActivePolicy(process.argv[1], process.env.HOME, () => process.env.PI_CODING_AGENT_DIR);
				console.log(JSON.stringify({ config, raw: JSON.parse(readFileSync(config, 'utf8')), policy }));`, f.spheres], { env: f.env });
			expect(r.exitCode, r.stderr.toString()).toBe(0);
			const out = JSON.parse(r.stdout.toString());
			expect(out.config).toEndWith("/kit-journal/.policy-file");
			expect(out.raw.lists.blocked.items).toEqual(["tool:bash"]);
			expect(out.policy).toMatchObject({ present: true, spheres: [{ name: "work", projects_folder: folder, deny: ["blocked"] }] });
		};
		startup(root);
		const bunWrite = () => Bun.spawnSync([process.execPath, "-e", `import { updateSpheresFile } from ${JSON.stringify(writer)};
			updateSpheresFile(process.argv[1], raw => ({ ...raw, bun_writer: true }));`, f.spheres], { env: f.env });
		const shellWrite = (script: string, value: object, before: string) => {
			const scratch = path.join(f.root, "policy-write.tmp");
			put(scratch, JSON.stringify(value));
			return Bun.spawnSync(["/bin/sh", script, f.spheres, `${f.spheres}.lock`, scratch, "present"], { env: f.env, stdin: Buffer.from(before) });
		};
		const bytes = fs.readFileSync(policyFile, "utf8");
		const blocked = bunWrite();
		expect(blocked.exitCode).not.toBe(0);
		expect(blocked.stderr.toString()).toContain("Finish the folder move");
		for (const script of shells) {
			const resolved = Bun.spawnSync(["/bin/sh", script, "--resolve", f.spheres], { env: f.env });
			expect(resolved.exitCode).toBe(0);
			expect(fs.existsSync(resolved.stdout.toString().trim())).toBe(true);
			const blocked = shellWrite(script, JSON.parse(bytes), bytes);
			expect(blocked.exitCode).not.toBe(0);
			expect(blocked.stdout.toString()).toContain("Finish the folder move");
		}
		expect(fs.readFileSync(policyFile, "utf8")).toBe(bytes);
		expect(f.json(["recover", "--exec-id", id])).toMatchObject({ outcome: moved ? "success" : "refused", failed: [] });
		startup(root);
		const admitted = bunWrite();
		expect(admitted.exitCode, admitted.stderr.toString()).toBe(0);
		expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).bun_writer).toBe(true);
		for (const [i, script] of shells.entries()) {
			const old = fs.readFileSync(policyFile, "utf8");
			const wrote = shellWrite(script, { ...JSON.parse(old), shell_writer: i }, old);
			expect(wrote.exitCode, wrote.stdout.toString() + wrote.stderr.toString()).toBe(0);
			expect(JSON.parse(fs.readFileSync(policyFile, "utf8")).shell_writer).toBe(i);
		}
		if (moved) {
			expect(fs.existsSync(from)).toBe(false);
			const back = f.json<Plan>(["plan", "--from", to, "--to", from]);
			expect(f.apply(back, "policy-parent-back")).toMatchObject({ outcome: "success", failed: [] });
			startup(from);
		}
	} finally { f.cleanup(); }
}, 10_000);

test("Kit can edit the policy and undo its older setup after the configured parent moves", () => {
	const f = fixture();
	try {
		const from = path.dirname(f.spheres), to = f.to;
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
		const kit = (args: string[], input?: object) => kitCommand(f, args, input);
		const setup = kit(["plan", "-"], { op: "setup-folder" });
		kit(["apply", setup.id, setup.effect, "--yes"]);
		const plan = f.json<Plan>(["plan", "--from", from, "--to", to]);
		expect(f.apply(plan, "kit-policy-parent")).toMatchObject({ outcome: "success", failed: [] });
		expect(kit(["scan"])).toMatchObject({ policyFile: path.join(to, "spheres.json"), defaultKitFolder: path.join(to, "kit") });
		const created = kit(["plan", "-"], { op: "new-bundle", name: "after", spheres: ["work"] });
		kit(["apply", created.id, created.effect, "--yes"]);
		expect(JSON.parse(fs.readFileSync(path.join(to, "spheres.json"), "utf8")).spheres[0].bundles).toContain(path.join(to, "kit/bundles/after"));
		kit(["undo", created.id, "--yes"]);
		kit(["undo", setup.id, "--yes"]);
		const current = JSON.parse(fs.readFileSync(path.join(to, "spheres.json"), "utf8"));
		expect(current.editors?.simul?.kit_folder).toBeUndefined();
		expect(fs.existsSync(from)).toBe(false);
	} finally { f.cleanup(); }
});

test("Undo removes the moved policy link, not the unenrolled clone that it opens", () => {
	const f = fixture();
	try {
		const from = path.dirname(f.spheres), to = f.to, clone = path.join(f.home, "shared-kit");
		fs.mkdirSync(from, { recursive: true });
		for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(clone, dir), { recursive: true });
		const remote = path.join(clone, "spheres.json");
		put(remote, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: clone } } });
		const bytes = fs.readFileSync(remote);
		const init = kitCommand(f, ["init", "--existing", clone]);
		expect(fs.realpathSync(f.spheres)).toBe(remote);
		const plan = f.json<Plan>(["plan", "--from", from, "--to", to]);
		expect(f.apply(plan, "refuse-clone-policy")).toMatchObject({ outcome: "refused", refused: `No local consent to change ${remote}` });
		kitCommand(f, ["consent", "grant", "-", "--yes"], { target: clone });
		expect(f.apply(plan, "move-clone-policy-link")).toMatchObject({ outcome: "success", failed: [] });
		const moved = path.join(to, "spheres.json");
		expect(fs.realpathSync(moved)).toBe(remote);
		kitCommand(f, ["consent", "revoke", clone, "--yes"]);
		kitCommand(f, ["undo", init.id, "--yes"]);
		expect(fs.lstatSync(moved, { throwIfNoEntry: false })).toBeUndefined();
		expect(fs.readFileSync(remote)).toEqual(bytes);
		expect(fs.existsSync(from)).toBe(false);
	} finally { f.cleanup(); }
});

test("the stable entry keeps a stationary policy readable when its configured link moves", () => {
	const f = fixture();
	try {
		const from = path.dirname(f.spheres), to = f.to, target = path.join(f.root, "shared-policy.json");
		const kit = path.join(f.root, "kit");
		fs.mkdirSync(from, { recursive: true });
		for (const dir of ["bundles", "shelf"]) fs.mkdirSync(path.join(kit, dir), { recursive: true });
		put(target, { version: 2, owner: "tools", spheres: [], editors: { simul: { kit_folder: kit } } });
		fs.symlinkSync(target, f.spheres);
		const plan = f.json<Plan>(["plan", "--from", from, "--to", to]);
		expect(f.apply(plan, "move-policy-link")).toMatchObject({ outcome: "success", failed: [] });
		expect(fs.existsSync(f.spheres)).toBe(false);
		const resolved = Bun.spawnSync(["/bin/sh", shells[0], "--resolve", f.spheres], { env: f.env });
		expect(resolved.stdout.toString().trim()).toBe(target);
	} finally { f.cleanup(); }
});

test("Kit setup Undo keeps the approved rewrite of a folder rule through a symlink", () => {
	const f = fixture();
	try {
		const project = path.join(f.from, "project"), alias = path.join(f.search, "project-link");
		fs.mkdirSync(project);
		fs.symlinkSync(project, alias);
		put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work",
			projects_folder: alias, auto_adds: [{ kind: "folder", value: alias }] }] });
		const kit = (args: string[], input?: object) => kitCommand(f, args, input);
		const target = path.join(f.from, "kit");
		kit(["consent", "grant", "-", "--yes"], { target: f.from });
		const setup = kit(["plan", "-"], { op: "setup-folder", destination: target });
		kit(["apply", setup.id, setup.effect, "--yes"]);
		const plan = f.plan();
		fs.unlinkSync(alias);
		fs.symlinkSync(f.search, alias);
		expect(f.apply(plan, "stale-folder-guard")).toMatchObject({ outcome: "refused", refused: `The Kit folder rule changed since the move plan: ${alias}` });
		expect(f.callsCount()).toBe(0);
		fs.unlinkSync(alias);
		fs.symlinkSync(project, alias);
		expect(f.apply(plan, "rebase-setup-guards")).toMatchObject({ outcome: "success", failed: [] });
		const beforeUndo = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
		const next = path.join(f.to, "project");
		expect(beforeUndo.spheres[0]).toMatchObject({ projects_folder: next, auto_adds: [{ kind: "folder", value: next }] });
		kit(["undo", setup.id, "--yes"]);
		const afterUndo = JSON.parse(fs.readFileSync(f.spheres, "utf8"));
		expect(afterUndo.spheres).toEqual(beforeUndo.spheres);
		expect(afterUndo.editors?.simul?.kit_folder).toBeUndefined();
	} finally { f.cleanup(); }
});
