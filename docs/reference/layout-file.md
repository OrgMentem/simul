# The layout file

The layout file holds layout settings that the layers' sheets and chips
cannot set. It is one JSON file, and every Simul window uses it. Today it
holds one setting: the order of the widgets beside a project's name.

## Where it is

Make the file `$XDG_CONFIG_HOME/simul/layout.json` (default
`~/.config/simul/layout.json`). It may be a symbolic link. Simul reads it
every 30 seconds, so a change shows within half a minute. You do not have
to reload anything.

```json
{
  "header_order": ["git", "health", "agents"]
}
```

## Settings

| Field | Meaning |
| --- | --- |
| `header_order` | The order of the widgets beside a project's name on its card. Name layers by id: `agents`, `history`, `git`, `health`, `context`, `forge`, or a [layer provider's](layer-providers.md) id. The layers you name come first, in your order. The other layers follow in the layers' order. An empty list, `null`, or no field uses the layers' order. At most 32 ids. |

The layers' order, which you set with **Reorder** under the layers' chips,
still orders the rows on a project card, the cards by layer and the chips
(see [Projects view](../guide/projects-view.md#layers)). A widget shows only
for a layer that is on and that has facts in its header slot.

## When the file is wrong

Simul checks the whole file before it uses it. If a setting is wrong, Simul
ignores the whole file and keeps the last good settings. These are wrong:

- a file larger than 64 KiB, or one Simul cannot read within 5 seconds;
- text that is not a JSON object;
- a `header_order` that is not a list;
- an entry that is not a layer id (lower-case letters, digits, `-` and `_`,
  at most 32 characters);
- the same layer twice;
- more than 32 layers.

Simul writes the reason to Tern's log once (`simul host: ignored …`). Simul
ignores fields that it does not know. If you delete the file, the defaults
come back.

Check a file before you save it (this checks the same rules for
`header_order`):

```sh
f="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layout.json"
jq -e 'type == "object" and ((.header_order // []) | type == "array"
  and all(type == "string" and test("^[a-z0-9][a-z0-9_-]{0,31}$"))
  and length <= 32 and (unique | length) == length)' "$f"
```
