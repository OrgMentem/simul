# The projects view

**View 2, projects** (0.20.0; the user: "the cards should be projects, with a
line for each agent in that project, and a plus icon on top right of each
project card"). One card per project, no strip; on a wide
window the cards fill three columns, each card in the shortest one (0.21.0;
the user: rows of cards left holes under the short ones), 14 px apart. Each
header starts with the project's **mark**: its logo, a PNG whose path you
set on the project's page, else the first letter of its
name on a tile in the project's colour (user, 2026-11-01: "would be nice if
it showed the logo of each project", then the colour tile of two; the page
picks the colour, 0.76.0). The colour
is on that tile alone, never a dot (the user: "no dot colour - mixes semantics
with agent status"): a dot on the roster is always an agent's lamp. The
header sits on the plain band of a card header and shows the name, the
earliest cache deadline while it is warm (`cold in 4m`; once it has passed,
nothing, since cold is the normal state) and, at the top right, the
**sliders** icon (the project's page, below) and an icon-only **plus**. It
shows no older omp pill (user, 2026-11-10: the pill took too much room).
Use the restart review in the Mac dock, phone view switch's hold, or the
agent's menu. Under the header comes one line per agent: the lamp or spinner,
title, and why it needs you, its progress or how long it has been idle.
Parked agents keep their bring back icon. Exited agents leave the list;
their sessions remain in the card's history.
The cards have no count chips: each line says its state, and view 1's lane
headers keep the counts.
Pinned projects come first (0.76.0); then projects that have a
needs you agent, by their earliest deadline; then by agent count; ties by
name. An `Unknown project`
card holds agents without a directory and has no plus, no mark and no page.
The project is the name of the nearest folder at or above the agent's
directory that holds `.git`, else the directory's own name.

## The project's page

(0.76.0; user, 2026-11-09: "a new per project
config UI, not in settings", then "i want to avoid reconstructing omp's own
surfaces"). The sliders icon on a project card, or a tap on its tile or
name, replaces the view with that project's page; `esc` or the back arrow
returns, and the plus in its header starts an agent in the primary folder.
It holds only what omp cannot show, since omp shows its screens inside one
running session while Radar sees every project with no agent running:
- **checks**, each failing one with its fixes beside it (under it on the
  phone); the passing ones fold behind `show N passing`. A context file that
  exists but does not load (`CLAUDE.md does not load: .omp/AGENTS.md wins`:
  fix with agent, open); leftover worktrees of this repo, omp's task folders
  included (remove, after a second tap); a loaded context file over 4k
  tokens or 20% of the start (tighten with agent); a probe that failed. *Fix
  with agent* opens the new-agent form in the folder with a brief in its
  message; nothing is sent until you send it.
- **The start of a new agent**: the tokens omp puts in front of a new
  agent's first message, its share of the model's window, the parts (main
  prompt, skills, tools, context files, other: an estimate by characters,
  scaled to omp's own total), the five largest items and **What changed**
  since earlier probes (a context file that now loads or grew, a tool, an
  omp update). A probe runs `omp --mode rpc --no-session` with one
  `get_state` call in the folder (no model turn, about a second;
  `tools/probe.sh`) when the page opens and the last probe is a day old,
  and on **probe**. The host keeps 12 snapshots per folder
  (`probe_history_v1`) and publishes `probes_v1`.
- **In Radar**: pin to the top, the logo path (the settings sheet's old
  Logos page), the tile's colour.
- **folders**: the folders the project knows (its agents', its card's, its
  Tern sessions'), one spelling each (`/private/tmp` is `/tmp`); the
  **primary** one is where the plus on the card, the page's plus and `n`
  start omp, and `Make primary` picks another.
- **In omp**: `/extensions`, `/context`, `/model` and `/settings`, each
  opening omp's own screen in a new full-width tab in the primary folder
  (`cx.agents:start` with the command as its prompt: Tern sends it once omp's
  composer can, and omp runs it as if typed). The tab opens on the Mac; a
  tap on the iPhone opens it on the Mac too, as a jump does: the iPhone
  lists the new tab in its sidebar but stays on the roster (the user's iPhone,
  0.76.0), so a phone-sized window shows a note above the four buttons
  (0.76.1).
Two columns on a wide window (capped at 1360 px), one at 900 px or less.

A tap or click on a line grows it into that agent's full card **in place**,
inside the project card, and the view stays projects: the card of view 1 for
the agent's state (needs you: cache line, header, text box, context line,
quick replies, reply field, ✓; working: to-dos and tools, ×, stop in its
reply field; idle: message, quick replies, reply field, ×; parked and exited
as in the lanes).
The tapped card comes up under its project's header with the line before it
(the agent above, one tap away; the first line has the header alone, 0.47.2;
the user: "we need to show the prior agents header too, else the user cant
easily move up within a project"). A project card's header sticks to the
top of the view while the card scrolls under it, so the project's name stays
above its lines. A
tap on the open card's header closes it back to its line, as `esc` does; a
tap on its text, or a second tap on the same card within a moment, jumps to
the agent (a quick tap on another line opens that one). One card is open at a time
(`ui.open`); its top is scrolled to the top of the view. The agents view
shows a card opened in the projects view as the open card of its lane, and
the projects view shows none for a card the agents view opened.

## The plus

The project card's plus opens step 2 of the common new-agent
form, with that project selected. A transparent editor covers the plus, so
the tap opens the phone keyboard. Focus then moves to the shared form field
as the form hides the roster. `n` in projects opens the same
step for the cursor's project and focuses the form's message field.
No agent runs until you send the message. The form's send glyph breathes
while the request runs (no word); a failure keeps the project and message and shows why.
The project card has no separate input or pending-start line.

## Past sessions

(0.22.0; the user: "the last line of each card show the last
closed session (via omp session history?) and a button (same line) to open
older sessions"). Outside a search with closed results on, a card's last
line is the project's last closed session: the newest omp session of the
project's directory that no pane writes now, from the same folder omp's
own picker (`omp --resume`) lists.
It shows the history icon where a lamp would be, the session's title in the second text
colour, and how long ago the session was last written (`3h`). The title is
the one omp's picker shows: the session's title, else the first line of its
first message; a session with neither never had a turn and is left out. At
the end of the line, the **`N older ›`** button (0.53.0; the user: "B explorer
for older") opens the **session explorer** for the project: a sheet with
the ten newest past sessions the host lists (`LIMIT.past`), newest first,
each with its title, age and turn count. This explorer keeps its ten-session
limit even when find adds older matches to the card's history count.
The selected session's summary shows on the right: how long ago and
how long it ran (its first entry to its last message, idle time included),
its turns and model, what it was asked first, its last reply as Markdown
and the files its edit and write calls named. On a phone (520 px and
narrower) the sheet shows the list, and a tap shows the summary in its place
with a back control. `j`/`k` or `↑`/`↓` move, `⏎` or the **resume** button
resumes the selected session as a tap on a line does and closes the sheet,
`esc` closes it. A session whose file gives no first message and no reply
shows its title, age and `No summary`. A card whose directory has one past
session has no button; one with none has no last line, and the
`Unknown project` card never has one.

With a query and the **closed** chip on, find searches every indexed closed
omp session by title, folder and first prompt, in the areas in view.
Matches in the card's folder join its past lines, newest first. The card
shows the newest matching session and counts the others in **N older**;
the explorer still lists only the host's ten newest sessions. Matches from
folders with no card appear on **Other folders**, within their area's
group when grouping is on. A tap resumes a match in its own folder.
The agents view offers the same matches in **History N**.
See [Find closed sessions](agents-view.md#find-closed-sessions) for the
toggle's automatic and manual rules.

A tap on the last line, or ⏎ or **resume** in the explorer, **resumes** that session: Agent
Radar runs `omp --resume <file>` in a new tab of the session you are in, without
moving your focus, then moves into the project's session, as the plus's agent
does. At the same moment the session leaves the lines and the card gets a
line at the top with a spinner, its title and `resuming`, until Tern lists
the agent; then the agent has its own line, and its card opens in place
there, the active card (0.95.0; user, 2026-11-12: "resuming a session in
radar should make it the active card"; sandbox: a tap on radar-kit's last
line opened `Tidy the lane tabs` once the fixture listed it; a search filter
that hides the agent by then is cleared, as a hold row's agent clears it,
proven in the sandbox with the filter changed to `qqq` mid-resume), and the last
line shows the session before it. If omp cannot be opened, one error toast (`Agent Radar
could not resume a session`, with the cause) and the session is back on its
line; if no agent shows up within 30 s, the dock says `the session did not
resume` and the session is back too. When you close a resumed agent again,
its session is the last line again within a few seconds. `j` and `k` move
over the last lines as well (after each card's agents), `⏎` on one resumes
it, and `o` opens the session explorer of the cursor's card; with the
cursor on a past line the dock names the session and how long ago it was
written.

## Projects with no agent

(0.23.0; the user: "what about projects with no
active agents? perhaps derive from tern's own session list?"). Each named
Tern session gives its project a card, also while no agent runs there: the
header with the plus, then the last closed session and its older button; a
project with no past session is its header alone. These cards come after
the cards with agents, by name, and the projects count in the view tabs
counts them. A session's project comes from the directories of its shells
and agents (not its plugin blocks, the home folder or `/`): the project named
like the session, else the one most of its panes are in, at the directory
most of those panes are in. Agent Radar remembers each session's project, so
a session whose last pane closed keeps its card, also after a reload.
A new session id can recover a uniquely named session after a daemon restart.
The automatic name `Default` never matches an old session by name, so reused window numbers cannot inherit its project.
A session that never showed a pane in a project takes the folder named like it
beside a known project's folder, when that folder holds `.git` (a session
`orbit-maps-www` finds `~/@dev/orbit-maps-www` beside `~/@dev/orbit-maps`).
`Default` names no folder, so it has no card. The plus and a resume on such
a card open the agent in that Tern session.

## Folding

(0.26.0; the user: "I'd also like to collapse a project card by
tapping its header"). A tap or click on a card's header, anywhere but its
buttons, folds the card to its header; a second one unfolds it. A folded
header says what it hides after the name: how many agents (`3 agents`) and,
in the warning colour, how many of them need you (`1 needs you`); a card with
no agent says nothing more. The deadline, the pill and the plus stay. `j` and
`k` skip a folded card's lines: a cursor on one goes to the next line below
the card, and an agent's card open in it closes. The plus on a folded card
opens the common composer without unfolding the card. The roster remembers
the folded cards by project name, also after a reload.

## Layer chips

**git**, **rumen**, **forge** and **repos** follow the view tabs in projects
only (0.39.0; user, 2026-11-04: "maybe git in the header, rumen a line
under?"; forge 0.41.0). All start off; the block remembers which are on. A
chip whose source this machine lacks is not shown: rumen needs `rumen` on
the PATH; forge needs `gh`, a Forgejo token or rumen. On a narrow screen
they are rows of the one row's view switch hold (see [Phone](phone.md)).

- **git** puts facts after the project name in its header: the branch,
  only when it differs from the repo's default branch; `●N` changed files,
  including untracked files, only when N is above zero; and `↑N` commits
  to push, also only above zero. Changes take the warning colour when no
  agent works in the project, to mark work an agent left. The branch uses
  mono text and takes an ellipsis first when space runs short. A clean repo
  on its default branch shows nothing. The tooltip keeps the branch,
  changed files, commits to push and last commit age. There is no behind
  count: the reader never fetches, so that count would date from the last
  fetch. A tap on the facts opens the folder in Tern's git block; the free
  space after them still folds the card.
- **rumen** adds one line under the header: `P0 n`, then `P1 n` when
  nonzero, and `N open`. The P0 count also stays out when zero. Its
  tooltip adds the count opened this week.
- **forge** puts nonzero `N PRs` and `N issues` of the folder's `origin` on
  the same line, after the rumen counts, with its own icon (0.41.0; user,
  2026-11-04: users without rumen still use git). GitHub counts come from
  one `gh api graphql` call for all cards. Any other host is read as a
  Forgejo (or Gitea) API with the token in
  `$XDG_CONFIG_HOME/agent-radar/forgejo/<host>` (default
  `~/.config/agent-radar/forgejo/<host>`, one line); the token goes in a
  header file under a private temporary folder, never on a command line.
  A folder neither answers falls back to rumen's forge entities. On a
  narrow card the rumen counts are cut first; PRs and issues stay whole.
- The line shows only the chips that are on and only when something is
  open. Folding a card hides it but keeps its git facts.
- **repos** adds a card to the masonry for git repos with no project card,
  one level under every area’s projects folder (settings › Areas), else the old **New
  projects folder** setting, else each folder of `AGENT_RADAR_ROOTS`, else
  the home folder. Newest commit
  first, each line has the name, git facts, last commit age and a plus.
  Repos with a commit in the last 30 days show; `N more` reveals the rest,
  and `fewer` hides them again. A search filter hides the repos card.
  The plus opens step 2 of the common form, with that folder selected.
  Sending starts omp in that folder, and the repo becomes a project card.
  A tap anywhere else on a repo's line opens it in Tern's git block.
  This takes the place of raycast-tabmux's project launcher.
