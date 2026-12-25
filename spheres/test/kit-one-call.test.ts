import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { expect, test } from "bun:test";
import { fixture, json, manifest, read, skill, write, type Fixture, type Reply } from "./kit-engine-fixture";
import { isolatedCommand } from "../src/kit/discovery-isolation";
import { startOnce } from "./start-once";

const src = path.join(import.meta.dir, "../src/kit");
const chez = Bun.which("chezmoi");
// The CLI with a check that runs `KIT_TEST_CHECK` while it is under way, where omp's check of the folders sits:
// it writes `[file, text]`, or renames `[file, null, to]`.
const code = `import {kitWriteCli} from ${JSON.stringify(`${src}/engine/cli.ts`)}; import {scanKit,projectKit} from ${JSON.stringify(`${src}/scan.ts`)}; import * as fs from "node:fs";
const project = (scan,dir,planned,files,forecast) => projectKit(scan,dir,planned,undefined,forecast==="init");
project.prepareAll = () => { const run = process.env.KIT_TEST_CHECK; if (!run) return; if (run === "die") process.kill(process.pid, "SIGKILL");
	const [file, text, to] = JSON.parse(run); if (to) fs.renameSync(file, to); else fs.writeFileSync(file, text); };
process.exit(kitWriteCli(process.argv.slice(1), scanKit, project));`;

function direct(f: Fixture, request: unknown, env: Record<string, string> = {}, id = randomUUID()) {
	const run = Bun.spawnSync([process.execPath, "-e", code, "--", "plan", "-", `--direct=${id}`, "--yes"], { env: { ...f.env, ...env },
		stdin: Buffer.from(JSON.stringify(request)), stdout: "pipe", stderr: "pipe" });
	return { id, signal: run.signalCode, reply: run.signalCode ? undefined : JSON.parse(run.stdout.toString()) as Reply };
}
const edit = (file: string, name: string, description: string) => ({ op: "edit", path: file, name, kind: "skill",
	fields: { description }, expected: { description: "A short description" }, expectedPresent: { description: true } });

test("one call writes a change with no surprise, and writes nothing for a draft, which leaves nothing to recover", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes");
		const done = direct(f, edit(file, "notes", "Edited in one call"));
		expect(done.reply).toMatchObject({ id: done.id, phase: "done", surprises: [] });
		expect(read(file)).toContain("Edited in one call");
		f.undo(done.reply!);

		skill(f.b, "rival");
		const before = manifest([f.a, f.policy]);
		const draft = direct(f, { op: "edit", path: file, name: "notes", kind: "skill", fields: { name: "rival" } });
		expect(draft.reply?.phase).toBe("planned");
		expect(draft.reply?.surprises?.length).toBeGreaterThan(0);
		expect(manifest([f.a, f.policy])).toEqual(before);
		expect(f.ok(["recover", draft.id])).toMatchObject({ phase: "planned", actions: [] });

		expect(direct(f, edit(file, "notes", "Again"), {}, done.id).reply?.refused).toMatch(/already has a change/);
		expect(manifest([f.a, f.policy])).toEqual(before);
	} finally { f.close(); }
});

test("an edit of the changed file or of the spheres file during the check refuses the one call, which writes nothing", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), text = read(file);
		const outside = text.replace("A short description", "Changed by hand");
		const changed = direct(f, edit(file, "notes", "Mine"), { KIT_TEST_CHECK: JSON.stringify([file, outside]) });
		expect(changed.reply?.refused).toBeDefined();
		expect(read(file)).toBe(outside);
		expect(f.ok(["recover", changed.id])).toMatchObject({ phase: "planned", actions: [] });

		// A Delete takes the file in several steps: a later step's file changed, so no step runs.
		write(file, text);
		const removed = direct(f, { op: "delete", path: file, name: "notes", kind: "skill" }, { KIT_TEST_CHECK: JSON.stringify([file, outside]) });
		expect(removed.reply?.refused).toMatch(/Changed on disk/);
		expect(fs.existsSync(f.rel(".Trash", "notes"))).toBe(false);
		expect(read(file)).toBe(outside);

		// The spheres file decided what the plan saw, though this change writes only the skill.
		write(file, text);
		const spheres = read(f.policy).replace(`"lists": {}`, `"lists": { "quiet": { "items": [] } }`);
		const moved = direct(f, edit(file, "notes", "Mine"), { KIT_TEST_CHECK: JSON.stringify([f.policy, spheres]) });
		expect(moved.reply?.refused).toMatch(/spheres file changed during the check/);
		expect(read(file)).toBe(text);
	} finally { f.close(); }
});

test("a rename during the check refuses the one call: it takes no item by its inode", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = write(path.join(f.a, "rules", "old.md"), "---\nalwaysApply: true\n---\nFixture rule.\n");
		const kept = path.join(f.a, "rules", "keep.md"), text = read(file);
		const removed = direct(f, { op: "delete", path: file, name: "old", kind: "rule" }, { KIT_TEST_CHECK: JSON.stringify([file, null, kept]) });
		expect(removed.reply?.refused).toMatch(/Changed on disk/);
		expect(read(kept)).toBe(text);
		expect(fs.readdirSync(f.rel(".Trash"))).toEqual([]);
		expect(f.ok(["recover", removed.id])).toMatchObject({ phase: "planned", actions: [] });
	} finally { f.close(); }
});

/** The rule `owned` of bundle `a`, deployed by chezmoi with its exact owner enrolled. */
function owned(f: Fixture) {
	const dest = f.rel("a"), source = f.rel("chez-source");
	const config = { binary: chez, source, destination: dest, config: write(f.rel("chez-conf/config.toml"), ""),
		state: f.rel("state.db"), cache: f.rel("chez-cache") };
	const origin = write(path.join(source, "rules", "owned.md"), "---\ndescription: A short description\n---\nContent\n");
	const file = path.join(dest, "rules", "owned.md");
	const init = Bun.spawnSync([chez!, "-S", source, "-D", dest, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
		"--refresh-externals=never", "--no-tty", "apply", "--error-on-conflict"], { env: f.env });
	expect(init.stderr.toString()).toBe("");
	f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: file, source: origin, exact: true, config });
	return { origin, file, text: read(origin) };
}

test.skipIf(!chez)("a batch checks each owner's step before its first write, and writes all when nothing changed", () => {
	const f = fixture();
	try {
		const { origin, file, text } = owned(f);
		f.grant(f.a);
		const plain = skill(f.a, "plain");
		const request = { op: "delete", items: [{ path: plain, name: "plain", kind: "skill" }, { path: file, name: "owned", kind: "rule" }] };
		const stopped = direct(f, request, { KIT_TEST_CHECK: JSON.stringify([origin, text.replace("A short description", "Changed by hand")]) });
		expect(stopped.reply?.refused).toBeDefined();
		expect([fs.existsSync(plain), fs.existsSync(file)]).toEqual([true, true]);
		expect(fs.readdirSync(f.rel(".Trash"))).toEqual([]);
		expect(f.ok(["recover", stopped.id])).toMatchObject({ phase: "planned", actions: [] });

		write(origin, text);
		const done = direct(f, request);
		expect(done.reply).toMatchObject({ phase: "done" });
		expect([fs.existsSync(plain), fs.existsSync(file), fs.existsSync(origin)]).toEqual([false, false, false]);
		f.undo(done.reply!);
		expect([fs.existsSync(plain), read(file), read(origin)]).toEqual([true, text, text]);
	} finally { f.close(); }
}, 120_000);

test.skipIf(!chez)("a deployed file changed during the check refuses the one call before it starts to write", () => {
	const f = fixture();
	try {
		const { origin, file, text } = owned(f);
		const byHand = text.replace("A short description", "Changed by hand");
		const changed = direct(f, { ...edit(file, "owned", "Mine"), kind: "rule" }, { KIT_TEST_CHECK: JSON.stringify([file, byHand]) });
		expect(changed.reply?.refused).toBeDefined();
		expect([read(file), read(origin)]).toEqual([byHand, text]);
		expect(f.ok(["recover", changed.id])).toMatchObject({ phase: "planned", actions: [] });
	} finally { f.close(); }
}, 120_000);

test("a caller that saw a namesake gets a new description checked in every folder", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes");
		const request = edit(file, "notes", "A new one");
		expect((f.plan(request).before as { projects: unknown[] }).projects).toEqual([]);
		expect((f.plan({ ...request, checkLoads: true }).before as { projects: unknown[] }).projects.length).toBeGreaterThan(0);
	} finally { f.close(); }
});

/** Bundle `a` with the rule `owned` and the skill `notes`, the whole folder deployed by chezmoi, and the request that
 * renames the rule. */
function ownedBundle(f: Fixture) {
	const source = f.rel("chez-source");
	const config = { binary: chez, source, destination: f.root, config: write(f.rel("chez-conf/config.toml"), ""),
		state: f.rel("state.db"), cache: f.rel("chez-cache") };
	const origin = write(path.join(source, "a", "rules", "owned.md"), "---\ndescription: A short description\n---\nContent\n");
	skill(path.join(source, "a"), "notes");
	const init = Bun.spawnSync([chez!, "-S", source, "-D", f.root, "-c", config.config, "--persistent-state", config.state, "--cache", config.cache,
		"--refresh-externals=never", "--no-tty", "apply", "--error-on-conflict"], { env: f.env });
	expect(init.stderr.toString()).toBe("");
	f.ok(["consent", "grant", "-", "--yes"], { kind: "chezmoi", target: f.a, source: path.join(source, "a"), config });
	const file = path.join(f.a, "rules", "owned.md");
	return { source, origin, file, rename: { op: "edit", path: file, name: "owned", kind: "rule", fields: { name: "other" } } };
}

test.skipIf(!chez)("a source file that takes the new name during the check refuses the whole rename", () => {
	const f = fixture();
	try {
		const { source, origin, file, rename } = ownedBundle(f);
		const taken = path.join(source, "a", "rules", "other.md"), before = manifest([f.a, origin]);
		const stopped = direct(f, rename, { KIT_TEST_CHECK: JSON.stringify([taken, "Added by hand\n"]) });
		expect(stopped.reply?.refused).toContain(taken);
		expect(manifest([f.a, origin])).toEqual(before);
		expect(f.ok(["recover", stopped.id])).toMatchObject({ phase: "planned", actions: [] });
		expect(fs.existsSync(file)).toBe(true);
	} finally { f.close(); }
}, 120_000);

test.skipIf(!chez)("Undo of a chezmoi rename restores the source and the deployed file", () => {
	const f = fixture();
	try {
		const { source, rename } = ownedBundle(f);
		const before = manifest([f.a, path.join(source, "a")]);
		const done = direct(f, rename);
		expect(done.reply).toMatchObject({ phase: "done" });
		expect(fs.existsSync(path.join(source, "a", "rules", "other.md"))).toBe(true);
		f.undo(done.reply!);
		expect(manifest([f.a, path.join(source, "a")])).toEqual(before);
	} finally { f.close(); }
}, 120_000);

test.skipIf(!chez)("Undo of a chezmoi rename without Kit's copy of the source refuses before it writes", () => {
	const f = fixture();
	try {
		const { source, rename } = ownedBundle(f);
		const done = direct(f, rename).reply!;
		expect(done).toMatchObject({ phase: "done" });
		const state = f.rel("state"), copies = (fs.readdirSync(state, { recursive: true }) as string[]).filter(name => path.basename(name).startsWith(".owner-"));
		expect(copies.length).toBeGreaterThan(0);
		for (const name of copies) fs.rmSync(path.join(state, name), { recursive: true, force: true });
		const renamed = manifest([f.a, path.join(source, "a")]);
		f.refuse(["undo", done.id as string, "--yes"], /./);
		expect(manifest([f.a, path.join(source, "a")])).toEqual(renamed);
	} finally { f.close(); }
}, 120_000);

test.skipIf(!chez)("Undo of a chezmoi skill rename restores its folder in the source and in the home", () => {
	const f = fixture();
	try {
		const { source } = ownedBundle(f);
		const file = path.join(f.a, "skills", "notes", "SKILL.md");
		const before = manifest([f.a, path.join(source, "a")]);
		const done = direct(f, { op: "edit", path: file, name: "notes", kind: "skill", fields: { name: "other" } });
		expect(done.reply).toMatchObject({ phase: "done" });
		f.undo(done.reply!);
		expect(manifest([f.a, path.join(source, "a")])).toEqual(before);
	} finally { f.close(); }
}, 120_000);

test("a folder that Kit cannot write refuses a change in the change's words", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), folder = path.join(f.a, "skills");
		fs.chmodSync(folder, 0o500);
		try {
			const stopped = direct(f, { op: "delete", path: file, name: "notes", kind: "skill" });
			expect(stopped.reply?.refused).toBe(`Kit cannot write in ${folder}, so the change would stop part way`);
			expect(fs.existsSync(file)).toBe(true);
		} finally { fs.chmodSync(folder, 0o700); }
	} finally { f.close(); }
});

test("a one call killed during its write recovers by the saved ID; killed during its check it leaves no journal", () => {
	const f = fixture();
	try {
		f.grant(f.a);
		const file = skill(f.a, "notes"), text = read(file);
		const checking = direct(f, edit(file, "notes", "Never"), { KIT_TEST_CHECK: "die" });
		expect(checking.signal).toBe("SIGKILL");
		expect(f.refuse(["recover", checking.id], /No Kit operation/)).toMatchObject({ missing: true });
		expect(read(file)).toBe(text);

		const writing = direct(f, edit(file, "notes", "Recovered"), { SIMUL_KIT_TEST_CRASH: "intent:0" });
		expect(writing.signal).toBe("SIGKILL");
		expect(f.ok(["recover", writing.id])).toMatchObject({ phase: "pending", actions: expect.arrayContaining(["finish"]) });
		expect(f.ok(["recover", writing.id, "finish", "--yes"]).phase).toBe("done");
		expect(read(file)).toContain("Recovered");
	} finally { f.close(); }
});

test("a check sweeps the mirrors that a dead process left, and no mirror in use", () => {
	const f = fixture();
	try {
		const tmp = f.rel("tmp"), dead = Bun.spawnSync(["/usr/bin/true"]).pid;
		const folder = (name: string, hours: number) => {
			const file = write(path.join(tmp, name, "planned"), "");
			const then = new Date(Date.now() - hours * 3_600_000);
			fs.utimesSync(path.dirname(file), then, then);
			return name;
		};
		// Left by a dead process; its own process runs; just made; no process ID, so perhaps not Kit's.
		folder(`kit-preview-${dead}-left`, 0.1);
		const kept = [folder(`kit-preview-${process.pid}-used`, 2), folder(`kit-preview-${dead}-fresh`, 0),
			folder("kit-preview-results", 2)];
		const run = Bun.spawnSync([process.execPath, "-e", `import {sweepScratch} from ${JSON.stringify(`${src}/omp-host.ts`)}; sweepScratch();`],
			{ env: { ...f.env, TMPDIR: tmp }, stderr: "pipe" });
		expect(run.stderr.toString()).toBe("");
		expect(fs.readdirSync(tmp).sort()).toEqual(kept.sort());
	} finally { f.close(); }
});

// The check's runner with a fake omp: it answers each folder with the size of the batch that checked it, and
// hangs on a folder named `hang` until its deadline, as the worker does. The runner and its omp are their own
// processes on the platform clock, which fake timers do not reach.
test.if(Boolean(isolatedCommand([process.execPath])))("one omp checks the folders; a folder that hangs does not cost the healthy folders their check", async () => {
	const f = fixture();
	try {
		const fake = write(f.rel("fake-omp.ts"), `import * as fs from "node:fs";
if (process.argv.includes("--version")) process.exit(0);
const request = JSON.parse(fs.readFileSync(process.env.SIMUL_KIT_REQUEST, "utf8"));
const result = request.jobs.map(() => null);
for (const [i, job] of request.jobs.entries()) {
	if (job.project.endsWith("hang")) { await Bun.sleep(request.ms - 300); break; }
	if (job.project.endsWith("slow")) await Bun.sleep(4_600);
	result[i] = { folder: job.project, batch: request.jobs.length };
}
await Bun.write(Bun.stdout, "\\u001esimul-kit " + JSON.stringify({ result }) + "\\n");
`);
		const executable = f.rel("bin", "omp");
		const built = Bun.spawnSync([process.execPath, "build", "--compile", fake, "--outfile", executable], { cwd: f.root, stdout: "ignore", stderr: "pipe" });
		if (!built.success) throw new Error(built.stderr.toString());
		// The runner splits a batch that has not answered after 3 s.
		startOnce(executable);
		fs.mkdirSync(f.rel("natives", "9.9.9"), { recursive: true });
		const check = async (folders: string[], budget = 4_000) => {
			const jobs = folders.map(folder => ({ folder: f.rel(folder), input: { policy: null, remotes: [] } }));
			const run = Bun.spawn([process.execPath, `${src}/preview-runner.ts`], {
				env: { ...f.env, PI_NATIVES_DIR: f.rel("natives") }, stdout: "pipe",
				stdin: Buffer.from(JSON.stringify({ omp: { executable, version: "9.9.9" }, agentDir: f.env.PI_CODING_AGENT_DIR, home: f.root,
					profile: "", groups: [jobs], budget })) });
			return (await new Response(run.stdout).json() as (string | { folder: string; batch: number })[][])[0];
		};
		expect((await check(["one", "two", "three", "four", "five"], 12_000)).map(reply => typeof reply === "string" ? reply : reply.batch))
			.toEqual([5, 5, 5, 5, 5]);
		const [hung, ...healthy] = await check(["hang", "one", "two", "three"]);
		expect(hung).toMatch(/reached its deadline/);
		expect(healthy.map(reply => typeof reply === "string" ? reply : reply.folder)).toEqual(["one", "two", "three"].map(folder => f.rel(folder)));
		// A short budget leaves no time to wait for the whole batch first: a folder that needs most of it is checked.
		const [, slow] = await check(["hang", "slow"], 6_000);
		expect(slow).toMatchObject({ folder: f.rel("slow") });
	} finally { f.close(); }
}, 120_000);
