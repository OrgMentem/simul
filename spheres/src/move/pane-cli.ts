// Host-only pane records. The disk journal still decides the outcome of omp mv.
import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { dlopen } from "bun:ffi";
import { executionId, processStart, stateDir, statusMove } from "./apply";
import { canonicalPath } from "../anchors";
import { home, lstat, syncFile } from "./common";

const kernel = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", {
	flock: { args: ["i32", "i32"], returns: "i32" },
});
const SUFFIX = ".panes";
const LIMIT = 8 * 1024 * 1024;
interface Agent {
	pane: number;
	owner: string;
	pid: number;
	started: number;
	session: string;
	file: string;
	stop: string;
	resume?: string;
	resume_why?: string;
	resume_token?: string;
	resume_window?: string;
	resume_starter?: { pid: number; started: string };
	resume_reclaimed?: boolean;
	replacement?: number;
}
interface Record {
	id: string;
	revision: number;
	generation?: string;
	controller?: string;
	checkpoint_token: string;
	phase: string;
	finishing?: boolean;
	from?: string;
	to?: string;
	dispatched?: boolean;
	plan?: { id: string; from: string; to: string };
	disk?: { outcome: string };
	agents?: Agent[];
	failed?: { id: string; kind?: string; why?: string }[];
	resume_request?: { token: string; pane: number };
}

function parse(text: string, id: string): Record {
	const data: Record = JSON.parse(text);
	if (data?.id !== id || !Number.isSafeInteger(data.revision) || data.revision < 1
		|| typeof data.checkpoint_token !== "string" || !["stopping", "moving", "resuming", "unknown", "rollback-blocked", "resume-blocked"].includes(data.phase)) {
		throw new Error("Invalid move pane record");
	}
	return data;
}

function current(dir: string): Record | null {
	let active: string | undefined;
	for (const name of fs.readdirSync(dir)) {
		if (!name.endsWith(SUFFIX)) continue;
		if (active) throw new Error("More than one folder move has a pane record");
		active = name;
	}
	if (!active) return null;
	const id = executionId(active.slice(0, -SUFFIX.length));
	return readRecord(path.join(dir, active), id);
}

function readRecord(file: string, id: string): Record {
	const info = lstat(file);
	if (!info?.isFile() || info.size > LIMIT) throw new Error("Cannot read the move pane record");
	return parse(fs.readFileSync(file, "utf8"), id);
}

function write(file: string, contents: string) {
	const dir = path.dirname(file), tmp = path.join(dir, `.panes-${randomUUID()}.tmp`);
	const fd = fs.openSync(tmp, "wx", 0o600);
	try {
		try { fs.writeFileSync(fd, contents); fs.fsyncSync(fd); }
		finally { fs.closeSync(fd); }
		fs.renameSync(tmp, file);
		syncFile(dir);
	} finally { fs.rmSync(tmp, { force: true }); }
}

function allowed(active: Record, { journal, resume, live } = statusMove(active.id)) {
	const outcome = active.disk?.outcome;
	if (live || resume.state !== "allowed" || (outcome !== "success" && outcome !== "refused")) return false;
	if (!journal) return outcome === "refused" && !active.dispatched;
	if (journal.outcome !== outcome) return false;
	if (outcome === "refused" && journal.refused === "never_launched") return true;
	// A sheet can spell /private/tmp as /tmp. Only the approved plan can vouch for a different spelling.
	const plan = active.plan;
	if (plan && (plan.id !== journal.id || plan.from !== journal.from || plan.to !== journal.to)) return false;
	const matches = (shown: string | undefined, physical: string | null) =>
		shown === physical || Boolean(plan && shown && canonicalPath(shown) === physical);
	return matches(active.from, journal.from) && matches(active.to, journal.to);
}

function retryResume(active: Record | null, file: string, terminal: string, id: string, input: string) {
	const request: { token: string; generation: string; pane: number; controller: string } = JSON.parse(input);
	const token = executionId(request?.token ?? ""), pane = request?.pane;
	if (!Number.isSafeInteger(pane) || pane <= 0 || !["Simul", "Spheres"].includes(request.controller))
		throw new Error("Invalid request to check a stopped agent");
	const refuse = (refused: string) => ({ record: { refused } });
	if (active && active.id !== id) return refuse("Finish the open move before you check this agent again.");
	const saved = active ?? (lstat(terminal) ? readRecord(terminal, id) : null);
	if (!saved) return refuse("Could not find the saved move.");
	if ((saved.controller ?? "Simul") !== request.controller) return refuse("This move belongs to another controller.");
	if ((saved.generation ?? id) !== request.generation) return refuse("The saved move changed. Check this agent again.");
	const same = saved.resume_request?.token === token && saved.resume_request.pane === pane;
	if (active) return same ? { record: active } : refuse("Finish the open move before you check this agent again.");
	if (!saved.finishing) return refuse("Could not verify the finished move.");
	if (same) {
		const failure = saved.failed?.find(row => row.id === `agent:${pane}` && row.kind !== "resume");
		return failure?.why ? refuse(failure.why) : { record: { done: true } };
	}
	const entry = saved.agents?.find(agent => agent.pane === pane && agent.resume === "deferred" && agent.stop === "stopped");
	if (!entry) return refuse("This agent no longer needs a check.");
	const status = statusMove(id);
	if (status.live) return { record: { waiting: true } };
	if (!allowed(saved, status)) return refuse("Check the folder move before resuming this agent.");
	saved.resume_request = { token, pane };
	saved.phase = "resuming";
	delete saved.finishing;
	saved.checkpoint_token = token;
	saved.revision++;
	saved.failed = saved.failed?.filter(row => row.id !== `agent:${pane}`);
	entry.resume = entry.replacement === undefined ? "checking" : "consumed";
	if (entry.resume === "checking") delete entry.resume_token;
	delete entry.resume_reclaimed;
	delete entry.resume_why;
	// Leave the completed receipt in place until this attempt retires. The
	// active revision is atomic and does not rerun any part of the folder move.
	write(file, JSON.stringify(saved));
	return { record: saved };
}

async function main() {
	const [op, arg, revisionArg, ...extra] = process.argv.slice(2);
	const proofOp = op === "verified-stop" || op === "claim-resume" || op === "verified-resume";
	const starting = op === "start-resume";
	const retrying = op === "retry-resume";
	if (extra.length || (!starting && !retrying && !proofOp && !["discover", "checkpoint", "retire"].includes(op)))
		throw new Error("Invalid move pane operation");
	const id = op === "discover" ? null : executionId(arg ?? "");
	const revision = Number(revisionArg);
	if ((op === "checkpoint" || op === "retire") && (!Number.isSafeInteger(revision) || revision < 1)) throw new Error("Invalid move pane revision");
	const input = op === "checkpoint" || proofOp || retrying ? await Bun.stdin.text() : null;
	if (input !== null && Buffer.byteLength(input) > LIMIT) throw new Error("The move pane record is too large");
	const dir = stateDir();
	if (op === "discover" && !lstat(dir)) return { record: null };
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const lock = fs.openSync(path.join(dir, ".panes.lock"), fs.constants.O_CREAT | fs.constants.O_RDWR | fs.constants.O_NOFOLLOW, 0o600);
	try {
		if (kernel.symbols.flock(lock, starting ? 2 : 2 | 4) !== 0) throw new Error("The move pane record is busy");
		const active = current(dir);
		if (id === null) return { record: active };
		const file = path.join(dir, id + SUFFIX), terminal = file + ".done";
		if (retrying) return retryResume(active, file, terminal, id, input!);
		const retired = lstat(terminal) !== undefined && !(active?.id === id && active.resume_request);
		if (starting) {
			// The guard shell can still die before exec. Record its identity and
			// consume the claim, but leave actual launch proof to Tern.
			const token = executionId(revisionArg ?? ""), pane = Number(process.env.TERN_PANE);
			const entry = active?.agents?.find(a => a.resume_token === token);
			if (!Number.isSafeInteger(pane) || pane <= 0 || !entry || active?.id !== id || active.finishing
				|| (active.resume_request && active.resume_request.pane !== entry.pane) || active.phase !== "resuming"
				|| entry.stop !== "stopped" || entry.resume !== "intent" || !allowed(active))
				throw new Error("The move no longer permits this pane to start");
			const pid = process.ppid, started = processStart(pid);
			if (pid <= 1 || !started) throw new Error("Cannot identify the pane that will start this agent");
			entry.replacement = pane;
			entry.resume_window = process.env.TERN_WINDOW_KEY === undefined ? entry.owner : process.env.TERN_WINDOW_KEY || "main";
			entry.resume_starter = { pid, started };
			entry.resume = "consumed";
			active.revision++;
			write(file, JSON.stringify(active));
			return {};
		}
		if (proofOp) {
			if (retired || active?.id !== id || active.finishing || !Array.isArray(active.agents)) return { stale: true };
			const proof: Agent & { revision?: number; why?: string; reclaim?: { token: string; pane: number } } = JSON.parse(input!);
			if (!proof || !Number.isInteger(proof.pane) || !Number.isInteger(proof.pid) || !Number.isFinite(proof.started)
				|| typeof proof.owner !== "string" || typeof proof.session !== "string" || typeof proof.file !== "string") return { stale: true };
			const entry = active.agents.find(agent => agent.pane === proof.pane && agent.owner === proof.owner
				&& agent.pid === proof.pid && agent.started === proof.started && agent.session === proof.session && agent.file === proof.file);
			if (!entry) return { stale: true };
			if (op === "verified-stop") {
				if (entry.stop === "stopped") { syncFile(dir); return { revision: active.revision }; }
				if (entry.stop !== "intent") return { stale: true };
				entry.stop = "stopped";
			} else {
				if (active.phase !== "resuming" || entry.stop !== "stopped"
					|| (active.resume_request && active.resume_request.pane !== entry.pane)) return { stale: true };
				const consumed = entry.resume === "consumed" || entry.resume === "launched";
				const paired = consumed && entry.resume_token === proof.resume_token && proof.revision === active.revision - 1;
				if (proof.revision !== active.revision && !paired) return { stale: true };
				if (op === "claim-resume") {
					const unspent = entry.resume === "checking" || (entry.resume === "intent" && entry.resume_token);
					const reclaim = proof.reclaim;
					if (consumed && (entry.resume_reclaimed || !reclaim || !entry.resume_token || reclaim.token !== entry.resume_token
						|| !Number.isSafeInteger(entry.replacement) || reclaim.pane !== entry.replacement)) return { stale: true };
					if ((!unspent && !consumed) || !allowed(active)) return { stale: true };
					const starter = entry.resume_starter;
					if (starter && processStart(starter.pid) === starter.started) return { stale: true, record: { waiting: true } };
					const token = executionId(proof.resume_token ?? "");
					if (token === entry.resume_token) return { stale: true };
					entry.resume_token = token;
					if (consumed) entry.resume_reclaimed = true;
					entry.resume = "intent";
					delete entry.replacement;
					delete entry.resume_window;
					delete entry.resume_starter;
				} else {
					if (entry.resume !== "checking" && entry.resume !== "intent" && !consumed) return { stale: true };
					if (entry.resume_token && proof.resume_token !== entry.resume_token) return { stale: true };
					const deferred = proof.resume === "deferred" && entry.resume_reclaimed;
					if (proof.resume !== "done" && !((proof.resume === "failed" || deferred) && typeof proof.why === "string" && proof.why))
						return { stale: true };
					const starter = entry.resume_starter;
					if (deferred && starter && processStart(starter.pid) === starter.started)
						return { stale: true, record: { waiting: true } };
					entry.resume = proof.resume;
					if (proof.resume !== "done") entry.resume_why = proof.why;
				}
			}
			active.revision += 1;
			write(file, JSON.stringify(active));
			if (op === "claim-resume") {
				const gate = ["/usr/bin/env", `HOME=${home()}`, `SIMUL_MOVES_DIR=${dir}`, `XDG_CONFIG_HOME=${process.env.XDG_CONFIG_HOME ?? ""}`,
					`XDG_STATE_HOME=${process.env.XDG_STATE_HOME ?? ""}`, process.execPath, process.argv[1], "start-resume", id, entry.resume_token!];
				return { revision: active.revision, record: { gate } };
			}
			return { revision: active.revision };
		}
		if (op === "retire") {
			if (retired) { syncFile(dir); return {}; }
			if (active?.id !== id || active.revision !== revision || !active.finishing) return { stale: true };
			fs.renameSync(file, terminal);
			syncFile(dir);
			return {};
		}
		const record = parse(input!, id);
		if (retired || record.revision !== revision || (active && active.id !== id)) return { stale: true };
		if (active?.revision === revision && active.checkpoint_token === record.checkpoint_token) { syncFile(dir); return {}; }
		if (revision !== (active?.revision ?? 0) + 1) return { stale: true };
		write(file, input!);
		return {};
	} finally { fs.closeSync(lock); }
}

try { console.log(JSON.stringify(await main())); }
catch (error) { console.error(error instanceof Error ? error.message : String(error)); process.exitCode = 1; }
