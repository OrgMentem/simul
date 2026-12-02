# The spheres file

Use the spheres file to define which [spheres](../guide/spheres-and-focus.md#shown-spheres-and-focus)
hold a project and what
[omp sessions get](../guide/spheres-in-omp.md#what-a-session-gets) there.
Use the focus file to select which spheres show. Both files use JSON.

## 1. Files

Find the files at these paths:

| File | Path |
| --- | --- |
| Spheres file | `${XDG_CONFIG_HOME:-$HOME/.config}/simul/spheres.json` |
| Spheres file lock | The real spheres file path plus `.lock`. The lock folder holds a `pid` file. |
| Unsaved `simul edit` text | `${XDG_STATE_HOME:-$HOME/.local/state}/simul/edits/` |

## 2. The spheres file

Use this structure to define spheres, placements and lists:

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
| `version` | Use `2`. Readers reject other versions, invalid JSON and values other than objects. |
| `owner` | `"tools"` or `"hand"`. Missing or unknown means `"hand"`. See [Writing the spheres file](#5-writing-the-spheres-file). |
| `spheres` | Array in display order. Readers reject a file without this array. |
| `placements` | Project paths mapped to sphere names or `null` for **Other** by hand. Missing entries mean **Auto**. Readers report unknown names and treat them as **Auto**. |
| `lists` | Maps names to [list definitions](#lists-and-items). The default is empty. |
| `editors` | Objects keyed by editor name. The default is empty. Each editor keeps other editors' objects unchanged. |

Use these keys for each sphere:

| Key | Meaning |
| --- | --- |
| `name` | One to 32 characters: `a-z`, `0-9`, `-`, `_`. Start with a letter or digit. Readers skip invalid names and keep the first sphere of each name. |
| `projects_folder` | Where new projects go. Projects below it join the sphere. Its `.agents` folder supplies the sphere's own bundle if present. Omit or use `null` for no projects folder. |
| `auto_adds` | Array of `kind` and `value` objects. Readers report and skip unknown kinds or invalid values. See [match order](#3-which-spheres-hold-a-folder). |
| `modes` | Focus names that show the sphere. Readers match names exactly and keep each nonempty string once. |
| `also_use` | Names of spheres that supply their own and extra bundles only. Readers report and skip unknown names. |
| `bundles` | Extra bundle folders. |
| `allow` | Array of names of restricted lists the sphere allows. |
| `deny` | Array of names of open or restricted lists the sphere denies. |
| `settings` | omp setting IDs and values. omp skips unknown settings and settings that can select models, change credentials or send text to another service. |
| `from` | `"seed"` or `"pattern"` if an editor creates the entry that way. Omit otherwise. |

Use absolute or `~/` paths for folders and placements. Missing arrays
and `settings` mean no entries. Readers ignore unknown keys. Writers
keep them unless you edit the whole file.

### Lists and items

Use list names of one to 64 characters. Each list has an `items` array
(empty by default) and a `restricted` boolean (`false` by default).
Write each item as `kind:pattern`. Readers report and skip invalid items.

| Kind | What the pattern matches | Wildcards |
| --- | --- | --- |
| `model:` | `provider/id` or the routed name. Matching ignores case and recognised thinking suffixes. | `*` matches any text. |
| `provider:` | Provider ID, with case. This item also matches models from that provider. | `*` matches any text. Use `\*` for a literal star and `\\` for a literal backslash. |
| `tool:` | The name omp gives the call, such as `bash` or `mcp__notion_search`, with case. | `*` matches any text. Use `\*` for a literal star and `\\` for a literal backslash. |
| `skill:` | Skill name. | `*`, `?` and `[...]` match shell-style patterns. |
| `mcp:`, `agent:`, `extension:` | Exact name. | Any `*` makes the item invalid. |

A deny wins over an allow. An item in any restricted list needs a match
in an allowed list, even if no sphere names the restricted list.
Other items stay open unless a deny matches.
At startup, a restricted skill glob stays closed unless an allowed
list names the exact same glob text. A deny still wins.

### Discovery

Use `editors.simul` to include or exclude a repository while
[Discovery](../guide/settings.md#spheres) is on. Use absolute or `~/` paths
after the colon and set each entry to `true`.

- `repo-in:PATH` includes a repository without an activity check.
- `repo-out:PATH` excludes a repository from Discovery and wins over `repo-in:`.
- `repos:NAME` no longer controls discovery for a sphere. Simul only reads it to pick the initial Discovery setting.

## 3. Which spheres hold a folder

Run `simul which PATH` to see the matches. Use the real folder path
as the first anchor. In a linked Git worktree, use the same relative
path in the primary checkout as the second anchor. For placements,
check the real project root first, then the primary checkout's root.
Use the active checkout's Git top-level folder as its project root.
Outside Git, use the folder itself.

To normalise a path, expand `~/`, resolve `..` and remove repeated slashes,
`.` segments and trailing slashes. A folder contains its own path and
paths that start with that path followed by `/`.

Each sphere keeps its best match in this order:

1. **Placement:** A normalised `placements` path matches a project root and names the sphere.
2. **Folder:** The `projects_folder` or a `folder` auto-add contains an anchor.
3. **Remote:** A `remote` auto-add matches any remote URL in the common Git configuration.
4. **Marker:** A `marker` auto-add names an existing path relative to the active project root.
   The path cannot lead outside that root. `kata:NAME` matches `[project] name = "NAME"` in the root's `.kata.toml`.

Deeper folder matches come first. Matches of the same kind tie unless
one folder is deeper. File order breaks ties for display.

Use `host/path` for remote patterns. `*` matches any text. Strip the
scheme, login and port. Use `/` for the first `:` in an scp-style URL.
Strip trailing slashes and then `.git`. Lowercase only the host.
For example, `git@github.com:Acme/Tide.git` becomes `github.com/Acme/Tide`.

Every match holds the folder. The first match is the **display sphere**.
Simul shows the card there and `simul which PATH --json` gives its name
in `in_sphere`. With no match or a `null` placement, Simul shows **Other**
and `in_sphere` is `null`. A `null` placement keeps denies from automatic matches.

## 4. The Focus

Use [the focus file](focus-file.md#the-focus-file) to report a Focus name or select spheres directly.

## 5. Writing the spheres file

Use your own editor for `owner: "hand"`. Programs write to files with
`owner: "tools"` and can create missing files with that owner.

1. Follow symbolic links to select the real file and its lock path.
2. Create the lock folder with an atomic `mkdir`. If it exists, retry for up to two seconds.
3. While you retry, break a lock only if its `pid` names a dead process:
    1. Create `<lock>.break` with an atomic `mkdir`. If it already exists,
       remove it only if `<lock>.break/pid` names a dead process. Then return to step 2.
    2. Write your process ID to `<lock>.break/pid`.
    3. Remove the main lock only if its `pid` still names the same dead process.
    4. Remove `<lock>.break`.
4. Once the main `mkdir` succeeds, write your process ID to its `pid`.
5. Read the file under the lock. For an edit you prepared earlier,
   compare the bytes with the original. Stop if they differ.
6. Change only your own keys.
7. Write a temporary file in the same folder with two-space indents and a final newline.
8. Rename it over the real file.
9. Once you hold the main lock, remove it on every exit, even if the bytes differ.

With [`simul edit`](../guide/spheres-in-omp.md#edit-the-spheres-file),
you can edit the whole text. The command keeps the keys and values
in your text, including unknown keys. It does not restore deleted keys.

## 6. Seeding and the old file

Seed spheres from Simul's project folder settings or import from omp's
`domains.yml` with `simul import`. Both merge by normalised projects folder.
If `projects_folder` is `null`, the first valid folder auto-add supplies
the match for import.
New names can take numeric suffixes when names are in use. Import can
replace a seeded name if the new name is free. It keeps existing keys
and adds missing folder auto-adds.

If `spheres.json` is missing, Simul checks `simul/areas.json` and
`agent-areas/areas.json` under `${XDG_CONFIG_HOME:-$HOME/.config}` at startup.
It converts a valid source once and reports changed or skipped entries.
It refuses an invalid source or two different files with different content.

Conversion keeps the file's owner and unknown keys. The first valid
folder becomes the projects folder unless the old entry disables it.
The rest become folder auto-adds. Model restrictions and removed items
become lists.

Simul leaves the old files unchanged. If the source changes after conversion,
Simul warns and keeps using `spheres.json` without a merge.
`simul edit` and `simul import` can also write the conversion.
Readers can use it without writing a file.

**The volume does not support exclusive creation of the spheres file**
means the destination volume does not support hard links.
The error code is `no_exclusive_create`.
For a symbolic link, check the volume of its final target.
Use a volume that supports hard links or write `spheres.json` by hand.
