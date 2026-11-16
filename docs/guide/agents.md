# omp versions, windows and errors

## omp versions and restart

An omp agent keeps the omp it started with, so a long session falls behind
each update. The Mac dock's **Restart review** (`r`) reviews older omp
agents. On the phone, the view switch's hold has **Restart older omp · N**
with the download icon. No agent card or project card shows an omp version
pill (user, 2026-11-10: the pill took too much of the header).
A card's right-click menu keeps **Review the restart** for that agent alone.
The review
sheet lists the idle agents and their current and target omp versions. Cancel
starts selected. Escape or a click outside closes the sheet; Enter activates
the chosen button. Tab or the arrow keys select a button. The confirmation
keeps the listed identities: newly idle agents never join it. Before
restarting, the window checks the roster again and skips agents that are no
longer eligible. A failed refresh blocks confirmation. Each agent's omp
stops, and the same shell starts the newest omp with the same flags, resuming
the same session; the toast says how it went. Agents that work or wait for
input are left alone, so no turn or question is lost. The two palette
commands do the same without the roster. The newest omp is Tern's managed
omp (`omp/bin/omp` in Tern's configuration folder), else the first
`omp` in `~/.local/bin`, `~/.bun/bin`, `/opt/homebrew/bin`, `/usr/local/bin`
or `/usr/bin` (kv `omp_bin` overrides it). See [Limits](../reference/limits.md) for what a
restart does not keep.

## Parked agents

Omp agents of this machine in no tab, still running (⌃⇧↓ parks a pane;
closing a tab or session can also leave its agents so). Each stays in its
activity lane as a row with the **Bring back** icon.
Radar uses Tern's state for a listed pane and the host's `tern inspect`
working flag for an unlisted pane. A parked agent that finishes a turn or
waits counts in needs you.

Open its row to see what it is, where it runs, **Bring back** and **Close**.
`b` or the arrow moves it into the current session as a new tab and focuses
it. `x` or **Close the agent** in its menu closes it, with the undo time.
This also closes one that bring back cannot reach.

## Exited agents

An exited agent leaves the lanes when Tern closes its pane.
Its session remains as history: the project card's last line and the
session explorer let you resume it.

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

## Agents in closed windows

A closed Tern window keeps its sessions and their programs until Tern's
next launch, which opens the window again as it was.
The host checks these panes with `tern inspect --window <key>` every five
minutes and when a window opens or closes.

**List the agents of every Tern window** (`all_windows`, off by default)
now includes these agents. With it on, they show as rows in their activity
lane with the window tag (`w2`). They count in the lane headers, roster tab
title and Agents tab. With it off, they stay out of the lanes and counts.
The Mac note or the phone view switch's hold names a closed window whose
agents need you: `Window 2 is closed: 1 needs you · find its agents`.
A tap searches for `window:2`. Use `window:first` for the first window.
A search shows matching closed-window agents in their lanes with either
setting; title, project and folder still match too.

`tern inspect` gives only the working flag and quiet time for these panes
(probed 2026-11-16). Radar marks an agent needs you when it goes quiet after
Radar first sees it, or after you mark it done. This detects a turn ending,
not what the agent asks. The next five-minute check can delay the mark.
The row then has the warning lamp and ✓ **Mark as done (until its next turn)**.
The check moves it to idle until another turn ends.

Each row has **Bring here** and **Close**; a tap on the row offers
**Bring here** too. It has no open card, cursor or keys, and stays out of
the jump queue, hotkey and bar. The sheets name its project and window.
**Bring here** closes its pane there, then resumes the same omp session in
a new tab here, in the session with most of its project's agents.
A working agent's turn stops; its sheet says so.
Restart Tern instead to keep the agent as it is: its closed windows open
again with their agents. **Close** ends it through its confirmation sheet.

## Several windows

(0.40.0; user, 2026-11-04: "its probably worth building
the feature and having a user toggle"): each Tern window has its own
sessions, and Agent Radar's window half in a window reads only that
window's agents, so a roster lists its own window's agents. The setting
*List the agents of every Tern window* (off by default in
the settings sheet, shared by every window) changes that. With it on, each
window half stores its whole list in `tern.kv` (`roster_winlist_v2:<key>`,
on a change and on the heartbeat as the rosters' lists are), and each
roster's list is its home window's agents together with the fresh lists of
the other open windows (a list older than 15 s drops out).
Closed windows use the host's records, as described above.
The merge (`WModel.merge`) ranks the queue again over the open windows'
agents: cache nearest its end first, then earliest deadline, reason and
longest wait. It counts the lanes again and orders the agents as one
window's. An agent of another window has a tag (`w2`, or `main`) after its
title in its card, row and projects-view line.
Counts, search, the projects view and the open card's whole message include
agents from other open windows. Closed-window agents have only their rows
in the agents view. The note goes while that window's agents are in the list.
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
