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
type Child = Pick<Bun.Subprocess, "pid" | "kill" | "exitCode" | "signalCode">;
const owned = new Set<Child>();
let unhook: (() => void) | undefined;
let permanent = false;
let stopping: Promise<void> | null = null;
const interrupted = new AbortController();
const draining = new Set<Promise<void>>();
let stoppingChildren: Promise<void> | undefined;
let exiting: Promise<void> | undefined;

/** Every process of the system: its parent and its start time (`ps -A -o pid=,ppid=,lstart=`). */
const ps = ["ps", "-A", "-o", "pid=,ppid=,lstart="];
function table(): Map<number, Row> {
	const timeout = 2000;
	const r = Bun.spawnSync(ps, { stdout: "pipe", stderr: "ignore", timeout, killSignal: "SIGKILL" });
	return parseTable(r.stdout.toString());
}

function parseTable(text: string): Map<number, Row> {
	const out = new Map<number, Row>();
	for (const line of text.split("\n")) {
		const m = /^\s*(\d+)\s+(\d+)\s+(.+?)\s*$/.exec(line);
		if (m) out.set(Number(m[1]), { ppid: Number(m[2]), start: m[3] });
	}
	return out;
}

/** Keep the signal handler runnable even when ps stalls or its output pipe stays open. */
async function snapshot(ms: number, interrupt?: AbortSignal): Promise<Map<number, Row>> {
	interrupt?.throwIfAborted();
	const proc = Bun.spawn(ps, { stdout: "pipe", stderr: "ignore", stdin: "ignore" });
	try {
		const { stdout } = await awaitProcessSignals("ps", { stdout: new Response(proc.stdout).text(), exit: proc.exited }, ms, interrupt);
		return parseTable(stdout);
	} catch (error) {
		if (error instanceof ProcessSignalTimeout) return new Map();
		throw error;
	} finally {
		killChild(proc);
	}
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
	let row = table().get(pid);
	let snapshot: Map<number, Row> | undefined;
	if (!row) {
		// A failed or incomplete ps can miss a running child. Use the snapshot
		// normally taken by refresh, but never adopt a late PID from another parent.
		snapshot = table();
		row = snapshot.get(pid);
	}
	if (!row || (snapshot && row.ppid !== process.pid)) return;
	record(pid, { start: row.start, root: pid });
	// The script is being stopped: a process that its code starts now gets no time to run.
	if (stopping) signal(pid, "SIGKILL");
	else refresh(snapshot);
	hookExit();
}

function recordDirect(child: Child, t: Map<number, Row>): void {
	const row = t.get(child.pid);
	if (row?.ppid !== process.pid || child.exitCode !== null || child.signalCode !== null) return;
	record(child.pid, { start: row.start, root: child.pid });
	refresh(t);
}

function killChild(child: Child): void {
	if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
}

/** Keep the spawn handle until cleanup finishes, even if neither ps snapshot saw the child. */
export async function withTrackedChild<T>(child: Child, run: () => Promise<T>): Promise<T> {
	hookExit(false);
	owned.add(child);
	try {
		recordDirect(child, await snapshot(2000, interrupted.signal));
		const next = await snapshot(2000, interrupted.signal);
		if (known.has(child.pid)) refresh(next);
		else recordDirect(child, next);
		if (stopping) killChild(child);
		return await run();
	} finally {
		// The doctor's finally block must run before the CLI can finish draining.
		if (stoppingChildren) await stoppingChildren;
		if (exiting && !draining.size) await exiting;
		owned.delete(child);
		killChild(child);
		if (!permanent && !owned.size && !known.size) unhook?.();
	}
}

/** Clean up probe files after tracked children stop, even on a signal. */
export function cleanupOnExit(cleanup: () => void): void {
	hookExit();
	process.on("exit", cleanup);
}

/**
 * Let a bounded operation unwind its own finally blocks before signal exit. In
 * particular, doctor must still be able to launch `omp ps` to find its daemon.
 * Join the same exit here so a CLI's normal process.exit cannot win the race.
 */
export async function withSignalCleanup<T>(run: (signal: AbortSignal) => Promise<T>): Promise<T> {
	hookExit();
	const done = Promise.withResolvers<void>();
	draining.add(done.promise);
	try {
		interrupted.signal.throwIfAborted();
		return await run(interrupted.signal);
	} finally {
		draining.delete(done.promise);
		done.resolve();
		if (exiting) await exiting;
	}
}

function hookExit(keep = true): void {
	permanent ||= keep;
	if (unhook) return;
	const quit = (code: number) => {
		if (exiting) return;
		// Stop RPC before waiting for its caller. The caller may still have to
		// query the detached daemon and remove its scratch folder.
		stoppingChildren = (async () => {
			if (!owned.size) return;
			const t = await snapshot(900);
			for (const child of owned) recordDirect(child, t);
			for (const child of owned) {
				await stop(child.pid);
				killChild(child);
			}
		})();
		exiting = Promise.all([stoppingChildren, ...draining]).then(() => stopAll()).finally(() => process.exit(code));
		interrupted.abort();
	};
	const int = () => quit(130);
	const term = () => quit(143);
	// A last, synchronous pass also covers uncaught errors and failed ps lookups.
	const exit = () => {
		for (const child of owned) killChild(child);
		if (known.size === 0) return;
		const t = table();
		for (const [pid, rec] of known) if (alive(pid, rec, t)) signal(pid, "SIGKILL");
	};
	process.on("SIGINT", int);
	process.on("SIGTERM", term);
	process.on("exit", exit);
	unhook = () => {
		process.off("SIGINT", int);
		process.off("SIGTERM", term);
		process.off("exit", exit);
		unhook = undefined;
	};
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
export async function awaitProcessSignals<S extends Record<string, Promise<unknown>>>(command: string, signals: S, ms: number, interrupt?: AbortSignal) {
	const missing = new Set(Object.keys(signals));
	const deadline = Promise.withResolvers<never>();
	const abort = () => deadline.reject(interrupt?.reason);
	interrupt?.throwIfAborted();
	interrupt?.addEventListener("abort", abort);
	const timer = setTimeout(() => deadline.reject(new ProcessSignalTimeout(command, [...missing])), ms);
	try {
		const complete = Promise.all(Object.entries(signals).map(async ([name, signal]) => {
			const value = await signal;
			missing.delete(name);
			return [name, value] as const;
		}));
		const results = await Promise.race([complete, deadline.promise]);
		return Object.fromEntries(results) as { [K in keyof S]: Awaited<S[K]> };
	} finally {
		clearTimeout(timer);
		interrupt?.removeEventListener("abort", abort);
	}
}
