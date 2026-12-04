import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath, convertLegacy, legacySphereSources, migrateSpheresFile, readSpherePolicy, sha256 } from "../src/index.ts";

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

test("migration preserves the exact number text in untouched metadata", () => scratch(async (dir, file, source) => {
	const text = legacy.replace('"owner":"tools"', '"owner":"tools","count":9007199254740993,"editors":{"simul":{"scale":1.0}}')
		.replace('"paths"', '"extra":[1.0,"\\u0041"],"paths"');
	fs.writeFileSync(source, text);
	expect(migrateSpheresFile(file, [source], dir).effect).toBe("written");
	const output = fs.readFileSync(file, "utf8");
	expect(output).toContain('"count": 9007199254740993');
	expect(output).toContain('"scale": 1.0');
	expect(output).toMatch(/"extra": \[\s+1\.0,\s+"A"\s+\]/);
}));

test("a retained v1 entry drops the v2 also_use field", () => {
	expect(convertLegacy('{"version":1,"areas":[{"name":"source","also_use":["another"]}]}', "/home/user"))
		.toMatchObject({ file: { spheres: [{ name: "source", projects_folder: null }] },
			report: expect.arrayContaining([{ code: "v1_key_dropped", from: "/areas/0/also_use", to: null }]) });
});

test("migration refuses a destination retargeted after it discovers the locks", () => scratch(async (dir, file, source) => {
	const a = path.join(dir, "a.json"), b = path.join(dir, "b.json");
	fs.symlinkSync(a, file);
	fs.mkdirSync(`${a}.lock`);
	fs.writeFileSync(`${a}.lock/pid`, `${process.pid}\n`);
	// The child polls for the v1 lock rather than waiting for a file-system
	// event: under load (the release gate) an FSEvents delivery can take
	// longer than the writer's lock wait, and the test then saw lock-busy.
	const child = Bun.spawn([process.execPath, "-e", `
		import * as fs from "node:fs";
		const [source, file, first, next] = process.argv.slice(1);
		console.log("ready");
		const deadline = Date.now() + 10000;
		while (!fs.existsSync(source + ".lock")) {
			if (Date.now() > deadline) process.exit(2);
			Bun.sleepSync(1);
		}
		fs.symlinkSync(next, file + ".new");
		fs.renameSync(file + ".new", file);
		fs.rmSync(first + ".lock", { recursive: true });
	`, source, file, a, b], { stdout: "pipe" });
	try {
		expect(new TextDecoder().decode((await child.stdout.getReader().read()).value)).toBe("ready\n");
		const result = migrateSpheresFile(file, [source], dir);
		expect(await child.exited).toBe(0);
		expect(result).toMatchObject({ effect: "refused", file: { reason: "migration_refused" } });
		expect(fs.readlinkSync(file)).toBe(b);
		expect(fs.existsSync(a)).toBe(false);
		expect(fs.existsSync(b)).toBe(false);
	} finally { if (child.exitCode === null) child.kill(); }
}));

for (const scenario of ["hard-link race", "unsupported hard link", "unsupported hard link with a dangling destination"])
	test(`migration publication: ${scenario}`, () => scratch(async (dir, file, source) => {
		const result = Bun.spawnSync([process.execPath, "-e", `
			const fs = require("node:fs");
			const [file, source, home] = process.argv.slice(1);
			const competing = '{"version":2,"spheres":[],"owner":"hand"}';
			const link = fs.linkSync;
			fs.linkSync = (temp, target) => {
				if (${scenario === "unsupported hard link with a dangling destination"}) fs.symlinkSync("other-file", target);
				if (${scenario !== "hard-link race"}) throw Object.assign(new Error("unsupported"), { code: "ENOTSUP" });
				fs.writeFileSync(target, competing);
				link(temp, target);
			};
			// Load the writer after installing the link failure.
			const { migrateSpheresFile } = await import(${JSON.stringify(modulePath)});
			console.log(JSON.stringify(migrateSpheresFile(file, [source], home)));
		`, file, source, dir]);
		expect(result.exitCode).toBe(0);
		const migrated = JSON.parse(result.stdout.toString());
		if (scenario === "hard-link race") {
			expect(migrated.effect).toBe("existing");
			expect(fs.readFileSync(file, "utf8")).toBe('{"version":2,"spheres":[],"owner":"hand"}');
		} else {
			expect(migrated).toMatchObject({ effect: "refused", file: { reason: "migration_refused", problems: [{ code: "no_exclusive_create", at: "" }] } });
			if (scenario === "unsupported hard link") expect(fs.existsSync(file)).toBe(false);
			else expect(fs.readlinkSync(file)).toBe("other-file");
		}
		expect(fs.readFileSync(source, "utf8")).toBe(legacy);
		expect(fs.readdirSync(path.dirname(file)).filter(name => name !== path.basename(file))).toEqual([path.basename(source)]);
	}));

test("import dry-run keeps v1 number text and does not create a v2 file", () => scratch(async (dir, file, source, env) => {
	const input = path.join(dir, "import.yml");
	const original = legacy.replace('"owner":"tools"', '"owner":"tools","count":9007199254740993,"scale":1.0');
	fs.writeFileSync(source, original);
	fs.writeFileSync(input, "domains:\n  imported:\n    root: ~/imported\n");
	const preview = Bun.spawnSync([cli, "import", "--from", input, "--dry-run"], { env });
	expect(preview.exitCode).toBe(0);
	expect(preview.stdout.toString()).toContain('"count": 9007199254740993');
	expect(preview.stdout.toString()).toContain('"scale": 1.0');
	expect(JSON.parse(preview.stdout.toString()).spheres.map((entry: { name: string }) => entry.name)).toEqual(["source", "imported"]);
	expect(fs.existsSync(file)).toBe(false);
	expect(fs.readFileSync(source, "utf8")).toBe(original);
}));

test("import uses the active omp profile unless --from gives a file", () => scratch(async (dir, _file, _source, env) => {
	const config = path.join(dir, ".omp");
	const fallback = path.join(dir, "override");
	const named = path.join(config, "profiles", "work", "agent");
	for (const [folder, name] of [[fallback, "override"], [named, "profile"], [path.join(config, "agent"), "default"],
		[path.join(dir, "~/agent"), "literal"]]) {
		fs.mkdirSync(folder, { recursive: true });
		fs.writeFileSync(path.join(folder, "domains.yml"), `domains:\n  ${name}:\n    root: ~/${name}\n`);
	}
	const importFrom = (profile: string | undefined, legacyProfile: string | undefined, override = fallback, ...args: string[]) =>
		Bun.spawnSync([cli, "import", "--dry-run", ...args], { cwd: dir, env: { ...env, HOME: dir, PI_CONFIG_DIR: "./.omp",
			OMP_PROFILE: profile, PI_PROFILE: legacyProfile, PI_CODING_AGENT_DIR: override } });
	for (const [name, result] of [
		["profile", importFrom("\u00a0work\t", "other")],
		["profile", importFrom(undefined, "work")],
		["override", importFrom("", "work")],
		["default", importFrom("default", "work", named)],
		["literal", importFrom(undefined, undefined, "~/agent")],
		["override", importFrom("work", undefined, fallback, "--from", path.join(fallback, "domains.yml"))],
	] as const) {
		expect(result.exitCode).toBe(0);
		expect(JSON.parse(result.stdout.toString()).spheres.map((entry: { name: string }) => entry.name)).toEqual(["source", name]);
	}
	const invalid = importFrom("con.work", "work");
	expect(invalid.exitCode).not.toBe(0);
	expect(invalid.stderr.toString()).toContain('Invalid OMP profile "con.work"');
}));

test("import merges a null-root sphere by its first folder and keeps its numeric text", () => scratch(async (dir, file, _source, env) => {
	const input = path.join(dir, "import.yml");
	fs.writeFileSync(input, "domains:\n  imported:\n    root: ~/source\n    also:\n      - ~/other\n");
	fs.writeFileSync(file, '{"version":2,"owner":"tools","count":9007199254740993,"spheres":[{"name":"source","projects_folder":null,"auto_adds":[{"kind":"remote","value":"host/source"},{"kind":"folder","value":"~/source"}],"extra":{"scale":1.0}}]}');
	const before = fs.readFileSync(file, "utf8");
	const preview = Bun.spawnSync([cli, "import", "--from", input, "--dry-run"], { env });
	expect(preview.exitCode).toBe(0);
	expect(preview.stdout.toString()).toContain('"count": 9007199254740993');
	expect(preview.stdout.toString()).toContain('"scale": 1.0');
	expect(fs.readFileSync(file, "utf8")).toBe(before);
	const result = Bun.spawnSync([cli, "import", "--from", input], { env });
	expect(result.exitCode).toBe(0);
	const after = fs.readFileSync(file, "utf8");
	expect(after).toContain('"count": 9007199254740993');
	expect(after).toContain('"scale": 1.0');
	expect(JSON.parse(after).spheres).toEqual([{
		name: "source", projects_folder: null, extra: { scale: 1 },
		auto_adds: [{ kind: "remote", value: "host/source" }, { kind: "folder", value: "~/source" }, { kind: "folder", value: "~/other" }],
	}]);
}));

test("CLI readers write parser problems only to stderr", () => scratch(async (dir, file, _source, env) => {
	fs.writeFileSync(file, JSON.stringify({ version: 2, spheres: [{ name: "source", projects_folder: dir, allow: "allow", deny: "deny" }] }));
	for (const args of [["which", dir, "--json"], ["explain", dir], ["list", "--json"], ["focus", "get", "--json"]]) {
		const result = Bun.spawnSync([cli, ...args], { env });
		expect(result.exitCode).toBe(0);
		if (args.includes("--json")) expect(JSON.parse(result.stdout.toString())).toBeObject();
		else expect(result.stdout.toString()).toContain("in_sphere");
		expect(result.stderr.toString()).toContain("unknown_list at /spheres/0/allow");
		expect(result.stderr.toString()).toContain("unknown_list at /spheres/0/deny");
	}
}));

test.each(["spheres", "omp"])("the %s installer links into the active omp profile", kind => scratch(async (dir) => {
	const installer = path.resolve(import.meta.dir, "../..", kind, "install.sh");
	const custom = path.join(dir, "override");
	const env = { ...process.env, HOME: dir, OMP_PROFILE: "\u00a0work\t", PI_PROFILE: "other", PI_CONFIG_DIR: "",
		PI_CODING_AGENT_DIR: custom, OMP_EXTENSIONS_DIR: "", SIMUL_BIN_DIR: path.join(dir, "bin") };
	const file = kind === "spheres" ? "simul-spheres.ts" : "simul-feed.ts";
	const selected = path.join(dir, ".omp/profiles/work/agent/extensions", file);
	const result = Bun.spawnSync(["/bin/sh", installer], { env });
	expect(result.exitCode).toBe(0);
	expect(fs.realpathSync(selected)).toBe(path.resolve(path.dirname(installer), ...(kind === "spheres" ? ["extension", file] : [file])));
	expect(fs.existsSync(custom)).toBe(false);
	expect(Bun.spawnSync(["/bin/sh", installer, "--remove"], { env }).exitCode).toBe(0);
	expect(fs.lstatSync(selected, { throwIfNoEntry: false })).toBeUndefined();
	const invalid = Bun.spawnSync(["/bin/sh", installer], { env: { ...env, OMP_PROFILE: "bad/name" } });
	expect(invalid.exitCode).not.toBe(0);
	expect(invalid.stderr.toString()).toContain('Invalid OMP profile "bad/name"');
}));

test("the installer replaces v1 links but refuses a v1 regular file", () => scratch(async (dir) => {
	const installer = path.resolve(import.meta.dir, "../install.sh");
	const extensions = path.join(dir, "extensions"), bin = path.join(dir, "bin");
	fs.mkdirSync(extensions); fs.mkdirSync(bin);
	// The names installed by the v1 release.
	const oldExt = path.join(extensions, "agent-areas.ts"), oldBin = path.join(bin, "agent-areas");
	fs.writeFileSync(oldExt, "keep");
	const knownBin = "../.local/share/agent-areas/current/agent-areas/bin/agent-areas";
	const knownExt = "../.local/share/tern-plugins/simul/versions/0.319.1/agent-areas/extension/agent-areas.ts";
	fs.symlinkSync(knownBin, oldBin);
	const install = (extra: Record<string, string> = {}) => Bun.spawnSync(["sh", installer],
		{ env: { ...process.env, HOME: dir, OMP_EXTENSIONS_DIR: extensions, SIMUL_BIN_DIR: bin, ...extra } });
	expect(install().exitCode).toBe(1);
	expect(fs.readFileSync(oldExt, "utf8")).toBe("keep");
	expect(fs.readlinkSync(oldBin)).toBe(knownBin);
	expect(fs.existsSync(path.join(bin, "simul"))).toBe(false);
	fs.unlinkSync(oldExt);
	fs.symlinkSync("unrelated-extension", oldExt);
	expect(install().exitCode).toBe(1);
	expect(fs.readlinkSync(oldExt)).toBe("unrelated-extension");
	expect(fs.readlinkSync(oldBin)).toBe(knownBin);
	expect(fs.readdirSync(extensions)).toEqual([path.basename(oldExt)]);
	expect(fs.readdirSync(bin)).toEqual([path.basename(oldBin)]);
	fs.unlinkSync(oldExt);
	fs.symlinkSync("../release/agent-areas/extension/agent-areas.ts", oldExt);
	expect(install().exitCode).toBe(1);
	expect(fs.readlinkSync(oldExt)).toBe("../release/agent-areas/extension/agent-areas.ts");
	fs.unlinkSync(oldExt);
	fs.symlinkSync(knownExt, oldExt);

	const currentExt = path.join(extensions, "simul-spheres.ts"), currentBin = path.join(bin, "simul");
	fs.symlinkSync("previous-extension", currentExt);
	fs.symlinkSync("previous-cli", currentBin);
	const fault = path.join(dir, "deny-rename.cjs");
	fs.writeFileSync(fault, `
		const fs = require("node:fs"), path = require("node:path");
		const rename = fs.renameSync;
		fs.renameSync = (from, to) => {
			if (path.basename(from) === "new" && to === ${JSON.stringify(currentBin)})
				throw Object.assign(new Error("simulated rename permission failure"), { code: "EACCES" });
			rename(from, to);
		};
	`);
	const refused = install({ BUN_OPTIONS: `--preload ${fault}` });
	expect(refused.exitCode).toBe(1);
	expect(refused.stderr.toString()).toContain("simulated rename permission failure");
	expect(fs.readlinkSync(oldExt)).toBe(knownExt);
	expect(fs.readlinkSync(oldBin)).toBe(knownBin);
	expect(fs.readlinkSync(currentExt)).toBe("previous-extension");
	expect(fs.readlinkSync(currentBin)).toBe("previous-cli");
	expect(fs.readdirSync(extensions).sort()).toEqual([path.basename(oldExt), path.basename(currentExt)].sort());
	expect(fs.readdirSync(bin).sort()).toEqual([path.basename(oldBin), path.basename(currentBin)].sort());
	const signalHook = path.join(dir, "send-signal.cjs");
	fs.writeFileSync(signalHook, `
		const fs = require("node:fs"), path = require("node:path");
		const rename = fs.renameSync;
		fs.renameSync = (from, to) => {
			rename(from, to);
			if (path.basename(from) === "new" && to === ${JSON.stringify(currentExt)})
				process.kill(process.ppid, process.env.INSTALL_SIGNAL);
		};
	`);
	for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) {
		const stopped = install({ BUN_OPTIONS: `--preload ${signalHook}`, INSTALL_SIGNAL: signal });
		if (stopped.exitCode === 0) {
			expect(fs.readdirSync(extensions)).toEqual([path.basename(currentExt)]);
			expect(fs.readdirSync(bin)).toEqual([path.basename(currentBin)]);
			expect(fs.readlinkSync(currentExt)).toBe(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"));
			expect(path.resolve(bin, fs.readlinkSync(currentBin))).toBe(cli);
			fs.unlinkSync(currentExt);
			fs.unlinkSync(currentBin);
			fs.symlinkSync(knownExt, oldExt);
			fs.symlinkSync(knownBin, oldBin);
			fs.symlinkSync("previous-extension", currentExt);
			fs.symlinkSync("previous-cli", currentBin);
		} else {
			expect(fs.readdirSync(extensions).sort()).toEqual([path.basename(oldExt), path.basename(currentExt)].sort());
			expect(fs.readdirSync(bin).sort()).toEqual([path.basename(oldBin), path.basename(currentBin)].sort());
			expect(fs.readlinkSync(oldExt)).toBe(knownExt);
			expect(fs.readlinkSync(oldBin)).toBe(knownBin);
			expect(fs.readlinkSync(currentExt)).toBe("previous-extension");
			expect(fs.readlinkSync(currentBin)).toBe("previous-cli");
		}
	}
	const result = install();
	expect(result.exitCode).toBe(0);
	expect(result.stdout.toString()).toContain(`removed ${oldExt}`);
	expect(result.stdout.toString()).toContain(`removed ${oldBin}`);
	expect(fs.readdirSync(extensions)).toEqual(["simul-spheres.ts"]);
	expect(fs.readdirSync(bin)).toEqual(["simul"]);
}));

test("the release gate calls the v1 reader when there is no previous simul binary", () => scratch(async (dir) => {
	const release = path.join(dir, "release"), previous = path.join(dir, "previous"), tools = path.join(dir, "tools");
	const state = path.join(dir, "state");
	const write = (file: string, text: string, mode?: number) => {
		fs.mkdirSync(path.dirname(file), { recursive: true });
		fs.writeFileSync(file, text, { mode });
	};
	fs.mkdirSync(path.join(release, "spheres"), { recursive: true });
	write(path.join(release, "tests/fixtures/spheres/wrap.sh"), "");
	write(path.join(release, "tests/fixtures/spheres/fixtures.luau"), "");
	write(path.join(release, "bin/simul"), '#!/bin/sh\n[ "$1" = doctor ] || printf \'%s\\n\' \'{"spheres_file":{"present":true}}\'\n', 0o755);
	write(path.join(tools, "luau"), "#!/bin/sh\nexit 0\n", 0o755);
	write(path.join(tools, "omp"), '#!/bin/sh\nprintf "stub\\n"\n', 0o755);
	// The v1 path and result key are part of the rollback interface.
	write(path.join(previous, "agent-areas/bin/agent-areas"), '#!/bin/sh\n[ "$*" = "list --json" ] && printf \'%s\\n\' "$V1_RESULT"\n', 0o755);
	const hash = Bun.spawnSync(["bash", "-c", "find spheres tests/fixtures/spheres bin/simul -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256"], { cwd: release });
	expect(hash.exitCode).toBe(0);
	fs.writeFileSync(state, `${hash.stdout.toString().split(" ")[0]} stub missing\n`);
	// The caller's own omp settings would put its config digest into the key.
	const env: Record<string, string | undefined> = { ...process.env, HOME: dir, PATH: `${tools}:${process.env.PATH}`, TERN_RELEASE_DIR: release,
		TERN_RELEASE_PREVIOUS: previous, SIMUL_RELEASE_GATE_STATE: state };
	for (const key of ["PI_CODING_AGENT_DIR", "PI_CONFIG_DIR", "OMP_PROFILE", "PI_PROFILE"]) delete env[key];
	const run = (result: object) => Bun.spawnSync(["bash", path.resolve(import.meta.dir, "../../tools/release-gate")], {
		env: { ...env, V1_RESULT: JSON.stringify(result) },
	});
	for (const file of [{ present: true }, { present: false, reason: "no file" }]) {
		const passed = run({ areas_file: file });
		expect(passed.exitCode).toBe(0);
		expect(passed.stdout.toString()).toContain("ok: spheres file check (previous release)");
	}
	const refused = run({ areas_file: { present: false, reason: "wrong version" } });
	expect(refused.exitCode).toBe(1);
	expect(refused.stderr.toString()).toContain("release gate: simul list failed");
}));
