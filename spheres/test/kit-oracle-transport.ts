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

interface Call { request: Invocation; command: string }

// A file does not wait for a grandchild to close a pipe. A separate process
// waits for the CLI without blocking the RPC that the test is reading.
function invoke({ request, command }: Call, base: string): Reply {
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

if (import.meta.main) {
	const base = process.argv[2];
	let result: Reply | { error: string };
	try { result = invoke(JSON.parse(fs.readFileSync(`${base}.request`, "utf8")), base); }
	catch (error) { result = { error: String(error) }; }
	fs.writeFileSync(`${base}.writing`, JSON.stringify(result));
	fs.renameSync(`${base}.writing`, `${base}.result`);
	process.exit(0);
}

export class KitOracleTransport {
	readonly #dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-cli-"));
	#count = 0;

	async run(request: Invocation, command: string): Promise<Reply> {
		const base = path.join(this.#dir, String(this.#count++)), reply = `${base}.result`;
		fs.writeFileSync(`${base}.request`, JSON.stringify({ request, command } satisfies Call));
		const child = Bun.spawn([process.execPath, import.meta.path, base], { stdout: "ignore", stderr: "ignore", stdin: "ignore" });
		child.unref();
		const deadline = performance.now() + 55_000;
		try {
			// Read the runner's atomic receipt even if Bun misses its exit event.
			while (!fs.existsSync(reply)) {
				if (child.exitCode !== null || performance.now() >= deadline) {
					if (child.exitCode === null) child.kill("SIGKILL");
					throw new Error(`CLI transport failed: ${command}; no result from its runner`);
				}
				await Bun.sleep(25);
			}
			const result: Reply | { error: string } = JSON.parse(fs.readFileSync(reply, "utf8"));
			if ("error" in result) throw new Error(result.error);
			return result;
		} finally {
			fs.rmSync(`${base}.request`, { force: true });
			fs.rmSync(reply, { force: true });
		}
	}

	close() { fs.rmSync(this.#dir, { recursive: true, force: true }); }
}
