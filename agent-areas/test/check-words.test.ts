import { afterAll, describe, expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const REPO = path.resolve(import.meta.dir, "..");
const SCRIPT = path.join(REPO, "scripts", "check-words.ts");
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "agent-areas-words-"));
afterAll(() => fs.rmSync(tmp, { recursive: true, force: true }));

/** A git repo in /tmp with one checked file of this repo, as it is or with one more line. */
function repoWith(extra: string | null): string {
	const dir = fs.mkdtempSync(path.join(tmp, "r-"));
	fs.mkdirSync(path.join(dir, "src"));
	const text = fs.readFileSync(path.join(REPO, "src", "which.ts"), "utf8");
	fs.writeFileSync(path.join(dir, "src", "which.ts"), extra === null ? text : `${text}${extra}\n`);
	Bun.spawnSync(["git", "init", "-q"], { cwd: dir });
	Bun.spawnSync(["git", "add", "-A"], { cwd: dir });
	return dir;
}
const run = (dir: string) => Bun.spawnSync(["bun", SCRIPT, dir]);

describe("the check of the words", () => {
	test("a copy of a checked file passes", () => {
		expect(run(repoWith(null)).exitCode).toBe(0);
	});
	for (const word of ["Domain", "grant", "registry", "neutral", "prohibited", "OMP_DOMAINS", "AGENT_DOMAINS_TRACE", "agent-domains", "~/@dev/agent-domains/src"])
		test(`one retired word in the copy fails the check: ${word}`, () => {
			const p = run(repoWith(`// the ${word} of a path`));
			expect(p.exitCode).toBe(1);
			expect(p.stdout.toString()).toContain(`src/which.ts:`);
		});
	test("a plain word is not checked", () => {
		expect(run(repoWith("// the base commit, a time limit, the route of a request, a listed command, /private/tmp")).exitCode).toBe(0);
	});
});

/** A git repo in /tmp with one file `name` that holds `text`. */
function repoWithFile(name: string, text: string): string {
	const dir = fs.mkdtempSync(path.join(tmp, "f-"));
	fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
	fs.writeFileSync(path.join(dir, name), text);
	Bun.spawnSync(["git", "init", "-q"], { cwd: dir });
	Bun.spawnSync(["git", "add", "-A"], { cwd: dir });
	return dir;
}
const OLD = ["with", "held"].join("");

// Brief 4C2B: the first shape of a restricted list, outside its notices (dev/agent-areas/design-history.md "The README and the probes made true" §3).
describe("the check of the first shape", () => {
	const fails: [string, string, string][] = [
		["the word of the first API", "README.md", `The rule keeps \`${OLD}\` model strings.\n`],
		["a definition with modelRoles in a JSON block", "README.md", '```json\n"restricted": {\n  "x": { "modelRoles": { "advisor": "a/b" } }\n}\n```\n'],
		["a definition whose braces open on the next lines", "README.md", '```json\n"restricted":\n{\n  "x":\n  {\n    "fallbackChains": { "task": ["a/b"] }\n  }\n}\n```\n'],
		["a deny with modelRoles in an inline code span", "README.md", 'Write `"deny": { "d": { "modelRoles": {} } }` there.\n'],
		["an inline code span before a fenced block", "README.md", 'Write `"deny": { "d": { "modelRoles": {} } }` there.\n\n```sh\necho\n```\n'],
		["a definition after a regular expression literal", "probes/p.ts", 'const re = /"/; const r = { restricted: { x: { modelRoles: {} } } };\n'],
		["a definition inside a template expression", "src/x.ts", "const t = `a ${JSON.stringify({ restricted: { x: { fallbackChains: {} } } })} b`;\n"],
		["the chain merge of brief 2", "README.md", "- Several allowances, in `which` order (deepest area first, CONTRACT §3 rule 3): chains take the model strings\n  of each restricted list in turn, each model string once. When two lists set the same role, the first list in that\n  order wins and the plan records a warning naming both.\n"],
		["a definition in the first shape in a probe", "probes/p.ts", 'const REG = {\n\trestricted: {\n\t\ttraining: { modelRoles: { advisor: "a/b" } },\n\t},\n};\n'],
		["a restricted list that sets a role", "README.md", "- `modelRoles`: the restricted list sets that role.\n"],
		["a sentence across two lines", "README.md", "With an allowance, the extension adds the\nmodel strings to the chains of the session.\n"],
		["model strings that go into a chain", "src/x.ts", "// the model strings go into the effective chain of each key.\n"],
		["an allowance that wins a role", "README.md", 'so the plan\'s "first allowance wins a role" rule holds.\n'],
		["the first-shape words with no word of replacing", "README.md", "The first shape adds model strings to roles.\n"],
	];
	for (const [name, file, text] of fails)
		test(`fails: ${name}`, () => {
			const p = run(repoWithFile(file, text));
			expect(p.exitCode).toBe(1);
			expect(p.stdout.toString()).toContain(`${file}:`);
		});
	const passes: [string, string, string][] = [
		["a notice that the first shape was replaced", "README.md", `The first shape (\`modelRoles\`, \`${OLD}\`) was replaced by brief 3C1; see "Restricted models".\n`],
		["today's shape", "README.md", '```json\n"restricted": { "x": { "models": ["*/a-*"] } },\n"deny": { "d": { "models": ["b/*"], "disabledProviders": ["c"] } }\n```\n'],
		["a config with modelRoles and chains outside a definition", "probes/p.ts", 'const config = { modelRoles: { advisor: "a/b" }, retry: { fallbackChains: { task: ["a/b"] } } };\nconst s = "restricted: {";\n'],
		["today's rule in a sentence", "README.md", "A role that reaches a blocked model is written; a deny wins over an allowance.\n"],
		["a test file keeps its first-shape case", "test/x.test.ts", 'const reg = { restricted: { x: { modelRoles: { advisor: "a/b" } } } };\n'],
		["a division, a template and a regular expression around today's shape", "src/x.ts", 'const a = b / 2; const c = `x ${a} y`; const re = /[{]/g;\nconst r = { restricted: { x: { models: ["a/*"] } }, deny: { d: { models: [`b/${a}`] } } };\n'],
	];
	for (const [name, file, text] of passes)
		test(`passes: ${name}`, () => {
			expect(run(repoWithFile(file, text)).exitCode).toBe(0);
		});
});
