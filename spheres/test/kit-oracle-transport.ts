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

if (parentPort) {
	const port = parentPort;
	port.on("message", ({ cmd, env, cwd, input }: Invocation) => {
		const child = Bun.spawnSync(cmd, { env, cwd, stdin: input === undefined ? "ignore" : Buffer.from(input),
			stdout: "pipe", stderr: "pipe", timeout: 50_000, killSignal: "SIGKILL", maxBuffer: 16 * 1024 * 1024 });
		port.postMessage({ code: child.exitCode, signal: child.signalCode, stdout: child.stdout.toString(), stderr: child.stderr.toString() } satisfies Reply);
	});
}

/** Run the real CLI without sharing Bun's async child signals with the discovery oracle. */
export class KitOracleTransport {
	readonly #worker = new Worker(new URL(import.meta.url));

	async run(request: Invocation, command: string): Promise<Reply> {
		const reply = Promise.withResolvers<Reply>();
		const failed = (error: unknown) => reply.reject(new Error(`CLI transport failed: ${command}; waiting for child result`, { cause: error }));
		this.#worker.once("message", reply.resolve);
		this.#worker.once("error", failed);
		this.#worker.once("exit", failed);
		// Fail the integration test if the OS process result cannot reach the test worker.
		const watchdog = setTimeout(() => failed("No worker reply before the deadline"), 52_000);
		try {
			this.#worker.postMessage(request);
			return await reply.promise;
		} finally {
			clearTimeout(watchdog);
			this.#worker.off("message", reply.resolve);
			this.#worker.off("error", failed);
			this.#worker.off("exit", failed);
		}
	}

	close() { void this.#worker.terminate(); }
}
