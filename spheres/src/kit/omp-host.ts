import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { discoveryEnv, isolatedCommand, NO_SANDBOX, workerReply } from "./discovery-isolation.ts";
import type { DeclarativeInput } from "./discovery-worker.ts";
import { ompProfileName } from "../move/common.ts";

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

export type KitOmpState = { status: "ready"; version: string } | { status: "missing" | "unusable"; version: null; reason: string };

export function ompState(omp: OmpHost | undefined): KitOmpState {
	return omp ? { status: "ready", version: omp.version } : ompAbsence();
}

/** Why `installedOmp` found none: no omp on PATH, or one that Kit cannot run. */
export function ompAbsence(): Extract<KitOmpState, { version: null }> {
	// An npm or bun install of omp is a script; the sandbox runs only the executable it names.
	const found = Bun.which("omp", { PATH: process.env.PATH });
	return found ? { status: "unusable", version: null, reason: `Kit cannot run omp at ${found} to read its version` }
		: { status: "missing", version: null, reason: "Kit cannot find omp on this host" };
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

/**
 * What the caller asks for. The project is the folder that omp would start in.
 * A batch checks each job's project in turn and replies with one entry per job:
 * its result, its error text, or null when the deadline came first. A result
 * larger than `jobBytes` as JSON becomes that job's error.
 */
export type WorkerRequest =
	| { mode: "declarative"; agentDir: string; home: string; project: string; input: DeclarativeInput }
	| { mode: "declarative-batch"; agentDir: string; home: string; jobBytes: number; jobs: { project: string; input: DeclarativeInput }[] }
	| { mode: "provider"; file: string; project: string };

/** What the worker reads: the request, the named omp profile, and its own deadline. */
export type HostedRequest = WorkerRequest & { profile?: string; ms: number };

/**
 * The folder where omp unpacked its native addon (130 MB) for this version,
 * as omp's own loader picks it. A check reuses that copy: unpacking it again
 * would take 1.5 s and write outside the scratch folder.
 */
export function ompNativesDir(version: string): string | undefined {
	const data = process.env.XDG_DATA_HOME;
	let override = process.env.PI_NATIVES_DIR?.trim();
	if (override === "~" || override?.startsWith("~/")) override = os.homedir() + override.slice(1);
	const dir = override && path.isAbsolute(override) ? path.normalize(override)
		: data && fs.existsSync(path.join(data, "omp")) ? path.join(data, "omp", "natives")
		: path.join(os.homedir(), ".omp", "natives");
	return fs.existsSync(path.join(dir, version)) ? dir : undefined;
}

const SCRATCH = "simul-kit-omp-";
/** A planned-file mirror (`previewFiles`): `kit-preview-<process ID>-…`. */
export const MIRROR = "kit-preview-";
let swept = false;

/**
 * A killed Kit process leaves its scratch folders and mirrors; no check runs for a minute. A mirror names its process,
 * which keeps it while it runs. One with no process ID is an earlier release's, which may still run: it has an hour.
 */
export function sweepScratch() {
	if (swept) return;
	swept = true;
	const now = Date.now();
	for (const name of fs.readdirSync(os.tmpdir())) {
		const mirror = name.startsWith(MIRROR);
		if (!mirror && !name.startsWith(SCRATCH)) continue;
		const dir = path.join(os.tmpdir(), name), owner = mirror ? Number(/^\d+(?=-)/.exec(name.slice(MIRROR.length))?.[0]) : 0;
		if (owner) {
			try { process.kill(owner, 0); continue; }
			catch (error) { if ((error as NodeJS.ErrnoException).code !== "ESRCH") continue; }
		}
		try { if (now - fs.statSync(dir).mtimeMs > (mirror && !owner ? 3_600_000 : 60_000)) fs.rmSync(dir, { recursive: true, force: true }); } catch {}
	}
}

/**
 * Run the discovery worker inside the installed omp. omp imports `-e` modules
 * before it makes a session, so the worker reports and ends the process before
 * omp starts MCP servers, LSP or a model turn. A scratch folder is omp's agent
 * folder and working folder for this start: it takes omp's startup databases,
 * its empty settings load no auth broker and no other extension, and omp loads
 * no project `.env`. The worker reads the real agent folder, profile and project
 * from the request. omp ignores an agent folder under a named profile, so the
 * profile goes in the request, not the environment.
 */
export async function runHostedWorker<T>(omp: OmpHost, request: WorkerRequest,
	options: { env: Record<string, string>; profile?: string; read?: readonly string[]; ms: number; bytes: number; signal?: AbortSignal }): Promise<T> {
	sweepScratch();
	const scratch = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), SCRATCH)));
	try {
		// Without an unpacked addon for this version, omp unpacks one into the scratch folder (about 1.5 s).
		const natives = ompNativesDir(omp.version) ?? scratch;
		const { OMP_PROFILE, PI_PROFILE, ...env } = options.env;
		// Kit's own rule, as for its agent folder: an empty OMP_PROFILE or "default" is the default profile.
		// A process that Kit started without the profile in its environment gets it from its caller.
		const profile = request.mode === "provider" ? "" : options.profile ?? ompProfileName();
		const hosted: HostedRequest = { ...request, ms: options.ms, ...(profile && { profile }) };
		const file = path.join(scratch, "request.json");
		fs.writeFileSync(file, JSON.stringify(hosted), { mode: 0o600 });
		const read = options.read && [...options.read, omp.executable, ...(natives === scratch ? [] : [path.join(natives, omp.version)]), scratch];
		const command = isolatedCommand([omp.executable, "--no-extensions", "-e", WORKER, "--no-session", "--mode", "rpc", "--allow-home"], read, scratch);
		if (!command) throw new Error(NO_SANDBOX);
		Object.assign(env, { PI_CODING_AGENT_DIR: scratch, TMPDIR: scratch, PI_NATIVES_DIR: natives, SIMUL_KIT_REQUEST: file });
		return await workerReply(command, { cwd: scratch, env, ms: options.ms, bytes: options.bytes, signal: options.signal }) as T;
	} finally {
		fs.rmSync(scratch, { recursive: true, force: true });
	}
}
