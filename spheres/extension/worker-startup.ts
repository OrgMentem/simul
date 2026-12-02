import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Plan, SphereList } from "../src/index.ts";

export type WorkerTools = Pick<Plan, "allow" | "deny"> & { lists: Record<string, SphereList> };
export type WorkerStartup = {
	status: "applied" | "failed" | "no spheres file";
	modules?: string[];
	tools?: WorkerTools;
};

const uid = process.getuid?.();
const directory = path.join(os.tmpdir(), `simul-spheres-${uid ?? os.userInfo().username}`);
let startupPath: string | undefined;
let ownsSnapshot = false;

export function workerStartupPath(): string {
	if (startupPath) return startupPath;
	// Omp uses Web Workers. Both threads have the same PID, but their clocks start separately.
	const result = Bun.spawnSync(["ps", "-o", "lstart=", "-p", String(process.pid)], { env: { ...process.env, LC_ALL: "C", TZ: "UTC" } });
	const started = result.stdout.toString().trim().replace(/[^a-zA-Z0-9]/g, "");
	if (result.exitCode !== 0 || !started) throw new Error("cannot determine the omp process start time");
	return startupPath = path.join(directory, `${process.pid}-${started}.json`);
}

export function writeWorkerStartup(state: WorkerStartup): void {
	const file = workerStartupPath();
	try { fs.mkdirSync(directory, { mode: 0o700 }); }
	catch (error) { if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error; }
	const dir = fs.lstatSync(directory);
	if (!dir.isDirectory() || (uid !== undefined && dir.uid !== uid) || (dir.mode & 0o777) !== 0o700)
		throw new Error(`${directory} is not a private folder`);
	const staged = `${file}.${crypto.randomUUID()}.tmp`;
	const fd = fs.openSync(staged, "wx", 0o600);
	try {
		try { fs.writeFileSync(fd, JSON.stringify(state)); } finally { fs.closeSync(fd); }
		fs.renameSync(staged, file);
		ownsSnapshot = true;
	} finally {
		fs.rmSync(staged, { force: true });
	}
}

export function readWorkerStartup(): WorkerStartup | undefined {
	try {
		const file = workerStartupPath();
		const dir = fs.lstatSync(directory), st = fs.lstatSync(file);
		if (!dir.isDirectory() || (uid !== undefined && (dir.uid !== uid || st.uid !== uid)) || (dir.mode & 0o777) !== 0o700 ||
			!st.isFile() || (st.mode & 0o777) !== 0o600) return;
		const state: WorkerStartup = JSON.parse(fs.readFileSync(file, "utf8"));
		if (state?.status === "failed" || state?.status === "no spheres file") return state;
		if (state?.status === "applied" && Array.isArray(state.modules) && state.tools &&
			Array.isArray(state.tools.allow) && Array.isArray(state.tools.deny) && state.tools.lists) return state;
	} catch { /* The worker can still use its environment snapshot. */ }
}

export function removeWorkerStartup(): void {
	if (startupPath && ownsSnapshot) {
		fs.rmSync(startupPath, { force: true });
		ownsSnapshot = false;
	}
}
