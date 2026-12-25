import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { startOnce } from "./start-once.ts";

const cwd = path.resolve(import.meta.dir, "..");

function fixture(run: (root: string, env: NodeJS.ProcessEnv) => void) {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-scratch-env-"));
	try {
		run(root, {
			...process.env,
			HOME: root,
			PATH: `${root}:${process.env.PATH}`,
			OMP_PROFILE: "caller-profile",
			PI_PROFILE: "fallback-profile",
			PI_CODING_AGENT_DIR: path.join(root, "caller-agent"),
			PI_CONFIG_DIR: undefined,
			SIMUL_SPHERES_PROBE_ROOT: root,
			SIMUL_SPHERES_PID_LOG: undefined,
		});
	} finally {
		fs.rmSync(root, { recursive: true, force: true });
	}
}

function output(cmd: string[], env: NodeJS.ProcessEnv): string {
	const r = Bun.spawnSync(cmd, { cwd, env, stderr: "pipe" });
	expect(r.stderr.toString()).toBe("");
	expect(r.exitCode).toBe(0);
	return r.stdout.toString().trim();
}

const capture = 'printf "%s|%s|%s\\n" "${OMP_PROFILE-unset}" "${PI_PROFILE-unset}" "$PI_CODING_AGENT_DIR"';

// Each omp process of the doctor: its first argument, its profile, its agent folder and its daemon folder.
const doctorCapture = 'printf "%s|%s|%s|%s|%s\\n" "$1" "${OMP_PROFILE-unset}" "${PI_PROFILE-unset}" "$PI_CODING_AGENT_DIR" "${OMP_DAEMON_DIR-unset}"';

test("doctor runs every scratch omp process without the caller's named profile, and stops each launch's own daemon", () => {
	fixture((root, env) => {
		const seen = path.join(root, "seen");
		const program = (name: string, body: string) => {
			const file = path.join(root, name);
			fs.writeFileSync(file, `#!/bin/sh\n[ "$1" = --version ] && exit 0\n${body}\n`, { mode: 0o755 });
			startOnce(file);
			return file;
		};
		// Doctor takes only util-linux `script` on Linux, and BSD's elsewhere.
		const version = process.platform === "linux" ? 'echo "script from util-linux 2.39.3"; ' : "";
		const script = path.join(root, "script");
		fs.writeFileSync(script, `#!/bin/sh\n[ "$1" = --version ] && { ${version}exit 0; }\n[ "$2" = -c ] && exec "$SHELL" -c "$3"\nshift 2\nexec "$@"\n`, { mode: 0o755 });
		startOnce(script);
		program("sleep", "exit 0");
		const omp = program("omp", `${doctorCapture} >> "$CAPTURE"\nprintf '%s\\n' '{"agent":{"kind":"main"}}' > "$SIMUL_SPHERES_OBSERVE"\ntouch "$(dirname "$SIMUL_SPHERES_OBSERVE")/markers.txt" "$(dirname "$SIMUL_SPHERES_OBSERVE")/module-marker.txt"`);
		const scratch = output([process.execPath, "-e", `
			import { doctor } from "./src/doctor.ts";
			const r = await doctor({ extension: "extension/simul-spheres.ts", observer: "probes/observer.ts",
				omp: ${JSON.stringify(omp)}, timeout: 30, keep: false, tmp: ${JSON.stringify(root)}, log() {} });
			console.log(r.root);
		`], { ...env, CAPTURE: seen });
		// Two terminal launches and the RPC launch, each followed by `omp ps` in the same daemon folder: the
		// daemon it stops is that launch's, never the caller's.
		const line = (arg: string, daemon: string) => `${arg}|unset|unset|${path.join(scratch, "agent")}|${path.join(scratch, "daemon", daemon)}`;
		expect(fs.readFileSync(seen, "utf8").trim().split("\n")).toEqual([
			line("--no-session", "1"), line("ps", "1"),
			line("--no-session", "2"), line("ps", "2"),
			line("--mode", "rpc"), line("ps", "rpc"),
		]);
	});
}, 120_000);

test("doctor gives util-linux `script` one command string, with the omp path in the environment", () => {
	fixture((root, env) => {
		const seen = path.join(root, "seen");
		const program = (file: string, body: string) => {
			fs.mkdirSync(path.dirname(file), { recursive: true });
			fs.writeFileSync(file, `#!/bin/sh\n${body}\n`, { mode: 0o755 });
			startOnce(file);
			return file;
		};
		program(path.join(root, "script"), '[ "$1" = --version ] && { echo "script from util-linux 2.39.3"; exit 0; }\nprintf \'%s|%s|%s|%s\\n\' "$1" "$2" "$3" "$4" >> "$SEEN"\nexec "$SHELL" -c "$3"');
		// The caller's shell, with a startup file that replaces a scratch variable.
		const shell = program(path.join(root, "shell"), '[ "$1" = --version ] && exit 0\nexport XDG_CONFIG_HOME=/caller\nexec /bin/sh "$@"');
		program(path.join(root, "sleep"), "exit 0");
		// A path that breaks a command string with the path pasted into it.
		// The observation and the markers end the doctor's wait for a launch.
		const omp = program(path.join(root, `o'mp $HOME`, "omp"), '[ "$1" = --version ] && exit 0\necho "omp $1 ${XDG_CONFIG_HOME##*/}" >> "$SEEN"\n'
			+ `printf '%s\\n' '{"agent":{"kind":"main"}}' > "$SIMUL_SPHERES_OBSERVE"\ntouch "\${SIMUL_SPHERES_OBSERVE%/*}/markers.txt" "\${SIMUL_SPHERES_OBSERVE%/*}/module-marker.txt"`);
		output([process.execPath, "-e", `
			import { doctor } from "./src/doctor.ts";
			await doctor({ extension: "extension/simul-spheres.ts", observer: "probes/observer.ts",
				omp: ${JSON.stringify(omp)}, timeout: 30, keep: false, tmp: ${JSON.stringify(root)}, log() {} });
		`], { ...env, SEEN: seen, SHELL: shell });
		const lines = fs.readFileSync(seen, "utf8").split("\n");
		expect(lines.slice(0, 2)).toEqual([`-q|-c|exec "$SIMUL_SPHERES_DOCTOR_OMP" --no-session|/dev/null`, "omp --no-session config"]);
	});
}, 120_000);

test("doctor without `script` says that it cannot make a terminal, and gives no verdict", () => {
	fixture((root, env) => {
		const printed = output([process.execPath, "-e", `
			import { doctor } from "./src/doctor.ts";
			await doctor({ extension: "extension/simul-spheres.ts", observer: "probes/observer.ts",
				omp: "/nowhere/omp", timeout: 1, keep: false, tmp: ${JSON.stringify(root)}, log: line => console.log(line) })
				.then(r => console.log("verdict", r.ok), e => console.log(e.message));
		`], { ...env, PATH: root });
		expect(printed).toBe("doctor cannot make a terminal: `script` is not on PATH");
		expect(fs.readdirSync(root)).toEqual([]);
	});
}, 120_000);

test("doctor on Linux refuses a `script` that is not util-linux's, and gives no verdict", () => {
	fixture((root, env) => {
		const script = path.join(root, "script");
		fs.writeFileSync(script, '#!/bin/sh\n[ "$1" = --version ] && exit 0\nexit 1\n', { mode: 0o755 });
		startOnce(script);
		const printed = output([process.execPath, "-e", `
			Object.defineProperty(process, "platform", { value: "linux" });
			import { doctor } from "./src/doctor.ts";
			await doctor({ extension: "extension/simul-spheres.ts", observer: "probes/observer.ts",
				omp: "/nowhere/omp", timeout: 1, keep: false, tmp: ${JSON.stringify(root)}, log: line => console.log(line) })
				.then(r => console.log("verdict", r.ok), e => console.log(e.message));
		`], { ...env, PATH: root });
		expect(printed).toBe(`doctor cannot make a terminal: ${script} is not util-linux \`script\``);
		expect(fs.readdirSync(root)).toEqual(["script"]);
	});
}, 120_000);

test.each(["config.yml", "config.yaml"])("the probe copies private credentials from the named profile's %s", configName => {
	fixture((root, env) => {
		const named = path.join(root, ".omp/profiles/caller-profile/agent");
		fs.mkdirSync(named, { recursive: true });
		fs.writeFileSync(path.join(named, "config.yaml"), "auth:\n  fixture: yaml-token\n");
		if (configName === "config.yml") fs.writeFileSync(path.join(named, "config.yml"), "auth:\n  fixture: yml-token\n");
		const script = path.join(root, "probe.ts");
		fs.writeFileSync(script, `
			import { makeLab, ompEnv } from ${JSON.stringify(path.join(cwd, "probes/lab.ts"))};
			const lab = makeLab("fixture");
			const env = ompEnv(lab);
			console.log(JSON.stringify([env.OMP_PROFILE, env.PI_PROFILE, env.PI_CODING_AGENT_DIR]));
		`);
		const seen = JSON.parse(output(["/bin/sh", "-c", 'umask 022; exec "$@"', "sh", process.execPath, script], env));
		const lab = path.join(root, "fixture"), agent = path.join(lab, "agent");
		expect(seen).toEqual([null, null, agent]);
		const config = path.join(agent, "config.yml");
		expect(Bun.YAML.parse(fs.readFileSync(config, "utf8"))).toMatchObject({ auth: { fixture: configName === "config.yml" ? "yml-token" : "yaml-token" } });
		expect(fs.statSync(lab).mode & 0o777).toBe(0o700);
		expect(fs.statSync(config).mode & 0o777).toBe(0o600);
	});
});

test("the automatic probe root does not survive exit", () => {
	fixture((root, env) => {
		const script = path.join(root, "probe.ts");
		fs.writeFileSync(script, `
			import { ROOT, makeLab } from ${JSON.stringify(path.join(cwd, "probes/lab.ts"))};
			makeLab("fixture");
			console.log(ROOT);
		`);
		const created = output([process.execPath, script], { ...env, TMPDIR: root, SIMUL_SPHERES_PROBE_ROOT: undefined });
		expect(created.startsWith(path.join(root, "simul-spheres-probe-"))).toBe(true);
		expect(fs.existsSync(created)).toBe(false);
	});
});

test("the probe's terminal launcher drops the profile from the terminal that runs it", () => {
	fixture((root, env) => {
		fs.writeFileSync(path.join(root, "omp"), `#!/bin/sh\n${capture}\n`, { mode: 0o755 });
		const instructions = output([process.execPath, "probes/launch.ts", "touch"],
			{ ...env, OMP_PROFILE: undefined, SIMUL_SPHERES_PROBE_ROOT: undefined, TMPDIR: root });
		const script = instructions.split("\n")[0].replace(/^script: /, "");
		const lab = path.dirname(script);
		expect(output(["/bin/sh", script], env)).toBe(`unset|unset|${path.join(lab, "agent")}`);
	});
});
