import * as path from "node:path";
import * as fs from "node:fs";
import { absolute, command, exists, hash, mode, plainPath, readBytes, refuse, stat, tree, under } from "../engine/disk";

export interface ChezmoiConfig { binary: string; source: string; destination: string; config: string; state: string; cache: string }
export interface ManagedEntry { source: string; key: string }

export function chez(c: ChezmoiConfig, args: string[], fds?: number[]) {
	return command([c.binary, "-S", c.source, "-W", c.source, "-D", c.destination, "-c", c.config,
		"--persistent-state", c.state, "--cache", c.cache, "--refresh-externals=never", "--no-pager", "--no-tty", ...args], process.env, c.destination, fds);
}
const tokens = /^(after_|archive_|before_|create_|dot_|empty_|encrypted_|exact_|executable_|modify_|once_|onchange_|private_|readonly_|remove_|run_|symlink_)/;
function decoded(name: string, parent: boolean): string | null {
	if (!name || name.endsWith(".tmpl")) return null;
	let out = "";
	for (;;) {
		const match = tokens.exec(name);
		if (!match) return name && !name.includes("_") ? out + name : name && !name.startsWith("_") ? out + name : null;
		const attr = match[1];
		if (attr === "dot_") out = ".";
		else if (attr !== "private_" && attr !== "readonly_" && (parent || !["empty_", "executable_"].includes(attr))) return null;
		name = name.slice(attr.length);
	}
}
function keyFor(c: ChezmoiConfig, target: string) {
	if (target === c.destination || !under(target, c.destination)) refuse(`Outside the chezmoi destination: ${target}`);
	return path.relative(c.destination, target);
}
function ownershipCheck<T>(target: string, check: () => T): T {
	try {
		return check();
	} catch (error) {
		const details = error instanceof Error ? error.message : String(error);
		refuse(`Kit could not check chezmoi ownership for ${target}. Check your trusted chezmoi setup before you retry. Details: ${details}`);
	}
}

export function managed(c: ChezmoiConfig, target: string): Record<string, { sourceRelative?: string }> {
	keyFor(c, target);
	return ownershipCheck(target, () => {
		const entries = JSON.parse(chez(c, ["managed", "--path-style=all", "--", target]));
		if (!entries || typeof entries !== "object" || Array.isArray(entries)) refuse("Expected a map from chezmoi managed");
		return entries;
	});
}

export function assertUnmanaged(c: ChezmoiConfig, target: string) {
	// The targeted listing can omit an exact parent when the target does not exist.
	const root = exists(path.join(c.source, ".chezmoiroot"))
		? ownershipCheck(target, () => absolute(JSON.parse(chez(c, ["execute-template", "{{ .chezmoi.sourceDir | toJson }}"]))))
		: c.source;
	const next = "Use your trusted chezmoi setup, or choose an unmanaged folder.";
	if (exists(sourceDestination(c, target, root))) {
		const key = keyFor(c, target);
		const ignored = ownershipCheck(target, () => chez(c, ["ignored", "-0"])).split("\0");
		if (!ignored.some(entry => entry && (key === entry || key.startsWith(entry + path.sep))))
			refuse(`Kit cannot treat ${target} as unmanaged. Kit found a matching chezmoi source entry. ${next}`);
	}
	if (Object.keys(managed(c, target)).length)
		refuse(`Kit cannot treat ${target} as unmanaged. chezmoi reports managed entries here. ${next}`);
}
export function plainEntry(c: ChezmoiConfig, target: string, entries = managed(c, target)): ManagedEntry {
	const key = keyFor(c, target), raw = Object.hasOwn(entries, key) ? entries[key]?.sourceRelative : undefined;
	if (!raw || path.isAbsolute(raw) || path.normalize(raw) !== raw || raw.startsWith("../"))
		refuse(`chezmoi cannot prove a source file for ${target}`, "Open source", `chezmoi edit ${target}`);
	const parts = raw.split(path.sep);
	const spelling = parts.map((name, i) => decoded(name, i < parts.length - 1));
	if (spelling.includes(null) || spelling.join(path.sep) !== key)
		refuse(`chezmoi has a special entry or exact parent for ${target}: ${raw}`, "Open source", `chezmoi edit ${target}`);
	if (Object.hasOwn(managedExternal(c, target), key)) refuse(`chezmoi manages ${target} as an external`, "Open source");
	const source = plainPath(path.join(c.source, raw));
	if (!stat(source)?.isFile()) refuse(`chezmoi does not have a plain file at ${source}`, "Open source");
	return { source, key };
}
function managedExternal(c: ChezmoiConfig, target: string) {
	return JSON.parse(chez(c, ["managed", "--path-style=all", "-i", "externals", "--", target]));
}
export function recordedLastWrite(c: ChezmoiConfig, target: string) {
	const raw = chez(c, ["state", "get", "--bucket=entryState", `--key=${target}`]).trim();
	let record: { type?: string; mode?: number; contentsSHA256?: string } | null = null;
	try { if (raw) record = JSON.parse(raw); } catch { refuse(`Unrecognized chezmoi last-write evidence for ${target}`); }
	return record;
}

export function lastWrite(c: ChezmoiConfig, target: string, baseline?: Buffer) {
	plainPath(target);
	const info = stat(target);
	if (!info?.isFile()) refuse(`The chezmoi destination is not a plain file: ${target}`);
	const bytes = readBytes(target);
	const record = recordedLastWrite(c, target);
	if (!record || record.type !== "file" || record.mode !== mode(info) || record.contentsSHA256 !== hash(bytes))
		refuse(`The chezmoi destination differs from its recorded last write, or has no record: ${target}`, "Open source", `chezmoi diff ${target}`);
	if (baseline && !bytes.equals(baseline)) refuse(`The chezmoi source has pending edits for ${target}`, "Open source");
}
export function sourceDestination(c: ChezmoiConfig, target: string, source = c.source): string {
	const key = keyFor(c, target), parts = key.split(path.sep);
	let parent = source;
	for (const [i, name] of parts.entries()) {
		const dir = i < parts.length - 1;
		const found = exists(parent) ? fs.readdirSync(plainPath(parent)).filter(entry => {
			const normal = decoded(entry, dir);
			if (!normal && entry.startsWith("exact_") && decoded(entry.slice(6), dir) === name)
				refuse(`Kit stopped the change at ${target}. chezmoi has an exact parent and can remove extra files there. Use your trusted chezmoi setup, or choose an unmanaged folder.`);
			return normal === name;
		}) : [];
		if (found.length > 1) refuse(`More than one chezmoi source matches ${target}`, "Open source");
		parent = path.join(parent, found[0] ?? (name.startsWith(".") ? `dot_${name.slice(1)}` : name));
	}
	return plainPath(parent);
}
export function moveSource(c: ChezmoiConfig, target: string) {
	const nodes = tree(plainPath(target)), entries = managed(c, target);
	const root = sourceDestination(c, target);
	for (const entry of nodes) {
		if (entry.type === "dir") continue;
		const file = path.join(target, entry.name), { source } = plainEntry(c, file, entries);
		if (path.join(root, entry.name) !== source) refuse(`chezmoi uses attributed entries in ${target}; move through the owner`, "Open source");
		lastWrite(c, file, readBytes(source));
	}
	const relative = keyFor(c, target);
	for (const key of Object.keys(entries)) {
		if (!under(key, relative) || !nodes.some(entry => path.join(relative, entry.name) === key))
			refuse(`chezmoi has extra entries under ${target}`, "Open source");
	}
	const sourceTree = tree(root);
	if (sourceTree.length !== nodes.length || sourceTree.some((entry, i) => entry.name !== nodes[i].name || entry.type !== nodes[i].type || entry.digest !== nodes[i].digest))
		refuse(`chezmoi source and destination trees differ: ${root}, ${target}`, "Open source");
	return root;
}
export const applyArgs = (target: string) => ["apply", "--error-on-conflict", "--force=false", "--interactive=false", "--less-interactive=false", "--", target];
export const addArgs = (target: string) => ["add", "--secrets=error", "--", target];
export const forgetArgs = (target: string) => ["forget", "--force", "--", target];
