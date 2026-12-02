# Provider items and actions

Select a line or its button to open a draft, a file or a link, or to ask the provider to run again. Programs use these fields in a [provider answer](layer-provider-contract.md#the-answer).

## Items and actions

Read the items under a folder on a project card or in a layer's list card. Choose **N more** to see items after the first eight. Items and actions need answer version `2` or `3`.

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
| `actions` | A list of buttons on the layer's card header. |
| `dirs.*.actions` | A list of buttons for the folder's line. |
| `dirs.*.tap` | One action for the folder's row, header widget and line in cards by layer. The project name still opens the project page. |
| `dirs.*.items` | A list of items under the folder, in display order. |
| `items[].text` | The line's text. Required. |
| `items[].key` | A stable ID for the item. The default uses `text`. Simul keeps the first item with each key. |
| `items[].sub` | Text for a second line. |
| `items[].tone` | `bad` (red), `warn` (the warning colour), `accent` (the accent colour) or `strong` (the main text colour). The tone applies to the second line or, without one, to the text. |
| `items[].actions` | A list of buttons for the item's line. |
| `items[].tap` | One action for the item's line. An item does not use its folder's `tap` as a fallback. |

Use `tap` to add an action to a line without a separate button. Its `label` sets the tooltip. Without a label, the tooltip describes the action. On cards, a line without a valid `tap` has no action of its own. If an answer changes an unkeyed tap, Simul ignores clicks on the old line.

### Action fields

Choose a button to run the action it names. Each action needs a `kind`.

| Kind | What it does | Fields |
| --- | --- | --- |
| `draft` | Opens [New agent](../guide/new-agent.md) with a draft. Review the message and open the new agent yourself. | Use `prompt` for inline text, up to 8,000 characters. Tabs and line breaks stay. Use `prompt_from: "run"` and `key` to [request a draft](#request-a-draft-on-tap). Omit both prompt fields for a blank draft. `cwd` must be absolute if supplied. It defaults to the line or item's folder. A header draft needs a folder in the action or the draft reply. |
| `open` | Opens the file in a new Tern editor tab. | `path`, an absolute path. Required. |
| `refresh` | Asks Simul to [run the provider again](layer-providers.md#when-simul-calls-it) for all its folders. | None. |
| `link` | Opens a web page or a link that a Tern plugin handles, such as `rumen-project:<id>` or `tern-forge-queue://queue?repo=owner/name`. | `url`, valid UTF-8, at most 1,024 bytes, with no spaces or control characters. An `http` or `https` URL needs a plain host and can have a numeric port. Do not use credentials or bracketed IPv6. Simul refuses `file:`, `javascript:`, `data:`, `vbscript:`, `blob:` and `about:` links. Required. |

Use absolute paths in `path` and `cwd`. Each path must use valid UTF-8, with no control characters and a limit of 1,024 bytes.
Use 1–200 UTF-8 characters with no control characters for an item or action key.

Each action can also have these fields:

- `label`: the button's text. Without it, the button shows only its icon.
- `icon`: a Tern icon name. See `tern docs elements/data`, **Icon names**. The defaults are `sparkle` for `draft`, `file` for `open`, `refresh` for `refresh` and `open` for `link`. An unknown icon name can leave a button empty.
- `title`: the button's tooltip, up to 200 characters. The default uses the label or a short description of the action.
- `key`: a stable ID. Simul uses the key if the action has one, or its place in the list if it has none. Give buttons keys if the list can change between runs. A click on an older card then cannot select a different button by position.

Simul ignores unknown action kinds, `open` without an absolute `path` and `link` without a usable `url`.
It also ignores drafts with an invalid `cwd` and repeated keys in one action list.
For a header draft, give an absolute `cwd` unless you use `prompt_from: "run"`.

- On the Mac, `open` and `link` use the Tern window.
- On the phone, `open` and `link` do not respond to a tap.

### Request a draft on tap

Choose **Fix** in this example to ask the provider to prepare a draft. Use `{"kind":"draft","prompt_from":"run","key":"fix","label":"Fix"}` in the answer. The `key` is required. Simul adds `act` to the usual request:

```json
{
  "simul_layer": 1,
  "dirs": ["/Users/me/code/app"],
  "forge": [],
  "act": { "key": "fix", "dir": "/Users/me/code/app", "item": "lint" }
}
```

`dir` names the folder you select, even if the action gives a different `cwd`. `item` is the item's key, or `""` on a folder line. For an action on the layer card's header, both are `""`. Return a prompt in place of the layer answer:

```json
{ "simul_layer": 2, "prompt": "Fix the lint errors.\nRun the linter after.", "cwd": "/Users/me/code/app" }
```

Use `simul_layer: 2` or `3`. The reply's `cwd` replaces the action's folder and follows the same path rules. Omit it to keep that folder. Simul applies the inline prompt rules. It refuses an empty prompt or a draft without a valid folder.

The draft opens only in the Simul pane that requests it. Simul never sends it for you. It ignores repeat taps while the provider prepares the draft. A failed call or a timeout after 30 seconds opens nothing and keeps the facts.

On the new-agent form's second step, a draft adds its prompt after any text already in the message.
If the draft needs the provider to run, keep the same form and folder open until the answer arrives.
