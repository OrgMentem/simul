// Probe harness: private scratch omp environments. Never writes to the user's
// omp or Simul files: launches get their agent folder, XDG roots and worktree
// folder inside the lab, and --no-session.
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { ompConfigFile } from "../src/move/common.ts";
import { cleanupOnExit, refresh, stop, track } from "../src/procs.ts";
import { launchEnv } from "../src/why-cli.ts";
import { type RpcCommand, type RpcOptions, type RpcResult, type RpcStage, rpcSession } from "../src/rpc.ts";
import { scratchEnv } from "../src/scratch-env.ts";

const configuredRoot = process.env.SIMUL_SPHERES_PROBE_ROOT;
export const ROOT = configuredRoot ?? fs.mkdtempSync(path.join(os.tmpdir(), "simul-spheres-probe-"));
let keepRoot = configuredRoot !== undefined;
if (!keepRoot) cleanupOnExit(() => {
	if (!keepRoot) fs.rmSync(ROOT, { recursive: true, force: true });
});

// A terminal launcher comes back in another process to use these files.
export function keepLaunchRoot(): void {
	keepRoot = true;
}
const REPO = path.resolve(import.meta.dir, "..");

export interface Lab {
	dir: string;
	agent: string;
	home: string;
	spheresFile: string;
	observe: string;
	/** One line per provider request: the session and the model string (observer.ts). */
	requests: string;
	trace: string;
	markers: string;
	env: Record<string, string>;
}

/** The `auth` block of the user's omp config (read only), so the scratch agent folder reaches the same credentials. */
function authBlock(): unknown {
	try {
		return (Bun.YAML.parse(fs.readFileSync(ompConfigFile(), "utf8")) as Record<string, unknown>).auth;
	} catch {
		return undefined;
	}
}

export function write(file: string, text: string): void {
	fs.mkdirSync(path.dirname(file), { recursive: true });
	fs.writeFileSync(file, text);
}

/** A skill folder whose description holds its unique name. */
export function skill(bundle: string, name: string): void {
	write(path.join(bundle, "skills", name, "SKILL.md"), `---\nname: ${name}\ndescription: Probe skill ${name}. Use for nothing.\n---\n\n# ${name}\n`);
}

/** An mcp.json whose server appends its name to the lab's marker file when omp starts it. */
export function mcp(lab: Lab, bundle: string, name: string): void {
	const script = path.join(lab.dir, "mcp-marker.sh");
	write(script, `#!/bin/sh\necho "$1" >> "${lab.markers}"\nexec cat >/dev/null\n`);
	fs.chmodSync(script, 0o755);
	write(path.join(bundle, "mcp.json"), `${JSON.stringify({ mcpServers: { [name]: { command: script, args: [name] } } }, null, 2)}\n`);
}

export function makeLab(name: string, opts: { extension?: boolean; config?: Record<string, unknown> } = {}): Lab {
	fs.mkdirSync(ROOT, { recursive: true, mode: 0o700 });
	const root = fs.lstatSync(ROOT);
	if (!root.isDirectory() || root.uid !== process.getuid?.() || (root.mode & 0o077) !== 0)
		throw new Error(`The probe root must be a private directory: ${ROOT}`);
	const dir = path.join(ROOT, name);
	fs.rmSync(dir, { recursive: true, force: true });
	fs.mkdirSync(dir, { mode: 0o700 });
	const lab: Lab = {
		dir,
		agent: path.join(dir, "agent"),
		home: path.join(dir, "home"),
		spheresFile: path.join(dir, "config", "simul", "spheres.json"),
		observe: path.join(dir, "observe.jsonl"),
		requests: path.join(dir, "requests.jsonl"),
		trace: path.join(dir, "trace.jsonl"),
		markers: path.join(dir, "markers.txt"),
		env: {},
	};
	for (const d of ["agent/extensions", "config", "state", "data", "cache", "wt", "home"]) fs.mkdirSync(path.join(dir, d), { recursive: true });
	const config = { memory: { backend: "off" }, autolearn: { enabled: false }, auth: authBlock(), ...opts.config };
	fs.writeFileSync(path.join(lab.agent, "config.yml"), Bun.YAML.stringify(config), { flag: "wx", mode: 0o600 });
	if (opts.extension !== false) fs.symlinkSync(path.join(REPO, "extension", "simul-spheres.ts"), path.join(lab.agent, "extensions", "simul-spheres.ts"));
	fs.symlinkSync(path.join(REPO, "probes", "observer.ts"), path.join(lab.agent, "extensions", "zz-observer.ts"));
	lab.env = {
		// omp's config root is ~/<PI_CONFIG_DIR> (utils dirs.ts getConfigRootDir), and it holds caches the
		// loader writes (legacy-pi-extension-cache.db, the auth-broker snapshot) even with a scratch agent folder.
		// A relative name that climbs out of HOME moves that root into the lab.
		PI_CONFIG_DIR: path.relative(os.homedir(), path.join(dir, "omp-root")),
		PI_CODING_AGENT_DIR: lab.agent,
		XDG_CONFIG_HOME: path.join(dir, "config"),
		XDG_STATE_HOME: path.join(dir, "state"),
		XDG_DATA_HOME: path.join(dir, "data"),
		XDG_CACHE_HOME: path.join(dir, "cache"),
		OMP_WORKTREE_DIR: path.join(dir, "wt"),
		SIMUL_SPHERES_OBSERVE: lab.observe,
		SIMUL_SPHERES_REQUESTS: lab.requests,
		SIMUL_SPHERES_TRACE: lab.trace,
	};
	return lab;
}

export function spheresFile(lab: Lab, reg: unknown): void {
	write(lab.spheresFile, `${JSON.stringify(reg, null, 2)}\n`);
}

/**
 * The process env for omp: the caller's env without the parent omp session's markers, plus the lab, then without
 * the variables of the caller's terminal (`launchEnv`, src/why-cli.ts): a lab omp runs in no pane. `rpc` and `tui`
 * take this env; only probes/launch.ts keeps the terminal's variables, on purpose.
 */
export function ompEnv(lab: Lab, extra: Record<string, string | undefined> = {}): Record<string, string> {
	const env = scratchEnv(lab.agent);
	Object.assign(env, lab.env);
	for (const [k, v] of Object.entries(extra)) if (v === undefined) delete env[k];
	else env[k] = v;
	return launchEnv(env);
}

export type { RpcCommand, RpcResult, RpcStage } from "../src/rpc.ts";

/**
 * One `omp --mode rpc --no-session` run in `cwd` with the lab environment (src/rpc.ts): send each command line,
 * then each stage in order once its predicate holds; wait for a response to every id, and until `until()`
 * holds, then wait `settleMs` (session_start observers, MCP spawns) and stop the process tree.
 */
export function rpc(lab: Lab, cwd: string, commands: RpcCommand[], opts: { env?: Record<string, string | undefined>; args?: string[]; timeoutMs?: number; settleMs?: number; until?: () => boolean; stages?: RpcStage[]; done?: RpcOptions["done"] } = {}): Promise<RpcResult> {
	return rpcSession({ cwd, env: ompEnv(lab, opts.env), args: ["--no-session", ...(opts.args ?? [])], commands, stages: opts.stages, until: opts.until, done: opts.done, timeoutMs: opts.timeoutMs, settleMs: opts.settleMs ?? 1500 });
}

export function lines(file: string): Record<string, any>[] {
	if (!fs.existsSync(file)) return [];
	return fs.readFileSync(file, "utf8").split("\n").filter(Boolean).map(l => JSON.parse(l));
}

export function reset(lab: Lab): void {
	for (const f of [lab.observe, lab.requests, lab.trace, lab.markers]) fs.rmSync(f, { force: true });
}

/** Terminal output as text: CSI, OSC, DCS and APC sequences and other escapes removed, carriage returns as line ends. */
export function plain(raw: string): string {
	return raw
		.replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, "")
		.replace(/\x1b[P_^X][\s\S]*?\x1b\\/g, "")
		.replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "")
		.replace(/\x1b[@-Z\\-_]|\x1b[()][0-9A-Za-z]/g, "")
		.replace(/\r\n?/g, "\n");
}

/**
 * What a terminal of `cols` x `rows` holds after `raw`: the lines that scrolled off the top (oldest first),
 * then the screen. A small VT model, enough for omp's row renderer: printable text (no wrap past the last
 * column), CR, LF, BS, cursor moves (CUP, CUU/CUD/CUF/CUB, CHA, VPA, CNL/CPL), erase (ED 0/1/2/3, EL 0/1/2,
 * ECH), insert and delete lines and characters, index and reverse index, save and restore. Colors, modes,
 * OSC, DCS and APC change no cell. `ED 3` drops the scrollback. A character counts as one cell, or two
 * where `Bun.stringWidth` says so.
 */
export function screen(raw: string, cols: number, rows: number): string[] {
	const blank = () => Array<string>(cols).fill(" ");
	let grid = Array.from({ length: rows }, blank);
	let scrollback: string[] = [];
	let r = 0, c = 0, saved = [0, 0];
	const clamp = () => {
		r = Math.max(0, Math.min(rows - 1, r));
		c = Math.max(0, Math.min(cols - 1, c));
	};
	const down = () => {
		if (r < rows - 1) return void r++;
		scrollback.push(grid.shift()!.join("").trimEnd());
		grid.push(blank());
	};
	const text = raw.replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, "").replace(/\x1b[P_^X][\s\S]*?\x1b\\/g, "");
	const re = /\x1b\[([0-?]*)([ -/]*)([@-~])|\x1b([@-Z\\-_78=>])|\x1b[()][0-9A-Za-z]|([\r\n\b\t])|([^\x00-\x1f\x1b]+)/g;
	for (const m of text.matchAll(re)) {
		if (m[6] !== undefined) {
			for (const ch of m[6]) {
				const w = Math.max(1, Bun.stringWidth(ch));
				if (c + w > cols) c = cols - w;
				grid[r][c] = ch;
				if (w === 2 && c + 1 < cols) grid[r][c + 1] = "";
				c += w;
				if (c > cols - 1) c = cols - 1;
			}
		} else if (m[5] !== undefined) {
			if (m[5] === "\r") c = 0;
			else if (m[5] === "\n") down();
			else if (m[5] === "\b") c = Math.max(0, c - 1);
			else c = Math.min(cols - 1, (Math.floor(c / 8) + 1) * 8);
		} else if (m[4] !== undefined) {
			if (m[4] === "7") saved = [r, c];
			else if (m[4] === "8") [r, c] = saved;
			else if (m[4] === "D") down();
			else if (m[4] === "E") (c = 0), down();
			else if (m[4] === "M") {
				if (r > 0) r--;
				else (grid.pop(), grid.unshift(blank()));
			}
		} else if (m[3] !== undefined) {
			if (m[1].startsWith("?") || m[1].startsWith(">") || m[1].startsWith("=") || m[2]) continue;
			const ps = m[1].split(";").map(x => Number(x) || 0);
			const n = Math.max(1, ps[0]);
			switch (m[3]) {
				case "H": case "f": r = Math.max(1, ps[0]) - 1; c = Math.max(1, ps[1] ?? 1) - 1; break;
				case "A": r -= n; break;
				case "B": r += n; break;
				case "C": c += n; break;
				case "D": c -= n; break;
				case "E": r += n; c = 0; break;
				case "F": r -= n; c = 0; break;
				case "G": c = n - 1; break;
				case "d": r = n - 1; break;
				case "s": saved = [r, c]; break;
				case "u": [r, c] = saved; break;
				case "J":
					if (ps[0] === 3) scrollback = [];
					else if (ps[0] === 2) grid = Array.from({ length: rows }, blank);
					else if (ps[0] === 1) for (let i = 0; i <= r; i++) for (let j = 0; j < cols && (i < r || j <= c); j++) grid[i][j] = " ";
					else for (let i = r; i < rows; i++) for (let j = i === r ? c : 0; j < cols; j++) grid[i][j] = " ";
					break;
				case "K":
					for (let j = ps[0] === 0 ? c : 0; j < cols && (ps[0] !== 1 || j <= c); j++) grid[r][j] = " ";
					break;
				case "X": for (let j = c; j < Math.min(cols, c + n); j++) grid[r][j] = " "; break;
				case "L": for (let i = 0; i < n; i++) (grid.splice(r, 0, blank()), grid.pop()); break;
				case "M": for (let i = 0; i < n; i++) (grid.splice(r, 1), grid.push(blank())); break;
				case "P": grid[r].splice(c, n); while (grid[r].length < cols) grid[r].push(" "); break;
				case "@": grid[r].splice(c, 0, ...Array<string>(n).fill(" ")); grid[r].length = cols; break;
				case "S": for (let i = 0; i < n; i++) (scrollback.push(grid.shift()!.join("").trimEnd()), grid.push(blank())); break;
				case "T": for (let i = 0; i < n; i++) (grid.pop(), grid.unshift(blank())); break;
			}
			clamp();
		}
	}
	return [...scrollback, ...grid.map(l => l.join("").trimEnd())];
}

/** Keys sent once `after` holds over the output so far (plain text) and the lab's files. */
export interface TuiStep {
	label: string;
	after: (text: string) => boolean;
	keys: string;
}

export interface TuiResult {
	/** The whole terminal output, as written to the pseudo-terminal. */
	raw: string;
	/** `plain(raw)`. */
	text: string;
	/** Each step and the time its keys went out; a step whose predicate never held is missing. */
	sent: { label: string; at: number }[];
	exit: number | null;
}

/**
 * One interactive omp launch (the TUI) in a pseudo-terminal, under `script`, in `cwd`. Lab support, not a
 * product feature. The pseudo-terminal gets `cols` x `rows` (`stty` inside it before omp starts). Keys go
 * in through a named pipe and `cat` (`script` needs a plain pipe on its stdin: Bun's pipes are sockets, and
 * on a named pipe `script` fails in tcgetattr too), each step once its predicate holds, in order. The whole output stays in `<lab>/tui-<n>.typescript`. Ends when
 * `until()` holds after the last step, or when `stop()` holds over the output (a startup error after which omp
 * exits: the steps never go out, and without it the wait runs to the timeout), or at the timeout; then waits
 * `settleMs` and stops the shell,
 * `script`, omp and every process below them by process id (src/procs.ts), also on a throw and on SIGINT or
 * SIGTERM of the script. No other process is signalled.
 */
export async function tui(lab: Lab, cwd: string, steps: TuiStep[], opts: { args?: string[]; env?: Record<string, string | undefined>; timeoutMs?: number; settleMs?: number; until?: (text: string) => boolean; stop?: (text: string) => boolean; cols?: number; rows?: number } = {}): Promise<TuiResult> {
	const n = fs.readdirSync(lab.dir).filter(f => f.startsWith("tui-") && f.endsWith(".typescript")).length + 1;
	const file = path.join(lab.dir, `tui-${n}.typescript`);
	const fifo = path.join(lab.dir, `tui-${n}.keys`);
	fs.rmSync(fifo, { force: true });
	if (Bun.spawnSync(["mkfifo", fifo]).exitCode !== 0) throw new Error(`mkfifo ${fifo} failed`);
	const argv = ["omp", ...(opts.args ?? [])].map(a => `'${a.replaceAll("'", "'\\''")}'`).join(" ");
	const inner = `stty cols ${opts.cols ?? 200} rows ${opts.rows ?? 60}; exec ${argv}`;
	// A plain xterm: ompEnv holds no variable of the terminal this script runs in (Tern's TERM_PROGRAM starts omp's
	// native surface, whose output is not text; TERN_* name the caller's own panes and sockets).
	const env = ompEnv(lab, opts.env);
	env.TERM = "xterm-256color";
	const proc = Bun.spawn(["sh", "-c", 'cat "$0" | script -qF "$1" sh -c "$2"', fifo, file, inner], { cwd, env, stdin: "ignore", stdout: "ignore", stderr: "ignore" });
	track(proc.pid);
	let fd: number | null = null;
	const sent: { label: string; at: number }[] = [];
	try {
		// `cat` is blocked opening the named pipe for reading until a writer opens it.
		fd = fs.openSync(fifo, "w");
		const deadline = Date.now() + (opts.timeoutMs ?? 120_000);
		const read = () => (fs.existsSync(file) ? plain(fs.readFileSync(file, "latin1")) : "");
		const todo = [...steps];
		while (Date.now() < deadline) {
			await Bun.sleep(250);
			refresh();
			const text = read();
			while (todo.length && todo[0].after(text)) {
				const st = todo.shift()!;
				fs.writeSync(fd, st.keys);
				sent.push({ label: st.label, at: Date.now() });
			}
			if (!todo.length && (!opts.until || opts.until(read()))) break;
			if (opts.stop?.(text)) break;
		}
		await Bun.sleep(opts.settleMs ?? 1000);
	} finally {
		if (fd !== null) fs.closeSync(fd);
		await stop(proc.pid);
	}
	const exit = await proc.exited;
	fs.rmSync(fifo, { force: true });
	const raw = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "";
	return { raw, text: plain(raw), sent, exit };
}

/** One case of the oracle extension (probes/oracle-ext.ts): an spheres file and the allow and deny in force. */
export interface OracleCase {
	name: string;
	spheresFile: unknown;
	allow: string[];
	deny: string[];
}

/**
 * Run the oracle extension in `lab` (made with `extension: false`): one `get_state` session, no model call.
 * Returns one record per case: the policy settings before, after the fast plan and after the exact plan,
 * the time of each, and omp's advisor pick before and after the fast write.
 */
export async function oracle(lab: Lab, cases: OracleCase[]): Promise<Record<string, any>[]> {
	const file = path.join(lab.dir, "oracle-cases.json");
	const out = path.join(lab.dir, "oracle.jsonl");
	fs.writeFileSync(file, JSON.stringify(cases));
	fs.rmSync(out, { force: true });
	const link = path.join(lab.agent, "extensions", "oracle.ts");
	if (!fs.existsSync(link)) fs.symlinkSync(path.join(REPO, "probes", "oracle-ext.ts"), link);
	await rpc(lab, lab.home, [{ id: "s", type: "get_state" }], {
		env: { SIMUL_SPHERES_ORACLE_CASES: file, SIMUL_SPHERES_ORACLE_OUT: out },
		until: () => lines(out).length >= cases.length,
		timeoutMs: 180_000,
	});
	return lines(out);
}
