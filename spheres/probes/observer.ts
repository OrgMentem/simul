// Scratch observer for probes and `simul doctor`. Not part of the install.
// At session_start it appends one JSON line to $SIMUL_SPHERES_OBSERVE: the effective values, provenance
// and runtime-override state of the settings the extension writes, the skill names in the system
// prompt, and the providers of the available models. With $SIMUL_SPHERES_REQUESTS set, it appends the
// session and model string of every provider request there, the number of input items and a hash of the last one,
// and with $SIMUL_SPHERES_MARKERS (a comma list) whether the request's payload holds each marker. With
// $SIMUL_SPHERES_TURNS set, it appends one line there at each agent_end (the end of a turn).
import * as fs from "node:fs";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";

const IDS = [
	"extensions", "disabledExtensions", "skills.ignoredSkills", "task.disabledAgents", "skills.customDirectories",
	"modelRoles", "retry.fallbackChains", "disabledProviders",
	...(process.env.SIMUL_SPHERES_OBSERVE_IDS ?? "").split(",").filter(Boolean),
];

export default function observer(pi: ExtensionAPI): void {
	// Stay out of the startup deferral, like the extension under test.
	pi.registerMessageRenderer("simul-spheres-observer", () => undefined);
	// The model string of every provider request: ctx.model here is the model of that request (runner.ts emitBeforeProviderRequest).
	pi.on("before_provider_request", (event, ctx) => {
		const out = process.env.SIMUL_SPHERES_REQUESTS;
		if (!out) return undefined;
		const marks = (process.env.SIMUL_SPHERES_MARKERS ?? "").split(",").filter(Boolean);
		const payload = marks.length ? (JSON.stringify(event.payload) ?? "") : "";
		const found = marks.length ? { markers: Object.fromEntries(marks.map(m => [m, payload.includes(m)])), payloadChars: payload.length } : {};
		// What the request holds: the number of input items (Responses `input`) or messages (`messages`), and a hash
		// of the last one, so a probe can tell a request sent again in full from a new turn (dev/spheres/design-history.md "The touch rule
		// at run time" §4, a request in flight).
		const p = event.payload as { input?: unknown; messages?: unknown } | undefined;
		const items: unknown[] = Array.isArray(p?.input) ? p.input : Array.isArray(p?.messages) ? p.messages : [];
		const last = items.length ? Bun.hash(JSON.stringify(items[items.length - 1]) ?? "").toString(16) : null;
		fs.appendFileSync(out, `${JSON.stringify({ agent: ctx.agent, model: ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : null, at: Date.now(), n: items.length, last, ...found })}\n`);
		return undefined;
	});
	pi.on("agent_end", (_event, ctx) => {
		const out = process.env.SIMUL_SPHERES_TURNS;
		if (out) fs.appendFileSync(out, `${JSON.stringify({ agent: ctx.agent, at: Date.now() })}\n`);
	});
	// `/observe`: the same values now, and the marks of $SIMUL_SPHERES_OBSERVE_SKILLS in the system prompt now, as one
	// line with `event: "command"` (a probe compares two of them; doctor reads the marks after `/new`).
	pi.registerCommand("observe", {
		description: "probe observer: record the settings the extension writes",
		handler: async (_args, ctx) => {
			const out = process.env.SIMUL_SPHERES_OBSERVE;
			if (!out) return;
			const values: Record<string, unknown> = {};
			for (const id of IDS) values[id] = lookup(id)?.get(pi.pi.settings);
			const prompt = ctx.getSystemPrompt().join("\n");
			const marks = (process.env.SIMUL_SPHERES_OBSERVE_SKILLS ?? "").split(",").filter(Boolean);
			fs.appendFileSync(out, `${JSON.stringify({ event: "command", at: Date.now(), values, skills: Object.fromEntries(marks.map(m => [m, prompt.includes(m)])) })}\n`);
		},
	});
	pi.on("session_start", (_event, ctx) => {
		const out = process.env.SIMUL_SPHERES_OBSERVE;
		if (!out) return;
		const settings = pi.pi.settings;
		const values: Record<string, unknown> = {};
		for (const id of IDS) {
			const h = lookup(id);
			if (!h) continue;
			values[id] = { value: h.get(settings), provenance: h.provenance(settings), runtime: settings.hasRuntimeOverride(h) };
		}
		const prompt = ctx.getSystemPrompt().join("\n");
		const marks = (process.env.SIMUL_SPHERES_OBSERVE_SKILLS ?? "").split(",").filter(Boolean);
		const providers = [...new Set(ctx.modelRegistry.getAvailable().map(m => m.provider))].sort();
		fs.appendFileSync(
			out,
			`${JSON.stringify({
				agent: ctx.agent,
				cwd: ctx.cwd,
				values,
				skills: Object.fromEntries(marks.map(m => [m, prompt.includes(m)])),
				providers,
			})}\n`,
		);
	});
}
