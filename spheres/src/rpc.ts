import { awaitProcessSignals, refresh, stop, withTrackedChild } from "./procs.ts";

// One `omp --mode rpc` session, the RPC client for spheres/ (dev/spheres/design-history.md "See the policy outside a session
// (brief 4B1)" §3): start omp in a folder with a given environment, negotiate protocol 2, send commands and
// staged commands, collect responses, frames and stderr, and stop the process and every process below it by
// the recorded ids (src/procs.ts): at the end, on a throw, and on SIGINT or SIGTERM of the script.
// No other process is signalled. `simul-spheres why` and the lab (probes/lab.ts) both use it.

export type RpcCommand = { id: string; type: string; [k: string]: unknown };

export interface RpcSeen {
	responses: Record<string, unknown>;
	frames: Record<string, unknown>[];
}

/** Commands sent once `after` holds over what has arrived so far (checked after each frame and every 500 ms). */
export interface RpcStage {
	after: (seen: RpcSeen) => boolean;
	commands: RpcCommand[];
}

export interface RpcOptions {
	/** The omp executable; default `omp` on PATH. */
	omp?: string;
	cwd: string;
	/** The whole process environment of omp. */
	env: Record<string, string>;
	/** Arguments after `--mode rpc`. */
	args?: string[];
	/** Sent after the `ready` frame and the protocol negotiation. */
	commands: RpcCommand[];
	stages?: RpcStage[];
	/** Without `done`: waited for after every command id has its response (lab probes). */
	until?: () => boolean;
	/** The end condition instead of the responses and `until`: ends the session when it holds, also before a response. */
	done?: (seen: RpcSeen) => boolean;
	timeoutMs?: number;
	/** Time to wait after the end condition before omp is stopped. */
	settleMs?: number;
}

export interface RpcResult extends RpcSeen {
	/** Every frame that is not a response, in arrival order; `_at` is its arrival time. */
	frames: Record<string, unknown>[];
	stderr: string;
	exit: number | null;
	/** omp sent its `ready` frame. */
	ready: boolean;
	/** omp closed its stdout before the end condition held. */
	eof: boolean;
	/** The end condition did not hold before the timeout. */
	timedOut: boolean;
}

export async function rpcSession(o: RpcOptions): Promise<RpcResult> {
	const command = o.omp ?? "omp";
	const proc = Bun.spawn([command, "--mode", "rpc", ...(o.args ?? [])], {
		cwd: o.cwd,
		env: o.env,
		stdin: "pipe",
		stdout: "pipe",
		stderr: "pipe",
	});
	return withTrackedChild(proc, () => runSession(proc, o, command));
}

async function runSession(proc: Bun.Subprocess<"pipe", "pipe", "pipe">, o: RpcOptions, command: string): Promise<RpcResult> {
	// Read stderr while omp runs, so a full pipe never blocks it.
	const stderr = new Response(proc.stderr).text();
	let result;
	let finished;
	try {
		result = await talk(proc, o);
	} finally {
		await stop(proc.pid);
		// If ps never saw the child, stop cannot safely signal it. End RPC
		// through its own pipe, after stop has had a chance to find descendants.
		const stdin = proc.exitCode === null && proc.signalCode === null ? closeInput(proc.stdin) : undefined;
		try {
			finished = await awaitProcessSignals(`${command} --mode rpc`,
				{ exit: proc.exited, stderr, ...(stdin && { stdin }) }, 5000);
		} finally {
			await stop(proc.pid);
		}
	}
	return { ...result, exit: finished.exit, stderr: finished.stderr };
}

async function closeInput(input: Bun.FileSink): Promise<void> {
	try {
		await input.end();
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code !== "EPIPE") throw error;
	}
}

async function talk(proc: Bun.Subprocess<"pipe", "pipe", "pipe">, o: RpcOptions): Promise<Omit<RpcResult, "stderr" | "exit">> {
	const responses: Record<string, unknown> = {};
	const frames: Record<string, unknown>[] = [];
	const seen = { responses, frames };
	const stages = [...(o.stages ?? [])];
	const want = new Set([...o.commands, ...stages.flatMap(st => st.commands)].map(c => c.id));
	let ready = false;
	let eof = false;
	// A write to an omp that has ended fails (EPIPE); the read loop then sees the end of its stdout.
	const send = (cs: object[]) => {
		try {
			for (const c of cs) proc.stdin.write(`${JSON.stringify(c)}\n`);
			proc.stdin.flush();
		} catch {}
	};
	const advance = () => {
		while (ready && stages.length && stages[0].after(seen)) send(stages.shift()!.commands);
	};
	const finished = () => (o.done ? o.done(seen) : !want.size && (!o.until || o.until()));
	const deadline = Date.now() + (o.timeoutMs ?? 120_000);
	const reader = proc.stdout.getReader();
	let buf = "";
	const decoder = new TextDecoder();
	const chunks: Record<string, string> = {};
	let pending: Promise<ReadableStreamReadResult<Uint8Array>> | null = null;
	while (!finished() && Date.now() < deadline) {
		pending ??= reader.read();
		const chunk = await Promise.race([pending, Bun.sleep(Math.max(1, Math.min(500, deadline - Date.now()))).then(() => null)]);
		if (!chunk) refresh(); // record what omp has started (MCP servers) while it runs
		advance();
		if (!chunk) continue;
		pending = null;
		if (chunk.done) {
			eof = true;
			break;
		}
		buf += decoder.decode(chunk.value, { stream: true });
		let nl: number;
		while ((nl = buf.indexOf("\n")) >= 0) {
			const line = buf.slice(0, nl);
			buf = buf.slice(nl + 1);
			let msg: Record<string, unknown>;
			try {
				msg = JSON.parse(line);
			} catch {
				continue;
			}
			if (msg?.type === "rpc_chunk") {
				// Protocol 2 splits a large frame (get_available_models) into base64 chunks.
				const id = String(msg.chunkId);
				chunks[id] = (chunks[id] ?? "") + Buffer.from(String(msg.data), "base64").toString("latin1");
				if (msg.index !== Number(msg.count) - 1) continue;
				msg = JSON.parse(Buffer.from(chunks[id], "latin1").toString("utf8"));
				delete chunks[id];
			}
			// Startup output can be valid JSON without being an RPC frame.
			if (typeof msg?.type !== "string") continue;
			if (msg.type === "ready" && !ready) {
				ready = true;
				send([{ id: "negotiate", type: "negotiate_protocol", protocolVersion: 2 }, ...o.commands]);
			}
			// The arrival time, so a probe can order frames against the provider-request and trace records.
			msg._at = Date.now();
			if (msg.type === "response") {
				if (typeof msg.id === "string" && want.has(msg.id)) {
					responses[msg.id] = msg;
					want.delete(msg.id);
				}
			} else frames.push(msg);
			advance();
		}
	}
	const timedOut = !eof && !finished();
	if (o.settleMs) await Bun.sleep(o.settleMs);
	return { responses, frames, ready, eof, timedOut };
}
