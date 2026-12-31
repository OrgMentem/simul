import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { awaitProcessSignals, ProcessSignalTimeout, refresh, stop, track, withSignalCleanup } from "./procs.ts";
import { type RpcResult, rpcSession } from "./rpc.ts";
import { scratchEnv } from "./scratch-env.ts";
import { launchEnv } from "./why-cli.ts";

// A wrapper can stall, or exit while a child still holds its pipes open. Bound
// both the process and its output, and stop only the tracked probe tree.
async function probe(omp: string, args: string[], ms: number, options: { cwd?: string; env?: Record<string, string>; stderr: "pipe" | "ignore" }, signal?: AbortSignal) {
	const proc = Bun.spawn([omp, ...args], { ...options, stdin: "ignore", stdout: "pipe" });
	try {
		track(proc.pid);
		return await awaitProcessSignals(`${omp} ${args.join(" ")}`, {
			exit: proc.exited,
			stdout: new Response(proc.stdout).text(),
			stderr: proc.stderr ? new Response(proc.stderr).text() : Promise.resolve(""),
		}, ms, signal);
	} catch (error) {
		if (error instanceof ProcessSignalTimeout) return null;
		throw error;
	} finally {
		await stop(proc.pid, 0);
		if (proc.exitCode === null && proc.signalCode === null) proc.kill("SIGKILL");
	}
}

export function doctorVersion(omp: string, timeout: number) {
	return withSignalCleanup(signal => probe(omp, ["--version"], Math.min(10_000, Math.ceil(timeout * 1000)), { stderr: "pipe" }, signal));
}

export interface DoctorOptions {
	/** The extension file under test; linked into the scratch agent folder. */
	extension: string;
	/** The scratch observer extension (probes/observer.ts). */
	observer: string;
	/** omp executable. */
	omp: string;
	/** Seconds per launch. */
	timeout: number;
	/** Keep the scratch root. */
	keep: boolean;
	/** Parent folder for the scratch root. */
	tmp: string;
	log(line: string): void;
}

export interface Launch {
	skill: boolean;
	/** The bundle's always-apply rule is in the system prompt at session_start. */
	rule: boolean;
	mcp: boolean;
	/** The bundle's extension module was bound (the extension binds it with omp's `importExtensionModule`). */
	module: boolean;
	seconds: number;
}

export interface DoctorResult {
	ok: boolean;
	root: string;
	launches: Launch[];
	/** The bundle's rule is still in the system prompt after `/new`, when omp reads the rules again. */
	ruleAfterNew: boolean;
}

/**
 * Two interactive launches of omp in a pseudo-terminal, with one scratch agent folder and its agent.db,
 * the same extension link and an unchanged file. Each launch must show the sphere's unique skill and rule in the
 * system prompt (observer at session_start), start the sphere's MCP server (marker file), and bind the
 * sphere's extension module (its own marker file; omp's discovery does not load it, so the extension binds it
 * through `importExtensionModule`, dev/spheres/design-history.md "When the extension did not load" §3).
 * The first launch passes even for a deferred extension; the second shows whether the extension stays early.
 * Then one RPC launch sends `new_session` and `/observe`: omp reads the rules again at `/new` (and at each prompt)
 * outside its startup discovery scope, so the rule stays only when the bundle is one of omp's CLI roots
 * (dev/spheres/design-history.md "Bundles and `remove`").
 * Each launch has its own omp daemon, stopped after it (`stopDaemon`): a launch that shared the daemon of the
 * one before would share its MCP server too, and start none.
 */
export async function doctor(o: DoctorOptions): Promise<DoctorResult> {
	// Without a `script` that doctor knows, omp gets no terminal and a launch would fail for no fault of the extension.
	const script = Bun.which("script", { PATH: process.env.PATH ?? "" });
	if (!script) throw new Error("doctor cannot make a terminal: `script` is not on PATH");
	// util-linux takes the command as one shell string (`-c`); BSD script, which has no `--version`, takes it
	// after the file.
	const utilLinux = Bun.spawnSync([script, "--version"], { stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 10_000, killSignal: "SIGKILL" }).stdout.toString().includes("util-linux");
	if (!utilLinux && process.platform === "linux") throw new Error(`doctor cannot make a terminal: ${script} is not util-linux \`script\``);
	// util-linux runs the string with $SHELL, whose startup files could replace the scratch variables: /bin/sh
	// reads none. The string names omp by a variable, so no path needs quoting.
	const terminal = utilLinux ? `SHELL=/bin/sh "$1" -q -c 'exec "$SIMUL_SPHERES_DOCTOR_OMP" --no-session' /dev/null` : `"$1" -q /dev/null "$2" --no-session`;
	return withSignalCleanup(async signal => {
		const root = fs.mkdtempSync(path.resolve(o.tmp, "simul-spheres-doctor-"));
		try {
			return await runDoctor(o, root, script, terminal, signal);
		} finally {
			if (o.keep) o.log(`scratch: ${root}`);
			else fs.rmSync(root, { recursive: true, force: true });
		}
	});
}

async function runDoctor(o: DoctorOptions, root: string, script: string, terminal: string, signal: AbortSignal): Promise<DoctorResult> {
	const tag = path.basename(root).slice(-6).toLowerCase().replace(/[^a-z0-9]/g, "x");
	const skill = `doctor-skill-${tag}`;
	const rule = `doctor-rule-${tag}`;
	const d = (...p: string[]) => path.join(root, ...p);
	for (const p of ["agent/extensions", "config/simul", "state", "data", "cache", "wt", "domain/.agents/skills", "domain/.agents/rules", "domain/work"]) fs.mkdirSync(d(p), { recursive: true });
	fs.writeFileSync(d("agent", "config.yml"), 'memory:\n  backend: "off"\nautolearn:\n  enabled: false\n');
	// RPC mode starts only with a model. One with no credential (`auth: none`) at a closed port: no request reaches it,
	// because the RPC launch sends no prompt to a model.
	fs.writeFileSync(d("agent", "models.yml"), "providers:\n  doctor-co:\n    baseUrl: http://127.0.0.1:9/v1\n    api: openai-completions\n    auth: none\n    models:\n      - id: doctor-model\n");
	fs.symlinkSync(path.resolve(o.extension), d("agent", "extensions", "simul-spheres.ts"));
	fs.symlinkSync(path.resolve(o.observer), d("agent", "extensions", "zz-doctor-observer.ts"));
	fs.mkdirSync(d("domain", ".agents", "skills", skill));
	fs.writeFileSync(d("domain", ".agents", "skills", skill, "SKILL.md"), `---\nname: ${skill}\ndescription: simul doctor skill ${skill}. Use for nothing.\n---\n\n# ${skill}\n`);
	fs.writeFileSync(d("domain", ".agents", "rules", `${rule}.md`), `---\nalwaysApply: true\n---\n${rule}: simul doctor rule. It asks for nothing.\n`);
	fs.writeFileSync(d("mcp-marker.sh"), `#!/bin/sh\necho "$1" >> "\${0%/*}/markers.txt"\nexec cat >/dev/null\n`);
	fs.chmodSync(d("mcp-marker.sh"), 0o755);
	fs.writeFileSync(d("domain", ".agents", "mcp.json"), `${JSON.stringify({ mcpServers: { "doctor-mcp": { command: d("mcp-marker.sh"), args: ["doctor-mcp"] } } }, null, 2)}\n`);
	// The bundle's extension module: omp's discovery does not list the bundle, so only the extension binds it.
	fs.writeFileSync(d("domain", ".agents", "doctor-module.ts"), `import * as fs from "node:fs";\nexport default function () {\n\tfs.appendFileSync(${JSON.stringify(d("module-marker.txt"))}, "bound\\n");\n}\n`);
	// The work folder is a git repo, so omp's own project discovery stops there and only the extension can attach the bundle.
	Bun.spawnSync(["git", "init", "-q", d("domain", "work")], { timeout: 10_000, killSignal: "SIGKILL" });
	fs.writeFileSync(d("config", "simul", "spheres.json"), `${JSON.stringify({ version: 2, owner: "tools", spheres: [{ name: "doctor", projects_folder: d("domain") }] }, null, 2)}\n`);

	const made = scratchEnv(d("agent"));
	Object.assign(made, {
		// omp's config root is ~/<PI_CONFIG_DIR>; it holds loader caches even with a scratch agent folder.
		// A relative name that climbs out of HOME keeps every omp write inside the scratch root.
		PI_CONFIG_DIR: path.relative(os.homedir(), d("omp-root")),
		XDG_CONFIG_HOME: d("config"),
		XDG_STATE_HOME: d("state"),
		XDG_DATA_HOME: d("data"),
		XDG_CACHE_HOME: d("cache"),
		OMP_WORKTREE_DIR: d("wt"),
		SIMUL_SPHERES_OBSERVE: d("observe.jsonl"),
		SIMUL_SPHERES_OBSERVE_SKILLS: `${skill},${rule}`,
		TERM: made.TERM ?? "xterm-256color",
	});
	// The launches run in no pane: without the variables of the caller's terminal (dev/spheres/design-history.md "See the policy outside a
	// session" §1); Tern's TERM_PROGRAM would start omp's native surface, and TERN_* name the caller's own panes.
	const env = launchEnv(made);
	// The daemon folder of one launch (omp's `OMP_DAEMON_DIR`): no daemon and no cached MCP result of an
	// earlier launch reaches it.
	const daemonEnv = (name: string) => ({ ...env, OMP_DAEMON_DIR: d("daemon", name) });

	const launches: Launch[] = [];
	for (let i = 1; i <= 2; i++) {
		for (const f of ["observe.jsonl", "markers.txt", "module-marker.txt"]) fs.rmSync(d(f), { force: true });
		const started = Date.now();
		const launchEnv = daemonEnv(String(i));
		// `script` gives omp a pseudo-terminal. Its stdin must be a real pipe that stays open: Bun's pipes are
		// sockets (script fails in tcgetattr), and /dev/null ends the session at EOF.
		const proc = Bun.spawn(["sh", "-c", `sleep "$0" | ${terminal}`, String(o.timeout + 5), script, o.omp], { cwd: d("domain", "work"), env: { ...launchEnv, SIMUL_SPHERES_DOCTOR_OMP: o.omp }, stdin: "ignore", stdout: "ignore", stderr: "ignore" });
		// The shell, `sleep`, `script` and omp (in its own terminal session): each is recorded while it runs and
		// stopped by its process id (src/procs.ts), also on a throw and on SIGINT or SIGTERM of the CLI.
		let launch: Launch = { skill: false, rule: false, mcp: false, module: false, seconds: 0 };
		try {
			track(proc.pid);
			while (Date.now() - started < o.timeout * 1000) {
				await Bun.sleep(250);
				signal.throwIfAborted();
				refresh();
				const seen = fs.existsSync(d("observe.jsonl")) ? fs.readFileSync(d("observe.jsonl"), "utf8") : "";
				const line = seen.split("\n").filter(Boolean).map(l => JSON.parse(l)).find(x => x.agent?.kind === "main");
				launch = { skill: line?.skills?.[skill] === true, rule: line?.skills?.[rule] === true, mcp: fs.existsSync(d("markers.txt")), module: fs.existsSync(d("module-marker.txt")), seconds: (Date.now() - started) / 1000 };
				if (line && launch.mcp && launch.module) break;
			}
		} finally {
			try {
				await stop(proc.pid);
			} finally {
				await stopDaemon(o.omp, launchEnv, d("domain", "work"));
			}
		}
		await awaitProcessSignals(`script ${o.omp}`, { exit: proc.exited }, 5000, signal);
		launches.push(launch);
		o.log(`launch ${i}: skill ${launch.skill ? "yes" : "no"}, rule ${launch.rule ? "yes" : "no"}, mcp ${launch.mcp ? "yes" : "no"}, module ${launch.module ? "yes" : "no"} (${launch.seconds.toFixed(1)} s)`);
	}
	fs.rmSync(d("observe.jsonl"), { force: true });
	const commandLine = () =>
		(fs.existsSync(d("observe.jsonl")) ? fs.readFileSync(d("observe.jsonl"), "utf8") : "").split("\n").filter(Boolean).map(l => JSON.parse(l)).find(x => x.event === "command");
	const rpcEnv = daemonEnv("rpc");
	const newSession = (response: unknown) => {
		const result = response as { success?: boolean; data?: { cancelled?: boolean } } | undefined;
		return result?.success === true && result.data?.cancelled !== true;
	};
	let r: RpcResult;
	try {
		r = await rpcSession({
			omp: o.omp,
			cwd: d("domain", "work"),
			env: rpcEnv,
			args: ["--no-session"],
			commands: [{ id: "new", type: "new_session" }],
			stages: [{ after: seen => newSession(seen.responses.new), commands: [{ id: "observe", type: "prompt", message: "/observe" }] }],
			done: seen => signal.aborted || ("new" in seen.responses && (!newSession(seen.responses.new) || commandLine() !== undefined)),
			timeoutMs: o.timeout * 1000,
			settleMs: 0,
		});
	} finally {
		await stopDaemon(o.omp, rpcEnv, d("domain", "work"));
	}
	signal.throwIfAborted();
	const switched = newSession(r.responses.new);
	const observation = switched && commandLine();
	const ruleAfterNew = observation?.skills?.[rule] === true;
	const why = ruleAfterNew ? "" : ` (ready ${r.ready ? "yes" : "no"}, closed ${r.eof ? "yes" : "no"}, timed out ${r.timedOut ? "yes" : "no"}, new_session ${switched ? "yes" : "no"}, observed ${observation ? "yes" : "no"}; ${r.stderr.trim().split("\n").slice(-2).join(" | ")})`;
	o.log(`after /new: rule ${ruleAfterNew ? "yes" : "no"}${why}`);
	const ok = launches.every(l => l.skill && l.rule && l.mcp && l.module) && ruleAfterNew;
	// omp exits on the hangup of its terminal; give it time to close agent.db before the folder goes.
	await Bun.sleep(1500);
	return { ok, root, launches, ruleAfterNew };
}

/**
 * Stop the omp daemon of one launch and the servers it runs. Since omp 19.6.0 the daemon leaves the process
 * tree of the omp that started it (omp issue #22618), so stopping the launch leaves the daemon running.
 * `omp ps --json` names the daemon of `env`'s `OMP_DAEMON_DIR`; it starts none, and prints no `daemon` when
 * none runs there.
 */
async function stopDaemon(omp: string, env: Record<string, string>, cwd: string): Promise<void> {
	// Only stdout carries the PID. A wrapper's helper can keep stderr open after the wrapper exits.
	const r = await probe(omp, ["ps", "--json"], 10_000, { cwd, env, stderr: "ignore" });
	if (r?.exit !== 0) return;
	let pid: unknown;
	try {
		pid = JSON.parse(r.stdout).daemon?.pid;
	} catch {}
	if (typeof pid !== "number" || !Number.isSafeInteger(pid) || pid <= 1 || pid === process.pid || pid === process.ppid) return;
	try {
		track(pid);
	} finally {
		await stop(pid);
	}
}

