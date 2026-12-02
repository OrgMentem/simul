# The spheres file

The spheres file defines which projects belong to each sphere and what omp
sessions in those projects get. The focus file selects which spheres to show.
Both files use JSON.

## 1. Files

| File | Path |
| --- | --- |
| Spheres file | `${XDG_CONFIG_HOME:-$HOME/.config}/simul/spheres.json` |
| Spheres file lock | The real spheres file path plus `.lock`. This folder holds a `pid` file. |
| Focus file | `${XDG_STATE_HOME:-$HOME/.local/state}/simul/focus.json` |
| Unsaved `simul edit` text | `${XDG_STATE_HOME:-$HOME/.local/state}/simul/edits/` |

Simul and the omp extension share the spheres file. Without one, they use no
spheres unless they can read [the old file](#6-seeding-and-the-old-file).

## 2. The spheres file

```json
{
  "version": 2,
  "owner": "tools",
  "spheres": [
    {
      "name": "source",
      "projects_folder": "~/source",
      "auto_adds": [
        { "kind": "folder", "value": "~/clients/shared" },
        { "kind": "remote", "value": "github.com/acme/*" },
        { "kind": "marker", "value": ".obsidian" },
        { "kind": "marker", "value": "kata:tools" }
      ],
      "modes": ["Work"],
      "also_use": ["papers"],
      "bundles": ["~/kits/review"],
      "allow": ["frontier"],
      "deny": ["client data"]
    },
    { "name": "papers", "projects_folder": "~/papers" }
  ],
  "placements": { "~/source/ledger": "papers", "~/source/fork": null },
  "lists": {
    "frontier": { "restricted": true, "items": ["model:*/frontier-*", "provider:example"] },
    "client data": { "items": ["tool:web_search", "mcp:notion", "skill:publish-*"] }
  },
  "editors": { "simul": {} }
}
```

| Key | Meaning |
| --- | --- |
| `version` | Use `2`. A reader treats a different value, invalid JSON, or a value other than an object as unavailable. |
| `owner` | `"tools"` or `"hand"`. A missing or unknown value means `"hand"`. See [Writing the spheres file](#5-writing-the-spheres-file). |
| `spheres` | An array in display order. If it is missing or is not an array, the file is unavailable. |
| `placements` | Maps a project path to a sphere name or `null` for **Other** by hand. A missing entry means **Auto**. An unknown sphere name reads as **Auto** and gets a report. |
| `lists` | Maps names to [lists](#lists-and-items). The default is empty. |
| `editors` | Maps editor names to their own objects. The default is empty. Other editors keep each object unchanged. |

Each sphere has these keys:

| Key | Meaning |
| --- | --- |
| `name` | One to 32 characters from `a-z`, `0-9`, `-` and `_`. Start with a letter or digit. A reader skips invalid names and keeps the first sphere of each name. |
| `projects_folder` | New projects go here. Projects under this folder join the sphere. Its `.agents` folder, if present, supplies the sphere's own bundle. Omit the key or use `null` for no projects folder. |
| `auto_adds` | An array of objects with `kind` and `value`. See [Which spheres hold a folder](#3-which-spheres-hold-a-folder). A reader reports and skips entries with an unknown kind or invalid value. |
| `modes` | Focus names that show this sphere. A reader keeps each nonempty string once and compares names exactly. |
| `also_use` | Names of spheres whose own bundle and extra bundles this sphere also uses. This does not include their settings, lists, auto-adds or `also_use`. A reader reports and skips unknown names. |
| `bundles` | Extra bundle folders. |
| `allow` | Names of restricted lists that this sphere allows. |
| `deny` | Names of lists that this sphere denies. The lists can be open or restricted. |
| `settings` | omp setting IDs and their values. omp skips unknown settings and settings that can select a model, change credentials or send text to another service. |
| `from` | `"seed"` or `"pattern"` if an editor created the entry that way. Omit it otherwise. |

Use absolute paths or paths that start with `~/` for folders and placements.
Missing arrays and `settings` on a sphere mean no entries. Readers ignore
unknown keys. Writers keep them unchanged unless you edit the whole file.

### Lists and items

A list name must have one to 64 characters. A list has an `items` array,
which defaults to empty, and a `restricted` boolean, which defaults to
`false`. Each item has the form `kind:pattern`. A reader reports and skips
invalid items.

| Kind | What the pattern matches | Wildcards |
| --- | --- | --- |
| `model:` | The model's `provider/id`, including its routed name. Matching ignores case and recognized thinking suffixes. A `provider:` item also matches that provider's models. | `*` matches any text. |
| `provider:` | The provider ID, with case. | `*` matches any text. Use `\*` for a literal star and `\\` for a literal backslash. |
| `tool:` | The tool name omp gives the call, such as `bash` or `mcp__notion_search`, with case. | `*` matches any text. Use `\*` for a literal star and `\\` for a literal backslash. |
| `skill:` | The skill name. | `*`, `?` and `[...]` match shell-style patterns. |
| `mcp:`, `agent:`, `extension:` | The exact name. | Any `*` makes the item invalid. |

A deny wins over an allow. If no deny matches, an item in any restricted
list needs a match in an allowed list. A restricted list still restricts
its items if no sphere names it. Other items stay open. See
[what a session gets](../guide/spheres-in-omp.md#what-a-session-gets).

## 3. Which spheres hold a folder

To check a folder, use its real path as an anchor. For a linked Git
worktree, also use the same relative path in the primary checkout. The
project root is the Git top-level folder of the active checkout, or the
folder itself outside Git. For placements, use the real project root and,
for a linked worktree, the primary checkout's root as project keys.

In normal paths, expand `~/`, remove repeated slashes, `.` segments and the
trailing slash, and resolve `..` segments. A path is under a folder if it
is the same path or starts with the folder path followed by `/`.

Each sphere keeps its best match. From first to last, the order is:

1. **Placement:** A project key matches a `placements` path in normal form, and the value names the sphere.
2. **Folder:** The `projects_folder` or a `folder` auto-add contains an anchor. A `folder` auto-add takes an absolute or `~/` path.
3. **Remote:** A `remote` auto-add matches any URL of any remote in the common Git configuration.
4. **Marker:** A `marker` auto-add names a path that exists relative to the active project root. It cannot lead outside that root. `kata:NAME` matches `[project] name = "NAME"` in the root's `.kata.toml`.

A deeper folder match comes first. Matches of the same kind and, for folders,
the same depth tie. The spheres file order breaks ties for display.

For a remote, strip the scheme and login name. Replace the first `:` in an
scp-style URL with `/`. Drop the port, trailing `/` and trailing `.git`.
Lowercase the host and keep the case of the path. For example,
`git@github.com:Acme/Tide.git` becomes `github.com/Acme/Tide`.
Use this `host/path` form for patterns. `*` matches any text.

Every match holds the folder. The first match is the **display sphere**.
Simul shows the card there, and `simul which --json` gives its name in
`in_sphere`. With no match, the card shows in **Other** and `in_sphere` is
`null`. A placement of `null` puts the project in **Other** by hand.
Automatic matches still supply denies in that case.

## 4. The focus

```json
{
  "version": 2,
  "mode": "Work",
  "modes": ["Work", "Personal"],
  "looks": { "Work": { "symbol": "briefcase.fill", "tint": "systemBlueColor" } },
  "spheres": ["source"],
  "at": 1800000000,
  "by": "my-hook"
}
```

| Key | Meaning |
| --- | --- |
| `version` | Write `2`. Readers also accept `1` but ignore its direct choice of spheres. |
| `mode` | Current Focus name, or `null` if none. Compare names exactly. |
| `modes` | Optional array of known Focus names. Keep each nonempty string once, in the writer's order. |
| `looks` | Optional map of Focus names to objects with `symbol` and `tint` strings. Ignore empty names and entries without either a valid symbol or tint. This key does not select spheres. |
| `spheres` | Optional array of names to show directly. Omit it or use `null` to let `mode` decide. |
| `at` | Time in Unix seconds. |
| `by` | Text that names the writer. |

If `spheres` is an array, show the known names it lists in file order.
Otherwise, show spheres whose `modes` include the exact `mode` string.
Show everything if the applicable rule selects no known name, or if the
focus file is missing or invalid. Check each card's display sphere, and let
the tool decide whether to show **Other** during a Focus.

Write the whole focus file to a temporary file in the same folder, then
rename it over the focus file. Do not take a lock. The last writer wins.
When writing `mode`, omit `spheres` to end a direct choice. Keep `modes` and
`looks` if you do not have new values for them. When writing `spheres`, keep
`mode`, `modes` and `looks`.

## 5. Writing the spheres file

A program writes only when `owner` is `"tools"`. It can create a missing
file with that owner. Edit a file with `owner: "hand"` in your own editor.

1. Follow symbolic links to the real file before you choose the lock and write paths.
2. Make the lock folder with one atomic `mkdir`. Write your process ID to `pid`.
3. If the lock exists, retry for up to two seconds. Break a lock only if its `pid` names a dead process. Take `<lock>.break` before checking and breaking it.
4. Read the file under the lock. Change only your own keys. If you prepared a change earlier, check the bytes under the lock before writing.
5. Write two-space indents and a final newline to a temporary file in the same folder. Rename it over the real file.
6. Remove the lock.

`simul edit` lets you change the whole text of a file that tools own. It
keeps the keys and values in your text, including unknown keys. It does
not put back keys that you removed. If the file changes while you edit,
the command leaves it unchanged and keeps your text separately.

## 6. Seeding and the old file

Simul can seed spheres from the project folders in its settings.
`simul import` reads omp's `domains.yml`. Both merge by the projects folder
in normal form. New names can take a numeric suffix when a name is in use.
An import can replace a seeded name if the imported name is free.
An import keeps existing keys and adds folder auto-adds that are missing.

If the spheres file does not exist, Simul checks for `simul/areas.json` and
`agent-areas/areas.json` under `${XDG_CONFIG_HOME:-$HOME/.config}` at start.
It converts a valid source once, keeps its owner, and reports entries it
could not convert or had to change. It leaves both old paths unchanged.
If the paths refer to different files with different content, or if the
source is invalid, Simul reports the problem and does not convert it.

If the destination volume does not support hard links, Simul stops
migration with `no_exclusive_create`. Simul leaves the old file unchanged.
The destination is `$XDG_CONFIG_HOME/simul/spheres.json` if you set
`XDG_CONFIG_HOME`, or `~/.config/simul/spheres.json` otherwise. If the path
is a symbolic link, its final target is the destination. Put the
destination on a volume that supports hard links, or write `spheres.json`
there by hand.

Once the spheres file exists, Simul uses it and does not merge later changes
from the old file. `simul edit` and `simul import` can also create the
converted file. Readers that do not write can use the conversion in memory.

The conversion uses the first valid folder as the projects folder unless
the old entry disables it. It makes the remaining folders into folder
auto-adds, and converts model restrictions and removed items into lists.
It preserves unknown keys.

## 7. What is outside this format

- For session policy, the `simul` command and `SIMUL_SPHERES`, see [Spheres in omp](../guide/spheres-in-omp.md).
- For setting up Focus or writing a Focus hook, see [Shown spheres and Focus](../guide/spheres-and-focus.md).
- Each editor controls its own interface and stores its own keys under `editors`.
