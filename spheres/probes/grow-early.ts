// Brief 4C1 probe extension (dev/spheres/design-history.md "A model list that grows" §1), linked into a lab by probes/grow.ts as `aa-grow.ts`:
// omp loads it before simul-spheres.ts and runs its session_start first, so it arms its wait before any handler of
// simul-spheres can hold the start. It records to $SIMUL_SPHERES_GROW, one JSON line each, from omp's own functions and
// never from simul-spheres: `start` (the main session's session_start) and `settled` (when its own
// awaitInitialBackgroundRefresh ends: the end of omp's first refresh): isBackgroundRefreshPending(), the size of
// getAvailable("all"), whether it holds $SIMUL_SPHERES_GROW_MODEL, and what each role text of $SIMUL_SPHERES_GROW_ROLES
// (JSON, role → the config's text) resolves to over it (resolveModelRoleValue over the text, not over the settings in
// force). These are the premises of the probe. No model call.
import * as fs from "node:fs";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { resolveModelRoleValue } from "@oh-my-pi/pi-coding-agent/config/model-resolver";

export default function growEarly(pi: ExtensionAPI): void {
	pi.registerMessageRenderer("simul-spheres-grow-early", () => undefined);
	const out = process.env.SIMUL_SPHERES_GROW;
	const texts = JSON.parse(process.env.SIMUL_SPHERES_GROW_ROLES ?? "{}") as Record<string, string>;
	const target = process.env.SIMUL_SPHERES_GROW_MODEL ?? "";
	let abort: AbortController | null = null;

	pi.on("session_start", (_event, ctx) => {
		if (!out || ctx.agent.kind !== "main") return;
		const modelRegistry = ctx.modelRegistry;
		const snapshot = (event: string) => {
			const pending = modelRegistry.isBackgroundRefreshPending();
			const all = modelRegistry.getAvailable("all");
			const resolved = Object.fromEntries(
				Object.entries(texts).map(([role, text]) => {
					const m = resolveModelRoleValue(text, all, { settings: pi.pi.settings }).model;
					return [role, m ? `${m.provider}/${m.id}` : null];
				}),
			);
			const record = { event, at: Date.now(), pending, models: all.length, hasModel: all.some(m => `${m.provider}/${m.id}` === target), resolved };
			fs.appendFileSync(out, `${JSON.stringify(record)}\n`);
		};
		snapshot("start");
		abort = new AbortController();
		const signal = abort.signal;
		modelRegistry.awaitInitialBackgroundRefresh(signal).then(() => {
			if (!signal.aborted) snapshot("settled");
		});
	});
	pi.on("session_shutdown", (_event, ctx) => {
		if (ctx.agent.kind === "main") abort?.abort();
	});
}
