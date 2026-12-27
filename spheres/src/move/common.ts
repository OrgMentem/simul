import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import type { OpenAdoption } from "../kit/journal";
import type { KitRelocation } from "../kit/relocate";

export interface Identity { dev: string; ino: string }
export type Refusal = "exists" | "not_dir" | "symlink" | "cross_fs" | "inside" | "same" | "no_parent" | "changes_incomplete" | "provider" | "kit_adoption"
	| `In the spheres file ${string}` | `omp has an incomplete move marker: ${string}` | `Finish move ${string}` | "The spheres file lock must stay outside the move" | "The Kit folder must stay outside the move";
export interface Operand<T, V> { target: T; expected: V; desired: V }
export interface OmpChange extends Operand<string, { source: Identity; parent: Identity } | { destination: Identity }> {
	id: "omp"; kind: "omp_mv";
}
export interface LinkChange extends Operand<{ path: string; parent: Identity }, string> {
	id: string; kind: "link"; path: string; old: string; new: string;
	notice?: string;
}
export interface WorktreeFile { path: string; parent: Identity; slot: "gitfile" | "gitdir" }
export interface WorktreeChange extends Operand<WorktreeFile[], string[]> {
	id: string; kind: "worktree"; path: string; identity: Identity;
}
export interface RemoteChange extends Operand<{ file: string; parent: Identity; key: string }, string[]> {
	id: string; kind: "remote"; repo: string; name: string; dir: "fetch" | "push"; old: string; new: string;
}
export interface SphereOperands { placements: Record<string, unknown>; folders: Record<string, { projects_folder?: unknown; auto_adds?: unknown; bundles?: unknown; logo?: unknown }>;
	/** Discovery choices under the source and destination, including their original spelling. */
	choices?: Record<string, unknown>;
	/** Project entries the move touches, keyed as the file spells them; absent when none. */
	projects?: Record<string, unknown>;
	/** Each adopted bundle's source, before and after, keyed by bundle name. */
	adopted?: Record<string, { source?: unknown; attachment_base?: unknown }>; kit_folder?: string }
export interface SpheresChange extends Operand<{ path: string; parent: Identity }, SphereOperands> {
	id: "spheres"; kind: "spheres_file"; file: string; conflict?: string;
	/** Choices outside the move before a dangling link can start resolving. */
	otherChoices?: Record<string, unknown>;
	/** The placements that the move removes. Only a journal of an older version names one. */
	drops: { path: string; sphere: string }[];
	bundlePaths?: { sphere: string; field: "bundles" | "add" | "remove" | "order" | "bundle_sources"; expected: unknown[]; desired: unknown[]; sphereId?: string; parentId?: string }[];
	kit?: KitRelocation;
}
export interface ProviderEdit { key: string; from: string; to: string }
export interface ProviderChange {
	id: string; kind: "provider"; provider: string; label: string; file: string; what?: string; edits: ProviderEdit[];
}
export interface MoveProvider {
	id: string; label: string; path: string; sha256: string; holds: boolean; refuse: string | null;
}
export type Change = OmpChange | LinkChange | WorktreeChange | RemoteChange | SpheresChange | ProviderChange;
export type ManualKind = "venv" | "direnv" | "mise" | "uv_tool" | "pipx" | "pip" | "docker" | "cmake" | "poetry" | "pipenv" | "remote_config" | "git_pointer"
	| "provider" | "provider_unavailable" | "provider_collision" | "chezmoi";
export const layerManual = (row: Manual) => row.kind === "provider" || row.kind === "provider_unavailable" || row.kind === "provider_collision" || row.kind === "chezmoi";
export interface Manual {
	id: string; kind: ManualKind; file: string; todo: string; why: string;
	provider?: string; label?: string;
	evidence?: { path: string; stamp: string };
	compose?: { project?: string; files: string[]; cwd?: string }[];
}
export interface Hit { file: string; lines: number }
// Files inside the moved folder that name its old path but are no settings or
// manifest file: notes, logs and scripts that keep the path as history. The
// plan counts them and lists only the first INSIDE_FILES.
export interface Inside { count: number; lines: number; files: Hit[] }
export const INSIDE_FILES = 50;
export function insideSummary(hits: readonly Hit[]): Inside | undefined {
	if (!hits.length) return undefined;
	return { count: hits.length, lines: hits.reduce((sum, hit) => sum + hit.lines, 0), files: hits.slice(0, INSIDE_FILES) };
}
export interface Search {
	complete: boolean; ms: number; incomplete?: string[]; roots: string[];
	unreadable?: string[]; timed_out?: string[]; skipped?: string[];
	chezmoi_incomplete?: string[];
	coverage: { root: string; complete: boolean }[];
}
export interface SyncRow {
	service: string; root: string; end: "into" | "out"; devices?: number; size?: number;
	generated?: number; generated_names?: string[];
	identity: string;
}
export interface SphereContext { sphere: string | null; projects_folder: string | null }
export interface Plan extends SphereContext {
	version: 1; id: string; from: string; to: string; refuse: Refusal | null; omp_profile: string;
	omp_sessions?: string; omp_env?: OmpEnv;
	refuse_at?: string;
	adoption?: OpenAdoption;
	source: Identity | null; parent: Identity | null; projects: string[]; needles: string[];
	change_projects: string[]; changes_complete: boolean;
	providers?: MoveProvider[];
	sync: SyncRow[]; changes: Change[]; manual: Manual[]; found: Hit[]; inside?: Inside; searched: Search;
}

export const managedDirectoryNames: Readonly<Record<string, true>> = {
	node_modules: true, "site-packages": true, __pycache__: true, ".uv-cache": true, ".cache": true,
	".pytest_cache": true, ".mypy_cache": true, ".ruff_cache": true, ".hypothesis": true, ".tox": true, ".nox": true, ".gradle": true,
};
export const pythonVenvLabel = "Python virtual environments";

export const home = () => os.homedir();
export const markerName = ".project-move-incomplete.json";
// omp refuses every move while the marker is there, and nothing removes it for the user.
export const markerRefusal = (marker: string) =>
	`omp has an incomplete move marker: ${marker}. Look at that interrupted omp move first, then delete this file` as const;
/** The marker that an interrupted `omp mv` leaves, of this move or an earlier one. */
export function markerAt(from: string, to: string, session: string | null) {
	return [session, path.join(to, markerName), path.join(from, markerName)].find(p => p !== null && lstat(p)) ?? null;
}
export const cmp = (a: string, b: string) => a < b ? -1 : a > b ? 1 : 0;
export const ordered = (xs: Iterable<string>) => [...new Set(xs)].sort(cmp);
export const envPath = (p: string) => path.resolve(p === "~" || p.startsWith("~/") ? home() + p.slice(1) : p);
export const rebase = (p: string, from: string, to: string) => from !== to && isUnder(p, from) ? path.join(to, path.relative(from, p)) : p;
export function lstat(p: string): fs.BigIntStats | undefined {
	try { return fs.lstatSync(p, { bigint: true }); }
	catch (error) { if (["ENOENT", "ENOTDIR"].includes((error as NodeJS.ErrnoException).code ?? "")) return; throw error; }
}
export function identity(st: fs.BigIntStats | undefined): Identity | null {
	return st ? { dev: String(st.dev), ino: String(st.ino) } : null;
}
export const sameIdentity = (a: Identity | null, b: Identity | null) => a !== null && b !== null && a.dev === b.dev && a.ino === b.ino;
export function dirIdentity(p: string): Identity | null {
	const stat = lstat(p);
	return stat?.isDirectory() ? identity(stat) : null;
}
export function text(p: string): string | null {
	try {
		const fd = fs.openSync(p, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		try {
			const st = fs.fstatSync(fd);
			return st.isFile() && st.size <= 2_000_000 ? fs.readFileSync(fd, "utf8") : null;
		} finally { fs.closeSync(fd); }
	} catch { return null; }
}
export function canonicalJSON(v: unknown): string {
	if (Array.isArray(v)) return `[${v.map(canonicalJSON).join(",")}]`;
	if (v && typeof v === "object" && !JSON.isRawJSON(v)) {
		const r = v as Record<string, unknown>;
		return `{${Object.keys(r).filter(k => r[k] !== undefined).sort(cmp).map(k => `${JSON.stringify(k)}:${canonicalJSON(r[k])}`).join(",")}}`;
	}
	return JSON.stringify(v) ?? "null";
}
export const equal = (a: unknown, b: unknown) => canonicalJSON(a) === canonicalJSON(b);
export function digest(plan: Plan): string {
	const { version, from, to, source, parent, refuse, refuse_at, sphere, projects_folder, omp_profile, omp_sessions, omp_env,
		change_projects, changes, sync } = plan;
	const byId = <T extends { id: string }>(a: T, b: T) => cmp(a.id, b.id);
	const obligations = plan.manual.filter(layerManual).sort(byId);
	return createHash("sha256").update(canonicalJSON({
		version, from, to, source, parent, refuse, refuse_at, sphere, projects_folder, omp_profile, omp_sessions, omp_env,
		adoption: plan.adoption,
		change_projects: ordered(change_projects), changes: [...changes].sort(byId),
		...(plan.providers?.length ? { providers: [...plan.providers].sort(byId) } : {}),
		...(obligations.length ? { obligations } : {}),
		sync: [...sync].sort((a, b) => cmp(`${a.identity}:${a.end}`, `${b.identity}:${b.end}`)),
	})).digest("hex");
}

export function endpoints(from: string, to: string) {
	const src = lstat(from), dst = lstat(to);
	const a = canonicalPath(from), b = canonicalPath(to);
	const source = src?.isDirectory() ? identity(src) : null;
	const destParent = path.dirname(b), parent = dirIdentity(destParent);
	let refuse: Refusal | null = null;
	if (src?.isSymbolicLink() || dst?.isSymbolicLink()) refuse = "symlink";
	else if (!source) refuse = "not_dir";
	else if (a === b || sameIdentity(source, identity(dst))) refuse = "same";
	else if (isUnder(b, a)) refuse = "inside";
	else if (dst) refuse = "exists";
	else if (!parent) refuse = "no_parent";
	else if (source.dev !== parent.dev) refuse = "cross_fs";
	return { from: a, to: b, source, parent, refuse };
}

// omp's normalizeProfileName (pi-utils/dirs.ts). Empty selects the default.
function profileName(raw: string): string | null {
	const name = raw.trim();
	if (name === "default" || !name) return "";
	return /^[a-z0-9][a-z0-9._-]{0,63}$/.test(name) && !name.endsWith(".")
		&& !/^(?:con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)/.test(name) ? name : null;
}

type OmpEnv = { HOME: string; PI_CONFIG_DIR: string; OMP_PROFILE: string; PI_CODING_AGENT_DIR: string; XDG_DATA_HOME: string };

function ompEnv(): { env: OmpEnv; defaultDir: string } {
	const { OMP_PROFILE, PI_PROFILE, PI_CONFIG_DIR, PI_CODING_AGENT_DIR, XDG_DATA_HOME } = process.env;
	const raw = OMP_PROFILE ?? PI_PROFILE ?? "";
	const profile = profileName(raw);
	if (profile === null) throw new Error(`Invalid OMP profile "${raw}"`);
	const HOME = home(), config = PI_CONFIG_DIR || ".omp", root = path.join(HOME, config);
	const defaultDir = profile ? path.join(root, "profiles", profile, "agent") : path.join(root, "agent");
	// An explicit default must not inherit a parent's named agent folder.
	const inherited = !profile && PI_PROFILE && profileName(PI_PROFILE);
	const override = !profile && PI_CODING_AGENT_DIR &&
		(!inherited || PI_CODING_AGENT_DIR !== path.join(root, "profiles", inherited, "agent")) ? PI_CODING_AGENT_DIR : "";
	return { defaultDir, env: { HOME, PI_CONFIG_DIR: config, OMP_PROFILE: profile,
		PI_CODING_AGENT_DIR: override ? path.resolve(override) : defaultDir, XDG_DATA_HOME: XDG_DATA_HOME ? path.resolve(XDG_DATA_HOME) : "" } };
}

/** The named omp profile that sessions started from here use; "" for the default. */
export function ompProfileName(): string {
	return ompEnv().env.OMP_PROFILE;
}

export function ompProfile(): string {
	return canonicalPath(ompEnv().env.PI_CODING_AGENT_DIR);
}

export function ompConfigFile(): string {
	const dir = ompProfile(), primary = path.join(dir, "config.yml"), alternate = path.join(dir, "config.yaml");
	return !fs.existsSync(primary) && fs.existsSync(alternate) ? alternate : primary;
}

export function ompLogLocations() {
	const { env, defaultDir } = ompEnv();
	const dir = env.PI_CODING_AGENT_DIR, configRoot = path.dirname(defaultDir);
	const state = process.env.XDG_STATE_HOME;
	let agentState = dir, rootState = configRoot;
	if (dir === defaultDir && state && (process.platform === "darwin" || process.platform === "linux")) {
		const root = path.join(state, "omp", ...(env.OMP_PROFILE ? ["profiles", env.OMP_PROFILE] : []));
		if (fs.existsSync(root)) agentState = rootState = root;
	}
	return { debug: path.join(agentState, "omp-debug.log"), rotating: path.join(rootState, "logs") };
}

export function ompPaths() {
	const { env, defaultDir } = ompEnv();
	const dir = env.PI_CODING_AGENT_DIR;
	let data = dir;
	if (dir === defaultDir && env.XDG_DATA_HOME && (process.platform === "darwin" || process.platform === "linux")) {
		const xdg = path.join(env.XDG_DATA_HOME, "omp", ...(env.OMP_PROFILE ? ["profiles", env.OMP_PROFILE] : []));
		if (fs.existsSync(xdg)) data = xdg;
	}
	return { dir: canonicalPath(dir), sessions: canonicalPath(path.join(data, "sessions")), env };
}

// Version 1 plans saved before XDG support carry only the config directory.
export function plannedSessions(plan: Pick<Plan, "omp_profile" | "omp_sessions">): string {
	return plan.omp_sessions ?? path.join(plan.omp_profile, "sessions");
}

export class Budget {
	readonly start = performance.now();
	readonly incomplete = new Set<string>();
	readonly unreadable = new Set<string>();
	readonly timedOut = new Set<string>();
	readonly skipped = new Set<string>();
	constructor(readonly max = 3000) {}
	get left() { return Math.max(0, Math.floor(this.start + this.max - performance.now())); }
	// An equal part of the time left for the next of `parts` roots. Time that a
	// root does not use stays in this budget for the roots after it.
	share(parts: number) { return new Budget(Math.ceil(this.left / Math.max(1, parts))); }
	mark(root: string) { this.incomplete.add(root); }
	unread(root: string) { this.unreadable.add(root); this.mark(root); }
	expire(root: string) { this.timedOut.add(root); this.mark(root); }
	merge(other: Budget) {
		for (const p of other.incomplete) this.mark(p);
		for (const p of other.unreadable) this.unread(p);
		for (const p of other.timedOut) this.expire(p);
		for (const kind of other.skipped) this.skipped.add(kind);
	}
	search(roots: string[]): Search {
		const incomplete = ordered(this.incomplete);
		const listed = ordered(roots);
		const contains = (p: string, root: string) => p === root || (path.isAbsolute(root) && isUnder(p, root));
		const all = ordered([...listed, ...incomplete.filter(p => !listed.some(root => contains(p, root)))]);
		return { complete: !incomplete.length, ms: Math.round(performance.now() - this.start),
			...(incomplete.length ? { incomplete } : {}), roots: listed,
			...(this.unreadable.size ? { unreadable: ordered(this.unreadable) } : {}),
			...(this.timedOut.size ? { timed_out: ordered(this.timedOut) } : {}),
			...(this.skipped.size ? { skipped: ordered(this.skipped) } : {}),
			coverage: all.map(root => ({ root, complete: !incomplete.some(p => contains(p, root)) })) };
	}
}
export function run(argv: string[], timeout: number, opts: { cwd?: string; env?: NodeJS.ProcessEnv; fds?: number[] } = {}) {
	const { cwd, env, fds } = opts;
	return spawnSync(argv[0], argv.slice(1), { cwd, env, timeout: Math.max(1, timeout), killSignal: "SIGKILL",
		encoding: "utf8", maxBuffer: 16 * 1024 * 1024, stdio: fds ? ["ignore", "pipe", "pipe", ...fds] : ["ignore", "pipe", "pipe"] });
}

export const gitEnv = { ...process.env, GIT_OPTIONAL_LOCKS: "0", LC_ALL: "C" };
for (const k of ["GIT_DIR", "GIT_COMMON_DIR", "GIT_WORK_TREE", "GIT_CONFIG", "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS"])
	delete gitEnv[k];

export function sameParent(file: string, expected: Identity) {
	const parent = path.dirname(file);
	return canonicalPath(parent) === parent && sameIdentity(dirIdentity(parent), expected);
}
export function requireParent(file: string, expected: Identity) {
	if (!sameParent(file, expected)) throw new Error(`${path.dirname(file)} no longer names the planned folder`);
}
export function requireRegular(file: string) {
	if (!lstat(file)?.isFile()) throw new Error(`${file} is no longer a regular file`);
}

export function syncFile(file: string) {
	const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
	try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
}
