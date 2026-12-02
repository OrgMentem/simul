#!/usr/bin/env bun
// Brief 4B2b settle step (dev/agent-areas/design-history.md "When the extension did not load" §1): what omp shows in each case where the
// extension is not in force, over RPC (stderr) and in a TUI launch (the screen), on launch 1 and launch 2 of the
// same scratch agent folder. Prints what it saw; no checks (probes/fail.ts checks). No provider request: no prompt
// is sent, and the TUI gets `/s-next` only (a command of probes/settle-4a-ext.ts).
//   bun probes/settle-4b2b.ts [a b c d]
import * as fs from "node:fs";
import { CASES, type Case, failLab, TITLES } from "./fail-lab.ts";
import { lines, ROOT, rpc, screen, tui } from "./lab.ts";

const COLS = 240, ROWS = 60;
const NEXT = "settle-4a MARKNEXT one more status";
const only = process.argv.slice(2);
const short = (s: string) => s.replaceAll(`/private${ROOT}`, "$P").replaceAll(ROOT, "$P");

for (const c of CASES.filter(x => !only.length || only.includes(x)) as Case[]) {
	console.log(`\n## ${TITLES[c]}`);
	const R = failLab(`settle-4b2b-${c}-rpc`, c);
	for (const n of [1, 2]) {
		const r = await rpc(R.lab, R.work, [{ id: "cmds", type: "get_available_commands" }], { env: R.env, timeoutMs: 60_000 });
		const cmds = (((r.responses.cmds as Record<string, any> | undefined)?.data?.commands ?? []) as Record<string, any>[]);
		console.log(`- rpc launch ${n}: ready ${r.ready}; why listed ${JSON.stringify(cmds.filter(x => x.name === "why").map(x => ({ source: x.source, description: x.description })))}`);
		console.log(`  stderr: ${JSON.stringify(short(r.stderr))}`);
	}
	console.log(`  trace: ${short(JSON.stringify(lines(R.lab.trace).map(t => ({ role: t.role, status: t.status, wrote: t.wrote, undone: t.undone, error: t.error }))))}`);
	const T = failLab(`settle-4b2b-${c}-tui`, c);
	for (const n of [1, 2]) {
		fs.rmSync(T.settle, { force: true });
		const file = () => `${T.lab.dir}/tui-${n}.typescript`;
		const raw = () => (fs.existsSync(file()) ? fs.readFileSync(file(), "utf8") : "");
		const started = () => lines(T.lab.observe).filter(x => x.agent?.kind === "main" && !x.event).length >= n;
		const quiet = (fn: () => boolean) => {
			let since = 0, last = -1;
			return () => {
				const size = raw().length;
				if (!fn()) return (since = 0), false;
				if (!since || size !== last) return (since = Date.now()), (last = size), false;
				return Date.now() - since > 1500;
			};
		};
		// Each screen is taken in the predicate that ends its wait: the first before `/s-next` goes out.
		let before: string[] = [];
		let after: string[] = [];
		const startedQuiet = quiet(started);
		const nextQuiet = quiet(() => lines(T.settle).some(x => x.cmd === "s-next") && raw().includes(NEXT));
		const r = await tui(T.lab, T.work, [{ label: "s-next", after: () => startedQuiet() && ((before = screen(raw(), COLS, ROWS)), true), keys: "/s-next\r" }], {
			args: ["--no-session"],
			env: T.env,
			cols: COLS,
			rows: ROWS,
			timeoutMs: 60_000,
			until: () => nextQuiet() && ((after = screen(raw(), COLS, ROWS)), true),
			stop: text => /^\s*Error: /m.test(text),
			settleMs: 300,
		});
		const pick = (s: string[]) => s.filter(l => /Failed to load|Warning|agent-areas|MARKNEXT|Error/.test(l)).map(l => short(l.trimEnd()));
		console.log(`- tui launch ${n}: sent ${r.sent.map(s => s.label).join(",") || "none"}; ${r.raw.length} bytes`);
		console.log(`  before /s-next: ${JSON.stringify(pick(before))}`);
		console.log(`  after /s-next: ${JSON.stringify(pick(after))}`);
	}
}
