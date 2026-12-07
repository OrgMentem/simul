import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Scan, FileProjection } from "./engine/plan";
import { document, patch } from "./engine/fields";
import { under } from "./engine/disk";

export interface PreviewFiles { root: string; aliases: [original: string, preview: string][] }

const discoveryEntries = ["skills", "rules", "agents", "commands", "mcp.json", ".mcp.json", "mcp.jsonc", ".mcp.jsonc"];

/** Materialize the planned files in a private mirror. Never run an owner adapter for a preview. */
export function previewFiles(scan: Scan, change: FileProjection): PreviewFiles | string | undefined {
	const roots = new Set<string>();
	for (const access of change.access) {
		if (access.use === "policy") continue;
		if (access.owner.kind === "chezmoi" || access.owner.kind === "stow") return "The planned owner adapter cannot run in discovery";
		const bundle = [...change.scan.bundles, ...scan.bundles].filter(bundle => under(access.path, bundle.path))
			.sort((a, b) => b.path.length - a.path.length)[0];
		const root = bundle?.path ?? (access.use === "create" ? access.path : undefined);
		if (!root || root === scan.agentDir || bundle?.kind === "external" || bundle?.kind === "package")
			return "The planned change touches a source that discovery cannot mirror";
		roots.add(root);
	}
	if (!roots.size) return;
	const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "kit-preview-")));
	try {
		const aliases: PreviewFiles["aliases"] = [];
		let files = 12000, bytes = 32 * 1024 * 1024;
		function clone(source: string, dest: string) {
			const info = fs.lstatSync(source, { throwIfNoEntry: false });
			if (!info) return;
			if (--files < 0 || (bytes -= info.size) < 0) throw new Error("The files exceed the discovery mirror limit");
			if (info.isDirectory()) {
				fs.mkdirSync(dest, { recursive: true, mode: 0o700 });
				for (const name of fs.readdirSync(source)) if (name !== ".git") clone(path.join(source, name), path.join(dest, name));
			} else if (info.isSymbolicLink()) {
				throw new Error("A bundle contains a symbolic link; its moved target is unchecked");
			} else if (info.isFile()) fs.copyFileSync(source, dest);
			else throw new Error("A bundle contains a special file");
		}
		for (const original of roots) {
			const preview = path.join(root, String(aliases.length), path.basename(original));
			fs.mkdirSync(path.dirname(preview), { recursive: true, mode: 0o700 });
			if (["package.json", "plugin.json"].some(name => fs.existsSync(path.join(original, name))))
				throw new Error("The bundle declares a package layout that Kit cannot mirror");
			fs.mkdirSync(preview, { mode: 0o700 });
			for (const entry of discoveryEntries) clone(path.join(original, entry), path.join(preview, entry));
			aliases.push([original, preview]);
		}
		const locate = (file: string) => {
			const alias = aliases.filter(([base]) => under(file, base)).sort((a, b) => b[0].length - a[0].length)[0];
			if (!alias) return;
			const dest = path.join(alias[1], path.relative(alias[0], file));
			for (let p = dest; under(p, alias[1]); p = path.dirname(p))
				if (fs.lstatSync(p, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error("A planned write crosses a bundle link");
			return dest;
		};
		for (const step of change.steps) {
			if (step.type === "move" || step.type === "copy") {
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
		return { root, aliases };
	} catch (error) {
		fs.rmSync(root, { recursive: true, force: true });
		return error instanceof Error && !("code" in error) ? error.message : "Kit cannot mirror the planned files";
	}
}
