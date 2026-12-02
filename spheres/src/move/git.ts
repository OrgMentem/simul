import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { fileURLToPath, pathToFileURL } from "node:url";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { type Budget, type RemoteChange, type WorktreeChange, dirIdentity, equal, envPath, gitEnv, home, identity, lstat, rebase, requireParent, requireRegular, run, sameIdentity, syncFile, text } from "./common.ts";
import { writeTextAtomic } from "../write.ts";

function git(args: string[], ms: number, cwd?: string) { return run(["git", ...args], ms, { cwd, env: gitEnv }); }
const gitPath = (file: string, base: string) => canonicalPath(path.resolve(base, file));

export function worktreeChanges(repos: Iterable<string>, from: string, to: string, budget: Budget): WorktreeChange[] {
	const changes = new Map<string, WorktreeChange>();
	for (const repo of repos) {
		if (!budget.left) { budget.mark(repo); continue; }
		const r = git(["worktree", "list", "--porcelain", "-z"], budget.left, repo);
		if (r.status !== 0) { budget.mark(repo); continue; }
		for (const entry of r.stdout.split("\0")) {
			if (!budget.left) { budget.mark(repo); break; }
			if (!entry.startsWith("worktree ")) continue;
			const wt = canonicalPath(entry.slice(9)), id = `wt:${wt}`;
			if (changes.has(id)) continue;
			const gitfile = path.join(wt, ".git"), gitfileText = text(gitfile);
			const match = gitfileText?.match(/^(gitdir: *)([^\r\n]+)(\r?\n)?$/);
			if (!match) continue; // primary, bare, or a pruned worktree
			const admin = gitPath(match[2], wt);
			if (!isUnder(admin, from) && !isUnder(wt, from)) continue;
			if (!lstat(path.join(admin, "commondir"))?.isFile()) continue; // not a linked worktree
			const pointer = path.join(admin, "gitdir"), pointerText = text(pointer);
			const peer = pointerText?.match(/^([^\r\n]+)(\r?\n)?$/);
			if (!peer || gitPath(peer[1], admin) !== gitfile) { budget.mark(wt); continue; }
			const wtIdentity = dirIdentity(wt), adminIdentity = dirIdentity(admin);
			if (!wtIdentity || !adminIdentity || !lstat(gitfile)?.isFile() || !lstat(pointer)?.isFile()) { budget.mark(wt); continue; }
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
		}
	}
	return [...changes.values()];
}

export function applyWorktree(change: WorktreeChange, at: (file: string) => string, effect: (id: string, fn: () => void) => void) {
	const wt = at(change.path);
	if (canonicalPath(wt) !== wt || !sameIdentity(dirIdentity(wt), change.identity)) throw new Error(`${wt} is not the planned worktree`);
	const operands = change.target.map(({ path: file, parent, slot }, i) => {
		file = at(file);
		requireParent(file, parent);
		requireRegular(file);
		const actual = fs.readFileSync(file, "utf8");
		if (actual !== change.expected[i] && actual !== change.desired[i]) throw new Error(`${file} has a different Git pointer`);
		return { file, parent, i, slot };
	});
	// Git's repair command edits every sibling in one call. Repair only the checked pointers in this change.
	for (const { file, parent, i, slot } of operands) {
		const actual = fs.readFileSync(file, "utf8");
		if (actual === change.desired[i]) continue;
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
	if (!isUnder(canonical, from)) return raw;
	const next = rebase(canonical, from, to), nextRepo = rebase(repo, from, to);
	if (fileUrl) return pathToFileURL(next).href;
	if (path.isAbsolute(raw)) return next;
	if (raw.startsWith("~/")) return isUnder(next, home()) ? `~/${path.relative(home(), next)}` : next;
	const relative = path.relative(nextRepo, next) || ".";
	return raw.startsWith("./") && !relative.startsWith(".") ? `./${relative}` : relative;
}

export function remoteChanges(projects: string[], from: string, to: string, budget: Budget): RemoteChange[] {
	const seen = new Set<string>(), out: RemoteChange[] = [];
	for (const repo of projects) {
		if (isUnder(repo, from)) continue;
		if (!budget.left) { budget.mark(repo); continue; }
		const found = git(["rev-parse", "--path-format=absolute", "--git-common-dir"], budget.left, repo);
		if (found.status !== 0) {
			if (found.error || !found.stderr.includes("not a git repository")) budget.mark(repo);
			continue;
		}
		const file = canonicalPath(path.join(found.stdout.replace(/\n$/, ""), "config"));
		if (seen.has(file)) continue;
		seen.add(file);
		const parent = dirIdentity(path.dirname(file));
		if (!parent || !lstat(file)?.isFile()) continue;
		const r = git(["config", "--file", file, "--no-includes", "-z", "--get-regexp", "^remote\\..*\\.(url|pushurl)$"], budget.left);
		if (r.status !== 0 && r.status !== 1) { budget.mark(repo); continue; }
		const config = new Map<string, string[]>();
		for (const field of r.stdout.split("\0")) {
			const split = field.indexOf("\n");
			if (split < 0) continue;
			const key = field.slice(0, split), urls = config.get(key) ?? [];
			urls.push(field.slice(split + 1));
			config.set(key, urls);
		}
		for (const [key, expected] of config) {
			const match = key.match(/^remote\.(.+)\.(url|pushurl)$/s);
			if (!match) continue;
			const [, name, field] = match, dir = field === "url" ? "fetch" : "push";
			const desired = expected.map(raw => newRemote(raw, repo, from, to));
			const first = expected.findIndex((old, i) => old !== desired[i]);
			if (first < 0) continue;
			out.push({ id: `remote:${repo}:${name}:${dir}`, kind: "remote", repo, name, dir, target: { file, parent, key },
				expected, desired, old: expected[first], new: desired[first] });
		}
	}
	return out;
}

export function applyRemote(change: RemoteChange, at: (file: string) => string, execId: string, effect: (id: string, fn: () => void) => void) {
	const { parent, key } = change.target, file = at(change.target.file);
	requireParent(file, parent);
	requireRegular(file);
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
