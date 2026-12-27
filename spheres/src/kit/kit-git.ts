import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { createHash, randomUUID } from "node:crypto";
import { deflateSync } from "node:zlib";
import { exchange, exists, hash, KitRefusal, real, refuse, renameNew, stat, under } from "./engine/disk";
import { document, get, set } from "./engine/fields";
import { stepPaths, type Step } from "./engine/steps";
import { checkpoint, entries, journalPath, load, save, withJournal, type GitBlob, type Journal, type KitCommit, type SecretHit } from "./journal";
import { mcpFindings, scanBlobs, secretFiles } from "./secrets";
import { authorize, type LocalState } from "./owners/index";
import { clearImages, destinationOf, dropImage, inodeOf, listImages, readFlag, safeIntent, saveImage, SNAPSHOT, withQueue, writeFlag, type ImageFile } from "./policy-image";
import { deliveredCopy } from "./kit-owner";
import { fieldKeys, mac } from "./secret-steps";
import { linkTarget } from "../paths";
import { withLock } from "../write";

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
// Publication succeeded, but only the original checkout may finish its index and snapshot.
class CheckoutMoved extends GitFailed {}

interface Run { code: number; out: string; bytes: Buffer; err: string }

/** A private object store: Kit writes blobs, trees and commits here and reads the repository's objects through an
 * alternate. Only objects of a commit that passed the secret scan reach the repository (see importObjects). */
interface Store { dir: string; repo: string }
/** A filter runs Git as its child and owns its exit status. */
interface Options { input?: string | Uint8Array; index?: string; objects?: Store; filter?: string[] }

function run(root: string, args: string[], options: Options = {}): Run {
	// Kit reads the real history: replacement refs and grafts never stand in for the commits that leave the repository.
	const env: Record<string, string | undefined> = { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_OPTIONAL_LOCKS: "0",
		GIT_NO_REPLACE_OBJECTS: "1", GIT_GRAFT_FILE: "/dev/null" };
	for (const key of ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_PREFIX", "GIT_NAMESPACE"])
		delete env[key];
	if (options.index) env.GIT_INDEX_FILE = options.index;
	if (options.objects) { env.GIT_OBJECT_DIRECTORY = options.objects.dir; env.GIT_ALTERNATE_OBJECT_DIRECTORIES = options.objects.repo; }
	// Git packs a blob over core.bigFileThreshold in the store, and importObjects copies loose objects only.
	const config = options.objects ? ["-c", "core.bigFileThreshold=2047m"] : [];
	// core.fsmonitor names a program in the repository's config, which reading the index would start.
	const command = ["git", "-c", "core.fsmonitor=false", ...config, ...args];
	const p = Bun.spawnSync(options.filter ? [...options.filter, ...command] : command, { cwd: root, env, stdin: options.input === undefined ? "ignore" : Buffer.from(options.input),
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

function git(root: string, args: string[], options: Options = {}) {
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
const gitPath = (root: string, name: string) => path.resolve(root, git(root, ["rev-parse", "--git-path", name]).trim());

function openStore(root: string, dir: string): Store {
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	return { dir, repo: gitPath(root, "objects") };
}

/** A store for one command, removed when it returns. Every caller holds the journal lock and none nests, so a store
 * already on disk is from a command that stopped: it can hold plaintext candidates, and Kit removes it first. */
function withStore<T>(ctx: LocalState, root: string, body: (store: Store) => T): T {
	fs.rmSync(path.join(ctx.dir, "git-objects"), { recursive: true, force: true });
	const dir = path.join(ctx.dir, "git-objects", `run-${randomUUID()}`);
	try { return body(openStore(root, dir)); }
	finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

// ---- Snapshot images ----
// A before-image can hold a value that the operation moves into secrets. Kit never leaves Git objects of a snapshot on
// disk: it keeps each image as one file sealed to this host's Kit key, and rebuilds the objects in a temporary store
// for the commit. Without a key (or when age fails), an image lives in this process alone: a retry in a later
// process refuses, and the user commits with Commit outside changes.

type Image = Map<string, Buffer>;
const held = new Map<string, Image>();
/** Operations whose every step ran in this process since Kit recorded `before`. Only these record `after`: after a
 * stop between any two steps, someone may have edited a file that an earlier step wrote, and no later step rewrites
 * it, so the live files no longer prove the operation's result. */
const unbroken = new Set<string>();

function hostRecipient(ctx: LocalState) {
	const key = secretFiles(ctx).key, info = stat(key);
	if (!info?.isFile() || Number(info.mode & 0o077n) || Number(info.uid) !== process.getuid!()) return;
	return /^# public key: (age1[0-9a-z]+)$/m.exec(fs.readFileSync(key, "utf8"))?.[1];
}

function age(args: string[], input: Buffer) {
	const p = Bun.spawnSync(["age", ...args], { stdin: input, stdout: "pipe", stderr: "pipe" });
	return p.exitCode === 0 ? Buffer.from(p.stdout) : undefined;
}

/** Contents of `oids` from `store`, read in one `cat-file --batch`. */
function readObjects(root: string, store: Store, oids: string[]): Image {
	const image: Image = new Map();
	const wanted = [...new Set(oids)];
	if (!wanted.length) return image;
	const r = run(root, ["cat-file", "--batch"], { input: wanted.join("\n") + "\n", objects: store });
	if (r.code !== 0) throw new GitFailed(brief(r.err));
	const out = Buffer.from(r.bytes);
	let at = 0;
	while (at < out.length) {
		const eol = out.indexOf(10, at);
		const [oid, type, size] = out.subarray(at, eol).toString().split(" ");
		if (type !== "blob") throw new GitFailed(`Kit could not read the snapshot of ${oid}`);
		image.set(oid, Buffer.from(out.subarray(eol + 1, eol + 1 + Number(size))));
		at = eol + 1 + Number(size) + 1;
	}
	return image;
}

/** Write one blob as a loose object into `store`; the object ID must match the recorded one. */
function writeBlob(store: Store, algorithm: string, oid: string, content: Buffer) {
	const body = Buffer.concat([Buffer.from(`blob ${content.length}\0`), content]);
	if (createHash(algorithm).update(body).digest("hex") !== oid) throw new GitFailed("Kit's snapshot does not match its record; use Commit outside changes");
	const file = path.join(store.dir, oid.slice(0, 2), oid.slice(2));
	if (exists(file)) return;
	fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
	fs.writeFileSync(file, deflateSync(body), { mode: 0o400 });
}

const imageKey = (j: Journal, side: "before" | "after") => `${j.plan.id}:${side}`;

/** The spheres file bytes of an Apply that runs in this process: `start` when Kit captured it, `base` before the first
 * step that can write it, `next` after the last such step. The after-image takes `next`, never a later read, so an
 * editor's change after Kit's write stays an outside change. */
const policyRun = new Map<string, { start: Buffer | null; base?: Buffer | null; next?: Buffer | null; broken?: true }>();

/** One file as Git stores it: its mode, and its bytes or its link target. */
interface Leaf { mode: string; bytes: Buffer }
/** What is at a path: its files by name relative to the root, and the digest `evidence` gives the same tree. */
interface Sample { files: Map<string, Leaf>; digest?: string }

/** The files of an Apply that runs in this process, followed from step to step. `base` is what Kit's steps found and
 * `now` what they left, so `base` to `now` is Kit's change alone and an editor's save at any point stays outside it.
 * `touched` names the files Kit wrote or removed: an outside change there that a later step then met cannot be told
 * from Kit's. `broken`: the bytes do not prove what a step did, and Kit does not commit the operation. */
interface Track { base: Map<string, Leaf>; now: Map<string, Leaf>; touched: Set<string>; policy: Buffer | null; rebased?: true; broken?: true }
const tracks = new Map<string, Track>();

const sameLeaf = (a?: Leaf, b?: Leaf) => a === b || !!a && !!b && a.mode === b.mode && a.bytes.equals(b.bytes);
const inside = (name: string, dir: string) => name === dir || name.startsWith(`${dir}/`);

function sampleTree(root: string, name: string): Sample {
	const files = new Map<string, Leaf>(), nodes: object[] = [];
	const visit = (file: string, inner: string) => {
		const info = fs.lstatSync(file, { throwIfNoEntry: false });
		if (!info) return;
		const mode = info.mode & 0o777;
		if (info.isDirectory()) {
			nodes.push({ name: inner, type: "dir", mode });
			for (const child of fs.readdirSync(file).sort()) if (child !== ".git") visit(path.join(file, child), path.join(inner, child));
			return;
		}
		const link = info.isSymbolicLink();
		if (!link && !info.isFile()) return;
		const bytes = link ? Buffer.from(fs.readlinkSync(file)) : fs.readFileSync(file), at = slash(root, file);
		nodes.push({ name: inner, type: link ? "link" : "file", mode, digest: hash(bytes) });
		if (!at.includes("\n")) files.set(at, { mode: link ? "120000" : mode & 0o111 ? "100755" : "100644", bytes });
	};
	visit(path.join(root, name), "");
	return { files, ...(nodes.length && { digest: hash(JSON.stringify(nodes)) }) };
}

function startTrack(root: string, names: string[], staged: string | undefined, policy: Buffer | null): Track {
	const now = new Map<string, Leaf>();
	for (const name of names) if (!names.some(other => other !== name && inside(name, other)))
		for (const [file, leaf] of sampleTree(root, name).files) now.set(file, leaf);
	// The staged generation is this operation's own write already.
	const touched = new Set(staged ? [...now.keys()].filter(name => inside(name, staged)) : []);
	return { base: new Map([...now].filter(([name]) => !touched.has(name))), now, touched, policy };
}

/** The paths whose files a step writes or removes. */
function writtenPaths(step: Step): string[] {
	switch (step.type) {
		case "patch": case "file": case "source-marker": case "link": case "secret-file": case "secret-ref": case "drop-copy": return [step.path];
		case "move": case "publish-bundle": case "hold-original": case "restore-original": return [step.from, step.to];
		case "retire": return [step.from];
		case "publish": case "stage-tree": return [step.to];
		case "backup": case "deploy": return [step.target];
		case "chez-add": case "chez-forget": return [step.source];
		default: return [];
	}
}

/** Whether `after` is `before` with only this step's field changed, as the step renders it. */
function onlySecretField(step: Extract<Step, { type: "secret-ref" }>, before: Buffer, after: Buffer) {
	const doc = document(before.toString("utf8"), "mcp"), keys = fieldKeys(step), side = step.after;
	const next = get(document(after.toString("utf8"), "mcp").data, keys);
	if (side.kind === "absent" ? next.present : typeof next.value !== "string" || (side.kind === "ref" ? next.value !== side.ref : mac(side.key, next.value) !== side.mac)) return false;
	const drop = side.kind === "absent" ? !side.container : !get(doc.data, keys.slice(0, 3)).present;
	set(doc.data, keys, next, drop ? [2] : undefined);
	return doc.render() === after.toString("utf8");
}

/** Carry one finished step into the track: `before` holds what was at its paths just before it ran, `ran` is the step
 * with what it recorded while it wrote. Each write must match bytes or a digest that the step itself proved. */
function follow(root: string, track: Track, step: Step, ran: Step, receipt: Step | null, before: Map<string, { name: string; sample: Sample }>) {
	const carry = (name: string, found: Map<string, Leaf>, left: Map<string, Leaf>) => {
		const known = [...track.now.keys()].filter(file => inside(file, name));
		for (const file of new Set([...known, ...found.keys()])) {
			const leaf = found.get(file);
			if (sameLeaf(track.now.get(file), leaf)) continue;
			if (track.touched.has(file)) { track.broken = true; return; }
			if (leaf) track.base.set(file, leaf);
			else track.base.delete(file);
			track.rebased = true;
		}
		for (const file of [...known, ...found.keys()]) { track.now.delete(file); track.touched.add(file); }
		for (const [file, leaf] of left) { track.now.set(file, leaf); track.touched.add(file); }
	};
	const removed = (file: string) => {
		const at = before.get(file);
		if (at) carry(at.name, at.sample.files, new Map());
	};
	const wrote = (file: string, proved: (after: Sample, leaf: Leaf | undefined) => boolean, found?: (leaf: Leaf) => Map<string, Leaf>) => {
		const at = before.get(file);
		if (!at) return;
		const after = sampleTree(root, at.name), leaf = after.files.get(at.name);
		if (after.digest === undefined || !proved(after, leaf)) { track.broken = true; return; }
		carry(at.name, found && leaf ? found(leaf) : at.sample.files, after.files);
	};
	const linked = (target: string) => (_: Sample, leaf: Leaf | undefined) => leaf?.mode === "120000" && leaf.bytes.toString() === target;
	const single = (file: string) => { const at = before.get(file); return at?.sample.files.get(at.name)?.bytes; };
	switch (step.type) {
		case "patch": {
			const staged = ran.type === "patch" ? ran.staged : undefined, at = before.get(step.path);
			if (!at) return;
			if (!staged) return removed(step.path);
			// The receipt keeps the text the patch replaced; a new spheres file records an empty one instead.
			const text = receipt?.type === "patch" ? receipt.exact?.text : undefined;
			const created = text === undefined || step.format === "policy" && at.sample.digest === undefined;
			return wrote(step.path, after => after.digest === staged.digest,
				leaf => new Map(created ? [] : [[at.name, { mode: leaf.mode, bytes: Buffer.from(text) }]]));
		}
		case "file": case "source-marker":
			return step.create ? wrote(step.path, (_, leaf) => leaf?.bytes.equals(Buffer.from(step.text)) === true) : removed(step.path);
		case "link": return step.create ? wrote(step.path, linked(step.target)) : removed(step.path);
		case "secret-file": {
			const old = single(step.path), next = step.after;
			if (before.has(step.path) && (old && hash(old)) !== step.before?.digest) { track.broken = true; return; }
			return next ? wrote(step.path, (_, leaf) => !!leaf && hash(leaf.bytes) === next.digest) : removed(step.path);
		}
		case "secret-ref": {
			const old = single(step.path);
			return wrote(step.path, (_, leaf) => !!old && !!leaf && onlySecretField(step, old, leaf.bytes));
		}
		case "move": removed(step.from); return wrote(step.to, after => after.digest === step.item.digest);
		case "publish-bundle":
			removed(step.from);
			return wrote(step.to, after => receipt?.type === "move" && after.digest === receipt.item.digest);
		case "hold-original":
			if (step.link === undefined) removed(step.from);
			else wrote(step.from, linked(step.link));
			return wrote(step.to, after => after.digest === step.item.digest);
		case "restore-original": {
			// Kit puts the kept original back by its inode, so it can hold a later edit.
			const kept = before.get(step.from)?.sample.digest;
			removed(step.from);
			return wrote(step.to, after => after.digest === step.item.digest || after.digest === kept);
		}
		case "retire": return removed(step.from);
		case "drop-copy": return removed(step.path);
		case "publish": case "stage-tree": return wrote(step.to, after => after.digest === step.item.digest);
		case "backup": return wrote(step.target, after => after.digest === step.item.digest);
		case "deploy": {
			const old = single(step.target), desired = receipt?.type === "deploy" ? receipt.before : undefined;
			return wrote(step.target, (_, leaf) => !!old && !!leaf && hash(leaf.bytes) === desired && [step.before, desired].includes(hash(old)));
		}
		case "chez-add": return wrote(step.source, after => receipt?.type === "chez-forget" && after.digest === receipt.manifest);
		case "chez-forget": return removed(step.source);
	}
}

/** Run one Apply step and follow the files it writes in the Kit folder. */
export function policyStep<T extends Step | null>(ctx: LocalState, j: Journal, step: Step, write: () => T): T {
	const run = () => policyWrite(ctx, j, step, write);
	const track = j.git?.state === "applying" ? tracks.get(j.plan.id) : undefined;
	if (!track || track.broken) return run();
	const root = j.git!.root, before = new Map<string, { name: string; sample: Sample }>();
	try {
		for (const file of writtenPaths(step)) {
			const at = gitName(file);
			if (at === root || !under(at, root)) continue;
			const name = slash(root, at);
			before.set(file, { name, sample: sampleTree(root, name) });
		}
	} catch { track.broken = true; }
	let receipt: T;
	try { receipt = run(); }
	catch (error) { track.broken = true; throw error; }
	if (!track.broken) try { follow(root, track, step, j.plan.steps[j.cursor], receipt, before); } catch { track.broken = true; }
	return receipt;
}

/** Run one Apply step; when it can write the spheres file, keep the bytes it found and left. A policy patch must leave
 * exactly the text its receipt names. */
function policyWrite<T>(ctx: LocalState, j: Journal, step: Step, write: () => T): T {
	const run = j.git?.policy && j.git.state === "applying" ? policyRun.get(j.plan.id) : undefined;
	// Without a policy run (history off, or an operation that never locks the policy) the policy link is never resolved.
	if (!run) return write();
	const policy = linkTarget(ctx.policy);
	const writes = step.type === "deploy" && linkTarget(step.target) === policy || step.type === "patch" && step.format === "policy"
		|| (step.type === "file" || step.type === "link") && step.path === ctx.policy;
	if (!writes) return write();
	const pre = livePolicy(ctx);
	const out = write();
	const post = livePolicy(ctx), receipt = out as { type?: string; path?: string; before?: string; exact?: { digest: string } } | null;
	if (run.base === undefined) run.base = pre;
	// The sample must be the bytes the step verified: a patch's candidate, or the source a deploy checked.
	const verified = receipt?.type === "patch" && receipt.path && linkTarget(receipt.path) === policy ? receipt.exact?.digest
		: receipt?.type === "deploy" ? receipt.before : undefined;
	if (verified !== undefined && (!post || hash(post) !== verified)) run.broken = true;
	run.next = post;
	return out;
}

/** Snapshot `files`, the bytes Kit's steps found or left, and keep the image: sealed, plain when no secret is in it, or
 * in this process only. With history on, `policy` is the spheres file side, read by the caller under the policy lock
 * this Apply holds. */
function captureImage(ctx: LocalState, j: Journal, side: "before" | "after", skip: Set<string>, files: Map<string, Leaf>, policy: Buffer | null) {
	const record = j.git!, root = record.root;
	return withStore(ctx, root, store => {
		if (record.policy) skip = new Set([...skip, SNAPSHOT]);
		const blobs = snapshot(root, record.paths, store, skip);
		const image = readObjects(root, store, Object.values(blobs).map(blob => blob.oid));
		// Git reads the live files in one call. A file that no longer holds the bytes in `files` is hashed from those.
		for (const name of Object.keys(blobs)) if (!files.has(name)) delete blobs[name];
		const skipped = [...skip];
		const other = [...files].filter(([name, leaf]) => {
			const blob = blobs[name];
			return !(blob && blob.mode === leaf.mode && image.get(blob.oid)?.equals(leaf.bytes))
				&& owns(record, name) && !skipped.some(dir => inside(name, dir));
		});
		const ignored = ignoredNames(root, other.map(([name]) => name).filter(name => !blobs[name]));
		for (const [name, { mode, bytes }] of other) {
			if (ignored.has(name)) continue;
			// The attributes of the path apply as they do to a file Git reads itself.
			blobs[name] = { mode, oid: git(root, ["hash-object", "-w", ...(mode === "120000" ? [] : [`--path=${name}`]), "--stdin"], { input: bytes, objects: store }).trim() };
		}
		const live = record.policy ? policy : null;
		if (live) blobs[SNAPSHOT] = { mode: "100644", oid: git(root, ["hash-object", "-w", "--stdin"], { input: live, objects: store }).trim() };
		const oids = new Set(Object.values(blobs).map(blob => blob.oid));
		for (const oid of image.keys()) if (!oids.has(oid)) image.delete(oid);
		for (const [oid, bytes] of readObjects(root, store, [...oids].filter(oid => !image.has(oid)))) image.set(oid, bytes);
		held.set(imageKey(j, side), image);
		const text = JSON.stringify(Object.fromEntries([...image].map(([oid, bytes]) => [oid, bytes.toString("base64")])));
		const dir = path.join(ctx.dir, "git-images");
		fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
		const recipient = hostRecipient(ctx);
		const sealed = recipient && age(["-r", recipient], Buffer.from(text));
		if (sealed) {
			const file = path.join(dir, `${j.plan.id}-${side}.age`);
			save(file, sealed.toString("base64"));
			(record.images ??= {})[side] = file;
		}
		return blobs;
	});
}

function loadImage(ctx: LocalState, j: Journal, side: "before" | "after"): Image | undefined {
	const kept = held.get(imageKey(j, side));
	if (kept) return kept;
	const file = j.git!.images?.[side];
	if (!file || !stat(file)?.isFile()) return;
	const open = age(["-d", "-i", secretFiles(ctx).key], Buffer.from(JSON.parse(fs.readFileSync(file, "utf8")) as string, "base64"));
	if (!open) return;
	const text = open.toString("utf8");
	return new Map(Object.entries(JSON.parse(text) as Record<string, string>).map(([oid, data]) => [oid, Buffer.from(data, "base64")]));
}

/** Rebuild the recorded images' objects in `store`. */
function restoreImages(ctx: LocalState, j: Journal, root: string, store: Store) {
	const algorithm = git(root, ["rev-parse", "--show-object-format"]).trim() === "sha256" ? "sha256" : "sha1";
	for (const side of ["before", "after"] as const) {
		const blobs = j.git![side]!, image = loadImage(ctx, j, side);
		if (!image) throw new GitFailed(`Kit no longer has its record of these files ${side} Apply; use Commit outside changes`);
		for (const blob of Object.values(blobs)) {
			const bytes = image.get(blob.oid);
			if (!bytes) throw new GitFailed(`Kit no longer has its record of these files ${side} Apply; use Commit outside changes`);
			writeBlob(store, algorithm, blob.oid, bytes);
		}
	}
}

function dropImages(j: Journal) {
	const record = j.git;
	if (!record) return;
	for (const side of ["before", "after"] as const) {
		held.delete(imageKey(j, side));
		const file = record.images?.[side];
		if (file) fs.rmSync(file, { force: true });
	}
	delete record.images;
}

/** Remove the images of operations that need no commit any more: committed, unchanged, undone or kept. The journal
 * keeps its `images` names; a missing file reads as no record. */
function sweepImages(ctx: LocalState) {
	for (const j of entries(ctx)) {
		const record = j.git;
		if (!record?.images) continue;
		if (j.phase === "undone" || j.phase === "kept" || record.state === "committed" || record.state === "unchanged")
			for (const file of Object.values(record.images)) if (file) fs.rmSync(file, { force: true });
	}
}

/** Copy the objects that `commit` adds over `old` from the private store into the repository. */
function importObjects(root: string, store: Store, commit: string, old: string | undefined) {
	const rows = git(root, ["rev-list", "--objects", commit, ...(old ? ["--not", old] : [])], { objects: store });
	for (const row of rows.split("\n")) {
		const oid = row.split(" ")[0];
		if (!oid) continue;
		const from = path.join(store.dir, oid.slice(0, 2), oid.slice(2)), to = path.join(store.repo, oid.slice(0, 2), oid.slice(2));
		if (!exists(from) || exists(to)) continue;
		fs.mkdirSync(path.dirname(to), { recursive: true });
		const temp = path.join(path.dirname(to), `tmp_kit_${randomUUID()}`);
		try { fs.copyFileSync(from, temp); fs.chmodSync(temp, 0o444); fs.renameSync(temp, to); }
		finally { fs.rmSync(temp, { force: true }); }
	}
}

function refValue(root: string, ref: string) {
	const r = run(root, ["rev-parse", "--verify", "-q", `${ref}^{commit}`]);
	return r.code === 0 ? r.out.trim() : undefined;
}

function headOf(root: string) {
	return refValue(root, "HEAD");
}

/** The full ref HEAD names, or undefined when HEAD is detached. */
function symbolicHead(root: string) {
	const r = run(root, ["symbolic-ref", "-q", "HEAD"]);
	return r.code === 0 ? r.out.trim() : undefined;
}

function branchOf(root: string) {
	return symbolicHead(root)?.replace(/^refs\/heads\//, "");
}

/** The branch Kit reviewed and its commit; the ref update compares both. */
interface Target { ref: string; old?: string }

function targetOf(root: string): Target {
	const ref = symbolicHead(root);
	if (!ref?.startsWith("refs/heads/")) throw new GitFailed("HEAD is detached in the Kit folder; switch to a branch, then retry");
	const old = refValue(root, ref);
	return { ref, ...(old && { old }) };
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

/** Files that stay on this host whatever the ignore rules say: the host key and the readable secret cache. */
function hostOnly(ctx: LocalState, root: string) {
	const files = secretFiles(ctx);
	return new Set([files.key, files.cache].filter(file => under(file, root)).map(file => slash(root, file)));
}

/** Paths an operation's cleanup removes after Done: never part of its result. */
function cleanupNames(root: string, j: Journal) {
	const out: string[] = [];
	for (const step of j.plan.steps) {
		if (step.type === "hold-folders") out.push(step.to);
		if (step.type === "retire") out.push(step.tomb, step.stage);
		if (step.type === "drop-copy" || step.type === "stage-tree" || step.type === "restore-original") out.push(step.stage);
	}
	return out.filter(file => under(file, root)).map(file => slash(root, file));
}

interface Found { mode: string; link?: string }

function walk(root: string, file: string, out: Map<string, Found>, skip: Set<string>) {
	const info = fs.lstatSync(file, { throwIfNoEntry: false });
	if (!info || file === root || !under(file, root)) return;
	const name = slash(root, file);
	if (name.split("/").includes(".git") || name.includes("\n") || skip.has(name)) return;
	if (info.isSymbolicLink()) out.set(name, { mode: "120000", link: fs.readlinkSync(file) });
	else if (info.isFile()) out.set(name, { mode: info.mode & 0o111 ? "100755" : "100644" });
	else if (info.isDirectory()) for (const child of fs.readdirSync(file)) walk(root, path.join(file, child), out, skip);
}

/** Blobs for the files under `names` (paths relative to the root). With a store, Kit writes them there and never to the
 * repository; without one it only hashes them. */
function snapshot(root: string, names: string[], store: Store | undefined, skip: Set<string>): Record<string, GitBlob> {
	const found = new Map<string, Found>();
	for (const name of names) walk(root, path.join(root, name), found, skip);
	const ignored = ignoredNames(root, [...found.keys()]);
	const kept = [...found].filter(([name]) => !ignored.has(name));
	const files = kept.filter(([, entry]) => entry.mode !== "120000").map(([name]) => name);
	const write = store ? ["-w"] : [];
	const oids = files.length ? git(root, ["hash-object", ...write, "--stdin-paths"], { input: files.join("\n") + "\n", objects: store }).trim().split("\n") : [];
	const out: Record<string, GitBlob> = {};
	files.forEach((name, i) => { out[name] = { mode: found.get(name)!.mode, oid: oids[i] }; });
	for (const [name, entry] of kept) {
		if (entry.mode === "120000") out[name] = { mode: entry.mode, oid: git(root, ["hash-object", ...write, "--stdin"], { input: entry.link, objects: store }).trim() };
	}
	return out;
}

/** Changes from `base` to `next` carried onto `current`: a new entry, null to remove, undefined for none, false when they overlap. */
function forward(root: string, current: GitBlob | undefined, base: GitBlob | undefined, next: GitBlob | undefined, objects?: Store): GitBlob | null | undefined | false {
	if (same(next, base) || same(current, next)) return undefined;
	if (same(current, base)) return next ?? null;
	if (!current || !base || !next || [current, base, next].some(blob => blob.mode === "120000")) return false;
	const r = run(root, ["merge-file", "--object-id", current.oid, base.oid, next.oid], { objects });
	if (r.code !== 0) return false;
	return { mode: next.mode === base.mode ? current.mode : next.mode, oid: r.out.trim() };
}

interface Change { path: string; to: GitBlob | null }

function indexInfo(root: string, rows: Change[]) {
	const zero = "0".repeat(git(root, ["rev-parse", "--show-object-format"]).trim() === "sha256" ? 64 : 40);
	return rows.map(row => row.to ? `${row.to.mode} ${row.to.oid}\t${row.path}\0` : `0 ${zero}\t${row.path}\0`).join("");
}

/** The secret scan over the blobs a commit or push adds. A current hit (no `commit`) on an MCP field also names that
 * field, so Move to secrets acts on exactly it. Fields that share a line make one hit, which names one of them;
 * the next scan names the next. */
function scanChanges(root: string, changes: Change[], objects?: Store, commit?: string): SecretHit[] {
	const blobs: { path: string; text: string }[] = [];
	for (const change of changes) {
		if (!change.to || change.to.mode === "120000") continue;
		const blob = run(root, ["cat-file", "blob", change.to.oid], { objects });
		if (blob.code !== 0) throw new GitFailed(brief(blob.err));
		// The snapshot is never binary: a NUL byte in it does not hide a token from the scan.
		if (change.path === SNAPSHOT || !blob.bytes.includes(0)) blobs.push({ path: change.path, text: new TextDecoder("utf-8").decode(blob.bytes) });
	}
	const fields = new Map<string, ReturnType<typeof mcpFindings>>();
	if (!commit) for (const blob of blobs) if (/\.json$/.test(blob.path)) fields.set(blob.path, mcpFindings(blob.path, blob.text).filter(row => row.server));
	return scanBlobs(blobs).map(hit => {
		const field = fields.get(hit.path)?.filter(row => row.line === hit.line && row.category === hit.category);
		const one = field?.[0];
		return { path: hit.path, line: hit.line, category: hit.category, ...(commit && { commit }), ...(one && { server: one.server, in: one.in, key: one.key }) };
	});
}

const secretMessage = (hits: SecretHit[]) =>
	`Plaintext secret in ${hits[0].path} line ${hits[0].line}${hits[0].commit ? ` (commit ${hits[0].commit})` : ""}${hits.length > 1 ? ` and ${hits.length - 1} more` : ""}`;

/** The branch that holds `commit` at its tip, or else the first branch that contains it. */
function landedOn(root: string, commit: string) {
	const tip = git(root, ["for-each-ref", "--format=%(refname)", `--points-at=${commit}`, "refs/heads/"]).split("\n").find(Boolean);
	return tip ?? git(root, ["for-each-ref", "--format=%(refname)", `--contains=${commit}`, "refs/heads/"]).split("\n").find(Boolean);
}

/** One commit on the reviewed branch from a temporary index, built in `store`. Kit imports its objects, lets `publish`
 * record it, then moves `target.ref`, and no other branch, only if it is still `target.old`. */
function commitChanges(root: string, target: Target, changes: Change[], message: string, store: Store, publish?: (commit: string) => void): string | undefined {
	const index = path.join(gitPath(root, "."), `kit-index-${randomUUID()}`);
	let tree: string;
	try {
		git(root, target.old ? ["read-tree", target.old] : ["read-tree", "--empty"], { index, objects: store });
		git(root, ["update-index", "-z", "--index-info"], { index, input: indexInfo(root, changes), objects: store });
		tree = git(root, ["write-tree"], { index, objects: store }).trim();
	} finally {
		fs.rmSync(index, { force: true });
		fs.rmSync(`${index}.lock`, { force: true });
	}
	if (target.old && tree === git(root, ["rev-parse", `${target.old}^{tree}`]).trim()) return undefined;
	const commit = git(root, ["commit-tree", tree, ...(target.old ? ["-p", target.old] : []), "-F", "-"], { input: message, objects: store }).trim();
	importObjects(root, store, commit, target.old);
	// Without the store: the branch never moves to a commit that lacks an object, which a file over 2 GiB would still be.
	if (run(root, ["rev-list", "--quiet", "--objects", commit, ...(target.old ? ["--not", target.old] : [])]).code !== 0)
		throw new GitFailed("Git did not put every file of this commit into the repository");
	publish?.(commit);
	if (symbolicHead(root) !== target.ref) throw new GitFailed("The Kit folder switched to another branch; retry commits on the branch it is on now");
	// Kit moves the reviewed branch by name, never HEAD: a checkout can switch HEAD to another branch at the same commit
	// after the check above, and Git would then move that one. Git cannot verify HEAD in the same transaction, so the
	// reviewed branch can still advance just after a checkout left it; `finish` then leaves the checkout alone.
	const moved = run(root, ["update-ref", "--no-deref", "-m", message.split("\n")[0], target.ref, commit, target.old ?? ""]);
	if (moved.code !== 0 || !landedOn(root, commit))
		throw new GitFailed("Someone committed in the Kit folder at the same time; retry commits on top of it");
	return commit;
}

function readIndex(root: string, names: string[], index: string) {
	const map = new Map<string, { mode: string; oid: string; stage: string }[]>();
	if (!names.length) return map;
	for (const row of git(root, ["ls-files", "-s", "-z", "--", ...names.map(name => `:(literal)${name}`)], { index }).split("\0")) {
		const tab = row.indexOf("\t");
		if (tab < 0) continue;
		const [mode, oid, stage] = row.slice(0, tab).split(" "), name = row.slice(tab + 1);
		map.set(name, [...map.get(name) ?? [], { mode, oid, stage }]);
	}
	return map;
}

/** Bring the real index forward without dropping the user's staged work: an entry that matched the old HEAD takes the
 * new blob; a staged change gets the commit's change merged in, or stays and gets a notice. Kit holds Git's index lock
 * from the read to the replacement, so a `git add` cannot fall between them. */
function finish(root: string, ref: string, commit: string, old: Map<string, GitBlob>, changes: Change[],
	options: { retry?: boolean; policy?: boolean; requireTip?: boolean; start?: () => void } = {}) {
	const notices: string[] = [], rows: Change[] = [];
	const file = gitPath(root, "index"), lock = `${file}.lock`;
	if (!lockIndex(lock)) {
		const busy = "Another Git command was using the staging area; Kit left it as it was, so it may still show Kit's change";
		if (options.retry || options.start) throw new GitFailed(busy);
		return [busy];
	}
	const temp = path.join(path.dirname(file), `kit-index-${randomUUID()}`);
	try {
		// A checkout takes this lock too. A different branch can point at the very same commit.
		const moved = () => {
			const notice = symbolicHead(root) !== ref
				? `The Kit folder is no longer on ${ref.replace(/^refs\/heads\//, "")}; Kit left the staging area as it was`
				: git(root, ["rev-parse", "--verify", ref]).trim() !== commit
					? "Later commits are on top of Kit's commit; Kit left the staging area as it was" : undefined;
			if (notice && (options.start || options.requireTip)) throw new CheckoutMoved(notice);
			return notice;
		};
		const before = moved();
		if (before) return [before];
		if (changes.length && exists(file)) fs.copyFileSync(file, temp);
		const index = readIndex(root, changes.map(change => change.path), temp);
		for (const change of changes) {
			const found = index.get(change.path);
			if (found?.some(entry => entry.stage !== "0")) { notices.push(`${change.path}: a merge is in progress in the staging area; Kit left it as it was`); continue; }
			const staged = found?.[0], was = old.get(change.path), to = change.to ?? undefined;
			if (same(staged, to)) continue;
			if (same(staged, was)) { rows.push(change); continue; }
			const merged = staged && was && to ? forward(root, staged, was, to) : false;
			if (merged) rows.push({ path: change.path, to: merged });
			else notices.push(`${change.path}: your staged change was kept as it was; it does not include the committed change`);
		}
		if (rows.length) {
			const r = run(root, ["update-index", "-z", "--index-info"], { input: indexInfo(root, rows), index: temp });
			if (r.code !== 0) {
				const failure = `Kit could not update the staging area: ${brief(r.err)}`;
				if (options.retry || options.start) throw new GitFailed(failure);
				notices.push(failure);
				rows.length = 0;
			}
		}
		const snapshot = options.policy && changes.find(change => change.path === SNAPSHOT);
		if (snapshot) {
			const bytes = (blob: GitBlob | null | undefined): Buffer | null => {
				if (!blob) return null;
				const r = run(root, ["cat-file", "blob", blob.oid]);
				if (r.code !== 0) throw new GitFailed(brief(r.err));
				return r.bytes;
			};
			const previous = bytes(old.get(SNAPSHOT)), next = bytes(snapshot.to);
			const allowed = [previous, next].filter((value): value is Buffer => value !== null);
			const changed = moved();
			if (changed) return [changed];
			checkReserved(root, SNAPSHOT, allowed);
			writeSnapshot(root, next, allowed);
		} else if (options.start || rows.length) {
			const changed = moved();
			if (changed) return [changed];
			options.start?.();
		}
		if (rows.length) fs.renameSync(temp, file);
	} finally {
		fs.rmSync(temp, { force: true });
		fs.rmSync(`${temp}.lock`, { force: true });
		fs.rmSync(lock, { force: true });
	}
	return notices;
}

// Start and Commit outside changes have neither an Apply journal nor a writer image. Keep the same publication
// receipt in the host journal until finish succeeds. Only the reviewed checkout at that exact tip can replay it.
const policyReceipt = (ctx: LocalState, root: string) => path.join(ctx.dir, `policy-publishing-${hash(root)}`);

function readReceipt(file: string): KitCommit["publishing"] {
	try { return JSON.parse(fs.readFileSync(file, "utf8")); }
	catch (error) { if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error; }
}

// A failed publication or a superseded tip needs no repair. A different checkout proves neither.
function stillTip(root: string, p: { ref: string; commit: string }) {
	const tip = run(root, ["show-ref", "--verify", "--hash", p.ref]);
	if (tip.code === 0) return tip.out.trim() === p.commit;
	if (run(root, ["show-ref", "--verify", "--quiet", p.ref]).code === 1) return false;
	throw new GitFailed(brief(tip.err));
}

function repairPolicy(ctx: LocalState, root: string) {
	const file = policyReceipt(ctx, root), p = readReceipt(file);
	if (!p) return;
	if (stillTip(root, p))
		finish(root, p.ref, p.commit, treeOf(root, p.old), p.changes, { retry: true, policy: true, requireTip: true });
	dropImage(file);
}

/** Take Git's index lock. Kit writes `kit:PID:nonce` into a private file first and links it to `index.lock`, which fails
 * when the lock exists: the lock never appears without its marker. A lock left by a Kit process that is gone can be
 * cleared; a live or unknown lock is never touched. Returns whether Kit holds the lock. */
function lockIndex(lock: string): boolean {
	const dir = path.dirname(lock);
	// Marked files that a stopped Kit left (every caller holds the journal lock, so none is in use).
	for (const name of fs.readdirSync(dir)) if (name.startsWith("kit-lock-")) fs.rmSync(path.join(dir, name), { force: true });
	const marked = path.join(dir, `kit-lock-${randomUUID()}`);
	fs.writeFileSync(marked, `kit:${process.pid}:${randomUUID()}\n`, { flag: "wx", mode: 0o644 });
	try {
		for (let tries = 0; tries < 2; tries++) {
			try { fs.linkSync(marked, lock); return true; }
			catch (error) {
				if ((error as NodeJS.ErrnoException).code !== "EEXIST" || tries) return false;
				let text: string;
				try { text = fs.readFileSync(lock, "utf8"); } catch { continue; }
				const pid = /^kit:(\d+):[0-9a-f-]+\n$/.exec(text)?.[1];
				if (!pid || alive(Number(pid))) return false;
				// Clear exactly that lock: it must still hold the same text.
				try { if (fs.readFileSync(lock, "utf8") !== text) return false; fs.unlinkSync(lock); } catch { continue; }
			}
		}
		return false;
	} finally { fs.rmSync(marked, { force: true }); }
}

function alive(pid: number) {
	try { process.kill(pid, 0); return true; }
	catch (error) { return (error as NodeJS.ErrnoException).code !== "ESRCH"; }
}

function commitMessage(j: Journal) {
	const restored = j.plan.restore && `restore spheres file from ${j.plan.restore.commit.slice(0, 7)}`;
	if (restored) return `Kit: ${j.plan.op.startsWith("undo-") ? `undo ${restored}` : restored}\n\nKit-Operation: ${j.plan.id}\n`;
	const op = j.plan.op.startsWith("undo-") ? `undo ${j.plan.op.slice(5)}` : j.plan.op;
	const names = [...new Set((j.plan.selection ?? []).map(item => item.name))];
	const what = names.length ? ` ${names.slice(0, 3).join(", ")}${names.length > 3 ? ` and ${names.length - 3} more` : ""}` : "";
	return `Kit: ${op}${what}\n\nKit-Operation: ${j.plan.id}\n`;
}

/** A path as Git sees it: through a linked parent, the file itself. */
const gitName = (file: string) => path.join(real(path.dirname(file)), path.basename(file));

/** The generation folder (relative to `root`) that a source draft staged for its Apply; never one an Undo names. */
function stagedGeneration(root: string, j: Journal) {
	const source = j.plan.source;
	if (!source?.generation || j.plan.op.startsWith("undo-")) return;
	const dir = gitName(path.join(source.bundle, "generations", source.generation));
	return under(dir, root) && dir !== root ? slash(root, dir) : undefined;
}

/** Commit the removal of folders Kit deleted on its own (old source generations): the files HEAD holds under them that
 * are gone. The caller holds the journal lock. A failure leaves the removal an outside change. */
export function commitRemoved(ctx: LocalState, folders: string[], message: string) {
	const root = kitRepo(ctx);
	if (!root || !symbolicHead(root)) return;
	const dirs = folders.map(gitName).filter(dir => dir !== root && under(dir, root)).map(dir => `${slash(root, dir)}/`);
	if (!dirs.length) return;
	try {
		const target = targetOf(root), tree = treeOf(root, target.old);
		const changes: Change[] = [...tree.keys()].filter(name => dirs.some(dir => name.startsWith(dir)) && !fs.lstatSync(path.join(root, name), { throwIfNoEntry: false }))
			.map(name => ({ path: name, to: null }));
		if (!changes.length) return;
		withStore(ctx, root, store => {
			const commit = commitChanges(root, target, changes, message, store);
			if (commit) finish(root, target.ref, commit, tree, changes);
		});
	} catch { /* Commit outside changes still offers it. */ }
}

/** Before Apply writes: record the blobs of every file in the Kit folder the operation names. */
export function captureApply(ctx: LocalState, j: Journal) {
	if (j.git) return;
	const root = kitRepo(ctx);
	if (!root) return;
	// A step path through a linked parent still names the file Git sees.
	const names = [...new Set(j.plan.steps.flatMap(stepPaths).map(gitName)
		.filter(file => file !== root && under(file, root)).map(file => slash(root, file)))];
	// A source draft stages its generation folder before Apply (lease included): it is this operation's write, so the
	// before record leaves it out and the commit adds it.
	const staged = stagedGeneration(root, j);
	if (staged && !names.includes(staged)) names.push(staged);
	// With spheres file history on, an Apply that writes the policy carries the new policy in its own commit. Earlier
	// recorded writes are published first, so the commit holds only this operation's change.
	const policy = historyOn(ctx, root) && (j.plan.access.some(entry => entry.use === "policy")
		|| j.plan.steps.some(step => (step.type === "file" || step.type === "link") && step.path === ctx.policy));
	let start: Buffer | null = null, base: Buffer | null = null, folded: string[] = [];
	if (policy) {
		try { withStore(ctx, root, store => sweep(ctx, root, store)); }
		catch { /* An unpublished write stays an outside row; this commit still holds only Kit's change. */ }
		if (!names.includes(SNAPSHOT)) names.push(SNAPSHOT);
		start = base = livePolicy(ctx);
		// Clean editor-only records on top of the committed snapshot fold into this commit: its base is that snapshot.
		const head = symbolicHead(root) && headOf(root);
		if (head) {
			const chain = policyChain(ctx, root, head);
			if (!chain.gap && !chain.busy && !chain.publish.length && chain.waiting.length
				&& chain.waiting.every(row => row.record.editorOnly && !row.record.secret && row.record.state !== "intent")) {
				base = snapshotAt(root, head);
				folded = chain.waiting.map(row => row.file);
			}
		}
	}
	if (!names.length) return;
	j.git = { root, paths: names, state: "applying", ...(policy && { policy: true as const }), ...(folded.length && { folded }) };
	try {
		const track = startTrack(root, names, staged, base);
		j.git.before = captureImage(ctx, j, "before", hostOnly(ctx, root), track.base, base);
		tracks.set(j.plan.id, track);
		if (policy) policyRun.set(j.plan.id, { start });
		unbroken.add(j.plan.id);
	}
	catch (error) {
		j.git.state = "not-committed";
		j.git.reason = `Kit could not read Git before Apply: ${reason(error)}`;
	}
}

/** Right after the last step's effect, before its receipt is saved: record the files the operation's steps left, so the
 * commit holds that result and never another program's edit. Only an operation whose steps all ran in this process records it
 * (a resumed last step does not call this at all); after any stop Kit cannot tell the result from a later edit, so
 * the operation stays applied, not committed. */
export function recordAfter(ctx: LocalState, j: Journal) {
	const record = j.git;
	if (!record || record.state !== "applying" || record.after || !record.before) return;
	const run = policyRun.get(j.plan.id);
	policyRun.delete(j.plan.id);
	const track = tracks.get(j.plan.id);
	tracks.delete(j.plan.id);
	if (!unbroken.has(j.plan.id)) {
		record.state = "not-committed";
		record.reason = "Apply stopped and finished later, so Kit cannot tell its result from a later edit; use Commit outside changes";
		return;
	}
	if (record.policy && (!run || run.broken || run.base !== undefined && (run.base && run.start ? !run.base.equals(run.start) : run.base !== run.start))) {
		record.state = "not-committed";
		record.reason = "The spheres file changed outside Kit during Apply, so Kit cannot tell its write from the other edit; use Commit outside changes";
		return;
	}
	if (!track || track.broken) {
		record.state = "not-committed";
		record.reason = "A file changed outside Kit during Apply, so Kit cannot tell its write from the other edit; use Commit outside changes";
		return;
	}
	try {
		const host = hostOnly(ctx, record.root);
		// A step replaced other bytes than Kit first recorded: the change starts from those.
		if (track.rebased) record.before = captureImage(ctx, j, "before", host, track.base, track.policy);
		record.after = captureImage(ctx, j, "after", new Set([...host, ...cleanupNames(record.root, j)]), track.now,
			run ? run.next !== undefined ? run.next : run.start : null);
	} catch (error) {
		record.state = "not-committed";
		record.reason = `Kit could not read Git after Apply: ${reason(error)}`;
	}
}

function buildCommit(ctx: LocalState, j: Journal, persist: () => void) {
	const record = j.git!, root = record.root;
	withStore(ctx, root, store => {
		restoreImages(ctx, j, root, store);
		buildFrom(j, store, persist);
	});
}

function buildFrom(j: Journal, store: Store, persist: () => void) {
	const record = j.git!, root = record.root, before = record.before!, after = record.after!;
	const target = targetOf(root), tree = treeOf(root, target.old);
	const changes: Change[] = [], overlap: string[] = [];
	for (const name of [...new Set([...Object.keys(before), ...Object.keys(after)])].sort()) {
		const next = forward(root, tree.get(name), before[name], after[name], store);
		if (next === false) overlap.push(name);
		else if (next !== undefined) changes.push({ path: name, to: next });
	}
	if (overlap.length) throw new GitFailed(`Outside changes in ${overlap.join(", ")} overlap Kit's change; use Commit outside changes, then retry`);
	const secrets = scanChanges(root, changes, store);
	if (secrets.length) {
		record.secrets = secrets;
		throw new GitFailed(secretMessage(secrets));
	}
	const commit = changes.length ? commitChanges(root, target, changes, commitMessage(j), store, id => {
		record.publishing = { ...target, commit: id, changes };
		persist();
	}) : undefined;
	if (!commit) { record.state = "unchanged"; return; }
	settle(record, commit, finish(root, target.ref, commit, tree, changes, { retry: true, policy: record.policy }));
}

function settle(record: KitCommit, commit: string, notices: string[]) {
	if (notices.length) record.notices = notices;
	record.state = "committed";
	record.commit = commit;
	delete record.publishing;
}

/** A commit Kit recorded before it moved the ref: report it when the ref has it, and finish the index work only
 * when the ref is still exactly that commit. The record of it stays until that work is done, so a retry after a
 * failure here does the work again. Returns whether it was published. */
function settlePublished(record: KitCommit) {
	const p = record.publishing!, root = record.root;
	if (!landedOn(root, p.commit)) { delete record.publishing; return false; }
	settle(record, p.commit, finish(root, p.ref, p.commit, treeOf(root, p.old), p.changes, { retry: true, policy: record.policy }));
	return true;
}

function attempt(ctx: LocalState, j: Journal) {
	const record = j.git!, persist = () => save(journalPath(ctx, j.plan.id), j);
	delete record.reason; delete record.secrets; delete record.notices;
	try {
		if (!(record.publishing && settlePublished(record))) {
			if (!record.before) throw new GitFailed("Kit has no record of these files before Apply; use Commit outside changes");
			if (!record.after) throw new GitFailed("Kit has no record of these files after Apply; use Commit outside changes");
			buildCommit(ctx, j, persist);
		}
	} catch (error) {
		record.state = "not-committed";
		record.reason = reason(error);
	}
	if (record.state === "committed" || record.state === "unchanged") dropImages(j);
	// The editor-only records this commit carries: settled only once the ref holds the commit.
	// An unchanged result that already equals HEAD's snapshot cancels them, so they settle without a commit.
	if (record.folded && (record.state === "committed" || record.state === "unchanged"
		&& same(treeOf(record.root, headOf(record.root)).get(SNAPSHOT), record.after?.[SNAPSHOT]))) {
		for (const file of record.folded) dropImage(file);
		delete record.folded;
	}
}

/** After Apply (or Undo) finishes: one commit. A failure leaves it "applied, not committed". Returns whether the journal changed. */
export function commitApply(ctx: LocalState, j: Journal) {
	if (j.phase !== "done" || j.git?.state !== "applying") return false;
	attempt(ctx, j);
	sweepImages(ctx);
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

/** `policy`: the spheres file row (slice 15), whose content is the live file, never the working-tree snapshot. */
/** `interrupted`: the ambiguous writer records approval discards; the token covers them, so another set needs a new review. */
interface Outside { path: string; change: "added" | "changed" | "removed"; kit?: string; blob: GitBlob | null; policy?: true; intent?: string; secret?: true;
	interrupted?: { id: string; after: string; intent: string }[]; discard?: string }

/** Whether the record's refusal names Commit outside changes as its way out. */
const needsReview = (reason: string | undefined) => reason?.includes("use Commit outside changes") === true;

/** Whether `name` is one of the record's files, or below one of its folders. */
const owns = (record: KitCommit, name: string) => record.paths.some(owned => name === owned || name.startsWith(`${owned}/`));

function outsideFiles(ctx: LocalState, root: string, store?: Store) {
	const head = headOf(root), tree = treeOf(root, head);
	const names = new Set<string>();
	const status = git(root, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames", "--ignore-submodules=all"]);
	for (const row of status.split("\0")) if (row.length > 3) names.add(row.slice(3));
	// With history on, Git's view of the snapshot (a checkout, a conflict) never makes a row; the live file does.
	const history = historyOn(ctx, root);
	if (history) names.delete(SNAPSHOT);
	const skip = hostOnly(ctx, root);
	// The generation an open source draft staged is Kit's own until its Apply commits it or Discard removes it.
	const drafts = [...entries(ctx)].filter(j => j.phase === "planned" && !j.closed).flatMap(j => stagedGeneration(root, j) ?? []);
	for (const name of names) if (drafts.some(dir => name.startsWith(`${dir}/`))) names.delete(name);
	const present = [...names].filter(name => !name.endsWith("/") && !skip.has(name) && exists(path.join(root, name)));
	const now = snapshot(root, present, store, skip);
	const owners = pending(ctx, root);
	const files: Outside[] = [];
	for (const name of [...names].sort()) {
		if (name.endsWith("/") || skip.has(name)) continue;
		const blob = now[name] ?? null, was = tree.get(name);
		if (same(blob, was) || !blob && exists(path.join(root, name))) continue;
		const kit = owners.find(j => owns(j.git!, name))?.plan.id;
		files.push({ path: name, change: !blob ? "removed" : was ? "changed" : "added", ...(kit && { kit }), blob });
	}
	// On a detached HEAD nothing can be committed; the row returns on a branch.
	const chain = history && symbolicHead(root) ? policyChain(ctx, root, head) : undefined;
	if (chain?.gap) {
		const live = chain.live, was = tree.get(SNAPSHOT);
		// A secret row never reaches the object store in the journal: Kit only hashes it, and commitOutside refuses it.
		const blob = live && { mode: "100644", oid: git(root, ["hash-object", ...(store && !chain.secret ? ["-w"] : []), "--stdin"], { input: live, objects: store }).trim() };
		const kit = owners.find(j => j.git!.policy)?.plan.id;
		const intent = [...chain.publish.flatMap(row => [...row.folded, row]), ...chain.waiting].filter(row => !row.record.editorOnly)
			.map(row => safeIntent(row.record.intent, row.record.writer)).join("; ");
		const interrupted = chain.ambiguous.map(row => ({ id: row.record.id ?? `seq-${row.record.seq}`, after: row.record.after, intent: safeIntent(row.record.intent, row.record.writer) }));
		files.push({ path: SNAPSHOT, change: !blob ? "removed" : was ? "changed" : "added", ...(kit && { kit }), blob, policy: true,
			...(intent && { intent }), ...(chain.secret && { secret: true }),
			...(interrupted.length && { interrupted, discard: `${interrupted.length} interrupted ${interrupted.length === 1 ? "write" : "writes"} will be discarded` }) });
		files.sort((a, b) => a.path < b.path ? -1 : a.path > b.path ? 1 : 0);
	}
	const ref = symbolicHead(root) ?? null;
	return { head, ref, tree, files, chain, token: hash(JSON.stringify([ref, head ?? null, files])) };
}

/** Whether nothing of the record is left to commit: none of its files shows in `view`. A record of the spheres file
 * also needs the live file in HEAD, as a detached HEAD or a writer at work shows no row for it. */
function nothingLeft(ctx: LocalState, root: string, view: { head: string | undefined; files: Outside[]; chain?: Chain }, record: KitCommit) {
	if (view.files.some(file => owns(record, file.path))) return false;
	if (!record.policy || !historyOn(ctx, root)) return true;
	const { chain, head } = view, saved = snapshotAt(root, head);
	return !!chain && !chain.busy && (chain.live && saved ? chain.live.equals(saved) : chain.live === saved);
}

function commitOutside(ctx: LocalState, token: string) {
	return withJournal(ctx, () => {
		const root = requireRepo(ctx);
		// With history off, confirmation never resolves or locks the spheres file.
		return withStore(ctx, root, store => {
			const confirm = () => {
				if (historyOn(ctx, root)) {
					try { repairPolicy(ctx, root); }
					catch (error) { refuse(reason(error), "Retry"); }
				}
				const { head, ref, tree, files, chain, token: now } = outsideFiles(ctx, root, store);
				if (now !== token) refuse("The outside changes changed: review them again", "Review again");
				if (!files.length) refuse("There are no outside changes to commit");
				if (files.some(file => file.policy && file.secret)) {
					// Its blob never reached the store: refuse from the live bytes, before any object of it exists.
					const hits: SecretHit[] = scanBlobs([{ path: SNAPSHOT, text: chain!.live!.toString("utf8") }]);
					throw new GitRefusal(secretMessage(hits), { secrets: hits }, ["Open in editor", "Store as secret"]);
				}
				if (!symbolicHead(root)) refuse("HEAD is detached in the Kit folder; switch to a branch first");
				// Kit's recorded spheres file writes before the outside edit get their own commits first; the outside edit
				// then needs a new review, with a new token and diff.
				if (chain?.gap && chain.publish.length) {
					sweep(ctx, root, store, { ref: ref!, old: head });
					refuse("Kit committed its recorded spheres file changes first: review the outside change again", "Review again");
				}
				// An earlier sweep may have moved HEAD without writing its snapshot. Finish it before a new
				// commit makes that receipt stale or drops the image that carries it.
				if (chain) {
					try { for (const row of chain.settled) repairImage(root, row); }
					catch (error) { refuse(reason(error), "Retry"); }
				}
				const changes = files.map(file => ({ path: file.path, to: file.blob }));
				const secrets = scanChanges(root, changes, store);
				if (secrets.length) throw new GitRefusal(secretMessage(secrets), { secrets }, ["Open in editor", "Store as secret"]);
				const target = targetOf(root);
				if (target.ref !== ref || target.old !== head) refuse("Someone committed in the Kit folder at the same time: review the outside changes again", "Review again");
				// A spheres file change made outside Kit is never Kit's: its commit says so, and names the writes Kit recorded after it.
				const policy = files.find(file => file.policy);
				const outsideEdit = policy && `outside edit${policy.intent ? ` and ${policy.intent}` : ""}`;
				const message = policy && files.length === 1 ? `Kit: spheres file: ${outsideEdit}\n`
					: `Kit: commit outside changes\n\n${files.map(file => `${file.change} ${file.path}${file.policy ? ` (${outsideEdit})` : ""}`).join("\n")}\n`;
				// Push scans blobs, not messages: a file name can hold a token too.
				if (scanBlobs([{ path: "message", text: message }]).length) refuse("A file name in the outside changes holds a plaintext secret", "Open in editor");
				let commit: string | undefined;
				const receipt = policy && policyReceipt(ctx, root);
				try {
					commit = commitChanges(root, target, changes, message, store,
						receipt ? id => save(receipt, { ...target, commit: id, changes }) : undefined);
				}
				catch (error) { refuse(reason(error)); }
				// An ambiguous record whose file already matches HEAD: approval accepts the live file, so the record goes.
				if (!commit && policy && files.length === 1 && chain?.ambiguous.length) {
					for (const { file } of chain.ambiguous) dropImage(file);
					return { files: files.map(({ blob: _blob, ...row }) => row), settled: [] };
				}
				if (!commit) refuse("There are no outside changes to commit");
				if (policy && chain) {
					for (const { file } of [...chain.settled, ...chain.publish.flatMap(row => [...row.folded, row]), ...chain.waiting, ...chain.ambiguous]) dropImage(file);
				}
				const settled: string[] = [];
				const next = treeOf(root, commit), left = outsideFiles(ctx, root, store);
				for (const j of pending(ctx, root)) {
					const record = j.git!, { before, after } = record;
					// The commit holds Kit's recorded result, or nothing of the operation is left to commit, and the record is
					// missing or the review listed one of its files. Only a listed file makes this commit the operation's.
					const listed = files.some(file => owns(record, file.path));
					const recorded = before && after && [...new Set([...Object.keys(before), ...Object.keys(after)])]
						.every(name => same(after[name], before[name]) || same(next.get(name), after[name]));
					if (!recorded && (before && after && !listed || !nothingLeft(ctx, root, left, record))) continue;
					record.state = listed ? "committed" : "unchanged";
					if (listed) record.commit = commit;
					delete record.reason; delete record.secrets;
					dropImages(j);
					save(journalPath(ctx, j.plan.id), j);
					settled.push(j.plan.id);
				}
				let notices: string[];
				try {
					notices = finish(root, target.ref, commit, tree, changes, { policy: !!policy, retry: !!policy, requireTip: !!policy });
					if (receipt) dropImage(receipt);
				} catch (error) {
					if (!(error instanceof CheckoutMoved)) refuse(reason(error), "Retry");
					notices = [error.message];
				}
				return { commit, files: files.map(({ blob: _blob, ...row }) => row), settled, ...(notices.length && { notices }) };
			};
			return historyOn(ctx, root) ? withQueue(ctx.dir, confirm) : confirm();
		});
	});
}

function retryCommit(ctx: LocalState, id: string) {
	return withJournal(ctx, () => {
		const j = load(ctx, id), record = j.git;
		if (!record || (record.state !== "not-committed" && record.state !== "applying")) refuse(`Operation ${id} has no commit to retry`);
		if (j.phase === "undone") {
			if (record.images) { dropImages(j); save(journalPath(ctx, id), j); }
			refuse("Undo replaced this change; there is nothing to commit");
		}
		if (j.phase !== "done") refuse(`Operation ${id} is ${j.phase}; use kit recover`);
		if (kitRepo(ctx) !== record.root) refuse("The Kit folder no longer has this Git history");
		attempt(ctx, j);
		// A record that only a review can settle, or that a secret blocked, with nothing left (someone committed its
		// files, or the secret went with the change): nothing to commit.
		if (record.state === "not-committed" && (needsReview(record.reason) || record.secrets) && nothingLeft(ctx, record.root, outsideFiles(ctx, record.root), record)) {
			record.state = "unchanged";
			delete record.reason; delete record.secrets;
			dropImages(j);
		}
		save(journalPath(ctx, id), j);
		if (record.state === "not-committed") throw new GitRefusal(record.reason ?? "Kit could not commit", { secrets: record.secrets }, ["Retry commit", "Commit outside changes"]);
		return j;
	});
}

/** A path as one literal Git ignore pattern anchored at the root. */
const literal = (name: string) => `/${name.replace(/[\\*?[\]!#]/g, "\\$&").replace(/ +$/, spaces => spaces.replace(/ /g, "\\ "))}`;

function ignoreLines(ctx: LocalState, root: string) {
	const lines: string[] = [];
	// The host age key and readable cache (slice 8) live outside the Kit folder; ignore them if a layout puts them inside.
	for (const name of hostOnly(ctx, root)) lines.push(literal(name));
	if (under(ctx.shelf, root) && ctx.shelf !== root) lines.push(`${literal(slash(root, ctx.shelf))}/`);
	lines.push(".kit-*", ".DS_Store", "*~", "*.swp");
	// The SOPS store is ciphertext and belongs in the history, whatever an earlier rule such as `*.yaml` says.
	const store = secretFiles(ctx).store;
	if (under(store, root)) lines.push(`!${literal(slash(root, store))}`);
	return lines;
}

/** Check the rules Git will apply: host-only files ignored, the SOPS store kept. */
function checkIgnores(ctx: LocalState, root: string) {
	const warnings: string[] = [];
	const shelf = under(ctx.shelf, root) && ctx.shelf !== root ? [slash(root, ctx.shelf)] : [];
	const hidden = [...hostOnly(ctx, root), ...shelf];
	const store = secretFiles(ctx).store, kept = under(store, root) ? [slash(root, store)] : [];
	const ignored = ignoredNames(root, [...hidden, ...kept]);
	for (const name of hidden) if (!ignored.has(name)) warnings.push(`.gitignore does not ignore ${name}; add the line ${literal(name)}`);
	for (const name of kept) if (ignored.has(name)) warnings.push(`.gitignore ignores ${name}, so its ciphertext stays out of the history; remove the rule that matches it`);
	return warnings;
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
		const info = fs.lstatSync(file, { throwIfNoEntry: false });
		// A link, a hard-linked file or another user's file belongs to someone else: Kit leaves it and says what to add.
		const owned = !info || info.isFile() && info.nlink === 1 && info.uid === process.getuid!();
		let candidate: string | undefined, failure: string | undefined, secrets: SecretHit[] | undefined;
		if (!owned) {
			failure = `.gitignore in the Kit folder ${info!.isSymbolicLink() ? "is a link to another file" : "belongs to another tool"}; Kit left it as it was. Add these lines where it comes from: ${ignored.join("  ")}`;
		} else {
			let existing = "";
			if (info) {
				const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
				try { existing = fs.readFileSync(fd, "utf8"); } finally { fs.closeSync(fd); }
			}
			const rules = existing.split("\n").map(line => line.trim()).filter(line => line && !line.startsWith("#"));
			const have = new Set(rules);
			// The SOPS store exception must be the last rule, or a later `*.yaml` would ignore the store again.
			const keep = ignored.find(line => line.startsWith("!"));
			const missing = ignored.filter(line => !have.has(line) || line === keep && rules.at(-1) !== keep);
			const header = existing ? "" : "# Kit: files that stay on this host. secrets.sops.yaml is ciphertext and stays in the history.\n";
			candidate = missing.length ? `${existing}${existing && !existing.endsWith("\n") ? "\n" : ""}${header}${missing.join("\n")}\n` : existing;
			if (missing.length) {
				const temp = path.join(root, `.kit-gitignore-${randomUUID()}`);
				try {
					const fd = fs.openSync(temp, "wx", info ? Number(info.mode) & 0o777 : 0o644);
					try { fs.writeFileSync(fd, candidate); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
					fs.renameSync(temp, file);
				} finally { fs.rmSync(temp, { force: true }); }
			}
			const hits = scanBlobs([{ path: ".gitignore", text: candidate }]);
			if (hits.length) {
				secrets = hits.map(hit => ({ path: hit.path, line: hit.line, category: hit.category }));
				failure = `${secretMessage(secrets)}; Kit did not commit .gitignore`;
				candidate = undefined;
			}
		}
		warnings.push(...checkIgnores(ctx, root));
		let commit: string | undefined;
		if (candidate !== undefined) {
			const text = candidate;
			try {
				commit = withStore(ctx, root, store => {
					const blob = git(root, ["hash-object", "-w", "--stdin"], { input: text, objects: store }).trim();
					const change = [{ path: ".gitignore", to: { mode: "100644", oid: blob } }], target = targetOf(root);
					const made = commitChanges(root, target, change, "Kit: start the Kit folder history\n", store);
					if (made) warnings.push(...finish(root, target.ref, made, new Map(), change));
					return made;
				});
			} catch (error) { failure = reason(error); }
		}
		// Start Git history turns on spheres file history for a tools-owned policy; other owners opt in with `policy start`.
		let policy: object | undefined;
		if (policyOwner(ctx) === "tools") {
			if (!commit) policy = { policy: policyView(ctx, root), reason: "Kit keeps spheres file history after the first commit; use Keep spheres file history then" };
			else try { policy = startHistory(ctx, root); }
			catch (error) {
				policy = { policy: policyView(ctx, root), reason: reason(error), ...(error instanceof GitRefusal && error.detail.secrets && { secrets: error.detail.secrets }) };
			}
		}
		return { repo: true, root, ignored, committed: !!commit, ...(commit && { commit }), ...(failure && { reason: failure }), ...(secrets && { secrets }), warnings,
			...(policy && { policy }) };
	});
}

function remoteUrl(root: string) {
	const r = run(root, ["remote", "get-url", REMOTE]);
	return r.code === 0 ? r.out.trim() : undefined;
}

const TRANSPORT = /^[a-z][a-z0-9+.-]*::/i;

/** A URL that carries a password or token: any user part in an HTTP(S) or FTP URL, a `user:password` part in any
 * other. A `transport::` prefix, Git's explicit helper form, is checked through. */
export function credentialUrl(url: string) {
	const m = /^([a-z][a-z0-9+.-]*):\/\/([^/?#]*)@/i.exec(url.replace(TRANSPORT, ""));
	return !!m && (/^(?:https?|ftps?)$/i.test(m[1]) || m[2].includes(":"));
}

/** A remote that names a host and a path, or a folder: `scheme://host/path` (`file:///path`), `[user@]host:path`,
 * or a path that starts with /, ./ or ../. Kit takes no `transport::` form: Git hands it to a helper program. */
export function completeRemote(url: string) {
	if (TRANSPORT.test(url)) return false;
	const m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#]*)(.*)$/is.exec(url);
	if (m) return m[2].startsWith("/") && /[^/]/.test(m[2]) && (/^file:/i.test(url) || m[1].replace(/^.*@/s, "").replace(/:\d*$/, "") !== "");
	const colon = url.indexOf(":"), slash = url.indexOf("/");
	if (colon >= 0 && (slash < 0 || colon < slash)) return url.slice(0, colon).replace(/^.*@/s, "") !== "" && /[^/]/.test(url.slice(colon + 1));
	return /^\.{0,2}\//.test(url) && /[^./]/.test(url);
}

const CREDENTIAL_URL = "The remote URL holds a user name or password; remove it and sign in with a Git credential helper or SSH agent";

function setRemote(ctx: LocalState, url: string | undefined) {
	const root = requireRepo(ctx);
	if (url === undefined) {
		if (remoteUrl(root) !== undefined) git(root, ["remote", "remove", REMOTE]);
		return { remote: null };
	}
	if (!url || url.startsWith("-") || url.trim() !== url || /[\0-\x1f\x7f]/.test(url)) refuse("Give a Git remote URL");
	if (credentialUrl(url)) refuse(CREDENTIAL_URL);
	if (!completeRemote(url)) refuse("Give a whole Git remote: scheme://host/path, host:path, or a folder path that starts with /, ./ or ../");
	const before = remoteUrl(root);
	git(root, before === undefined ? ["remote", "add", REMOTE, url] : ["remote", "set-url", REMOTE, url]);
	// The tracking refs record what the old destination has; kept, they would count those commits as pushed to the new one.
	// `remote remove` would drop them too, but with the branches' upstream and the remote's other settings.
	if (before !== undefined && remoteUrl(root) !== before)
		for (const ref of git(root, ["for-each-ref", "--format=%(refname)", `refs/remotes/${REMOTE}/`]).split("\n").filter(Boolean))
			git(root, ["update-ref", "--no-deref", "-d", ref]);
	return { remote: { name: REMOTE, url: scrub(url) } };
}

/** The one URL Git pushes `origin` to, after `pushurl`, `insteadOf` and `pushInsteadOf`. Kit refuses one with
 * credentials before a transport gets it. The push names `origin`, so Git resolves it once, the same way. */
function pushDestination(root: string) {
	const urls = run(root, ["remote", "get-url", "--push", "--all", REMOTE]).out.split("\n").filter(Boolean);
	if (!urls.length) refuse("Set a remote first", "Set remote");
	if (urls.some(credentialUrl)) refuse(CREDENTIAL_URL, "Set remote");
	if (urls.length > 1) refuse("origin has more than one push URL; Kit pushes to one destination. Keep one push URL, then push again", "Open in Terminal");
	const url = urls[0];
	if (url.startsWith("-") || /[\0-\x1f\x7f]/.test(url)) refuse("Give a Git remote URL", "Set remote");
	return url;
}

function outgoingSecrets(root: string, head: string) {
	const hits: SecretHit[] = [], seen = new Set<string>();
	const commits = git(root, ["rev-list", "--reverse", head]).split("\n").filter(Boolean);
	for (const commit of commits) {
		const fields = git(root, ["diff-tree", "-r", "-m", "-z", "--root", "--no-commit-id", "--no-renames", commit]).split("\0");
		const changes: Change[] = [];
		for (let i = 0; i + 1 < fields.length; i += 2) {
			const [, mode, , oid, status] = fields[i].split(" ");
			if (status === "D" || seen.has(oid) || !/^100(?:644|755)$/.test(mode)) continue;
			seen.add(oid);
			changes.push({ path: fields[i + 1], to: { mode, oid } });
		}
		hits.push(...scanChanges(root, changes, undefined, commit.slice(0, 7)));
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

function rejected(why: string, detail: string): never {
	throw new GitRefusal(`The remote refused the push: ${why}`, { push: { reason: why, detail } }, ["Open in Terminal"]);
}

function push(ctx: LocalState) {
	const root = requireRepo(ctx);
	const ref = symbolicHead(root);
	if (!ref?.startsWith("refs/heads/")) refuse("HEAD is detached in the Kit folder; switch to a branch first");
	const branch = ref.slice("refs/heads/".length);
	remoteUrl(root) ?? refuse("Set a remote first", "Set remote");
	const url = pushDestination(root);
	if (git(root, ["rev-parse", "--is-shallow-repository"]).trim() === "true")
		refuse("The Kit folder has a shallow history; Kit cannot scan what a push sends. Push from a full clone", "Open in Terminal");
	const head = refValue(root, ref) ?? refuse("There is nothing to push yet");
	// Kit cannot prove which history the destination already has without forcing, so it scans all of it.
	const secrets = outgoingSecrets(root, head);
	if (secrets.length) throw new GitRefusal(`${secretMessage(secrets)}; the push did not start`, { secrets }, ["Open in editor", "Store as secret"]);
	// Read the destination again just before the push: a change made outside Kit during the scan refuses the push.
	if (pushDestination(root) !== url) refuse("origin changed while Kit checked the push; review the remote, then push again", "Set remote");
	// An ordinary push: Git refuses a non-fast-forward. Exactly the scanned commit to one branch; no tags, no other refs.
	const r = run(root, ["push", "--porcelain", "--no-follow-tags", REMOTE, `${head}:${ref}`]);
	if (r.code !== 0) rejected(pushReason(r.out, r.err), scrub(r.err.trim()));
	run(root, ["config", `branch.${branch}.remote`, REMOTE]);
	run(root, ["config", `branch.${branch}.merge`, ref]);
	return { pushed: true, remote: { name: REMOTE, url: scrub(url) }, branch, commit: head };
}

// ---- Spheres file history (slice 15, option D) ----
// The live spheres file stays at its path. Writers record ordered after-images (policy-image.ts); the sweep commits one
// snapshot per image to policy/spheres.json against the expected ref. A record whose `before` is not the committed
// snapshot is a gap: Kit stops there and the person commits the live file as an outside edit.

const README = "policy/README.md";

function historyOn(ctx: LocalState, root: string) {
	return root === ctx.kit && readFlag(ctx.dir) !== undefined;
}

function livePolicy(ctx: LocalState) {
	try { return fs.readFileSync(ctx.policy); }
	catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return null; throw error; }
}

function snapshotAt(root: string, commit: string | undefined) {
	if (!commit) return null;
	const r = run(root, ["cat-file", "blob", `${commit}:${SNAPSHOT}`]);
	return r.code === 0 ? Buffer.from(r.bytes) : null;
}

/** Whether a writer that is still running holds the policy lock: its `intent` record may not have landed yet. */
function writerBusy(ctx: LocalState) {
	const lock = `${linkTarget(ctx.policy)}.lock`;
	if (!stat(lock)) return false;
	let pid: number;
	try { pid = Number(fs.readFileSync(path.join(lock, "pid"), "utf8").trim()); } catch { return true; }
	return !Number.isSafeInteger(pid) || pid !== process.pid && alive(pid);
}

interface Chain {
	live: Buffer | null;
	/** Records to commit in order, each with the editor-only records folded into it. */
	publish: (ImageFile & { folded: ImageFile[] })[];
	/** Records with nothing left to commit: already published, or written but never renamed. */
	settled: ImageFile[];
	/** `intent` records whose write landed (the writer stopped before it marked them). */
	landed: ImageFile[];
	/** Records from the stop on, and trailing editor-only records that wait for the next policy change. */
	waiting: ImageFile[];
	gap: boolean; secret: boolean; busy: boolean;
	/** `intent` records that no evidence from their own file classifies: kept apart for outside review, never deleted
	 * by the sweep. Approval removes only these. */
	ambiguous: ImageFile[];
}

/** Walk the open records from the committed snapshot. Reads only; the sweep and Commit outside changes act on it. */
function policyChain(ctx: LocalState, root: string, head: string | undefined): Chain {
	// List first, then sample the lock and the live file: a writer holds its lock from before its record to after its
	// rename, so a listed `intent` either shows its writer busy or has its rename (or none) in the later sample. A
	// record made after the list is not in this walk, so it is never settled against an older read.
	const destination = () => { try { return destinationOf(ctx.policy); } catch { return undefined; } };
	// One read through the resolved physical file: the bytes and the destination name the same file, whatever the link
	// does meanwhile. The check after the read only notices a moved link; it never names the bytes.
	const physical = linkTarget(ctx.policy);
	let dest: string | undefined;
	try { dest = destinationOf(physical); } catch { /* No folder: no destination. */ }
	const all = listImages(ctx.dir);
	checkpoint("policy-chain:listed");
	const busy = writerBusy(ctx);
	let live: Buffer | null = null, opened: fs.BigIntStats | undefined;
	try {
		const fd = fs.openSync(physical, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
		try { live = fs.readFileSync(fd); opened = fs.fstatSync(fd, { bigint: true }); } finally { fs.closeSync(fd); }
	} catch (error) { if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error; }
	const liveHash = live && hash(live), liveIno = inodeOf(opened);
	checkpoint("policy-chain:read");
	// The bytes came from the file the path names now: the same inode is the same file, so a read through a folder
	// swapped in and out again shows here. The link moved while Kit sampled it: classify nothing either way.
	const named = fs.lstatSync(physical, { bigint: true, throwIfNoEntry: false });
	const sameFile = opened ? !!named?.isFile() && named.dev === opened.dev && named.ino === opened.ino : !named;
	checkpoint("policy-chain:checked");
	if (!sameFile || destination() !== dest)
		return { live, publish: [], settled: [], landed: [], waiting: all, ambiguous: [], gap: false, secret: false, busy: true };
	const committed = snapshotAt(root, head);
	let cur = committed && hash(committed);
	const chain: Chain = { live, publish: [], settled: [], landed: [], waiting: [], ambiguous: [], gap: false, secret: false, busy: false };
	// A batch whose commit a branch already holds is settled first, folded records included, before the rest meets HEAD.
	const published = new Set<number>();
	for (const { record } of all) {
		const p = record.publishing;
		if (p?.batch && !published.has(record.seq) && landedOn(root, p.commit)) for (const seq of p.batch) published.add(seq);
	}
	const records = all.filter(row => !published.has(row.record.seq));
	chain.settled.push(...all.filter(row => published.has(row.record.seq)));
	// A record without `dest` predates it and names the file the link names now.
	const destOf = (row: ImageFile) => row.record.dest ?? dest;
	let folded: ImageFile[] = [], stopped = false;
	for (const [index, row] of records.entries()) {
		const { record } = row;
		if (record.state === "intent") {
			if (busy) { chain.busy = true; stopped = true; break; }
			// The writer stopped between its record and its mark. A rename keeps the inode: the open file Kit read with the
			// temp file's inode means the rename happened; the temp file still at its path with that inode means it did not
			// (the sweep removes it). Anything else keeps the record apart, as ambiguous, for outside review.
			if (record.afterIno && liveIno === record.afterIno) chain.landed.push(row);
			else if (record.afterPath && record.afterIno
				&& inodeOf(fs.lstatSync(record.afterPath, { bigint: true, throwIfNoEntry: false })) === record.afterIno) { chain.settled.push(row); continue; }
			else { chain.ambiguous.push(row); continue; }
		}
		if (record.after === cur && record.before !== cur) { chain.settled.push(row); continue; }
		if (record.before !== cur || record.secret) {
			chain.gap = true;
			chain.waiting.push(...folded, ...records.slice(index));
			folded = [];
			stopped = true;
			break;
		}
		cur = record.after;
		if (record.editorOnly) folded.push(row);
		else { chain.publish.push({ ...row, folded }); folded = []; }
	}
	chain.waiting.push(...folded);
	if (!stopped && liveHash !== cur) chain.gap = true;
	// The writes after the stop undid themselves (a secret taken out again): nothing is left to commit.
	// Only records for the file the live read came from; a record for another file stays for review.
	else if (chain.gap && liveHash === cur) {
		chain.settled.push(...chain.waiting.filter(row => destOf(row) === dest));
		chain.waiting = chain.waiting.filter(row => destOf(row) !== dest);
		chain.gap = chain.waiting.length > 0;
	}
	if (chain.ambiguous.length) chain.gap = true;
	chain.secret = chain.gap && !!live && scanBlobs([{ path: SNAPSHOT, text: live.toString("utf8") }]).length > 0;
	return chain;
}

/** The working-tree snapshot (mode 0444) beside its commit. Kit leaves a `policy` entry that is not a folder. */
/** `allowed`: Kit keeps any entry it displaces with other contents, even on deletion. */
export function writeSnapshot(root: string, bytes: Buffer | null, allowed: Buffer[]) {
	const dir = path.join(root, "policy"), info = stat(dir), file = path.join(root, SNAPSHOT);
	if (info && !info.isDirectory()) return;
	const current = info && stat(file);
	if (!bytes && !current) return;
	if (!info) fs.mkdirSync(dir, { mode: 0o755 });
	if (bytes && current?.isFile() && Number(current.mode & 0o777n) === 0o444 && fs.readFileSync(file).equals(bytes)) return;
	const temp = path.join(dir, `.kit-snapshot-${randomUUID()}`);
	// Delete a displaced entry only after proving its contents. On error keep it and name where it is.
	let held: string | undefined;
	try {
		if (bytes) {
			const fd = fs.openSync(temp, "wx", 0o444);
			try { fs.writeFileSync(fd, bytes); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
		}
		if (!current) renameNew(temp, file);
		else {
			held = temp;
			if (bytes) exchange(temp, file);
			else renameNew(file, temp);
			let approved = false;
			try {
				if (stat(temp)?.isFile()) {
					const displaced = fs.readFileSync(temp);
					approved = allowed.some(bytes => displaced.equals(bytes));
				}
			}
			catch { /* An entry Kit cannot read is kept. */ }
			if (approved) { held = undefined; return; }
			const kept = path.join(dir, `spheres.kept-${randomUUID()}.json`);
			try { renameNew(temp, kept); } finally { if (exists(kept)) held = kept; }
			refuse(`${SNAPSHOT} changed while Kit wrote it. Kit kept that version at ${path.relative(root, kept)}; move it away and start again`, "Open in editor");
		}
	} catch (error) {
		if (!held || error instanceof KitRefusal && error.message.includes(path.relative(root, held))) throw error;
		refuse(`${SNAPSHOT} may have changed while Kit wrote it. Kit kept the entry it replaced at ${path.relative(root, held)}; check it, move it away and start again. ${reason(error)}`, "Open in editor");
	} finally { if (!held) fs.rmSync(temp, { force: true }); }
}

/** The sweep holds the image queue lock, so the record list, the live bytes and any record Kit removes form one view:
 * no image writer can record or rename in between, whichever file the spheres file link names. */
function sweep(ctx: LocalState, root: string, store: Store, reviewed?: Target) {
	return withQueue(ctx.dir, () => sweepLocked(ctx, root, store, reviewed));
}

/** A commit that landed before the sweep stopped: finish its staging-area work and its working-tree copy. */
function repairImage(root: string, row: ImageFile) {
	const p = row.record.publishing;
	if (p && stillTip(root, p)) {
		const blob = treeOf(root, p.commit).get(SNAPSHOT) ?? null;
		finish(root, p.ref, p.commit, treeOf(root, p.old), [{ path: SNAPSHOT, to: blob }], { retry: true, policy: true, requireTip: true });
	}
}

/** Publish the records in order: one commit each, against the expected ref. Stops at a gap, a secret, or a running writer. */
function sweepLocked(ctx: LocalState, root: string, store: Store, reviewed?: Target) {
	// A detached HEAD refuses before any record changes. The sweep stays on the branch and commit it checked: the
	// reviewed one when a caller passes it.
	const expected = targetOf(root);
	if (reviewed && (reviewed.ref !== expected.ref || reviewed.old !== expected.old))
		refuse("Someone committed in the Kit folder at the same time: review the outside changes again", "Review again");
	repairPolicy(ctx, root);
	const chain = policyChain(ctx, root, expected.old), commits: string[] = [];
	for (const row of chain.landed) { row.record.state = "landed"; saveImage(row.file, row.record); }
	for (const row of chain.settled) {
		repairImage(root, row);
		// A rename that never happened: its record goes, then its temp file (when it is still that file).
		const { afterPath, afterIno, state } = row.record;
		dropImage(row.file);
		if (state === "intent" && afterPath && inodeOf(fs.lstatSync(afterPath, { bigint: true, throwIfNoEntry: false })) === afterIno) fs.rmSync(afterPath, { force: true });
	}
	for (const row of chain.publish) {
		const now = targetOf(root);
		if (now.ref !== expected.ref || now.old !== expected.old) break;
		const target = { ...expected }, tree = treeOf(root, target.old);
		// The commit starts where the first folded record started.
		const committed = snapshotAt(root, target.old);
		if ((committed && hash(committed)) !== (row.folded[0] ?? row).record.before) break;
		const image = Buffer.from(row.record.image!, "utf8");
		const changes: Change[] = [{ path: SNAPSHOT, to: { mode: "100644", oid: git(root, ["hash-object", "-w", "--stdin"], { input: image, objects: store }).trim() } }];
		const secrets = scanChanges(root, changes, store);
		if (secrets.length) throw new GitRefusal(secretMessage(secrets), { secrets }, ["Open in editor"]);
		const commit = commitChanges(root, target, changes, `Kit: spheres file: ${safeIntent(row.record.intent, row.record.writer)}\n\nKit-Policy-Image: ${row.record.seq}\n`, store, id => {
			row.record.publishing = { ...target, commit: id, batch: [...row.folded, row].map(done => done.record.seq) };
			saveImage(row.file, row.record);
			checkpoint("policy-sweep:publishing");
		});
		checkpoint("policy-sweep:ref");
		if (commit) {
			commits.push(commit);
			try { finish(root, target.ref, commit, tree, changes, { retry: true, policy: true, requireTip: true }); }
			catch (error) {
				if (error instanceof CheckoutMoved) break; // Keep the publishing image for the original checkout.
				throw error;
			}
			expected.old = commit;
		}
		for (const done of [...row.folded, row]) dropImage(done.file);
	}
	return commits;
}

function policyOwner(ctx: LocalState) {
	const live = livePolicy(ctx);
	if (!live) return "none";
	try {
		const kind = authorize(ctx, ctx.policy, "policy", false, true).kind;
		return kind === "policy" ? "tools" : kind;
	} catch {
		try { return JSON.parse(live.toString("utf8"))?.owner === "tools" ? "tools" : "hand"; } catch { return "hand"; }
	}
}

function policyView(ctx: LocalState, root: string | undefined) {
	const owner = policyOwner(ctx);
	if (!root || !historyOn(ctx, root)) return { enabled: false, pending: 0, gap: false, secret: false, owner };
	const ref = symbolicHead(root);
	if (!ref) return { enabled: true, pending: 0, gap: false, secret: false, owner };
	const head = headOf(root), chain = policyChain(ctx, root, head);
	// A published tip can still need its index and snapshot. Only the reviewed checkout can finish it.
	let pending = chain.publish.length;
	// The sweep has to repair earlier writes before it can publish another.
	const repair = (p?: { ref: string; commit: string }) => {
		if (!p) return;
		if (p.ref !== ref) return stillTip(root, p) ? "blocked" : undefined;
		if (p.commit === head) return "here";
	};
	let state = repair(readReceipt(policyReceipt(ctx, root)));
	for (const row of chain.settled) {
		if (state === "blocked") break;
		state = repair(row.record.publishing) ?? state;
	}
	if (state === "blocked") pending = 0;
	else if (state === "here" && !pending) pending = 1;
	return { enabled: true, pending, gap: chain.gap, secret: chain.secret, owner };
}

/** History state for `kit scan`: detection without a writer. */
export function policyHistory(ctx: LocalState) {
	return policyView(ctx, kitRepo(ctx));
}

/** Refuse when the worktree entry at `rel` is something other than a file with one of the `allowed` contents. */
function checkReserved(root: string, rel: string, allowed: Buffer[]) {
	const file = path.join(root, rel);
	let info: fs.Stats | undefined;
	try { info = fs.lstatSync(file); }
	catch (error) { if (["ENOENT", "ENOTDIR"].includes((error as NodeJS.ErrnoException).code ?? "")) return; throw error; }
	const current = info.isFile() && fs.readFileSync(file);
	if (!current || !allowed.some(bytes => current.equals(bytes)))
		refuse(`The Kit folder already has ${rel}, and it differs from the committed version. Move it away or commit it first`, "Open in editor");
}

function readmeText(ctx: LocalState) {
	const home = os.homedir(), file = under(ctx.policy, home) ? `~/${path.relative(home, ctx.policy)}` : ctx.policy;
	return `# Spheres file snapshot\n\nKit commits a copy of the spheres file here after each change, so its history is in Git.\nEdit ${file}, not this copy, which Kit replaces and reads when another host uses this folder.\nTo go back to an older version, use Restore in Kit.\n`;
}

/** Keep spheres file history: commit the live file as the snapshot under its lock, then set the host flag. The
 * caller holds the journal lock. Start replays unfinished index work before it checks for an existing snapshot. */
function startHistory(ctx: LocalState, root: string) {
	if (deliveredCopy(ctx.kit, os.homedir())) refuse("This Kit is a copy omp-devbox-sync delivers; keep spheres file history on the host that manages it");
	const physical = linkTarget(ctx.policy);
	if (!exists(physical)) refuse("There is no spheres file yet");
	if (under(real(physical), real(root))) refuse("The spheres file is inside the Kit folder, so its history is already in Git");
	return withLock(`${physical}.lock`, () => {
		// Start again while history is on changes nothing: the recorded writes stay queued.
		if (historyOn(ctx, root)) return { policy: policyView(ctx, root) };
		try { repairPolicy(ctx, root); }
		catch (error) { refuse(reason(error), "Retry"); }
		const bytes = livePolicy(ctx) ?? refuse("There is no spheres file yet");
		const hits = scanBlobs([{ path: SNAPSHOT, text: bytes.toString("utf8") }]);
		if (hits.length) {
			const secrets = hits.map(hit => ({ path: hit.path, line: hit.line, category: hit.category }));
			throw new GitRefusal(`${secretMessage(secrets)}; Kit keeps no history of a spheres file with a plaintext secret`, { secrets }, ["Open in editor"]);
		}
		// A README that is there is committed as it is and never rewritten: it can be the user's, or an older Kit's.
		const onDisk = fs.lstatSync(path.join(root, README), { throwIfNoEntry: false })?.isFile() ? fs.readFileSync(path.join(root, README)) : undefined;
		const found = onDisk ? scanBlobs([{ path: README, text: onDisk.toString("utf8") }]) : [];
		if (found.length) throw new GitRefusal(`${secretMessage(found)}; Kit commits nothing`, { secrets: found }, ["Open in editor"]);
		const readme = onDisk ?? Buffer.from(readmeText(ctx)), target = targetOf(root);
		const kept = snapshotAt(root, target.old)?.equals(bytes) && run(root, ["cat-file", "-e", `${target.old}:${README}`]).code === 0;
		// Start replaces the worktree snapshot (the README only when it is missing). An entry there that is neither the
		// committed snapshot nor the bytes Start writes (an untracked file, an unstaged edit) would be lost.
		const committed = snapshotAt(root, target.old), allowed = committed ? [bytes, committed] : [bytes];
		checkReserved(root, SNAPSHOT, allowed);
		const start = () => {
			checkReserved(root, SNAPSHOT, allowed);
			writeSnapshot(root, bytes, allowed);
			if (!stat(path.join(root, README))) fs.writeFileSync(path.join(root, README), readme, { mode: 0o644, flag: "wx" });
		};
		let commit: string | undefined;
		if (!kept) {
			checkpoint("policy-start:commit");
			try {
				commit = withStore(ctx, root, store => {
					const blob = (input: Buffer) => ({ mode: "100644", oid: git(root, ["hash-object", "-w", "--stdin"], { input, objects: store }).trim() });
					const changes: Change[] = [{ path: README, to: blob(readme) }, { path: SNAPSHOT, to: blob(bytes) }], tree = treeOf(root, target.old);
					const receipt = policyReceipt(ctx, root);
					const made = commitChanges(root, target, changes, "Kit: keep spheres file history\n", store,
						id => save(receipt, { ...target, commit: id, changes }));
					if (made) {
						finish(root, target.ref, made, tree, changes, { start });
						dropImage(receipt);
					}
					return made;
				});
			} catch (error) { refuse(reason(error)); }
		}
		if (!commit) {
			try { finish(root, target.ref, target.old!, new Map(), [], { start }); }
			catch (error) { refuse(reason(error)); }
		}
		checkpoint("policy-start:flag");
		for (const row of listImages(ctx.dir)) dropImage(row.file);
		writeFlag(ctx.dir, { version: 1, snapshot: hash(bytes) });
		return { policy: policyView(ctx, root), ...(commit && { commit }) };
	});
}

/** The spheres file snapshot a commit holds, for a Restore draft. */
export function snapshotOf(ctx: LocalState, rev: unknown) {
	const root = requireRepo(ctx);
	if (typeof rev !== "string" || !rev || rev.startsWith("-") || /[\0-\x20\x7f]/.test(rev)) refuse("Choose a commit from the spheres file history");
	const commit = refValue(root, rev) ?? refuse(`The Kit folder has no commit ${rev}`);
	const bytes = snapshotAt(root, commit) ?? refuse(`Commit ${commit.slice(0, 7)} has no spheres file snapshot`);
	let text: string;
	try { text = new TextDecoder("utf-8", { fatal: true }).decode(bytes); }
	catch { refuse(`The spheres file in ${commit.slice(0, 7)} is not text`); }
	return { commit, text };
}

/** The unified diff from the committed snapshot to `live`, the bytes the row and its token came from, with Git's file
 * headers removed. Undefined when the secret scan hits either side: no text of it reaches a file or the response. */
function policyDiff(ctx: LocalState, root: string, head: string | undefined, live: Buffer | null) {
	const committed = snapshotAt(root, head);
	const sides = [committed, live].map(bytes => bytes?.toString("utf8") ?? "");
	if (sides.some(text => scanBlobs([{ path: SNAPSHOT, text }]).length)) return undefined;
	fs.mkdirSync(ctx.dir, { recursive: true, mode: 0o700 });
	const dir = fs.mkdtempSync(path.join(ctx.dir, "policy-diff-"));
	try {
		const a = path.join(dir, "committed"), b = path.join(dir, "live");
		fs.writeFileSync(a, committed ?? "", { mode: 0o600 });
		fs.writeFileSync(b, live ?? "", { mode: 0o600 });
		const out = run(root, ["diff", "--no-index", "--no-color", "--no-ext-diff", "-U3", "--", a, b]).out;
		const at = out.indexOf("\n@@");
		return at < 0 ? "" : out.slice(at + 1);
	} finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

const LOG_PAGE = 50, LOG_MAX = 200;

/** `policy log` options: `--before C` (a commit from an earlier page) and `--limit N`. */
function logOptions(args: (string | undefined)[]) {
	let before: string | undefined, limit = LOG_PAGE;
	for (let i = 0; i < args.length; i += 2) {
		const [flag, value] = [args[i], args[i + 1]];
		if (flag === "--before" && value && /^[0-9a-f]{4,64}$/i.test(value) && before === undefined) before = value;
		else if (flag === "--limit" && value && /^[1-9][0-9]{0,2}$/.test(value) && Number(value) <= LOG_MAX) limit = Number(value);
		else refuse(`Use kit git policy log [--before COMMIT] [--limit 1-${LOG_MAX}]`);
	}
	return { before, limit };
}

/** Up to `count` snapshot commits after `cursor` in the walk from `head`; undefined when the walk does not list
 *  `cursor`. The walk stops at the last commit of the page, so older history is not read. */
function logAfter(root: string, head: string, cursor: string, count: number) {
	const filter = [process.execPath, "--no-env-file", path.join(import.meta.dir, "policy-page.ts"), cursor, String(count)];
	const lines = git(root, ["log", "--no-show-signature", "--format=%H", head, "--", SNAPSHOT], { filter }).split("\n").filter(Boolean);
	return lines.length ? lines.slice(1) : undefined;
}

/** Commits on the current branch that changed the snapshot, newest first, one page at a time. `next` is the
 *  `--before` value for the page after this one; it is present only when `more` is true. A later page continues the
 *  walk from HEAD after that commit: a walk from the commit itself has only its ancestors, not a branch merged beside it. */
function policyLog(ctx: LocalState, args: (string | undefined)[]) {
	const { before, limit } = logOptions(args);
	const root = kitRepo(ctx);
	const head = root && headOf(root);
	if (!root || !head) return { commits: [], more: false };
	let walk = ["-n", String(limit + 2), head, "--", SNAPSHOT], cursor: string | undefined;
	if (before) {
		const resolved = run(root, ["rev-parse", "--verify", "--quiet", `${before}^{commit}`]).out.trim();
		if (!resolved || run(root, ["merge-base", "--is-ancestor", resolved, head]).code !== 0) refuse("That commit is not in this branch's history", "Show older");
		cursor = resolved;
		const after = logAfter(root, head, resolved, limit + 1);
		if (after && !after.length) return { commits: [], more: false };
		// A commit that is not a row of the list has no place in the walk: the page starts at its ancestors.
		walk = after ? ["--no-walk=unsorted", ...after] : ["-n", String(limit + 2), resolved, "--", SNAPSHOT];
	}
	const out = git(root, ["log", "--format=%H%x00%cI%x00%s%x00%b%x1e", ...walk]);
	const rows = out.split("\x1e").map(row => row.replace(/^\n/, "")).filter(Boolean).filter(row => row.slice(0, row.indexOf("\0")) !== cursor);
	const more = rows.length > limit;
	const commits = rows.slice(0, limit).map(row => {
		const [commit, when, subject, body] = row.split("\0");
		const outside = /^Kit: spheres file: outside edit/.test(subject) || subject === "Kit: commit outside changes" && /\(outside edit/.test(body ?? "")
			|| !subject.startsWith("Kit: ");
		return { commit, short: commit.slice(0, 7), when, subject, outside };
	});
	return { commits, more, ...(more && { next: commits.at(-1)!.commit }) };
}

function policyCommand(ctx: LocalState, verb: string | undefined) {
	return withJournal(ctx, () => {
		const root = requireRepo(ctx);
		if (verb === "start") return startHistory(ctx, root);
		if (verb === "stop") { clearImages(ctx.dir); return { policy: policyView(ctx, root) }; }
		if (!historyOn(ctx, root)) refuse("Spheres file history is off on this host", "Keep spheres file history");
		let commits: string[];
		try { commits = withStore(ctx, root, store => sweep(ctx, root, store)); }
		catch (error) {
			if (error instanceof GitRefusal) throw error;
			refuse(reason(error), "Retry");
		}
		return { commits, policy: policyView(ctx, root) };
	});
}

function status(ctx: LocalState) {
	// The suggestion is the user's own setting; Simul names no host of its own.
	const remote = run(process.cwd(), ["config", "--global", "--get", "simul.kitRemote"]).out.trim();
	const root = kitRepo(ctx), suggested = remote || null;
	if (!root) {
		const outer = stat(ctx.kit)?.isDirectory() ? run(ctx.kit, ["rev-parse", "--show-toplevel"]) : undefined;
		return { repo: false, root: ctx.kit, ...(outer?.code === 0 && { inside: outer.out.trim() }), remote: null, suggested, pending: [], outside: 0,
			policy: policyView(ctx, undefined) };
	}
	const head = headOf(root), branch = branchOf(root), url = remoteUrl(root);
	const ahead = url === undefined ? undefined : head ? Number(git(root, ["rev-list", "--count", head, "--not", `--remotes=${REMOTE}`]).trim()) : 0;
	const { files } = outsideFiles(ctx, root);
	return { repo: true, root, ...(branch && { branch }), ...(head && { head }), remote: url === undefined ? null : { name: REMOTE, url: scrub(url) }, suggested,
		...(ahead !== undefined && { ahead }),
		// `review`: Commit outside changes is the way out, and it lists a file of the operation.
		pending: pending(ctx, root).map(j => ({ id: j.plan.id, op: j.plan.op, reason: j.git!.reason ?? "Kit has not committed this operation yet",
			...((needsReview(j.git!.reason) || j.git!.secrets) && files.some(file => owns(j.git!, file.path)) && { review: true }), ...(j.git!.secrets && { secrets: j.git!.secrets }) })),
		outside: files.length, policy: policyView(ctx, root) };
}

/** `kit git VERB …`. `show` renders an operation the way apply does. */
export function gitCommand(ctx: LocalState, args: string[], yes: boolean, show: (j: Journal) => object): object {
	const [verb, first, second, ...extra] = args;
	const confirm = () => { if (!yes) refuse(`Confirm kit git ${verb} with --yes`); };
	if (verb === "status" && !first) return status(ctx);
	if (verb === "init" && !first) { confirm(); return init(ctx); }
	if (verb === "retry" && first && !second) { confirm(); return show(retryCommit(ctx, first)); }
	if (verb === "outside" && !first) {
		const root = requireRepo(ctx), { head, files, token, chain } = outsideFiles(ctx, root);
		return { ...(head && { head }), token, files: files.map(({ blob: _blob, ...row }) => {
			if (!row.policy || row.secret) return row;
			// A secret in the committed snapshot hides the diff only: the clean live file still commits, and push refuses
			// the older commit. `secret` stays for a live secret, which blocks the commit.
			const diff = policyDiff(ctx, root, head, chain?.live ?? null);
			return diff === undefined ? { ...row, diffWithheld: true as const } : { ...row, diff };
		}) };
	}
	if (verb === "policy" && first === "log") return policyLog(ctx, [second, ...extra].filter(arg => arg !== undefined));
	if (verb === "policy" && (!first || first === "start" || first === "stop") && !second) {
		confirm();
		return policyCommand(ctx, first);
	}
	if (verb === "outside" && first && !second) { confirm(); return commitOutside(ctx, first); }
	// Save remote and push hold the journal lock: no Kit command can redirect `origin` while a push scans and sends.
	if (verb === "remote" && first === "set" && second !== undefined && !extra.length) { confirm(); return withJournal(ctx, () => setRemote(ctx, second)); }
	if (verb === "remote" && first === "remove" && second === undefined) { confirm(); return withJournal(ctx, () => setRemote(ctx, undefined)); }
	if (verb === "push" && !first) { confirm(); return withJournal(ctx, () => push(ctx)); }
	refuse("Use kit git status|init|retry PLAN_ID|outside [TOKEN]|remote set URL|remote remove|push|policy [start|stop|log]");
}
