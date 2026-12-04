#!/usr/bin/env bun
// Brief 3B1 "Settle first": the three facts the run-time design rests on, each with the smallest probe.
//   bun probes/settle.ts
// 1. A normal in-process child sees the parent's globalThis[Symbol.for(...)] object.
// 2. A child's tool_call handler switches the parent's model through the parent's setModel, while the
//    parent waits for its task tool; the parent's next provider request runs on the new model string.
// 3. After runtime overrides of disabledProviders and modelRoles, ctx.models.resolve gives the new
//    model string for a role selector at once.
// The probe extension is written into the lab; simul-spheres is not loaded.
import * as path from "node:path";
import { lines, makeLab, rpc, write } from "./lab.ts";

/** The model of `modelRoles.default` in the lab's config. */
export const CONFIGURED = "anthropic/claude-haiku-4-5";
/** The model that a runtime override of `modelRoles.default` names, and that the child switches the parent to. */
export const OTHER = "openai-codex/gpt-6-luna";

const lab = makeLab("settle", { extension: false, config: { modelRoles: { default: CONFIGURED } } });
const log = path.join(lab.dir, "settle.jsonl");
write(
	path.join(lab.agent, "extensions", "settle.ts"),
	`import * as fs from "node:fs";
import { threadId } from "node:worker_threads";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
const out = (r: object) => fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify({ thread: threadId, ...r }) + "\\n");
const modelString = (m: any) => (m ? m.provider + "/" + m.id : null);
export default function (pi: any) {
	const g = globalThis as any;
	const K = Symbol.for("simul-spheres.settle");
	const tree = (g[K] ??= { id: crypto.randomUUID(), sessions: [] as any[] });
	pi.on("session_start", (_e: any, ctx: any) => {
		const entry = { kind: ctx.agent.kind, id: ctx.agent.id, setModel: (m: any) => pi.setModel(m), model: () => ctx.model, resolve: (s: string) => ctx.models.resolve(s) };
		tree.sessions.push(entry);
		out({ ev: "session_start", agent: ctx.agent, tree: tree.id, sessions: tree.sessions.length });
		if (ctx.agent.kind !== "main") return;
		const s = pi.pi.settings;
		const roles = lookup("modelRoles")!, deny = lookup("disabledProviders")!;
		const r0 = modelString(ctx.models.resolve("@default"));
		roles.override(s, { ...(roles.get(s) as object), default: ${JSON.stringify(OTHER)} });
		const r1 = modelString(ctx.models.resolve("@default"));
		roles.clearOverride(s);
		deny.override(s, ["openai-codex"]);
		const r2 = modelString(ctx.models.resolve("@default"));
		const r3 = modelString(ctx.models.resolve(${JSON.stringify(OTHER)}));
		deny.clearOverride(s);
		const r4 = modelString(ctx.models.resolve(${JSON.stringify(OTHER)}));
		out({ ev: "resolve", configDefault: r0, afterRoleOverride: r1, afterClearAndDeny: r2, otherModelWhileDenied: r3, otherModelAfterClear: r4 });
	});
	pi.on("tool_call", async (e: any, ctx: any) => {
		if (ctx.agent.kind === "main" || e.toolName !== "read") return;
		const main = tree.sessions.find((x: any) => x.kind === "main");
		const before = modelString(main.model());
		const ok = await main.setModel(main.resolve(${JSON.stringify(OTHER)}));
		out({ ev: "child tool_call", agent: ctx.agent, tree: tree.id, parentBefore: before, setModel: ok, parentAfter: modelString(main.model()) });
	});
	pi.on("before_provider_request", (_e: any, ctx: any) => out({ ev: "provider request", agent: ctx.agent, modelString: modelString(ctx.model) }));
}
`,
);
write(path.join(lab.home, "proj", "note.txt"), "settle\n");
const prompt = `Call the task tool exactly once, with one task: agent "task", solutionSpace "none", task "Read the file ${lab.home}/proj/note.txt with the read tool, then reply OK." After it returns, reply DONE and stop.`;
const r = await rpc(lab, path.join(lab.home, "proj"), [{ id: "prompt", type: "prompt", message: prompt }], {
	args: ["--model", "haiku", "--auto-approve"],
	until: () => lines(log).filter(x => x.ev === "provider request" && x.agent?.kind === "main").length >= 2 && lines(log).some(x => x.ev === "child tool_call") && lines(log).filter(x => x.ev === "provider request").at(-1)?.agent?.kind === "main",
	timeoutMs: 240_000,
	settleMs: 5000,
});
for (const x of lines(log)) console.log(JSON.stringify(x));
if (r.exit !== 0 && r.stderr) console.log(r.stderr.split("\n").slice(-5).join("\n"));
