# Roster keys

Press `?` (the header has no keys icon; click `? keys` in the dock) for the
sheet built from `KEYS` in `lib/keys.luau`; the dock and this table come from the same list. Input goes
first to the open sheet, then to the focused editor, then to card scrolling,
the digit chords (the quick replies `⌃1` to `⌃4`, a dialog's `⌃1` to `⌃8`)
and `⌥⏎`, then to the current view; a modifier chord nobody owns goes back to Tern. The cursor
follows the same agent across updates; Enter jumps to that agent, as a click
on the open card's text does (on a past session's line it resumes that
session). An
uppercase letter means Shift plus that letter. The digit chords use Control
(0.33.0): Tern binds `⌥1` to `⌥9` and `⌘1` to `⌘9` to its own tabs
(`goto_tab`), and a plugin's key hook never sees a chord Tern binds. A
command's `available` does not hand such a chord back to Tern either: a
keybinding to a plugin command always runs the command (Tern 0.9.10 sandbox,
2026-11-03).

| Scope | Keys | Does |
| --- | --- | --- |
| global | `⌥⌘j` | next agent that needs you |
| global | `⌃⌥⌘j` | agent that needs you most |
| global | `⌃⌥⌘k` | previous agent in the queue |
| global | `⌃⌥⌘h` | recently focused agent |
| global | `⌃⌥⌘m` | show the roster |
| global | `⌃⌥⌘1–5` | jump to marker 1 to 5 |
| global | `⌃⌥⌘n` | dismiss the focused agent |
| global | `⌥⌘J` | back to the pane before the jump |
| views | `1` | agents |
| views | `2` | projects |
| views | `/` | search |
| views | `,` | settings |
| views | `?` | keys |
| show areas on, open find field | `⇥` | open the areas panel on its options |
| show areas on, at rest or in the panel | `e` | switch "all" and "Follow Focus"; in find with the panel closed, type `e` |
| areas panel | `↑` `↓` | walk the options, areas, "No area" and "Edit mapping" |
| areas panel | `←` `→` | change the options from any row |
| areas panel | `space` | activate the row and stay |
| areas panel | `⏎` | activate the row and close |
| areas panel | `⇥` `esc` | close and return to find |
| areas panel | other text, including `?` | close and type into find; the dock's keys button still opens help |
| agents | `h` `l` | lane (also ← →) |
| agents | `j` `k` | card (also ↑ ↓) |
| agents | `;` `'` | previous / next member of the open crew |
| agents | `⏎` | jump to the agent |
| agents | `n` | new agent |
| projects | `j` `k` | line (also ↑ ↓) |
| projects | `⏎` | jump to the agent |
| projects | `⏎` | resume the session (on a past session's line) |
| projects | `n` | new agent in this project (the plus of the cursor's project card) |
| projects | `o` | explore the past sessions of this project (the card's `N older ›` button) |
| open card, both views | `⌥↑` / `⌥↓` | scroll the card one page |
| open card, both views | `⌃y` / `⌃e` | scroll the card one line |
| open card, both views | `⌃u` / `⌃d` | scroll the card six lines |
| open card, both views | `⌃b` / `⌃f` | scroll the card one page |
| open card, both views | `⇥` | reply |
| open card, both views | `⌃1–4` | send the n-th quick action the card shows (not to a working agent) |
| open card, both views | `x` | close the agent (a working one asks first; any other waits 6 s for an undo) |
| agents view | `u` or `⌘z` | undo the newest close while it waits |
| open card, both views | `d` | mark as done (a needs-you card) |
| open card, both views | `s` | snooze (a needs-you card with more than 2 min of cache) |
| open card, both views | `S` | wake a snoozed card back into needs you |
| agents view, idle lane | `J` / `K` | the next tier's first card / this tier's first card, or the tier before's |
| open card, both views | `b` | bring back |
| open card, both views | `i` | interrupt |
| open card, both views | `g` | its folder in the git block (also on a selected card) |
| open card, both views | `r` | restart review (an agent runs an older omp) |
| open card, both views | `r` | restart it (Tern stopped drawing it: its card says `Not drawn`) |
| open card, both views | `esc` | close the card |
| open card, both views | `⌃1–8` | answer with that option (a check on a multi-select question; a dialog read from the pane) |
| open card, both views | `⌥⏎` | send the answers (a multi-select question, the review) |
| open card, both views | `⌥⏎` | show the question (a dialog hidden in its pane) |
| open card, both views | `⇥` | your own answer (omp's field is open for one) |
| open card, both views | `⇥` | your note (omp's field is open for a note on an option) |
| open card, both views | `⇥` | answer with the keys (a dialog's question, review or hidden question) |
| a dialog with the keys | `j` `k` (also `↑` `↓`) | move the cursor over the options and fields of your own |
| a dialog with the keys | `h` `l` (also `←` `→` `⇧⇥` `⇥`) | previous or next question, the Review last (the card's **back** button also goes back, on a tap or a click) |
| a dialog with the keys | `space` | pick the option, check it, or open its field (on the review: Submit; hidden: Show) |
| a dialog with the keys | `n` | a note on the option under the cursor, as omp's own `n`; every other letter does nothing |
| a dialog with the keys | `⏎` send when Return sends; `⌘⏎` send · `⏎` picks otherwise | send: the option under the cursor, or the checks, the form's Next or Submit, the review |
| a dialog with the keys | `esc` | give the keys back to the view |
| editor | `⏎` send · `⇧⏎` new line when Return sends; `⌘⏎` send · `⏎` new line otherwise | send (to a working agent: then pick how omp takes it) |
| editor | `⇥` | omp's guess back in the empty field (its placeholder) |
| editor | `⌃1–4` | send the n-th quick action; the draft stays (not in a dialog answer, nor to a working agent) |
| editor | `⌃1` `⌃2` `⌃3` | steer, after the turn, interrupt and send (a working agent's send) |
| editor | `esc` | back to the text (a working agent's send) |
| editor | `esc` | leave the editor; the draft stays (in omp's open note or own-answer field, or a form's field on the card: close it, back to the options) |
| editor, search, new agent, settings fields | click or tap, drag, `⇧`-arrows, `⌘A`, `↑` `↓` between drawn lines, `⌘←` `⌘→` | Tern's native editing: place the caret, select, move (0.72.0); typing and deleting edit at the caret |
| editor, search | `⏎` | keep the filter |
| editor, search | `esc` | clear and close search |
| settings sheet | `↑` `↓` / `j` `k` | choose a row on this page |
| settings sheet | `1` / `2` | General / Replies |
| settings sheet | `⇥` / `⇧⇥` | next / previous page, outside a quick action's edit |
| settings sheet | `←` `→` / `h` `l` | change a choice (Return key, Palette, …); on the classifier model, off and back |
| settings sheet | `↑` `↓` / `⏎` | in the classifier model's list: choose a role or model / pick it |
| settings sheet | `⌫` | reset the selected row, outside a field |
| settings sheet | `⌥↑` / `⌥↓` | move the quick action at the cursor one place |
| settings sheet | `⏎` / Space | change it |
| settings sheet | `esc` / `,` | close; Escape first cancels a field edit |
| project page | `esc` | back to the projects (while its logo path is edited: stop editing) |
| project page | `⏎` | save the logo path, while it is edited |
| settings sheet, quick action's edit | `⇥` / `⇧⇥` | button text or what it sends |
| keys sheet | `esc` | close |
| confirm sheets | `⇥` `←` `→` | cancel or confirm (starts on confirm) |
| confirm sheets | `⏎` | do the chosen button |
| confirm sheets | `esc` | cancel |
| new agent, where | `↑` `↓` `←` `→` | choose the previous or next card (over a message typed into the search, the first arrow only puts the cursor on the newest) |
| new agent, where | `⏎` | next (over a message and no arrow: shakes the line, picks nothing) |
| new agent, where | `⌃⌥n` | new project |
| new agent, where | `⌃⌥t` | temp, no project |
| new agent, new project's name | `⏎` | next: the message, in the folder the name makes |
| new agent, new project's name | `esc` | back to the projects |
| new agent, where | `esc` | clear the filter, then cancel |
| new agent, what, a new project | `⌃⌥g` | toggle `git init` in the new folder |
| new agent, what | `⏎` when Return sends; `⌘⏎` otherwise | start the agent |
| new agent, what | `⇧⏎` when Return sends; `⏎` otherwise | new line |
| new agent, what, empty message | fresh `⌫` | back; repeats within 400 ms stay in the message |
| new agent, what | `⌃p` / `⌃P` (omp's model chords; your omp keybindings file wins) | next / previous configured model role |
| new agent, what | `⇧⇥` (omp's thinking chord; your omp keybindings file wins) | cycle thinking: auto, off, low, medium, high, xhigh, max |
| new agent, what | `⌃⌥w` | toggle the omp-managed worktree (not for a new project or temp) |
| new agent, what | `esc` | cancel |
| session explorer | `j` `k` | session (also ↑ ↓) |
| session explorer | `⏎` | resume it |
| session explorer | `esc` | close |

**Return key** is one segmented settings row. **Auto** is the default;
**Send** sends on Return everywhere, and **New line** inserts a line everywhere.
Use ↑↓ to select the row, ⏎ or ←→ to change it, and Backspace to restore
Auto. Shift-Return always adds a line, and Command-Return always sends.
The field hints, dock and keys sheet resolve the bindings from `lib/keys.luau`.
Auto uses pane size: fewer than 65 columns or 25 rows counts as touch.
A small Mac pane therefore counts as touch too; the setting overrides that guess.
The Mac sandbox checks these sizes, not the physical iPhone.
