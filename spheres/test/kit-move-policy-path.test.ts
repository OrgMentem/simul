import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import type { Plan } from "../src/move/common.ts";
import { fixture, put } from "./move-fixture.ts";

const reader = path.join(import.meta.dir, "../src/kit/deny-policy.ts");
const paths = path.join(import.meta.dir, "../src/paths.ts");
const writer = path.join(import.meta.dir, "../src/write.ts");
const shells = ["../tools/spheres-write.sh", "../../tools/spheres-write.sh"].map(script => path.join(import.meta.dir, script));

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
