// The questions canary's second extension: another author's, which knows
// nothing of Simul and asks through omp's documented ctx.ui. omp loads it
// before Simul's extension. Each answer goes to other.jsonl in
// SIMUL_CANARY_DIR; the composer's text goes to `draft` there.

import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

type FormAnswer = { data: Record<string, unknown> } | undefined;
type Ui = {
	select(title: string, options: (string | { label: string; description?: string })[]): Promise<unknown>;
	confirm(title: string, message: string): Promise<unknown>;
	input(title: string, placeholder?: string): Promise<unknown>;
	editor(title: string, text?: string): Promise<unknown>;
	askDialog(questions: object[]): Promise<unknown>;
	formDialog(html: string): Promise<FormAnswer>;
	getEditorText(): string;
};
type Ctx = { mode: string; ui: Ui };
type Api = {
	on(event: string, handler: (event: unknown, ctx: Ctx) => void): void;
	registerCommand(name: string, command: { description: string; handler: (args: string, ctx: Ctx) => Promise<void> }): void;
};

const DIR = process.env.SIMUL_CANARY_DIR!;
const DRAFT = path.join(DIR, "draft");
const log = (row: object) => fs.appendFileSync(path.join(DIR, "other.jsonl"), `${JSON.stringify(row)}\n`);

// One of each control that a form can hold, with and without a value of its own.
const EACH = `<form><h2>Part one</h2><fieldset><legend>Pick one</legend><label><input type="radio" name="one" value="a"> A</label><label><input type="radio" name="one" value="b" checked> B</label></fieldset>
<fieldset><legend>Pick some</legend><label><input type="checkbox" name="some" value="x" checked> X</label><label><input type="checkbox" name="some" value="y"> Y</label></fieldset>
<label>List <select name="list"><option value="1">First</option><option value="2" selected>Second</option></select></label>
<h2>Part two</h2><label>Count <input type="number" name="count" min="1" max="9" value="4"></label><label>Mail <input type="email" name="mail"></label>
<label>Words <textarea name="words">two
lines</textarea></label><input type="hidden" name="hidden" value="h"></form>`;

export default function (pi: Api) {
	let started: Ctx | undefined;
	let timer: Timer | undefined;
	pi.on("session_start", (_event, ctx) => {
		if (ctx.mode !== "tui") return;
		started = ctx;
		clearInterval(timer);
		timer = setInterval(() => {
			try {
				fs.writeFileSync(`${DRAFT}.tmp`, ctx.ui.getEditorText());
				fs.renameSync(`${DRAFT}.tmp`, DRAFT);
			} catch { /* between two sessions, or the folder went */ }
		}, 100);
	});
	pi.on("session_shutdown", () => clearInterval(timer));

	const command = (name: string, handler: (ctx: Ctx) => Promise<void>) =>
		pi.registerCommand(name, { description: `canary: ${name}`, handler: (_args, ctx) => handler(ctx) });
	command("asks", async ({ ui }) => {
		log({ select: await ui.select("Pick a colour", ["Red", { label: "Blue", description: "calm" }]) });
		log({ confirm: await ui.confirm("Deploy", "To production?") });
		log({ input: await ui.input("Branch name", "main") });
		log({ editor: await ui.editor("Message", "draft") });
		log({ questions: await ui.askDialog([{ id: "q", question: "Proceed?", options: [{ label: "Yes" }, { label: "No" }] }]) });
	});
	command("both", async ({ ui }) => {
		log({ both: await Promise.all([ui.select("First", ["1", "2"]), ui.select("Second", ["3", "4"])]) });
	});
	// With the context of the start, which this extension got before Simul's extension put its hub in.
	command("early", async () => {
		log({ early: await started!.ui.formDialog(`<form><label>Say <input name="say"></label></form>`) });
	});
	command("longtext", async ({ ui }) => {
		const text = String((await ui.formDialog(`<form><label>Text <textarea name="text"></textarea></label></form>`))?.data.text);
		log({ bytes: Buffer.byteLength(text), sha: createHash("sha256").update(text).digest("hex") });
	});
	command("samefields", async ({ ui }) => {
		const [{ parseHtmlForm }, { defaultFormData }] = await Promise.all([
			import("@oh-my-pi/pi-coding-agent/tools/html-form/parse"),
			import("@oh-my-pi/pi-coding-agent/tools/html-form/data"),
		]);
		const form = parseHtmlForm(EACH);
		const answer = await ui.formDialog(EACH);
		log({ fields: form.fields, defaults: defaultFormData(form), answer: answer?.data });
	});
}
