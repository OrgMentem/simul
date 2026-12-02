// Brief 4C1 probe extension (dev/spheres/design-history.md "A model list that grows" §1), linked into a lab by probes/grow.ts as `zz-grow.ts`:
// omp loads it after simul-spheres.ts and runs its session_start after simul-spheres' has returned (runner.ts awaits the
// handlers of each extension in load order). It records to $SIMUL_SPHERES_GROW, one JSON line each, from omp's own
// functions and never from simul-spheres:
// - `returned` (the main session's session_start): the time at which simul-spheres' session_start had returned.
// - `/grow-roles` (`roles`): for every role omp knows (MODEL_ROLE_IDS, getKnownRoleIds, the role keys of
//   retry.fallbackChains), `@role` through ctx.models.resolve, resolveRoleChain over the role's candidate pool and over
//   the chat pool, and omp's advisor pick over the chat pool: every model string, for the probe to search.
// - `/grow-refresh` (`refreshed`, brief 4C1 follow-up): omp's refresh of a changed models.yml, as the model picker runs
//   it (refreshIfStale); the size of getAvailable("all") before and after, whether it holds the model of
//   $SIMUL_SPHERES_GROW_LATER (JSON { text, model }), what that role text resolves to now (resolveModelRoleValue over the
//   text), and the mean time of one getAvailable("all").length over 20 calls: the count a prompt compares.
// No model call.
import * as fs from "node:fs";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { resolveAdvisorRoleSelection, resolveModelRoleValue, resolveRoleChain } from "@oh-my-pi/pi-coding-agent/config/model-resolver";
import { getKnownRoleIds, MODEL_ROLE_IDS, roleCandidatePool } from "@oh-my-pi/pi-coding-agent/config/model-roles";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";

type Model = { provider: string; id: string };
const str = (m: Model | undefined) => (m ? `${m.provider}/${m.id}` : null);

export default function growLate(pi: ExtensionAPI): void {
	pi.registerMessageRenderer("simul-spheres-grow", () => undefined);
	const out = process.env.SIMUL_SPHERES_GROW;
	const record = (r: Record<string, unknown>) => out && fs.appendFileSync(out, `${JSON.stringify({ at: Date.now(), ...r })}\n`);

	pi.on("session_start", (_event, ctx) => {
		if (ctx.agent.kind === "main") record({ event: "returned" });
	});
	pi.registerCommand("grow-roles", {
		description: "simul-spheres probe: record omp's resolution of every role",
		handler: async (_args, ctx) => {
			const settings = pi.pi.settings;
			const modelRegistry = ctx.modelRegistry;
			const chains = (lookup("retry.fallbackChains")?.get(settings) ?? {}) as Record<string, unknown>;
			const roles = [...new Set<string>([...MODEL_ROLE_IDS, ...getKnownRoleIds(settings), ...Object.keys(chains).filter(k => !k.includes("/"))])];
			const chat = modelRegistry.getAvailable();
			record({
				event: "roles",
				roles: Object.fromEntries(
					roles.map(role => [
						role,
						{
							at: str(ctx.models.resolve(`@${role}`)),
							chain: resolveRoleChain(role, settings, roleCandidatePool(role, settings, modelRegistry)).map(c => str(c.model)),
							chatChain: resolveRoleChain(role, settings, chat).map(c => str(c.model)),
						},
					]),
				),
				advisor: str(resolveAdvisorRoleSelection(settings, chat)?.model),
			});
		},
	});
	pi.registerCommand("grow-refresh", {
		description: "simul-spheres probe: refresh omp's model list after a changed models.yml",
		handler: async (_args, ctx) => {
			const modelRegistry = ctx.modelRegistry;
			const later = JSON.parse(process.env.SIMUL_SPHERES_GROW_LATER ?? "{}") as { text?: string; model?: string };
			const before = modelRegistry.getAvailable("all").length;
			const changed = await modelRegistry.refreshIfStale();
			const all = modelRegistry.getAvailable("all");
			const t0 = performance.now();
			for (let i = 0; i < 20; i++) void modelRegistry.getAvailable("all").length;
			const countMs = Math.round(((performance.now() - t0) / 20) * 100) / 100;
			const resolved = later.text ? str(resolveModelRoleValue(later.text, all, { settings: pi.pi.settings }).model) : null;
			record({ event: "refreshed", changed, before, after: all.length, hasModel: all.some(m => str(m) === later.model), resolved, countMs });
		},
	});
}
