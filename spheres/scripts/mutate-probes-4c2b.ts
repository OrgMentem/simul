// The mutations of brief 4C2B for scripts/mutate-probes.ts: one guard of the product for each kind of check of
// probes/run.ts, so each kind is shown to fail (dev/spheres/design-history.md "The README and the probes made true" §5). Each `checks` list is
// the set of FAILED checks of the run (by name, once per session that failed it), read and accepted one by one.
// Every run is the whole probe without model calls, except the child's, which runs `--model-calls child`.

const ALL: string[] = [];

// The names of the checks of probes/run.ts.
const SKILLS = "skills in the system prompt";
const MCP = "MCP servers started";
const EXTS = "extensions";
const SPHERES = "spheres, allow and deny of the start folder";
const WARN = "warnings";
const WRITES = "policy writes: the policy settings with a runtime write";
const ROLES = "roles default, task, advisor, smol, designer";
const CHAINS = "chains default, task, designer, openai-codex/gpt-6-astra";
const BLOCKED = "no role value and no chain entry that the rule of the start blocks";
const PROVIDERS = "providers: disabledProviders, and mistral among the available models and providers";
const env = (value: string, dir: string) => `SIMUL_SPHERES=${value} in $P/lab/home/${dir}/proj: spheres, allow, skills, MCP servers, warnings, and the role that no allowance blocks`;
const ENV_ALL = [env("+alpha", "@beta"), env("-beta", "@beta"), env("none", "@alpha"), env("-alpha", "@alpha"), env("+nope", "@beta"), env("+alpha,+alpha", "@beta")];
const FAULT = "every setting the extension can write equals its value with no spheres file (value, provenance, runtime override)";
/** beta, lite and private: the three starts with no allowance and no deny. */
const NO_ALLOW = (...checks: string[]) => [...checks, ...checks, ...checks];

export const RUN_MUTATIONS = [
	{ name: "run.ts: a remove of a skill", kind: "skills", file: "src/plan.ts", from: "(setting === \"task.disabledAgents\" ? removeAgents : setting === \"skills.ignoredSkills\" ? removeIgnored : removeDisabled).push(value);", to: "if (kind !== \"skill\") (setting === \"task.disabledAgents\" ? removeAgents : setting === \"skills.ignoredSkills\" ? removeIgnored : removeDisabled).push(value);", args: ALL, checks: [SKILLS] },
	{ name: "run.ts: a remove of an MCP server", kind: "MCP servers", file: "src/plan.ts", from: "(setting === \"task.disabledAgents\" ? removeAgents : setting === \"skills.ignoredSkills\" ? removeIgnored : removeDisabled).push(value);", to: "if (kind !== \"mcp\") (setting === \"task.disabledAgents\" ? removeAgents : setting === \"skills.ignoredSkills\" ? removeIgnored : removeDisabled).push(value);", args: ALL, checks: [MCP] },
	// alpha, beta and the linked worktree lose their MCP server and the entry; lite loses the entry (its MCP server is removed).
	{ name: "run.ts: the bundle in extensions", kind: "extensions", file: "src/plan.ts", from: "\taddAll(\"extensions\", sources.bundles.map(root => root.loadPath ?? root.path));\n", to: "", args: ALL, checks: [MCP, EXTS, MCP, EXTS, MCP, EXTS, EXTS, env("+alpha", "@beta"), env("+nope", "@beta"), env("+alpha,+alpha", "@beta")] },
	{ name: "run.ts: a linked worktree counts as its primary checkout", kind: "spheres", file: "src/anchors.ts", from: "return { anchors: [first, path.join(worktree.primary, rel)], worktree, repo };", to: "return { anchors: [first], worktree, repo };", args: ALL, checks: [SPHERES, SKILLS, MCP, EXTS, WARN, WRITES, ROLES, CHAINS] },
	{ name: "run.ts: a record setting of a settings block", kind: "settings blocks", file: "src/plan.ts", from: "Object.defineProperty(s.value, k, { value: v, writable: true, enumerable: true, configurable: true });", to: "", args: ALL, checks: ["alpha: the settings block is written; its two model-policy keys are not (modelRoles.default stays the config's)"] },
	// The two fault runs compare with a start with no spheres file, which now writes a setting too.
	{ name: "run.ts: no spheres file writes nothing", kind: "no spheres file equals no extension", file: "extension/simul-spheres.ts", from: "process.env.SIMUL_SPHERES_STARTUP = state.status;\n\t\t\tdelete process.env.SIMUL_SPHERES_MODULES;", to: "process.env.SIMUL_SPHERES_STARTUP = state.status;\n\t\t\thandle(\"skills.ignoredSkills\")?.override(settings, [\"mutated\"]);\n\t\t\tdelete process.env.SIMUL_SPHERES_MODULES;", args: ALL, checks: [FAULT, FAULT, "every setting the extension can write is equal"] },
	{ name: "run.ts: a normal child binds the bundle modules", kind: "what a child inherits", file: "extension/simul-spheres.ts", from: "const modules = await bind(pi, prior!.status === \"applied\" && role === \"child\" ? prior!.modules : [], cwd, missing);", to: "const modules = await bind(pi, [], cwd, missing);", args: ["--model-calls", "child"], checks: ["the child binds the main session's bundle modules", "the bundle module is bound once in the main session and once for the child"] },
	// alpha, the linked worktree and lite (alpha's block), and the two SIMUL_SPHERES=+alpha starts.
	{ name: "run.ts: a reserved setting gives a warning", kind: "warnings", file: "src/plan.ts", from: "\t\t\t\twarnings.push(`sphere ${name}: settings.${id} is model policy; use lists, allow or deny; skipped`);\n", to: "", args: ALL, checks: [WARN, WARN, WARN, env("+alpha", "@beta"), env("+alpha,+alpha", "@beta")] },
	{ name: "run.ts: a deny writes its providers", kind: "providers", file: "src/plan.ts", from: "{ denyAdd.push(exact); continue; }", to: "{ continue; }", args: ALL, checks: [WRITES, PROVIDERS] },
	// A write of an unchanged setting is refused, so the policy of every start that needs one fails: no role or chain is
	// written in beta, lite and private, and gamma's start fails as a whole (no trace spheres, no deny in force).
	{ name: "run.ts: only a changed setting is written", kind: "policy writes", file: "src/plan.ts", from: "\t\t\tif (Bun.deepEquals(s.value, s.base)) continue;\n", to: "", args: ALL, checks: [...NO_ALLOW(WRITES, ROLES, CHAINS, BLOCKED), SPHERES, WRITES, CHAINS, BLOCKED, PROVIDERS, ...ENV_ALL] },
	{ name: "run.ts: a role that reaches a blocked model is written", kind: "roles", file: "src/plan.ts", from: "if (input.roles.reach(role, live).every(allowedByPatterns)) continue;", to: "continue;", args: ALL, checks: [...NO_ALLOW(WRITES, ROLES, CHAINS, BLOCKED), ...ENV_ALL] },
	// beta, lite, private, and gamma (its deny pattern on the chain entry; the chain is then not written).
	{ name: "run.ts: a chain entry that names a blocked model leaves the chain", kind: "chains", file: "src/plan.ts", from: "\t\t\t\tif (kept.length !== chain.length) chains[key] = kept;\n", to: "", args: ALL, checks: [...NO_ALLOW(CHAINS, BLOCKED), WRITES, CHAINS, BLOCKED] },
];
