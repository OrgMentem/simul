import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { discoveryEnv, isolatedCommand, NO_SANDBOX, workerReply } from "./discovery-isolation.ts";
import type { DeclarativeInput } from "./discovery-worker.ts";

const VERSION = /^omp\/(\d+\.\d+\.\d+(?:-[\w.-]+)?)(?:\s|$)/;
const WORKER = path.join(import.meta.dir, "discovery-worker.ts");

/**
 * The installed omp. Kit loads its discovery worker into this executable as an
 * extension, so a check runs the code that sessions run, at their version.
 */
export interface OmpHost {
	executable: string;
	version: string;
}

export function installedOmp(home: string): OmpHost | undefined {
	const found = Bun.which("omp", { PATH: process.env.PATH });
	if (!found) return;
	// A Tern install links to a versioned executable; keep that one for the whole check.
	const executable = fs.realpathSync(found);
	const result = Bun.spawnSync([executable, "--version"], { cwd: home, env: discoveryEnv(home), timeout: 2500, maxBuffer: 4096, stdin: "ignore", stderr: "ignore" });
	const version = result.success ? VERSION.exec(result.stdout.toString())?.[1] : undefined;
	return version ? { executable, version } : undefined;
}

export function installedOmpVersion(home: string): string | undefined {
	return installedOmp(home)?.version;
}

export type KitOmpState = { status: "ready"; version: string } | { status: "missing"; version: null };

export function ompState(omp: OmpHost | undefined): KitOmpState {
	return omp ? { status: "ready", version: omp.version } : { status: "missing", version: null };
}

export type WorkerRequest =
	| { mode: "declarative"; agentDir: string; home: string; input: DeclarativeInput }
	| { mode: "provider"; file: string; project: string };

/**
 * The folder where omp unpacked its native addon (130 MB) for this version,
 * as omp's own loader picks it. A check reuses that copy: unpacking it again
 * would take 1.5 s and write outside the scratch folder.
 */
export function ompNativesDir(version: string): string | undefined {
	const override = process.env.PI_NATIVES_DIR?.trim(), data = process.env.XDG_DATA_HOME;
	const dir = override && path.isAbsolute(override) ? override
		: data && fs.existsSync(path.join(data, "omp")) ? path.join(data, "omp", "natives")
		: path.join(os.homedir(), ".omp", "natives");
	return fs.existsSync(path.join(dir, version)) ? dir : undefined;
}

/**
 * Run the discovery worker inside the installed omp. omp imports `-e` modules
 * before it makes a session, so the worker reports and ends the process before
 * omp starts MCP servers, LSP or a model turn. A scratch folder is omp's agent
 * folder for this start: it takes omp's startup databases, and its empty
 * settings load no auth broker and no other extension. The worker reads the
 * real agent folder from the request.
 */
export async function runHostedWorker<T>(omp: OmpHost, request: WorkerRequest,
	options: { cwd?: string; env: Record<string, string>; read?: readonly string[]; ms: number; bytes: number }): Promise<T> {
	const natives = ompNativesDir(omp.version);
	if (!natives) throw new Error(`Discovery command failed: omp ${omp.version} has not unpacked its native addon; start omp once`);
	const scratch = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-omp-")));
	try {
		const file = path.join(scratch, "request.json");
		fs.writeFileSync(file, JSON.stringify(request), { mode: 0o600 });
		const read = options.read && [...options.read, omp.executable, path.join(natives, omp.version), scratch];
		const command = isolatedCommand([omp.executable, "--no-extensions", "-e", WORKER, "--no-session", "--mode", "rpc", "--allow-home"], read, scratch);
		if (!command) throw new Error(NO_SANDBOX);
		const env = { ...options.env, PI_CODING_AGENT_DIR: scratch, TMPDIR: scratch, PI_NATIVES_DIR: natives, SIMUL_KIT_REQUEST: file };
		return await workerReply(command, { cwd: options.cwd ?? scratch, env, ms: options.ms, bytes: options.bytes }) as T;
	} finally {
		fs.rmSync(scratch, { recursive: true, force: true });
	}
}
