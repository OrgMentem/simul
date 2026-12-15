import * as fs from "node:fs";

// The processes that this script started, and only those. A run records each process it starts (a root)
// and every process below it while it runs; it stops them by process id at its end, on a thrown error, and
// on SIGINT or SIGTERM of the script. A record holds the start time of the process, so an id that the
// system has given to another process since is never signalled. No name pattern, no `pkill`.
// With SIMUL_SPHERES_PID_LOG set, each new record is appended to that file as one JSON line.

interface Row {
	ppid: number;
	start: string;
}

interface Rec {
	start: string;
	root: number;
}

const known = new Map<number, Rec>();
let hooked = false;
let stopping: Promise<void> | null = null;

/** Every process of the system: its parent and its start time (`ps -A -o pid=,ppid=,lstart=`). */
function table(): Map<number, Row> {
	const r = Bun.spawnSync(["ps", "-A", "-o", "pid=,ppid=,lstart="], { stdout: "pipe", stderr: "ignore" });
	const out = new Map<number, Row>();
	for (const line of r.stdout.toString().split("\n")) {
		const m = /^\s*(\d+)\s+(\d+)\s+(.+?)\s*$/.exec(line);
		if (m) out.set(Number(m[1]), { ppid: Number(m[2]), start: m[3] });
	}
	return out;
}

/** A recorded process that still runs as the same process. */
function alive(pid: number, rec: Rec, t: Map<number, Row>): boolean {
	return t.get(pid)?.start === rec.start;
}

function record(pid: number, rec: Rec): void {
	known.set(pid, rec);
	const file = process.env.SIMUL_SPHERES_PID_LOG;
	if (file) fs.appendFileSync(file, `${JSON.stringify({ pid, ...rec })}\n`);
}

/** Record every process that now runs below a live recorded process. */
export function refresh(t = table()): void {
	const children = new Map<number, number[]>();
	for (const [pid, row] of t) children.set(row.ppid, [...(children.get(row.ppid) ?? []), pid]);
	const queue = [...known].filter(([pid, rec]) => alive(pid, rec, t));
	while (queue.length) {
		const [pid, rec] = queue.shift()!;
		for (const kid of children.get(pid) ?? []) {
			const row = t.get(kid)!;
			if (known.get(kid)?.start === row.start) continue;
			const next = { start: row.start, root: rec.root };
			record(kid, next);
			queue.push([kid, next]);
		}
	}
}

/** Record a process that this script has just started. */
export function track(pid: number): void {
	const row = table().get(pid);
	if (!row) return; // it has already ended
	record(pid, { start: row.start, root: pid });
	// The script is being stopped: a process that its code starts now gets no time to run.
	if (stopping) return signal(pid, "SIGKILL");
	refresh();
	hookExit();
}

/** Clean up probe files after tracked children stop, even on a signal. */
export function cleanupOnExit(cleanup: () => void): void {
	hookExit();
	process.on("exit", cleanup);
}

function hookExit(): void {
	if (hooked) return;
	hooked = true;
	for (const [sig, code] of [["SIGINT", 130], ["SIGTERM", 143]] as const)
		process.on(sig, () => {
			void stopAll().finally(() => process.exit(code));
		});
	// A last, synchronous pass when the script ends some other way (an uncaught error).
	process.on("exit", () => {
		if (known.size === 0) return;
		const t = table();
		for (const [pid, rec] of known) if (alive(pid, rec, t)) signal(pid, "SIGKILL");
	});
}

function signal(pid: number, sig: NodeJS.Signals): void {
	try {
		process.kill(pid, sig);
	} catch {}
}

/**
 * Stop the recorded processes of one root (or of every root): SIGTERM to each that still runs, then
 * SIGKILL to each that runs after `graceMs` (also one recorded in the meantime). Returns when none runs,
 * or after 3 s more. A process that still runs stays recorded, for the last pass at exit.
 */
export async function stop(root?: number, graceMs = 2000): Promise<void> {
	const mine = () => [...known].filter(([, rec]) => root === undefined || rec.root === root);
	// A record gets its root from its recorded parent. With no record of this root left (an earlier stop removed
	// them, or the process ended before `track`), no `ps` pass can find a process of this root: skip them all.
	if (!mine().length) return;
	refresh();
	const live = () => {
		const t = table();
		return mine().filter(([pid, rec]) => alive(pid, rec, t));
	};
	for (const [pid] of live()) signal(pid, "SIGTERM");
	let until = Date.now() + graceMs;
	while (live().length && Date.now() < until) await Bun.sleep(100);
	refresh();
	for (const [pid] of live()) signal(pid, "SIGKILL");
	until = Date.now() + 3000;
	while (live().length && Date.now() < until) await Bun.sleep(100);
	const t = table();
	for (const [pid, rec] of mine()) if (!alive(pid, rec, t)) known.delete(pid);
}

/** Stop every recorded process; one run at a time. */
export function stopAll(): Promise<void> {
	stopping ??= stop();
	return stopping;
}

export class ProcessSignalTimeout extends Error {
	constructor(command: string, missing: string[]) {
		super(`${command} did not report ${missing.join(", ")} before the deadline`);
	}
}

/** Bound the result separately from the child's lifetime. A dead child can still miss a notification. */
export async function awaitProcessSignals<S extends Record<string, Promise<unknown>>>(command: string, signals: S, ms: number) {
	const missing = new Set(Object.keys(signals));
	const deadline = Promise.withResolvers<never>();
	const timer = setTimeout(() => deadline.reject(new ProcessSignalTimeout(command, [...missing])), ms);
	try {
		const complete = Promise.all(Object.entries(signals).map(async ([name, signal]) => {
			const value = await signal;
			missing.delete(name);
			return [name, value] as const;
		}));
		const results = await Promise.race([complete, deadline.promise]);
		return Object.fromEntries(results) as { [K in keyof S]: Awaited<S[K]> };
	} finally { clearTimeout(timer); }
}
