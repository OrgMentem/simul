#!/usr/bin/env bun
// Brief 4B2a TUI probe (dev/spheres/design-history.md "The lines that stay" §4): the line at a touch is on the screen of an ANSI TUI as a
// warning, and stays there after one more status notice. One TUI launch in the lab $P/lines (probes/lines-lab.ts):
// type the prompt that reads the secret file; when the turn has ended and the screen has settled, take the
// screen; type /s-next (one info notify of probes/settle-4a-ext.ts); when it ran, its text is on the screen and
// the screen has settled, take the screen again.
// Premises come from records that do not depend on the guard (the probe extension's tool and agent_end records,
// the observer's provider requests, the settle extension's record). A session whose premise is missing runs
// again, at most 3 times, then fails. Each check is printed PASS or FAIL; the script exits 1 on any failure.
// Model strings: openai-codex/gpt-6-luna (before the read) and anthropic/claude-haiku-4-5. Writes $P/lines-report.md.
//   bun probes/lines.ts
import * as fs from "node:fs";
import * as path from "node:path";
import { lines, ROOT, screen, tui } from "./lab.ts";
import { ALLOWED, linesLab, SECRET_TEXT, STRICT } from "./lines-lab.ts";

const ATTEMPTS = 3;
const COLS = 240, ROWS = 60;
/** The text of /s-next's info notify (probes/settle-4a-ext.ts). */
const NEXT = "settle-4a MARKNEXT one more status";
const out: string[] = [];
const failures: string[] = [];
const say = (s = "") => (out.push(s), console.log(s));
const short = (s: string) => s.replaceAll(`/private${ROOT}`, "$P").replaceAll(ROOT, "$P");
const byModel: Record<string, number> = {};
type Rec = Record<string, any>;
interface Check {
	name: string;
	ok: boolean;
	detail: string;
}

/** True once `fn` has held for 1.5 s without a break, and the terminal output has not grown in that time. */
function settled(fn: () => boolean, size: () => number): () => boolean {
	let since = 0, last = -1;
	return () => {
		const n = size();
		if (!fn()) return (since = 0), false;
		if (!since || n !== last) return (since = Date.now()), (last = n), false;
		return Date.now() - since > 1500;
	};
}

async function once(): Promise<{ missing: string[]; checks: Check[]; notes: string[] }> {
	const L = linesLab("lines");
	const { lab } = L;
	const file = () => fs.readdirSync(lab.dir).filter(f => f.endsWith(".typescript")).map(f => path.join(lab.dir, f)).sort().at(-1);
	const raw = () => {
		const f = file();
		return f ? fs.readFileSync(f, "utf8") : "";
	};
	const size = () => raw().length;
	const recs = () => lines(L.tools);
	const started = () => lines(lab.observe).some(x => x.agent?.kind === "main" && !x.event);
	const ended = () => recs().some(x => x.ev === "end" && x.agent?.kind === "main");
	const nextRan = () => lines(L.settle).some(x => x.cmd === "s-next");
	let afterRead: string[] = [];
	let afterNext: string[] = [];
	const turnDone = settled(ended, size);
	const nextDone = settled(() => nextRan() && raw().includes(NEXT), size);
	const r = await tui(lab, L.work, [
		{ label: "prompt", after: settled(started, size), keys: `${L.prompt}\r` },
		{ label: "s-next", after: () => turnDone() && ((afterRead = screen(raw(), COLS, ROWS)), true), keys: "/s-next\r" },
	], {
		args: ["--no-session", "--auto-approve"],
		env: L.env,
		cols: COLS,
		rows: ROWS,
		timeoutMs: 180_000,
		until: () => nextDone() && ((afterNext = screen(raw(), COLS, ROWS)), true),
		settleMs: 500,
	});
	const reqs = lines(lab.requests);
	for (const q of reqs) byModel[q.model] = (byModel[q.model] ?? 0) + 1;
	const main = reqs.filter(q => q.agent?.kind === "main");
	const call = recs().find(x => x.ev === "tool" && x.tool === "read" && x.agent?.kind === "main" && String(x.path).includes("secret.txt"));
	const result = recs().find(x => x.ev === "result" && x.tool === "read" && x.agent?.kind === "main" && String(x.path).includes("secret.txt"));
	const missing: string[] = [];
	if (r.sent.length !== 2) missing.push(`steps sent: ${r.sent.map(s => s.label).join(", ") || "none"}`);
	if (!call) missing.push("Main did not call read on secret.txt");
	if (call && !main.some(q => q.at < call.at && q.model === ALLOWED)) missing.push(`no provider request on ${ALLOWED} before the read`);
	if (call && !result) missing.push("the read gave no result");
	if (!nextRan()) missing.push("/s-next did not run");
	if (!afterNext.length) missing.push("the screen after /s-next was never taken (its text never settled on the screen)");
	if (missing.length) return { missing, checks: [], notes: [] };

	const commits = lines(lab.trace).filter(t => t.role === "tree" && t.event === "commit");
	const c = commits[0];
	const ch = c?.changes?.[0];
	// The text the extension makes for this commit (src/tree.ts touch), from the trace record, not from the screen.
	const want = ch ? `Warning: simul-spheres: read ${ch.path} (in ${ch.spheres.join(", ")}): dropped allow ${ch.dropped.join(", ")}; Main ${ALLOWED} → ${STRICT}` : "(no commit)";
	const bare = want.slice("Warning: ".length);
	const row = (screenLines: string[], s: string) => screenLines.findIndex(l => l.includes(s));
	const later = result ? main.filter(q => q.at > result.at) : [];
	const seen = main.filter(q => q.markers?.[SECRET_TEXT] === true);
	const commitAt = Number(c?.at ?? Number.NaN);
	return {
		missing,
		notes: [
			`terminal ${COLS}x${ROWS}; output ${r.raw.length} bytes in ${path.basename(file() ?? "?")}`,
			`provider requests (Main): ${main.map(q => q.model).join(" → ")}`,
			`fact: the line's text without the label: on the screen after the read ${row(afterRead, bare) >= 0}, after /s-next ${row(afterNext, bare) >= 0}`,
		],
		checks: [
			{ name: "one commit drops luna and moves Main to the strict model", ok: commits.length === 1 && Bun.deepEquals(ch?.dropped, ["luna"]) && Bun.deepEquals(c.moves, [{ id: "Main", from: ALLOWED, to: STRICT }]), detail: JSON.stringify(commits.map(x => ({ changes: x.changes, moves: x.moves }))) },
			{ name: "after the read: the line is on the screen as a warning", ok: Boolean(ch) && row(afterRead, want) >= 0, detail: `want ${JSON.stringify(want)}; screen lines with simul-spheres: ${JSON.stringify(afterRead.filter(l => l.includes("simul-spheres")))}` },
			{ name: "after one more status notice: the line is still on the screen, and that notice is below it", ok: Boolean(ch) && row(afterNext, want) >= 0 && row(afterNext, NEXT) > row(afterNext, want), detail: `line at row ${row(afterNext, want)}, the notice at row ${row(afterNext, NEXT)}; screen lines with simul-spheres or MARKNEXT: ${JSON.stringify(afterNext.filter(l => l.includes("simul-spheres") || l.includes("MARKNEXT")))}` },
			{ name: "the first Main request after the read result runs on the strict model", ok: later[0]?.model === STRICT, detail: later.map(q => q.model).join(", ") || "none" },
			// A request whose payload was taken before the touch (omp's title fork, an ephemeral side turn forked from the
			// first reply, dev/spheres/design-history.md "The lines that stay" §4) may still go out on the earlier model; it cannot hold the file.
			{ name: "every Main request that holds the secret file's content runs on the strict model, and one does", ok: seen.length > 0 && seen.every(q => q.model === STRICT), detail: main.map(q => `${q.model} ${q.markers?.[SECRET_TEXT] ? "holds" : "does not hold"} the content, at ${q.at - commitAt} ms from the commit`).join("; ") },
		],
	};
}

say(`# simul-spheres brief-4B2a TUI probe: the line at a touch stays (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Lab $P/lines under ${ROOT}; start folder @work/proj (allow luna allows */gpt-6-luna); @secret/secret.txt in sphere secret (no allow). Models: ${ALLOWED} (config default), ${STRICT} (default chain).`);
for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
	const o = await once();
	if (o.missing.length) {
		say(`- attempt ${attempt}: premise not met: ${o.missing.join("; ")}`);
		if (attempt === ATTEMPTS) failures.push(`tui: premise not met after ${ATTEMPTS} attempts: ${o.missing.join("; ")}`);
		continue;
	}
	if (attempt > 1) say(`- attempt ${attempt}: premises hold`);
	for (const n of o.notes) say(`- ${short(n)}`);
	for (const c of o.checks) {
		say(`- ${c.ok ? "PASS" : "FAIL"} ${c.name}: ${short(c.detail)}`);
		if (!c.ok) failures.push(`tui: ${c.name}`);
	}
	break;
}
say(`\n## Model calls\n- provider requests by model string: ${JSON.stringify(byModel)}`);
const strays = Object.keys(byModel).filter(k => k !== STRICT && k !== ALLOWED);
if (strays.length) failures.push(`a provider request on another model string: ${strays.join(", ")}`);
say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "lines-report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
