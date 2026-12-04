// The labs of brief 4B2b (dev/spheres/design-history.md "When the extension did not load"): one scratch agent folder per case and surface,
// in which the extension is not in force. Used by probes/settle-4b2b.ts, probes/fail.ts and probes/launch.ts.
//   a: no extension file;
//   b: `simul-spheres.ts` is probes/fail-import.ts (a module that fails at import);
//   c: `simul-spheres.ts` is probes/fail-factory.ts (a factory that throws before it registers anything);
//   d: the real extension with SIMUL_SPHERES_TEST_FAULT=after-all-writes (a startup error after a write).
// Every lab has the same spheres file, which gives case (d) attach writes and a policy write, the observer
// (probes/observer.ts, `zz-observer.ts`) and the probe extension probes/settle-4a-ext.ts (`aa-settle.ts`: `/s-next`
// sends one info notice). The config's default model is anthropic/claude-haiku-4-5 with an empty default chain, so a
// typed `/why` that becomes a prompt runs on that model string only.
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { type Lab, makeLab, write } from "./lab.ts";

export const STRICT = "anthropic/claude-haiku-4-5";
export const CASES = ["a", "b", "c", "d"] as const;
export type Case = (typeof CASES)[number];

export const TITLES: Record<Case, string> = {
	a: "(a) no extension file",
	b: "(b) a module that fails at import",
	c: "(c) a factory that throws",
	d: "(d) a startup error after a write",
};

/** The module linked as `simul-spheres.ts` in each case; null: no file. */
const MODULE: Record<Case, string | null> = {
	a: null,
	b: path.join(import.meta.dir, "fail-import.ts"),
	c: path.join(import.meta.dir, "fail-factory.ts"),
	d: path.resolve(import.meta.dir, "..", "extension", "simul-spheres.ts"),
};

/** The extra settings of the sphere's `settings` block: ids the observer does not record by default. */
export const SETTINGS = { "task.agentSoftRequestBudget": { explore: 7 } };

export interface FailLab {
	lab: Lab;
	case: Case;
	/** The start folder: in sphere `work`. */
	work: string;
	/** The variables for an omp launch in this lab, beside `lab.env`. */
	env: Record<string, string>;
	/** The records of settle-4a-ext.ts: one `{ cmd: "s-next" }` per /s-next. */
	settle: string;
}

/** The lab of `c` for one surface (`name` is its folder under the probe root). */
export function failLab(name: string, c: Case, opts: { extension?: boolean } = {}): FailLab {
	const lab = makeLab(name, {
		extension: false,
		config: {
			startup: { setupWizard: false },
			modelRoles: { default: STRICT },
			retry: { fallbackChains: { default: [] } },
			task: { perCallModel: "off" },
		},
	});
	const module = opts.extension === false ? null : MODULE[c];
	if (module) fs.symlinkSync(module, path.join(lab.agent, "extensions", "simul-spheres.ts"));
	fs.symlinkSync(path.join(import.meta.dir, "settle-4a-ext.ts"), path.join(lab.agent, "extensions", "aa-settle.ts"));
	const H = lab.home;
	const work = `${H}/@work/proj`;
	write(`${work}/README.md`, "probe\n");
	write(`${H}/@work/.agents/skills/fail-probe-skill/SKILL.md`, "---\nname: fail-probe-skill\ndescription: Probe skill. Use for nothing.\n---\n\n# x\n");
	write(
		lab.spheresFile,
		`${JSON.stringify(
			{
				version: 2,
				owner: "tools",
				spheres: [{ name: "work", projects_folder: `${H}/@work`,  settings: SETTINGS, deny: [...["nocursor"], "work-remove"] }],
				lists: { nocursor: { items: ["provider:cursor"] }, "work-remove": { items: ["skill:never-there"] } },
			},
			null,
			2,
		)}\n`,
	);
	const settle = path.join(lab.dir, "settle.jsonl");
	const env: Record<string, string> = { SETTLE_4A_OUT: settle, SIMUL_SPHERES_OBSERVE_IDS: Object.keys(SETTINGS).join(",") };
	if (c === "d") env.SIMUL_SPHERES_TEST_FAULT = "after-all-writes";
	return { lab, case: c, work, env, settle };
}

/** truncateToWidth of omp (pi-tui render-utils) for ASCII text: `n` columns, the last one `…` when cut. */
const cut = (s: string, n: number) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);
/** The error text of each case, as the loader gives it (extensibility/extensions/loader.ts). */
const ERROR: Record<Exclude<Case, "a">, string> = {
	// Bun's error names the package and the importer (the realpath of the linked file, with omp's `?mtime=` tag);
	// the cut at 100 columns falls inside the importer's path on this machine (asserted below).
	b: `Failed to load extension: Cannot find package '@oh-my-pi/pi-coding-agent' imported from ${fs.realpathSync(path.join(import.meta.dir, "fail-import.ts"))}`,
	c: "Failed to load extension: simul-spheres 4b2b probe: the factory throws before it registers anything",
	d: "Failed to load extension: simul-spheres: test fault after every write",
};
if (ERROR.b.length < 100) throw new Error("the importer's path is too short for a predictable cut; the line of (b) needs the mtime tag");
/** omp's line for a lab (extensibility/extensions/load-errors.ts): the link's path shortened and cut at 80, the error cut at 100. */
export function loadLine(F: FailLab, c: Exclude<Case, "a">): string {
	const link = path.join(F.lab.agent, "extensions", "simul-spheres.ts");
	const home = os.homedir();
	const shown = link.startsWith(`${home}/`) ? `~${link.slice(home.length)}` : link;
	return `Failed to load extension ${cut(shown, 80)}: ${cut(ERROR[c], 100)}`;
}
