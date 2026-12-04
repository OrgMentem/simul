import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalPath } from "../anchors.ts";
import { isUnder } from "../paths.ts";
import { type Budget, type SyncRow, envPath, home, lstat, ordered, run, text } from "./common.ts";
import { generatedNames } from "./search.ts";

interface Root {
	service: string; root: string; identity: string; paths: string[]; devices?: number;
	ignore?: (p: string) => boolean; sizeUnknown?: boolean;
}

export function syncthingConfigs(): string[] {
	const p = process.env.SIMUL_MOVE_SYNCTHING_CONFIG, h = home();
	if (p) return [envPath(p)];
	return [path.join(h, "Library", "Application Support", "Syncthing", "config.xml"),
		path.join(process.env.XDG_STATE_HOME || path.join(h, ".local", "state"), "syncthing", "config.xml"),
		path.join(process.env.XDG_CONFIG_HOME || path.join(h, ".config"), "syncthing", "config.xml")];
}

function attributes(raw: string): Record<string, string> {
	const entities: Record<string, string> = { amp: "&", lt: "<", gt: ">", apos: "'", quot: '"' };
	return Object.fromEntries([...raw.matchAll(/([^\s=/]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)].map(([, k, a, b]) => [k,
		(a ?? b).replace(/&(#x[0-9a-f]+|#\d+|amp|lt|gt|apos|quot);/gi, (_, key: string) => key.startsWith("#")
			? String.fromCodePoint(key[1] === "x" ? parseInt(key.slice(2), 16) : Number(key.slice(1))) : entities[key] ?? `&${key};`)]));
}

function syncthing(file: string, budget: Budget): Root[] {
	if (!budget.left) { budget.mark(file); return []; }
	const st = lstat(file);
	if (!st) { if (process.env.SIMUL_MOVE_SYNCTHING_CONFIG) budget.mark(file); return []; }
	if (st.size > 2_000_000n) { budget.mark(file); return []; }
	const xml = text(file);
	if (!xml) { budget.mark(file); return []; }
	const out: Root[] = [];
	try {
		let folder: { id: string; root: string; devices: Set<string> } | undefined;
		for (const [token, closing, tag, attrs = ""] of xml.matchAll(/<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<(\/?)([\w:.-]+)((?:[^<>'"]|"[^"]*"|'[^']*')*)>/g)) {
			if (!budget.left) { budget.mark(file); break; }
			if (!closing && tag === "folder") {
				const a = attributes(attrs);
				folder = a.path ? { id: a.id, root: canonicalPath(envPath(a.path)), devices: new Set() } : undefined;
				if (!token.endsWith("/>")) continue;
			} else if (!closing && tag === "device" && folder) {
				const id = attributes(attrs).id;
				if (id) folder.devices.add(id);
				continue;
			} else if (!(closing && tag === "folder")) continue;
			if (folder) {
				const { root, id, devices } = folder, ignore = ignoreRules(path.join(root, ".stignore"), root, budget);
				out.push({ service: "Syncthing", root, identity: `Syncthing:${canonicalPath(file)}:${id || root}`,
					paths: [root], devices: Math.max(0, devices.size - 1), ignore: ignore.match, sizeUnknown: ignore.unknown });
			}
			folder = undefined;
		}
	} catch { budget.mark(file); }
	return out;
}

function ignoreRules(file: string, root: string, budget: Budget, seen = new Set<string>()): { match?: Root["ignore"]; unknown?: boolean } {
	const rules: { pattern: RegExp; ignored: boolean }[] = [];
	let unknown = false;
	function read(file: string) {
		if (!budget.left || seen.has(file)) { unknown = true; return; }
		seen.add(file);
		const stat = lstat(file);
		if (!stat) { if (seen.size > 1) unknown = true; return; }
		const content = stat.isFile() && stat.size < 128_000n ? text(file) : null;
		if (content === null) { unknown = true; return; }
		for (let s of content.split(/\r?\n/)) {
			if (!budget.left) { unknown = true; break; }
			s = s.trim();
			if (!s || s.startsWith("//")) continue;
			if (s.startsWith("#include ")) {
				const next = path.resolve(path.dirname(file), s.slice(9).trim());
				if (isUnder(next, root)) read(next); else unknown = true;
				continue;
			}
			const insensitive = s.includes("(?i)");
			s = s.replace(/\(\?[id]\)/g, "");
			const ignored = !s.startsWith("!");
			if (!ignored) s = s.slice(1);
			const anchored = s.startsWith("/");
			s = s.replace(/^\/|\/$/g, "");
			if (/[{}[\]\\]/.test(s)) { unknown = true; continue; }
			const re = s.replace(/[.*+?^${}()|[\]\\]/g, c => c === "*" || c === "?" ? c : `\\${c}`)
				.replace(/\*\*\/|\*\*|\*|\?/g, c => c === "**/" ? "(?:.*/)?" : c === "**" ? ".*" : c === "*" ? "[^/]*" : "[^/]");
			rules.push({ pattern: new RegExp(`${anchored ? "^" : "(?:^|/)"}${re}(?:/|$)`, insensitive ? "i" : ""), ignored });
		}
	}
	read(file);
	return { match: rules.length && !unknown ? p => rules.find(r => r.pattern.test(p))?.ignored === true : undefined, unknown };
}

function appleRoots(budget: Budget): Root[] {
	const h = home(), drive = path.join(h, "Library", "Mobile Documents", "com~apple~CloudDocs");
	if (process.platform !== "darwin" && !process.env.SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS) return [];
	const out: Root[] = [];
	if (lstat(drive)?.isDirectory()) {
		const root = canonicalPath(drive), paths = [root], override = process.env.SIMUL_MOVE_ICLOUD_DESKTOP_DOCUMENTS;
		for (const item of ["Desktop", "Documents"]) {
			if (!budget.left) { budget.mark(drive); break; }
			const enabled = override === undefined
				? /^1\s*$/.test(run(["/usr/bin/defaults", "read", "com.apple.finder", `FXICloudDrive${item}`], Math.min(150, budget.left)).stdout ?? "")
				: override === "1";
			if (enabled) paths.push(canonicalPath(path.join(h, item)));
		}
		out.push({ service: "iCloud Drive", root, paths, identity: `iCloud:${root}`, ignore: p => p.split("/").some(seg => seg.endsWith(".nosync")) });
	}
	const cloud = path.join(h, "Library", "CloudStorage");
	try {
		for (const entry of fs.readdirSync(cloud, { withFileTypes: true })) {
			if (!budget.left) { budget.mark(cloud); break; }
			const location = path.join(cloud, entry.name), root = canonicalPath(location);
			if (!lstat(root)?.isDirectory()) continue;
			const service = /^(GoogleDrive|OneDrive|Dropbox|Box|iCloud)(?:-|$)/i.exec(entry.name)?.[1] ?? entry.name.split("-")[0];
			out.push({ service: service === "GoogleDrive" ? "Google Drive" : service, root: location, paths: [root], identity: `CloudStorage:${root}` });
		}
	} catch (e) { if ((e as NodeJS.ErrnoException).code !== "ENOENT") budget.mark(cloud); }
	return out;
}

function relativeTo(root: Root, endpoint: string): string | null {
	const alias = root.paths.find(p => isUnder(endpoint, p));
	if (!alias) return null;
	const rel = path.relative(alias, endpoint);
	return root.ignore?.(rel) ? null : rel;
}

function dropboxIgnored(from: string, budget: Budget): string[] | null {
	const ms = Math.min(450, budget.left), xattr = Bun.which("xattr");
	if (!ms || !xattr) return null;
	const r = run([xattr, "-r", "-s", from], ms);
	if (r.status !== 0) return null;
	const ignored: string[] = [];
	for (const line of r.stdout.split("\n")) {
		if (!budget.left) return null;
		if (!line) continue;
		const at = line.lastIndexOf(": ");
		const file = line.slice(0, at);
		if (at < 0 || !isUnder(file, from)) return null;
		if (line.slice(at + 2) === "com.dropbox.ignored") ignored.push(path.relative(from, file));
	}
	return ignored;
}

function sizes(from: string, into: { root: Root; rel: string }[], budget: Budget) {
	const ms = Math.min(650, budget.left);
	if (!ms || into.every(({ root }) => root.sizeUnknown)) return [];
	const r = run(["du", "-ak", from], ms, { env: { ...process.env, LC_ALL: "C" } });
	if (r.status !== 0) return [];
	interface Usage { rel: string; blocks: number; total: number }
	const rows = new Map<string, Usage>();
	for (const m of r.stdout.matchAll(/^(\d+)\t([^\r\n]+)$/gm)) {
		if (!budget.left) return [];
		const [, n, file] = m;
		if (!isUnder(file, from)) continue;
		const rel = path.relative(from, file), total = Number(n);
		rows.set(rel, { rel, blocks: total, total });
	}
	if (!rows.has("")) return [];
	const generatedDirs = new Set(generatedNames.filter(name => rows.has(name) && lstat(path.join(from, name))?.isDirectory()));
	for (const r of rows.values()) {
		if (!r.rel) continue;
		const parent = path.dirname(r.rel), p = rows.get(parent === "." ? "" : parent);
		if (p) p.blocks -= r.total;
	}
	const dropbox = into.some(({ root }) => root.service.toLowerCase() === "dropbox") ? dropboxIgnored(from, budget) : null;
	return into.map(({ root, rel }) => {
		const isDropbox = root.service.toLowerCase() === "dropbox";
		if (root.sizeUnknown || (isDropbox && dropbox === null)) return {};
		let size = 0, generated = 0;
		const names = new Set<string>();
		for (const row of rows.values()) {
			if (!budget.left) return {};
			if (root.ignore?.(path.join(rel, row.rel))) continue;
			if (isDropbox && dropbox!.some(ignored => !ignored || row.rel === ignored || row.rel.startsWith(`${ignored}/`))) continue;
			const bytes = Math.max(0, row.blocks) * 1024;
			size += bytes;
			const name = row.rel.split("/", 1)[0];
			if (bytes && generatedDirs.has(name)) { names.add(name); generated += bytes; }
		}
		return { size, ...(names.size ? { generated, generated_names: ordered(names) } : {}) };
	});
}

export function syncRows(from: string, to: string, configs: string[], budget: Budget): SyncRow[] {
	const roots = new Map<string, Root>();
	for (const file of configs) {
		try { for (const root of syncthing(file, budget)) roots.set(root.identity, root); }
		catch { budget.mark(file); }
	}
	try { for (const root of appleRoots(budget)) roots.set(root.identity, root); }
	catch { budget.mark("iCloud Drive / CloudStorage"); }
	const rows: SyncRow[] = [], into: { root: Root; rel: string }[] = [];
	for (const root of roots.values()) {
		const a = relativeTo(root, from), b = relativeTo(root, to);
		if ((a === null) === (b === null)) continue;
		const { service, identity, devices } = root;
		rows.push({ service, identity, root: root.root, end: a === null ? "into" : "out", ...(devices === undefined ? {} : { devices }) });
		if (b !== null) into.push({ root, rel: b });
	}
	const totals = sizes(from, into, budget);
	let i = 0;
	return rows.map(row => row.end === "into" ? { ...row, ...totals[i++] } : row);
}
