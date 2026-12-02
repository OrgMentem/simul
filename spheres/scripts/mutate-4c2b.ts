// Check the terminal variables on launch and the word check's v1 exceptions.
import type { Mutation } from "./mutate.ts";

/** The family tests of one launch of test/launch-env.test.ts. */
const FAMILIES = ["TERM_PROGRAM (TERM_PROGRAM)", "TERN_* (TERN_PANE_SOCKET)", "KITTY_* (KITTY_WINDOW_ID)", "ITERM* (ITERM_SESSION_ID)", "WEZTERM* (WEZTERM_PANE)", "LC_TERMINAL* (LC_TERMINAL)", "TMUX* (TMUX_PANE)", "HERDR* (HERDR_ENV)", "TERMINFO (TERMINFO)", "COLORTERM (COLORTERM)"];
const noPane = (launch: string) => FAMILIES.map(f => `the lab launch ${launch} runs in no pane > ${launch}: no ${f.replace(" (", " variable (")}`);

export const LAUNCH_MUTATIONS: Mutation[] = [
	{ name: "ompEnv gives omp no variable of the caller's terminal (and so rpc and tui)", file: "probes/lab.ts", from: "\treturn launchEnv(env);", to: "\treturn env;", test: [...noPane("ompEnv"), ...noPane("rpc"), ...noPane("tui")] },
	{ name: "doctor gives omp no variable of the caller's terminal", file: "src/doctor.ts", from: "const env = launchEnv(made);", to: "const env = made;", test: noPane("doctor") },
	{ name: "tui keeps the env that ompEnv made", file: "probes/lab.ts", from: "\tconst env = ompEnv(lab, opts.env);\n\tenv.TERM", to: "\tconst env = { ...process.env, ...ompEnv(lab, opts.env) } as Record<string, string>;\n\tenv.TERM", test: noPane("tui") },
];

export const WORD_MUTATIONS: Mutation[] = [
	{ name: "the scanner exempts only named v1 inputs", file: "scripts/check-words.ts", from: "if (exempt.test(file)) return [];", to: "if (exempt.test(file) || file.includes(\"migration\")) return [];", test: "the retired names > only the named files may name v1 inputs" },
];
