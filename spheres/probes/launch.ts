#!/usr/bin/env bun
// A lab launch for a person's look in a real terminal (dev/spheres/design-history.md "The lines that stay" §5 and "When the extension did
// not load" §6). Lab support, not a product feature: it installs nothing and writes only under /tmp/simul-spheres-probe.
//   bun probes/launch.ts touch|a|b|c|d
// Makes the lab of the case and prints the path of a shell script that starts its omp in the terminal that runs
// the script, the text to type, and what must be on the screen. The script applies the first two steps of ompEnv
// (probes/lab.ts) to the terminal's own environment: it removes the parent omp and spheres settings and sets
// the lab variables. It does not call launchEnv, on purpose: this launch runs in a pane, so it keeps every other
// variable of that terminal (Tern's TERM_PROGRAM reaches omp and starts its native surface, which a person looks at).
import * as fs from "node:fs";
import * as path from "node:path";
import { SCRATCH_ENV_VAR } from "../src/scratch-env.ts";
import { CASES as FAIL_CASES, failLab, loadLine, STRICT, TITLES } from "./fail-lab.ts";
import { ALLOWED, linesLab, STRICT as LINES_STRICT } from "./lines-lab.ts";

const q = (s: string) => `'${s.replaceAll("'", "'\\''")}'`;

/** A script that starts `omp args` in `cwd` with the lab variables `env` over the terminal's own environment. */
function script(file: string, cwd: string, env: Record<string, string>, args: string[]): void {
	const body = [
		"#!/bin/sh",
		"# Made by simul-spheres probes/launch.ts: one omp launch in a scratch lab under /tmp/simul-spheres-probe.",
		`for v in $(env | sed -nE 's/${SCRATCH_ENV_VAR.source.slice(0, -1)}=.*/\\1/p'); do unset "$v"; done`,
		...Object.entries(env).map(([k, v]) => `export ${k}=${q(v)}`),
		`cd ${q(cwd)} || exit 1`,
		`exec omp ${args.map(q).join(" ")}`,
		"",
	].join("\n");
	fs.writeFileSync(file, body, { mode: 0o755 });
}

const CASES: Record<string, () => void> = {
	touch: () => {
		const L = linesLab("launch-touch");
		const file = path.join(L.lab.dir, "launch.sh");
		script(file, L.work, { ...L.lab.env, ...L.env }, ["--no-session", "--auto-approve"]);
		console.log(`script: ${file}`);
		console.log(`1. run it in a terminal: sh ${file}`);
		console.log(`2. type: ${L.prompt}`);
		console.log(`   then on the screen, as a warning (the ANSI TUI labels it "Warning: "; Tern's surface shows a warning row):`);
		console.log(`   simul-spheres: read ${fs.realpathSync(L.secret)} (in secret): dropped allow luna; Main ${ALLOWED} → ${LINES_STRICT}`);
		console.log("3. type: /s-next");
		console.log("   then on the screen: settle-4a MARKNEXT one more status (an info notice), and the line of step 2 is still there");
		console.log("4. quit omp (ctrl+c twice, or /exit). The lab stays in the lab folder; the next run of this command makes it again.");
	},
	// Brief 4B2b: the four cases where the extension is not in force (probes/fail-lab.ts).
	...Object.fromEntries(
		FAIL_CASES.map(c => [
			c,
			() => {
				const F = failLab(`launch-${c}`, c);
				// As in probes/fail.ts: the model answers a typed /why in one sentence, with no tool, and omp makes no title request.
				fs.writeFileSync(path.join(F.lab.agent, "APPEND_SYSTEM.md"), "Reply to every message with one short sentence. Do not call any tool.\n");
				const file = path.join(F.lab.dir, "launch.sh");
				script(file, F.work, { ...F.lab.env, ...F.env, PI_NO_TITLE: "1" }, ["--no-session"]);
				console.log(`case ${TITLES[c]}`);
				console.log(`script: ${file}`);
				console.log(`1. run it in a terminal: sh ${file}`);
				if (c === "a") console.log("   then on the screen: no line about simul-spheres and no \"Failed to load extension\"");
				else {
					console.log(`   then on the screen, before you type, as a warning (the ANSI TUI labels it "Warning: "; Tern's surface shows a warning row):`);
					console.log(`   ${loadLine(F, c)}`);
				}
				console.log("2. type: /s-next");
				console.log(`   then on the screen: settle-4a MARKNEXT one more status (an info notice)${c === "a" ? "" : ", and the warning of step 1 is still there"}`);
				console.log(`3. type: /why`);
				console.log(`   then: an answer from the model ${STRICT} (one provider request), and no report "simul-spheres /why: …": with no extension, /why is a prompt`);
				console.log("4. quit omp (ctrl+c twice, or /exit). The lab stays in the lab folder; the next run of this command makes it again.");
			},
		]),
	),
};

const name = process.argv[2] ?? "";
if (!Object.hasOwn(CASES, name)) {
	console.error(`usage: bun probes/launch.ts <case>; cases: ${Object.keys(CASES).join(", ")}`);
	process.exit(2);
}
CASES[name]();
