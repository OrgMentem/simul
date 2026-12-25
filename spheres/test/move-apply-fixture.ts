import * as fs from "node:fs";
import * as path from "node:path";
import { expect } from "bun:test";
import { cli, put, type Fixture } from "./move-fixture.ts";
import { skill, type Reply } from "./kit-engine-fixture.ts";
import { HANG_MS } from "./scratch.ts";

export function kitCommand(f: Fixture) {
	const kit = (op: string[], input?: unknown, crash?: string) => {
		const run = Bun.spawnSync([process.execPath, cli, "kit", ...op, "--json"], { timeout: HANG_MS,
			env: { ...f.env, SIMUL_KIT_TEST_CRASH: crash }, stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)) });
		if (crash) { expect(run.signalCode).toBe("SIGKILL"); return; }
		if (!run.success) throw new Error(run.stdout.toString() || run.stderr.toString());
		return JSON.parse(run.stdout.toString());
	};
	return kit;
}

export function beginAdoption(f: Fixture, point?: string) {
	const kit = kitCommand(f);
	put(f.spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: f.from }] });
	const source = path.join(f.from, ".agents"), file = skill(source, "move-adopted"), bytes = fs.readFileSync(file);
	const setup = kit(["plan", "-"], { op: "setup-folder" });
	kit(["apply", setup.id, setup.effect, "--yes"]);
	kit(["consent", "grant", "-", "--yes"], { target: source });
	const before = fs.readFileSync(f.spheres);
	const stale = f.plan(), draft: Reply = kit(["plan", "-"], { op: "adopt-bundle", path: source });
	kit(["apply", draft.id, draft.effect, "--yes"], undefined, point);
	const phase = point ? "pending" : "done";
	expect(f.plan()).toMatchObject({ refuse: "kit_adoption", adoption: { id: draft.id, source, phase } });
	expect(f.apply(stale, "stale-kit")).toMatchObject({ outcome: "refused", refused: "kit_adoption", adoption: { id: draft.id, phase } });
	expect(f.callsCount()).toBe(0);
	return { kit, draft, before, file, bytes };
}
