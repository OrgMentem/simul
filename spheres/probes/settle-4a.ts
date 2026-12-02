#!/usr/bin/env bun
// Brief 4A settle step: where a report of 30 lines stays readable, which surface puts its text in the next
// provider request, what a command over RPC sends, and what a command handler can read in a main session.
// The probe extension probes/settle-4a-ext.ts registers one command per surface; simul-spheres runs beside it
// with an spheres file, so the tree exists. One ordinary prompt in each part, on anthropic/claude-haiku-4-5; the
// commands themselves call no model. Exits 1 on a failed check. Writes $P/settle-4a-report.md.
//   bun probes/settle-4a.ts [rpc] [tui]
import * as fs from "node:fs";
import * as path from "node:path";
import { lines, makeLab, plain, ROOT, rpc, screen, tui, write } from "./lab.ts";

const MODEL = "anthropic/claude-haiku-4-5";
const COLS = 200, ROWS = 60;
const only = process.argv.slice(2);
const out: string[] = [];
const failures: string[] = [];
const say = (s = "") => (out.push(s), console.log(s));
const check = (name: string, ok: boolean, detail: string) => {
	say(`- ${ok ? "PASS" : "FAIL"} ${name}: ${detail}`);
	if (!ok) failures.push(name);
};

const lab = makeLab("settle-4a", { config: { startup: { setupWizard: false }, modelRoles: { default: MODEL }, retry: { fallbackChains: { default: [] } } } });
const H = lab.home;
const WORK = `${H}/@work/proj`;
write(`${WORK}/README.md`, "work\n");
fs.symlinkSync(path.join(import.meta.dir, "settle-4a-ext.ts"), path.join(lab.agent, "extensions", "aa-settle.ts"));
fs.mkdirSync(path.dirname(lab.spheresFile), { recursive: true });
fs.writeFileSync(lab.spheresFile, JSON.stringify({ version: 2, owner: "tools", spheres: [{ name: "work", projects_folder: WORK, allow: ["luna"] }], lists: { luna: { restricted: true, items: ["model:*/gpt-6-luna"] } } }, null, 2));
const OUT = path.join(lab.dir, "settle.jsonl");
const MARKS = ["MARKINFO", "MARKWARN", "MARKMSG", "MARKEDIT", "MARKBIG"];
const env = { SETTLE_4A_OUT: OUT, SIMUL_SPHERES_MARKERS: MARKS.join(",") };
const OK = "Reply with the single word OK. Do not call any tool.";
type Rec = Record<string, any>;
const reset = () => {
	for (const f of [lab.observe, lab.requests, lab.trace, OUT]) fs.rmSync(f, { force: true });
};
const has30 = (ls: string[], mark: string) => Array.from({ length: 30 }, (_, i) => `${mark} line ${String(i + 1).padStart(2, "0")} of 30`).every(l => ls.some(x => x.includes(l)));

say(`# simul-spheres brief-4A settle probe (${new Date().toISOString()}, ${Bun.spawnSync(["omp", "--version"]).stdout.toString().trim()})`);
say(`Lab $P/settle-4a under ${ROOT}; start folder @work/proj (sphere work, allow luna); model ${MODEL}.`);

if (!only.length || only.includes("rpc")) {
	say("\n## Over RPC");
	reset();
	const commands = ["s-read", "s-info", "s-warn", "s-big", "s-msg"];
	const listed = (s: { responses: Rec }) => commands.every(c => (s.responses.cmds?.data?.commands ?? []).some((x: Rec) => x.name === c));
	const r = await rpc(lab, WORK, [{ id: "cmds", type: "get_available_commands" }], {
		env,
		stages: [
			// A command is sent only after get_available_commands lists it: an unknown one is a prompt to a model.
			{ after: listed, commands: commands.map(c => ({ id: c, type: "prompt", message: `/${c}` })) },
			{ after: s => commands.every(c => s.responses[c]), commands: [{ id: "ok", type: "prompt", message: OK }] },
		],
		until: () => lines(lab.requests).some(q => q.agent?.kind === "main"),
		timeoutMs: 120_000,
		settleMs: 3000,
	});
	const recs = lines(OUT);
	const reqs = lines(lab.requests);
	const read = recs.find(x => x.cmd === "s-read");
	const okAt = Number((r.responses.ok as Rec | undefined)?._at ?? Number.POSITIVE_INFINITY);
	const lastCmd = Math.max(...recs.map(x => x.at));
	const notes = (r.frames as Rec[]).filter(f => f.type === "extension_ui_request" && f.method === "notify");
	const one = (mark: string) => notes.filter(f => String(f.message).includes(mark));
	check("get_available_commands lists each command before it is sent", listed({ responses: r.responses as Rec }), JSON.stringify(((r.responses.cmds as Rec)?.data?.commands ?? []).map((x: Rec) => x.name).filter((n: string) => n.startsWith("s-"))));
	check("each command ran in the main session", commands.every(c => recs.some(x => x.cmd === c && x.agent?.kind === "main")), recs.map(x => `${x.cmd}:${x.agent?.kind}`).join(", "));
	check("no provider request until the ordinary prompt", reqs.every(q => q.at > lastCmd) && reqs.filter(q => q.at < okAt).length === 0, `requests: ${reqs.map(q => `${q.agent?.kind}@+${q.at - lastCmd}ms`).join(", ")}`);
	check("a notify of 30 lines arrives as one frame, whole", one("MARKINFO").length === 1 && has30(String(one("MARKINFO")[0]?.message).split("\n"), "MARKINFO"), `${one("MARKINFO").length} frame(s); notifyType ${one("MARKINFO")[0]?.notifyType}`);
	check("a warning notify arrives as one frame, with its type", one("MARKWARN").length === 1 && one("MARKWARN")[0].notifyType === "warning", `${one("MARKWARN").length} frame(s)`);
	check("a notify of 2 MiB arrives as one notify (protocol 2 chunks it)", one("MARKBIG").length === 1 && String(one("MARKBIG")[0].message).length === Number(recs.find(x => x.cmd === "s-big")?.chars), `${one("MARKBIG").length} notify, ${String(one("MARKBIG")[0]?.message ?? "").length} chars`);
	const main = reqs.filter(q => q.agent?.kind === "main");
	check("the ordinary prompt made a provider request on the lab model", main.length > 0 && main.every(q => q.model === MODEL), main.map(q => q.model).join(", "));
	say(`- markers in the payload of the first request after the commands: ${JSON.stringify(main[0]?.markers)} (${main[0]?.payloadChars} chars)`);
	check("a notify (info, warning, 2 MiB) does not enter the next request", main.length > 0 && main.every(q => !q.markers.MARKINFO && !q.markers.MARKWARN && !q.markers.MARKBIG), JSON.stringify(main.map(q => q.markers)));
	say(`- fact: a custom message (sendMessage, display true, no turn) enters the next request: ${main.some(q => q.markers.MARKMSG)}`);
	check("the handler reads the tree and the pool with one call of ctx.models.list()", Boolean(read?.tree) && Bun.deepEquals(read.tree.allow, ["luna"]) && read.models > 0, read ? `hasUI ${read.hasUI}, mode ${read.mode}, model ${read.model}, startup ${JSON.stringify(read.startup)}, tree allow ${JSON.stringify(read.tree?.allow)} sessions ${JSON.stringify(read.tree?.sessions)}, rule.restricted ${JSON.stringify(read.tree?.rule?.restricted)}, ${read.models} models of ${read.providers} providers in ${read.listMs} ms` : "no record");
}

if (!only.length || only.includes("tui")) {
	say("\n## In the TUI (an ANSI terminal under script, " + `${COLS}x${ROWS})`);
	reset();
	const started = () => lines(lab.observe).some(x => x.agent?.kind === "main");
	const count = (t: string, s: string) => t.split(s).length - 1;
	const ran = (cmd: string) => lines(OUT).some(x => x.cmd === cmd);
	const nexts = () => lines(OUT).filter(x => x.cmd === "s-next").length;
	/** The terminal after each step, kept when the next step goes out. */
	const frames: Record<string, string[]> = {};
	const file = () => fs.readdirSync(lab.dir).filter(f => f.endsWith(".typescript")).map(f => path.join(lab.dir, f)).sort().at(-1)!;
	const snap = (label: string) => (frames[label] = screen(fs.readFileSync(file(), "utf8"), COLS, ROWS));
	const settled = (fn: () => boolean) => {
		let since = 0;
		return () => {
			if (!fn()) return (since = 0), false;
			since ||= Date.now();
			return Date.now() - since > 1500;
		};
	};
	const steps = [
		{ label: "info", after: settled(() => started()), keys: "/s-info\r" },
		{ label: "next1", after: settled(() => ran("s-info")), keys: "/s-next\r" },
		{ label: "warn", after: settled(() => nexts() === 1), keys: "/s-warn\r" },
		{ label: "next2", after: settled(() => ran("s-warn")), keys: "/s-next\r" },
		{ label: "msg", after: settled(() => nexts() === 2), keys: "/s-msg\r" },
		{ label: "next3", after: settled(() => ran("s-msg")), keys: "/s-next\r" },
		{ label: "edit", after: settled(() => nexts() === 3), keys: "/s-edit\r" },
		{ label: "esc", after: settled(() => count(plain(fs.readFileSync(file(), "utf8")), "MARKEDIT line 30") > 0), keys: "\x1b" },
		{ label: "prompt", after: settled(() => ran("s-edit")), keys: `${OK}\r` },
	].map(st => ({ ...st, after: (t: string) => st.after(t) && (snap(`before ${st.label}`), true) }));
	const r = await tui(lab, WORK, steps, { args: ["--no-session"], env, cols: COLS, rows: ROWS, timeoutMs: 180_000, until: () => lines(lab.requests).some(q => q.agent?.kind === "main") && /\bOK\b/.test(plain(fs.readFileSync(file(), "utf8")).split("Reply with the single word").at(-1) ?? ""), settleMs: 3000 });
	const final = screen(r.raw, COLS, ROWS);
	const recs = lines(OUT);
	const reqs = lines(lab.requests);
	say(`- steps sent: ${r.sent.map(s => s.label).join(", ")}; output ${r.raw.length} bytes in ${path.basename(file())}`);
	check("every step went out", r.sent.length === steps.length, `${r.sent.length} of ${steps.length}`);
	check("no provider request before the ordinary prompt", reqs.every(q => q.at > (r.sent.find(s => s.label === "prompt")?.at ?? 0)), reqs.map(q => q.model).join(", ") || "none");
	check("info notify: all 30 lines on screen after the command", has30(frames["before next1"] ?? [], "MARKINFO"), "");
	say(`- fact: info notify, then one more info notice (/s-next): the 30 lines stay: ${has30(frames["before warn"] ?? [], "MARKINFO")}`);
	check("warning notify: all 30 lines on screen after the command", has30(frames["before next2"] ?? [], "MARKWARN"), "");
	// The decision rests on this one: the chosen surface stays readable after the next notice.
	check("warning notify, then one more info notice: the 30 lines stay", has30(frames["before msg"] ?? [], "MARKWARN"), "");
	say(`- fact: custom message, then one more info notice: the 30 lines stay: ${has30(frames["before edit"] ?? [], "MARKMSG")}`);
	say(`- fact: editor dialog: the 30 lines on screen while it is open: ${has30(frames["before esc"] ?? [], "MARKEDIT")}; after Esc: ${has30(frames["before prompt"] ?? [], "MARKEDIT")}; closed by ${recs.find(x => x.cmd === "s-edit")?.closed}`);
	// omp's row renderer scrolls its transcript inside the screen (delete and insert lines), so a line that
	// leaves the screen does not go to the terminal's scrollback: the final screen shows only the end.
	say(`- fact: lines in the terminal's scrollback at the end: ${final.length - ROWS}`);
	const main = reqs.filter(q => q.agent?.kind === "main");
	check("the ordinary prompt made a provider request on the lab model", main.length > 0 && main.every(q => q.model === MODEL), main.map(q => q.model).join(", "));
	say(`- markers in the payload of the request: ${JSON.stringify(main[0]?.markers)}`);
	check("a notify (info, warning) and the editor dialog do not enter the next request", main.length > 0 && main.every(q => !q.markers.MARKINFO && !q.markers.MARKWARN && !q.markers.MARKEDIT), JSON.stringify(main.map(q => q.markers)));
	fs.writeFileSync(path.join(lab.dir, "tui-final.txt"), final.join("\n"));
	fs.writeFileSync(path.join(lab.dir, "tui-frames.json"), JSON.stringify(frames, null, 1));
}

say(failures.length ? `\nFAILED (${failures.length}):\n${failures.map(f => `- ${f}`).join("\n")}` : "\nALL CHECKS PASS");
fs.writeFileSync(path.join(ROOT, "settle-4a-report.md"), `${out.join("\n")}\n`);
process.exit(failures.length ? 1 : 0);
