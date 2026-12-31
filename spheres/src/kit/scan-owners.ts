import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { isMap } from "../spheres-file.ts";
import { discoveryEnv, discoveryLimit, isolatedCommand } from "./discovery-isolation.ts";
import { KitRefusal, real as realPath } from "./engine/disk";
import type { KitKind, KitNotice, KitOwner } from "./types.ts";
import { globalSkillNames } from "./source-import";

type Managed = { absolute: string; sourceAbsolute: string; sourceRelative: string };
const ownerMaps = new Map<string, { until: number; rows: Map<string, Managed> | null }>();
const absolutePath = (value: unknown): value is string =>
	typeof value === "string" && path.isAbsolute(value) && path.resolve(value) === value && !value.includes("\0");
const relativePath = (value: unknown): value is string =>
	typeof value === "string" && !path.isAbsolute(value) && !value.includes("\0")
	&& (value === "" || path.relative("/", path.resolve("/", value)) === value);
const sameTree = (a: string, b: string) => isUnder(a, b) || isUnder(b, a);
const hasExact = (row: Managed) => row.sourceRelative.split(path.sep).some(part => /^(?:remove_)?(?:external_)?exact_/.test(part));
// Refuse case and normalization aliases on Mac, even on case-sensitive volumes.
// This folds more names together than APFS does; an extra match only refuses.
const ownershipKey = (file: string) => file.normalize("NFD").toUpperCase().toLowerCase();
// chezmoi owns a symlink entry itself, not the folder that the deployed link reaches.
const linkEntry = (sourceRelative: string) => path.basename(sourceRelative).startsWith("symlink_");
export const deployedLink = (target: string) => {
	try { return fs.lstatSync(target).isSymbolicLink(); }
	catch { return false; }
};
/** Resolve a destination's folders, and its own name unless chezmoi writes it as a link. */
const resolvedAddress = (target: string, link: boolean) =>
	link ? path.join(canonicalPath(path.dirname(target)), path.basename(target)) : canonicalPath(target);
/** A deployed chezmoi link that reaches a top-level folder of the source that chezmoi ignores marks that folder for shared files. */
type SharedLink = { link: string; reached: string };
function sharedLinks(rows: Iterable<Managed>, source: string): SharedLink[] {
	const links: SharedLink[] = [];
	for (const row of rows) {
		if (!linkEntry(row.sourceRelative) || !deployedLink(row.absolute)) continue;
		const reached = canonicalPath(row.absolute), top = path.relative(source, reached).split(path.sep)[0].toLowerCase();
		if (reached !== source && isUnder(reached, source) && top.startsWith(".") && top !== ".git" && !top.startsWith(".chezmoi"))
			links.push({ link: row.absolute, reached });
	}
	return links;
}

/** Why Kit could not tell. Only `timeout` can change without a change on the host. */
export type UnknownCause = "no-chezmoi" | "no-sandbox" | "timeout" | "needs-program" | "rule" | "error";
type Answer = { text: string } | { cause: UnknownCause };

function failureCause(stderr: string): UnknownCause {
	// Match chezmoi's whole diagnostic for a blocked program or network, not words that a path can contain.
	if (/fork\/exec [^\n]*: operation not permitted$|exec: "[^"\n]*": executable file not found in \$PATH$|dial (?:tcp|udp)[46]? [^\n]*: connect: operation not permitted$/m.test(stderr)) return "needs-program";
	return "error";
}

function isolatedRun(home: string, executable: string, env: NodeJS.ProcessEnv, args: string[], ms: number): Answer {
	// Do not hand off to a different executable or fall back to an unsandboxed query.
	if (process.platform !== "darwin") return { cause: "no-sandbox" };
	if (ms <= 0) return { cause: "timeout" };
	try {
		const cmd = isolatedCommand([executable, "--refresh-externals=never", "--no-tty", "--no-pager", ...args]);
		if (!cmd) return { cause: "no-sandbox" };
		const result = Bun.spawnSync(cmd, { cwd: home, env, stdin: "ignore", stderr: "pipe", stdout: "pipe",
			timeout: ms, killSignal: "SIGKILL", maxBuffer: 2 * 1024 * 1024 });
		if (result.exitedDueToTimeout) return { cause: "timeout" };
		const stderr = result.stderr.toString();
		if (!result.success || stderr) return { cause: failureCause(stderr) };
		return { text: new TextDecoder("utf-8", { fatal: true }).decode(result.stdout) };
	} catch { return { cause: "error" }; }
}

type Roots = { source: string; dest: string };
type Setup = Roots & { encryption: string[]; interpreters: string[] };
type Query = (args: string[]) => string | null;
/**
 * One entry that chezmoi cannot build stops `managed`, such as a `create_` file
 * over a folder. Before 2.75.1 it then exited zero with a short list; since then
 * it fails. `ignored` reads the same source state and builds no entry, so its
 * answer proves that only the list is incomplete. chezmoi can still manage a
 * path that is not listed: `checkHostOwners` proves each one before a write.
 */
function readManaged(ask: (args: string[]) => Answer, roots?: Roots): Map<string, Managed> | UnknownCause {
	const answer = ask(["managed", "--path-style=all", "--format=json", "--include=all", "--exclude=none"]);
	if (!("text" in answer)) {
		if (answer.cause !== "error") return answer.cause;
		const state = ask(["ignored"]);
		return "text" in state ? new Map() : state.cause;
	}
	try {
		const raw: unknown = JSON.parse(answer.text);
		if (!isMap(raw)) return "error";
		const rows = new Map<string, Managed>();
		for (const [key, value] of Object.entries(raw)) {
			if (!relativePath(key) || !isMap(value) || !absolutePath(value.absolute) ||
				!absolutePath(value.sourceAbsolute) || !relativePath(value.sourceRelative)) return "error";
			if (roots && (path.join(roots.dest, key) !== value.absolute ||
				path.join(roots.source, value.sourceRelative) !== value.sourceAbsolute)) return "error";
			rows.set(value.absolute, { absolute: value.absolute, sourceAbsolute: value.sourceAbsolute, sourceRelative: value.sourceRelative });
		}
		return rows;
	} catch { return "error"; }
}

function managedPaths(home: string, executable: string) {
	const env = discoveryEnv(home);
	if (process.platform !== "darwin") return null;
	const key = JSON.stringify([executable, home, env.XDG_CONFIG_HOME, env.XDG_DATA_HOME]);
	const cached = ownerMaps.get(key);
	if (cached && cached.until > Date.now()) return cached.rows;
	const managed = readManaged(args => isolatedRun(home, executable, env, args, discoveryLimit(900)));
	const rows = typeof managed === "string" ? null : new Map([...managed].map(([target, row]) => [resolvedAddress(target, linkEntry(row.sourceRelative)), row]));
	if (ownerMaps.size >= 8) ownerMaps.clear();
	ownerMaps.set(key, { until: Date.now() + 15_000, rows });
	return rows;
}

export type ChezmoiOwner = { status: "managed"; path: string; source?: string } | { status: "unknown"; path: string; cause: UnknownCause };
/** `through` paths are written through a link; their real paths come in `files`. */
export type HostOwnerCheck = (files: readonly string[], through?: readonly string[]) => void;
export class ChezmoiOwnerRefusal extends KitRefusal {
	constructor(readonly owner: ChezmoiOwner, requested = owner.path) {
		super(owner.status === "managed"
			? `chezmoi owns ${owner.path}. Kit did not change ${requested}.`
			: `Kit could not safely check whether chezmoi owns ${requested}. Kit did not change it.`);
	}
}

type ChezmoiDirs = { config: string[]; data: string[] };
function chezmoiDirs(home: string, env: NodeJS.ProcessEnv): ChezmoiDirs {
	// Only the *_DIRS variables hold lists. A home path can contain the delimiter.
	const own = (name: string, fallback: string) => path.join(env[name] || fallback, "chezmoi");
	const list = (name: string, fallback: string) =>
		(env[name] || fallback).split(path.delimiter).filter(Boolean).map(dir => path.join(dir, "chezmoi"));
	return {
		config: [own("XDG_CONFIG_HOME", path.join(home, ".config")), ...list("XDG_CONFIG_DIRS", "/etc/xdg")],
		data: [own("XDG_DATA_HOME", path.join(home, ".local/share")), ...list("XDG_DATA_DIRS", "/usr/local/share:/usr/share")],
	};
}

function hasChezmoiSetup(home: string, dirs: ChezmoiDirs) {
	return [...dirs.config, ...dirs.data, path.join(home, ".chezmoi.toml")].some(file => {
		try { fs.lstatSync(file); return true; }
		catch (error) { return (error as NodeJS.ErrnoException).code !== "ENOENT"; }
	});
}

function safeSource(row: Managed): string | undefined {
	const file = row.sourceAbsolute;
	// Only hand an ordinary text document to the native opener.
	if (!/\.(md|txt|json|jsonc|toml|yaml|yml)(\.tmpl)?$/i.test(file) ||
		/[:#?%\\\u0000-\u001f\u007f]/.test(file) || /\.(app|bundle|plugin|framework)\//i.test(file) ||
		row.sourceRelative.split(path.sep).some(part => part.startsWith(".chezmoi") ||
			/^(?:(?:dot|private|readonly|empty)_)*(executable|encrypted|external|modify|run|symlink|create|remove)_/.test(part))) return;
	try {
		const info = fs.lstatSync(file);
		if (info.isFile() && info.nlink === 1 && !(info.mode & 0o111) && fs.realpathSync(file) === file) return file;
	} catch { /* Ownership can be known even if the source cannot be opened. */ }
}

/** `behind`: Kit writes this path through a link. `shared`: the path is in a shared folder of the chezmoi source. */
type Candidate = { path: string; physical: string; behind?: boolean; shared?: boolean };
type Pending = { path: string; key: string; behind?: boolean };
class SourceTimeout extends Error {}
/** A template, a pattern or a link that Kit does not evaluate. */
class SourceRule extends Error {
	constructor(readonly file?: string) { super("Unsupported chezmoi source rule"); }
}

function readControl(file: string, limit: number) {
	let fd: number;
	try { fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK); }
	catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ELOOP") throw new SourceRule();
		throw error;
	}
	try {
		const info = fs.fstatSync(fd);
		if (!info.isFile()) throw new SourceRule();
		if (info.size > limit) throw new Error("The chezmoi control files are too large to check");
		const buffer = Buffer.allocUnsafe(info.size + 1);
		if (fs.readSync(fd, buffer, 0, buffer.length, 0) !== info.size) throw new Error("Changed chezmoi control file");
		return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(buffer.subarray(0, info.size));
	} finally { fs.closeSync(fd); }
}

/**
 * `execute-template` reads the whole source folder and stops at a broken link,
 * and `source-path` waits for chezmoi's state lock. `dump-config` does neither.
 */
function readSetup(query: Query): Setup | null {
	const text = query(["dump-config", "--format=json"]);
	let config: unknown;
	try { config = text === null ? null : JSON.parse(text); }
	catch { return null; }
	if (!isMap(config) || !absolutePath(config.sourceDir) || !absolutePath(config.destDir)) return null;
	let source = config.sourceDir;
	// chezmoi reads .chezmoiroot as plain text before the source state, and trims what Go counts as space.
	try {
		const text = readControl(path.join(source, ".chezmoiroot"), 4096);
		const root = text.replace(/^[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+|[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+$/g, "");
		const relative = path.normalize(root || ".").replace(/\/+$/, "");
		if (relative !== "." && !relativePath(relative)) return null;
		source = path.join(source, relative);
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code !== "ENOENT") return null;
	}
	const suffix = (value: unknown) => isMap(value) && typeof value.suffix === "string" && value.suffix ? [value.suffix] : [];
	return {
		source, dest: config.destDir,
		encryption: [...new Set([".age", ".asc", ...suffix(config.age), ...suffix(config.gpg)])],
		interpreters: isMap(config.interpreters) ? Object.keys(config.interpreters).map(extension => `.${extension}`) : [],
	};
}

const DIR_ATTRIBUTES = ["remove_", "external_", "exact_", "private_", "readonly_"];
const FILE_ATTRIBUTES = ["create_", "modify_", "remove_", "symlink_", "encrypted_", "private_", "readonly_", "empty_", "executable_"];
const OWNING_DIR_ATTRIBUTES: Record<string, true> = { remove_: true, external_: true, exact_: true };

/** Every name left after any chain of suffixes that chezmoi can remove, in any case. */
function strippedNames(name: string, suffixes: readonly string[]) {
	const names = new Set([name]);
	for (const value of names) for (const suffix of suffixes) {
		if (value.length > suffix.length && value.toLowerCase().endsWith(suffix.toLowerCase())) names.add(value.slice(0, -suffix.length));
	}
	return names;
}

/**
 * Every destination name chezmoi could give a source name, and whether that
 * entry owns its whole tree. A superset only adds refusals.
 */
function sourceNames(name: string, directory: boolean, setup: Setup) {
	const names = new Map<string, boolean>();
	const add = (value: string, owns: boolean) => { if (value) names.set(value, (names.get(value) ?? false) || owns); };
	let owns = false, encrypted = false, modify = false;
	for (let rest = name; ;) {
		const base = rest.startsWith("dot_") ? `.${rest.slice(4)}` : rest.startsWith("literal_") ? rest.slice(8) : rest;
		if (directory) add(base, owns);
		else {
			const suffixes = [".tmpl", ".literal", ...(encrypted ? setup.encryption : []), ...(modify ? setup.interpreters : [])];
			for (const value of strippedNames(base, suffixes)) add(value, true);
		}
		const attribute = (directory ? DIR_ATTRIBUTES : FILE_ATTRIBUTES).find(prefix => rest.startsWith(prefix));
		if (!attribute) return names;
		owns ||= OWNING_DIR_ATTRIBUTES[attribute] === true;
		encrypted ||= attribute === "encrypted_";
		modify ||= attribute === "modify_";
		rest = rest.slice(attribute.length);
	}
}

/**
 * `status` renders every template and decrypts every file before it answers.
 * Read only the source names, externals and remove rules on each path instead.
 * This ignores .chezmoiignore, so an ignored source entry still refuses.
 *
 * With `aliasesOnly`, chezmoi has proven each path unmanaged by its own
 * spelling. Only a source entry that reaches it through a destination link
 * counts, and a rule Kit cannot read is skipped.
 */
function checkSourceTree(setup: Setup, dest: string, candidates: readonly Candidate[], deadline: number, aliasesOnly = false) {
	if (!candidates.length) return;
	const rootKey = ownershipKey(setup.dest), destKey = ownershipKey(dest), sourceRoot = canonicalPath(setup.source);
	const paths = candidates.flatMap(candidate => {
		const physical = ownershipKey(candidate.physical), address = ownershipKey(candidate.path);
		const logical = isUnder(address, rootKey) ? path.join(destKey, path.relative(rootKey, address)) : address;
		return physical === logical ? [{ path: candidate.path, key: physical, behind: candidate.behind }] :
			[{ path: candidate.path, key: physical, behind: candidate.behind }, { path: candidate.path, key: logical, behind: candidate.behind }];
	});
	let entries = 0, remainingBytes = 65536;
	const count = () => {
		if (performance.now() >= deadline) throw new SourceTimeout();
		if (++entries > 20000) throw new Error("The chezmoi source is too large to check");
	};
	const control = (file: string) => {
		const text = readControl(file, remainingBytes);
		remainingBytes -= Buffer.byteLength(text);
		// A directive can change the template delimiters.
		if (text.includes("{{") || text.includes("chezmoi:template:")) throw new SourceRule();
		return text;
	};
	const rules = (read: () => void) => {
		try { read(); }
		catch (error) { if (!aliasesOnly || !(error instanceof SourceRule)) throw error; }
	};
	const pending = [{ source: sourceRoot, target: dest, paths }];
	while (pending.length) {
		const dir = pending.pop()!;
		// Compare each target by its own spelling and through destination links.
		const touching = (target: string, link = false) => {
			const direct = ownershipKey(target), resolved = ownershipKey(resolvedAddress(target, link));
			const keys = direct === resolved ? [direct] : [direct, resolved];
			let near = dir.paths.filter(candidate => keys.some(key => sameTree(candidate.key, key)));
			// Kit writes through a deployed link, so the link and the paths below it are checked where it reaches.
			if (link && deployedLink(target)) near = near.filter(candidate => !candidate.behind || !keys.some(key => isUnder(candidate.key, key)));
			const inside = near.filter(candidate => !keys.includes(candidate.key) && keys.some(key => isUnder(candidate.key, key)));
			const hit = aliasesOnly
				? near.filter(candidate => keys.length > 1 && sameTree(candidate.key, resolved) && !sameTree(candidate.key, direct))
				: near;
			return { near, inside, hit };
		};
		const owned = (target: string, hit: readonly Pending[], file?: string): never => {
			const source = file && safeSource({ absolute: target, sourceAbsolute: file, sourceRelative: path.relative(sourceRoot, file) });
			throw new ChezmoiOwnerRefusal({ status: "managed", path: target, ...(source && { source }) }, hit[0].path);
		};
		const removals = (text: string) => {
			for (let line of text.split("\n")) {
				line = line.replace(/(?:^|[ \t\f\r]+)#.*$/, "").replace(/^[ \t\f\r]+|[ \t\f\r]+$/g, "");
				if (!line || line.startsWith("!")) continue;
				const parts = line.split("/");
				const complex = parts.findIndex(part => part === "." || part === ".." || !/^[\p{L}\p{N}._ -]+$/u.test(part));
				const target = path.join(dir.target, ...(complex === -1 ? parts : parts.slice(0, complex)));
				const { near, hit } = touching(target);
				if (complex !== -1 && near.length) throw new SourceRule(near[0].path);
				if (hit.length) owned(target, hit);
			}
		};
		const externals = (file: string, format: string) => {
			const text = control(file);
			let data: unknown;
			try {
				data = format === "toml" ? Bun.TOML.parse(text) : format === "json" ? JSON.parse(text)
					: format === "jsonc" ? Bun.JSONC.parse(text) : Bun.YAML.parse(text);
			} catch { throw new SourceRule(); }
			if (!isMap(data)) throw new SourceRule();
			for (const [key, value] of Object.entries(data)) {
				// chezmoi decodes field names without regard to case.
				const overrides = isMap(value) ? Object.entries(value).filter(([field]) => field.toLowerCase() === "targetpath").map(([, override]) => override) : [];
				if (!key || !relativePath(key) || overrides.some(override => typeof override !== "string" || !override)) throw new SourceRule();
				const targets = [path.join(dir.target, key)];
				for (const override of overrides as string[]) targets.push(path.resolve(dir.target, override), path.resolve(dest, override));
				for (const target of targets) {
					const { hit } = touching(target);
					if (hit.length) owned(target, hit);
				}
			}
		};
		let handle: fs.Dir | undefined;
		try {
			handle = fs.opendirSync(dir.source);
			try {
				for (let entry = handle.readSync(); entry; entry = handle.readSync()) {
					count();
					const file = path.join(dir.source, entry.name);
					if (entry.name === ".chezmoiremove" || entry.name === ".chezmoiremove.tmpl") {
						rules(() => removals(control(file)));
						continue;
					}
					if (entry.name.startsWith(".chezmoiexternal.")) {
						const format = /^\.chezmoiexternal\.(toml|yaml|yml|json|jsonc)(?:\.tmpl)?$/.exec(entry.name)?.[1];
						rules(() => {
							if (!format) throw new SourceRule();
							externals(file, format);
						});
						continue;
					}
					if (entry.name === ".chezmoiexternals") {
						rules(() => {
							if (!entry.isDirectory()) throw new SourceRule();
							for (const child of fs.readdirSync(file, { withFileTypes: true })) {
								count();
								if (child.name.startsWith(".")) continue;
								const kind = /\.(toml|yaml|yml|json|jsonc)(?:\.tmpl)?$/.exec(child.name)?.[1];
								if (!kind || !child.isFile()) throw new SourceRule();
								externals(path.join(file, child.name), kind);
							}
						});
						continue;
					}
					if (entry.name.startsWith(".")) continue;
					const linked = entry.isSymbolicLink();
					let directory = entry.isDirectory();
					if (linked) {
						try { directory = fs.statSync(file).isDirectory(); }
						catch { directory = false; }
					}
					if (!directory && entry.name.startsWith("run_")) continue;
					for (const [name, owns] of sourceNames(entry.name, directory, setup)) {
						const target = path.join(dir.target, name), { near, inside, hit } = touching(target, !directory && entry.name.startsWith("symlink_"));
						if (!near.length) continue;
						if (directory && linked) {
							rules(() => { throw new SourceRule(near[0].path); });
							continue;
						}
						const plain = directory && !owns;
						if (hit.length && !(plain && hit.every(candidate => inside.includes(candidate)))) owned(target, hit, directory ? undefined : file);
						if (plain && inside.length) pending.push({ source: file, target, paths: inside });
					}
				}
			} finally { handle.closeSync(); }
		} catch (error) {
			if (error instanceof ChezmoiOwnerRefusal) throw error;
			// A configured source folder that does not exist yet holds no entries.
			if (!handle && dir.source === sourceRoot && (error as NodeJS.ErrnoException).code === "ENOENT") return;
			const cause = error instanceof SourceTimeout ? "timeout" : error instanceof SourceRule ? "rule" : "error";
			const file = error instanceof SourceRule && error.file || dir.paths[0].path;
			throw new ChezmoiOwnerRefusal({ status: "unknown", path: file, cause });
		}
	}
}

/**
 * Check the paths of one plan or write preflight, with no reuse between calls.
 * Kit writes each `through` path through a link, at a real path that is in
 * `files` too. Only a deployed chezmoi link into a shared source folder allows that.
 */
export function checkHostOwners(home: string, files: readonly string[], through: readonly string[] = [], entriesOnly = false) {
	const all = [...files, ...through];
	if (!all.length) return;
	const env: NodeJS.ProcessEnv = { ...process.env, HOME: home };
	const dirs = chezmoiDirs(home, env);
	const behindLink = (file: string): never => { throw new KitRefusal(`A symbolic link changes the write path: ${file}`, ["Open source"]); };
	if (!hasChezmoiSetup(home, dirs)) {
		if (through.length) behindLink(through[0]);
		return;
	}
	let failure: UnknownCause | undefined;
	const unknown = (file: string, cause: UnknownCause = failure ?? "error"): never => {
		throw new ChezmoiOwnerRefusal({ status: "unknown", path: file, cause });
	};
	const executable = Bun.which("chezmoi");
	if (!executable) return unknown(all[0], "no-chezmoi");
	if (Object.keys(env).some(key => /^(DYLD_|LD_)/.test(key) && env[key])) return unknown(all[0], "no-sandbox");
	const deadline = performance.now() + discoveryLimit(3000);
	const ask = (args: string[]) => isolatedRun(home, executable, env, args, Math.floor(deadline - performance.now()));
	const query = (args: string[]) => {
		const answer = ask(args);
		if ("text" in answer) return answer.text;
		failure ??= answer.cause;
		return null;
	};
	const setup = readSetup(query);
	if (!setup) return unknown(all[0]);
	const rows = readManaged(ask, setup);
	if (typeof rows === "string") return unknown(all[0], rows);

	const destinations = new Map<string, Managed>(), descendants = new Map<string, Managed>();
	const key = ownershipKey;
	for (const [target, row] of rows) {
		const physical = resolvedAddress(target, linkEntry(row.sourceRelative));
		for (const address of physical === target ? [target] : [target, physical]) {
			destinations.set(key(address), row);
			for (let dir = path.dirname(address); ; dir = path.dirname(dir)) {
				const id = key(dir);
				if (descendants.has(id)) break;
				descendants.set(id, row);
				if (dir === path.dirname(dir)) break;
			}
		}
	}
	const match = (file: string, row: Managed) => {
		const source = safeSource(row);
		throw new ChezmoiOwnerRefusal({ status: "managed", path: row.absolute, ...(source && { source }) }, file);
	};
	const dest = canonicalPath(setup.dest), source = canonicalPath(setup.source);
	// A shared folder counts only while chezmoi still declares the deployed link that reaches it.
	const declared = new Map<string, boolean>();
	const current = (link: string) => {
		let ok = declared.get(link);
		if (ok === undefined) {
			const text = query(["cat", "--", link]);
			if (text === null) return unknown(link);
			let actual: string | undefined;
			try { actual = fs.readlinkSync(link); }
			catch { /* A removed link is not current. */ }
			// Compare the raw link text. Resolving `..` first could hide a link that reaches somewhere else.
			ok = actual !== undefined && text.replace(/\n$/, "") === actual;
			declared.set(link, ok);
		}
		return ok;
	};
	// Folded names only refuse. Allowing a write needs the exact real paths.
	const shared = sharedLinks(rows.values(), source).map(({ link, reached }) => ({ link, links: [link, resolvedAddress(link, true)], reached }));
	const inShared = (file: string) => shared.some(folder => isUnder(file, folder.reached) && current(folder.link));
	for (const file of through) {
		// The link must be a deployed chezmoi link on the path, and the bytes must stay in the folder that it reaches.
		const reached = realPath(file);
		if (!shared.some(folder => folder.links.some(link => isUnder(file, link)) && isUnder(reached, folder.reached) && current(folder.link)))
			behindLink(file);
	}
	const sources = [setup.source, canonicalPath(setup.source)];
	const protectedRoots = [...sources, ...dirs.config.flatMap(dir => [dir, canonicalPath(dir)])];
	const candidates: Candidate[] = [];
	const checks = [...files.map(file => ({ file, behind: false })), ...through.map(file => ({ file, behind: true }))];
	for (const { file, behind } of checks) {
		const physical = resolvedAddress(file, entriesOnly);
		// chezmoi owns a deployed link, not what Kit writes through it. The real path is checked as one of `files`.
		const reachedBy = (row?: Managed) => behind && row !== undefined && linkEntry(row.sourceRelative) && deployedLink(row.absolute);
		for (const address of behind || file === physical ? [file] : [file, physical]) {
			const id = key(address), row = destinations.get(id), inside = inShared(address);
			const managed = row && !reachedBy(row) ? row : descendants.get(id);
			if (managed) match(file, managed);
			for (let dir = path.dirname(address); ; dir = path.dirname(dir)) {
				const row = destinations.get(key(dir));
				// No destination above chezmoi's own source folder owns a shared folder in it.
				const skip = reachedBy(row) || inside && isUnder(source, dir);
				if (row && !skip && (hasExact(row) || !ordinaryDirectory(row))) match(file, row);
				if (dir === path.dirname(dir)) break;
			}
			for (const root of protectedRoots) {
				if (!sameTree(id, key(root)) || sources.includes(root) && inside) continue;
				throw new ChezmoiOwnerRefusal({ status: "managed", path: root }, file);
			}
		}
		// A destination link can reach a path outside the destination too.
		candidates.push({ path: file, physical, behind, shared: inShared(physical) });
	}
	if (!candidates.length) return;

	// `managed` stops when an entry cannot be built (`readManaged`). For existing
	// files, `unmanaged` proves absence with chezmoi's own ignore rules.
	// Prove every unlisted ancestor as well, since it could be an exact directory.
	const unlisted = new Set<string>();
	const existing: Candidate[] = [], prospective: Candidate[] = [];
	for (const candidate of candidates) {
		const { path: file, physical } = candidate;
		try {
			// chezmoi does not list its own source, so `unmanaged` cannot prove a shared folder. The walk reads the names there.
			if (candidate.behind || candidate.shared || physical === dest || !isUnder(physical, dest)
				|| !fs.lstatSync(physical, { throwIfNoEntry: false })?.isFile()) {
				prospective.push(candidate);
				continue;
			}
		} catch { return unknown(file, "error"); }
		existing.push(candidate);
		for (let dir = physical; dir !== dest; dir = path.dirname(dir)) {
			if (!destinations.has(key(dir))) unlisted.add(path.join(setup.dest, path.relative(dest, dir)));
		}
	}
	let proven = !existing.length;
	if (!proven) {
		const output = query(["unmanaged", "--path-style=absolute", "-0", "--", ...unlisted]);
		if (output?.endsWith("\0")) {
			const listed = new Set(output.slice(0, -1).split("\0"));
			proven = listed.size === unlisted.size && [...unlisted].every(file => listed.has(file));
		}
	}
	checkSourceTree(setup, dest, proven ? prospective : candidates, deadline);
	// chezmoi did not list a file that has no source entry Kit can read.
	if (!proven) unknown(existing[0].path);
	checkSourceTree(setup, dest, existing, deadline, true);
}

function ordinaryDirectory(row: Managed) {
	if (!row.sourceRelative || row.sourceRelative.split(path.sep).some(part =>
		/^(?:(?:private|readonly|dot)_)*(external|remove)_/.test(part))) return false;
	try { return fs.lstatSync(row.sourceAbsolute).isDirectory() && fs.statSync(row.absolute).isDirectory(); }
	catch { return false; }
}

function managedOwner(row: Managed): KitOwner {
	const parts = row.sourceRelative.split(path.sep);
	const file = parts.at(-1)!;
	let reason = file.endsWith(".tmpl") ? "chezmoi template"
		: parts.some(p => p.startsWith("exact_")) ? "chezmoi exact directory"
		: /^(?:(?:dot|private|executable|readonly|empty)_)*(encrypted|modify|run|symlink|create|remove)_/.test(file) ? "chezmoi special entry"
		: undefined;
	try {
		const stat = fs.lstatSync(row.sourceAbsolute);
		if (!stat.isFile() && !stat.isDirectory()) reason ??= "chezmoi does not own a plain source";
	} catch { reason ??= "chezmoi external or missing source"; }
	return { kind: "chezmoi", root: row.absolute, source: row.sourceAbsolute, writable: !reason, ...(reason && { reason }) };
}

export function ownerIndex(options: { home: string; kitFolder: string; kitTrusted: boolean; localShelf: string; consent(file: string): string | undefined; chezmoi?: string | false }, notices: KitNotice[]) {
	const executable = options.chezmoi === false ? undefined : options.chezmoi ?? Bun.which("chezmoi");
	const managed = executable ? managedPaths(options.home, executable) : undefined;
	if (managed === null) notices.push({ ownerCheckFailed: true, message: "Cannot check the chezmoi owner map without running outside the sandbox" });
	const managedRoots = new Map<string, Managed>();
	for (const [target, row] of managed ?? []) {
		try { if (fs.lstatSync(row.sourceAbsolute).isDirectory()) managedRoots.set(target, row); }
		catch { /* A stale source cannot establish directory ownership. */ }
	}
	const gitRoots = new Map<string, string | null>();
	function gitRoot(dir: string): string | null {
		const previous = gitRoots.get(dir);
		if (previous !== undefined) return previous;
		const parent = path.dirname(dir);
		const root = fs.existsSync(path.join(dir, ".git")) ? dir : parent !== dir ? gitRoot(parent) : null;
		gitRoots.set(dir, root);
		return root;
	}
	const kit = canonicalPath(options.kitFolder);
	const agents = path.join(options.home, ".agents");
	let installed: Set<string> | null | undefined;
	// A row with a source path names the source folder: that path less its relative part.
	const named = [...managed?.values() ?? []].find(row => row.sourceRelative && row.sourceAbsolute.endsWith(path.sep + row.sourceRelative));
	const shared = named && managed ? sharedLinks(managed.values(), canonicalPath(named.sourceAbsolute.slice(0, -named.sourceRelative.length - 1))) : [];
	return (target: string, bundle: string, isPackage = false, kind?: KitKind, brokenLink = false): KitOwner => {
		if (isPackage) return { kind: "package", root: bundle, writable: false, reason: "Installed omp package" };
		const skill = kind === "skill" && path.basename(target) === "SKILL.md" && path.dirname(path.dirname(target)) === path.join(bundle, "skills");
		if (bundle === agents && skill) {
			if (installed === undefined) {
				try { installed = globalSkillNames(options.home); }
				catch (error) {
					installed = null;
					notices.push({ kind: "skills-lock", path: agents, message: error instanceof KitRefusal ? error.message : "Cannot read the skills CLI lock" });
				}
			}
			if (!installed) return { kind: "unknown", root: agents, writable: false, reason: "Cannot check the skills CLI lock" };
			if (installed.has(path.basename(path.dirname(target))))
				return { kind: "skills-cli", root: agents, writable: false, reason: "Installed by npx skills" };
		}
		const link = skill ? path.dirname(target) : target;
		const direct = managed?.get(target) ?? (skill && managed?.has(link) && deployedLink(link) ? managed.get(link) : undefined);
		if (direct) return managedOwner(direct);
		const real = canonicalPath(target);
		const linked = real !== target;
		for (let dir = path.dirname(target); dir !== path.dirname(dir); dir = path.dirname(dir)) {
			const row = managedRoots.get(dir);
			if (!row) continue;
			const owner = managedOwner(row);
			if (!owner.writable) return owner;
			break;
		}
		const realOwner = linked ? managed?.get(real) : undefined;
		if (realOwner) return managedOwner(realOwner);
		// realpath cannot resolve a dangling link. Keep the entry visible so it can still be removed.
		if (brokenLink && !linked) return { kind: "unknown", root: bundle, link, writable: false, reason: "Broken link" };
		if (linked) {
			const stow = process.env.STOW_DIR;
			const stowRoot = stow && canonicalPath(path.resolve(stow));
			if (stowRoot && isUnder(real, stowRoot) && real !== stowRoot) {
				const name = path.relative(stowRoot, real).split(path.sep, 1)[0];
				return { kind: "stow", root: path.join(stowRoot, name), source: real, writable: true };
			}
			for (let dir = path.dirname(real); dir !== path.dirname(dir); dir = path.dirname(dir)) {
				if (path.basename(path.dirname(dir)) === "stow") return { kind: "stow", root: dir, source: real, writable: true };
			}
			// Kit changes a file behind a deployed chezmoi link into a shared source folder. Other links stay read-only.
			const behindShared = shared.some(({ link, reached }) =>
				(isUnder(target, link) || isUnder(target, resolvedAddress(link, true))) && isUnder(real, reached));
			if (!behindShared && !isUnder(real, kit)) {
				const repo = gitRoot(path.dirname(real));
				if (repo && link !== bundle && (skill || /\.mdc?$/.test(link)) && deployedLink(link) && canonicalPath(path.dirname(link)) === path.dirname(link))
					return { kind: "unknown", root: repo, link, source: real, writable: false, reason: `Link to the ${path.basename(repo)} repo` };
				return { kind: "unknown", root: bundle, source: real, writable: false, reason: "Link to an unverified owner" };
			}
		}
		if (managed === null && isUnder(real, options.home)) return { kind: "unknown", root: bundle, writable: false, reason: "chezmoi ownership not checked" };
		if (isUnder(real, options.localShelf)) return { kind: "kit", root: options.localShelf, writable: true };
		const allowed = options.consent(real);
		if (isUnder(real, kit)) {
			if (options.kitTrusted) return { kind: "kit", root: kit, writable: true };
			return allowed ? { kind: "consented", root: allowed, writable: true }
				: { kind: "unmanaged", root: bundle, writable: false, reason: "No consent on this host" };
		}
		const git = gitRoot(target === bundle ? real : path.dirname(real));
		if (git) return { kind: "git", root: git, writable: true };
		return allowed ? { kind: "consented", root: allowed, writable: true }
			: { kind: "unmanaged", root: bundle, writable: false, reason: "No consent on this host" };
	};
}
