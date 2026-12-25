import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { expect } from "bun:test";
import "./omp-natives";

import type { Plan } from "../src/kit/engine/steps";
import type { CopyListEdit } from "../src/kit/deny";
import type { ChezmoiOwner } from "../src/kit/scan-owners";
import { scratch } from "./scratch.ts";
type Change = { id: string; op: string; draft: { selection?: { name: string }[] } };
export type HistoryRow = Change & { blocked?: string; by?: Change; recover?: string };
export type Reply = { id: string; effect: string; phase: string; refused?: string; undo?: string; draft?: Reply; consentTarget?: string; consentTargets?: string[]; before: unknown;
	chezmoiOwner?: ChezmoiOwner;
	keptFolders?: string[]; kept?: string[]; entries?: HistoryRow[];
	proposal?: Plan["proposal"]; manualEdit?: CopyListEdit["manualEdit"]; actions?: string[]; target?: string; kitFolder?: Plan["kitFolder"];
	after: { projects: { path: string; cells: { path: string; open: boolean }[] }[] }; warnings: string[]; surprises?: string[]; loses?: Plan["loses"]; steps: { type: string; paths: string[]; target?: string }[] };
const scanner = process.env.SIMUL_KIT_TEST_SCANNER ?? path.join(import.meta.dir, "../src/kit/scan.ts");
const engine = path.join(import.meta.dir, "../src/kit/engine/cli.ts");
const code = `import {kitWriteCli} from ${JSON.stringify(engine)}; import {scanKit,projectKit} from ${JSON.stringify(scanner)}; process.exit(kitWriteCli(process.argv.slice(1), scanKit, (scan,dir,planned,files,forecast)=>projectKit(scan,dir,planned,undefined,forecast==="init")));`;
const planModule = path.join(import.meta.dir, "../src/kit/engine/plan.ts");
const compareCode = `import {summarize} from ${JSON.stringify(planModule)}; import {scanKit,projectKit} from ${JSON.stringify(scanner)}; console.log(JSON.stringify(summarize(scanKit({chezmoi:false}), JSON.parse(process.argv[1]), projectKit)));`;
export function write(file: string, bytes: string) { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, bytes); return file; }
export const json = (file: string, value: unknown) => write(file, JSON.stringify(value, null, 2) + "\n");
export const read = (file: string) => fs.readFileSync(file, "utf8");
export function skill(bundle: string, name: string, description = "A short description", other = "one") {
	return write(path.join(bundle, "skills", name, "SKILL.md"), `---\nname: ${name}\ndescription: ${description}\nother: ${other}\n---\nContent\n`);
}
/** Type, mode and bytes or link target of everything under each root; a root that is not there says so. */
export function manifest(roots: string[]) {
	const out: Record<string, string> = {};
	const visit = (file: string) => {
		const info = fs.lstatSync(file, { throwIfNoEntry: false });
		if (!info) { out[file] = "absent"; return; }
		const mode = (info.mode & 0o7777).toString(8);
		if (info.isSymbolicLink()) out[file] = `link ${fs.readlinkSync(file)}`;
		else if (info.isDirectory()) {
			out[file] = `dir ${mode}`;
			for (const name of fs.readdirSync(file).sort()) visit(path.join(file, name));
		} else out[file] = `file ${mode} ${fs.readFileSync(file).toString("base64")}`;
	};
	for (const root of roots) visit(root);
	return out;
}

export type Fixture = ReturnType<typeof fixture>;
export function fixture() {
	const root = fs.realpathSync(scratch("engine"));
	const rel = (...p: string[]) => path.join(root, ...p);
	const env = { ...process.env, HOME: root, XDG_CONFIG_HOME: rel("config"), XDG_CONFIG_DIRS: rel("config-dirs"), XDG_STATE_HOME: rel("state"),
		XDG_DATA_HOME: rel("data"), XDG_DATA_DIRS: rel("data-dirs"), XDG_CACHE_HOME: rel("cache"), OMP_PROFILE: "", PI_CODING_AGENT_DIR: rel("omp"),
		SIMUL_SPHERES_BUNDLE: rel("spheres-bundle") };
	const a = rel("a"), b = rel("b"), aProject = rel("ap"), bProject = rel("bp"), shelf = rel("config/simul/shelf"), policy = rel("config/simul/spheres.json");
	for (const dir of [a, b, aProject, bProject, env.PI_CODING_AGENT_DIR, rel(".Trash")]) fs.mkdirSync(dir, { recursive: true });
	const spheres = [{ name: "a", projects_folder: aProject, bundles: [a] }, { name: "b", projects_folder: bProject, bundles: [b] }];
	json(policy, { version: 2, owner: "tools", spheres, lists: {} });
	function cli(args: string[], input?: unknown, crash?: string) {
		const p = Bun.spawnSync([process.execPath, "-e", code, "--", ...args], { env: { ...env, SIMUL_KIT_TEST_CRASH: crash },
			stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)), stdout: "pipe", stderr: "pipe" });
		if (p.signalCode) return { crash: p.signalCode, status: null, reply: null };
		const output = p.stdout.toString();
		if (!output) throw new Error(p.stderr.toString());
		return { status: p.exitCode, crash: null, reply: JSON.parse(output) as Reply };
	}
	function ok(args: string[], input?: unknown) {
		const p = cli(args, input);
		if (p.status !== 0) throw new Error(JSON.stringify(p.reply));
		return p.reply!;
	}
	function refuse(args: string[], reason: RegExp, input?: unknown) {
		const p = cli(args, input);
		expect(p.status).toBe(1);
		expect(p.reply?.refused).toMatch(reason);
		return p.reply!;
	}
	function plan(input: unknown) { return ok(["plan", "-"], input); }
	function compareDraft(j: Reply) {
		const observed = Bun.spawnSync([process.execPath, "-e", compareCode, "--", JSON.stringify(j.after.projects.map(project => project.path))], { env });
		if (!observed.success) throw new Error(observed.stderr.toString());
		expect(JSON.parse(observed.stdout.toString())).toEqual(j.after);
	}
	function apply(j: Reply) {
		const done = ok(["apply", j.id, j.effect, "--yes"]);
		compareDraft(j);
		return done;
	}
	function undo(j: Reply) { return ok(["undo", j.id, "--yes"]); }
	function grant(target: string) { ok(["consent", "grant", "-", "--yes"], { target }); }
	function close() { fs.rmSync(root, { recursive: true, force: true }); }
	return { rel, env, root, a, b, shelf, policy, spheres, aProject, bProject, cli, ok, refuse, plan, apply, undo, grant, compareDraft, close };
}
