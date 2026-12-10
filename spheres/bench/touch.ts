#!/usr/bin/env bun
// Benchmark of the touch engine: 1,000 tool calls through toolPaths → classify → transition against a
// file with 50 spheres on a real folder tree under /tmp (realpath and the worktree walk hit
// the disk as they will in a session). Prints the time per call.
// Then the same calls through `touch()` of a tree (brief 3B2a follow-up): a tree with an allow, and an idle
// tree (no allow in force, every deny in force), which returns before any path is extracted.
//   bun bench/touch.ts [calls]
import * as fs from "node:fs";
import * as path from "node:path";
import { canonicalSpheresFile, classify, spheresFileFrom, startState, toolPaths, touch, transition, type Tree } from "../src/index.ts";

const calls = Number(process.argv[2] ?? 1000);
const root = fs.mkdtempSync("/tmp/ad-bench-");
const home = path.join(root, "home");
const spheres = Array.from({ length: 50 }, (_, i) => {
	const group = ["@dev", "@research", "@pim", "@clients", "@oss"][i % 5];
	const folder = path.join(home, group, `p${i}`);
	fs.mkdirSync(path.join(folder, "src", "lib"), { recursive: true });
	fs.writeFileSync(path.join(folder, "src", "lib", "a.ts"), "");
	return { name: `d${i}`, projects_folder: folder, ...(i % 3 === 0 ? { allow: ["training"] } : {}), ...(i % 7 === 0 ? { deny: ["student"] } : {}) };
});
for (const g of ["@dev", "@research", "@pim", "@clients", "@oss"]) spheres.push({ name: g.slice(1), projects_folder: path.join(home, g) });
fs.mkdirSync(path.join(home, "private"), { recursive: true });
const spheresFile = canonicalSpheresFile(spheresFileFrom({
	version: 2,
	spheres,
	lists: { training: { restricted: true, items: ["model:x/*"] }, student: { items: ["provider:x"] } },
}, home));
// A schema drift drops every allow and deny as an unknown list and times the wrong scenario: fail loudly.
if (!spheresFile.present || spheresFile.problems.length) throw new Error(`bench spheres file: ${JSON.stringify(spheresFile.problems)}`);
const denied = spheresFile.spheres.filter(d => d.deny.includes("student")).length, allowed = spheresFile.spheres.filter(d => d.allow.includes("training")).length;
if (!denied || !allowed) throw new Error("bench spheres file: no sphere keeps its allow or its deny");
const ctx = { spheresFile, home, bundles: [], taskCopies: null };
const env = { home, exists: (p: string) => fs.existsSync(p) };
const cwd = path.join(home, "@dev", "p0");

// A mix of the calls a session makes; most stay in the start folder.
const inputs: [string, unknown][] = [
	["read", { path: "src/lib/a.ts:1-40" }],
	["read", { path: path.join(home, "@research/p1/src/lib/a.ts") }],
	["grep", { pattern: "x", path: "src" }],
	["glob", { path: "src/**/*.ts" }],
	["edit", { path: "src/lib/a.ts", paths: ["src/lib/a.ts"] }],
	["bash", { command: `rg foo ${path.join(home, "@pim/p2")} 2>/dev/null && cat ~/private/x` }],
	["find", { query: "q", grep_keywords: [], path: path.join(home, "@dev") }],
	["mcp__fs_read", { args: { file: path.join(home, "@oss/p4/src/lib/a.ts") } }],
	["write", { path: "src/new.ts", content: "x" }],
	["read", { path: "local://notes.md" }],
];

// Warm the realpath and module caches once, then time.
for (const [tool, input] of inputs) classify(toolPaths(tool, input, cwd, env), ctx);
let state = startState(["training"], []);
const times: number[] = [];
let touched = 0;
const t0 = performance.now();
for (let i = 0; i < calls; i++) {
	const [tool, input] = inputs[i % inputs.length];
	const t = performance.now();
	const classes = classify(toolPaths(tool, input, cwd, env), ctx);
	const r = transition(state, classes, Date.now());
	times.push(performance.now() - t);
	touched += classes.length;
	if (i % inputs.length === inputs.length - 1) state = startState(["training"], []); // a fresh tree per round
	else state = r.state;
}
const total = performance.now() - t0;
times.sort((a, b) => a - b);
const q = (f: number) => times[Math.min(times.length - 1, Math.floor(f * times.length))].toFixed(3);
console.log(`calls ${calls}, spheres ${spheresFile.present ? spheresFile.spheres.length : 0}, classes ${touched}`);
console.log(`per call: mean ${(total / calls).toFixed(3)} ms, p50 ${q(0.5)} ms, p99 ${q(0.99)} ms, max ${q(1)} ms`);

/** A tree with no session and a replace that writes nothing: the cost of touch() itself. */
function tree(allow: string[], deny: string[]): Tree {
	const plan = { writes: [], warnings: [], disabledProviders: [], restricted: [], allowed: [], denied: [] };
	return {
		state: startState(allow, deny), rule: plan, broken: null, replace: () => plan, check: () => plan, roles: null, listSize: null, checkedSize: null,
		name: m => ({ plain: `${m.provider}/${m.id}`, routed: `${m.provider}/${m.id}` }),
		classContext: ctx, home, sessions: new Map(), queue: Promise.resolve(), queueMs: 20000, pending: new Set(),
		setModelMs: 5000, spawnMs: 20000, trace: () => {},
	};
}
for (const [label, make] of [["tree with an allow", () => tree(["training"], [])], ["idle tree (no allow, every deny in force)", () => tree([], ["student"])]] as const) {
	let t = make();
	const ts: number[] = [];
	for (let i = 0; i < calls; i++) {
		const [tool, input] = inputs[i % inputs.length];
		const t0 = performance.now();
		const d = await touch(t, tool, input, cwd);
		if (d?.block) throw new Error(`blocked: ${d.reason}`);
		ts.push(performance.now() - t0);
		t = make(); // a fresh tree per call: a tree with an allow becomes idle after its first touches here
	}
	ts.sort((a, b) => a - b);
	const mean = ts.reduce((a, b) => a + b, 0) / ts.length;
	console.log(`touch(), ${label}: mean ${mean.toFixed(4)} ms, p50 ${ts[Math.floor(ts.length / 2)].toFixed(4)} ms, p99 ${ts[Math.floor(0.99 * ts.length)].toFixed(4)} ms`);
}
fs.rmSync(root, { recursive: true, force: true });
