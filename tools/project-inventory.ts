// Spheres inventory worker. It reads projects, Git and omp session headers,
// and writes only its own cache file. No session body crosses this boundary.
import * as fs from "node:fs";
import * as path from "node:path";
import { homedir, hostname, tmpdir } from "node:os";

const VERSION = 1;
type Pane = { pane: number; cwd?: string; program?: string; kind?: string; busy?: boolean; parked?: boolean; state?: string; session?: string; window?: string; file?: string };
// A header remembers a session file's project folder ("" for none) by the
// file's identity: the folder an omp session started in never changes.
type Header = { cwd: string; stamp: string };
// Git facts are kept per repository (its shared git folders' stamp) and per
// checkout (its own git folder's stamp), so a repository with many checkouts
// is stored and stamped once.
type GitRepo = { stamp: string; checked: number; repo: Repo };
type GitCheckout = { key: string; stamp: string };
// `deep` widens the budgets; `fresh` (one Scan again) also rereads what the cache holds.
type Request = { v: number; panes: Pane[]; gaps?: string[]; fixed: { path: string; explicit: boolean }[]; roots: { path: string; folders: boolean }[]; deep?: boolean; fresh?: boolean };
type Source = { path: string; fixed?: boolean; scan?: boolean; folder?: boolean; at?: number; panes?: Pane[] };
type Tree = { path: string; branch?: string; exists: boolean };
type Repo = { key: string; root: string; primary?: string; trees: Tree[]; at: number };

const request: Request = JSON.parse(await Bun.stdin.text());
const array = <T>(input: T[] | undefined): T[] => Array.isArray(input) ? input : [];
if (request.v !== VERSION) throw new Error("Unsupported inventory request");
const home = homedir();
const gaps = new Set(array(request.gaps));
let deadline = performance.now() + (request.deep ? 5600 : 2800);
const limit = request.deep ? 960 : 320;
// What the last passes learned, so a pass reads only what changed and a
// reload starts warm. Simul's and Spheres' workers share the file; each
// writes under a lock only what it learned or dropped itself.
const cacheFile = path.join(process.env.XDG_CACHE_HOME || path.join(home, ".cache"), "simul", "project-inventory.json");
// The last whole answer: lib/inventory_host.luau shows it until its first scan ends.
const lastFile = path.join(path.dirname(cacheFile), "project-inventory-last.json");
type Cache = { headers: Record<string, Header>; checkouts: Record<string, GitCheckout>; repos: Record<string, GitRepo> };
const CACHE_V = 2;
function loadCache(): Cache | undefined {
	try {
		const saved = JSON.parse(fs.readFileSync(cacheFile, "utf8"));
		if (saved?.v === CACHE_V && saved.headers && saved.checkouts && saved.repos) return saved;
	} catch {}
}
const cache: Cache = loadCache() ?? { headers: {}, checkouts: {}, repos: {} };
const { headers, checkouts } = cache;
const gitRepos = cache.repos;
// What this pass changed, for the merge under the lock.
// `kept`: facts Git gave no new answer about, by the time of their last one.
// `renamed`: facts whose primary checkout got its own folder without Git.
const touched = { headers: new Set<string>(), pruned: new Set<string>(), checkouts: new Set<string>(), repos: new Set<string>(), kept: new Map<string, number>(), renamed: new Set<string>() };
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
// At most `max` entries that `keep` takes.
function children(dir: string, max: number, gap: string, missing = false, keep: (entry: fs.Dirent) => boolean = () => true) {
	const out: fs.Dirent[] = [];
	if (!alive()) { gaps.add(TIME); return out; }
	try {
		const entries = fs.opendirSync(dir);
		try {
			for (let e = entries.readSync(); e; e = entries.readSync()) {
				if (!alive()) { gaps.add(TIME); break; }
				if (!keep(e)) continue;
				if (out.length === max) { gaps.add(gap); break; }
				out.push(e);
			}
		} finally { entries.closeSync(); }
	} catch (err) { if (!missing || (err as NodeJS.ErrnoException).code !== "ENOENT") gaps.add(gap); }
	return out.sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
}
// No reply from a child process before its limit records the time gap here,
// so callers can tell a slow machine (undefined) from a command that could
// not start (null) or failed (a nonzero exit).
function run(argv: string[], ms: number, env = process.env) {
	const timeout = Math.min(ms, Math.ceil(deadline - performance.now()));
	if (timeout <= 0) { gaps.add(TIME); return undefined; }
	try {
		const result = Bun.spawnSync(argv, { env, stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout, maxBuffer: 1024 * 1024 });
		if (result.exitedDueToTimeout) { gaps.add(TIME); return undefined; }
		return result;
	} catch { return null; }
}

// The store that holds an omp session file. omp keeps each cwd's sessions in
// a folder named for it inside the store (as src/move/session_recovery.ts
// names them): "-tmp-…" below the temp folder, "-…" below home ("-" for home),
// and pi's "--…--" for the whole path or its macOS alias (/tmp for
// /private/tmp). A folder that does not name the session's cwd is the store.
const tmpRoot = real(tmpdir());
function storeOf(file: string, cwd: unknown) {
	const bucket = path.dirname(file);
	if (!abs(cwd)) return bucket;
	const flat = (p: string) => p.replace(/[:/\\]/g, "-");
	const names = [`--${flat(cwd.slice(1))}--`];
	if (tmpRoot && (cwd === tmpRoot || cwd.startsWith(tmpRoot + "/"))) names.push(cwd === tmpRoot ? "-tmp" : `-tmp-${flat(path.relative(tmpRoot, cwd))}`);
	if (cwd === home || cwd.startsWith(home + "/")) names.push(cwd === home ? "-" : `-${flat(path.relative(home, cwd))}`);
	if (process.platform === "darwin" && /^\/private\/(?:tmp|var|etc)(?:\/|$)/.test(cwd)) names.push(`--${flat(cwd.slice(9))}--`);
	return names.includes(path.basename(bucket)) ? path.dirname(bucket) : bucket;
}
// The host pane set is authoritative. Inspect only enriches known local pane IDs;
// another host's session in a desktop window cannot make its paths local.
const tern = [Bun.which("tern"), "/Applications/Tern.app/Contents/MacOS/tern", path.join(home, ".local/bin/tern")].find(p => p && fs.existsSync(p));
const panes = new Map(array(request.panes).map(p => [p.pane, p]));
const native: Readonly<Record<string, true>> = { plugin: true, browser: true, file: true, git: true, database: true, notebook: true, board: true, canvas: true, procs: true, screen: true, profile: true, carly: true, workplane: true };
const sessionRoots = new Set<string>();
// Live panes' session files whose store comes from their session's folder.
const storeless = new Set<string>();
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
				const args: unknown[] = Array.isArray(row.args) ? row.args : [];
				let flag: unknown;
				for (const [i, arg] of args.entries()) {
					flag = arg === "--session-dir" ? args[i + 1]
						: typeof arg === "string" && arg.startsWith("--session-dir=") ? arg.slice(14) : flag;
				}
				// omp reads a relative --session-dir from the folder it started in.
				const custom = abs(flag) ? flag : typeof flag === "string" && flag && abs(pane.cwd) ? path.resolve(pane.cwd, flag) : undefined;
				if (custom) sessionRoots.add(custom);
				if (abs(row.omp_session_file)) {
					pane.file = row.omp_session_file;
					// A resumed file can sit in another store than the flag names; its
					// store follows from its session's folder (read below).
					if (!custom || !row.omp_session_file.startsWith(custom + "/")) storeless.add(row.omp_session_file);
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
const gitEnv = { ...process.env, GIT_OPTIONAL_LOCKS: "0", GIT_TERMINAL_PROMPT: "0", GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null",
	// A missing object stays missing: a partial clone's own config names the
	// commands a fetch runs. Git before 2.45 knows only the protocol list.
	GIT_NO_LAZY_FETCH: "1", GIT_ALLOW_PROTOCOL: "" };
for (const key of Object.keys(gitEnv)) if (["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_CONFIG", "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS", "GIT_CEILING_DIRECTORIES"].includes(key)) delete (gitEnv as Record<string, string | undefined>)[key];
function git(dir: string, ...args: string[]) { return run(["git", "-c", "core.fsmonitor=false", "-c", "log.showSignature=false", "-C", dir, ...args], request.deep ? 1400 : 350, gitEnv); }
const repos = new Map<string, Repo>();
const checked = new Map<string, Repo | null>();
function gitRoot(dir: string) {
	for (let probe = dir;; probe = path.dirname(probe)) {
		if (fs.existsSync(path.join(probe, ".git"))) return probe;
		if (probe === path.dirname(probe)) return undefined;
	}
}
// Git facts stay valid while the git folders keep their times: a commit,
// checkout, fetch, ref update or worktree add/move writes a lock or a file in
// one of them. For any change this misses, each pass asks Git again about the
// facts older than an hour, oldest first, for a short time; Scan again (deep)
// asks about all of them.
const GIT_TTL = 3_600_000;
const GIT_RECHECK_MS = 300;
function mtime(p: string) { try { return fs.statSync(p).mtimeMs; } catch { return 0; } }
// A git link file's text. An unpacked archive can hold a FIFO or a device
// there, which would block the read: only a small regular file is read.
function linkText(file: string) {
	const stat = fs.statSync(file);
	if (!stat.isFile() || stat.size > 4096) throw new Error(`not a git file: ${file}`);
	return fs.readFileSync(file, "utf8");
}
// A checkout's own git folder and the repository's shared one (the same for
// the primary checkout).
function gitDirs(root: string) {
	const dot = path.join(root, ".git");
	try {
		// Resolved, as linked checkouts name it, so all of them stamp one path.
		if (fs.statSync(dot).isDirectory()) { const own = fs.realpathSync(dot); return { own, common: own }; }
		// As Git reads it: only the line ends after the path go.
		const text = linkText(dot);
		if (!text.startsWith("gitdir: ")) return undefined;
		const own = fs.realpathSync(path.resolve(root, text.slice(8).replace(/[\r\n]+$/, "")));
		// Only a linked checkout has a commondir: git init --separate-git-dir
		// also leaves a .git file, and its git folder is the shared one.
		const shared = path.join(own, "commondir");
		return { own, common: fs.existsSync(shared) ? path.resolve(own, linkText(shared).trim()) : own };
	} catch { return undefined; }
}
function ownStamp(own: string) {
	return [own, mtime(own), mtime(path.join(own, "logs", "HEAD"))].join(":");
}
// The shared folders: ref stores (files, packed, reftable) and every linked
// checkout's admin folder, whose `gitdir` file a worktree move rewrites.
function sharedStamp(common: string) {
	const linked = path.join(common, "worktrees");
	const parts: (string | number)[] = [common, mtime(common), mtime(path.join(common, "packed-refs")), mtime(path.join(common, "refs", "heads")),
		mtime(path.join(common, "reftable")), mtime(linked)];
	try { for (const name of fs.readdirSync(linked).sort()) parts.push(name, mtime(path.join(linked, name)), mtime(path.join(linked, name, "gitdir"))); } catch {}
	return parts.join(":");
}
// Whether `root` is the main checkout of the git folder `key`.
function names(root: string, key: string) {
	const dirs = gitDirs(root);
	return dirs?.own === key && dirs.common === key;
}
// One shared stamp per repository per pass for cache checks.
const sharedSeen = new Map<string, string>();
function repository(dir: string, fresh = request.fresh) {
	const root = gitRoot(dir);
	if (!root) return undefined;
	if (checked.has(root)) return checked.get(root) ?? undefined;
	const dirs = gitDirs(root);
	// Not a repository, and Git is not asked: it would open the same file.
	if (!dirs) { gaps.add("Git checkout relationships"); checked.set(root, null); return undefined; }
	// The main checkout of a git folder that is not in it (an ovnfs checkout, a
	// submodule, --separate-git-dir): only its .git names the two together.
	// Git takes a folder named .git for the one inside a checkout.
	const apart = !!dirs && dirs.own === dirs.common && path.basename(dirs.own) !== ".git";
	const mine = fresh || !dirs ? undefined : checkouts[root];
	const known = mine && gitRepos[mine.key];
	if (dirs && known && Array.isArray(known.repo?.trees) && mine.stamp === ownStamp(dirs.own)) {
		let shared = sharedSeen.get(dirs.common);
		if (shared === undefined) { shared = sharedStamp(dirs.common); sharedSeen.set(dirs.common, shared); }
		if (known.stamp === shared) {
			let repo = repos.get(known.repo.key);
			if (!repo) {
				// A checkout can go without a write in the git folders (mv, rm -r).
				// The folder of a primary checkout can name another repository by now.
				const key = known.repo.key;
				const last = known.repo.primary && real(known.repo.primary);
				const good = !!last && (path.basename(key) === ".git" || names(last, key));
				const trees = known.repo.trees.filter(t => good || !last || t.path !== known.repo.primary)
					.map(t => { const actual = real(t.path); return { ...t, path: actual ?? t.path, exists: !!actual }; });
				const primary = good && trees.some(t => t.exists && t.path === last) ? last : undefined;
				repo = { ...known.repo, primary, trees };
				repos.set(repo.key, repo);
			}
			// Caches from before 0.476.8 list this checkout by its git folder.
			const listed = apart && !repo.primary ? known.repo.trees.find(t => t.path === known.repo.key) : undefined;
			if (listed) {
				repo = { ...repo, primary: root, trees: [{ ...listed, path: root, exists: true }, ...repo.trees] };
				repos.set(repo.key, repo);
				known.repo = { ...known.repo, primary: root, trees: known.repo.trees.map(t => t === listed ? { ...t, path: root } : t) };
				touched.renamed.add(repo.key);
			}
			// Facts read from a linked checkout can lack the primary one: this one.
			if (!apart || repo.primary) {
				const checkout = { ...repo, root };
				checked.set(root, checkout);
				return checkout;
			}
		}
	}
	if (!alive()) { gaps.add(TIME); return undefined; }
	const before = dirs && `${ownStamp(dirs.own)}\n${sharedStamp(dirs.common)}`;
	const result = git(root, "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir", "--is-inside-work-tree");
	if (result?.exitCode !== 0) { if (result !== undefined) gaps.add("Git checkout relationships"); checked.set(root, null); return undefined; }
	const output = result.stdout.toString();
	if (!output.startsWith(root + "\n") || !output.endsWith("\ntrue\n")) { gaps.add("Git checkout relationships"); return undefined; }
	const common = output.slice(root.length + 1, -6);
	const key = abs(common) && real(common, false);
	if (!key) { gaps.add("Git checkout relationships"); return undefined; }
	let repo = repos.get(key);
	if (!repo || (apart && !repo.primary)) {
		const list = git(root, "worktree", "list", "--porcelain", "-z");
		const trees: Tree[] = [];
		// Only Git's first record can be the primary checkout. A bare common
		// directory has none: do not mistake its first linked checkout for one.
		let primary: string | undefined;
		const heads = new Set<string>();
		let unborn = false;
		if (list?.exitCode === 0) {
			for (const [i, record] of list.stdout.toString().split("\0\0").entries()) {
				const fields = record.split("\0");
				const spelling = fields[0].startsWith("worktree ") ? fields[0].slice(9) : undefined;
				if (!abs(spelling) || fields.includes("bare")) continue;
				for (const field of fields) {
					const head = checkoutHeads.exec(field)?.[1];
					if (head && /^0+$/.test(head)) unborn = true;
					else if (head) heads.add(head);
				}
				let actual = real(spelling);
				// Git names such a main checkout by its git folder: it is the one
				// known before, or this one. Otherwise nothing says where it is.
				if (actual === key) {
					// Resolved: a renamed folder can still answer to its old path.
					const was = gitRepos[key]?.repo.primary;
					const last = was && real(was);
					actual = last && names(last, key) ? last : apart ? root : undefined;
					if (!actual) continue;
				}
				const branch = fields.find(f => f.startsWith("branch "))?.slice(7).replace(/^refs\/heads\//, "");
				trees.push({ path: actual ?? spelling, exists: !!actual, branch });
				if (i === 0) primary = actual;
			}
		} else if (list !== undefined) gaps.add("Git checkout relationships");
		// Checkouts on unborn branches only: no commit, so no time to ask Git for.
		const stamp = heads.size > 0 ? git(root, "show", "-s", "--format=%ct", ...heads) : unborn ? undefined : git(root, "log", "-1", "--format=%ct");
		let at = 0;
		if (stamp?.exitCode === 0) for (const time of stamp.stdout.toString().trim().split(/\s+/)) at = Math.max(at, Number(time) || 0);
		// Without a list or a time, the facts this pass already has are better.
		if (!repo || list?.exitCode === 0) repo = { key, primary, root, trees, at: stamp?.exitCode === 0 ? at : repo?.at ?? 0 };
		repos.set(key, repo);
		for (const tree of trees) if (tree.exists) checked.set(tree.path, { ...repo, root: tree.path });
		// A failed Git command keeps nothing, so the next pass asks again. Each
		// checkout's own stamp is taken now, then the root's stamps again: when
		// they equal those from before rev-parse, nothing changed while Git
		// answered (the shared stamp covers every checkout's admin folder) and
		// these stamps describe the answer. Otherwise (a branch switch) keep nothing.
		const complete = list?.exitCode === 0 && (stamp?.exitCode === 0 || (unborn && heads.size === 0));
		const owns = new Map<string, string>();
		if (complete) for (const tree of trees) {
			const own = tree.exists ? gitDirs(tree.path)?.own : undefined;
			if (own) owns.set(tree.path, ownStamp(own));
		}
		// Git can list this checkout by another folder.
		if (complete && dirs) owns.set(root, ownStamp(dirs.own));
		const shared = complete && dirs ? sharedStamp(dirs.common) : undefined;
		if (dirs && shared && before === `${ownStamp(dirs.own)}\n${shared}`) {
			gitRepos[key] = { stamp: shared, checked: Date.now(), repo: { ...repo, trees: trees.map(t => ({ ...t })) } };
			touched.repos.add(key);
			for (const [place, own] of owns) { checkouts[place] = { key, stamp: own }; touched.checkouts.add(place); }
		}
	}
	const checkout = { ...repo, root };
	checked.set(root, checkout);
	return checkout;
}
for (const dir of sources.keys()) { const canonical = real(dir); if (canonical) repository(canonical); }

function discover(dir: string, depth: number) {
	if (!alive()) { gaps.add(TIME); return; }
	if (sources.size >= limit) { gaps.add("Discovery scan limit"); return; }
	const root = real(dir);
	if (!root || root === "/" || root === home) return;
	if (fs.existsSync(path.join(root, ".git"))) { const src = add(dir); if (src) src.scan = true; return; }
	if (depth > 0) for (const child of children(root, limit, "Discovery folder limit", false, e => !e.name.startsWith(".") && (e.isDirectory() || e.isSymbolicLink())))
		discover(path.join(dir, child.name), depth - 1);
}
for (const root of array(request.roots)) {
	if (!root.folders) discover(root.path, 2);
	else for (const child of children(root.path, 64, "Discovery folder limit", true, e => !e.name.startsWith(".") && e.isDirectory())) {
		const src = add(path.join(root.path, child.name));
		if (src) src.folder = true;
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

// Each pass opens at most readLimit files; a header a past pass read costs one
// stat. Newest folder first and newest file first in it, so a pass that stops
// leaves out the oldest history and the next pass goes on from the cache.
let readLimit = request.deep ? 6000 : 2000;
const scanned = new Set<string>();
function header(file: string): string | undefined {
	const exact = real(file, false);
	if (!exact || scanned.has(exact)) return;
	scanned.add(exact);
	try {
		const stat = fs.statSync(exact);
		if (!stat.isFile()) return;
		// Size and time too: a folder move repairs session files in place.
		const stamp = `${stat.dev}:${stat.ino}:${stat.size}:${stat.mtimeMs}`;
		let cwd = !request.fresh && headers[exact]?.stamp === stamp ? headers[exact].cwd : undefined;
		if (typeof cwd !== "string") {
			if (readLimit <= 0) { gaps.add("omp history scan limit"); return; }
			readLimit--;
			const fd = fs.openSync(exact, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK | fs.constants.O_NOFOLLOW);
			try {
				const actual = fs.fstatSync(fd);
				if (!actual.isFile() || actual.ino !== stat.ino || actual.dev !== stat.dev) { gaps.add("Changed omp session files"); return; }
				// Read the session record and a title record omp may put before it.
				// Never parse or retain later records.
				const bytes = Buffer.allocUnsafe(8192);
				const count = fs.readSync(fd, bytes, 0, bytes.length, 0);
				const lines = bytes.toString("utf8", 0, count).split("\n", 3);
				let first = lines.length > 1 ? JSON.parse(lines[0]) : undefined;
				if (first?.type === "title") first = lines.length > 2 ? JSON.parse(lines[1]) : undefined;
				if (!first) { gaps.add("Unreadable omp headers"); return; }
				// "" remembers a file of no session of its own (a subagent's). A home
				// or root cwd is kept: add() skips it, and it still names its store.
				const own = first.type === "session" && abs(first.cwd) && !first.parentSession && !first.parentSessionId && !first.isSubagent;
				cwd = own ? first.cwd as string : "";
				headers[exact] = { cwd, stamp };
				touched.headers.add(exact);
			} finally { fs.closeSync(fd); }
		}
		const src = add(cwd);
		if (src) src.at = Math.max(src.at ?? 0, Math.floor(stat.mtimeMs / 1000));
		return cwd;
	} catch { gaps.add("Unreadable omp headers"); }
}
for (const pane of panes.values()) if (pane.file) {
	const cwd = header(pane.file);
	if (storeless.has(pane.file)) sessionRoots.add(storeOf(pane.file, cwd || pane.cwd));
}
// A store's entries, newest first: its folders (when `folders`) and its files.
function newest(dir: string, folders: boolean, gap: string) {
	const out: { file: string; folder: boolean; at: number }[] = [];
	for (const entry of children(dir, 4096, gap)) {
		const file = path.join(dir, entry.name);
		if (folders && entry.isDirectory() && !entry.name.startsWith(".") && entry.name !== "subagents") out.push({ file, folder: true, at: mtime(file) });
		else if (entry.isFile() && entry.name.endsWith(".jsonl")) out.push({ file, folder: false, at: mtime(file) });
	}
	return out.sort((a, b) => b.at - a.at);
}
const walked = new Set<string>();
walk: for (const raw of sessionRoots) {
	const root = real(raw);
	if (!root || walked.has(root)) continue;
	walked.add(root);
	// A store that starts with a second or more and gets to no file will not
	// get further next pass: say so, which keeps Scan again.
	const from = performance.now();
	let visited = 0;
	for (const top of newest(root, true, "omp session folder limit")) {
		// A cwd's folder also holds one folder per session, which it skips.
		for (const item of top.folder ? newest(top.file, false, "omp session file limit") : [top]) {
			if (!alive()) {
				gaps.add(TIME);
				if (visited === 0 && deadline - from > 1000) gaps.add("omp history scan too slow");
				break walk;
			}
			visited++;
			header(item.file);
		}
	}
	if (!alive() && visited === 0 && deadline - from > 1000) { gaps.add(TIME); gaps.add("omp history scan too slow"); break; }
}
// A whole walk drops the headers of files that are gone from the stores it walked.
if (![TIME, "omp history scan limit", "omp session folder limit", "omp session file limit"].some(gap => gaps.has(gap))) {
	const stores = [...walked].map(root => root + "/");
	// A header of a file outside these stores goes once the file is gone.
	for (const file of Object.keys(headers)) {
		if (!scanned.has(file) && (stores.some(store => file.startsWith(store)) || !fs.existsSync(file))) { delete headers[file]; touched.pruned.add(file); }
	}
}

// Ask Git again about the oldest facts this pass used, those of omp history
// too. It has time of its own, so a long history cannot keep it from running.
for (const dir of sources.keys()) { const canonical = real(dir); if (canonical) repository(canonical); }
const roots = new Map<string, string>();
for (const [root, repo] of checked) if (repo) roots.set(repo.key, root);
const old = [...roots.keys()].filter(key => gitRepos[key] && Date.now() - gitRepos[key].checked >= GIT_TTL)
	.sort((a, b) => gitRepos[a].checked - gitRepos[b].checked);
deadline += GIT_RECHECK_MS;
const recheckEnd = performance.now() + GIT_RECHECK_MS;
const late = gaps.has(TIME);
for (const key of old) {
	if (!alive() || performance.now() >= recheckEnd) break;
	const root = roots.get(key)!;
	const [checkout, repo] = [checked.get(root)!, repos.get(key)!];
	checked.delete(root);
	repos.delete(key);
	// This pass can know the primary from an answer it could not keep.
	if (repo.primary) gitRepos[key].repo = { ...gitRepos[key].repo, primary: repo.primary };
	repository(root, true);
	if (touched.repos.has(key)) continue;
	// No whole answer (a slow Git, a write meanwhile): the facts matched their
	// folders' stamps, so they stay, for another hour.
	checked.set(root, checkout);
	repos.set(key, repo);
	touched.kept.set(key, gitRepos[key].checked);
}
// With the facts back, a recheck that ran out of time left nothing out.
if (!late) gaps.delete(TIME);

const rows = [];
for (const src of sources.values()) {
	if (rows.length === limit * 2) { gaps.add("Project evidence limit"); break; }
	const canonical = real(src.path);
	const root = canonical && gitRoot(canonical);
	const repo = root && (checked.get(root) ?? repository(canonical));
	// repository() records why it found no checkout: the time limit or a Git fault.
	rows.push({ ...src, real: canonical, repo: repo?.key, checkout: repo?.root });
}
if (Object.values(touched).some(set => set.size > 0)) {
	// Without the file each pass starts cold, so a long history may never be
	// read whole: keep Scan again. Under the lock, a worker applies only what
	// it learned or dropped to the file as it is now, so it never undoes
	// another worker's newer entries.
	const lock = `${cacheFile}.lock`;
	let held = false;
	try {
		fs.mkdirSync(path.dirname(cacheFile), { recursive: true });
		for (let i = 0; i < 50 && !held; i++) {
			try { fs.closeSync(fs.openSync(lock, "wx", 0o600)); held = true; }
			catch (err) {
				if ((err as NodeJS.ErrnoException).code !== "EEXIST") throw err;
				if (Date.now() - mtime(lock) > 5000) fs.rmSync(lock, { force: true }); else Bun.sleepSync(10);
			}
		}
		// Another worker writing for this long: its file stands, and this pass's
		// headers come back on the next pass.
		if (!held) throw new Error("busy");
		const now = loadCache() ?? cache;
		for (const file of touched.headers) now.headers[file] = headers[file];
		for (const file of touched.pruned) delete now.headers[file];
		for (const place of touched.checkouts) now.checkouts[place] = checkouts[place];
		for (const key of touched.repos) if (!(now.repos[key]?.checked > gitRepos[key].checked)) now.repos[key] = gitRepos[key];
		for (const key of touched.renamed) if (now.repos[key]?.checked === gitRepos[key].checked && now.repos[key].repo.primary === key) now.repos[key].repo = gitRepos[key].repo;
		for (const [key, before] of touched.kept) if (now.repos[key]?.checked === before) now.repos[key].checked = Date.now();
		for (const key of Object.keys(now.repos)) if (!fs.existsSync(key)) delete now.repos[key];
		for (const [place, entry] of Object.entries(now.checkouts)) if (!now.repos[entry?.key] || !fs.existsSync(place)) delete now.checkouts[place];
		const temp = `${cacheFile}.${process.pid}`;
		fs.writeFileSync(temp, JSON.stringify({ v: CACHE_V, ...now }), { mode: 0o600 });
		fs.renameSync(temp, cacheFile);
	} catch (err) { if ((err as Error).message !== "busy") gaps.add("Project inventory cache"); }
	finally { if (held) fs.rmSync(lock, { force: true }); }
}

const answer = { v: VERSION, host: hostname(), at: Date.now(), rows, repos: [...repos.values()], gaps: [...gaps].sort() };
// Tern buffers process output. Keep one fixed upper bound even for a bad tree.
const output = JSON.stringify(answer);
if (output.length > 2_000_000) throw new Error("Project inventory output limit");
// A pass that stopped early lacks projects, so it replaces only an answer older
// than a day. Without the file, a new pane waits for its scan: no gap to report.
if (!(gaps.has(TIME) || gaps.has("omp history scan limit")) || Date.now() - mtime(lastFile) > 86_400_000) {
	const temp = `${lastFile}.${process.pid}`;
	try {
		fs.mkdirSync(path.dirname(lastFile), { recursive: true });
		fs.writeFileSync(temp, output, { mode: 0o600 });
		fs.renameSync(temp, lastFile);
	} catch { try { fs.rmSync(temp, { force: true }); } catch {} }
}
console.log(output);
