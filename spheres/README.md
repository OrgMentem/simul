# Spheres development

Simul and the optional omp extension share the spheres file. The `simul`
command inspects and edits it. The extension attaches bundles and applies
lists and settings to omp sessions. See [Spheres in omp](../docs/guide/spheres-in-omp.md)
for setup and use.

## Layout

Run the TypeScript files with Bun. The library uses Node built-ins and does
not import omp. The extension imports the library by relative path. Install
it as a symbolic link so omp can load those imports.

| Path | Contents |
| --- | --- |
| `../bin/simul` | The `simul` command |
| `install.sh` | Installer for the command and extension links |
| `src/` | Library and command support |
| `extension/simul-spheres.ts`, `extension/roles.ts` | omp lifecycle and the role and retry-chain adapter |
| `test/`, `../tests/fixtures/spheres/` | Bun tests and JSON fixtures shared with Simul's Luau tests |
| `probes/`, `scripts/`, `bench/` | Probes against omp, mutation checks, word checks and the touch benchmark |

`CONTRACT §N` in comments means section N of
[`docs/reference/spheres-file.md`](../docs/reference/spheres-file.md).
See [the design history](../dev/spheres/design-history.md) and
[contract changes](../dev/spheres/contract-changes.md) for past decisions.

## Library API

`src/index.ts` exports the library. Command diagnostics also use the support
modules below directly.

| Module | API |
| --- | --- |
| `paths.ts`, `anchors.ts` | `files` locates the files. `normalize`, `isUnder` and `depth` work on paths. `anchorsFor` resolves worktree paths; `projectFacts` collects facts used in membership. |
| `spheres-file.ts`, `which.ts` | `parseSpheresFile` and `readSpheresFile` parse the file or report why it is unavailable. `which` gives the holding spheres, allows, denies and display sphere. `whichExplain` adds the facts behind each match. |
| `focus.ts` | `readFocus` reads the focus file. `focusView` resolves it and `focusMatches` checks the display sphere. `writeFocus` sets the direct choice; `writeMode` sets a Focus and clears the direct choice. |
| `write.ts`, `edit.ts`, `spheres-check.ts`, `json-text.ts` | `withLock` and `updateSpheresFile` guard writes. `editSpheresFile` checks the edited text and refuses to replace a file that changed during the edit. `checkSpheresText` checks text and `layoutJson` formats it. |
| `seed.ts` | `seedMerge` merges seeded or imported entries without writing. |
| `plan.ts`, `apply.ts`, `bundle.ts` | `planStartup` calculates bundle and setting changes. `itemDecision`, `planPolicy` and `modelAllowed` evaluate lists. `Overrides` manages setting changes. `bundleModules` finds omp modules in a bundle. |
| `touch.ts`, `tree.ts` | `toolPaths`, `classify` and `transition` evaluate paths and narrow the session policy. The session tree shares that policy with normal subagents. |
| `policy-state.ts`, `why.ts` | Policy state, the bridge type and reports for `/why`. |
| `why-cli.ts`, `doctor.ts`, `rpc.ts`, `procs.ts` | Start, inspect and stop diagnostic omp sessions. |

## Policy bridge

The extension publishes `globalThis[Symbol.for("simul-spheres.policy")]`
for its main binding. The bridge has a version, binding, working folder,
policy state, optional reason, `modelAllowed(plain, routed?)`, `afterRoles(job)`
and, when the session needs a restart, `restart`. Pass the
literal `provider/id` as `plain`. Pass omp's routed name as `routed` only
for an upstream pin. The bridge holds no omp object. The extension replaces
the bridge when policy changes and removes it on disposal if it still owns
the bridge.

The feed uses `modelAllowed` to check startup model candidates. The policy
extension checks the current model in `before_agent_start`, rather than
changing it in `session_start`. The feed also publishes `sphere_policy`
for Simul's card mark. See [the feed format](../omp/FEED.md).

## Tests and probes

From the repository root, run `tests/spheres.test.sh`. To run only the Bun
tests, use `bun test spheres/test`. The shared fixtures cover parsing,
membership, policy, seeding, Focus and the projects folder.
Run the word check with `bun spheres/scripts/check-words.ts spheres`.

Run these commands from `spheres/`:

| Command | What it checks |
| --- | --- |
| `bun probes/run.ts` | Checks startup cases against the installed omp. `--model-calls` adds the subagent and isolated task cases and uses your omp credentials to call `anthropic/claude-haiku-4-5`. |
| `bun probes/oracle.ts` | Compares role and retry-chain choices with omp. It makes no model calls. |
| `bun probes/safety.ts` | Stops a diagnostic run and checks that an unrelated omp session stays alive. |
| `bun scripts/mutate.ts` | Checks that tests fail when expected guards change. |
| `bun scripts/mutate-probes.ts` | Checks that selected probes fail when expected guards change. |
| `--check` (both mutation scripts) | Checks only that the code of each mutation occurs once. It runs no tests or probes. |
| `bun bench/touch.ts` | Measures touch checks on a set of tool calls. |

The probes use temporary omp configuration. They do not stop processes by
name. They record process identities and start times so cleanup stops only
the processes they started and their descendants. Mutation scripts use a
temporary copy. `probes/launch.ts` keeps the terminal environment for an
interactive check.

## After an omp update

1. Run `bin/simul doctor` from the repository root. To check an installed link, add `--extension ~/.omp/agent/extensions/simul-spheres.ts` or use the link for your profile.
2. Run `bun probes/oracle.ts` from `spheres/` to check role and retry-chain choices.
3. Run `bun probes/run.ts --model-calls` from `spheres/` to check real startup and subagent behavior.
4. Run `bin/simul why DIR` from the repository root for a folder with an allow. Check the exit status and the policy report.

If a check fails, do not rely on the extension in that omp version.
