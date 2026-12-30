import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { startOnce } from "./start-once.ts";

const cwd = path.resolve(import.meta.dir, "..");

function fixtureEnv(root: string): NodeJS.ProcessEnv {
	return {
		...process.env,
		HOME: root,
		PATH: `${root}:${process.env.PATH}`,
		XDG_CONFIG_HOME: path.join(root, "config"),
		XDG_STATE_HOME: path.join(root, "state"),
		OMP_PROFILE: "caller-profile",
		PI_PROFILE: "fallback-profile",
		PI_CODING_AGENT_DIR: path.join(root, "caller-agent"),
		PI_CONFIG_DIR: undefined,
		SIMUL_SPHERES_PROBE_ROOT: root,
		SIMUL_SPHERES_PID_LOG: undefined,
	};
}

function fixture(run: (root: string, env: NodeJS.ProcessEnv) => void) {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-scratch-env-"));
	try {
		run(root, fixtureEnv(root));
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

const doctorCli = [process.execPath, path.resolve(cwd, "../bin/simul"), "doctor", "--tmp", "scratch"];

function fakeDoctor(root: string) {
	const program = (name: string, body: string) => {
		const file = path.join(root, name);
		fs.writeFileSync(file, `#!/bin/sh\nset -e\n${body}\n`, { mode: 0o755 });
		startOnce(file);
	};
	program("script", '[ "$1" = --version ] && { echo "script from util-linux"; exit 0; }\nexec "$SHELL" -c "$3"');
	program("sleep", "exit 0");
	program("omp", `
[ "$1" = --version ] && exit 0
if [ "$1" = ps ]; then
	if [ -f "$OMP_DAEMON_DIR/status" ]; then
		# A second signal during cleanup must not interrupt the lookup or change the exit code.
		[ "$PPID" = "$(cat "$HOME/doctor-pid")" ] && kill -TERM "$PPID"
		# Keep stderr open past the lookup deadline, but stop when doctor removes the scratch folder.
		(
			n=20
			while [ -f "$OMP_DAEMON_DIR/status" ] && [ "$n" -gt 0 ]; do
				/bin/sleep 1
				n=$((n - 1))
			done
		) >/dev/null &
		cat "$OMP_DAEMON_DIR/status"
	fi
	exit 0
fi
echo "$OMP_DAEMON_DIR" >> "$HOME/launches"
if [ "\${OMP_DAEMON_DIR##*/}" = "$INTERRUPT_AT" ]; then
	mkdir -p "$OMP_DAEMON_DIR"
	touch "$HOME/ready"
	exec /bin/sleep 90
fi
if [ -n "$BAD_OBSERVATION" ]; then
	echo broken > "$SIMUL_SPHERES_OBSERVE"
	exit 0
fi
if [ "$1" = --mode ]; then
	NEW_OK='{"type":"response","id":"new","success":true}'
	echo '{"type":"ready"}'
	while read -r line; do
		case "$line" in
			*new_session*) echo "\${NEW_RESPONSE:-$NEW_OK}" ;;
			*/observe*) break ;;
		esac
	done
fi
skills=$SIMUL_SPHERES_OBSERVE_SKILLS
touch "\${SIMUL_SPHERES_OBSERVE%/*}/markers.txt" "\${SIMUL_SPHERES_OBSERVE%/*}/module-marker.txt"
printf '{"event":"command","agent":{"kind":"main"},"skills":{"%s":true,"%s":true}}\\n' "\${skills%,*}" "\${skills#*,}" > "$SIMUL_SPHERES_OBSERVE"
`);
}

test("doctor --tmp resolves a relative path before the launches change folders", () => {
	fixture((root, env) => {
		fakeDoctor(root);
		const result = Bun.spawnSync([...doctorCli, "--timeout", "5"], { cwd: root, env, timeout: 30_000, killSignal: "SIGKILL" });
		expect(result.exitCode).toBe(0);
		expect(result.stdout.toString()).toContain("ok: the extension attached");
		const first = fs.readFileSync(path.join(root, "launches"), "utf8").split("\n")[0];
		expect(path.isAbsolute(first)).toBe(true);
		expect(fs.realpathSync(path.resolve(first, "../../.."))).toBe(fs.realpathSync(path.join(root, "scratch")));
		expect(fs.readdirSync(path.join(root, "scratch"))).toEqual([]);
	});
}, 120_000);

test.each([{ success: false }, { success: true, data: { cancelled: true } }])("doctor requires a completed /new: %j", reply => {
	fixture((root, env) => {
		fakeDoctor(root);
		const result = Bun.spawnSync([...doctorCli, "--timeout", "5"], {
			cwd: root, env: { ...env, NEW_RESPONSE: JSON.stringify({ type: "response", id: "new", ...reply }) },
			timeout: 30_000, killSignal: "SIGKILL",
		});
		expect(result.exitCode).toBe(1);
		expect(result.stdout.toString()).toContain("new_session no");
		expect(result.stdout.toString()).not.toContain("ok: the extension attached");
	});
}, 120_000);

test.each([false, true])("doctor cleans up a failed launch unless --keep: %s", keep => {
	fixture((root, env) => {
		fakeDoctor(root);
		const result = Bun.spawnSync([...doctorCli, "--timeout", "5", ...(keep ? ["--keep"] : [])], {
			cwd: root, env: { ...env, BAD_OBSERVATION: "1" }, timeout: 30_000, killSignal: "SIGKILL",
		});
		expect(result.exitCode).toBe(2);
		const launch = fs.readFileSync(path.join(root, "launches"), "utf8").trim();
		expect(path.basename(launch)).toBe("1");
		const scratch = path.dirname(path.dirname(launch));
		expect(fs.existsSync(scratch)).toBe(keep);
		if (keep) expect(result.stdout.toString()).toContain(`scratch: ${scratch}`);
	});
}, 120_000);

test.each([
	["SIGINT", 130, "1"],
	["SIGTERM", 143, "rpc"],
] as const)("doctor catches %s and stops a detached daemon even when a helper holds stderr open", async (signal, code, stage) => {
	const root = fs.mkdtempSync(path.join(os.tmpdir(), "simul-interrupt-"));
	try {
		fakeDoctor(root);
		const run = Bun.spawn([...doctorCli, "--timeout", "60"], {
			cwd: root, env: { ...fixtureEnv(root), INTERRUPT_AT: stage },
			stdin: "ignore", stdout: "ignore", stderr: "pipe", timeout: 45_000, killSignal: "SIGKILL",
		});
		try {
			const ready = path.join(root, "ready");
			const started = Promise.withResolvers<void>();
			const watcher = fs.watch(root, () => {
				if (fs.existsSync(ready)) started.resolve();
			});
			try {
				if (!fs.existsSync(ready)) await Promise.race([started.promise, run.exited]);
				if (!fs.existsSync(ready)) throw new Error(await new Response(run.stderr).text());
			} finally {
				watcher.close();
			}
			const log = path.join(root, "launches");
			const launches = fs.readFileSync(log, "utf8");
			const dir = launches.trim().split("\n").at(-1)!;
			// The fixture owns this daemon outside the CLI's process tree. Only `omp ps`
			// in the interrupted launch's daemon folder can discover it.
			const daemon = Bun.spawn(["/bin/sleep", "30"], { detached: true, stdin: "ignore", stdout: "ignore", stderr: "ignore" });
			try {
				fs.writeFileSync(path.join(root, "doctor-pid"), String(run.pid));
				fs.writeFileSync(path.join(dir, "status"), JSON.stringify({ daemon: { pid: daemon.pid } }));
				run.kill(signal);
				expect(await run.exited).toBe(code);
				expect(fs.readFileSync(log, "utf8")).toBe(launches);
				expect(fs.readdirSync(path.join(root, "scratch"))).toEqual([]);
				await daemon.exited;
				expect(daemon.signalCode).toBe("SIGTERM");
			} finally {
				if (daemon.exitCode === null && daemon.signalCode === null) daemon.kill("SIGKILL");
				await daemon.exited;
			}
		} finally {
			if (run.exitCode === null && run.signalCode === null) run.kill("SIGTERM");
			await run.exited;
		}
	} finally {
		fs.rmSync(root, { recursive: true, force: true });
	}
}, 120_000);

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
