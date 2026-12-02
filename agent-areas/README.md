# agent-areas development

The library matches folders to areas and reads and writes the areas and focus
files. The `agent-areas` command lets you inspect and edit those files. The
omp extension loads each session's bundles and applies its model policy.
See [Agent areas in omp](../docs/guide/agent-areas.md) for setup and use, and
[The areas file](../docs/reference/areas-file.md) for the format.

## Layout

Run the TypeScript files directly with Bun. The library uses Node built-ins
and does not import omp. The extension imports the library by relative path.
Keep the installed extension as a symbolic link so omp can load those imports.

| Path | Contents |
| --- | --- |
| `src/index.ts` | Public library exports |
| `src/paths.ts`, `src/anchors.ts` | File locations, path normal form, symbolic links and Git worktrees |
| `src/areas-file.ts`, `src/which.ts`, `src/focus.ts` | Read and match areas and resolve the focus |
| `src/write.ts`, `src/seed.ts`, `src/edit.ts`, `src/areas-check.ts`, `src/json-text.ts` | Lock, merge, check and write the areas file |
| `src/plan.ts`, `src/apply.ts`, `src/bundle.ts` | Plan and apply the startup settings, bundles and model policy |
| `src/touch.ts`, `src/tree.ts` | Classify tool paths and apply policy across an omp session tree |
| `src/why.ts`, `src/why-cli.ts`, `src/doctor.ts`, `src/procs.ts` | Report session policy and manage diagnostic omp sessions |
| `bin/agent-areas` | Bun command |
| `extension/agent-areas.ts`, `extension/roles.ts` | Integration with omp |
| `test/`, `../tests/fixtures/agent-areas/` | Bun tests and the JSON fixtures shared with Simul's Luau tests |
| `probes/`, `scripts/`, `bench/` | Checks against omp, mutation checks, word checks and the touch benchmark |

`CONTRACT §N` in a comment means section N of
[`docs/reference/areas-file.md`](../docs/reference/areas-file.md).
See [the design history](../dev/agent-areas/design-history.md) for past decisions.

## Library API

Import from `src/index.ts`:

- `files` locates the areas file, its lock and the focus file. `normalize`,
  `isUnder` and `depth` work with paths without reading the disk.
- `parseAreasFile` and `readAreasFile` return an `AreasFile` with `present`
  and either its contents or a reason. `projectsFolderOf` returns the first
  valid path, or `null` if the area has no projects folder.
- `which` and `whichExplain` take anchors as input. The result gives `areas`,
  `allow`, `deny` and `in_area`. `whichExplain` also identifies the matching
  paths and anchors. Use `anchorsFor` and `canonicalAreasFile` when the inputs
  must account for symbolic links and linked Git worktrees.
- `readFocus` reads the focus file. `focusView` resolves it against an areas
  file and returns `null` for everything. `focusMatches` applies the view to an
  item. `focusMode`, `knownModes` and `focusLooks` read the mode and its metadata.
  `writeFocus` sets direct areas; `writeMode` sets a mode and clears direct areas.
- `seedMerge` produces a merged file from a seed or import without writing it.
  `updateAreasFile` takes the lock and applies a change only to a writable
  file. Use `withLock` for other synchronous writes that follow the format.
  `linkTarget` resolves the file to lock and replace when the path is a link.
- `checkAreasText` checks a person's edit, `layoutJson` formats it, and
  `editAreasFile` runs the editor and writes the result if the file still
  matches the copy that the edit started from.
- `planStartup` computes bundle and setting changes. `planPolicy` and
  `modelAllowed` compute and apply the model rule to a resolved model name.
  `Overrides` manages the settings changes. `bundleModules` finds the omp
  modules in a bundle. `toolPaths`, `classify` and `transition` are the steps
  of the touch rule.

## Tests

Run `bun test` from `agent-areas/`, or run `tests/agent_areas.test.sh`
from Simul's repository root. The tests cover the shared fixtures, disk I/O
in temporary folders, the startup plan, and the touch rule.

Run these commands from `agent-areas/`:

| Command | What it checks |
| --- | --- |
| `bun probes/run.ts` | Checks startup cases against the installed omp. Use `--model-calls` for the subagent and isolated task cases. Those cases use your omp credentials and call `anthropic/claude-haiku-4-5`. |
| `bun probes/oracle.ts` | Compares model choices in roles and retry chains with omp's own choices. It makes no model calls. |
| `bun probes/safety.ts` | Stops the diagnostics during a run and checks that an unrelated omp session stays alive. |
| `bun scripts/mutate.ts` | Checks that the tests fail when an expected guard changes. |
| `bun scripts/mutate-probes.ts` | Checks that selected probes fail when an expected guard changes. |
| `bun bench/touch.ts` | Measures the touch rule on a set of tool calls. |
| `bun scripts/check-words.ts` | Checks the words and the shape of restricted lists. |

The probes use temporary omp configuration. They do not stop processes by
name. They record the processes they start and their descendants, including
each process's start time, so cleanup can stop only those processes. The
mutation scripts change a temporary copy, not your working tree. Only
`probes/launch.ts` keeps your terminal's environment for an interactive check.

## After an omp update

Run these checks from `agent-areas/`. From Simul's repository root, first
run `cd agent-areas`.

1. Run `bin/agent-areas doctor`. To check the installed link, add
   `--extension ~/.omp/agent/extensions/agent-areas.ts` (or the link for your
   profile). Check that both starts load the bundle and that its rule stays
   after `/new`.
2. Run `bun probes/oracle.ts`. Check that model choices still match omp's.
3. Run `bun probes/run.ts --model-calls`. Check that the startup and subagent
   cases pass.
4. Run `bin/agent-areas why DIR`, with `DIR` in an area with an allowance.
   Check for exit status `0` and the expected policy.

If any check fails, do not rely on the model restrictions in that omp version.
