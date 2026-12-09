// Read-only Spheres inventory worker. No session body crosses this boundary.
import * as fs from "node:fs";
import * as path from "node:path";
import { homedir, hostname } from "node:os";

const VERSION = 1;
type Pane = { pane: number; cwd?: string; program?: string; kind?: string; busy?: boolean; parked?: boolean; state?: string; session?: string; window?: string; file?: string };
type Header = { root: string; cwd: string; at: number; stamp: string };
type GitFact = { stamp: string; checked: number; repo: Repo };
type Request = { v: number; panes: Pane[]; gaps?: string[]; fixed: { path: string; explicit: boolean }[]; roots: { path: string; folders: boolean }[]; deep?: boolean; headers?: Record<string, Header>; git?: Record<string, GitFact> };
type Source = { path: string; fixed?: boolean; scan?: boolean; folder?: boolean; at?: number; panes?: Pane[] };
type Tree = { path: string; branch?: string; exists: boolean };
type Repo = { key: string; root: string; primary?: string; trees: Tree[]; at: number };

const request: Request = JSON.parse(await Bun.stdin.text());
const array = <T>(input: T[] | undefined): T[] => Array.isArray(input) ? input : [];
if (request.v !== VERSION) throw new Error("Unsupported inventory request");
const home = homedir();
const gaps = new Set(array(request.gaps));
const deadline = performance.now() + (request.deep ? 5600 : 2800);
const limit = request.deep ? 960 : 320;
const headers: Record<string, Header> = Object.create(null);
const gitFacts: Record<string, GitFact> = Object.create(null);
const alive = () => performance.now() < deadline;
// The one gap for a pass that ran out of time. lib/inventory.luau names it
// as passing: the next pass starts with this pass's caches and goes further.
const TIME = "Scan time limit";
const abs = (s: unknown): s is string => typeof s === "string" && s.startsWith("/") && !s.includes("\0");
function real(dir: string, directory = true) {
	try { const resolved = fs.realpathSync(dir); return !directory || fs.statSync(resolved).isDirectory() ? resolved : undefined; }
	catch (err) {
		if ((err as NodeJS.ErrnoException).code !== "ENOENT" && (err as NodeJS.ErrnoException).code !== "ENOTDIR") gaps.add("Unreadable folder paths");
	}
}
function children(dir: string, max: number, gap: string, missing = false) {
	const out: fs.Dirent[] = [];
	if (!alive()) { gaps.add(TIME); return out; }
	try {
		const entries = fs.opendirSync(dir);
		try {
			for (let e = entries.readSync(); e; e = entries.readSync()) {
				if (!alive()) { gaps.add(TIME); break; }
				if (out.length === max) { gaps.add(gap); break; }
				out.push(e);
			}
		} finally { entries.closeSync(); }
	} catch (err) { if (!missing || (err as NodeJS.ErrnoException).code !== "ENOENT") gaps.add(gap); }
	return out.sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
}
function run(argv: string[], ms: number, env = process.env) {
	const timeout = Math.min(ms, Math.ceil(deadline - performance.now()));
	if (timeout <= 0) return undefined;
	try { return Bun.spawnSync(argv, { env, stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout, maxBuffer: 1024 * 1024 }); }
	catch { return undefined; }
}

// The store that holds an omp session file. omp names each cwd's folder with
// a leading "-" ("-@dev-simul" below home, "--private-tmp--" elsewhere); any
// other folder that holds the file is the store itself.
function storeOf(file: string) {
	const bucket = path.dirname(file);
	return path.basename(bucket).startsWith("-") ? path.dirname(bucket) : bucket;
}
// The host pane set is authoritative. Inspect only enriches known local pane IDs;
// another host's session in a desktop window cannot make its paths local.
const tern = [Bun.which("tern"), "/Applications/Tern.app/Contents/MacOS/tern", path.join(home, ".local/bin/tern")].find(p => p && fs.existsSync(p));
const panes = new Map(array(request.panes).map(p => [p.pane, p]));
const native: Readonly<Record<string, true>> = { plugin: true, browser: true, file: true, git: true, database: true, notebook: true, board: true, canvas: true, procs: true, screen: true, profile: true, carly: true, workplane: true };
const sessionRoots = new Set<string>();
const windowKeys = new Set<string>([""]);
const inspected = new Set<number>();
const checkoutHeads = /^HEAD ([a-f0-9]{40}|[a-f0-9]{64})$/;
if (tern && panes.size) {
	// A kept window need not have a client. Probe the small window-key range
	// as Simul does, as well as every window Tern names in the first result.
	for (const key of windowKeys) {
		if (!alive()) break;
		const result = run([tern, "inspect", "--window", key, "--json"], 450);
		if (result?.exitCode !== 0) continue;
		try {
			const info = JSON.parse(result.stdout.toString());
			for (const client of info.clients ?? []) if (typeof client.window === "string" && windowKeys.size < 32) windowKeys.add(client.window);
			const tabs = new Map<number, { name?: string; live: boolean }>();
			for (const session of info.sessions ?? []) for (const tab of session.tabs ?? []) for (const block of tab.blocks ?? []) {
				tabs.set(block.id, { name: session.name === "Default" ? undefined : session.name, live: block.live !== false && block.exited == null });
			}
			for (const row of info.panes ?? []) {
				const pane = panes.get(row.pane);
				if (!pane) continue;
				inspected.add(row.pane);
				const tab = tabs.get(row.pane);
				pane.window = key;
				pane.parked = !tab;
				pane.session = tab?.name ?? pane.session;
				pane.state = row.exited != null || tab?.live === false ? "exited" : pane.state ?? (row.working ? "working" : "idle");
				pane.cwd = row.cwd || pane.cwd;
				if (abs(row.omp_session_file)) {
					pane.file = row.omp_session_file;
					sessionRoots.add(storeOf(row.omp_session_file));
				}
				const args: unknown[] = Array.isArray(row.args) ? row.args : [];
				for (const [i, arg] of args.entries()) {
					const custom = arg === "--session-dir" ? args[i + 1]
						: typeof arg === "string" && arg.startsWith("--session-dir=") ? arg.slice(14) : undefined;
					if (abs(custom)) sessionRoots.add(custom);
				}
			}
		} catch { gaps.add("Tern session details"); }
		if (!key) for (let i = 2; i <= (request.deep ? 16 : 5); i++) windowKeys.add(String(i));
		if (inspected.size === panes.size && key) break;
	}
	if (inspected.size < panes.size) gaps.add("Tern session details");
} else if (panes.size) gaps.add("Tern session details");

const sources = new Map<string, Source>();
const anchor = (dir: unknown) => abs(dir) && dir !== "/" && dir !== home;
function add(dir: string): Source | undefined {
	if (!anchor(dir)) return undefined;
	let found = sources.get(dir);
	if (!found) { found = { path: dir }; sources.set(dir, found); }
	return found;
}
for (const row of array(request.fixed)) { const src = add(row.path); if (src) src.fixed = row.explicit; }
for (const pane of panes.values()) {
	if (!pane.cwd || !pane.program || (pane.kind && Object.hasOwn(native, pane.kind)) || Object.hasOwn(native, pane.program)
		|| /^[a-z][\w-]*\.[a-z][\w-]*$/.test(pane.program)) continue;
	const src = add(pane.cwd);
	if (src) (src.panes ??= []).push(pane);
}

// Keep explicit paths and live panes ahead of automatic roots and history.
const gitEnv = { ...process.env, GIT_OPTIONAL_LOCKS: "0", GIT_TERMINAL_PROMPT: "0", GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" };
for (const key of Object.keys(gitEnv)) if (["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_CONFIG", "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS", "GIT_CEILING_DIRECTORIES"].includes(key)) delete (gitEnv as Record<string, string | undefined>)[key];
function git(dir: string, ...args: string[]) { return run(["git", "-C", dir, ...args], 350, gitEnv); }
const repos = new Map<string, Repo>();
const checked = new Map<string, Repo | null>();
function gitRoot(dir: string) {
	for (let probe = dir;; probe = path.dirname(probe)) {
		if (fs.existsSync(path.join(probe, ".git"))) return probe;
		if (probe === path.dirname(probe)) return undefined;
	}
}
// A checkout's Git facts stay valid while its git folders keep their times:
// a commit, checkout, fetch or new worktree writes a lock or a file in one of
// them. An hour bounds any change this misses.
const GIT_TTL = 3_600_000;
function mtime(p: string) { try { return fs.statSync(p).mtimeMs; } catch { return 0; } }
function gitStamp(root: string) {
	const dot = path.join(root, ".git");
	let own: string, common: string;
	try {
		if (fs.statSync(dot).isDirectory()) own = common = dot;
		else {
			const link = /^gitdir: (.+)$/m.exec(fs.readFileSync(dot, "utf8"))?.[1];
			if (!link) return undefined;
			own = path.resolve(root, link.trim());
			common = path.resolve(own, fs.readFileSync(path.join(own, "commondir"), "utf8").trim());
		}
	} catch { return undefined; }
	const linked = path.join(common, "worktrees");
	const parts: (string | number)[] = [own, mtime(own), common, mtime(common), mtime(path.join(common, "packed-refs")), mtime(linked)];
	try { for (const name of fs.readdirSync(linked).sort()) parts.push(name, mtime(path.join(linked, name))); } catch {}
	return parts.join(":");
}
function remember(root: string, repo: Repo, checked = Date.now()) {
	const stamp = gitStamp(root);
	if (stamp) gitFacts[root] = { stamp, checked, repo: { ...repo, trees: repo.trees.map(t => ({ ...t })) } };
}
function repository(dir: string) {
	const root = gitRoot(dir);
	if (!root) return undefined;
	if (checked.has(root)) return checked.get(root) ?? undefined;
	const known = request.git?.[root];
	if (known && typeof known.stamp === "string" && typeof known.repo?.key === "string" && Date.now() - known.checked < GIT_TTL && known.stamp === gitStamp(root)) {
		const repo = repos.get(known.repo.key) ?? known.repo;
		repos.set(repo.key, repo);
		gitFacts[root] = known;
		const checkout = { ...repo, root };
		checked.set(root, checkout);
		return checkout;
	}
	if (!alive()) return undefined;
	const result = git(root, "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir", "--is-inside-work-tree");
	if (result?.exitCode !== 0) { gaps.add(alive() ? "Git checkout relationships" : TIME); checked.set(root, null); return undefined; }
	const output = result.stdout.toString();
	if (!output.startsWith(root + "\n") || !output.endsWith("\ntrue\n")) { gaps.add("Git checkout relationships"); return undefined; }
	const common = output.slice(root.length + 1, -6);
	const key = abs(common) && real(common, false);
	if (!key) return undefined;
	let repo = repos.get(key);
	if (!repo) {
		const list = git(root, "worktree", "list", "--porcelain", "-z");
		const trees: Tree[] = [];
		const heads = new Set<string>();
		if (list?.exitCode === 0) {
			for (const record of list.stdout.toString().split("\0\0")) {
				const fields = record.split("\0");
				const spelling = fields[0].startsWith("worktree ") ? fields[0].slice(9) : undefined;
				if (!abs(spelling) || fields.includes("bare")) continue;
				for (const field of fields) {
					const head = checkoutHeads.exec(field)?.[1];
					if (head) heads.add(head);
				}
				const actual = real(spelling);
				const branch = fields.find(f => f.startsWith("branch "))?.slice(7).replace(/^refs\/heads\//, "");
				trees.push({ path: actual ?? spelling, exists: !!actual, branch });
			}
		} else gaps.add("Git checkout relationships");
		const first = trees[0];
		// A bare common directory has no primary checkout. Do not mistake its
		// first linked checkout for a primary merely because the bare row is skipped.
		const primary = first?.exists && list && !list.stdout.toString().split("\0\0", 1)[0].split("\0").includes("bare") ? first.path : undefined;
		const stamp = heads.size > 0 ? git(root, "show", "-s", "--format=%ct", ...heads) : git(root, "log", "-1", "--format=%ct");
		let at = 0;
		if (stamp?.exitCode === 0) for (const time of stamp.stdout.toString().trim().split(/\s+/)) at = Math.max(at, Number(time) || 0);
		repo = { key, primary, root, trees, at };
		repos.set(key, repo);
		if (primary) { checked.set(primary, { ...repo, root: primary }); remember(primary, repo); }
		for (const tree of trees) if (tree.exists) { checked.set(tree.path, { ...repo, root: tree.path }); remember(tree.path, repo); }
	}
	const checkout = { ...repo, root };
	checked.set(root, checkout);
	remember(root, repo);
	return checkout;
}
for (const dir of sources.keys()) { const canonical = real(dir); if (canonical) repository(canonical); }

function discover(dir: string, depth: number) {
	if (!alive()) { gaps.add(TIME); return; }
	if (sources.size >= limit) { gaps.add("Discovery scan limit"); return; }
	const root = real(dir);
	if (!root || root === "/" || root === home) return;
	if (fs.existsSync(path.join(root, ".git"))) { const src = add(dir); if (src) src.scan = true; return; }
	if (depth > 0) for (const child of children(root, limit, "Discovery folder limit")) {
		if (!child.name.startsWith(".") && (child.isDirectory() || child.isSymbolicLink())) discover(path.join(dir, child.name), depth - 1);
	}
}
for (const root of array(request.roots)) {
	if (!root.folders) discover(root.path, 2);
	else for (const child of children(root.path, 64, "Discovery folder limit", true)) {
		if (!child.name.startsWith(".") && child.isDirectory()) { const src = add(path.join(root.path, child.name)); if (src) src.folder = true; }
	}
}
for (const dir of sources.keys()) { const canonical = real(dir); if (canonical) repository(canonical); }

// Match omp's environment and XDG resolution. Also read all named profiles
// and exact links from Tern, including links to custom session stores.
const config = path.join(home, process.env.PI_CONFIG_DIR || ".omp");
const xdg = process.env.XDG_DATA_HOME && path.resolve(process.env.XDG_DATA_HOME, "omp");
const profileNames = new Set<string>([""]);
const profileOk = (name: string) => /^[a-z0-9][a-z0-9._-]{0,63}$/.test(name) && !name.endsWith(".") && !/^(con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)/i.test(name);
for (const base of [config, xdg]) if (base) for (const leaf of children(path.join(base, "profiles"), 48, "omp profile limit", true)) {
	if ((leaf.isDirectory() || leaf.isSymbolicLink()) && leaf.name !== "default" && profileOk(leaf.name)) profileNames.add(leaf.name);
}
for (const profile of profileNames) {
	const conf = profile ? path.join(config, "profiles", profile, "agent") : path.join(config, "agent");
	const data = xdg && (profile ? path.join(xdg, "profiles", profile) : xdg);
	sessionRoots.add(path.join(data && fs.existsSync(data) ? data : conf, "sessions"));
}
const activeProfile = (process.env.OMP_PROFILE ?? process.env.PI_PROFILE ?? "").trim();
if (activeProfile && activeProfile !== "default") {
	if (profileOk(activeProfile)) {
		const data = xdg && path.join(xdg, "profiles", activeProfile);
		sessionRoots.add(path.join(data && fs.existsSync(data) ? data : path.join(config, "profiles", activeProfile, "agent"), "sessions"));
	} else gaps.add("Invalid omp profile");
} else if (process.env.PI_CODING_AGENT_DIR) {
	const legacy = process.env.PI_PROFILE?.trim();
	if (!legacy || path.resolve(process.env.PI_CODING_AGENT_DIR) !== path.join(config, "profiles", legacy, "agent")) {
		sessionRoots.add(path.resolve(process.env.PI_CODING_AGENT_DIR, "sessions"));
	}
}
for (const root of (process.env.OMP_SESSION_DIRS ?? "").split(path.delimiter)) if (abs(root)) sessionRoots.add(root);

// Each pass opens at most readLimit files; a header the last pass read costs
// one stat. Newest first, so a pass that stops leaves out the oldest history.
let readLimit = request.deep ? 6000 : 2000;
const scanned = new Set<string>();
function header(file: string, root: string) {
	if (!file.endsWith(".jsonl")) return;
	const exact = real(file, false);
	if (!exact || scanned.has(exact)) return;
	scanned.add(exact);
	try {
		const stat = fs.statSync(exact);
		if (!stat.isFile()) return;
		const stamp = `${stat.dev}:${stat.ino}:${stat.size}:${stat.mtimeMs}`;
		let found = request.headers?.[exact];
		if (!found || found.stamp !== stamp || found.root !== root) {
			if (readLimit <= 0) { gaps.add("omp history scan limit"); return; }
			readLimit--;
			const fd = fs.openSync(exact, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK | fs.constants.O_NOFOLLOW);
			try {
				const actual = fs.fstatSync(fd);
				if (!actual.isFile() || actual.ino !== stat.ino || actual.dev !== stat.dev) { gaps.add("Changed omp session files"); return; }
				// Stop at the first newline. Never parse or retain subsequent records.
				const bytes = Buffer.allocUnsafe(8192);
				const count = fs.readSync(fd, bytes, 0, bytes.length, 0);
				const end = bytes.subarray(0, count).indexOf(10);
				if (end === -1) { gaps.add("Unreadable omp headers"); return; }
				const first = JSON.parse(bytes.toString("utf8", 0, end));
				// An empty cwd remembers a file that names no project (a subagent's).
				const own = first?.type === "session" && anchor(first.cwd) && !first.parentSession && !first.parentSessionId && !first.isSubagent;
				found = { cwd: own ? first.cwd : "", root, stamp, at: Math.floor(stat.mtimeMs / 1000) };
			} finally { fs.closeSync(fd); }
		}
		headers[exact] = found;
		const src = add(found.cwd);
		if (src) src.at = Math.max(src.at ?? 0, found.at);
	} catch { gaps.add("Unreadable omp headers"); }
}
for (const pane of panes.values()) if (pane.file) header(pane.file, storeOf(pane.file));
const history: { file: string; root: string; at: number }[] = [];
const walked = new Set<string>();
for (const raw of sessionRoots) {
	const root = real(raw);
	if (!root || walked.has(root)) continue;
	walked.add(root);
	const listed = (file: string) => { if (file.endsWith(".jsonl")) history.push({ file, root, at: mtime(file) }); };
	for (const bucket of children(root, 4096, "omp session folder limit")) {
		if (bucket.isDirectory() && !bucket.name.startsWith(".") && bucket.name !== "subagents") {
			// Each session keeps a folder of the same name beside its file.
			for (const file of children(path.join(root, bucket.name), 4096, "omp session file limit")) if (file.isFile()) listed(path.join(root, bucket.name, file.name));
		} else if (bucket.isFile()) listed(path.join(root, bucket.name));
	}
}
history.sort((a, b) => b.at - a.at);
for (const { file, root } of history) {
	if (!alive()) { gaps.add(TIME); break; }
	header(file, root);
}

const rows = [];
for (const src of sources.values()) {
	if (rows.length === limit * 2) { gaps.add("Project evidence limit"); break; }
	const canonical = real(src.path);
	const root = canonical && gitRoot(canonical);
	const repo = root && (checked.get(root) ?? repository(canonical));
	if (root && !repo) gaps.add(alive() ? "Git checkout relationships" : TIME);
	rows.push({ ...src, real: canonical, repo: repo?.key, checkout: repo?.root });
}
const answer = { v: VERSION, host: hostname(), at: Date.now(), rows, repos: [...repos.values()], headers, git: gitFacts, gaps: [...gaps].sort() };
// Tern buffers process output. Keep one fixed upper bound even for a bad tree.
const output = JSON.stringify(answer);
if (output.length > 2_000_000) throw new Error("Project inventory output limit");
console.log(output);
