#!/usr/bin/env bun
// Mutation check of the probes: for nine guards of probes/touch.ts (the touch commit, also through the parent
// of a child in p45 (brief 4B1 follow-up), the spawn check, the start
// switch, the role write, the correction, the three guards of the amended touch rule of brief 3B2a, and an
// unreadable path) and four of probes/why.ts (brief 4A: the surface of /why, its registration with no spheres file, the
// kept policy writes, the pool) and one of probes/why-cli.ts (brief 4B1: the launch keeps SIMUL_SPHERES), change the guard, run `bun <probe> <session>`, and require that it exits non-zero
// with the named check failed; then restore the file. Brief 4B2a: the kind of the line at a touch (probes/touch.ts p1 and
// p45, probes/lines.ts) and of the line of a corrected model (p1); a mutation with `checks` must fail exactly those
// checks of its run and no other. Brief 4B2b: the guards of probes/fail.ts (simul why prints omp's load line; the
// undo of case (d)), of `simul doctor` (the bundle's extension module) and of probes/oracle.ts (the wildcard
// chain entry). `args` replaces the session as the probe's arguments; `expect` lists texts that the output must hold
// instead of a named check (for an output that is not a PASS/FAIL list). Brief 4C1: four guards of probes/grow.ts (the plan
// of a grown list runs, the wait covers a refresh that has not started, the start does not wait, /why reads the refresh
// state). Brief 4C2B: one guard of the product for each kind of check of probes/run.ts (scripts/mutate-probes-4c2b.ts).
// Each run makes model calls (each probe names its two model strings), except the doctor, oracle and grow runs and the
// run.ts runs other than the child's.
// Every change is made in a copy of the repo under /tmp (scripts/copy.ts); the repo itself is never written.
//   bun scripts/mutate-probes.ts [name...]
import * as fs from "node:fs";
import * as path from "node:path";
import { ROOT as PROBE_ROOT } from "../probes/lab.ts";
import { repoCopy, runIn } from "./copy.ts";
import { RUN_MUTATIONS } from "./mutate-probes-4c2b.ts";

// `--check`: only check that each mutation's code occurs exactly once in the repo; no copy, no test run.
const CHECK = process.argv.includes("--check");
const ROOT = CHECK ? path.resolve(import.meta.dir, "..") : repoCopy();

// The checks of probes/grow.ts that the brief-4C1 mutations fail.
const GROW_COLD = [
	"after the refresh, one job in the queue rewrote g1, g2 and g3 to anthropic/claude-haiku-4-5, each with an empty chain",
	"after it, omp resolves no role, no chain and no advisor to a model that *zai-glm-* matches (@role, resolveRoleChain over the role's pool and the chat pool, the advisor pick)",
];
const GROW_WHY_COLD = "/why after the refresh: not loading; *zai-glm-* counts mistral/zai-glm-latest; the writes show g1, g2 and g3 before and now";
const GROW_LINE_TUI = "the line is in the terminal and names the rewritten roles";
const GROW_WHY_TUI = "/why after the refresh: not loading; the writes show g1, g2 and g3 before and now";
const GROW_LOADING = "/why during the refresh says that the list is loading, in the JSON and in the text, and counts fewer models for the pattern";

const MUTATIONS = [
	{ name: "the touch switches each session on a refused model", file: "src/tree.ts", from: "if (!cur || modelAllowed(t.name(cur), plan)) continue;", to: "continue;", session: "p1", check: "1. the next provider request runs on the strict model string" },
	{ name: "the touch switches a parent that waits for its child", file: "src/tree.ts", from: "if (!cur || modelAllowed(t.name(cur), plan)) continue;", to: "continue;", session: "p45", check: "5. the first parent request with a new last input item after the child's read result runs on the strict model string" },
	{ name: "a spawn checks every resolved pattern", file: "src/tree.ts", from: "const ok = resolved.filter(x => modelAllowed(t.name(x.m), t.rule));", to: "const ok = resolved;", session: "p4a", check: "4a (agent named, per-call model): the spawn check replaces the dropped model string" },
	{ name: "startup must not switch a blocked model", file: "src/tree.ts", from: "t.trace(\"start\", { replaceMs });\n\t\tawait entry.filterTools?.();", to: "t.trace(\"start\", { replaceMs });\n\t\tawait entry.filterTools?.();\n\t\tawait fix(t, entry);", session: "p0", check: "0. the model held at start is switched at session_start, before the first request" },
	{ name: "a role that reaches a blocked model is written", file: "src/plan.ts", from: "if (input.roles.reach(role, live).every(allowedByPatterns)) continue;", to: "continue;", session: "p0", check: "0. no role and no chain names the restricted model after the start" },
	{ name: "a path in no sphere changes nothing", file: "src/touch.ts", from: "return { ...none, kind: \"unchanged\", unchanged: \"no sphere\", anchors };", to: "return { ...none, kind: \"inSphere\", unchanged: null, anchors };", session: "pnn", check: "a. a read of a file in no sphere: the next provider request runs on openai-codex/gpt-6-luna" },
	{ name: "a path that does not exist changes nothing", file: "src/touch.ts", from: "\tif (!found.exists) return { ...none, kind: \"unchanged\", unchanged: \"missing\", anchors: [found.path] };\n", to: "", session: "pnn", check: "d. a read of a path that does not exist, in an sphere with no allow: the next provider request runs on openai-codex/gpt-6-luna" },
	{ name: "a path in an sphere with no allow removes the allow", file: "src/touch.ts", from: "const keep = new Set(c.kind === \"inSphere\" ? c.allow : c.kind === \"projectDeny\" ? allow : []);", to: "const keep = new Set(c.kind === \"inSphere\" ? (c.allow.length ? c.allow : allow) : c.kind === \"projectDeny\" ? allow : []);", session: "p1", check: "1. one commit drops the allow and blocks the model in every role and chain" },
	{ name: "a path that exists and does not resolve takes its deepest ancestor that resolves", file: "src/anchors.ts", from: "\t\t} catch {\n\t\t\tconst parent = path.dirname(cur);", to: "\t\t} catch (e) {\n\t\t\tif (tail.length === 0 && fs.existsSync(cur)) throw e;\n\t\t\tconst parent = path.dirname(cur);", session: "pnn", check: "h. a shell command with 2>/dev/stderr: the call is not blocked" },
	{ name: "the report is a warning notice", file: "extension/simul-spheres.ts", from: "ctx.ui.notify(big ?? message, big ? \"error\" : \"warning\");", to: "pi.sendMessage({ customType: \"simul-spheres\", content: big ?? message, display: true }, { triggerTurn: false });", script: "probes/why.ts", session: "tui", check: "the next provider request does not hold the report's marker" },
	{ name: "/why is registered also with no spheres file", file: "extension/simul-spheres.ts", from: "if (role === \"main\") registerWhy(", to: "if (role === \"main\" && fs.existsSync(files().spheresFile)) registerWhy(", script: "probes/why.ts", session: "nofile", check: "with no spheres file, get_available_commands lists why" },
	{ name: "/why reads the kept policy writes", file: "extension/simul-spheres.ts", from: "written: x.written(),", to: "written: [],", script: "probes/why.ts", session: "rpc", check: "after the touch: the pattern is not allowed and allows no model; the touch with its time and path, the dropped allow, the added deny with its sphere, the role write with the value before, the model now" },
	{ name: "/why counts over the session's pool", file: "extension/simul-spheres.ts", from: "const pool = ctx.models.list().map(modelName);", to: "const pool: { plain: string; routed: string }[] = [];", script: "probes/why.ts", session: "rpc", check: "/why --models: each pattern's count and list equal get_available_models filtered by the pattern" },
	{ name: "the launch keeps SIMUL_SPHERES", file: "src/why-cli.ts", from: "if (v !== undefined && !TERMINAL_VAR.test(k)) out[k] = v;", to: "if (v !== undefined && !TERMINAL_VAR.test(k) && k !== \"SIMUL_SPHERES\") out[k] = v;", script: "probes/why-cli.ts", session: "none", check: "exit 0, no sphere and no allow" },
	// Brief 4B2a: the lines that stay (dev/spheres/design-history.md "The lines that stay").
	...[
		{ session: "p1", checks: ["1. the line is a warning"] },
		{ session: "p45", checks: ["5. the line is a warning"] },
		{ script: "probes/lines.ts", session: "tui", checks: ["after the read: the line is on the screen as a warning", "after one more status notice: the line is still on the screen, and that notice is below it"] },
	].map(x => ({ name: `the line at a touch is a warning (${x.session})`, file: "src/tree.ts", from: "${switched ? `; ${switched}` : \"\"}`, \"warning\"));", to: "${switched ? `; ${switched}` : \"\"}`, \"info\"));", check: x.checks[0], ...x })),
	{ name: "the line of a corrected model is a warning", file: "src/tree.ts", from: "quiet(() => entry.notify(line, \"warning\"));", to: "quiet(() => entry.notify(line, ok ? \"info\" : \"warning\"));", session: "p1", check: "6. the line is a warning", checks: ["6. the line is a warning"] },
	// Brief 4B2b: when the extension did not load (dev/spheres/design-history.md "When the extension did not load").
	{ name: "simul why prints omp's load line", file: "src/why-cli.ts", from: "\t\tfor (const line of r.stderr.split(\"\\n\")) if (line.includes(\"Failed to load extension\")) o.err(line.replace(/\\x1b\\[[0-9;]*m/g, \"\"));\n", to: "", script: "probes/fail.ts", session: "c_rpc", args: ["c", "rpc"], check: "launch 3: simul why exits 1, prints nothing on stdout, and its stderr is omp's load line, then the fixed line", checks: ["launch 3: simul why exits 1, prints nothing on stdout, and its stderr is omp's load line, then the fixed line", "launch 4: simul why exits 1, prints nothing on stdout, and its stderr is omp's load line, then the fixed line"] },
	{ name: "a failed start undoes every write", file: "extension/simul-spheres.ts", from: "try { undo(); } catch (undoError) {", to: "try { if (false) undo(); } catch (undoError) {", script: "probes/fail.ts", session: "d_rpc", args: ["d", "rpc"], check: "launch 1: every setting of the wrote list equals its value with no extension file (value, provenance, runtime override)", checks: ["launch 1: every setting of the wrote list equals its value with no extension file (value, provenance, runtime override)", "launch 2: every setting of the wrote list equals its value with no extension file (value, provenance, runtime override)"] },
	{ name: "doctor requires the bundle's extension module", file: "extension/simul-spheres.ts", from: "modules = await bind(pi, modules, cwd, message => {", to: "modules = await bind(pi, [], cwd, message => {", script: "../bin/simul", session: "doctor", args: ["doctor", "--tmp", path.join(PROBE_ROOT, "doctor")], check: "", expect: ["launch 1: skill yes, mcp yes, module no", "launch 2: skill yes, mcp yes, module no", "FAIL: the extension did not attach on both launches"] },
	{ name: "the oracle checks the wildcard chain entry", file: "extension/roles.ts", from: "const { provider, idPrefix } = parseRetryFallbackWildcard(selector, p => modelRegistry.hasProvider(p));", to: "const { provider, idPrefix } = { ...parseRetryFallbackWildcard(selector, p => modelRegistry.hasProvider(p)), idPrefix: \"moved\" };", script: "probes/oracle.ts", session: "all", args: [], check: "", expect: ["- FAIL the wildcard entry that reaches a denied model leaves the default chain:", "\nFAILED (1):"] },
	// Brief 4C1: a model list that grows (dev/spheres/design-history.md "A model list that grows"). Every session of probes/grow.ts (only `later` makes model calls).
	{
		name: "the plan runs again when omp's first refresh ends", file: "extension/simul-spheres.ts",
		from: "\t\t\twatchRefresh(t, signal => ctx.modelRegistry.awaitInitialBackgroundRefresh(signal), ac.signal);\n", to: "",
		script: "probes/grow.ts", session: "all", args: [], check: "after the refresh, one job in the queue rewrote g1, g2 and g3 to anthropic/claude-haiku-4-5, each with an empty chain",
		checks: [...GROW_COLD, "one warning line names the rewritten roles", GROW_WHY_COLD, "after the refresh, one check and no second write", ...GROW_COLD, GROW_LINE_TUI, GROW_WHY_TUI, "before the later change: only the check of the first refresh, none at the first prompt (the same count)"],
	},
	{
		name: "the wait covers a refresh that has not started yet", file: "extension/simul-spheres.ts",
		from: "ctx.modelRegistry.awaitInitialBackgroundRefresh(signal), ac.signal);", to: "ctx.modelRegistry.awaitBackgroundRefresh(), ac.signal);",
		script: "probes/grow.ts", session: "all", args: [], check: "after the refresh, one job in the queue rewrote g1, g2 and g3 to anthropic/claude-haiku-4-5, each with an empty chain",
		checks: [...GROW_COLD, GROW_LINE_TUI, GROW_WHY_TUI],
	},
	{
		name: "the start does not wait for omp's refresh", file: "extension/simul-spheres.ts",
		from: "\t\t\twatchRefresh(t,", to: "\t\t\tawait ctx.modelRegistry.awaitInitialBackgroundRefresh();\n\t\t\twatchRefresh(t,",
		script: "probes/grow.ts", session: "cold", check: "simul-spheres' session_start returned before the refresh ended: the start does not wait for discovery",
		checks: ["simul-spheres' session_start returned before the refresh ended: the start does not wait for discovery", GROW_LOADING],
	},
	{
		name: "/why reads omp's refresh state", file: "extension/simul-spheres.ts",
		from: "const listLoading = ctx.modelRegistry.isBackgroundRefreshPending();", to: "const listLoading = false;",
		script: "probes/grow.ts", session: "cold", check: GROW_LOADING, checks: [GROW_LOADING],
	},
	// Brief 4C1 follow-up: simul why counts a final list; a later refresh seen at a prompt.
	// omp runs RPC commands in order and answers get_available_models after its refresh, so the guard is the command itself.
	{
		name: "simul why asks for omp's model list", file: "src/why-cli.ts",
		from: "commands: [{ id: \"models\", type: \"get_available_models\" }]", to: "commands: [{ id: \"models\", type: \"get_state\" }]",
		script: "probes/why-cli.ts", session: "same", check: "the command's report counts a final list, also on a cold model cache: listLoading false",
		checks: ["the command's report counts a final list, also on a cold model cache: listLoading false", "exit 0 and the JSON report equals the session's /why --json (nothing removed)"],
	},
	{
		name: "a prompt checks a changed count of the list", file: "extension/simul-spheres.ts",
		from: "\t\t\trecount(t);\n", to: "",
		script: "probes/grow.ts", session: "later", check: "the prompt after the later change runs one check that rewrites g4 to anthropic/claude-haiku-4-5, before its first provider request",
		checks: ["the prompt after the later change runs one check that rewrites g4 to anthropic/claude-haiku-4-5, before its first provider request", "one warning line names g4", "after it, omp resolves no role, no chain and no advisor to a model that *zai-glm-* matches"],
	},
	// Brief 4C2B: one guard of the product for each kind of check of probes/run.ts.
	...RUN_MUTATIONS.map(({ kind: _, ...m }) => ({ ...m, script: "probes/run.ts", session: "all", check: m.checks[0] })),
];

const only = process.argv.slice(2).filter(a => a !== "--check");
const unknown = only.filter(n => !MUTATIONS.some(m => m.name === n));
if (unknown.length) {
	console.error(`no mutation named: ${unknown.map(n => JSON.stringify(n)).join(", ")}; nothing run`);
	if (!CHECK) fs.rmSync(path.dirname(ROOT), { recursive: true, force: true });
	process.exit(2);
}
let bad = 0;
for (const m of MUTATIONS.filter(x => !only.length || only.includes(x.name))) {
	const file = path.join(ROOT, m.file);
	const original = fs.readFileSync(file, "utf8");
	if (original.split(m.from).length !== 2) {
		console.log(`✗ ${m.name}: the code to change does not occur exactly once in ${m.file}`);
		bad++;
		continue;
	}
	if (CHECK) continue;
	let code: number | null;
	let text: string;
	try {
		fs.writeFileSync(file, original.replace(m.from, () => m.to));
		({ code, text } = await runIn(ROOT, ["bun", "script" in m ? m.script : "probes/touch.ts", ...("args" in m ? m.args : [m.session])]));
	} finally {
		fs.writeFileSync(file, original);
	}
	// The FAILED list at the end: "- <session>: <check>".
	const failed = [...(text.split("\nFAILED (").at(1) ?? "").matchAll(/^- \w+: (.+)$/gm)].map(x => x[1]);
	const ok = code !== 0 && ("expect" in m ? m.expect.every(x => text.includes(x)) : text.includes(`- FAIL ${m.check}:`) && (!("checks" in m) || JSON.stringify([...failed].sort()) === JSON.stringify([...m.checks].sort())));
	if (!ok) bad++;
	console.log(`${ok ? "✓" : "✗"} ${m.name}: exit ${code}; failed checks: ${failed.join(" | ") || "none"}${/premise not met/.test(text) ? " (a premise was not met in some attempt)" : ""}`);
}
if (CHECK) {
	console.log(bad ? `${bad} mutation(s) out of date` : "every mutation's code occurs once");
	process.exit(bad ? 1 : 0);
}
console.log(bad ? `${bad} guard(s) not caught by the probes` : "every guard is caught by its probe");
fs.rmSync(path.dirname(ROOT), { recursive: true, force: true });
process.exit(bad ? 1 : 0);
