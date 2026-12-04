// Probe extension of the brief-4A settle step (probes/settle-4a.ts). Not part of the install.
// Commands that show a 30-line report on one surface each, every line with that surface's marker, and one
// command that records what a command handler can read in a main session. Each command appends one JSON line
// to $SETTLE_4A_OUT.
import * as fs from "node:fs";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const out = (r: Record<string, unknown>) => {
	const file = process.env.SETTLE_4A_OUT;
	if (file) fs.appendFileSync(file, `${JSON.stringify({ at: Date.now(), ...r })}\n`);
};

/** A report of `n` lines; each holds the marker and its line number. */
export const report = (marker: string, n = 30) => Array.from({ length: n }, (_, i) => `settle-4a ${marker} line ${String(i + 1).padStart(2, "0")} of ${n}`).join("\n");

export default function settle(pi: ExtensionAPI): void {
	pi.registerMessageRenderer("settle-4a", () => undefined);
	pi.registerCommand("s-info", { description: "settle 4A: notify info", handler: async (_args, ctx) => {
		ctx.ui.notify(report("MARKINFO"), "info");
		out({ cmd: "s-info", agent: ctx.agent });
	} });
	pi.registerCommand("s-warn", { description: "settle 4A: notify warning", handler: async (_args, ctx) => {
		ctx.ui.notify(report("MARKWARN"), "warning");
		out({ cmd: "s-warn", agent: ctx.agent });
	} });
	pi.registerCommand("s-msg", { description: "settle 4A: custom message, display true, no turn", handler: async (_args, ctx) => {
		pi.sendMessage({ customType: "settle-4a", content: report("MARKMSG"), display: true }, { triggerTurn: false });
		out({ cmd: "s-msg", agent: ctx.agent });
	} });
	pi.registerCommand("s-edit", { description: "settle 4A: the report in omp's editor dialog", handler: async (_args, ctx) => {
		const back = await ctx.ui.editor("settle 4A", report("MARKEDIT"));
		out({ cmd: "s-edit", agent: ctx.agent, closed: back === undefined ? "cancel" : "submit" });
	} });
	pi.registerCommand("s-next", { description: "settle 4A: one more info notice", handler: async (_args, ctx) => {
		ctx.ui.notify("settle-4a MARKNEXT one more status", "info");
		out({ cmd: "s-next", agent: ctx.agent });
	} });
	pi.registerCommand("s-big", { description: "settle 4A: notify of 2 MiB", handler: async (_args, ctx) => {
		const text = `settle-4a MARKBIG ${"x".repeat(2 * 1024 * 1024)} end`;
		ctx.ui.notify(text, "info");
		out({ cmd: "s-big", agent: ctx.agent, chars: text.length });
	} });
	pi.registerCommand("s-read", { description: "settle 4A: what a command handler can read", handler: async (_args, ctx) => {
		const tree = (globalThis as Record<symbol, any>)[Symbol.for("simul-spheres.tree")];
		const startup = (globalThis as Record<symbol, any>)[Symbol.for("simul-spheres.startup")];
		const began = performance.now();
		const models = ctx.models.list();
		const listMs = performance.now() - began;
		out({
			cmd: "s-read",
			agent: ctx.agent,
			hasUI: ctx.hasUI,
			mode: ctx.mode,
			model: ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : null,
			startup: startup ? { status: startup.status, spheres: startup.plan?.spheres ?? null } : null,
			tree: tree ? { allow: tree.state.allow, deny: tree.state.deny, start: tree.state.start, sessions: [...tree.sessions.keys()], rule: tree.rule } : null,
			models: models.length,
			providers: [...new Set(models.map(m => m.provider))].length,
			listMs: Math.round(listMs * 100) / 100,
		});
	} });
}
