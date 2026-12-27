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

Simul and omp normally use the configured spheres file from the table.
If a Kit move takes that file or its folder to a new path, Simul saves a stable entry in the host state.
The entry applies only to the original configured path.
Readers use that entry before the configured path.
The move keeps a verified policy available until the entry points to the repaired file.
Until the move finishes, writers refuse to write the policy. Write again
after it finishes.

## 2. The spheres file

Use this structure to define spheres, placements, project entries and lists:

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
  "projects": { "~/source/tide": { "deny": ["client data"] } },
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
| `projects` | Project folders mapped to a project entry. See [Project entries](#project-entries). The default is empty. |
| `lists` | Maps names to [list definitions](#lists-and-items). The default is empty. |
| `editors` | Objects keyed by editor name. The default is empty. Each editor keeps other editors' objects unchanged. |

Use these keys for each sphere:

| Key | Meaning |
| --- | --- |
| `name` | One to 32 characters: `a-z`, `0-9`, `-`, `_`. Start with a letter or digit. Readers skip invalid names and keep the first sphere of each name. |
| `template_id` | A UUID that identifies a sphere in a template link or a Kit creation. Keep it when renaming the sphere. Omit it when adding a sphere by hand. |
| `projects_folder` | Where new projects go. Projects below it join the sphere. Its `.agents` folder supplies the sphere's own bundle if present. Omit or use `null` for no projects folder. |
| `auto_adds` | Array of `kind` and `value` objects. Readers report and skip unknown kinds or invalid values. See [match order](#3-which-spheres-hold-a-folder). |
| `modes` | Focus names that show the sphere. Readers match names exactly and keep each nonempty string once. |
| `also_use` | Names of spheres that supply their own and extra bundles only. Readers report and skip unknown names. |
| `bundles` | Extra bundle folders. |
| `allow` | Array of names of restricted lists the sphere allows. |
| `deny` | Array of names of open or restricted lists the sphere denies. |
| `settings` | omp setting IDs and values. omp skips unknown settings and settings that can select models, change credentials or send text to another service. |
| `from` | `"seed"` or `"pattern"` if an editor creates the entry that way. Omit otherwise. |
| `discover` | Simul's cards without agents for this sphere: `"none"`, `"git"` or `"folders"`. Omit for the default from Settings › Discovery. Simul reads another value as omitted; other readers ignore the key. See [Discovery](#discovery). |
| `logo` | Path of a PNG, JPEG, WebP or SVG that Simul shows for the sphere and for its projects without a logo or mark of their own. Simul reads a value that is not an absolute or `~/` path as omitted; other readers ignore the key. A folder move updates the path. |

Use absolute or `~/` paths for folders and placements. Missing arrays
and `settings` mean no entries. Readers ignore unknown keys. Writers
keep them unless you edit the whole file.

Readers report `auto_adds`, `bundles`, `also_use`, `allow` or `deny` that
is not an array, and `placements` that is not an object. `null` is
reported only for `allow` and `deny`.
Edit spheres makes no change while the file has a reported value.

In a link, only the field that cannot be read is affected. If the template's
value is bad, the child keeps its stored value for that field. A bad
`deny` in the template also starts the child's sessions with the policy state
`degraded`. If the
child's value is bad, the child gets the template's value and the file keeps
what you wrote. A bad `modes` or `settings` value in a link blocks nothing.
`simul edit` warns about such a value of the child.

### Based on

`editors.simul.based_on` maps a sphere name to its template. For example:

```json
{
  "clients": {
    "sphere": "dev",
    "template_id": "710c2349-7573-4a7a-ba7a-d8e23ce5a774",
    "child_id": "044023a2-f7a7-4006-b3d9-590aed48c720",
    "overrides": { "deny": { "add": ["client data"] } }
  }
}
```

The child gets the template's own bundle first, followed by the template's
extra bundles and the bundles from its **Also use** list. The child gets these
as ordered paths. It also gets `allow`, `deny`, `modes`, `settings` and `discover`.
Its projects folder, auto-adds, name and logo stay its own. It can add its own **Also use**
links.
List exceptions use `add` and `remove`. Use `order` to put named entries first.
Bundle exceptions match the resolved path, not its spelling. Moving a folder
also moves its bundle paths and exceptions in a linked policy.
Setting exceptions use `set` and `remove`.
To set `discover` to the default, use `null` as its exception.

Simul, the CLI and omp use the same resolver. A manual change to the template
also changes its dependants. Tools publish the effective fields for all linked
spheres in one file replacement. Tools refuse cycles. Each sphere in a link
has its own `template_id`. The link records the parent’s ID as `template_id`
and the child’s ID as `child_id`. Both IDs must match unique spheres with
the recorded names. A missing ID, duplicate ID or replacement sphere keeps
the child's stored policy until you choose **Use**.
If one `simul edit` save deletes a template and changes its child, the child
keeps the explicit edits. Unchanged fields keep their last effective values.
If the same save edits a child field and an exception, the writer keeps
independent choices. It refuses conflicting choices for the same field.

The writer records the ordered bundle sources under
`editors.simul.bundle_sources`, keyed by the child's `template_id`.
Each entry gives a `path` and a `role` of `own` or `extra`.
One path can have both roles. Omp expands each role in order and then removes
duplicate attachments. This keeps the order that decides which item wins
when two bundles use the same name.

**Break link** keeps the bundle paths and their source roles. The child keeps
the last published roles if its template disappears. The resolver uses only
paths that still appear in the child's `bundles`. Older readers ignore this
list and use their normal rule for explicit paths.

In project setup, **Adjust** changes only the entries you edit. Other entries
still follow the template. If a new draft opens access, review **Now allowed**
before you choose **Create**. For a linked sphere, pass the plan ID you saw
as `adjustFrom` with the `adjusted` row in a `new-sphere` request.
If the template disappears before **Create**, **Keep edits** reviews an unlinked
sphere with the edits from **Adjust**. **Discard edits** lets you choose a new template.
Simul checks the project folder it will open, not just the sphere's projects
folder. If that project does not yet exist, the review shows a kit estimate
and names the unchecked folder.
If Git initialization can change access, the review shows both choices.
The review also shows the old and new order if the same source paths change order.
In Spheres, **Create** makes the projects folder if it does not exist.
**Open omp** starts a session separately. Simul still makes the project at Send.
Kit records each sphere it creates under `editors.simul.sphere_creations`,
keyed by its `template_id`. Undo requires the record and the same ID on the row.
Undo refuses to remove a folder that contains new files or that another
sphere starts to use after creation. If you interrupt Undo and make a new
folder at the same path, recovery does not touch the new folder.
Before Undo writes policy, **Put back** can restore a folder that Undo moved.
If a new folder blocks **Put back**, **Cancel Put back** returns to Undo.
Choose **Keep disk as it is** to stop recovery without changing the policy
or folders. Kit shows the path of each folder that Undo moved and kept.

If creation stops, choose **Keep as is** to leave the file unchanged when the
journal offers that choice. You can then review a new draft without finishing
the interrupted change.

Use **Break link** in Kit to keep the current policy and bundle paths without
future changes from the template. The child's own **Also use** links still work.
Undo cannot restore a live link to a template that no longer exists.
Undo leaves later template changes in place. It restores the original file
bytes if those bytes still contain the current policy. Otherwise, it writes
the current policy so that a later template loss cannot reopen access.

A new sphere that takes a missing template's name does not reconnect its old
children. They keep the last published policy even after a direct file edit.
When Kit shows **Previous template**, choose **Use** beside its name to review
the link. To choose another template, use `kit plan` with the `relink` operation.
The plan names the affected spheres and shows what changes in their projects.
It names added and removed tool, provider and model patterns separately.
The pattern text does not prove which items exist in a running session.

### Project entries

A project entry can supply bundles, deny items or do both:

| Key | Meaning |
| --- | --- |
| `deny` | Array of names of open or restricted lists that the folder denies. |
| `bundles` | Array of bundle folder paths for new sessions. Use absolute paths or paths that start with `~/`. |

Choose a project folder for `bundles`. Do not use your home folder, a sphere's projects folder
or a folder that contains either one.

The entry applies to every path in its folder, also when the folder is in
no sphere. In a linked Git worktree, the entry of the primary checkout
applies too. In an ovnfs checkout, so does the entry of its source folder. The denies of the entry join the denies of every sphere that
holds the folder. A project entry has no `allow`.

A session loads project bundles only at startup. The usual list rules still apply.
A running session applies only the denies when a tool reads a path in the folder, or when a search
by an omp tool goes into the folder from above. [Known limits](limits.md) lists the paths in a shell
command that it does not see.

Readers report an unknown list or an invalid entry. If the entry holds the
start folder, the session starts with the policy state `degraded`. If
`projects` is not an object, every session starts `degraded`.

An extension without the capability `project-deny-v1` ignores `projects`
and loads what an entry denies. Kit refuses a change that adds a project
deny unless the extension of every omp profile on the host has that
capability. That includes an item added to a list that an entry
denies, a Restore, an Undo that puts a deny back, and the import of a
spheres file on a new host. While an entry denies, Kit makes no change to
the spheres file on a host that lacks the capability. A lift of a
project's own list must not change a list that a sphere or another
project uses.

A folder move takes each entry, placement, projects folder and folder rule of
the moved folder to its new path. Until the move repairs the spheres file, a
session that starts in the folder reads them at the folder's current place, and
a linked worktree keeps their denies. The repair waits until each worktree of
the folder is repaired. If the new path already
has an entry, the move stops before it moves the folder. It also stops first
when it cannot write its repair: the file has `owner: "hand"`, or a placement
already names the new path. The preview gives the reason.

### Lists and items

Use list names of one to 64 characters. Each list has an `items` array
(empty by default) and a `restricted` boolean (`false` by default).
Write each item as `kind:pattern`.
Readers report a `restricted` value that is not a boolean and treat the list
as open. A session then starts with the policy state `degraded`. Readers report and skip invalid items.

| Kind | What the pattern matches | Wildcards |
| --- | --- | --- |
| `model:` | `provider/id` or the routed name. Matching ignores case and recognised thinking suffixes. | `*` matches any text. |
| `provider:` | Provider ID, with case. This item also matches models from that provider. | `*` matches any text. Use `\*` for a literal star and `\\` for a literal backslash. |
| `tool:` | The name omp gives the call, such as `bash` or `mcp__notion_search`, with case. | `*` matches any text. Use `\*` for a literal star and `\\` for a literal backslash. |
| `skill:` | Skill name. | `*`, `?` and `[...]` match shell-style patterns. |
| `rule:` | The rule's file name without its extension, with case. This item matches every copy with that name. | Any `*` makes the item invalid. |
| `mcp:`, `agent:`, `extension:` | Exact name. | Any `*` makes the item invalid. |

A deny wins over an allow. An item in any restricted list needs a match
in an allowed list, even if no sphere names the restricted list.
Other items stay open unless a deny matches.
At startup, a restricted skill glob stays closed unless an allowed
list names the exact same glob text. A deny still wins.

### Rule lists across hosts

Kit puts `rule:` items in `editors.simul.rule_items`. This object maps each
list name to an array of rule items. The root `lists` object keeps the list
definitions, restrictions and items of other kinds.

When the omp profiles on a host pass the support check, Spheres adds these
rule items to the matching lists at startup. If a list no longer exists,
Spheres reports it and ignores its rule items. If a profile fails the
check, the host uses the compatible root policy.

Earlier extensions ignore `editors.simul.rule_items` and still apply the
root policy. Do not put raw `rule:` items in root lists on a host that
can run an earlier extension. That extension skips the items. Use
[`simul kit plan` and `apply`](../guide/spheres-in-omp.md#kit-list-commands)
to write rule items for files that you share or can roll back.

### Discovery

Use `editors.simul` to include or exclude a folder while
[Discovery](../guide/settings.md#spheres) is on. Use absolute or `~/` paths
after the colon and set each entry to `true`.

- `repo-in:PATH` includes a repository without an activity check. A sphere
  with `discover: "none"` still shows no card for it.
- `repo-out:PATH` excludes a folder from Discovery and wins over `repo-in:`.
  The crossed-out eye on a card in **Edit spheres** writes it, and **Show**
  removes it.

A sphere's `discover` applies to the folders it walks, its projects folder
and folder auto-adds:

- `"git"` (or no key): each folder that is a Git repository. For another
  folder, the Git repositories among its children, and among grandchildren
  under a child that is no repository. Each needs a commit or omp session
  within the Discovery period.
- `"folders"`: each real, non-hidden folder directly in the projects folder,
  at any age, up to 64. Simul reads the names only. Folder auto-adds keep the
  Git rule.
- `"none"`: no root. A repository that an omp session finds in the
  sphere's folders gets no card either. A sphere whose folder lies deeper
  inside keeps its own choice.

With Discovery off, no sphere shows these cards.

## 3. Which spheres hold a folder

Run `simul which PATH` to see the matches. Its `project_deny` gives the denies
of the project entries that hold the path. `project_bundles` lists their bundle paths when present.
Use the real folder path
as the first anchor. In a linked Git worktree, use the same relative
path in the primary checkout as the second anchor. For placements,
check the real project root first, then the primary checkout's root.
Use the active checkout's Git top-level folder as its project root.
Outside Git, use the folder itself.

An ovnfs checkout is also in the spheres of its source folder, the folder
you opened it on. Add the anchors of the same place in the source folder
after the checkout's own. For project roots, use the checkout's root first,
then the source folder's roots, then the root of the checkout's primary
checkout. Remotes and markers come from
the checkout. Take the source only from ovnfs's `state.json`, in
`$OVNFS_STATE` or the `ovnfs` folder of `$XDG_STATE_HOME`
(`~/.local/state`). Checkouts are the folders in `$OVNFS_MOUNT` or
`~/checkouts`. If the state does not name the checkout, or its source
folder is gone, use the checkout alone.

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
Kit can write through an enrolled owner without changing `owner: "hand"`.
See [Kit list commands](../guide/spheres-in-omp.md#kit-list-commands).

1. Follow symbolic links to select the real file and its lock path.
2. Put your process ID and start time in a temporary lock folder. Publish it with an exclusive rename.
3. If the lock exists, wait up to two seconds for a change of owner.
   While owners change, keep waiting for up to eight seconds in total.
4. Break a lock only if its recorded process no longer exists.
   Use `<lock>.break` to stop others from removing the same lock at the same time.
   Leave a lock with no recorded owner in place.
5. Read the file under the lock. For an edit you prepared earlier,
   compare the bytes with the original. Stop if they differ.
6. Change only your own keys.
7. Write a temporary file in the same folder with two-space indents and a final newline.
8. An editor takes no lock, so compare again with the original just before the next step. Stop if they differ.
   For a new file, do not replace a file that appeared.
9. Rename it over the real file.
10. Once you hold the main lock, remove it on every exit, even if the bytes differ.

When one object holds a key twice, readers use the last value. A rewrite would
drop the first one, so Edit spheres, Kit and Simul's commands do not write such a
file and name the key. Remove one with your editor or `simul edit`.

With [`simul edit`](../guide/spheres-in-omp.md#edit-the-spheres-file),
you can edit the whole text. The command keeps the keys and values
in your text, including unknown keys. It does not restore deleted keys.

### Kit folder records

Simul keeps three optional keys under `editors.simul`.

| Key | Meaning |
| --- | --- |
| `kit_folder` | Absolute or `~/` path to the Kit folder. The spheres file stays at its current path. |
| `kit_owner` | The host that set up the Kit folder: `id` is Kit's ID for that host and `name` is its host name. Kit changes files only on that host. Other hosts show Kit read-only. |
| `adopted_bundles` | Maps bundle names to records. Kit keeps the files for each name in `bundles/<name>/` inside the Kit folder. |

Each record has a `source` path and an `entries` array of the names at that path
that moved into the Kit folder: Kit items, and the files and folders that their providers import.
For an own bundle, `sphere` names its sphere. A record with `keep_source: true` keeps
the original attachment when it still supplies items outside the Kit folder.

The `source_entries` array names item files and folders that stay there.
The `source_modules` array names providers that stay there.
The second host reports any of these paths it cannot find.
The `source_imports.paths` array lists fixed paths that the providers import or read.
Each `[path, "file"]` or `[path, "dir"]` pair records what the first host supplied.
The second host checks the type at that path, including any link that init will create.
A path without a type means Kit could not verify the type. Older records use this form too.
Relative paths start at `source`. Absolute paths stay absolute.
Each `packages` entry names an importing file and a package.
The `unchecked` array names files with imports that Kit cannot determine without running code.

A relative link under `bundles/.attach/` keeps the original bundle name when
it differs from the store name. Omp uses that name for skills with a name conflict.
If a move renames the source folder, `attachment_base` keeps its old basename.
Simul omits this field when the source folder has that name again.

These records describe the files and links. They do not grant consent on another host.

### Spheres file history

Kit can keep the history of the spheres file in the Kit folder's Git repository.
The live spheres file stays at its path. Git never writes it.

- **Keep spheres file history** in Kit's Git sheet turns history on for this host.
  Use `simul kit git policy start --yes` to do the same from the command line.
- Kit records each program write to the spheres file. Then Kit commits a copy
  as `policy/spheres.json` in the Kit folder, one commit for each policy
  change. A change to only Simul's editor state goes into the next commit.
- `policy/spheres.json` is a snapshot. Do not edit it: Simul, omp and
  the CLI take the policy only from the live file. Kit reads the snapshot for
  **Restore** and for a second host.
- A hand edit or another tool's write shows as **Spheres file: changed outside Kit**
  in **Commit outside changes**. Review the diff there and commit it.
- Kit makes no copy of a file in which it recognises a plaintext secret. It can
  miss a short password or a token in a format that it does not know.
  Remove the value from the live file, then review again.
- **Stop history** turns history off. The past commits stay in Git.

History is a flag for each host: `kit-journal/policy-images/enabled` in the Kit's state.
It is not a key in the spheres file, so a clone or a replaced file cannot turn it on.
Kit turns history on at setup when `owner` is `"tools"`. For other owners, turn it on yourself.

**Spheres file history** lists the commits that changed the snapshot, newest first.
`simul kit git policy log` gives the same list. Choose a commit to draft **Restore**.
The draft shows what changes in each sphere and its projects. **Apply** writes the
snapshot from that commit through the file's owner, and **Undo** reverses it.

On a second host, `simul kit init --existing PATH` copies `policy/spheres.json`
from the clone to the configured path when that host has no spheres file.

## 6. Seeding and import

Seed spheres from Simul's project folder settings or import from omp's
`domains.yml` with `simul import`. Both merge by normalised projects folder.
If `projects_folder` is `null`, the first valid folder auto-add supplies
the match for import.
New names can take numeric suffixes when names are in use. Import can
replace a seeded name if the new name is free. It keeps existing keys
and adds missing folder auto-adds.
