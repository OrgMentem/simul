# Layer providers

A layer provider adds your own facts to the projects view. Each provider is
one program. Simul gives it the folders of the project cards on screen, and
the program answers a few short facts for each folder. Simul shows them on
the line under each card's header, or as a card of their own in cards by
layer, with a chip of their own in the bar, next to **git**, **forge** and
**repos** (see [Projects view](../guide/projects-view.md#layers)).

Simul runs no provider code in its own process. A slow or broken provider
loses only its own facts. Simul ships no providers; a provider lives in your
config folder, so you keep it when Simul updates.

## Install a provider

1. Make the folder `$XDG_CONFIG_HOME/simul/layers` (default
   `~/.config/simul/layers`).
2. Put the program there, or a symbolic link to it. Make it executable
   (`chmod +x`). It needs a `#!` line if it is a script.
3. Simul looks at the folder every 30 seconds and then asks the new program
   for its chip. The chip shows in the projects view when the program
   answers. Tap it to turn it on.

The provider's **id** is its file name up to the first dot: `ci.sh` is `ci`.
An id starts with a lower-case letter or a digit, then has lower-case
letters, digits, `-` and `_`, at most 32 characters. It cannot be `git`,
`forge` or `repos`. Simul ignores folders in the layers folder and reads at
most 8 providers. The block remembers which chips are on, by id.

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

- `dirs`: the absolute folders of the project cards in every open Simul
  roster, sorted (at most 64). Empty when the provider's chip is off.
- `forge`: the folders that Simul's own forge read (GitHub through `gh`, or a
  Forgejo token) looked at and did not answer. Simul fills it only while the
  **forge** chip is on and only for a provider that says it can fill forge
  (below). Else it is empty. While the forge chip is on, Simul runs such a
  provider for these folders even when the provider's own chip is off.

The first call for a provider (the describe call) has empty lists. It asks
only for the chip's label, icon, title and `every`.

The program runs with `PATH=/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:~/.local/bin`
added to Tern's environment. It has 30 seconds. Simul runs one call per
provider at a time.

## The answer

The program writes one JSON object to standard output and exits 0:

```json
{
  "simul_layer": 1,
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
| `simul_layer` | yes | The contract version. Today it is `1`. Simul refuses another number. |
| `label` | yes | The chip's text, at most 16 characters. |
| `icon` | no | A Tern icon name, for example `list-checks`, `bug`, `flag` or `box`: lower-case letters, digits, `-` and `:`, at most 40 characters. Default `plug`. |
| `title` | no | The chip's tooltip, at most 200 characters. Default: the label. |
| `every` | no | Seconds between runs while Simul asks for the provider: 30 to 3600, default 180. |
| `dirs` | no | Facts by absolute folder. Simul keeps every folder in the answer; a card shows the facts of its own folder. A run replaces all the facts of the last run. |
| `dirs.*.bits` | yes | One to four short facts, in the order they show. Each `text` has at most 24 characters. |
| `dirs.*.bits[].tone` | no | `bad` (red, bold), `warn` (amber), `accent` (the accent colour) or `strong` (the main text colour). Without it the fact uses the line's quiet colour. |
| `dirs.*.title` | no | The line's tooltip for this provider, at most 200 characters. Default: the label and the facts. |
| `dirs.*.quiet` | no | `true` when these facts need no look now. With cards by layer, the quiet folders share one line at the foot of the provider's card. Default `false`. |
| `forge` | no | Its presence says the provider can fill the **forge** chip. Its values (`pr` open pull requests, `is` open issues) count only for the folders the request listed in `forge`. Simul's own forge count always wins. |

Simul cuts longer text with an ellipsis, turns control characters into
spaces, and drops a folder that is not absolute or has no facts. An answer
over 1 MiB is refused.

## When Simul calls it

- **Describe.** When the file appears, again every 10 minutes, and every 30
  seconds while the provider has not answered a describe call. A describe
  answer sets the chip; it does not change the facts. When you change the
  program, its new label or icon shows at the next describe.
- **Run.** While its chip is on, or while the forge chip is on and Simul has
  folders for it to fill: at once when that starts or the folders change,
  then every `every` seconds.

A failed describe (exit status not 0, a timeout, an answer over 1 MiB, or an
answer Simul refuses) removes the chip until the next describe works. A
failed run keeps the last facts, so exit with a status other than 0 when a
read fails. Simul writes the first failure of each kind to Tern's log
(`simul host: layer provider …`).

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
