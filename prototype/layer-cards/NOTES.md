# PROTOTYPE: layer cards (the pivot)

Question: how should Projects look with cards by layer, and is the pivot
(cards by project ⇄ cards by layer) the right first step towards composable
views? Design: `dev/composable-projects-view.md`.

Run: `prototype/layer-cards/run` (sandbox `layercards`, fixture, Projects
with the Git, Tracker and Forge chips on, cards by layer). `[` `]` designs,
`{` `}` devices. `run stop` ends it. `shots [OUT] [SIZES]`.

Round 1 (A list, B quiet folded, C matrix): the user chose B, "but let the
layer decide what gets hidden", and the phone row's pivot on the lane
toggle "doesn't work as expected … the projects and agents toggles stick to
their respective sides … this way we're stacking one toggle on another".

Round 2:

| Design | What it shows |
| --- | --- |
| 0 today | no pivot, cards by project only |
| B | cards by layer, heaviest first; the folders the layer calls quiet share one line |

- Quiet is the layer's call: git (a branch alone, or changes an agent works
  on, nothing to push), forge (issues, no PR), a provider
  (`dirs.*.quiet: true`; the fixture tracker: no P0 and nothing new this
  week).
- Phone row: the projects toggle (cards by project, cards by layer) sits
  where the view switch was, the lane toggle stays on its side. Each half goes
  straight there from either view; the toggle of the view not shown is unlit.
  Checked by taps in the phone shell: lane toggle from Projects → Agents;
  the project half from Agents → Projects by project; the layer half →
  Projects by layer.
- Mac: two icon chips before the layer chips.

Built for real under the gate (stays when the design lands):
`lib/facts.luau` (tests in `tests/facts.test.luau`), the cards by project
rendered from it with no visible change, `lib/v_layer_cards.luau`,
`ui.pivot` (saved), the `pivot=` act (from Agents it opens Projects),
`quiet` in the provider contract (`lib/layers.luau`, tests).

Gaps: the lines are no j/k stops (no folder cursor yet); with the repos chip
on, the repos' folders are rows, but providers are asked only for the card
folders; areas order the rows but draw no area groups; the quiet line is not
tappable; cold.css is left out of the prototype's styles for the 256 KiB
limit; the phone presets are a Mac window in the phone shell.

Verdict: (the user)
