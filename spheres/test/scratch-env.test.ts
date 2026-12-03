import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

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

test("doctor launches all three scratch omp processes without the caller's named profile", () => {
	fixture((root, env) => {
		const omp = path.join(root, "omp");
		const seen = path.join(root, "seen");
		fs.writeFileSync(path.join(root, "script"), '#!/bin/sh\nshift 2\nexec "$@"\n', { mode: 0o755 });
		fs.writeFileSync(path.join(root, "sleep"), "#!/bin/sh\nexit 0\n", { mode: 0o755 });
		fs.writeFileSync(omp, `#!/bin/sh\n${capture} >> "$CAPTURE"\nprintf '%s\\n' '{"agent":{"kind":"main"}}' > "$SIMUL_SPHERES_OBSERVE"\ntouch "$(dirname "$SIMUL_SPHERES_OBSERVE")/markers.txt" "$(dirname "$SIMUL_SPHERES_OBSERVE")/module-marker.txt"\n`, { mode: 0o755 });
		const scratch = output([process.execPath, "-e", `
			import { doctor } from "./src/doctor.ts";
			const r = await doctor({ extension: "extension/simul-spheres.ts", observer: "probes/observer.ts",
				omp: ${JSON.stringify(omp)}, timeout: 1, keep: false, tmp: ${JSON.stringify(root)}, log() {} });
			console.log(r.root);
		`], { ...env, CAPTURE: seen });
		const expected = `unset|unset|${path.join(scratch, "agent")}`;
		expect(fs.readFileSync(seen, "utf8").trim().split("\n")).toEqual([expected, expected, expected]);
	});
});

test("the probe lab uses its scratch agent instead of the caller's named profile", () => {
	fixture((root, env) => {
		const seen = JSON.parse(output([process.execPath, "-e", `
			import { makeLab, ompEnv } from "./probes/lab.ts";
			const env = ompEnv(makeLab("fixture"));
			console.log(JSON.stringify([env.OMP_PROFILE, env.PI_PROFILE, env.PI_CODING_AGENT_DIR]));
		`], env));
		expect(seen).toEqual([null, null, path.join(root, "fixture", "agent")]);
	});
});

test("the probe's terminal launcher drops the profile from the terminal that runs it", () => {
	fixture((root, env) => {
		fs.writeFileSync(path.join(root, "omp"), `#!/bin/sh\n${capture}\n`, { mode: 0o755 });
		output([process.execPath, "probes/launch.ts", "touch"], { ...env, OMP_PROFILE: undefined });
		const lab = path.join(root, "launch-touch");
		expect(output(["/bin/sh", path.join(lab, "launch.sh")], env)).toBe(`unset|unset|${path.join(lab, "agent")}`);
	});
});
