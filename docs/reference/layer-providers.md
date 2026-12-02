# Layer providers

A layer provider adds your own facts to the projects view. Each provider is
one program. Simul sends it project folders, with visible cards first.
The program returns facts for each folder. Its layer gets a
chip behind the **Layers** button, next to the layers that come with
Simul: **Agents**, **Git**, **Health**, **Context** and
**Forge**. When you turn the layer on, each project card shows its facts
on a row of their own, and cards by layer give it a card of its own. The
pen on its chip opens the layer's sheet, where you can move the facts to
the card's header line or hide them on project cards (see
[Projects view](../guide/projects-view.md#layers)). A provider can also
give lines under a folder and buttons that fill in the new-agent form, open
a file or run the provider again (see [Items and actions](#items-and-actions)).

Simul runs no provider code in its own process. A slow or broken provider
loses only its own facts. Simul installs no providers; a provider lives in
your config folder, so you keep it when Simul updates. Simul comes with three
examples that you can install (see [Example: omp usage](#example-omp-usage),
[Example: kata work](#example-kata-work) and
[Example: Hindsight memory](#example-hindsight-memory)).
A program that Simul cannot run, or that runs on its own schedule, can
write its layer to a file instead (see
[Push a layer through a file](#push-a-layer-through-a-file)).

## Install a provider

1. Make the folder `$XDG_CONFIG_HOME/simul/layers` (default
   `~/.config/simul/layers`).
2. Put the program there, or a symbolic link to it. Make it executable
   (`chmod +x`). It needs a `#!` line if it is a script.
3. Simul looks at the folder every 30 seconds and then asks the new program
   for its chip. The chip shows behind the **Layers** button when the
   program answers. Tap it to turn the layer on.

The provider's **id** is its file name up to the first dot: `ci.sh` is `ci`.
An id starts with a lower-case letter or a digit, then has lower-case
letters, digits, `-` and `_`, at most 32 characters. It cannot be `agents`,
`history`, `git`, `run`, `health`, `context`, `forge` or `repos`. Simul reserves
`history` for an old layer that Agents now includes, and `repos` only for
internal polling. Neither has a chip or layer card. Choose
repositories to show as projects in
[**Settings → Projects → Spheres**](../guide/settings.md#spheres).
Simul checks every provider, regardless of how many you install. It ignores
folders. Simul remembers which chips are on, by id.

## The request

Simul starts the program with no arguments and writes one JSON object to its
standard input:

```json
{
  "simul_layer": 1,
  "dirs": ["/Users/me/code/app", "/Users/me/code/site"],
  "forge": ["/Users/me/code/site"]
}
```

- `simul_layer`: the request's version, `1`. A provider may answer with
  version `1`, `2` or `3`. A [draft request](#request-a-draft-on-tap) also has `act`.
- `dirs`: the project folders in all windows with Simul open, as absolute paths.
  Folders with a visible card in any Simul pane come first. Within each group,
  projects with an agent or a named session come before repository-only
  projects. Simul sorts each subgroup by path and sends up to 1,000 folders.
  The list is empty when the provider's chip is off.
- `forge`: the folders that Simul's own forge read (GitHub through `gh`, or a
  Forgejo token) looked at and did not answer. Simul fills it only while the
  **forge** chip is on and only for a provider that says it can fill forge
  (below). Else it is empty. While the forge chip is on, Simul runs such a
  provider for these folders even when the provider's own chip is off.
  Simul sends up to 1,000 unanswered folders, with visible cards first.

The first call for a provider (the describe call) has empty lists. It asks
only for the chip's label, icon, title, `every`, `wants` and `options`.

A run also has `context` when the provider asks for it (see
[Context](#context)), and `options` when the provider offers them (see
[Values and views](#values-and-views)).

The program runs with `PATH=/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:~/.local/bin`
added to Tern's environment. Each call has 30 seconds. Simul runs at most
four provider programs at once, with one call per provider. When a slot
opens, the provider that has waited longest goes first.

## The answer

The program writes one JSON object to standard output and exits 0:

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
| `simul_layer` | yes | The contract version: `1`, `2` or `3`. Version 2 adds bit looks, weights, items, actions, stacked bars and a mark. Version 3 also adds [lines for a column](#lines-for-a-column). Simul refuses other versions. |
| `label` | yes | The chip's text. |
| `icon` | no | A Tern icon name, for example `list-checks`, `bug`, `flag` or `box`: lower-case letters, digits, `-` and `:`, at most 40 characters. Default `plug`. |
| `title` | no | The chip's tooltip, at most 200 characters. Default: the label. |
| `every` | no | Seconds between runs while Simul asks for the provider: 30 to 3600, default 180. |
| `wants` | no | The context Simul adds to each run's request: `lanes`, `git`, `past`, `checks`, `spheres` or `carded` (see [Context](#context)). Simul reads it from the describe answer and ignores other names. |
| `dirs` | no | Facts by absolute folder. Simul keeps every folder in the answer; a card shows the facts of its own folder. A run replaces all the facts of the last run. |
| `dirs.*.bits` | yes, unless the folder has `vals` | The facts, in display order. Each fact needs `text`. |
| `dirs.*.bits[].tone` | no | `bad` (red, bold), `warn` (amber), `accent` (the accent colour) or `strong` (the main text colour). Without it the fact uses the line's quiet colour. |
| `dirs.*.bits[].kind` | no | Since version 2. Use a built-in look: `branch`, `dirty`, `push`, `pr`, `issue` or `age`. For example, `branch` uses monospaced text. Simul ignores other names. |
| `dirs.*.bits[].solo` | no | Since version 2. `true` keeps this fact on its own in a project header, out of the stacked pairs. Use it for a name or a long label. Simul's Git branch is solo. |
| `dirs.*.weight` | no | Since version 2. An integer from 0 to 3. Cards by layer list heavier lines first, except bars, which sort by value. Without a valid weight, the strongest tone sets the weight: `bad` 3, `warn` 2, `accent` 1, otherwise 0. |
| `dirs.*.title` | no | The line's tooltip for this provider, at most 200 characters. Default: the label and the facts. |
| `dirs.*.quiet` | no | `true` when these facts need no look now. With cards by layer, the quiet folders share one line at the foot of the provider's card. Default `false`. |
| `forge` | no | Its presence says the provider can fill the **forge** chip. Its values (`pr` open pull requests, `is` open issues) count only for the folders the request listed in `forge`. Simul's own forge count always wins. A provider's counts carry no repository, so they have no links to Forge Queue or the forge's pages. |

### Safety bounds

| Data | Bound |
| --- | --- |
| Answer from a program or file | 1 MiB |
| Folders in each of `dirs` and `forge` | 1,000 each |
| Facts, picked facts per slot, columns, totals, items per list, actions per list, options, or values per option | 64 each |
| Display text, option values, item keys, and action keys | 200 characters each |
| Parts of a stack | 2–8 |
| Trend samples | Newest 500 |
| Draft prompt; action path | 8,000 characters; 1,024 bytes |

Within these bounds the view wraps facts, actions and totals. Hover over
clipped text to read it in full. Select **N more** below eight items to
show the rest. Scroll a wide table sideways to reach its other columns.
Simul replaces control characters in display text with spaces. It shortens
display text over 200 characters with an ellipsis.

### Values and views

A provider can also send numbers for each folder, figures over all its
folders, the facts and view it suggests, and options you can choose. Simul
uses the numbers as facts on project cards, and to draw the provider's card
as a table or bars in cards by layer. All of these fields are optional; a
provider without them works as before. You can pick other facts and another
view in the layer's sheet
([Place a layer and shape its card](../guide/projects-view.md#place-a-layer-and-shape-its-card)).

```json
{
  "simul_layer": 1,
  "label": "omp usage",
  "icon": "gauge",
  "cols": [
    { "id": "cost", "label": "Cost", "kind": "money" },
    { "id": "sessions", "label": "Sessions", "unit": "sessions", "unit_one": "session" },
    { "id": "cache", "label": "Cache", "kind": "meter" },
    { "id": "days", "label": "Spend per day", "kind": "trend" }
  ],
  "totals": [
    { "label": "Today", "value": "$17.20", "sub": "+56% on yesterday", "tone": "warn" }
  ],
  "view": { "shape": "bars", "bar": "cost", "facts": ["cost", "sessions"], "head": ["cost"] },
  "options": {
    "window": { "label": "Window", "values": ["24h", "7d", "30d"], "default": "7d" }
  },
  "dirs": {
    "/Users/me/code/app": {
      "vals": { "cost": 41.2, "sessions": 14, "cache": 0.84, "days": [3.1, 5.4, 2.2, 7.9, 9.6, 4.8, 8.2] },
      "tones": { "cost": "warn" }
    }
  }
}
```

| Field | Meaning |
| --- | --- |
| `cols` | Values for each folder: `id` (lower-case letters, digits and `_`, at most 16 characters, unique), `label` and `kind`. Use a count without lines for a total. See [Lines for a column](#lines-for-a-column). |
| `cols[].kind` | `num` (the default, `14`), `money` (dollars, `$41.20`), `percent` (`8%`), `delta` (a change in percent, `+43%`), `tokens` (`1.2B`), `age` (epoch seconds, `4m ago`), `meter` (0 to 1, `84%`, drawn as a bar) or `trend` (a list of numbers, oldest first, drawn as a small chart; never a fact). |
| `cols[].unit` | For a `num` or `tokens` col: the word after the value in a fact (`14 sessions`). A table or bars leave it out, as the column names it. |
| `cols[].unit_one` | The word when the value is 1 (`1 session`). Default: `unit`. |
| `cols[].stack` | Since version 2. The cols whose values add up to this col's value, in order. Bars draw each part in its own shade. The legend names the parts. The col and its parts must be `num`, `money` or `tokens`; a part cannot be a stack itself. A folder draws an empty bar when a part has no value, a part is below 0, or the parts do not add up to the col's value (within 1%). |
| `cols[].solo` | Since version 2. `true` keeps this col's fact on its own in a project header, out of the stacked pairs. The other facts pair one over the other in the order you pick them. A pair keeps the line of a fact a folder lacks. |
| `totals` | Figures over all folders, above a table or bars: `label`, `value`, optional `sub` and `tone`. |
| `view.facts` | The cols whose values make the layer's facts, in order: its row on a project card and its line in cards by layer. Default: the folder's `bits`. |
| `view.head` | The cols to show in the project header. The first four facts across layers appear on one line. Select **+N** to show the remaining facts below. Default: none. |
| `view.start` | The cols to show on the new-agent form's second step, in the layer's panel above the message. The panel also lists the folder's `items` and the `lines` of those cols. Default: none, so the layer stays off that page until you check **Start** in its sheet. |
| `view.shape` | The card the provider suggests in cards by layer: `list`, `table` or `bars`. A table needs `cols`; bars need a number col. |
| `view.span` | Older answers only: Simul ignores it; every card is one column wide. |
| `view.bar` | The col whose value the bars draw when the row's facts hold no number col. Default: the first number col (`num`, `money` or `tokens`). |
| `view.mark` | Since version 2. A line across each stacked bar at `value` (a number on the bars' scale), named `label` in the legend: a budget or a limit. Simul keeps it only when a col has a `stack`. |
| `view.place` | Older answers: `line` puts the facts beside the name and gives no row, `off` keeps the layer off project cards. Use `view.head` and `view.facts` in new providers. |
| `options` | Choices by id (lower-case letters, digits and `_`, at most 16 characters): `label` (default: the id), `values` (at least two) and `default` (default: the first value). Simul reads them from the describe answer. Choose a value in the layer's sheet. |
| `dirs.*.vals` | The folder's values by col `id`. Simul clamps a meter to 0–1. For a trend longer than 30 points, it averages consecutive samples to draw at most 30 points. The last point stays exact. A folder with values needs no `bits`. |
| `dirs.*.tones` | A tone by col `id` for the facts drawn from values: `bad`, `warn`, `accent` or `strong`. |

Each run's request carries the values you chose in `options`, by option
id, or the defaults:

```json
{ "simul_layer": 1, "dirs": ["/Users/me/code/app"], "forge": [], "options": { "window": "30d" } }
```

When you choose another value, Simul runs the provider again at once. With
more than one Simul pane, the lowest pane number wins.

An option has one value for the header, row and start page. Use options to
change counts or marks. If an option changes what a list shows, name the
places it changes in its label. Give a list its own column instead of using
an option to filter a list that a box puts in a place.

Simul drops a col, total, view field or option that is out of shape, and a
value for a col the answer does not list. It does not refuse the answer for
them. The names `agents` and `run` belong to Simul's own layers, and Simul
reserves `history`; no provider can take them.

### Lines for a column

With `simul_layer: 3`, set `lines: true` on a column to give its value
two forms. Simul shows the value as a chip when you select **Header**.
When you select **Row**, Simul shows the lines below the layer's row.

Put each folder's lists in `dirs.*.lines`, by column ID. Each list uses
the same fields, actions and limits as [items](#items-and-actions).
Simul ignores lists for columns without `lines: true`.

Give each list its own items. Simul combines the checked lists in a row
and shows each item key only once. A list that repeats items from another
list can make a checked box appear to do nothing. For a total, give a
count in `vals` without `lines: true` or a list in `dirs.*.lines`.

```json
{
  "simul_layer": 3,
  "label": "Checks",
  "cols": [{ "id": "failing", "label": "Failing", "unit": "failing", "lines": true }],
  "view": { "head": ["failing"] },
  "dirs": {
    "/Users/me/code/app": {
      "vals": { "failing": 2 },
      "lines": {
        "failing": [
          { "key": "lint", "text": "Lint", "sub": "Two files need fixes", "tone": "bad" },
          { "key": "tests", "text": "Tests", "sub": "One test failed", "tone": "bad" }
        ]
      }
    }
  }
}
```

### Context

A provider can ask Simul for what it knows about each folder. List the
kinds in `wants` in the describe answer. Each run's request then has a
`context` object with one entry for each kind, by folder of `dirs`:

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

| Kind | Per folder |
| --- | --- |
| `lanes` | The agents in the folder by lane: `needs` (needs you), `working`, `idle`. Every folder of `dirs` has an entry. |
| `git` | `branch`, `default` (whether it is the default branch), `changed` (changed files), `ahead` (commits to push) and `last_commit` (epoch seconds, 0 with no commit). Only Git folders. While a provider that wants `git` is on, Simul checks up to 64 folders every 30 seconds, even when the **git** chip is off. Other folders keep their last results until their turn. |
| `past` | `sessions` (past omp sessions in the folder), `last_at` (epoch seconds) and `last_title` (at most 120 characters) of the newest. Only folders with a past session. |
| `carded` | `true` if any Simul pane shows a project card from an agent or a session in this folder. `false` if all Simul panes hide the card or only a repository choice in Settings › Projects › Spheres adds the folder. Every request folder has an entry. |
| `spheres` | Use `wants: ["spheres"]` to get `context.spheres`, a map from folders to their display sphere names. Simul omits folders in **Other**. When panes have different names, the lowest pane with a name wins. |
| `checks` | What a new agent starts with: `total` tokens and the `shared`, `above` and `own` parts. `failing` counts the checks that failed. `at` gives the time of the check in epoch seconds. Simul omits a folder if its check has not run, is running or failed to finish. |

`shared` counts tokens common to projects. `above` counts what parent folders
add, and `own` counts what this folder adds. The failing count includes the
start budget when it is on. Asking for `checks` does not start a project
check. Open the project page or turn on **Health** or **Context** to run one.

When the context changes (an agent opens, a commit lands), Simul runs the
provider again, but not sooner than 30 seconds after its last run.

### Items and actions

Since version 2, an answer can give lines under a folder (items) and buttons
(actions). Cards by project draw a folder's items under the provider's row,
and cards by layer under the folder's line in a list card. Buttons sit at
the end of their line.

```json
{
  "simul_layer": 2,
  "label": "Checks",
  "actions": [{ "kind": "refresh", "label": "Run all" }],
  "dirs": {
    "/Users/me/code/app": {
      "bits": [{ "text": "2 failing", "tone": "bad" }],
      "tap": { "kind": "draft", "label": "Review failures", "prompt": "Review the two failing checks." },
      "actions": [{ "kind": "refresh", "title": "Run the checks again" }],
      "items": [
        {
          "key": "lint",
          "text": "Lint fails in two files",
          "sub": "3 errors",
          "tone": "bad",
          "tap": { "kind": "open", "path": "/Users/me/code/app/lint.log" },
          "actions": [
            { "kind": "draft", "label": "Fix", "prompt": "Fix the lint errors.\nRun the linter after." }
          ]
        }
      ]
    }
  }
}
```

| Field | Meaning |
| --- | --- |
| `actions` | Buttons on the layer's card header in cards by layer. |
| `dirs.*.actions` | Buttons at the end of the folder's line. |
| `dirs.*.tap` | One action for the folder's row on a project card, its header widget and its line in cards by layer (except the project's name, which opens the project page). |
| `dirs.*.items` | Lines under the folder, in order. Select **N more** to read past the first eight. |
| `items[].text` | The line's text. Required. |
| `items[].key` | The item's name. Keep it the same while the item stands. Default: the text. Simul drops later items with the same key. |
| `items[].sub` | A second line. |
| `items[].tone` | `bad` (red), `warn` (the warning colour), `accent` (the accent colour) or `strong` (the main text colour). It colours the second line, or the text when the item has no second line. |
| `items[].actions` | Buttons at the end of the item's line. |
| `items[].tap` | One action for the item's line. The item does not inherit the folder's tap: without its own, the item does nothing. |

Use `tap` to run an action without adding a button. Its `label` sets the
line's tooltip. Without a label, the tooltip describes the action. A row or
line with no valid `tap` does nothing.
If a new answer changes a tap without a `key`, Simul ignores clicks from the old line.

Each action has a `kind`:

| Kind | What a tap does | Fields |
| --- | --- | --- |
| `draft` | Opens the new-agent form. You review the prompt and open the new agent yourself. | `prompt` (at most 8000 characters; line breaks stay), or `prompt_from: "run"` and `key` to [request a draft on tap](#request-a-draft-on-tap). Omit both prompt fields to open a blank draft. `cwd` is an absolute folder; it defaults to the folder of the line or item. A header draft must supply it in the action or the draft reply. |
| `open` | Opens the file in Tern's editor, in a new tab (Simul keeps its tab to itself). | `path` (an absolute path). Required. |
| `refresh` | Runs the provider again at once, for all its folders. | None. |
| `link` | Opens a link through Tern's link route on the Mac: a web page, as Tern opens any link, or a link that a Tern plugin claims (for example `rumen-project:<id>` or `tern-forge-queue://queue?repo=owner/name`). | `url`, at most 1024 characters, with no spaces. A web link (`http` or `https`) must name a host. Simul refuses `file:`, `javascript:`, `data:`, `vbscript:`, `blob:` and `about:` links. Required. |

Every action can also have:

- `label`: the button's text. Without it the button
  shows only its icon.
- `icon`: a Tern icon name (`tern docs elements/data`, "Icon names").
  Default: `sparkle` for a draft, `file` for an open, `refresh` for a
  refresh, `open` (an arrow up and to the right) for a link. A name Tern
  does not know draws an empty button.
- `title`: the tooltip, at most 200 characters. Default: the label, else a
  short text for the kind.
- `key`: a name for the action. A tap finds an
  action with a key by its key, else by its place. Give a key when the
  list of actions can change between two runs, so a tap on a view drawn
  before the change never runs another action.

Simul drops an action of another kind, an `open` without an absolute path,
a `link` without a usable `url`, a `draft` whose `cwd` is not absolute, and
a header `draft` with an inline prompt but no `cwd`. It also drops a
duplicate action key in the same list.

On the phone, `open` and `link` actions show without a tap: they would act
on the Mac's window, which the phone does not show.

#### Request a draft on tap

Use `{"kind":"draft","prompt_from":"run","key":"fix","label":"Fix"}` to
prepare the prompt when someone taps **Fix**. The key is required. Simul
adds `act` to the usual request:

```json
{
  "simul_layer": 1,
  "dirs": ["/Users/me/code/app"],
  "forge": [],
  "act": { "key": "fix", "dir": "/Users/me/code/app", "item": "lint" }
}
```

`dir` names the tapped folder, even if the action gives a different `cwd`.
`item` is the item's key, or `""` on a folder line. On a card header, both
are `""`. Return a prompt instead of a layer answer:

```json
{ "simul_layer": 2, "prompt": "Fix the lint errors.\nRun the linter after.", "cwd": "/Users/me/code/app" }
```

The prompt reply accepts `simul_layer: 2` or `3`.
The reply's `cwd` overrides the action's folder. Omit it to keep that
folder. Simul applies the same length and text rules as for an inline
prompt, and rejects an empty reply prompt or a relative `cwd`.
The form opens only in the Simul pane that requested it. Simul never sends
the prompt. It ignores repeat taps while the provider prepares one draft.
A failed call or a timeout after 30 seconds opens nothing and keeps the facts.

## When Simul calls it

- **Describe.** When the file appears, again every 10 minutes, and every 30
  seconds while the provider has not answered a describe call. A describe
  answer sets the chip; it does not change the facts. When you change the
  program, its new label or icon shows at the next describe.
- **Run.** While its chip is on, or while the forge chip is on and Simul has
  folders for it to fill: the provider becomes due when that starts or the
  folders change. After that, its `every` field sets the interval.
- **Refresh.** A tap on a `refresh` action makes the provider due. The run
  waits for any current call, a due describe call and a free process slot.
  A refresh while the provider's chip is off does nothing.

A failed describe (exit status not 0, a timeout, an answer over 1 MiB, or an
answer Simul refuses) removes the chip until the next describe works. A
failed run keeps the last facts, so exit with a status other than 0 when a
read fails. Simul writes the first failure of each kind to Tern's log
(`simul host: layer provider …`).

## Push a layer through a file

A program that runs on its own schedule (a CI job, a cron task, a long
check) can write its layer to a file. Simul then runs nothing: it reads the
file.

1. Make the folder `$XDG_STATE_HOME/simul/layers` (default
   `~/.local/state/simul/layers`).
2. Write `<id>.json` there, with the same id rules as a provider. The
   content is one answer, as in [The answer](#the-answer), version `1`,
   `2` or `3`. Give it facts for every folder you want to show.
3. To change the facts, write the file again. Write a temporary file in
   the same folder and rename it over the old one, so Simul never reads a
   half-written file.

Simul looks at the folder every 30 seconds and reads each file again (a
symbolic link works). A file that did not change is not read as new facts.
Each file gets its own chip without taking a place from an installed program.
When you delete the file, its chip goes.

A pushed layer differs from a provider in these ways:

- It gets no request, so it has no `context` and no `options`, and `every`
  and `wants` do nothing.
- It cannot fill the **forge** chip.
- Simul cannot run it, so it shows no `refresh` actions or drafts with
  `prompt_from: "run"`. Inline drafts and `open` actions work.
- Its facts stay until you write the file again or delete it. Write the
  file again when your facts change.

If the file is over 1 MiB, cannot be read within 5 seconds, or is not an
answer Simul accepts, Simul keeps the last facts it took from that file and
writes the reason to Tern's log once. If a provider program has the same
id, the program wins and Simul ignores the file.

```sh
d="${XDG_STATE_HOME:-$HOME/.local/state}/simul/layers"
mkdir -p "$d"
jq -n '{ simul_layer: 1, label: "CI", icon: "flag",
  dirs: { "/Users/me/code/app": { bits: [{ text: "build red", tone: "bad" }] } } }' >"$d/.ci.tmp"
mv "$d/.ci.tmp" "$d/ci.json"
```

## Example: TODO markers

This provider counts the `TODO` and `FIXME` lines in each git folder. It
needs `jq`.

```sh
#!/bin/sh
# ~/.config/simul/layers/todo.sh
req=$(cat)
echo "$req" | jq -r '.dirs[]' | while IFS= read -r d; do
	n=$(git -C "$d" grep -I -c -E 'TODO|FIXME' 2>/dev/null | awk -F: '{s += $NF} END {print s + 0}')
	[ "$n" -gt 0 ] && printf '%s\t%s\n' "$d" "$n"
done | jq -R -s '
	split("\n") | map(select(length > 0) | split("\t"))
	| { simul_layer: 1, label: "TODO", icon: "flag", title: "TODO and FIXME lines", every: 600,
	    dirs: (map({ key: .[0], value: { bits: [{ text: "\(.[1]) TODO", tone: "warn" }] } }) | from_entries) }'
```

Test a provider before you install it:

```sh
echo '{"simul_layer":1,"dirs":["'"$PWD"'"],"forge":[]}' | ./todo.sh | jq .
```

## Example: omp usage

Simul comes with a provider for omp's usage, from omp's stats index
(`~/.omp/stats.db`). For each project folder that omp ran in, it sends
every value it has as a col: the cost, sessions, the share of failed
requests, the change in cost on the window before, tokens, requests, the
last request, and the spend per hour or per day. It also sends the totals
over all folders. Its card is bars of the cost, and its row shows the cost
and the sessions until you pick other values in its sheet. Its option
**Window** (`24h`, `7d` or `30d`, default `7d`) is a row of buttons in the
sheet.

It needs `sqlite3` and `jq`. Each run first brings omp's index up to date
(`omp stats --summary`, at most 20 seconds; this needs `omp` and `timeout`
on the `PATH`, else the facts are as old as the index), then reads it
read-only. A folder's sessions are the ones omp stored for that exact
folder: a session started in a subfolder or in a worktree elsewhere counts
there.

Install it with one symbolic link to the live release, so that it follows
Simul's updates:

```sh
d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
mkdir -p "$d"
ln -s ~/.local/share/tern-plugins/simul/current/omp/stats-layer.sh "$d/omp"
```

The chip **omp 7d** shows within 30 seconds. To remove the layer, delete
the link.

## Example: kata work

Simul comes with a provider for [kata](https://github.com/kenn-io/kata), a
local issue tracker. It is an example of a ledger as a layer: it reads and
drafts, and it never writes to kata. For each project folder that a kata
project binds, it sends **Ready**, **Blocked** and **Open total**.
**Ready** lists issues from `kata ready`. **Blocked** lists the other
open issues. **Open total** counts all open issues and has no list.
By default, the header, row and start page show **Ready**. Check
**Blocked** in the **Row** or **Start** column to show that list there.
The lowest priority number comes first; issues with no priority come last. Each
issue shows the title, then its id (`project#abc4`), its priority and its
owner. A P0 issue has the tone `bad` and a P1 issue `warn`. Its card in
cards by layer is a list, and its header has a refresh button.

On a card, select an issue to open the new-agent form in that folder
with a first message. On the start page, select an issue to put its
first message in the current form. The message tells the agent to read
the issue with `kata show`, to claim it with `kata claim` if nobody owns
it, and to close it with evidence when the work is verified. You review
the message and open the new agent yourself. Nothing claims the issue
until the agent does.

Kata finds a folder's project as it does for its own commands: a
`.kata.toml` file in the folder or a folder above it, else a Git remote
that kata knows. A folder without a project gets no line. A project that
several folders share counts once in the totals. The provider needs `kata`
(0.23) and `jq`, and makes two `kata` calls for each folder with a
project.

A failed read never shows as an empty list. The run fails, Simul keeps the
last facts, and Tern's log names the folder, when one of these occurs:

- The kata daemon is not available.
- A folder names a project that kata does not know.
- kata answers in a shape or a version that the provider does not know.
- The run takes more than 25 seconds.
- The answer is larger than 1 MiB.

Install it with one symbolic link to the live release:

```sh
d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
mkdir -p "$d"
ln -s ~/.local/share/tern-plugins/simul/current/connectors/kata/layer.sh "$d/kata"
```

The chip **kata** shows within 30 seconds. To remove the layer, delete the
link.

To show another ledger, copy `connectors/kata/layer.sh` from Simul's folder and give
the copy a new id. Keep the request, the deadline, the failure rules and
the shape of the answer. Change two parts:

- `fetch`: the commands that read one folder, and the answer that means
  "this folder has no project".
- `FOLDER_JQ`: the fields of an issue, its order, and the first message.

Make the item key the ledger's stable id, not the short id that people
read. Make a read that fails exit 1, so that Simul keeps the last facts.

## Example: Hindsight memory

Simul comes with a provider for omp's memory in
[Hindsight](https://github.com/vectorize-io/hindsight). It shows what
neither tool shows alone: which sessions did not reach memory, what a new
agent starts with, and which memories no folder recalls any more. It also
drafts first messages from memory. It reads Hindsight and never writes to
it. The drafts that fix tags tell the new agent to show you a plan and to
wait for your yes before it writes.

omp files each memory under a project tag: `project:` and the lower-case
name of the folder's Git checkout. A linked worktree uses the name of its
main checkout. A folder that is not in Git uses its own name. For each
project folder, the layer sends:

- **Memories**: the memories under the folder's tag.
- **Last write**: when omp last wrote to that tag.
- **Missed sessions**: omp sessions in the folder from the last 7 days
  that never reached memory. A session counts when it has a prompt from
  you and has been idle for over an hour. Each missed session is a red
  line with its title and its id.
- **Context models**: the mental models of the folder's tag, which omp
  gives a new agent. Each is a line with its age. A model that failed its
  last refresh is red. A model that has had newer memories for over a day
  is amber. These lines show on the new-agent form.
- **Split tags**: tags that differ from the folder's tag only in letter
  case. Older omp versions kept the case of the folder name. Each split
  tag is a line with the count of memories that have no other tag, which
  a session in the folder does not recall. Its **Merge** button drafts a
  first message for an agent that adds the folder's tag to them.

Select a folder's row, or its **Brief** button, to draft a first message
for a new agent in that folder. The layer recalls what memory holds on the
folder's tag: the facts, newest first, and the past sessions they came
from, with the command that resumes each. You add the task and start the
agent.

A folder with no memories, no missed session and no split tag gets no
line. When two folders with different checkouts have the same name, they
share one tag, and the tooltip says so.

The totals above the layer's table show:

- **Memories** and **Last write** for the whole bank.
- **Failed**: the operations that failed in a window, by type. The value
  is red when a retain failed. Choose the window with **Failures** in the
  layer's sheet: 1 hour, 24 hours (the default), 7 days or 30 days. With 1
  hour, a failure stops showing an hour after it. When the window holds
  100 failures or more, the value ends with `+`: the layer reads them in
  pages of 100, about 1,000 at most, and the list can change between two
  reads, so the count is not exact.
- **Queued**: the operations that wait. It is amber from 50.
- **Lost tags**: project tags that no folder on this Mac maps to. Usually
  the folder was renamed or moved. The layer counts only the memories that
  have no other tag, because no session recalls them. The layer finds the
  live folders in Simul's projects and in omp's session store. When there
  are lost tags, the card's header has **Fix lost tags**. It drafts a
  first message that lists each lost tag, its counts and the folders
  where omp used it.

The layer reads omp's own settings: `HINDSIGHT_API_URL`,
`HINDSIGHT_API_TOKEN`, `HINDSIGHT_BANK_ID` and `HINDSIGHT_SCOPING` from
the environment, then the `hindsight` block of omp's `config.yml`. It needs
the scoping `per-project-tagged`, omp's default. With another scoping, the
layer shows no chip. It sends the token to Hindsight in a file, never on a
command line. It needs `curl`, `git` and `jq`.

Each run makes a few calls to Hindsight, at most 8 at a time. The layer
runs every 10 minutes, and each run has a 25-second limit. When Hindsight
does not answer, refuses the token or answers in an unknown shape, the run
fails. Simul then keeps the last facts, and Tern's log gives the reason.

Install it with one symbolic link to the live release:

```sh
d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
mkdir -p "$d"
ln -s ~/.local/share/tern-plugins/simul/current/connectors/hindsight/layer.sh "$d/hindsight"
```

The chip **Hindsight** shows within 30 seconds. To remove the layer, delete
the link.
