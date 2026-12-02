// The mutations of brief 4C2B (the lab launches in no pane; the check of the first shape), for scripts/mutate.ts. Each
// test list is the set that failed for the mutation, read and accepted one by one (dev/agent-areas/design-history.md "The README and the probes
// made true" §5).
import type { Mutation } from "./mutate.ts";

/** The family tests of one launch of test/launch-env.test.ts. */
const FAMILIES = ["TERM_PROGRAM (TERM_PROGRAM)", "TERN_* (TERN_PANE_SOCKET)", "KITTY_* (KITTY_WINDOW_ID)", "ITERM* (ITERM_SESSION_ID)", "WEZTERM* (WEZTERM_PANE)", "LC_TERMINAL* (LC_TERMINAL)", "TMUX* (TMUX_PANE)", "HERDR* (HERDR_ENV)", "TERMINFO (TERMINFO)", "COLORTERM (COLORTERM)"];
const noPane = (launch: string) => FAMILIES.map(f => `the lab launch ${launch} runs in no pane > ${launch}: no ${f.replace(" (", " variable (")}`);
const SHAPE = "the check of the first shape > ";
const FAILS = [
	"the word of the first API",
	"a definition with modelRoles in a JSON block",
	"a definition whose braces open on the next lines",
	"a deny with modelRoles in an inline code span",
	"an inline code span before a fenced block",
	"a definition after a regular expression literal",
	"a definition inside a template expression",
	"the chain merge of brief 2",
	"a definition in the first shape in a probe",
	"a restricted list that sets a role",
	"a sentence across two lines",
	"model strings that go into a chain",
	"an allowance that wins a role",
	"the first-shape words with no word of replacing",
].map(n => `${SHAPE}fails: ${n}`);

export const LAUNCH_MUTATIONS: Mutation[] = [
	{ name: "ompEnv gives omp no variable of the caller's terminal (and so rpc and tui)", file: "probes/lab.ts", from: "\treturn launchEnv(env);", to: "\treturn env;", test: [...noPane("ompEnv"), ...noPane("rpc"), ...noPane("tui")] },
	{ name: "doctor gives omp no variable of the caller's terminal", file: "src/doctor.ts", from: "const env = launchEnv(made);", to: "const env = made;", test: noPane("doctor") },
	{ name: "tui keeps the env that ompEnv made", file: "probes/lab.ts", from: "\tconst env = ompEnv(lab, opts.env);\n\tenv.TERM", to: "\tconst env = { ...process.env, ...ompEnv(lab, opts.env) } as Record<string, string>;\n\tenv.TERM", test: noPane("tui") },
];

export const SHAPE_MUTATIONS: Mutation[] = [
	{ name: "the check fails on the first shape", file: "scripts/check-words.ts", from: "process.exit(hits.length || shapes.length ? 1 : 0);", to: "process.exit(hits.length ? 1 : 0);", test: FAILS },
	{ name: "the check finds the word of the first API", file: "scripts/check-words.ts", from: "\tlines.forEach((l, i) => OLD_LIST.test(l) && hit(i, \"the word of the first API\"));\n", to: "", test: `${SHAPE}fails: the word of the first API` },
	{ name: "a key holds across a line break", file: "scripts/check-words.ts", from: "\t\tif (/\\s/.test(c)) {\n\t\t\ti++;", to: "\t\tif (/\\s/.test(c)) {\n\t\t\tif (c === \"\\n\") key = null;\n\t\t\ti++;", test: `${SHAPE}fails: a definition whose braces open on the next lines` },
	{ name: "the check reads inline code spans of the README", file: "scripts/check-words.ts", from: "\tfor (const s of prose.matchAll(/`([^`\\n]+)`/g)) parts.push({ code: s[1], at: s.index! + 1 });\n", to: "", test: [`${SHAPE}fails: a deny with modelRoles in an inline code span`, `${SHAPE}fails: an inline code span before a fenced block`] },
	{ name: "a definition of a deny counts too", file: "scripts/check-words.ts", from: "const DEFS = new Set([\"restricted\", \"deny\"]);", to: "const DEFS = new Set([\"restricted\"]);", test: [`${SHAPE}fails: a deny with modelRoles in an inline code span`, `${SHAPE}fails: an inline code span before a fenced block`] },
	{ name: "the scanner skips a regular expression literal", file: "scripts/check-words.ts", from: "if (c === \"/\" && (/^[(,=:[!&|?{};+\\-*%<>~^]?$/.test(prev)", to: "if (false && (/^[(,=:[!&|?{};+\\-*%<>~^]?$/.test(prev)", test: `${SHAPE}fails: a definition after a regular expression literal` },
	{ name: "the scanner reads the code of a template expression", file: "scripts/check-words.ts", from: "\t\t\t\tstack.push(TEMPLATE);\n\t\t\t\treturn k + 2;", to: "\t\t\t\tk += 2;", test: `${SHAPE}fails: a definition inside a template expression` },
	{ name: "the check knows the chain merge of brief 2", file: "scripts/check-words.ts", from: "\t/\\bchains? (take|takes|get|gets)\\b[^.;]*?\\bmodel strings?\\b/i,\n\t/\\b(two|several) (restricted )?lists set the same role\\b/i,\n", to: "", test: `${SHAPE}fails: the chain merge of brief 2` },
	{ name: "a sentence joins the lines of its paragraph", file: "scripts/check-words.ts", from: "\t\tpara.text += `${l} `;\n\t});", to: "\t\tpara.text += `${l} `;\n\t\tflush();\n\t\tpara = { text: \"\", at: starts[i + 1] ?? n };\n\t});", test: `${SHAPE}fails: a sentence across two lines` },
	{ name: "a notice needs a word of replacing", file: "scripts/check-words.ts", from: "/first shape/i.test(s) && /\\breplac(ed|es)\\b/i.test(s);", to: "/first shape/i.test(s);", test: `${SHAPE}fails: the first-shape words with no word of replacing` },
	{ name: "a notice is exempt", file: "scripts/check-words.ts", from: "\t\tif (!NOTICE(lines[i]) && !hits.has(i)) hits.set(i, why);", to: "\t\tif (!hits.has(i)) hits.set(i, why);", test: `${SHAPE}passes: a notice that the first shape was replaced` },
	{ name: "the tests keep their first-shape cases", file: "scripts/check-words.ts", from: "export const SHAPE_FILES = /^(README\\.md|probes\\/.+\\.ts|src\\/.+\\.ts)$/;", to: "export const SHAPE_FILES = /^(README\\.md|probes\\/.+\\.ts|src\\/.+\\.ts|test\\/.+\\.ts)$/;", test: `${SHAPE}passes: a test file keeps its first-shape case` },
];
