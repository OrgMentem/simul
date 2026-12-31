import * as fs from "node:fs";
import { awaitProcessSignals, ProcessSignalTimeout, stop, withTrackedChild } from "./procs.ts";
import { type RpcResult, rpcSession } from "./rpc.ts";
import { WHY_VERSION, type WhyReport, whyText } from "./why.ts";

// `simul why [DIR]` (dev/spheres/design-history.md "See the policy outside a session (brief 4B1)"): start the person's own omp
// in DIR over RPC, ask the session for its `/why --json` report, print it, stop omp. The report is the session's
// own; nothing here computes one. `/why` is sent only when `get_available_commands` lists `why`: an unknown slash
// command is a prompt to a model. Before it, `get_available_models`: omp answers it after its background model refresh
// (rpc-mode.ts awaitBackgroundRefresh), so the report counts a final list (dev/spheres/design-history.md "A model list that grows", follow-up).

/** The line when omp did not register `/why`: the extension is not in force in that omp. */
export const NOT_LOADED = "omp did not load a simul-spheres /why command; nothing is attached and no model is blocked";

/** Variables that name the caller's terminal pane; the launch runs in no pane (README 4B1 §1). */
export const TERMINAL_VAR = /^(TERM_PROGRAM|TERN_|KITTY_|ITERM|WEZTERM|LC_TERMINAL|TMUX|HERDR)|^(TERMINFO|COLORTERM)$/;

/** The caller's environment without the variables of its terminal; every other variable stays (also SIMUL_SPHERES). */
export function launchEnv(env: Record<string, string | undefined>): Record<string, string> {
	const out: Record<string, string> = {};
	for (const [k, v] of Object.entries(env)) if (v !== undefined && !TERMINAL_VAR.test(k)) out[k] = v;
	return out;
}

const STATUSES = ["pending", "applied", "failed", "no spheres file"];
const STATES = ["unavailable", "degraded", "applied", "not_configured"];
const isRec = (x: unknown): x is Record<string, any> => typeof x === "object" && x !== null && !Array.isArray(x);

const strs = (x: unknown) => Array.isArray(x) && x.every(y => typeof y === "string");
const recs = (x: unknown) => Array.isArray(x) && x.every(isRec);
const span = (x: unknown) => isRec(x) && strs(x.start) && strs(x.now);
const counts = (x: unknown) => isRec(x) && typeof x.count === "number" && typeof x.allowed === "number"
	&& isRec(x.byProvider) && (x.models === undefined || strs(x.models));
const verdict = (x: unknown): x is boolean | null => x === null || typeof x === "boolean";

/** Validate the fields that the CLI reads from a version 2 report. */
export function isReport(x: unknown): x is WhyReport {
	if (!isRec(x) || x.version !== WHY_VERSION || !STATUSES.includes(x.status) || !STATES.includes(x.state) || !strs(x.warnings)) return false;
	if (!isRec(x.start) || typeof x.start.folder !== "string" || !strs(x.start.spheres)) return false;
	const od = x.start.envSpheres;
	if (od !== null && !(isRec(od) && typeof od.text === "string" && strs(od.added) && strs(od.dropped) && strs(od.warnings))) return false;
	const a = x.attach;
	if (a !== null && !(isRec(a) && recs(a.bundles) && recs(a.remove) && recs(a.settings) && recs(a.writes) && strs(a.warnings))) return false;
	if (a && !a.bundles.every((b: Record<string, unknown>) => typeof b.path === "string"
		&& (typeof b.project === "string" || typeof b.sphere === "string"))) return false;
	const p = x.policy;
	const policyOk =
		p === null || (isRec(p) && p.modelPolicy === false && !Object.hasOwn(p, "touches")) ||
		(isRec(p) && typeof p.modelPolicy === "boolean" && (p.broken === null || typeof p.broken === "string") && span(p.allow) && span(p.deny) &&
			recs(p.restricted) && p.restricted.every((q: Record<string, any>) => typeof q.allowedHere === "boolean" && strs(q.lists) && counts(q.models)) &&
			recs(p.denyInForce) && p.denyInForce.every((l: Record<string, any>) => strs(l.spheres) && recs(l.patterns) && l.patterns.every((q: Record<string, any>) => counts(q.models))) &&
			recs(p.touches) && p.touches.every((t: Record<string, any>) => typeof t.path === "string" && (t.via === null || typeof t.via === "string")
				&& strs(t.spheres) && strs(t.dropped) && strs(t.added)) && recs(p.writes));
	if (!policyOk) return false;
	const se = x.session;
	return isRec(se) && (se.model === null || (isRec(se.model) && typeof se.model.name === "string" && verdict(se.model.allowed)))
		&& recs(se.children) && se.children.every((child: Record<string, unknown>) => verdict(child.allowed));
}

/** `omp --version`, tracked and stopped like the session; at most `ms`. */
async function ompVersion(omp: string, env: Record<string, string>, ms: number): Promise<string> {
	const p = Bun.spawn([omp, "--version"], { env, stdout: "pipe", stderr: "ignore", stdin: "ignore" });
	return withTrackedChild(p, async () => {
		try {
			const { exit, text } = await awaitProcessSignals(`${omp} --version`, { exit: p.exited, text: new Response(p.stdout).text() }, ms);
			if (exit === 0 && text.trim()) return text.trim();
		} catch (error) {
			if (!(error instanceof ProcessSignalTimeout)) throw error;
		} finally {
			await stop(p.pid, 0);
		}
		return "omp version unknown";
	});
}

export interface WhyCliOptions {
	dir: string;
	json: boolean;
	models: boolean;
	timeoutMs: number;
	omp: string;
	env: Record<string, string | undefined>;
	home: string;
	out: (line: string) => void;
	err: (line: string) => void;
}

/**
 * The list has the `why` of this extension: an extension command whose description is this extension's. A file
 * command or a skill named `why` is a prompt to a model; another extension's `why` is not this report.
 */
const listed = (r: unknown) =>
	isRec(r) && r.success === true && isRec(r.data) && Array.isArray(r.data.commands) &&
	r.data.commands.some((c: unknown) => isRec(c) && c.name === "why" && c.source === "extension" && typeof c.description === "string" && c.description.startsWith("simul-spheres:"));
const parse = (s: unknown) => {
	try {
		return JSON.parse(String(s));
	} catch {
		return undefined;
	}
};

/** Exit 0: the report has the state `applied` or `no spheres file`; 1: the extension is not in force; 2: anything else. */
export async function whyCli(o: WhyCliOptions): Promise<number> {
	if (!fs.statSync(o.dir, { throwIfNoEntry: false })?.isDirectory()) {
		o.err(`simul why: not a folder: ${o.dir}`);
		return 2;
	}
	const env = launchEnv(o.env);
	const message = `/why --json${o.models ? " --models" : ""}`;
	// The frame position immediately before `/why` goes out: only a later notify can be its report.
	let pos = -1;
	const r = await rpcSession({
		omp: o.omp,
		cwd: o.dir,
		env,
		args: ["--no-session", "--no-lsp"],
		commands: [{ id: "cmds", type: "get_available_commands" }],
		stages: [
			{ after: s => listed(s.responses.cmds), commands: [{ id: "models", type: "get_available_models" }] },
			{ after: s => isRec(s.responses.models) && s.responses.models.success === true && ((pos = s.frames.length), true), commands: [{ id: "why", type: "prompt", message }] },
		],
		// After omp accepts `/why`, wait for the prompt_result. A rejected prompt has none.
		done: s => (isRec(s.responses.why) && s.responses.why.success === false) ||
			(isRec(s.responses.models) && s.responses.models.success !== true) ||
			(s.responses.cmds !== undefined && !listed(s.responses.cmds)) || s.frames.some(f => f.type === "prompt_result" && f.id === "why"),
		timeoutMs: o.timeoutMs,
	});
	const fail = (why: string) => {
		o.err(`simul why: ${why}`);
		dump(r, o.err);
		return 2;
	};
	const early = r.eof ? `omp ended early (exit ${r.exit})` : `timeout after ${o.timeoutMs / 1000} s`;
	if (!r.ready) return fail(`no ready frame from omp: ${early}`);
	const cmds = r.responses.cmds as Record<string, any> | undefined;
	if (!cmds) return fail(`no response to get_available_commands: ${early}`);
	if (cmds.success !== true) return fail(`get_available_commands failed: ${JSON.stringify(cmds.error ?? cmds)}`);
	if (!listed(cmds)) {
		for (const line of r.stderr.split("\n")) if (line.includes("Failed to load extension")) o.err(line.replace(/\x1b\[[0-9;]*m/g, ""));
		o.err(NOT_LOADED);
		return 1;
	}
	if (!r.responses.models) return fail(`no response to get_available_models (omp's model refresh did not end): ${early}`);
	const models = r.responses.models;
	if (!isRec(models) || models.success !== true) return fail(`get_available_models failed: ${JSON.stringify(isRec(models) ? models.error ?? models : models)}`);
	const prompt = r.responses.why;
	if (isRec(prompt) && prompt.success === false) return fail(`/why failed: ${JSON.stringify(prompt.error ?? prompt)}`);
	const result = r.frames.find(f => f.type === "prompt_result" && f.id === "why") as Record<string, any> | undefined;
	if (!result) return fail(`no prompt_result for /why: ${early}`);
	if (result.agentInvoked !== false || result.status !== "completed") return fail(`/why did not complete as a local command: ${JSON.stringify({ agentInvoked: result.agentInvoked, status: result.status, error: result.error })}`);
	const notes = r.frames.slice(pos).filter(f => f.type === "extension_ui_request" && f.method === "notify");
	const reports = notes.map(f => parse(f.message)).filter(isReport);
	if (reports.length !== 1) {
		const ours = notes.filter(f => /^(simul-spheres \/why|\{)/.test(String(f.message)));
		return fail(ours.length ? `a /why notify that is not one valid report of version ${WHY_VERSION}: ${ours.map(f => JSON.stringify(String(f.message).slice(0, 300))).join("; ")}` : "the command ended and no report came");
	}
	const report = reports[0];
	if (o.json) o.out(JSON.stringify(report, null, 2));
	else {
		const header = `simul why: a new omp start in ${o.dir} (${await ompVersion(o.omp, env, 5000)}); not a running session`;
		o.out(`${header}\n${whyText(report, o.home)}`);
	}
	if (report.state !== "unavailable" && report.status !== "pending") return 0;
	o.err(`simul why: ${report.state}${report.reason ? ` (${report.reason})` : ""}: the extension policy is not in force`);
	return 1;
}

/** What arrived, for a failure: the last frames and the end of stderr. */
function dump(r: RpcResult, err: (line: string) => void): void {
	const frames = r.frames.slice(-8);
	if (frames.length) err(`last ${frames.length} frames:`);
	for (const f of frames) {
		const { _at, ...rest } = f;
		const s = JSON.stringify(rest);
		err(`  ${s.length > 400 ? `${s.slice(0, 400)}…` : s}`);
	}
	const tail = r.stderr.trimEnd().split("\n").slice(-20);
	if (tail.join("")) err(`omp stderr (last ${tail.length} lines):\n  ${tail.join("\n  ")}`);
}
