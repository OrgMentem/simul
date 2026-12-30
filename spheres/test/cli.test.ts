import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { canonicalPath } from "../src/index.ts";
import { startOnce } from "./start-once.ts";

const cli = path.resolve(import.meta.dir, "../../bin/simul");

async function scratch(run: (dir: string, file: string, env: Record<string, string>) => Promise<void>) {
	const dir = canonicalPath(fs.mkdtempSync(path.join(os.tmpdir(), "simul-cli-")));
	const env = { ...process.env, XDG_CONFIG_HOME: path.join(dir, "config"), XDG_STATE_HOME: path.join(dir, "state") } as Record<string, string>;
	const file = path.join(env.XDG_CONFIG_HOME, "simul", "spheres.json");
	fs.mkdirSync(path.dirname(file), { recursive: true });
	try { await run(dir, file, env); }
	finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

test("help works without a readable policy origin and readers report a CLI error", () => scratch(async (_dir, _file, env) => {
	const journal = path.join(env.XDG_STATE_HOME, "simul", "kit-journal");
	fs.mkdirSync(journal, { recursive: true });
	fs.writeFileSync(path.join(journal, ".policy-origin"), "{");
	const help = Bun.spawnSync([cli, "help"], { env });
	expect(help.exitCode).toBe(0);
	expect(help.stdout.toString()).toContain("simul list");
	const list = Bun.spawnSync([cli, "list", "--json"], { env });
	expect(list.exitCode).toBe(2);
	expect(list.stdout.toString()).toBe("");
	expect(list.stderr.toString()).toStartWith("simul: ");
}));

test("focus preserves option values starting with two hyphens", () => scratch(async (_dir, _file, env) => {
	const mode = Bun.spawnSync([cli, "focus", "mode", "Work", "--known", "--Night", "--look", "--Night=moon.fill", "--by", "--json"], { env });
	expect(mode.exitCode).toBe(0);
	const get = Bun.spawnSync([cli, "focus", "get", "--json"], { env });
	expect(get.exitCode).toBe(0);
	expect(JSON.parse(get.stdout.toString())).toMatchObject({
		mode: "Work", modes: ["--Night"], looks: { "--Night": { symbol: "moon.fill" } }, by: "--json",
	});
}));

test("a missing option value cannot consume the next flag or replace the focus file", () => scratch(async (dir, _file, env) => {
	fs.writeFileSync(path.join(dir, "omp"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
	env.PATH = `${dir}:${env.PATH}`;
	const focus = path.join(env.XDG_STATE_HOME, "simul", "focus.json");
	fs.mkdirSync(path.dirname(focus), { recursive: true });
	const prior = '{"version":2,"spheres":["work"],"modes":["Work"]}';
	fs.writeFileSync(focus, prior);
	for (const args of [
		["focus", "mode", "Home", "--known", "--clear"],
		["focus", "mode", "Home", "--known", "--look", "Home=house"],
		["focus", "clear", "--by", "--by"],
		["focus", "mode", "Home", "--known", ""],
		["why", "--omp", "--json", "other"],
		["doctor", "--tmp", "--keep"],
		["import", "--from", "--dry-run", "other"],
	]) {
		const result = Bun.spawnSync([cli, ...args], { env, cwd: dir });
		expect(result.exitCode).toBe(2);
		expect(result.stderr.toString()).toContain("needs a value");
	}
	expect(fs.readFileSync(focus, "utf8")).toBe(prior);
	expect(fs.existsSync(path.join(dir, "--keep"))).toBe(false);
}));

test("a missing spheres file ignores the old Areas sources", () => scratch(async (dir, file, env) => {
	const old = '{"version":1,"areas":[{"name":"old"}]}';
	const sources = ["simul", "agent-areas"].map(folder => path.join(env.XDG_CONFIG_HOME, folder, "areas.json"));
	for (const source of sources) {
		fs.mkdirSync(path.dirname(source), { recursive: true });
		fs.writeFileSync(source, old);
	}
	const list = Bun.spawnSync([cli, "list", "--json"], { env });
	expect(list.exitCode).toBe(0);
	expect(JSON.parse(list.stdout.toString())).toMatchObject({ spheres_file: { present: false, reason: "no file" }, spheres: [] });
	expect(fs.existsSync(file)).toBe(false);
	const input = path.join(dir, "import.yml");
	fs.writeFileSync(input, "domains:\n  fresh:\n    root: ~/fresh\n");
	const imported = Bun.spawnSync([cli, "import", "--from", input], { env });
	expect(imported.exitCode).toBe(0);
	expect(JSON.parse(fs.readFileSync(file, "utf8")).spheres.map((entry: { name: string }) => entry.name)).toEqual(["fresh"]);
	for (const source of sources) expect(fs.readFileSync(source, "utf8")).toBe(old);
}));

test("import uses the active omp profile unless --from gives a file", () => scratch(async (dir, _file, env) => {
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
		expect(JSON.parse(result.stdout.toString()).spheres.map((entry: { name: string }) => entry.name)).toEqual([name]);
	}
	const invalid = importFrom("con.work", "work");
	expect(invalid.exitCode).not.toBe(0);
	expect(invalid.stderr.toString()).toContain('Invalid OMP profile "con.work"');
}));

test("import merges a null-root sphere by its first folder and keeps its numeric text", () => scratch(async (dir, file, env) => {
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

test.each(["doctor", "why"])("%s refuses unbounded timeouts before starting omp", command => scratch(async (dir, _file, env) => {
	const omp = path.join(dir, "omp");
	const ran = path.join(dir, "ran");
	fs.writeFileSync(omp, '#!/bin/sh\ntouch "$RAN"\nexit 1\n', { mode: 0o755 });
	for (const value of ["Infinity", "1e308", "0", "NaN"]) {
		const r = Bun.spawnSync([cli, command, "--timeout", value], { cwd: dir, env: { ...env, PATH: `${dir}:${env.PATH}`, RAN: ran } });
		expect(r.exitCode).toBe(2);
		expect(r.stderr.toString()).toContain("--timeout");
	}
	expect(fs.existsSync(ran)).toBe(false);
}));

test("doctor stops a stalled version check before it starts a launch", () => scratch(async (dir, _file, env) => {
	const omp = path.join(dir, "omp");
	fs.writeFileSync(omp, `#!/bin/sh
[ "$1" = --version ] || exit 1
[ -n "$STALL_VERSION" ] || exit 0
trap '' TERM
exec /bin/sleep 60
`, { mode: 0o755 });
	startOnce(omp);
	const r = Bun.spawnSync([cli, "doctor", "--timeout", "0.5", "--tmp", dir], {
		env: { ...env, PATH: `${dir}:${env.PATH}`, STALL_VERSION: "1" }, timeout: 15_000, killSignal: "SIGKILL",
	});
	expect(r.exitCode).toBe(1);
	expect(r.stdout.toString()).toContain("omp --version timed out");
	expect(r.stdout.toString()).not.toContain("launch 1");
}), 30_000);

test("doctor says that omp does not run, with its error", () => scratch(async (dir, _file, env) => {
	const omp = path.join(dir, "bin", "omp");
	fs.mkdirSync(path.dirname(omp), { recursive: true });
	fs.writeFileSync(omp, "#!/bin/sh\n[ \"$FAIL_VERSION\" = 1 ] || exit 0\necho 'error: cannot load native addon' >&2\nexit 1\n", { mode: 0o755 });
	startOnce(omp);
	const result = Bun.spawnSync([cli, "doctor", "--timeout", "1", "--tmp", dir], { env: { ...env, PATH: `${path.dirname(omp)}:${env.PATH}`, FAIL_VERSION: "1" } });
	expect(result.exitCode).toBe(1);
	expect(result.stdout.toString()).toContain("error: cannot load native addon\nFAIL: omp does not run");
	expect(result.stdout.toString()).not.toContain("launch 1");
}));

test("CLI readers write parser problems only to stderr", () => scratch(async (dir, file, env) => {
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

test.each(["spheres", "omp"])("the %s installer links into the active omp profile", kind => scratch(async (dir, _file, base) => {
	const installer = path.resolve(import.meta.dir, "../..", kind, "install.sh");
	const custom = path.join(dir, "override");
	const env = { ...base, HOME: dir, OMP_PROFILE: "\u00a0work\t", PI_PROFILE: "other", PI_CONFIG_DIR: "",
		PI_CODING_AGENT_DIR: custom, OMP_EXTENSIONS_DIR: "", SIMUL_BIN_DIR: path.join(dir, "bin") };
	const file = kind === "spheres" ? "simul-spheres.ts" : "simul-feed.ts";
	const selected = path.join(dir, ".omp/profiles/work/agent/extensions", file);
	for (const arg of ["--help", "--remov"]) expect(Bun.spawnSync(["/bin/sh", installer, arg], { env }).exitCode).toBe(2);
	expect(fs.lstatSync(selected, { throwIfNoEntry: false })).toBeUndefined();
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

test("the installer resolves relative v1 links from the physical extensions folder", () => scratch(async (dir, _file, base) => {
	const installer = path.resolve(import.meta.dir, "../install.sh");
	const physical = path.join(dir, "profile", "extensions"), extensions = path.join(dir, "extensions");
	fs.mkdirSync(physical, { recursive: true });
	fs.symlinkSync(physical, extensions);
	const env = { ...base, HOME: dir, OMP_EXTENSIONS_DIR: extensions, SIMUL_BIN_DIR: path.join(dir, "bin") };
	const old = path.join(extensions, "agent-areas.ts");
	const suffix = ".local/share/tern-plugins/simul/current/agent-areas/extension/agent-areas.ts";
	// This looks like a v1 install only when read from the alias.
	fs.symlinkSync(`../${suffix}`, old);
	const refused = Bun.spawnSync(["sh", installer], { env });
	expect(refused.exitCode).toBe(1);
	expect(refused.stderr.toString()).toContain("does not point to a v1 install");
	expect(fs.readlinkSync(old)).toBe(`../${suffix}`);
	expect(fs.existsSync(env.SIMUL_BIN_DIR)).toBe(false);

	fs.unlinkSync(old);
	fs.symlinkSync(`../../${suffix}`, old);
	expect(Bun.spawnSync(["sh", installer], { env }).exitCode).toBe(0);
	expect(fs.lstatSync(old, { throwIfNoEntry: false })).toBeUndefined();
	expect(fs.realpathSync(path.join(physical, "simul-spheres.ts"))).toBe(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"));
	expect(fs.realpathSync(path.join(env.SIMUL_BIN_DIR, "simul"))).toBe(cli);
}));

test("the installer migrates a dangling v1 link through a home alias only for that home", () => scratch(async (dir, _file, base) => {
	const installer = path.resolve(import.meta.dir, "../install.sh");
	const home = path.join(dir, "home"), extensions = path.join(dir, "extensions");
	fs.mkdirSync(extensions);
	fs.symlinkSync("config", home);
	const env = { ...base, HOME: home, OMP_EXTENSIONS_DIR: extensions, SIMUL_BIN_DIR: path.join(dir, "bin") };
	const old = path.join(extensions, "agent-areas.ts");
	const suffix = ".local/share/tern-plugins/simul/current/agent-areas/extension/agent-areas.ts";
	fs.symlinkSync(`../other/${suffix}`, old);
	expect(Bun.spawnSync(["sh", installer], { env }).exitCode).toBe(1);
	expect(fs.readlinkSync(old)).toBe(`../other/${suffix}`);

	fs.unlinkSync(old);
	fs.symlinkSync(`../home/${suffix}`, old);
	expect(Bun.spawnSync(["sh", installer], { env }).exitCode).toBe(0);
	expect(fs.lstatSync(old, { throwIfNoEntry: false })).toBeUndefined();
	expect(fs.realpathSync(path.join(extensions, "simul-spheres.ts"))).toBe(path.resolve(import.meta.dir, "../extension/simul-spheres.ts"));
}));

test("the installer replaces v1 links but refuses a v1 regular file", () => scratch(async (dir, _file, base) => {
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
		{ env: { ...base, HOME: dir, OMP_EXTENSIONS_DIR: extensions, SIMUL_BIN_DIR: bin, ...extra } });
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

test("the release gate checks the previous Simul reader", () => scratch(async (dir) => {
	const release = path.join(dir, "release"), previous = path.join(dir, "previous"), tools = path.join(dir, "tools");
	const state = path.join(dir, "state");
	const write = (file: string, text: string, mode?: number) => {
		fs.mkdirSync(path.dirname(file), { recursive: true });
		fs.writeFileSync(file, text, { mode });
	};
	const manifest = 'version = "1.0.0"\n';
	write(path.join(release, "plugin.toml"), manifest);
	write(path.join(release, "spheres/plugin.toml"), manifest);
	fs.mkdirSync(path.join(release, "spheres/tools"), { recursive: true });
	fs.copyFileSync(
		path.resolve(import.meta.dir, "../tools/release-version.py"),
		path.join(release, "spheres/tools/release-version.py"),
	);
	write(path.join(release, ".tern-release.json"), '{"tree":"0123abc"}\n');
	write(path.join(release, "tools/spheres-copy"), 'import sys\nassert sys.argv[1:3] == ["--check", "--staged-css-strip"]\n');
	write(path.join(release, "tests/fixtures/spheres/wrap.sh"), "");
	write(path.join(release, "tests/fixtures/spheres/fixtures.luau"), "");
	write(path.join(release, "bin/simul"), '#!/bin/sh\n[ "$1" = doctor ] || printf \'%s\\n\' \'{"spheres_file":{"present":true}}\'\n', 0o755);
	write(path.join(tools, "luau"), "#!/bin/sh\nexit 0\n", 0o755);
	write(path.join(tools, "omp"), '#!/bin/sh\nprintf "stub\\n"\n', 0o755);
	write(path.join(previous, "bin/simul"), '#!/bin/sh\n[ "$*" = "list --json" ] && printf \'%s\\n\' "$PREVIOUS_RESULT"\n', 0o755);
	fs.writeFileSync(state, "0123abc\nstub\nmissing\n");
	// The caller's own omp settings would put its config digest into the key.
	const env: Record<string, string | undefined> = { ...process.env, HOME: dir, PATH: `${tools}:${process.env.PATH}`, TERN_RELEASE_DIR: release,
		TERN_RELEASE_ID: "simul", TERN_RELEASE_PREVIOUS: previous, SIMUL_RELEASE_GATE_STATE: state };
	for (const key of ["PI_CODING_AGENT_DIR", "PI_CONFIG_DIR", "OMP_PROFILE", "PI_PROFILE"]) delete env[key];
	const run = (result: object) => Bun.spawnSync(["bash", path.resolve(import.meta.dir, "../../tools/release-gate")], {
		env: { ...env, PREVIOUS_RESULT: JSON.stringify(result) },
	});
	for (const file of [{ present: true }, { present: false, reason: "no file" }]) {
		const passed = run({ spheres_file: file });
		expect(passed.exitCode, passed.stderr.toString()).toBe(0);
		expect(passed.stdout.toString()).toContain("ok: spheres file check (previous release)");
	}
	const refused = run({ spheres_file: { present: false, reason: "wrong version" } });
	expect(refused.exitCode).toBe(1);
	expect(refused.stderr.toString()).toContain("release gate: simul list failed");
}));
