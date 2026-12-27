import * as fs from "node:fs";
import * as path from "node:path";
import { awaitProcessSignals, ProcessSignalTimeout } from "../procs.ts";

const SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
// The profile is not here: the hosted worker gets it in its request (omp-host.ts).
const SDK_ENV = ["PI_CONFIG_DIR", "PI_NATIVES_DIR", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "OMP_WORKTREE_DIR",
	"OVNFS_STATE", "OVNFS_MOUNT"];

export function discoveryEnv(home: string, agentDir?: string): Record<string, string> {
	const env: Record<string, string> = { HOME: home, PATH: SYSTEM_PATH, LC_ALL: "C", DO_NOT_TRACK: "1", BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0" };
	for (const key of SDK_ENV) if (process.env[key]) env[key] = process.env[key]!;
	if (process.env.SIMUL_KIT_TEST_DISCOVERY_MS) env.SIMUL_KIT_TEST_DISCOVERY_MS = process.env.SIMUL_KIT_TEST_DISCOVERY_MS;
	if (agentDir) env.PI_CODING_AGENT_DIR = agentDir;
	return env;
}

/** An isolated test may shorten a deadline, never remove or extend it. */
export function discoveryLimit(ms: number) {
	const limit = Number(process.env.SIMUL_KIT_TEST_DISCOVERY_MS);
	return Number.isSafeInteger(limit) && limit > 0 ? Math.min(ms, limit) : ms;
}

export const NO_SANDBOX = "no read-only discovery sandbox on this host";

/**
 * No network, child process or writes outside `write`; with `read`, no home or
 * credentials either (executable providers). A process may signal only itself.
 */
export function isolatedCommand(command: string[], read: readonly string[] = [], write?: string): string[] | null {
	if (process.platform === "darwin" && fs.existsSync("/usr/bin/sandbox-exec")) {
		const files = read.map(p => {
			const real = fs.realpathSync(p);
			return fs.statSync(real).isDirectory() ? `(subpath ${JSON.stringify(real)})`
				: `(literal ${JSON.stringify(real)}) (literal ${JSON.stringify(path.dirname(real))})`;
		}).join(" ");
		// omp reads the user database, the time zone and the system locale as it starts.
		const restrictRead = read.length ? `(deny file-read-data)(allow file-read-data
			(literal "/") (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share/icu") (subpath "/dev") (subpath "/private/var/db/dyld")
			(literal "/private/etc/passwd") (subpath "/private/var/db/timezone") (literal "/Library/Preferences/.GlobalPreferences.plist") ${files})` : "";
		const restrictExec = `(deny process-exec)(allow process-exec (literal ${JSON.stringify(fs.realpathSync(command[0]))}))`;
		const writable = write ? `(allow file-write* (subpath ${JSON.stringify(fs.realpathSync(write))}))` : "";
		const profile = `(version 1)(allow default)(deny network*)(deny file-write*)${writable}(deny process-fork)(deny mach-lookup)(deny ipc*)(deny signal)(allow signal (target self))${restrictRead}${restrictExec}`;
		const sandboxed = ["/usr/bin/sandbox-exec", "-p", profile, ...command];
		return read.length ? ["/bin/sh", "-c", 'ulimit -c 0 && ulimit -n 128 && ulimit -t 5 && exec \"$@\"', "kit-provider", ...sandboxed] : sandboxed;
	}
	if (!read.length && process.platform === "linux") {
		const sandbox = Bun.which("bwrap");
		if (sandbox) return [sandbox, "--unshare-all", "--die-with-parent", "--ro-bind", "/", "/", ...(write ? ["--bind", write, write] : []),
			"--dev", "/dev", "--proc", "/proc", "--", ...command];
	}
	return null;
}

export const DISCOVERY_TIMEOUT = "The isolated omp discovery check timed out";
export class DiscoveryTimeout extends Error {
	constructor(reason?: string) { super(reason ? `${DISCOVERY_TIMEOUT}: ${reason}` : DISCOVERY_TIMEOUT); }
}

const STDERR_TAIL = 4096;

/** The worker's one reply line starts with this mark; omp may write other lines. */
export const WORKER_MARK = "\u001esimul-kit ";

/**
 * Read the worker's reply and stop its process. The worker runs inside omp,
 * which does not let it exit, so the reply line, not the exit, ends the run.
 */
export async function workerReply(command: string[], options: { cwd: string; env: Record<string, string>; ms: number; bytes: number; signal?: AbortSignal }): Promise<unknown> {
	const label = command.find(arg => arg.endsWith("/discovery-worker.ts")) ?? command[0];
	const started = performance.now();
	const proc = Bun.spawn(command, { cwd: options.cwd, env: options.env, stdin: "ignore",
		stdout: "pipe", stderr: "pipe", timeout: options.ms, killSignal: "SIGKILL", signal: options.signal });
	// A start that fails before the worker runs leaves its cause only on stderr; keep the end of it.
	let stderr = "";
	const drained = (async () => {
		const decoder = new TextDecoder();
		for await (const part of proc.stderr) stderr = (stderr + decoder.decode(part, { stream: true })).slice(-STDERR_TAIL);
	})().catch(() => {});
	const read = async () => {
		const decoder = new TextDecoder();
		let size = 0, output = "";
		for await (const part of proc.stdout) {
			size += part.byteLength;
			if (size > options.bytes) throw new Error("Discovery output exceeds the limit");
			output += decoder.decode(part, { stream: true });
			const at = output.indexOf(WORKER_MARK);
			if (at >= 0 && output.includes("\n", at)) {
				proc.kill("SIGKILL");
				break;
			}
		}
		return output + decoder.decode();
	};
	try {
		const { stdout } = await awaitProcessSignals(label, { stdout: read(), exit: proc.exited }, options.ms + 1000);
		const at = stdout.indexOf(WORKER_MARK), end = at < 0 ? -1 : stdout.indexOf("\n", at);
		if (end < 0) {
			if (proc.signalCode === "SIGKILL" && performance.now() - started >= options.ms)
				throw new DiscoveryTimeout(`${label} did not report a result`);
			await Promise.race([drained, Bun.sleep(100)]);
			// Bun and omp end a failed start with a stack and a version line; name the error line.
			const lines = stderr.replace(/\x1b\[[0-9;]*m/g, "").split("\n").map(line => line.trim()).filter(line => line && !/^Bun v\d/.test(line));
			const cause = (lines.findLast(line => /^\w*error\b/i.test(line)) ?? lines.at(-1))?.slice(0, 300);
			throw new Error(`Discovery command failed: ${label}${cause ? `: ${cause}` : ""}`);
		}
		const reply = JSON.parse(stdout.slice(at + WORKER_MARK.length, end)) as { result?: unknown; error?: unknown };
		if (typeof reply.error === "string") throw new Error(`Discovery command failed: ${reply.error}`);
		return reply.result;
	} catch (error) {
		if (error instanceof ProcessSignalTimeout) throw new DiscoveryTimeout(error.message);
		throw error;
	} finally {
		if (proc.exitCode === null && proc.signalCode === null) proc.kill("SIGKILL");
	}
}
