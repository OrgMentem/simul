import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

/** A limit on work that a test waits for but does not measure. It only stops a hang, so it is far above what a busy
 *  machine needs, and below the runner's 120 s for a test (tests/spheres.test.sh). */
export const HANG_MS = 60_000;

const made: string[] = [];

/** A new `simul-kit-<name>-<pid>-` folder for a test. The run removes it at its end (preload.ts), also when the test
 *  or its setup failed before its own cleanup. A run that was killed leaves it to the next run (`sweepScratch`). */
export function scratch(name: string): string {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), `simul-kit-${name}-${process.pid}-`));
	made.push(dir);
	return dir;
}

/** Remove the folders (also move-fixture.ts's in /tmp) of runs that ended without `removeScratch`: their process no longer runs. */
export function sweepScratch() {
	for (const dir of new Set([os.tmpdir(), "/tmp"])) for (const name of fs.readdirSync(dir)) {
		const pid = /^simul-(?:kit-[a-z-]+|move)-(\d+)-\w{6}$/.exec(name)?.[1];
		if (!pid || running(Number(pid))) continue;
		// Another user's, or one with a folder that a test closed: it stays, and stops no run.
		try { fs.rmSync(path.join(dir, name), { recursive: true, force: true }); } catch {}
	}
}

function running(pid: number): boolean {
	try {
		process.kill(pid, 0);
		return true;
	} catch (error) {
		return (error as NodeJS.ErrnoException).code !== "ESRCH";
	}
}

export function removeScratch() {
	for (const dir of made.splice(0)) fs.rmSync(dir, { recursive: true, force: true });
}
