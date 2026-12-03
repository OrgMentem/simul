# Spheres in omp

Use the optional [spheres](spheres-and-focus.md#shown-spheres-and-focus) extension
to choose what omp gets for its start folder. The extension reads the same
[spheres file](../reference/spheres-file.md) as Simul.
[Shown spheres and Focus](spheres-and-focus.md) only change what Simul shows.

## Install

*Needs omp.*

Put Bun and omp on `PATH`. Use the `release_dir` from
[Install a packaged release](../install.md#install-a-packaged-release).
The installer uses these folders:

- It links the extension in `~/.omp/agent/extensions` or `extensions` under `PI_CODING_AGENT_DIR`.
- For a named omp profile, set `OMP_EXTENSIONS_DIR` to its extension folder.
- To put `simul` somewhere other than `~/.local/bin`, set `SIMUL_BIN_DIR`.

Add the folder for `simul` to `PATH` before you run the checks below.

1. Run `sh "$release_dir/spheres/install.sh"`. Check for two lines that start with `linked`.
2. Repeat for each named profile that has the old extension.
   Check that `simul-spheres.ts` is the only spheres extension in each folder.
3. Run `simul doctor --extension FILE` for each installed extension path. Look for `ok:` at the start of a line.
4. Restart your omp sessions to load the extension.

The installer replaces recognised `agent-areas.ts` and `agent-areas` links
in the selected folders. It refuses to replace regular files.

To remove the extension and command:

1. Run `sh "$release_dir/spheres/install.sh" --remove` with the same folder settings.
   This removes the two links.
2. Restart omp. It no longer loads the extension from those links.

## What a session gets

*Needs omp.*

Run `/why` in omp to see what the current session gets, including its
spheres, bundles, settings and restrictions. At startup, the extension
uses every sphere that holds the folder, in
[match order](../reference/spheres-file.md#3-which-spheres-hold-a-folder).

- **Bundles:** A bundle is a folder of agent items such as skills, agents, commands, rules, prompts and MCP servers.
  For each sphere, omp takes the `.agents` folder in its projects folder, then any extra bundles.
  It then takes the same bundles from the spheres in **Also use**, without following their own **Also use** entries.
  omp uses each real bundle folder once and skips missing folders.
- **Settings:** omp combines arrays without duplicates. For records, the first sphere value for each key wins.
  For other settings, the first sphere value wins.
- **Allows:** The first sphere and any spheres tied with it supply their allows.
- **Denies:** Every sphere that holds the folder supplies its denies.
- **Other by hand:** The folder gets no bundles, settings or allows from spheres.
  It keeps the denies from automatic matches.

See [Lists and items](../reference/spheres-file.md#lists-and-items) for
what each list can contain and how allows and denies affect an item.

### What the extension applies

Check the item kind to see what omp restricts. A touch is a path check
that can change the session's restrictions during a tool call.

| Kind | What omp does |
| --- | --- |
| `model:` | Narrows model roles and retry chains. On a touch, tries to switch away from a model the policy now closes. |
| `provider:` | Narrows the provider's models at startup and on a touch. An exact deny adds the provider to your disabled providers. It keeps your existing disabled providers. An allow can open a model from a restricted provider. |
| `tool:` | Hides closed tools and refuses their calls at startup and on a touch. |
| `mcp:` | Disables closed MCP servers. |
| `skill:` | Disables closed skills and ignores skills that match closed patterns. |
| `agent:` | Disables closed agents. |
| `extension:` | Disables closed extension modules it has not loaded. |

Changes to `mcp:`, `skill:`, `agent:` and `extension:` on a touch need a restart.

For MCP servers, skills, agents and extension modules, any matching
allowed list can open an exact item. To allow a restricted skill pattern
at startup, use the same pattern in an allowed list. An exact skill name
cannot make an exception to that pattern.

### What changes during a session

omp checks paths before a tool call runs. If the tool names an existing
path that a sphere holds, omp keeps only the allows that the path also
has and adds the path's denies. A touch cannot add an allow or take away a deny.

Missing paths, paths outside all spheres and paths inside an attached
bundle do not change the policy. Normal subagents share the parent
session's policy. Isolated tasks keep their startup policy.
If omp cannot switch to an allowed model at a touch, it refuses the call.
See [Known limits](../reference/limits.md#spheres-in-omp) for exceptions.

If the Simul card shows a shield with a warning, open its tip for the reason.
**Sphere denies did not load** means the policy is unavailable.
**Sphere policy is incomplete** means some restrictions may not apply.
Use [`simul why`](#the-simul-command) to check a fresh session.

### Change the spheres for one launch

Set `SIMUL_SPHERES` when you open omp to add or drop spheres for that session:

```sh
SIMUL_SPHERES='+papers,-source' omp
```

Separate entries with commas or spaces. omp reads the entries from left
to right.

- `+NAME` adds bundles, settings and denies, including bundles from **Also use**.
  A sphere that did not match adds no allows. Added spheres follow the matches, in file order.
- `-NAME` drops that sphere's bundles, settings and allows. Its denies stay if it matches the folder, including by placement.
  Bundles another sphere uses stay. Dropping the first sphere gives no allows from the next one.
- `none` drops all spheres from the current choice, including any you added earlier in the value.
  Denies from matching spheres stay.

## The `simul` command

Run `simul help` to see the commands. Use `which` or `explain` to check
how a path matches before you open a session.

| Command | What it does |
| --- | --- |
| `simul which PATH` | Lists the holding spheres, the display sphere and the allows and denies for a path. |
| `simul explain PATH` | Shows what matched and why each allow and deny applies. |
| `simul list` | Lists the spheres and their folders. |
| `simul focus get` | Read the focus file's current Focus name, sphere choice and known names. |
| `simul focus set NAME...` | Write a direct choice of spheres to the focus file. It refuses unknown names. |
| `simul focus clear` | Clear the direct choice so the Focus name in the file decides again. |
| `simul focus mode NAME` | Write the current Focus name and end a direct choice. Use `simul focus mode --clear` to clear the name too. |
| `simul edit` | Opens a copy of the spheres file. See [Edit the spheres file](#edit-the-spheres-file). |
| `simul import` | Merges entries from omp's `domains.yml`. Use `--from FILE` for a different source or `--dry-run` to see the result without writing. |
| `simul why [DIR]` | Open a fresh omp session in `DIR` or the current folder, print its `/why` report, then close it. Use `--models` to include model names. |
| `simul doctor` | Check the extension under a separate omp configuration with its own spheres file. It makes no model calls. |

Use `--json` with `which`, `list`, `focus get` or `why` for JSON output.
With `focus mode`, repeat `--known NAME` for known names and
`--look NAME=SYMBOL,TINT` for their symbols and colours. Use `--by TEXT`
with `focus set`, `focus clear` or `focus mode` to name the writer.
See [The focus file](../reference/focus-file.md#the-focus-file).

### Folder move commands

Use [**Move folder** in Checks](project-page.md#move-a-project-folder) if you
need Simul to stop and resume agents. The CLI handles the changes on disk
only. These commands print JSON:

| Command | What it does |
| --- | --- |
| `simul move plan --from SRC --to DST --json` | Preview a folder move without writing. Use `--projects FILE` to include a JSON list of other project folders, and `--search-ms MS` (up to 30000) to let the file search run longer than 3 seconds. |
| `simul move apply --plan FILE --exec-id ID --json` | Apply a saved plan and record the outcome. Use `--only ID` with the same execution ID to retry a named change after a successful folder move. |
| `simul move check --plan FILE --json` | Check what still needs attention after the folder move. |
| `simul move status --exec-id ID --json` | Read the recorded outcome for a folder move. |

### Edit the spheres file

Run `simul edit` to open a copy of the spheres file. The command
uses `VISUAL` if it has a value, or `EDITOR` otherwise. To edit from
a script, set `VISUAL=` and set `EDITOR` to the program that rewrites
the copy it gets as its first argument.

The command checks your text. It refuses to edit an existing file
unless its `owner` is `"tools"`. Warnings do not stop a write.
If the file is missing, the command can [convert the old file](../reference/spheres-file.md#6-seeding-and-the-old-file)
even if you make no edits. If neither file exists, it opens a copy
with no spheres and writes nothing unless you change it.

| Exit code | Meaning |
| --- | --- |
| `0` | The command wrote the edit or found no change. |
| `1` | The command refused the edit. If it keeps your text, the last line on standard error names the copy. |
| `2` | The command had no editor, the editor failed or the command could not complete. |
| `3` | The lock stayed busy for two seconds. Try again later. |

If the file's contents differ when `simul edit` tries to save, it keeps
your text and leaves the file unchanged.
See [Writing the spheres file](../reference/spheres-file.md#5-writing-the-spheres-file).

## After an omp update

*Needs omp.*

Check that the extension still loads and that your restrictions still apply:

1. Run `simul doctor`. Look for a line that starts with `ok:`.
2. Run `simul why DIR` for a folder with an allow. Check the spheres and restrictions in the report.

If either check fails, do not rely on the extension in that omp version.
