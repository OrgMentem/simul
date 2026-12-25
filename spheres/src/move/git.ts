import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { fileURLToPath, pathToFileURL } from "node:url";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { type Budget, type Manual, type RemoteChange, type WorktreeChange, type WorktreeFile, dirIdentity, equal, envPath, gitEnv, home, identity, lstat, rebase, requireParent, requireRegular, run, sameIdentity, syncFile, text } from "./common.ts";
import { writeTextAtomic } from "../write.ts";
import { evidence } from "./manual.ts";

function git(args: string[], ms: number, cwd?: string) { return run(["git", ...args], ms, { cwd, env: gitEnv }); }
const gitPath = (file: string, base: string) => canonicalPath(path.resolve(base, file));

export function worktreeChanges(repos: Iterable<string>, from: string, to: string, budget: Budget): WorktreeChange[] {
	const changes = new Map<string, WorktreeChange>(), owners = new Set<string>();
	function add(wt: string, recordedAdmin?: string) {
		if (!budget.left) { budget.expire(wt); return; }
		try {
			const gitfile = path.join(wt, ".git"), entry = lstat(gitfile);
			const gitfileText = entry?.isFile() ? text(gitfile) : null;
			const match = gitfileText?.match(/^(gitdir: *)([^\r\n]+)(\r?\n)?$/);
			if (!match) {
				if (entry?.isFile() || (recordedAdmin && isUnder(recordedAdmin, from) && lstat(wt)?.isDirectory()))
					budget.mark(wt);
				return; // the primary repository or an absent checkout
			}
			const admin = gitPath(match[2], wt);
			if (!isUnder(admin, from) && !isUnder(wt, from) && !(recordedAdmin && isUnder(recordedAdmin, from))) return;
			if (recordedAdmin && admin !== recordedAdmin) { budget.mark(wt); return; }
			if (!lstat(path.join(admin, "commondir"))?.isFile()) {
				if (recordedAdmin || !lstat(admin)?.isDirectory()) budget.mark(wt);
				return; // submodule or separate Git directory, not a linked checkout
			}
			const pointer = path.join(admin, "gitdir"), pointerText = text(pointer);
			const peer = pointerText?.match(/^([^\r\n]+)(\r?\n)?$/);
			if (!peer || gitPath(peer[1], admin) !== gitfile) { budget.mark(wt); return; }
			const id = `wt:${wt}`;
			if (changes.has(id)) return;
			const wtIdentity = dirIdentity(wt), adminIdentity = dirIdentity(admin);
			if (!wtIdentity || !adminIdentity || !lstat(pointer)?.isFile()) { budget.mark(wt); return; }
			const nextWt = rebase(wt, from, to), nextAdmin = rebase(admin, from, to);
			const style = (was: string, base: string, next: string) => path.isAbsolute(was) ? next : path.relative(base, next);
			const nextGitfile = match[1] + style(match[2], nextWt, nextAdmin) + (match[3] ?? "");
			const nextPointer = style(peer[1], nextAdmin, path.join(nextWt, ".git")) + (peer[2] ?? "");
			const change: WorktreeChange = { id, kind: "worktree", path: wt, identity: wtIdentity, target: [], expected: [], desired: [] };
			if (nextGitfile !== gitfileText) {
				change.target.push({ path: gitfile, parent: wtIdentity, slot: "gitfile" }); change.expected.push(gitfileText!); change.desired.push(nextGitfile);
			}
			if (nextPointer !== pointerText) {
				change.target.push({ path: pointer, parent: adminIdentity, slot: "gitdir" }); change.expected.push(pointerText!); change.desired.push(nextPointer);
			}
			if (change.target.length) changes.set(id, change);
		} catch { budget.unread(wt); }
	}
	for (const repo of repos) {
		if (!budget.left) { budget.expire(repo); break; }
		try {
			// A checkout in the source can point to a repository outside every search root.
			if (lstat(path.join(repo, ".git"))?.isFile()) add(repo);
			const common = git(["rev-parse", "--path-format=absolute", "--git-common-dir"], budget.left, repo);
			if (common.status !== 0) { budget.mark(repo); continue; }
			const owner = canonicalPath(common.stdout.replace(/\n$/, ""));
			if (owners.has(owner)) continue;
			owners.add(owner);
			const records = path.join(owner, "worktrees");
			if (!lstat(records)) continue;
			for (const entry of fs.readdirSync(records, { withFileTypes: true })) {
				if (!budget.left) { budget.expire(records); break; }
				if (!entry.isDirectory()) continue;
				const admin = path.join(records, entry.name), pointer = text(path.join(admin, "gitdir"));
				const match = pointer?.match(/^([^\r\n]+)(?:\r?\n)?$/);
				if (!match) { budget.mark(admin); continue; }
				const gitfile = gitPath(match[1], admin);
				if (path.basename(gitfile) !== ".git") { budget.mark(admin); continue; }
				add(path.dirname(gitfile), admin);
			}
			if (!budget.left) { budget.expire(repo); break; }
			const listed = git(["worktree", "list", "--porcelain", "-z"], budget.left, repo);
			if (listed.status !== 0) { budget.mark(repo); continue; }
			for (const entry of listed.stdout.split("\0")) {
				if (!budget.left) { budget.expire(repo); break; }
				if (entry.startsWith("worktree ")) add(canonicalPath(entry.slice(9)));
			}
		} catch { budget.unread(repo); }
	}
	return [...changes.values()];
}

/** Whether a worktree that is not the planned folder still needs its repair: a file names the old repository, or a
 * checkout that is away (an unmounted volume) has a record and can come back. After `git worktree remove`, also when
 * another checkout took its path, neither is left. */
function namesOldRepository(change: WorktreeChange, at: (file: string) => string) {
	const slot = change.target.findIndex(file => file.slot === "gitfile");
	// Only the repository's record names the old checkout, and removal takes the record with it.
	if (slot < 0) return lstat(at(change.target[0].path)) !== undefined;
	const gitfile = at(change.target[slot].path), actual = text(gitfile);
	if (actual === change.expected[slot]) return true;
	const admin = gitPath(change.desired[slot].replace(/^gitdir: */, "").replace(/\r?\n$/, ""), path.dirname(gitfile));
	return actual === null && lstat(admin) !== undefined;
}

/** The place that a worktree pointer names: `git worktree repair` writes the same place in other words than the plan. */
function pointed(value: string, file: string, slot: WorktreeFile["slot"]) {
	const match = value.match(slot === "gitfile" ? /^gitdir: *([^\r\n]+)(?:\r?\n)?$/ : /^([^\r\n]+)(?:\r?\n)?$/);
	return match && gitPath(match[1], path.dirname(file));
}

export function applyWorktree(change: WorktreeChange, at: (file: string) => string, effect: (id: string, fn: () => void) => void) {
	const wt = at(change.path);
	// A removed worktree leaves nothing to repair. A refusal here would keep the move, and its denies, open for ever.
	if (!sameIdentity(dirIdentity(wt), change.identity) && !namesOldRepository(change, at)) return;
	if (canonicalPath(wt) !== wt || !sameIdentity(dirIdentity(wt), change.identity)) throw new Error(`${wt} is not the planned worktree`);
	const operands = change.target.map(({ path: file, parent, slot }, i) => {
		file = at(file);
		requireParent(file, parent);
		requireRegular(file);
		const actual = fs.readFileSync(file, "utf8");
		const repaired = actual === change.desired[i] || pointed(actual, file, slot) === pointed(change.desired[i], file, slot);
		if (!repaired && actual !== change.expected[i]) throw new Error(`${file} has a different Git pointer`);
		return { file, parent, i, slot, repaired };
	});
	// Git's repair command edits every sibling in one call. Repair only the checked pointers in this change.
	for (const { file, parent, i, slot, repaired } of operands) {
		if (repaired) continue;
		effect(`${change.id}:${slot}`, () => {
			requireParent(file, parent);
			requireRegular(file);
			if (fs.readFileSync(file, "utf8") !== change.expected[i]) throw new Error(`${file} changed during repair`);
			writeTextAtomic(file, change.desired[i]);
			syncFile(file);
			syncFile(path.dirname(file));
		});
	}
}

// A remote URL of `repo` as it must read after the move. A repository that
// moves keeps a relative URL to a place that moves with it, but one to a
// place outside the folder must name that place from the repository's new
// location.
function newRemote(raw: string, repo: string, from: string, to: string): string {
	let abs: string, fileUrl = false;
	if (/^file:\/\//i.test(raw)) {
		try { abs = fileURLToPath(raw); fileUrl = true; } catch { return raw; }
	} else {
		if (!path.isAbsolute(raw) && raw.includes(":")) return raw;
		if (raw.startsWith("~") && !raw.startsWith("~/")) return raw;
		abs = raw.startsWith("~/") ? envPath(raw) : path.resolve(repo, raw);
	}
	const canonical = isUnder(abs, from) ? abs : canonicalPath(abs);
	const relativeUrl = !fileUrl && !path.isAbsolute(raw) && !raw.startsWith("~/");
	const inside = isUnder(canonical, from), moves = isUnder(repo, from);
	if (!inside && (!relativeUrl || !moves)) return raw;
	const next = inside ? rebase(canonical, from, to) : canonical, nextRepo = rebase(repo, from, to);
	// A relative URL that still reaches its target from the repository's new
	// place keeps its spelling; `../app/bare.git` from the moved folder itself
	// spells the old folder's name and does not.
	if (relativeUrl && path.resolve(nextRepo, raw) === next) return raw;
	if (fileUrl) return pathToFileURL(next).href;
	if (path.isAbsolute(raw)) return next;
	if (raw.startsWith("~/")) return isUnder(next, home()) ? `~/${path.relative(home(), next)}` : next;
	const relative = path.relative(nextRepo, next) || ".";
	return raw.startsWith("./") && !relative.startsWith(".") ? `./${relative}` : relative;
}

// The Git folder of what looks like an ordinary repository of this user, found
// without a Git call: a plan asks for each known project inside one time
// limit. Null for a linked worktree, a submodule, a bare repository or another
// owner's, where Git decides. Git can still refuse to open it.
function plainGitDir(repo: string): string | null {
	const dir = path.join(repo, ".git"), uid = process.getuid?.();
	try {
		if (uid === undefined || canonicalPath(repo) !== repo) return null;
		const at = lstat(dir), top = lstat(repo);
		if (!at?.isDirectory() || at.uid !== BigInt(uid) || top?.uid !== BigInt(uid)) return null;
		if (lstat(path.join(dir, "commondir"))) return null;
		for (const name of ["objects", "refs"]) {
			if (!lstat(path.join(dir, name))?.isDirectory()) return null;
			// As Git does: without this access it takes a repository above for this one.
			fs.accessSync(path.join(dir, name), fs.constants.X_OK);
		}
		const head = path.join(dir, "HEAD");
		if (!lstat(head)?.isFile() || !/^(ref: refs\/\S+|[0-9a-f]{40}|[0-9a-f]{64})\n?$/.test(text(head) ?? "")) return null;
		return dir;
	} catch { return null; }
}

export function remoteFindings(repos: string[], from: string, to: string, budget: Budget) {
	const changes: RemoteChange[] = [], manual = new Map<string, Manual>(), seen = new Set<string>();
	const sharedFiles = new Set<string>(), manualTargets = new Set<string>();
	function leaveRemote(repo: string, key: string, origin: string, originPath: string | null, name: string, dir: string) {
		const id = `remote_config:${repo}:${key}:${originPath ?? origin}`;
		if (originPath) manualTargets.add(`${originPath}\0${key}`);
		manual.set(id, { id, kind: "remote_config", file: originPath ?? repo,
			todo: `Change the ${dir} URL of ${name} in its Git config`,
			why: `This included or shared Git config names ${from}`,
			evidence: originPath ? evidence(originPath) : undefined });
	}
	const readEnv = { ...gitEnv, GIT_CONFIG_COUNT: process.env.GIT_CONFIG_COUNT, GIT_CONFIG_PARAMETERS: process.env.GIT_CONFIG_PARAMETERS };
	// The common Git folder as Git names it; null when there is none, or when
	// Git cannot tell (then the search is incomplete).
	function askCommonDir(repo: string): string | null {
		const found = git(["rev-parse", "--path-format=absolute", "--git-common-dir"], budget.left, repo);
		if (found.status === 0) return found.stdout.replace(/\n$/, "");
		if (found.error || !found.stderr.includes("not a git repository")) budget.mark(repo);
		return null;
	}
	for (const repo of repos) {
		try {
			if (!lstat(repo)?.isDirectory()) continue;
		} catch { budget.unread(repo); continue; }
		if (!budget.left) { budget.mark(repo); continue; }
		const plain = plainGitDir(repo), common = plain ?? askCommonDir(repo);
		if (common === null) continue;
		const entry = path.join(common, "config");
		const file = canonicalPath(entry), parent = dirIdentity(path.dirname(file)), cfg = lstat(entry);
		const own = (common === path.join(repo, ".git") || common === repo) && cfg?.isFile() && cfg.nlink === 1n &&
			!lstat(path.join(common, "worktrees"))?.isDirectory();
		if (!budget.left) { budget.mark(repo); continue; }
		const r = run(["git", "config", "--includes", "--show-origin", "--show-scope", "-z", "--get-regexp", "^(remote\\..*\\.(url|pushurl)|core\\.repositoryformatversion)$"],
			budget.left, { cwd: repo, env: readEnv });
		if (r.status !== 0 && r.status !== 1) { budget.mark(repo); continue; }
		const config = new Map<string, string[]>(), fields = r.stdout.split("\0");
		// `git config` leaves out the local file of a repository that Git does
		// not open, with status 1, the status of no match. Its format version,
		// read from that file, proves that Git opened it; else ask as for others.
		const opened = fields.some((field, i) => i % 3 === 2 && field.startsWith("core.repositoryformatversion\n") &&
			fields[i - 2] === "local" && fields[i - 1].startsWith("file:") && path.resolve(repo, fields[i - 1].slice(5)) === entry);
		if (plain !== null && !opened && askCommonDir(repo) === null) continue;
		for (let i = 0; i + 2 < fields.length; i += 3) {
			if (!budget.left) { budget.mark(repo); break; }
			const [scope, origin, field] = fields.slice(i, i + 3);
			const split = field.indexOf("\n");
			if (split < 0) continue;
			const key = field.slice(0, split), value = field.slice(split + 1), match = key.match(/^remote\.(.+)\.(url|pushurl)$/s);
			if (!match) continue;
			const [, name, fieldName] = match, dir = fieldName === "url" ? "fetch" : "push";
			const originPath = origin.startsWith("file:") ? path.resolve(repo, origin.slice(5)) : null;
			if (own && scope === "local" && originPath === entry) {
				const values = config.get(key) ?? [];
				values.push(value);
				config.set(key, values);
			} else {
				const originFile = originPath ? canonicalPath(originPath) : null;
				if (originFile) sharedFiles.add(originFile);
				if (newRemote(value, repo, from, to) !== value) leaveRemote(repo, key, origin, originFile, name, dir);
			}
		}
		if (!parent) continue;
		for (const [key, expected] of config) {
			const target = `${file}\0${key}`;
			if (seen.has(target)) continue;
			seen.add(target);
			const [, name, field] = key.match(/^remote\.(.+)\.(url|pushurl)$/s)!;
			const dir = field === "url" ? "fetch" : "push";
			const desired = expected.map(raw => newRemote(raw, repo, from, to));
			const first = expected.findIndex((old, i) => old !== desired[i]);
			if (first < 0) continue;
			changes.push({ id: `remote:${repo}:${name}:${dir}`, kind: "remote", repo, name, dir, target: { file, parent, key },
				expected, desired, old: expected[first], new: desired[first] });
		}
	}
	// A project's local config can also be included by another known project. Do not write it in either role.
	const privateChanges = changes.filter(change => {
		const { file, key } = change.target;
		if (!sharedFiles.has(file)) return true;
		if (!manualTargets.has(`${file}\0${key}`))
			leaveRemote(change.repo, key, "", file, change.name, change.dir);
		return false;
	});
	return { changes: privateChanges, manual: [...manual.values()] };
}

export function applyRemote(change: RemoteChange, at: (file: string) => string, execId: string, effect: (id: string, fn: () => void) => void) {
	const { parent, key } = change.target, file = at(change.target.file);
	requireParent(file, parent);
	const configStat = lstat(file);
	if (!configStat?.isFile() || configStat.nlink !== 1n) throw new Error(`${file} is no longer a private Git config`);
	// Git respects config.lock. The second name proves ownership if this executor dies while holding it.
	const lock = `${file}.lock`, token = `${file}.simul-${execId}.lock`;
	const abandoned = identity(lstat(token));
	if (abandoned) {
		requireRegular(token);
		if (text(token) !== execId) throw new Error(`${token} is not locked by this move`);
		if (sameIdentity(abandoned, identity(lstat(lock)))) fs.unlinkSync(lock);
		fs.unlinkSync(token);
	}
	fs.writeFileSync(token, execId, { flag: "wx", mode: 0o600, flush: true });
	const mine = identity(lstat(token));
	let temp: string | undefined;
	try {
		effect(`${change.id}:lock`, () => fs.linkSync(token, lock));
		requireRegular(file);
		if (lstat(file)?.nlink !== 1n) throw new Error(`${file} became a shared Git config`);
		const config = (file: string, ...args: string[]) => git(["config", "--file", file, "--no-includes", ...args], 1500);
		const r = config(file, "-z", "--get-all", "--", key);
		if (r.status !== 0 && r.status !== 1) throw new Error(r.stderr.trim() || `Cannot read ${key}`);
		const actual = r.stdout ? r.stdout.split("\0").slice(0, -1) : [];
		if (equal(actual, change.desired)) return;
		if (!equal(actual, change.expected)) throw new Error(`${key} in ${file} changed since the plan`);
		temp = path.join(path.dirname(file), `.simul-config-${randomUUID()}`);
		fs.copyFileSync(file, temp, fs.constants.COPYFILE_EXCL);
		const rm = config(temp, "--unset-all", "--", key);
		if (rm.status !== 0) throw new Error(rm.stderr.trim() || `Cannot change ${key}`);
		for (const value of change.desired) {
			const add = config(temp, "--add", "--", key, value);
			if (add.status !== 0) throw new Error(add.stderr.trim() || `Cannot change ${key}`);
		}
		requireParent(file, parent);
		syncFile(temp);
		effect(`${change.id}:publish`, () => {
			fs.renameSync(temp!, file);
			temp = undefined;
			syncFile(path.dirname(file));
		});
	} finally {
		if (temp) fs.rmSync(temp, { force: true });
		if (sameIdentity(mine, identity(lstat(lock)))) fs.unlinkSync(lock);
		fs.unlinkSync(token);
	}
}

/** Git pointers that name a place in the folder by its path and that no change repairs: borrowed objects, a separate Git
 * directory, and a locked worktree whose checkout is away. Rows only; after the move (`moved`) a row stays until fixed. */
export function pointerRows(repos: Iterable<string>, from: string, to: string, moved: boolean, budget: Budget): Manual[] {
	const rows: Manual[] = [], seen = new Set<string>();
	const moves = (file: string) => isUnder(file, from) || moved && isUnder(file, to);
	// What to change in a pointer that the move breaks. A relative pointer between two places that move together stays
	// right; one that leaves the folder is read from another place afterwards.
	// The text names the file where it is after the move: the row and the agent's brief show nothing else.
	const breaks = (pointer: string, line: string, base: string): string | null => {
		const where = rebase(pointer, from, to), inFolder = `Change ${from} to ${to} in ${where}`;
		const file = path.resolve(base, line), relative = !path.isAbsolute(line);
		if (isUnder(isUnder(file, from) ? file : canonicalPath(file), from)) return relative && moves(base) ? null : inFolder;
		if (!relative || !moves(base)) return null;
		// After the move, a pointer that reaches something was fixed.
		const was = path.resolve(rebase(base, to, from), line), next = rebase(base, from, to);
		if (moved ? lstat(file) : path.resolve(next, line) === was) return null;
		return `Change the relative path in ${where} so that, from ${next}, it reaches ${was}`;
	};
	const gitdirOf = (gitfile: string) => text(gitfile)?.match(/^gitdir: *([^\r\n]+)/)?.[1];
	const row = (file: string, proof: string, todo: string, why: string) =>
		rows.push({ id: `git_pointer:${rebase(file, to, from)}`, kind: "git_pointer", file, todo, why, evidence: evidence(proof) });
	for (const repo of repos) {
		if (!budget.left) { budget.expire(repo); break; }
		try {
			const dot = path.join(repo, ".git"), entry = lstat(dot);
			let gitdir = entry ? dot : repo;
			if (entry?.isFile()) {
				const line = gitdirOf(dot);
				if (line === undefined) continue;
				gitdir = path.resolve(repo, line);
				// A linked worktree has its own repair.
				const todo = breaks(dot, line, repo);
				if (todo && !lstat(path.join(gitdir, "commondir")))
					row(dot, dot, todo, "Its path to the Git directory is wrong after the move, so Git commands fail until then");
			}
			const link = text(path.join(gitdir, "commondir"))?.trim();
			const common = canonicalPath(link ? path.resolve(gitdir, link) : gitdir);
			if (seen.has(common)) continue;
			seen.add(common);
			const objects = path.join(common, "objects"), alternates = path.join(objects, "info", "alternates");
			let todo: string | null = null;
			for (const line of text(alternates)?.split("\n") ?? [])
				if (line && !line.startsWith("#") && (todo = breaks(alternates, line, objects))) break;
			if (todo) row(alternates, alternates, todo, "Git borrows objects through a path that the move breaks, so its commands fail until then");
			// The moved repository keeps its record, but an absent checkout cannot get the new address.
			const records = path.join(common, "worktrees");
			if (!moves(common) || !lstat(records)) continue;
			for (const record of fs.readdirSync(records)) {
				if (!budget.left) { budget.expire(records); break; }
				const admin = path.join(records, record), pointer = path.join(admin, "gitdir"), peer = text(pointer)?.trim();
				if (!peer || !lstat(path.join(admin, "locked"))) continue;
				const gitfile = path.resolve(admin, peer), checkout = path.dirname(gitfile);
				if (moves(checkout)) continue;
				const line = gitdirOf(gitfile);
				if (lstat(gitfile) && !(moved && line !== undefined && breaks(gitfile, line, checkout) !== null)) continue;
				row(checkout, pointer, `When it is there, run git worktree repair ${checkout} in ${moved ? repo : rebase(repo, from, to)}`,
					"This locked worktree is away, so the move cannot give it the new address of its repository");
			}
		} catch { budget.unread(repo); }
	}
	return rows;
}
