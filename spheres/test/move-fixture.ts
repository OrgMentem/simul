import * as fs from "node:fs";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { expect } from "bun:test";
import "./omp-natives.ts";
import type { Plan } from "../src/move/common.ts";
import type { Result } from "../src/move/apply.ts";

export const cli = path.resolve(import.meta.dir, "../../bin/simul");

export function moveClock(rg?: Record<string, number>, trace?: string): NodeJS.ProcessEnv {
	return { MOVE_TEST_CLOCK: "1", MOVE_CLOCK_RG: rg && JSON.stringify(rg), MOVE_CLOCK_TRACE: trace };
}
export function put(file: string, data: string | object = "", mode?: number) {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	fs.writeFileSync(file, typeof data === "string" ? data : JSON.stringify(data), { mode });
}
export function git(dir: string, ...args: string[]): string {
	const r = spawnSync("git", ["-C", dir, ...args], { encoding: "utf8", env: { ...process.env, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" } });
	if (r.status !== 0) throw new Error(r.stderr || `${args.join(" ")}: ${r.error}`);
	return r.stdout.trimEnd();
}
export function repo(dir: string) {
	fs.mkdirSync(dir, { recursive: true });
	git(dir, "init", "-q");
	git(dir, "-c", "user.name=fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "base", "--allow-empty");
}
export function fixture() {
	const root = fs.realpathSync(fs.mkdtempSync("/tmp/simul-move-")), home = path.join(root, "home");
	const from = path.join(root, "old", "app"), to = path.join(root, "new", "app");
	const config = path.join(home, "config"), spheres = path.join(config, "simul", "spheres.json");
	const search = path.join(root, "search"), moves = path.join(root, "moves"), omp = path.join(root, "omp-stub"), calls = path.join(root, "calls");
	const agent = path.join(root, "omp-agent"), bin = path.join(root, "bin");
	for (const d of [from, path.dirname(to), search, config, agent, bin]) fs.mkdirSync(d, { recursive: true });
	put(omp, `#!/bin/sh
printf '%s\n' "$*" >> '${calls}'
if [ -n "$MOVE_READY" ]; then touch "$MOVE_READY"; fi
if [ -n "$MOVE_RELEASE" ]; then while [ ! -f "$MOVE_RELEASE" ]; do sleep .03; done; fi
case "$MOVE_OUTCOME" in
  refused) echo 'busy session' >&2; exit 9 ;;
  unknown) mv "$2" "$3"; touch "$3/.project-move-incomplete.json"; exit 9 ;;
  session-marker)
    sessions="$PI_CODING_AGENT_DIR/sessions"
    xdg="$XDG_DATA_HOME/omp/profiles/$OMP_PROFILE"
    if [ -n "$OMP_PROFILE" ] && [ -e "$xdg" ]; then sessions="$xdg/sessions"; fi
    mv "$2" "$3" && mkdir -p "$sessions" &&
      touch "$sessions/.project-move-incomplete.json" &&
      printf '%s\\n' "$3"
    exit $? ;;
  pinned-profile)
    if [ "$PI_CODING_AGENT_DIR" != "$MOVE_EXPECT_AGENT_DIR" ] ||
      [ "\${OMP_PROFILE-unset}" != "$MOVE_EXPECT_PROFILE" ] || [ "\${PI_PROFILE+x}" = x ]; then
      echo 'omp did not receive exactly the planned agent directory' >&2
      exit 42
    fi ;;
  wrong) mv "$2" "$3"; echo '/wrong'; exit 0 ;;
  gone) exit 0 ;;
esac
mv "$2" "$3" && printf '%s\n' "$3"
`, 0o755);
	put(path.join(bin, "docker"), "#!/bin/sh\nexit 0\n", 0o755);
	const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: config, XDG_STATE_HOME: path.join(home, "state"),
		XDG_DATA_HOME: path.join(home, "data"), XDG_CACHE_HOME: path.join(home, "cache"),
		PATH: `${bin}:${process.env.PATH}`, PI_CODING_AGENT_DIR: agent, OMP_PROFILE: undefined,
		PI_PROFILE: undefined, PI_CONFIG_DIR: undefined,
		SIMUL_OMP_BIN: omp, SIMUL_MOVES_DIR: moves, SIMUL_MOVE_SEARCH_ROOTS: JSON.stringify([search]), SIMUL_MOVE_SYNCTHING_CONFIG: undefined,
		UV_TOOL_DIR: path.join(home, "data/uv/tools"), PIPX_HOME: path.join(home, "data/pipx"),
		WORKON_HOME: path.join(home, "data/virtualenvs"), POETRY_VIRTUALENVS_PATH: path.join(home, "cache/pypoetry/virtualenvs"),
		DIRENV_CONFIG: path.join(config, "direnv"), MISE_STATE_DIR: path.join(home, "state/mise"), MISE_CACHE_DIR: path.join(home, "cache/mise"),
		MISE_TRUSTED_CONFIG_PATHS: undefined, SIMUL_MOVE_TEST_CRASH: undefined,
		SIMUL_MOVE_TEST_SEARCH_MS: undefined, SIMUL_MOVE_TEST_DISCOVERY_MS: undefined,
		SIMUL_MOVE_TEST_CHEZMOI_BIN: "", SIMUL_MOVE_TEST_PROVIDER_PLAN_MS: undefined, SIMUL_MOVE_TEST_PROVIDER_PREPARE_MS: undefined,
		SIMUL_MOVE_TEST_PROVIDER_APPLY_MS: undefined, SIMUL_MOVE_TEST_PROVIDER_RELEASE_MS: undefined,
		VIRTUAL_ENV: undefined, PYTHONUSERBASE: undefined,
		GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" };
	function cmd(args: string[], input?: object, extra?: NodeJS.ProcessEnv) {
		const preload = extra?.MOVE_TEST_CLOCK ? ["--preload", path.join(import.meta.dir, "move-clock.ts")] : [];
		return spawnSync(process.execPath, [...preload, cli, "move", ...args, "--json"],
			{ encoding: "utf8", timeout: 5000, env: { ...env, ...extra }, input: input && JSON.stringify(input) });
	}
	function json<T>(args: string[], input?: object, extra?: NodeJS.ProcessEnv): T {
		const r = cmd(args, input, extra);
		if (r.status !== 0) throw new Error(r.stderr || String(r.error || r.signal));
		return JSON.parse(r.stdout);
	}
	function plan(projects: string[] = [], extra?: NodeJS.ProcessEnv): Plan {
		return json(["plan", "--from", from, "--to", to, "--projects", "-"], projects, extra);
	}
	function apply(p: Plan, id = "test-exec", extra?: NodeJS.ProcessEnv, only: string[] = []): Result {
		return json(["apply", "--plan", "-", "--exec-id", id, ...(only.length ? ["--only", ...only] : [])], p, extra);
	}
	return { root, home, from, to, config, spheres, search, moves, env, omp, calls, bin, cmd, json, plan, apply,
		cleanup: () => fs.rmSync(root, { recursive: true, force: true }),
		callsCount: () => fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n").length : 0 };
}
export type Fixture = ReturnType<typeof fixture>;

export function changesFixture(f: Fixture) {
	const { root, from, to, spheres, search } = f;
	repo(from);
	const wt = path.join(root, "linked"), other = path.join(root, "other");
	git(from, "worktree", "add", "-qb", "linked", wt);
	repo(other);
	git(other, "remote", "add", "origin", from);
	git(other, "remote", "set-url", "--add", "origin", "https://example.invalid/fetch");
	git(other, "remote", "set-url", "--push", "origin", path.relative(other, from));
	const link = path.join(search, "relative"), abs = path.join(other, "absolute");
	fs.symlinkSync(path.relative(search, from), link);
	fs.symlinkSync(path.join(from, "child"), abs);
	fs.symlinkSync(from, path.join(from, "self"));
	fs.mkdirSync(path.join(from, "child"));
	fs.symlinkSync("child", path.join(from, "portable"));
	put(spheres, { version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: path.dirname(to) },
		{ name: "aux", projects_folder: path.join(from, "notes"), auto_adds: [{ kind: "folder", value: path.join(from, "child") }] }],
		placements: { [from]: "work", [path.join(from, "child")]: "work", [path.join(from, "notes")]: null },
		lists: { Private: { items: ["tool:edit"] } }, projects: { [path.join(from, "child")]: { deny: ["Private"] }, [path.join(root, "kept")]: { deny: ["Private"] } } });
	return { wt, other, link, abs };
}

export function assertChanges(f: Fixture, info: ReturnType<typeof changesFixture>) {
	const { from, to, spheres } = f, { wt, other, link, abs } = info;
	expect(git(wt, "rev-parse", "--show-toplevel")).toBe(wt);
	expect(git(wt, "rev-parse", "--path-format=absolute", "--git-common-dir")).toBe(path.join(to, ".git"));
	expect(git(other, "config", "--get-all", "remote.origin.url").split("\n")).toEqual([to, "https://example.invalid/fetch"]);
	expect(git(other, "config", "--get-all", "remote.origin.pushurl")).toBe(path.relative(other, to));
	expect(fs.realpathSync(abs)).toBe(path.join(to, "child"));
	expect(fs.readlinkSync(link)).toBe(path.relative(path.dirname(link), to));
	expect(fs.readlinkSync(path.join(to, "self"))).toBe(to);
	expect(fs.readlinkSync(path.join(to, "portable"))).toBe("child");
	const policy = JSON.parse(fs.readFileSync(spheres, "utf8"));
	expect(policy.placements).toEqual({ [path.join(to, "child")]: "work", [path.join(to, "notes")]: null });
	expect(policy.projects).toEqual({ [path.join(to, "child")]: { deny: ["Private"] }, [path.join(f.root, "kept")]: { deny: ["Private"] } });
	expect(policy.spheres[1].projects_folder).toBe(path.join(to, "notes"));
	expect(policy.spheres[1].auto_adds[0].value).toBe(path.join(to, "child"));
	expect(fs.existsSync(from)).toBe(false);
}

export function manualFixture(f: Fixture) {
	const { from, home, root, bin } = f;
	put(path.join(from, ".venv", "pyvenv.cfg"), `command = python -m venv ${from}/.venv\n`);
	put(path.join(from, ".envrc"), `export APP=${from}\n`);
	put(path.join(from, "mise.toml"), `[env]\nAPP = "${from}"\n`);
	put(path.join(from, ".mise.toml"), `[env]\n`);
	put(path.join(from, "build", "CMakeCache.txt"), `CMAKE_HOME_DIRECTORY:INTERNAL=${from}\n`);
	put(path.join(home, "data", "uv", "tools", "uv-example", "lib", "python3.12", "site-packages", "uv_example-0.dist-info", "direct_url.json"),
		{ url: `file://${from}`, dir_info: { editable: true } });
	put(path.join(home, "data", "pipx", "venvs", "pipx-example", "lib", "python3.12", "site-packages", "editable.pth"), `${from}/child\n`);
	put(path.join(from, "pyproject.toml"), '[tool.poetry]\nname = "fixture"\n');
	put(path.join(from, "Pipfile"), "[packages]\n");
	const key = createHash("sha256").update(from).digest("base64url").slice(0, 8);
	put(path.join(home, "cache", "pypoetry", "virtualenvs", `fixture-${key}-py3.12`, "pyvenv.cfg"));
	put(path.join(home, "data", "virtualenvs", "fixture-pipenv", "pyvenv.cfg"));
	put(path.join(home, "data", "virtualenvs", "fixture-pipenv", ".project"), from);
	const dockerData = path.join(root, "docker-fixture.json");
	put(dockerData, [{ Id: "abc", Mounts: [{ Source: from }], Config: { Labels: {
		"com.docker.compose.project": "real-name", "com.docker.compose.project.working_dir": from,
		"com.docker.compose.project.config_files": `${from}/compose.yaml,${root}/extra.yaml`,
	} } }]);
	put(path.join(bin, "docker"), `#!/bin/sh\ncase "$1" in ps) echo abc;; inspect) cat '${dockerData}';; esac\n`, 0o755);
	return { dockerData };
}
