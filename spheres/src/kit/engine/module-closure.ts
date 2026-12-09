import * as fs from "node:fs";
import * as path from "node:path";
import { isBuiltin } from "node:module";
import { fileURLToPath, pathToFileURL } from "node:url";
import { bundleModules, manifest } from "../../bundle";
import { KIT_ITEMS, kitItemName, type RetainedImports } from "../../spheres-file";
import { errno, readText, refuse, stat, under } from "./disk";

// omp resolves its own packages from its own copy, wherever the importing
// module sits (omp legacy-pi-compat.ts: LEGACY_PI_SPECIFIER_FILTER and
// TYPEBOX_SPECIFIER_FILTER). Every other package lookup starts at the module.
const HOST_PACKAGE = /^(?:@(?:oh-my-pi|mariozechner|earendil-works)\/(?:pi-agent-core|pi-ai|pi-catalog|pi-coding-agent|pi-natives|pi-tui|pi-utils|omptype)(?:\/.*)?|@sinclair\/typebox|typebox)$/;
const LOADERS: Record<string, "ts" | "tsx" | "js" | "jsx"> = { ".ts": "ts", ".mts": "ts", ".cts": "ts", ".tsx": "tsx", ".js": "js", ".mjs": "js", ".cjs": "js", ".jsx": "jsx" };
const transpilers = new Map<string, Bun.Transpiler>();
/** Kit follows at most this many files from one bundle's providers. */
export const MAX_PROVIDER_FILES = 2000;

// Patterns run on Bun's transform output: comments are gone, and a string
// literal that needs no escape keeps its plain text.
const LIT = String.raw`(?:"[^"\\\n]*"|'[^'\\\n]*')`;
const DIR = String.raw`(?:\bimport\.meta\.dirname\b|\bimport\.meta\.dir\b|\b__dirname\b)`;
const URL_FILE = new RegExp(String.raw`\bnew\s+URL\(\s*(${LIT})\s*,\s*import\.meta\.url\s*\)`, "g");
const JOINED = new RegExp(String.raw`(?<![\w$.])(?:[\w$]+\.)*(join|resolve)\(\s*${DIR}\s*((?:,\s*${LIT}\s*)+)\)`, "g");
const TEMPLATE = new RegExp(String.raw`\`\$\{\s*${DIR}\s*\}([^\`$\\]*)\``, "g");
const ADDED = new RegExp(String.raw`${DIR}\s*\+\s*(${LIT})`, "g");
const RESOLVED = new RegExp(String.raw`(?:\bimport\.meta\.(?:require|resolve)|\brequire\.resolve)\(\s*(${LIT})\s*\)`, "g");
const LOCATION = /\bimport\.meta\.(?!main\b|env\b)[\w$]+|\b__dirname\b|\b__filename\b|\brequire\.resolve\b/g;
const CALL = /\b(?:import|require)\s*\(/g;
const LITERAL_CALL = new RegExp(String.raw`(?:import|require)\s*\(\s*${LIT}\s*[,)]`, "y");
// Bun's transform declares these for its own output.
const PREAMBLE = /^(?:var \{require\}=import\.meta;|var __dirname = ""(?:, __filename = "[^"\n]*")?;\n|var __filename = "[^"\n]*";\n)+/;

interface Cause { file: string; problem: string }
export interface ProviderMoves {
	/** Top-level names at the source that move into the Kit folder. */
	moving: Set<string>;
	/** Top-level names that hold a module omp loads from the bundle. */
	modules: Set<string>;
	/** Loaded modules that stay at the source, each with the reason. */
	staying: { file: string; why: string }[];
	imports?: RetainedImports;
}

function transpiler(loader: string) {
	let t = transpilers.get(loader);
	if (!t) transpilers.set(loader, t = new Bun.Transpiler({ loader: loader as "ts", target: "bun" }));
	return t;
}
const text = (literal: string) => literal.slice(1, -1);
const realOrNull = (file: string) => {
	try { return fs.realpathSync(file); }
	catch { return null; }
};
/** The same test the move applies: a file with one link, or a folder of those. */
function plain(file: string): boolean {
	try {
		const info = stat(file);
		if (!info) return false;
		if (info.isFile()) return info.nlink === 1n;
		return info.isDirectory() && fs.readdirSync(file).every(name => plain(path.join(file, name)));
	} catch { return false; }
}
function moduleLike(file: string) {
	const info = stat(file);
	if (info?.isFile()) return /\.[jt]s$/.test(file);
	return info?.isDirectory() === true && (manifest(file) !== null || ["index.ts", "index.js"].some(name => stat(path.join(file, name))?.isFile()));
}

interface Imports { paths: Set<string>; packages: Set<string>; unchecked?: true }

/**
 * Read one module and report each in-bundle file it imports or reads by a fixed
 * path. Returns why the module cannot leave its folder, if it cannot.
 */
function follow(file: string, root: string, destination: string, importsOf: Imports, need?: (target: string) => void): string | undefined {
	const loader = LOADERS[path.extname(file)];
	if (!loader) return;
	let code: string, imports: { kind: string; path: string }[];
	try {
		const source = readText(file);
		imports = transpiler(loader).scanImports(source);
		code = transpiler(loader).transformSync(source).replace(PREAMBLE, "");
	} catch { importsOf.unchecked = true; return "is not readable as a module"; }
	const dir = path.dirname(file);
	const next = path.join(destination, path.relative(root, file));
	const nextDir = path.dirname(next);
	const sameSlot = (before: string, after: string) =>
		under(before, root) && under(after, destination) && path.relative(root, before) === path.relative(destination, after);
	const specifier = (spec: string) => {
		if (isBuiltin(spec) || spec === "bun" || spec.startsWith("bun:") || HOST_PACKAGE.test(spec)) return;
		const absolute = path.isAbsolute(spec) || spec.startsWith("file:");
		const relative = spec.startsWith("./") || spec.startsWith("../") || spec === "." || spec === "..";
		if (!relative && !absolute) { importsOf.packages.add(spec); return `imports package ${spec}`; }
		let target: string | null;
		try { target = realOrNull(Bun.resolveSync(spec, dir)); }
		catch { target = null; }
		let requested: string;
		try { requested = spec.startsWith("file:") ? fileURLToPath(spec) : path.resolve(dir, spec); }
		catch { importsOf.unchecked = true; return `imports ${spec}, which is not a local file`; }
		const actual = realOrNull(requested);
		// Bun returns a real path. Keep the selected lookup entry too: a second
		// host can have the target but lack the name that the provider imports.
		let lookup = actual && target && under(target, actual) ? path.join(requested, path.relative(actual, target)) : target ?? requested;
		if (!actual && target) {
			const ext = path.extname(requested);
			const stem = /^\.[cm]?jsx?$/.test(ext) ? requested.slice(0, -ext.length) : requested;
			if (!ext || stem !== requested) for (const suffix of [".tsx", ".ts", ".jsx", ".js", ".mjs", ".cjs", ".mts", ".cts", ".json", ".node"]) {
				if (realOrNull(stem + suffix) === target) { lookup = stem + suffix; break; }
			}
		}
		importsOf.paths.add(absolute ? lookup : path.relative(dir, lookup) || ".");
		if (!target) return `imports ${spec}, which is missing`;
		if (lookup !== target) importsOf.paths.add(absolute ? target : path.relative(dir, target));
		if (!under(target, root)) return `imports ${spec} from outside the bundle`;
		if (absolute) return `imports ${spec} by an absolute path`;
		if (!sameSlot(requested, path.resolve(nextDir, spec))) return `imports ${spec}, which changes path in the Kit folder`;
		if (actual && requested !== actual || realOrNull(path.dirname(requested)) !== path.dirname(requested))
			return `imports ${spec} through a link`;
		if (target !== requested) {
			if (stat(requested)?.isDirectory() && under(target, requested)) {
				// Directory resolution can read its package manifest. Keep the whole
				// directory, not just the module selected by the resolver.
				need?.(requested);
			} else {
				// A suffix or a JS-to-TS substitution must land in the same slot.
				// A realpath from a link to a different slot is not evidence.
				const ext = path.extname(requested), implicit = !ext && target.slice(0, target.lastIndexOf(".")) === requested;
				const substitution = /^\.[cm]?jsx?$/.test(ext) && /^\.[cm]?tsx?$/.test(path.extname(target))
					&& requested.slice(0, -ext.length) === target.slice(0, target.lastIndexOf("."));
				if (!implicit && !substitution) return `imports ${spec} through a link or a package path that changes location`;
			}
		}
		need?.(target);
	};
	const read = (target: string, moved: string, absolute = false) => {
		const shown = path.relative(dir, target) || ".";
		importsOf.paths.add(absolute ? target : shown);
		const actual = realOrNull(target);
		if (!actual) return `reads ${shown}, which is missing`;
		if (!under(actual, root)) return `reads ${shown} from outside the bundle`;
		if (actual !== target) return `reads ${shown} through a link`;
		if (!sameSlot(target, moved)) return `reads ${shown}, which changes path in the Kit folder`;
		need?.(actual);
	};
	let first: string | undefined;
	for (const { path: spec } of imports) {
		const problem = specifier(spec);
		first ??= problem;
	}
	for (const call of code.matchAll(CALL)) {
		LITERAL_CALL.lastIndex = call.index;
		if (!LITERAL_CALL.test(code)) { importsOf.unchecked = true; first ??= "builds an import path at run time"; }
	}
	const covered: [number, number][] = [];
	const constructs: [RegExp, (match: RegExpExecArray) => string | undefined][] = [
		[URL_FILE, match => {
			const literal = text(match[1]), original = new URL(literal, pathToFileURL(file));
			if (original.protocol !== "file:") { importsOf.unchecked = true; return `reads ${literal} from outside the bundle`; }
			return read(fileURLToPath(original), fileURLToPath(new URL(literal, pathToFileURL(next))), literal.startsWith("/") || literal.startsWith("file:"));
		}],
		[JOINED, match => {
			const parts = [...match[2].matchAll(new RegExp(LIT, "g"))].map(part => text(part[0]));
			const join = match[1] === "resolve" ? path.resolve : path.join;
			return read(join(dir, ...parts), join(nextDir, ...parts), match[1] === "resolve" && parts.some(part => path.isAbsolute(part)));
		}],
		[TEMPLATE, match => read(path.normalize(dir + match[1]), path.normalize(nextDir + match[1]))],
		[ADDED, match => read(path.normalize(dir + text(match[1])), path.normalize(nextDir + text(match[1])))],
		[RESOLVED, match => specifier(text(match[1]))],
	];
	for (const [pattern, use] of constructs) for (const match of code.matchAll(pattern)) {
		const problem = use(match);
		first ??= problem;
		covered.push([match.index, match.index + match[0].length]);
	}
	for (const token of code.matchAll(LOCATION))
		if (!covered.some(([start, end]) => token.index >= start && token.index < end)) {
			importsOf.unchecked = true;
			first ??= "builds a file path at run time";
		}
	return first;
}

/** Follow links as the provider does. A failed probe cannot establish a type. */
export function providerPathType(file: string) {
	try {
		const node = fs.statSync(file, { throwIfNoEntry: false });
		return !node ? "missing" : node.isFile() ? "file" : node.isDirectory() ? "dir" : "other";
	} catch (error) { return errno(error) === "ENOTDIR" ? "missing" : "unchecked"; }
}

/** Walk fixed imports without executing providers, including helpers outside the bundle. */
export function retainedImports(source: string, modules: string[], sourceGraph?: Map<string, Imports>): RetainedImports {
	const known = sourceGraph ?? new Map<string, Imports>();
	const paths = new Set<string>(), unchecked = new Set<string>(), packages: [string, string][] = [];
	const pending = new Set(modules);
	for (const name of pending) {
		const file = path.resolve(source, name);
		let deps = known.get(file);
		if (!deps) {
			if (known.size >= MAX_PROVIDER_FILES) { unchecked.add(name); continue; }
			known.set(file, deps = { paths: new Set(), packages: new Set() });
			const target = realOrNull(file);
			if (!target) { unchecked.add(name); continue; }
			if (target !== file) {
				const relative = path.isAbsolute(name) ? target : path.relative(source, target);
				paths.add(relative);
				pending.add(relative);
				continue;
			}
			follow(target, source, source, deps);
		}
		if (deps.unchecked) unchecked.add(name);
		for (const pkg of deps.packages) packages.push([name, pkg]);
		for (const relative of deps.paths) {
			const next = path.isAbsolute(relative) ? relative : path.join(path.dirname(name), relative);
			paths.add(next);
			if (LOADERS[path.extname(next)] && !pending.has(next)) {
				if (pending.size < MAX_PROVIDER_FILES) pending.add(next);
				else unchecked.add(name);
			}
		}
	}
	const sorted = [...paths].sort();
	// A scan on the second host cannot prove what the first host supplied.
	const requirements: RetainedImports["paths"] = sourceGraph ? sorted.map(name => {
		const kind = providerPathType(path.resolve(source, name));
		return kind === "file" || kind === "dir" ? [name, kind] : name;
	}) : sorted;
	return { paths: requirements, packages, unchecked: [...unchecked].sort() };
}

/**
 * Decide which top-level entries of a bundle move into the Kit folder. omp
 * imports a provider by its real path, so after the move its relative imports
 * resolve inside the Kit copy. A provider moves with every file it imports or
 * reads by a fixed relative path. It stays when one of those files is outside
 * the bundle, comes from a package lookup, or gets its path at run time.
 */
export function providerMoves(source: string, destination: string, names: string[], held: ReadonlyMap<string, string>): ProviderMoves {
	const root = fs.realpathSync(source);
	const top = (file: string) => path.relative(root, file).split(path.sep, 1)[0];
	const modules = bundleModules(source);
	const rootIndex = modules.find(file => path.dirname(file) === root && /^index\.[jt]s$/.test(path.basename(file)));
	const needs = new Map<string, Set<string>>(), problems = new Map<string, string>();
	const known = new Map<string, Imports>();
	const queue: string[] = [];
	const visit = (file: string) => {
		if (needs.has(file)) return;
		needs.set(file, new Set());
		queue.push(file);
	};
	if (!rootIndex) {
		const active = new Set(modules);
		for (const name of names) {
			const dir = path.join(root, name);
			if (!stat(dir)?.isDirectory()) continue;
			const pkg = path.join(dir, "package.json");
			// The manifest and its provider must move together, even when
			// the provider lives in a sibling folder.
			manifest(dir, (specifier, file) => {
				if (!active.has(file)) return;
				const target = realOrNull(file);
				if (!target || !under(target, root) || !under(file, root)) refuse(`A provider manifest names a file outside ${source}: ${pkg}`, "Open in editor");
				visit(pkg);
				visit(file);
				needs.get(pkg)!.add(file);
				needs.get(file)!.add(pkg);
				const original = path.resolve(dir, specifier), moved = path.resolve(destination, name, specifier);
				if (target !== file || path.relative(root, original) !== path.relative(destination, moved))
					problems.set(pkg, `names ${specifier}, which changes path in the Kit folder`);
			});
		}
	}
	for (const file of modules) {
		if (realOrNull(file) !== file) {
			problems.set(file, "is a linked provider");
			continue;
		}
		visit(file);
	}
	for (let i = 0; i < queue.length; i++) {
		const file = queue[i];
		const own = needs.get(file)!;
		if (needs.size > MAX_PROVIDER_FILES) { problems.set(file, `imports more than ${MAX_PROVIDER_FILES} files`); continue; }
		const deps: Imports = { paths: new Set(), packages: new Set() };
		known.set(file, deps);
		const problem = follow(file, root, destination, deps, target => {
			if (target === root) { problems.set(file, "reads the whole bundle"); return; }
			own.add(target);
			visit(target);
		});
		if (problem) problems.set(file, problem);
	}
	const stays = new Map<string, Cause>();
	const stay = (name: string, cause: Cause) => !stays.has(name) && stays.set(name, cause);
	const named = new Set([...needs].flatMap(([file, targets]) => [top(file), ...[...targets].map(top)]));
	for (const name of named) {
		if (!(KIT_ITEMS as readonly string[]).includes(name) && !plain(path.join(root, name)))
			stay(name, { file: path.join(root, name), problem: "is not a plain file or folder" });
	}
	for (const [name, marker] of held) stay(name, { file: path.join(root, name), problem: `stays for marker ${marker}` });
	for (const [file, problem] of problems) stay(top(file), { file, problem });
	const settle = () => {
		for (let changed = true; changed;) {
			changed = false;
			for (const [file, targets] of needs) {
				const from = top(file);
				if (stays.has(from)) continue;
				for (const target of targets) {
					const to = top(target);
					if (to === from || !stays.has(to)) continue;
					stays.set(from, stays.get(to)!);
					changed = true;
					break;
				}
			}
		}
	};
	settle();
	// omp loads only a root index when there is one. A module file moved without
	// it would load from the Kit copy as a new provider, so all of them stay.
	if (rootIndex && stays.has(top(rootIndex))) {
		for (const name of names) if (moduleLike(path.join(root, name))) stay(name, stays.get(top(rootIndex))!);
		settle();
	}
	const loaded = new Set(modules.map(top));
	const moving = new Set(names.filter(name => !stays.has(name) && (kitItemName(name) || loaded.has(name))));
	for (let changed = true; changed;) {
		changed = false;
		for (const [file, targets] of needs) if (moving.has(top(file))) for (const target of targets) {
			if (moving.has(top(target))) continue;
			moving.add(top(target));
			changed = true;
		}
	}
	const staying = modules.filter(file => !moving.has(top(file))).map(file => {
		const cause = stays.get(top(file))!;
		return { file: path.join(source, path.relative(root, file)), why: cause.file === file ? cause.problem : `${path.relative(root, cause.file)} ${cause.problem}` };
	});
	return { moving, modules: loaded, staying,
		...(staying.length && { imports: retainedImports(source, staying.map(({ file }) => path.relative(source, file)), known) }) };
}
