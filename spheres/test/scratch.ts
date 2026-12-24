import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const made: string[] = [];

/** A new `simul-kit-<name>-` folder for a test. The run removes it at its end (preload.ts), also when the test
 *  or its setup failed before its own cleanup. */
export function scratch(name: string): string {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), `simul-kit-${name}-`));
	made.push(dir);
	return dir;
}

export function removeScratch() {
	for (const dir of made.splice(0)) fs.rmSync(dir, { recursive: true, force: true });
}
