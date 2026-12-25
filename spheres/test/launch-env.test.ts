import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { doctor } from "../src/doctor.ts";
import { makeLab, ompEnv, ROOT, rpc, tui } from "../probes/lab.ts";
import { HANG_MS } from "./scratch.ts";
import { startOnce } from "./start-once.ts";

// Brief 4C2B item 1: every launch of the lab that runs in no pane (`ompEnv`, `rpc`, `tui`, `doctor`) gives omp no
// variable of the caller's terminal. One marker for each family of TERMINAL_VAR (src/why-cli.ts), and one variable
// that must stay. `rpc`, `tui` and `doctor` start a fake omp that writes its environment to a file and exits.

const FAMILIES: Record<string, string> = {
	TERM_PROGRAM: "TERM_PROGRAM",
	"TERN_*": "TERN_PANE_SOCKET",
	"KITTY_*": "KITTY_WINDOW_ID",
	"ITERM*": "ITERM_SESSION_ID",
	"WEZTERM*": "WEZTERM_PANE",
	"LC_TERMINAL*": "LC_TERMINAL",
	"TMUX*": "TMUX_PANE",
	"HERDR*": "HERDR_ENV",
	TERMINFO: "TERMINFO",
	COLORTERM: "COLORTERM",
};
const MARK = "marker-4c2b";
const STAY = "SPHERES_TEST_STAYS";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "simul-spheres-launch-env-"));
const bin = path.join(tmp, "bin");
const out = path.join(tmp, "env.txt");
const saved = new Map<string, string | undefined>();
const lab = makeLab(`launch-env-test-${process.pid}`);

function set(k: string, v: string | undefined): void {
	if (!saved.has(k)) saved.set(k, process.env[k]);
	if (v === undefined) delete process.env[k];
	else process.env[k] = v;
}

/** The environment that the fake omp of the last launch saw, as a record. */
function seen(): Record<string, string> {
	const env: Record<string, string> = {};
	if (!fs.existsSync(out)) return env;
	for (const line of fs.readFileSync(out, "utf8").split("\0")) {
		const i = line.indexOf("=");
		if (i > 0) env[line.slice(0, i)] = line.slice(i + 1);
	}
	return env;
}

beforeAll(() => {
	fs.mkdirSync(bin);
	// The fake omp: its whole environment, NUL separated, then exit. It comes first on the PATH of this process,
	// which every launch passes on; doctor gets it by its path. For doctor it also leaves what ends the wait for a
	// launch, so the limit there stops only a hang.
	fs.writeFileSync(path.join(bin, "omp"), `#!/bin/sh
[ "$1" = --version ] && exit 0
[ "$1" = ps ] && exit 0
env -0 > ${JSON.stringify(`${out}.new`)} && mv ${JSON.stringify(`${out}.new`)} ${JSON.stringify(out)}
[ -n "$SIMUL_SPHERES_OBSERVE" ] || exit 0
printf '%s\\n' '{"agent":{"kind":"main"}}' > "$SIMUL_SPHERES_OBSERVE"
touch "$(dirname "$SIMUL_SPHERES_OBSERVE")/markers.txt" "$(dirname "$SIMUL_SPHERES_OBSERVE")/module-marker.txt"
`, { mode: 0o755 });
	startOnce(path.join(bin, "omp"));
	for (const v of Object.values(FAMILIES)) set(v, MARK);
	set(STAY, MARK);
	set("PATH", `${bin}:${process.env.PATH}`);
});
afterAll(() => {
	for (const [k, v] of saved) if (v === undefined) delete process.env[k];
	else process.env[k] = v;
	fs.rmSync(tmp, { recursive: true, force: true });
	fs.rmSync(lab.dir, { recursive: true, force: true });
	// `bun test` fires no exit event, so the lab's own cleanup never runs here.
	if (!process.env.SIMUL_SPHERES_PROBE_ROOT) fs.rmSync(ROOT, { recursive: true, force: true });
});

const launches: [string, () => Promise<Record<string, string>>][] = [
	["ompEnv", async () => ompEnv(lab)],
	[
		"rpc",
		async () => {
			fs.rmSync(out, { force: true });
			await rpc(lab, lab.home, [], { timeoutMs: HANG_MS, settleMs: 0, until: () => fs.existsSync(out) && fs.statSync(out).size > 0 });
			return seen();
		},
	],
	[
		"tui",
		async () => {
			fs.rmSync(out, { force: true });
			await tui(lab, lab.home, [], { timeoutMs: HANG_MS, settleMs: 0, until: () => fs.existsSync(out) && fs.statSync(out).size > 0 });
			return seen();
		},
	],
	[
		"doctor",
		async () => {
			fs.rmSync(out, { force: true });
			await doctor({ extension: path.join(import.meta.dir, "..", "extension", "simul-spheres.ts"), observer: path.join(import.meta.dir, "..", "probes", "observer.ts"), omp: path.join(bin, "omp"), timeout: 30, keep: false, tmp, log: () => {} });
			return seen();
		},
	],
];

for (const [name, launch] of launches)
	describe(`the lab launch ${name} runs in no pane`, () => {
		let env: Record<string, string> = {};
		beforeAll(async () => {
			env = await launch();
		}, 120_000);
		test(`${name}: omp started, and ${STAY} stays`, () => {
			expect(env[STAY]).toBe(MARK);
		});
		for (const [family, v] of Object.entries(FAMILIES))
			test(`${name}: no ${family} variable (${v})`, () => {
				expect(env[v]).toBeUndefined();
			});
	});
