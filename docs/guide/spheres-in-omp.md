# Spheres in omp

The optional spheres extension gives each omp session the bundles, settings
and restrictions for its start folder. It reads the same
[spheres file](../reference/spheres-file.md) as Simul. A tool that touches
another sphere can tighten the session's restrictions.
[Shown spheres and Focus](spheres-and-focus.md) only change what Simul shows.

## Install

The installer needs Bun and omp on `PATH` and the `release_dir` from
[Install a packaged release](../install.md#install-a-packaged-release).
The extension goes in `~/.omp/agent/extensions` (or `extensions` under
`PI_CODING_AGENT_DIR`). The `simul` link goes in `~/.local/bin`. The installer
replaces recognised `agent-areas.ts` and `agent-areas` links, not regular files.

- `OMP_EXTENSIONS_DIR` selects the extension folder for a named omp profile.
- `SIMUL_BIN_DIR` selects a different folder for `simul`.

1. Run `sh "$release_dir/spheres/install.sh"`.
2. Repeat for each named profile that has the old extension. Keep only
   `simul-spheres.ts` as the spheres extension in each folder.
3. Put `simul` on `PATH` and [verify each installed copy](#verify-the-installation).
4. Restart your omp sessions to load the extension.

To remove both links:

1. Run `sh "$release_dir/spheres/install.sh" --remove` with the same folder settings.
2. Restart omp to unload the extension.

### Verify the installation

A successful install prints two lines that start with `linked`.
Run `simul doctor --extension FILE` for each installed copy; success prints `ok:`.
The check needs the `script` command (on Linux, from util-linux) to give omp a terminal.

## What a session gets

In omp, `/why` reports the session's spheres, bundles, settings and
restrictions. At startup, the extension uses all spheres that hold the
folder, in [match order](../reference/spheres-file.md#3-which-spheres-hold-a-folder).
[ACP host](../reference/limits.md#acp-hosts) sessions get only part of this.

- **Bundles:** Bundles hold agent items such as skills, agents, commands,
  rules, prompts and MCP servers. For each sphere, omp takes `.agents` from
  its projects folder, then its extra bundles. It takes the same bundles
  from spheres in **Also use**, without following their **Also use** entries.
  Next, omp adds the [project bundles](kit.md#use-a-bundle-in-one-project) for the start folder, even in Other.
  omp uses each real bundle folder once and skips missing folders.
- **The Spheres skill:** with a readable spheres file, every session
  also gets the `spheres-kit` skill.
  It tells the agent how to read and change what sessions get, with
  `simul which`, `simul why` and `simul kit`. A Spheres release updates it.
  To turn it off, deny `skill:spheres-kit`.
- **Settings:** omp merges arrays without duplicates. The first sphere
  value wins for each record key and for each other setting.
- **Allows:** The first sphere and any spheres tied with it supply their allows.
- **Denies:** Every sphere that holds the folder supplies its denies.
- **Other by hand:** The folder gets no bundles, settings or allows from spheres.
  It keeps the denies from automatic matches.

See [Lists and items](../reference/spheres-file.md#lists-and-items) for
what each list can contain and how allows and denies affect an item.

### What the extension applies

A touch is a path check that can change restrictions during a tool call.

| Kind | What omp does |
| --- | --- |
| `model:` | Narrows model roles and retry chains. On a touch, tries to switch away from a model the policy now closes. |
| `provider:` | Narrows the provider's models at startup and on a touch. An exact deny adds the provider to your disabled providers without replacing them. An allow can open a model from a restricted provider. |
| `tool:` | Hides closed tools and refuses their calls at startup and on a touch. |
| `mcp:` | Disables closed MCP servers. |
| `skill:` | Disables closed skills and ignores skills that match closed patterns. |
| `rule:` | Disables every rule with the matching file name, without its extension. Keeps the existing `disabledExtensions` entries. |
| `agent:` | Disables closed agents. |
| `extension:` | Disables closed extension modules it has not loaded. |

Changes to `mcp:`, `skill:`, `rule:`, `agent:` and `extension:` on a touch need a restart.

For MCP servers, skills, rules, agents and extension modules, any matching allowed
list can open an exact item. A restricted skill pattern
[needs an exact pattern match at startup](../reference/spheres-file.md#lists-and-items).

For a new omp agent with a model you choose in Simul, the feed waits for
role setup only if the spheres extension applies a model policy.

### What changes during a session

omp checks paths before a tool call runs. If the tool names an existing
path that a sphere holds, omp keeps only the allows that the path also
has and adds the path's denies. A touch cannot add an allow or take away a deny.

Missing paths do not change the policy. Paths outside all spheres and
paths inside an attached bundle do not change it either, except where a
[project entry](../reference/spheres-file.md#project-entries) covers the
path: its denies apply. A search by an omp tool that goes into a
sphere's folder from above counts as a touch of that sphere. Normal subagents share the parent
session's policy. Isolated tasks keep their startup policy.
If omp cannot switch to an allowed model at a touch, it refuses the call.
See [Known limits](../reference/limits.md#spheres-in-omp) for exceptions.

The card's shield tip gives the reason for a policy warning:

- **Sphere denies did not load:** No policy is available. For example, the
  extension did not load but `spheres.json` exists. The shield is red.
- **Sphere policy is incomplete:** Some restrictions may not apply. The
  shield is red.
- **Sphere policy is incomplete** with an amber shield: a touch closed an
  MCP server, skill, rule, agent or extension module that omp loaded at
  startup, and the session can still use it. The tip names each item and
  the sphere of the touched file. A closed skill that the session did not
  load gives no shield. omp before 19.4.3 does not report its skills, so
  each closed skill then gives the shield.

A restart in the same folder does not close such an item: startup applies
only the denies of the start folder. To close it from the start, open the
agent in that sphere's folder, or add the sphere with `SIMUL_SPHERES`, as
the next section shows.

When there is no spheres file, the feed reports no policy configured.
The card shows no warning shield.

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

`simul help` lists the commands.

| Command | What it does |
| --- | --- |
| `simul which PATH` | Lists the holding spheres, the display sphere and the allows and denies for a path. |
| `simul explain PATH` | Shows what matched and why each allow and deny applies. |
| `simul list` | Lists the spheres and their folders. |
| [`simul focus`](../reference/focus-file.md#the-simul-focus-command) | Reads or writes the focus file. |
| `simul edit` | Opens a copy of the spheres file. See [Edit the spheres file](#edit-the-spheres-file). |
| `simul import` | Merges entries from omp's `domains.yml`. Use `--from FILE` for a different source or `--dry-run` to see the result without writing. |
| `simul why [DIR]` | Open a fresh omp session in `DIR` or the current folder, print its `/why` report, then close it. Use `--models` to include model names. |
| `simul doctor` | Check the extension under a separate omp configuration with its own spheres file. It makes no model calls. |

Use `--json` with `which`, `list` or `why` for JSON output.

### Kit list commands

These commands print JSON. Run `simul kit --help` for the request fields.

| Command | What it does |
| --- | --- |
| `simul kit rule-support` | Checks the installed omp profiles without starting omp. Lists the profiles that need an update and reports when the host keeps the compatible policy. |
| `simul kit plan REQUEST.json` | Previews the list change, the affected spheres and the item paths. Use `-` to read the request from standard input. |
| `simul kit apply PLAN_ID EFFECT_HASH --yes` | Applies the approved preview. Use the `id` and `effect` from `plan`. If the effect changes, review the new draft. |
| `simul kit undo PLAN_ID --yes` | Reverses the list edit without replacing unrelated changes. |

Set `op` to `deny`, `lift`, `allow`, `other-list` or `new-list`. `allow`
opens the item in one sphere. Give the item
file's absolute `path`. Add `name` if the file holds more than one item.
For a cell, give one sphere in `spheres` and omit `list`. Kit uses
`Off in NAME`. For another list, give its name in `list`.

To deny in one project only, give its folder in `inProjects` instead of
`spheres`. Kit writes a [project entry](../reference/spheres-file.md#project-entries)
and uses `Off in ~/PATH` for the cell. After a folder move, the cell
keeps the list that the entry already has. Projects in the same sphere
keep the item. Kit refuses any change that adds a project deny when an
omp profile has an extension that cannot read project entries.

If the spheres file has `owner: "hand"`, Kit needs local permission to
write through the owner. Use `simul kit consent grant REQUEST.json --yes`
to enrol the exact source, target and adapter. For a template or a file
with no deployment tool, use the **Copy edit** details in the plan.

Use the Kit commands to share rule denies. An earlier extension skips
raw `rule:` items in the root lists of a file that you replace by hand.

### Folder move commands

The CLI changes files on disk and prints JSON. Use
[**Move folder** in Checks](project-page.md#move-a-project-folder) to have
Simul stop and resume agents as part of the move.

If you plan a move with `--sphere` and `--projects-folder`, give `apply`
the same sphere name and projects folder. For example, suppose the `work`
sphere has `new` as its projects folder. Save the plan outside `old/app`:

```sh
simul move plan --from old/app --to new/app --sphere work --projects-folder new --json > plan.json
```

Review `plan.json`. To go ahead, run this command from the same folder with a new execution ID:

```sh
simul move apply --plan plan.json --exec-id move-app --sphere work --projects-folder new --json
```

| Command | What it does |
| --- | --- |
| `simul move plan --from SRC --to DST [--sphere NAME --projects-folder PATH] --json` | Preview a folder move without writing. Use `--projects FILE` to include a JSON list of other project folders, and `--search-ms MS` (up to 30000) to let the file search run longer than 3 seconds. |
| `simul move apply --plan FILE --exec-id ID [--sphere NAME --projects-folder PATH] --json` | Apply a saved plan and record the outcome. Use `--only ID` with the same execution ID to retry a named change after a successful folder move. |
| `simul move check --plan FILE --json` | Check what still needs attention after the folder move. |
| `simul move status --exec-id ID --json` | Read the recorded outcome for a folder move. |
| `simul move seal --exec-id ID --json` | End a pending folder move whose run has stopped, without touching the folders. Simul records that the move did not happen, or that its outcome is unknown when the move may have started. |
| `simul move recover --exec-id ID --json` | Finish a folder move whose outcome is unknown, as [**Recover** in Checks](project-page.md#move-a-project-folder) does. When the reply holds a confirmation digest, check the paths and session counts, then pass it with `--confirm DIGEST`. |

### Edit the spheres file

`simul edit` opens a copy of the spheres file in `VISUAL`, or `EDITOR` if
`VISUAL` is unset or empty. To edit from a script, set `VISUAL=` and set
`EDITOR` to a program that rewrites the copy it gets as its first argument.

The command checks your text. It refuses to edit an existing file
unless its `owner` is `"tools"`. Warnings do not stop a write.
If the file is missing, the command opens a copy with no spheres and
writes nothing unless you change it.

| Exit code | Meaning |
| --- | --- |
| `0` | The command wrote the edit or found no change. |
| `1` | The command refused the edit. If it keeps your text, the last line on standard error names the copy. |
| `2` | The command had no editor, the editor failed or the command could not complete. |
| `3` | The lock stayed busy. Try again later. |

If the file's contents differ when `simul edit` tries to save, it keeps
your text and leaves the file unchanged.
See [Writing the spheres file](../reference/spheres-file.md#5-writing-the-spheres-file).

## After an omp update

Run `simul doctor` to test the packaged extension. Use `simul why DIR`
for a folder with an allow to check its spheres and restrictions. If either
check fails, do not rely on the extension in that omp version.
