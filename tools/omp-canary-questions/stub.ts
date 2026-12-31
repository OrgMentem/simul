// The questions canary's fake model: an OpenAI-compatible server on a free
// port, which it prints. A prompt `CASE <NAME>` gets the tool calls of
// SCRIPT[NAME], one for each reply, and then a last text. What the model
// receives goes to model.jsonl in SIMUL_CANARY_DIR.

import fs from "node:fs";
import path from "node:path";

const MIXED = `<form><p>Intro text.</p>
<fieldset><legend>Database</legend><label><input type="radio" name="db" value="sqlite" checked> SQLite</label><label><input type="radio" name="db" value="pg"> Postgres</label></fieldset>
<fieldset><legend>Checks</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset>
<label>Days <input type="number" name="days" min="1" max="30"></label><label>Why <textarea name="why"></textarea></label><input type="hidden" name="v" value="7"></form>`;
const RADIO = `<form><fieldset><legend>Go?</legend><label><input type="radio" name="go" value="yes" checked> Yes</label><label><input type="radio" name="go" value="no"> No</label></fieldset></form>`;
const DECK = `<form><p>Which ones?</p><booldeck yes="Fix" no="Ignore"><card name="a"><p>First?</p></card><card name="b"><p>Second?</p></card><card name="c"><p>Third?</p></card></booldeck></form>`;
// Equal values in one group, and two controls of one name.
const ODD = `<form><fieldset><legend>Same values</legend><label><input type="checkbox" name="c"> One</label><label><input type="checkbox" name="c"> Two</label><label><input type="checkbox" name="c"> Three</label></fieldset>
<fieldset><legend>Where?</legend><label><input type="radio" name="w" value="here"> Here</label><label><input type="radio" name="w" value="other"> Other place</label><label>Which place <input name="w" value=""></label></fieldset>
<p>Prefilled:</p><input name="keep" value="as it was"></form>`;
const NAMES = `<form><label>B <input name="b"></label><label>A <input name="constructor" value="kept"></label></form>`;
const RULES = `<form><label>Name <input name="name" required></label><label>Code <input name="code" pattern="[A-Z]{3}" value="abc"></label></form>`;
const SECRET = `<form><label>Key <input type="password" name="k" value="hunter2"></label></form>`;
const CELL = `const r = await tool.ask({ html: ${JSON.stringify(RADIO)} }); print("CELL GOT " + JSON.stringify(r));`;

type Call = { name: string; args: unknown };
const ask = (html: string): Call => ({ name: "ask", args: { html } });
// Only a shell that ran it prints "approved-42": the text of the command, which a denial may quote, does not hold it.
const BASH: Call = { name: "bash", args: { command: "echo approved-$((40+2))" } };
const SCRIPT: Record<string, Call[]> = {
	MIXED: [ask(MIXED)],
	RADIO: [ask(RADIO)],
	TWICE: [ask(RADIO), ask(RADIO)],
	DECK: [ask(DECK)],
	ODD: [ask(ODD)],
	NAMES: [ask(NAMES)],
	RULES: [ask(RULES)],
	SECRET: [ask(SECRET)],
	CELL: [{ name: "eval", args: { language: "js", code: CELL } }],
	SUB: [{ name: "task", args: { context: "A test.", tasks: [{ task: "CASE CHILD", solutionSpace: "none" }] } }, ask(RADIO)],
	CONFIG: [{ name: "write", args: { path: "cfg://ask/notify", content: "on" } }],
	MCP: [{ name: "mcp__probe_book", args: {} }],
	BASH: [BASH],
	BASHTWICE: [BASH, BASH],
	WRITE: [{ name: "write", args: { path: "long.txt", content: "0123456789".repeat(300) } }],
};

type Message = { role: string; content: unknown };
const textOf = (content: unknown): string =>
	typeof content === "string" ? content : Array.isArray(content) ? content.map(part => part?.text ?? "").join("\n") : "";

const event = (more: object) => `data: ${JSON.stringify({ id: "c", object: "chat.completion.chunk", created: 1, model: "alpha", ...more })}\n\n`;
const delta = (value: object, finish: string | null = null) => event({ choices: [{ index: 0, delta: value, finish_reason: finish }] });

const LOG = path.join(process.env.SIMUL_CANARY_DIR!, "model.jsonl");
let calls = 0;
const server = Bun.serve({
	port: 0,
	hostname: "127.0.0.1",
	idleTimeout: 120,
	async fetch(request) {
		if (!request.url.endsWith("/chat/completions")) return Response.json({ object: "list", data: [{ id: "alpha", object: "model" }] });
		const { messages } = await request.json() as { messages: Message[] };
		const at = messages.findLastIndex(m => m.role === "user" && /CASE \w+/.test(textOf(m.content)));
		const name = /CASE (\w+)/.exec(textOf(messages[at]?.content))?.[1] ?? "";
		const results = messages.slice(at + 1).filter(m => m.role === "tool").map(m => textOf(m.content));
		fs.appendFileSync(LOG, `${JSON.stringify({ name, results })}\n`);
		const step = SCRIPT[name]?.[results.length];
		const reply = step
			? delta({ role: "assistant", tool_calls: [{ index: 0, id: `call_${++calls}`, type: "function", function: { name: step.name, arguments: JSON.stringify(step.args) } }] }) + delta({}, "tool_calls")
			: delta({ role: "assistant", content: `DONE ${name}` }) + delta({}, "stop");
		const usage = event({ choices: [], usage: { prompt_tokens: 10, completion_tokens: 5, total_tokens: 15 } });
		return new Response(`${reply}${usage}data: [DONE]\n\n`, { headers: { "content-type": "text/event-stream" } });
	},
});
console.log(server.port);
