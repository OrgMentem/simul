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
