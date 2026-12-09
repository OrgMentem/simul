import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { parentPort, Worker } from "node:worker_threads";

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

interface Call { request: Invocation; command: string; base: string }

// A file does not wait for a grandchild to close a pipe. The worker can
// wait synchronously for the CLI without blocking an independent omp RPC.
function invoke({ request, command, base }: Call): Reply {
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

const port = parentPort;
port?.on("message", (call: Call) => {
	try { port.postMessage(invoke(call)); }
	catch (error) { port.postMessage({ error: String(error) }); }
});

export class KitOracleTransport {
	readonly #dir = fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-cli-"));
	readonly #worker = new Worker(import.meta.path);
	#count = 0;
	#pending?: PromiseWithResolvers<Reply>;
	#failed?: Error;

	constructor() {
		this.#worker.on("message", (reply: Reply | { error: string }) => {
			if ("error" in reply) this.#pending?.reject(new Error(reply.error));
			else this.#pending?.resolve(reply);
		});
		const fail = (error: Error) => {
			this.#failed = error;
			this.#pending?.reject(error);
		};
		this.#worker.once("error", fail);
		this.#worker.once("exit", code => fail(new Error(`Kit CLI worker exited: ${code}`)));
	}

	async run(request: Invocation, command: string): Promise<Reply> {
		if (this.#failed) throw this.#failed;
		const pending = this.#pending = Promise.withResolvers<Reply>();
		try {
			this.#worker.postMessage({ request, command, base: path.join(this.#dir, String(this.#count++)) } satisfies Call);
			return await pending.promise;
		} finally { this.#pending = undefined; }
	}

	async close() {
		await this.#worker.terminate();
		fs.rmSync(this.#dir, { recursive: true, force: true });
	}
}
