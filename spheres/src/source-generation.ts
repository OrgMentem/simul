import * as fs from "node:fs";
import * as path from "node:path";
import { createHash, randomUUID } from "node:crypto";
import { dlopen } from "bun:ffi";
import { isMap, type SpheresFile } from "./spheres-file";

export const SOURCE_RECORD = "kit-source.json";
export const SOURCE_DRAFT_MARKER = ".kit-source-draft";
export const GENERATION_ID = /^[a-f0-9]{40}-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const leaseFile = ".lease";
let kernel: { symbols: { flock(fd: number, how: number): number } } | undefined;
const leased = new Set<string>();

export function sourceRecord(bundle: string) {
	const marker = path.join(bundle, SOURCE_RECORD);
	let fd: number;
	try { fd = fs.openSync(marker, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK); }
	catch (error) {
		const code = (error as NodeJS.ErrnoException).code;
		return (code === "ENOENT" || code === "ENOTDIR") && !fs.existsSync(path.join(bundle, SOURCE_DRAFT_MARKER)) ? undefined : null;
	}
	try {
		const info = fs.fstatSync(fd);
		if (!info.isFile() || info.size > 64 * 1024) return null;
		const record = JSON.parse(fs.readFileSync(fd, "utf8"));
		return record?.kind === "kit-source" && record.version === 1 ? record as { id: string; generation: string; remote?: unknown; removed?: boolean } : undefined;
	} catch { return null; }
	finally { fs.closeSync(fd); }
}

export function managedSourceAt(file: string) {
	for (let folder = file; ; folder = path.dirname(folder)) {
		if (sourceRecord(folder) !== undefined) return true;
		if (folder === path.dirname(folder)) return false;
	}
}

/** Missing marker: ordinary bundle. Inactive marker: do not fall back to its folder. */
export function sourceGeneration(bundle: string): string | null | undefined {
	const record = sourceRecord(bundle);
	if (!record) return record;
	if (record.removed || typeof record.generation !== "string" || !GENERATION_ID.test(record.generation)) return null;
	const folder = path.join(bundle, "generations", record.generation, "skills");
	try {
		const physical = fs.realpathSync(folder);
		return physical === path.join(fs.realpathSync(bundle), "generations", record.generation, "skills") && fs.statSync(physical).isDirectory() ? physical : null;
	} catch { return null; }
}

export function sourceDenies(policy: SpheresFile, id: string, spheres: readonly string[]) {
	const editor = policy.present && isMap(policy.raw.editors) && policy.raw.editors.simul;
	const all = isMap(editor) && editor.source_skill_denies;
	const rows = isMap(all) && Object.hasOwn(all, id) && all[id];
	const denied = new Set<string>();
	if (isMap(rows)) for (const sphere of spheres) {
		const names = Object.hasOwn(rows, sphere) && rows[sphere];
		if (Array.isArray(names)) for (const name of names) if (typeof name === "string") denied.add(name);
	}
	return denied;
}

export function scopedSourceSkills(bundle: string, policy: SpheresFile, spheres: readonly string[], pin = false) {
	const skills = sourceGeneration(bundle);
	if (!skills) return skills;
	if (pin && pinSourceGeneration(skills) === null) return null;
	const record = sourceRecord(bundle);
	if (!record) return null;
	const denied = sourceDenies(policy, record.id, spheres);
	if (!denied.size) return skills;
	const shown = fs.readdirSync(skills, { withFileTypes: true }).filter(row => row.isDirectory() && !denied.has(row.name) && !row.name.startsWith("."))
		.map(row => row.name).sort();
	const generation = path.dirname(skills), hash = createHash("sha256").update(JSON.stringify(shown)).digest("hex");
	const view = path.join(generation, `view-${hash}`);
	if (!fs.lstatSync(view, { throwIfNoEntry: false })) {
		const temp = path.join(generation, `.view-${randomUUID()}`);
		fs.mkdirSync(temp, { mode: 0o700 });
		try {
			for (const name of shown) fs.symlinkSync(`../skills/${name}`, path.join(temp, name));
			try { fs.renameSync(temp, view); }
			catch (error) { if (!["EEXIST", "ENOTEMPTY"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error; }
		} finally { fs.rmSync(temp, { recursive: true, force: true }); }
	}
	return fs.lstatSync(view).isDirectory() ? view : null;
}

export function leaseGeneration(folder: string, exclusive: boolean) {
	const lease = path.join(folder, leaseFile);
	let fd: number;
	try { fd = fs.openSync(lease, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK); }
	catch (error) { if ((error as NodeJS.ErrnoException).code === "ENOENT") return; throw error; }
	try {
		const inode = fs.fstatSync(fd, { bigint: true });
		kernel ??= dlopen(process.platform === "darwin" ? "/usr/lib/libSystem.B.dylib" : "libc.so.6", { flock: { args: ["i32", "i32"], returns: "i32" } });
		if (inode.isFile() && kernel.symbols.flock(fd, (exclusive ? 2 : 1) | 4) === 0) {
			const current = fs.lstatSync(lease, { bigint: true, throwIfNoEntry: false });
			if (current?.ino === inode.ino && current.dev === inode.dev) return fd;
		}
	} catch (error) { fs.closeSync(fd); throw error; }
	fs.closeSync(fd);
}

export function pinSourceGeneration(skills: string) {
	const folder = path.dirname(skills);
	if (leased.has(folder)) return skills;
	// The root and its child sessions can outlive a main-session reset. The OS closes the lease at process exit.
	if (leaseGeneration(folder, false) === undefined) return null;
	leased.add(folder);
	return skills;
}

export function createGenerationLease(folder: string) {
	fs.closeSync(fs.openSync(path.join(folder, leaseFile), "wx", 0o600));
}
