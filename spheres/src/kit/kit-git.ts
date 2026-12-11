import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { exists, hash, KitRefusal, real, refuse, stat, under } from "./engine/disk";
import { stepPaths } from "./engine/steps";
import { entries, journalPath, load, save, withJournal, type GitBlob, type Journal, type KitCommit, type SecretHit } from "./journal";
import { ruleSecrets } from "./rule-secrets";
import type { LocalState } from "./owners/index";

/** Git in the Kit folder (slice 9). Kit commits only what it wrote, from HEAD in a
 * temporary index, and never writes the user's working tree. See dev/kit/git-contract.md. */

const REMOTE = "origin";

export class GitRefusal extends KitRefusal {
	constructor(message: string, readonly detail: { secrets?: SecretHit[]; push?: { reason: string; detail: string } }, actions: string[] = []) {
		super(message, actions);
	}
}

/** Git ran but did not do what Kit asked. The message is Git's own, never file content. */
class GitFailed extends Error {}

/** The plaintext-secret scan, in the shape of slice 8's `scanBlobs` (`secrets.ts`).
 * When slice 8 lands, replace this function with its import; nothing else changes. */
export function scanBlobs(blobs: { path: string; text: string }[]): { path: string; line: number; category: string }[] {
	return blobs.flatMap(blob => ruleSecrets(blob.text).map(row => ({ path: blob.path, ...row })));
}

interface Run { code: number; out: string; bytes: Uint8Array; err: string }

function run(root: string, args: string[], options: { input?: string; index?: string } = {}): Run {
	const env: Record<string, string | undefined> = { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_OPTIONAL_LOCKS: "0" };
	for (const key of ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_PREFIX", "GIT_NAMESPACE"])
		delete env[key];
	if (options.index) env.GIT_INDEX_FILE = options.index;
	const p = Bun.spawnSync(["git", ...args], { cwd: root, env, stdin: options.input === undefined ? "ignore" : Buffer.from(options.input),
		stdout: "pipe", stderr: "pipe" });
	return { code: p.exitCode ?? 1, out: p.stdout.toString(), bytes: p.stdout, err: p.stderr.toString() };
}

/** Git's last fatal or error line, with any password in a URL removed. */
function brief(err: string) {
	const lines = err.split("\n").map(line => line.trim()).filter(Boolean);
	const fatal = lines.filter(line => /^(?:fatal|error):/.test(line)).at(-1) ?? lines.at(-1) ?? "Git failed";
	return scrub(fatal.replace(/^(?:fatal|error):\s*/, ""));
}

const scrub = (text: string) => text.replace(/([a-z][a-z0-9+.-]*:\/\/)[^/\s@]+@/gi, "$1");

function git(root: string, args: string[], options: { input?: string; index?: string } = {}) {
	const r = run(root, args, options);
	if (r.code !== 0) throw new GitFailed(brief(r.err));
	return r.out;
}

const reason = (error: unknown) => error instanceof GitFailed || error instanceof KitRefusal ? error.message
	: `Kit could not commit: ${error instanceof Error ? error.message : String(error)}`;

/** The Kit folder when it is the top of its own repository; Kit never commits to an enclosing one. */
export function kitRepo(ctx: LocalState): string | undefined {
	const root = ctx.kit;
	if (!stat(root)?.isDirectory() || !exists(path.join(root, ".git"))) return;
	const r = run(root, ["rev-parse", "--show-toplevel"]);
	return r.code === 0 && real(r.out.trim()) === real(root) ? root : undefined;
}

function requireRepo(ctx: LocalState) {
	return kitRepo(ctx) ?? refuse("The Kit folder has no Git history", "Start Git history");
}

const slash = (root: string, file: string) => path.relative(root, file).split(path.sep).join("/");

function headOf(root: string) {
	const r = run(root, ["rev-parse", "--verify", "-q", "HEAD^{commit}"]);
	return r.code === 0 ? r.out.trim() : undefined;
}

function branchOf(root: string) {
	const r = run(root, ["symbolic-ref", "-q", "--short", "HEAD"]);
	return r.code === 0 ? r.out.trim() : undefined;
}

function treeOf(root: string, commit: string | undefined) {
	const map = new Map<string, GitBlob>();
	if (!commit) return map;
	for (const row of git(root, ["ls-tree", "-r", "-z", "--full-tree", commit]).split("\0")) {
		const tab = row.indexOf("\t");
		if (tab < 0) continue;
		const [mode, type, oid] = row.slice(0, tab).split(" ");
		if (type === "blob") map.set(row.slice(tab + 1), { mode, oid });
	}
	return map;
}

const same = (a?: GitBlob | null, b?: GitBlob | null) => (a ?? undefined)?.oid === (b ?? undefined)?.oid && (a ?? undefined)?.mode === (b ?? undefined)?.mode;

function ignoredNames(root: string, names: string[]) {
	if (!names.length) return new Set<string>();
	const r = run(root, ["check-ignore", "-z", "--stdin"], { input: names.map(name => `${name}\0`).join("") });
	if (r.code > 1) throw new GitFailed(brief(r.err));
	return new Set(r.out.split("\0").filter(Boolean));
}

interface Found { mode: string; link?: string }

function walk(root: string, file: string, out: Map<string, Found>) {
	const info = fs.lstatSync(file, { throwIfNoEntry: false });
	if (!info || file === root || !under(file, root)) return;
	const name = slash(root, file);
	if (name.split("/").includes(".git") || name.includes("\n")) return;
	if (info.isSymbolicLink()) out.set(name, { mode: "120000", link: fs.readlinkSync(file) });
	else if (info.isFile()) out.set(name, { mode: info.mode & 0o111 ? "100755" : "100644" });
	else if (info.isDirectory()) for (const child of fs.readdirSync(file)) walk(root, path.join(file, child), out);
}

/** Blobs for the files under `names` (paths relative to the root), written to the object store when `keep`. */
function snapshot(root: string, names: string[], keep = true): Record<string, GitBlob> {
	const found = new Map<string, Found>();
	for (const name of names) walk(root, path.join(root, name), found);
	const ignored = ignoredNames(root, [...found.keys()]);
	const kept = [...found].filter(([name]) => !ignored.has(name));
	const files = kept.filter(([, entry]) => entry.mode !== "120000").map(([name]) => name);
	const write = keep ? ["-w"] : [];
	const oids = files.length ? git(root, ["hash-object", ...write, "--stdin-paths"], { input: files.join("\n") + "\n" }).trim().split("\n") : [];
	const out: Record<string, GitBlob> = {};
	files.forEach((name, i) => { out[name] = { mode: found.get(name)!.mode, oid: oids[i] }; });
	for (const [name, entry] of kept) {
		if (entry.mode === "120000") out[name] = { mode: entry.mode, oid: git(root, ["hash-object", ...write, "--stdin"], { input: entry.link }).trim() };
	}
	return out;
}

/** Changes from `base` to `next` carried onto `current`: a new entry, null to remove, undefined for none, false when they overlap. */
function forward(root: string, current: GitBlob | undefined, base: GitBlob | undefined, next: GitBlob | undefined): GitBlob | null | undefined | false {
	if (same(next, base) || same(current, next)) return undefined;
	if (same(current, base)) return next ?? null;
	if (!current || !base || !next || [current, base, next].some(blob => blob.mode === "120000")) return false;
	const r = run(root, ["merge-file", "--object-id", current.oid, base.oid, next.oid]);
	if (r.code !== 0) return false;
	return { mode: next.mode === base.mode ? current.mode : next.mode, oid: r.out.trim() };
}

interface Change { path: string; to: GitBlob | null }

function indexInfo(root: string, rows: Change[]) {
	const zero = "0".repeat(git(root, ["rev-parse", "--show-object-format"]).trim() === "sha256" ? 64 : 40);
	return rows.map(row => row.to ? `${row.to.mode} ${row.to.oid}\t${row.path}\0` : `0 ${zero}\t${row.path}\0`).join("");
}

function scanChanges(root: string, changes: Change[], commit?: string): SecretHit[] {
	const blobs: { path: string; text: string }[] = [];
	for (const change of changes) {
		if (!change.to || change.to.mode === "120000") continue;
		const blob = run(root, ["cat-file", "blob", change.to.oid]);
		if (blob.code !== 0) throw new GitFailed(brief(blob.err));
		if (!blob.bytes.includes(0)) blobs.push({ path: change.path, text: new TextDecoder("utf-8").decode(blob.bytes) });
	}
	return scanBlobs(blobs).map(hit => ({ path: hit.path, line: hit.line, category: hit.category, ...(commit && { commit }) }));
}

const secretMessage = (hits: SecretHit[]) =>
	`Plaintext secret in ${hits[0].path} line ${hits[0].line}${hits[0].commit ? ` (commit ${hits[0].commit})` : ""}${hits.length > 1 ? ` and ${hits.length - 1} more` : ""}`;

/** One commit on HEAD from a temporary index. The ref moves only if HEAD is still `head`. */
function commitChanges(root: string, head: string | undefined, changes: Change[], message: string): string | undefined {
	const gitDir = path.resolve(root, git(root, ["rev-parse", "--git-dir"]).trim());
	const index = path.join(gitDir, `kit-index-${randomUUID()}`);
	let tree: string;
	try {
		git(root, head ? ["read-tree", head] : ["read-tree", "--empty"], { index });
		git(root, ["update-index", "-z", "--index-info"], { index, input: indexInfo(root, changes) });
		tree = git(root, ["write-tree"], { index }).trim();
	} finally {
		fs.rmSync(index, { force: true });
		fs.rmSync(`${index}.lock`, { force: true });
	}
	if (head && tree === git(root, ["rev-parse", `${head}^{tree}`]).trim()) return undefined;
	const commit = git(root, ["commit-tree", tree, ...(head ? ["-p", head] : []), "-F", "-"], { input: message }).trim();
	const moved = run(root, ["update-ref", "-m", message.split("\n")[0], "HEAD", commit, head ?? ""]);
	if (moved.code !== 0 || headOf(root) !== commit)
		throw new GitFailed("Someone committed in the Kit folder at the same time; retry commits on top of it");
	return commit;
}

function readIndex(root: string, names: string[]) {
	const map = new Map<string, { mode: string; oid: string; stage: string }[]>();
	if (!names.length) return map;
	for (const row of git(root, ["ls-files", "-s", "-z", "--", ...names.map(name => `:(literal)${name}`)]).split("\0")) {
		const tab = row.indexOf("\t");
		if (tab < 0) continue;
		const [mode, oid, stage] = row.slice(0, tab).split(" "), name = row.slice(tab + 1);
		map.set(name, [...map.get(name) ?? [], { mode, oid, stage }]);
	}
	return map;
}

/** Bring the real index forward without staging the user's other work: an entry that matched the old
 * HEAD takes the new blob; a staged change gets Kit's change merged in, or stays and gets a notice. */
function reconcileIndex(root: string, old: Map<string, GitBlob>, changes: Change[], carry: boolean) {
	const notices: string[] = [], rows: Change[] = [];
	const index = readIndex(root, changes.map(change => change.path));
	for (const change of changes) {
		const found = index.get(change.path);
		if (found?.some(entry => entry.stage !== "0")) { notices.push(`${change.path}: a merge is in progress in the staging area; Kit left it as it was`); continue; }
		const staged = found?.[0], was = old.get(change.path), to = change.to ?? undefined;
		if (same(staged, to)) continue;
		if (!carry || same(staged, was)) { rows.push(change); continue; }
		const merged = staged && was && to ? forward(root, staged, was, to) : false;
		if (merged) rows.push({ path: change.path, to: merged });
		else notices.push(`${change.path}: your staged change was kept as it was; it does not include Kit's change`);
	}
	if (rows.length) {
		const r = run(root, ["update-index", "-z", "--index-info"], { input: indexInfo(root, rows) });
		if (r.code !== 0) notices.push(`Kit could not update the staging area: ${brief(r.err)}`);
	}
	return notices;
}

function commitMessage(j: Journal) {
	const op = j.plan.op.startsWith("undo-") ? `undo ${j.plan.op.slice(5)}` : j.plan.op;
	const names = [...new Set((j.plan.selection ?? []).map(item => item.name))];
	const what = names.length ? ` ${names.slice(0, 3).join(", ")}${names.length > 3 ? ` and ${names.length - 3} more` : ""}` : "";
	return `Kit: ${op}${what}\n\nKit-Operation: ${j.plan.id}\n`;
}

/** Before Apply writes: record the blobs of every file in the Kit folder the operation names. */
export function captureApply(ctx: LocalState, j: Journal) {
	if (j.git) return;
	const root = kitRepo(ctx);
	if (!root) return;
	// A step path through a linked parent still names the file Git sees.
	const names = [...new Set(j.plan.steps.flatMap(stepPaths).map(file => path.join(real(path.dirname(file)), path.basename(file)))
		.filter(file => file !== root && under(file, root)).map(file => slash(root, file)))];
	if (!names.length) return;
	try { j.git = { root, paths: names, before: snapshot(root, names), state: "applying" }; }
	catch (error) { j.git = { root, paths: names, before: {}, state: "not-committed", reason: `Kit could not read Git before Apply: ${reason(error)}` }; }
}

function buildCommit(j: Journal) {
	const record = j.git!, root = record.root, after = record.after!;
	delete record.reason; delete record.secrets; delete record.notices;
	if (!branchOf(root)) throw new GitFailed("HEAD is detached in the Kit folder; switch to a branch, then retry");
	const head = headOf(root), tree = treeOf(root, head);
	const changes: Change[] = [], overlap: string[] = [];
	for (const name of [...new Set([...Object.keys(record.before), ...Object.keys(after)])].sort()) {
		const next = forward(root, tree.get(name), record.before[name], after[name]);
		if (next === false) overlap.push(name);
		else if (next !== undefined) changes.push({ path: name, to: next });
	}
	if (overlap.length) throw new GitFailed(`Outside changes in ${overlap.join(", ")} overlap Kit's change; use Commit outside changes, then retry`);
	const secrets = scanChanges(root, changes);
	if (secrets.length) {
		record.secrets = secrets;
		throw new GitFailed(secretMessage(secrets));
	}
	const commit = changes.length ? commitChanges(root, head, changes, commitMessage(j)) : undefined;
	if (!commit) { record.state = "unchanged"; return; }
	const notices = reconcileIndex(root, tree, changes, true);
	if (notices.length) record.notices = notices;
	record.state = "committed";
	record.commit = commit;
}

function attempt(j: Journal) {
	const record = j.git!;
	try {
		record.after ??= snapshot(record.root, record.paths);
		buildCommit(j);
	} catch (error) {
		record.state = "not-committed";
		record.reason = reason(error);
	}
}

/** After Apply (or Undo) finishes: one commit. A failure leaves it "applied, not committed". Returns whether the journal changed. */
export function commitApply(j: Journal) {
	if (j.phase !== "done" || j.git?.state !== "applying") return false;
	attempt(j);
	return true;
}

export function gitView(record?: KitCommit) {
	if (!record) return undefined;
	const { state, commit, reason, secrets, notices } = record;
	return { state: state === "applying" ? "not-committed" : state, commit, reason, secrets, notices };
}

function pending(ctx: LocalState, root: string) {
	return [...entries(ctx)].filter(j => j.phase === "done" && j.git?.root === root && (j.git.state === "not-committed" || j.git.state === "applying"));
}

interface Outside { path: string; change: "added" | "changed" | "removed"; kit?: string; blob: GitBlob | null }

function outsideFiles(ctx: LocalState, root: string, keep: boolean) {
	const head = headOf(root), tree = treeOf(root, head);
	const names = new Set<string>();
	const status = git(root, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames", "--ignore-submodules=all"]);
	for (const row of status.split("\0")) if (row.length > 3) names.add(row.slice(3));
	const present = [...names].filter(name => !name.endsWith("/") && exists(path.join(root, name)));
	const now = snapshot(root, present, keep);
	const owners = pending(ctx, root);
	const files: Outside[] = [];
	for (const name of [...names].sort()) {
		if (name.endsWith("/")) continue;
		const blob = now[name] ?? null, was = tree.get(name);
		if (same(blob, was) || !blob && exists(path.join(root, name))) continue;
		const kit = owners.find(j => j.git!.paths.some(owned => name === owned || name.startsWith(`${owned}/`)))?.plan.id;
		files.push({ path: name, change: !blob ? "removed" : was ? "changed" : "added", ...(kit && { kit }), blob });
	}
	return { head, tree, files, token: hash(JSON.stringify([head ?? null, files])) };
}

function commitOutside(ctx: LocalState, token: string) {
	return withJournal(ctx, () => {
		const root = requireRepo(ctx);
		const { head, tree, files, token: now } = outsideFiles(ctx, root, true);
		if (now !== token) refuse("The outside changes changed: review them again", "Review again");
		if (!files.length) refuse("There are no outside changes to commit");
		if (!branchOf(root)) refuse("HEAD is detached in the Kit folder; switch to a branch first");
		const changes = files.map(file => ({ path: file.path, to: file.blob }));
		const secrets = scanChanges(root, changes);
		if (secrets.length) throw new GitRefusal(secretMessage(secrets), { secrets }, ["Open in editor", "Store as secret"]);
		let commit: string | undefined;
		try { commit = commitChanges(root, head, changes, `Kit: commit outside changes\n\n${files.map(file => `${file.change} ${file.path}`).join("\n")}\n`); }
		catch (error) { refuse(reason(error)); }
		if (!commit) refuse("There are no outside changes to commit");
		const notices = reconcileIndex(root, tree, changes, false);
		const settled: string[] = [];
		const next = treeOf(root, commit);
		for (const j of pending(ctx, root)) {
			const record = j.git!;
			if (!record.after) continue;
			const names = new Set([...Object.keys(record.before), ...Object.keys(record.after)]);
			if (![...names].every(name => same(record.after![name], record.before[name]) || same(next.get(name), record.after![name]))) continue;
			record.state = "committed";
			record.commit = commit;
			delete record.reason; delete record.secrets;
			save(journalPath(ctx, j.plan.id), j);
			settled.push(j.plan.id);
		}
		return { commit, files: files.map(({ blob: _blob, ...row }) => row), settled, ...(notices.length && { notices }) };
	});
}

function retryCommit(ctx: LocalState, id: string) {
	return withJournal(ctx, () => {
		const j = load(ctx, id), record = j.git;
		if (!record || (record.state !== "not-committed" && record.state !== "applying")) refuse(`Operation ${id} has no commit to retry`);
		if (j.phase === "undone") refuse("Undo replaced this change; there is nothing to commit");
		if (j.phase !== "done") refuse(`Operation ${id} is ${j.phase}; use kit recover`);
		if (kitRepo(ctx) !== record.root) refuse("The Kit folder no longer has this Git history");
		attempt(j);
		save(journalPath(ctx, id), j);
		if (record.state === "not-committed") throw new GitRefusal(record.reason ?? "Kit could not commit", { secrets: record.secrets }, ["Retry commit", "Commit outside changes"]);
		return j;
	});
}

function ignoreLines(ctx: LocalState, root: string) {
	const lines: string[] = [];
	// The host age key (slice 8) lives outside the Kit folder; ignore it if a layout puts it inside.
	const key = path.join(process.env.XDG_STATE_HOME || path.join(os.homedir(), ".local", "state"), "simul", "kit-age.txt");
	if (under(key, root)) lines.push(`/${slash(root, key)}`);
	if (under(ctx.shelf, root) && ctx.shelf !== root) lines.push(`/${slash(root, ctx.shelf)}/`);
	lines.push(".kit-*", ".DS_Store", "*~", "*.swp");
	return lines;
}

function init(ctx: LocalState) {
	return withJournal(ctx, () => {
		const root = ctx.kit;
		if (!stat(root)?.isDirectory()) refuse("Set up the Kit folder first", "Set up Kit folder");
		if (exists(path.join(root, ".git"))) refuse("The Kit folder already has Git");
		const warnings: string[] = [];
		const outer = run(root, ["rev-parse", "--show-toplevel"]);
		if (outer.code === 0) warnings.push(`The Kit folder is inside the Git repository at ${outer.out.trim()}; Kit commits only to its own`);
		const named = run(root, ["config", "--get", "init.defaultBranch"]).code === 0;
		git(root, ["init", "-q", ...(named ? [] : ["--initial-branch=main"])]);
		const ignored = ignoreLines(ctx, root), file = path.join(root, ".gitignore");
		const existing = exists(file) ? fs.readFileSync(file, "utf8") : "";
		const have = new Set(existing.split("\n").map(line => line.trim()));
		const missing = ignored.filter(line => !have.has(line));
		const header = existing ? "" : "# Kit: files that stay on this host. secrets.sops.yaml is ciphertext and stays in the history.\n";
		if (missing.length) fs.writeFileSync(file, `${existing}${existing && !existing.endsWith("\n") ? "\n" : ""}${header}${missing.join("\n")}\n`);
		let commit: string | undefined, failure: string | undefined;
		try {
			const blob = git(root, ["hash-object", "-w", "--", ".gitignore"]).trim();
			commit = commitChanges(root, undefined, [{ path: ".gitignore", to: { mode: "100644", oid: blob } }], "Kit: start the Kit folder history\n");
			if (commit) reconcileIndex(root, new Map(), [{ path: ".gitignore", to: { mode: "100644", oid: blob } }], false);
		} catch (error) { failure = reason(error); }
		return { repo: true, root, ignored, committed: !!commit, ...(commit && { commit }), ...(failure && { reason: failure }), warnings };
	});
}

function remoteUrl(root: string) {
	const r = run(root, ["remote", "get-url", REMOTE]);
	return r.code === 0 ? r.out.trim() : undefined;
}

function setRemote(ctx: LocalState, url: string | undefined) {
	const root = requireRepo(ctx);
	if (url === undefined) {
		if (remoteUrl(root) !== undefined) git(root, ["remote", "remove", REMOTE]);
		return { remote: null };
	}
	if (!url || url.startsWith("-") || url.trim() !== url || /[\0-\x1f\x7f]/.test(url)) refuse("Give a Git remote URL");
	git(root, remoteUrl(root) === undefined ? ["remote", "add", REMOTE, url] : ["remote", "set-url", REMOTE, url]);
	return { remote: { name: REMOTE, url: scrub(url) } };
}

function outgoingSecrets(root: string, head: string) {
	const hits: SecretHit[] = [], seen = new Set<string>();
	const commits = git(root, ["rev-list", "--reverse", head, "--not", `--remotes=${REMOTE}`]).split("\n").filter(Boolean);
	for (const commit of commits) {
		const fields = git(root, ["diff-tree", "-r", "-m", "-z", "--root", "--no-commit-id", "--no-renames", commit]).split("\0");
		const changes: Change[] = [];
		for (let i = 0; i + 1 < fields.length; i += 2) {
			const [, mode, , oid, status] = fields[i].split(" ");
			if (status === "D" || seen.has(oid) || !/^100(?:644|755)$/.test(mode)) continue;
			seen.add(oid);
			changes.push({ path: fields[i + 1], to: { mode, oid } });
		}
		hits.push(...scanChanges(root, changes, commit.slice(0, 7)));
	}
	return hits;
}

function pushReason(out: string, err: string) {
	for (const line of out.split("\n")) {
		if (!line.startsWith("!")) continue;
		const summary = line.split("\t")[2] ?? "";
		return /\((.+)\)\s*$/.exec(summary)?.[1] ?? summary.replace(/^\[|\]$/g, "");
	}
	if (/terminal prompts disabled|Authentication failed|could not read Username|Permission denied/i.test(err)) return "authentication failed";
	return brief(err);
}

function push(ctx: LocalState) {
	const root = requireRepo(ctx);
	const branch = branchOf(root) ?? refuse("HEAD is detached in the Kit folder; switch to a branch first");
	const url = remoteUrl(root) ?? refuse("Set a remote first", "Set remote");
	const head = headOf(root) ?? refuse("There is nothing to push yet");
	const secrets = outgoingSecrets(root, head);
	if (secrets.length) throw new GitRefusal(`${secretMessage(secrets)}; the push did not start`, { secrets }, ["Open in editor", "Store as secret"]);
	const r = run(root, ["push", "--porcelain", "--set-upstream", REMOTE, `HEAD:refs/heads/${branch}`]);
	if (r.code !== 0) {
		const why = pushReason(r.out, r.err);
		throw new GitRefusal(`The remote refused the push: ${why}`, { push: { reason: why, detail: scrub(r.err.trim()) } }, ["Open in Terminal"]);
	}
	return { pushed: true, remote: { name: REMOTE, url: scrub(url) }, branch, commit: head };
}

function status(ctx: LocalState) {
	const root = kitRepo(ctx), suggested = `https://forgejo.a private site/user/${path.basename(ctx.kit)}.git`;
	if (!root) {
		const outer = stat(ctx.kit)?.isDirectory() ? run(ctx.kit, ["rev-parse", "--show-toplevel"]) : undefined;
		return { repo: false, root: ctx.kit, ...(outer?.code === 0 && { inside: outer.out.trim() }), remote: null, suggested, pending: [], outside: 0 };
	}
	const head = headOf(root), branch = branchOf(root), url = remoteUrl(root);
	const ahead = url === undefined ? undefined : head ? Number(git(root, ["rev-list", "--count", head, "--not", `--remotes=${REMOTE}`]).trim()) : 0;
	return { repo: true, root, ...(branch && { branch }), ...(head && { head }), remote: url === undefined ? null : { name: REMOTE, url: scrub(url) }, suggested,
		...(ahead !== undefined && { ahead }),
		pending: pending(ctx, root).map(j => ({ id: j.plan.id, op: j.plan.op, reason: j.git!.reason ?? "Kit has not committed this operation yet", ...(j.git!.secrets && { secrets: j.git!.secrets }) })),
		outside: outsideFiles(ctx, root, false).files.length };
}

/** `kit git VERB …`. `show` renders an operation the way apply does. */
export function gitCommand(ctx: LocalState, args: string[], yes: boolean, show: (j: Journal) => object): object {
	const [verb, first, second, ...extra] = args;
	const confirm = () => { if (!yes) refuse(`Confirm kit git ${verb} with --yes`); };
	if (verb === "status" && !first) return status(ctx);
	if (verb === "init" && !first) { confirm(); return init(ctx); }
	if (verb === "retry" && first && !second) { confirm(); return show(retryCommit(ctx, first)); }
	if (verb === "outside" && !first) {
		const { head, files, token } = outsideFiles(ctx, requireRepo(ctx), false);
		return { ...(head && { head }), token, files: files.map(({ blob: _blob, ...row }) => row) };
	}
	if (verb === "outside" && first && !second) { confirm(); return commitOutside(ctx, first); }
	if (verb === "remote" && first === "set" && second !== undefined && !extra.length) { confirm(); return setRemote(ctx, second); }
	if (verb === "remote" && first === "remove" && second === undefined) { confirm(); return setRemote(ctx, undefined); }
	if (verb === "push" && !first) { confirm(); return push(ctx); }
	refuse("Use kit git status|init|retry PLAN_ID|outside [TOKEN]|remote set URL|remote remove|push");
}
