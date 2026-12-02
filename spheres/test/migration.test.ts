import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath, legacySphereSources, readSpherePolicy, sha256 } from "../src/index.ts";

const modulePath = path.resolve(import.meta.dir, "../src/index.ts");
const cli = path.resolve(import.meta.dir, "../../bin/simul");
// This source uses the v1 envelope and keys on purpose.
const legacy = '{"version":1,"owner":"tools","areas":[{"name":"source","paths":["~/source"]}]}\n';

async function scratch(run: (dir: string, file: string, source: string, env: Record<string, string>) => Promise<void>) {
	const dir = canonicalPath(fs.mkdtempSync(path.join(os.tmpdir(), "spheres-migrate-")));
	const env = { ...process.env, XDG_CONFIG_HOME: path.join(dir, "config"), XDG_STATE_HOME: path.join(dir, "state") } as Record<string, string>;
	const [source] = legacySphereSources(env, dir);
	const file = path.join(path.dirname(source), "spheres.json");
	fs.mkdirSync(path.dirname(source), { recursive: true });
	fs.writeFileSync(source, legacy);
	try { await run(dir, file, source, env); }
	finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

function worker(dir: string, file: string, source: string) {
	const script = path.join(dir, "writer.ts");
	fs.writeFileSync(script, `
		import { migrateSpheresFile, updateSpheresFile } from ${JSON.stringify(modulePath)};
		const id = process.argv[2];
		const [home, file, source] = ${JSON.stringify([dir, file, source])};
		console.log("ready");
		const result = migrateSpheresFile(file, [source], home, 1800000000);
		updateSpheresFile(file, raw => ({ ...raw!, [id]: true }));
		console.log(result.effect);
	`);
	return script;
}

test("two creators migrate once and their later locked writes both survive", () => scratch(async (dir, file, source) => {
	const app = worker(dir, file, source);
	fs.mkdirSync(`${source}.lock`);
	fs.writeFileSync(`${source}.lock/pid`, `${process.pid}\n`);
	const children = ["one", "two"].map(id => Bun.spawn([process.execPath, app, id], { stdout: "pipe", stderr: "pipe" }));
	try {
		const streams = children.map(child => child.stdout.getReader());
		await Promise.all(streams.map(async stream => {
			const message = await stream.read();
			expect(new TextDecoder().decode(message.value)).toBe("ready\n");
		}));
		expect(fs.existsSync(file)).toBe(false);
		fs.rmSync(`${source}.lock`, { recursive: true });
		const effects = await Promise.all(children.map(async (child, i) => {
			const stream = streams[i];
			const utf = new TextDecoder();
			let out = "";
			for (;;) {
				const chunk = await stream.read();
				if (chunk.done) break;
				out += utf.decode(chunk.value, { stream: true });
			}
			expect(await child.exited).toBe(0);
			expect(await new Response(child.stderr).text()).toBe("");
			return (out + utf.decode()).trim();
		}));
		expect(effects.sort()).toEqual(["existing", "written"]);
		expect(JSON.parse(fs.readFileSync(file, "utf8"))).toMatchObject({ one: true, two: true, editors: { simul: { migrated_from: { path: source, sha256: sha256(legacy), at: 1800000000 } } } });
		expect(fs.readFileSync(source, "utf8")).toBe(legacy);
		expect(fs.readdirSync(path.dirname(file)).sort()).toEqual([path.basename(source), path.basename(file)]);
	} finally {
		for (const child of children) if (child.exitCode === null) child.kill();
		await Promise.all(children.map(child => child.exited));
	}
}));

test("a reader uses the v2 file that a creator writes during conversion", () => scratch(async (dir, file, source) => {
	const app = worker(dir, file, source);
	const result = readSpherePolicy(file, [source], dir, ([p]) => {
		const bytes = fs.readFileSync(p);
		const child = Bun.spawnSync([process.execPath, app, "during-read"]);
		expect(child.stderr.toString()).toBe("");
		expect(child.exitCode).toBe(0);
		expect(child.stdout.toString()).toBe("ready\nwritten\n");
		return [{ path: p, text: bytes }];
	});
	expect(result.effect).toBe("existing");
	expect(result.file.present && result.file.raw["during-read"]).toBe(true);
	expect(fs.readFileSync(source, "utf8")).toBe(legacy);
}));

test("CLI readers do not migrate, but edit creates a v2 file before opening the editor", () => scratch(async (dir, file, source, env) => {
	const list = Bun.spawnSync([cli, "list", "--json"], { env });
	expect(list.exitCode).toBe(0);
	expect(JSON.parse(list.stdout.toString()).spheres.map((s: { name: string }) => s.name)).toEqual(["source"]);
	const focus = Bun.spawnSync([cli, "focus", "set", "source"], { env });
	expect(focus.exitCode).toBe(0);
	expect(fs.existsSync(file)).toBe(false);
	const edit = Bun.spawnSync([cli, "edit"], { env: { ...env, VISUAL: "", EDITOR: "true" } });
	expect(edit.stdout.toString()).toBe("no change\n");
	expect(edit.exitCode).toBe(0);
	const r = readSpherePolicy(file, [source], dir);
	expect(r.file.present && r.file.raw.editors).toMatchObject({ simul: { migrated_from: { path: source, sha256: sha256(legacy) } } });
	expect(fs.readFileSync(source, "utf8")).toBe(legacy);
}));
