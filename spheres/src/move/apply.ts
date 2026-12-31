import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { dlopen, ptr } from "bun:ffi";
import { canonicalPath } from "../anchors.ts";
import { files, isUnder, linkTarget, normalize } from "../paths.ts";
import { type Identity, type LinkChange, type Plan, type SpheresChange, digest, dirIdentity, endpoints, envPath, equal, home, lstat, markerAt, markerName, ompPaths, plannedSessions, rebase, requireParent, run, sameIdentity, sameParent, syncFile, text, markerRefusal } from "./common.ts";
import { applyRemote, applyWorktree } from "./git.ts";
import { executionOrder } from "./plan.ts";
import { projectedRelays } from "./search.ts";
import { applySpheres, kitStartupViews, protectedStore, rulesOnly, sphereContextMatches } from "./spheres.ts";
import { readForWrite, Refused, withLock } from "../write.ts";
import { duplicateKey } from "../json-text.ts";
import { ProviderPhases, type ProviderCall } from "./provider_journal.ts";
import { adoptionInMove, JournalBusy, save as saveKitState, withJournal, type OpenAdoption } from "../kit/journal";
import { localState, type LocalState } from "../kit/owners/index";
import { evidence, KitRefusal, matches, mode, publishText, readText, type NodeEvidence } from "../kit/engine/disk";
import { sameInode } from "../kit/engine/folder-steps";
import { abortIntent, dropImage, recordIntent, recordLanded, withImageQueue } from "../kit/policy-image";
import { kitMoveReceipts, kitReceiptPaths, moveParents, rebaseKitReceipts, relocatedFolderPath, relocatedPath } from "../kit/relocate";
import { finishKitBridge, finishPolicyEntry, FULL_KIT_COPY, KitBridgeLinkConflict, planKitBridge, planPolicyEntry, stageKitBridge, stagePolicyEntry, subtreeCopyRefusal, type MoveBridge } from "../kit/move-bridge";
import { sessionRecovery, snapshotSessions, type RecoveryPosition, type SessionRecovery, type SessionSnapshot } from "./session_recovery.ts";
import { requireDestination, resumePermission, type Resume } from "./resume.ts";

type Outcome = "pending" | "success" | "refused" | "unknown";
type RepairScope = { op: "retry"; change: string } | { op: "rollback-retry" } | { op: "recover-confirm"; confirmation: string };
type RepairReceipt = RepairScope & { why?: string; recovery?: SessionRecovery };
export interface Result {
	version: 1; id: string | null; exec_id: string; moved: boolean; refused: string | null; done: string[];
	failed: { id: string; why: string }[]; outcome: Outcome; from: string | null; to: string | null; marker: string | null;
	prepare_refusal?: { provider: string; label: string; why: string };
	adoption?: OpenAdoption;
	recovery?: SessionRecovery;
}
export interface Journal extends Result {
	pid: number; started: number; omp_profile: string; steps: string[];
	intent?: { source: Identity; parent: Identity; profile: string; started: number };
	native_dispatch?: "ready" | "started";
	session_snapshot?: SessionSnapshot;
	provider_calls?: ProviderCall[];
	repairs?: Record<string, RepairReceipt>;
	kit_receipts?: Record<string, string>;
	/** A save from outside replaced the planned policy: the step runs on the new text, and receipts keep the old one. */
	kit_policy_outside?: true;
	kit_policy?: { scratch: string; identity: Pick<NodeEvidence, "dev" | "ino" | "birth">; published?: NodeEvidence };
	/** The written policies that a later write replaced: a receipt can already be prepared with one of them. */
	kit_policy_proofs?: NodeEvidence[];
	kit_bridge?: MoveBridge;
}

export const stateDir = () => canonicalPath(envPath(process.env.SIMUL_MOVES_DIR || path.join(path.dirname(files().focus), "moves")));
export function executionId(id: string): string {
	if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$/.test(id)) throw new Error("Invalid move execution id");
	return id;
}
export function journalFile(id: string): string { return path.join(stateDir(), `${executionId(id)}.json`); }
const storedPlanPath = (id: string) => path.join(stateDir(), `${executionId(id)}.plan`);
const launchPath = (id: string) => path.join(stateDir(), `${executionId(id)}.launch`);

// flock uses an open file description. The omp child inherits it as fd 3, so the lock survives a lost executor.
// Never unlink this file: another process can already hold the open file description for its inode.
const kernel = dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", {
	flock: { args: ["i32", "i32"], returns: "i32" },
});
const LOCK_SH = 1, LOCK_EX = 2, LOCK_NB = 4;
function lockPath(dir: string) { return path.join(dir, ".lock"); }

const darwin = process.platform === "darwin" ? dlopen("/usr/lib/libSystem.B.dylib", {
	proc_pidinfo: { args: ["i32", "i32", "u64", "ptr", "i32"], returns: "i32" },
}) : null;

export function processStart(pid: number): string | null {
	if (!Number.isInteger(pid) || pid <= 0 || pid > 0x7fff_ffff) return null;
	if (darwin) {
		// Darwin's proc_bsdinfo has the start seconds and microseconds in its last 16 bytes.
		const buf = new Uint8Array(136);
		if (darwin.symbols.proc_pidinfo(pid, 3, 0n, ptr(buf), buf.length) !== buf.length) return null;
		const info = new DataView(buf.buffer);
		if (info.getUint32(4, true) === 5) return null; // SZOMB
		return `${info.getBigUint64(120, true)}:${info.getBigUint64(128, true)}`;
	}
	try {
		const stat = fs.readFileSync(`/proc/${pid}/stat`, "utf8");
		const fields = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
		if (fields[0] === "Z" || !fields[19]) return null;
		const boot = fs.readFileSync("/proc/sys/kernel/random/boot_id", "utf8").trim();
		return `${boot}:${fields[19]}`;
	} catch { return null; }
}

interface Launch { pid: number; started: string }
function readLaunch(id: string): Launch | null {
	const file = launchPath(id);
	if (!lstat(file)?.isFile()) return null;
	return JSON.parse(fs.readFileSync(file, "utf8"));
}

function launchLive(launch: Launch | null) {
	return launch && processStart(launch.pid) === launch.started;
}

export function enrollMove(id: string) {
	const file = launchPath(id), dir = path.dirname(file);
	hook("before:enroll");
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const started = processStart(process.pid);
	if (!started) throw new Error("Could not identify the move executor");
	// Enrollment does not wait for the execution lock. Only the launch records serialize here.
	const fd = fs.openSync(path.join(dir, ".enroll"), fs.constants.O_CREAT | fs.constants.O_RDWR | fs.constants.O_NOFOLLOW, 0o600);
	try {
		if (kernel.symbols.flock(fd, LOCK_EX) !== 0) throw new Error("Could not lock the move launch records");
		if (launchLive(readLaunch(id))) return false;
		const saved = readJournal(journalFile(id));
		if (saved?.id) requireSupportedMove(loadJournalPlan(saved), saved);
		save(file, { pid: process.pid, started } satisfies Launch);
		hook("after:enroll");
		return true;
	} finally { fs.closeSync(fd); }
}

function moveLock(file: string) {
	const dir = path.dirname(file);
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	return fs.openSync(lockPath(dir), fs.constants.O_CREAT | fs.constants.O_RDWR | fs.constants.O_NOFOLLOW, 0o600);
}

function withMoveLock<T>(file: string, locked: (fd: number) => T, busy: () => T): T {
	const fd = moveLock(file);
	try { return kernel.symbols.flock(fd, LOCK_EX | LOCK_NB) === 0 ? locked(fd) : busy(); }
	finally { fs.closeSync(fd); }
}

async function withMoveLockAsync<T>(file: string, locked: (fd: number) => Promise<T>, busy: () => T): Promise<T> {
	const fd = moveLock(file);
	try { return kernel.symbols.flock(fd, LOCK_EX | LOCK_NB) === 0 ? await locked(fd) : busy(); }
	finally { fs.closeSync(fd); }
}

function readJournal(file: string): Journal | null {
	if (!lstat(file)) return null;
	if (!lstat(file)?.isFile()) throw new Error(`${file} is not a journal file`);
	const j = JSON.parse(fs.readFileSync(file, "utf8"));
	if (j.version !== 1 || j.exec_id !== path.basename(file, ".json") || !["pending", "success", "refused", "unknown"].includes(j.outcome))
		throw new Error(`${file} is not a valid move journal`);
	return j;
}

interface Status { journal: Journal | null; live: boolean; launch: Launch | null; resume: Resume }
type MoveReply = Journal & { resume: Resume };
type BusyReply = { version: 1; exec_id: string; busy: true; resume: Resume };

function reply(file: string, journal: Journal): MoveReply {
	return { ...journal, resume: resumePermission(file, journal, false) };
}
function snapshot(id: string, lockBusy: boolean): Status {
	const file = journalFile(id), journal = readJournal(file), launch = readLaunch(id);
	const live = lockBusy || Boolean(launchLive(launch));
	if (!live && journal?.outcome === "pending" && journal.intent) unknownOutcome(journal);
	const resume = resumePermission(file, journal, live, !journal && Boolean(launch));
	if (!live && journal && journal.outcome !== "pending") {
		const settled = new Set([...journal.done, ...journal.failed.map(row => row.id)]);
		for (const id of journal.steps) {
			if (journal.outcome !== "success" && !id.startsWith("release:")) continue;
			if (!settled.has(id)) journal.failed.push({ id, why: "The move stopped before this repair finished" });
		}
	}
	return { live, journal, launch, resume };
}

/** An enrollment or lock refused this caller, even if the owner exits before the read. */
export function busyMove(id: string): Status { return snapshot(id, true); }

export function statusMove(id: string): Status {
	let fd: number;
	try { fd = fs.openSync(lockPath(path.dirname(journalFile(id))), fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW); }
	catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return snapshot(id, false);
		throw error;
	}
	try { return snapshot(id, kernel.symbols.flock(fd, LOCK_SH | LOCK_NB) !== 0); }
	finally { fs.closeSync(fd); }
}

function save(file: string, value: unknown) {
	const tmp = path.join(path.dirname(file), `.move-${randomUUID()}.tmp`);
	const fd = fs.openSync(tmp, "wx", 0o600);
	try {
		try { fs.writeFileSync(fd, JSON.stringify(value) + "\n"); fs.fsyncSync(fd); }
		finally { fs.closeSync(fd); }
		fs.renameSync(tmp, file);
		syncFile(path.dirname(file));
	} finally { fs.rmSync(tmp, { force: true }); }
}

const sessionMarker = (plan: Plan) => path.join(plannedSessions(plan), markerName);
function markerFor(plan: Plan) {
	return markerAt(plan.from, plan.to, sessionMarker(plan));
}

function unknownOutcome(j: Journal) {
	j.outcome = "unknown";
	j.refused = "omp did not leave a confirmed outcome";
	if (j.from && j.to) j.marker = markerAt(j.from, j.to, j.marker) ?? j.marker;
}

function abortPending(j: Journal) {
	if (j.intent) unknownOutcome(j);
	else {
		j.outcome = "refused";
		j.refused = j.provider_calls?.length || j.kit_bridge ? "The move stopped before omp mv" : "never_launched";
	}
}

export function sealMove(id: string): Status {
	const file = journalFile(id);
	return withMoveLock(file, () => {
		const journal = readJournal(file), launch = readLaunch(id);
		if (launchLive(launch)) return { journal, launch, live: true, resume: resumePermission(file, journal, true) };
		if (journal && journal.outcome !== "pending") return snapshot(id, false);
		if (journal?.id) requireSupportedMove(loadJournalPlan(journal), journal);
		const sealed: Journal = journal ?? { version: 1, exec_id: id, id: null, from: null, to: null, marker: null,
			outcome: "pending", moved: false, refused: null, done: [], failed: [], steps: [],
			pid: launch?.pid ?? 0, started: 0, omp_profile: "" };
		abortPending(sealed);
		save(file, sealed);
		return { journal: sealed, launch, live: false, resume: resumePermission(file, sealed, false) };
	}, () => statusMove(id));
}

function hook(point: string) {
	if (process.env.SIMUL_MOVE_TEST_CRASH === point) process.kill(process.pid, "SIGKILL");
}
function effect(id: string, fn: () => void) {
	hook(`before:${id}`);
	fn();
	hook(`after:${id}`);
}
const why = (e: unknown) => e instanceof Error ? e.message : String(e);

function kitRoute(plan: Plan, change: SpheresChange) {
	// Recover can run with a different HOME. The policy and its Undo records share the plan's ~/ paths.
	const { folderPaths, aliasPaths } = change.kit!, h = plan.omp_env?.HOME ?? home();
	const mapped = (map: Record<string, string>) => (file: string) => Object.hasOwn(map, file) ? map[file] : relocatedPath(file, plan.from, plan.to, h);
	return { from: plan.from, to: plan.to, parents: change.kit!.parents, home: h, policy: change.target.path, drops: change.drops,
		folderPath: folderPaths && mapped(folderPaths), bundlePath: aliasPaths && mapped(aliasPaths),
		legacyPolicy: change.expected.choices === undefined,
		links: plan.changes.filter((row): row is LinkChange => row.kind === "link") };
}

function proveKitMove(plan: Plan, change: SpheresChange, ctx: LocalState, target: string) {
	const kit = change.kit!;
	if (change.target.path !== target || kit.root && !sameInode(kit.root, kit.identity) || !rulesOnly(change) && !matches(evidence(target), kit.policy)
		|| !equal(moveParents(plan.from, plan.to), kit.parents))
		throw new KitRefusal("The Kit folder or spheres file changed since the move plan");
	if (!kit.readOnlyPolicy) readForWrite(target);
	const route = kitRoute(plan, change);
	for (const [before, after] of Object.entries(kit.folderPaths ?? {}))
		if (relocatedFolderPath(before, plan.from, plan.to, route.home) !== after)
			throw new KitRefusal(`The Kit folder rule changed since the move plan: ${before}`);
	for (const row of route.links) if (kit.links.includes(row.id)) {
		requireParent(row.path, row.target.parent);
		if (!lstat(row.path)?.isSymbolicLink() || fs.readlinkSync(row.path) !== row.expected)
			throw new KitRefusal(`The Kit link changed since the move plan: ${row.path}`);
	}
	if (!equal(kitMoveReceipts(ctx, route), kit.receipts)) throw new KitRefusal("The Kit receipts changed since the move plan");
}

function publishKitFence(plan: Plan, change: SpheresChange, file: string, dir: string, policyPath: string, root?: string) {
	const views = kitStartupViews(JSON.parse(readText(policyPath)), change, plan.from, plan.to, plan.omp_env?.HOME ?? home(), root);
	saveKitState(path.join(dir, ".folder-move"), { file, policy: { ...views, configured: files().spheresFile, source: plan.source } });
}

function kitRelayRepair(plan: Plan, bridge: MoveBridge, journal: Journal, journalPath: string) {
	const at = (file: string) => rebase(file, plan.from, plan.to);
	const bridgeIds = new Set(bridge.links.map(({ change }) => change.id));
	const ordinary = new Map<string, LinkChange>(), projected = new Map<string, string>();
	for (const row of plan.changes) if (row.kind === "link") {
		const next = at(row.path);
		projected.set(next, row.desired);
		if (!bridgeIds.has(row.id)) ordinary.set(next, row);
	}
	return (file: string, text: string, destination: string, planned?: readonly string[]) => {
		let progressed = false;
		for (const relay of planned ?? projectedRelays(file, text, destination, projected)) {
			const row = ordinary.get(relay);
			if (!row) continue;
			try {
				if (journal.done.includes(row.id)) {
					if (!relayHasFinalText(row, relay)) throw new Error(`${relay} changed after its repair`);
					continue;
				}
				effect(row.id, () => applyLink(row, at));
			} catch (error) { throw new KitBridgeLinkConflict(row.id, relay, error); }
			journal.done.push(row.id);
			journal.failed = journal.failed.filter(failure => failure.id !== row.id);
			save(journalPath, journal);
			hook("after:kit-relay-receipt");
			progressed = true;
		}
		return progressed;
	};
}

function relayHasFinalText(change: LinkChange, destination: string) {
	requireParent(destination, change.target.parent);
	return lstat(destination)?.isSymbolicLink() === true && fs.readlinkSync(destination) === change.desired;
}

function ownsKitFence(fence: string, file: string): boolean {
	return Boolean(lstat(fence)) && JSON.parse(readText(fence)).file === file;
}

function settleKitBridge(plan: Plan, journal: Journal, file: string, moved: boolean) {
	const bridge = journal.kit_bridge;
	if ((!bridge || bridge.done && !bridge.relayBlocked) && moved && !journal.done.includes("spheres")) return true;
	const change = plan.changes.find((row): row is SpheresChange => row.kind === "spheres_file" && Boolean(row.kit));
	if (!change) return true;
	const ctx = localState(plan.omp_profile, undefined, plan.omp_env?.HOME), fence = path.join(ctx.dir, ".folder-move");
	// A release from a completed move does not need another move's Kit lease.
	if ((!bridge || bridge.done && !bridge.relayBlocked) && !ownsKitFence(fence, file)) return true;
	return withJournal(ctx, () => {
		const owned = ownsKitFence(fence, file);
		if (bridge && !bridge.done) {
			if (moved) confirmMoved(plan);
			try {
				finishKitBridge(bridge, moved, {
					save: () => save(file, journal), hook,
					settleRelays: moved && bridge.links.length ? kitRelayRepair(plan, bridge, journal, file) : undefined,
					publishRoot(root) {
						if (!owned) return;
						const target = moved ? rebase(change.target.path, plan.from, plan.to) : change.target.path;
						publishKitFence(plan, change, file, ctx.dir, target, root);
					},
				});
			} catch (error) {
				if (!(error instanceof KitBridgeLinkConflict)) throw error;
				const failed = journal.failed.filter(row => row.id !== error.id && row.id !== change.id && (moved || row.id !== bridge.relayBlocked));
				failed.push({ id: error.id, why: error.message }, { id: change.id,
					why: `Repair ${error.file} before finishing the Kit move. Simul kept the working temporary links.` });
				if (bridge.relayBlocked !== error.id || !equal(failed, journal.failed)) {
					bridge.relayBlocked = error.id;
					journal.failed = failed;
					save(file, journal);
				}
				return false;
			}
		}
		if (bridge?.relayBlocked) {
			const id = bridge.relayBlocked, relay = plan.changes.find(row => row.id === id);
			delete bridge.relayBlocked;
			// Rollback verified the original text at the old path, not the forward edit.
			journal.failed = journal.failed.filter(row => row.id !== change.id && (moved || row.id !== id));
			if (moved && relay?.kind === "link") {
				let confirmed = false;
				try { confirmed = relayHasFinalText(relay, rebase(relay.path, plan.from, plan.to)); }
				catch { /* Leave the ordinary repair failure for the operator. */ }
				if (confirmed) {
					journal.failed = journal.failed.filter(row => row.id !== id);
					if (!journal.done.includes(id)) journal.done.push(id);
				}
			}
			save(file, journal);
		}
		if (!moved && bridge?.policy) finishPolicyEntry(bridge.policy, false, {
			save: () => save(file, journal), hook, publishRoot() {},
		});
		// A crash can leave the fence after the final spheres receipt.
		if (owned && (!moved || journal.done.includes("spheres"))) {
			fs.unlinkSync(fence);
			syncFile(ctx.dir);
		}
		return true;
	}, file);
}

function runNativeMove(plan: Plan, journal: Journal, file: string, fds: number[], env: NodeJS.ProcessEnv, worker: boolean) {
	const { from, to, source, parent } = plan;
	const refused = protectedStore(localState(plan.omp_profile), from, to);
	if (refused) {
		journal.outcome = "refused";
		journal.refused = refused;
		save(file, journal);
		return;
	}
	// The native executor owns this write. Starting the Kit worker does not dispatch omp.
	journal.native_dispatch = "started";
	save(file, journal);
	const r = run([process.env.SIMUL_OMP_BIN || "omp", "mv", from, to], 180_000, { cwd: path.dirname(file), fds, env });
	hook(worker ? "worker-before-receipt:omp" : "after-side-effect:omp");
	const sourceNow = dirIdentity(from), destNow = dirIdentity(to), incomplete = markerFor(plan);
	const sameParent = canonicalPath(path.dirname(to)) === path.dirname(to) && sameIdentity(parent, dirIdentity(path.dirname(to)));
	const printedDestination = r.stdout === to || r.stdout === `${to}\n`;
	if (r.status === 0 && printedDestination && !lstat(from) && sameIdentity(destNow, source) && sameParent && !incomplete) {
		journal.outcome = "success";
		journal.moved = true;
		journal.done.push("omp");
	} else if (r.status !== null && r.status !== 0 && sameIdentity(sourceNow, source) && canonicalPath(from) === from && !lstat(to) && sameParent && !incomplete) {
		journal.outcome = "refused";
		journal.refused = r.stderr?.trim().slice(0, 2048) || `omp mv exited with status ${r.status}`;
	} else {
		unknownOutcome(journal);
		if (incomplete) journal.marker = incomplete;
	}
	save(file, journal);
}

// Keep the native result and its three leases in one process. Losing the
// sheet executor does not lose omp's exit status or start a second move.
if (import.meta.main) {
	const file = journalFile(process.argv[2]), j = readJournal(file);
	if (!j?.intent || j.outcome !== "pending") throw new Error("No pending native move intent");
	const p = loadJournalPlan(j), kit = p.changes.find((row): row is SpheresChange => row.kind === "spheres_file" && Boolean(row.kit));
	if (!kit) throw new Error("No Kit repair in the move plan");
	const leases = [lockPath(path.dirname(file)), `${kit.target.path}.lock`, path.join(localState(p.omp_profile).dir, ".lock")];
	const fds = leases.map((name, i) => {
		const fd = i + 3, expected = lstat(name), handle = fs.fstatSync(fd, { bigint: true });
		if (!expected || expected.dev !== handle.dev || expected.ino !== handle.ino || kernel.symbols.flock(fd, LOCK_EX | LOCK_NB) !== 0)
			throw new Error(`No native move lease for ${name}`);
		return fd;
	});
	hook("worker-before-launch:omp");
	runNativeMove(p, j, file, fds, process.env, true);
	hook("worker-after-receipt:omp");
}

function launchLockedOmp(plan: Plan, journal: Journal, file: string, lockedSphereFile: string, fds: number[], ctx: LocalState, kit?: SpheresChange) {
	const { from, to, source, parent } = plan;
	if (!source || !parent) throw new Error("The plan has no folder identities");
	const current = endpoints(from, to);
	const marker = markerFor(plan);
	const omp = ompPaths();
	const sessions = plannedSessions(plan);
	let twice: string | undefined;
	// A plan of an older version can hold a conflict and still not refuse the move.
	const conflict = plan.changes.find((row): row is SpheresChange => row.kind === "spheres_file")?.conflict;
	if (marker) {
		// Nothing was asked of omp yet, so the agents can start again at the old path.
		journal.outcome = "refused";
		journal.refused = markerRefusal(marker);
		journal.marker = marker;
	} else if (plan.refuse || conflict || current.refuse || current.from !== from || current.to !== to || !sameIdentity(source, current.source) || !sameIdentity(parent, current.parent)) {
		journal.outcome = "refused";
		journal.refused = plan.refuse ?? conflict ?? current.refuse ?? "The folder identities changed since the plan";
	} else if (omp.dir !== plan.omp_profile || omp.sessions !== sessions || (plan.omp_env && !equal(omp.env, plan.omp_env))
		|| [omp.dir, sessions].some(p => isUnder(p, from) || isUnder(p, to))) {
		journal.outcome = "refused";
		journal.refused = "The omp profile changed or lies inside the move";
	} else if (!(process.env.SIMUL_OMP_BIN || Bun.which("omp"))) {
		journal.outcome = "refused";
		journal.refused = "omp is not on PATH";
	} else if (linkTarget(files().spheresFile) !== lockedSphereFile || !sphereContextMatches(plan, lockedSphereFile, ctx)) {
		journal.outcome = "refused";
		journal.refused = "stale_destination";
	} else if (plan.changes.some(row => row.kind === "spheres_file" && !row.kit?.readOnlyPolicy)
		&& (twice = duplicateKey(text(lockedSphereFile) ?? "{}"))) {
		// The repair would refuse to rewrite this file, after the folder moved.
		journal.outcome = "refused";
		journal.refused = `In the spheres file ${twice}`;
	} else {
		hook("before:omp");
		if (kit) {
			proveKitMove(plan, kit, ctx, lockedSphereFile);
			const root = kit.kit!.root;
			const policy = root ? planPolicyEntry(kit.file, lockedSphereFile, from, to) : undefined;
			const bridge = root ? planKitBridge(ctx.dir, root, from, to, kitRoute(plan, kit).links, `${lockedSphereFile}.lock`, policy) : undefined;
			if (bridge?.copyRoot) throw new KitRefusal(FULL_KIT_COPY);
			if (bridge) {
				journal.kit_bridge = bridge;
				save(file, journal);
			}
			publishKitFence(plan, kit, file, ctx.dir, lockedSphereFile);
			hook("fence:kit");
			if (bridge) {
				const ops = {
					save: () => save(file, journal), hook,
					publishRoot: (root?: string) => publishKitFence(plan, kit, file, ctx.dir, lockedSphereFile, root),
				};
				if (policy) {
					stagePolicyEntry(policy, ops);
					ops.publishRoot();
					hook("staged:kit-policy-entry");
				}
				stageKitBridge(bridge, ops);
			}
		}
		journal.session_snapshot = snapshotSessions(plan);
		journal.intent = { source, parent, profile: plan.omp_profile, started: Date.now() };
		journal.native_dispatch = "ready";
		save(file, journal);
		hook("before-launch:omp");
		// Pin relative paths before changing cwd. Named profiles must keep their
		// names: omp uses the name to select its XDG session store.
		const env: NodeJS.ProcessEnv = { ...process.env, ...omp.env };
		if (!env.OMP_PROFILE) delete env.OMP_PROFILE;
		delete env.PI_PROFILE;
		if (!kit) { runNativeMove(plan, journal, file, fds, env, false); return; }
		env.SIMUL_MOVES_DIR = path.dirname(file);
		run([process.execPath, "--no-env-file", import.meta.path, journal.exec_id], 190_000, { env, cwd: path.dirname(file), fds });
		hook("after-side-effect:omp");
		const receipt = readJournal(file);
		if (receipt?.id !== plan.id) throw new Error("The native move journal changed");
		Object.assign(journal, receipt);
		if (journal.outcome !== "pending") return;
		unknownOutcome(journal);
	}
	save(file, journal);
}

function launchOmp(plan: Plan, journal: Journal, file: string, lock: number) {
	try {
		const target = linkTarget(files().spheresFile);
		const kit = plan.changes.find((c): c is SpheresChange => c.kind === "spheres_file" && Boolean(c.kit));
		const ctx = localState(plan.omp_profile), protectedPath = protectedStore(ctx, plan.from, plan.to);
		if (protectedPath) {
			journal.outcome = "refused";
			journal.refused = protectedPath;
			save(file, journal);
			return;
		}
		const lockDir = `${target}.lock`;
		if (isUnder(ctx.dir, plan.from) || isUnder(ctx.dir, plan.to)) {
			journal.outcome = "refused";
			journal.refused = "The Kit journal must stay outside the move";
			save(file, journal);
			return;
		}
		withJournal(ctx, kitLease => {
			const adoption = adoptionInMove(ctx, plan.from, plan.to);
			if (adoption) {
				journal.outcome = "refused";
				journal.refused = "kit_adoption";
				journal.adoption = adoption;
				save(file, journal);
				return;
			}
			withLock(lockDir, () => {
				const refused = protectedStore(localState(plan.omp_profile), plan.from, plan.to);
				if (refused) { journal.outcome = "refused"; journal.refused = refused; save(file, journal); return; }
				const lease = fs.openSync(lockDir, fs.constants.O_RDONLY | fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW);
				try {
					if (kernel.symbols.flock(lease, LOCK_EX | LOCK_NB) !== 0) throw new Error("Could not lease the spheres file lock");
					launchLockedOmp(plan, journal, file, target, [lock, lease, kitLease], ctx, kit);
				} finally { fs.closeSync(lease); }
			}, isUnder(lockDir, plan.from) ? { movedTo: rebase(lockDir, plan.from, plan.to) } : {});
		}, file);
	} catch (error) {
		if (!(error instanceof KitRefusal || error instanceof Refused) || journal.intent) throw error;
		journal.outcome = "refused";
		journal.refused = error.message;
		save(file, journal);
	}
	hook("after:omp");
}

function applyLink(change: LinkChange, at: (p: string) => string) {
	const file = at(change.target.path), parent = change.target.parent;
	requireParent(file, parent);
	if (!lstat(file)?.isSymbolicLink()) throw new Error(`${file} is not the planned symbolic link`);
	const value = fs.readlinkSync(file);
	if (value === change.desired) return;
	if (value !== change.expected) throw new Error(`${file} changed since the plan`);
	const temp = path.join(path.dirname(file), `.simul-link-${randomUUID()}`);
	fs.symlinkSync(change.desired, temp);
	try {
		requireParent(file, parent);
		if (!lstat(file)?.isSymbolicLink() || fs.readlinkSync(file) !== change.expected) throw new Error(`${file} changed during repair`);
		fs.renameSync(temp, file);
		syncFile(path.dirname(file));
	} finally { fs.rmSync(temp, { force: true }); }
}

export function validatedPlan(value: unknown): Plan {
	const p = value as Plan;
	if (!p || p.version !== 1 || typeof p.id !== "string" || !path.isAbsolute(p.from) || !path.isAbsolute(p.to) ||
		!Array.isArray(p.change_projects) || p.changes_complete !== (p.refuse !== "changes_incomplete") || p.id !== digest(p))
		throw new Error("The move plan has a different consent digest");
	return p;
}

function loadJournalPlan(journal: Journal) {
	const id = journal.exec_id;
	const plan = validatedPlan(JSON.parse(fs.readFileSync(storedPlanPath(id), "utf8")));
	if (journal.id !== plan.id) throw new Error("The stored plan does not match the move journal");
	return plan;
}

/** Classify the recorded move, not a Kit the user set up after the native receipt. */
function requireSupportedMove(plan: Plan, journal: Journal) {
	if (plan.refuse && !journal.intent && !journal.kit_bridge && !journal.provider_calls?.length) return;
	const moves = (file?: string) => {
		if (!file) return false;
		const local = normalize(file, plan.omp_env?.HOME ?? home()) ?? envPath(file);
		return isUnder(local, plan.from) || isUnder(local, plan.to);
	};
	const change = plan.changes.find((c): c is SpheresChange => c.kind === "spheres_file");
	const bridge = journal.kit_bridge;
	const reason = bridge?.policy || moves(change?.file) || moves(change?.target.path)
		? "The spheres file lock must stay outside the move"
		: bridge?.copyRoot || moves(bridge?.from) || moves(bridge?.to) || moves(change?.kit?.root)
			|| moves(change?.expected.kit_folder) || moves(change?.desired.kit_folder)
			? "The Kit folder must stay outside the move" : null;
	if (reason) throw new Error(`${reason}. Keep the journal and staged files for recovery with a version that supports this move.`);
}

export function storedMovePlan(id: string, allowRelease = false): Plan {
	const journal = readJournal(journalFile(id));
	if (!journal || (journal.outcome !== "success" && !(allowRelease && journal.steps.some(step => step.startsWith("release:")))))
		throw new Error("This execution has no confirmed omp move");
	return loadJournalPlan(journal);
}

function confirmMoved(plan: Plan) {
	requireDestination(plan.to, plan);
	if (lstat(plan.from) || markerFor(plan))
		throw new Refused("target-changed", "The destination no longer proves this move");
}

function recoveryPosition(plan: Plan, journal: Journal): RecoveryPosition {
	const { from, to, source, parent } = plan;
	if (!journal.intent || !equal(journal.intent.source, source) || !equal(journal.intent.parent, parent)
		|| journal.intent.profile !== plan.omp_profile) return { blocked: "No verified omp move intent" };
	if (markerFor(plan)) return { blocked: "omp still has an incomplete move marker" };
	if (!sameParent(to, parent)) return { blocked: "The new parent folder changed" };
	if (!lstat(from) && canonicalPath(to) === to && sameIdentity(dirIdentity(to), source)) return "moved";
	if (!lstat(to) && canonicalPath(from) === from && sameIdentity(dirIdentity(from), source)) return "stayed";
	return { blocked: "Could not verify the original folder at the new path" };
}

/** A move over the same folders that still has work. A second move would strand that work: its repairs prove the first
 * destination. A journal that `recover` cannot act on holds nothing, so the refusal always names a command that works. */
export function unfinishedMove(from: string, to: string, except?: string): `Finish move ${string}` | null {
	const dir = stateDir();
	let names: string[];
	try { names = fs.readdirSync(dir); }
	catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return null;
		throw error;
	}
	for (const name of names) {
		const id = name.slice(0, -".json".length);
		if (!name.endsWith(".json") || name.startsWith(".") || id === except) continue;
		try {
			const move = readJournal(path.join(dir, name));
			if (!move?.from || !move.to || move.outcome === "refused"
				|| ![move.from, move.to].some(a => [from, to].some(b => isUnder(a, b) || isUnder(b, a)))) continue;
			const plan = loadJournalPlan(move);
			requireSupportedMove(plan, move);
			let open: boolean;
			// A failed step is a recorded answer; Retry stays on offer, but it holds nothing.
			if (move.outcome === "success") open = move.steps.some(step =>
				!step.startsWith("release:") && !move.done.includes(step) && !move.failed.some(row => row.id === step));
			else {
				const position = recoveryPosition(plan, move);
				open = position === "moved" || position === "stayed";
			}
			if (open) return `Finish move ${id} first: run \`simul move recover --exec-id ${id}\``;
		} catch { /* No journal with a plan that this release can read: recover has nothing to do with it. */ }
	}
	return null;
}

function repairKitMove(plan: Plan, change: SpheresChange, file: string, j: Journal, at: (p: string) => string) {
	const kit = change.kit!, route = kitRoute(plan, change), ctx = localState(plan.omp_profile, undefined, route.home);
	if (kit.receipts.length && !equal(kitReceiptPaths(ctx, kit.receipts), kit.files))
		throw new Error("The Kit journal location changed since the move plan");
	// A worktree still names the old checkout until its repair; the fence keeps the moved denies at both paths.
	if (change.expected.projects || kit.rules) for (const row of plan.changes)
		if (row.kind === "worktree" && !j.done.includes(row.id)) throw new Error(`Repair the worktree first: ${row.path}`);
	withJournal(ctx, () => {
		if (kit.root && !sameInode(at(kit.root), kit.identity)) throw new Error("The destination no longer proves the Kit folder");
		if (!sameInode(kit.parents.after.path, kit.parents.after)) throw new Error("The move destination parent changed");
		for (const row of route.links) if (kit.links.includes(row.id)) {
			if (!j.done.includes(row.id) || !lstat(at(row.path))?.isSymbolicLink() || fs.readlinkSync(at(row.path)) !== row.desired)
				throw new Error(`Repair the Kit link first: ${at(row.path)}`);
		}
		applySpheres(change, plan.from, plan.to, at, {
			move: file,
			policyEntry: j.kit_bridge?.policy,
			arrived(target) {
				if (j.kit_policy_outside) return true;
				const now = evidence(target);
				if (matches(now, kit.policy) || j.kit_policy?.published && matches(now, j.kit_policy.published)) return false;
				j.kit_policy_outside = true;
				save(file, j);
				return true;
			},
			publish(target, raw, base) {
				const old = j.kit_policy, replaced = old?.published;
				// Saved together with the new scratch file, before that replaces `old` in the journal.
				if (replaced && !j.kit_policy_proofs?.some(proof => equal(proof, replaced))) (j.kit_policy_proofs ??= []).push(replaced);
				if (old && lstat(old.scratch)) {
					if (!sameInode(old.scratch, old.identity)) throw new Error(`The policy scratch file changed: ${old.scratch}`);
					fs.unlinkSync(old.scratch);
				}
				hook("before:kit-policy");
				const scratch = path.join(path.dirname(target), `.move-policy-${randomUUID()}.tmp`);
				const text = JSON.stringify(raw, null, 2) + "\n";
				// The spheres file history records this write like any other, so the sweep does not take it for an outside edit.
				const published = withImageQueue(target, () => {
					let image: ReturnType<typeof recordIntent> = undefined;
					let ok: boolean;
					try { ok = publishText(target, scratch, text, base, mode(lstat(target)!), temp => {
						image = recordIntent(target, text, "folder move", temp);
						j.kit_policy!.published = evidence(temp)!;
						save(file, j);
						hook("prepared:kit-policy");
					}, fd => {
						const info = fs.fstatSync(fd, { bigint: true });
						j.kit_policy = { scratch, identity: { dev: String(info.dev), ino: String(info.ino), birth: String(info.birthtimeNs) } };
						save(file, j);
						hook("allocated:kit-policy");
					}); } catch (error) { abortIntent(image); throw error; }
					// False proves that there was no rename. The temp file is gone, so drop the record itself.
					if (ok) recordLanded(image);
					else if (image) dropImage(image.file);
					return ok;
				});
				if (!published) {
					j.kit_policy_outside = true;
					save(file, j);
					return false;
				}
				hook("published:kit-policy");
				return true;
			},
			finish(target) {
				const current = evidence(target);
				// After an outside save only the operands decide, and they did.
				if (!current || !j.kit_policy_outside && !matches(current, j.kit_policy?.published ?? kit.policy)) throw new Error(`The spheres file changed: ${target}`);
				const receipts = j.kit_receipts ??= {};
				// After an outside save the receipts keep the policy that they know, so Undo sees that change. A run that
				// stopped here prepared with the written policy or the planned one, so both stay proofs.
				const published = j.kit_policy?.published, written = published ?? kit.policy;
				rebaseKitReceipts(ctx, route, kit, j.kit_policy_outside ? kit.policy : written,
					[kit.policy, ...j.kit_policy_proofs ?? [], ...published ? [published] : [], current], receipts, (key, hash) => {
					receipts[key] = hash;
					save(file, j);
					hook("prepared:kit-receipt");
				}, () => hook("written:kit-receipt"));
				const entry = j.kit_bridge?.policy;
				if (entry) finishPolicyEntry(entry, true, { save: () => save(file, j), hook, publishRoot() {} });
			},
		}, route.home);
		hook("after:spheres");
		j.done.push(change.id);
		save(file, j);
		hook("after:kit-policy-receipt");
		const fence = path.join(ctx.dir, ".folder-move");
		if (ownsKitFence(fence, file)) { fs.unlinkSync(fence); syncFile(ctx.dir); }
	}, file);
}

function lockBusy(error: unknown) {
	return error instanceof JournalBusy || error instanceof Refused && error.code === "lock-busy";
}

function repair(plan: Plan, file: string, j: Journal, only: ReadonlySet<string>, blockedBridge?: MoveBridge, request?: string) {
	const { from, to } = plan, done = new Set(j.done);
	const failed = new Set(j.failed.map(row => row.id));
	const at = (p: string) => rebase(p, from, to);
	const protectedLinks = blockedBridge && new Set(blockedBridge.links.map(({ change }) => change.id));
	for (const change of [...plan.changes].sort(executionOrder)) {
		if (change.kind === "omp_mv" || change.kind === "provider" || done.has(change.id) || (only.size ? !only.has(change.id) : failed.has(change.id))) continue;
		if (blockedBridge && (change.id === blockedBridge.relayBlocked || protectedLinks?.has(change.id)
			|| (change.kind === "spheres_file" && change.kit))) continue;
		j.failed = j.failed.filter(row => row.id !== change.id);
		try {
			if (change.kind === "spheres_file" && change.kit) {
				hook("before:spheres");
				confirmMoved(plan);
				repairKitMove(plan, change, file, j, at);
				continue;
			}
			effect(change.id, () => {
				confirmMoved(plan);
				if (change.kind === "worktree") applyWorktree(change, at, effect);
				else if (change.kind === "link") applyLink(change, at);
				else if (change.kind === "remote") applyRemote(change, at, j.exec_id, effect);
				else applySpheres(change, from, to, at, undefined, plan.omp_env?.HOME);
			});
			j.done.push(change.id);
		} catch (e) {
			// A failed receipt sync or fence removal needs recovery, not a second, contradictory step result.
			if (j.done.includes(change.id) || request && lockBusy(e)) throw e;
			j.failed.push({ id: change.id, why: why(e) });
		}
		save(file, j);
	}
	return j;
}

async function settle(plan: Plan, file: string, journal: Journal, lease: number, selected: ReadonlySet<string>, request?: string) {
	const phases = new ProviderPhases(plan, journal, lease, file, () => save(file, journal), hook, request);
	phases.assertRetry(selected);
	phases.reconcileTimeouts();
	const blockedBridge = (journal.outcome === "success" || journal.outcome === "refused")
		&& !settleKitBridge(plan, journal, file, journal.outcome === "success") ? journal.kit_bridge : undefined;
	if (journal.outcome === "success") {
		repair(plan, file, journal, selected, blockedBridge, request);
		await phases.apply(selected, () => confirmMoved(plan));
	}
	if (journal.outcome !== "unknown" || selected.size) await phases.release(selected);
	return reply(file, journal);
}

// A request token names one selected action, not a worker or its reply.
// Read and publish its receipt under the same move lock as the repair.
function priorRepair(j: Journal, token: string | undefined, scope: RepairScope): boolean {
	if (!token || !j.repairs || !Object.hasOwn(j.repairs, token)) return false;
	const { why: _why, recovery: _recovery, ...prior } = j.repairs[token];
	if (!equal(scope, prior)) throw new Error("The request belongs to a different repair");
	return true;
}
function recordRepair(file: string, j: Journal, token: string | undefined, scope: RepairScope, result: MoveReply, why?: string) {
	if (!token) return result;
	if (!why) {
		if (scope.op === "retry" && !j.done.includes(scope.change)) why = j.failed.find(row => row.id === scope.change)?.why ?? "The journal does not confirm the repair.";
		else if (scope.op === "recover-confirm" && j.outcome === "unknown") why = j.recovery?.reason ?? "The session folders still need review.";
		else if (scope.op === "rollback-retry" && j.kit_bridge && !j.kit_bridge.done)
			why = j.failed.find(row => row.id === j.kit_bridge!.relayBlocked)?.why ?? "The Kit links still need a check";
	}
	(j.repairs ??= {})[token] = { ...scope, why, recovery: scope.op === "recover-confirm" ? j.recovery : undefined };
	save(file, j);
	return { ...result, repairs: j.repairs };
}

async function settleRequest(plan: Plan, file: string, j: Journal, lease: number, selected: ReadonlySet<string>, token: string | undefined, scope: RepairScope) {
	let result: MoveReply;
	try {
		result = await settle(plan, file, j, lease, selected, token);
	} catch (error) {
		// A validation refusal belongs to this tap. A busy writer or a missing reply does not.
		if (!token || lockBusy(error) || !(error instanceof KitRefusal || error instanceof Refused)) throw error;
		return recordRepair(file, j, token, scope, reply(file, j), error.message);
	}
	return recordRepair(file, j, token, scope, result);
}

export function recoverMove(id: string, confirmation?: string, token?: string) {
	const file = journalFile(id);
	const busy = (): BusyReply => ({ version: 1, exec_id: id, busy: true, resume: busyMove(id).resume });
	return withMoveLockAsync<MoveReply | BusyReply>(file, async lease => {
		if (launchLive(readLaunch(id))) return busy();
		const j = readJournal(file);
		if (!j?.id) throw new Error("Recovery requires a move journal with a plan");
		if (j.outcome !== "success" && !j.intent && !j.kit_bridge && !j.steps.some(step => step.startsWith("release:"))) {
			// The worker can die after publishing its fence but before it records its native intent.
			const resume = resumePermission(file, j, false);
			if (resume.state !== "blocked" || !resume.reasons.some(reason => reason.action === "recover"))
				throw new Error("Recovery requires a move intent, receipt, provider hold, or Kit fence");
		}
		const plan = loadJournalPlan(j);
		requireSupportedMove(plan, j);
		const scope: RepairScope = confirmation ? { op: "recover-confirm", confirmation } : { op: "rollback-retry" };
		if (priorRepair(j, token, scope)) return reply(file, j);
		if (j.outcome === "pending") { abortPending(j); save(file, j); }
		if (j.outcome === "unknown") {
			const position = recoveryPosition(plan, j);
			if (!(position === "stayed" && j.native_dispatch === "ready" && confirmation === undefined)) {
				const { recovery, automatic } = sessionRecovery(plan, id, j.session_snapshot, position);
				const unresolved = () => {
					if (!equal(j.recovery, recovery)) { j.recovery = recovery; save(file, j); }
					return recordRepair(file, j, token, scope, reply(file, j));
				};
				if (typeof position === "object" || (confirmation === undefined ? !automatic : confirmation !== recovery.confirmation))
					return unresolved();
				const current = recoveryPosition(plan, j);
				if (current !== position) {
					delete recovery.choice;
					delete recovery.confirmation;
					recovery.reason = typeof current === "object" ? current.blocked : "The folder changed during recovery";
					return unresolved();
				}
			}
			if (position === "stayed") {
				j.outcome = "refused";
				j.refused = "The move stopped before the folder moved";
			} else {
				j.outcome = "success";
				j.moved = true;
				j.refused = null;
				j.done.push("omp");
			}
			delete j.recovery;
			save(file, j);
		}
		return settleRequest(plan, file, j, lease, new Set(), token, scope);
	}, busy);
}

export function applyMove(plan: Plan, id: string, only: string[], givenJournal?: string, token?: string): Promise<Result & { resume: Resume }> {
	const file = journalFile(id), dir = path.dirname(file);
	if (givenJournal && envPath(givenJournal) !== file && canonicalPath(envPath(givenJournal)) !== file)
		throw new Error(`The move journal must be ${file}`);
	if (isUnder(dir, plan.from) || isUnder(dir, plan.to)) throw new Error("The move journal must be outside both folders");
	const { from, to } = plan, fresh: Journal = { version: 1, id: plan.id, exec_id: id, from, to,
		marker: sessionMarker(plan), pid: process.pid, started: Math.floor(performance.timeOrigin), omp_profile: plan.omp_profile,
		moved: false, refused: null, outcome: "pending", done: [], failed: [], steps: plan.changes.filter(c => c.kind !== "omp_mv").map(c => c.id) };
	const selected = new Set(only);
	if (token && only.length !== 1) throw new Error("A repair request needs one selected change");
	for (const change of selected) {
		if (change.startsWith("release:") && plan.providers?.some(provider => provider.holds && `release:${provider.id}` === change)) continue;
		if (change === "omp" || !plan.changes.some(c => c.id === change)) throw new Error(`Cannot retry move change ${change}`);
	}
	return withMoveLockAsync(file, async lock => {
		const saved = readJournal(file);
		if (saved?.refused === "never_launched") return reply(file, saved);
		if (saved && (saved.id !== plan.id || saved.from !== from || saved.to !== to || saved.omp_profile !== plan.omp_profile))
			throw new Error("The execution id belongs to a different move plan");
		if (saved) requireSupportedMove(plan, saved);
		const j = saved ?? fresh;
		const scope: RepairScope = { op: "retry", change: only[0] };
		if (priorRepair(j, token, scope)) return reply(file, j);
		if (token && j.provider_calls?.some(call => call.request === token && call.result &&
			(call.phase === "release" ? only[0] === `release:${call.provider}` :
				call.phase === "apply" && call.files?.some(file => only[0] === `provider:${call.provider}:${file}`))))
			return recordRepair(file, j, token, scope, reply(file, j));
		if (j.outcome === "pending" && (j.intent || j.kit_bridge || j.provider_calls?.length)) {
			abortPending(j);
			save(file, j);
		}
		for (const change of selected) {
			if (change.startsWith("release:") && !j.steps.includes(change)) throw new Error(`Cannot retry move change ${change}`);
		}
		if (only.some(change => !change.startsWith("release:")) && j.outcome !== "success")
			return reply(file, { ...j, refused: j.refused ?? "Retry needs a confirmed omp move" });
		j.pid = fresh.pid;
		j.started = fresh.started;
		if (!saved) save(storedPlanPath(id), plan);
		save(file, j);
		if (j.outcome === "pending") {
			const spheres = plan.changes.find((c): c is SpheresChange => c.kind === "spheres_file");
			const refused = plan.refuse ?? unfinishedMove(from, to, id) ?? protectedStore(localState(plan.omp_profile), from, to)
				?? subtreeCopyRefusal(spheres?.kit?.root, from, plan.changes);
			if (refused) { j.outcome = "refused"; j.refused = refused; j.adoption = plan.adoption; save(file, j); return reply(file, j); }
			await new ProviderPhases(plan, j, lock, file, () => save(file, j), hook).prepare();
			if (j.outcome === "pending") launchOmp(plan, j, file, lock);
		}
		return settleRequest(plan, file, j, lock, selected, token, scope);
	}, () => ({ ...fresh, refused: "moves_locked", resume: busyMove(id).resume }));
}
