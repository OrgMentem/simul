#!/usr/bin/env bun
// A fake omp for test/why-cli.test.ts: speaks the RPC frames that `simul why` reads, one way per
// FAKE_MODE. Appends every line it receives to FAKE_LOG, and its own process id and that of a child it starts
// (a `sleep`, so a test can check that the whole tree is stopped) to FAKE_PIDS.
import * as fs from "node:fs";

if (process.argv.includes("--version")) {
	if (process.env.FAKE_MODE === "version-error") {
		console.log("could not load omp");
		process.exit(1);
	}
	console.log("fake-omp 0.0.1");
	process.exit(0);
}
const mode = process.env.FAKE_MODE ?? "";
const log = (s: string) => process.env.FAKE_LOG && fs.appendFileSync(process.env.FAKE_LOG, `${s}\n`);
const child = Bun.spawn(["sleep", "600"], { stdout: "ignore", stderr: "ignore" });
if (process.env.FAKE_PIDS) fs.appendFileSync(process.env.FAKE_PIDS, `${process.pid} ${child.pid}\n`);
log(`argv ${JSON.stringify(process.argv.slice(2))} cwd ${process.cwd()} env ${JSON.stringify({ TERN_PANE: process.env.TERN_PANE ?? null, SIMUL_SPHERES: process.env.SIMUL_SPHERES ?? null, KEEP_ME: process.env.KEEP_ME ?? null })}`);
const out = (o: unknown) => process.stdout.write(`${JSON.stringify(o)}\n`);
const report = (status: string) => ({
	version: 2, status,
	state: status === "no spheres file" ? "not_configured" : status === "applied" ? "applied" : "unavailable",
	...(status === "failed" || status === "pending" ? { reason: "plan_failed" } : {}),
	warnings: [], start: { folder: process.cwd(), spheres: [], envSpheres: null }, attach: null, policy: null, session: { model: null, children: [] },
});
const notify = (message: string) => out({ type: "extension_ui_request", id: "n1", method: "notify", message, notifyType: "warning" });

if (mode === "noready") await new Promise(() => {});
if (mode === "early-before-ready") process.exit(3);
if (mode === "startup-output") {
	out(null);
	out("starting");
}
out({ type: "ready", protocolVersion: 1, supportedProtocolVersions: [1, 2] });
if (mode === "early") process.exit(4);
if (mode === "stale") notify(JSON.stringify(report("applied")));

let buf = "";
for await (const chunk of process.stdin) {
	buf += Buffer.from(chunk).toString();
	let nl: number;
	while ((nl = buf.indexOf("\n")) >= 0) {
		const line = buf.slice(0, nl);
		buf = buf.slice(nl + 1);
		log(line);
		const c = JSON.parse(line);
		if (c.type === "negotiate_protocol") out({ type: "response", id: c.id, command: c.type, success: true });
		else if (c.type === "get_available_commands") {
			// A file command whose description looks like this extension's: only the source tells them apart.
			if (mode === "filewhy") out({ type: "response", id: c.id, command: c.type, success: true, data: { commands: [{ name: "why", description: "simul-spheres: a file command named why", source: "file" }] } });
			// Another extension's `why`: only the description tells them apart.
			else if (mode === "otherwhy") out({ type: "response", id: c.id, command: c.type, success: true, data: { commands: [{ name: "why", description: "another extension's command", source: "extension" }] } });
			else if (mode.startsWith("nowhy")) {
				if (mode === "nowhy-err") process.stderr.write("\x1b[33mFailed to load extension ~/.omp/agent/extensions/simul-spheres.ts: boom\x1b[39m\nother line\n");
				out({ type: "response", id: c.id, command: c.type, success: true, data: { commands: [{ name: "model" }] } });
			} else out({ type: "response", id: c.id, command: c.type, success: true, data: { commands: [{ name: "model", source: "builtin" }, { name: "why", description: "simul-spheres: why this session", source: "extension" }] } });
		} else if (c.type === "get_available_models") {
			// omp answers after its background model refresh; `nomodels`: a refresh that never ends.
			if (mode === "failedmodels") out({ type: "response", id: c.id, command: c.type, success: false, error: "refresh failed" });
			else if (mode !== "nomodels") out({ type: "response", id: c.id, command: c.type, success: true, data: { models: [] } });
		} else if (c.type === "prompt") {
			if (mode === "prompt-error") {
				out({ type: "response", id: c.id, command: "prompt", success: false, error: "session stopped" });
				continue;
			}
			// The response comes before the handler ends; then the notify, then the prompt_result.
			out({ type: "response", id: c.id, command: "prompt", success: true });
			if (mode === "noresult") continue;
			await Bun.sleep(100);
			if (mode.startsWith("report-")) notify(JSON.stringify(report(mode.slice(7).replace("_", " "))));
			else if (mode === "badattach") notify(JSON.stringify({ ...report("applied"), attach: {} }));
			else if (mode === "badbundle") notify(JSON.stringify({ ...report("applied"), attach: { bundles: [{ sphere: "work" }], remove: [], settings: [], writes: [], warnings: [] } }));
			else if (mode === "noverdict") notify(JSON.stringify({ ...report("applied"), session: { model: { name: "studio/open" }, children: [] } }));
			else if (mode === "version-error" || mode === "startup-output") notify(JSON.stringify(report("applied")));
			else if (mode === "badjson") notify("{not json");
			else if (mode === "badversion") notify(JSON.stringify({ ...report("applied"), version: 52 }));
			else if (mode === "two") (notify(JSON.stringify(report("applied"))), notify(JSON.stringify(report("failed"))));
			if (mode === "models") notify(JSON.stringify({ ...report("applied"), flags: c.message }));
			if (mode === "agent") out({ type: "prompt_result", id: c.id, agentInvoked: true, status: "completed", sessionSettled: true });
			else out({ type: "prompt_result", id: c.id, agentInvoked: false, status: "completed", sessionSettled: true });
		}
	}
}
