# omp versions, windows and errors

## omp versions and restart

An omp agent keeps the omp it started with,
so a long session falls behind each update. While any agent runs an older
omp than the newest installed, the fleet lane shows an older omp card with
the number of agents and the **Review restart** button (`r`), which review
every idle one. No agent card and no project card shows an omp version
pill or a restart button (user, 2026-11-10: the pill took too much of the
header; the fleet card manages restarts). A card's right-click menu reviews
the restart of that idle agent alone. The review
sheet lists the idle agents and their current and target omp versions. Cancel
starts selected. Escape or a click outside closes the sheet; Enter activates
the chosen button. Tab or the arrow keys select a button. The confirmation
keeps the listed identities: newly idle agents never join it. Before
restarting, the window checks the roster again and skips agents that are no
longer eligible. A failed refresh blocks confirmation. Each agent's omp
stops, and the same shell starts the newest omp with the same flags, resuming
the same session; the toast says how it went. Agents that work or wait for
input are left alone, so no turn or question is lost. The two palette
commands above do the same without the card. The newest omp is Tern's
managed omp (`omp/bin/omp` in Tern's configuration folder), else the first
`omp` in `~/.local/bin`, `~/.bun/bin`, `/opt/homebrew/bin`, `/usr/local/bin`
or `/usr/bin` (kv `omp_bin` overrides it). See [Limits](../reference/limits.md) for what a
restart does not keep.

## Parked agents

Omp agents of this machine in no tab, still running (⌃⇧↓
parks a pane; closing a tab or a session can also leave its agents so). They
show in the fleet lane with a dashed ring; `b` or the arrow at the end of the
row (**Bring back**) moves one into the current session as a new tab and
focuses it. `x` or the row's right-click menu (**Close the agent**) closes
one (with its undo time, 0.97.0), also one that bring back cannot reach.

## Agents Tern stops drawing

(0.35.0; user, 2026-11-04: "can you
differentiate between agents that stopped drawing (prob a tern bug or
upgrade flake) from user closed sessions?"): Tern can lose an omp's agent
block while omp runs on. Its pane then looks blank, and Tern still lists the
agent, but with no model (and no message while its session has no turn), so
before 0.35.0 Agent Radar left it out (the user's TOUCH, 2026-11-03). Now a
row with no command takes the program its agent pane runs, so an omp stays
in the list (another program Tern lists as an agent pane, such as `rumen
tui`, stays out), and an omp that Tern lists with no model while its pane
has no surface (`cx.session:surface` answers nil) for 30 s is `◌ not
drawn`: it is in the queue, whatever Tern says it does.
Its open card says why its pane looks blank and has **restart** (`r`) where
the reply field would be. The restart sheet names it (`Not drawn`, and `it
is working: its turn stops` for a working one), and the restart resumes its
session in its pane on the newest omp, also while it works or waits (the
older omp restart leaves those alone), so Tern draws it again. A session you
closed is never `Not drawn`: quitting omp leaves no agent in Tern's list
(its shell is back at its prompt and Tern names no session file), and
closing its pane, tab or session removes the pane. Dismissed (`d`), the card
goes to its state's lane, and its right-click menu keeps the restart.

## Agents in the background

(0.36.0; user, 2026-11-04: "I think I ought
to have background jobs available somehow, perhaps under the idle or fleet
columns (a subsection?)"): a Tern window that closes keeps its sessions, and
their programs run on until Tern's next launch, which opens the window
again as it was. No window call reaches them, so the host half looks for
them with `tern inspect --window <key>` every 30 s, and at once when a
window opens or closes. Their omp agents show in the fleet lane after the
parked and exited ones, under a head per closed window (`In the background`,
`window 2 is closed`), one row each: the lamp (Tern's spinner while it
works), title, how long an idle one has been quiet, then **Bring here** (the
arrow) and **close** (the x); its sheets name its project. A tap on the row
asks to bring it here too. They count in the fleet lane (its header, and
the lane toggle's hold on a narrow screen), and
`/` filters them (by title, project or folder) as it filters agents, but
they are not in the queue, the bar or the jump, and they have no open card
or keys.
**Bring here** closes its pane in the closed window (omp exits with it and
keeps its session file), then omp resumes that session in a new tab here,
in the session that holds most of its project's agents; a working agent's
turn stops, and its sheet says so. To keep an agent as it is, restart Tern
instead (or quit it and open it again): every closed window opens again
with its agents. **Close** ends it through its confirmation sheet. A closed
window's summary also leaves the other-window note at once.

## Several windows

(0.40.0; user, 2026-11-04: "its probably worth building
the feature and having a user toggle"): each Tern window has its own
sessions, and Agent Radar's window half in a window reads only that
window's agents, so a roster lists its own window's agents. The setting
*list the agents of every Tern window* (off by default; the last switch of
the settings sheet, shared by every window) changes that. With it on, each
window half stores its whole list in `tern.kv` (`roster_winlist_v2:<key>`,
on a change and on the heartbeat as the rosters' lists are), and each
roster's list is its home window's agents together with the fresh lists of
the other windows (a list older than 15 s is dropped, so a window whose half
stopped, or that closed, leaves the roster; a closed window's omps show in
the fleet lane's background part). The merge (`WModel.merge`) ranks the
queue again over all the agents (the same order as one window's: the cache
nearest its end first, then the earliest deadline, the reason, the longest
wait), counts the lanes again and orders the agents as one window's. An agent
of another window has a tag (`w2`, or `main`) after its title in its card, its
idle or fleet row and its line in the projects view; counts, search, the
projects view and the open card's whole message include it. The note for
another window goes while that window's agents are in the list.
**Acting on them:** a record in the roster's outbox names the agent's
window (`Action.window`); only that window handles it, with its own
calls, and stores its acks under `roster_ack_v2:<roster pane>:<window>`,
which the roster reads with the home window's. Reply, steer, answer, dismiss,
interrupt, close, restart and bring back work as for an own agent. A record
that its window has not answered after 15 s fails: a send says `not sent:
window 2 does not answer` (its text stays in the field), another action
says `not done: window 2 does not answer` in the dock. A jump to an agent of another window runs `tern focus <pane>
--window <key>`, which shows its tab in that window. Not merged: the places
(a place's session belongs to its window, so a new agent still starts in the
roster's own window), the status line (each window's own counts; the roster's tab
title counts all), the jump commands and hotkey (`next-attention` goes
through this window's queue), and the bar item (it follows the window with
the longest queue, as before).

## SketchyBar item and global hotkey

See
[The bar item and the hotkey](bar-and-hotkey.md). The export is
always on.

## Errors

If reading the agents fails, one error toast says
`Agent Radar refresh failed` with the cause under it, when the failure
starts. The retries every three seconds stay silent until a read works again, and a
later failure toasts again. Only one window toasts when several run it (a
claim in `tern.kv`, as for the sound). The roster shows nothing
about it (no banner, no status in the header) and keeps the last good lanes;
a list that stays stale for 30 s turns the roster's actions off, and a try
says `Not updating, try again later` in the notice.

## A stopped window half

Tern drops a plugin's window half whose load runs
past its 500 ms limit (a busy Mac), and loads it again only at the next
reload of the plugin. On 2026-11-02 that stopped Agent Radar's list for 2.5
minutes (10:22:10 to 10:24:44): every send said `not updating`, and the bar
and the toasts stopped. The roster now reloads Agent Radar after 150 s
without a fresh list or summary beat, with 10 s of continuous observation.
A sleep restarts that watch. A hook pause, including a load pause, holds
recovery until its published end plus 30 s. The toast says
`Agent Radar stopped updating` / `Reloading it`. Recovery permits three
attempts per stale spell, with 10-minute gaps (`revive_v1`, `Model.revive_next`).
