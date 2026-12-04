import * as fs from "node:fs";
import * as path from "node:path";
import { stop, track } from "../src/procs.ts";

/**
 * A copy of the repo in a new folder under /tmp, without `.git` and `node_modules`. The mutation scripts
 * change and test only this copy, so a run stopped in the middle leaves the repo as it was. The scripts
 * and the probes find their files through `import.meta.dir`, so they run from the copy as they are.
 */
export function repoCopy(): string {
	const repo = path.resolve(import.meta.dir, "../..");
	const copy = fs.mkdtempSync("/tmp/simul-spheres-mutate-");
	const root = path.join(copy, "spheres");
	fs.cpSync(path.join(repo, "spheres"), root, { recursive: true, filter: src => !/\/(?:\.git|node_modules)$/.test(src) });
	for (const name of ["tests/fixtures/spheres", "bin/simul"]) {
		const dst = path.join(copy, name);
		fs.mkdirSync(path.dirname(dst), { recursive: true });
		fs.cpSync(path.join(repo, name), dst, { recursive: true });
	}
	return root;
}

/** Run a command to its end as a recorded process (src/procs.ts): SIGTERM of the script stops it too. */
export async function runIn(cwd: string, argv: string[]): Promise<{ code: number | null; text: string }> {
	const proc = Bun.spawn(argv, { cwd, stdout: "pipe", stderr: "pipe" });
	track(proc.pid);
	try {
		const [out, err] = await Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text()]);
		return { code: await proc.exited, text: out + err };
	} finally {
		await stop(proc.pid);
	}
}
