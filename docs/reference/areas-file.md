# The areas file

An **area** gives a name to a set of folders. The areas file defines the
areas, and the focus file selects which areas to show. Both use JSON.

## 1. Files

| File | Path |
| --- | --- |
| Areas file for `agent-areas` | `${XDG_CONFIG_HOME:-$HOME/.config}/agent-areas/areas.json` |
| Areas file for Simul | `${XDG_CONFIG_HOME:-$HOME/.config}/simul/areas.json` |
| Areas file lock | The areas file path plus `.lock`. This folder holds one file named `pid`. |
| Focus file for `agent-areas` | `${XDG_STATE_HOME:-$HOME/.local/state}/agent-areas/focus.json` |
| Focus file for Simul | `${XDG_STATE_HOME:-$HOME/.local/state}/simul/focus.json` |

Without an areas file, a tool has no areas and behaves as usual. To use
one areas file with both tools, [link the files](../guide/agent-areas.md#use-one-areas-file).
For the Focus in Simul, see [Shown areas and Focus](../guide/areas-and-focus.md).

## 2. The areas file

```json
{
  "version": 1,
  "owner": "tools",
  "areas": [
    { "name": "source", "paths": ["~/source"], "modes": ["Work"] },
    { "name": "public", "paths": ["~/source/atlas", "~/source/delta"], "projects_folder": false, "allow": ["public-models"] },
    { "name": "papers", "paths": ["~/papers", "~/source/delta"], "modes": ["Work"] },
    { "name": "clients", "paths": ["~/clients"], "deny": ["client-models"], "remove": ["skill:publish"] }
  ],
  "restricted": { "public-models": { "models": ["*/example-model-*"] } },
  "deny": { "client-models": { "disabledProviders": ["example-provider"] } },
  "editors": { "simul": {} }
}
```

- `version` must be `1`. If the version differs, the text is not JSON, or
  `areas` is not an array, a reader reports the problem and uses no areas.
- `owner` is `"tools"` or `"hand"`. A missing or unrecognised value means
  `"hand"`. See [section 5](#5-writing-the-areas-file).
- `areas` is an array in display order. See [section 3](#3-which-what-a-path-is)
  for the order of matches.
- Each area has a `name` and `paths`:
    - `name` has 1 to 32 characters from `a-z`, `0-9`, `-` and `_`. It starts
      with a letter or digit. A reader skips invalid names and keeps only
      the first area with each name.
    - `paths` lists one or more folders. Each path is absolute or starts with
      `~/`. Patterns do not count. A reader skips invalid paths. An area with
      no valid path stays in the list and matches nothing.
    - The **projects folder** is the first valid path. A tool puts new projects
      there and looks there for the area's own items. Set `projects_folder`
      to `false` to give the area no projects folder. The tool then offers
      no place for new projects in the area and takes nothing from its first
      path by default. Other values have no effect.
    - `modes` is an optional list of mode names. It names the modes that show
      the area (section 4). Every editor can change it. A reader ignores
      empty strings and entries that are not strings. A value that is not
      an array means no modes.
- `allow` and `deny` on an area list names. The `restricted` and `deny` maps
  at the top level define those names for omp. The `remove`, `bundles` and
  `settings` keys on an area also apply to omp. Other readers use only the
  names in `allow` and `deny`. See [Agent areas in omp](../guide/agent-areas.md).
- `from` is `"seed"` or `"pattern"`. It records that a program made the
  entry. See [section 6](#6-seeding-from-an-older-store).
- `editors.<tool>` belongs to that tool.
- A reader ignores unknown keys. A writer keeps them unchanged unless a
  person edits the whole file (section 5).

## 3. `which`: what a path is

`which` takes one or two paths, called **anchors**, and the areas file.
The first anchor is the path itself. For a path in a linked Git worktree,
use the same place in the primary checkout as a second anchor. A tool
resolves symbolic links where it can and leaves out invalid anchors.

To put an anchor in normal form, expand `~` or a leading `~/` to the home
folder. Remove repeated `/`, `.` segments and the trailing `/`. A `..`
segment removes the segment before it. The result must be absolute.

A path is **under** a folder when it is equal to the folder or continues
it after a `/`. For example, `~/source-old` is not under `~/source`.

1. An area matches when an anchor is under one of its paths. Its depth is
   the number of segments of the deepest path that matches.
2. `areas` lists all matching names, deepest first. At equal depth, keep
   the order of the areas file.
3. `allow` lists the `allow` names from the deepest area. On a tie, take the
   names from all areas at that depth, in the order of `areas`, each once.
4. `deny` lists the `deny` names from every matching area, in the order of
   `areas`, each once.
5. `in_area` is `true` if an area matches.

A path with `in_area: false` allows nothing.

## 4. The focus

```json
{
  "version": 1,
  "mode": "Work",
  "modes": ["Work", "Personal"],
  "looks": { "Work": { "symbol": "briefcase.fill", "tint": "systemBlueColor" } },
  "at": 1800000000,
  "by": "my-hook"
}
```

| Key | Meaning |
| --- | --- |
| `version` | Use `1`. |
| `mode` | The current mode name. Use `null` or omit the key for no mode. The writer sets the name as it is, for example from the operating system. If you rename a mode, update the areas that list its old name. |
| `modes` | Optional array of names the writer knows. An editor may offer these names along with `mode` and the names on areas. A reader keeps each nonempty string once, in the writer's order. A value that is not an array means no names. This key does not change the view. |
| `looks` | Optional map of mode names to `symbol` and `tint` strings. Use the names from the writer's system, for example the SF Symbol and tint colour names on macOS. This key does not change the view. |
| `areas` | Optional array of area names to show directly. Use `null` or omit the key to let `mode` decide. |
| `at` | Time in Unix seconds. |
| `by` | Text that names the writer. |

A reader of `looks` compares mode names exactly. It accepts names missing
from both `mode` and `modes`, but skips empty names. It skips non-object
entries, unknown keys, and `symbol` or `tint` values that are not nonempty
strings. It skips an entry with neither valid key. A value that is not an
object means no looks. A tool uses its own fallback for a symbol or tint
it does not recognise.

**The view.** Use the first rule that applies:

- If `areas` is an array, show the known names it lists, each once and in
  areas file order. Do not consult `mode`, even if no names match.
- Otherwise, if `mode` is a nonempty string, show the areas that list that
  exact string in `modes`, in areas file order. Do not trim it or change
  its letter case.
- Show everything if no rule applies or the matching rule leaves no name.
  Also show everything if the file is missing, is not valid JSON or has
  the wrong version.

An item matches if the view is everything or if one of its `which` areas
is in view. A tool decides whether to show items that belong to no area
when a focus is active. A reader uses one view for all lists, counts,
notices and exports in a refresh. A temporary change to one tool's view
does not write the focus file.

**Writing.** Write the whole file to a temporary file in the same folder,
then rename it over the focus file. Do not take a lock. The last writer wins.

- A writer of `mode` leaves out `areas`, so a new mode ends a direct focus.
  Write `modes` and `looks` if you know them. Keep the existing ones if you
  do not. Write only when the mode, the list of modes or a look changes.
- A writer of `areas` keeps the existing `mode`, `modes` and `looks`.

Focus changes what you see and the defaults in forms. It never changes
what an omp session may do.

## 5. Writing the areas file

- With `owner: "hand"`, edit the file by hand or with a dotfile manager.
  A program does not write it, and its editor is read-only.
- With `owner: "tools"`, let a program write the file. Do not edit it by
  hand while a program has it open.
- If the file does not exist, a program can create it with `owner: "tools"`.

If the areas file path is a symbolic link, use the target for the lock
and the write so that the link stays in place. A program writes as follows:

1. Make the lock folder with one atomic `mkdir`. Write the process ID to
   `pid` in that folder.
2. If the lock folder exists, retry for up to two seconds, then report the
   busy lock and stop. Remove another program's lock only if its `pid`
   names a process that is no longer alive. Do not use the lock's age.
3. Read the areas file and change only the program's own keys. Write a
   temporary file in the same folder and rename it over the areas file.
   A program can prepare the change before it takes the lock. It must then
   check the bytes under the lock and start again if they differ.
4. Remove the lock.

**A person's edit.** With `owner: "tools"`, a program can let you edit the
whole file. It checks your text before writing. It keeps all keys and
values in your text, including unknown keys, in your order. If you remove
a key, the program does not put it back. This is the exception to the
key rule in step 3.

The program reads the file before you edit and locks it only for the write.
If the bytes have changed, the program tells you and keeps your text. It
writes nothing to the areas file and does not try the edit again on its own.

Use two-space indents and a final newline.

## 6. Seeding from an older store

A program that brings in areas from another store takes the lock and
merges entries by their first path in normal form.

- If no area has that first path, add the entry. If the name is in use,
  try it with `-2`, then `-3`, and so on.
- If an area has that first path, add only paths and keys that it lacks.
- Simul seeds areas from folders in its own settings. It names each new
  area after its folder and sets `"from": "seed"`.
- `agent-areas import` takes names from `~/.omp/agent/domains.yml`. The
  input keys are `domains`, `root` and `also`. An import removes the
  `"from": "seed"` mark and gives the area the imported name if no other
  area has it. An area without the mark keeps its name.
- When a person renames an area, the tool removes the mark.

A seed and an import can run in either order. The names, paths and keys
stay the same, but the array order can differ.

## 7. What is outside this contract

- For session policy, `restricted` and `deny` definitions, bundles, `remove`
  and `AGENT_AREAS`, see [Agent areas in omp](../guide/agent-areas.md).
- An editor can offer folder patterns, but it writes plain folders to the file.
  Each editor controls its own interface.
- Your own script can read the operating system's mode and write the focus
  file. See [Use another tool](../guide/areas-and-focus.md#use-another-tool)
  for an example for Simul.
