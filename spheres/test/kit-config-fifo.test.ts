import { expect, test } from "bun:test";
import * as path from "node:path";
import { HANG_MS, scratch } from "./scratch.ts";

// A plain read of a FIFO blocks until a writer comes, so the read runs in a child with a time limit.
test("a FIFO in place of omp's config does not block the project check", () => {
	const root = scratch("fifo");
	expect(Bun.spawnSync(["mkfifo", path.join(root, "config.yml")]).exitCode).toBe(0);
	const scan = { home: root, agentDir: root, bundles: [], policy: { present: false } };
	const source = path.join(import.meta.dir, "../src/kit/project-sources.ts");
	const run = Bun.spawnSync([process.execPath, "-e", `const { projectSources } = await import(${JSON.stringify(source)});
		console.log(projectSources(${JSON.stringify(scan)}, []).unverified);`], { timeout: HANG_MS });
	expect(run.stdout.toString()).toBe("true\n");
}, 120_000);
