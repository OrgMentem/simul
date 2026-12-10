import { expect, test } from "bun:test";
import * as path from "node:path";

// A refactor that changes a guarded line must update its mutation, or the mutation gate can never pass.
for (const script of ["mutate.ts", "mutate-probes.ts"]) test(`every mutation of scripts/${script} names code that occurs once`, () => {
	const r = Bun.spawnSync(["bun", path.join(import.meta.dir, "..", "scripts", script), "--check"]);
	expect(r.stdout.toString().trim().split("\n").filter(line => line.startsWith("✗"))).toEqual([]);
	expect(r.exitCode).toBe(0);
});
