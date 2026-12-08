import * as fs from "node:fs";
import * as path from "node:path";
import { awaitProcessSignals, ProcessSignalTimeout } from "../procs.ts";

const SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
const SDK_ENV = ["PI_CONFIG_DIR", "OMP_PROFILE", "PI_PROFILE", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "OMP_WORKTREE_DIR"];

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

/** No home, credentials, network, child process or writes for executable providers. */
export function isolatedCommand(command: string[], read: readonly string[] = []): string[] | null {
	if (process.platform === "darwin" && fs.existsSync("/usr/bin/sandbox-exec")) {
		const files = read.map(p => {
			const real = fs.realpathSync(p);
			return fs.statSync(real).isDirectory() ? `(subpath ${JSON.stringify(real)})`
				: `(literal ${JSON.stringify(real)}) (literal ${JSON.stringify(path.dirname(real))})`;
		}).join(" ");
		const restrictRead = read.length ? `(deny file-read-data)(allow file-read-data
			(literal "/") (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share/icu") (subpath "/dev") (subpath "/private/var/db/dyld") ${files})` : "";
		const restrictExec = `(deny process-exec)(allow process-exec (literal ${JSON.stringify(fs.realpathSync(command[0]))}))`;
		const profile = `(version 1)(allow default)(deny network*)(deny file-write*)(deny process-fork)(deny mach-lookup)(deny ipc*)(deny signal)${restrictRead}${restrictExec}`;
		const sandboxed = ["/usr/bin/sandbox-exec", "-p", profile, ...command];
		return read.length ? ["/bin/sh", "-c", 'ulimit -c 0 && ulimit -n 128 && ulimit -t 5 && exec \"$@\"', "kit-provider", ...sandboxed] : sandboxed;
	}
	if (!read.length && process.platform === "linux") {
		const sandbox = Bun.which("bwrap");
		if (sandbox) return [sandbox, "--unshare-all", "--die-with-parent", "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc", "--", ...command];
	}
	return null;
}

export const DISCOVERY_TIMEOUT = "The isolated omp discovery check timed out";
export class DiscoveryTimeout extends Error {
	constructor(reason?: string) { super(reason ? `${DISCOVERY_TIMEOUT}: ${reason}` : DISCOVERY_TIMEOUT); }
}

export async function boundedOutput(command: string[], options: { cwd: string; env: Record<string, string>; ms: number; bytes: number; input?: string }): Promise<string> {
	const label = command.find(arg => arg.endsWith("/discovery-worker.ts")) ?? command[0];
	const started = performance.now();
	const proc = Bun.spawn(command, { cwd: options.cwd, env: options.env, stdin: options.input === undefined ? "ignore" : new Blob([options.input]),
		stdout: "pipe", stderr: "ignore", timeout: options.ms, killSignal: "SIGKILL" });
	const read = async () => {
		const decoder = new TextDecoder();
		let size = 0, output = "";
		for await (const part of proc.stdout) {
			size += part.byteLength;
			if (size > options.bytes) throw new Error("Discovery output exceeds the limit");
			output += decoder.decode(part, { stream: true });
		}
		return output + decoder.decode();
	};
	try {
		const { stdout, exit } = await awaitProcessSignals(label, { stdout: read(), exit: proc.exited }, options.ms + 1000);
		if (proc.signalCode === "SIGKILL" && performance.now() - started >= options.ms)
			throw new DiscoveryTimeout(`${label} did not exit`);
		if (exit !== 0) throw new Error(`Discovery command failed: ${label}`);
		return stdout;
	} catch (error) {
		if (error instanceof ProcessSignalTimeout) throw new DiscoveryTimeout(error.message);
		throw error;
	} finally {
		if (proc.exitCode === null && proc.signalCode === null) proc.kill("SIGKILL");
	}
}
