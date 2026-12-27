import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { isolatedCommand } from "../src/kit/discovery-isolation";
import type { WorkerResult } from "../src/kit/discovery-worker";
import { evidence } from "../src/kit/engine/disk";
import type { Journal } from "../src/kit/journal";
import type { KitNotice } from "../src/kit/types";
import { read, write } from "./kit-engine-fixture";
import { adopt, layout } from "./kit-folder-fixture";
import { HANG_MS, scratch } from "./scratch.ts";
import { startOnce } from "./start-once";

const root = fs.realpathSync(scratch("walk"));
const damaged = "22222222-2222-2222-2222-222222222222.json";

/** The fixture omp reports `bundles` for one project or for each of the two spheres. */
function reachScan(f: { rel: (...parts: string[]) => string; aProject: string; env: NodeJS.ProcessEnv }, bundles: string[], project?: string) {
	const checked: WorkerResult = { active: [], candidates: [], switchedOff: [], spheres: [], allow: [], deny: [], bundles, startupSources: [], warnings: 0,
		removals: [], disabled: [], ignoredSkills: [], disabledAgents: [] };
	const reply = `\u001esimul-kit ${JSON.stringify({ result: project ? checked : [checked, checked] })}\n`;
	const source = write(f.rel("fake/omp.ts"), `if (process.argv.includes("--version")) { console.log("omp/9.9.9"); process.exit(0); }\nprocess.stdout.write(${JSON.stringify(reply)});\n`);
	const executable = f.rel("fake/bin/omp");
	const built = Bun.spawnSync([process.execPath, "build", "--compile", source, "--outfile", executable], { cwd: f.rel("fake"), stdout: "ignore", stderr: "pipe" });
	if (!built.success) throw new Error(built.stderr.toString());
	startOnce(executable);
	fs.mkdirSync(f.rel("fake/natives/9.9.9"), { recursive: true });
	const args = project ? ["discover", "--project", project] : ["scan", "--reach"];
	return () => Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../src/kit/read-cli.ts"), ...args, "--json"], {
		cwd: f.aProject, env: { ...f.env, PATH: `${f.rel("fake/bin")}:/usr/bin:/bin`, PI_NATIVES_DIR: f.rel("fake/natives") }, stdin: "ignore", timeout: HANG_MS,
	});
}

function checkedReply(run: { success: boolean; stdout: Buffer; stderr: Buffer }) {
	if (!run.success) throw new Error(run.stderr.toString());
	const reply = JSON.parse(run.stdout.toString()) as { notices: KitNotice[]; columns: { checked: boolean }[] };
	expect(reply.columns.map(column => column.checked)).toEqual([true, true]);
	return reply;
}

const canCheck = Boolean(isolatedCommand([process.execPath]));

test.if(canCheck)("a reach scan of a configured Kit with no adoption passes a damaged unrelated journal, and names a damaged setup", () => {
	const f = layout();
	try {
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const dir = f.rel("state/simul/kit-journal"), scan = reachScan(f, []);
		const other = path.join(dir, damaged);
		fs.writeFileSync(other, "{damaged", { mode: 0o600 });
		const journals = () => Object.fromEntries(fs.readdirSync(dir).filter(name => name.endsWith(".json")).map(name => [name, read(path.join(dir, name))]));
		const before = journals();
		expect(checkedReply(scan()).notices.filter(notice => notice.path === dir)).toEqual([]);
		expect(journals()).toEqual(before);
		// Move the good receipt away: the walk must reach the damaged one, which can be the setup that Kit needs.
		for (const name of Object.keys(before)) if (name !== damaged) fs.unlinkSync(path.join(dir, name));
		fs.writeFileSync(other, '{"plan":{"op":"setup-folder"', { mode: 0o600 });
		const refused = scan();
		expect(refused.exitCode).not.toBe(0);
		expect(refused.stderr.toString()).toContain("The Kit journal is not valid JSON");
	} finally { f.close(); }
});

/** A closed setup that copied the Shelf to another disk still holds the original. */
function relocatedShelf(f: { rel: (...parts: string[]) => string }) {
	const dir = f.rel("state/simul/kit-journal"), id = "33333333-3333-3333-3333-333333333333";
	const from = f.rel("old-shelf"), held = f.rel("held-shelf"), copy = f.rel("copied-shelf");
	for (const shelf of [held, copy]) write(path.join(shelf, "skills/kept/SKILL.md"), "Shelf skill\n");
	const item = evidence(held)!;
	const setup: Journal = { version: 1, host: read(path.join(dir, ".host-id")).trim(), phase: "done", closed: true, cursor: 1,
		plan: { version: 1, id, op: "setup-folder", access: [], warnings: [], before: null, after: null,
			shelfRelocation: { from, to: copy, nodes: [] }, steps: [{ type: "hold-original", from, to: held, item, copy }] },
		inverse: [{ type: "restore-original", from: held, to: from, item, copy, stage: `${held}-undo` }] };
	const relocated = path.join(dir, `${id}.json`);
	fs.writeFileSync(relocated, `${JSON.stringify(setup)}\n`, { mode: 0o600 });
	return { dir, held, copy, relocated };
}

test.if(canCheck)("project discovery clears the held Shelf without an open adoption and keeps the Kit copy", () => {
	const f = layout();
	try {
		f.applyPlan(f.plan({ op: "setup-folder" }));
		const { held, copy } = relocatedShelf(f);
		const run = reachScan(f, [], f.aProject)();
		if (!run.success) throw new Error(run.stderr.toString());
		expect(JSON.parse(run.stdout.toString()).status).toBe("checked");
		expect(fs.existsSync(held)).toBe(false);
		expect(fs.existsSync(`${held}-dispose`)).toBe(false);
		expect(read(path.join(copy, "skills/kept/SKILL.md"))).toBe("Shelf skill\n");
	} finally { f.close(); }
});

test.if(canCheck)("a successful reach clears adopted and relocated originals and parses no unrelated journal", () => {
	const f = layout();
	try {
		const content = read(f.file), draft = adopt(f);
		f.applyPlan(draft);
		const { dir, held, copy, relocated } = relocatedShelf(f), other = path.join(dir, damaged);
		fs.writeFileSync(other, "{damaged", { mode: 0o600 });
		const originals = draft.steps.filter(step => step.type === "hold-original").map(step => step.paths[1]);
		expect(originals.length).toBeGreaterThan(0);
		for (const file of [...originals, held]) expect(fs.existsSync(file)).toBe(true);
		const reply = checkedReply(reachScan(f, [f.destination])());
		expect(reply.notices.filter(notice => notice.path === dir)).toEqual([]);
		for (const file of [...originals, held]) for (const left of [file, `${file}-dispose`]) expect(fs.existsSync(left)).toBe(false);
		expect(read(path.join(copy, "skills/kept/SKILL.md"))).toBe("Shelf skill\n");
		expect(read(other)).toBe("{damaged");
		// The receipt stays, so Undo still works from the verified Kit copy.
		for (const file of [relocated, other]) fs.unlinkSync(file);
		f.undo(draft);
		expect(read(f.file)).toBe(content);
	} finally { f.close(); }
});

// Journals are never removed, so a scan parses only those of the operation that it reads.
test("a scan reads its closed adoption and parses no journal of another operation", () => {
	const dir = path.join(root, "state/simul/kit-journal"), host = "00000000-0000-0000-0000-000000000000";
	const adopted = "11111111-1111-1111-1111-111111111111";
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	fs.mkdirSync(path.join(root, "home"));
	const put = (name: string, text: string) => fs.writeFileSync(path.join(dir, name), text, { mode: 0o600 });
	put(".host-id", `${host}\n`);
	put(`${adopted}.json`, `${JSON.stringify({ version: 1, host, plan: { id: adopted, op: "adopt-bundle" }, phase: "done", closed: true })}\n`);
	put("22222222-2222-2222-2222-222222222222.json", "{damaged");
	const run = Bun.spawnSync([process.execPath, path.join(import.meta.dir, "../src/kit/read-cli.ts"), "scan", "--json"], {
		env: { PATH: process.env.PATH, HOME: path.join(root, "home"), XDG_STATE_HOME: path.join(root, "state") },
		stdin: "ignore",
	});
	expect(run.stderr.toString()).toBe("");
	expect(JSON.parse(run.stdout.toString()).closedAdoptions).toEqual([adopted]);
});
