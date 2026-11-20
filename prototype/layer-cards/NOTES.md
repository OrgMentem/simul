# PROTOTYPE: layer cards (the pivot)

Question: how should Projects look with cards by layer, and is the pivot
(cards by project ⇄ cards by layer) the right first step towards composable
views? Design: `dev/composable-projects-view.md`.

Run: `prototype/layer-cards/run` (sandbox `layercards`, fixture, Projects
with the Git, Tracker and Forge chips on, cards by layer). `[` `]` designs,
`{` `}` devices. `run stop` ends it. `shots [OUT] [SIZES]`.

| Design | Cards by layer |
| --- | --- |
| 0 today | no pivot, cards by project only |
| A list | a card per layer; a line per folder with facts, heaviest first |
| B worst | as A, but the folders whose facts weigh nothing are one quiet line |
| C matrix | one card: a row per folder, a column per layer |

The pivot: two icon chips before the layer chips on the Mac (`folder`,
`columns`); on the phone the lane toggle is the pivot on Projects. A line's
tap opens the project's page (a repo: the git block); a tap on git's facts
opens the git block, as on the cards by project.

Built for real under the gate (stays when a design lands):
`lib/facts.luau` (the fact table, tests in `tests/facts.test.luau`), the
cards by project rendered from it with no visible change,
`lib/v_layer_cards.luau`, `ui.pivot` (saved), the `pivot=` act.

Gaps: the lines are no j/k stops (no folder cursor yet); with the repos chip
on, the repos' folders are rows, but providers are asked only for the card
folders; areas order the rows but draw no area groups; cold.css is left out
of the prototype's styles for the 256 KiB limit; the phone presets are a
Mac window in the phone shell.

Verdict: (the user)
