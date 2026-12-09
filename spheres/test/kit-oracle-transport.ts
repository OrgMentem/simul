import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

interface Invocation {
	cmd: string[];
	env: Record<string, string | undefined>;
	cwd: string;
	input?: string;
}
interface Reply {
	code: number | null;
	signal: string | null;
	stdout: string;
	stderr: string;
}

/**
 * Run the real CLI and read its result from files, not pipes. A child's pipe
 * stays open while any grandchild holds it, so a pipe read can outlast the
 * child; a file has no end-of-file to wait for. A sync wait keeps Bun's async
 * child notifications for the discovery oracle, and a kill deadline turns a
 * stuck child into a failed case instead of a stalled run.
 */
export class KitOracleTransport {
	readonly #dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-cli-"));
	#files = 0;

	async run(request: Invocation, command: string): Promise<Reply> {
		const base = path.join(this.#dir, String(this.#files++));
		const out = `${base}.out`, err = `${base}.err`;
		const outFd = fs.openSync(out, "w"), errFd = fs.openSync(err, "w");
		try {
			const child = Bun.spawnSync(request.cmd, { env: request.env, cwd: request.cwd,
				stdin: request.input === undefined ? "ignore" : Buffer.from(request.input),
				stdout: outFd, stderr: errFd, timeout: 50_000, killSignal: "SIGKILL" });
			if (child.exitCode === null && child.signalCode === null)
				throw new Error(`CLI transport failed: ${command}; no exit within the deadline`);
			return { code: child.exitCode, signal: child.signalCode, stdout: fs.readFileSync(out, "utf8"), stderr: fs.readFileSync(err, "utf8") };
		} finally {
			fs.closeSync(outFd);
			fs.closeSync(errFd);
			fs.rmSync(out, { force: true });
			fs.rmSync(err, { force: true });
		}
	}

	close() { fs.rmSync(this.#dir, { recursive: true, force: true }); }
}
