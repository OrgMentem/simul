# Trying it without touching your Tern

Run `prototype/run` for a synthetic roster in one disposable sandbox. Press
Enter in its terminal to close it. `prototype/run sync` reloads edits, and
`prototype/run stop` closes the sandbox from another terminal.

Each sandbox's native window title is `simul/<name>`. The sandbox tool
installs a title-only plugin in that instance's config, with no visible UI.
It leaves the workspace name unchanged: renaming the workspace also changes
the header inside `shot` images. A frozen before/after capture with the
title-only formatter gives byte-identical PNGs (Tern 0.9.12, 2026-11-08).

The scripts use `~/@dev/tern-plugins/tools/tern-sandbox`. Its configuration,
daemon and plugin copy live under `/tmp/tern-sandbox/simul/`. The fixture
(`prototype/fixture.luau`) requires both `SIMUL_FIXTURE=1` and that
isolated configuration path. It supplies synthetic agents, past sessions
(titles and ages behind paths nothing opens) and Tern sessions (two of them
projects with no agent: orbit-maps with past sessions, kiln-tools without) to
the normal renderer and stubs every verb: a reply, interrupt, close, start,
resume or restart only changes the fixture, never a real agent. An agent that
waits on an omp `ask` dialog has a dock as omp 18.15 draws it, which the
window reads as it reads a real one, and a stubbed event answers it as omp
does (the baseline's SHIP: one question; busy6's: two questions, the second
multi-select; perf: one option over the limit). It never launches real omp,
never reads a session folder and never writes the export.

Layer chips use canned facts in the fixture. Set `SIMUL_LAYERS=real`
with `SIMUL_FIXTURE=1` to read the real repos instead.

The one folder a fixture run makes is a new project's or a temp agent's
(0.77.0): the form's root for a new project is
`/tmp/simul-fixture-projects` (`SIMUL_FIXTURE_NEW_ROOT` replaces
it) and the fixture refuses any folder whose real path (links followed) is outside it and `/tmp/omp-scratch`, so a typed
`~/…` path shows the refusal on the form and writes nothing to the home
folder. The folder, its `.git` and `/tmp/omp-scratch/<stamp>` are real; the
agent opened in it is a stub. Remove them after a run.

`prototype/run scenario NAME` switches the open sandbox to a scenario
(each is also the palette command `fixture-NAME`):

| Scenario | Shows |
| --- | --- |
| `baseline` | The default roster: needs-you and working cards, idle agents, two parked rows in their activity lane, and an exited spec that leaves the lanes for history. The loop pair PILOT and VAULT is among them. |
| `empty` | no agent at all |
| `calm` | agents, none needs you (all clear) |
| `busy3`, `busy6` | 3 and 6 agents that need you |
| `lean` | busy3's three that need you, one working agent and two idle ones, all on the newest omp, with nothing parked |
| `pair` | `lean` without the idle agents: only needs you and working show |
| `quiet` | the baseline's idle and parked agents: all clear, nothing working; the exited spec leaves the lanes |
| `stale` | hours later: every cache cold, a session omp resumed (its card shows the turn's text, not the notice), a turn you stopped (its card shows the current to-do), a question, and a turn of two replies (a rule check made omp go on: the open card shows the reply that offers, then `after a rule check` and the correction) |
| `undrawn` | two agents Tern no longer draws (no model, no surface): TOUCH works, SHIP has a finished turn; both are in the queue as `not drawn` and restart from their card; then busy3's agents |
| `background` | busy3's agents and three omps in closed window 2: PILOT works, LEDGER is idle and PAPYRUS needs you. `all_windows` or search puts them in their activity lanes. With the setting off, the note offers `window:2`. Mark as done moves PAPYRUS to idle; bring here or close removes a row. |
| `error` | every refresh fails: one error toast over the last good lanes |
| `noquestion` | the head's message cannot be read |
| `otherwindow` | a second window's summary and the bar follows that window; a third window with nothing that needs you has no line |
| `huge` | a final message over 64 KiB |
| `perf` | 20 agents at the field limits, with transcripts that grow |
| `actions` | one agent per quick action state (asks, offers, failed, stuck, a long reply that marks five requests, 78 % and 88 % context, working, a rhetorical question); with the classifier off, finished turns take the phrase rules' reason |
| `idle-compact` | omp's idle compaction ([guide](../guide/idle-compaction.md)): two needs-you cards over the 200K threshold, their lines dashed from omp's compaction point, one under it with none, and "Speed up the findings reads", compacted a minute before the scenario began, its full context cached for 5 more minutes |
| `idle-lapse` | `idle-compact`, with "Split the importer" playing its cache from 17 minutes left to cold in 45 seconds, through the compaction; run the command again to replay it |
| `tiers` | `baseline` with two warm idle agents ("Update the deps" and "Draft the release post"), so the idle lane has two tiers: warm, then cold, and its rail a gap before the first cold pip |

The palette commands `fixture-send-sent`, `fixture-send-not_delivered`,
`fixture-send-unconfirmed`, `fixture-send-changed` and
`fixture-send-unreadable` choose what the stubbed `ask` does, so each receipt
state can be seen; `changed` also refuses the new-agent message,
so the form's failure state can be seen.
`fixture-stall` makes the next poll run past the hook budget. `fixture-slow`
makes each of the fixture poll's two parts 25 ms slower, as in App Nap:
together they pass the 50 ms budget, each alone does not; run it again to end
it.

`prototype/run perf` starts the perf scenario. It copies the synthetic
transcripts of `prototype/transcripts/` to a folder under /tmp
(`SIMUL_FIXTURE_DIR`) and appends a to-do result or tool call to one of
them every 0.5 s, so the production transcript reader and progress extractor
run on a growing file. It removes the files when it ends.

Run `tools/shots.sh` to generate the screenshots below in one sandbox. It
captures 1728 × 1050 in dark and light, then dark at 1000 × 800, 760 × 900 and
390 × 844, switches scenarios, and opens the sheets. It stops the sandbox on
exit. Screenshot generation is a separate verification step; these files do not
appear until that script runs.

The images below predate 0.133.0 and can show former layouts and controls.
This change does not regenerate them.
The current layout has three lanes, with parked agents in their activity
lane, no separate care cards, and closed-window rows under `all_windows`
or search. The 2026-11-16 sandbox checks use baseline, background and focus
fixtures at 1280 × 860, 760 × 900, 402 × 874 and 874 × 402.
They cover the context mark, closed-window search, **Mark as done** and
the phone holds; they do not prove the physical iPhone or a real closed
window's turn ending.

| View | Screenshot |
| --- | --- |
| Agents, 1728 × 1050, dark | ![Agents, dark](../assets/screenshots/agents-wide-dark.png) |
| Agents, 1728 × 1050, light | ![Agents, light](../assets/screenshots/agents-wide-light.png) |
| Projects, 1728 × 1050, dark | ![Projects, dark](../assets/screenshots/projects-wide-dark.png) |
| Projects, 1728 × 1050, light | ![Projects, light](../assets/screenshots/projects-wide-light.png) |
| Projects, layer chips, wide dark | ![Projects, layer chips](../assets/screenshots/projects-layers.png) |
| Search, 1280 × 860, kept query and active icon | ![Kept search filter](../assets/screenshots/search-wide.png) |
| Phone, agents search | ![Phone search](../assets/screenshots/phone-search.png) |
| Phone, projects search | ![Phone projects search](../assets/screenshots/phone-projects-search.png) |
| Projects, a line opened in place | ![Projects, open](../assets/screenshots/projects-open.png) |
| Projects, plus opens what, 1280 × 860 | ![Projects, new agent](../assets/screenshots/projects-new-agent.png) |
| Projects, the older sessions of a card shown (its last line's `older` button) | ![Projects, older sessions](../assets/screenshots/projects-older.png) |
| Projects, a card folded to its header (a click on it) | ![Projects, a folded card](../assets/screenshots/projects-folded.png) |
| Projects, a past session being resumed | ![Projects, resuming](../assets/screenshots/projects-resuming.png) |
| Reply draft | ![Reply draft](../assets/screenshots/reply-draft.png) |
| An image pasted into the reply draft: its `@` mention and thumbnail | ![Reply image](../assets/screenshots/reply-image.png) |
| omp's guess in the reply field | ![omp's guess](../assets/screenshots/reply-guess.png) |
| A working agent's empty reply field: stop in the send's slot | ![Stop in the reply field](../assets/screenshots/reply-stop.png) |
| A working agent's send: how omp takes it | ![Delivery modes](../assets/screenshots/reply-modes.png) |
| A dialog's options in omp's drawer on its open card | ![Dialog](../assets/screenshots/dialog-card.png) |
| A dialog's second question, multi-select, with checks | ![Dialog checks](../assets/screenshots/dialog-checks.png) |
| A dialog's review before Submit | ![Dialog review](../assets/screenshots/dialog-review.png) |
| An answer of your own in the card's field (omp's own field is open) | ![Dialog, your own answer](../assets/screenshots/dialog-own.png) |
| A note added to an option (the dialog keys' `n`, then the card's field) | ![Dialog, a note](../assets/screenshots/dialog-note.png) |
| omp 18.22's HTML form in the drawer: context with bold, code and a numbered list, long options in full | ![Dialog, omp's drawer](../assets/screenshots/dialog-drawer.png) |
| Long question | ![Long question](../assets/screenshots/long-question.png) |
| Three need you | ![Three](../assets/screenshots/busy-3.png) |
| Six need you | ![Six](../assets/screenshots/busy-6.png) |
| Three lanes, nothing parked: three need you, one works, two idle (`lean`) | ![Lean](../assets/screenshots/agents-lean.png) |
| All clear | ![All clear](../assets/screenshots/all-clear.png) |
| All clear and nothing working: the all-clear panel, then idle (`quiet`) | ![Quiet](../assets/screenshots/quiet.png) |
| No agents | ![No agents](../assets/screenshots/empty.png) |
| Refresh failed (one toast, no banner) | ![Error](../assets/screenshots/error.png) |
| Question unavailable | ![No question](../assets/screenshots/no-question.png) |
| Another window | ![Other window](../assets/screenshots/other-window.png) |
| Several windows: the setting, off and on | ![Setting off](../assets/screenshots/settings-windows-off.png) ![Setting on](../assets/screenshots/settings-windows-on.png) |
| Several windows: window 2's agents tagged `w2` in the roster | ![Windows](../assets/screenshots/windows-wide-dark.png) |
| Several windows: the projects view | ![Windows, projects](../assets/screenshots/windows-projects.png) |
| An agent Tern no longer draws (`◌ not drawn`): its note and restart | ![Not drawn](../assets/screenshots/undrawn.png) |
| Its restart sheet (a working one: its turn stops) | ![Not drawn, restart](../assets/screenshots/undrawn-sheet.png) |
| Closed-window agents (historical image; current rows use their activity lanes) | ![Closed-window agents](../assets/screenshots/background.png) |
| Bring one here (a working one: its turn stops) | ![Background, bring](../assets/screenshots/background-sheet.png) |
| Keys sheet | ![Keys](../assets/screenshots/keys-sheet.png) |
| Settings sheet (native switches) | ![Settings](../assets/screenshots/settings-sheet.png) |
| Settings sheet, light | ![Settings, light](../assets/screenshots/settings-sheet-light.png) |
| General, native overlay | ![General](../assets/screenshots/settings-general-wide-dark.png) |
| Replies, native overlay | ![Replies](../assets/screenshots/settings-replies-wide-dark.png) |
| Active card: the ring, 1280×860 dark and light | ![Ring](../assets/screenshots/active-ring-wide-dark.png) ![Ring, light](../assets/screenshots/active-ring-wide-light.png) |
| Active card: the ring at 760×900, 390×844 and 874×402 | [Narrow](../assets/screenshots/active-ring-narrow-dark.png) · [Phone](../assets/screenshots/active-ring-phone-dark.png) · [Side](../assets/screenshots/active-ring-side-dark.png) |
| Active card: Spotlight, 1280×860 dark and light, 390×844 | ![Spotlight](../assets/screenshots/active-spot-wide-dark.png) ![Spotlight, light](../assets/screenshots/active-spot-wide-light.png) [Phone](../assets/screenshots/active-spot-phone-dark.png) |
| The Active card setting | ![Active card setting](../assets/screenshots/settings-active-card.png) |
| Hide Tern's top bar on the phone: the setting, and the roster at 390×844 without the bar (`tools/shots.sh bar`) | ![Hide Tern's top bar setting](../assets/screenshots/settings-bar-hide.png) [Phone](../assets/screenshots/bar-hidden-phone-dark.png) |
| Project page, 1280×860 | ![Project page](../assets/screenshots/page-wide-dark.png) |
| Project page, 390×844 | ![Project page, phone](../assets/screenshots/page-phone.png) |
| Project page, 390×844, in omp | ![Project page, phone, in omp](../assets/screenshots/page-phone-omp.png) |
| Settings, 1280×860 light | [General](../assets/screenshots/settings-general-wide-light.png) · [Replies](../assets/screenshots/settings-replies-wide-light.png) |
| Settings, 760×900 | [General](../assets/screenshots/settings-general-narrow.png) · [Replies](../assets/screenshots/settings-replies-narrow.png) |
| Settings, 390×844 | [General](../assets/screenshots/settings-general-phone.png) · [Replies](../assets/screenshots/settings-replies-phone.png) |
| Settings, 874×402 | [General](../assets/screenshots/settings-general-side.png) · [Replies](../assets/screenshots/settings-replies-side.png) |
| Settings, reduced height while editing | [Phone field](../assets/screenshots/settings-phone-keyboard.png) |
| Right-click menu on a needs-you card | ![Menu, card](../assets/screenshots/menu-card.png) |
| Right-click menu on an agent's line in the projects view | ![Menu, line](../assets/screenshots/menu-project-line.png) |
| Right-click menu on a project card | ![Menu, project](../assets/screenshots/menu-project-card.png) |
| Right-click menu on a past session's line | ![Menu, past session](../assets/screenshots/menu-past-line.png) |
| A quick action being edited | ![Quick action](../assets/screenshots/settings-quick.png) |
| Quick actions on an idle card that marks five requests, and on a working card | ![Quick actions](../assets/screenshots/quick-actions.png) |
| Restart review | ![Restart](../assets/screenshots/restart-sheet.png) |
| Close sheet | ![Close](../assets/screenshots/close-sheet.png) |
| Interrupt sheet | ![Interrupt](../assets/screenshots/interrupt-sheet.png) |
| New agent, projects three across with new project and temp above the search, 1280 × 860 | ![New agent, where](../assets/screenshots/new-agent-sheet.png) |
| New agent, a message typed into the search (no project matches), 1280 × 860 | ![New agent, carry-over](../assets/screenshots/new-agent-carry.png) |
| New agent, details and options, 1280 × 860 | ![New agent, what](../assets/screenshots/new-agent-message.png) |
| New agent, naming a new project, 1280 × 860 | ![New agent, name](../assets/screenshots/new-agent-name.png) |
| New agent, a new project's details with git init, 1280 × 860 | ![New agent, new project](../assets/screenshots/new-agent-project.png) |
| New agent, temp, no project, 1280 × 860 | ![New agent, temp](../assets/screenshots/new-agent-temp.png) |
| Agents, 1200 × 860 (current layout: three columns) | ![Agents, 1200](../assets/screenshots/agents-1200.png) |
| Agents, 1000 × 800 (two stacks) | ![Agents, 1000](../assets/screenshots/agents-1000.png) |
| Agents, 1000 × 800, only needs you and working (`pair`: a column each) | ![Pair, 1000](../assets/screenshots/pair-1000.png) |
| Agents, 1000 × 800, all clear and nothing working (the all-clear stack stays 220 px wide) | ![Quiet, 1000](../assets/screenshots/quiet-1000.png) |
| Projects, 1000 × 800 | ![Projects, 1000](../assets/screenshots/projects-1000.png) |
| Agents, 760 × 900 (two stacks) | ![Agents, 760](../assets/screenshots/agents-760.png) |
| Projects, 760 × 900 | ![Projects, 760](../assets/screenshots/projects-760.png) |
| Phone, needs you: the one row at the foot (view switch, find, ＋, lane toggle) | ![Phone, needs you](../assets/screenshots/phone-needs.png) |
| Phone, the lane toggle held: the agents you opened last, then the lanes no tap reaches, nearest the thumb (Tern 0.9.14 hold sheet) | ![Phone, lane toggle hold](../assets/screenshots/phone-hold-lanes.png) |
| Phone, the view switch held: settings and the other thumb | ![Phone, view switch hold](../assets/screenshots/phone-hold-views.png) |
| Phone, ＋ tapped: the projects, newest at the foot, over the one row's search, 390 × 844 | ![Phone, where](../assets/screenshots/phone-new-agent.png) |
| Phone, details and options, 390 × 844 | ![Phone, what](../assets/screenshots/phone-new-agent-message.png) |
| Phone with keyboard, options and composer, 390 × 464 | ![Phone keyboard, what](../assets/screenshots/phone-new-agent-keyboard.png) |
| Phone, naming a new project, 390 × 844 | ![Phone, name](../assets/screenshots/phone-new-agent-name.png) |
| Phone, a new project's details with git init, 390 × 844 | ![Phone, new project](../assets/screenshots/phone-new-agent-project.png) |
| Phone, temp, no project, 390 × 844 | ![Phone, temp](../assets/screenshots/phone-new-agent-temp.png) |
| Phone, a dialog card: the message it asked with, then omp's drawer, in one scroller | ![Phone, dialog](../assets/screenshots/phone-dialog.png) |
| Phone, the same dialog card scrolled to its options (the lane stays put) | ![Phone, dialog options](../assets/screenshots/phone-dialog-options.png) |
| Phone, omp 18.22's HTML form in the drawer | ![Phone, omp's drawer](../assets/screenshots/phone-dialog-drawer.png) |
| Phone, the last tab of a form whose last question has options: Hide, Cancel, Next, Note and Submit in one row (`tools/shots.sh dialog` fails when they wrap or overlap, or when Other…'s field reaches the row) | ![Phone, omp's five buttons](../assets/screenshots/phone-dialog-buttons.png) |
| Phone, a tapped card (the lane's first after the crew card, whose header shows alone above it); the cards run edge to edge and end at the rail | ![Phone, open card](../assets/screenshots/phone-open.png) |
| Phone, the carousel: the fourth card open between the third card's header and the fifth's | ![Phone, carousel](../assets/screenshots/phone-carousel.png) |
| Phone, an agent Tern no longer draws, open in the carousel | ![Phone, not drawn](../assets/screenshots/phone-undrawn.png) |
| Phone, closed-window agents (historical image; find them from the view switch's hold) | ![Phone, closed-window agents](../assets/screenshots/phone-background.png) |
| Phone, the next card open: the card before it shows its header alone above it | ![Phone, second card](../assets/screenshots/phone-second.png) |
| Phone, the reply field tapped: the card takes the lane but the next card's header, and the one row goes | ![Phone, reply](../assets/screenshots/phone-reply.png) |
| Phone, typing a reply with the keyboard up (390 × 464) | ![Phone, keyboard](../assets/screenshots/phone-keyboard.png) |
| Phone, working | ![Phone, working](../assets/screenshots/phone-working.png) |
| Phone, the left thumb: the row and the rail mirrored | ![Phone, left thumb](../assets/screenshots/phone-left-thumb.png) |
| Phone, projects | ![Phone, projects](../assets/screenshots/phone-projects.png) |
| Phone, projects, all four layers on (rows of the view switch's hold) | ![Phone, projects, layers](../assets/screenshots/phone-projects-layers.png) |
| Phone, projects, a card folded to its header (a tap on it) | ![Phone, projects, a folded card](../assets/screenshots/phone-projects-folded.png) |
| Phone, projects, a line opened in place | ![Phone, projects, open](../assets/screenshots/phone-projects-open.png) |
| Phone, project plus opens what, 390 × 844 | ![Phone, project new agent](../assets/screenshots/phone-projects-new.png) |
| Phone on its side, projects, a line opened in place | ![Phone on its side, projects](../assets/screenshots/phone-side-projects.png) |
| Phone, settings | ![Phone, settings](../assets/screenshots/phone-settings.png) |
| Phone on its side, settings | ![Phone on its side, settings](../assets/screenshots/phone-side-settings.png) |
| Phone, refresh failed (one toast) | ![Phone, error](../assets/screenshots/phone-error.png) |
| Phone on its side, needs you | ![Phone on its side, needs you](../assets/screenshots/phone-side-needs.png) |
| Phone on its side, an open card | ![Phone on its side, open card](../assets/screenshots/phone-side-open.png) |
| Phone on its side, the idle lane with a card open | ![Phone on its side, idle](../assets/screenshots/phone-side-idle.png) |
