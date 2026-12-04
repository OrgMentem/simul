#!/usr/bin/env bun
// Brief 4B1 settle (dev/spheres/design-history.md "See the policy outside a session (brief 4B1)" §1): what one `simul why`
// launch does besides the report, in the lab. No prompt to a model: the command sends only
// get_available_commands and `/why --json`, and every check of that reads the observer's provider records.
//   bun probes/settle-4b1.ts
// - the processes below the command while it runs (ps, every 100 ms) and the MCP servers it started (markers);
// - the files it writes in the lab (agent folder, XDG folders, omp's config root, the start folder);
// - the time from the start to the exit, 5 runs;
// - the report with the command's flags (`--no-session --no-lsp`) equals `/why --json` of a plain RPC session
//   (`--no-session` only), after the fields that differ by run are removed.
// Exits 1 on a failed check. The time with a copy of the user's roles: `bun probes/real-roles.ts`.
import * as fs from "node:fs";
import * as path from "node:path";
import { stop, track } from "../src/procs.ts";
import { lines, makeLab, mcp, ompEnv, reset, ROOT, rpc, write } from "./lab.ts";

const REPO = path.resolve(import.meta.dir, "..");
const lab = makeLab("settle-4b1", { config: { modelRoles: { default: "openai-codex/gpt-6-luna", task: "anthropic/claude-haiku-4-5" }, retry: { fallbackChains: { default: ["anthropic/claude-haiku-4-5"] } } } });
const H = lab.home;
const WORK = `${H}/@work/proj`;
write(`${WORK}/README.md`, "x\n");
mcp(lab, `${H}/@work/.agents`, "bundle-mcp");
// A server of the person's own config (the user-level mcp.json of the agent folder).
const script = path.join(lab.dir, "mcp-marker.sh");
write(path.join(lab.agent, "mcp.json"), `${JSON.stringify({ mcpServers: { "config-mcp": { command: script, args: ["config-mcp"] } } }, null, 2)}\n`);
write(lab.spheresFile, `${JSON.stringify({ version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: `${H}/@work`, allow: ["g"] }], lists: { g: { restricted: true, items: ["model:*/gpt-6-luna"] } } }, null, 2)}\n`);

const failures: string[] = [];
const check = (name: string, ok: boolean, detail: string) => {
	console.log(`- ${ok ? "PASS" : "FAIL"} ${name}: ${detail}`);
	if (!ok) failures.push(name);
};

/** Every file under `dir` with its size and mtime. */
function files(dir: string, out = new Map<string, string>()): Map<string, string> {
	for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
		const p = path.join(dir, e.name);
		if (e.isDirectory()) files(p, out);
		else if (e.isFile()) {
			const st = fs.statSync(p);
			out.set(p, `${st.size}:${st.mtimeMs}`);
		}
	}
	return out;
}

/** One `bin/simul why` run with the lab env; the processes seen below it while it ran. */
async function why(args: string[]): Promise<{ code: number; stdout: string; stderr: string; ms: number; procs: string[] }> {
	const t0 = Date.now();
	const p = Bun.spawn([path.join(REPO, "..", "bin", "simul"), "why", ...args], { cwd: WORK, env: ompEnv(lab), stdout: "pipe", stderr: "pipe" });
	track(p.pid);
	const seen = new Set<string>();
	const poll = setInterval(() => {
		const rows = Bun.spawnSync(["ps", "-A", "-o", "pid=,ppid=,command="], { stdout: "pipe" }).stdout.toString().split("\n");
		const kids = new Map<number, [number, string][]>();
		for (const l of rows) {
			const m = /^\s*(\d+)\s+(\d+)\s+(.*)$/.exec(l);
			if (m) kids.set(Number(m[2]), [...(kids.get(Number(m[2])) ?? []), [Number(m[1]), m[3]]]);
		}
		const q = [p.pid];
		while (q.length) for (const [pid, cmd] of kids.get(q.shift()!) ?? []) (seen.add(cmd.replaceAll(ROOT, "$P").slice(0, 160)), q.push(pid));
	}, 100);
	const [stdout, stderr] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text()]);
	const code = await p.exited;
	clearInterval(poll);
	await stop(p.pid);
	return { code, stdout, stderr, ms: Date.now() - t0, procs: [...seen] };
}

reset(lab);
const before = new Map([...files(lab.dir)].filter(([f]) => !f.startsWith(lab.home) || f.startsWith(WORK)));
const first = await why(["--json"]);
const after = files(lab.dir);
const changed = [...after].filter(([f, v]) => before.get(f) !== v && f !== lab.trace && f !== lab.observe && f !== lab.markers && f !== lab.requests).map(([f]) => f.replace(lab.dir, "$LAB"));
const markers = fs.existsSync(lab.markers) ? fs.readFileSync(lab.markers, "utf8").split("\n").filter(Boolean) : [];
console.log(`## One launch (exit ${first.code}, ${first.ms} ms)`);
console.log(`- processes below the command:\n    ${first.procs.join("\n    ")}`);
console.log(`- MCP servers started: ${markers.join(", ") || "none"}`);
console.log(`- files written or changed in the lab (without the lab's own records):\n    ${changed.join("\n    ") || "none"}`);
check("the command exits 0 with a JSON report", first.code === 0 && JSON.parse(first.stdout).version === 2, `exit ${first.code}; stderr ${JSON.stringify(first.stderr.slice(0, 300))}`);
check("no provider request", lines(lab.requests).length === 0, `${lines(lab.requests).length} requests`);

const times: number[] = [first.ms];
for (let i = 0; i < 4; i++) {
	const r = await why(["--json"]);
	times.push(r.ms);
	check(`timing run ${i + 2} exits 0`, r.code === 0, `exit ${r.code}`);
}
check("no provider request in all runs", lines(lab.requests).length === 0, `${lines(lab.requests).length} requests`);
console.log(`\n## Time (lab config, 5 runs): ${times.join(", ")} ms; max ${Math.max(...times)} ms`);

// The same report from a plain RPC session (no --no-lsp), asked as the command asks it: get_available_models first, so
// omp's model refresh has ended and both reports count a final list (dev/spheres/design-history.md "A model list that grows" §9).
const plain = await rpc(lab, WORK, [{ id: "cmds", type: "get_available_commands" }], {
	stages: [
		{ after: s => ((s.responses.cmds as any)?.data?.commands ?? []).some((c: any) => c.name === "why"), commands: [{ id: "models", type: "get_available_models" }] },
		{ after: s => Boolean(s.responses.models), commands: [{ id: "why", type: "prompt", message: "/why --json" }] },
	],
	done: s => s.frames.some(f => f.type === "prompt_result" && f.id === "why"),
	settleMs: 0,
	timeoutMs: 60_000,
});
const f = plain.frames.find(x => x.type === "extension_ui_request" && String(x.message).startsWith("{"));
const report = f ? JSON.parse(String(f.message)) : null;
check("the plain RPC session ends at its prompt_result", !plain.timedOut && !plain.eof, `timedOut ${plain.timedOut}`);
const a = JSON.parse(first.stdout);
check("the report with --no-lsp equals the report of a plain RPC session", Bun.deepEquals(a, report), `${JSON.stringify(a).length} and ${JSON.stringify(report).length} bytes`);
console.log(failures.length ? `\nFAILED: ${failures.join("; ")}` : "\nALL CHECKS PASS");
process.exit(failures.length ? 1 : 0);
