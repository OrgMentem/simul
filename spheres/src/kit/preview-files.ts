import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Scan, FileProjection } from "./engine/plan";
import { document, patch } from "./engine/fields";
import { real, under } from "./engine/disk";
import { KIT_ITEMS, kitAttachmentPath, kitFolderOf } from "../spheres-file";
import { MIRROR } from "./omp-host";

/** `sources`: the real folders and files whose planned content the mirror holds. omp reads
 * anything else, such as a project's own link into one of them, at its live path. */
export interface PreviewFiles { root: string; aliases: [original: string, preview: string][]; sources: string[] }

export const discoveryEntries: readonly string[] = KIT_ITEMS;
/** The entries omp lists with its ignore-aware walk. It reads the others' folders and files directly. */
const WALKED: readonly string[] = ["rules", "commands", "prompts"];

/*
 * omp's walk of a rules or commands folder starts at its real path and skips what an ignore file hides (pi-walker):
 * `.gitignore` and `.ignore` there and below, and, inside a repository, those of each folder up to the repository
 * root, the repository's `info/exclude` and the global excludes file. So the mirror holds each folder at the same
 * place below a repository mark, with the same ignore files.
 */
const marked = (dir: string) => [".git", ".jj"].some(name => fs.existsSync(path.join(dir, name)));

function repository(dir: string): string | undefined {
	for (; ; dir = path.dirname(dir)) {
		if (marked(dir)) return dir;
		if (path.dirname(dir) === dir) return;
	}
}

/** The path a git pointer file holds after `prefix`, against `base`; none when `file` is no such file. */
function pointer(file: string, prefix: string, base: string) {
	if (!fs.statSync(file, { throwIfNoEntry: false })?.isFile()) return;
	const text = fs.readFileSync(file, "utf8").replace(/[\r\n]+$/, "");
	if (text.startsWith(prefix) && text.length > prefix.length) return path.resolve(base, text.slice(prefix.length));
}

/**
 * The excludes file omp reads for the repository at `dir`, as git does: below `.git`, or, where `.git` is a file (a
 * linked worktree, a submodule), below the git folder it names, or that folder's `commondir`.
 */
function excludes(dir: string) {
	const dot = path.join(dir, ".git");
	if (!fs.statSync(dot, { throwIfNoEntry: false })?.isFile()) return path.join(dot, "info", "exclude");
	const own = pointer(dot, "gitdir: ", dir);
	if (!own) return;
	const common = fs.existsSync(path.join(own, "commondir")) ? pointer(path.join(own, "commondir"), "", own) : own;
	return common && path.join(common, "info", "exclude");
}

/** `from`'s repository mark and excludes, in the mirror's `to`. The mark also turns the global excludes on. */
function markRepository(from: string, to: string) {
	if (!marked(from)) return;
	fs.mkdirSync(path.join(to, ".git", "info"), { recursive: true, mode: 0o700 });
	const exclude = excludes(from);
	if (exclude && fs.statSync(exclude, { throwIfNoEntry: false })?.isFile()) fs.copyFileSync(exclude, path.join(to, ".git", "info", "exclude"));
}

/** The ignore rules of `dir` and each folder above it up to `top`, in the mirror's `preview` and above. */
function ignoreRules(top: string, dir: string, preview: string) {
	for (; ; dir = path.dirname(dir), preview = path.dirname(preview)) {
		fs.mkdirSync(preview, { recursive: true, mode: 0o700 });
		markRepository(dir, preview);
		for (const name of [".gitignore", ".ignore"]) {
			const file = path.join(dir, name);
			if (fs.statSync(file, { throwIfNoEntry: false })?.isFile()) fs.copyFileSync(file, path.join(preview, name));
		}
		if (dir === top) return;
	}
}

/** The folders omp reads as a project's own sources, in the project and each folder above it. */
export const nativeSources: readonly string[] = [".agents", ".agent", ".omp", ".claude", ".cursor", ".codex"];

/** Does a project's own source reach the mirrored files through a link? omp then reads the live
 * files, not the planned ones. Checks each native folder from the project up to `home`, its
 * inventory entries and their children, such as one linked skill. */
export function linksIntoMirror(folder: string, home: string, sources: readonly string[]): boolean {
	const into = (file: string) => {
		if (!fs.lstatSync(file, { throwIfNoEntry: false })?.isSymbolicLink()) return false;
		try { const target = fs.realpathSync(file); return sources.some(source => under(target, source)); }
		catch { return false; }
	};
	const children = (dir: string) => {
		try { return fs.statSync(dir).isDirectory() ? fs.readdirSync(dir) : []; }
		catch { return []; }
	};
	for (let dir = folder; ; dir = path.dirname(dir)) {
		for (const name of nativeSources) {
			const native = path.join(dir, name);
			if (into(native)) return true;
			for (const entry of discoveryEntries) {
				const file = path.join(native, entry);
				if (into(file) || children(file).some(child => into(path.join(file, child)))) return true;
			}
		}
		if (dir === home || !under(dir, home) || path.dirname(dir) === dir) return false;
	}
}

/** Materialize the planned files in a private mirror. Never run an owner adapter for a preview. */
export function previewFiles(scan: Scan, change: FileProjection): PreviewFiles | string | undefined {
	const roots = new Set<string>();
	const bundles = [...change.scan.bundles, ...scan.bundles].sort((a, b) => b.path.length - a.path.length);
	for (const access of change.access) {
		if (access.use === "policy") continue;
		if (access.owner.kind === "chezmoi" || access.owner.kind === "stow") return "The planned owner adapter cannot run in discovery";
		const bundle = bundles.find(bundle => under(access.path, bundle.path));
		const root = bundle?.path ?? (access.use === "create" ? access.path : undefined);
		if (!root || root === scan.agentDir || bundle?.kind === "external" || bundle?.kind === "package")
			return "The planned change touches a source that discovery cannot mirror";
		roots.add(root);
	}
	const publication = change.steps.find(step => step.type === "publish-bundle");
	if (publication) roots.add(publication.to);
	if (!roots.size) return;
	const changedRoots = [...roots];
	for (const bundle of bundles) if (changedRoots.some(root => under(root, bundle.path))) roots.add(bundle.path);
	const mirroredRoots = [...roots];
	for (const bundle of bundles) if (mirroredRoots.some(root => under(bundle.path, root))) roots.add(bundle.path);
	if (roots.has(scan.agentDir) || bundles.some(bundle => roots.has(bundle.path) && (bundle.kind === "external" || bundle.kind === "package")))
		return "The planned change touches a source that discovery cannot mirror";
	const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), `${MIRROR}${process.pid}-`)));
	try {
		const aliases: PreviewFiles["aliases"] = [];
		// What a link in a bundle reaches, with its mirror path: each root's inventory, then
		// each link target copied so far. A second link to the same files points at that copy.
		const reached: [original: string, preview: string][] = [];
		// The link targets the mirror copied. A planned write may name the target's own path.
		const copies: [original: string, preview: string][] = [];
		// The mirror's own links to a walked folder's copy, which a planned write may cross.
		const walked = new Set<string>();
		const longest = (pairs: [string, string][]) => pairs.sort((a, b) => b[0].length - a[0].length);
		let files = 12000, bytes = 32 * 1024 * 1024;
		function clone(source: string, dest: string) {
			const info = fs.lstatSync(source, { throwIfNoEntry: false });
			if (!info) return;
			if (--files < 0 || (bytes -= info.size) < 0) throw new Error("The files exceed the discovery mirror limit");
			if (info.isDirectory()) {
				fs.mkdirSync(dest, { recursive: true, mode: 0o700 });
				markRepository(source, dest);
				for (const name of fs.readdirSync(source)) if (name !== ".git" && name !== ".jj") clone(path.join(source, name), path.join(dest, name));
			} else if (info.isSymbolicLink()) {
				// omp follows the link, so the mirror holds what it reaches. A dangling link loads nothing.
				let target: string;
				try { target = fs.realpathSync(source); }
				catch (error) {
					if (["ENOENT", "ENOTDIR", "ELOOP"].includes((error as NodeJS.ErrnoException).code ?? "")) return;
					throw error;
				}
				const hit = reached.find(([base]) => under(target, base));
				if (hit) { fs.symlinkSync(path.join(hit[1], path.relative(hit[0], target)), dest); return; }
				reached.push([target, dest]);
				longest(reached);
				copies.push([target, dest]);
				longest(copies);
				clone(target, dest);
			} else if (info.isFile()) fs.copyFileSync(source, dest);
			else throw new Error("A bundle contains a special file");
		}
		const ordered = [...roots].sort((a, b) => a.length - b.length);
		// The ignore rules above each root go in after the copies: a folder made for them would read as copied.
		const rules: [top: string, original: string, preview: string][] = [];
		for (const original of ordered) {
			const info = fs.lstatSync(original, { throwIfNoEntry: false });
			if (info && fs.realpathSync(original) !== original) throw new Error("A bundle root crosses a symbolic link; its moved target is unchecked");
			const parent = aliases.find(([base]) => under(original, base));
			const top = parent?.[0] ?? repository(original) ?? original;
			const preview = parent ? path.join(parent[1], path.relative(parent[0], original))
				: path.join(root, String(aliases.length), path.basename(top), path.relative(top, original));
			rules.push([top, original, preview]);
			if (["package.json", "plugin.json"].some(name => fs.existsSync(path.join(original, name))))
				throw new Error("The bundle declares a package layout that Kit cannot mirror");
			aliases.push([original, preview]);
			for (const entry of discoveryEntries) reached.push([path.join(original, entry), path.join(preview, entry)]);
		}
		longest(reached);
		for (const [original, preview] of aliases) {
			fs.mkdirSync(preview, { recursive: true, mode: 0o700 });
			for (const entry of discoveryEntries) {
				const dest = path.join(preview, entry), source = path.join(original, entry);
				if (fs.lstatSync(dest, { throwIfNoEntry: false })) continue;
				// A linked rules or commands folder is walked where it really is, under that place's ignore rules and
				// not the bundle's: its copy goes there in the mirror.
				if (WALKED.includes(entry) && fs.lstatSync(source, { throwIfNoEntry: false })?.isSymbolicLink() &&
					fs.statSync(source, { throwIfNoEntry: false })?.isDirectory()) {
					const target = fs.realpathSync(source), top = repository(target);
					if ((top || repository(original)) && !reached.some(([base, at]) => under(target, base) && fs.existsSync(at))) {
						const from = top ?? target;
						const place = path.join(fs.mkdtempSync(path.join(root, "link-")), path.basename(from), path.relative(from, target));
						rules.push([from, target, place]);
						reached.push([target, place]);
						longest(reached);
						aliases.push([target, place]);
						clone(target, place);
						fs.symlinkSync(place, dest);
						walked.add(dest);
						continue;
					}
				}
				clone(source, dest);
			}
		}
		for (const [top, original, preview] of rules) ignoreRules(top, original, preview);
		const sources = [...ordered, ...copies.map(([original]) => original)];
		aliases.sort((a, b) => b[0].length - a[0].length);
		// After adoption a sphere still names the old source path, and omp loads
		// the Kit copy through the attachment link. Point each of those links at
		// the mirror, so discovery reads the planned files, not the live copy.
		const kit = kitFolderOf(scan.policy, scan.home);
		for (const [name, record] of Object.entries(kit?.bundles ?? {})) {
			const store = path.join(kit!.path, "bundles", name);
			const physicalStore = real(store);
			const alias = aliases.find(([base]) => base === physicalStore);
			if (!alias) continue;
			// Startup spells this path from the policy, even when init links that
			// path to a clone. Match the store by identity, then map that spelling.
			const attachment = kitAttachmentPath(kit!.path, name, record.attachmentBase ?? record.source);
			if (!fs.existsSync(attachment) || real(attachment) !== physicalStore) continue;
			if (aliases.some(([base]) => base === attachment)) continue;
			const parent = path.join(root, String(aliases.length), "attach");
			fs.mkdirSync(parent, { recursive: true, mode: 0o700 });
			const preview = path.join(parent, path.basename(attachment));
			fs.symlinkSync(alias[1], preview);
			aliases.push([attachment, preview]);
		}
		aliases.sort((a, b) => b[0].length - a[0].length);
		const locate = (file: string) => {
			const alias = aliases.find(([base]) => under(file, base)) ?? copies.find(([base]) => under(file, base));
			if (!alias) return;
			const dest = path.join(alias[1], path.relative(alias[0], file));
			for (let p = dest; under(p, alias[1]); p = path.dirname(p))
				if (!walked.has(p) && fs.lstatSync(p, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error("A planned write crosses a bundle link");
			return dest;
		};
		for (const step of change.steps) {
			if (step.type === "stage-tree") {
				const dest = locate(publication && under(step.to, publication.from) ? publication.to + step.to.slice(publication.from.length) : step.to);
				if (!dest) throw new Error("The Kit folder is outside the discovery mirror");
				clone(step.from, dest);
			} else if (step.type === "link" && step.create && step.attachment) {
				const dest = locate(path.resolve(path.dirname(step.path), step.target));
				if (!dest) throw new Error("The attachment points outside the discovery mirror");
				const parent = path.join(root, String(aliases.length), "attachment");
				fs.mkdirSync(parent, { recursive: true, mode: 0o700 });
				const preview = path.join(parent, path.basename(step.path));
				fs.symlinkSync(dest, preview);
				aliases.push([step.path, preview]);
			} else if (step.type === "hold-original" && step.link !== undefined) {
				const from = locate(step.from), to = locate(step.copy);
				if (!from || !to) throw new Error("A bundle link is outside the discovery mirror");
				fs.rmSync(from, { recursive: true, force: true });
				fs.symlinkSync(to, from);
			} else if (step.type === "move" || step.type === "copy") {
				const from = locate(step.from), to = locate(step.to);
				if (!to) { if (from) fs.rmSync(from, { recursive: true }); continue; }
				fs.mkdirSync(path.dirname(to), { recursive: true, mode: 0o700 });
				if (from) fs.renameSync(from, to); else clone(step.from, to);
			} else if (step.type === "mkdir" || step.type === "file" || step.type === "patch") {
				if (step.type === "patch" && step.format === "policy") continue;
				const dest = locate(step.path);
				if (!dest) continue;
				if (step.type === "mkdir") fs.mkdirSync(dest, { recursive: true, mode: 0o700 });
				else if (step.type === "file") fs.writeFileSync(dest, step.text);
				else {
					const doc = document(step.create && !fs.existsSync(dest) ? '{"mcpServers":{}}' : fs.readFileSync(dest, "utf8"), step.format);
					patch(doc.data, step.edits, step.path);
					fs.writeFileSync(dest, doc.render());
				}
			}
		}
		return { root, aliases, sources };
	} catch (error) {
		fs.rmSync(root, { recursive: true, force: true });
		return error instanceof Error && !("code" in error) ? error.message : "Kit cannot mirror the planned files";
	}
}
