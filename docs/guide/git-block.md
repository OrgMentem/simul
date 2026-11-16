# The git block

Radar opens Tern's own git block (`cx.git:open`), the repo's graph, diffs,
staging and commits, from three places (0.43.0; user, 2026-11-04: "tern
has a built-in git block. any way to integrate it with radar?"):

- an agent's card: the branch icon first in an open card's corner, or `g`
  on the selected card, opens the agent's folder beside the agent's pane
  (its session and tab come forward first), to review what it changed. An
  agent of another window has no pane here, so its block opens as a tab;
- a project card's git facts, or its right-click entry **open in the git
  block**, as a new tab;
- a line of the repos card, as a new tab.

A git block of the window whose root holds the folder comes forward
instead of a second one (Tern's own `open` reuses a block only in the
current tab). The window half does the open (the `git` action). Tern's git
API is desktop only, so the phone hides it (0.45.2; user, 2026-11-04: "I'd
probably rather hide it on iOS, if it only works on Mac"): at 520 px wide
or less, or 500 px high or less, the branch icon is gone and the git facts
and repo lines take no tap (`pointer-events: none`; a repo's plus still
works, and a tap on a header's facts folds the card as the rest of the
header does). The roster runs on the Mac and cannot tell which device drew
it, so the window size is the only sign, and a Mac window that small
behaves the same. The right-click entry and `g` stay: Tern draws the menu
itself and a key carries no device, so a touch and hold there still opens
the block in the Mac's window. Outside a git repository (most plugin agents
run in `~/@dev/tern-plugins`, which is none) the window refuses before the
view moves, and the roster says `no git block: no git repository in …`
(0.79.0); another failure is an error toast. Radar reads its
git facts with `tools/layers.sh`, not the git block: the block's API runs
only in a desktop window half, one call per repo, and the host half reads
all the cards in one process.
