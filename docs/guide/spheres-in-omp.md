# Spheres in omp

Use the spheres extension to give omp the bundles, settings and lists for
its start folder. The extension uses the same [spheres file](../reference/spheres-file.md)
as Simul. [Shown spheres and Focus](spheres-and-focus.md) only changes what
you see in Simul, not what omp can use.

## Install

You need Bun and omp on `PATH`. Set `release_dir` as in
[Install a packaged release](../install.md#install-a-packaged-release).

1. Run `sh "$release_dir/spheres/install.sh"`.
2. Repeat the install for each named profile that has the old extension.
3. Check that `simul-spheres.ts` is the only spheres extension in each extension folder.
4. Run `simul doctor --extension FILE` with the path to each installed `simul-spheres.ts`. Check for `ok`.
5. Restart your omp sessions to load the extension.

The installer links the extension into `~/.omp/agent/extensions`, or into
`extensions` under `PI_CODING_AGENT_DIR` if you set it. For a named profile,
set `OMP_EXTENSIONS_DIR` to the profile's extension folder before you run
the installer. The installer puts `simul` in `~/.local/bin`. Set
`SIMUL_BIN_DIR` to use a different folder. Add that folder to `PATH` if
your shell cannot find `simul`.

When you upgrade, the installer removes the old `agent-areas.ts` and
`agent-areas` entries in the selected folders only if they are symbolic links.

To remove both links, run `sh "$release_dir/spheres/install.sh" --remove`
with the same folder settings. Then restart omp.

## What a session gets

At startup, omp considers every sphere that holds the start folder, in
[match order](../reference/spheres-file.md#3-which-spheres-hold-a-folder).

- **Bundles:** For each sphere, omp takes its own `.agents` folder and its extra bundles. Then it takes the own and extra bundles of each sphere in **Also use**, without following their **Also use** entries. omp uses each real bundle folder once and skips missing folders. A bundle can hold skills, agents, commands, rules, prompts and MCP servers.
- **Settings:** Arrays combine without duplicates. Records combine by key; the first value for a key wins. For other settings, the first value wins.
- **Allows:** The first sphere and any spheres tied with it supply their allows.
- **Denies:** Every sphere that holds the folder supplies its denies.
- **Other by hand:** The folder gets no bundles, settings or allows. It still gets the denies of every automatic match.

Use [lists](../reference/spheres-file.md#lists-and-items) to name items.
An item in a restricted list needs an allow. A deny always wins.

### What the extension applies

| Kind | At startup | On a touch |
| --- | --- | --- |
| `model:` | omp limits the models in roles and retry chains. | omp switches away from a newly blocked model before the tool runs. |
| `provider:` | omp limits the provider's models. An exact provider deny also disables the provider, without replacing your own disabled providers. A restricted provider can still have an allowed model. | omp applies the narrower choice of models. |
| `tool:` | omp hides a closed tool from the active tools and refuses its calls. | omp updates the active tools and refuses calls that the touch closes. |
| `mcp:` | omp disables closed MCP servers. | A new restriction or deny needs a restart. |
| `skill:` | omp disables closed skills and ignores skills that match closed patterns. | A new restriction or deny needs a restart. |
| `agent:` | omp disables closed agents. | A new restriction or deny needs a restart. |
| `extension:` | omp disables closed extension modules that it has not already loaded. | A new restriction or deny needs a restart. |

For MCP servers, skills, agents and extension modules, an exact item can
open through any allowed list that matches it. omp cannot make an exception
inside a skill pattern at startup. An allowed list must contain the same
pattern to open a restricted pattern.

### What changes during a session

A **touch** occurs when a tool names an existing path that a sphere holds.
omp checks the path before the tool runs. The session keeps only the allows
that the path also has and adds the path's denies. A touch never adds an
allow or removes a deny. Missing paths, paths in no sphere, and paths inside
an attached bundle do not change the policy.

If omp cannot switch to an allowed model, it refuses the tool call. Normal
subagents share the parent session's policy. An isolated task keeps its
start policy. See [Known limits](../reference/limits.md#spheres-in-omp).

A mark on the Simul card means some or all denies did not load. Open its tip for the reason, then use [`simul why`](#the-simul-command) to check a fresh session.

Use `/why` in omp to see the policy state, spheres, bundles, settings and
restrictions for the current session.

### Change the spheres for one launch

```sh
SIMUL_SPHERES='+papers,-source' omp
```

Separate entries with commas or spaces. omp reads them from left to right.

- `+NAME` adds the sphere's bundles, settings and denies, including bundles from **Also use**. It does not add its allows. The added spheres follow natural matches, in file order.
- `-NAME` drops the sphere's own bundles, settings and allows. Denies from a natural match stay, including a placement. A bundle that another sphere uses stays too. Dropping the first sphere does not grant allows from the next one.
- `none` clears the set that supplies bundles, settings and allows, including spheres added earlier in the same value. Denies from natural matches stay.

## The `simul` command

| Command | What it does |
| --- | --- |
| `simul which PATH` | Lists the holding spheres, the display sphere and the allows and denies for a path. |
| `simul explain PATH` | Shows what matched and why each allow and deny applies. |
| `simul list` | Lists the spheres and their folders. |
| `simul focus get` | Shows the current Focus name, sphere choice and known names. |
| `simul focus set NAME...` | Shows the named spheres directly. It refuses unknown names. |
| `simul focus clear` | Clears the direct choice so the current Focus decides again. |
| `simul focus mode NAME` | Sets the current Focus name and ends a direct choice. Use `focus mode --clear` to clear the name too. |
| `simul edit` | Opens a copy of the spheres file. See [Edit the spheres file](#edit-the-spheres-file). |
| `simul import` | Merges entries from omp's `domains.yml`. Use `--from FILE` for a different source or `--dry-run` to see the result without writing. |
| `simul why [DIR]` | Starts a fresh omp session in `DIR` or the current folder, prints its `/why` report, then closes it. Use `--models` to include model names. |
| `simul doctor` | Checks that the extension loads in a temporary omp configuration. It makes no model call and uses neither your spheres nor your omp settings. |

Use `--json` with `which`, `list`, `focus get` or `why` for JSON output.
For `focus mode`, use repeated `--known NAME` and `--look NAME=SYMBOL,TINT`
options to supply known names and their looks. Use `--by TEXT` with
`focus set`, `focus clear` or `focus mode` to name the writer. See
[The focus](../reference/spheres-file.md#4-the-focus) for the file fields.

### Edit the spheres file

`simul edit` uses a nonempty `VISUAL` or falls back to `EDITOR`. To edit
from a script, set `VISUAL=` and set `EDITOR` to a program that rewrites
the file it receives as its first argument.

The command checks the text and writes only to a file with `owner: "tools"`.
If the spheres file is missing and a valid v1 file exists, `simul edit`
converts it first. This creates `spheres.json` even if you make no edits.
If neither file exists, the command opens an empty file and writes nothing
unless you change it. Warnings do not stop a write.

| Exit code | Meaning |
| --- | --- |
| `0` | The command wrote the edit, or there was no change to write. |
| `1` | The command refused the edit. If the editor ran, the last line on standard error names the copy with your text. |
| `2` | No editor was set, the editor failed, or the command could not complete. |
| `3` | The lock stayed busy for two seconds. Try again later. |

An unsuccessful edit does not replace the file. If another tool writes the
file during an edit, the command refuses the write and keeps your text.
See [Writing the spheres file](../reference/spheres-file.md#5-writing-the-spheres-file).

## After an omp update

1. Run `simul doctor`. Check for `ok`.
2. Run `simul why DIR` for a folder with an allow. Check for the spheres and restrictions you expect.

If either check fails, do not rely on the extension in that omp version.
