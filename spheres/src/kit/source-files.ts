import * as fs from "node:fs";
import * as path from "node:path";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { errno, refuse, sync, under } from "./engine/disk";
import { blobs, gitFiles, TREE_BYTES, type GitFile } from "./source-git";

export interface SkillFile { path: string; mode: string; script: boolean }
export interface Skill { name: string; path: string; files: SkillFile[]; stacks?: string[] }
interface File { mode: string; bytes: Buffer }
export type Files = Map<string, File>;
const MAX_PATHS = 12_000;
const decoder = new TextDecoder("utf-8", { fatal: true });
const STACK_TAGS: Record<string, true> = { nextjs: true, tanstack: true, typescript: true, javascript: true, rust: true, go: true, python: true };
const byPath = (a: string, b: string) => a < b ? -1 : a === b ? 0 : 1;

function safePart(name: string) {
	return name && !/[\\/\p{Cc}]/u.test(name) && name !== "." && name !== ".." && name.toLowerCase() !== ".git" && Buffer.byteLength(name) <= 255;
}

export function script(name: string, mode: string) {
	return mode === "100755" || /(?:^|\/)scripts\//i.test(name) || /\.(?:[cm]?[jt]sx?|sh|bash|zsh|fish|ps1|py|rb|pl|lua|luau|awk|exe|bat|cmd|wasm)$/i.test(name);
}

function text(file?: File) {
	if (!file || file.mode === "120000" || file.bytes.includes(0)) return undefined;
	try { return decoder.decode(file.bytes); } catch { return undefined; }
}

function front(file?: File) {
	return /^(?:\uFEFF)?---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/.exec(text(file) ?? "")?.[1];
}

/** The name agents load, or none for a skill its own file turns off. */
export function installedName(file: File | undefined, folder: string) {
	const text = front(file);
	if (text) {
		try {
			const parsed = Bun.YAML.parse(text);
			if (parsed && typeof parsed === "object" && "enabled" in parsed && parsed.enabled === false) return;
			if (parsed && typeof parsed === "object" && "name" in parsed && typeof parsed.name === "string" && parsed.name.trim()) return parsed.name.trim();
		} catch { /* The folder name is the fallback for invalid metadata. */ }
	}
	return folder;
}

export function discover(repo: string, commit: string) {
	const files = gitFiles(repo, commit);
	const entries = files.filter(row => path.posix.basename(row.path) === "SKILL.md" && row.mode.startsWith("100"));
	if (entries.length > 256 || entries.some(entry => entry.size > 256 * 1024)) refuse("The source exceeds Kit's skill metadata limit");
	const manifests = blobs(repo, entries);
	const index = new Map<string, Skill>();
	for (const entry of entries) {
		const folder = path.posix.dirname(entry.path), name = path.posix.basename(folder);
		const frontMatter = front({ bytes: manifests.get(entry.oid)!, mode: entry.mode });
		let named: string | undefined;
		let stacks: string[] | undefined;
		if (frontMatter) {
			try {
				const parsed = Bun.YAML.parse(frontMatter);
				if (parsed && typeof parsed === "object" && "name" in parsed && typeof parsed.name === "string") named = parsed.name.trim();
				const tags = parsed && typeof parsed === "object" && "x-simul-stacks" in parsed && parsed["x-simul-stacks"];
				if (Array.isArray(tags)) stacks = [...new Set(tags.slice(0, 32).filter((tag): tag is string =>
					typeof tag === "string" && Object.hasOwn(STACK_TAGS, tag)))].sort();
			} catch { /* The folder name is the fallback for invalid metadata. */ }
		}
		const display = named || (name === "." ? "" : name);
		if (!safePart(display) || display.startsWith(".") || folder !== "." && !folder.split("/").every(safePart)) continue;
		index.set(folder, { name: display, path: folder, files: [], ...(stacks?.length && { stacks }) });
	}
	if (index.size) for (const file of files) {
		for (let folder = path.posix.dirname(file.path); ; folder = path.posix.dirname(folder)) {
			const skill = index.get(folder);
			if (skill) {
				const rel = path.posix.relative(folder, file.path);
				skill.files.push({ path: rel, mode: file.mode, script: script(rel, file.mode) });
			}
			if (folder === ".") break;
		}
	}
	return { files, skills: [...index.values()] };
}

export function skillFiles(repo: string, tree: GitFile[], skills: Skill[]): Files {
	const list: [string, GitFile][] = [];
	const names = new Set<string>();
	const index = new Map(tree.map(entry => [entry.path, entry]));
	let bytes = 0;
	for (const skill of skills) {
		const name = skill.name.normalize("NFC").toLowerCase();
		if (names.has(name)) refuse(`More than one chosen skill has the name ${skill.name}`);
		names.add(name);
		for (const file of skill.files) {
			const entry = index.get(path.posix.join(skill.path, file.path))!;
			if (entry.mode === "160000") refuse(`Kit does not copy a submodule: ${entry.path}`);
			if (!file.path.split("/").every(safePart)) refuse(`The source contains an invalid path: ${entry.path}`);
			bytes += entry.size;
			if (bytes > TREE_BYTES || list.length >= MAX_PATHS) refuse("The selected skills exceed Kit's size limit");
			list.push([`${skill.name}/${file.path}`, entry]);
		}
	}
	const contents = blobs(repo, list.map(([, entry]) => entry));
	return new Map(list.map(([name, file]) => [name, { mode: file.mode, bytes: contents.get(file.oid)! }]));
}

export function diskSkills(root: string): Files {
	const files: Files = new Map();
	let bytes = 0, count = 0;
	const visit = (rel: string) => {
		const file = path.join(root, rel);
		const info = fs.lstatSync(file);
		if (++count > MAX_PATHS || bytes + info.size > TREE_BYTES) refuse("The skill folder exceeds Kit's size limit");
		if (info.isDirectory()) {
			for (const name of fs.readdirSync(file).sort(byPath)) {
				if (!safePart(name)) refuse(`The skill folder contains an invalid path: ${name}`);
				visit(path.join(rel, name));
			}
		} else if (info.isSymbolicLink()) {
			const target = Buffer.from(fs.readlinkSync(file));
			bytes += target.length;
			files.set(rel, { mode: "120000", bytes: target });
		} else if (info.isFile()) {
			const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
			try {
				const current = fs.fstatSync(fd);
				if (!current.isFile() || current.dev !== info.dev || current.ino !== info.ino || current.size !== info.size)
					refuse(`The skill file changed: ${file}`);
				const content = Buffer.allocUnsafe(info.size);
				let offset = 0;
				while (offset < content.length) {
					const read = fs.readSync(fd, content, offset, content.length - offset, null);
					if (!read) refuse(`The skill file changed: ${file}`);
					offset += read;
				}
				if (fs.fstatSync(fd).ctimeMs !== info.ctimeMs) refuse(`The skill file changed: ${file}`);
				bytes += content.length;
				files.set(rel, { mode: info.mode & 0o111 ? "100755" : "100644", bytes: content });
			} finally { fs.closeSync(fd); }
		} else refuse(`Kit does not copy this kind of file: ${file}`);
	};
	visit("");
	return files;
}

export function fingerprint(files: Files) {
	const hash = createHash("sha256");
	for (const name of [...files.keys()].sort(byPath)) {
		const { mode, bytes } = files.get(name)!;
		hash.update(`${name}\0${mode}\0${bytes.length}\0`);
		hash.update(bytes);
	}
	return hash.digest("hex");
}

export function materialize(root: string, files: Files) {
	const dirs = new Set<string>([root]);
	const spelling = new Map<string, string>();
	const links = [];
	let size = 0;
	for (const [rel, file] of files) {
		if (!rel.split("/").every(safePart)) refuse(`The skill path is invalid: ${rel}`);
		size += file.bytes.length;
		if (size > TREE_BYTES || files.size > MAX_PATHS) refuse("The generation exceeds Kit's size limit");
		let part = rel;
		while (part !== ".") {
			const key = part.normalize("NFC").toLowerCase();
			const old = spelling.get(key);
			if (old && old !== part) refuse(`Skill paths differ only in case or Unicode spelling: ${old}, ${part}`);
			spelling.set(key, part);
			part = path.dirname(part);
		}
		const location = path.join(root, rel);
		const parent = path.dirname(location);
		if (!dirs.has(parent)) {
			fs.mkdirSync(parent, { recursive: true, mode: 0o700 });
			for (let dir = parent; !dirs.has(dir); dir = path.dirname(dir)) dirs.add(dir);
		}
		if (file.mode === "120000") {
			const target = decoder.decode(file.bytes);
			const skill = path.join(root, rel.split("/")[0]);
			if (!target || path.isAbsolute(target) || /[\\\p{Cc}]/u.test(target) || !under(path.resolve(parent, target), skill))
				refuse(`The link leaves its skill folder: ${rel}`);
			links.push({ location, target, skill });
		} else {
			fs.writeFileSync(location, file.bytes, { flag: "wx", mode: file.mode === "100755" ? 0o755 : 0o644 });
			fs.chmodSync(location, file.mode === "100755" ? 0o755 : 0o644);
			sync(location);
		}
	}
	for (const { location, target } of links) fs.symlinkSync(target, location);
	for (const { location, skill } of links) {
		let target: string;
		try { target = fs.realpathSync(location); }
		catch (error) { if (["ENOENT", "ELOOP", "ENOTDIR"].includes(errno(error) ?? "")) refuse(`The skill link has no usable target: ${location}`); throw error; }
		if (!under(target, skill)) refuse(`The link leaves its skill folder: ${location}`);
	}
	for (const dir of [...dirs].reverse()) sync(dir);
}

function equal(a?: File, b?: File) {
	return a === b || Boolean(a && b && a.mode === b.mode && a.bytes.equals(b.bytes));
}

function mergeFile(a: File, b: File, c: File, scratch: string): File | undefined {
	if (a.mode === "120000" || b.mode === "120000" || c.mode === "120000" || b.mode !== a.mode && c.mode !== a.mode && b.mode !== c.mode) return;
	const mode = b.mode === a.mode ? c.mode : b.mode;
	if (a.bytes.equals(b.bytes) || b.bytes.equals(c.bytes)) return { mode, bytes: c.bytes };
	if (a.bytes.equals(c.bytes)) return { mode, bytes: b.bytes };
	if (text(a) === undefined || text(b) === undefined || text(c) === undefined) return;
	const files = [b, a, c].map(({ bytes }, i) => {
		const file = path.join(scratch, `merge-${i}`);
		fs.writeFileSync(file, bytes, { mode: 0o600 });
		return file;
	});
	const run = spawnSync("git", ["merge-file", "-p", "--", ...files], { cwd: scratch,
		env: { PATH: "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin", HOME: "/var/empty", GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" },
		maxBuffer: TREE_BYTES, timeout: 1000 });
	return run.status === 0 ? { mode, bytes: run.stdout } : undefined;
}

export interface Change {
	skill: string; path: string; key: string; status: "added" | "removed" | "changed";
	beforeMode?: string; mode?: string; script: boolean; conflict?: true; mine?: string; theirs?: string;
}

function fileIsScript(name: string, file: File | undefined) {
	return Boolean(file && (script(name, file.mode) || file.bytes[0] === 35 && file.bytes[1] === 33));
}

function textChange(name: string, before: File | undefined, after: File | undefined) {
	if (equal(before, after)) return true;
	return /\.(?:md|markdown|txt|text)$/i.test(name) && !fileIsScript(name, before) && !fileIsScript(name, after) &&
		(!before || text(before) !== undefined) && (!after || text(after) !== undefined) &&
		(!before || !after || before.mode === after.mode) && (name !== "SKILL.md" || front(before) === front(after));
}

export function combine(base: Files, local: Files, next: Files, scratch: string, choices: Record<string, unknown>, showSides: boolean) {
	const files: Files = new Map(), changes: Change[] = [];
	let textOnly = true, unresolved = 0;
	fs.mkdirSync(scratch, { recursive: true, mode: 0o700 });
	for (const key of [...new Set([...base.keys(), ...local.keys(), ...next.keys()])].sort(byPath)) {
		const [a, b, c] = [base.get(key), local.get(key), next.get(key)];
		const upstream = !equal(a, c);
		let merged: File | undefined;
		let conflict = false;
		if (!upstream || equal(b, c)) merged = b;
		else if (equal(a, b)) merged = c;
		else if (a && b && c) {
			merged = mergeFile(a, b, c, scratch);
			conflict = !merged;
		} else conflict = true;
		const split = key.indexOf("/"), skill = key.slice(0, split), name = key.slice(split + 1);
		if (upstream) {
			const choice = conflict && Object.hasOwn(choices, key) && choices[key];
			if (choice === "mine") merged = b;
			else if (choice === "theirs") merged = c;
			else if (conflict) unresolved++;
			const proposed = conflict && !choice ? c : merged;
			const change: Change = { skill, path: name, key, status: b ? proposed ? "changed" : "removed" : proposed ? "added" : "removed",
				beforeMode: b?.mode, mode: proposed?.mode, script: fileIsScript(name, a) || fileIsScript(name, c) || fileIsScript(name, b) || fileIsScript(name, proposed),
				...(conflict && { conflict: true }) };
			if (showSides) {
				const compare = path.join(scratch, createHash("sha256").update(key).digest("hex"));
				fs.mkdirSync(compare, { mode: 0o700 });
				// Conflicts show the two alternatives. A clean merge shows what Apply will actually write.
				for (const [side, file] of [["mine", b], ["theirs", conflict ? c : proposed]] as const) {
					if (!file) continue;
					const location = path.join(compare, `${side}${path.extname(name).slice(0, 15)}`);
					fs.writeFileSync(location, file.bytes, { mode: 0o600 });
					change[side] = location;
				}
			}
			changes.push(change);
			if (conflict || !textChange(name, a, c) || !textChange(name, b, merged)) textOnly = false;
		}
		if (merged) files.set(key, merged);
	}
	return { files, changes, textOnly, unresolved };
}
