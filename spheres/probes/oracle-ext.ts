// Oracle probe extension (dev/spheres/design-history.md "Restricted models" §8), linked into a lab by probes/oracle.ts; simul-spheres
// is not loaded. At the main session's session_start, for each case of $SIMUL_SPHERES_ORACLE_CASES, it
// replaces the policy twice over the same baseline: the fast plan (the extension's path) and the exact plan
// (`roleResolver(..., { exact: true })`, `planPolicy({ full: true })`, and one more pass that must write
// nothing). It appends the three policy settings after each, and the time of each, to
// $SIMUL_SPHERES_ORACLE_OUT, and undoes both. For the advisor it also records omp's advisor pick
// (resolveAdvisorRoleSelection) before the write over the chat pool without blocked models, and after the
// fast write over the whole chat pool. No model call.
import * as fs from "node:fs";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { resolveAdvisorRoleSelection } from "@oh-my-pi/pi-coding-agent/config/model-resolver";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { modelName, roleResolver } from "../extension/roles.ts";
import { planPolicy, POLICY_IDS, policyOverrides, spheresFileFrom, modelAllowed, type SettingHandle, type SettingView } from "../src/index.ts";

interface Case {
	name: string;
	spheresFile: unknown;
	allow: string[];
	deny: string[];
}

export default function oracle(pi: ExtensionAPI): void {
	pi.registerMessageRenderer("simul-spheres-oracle", () => undefined);
	pi.on("session_start", (_event, ctx) => {
		const out = process.env.SIMUL_SPHERES_ORACLE_OUT;
		const file = process.env.SIMUL_SPHERES_ORACLE_CASES;
		if (!out || !file || ctx.agent.kind !== "main") return;
		const settings = pi.pi.settings;
		const handle = (id: string) => lookup(id) as unknown as (SettingHandle & { type: string; get(s: unknown): unknown }) | undefined;
		const read = (id: string): SettingView | undefined => {
			const h = handle(id);
			if (!h) return undefined;
			return { kind: h.type === "array" ? "array" : h.type === "record" ? "record" : "other", value: h.get(settings), keep: [] };
		};
		const values = () => Object.fromEntries(POLICY_IDS.map(id => [id, structuredClone(handle(id)?.get(settings))]));
		for (const c of JSON.parse(fs.readFileSync(file, "utf8")) as Case[]) {
			const spheresFile = spheresFileFrom(c.spheresFile, "/nonexistent-home");
			const record: Record<string, unknown> = { name: c.name, before: values() };
			try {
				const chat = ctx.modelRegistry.getAvailable();
				const pickName = (pool: typeof chat) => {
					const sel = resolveAdvisorRoleSelection(settings, pool);
					return sel ? modelName(sel.model).routed : null;
				};
				const rule = planPolicy({ spheresFile, allow: c.allow, deny: c.deny, read });
				record.advisorBefore = pickName(chat.filter(m => modelAllowed(modelName(m), rule)));
				const policy = policyOverrides(settings, handle);
				let t = performance.now();
				policy.replace(() => planPolicy({ spheresFile, allow: c.allow, deny: c.deny, read, roles: roleResolver(settings, ctx.modelRegistry) }));
				record.fastMs = Math.round(performance.now() - t);
				record.fast = values();
				record.advisorAfter = pickName(chat);
				policy.undo();
				const exact = () => planPolicy({ spheresFile, allow: c.allow, deny: c.deny, read, roles: roleResolver(settings, ctx.modelRegistry, { exact: true }), full: true });
				t = performance.now();
				policy.replace(exact);
				const extra = exact();
				record.exactMs = Math.round(performance.now() - t);
				record.exact = values();
				record.extraWrites = extra.writes.map(w => w.id);
				policy.undo();
				record.after = values();
			} catch (error) {
				record.error = String(error);
			}
			fs.appendFileSync(out, `${JSON.stringify(record)}\n`);
		}
	});
}
