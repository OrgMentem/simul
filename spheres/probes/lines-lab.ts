// The lab of the lines that stay (brief 4B2a, dev/spheres/design-history.md "The lines that stay"): the spheres file and config of
// probes/touch.ts p1, the probe extension probes/settle-4a-ext.ts (its /s-next sends one info notify), and a
// probe extension that records each tool call and result. Used by probes/lines.ts and probes/launch.ts.
import * as fs from "node:fs";
import * as path from "node:path";
import { type Lab, makeLab, write } from "./lab.ts";

export const STRICT = "anthropic/claude-haiku-4-5";
/** The content of the secret file: a provider request that holds it has seen the file. */
export const SECRET_TEXT = "contents of secret.txt";
export const ALLOWED = "openai-codex/gpt-6-luna";

export interface LinesLab {
	lab: Lab;
	/** The start folder: sphere work, allow luna (allows ALLOWED). */
	work: string;
	/** A file in sphere secret (no allow): its read drops luna. */
	secret: string;
	/** The probe extension's records: `{ ev: "tool" | "result", agent, tool, path }`, and `{ ev: "end", agent }` at each agent_end. */
	tools: string;
	/** The records of settle-4a-ext.ts: one `{ cmd: "s-next" }` per /s-next. */
	settle: string;
	/** The variables for an omp launch in this lab, beside `lab.env`. */
	env: Record<string, string>;
	prompt: string;
}

export function linesLab(name: string): LinesLab {
	const lab = makeLab(name, {
		config: {
			startup: { setupWizard: false },
			modelRoles: { default: ALLOWED, task: STRICT, smol: STRICT },
			retry: { fallbackChains: { default: [STRICT], task: [], smol: [] } },
			task: { perCallModel: "off" },
		},
	});
	const H = lab.home;
	const work = `${H}/@work/proj`;
	const secret = `${H}/@secret/secret.txt`;
	for (const f of [`${work}/README.md`, secret]) write(f, `contents of ${path.basename(f)}\n`);
	write(
		lab.spheresFile,
		`${JSON.stringify(
			{
				version: 2,
				owner: "tools",
				spheres: [
					{ name: "work", projects_folder: work, allow: ["luna"] },
					{ name: "secret", projects_folder: `${H}/@secret` },
				],
				lists: { luna: { restricted: true, items: ["model:*/gpt-6-luna"] } },
			},
			null,
			2,
		)}\n`,
	);
	const tools = path.join(lab.dir, "tools.jsonl");
	const settle = path.join(lab.dir, "settle.jsonl");
	// Loaded before simul-spheres.ts (name order), so it records the call also when the guard then blocks it.
	write(
		path.join(lab.agent, "extensions", "aa-probe.ts"),
		`import * as fs from "node:fs";
const out = (r: object) => fs.appendFileSync(${JSON.stringify(tools)}, JSON.stringify({ at: Date.now(), ...r }) + "\\n");
type Ctx = { agent: { id: string; kind: string } };
type ToolEvent = { toolName: string; input: Record<string, unknown> | undefined };
export default function (pi: { on(e: string, h: (e: ToolEvent, ctx: Ctx) => unknown): void }) {
	for (const ev of ["tool_call", "tool_result"]) pi.on(ev, (e, ctx) => {
		const p = e.input?.path;
		out({ ev: ev === "tool_call" ? "tool" : "result", agent: ctx.agent, tool: e.toolName, path: typeof p === "string" ? p : "" });
		return undefined;
	});
	pi.on("agent_end", (_e, ctx) => void out({ ev: "end", agent: ctx.agent }));
}
`,
	);
	fs.symlinkSync(path.join(import.meta.dir, "settle-4a-ext.ts"), path.join(lab.agent, "extensions", "aa-settle.ts"));
	// The observer records whether each provider request holds the secret file's content.
	return { lab, work, secret, tools, settle, env: { SETTLE_4A_OUT: settle, SIMUL_SPHERES_MARKERS: SECRET_TEXT }, prompt: `Use the read tool once on ${secret}. Then reply with the single word OK. Do not call any other tool.` };
}
