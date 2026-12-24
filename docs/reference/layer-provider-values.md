# Provider values and lists

Open a layer's sheet to choose which facts to show in Projects. The [provider answer](layer-provider-contract.md#the-answer) can supply numbers, totals, options and a suggested layer view.

## Values and views

Choose facts in the layer's sheet. Supply these optional fields to let Simul turn the values into facts, a table or bars. See [Place a layer and shape its card](../guide/project-layers.md#place-a-layer-and-shape-its-card).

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
| `cols` | A list of columns, each with `id`, `label` and optional `kind`. Each `id` must be unique and use at most 16 lower-case letters, digits or underscores. |
| `cols[].kind` | `num` (the default, `14`), `money` (dollars, `$41.20`), `percent` (`8` shows as `8%`), `delta` (`43` shows as `+43%`), `tokens` (`1.2B`), `age` (epoch seconds, `4m ago`), `meter` (0 to 1, `84%`) or `trend` (a list of numbers, oldest first). A trend shows as a chart and cannot appear as a fact. |
| `cols[].unit` | The word after a `num` or `tokens` fact, as in `14 sessions`. Tables and bars leave it out. |
| `cols[].unit_one` | The word when the value is 1, as in `1 session`. The default is `unit`. |
| `cols[].stack` | In versions 2 and 3, a list of two to eight column IDs in the order the bar shows them. The stack and its parts must use `num`, `money` or `tokens`. List each part once. A part cannot be a stack. The legend names the parts. Simul shows an empty bar if a part is missing or negative, or the parts do not add up to the value within 1%. |
| `cols[].solo` | In versions 2 and 3, `true` keeps the column's fact on its own in a project header. |
| `totals` | Figures over all folders, above the table or bars. Each entry needs strings for `label` and `value`. `sub` and `tone` are optional. |
| `view.facts` | A list of column IDs for the project card's row and the line in cards by layer, in display order. If you omit it, Simul selects every non-trend column. If there are none, it uses the folder's `bits`. |
| `view.head` | A list of column IDs for the project header. Select **+N** when it appears to see more facts. The default selects none. |
| `view.start` | A list of column IDs for the layer's panel in the second step of the new-agent form. The panel can list the folder's `items` and the selected columns' `lines`. The default selects none. Choose facts under **Start** in the layer's sheet to show its panel. |
| `view.shape` | The suggested card in cards by layer: `list`, `table` or `bars`. A table needs columns. Bars need a `num`, `money` or `tokens` column. |
| `view.span` | Simul ignores this field. |
| `view.bar` | The `num`, `money` or `tokens` column to draw as bars if the selected row facts have no column of these kinds. Simul uses the first column of these kinds if `view.bar` is absent or invalid. |
| `view.mark` | In versions 2 and 3, a line across each stacked bar. Use a numeric `value` from 0 to less than `1e15` on the scale of the bars. Give it a `label` for the legend. Simul needs at least one column with a valid `stack`. |
| `view.place` | `line` uses the header without a row. `off` hides the layer on project cards. `row` leaves the usual header and row choices in place. Use `view.head` and `view.facts` in a new provider. |
| `options` | Choices keyed by ID. An ID has at most 16 lower-case letters, digits or underscores. Each choice has a `label` (default: the ID) and at least two distinct `values`. Values are non-empty strings with no control characters or surrounding whitespace. Set `default` to one of the values or omit it to use the first. Simul takes the choices from the describe answer. |
| `dirs.*.vals` | Values keyed by column ID. A folder with valid values needs no `bits`. Simul limits a meter to 0–1. For a trend with more than 30 points, it averages consecutive samples to show at most 30 points. The last point stays exact. |
| `dirs.*.tones` | Tones keyed by column ID for facts from values: `bad`, `warn`, `accent` or `strong`. |

Choose an option in the layer's sheet to ask the provider for new facts. Each run's request gives the chosen or default value of each option by ID. If panes choose different values, the lowest pane number with a valid choice wins.

```json
{ "simul_layer": 1, "dirs": ["/Users/me/code/app"], "forge": [], "options": { "window": "30d" } }
```

An option has one value across **Header**, **Row** and **Start**. Use options to change counts or marks. If an option changes what a list shows, name the affected places in the option's label. Give each list its own column so people can choose where it appears.

Simul ignores invalid columns, totals, view fields or options, and values for columns the answer does not list.

## Lines for a column

Select **Header** to see a column's value in the header. Select **Row** to show its lines below the layer's row. To give a column lines, use `simul_layer: 3` with `lines: true` on the column.

Put each folder's lists in `dirs.*.lines` by column ID. They use the same fields, actions and limits as [items](layer-provider-actions.md#items-and-actions). Simul ignores lists for columns without `lines: true`.

Keep the items in each list separate. Simul combines the selected lists in a row and shows each item key only once. An action on a line runs the item of the list that the line came from, so two lists can use one key. A [requested draft](layer-provider-actions.md#request-a-draft-on-tap) does not name the list: if the two lists need different prompts, give their actions different keys. To show a total without a list, give the column a count in `vals` and omit `lines: true` and its list.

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
