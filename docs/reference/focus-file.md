# The focus file

Write the focus file to report a Focus name or select
[spheres](../guide/spheres-and-focus.md#shown-spheres-and-focus) directly.
Use `${XDG_STATE_HOME:-$HOME/.local/state}/simul/focus.json`.
See [Shown spheres and Focus](../guide/spheres-and-focus.md) for setup.

Write a JSON object with numeric `version` 2.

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
| `version` | Readers also accept `1`. Version `1` cannot hold a direct sphere choice. |
| `mode` | Active Focus name. An absent value, `null` or an empty string means no active Focus. Names match exactly. |
| `modes` | Optional array of known names. Keep each nonempty string once, in writer order. |
| `looks` | Optional map from Focus names to objects with `symbol` or `tint` strings, or both. Each object needs at least one nonempty string. Readers ignore empty names. This key selects no spheres. |
| `spheres` | Optional array of names to show directly. Omit or use `null` to let `mode` decide. |
| `at` | Time in Unix seconds. |
| `by` | Text naming the writer. |

If `spheres` is an array in version `2`, show its known names in
[spheres file](spheres-file.md) order. Otherwise, match the exact `mode`
to each sphere's `modes`. From the file alone, show everything if no
known names match or the file is missing or invalid. Check each card's
[display sphere](spheres-file.md#3-which-spheres-hold-a-folder). Each tool
decides whether to show **Other**.

1. When writing `mode`, omit `spheres` to end a direct choice.
   Keep `modes` and `looks` unless you have new values.
2. When writing `spheres`, keep `mode`, `modes` and `looks`.
3. Write the whole file to a temporary file in the same folder.
4. Rename it over the focus file. Use no lock. The last writer wins.

## The `simul focus` command

| Command | What it does |
| --- | --- |
| `simul focus get` | Reports which spheres the focus file shows, whether a direct choice or the Focus name selects them. It does not read the Mac's own Focus. It also reports the current Focus name and known names. Use `--json` for JSON output with a `direct` flag. |
| `simul focus set NAME...` | Writes a direct choice of spheres. It refuses unknown names. |
| `simul focus clear` | Clears the direct choice so the Focus name in the file decides again. |
| `simul focus mode NAME` | Writes the current Focus name and ends a direct choice. Use `simul focus mode --clear` to clear the name too. |

With `focus mode`, repeat `--known NAME` for known names and
`--look NAME=SYMBOL,TINT` for their symbols and colours. Use `--by TEXT`
with `focus set`, `focus clear` or `focus mode` to name the writer.

## Create a focus file

Use this POSIX shell example only if you do not have a focus file.
On Windows, use Git Bash. The script creates a focus file for **Work**:

```sh
(
    dir=${XDG_STATE_HOME:-$HOME/.local/state}/simul
    mkdir -p "$dir" || exit 1
    if [ -e "$dir/focus.json" ] || [ -L "$dir/focus.json" ]; then
        exit 1
    fi
    printf '{"version":2,"mode":"Work","at":%s,"by":"my-hook"}\n' "$(date +%s)" > "$dir/.focus.tmp" || exit 1
    mv "$dir/.focus.tmp" "$dir/focus.json"
)
```

For an existing file, [`simul focus mode Work`](#the-simul-focus-command)
reports **Work** and `simul focus mode --clear` clears the Focus name.
Both commands keep `modes` and `looks`.
