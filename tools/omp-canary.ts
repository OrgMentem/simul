#!/usr/bin/env bun
// The omp canary (dev/notes/omp-canary.md). Simul depends on omp behaviour that
// omp's extension API does not promise: which events a /handoff or /compact
// gives, how /btw keeps its topics, which inputs reach the conversation, the
// error string omp writes for an interrupt. This script
// runs a real omp (haiku: 10 to 20 cents) in a pseudo-terminal with Simul's
// extension from this checkout, drives it with keys, and checks each fact
// through the extension's feed (omp/FEED.md §4.11-4.14) and omp's session
// file, never through omp's screen. The screen only goes into the evidence of
// a failed check.
//
// Every file it writes is under one fresh folder in /tmp (the feed, the
// sessions, the config overlay, the screen log), which goes at the end, also
// on a failure or a signal. omp itself still writes its usual agent-folder
// state (logs, prompt history) like any omp run.

import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

// A JSON object from the feed or a session file; every field is checked where it is read.
type Row = { readonly [key: string]: unknown };
const obj = (x: unknown): Row | undefined => (typeof x === "object" && x !== null && !Array.isArray(x) ? x as Row : undefined);

const ROOT = path.resolve(import.meta.dir, "..");
const EXTENSION = path.join(ROOT, "omp", "simul-feed.ts");
const WRITER = "tern-radar-feed";
// No single wait of a scenario runs longer than this.
const WAIT_MAX_MS = 120_000;
const FINAL_RUN: Record<string, true> = { done: true, cancelled: true, failed: true, not_started: true };
const ended = (run: Row) => Object.hasOwn(FINAL_RUN, String(run.state));

const HELP = `Usage: bun tools/omp-canary.ts [options]

Runs a real omp in a pseudo-terminal with Simul's extension (omp/simul-feed.ts
of this checkout) and checks the omp behaviour that Simul depends on and that
omp's extension API does not promise. Prints PASS or FAIL with evidence for
each check and exits 1 on any FAIL. See dev/notes/omp-canary.md.

Options:
  --omp PATH     the omp to check (default: omp on PATH)
  --model NAME   the model of its turns (default: haiku)
  --only LIST    run only these scenarios: comma-separated numbers 1-6, 8, 9
                 (default: all)
  --keep         keep the temporary folder (feed, sessions, screen log) and
                 print its path
  -h, --help     show this help

Scenarios:
  1  /handoff after ~25K tokens of history: the feed's compaction run goes
     running -> done with method handoff; a second /handoff -> not_started
  2  /compact soft: its compaction run ends done
  3  /btw why?: the side run starts with a topic; the topic file is in
     <session>/btw-history/
  4  a plain prompt and /nosuchcmd: each receipt is taken via "message"
  5  composer: empty true at idle, false while text waits without Enter
  6  Esc mid-turn: the last assistant message has stopReason "aborted" and
     the errorMessage of lib/omp_words.luau USER_INTERRUPT
  7  (moved to tools/omp-canary-screen/run) omp 19.5.1's text form has no
     cancel: Esc hands its keys to the composer, and a second Esc stops the
     turn, which ends the ask with "Ask input was cancelled". Only the
     card that omp draws in Tern has the Cancel that gives ASK_CANCELLED.
  8  omp/simul-feed.ts and omp/questions.ts have no session_before_compact
     handler (no omp run)
  9  omp/turns.ts's copies OMP_USER_INTERRUPT and ASK_CANCELLED equal
     lib/omp_words.luau USER_INTERRUPT and ASK_CANCELLED (no omp run)

A scenario that finds omp busy (a turn, an open ask) presses Esc twice, and
restarts omp in the same session folder when that does not make it idle,
so one failed scenario does not fail the next ones.

Each wait has its own limit of at most 120 s. The omp runs with all TERN_*
variables removed, SIMUL_FEED_DIR and --session-dir in the temporary folder,
and --no-extensions --no-skills --no-rules --no-context-files --no-title
--no-lsp --only-mcp=none --tools read.`;

function usage(message: string): never {
	console.error(`omp-canary: ${message}\n\n${HELP}`);
	process.exit(2);
}

const SCENARIOS = new Set([1, 2, 3, 4, 5, 6, 8, 9]);
const opts = { omp: "omp", model: "haiku", only: null as Set<number> | null, keep: false };
{
	const argv = process.argv.slice(2);
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i];
		const eq = arg.startsWith("--") ? arg.indexOf("=") : -1;
		const flag = eq < 0 ? arg : arg.slice(0, eq);
		const value = () => (eq < 0 ? argv[++i] : arg.slice(eq + 1)) ?? usage(`${flag} needs a value`);
		switch (flag) {
			case "-h":
			case "--help":
				console.log(HELP);
				process.exit(0);
			case "--omp": opts.omp = value(); break;
			case "--model": opts.model = value(); break;
			case "--keep": opts.keep = true; break;
			case "--only": {
				const list = value().split(",").map(s => Number(s.trim()));
				if (list.some(n => !SCENARIOS.has(n))) usage("--only takes the numbers 1-6, 8 and 9");
				opts.only = new Set(list);
				break;
			}
			default: usage(`unknown option ${arg}`);
		}
	}
}
const OMP = opts.omp.includes("/") ? path.resolve(opts.omp) : Bun.which(opts.omp);
if (OMP === null || !fs.existsSync(OMP)) usage(`no omp at ${opts.omp}`);
const wants = (n: number) => opts.only === null || opts.only.has(n);

// The strings Simul matches, read from its Luau source (lib/omp_words.luau,
// `OmpWords.<NAME> = "<text>"`) so the canary follows Simul when they change.
const OMP_WORDS = "lib/omp_words.luau";
function ompWord(name: string): string | null {
	try {
		const m = fs.readFileSync(path.join(ROOT, OMP_WORDS), "utf8").match(new RegExp(`^OmpWords\\.${name}\\s*=\\s*"((?:[^"\\\\\\n]|\\\\.)*)"`, "m"));
		return m ? JSON.parse(`"${m[1]}"`) : null;
	} catch { return null; }
}
const USER_INTERRUPT = ompWord("USER_INTERRUPT");
const ASK_CANCELLED = ompWord("ASK_CANCELLED");

// The temporary folder: everything this script writes.
const TMP = fs.mkdtempSync(path.join(fs.realpathSync("/tmp"), "simul-omp-canary-"));
const FEED_DIR = path.join(TMP, "feed");
const SESSIONS = path.join(TMP, "sessions");
const WORK = path.join(TMP, "work");
const CONFIG = path.join(TMP, "config.yml");
const SCREEN_LOG = path.join(TMP, "screen.log");

// Results ---------------------------------------------------------------------

let passed = 0;
let failed = 0;
function report(id: string, name: string, ok: boolean, evidence: string) {
	if (ok) passed++;
	else failed++;
	console.log(`${ok ? "PASS" : "FAIL"} ${id} ${name}`);
	for (const line of evidence.split("\n")) console.log(`       ${line}`);
}

// Terminal output as text: escape sequences removed, carriage returns as line ends.
function plain(raw: string): string {
	return raw
		.replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, "")
		.replace(/\x1b[P_^X][\s\S]*?\x1b\\/g, "")
		.replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "")
		.replace(/\x1b[@-Z\\-_]|\x1b[()][0-9A-Za-z]/g, "")
		.replace(/\r\n?/g, "\n");
}

// omp in a pseudo-terminal ----------------------------------------------------

class Omp {
	readonly proc;
	raw = "";
	exited = false;
	readonly #decoder = new TextDecoder();

	constructor(args: string[], env: Record<string, string>) {
		this.proc = Bun.spawn([OMP!, ...args], {
			cwd: WORK,
			env,
			terminal: {
				cols: 160,
				rows: 48,
				data: (_terminal, data) => {
					this.raw = (this.raw + this.#decoder.decode(data, { stream: true })).slice(-400_000);
					fs.appendFileSync(SCREEN_LOG, data);
				},
			},
		});
		void this.proc.exited.then(() => { this.exited = true; });
	}

	write(keys: string) {
		if (!this.exited) this.proc.terminal?.write(keys);
	}

	// The last lines of the screen, for the evidence of a failed check.
	tail(lines = 12): string {
		const text = plain(this.raw.slice(-30_000)).split("\n").map(l => l.trimEnd()).filter(l => l.trim() !== "");
		return text.slice(-lines).map(l => `| ${l.slice(0, 150)}`).join("\n");
	}
}

let omp: Omp | null = null;
// omp's arguments and environment, for a restart (`recover`).
let launch: { args: string[]; env: Record<string, string> } | null = null;

// The process ids below `root`, deepest last.
function descendants(root: number): number[] {
	const ps = Bun.spawnSync(["ps", "-A", "-o", "pid=,ppid="]).stdout.toString();
	const children = new Map<number, number[]>();
	for (const line of ps.split("\n")) {
		const [pid, ppid] = line.trim().split(/\s+/).map(Number);
		if (!pid || !ppid) continue;
		children.set(ppid, [...(children.get(ppid) ?? []), pid]);
	}
	const out: number[] = [];
	for (let queue = [root]; queue.length;) {
		const next = children.get(queue.shift()!) ?? [];
		out.push(...next);
		queue.push(...next);
	}
	return out;
}

async function stopOmp() {
	if (omp === null) return;
	const proc = omp.proc;
	if (!omp.exited) {
		const pids = [proc.pid, ...descendants(proc.pid)];
		for (const pid of pids) try { process.kill(pid, "SIGTERM"); } catch {}
		await Promise.race([proc.exited, Bun.sleep(3000)]);
		for (const pid of pids) {
			try { process.kill(pid, 0); process.kill(pid, "SIGKILL"); } catch {}
		}
	}
	try { proc.terminal?.close(); } catch {}
}

// The feed ----------------------------------------------------------------------

// The newest valid feed file. A handoff can move omp to a new session: its
// file replaces the old one, so the name is looked up on every read.
function readFeed(): Row | null {
	let names: string[];
	try { names = fs.readdirSync(FEED_DIR); } catch { return null; }
	let best: Row | null = null;
	for (const name of names) {
		if (!name.endsWith(".json") || name.startsWith(".")) continue;
		try {
			const value = obj(JSON.parse(fs.readFileSync(path.join(FEED_DIR, name), "utf8")));
			if (value?.schema === 1 && value.writer === WRITER && typeof value.updated_at === "number"
				&& (best === null || value.updated_at > num(best.updated_at))) best = value;
		} catch { /* removed or rewritten between the listing and the read */ }
	}
	return best;
}

const nowS = () => Date.now() / 1000;
const num = (x: unknown) => (typeof x === "number" ? x : 0);

// Poll the feed until `probe` gives a value. On the limit: throw, or with `soft` return undefined.
async function until<T>(what: string, ms: number, probe: (f: Row) => T | undefined | null | false, soft?: false): Promise<T>;
async function until<T>(what: string, ms: number, probe: (f: Row) => T | undefined | null | false, soft: true): Promise<T | undefined>;
async function until<T>(what: string, ms: number, probe: (f: Row) => T | undefined | null | false, soft = false): Promise<T | undefined> {
	const limit = Math.min(ms, WAIT_MAX_MS);
	const end = Date.now() + limit;
	for (;;) {
		const f = readFeed();
		if (f !== null) {
			const value = probe(f);
			if (value) return value;
		}
		if (omp?.exited) throw new Error(`omp exited (code ${omp.proc.exitCode}) while waiting for ${what}`);
		if (Date.now() >= end) {
			if (soft) return undefined;
			throw new Error(`no ${what} within ${limit / 1000} s`);
		}
		await Bun.sleep(100);
	}
}

// What the feed and the screen show now, for a failed check.
function evidence(): string {
	const f = readFeed();
	const last = (list: unknown) => (Array.isArray(list) ? JSON.stringify(list.at(-1) ?? null) : String(list));
	const feed = f === null ? "feed: no valid file"
		: `feed: state ${f.state}, composer ${JSON.stringify(f.composer)}, wait ${JSON.stringify(f.wait)}, last send ${last(f.sends)}, `
			+ `last compaction ${last(f.compactions)}, last side run ${last(f.side_runs)}`;
	return omp === null ? feed : `${feed}\nscreen:\n${omp.tail()}`;
}

// omp's input fingerprint (FEED.md §4.11).
function fpOf(text: string): string {
	const t = text.trim();
	return `${Buffer.byteLength(t)}:${createHash("sha256").update(t).digest("hex").slice(0, 16)}`;
}

// The newest receipt or run of this input (oldest first in the feed).
function newest(list: unknown, fp: string, since: number): Row | undefined {
	if (!Array.isArray(list)) return undefined;
	let hit: Row | undefined;
	for (const item of list) {
		const row = obj(item);
		if (row?.fp === fp && num(row.at) >= since - 1) hit = row;
	}
	return hit;
}

// Type `text` and Enter; wait for its receipt. omp's slash-command menu can
// take the Enter to complete the name: the text then still waits in the
// composer, and one more Enter sends it.
async function submit(text: string): Promise<{ at: number; fp: string }> {
	const at = nowS();
	const fp = fpOf(text);
	omp!.write(text);
	await Bun.sleep(400);
	omp!.write("\r");
	for (let i = 0; i < 3; i++) {
		if (await until(`receipt of ${JSON.stringify(text)}`, 2000, f => newest(f.sends, fp, at), true)) return { at, fp };
		if (obj(readFeed()?.composer)?.empty === false) omp!.write("\r");
	}
	await until(`receipt of ${JSON.stringify(text)} in the feed's sends`, 5000, f => newest(f.sends, fp, at));
	return { at, fp };
}

// omp idle for 1.5 s: no turn, compaction or retry.
const isIdle = (f: Row) => f.state === "idle" && f.compacting !== true && f.retrying !== true
	&& !(num(obj(f.run)?.started_at) > num(obj(f.run)?.ended_at)) && nowS() - num(f.state_since) >= 1.5 && f;
function idle(what: string, ms = WAIT_MAX_MS): Promise<Row> {
	return until(`idle omp (${what})`, ms, isIdle);
}

// A fresh omp in the same session folder; resolves once its feed is written.
async function restartOmp() {
	await stopOmp();
	const at = nowS();
	omp = new Omp(launch!.args, launch!.env);
	await until("the feed of the restarted omp", 60_000, f => num(f.updated_at) >= at && f);
}

// omp left busy by an earlier scenario (a turn, an open ask): Esc twice (an
// ask form hands its keys to the composer, the second Esc stops the turn),
// else a restart.
async function recover(what: string): Promise<Row> {
	console.log(`       note: omp is not idle ${what}; pressing Esc twice`);
	try {
		omp!.write("\x1b");
		await Bun.sleep(1000);
		omp!.write("\x1b");
		const f = await until(`idle omp after Esc (${what})`, 30_000, isIdle, true);
		if (f !== undefined) return f;
	} catch { /* omp exited: restart it */ }
	console.log("       note: still not idle; restarting omp in the same session folder");
	await restartOmp();
	return idle(`the restarted omp (${what})`, 60_000);
}

// Idle, with an empty composer (an interrupt or a refusal can leave text there).
async function clean(what: string) {
	let f: Row | undefined;
	try { f = await until(`idle omp (${what})`, 20_000, isIdle, true); } catch { /* omp exited */ }
	f ??= await recover(what);
	if (obj(f.composer)?.empty === false) {
		omp!.write("\x7f".repeat(800));
		await until("empty composer", 10_000, g => obj(g.composer)?.empty === true, true);
	}
}

// Messages of a session file, each with its time in epoch seconds (the
// message's `timestamp` in ms, else the entry's ISO `timestamp`).
function messages(file: unknown): { message: Row; at: number }[] {
	if (typeof file !== "string") return [];
	let text: string;
	try { text = fs.readFileSync(file, "utf8"); } catch { return []; }
	const out: { message: Row; at: number }[] = [];
	for (const line of text.split("\n")) {
		if (!line) continue;
		try {
			const entry = obj(JSON.parse(line));
			const message = obj(entry?.message);
			if (entry?.type !== "message" || message === undefined) continue;
			const ms = typeof message.timestamp === "number" ? message.timestamp
				: typeof entry.timestamp === "string" ? Date.parse(entry.timestamp) : NaN;
			out.push({ message, at: Number.isFinite(ms) ? ms / 1000 : 0 });
		} catch {}
	}
	return out;
}

// Wait until the compaction or side run of this input leaves `waiting`
// (`final`: reaches a final state), recording each state it showed.
async function follow(key: "compactions" | "side_runs", s: { at: number; fp: string }, ms: number, final: (row: Row) => boolean) {
	const seen: string[] = [];
	let last: Row | undefined;
	const row = await until(`${key} run`, ms, f => {
		const r = newest(f[key], s.fp, s.at);
		if (r === undefined) return undefined;
		last = r;
		if (seen.at(-1) !== r.state) seen.push(String(r.state));
		return final(r) && r;
	}, true);
	return { row, last, seen: seen.length ? seen.join(" -> ") : "none" };
}

// Scenarios ---------------------------------------------------------------------

let started = false;

async function scenario(n: number, title: string, checks: Record<string, string>, body: (check: (id: string, ok: boolean, evidence: string) => void) => Promise<void>) {
	if (n !== 0 && !wants(n)) return;
	console.log(`\n== ${n}. ${title}`);
	const open = new Map(Object.entries(checks));
	const check = (id: string, ok: boolean, text: string) => {
		const name = open.get(id)!;
		open.delete(id);
		report(id, name, ok, text);
	};
	if (n !== 0 && n !== 8 && n !== 9 && !started) {
		for (const [id, name] of open) report(id, name, false, "omp did not start (check 0)");
		return;
	}
	try {
		await body(check);
	} catch (err) {
		const why = err instanceof Error ? err.message : String(err);
		if (open.size === 0) console.log(`       note: ${why}`);
		for (const [id, name] of open) report(id, name, false, `${why}\n${evidence()}`);
		return;
	}
	for (const [id, name] of open) report(id, name, false, "not checked");
}

// About 60 KB of numbered word lines: two full reads give haiku ~25K tokens of history.
function bigFile(): string {
	const words = "amber basin cobalt delta ember fjord garnet harbor indigo juniper kestrel lagoon meadow nickel orchid pewter quartz russet sierra tundra umber violet willow xenon yarrow zephyr".split(" ");
	let seed = 7;
	const pick = () => words[(seed = (seed * 1103515245 + 12345) % 2147483648) % words.length];
	const lines: string[] = [];
	for (let i = 1; i <= 520; i++) lines.push(`${String(i).padStart(4, "0")} ${Array.from({ length: 16 }, pick).join(" ")}`);
	return `${lines.join("\n")}\n`;
}

const PLAIN = "Reply with only the word ok.";
const LONG = "Write an essay of at least 2000 words on the history of lighthouses. Do not use any tools.";
const READ_ONCE = "Use the read tool to read the whole file big.txt. Then reply with only the word done.";
const READ_TWICE = "Use the read tool to read the whole file big.txt, then read the whole file again with a second read call. "
	+ "Then reply with only the word done.";

async function build(prompt: string, what: string) {
	const s = await submit(prompt);
	await until(`${what}: prompt taken`, 60_000, f => newest(f.sends, s.fp, s.at)?.state === "taken");
	const f = await idle(what);
	console.log(`       history: context ${JSON.stringify(f.context ?? null)}`);
}

async function main() {
	console.log(`omp canary: ${OMP}\nextension: ${EXTENSION}\nfolder: ${TMP}`);

	await scenario(8, "speculation guard", { "8": "omp/simul-feed.ts and omp/questions.ts register no session_before_compact handler" }, async check => {
		// Any handler of that event turns off omp's speculative compaction for
		// the whole session (omp 19.5.1 session-maintenance.ts). The transpiler
		// drops comments, which name the event to warn against it.
		const transpiler = new Bun.Transpiler({ loader: "ts" });
		const sources = [EXTENSION, path.join(ROOT, "omp", "questions.ts")].map(file => fs.readFileSync(file, "utf8"));
		const hits = sources.flatMap(source => transpiler.transformSync(source).split("\n")).filter(line => line.includes("session_before_compact"));
		check("8", hits.length === 0, hits.length
			? `code names it:\n${hits.slice(0, 3).map(l => `| ${l.trim().slice(0, 150)}`).join("\n")}`
			: `no code names it (comments name it ${sources.join("\n").split("session_before_compact").length - 1} times)`);
	});

	await scenario(9, "TypeScript copies of omp's words", {
		"9a": `omp/turns.ts OMP_USER_INTERRUPT equals ${OMP_WORDS} USER_INTERRUPT`,
		"9b": `omp/turns.ts ASK_CANCELLED equals ${OMP_WORDS} ASK_CANCELLED`,
	}, async check => {
		// The extension cannot require the Luau file, so omp/turns.ts keeps its own copies.
		const source = fs.readFileSync(path.join(ROOT, "omp", "turns.ts"), "utf8");
		const copy = (name: string): string | null => {
			const m = source.match(new RegExp(`^export const ${name}\\s*=\\s*("(?:[^"\\\\\\n]|\\\\.)*")\\s*;`, "m"));
			return m ? JSON.parse(m[1]) : null;
		};
		for (const [id, name, word, value] of [
			["9a", "OMP_USER_INTERRUPT", "USER_INTERRUPT", USER_INTERRUPT],
			["9b", "ASK_CANCELLED", "ASK_CANCELLED", ASK_CANCELLED],
		] as const) {
			const ts = copy(name);
			check(id, ts !== null && value !== null && ts === value,
				`omp/turns.ts ${name} ${ts === null ? "(no const line)" : JSON.stringify(ts)}; ${OMP_WORDS} OmpWords.${word} ${value === null ? "(none)" : JSON.stringify(value)}`);
		}
	});

	if (![1, 2, 3, 4, 5, 6].some(wants)) return;

	fs.mkdirSync(FEED_DIR, { mode: 0o700 });
	fs.mkdirSync(SESSIONS);
	fs.mkdirSync(WORK);
	fs.writeFileSync(path.join(WORK, "big.txt"), bigFile());
	// memory and autolearn off: no recall, retain or capture turns. keepRecentTokens
	// 200: a compaction has history to work on. supersedeReads off: the second read
	// of big.txt stays in the context. idleEnabled off: no compaction of its own while
	// the canary waits. Spelling off: omp keeps the typed text as typed.
	fs.writeFileSync(CONFIG, [
		"memory:", '  backend: "off"',
		"autolearn:", "  enabled: false",
		"compaction:", "  keepRecentTokens: 200", "  supersedeReads: false", "  idleEnabled: false",
		"spelling:", "  autocorrect: false", "  typoDetection: false", '  autocomplete: "off"',
		"startup:", "  checkUpdate: false",
		"",
	].join("\n"));

	// No variable of the terminal or the omp this runs in: TERN_* name the caller's
	// panes and sockets, Tern's TERM_PROGRAM starts omp's native surface, PI_SESSION_*
	// and the tool call ids tie omp to the calling session.
	const env: Record<string, string> = {};
	for (const [k, v] of Object.entries(process.env)) {
		if (v === undefined) continue;
		if (/^(TERN_|SIMUL_|TERM_PROGRAM|KITTY_|ITERM|WEZTERM|LC_TERMINAL|TMUX|HERDR)|^(TERM|TERMINFO|COLORTERM)$/.test(k)) continue;
		if (/^(PI|OMP)_(SESSION_|TOOL_CALL_ID|TERMINAL_OWNER_PID|BASH_SESSION|TOUCH_)/.test(k)) continue;
		env[k] = v;
	}
	env.TERM = "xterm-256color";
	env.SIMUL_FEED_DIR = FEED_DIR;

	const version = Bun.spawnSync([OMP!, "--version"], { env }).stdout.toString().trim();
	console.log(`version: ${version}`);

	launch = {
		args: [
			"--model", opts.model, "-e", EXTENSION, "--session-dir", SESSIONS, "--config", CONFIG,
			"--no-extensions", "--no-skills", "--no-rules", "--no-context-files", "--no-title", "--no-lsp",
			"--only-mcp=none", "--tools", "read",
		],
		env,
	};
	omp = new Omp(launch.args, launch.env);

	await scenario(0, "start", { "0": "omp starts in the pseudo-terminal and the extension writes its feed" }, async check => {
		const f = await until("feed file (the extension bound the session)", 60_000, g => g);
		await idle("startup", 60_000);
		started = true;
		check("0", true, `omp_version ${f.omp_version}, session ${f.session_id}, pane ${JSON.stringify(f.pane)}`);
	});

	await scenario(5, "composer", {
		"5a": "composer.empty is true at idle",
		"5b": "composer.empty is false while typed text waits without Enter",
	}, async check => {
		await clean("before the composer check");
		const f = await until("composer field", 5000, g => typeof obj(g.composer)?.empty === "boolean" && g, true);
		check("5a", obj(f?.composer)?.empty === true, `composer ${JSON.stringify((f ?? readFeed())?.composer)}`);
		const draft = "canary draft, not sent";
		const typed = nowS();
		omp!.write(draft);
		try {
			const g = await until("composer.empty false", 5000, h => obj(h.composer)?.empty === false && num(obj(h.composer)?.at) >= typed - 0.5 && h, true);
			check("5b", g !== undefined, g ? `composer ${JSON.stringify(g.composer)}` : `5 s after typing:\n${evidence()}`);
		} finally {
			omp!.write("\x7f".repeat(draft.length + 4));
		}
		await until("empty composer after the draft", 5000, g => obj(g.composer)?.empty === true, true);
	});

	await scenario(4, "receipts", {
		"4a": "a plain prompt's receipt is taken via message",
		"4b": "/nosuchcmd's receipt is taken via message (omp sends an unknown command to the model)",
	}, async check => {
		await clean("before the plain prompt");
		const p = await submit(PLAIN);
		const r = await until("plain prompt's receipt out of held", 60_000, f => { const x = newest(f.sends, p.fp, p.at); return x?.state !== "held" && x; });
		check("4a", r.state === "taken" && r.via === "message", `receipt ${JSON.stringify(r)}`);
		await clean("after the plain prompt");
		const u = await submit("/nosuchcmd");
		const q = await until("/nosuchcmd's receipt out of held", 60_000, f => { const x = newest(f.sends, u.fp, u.at); return x?.state !== "held" && x; });
		check("4b", q.state === "taken" && q.via === "message", `receipt ${JSON.stringify(q)}`);
		await idle("after /nosuchcmd");
	});

	await scenario(6, "interrupt", {
		"6": `Esc mid-turn: last assistant stopReason "aborted", errorMessage ${JSON.stringify(USER_INTERRUPT)} (${OMP_WORDS} USER_INTERRUPT)`,
	}, async check => {
		if (USER_INTERRUPT === null) throw new Error(`${OMP_WORDS} holds no OmpWords.USER_INTERRUPT string`);
		await clean("before the long answer");
		const s = await submit(LONG);
		await until("long answer's turn", 60_000, f => f.state === "working");
		await Bun.sleep(3000);
		if (readFeed()?.state !== "working") throw new Error("the turn ended before Esc: haiku answered within 3 s");
		// omp's interrupt key; Ctrl-C clears the composer instead and, pressed twice, exits.
		omp!.write("\x1b");
		const f = await idle("the interrupted turn", 60_000);
		const found = messages(f.session_file).findLast(m => m.message.role === "assistant");
		const last = found?.message;
		const fresh = found !== undefined && found.at >= s.at - 1;
		check("6", fresh && last?.stopReason === "aborted" && last.errorMessage === USER_INTERRUPT,
			`last assistant (${fresh ? "this turn" : "none since the prompt"}): stopReason ${JSON.stringify(last?.stopReason)}, errorMessage ${JSON.stringify(last?.errorMessage)}; session ${f.session_file}`);
	});

	await scenario(2, "/compact soft", { "2": "the /compact soft run ends done" }, async check => {
		await clean("before the history for /compact soft");
		await build(READ_ONCE, "haiku reading big.txt once");
		const s = await submit("/compact soft");
		const { row, last, seen } = await follow("compactions", s, WAIT_MAX_MS, ended);
		check("2", row?.state === "done", `states ${seen}; run ${JSON.stringify(row ?? last ?? null)}${row ? "" : " (no final state within 120 s)"}`
			+ (row?.state === "done" ? "" : `\n${evidence()}`));
	});

	await scenario(1, "/handoff", {
		"1a": "/handoff: the compaction run goes running -> done with method handoff",
		"1b": "a second /handoff right after: the run is not_started",
	}, async check => {
		await clean("before the history for /handoff");
		await build(READ_TWICE, "haiku reading big.txt twice");
		const s = await submit("/handoff");
		const first = await follow("compactions", s, WAIT_MAX_MS, ended);
		const run = first.row;
		check("1a", run?.state === "done" && run.method === "handoff" && typeof run.started_at === "number",
			`states ${first.seen}; run ${JSON.stringify(run ?? first.last ?? null)}${run ? "" : " (no final state within 120 s)"}`
			+ (run?.state === "done" ? "" : `\n${evidence()}`));
		await idle("after the handoff", 60_000);
		const t = await submit("/handoff");
		const second = await follow("compactions", t, 20_000, ended);
		check("1b", second.row?.state === "not_started",
			`states ${second.seen}; run ${JSON.stringify(second.row ?? second.last ?? null)}`
			+ (second.row?.state === "not_started" ? "" : `\n${evidence()}`));
	});

	await scenario(3, "/btw", {
		"3a": "/btw why?: the side run is started with a topic",
		"3b": "the topic file entry-<topic>.json is in <session>/btw-history/",
	}, async check => {
		await clean("before /btw");
		const s = await submit("/btw why?");
		const { row, last, seen } = await follow("side_runs", s, 15_000, r => r.state !== "waiting");
		const named = row?.topic;
		const topic = typeof named === "string" && named !== "" ? named : null;
		check("3a", row?.state === "started" && topic !== null, `states ${seen}; run ${JSON.stringify(row ?? last ?? null)}`
			+ (row?.state === "started" ? "" : `\n${evidence()}`));
		const session = readFeed()?.session_file;
		if (typeof session !== "string") throw new Error("the feed names no session_file");
		const dir = path.join(session.replace(/\.jsonl$/, ""), "btw-history");
		let listing: string[] = [];
		try { listing = fs.readdirSync(dir); } catch {}
		const file = topic === null ? null : path.join(dir, `entry-${topic}.json`);
		check("3b", file !== null && fs.existsSync(file),
			`${file ?? "no topic"}; ${dir} holds ${listing.length ? listing.join(", ") : "nothing"}`);
	});
}

// Cleanup on every way out: omp and its children stop, the folder goes.
let cleaning: Promise<void> | null = null;
const cleanup = () => cleaning ??= (async () => {
	await stopOmp();
	if (opts.keep) console.log(`\nkept ${TMP}`);
	else fs.rmSync(TMP, { recursive: true, force: true });
})();
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) {
	process.on(signal, () => { void cleanup().finally(() => process.exit(130)); });
}

try {
	await main();
} catch (err) {
	failed++;
	console.log(`FAIL canary error: ${err instanceof Error ? err.stack ?? err.message : String(err)}`);
} finally {
	await cleanup();
}
console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed > 0 ? 1 : 0);
