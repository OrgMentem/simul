import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Plan, SphereList } from "../src/index.ts";
import { pidAlive } from "../src/write.ts";

export type WorkerTools = Pick<Plan, "allow" | "deny"> & { lists: Record<string, SphereList> };
export type WorkerStartup = {
	status: "applied" | "failed" | "no spheres file";
	modules?: string[];
	tools?: WorkerTools;
};

const uid = process.getuid?.();
let key: string | undefined;
let ownsSnapshot = false;

export function workerStartupPath(): string {
	if (!key) {
		// Use the OS process start time, not the clock of this JavaScript thread.
		let started: string | undefined;
		if (process.platform === "linux") {
			const stat = fs.readFileSync("/proc/self/stat", "utf8");
			started = stat.slice(stat.lastIndexOf(") ") + 2).split(" ")[19];
		} else {
			const result = Bun.spawnSync(["/bin/ps", "-o", "lstart=", "-p", String(process.pid)], { env: { LC_ALL: "C", TZ: "UTC" } });
			if (result.exitCode === 0) started = result.stdout.toString().trim().replace(/[^a-zA-Z0-9]/g, "");
		}
		if (!started) throw new Error("cannot determine the omp process start time");
		key = `${process.pid}-${started}`;
	}
	return path.join(process.env.HOME || os.homedir(), ".local", "state", "simul", "workers", `${key}.json`);
}

function checkDirectory(directory: string): void {
	const dir = fs.lstatSync(directory);
	if (!dir.isDirectory() || (uid !== undefined && dir.uid !== uid) || (dir.mode & 0o777) !== 0o700)
		throw new Error(`${directory} is not a private folder`);
}

export function writeWorkerStartup(state: WorkerStartup): void {
	const file = workerStartupPath();
	const directory = path.dirname(file);
	if (!ownsSnapshot) {
		fs.mkdirSync(directory, { mode: 0o700, recursive: true });
		checkDirectory(directory);
		for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
			if (!entry.isFile() && !entry.isSymbolicLink()) continue;
			const pid = /^([1-9]\d*)-[a-zA-Z0-9]+\.json(?:\.[a-f0-9-]+\.tmp)?$/.exec(entry.name)?.[1];
			if (pid && !pidAlive(Number(pid))) fs.rmSync(path.join(directory, entry.name), { force: true });
		}
		fs.rmSync(file, { force: true });
	} else checkDirectory(directory);
	const staged = `${file}.${crypto.randomUUID()}.tmp`;
	const fd = fs.openSync(staged, "wx", 0o600);
	try {
		try { fs.writeFileSync(fd, JSON.stringify({ key, state })); } finally { fs.closeSync(fd); }
		fs.renameSync(staged, file);
		ownsSnapshot = true;
	} finally {
		fs.rmSync(staged, { force: true });
	}
}

export function readWorkerStartup(cache?: { stamp?: string; state?: WorkerStartup }): WorkerStartup | undefined {
	try {
		const file = workerStartupPath();
		checkDirectory(path.dirname(file));
		if (cache) {
			const st = fs.lstatSync(file, { bigint: true });
			const stamp = `${st.dev}:${st.ino}:${st.ctimeNs}`;
			if (stamp === cache.stamp) return cache.state;
			cache.stamp = stamp;
			cache.state = undefined;
		}
		const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		try {
			const st = fs.fstatSync(fd, { bigint: true });
			if (!st.isFile() || (uid !== undefined && st.uid !== BigInt(uid)) || (st.mode & 0o777n) !== 0o600n) return;
			const doc = JSON.parse(fs.readFileSync(fd, "utf8")) as { key: string; state: WorkerStartup };
			if (doc?.key !== key) return;
			const state = doc.state;
			if (state?.status !== "failed" && state?.status !== "no spheres file" &&
				!(state?.status === "applied" && Array.isArray(state.modules) && state.tools &&
					Array.isArray(state.tools.allow) && Array.isArray(state.tools.deny) && state.tools.lists)) return;
			if (cache) {
				cache.stamp = `${st.dev}:${st.ino}:${st.ctimeNs}`;
				cache.state = state;
			}
			return state;
		} finally { fs.closeSync(fd); }
	} catch { /* The worker can still use its last policy or its environment snapshot. */ }
}

export function removeWorkerStartup(): void {
	if (ownsSnapshot) {
		const file = workerStartupPath();
		checkDirectory(path.dirname(file));
		fs.rmSync(file, { force: true });
		ownsSnapshot = false;
	}
}
