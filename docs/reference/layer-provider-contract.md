# Provider requests and answers

Use this format to give a [layer provider](layer-providers.md) its chip and facts in Projects. The same answer format works in a [file](layer-providers.md#push-a-layer-through-a-file).
Run the [TODO example](layer-provider-examples.md#example-todo-markers) to see a complete request and answer.

## The request

Read one JSON object from standard input. Simul runs the program with no arguments.

```json
{
  "simul_layer": 1,
  "dirs": ["/Users/me/code/app", "/Users/me/code/site"],
  "forge": ["/Users/me/code/site"]
}
```

| Field | What Simul sends |
| --- | --- |
| `simul_layer` | The request version, `1`. The answer can use version `1`, `2` or `3`. |
| `dirs` | Up to 1,000 absolute paths to project folders across all windows with Simul open. Folders with a visible card come first. Within each set, projects with an agent or named session come before projects that only Discovery shows. Simul sorts each of these sets by path. The list is empty when no pane has the provider's chip on. |
| `forge` | Up to 1,000 folders for which Simul cannot supply its own count through `gh` or a Forgejo token. Visible cards come first. Simul sends these folders only when **Forge** is on and the provider offers counts. The provider's own chip can be off. Otherwise, the list is empty. |
| `context` | The [folder details](#context) that the provider requests in `wants`. |
| `options` | The values for each [option](layer-provider-values.md#values-and-views) that the provider offers. |
| `act` | The details when a tap [requests a draft](layer-provider-actions.md#request-a-draft-on-tap). |

In a describe call, `dirs` and `forge` are empty. Set `label`, `icon`, `title`, `every`, `wants` and `options` in the answer. Include `"forge": {}` to offer **Forge** counts.

Simul sets `PATH=/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:~/.local/bin` in the environment it gives the program, with `~` expanded.
Each call has 30 seconds. Then Simul stops the program and the processes in its process group. When the program exits, Simul reads its answer and does not wait for processes that it left in the background. Simul runs up to four programs at once and one call per provider. It gives the free slot to the provider that has waited longest.
See [When Simul calls it](layer-providers.md#when-simul-calls-it) for timing and failure handling.

## The answer

Write one JSON object to standard output and exit with status `0` to give Simul a chip and facts.

```json
{
  "simul_layer": 2,
  "label": "Tracker",
  "icon": "list-checks",
  "title": "Open tickets and their priorities",
  "every": 180,
  "dirs": {
    "/Users/me/code/app": {
      "bits": [
        { "text": "P0 1", "tone": "bad" },
        { "text": "P1 4" },
        { "text": "23 open", "tone": "strong" }
      ],
      "title": "23 open tickets · 6 opened this week"
    }
  },
  "forge": {
    "/Users/me/code/site": { "pr": 2, "is": 5 }
  }
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `simul_layer` | Yes | The answer version: `1`, `2` or `3`. Version 2 supports `kind`, `solo`, `weight`, [items and actions](layer-provider-actions.md#items-and-actions), stacked bars and a mark. Version 3 also supports [lines for a column](layer-provider-values.md#lines-for-a-column). Simul refuses other versions. |
| `label` | Yes | The chip's text. |
| `icon` | No | A Tern icon name such as `list-checks`, `bug`, `flag` or `box`. Use up to 40 characters: lower-case letters, digits, `-` and `:`. Start with a letter or digit. The default is `plug`. |
| `title` | No | The chip's tooltip, up to 200 characters. The default is the label. |
| `every` | No | Seconds between regular runs. Simul rounds down and keeps the result within 30–3600. If the value is missing or invalid, it uses 180. |
| `wants` | No | A list of [context](#context) names. Simul takes this list from the describe answer and ignores unknown names. |
| `dirs` | No | Facts keyed by absolute folder path. Simul also accepts facts for folders outside the request. A card uses the facts for its own folder. A run that asks for project facts replaces the last facts, even if the answer omits `dirs`. A run for **Forge** alone can omit `dirs` to keep the last project facts. |
| `dirs.*.bits` | Yes, unless the folder has valid `vals` | Facts in display order. Each needs valid `text`. Simul ignores folders without a valid bit or value. |
| `dirs.*.bits[].tone` | No | `bad` uses red and bold text, `warn` uses amber, `accent` uses the accent colour and `strong` uses the main text colour. Without a tone, the fact uses the quiet text colour. |
| `dirs.*.bits[].kind` | No | In versions 2 and 3, use `branch`, `dirty`, `push`, `pr`, `issue` or `age` to give the fact the same look as that built-in fact. Simul ignores other names. |
| `dirs.*.bits[].solo` | No | In versions 2 and 3, use `true` to keep a fact on its own in a project header. Use this for a name or a long label. |
| `dirs.*.weight` | No | In versions 2 and 3, use a whole number from 0 to 3. Cards by layer can sort heavier lines first. Bars sort by value. Without a valid weight, the strongest tone sets it: `bad` 3, `warn` 2, `accent` 1, otherwise 0. |
| `dirs.*.title` | No | The tooltip for the folder's facts, up to 200 characters. The default combines the label and facts. If the folder has a `tap`, what the tap does follows it, and shows alone without a `title`. |
| `dirs.*.quiet` | No | Use `true` if the facts need no look now. In cards by layer, quiet folders share one line. The default is `false`. |
| `forge` | No | Counts by folder for paths in the request's `forge` list: `pr` for open pull requests and `is` for open issues. Each count must be a number from 0 to below `1e9`. Simul rounds counts down. Its own counts take precedence. Provider counts do not supply links. |

To keep offering **Forge** counts, include a `forge` object in every normal answer. If you omit it, Simul clears the provider's Forge counts and stops asking it for them.

### Safety bounds

Keep each answer within these bounds. Simul replaces control characters in display text with spaces. It shortens display text over 200 characters with an ellipsis. Hover over clipped text to read as much as the provider supplies within the bound.

| Data | Bound |
| --- | --- |
| Answer from a program or file | 1 MiB |
| Folders in each request list (`dirs` and `forge`) | 1,000 each; use the same figure as guidance for answers |
| Facts, picked facts per slot, columns, totals, items per list, actions per list, options, or values per option | 64 each |
| Display text, option values, item keys, and action keys | 200 characters each |
| Parts of a stack | 2–8 |
| Trend samples | Newest 500 |
| Draft prompt | 8,000 characters |
| Action path or URL | 1,024 bytes |

## Context

Set `wants` in the describe answer to read facts that Simul already has. Simul adds `context` for these kinds on a run with folders in `dirs`.

```json
{
  "simul_layer": 1,
  "dirs": ["/Users/me/code/app"],
  "forge": [],
  "context": {
    "lanes": { "/Users/me/code/app": { "needs": 1, "working": 2, "idle": 0 } },
    "git": { "/Users/me/code/app": { "branch": "topic", "default": false, "changed": 3, "ahead": 1, "last_commit": 1795200000 } },
    "past": { "/Users/me/code/app": { "sessions": 12, "last_at": 1795203000, "last_title": "Fix the login form" } }
  }
}
```

| Kind | What Simul sends for each folder |
| --- | --- |
| `lanes` | Counts by lane: `needs` (Needs you), `working`, `idle`. Every folder in `dirs` has an entry. |
| `git` | For Git folders, `branch`, `default` (whether it is the default branch), `changed` (changed files), `ahead` (commits to push) and `last_commit` (epoch seconds, `0` with no commit). While a provider that wants `git` is on, Simul checks up to 64 folders every 30 seconds, even with the **Git** chip off. Other folders keep their last counts until their turn. |
| `past` | For folders with past omp sessions, `sessions` is their count. `last_at` gives the newest session's time in epoch seconds, and `last_title` gives its title, up to 120 characters. |
| `carded` | `true` if any Simul pane shows a project card from an agent or session in this folder. `false` if no pane shows the card or only Discovery adds the folder. Every folder in `dirs` has an entry. |
| `spheres` | The sphere's display name. Simul omits folders in **Other**. If panes give different names, Simul uses the name from the lowest pane number that supplies one. |
| `checks` | `total` tokens that a new agent starts with. `shared` counts tokens common to projects, `above` counts tokens from parent folders and `own` counts tokens from this folder. `failing` counts failed checks, including the start budget when on. `at` gives the time of the check in epoch seconds. Simul omits a folder if it has no completed check, if its last check failed or while Simul checks it again. |

Asking for `checks` does not start a check. Open the project page or turn on **Health** or **Context** to ask for one.
When context changes, Simul can run the provider again. A change to context alone waits until at least 30 seconds after the last run.

## Folder moves

Add `"moves": true` to the [describe answer](#the-request) to opt in.
Use version `1`, `2` or `3` for that answer. Pushed layer files cannot opt in.

For each phase below, read one version `4` request from standard input.
Write one version `4` answer to standard output and exit with status `0`.
The request's `from` and `to` are absolute paths to the old and new folders.
Use the same `PATH` as for [facts](#the-request). Simul can call a folder move phase while a facts call runs.

### Plan

Simul calls `plan` when the sheet opens and again before it starts the folder move.
Read what you need for the preview. Do not write anything.

Request:

```json
{"simul_layer":4,"move":{"phase":"plan","from":"/code/app","to":"/work/app"}}
```

Answer:

```json
{
  "simul_layer": 4,
  "move": {
    "changes": [
      {
        "file": "~/.config/tracker/projects.json",
        "what": "Project path",
        "edits": [{ "key": "projects.app.path", "from": "/code/app", "to": "/work/app" }]
      }
    ],
    "manual": [
      {
        "file": "~/.config/tracker/hooks.json",
        "todo": "Update the build hook path",
        "why": "The hook still names the old folder"
      }
    ],
    "holds": true,
    "refuse": null
  }
}
```

- `changes` lists files you can update. Give each file one row with one or more edits. Use `key` to identify the value to change. Simul lists the file under **Simul changes** and notes if the provider holds its runs.
- `manual` lists files you leave for someone else to update. Simul shows the file, `todo`, the provider and `why` under **You change after**.
- Set `holds` to `true` if you need a `prepare` call. Otherwise, use `false`.
- Set `refuse` to a reason if the folder move cannot go ahead. Simul shows the reason and disables the button that starts the folder move. Use `null` if you have no objection.
- If the call fails or times out, Simul shows the provider's name and `did not answer` under **You change after**, for example `Tracker did not answer`. This row does not stop the folder move.

### Prepare

Simul calls `prepare` only if `holds` is `true`. It calls after the agents stop, just before the folder move.
Use `id` to identify the hold so `release` can end it. A repeated request with the same `id` must not take a second hold.

Request:

```json
{"simul_layer":4,"move":{"phase":"prepare","from":"/code/app","to":"/work/app","id":"move-123"}}
```

Answer after you take the hold:

```json
{"simul_layer":4,"move":{"held":true,"undo":"Turn builds back on in Tracker settings"}}
```

Answer if you cannot let the folder move proceed:

```json
{"simul_layer":4,"move":{"refuse":"A build is still running in this folder"}}
```

Use the optional `undo` field in the `held` answer to explain how to release the hold by hand.
Use at most 1,024 bytes. Simul shows this text if the release fails.

With `held`, Simul continues without a check for the hold. With `refuse`, Simul shows the reason, stops before moving the folder and resumes the agents at the old path.
If the call fails or times out, Simul continues without a confirmed hold.

### Apply

Simul calls `apply` only after it verifies the folder move. It sends the approved changes for this provider, with the edits exactly as planned.
Each `file` is the absolute path that Simul resolved for the plan, with symbolic links resolved.
A file in the moved folder still has its path under `from`: open it under `to`, and return `file` as you received it.

Request:

```json
{
  "simul_layer": 4,
  "move": {
    "phase": "apply",
    "from": "/code/app",
    "to": "/work/app",
    "id": "move-123",
    "changes": [
      {
        "file": "/Users/you/.config/tracker/projects.json",
        "what": "Project path",
        "edits": [{ "key": "projects.app.path", "from": "/code/app", "to": "/work/app" }]
      }
    ]
  }
}
```

Answer:

```json
{
  "simul_layer": 4,
  "move": {
    "done": [{ "file": "~/.config/tracker/projects.json" }],
    "failed": []
  }
}
```

Use compare and set for each edit. If the current value matches `from`, set it to `to`. If it already matches `to`, count the edit as done.
If any value matches neither, make no edits to that file. Return its `file` and `why` in `failed`.
Check all edits before you write the file. Do not find or apply new edits.

Simul shows no check for `done`. For `failed` or a missing file, Simul shows a check with the reason and **Retry**.
A timeout, nonzero exit or invalid answer fails every change in the request. **Retry** sends only the selected file's change.

### Release

Simul calls `release` after the changes or after it stops a folder move.
The request uses the same `id` as `prepare`. The `outcome` is `moved` or `aborted`.

Request:

```json
{"simul_layer":4,"move":{"phase":"release","from":"/code/app","to":"/work/app","id":"move-123","outcome":"moved"}}
```

Answer after you end the hold:

```json
{"simul_layer":4,"move":{"released":true}}
```

End the hold for this `id`. Return `released` even if the hold is already gone.
If you cannot restore everything, return `failed` and exit with status `0`:

```json
{
  "simul_layer": 4,
  "move": {
    "failed": [{ "file": "~/.config/tracker/projects.json", "why": "Cannot write the file" }]
  }
}
```

Simul shows no check for success. If the release fails, Simul shows a check with the reason and **Retry** for that release.
The check also shows the `undo` instructions if the provider supplied them.
Simul and Spheres keep the agents they stopped until every provider confirms release. Repairing a folder link does not end a provider’s hold.
Make `prepare`, `apply` and `release` idempotent: Simul can repeat an unanswered call during recovery.

### Bounds and checks

- Give at most 64 changes and 64 manual rows per provider. Give each change 1 to 64 edits. Each `key`, `from` and `to` in an edit can use up to 1,024 bytes.
- Use absolute or `~/` paths for `file`, with at most 1,024 bytes per path. Simul expands `~/` and compares canonical paths. Except for `undo`, limit display text to 200 characters.
- Keep the answer within 1 MiB. Simul rejects excess rows, duplicates and files that it did not ask you to change in `apply`.
- Simul allows 8 seconds total for describe and plan, with up to four programs at once. It allows 10 seconds for `prepare`, 30 for `apply` and 10 for `release` per provider.
- Do not leave background processes running after you answer. Simul ends the program's process group when the program exits or at the deadline.
- Approval covers the provider program's real path and file hash, the changes and edits, the manual rows, the hold and refusal, and the chezmoi rows. If these change during the final recheck, Simul asks for a new review.
- Simul runs each phase from the program's real path that it checked when it made the plan. It checks the file hash before and after each call. If the program changes during a call, the call fails. Simul does not run a replacement program, even to release a hold.
- If two providers claim the same file, neither updates it. The same rule applies if Simul also plans to update the file. If Kit needs Simul's change to that file, Simul refuses the folder move. The sheet puts the conflict under **You change after**.
