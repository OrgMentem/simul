import * as fs from "node:fs";
import * as path from "node:path";

/** Startup follows provider links. Init uses the same check and reports why a file cannot load. */
export function moduleFileProblem(p: string): string | undefined {
	try { return fs.statSync(p).isFile() ? undefined : "not-file"; }
	catch (error) { return (error as NodeJS.ErrnoException).code ?? "unreadable"; }
}

const isFile = (p: string) => moduleFileProblem(p) === undefined;

/**
 * Spheres' own bundle. Its skill teaches agents spheres and Kit; every start with a spheres file gets its `skills`.
 * Kit's fixtures set SIMUL_SPHERES_BUNDLE so their counts do not follow the shipped skill's text.
 */
export const SPHERES_BUNDLE = process.env.SIMUL_SPHERES_BUNDLE || path.resolve(import.meta.dir, "..", "bundle");
export const SPHERES_SKILLS = path.join(SPHERES_BUNDLE, "skills");

function isDir(p: string): boolean {
	try {
		return fs.statSync(p).isDirectory();
	} catch {
		return false;
	}
}

function index(dir: string): string | null {
	for (const name of ["index.ts", "index.js"]) if (isFile(path.join(dir, name))) return path.join(dir, name);
	return null;
}

/** `package.json` `omp` (or `pi`) `extensions` entries; null when the folder declares none. */
export function manifest(dir: string, resolved?: (specifier: string, file: string) => void): string[] | null {
	let pkg: unknown;
	try {
		pkg = JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8"));
	} catch {
		return null;
	}
	const block = typeof pkg === "object" && pkg !== null ? ((pkg as Record<string, unknown>).omp ?? (pkg as Record<string, unknown>).pi) : undefined;
	const entries = typeof block === "object" && block !== null ? (block as Record<string, unknown>).extensions : undefined;
	if (!Array.isArray(entries) || entries.length === 0) return null;
	const files: string[] = [];
	for (const entry of entries) {
		if (typeof entry !== "string") continue;
		const p = path.resolve(dir, entry);
		const file = isDir(p) ? index(p) : isFile(p) ? p : null;
		if (file) { files.push(file); resolved?.(entry, file); }
	}
	return files;
}

/**
 * The extension modules omp loads from a configured extension folder
 * (omp `directory-resolution.ts` resolveExtensionDirectory): a declared manifest, else
 * `index.ts`/`index.js`, else the direct module files and each child folder's manifest or index.
 * Children are sorted, so the order is stable.
 */
export function bundleModules(dir: string): string[] {
	const declared = manifest(dir);
	if (declared) return declared;
	const direct = index(dir);
	if (direct) return [direct];
	let children: string[];
	try {
		children = fs.readdirSync(dir).sort();
	} catch {
		return [];
	}
	const files: string[] = [];
	for (const child of children) {
		const p = path.join(dir, child);
		if (isDir(p)) {
			const m = manifest(p);
			if (m) files.push(...m);
			else {
				const i = index(p);
				if (i) files.push(i);
			}
		} else if ((child.endsWith(".ts") || child.endsWith(".js")) && isFile(p)) files.push(p);
	}
	return files;
}

/** omp's module name (discovery/helpers.ts getExtensionNameFromPath): `index.*` takes its folder's name. */
export function moduleName(file: string): string {
	const base = path.basename(file);
	if (base === "index.ts" || base === "index.js") return path.basename(path.dirname(file));
	const dot = base.lastIndexOf(".");
	return dot > 0 ? base.slice(0, dot) : base;
}
