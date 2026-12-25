import * as fs from "node:fs";
import * as path from "node:path";
import { fixture, json, write } from "./kit-engine-fixture";
import { rpcSession } from "../src/rpc";
import { HANG_MS } from "./scratch";

export const kitSourceCli = path.join(import.meta.dir, "../src/kit/read-cli.ts");
const gitBin = Bun.which("git") ?? "git";
export const skillName = "fixture-skill";
export const upstreamPath = `skills/${skillName}`;
export const skillText = `---\nname: ${skillName}\ndescription: Fixture instructions.\n---\nOriginal first paragraph.\n\nUnchanged next paragraph.\n\nUnchanged middle paragraph.\n\nUnchanged last paragraph.\n\nOriginal final paragraph.\n`;

export interface SourceChange {
	skill: string;
	path: string;
	key: string;
	status: "added" | "removed" | "changed";
	beforeMode?: string;
	mode?: string;
	script: boolean;
	conflict?: boolean;
	mine?: string;
	theirs?: string;
}

interface Skill {
	name: string;
	path: string;
	files: { path: string; mode: string; script: boolean }[];
}

export interface SourceDraft {
	id: string;
	effect: string;
	source: {
		id: string;
		bundle: string;
		commit: string;
		spheres: string[];
		skills: Skill[];
		renames?: { from: string; to: string; fromPath: string; toPath: string }[];
		available?: Skill[];
		additions?: string[];
		files: SourceChange[];
		unresolved: number;
	};
}

export interface Source {
	id: string;
	bundle: string;
	commit: string;
	generation: string;
	skills: Skill[];
	spheres: string[];
	setting: "off" | "tell" | "text" | "everything";
	login: boolean;
	health?: { kind: string };
	pending?: { commit: string; changes: number; conflicts: number };
	undo?: string;
	log?: { files: number; unread: boolean };
}

interface State {
	sources: Source[];
	notices: {
		kind: string; bundle: string; sphere: string | null; name?: string; winner?: string; other?: string;
		action: { verb: string; request: object };
	}[];
}

interface Listing extends State {
	imports: { lock: string; name: string; scope: "project" | "global"; path?: string; commit?: string; problem?: string; spheres: string[] }[];
}

interface Check extends State {
	checked: string[];
	skipped: string[];
}

interface Resolve {
	candidate: string;
	remote: string;
	commit: string;
	skills: Skill[];
}

export interface SourceReceipt {
	phase: string;
	steps: { state?: string }[];
}

export function skillFile(source: Source, file = "SKILL.md") {
	return path.join(source.generation, "skills", skillName, file);
}

export function sourceFixture() {
	const f = fixture();
	const tmp = f.rel("tmp"), agentDir = f.rel("omp"), config = f.rel(".gitconfig");
	fs.mkdirSync(tmp);
	const env = {
		PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: f.root, TMPDIR: tmp,
		XDG_CONFIG_HOME: f.env.XDG_CONFIG_HOME, XDG_STATE_HOME: f.env.XDG_STATE_HOME,
		XDG_DATA_HOME: f.env.XDG_DATA_HOME, XDG_CACHE_HOME: f.rel("cache"),
		PI_CONFIG_DIR: ".omp", PI_CODING_AGENT_DIR: agentDir, OMP_PROFILE: "",
		GIT_CONFIG_NOSYSTEM: "1", GIT_TERMINAL_PROMPT: "0", LC_ALL: "C",
		SIMUL_KIT_TEST_GIT_CONFIG: config,
		SIMUL_SPHERES_BUNDLE: f.rel("spheres-bundle"),
		// The user's unpacked omp addon (./omp-natives): without it the first omp start in each fixture home
		// unpacks its own 130 MB copy, about 2 s alone and much longer while parallel tests write theirs.
		...(f.env.PI_NATIVES_DIR && { PI_NATIVES_DIR: f.env.PI_NATIVES_DIR }),
	};
	function git(cwd: string, ...args: string[]) {
		const p = Bun.spawnSync([gitBin, "-c", "user.name=Kit fixture", "-c", "user.email=fixture@example.invalid",
			"-c", "core.hooksPath=/dev/null", "-C", cwd, ...args], { env, stdout: "pipe", stderr: "pipe" });
		if (!p.success) throw new Error(`git ${args.join(" ")} (${cwd}): ${p.stderr.toString()}`);
		return p.stdout.toString().trim();
	}
	function gitConfig(key: string, value: string) {
		git(f.root, "config", "--file", config, "--add", key, value);
	}
	function remote(label = "upstream", description = "Fixture instructions.") {
		const cwd = f.rel(`work-${label}`), bare = f.rel(`${label}.git`);
		const url = `https://${label}.example.invalid/kit/${label}.git`;
		git(f.root, "init", "-q", "-b", "main", cwd);
		git(f.root, "init", "-q", "--bare", "-b", "main", bare);
		gitConfig(`url.file://${bare}.insteadOf`, url);
		git(cwd, "remote", "add", "origin", bare);
		const file = (...p: string[]) => path.join(cwd, upstreamPath, ...p);
		const base = skillText.replace("Fixture instructions.", description);
		write(file("SKILL.md"), base);
		write(file("guide.txt"), "Fixture reference.\n");
		write(file("run.sh"), "#!/bin/sh\nprintf 'fixture\\n'\n");
		function save(message: string) {
			git(cwd, "add", "-A");
			git(cwd, "commit", "-qm", message);
			return git(cwd, "rev-parse", "HEAD");
		}
		function publish(message: string) {
			const commit = save(message);
			git(cwd, "push", "-q", "origin", "HEAD:refs/heads/main");
			return commit;
		}
		function markdown(text = "Published paragraph.") {
			write(file("SKILL.md"), base.replace("Original first paragraph.", text));
			return publish(text);
		}
		const initial = publish("Initial skill");
		return { cwd, bare, url, file, base, initial, publish, save, markdown };
	}
	function run(args: string[], input?: unknown, extra: Record<string, string> = {}) {
		const cmd = [process.execPath, kitSourceCli, ...args];
		const p = Bun.spawnSync(cmd, {
			cwd: f.aProject, env: { ...env, ...extra }, stdin: input === undefined ? "ignore" : Buffer.from(JSON.stringify(input)),
			stdout: "pipe", stderr: "pipe", timeout: HANG_MS,
		});
		const stdout = p.stdout.toString(), stderr = p.stderr.toString();
		return {
			status: p.exitCode, signal: p.signalCode, stdout, stderr,
			detail: `${args.join(" ")} ${JSON.stringify(input) ?? ""} (${p.signalCode ?? `exit ${p.exitCode}`})\n${stdout}${stderr}`,
		};
	}
	function ok<T = unknown>(args: string[], input?: unknown): T {
		const result = run(args, input);
		if (result.status !== 0 || !result.stdout) throw new Error(result.detail);
		try { return JSON.parse(result.stdout) as T; }
		catch (error) { throw new Error(result.detail, { cause: error }); }
	}
	function source<T = unknown>(verb: string, input: object = {}): T {
		return ok<T>(["source", verb, "-", "--json"], input);
	}
	/** Turns on Use my Git login as the consent sheet does: read the helpers, then approve that list. */
	function useLogin(id: string) {
		const { approve } = source<{ approve: string }>("helpers", { id });
		return source("configure", { id, login: true, helpers: approve });
	}
	function prepare(input: string, spheres = ["a"]) {
		const resolved = source<Resolve>("resolve", { input });
		const { draft } = source<{ draft: SourceDraft }>("add", {
			candidate: resolved.candidate, skills: [upstreamPath], spheres,
		});
		return draft;
	}
	function list(projects?: string[]) {
		return source<Listing>("list", { projects });
	}
	function current(id: string) {
		const row = list().sources.find(row => row.id === id);
		if (!row) throw new Error(`No installed source ${id}`);
		return row;
	}
	function apply(draft: SourceDraft) {
		return ok<SourceReceipt>(["apply", draft.id, draft.effect, "--yes", "--json"]);
	}
	function undo(id: string) {
		return ok<SourceReceipt>(["undo", id, "--yes", "--json"]);
	}
	function install(input: string, spheres?: string[]) {
		const draft = prepare(input, spheres);
		apply(draft);
		return current(draft.source.id);
	}
	function check(id: string) {
		const result = source<Check>("check", { id });
		const row = result.sources.find(row => row.id === id);
		if (!row) throw new Error(`No checked source ${id}: ${JSON.stringify(result)}`);
		return { ...result, row };
	}
	async function session(project: string, onReady?: (file: string) => void) {
		const omp = Bun.which("omp");
		if (!omp) throw new Error("omp is required for the Kit skill source session tests");
		const ext = path.join(agentDir, "extensions/simul-spheres.ts");
		fs.mkdirSync(path.dirname(ext), { recursive: true });
		if (!fs.lstatSync(ext, { throwIfNoEntry: false })) fs.symlinkSync(path.join(import.meta.dir, "../extension/simul-spheres.ts"), ext);
		write(path.join(agentDir, "config.yml"), Bun.YAML.stringify({
			memory: { backend: "off" }, autolearn: { enabled: false }, mcp: { shared: false }, tools: { commands: false },
		}));
		write(path.join(agentDir, "models.yml"), "providers:\n  kit-fixture:\n    baseUrl: http://127.0.0.1:9/v1\n    api: openai-completions\n    auth: none\n    models:\n      - id: fixture-model\n");
		const observer = write(f.rel("observe.ts"), `
import fs from "node:fs";
import { getActiveSkills } from "@oh-my-pi/pi-coding-agent/extensibility/skills";
export default function (pi) {
  pi.on("session_start", () => {
    fs.writeFileSync(process.env.KIT_SOURCE_OBSERVER, JSON.stringify(getActiveSkills().find(s => s.name === ${JSON.stringify(skillName)})?.filePath ?? null));
  });
}
`);
		const observed = f.rel("observed.json");
		fs.rmSync(observed, { force: true });
		let loaded: string | null = null;
		// The limit (a busy machine needs over 20 s) bounds only omp's own time: its start and its replies. `onReady` is the test's work while the
		// session is open (Kit CLI runs and Git pushes), so its time does not count against omp.
		const started = Date.now();
		let testMs = 0;
		const result = await rpcSession({ omp, cwd: project, env: { ...env, KIT_SOURCE_OBSERVER: observed },
			args: ["--offline", "--no-ui", "--no-lsp", "--no-title", "--no-prewalk", "--no-session", "--model", "kit-fixture/fixture-model", "--only-mcp=off-in-file", "--extension", observer],
			commands: [{ id: "before", type: "get_state" }],
			stages: [{
				after({ responses }) {
					if (!responses.before || !fs.existsSync(observed)) return false;
					loaded = JSON.parse(fs.readFileSync(observed, "utf8"));
					const work = Date.now();
					if (onReady && loaded !== null) onReady(loaded);
					testMs = Date.now() - work;
					return true;
				},
				commands: [{ id: "after", type: "get_state" }],
			}],
			done: ({ responses }) => "after" in responses || Date.now() - started - testMs > HANG_MS });
		if (!result.responses.after) throw new Error(`Scratch omp did not finish: ${JSON.stringify(result)}`);
		return loaded as string | null;
	}
	return { ...f, env, git, gitConfig, remote, run, ok, source, session, prepare, useLogin, list, current, apply, undo, install, check };
}

export { json, write };
