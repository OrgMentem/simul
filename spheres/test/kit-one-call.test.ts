import * as fs from "node:fs";
import * as path from "node:path";
import { randomUUID } from "node:crypto";
import { expect, test } from "bun:test";
import { fixture, manifest, read, skill, write, type Fixture, type Reply } from "./kit-engine-fixture";
import { isolatedCommand } from "../src/kit/discovery-isolation";

const src = path.join(import.meta.dir, "../src/kit");
// The CLI with a check that runs `KIT_TEST_CHECK` while it is under way, where omp's check of the folders sits.
const code = `import {kitWriteCli} from ${JSON.stringify(`${src}/engine/cli.ts`)}; import {scanKit,projectKit} from ${JSON.stringify(`${src}/scan.ts`)}; import * as fs from "node:fs";
const project = (scan,dir,planned,files,forecast) => projectKit(scan,dir,planned,undefined,forecast==="init");
project.prepareAll = () => { const run = process.env.KIT_TEST_CHECK; if (!run) return; if (run === "die") process.kill(process.pid, "SIGKILL");
	const [file, text] = JSON.parse(run); fs.writeFileSync(file, text); };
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

// The check's runner with a fake omp: it answers each folder with the size of the batch that checked it, and
// hangs on a folder named `hang` until its deadline, as the worker does. The runner and its omp are their own
// processes on the platform clock, which fake timers do not reach.
test.if(Boolean(isolatedCommand([process.execPath])))("one omp checks the folders; a folder that hangs does not cost the healthy folders their check", async () => {
	const f = fixture();
	try {
		const fake = write(f.rel("fake-omp.ts"), `import * as fs from "node:fs";
const request = JSON.parse(fs.readFileSync(process.env.SIMUL_KIT_REQUEST, "utf8"));
const result = request.jobs.map(() => null);
for (const [i, job] of request.jobs.entries()) {
	if (job.project.endsWith("hang")) { await Bun.sleep(request.ms - 300); break; }
	result[i] = { folder: job.project, batch: request.jobs.length };
}
await Bun.write(Bun.stdout, "\\u001esimul-kit " + JSON.stringify({ result }) + "\\n");
`);
		const executable = f.rel("bin", "omp");
		const built = Bun.spawnSync([process.execPath, "build", "--compile", fake, "--outfile", executable], { cwd: f.root, stdout: "ignore", stderr: "pipe" });
		if (!built.success) throw new Error(built.stderr.toString());
		fs.mkdirSync(f.rel("natives", "9.9.9"), { recursive: true });
		const check = async (folders: string[]) => {
			const jobs = folders.map(folder => ({ folder: f.rel(folder), input: { policy: null, remotes: [] } }));
			const run = Bun.spawn([process.execPath, `${src}/preview-runner.ts`], {
				env: { ...f.env, PI_NATIVES_DIR: f.rel("natives") }, stdout: "pipe",
				stdin: Buffer.from(JSON.stringify({ omp: { executable, version: "9.9.9" }, agentDir: f.env.PI_CODING_AGENT_DIR, home: f.root,
					profile: "", groups: [jobs], budget: 4_000 })) });
			return (await new Response(run.stdout).json() as (string | { folder: string; batch: number })[][])[0];
		};
		expect((await check(["one", "two", "three", "four", "five"])).map(reply => typeof reply === "string" ? reply : reply.batch))
			.toEqual([5, 5, 5, 5, 5]);
		const [hung, ...healthy] = await check(["hang", "one", "two", "three"]);
		expect(hung).toMatch(/reached its deadline/);
		expect(healthy.map(reply => typeof reply === "string" ? reply : reply.folder)).toEqual(["one", "two", "three"].map(folder => f.rel(folder)));
	} finally { f.close(); }
}, 30_000);
