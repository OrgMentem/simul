# The layout file

Use the layout file to set the order of the widgets beside a project's name.
Every Simul window uses the same JSON file.

## Where it is

The layout file does not work on Windows.
Save a JSON object at `$XDG_CONFIG_HOME/simul/layout.json` to change the order.
If `XDG_CONFIG_HOME` is unset or empty, use `~/.config/simul/layout.json`.
The file can be a symbolic link. Simul reads it every 30 seconds, without a reload.

```json
{
  "header_order": ["git", "health", "agents"]
}
```

## Settings

Use `header_order` to name the layers in the order you want their widgets to appear.
Use layer IDs: `agents`, `git`, `health`, `context`, `forge`, `run`, or a [layer provider's ID](layer-providers.md#install-a-provider).
The layers you name come first. Other layers follow in the order you set in the [layers menu](../guide/project-layers.md#layers).
An empty list, `null` or no `header_order` uses the order from the menu for all layers.

A widget appears only when its layer is on and has facts to show in the header.
The menu's order still applies to the rows on a project card, the cards by layer and the menu itself.

## When the file is wrong

Check Tern's log if Simul does not use your file. A message starts with `simul host: ignored …`.
Simul keeps the last good settings and logs each problem once:

- The file is larger than 64 KiB or Simul cannot read it within 5 seconds.
- The file does not contain a JSON object.
- `header_order` has a value other than a list or `null`.
- An entry is not a string of 1 to 32 characters.
- An entry does not start with a lower-case letter or digit.
- An entry contains characters other than lower-case letters, digits, `-` or `_`.
- The list repeats a layer ID.

Simul ignores fields it does not know. Delete the file to use the order from the layers menu again.

Use this command to check the JSON object and the entries in `header_order`:

```sh
f="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layout.json"
jq -e 'type == "object" and ((.header_order | if . == null then [] else . end) | type == "array"
  and all(type == "string" and test("^[a-z0-9][a-z0-9_-]{0,31}$"))
  and (unique | length) == length)' "$f"
```
