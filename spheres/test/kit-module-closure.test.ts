import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect, test } from "bun:test";
import { providerMoves } from "../src/kit/engine/module-closure.ts";

function bundle(files: Record<string, string>) {
	const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "simul-kit-closure-")));
	const source = path.join(root, "project", ".agents");
	for (const [name, text] of Object.entries(files)) {
		const file = path.join(root, name);
		fs.mkdirSync(path.dirname(file), { recursive: true });
		fs.writeFileSync(file, text);
	}
	fs.mkdirSync(source, { recursive: true });
	return { root, source };
}
function moves(files: Record<string, string>, held = new Map<string, string>()) {
	const { root, source } = bundle(files);
	try {
		const result = providerMoves(source, path.join(root, "kit/bundles/bundle"), fs.readdirSync(source).sort(), held);
		return { moving: [...result.moving].sort(), staying: Object.fromEntries(result.staying.map(({ file, why }) => [path.relative(source, file), why])) };
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
}
const at = (files: Record<string, string>) => Object.fromEntries(Object.entries(files).map(([name, text]) => [`project/.agents/${name}`, text]));

test.each([
	["a URL beside the module", "export const f = new URL('./a.txt', import.meta.url);", { "a.txt": "a" }, ["a.txt", "m.ts"]],
	["a joined folder path", "import path from 'node:path';\nexport const f = path.join(import.meta.dir, 'data', 'x.json');", { "data/x.json": "{}" }, ["data", "m.ts"]],
	["a CommonJS folder path", "const { join } = require('path');\nmodule.exports = join(__dirname, 't.md');", { "t.md": "t" }, ["m.ts", "t.md"]],
	["a template path", "export const f = `${import.meta.dir}/tpl.txt`;", { "tpl.txt": "t" }, ["m.ts", "tpl.txt"]],
	["an added path", "export const f = import.meta.dirname + '/c.txt';", { "c.txt": "c" }, ["c.txt", "m.ts"]],
	["a resolved module", "export const f = import.meta.resolve('./k.ts');", { "k.ts": "export {};" }, ["k.ts", "m.ts"]],
	["a resolved file", "export const f = require.resolve('./r.json');", { "r.json": "{}" }, ["m.ts", "r.json"]],
	["a lazy import", "export const f = () => import('./lazy/index.ts');", { "lazy/index.ts": "export {};" }, ["lazy", "m.ts"]],
	["a JSON import", "import data from './d.json';\nexport default data;", { "d.json": "{}" }, ["d.json", "m.ts"]],
	["omp's packages and builtins", "import { Type } from '@sinclair/typebox';\nimport type { ExtensionAPI } from '@oh-my-pi/pi-coding-agent';\nimport fs from 'fs';\nimport { Database } from 'bun:sqlite';\nexport default (pi: ExtensionAPI) => [Type, fs, Database, import.meta.main];", {}, ["m.ts"]],
	["a comment that names a run-time import", "// import(name) and import.meta.dir\nexport default 1;", {}, ["m.ts"]],
] as const)("A module moves with %s", (_, module, extra, moving) => {
	expect(moves(at({ "m.ts": module, ...extra }))).toEqual({ moving: [...moving], staying: {} });
});

test.each([
	["a joined name", "import path from 'node:path';\nexport const f = (name: string) => path.join(import.meta.dir, name);", "builds a file path at run time"],
	["its own path", "console.log(import.meta.path);\nexport default 1;", "builds a file path at run time"],
	["__filename", "export default __filename;", "builds a file path at run time"],
	["a template import", "export default (n: string) => import(`./x-${n}.ts`);", "builds an import path at run time"],
	["a computed require", "export default (name: string) => require(name);", "builds an import path at run time"],
	["an import outside the bundle", "import { far } from '../outside.ts';\nexport default far;", "imports ../outside.ts from outside the bundle"],
	["a package lookup", "import { z } from 'zod';\nexport default z;", "imports package zod"],
	["a missing import", "import './missing.ts';\nexport default 1;", "imports ./missing.ts, which is missing"],
	["a file outside the bundle", "import path from 'node:path';\nexport const f = path.join(import.meta.dir, '..', 'x.json');", "reads ../x.json from outside the bundle"],
	["a missing file", "export const f = new URL('./gone.txt', import.meta.url);", "reads gone.txt, which is missing"],
	["a syntax error", "export default (;", "is not readable as a module"],
] as const)("A module stays with %s, and Kit says why", (_, module, why) => {
	expect(moves({ "project/outside.ts": "export const far = 1;", "project/x.json": "{}", ...at({ "m.ts": module, "skills/s/SKILL.md": "s" }) }))
		.toEqual({ moving: ["skills"], staying: { "m.ts": why } });
});

test("A re-export chain carries the cause back to the module omp loads", () => {
	expect(moves({ "project/outside.ts": "export const far = 1;", ...at({
		"a.ts": "export * from './b/index.ts';",
		"b/index.ts": "export * from './c.ts';",
		"b/c.ts": "export { far } from '../../outside.ts';",
	}) })).toEqual({ moving: [], staying: {
		"a.ts": "b/c.ts imports ../../outside.ts from outside the bundle",
		"b/index.ts": "b/c.ts imports ../../outside.ts from outside the bundle",
	} });
});

test("A shared helper moves with the module that can move; the other module stays for its own reason", () => {
	expect(moves({ "project/outside.ts": "export const far = 1;", ...at({
		"first.ts": "import { h } from './shared/h.ts';\nimport { far } from '../outside.ts';\nexport default h + far;",
		"second.ts": "import { h } from './shared/h.ts';\nexport default h;",
		"shared/h.ts": "export const h = 1;",
	}) })).toEqual({ moving: ["second.ts", "shared"], staying: { "first.ts": "imports ../outside.ts from outside the bundle" } });
});

test("A helper that cannot move keeps every module that imports it", () => {
	const { root, source } = bundle(at({ "m.ts": "import { h } from './shared/h.ts';\nexport default h;", "shared/h.ts": "export const h = 1;", "skills/s/SKILL.md": "s" }));
	try {
		fs.linkSync(path.join(source, "shared/h.ts"), path.join(root, "second-name.ts"));
		const result = providerMoves(source, path.join(root, "kit/bundles/bundle"), fs.readdirSync(source).sort(), new Map());
		expect([...result.moving].sort()).toEqual(["skills"]);
		expect(result.staying).toEqual([{ file: path.join(source, "m.ts"), why: "shared is not a plain file or folder" }]);
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});

test("An entry a marker holds keeps the modules that import it", () => {
	expect(moves(at({ "m.ts": "import data from './rules/data.json';\nexport default data;", "rules/data.json": "{}", "skills/s/SKILL.md": "s" }),
		new Map([["rules", "stays for marker gate: .agents/rules/data.json"]]))).toEqual({ moving: ["skills"], staying: { "m.ts": "rules stays for marker gate: .agents/rules/data.json" } });
});

test("A staying root index keeps every module file, so the Kit copy loads no new provider", () => {
	expect(moves({ "project/outside.ts": "export const far = 1;", ...at({
		"index.ts": "export { far } from '../outside.ts';",
		"other.ts": "export default 1;",
		"tools/index.ts": "export default 2;",
		"skills/s/SKILL.md": "s",
	}) })).toEqual({ moving: ["skills"], staying: { "index.ts": "imports ../outside.ts from outside the bundle" } });
});

test("A child package that names a provider outside the bundle refuses adoption", () => {
	const { root, source } = bundle({ "project/outside.ts": "export default 1;", ...at({ "pack/package.json": JSON.stringify({ omp: { extensions: ["../../outside.ts"] } }) }) });
	try {
		expect(() => providerMoves(source, path.join(root, "kit/bundles/bundle"), fs.readdirSync(source).sort(), new Map())).toThrow("A provider manifest names a file outside");
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});

test("A child package moves with the provider in its sibling folder", () => {
	expect(moves(at({ "pack/package.json": JSON.stringify({ omp: { extensions: ["../helpers/provider.ts"] } }),
		"helpers/provider.ts": "export default () => {};", "skills/s/SKILL.md": "s" })))
		.toEqual({ moving: ["helpers", "pack", "skills"], staying: {} });
});

test("A provider stays when the manifest's path depends on its old bundle name", () => {
	expect(moves(at({ "pack/package.json": JSON.stringify({ omp: { extensions: ["../../.agents/helpers/provider.ts"] } }),
		"helpers/provider.ts": "export default () => {};", "skills/s/SKILL.md": "s" })))
		.toEqual({ moving: ["skills"], staying: { "helpers/provider.ts": "pack/package.json names ../../.agents/helpers/provider.ts, which changes path in the Kit folder" } });
});

test("Kit keeps a provider when its relative path leaves and re-enters the source by its old name", () => {
	expect(moves(at({ "m.ts": "export { h } from '../.agents/support/h';", "support/h.ts": "export const h = 1;",
		"skills/s/SKILL.md": "s" }))).toEqual({ moving: ["skills"],
		staying: { "m.ts": "imports ../.agents/support/h, which changes path in the Kit folder" } });
});

test("Kit keeps a provider that imports through a link or names an absolute file outside its bundle", () => {
	const { root, source } = bundle({ "project/outside.ts": "export default 1;", ...at({
		"m.ts": "export { value } from './alias';",
		"data/actual.ts": "export const value = 1;",
		"skills/s/SKILL.md": "s",
	}) });
	try {
		fs.symlinkSync("data/actual.ts", path.join(source, "alias.ts"));
		const outside = path.join(root, "project/outside.ts");
		fs.writeFileSync(path.join(source, "absolute.ts"), `export { default } from ${JSON.stringify(outside)};`);
		const result = providerMoves(source, path.join(root, "kit/bundles/bundle"), fs.readdirSync(source).sort(), new Map());
		expect([...result.moving]).toEqual(["skills"]);
		expect(result.staying).toEqual([
			{ file: path.join(source, "absolute.ts"), why: `imports ${outside} from outside the bundle` },
			{ file: path.join(source, "alias.ts"), why: "is a linked provider" },
			{ file: path.join(source, "m.ts"), why: "imports ./alias through a link or a package path that changes location" },
		]);
	} finally { fs.rmSync(root, { recursive: true, force: true }); }
});
