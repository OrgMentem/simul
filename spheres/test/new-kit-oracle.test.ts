import * as fs from "node:fs";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { cases } from "./based-on-oracle";
import { HANG_MS, scratch } from "./scratch";

const luau = Bun.which("luau"), { start, count } = cases("SIMUL_NEW_KIT_CASES", 24);

/** Each home is made, scanned and written to by a process of its own (new-kit-home.ts). No omp runs: kit-scan.test.ts
 * holds Kit's estimate against omp. */
async function check(seed: number) {
	const home = path.join(fs.realpathSync(scratch("new-kit")), "home");
	fs.mkdirSync(home);
	const child = Bun.spawn([process.execPath, path.join(import.meta.dir, "new-kit-home.ts"), String(seed)], { cwd: home, timeout: HANG_MS, stdout: "pipe", stderr: "pipe", env: {
		HOME: home, XDG_CONFIG_HOME: path.join(home, ".config"), XDG_STATE_HOME: path.join(home, ".state"), XDG_CACHE_HOME: path.join(home, ".cache"),
		XDG_DATA_HOME: path.join(home, ".data"), PI_CODING_AGENT_DIR: path.join(home, ".omp/agent"), PATH: process.env.PATH, TMPDIR: process.env.TMPDIR,
		GIT_CONFIG_GLOBAL: "/dev/null", LUAU: luau! } });
	const [out, err, status] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
	fs.rmSync(home, { recursive: true, force: true });
	return status === 0 ? [] : [`seed ${seed}: ${out}${err}`];
}

test.skipIf(!luau)("the Kit line of a new project says what the planner gives it, and the start writes what the line showed", async () => {
	const seeds = Array.from({ length: count }, (_, i) => (start + i) >>> 0), failures: string[] = [];
	await Promise.all([0, 1, 2, 3].map(async () => { for (let seed = seeds.pop(); seed !== undefined; seed = seeds.pop()) failures.push(...await check(seed)); }));
	expect(failures).toEqual([]);
}, HANG_MS * 2);
