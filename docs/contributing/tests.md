# Tests

```sh
brew install luau
bash tests/run.sh
```

`tests/run.sh` runs every `tests/*.test.luau` with `luau` and every
`tests/*.test.sh` with bash. It exits 1 when one fails. They cover the model,
the progress and transcript readers, the classifier's prompt and parser and `tools/classify.sh`
(with a stubbed `omp`; stub `security` and `curl` must never run), the editor and the reply states,
the window half's actions (with a fake agents API), both views (with a fake
`tern.ui` that records nodes), the queue logic in `simul.luau`, the past
sessions' reader and its `sh` script (on session folders in a temporary
directory), the projects of Tern sessions and their memory, omp's ask dialog
as the window reads it and the events that answer it (on docks captured from
real omps, `tests/samples/surfaces.luau`), the right-click menus (which entries
each card, line and card offers and in which states, that no entry repeats a
click, that every entry is an act the roster runs, that no label holds agent
text) and the settings switches, folded
project cards, when the roster reloads a stopped window half, and the cache
tones through Luau and through the bar script's `jq`.
`tests/glide.test.luau` covers the outgoing content, delayed successor,
layout direction, rapid returns, selection and filter changes, independent
rosters, expiry, and a successor that moves during its own entrance.
`tests/carousel.test.luau` covers the carousel's distance classes, the roll a
step starts (only within the open card's stack, alternating tags, ending
after 260 ms), the open card's place, the quiet setting, the cards above the
open one that a list update compares, the `start` alignment, and the
distances around a glide's ghost; the view tests check the classes, the
`3 of 4` and `3/4` texts, the quiet lanes, the rich fill and the projects
view's lines. `tests/styles.test.sh` checks that `carousel.css` is what
`tools/carousel-css.py` writes and that the styles stay under Tern's 256 KiB.

For editor type checks of `window.luau`, `host.luau` and `publish.luau`, run
`tern plugin types .` and point luau-lsp at the generated `tern.d.luau`.
