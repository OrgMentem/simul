# Agent Radar

A Tern plugin that watches every agent in Tern (omp, Claude Code, Codex,
Copilot and any agent Tern chats with, and shells where `omp` was typed at the
prompt) in every session, and tells you which one needs you, and how much
waiting costs. A pane that only reports progress is not an agent (see
[The poll](#how-it-works)).

Waiting costs something because of the agent's prompt cache. While it is warm,
going back to an agent is cheap. Once it is cold, the next turn pays for the
whole conversation again. So Agent Radar reads each agent's cache state, puts
the agents that need you in one queue, and shows the head of that queue where you
can always see it: in the roster, with a hotkey that works from any app, and in
one SketchyBar item.

Both answers (which agent needs you, and what waiting costs) serve one purpose:
to spend your attention well while many agents work for you. You are the human
on the loop: the agents work alone until one needs something that only you can
give (user, 2026-11-08: "the human on the loop part of agent-human
collaboration"). [What it is for](#what-it-is-for) explains the purpose and
what the study measured.

Version 0.56 adds **Return key** to settings: **Auto**, **Send**, or **New line**.
Auto sends on Return in a Mac-sized pane and inserts a line on the phone.
Shift-Return always inserts a line; Command-Return always sends.
This applies to replies, dialog answers and notes, and the new-agent message.
Search and settings fields keep their existing keys.

Version 0.55 uses Tern's native empty states and first-load skeleton.
Empty lanes distinguish filtered results from the needs-you lane's all-clear state.
Session summary file chips open a native glimpse through the host-to-window route.
Relative file paths use the project's directory; absolute paths stay unchanged.
These controls add no keyboard bindings.
The Mac sandbox checks mouse and simulated-touch file opening and outside-click dismissal.
They do not prove glimpse routing or appearance on a physical iPhone.
Run `bash tools/shots.sh native` for the five-size state matrix in `docs/native-*.png`.
The loading fixture holds the first read; it does not measure real startup time.
The glimpse uses Tern's own chrome, including its translucent background.

- **Status line:** `2 needs you · 1 working`, as two segments (no idle count
  since 0.125.0). The
  needs you count turns amber while any agent needs you; a click on it jumps to
  the agent that needs you most, a click on the working count opens the roster.
  The segments hide when no agent is open.
  Since Tern 0.9.17 they show in the widget bar's **Plugin segments** widget;
  the queue widget (see [The widget](#the-widget)) is a separate choice.
  The counts come from each agent's state alone, so every kind of agent
  counts, not only omp.
- **No toast for a wait or a finished turn** (0.124.0): Tern already announces
  an agent you are not looking at (its banner with the question or "Finished
  its turn", a mark on the tab and an entry in its Needs-you bell), and the
  roster's arrival banner shows each card that comes into the needs-you lane
  (see [Changes in 0.99.0](#changes-in-0990)). Agent Radar shows no other
  notice: there is no reminder toast, and nothing in the macOS menu bar.
- **Ages:** they follow Tern 0.9.14's own format (`now`, `3m`, `2h`, `3d`,
  `2w`, `5mo`, `1y`), with `3m ago` where a line says how long ago.
- **Names:** an agent is called by its pane title (for omp, its session title).
  Without a title it is called by the program in its command (`claude`,
  `codex`), and without a command by its project. A title that only repeats the
  program's path, which Tern shows until the program sets a title, does not
  count.
- **Finished turns:** Agent Radar reads Tern's `agent_finished` event (result
  `done` or `failed`) at once for the queue, the **finished** badge and the
  sound. A turn that ends out of sight gets Tern's own alert (the "Finished
  its turn" banner, a check on the tab and a ring round the pane).
- **Sound:** optional. With **Sound when an agent needs you** on, Agent Radar
  plays a system sound when an agent starts waiting or ends a turn, but not
  for the pane you have focused nor for a pane Tern has alerted: Glass on
  macOS; on Linux the freedesktop `message` sound through the first of
  `pw-play` and `paplay` that exists. Other systems stay silent. It is off by
  default. With several Tern windows open, one window plays it: the one that
  claims the wait or the finished turn first (see [How it works](#how-it-works)).
- **The queue:** the agents that need you are those that wait for input, plus
  those that finished a turn and were not prompted again, plus those Tern no
  longer draws (see **Agents Tern stops drawing**). A finished agent
  stays in the queue while you look at it and after, and through a restart on
  a newer omp; it leaves when it works again, exits or its pane closes. A
  failed command is not one of them. On the bar, the marker of an agent you
  have seen is dimmed. The queue is ordered by what waiting costs you now, and
  the first agent is its head:

  | Order | Agent | Colour |
  | --- | --- | --- |
  | 1 | Cache in the **last quarter** of its lifetime, earliest deadline first | red, with the minutes left |
  | 2 | Cache warm, earliest deadline first | amber |
  | 3 | Lifetime unknown, by importance | amber |
  | 4 | Cache already **cold**, by importance | grey |

  Where the cache does not decide (3 and 4), the reason on the card does, most
  important first: `Not drawn`, a dialog or another wait for input, then
  `asks`, `offers`, `blocked` or `failed`, an unanswered handoff or `unsure`, then
  `done` or a plain finished turn. A classified `asks` (0.71.0) weighs as `asks`
  when its main request is to decide, to tell or to sign in, and as `offers`
  when it is to do something or to wait (see **Why an agent needs you**).
  Within one of these the longest wait comes first.

  An unknown lifetime is never red: Agent Radar does not warn about a clock it
  cannot read. Grey means there is nothing to hurry for any more. The roster's
  needs you
  lane follows the queue order; working, idle and fleet have their own order
  (fleet: parked and exited). The hotkey, the jump and the bar follow the queue.
- **Cache state:** see [The prompt cache](#the-prompt-cache).
- **Keyboard flow:**

  | Keys (macOS) | Palette command | Action id | Does |
  | --- | --- | --- | --- |
  | ⌥⌘j | Jump to next agent that needs you | `next-attention` | Goes to the next agent in the queue after the pane you are on, and cycles. When nothing needs you it toasts "All agents clear". |
  | ⌃⌥⌘j | Jump to the agent that needs you most | `attention-head` | Goes to the head of the queue. The Hammerspoon hotkey sends this chord. |
  | ⌥⌘J | Jump back to where the last agent jump started | `back` | Returns to the pane you were on; press again to go forward |
  | none | Jump to next agent waiting for input | `next-waiting` | Cycles through waiting agents only, longest waiting first |
  | none | Jump to next idle agent | `next-idle` | Cycles through idle agents, most recently idle first |
  | ⌃⌥⌘k | Jump to previous agent that needs you | `prev-attention` | One place back in the queue, and cycles; from a pane outside the queue, its last agent |
  | ⌃⌥⌘h | Jump to the agent you were on before | `previous-agent` | The agent focused before this one, however you got to it; press again to go back, like ⌘tab |
  | ⌃⌥⌘n | Dismiss this agent until it changes | `dismiss` | Takes the agent you are on out of the queue until its state changes (a new prompt, a new wait), then jumps to the next |
  | ⌃⌥⌘1 to ⌃⌥⌘5 | Jump to the agent at bar marker N | `marker-1` … `marker-5` | Marker 1 is the head, against the notch |
  | ⌃⌥⌘m | Show Agent Radar | `open` | The roster |
  | none | Agent Radar settings | `settings` | Opens the roster on its settings |
  | none | Restart idle agents that run an older omp | `restart-outdated` | Restarts every idle omp agent that runs an older omp than the newest installed (see **omp versions**) |
  | none | Restart this omp agent on the newest omp | `restart-agent` | Restarts the omp agent you are on, older or not: a restart also reads its configuration and extensions again |

  Off macOS the keys use Ctrl for ⌘, and `attention-head` has no key. Every jump
  switches session when needed, and a row click or opening the roster also counts
  as a jump for ⌥⌘J. An uppercase letter means Shift plus that letter; it has no separate ⇧ cap.

  **Changed in 0.5.0:** the order of ⌥⌘j is now the queue above (it was: waiting
  agents, longest wait first, then finished ones, newest first). **The reminder
  toast and its setting are gone.** If your `settings.json` binds a key to
  `plugin.agent-radar.next-waiting`, it still does what it did.
- **Roster:** one tab with two views. Press `1` or `2`, or click the two tabs
  at the top, to switch; the tabs show the agent count and the project count.
  The header is the one row (0.93.0), the same nodes as the phone's foot row:
  on a wide window it sits on top and holds the view tabs (a segmented
  control with their keys and counts), the find field (`/`), the project
  layers in the projects view, **＋ new agent** (`n`) and the settings icon
  (`,`) at the far right. There is no start-an-agent bar at the foot any
  more (user, 2026-11-12: "a waste of space"; design B of the header
  prototype). It has no
  plugin icon or name (Tern's tab title names the plugin), no count chips (each
  lane header shows its count), no sync status and no keys icon. Under it
  comes a note for each other Tern window that has an agent that needs you
  (`window 2: 1 needs you · open the roster there`, and `the bar follows window
  2` when that window holds the export); a window with nothing that needs you
  has no line. The dock at the bottom shows only the keys that work right
  now, `? keys` always among them, and a notice while one lasts; it does not
  name the selected agent (its card does). Every chip does what its key does.
  A touch screen has no dock (see
  [Phone](#phone)).
  On a screen 640 px wide or less, or 500 px high or less (the phone), the
  note goes and the row moves to the roster's foot with the phone's set of
  controls, in one thumb's reach (0.84.0; see [Phone](#phone)).

  **Search:** click the find field (on a narrow screen, the one row's find
  pill) or press `/` in either view. Each typed key
  filters the roster. Search ignores case and splits the query into words;
  every word must occur in the card title, project name or folder. Message
  text does not match. The lane counts show matches; the agents tab keeps the
  total. A lane without matches says the filter hides its cards.
  `⏎` leaves the field, keeps the filter and opens the first match (on the
  Mac too since 0.93.0: the search has one field at every size).
  Opening an agent or another tool leaves the field and keeps the filter.
  Lane headers, view tabs, project layer chips and project folds keep the search
  field active. Scrolling the results, including empty lanes, keeps the phone
  keyboard up.
  `esc` or × clears the query and closes the field. The icon closes an open
  empty field; otherwise it opens or keeps the field. Backspace never closes
  it. An active icon marks a query even when its field is closed.
  Projects whose name or folder matches stay whole. Otherwise their matching
  agent and past-session lines stay, with the project's plus.
  A project with no match disappears. Both views share the query.

  **View 1, agents.** Four lanes. Every agent is in exactly one lane.
  Without a search filter, the lane counts add up to the number of agents. Each lane header shows the count
  and the name as text that lines up with the cards (no band). A lane with two
  or more facts shows them at the right end of the row; one fact alone shows
  nothing (user, 2026-11-01: "only show those facts when there are multiple
  facts in a column"). Only the fleet lane can have two. The cursor lane's
  name is in the accent colour, and a click moves the cursor to the lane.
  The active card (the cursor card of that lane) has a 2 px accent ring on
  all four sides over its own fill; every other open card has a neutral
  edge, and a project line with the cursor has the same ring inside it. The
  **Active card** setting's Spotlight instead fades every other card (0.86.0).
  A click (or a
  tap) on a card opens it and scrolls its top to the top of its lane (on the
  phone, into the middle of the lane, between the header of the card before
  it and the header of the card after it; see [Phone](#phone)). A click
  on the open card's header closes it again, as `esc` does (user, 2026-11-02:
  "make tapping an agent card header collapse the card"); a click on its text
  jumps to the agent, and so do `⏎` and a double click on a card (an open
  card stays open; a quick second tap that lands on another card opens that
  card instead, so quick taps step through the cards). A parked or exited
  agent's row has nothing to close, so a
  click on the open one jumps. The ✓ at the top right of a needs you card dismisses
  it (as `d` does): the agent leaves the queue until its state changes, and its
  pane stays open. It moves to idle (fleet when it is parked), where a check
  before its age marks it, and the dock (the bar on a phone) says
  `moved to idle until it changes`. The × at the top right of an open card, or
  at the end of an exited agent's row, closes the agent (as `x` does). A
  working agent's close goes through the close sheet (its turn stops with
  it). Any other card folds at once to one line where it was, its title and
  **Undo** over a line that drains for 6 s, and the next card in that lane
  opens (the one above when it was the last); the close goes when the 6 s
  end. Undo (the button, `u`, or ⌘Z) sends nothing and opens the card again.
  Closes in a row share one clock, which each close and undo start again, so
  you can close five and take back five, newest first (0.97.0). The branch icon first in an open card's top right corner
  (as `g` does, also on a selected card that is not open; 0.43.0) shows the
  agent's folder in Tern's git block, to review what it changed: see
  [The git block](#the-git-block). The arrow at the end of a parked agent's row brings it back
  (as `b` does).

  | Lane | Holds | Header facts |
  | --- | --- | --- |
  | needs you | The queue, in queue order: agents that wait for input and finished turns not yet answered or dismissed. The head is selected and open when the view opens. | none: each card has its cache line |
  | working | Working agents, with the current step and progress. A crew member is drawn in its crew card, in whichever lane the crew is. | none |
  | idle | Idle agents in two tiers with no caption rows (0.82.0): **warm** (snoozed cards, as their full needs-you cards, and idle cards whose prompt cache is warm, which get the cache line; the soonest to go cold first), then **cold** (one-line rows: mark and title, newest first; a check marks an agent you dismissed). No card carries a tier tag (0.106.0): the cache line marks a warm card. `j`/`k` and a tap above or below the open card step through every card as in the other lanes; `J`/`K` jump between the tiers. Its rail always shows, with a gap between the tiers: a warm card's pip is orange, past its wake time red, and the lane's count turns red. The Mac header says the open card's tier: `2 of 6 · idle`. | none |
  | fleet | The care cards that do not count (older omp, with its restart review; context at 85% or more), then parked agents and exited ones, newest first, then the agents in the background (the sessions of closed windows, see **Agents in the background**). A parked or exited agent opens as a card with bring back and close. On the Mac it sits under idle, as tall as its content, at most half the column. | its parked, exited and background counts, when it has two or more of them |

  The fleet is a lane again in 0.84.0 (user, 2026-11-10: "it was only ever
  meant to be visually belong that lane on mac, not a subset of it"); from
  0.79.0 to 0.83 its agents were the idle lane's last tiers.

  With nothing in needs you, the lane shrinks to a small `All clear` panel,
  with `Nothing waits on you` below it, and the other lanes take its width. A working, idle or
  fleet lane with nothing in it (no card, care card or background row) takes
  no column, so the lanes that hold something share its width (0.38.0; user,
  2026-11-04: "an agent radar column should probably hidden if it's empty,
  especially fleet, to allow the others to expand"); with a search filter
  each empty lane says the filter hides its cards. If the search hides every
  agent, the view says `No matching agents` and explains how to change the
  search. With no agent at all it says `No agents running`, with a separate
  explanation pointing to the start-an-agent control.

  **What a card shows.** Its colours come from Tern's theme, in light and dark:
  the theme's warning colour means needs you, and only that; its accent marks
  working and the selected card.
  - *The header* (0.53.0; user, 2026-11-05, after the radar-trio prototype:
    "A - mark. but no "working" pill - that's already expressed by the
    column"): the project's mark (its logo or letter tile, as on the projects
    view; the project's name in its tooltip) leads the title, after a working
    card's spinner. Before the corner icons a needs you card shows its reason
    as a pill, an icon and a label in the reason's tone, set by the first
    signal that applies (see [Why an agent needs you](#why-an-agent-needs-you)),
    with open to-dos as `4/6` (asks · 4/6); the whole label, the age and
    `By rules` are in its tooltip. Then the age as small text (`3m`). A
    working card has no pill (its lane says working): mark, title and age.
    The title takes at most two lines (the open card wraps in full).
    The meta line under the title
    (`asks · ledger-app · 3m`) is gone from the agents view; the card the
    projects view opens in place keeps it.
  - *The need sentence:* the quote the classifier copied from the agent's text
    (for example `asks: Which layout: C or A?`), without its Markdown
    marks, never written by the model, under the semibold session title. It
    is in italics behind a rule in the needs colour (0.34.0; the user: "the text
    selected by jev that shows under the session title needs to be styled
    differently from the actual response"), so on the open card it reads
    apart from the message under it. Open to-dos show next to a finished
    label (`asks · 4 of 6 to-dos open`). Without a sentence the card shows
    the start of the last message, and a turn that ended with no text (one
    you stopped) shows its current to-do (`to-do: Open the bank site`). For a
    dialog it shows the question and its options, which answer it (see
    **Answering a dialog**).
  - *The last message* is the turn's text from the transcript; Tern's own last
    message stands in until the host half has read the turn. omp's resume
    notice (`Previous OMP process exited before completing the turn.`) never
    stands in for the agent's text: not on the card, and not as the open
    card's whole message (before 0.18.2 an open card switched between the
    answer and the notice each time Tern reloaded the plugin).
  - *The cache line* is the top edge of a needs you card, a crew card and a
    warm idle card (user, 2026-11-01: "make the cache ttl indicator the top
    border of the card", then "make the cache ttl line thick"): a 4px rail in
    place of the card's top border, its ends rounded by the card's corners,
    that fills to the share of the cache's lifetime left, with no time. It
    turns red in the last quarter of the lifetime and dims once you have seen
    the agent. An unknown or a
    cold cache has no line, and the card keeps its top border: there is no
    clock to read, or nothing is left to save. It follows the same rule as
    the bar markers (see [The prompt cache](#the-prompt-cache)). Since
    0.124.0 this is its only place: the **Cache line** setting (under the
    title with the time, or the top edge) is gone.
  - *Progress* on a working card: the phase (`phase 2 of 2 · build`), the
    to-do count (`6/9`) with a bar, and the current step: the in-progress
    task, else a recent thought heading or short message, else the last
    tool call in plain words (0.87.0). `Progress unavailable` when a cap
    stopped the reader. With every to-do closed while the turn goes on, the
    bar goes and the line says what is done (`all 7 to-dos done · 2 files
    changed · tests pass`), else `all 18 to-dos done · wrapping up`
    (0.48.0). A list the agent closed in an earlier turn is not this turn's
    progress: your next prompt drops it, so the card does not open on
    `wrapping up`; an open list carries over (0.87.2). A stuck step (3 failed
    runs) or one running for 5 minutes adds a line under the step (0.87.0).
  - *An open working card's body* (0.62.0) shows the current turn as one
    stream, in Tern's transcript shape. Messages show in full within the
    reader's limits. A quiet line folds each stretch of work between
    messages: `worked 42s · read ×2 · bash · 1 thought · 1 failed ›`.
    A tap opens its calls and thoughts in order, and an open fold stays
    open while the turn goes on. A call shows its icon and short summary; a
    second tap opens its input and output. A thought is one italic line,
    cut with an ellipsis before its chevron; a tap opens its whole text in
    the same place. A thought-only stretch needs no fold; a thought opened
    there stays open in the fold that a later call makes. The running call
    comes last, with a spinner only while the agent works and the feed
    reports a start without an end.

    The body follows the turn: it scrolls in Tern's own scroller
    (`stick = "end"`), which keeps to the newest item as items arrive or
    grow. A scroll up lets go, so new activity no longer moves what you
    read; a round `↓` button at the foot of the text goes back to the end
    and follows again, as does a scroll back down (0.73.7).
    A bounded stream says `earlier: N items` before its retained items. No stream yet keeps the
    existing muted fill.

    *Your prompt above the response* (0.66.0; two shapes since 0.104.0):
    every open card with a text scroller (the working stream, a finished
    card's message, a dialog's message, question and options) starts that
    text with the turn's prompt, as a chat bubble on the right with
    `you · 7m ago` under it. A response of about one text box or less (16
    lines at the phone's width) opens at the end of its text box: the whole
    response shows, the bubble's foot peeks in at the top edge, and a scroll
    up shows the whole prompt. A longer response opens at its top with the
    prompt cut to three lines and a chevron after its time; a tap on the
    bubble opens it whole, another cuts it again, as a thought opens. The
    working stream holds its newest item. No prompt known, no bubble. Once
    you answered one of the agent's `ask` forms in the turn, the bubble
    shows your newest answers instead, laid out as omp's own result: each
    question over its answer with a check (a multi-select's picks joined
    with `, `, typed text as `Other: …`, a notes field's lines as written, a
    password masked), `(No answer)` for a field left empty, and
    `you answered · 1m ago` under it; when omp's timeout submitted the
    form, its note and `timed out · 1m ago` (0.81.0).

    A crew card's picked member gets the same (0.100.5): its handoff — the
    prompt another agent sent — shows as the bubble above the member's
    response.

    A pill at the bottom right opens a hovercard above it:
    - **plan N/M** appears only while a to-do remains open. Counts come from
      the agent's progress. The panel groups to-dos by phase. While the
      stream shows, the header has no step, bar or phase line (0.64.4): the
      stream ends with the call it runs.
    - **Agents & jobs** appears only while a subagent or an omp background
      job runs. Running rows come first, then recent finished rows. Each
      row shows time, state, name and work. Running times tick; finished
      times show duration; unknown times stay blank. A job opens to its
      command and caption. omp also lists an async subagent as a `task` job
      named after it; that job is left out (and not counted), because the
      agent's own row shows it (0.65.2).

    One hovercard opens per card. Its × or selected segment closes it.
    No segments means no pill. The context line stays under the body.
    Needs-you and idle cards keep their message; they list no subagents
    (0.70.1).
    The former layout setting and bracket keys no longer exist.

    Screenshots: [wide dark](docs/stream-wide-dark.png),
    [wide light](docs/stream-wide-light.png), [phone](docs/stream-phone.png).
    Regenerate them with `bash tools/shots.sh stream`.
  - *Quick actions* (0.91.0; user, after the quick prototype: "card a,
    settings p"): one list of actions in the settings, each with a button
    text, what it sends, and the states it shows in. A card shows the actions
    whose states hold now, in list order, in one row that scrolls sideways
    (wheel, trackpad or finger), so their number has no limit. `⌃1`–`⌃4`
    send the first four buttons of a card that is not working.

    | State | Holds when |
    | --- | --- |
    | asks | idle, and the classifier found a request it needs (or was unsure) |
    | choice | idle, and the classifier found one request: to pick one of the options the agent names |
    | offers | idle, and every request is optional, or the phrase rules say it offers |
    | failed | idle, and the turn failed |
    | stuck | idle, and a to-do is blocked |
    | long reply | idle, and the final message has 560 or more characters (the feed's whole length, else the card's message) |
    | context 60%+ | idle or working, at 60 % context or more |
    | working | the agent works |
    | any turn | the agent is idle |

    The defaults are **yes** (`yes`), **no**, **You decide** and
    **Advise me** (choice), **Keep going**
    (offers), **continue** (`.`, any turn), **retry** (`/retry`), **work
    through it** (stuck, failed), **simplify** (a `/btw` for a low-context
    reader; long reply, asks), **recap** (any turn, working), **hand off**
    (`/handoff`, context 60%+), **status**, **Wrap up** and **Then test**
    (working). Several prompts follow Anthropic's "Prompting Claude Fable 5.2".
    An action sends its text as written, so **yes** sends `yes` (0.91.1;
    the user: "have yes quick reply always just be \"yes\"").
    A chip on a button's corner says what is special about the send: `btw`
    (omp answers it beside the turn), another command's name unless the
    label names it, `steer` (text to a working agent), or a clock (it waits
    for the turn's end: a command omp refuses while it works, such as
    `/handoff`, or text set to go **After its turn**, which goes to omp's
    follow-up queue). When the classifier finds two or more requests in the
    turn, the actions that show only when it asks (**yes**, **no**) leave the
    row, so a plain `yes` never answers an unnamed request: the marks
    (**Mark what a reply asks**), or your own words, answer each one.
    0.90.0's four quick replies and three steer chips migrate once: a user
    who left them at their defaults gets the defaults above; a changed slot
    is kept after them (a quick reply on any turn, a steer chip while it works).
  - *The bottom of an open card* holds the context line, the chips and the
    reply field: a card taller than what it holds (the phone's carousel card)
    leaves the room above them (the user: "the compose and quick buttons should
    always be at the bottom of the card").
  - *The context line* is the open card's alone (user, 2026-11-01: "the ctx
    window indicator between the content and response buttons of the active
    card only"): the agent's context meter, drawn the way omp draws the line
    along its composer, between the card's text and its quick replies (on a
    working card, which has none, it ends the card). It fills to the share of
    the context window in use, with the percent above the end of the fill and
    the window at the right (`41%`, `1M`), and turns red from 85 % (omp
    compacts on its own there). It exists for omp only; any other agent's
    open card has a plain rule there.
  - *The header band:* the card has the fill of an omp agent block (Tern's
    pane background), a step below its lane, and its title row (with the
    cache line above it) sits on a slightly lighter band, so the header reads
    apart from what follows.
  - *The title* is the omp session title as omp names it, icon and tag
    included (`LEDGER: Review inbox`). Ages show minutes, hours or days, never
    seconds.

  Only the open card shows the whole message, as Markdown, under its header
  (up to 64 KiB, then `The rest is in the pane`); the quick replies and the
  reply field follow along the bottom. The open card's text
  box (the message, or a working card's to-do list and tool calls) has a
  clamped height and scrolls on its own, so the quick replies and the reply
  field stay in reach and a long report never pushes the other cards away:
  260 px on the Mac. On the phone the open card itself is capped: it ends
  where the next card's title still shows above the lane's fade, whatever it
  holds, and the text box takes the room that is left. Text that goes on
  below fades out at the box's bottom rule. The reply field is one line high
  and grows as you type, up to four lines; past that it scrolls inside
  itself with the caret in view (0.66.1). Other needs you cards show three
  lines. A
  message that cannot be read shows `question
  unavailable · open the pane`. Code blocks in agent text have no **Run**
  button: agent text must not run commands with one click.

  With the card active and no text field focused, `⌥↑` / `⌥↓` scroll one
  page inside it. `⌃y` / `⌃e` scroll one line, `⌃u` / `⌃d` scroll six
  lines, and `⌃b` / `⌃f` scroll one page. The six-line step approximates
  Vim's half-page; Tern exposes line and page steps, not half-page steps.
  The card's scrollbar appears briefly on a shortcut, even at either end.
  A short card stays in place. A trackpad or wheel over the card's text
  stops at the text's edge; scroll outside the text to move the lane.

  While replying, scrolling the card's text or its lane keeps the phone
  keyboard up. The working composer's **back** control and an image's × return
  focus to the reply field. Sending still ends typing. In settings, scrolling
  the Replies page keeps the current field active; tapping another
  field moves typing there. Changing a settings page saves and ends the edit.
  Reply images use a horizontal scroller, so later images stay reachable when
  the keyboard leaves too little height for several rows.

  **Pasted images** (0.37.0; user, 2026-11-04: "I'd like to be able to paste
  images into the response and new agent fields, including iOS"). `⌘V` with an
  image on the clipboard, in the reply field (or a dialog's own answer) or the
  new-agent message, saves the image to
  `/tmp/agent-radar/<month><day>-<time>-<n>.png` (`.jpg` for a JPEG) and puts
  a token at the cursor, as Tern's own composer does (0.37.3): an image glyph
  and `#1` in the accent colour, and under the field a tile with the
  thumbnail, `#1` and the image's size, and a round × that takes the token
  out. The text that is sent names each image as `@<path>`: omp attaches an
  image file that a prompt names after an `@`, and an agent that gets the text
  as a steer can still read the file. A token you break (delete a character
  of) is plain text and sends no image. A copied image file (Finder pastes its
  path) becomes a token too, and an `@<path>` mention typed by hand gets a
  tile of its own. Tern gives a block no image, only a paste with
  no text, so the roster reads the Mac's clipboard (`tools/clip-image.sh`,
  AppleScript and `sips`); with no image there the dock says `the clipboard
  holds no image`.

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
  shows no older omp pill (user, 2026-11-10: the fleet card manages
  restarts). Under the header comes
  one line per agent: the lamp or spinner, the title, and what the agent says
  about itself (why it needs you, with the reason glyph; its progress; how long
  it has been idle, parked or exited). The cards have no count chips and no
  care notes: a line says its own state, and the lane headers of view 1 keep
  the counts. Pinned projects come first (0.76.0); then projects that have a
  needs you agent, by their earliest deadline; then by agent count; ties by
  name. An `Unknown project`
  card holds agents without a directory and has no plus, no mark and no page.
  The project is the name of the nearest folder at or above the agent's
  directory that holds `.git`, else the directory's own name.

  **The project's page** (0.76.0; user, 2026-11-09: "a new per project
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

  **The plus.** The project card's plus opens step 2 of the common new-agent
  form, with that project selected. A transparent editor covers the plus, so
  the tap opens the phone keyboard. Focus then moves to the shared form field
  as the form hides the roster. `n` in projects opens the same
  step for the cursor's project and focuses the form's message field.
  No agent runs until you send the message. The form's send glyph breathes
  while the request runs (no word); a failure keeps the project and message and shows why.
  The project card has no separate input or pending-start line.

  **Past sessions** (0.22.0; the user: "the last line of each card show the last
  closed session (via omp session history?) and a button (same line) to open
  older sessions"). A card's last line is the project's last closed session:
  the newest omp session of the project's directory that no pane writes now,
  from the same folder omp's own picker (`omp --resume`) lists. It shows the
  history icon where a lamp would be, the session's title in the second text
  colour, and how long ago the session was last written (`3h`). The title is
  the one omp's picker shows: the session's title, else the first line of its
  first message; a session with neither never had a turn and is left out. At
  the end of the line, the **`N older ›`** button (0.53.0; the user: "B explorer
  for older") opens the **session explorer** for the project: a sheet with
  every past session the host lists (the last closed one and the nine
  before it, `LIMIT.past`), newest first, each with its title, age and turn
  count. The selected session's summary shows on the right: how long ago and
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

  **Projects with no agent** (0.23.0; the user: "what about projects with no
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

  **Folding** (0.26.0; the user: "I'd also like to collapse a project card by
  tapping its header"). A tap or click on a card's header, anywhere but its
  buttons, folds the card to its header; a second one unfolds it. A folded
  header says what it hides after the name: how many agents (`3 agents`) and,
  in the warning colour, how many of them need you (`1 needs you`); a card with
  no agent says nothing more. The deadline, the pill and the plus stay. `j` and
  `k` skip a folded card's lines: a cursor on one goes to the next line below
  the card, and an agent's card open in it closes. The plus on a folded card
  opens the common composer without unfolding the card. The roster remembers
  the folded cards by project name, also after a reload.

  ### Layer chips

  **git**, **rumen**, **forge** and **repos** follow the view tabs in projects
  only (0.39.0; user, 2026-11-04: "maybe git in the header, rumen a line
  under?"; forge 0.41.0). All start off; the block remembers which are on. A
  chip whose source this machine lacks is not shown: rumen needs `rumen` on
  the PATH; forge needs `gh`, a Forgejo token or rumen. On a narrow screen
  they are rows of the one row's view switch hold (see [Phone](#phone)).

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

  **The crew rule** (0.120.0; words in `CONTEXT.md`). A crew is a lead that
  reports to you, together with every agent below it through *reports to*:
  the workers it spawned with the omp `spawn` tool and `reports_to: "me"`,
  their own workers, and so on. Radar reads each agent's spawn lineage from
  its omp feed (`lineage`, keyed by omp session), so a lead that resumed in
  another pane keeps its crew. Messages and waits never make or end a crew;
  they only place agents in lanes: an awaited handoff still puts the sender
  under its receiver, a silent finish still becomes `finished without
  replying`, and an idle receiver still has 60 seconds to take the work.
  A worker whose lead closed is in no crew. An agent that nothing spawned,
  or one started before 0.119.0, reports to you and is in no crew: Radar
  never guesses a parent.

  A worker's menu has **Leave the crew (it reports to you)**; a spawned
  agent that reports to you has **Join its parent's crew**. The choice is
  kept in one kv key per omp session (`reports_v1.<session>`, so two windows
  never merge one map) and counts while it is newer than the spawn. Leaving
  cancels the lead's messages to the worker that are open at the tap: the
  row lists them (handoff ids, or times for legacy handoffs), every
  reconciliation drops them (host and windows), and the list stays after the
  worker joins again. A message the lead sends after the tap stays.

  The host keeps unresolved handoffs in `links_v1`, with one writer through
  `lib/kv.luau`. A reply can start another turn without losing the root's
  other outstanding handoffs. A taken edge resolves after its receiver's
  turn ends, unless the sender still awaits a reply. Entries expire after
  24 hours. The ledger also keeps prompt provenance so a closed edge cannot
  return from an unchanged turn's handoff list.
  Prompt origins stay unresolved until matching handoff facts arrive; the
  host uses pane titles to match a named sender. Shared window merges include
  the ledger and refresh when its links change.

  Crew needs follow the same cache-ranked queue as individual agents.
  An expiring cache comes before a cold cache, even when the cold cache has
  an earlier deadline. A search matching any member keeps the whole crew
  card; the projects view still filters individual agent rows.

  The optional schema-1 feed field `turn.hands` carries every target in the
  current turn. Transcript parsing supplies the same list when that field
  is absent. Both paths retain the prompt-start time. See [the feed contract](omp/FEED.md).

  ### The git block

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

  ### Why an agent needs you

  A needs you agent is not dismissed, and either Tern reports `waiting_input`,
  or Tern no longer draws it, or its turn finished and it does not wait on a
  working partner. The reason sets its label, and where the cache does not
  decide (an unknown or a cold cache) its place in the queue (see the queue
  order above). The first of these that applies sets the label:

  | Order | Signal | Icon and label |
  | --- | --- | --- |
  | 1 | Tern lists the omp with no model and its pane has no surface, for 30 s | eye-off `Not drawn` (see **Agents Tern stops drawing**) |
  | 2 | Tern reports `waiting_input`; an omp question dialog open in its pane (or in the transcript) | diamond `dialog`, else hand `waiting` |
  | 3 | The turn failed (Tern's `agent_finished` result `failed`) | red x-circle `failed` |
  | 4 | An open handoff needs attention | `Not started` or `finished without replying` |
  | 5 | A finished turn explicitly awaits a visible receiver | waits within its crew |
  | 6 | A to-do item is blocked with a reason | slash-circle `blocked: <reason>` |
  | 7 | The turn's text, classified, else phrase rules | help `asks` (with its requests), clock `awaits`, check `done`; the phrase rules also set arrow-right `offers` and slash-circle `blocked` |

  The classifier (0.71.0) is one chat-model call per finished turn, made by
  `tools/classify.sh`, which sends it to `omp auth-gateway stdio`: your omp
  picks the credentials for the model, and Agent Radar holds no key. The model
  is the **Classifier model** setting (0.126.0): any of omp's roles (`@smol`,
  the default, `@task`, …), any model omp can reach (`provider/id`), or `off`
  (phrase rules only). The settings row is a field over omp's roles and
  model catalogue; see *settings* under **Sheets and forms**. The prompt holds the
  message that started the turn (as context; from another agent or from you or
  the system) and the agent's visible text; the model copies out each request
  that text makes of you (the shortest exact quote) and gives it one of nine
  kinds: decide, provide information, check or test, authenticate, run
  commands, make changes, use an interface, contact others, wait or refrain.
  Code checks each quote against the text it sent, with white space collapsed:
  a quote that is not in the text stays as a request of that kind with no text,
  and is never the card's sentence. A turn with requests is `asks`: its
  requests, at most six, stay in the agent's order, and the card's sentence is
  the quote of the main request, the first one (in that order) of the earliest
  group among decide, tell (provide information), sign in (authenticate), do
  (check, run, change, use, contact) and wait. A turn with no request but a
  wait on someone else (a build, a review, a person) is `awaits`, with the
  wait's quote. A turn with neither is `done`. When omp gives no usable answer
  (no omp, a status other than 200, a timeout, text that is no JSON object or a
  JSON object of another shape), phrase rules (a question mark, "do you want",
  "should I", "which", "let me know", …) set the label and the card says `by
  rules`. See [Limits](#limits) for what was measured and what was not.
  The phrase rules' `awaits` kind requires an explicit wait for another agent's reply.
  Phrase rules recognize sentences such as “I handed the check to VAULT
  and wait for its answer.” Sending work alone does not imply this kind.
  In a turn of several replies the wait holds through a rule check or a
  reminder; another agent's message ends it, so the rules then read only the
  replies written after that message. The rules cannot tell which agent
  wrote: a message from one of two receivers ends the wait too, as reading
  the last reply alone did before 0.69.0. This matters only for a handoff
  with no id (`tern send`): the handoff tool's `expects_reply` sets the
  wait of its own handoffs.

  A classified `awaits` is about a build, a review or a person as often as
  about an agent. It places an agent within a crew only when the turn handed
  work to a receiver with a handoff that has no id (`tern send`), as the
  phrase rules' `awaits` does; a turn with no such handoff stays in needs you
  and nests nothing. A turn with such a handoff and a wait on a build is
  indistinguishable from a wait for that receiver: the reason carries no
  more than the wait's quote.

  *A turn of several replies* (0.69.0; user, 2026-11-07: "i can see it
  failing if the main response is followed by a post hook ans quick follow
  up ... and the latter is judged not the real response"). A turn is
  everything from your prompt to the next one. After a complete reply, a
  hidden message can make omp go on: a rule check (`ttsr-injection`, such as
  your `no-narrative-framing-judged`), an advisor's review, a background
  job's result, one of omp's reminders ("You stopped with 1 incomplete todo
  item(s)"), another agent's message, or a stop hook that leaves no entry.
  The agent's next message then often corrects one fact ("The rest of my
  previous reply is still correct.") while the reply before it asked the
  question. Each reply keeps what made omp write it (Contracts.AFTER: "a
  rule check", "an advisor review", "an omp continuation", …). The classifier
  reads the whole turn, not only these replies: every visible text block the
  agent wrote, in order, each named by what came just before it (the message
  that started the turn, tool results, your answer in a dialog, its own earlier
  text, or a hidden message by those same names, `a hidden system message to
  the agent` for a kind with no name), so the reply that asked and the later
  one that corrected a fact are both read, and a request in either is a
  request. It reads at most 20,000 characters of text, the end kept. The open
  card shows every reply in
  order, each later one under a hairline that says what came before it.

  **Reports that leave by themselves** (experimental, 0.70.0, off by default;
  User, 2026-11-07: "default stay, experimental dismiss setting"; "evidence
  will decide"). A finished turn stays in the queue until you prompt or
  dismiss it. With **Dismiss reports by themselves (experimental)** on, a
  finished turn in which the classifier found no request (`done`, source
  classifier: no request, and no wait on someone else either) leaves the queue
  at once, as `d` would: it moves to idle, and its row reads `auto` before the
  dismissed check (its tooltip says why), and the note says `a report moved to
  idle by itself`. Since 0.71.0 the rule has no confidence to meet: the
  classifier gives none, and `done` from the phrase rules never counts.
  Only the report of the turn that ended
  this spell goes: its message was written at least a second after a poll first
  saw the agent working (`since` entries now keep `from_at`, the whole second
  the state before began), so the turn before it never qualifies.
  A card may still show a report written up to a minute before the spell
  (a short new turn whose facts have not arrived yet), but none of those
  leaves by itself. Never a wait for input, a failed turn, a restart's idle,
  an agent Tern no longer draws, a reason from the phrase rules, a handoff
  that crews mark `Not started` or `unanswered`, or a spell whose working start
  no window saw. It comes back to the queue when its state changes, as any
  dismissed agent does. Tern's own alert for it stays (clearing it would pass
  the focus through its pane). Evidence (verb study, 2026-11-08, 400 of
  the user's turns): the default model then, GLM 5.3, found no request in 85, 74 and
  73 turns over three runs; in 1 of these 232 turns one of two other models
  marked a request as required, and in none did both of them or the panel
  majority. One in 232 cannot rule out a rate up to about 1 in 40. GLM 5.3
  Flash, the cheaper choice, varied more: its no-request turns held such a
  request in 3 of 4 runs (up to 3 in 91). With only the feed's reply ends (no
  text written between tool calls), 2 of 86 no-request turns were blocking,
  which is why the classifier reads the transcript first. The 0.70.0 rule
  (the judge at confidence 1.0, tested on 26 sampled turns of 344) is gone
  with the judge.
- **Replying.** An agent that is idle or working takes a reply from its card;
  one in `waiting_input` answers through its dialog, and an exited or parked
  one takes none. Press `⇥` (or click the editor) to type;
  Return follows the **Return key** setting; `⌘⏎` and the **send** button always send. The quick reply
  buttons send their own prompt at once: by default **yes** (`yes`),
  **continue** (`.`, which omp reads as "go on") and **explain** (`/btw give a
  concise plain language explanation`, a side question). `⌃1` to `⌃4` press
  them from the keys, also while you type, and a typed draft stays in the
  editor. Each button's text and prompt are set in the settings sheet. There
  is one draft per agent, kept while you move between agents; an agent with a
  draft shows a draft mark. On the phone the editor shows too (see
  [Phone](#phone)). The **×** at the end of the field empties it.
  - *omp's guess* (0.34.0; the user: "I want that string pre-filled in the reply
    box (ready to send without a tab, but styled differently, and an x icon
    in the response field to immediately clear it)"): with omp's
    `composer.predictions` on, omp offers its guess at your next message in
    its composer after a turn. The window reads it from the composer with the
    context meter (every 3 s), while the agent is idle and omp's field is
    empty, and it fills the card's empty field: in italics, muted, in a
    dashed field (0.37.2: no line under it says so). `⌘⏎` or **send**
    sends it as it is. It is text in the field like any other: type to edit
    it or add to it (0.34.1; the user: "the user may want to edit or append the
    guess and send it"), and the edit makes it your own text, in the normal
    style. The **×** empties the field, and so does any key that empties it
    (`⌘⌫`, `⌥⌫`, the last `⌫`; 0.126.1; the user: "if i backspace the last
    character, it reappears"): the same guess does not come back as text (a
    new one does). The empty field shows it as its placeholder instead, as
    omp's composer shows its ghost text, and `⇥` puts it back in the field as
    the guess. Your own text passes the guess over the same way: emptied, the
    field offers it, it does not fill. The guess follows omp while you leave
    it alone and goes when the agent works again. A guess longer than 600
    characters is left out, never cut.
  - *A working agent* (0.34.0; the user: "I want to be able to respond to working
    agents, and after send present an option with omp's different injection
    methods"): its open card has the field too, and no quick replies (they
    answer a finished turn). Its send asks **How should omp take it?**:

    | Choice | Keys | What omp does |
    | --- | --- | --- |
    | **steer** | `⌃1`, or `⌘⏎` again | omp's own `⏎` while it works: the text joins its Steering queue and goes in at the next step, after the running tool (`interruptMode: wait`; with `immediate`, omp sends a running command to the background and takes it at once) |
    | **After the turn** | `⌃2` | omp's follow-up (`⌃Q`): the text waits under After yield and goes in when the turn ends |
    | **Interrupt and send** | `⌃3` | stops the turn as omp's own interrupt does (the running tool is aborted), then sends the text as the next prompt once the agent is idle; the send glyph turns into a breathing `stop` (title `Stopping its turn, then sending`) and then the send glyph, and the × cancels |
    | back | `esc` | the send button again; the text stays |

    Steer and follow-up go through omp's composer as one call: the text goes
    into omp's field, omp's own submit or `⌃Q` takes it, and whatever you had
    typed in omp's field goes back there. They never use `cx.agents:ask`: on
    Tern 0.9.10 an `ask` to a working omp is delivered, but Tern then holds a
    pending prompt for the pane that refuses every later `ask` and keeps it
    listed as working (probed 2026-11-04). The receipt waits while the agent
    works (a follow-up shows only after the turn), so `delivery not
    confirmed` comes 60 s after the agent stopped working without the text.
    An agent that stopped working before the window got to the send takes a
    plain prompt.

    **The queue** (0.42.0; the user: "queued messages should be pinned at the
    top of the composer, but leave the composer empty so the user can add new
    items to the queue, or edit/recall older ones"): once omp holds a steer or
    follow-up, it leaves the field for a row over it, in omp's own order
    (steers, then follow-ups, each oldest first), with how omp takes it as an
    accent chip (`Next step`, `End of turn`; 0.43.1), and the field empties and
    keeps the keys for the next one. A row goes when the transcript shows its
    text. One row has a pencil: the one omp's own Edit on its queue
    (`queue.edit`, its `⌥↑`) gives back, which is its last steer, else its
    last follow-up. The text comes back into the field, before anything typed
    there, and omp's composer keeps what was typed in it (0.43.1; 0.42.0
    refused then). The other rows come back in turn. The pencil refuses when
    omp's next message to give back is another one. A row that did not go
    through says why, with a pencil (the text back in the field) and a ×.

    **Slash commands** (0.42.0, 0.45.1, 0.88.0): a text that starts with
    `/name` (`/btw …`, `/handoff`) runs in omp the moment its composer submits
    it, beside a running turn, and never shows as a message (the user: "the
    steering message remains in the compose, even though /btw has popped in
    the agent pane"). So it skips **How should omp take it?** (the user: "sending
    a /btw message is async so the queueing options shouldn't apply") and goes
    through omp's composer for an idle agent too (never as a prompt).

    *What it did* (0.88.0; the user: "if i use /handoff the card shows a message
    about something in the agents pane"). The card says what omp showed, in
    omp's own words, under the field (`lib/commands.luau`). Right before the
    send the window notes the newest node of omp's transcript in the pane's
    surface (`cx.session:surface`); then, about once a second, it reads the
    nodes omp added after it, omp's dock and what opened over its composer:

    | omp shows | The card says |
    | --- | --- |
    | a warning or an error notice | omp's words in red, and the text stays in the field (`Handoff failed: Nothing to hand off (already compacted)`, `Wait for the current response to finish or abort it before handing off.`) |
    | a compaction (`/handoff`, `/compact`) | `context handed off · 66K → 10K tokens` |
    | a status toast | its first sentence (`/switch`: `Session-only model: openai-codex/gpt-6.1-terra.`) |
    | a picker or a screen over its composer | `omp opened Models in its pane` (bare `/model`) |
    | the text as your message (omp has no such command) | `omp has no /name command: it sent the text to the model` |
    | its loader | the loader's words (`Generating handoff…`) beside the breathing arrow; Radar's own (`omp is handing off the context`) until it shows |
    | nothing, 3 s after the send, with the agent at its prompt | `ran in omp` |

    A handoff or a compaction is read for up to 5 minutes (omp asks the model
    for a summary first), any other command for 30 s; then it is `ran in omp`.
    A side question (`/btw`) keeps its own box (below). An automatic
    compaction's warnings (`compaction: …`) are omp's own, never a command's
    failure, and so are a running turn's notices: for a command sent beside
    a turn only a notice that names `/handoff` or `/compact` (`handing off`,
    `Compaction failed`) counts, so a model fallback is no `/switch` failure. When
    the noted node could not be read, no node counts as new; when omp drew
    the transcript again, only a compaction among its newest nodes counts,
    and only for `/handoff` or `/compact`.

    *Held and refused.* omp refuses `/handoff` and `/compact` while a turn
    runs, so a working agent's card holds them: the field keeps the text, a
    clock and `After this turn` show under it, its × drops it, and it goes
    once the agent is at its prompt. `/model NAME` never goes: omp's `/model`
    takes no name, and omp sent `/model haiku` to the model as a message; the
    notice names `/switch NAME`, which sets this session's model.

    *From the menu* (0.88.0): an omp card's menu (right-click, or touch and
    hold), for an agent at its prompt or working, has **hand off the context
    (/handoff)**, **Compact the context (/compact)** and **this session on
    default / smol / slow: MODEL** (omp's model roles, `/switch MODEL`; read
    from omp's config at most every 30 s). The context care card has **hand
    off** beside each omp's jump. Each goes as typed in the card's field (an
    empty one), with what it did under the field, or, beside text you typed,
    on its own.

    Probed in a Tern 0.9.14 sandbox with a real omp 18.18.8 (2026-11-11):
    omp draws a notice as a top-level `row` with role `omp.notice.warning` or
    `omp.notice.error`, a status as a `toast` (`omp.toast.status`), a
    compaction as a `section` (`omp.compaction`, its head `Handed-off · 66K →
    10K tokens`), the handoff's loader as `omp.loader` in the dock, and after
    a compaction it draws the transcript again with new ids, so the noted node
    is gone: the newest eight nodes are read then. Tern now gives the `layer`
    region too: bare `/model` opens omp's role picker (a `picker` node) there,
    in the pane only; the card names it and does not answer it (omp 18.16 and
    Tern 0.9.11, 2026-11-04, gave no dialog). Radar reads no command list:
    omp's extension API (`getCommands`) leaves out omp's built-in commands,
    and its RPC list (`get_available_commands`) leaves out the TUI's own
    (`/btw`, `/new`), so neither tells whether omp knows a command; the card
    says what omp did instead.

    **Side questions on the card** (0.46.0; the user: "I'd like to show the btw
    answer on the card (dismissible)"): omp keeps each `/btw` question and its
    answer in the session's BTW history, a file per question beside the
    session file (`<session>/btw-history/entry-<id>.json`). The roster reads
    the open card's agent's history every second (a finished answer again
    every 5 s, for a follow-up asked in omp's sheet)
    and shows the newest question over the reply field: a `btw` tag, the
    question, omp's answer as Markdown, growing while omp writes it
    (Tern's spinner, no word; `cancelled`, `stopped` and `failed` keep theirs, `failed` with a x-circle that shakes once; `No answer` when omp finished the turn with no text), and a × that closes it for good (kept in the block's
    save). A question asked in the pane shows too, and a follow-up (omp 18.19's
    `followUps`) shows as its topic's latest turn; one unchanged for an hour
    goes. On the phone the answer takes the height it needs and the message gives
    way to a few lines (0.46.2), each scrolling on its own under a finger;
    on the Mac the answer scrolls past 260 px. omp's own BTW panel still opens in the pane. An open dialog does not block the roster: a steer sent while
    `/model`'s picker was open joined omp's queue. A word omp does not know as
    a command is sent like any text by omp itself.
    Under Tern, omp 18.19 draws that panel as a modal sheet ("BTW history"),
    and while it is open Tern holds a message to an idle agent and omp takes
    no follow-up (⌃Q); the composer's own send still goes through. So every
    send from the card first presses the sheet's Close, in the same call
    (0.100.3; user, 2026-11-12: "if I check the actual pane the BTW window
    is still open and blocking the message"). Close leaves a running answer
    running, and the answer stays on the card. Probed in a Tern 0.9.18
    sandbox with a real haiku omp: with the sheet open a message to the idle
    agent stayed held until the sheet closed, and a follow-up stayed in the
    field; with Close first both went, and a reply from the card reached the
    agent with its `/btw` answer still on the card.

    **What a reply asks, marked on it** (0.90.0; user, 2026-11-11: "draw
    the questions onto the actual model response … a little affordance
    indicator is placed on highlighted text in the model response. The user
    can tap it and that opens a little pop-out to answer"; "build it. gated
    in settings, default on (if classifier is on)"): the classifier copies
    out each request of a finished turn with the agent's exact words, what
    you must do in plain words, whether the agent can go on without it and
    whether only you can do it. The open card marks each request where its
    reply says it, with a numbered badge (a decision in the warning colour,
    a question in the accent, an optional one only underlined), and a tap
    on a mark opens a small card over the card's quick replies and field
    (Tern's `overlay` hung from the context line, so it stays put while the
    reply scrolls; the open mark is highlighted) with that request's
    answers, by what answers it (0.128.0): a yes-or-no decision takes yes,
    no or write; a pick between options the agent names takes each option
    (one line, cut with …; the title holds every word), a star on the one
    the agent recommends, then your call and advise me when it recommends
    none, and write; "which of these" takes toggles and write; an open
    decision write, your call or later; a question answer or later (and
    your call, when the agent could find out itself); a check looks good,
    problem (which writes `problem: ` and gives the field the keys) or
    later; another step done or later (and you do it, when the agent could
    do it itself); a wait ok. ← n of N →
    steps through the marks; × or ⎋ closes it. A pick never sends: it
    writes one line into the card's reply field, and the field goes when
    you send it, so you read and can change every word first:

    ```
    1. Restart the mail daemon on the Mac: done
    2. Give the account name for the rules: user@example.com
    3. “Should the new rules replace the old ones or sit beside them?”: yes
    ```

    A yes-or-no decision quotes the agent's question, so a yes answers it;
    the rest use the classifier's words, which an option answers
    (`1. Choose which option to build: 2. Keep the toasts`); the options of
    "which of these" go on one line (`smol, vision`). Lines are numbered when the turn asks more
    than one thing; write and answer put the caret at the end of the line
    and the field takes the keys (on the phone they are field taps, so the
    keyboard comes up), and a line with no words yet does not count as an
    answer. The field is the answers' only copy: the
    card reads them back from its lines, so an edit there is an edit of
    the answer, a reload loses nothing, and lines of your own stay after
    the answers. After a pick the small card goes on to the next request
    with no answer. An answered mark turns green and its badge says the
    answer (`✓ yes`). The requests leave the top of the open card (the
    need sentence and its list). With one request that the reply marks,
    the mark is all: the quick-reply bar answers it. With more, a tray over
    the bar holds the index, folded until the first tap on a mark:
    "4 questions (1 answered):", next › (the first marked request with
    no answer), your call on all, and any request whose words the reply
    does not have word for word (a quote over a line break or with
    Markdown inside it, or in a code block), each with its answers. On a
    phone (≤ 520 px wide) the folded tray takes no row: a round orange
    button over the right end of the quick-reply bar, its face the count
    of requests not answered yet (a check once all are), folds it open and
    shut; the quick replies scroll under it and fade out before it. Only
    the blocks that hold a mark draw as plain lines (with bold, code and
    link text); the rest of the reply stays Markdown. While a reply has
    marks, its text box takes no tap of its own (the marks take them), so
    a double tap on that text does not jump. The setting **mark what a
    reply asks** turns it off; it needs the classifier, and a turn the
    phrase rules read (the classifier off or failed) has no marks, since
    their question may be the wrong one. With two or more requests, or one
    that a plain yes or no does not answer (the classifier's `answer` is
    `choice`, `several` or `open`), the quick actions that show only when it
    asks leave the row; a single pick between options shows **You decide**
    and **Advise me** in their place (0.96.0). Since 0.128.0 a single pick
    with options puts the options first on the row, each sending its own
    words at once (user, 2026-11-15: "keep send at once"); a phone shows
    only the agent's label of each (`★ 1`, `2`, `3`) when every option has
    one, since the reply's list says what each is, and a wider screen its
    words too. When the agent recommends one, **You decide** and **advise
    me** leave the row (the starred option says the same, by name) and
    `⌃1`–`⌃4` go to the buttons left. A single "which of these" gets
    **Pick some…**, which opens its toggles. A tap on an option drawn for
    another pick (the card now asks another question, or offers other
    options) sends nothing.
    Checked in a fixture sandbox with the classifier's answers for four
    requests (palette scenario's MAILROOM): Mac dark and light, and the
    phone client (a touch on answer raised the keyboard and the typed text
    landed on its line); not on the iPhone. [Mac](docs/ask-marks.png),
    [phone](docs/ask-marks-phone.png). The answers by shape: fixture
    scenario `askshape` (eight real requests), phone, phone with the
    keyboard up, on its side and Mac, dark and light; not on the iPhone.
    [Mac](docs/ask-options.png), [phone](docs/ask-options-phone.png).

  Before each send the window checks the agent's identity (see
  [How it works](#how-it-works)). The receipt states:

  | State | Means |
  | --- | --- |
  | `sending` | the window took the send |
  | `queued` | `ask` took the text |
  | `confirming` | the window waits for the text to show in the transcript |
  | `sent` | the transcript shows the text; a sent typed text leaves the editor, and a quick reply leaves it as it was |
  | `Not sent: the agent changed` | the identity check failed; nothing was sent |
  | `not delivered: …` | Tern reported a `delivery_error` |
  | `Delivery not confirmed` | no match after 60 s; the draft stays and the roster offers no retry |

  A plain send shows these states on the field's send glyph, not as a line
  (0.46.1; the user: "I'd rather see a quick sending animation or something
  other than 'sent' text"): while `sending` or `confirming` the dimmed send
  glyph breathes, and at `sent` it rises and fades once as the field empties.
  A send that says more keeps its line: omp's mode for a working agent, a
  slash command's `ran in omp`, a closed card (it has no send glyph) and the
  failures in the last three rows. Reduced motion keeps the send glyph
  dimmed, then hides it. A quick
  reply shows the same on its chip (0.47.0): it breathes on its way and
  flashes once sent; sent with ⌃1–⌃4 from a field that has the keys (its
  chips are hidden) it keeps its line.

  **Motion** (0.47.0; user, after a list of moments that changed with no
  motion: "all of them"). Each plays once as its node appears, and only for
  what changed a moment ago, so a reload plays nothing; reduced motion plays
  none:

  | Moment | What moves |
  | --- | --- |
  | a card comes into the needs-you lane (from one list to the next) | in the agents view (0.99.0, see Changes in 0.99.0): its header takes a sheen and its class's badge in the tone of its reason, its pip grows and rings, and a banner on the next card's header opens it for 6 s; in the projects view it slides in, with an accent border and tint for 1.8 s |
  | the open card changes lane (0.50.0, glide) | it leaves toward its new lane over 320 ms, then the next card opens in its old place; the destination card enters from the facing side |
  | the open card steps to another card of its lane (0.73.0, the rail) | the lane travels in 220 ms (`cubic-bezier(0.2, 0.8, 0.2, 1)`): each card that moved starts where it was, as many places away as it moved (a jump of several cards too), and the lane's `2 of 6` ticks in over 240 ms; a step within 600 ms of the one before travels faster, 150 ms, then 100 ms (0.73.8); no travel or tick under reduced motion |
  | the open card steps to another line of its project card (0.52.0) | the lines roll in 220 ms, quick steps in 150 and 100 ms as in the lane: each line whose distance changed grows, shrinks and moves from where it was |
  | a lane's count goes up | the number pops in the accent colour |
  | a card is dismissed (mark as done, `d`, a project's dismiss-all) | it slides right and fades, then folds; the dismiss goes once it takes no room (270 ms), so the cards below move up once |
  | omp takes a steer or follow-up | its pinned row drops in over the field |
  | a side question is asked | its box grows in, and Tern's spinner stands where `answering…` was |
  | an image is pasted | its tile scales in |

  Tern's engine animates only transform and opacity smoothly (probed
  2026-11-04, 0.9.11): height and colours step, and a card draws no
  box-shadow, so a fold is a step at the end and a highlight holds, then
  goes.

  **Glide** (0.50.0; the user chose it from the lane-move prototype). The open
  card keeps its exact rendered content while it leaves, including Markdown
  and its reply field. Its destination starts entering after 140 ms and keeps
  an accent border for 1.1 s. The selection stays in the old lane while it
  has cards. When the open card was its lane's last, the selection goes with
  it (0.53.1; user, 2026-11-05: "prompting the last agent in the needs you
  lane should probably follow the agent's focus to the working lane"): the
  card opens in its new lane while its copy leaves the old one, and that
  lane (on a phone, its tab) becomes the cursor lane. A dismissed card does
  not take the selection along. On a phone,
  or in a short landscape window, the card shrinks toward the destination
  tab and the tab lights up. An empty source lane keeps its space until the
  exit ends. Each lane clips its cards, so the motion has an exit and an
  entrance rather than a card drawn across the gap between columns.

  Glide applies only to the open card in the agents view. Dismiss keeps its
  own exit; closed cards and the projects view keep their existing behavior.
  A return to the old lane, a disappearing card, a filter that hides it or
  a changed selection cancels the pending motion. Reduced motion keeps the outgoing
  card still for the short handoff, then shows its successor without animation.
  The state belongs to one roster and does not survive a reload.
  Fixture stills: [before the reply](docs/glide-before.png) and
  [after the move](docs/glide-after.png).

  **The carousel** (0.52.0; the user chose it from the radar-trio prototype:
  "i think F as default, and G as a toggle"). In the agents view, at every
  size, the open card fills its lane between the header of the card before
  it and the header of the card after it (at least 320 px, an idle card
  226 px; a lane too short for that lets the next header go below the fold).
  Every other card of its lane shows its header alone, shrunk by its
  distance from the open card (scale 0.955, 0.91, 0.87, from one card away
  to three or more) at 85 % opacity whatever the distance (0.105.0) and
  nudged toward it
  (idle rows less, so no scaled row reaches its neighbour). The lane header
  says where the open card is, `2 of 6` (the phone's tab `needs you 2/6`).
  A step with `j`/`k`, the arrows or a tap rolls the stack (above). Glide
  still moves the open card when its agent changes lanes; the cards around
  its place keep their distances while it leaves.
  - *Two stacks* (641-1100 px wide): each lane is too short for the fill
    (at 760 × 900 the open card's text was cut), so every card keeps its own
    height and contents; only the zoom, the fade and the roll play.
  - *A crew* takes one place in the carousel, regardless of its member count.
    Its tabs switch the body without moving the card.
  - *An open idle card in the working lane* shows its last message.
  - *A list update* that adds, drops or reorders cards above the open card
    brings the open card back under the header of the card before it: Tern
    keeps a scrolled lane anchored, but not one at its top. Every reveal of
    the open card in the agents view aligns it there ("start").
  - *A wheel or a swipe* scrolls the lane, which snaps to its cards
    (`scroll-snap-type: y proximity`; off while a reply is typed): a small
    one springs back, a longer one rests on a card's header. It does not
    step the open card: Tern sends a block no scroll event.
  - *The projects view:* in the project card that holds the open card, its
    other agent lines and its past session lines shrink and fade by their
    distance from it (nudged 1, 3, 6 px), and a step between its lines rolls
    them. Other project cards do not change.
  - *The quiet carousel* (a setting, off by default): while a card is open,
    every card of the other lanes shows its header alone (where the fill
    holds), shrunk and faded as a card next to the open one, and the fleet
    lane's notices fade too.

  Fixture stills: [the carousel](docs/carousel-wide.png),
  [quiet](docs/carousel-quiet.png), and [the projects view](docs/projects-carousel.png).

  **The rail and the palette** (0.73.0; user, of the carousel prototype's
  design C: "i like rail"). The neighbours of the open card are slim, 36 px
  headers (59 px before), so the open card gains 46 px; on the phone they are
  50 px, an easier tap (0.85.0, see [Phone](#phone)). The lane with the
  open card has a **rail** in its gutter: one pip per card, in lane order, as
  in the prototype's design C: each card has an equal slot (at most 56 px)
  with a slim bar in the card's palette tone, so the slots make a segmented
  line, centred; the open card's bar is wider and in the accent colour. A tap
  on a pip opens that card, as many places away as it is (each pip is its
  whole slot, so a tap between two bars lands on one). The rail is a map of
  the lane: a pip does not
  line up with its card (the carousel shows only the headers next to the open
  card). When the pips do not fit, they start at the rail's top and the last
  ones are cut off. The lane's own scrollbar hides while the rail shows (a
  wheel still scrolls). On the phone the rail runs down the roster's right
  edge, in a 10 px margin of the lane, and the cards run edge to edge, the
  open one too: from the roster's left edge to the rail, or across the
  roster in a lane without a rail (0.73.12: width comes before equal margins
  there; Tern keeps 10 px round the roster). The keyboard does not move
  those edges. On its side the rail stands in the lanes' 8 px padding at the
  roster's edge, and the open card's margins are equal; a window of 521 to
  640 px keeps a 22 px gutter.
  On the phone and on its side a pip takes taps 22 px wide, 12 px of it over
  the cards' right edge (0.73.11); the open card's close button keeps its
  left 24 px. The bar stands 3 px in from the roster's edge (0.73.14): a tap
  past the edge lands in Tern's margin round the roster, where the phone
  raises its keyboard and the roster hears nothing.
  A card you have not seen since it began to wait (needs-you lane) is drawn at
  full strength, the others dimmed.
  A crew is one card (its root's pip, in the tone of the member its header
  shows); its members have no pips: the crew card's lamps show their lanes.
  After a step the open card is placed again once the roll ends (Tern's first
  reveal ended up to eight cards off in the sandbox).

  The **Palette** setting picks the colours of the rail, the card's reason
  pill and the projects view's icon, one function (`lib/palette.luau`). The
  icons are Tern's (0.98.0), named here:

  | Reason | signal (default) | multicolour | mono |
  | --- | --- | --- | --- |
  | failed `x-circle`, not drawn `eye-off`, blocked `slash-circle` | stuck (failure tone) | stuck | stuck |
  | dialog `diamond`, waiting `hand` | your answer (needs-you tone) | now (needs-you tone) | muted |
  | asks `help`, offers `arrow-right` (phrase rules) | your answer | ask (violet, `--ansi5`) | muted |
  | classified: decide `flow`, tell `message`, sign in `key-round` | your answer | ask | muted |
  | classified: do `play` | muted | do (blue, `--ansi4`) | muted |
  | classified: wait `timer` | muted | muted | muted |
  | done `check` | muted | done (green) | muted |
  | awaits `clock`, unsure `help`, finished (a dot), not started `warn`, unanswered `help` | muted | muted | muted |

  Every palette draws the rail as bars (0.73.2); the icons are on the card's
  pill and in the projects view.
  Mono tells seen from unseen by brightness alone. A classified turn's pill
  says its main request's group (`decide`, `tell`, `Sign in`, `do`, `wait`)
  with a quiet `+N` when it has N more requests; the need sentence is the
  main request's copied quote and the open card lists the other requests under
  it (group word and quote). Reasons from the phrase rules keep their labels.
  A reminder (an `asks` whose quote points back to an earlier message, such as
  "the decisions in my last message still need your answer") stays a request,
  and its open card lists what it points to after the message: `asked earlier
  · 25m ago` and the requests of the agent's turn before (0.74.0).
  Fixture scenario `palette` has every tone in one roster; its MAILROOM card
  has three requests of different groups; scenario `reminder` has a reminder
  card and the working card it forwarded a message to.
  Fixture stills: the rail in
  [signal](docs/rail-signal-wide-dark.png) ([light](docs/rail-signal-wide-light.png),
  [phone](docs/rail-signal-phone-dark.png), [side](docs/rail-signal-side-dark.png),
  [narrow](docs/rail-signal-narrow-dark.png)),
  [multicolour](docs/rail-multicolour-wide-dark.png)
  ([light](docs/rail-multicolour-wide-light.png)) and
  [mono](docs/rail-mono-wide-dark.png) ([light](docs/rail-mono-wide-light.png)),
  [the Palette row](docs/settings-palette.png) and the default roster with the
  rail ([agents-rail](docs/agents-rail.png)); `tools/shots.sh rail` takes the
  palette set (`docs/rail-<palette>-<size>-<theme>.png`) and travel frames.

  The roster never sends a reply to an agent in `waiting_input`: its dialog
  card answers the dialog instead (see **Answering a dialog**), and a dialog
  the roster cannot read in the pane says `Answer in its pane`. Sending the
  same typed text again shows `You sent this text before` and asks once more;
  a quick reply may repeat (**continue** again after the next turn).
- **Answering a dialog** (0.24.0; the user: "I'd like to be able to answer the
  ask tool in agent radar"). An agent that waits on omp's `ask` dialog shows
  that dialog on its card, read from its pane each second, and the card
  answers it in place, on the Mac and on the phone:
  - *What it asked with* (0.30.0; the user: "the card should also show the
    pre-question response"): the open card shows the message the agent wrote
    with its question, the text before its `ask` call, and the question and
    its options follow it, all in one scroller (0.32.0; the user: "can this be a
    single section/scroller (currently there's too little vertical space for
    the ask)"): a long message no longer squeezes the options into a box of
    their own; scroll the card's text down to the options. The window reads
    the message from the transcript, as it reads an idle agent's whole
    message, and takes only the newest message: an ask with no text shows
    none, never an older turn's. A closed card keeps the question under its
    header.
  - *One answer:* the options are buttons under the question, with omp's
    ring, the recommended one marked; a tap on one answers at once, as a click
    in omp's own dialog does. With several questions the card says which one
    (`question 1 of 2 · channel`) and shows the next after each answer.
  - *Checks:* on a multi-select question a tap checks or unchecks an option,
    and the button (**next**, or **submit** on the last question) sends the
    checks.
  - *Your own answer:* tap the visible **Your own answer…** field. The same
    editor stays in place while omp opens its own field in the pane; ⌘⏎ or
    **answer** sends and submits the text. **Back to the options** closes
    omp's field again. A field opened directly in omp also shows on the card.
    The tap turns the card into the field's step at once (the question,
    `Your own answer`, **Back to the options** and the field), before omp's
    field opens, so the card takes its final height in one change (0.29.1;
    the user: "the input field appears, then the card contracts to a smaller
    height"); the note field does the same.
  - *A note on an option* (0.29.0; the user: "I don't think the radar ask
    feature allows me to add notes to response options"): tap the pencil at
    the end of the option. A transparent editor covers it, then grows into
    the note field without changing its path. ⌘⏎ or **Add note** sends the note,
    and the card shows it under its option, behind a pen (*with oat milk*).
    Then answer as usual: omp keeps one note per question and sends it only
    with its option picked, so a tap on another option drops it. On a
    multi-select question the note field also checks its option on the card.
    **Back to the options** closes the field without a note. omp's Note
    button notes the highlighted row, and no click moves the highlight
    without answering, so the window types the arrow keys and `n` into the
    agent's pane (`cx:run`); this works with the agent's tab in the
    background.
  - *The review:* with several questions omp shows the answers before it
    sends them; the card lists them, and **submit** sends them.
  - *Hidden:* a dialog hidden in its pane (omp's Hide) shows its question,
    `Hidden in its pane` and **show**, which brings it back into view.

  While an answer is on its way the chosen option shows a spinner and the
  other options fade; once omp took it the option shows a check until the card
  shows the next question, or the agent works again. The window reads the
  pane's dialog again right after the answer went (0.87.3), and tells the
  roster at once when it stored the list or the acks (0.89.0), so the next
  question shows in well under a second, not at the next poll. A final answer
  (a form's Submit, the review's **submit**, or the pick or checks of an ask's
  only question) does not wait (0.116.0): the needs-you card folds out at once
  and the open card hands on to the next one, as a close does. It stays
  folded while the window brings the answer to omp; a refusal brings it back
  with the notice. A plain reply or a quick reply to a needs-you agent does
  the same (0.117.0); a refused or undelivered reply comes back with its text
  in the field and the reason.
  - *An omp HTML form answers in one go* (0.108.0): the card reads the whole
    form from the ask call in the transcript (its `html`, `lib/form.luau`
    parses it as omp does) and keeps the answers itself
    (`lib/form_answers.luau`). A pick, a check, Other…, a text field's text,
    a note on an option (its pencil or `n`), the tabs (**next**, `h` `l`)
    and the Review change on the card at once, and nothing goes to omp until
    **submit**. Submit first checks the form as omp does (a required field,
    a number, a length…), and an error shows on its field and opens its tab.
    With no error the fields the card changed go as one record: the window
    reads omp's form, sends the events that bring the shown tab to the
    card's answers (picks first, then one opening: a text field, Other's
    input, a note), reads again, moves to the next tab, and presses omp's
    Submit (`Ask.converge`, `lib/actions.luau` `act_form`). omp's Submit is
    the last check: if it refuses, the card shows omp's form, which holds the
    card's answers and omp's errors, and the dock says why. Fields the card
    did not change keep what the pane holds. A form the transcript does not
    hold (or that reads otherwise than the pane shows) is answered in its
    pane. Proven against a real omp 18.20 in a sandbox (2026-11-14,
    `docs/research/ask-one-shot/`): a radio, a select, checks, a required
    text field, a multi-line field and a note on the picked option, all
    received; a run takes a few seconds, one read of the pane per step.

  Keys on the selected
  card: `⌃1` to `⌃8` answer (or check) that option, `⌥⏎` presses the button,
  `⇥` opens your own answer (or, while omp's field is open for a note, the
  note). Before each answer the window checks the agent's
  identity, reads the dialog in the pane again and sends only to the question
  the card showed; another question, a changed option or a closed dialog
  refuses, and the dock says why (`not answered: the question changed`). A
  second tap of a double tap that opened the card never answers: it jumps to
  the agent.
- **Sheets and forms:** sheets open over the roster; `esc` or a click outside closes them. The new-agent form expands inline.
  - *settings* (`,` or the sliders icon): a native glass side sheet on wide
    panes, or a bottom drawer at 60 columns or less or 22 rows or less.
    **General** holds the eight switches and the **Classifier model** and **Return key** choices
    (0.56.0). **Replies** holds the quick actions (0.91.0): first what a
    card shows in each state (each button with its key and chip; a tap on
    one edits its line), then one line per action (the button as it looks,
    what it sends, its states as pills, `↑` `↓` to move it, a trash), then
    **＋ Add an action**. The edited line holds the button as it will look,
    its text field and an ⓘ, the states as chips that toggle, what it sends
    and omp's notes on it (an unknown command, or one omp refuses while it
    works), and, for text, how it goes to a working agent: **now, as a
    steer** or **After its turn**. A command no omp knows warns once the
    feeds list the omps' extension, skill and prompt commands (`commands`,
    omp/FEED.md). A button text that another line has warns too. Two empty
    texts, or the trash, remove an action; **undo** in the page's first line
    puts it back, and **defaults** there puts back the default list. With
    the classifier off, a note says the phrase rules decide asks and offers,
    and a warning shows when no action shows on any turn. A project's logo moved to its page
    (0.76.0). Tabs keep the growing lists separate. The phone has one
    sideways-scrolling tab row; a short drawer scrolls the tabs with its rows.
    `1`/`2` choose a page, and `⇥`/`⇧⇥` move between pages.
    While editing a quick action, Tab switches between its button text and
    what it sends. Digits type into the active field.
    `↑↓` or `j/k` choose a row within the current page. Enter or Space
    toggles a switch, steps a choice or edits text. Only the choices take
    `←→` or `h/l`; switches do not change on those keys.
    A row at its default shows a quiet **(default)** line under its switch,
    under the chosen button of a choice, or under the model field; a changed
    row shows nothing. Backspace restores
    the selected row's default when no field is open.
    Switch clicks and keyboard changes save through the same shared settings
    path. **save** or Enter saves a field; Escape first cancels its edit,
    then closes the sheet. **Close** and a scrim click close it directly.
    Changing tabs saves an open field. A field left empty takes the other's
    text; two empty fields remove the reply button.
    Fields stay in the tree so a phone tap lands on the editor itself.
    The Mac sandbox checks focus and re-opening; the physical iPhone keyboard
    remains untested for these settings fields.
    An empty logo field restores the first letter. An unreadable or non-PNG
    file shows the letter and logs one warning.
    Settings persist across windows (`tern.kv`). The defaults are:

    | Setting | Default |
    | --- | --- |
    | Sound when an agent needs you | off |
    | stack idle above fleet in one column (a window 1100 px wide or less always does) | on |
    | list the agents of every Tern window (see **Several windows**) | off |
    | quiet carousel: other lanes show headers only while a card is open | off |
    | dismiss reports by themselves (experimental; see **Why an agent needs you**) | off |
    | Show areas (experimental) (`domain_focus`) | off |
    | mark what a reply asks (needs the classifier; see **What a reply asks, marked on it**) | on |
    | Classifier model: one of omp's roles, a model, or off (see **Why an agent needs you**) | `@smol` (omp's smol role) |
    | Return key | Auto |
    | Palette (the rail, the reason pill and the projects glyph): Signal, Multicolour or Mono | Signal |
    | Thumb: on a narrow screen, the side of the one row's lane toggle and of the lane rail (Right or Left) | Right |
    | Active card: how the card with the keys stands out (Ring or Spotlight) | Ring |

  - *keys* (`?` or `? keys` in the dock): the table below.
  - *restart* (`r`, the older omp care card, or a card's menu): see
    **omp versions and restart**. The confirm button starts selected.
  - *close* (the × of a working card, or `x` on one): ends the agent's
    program (`cx.agents:stop`, with no question from Tern), so a working
    agent's close goes through a sheet that names it; it starts on its
    confirm button, so `x` then `⏎` closes. Any other card's close asks
    nothing and waits 6 s for an undo (0.97.0, see the cards above); a
    background agent's close, a crew's card and the projects view keep the
    sheet. A held card is out of `j`/`k`'s order until its undo. A
    parked agent closes through `tern close` (see **Closing a parked pane**).
  - *interrupt* (`i` on a working card, or the stop in an open working card's
    empty reply field): stops the turn after its own
    confirmation, as omp's own interrupt does (the TSP `interrupt` action on
    omp's composer; the running tool is aborted, a queued steer goes back
    into omp's field). Before 0.34.0 it sent Ctrl-C (`cx.agents:interrupt`),
    which omp 18.16 takes as "Clear the field": the turn went on and what you
    had typed in omp was lost. An agent with no omp composer (Claude Code,
    Codex) still gets Ctrl-C. Close and interrupt check the agent's identity
    and state right before the call (a parked agent's close checks the list
    only: the window cannot read such a pane).
  - *new agent* (0.62.0, redrawn in 0.64.0, thumb-first in 0.77.0): the
    **＋ new agent** in the one row (on a narrow screen, **＋**) and
    `n` in agents open **1 where**. On a wide
    screen opening the form leaves the keyboard down; a tap on the search
    raises it (user, 2026-11-09: "first screen has a full width search box
    that i keep typing the prompt into (forgetting to select the project
    first)"). On a narrow screen the search is the one row's field and ＋
    lies over it, so ＋ raises the keyboard into it (0.85.0). Both steps
    fill the block and hide its header and roster. The form is one column
    (860 px wide, 1100 px in step 1, 680 px high at most, centred; the whole
    block on the phone) with no top row and no close button ("the close
    button is top-right, and the top row its in wastes space"): the way back
    is the round `←` at the bottom left in both steps, and `esc` still closes
    it on the Mac. The content sits above the foot row.
    **Step 1, where.** The projects, newest first (recent activity), each
    with the project's mark, name, agent lamps, needs-you count and age, and
    what it was last about: the title of the agent whose state changed last,
    else of the newest past session. Over 520 px the cards sit three across
    from the top left (two at 900 px or less; the user: "on desktop, single row
    per project wastes space. for that I prefer 2 or 3 columns"); at 520 px
    or less they are one list turned round (`column-reverse`), so the newest
    sits right above the pills and the search. The form scrolls that list to
    its foot 320 ms after it opens (a reveal during the 260 ms rise did not
    scroll it) and again when the window resizes. Right above the search are
    two dashed pills, **New project** and **Temp, no project**; each carries
    an invisible field, so a tap keeps or raises the phone's keyboard. The
    foot row is `←` (close) and the search pill ("Find a project"), which
    looks idle until a tap, or a key on the Mac, searches. Type to filter
    project names or paths; `↑↓←→` choose adjacent cards and `⏎` continues.
    CSS chooses columns per client, so all arrows move one card in list
    order (on the phone's turned-round list `↑` goes to a newer project,
    lower on the screen; only a Mac window at phone width has arrows). A
    filter starting with `/` or `~` that matches no project offers
    **start in &lt;path&gt;**, so a new folder needs no separate directory
    field. `esc` clears a nonempty filter, then closes.
    **A message typed into the search** (carry-over): text that matches no
    project name or folder and is not a `/` or `~` path is a message typed
    early. The list then shows every project, a line over the search says
    “…” is no project and that the pick takes the text along, and the pick (a
    tap, or an arrow then `⏎`) moves it into step 2's message (on a new line
    after what is there). `⏎` before any arrow shakes the line instead of
    guessing a project; the first arrow only puts the cursor on the newest.
    The text goes along into new project and temp too.
    **New project.** The search row becomes the name field (a folder-plus
    for the glass, a round next arrow in the pill, `←` back to the list, `esc`
    too). Above it are the folder the name makes and what the start does. A
    plain name goes under the **New projects folder** setting, else the first
    folder of `AGENT_RADAR_ROOTS`, else the home folder, `~` (a sandbox: its
    own folder under /tmp, always) as its slug (lower case, a dash for each run of other
    characters, none at either end); text starting with `/` or `~/` is that
    folder (`~` alone, `/`, `~name` and a last part of `.` or `..` name
    nothing). `⏎`, the keyboard's return or the arrow go to step 2, which
    shows the name (the folder's), a **new** tag and the folder; `←` there
    returns to the name as typed. An empty name shakes the folder line.
    **Temp, no project.** Straight to step 2 in `/tmp/omp-scratch/<MMDD-HHMMSS>-p<pane>-<n>`,
    headed **temp** and tagged **No project** (the user: "the session isn't saved
    there, just it's outputs"). No `git init`.
    **Step 2, what.** The project's tile and name head the details (to read;
    nothing there is a control), with its directory in mono and its needs-you
    count, then up to five running agents and three past sessions (side by
    side where there is room), above the composer. Open an agent instead, or
    resume a past session, to close the form. With the phone's keyboard up
    the details stay, scrolling on their own, and the composer keeps at most
    half the room; a drag that scrolls them, from a row, a heading or the
    empty room, keeps the keyboard up.
    `←` and the project's tile lead the composer's bar, where step 1's `←`
    is, and return to step 1. On an empty message, a fresh `⌫` also
    returns; repeats within 400 ms never do. Timing uses `tern.now()`,
    Tern's monotonic wall clock in milliseconds. A new project's bar also
    has a **git init** pill, on unless turned off (a tap, or `⌃⌥g`).
    The project plus, repo plus, `n` in projects and a card's **new agent in
    this project** skip step 1. The message follows the Return key setting
    and supports pasted images.
    The composer is one box: the message, then its own bar with back and the
    start options at the left and the round send button at the right (user,
    2026-11-07: "the send button must be in the composer box, no new line").
    The message grows with its text up to 55 % of the form (50 % when the
    window is short) and then scrolls inside itself with the caret in view
    (0.76.2; user, 2026-11-09: "all input boxes should autoscroll on new
    lines (the composer doesnt)"). On the phone the worktree and git init
    pills show their icons only, so back, the pills and the send button fit 390 px.
    A new project and a temp agent have **no worktree pill** (its key does
    nothing there, and the start never requests one even if a project's
    step 2 turned it on earlier in the same form): a temp folder has no git
    and a fresh `git init` repo has no commit, so omp's
    `worktree.onStart: create` cannot work.
    **Worktree** toggles an omp-managed linked worktree through a config overlay
    containing `worktree.onStart: create`; omp chooses its base directory.
    **Model** cycles `default`, then configured `slow`, `plan`, and `smol` roles
    from `omp config get modelRoles --json`. **Thinking** cycles `auto`, `off`,
    `low`, `medium`, `high`, `xhigh`, and `max`. Every form opens with worktree
    off, default model and auto thinking; it remembers nothing per project.
    Default sends no model flag. A chosen role sends its model ID without the
    thinking suffix; auto preserves that suffix as `--thinking`, while an
    explicit thinking choice wins. Model roles refresh on the Mac only.
    Tap each option to change it, or use omp's own chords (user, 2026-11-07:
    "the shortcuts should be same as omp for role/effort"): the window reads
    omp's `~/.omp/agent/keybindings.yml` (or `.json`) with the model roles and
    takes `app.model.cycleForward`, `app.model.cycleBackward` and
    `app.thinking.cycle` from it, over omp's defaults `⌃p`, `⌃P` and `⇧⇥`. The
    dock shows the chord the file sets. Tern hands Option and a letter to a
    plugin as the letter's Option character (`π`) without the Option flag, so
    an `alt+<letter>` chord also matches that character (US layout).
    `⌃⌥w` toggles the worktree (omp has no chord for it). In step 1 `⌃⌥n`
    starts a new project and `⌃⌥t` a temp agent (no editor takes ⌃⌥ chords);
    `⌃⌥g` toggles a new project's `git init`.
    `Tab` alone stays reserved in both steps. `esc` closes the form from
    step 2 and from the list; in the name field it goes back to the list.
    The editor keeps `main.app.new.body.prompt.editor` in step 1 (the
    search, or the new project's name) and step 2 (the message); the
    closed form is an empty panel. Project cards, the two pills, the name's
    arrow and the options carry invisible fields so a tap keeps the phone
    keyboard open; the two `←` are plain buttons, so a tap on one drops the
    keyboard (the next tap on the search raises it again).
    Closing returns focus to the roster, so the next tap opens it again.
    The form keeps its slide-out (`C.TIME.leave_ms`), including after a start.
    While pending the send glyph breathes; failure keeps the project and message
    and says `could not start: <why>` after an x-circle that shakes once.
    The start keeps the roster in view
    (0.22.2; the user: "keep roster in view"): omp opens in the directory in a new
    tab of the session you are in, without moving your focus, and gets the
    prompt at once through `cx.agents:ask` (Tern holds it until omp can take
    it); then the window moves the tab into the project's session (the one with
    most agents in that directory) without switching your view, and with none
    it stays in the current session. The form closes and the new card drops in
    where it lands (no notice). (Tern's `cx.agents:start` also takes a prompt, but Tern shows its
    new tab.) A typed path may start with `~/` (your home folder); it must be a
    full path to a folder that exists, else nothing starts, and the form and
    one error toast say why (`not a full path: …`, `no such directory: …`):
    Tern would open the tab in your home folder instead. If omp refuses the
    prompt, its tab is closed again. The phone shows the same form; agents
    still run on the Mac.
    **A new project's or a temp agent's folder** is made by the window half
    before omp opens (`lib/new_folder.luau`; the start's payload carries
    `make = { git }`): `tern.fs.mkdir` makes it and its parents, then, for a
    new project with **git init** on, `git init -q` runs there (a process,
    so the start's ack is `making` until it ends; the end wakes the
    roster's actions, which open omp; the process has 15 s). The start is
    refused, with the form's own `could not start: …` line and one toast, and
    the message kept, when the folder exists and holds anything but a `.git`
    (an earlier try of this form that failed after `git init` can be started
    again), when it cannot be made, or when `git init` fails or times out;
    omp is never opened for it. While a process runs the start stays tied to
    its record and its ack (0.77.0 review): once the block no longer holds
    the record (a roster reload drops it, and the restored sheet may send
    again) the start fails with `the roster dropped this start (it reloaded)
    while it waited; nothing was opened` and opens no omp; a finished start
    keeps its ack and replays it until the block consumes it, so a lost
    write does not turn a running agent into a failure; and a new folder has
    no project session, so its agent goes back to the session the start came
    from if you switched sessions while git ran. The phone's window half runs
    nothing; its start reaches the Mac's through the outbox as every start
    does, and the verb also refuses on iOS.
    In a sandbox (`AGENT_RADAR_FIXTURE=1`) a new project's root is
    `/tmp/agent-radar-fixture-projects` (`AGENT_RADAR_FIXTURE_NEW_ROOT`
    overrides). Before anything is made a shell resolves the real place of the
    folder (`pwd -P` of its deepest existing part, links followed, a dangling
    link refused) and the start proceeds only when it lies under the
    resolved new-project root or `/tmp/omp-scratch`, and each resolved root
    itself lies under the real `/tmp` (a root that is a link out of `/tmp`
    is not trusted); the fixture's make-folder
    verb also still refuses a path outside `/tmp/`. So a link in `/tmp` to a
    real folder leads nowhere, and no sandbox run makes a folder in a real
    root; the fixture's agents still start on stubs.
- **Responsive** (CSS `@media` for the window; 0.101.2): the widths below are
  the window's. A roster beside another pane also takes the 1100 px and 900
  px layouts when its pane is that narrow, so in a 1728 px window split with
  a shell (835 px each) it shows the two stacks: the roster puts its pane's
  width classes on its roots (`pw-1100`, `pw-900`; `lib/contracts.luau`
  `pane_class`), and a generated copy of each 1100 and 900 px `@media` block
  follows it under those classes (`tools/pane_css.py`). The phone's layouts
  (640 px, 520 px, 500 px high) follow the window alone, at once:
  - 1280 px and up: a column per lane; the needs you lane is 1.5 times wider
    (3 : 2 : 2 : 2), except when all clear. The *stack idle above fleet* setting
    (0.38.0, on by default since 0.39.2; user, 2026-11-04: "the option to
    double-stack idle and fleet in a single column") puts idle above fleet in
    one column as wide as working. Wherever idle sits above fleet, fleet is
    as tall as its content, at most half the column, and idle takes the rest.
  - 1101 to 1279 px: with all four lanes shown, idle sits above fleet in one
    column, as with the setting; four columns there left each narrow lane
    under 270 px (titles in three lines, the context card one word a line).
    With a lane gone, the other three keep a column each.
    While a card stays open, desktop columns retain lanes that become empty.
    Moving between cards keeps this hold. Dismissing or snoozing a card and
    closing an agent release it, even when another card opens. Folding the
    open card, leaving agents, changing the stack setting, resizing, or
    applying a filter also releases it.
    Counts and arrivals still update, and a card that arrives in an all-clear
    needs you lane widens it; the hold has no inactivity timer.
    At 160 terminal columns or more (about 1300 px at the default font),
    the empty working lane stays even with no card open. Narrow and short
    layouts retain their existing empty-lane behavior.
  - 641 to 1100 px: two stacks, needs you above working and idle above fleet,
    each lane scrolling on its own. A gone lane leaves its stack to the other
    lane, and a stack with both gone leaves the window to the other one. A
    stack that holds only the all-clear panel stays 220 px wide. With only
    two lanes shown, each is a column of equal width.
  - 640 px or less: one lane at a time, chosen with the one row's lane toggle
    at the roster's foot, which takes the header's place (see [Phone](#phone)).
  - 520 px or less (the phone): see [Phone](#phone). The project cards go
    from three columns (each card in the shortest) to two at 1100 px and to
    one at 640 px, back in their own order.
  - 500 px high or less (a phone on its side, or any short window) and wider
    than 520 px: one lane at a time, chosen with the one row's lane toggle,
    in two columns; see [Phone](#phone). At 520 px or less the phone layout
    stays, as for a portrait iPhone with its keyboard up.

  The page never scrolls; each lane body is its lane's vertical scroller, and
  an open card's text box scrolls inside it. Tern shows a scrollbar only
  while the pointer is over its box, so a lane whose cards go on below fades
  them out at its bottom edge, and the thumb is drawn in a text colour that
  reads on a lane and on a card. In the agents view the open card always
  sits 67 px below the lane's top (38 px in the idle lane), under the header
  of the card before it, or at the very top for the lane's first card (the
  carousel, see **Motion** above); the cursor and `⇥` scroll their target
  into view.
- **omp versions and restart:** an omp agent keeps the omp it started with,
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
  or `/usr/bin` (kv `omp_bin` overrides it). See [Limits](#limits) for what a
  restart does not keep.
- **Parked agents:** omp agents of this machine in no tab, still running (⌃⇧↓
  parks a pane; closing a tab or a session can also leave its agents so). They
  show in the fleet lane with a dashed ring; `b` or the arrow at the end of the
  row (**Bring back**) moves one into the current session as a new tab and
  focuses it. `x` or the row's right-click menu (**Close the agent**) closes
  one (with its undo time, 0.97.0), also one that bring back cannot reach.
- **Agents Tern stops drawing** (0.35.0; user, 2026-11-04: "can you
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
- **Agents in the background** (0.36.0; user, 2026-11-04: "I think I ought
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
- **Several windows** (0.40.0; user, 2026-11-04: "its probably worth building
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
- **SketchyBar item and global hotkey:** see
  [The bar item and the hotkey](#the-bar-item-and-the-hotkey). The export is
  always on.
- **Errors:** if reading the agents fails, one error toast says
  `Agent Radar refresh failed` with the cause under it, when the failure
  starts. The retries every three seconds stay silent until a read works again, and a
  later failure toasts again. Only one window toasts when several run it (a
  claim in `tern.kv`, as for the sound). The roster shows nothing
  about it (no banner, no status in the header) and keeps the last good lanes;
  a list that stays stale for 30 s turns the roster's actions off, and a try
  says `Not updating, try again later` in the notice.
- **A stopped window half:** Tern drops a plugin's window half whose load runs
  past its 500 ms limit (a busy Mac), and loads it again only at the next
  reload of the plugin. On 2026-11-02 that stopped Agent Radar's list for 2.5
  minutes (10:22:10 to 10:24:44): every send said `not updating`, and the bar
  and the toasts stopped. The roster now reloads Agent Radar after 150 s
  without a fresh list or summary beat, with 10 s of continuous observation.
  A sleep restarts that watch. A hook pause, including a load pause, holds
  recovery until its published end plus 30 s. The toast says
  `Agent Radar stopped updating` / `Reloading it`. Recovery permits three
  attempts per stale spell, with 10-minute gaps (`revive_v1`, `Model.revive_next`).

### Roster keys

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



### Right-click menus

A right-click on an agent's card (every lane, and the card opened in place in
the projects view), on an agent's line in the projects view, on a project card
and on a past session's line opens a menu (0.25.0, Tern 0.9.9 `actions.menu`).
Since 0.27.0 a menu holds only what a click or a tap on the card, line or card
header does not already do (user, 2026-11-02: "I don't want menu items for
functions that are already easily accessible in the UI"): jump, reply, dismiss,
bring back, interrupt, resume, the plus, the older button, the restart pill and
folding are all one click, so they have no entry. A choice sends the same
action a click sends; its value names that card, project or session, never the
cursor's selection. Tern adds its own **Copy** at the end of every menu (the
text of the node you clicked).

The text fields have no plugin menu around them (0.37.1): Tern opens the
innermost menu, so a card's menu on the card itself took the place of the
field's own menu (**Paste**) on a right-click and on a touch and hold (user,
2026-11-04: "When I long press on iOS in the field I get this broken copy
pop-up no paste option?"). The menu sits on each part of the card or project
card that holds no field: the header, the text, the context line, the quick
replies. Checked in a Tern 0.9.11 sandbox with a held touch: the reply
field, a dialog's own answer, the plus line and a card opened in place
opened Tern's field menu with **Paste**; the header, the text and the quick
replies opened the agent's menu.

| Where | Entries |
| --- | --- |
| An agent's card or line | new agent in this project (the agents view only: the projects view's plus is on the card's header), review the restart (an idle agent on an older omp), copy the path, open a terminal here, open its folder in the git block, show its folder in the Files pane (0.100.5), copy the last message (when the agent has one), then for an omp at its prompt or working hand off the context, compact the context and this session on default / smol / slow (0.88.0; **Slash commands** above), then close the agent (red; its confirmation sheet) on a needs-you card and a parked agent's row only: the other cards have a × |
| A project card (its header and the space between its lines) | copy the path, open a terminal here, open in the git block, dismiss all that need you (two or more agents in its needs-you lane) |
| A past session's line | copy the session file's path, copy the path, then copy the resume command and open a terminal here |

A menu that would hold only its header is not attached (a working agent with no
folder; the unknown project with fewer than two agents that need you).

- **Open a terminal here** opens a shell tab in the agent's, project's or
  session's folder (`cx.layout:new_tab({ cwd })`, by the window half as the
  `terminal` action). The focus moves to the new tab; no notice says so. A folder that is gone gives an error toast.
- **Open in the git block** shows the project's folder in Tern's git block,
  as a tap on the card's git facts does; the menu entry also works while the
  git chip is off or the repo is clean, when the header has no facts.
- **Show its folder in the Files pane** (0.100.5) shows Tern's own Files pane,
  the file tree, with the agent's folder: the agent's pane comes forward and
  takes the focus, then the pane shows, and it lists the focused block's
  folder. This works outside a repository, where the git block entry refuses.
  A root you pinned in the Files pane stays pinned (Tern's own rule: unpinned,
  it follows the focused block); an agent of another window has no pane here,
  and the roster says `no Files pane: no pane … in this window`. The Files
  pane is Tern's own surface, so it shows only on a Mac or Linux/Windows
  desktop window, not on the phone, which runs no window half.
- **Dismiss all that need you** runs the ✓ of each needs-you card of the
  project (the agents leave the queue until their state changes; the panes
  stay open).
- **Copy the last message** copies the whole message when the roster can read
  it (an idle agent's transcript, or the full text an open card asked for),
  else the list's own copy, which is cut at 600 characters, and the dock says
  `Message copied (shortened)` (the one copy notice left: a cut message changes what a paste gives).
- **Copy the resume command** copies `cd -- <folder> && omp --resume <file>`,
  quoted for a POSIX shell (the command the resume tab runs). A live agent has
  no entry: the roster does not hold its session file.

Every label is this plugin's own text. An agent's, a project's or a session's
name appears only in the menu's dim header (the first line, 40 characters at
most), which Tern draws as plain text. No entry shows a key cap: the letter
verbs of the keys have none to show, since Tern draws a menu outside the
plugin's stylesheet and writes a letter in capitals. The copy entries put text
on the clipboard and pop one check over the row the menu came from (no
notice; the menu entry carries the row as `<row>|<text>`, `lib/fx.luau`). On a touch screen a **touch and hold** opens the same
menu, and the hold does not also tap what is under it (Tern 0.9.9; proven in a
sandbox with Tern's simulated touch, on a card and on a project card's header,
not yet checked on the iPhone). The iPhone now runs Tern 0.9.12.

## What it is for

Agent Radar exists to spend your attention well. Many agents work for you at
once, and a turn ends when an agent stops and waits for you. Each minute of
your attention should go to an agent that waits for something only you can
give, and each switch to an agent should cost you as little as possible.

**The need, measured.** A study of the user's own sessions (2026-11-08) covered
1,397 turns from August to November 2026, in the 128 sessions active since
2026-10-01, and three models (GLM 5.3, DeepSeek 4.1 Flash and GPT-6.1) rated
400 of them:

- When a turn ended, a median of 4 other agents already waited for the user
  (p75 8, at most 13). The count includes only the turns in the study, so the
  real number is higher.
- In the 400 turns the agents made 1,038 requests of the user. He answered 31 %
  of them, and 57 % of his replies started something new.
- 77 % of the requests did not block the agent, and 26 % were steps that the
  agent could have done itself.

So most turns can wait, and the few that cannot are hard to find among the
rest. Agent Radar works toward four goals:

| Goal | What Agent Radar does now | What the study measured |
| --- | --- | --- |
| Fewer interruptions | A turn that asks for nothing can leave the queue: you dismiss it with `d`, or the classifier moves a report out by itself (**dismiss reports by themselves**, experimental, 0.70.0, off by default; see **Why an agent needs you**). | 18 % of the turns asked for nothing. Asked "does the agent ask anything?" about each whole turn, the judge of 0.70.0 (omp's judge model, Jev 1.14) would have moved 16 % of the turns out (P below 0.1), none that blocked. |
| The right order | The queue puts the agent whose cache runs out soonest first; where the cache does not decide, the reason on the card does, and a classified request to do something or to wait weighs as an offer (see **The queue**). | 75 % of the requests that blocked were decisions, information from the user, or sign-ins; these kinds were 43 % of all requests. A full ordering by the kind of request is not built: only decide, tell and sign in rank above do and wait. |
| A cheaper switch | The card shows the reason and the sentence that asks, and takes a reply or a dialog answer, so you can answer from the card without opening the pane. | The user answered 49 % of the decisions and 15 to 24 % of the changes, checks and commands asked of him. Showing the kind of request on the card is not built. |
| Fewer requests at the source | The feature is not built. The plan is to count, for each project, the steps that agents ask of you but could do themselves, as input for the agents' rules. | 52 % of the changes, checks and commands were such steps. The models agreed only moderately on which ones, so the count is not reliable yet. |

**Reading the kind of request.** The judge that 0.70.0 shipped (one fixed
choice about the whole turn) reads a turn well enough to find a report, but
not to name what the turn asks: 55 % of the turns with
requests asked for more than one kind of thing, mostly optional next steps, so
many turns have no single main request. A model that copies out each request
and names its kind in the same call agreed with the other two models at
0.72 to 0.79 (Cohen's kappa, the agreement beyond chance, averaged over the kinds),
against 0.44 for the judge alone. GLM 5.3 (median 1.9 s and about $0.003 a
turn at list price) gave the same results run after run; GLM 5.3 Flash costs
a seventh as much but varied more. That call is the classifier of 0.71.0 (see
**Why an agent needs you**).
A permission and a choice count as one kind, a decision: the models
cannot tell the two apart reliably.

**Limits of the study.**

- "Is the agent blocked?" is a weak question: each model agreed with the other
  two at a kappa of only 0.45 to 0.84. The kind of request is the better signal
  for the order.
- The numbers show where the user's attention went before these features. They do
  not show that Agent Radar shortens the waits. That needs the time from a
  blocking turn to his first look at the agent, measured before and after.

## The prompt cache

Each agent gets one of four cache states. They need a clock (when the cache was
last used) and a lifetime (how long it lives after that).

| State | Means | Colour |
| --- | --- | --- |
| warm | The cache lives, with more than a quarter of its lifetime left | amber in the bar; on a card, the plain cache line |
| expiring | The last quarter of its lifetime: `deadline - now <= lifetime / 4` | red, with the minutes left |
| cold | The deadline passed, or something since the last request dropped the cache (a compaction, or a switch to another model) | grey in the bar; a card has no cache line |
| unknown | The clock or the lifetime cannot be told | as warm in the bar, never red; a card has no cache line |

**The lifetime.** In this order, and the shorter one when unsure:

1. *Measured.* omp's transcript says how long the cache it wrote lives
   (`usage.cttl`: `ephemeral1h` is 3600 s, `ephemeral5m` is 300 s; both in one turn
   take the shorter). The newest measurement for the agent's provider wins; it
   outranks every rule. This is what separates `claude-opus-5-5` (one hour in omp)
   from `claude-opus-5` (five minutes).
2. *A sourced rule* for the provider and model, ported from
   [Collie](https://github.com/AltanS/collie) (see [Credits](#credits)), with
   the page, quote and date each was read (`cache.luau`, `cache.RULES`):

   | Provider | Lifetime | Source | Confidence |
   | --- | --- | --- | --- |
   | Anthropic | 5 min | Anthropic prompt caching docs: "By default, the cache has a 5-minute lifetime." (read 2026-08-24) | documented |
   | OpenAI, GPT-5.6 and later (`gpt-5.6-sol`, `gpt-6-astra`, …) | 30 min | OpenAI prompt caching guide (read 2026-08-24) | documented |
   | OpenAI, earlier models or a name that does not parse | 5 min, the low end of "5 to 10 minutes" | same page | documented |
   | Google | 3 min, the low end of "3-5 minutes" | OpenRouter's restatement (read 2026-08-24) | reported |

   OpenRouter is a gateway: the vendor in the model id (`openai/gpt-5.6-sol`)
   picks the rule. The dates are Collie's reading dates and were not re-read here.
3. *Unknown.* A provider no rule covers (Muse, Command Code, xAI, …) has no
   lifetime unless the transcript measured one; its agent is `unknown`.

**The clock.** For an omp agent, the start of its last request that used the
cache (`message.timestamp` of the last assistant turn that read or wrote cache
tokens; Anthropic counts the lifetime from the start of the request). A compaction
or a switch to a different model after that turn marks the cache cold at once:
in 118 compactions in a sample of omp transcripts, 110 were followed by a cold
turn; model switches, 7 of 10. Other changes (thinking level, mode) are not
counted: they were followed by a cold turn in 18% of cases or fewer. For an agent
that is not omp there is no transcript here, so only the rule for its `model`
applies, counted from when the agent stopped or began to wait (an estimate, a
little generous by the length of the last answer); a model no rule covers is
`unknown`.

**Which transcript.**

- *Exact:* Tern itself says which session file an omp agent writes
  (`tern inspect --json`, `omp_session_file`). That is the link.
- *By directory:* when Tern names none for an omp agent, Agent Radar takes the
  newest transcript of the agent's directory (the folder omp names after it under
  `~/.omp/agent/sessions`), but only for an agent that is alone in its directory.
  Two omp agents in one directory that Tern cannot tell apart are *ambiguous*, and
  their cache is `unknown`: it would be a guess. The newest file can also belong
  to an omp that is not in Tern; that failure is not detected. omp's folder naming
  for the system's temporary folder is not followed, so an agent there stays
  `unknown`.
- A transcript is trusted only when it was read at least a second after the agent
  changed state, so the entry that ended the turn is in it. Until then the agent
  is `unknown` (amber).

## The widget

![The widget bar: Plugin segments, then the queue widget as a ring and as text](docs/widget.png)

Tern 0.9.17's widget bar can show `agent-radar/queue` ("Agent Radar: needs
you", `lib/widget.luau`). Place it with palette › **Edit widgets…**; a fresh
Tern has no widget bar until you place a widget. The status segments above
are unchanged, so each window can show the segments, the widget or both.

- **Text:** `4 need you · W3 dialog · 4m`: the queue's length, its head (the
  title's tag, else the clipped title) with the card's reason word, and the
  minutes left of the head's warm prompt cache (left out when the cache is
  cold or unknown). `· 2 failed` counts failed turns behind the head; a head
  whose own turn failed says `failed` as its reason. `All clear` when nothing
  needs you.
- **Styles:** `ring` (the default) and `text`. The ring is the head's warm
  cache life left: full just after its last request, empty when cold or
  unknown.
- **Tones:** `error` while any queued turn failed, else `warn` while anything
  needs you (a cache in its last quarter is in the queue, so it is warn too),
  `muted` when clear. `widget.css` fills the ring in the tone's colour (Tern
  fills plugin rings from `--wg-fill`, which only built-in widgets set).
- **Tooltip:** two columns: the head, its cache and where the lifetime comes
  from, the queue order, up to 6 queued agents with reason and cache, the
  working and idle counts, and what a click does.
- **Click:** `plugin.agent-radar.attention-head` (the head agent); with the
  queue empty, `plugin.agent-radar.open`.

It counts this window's agents, as the segments do, and redraws with each
poll (every 3 s). `bash tools/shots.sh widget` takes `docs/widget.png` from
the fixture. Not proven: the Edit widgets flow itself (the sandbox places the
widget with `tern-sandbox --widgets`), real agents (only the fixture fed it),
and the iPhone, whose shell draws no widget bar.

## Shown areas and Focus

Settings › General has **Show areas (experimental)** (`domain_focus`), off by default.
With it on, Radar shows areas: follow Focus, all, or choose.
The projects-folder rule stands alone: `"projects_folder": false` removes an area from new-project
places, `+ Folder` targets and repos roots, with either switch value.
When no area gives a projects folder, both the new-project step and the repos layer
use the older roots, as they do with an empty areas file.

Radar and `agent-areas` share the areas file at
`${XDG_CONFIG_HOME:-~/.config}/agent-areas/areas.json`; its lock is that path plus `.lock`.
The focus file is `${XDG_STATE_HOME:-~/.local/state}/agent-areas/focus.json`.
Both use `areas`. The areas file calls restricted definitions `restricted`;
each area uses `allow` and `deny`, and top-level deny definitions use `deny`.
An area's first path is its projects folder unless `projects_folder` is false.
The old paths and keys have no aliases. The obsolete `neutral` key has no meaning.
Use `agent-areas which --json` to inspect an area's membership and rules.
Radar never writes the focus file or changes Apple's Focus.


The decisions for brief 2b1a also live in `lib/focus.luau`:

1. Each real or fixture poll reads the focus file immediately before `agents = list`.
   No safe point separates the snapshot from that assignment.
   Actions during a yielded poll also see that matching pair.
   `WModel.build` carries `focus` on the list and `areas` on each agent row.
   Other publishes and exports reuse that snapshot, including pane-focus changes and dismissals.
   The switch-off call order stays unchanged.
   An off poll clears the snapshot before it commits its agents.
   The keys appear with the first poll after the switch goes on, within one poll.
   Until that poll, exports and lists carry no area or Focus data.
2. Each window reads for itself. Normally the values can differ for one
   3-second poll. An areas-file change can add its 1.5-second cache interval.
   Paused or sleeping windows have no finite bound.
   The lease holder writes its snapshot; merged agents keep their window's areas.
3. The host needs no Focus data. It writes a stale export without a `focus` key.
   Its repos roots need only the independent `projects_folder: false` rule.
4. The window computes `D.which` only with the switch on.
   Its cache uses the cwd and the main-checkout anchor from `project_of`.
   An areas-file change clears the cache. Quiet polls and renders call no `D.which`.
   Polls compare the cached file text without serializing the areas file.
   Remote agents have no areas: areas file paths name folders on this Mac.
5. Live schema 2 adds `focus: {mode: string|null, view: [names]|null}`.
   A null view means everything. Each queue row adds `areas: [names]`,
   deepest first, with `[]` for no match.
   Off and `live: false` add no keys. The keys control writes, not a timer.
   The existing minute heartbeat stays; neither external reader changes.

Tests enable `radar.settings({domain_focus = true})` and inject file IO at the
poll boundary. The sandbox uses fixture-only `AGENT_RADAR_DOMAIN_FOCUS=1`
and `AGENT_RADAR_FIXTURE_EXPORT=1`, temp `XDG_CONFIG_HOME` and `XDG_STATE_HOME`,
and a `sketchybar` stub first on `PATH`. `prototype/focus/run` supplies the
manual focus-file command. Radar itself never writes that file.

### Area controls decisions (brief 2b2c)

The matching note lives in [`lib/focus_ui.luau`](lib/focus_ui.luau).

1. Unmapped Focus names and direct names with no known area show everything.
   At rest the scope is absent. Open search shows the Focus badge and name,
   or the direct area names with a neutral badge, a muted `warn` and no count.
   The "Follow Focus" option repeats that mark; all area rows show.
   Only `info` explains the reason.
2. The phone scope drops its name when the hidden-needs count shows.
   The badge keeps the identity without squeezing the field.
   The bottom sheet uses `calc(100% - 12px)` above the foot row.
   Its bounded list scrolls in portrait, landscape and keyboard-height panes.
   It has no keyboard notes. Controls and scroll gaps use keyboard-persisting
   fields; the final queued frame returns focus to the find field.
   Phone-shell checks cover taps, text arrival, scrolling and close/reopen.
   The physical iPhone must still prove its keyboard and touch behaviour.
3. The panel keeps its 18px radius and uses the fully opaque popup token.
   The modal token belongs to Tern's layer, not the roster region.
   Card text must not show through its rows, even with window glass.
4. Sheets and project pages keep priority. The open panel owns its keys
   before search. Tab opens it only from search, never from a card or reply.
   Plain `e` switches "all"/"Follow Focus" at rest and in the panel; in search it types.
   Panel arrows, space, Return, Escape and Tab never reach a card or editor.
   Other text closes the panel and edits search, as prototype `D.key` does.
   Native selection replacements follow the same rule: space activates,
   `e` toggles "all"/"Follow Focus", and other text closes the panel before it edits find.
   Native events from other fields cannot change a field behind the panel.

The controls own only panel open/cursor/info state in `ui`.
The roster owns every override transition, including "choose" initialization.

The panel adds `focus-choose` to 2b2b's roster actions because design D's
arrows pass through "all". "all" remembers the previous set in `focus_override`.
"choose" restores that set, including an empty set; without one, it selects
every area in the areas file. "No area" is not a choice: its agents show in every view. A Focus change or a change
to the focus file's areas, "Follow Focus", switch off or reload clears both the override and its memory.

### First use without an areas file or focus file

1. Turn on **Show areas (experimental)** in settings › General.
   With no areas file or focus file, every agent stays visible.
   The scope stays absent until you open find.
2. Open find, then tap its **"all"** scope or press Tab.
   The panel has **"all"**, **"choose"**, `info` and **Edit mapping**.
   It has no area rows. A dim **No area** row appears if agents or
   projects exist. Its tap switches "all" and "Follow Focus".
3. Open settings › Areas and save your first change.
   Areas writes the areas file with your areas. Returning to the panel now
   shows those area rows. With "choose" you pick this roster's areas by hand.
   No named Focus appears until a focus file supplies one; brief 2b3
   adds its writer. Radar never changes the Mac's Focus.
4. Open the projects view (`2`). Area names label the groups that have
   cards, beside them on wide panes and above them on narrow panes.
   Unmatched cards appear under **No area**.
5. To restore the flat projects view while still showing selected areas, change
   `Projects.GROUP_BY_AREA = true` to `Projects.GROUP_BY_AREA = false`
   in `lib/v_projects.luau`.
   This removes the groups, headers, separators and gutter, restores the
   flat order and repos card, and keeps the area filtering and controls.

On the phone the panel spans the block above the foot row. Its rows,
options, info, footer, scrim and gaps keep the find field active.
The list scrolls when the keyboard or landscape height leaves less room.
Only a physical iPhone can prove its software keyboard, native selection,
touch timing, safe areas and performance; the sandbox checks layout and
event dispatch with the phone shell.

### Shown areas in a roster (brief 2b2b)

The matching design note lives in [`lib/focus_view.luau`](lib/focus_view.luau).

1. **Each roster owns its override.** `roster.focus_override` holds nil for
   "Follow Focus", `{all = true}`, or `{areas = {...}}` for "choose".
   Its Mac and phone views share that record; other rosters do not.
   A reload rebuilds the records and returns to "Follow Focus".
   The override lives only in memory, never in `ui`, kv or a file.
   `Search.refresh` resolves `roster.focus_view` before any projection.
   Every roster consumer uses this value; "all" returns `roster.list` itself.
2. **The focus file's identity ends an override.** A changed `mode`,
   including none, or a changed direct `areas` list returns to "Follow Focus".
   Direct names retain file order and unknown names for this comparison.
   Areas file mapping changes do not end "choose" while the person edits the matrix.
   Metadata and looks do not end it. "Follow Focus" ends it explicitly.
   Switching off clears the override and counts; switching on starts at "Follow Focus".
3. **A area toggle starts from the view shown.** From plain "all", it starts
   with every areas file area and then applies the toggle.
   "choose" does not list “no area”: its agents stay in every view (0.122.1).
   An empty "choose" set shows only them; it must not bring every agent back.
4. **The roster counts its own raw list.** With `all_windows`, this is the
   merged list, with one agent per pane. Each hidden need counts once,
   under its first out-of-view area in areas file order. No-area items are never hidden.
   The rows add up to the total. Engagement does not change these counts.
   The export's `elsewhere` still counts the lease holder's own hidden needs
   under the file's view.
5. **A file that names no known area shows everything.** The resolved roster view
   keeps `how` (`unmapped`, or `domains`), the file record and unknown names.
   This data lets the later panel distinguish the two cases.
   Poll metadata must retain direct names; the resolved file view cannot
   distinguish two lists that name only unknown areas.

Roster navigation uses the roster's view. Window jumps and the outside head
chord keep the file's view. No jump changes an override.
The scope and areas panel call `focus-follow`, `focus-all`,
`focus-area=<name>`, `focus-toggle-all` and `focus-choose`.
They preserve the engaged editor and never write the focus file.
`roster.focus_counts` holds `hidden`, `need`, `hidden_agents`, `needs_agents`,
ordered `areas` rows and `no_area`. Each row holds its project tiles,
agent count, need count, hidden count, hidden need count and `once_need`.
Only `once_need` adds across rows; membership counts can overlap.
The view context carries these counts and the resolved view for the panel.
It also carries `focus_others`: "all" needs raw area rows to rebuild other-window
totals without changing `roster.list` or the window's published summary.

Fixture tests cover "Follow Focus", "all" and "choose" on every roster surface, two rosters,
override lifetime, raw identity, file-write counters, merged counts and engaged input.
Window-entry tests keep "all" active in a roster while they check the export,
widget, lease, chrome, notices, sound calls and outside jumps.
No physical iPhone, live focus writer, real sound output or runtime timing is
proved by these tests. Brief 2b2b added no controls, styles or window-half code.

### Area visibility decisions (brief 2b1b)

The header of [`lib/focus.luau`](lib/focus.luau) contains the full
80-row consumer table. Its line references name commit `66887ce`; each row
also names its function. The table covers both halves and the external readers.

1. **One match rule.** `Contracts.in_view` matches every item when the view
   is nil, otherwise any shared area. Items with no areas, including remote
   agents, match every view (0.122.1; before, a limited view hid them). Rosters keep their raw list and
   derive a list of agents in the shown areas before search. Every drawn list, count, notice,
   queue and jump takes the view; agent accounting keeps the raw list.
   Areas for places, background agents, past folders and repo cards use
   caches keyed by areas file text and folder anchors, never a render lookup.
   The Areas editor keeps the raw project set for its counts,
   pattern checks and agent prompt, so shown areas cannot change areas-file writes.
2. **The lease counts the visible queue.** `n` counts needs in view;
   `listed` still counts all agents in the window's own sessions.
   The existing `merged_at`/`merged_until` fence and raw merged transport stay.
   The fence gates shared-roster reads, not lease takeover.
3. **Search accepts the view.** `Search.refresh` resolves `roster.focus_view`
   before it projects the list, past sessions and layers.
   Outside rosters, consumers reuse `F.current`.
4. **Hiding areas preserves state.** Selection stays in `ui.cursor`;
   drafts stay in `ui.drafts`; form choices stay in `roster.forms`,
   `ui.checks` and `ui.answers`; close records stay in `roster.close_undo`;
   open cards stay in `ui.open`, `open_in_projects` and `folded`;
   first-tap state stays in `roster.tap`, `ui.editing` and `answer_input`.
   An engaged editor, form or agent sheet stays drawn outside the view until
   the person leaves it. Its keys continue to reach the same target.
   After escape, send, close or a tap elsewhere, Radar hides it.
   Other hidden targets keep their state without drawing.
   The previous view draws these records again.
   Search still closes a card that search excludes.
   Confirmed close timers and accepted actions continue on raw state.
5. **A returning need makes no toast or sound.** Claims and transition
   comparisons stay raw. Only a new transition in view can make a notice.
   A hidden transition is claimed, so it never produces a notice on return.
   The lanes and export show the need instead.

An enabled live export adds top-level `elsewhere: N` to schema 2.
It counts only the lease holder's own hidden agents that need the person,
not hidden agents in every window or background session. `radar.queue_key`
includes that count. Off and stale exports add no key; neither reader changes.

### Areas and Focus structure decisions (brief 2b2a)

The matching note lives in [`lib/focus_ui.luau`](lib/focus_ui.luau).

1. **Roster-owned looks.** The matrix and badges read `list.focus.known` and
   `list.focus.looks`, never a file during render. Before the first enabled
   poll, Focus names from the areas file show neutral compass badges. The next list adds
   the looks. `known_present` distinguishes an empty modes array from no array.
2. **Columns in source order.** First come the focus file's Focus names, then its current
   Focus if missing, then Focus names from the areas file in first-appearance order. An areas-file
   name absent from a present modes array has a dim fallback badge and alert
   mark. Only `info` explains the mark. No array means no stale-name mark.
3. **Empty states.** Without a focus file, use Focus names from the areas file. Without
   Focus names, keep area rows with no columns, one short status line and
   `info`. Without an areas file, use the Areas page's pending-file state. Pending seed
   areas do not become real areas file rows.
4. **The moon exception to C13.** Apple's Do Not Disturb identity stays inside
   a filled tinted badge. Radar's snooze stays a bare outline moon. Compare
   the pair in one sandbox shot; a Focus badge never means snooze.
5. **One group per card.** Use the first matching area in the areas file in
   `roster.focus_view`, or all areas when its `areas` field is nil. Past-only project
   cards use their folders. Each group lists its own repos after its project
   cards. Unmatched cards belong to “no area”. Empty groups have no header.
   An engaged out-of-view card remains drawn until it releases the keyboard.

The General row turns the feature on. Off means no page 4, scope, panel,
badge or area header; `4` does nothing. Groups use the roster's resolved view.

**CSS budget before implementation:** 228,471 loaded bytes; the gate is
253,952 bytes. Brief 2b2b reserves **12,171 stripped bytes**: prototype
`b.css:11-65,93-120` (6,204), `c.css:2-45,101-125` (5,340) and
`d.css:1-24` (627), measured with `tools/css-strip` from tern-plugin-kit.
This conservative envelope includes C's unused menu and shared settings
selectors. This brief can add at most **13,310 bytes**. Every existing
stylesheet stays in `plugin.toml`.

The finished structure loads **235,317 bytes**: **6,846** more than the baseline.
It leaves **18,635 bytes** under the gate: the full **12,171-byte** reserve for
2b2b plus **6,464 bytes** for other changes.

Settings › Focus writes only the chosen area's `modes` through the areas file
writer. Hand-owned areas files remain read only. Settings › Areas explains a
pattern area that stays for its other keys behind `info`. Its reason uses
`editors.agent-radar["pattern-kept:<area>"]`; rename moves it, remove clears
it, undo restores it, and a projects folder change or matching pattern clears it.

## The bar item and the hotkey

One window (the one that holds a lease in `tern.kv`; the others stay quiet)
always writes
`${XDG_STATE_HOME:-~/.local/state}/agent-radar/attention.json` (kv `export_dir`
overrides it), schema 2:

```json
{"schema":2,"live":true,"at":1760500000,
 "queue":[{"pane":123,"project":"agent-radar","title":"Fix the cache drain","state":"expiring","deadline":1760500060,"ttl":300,"since":1760499900,"seen":false},
          {"pane":124,"project":"web","title":null,"state":"cold","deadline":1760499000,"ttl":300,"since":1760498000,"seen":true}],
 "active":124}
```

`queue` lists every agent that needs you, in queue order; the first entry is
the head. It is empty when nothing needs you. `title` is the session title, null
when the agent's name only repeats its project or program. `deadline` and `ttl`
are null while the lifetime is unknown. `seen` is true once you have seen the
agent since it began to wait or finished its turn: a window has its pane
focused, or had it focused since then, and Tern's own alert for it is gone.
Tern keeps that alert on a turn that ended behind another app, even in the
focused pane, until you look; a file without `seen` reads as not seen.
`active` is the pane of the queued agent you are on (the focused pane of the
window that writes the file), null when that pane is not in the queue. The
file is replaced atomically, followed by
`sketchybar --trigger agent_radar_changed`, when an agent joins or leaves the
queue, its title, state or deadline changes, you see it, or `active` changes,
and at least once a minute as a heartbeat: readers compute colours from
`deadline`, and treat a file whose `at` is over 3 minutes old as stale (its
window stopped polling). A change of `active` is written the moment the focus
moves (a jump, or Tern's `focus` event), not at the next poll. When no window
is left the host half writes `"live":false` so the bar hides.

- **SketchyBar item** (`sketchybar/items/agent_radar.sh` and
  `sketchybar/plugins/agent_radar.sh`): one pill left of the notch
  (`position=q`, the left-of-notch slot of the fork this was built on; use
  `left` or `right` on stock SketchyBar). From the notch outwards: one marker
  per agent in the queue, the head hard against the notch, then `+n` for the
  agents left out, then a name. A marker is a vertical line that
  **drains** with the remaining fraction of its agent's lifetime: amber while
  the cache is warm or unknown, red in the last quarter. A cold agent is a grey
  dot. A marker you have seen is dimmed (the line at 35 % opacity, the dot at
  50 %), so the agents you have not seen yet stand out; it keeps its place in
  the queue. At most 6 lines and 3 dots show; the gaps between markers are equal.
  The marker of the agent you are on has a 1-point white outline.
  The name follows the outline while Tern is the front app: it names the agent
  you are on, so moving between agents renames the pill at once. In another app,
  or on a pane that is not in the queue, it names the head, which is where
  Hyper+A goes from another app. It is the project, cut to 16 characters, or the
  session title when another agent that is not cold needs you in the same
  project. The named agent's minutes left follow its name in the last quarter of
  its lifetime; a cold named agent greys the name. It hides only when the queue
  is empty or the file is stale or missing; it does not hide while Tern is the
  front app. A click does what the hotkey does. Copy both scripts next to your
  other items and plugins, source the item script from `sketchybarrc`, and have
  `jq` installed. The item uses `updates=on`, because a hidden `when_shown` item
  never runs again. It tells showy-quota to re-plan its notch layout
  (`showy_quota_layout`) only when the pill appears, disappears or changes
  width; a new name can change the width.

  **Redraw cost.** Each marker is its own small window. The script runs on
  `agent_radar_changed`, on wake, on `front_app_switched` (the name depends on
  the front app; other runs ask `lsappinfo`), and on a timer that it sets
  itself: each run sets `update_freq` to the seconds until the next change you
  can see (a line losing a whole point, a cache turning red or cold, the named
  agent's minutes, the file going stale), and to 0 while the pill is hidden. A
  warm 1-hour cache wakes it every 4 minutes; a queue of cold or unknown agents
  only on the writer's heartbeat. Each run sets every marker in one `sketchybar`
  call. Heights are whole points and the minutes have a fixed width, so a run
  redraws at most a few 3-point lines without a new layout. Only an agent that
  joins or leaves the queue, or a new name, moves the other items.
- **Hotkey** (`hammerspoon/agent_radar.lua`): Hyper+a (⌃⌥⌘a) in every app.
  Outside Tern, if the file says the queue is empty or stale, it does nothing.
  Otherwise it brings Tern forward and sends ⌃⌥⌘j, which Agent Radar binds to
  `attention-head`: the head of the queue. Inside Tern it sends ⌥⌘j, Agent
  Radar's own `next-attention` key, so pressing it again cycles. `hammerspoon://agent-radar` does what the hotkey does (the
  bar item's click uses it). Put the folder on `package.path` and call
  `require("agent_radar").start()` from `~/.hammerspoon/init.lua`. The chords sit
  in one `M.config` table at the top. The hotkey and kanata layer ignore Tern
  sandbox processes, even when a sandbox is frontmost. They check each pid's
  command line once with `ps`; `--control /tmp/tern-sandbox/` marks a sandbox.
  An unreadable command line also excludes that process from hotkey targets.
- **kanata agent layer** (optional): hold `a` and press a right-hand key.
  Each key sends a kanata `push-msg`; the Hammerspoon module is a client of
  kanata's TCP server (`127.0.0.1:5829`, `M.config.kanata_port`), brings Tern
  forward and posts the chord above. It connects again every 5 seconds after
  kanata restarts.

  | Key | Message | Command |
  | --- | --- | --- |
  | `p` `o` `i` `u` `y` | `agent:marker:1` … `5` | Marker 1 to 5, right to left as on the bar |
  | `j` / `k` | `agent:next` / `agent:prev` | Next (what Hyper+a does) / previous in the queue |
  | `h` | `agent:back` | The agent you were on before |
  | `n` | `agent:dismiss` | Dismiss this agent, go to the next |
  | `m` | `agent:roster` | The roster |

### Hammerspoon writes the focus file

The same module can report the Mac's Focus name, known Focus names and their looks.
It never changes the Mac's Focus or writes the areas file.
Radar still reads only the agent-areas files.

Set `radar.config.focus` before `radar.start()`:

| Value | Behaviour |
| --- | --- |
| `"auto"` (default) | Follow the fresh, live export's `focus` key. The export is always on; **Show areas (experimental)** must be on. |
| `true` | Read macOS without waiting for the export's `focus` key. |
| `false` | Do not read macOS, start focus watchers or timers, or write the focus file. Use this with another writer. |

The original kanata reconnect timer still runs with `false`.
With `"auto"` and the row off, only the export watcher and gate timer remain.
The watcher waits if the export folder does not exist.
The timer checks every five seconds and starts the watcher when the folder appears.
It can open the gate from `attention.json` without a watcher event.
Neither reads a macOS file while the gate is closed.
Once per start, a missing export folder prints:

```text
Focus: waiting for the export folder; checking every 5 seconds
```

The closed line follows it. The timer keeps running while the folder is absent.

**Missing-folder decision (brief 3b).** Hammerspoon's
[`new`, lines 122–153](https://github.com/Hammerspoon/hammerspoon/blob/b03d628f792eb88188962643c32a490f1174c10d/extensions/pathwatcher/libpathwatcher.m#L122-L153)
returns a watcher object without an existence check or a check of `FSEventStreamCreate`.
Its [`start`, lines 165–175](https://github.com/Hammerspoon/hammerspoon/blob/b03d628f792eb88188962643c32a490f1174c10d/extensions/pathwatcher/libpathwatcher.m#L165-L175)
returns that object and ignores `FSEventStreamStart`'s result.
Neither wrapper turns a missing path into a Lua error or `nil`.
This does not prove that the native stream watches a missing folder.
Apple's [`FSEventStreamCreate` documentation](https://developer.apple.com/documentation/coreservices/1443980-fseventstreamcreate)
and SDK `FSEvents.h:747–775` describe directory roots and allow a `NULL` result.
[`FSEventStreamStart`](https://developer.apple.com/documentation/coreservices/1448000-fseventstreamstart),
SDK lines 1263–1282, can return false and recommends a scan fallback.
Neither specifies event delivery for a root that does not yet exist.
Apple's [guide, “Handling Events”](https://developer.apple.com/library/archive/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html)
requires a rescan when a watched root disappears; `WatchRoot` is not a promise about a missing initial root.
A native FSEvents probe on this Mac, using only a temporary folder and Hammerspoon's flags,
returned a non-NULL stream and true from Start with the folder absent and present.
It did not test event delivery or run Hammerspoon.
The hook therefore waits before constructing the watcher and keeps the gate timer independent of events.
The lifecycle fake returns a watcher from both calls, as Hammerspoon does.
Its missing-folder case creates the folder and export without delivering any event.

If Radar uses a custom export folder, set `AGENT_RADAR_STATE` for Hammerspoon
to that folder too.

The module stays self-contained: load it with `require("agent_radar")` with its
folder on `package.path`, or with `loadfile` on its full path. The path depends
on how Tern got the plugin:

| Install | `agent_radar.lua` is at |
| --- | --- |
| `tern plugin install SRC` | `<tern plugin dir>/agent-radar/hammerspoon/agent_radar.lua`; on macOS `tern plugin dir` is `~/Library/Application Support/Tern/plugins` |
| `tern plugin link DIR` | `DIR/hammerspoon/agent_radar.lua` |
| `tools/tern-release` (the author's release tool) | `~/.local/share/tern-plugins/agent-radar/current/hammerspoon/agent_radar.lua` |

For example, in `~/.hammerspoon/init.lua` after `tern plugin install`:

```lua
local home = assert(os.getenv("HOME"))
local file = home .. "/Library/Application Support/Tern/plugins/agent-radar/hammerspoon/agent_radar.lua"
local radar = assert(loadfile(file))()
radar.config.focus = "auto"
radar.start()
```

Hammerspoon reads the file when it loads its config: after a new install of
the plugin, reload Hammerspoon (`open -g hammerspoon://reload`, or its menu).
The installed path was checked on 2026-11-15 with `tern plugin install` into a
scratch Tern config folder.

Hammerspoon needs **Full Disk Access** to read
`~/Library/DoNotDisturb/DB/Assertions.json` and `ModeConfigurations.json`.
The module checks permission only with an open gate.
Its three console lines, each printed once per state change, are:

```text
Focus: gate closed
Focus: gate open; macOS files readable
Focus: gate open; macOS files unreadable; check Hammerspoon Full Disk Access
```

Readable files can still contain unusable data.
A separate `Focus: cannot name the Focus; ...` line identifies the failing file,
invalid JSON, missing store, unknown identifier, missing identifier or missing name.
Each reason prints once until the reason changes or a good read resets it.
The hook retries once after 0.5 seconds before it accepts a source failure.
It then clears a named file only when `by` is `agent-radar-hammerspoon`.
Radar follows that clear as **all**.
If another tool owns the file, that file and Radar's view stay unchanged.
When the source list is unavailable, the clear keeps the file's known Focus names and looks.

The file is `${XDG_STATE_HOME:-$HOME/.local/state}/agent-areas/focus.json`.
The hook creates missing parent folders, writes a temporary file beside it,
and renames the temporary file over it.
It writes only when the source Focus, list or look changes.
A reload first compares the existing file, ignoring `at` and `by`.
After that, another writer's value stays until macOS changes.
A source failure keeps the last good observation.
Recovery restores only a file this hook cleared and still owns.
This includes a failed first look after a reload.
A closed gate leaves the file untouched.

#### Use another tool

Set the Hammerspoon hook to `false` before using another writer.
These commands use the agent-areas primitive:

```sh
agent-areas focus mode Work --by my-hook
agent-areas focus mode --clear
```

A tool can also write this format:

```json
{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":1794450000,"by":"my-hook"}
```

`mode` is the exact Focus name, or `null` or absent for no Focus.
`modes` lists known names; `looks` maps names to optional `symbol` and `tint` strings.
`at` is Unix seconds; `by` identifies the writer.
A writer of `mode` must omit `areas`.
If it cannot supply `modes` or `looks`, it keeps those values from the existing file.
Every writer uses a temporary file in the same folder and a rename.
There is no lock: the last writer wins.

#### For the user: check the released hook

These are manual checks, not steps the test suite performs.
With no setup, **Show areas (experimental)** is off and every agent stays visible.
Radar creates neither an areas file nor a focus file just by loading.
Before turning on the two switches below, open settings › Areas.
Add your projects folder in **add an area: ~/… or /…**, then press Return.
Radar creates `~/.config/agent-areas/areas.json`; the first folder is the area's projects folder.
After the hook supplies Focus names, settings › Focus maps each Focus to the areas you want to show.


1. After the release, reload Hammerspoon with **Show areas (experimental)** off.
   The console should show `Focus: gate closed`.
   If the export folder does not exist, the waiting line above appears first.
   Hyper+A, the URL and the kanata layer should work as before.
   Turn on **Show areas (experimental)** in General.
   Expect the readable or unreadable line above.
   Normally the export takes one three-second poll and the watcher reacts in about one second.
   Without watcher delivery, allow five seconds after the export changes, plus 0.5 seconds for a failed-read retry.
3. If the line says unreadable, give Hammerspoon Full Disk Access in System Settings.
   Reload Hammerspoon.
   Confirm the readable line before continuing.
4. Turn a Focus on with the Mac's own controls.
   Check `focus.json` for its exact name, the sorted names, their looks,
   a current Unix `at`, and `"by":"agent-radar-hammerspoon"`.
   The file must have no `areas`.
   Expect about one second after the Mac changes its files, or 60 seconds through the safety timer.
   A failed read adds 0.5 seconds.
5. Open Radar's find field.
   Within its next normal three-second poll, find should show the Focus and its badge.
   With mappings, Radar should show the areas that list the Focus.
   Without a mapping, the Focus shows everything.
   Turn the Focus off and confirm **all** with no Focus name.
6. Repeat the on/off check from the iPhone with Apple's Focus sharing on.
   Count the delay only after the change reaches the Mac; this hook cannot bound Apple's sync.
7. Let a schedule turn a Focus on.
   Repeat with a place or automation if you use one.
   Confirm that the Mac writes an assertion and that the hook reports the same name.
   The hook deliberately does not guess activation from configured triggers.
8. Turn **Show areas (experimental)** off.
   Expect the closed line after the export changes: normally about one second, at most five seconds through the gate check.
   No further macOS read or focus write should occur.
   If the export stops without an off event, the gate closes within five seconds after `at` becomes 180 seconds old.
   To stop even the gate timer and export watcher, set `radar.config.focus = false` before `radar.start()` and reload Hammerspoon.
   The jump bindings still work. The areas file and focus file stay on disk.

These delays assume an awake Mac and a running event loop.
Allow about four seconds from a delivered Mac file change to Radar's next poll,
or about 64 seconds with the safety timer and a failed-read retry.
Sleep, app suspension, disk faults and device sync have no finite bound.

**Not proved on the user's devices:** manual and synced assertions, scheduled,
place-based or automated activation, and precedence with two assertions.
The actual `hs.json.decode` representation of both files, a permission prompt,
Full Disk Access for Hammerspoon, and delivery of native watcher events also
need the manual checks above.
Tests use hand-written documents and fake native APIs; they never read the real DB.

#### Focus hook decisions (brief 2b3)

The matching note is in `hammerspoon/agent_radar.lua`.

1. **Source.** Read `Assertions.json` at
   `data[1].storeAssertionRecords[*].assertionDetails.assertionDetailsModeIdentifier`.
   Map identifiers through `ModeConfigurations.json` at
   `data[1].modeConfigurations[id].mode.name`.
   The greatest numeric `assertionStartDateTimestamp` wins.
   Missing dates sort last; ties keep array order.
   This is our deterministic policy, not a proved Apple precedence rule.
   [Automators post 8](https://talk.automators.fm/t/get-current-focus-mode-via-script/12423/8)
   and [its author's script](https://gist.github.com/drewkerr/0f2b61ce34e2b9e3ce0ec6a92ab05c18)
   infer scheduled focus from clock ranges.
   They do not check weekdays, manual overrides, location, or actual activation.
   Therefore the hook does not infer a mode from `triggers`.
   [macos-focus's source](https://github.com/eugenehp/macos-focus/blob/main/src/macos/database.rs)
   documents numeric Apple-epoch start dates and scheduled assertions.
   It does not establish precedence for two records.
   Manual changes, iPhone sync, schedules, places, automations and overlapping
   assertions still need checks on the user's devices.
2. **Changes.** Watch `~/Library/DoNotDisturb/DB/` and read/compare every 60 seconds
   while the gate is open.
   [Hammerspoon's watcher](https://www.hammerspoon.org/docs/hs.pathwatcher.html)
   [currently requests 0.4-second latency](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/pathwatcher/libpathwatcher.m).
   Expect about one second after a delivered event, or a 60-second fallback.
   One failed read adds a 0.5-second retry.
   While nothing changes, the safety timer reads two files per minute and writes nothing.
   Device sync, sleep and a busy event loop have no finite bound.
3. **Gate.** `"auto"` requires schema 2, `live == true`, a table `focus`, and a
   numeric `at` no older than `stale_after` (180 seconds).
   Watch the export's folder and read `attention.json` every five seconds.
   Check it again before every source read and retry.
   After the export changes, opening or closing takes event delivery or at most
   five seconds through the safety check.
   Staleness closes within five seconds after the 180-second limit.
   Radar first needs to publish its switch change (normally one three-second poll).
   A closed gate keeps no macOS watcher, source timer or retry, reads no macOS file,
   and writes nothing. The export watcher and gate timer read only `attention.json`.
   `false` starts neither; `true` ignores the export.
4. **Permission.** Print each of the three console states above only when it changes.
   A separate line names a parse/shape error, an unknown identifier or a missing name.
   When the hook cannot name the mode, it clears only its own named focus file, once.
   If it cannot read the list, it keeps the file's modes and looks.
   Radar then shows All. Another writer's file stays unchanged.
5. **Tests.** Pure functions and the whole module run under Luau with fake
   `hs`, `io`, `os` and an injected JSON decoder.
   `tests/run.sh` also parses the final source in real Lua 5.4 through
   `uv run --no-project --with lupa python` (`lupa.lua54`).
   Missing `uv` or lupa fails loudly.
   The module stays one file and uses syntax common to Lua 5.4 and Luau.
6. **Other versions and partial writes.** Every wrong type counts as absent,
   including nested values. A failed source read gets one retry after 0.5 seconds.
   Nothing clears before that retry; intervening events cannot shorten the delay.
   Mode names sort lexically. Duplicate names use the lowest configuration
   identifier's look. The module escapes JSON itself and passes UTF-8 through.

## Install

Needs Tern 0.9.7 or later on macOS or Linux (the classifier passes its request on
the `stdin` option of `tern.process.run`, added in 0.9.7);
the window half also runs on Windows (without the cache state). The omp
versions and the restart use `tern process`, `tern wait --until idle=MS` and
`tern send`, tried with Tern 0.9.6 on macOS. The plugin has a window half and,
since 0.5.0, a host half that runs in the session daemon. Its only network
use is the classifier (0.71.0): the agent's visible text of a finished turn
(at most 20,000 characters) and the prompt that began it go to the provider of
the model in the **Classifier model** setting (see [Limits](#limits)). omp
needs a credential for that model: the default is omp's `@smol` role, so
`omp` must be logged in to the provider of the model your omp gives that role;
the same holds for any other role or model you choose.
Without a credential, with no `omp` on the PATH of Tern's daemon, or with the
setting `off`, phrase rules run locally.

Version 0.49 targets the generated Tern 0.9.12 API, including bounded file
reads. The runtime probes below used 0.9.12. Older releases have not been
retested with the file store and feed reader.

The stylesheets since 0.83.8 use `:has()` (Tern 0.9.14) for a project name
beside its git facts, the lane rail's place and gutter, the wake tick and the
reply field's send, stop and clear padding. An older Tern drops a rule it
cannot parse, so there the rail loses its anchor and a reply's text can run
under its send or clear button. The 0.9.14 sandbox proved `:has()` in a plugin
sheet; these selectors and a physical iPhone were not checked.

On Tern 0.9.9 or later, use 0.18.6 or later. Tern 0.9.9 draws every plugin
button as one of its own chips (centred, 28px high, no wrap, with a ring and
rounded corners), and an older version's card headers and lane headers then
collapse into one centred line. `base.css` takes that look back off, so the
roster's buttons stay borderless on both the Mac and the iPhone. The iPhone
now runs Tern 0.9.12 and draws the chip too.

1. Add the plugin from the `release` branch. It holds each release with its
   styles stripped of comments and indents (Tern refuses a plugin whose styles
   total more than 256 KiB, and the commented styles on `main` are about
   287 KB), without `docs/` and `tests/`:

   ```sh
   git clone --depth 1 -b release https://github.com/OrgMentem/simul.git ~/.local/share/agent-radar-release
   tern plugin install ~/.local/share/agent-radar-release
   # later, to take a new version:
   git -C ~/.local/share/agent-radar-release pull
   tern plugin install ~/.local/share/agent-radar-release --force
   ```

   Each release commit has a tag, `v<version>`; `git clone -b v0.123.2 …`
   pins one. Installing reloads Tern's plugins at once. `tern plugin list`
   should show `agent-radar … Agent Radar … ready`.

   `tern plugin link` and `tern plugin install` on a checkout of `main` fail
   with `is not a plugin: styles are larger than 256 KiB`. To work on the
   plugin, build a stripped copy: `tools/tern-release` (in tern-plugin-kit)
   does, and `tools/publish-release [RELEASE_DIR] [--push]` then commits that
   copy to `release` after it installs and lists as ready in a scratch Tern.
2. Turn the status bar on if it is off: palette › **Toggle status bar** (the
   `status_bar` command). The counts show once an agent is open.
3. Optional: change the keys in Tern's `settings.json`. User keybinds win over
   the plugin's:

   ```json
   {
     "keybinds": {
       "cmd+shift+;": "plugin.agent-radar.next-attention",
       "cmd+shift+'": "plugin.agent-radar.back",
       "cmd+shift+i": "plugin.agent-radar.next-idle",
       "cmd+alt+j": "unbind"
     }
   }
   ```

   The action names are `plugin.agent-radar.open`, `.settings`,
   `.next-attention`, `.attention-head`, `.next-waiting`, `.next-idle`,
   `.back`, `.restart-outdated` and `.restart-agent`. If your keymap preset
   already uses ⌥⌘j, ⌃⌥⌘j or ⌥⌘J, Tern leaves the
   plugin's key out (a `plugin bind left out` line in the log); the palette
   commands still work, so bind them as above.
4. Optional: the bar item and the hotkey, as above.
5. Optional: follow the Mac's Focus (macOS only). Each Focus then shows only
   the areas that you choose for it; agents in no area always show.
   1. Install [Hammerspoon](https://www.hammerspoon.org) and load Radar's
      module from `~/.hammerspoon/init.lua`, as in
      [Hammerspoon writes the focus file](#hammerspoon-writes-the-focus-file)
      (the path for each install form is there).
   2. In System Settings › Privacy & Security › Full Disk Access, turn on
      Hammerspoon. Without it the module cannot read which Focus is on.
   3. In Radar's settings › General, turn on **Show areas (experimental)**.
      The module writes the focus file only while it is on.
   4. Reload Hammerspoon. Its console should print
      `Focus: gate open; macOS files readable`, and
      `~/.local/state/agent-areas/focus.json` should list your Focus names.
   5. In settings › Areas, make your areas: a name and its folders.
   6. In settings › Focus, tick the areas that each Focus shows. A Focus with
      no ticks shows everything.
   7. Turn on a Focus and open find: the scope shows the Focus badge and name.

   On Linux or Windows, or without Hammerspoon, any program can write the
   focus file instead, for example
   `{"version": 1, "mode": "Work"}` in
   `${XDG_STATE_HOME:-~/.local/state}/agent-areas/focus.json`
   (see [Shown areas and Focus](#shown-areas-and-focus)); Radar follows it
   the same way. Radar draws Tern's nearest icon and colour for each Focus,
   not Apple's own icon.

To remove it: `tern plugin unlink agent-radar` for a linked copy, or
`tern plugin remove agent-radar` for an installed one. Its saved times, claims
and settings stay in Tern's `plugin-data/agent-radar` folder until you delete
it.

## Changes in 0.131.4

An answer picked on a marked request replaces omp's guess in the reply field
(user, 2026-11-16: "it adds the text to the input field along with the
guess. rather, it should replace the guess"). Before, the guess stayed under
the answer's line. Your own typed text still stays. The tray also no longer
reads the guess as your answers.

## Changes in 0.131.3

Buttons that run an omp command use omp's lowercase word too (user,
2026-11-16): the default quick actions **retry** (`/retry`) and **hand off**
(`/handoff`), and the fleet lane's **hand off** on a full context. Saved quick
actions keep the text you gave them.

## Changes in 0.131.2

- **The reply field's send button shows its arrow again.** 0.131.0 wrote the
  glyph's icon name as "Send", which Tern does not know, so the button drew
  empty (user, 2026-11-16: "the send/stop icon has disappeared from the
  button"). The stop glyph of a send that stops the turn first was unaffected.
- **Classifier states and omp's terms are lowercase again** (user,
  2026-11-16: "classifier states were best lowercase too. and \"steer\" and
  other omp commands"): the reason pill (asks, offers, blocked, not drawn…), the
  request groups (decide, tell, sign in, do, wait), the quick-action states in
  settings › Replies (asks, choice, any turn…), the steer and btw chips and tag,
  and the delivery modes (steer, after the turn, interrupt and send). Buttons
  that run a command, such as Retry and Hand off, keep sentence case.

## Changes in 0.131.1

The settings marker reads **(default)** again, in lowercase (user, 2026-11-16:
"\"(Default)\" looks wrong, keep it lowercase (default)"). It is a quiet
parenthetical note under a control, not a label, so kit C9 leaves it lowercase.

## Changes in 0.131.0

User, 2026-11-16: "sentence case across all plugins".

Every label, button, chip, hint and toast now follows kit C9 sentence case.
The change includes settings, keys, menus, areas, projects and the new-agent form.
The settings marker read **(Default)** (0.131.1 puts it back in lowercase).
Source strings provide the case; text styles no longer force capitals or add caps spacing.
Acronyms, proper names, paths, ids, model names and user or agent text keep their case.
Saved quick-action labels stay unchanged; new defaults use sentence case.
Key caps stay unchanged, and key-led hints keep their verbs lowercase.
Run `bash tools/shots.sh case` for the five-size fixture proof.


## Changes in 0.128.0

- **A reply's marks answer by what each request asks** (user, 2026-11-15:
  "some of the questions are not yes/no"; design A of the askopts
  prototype). Every decision took yes, no, your call or write; in 100 real
  turns, 31 of 75 decisions were a pick between options or an open
  question. The classifier now also gives a pick's `options` (each option
  the agent names, its own label first), the one it `recommended`, and the
  answer `several` for "which of these". A pick's pop-out shows its
  options, a star on the recommended one; "which of these" shows toggles
  and writes `smol, vision`; a check takes looks good or problem; an open
  decision write first; a yes-or-no question yes, no or write. Write stays
  on every decision. See **What a reply asks, marked on it**.
- **A single pick's options lead the quick row** and send their own words
  at once (`★ 1`, `2`, `3` on a phone). When the agent recommends one,
  **you decide** and **advise me** leave the row, and `⌃1`–`⌃4` follow the
  row as drawn. A tap drawn for another pick sends nothing.
- **Marked replies keep their lists.** A list under a line of its own
  ("**Your decision:**" then "1. …") keeps its items and their numbers,
  which the options refer to, and a quote that is a whole bold run stays
  bold (it showed `**` before). A quote over a line break keeps its block
  one line, so it stays marked.
- **The classifier prompt changed** (`Contracts.CLASSIFY`: the schema's
  `answer`, `options` and `recommended`; two rules: one entry for a request
  asked again, and every limit an option has kept in its words). Measured
  2026-11-15 with GLM 5.3 on 100 turns of the user's sessions, two runs of the
  new prompt against three of the old: whether a turn asks anything agreed
  on 96–99 turns between the prompts (94–97 between runs of the old one);
  whether it needs you on 82–88 (86–88). Requests fell from 147–151 to
  138–140, mostly a request asked twice now counted once. Each pick with
  two or more options came back with them (25 and 24); 9 of 11 starred
  options read right in one run, and the 2 wrong ones were a "which of
  these" with no recommendation and a fallback ("if you miss, the
  alternative is …"). The limit rule did not hold every time: "the Chrome
  clones" lost the agent's "only the three superseded versions". The
  prompt costs 6 % more input tokens (2,318 against 2,178 a turn).
- **Fixture scenario `askshape`**: eight agents with real requests of every
  shape (`AGENT_RADAR_FIXTURE_SCENARIO=askshape`).

## Changes in 0.127.0

- **The export is always on.** The setting **write attention.json for the
  SketchyBar item and the hotkey** is gone: one window always writes
  `attention.json` (the lease holder, as before), so the bar item and the
  Hammerspoon hotkey work with no setup step. A stored `export` value is
  ignored, and the next settings write drops it. The file is written only
  when the queue changes, plus the one-a-minute heartbeat, so an install
  without SketchyBar or Hammerspoon only gains the file in
  `~/.local/state/agent-radar`. To stop the Hammerspoon side, disable its
  module or set `radar.config.focus = false`.

## Changes in 0.126.1

- **A key that empties the reply field keeps omp's guess out; `⇥` puts it
  back.** `⌘⌫` over the pre-filled guess, or `⌫` of its last character,
  emptied the field, and the next draw filled it with the same guess again
  (user, 2026-11-15: "i can't use mac cmd + backspace to delete the line.
  and if i backspace the last character, it reappears"). Now any edit drops
  the guess as the **×** does. The empty field shows it as its placeholder,
  and `⇥` puts it back as the guess, as omp's composer takes its ghost text
  ("tern itself uses tab to add the hint to the input box"); the dock shows
  `⇥` then. The phone keeps the pre-filled guess and its **×**. Your own text
  in the field passes the guess over the same way: emptied, the field offers
  it and does not fill. A new guess still fills an empty field.
- Checked in a fixture sandbox (1728 × 1050): `⌘⌫` left LEDGER's field empty
  over several draws with the guess as its placeholder and the `⇥` hint in
  the dock, and `⇥` brought the dashed guess back; in Tern's phone shell
  (390 × 844) the **×** left the placeholder guess. Seven new checks in
  `tests/reply.test.luau`. Not checked on the iPhone.

## Changes in 0.126.0

- **The classifier model is any omp role or model; the default is `@smol`.**
  Agent Radar names no model of its own any more (user, 2026-11-15: "the user
  can set a specific model of their own choosing, or a model role. default is
  set to @smol"). Settings › General › **classifier model** is one field that
  shows the choice and the model the role names, with **off** beside it
  (design B of the classifier-model prototype). A tap or `⏎` opens a filter
  over every omp role (`omp config get modelRoles`, as the window reads it)
  and omp's model catalogue; `↑` `↓` choose, `⏎` or a tap picks, `esc`
  stops. What you type is a row of its own, for a model the catalogue does not
  list. `←` `→` on the row turn the classifier off and back; `⌫` resets it to
  `@smol`. A model stored before stays as it is.
- **The catalogue.** Radar does not read omp's own cache,
  `~/.omp/agent/models.db`: it keys each provider's list by omp version and
  policy (149 rows and 16,457 models on the user's Mac, most of them old versions
  or providers without credentials), and only omp knows which rows count. It
  runs `omp models --json` instead (2,315 chat models, about 800 KB, 1.2 s;
  omp reads that cache), in the background when the settings sheet opens, at
  most once in 10 minutes, and keeps only each model's id, name and a
  lowercase search text in memory. Measured in a sandbox with the real omp:
  29.5 ms to read the 815 KB into rows in the block; a filter is one pass,
  0.1 to 2 ms over the 2,315 rows (`luau` CLI, Apple M-series). The
  list shows 8 models at most, a part of the id that starts with the first
  word first.

  ![The classifier model row with its list open on "sonnet"](docs/settings-classifier-model.png)
- `tools/shots.sh settings` names its sandbox after the checkout
  (`set-<folder>`), as the other steps do, so two worktrees no longer drive
  one window.
- What was not checked: the iPhone's own keyboard (the phone preset of a Mac
  sandbox raised the field and filtered with a tap), and a catalogue read that
  fails (the row then says so and takes a typed model).

## Changes in 0.125.2

- **A closed card's arrival banner goes.** A card closed while its banner
  showed (its undo time running) kept the banner, and a tap on the banner
  took the close back. Now the arrival treats a card folded on its way out
  (a close waiting for its undo, a dismissal, a send waiting for its ack) as
  out of the lane: its landing and banner go and do not come back after an
  undo, and a banner on such a card's header moves to the next card still in
  the lane.
- Checked in a fixture sandbox (Tern's phone shell, 390 × 844, `landing`):
  PIXEL's banner on LEDGER's header went when PIXEL was closed (no
  `.ar-ld-ban` or `.ar-ld-hit` left); 0.125.1 kept it. Four new checks in
  `tests/arrival.test.luau` fail on 0.125.1. Not checked on the iPhone.

## Changes in 0.125.1

- **A card that comes into an emptied needs-you lane opens.** Closing or
  answering the lane's last card left no card open, and a card that came in
  later showed shut, with the accent of the selection, while its banner sat
  at the lane's foot (user, 2026-11-15: "when i close the last needs you
  card, no card is active. then a new card arrives in the lane but its not
  easy to select"). Now it opens, as a close opens the next card. Several at
  once: the queue head opens. Only with the lane on screen, no card open and
  nothing typed or open over it; a lane that still holds a card (`esc`
  folded the open one) keeps every card shut. The tap guard still keeps the
  card out until 1 s after the last tap or key.
- Checked in a fixture sandbox (Tern's phone shell, 390 × 844, `landing`
  with PIXEL moved from 2 s to 22 s in the sandbox copy): after the four
  waiting cards were closed, ATLAS came in at 12 s and opened (708 px, above
  the bar); 0.125.0 showed it shut with the banner at the foot.
  `Arrival.first`; tests in `tests/arrival.test.luau`. Not checked on the
  iPhone or with a real omp.

## Changes in 0.125.0

- **The status line shows `needs you` and `working` only.** The idle count
  and its setting, **show the idle count in the status line**, are gone
  (user, 2026-11-15: "just keep needs you and working"). The two segments
  still show while any agent is open, idle ones included. A stored
  `show_idle` value is ignored.

## Changes in 0.124.0

- **No toast for a wait or a finished turn.** The settings **toast when an
  agent waits for input** and **toast when an agent finishes or fails a
  turn** are gone, and so are their toasts. Tern announces an agent you are
  not looking at itself (its banner, the mark on the tab and its Needs-you
  bell), and since 0.83.8 Agent Radar did not toast an agent Tern had alerted.
  The roster's arrival banner (0.99.0) shows each card that comes into the
  needs-you lane. The one case only a toast covered was an agent in a pane you
  could see but had not focused. A stored `toast_waiting` or `toast_finished`
  value is ignored, and the next settings write drops it.
- **Sound when an agent needs you** is unchanged: it still plays for a wait
  or a finished turn that Tern did not alert, in one window.
- **The cache line is always the card's top edge.** The **Cache line**
  setting is gone, and so is its `Under the title` place (a line under the
  title row with the time left). `Top edge`, the user's choice, is now the only
  place, on needs-you, crew and warm idle cards. A stored `cache_line` value
  is ignored. The styles for the old place are gone from `cards.css`,
  `lanes.css` and `carousel.css` (through `tools/carousel-css.py`).

## Changes in 0.123.2

- **A `release` branch that installs without tern-plugin-kit.** Tern refuses
  `main` (its commented styles are over 256 KiB), so each release is also a
  commit on `release`, tagged `v<version>`: the stripped folder that
  `tools/tern-release` builds, without `docs/`, `tests/` and `.impeccable/`.
  `tools/publish-release` makes that commit only after the copy installs and
  lists as ready in a scratch Tern. Install step 1 uses it.

## Changes in 0.123.0

- **Crew changes show in both streams.** When you make a worker leave its
  crew, or join one, the worker and its lead each get one line in their omp
  stream, for example "Radar: W1 (pane 17) left your crew and reports to the
  user now. Your open requests to it are cancelled; do not wait for its
  result." The worker learns that it no longer sends the lead its result. The
  lead learns that it should stop waiting for that result. An idle omp shows
  the line at once and starts no turn. A working omp gets it when its turn
  ends; a leave and a join before then cancel out.
  Restart an omp to load this.
- A spawned omp gets the lead's `TERN_RADAR_FEED_DIR`, so a sandbox's child
  writes its feed into the sandbox's feed folder.

## Changes in 0.122.2

- **The Focus badge's glyph is centred.** `base.css` draws every roster icon
  SVG at 14 px, so in the 10 px icon box of a Focus badge the glyph hung 2 px
  low and right (user, 2026-11-15: "focus icon not centered"). The badge now
  sizes its SVG to its box; a sandbox tree shows box and SVG at the same rect.

## Changes in 0.122.1

- **Agents in no area always show.** A Focus that maps to areas, and
  "choose", now keep every agent, place, past folder and repo in no area:
  remote agents, and folders that no area lists (`~`, `~/tmp`,
  `~/.local/share/chezmoi`). Before, such a view hid them, so an agent in no
  area could wait for you unseen (user, 2026-11-15: "show no-area agents").
  The **no area** row of the areas panel stays checked, and an empty "choose"
  shows only them. `Contracts.in_view` is still the one rule.

## Changes in 0.122.0

- **Reports go to the lead by themselves** (`CONTEXT.md`: report). A
  worker's turn that its lead started and that sent the lead nothing ends
  with its last message handed to the lead, answering the lead's request.
  Before, a worker that forgot the handoff left the lead waiting.
- **The lead is reminded of open workers.** Before a prompt from you, a lead
  whose workers are still open gets one note in its stream naming them, and
  decides itself whether your prompt continues their task (land or close
  them first if it is new work). A message from another agent brings none.
- Both follow your leave and join choices. They live in the omp extension:
  restart an omp to load them.

## Changes in 0.121.0

- **The crew card is design A of the crew prototype.** Its header ends with
  a lamp per worker in that worker's lane colour and their count (was
  `crew of N`). A closed crew that nobody needs shows the lead's step, or
  "waits on W2, W3" while the lead is idle.
- **No pointer rows.** A crew member is drawn only in its crew card; the
  lamps show where each one is (user, 2026-11-15: "remove the pointer rows,
  the dots already show it"). The lane counts still count agents.
- **Loose workers** (`CONTEXT.md`: loose child). A worker whose lead closed,
  or finished a turn with a done report without using it, with no open
  message between them, is loose. The crew header says `⚠ W1 loose`, its tab
  `W1 · loose`, and with its tab picked **close W1** and **ask LEAD to land
  W1** sit under the tabs; the second sends the lead a prompt.
- **`↳ NAME` replaces the `from NAME` header chip.** A closed card ends its
  last body line with the agent behind it: its parent when it reports to you
  (`↳ HOME`), else the agent whose message began its working turn
  (`↳ FAULTS`); a tap opens that card. A worker whose lead closed says
  `↳ lead closed`. The open card names a sender in its prompt's caption, as
  before (user, 2026-11-15, of the from prototype: "so C").

## Changes in 0.120.0

- **Crews come from reports-to, not from waits.** A crew is a lead and the
  agents below it that it spawned with `reports_to: "me"` (see **The crew
  rule**). A crew no longer splits when a worker replies and joins again at
  the next question: it lasts while its workers live. Waits still decide the
  lanes. Crews of agents started before 0.119.0 (no lineage) end: those
  agents keep their own cards.
- **Leave crew and join crew** in an agent's menu. Leaving cancels the
  lead's open messages to the worker.
- **The spawn tool takes `keep_open`**, so a pane stays after its omp exits.
- The look of the crew card is unchanged; design A of the crew prototype
  comes next.

## Changes in 0.119.1

- **The spawn guard leaves sandboxes alone.** A bash line that points tern
  at another Tern instance (`TERN_DAEMON_SOCKET=` or `TERN_CONFIG_DIR=`
  anywhere in the line) may start omp there: the spawn tool can only reach
  the agent's own Tern. Audit before the change: of 20 358 bash calls that
  named `tern` in 21 days of sessions, the guard would block 5, all real
  agent spawns (one was the guard's own test).

## Changes in 0.119.0

- **The spawn tool.** The omp extension (`omp/tern-radar-feed.ts`) adds a
  `spawn` tool: it starts omp in a new Tern tab or a split of the agent's
  pane, with a first prompt. The agent must say whom the new agent reports
  to: `me` (the agent becomes its lead) or `user`. The first prompt is a
  handoff from the spawning pane, so the new card names its sender, and the
  spawn counts in `turn.hands`. With `me`, the prompt asks for a reply.
- **Lineage is recorded, keyed by session.** The new omp gets its parent's
  session and pane and its report line in `TERN_RADAR_SPAWN`. Its extension
  stores them once as a `tern-radar-lineage` entry in its own session, so a
  resume in another pane keeps them, removes the variable from its process,
  and writes them as `lineage` in its feed (`omp/FEED.md`). Tern itself
  records no parent pane (0.9.21: `tern inspect` has none). Nothing in the
  roster reads `lineage` yet: crews still come from message waits.
- **The bash guard sends spawns to the tool.** A bash call that starts omp
  in a pane (`tern new … -- omp`, `tern split … -- omp`, also through
  `env`, `exec` or `sh -c`, or omp typed into a shell pane with `tern run`
  or `tern send … text`) is refused with a pointer to `spawn`. omp run in
  print mode inside bash (`omp -p`) is not a pane and passes. A script that
  calls `tern` itself is not seen.
- Restart an omp to load the new extension; the plugin release does not.

## Changes in 0.118.1

- **The names inside the code follow TERMS.md.** The modules, identifiers,
  comments, tests and CSS use “area”, “projects folder” and “areas file”.
  The editor lives in `lib/areas_editor.luau`; the shared reader and writer
  live in `lib/areas.luau` and `lib/areas_file.luau`.
  Nothing a person sees changes. Stored names and public names stay the same.

## Changes in 0.118.0

- **Radar says “area”.** An area is a named set of folders, edited in
  settings › Areas (was Bases). The first folder is its projects folder,
  where a new project goes. “Focus” means only Apple's Focus.
- **The row “show areas (experimental)”** gives find a panel with
  follow Focus, all and choose. The projects view groups its cards by area.
  The stored setting stays the same, so an existing choice stays on.
- **The files use agent-areas.** Radar reads
  `~/.config/agent-areas/areas.json` (`areas`, `allow`, `deny`, `projects_folder`)
  and `~/.local/state/agent-areas/focus.json` (`areas` for a direct list).
  No file existed on any machine before this change, so nothing moves.
  `attention.json` rows say `areas`; schema 2 stays the same.
- **The panel's three options fit their labels.** “follow Focus” fits
  at 760 px and on the phone.
- **A direct list shows its area names.** For example,
  `agent-areas focus set dev oss` shows `dev, oss` in find, not “Focus”.
- Added the [Hammerspoon Focus hook](#hammerspoon-writes-the-focus-file).
  That section gives its gate, permissions, file format, console states,
  checks and device-dependent limits. Reload Hammerspoon to load the hook.
  With no export folder, it waits and checks every five seconds.
  The hotkey, URL and kanata bindings stay independent of the Focus setup.

## Changes in 0.117.0

- **A reply is taken at once** (user, 2026-11-14: "are regular responses
  sent eagerly?" "yes do it"). A typed reply or a quick reply to a needs-you
  agent folds its card out at once and hands the open card on, as 0.116.0's
  final answers do (`fold_sent`; `sent_out` holds the card folded until the
  ack, at most 30 s). An ack of `done` or `sent` keeps it folded until the
  list moves the agent on; any other final ack (not sent, not delivered,
  unconfirmed) brings it back with the draft's text and reason. A steer, a
  follow-up, a slash command and your own answer to a dialog keep the old
  flow. Sandbox, `busy6`: a typed reply and `⌃1` each folded their card
  within 0.3 s and opened the next needs-you card, and each agent went on to
  the working lane; with the send outcome `changed` the card folded and the
  agent's card then showed "the agent changed". Not tried: a refusal while
  the agent stays in needs-you (no fixture does that).

## Changes in 0.116.0

- **A final answer is taken at once** (user, 2026-11-14: "eagerly accept
  the final send ... i want radar to feel snappy"). A form's Submit, the
  review's **submit**, and the pick or checks of an ask's only question fold
  the needs-you card out at once, and an open card hands on to the lane's
  next card, as a close does (`fold_out`, now shared with close). Before, the
  card stayed with Submit on its way until omp's ack and the next list. It
  stays folded while the record waits for its ack (`answered_out`, at most
  30 s), then until the list moves the agent on; a refusal brings it back
  with the "not answered" notice. Answers that lead to another question
  (a tab, Next, a pick with more questions) and your own answer's text
  keep the old flow: the card cannot tell that they end the ask. Sandbox:
  `busy6`'s review submit and the `form` fixture's Submit each folded the
  card within 0.4 s and opened the next needs-you card. Not tried: a slow or
  refused answer from a real omp.

## Changes in 0.115.0

- **Experimental: focus** in settings › General turns the feature on.
  It defaults off. Off removes the scope, panel, Focus page, domain headers
  and focus reads.
- The scope lives at the start of find. It appears at rest only while
  focus hides agents, and always while find is open. Its warning count
  counts hidden agents that need you; an unresolved mode uses a quiet mark.
- The lens panel offers follow, All and Choose, with plain domain rows,
  project tiles and unique hidden-needs counts. Its no-domain row toggles
  All/follow. Edit mapping opens settings › Focus; info holds the explanation.
- Tab opens the panel from find. Its arrows, space, Return, Escape and `e`
  stay within it. Card Tab still replies; `e` types in find when the panel
  is closed. Native edits follow the same panel rules.
- Choose remembers its previous set through All. The existing override
  lifetime clears that memory too. Each roster owns its view; the controls
  never write a focus file or change the Mac's mode.
- On the phone, a bounded bottom sheet stays above find. Its controls and
  scroll gaps keep typing active. The rows use an opaque theme surface.
  Phone-shell checks cover controls, text arrival, scrolling and reopen;
  the physical iPhone's keyboard, selection and touch timing remain unproved.

## Changes in 0.114.2

- **The Review's rows stack, with new class names** (user, 2026-11-14: "the
  review screen didnt wrap and was still broken", iPhone, after 0.114.1). Each
  row is now a column: the question, then its answer under it
  (`.ar-ask-row`, `.ar-ask-q`, `.ar-ask-a`; the old wrapping row
  `.ar-ask-ans` is gone). The layout no longer depends on how a renderer
  wraps a flex row, and a phone that still holds older styles matches none
  of the old rules. Sandbox in Tern's phone client (`ctl phone on`,
  390 × 844) with a real omp form: both long questions wrapped, "Soup" and
  "Tea" under them, back and submit side by side. 0.114.1's check ran in the
  Mac renderer only.

## Changes in 0.114.1

- **The Review on a phone shows long questions** (user, 2026-11-14, a
  screenshot). A form's question name can be a whole paragraph; it kept one
  line, ran off the card and squeezed the answer to a column of letters, so
  the rows showed as tall empty gaps. The name now wraps and its answer goes
  under it (`cards.css` `.ar-ask-ans`). Sandbox, a real omp form at 390 × 844:
  both questions wrapped, with "Soup" and "Tea" under them.

## Changes in 0.114.0

- **A back button on a dialog's card** (user, 2026-11-14: "it needs a back
  button"). From question 2 on, and on the Review, the card shows **back**
  beside Next or Submit (beside nothing on a single-select question). It goes
  to the previous question, or from the Review to the last one: on a form the
  card's own tab, as `h` does; on a plain ask omp's ←. Its caps show `h` while
  the dialog has the keys. On a phone the two buttons share the row. Sandbox,
  `busy6`: question 2 showed `back` and `next`, back went to question 1,
  and question 1 showed no back.

## Changes in 0.112.0

Agent Radar 0.112.0 added roster-local focus views and counts behind `domain_focus`.

- Each roster can follow the file, show All, or Choose domains through roster actions.
  One resolved view supplies its lists, search, groups, defaults, counts and navigation.
  All returns the raw list itself, including agents that the file hides.
- Overrides live only in the roster's memory. A mode or direct-domain change,
  follow, switch-off or reload ends them. Registry mapping edits do not.
  Empty Choose shows no domains; All also shows agents in no domain.
- Panel data counts each hidden need once, including merged windows.
  Project tiles and a “no domain” row remain available while their agents hide.
  Engaged editors keep their target until the person leaves.
- Everything outside a roster keeps the file's view.
  The export still uses `focus {mode, view}` and `elsewhere`.
  The focus file, raw list and raw focus record never receive an override.
- The setting defaults off. This version added no control or CSS and made
  no change to the window half; 0.115.0 adds the General row and controls.

## Changes in 0.111.0

- **Focus has a mapping page behind `domain_focus`.** Settings › Focus shows
  modes as columns and domains as plain rows. Mode badges use the focus
  snapshot's symbol and tint, with independent fallbacks for unknown values.
  The current mode has a tint wash. Unmapped modes show an eye; names absent
  from the OS mode list show a quiet alert. Details stay behind one info icon.
- **A matrix tap edits the registry.** It adds or removes that domain's mode
  through the registry writer, preserving other keys and domain order.
  Hand-owned registries stay read only. The phone keeps domain names fixed
  while badge columns scroll sideways.
- **Projects use domain groups.** Wide views put plain labels in the margin;
  narrow views put them above each group. Each card belongs to one group.
  Past-only projects follow their folder, and each group ends with its repos.
  Empty groups have no header. An engaged card stays until its editor closes.
- **Bases explains retained pattern domains.** A domain with other keys stays
  when the pattern no longer matches. Its info note says why it stays.
- **The setting defaults off.** Off draws no Focus page, mode badge or domain
  header, and the key `4` does nothing. The General row arrives in 0.115.0.

## Changes in 0.110.2

- **One host publishes shared facts.** After a daemon connection timeout,
  Tern can keep an app-side host running beside the daemon's host, on the
  same `kv.json`. On 2026-11-14 (15:21-16:10) the two copies rewrote
  `links_v1` over each other every tick and logged "a kv write was lost;
  written again links_v1" 13,000+ times. Radar now elects one publisher
  through `host_primary_v1` (`lib/primary.luau`). One parent-process probe
  supplies `pid` and `daemon` in the lease. A reloaded VM in the same process
  takes its predecessor's live lease at once; a daemon also takes over an
  app-held lease at once, and an app never contests a fresh daemon-held
  lease. Same-kind contenders prefer the earlier claim, then the lower
  writer id; unknown identities wait for a stale lease. Other acquisitions
  wait four seconds before publication. The lease renews every ten seconds
  and expires after thirty if its process goes away.
- **The secondary keeps its own blocks working.** It still reads transcripts,
  feeds, past sessions, summaries and layers for its local roster. Only the
  primary stores host facts, runs classifiers and project probes, checks
  versions and background agents, or marks the export stale. Publication and
  repair guards check ownership again after asynchronous work. Promotion
  reloads saved reasons before it starts classification, clears interrupted
  probes' busy flags and drops their local queues; old callbacks cannot
  continue after promotion.
- **Repair limits and warning limits are separate.** Each new value gets up
  to three lost-write repairs; repeated writes of the same value keep its
  budget; shared writes get a fresh budget with each new stamp. Each VM logs
  each repaired key once.
- Proven in a real-mode sandbox (Tern 0.9.20): the host identified itself as
  the daemon (`pid`, `daemon = true` in the lease), published `links_v1`,
  `cache`, `cli`, versions, `parked` and `background`, and after `tern plugin
  reload agent-radar` the new VM took the lease within a second (the first
  design, without process identity, left no publisher for 22 s). A second
  copy in the app process cannot be started in a sandbox: that case rests on
  `tests/primary.test.luau` (election, concurrent claims, stale takeover,
  lease rollback, same-process succession, daemon priority, unknown
  identity), `tests/kv.test.luau` and `tests/links.test.luau`.

## Changes in 0.110.1

- **A prompt that omp refused no longer keeps its card working.** Tern
  lists an agent as working from the moment it hands omp a prompt until omp
  ends a turn. When omp refuses the prompt before any turn starts, no turn
  ends, and Tern 0.9.20 keeps the agent working. On 2026-11-14 omp's OAuth
  refresh got a 403 at 16:12, the pane showed `No API key found for
  anthropic`, and the TERN card sat in the working lane on the previous
  turn's text for two hours. Now `Feed.settle` (`lib/feed.luau`) reads that
  agent as idle when omp's feed is fresh, has said idle since before Tern's
  working began, and was written again 30 s or more after it. The card goes
  to needs you as `finished · question unavailable · open the pane`, so the
  pane with the error is one tap away. A turn that ended and started again,
  a compaction and a retry keep Tern's state. The start is when the window
  half first saw the working, so after a reload the card waits for the
  feed's next write (at most about 90 s).
- **A reply to that card reaches omp.** Tern still lists the agent as
  working, and the send's fresh read refuses a plain reply to a working
  agent (`the agent is working`). A plain reply to an agent that
  `Feed.settle` reads as idle goes through omp's composer, as a steer does,
  and omp takes it as a prompt (`lib/actions.luau`, `Feed.unstarted`). An
  agent that Tern lists as working for a real turn still refuses it.
- Proven in a sandbox (Tern 0.9.20, omp 18.20.0): an omp with a model that
  has no key (`groq/llama-3.1-8b-instant`) got a reply from the card, printed
  `No API key found for groq.`, and its card moved from working to needs you
  90 s later. Tests: `tests/feed.test.luau`, `tests/actions.test.luau`.

## Changes in 0.110.0

- **The focus setting now hides agents and projects.** With
  `domain_focus` on, rosters apply the agent-domains view before search.
  This includes crews, background agents, past sessions, repo cards,
  project pages, new-agent choices, counts and keyboard navigation.
  The widget, chrome, jumps, toasts and sound use the same poll snapshot.
- **State survives a focus change.** Hidden cards keep their selection,
  drafts, form choices, open state, first-tap state and pending close.
  An engaged editor or sheet stays drawn until the person leaves it.
  Its keys keep the same target, including fields on a crew card.
  Snooze timers and confirmed closes continue while their agents hide.
- **The export counts hidden needs.** An enabled live `attention.json`
  adds `elsewhere`, limited to the lease holder's own hidden agents.
  Its queue and lease count use the visible needs. Schema 2 and both
  external readers stay unchanged. A focus change makes no toast or sound.
- **One focused base supplies the new-project default.** This choice
  applies only on entry. A later mode change preserves the person's choice.
  Registry editing keeps the full project set.
- **The switch remains off by default.** Off keeps the previous lists,
  export shape and new-agent ordering, including entry from an active search.
  Radar adds no focus controls and never writes the focus file.

## Changes in 0.109.0

- **Focus data behind `domain_focus`.** The setting defaults to false.
  With it on, each window reads the agent-domains focus once per poll.
  The roster carries that snapshot and each agent's domains.
  Live `attention.json` adds `focus` and queue-row `domains`, with schema 2 unchanged.
  Radar hides nothing, draws no focus UI and never writes the focus file.
- **Domains without a base stay out of new-project places.**
  `"base": false` also excludes their paths from the repos layer.
  This rule applies with either switch value.
- **The contract fixtures track `2b9e8c9`.** Tests cover all 68 focus/base
  fixture cases, malformed JSON, linked worktrees, remote agents, cached
  domain lookup, merged lists, explicit nulls and unchanged switch-off output.
  The existing test expectations stay unchanged.
- **The focus sandbox runs the production data path.**
  `prototype/focus/run start on` starts `focus-data` with temp XDG folders
  and a recorded SketchyBar stub; `start off` leaves the focus gate off.
  `prototype/focus/run focus Work` writes its focus file by hand.
  `prototype/focus/run absent` removes that fixture file.
  `prototype/focus/run stop` stops only that sandbox.
  The `oss` fixture domain has no base.

The poll snapshot and its agents commit together, without a safe point.
The switch-off export keeps its previous place in the poll.
No new top-level local enters `window.luau`; no stylesheet changes.
The normal read interval is 3 seconds; suspended windows have no time bound.
The isolated checks do not prove real remote-host behavior, an iPhone run,
or a bound while Tern suspends a window.

## Changes in 0.108.1

- **A new window no longer takes a closed window's project.** Tern 0.9.19
  reuses the numbers of closed windows, and Agent Radar keeps each window's
  session projects under that number (`places_v1:<window>`). A new window's
  fresh `Default` session matched the closed window's `Default` session by
  name and showed its project card. `lib/places.luau` now never matches a
  session called `Default` by name; a session with any other name still finds
  its project again after a daemon restart changes its id. Proven in a sandbox
  (Tern 0.9.20): window 2 closed, a new window took number 2 and its `Default`
  session showed the old project; first sessions are named `Default`, later
  ones get random two-word names. Tests: `tests/places.test.luau`.

## Changes in 0.108.0

- **A form answers in one go** (user, 2026-11-13: "pass the whole ask …
  do the validation in radar, then pass responses back in one shot").
  The card no longer sends a form's taps to omp one by one: it keeps its own
  answers (`lib/form_answers.luau`, which takes over from `lib/eager.luau`),
  checks them at Submit as omp does, and sends the fields it changed as one
  record. The window brings omp's form to them step by step, reading the
  pane between steps, and presses omp's Submit (`Ask.converge`,
  `lib/actions.luau` `act_form`). Notes on a form's options stay on the card
  until Submit too: no round trip, no flicker, no empty second field. The
  per-tap form payloads, the copy's chains, settling and the Saving
  overlay's form branch are gone. Probes 1 and 2 against a real omp 18.20
  and the plan are in `docs/research/ask-one-shot/`.
- Verified in a sandbox with a real omp 18.20 (haiku): from the card's
  keys, a radio, a select, two checks, a required text field, a multi-line
  field and a note on the picked option, sent at Submit; omp received them
  all and the note. Tests: `tests/form_answers.test.luau`,
  `tests/ask.test.luau` (`Ask.converge` on captured trees),
  `tests/actions.test.luau` (`act_form`), `tests/fixture_forms.test.luau`
  (the whole flow against the fixture's form). Not yet tried on the phone.

## Changes in 0.107.12

- **A saved note shows under its option at once, and its field does not
  come back empty** (user, 2026-11-13: "occasionally get a clash if I add,
  edit fast and save - then get a second prompt, now the note is empty").
  The record that opened omp's note waited for the list to show omp's note
  step; a fast save opens and saves the note between two reads, so the
  list never showed it, and the card kept the note's field open for up to
  `answer_wait_s` (15 s), emptied by the save's ack. In the slower order the
  field also showed empty between the ack and omp's options. Now the save
  ends that record, the field closes, and the options show the new note at
  once, over lists that do not show it yet, until omp's list does (or 3 s
  after the ack; a refused save shows the list's dialog again):
  `lib/saving.luau`, `tests/saving.test.luau`. A note reopened while its
  text is still on its way says so (`the last note is still on its way`):
  its field would hold that text, which the ack clears. Sandbox, `busy6`:
  `n`, text and `⏎` with no pause closed the field within 0.25 s, the note
  showed under its option and stayed; `n` 0.6 s after the save opened the
  field holding the note.

## Changes in 0.107.11

- **A note sent before omp's note opens goes in, not refused** (user,
  2026-11-13: "on one occasion i got 'not sent: the agent changed'").
  Typed fast after `n` or the pencil, a form note's text went as a form
  tap: the card's copy named the tab it was on (`expect`), and the window
  refused it once omp showed its note step. Now the text of a note or an
  answer of your own still on its way names the step it is for (`note`,
  `custom`), skips the copy, and waits in the window until omp's field
  opens (`lib/actions.luau`, as an eager tap waits; WAIT_S, 4 s).
- **A refused answer says why**: the draft shows `not sent:` and the
  window's reason (`the question changed`, `omp's own field is not open`, …),
  not the generic `not sent: the agent changed`.

## Changes in 0.107.10

- **A form option's saved note reaches the card** (user, 2026-11-13: "no
  note under option, and none persisted on reentry"). omp saved the notes,
  and the window read them (0.107.7), but two steps dropped them: the
  window's change key (`WModel.key`) left notes out, so a saved note wrote
  no new list, and the block's list reader (`lib/model.luau`) rebuilt each
  form field from its known keys and dropped `notes`. Both now carry them
  (`tests/model.test.luau`). The card then shows the note under its option,
  and the pencil or `n` opens the field holding it.

## Changes in 0.107.9

- **A form's options have their note pencil, as a plain ask's do** (user,
  2026-11-13: "i cant add a note on mobile. previously there was an
  edit/note button on each response option?"). 0.107.2 gave form notes only
  to the `n` key, which a phone has none of. Each form option now sits in
  its note field, with the pencil and its saved note; a tap opens omp's
  note on that option. While omp's note step is open the card's field stays
  in its field's group (`ui.answer_input.group`), so the tapped editor keeps
  its path and the phone its keyboard. Sandbox, `form` at 390 × 844: each
  option showed its pencil, and a tap opened `your note on Beta…` (the
  fixture takes no form note, so the note itself was not saved there).

## Changes in 0.107.7

- **A form's notes show under their options, and a note opens with what
  it holds** (user, 2026-11-13: "when i add a note, enter, then press note
  again on the same input its blank … the notes should show below the
  response option"). omp 18.20 writes a form option's note in its row's
  detail ("  ✎ " and the note, or "  ✎ draft · " while the option is not
  picked); the card now reads it (`C.FormField.notes`, by option number as
  a string), keeps it in its copy of the form, and shows it under the
  option as a plain ask's note. `n` (or a note's pencil) opens the card's
  field with the option's note, as omp's own editor opens.
- **A dialog not read yet says `loading the question…`** for its first 6 s
  of waiting, not `answer in its pane` (the user: "i still see 'answer in
  pane' as the ask loads"). After that, an unread dialog still says where to
  answer it.
- Sandbox, `busy6`: a note sent from the card showed under its option, and
  a second `n` opened the field holding it. Form notes: tested on trees
  built from the `choice` capture (`tests/ask.test.luau`).

## Changes in 0.107.5

- **A form note names its option at once** (user, 2026-11-13: "Add a
  note on …" then "Add a note on Three"). Until omp's note step showed, the
  card looked the option up in a plain ask's options, which a form has
  none of. The answer now keeps the note's field, and the label comes from
  that field's options.
- **`esc` before omp's note opens closes the note, not more** (the user: "if
  I hit esc during that pause, it escapes the card, not the note"). The
  editor's `esc` took omp's field as open only once the list showed it.
  Now `esc` on a note or Other… still on its way closes the card's field at
  once, marks the answer `cancel`, and the back goes as soon as the list
  shows omp's field (roster.luau `adopt`), with the options shown
  meanwhile. Sandbox, `busy6`: `n` then `esc` with no pause closed the note
  and it did not come back.

## Changes in 0.107.4

- **A form note no longer flickers** (user, 2026-11-13: "a little
  flicker", after 0.107.3). The card recorded a note on a form's option
  as a form tap, which ends at its ack, so the card's note field went
  between the ack and the list that shows omp's note: field, options,
  field. A note now waits for omp's note step, as a plain ask's note does.
- **`esc` closes the note at once** (the user: "esc has a delay"). The card
  kept omp's note until the next list. It now shows the options the note
  opened from as soon as the back goes (`back_to` on the answer), and keeps
  them over a list that still shows the note, until omp shows its options.
  Sandbox, `busy6`: the open note was gone within 0.1 s of `esc`, the
  dialog keys' cursor in place. A form note was not tried in the sandbox
  (the fixture has none).

## Changes in 0.107.3

- **`esc` closes a note without saving, as omp's own `esc` (Keep) does**
  (user, 2026-11-13: "is there a keyboard way to exit the note without
  saving?"). In the card's field for a note or an answer of your own, `esc`
  closes omp's field, empties the card's field and goes back to the options;
  with the dialog keys on, the cursor stays on the option. A reply's `esc`
  still only leaves the editor.
- **A note on a form option no longer flickers** (the user: "there's a lag
  and flicker after pressing n"). The note drops the card's copy of the
  form for omp's dialog, whose question can be worded otherwise; the card's
  field held the copy's question, lost its key and moved. It now holds the
  question the card shows after the swap, and the dialog keys' cursor keeps
  its place by the form's tab number, not its words. Sandbox, `busy6`: the
  note field showed 0.4 s after `n`; `esc` went back to the options with the
  cursor on the noted option. A form's note waits for omp's answer as
  before (one round trip).

## Changes in 0.107.2

- **`n` notes a form's option too** (user, 2026-11-13: "`n` for note
  didn't do anything", on an ask with radios and checkboxes). omp 18.20's
  HTML form takes a note per option (its `n` and Note button), which
  0.107.1 only sent for a plain ask. Now `n` sends omp's Note action on the
  row under the cursor (`lib/ask.luau` `plan_form`, payload `note`), and the
  card reads the form's open note (text role `omp.ask.note` "Note for …",
  its editor, Keep and Save) as the note step: the card's note field opens,
  its send fills the editor and presses Save, `back to the options` presses
  Keep. Tested on a tree built from the `choice` capture and omp 18.20's
  form code (`tests/ask.test.luau`); not yet tried against a live omp. The
  card does not yet show a saved note on a form's option.

## Changes in 0.107.1

- **`n` in a dialog with the keys notes the option, as in omp** (user,
  2026-11-13: "`n` opened the new agent pane"). Every other letter does
  nothing while the dialog has the keys; `1` `2` `/` `,` `?` stay the
  view's. The dialog's button (Next, Submit, Show) shows the Return key
  setting's send key (`⏎`, or `⌘⏎`) while the dialog has the keys, not
  `⌥⏎`. Sandbox, `busy6`: `n` opened the note on Beta; the Review's
  button read `submit ⏎`.

## Changes in 0.107.0

- **A dialog answers from the keys, as omp's own does** (user,
  2026-11-13: "the same behaviour as a normal response"). `⇥` on a card
  that shows a dialog gives it the keys, as `⇥` opens a reply. A cursor
  outlines one option: `j` `k` `↑` `↓` move it, `space` picks, checks, or
  opens the field of your own, and the Return key's send key sends. The
  setting decides that key as for a reply: `⏎` when Return sends, else
  `⌘⏎` (the auto setting differs between a Mac pane and a touch pane).
  `h` `l` `←` `→` (and a form's `⇥` `⇧⇥`) go to the previous or next
  question with a select on omp's question tabs, the Review last; a form's
  card moves at once (`lib/eager.luau`). `esc` gives the keys back. `⌃1–8`
  and `⌥⏎` still work. The keys go back to the view when the dialog goes.
  Tested: `tests/ask.test.luau` (the tab select against a real omp
  dialog's tree), `tests/eager.test.luau`, `tests/route.test.luau`. Not yet
  tried against a live omp, nor on the iPhone.

## Changes in 0.106.3

- **The open card no longer moves at the end of an undo time** (user,
  2026-11-13: "yes do it"). The undo line was shorter than the header slot
  that the needs-you lane keeps under an open card that is not the last
  (38 px against 48 px on the phone, 34 px against 36 px wide). The lane's
  scroll end was short by the difference, so the open card sat that much
  lower through the undo time, then jumped up when the line went. The undo
  line is now as tall as that slot (`cards.css`, `.ar-card.is-held`), so the
  card stays in its place: sandbox, `busy6`, close of the last card, top 125
  on the phone and 197 wide at every sample. Not yet seen on the iPhone.

## Changes in 0.106.2

- **A close of a lane's last card no longer leaves the next card hanging
  off the bottom** (user, 2026-11-13, on the iPhone: "once the undo banner
  underneath disappeared, the new active card spilled off the bottom
  edge"). The open card's first and last marks (its height in the
  carousel) counted the closed card while it folded away, so the card kept
  room for a header below that was no longer there. When the fold ended, the
  lane's scroll end came up and the card sat 38 px lower. When the list
  dropped the agent, the card got its full last-card height and ran 56 px off
  the lane (sandbox, phone 390 × 844, `busy6`: top 181 instead of 125). A
  leaving card is now no neighbour for these marks, so the card takes its
  full height in the same render that places it. A close still in its undo
  time keeps the room for its undo line. Seen fixed in the sandbox for the
  lane's last and first card; not yet seen on the iPhone.

## Changes in 0.106.1

- **The keyboard-down guess is gone** (user, 2026-11-13, on the iPhone:
  "field remains active with keyboard down, and tap on card content brings
  the keyboard back. not offensive to me"). 0.105.0's resize hook was to
  leave the reply field when the pane grew a third taller at the same width,
  for a drag on a row that puts the keyboard away with no event. It never
  left the field: in the sandbox Tern called no `resize` while the phone
  shell changed height (`cx` stayed 48 × 24), and on the iPhone the field
  stayed in use. Nothing tells the plugin about that drag, so the behaviour
  stays as it is, now on purpose: the field stays in use with the keyboard
  down, a tap on the card text brings the keyboard back with the draft, and
  a tap on the card header leaves the field. Nothing on screen changes.

## Changes in 0.106.0

- **No warm or cold tags on card headers** (user, 2026-11-13: "remove the
  warm/cold badges from radar card headers"). The idle lane's first card of
  each tier, its open card and a snoozed card no longer carry a `warm` or
  `cold` tag at the right of the header. The cache line marks a warm card,
  the rail's gap marks where the cold tier starts, and the Mac lane header
  still says the open card's tier (`2 of 6 · idle`). A snoozed card's
  corner is its × alone. Sandbox (baseline, 1280 × 860): the idle lane's
  first card has no tag.
- **The context line matches omp's own line** (user, 2026-11-13: "make
  sure radar shows accurate ctx indicator, even when the omp session may
  auto compact on idle"). Three changes:
  - The card reads omp's own composer meter first when Radar read the pane
    in the last 6 s, and the feed only for a pane with no fresh read. A
    probe (omp 18.20.0, haiku) found the gap: after `/shake` ("Shook 3 tool
    results (~40600 tokens freed)") omp's line said 31.7 % while the feed,
    and so the card, still said 72.3 %, because `/shake` sends no event an
    extension sees.
  - The feed (`omp/tern-radar-feed.ts`) reads the context again at every
    60 s heartbeat, so a pane Radar cannot read is at most one heartbeat
    behind. omp sessions load the new feed when they restart.
  - The line changes colour at omp's own steps (omp tui
    `getContextMeterThresholds`): warning from 50 % or 150K tokens, red from
    90 % or 500K tokens, whichever comes first. It was red only from a fixed
    85 %, so a 1M window at 40 % stayed calm while omp's line was orange.
    The fleet lane's context care card keeps its 85 % rule.

  Idle compaction needed no change: the same probe, with
  `compaction.idleEnabled`, a 1000-token idle threshold and a 60 s idle
  time, compacted 80K to 44K tokens after 60 s idle, and the feed said
  44 % about 4 s later (omp emits `auto_compaction_end` and
  `session_compact` for an idle compaction, and the feed reads the context
  again on both). Sandbox (baseline, 1280 × 860): the working card at 72 %
  of 1M draws its line red.

## Changes in 0.105.2

- **The lane holds still while a reply is typed on the phone** (user,
  2026-11-13, the two faults left after 0.105.0). With the keyboard up, a
  drag on card text that does not scroll moved the whole lane and could take
  the open card's header, the way out of the field, off the screen; the lane
  no longer scrolls by touch while a reply is in use (cards.css), and the
  text keeps its own scroll.
- **A card alone in its lane fits it with the keyboard up.** carousel.css's
  short-window `height: auto` for a first-and-last card beat the reply
  rule, so a lone working card grew 7 px past the lane and the reveal of the
  field put its header 11 px over the lane's top; it now takes the lane
  exactly.

Checked in Tern's phone client (402 × 464, keyboard up): drags on the text
of three idle cards and the lone working card left the header at the lane's
top (was moved to -94 and -150 px) with `softkeys.typing` still true; the
working stream still scrolled inside its card; the lone working card is
382 px in a 388 px lane (was 395); two keyboard up, drag, header-tap cycles
left the open card in the same place. Not checked on the iPhone.

## Changes in 0.105.1

- **A crew card follows the Cache line setting** (user, 2026-11-13: "on a
  crew card the cache line is under the header, even though my setting is
  above - it should be like the others"). At `Top edge` the crew's cache
  line is the card's top edge, open or closed, as on every other card; it
  was always drawn under the crew's title row. The picked member's own line
  draws no second one. Sandbox (`crew-asks`, 1280 × 860 and phone 390 ×
  844): the bar sits on the crew card's top edge, one line per card. Not
  checked on the iPhone.

## Changes in 0.105.0

- **A tap on a card header puts the phone's keyboard away** (user,
  2026-11-13: "its difficult to escape focus", then after the
  `prototype/card-focus` sandbox: "it needs to stay up on scroll so ... tap
  the header should be the escape to drop the keyboard"). While a reply is
  typed, no hidden field lies over any card header any more: a tap on the
  open card's header leaves the field and the card stays open; a tap on
  another card's header opens that card. Both are touches outside every
  field, so the iPhone keyboard goes down. The text keeps its field, so a
  drag there still scrolls with the keyboard up, and a tap on the text
  still keeps typing. A search keeps its header fields. A drag that starts
  on a header now drops the keyboard too. (This release also had the resize
  hook leave the field when the pane grew a third taller at the same width,
  for a touch that drops the keyboard with no event; it never fired, in the
  sandbox or on the iPhone, and 0.106.1 removed it.)
- **Headers far from the open card read** ("the headers themselves are
  darkened on inactive cards a little too much"): every header around the
  open card, and every line of a project card in the projects view, is at
  85 % opacity whatever its distance (was 72, 50 and 35 %); only the size
  says how far it is.
- **The next idle row sits whole above the one row** on the phone ("the
  next card header is slightly blurred under the navbar"): no fade on the
  idle and fleet lanes' next row, the open idle card 6 px shorter, and the
  other lanes' next header fades over its last 8 px instead of 24.

Checked in Tern 0.9.18's phone client (402 × 464, keyboard up): a drag and
a tap on the text kept `softkeys.typing` true; a tap on the open card's
header (idle card, working card, crew head, crew member) made it false and
left the field; a tap on the next row made it false and opened that card.
Not checked on the iPhone.

## Changes in 0.104.0

- **The prompt above an open card's response takes one of two shapes**
  (user, 2026-11-13: "peek uses old scroll up behaviour when response is
  approx one screen height, else peek is a few lines truncated, tap to
  expand (like thinking)"; 0.102.0 had no jank but no peek either). A
  response of 16 lines or fewer at the phone's width opens at the end of
  its text box, so the whole response shows with the prompt's foot at the
  top edge, one scroll up. A longer response opens at its top with the
  prompt cut to three lines and a chevron after its time; a tap on the
  bubble opens it, another cuts it again (`ui.folds`, as a thought). Lines
  are counted at the phone's width, so on the Mac's wider cards a response
  of that length usually fits whole with its prompt above it. The roster
  no longer reveals an anchor after the prompt: a `"start"` reveal also
  scrolls the lane, which jammed the open card (0.100.5-0.101.3). It sends
  one `scroll` op to `"end"` with the card's first frame, which moves that
  text box alone. Proven in a fixture sandbox (Tern 0.9.18): on the phone
  the bubble is already cut at the top in the card's first open frame and
  the header never leaves the screen; on the Mac five steps 180 ms apart
  show no jam and no content jump; a long response opens with the cut
  bubble (71 px), and a click opens it (158 px) and cuts it again. Not
  checked on the iPhone.

## Changes in 0.103.0

- **The send controls draw Tern's `send` icon** (user, 2026-11-13: "i want to
  replace the up arrow on all send buttons with the tern send icon"). The
  reply field's round button, the glyph that breathes while a reply goes and
  rises at `sent`, the card-state glyph of a send on its way, the dialog
  button's wait glyph and the new-agent form's start button all draw the
  paper-plane `send` glyph instead of `arrow-up`, which keeps its other
  meanings (move up, bring back, the carry line). Proven in a fixture
  sandbox: the reply button and the start button show the paper plane
  (shots of both); tests pin the glyph name.

## Changes in 0.102.0

- **The peek's reveal order is 0.100.4's again, restored** (user,
  2026-11-13: "peek was working for non-handoff responses prior to your
  work. so something seems to have gone awry in your work. maybe you made
  wrong inferences at an early point"). 0.100.5 flipped the order — the
  card's place before the anchor — on a sandbox reading that was wrong:
  the anchor first makes the peek land with the card's FIRST paint (no
  scroll after the open), and the place one frame later returns the lane
  within a frame, exactly as 0.100.4's comment already said it did
  ("sandbox, 2026-11-09"). The chain 0.101.1–0.101.3 built on the wrong
  reading — the anchor 120 ms late, a corrective place after it, a
  content-height gate — is gone, and with it the late place that also
  moved the open card off the carousel's own end position (the user:
  "card position not vertically central", "cards too tall so the bottom
  can't be read"). What stays of 0.100.5 is its real fix: the crew card's
  anchor names the picked member, so a crew card opens at its member's
  response too. Verified in the sandbox (2026-11-13, frame captures): the
  peek is in the card's first frame — the prompt bubble never shows whole
  then jumps; a step to a short card moves nothing; the open card's
  position holds at +800 ms; four quick steps 90 ms apart end settled
  with no jam (tern-bug-notes item 30, corrected).

## Changes in 0.101.3

- **Switching cards no longer jams the open card at the lane's top**
  (user, 2026-11-13: "switching cards still occasionally gives a janky
  movement of the card to the top and back down, especially when moving
  quickly on the phone"). A `"start"` reveal aligns its target at the start
  of every scrollable ancestor, so the peek's anchor scrolled the card's
  text AND the lane, and the card sat jammed at the lane's top with its
  header cut until the next reveal put it back. Three changes: the anchor
  is skipped outright on a card whose text box shows all of its content
  (the estimate overcounts, so a skipped card truly fits — the peek is a
  no-op there anyway); the corrective place follows the anchor 60 ms
  later, one frame of jam instead of four; and every reveal timer checks
  the open card it was armed for still owns the open, so a quick step
  never fires the card you just left (sandbox, 2026-11-13: quick steps
  over short cards show no movement at all; a long card, a crew member
  and a narrow window all keep the peek; tern-bug-notes item 30).

## Changes in 0.101.2

- **The phone opens in its own layout again** (user, 2026-11-13: "when i
  first open i mobile i see a desktop view with three tiny compressed columns
  for about 10s - a major regression"). 0.101.0 drew every width from the
  pane's size, which the host learns from Tern, and when the iPhone takes the
  pane the host keeps the Mac's size until its next render (in a sandbox the
  first frame after a wide window turns into the phone client shows the wide
  layout; on the iPhone it lasted about 10 s). The `@media` blocks are back
  as they were in 0.100.6, so each device lays the roster out for its own
  window at once. The pane classes now only add the 1100 and 900 px layouts
  to a pane that narrow in a wider window (`pw-1100`, `pw-900`; a generated
  copy of each such block, `tools/pane_css.py`, checked by
  `tests/styles.test.sh`), so a roster beside a shell still shows the two
  stacks. A pane narrower than 640 px in a wide window now shows the two
  stacks, not the one row (0.101.0 gave it the one row; 0.100.6 the wide
  layout). Styles as loaded: 227881 bytes.
- **The carousel on the phone** (the user: "the carousel isn't doing next/prev
  smoothly any more"): not reproduced. In a sandbox's phone client, frames of
  pip taps (next, next, back) change the same way in 0.100.4, 0.100.6,
  0.101.0, 0.101.1 and this release: one roll over about six frames, then
  still. The likely link to 0.101.0 [not proven]: the Mac and the iPhone
  share the pane and its size, so with every width read from the pane the
  phone could get the wide layout in the middle of a step; with `@media` the
  phone's layout cannot change that way. If a step still janks on the
  iPhone, it is not the layout.
- Checked in fixture sandboxes: after a 1728 px window turns into the
  phone client (402 × 874) the first frame shows the phone layout, as in
  0.100.6 (0.101.0's first frame was the wide layout). The rects of the
  lanes, cards, one row, dock, rail, sheets (settings, keys), the new-agent
  form and the projects view at 1280 × 860, 1060 × 860, 900 × 860, 760 ×
  900, 600 × 900, 1280 × 470 and in the phone client at 390 × 844, 402 ×
  464 and 874 × 402 are the same as 0.101.1's (379 lists); against 0.100.6
  only the split differs (two stacks, not four columns) and the open card
  at 1280 × 860, which 0.101.1 places 44 px lower (its reveals, not the
  layout). Not checked on the iPhone.

## Changes in 0.101.0

- **The layout follows the roster's pane, not the window** (user,
  2026-11-12: "isn't it correct that responsive layout should adapt to pane
  size, not window size? test if it helps"). Tern's `@media` sees only the
  window, so a roster beside a shell in a 1728 × 1050 window (835 px) got the
  four columns of a wide window: the context card's text one letter a line,
  the key hints cut. Now it gets the two stacks, as an 867 px window does,
  and at 404 px (a third pane) the one row and one lane of a narrow window.
  The roster puts its pane's width classes on the root of the main view, the
  dock and the sheets (`pw-wide` over 136 columns, `pw-1100` at 136 or
  fewer, `pw-900` 111, `pw-640` 77, `pw-520` 62: the columns a full tab has
  at those window widths, 7.8 px a column at Tern's default font), and every
  `@media (max-width: …)` block is now the same rules under
  `:where(.pw-…)`, which adds no specificity, so each rule keeps its weight
  and place (`tools/pane_css.py`; `tools/carousel-css.py` writes the
  carousel's through it, and its wide layout now sits under `pw-wide`, so
  the two stacks no longer undo it). Heights stay `@media (max-height:
  500px)`: the phone's keyboard changes them, and CSS sees that before a
  render. One rule stays on the window: the one that drops Tern's own
  region padding on a phone. The classes change one render after the pane
  does (a split, a closed pane and back to a full tab were checked).
- Styles as loaded: 218777 bytes (217800 before): the class conditions cost
  the bytes the carousel's undo saved.
- Checked in fixture sandboxes, this release against 0.100.4: the rects of
  the lanes, cards, one row, dock, rail, sheets (settings, keys), the
  new-agent form and the projects view are the same at 1280 × 860, 1060 ×
  860, 900 × 860, 760 × 900, 600 × 900, 1280 × 470 and in the phone client
  at 390 × 844, 402 × 464 and 874 × 402 (270 rect lists, no difference);
  `tools/shots.sh` and its steps differ from 0.100.4's run only where two
  runs of 0.100.4 differ (scroll and animation frames). In a 1728 × 1050
  window split with a shell the roster shows the two stacks
  ([shot](docs/split-beside-shell.png)), with a third pane (404 px) the one
  row, and closing the other panes gives it the wide layout again. Not
  checked on the iPhone.

## Changes in 0.100.5

- **Show its folder in the Files pane** (user, 2026-11-12: the git block "is
  no use for non-git projects"): a card menu entry that shows Tern's own Files
  pane, the file tree, at the agent's folder. The agent's pane comes forward
  and takes the focus, then the window half runs Tern's built-in `files`
  command (`cx:command("files")`); the Files pane lists the focused block's
  folder, so it shows the agent's. A root pinned in the pane stays pinned, and
  an agent of another window refuses before the view moves (`no Files pane: no
  pane … in this window`). Proven in a sandbox with a real omp agent: the pane
  showed with the agent's folder as its root. Not proven: the phone (the entry
  reaches the Mac's window half from there, as the git block entry does).

## Changes in 0.100.6

- **Only the asker says `from` after an answer** (user, 2026-11-12: "both
  HOME and THUMB show "started by" each other on their radar card"). HOME
  asked THUMB (`expects_reply`) at 13:56:19; the two were one crew while HOME
  waited. THUMB replied at 14:02:44 (`reply_to`, no reply asked), and the
  reply started HOME's turn. THUMB worked on for 77 s. The crew rule did what
  it says: a delivered reply that asks nothing back ends the wait, so the crew
  ended and each agent got its own card. Both `from` marks were true (HOME's
  question started THUMB's turn, THUMB's answer started HOME's), but
  together they read as a loop. An agent that has answered its sender in this
  turn (a handoff with `reply_to` set to the id of the handoff that started
  the turn, or with no envelope id, any message back to the sender since the
  turn started) now drops its `from` mark: the rest of its turn is its own.
  The crew rule and `links_v1` are unchanged.
- Checked with `bash tests/run.sh` (new checks in view_agents; the answer
  check failed on 0.100.4). Not checked in a sandbox: the mark looks as
  before, and only when it shows changed.

## Changes in 0.100.4

- **A side question with no answer says so** (user, 2026-11-12: "the /btw
  response never came through (on the TABS session)"). omp saved TABS's
  `/btw` recap as `complete` with an empty answer, 11 s after it was asked
  while the agent worked; the card showed the question and nothing more. omp
  18.19 runs a side question with the agent's tools and keeps only its text,
  so a reply that is only a tool call or only thinking is empty (which one
  TABS got is not known: omp logs nothing of it). The card now says
  `no answer`; ask again.
- **Follow-ups show on the card.** omp 18.19 keeps a follow-up asked in its
  BTW sheet in the topic's `followUps`; the card read only the first turn and
  read a finished file once. It now shows the latest turn and reads a
  finished file again every 5 s (`Btw.AGAIN_S`). Seen in a sandbox with a
  real haiku omp: a follow-up asked in the sheet, and one added to the file
  while the card was open, both showed.

## Changes in 0.100.3

- **A message after `/btw` goes through** (user, 2026-11-12: "When I use
  /btw in Agent Radar any subsequent message gets a error saying it couldn't
  confirm the message went through and then if I check the actual pane the
  BTW window is still open and blocking the message"). Under Tern, omp's
  `/btw` answer opens as a modal "BTW history" sheet in the pane; Tern held
  a message to the idle agent until the sheet closed, so the card said
  "delivery not confirmed". Every send from the card now presses the
  sheet's Close first, in the same call (`radar.btw_close`, window.luau
  `close_btw`). A running answer keeps running and stays on the card.

## Changes in 0.100.2

- **The left thumb keeps the back arrow on the left** (user, 2026-11-12:
  "the left thumb mode moved the back arrow to the right side of the field.
  back arrows should stay on the left"). The Thumb setting mirrors the one
  row's closed set, but the open row (‹ and the search, and step 1 of the
  new-agent form) keeps its order: back stays at the left of the field.

## Changes in 0.100.1

- **The left rail sits hard against the edge** (user, 2026-11-12: "theres
  a gap between the screen edge and the rail thats larger than the right
  side gap in the opposite mode"). With the left thumb the rail's bar is
  3 px from the block's edge, as on the right, upright, on its side and with
  the keyboard up, and the card gets back its 10 px. Tern 0.9.18 still keeps
  the screen's left 20 px for its back swipe, so the rail reaches 10 px
  farther in: its taps land from x 20 to 42, as before.

## Changes in 0.100.0

- **Icons, one family** (user, 2026-11-12: "improve the icons ... any
  inconsistencies or mixed semantics? and icon upgrades available for a
  more premium look?"; then "land directly after you check the visuals").
  Every mark that was a Unicode glyph is now one of Tern's icons, in the
  stroke of the other controls: the reason and request-group icons on the
  pill and the arrival banner (see the table under **Palette**), the to-do marks (check, chev-r,
  slash-circle, minus, and a ring for pending), the draft and note pens, the
  crew's `tree` (it was ⑂, a git branch's look) and the ask marks' checks.
  `finished` and no reason are a dot.
- **The lane toggle's working mark** (the user: "use the tern loader when user
  is not on working pane and agents are working. else a static variant"):
  Tern's starburst spinner, as a working card's lamp, while agents work;
  the starburst held still (`✳`, muted) at none; on the working lane its
  word, as before. The hold sheet's rows, which take an icon name only, show
  working as `run`. Reduced motion holds the spinner on its starburst.
- **Find on the phone is a round magnifier**, like ＋ and the view switch
  (the user: icons "might look better than text" than `find/filter`); a kept
  filter shows a funnel and its text with its ×. The Mac's pill leads with
  the magnifier (or the funnel) before `find/filter`, as **＋ new agent**
  leads with its plus.
- **One meaning per icon:** `refresh` meant working, a stuck step and the
  settings' Reset; now a stuck step is `octagon-alert`, a long step `timer`,
  and Reset `revert`. `pause` is idle only (waiting is a hand); the idle
  tiers are `sun` (warm) and `pause` (cold), not `timer` and `clock`. The
  view switch's way to the projects is a folder, not `columns` (which drew
  the lanes). The fleet is `stash` (`layers` was also the model option's).
  The palette's settings command is `sliders`, as the row's, and "next idle
  agent" is `pause`, not `check`. The project page's ask-an-agent fix is
  `sparkle`, as the Bases page's ask-your-agent button (`sparkles` is not in
  Tern 0.9.17's icon set). `pencil` and
  `warning` became Tern's `pen` and `warn`.
- Styles room for it with no visual change: some long CSS comments are
  shorter (styles 253881 bytes).
- Checked in a fixture sandbox at 1280 × 860 dark and light, 760 × 900,
  390 × 844 (phone client) and 874 × 402: the `palette` scenario's pills,
  the spinner and the still starburst (`calm`), a kept filter, an answered
  ask mark, the lane toggle's hold, the `landing` banner's icon, and
  `tools/shots.sh`. The reduced-motion rule's frame, applied without its
  media query, holds the spinner on `✳`; the media query itself and the
  iPhone were not checked.

## Changes in 0.99.0

- **A card that comes into the needs-you lane while you look at it is
  easy to see and one thumb tap away** (user, 2026-11-11 and 12, the
  landing prototype, design F with a 6 s hold: "build F/6s, deploy"). Its
  header shows in the colour of its reason (the colour its pill and its rail
  pip have), not in the accent, which still says which card has the keys
  ("currently it's animated with the same active border colour as the
  active card"). A sheen crosses the header, its pip grows and rings twice,
  and a flourish shows its class: fire for omp's question with a warm cache,
  sparkle for a classified decide, tell or sign in, or an offer, a tick for
  done, a shake for failed or stuck ("one coming in warm with a question in
  orange could have a little bit of a fire. Something else might have a
  little sparkle or green tick").
- **The banner** ("a shorter, like half phone width banner that appears on
  the next card header … on the left side it would be above the active card
  and … on the right it would be below"): half the header of the card under
  the open one, left for a new card above the open card, right for one
  below; the header keeps its title and pill in the other half. It shows the
  new card's mark, title and reason and a line that runs out over 6 s; a tap
  opens the card. Both sides can show at once; on one side the oldest shows
  and `+N` counts the others, which follow. With no card under the open one
  the banners hang above the open card's context line (clear of the reply
  field and quick replies); with no card open, at the lane's foot.
- **The next card itself** ("perhaps there should be no split"): a card that
  lands right under the open card gets no banner. Its own header takes an
  edge and a wash in its tone, `new` before its pill and the 6 s line.
- **Tap guard** ("how can we avoid an accidental mispress?"; "should the
  guard be applied to the rail as well?"). A tap does what the screen showed
  half a second before it:
  - While you tap or press keys, a card that would come into the needs-you
    lane keeps its last place until 1 s after the last one (20 s at most);
    the rest of the list comes in at once. So the rail's pips, the headers
    next to the open card and the tab's count hold still under the thumb.
  - A banner shows only after 1 s without a tap, key or card change, and
    its 6 s start then. For its first 0.5 s it takes no taps: a tap reaches
    what is under it. It keeps its card while it shows, and takes taps
    through its way out and 0.3 s after.
  - A banner whose header moves (a step, or a card that lands under the open
    one) or that a field, search or sheet hides waits for a still lane again,
    unless its 6 s are over. When a list change (not your input) moves it,
    its tap area stays where it was for 0.5 s, so a tap already on its way
    opens its card. The right half hides the header's snooze and ×, which it
    would move under the thumb.
  - The banner covers the next card's header row only, also where a wider
    lane shows the card's text under it, and it shows on a crew's card too.
- The projects view keeps the accent slide-in for a new card.
- Styles room with no visual change: comments in nine style files are
  shorter (14.5 KB), so `arrival.css` fits under Tern's limit
  (`tests/styles.test.sh`). `lib/arrival.luau`; tests in
  `tests/arrival.test.luau`; a `landing` fixture scenario (five agents end
  their turns over 35 s).
- Checked in a fixture sandbox (Tern's phone shell at 402 × 874, dark and
  light, signal and multicolour; 1280 × 860 and 760 × 900 dark): each arrival
  of the scenario, the last card open (the banner above the context line) and
  no card open (the lane's foot); scripted taps: eight steps on the rail and
  eight on the headers while a card landed all opened the card aimed at (the
  card came in 1.3 s after the last tap), a tap 0.13 s after a banner showed
  opened the card under it, at 0.65 s the new card, 0.39 s into its way out
  the new card, 0.96 s the card under it. A review found five faults, all
  fixed (three with a test): a moved banner's tap area, a render timer that ran
  before a second deadline in its 50 ms slot, a crew card that dropped the
  banner, a banner that covered half of a taller card, and a held crew
  card counted twice. Not checked on the iPhone, with reduced motion, on a
  real crew, or with a real omp. With the phone on its side the lane shows
  only the open card, so the next card's header and its banner are out of
  view (the pip and the marks still show). On the Mac's one-line header the
  fire's flames are cut at the top.

## Changes in 0.98.0

**Bases are domains.** User, 2026-11-12: "the new agent feature really begs
some form of base or grouping of projects, I think, for most users. The
current flat structure is potentially going to overwhelm or frustrate users
that are used to having groupings in Claude and ChatGPT." A base, the folder
a new project goes in, is now a domain of the shared agent-domains registry
(`${XDG_CONFIG_HOME:-~/.config}/agent-domains/domains.json`, contract version
1 with amendment 1, `~/@dev/agent-domains/CONTRACT.md` at `57d6ddb`), which
the omp side and your own scripts read too. The first path of a domain is its
base. Set up in two places only:

- **The new-project step**: the bases are pills over the name; the one used
  last is chosen, `⇥` (`⇧⇥`) or a tap picks another, and the folder line
  follows the pill. In list mode a **+ folder** pill turns the name into a
  path; `⏎` adds it as a base and chooses it. A path from `/` or `~` is used
  as typed. With no bases at all the step is as before (one folder).
- **Settings › Bases** (`3`): a mode switch. **a list**: one line per domain,
  its name and its base folder as fields (a rename removes the `from` mark),
  the projects and omp sessions it holds, its other paths and the omp side's
  grants and limits, ↑ ↓, a trash with undo, an add line. **a pattern**: a
  small regex dialect (`lib/rx.luau`) over Radar's own walk of the home
  folder (breadth first, 3 levels, at most 2000 folders; no hidden folders, no
  `~/Library`, no `node_modules`, never inside a git repository), checked and
  previewed; `⏎` writes its folders as domains marked `"from": "pattern"`.
  Mode, pattern, description and the base used last are Radar's keys,
  `editors.agent-radar` in the registry.
- **Ask your agent** (both modes) runs your own omp in the background with
  Radar's hidden prompt and your text, and its JSON reply fills the list or
  writes the pattern; **continue in a pane** resumes that session in a tab
  and the page follows the reply file it writes. Round 5 of the prototype
  sent a listing of the home folder, hidden file names included, to the model
  provider; now the run cannot look at the disk: the prompt carries Radar's
  walk with the omp session counts (only folders with a repository or a
  session below them, plus the home folder's own names), omp runs with
  `--no-tools --no-extensions --no-skills --no-rules --no-context-files
  --approval-mode always-ask`, in an empty folder of Radar's data folder, with
  an overlay that makes `/` a restricted folder (so the user's MCP tools,
  which stay listed, need an approval print mode cannot give), and ages are
  days, so the prompt is the same all day. Your text goes after `--`, and
  each `@` that omp would read as a file mention (at the start, or after a
  space, a bracket or a quote) gets a word joiner before it: omp reads an
  `@path` in a message into the prompt even with `--no-tools`. Capped at 120 s and $0.25. One real
  run on the user's home (sandbox, temp registry): 10 s, $0.058, one request, no
  tool call, the session file lists no built-in tool.
- **Writing** follows the contract: only domain names, `paths`, `from` and
  `editors.agent-radar` change; every other key (and the key order) is
  written back as found (`lib/ojson.luau`). `tools/domains-write.sh` takes the
  lock (`mkdir`, its pid, 2 s of retries, a dead pid's lock removed through
  `.lock.break`, never by age), checks the file is still the text Radar read
  (else Radar reads and changes again), and renames a temp file from the same
  folder over it. A held lock shows its reason under the row. `"owner":
  "hand"`, another version or text that is not JSON: read only, with why.
- **Seeding**: the old **New projects folder** setting and `AGENT_RADAR_ROOTS`
  show as pending bases until your first change writes them (named after the
  folder, `"from": "seed"`) and `editors.agent-radar.seeded = 1`; a domain you
  delete never comes back. Radar does not import `~/.omp/agent/domains.yml`
  (the agent-domains CLI does).
- **The repos layer** reads every domain's folders.
- General's **New projects folder** row is gone (Bases replaces it); a saved
  value is now only a seed.
- Launch does not change: omp resolves the domain itself.
- Tests: `tests/domains.test.luau` runs every case of the vendored
  `which.json` (25), `registry.json` (11) and `seed.json` (11)
  (`tests/fixtures/agent-domains/`, commit in `CONTRACT_COMMIT`);
  `tests/domains_file.test.luau` and `tests/domains_write.test.sh` cover a
  live lock, a dead lock, a change between two reads, `owner: "hand"`, the
  seed marker and the sandbox guard; the real
  `~/.config/agent-domains/domains.json` is checked untouched. A sandbox
  (`AGENT_RADAR_FIXTURE`) uses the registry only when `XDG_CONFIG_HOME` is a
  temp folder, and `AGENT_RADAR_BASES_HOME` may give it a fake home.
- Not proved: the phone (a Mac window in Tern's phone shell); continue in a
  pane in this release (the verb and command are built; the pane run was
  proven in prototype round 4); a symlinked registry (tern.fs reads it as not
  readable, so it shows read only).

## Changes in 0.97.1

- **New default actions reach saved lists** (user, 2026-11-12: "is there
  any way we can maintain this … with users with custom lists?"). The
  settings now record which revision of the defaults the saved list knew
  (`actions_rev`); a list from before gets each later default once, after
  the default before it (else at the end), unless it has that button text
  or prompt already. A default removed after that stays removed.
- **advise** is now **advise me**: it reads as what you say to the agent,
  as **you decide** does.

## Changes in 0.97.0

- **Close with an undo, not a sheet** (user, 2026-11-12: "prototype a
  version that closes without a confirmation prompt, but instead shows an
  undo toast/banner momentarily"; of the prototype's designs, "I prefer B";
  "6s"; "maybe only the working lane should have a confirmation prompt").
  The × (and `x`, and the menu's close) on a card in needs you, idle or
  fleet folds the card at once to one line where it was: its title and
  **Undo** over a line that drains for 6 s. The next card opens. Nothing goes
  to the window until the 6 s end; Undo (the button, `u`, or ⌘Z while no
  field has the keys) sends nothing and opens the card again. Closes in a
  row share one clock that each close and undo start again, so five closes
  and five undos send nothing, newest back first. A held card is out of
  `j`/`k`'s order, and an undo clears a search that hides it. A working
  agent, a background agent, a crew's card and the projects view keep the
  close sheet. A roster that reloads within the 6 s drops its held closes
  (the agents stay open).
  `lib/close_undo.luau`; tests in `tests/close_undo.test.luau`.
- **`x` closes in every lane; `X` is gone** (the user: the idle lane's shift+x
  "should be the same as the other lanes"). `x` was the needs-you lane's
  close and `X` every other lane's.
- **Counts drop a card on its way out** (the user: "drop held cards from the
  counts too"). A lane's count, the open card's `N of M`, the phone's lane
  toggle and the idle lane's rail drop a held or folding card at once and
  take it back on an undo (`Model.settled`).
- Checked in a fixture sandbox at 1280 × 860 and 402 × 874 (phone shell):
  `x` on a needs-you card (count 7 → 6, `1 of 7` → `1 of 6`, rail 7 → 6),
  `x` in idle (idle rail 3 → 2, `u` back to 3), ⌘Z, the working card's `x`
  (the sheet), and a held close sent 6 s later. Not checked on the iPhone or
  with a real omp.

## Changes in 0.96.0

- **Yes and no only where they answer** (user, 2026-11-12, after "yes" to
  a question that asked to keep or remove a link). The classifier now says
  what answers each request (`answer`: `yes_no`, `choice` or `open`; a new
  field in its schema, which keeps the categories as they were). One
  request that is a pick between options hides **yes** and **no** and
  shows two new defaults in the new state **choice**: **you decide** ("You
  decide: pick the option you recommend and go ahead.") and **advise me**
  ("Which option do you recommend, and why? …"). One open question shows
  neither. A request with no `answer` (the phrase rules, a turn classified
  before 0.96.0) keeps **yes** and **no**. Checked with the
  default model (GLM 5.3) on 10 one-request turns written for the check:
  10 of 10 answers as expected (4 yes or no, 4 choices, 2 open), the
  categories unchanged. This is not the 400-turn study: the study found
  that the kinds cannot tell a permission from a choice, so a wrong
  `choice` on a real turn is possible.
- **The asks tray** (0.95.1): one request marked in the reply has no tray
  (the bar's yes answers it); with more, the tray is folded until the
  first tap on a mark, and its head says "3 questions (1 answered):".

## Changes in 0.94.3

- **The rail drops a leaving card's pip at once** (user, 2026-11-12: "the
  rail pills don't update immediately"). A card that folds away (a close
  you confirmed, or a dismissal of a card that is not open) kept its pip
  until the next list moved it on. Now its pip goes as the card folds, and
  it comes back with the card when the act is refused. The open card keeps
  its pip while a dismissal folds it, since the rail shows only with an
  open pip. Checked in a fixture sandbox at 1280 × 860 by counting the
  needs-you rail's pips: a close went from 6 to 5 at the confirm, and a
  dismissal of the open card kept 7 until the list showed 6 (no blink).

## Changes in 0.94.2

- **A closed card leaves at once** (user, 2026-11-12: "a slight delay on
  closing before the card disappears"). The card stayed until omp had
  exited and the next list dropped the agent. Now the confirm in the close
  sheet slides the card out as a dismissal does (`is-leaving`), and the
  next card opens then, not at the window's answer (0.94.1). A refused or
  failed close brings the card back, and the dock says why; the card shows
  again also when 4 seconds go by after the window's `done` with the agent
  still listed. Checked in a fixture sandbox at 1280 × 860 (a shot 150 ms
  after ⏎: the card already gone and the next one open, for a middle and the
  last needs-you card and an open working card); not checked with a real
  omp, on the iPhone, or with a refused close.

## Changes in 0.94.1

- **Closing the open card opens the next one** (user, 2026-11-12: "the
  next card in the queue should automatically become active" after the
  close ×). The window's `done` for a close used to clear the open card, and
  it comes before the list drops the agent, so the selection moved on but no
  card was open. Now, in the agents view, the card nearest the closed one in
  its lane opens at that answer (the next one, or the one above when it was
  the last), as after a dismissal. A crew member's close already showed the
  crew's next need. The projects view still closes the card in place. Checked
  in a fixture sandbox at 1280 × 860 (`x` then ⏎ on a middle card, the × then
  ⏎ on the last one) and 390 × 844 (a crew member's ×); not checked on the
  iPhone or with real agents.

## Changes in 0.94.0

- **A widget for Tern 0.9.17's widget bar**, `agent-radar/queue`: the
  queue's length, its head with its reason and the head's cache minutes
  (`4 need you · W3 dialog · 4m`), a ring of the head's warm cache life, the
  error tone for a failed turn in the queue, and a click to the head. See
  [The widget](#the-widget). The status segments are unchanged.

## Changes in 0.92.0

- **A setting for the new projects folder** (user, 2026-11-12: "yes add
  it"). General settings has a last row, **New projects folder**: a text
  field for `~`, a path from `~/` or a full path (trailing slashes go; any
  other value is refused with its reason under the row and not saved). A
  plain name in the new project field goes there, and the repos layer reads
  that one folder. With the row empty, the first folder of
  `AGENT_RADAR_ROOTS` counts, else the home folder; the row says which
  (`now: ~ (the home folder)`, `now: ~/@dev (from AGENT_RADAR_ROOTS)`,
  `now: ~/@dev (set here)`). It is `project_root` in the `settings` kv
  value, shared by every window. A sandbox still makes new projects in its
  own folder under /tmp.

## Changes in 0.91.2

- **A new project goes under the home folder** (user, 2026-11-12: "new
  projects in radar default to @dev, which should only be for me. default
  to home folder"). With no `AGENT_RADAR_ROOTS`, a plain name in the new
  project field makes `~/<slug>`, not `~/@dev/<slug>`, and the repos layer
  reads git repos one level under the home folder. Set
  `AGENT_RADAR_ROOTS` in Tern's environment to keep another root.

## Changes in 0.91.1

- **yes sends `yes`** (user, 2026-11-12: "does it make more sense to
  remove the guess chip, and have yes quick reply always just be
  \"yes\"?"). The default **yes** sends `yes`, not
  `Yes, go ahead: “<question>”`, so the button sends what it says, and the
  `guess` chip is gone. `{ask}` is gone too: a saved **yes** with 0.91.0's
  prompt sends `yes`, and any other action loses the placeholder with the
  colon or dash before it.
- **Yes and no stay off for two or more requests** whether the marks are
  on or off and the card is open or closed: before, they left the row only
  while an open card drew marks.

## Changes in 0.91.0

- **Quick actions** (user, 2026-11-11, after the quick prototype: "card a,
  settings p", "add your recommendations"; then "what happened to that?"
  about the parts 0.90.0 left out). The four quick replies and three steer
  chips are one list of actions: each has a button text, what it sends,
  the states it shows in, and for text how it goes to a working agent (now,
  as a steer, or after its turn through omp's follow-up queue). A card shows
  the actions whose states hold, in one row that scrolls sideways; a chip on
  a button's corner flags `btw`, another command, `steer`, a clock for a
  send that waits for the turn's end, or `guess`. 12 defaults, several from
  Anthropic's "Prompting Claude Fable 5.2". See **Quick actions** under the
  card. The Replies page is settings P: what a card shows in each state,
  then one line per action with `↑` `↓` (and `⌥↑` `⌥↓`), a trash with
  undo, **defaults**, and in the edit the states as chips, omp's notes on a
  command and an ⓘ. 0.90.0's slots migrate once (the defaults, then each
  slot you changed).
- **Yes and no step aside for the marks:** a card that marks two or more
  requests on its reply leaves out the actions that show only when it asks.
- **`{ask}` never agrees to half a sentence:** the classifier's quote, cut
  at the list's 160 characters, ends at its last sentence end, or the
  action goes without it. A question the phrase rules found goes without
  the quote too, marked `guess`.
- **The feed lists omp's extension and skill commands** (`commands`,
  omp/FEED.md), and the list carries their union, so the settings warn when
  an action sends a command no omp here lists. omp's API leaves out command
  files, so the warning says one may still add it. A running omp loads the
  feed's new field after a restart.
- **Long reply** reads the feed's whole length of the final message
  (`turn.last.final_chars`), not the card's message that the list cuts.
- **Styles room:** about 15 KB of CSS comments shortened and three dead
  rules removed (no visual change; compared pixel by pixel in a fixture
  sandbox), plus the old slot rows' rules. The styles total about 252 KB,
  under the test's 8 KiB margin again.
- Checked in a fixture sandbox (scenario `actions`, one agent per state):
  Mac dark, the phone size and the phone client; the sends (⌃1 "yes" with
  its quote, "then test" to omp's queue, `/handoff` held for the turn's
  end); the Replies page's edit, states, save, trash and undo, `⌥↑` `⌥↓`
  and defaults; the classifier off. Not tried: the iPhone, and a real omp's
  answer to each action.

## Changes in 0.90.0

- **What a reply asks, marked on it** (user, 2026-11-11: "draw the
  questions onto the actual model response … The user can tap it and that
  opens a little pop-out to answer"; "build it. gated in settings, default
  on (if classifier is on)"). The open card marks each request the
  classifier found where the reply says it, with a numbered badge; a tap
  opens its answers in a small card under the mark, and a pick writes a
  numbered line into the reply field, which goes only when you send it.
  The requests leave the card's top for a tray over the bar (how many,
  how many answered, next ›, your call on all, and those the reply does
  not hold word for word). New setting **mark what a reply asks**, on by
  default, and only while the classifier is on. The window now keeps the
  classifier's `need`, `required` and `only_user` for each request (it
  dropped them). See **What a reply asks, marked on it**. Built from the
  quick-actions prototype (branch `prototype/quick`, rounds 7 and 8).
  Checked in a fixture sandbox, Mac dark and light and the phone size;
  not on the iPhone.
- An open settings sheet saved before a reload comes back only when the
  settings have the same rows: the new row moves every row after it, and a
  quick reply's edit restored by its old row number would have saved into
  another slot. A sheet saved by an earlier version closes once.
- The styles total 258,896 bytes: under Tern's limit of 262,144, but
  `tests/styles.test.sh` keeps failing on its 8 KiB margin, as it did on
  0.89.6 (254,807 bytes).

## Changes in 0.89.6

- **The active card's cache bar is full height again** (user, 2026-11-11:
  "the indicator line is now too thin"). 0.89.5's 2 px ring covered the top
  2 px of the 4 px bar. With the cache line on top, the active card's bar now
  sits under the ring, and its header moves back up behind the bar, so the
  header does not shift. The bar is 4 px on every card. Checked in a fixture
  sandbox, dark and light, at 1728 × 1050; not on the iPhone.

## Changes in 0.89.5

- **The active card's ring is one line** (user, 2026-11-11: "the prior
  error is back now. youd need to zoom in to see the double border"). The
  ring was two 1 px lines: the card's border and a line laid inside it
  (`::after`). On straight edges they met with no gap, but each corner drew
  two anti-aliased arcs with a dark seam between them. Now `::after` draws
  the whole 2 px ring and the card's own border is clear (the fill stops
  inside it). This was on every active card since 0.86.0. Checked zoomed in
  a fixture sandbox, dark and light, at 1728 × 1050 and 390 × 844, with the
  cache line under the title and on top; not on the iPhone.

## Changes in 0.89.4

- **The active card's cache bar looks like a cache bar again** (user,
  2026-11-11: 0.89.3 tinted the bar's track the ring colour, so the empty
  part became solid border and the bar lost its look). The active card keeps
  its 2 px ring over the grey bar, as in 0.86.0. Other needs-you cards keep
  the 0.89.3 fix: with the cache line on top, the bar is their top edge, with
  no border line over it (in Spotlight the active card too). Checked in a
  fixture sandbox at 1728 × 1050 and 390 × 844; not on the iPhone.

## Changes in 0.89.3

- **One top edge on a needs-you card with the cache line on top** (user,
  2026-11-11: "in radar i get a double top border on the first card in a
  lane"). With the `Cache line` setting at `Top edge`, the card drew its own
  1 px top border over the 4 px cache bar, and the active card drew its 2 px
  ring over it: a line above a line. 0.18.5 dropped that border; 0.79.0
  brought the setting back without the rule. Now the cache bar is the
  card's top edge, and the active card's ring closes through the bar (its
  track takes the ring's colour). The `Under the title` setting is
  unchanged. Checked in a fixture sandbox at 1728 × 1050 dark and light and
  390 × 844; not on the iPhone.

## Changes in 0.89.2

- **A form's Submit says why it did not send** (user, 2026-11-11: "in
  another session the ask reverts to q2 of 3 after i tap submit"). A
  recording of that card showed omp's own doing: the second question was a
  number field, `Load threshold, as a multiple of the core count`, holding
  `set a pretty high bar`; omp's Review said `1 answer needs a fix · Submit
  opens the first`, and its Submit opened that question again, as omp does
  for a field that fails its check. The card showed neither why nor the
  notice's warning. Now:
  - The card reads omp's error under a field (role `omp.ask.error`,
    `Enter a number`) and shows it under that field in the error colour.
  - The Review's notice is in the warning colour when an answer needs a fix.
  - The card's copy of the form checks every field at Submit as omp does
    (`required`; a number field's number, `min` and `max`; `minlength`,
    `maxlength`; email; a URL's scheme; `lib/form.luau` now keeps those
    attributes): it opens the field that needs a fix at once with omp's
    words, and a change to the field drops them. A field with a `pattern`
    (a JavaScript regular expression) leaves the Submit to omp.
  - Other… on a radio clears its options in the copy, as omp does.

Checked in the fixture sandbox (`form`; the fixture's Submit now checks a
number field and a required one as omp does): `lots` in Days put the
Review's notice in the warning colour, Submit opened question 3 with
`Enter a number` under Days at once and still 6 s later, and `14` cleared
it, set the Review to `All set` and sent the form. Not checked: the phone
and the light theme for the new error line (it reuses the call stream's
failure text style), and a real omp's error node (read from omp 18.18.8's
source, not a capture).

## Changes in 0.89.1

- **A ticked box no longer flips back for a moment** (user, 2026-11-11,
  answering a three-step form on the iPhone: "sometimes i toggle a box and
  it switches back"). After an answer the window read the pane again only
  until the dialog first changed. omp may draw an answer's change, or two
  answers sent back to back, over more than one frame, so the list could
  stop at the first of two ticks; the card's copy then waited for the
  second tick, gave up after 2 to 3 s and showed omp's older dialog (the
  box unticked) until the next poll ticked it again. The window now reads
  the pane through its whole schedule after an answer (about 2.4 s) and
  stores the list each time the dialog changes, and the copy waits 4 to 5 s
  (`Eager.SETTLE_S`) before an older dialog may replace it.

The cause is my reading of the code, not a reproduction: the fixture draws
every answer at once, so a sandbox cannot show omp's frames. Checked in the
fixture sandbox (`form`) that the ticks, Next and the Review still show at
once and still match omp's dialog 6 s later. A double tap that toggles a
box twice would look the same and is not ruled out.

## Changes in 0.89.0

- **An omp form answers on the card the moment you tap** (user,
  2026-11-11: "why check at every minute step? get the complete ask (with
  all its steps), and eagerly do it on the card, checking after. then no
  delay at any part"). The card no longer waits for omp to draw each step.
  It reads the whole form from the `ask` call in the transcript (the
  call's `html`; the new `lib/form.luau` parses it with omp 18.18's own
  rules: tabs per top-level fieldset, labels, Other, the Review's names)
  and keeps a copy of it (the new `lib/eager.luau`). A pick, a check,
  Other…, a text field's text, **next** and the Review change the copy at
  once, with no spinner, and a tap never waits for the one before.
- **Each tap goes to omp in order, and the card checks omp after.** A tap's
  record names the tab it was made on (`payload.expect`); the window sends it
  only once omp shows that tab, and the pane's later taps wait behind it
  (`lib/actions.luau` `act_answer`; refused with why after 3 to 4 s). Once
  every tap was taken and omp's dialog shows the same picks, text, tab and
  Review rows, the card shows omp's dialog again; if omp shows something
  else 3 s after the last tap was taken, omp's dialog wins and corrects the
  card. A refused tap drops the copy at once (`not answered: …`), and the
  window refuses the taps made after it on that copy (`payload.chain`), so a
  **next** or **submit** never goes without a tap made before it. The copy
  keeps what omp showed of each tab, so the Review shows every answer.
  **submit** still waits for omp, as before, and the copy takes it only when
  it can tell omp sends the form (no required field it has not seen, or a
  Review omp showed `All set`). A form the transcript does not hold, or that
  reads otherwise than the pane shows, is answered as before.
- **The roster learns of a new list or ack at once.** The window tells the
  roster block to look at its keys (an action event, `Contracts.WAKE_ACT`)
  right after it stored the list and its summary, or the acks, instead of
  the roster finding them at its next look (every 250 ms). omp's older
  question dialogs (no HTML) gain from this too.

Checked in a sandbox on the fixture (new scenario `form`: a three-tab form
on pane 9230; `prototype/fixture.luau` now draws omp 18.18 forms and takes
their events): each tab, the Review (`Stable`, `Lint, Docs build`, the
typed `ship it friday`) and the tick showed in the first frame after the
tap (0.02 to 0.08 s, the text read's resolution), on the Mac at 1280 × 860
and in the phone client at 390 × 844 (simulated touch); 4 s later omp's
dialog showed the same, with no `not answered`; again after the review's
fixes (Stable then Beta, Lint off and Docs build on: the Review read
`Beta`, `Docs build` at once and 4 s later). The older SHIP question
dialog moved on in 0.23 to 0.26 s (0.87.3: 0.26 to 0.40 s). The copy's
first tab equals omp's word for word for the form behind
`tests/samples/forms.luau` (`tests/eager.test.luau`). A real-mode sandbox
logged as many lost kv writes with this build as with 0.87.3 (3 each in
40 s). Not tried: a real omp's form (a Tern 0.9.16 sandbox listed no omp
while its ask was open, with 0.87.3 too), a physical iPhone, a refused tap
in a sandbox (the tests cover it), and **submit**, which still moves the
card to working when omp's state changes.

## Changes in 0.88.0

- **A slash command says what it did** (user, 2026-11-11: "if i use
  /handoff the card shows a message about something in the agents pane").
  The card read `ran in omp: what it opens is in its pane` as soon as omp
  took any command. Now the window reads omp's own surface for the outcome
  (`lib/commands.luau`, the `surface` verb): omp's refusal or failure in red
  with the text kept in the field, a compaction's tokens (`context handed off
  · 74K → 15K tokens`), a status's first sentence, a picker opened in the
  pane, a text omp sent to the model because it has no such command, and
  omp's loader while it works. See **Slash commands** above.
- **A handoff or a compaction to a working agent waits for the turn**: omp
  refuses both while a turn runs. The card holds the text with a clock and
  `after this turn`, and sends it when the agent is at its prompt.
- **`/model NAME` is refused** with a notice that names `/switch NAME`:
  omp's `/model` takes no name and sent the text to the model.
- **omp commands from the menu**: an omp card's menu hands off or compacts
  the context and puts this session on the default, smol or slow role's
  model (`/switch`); the context care card has **hand off** beside jump.

Probed first in a Tern 0.9.14 sandbox with a real omp 18.18.8 (haiku):
`/handoff` while working, `/handoff` and `/compact` on a short session,
`/handoff` on 66K tokens, `/switch`, bare `/model` and `/model haiku`, each
read from `cx.session:surface` every 150 ms (the shapes are in
`lib/commands.luau` and `tests/samples/commands.luau`). Then checked end to
end in a sandbox roster with a real omp: an idle `/handoff` showed omp's
error, a `/handoff` typed while the agent wrote a story waited `after this
turn` and ended `context handed off · 74K → 15K tokens`, the menu's smol
entry showed `Session-only model: openai-codex/gpt-6.1-terra.`, bare
`/model` showed `omp opened Models in its pane` and `/model haiku` was
refused. Not tried: the phone, and a command to an agent of another window.

## Changes in 0.87.3

- **A dialog with several steps goes on at once** (user, 2026-11-11: "in a
  radar card, a multi-step ask tool lags between steps when the user
  responds"). The card showed omp's next question only when the window's
  poll read the pane's dock again, up to 3 s after the answer: the agent
  waits for input all the time, so no `agent_state` event polls sooner.
  Now an answer that reached omp starts a chase (`Cross.chase_dialog` in
  `window.luau`): the window reads that pane's dialog 40 ms after the
  answer, then after gaps of 80, 150, 300, 600 and 1200 ms, until it differs
  from the one the card showed, and stores the list at once (a list that
  the one-write-a-second limit held back goes out when that allows). A gone
  dialog (the last answer sent it) is left to the poll of the agent's state
  change. A poll that read the docks before the chase keeps the chase's
  newer dialog (`Cross.keep_chased`). The same applies to every answer: a
  check, Other…, a note's field, an HTML form's pick or tab.

Measured in two fixture sandboxes (`busy6`, the two-question SHIP dialog,
`⌃1` on question 1, four runs each, about 0.1 s resolution): the card showed
question 2 after 0.26–0.40 s (0.35 s mean), against 0.68–1.52 s (1.16 s
mean) on 0.87.0. Not tried: a real omp's dialog, where the old wait was up
to one 3 s poll.

## Changes in 0.87.1

- **On the phone, the agents view fades into the bottom row as the projects
  view does** (user, 2026-11-11: "radar projects view nicely blurs the bottom
  nav bar, but not on agents view"). At 640 px or less the header of the card
  after the open one, at the lane's foot, fades out over its bottom 24 px.
  The lane itself still has no fade: a last or lone open card runs to the
  lane's bottom with its reply field there, and a fade would hide it. The
  cache line on that header's bottom edge fades with it.

Checked in a Tern 0.9.14 sandbox at 390 × 844 in the phone client: the
needs-you, working and idle lanes. A physical iPhone was not checked.

## Changes in 0.87.0

- **Working cards say what the agent does in plain words** (user,
  2026-11-11, on raw shell commands in the working lane: "Is there something
  more helpful that we could display here instead? … Especially for less
  technical users?"; design B of the `prototype/steps` branch). The step
  line is the open to-do, else the heading of a recent thought (models that
  write one), else the agent's recent short message (its first sentence),
  else the running call in plain words: `ssh buildbox 'bash -s' …` reads
  "Working on buildbox", `set +e; cd … && rg …` reads "Searching the code",
  `bash tests/run.sh` reads "Running tests" (`lib/steps.luau`). "Recent"
  means at most two calls came after it. The raw command is the line's
  tooltip. The open card's call lines and fold counts read the same way
  (`worked 42s · 2 reads · 1 command`), in the body font; a tap still shows
  the input.
- **A line asks for a look when a step is stuck or long**: "The same step
  failed 3 times · trying again" (the warning colour) when the running
  call's input failed three times this turn, and "One step has run for 5
  min · building the project" from 5 minutes on (the user: "raise the long
  threshold to 5 min"); a helper (`task`) call never counts as long.
- **After the last to-do, the card says what is done**: "all 7 to-dos done
  · 2 files changed · tests pass" in place of "wrapping up", from the
  files edited this turn and the last test run that ended.

The host reads these facts from the turn's stream (the feed and the
transcript) into `facts.step`; `turns_v2` drops them with the tool call
when it trims. Checked against 0.86.2 in two sandboxes (`baseline`, Mac
1280 × 860 dark and phone 402 × 874 light): the same layout, with only the
new words; the prototype's sandbox showed the stuck, long and outcome
lines. A physical iPhone was not checked.

## Changes in 0.86.2

- **The agents you left sit above the lanes in the lane toggle's hold**
  (user, 2026-11-11: "can 'agents you left' be stacked above the toggle hold
  menu? current items near the thumb, agents list above it?"). Tern opens the
  hold sheet's menu above the toggle and keeps the order given, so the lanes
  (idle, or its warm and cold tiers, and the fleet) now come last, nearest the
  thumb, and the agents you left run above them oldest first, the newest right
  above the lanes. Tern draws no separator or heading in a hold sheet, so the
  two groups show by their rows: an agent's title with its lane, or a lane
  with its count.

Checked in a Tern 0.9.14 sandbox (`busy6`) at 402 × 874 in the phone client
(simulated touch), with the right and the left thumb: the order, and a tap on
an agent's row and on a tier's row. A physical iPhone was not checked.

## Changes in 0.86.1

- **No seam between the active card's ring and its cache line** (user,
  2026-11-11, on the iPhone: "a tiny (1px?) gap between the active border and
  cache line"). The ring's inner pixel was a shadow outside the card, which a
  lane's scroller clipped along the top, and the cache line met the accent
  border with an antialiased seam at the phone's scale. The inner pixel is now
  a line laid over the card's edge (`::after`, above the cache line), so the
  ring is 2 px on all four sides, also along the top, and covers the line's
  top pixel (the cache line shows 3 of its 4 px on the active card only).

Checked in a Tern 0.9.14 sandbox (`busy6` and `baseline`) at 402 × 874 in
the phone shell with the cache line on the top edge and under the title, and
at 1280 × 860 (an open fleet card active too). The seam itself showed only on
the physical iPhone; the sandbox shows the ring over the line's top pixel.

## Changes in 0.86.0

- **The active card has an accent ring, not a wash** (user, 2026-11-11:
  "the active card is currently coloured. i want to prototype some
  alternative ways of displaying the active card and differentiating it from
  others"; design A of the active-card prototype, then "go with A and R2").
  The card with the keys keeps its own fill, so dialog options, code and the
  cache line keep their colours, and a 2 px accent ring (its border and a
  1 px shadow) runs round all four sides. A closed idle or fleet row takes the
  ring as its 1 px border; an open idle row that is not active has the
  neutral header band, and an open fleet card that is not active a neutral
  edge (it had an accent edge). A project line with the cursor has the ring
  inside it. ![Ring, wide](docs/active-ring-wide-dark.png)
- **Active card setting: Ring or Spotlight** (the user: "can i allow users to
  toggle to D in settings?"). Spotlight (design D) gives the active card a
  neutral edge a step brighter and fades the contents of every other card to
  50 %; a hovered card comes back to 85 %. The carousel's own scale and fade
  of a card stay as they were. ![Spotlight](docs/active-spot-wide-dark.png)
  ![The setting](docs/settings-active-card.png)
- **One radius scale** (the user: "the border radius of the cards is less than
  my newer UI elements ... giving a more consistent approach"; scale R2).
  `base.css` holds six tokens and every surface takes one: lanes 20 px
  (`--ar-rl`), cards, care cards and project cards 14 px (`--ar-rc`, the
  sheets' and the new-agent tiles' radius), the blocks inside a card (dialog
  options, quick replies, tool calls, code, attachments, the queue) 10 px
  (`--ar-ri`), chips and buttons a pill (`--ar-rp`, as the one row), fields
  12 px (`--ar-rf`) and project tiles 7 px (`--ar-rt`). Lanes keep no radius
  where one lane shows at a time. Sheets, the new-agent form, a project's
  page and Tern's native nodes (the crew's tabs, the settings overlay) keep
  their own.

Prototype: `prototype/active-card` (five designs, four scales), judged in a
sandbox with the prototype bar. The ring was checked under Tern's 80 %
glass in dark and light next to the context care card's red edge. Checked in
a Tern 0.9.14 sandbox with the `baseline` fixture at 1280 × 860 dark and
light, 760 × 900, 390 × 844 and 874 × 402, the projects view, and the setting
switched from the settings sheet (`tools/shots.sh active`). All test files
pass; the styles total 253,304 of 262,144 bytes (two unused sheet rules
went, and four long CSS comments now point to this README for their
history). A physical iPhone was not checked.

## Changes in 0.85.0

- **＋ raises the keyboard, and the row becomes the search** (user,
  2026-11-11: "for new agent we should pop the keyboard to filter on first
  press. and the input row should replace the menu row, as it does on the
  find"). On a narrow screen the new-agent form's project search is the one
  row's field, laid transparent over ＋ as find's field is over its pill: the
  tap lands on the field, so the keyboard comes up, and the row turns into
  `←` and that field while the projects show above it. A new project's name
  takes the same field, with `⟶` to the message. Step 2 keeps the form's own
  composer. The row holding a field (this search, or find's) shows at any
  window width: it follows the pane, and the CSS reads the window, so a
  narrow split in a wide window would have hidden the field.
- **The agents you left moved to the lane toggle's hold.** A hold on a field
  focuses it too (Tern 0.9.14 phone client in the sandbox): ＋'s hold opened
  the form behind its sheet. The lane toggle's hold now lists the lanes no tap
  reaches, then the agents you opened last.
- **find/filter** is the find pill's hint (the user: "the hint text on the find
  menu item should be find/filter"), in place of its magnifier, which left
  the hint no room beside the working lane's toggle at 402 px.
- **Taller headers on the phone** (the user: "increase the height of the card
  headers by about 30-50% ... to increase their tap area and hide the next +1
  card header showing above the menu bar"). At 640 px or less a header next
  to the open card is 50 px (36 before, +39 %), and the lane has no bottom
  padding or fade: it ends inside the next card's header, under its drawing
  and above the card after it, so nothing of that card shows over the row.
  The open card is 1 px shorter at 402 × 874. While a reply is
  typed, with or without the keyboard, the lane ends the same way. Idle rows
  keep 36 px, and so does a snoozed card in the idle lane (it keeps its
  needs-you class). tools/carousel-css.py writes the phone's slots (PHONE).
- **The reply's text clears × and the arrow again, and the rail has its
  column again** (the user: "the text goes behind the x and send button, and a
  rail regression - its now inside the cards and lost its own column"). In
  0.83.8 the reply's `has-clear`, `has-send` and `has-stop` classes, the
  lane's `has-rail`, the cache line's `has-wake` and the project header's
  `has-git` gave way to `:has()`. The sandbox drew those rules, but the iPhone
  did not. The classes are back.
- **No dark band in the card's text on the phone.** Tern's phone CSS styles
  `.fb` (its file browser: a dark panel over everything), and Tern's own
  scroll bar takes the class `fb` after a scroll, so in the phone client the
  bar became a 12 px dark band down the left of the open card's text. The
  card's scroll bar takes its place back.

Checked in a Tern 0.9.14 sandbox with the `busy6` fixture at 402 × 874 and
402 × 464 (phone client, simulated touch), 760 × 900 and 1280 × 860, dark and
light: ＋ to the form with the keyboard up, filtering, a pick, a new
project's name, back and close; the lane toggle's hold; the left thumb; the
headers in the needs and idle lanes (a snoozed card too), with and without a
reply. All test files pass; the styles total 253,624 of 262,144 bytes. A
physical iPhone was not
checked.

## Changes in 0.84.0

- **One row for one thumb** (user, 2026-11-10: "a Zen type mode or a
  one-handed phone mode for Agent Radar. It would have the carousel and under
  that a single row in which all the options need to be"; design V of the zen
  prototype, then "build V"). On a screen 640 px wide or less, or 500 px high
  or less, the header and **start an agent…** give way to one row at the
  roster's foot: the view switch, the find pill, **＋** and the lane toggle.
  A touch and hold offers only what no tap reaches as fast (Tern 0.9.14
  `actions.hold`): idle's tiers and the fleet on the lane toggle; other
  windows, settings, the other thumb and the layers on the view switch; the
  agents you opened last on **＋**. A card that moves to another lane flies to
  the lane toggle, which catches it. See [Phone](#phone).
- **The Thumb setting** (Right or Left) mirrors the row and the lane rail for
  a left thumb.
- **The fleet is a lane again** (user, 2026-11-10: "it was only ever meant
  to be visually belong that lane on mac, not a subset of it"): the care
  cards, parked and exited agents and the agents in the background. On the
  Mac it sits under idle; idle keeps its warm and cold tiers, and `J`/`K`
  jump between those two.
- **Removed:** the phone's header rows, the lane tabs and lane pills, and the
  start-an-agent field on narrow screens. Their CSS makes room for the row
  under Tern's style limit.
- `tools/shots.sh` runs through again: the lane toggle and its hold replace
  the lane tabs, a project card folds from its header's edge and its ＋ is
  found by its title (the name and the page icon open the page), the rail
  steps count only the needs lane's pips, the Palette step finds its button
  by name, the return-key step skips the baseline's crew card, and the loop
  pair's step is gone (crews hold loop pairs since 0.67.0), so
  `projects-carousel` and the glide stills are new again.

Checked in a Tern 0.9.14 sandbox with the `busy6` fixture at 402 × 874 and
402 × 464 (phone client, simulated touch), 874 × 402, 760 × 900 and
1280 × 860, dark and light; a reviewer's three findings are fixed (a fleet
with only care cards in the toggle's hold, a header search moving to the row
when the window gets narrow, and ⏎ opening the first match in the projects
view). All test files pass. A physical iPhone was not checked.

## Changes in 0.83.11

- **Show the card's scrollbar on keyboard scroll** and hide it again after a
  pause, including when the card is already at an end. Tern's own scroll
  node supplies the thumb and its position. The message and dialog keep
  their existing field paths; working streams keep their follow behaviour.
  Checked long and short cards, dialogs, working streams, projects and the
  phone shell in a Tern 0.9.14 Mac sandbox. A physical iPhone was not checked.

## Changes in 0.83.10

- **Keep trackpad and wheel scrolling in the card's text** on the Mac, as
  in the card scroll prototype. The lane still scrolls outside the text.
  Checked short cards, dialogs, working streams and the projects view in
  a Tern 0.9.14 Mac sandbox.

## Changes in 0.83.9

- **Scroll inside the open card with the keyboard** (option A of the card
  scroll prototype). Option-arrows and Vim-style Control chords move its
  text, dialog or working stream without moving the card. A focused editor,
  search or sheet keeps its own keys. Six lines approximate a Vim half-page.
  A one-pixel invisible marker keeps short scrollers distinct from their
  lane, including content-sized cards in the projects view. In 0.83.9, the
  Mac's wheel could continue into the lane. Checked in a Tern 0.9.14
  Mac sandbox, including a crew, the projects view and the two-stack layout.
  The phone shell is simulated; a physical iPhone was not checked.

## Changes in 0.83.8

- **The stylesheets find their own state with `:has()`** (Tern 0.9.14): a
  project name beside its git facts, the lane rail's place and gutter, the
  wake tick and the reply field's send, stop and clear padding were marked by
  classes the Luau put on the parent; each rule now asks for the child the
  tree already holds, at the same specificity or higher. Tern 0.9.14's engine
  supports `:has()` (a sandbox proved it in a plugin sheet, 2026-11-10); these
  exact selectors were not run in one, and a physical iPhone was not checked.
- **A waiting agent Tern already announced gets no second notice** (Tern
  0.9.14): when an agent starts waiting for input in a pane you are not
  looking at, Tern shows its own banner with the question, marks the tab and
  lists the agent in its Needs-you bell; the waiting toast now skips an agent
  whose row has Tern's `alert`, as the finished toast already did. A poll
  counts only the waits without an alert in its one toast, and stays quiet
  when none remain (`radar.newly_waiting`). Settings, sound, roster, status
  count and export are unchanged. A 0.9.14 sandbox with a real omp proved the
  alert and the banner (2026-11-10), and showed the phone client's sheet; a
  physical iPhone was not checked.

## Changes in 0.83.6

- **A cold snoozed card wakes after a release or a restart** (user,
  2026-11-10: "but the cold session still shows as warm?"). The roster sent
  the wake at once, while the window half that had just reloaded with it had
  no agents yet, so the window refused it ("not snoozed"), and the roster did
  not try again. A wake is now tried again every 30 s while the card stays
  snoozed. (0.83.4 and 0.83.5 were diagnostic builds that logged this.)

## Changes in 0.83.3

- **Tier tags on the right, and "cold" for idle agents** (user, 2026-11-10:
  "can you change the "idle" pills to the right like warm pills? and is it
  correct to say "cold" rather than idle?"). Every tier tag sits at the right
  of the header, before the × or the check, as a snoozed card's `warm` tag
  does; the tier of idle agents whose cache is not warm is tagged `cold`
  (the lane already says idle).
- **A cold snoozed card wakes after a reload too** ("but the cold session
  still shows as warm?"). The roster marked a card as woken before its wake
  went out, so a wake that could not go out (a list not yet fresh after a
  reload) was never tried again. It is marked once the wake is sent, and no
  wake is tried while the list is stale.

## Changes in 0.83.2

- **A snoozed card is always warm** (user, 2026-11-10: "theres no cache
  line even though its warm, and the rail is not coloured. can we always
  keep the cache line with the warm row?"). A card snoozed before 0.83.0
  with a cold cache, or one whose wake time passed while no roster ran,
  stayed snoozed with a `warm` tag, no cache line and a grey pip. A snoozed
  card whose cache is cold now wakes back into needs you, so every snoozed
  card in the idle lane has its cache line and a coloured pip.

## Changes in 0.83.1

- **The wake row sits under the header on every snoozed card** (user,
  2026-11-10: "on the top card the wake row is above the header, but on the
  second card its below?"). With the cache line on the card's top edge (the
  `cache_line` setting at `top`), a snoozed card with a warm cache drew its
  wake row between that line and its header. It now always follows the
  header.

## Changes in 0.83.0

- **The idle lane steps like the other lanes** (user, 2026-11-10: "the
  header is above the scrollable area in the idle lane, and the user cant
  up/down smoothly between all cards in that lane like before"; from the
  tier-nav prototype, design B: "release B with snooze changes"). The tier
  captions are gone: the first card of each tier, and the open card, lead
  their header with a tag (`warm`, `idle`, `parked`, `exited`), so the room
  above and below the open card always holds a card's header. `J` / `K`
  jump between tiers. A parked or exited agent opens as a card with bring
  back and close, and the tab says `idle 4/4` on it. The rail leaves a gap
  between tiers; the Mac lane header adds the tier (`2 of 6 · idle`).
- **Snooze always wakes, at a time each card sets** ("only need wakes
  otherwise it's not really a snooze", "5m = not in 5m, but 5m before
  cold", "no 15m if there's only 10m remaining"). An open snoozed card has a
  row under its header: `wake [2 5 10 15] min before cold`, only the times
  still ahead of its cache, a dot on the setting's. Its cache line has a tick
  where that time begins. The time is stored with the snooze. A snooze with
  less than the setting's time left takes the longest time still ahead.
- **Snooze, plainly** ("remove "you are blocked on it" ... just "snooze"";
  "no point snoozing cold cards"; "remove the up arrow from the header ...
  put the warm pill in its place"): the menu, the keys list and the moon
  say "snooze"; a card with 2 min of cache or less has no moon, no menu entry,
  and `s` does nothing; a snoozed card's header has its `warm` tag where the
  wake arrow was, and wakes from its menu or `S`.
- **Settings:** "Snooze alert" is the default wake time of a new snooze;
  "Done cards at the alert" (was "At the alert") applies to cards marked
  done only.
- Styles: dead four-lane glide rules and stale fleet-lane comments removed
  to keep 8 KiB under Tern's style limit.

## Changes in 0.82.0

- **A card answers omp's form again** (user, 2026-11-10: "i can't answer an
  ask in a radar card (used to be able to)?"). omp 18.18's `ask` draws an
  HTML form (tabs per fieldset, fields with labels, text fields, a Review),
  which `lib/ask.luau` did not read, so a card showed no dialog. The card
  now shows the shown tab's fields: a radio group's rings and a check
  group's boxes (a tap picks or toggles it in the pane), `your own answer…`
  for a choice's Other, a text field per textarea or input (a tap puts
  omp's editor there, the card's field starts from its text, and its send
  replaces it), then Next or Submit (⌥⏎); Review lists the answers with
  its Submit. Nothing is answered before Submit, as in omp. The dialog of
  an omp before 18.18 still works as before. Checked in a sandbox with a
  real omp: every answer reached omp's result.

## Changes in 0.81.2

- **A feed with answers no longer stops the host.** 0.81.0 copied
  `turn.answers` with `table.clone`, which refuses the protected metatable
  of the host's JSON arrays (`tick failed … table has a protected
  metatable`, seen in a sandbox with an omp started after 0.81.1, whose
  writer always sends the array). It is copied row by row now.

## Changes in 0.81.1

- **Answers show for an omp that was already running** (user,
  2026-11-10: "it's not showing?"). omp loads the feed writer when it
  starts, so an omp started before 0.81.0 sends no `turn.answers`, and its
  card kept the prompt. The writer now always sends `turn.answers` (`[]`
  when none); a feed without the field asks for transcript detail, and the
  card takes the answers the transcript read after the turn began.

## Changes in 0.81.0

- **Your ask answers look like omp's** (user, 2026-11-10: "that doesnt
  look like the ask tool. how does it display multiselect and notes
  etc?"). 0.80.0 read only the result shape of an omp before HTML forms
  (`selectedOptions`, `customInput`), so a current omp's answers never
  reached the bubble, and it flattened every answer into one line. The
  bubble now takes omp's `details.answers` (`{ name, question, answer }`
  per form field) and lays them out as omp's own result does: the
  question, then the answer after a check; a multi-select's picks joined
  with `, `; typed text as `Other: …`; a notes field's lines kept;
  `(no answer)` for a field left empty; omp's "auto-selected after
  timeout — not a user choice" note when its timeout submitted the form.
  A password field's answer is masked, so only a result whose `ask` call
  was read this turn shows (the call's form names its password fields).
  The feed sends `turn.answers`, `turn.answers_at` and
  `turn.answers_timed_out` in place of `turn.answer` and
  `turn.answer_at`. Checked in a sandbox on the fixture (SHIP: four
  fields; LEDGER: timed out), wide dark and phone light.

## Changes in 0.80.0

- **Your ask answer is the peek** (user, 2026-11-10: "can we make the ask
  the peek target when one occurred?"). The bubble above an open card's
  text showed the turn's prompt even after you answered an omp `ask`
  dialog. It now shows your newest answer (picked options and typed text,
  one line per question) with `you answered · 1m ago`; a cancelled dialog
  keeps the earlier answer, a new prompt clears it. The feed writer sends
  it as `turn.answer` and `turn.answer_at` (`omp/FEED.md`); the transcript
  reader takes it from the `ask` result's `details`. Checked in a sandbox
  on the fixture (SHIP). Only an omp started after this release sends the
  answer through its feed: an omp already running shows the prompt until
  it restarts.

## Changes in 0.79.1

- **A project logo is no picture to open** (user, 2026-11-10: "sometimes
  when i tap the back item on screen 2 of new agent, it opens the project
  logo image instead"). Tern's image node zooms on a tap, so a tap on the
  logo in step 2's back opened Tern's image viewer. Logos in project tiles
  now take no taps (`projects.css`); the tap goes to the control around them.

## Changes in 0.79.0

- **Snooze** (user, 2026-11-10, after the `sideline` prototype: "sideline
  cards theyre blocked on", then "snooze it is"). The moon icon before a
  needs-you card's × (`s`; on a phone, where the header has no room, the
  card's touch-and-hold menu) takes the agent out of the queue, as mark as
  done does (the bar, the hotkeys and `attention.json` follow), but its full
  needs-you card stays at the top of the idle lane. A tap opens it like any
  card; its arrow (`S`, or its menu) wakes it back to its queue place. It
  wakes by itself when its state changes. Stored with the spell, as a
  dismissal is (`since` entries carry `snoozed`), so every window agrees.
- **The idle lane in tiers, and no fleet lane**: warm cache (snoozed and warm
  cards, the soonest to go cold first), idle, parked, exited, then the care
  cards and the background rows. Its rail always shows (warm pips orange,
  past the alert time red, no pulse) and its count turns red past the alert
  time. The warm caption's chips set the alert (2, 5, 10 or 15 min of cache
  left; settings `snooze_alert`) and what then happens (stay, or back to
  needs you: `snooze_return`), for snoozed and done cards.
- **Cache line setting** (`cache_line`): under the title with its time (as
  before), or the card's top edge with no time.
- **Lighter headers**: the branch icon left the card header; "open its folder
  in the git block" is in the card menu and `g` stays. Idle-lane rows show no
  time. A snoozed card keeps its needs-you header.
- **The git block outside a repository** (user, 2026-11-10: "it didn't
  work"): the window looked for no repository and moved the view to the
  agent first, then Tern refused (`… is not inside a git repository`) with a
  late, cut-off toast. Now the window finds the repository first and refuses
  before the view moves; the roster says why. An open git block for a `/tmp`
  folder that Tern records as `/private/tmp` is found again.

## Changes in 0.78.0

- **No omp version pills on cards** (user, 2026-11-10: "the pill on an agent
  header for outdated omp version takes too much space. remove it for now",
  then "remove the project card pill"). Agent cards and project cards no
  longer show an older omp's version. The fleet lane's older omp card and `r`
  review restarts; a card's right-click menu reviews that idle agent's restart
  alone, whatever its cache. The restart review for one project's agents went
  with the project card's pill. An info panel on agent cards may come later.

## Changes in 0.77.0

- **The new-agent form, thumb-first** (user, 2026-11-09, from the switchable
  prototype `thumb-nav`, design "B2" with carry-over: "I like B with carry-over.
  but on desktop, single row per project wastes space. for that I prefer 2 or 3
  columns", then "we need to add new project and temp (no project) to the proto
  first with B revisions", then "i actually want to land the B2 design now").
  No top row and no ×: back is the round `←` at the bottom left of both steps
  (`esc` still closes on the Mac). The launcher is a button, so opening the
  form leaves the phone's keyboard down; a tap on the search raises it. Step 1
  lists the projects newest first, cards three across on the Mac (two at
  900 px or less) and one turned-round list on the phone with the newest right
  above the search; **new project** and **temp, no project** are two dashed
  pills above the search; text typed into the search that names no project is a
  message and goes along with the pick (`⏎` before an arrow shakes the line).
  Step 2: the project heads its details, and `←` with its tile leads the
  composer's bar. Details: **New agent** in *Sheets and forms*.
- **A new project and a temp agent start for real.** The name field takes a
  plain name (the slug, under the first folder of `AGENT_RADAR_ROOTS`, default
  the home folder) or a path starting with `/` or `~/`; step 2 shows the folder and a
  **git init** pill (on; tap or `⌃⌥g`). The start makes the folder before omp
  opens (`lib/new_folder.luau`, `lib/actions.luau` `act_start`): a folder that
  exists and holds anything but a `.git`, one that cannot be made and a failed
  or timed-out `git init` refuse the start, with the form's `could not start:
  …` line and one toast; `git init` is a process, so its ack is `making`
  (new status) until the process ends. Temp runs in
  `/tmp/omp-scratch/<MMDD-HHMMSS>-p<pane>-<n>` (the roster's whole pane id and its count of temp taps, made when temp is tapped and kept for a retry of that start), with no git. `⌃⌥n` and `⌃⌥t` start these
  from step 1. Nothing is made on the phone (its window half runs nothing and
  the verb refuses on iOS). A sandbox run uses `/tmp/agent-radar-fixture-projects`
  as its root and refuses any folder whose real path, links followed, is outside that root and `/tmp/omp-scratch`.
- No worktree pill for a new project or a temp agent (Main's review): its key
  is a no-op there and `New.options` reports `worktree = false` for them, so
  such a start never asks for one (pinned in `tests/new_agent.test.luau`).
  The phone bar then needs no narrower thinking pill.
- Review fixes to the start path (`ReviewB2Start`): the sandbox guard resolves
  links before anything is made (a `/tmp` link to `$HOME` is refused; checked
  with a shell on a link, a dangling link and `..`); a start that waits for
  `git init` fails without opening omp when the block dropped its record, and
  replays its ack until the block consumes it; it keeps the session it came
  from when the folder has no project session; and a temp folder is
  `<MMDD-HHMMSS>-p<pane>-<n>` so two starts in a second never share one; a pending start is kept per roster (another roster's pass no longer drops it); a root that links out of `/tmp` is refused. Tests:
  `tests/actions.test.luau` (wait, replay, session, guard),
  `tests/new_folder.test.luau` (temp stamp, guard result) and
  `tests/new_agent.test.luau` (a retry keeps its folder).
- Removed with the old design: the top row, its title and step labels, the ×,
  the back chip, the card's agent-count facts and the launcher input (the
  closed launcher no longer has `main.app.new.body.prompt.editor`). The styles
  total 253,911 bytes (`tests/styles.test.sh`: 248 KiB margin).
- Tests: `tests/new_folder.test.luau` (slug, root, name and path
  resolution, the folder guard on a fake file system, `git init`'s command and
  failures), the carry-over, new project and temp transitions in
  `tests/new_agent.test.luau`, their keys in `tests/route.test.luau`, the
  start with a folder (the order make, git init, open, ask; every refusal; a
  reload while `git init` ran) in `tests/actions.test.luau`, and the new form's
  tree in `tests/view_projects.test.luau`.
- Checked in a Tern 0.9.12 sandbox (`AGENT_RADAR_FIXTURE=1`, window `b2`):
  Mac 1280 × 860 dark and light, 760 × 900 (two across), phone 390 × 844 with
  `ctl phone on` and touch (`softkeys.typing` false after the launcher tap,
  true after a tap on the search, on the new project pill, on the temp pill and
  on the name's arrow; false after a tap on `←`), the phone on its side
  874 × 402, and 390 × 464. Typed `fix the flaky test` into the search: every
  project listed, the line over the search, `⏎` shook it (`is-nudge`), the first
  arrow put the cursor on the newest, a pick moved the text into step 2's
  message, and `←` returned to step 1 with the message kept. New project with
  `Demo App`: step 2 showed `demo-app`, **new** and
  `/tmp/agent-radar-fixture-projects/demo-app`; send made the folder with a
  `.git`, and the fixture agent started (the log shows its open). With git
  init off (`⌃⌥g`) the folder had no `.git`; a `~/…` path was refused by the
  fixture's guard on the form and nothing appeared in the home folder; a
  `/tmp/…/Client Site` path made that folder (before the guard resolved links; the sandbox now allows only its own roots); a folder holding a file refused
  with `already exists and is not empty`; a folder that held only `.git` (a
  repeated name) started again; an empty name shook the folder line. Temp made
  `/tmp/omp-scratch/<stamp>` (no `.git`) and started. `⌃⌥n`, `⌃⌥t`, `⌃⌥g` and
  `esc` worked on the Mac, `esc` in the name went back to the list, and the
  phone's `←` buttons closed the form (`esc` does not reach the block in
  `ctl phone on`, as before). `$T b2 log` showed no error after each start.
  Screenshots: `docs/new-agent-*.png` and `docs/phone-new-agent-*.png`
  (`tools/shots.sh new-agent`).
- Not checked: the iPhone itself (its keyboard, touch, hold, and its CSS
  cache); that a tap on a pill raises the real keyboard (the sandbox's
  `softkeys.typing` models it); a real `git init` through the app's own
  environment (the sandbox ran the real `git`, but from a sandbox window,
  with its `PATH`); a real omp start in a new folder (the fixture's open is a
  stub, so "omp opens in the new folder" is proven only through the call's
  arguments in `tests/actions.test.luau`); a `git init` that hangs (the 15 s
  timeout is tested on its failure text, not run). On the phone's turned-round
  list `↑` goes to a newer project, lower on the screen (only a Mac window at
  phone width has arrows). In the 760 × 900 step-2 shot the
  dock clips its last hints (`git init`, `esc`); not compared with 0.76.2.

## Changes in 0.76.2

- **Fields keep the caret in view** (user, 2026-11-09: "all input boxes
  should autoscroll on new lines (the composer doesnt)"). The new-agent
  message kept growing past its 55 % box and drew its caret below it (a 15-line
  message: caret 40 px under the editor). It now sets `maxLines = 99` only to
  switch on Tern's caret follow; `new-agent.css` takes Tern's line cap off
  (`max-height: none !important` on `.sf-ed-scroll`) and the box stays bound
  by the field's own 55 % / 50 %, so it still grows with its text. The quick
  reply fields (settings, Replies tab) and the project page's logo path are
  capped at four lines (`maxLines = 4`, `sheets.css`). Before, a 1,000
  character quick reply ran out of the sheet and its caret sat 337 px below the
  scroller, and a long logo path did the same on the page. On the phone the
  quick reply fields were as wide as their text (a wrapping column
  sized each line to its widest item: 20,000 px for 3,000 characters), so
  the caret ran off sideways; `flex-wrap: nowrap` fixes that.
  Proven in a Tern 0.9.12 sandbox on fixtures: typed lines, a pasted 400-word
  line and ↑ kept the caret inside the scroller at 1280 x 860, 760 x 900,
  874 x 402, 390 x 844 and with the keyboard (390 x 464); the card reply and
  dialog answer (0.66.1) hold at 390 x 844 and 390 x 464. The iPhone itself
  was not checked. A pasted multi-line text did not arrive in the sandbox
  (`ctl key cmd+v` inserted single-line text only).

## Changes in 0.76.1

- **A note above "in omp" on the phone** (user, 2026-11-09: "the new omp tab
  is visible in the ios sidebar, but needs to be manually selected"): "Each
  opens in a new omp tab. On the phone, pick it in the sidebar." It shows only
  at 520 px or less. Tern cannot move the iPhone's view to the new tab (issue
  24 in `tern-bug-notes.md`). Checked in the sandbox at 390×844 (shown,
  `docs/page-phone-omp.png`) and 1280×860 (hidden).

## Changes in 0.76.0

- **A page for each project** (user, 2026-11-09; designed in the
  `prototype/project-page` branch over designs A, A2 and A3). The sliders icon
  on a project card, or a tap on its tile or name, opens the project's page:
  checks with their fixes, the start of a new agent with what changed in it,
  pin, logo and colour, the project's folders with a primary one, and four
  buttons that open omp's own `/extensions`, `/context`, `/model` and
  `/settings` in a new tab (*The project's page* above). New modules:
  `lib/v_page.luau`, `lib/probe.luau`, `lib/checks.luau`, `tools/probe.sh`,
  `page.css`.
- **Probe.** The host runs `omp --mode rpc --no-session` with one `get_state`
  call in the folder when a page asks (`probe_requests`), parses the start
  from omp's answer, keeps 12 snapshots per folder and lists this repo's
  leftover worktrees (git's prunable ones, and omp's task folders matched by
  common dir or `origin`). A removal never forces: git refuses a dirty
  worktree, and an omp task folder is deleted only under `~/.omp/wt` with
  omp's owner file, still listed by omp as a leftover, clean and with no
  local-only commit.
- **Settings.** New maps `colors`, `pins` and `primary` (by project name)
  beside `logos`. The settings sheet loses its Logos page (and the `3` key):
  the logo path is edited on the page.
- **The plus** on a card, the page's plus and `n` start omp in the project's
  primary folder.
- Checked in a Tern 0.9.12 sandbox with a real omp 18.18.3: a probe of a real
  folder (24.0k tokens; `CLAUDE.md does not load: .omp/AGENTS.md wins` after
  adding both files), *open* showing CLAUDE.md in a file block beside,
  *fix with agent* opening the form with the brief at 390×844, `/extensions`
  opening the Extension Control Center in a new tab; fixture data at
  1280×860, 1728×1050, 760×900, 390×844 and 874×402. Not checked: the
  iPhone, and the removal of a real omp task folder.

## Changes in 0.75.0

- **Feedback is motion on an icon, not words** (user, 2026-11-09, rule C11).
  Gone as drawn text: `sending…` on the dialog's button (the label stays, an
  arrow at its end breathes), `starting…` in the new-agent form (its arrow
  breathes), `queued`, `queued for its next step/end of its turn` and
  `confirming…` (a `clock` breathes in the send arrow, in a chip, or leads each
  held row; the mode stays as `next step` / `end of turn`, no glyph pair told
  them apart), `stopping its turn, then sending…` (a breathing `stop` in the
  arrow, then the arrow), `taking back…` (the row's pencil breathes), a side
  question's `answering…` (Tern's spinner), and the dock notices `path copied`,
  `message copied`, `resume command copied` (one check pops over the card,
  project card, past line or background row the copy came from), `agent
  started` (the new card drops in, in any lane or project line) and `terminal
  opened` (the new tab is the feedback). Kept as text: every failure, `delivery
  not confirmed` and the duplicate warnings, `ran in omp: …`, `message copied
  (shortened)`, and the jump, restart and agent-state toasts. A failed send,
  queued send, start or side question leads its cause with an `x-circle` that
  shakes once while the failure is new; `delivery not confirmed` has none (not
  a known failure). Each one-shot plays from a stamp (`failed_at`, the
  roster's `copied_at`/`started_at`, `lib/fx.luau`) and one render drops it, so
  a reload plays nothing. Reduced motion: loops stop at opacity .45, the rest
  have no animation.
- Checked with `bash tests/run.sh` and a fixture sandbox at 1280 × 860 dark
  and light, 760 × 900, 390 × 844 and 874 × 402: frames taken at about 14 a
  second showed the dialog button's arrow, the typed send's arrow while it was
  confirming, the stop glyph, the held clock rows, the pencil while a send was
  taken back, the x-circle's shake and the copy check on a card, a project
  card and a past line, and a started agent's card fading in. Not shown: the
  new-agent arrow in flight (the fixture answers in about two frames; only its
  class is tested), the side question box (the fixture has no BTW history; the
  spinner is tested as a node and is the one the dialog options already
  use), and the motion itself on a real device.

## Changes in 0.74.0

- **A reminder card shows what it reminds you of** (user, 2026-11-09: "do
  idea 1"; he kept the rule that a reminder counts as a request). FAULTS ended
  a turn with "The orbit-maps decisions in my last message still need your
  answer." The classifier reads one turn, so the card showed only that line,
  and the four decisions were in a message the card no longer had. When a
  classified `asks` quote points back to an earlier message (`last message`,
  `previous reply`, `still need your`, … in `lib/reasons.luau`
  `Reasons.refers_back`), the host keeps the requests of the pane's classified
  turn before it on the reason (`reason.earlier`, with when that turn was
  written; a reminder of a reminder keeps the first turn's requests). The
  open card lists them after the message in its scroller, under `asked
  earlier · 25m ago`. Nothing else changes: the lane, the queue, the pill and
  the classifier read as before. The host keeps only the turn before in memory,
  so a reminder written just after a host reload has no list.
- **A working card names the agent that started its turn** (user, the same
  day: "and 3 if it's small"). Since 0.73.10 a one-way handoff no longer
  joins two cards in a crew, so a working card whose prompt came from another
  agent says `from FAULTS` in its header; a tap opens the sender's card, in
  its own lane. Not inside a crew card (the crew shows the link), not for a
  sender gone from the list, and on the phone only on the open card (a closed
  header is one line there).
- Checked with `bash tests/run.sh` (new checks in reasons, model and
  view_agents) and in a fixture sandbox (scenario `reminder`) at 1280 × 860
  dark and light, 390 × 844 and 874 × 402 in the phone shell: the list after
  the message, the chip on the working card, and a tap on the chip opened
  FAULTS's card. Not checked on the iPhone, and not yet on a real reminder.

## Changes in 0.73.15

- **A closed dialog card keeps its rows in place** (user, 2026-11-09: "fix
  the bug"). A dialog card draws its question and options in one wrapper,
  open or closed, so a field keeps its path when a tap opens the card; only
  the open card makes that wrapper a scroller. Tern keeps a node's scroll
  offset by its key, so after you scrolled the options of an open dialog
  card and closed it, the closed card drew its rows that far up, over its
  header and unclipped (busy6 at 390 × 844: the rows 195 px above their
  box). A tap on the header then landed on an option and answered the
  dialog: in the sandbox the card went to question 2 of 2 instead of
  opening. A closed card's wrapper now clips (`overflow: hidden`,
  cards.css), and Tern holds the offset at 0: the rows stay in their box and
  the card opens from its top. Sandbox (Tern 0.9.12), the same steps at
  390 × 844, the 402 × 874 phone shell, 1280 × 860 and 874 × 402: the rows
  stayed in their box, and a tap on the header opened the card with the
  dialog still at question 1. In the projects view a closed card goes back
  to its line, so it never had such rows.

## Changes in 0.73.14

- **A tap on the rail no longer raises the keyboard** (user, 2026-11-09:
  "often the first tap pops the keyboard and the second tap moves to the
  card"). 0.73.13's tap log from the iPhone showed it: in 44 s, 32 taps on
  the rail reached the roster, and 9 more raised the keyboard with no event
  reaching it; the next tap opened the card. Tern keeps 10 px round the roster, and a
  tap there goes to the pane: the plugin hears nothing, and the phone raises
  its keyboard as for a terminal. The bars were flush against the roster's
  edge, so a thumb aimed at them often landed past it. In the sandbox
  (402 × 874 phone shell) a tap at the roster's last pixel column opened the
  card, and a tap one pixel further raised the keyboard. On the phone and on
  its side each bar now stands 3 px in from the edge (the open card's bar
  1 px from the card), so a tap aimed at its centre lands 4 px inside; the
  tap area stays 22 px wide. The tap log is gone. Not yet checked on the
  iPhone.

## Changes in 0.73.13

- **A diagnostic log of taps** (to be removed): each event the roster gets
  and each resize writes a `TAPLOG` line to Tern's log (what the tap reached,
  the open card, the field in use, the pane's size and the time since the
  last step), to find the tap that raises the phone's keyboard (user,
  2026-11-09: "often the first tap pops the keyboard and the second tap moves
  to the card"). The sandbox did not show it.

## Changes in 0.73.12

- **The cards run edge to edge on the phone** (user, 2026-11-09: "on the
  narrowest screens we should sacrifice equidistance for width and use edge
  to edge"). At 520 px wide or less the lane body has no side padding, so a
  card, the open one too, spans the roster: beside the rail from the
  roster's left edge to the rail, in a lane without a rail from edge to
  edge. At 402 × 874 the open card is 10 to 382 px beside the rail (it was
  20 to 382: 10 px wider) and 10 to 392 without it (it was 14 to 388: 8 px
  wider). The open card's 6 px outset is gone, as the card already touches
  the roster's sides; it keeps its whole border and round corners. A lane
  header (when it shows a fact) lines up with the cards. The card's right
  edge beside the rail does not move, so the pips' 22 px tap area (0.73.11)
  still leaves the close button its left 24 px.
- **With the keyboard up** (520 px wide or less, 500 px tall or less) the
  cards keep those edges: the short layout's side padding (8 px at the
  lanes, 4 and 12 px in the lane body) goes there, and the rail stands at
  the roster's edge. At 402 × 480 the open card was 22 to 380 px; it is 10
  to 382, as with the keyboard down.
- The phone on its side (874 × 402: the open card 28 to 846 px, equal
  margins) and a window of 521 to 640 px (a 22 px gutter) do not change.
- **The phone stills are new.** `tools/shots.sh` had stopped at its first
  phone tap since 0.67.0: the baseline's first card became a crew, whose
  header is not `.ar-card-head`, so every still after that tap stayed from
  0.65.0. The tap, the one before `reply-guess` and the glide's now open the
  first card that is not a crew (an open crew has no reply field), and the
  phone carousel starts the list again first, because the dialog's options
  were scrolled before it. The run still ends at the loop pair: the baseline
  has had no loop pair since crews, so `carousel-pair`, `projects-carousel`
  and the glide stills are still from 0.65.0.

## Changes in 0.73.11

- **A rail pip is easier to tap on the phone** (user, 2026-11-09: "what
  about tapping a rail segment to skip to that card? hitboxes may need care,
  but could be useful"). A tap on a pip already opened its card, but on the
  phone a pip was 10 px wide at the screen's edge, with 3 px of dead space
  between pips. On the phone and on its side a pip now takes taps 22 px wide:
  the bar stays flush right and the extra 12 px lie over the cards' right
  edge. The space between bars is now each pip's own padding, so the whole
  rail takes taps. The open card's close button (36 px, flush with the card's
  edge) loses its right 10 px to the rail and keeps its centre. Sandbox,
  390 × 844 phone shell: a tap 2 px inside the pip's left edge opened the
  seventh card from the first, a tap on the line between two pips opened one of
  them, and a tap on the close button's centre still asked to close the agent.
  On its side (874 × 402) a tap 3 px inside a pip opened its card; there the
  pips are about 12 px tall with 16 cards. Not yet checked on the iPhone.

## Changes in 0.73.10

- **A one-way handoff no longer forms a crew** (user, 2026-11-09: "this was
  a one-way message, and shouldn't form a crew"). FAULTS forwarded a message
  with the handoff tool and `expects_reply: false`, then finished its turn
  with its own request. The open edge joined FAULTS and the working receiver
  into one crew, and the crew took FAULTS's lane (needs you), so the working
  receiver showed only as a pointer row in the working lane. Placement already
  ignored such an edge; only crew membership counted it. `L.crews`
  (lib/links.luau) now joins two agents only while one waits on the other: an
  awaited handoff, a reply within a conversation the receiver started, or a
  sender still in the turn that sent it. The edge itself stays in `links_v1`,
  so the receiver's prompt still names its sender and an untaken handoff still
  shows `not taken` on the sender. The design session's own answer to one-way
  handoffs (2026-11-07, "2 separate matters") had said this; the crew
  prototype's one-way pipeline fixture went against it. `bash tests/run.sh`
  passes, with three links checks changed to expect no crew for one-way
  handoffs.

## Changes in 0.73.9

- **A quick tap on the next card no longer opens the keyboard** (user,
  2026-11-09: "the occasional tap opens the keyboard (not sure why), and
  still lags sometimes"). The card that opens rises from one slot below, so
  for the first 50 ms or so of the roll its reply field covered the top of the
  next card's header (sandbox: the field at 703 to 741 px, the header from
  728 px). A tap there went into the field: the phone raised its keyboard,
  which no focus op lowers again. Within 450 ms of the step, the roster also
  took that tap as the second tap of a double tap and jumped to the agent,
  which on the phone shows it on the Mac, so the tap seemed lost. A tap on the
  stop button there would have interrupted the agent. While the roll plays,
  the open card's reply area now takes no taps (`pointer-events: none`,
  carousel.css). Sandbox, 390 × 844 phone shell, 8 runs of 8 taps 360 ms
  apart, 7 px into the header: 0 taps reached the field (before: 1 to 4 taps
  in half the runs). After the roll a tap on the field opens it as before.
  The taps Tern drops (0.73.8) still happen. Not yet checked on the iPhone.

## Changes in 0.73.8

- **Quick steps play faster** (user, 2026-11-09: "what if the animation
  speed ramps up on successive taps?"). A step of the open card within 600 ms
  of the step before goes up one speed: 220 ms, then 150 ms, then 100 ms
  (`cs-q1`, `cs-q2`, lib/carousel.luau `Carousel.SPEEDS`); a slower step
  plays at 220 ms again. Keys (`j`/`k`, the arrows) ramp the same way. In the
  sandbox (390 × 844 phone shell, taps 0.5 s apart) the next card's header
  moved for about 190 ms, then 120 ms, then 90 ms. 0.73.6 said a quick tap
  could do nothing because the header was still moving under the finger;
  that was wrong. In the sandbox, taps less than about 350 ms apart lose
  about every second tap before the roster hears it, with the same count when
  the next header does not move, when the animation is faster, and when no
  reveal goes out at all. So the dropped taps come from Tern's input, not from
  the carousel. Not yet checked on the iPhone.

## Changes in 0.73.7

- **The open working card follows new activity** (user, 2026-11-09: "can
  the open working card also auto scroll to follow new activity?"). The
  stream now scrolls in Tern's own `scroll` node with `stick = "end"`
  inside the card's text box: it opens at the newest item and stays there
  as items arrive or grow, until you scroll up; then new activity leaves
  your place alone, and a round `↓` button at the foot of the text (or a
  scroll back down) goes back to the end and follows again. Tern keeps it
  on the device, so the phone follows without any reveal from the Mac. The
  roster's own follow (a reveal of a tail node each time the item count
  grew, which also pulled you back down while you read) and the stream's
  prompt-anchor reveal are gone. Sandbox (1280 × 860 dark, 760 × 900
  light, 390 × 844 phone shell, 874 × 402 on its side, a fixture that grew
  a message every 3 s): the newest item stayed in view each time; after a
  wheel scroll up the text stayed put as it grew and the `↓` button came;
  a click on it went back to the end and following went on. With the reply
  field active a touch drag over the text scrolls the lane, not the text,
  as it did before (same probe on 0.73.6). Not yet checked on the iPhone.

## Changes in 0.73.6

- **Quick next and previous taps land where you tap** (user, 2026-11-09:
  "i get some other jankiness when i try to quick scroll a list by tapping
  the next/previous card headers in a long list. stuttery/slow sometimes").
  Each card that opens reveals its prompt anchor in its text box (the
  response first, the prompt one scroll up). When the text box could not
  scroll that far (a short response), the reveal scrolled the lane instead,
  and the open card ended up to 351 px above its place (sandbox, 390 × 844
  phone shell, the `palette` fixture's 17 cards: from the sixth card on).
  The place after the roll (about 280 ms later) put it back with a jump, and
  a quicker next tap landed on a card further down the lane. In the agents
  view the card's place (or the reply field, while you type) now goes after
  the anchor, and the text box keeps its scroll: all 14 steps down the lane
  ended in place with no jump, and each quick tap that registered stepped
  one card. Not yet checked on the iPhone. Still open: a tap that comes while
  the roll plays (about 220 ms) can do nothing, because the next card's
  header is still on its way to the place under your finger (in the sandbox,
  4 of 8 taps 150 ms apart did nothing).

## Changes in 0.73.5

- **An open fold stays open while the turn goes on** (user, 2026-11-09:
  "when i expand a quiet line in a working radar card, it collapses when a
  new activity occurs (while im still reading)"). The stream keeps the
  turn's last 60 items, and a fold's id was its first item's number. In a
  long stretch of work, each new item dropped the first fold's first item,
  so its id changed and the fold closed. The first fold now keeps the id it
  had while its first item was among its items, in the same turn (a new
  turn's fold never takes it). A thought opened on its own
  line also stays open when a call joins it and makes a fold: that fold
  opens, and the next tap closes it.
- **A thought is one line and opens in place** (the user: "would be more
  useful to have one line thought with elipsis or pointer, then expands in
  place without repitition"). The title is cut with an ellipsis before its
  chevron. A tap shows the whole text in place of the title, without its
  bold marks; the title no longer repeats above the text. Sandbox
  (1280 × 860 dark and light, 390 × 844 phone shell): one line with `…`
  closed, the whole text wrapped open. The window sliding was checked in the
  tests, not in a sandbox. Not yet checked on the iPhone.

## Changes in 0.73.4

- **The open card keeps its place after the phone comes back** (user,
  2026-11-09: "sometimes the active radar card loses its alignment in the
  carousel after i unlock my phone or something, and thr top of the first
  card is cut off"). After every resize the roster placed the open card and
  then, with the render, revealed its prompt anchor, so the last reveal of the
  burst was the anchor inside the card's text box, not the card. The phone
  can coalesce frames that come close together and keep only the last one,
  so the card's place could be lost. The resize hook now places the card (or
  the field in use) again about 280 ms later, after the anchor; a later
  resize, key or tap cancels that second place. Sandbox
  (390 × 844 phone shell, to 1280 × 860 and back): the frames go card, anchor,
  card; the card ends 44 px under the lane's top with its response first.
  Not yet checked on the iPhone.

## Changes in 0.73.3

- **The rail against the phone's edge, the card wider** (user, 2026-11-09:
  "can it be hard against the phone edge so the agent card can expand (left
  right margins equidistant)"). On the phone the rail sat in a 22 px gutter
  inside a 28 px right padding, so the open card had 14 px of screen on its
  left and 44 px on its right. Now the rail is 10 px wide at the roster's
  right edge (the nearest a block can draw: Tern keeps 10 px round the
  region), its bars flush right, in the lane's own 10 px padding; the open
  card drops its 6 px outset beside the rail and has 20 px on both sides,
  18 px wider. On its side the lane lets the rail out into the lanes' 8 px
  padding, and the lane's right padding matches its left (4 px): the card has
  28 px on both sides. A window of 521 to 640 px keeps the 22 px gutter.

## Changes in 0.73.2

- **The rail is a slim segmented line in every palette** (user, 2026-11-09:
  "this still doesnt look like my recall of the proto ... it was a slim
  segmented line style"). 0.73.1 drew signal's glyphs on the rail (prototype
  J), so a lane of idle cards was a column of dots. Every palette now draws a
  3 px bar per card, as design C did, and the open card's bar is 6 px wide in
  the accent colour, part of the line, in place of the tinted capsule. The
  glyphs stay on the card's pill and in the projects view. With 6 px slots the
  phone on its side (874 × 402) now fits all 16 bars of the fixture's lane.

## Changes in 0.73.1

- **The rail looks like the prototype again** (user, 2026-11-09, of 0.73.0 on
  his iPhone: "this rail doesnt look like the prototypes i was show. what is
  this ugly big recrangle?"). 0.73.0 lined the pips up with the lane: it packed
  the pips above the open card into one group and the pips below into another,
  and stretched the open pip over the rest of the rail, so in a sandbox with
  the last of 16 cards open the open pip was a tinted block 333 px tall. Now
  each card has an equal slot (at most 56 px), as in the prototype; the slots
  are centred with auto margins (pips that do not fit start at the rail's top
  and are cut off at its foot, never drawn over the top bar), and the open
  card's slot is a capsule of the same size. Bars are 3 px (the open one 5 px)
  and glyph slots at least 14 px, as in the prototype; the phone keeps its
  22 px gutter and 18 px glyph slots.

## Changes in 0.73.0

- **The rail** (user, 2026-11-07, of the carousel prototype: "i like rail").
  The open card's neighbours are slim 36 px headers (the open card gains
  46 px); the lane has a rail of pips, one per card, that a tap opens; a step
  travels the lane in 220 ms (a jump of several cards moves every card as many
  places) and ticks the lane's `2 of 6`; the old open card's body is no longer
  waited for (the new card rises one place only). After a step the open card is
  placed again once the lane has settled. `lib/rail.luau`, `rail.css`,
  `tools/carousel-css.py`.
- **A Palette setting** (signal, multicolour, mono) colours the rail, the card's
  reason pill and the projects view's glyph from one function
  (`lib/palette.luau`); a classified turn's pill says its main request's group
  with a quiet `+N`, and the open card lists the other requests under the need
  sentence.

## Changes in 0.72.0

- **Native editing in every text field** (user, 2026-11-09: a tap in a word
  of Forge Queue's search field moved the caret there; he wanted that
  everywhere). The roster block asks Tern for its `edit` feature
  (`features = { "edit" }`; not `undo`, so `⌘Z` stays a key). In the field that
  takes the text (the card's reply, a dialog's own answer or note, the search,
  the new-agent filter and message, a quick reply's button text and prompt, a
  project's logo path) a click or a tap places the caret, a drag, a double or
  triple click, `⇧`-arrows and `⌘A` select, and typing, `⌫`, paste or `⌘X`
  over a selection replace it. `↑` and `↓` move between the drawn lines of a
  wrapped reply, and `⌘←` and `⌘→` go to the drawn line's start and end. Typing
  and deleting with no selection, `⏎`, `⇥` and `esc` stay the roster's keys,
  which now edit at the cursor. With Settings › Terminal › Native composer
  editing off, every key works as before.
- **The field that takes the text holds Tern's focus.** The roster routes keys
  by its own state, so a tap on any field (also on a transparent tap field that
  keeps the phone keyboard up) ends with the focus op for the field that takes
  the text, and an `edit` for any other field is ignored (`lib/native.luau`).
  Text, cursors and `decor` stay in step: an image token cut by an edit is plain
  text again, and a copied image file pasted over a selection replaces it with
  the image's token.
- **UTF-16 cursors.** The buffers still count characters (the saved view state
  holds characters); `cursor` and `anchor` go to Tern in UTF-16 units
  (`TextEdit.cursor16`, `lib/native_edit.luau`), so a caret after an emoji
  lands after it.
- **The new-agent launcher and filter are `input` nodes.** In step 1 `↑` `↓`
  `←` `→` choose a project. In a wrapped `editor` a long folder path would have
  turned `↑` and `↓` into caret moves, and `nowrap` clipped the caret out of
  sight, so the filter is one line that scrolls sideways. The launcher is the
  same kind, so a tap on it still grows into the filter as the same node (the
  phone keyboard stays); the message of step 2 stays a multi-line `editor`.
- Home, End, `⌘←` and `⌘→` in a text field with text now always move the caret
  in Tern's drawn lines (the field's own keys did the same by logical line);
  no roster binding uses them.
- Checked in a Tern 0.9.12 sandbox on fixtures, Mac and the phone client
  (a tap, then a tap inside a word, then typing): reply, dialog answer, search,
  new-agent filter and message, quick reply button text and prompt, logo path.
  Not checked on the physical iPhone.

## Changes in 0.71.0

- **The classifier replaces the judge** (user, 2026-11-08, after the verb
  study of 1,397 turns). One chat-model call per finished turn copies out each
  request the agent's text makes of you and gives it one of nine kinds
  (decide, provide information, check or test, authenticate, run commands, make
  changes, use an interface, contact others, wait or refrain). A turn with
  requests is `asks`, and the card's sentence is the main request's quote (the
  first request of the earliest group among decide, tell, sign in, do, wait);
  with none but a wait on someone else it is `awaits`; with neither it is
  `done`. The judge's System One request (`/v1/systemone`, `@judge`), its three
  choice questions and its confidence thresholds are gone. Nothing sets `unsure`
  any more (its card label stays for now); the phrase rules still set `offers`.
- **Input and transport.** The model reads every visible text block of the
  turn (no thinking, no tool calls), each named by what came before it, and
  the prompt that started the turn, at most 20,000 characters, the end kept;
  the host reads the transcript for it first, also while omp's status feed
  runs (the feed's reply ends serve only when that read cannot reach the turn's
  last message, and each such turn is logged). `tools/judge.sh` is now
  `tools/classify.sh` and posts `/v1/chat/completions` to `omp auth-gateway
  stdio` (14 s for omp, 20 s for the host). It returns the model's JSON object, or
  an error of kind `transport` (no omp, a status other than 200, a timeout:
  omp is skipped for 10 minutes) or `output` (not JSON: no pause). Either one
  gives the phrase rules.
- **Classifier model** setting: GLM 5.3 (`mistral/zai-glm-5-3`, the default),
  GLM 5.3 Flash, `@smol` or off.
- **Auto-dismiss** takes a `done` from the classifier and no longer reads a
  confidence (the evidence is in **Why an agent needs you**). The other guards
  stay.
- **The queue** weighs a classified `asks` as `asks` when its main request is
  to decide, to tell or to sign in, and as `offers` when it is to do something
  or to wait. Nothing else in the order changes.

## Changes in 0.70.2

- **Keep the roster's choices across reloads.** The block's saved state now
  includes the open or deliberately closed card, its projects-view placement,
  crew member, stream folds and pills, the prompt already revealed, search text
  and caret, active reply field, reply selection, send-mode choices, dialog
  checks and note field,
  past-session cursor, expanded repos, and open sheet. Sheets keep their page,
  selection and field drafts, including the new-agent form's step, project,
  prompt and options. The existing view, lane, cursors, reply drafts, project
  folds and layer chips still persist.
- **Restore after content exists.** The first list repairs hidden or missing
  cursors without reopening a deliberately closed card. The existing keyed
  `reveal` brings the selected open card back into view. Field focus travels
  with the last queued reveal, after the content frame; a different lane,
  size or field invalidates an old callback, and new input cancels it.
  Historical selections wait until the host's first look of this run has
  covered their directory (a directory with no sessions left is never in the
  list, so only that look ends the wait). The session explorer saves the file
  its selected row shows (after a search filters it) and follows that file,
  and logo drafts follow their project name if rows reorder. A removed project
  cancels its logo edit.
  `lib/view_state.luau` owns this logic; it uses block `save`, not another kv
  writer or a window-half local.
- **No replay of an in-flight sheet action.** A form with a pending action
  keeps its draft and asks you to check the result before trying again.
  Existing reply delivery recovery remains unchanged.
- **Exact scroll offsets still reset in Tern 0.9.12.** A fixed 30-row probe
  lost 176 px after both a package-file write and sandbox `sync`, even when
  all complete view frames were identical and `init` restored synchronously.
  An empty-first frame also lost the offset. The API provides keyed `reveal`
  but no block scroll event or offset getter/setter. This release restores
  choices and the selected card, not arbitrary wheel positions.

## Changes in 0.70.1

- **No subagent rows on needs-you or idle cards** (user, 2026-11-08:
  "subagents show as text on a needs you card … this is wrong"). The
  labelled `subagents` list above the message ran its rows together as plain
  text. Such a card now shows only its message and context line. A working
  card still lists subagents in its agents & jobs pill.

## Changes in 0.70.0

- **Reports can leave the queue by themselves** (experimental, off by
  default; user, 2026-11-07: "default stay, experimental dismiss setting"
  and "evidence will decide, not reflexive conservatism"). A new switch in
  the settings, **dismiss reports by themselves (experimental)**: a finished
  turn the judge reads as `done` with full confidence (1.0) moves to idle as
  `d` would, reads `auto ✓` there, and the dock says `a report moved to idle
  by itself`. Only the report of the turn that ended the spell goes (its
  message was written at least a second after a poll first saw the working
  spell, which `since` entries now record as `from_at`); waits for input,
  failed turns, a restart's idle, agents Tern no longer draws, crews' link
  failures and phrase-rule reasons never go. A poll that waited at a safe
  point dismisses only the spell it built the agent from, so a new spell
  another window stored meanwhile (a wait for input) stays. The dismissal is
  stored with the spell (`since` entries carry `auto`), so it ends when the
  agent's state changes, and Tern's own alert for the agent stays.
- **The threshold comes from whole turns.** An earlier study of last
  messages claimed 1 wrong dismissal in 80 at 0.9. Measured again on whole
  turns (344 of one week's 549, three LLM ratings), 0.9 and 0.95 each took 5
  turns that needed you, all of them a request to restart Tern on the iPhone
  to load a change. Only full confidence took none: 26 sampled turns, an
  estimated 21 % of the reports. On turns of several replies, judging the
  whole turn avoided 3 of the 4 wrong dismissals that the last reply alone
  gave at 0.9. Numbers in **Why an agent needs you**.
- Rebased on 0.69.0 and crews: an automatic dismissal places the agents
  again (`radar.place`) and stores `since` from the poll's last read.
- Checked with `bash tests/run.sh` (the rule at the threshold, just under it,
  the spell checks, and a crew's `not taken` handoff that outranks a judged
  report) and in a sandbox on the fixture: with the switch off, the `stale`
  scenario's judged report (confidence 1.0) stays in needs you; switched on
  from the settings sheet, it moved to idle with `auto ✓` at 1280 × 860,
  1000 × 860 (where the dock shows the note) and 390 × 844, and the
  finished turn with no judged reason stayed. On a window wider than 1100 px
  the dock's hints leave no room for the note, as for any notice. Not checked
  with real agents (omp's judge role answers no turn through the stdio
  gateway until omp ships its fix) or on the iPhone.

## Changes in 0.69.0

- **The judge reads the whole turn, not its last message** (user,
  2026-11-07: "i can see it failing if the main response is followed by a
  post hook ans quick follow up ... and the latter is judged not the real
  response"). A turn runs from your prompt to the next one, and keeps each
  complete reply with what made omp write it: a rule check, an advisor's
  review, a background job's result, an omp reminder, another agent's
  message, or nothing at all (a stop hook). A turn of several replies is
  judged as one: the end of its first reply and of each later one, each
  named, and the card's sentence comes from any of them. The open card
  shows the replies in order, each later one under `after a rule check` (or
  what came before it). See **Why an agent needs you**. The transcript
  reader passes hidden messages as stubs of their kind; the omp feed
  extension writes `turn.replies` and `turn.last.after` (`omp/FEED.md`).
- **The judge is omp's judge role** (user, 2026-11-07: "why aren't we
  using omp judge role, with its fallbacks?"). `tools/judge.sh` sends
  `@judge` to `omp auth-gateway stdio` and nothing else: your omp chooses
  the model and its credentials, and the TypeSafe key in the
  macOS keychain is no longer read. The log line names the model that
  answered. In omp 18.18.0 the stdio gateway picks only chat models, so
  `@judge` answers 404 (`modelRoles.judge` names a judge model) or 422 (it
  falls through to a chat model), and the phrase rules decide until omp ships
  can1357/oh-my-pi#15231. Before this change the keychain path answered
  402 since 09:34 on 2026-11-07, so live cards were
  already labelled by the phrase rules.
- **With crews and the handoff tool** (rebased on 0.67.0 and 0.68.0):
  crews' `awaits` phrase rule reads the whole turn too, but another
  agent's message ends an earlier wait (see **Why an agent needs you**).
- **What came before a later reply comes from the session's entries.** A
  real omp showed that omp writes many hidden messages (its to-do reminder,
  custom message entries) with no message event: the feed said `after: []`
  where the session held a reminder. The writer now reads them back to the
  reply before, as the transcript fold does.
- Checked with `bash tests/run.sh` (the fold on real-shaped turns, the
  reader's stubs, the feed reader and writer, the request), on 87 real
  turns of the user's sessions read through the production reader in growing
  reads and judged with the new request (numbers in **Why an agent needs
  you**), and in a fixture sandbox (`stale`: a reply that offers, then a
  correction after a rule check) at 1280 × 860 dark and light, 760 × 900
  and 390 × 844, with crews' `crew-asks` card open. A real omp (18.18.0,
  Haiku) with this extension wrote a turn of two replies, its to-do reminder
  between them, as `after: [developer]`. Not checked on the iPhone. An omp
  that loaded the feed extension before this version reads as before (its
  last reply) until it restarts.

## Changes in 0.68.0

- The omp extension provides a top-level `handoff` tool for agent messages and replies.
  It checks the target pane and sends one prompt with an envelope id and sender identity.
- `expects_reply` records waiting as a fact. Replies name `reply_to`, so crews close by id.
  Replies can ask another question; completed replies keep their sender idle.
  Old handoffs retain the existing title and time matching.
- The extension blocks direct `bash` text sends to omp panes and directs the model to `handoff`.
  Slash commands, keys-only sends, shell targets and commands it cannot parse remain unchanged.
  Inspect failures log once and leave the bash call allowed.
- The schema-1 feed adds optional envelope fields. The transcript fallback reads the same facts.
- Handoff envelopes keep sender titles readable. Prompt bubbles show the sender and task without routing metadata or reply instructions.
- Each target's paste and Enter run together, including concurrent calls from subagents.
  Subagent deliveries appear in the owning main feed.
- A handoff reports `it started` only when the receiver's own feed names its id within 3 s.
  Otherwise it says the receiver has not started it (a busy omp queues it) and not to resend.
- When Enter fails after the paste, later handoffs to that pane are refused until the
  receiver's own feed shows it took that very prompt (a newer turn proves nothing: an earlier
  queued prompt can start while the draft stays). The refusal tells the agent to check the
  pane, and to ask you if the prompt line is empty. The tool never sends a blind Enter and
  never trusts a command's text as proof.
- Only omps started after this release have the tool and the guard; running omps keep the old
  extension until they restart.

## Changes in 0.67.0

- Open handoffs join agents into one **crew card** in the agents view.
- The card shows the root's task, its project, and the number of crew members.
- Native member tabs show state lamps and needs badges. The first need opens by default.
- Replies, dialog answers, done, close, interrupt, and menus target the selected member.
- Answering or dismissing clears the member pick. The next need then opens.
- `;` and `'` select the previous and next member. They do not switch members while a field has focus.
- Closed cards show the first ask and `+N more`. The earliest needs-member cache orders the crew.
- Lane counts count agents, not cards. A compact row links members to a crew in another lane.
- Projects still show each agent under its project.
- Crews replace two-agent loop cards and handoff-rate counters.
- An agent's prompt from another agent (`[LEAD session] …`) shows on the left with the sender's name, not `you`.
- **Data:** omp's feed sends every handoff of a turn (`turn.hands`, see `omp/FEED.md`), and the transcript reader keeps all of them. `lib/links.luau` places agents by six rules: a handoff alone never makes the sender wait. It waits only for a visible receiver; a receiver hides only behind a live driver; a busy receiver means the message is queued; you end a link; and a failure (`not taken`, `unanswered`) goes to needs you first. Open handoffs survive the sender's next turn (host kv `links_v1`). The judge has a new `awaits` reason.
- omps started before 0.67.0 send no `turn.hands`; their crews come from the transcript until they restart.

Run `bash tools/shots.sh crews` for the fixture screenshot matrix.
The Mac phone shell does not prove physical iPhone touch or keyboard behavior.
Fixture shots: [closed, two needs](docs/crew-both-wide-dark-closed.png),
[open, dark](docs/crew-both-wide-dark-open.png),
[open, light](docs/crew-both-wide-light-open.png),
[phone](docs/crew-both-phone-open.png), and
[landscape](docs/crew-both-side-open.png).

## Changes in 0.66.2

- **The new-agent message is uncapped again** (user, 2026-11-07: "step 2
  of the new agent may be an exception"). It grows with its text, up to
  55 % of the form, as before 0.66.1. The reply field and a dialog's own
  answer keep the four-line cap.

## Changes in 0.66.1

- **Fields stop at four lines, then scroll** (user, 2026-11-07: "composer
  field needs max height (about 4 lines) and should then scroll. have had ui
  bugs when it encroaches on content either side"). The open card's reply
  field, a dialog's own answer and the new-agent message grow to four
  lines, then scroll inside themselves. Tern's editor `maxLines = 4` keeps
  the caret in view as you type or move it. Tern sizes that cap with a
  16.5px line, so `cards.css` and `new-agent.css` set four of the field's
  own lines (78px, 90px) with `!important`, and a transparent border under
  the caret makes Tern scroll the whole line into view.
- Checked in a sandbox on the fixture with eight typed lines: the reply at
  1280 × 860 and a dialog answer at 390 × 844 show exactly four lines with
  the caret's line at the bottom; twelve `↑` scroll back to the first line
  and a wheel scrolls the field. The new-agent message showed four lines at
  1280 × 860, 390 × 844, 390 × 464 (keyboard up) and 874 × 402, with the
  details above and the bar below unmoved. Not checked on the iPhone.

## Changes in 0.66.0

- **Your prompt is one scroll up, chat style** (user, 2026-11-07: "the
  prompt button could be replaced by a scroll up feature in the content
  area. default the card content scrollback starts at the response/work";
  design A of prototype `prompt-scroll`, with the peek). The open card's
  text starts with the turn's prompt as a chat bubble on the right and
  `you · 7m ago` under it, on working, finished and dialog cards. When a
  card opens (or its turn, lane, view or window size changes), its text
  scrolls to the response; the time line and the bubble's foot peek in at
  the top edge. The stream pill has no prompt segment any more.
- Checked in a sandbox on the fixture: at 1280 × 860, PILOT, LEDGER and
  SHIP open at the response and a wheel up shows the prompt, with the lane
  and card header unmoved; at 390 × 844 in the phone client a finger drag
  shows it. The fixture now gives finished and asking agents a prompt. Not
  checked on the iPhone.

## Changes in 0.65.5

- **No lamp on idle cards** (user, 2026-11-07: "is a lamp valuable here? its
  inferred by the lane?"). Every idle card drew the same grey dot, which the
  lane's heading already says. In the agents view an idle card now starts with
  its project's mark; the projects view, which mixes states, keeps the lamp.
  Checked in a sandbox at 1280 × 860.

## Changes in 0.65.4

- **A loop waiter's pill sits under its title** (user, 2026-11-07: "the pill
  cramps the header title and needs to be moved below it"). The muted
  `⇄ waiting on <holder>` of an idle agent in the working lane is on its own
  line under the header row, and may take the card's whole width; the title
  keeps the row. A needs-you card's reason pill stays in the row.

Checked in a fixture sandbox with the holder in the needs-you lane, at
390 × 844 (open card) and 1280 × 860 (closed card). Not checked on the
iPhone.

## Changes in 0.65.3

- **Idle cards: the project mark in the header, no folder line** (user,
  2026-11-07: "idle cards use a dir line under the header, but they shouldve
  like the other lanes: project logo in header only"). In the agents view an
  idle card's header leads with the project's mark after its lamp, as needs-you
  and working cards do, and the open card no longer shows the project and
  folder line under it. The projects view keeps the line. Checked in a sandbox
  at 1280 × 860.

## Changes in 0.65.2

- **A subagent shows once in agents & jobs** (user, 2026-11-07: "subagent
  shows as both an agent and a job?"). omp lists each async subagent as a
  background job too (type `task`, its id the subagent's name), so the
  hovercard showed it under agents and again under jobs, and the pill
  counted it twice. A `task` job whose id names one of the card's subagents
  is now left out of the list and the count; a `task` job with no subagent
  row stays. The fixture's PILOT has such a twin. Checked in a sandbox at
  1280 × 860: `3 agents · 3 jobs running`, FixTotals once.

## Changes in 0.65.1

- **No "now" on a working card's header** (user, 2026-11-07: "the working
  card shows "now" in the header - seems redundant"). In its first minute a
  working card shows no age: the spinner already says it works. From one
  minute it shows `1m`, `12m` as before.

## Changes in 0.65.0

- **Stop moved from the card header to the reply field** (user,
  2026-11-07: "chat ui typically puts the stop button in the composer"). An
  open working card's empty reply field holds a round stop in the send's
  slot, in the text colour so it does not read as send. Text in the field
  puts the send arrow there; *interrupt and send* (`⌃3`) still stops the turn
  and sends it, and the field's × brings stop back. The stop opens the same
  interrupt sheet as `i`. The header keeps only the branch icon and ×, so stop
  no longer sits beside the × that closes the agent. A folded working card has
  no stop: open it, or press `i`. An open working card that draws no reply
  field (a loop pair's tail) keeps stop at its top right.

Checked in a sandbox on the fixture at 1280 × 860 dark and light, 760 × 900,
390 × 844 in the phone client, 390 × 430 with the keyboard up and 874 × 402:
the stop shows in the empty field, the arrow replaces it once text is typed,
and the × brings it back; a click (Mac) and a touch with the keyboard up
(phone client) open the interrupt sheet, and the touch puts the keyboard away.
At 760 × 900 and 874 × 402 the open card is taller than its lane, so the
reply field, and with it the stop, needs a scroll of the lane, as the send
arrow did before. Not checked on the iPhone.

## Changes in 0.64.11

- **Shared kv keys survive a lost update too** (user, 2026-11-07: "fix the
  shared keys too"). Settings, `since`, `restarts`, `history`, `omp`,
  `omp_keys`, the model roles, claims, the requests and the export lease are
  written by several windows (and the lease by the host), so 0.64.10 left
  them unwatched. Each write now also stores a stamp `<key>~w` with the
  writer's id and count. Within 10 s, a key whose stamp is back to one it
  replaced is written again with its stamp; a new stamp is another writer's
  deliberate write, even of the old value, and stays.

Checked in a fixture sandbox at 1280 × 860: 5 of 5 close-and-reopen rounds
showed all 20 agents; a settings toggle stored `settings~w`. Unit tests cover
a deliberate write of the old value, a lost shared write, a lost first write
and another writer's delete. Not checked on the iPhone.

## Changes in 0.64.10

- **A new roster no longer shows "loading agents…" for good** (user,
  2026-11-07, "yes" to tracing the empty roster). The window halves (the app)
  and the host half and blocks (the daemon) each write the whole `kv.json`
  from their own copy. When the host wrote `roster_blocks` 1 ms after the
  window wrote the pointer to a new roster's list, the pointer was gone: the
  block never found its list, and the window, which writes a list only when it
  changes, never wrote it again. The mirror case dropped `roster_blocks`, and
  the window then wrote no list for the roster. Any key could be lost this way,
  including the roster's outbox (a send), the acks and settings.
- **Every one-writer kv write is watched** (`lib/kv.luau`): for 10 s after a
  write, a key that is back to a value it held before (any of the writer's
  earlier values in that time) is written again, at most 3 times; any other
  value is left alone. This covers the list pointers, `roster_blocks`, the
  outboxes, the acks, the window summary and the host's keys. Keys that every
  window writes (settings, `since`, `restarts`, `history`, the export lease,
  claims) are not watched, since another window may set the old value back on
  purpose; they can still lose a write. The window half checks every second,
  the block every 250 ms and the host half every 2 s; each write again goes to
  the log (`a kv write was lost; written again`).

Checked in a sandbox at 1280 × 860 by closing the roster's tab and opening a
roster at once: before, 2 of 2 fixture rounds showed "loading agents…" for
good; after, 8 of 8 fixture rounds showed all 20 agents and 5 of 5 real-mode
rounds did not show "loading agents…"; 6 of the 13 logged a lost write written
again (the list pointer, `roster_blocks`, the outbox and the window summary).
Not checked on the iPhone.

## Changes in 0.64.9

- **Keep typing while using nearby controls** (user, 2026-11-07: "checks
  across all my plugins for similar cases of keyboard dropping when user
  wants to take an action that should persist it"). Search keeps its keyboard
  through lane and view tabs, project layer chips and project folds. The
  working composer's back control and image removal return typing to the
  reply field. Each uses a transparent field with one focus action, without
  a duplicate click action on the Mac.
  Stream folds, tool details and the stream's segment picker also keep typing
  in the reply or search field.
  The open stream detail scrolls within the keyboard-height layout, even
  beside a reply with images.
- **Scroll without dropping the keyboard.** A field behind each scroller
  catches touches on text, headings, gaps and empty results: card messages,
  dialog content, lanes, projects and the settings editors. Permanent keyed
  wrappers keep editor paths stable while focus changes. The lane backdrop
  follows its viewport without changing the carousel's card heights.
  Reply images scroll in one row instead of clipping later rows above the
  keyboard.
  The focus returns with the last queued reveal, so a later frame cannot
  replace it. The lane backdrop also covers empty space below a short list.
- **Actions that finish an edit still finish it.** Send, search ×, dialog
  back-to-options, settings page changes, save and cancel keep their existing
  behavior. Quick replies already hide while the reply field is active.

Checked with fixture data in Tern's phone client at 390 × 844 and 390 × 430,
using touch taps and drags, `softkeys.typing`, and text entered after each
action. Checked Mac clicks at 1280 × 860. Tests cover the permanent field
paths and the absence of duplicate click actions. The outer edge of the
settings sheet (Tern's native overlay) still drops the keyboard. The physical
iPhone is not checked.

## Changes in 0.64.8

- **The stream no longer drops to one line every minute** (user,
  2026-11-07: "i still see the history disappear, replaced by one line at the
  top, and reappear"). Each minute the host checks that every omp still runs
  (one `ps`), and it cleared the last answer while the check ran, so for one
  poll every agent's feed counted as lost; a quiet agent's 60 s heartbeat
  also met the reader's 60 s age limit. For an omp started before 0.63.0 the
  lost feed dropped the open card's stream, leaving the header's step line,
  until a full transcript read ended. Now the last answer holds while the
  next check runs, a feed is fresh for 90 s (1.5 heartbeats), and a feed that
  comes back for the same turn keeps the stream it had.
- **A call that ends before the transcript has it stays in the stream**,
  ended, instead of leaving the card until the next read.

Watched in a sandbox with a real omp, 150 s per run sampled every 0.2 s,
with a 70 s call: on 0.64.7 (pre-0.63.0 feed) the stream vanished for 3 s
after each minute's check with only the step line left; on 0.64.8 it never
vanished, on the old feed and on the current one. Not checked on the iPhone.

## Changes in 0.64.7

- **The running call shows even when the transcript lags** (user,
  2026-11-07: "sometimes the active tool call is nested under a fold, so no
  activity is visible"). An omp started before 0.63.0 gives the card its
  stream from the transcript, which the host reads after omp writes it, and
  holds while a read starts over; the call that runs now was then missing or
  still sat in a fold. Every omp's feed sends the turn's last calls with
  their start and end as they happen, so the stream now takes those times,
  and a call the feed says runs that the stream does not hold yet ends the
  stream with its spinner.

Checked with transcript tests (each fails before the change) and in a
sandbox with a real omp on the pre-0.63.0 feed and a 3.7 MB session, where
the running call stayed last with its spinner. Not checked on the iPhone.

## Changes in 0.64.6

- **The reply field's × keeps the keyboard up** (user, 2026-11-07: "if im
  in the on-card composer with the keyboard open, clicking x to clear the
  prompt causes the keyboard to close"). A tap on a plain button drops the
  iPhone's keyboard, so the × now carries a transparent field: its focus
  clears the draft (or omp's guess) and gives the focus back to the reply
  field when you were typing there. With no field in use (a Mac click), the
  × clears and no field takes the keys.

Checked in Tern's phone shell at 390 × 844: after a tap on the reply field and
typed text, a tap on the × left `softkeys.typing` true (0.64.5: false), the
field empty and focused, and new typing went into it. A Mac click on the ×
of an unused field cleared omp's guess and left no field active. Not checked
on the iPhone.

## Changes in 0.64.5

- **Step 2's details scroll with the keyboard up** (user, 2026-11-07: "id
  like to be able to scroll the content while keeping the keyboard open.
  works on stage 1, not 2"). The keyboard layout hid the project's details
  and gave the composer the whole room; now the details stay as their own
  scroller and the composer keeps at most half. A drag that starts on a
  plain button or text drops the iPhone's keyboard, so each detail row now
  carries a transparent field that opens the card or resumes the session (in
  place of its click action, which would act twice on a Mac click), and one
  field lies behind the whole details for the headings, gaps and empty room;
  its focus gives the typing back to the message.

Checked in Tern's phone shell at 390 × 430 with the keyboard up: drags from
a row and from a heading scrolled the details 84 px and kept
`softkeys.typing` true; taps on a heading and on the empty room kept typing in
the message; a running row's tap opened its card, a past row's tap resumed it
(`omp --resume`, the agent count 20 → 21); a Mac click on a row opened the
card once. Not checked on the iPhone.

## Changes in 0.64.4

- **The running call is last in the stream, not under the title** (user,
  2026-11-07: "the current command shows immediately after the header, which
  breaks the oldest > newest sequencing"). While an open working card shows
  its stream, its header has no step line; the call that runs ends the
  stream with a spinner.
- **An older omp's calls have times**: the transcript reader keeps a one-line
  stub of every tool result (its call id, its time, whether it failed), so a
  call starts at its message and ends at its result. A call with no result
  yet runs. Before, only failed, `todo` and `ask` results were read, so an
  omp started before 0.63.0 never showed a running call or a fold's time.

Checked in a sandbox with a real omp on the pre-0.63.0 feed at 1728 × 1050:
folds read `worked 3s · bash`, and the call that runs sits last under
`working 1s · bash` with a spinner. Not checked on the iPhone.

## Changes in 0.64.3

- **Nothing in the new-agent form moves any more** (user, 2026-11-07: "i can
  still produce some movement of elements on both stages"). A probe drove the
  form in a fixture sandbox and logged where its parts sat after each step.
  In 0.64.1 the head and the cards moved 35 to 314 px on a filter, on each
  step change and when the message grew, because the column sat on the field
  at the foot; the model and thinking pills changed width with their labels,
  moving the pills after them; and the keyboard's rules changed the padding,
  moving the head 10 px. Now the head stays at the top and the field at the
  foot, the content fills the room between them from its top, the pills keep
  fixed widths, and the phone with its keyboard up keeps its padding. On a
  tall Mac window the column is at most 680 px high, centred.

The same probe after the change, at 1280 × 860 and in Tern's phone shell at
390 × 844: only the content's bottom edge and the field move, as the message
grows or the step changes. The keyboard still moves the whole block 8 px:
Tern's phone shell shortens its own top bar. Not checked on the iPhone.

## Changes in 0.64.2

- **An open working card keeps its stream while the agent works** (user,
  2026-11-07: "the hovercard keeps disappearing and reappearing as the agent
  works", "the history (content) does the same"). An omp started before
  0.63.0 sends no stream items, so each new revision of its feed dropped the
  stream and started a transcript read from the start; the card lost its
  stream, pill and hovercard until the read was done, and showed older turns
  while it ran. The card now keeps the stream it had until that read is done
  (`Transcript.hold`); on a new turn it shows its fill until then. An omp
  started since 0.63.0 sends the stream itself and never needed the read.

Checked in a sandbox with a real omp on the old feed and a 3.7 MB session:
before, the card's stream was missing in 95 of 159 samples over 35 s; after,
in none, and the prompt hovercard stayed open for the whole turn.

## Changes in 0.64.1

- **The new-agent form's second step fills the phone** (user, 2026-11-07:
  "step 2 with no keyboard sometimes doesnt fill to top"): on the phone the
  project's details run from the head down to the composer, not from the
  composer up, so a project with few agents leaves no blank space at the top.
  On the Mac the column still sits on the field at the foot.
- **The composer keeps its bar inside its box** ("when the keyboard opens the
  setting pills spill onto the border of the composer"): the box is never
  shorter than a line of message and its bar, clips what it holds, and with
  the keyboard up takes all the room under the head.

Checked in Tern's phone shell at 390 × 844 (a project with two agents and
one with three) and at 430, 380, 340 and 300 px high (the keyboard), and at
1280 × 860. Not checked on the iPhone.

## Changes in 0.64.0

- **The new-agent form, redrawn** (user, 2026-11-07: "it doesnt look great
  yet"). One column (860 px at most) whose head, content and field sit
  together on the field at the foot, so the form rises out of the launcher.
  **Where**: denser project cards, three across, each with what the project
  was last about. **What**: the project's agents and past sessions side by
  side, then the composer.
- **The start arrow is in the composer** ("the send button must be in the
  composer box, no new line"): the message, then the box's own bar with the
  worktree, model and thinking pills and the round arrow.
- **omp's own keys for model and thinking** ("the shortcuts should be same as
  omp for role/effort"): the form reads omp's keybindings file and cycles the
  model role with `app.model.cycleForward` / `cycleBackward` and the thinking
  level with `app.thinking.cycle` (omp's defaults `⌃p`, `⌃P`, `⇧⇥`). Option
  chords work as macOS types them (`⌥p` arrives as `π`). The worktree is `⌃⌥w`.
- **A worktree agent's card keeps the main checkout** (0.62.0 put such agents
  on their repo's card, but a project whose agents all ran in worktrees took
  a worktree folder as its directory, so its plus started there): an agent
  now carries its folder's place in the main checkout (`home`, from the
  worktree's `gitdir:`), and the card's directory counts that.

Checked in a fixture sandbox at 1280 × 860 (dark and light), 760 × 900,
874 × 402, and in Tern's phone shell at 390 × 844 and 390 × 464: launcher,
card, option and back-chip taps kept `softkeys.typing` true, the plus opened
the composer with the keyboard up, × dropped it. Real key presses on the
sandbox window: `⌃p` chose slow, `⌥p` twice went back through default to
smol (the fixture binds omp's backward chord to `alt+p`, as the user's file
does), `⇧⇥` chose thinking off, and no `π` reached the message. Not checked on
the iPhone.

## Changes in 0.63.0

- **The open working card is a stream** (user, 2026-11-06/07, after the
  stream prototype: "foot + hovercard. make sure they're conditional on
  active jobs/to-do. deploy"). One body replaces the three layouts of 0.60
  (the Working card setting and `[` `]` are gone). Whole messages alternate
  with folded stretches of calls and thoughts.
- **A foot pill** opens the prompt, the open plan, or the running agents and
  jobs in a hovercard. Finished-only activity and a closed plan add no
  segment; with none, there is no pill.
- **Follow the turn:** the open working card reveals its tail when new
  items arrive. Stable turn indexes keep open calls open as older items drop.
- **The omp feed sends the turn's items, the prompt and omp's background
  jobs** (`turn.items`, `turn.prompt`, `jobs`; omp/FEED.md). An omp started
  before this version's feed file sends none until it restarts: its card
  falls back to the transcript (no call outputs, no jobs).
- Needs-you and idle cards keep their message body.
- Reader limits: 60 stream items; 2,000 characters per message and prompt;
  1,200 per thought; 120 per thought title; 600 per input and output;
  12 background jobs.

## Changes in 0.62.0

- **The new-agent form takes the block** (user, 2026-11-06): both steps hide
  the roster and top bar. **Where** uses compact project cards, two across
  on the phone. **What** holds project details above the options and composer.
- Start options choose an omp-managed worktree, a configured model role and
  thinking level. Every form starts with omp's defaults; no per-project memory.
  Touch fields keep the keyboard open. `⌃⌥w`, `⌃⌥m` / `⌃⌥M` and `⌃⌥t` change
  the options without typing characters; Tab stays reserved.
- Backspace needs a fresh press on an empty message. Repeats within 400 ms
  cannot take the form back when a held key empties the message.
- An agent in a linked worktree (omp's `worktree.onStart: create` puts it in
  `~/.omp/wt/wt-<stamp>`) is on its main repo's card, not on a card named
  after the worktree folder: the `.git` file's `gitdir:` names the repo.

Checked in a fixture sandbox at 1280 × 860 (dark and light), 760 × 900,
390 × 844, 390 × 464 and 874 × 402, with the phone client for touch: every
option by key and by tap (the keyboard stayed up), a held ⌫ that stayed in
step 2 and a fresh ⌫ that went back, and a start whose command was
`omp --model openai-codex/gpt-6.1-terra --thinking low --config <data>/new-agent-worktree.yml`.
A real omp started with that overlay in a scratch repo said `Creating
worktree on wt/<stamp>` and `git worktree list` showed it under `~/.omp/wt`;
the probe's worktree and branch were removed. Not checked on the iPhone.

## Changes in 0.61.0

- **One new-agent form, two steps** (user, 2026-11-06: `flow`, "build it").
  **Where** shows projects by recent activity beside their agents and past
  sessions. Type a filter or a full folder path, choose a row, then write the
  message in **what**, below the dimmed roster.
- A project or repo plus opens **what** directly. The old in-card input and
  pending-start line are gone; past sessions keep their `resuming` line.
- The launcher, filter and message share one editor path. Invisible fields
  over the rail rows, back chip and project plus preserve the phone keyboard.
- The dock follows the step. Tab does nothing; Backspace on an empty message
  returns to the selected project. Return follows the existing setting.

Checked in the fixture-only `na-flow` sandbox: launcher → filter → message →
start raised the agent count from 20 to 21 and showed `agent started`.
Project `n` opened the message directly; empty Backspace returned to the
same project. Escape cleared a filter, then closed. `~/new-place` offered a
custom row and started an agent. Context rows opened a card or resumed a
past session; the project card kept its `resuming` line.

The phone client reported `softkeys.typing: true` after launcher, project-row,
back-chip and project-plus taps. Text from the plus arrived in the message.
Close reported `false`; another launcher tap reopened it. Screenshots cover
390 × 844, 390 × 464, and both steps in light and dark at 1280 × 860,
760 × 900 and 874 × 402. The fields, rounded corners and step-specific dock
hints fit those sizes. This checks the simulated phone client, not a physical
iPhone. The sandbox is stopped.

`bash tests/run.sh` and `bash tests/styles.test.sh` pass; styles total 200582
bytes. The new pure module has 32 checks. The analyzer still reports existing
repository errors, including Tern globals and nullable test nodes; comparison
against the unchanged branch base finds no added production diagnostics.

## Changes in 0.60.4

- **The card layout setting shapes working cards only** (user, 2026-11-06:
  "it was only meant to apply to working cards"). An open needs-you or idle
  card is back to its 0.59 body: its whole message, the subagents still at
  work above it under a `subagents` label, and the context line. The setting
  is now called **Working card**, and `[` `]` act on an open working card
  only. Checked with `bash tests/run.sh` and in a fixture sandbox at
  1280 × 860 and 390 × 844. Not checked on the iPhone.

## Changes in 0.60.3

- **A roster past the limit leaves the registry when it closes** (review of
  0.60.2). Since 0.60.2 only a window's close report drops a roster, but a
  window reported only the served rosters: a closed third roster stayed, and
  took the place of a served roster that closed later. kv `roster_blocks`
  now also lists the rosters past the limit (`excess`), and a window reports
  their close too. Checked in a fixture sandbox with the limit set to 1: the
  second roster was listed past the limit, left the registry 5 s after its
  tab closed, and a third roster took the first's place when the first
  closed.

## Changes in 0.60.2

- **A live roster stays served** (user, 2026-11-06: "it seems stuck - it
  shows this session as working before i prompted it"). The roster opened at
  22:23:40 kept the list it got when it opened: the registry (kv
  `roster_blocks`) was empty while its pane was live (`tern ls`, `tern
  inspect`), so no window stored its list. A roster left the registry when a
  window reported its pane closed, or when the host's `tern.pane.list()` had
  listed its pane and no longer did; the user's daemon (29 October, under app
  0.9.12) leaves roster block panes out of that list, so the second rule is
  the one that can drop a live roster, and it is gone. A plugin reload brought
  the roster back (registry `[549]`, list revs 2 and 3 within 4 s).
- **A close after a reload counts**: a window reports a closed roster again
  60 s after its last report (`Registry.REFRESH_S`). Before, a report written
  before a reload was never renewed, and a report from before the block's
  `init` is ignored, so that roster stayed in the registry.
- **The host logs the registry**: each new set of served rosters and each
  roster that leaves it, with the report's time.

Checked with `bash tests/run.sh` (`tests/registry.test.luau` covers the new
rules). The cause is inferred: no log said which rule dropped the roster at
22:23; the new log lines will.

## Changes in 0.60.1

- **A confirmation starts on its confirm button** (user, 2026-11-06: "x
  then enter should close the card (per the tooltip), but enter actually
  cancels"). The ⏎ cap was on the confirm button while the cursor started on
  Cancel. Close, interrupt, restart and bring now start on the button with
  the ⏎ cap, so `x` `⏎` closes; `⇥` `←` `→` go to Cancel and `esc` cancels.

## Changes in 0.60.0

- The release added three working-body layouts. Version 0.62.0 replaces
  them with the stream described above.
- **The turn's calls fold as Tern folds them**: `working for 14m · read ×4 ·
  bash ×3 · 3 thoughts · 1 failed`. `Transcript.work(pane)` counts every call
  of the turn by tool, the failed ones once each, and the thinking blocks.
  The old count stopped at the last eight. A read that began inside the turn
  marks the counts as a floor (`calls 8+`).
- **The omp feed sends the count**: an optional `turn.work` in schema 1
  (`omp/FEED.md`). An omp started before the feed file changed sends none, so
  its card counts the last eight calls as a floor until it restarts.
- The open working card's header keeps its step. Once the to-do list is read,
  the bar and phase line move to the plan part, and the loop line moves to
  the body. The labelled sections (now, subagents, to-dos, tool calls) are
  gone.
- Checked in a fixture sandbox at 1280 × 860 (dark and light), 760 × 900,
  390 × 844 and 874 × 402. Not checked on the iPhone, nor with a real omp
  feed.

## Changes in 0.59.1

- **`x` closes a needs-you card and `d` marks it done** (user, 2026-11-06:
  "make the x key match the icon, and use d for mark as done"). `x` opens the
  close sheet as the header's × does; `d` dismisses (moves the agent to
  idle). `X` still closes any card. Checked with `bash tests/run.sh` and in a
  fixture sandbox (the dock lists both; `x` opened the close sheet).


## Changes in 0.59.0

User, 2026-11-06: "can the closed cards show the time too? and remove the
wait time from the header. and change the tick to a cancel x in the header -
it will kill the session. if the user wants to mark as done (move to idle)
they could long press and select from menu".

- **Closed cards show the cache time** above the end of the fill on their
  bottom-edge bar, as the open card does.
- **No wait time in a needs-you card's header**: the cache bar carries the
  time.
- **The header's check is now the close x** (`sheet-close`): it opens the
  close sheet, which ends the agent's program.
- **Mark as done is in the card's menu** (right-click or long press): it
  dismisses the agent, which moves it to idle. The `x` key still dismisses.

Checked with `bash tests/run.sh` and in a fixture sandbox at 1728 × 1050 and
390 × 844 (the x opens the close sheet). Not checked on the iPhone.

## Changes in 0.58.7

- **The cache time follows the end of its fill** (user, 2026-11-06: "the
  time should follow the end of the indicator position. same effect as the
  ctx window indicator and label"). The bar runs the card's full width, 4 px
  tall, right under the title row, and its time sits just above the fill's
  end on the title band, as the context line's percent does. No row is left
  under the bar. Checked in a fixture sandbox at 1728 × 1050 and 390 × 844.
  Not checked on the iPhone.

## Changes in 0.58.6

- **Closed needs-you cards keep their cache bar on their bottom edge**
  (user, 2026-11-06: "can you also show the line in the bottom edge of
  non-active cards?"). In the carousel the cards around the open one show
  their header alone; the bar now runs along that header's bottom edge, the
  full width, without its time. `tools/carousel-css.py` writes it for every
  carousel layout and undoes it in the two stacks. Checked in a fixture
  sandbox at 1728 × 1050, 1000 × 800 and 390 × 844. Not checked on the iPhone.

## Changes in 0.58.5

- **A dialog card's question has no rule above it** (user, 2026-11-06:
  "remove the line, and make the question part of the scrolling content").
  The question was already in the card's one scroller with the message and
  the options; only its top border set it apart.
- **The cache bar meets the title row's band** ("remove the gap between the
  cache indicator and the header"): the 4 px gap above the bar is gone and the
  time hangs from the bar's right end. Checked in a fixture sandbox at 390 ×
  844 and 1728 × 1050. Not checked on the iPhone.

## Changes in 0.58.4

- **The cache time caps the bar** (user, 2026-11-06: "put the cache time on
  the right end of the bar (cap / inline) to save a few pixels of height above
  the needs bar"). The time left sits at the bar's right end on its line; the
  lifetime label goes (the tooltip keeps it). The line is 12 px tall instead
  of 17. Checked in a fixture sandbox at 390 × 844 and 1728 × 1050. Not
  checked on the iPhone.

## Changes in 0.58.3

- **No rule above an open card's text; tight fades** (user, 2026-11-06:
  "there should be no bottom border. fade/blur immediately after the % text
  (tight margin) on both top and bottom of the content"). The text box loses
  its top border, the open needs card's header loses its bottom padding, and
  the text fades in and out over 12 px (12 px padding) right under the
  header's last line and right above the context line's labels. Checked in a
  fixture sandbox at 390 × 844 and 1728 × 1050. Not checked on the iPhone.

## Changes in 0.58.2

- **The cache line sits on the need line's fill** (user, 2026-11-06: "it's
  background fill should be the same as the need line below it"), not on the
  title row's band. With no need line under it, the header ends at its
  labels: no empty line is left above the text's rule.
- **The open text fades at its top too** ("with a blur to the card content
  (symetrical to the blur at the bottom of the card content)"): an 18 px fade
  and 18 px of padding at the top, as at the bottom; the rule above the text
  stays sharp. Checked in a fixture sandbox at 1728 × 1050 and 390 × 844.
  Not checked on the iPhone.

## Changes in 0.58.1

- **The cache line sits directly under the title row** (user, 2026-11-06:
  "move it directly under the title row, above the need line"). It is part of
  the header now (`ar-card-main`), between the title row and the need line,
  edge to edge. Checked in a fixture sandbox at 1728 × 1050 and 390 × 844.
  Not checked on the iPhone.

## Changes in 0.58.0

- **The cache line sits under the header** (user, 2026-11-06: "i'd also like
  to try the cache ttl bar under the header, not top"). A needs-you card's
  cache line follows its header (and the need sentence) instead of being the
  card's top edge; the card keeps its top border, and the carousel's
  neighbours show the header alone at 59 px. Checked in a fixture sandbox at
  1728 × 1050 and 390 × 844. Not checked on the iPhone.

## Changes in 0.57.5

- **The context rail is a border** (user, 2026-11-06: "still no bar on the
  phone until i tap in the composer, then a thin line appears near the
  percentage"). The rail and its fill were 1px tall boxes; the iPhone app drew
  neither on an open card until a tap moved the line, while the Mac drew both
  at every window height and offset tried. Each is now a 3px box with a 1px
  bottom border (`cards.css`, `ar.context` only), the same look on the Mac.
  Not checked on the iPhone: force-quit the app so it loads the new CSS.

## Changes in 0.57.4

- **The context line writes its window as omp does** (user, 2026-11-06: "the
  total size should be fewer chars, ie 1M"). Since 0.49.0 the context comes
  from the radar feed first, and the feed sends the window as a bare number,
  so the line said `1000000`. `Feed.compact` writes it the way omp's composer
  does (pi-utils `formatNumber`): `1M`, `1.5M`, `272K`, `8.2K`.
- **The missing rail** (same message: "occasionally the ctx window bar is not
  visible") was not reproduced. The Mac sandbox draws the rail with either
  total, and the iPhone app is an older Tern (handshake client 4, Mac 6). The
  phone screenshots with a rail (2026-11-04) predate the feed path; the one
  without it shows the feed's `1000000`. With this fix both paths hand the
  line the same props, so the phone gets the node it drew before.
  That link is a guess; not checked on the iPhone.

## Changes in 0.57.3

- **The last card fills to the bottom** (user, 2026-11-06: "i already have
  the first card taller to fill to the top. can you give the same treatment
  to the bottom card, so it fills to the bottom?"). The carousel's open card,
  when it is the lane's last, takes the room the next card's header would
  have had (`calc(100% - 67px)`, 38 px in the idle lane) instead of keeping
  it empty; a lone card takes the whole lane. `tools/carousel-css.py` writes
  it for every layout that has the carousel.

Checked in a fixture sandbox at 390 × 844 (needs you 6/6, idle 4/4) and
1728 × 1050 (idle 4 of 4). Not checked on the iPhone.

## Changes in 0.57.2

- **The open card on the phone is whole again** (user, 2026-11-06: "These
  sides of the card are cut off"). 0.57.1 ran it flush to the roster's sides
  with no side border or radius, so it looked cut off. It keeps its full edge
  and round corners now and sits 4 px in from each side (390 × 844: 20 to
  370 px); its neighbours stay centred under and over it.

## Changes in 0.57.1

- **Phone lanes are centred** (user, 2026-11-06: "remove the outer scroller
  on the lanes so the agent cards are centered on screen, with the active card
  full screen width"). At 520 px wide or less the lane keeps no scrollbar
  gutter (`scrollbar-width: none`; the old 12 px right and 4 px left padding
  became 10 px on both sides), the lanes lose their side padding, and the open
  card runs the full width of the roster with no side border or radius. Its
  neighbours in the carousel sit centred under and over it.

Checked in a fixture sandbox at 390 × 844 (needs you, idle open and closed,
working): the open card spans 16 to 374 px and its neighbours 33.6 to 356.4 px
(`ctl tree`). Not checked on the iPhone.

## Changes in 0.57.0

The user approved the settings standard on 2026-11-06: **"Overlay + glass, tabs by rule"**.
Settings now uses Tern's native side sheet or bottom drawer, a clickable blurred
scrim, native header and footer, and three pages: General, Replies and Logos.
Changed settings show Reset instead of a default marker. Other sheets stay unchanged.
General keeps 0.56.0's Return key choice beside the eight switches.

Run `bash tools/shots.sh settings` for each page at 1280×860 dark and light,
760×900, 390×844 and 874×402, plus field, switch and dismissal checks.
The fixture sandbox proves layout and mouse interaction, not the physical iPhone keyboard.

## Changes in 0.56.1

- **No lane panel where one lane shows at a time** (user, 2026-11-06: the
  panel "looks good in desktop mode where each lane shows but not in mobile
  mode when there are chips instead of lanes"). At 640 px wide or less (the
  phone) and 500 px high or less (a phone on its side), the lane chips choose
  one lane and the lane drops its `--well` fill and rounded corners, so the
  carousel's cards sit on the pane. Wider layouts keep the panels.

Checked in a fixture sandbox with Tern glass at 80 %: 390 × 844 dark and
light, 874 × 402, 600 × 900 and 1728 × 1050. Not checked on the iPhone.

## Changes in 0.56.0

- Added the shared **Return key** setting with Auto, Send and New line buttons.
- Applied the setting to card replies, dialog answers and option notes, project
  start-agent prompts, and the common new-agent form. Existing send buttons and
  in-flight guards remain; working replies keep their delivery-choice step.
- Field hints, key caps, the dock and the keys sheet show the active binding.
- Added mode × pane-size × Return-chord tests. Pane size is a touch heuristic;
  the physical iPhone is not checked.

## Changes in 0.55.4

- **A stuck project header keeps its round corners** (user, 2026-11-06:
  "the rounded edges become square"). The header that sticks to the top of
  the projects view while its card scrolls under it drew square corners, the
  card's straight sides running up past them. The card's edge is now a layer
  over its lines (`.ar-pbox::after`) and the header draws its own edge with
  the card's top corners, filling outside them with the pane's colour
  (`.ar-phead::before`). At the card's top the box's clip hides that fill;
  lower in the card it covers the lines under the corners. A hovered or
  selected line no longer hides the card's edge.
- **The dock no longer names the selected agent** (user, 2026-11-06: "This
  is unnecessary"). Its left end showed the selected agent's title and cache
  deadline, or the past session under the projects cursor; the card already
  shows both. The dock now shows only the valid keys, and a notice while one
  lasts.

Checked with `bash tests/run.sh` and fixture sandbox shots at 1280 × 600 and
1280 × 860 (dark, light, Tern glass at 80 %), 390 × 844 and 874 × 402: the
stuck header's corner fill measured 22,22,22 against the gap's 21,21,21 under
glass. Not checked on the iPhone.

## Changes in 0.55.3

The publish is split too. After 0.55.1 it was the largest part of the poll
that one call had to finish: on the user's main window, awake, it took 30.1 ms at
the 90th percentile and 38.1 ms at most (`poll.publish`, 2026-11-06 15:16 to
15:26) of the 50 ms a call may run, and 148.7 ms in App Nap.

- **Safe points in `publish_rosters`:** after the list is built, after this
  window's own list is stored, after the merge with the other windows, and
  after each roster's store. In a poll's run a call that has run 12 ms waits
  there; called from anywhere else (a roster's open, an action, the action
  loop) the publish runs in one call, as before.
- **A waiting publish stops when its facts are old:** `Cross.published`
  counts the publishes and the background rows taken out by a bring or close
  (`background_done`). A publish that waited and finds the count moved stops
  there; the other publish, or the next action step (`dirty`), stores the
  newer list.

Checked with `bash tests/run.sh` and two real-mode sandboxes, each with a test
copy that adds 25 ms of Lua to `WModel.build` and to `WModel.key`. In 90 s,
0.55.2 tripped the timer hook 5 times and stored no list. 0.55.3 tripped no
timer, and its summary beat stayed 2 s old. Both tripped once in the roster's
`open` command, whose publish runs outside a poll.

## Changes in 0.55.2

Fixes from a review of 0.55.1:

- **Background rows stay gone:** 0.55.1 read the other windows' fleet
  (`background`) before a safe point and set it after. A bring or close that
  ended while the poll waited (`background_done`) came back for one poll and
  could be acted on again. The poll now reads it with no safe point before it
  sets it.
- **`lib/slice.luau` is loaded once** (`Cross.Slice`). A `require` resolves
  its path on every call: 200 calls took 14.6 ms in an awake Tern 0.9.12
  sandbox. 0.55.1 asked for it at every safe point,
  once per agent too. On 2026-11-06 several hook trips (`500 ms, native calls
  included`) stopped inside that `require` in `drive` and `safe_poll`.

Checked with `bash tests/run.sh` and a real-mode sandbox that stored its
list.

## Changes in 0.55.1

The big part of the poll is split too (user, 2026-11-06: "can we fix the
plugin so the big poll part gets split too?"). In 0.51.0 the poll had safe
points only after the agent rows, after the states and after the export. The
part between the agent rows and the states held the turns, `since`, the list,
the contexts, the caches, the dialogs and the queue, and in App Nap it alone
took up to 250 ms.

- **Safe points** (`lib/slice.luau`) now come after the turns, after the
  store of `since`, after each agent of the list, after the list, after the
  contexts, after the caches and versions, after the dialogs,
  and after the queue. The poll times these parts under the same names
  (`poll.turns`, `poll.since`, `poll.cache`, `poll.dialogs`, `poll.queue`).
- **No lost dismissal:** no safe point sits between the read of `since` and
  its store. When the poll waited after that store, it reads `since` again
  before it binds the handoffs and stores them, and the list takes the
  dismissals and finished turns stored meanwhile.
- **One set at a time:** the turns view and the dialogs stay local until the
  list is done. A command that runs while the poll waits sees the last poll's
  list with its own views and dialogs. The background (other windows' fleet)
  is read with no safe point before it is set, so a bring or close that ends
  while the poll waits does not come back (a review of 0.55.1 found it).

Checked with `bash tests/run.sh`, and in two real-mode Tern 0.9.12 sandboxes
with a test copy that adds 20 ms of Lua to each part after the agent rows (as
in App Nap). The 0.55.0 copy tripped 7 times in its first 2 minutes,
including its `open` command, so its roster never opened. The 0.55.1 copy
tripped no hook in 3 minutes. Its roster showed a haiku omp's finished turn,
and a dismissal (`x`) stayed through 45 s of polls.

## Changes in 0.54.0

The shared-style prototype, approved by the user on 2026-11-06:

- Buttons, quick replies and filter chips use borderless theme fills and
  8 px corners. Primary buttons use an accent tint, not a solid fill.
- The header tabs lose their enclosing border. Active tabs, selected cards,
  project lines and session rows use tint instead of accent borders or
  inset rings. Selected labels have stronger weight.
- Empty and all-clear states separate the title from the explanation.
  A search with no matches explicitly says it hides the agents.
- Reduced-motion rules disable every roster animation and transition,
  including editor carets. Keyboard focus keeps its visible outline.
- The closed start-an-agent pill, transparent dock and scroll fade stay.

The fixture screenshots cover dark and light themes, narrow and phone
layouts, selected cards, project lines, the session sheet and empty states.
The style prototype's before/after captures stay outside the repository.

## Changes in 0.53.1

- **The selection follows the last card** (user, 2026-11-05: "prompting
  the last agent in the needs you lane should probably follow the agent's
  focus to the working lane"). When the open card leaves its lane empty
  for another lane, the selection and the open card go with it, so a reply
  to the last needs you card leaves you on that card in working instead of
  on `all clear` with no card selected. A lane that still has cards keeps
  the selection as before, and a dismiss never takes it along. Code:
  `repair` in `roster.luau`; the glide (`lib/glide.luau`) holds no
  successor for a followed card and opens it at once.

Checked in a Tern fixture sandbox (`lean`, two cards dismissed): at 1280 x
860, a `yes` to the last card moved the selection to working (`2 of 2`, the
card open, the ghost leaving needs you); at 390 x 844 the `working 2/2` tab
lit up with the card open. With two cards in needs you, a reply opened the
other one there; a dismiss of the last card left no card selected.

## Changes in 0.53.0

Two choices from the radar-trio prototype (user, 2026-11-05: "A - mark. but
no "working" pill - that's already expressed by the column. and B explorer
for older"):

- **Card headers** in the agents view: the project's mark leads the title, a
  needs you card's reason is a pill at the right (`? asks · 4/6`, the whole
  label and `by rules` in its tooltip), the age is small text, and the meta
  line under the title is gone. Working cards get no `working` pill; a loop
  waiter keeps `⇄ waiting on <holder>`. The projects view is unchanged. Code:
  `Card.head_parts` in `lib/v_card.luau`, the mark is `U.tile` (moved from
  `Projects.tile`), CSS in `cards.css`.
- **Session explorer**: the last line's button reads `N older ›` and opens a
  sheet (`lib/v_sessions.luau`, kind `sessions`) with every listed past
  session and the selected one's summary; `o` opens it too. The older lines
  inside the card are gone (`ui.older` and its `o<n>` paths). Summaries are
  real: the host reads them on demand, only for the sessions an open explorer
  lists (`Past.SUMMARY_SCRIPT` in `lib/past.luau`, see **Session summaries**
  under How it works). The fixture has canned summaries (`fixture.summaries`),
  one session without (`atlas-docs`' second).

Checked in a Tern 0.9.12 fixture sandbox (no warnings in its log) at 1280 x
860 dark, 760 x 900 light, 390 x 844 and 874 x 402: the headers in busy6 and
the baseline (mark, title, reason pill and age on one row; a working card's
mark, title and age; a carousel neighbour's header row the same), the
projects view's `N older ›` buttons, the explorer opened with `o`, moved with
`j` and resumed with `⏎` (the session's line said `resuming` and the button
`4 older ›`), and on the phone its list, then a tapped session's detail with
the back control. The summary reader ran read-only on the user's session
folders (see **Session summaries**). Not proven: the explorer on the iPhone
and the summaries in the user's live Tern.

## Changes in 0.52.1

A roster stays served after a plugin reload, also when Tern's session
daemon never lists its pane. User, 2026-11-05: "why didn't this card update
and move to working when I replied?" His open roster showed a frozen list.
The registry (kv `roster_blocks`) was empty, the roster's list had been
removed, and `tern inspect` listed the roster's pane as live. His daemon (of
29 October, under app 0.9.12) does not list the roster's block pane in the
host half's `tern.pane.list()`. 0.51.1 kept such a roster for its first 30 s
only, so 30 s after the plugin reload at 20:41:33 (the block's `init` ran
again) the roster left the registry, no window served it, and it showed its
last list for good.

Now a roster leaves the registry only on evidence that its pane closed
(`lib/registry.luau`):

- a window saw `pane_closed` for it. The window half writes the report to
  kv `roster_closed_v1:<window>` (the 16 newest, each for 10 minutes), and
  the block reads the windows' reports every 2 s while a roster's pane has
  not been listed; a report from before the block's `init` does not count.
- or `tern.pane.list()` listed its pane and no longer does (the 0.51.1 rule).

A roster whose pane was never listed and never reported closed stays. A
window that served a roster which left the window for 30 s while it is still
in the registry reports it too: Tern sends no `pane_closed` to the window
for a pane closed with `tern close PANE` (0.9.12 sandbox), and a paused hook
misses one.

Checked in a Tern 0.9.12 fixture sandbox with a test copy that hides every
roster pane from `tern.pane.list()` for good. 0.52.0 emptied the registry
30 s after the roster's `init`, and the fixture's empty scenario did not
show on the roster (it still said `agents 20`). This build kept the roster
in the registry for 3 min 23 s, through a plugin reload (sandbox `sync`)
1 min 10 s in, and the empty scenario then showed on it (`agents 0`). A
roster opened after that was in the registry at once. A roster closed with
its tab (`ctl tab close`) left the registry within 1 s; one closed with
`tern close` left it 31 s later, on the window's 30 s report.

## Changes in 0.52.0

The carousel, from the radar-trio prototype (user, 2026-11-05: "i think F
as default, and G as a toggle"): the phone's open card at every size. The
open card fills its lane between the headers of the cards before and after
it; the lane's other cards are their headers, shrunk and faded by distance;
a step rolls the stack in 180 ms; the lane header says `2 of 6` and the
phone's tab `2/6`; a list update keeps the open card in its place; the lane
snaps to its cards; an open loop tail shows what its holder is on; the
projects view fades and rolls the lines of the open card's project card. The
quiet carousel (the other lanes' cards too, off by default) is a setting. See
**Motion** under the agents view. Code: `lib/carousel.luau`, `carousel.css`
(written by `tools/carousel-css.py`; `tests/styles.test.sh` checks it and
the 256 KiB styles limit). The phone-only carousel rules in `cards.css` and
`lanes.css` are gone: `carousel.css` covers them.

Fix: a sheet opened from the projects view (settings too) is drawn over the
sticky project-card headers; since 0.50 the headers showed through it
(`sheets.css` raises the layer; found in the radar-trio prototype).

## Changes in 0.51.1

A roster you open is served at once, also when Tern's session daemon is
older than the app. In the user's Tern on 2026-11-05 (daemon of 29 October, app
0.9.12), the roster opened with **Show Agent Radar** never reached the
registry (kv `roster_blocks`) while `tern ls` listed its pane as live. No
window served it, and 30 s later the window removed its list. Only
`publish_blocks` removes a roster from the registry, when `tern.pane.list()`
in the host half does not list its pane, and nothing added it back until the
plugin reloaded. After `tern plugin reload agent-radar` (the block's `init`
runs again, with the pane in place) the roster stayed in the registry. So
that daemon did not list a new pane yet when the block's first `init` asked
(inferred from these facts; the 0.9.12 sandbox daemon lists it at once). Now
a roster whose pane has not been listed yet stays in the registry for its
first 30 s; once it is listed, it drops out only when its pane closes.

Checked in a Tern 0.9.12 fixture sandbox, with a test copy that hides a new
roster's pane from `tern.pane.list()` for its first 3 s. 0.51.0 kept the
registry empty for 40 s after the open. This build listed the new roster at
once and still listed it after 40 s. A closed roster left the registry within
4 s.

## Changes in 0.51.0

The list no longer stops while the Mac is locked. On 2026-11-05 the display
went off at 18:29, and macOS put the Tern app in App Nap (priority 4 in `ps`).
Its Lua then ran about four times slower: the main window's poll (19 agents)
went from a 12 ms median to 48 ms, and after 18:35:56 no poll finished. Each
one ran past the 50 ms a window-half call may run, and Tern stopped it in
`publish`, before it stored the list, and paused the hook; the relay moved the
poll to the sleep loop and then the watch loop, which tripped in turn. The
roster, also on the phone, kept the list of 18:35:56 (47 minutes when it was
found), and the bar showed another window's empty queue.

- **A poll goes on over several calls** (`lib/slice.luau`). The poll runs as a
  coroutine with safe points after the agent rows, after the states and after
  the export. A call that has run 12 ms ends its part at the next safe point,
  and the next call goes on from there with its own `cx`: `Cross.poll_soon`
  makes that call at once, and a driver's beat, an event or a command that
  comes first goes on with the poll instead. No new poll starts while one
  waits. No safe point sits between the read of `since` and the writes that
  follow it, so a dismissal or a finished turn stored in the meantime is not
  lost. Awake, the median poll of 19 agents (12 ms, its safe points at about
  6 and 10 ms) still ends in one call.
- **Timings:** `poll` is the time of one call of a poll; `poll.calls` counts
  the calls of a poll that needed more than one.
- **Host fix:** the judge copied a turn's blocked to-dos with `table.clone`,
  which refuses the decoded JSON arrays that the feed (0.49.0) gives (they have
  a protected metatable). From 16:18 on 2026-11-05, each turn with a blocked
  to-do failed the host's tick (`tick failed … table has a protected
  metatable`): the turn got no judged reason, and the rest of that tick did
  not run. The list is now copied element by element.
- **Fixture:** `fixture-slow` makes each of the fixture poll's two parts 25 ms
  slower, as in App Nap.

Checked with `bash tests/run.sh` (new `tests/slice.test.luau`). In Tern
0.9.12 fixture sandboxes with `fixture-slow` on, 0.50.0 tripped four times in
70 s (pauses of 5, 10, 20 and 40 s, as in the live log), and its window
summary went 39 s without a store. This build tripped no hook in 70 s and
stored the summary every 10 s. A real-mode sandbox ran a haiku omp with a
test copy that adds 18 ms to each part of the real poll (72 ms for each
poll). The app was in App Nap for part of that run. In ten minutes no hook
tripped, each of 197 polls took 4 calls (`poll.calls` 4/4/4), and 90 % of the
calls took 19.6 ms or less; the roster showed the agent's new turn.

## Changes in 0.50.0

Glide animates the open card when its agent changes lanes. This release
keeps the 0.49.0 performance changes. The combined build passes
`bash tests/run.sh`; a Tern 0.9.12 fixture sandbox confirms the outgoing
card and destination entrance through a quick reply, with no plugin warnings.
The wider motion checks below used the pre-rebase glide build.

## Changes in 0.49.0

This release reduces repeated work in both halves. The implementation has
not yet passed its release gates or sandbox run; the probe results below
test the Tern runtime, not this complete plugin.

- **Window work:** the agent poll runs every 3 s, with immediate state and
  finished events. Settings refresh at most every 5 s; a settings change
  still reads before writing. Focus changes export without another agent
  poll. Other-window reads run every 5 s. Session projects reuse the pane
  list from the poll. Waiting agents share one dock read with dialog parsing.
  Receipt errors still need `cx.agents:list()`: `cx.agents:get()` exposes no
  `delivery_error` field.
  Seen-state renewal runs every 60 s, below the two-minute retention limit.
- **Stored values:** roster lists change only with their content, while the
  summary carries revisions and a 10 s beat. `turns_v2.at` advances only
  after a successful changed write. Each key has its owning writer;
  readers copy records before mutation and guard missing or invalid values.
  Large lists, turns, past sessions and versions now use the A/B file store.
  Failed reads keep the last good value, including after a host reload.
- **Host work:** the transcript stat gate, feed reader and file-based version
  lookup replace repeated shell work. Background-window checks run every
  five minutes, or when windows change or a request arrives. Past-session
  checks run every ten minutes. The layers reader checks availability once,
  then every ten minutes only while a layer is on.
- **Recovery and load:** revive waits for 150 s of stale data and respects
  published hook pauses. Fixture code loads only in fixture mode.
  Action code loads when needed. The watch child starts from the first
  sleep callback and runs every 60 s, never from module load.
- **Actions:** an act link wakes the home window immediately. The 1 s
  serving loop remains as a fallback in each owning window.
- **Details:** unchanged subagent files skip their tails; idle cards refresh
  the listing every 5 s. Transcript shell-word parsing collects text pieces
  instead of repeatedly copying a growing string. Fresh feed data supplies
  turn details, context, state, tools, to-dos, usage and current-process
  subagents; omitted details still use the transcript.
- **Timings:** `agent-radar perf` records p50/p90/max every ten minutes,
  split by poll part, kv write and callback, with wall and Lua-clock times.
  Polls over 100 ms also produce a rate-limited slow line.
- **Judge:** one `omp auth-gateway stdio` process per judgment, with a 7 s
  limit; the host allows 15 s. A failure skips omp for 10 minutes.

**Several windows.** Each window must keep its own agent poll: Tern's API
cannot list another window's agents. The export-lease holder computes shared
merged views from the published per-window lists. Other windows reuse a view
only while the holder's revision is fresh and its input matches their own.
After more than two holder heartbeats, or with no usable holder, they compute
their own view. Action execution stays in the owning window because its
`cx` controls the target agents, surfaces and layout. There is no single
global agent poll or global action executor.

### Optional omp status feed

`omp/tern-radar-feed.ts` keeps one file per interactive main session at
`~/.omp/run/tern-radar/<session-id>.json`. It includes the state, turn, tools,
to-dos, usage, cache clock, context and subagents. The writer uses 0600 files,
a 250 ms debounce, and a 60 s heartbeat. Normal shutdown removes the file.
The full schema and limits are in [omp/FEED.md](omp/FEED.md).

Install from the checked-out plugin folder with `omp/install.sh` only when
you want every new interactive omp to load it. Remove that link with
`omp/install.sh --remove`. Running omps need a restart. Do not install from
the temporary development worktree. `TERN_RADAR_FEED_DIR` changes the folder
for an isolated canary; set it for both omp and the sandbox daemon.

The host accepts only schema 1 with matching session identity, valid nested
fields, an age below 90 s and a pid that passed its liveness check.
One batched `ps` checks due sessions at most once per 60 s per session; an
answer holds for 90 s, so it covers the next check while that one runs.
The small host-owned `feed_pids_v1` memo keeps that cadence through reloads.
Unknown or dead pids do not qualify. A failed read never empties carried
facts. A missing, invalid or stale feed returns the pane to transcript
reading. The 60 s writer heartbeat stays inside the 90 s age, so a late
timer no longer selects the fallback. Dead-pid detection can lag by up to
90 s; pid reuse remains a limit.

The feed does not replace BTW history, past sessions, or older-process
subagent history. A long final message or an omitted detail needs the
transcript. The host uses exact `omp_session_file` links; it does not guess
an unlinked pane from feed cwd. Non-TUI omps and omps without the extension
continue to work through the transcript path.

### What the sandbox proves, and what remains

Tern 0.9.12 probes on 2026-11-05 established these runtime facts:

- `kv.get` returned fresh mutable tables. The first get after a changed
  199 KB store took about 0.65–0.85 ms in five samples.
- Concurrent `tern.fs.write` calls exposed empty and partial files.
  A low-load run passed 200 reads, but that does not make writes atomic.
  The A/B protocol therefore checks both file shape and pointer revision.
- `cx.agents:list()` and `cx.session:panes()` saw only the calling window.
  Host `tern.pane.list()` saw both windows, but supplies no agent-state API.
- Host timers continued for 30 s with both windows closed.
- A completed fetch woke a sleeping window. Both halves honored a
  120000 ms timeout. This release adds no fetch helper or background service.
- Repeated file and kv calls tripped the 50 ms window budget. JSON
  encode/decode loops ran beyond 400 ms without a trip. These measurements
  do not isolate each parser, allocation or syscall cost.

**Still required for 0.49:** load both halves in a sandbox, including the
window's 200-register limit; run the existing and new tests; compare feed
facts with transcript facts through prompts, asks, model changes and compaction;
test dead, reused and unknown pids; corrupt and race status files and A/B
slots; reload the host during reads and writes; prove that idle kv writes
stop; prove merged-view takeover with two windows; exercise actions and
dialog parsing; check the act-link wake, pause hold and revive delays;
and inspect desktop, narrow and phone layouts. No release latency, memory,
CPU or process-count improvement is claimed until that run measures it.

## How it works

The two halves share small records through `tern.kv` and large values through files.

**The window half** (`window.luau`) has three sources.

*The event.* Tern sends `agent_finished` when an agent's turn ends. Agent
Radar reads it as it arrives: for `done` and `failed` it looks the pane up in
`cx.agents:list()` and plays the sound at once. `exited` and `closed` are the pane going
away, which Tern announces itself, so Agent Radar ignores them. Tern raises its
own alert for the pane before it sends the event, so the pane's `alert` flag is
already set when the handler runs; that is how Agent Radar knows not to say it
twice. A turn that ends while a prompt waits for the agent is not reported by
Tern, and Agent Radar does not report it either.

*The poll.* Each window reads its own `cx.agents:list()` every three seconds. Tern
derives the state from the agent's OSC 9;4 progress reports (paused progress or
an ask overlay is `waiting_input`), and it lists any pane that reports progress
that way as an agent block: also a script's tab that waits for Touch ID, or a
build with a progress bar. Agent Radar counts a block as an agent only when Tern
reports its model or a reply, or its program is omp, `claude`, `codex` or
`copilot` (`radar.is_agent`); it leaves every other block out of everything. The
poll drives the counts in the status line, the roster, the waiting sound, each
agent's cache state, the context meters and the export.

*The state event.* Tern sends `agent_state` when an agent starts, waits for
input, goes idle or exits. Agent Radar starts a poll at once, so the waiting
sound, the counts and the bar do not wait for the next poll. Other pane,
tab, title, cwd and command events coalesce to at most one poll per second.

*Tern's own alert.* Tern marks a pane whose turn ended where you could not see
it (the pane's `alert`: its entry in Tern's inbox and the mark on its tab) and
keeps the mark through later turns until the pane gets the focus. A send, an
answer or an interrupt that reaches the agent, and a dismissal, clear it
(`lib/alert.luau`, 0.48.3). Agent Radar takes the mark as Tern's own notice: a
finished turn (`radar.finish_kind`) and a start of waiting (`radar.newly_waiting`)
whose pane has it get no sound, because Tern's banner and Needs-you entry
already say it. Tern has no call that clears an alert, so in the same callback
the focus goes to the agent's pane and back: the agent's tab gets
back the pane it had focused, the agent's session the tab it showed, and you
stay on the pane you were on. Tern draws no change, and the roster keeps the
keyboard (a 0.9.12 sandbox with real omps, 2026-11-05: an agent in the current
session and one in another session). Tern sends the focus events after the
callback returns, so the export names the pane focused then, never the agent
the focus passed through.

The time each agent
entered its state, the state it left and whether any window has had its pane
focused since are kept in the plugin's `tern.kv` (`since`), so all windows and
reloads show the same durations and agree on which finished turns are still
unseen (the **finished** badge). An entry that no window has listed
for two minutes is dropped; a window that has just opened also keeps every
entry for its first two minutes (0.33.1). When no window ran for a while,
every entry's last listing is old, and a window that opens again lists the
agents of some sessions only from its second poll on (a sandbox window listed
2 of 5 omps at its first poll). Before 0.33.1 the first poll dropped the
others, and they came back with no state: their finished turns left the queue
and the bar (the user's `since` on 2026-11-03: 14 of 16 agents began a new spell
with no `from` in the second the relaunched window opened).
The first poll after a window opens or the plugin
reloads compares with the states `since` holds, so a wait that began during the
reload sounds once (unless Tern alerted it), and one that already sounded
does not. The jump history
(**Jump back** and **Previous agent**) is kept in `tern.kv` (`history`) too, so a
reload keeps it; with several windows, the one that stored it last wins.

*The focus.* Tern sends `focus` when the focused pane changes, and every jump
moves the focus itself. Both export `active` at once (a due poll does it with a
fresh list; otherwise the export runs alone on the last poll's queue, never
both in one hook call), so the bar outlines the agent you are on without
waiting for the next poll. A jump works on the last poll's list, which is at
most three seconds old, and polls first only when a poll is due: a poll and a jump
in one hook call come closer to the 50 ms a hook gets.

*The jump.* A jump shows the agent's host, its session, then the pane, in the
window (`cx.layout:focus`). When Tern rejects a session id, the window tries
again with the session's exact name, if that name is unique. A jump from the
roster is a link, `agent-radar:jump?pane=…&session=…`, which the block opens
(`cx:open`), because a block cannot move a window's view. Tern hands the link
to the link route (`tern.route.link`) of the windows of the roster's pane, and
each shows the agent (`lib/jump.luau`), at once and without the outbox. A
roster that runs on the Mac reaches the Mac's window, also when the tap came
from the phone: Tern sends a Mac block's links to the Mac (tested on 0.9.5,
`tern-bug-notes.md` item 6), and a tap does not say which device made it.
So a jump on the phone switches the Mac, not the phone. The phone's window
half (when Agent Radar is in the phone's Plugins folder) registers the same
route, for a Tern that hands the link to the phone.

**One window speaks.** A transition can reach more than one handler.
A window claims a notice in `tern.kv` (`claims`) before it shows it, keyed by
the pane, the kind (waiting, finished or failed) and the time the transition
began. The first window to claim a transition shows the toast and plays the
sound; the others stay quiet. The next transition of the same pane, for example
the next wait, is a new claim. `tern.kv` cannot swap a value only if it is
unchanged, so a claim is read back after it is stored, and a window that was
overwritten at the same instant backs off. Two windows that act within the same
millisecond can still both win.

**The host half** (`host.luau`) runs in the session daemon. Every ten seconds
it runs `tern inspect --json` for each pane's exact session file. Every two
seconds it reads the optional omp status feed first (see below). A valid,
fresh feed replaces the cache tail and the turn reader for that pane.
Without one, a single `stat` process covers the transcripts that can change:
working agents, agents whose state or file changed in the last ten seconds,
and agents with no window state. A sweep covers every linked file once a
minute. Each changed file gets one `tail`, starting at 256 KB and growing
to 1 MB, then 4 MB when no cache-using turn fits. A successful read resets
that limit. The host keeps the last good facts through read failures and reloads.
It publishes `cache` only when facts change or a state transition needs a newer
`checked`. Both halves use Tern's pane ids.

**The layer reader** (`tools/layers.sh`) runs from the host half, one `/bin/sh`
at a time, only while a layer chip is on. A change to the chips or card
folders asks for a read at once; otherwise git and repos refresh every 30 s,
rumen every 180 s and forge every 300 s. `layers.sh have` says at start and
every ten minutes which sources the machine has. Git uses
`--no-optional-locks` and never fetches. Rumen uses one `rumen findings
query`. Forge uses one `gh api graphql` for GitHub origins, one Forgejo API
read per other origin with a token, in parallel, and `rumen entity list` for
the rest. All reads are read-only. On the user's Mac, 22 repos plus rumen took
about 5.5 s; git for two folders took 0.13 s; forge for seven folders (three
GitHub, two Forgejo by token, one by rumen, one with no origin) took 1.7 s.
`lib/layers.luau` checks every entry and asks for another render only when
the facts change.

The host reads the newest managed omp version from Tern's `omp/state.json`
every 30 s. Only an unmanaged binary needs `omp --version`.
It runs `tern process --json` when a pane's program or session changes,
after a command or exit event, and after `versions_request` from a restart.
It also checks outdated panes once a minute and all omp panes every five
minutes. The launch identity still includes the foreground pid, command,
shell and session file; restart scripts recheck it before acting.
The running version comes from that process, the status feed, or the
transcript's `runtime.version`. The host stores `versions` in the file store
and keeps the Tern CLI path in the small `cli` key.

Each `tern inspect` also says which panes no tab holds. The host half stores
the omp ones among them (`parked`: the pane's id, title, directory and session
file), for the roster's fleet lane. Each tail applies in its own callback.
The turn reader folds bounded slices, and rejects an answer whose link or
stat identity changed while it ran.

**Past sessions.** The roster tells the host half which project directories its
cards show; the host half shares the roster's VM, so this goes through memory
(`lib/past.luau`). For each directory with an omp folder (`cache.slugs`), one
`sh` lists the folder newest first by modification time, skips the session
files the panes write (each pane's file from `tern inspect`, and a directory
match's newest transcript), and prints the first 4 KB of the next ten: omp
keeps a session's title in its first line, and its picker reads as many bytes.
It runs when the directories or the panes' session files change, and every
ten minutes. One batched `stat` per directory replaces one per file.
The earlier ten-folder measurement was 0.78 s and 360 KB; it is not a
measurement of this release. The sessions reach the roster through memory
and the file store (`past`), so a load shows the last good look.
Nothing is looked at while no roster is open. A resumed session is claimed in memory: no card shows it
until a look leaves it out as running, or for a minute at most.

**Session summaries** (0.53.0). Only while a session explorer is open, the
roster asks for its sessions (`Past.ask`), and the host reads the ones not
read at their modification time with one `sh` (`Past.SUMMARY_SCRIPT`, one at
a time, 10 s limit, started at once by `Past.wake`, else on the host's next
tick): per file `grep -m 1` for the first user message (16 KiB at most), the
file read backwards (`tail -r`, `tac` on Linux) up to the first assistant
text (16 KiB at most, with its model) and the last message's time, and for
a file up to 128 MiB (`LIMIT.summary_scan`) one `grep -c` of the user
messages and one `grep -o` of the edit and write calls' paths (40 at most,
each once; omp URLs left out). The start time comes from the file's name.
Summaries stay in memory (40 beyond the ones listed), never in `tern.kv`;
a failed read shows `no summary` until the file changes. Measured on the user's
real session files (read-only, 2026-11-05, the script run by hand): the ten
newest of `-@dev-tern-plugins` (about 40 MB) 1.16 s and 30 KB of output, of
`-@dev-orbit-maps` (169 MB) 3.38 s and 51 KB, and a 382 MB session of
`-@dev-pixel-forge` 0.13 s (over the scan cap: no turns or files).

**Session projects.** Every five seconds the window half reads its Tern
sessions (`cx.session:sessions()`) and its panes (`cx.session:panes()`: each
pane's tab, kind and directory) and makes one project of each session
(`lib/places.luau`): shells and agents only, local ones only, never the home
folder or `/`. It keeps each session's project in `tern.kv`
(`places_v1:<window>`, written only when it changes), so a session whose last
pane closed, or a window half that loaded again, still has it. The list a
roster shows carries the projects that no agent's project names (`places`),
and the window sends a new or a resumed agent of such a card to that session.
In a sandbox with two sessions each of the two calls took under 0.03 ms; a
remembered or guessed folder costs one `exists` check per look.

**A load keeps what the last run stored.** The host half loads again when a
linked plugin changes on disk and when Tern reloads its settings (seen
2026-10-31: its `settings loaded` line, then a blank). A load has read no
transcript yet, so until it has read a pane again it publishes the `cache`
entry and the `turns_v2` facts that the last run stored for that pane. Before
0.17.2 it published only what it had read: every needs you card lost its
cache clock and its reason, and the queue re-sorted as each pane came back
(seven times in 27 seconds for six agents). A pane that closed, or that an
inspect finds no transcript for, drops what it carried. A `tern inspect` that
fails leaves the last answer in place, and a link that only changed how it was
found (a directory match that an inspect then names) keeps what was read.

**The restart.** A window restarts an agent with one `sh` per agent, all at
once. The script checks that the omp it was told about is still the pane's
foreground program and stops it with SIGTERM (omp restores the terminal and
exits with status 143). Under a shell, it waits until the pane is quiet for
300 ms (`tern wait --until idle=300`), clears the shell's line with Ctrl-C
(`tern send … keys ctrl+c`: after an omp Tern no longer draws exits, Tern's
answers to its last frames reach the shell as typed text, and zsh read their
`ESC _` as insert-last-word and was left in an open quote, in a sandbox on
2026-11-04), then types the new command line and Enter (`tern send`). The
command line is what omp's own `/restart` keeps
(`radar.restart_argv`, ported from omp's `restartArgv` and flag tables): every
flag with its value, without the session selectors and the first prompt, plus
`--resume <session file>`. A bare program name (`omp`) is typed as it was, so
the shell finds omp as it did at launch; an old build started by its path is
replaced by the newest omp's path. When omp moved to another directory than
its shell's (`/move`), the line starts with `cd`. When omp is the pane's own
program, no shell is left to type into: the script keeps the pane open
(`tern keep-open`), stops omp, splits a new pane beside it that runs the newest
omp by its path with the same flags and `--resume` in omp's directory
(`tern split … --cwd`), and closes the old pane, so the new one takes its
place in the same tab. Two of those moves at once put a new pane in the wrong
tab or in none, so they run one at a time (a lock directory in `/tmp`). While
the restart runs, its pane is in `restarts` in `tern.kv`; every idle spell of
the pane in that time is marked `restarted`, so omp's start and Tern's alert
for the old omp's exit count as no finished turn of their own (no badge, no
toast). A restart is no answer to the agent, though: when it comes during a
finished turn that you have not prompted or dismissed, the mark carries that
turn (`turn`), so the agent keeps its place in the queue, and its badge while
nobody had looked at the turn. After an own-program restart, the script prints
the new pane's id and the mark moves to that pane.

**Bringing a parked pane back.** The window moves a parked pane into the
current session with `cx.layout:move_to_new_tab`, as a new tab at the end, then
focuses the pane. When Tern refuses, it deals the pane into the current tab
(`cx.layout:unpark`) and gives it its own tab, else into a new tab through
`cx.layout:arrange`. When all three fail, the roster's notice says `out of
reach · X closes it`, and the log keeps each of Tern's answers. The roster
itself comes back the same way when it is parked.

**Closing a parked pane.** The window closes a parked agent with the Tern CLI,
`tern close PANE`, not with `cx.agents:stop`: the CLI acts in the session
daemon, so it also closes a pane that Tern lists in no tab but that no window
call reaches. It tries this window's sessions first, then the first window's
(`--window ""`), where the host half's `tern inspect` found the pane. There is
no fresh read before it (the window cannot read such a pane): the pane must
still be in the list as parked, in the directory the sheet showed. A close that
fails toasts `Agent Radar could not close …` with Tern's answer and logs it;
one that worked hides the row until the host half lists the parked panes again.

**The export.** One window writes `attention.json`: the one that holds the
lease (`export_lease` in `tern.kv`, renewed every 10 seconds, stale after 30).
A window lists only the agents of its own sessions, so the lease also records
how many agents need you in its holder's view, and a window with more of them
takes it at once; an empty second window that held it once wrote an empty
queue and left the bar blank while agents needed you. A window that lists no
agents of its own never takes the lease, not even a stale one, so an empty
window cannot blank the bar while the window with the agents reloads or
sleeps; a holder that loses its agents keeps the lease and writes the empty
queue. The others stay quiet and take over when it goes stale. The write is a
temporary file moved into place plus `sketchybar --trigger`, started without
waiting, so the hook stays far under Tern's 50 ms limit. Every renewal compares
the file with what the window meant to write and puts it right. When the lease
is stale and `tern inspect` shows no window, the host half marks the file
stale. A window that is only asleep still counts as a window: Tern runs a
hidden window's timers only when something wakes it, and an agent's output
wakes it.

**The roster, in three parts.** Each part has one job, and each `tern.kv` key
has one writer (`tern.kv` has only `get` and `set`, and cannot swap a value
only if it is unchanged). One writer per key is not enough on its own: the
window halves run in the app and the host half and blocks in the daemon, and
each process writes the whole `kv.json` from its own copy, so a write a few ms
after the other process's can put back what that process's key held before.
Every one-writer write goes through `Kv.set` (`lib/kv.luau`), which watches it
for 10 s and writes it again when the key is back to one of its earlier
values; the log names each key written again. Keys several windows write go
through `Kv.shared`, which also writes a stamp `<key>~w` (`{ w = writer, n }`):
a lost update puts back the old stamp and is written again, while another
window's deliberate write, even of the old value, brings its own stamp and
stays.

- **The window half lists, publishes and acts** (`window.luau`,
  `lib/wmodel.luau`, `lib/actions.luau`; 50 ms per hook call). The window that
  holds the roster's pane (its home window) builds the list of agents and
  writes the file-backed `roster_v2:<roster pane>` (`schema` 2, the window's
  `gen`, and a `rev` that grows on each semantic change), at most once a
  second. The small `roster_win_v2:<window key>` summary carries counts,
  each roster's revision and a 10 s heartbeat. The block reads the summary
  first and skips an unchanged list. A list without a fresh summary beat
  for 30 s shows as not updating and turns actions off. Each owning window
  still serves its own agents' actions; another window cannot use its `cx`.
- **The block half renders** (`roster.luau`, `lib/model.luau`, the `lib/v_*`
  files; 2 s per call). It draws from the file-backed `roster_v2:<pane>` plus its own
  state (view, lane, cursor, open card, drafts, sheet), so no window has to
  address it. A new `rev`, or the next visible minute, renders again; its
  250 ms tick does nothing else. The state is saved with the block, so the Mac
  and the phone views of one block share it. The block lists the id of each
  open roster (`roster_blocks`), so **Show Agent Radar** goes to the open
  roster in any session instead of opening another; a parked roster comes back
  as the last tab of the current session. A roster leaves that list only when
  a window reports its pane closed (`roster_closed_v1:<window>`,
  `lib/registry.luau`); the host's `tern.pane.list()` is no evidence.
- **The host half reads status files or transcripts and runs the classifier**
  (`lib/feed.luau`, `lib/transcript.luau`, `lib/reasons.luau`, `tools/classify.sh`).
  It stores file-backed `turns_v2` per pane: the progress, last tool, last handoff,
  sender prefix of the last prompt, an open question dialog and the reason of
  the last finished turn.

**Actions.** A click or key writes a record to
`roster_out_v2:<roster pane>` (`id`, the block's `gen`, the action, the pane,
the identity it saw, a payload, `at`) and opens `agent-radar:act?...` to wake
its home window. A jump uses its own link. The home window handles only records of
the block generation it has seen, and writes its answer to
`roster_ack_v2:<roster pane>`. Action ids are
`<roster pane>.<block gen>.<counter>`; the block keeps the counter in its saved
state, so a reused pane never repeats an id. Records expire after 10 minutes.
A full outbox (20 records, 8 KiB) refuses a new action with `busy, try again`;
nothing drops a pending send.

**Sends.** Before it calls `ask`, the home window re-lists the agents and
compares pane, directory, session and the start of the state the block saw; it
refuses (`not sent: the agent changed`) when the agent now works, has exited,
waits for input or no longer matches. It then writes a dispatch record to the
ack key and only then calls `ask`. After a window reload the new generation
adopts the dispatch records read-only: it resumes the receipt checks and never
calls `ask` for a draft that has a record. A receipt check reads the last 12
messages of the transcript, aligns the user messages with the baseline
fingerprints, and runs once per 500 ms timer callback; with no match after 60 s
the state is `delivery not confirmed`. Whole texts for an open card (up to
64 KiB) go through the same keys and are deleted once the block has read them.

**Answers.** omp draws an open `ask` in its dock, in the composer's place, as
Tern surface nodes. Each poll the window reads the dock of every agent that
waits for input (`cx.session:surface(pane, { root = "dock" })`, under 0.2 ms
a read) and `lib/ask.luau` finds the dialog: its step (a question, omp's own
field for an answer of your own or for a note, the review, or hidden), the
question, the options with their keys (`option:<n>`, `other`), what is
picked, the recommended option, the question's note and its option (the
row's `detail` after omp's dim `✎ ` span), the place among several questions
and the button. The list carries that as the card's dialog. An answer is an
outbox record (act `answer`) that names the question and step the card
showed; the home window checks the agent as for a send, reads the dock
again, and refuses when the pane shows another question. Then it sends omp
the events a click in its dialog sends (`cx.session:event`): a `select` on an
option's row, toggles and the button for checks, an `edit` of omp's field and
its submit for your own answer or a note, the review's submit, or Show. omp
routes them by node id and answers as for a click. A note is the one step
with no event: omp's Note notes the highlighted row, and a `select` on a
single-select row answers it, so the window types the keys omp reads instead
(`cx:run(pane, keys)`, one write so they arrive in order): `↑` once per row
(the highlight stops at the first), `↓` down to the option, then `n`. It
does that only while the dock shows the Note button, which omp leaves out
while a typed prompt holds the dialog's keys. A dialog the window cannot read
(no omp surface, or another prompt in the dock) keeps the transcript's
question and options as text.

**Budgets and file records.** Field limits still bound titles, card text and
classifier quotes (`contracts.luau`, `LIMIT`). Large roster, turn, past-session
and version values use two files per key in the plugin's data directory.
The writer fills the inactive A/B file before publishing a small `{file, rev}`
pointer in `tern.kv`. Readers read only that file, check its envelope and
revision, and keep the last good value on missing, partial or invalid data.
This revision check also rejects a slot that a faster writer has already reused.
Leases, acks, pause state, settings, baseline, summary and pid-check times stay
in kv. Lists and turns allow 4 MiB each; file envelopes allow 8 MiB.
Extreme fleets still meet the existing field and oldest-pane trimming rules.

**Old keys.** Each writer removes its old payload key after it successfully
publishes the file pointer. `wind_down` publishes a tombstone for closed rosters.
`tools/kv-sweep.sh` offers offline cleanup of leaked roster keys and the
unused 0.13 keys (`roster`, `roster_action`, `roster_handled`).
It defaults to a dry run; an apply makes a backup and checks the file hash.

**Reasons.** The host reads the feed or transcript for the signals. For a
finished turn it runs `tools/classify.sh` once per turn (keyed by the last
assistant message, so not on each poll) with the chat request on stdin
(`lib/reasons.luau` builds the prompt and the body). The script sends it to
`omp auth-gateway stdio` as `/v1/chat/completions`, so the model and its
credentials come from your omp configuration. No key passes through Agent
Radar, and the request text never reaches an argument list, the environment,
`tern.kv` or a log. Omp has 14 s, and the host allows 20 s. The model copies
out each request the agent's text makes of you (a quote of the text) and gives
it one of nine kinds; code takes the JSON object from the answer (a code fence
around it goes), checks each quote against the text it sent (white space
collapsed) and cuts it at 160 characters. The script answers with the model
that answered and its usage, or with an error of kind `transport` (no omp, a
status other than 200, a timeout; omp is then skipped for 10 minutes) or
`output` (the text is no JSON object; no pause). Either error, or an answer
of the wrong shape, hands the turn to the phrase rules, and the card says
`by rules`. The `classify_model` setting names the model; `off` skips the call.

The input is the transcript's whole visible text. When a turn finishes while
omp's status feed runs, the host first reads the pane's transcript (the same
bounded reader as for any transcript, one process at a time, from where it last
stopped), so the fold holds every visible text block of the turn in order,
with what came just before each (the message that started the turn, tool
results, your answer in a dialog, its own earlier text, or a hidden message by
its kind), at most 20,000 characters, the end kept. Study test 10 (2026-11-08)
showed why: with the feed's reply ends alone, GLM 5.3 missed 2 requests that
the panel majority marked as blocking, written between tool calls (0 with the
whole text). Only when the transcript cannot be read up to the feed's last
message (no file, a read error, a read that does not reach it) does the
classifier get the feed's prompt and the replies' ends instead, and the host
logs `classifier input is the feed's reply ends only` once for that turn.
The read is logged too (`classifier read the transcript`, its bytes and
milliseconds); in a sandbox turn with a request before a tool call it read an
8,142-byte session file in 61 ms (3,152 bytes of candidate lines).

A turn is the assistant message that ended it. When omp resumes a session
whose process exited, it writes an empty `aborted` message (`Previous OMP
process exited before completing the turn.`), also when the last turn had
ended and only a compaction came after it. With no prompt and no tool call
since the last turn, that message is not a turn: the turn keeps its text and
its reason. After a prompt or a tool call it ends the cut turn as usual.
`turns_v2` carries each turn's text (at most 600 characters), and the cards
show it in place of Tern's last message, which is then that notice. The open
card's whole message comes from the host half's read of the transcript; until
a reload of the host half has read it again, the window answers with the last
assistant message of the chat Tern returns, past that notice, which the chat
shows as the message's text.

For omp, the context line comes from the agent's composer
(`cx.session:surface`, the dock region): the `meter` node with the role
`omp.composer.context` carries the fraction used and, as `total`, the context
window as omp writes it (`1M`). It is read at most every three seconds per pane
and within a few milliseconds per poll, because Tern disables a hook for a while
after one call runs over 50 ms. When a pane has no such node, the open card's
line is a plain rule.

`radar.luau` and `cache.luau` hold the pure logic (transitions, claims, the queue,
the export file and lease, names, settings, toast text, context levels, project
names, cache rules, states and transcript parsing) and have no `tern` calls.
`lib/model.luau`, `lib/reasons.luau`, `lib/progress.luau`, `lib/reply.luau` and
`lib/textedit.luau` are pure as well. `publish.luau` writes `attention.json`.
The CSS files of the manifest `styles` (`base.css`, `top.css`, `lanes.css`,
`cards.css`, `projects.css`, `sheets.css`) draw the roster; the plugin draws
every card itself, not with Tern's `agent` widget.

## Limits

- If no area has a projects folder, Radar uses the person's older root setting:
  `project_root` or `AGENT_RADAR_ROOTS`, else `~`.
  That setting can name the same folder as a `projects_folder: false` area.
  This is an accepted edge: Radar takes the path from the person's setting,
  not from the area's first path.

- The rail and the palettes (0.73.0) were checked in a Tern 0.9.12 sandbox on
  the `palette` fixture (16 cards in the needs lane): shots at wide 1280 × 860
  dark and light, narrow 760 × 900, phone 390 × 844 and on its side 874 × 402
  for each palette, and the open card's top after a tap on each of the 16
  pips (all 194 or 195 px, the lane's top 151 px plus 43, after the second
  placing; before it, cards near the end of the lane ended up to 220 px off,
  and the old 59 px layout had the same fault for its last three cards).
  `tools/shots.sh rail` makes the docs set: every palette at wide dark and
  light, narrow, phone and side (`docs/rail-<palette>-<size>-<theme>.png`) and
  the Palette row (`docs/settings-palette.png`); the other docs/*.png come from
  the normal run.
  Not proven: touch on a real iPhone, the travel frames mid-step (no frame
  capture of a step was taken), reduced motion, the tones in the user's own theme
  (his `--warn` is teal, the sandbox's orange), and a list update while a step
  plays. A bar pip is 6 px high at least and, on the phone and on its side,
  takes taps 22 px wide (0.73.11), 12 px of it over the cards' right edge.
  0.73.12 was checked at 402 × 874 (the open card 10 to 382 px beside the
  rail and 10 to 392 in a lane without one, the rail's tap area 370 to 392,
  the bars at 389 to 392; taps at x 372, 383 and 390 opened that pip's card,
  no sheet), at 402 × 480, as with the keyboard up (the card 10 to 382, the
  rail 370 to 392), and at 874 × 402 (the card 28 to 846, the rail 836 to
  858; the side layout did not change). 0.73.2
  (bars in every palette, the open bar in the accent colour) was checked in a
  sandbox at 402 × 874 with the last of the 16 cards open (16 slots of 37 px),
  on a lane of three cards (56 px slots, centred) and on a phone on its side
  (874 × 402: 16 slots of 8 px, the open one among them). A lane whose bars
  need more than the rail's height (6 px and a 3 px gap each) starts at the
  rail's top and the last ones are cut off; `j` and `k` still reach those
  cards. The rail tells cards apart by colour and brightness only; a user who
  needs more than colour has the glyph on each card's pill. The styles total
  236,976 bytes of Tern's 262,144.

- Reload checks for 0.70.2 use fixtures in a copy-mode Tern 0.9.12 sandbox.
  A package probe file triggered `settings loaded`; `sync` triggered plugin
  reloads. Before the fix, search, sheets and form drafts disappeared; lane
  selection and reply text survived. A native context menu stayed open in
  the probe-file check without plugin help.
  After the fix, tree rects matched across both triggers: a phone carousel
  card at y=197, the reply field at y=639.59, the new-agent field at y=616.5,
  and a settings draft at y=228.45. The filter, drafts and field focus stayed.
  The checks also cover a closed card, form options, narrow search and the
  landscape projects view. Wide dark/light, narrow, phone and landscape
  screenshots were inspected. Native context menus also stayed open across
  both reloads. After the review fixes, the session explorer kept row 3
  (`Port the cache rules`) at y=253.20, and an active phone reply kept its card
  at y=68 and its field at y=745.5. The logo draft stayed on `atlas-docs`;
  its row moved 4 px (y=166.45 to 170.45). Unit tests cover the remaining
  stored choices, changed lanes, unloaded historical lists, reordered rows
  and stale restore callbacks.
  Arbitrary scrolling still fails: the fleet offset changed from 98 to 0 px.
  The fixed native-scroll probe loses 176 px even with identical view frames.
  No physical iPhone, real-agent change during restoration, daemon restart,
  or independent window-only restart was tested. Transient animation progress
  and native text selection outside fields are not part of the saved state.

- The carousel (0.52.0) was checked in a Tern 0.9.12 sandbox on the fixture
  (`ctl tree` rects, frame captures 120 ms apart): the roll plays (a frame
  mid-step showed the new open card at scale 0.979 and opacity 0.87, the
  next at 0.998), the open card stays 218 px down its lane through a step,
  the place says `4 of 6` after `j`, the quiet setting fades the other lanes
  and the fleet notices, and an open loop tail shows its holder; at
  1000 × 800 and 760 × 900 the cards keep their contents; at 390 × 844 the
  phone's tab says `4/6` and the reply and keyboard layouts hold. Not proven:
  the iPhone itself (its scroll snap, a fling), a wheel's snap on the Mac
  after this build (the prototype showed it), the reduced-motion rules, the
  roll during a glide, and a list update that adds a card above the open
  one in this build (the prototype measured it; `tests/carousel.test.luau`
  covers the comparison). Tern facts it rests on: a block gets no scroll
  event, so a wheel cannot step the open card; `@media` takes `max-width`
  only (no `min-width`, lists or `not`), so `carousel.css` writes its layout
  four times; a plugin whose styles total more than 256 KiB does not load,
  so each roll keyframe holds only `from` (the styles total 166 KB).

- The roster registry (0.52.1) was checked only in a Tern 0.9.12 sandbox,
  with a test copy that hides the roster panes from `tern.pane.list()`; not
  on the user's daemon, whose host list misses the roster's pane. Not covered:
  a roster that closes while no window half runs (a window half that failed
  to load, or a third roster past the limit, which no window serves) stays in
  the registry until the host half reloads (a plugin reload or a daemon
  `settings loaded`: `init` runs only for the open blocks), and until then it
  holds one of the two served places. A roster moved to another Tern window,
  if Tern fires `pane_closed` for that, would leave the registry (a
  `pane_closed` is taken as a close; the window checks only that the pane is
  no longer in its own sessions).
- Projects search does not match repo lines or branch names; a search filter
  hides the repos card. `j` and `k` do not reach its repo lines.
- The rumen line has no tap action. Git facts reflect local state only;
  Agent Radar never fetches and shows no behind count.
- A roster action uses a link to wake its home window, with a 1 s timer
  fallback. The new link path still needs its release sandbox check.
- Each window lists only the agents of its own sessions, and one window writes
  the bar's file: with agents in two windows, the bar shows only the queue of
  the window where more of them need you.
- Agent Radar tells an agent from a script only by what Tern reports. An agent
  block with no model and no reply yet, whose program is not omp, `claude`,
  `codex` or `copilot`, does not count until it replies: for example, an agent
  Tern runs under another program's name that asks for permission before its
  first answer.
- Tern 0.9.8 reads OSC 7501 program status (omp sends it since 18.8.7) for its
  own pane icons, inbox and notifications, but plugins get only what
  `cx.agents:list()`, `agent_state` and `agent_finished` carry: not the
  `blocked` kind, the question or error text (`msg`), the progress or the
  program name, and no pane that Tern does not list as an agent block.
  Agent Radar reads omp's transcript for those instead (checked 2026-10-31).
- The layout follows the window's width, not the pane's: in a split, four
  columns of a 1728 px window still share half its width. When the last
  agent leaves the lane that holds the cursor, the cursor stays in that lane,
  which then takes no column on the Mac: no lane header is marked and `j` `k`
  move nothing until `h` or `l` picks a lane with cards (the phone keeps
  showing that lane's tab, as before).
- The text fields get no autocorrect, suggestions, dictation, space-bar caret,
  iOS selection handles or Speak on the iPhone. Tern turns those on for its
  chat and Carly fields only, and a plugin's field has no prop that asks for
  them (asked of Stencil: items 13 and 20 of the bug report). The plugin cannot
  do it with native editing either: in a Tern 0.9.11 sandbox the text system's
  correction (`ctl select-text`, then `ctl commit`) replaced a word in omp's
  composer, but in a plugin field, with or without the `edit` feature, it only
  typed the word after the old one (2026-11-04). A tap and a drag-select with
  the mouse or the Mac keyboard do work (0.72.0, native editing).
- Native editing is Tern's, so a few keys changed meaning in a field that has
  text (0.72.0): Home, End, `⌘←` and `⌘→` always move the caret in the drawn
  line and never reach the roster (it binds none of them; an omp chord you put
  on one of them in your omp keybindings file for the new-agent options would
  not work while the field has text). `⏎` with a Tern selection inserts its new
  line at the roster's own cursor, not over the selection, because Tern tells
  the roster about a selection only when something replaces it. A paste of
  only an image over a selection deletes the selection and attaches nothing (Tern
  sends an edit with no text; a copied image file's path does attach).
- A pasted image reaches the roster as a paste with no text (Tern 0.9.11):
  the roster reads the Mac's clipboard, so on the phone the image comes only
  through Universal Clipboard, and a stale image on the Mac's clipboard would
  come instead (its thumbnail shows which one came).
- A window that is hidden runs its timers only when something wakes it. Agent
  output wakes it, so the sound and the export can come late while the window is out
  of sight. The bar item does not depend on it for time: it computes colours from
  the deadline itself.
- An agent that never reports `done` or `failed` (it clears its progress
  without saying how the turn went) sends no `agent_finished` event, so it gets
  no finished sound. It still counts as idle, shows in the roster and, until you
  look at it, shows the **finished** badge and takes part in the queue.
- Tern's alert stands until you look at the pane or act on the agent from the
  roster, and Tern raises no second alert while it stands. Agent Radar follows
  the same rule, so a pane that finished twice without you looking at it is
  announced once, and an agent that begins waiting while the alert stands gets
  no waiting sound either: Tern's banner and Needs-you entry already cover it.
- A clear of Tern's alert puts back the tab that the agent's session showed
  only when this window half saw you in that session since it loaded (it keeps
  the pane a session showed from the focus events). Otherwise, that session
  then shows the agent's tab. A parked agent keeps its alert: a pane in no tab
  cannot take the focus.
- Tern clears every alert when its window opens again (a sandbox omp that
  finished behind the roster had `alert = true` before the window closed and
  `false` after it reopened, 2026-11-03). After a relaunch an agent's finished
  turn therefore rests on `since` alone: one Tern lists more than two minutes
  after the window opened has lost it.
- For agents on a remote host (a pane that `cx.hosts:list()` does not place
  on the local machine), the project is the directory name: the `.git` check
  reads only this machine; the cache state is not read (the host half sees the
  local machine's transcripts), so only the model's rule applies.
- Pane ids can differ between windows, and the roster and the claims are
  shared. A row therefore also carries the agent's directory; when the id does
  not match it, the click opens the one agent in that directory, if there is
  just one. Windows that know one remote pane under different ids claim its
  notices separately, so each can toast it.
- The context meter exists for omp only: it reads omp's composer, and shows
  nothing for any other agent.
- The cache state of an agent that is not omp is an estimate from its model's
  rule: a Claude Code agent on a subscription is cold after five minutes here,
  though Anthropic keeps its cache an hour; a wrong early grey costs a glance, as
  Collie argues, while a wrong warm would send you back to a dead cache.
- The cache state is only as good as the transcript match. See
  [Which transcript](#the-prompt-cache) for the failure cases: an agent without
  Tern's session link that shares its directory is `unknown`; an omp outside Tern
  can fool the directory match; the host half reads only the local machine.
- **Past sessions** are the files of omp's own folder for the project's
  directory, as `omp --resume` lists them: sessions started in a subfolder of
  the project, or in a worktree, are in other folders and do not show. A
  session that an omp outside Tern still writes counts as closed, because only
  Tern's panes say which file they write; resuming it gives a second omp on it,
  and omp then moves the second one's turns to a new session file. A card shows
  while its project has an agent or one of the window's Tern sessions holds
  it; with neither, its past sessions are off the view. The time on a line is
  when the session was last written, which can be some minutes before it was
  closed. Resuming on the phone opens the session on the Mac, as the plus does.
- **Projects with no agent** come from the Tern sessions of the window the
  roster is in. A session that holds two projects gives a card to one of them
  (the one named like it, else the one most of its panes are in). A session
  that never showed a pane finds its folder only beside a known project's
  folder, and only when that folder holds `.git`. A remote pane's directory is
  left out. At most 32 sessions per window are remembered (`LIMIT.places`).
- The host half has not been run on Linux (its `stat` and `tern` lookup have a
  Linux branch). It does not run on Windows.
- `title`, `session`, `focused`, `alert` and `program` in `cx.agents:list()`
  are not in the SDK types yet. Without them the name falls back to the pane
  title, then the command, and every pane can toast.
- Tern pauses a hook that runs over its time budget (5 s at first, doubling
  for each new trip within 10 minutes, up to 5 minutes) and resumes it by
  itself. Sandbox probes show repeated file and kv calls can also trip the
  budget; JSON encode/decode loops did not. A pause affects that hook kind in
  every plugin. So the radar polls from three drivers of different hook kinds in
  a relay: `tern.timer`, then `tern.sleep`, then a watch loop, a `sleep` child
  every 60 seconds whose end runs a process callback. Only one driver polls
  (milliseconds of work); the others only note that they ran (microseconds). A
  driver takes over once every driver before it has been silent for 2 minutes
  while it kept running, and it logs `agent-radar polls from the sleep loop` (or
  `the watch loop`). In that wait the window's events poll, and the bar follows
  focus changes and commands. A sleeping window stops all its drivers at once,
  so it never hands the turn on. The export does not wait for a paused process
  callback: a write with no answer after 6 seconds counts as ended, because the
  shell moves the file without it. A call of a poll over 100 ms produces a
  rate-limited slow line; ten-minute summaries record p50/p90/max for each
  measured part, `poll` for each call of a poll and `poll.calls` for the calls
  of a poll that needed more than one.
- In App Nap (the screen locked or the display off, or every Tern window
  hidden; `ps -o pri` shows 4 for the Tern app) macOS runs the app's Lua about
  four times slower, and the budget counts that time. On 2026-11-05 every poll
  of a 19-agent window then ran past 50 ms and was stopped before it stored its
  list, for 47 minutes. Since 0.51.0 a poll that one call cannot finish goes
  on in the next calls (`lib/slice.luau`), and a call that has run 12 ms ends
  its part at the next safe point. The list then comes a few calls later. In
  0.51.0 the poll had three safe points, and its middle part alone could run
  past the budget: on 2026-11-06, with the Mac locked from 14:14, one part
  took 118 ms, the hooks paused for up to 5 minutes, and every send said
  `not updating, try again later`. Since 0.55.1 the poll has a safe point after
  each of its parts (see 0.55.1) and one after each agent, and since 0.55.3
  its publish has safe points too. One native call (`cx.agents:list()`, a kv
  read) still cannot be split, nor can a publish that runs outside a poll
  (a roster's open, an action, the action loop's held-back write). Tern 0.9.12
  does not keep its app out of App Nap (item 16 of `../tern-bug-notes.md`),
  but a macOS setting does: `defaults write so.stencil.tern NSAppSleepDisabled
  -bool YES`, then `tern restart`. With the screen locked, a sandbox app
  without it went to priority 4 within 30 s, and one with it stayed at 31.
  The user's Mac has it since 2026-11-06. The cost: a hidden Tern uses more power.
- A timer callback that runs over its budget also takes with it the other timer
  callbacks that were due in the same round (a `tern.sleep` callback that ran
  over did not), and a dropped callback ends its timer chain without an error
  (Tern 0.9.8, 2026-10-31). In 0.16.2 the
  action loop stopped that way, and every reply, jump and full text then stayed
  `sending…`. Since 0.16.3 each timer chain (the timer driver and the action
  loop) starts again when a paused hook resumes, a watchdog in the sleep and
  watch loops starts a chain that has been silent for 3 s (it logs `a timer
  chain stopped; starting it again`), and while the timer hook is paused the
  sleep loop does the actions once a second.
- A restart needs omp to run in a pane of this machine and a session file that
  exists (omp writes it after the first reply). An omp that is its pane's own
  program restarts in a new pane in the same place: Tern starts it without your
  shell's setup, and the pane's scrollback starts again.
- A parked agent cannot restart until it is back in a tab, and Tern does not
  say which session it was parked in, so it comes back in the current one.
  While it is parked, its row has no last message and no context: those come
  from the window, which cannot read a pane in no tab.
- Tern can list a pane in no tab that no window call reaches (seen
  2026-10-31 for two of the user's agents, idle since 21 and 23 October; since
  then a Tern update replaced the daemon in place and the window restarted).
  Tern refused to move them ("unknown block/session, sole block already
  there, or another host"). A sandbox gives the same answers for a pane that
  another window parked, and no plugin call (move, unpark, float, arrange,
  close) reaches it: only that window, or Tern itself, can bring it back.
  Agent Radar then shows its notice and keeps the row in the fleet lane; its
  close still works, through `tern close` (proven 2026-11-02 in a 0.9.9 sandbox
  with a real omp parked by window "" and closed from a roster in window 2, and
  on the user's two panes by hand). A close of a parked agent does not check it
  again through the window first, so it relies on the host half's list, which
  is a few seconds old at most.
- `not drawn` was proven in a Tern 0.9.10 sandbox with a real omp 18.16.0
  (2026-11-04), not on the user's Tern: the cause of TOUCH's loss is not known,
  so the test closed the omp's surface itself by writing a surface protocol
  close (`ESC _ tsp;x;{"id":"s:1"} ESC \`) to the omp's tty. Tern then kept
  the agent in its list with no model (and kept its last message once the
  session had a turn), its pane's kind stayed `agent`, `cx.session:surface`
  answered nil, and `tern capture --surfaces` still gave the kept text, so
  that is no test. The roster marked it 34 s later, and its card's restart
  drew it again in the same pane; quitting omp (`⌃D`) and closing its pane
  marked nothing over 40 s. An omp started in rows mode (`PI_TUI_NATIVE=0`)
  looks the same to Tern and shows as `not drawn` too; its restart starts it
  without that variable, in Tern's own mode. An omp that never wrote its
  session file (lost before its first reply) cannot restart: quit it in its
  pane.
- A roster shows its own window's agents only: Tern's agent list holds one
  window's sessions, and the host half's `tern inspect` reads the first
  window's. Agents in another open window show in that window's roster;
  those in a closed window's sessions show in the fleet lane's background
  part (**Agents in the background**). Tern lists a closed window's key
  nowhere (`tern ls --window K` names the open windows only), so the host half
  probes keys 2 to 12, and 4 past the highest one it has seen open: a window
  with a higher key that closed before Agent Radar saw it open is not found.
  Only omp agents with a session file show there (Tern names no other
  agent's), and the projects view does not list them.
- For an agent that is not omp, a time that Agent Radar first saw after a Tern
  or plugin start is when it first saw it, not when the state began.
- A restart keeps the flags, the directory and the shell's environment, but
  not variables set for that one command (`PI_CONFIG_FILES=… omp`): only the
  command line is visible from outside.
- The shell, not Agent Radar, decides which omp a bare `omp` starts. When the
  shell's `omp` is not the newest omp that Agent Radar found, the restarted
  agent runs the shell's, and its badge stays amber.
- Tern announces the old omp's exit as a failed command (status 143) for a
  pane you are not looking at: one Tern notice per restarted agent.
- A restart does not keep what lives only in the old process: background jobs,
  an unsent draft in the composer, and Tern's scrollback of the old omp.
- **Not proven in 0.14:**
  - Real iPhone touch and text entry. The phone layout was checked only as the
    desktop renderer at phone width, with fixture clicks.
  - The two-window merge is not built. Each roster shows the agents of its home
    window; another window appears as a note that expires after 60 s without
    its heartbeat. The bar and the hotkey keep one queue per window. No action
    crosses windows.
  - The classifier through omp. 0.71.0 sends `/v1/chat/completions` to
    `omp auth-gateway stdio`, as the judge's request did with System One
    (`/v1/systemone`, until 0.70.2). On omp 18.18.1 that gateway answered no
    System One request; chat completions work (see the classifier's bullet
    below). The model's credentials are your omp's: `omp` must have one for the
    chosen model, or the phrase rules label every turn.
- **Sends.** The roster never sends a reply to an agent in `waiting_input`:
  probed on 2026-10-29, `ask` into an omp question dialog leaves the dialog
  open and the text arrives as a new prompt after the dialog closes. Tern gives no
  receipt, so `sent` is confirmed only from the transcript. A timed-out
  receipt (60 s) stays `delivery not confirmed`; the roster offers no retry
  from it, and a resend is a new send of the same text with a duplicate
  warning. The probe sent to a sandbox haiku omp (the text showed as a new
  user message 513 ms after the send). The receipt and dispatch logic is
  tested with a fake agents API; it was not run against your own agents.
- **Answers depend on omp's dialog as omp 18.15 draws it** (Tern 0.9.9,
  2026-11-02): the node roles (`omp.editor.ask`, `omp.ask.options`, …), the
  row keys, the `Custom answer` and `Note for …` labels of its own field, the
  `✎ ` span of a note, and the keys of its Note (`n`) and highlight (the
  arrows). A later omp that
  draws the dialog another way gives cards with the question and options as
  text and `answer in its pane`, as before 0.24.0, until `lib/ask.luau`
  follows it. Proven in a sandbox with real haiku omps, from a probe plugin and
  then from the roster: a tap on an option, Other… with an answer typed in the
  card, checks with Next, the review's Submit, two questions in one dialog,
  and a pane in a background tab and in another Tern session; each answer
  reached omp, which replied with it. Hide and Show, and back from omp's own
  field, were proven with the probe only. Notes (0.29.0): from the roster, a
  note on the third option of a single-select question and on a check of a
  multi-select one, with omp's tab in the background, reached omp's result
  (`note`, `noteOption`); from the probe, a note on the second question's
  check after the first question was answered (the arrows clear omp's "the
  one just picked"), and a note's text after an option's description. omp
  gives an answer no receipt: the card shows a check once the events went,
  and omp's next question (or its reply) is the proof. Not tried: your own
  agents, a phone tap on a real dialog, a parked agent's dialog, and a note
  while you type in omp's composer (the card then refuses: `the question
  takes no note now`).
  omp 18.18 asks with an HTML form instead (0.82.0): the card reads the
  form's roles (`omp.ask.form`, `omp.ask.field`, `omp.ask.well`, …), shows
  the shown tab's fields, and each tap changes the form in the pane (a pick,
  a check, the live editor on a text field or Other) until its Next or
  Submit. Proven from the roster in a sandbox with a real haiku omp
  (18.18.6): a radio pick, two checks and Other typed in the card, a
  textarea and a number field on one tab, Next to Review and its Submit
  (omp's result held every answer), and a one-question form's Submit. Hide
  was read only from a probe capture. Not tried: your own agents, a phone
  tap on a real form, a `<select>` field, and a form with more than 8 fields
  on one tab (the card says how many it left out).
- **Reasons are labels, not filters.** A finished turn stays in "needs you"
  whatever its reason; the label changes, and the order changes only where the
  cache does not decide (see **The queue**).
- **The classifier sends data out** (0.71.0). The agent's visible text of each
  finished turn it reads (at most 20,000 characters, the end kept) and the
  prompt that began the turn (at most 2,000) go to the provider of the model in
  the **classifier model** setting, through your omp. Measured on 2026-11-08 on
  400 of the user's 1,397 turns (see *What it is for*), against the ratings of two
  other models: one call of GLM 5.3 or GLM 5.3 Flash reached a mean Cohen's
  kappa of 0.72 to 0.79 over the kinds of request, against 0.44 for the judge
  alone on the whole turn. GLM 5.3 (the default until 0.126.0) took a median
  1.9 s (p90 4.7 s) and about $0.003 a turn at list price; three runs agreed
  closely. GLM 5.3 Flash costs about $0.0004 a turn but varied from run to run. In the
  study the model's output was not valid JSON in about 0.3 % of the calls; the
  phrase rules then label that turn. What was not proven:
  - The study read every text block of whole transcripts, and so does the
    host: it reads the transcript first, also while omp's status feed runs
    (`omp/FEED.md`). Only when that read cannot reach the turn's last message
    does the classifier get the feed's replies (the end of each: 6,000
    characters of the first, 1,500 of a later one, 6,000 of the last), which
    miss text written between tool calls; the host logs each such turn. A
    transcript read that restarts past the 256 KB of candidate lines the reader
    keeps has no opening and loses the earliest blocks. How often either case
    happens was not measured.
  - The agreement is with two other models, not with the user's own labels, and it
    was measured on GLM 5.3 and GLM 5.3 Flash only. The default since 0.126.0,
    `@smol`, is whatever model your omp gives that role, and any other role or
    model you choose was not measured either.
  - The quote check collapses white space only. A model that drops Markdown
    marks or fixes a typo gives a request of the right kind with no quote, and
    the card then shows the start of the last message.
  - Three sandbox turns with a real omp (Haiku) and the default model: a question
    turn gave `asks` with one `decide` request and the copied sentence; a report
    gave `done`; with the setting `off` the phrase rules answered. The
    transcript path's labels were tested on synthetic transcripts, the feed
    path on those real turns.
  - The model row filters omp's catalogue as `omp models --json` lists it when
    the settings sheet opens (at most once in 10 minutes); a model added to omp
    since then shows after that time, and can be typed meanwhile.
  - Auto-dismiss: a turn the classifier reads as a report can still be one that
    needed you; see the evidence in **Why an agent needs you**.
  - A failed call (no omp, a status other than 200, a timeout) makes the script
    skip omp for 10 minutes, whatever the model setting; a model that wrote bad
    JSON does not.
- **A loop is only a handoff to a live agent pane** (`tern run` or `tern send`
  in the turn's own `bash` calls). A handoff to a shell pane does not count.
- **Progress is bounded.** The reader takes at most the last 4 MiB of a
  transcript on first sight and caps its output; past a cap the card says
  `progress unavailable`. It lags the agent by one host cycle plus one poll
  (about 3 s).
- **Only one roster per window is served.** A third roster block shows
  `one roster per window`.

## Tests

```sh
brew install luau
bash tests/run.sh
```

`tests/run.sh` runs every `tests/*.test.luau` with `luau` and every
`tests/*.test.sh` with bash. It exits 1 when one fails. They cover the model,
the progress and transcript readers, the classifier's prompt and parser and `tools/classify.sh`
(with a stubbed `omp`; stub `security` and `curl` must never run), the editor and the reply states,
the window half's actions (with a fake agents API), both views (with a fake
`tern.ui` that records nodes), the queue logic in `radar.luau`, the past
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

## Trying it without touching your Tern

Run `prototype/run` for a synthetic roster in one disposable sandbox. Press
Enter in its terminal to close it. `prototype/run sync` reloads edits, and
`prototype/run stop` closes the sandbox from another terminal.

Each sandbox's native window title is `agent-radar/<name>`. The sandbox tool
installs a title-only plugin in that instance's config, with no visible UI.
It leaves the workspace name unchanged: renaming the workspace also changes
the header inside `shot` images. A frozen before/after capture with the
title-only formatter gives byte-identical PNGs (Tern 0.9.12, 2026-11-08).

The scripts use `~/@dev/tern-plugins/tools/tern-sandbox`. Its configuration,
daemon and plugin copy live under `/tmp/tern-sandbox/agent-radar/`. The fixture
(`prototype/fixture.luau`) requires both `AGENT_RADAR_FIXTURE=1` and that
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

Layer chips use canned facts in the fixture. Set `AGENT_RADAR_LAYERS=real`
with `AGENT_RADAR_FIXTURE=1` to read the real repos instead.

The one folder a fixture run makes is a new project's or a temp agent's
(0.77.0): the form's root for a new project is
`/tmp/agent-radar-fixture-projects` (`AGENT_RADAR_FIXTURE_NEW_ROOT` replaces
it) and the fixture refuses any folder whose real path (links followed) is outside it and `/tmp/omp-scratch`, so a typed
`~/…` path shows the refusal on the form and writes nothing to the home
folder. The folder, its `.git` and `/tmp/omp-scratch/<stamp>` are real; the
agent opened in it is a stub. Remove them after a run.

`prototype/run scenario NAME` switches the open sandbox to a scenario
(each is also the palette command `fixture-NAME`):

| Scenario | Shows |
| --- | --- |
| `baseline` | 20 agents: 2 need you, 3 working, 12 idle, 2 parked and 1 exited in the fleet lane. The loop pair PILOT and VAULT is among them. The default. |
| `empty` | no agent at all |
| `calm` | agents, none needs you (all clear) |
| `busy3`, `busy6` | 3 and 6 agents that need you |
| `lean` | busy3's three that need you, one working agent and two idle ones, all on the newest omp: nothing in the fleet lane |
| `pair` | `lean` without the idle agents: only needs you and working show |
| `quiet` | the baseline's idle and fleet agents only: all clear, nothing working |
| `stale` | hours later: every cache cold, a session omp resumed (its card shows the turn's text, not the notice), a turn you stopped (its card shows the current to-do), a question, and a turn of two replies (a rule check made omp go on: the open card shows the reply that offers, then `after a rule check` and the correction) |
| `undrawn` | two agents Tern no longer draws (no model, no surface): TOUCH works, SHIP has a finished turn; both are in the queue as `not drawn` and restart from their card; then busy3's agents |
| `background` | busy3's agents and two omps in the sessions of a closed window (key 2): PILOT works, LEDGER is idle; both are in the fleet lane's background part, and bring here or close takes them out |
| `error` | every refresh fails: one error toast over the last good lanes |
| `noquestion` | the head's message cannot be read |
| `otherwindow` | a second window's summary and the bar follows that window; a third window with nothing that needs you has no line |
| `huge` | a final message over 64 KiB |
| `perf` | 20 agents at the field limits, with transcripts that grow |
| `actions` | one agent per quick action state (asks, offers, failed, stuck, a long reply that marks five requests, 78 % and 88 % context, working, a rhetorical question); with the classifier off, finished turns take the phrase rules' reason |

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
(`AGENT_RADAR_FIXTURE_DIR`) and appends a to-do result or tool call to one of
them every 0.5 s, so the production transcript reader and progress extractor
run on a growing file. It removes the files when it ends.

Run `tools/shots.sh` to generate the screenshots below in one sandbox. It
captures 1728 × 1050 in dark and light, then dark at 1000 × 800, 760 × 900 and
390 × 844, switches scenarios, and opens the sheets. It stops the sandbox on
exit. Screenshot generation is a separate verification step; these files do not
appear until that script runs.

| View | Screenshot |
| --- | --- |
| Agents, 1728 × 1050, dark | ![Agents, dark](docs/agents-wide-dark.png) |
| Agents, 1728 × 1050, light | ![Agents, light](docs/agents-wide-light.png) |
| Projects, 1728 × 1050, dark | ![Projects, dark](docs/projects-wide-dark.png) |
| Projects, 1728 × 1050, light | ![Projects, light](docs/projects-wide-light.png) |
| Projects, layer chips, wide dark | ![Projects, layer chips](docs/projects-layers.png) |
| Search, 1280 × 860, kept query and active icon | ![Kept search filter](docs/search-wide.png) |
| Phone, agents search | ![Phone search](docs/phone-search.png) |
| Phone, projects search | ![Phone projects search](docs/phone-projects-search.png) |
| Projects, a line opened in place | ![Projects, open](docs/projects-open.png) |
| Projects, plus opens what, 1280 × 860 | ![Projects, new agent](docs/projects-new-agent.png) |
| Projects, the older sessions of a card shown (its last line's `older` button) | ![Projects, older sessions](docs/projects-older.png) |
| Projects, a card folded to its header (a click on it) | ![Projects, a folded card](docs/projects-folded.png) |
| Projects, a past session being resumed | ![Projects, resuming](docs/projects-resuming.png) |
| Reply draft | ![Reply draft](docs/reply-draft.png) |
| An image pasted into the reply draft: its `@` mention and thumbnail | ![Reply image](docs/reply-image.png) |
| omp's guess in the reply field | ![omp's guess](docs/reply-guess.png) |
| A working agent's empty reply field: stop in the send's slot | ![Stop in the reply field](docs/reply-stop.png) |
| A working agent's send: how omp takes it | ![Delivery modes](docs/reply-modes.png) |
| A dialog's options on its card | ![Dialog](docs/dialog-card.png) |
| A dialog's second question, multi-select, with checks | ![Dialog checks](docs/dialog-checks.png) |
| A dialog's review before Submit | ![Dialog review](docs/dialog-review.png) |
| An answer of your own in the card's field (omp's own field is open) | ![Dialog, your own answer](docs/dialog-own.png) |
| A note added to an option (the pencil, then the card's field) | ![Dialog, a note](docs/dialog-note.png) |
| Long question | ![Long question](docs/long-question.png) |
| Three need you | ![Three](docs/busy-3.png) |
| Six need you | ![Six](docs/busy-6.png) |
| All clear | ![All clear](docs/all-clear.png) |
| Nothing in the fleet lane: it takes no column (`lean`) | ![No fleet](docs/no-fleet.png) |
| All clear and nothing working: the all-clear panel, then idle and fleet (`quiet`) | ![Quiet](docs/quiet.png) |
| The stack setting off, 1728 × 1050: a column per lane (on by default: fleet as tall as its content under idle, as in the other wide shots) | ![Unstacked](docs/agents-unstacked.png) |
| No agents | ![No agents](docs/empty.png) |
| Refresh failed (one toast, no banner) | ![Error](docs/error.png) |
| Question unavailable | ![No question](docs/no-question.png) |
| Another window | ![Other window](docs/other-window.png) |
| Several windows: the setting, off and on | ![Setting off](docs/settings-windows-off.png) ![Setting on](docs/settings-windows-on.png) |
| Several windows: window 2's agents tagged `w2` in the roster | ![Windows](docs/windows-wide-dark.png) |
| Several windows: the projects view | ![Windows, projects](docs/windows-projects.png) |
| An agent Tern no longer draws (`◌ not drawn`): its note and restart | ![Not drawn](docs/undrawn.png) |
| Its restart sheet (a working one: its turn stops) | ![Not drawn, restart](docs/undrawn-sheet.png) |
| Agents in the background: a closed window's omps at the end of the fleet lane | ![Background](docs/background.png) |
| Bring one here (a working one: its turn stops) | ![Background, bring](docs/background-sheet.png) |
| Keys sheet | ![Keys](docs/keys-sheet.png) |
| Settings sheet (native switches) | ![Settings](docs/settings-sheet.png) |
| Settings sheet, light | ![Settings, light](docs/settings-sheet-light.png) |
| General, native overlay | ![General](docs/settings-general-wide-dark.png) |
| Replies, native overlay | ![Replies](docs/settings-replies-wide-dark.png) |
| Active card: the ring, 1280×860 dark and light | ![Ring](docs/active-ring-wide-dark.png) ![Ring, light](docs/active-ring-wide-light.png) |
| Active card: the ring on an open fleet card beside a care card | ![Ring, fleet](docs/active-ring-fleet-dark.png) |
| Active card: the ring at 760×900, 390×844 and 874×402 | [Narrow](docs/active-ring-narrow-dark.png) · [Phone](docs/active-ring-phone-dark.png) · [Side](docs/active-ring-side-dark.png) |
| Active card: Spotlight, 1280×860 dark and light, 390×844 | ![Spotlight](docs/active-spot-wide-dark.png) ![Spotlight, light](docs/active-spot-wide-light.png) [Phone](docs/active-spot-phone-dark.png) |
| The Active card setting | ![Active card setting](docs/settings-active-card.png) |
| Project page, 1280×860 | ![Project page](docs/page-wide-dark.png) |
| Project page, 390×844 | ![Project page, phone](docs/page-phone.png) |
| Project page, 390×844, in omp | ![Project page, phone, in omp](docs/page-phone-omp.png) |
| Settings, 1280×860 light | [General](docs/settings-general-wide-light.png) · [Replies](docs/settings-replies-wide-light.png) |
| Settings, 760×900 | [General](docs/settings-general-narrow.png) · [Replies](docs/settings-replies-narrow.png) |
| Settings, 390×844 | [General](docs/settings-general-phone.png) · [Replies](docs/settings-replies-phone.png) |
| Settings, 874×402 | [General](docs/settings-general-side.png) · [Replies](docs/settings-replies-side.png) |
| Settings, reduced height while editing | [Phone field](docs/settings-phone-keyboard.png) |
| Right-click menu on a needs-you card | ![Menu, card](docs/menu-card.png) |
| Right-click menu on an agent's line in the projects view | ![Menu, line](docs/menu-project-line.png) |
| Right-click menu on a project card | ![Menu, project](docs/menu-project-card.png) |
| Right-click menu on a past session's line | ![Menu, past session](docs/menu-past-line.png) |
| A quick action being edited | ![Quick action](docs/settings-quick.png) |
| Quick actions on an idle card that marks five requests, and on a working card | ![Quick actions](docs/quick-actions.png) |
| Restart review | ![Restart](docs/restart-sheet.png) |
| Close sheet | ![Close](docs/close-sheet.png) |
| Interrupt sheet | ![Interrupt](docs/interrupt-sheet.png) |
| New agent, projects three across with new project and temp above the search, 1280 × 860 | ![New agent, where](docs/new-agent-sheet.png) |
| New agent, a message typed into the search (no project matches), 1280 × 860 | ![New agent, carry-over](docs/new-agent-carry.png) |
| New agent, details and options, 1280 × 860 | ![New agent, what](docs/new-agent-message.png) |
| New agent, naming a new project, 1280 × 860 | ![New agent, name](docs/new-agent-name.png) |
| New agent, a new project's details with git init, 1280 × 860 | ![New agent, new project](docs/new-agent-project.png) |
| New agent, temp, no project, 1280 × 860 | ![New agent, temp](docs/new-agent-temp.png) |
| Agents, 1200 × 860 (four lanes, idle above fleet) | ![Agents, 1200](docs/agents-1200.png) |
| Agents, 1000 × 800 (two stacks) | ![Agents, 1000](docs/agents-1000.png) |
| Agents, 1000 × 800, only needs you and working (`pair`: a column each) | ![Pair, 1000](docs/pair-1000.png) |
| Agents, 1000 × 800, all clear and nothing working (the all-clear stack stays 220 px wide) | ![Quiet, 1000](docs/quiet-1000.png) |
| Projects, 1000 × 800 | ![Projects, 1000](docs/projects-1000.png) |
| Agents, 760 × 900 (two stacks) | ![Agents, 760](docs/agents-760.png) |
| Projects, 760 × 900 | ![Projects, 760](docs/projects-760.png) |
| Phone, needs you: the one row at the foot (view switch, find, ＋, lane toggle) | ![Phone, needs you](docs/phone-needs.png) |
| Phone, the lane toggle held: the agents you opened last, then the lanes no tap reaches, nearest the thumb (Tern 0.9.14 hold sheet) | ![Phone, lane toggle hold](docs/phone-hold-lanes.png) |
| Phone, the view switch held: settings and the other thumb | ![Phone, view switch hold](docs/phone-hold-views.png) |
| Phone, ＋ tapped: the projects, newest at the foot, over the one row's search, 390 × 844 | ![Phone, where](docs/phone-new-agent.png) |
| Phone, details and options, 390 × 844 | ![Phone, what](docs/phone-new-agent-message.png) |
| Phone with keyboard, options and composer, 390 × 464 | ![Phone keyboard, what](docs/phone-new-agent-keyboard.png) |
| Phone, naming a new project, 390 × 844 | ![Phone, name](docs/phone-new-agent-name.png) |
| Phone, a new project's details with git init, 390 × 844 | ![Phone, new project](docs/phone-new-agent-project.png) |
| Phone, temp, no project, 390 × 844 | ![Phone, temp](docs/phone-new-agent-temp.png) |
| Phone, a dialog card: the message it asked with, then the question and its options, in one scroller | ![Phone, dialog](docs/phone-dialog.png) |
| Phone, the same dialog card scrolled to its options (the lane stays put) | ![Phone, dialog options](docs/phone-dialog-options.png) |
| Phone, a tapped card (the lane's first after the crew card, whose header shows alone above it); the cards run edge to edge and end at the rail | ![Phone, open card](docs/phone-open.png) |
| Phone, the carousel: the fourth card open between the third card's header and the fifth's | ![Phone, carousel](docs/phone-carousel.png) |
| Phone, an agent Tern no longer draws, open in the carousel | ![Phone, not drawn](docs/phone-undrawn.png) |
| Phone, the fleet lane with two agents in the background | ![Phone, background](docs/phone-background.png) |
| Phone, the next card open: the card before it shows its header alone above it | ![Phone, second card](docs/phone-second.png) |
| Phone, the reply field tapped: the card takes the lane but the next card's header, and the one row goes | ![Phone, reply](docs/phone-reply.png) |
| Phone, typing a reply with the keyboard up (390 × 464) | ![Phone, keyboard](docs/phone-keyboard.png) |
| Phone, working | ![Phone, working](docs/phone-working.png) |
| Phone, the left thumb: the row and the rail mirrored | ![Phone, left thumb](docs/phone-left-thumb.png) |
| Phone, projects | ![Phone, projects](docs/phone-projects.png) |
| Phone, projects, all four layers on (rows of the view switch's hold) | ![Phone, projects, layers](docs/phone-projects-layers.png) |
| Phone, projects, a card folded to its header (a tap on it) | ![Phone, projects, a folded card](docs/phone-projects-folded.png) |
| Phone, projects, a line opened in place | ![Phone, projects, open](docs/phone-projects-open.png) |
| Phone, project plus opens what, 390 × 844 | ![Phone, project new agent](docs/phone-projects-new.png) |
| Phone on its side, projects, a line opened in place | ![Phone on its side, projects](docs/phone-side-projects.png) |
| Phone, settings | ![Phone, settings](docs/phone-settings.png) |
| Phone on its side, settings | ![Phone on its side, settings](docs/phone-side-settings.png) |
| Phone, refresh failed (one toast) | ![Phone, error](docs/phone-error.png) |
| Phone on its side, needs you | ![Phone on its side, needs you](docs/phone-side-needs.png) |
| Phone on its side, an open card | ![Phone on its side, open card](docs/phone-side-open.png) |
| Phone on its side, fleet | ![Phone on its side, fleet](docs/phone-side-fleet.png) |

## Phone

At 640 px or less, or 500 px high or less, the roster has no header: one row
at its foot holds every control, so one thumb reaches all of them (0.84.0;
user, 2026-11-10: "a Zen type mode or a one-handed phone mode for Agent
Radar. It would have the carousel and under that a single row in which all
the options need to be"). From the left, for a right thumb:

| Control | A tap | A touch and hold |
| --- | --- | --- |
| View switch: its icon is the view it goes to (the folder for projects, people for agents), with a dot while another window has an agent that needs you | agents ⇄ projects | other windows whose agents need you, settings, the other thumb, and in the projects view the git, rumen, forge and repos layers |
| Find: the search field, a round magnifier, or a funnel and the filter's text while one is kept | raises the keyboard; typing filters, ‹ or ⏎ keeps the filter and opens the first match (in the projects view, in place), × clears it | none: a hold in a field opens the pane's menu on the iPhone |
| ＋: the new-agent form's search field, over the button | raises the keyboard; the row becomes `←` and the project search (a new project's name, with `⟶` to the message), as find's does | none: a hold on a field focuses it too |
| Lane toggle: the lane shown, lit, with the open card's place (`2/6`), then the lane a tap goes to and its count; working's mark is Tern's starburst spinner while agents work, held still at none | needs you ⇄ working; from idle or the fleet, needs you | the agents you opened last (up to five, each with its lane, the newest lowest), less the open card and the cards above and below it, then idle (or its warm and cold tiers, each at its first card) and the fleet, nearest the thumb |

A hold offers only what no tap reaches as fast: the hold and a tap on its row
are two actions, as two taps are (user, 2026-11-10: "there is little point
in having a hold menu if the same action can occur in the same number of taps
without holding"). Tern 0.9.14 draws the hold sheet (`actions.hold`) only in
its phone client, where a right-click opens it too. A Mac window as narrow
shows the row without the holds; the keys reach everything there.

The **Thumb** setting (Right or Left, also in the view switch's hold) mirrors
the row and the lane rail. The open row (‹ and the search, and step 1 of the
new-agent form) keeps its order: the back arrow stays at the left of the
field. On the left the rail's bar sits hard against the
block's edge, 3 px in, as it does on the right, and the card keeps the right
thumb's width. Tern's phone shell (0.9.14 to 0.9.18) keeps the screen's left
20 px for its back swipe (in the sandbox's phone client, taps at x 11 to 19
never reach the block), so the left rail is 10 px wider (32 px; 26 px on a
phone on its side) and takes taps from x 20 to 42, the same 22 px as before.
A tap on the bar itself goes to the back swipe.

The closed find pill has its field transparent over it, so a tap lands on the
field itself and raises the keyboard (Rumen's iPhone keyboard pattern); ‹
closes the keyboard and keeps the filter. ＋ works the same way: its field is
the new-agent form's search at step 1, so the tap raises the keyboard and
the row becomes the search. The row goes the moment a card's reply field or
answer takes the keys (Tern 0.9.14 `:has()`, on the phone before the Mac
hears of it) and at the new-agent form's step 2, and it comes back when you
leave the field. An open search moves to the field the window shows when the
window gets narrow or wide, and so does the form's.

Checked in a Tern 0.9.14 sandbox with the `busy6` fixture at 402 × 874 and
402 × 464 (phone client, simulated touch), 874 × 402, 760 × 900 and
1280 × 860, dark and light: every tap and hold above, the left thumb, the
projects view, the new-agent form, and a header search moving to the row and
back. Sandbox touch checks do not prove the software keyboard on a real
iPhone.

- **Replies:** the reply field shows as on the Mac, and a tap on it opens the
  iPhone keyboard (checked on the user's iPhone on 2026-10-31). A tapped quick
  reply sends its prompt at once; **send** sends the typed text. The keyboard
  leaves a portrait iPhone about 390 × 460, under the 500 px of the layout on
  its side, so at 520 px wide or less the phone layout stays (one column).
  The send button is a round send glyph inside the
  field's right border and the × inside its left border, both centred on the
  field's height (0.40.1, 0.40.2), and the text keeps clear of both (0.85.0:
  from 0.83.8 the iPhone drew it under them). Quick replies are 32 px pills
  (0.40.2). The field and its send button stay in view as the keyboard opens
  and as the text grows a line at a time. While the field (or a dialog's own answer) has the keys, the
  open card is taller (0.37.0; user, 2026-11-04: "when I tap the response
  field the card should be taller (no need to show details of the subsequent
  agent, just its title, and no new agent input field"): its own header is
  the lane's top edge, it ends where the next card's header still shows, that
  card shows its header alone (as the card above an open card does), the
  lane ends right under that header with no faded band, the quick replies
  go (`⌃1`–`⌃4` still send them; 0.37.2), and the lane's facts and the one
  row go (0.84.0: the row at once, on the phone, before the Mac hears of the
  field) until you leave the field. With the
  keyboard up the card keeps that height, and its text box gives way first;
  on a very short lane the card's own top scrolls out of it. An image
  pasted on the phone is read from the Mac's clipboard (see **Pasted
  images**), so it needs Universal Clipboard to carry it there.
- **Starting an agent:** tap **＋** in the one row. The keyboard comes up in
  the form's project search, which takes the row's place; the projects show
  above it. Tap a project card (or type, then ⏎ for the first match), then
  the send button in the prompt. The project plus
  also opens the keyboard in the same tap through its transparent editor.
  A tap on the grab bar at the top of the form (or its ×) slides it away; a
  downward swipe does nothing yet (Tern does not pass swipes to blocks).
- **Projects:** one column of project cards, each with its lines; a tap on a
  card's header folds it to the header (see **Folding**).
  A tap on a line opens that agent's card in the card, and the view stays; the
  card's text box keeps the Mac's clamp, and a tap on the open card's header
  closes it back to its line. The
  plus adds a new agent's line (see **View 2**). Its closed editor covers the
  whole icon at each screen size, then grows into the input line. The send
  starts the agent on the Mac. The common start field also works when no
  project exists. A card's last line is its last closed session, 36 px
  high with a 30 px **older** button; a tap on a session's line resumes it on
  the Mac, and its agent shows as a new line in the card.
- **No dock:** the card does what the dock did. A tap opens it in the middle
  of the lane, between the header of the card before it and the header of the
  card after it (see **The open card**), and a tap on the open card's header
  closes it again (the phone has no `esc`); a tap on its text, or a double tap
  on its header, opens the agent's pane in the
  Mac's window, not on the phone (see *The jump*
  in [How it works](#how-it-works)); the ✓ at a needs you card's top right dismisses it,
  and the bar says where it went;
  a working card has × at its top right and, once open, stop in its empty
  reply field (the × also closes an open
  idle card); the arrow at the end of a parked agent's row brings it back, and
  a tap on the omp version pill (on a cold cache) opens its restart.
  While the reply field has the keyboard, a tap on its card only puts the
  keyboard away.
  Sheets have their own buttons, and a tap outside one closes it. A notice
  (for example `busy, try again`) shows at the bottom for a few seconds.
  Settings stay in the header.
- **The open card** is a carousel (user, 2026-11-03: "the active card shows
  fully, centred vertically, with the headers of the surrounding cards top
  and bottom. allows user quick prev/next taps like a carousel"; since 0.52.0
  at every size but the two stacks, see **Motion**): it always has the same
  place and height in its lane, whatever it holds, with the header of the
  card before it at the lane's top edge and the header of the card after it
  at its bottom edge: the phone's lane has no fade, and nothing of the card
  after that shows over the one row (0.85.0). Every other card of the lane
  shows its header alone (its cache line and the title on one line, 50 px
  high on the phone), shrunk and
  faded by its distance, and the lane's tab says the open card's place
  (`needs you 4/6`). A tap on the top
  header opens the previous card and a tap on the bottom one the next, and the
  new open card takes the same place, so a finger that stays put steps
  through the cards; quick taps step too (only a second tap on the same card
  is a double tap). In the idle lane the rows above and below are 36 px. The
  lane's first card has no card before it, so it starts at the lane's top
  edge and takes that room too (0.32.0; the user: "if the first card is active
  there's a blank space under the header"); the next card's header stays in
  its usual place. So a tap past the start lands on the first card's own
  header, which closes it as on any open card (a quick double tap there
  jumps). The last card keeps the room below it empty, so a tap past the end
  lands on the lane, not on its quick replies. The open card's text
  box (a dialog card's one scroller) takes the room that the header, the
  context line, the answer area and the cache line leave, and scrolls; a
  short message leaves room in it, and the answer area stays at the card's
  bottom. A finger that scrolls the text past its end does not move the lane
  (`overscroll-behavior: contain`), so the card keeps its place. The height comes
  from the lane's height, not the window's: on the iPhone Tern's `100vh` is
  about 105 px taller than the roster (measured on a screenshot, 2026-10-31).
  The card takes its place again when it is replaced (its agent left the lane
  and the next card opened), when any card above it comes, goes or moves, and when the
  window resizes (the keyboard going down, the phone turning back, the phone
  coming back from its lock screen): at once and again about 280 ms later
  (only for the last resize, and not after a key or a tap), so the place is
  the last reveal the phone gets after the resize (the phone can coalesce
  frames that come close together). Each render that reveals the open card's
  prompt anchor places the card after it too: the anchor's reveal scrolls the
  lane when the text box cannot scroll that far. With the
  keyboard up the card keeps its own height and the text box is sized to the
  window instead, as on its side.
- **The lane runs to the bottom** of the roster: the 12 px that the lanes
  and Tern's region kept under it go (user, 2026-11-01). The band that stays
  under it is Tern's: the pane's 10 px inset and the iPhone's home bar
  clearance, which a plugin cannot draw into.
- **Dialog cards** show the message the agent asked with, then the question
  with its options as 40 px buttons, in one scroller: a tap answers (or
  checks), and the button sends the checks or the review across the card.
  The own-answer field stays visible; each option's pencil has a transparent
  editor over it. Their first tap opens the keyboard. A dialog the roster
  cannot read in the pane shows its question and options as text and says
  `answer in its pane`; a double tap on the card opens that pane in the Mac's
  window.

**Keyboard rule (2026-11-03):** a user-opened field must receive the tap
itself. Timer focus operations keep keyboard shortcuts working but cannot
open the iPhone keyboard alone. Project plus and option-note pencils use
transparent editors; settings, own answers and the general launcher use visible fields.
Closing or submitting returns focus to `main.app`; deleting the last
character does not close a field. The pattern is proven on the user's iPhone
with Rumen 0.5.2. Agent Radar's own phone check for these changes is pending.

**On its side** (500 px high or less, wider than 520 px: an iPhone in landscape
is about 874 × 402) the roster keeps the phone's touch sizes but uses the width:

- **The one row** at the foot, as in portrait; the find pill takes the
  extra width.
- **One lane at a time** with the whole height and no lane header. Needs-you,
  idle and fleet items sit in two columns; the open card spans both, and the
  working lane keeps one column (a loop pair is two joined cards).
- **The quick replies** in one row; the reply field and the buttons as in
  portrait, and the open card's text box sized to the window's height.

On iOS, `window.luau` registers only the command that opens the roster and the
jump route (`lib/jump.luau`), then returns; it runs only when Agent Radar is in
the phone's Plugins folder (Files app). It does not poll agents, start timers,
export files or run processes. A desktop Tern window serves the roster through
the shared host; without a stored roster the phone shows `loading agents…`. A
desktop window also handles every reply, interrupt, close and jump
the phone asks for.

On 2026-10-30 the user's iPhone showed the 0.14.0 roster, and on 2026-10-31 the
keyboard opened for the reply field. Not proven: touch on every control, the
landscape layout on the iPhone itself, and the 0.16.3 keyboard layout on the
iPhone (the window getting shorter as the keyboard opens). The phone layouts were checked as
the desktop renderer at 390 × 844, with the keyboard as 390 × 464, and on its
side at 874 × 402, 667 × 375 and 956 × 440 (and at 1101, 1100, 641, 640, 521
and 520 px in wave 0), with fixture clicks. In 0.16 a tap, a double tap and a
drag in a card's text box were played as touch events in the sandbox (`tern
ctl touch`), not on the iPhone; in 0.24.2 so were a tap on an open card's
header (it closes), a double tap there (it jumps, and the card stays open) and
a tap on its text (it jumps).

0.31.0, the carousel (Tern 0.9.10 sandbox, `AGENT_RADAR_FIXTURE=1`, desktop
renderer at 390 × 844, taps as `tern ctl touch` events, positions read from
`ctl tree`): in the needs-you lane (busy6, six cards) every step forward and
back, one tap at a time, quick taps 0.12 to 0.25 s apart (three and five at a
time) and taps past either end kept the open card at 67 px from the lane's top
and 491 px high (the lane's 625 px less 2 × 67), the card before it as a 59 px
header from 0 to 59 and the next card's header from 566 to 625; a tap past an
end changed nothing and sent nothing. The same held in the idle lane (38 px,
12 rows), the working lane (a loop pair's head joins its open tail as a 67 px
header) and on a dialog card (its options and context line inside the card);
fleet rows and the projects view's open card keep their own height. The card
stayed in place for four minutes while the fixture re-sorted the lane (Tern
keeps the scroll anchored), after a dismissal of the card before it or of
the open card itself (the next one took its place), after three plugin
reloads (a reload draws the lanes anew, scrolled to the top), after a switch
to the projects view and back, and after a lane tab. A quick second tap on
the next card's header stepped to it; one on a quick reply that slid under
the finger sent nothing and jumped. In those sandboxes Tern did not always
call the block's `resize` hook when the window was resized (a window behind
others); when it did, the open card came back to its place after the
keyboard (390 × 464), on its side (874 × 402) and at Mac sizes, and leaving
the reply field (esc, or a tap on its card) places the card too. Not yet checked
on the iPhone. The CSS uses plain lengths. Before 0.31.0 an open card had only
a cap, so a short card sat at
the top with whole cards under it and a card near the end of the lane
could not reach its place; a quick tap on the next header counted as the
second tap of a double tap and jumped; and each tap sent two reveals (the
card, then its lane's tab), of which Tern applies only the later one when
both arrive together.

0.32.0 (the same sandbox, four test agents with a scripted harness): the
lane's first open card starts at the lane's top edge with the next card's
header above the fade, in the needs-you (busy6: top 0, 507 px of a 574 px
lane), working and idle lanes (idle: top 0, 536 px), and in a lane of one
card; stepping through every card and back, one tap at a time and in quick
taps, kept that place with no message sent. The open dialog card holds the
message, the question and the options in one scroller (`.ar-card-scroll`,
the only scroller inside the card): a wheel or a finger drag of 400 to
600 px inside it scrolled the options into view while the card stayed at
67 px; an option answered (`question 2 of 2` followed), and the own-answer
field and an option's note field took the focus. On the Mac the scroller is
at most 440 px; at 874 × 402 and 390 × 464 it is the window's height less
300 px (102 and 164 px). The search: a simulated tap on the icon focused the
field (also after a close), typing filtered the lanes and projects and the
pill counts (`ledger`: 1, 0, 1, 1 in baseline), backspace to empty kept the
field open, esc and × cleared it, ⏎ kept the filter with the icon lit, `/`
opened it, a reply draft survived a switch to search and back, and the icon
sat where C1 puts it at 390 × 844, 1280 × 860, 760 × 900, 874 × 402 and
390 × 464. Not proven: the iPhone's own keyboard and scrolling. That release
cleared the query on reload; 0.70.2 keeps it.

0.35.0, `not drawn` (Tern 0.9.10 sandbox, 2026-11-04): with a real omp
18.16.0 whose surface the test closed (see [Limits](#limits)), the roster
marked it `not drawn` in the needs-you lane 34 s after the close, its card's
restart sheet named it, and the restart ran omp again in the same pane on
the same session, drawn (its composer and transcript back) and out of the
queue; quitting omp and closing its pane marked nothing. Three test agents
then ran the `undrawn` fixture: on the Mac (1280 × 860, light, 760 × 900) the
cards read `◌ not drawn`, the open card's note and 85 × 28 px **restart** sat
inside the card with no reply field or quick replies, the dock said `r restart
it`, `r` and the button opened the sheet (`it is working: its turn stops` for
TOUCH only), and a confirmed restart moved TOUCH to idle and kept SHIP's
finished turn (`done`, its reply field back); on the phone (390 × 844) the
button was 40 px high and clear of the fade, finger taps restarted TOUCH, and
the carousel kept every open card at 220 px, 440 px high; in the projects
view the lines read `not drawn` and a line opened in place had the restart;
a dismissed TOUCH went to working with `restart it (Tern stopped drawing it)`
in its menu; `r` on another card opened the older omp review; the baseline
and busy6 scenarios showed no `not drawn`. On a phone on its side an open
card is taller than the 200 px lane, as other open cards are, and the lane
scrolls to its button. Not proven: the user's Tern and the iPhone.

0.36.0, agents in the background (Tern 0.9.10 sandbox, 2026-11-04): a second
window ran a real omp 18.16.0 (one turn, so its session file existed) and
quit. 7 to 11 s later the first window's roster listed it in the fleet lane's
background part, and the other-window note dropped window 2 at the same time
(before, a closed window's summary stayed a minute). **Bring here** closed
its pane in window 2 (with no session left there, `tern ls --window 2` said no
window has that key) and omp resumed the same session file in a new tab of
the first window, listed as idle; **close** ended another such omp (its
process gone) and its pane. A relaunch of the app with no window open
reopened both windows (`""` and `2`) with the omp still running. Two test
agents then ran the `background` fixture: on the Mac (1280 × 860 dark and
light, 760 × 900, 1728 × 1050) the rows were one line, 32 px high, the head
read `window 2 is closed`, the fleet count and its facts took the rows in,
esc, the cancel button and a tap on the row behaved as the sheets say, a
confirmed bring left LEDGER and brought PILOT into the idle lane within 7 s,
a confirmed close removed LEDGER, `/ledger` kept only LEDGER, `j` in
the fleet lane never landed on a background row, and the baseline, busy6 and
empty scenarios showed no background part; on the phone (390 × 844, light,
874 × 402, 390 × 464) the rows were 36 px high with both icons inside the
lane, finger taps opened and confirmed both sheets, and the projects view
and the other lanes were unchanged. Not proven: the user's Tern (its daemon
kept no closed window that day) and the iPhone.

0.37.0, pasted images, the taller reply card and one accented card (Tern
0.9.11 sandbox, `AGENT_RADAR_FIXTURE=1`, 2026-11-04): `⌘V` with a PNG on
the sandbox's clipboard (`ctl clipboard flavor public.png`) put
`@/tmp/agent-radar/…png` in an idle card's reply field, the file held the
PNG, and a 64 px thumbnail with its × showed under the field; the same
worked in the new-agent prompt (1280 × 860) and the former project input
(replaced by the common composer in 0.61.0). A copied file (`ctl clipboard file`) became a mention of its own path,
a text paste stayed text, a paste with no image said `the clipboard holds no
image`, and the × took only its own mention out and kept the field active.
At 390 × 844 a tap on the reply field put the card's header at the lane's
top edge, the card ended where the next card's header showed alone (idle:
the next row), and the start-an-agent field went; at 390 × 464 the card kept
that height, its text box went down to one line, and the field and send
stayed in view (the card's header scrolled out of it there).
On the Mac (1280 × 860) the tap moved nothing when the card fitted. Two
accented cards: with LEDGER open, folding its project card in the projects
view and going back left SHIP selected and LEDGER open in the needs-you lane
(0.36.0); now the open card takes its lane's cursor, and only LEDGER is
accented. Not proven: the iPhone (a paste there, Universal Clipboard, the
keyboard's own height), and the other way to the same state (a card opened
in the projects view whose lane's cursor moves on), read from the code.

0.40.0, several windows (Tern 0.9.10 sandbox, 2026-11-04). With the real
plugin and two real windows (the second window is the app binary on the same
sandbox daemon, `--control control2.sock`; window 2 ran a real haiku omp, the
roster block was in window 1): the setting off showed no agent in window 1's
roster and left the note for window 2; on, window 2's omp showed within
8 s in window 1's idle lane with `w2`. From window 1's roster: a reply
(`Reply with the word GAMMA only.`) reached the omp (it answered `GAMMA`), the
card moved to needs-you with the answer in full and `sent`; the check
dismissed it (the ack came under `roster_ack_v2:7:2`); a long essay prompt put
it to work, and the stop icon with its sheet ended the turn (`working` false 6 s
later); Enter jumped (window 2 had a second tab open, and its active tab moved
from the shell to the omp's); `X` with its sheet closed the omp's pane in
window 2. A local omp in window 1 listed beside a remote one, tagged only the
remote. The setting off again removed both `roster_winlist_v2` keys and
brought the note back. Quitting window 2 (its omp ran on) took its agent out of
the list between 10 and 15 s later and into the fleet lane's background part. A
sandbox run found that a send or an answer made by `Reply.action` carried no
window (only the other records did), so window 1 refused it with `the agent
changed`; every record that names a pane gets its window when it joins the
outbox now. The fixture (`scenario windows`, 1280 × 860) with the setting on
counted needs 4, working 4, idle 13 and fleet 3 against needs 2, working 3,
idle 12 and fleet 3 off; the queue read LEDGER-2, DOCS, LEDGER, SHIP. The
fixture has no second window, so a reply to a fixture agent of window 2
failed 15.9 s after the send with `not sent: window 2 does not answer`, a
dismiss showed `not done: window 2 does not answer` in the dock at 16.2 s, and
a jump toasted `Stub agent`. The status line kept this window's own counts
(`2 needs you · 3 working · 12 idle` while the roster counted 4, 4 and 13).
Not proven: the user's Tern and the iPhone, a roster in a window
other than the first, two rosters at once, an agent listed by two windows, and
more than two windows. Once, a plugin sync made window 2's window half fail
its load budget (`load exceeded 500 ms`), which paused it for five seconds
and left it unloaded until the next sync; the second sync loaded both.

0.37.4, the other-window note (Tern 0.9.10 sandbox, `AGENT_RADAR_FIXTURE=1`,
2026-11-04): in `otherwindow` (window 2 with one agent that needs you and the
bar, window 3 with one idle agent) the note at 1280 × 860 read `window 2: 1
needs you · open the roster there` and `the bar follows window 2`, and had no
line for window 3; in `baseline` there was no note. The user's own daemon
(2026-11-04): windows 2 and 3 each held one idle omp, each window half wrote
a summary with `needs 0` every few seconds (`roster_win_v2:<key>` in
`kv.json`), and only the main window had a roster block, so before 0.37.4 the
note said `nothing needs you` for both for as long as they were open.

0.39.2, the stack on by default and fleet as tall as its content (Tern 0.9.11
sandbox, `AGENT_RADAR_FIXTURE=1`, 2026-11-04, lane rects from `ctl tree`): with
no stored setting the lanes were `is-stacked`. At 1728 × 1050 `busy3` (one
care card and one parked row) gave fleet 203 px and idle 592 px of the 806 px
column; `baseline` (two care cards and three rows) gave fleet its whole
content, 391 px, and `quiet` at 1100 × 860 and 760 × 900 capped fleet at half
the column (308 and 328 px), its body scrolling. Before the change the column
split 3 : 2 at any content (idle 477, fleet 318 px at 1728 × 1050), and a
first try without a content basis on the fleet body shrank fleet to its
header (68 px). At 640 × 900, 390 × 844 and 874 × 402 the fleet tab filled
the roster. With the setting turned off in the sheet, 1728 × 1050 gave four
columns again, fleet full height. Not proven: the iPhone and the user's Tern.

0.38.0, lanes that hide when empty, the stack setting and the breakpoints
(Tern 0.9.11 sandbox, `AGENT_RADAR_FIXTURE=1`, 2026-11-04, lane rects read
from `ctl tree`): the `baseline`, `lean`, `pair`, `quiet` and `calm`
scenarios, with the stack setting off and on, at 1728 × 1050, 1440 × 900,
1280 × 860, 1279 × 860, 1200 × 860, 1101 × 860, 1100 × 860, 1000 × 860,
900 × 860, 760 × 900, 641 × 900, 640 × 900, 390 × 844, 874 × 402 and a short
1200 × 480. Before the change, 1101 × 860 gave four columns with each
narrow lane 225 px wide: working titles took three lines and the context
card one word a line. Now 1101 to 1279 px gives the baseline three columns
(needs you 439, working 292, idle above fleet 292 px at 1101 × 860), and
1280 px four columns of 398, 265, 265 and 265 px. `lean` dropped the fleet
column at every column width (needs you, working and idle 708, 472 and 472 px
at 1728 × 1050); `pair` gave two columns of equal width from 641 to 1100 px;
`quiet` kept the 220 px all-clear panel beside idle above fleet at 1100 and
760 px. With the setting on, 1728 × 1050 gave needs you, working and idle
above fleet (708, 472 and 472 px). On the phone (390 × 844 and 874 × 402) the
idle tab of `pair` still showed the idle lane (`no idle agents`). In `pair`
at 1728 × 1050 with the cursor left in the gone idle lane, no lane header was
marked, `j` opened nothing and `h` moved to working. Not proven: the iPhone,
the user's Tern, and a split pane (the media queries read the window).

0.39.0, project layer chips (sandbox, 2026-11-04): git facts in the header
and a rumen line below it follow the layout the user picked from four
prototypes. The default branch and empty rumen line stay out, P0 comes
first, changes warn when no agent works in the project, and narrow headers
cut the branch with an ellipsis first. The repos card shows recent repos
without a card, with older repos behind `N more`. The plus now opens the
common composer (0.61.0). The reader never fetches and shows no behind count.
On the user's Mac, reading 22 repos plus rumen took about 5.5 s; git for two
folders took 0.13 s. Not proven: touch and text entry on a real iPhone.

0.41.0, the forge chip (sandbox, 2026-11-04): with the fixture's sources
(`AGENT_RADAR_FIXTURE_HAVE`, default `rumen,forge`) the bar showed git,
rumen, forge and repos, and each card's line read `P0 1 P1 4 23 open` then
`2 PRs 3 issues`; kiln-tools, with no rumen project, showed `1 PR 2 issues`
alone. With `AGENT_RADAR_FIXTURE_HAVE=forge` the rumen chip was gone and the
lines held PRs and issues only, at 1280 × 860 light and at 390 × 844.
`AGENT_RADAR_LAYERS=real` took the chips from `layers.sh have` on the user's
Mac. `tools/layers.sh 0 0 1 0` on real folders read GitHub through `gh`,
forge-app and a private site through the Forgejo token, and orbit-maps (no origin)
through rumen; with the token file moved away, forge-app fell back to rumen with
the same counts. Not proven: the counts on a real card in the user's Tern.

0.43.0, the git block (Tern 0.9.11 sandbox, `AGENT_RADAR_FIXTURE=1`,
`AGENT_RADAR_LAYERS=real`, 2026-11-04): a tap on the raycast-tabmux line of
the repos card opened Tern's git block for it as a new tab, focused; with the
roster's tab shown again, the same tap brought that block forward and opened
no second tab. A tap on the first repo line's git facts opened rumen's. The
open working card's corner held the branch icon, stop and ×; `g` on it
recorded the fixture's git call beside its pane (9003). A throwaway plugin
(same day) proved `cx.git:open(path, { how = "beside" })` returns the new
pane. Not proven: a real agent's block beside its real pane, and the phone.

0.49.0, glide (Tern 0.9.12 fixture sandbox, 2026-11-05): frame captures
showed the open card leaving needs you for working and returning from
working to needs you. A quick reply also started the fixture agent working
and triggered glide through the normal send path.
Checked at 1280 × 860 in dark and light, 760 × 900,
390 × 844 and 874 × 402. The last needs-you card kept its lane wide until
its exit ended, then the all-clear panel took its place. Dismiss used only
its existing exit; a closed card and the projects view added no glide.
The reduced-motion rules also ran with their media condition forced on in
the sandbox copy: the outgoing card stayed still and the successor appeared
without a transform. This checks the rules, not the OS preference signal.
Not checked on an iPhone or against a real agent. The prototype controls,
variant setting, linger and follow do not ship.

0.48.1, subagents of every kind (Tern 0.9.11 sandbox, 2026-11-05): a real
omp 18.16 (haiku) ran `/tan run bash \`sleep 45\` then reply ok`; its idle
card listed `tan bcac` tagged `background`, running with `sleep 45`, and
dropped it once the tan agent's turn ended. The user's session folders showed
the same `<name>.jsonl`/`<name>.md` pair for agents an eval cell started
(22 of 400 recent subagent files had no `task` call naming them) and
`<parent>/<parent>.<child>.jsonl` for nested ones; those two kinds were
checked with tests on the folder listing, not live.

0.48.0, working cards (Tern 0.9.11 sandbox, 2026-11-05): with a real omp
18.16 (haiku) told to say a sentence, run `ls /no/such/dir`, write a
two-phase to-do list and `sleep 40`, the open card showed its sentence under
`now`, the phase at work with its two to-dos and the later phase as one
line, and the tool calls newest first with `ls /no/such/dir` red and
`failed`; the `status?` chip put the steer in omp's queue (its row pinned
over the field, `next step`). Told to run a `task` subagent `Napper`, the
card listed it running with its last tool (`sleep 60`). With the fixture
at 390 x 844 and 1280 x 860 the chips and the field sat at the card's
bottom, a tap on a failed line showed the whole command, and a steer chip
edited in the settings sheet was stored as `steers`. The cause of the empty
body on the user's iPhone (to-dos and tool calls missing on an open working
card) was read from tern.log: the first read of a long transcript took more
than a hook's 50 ms ("await exceeded 50 ms"), Tern killed the callback and
the memory stayed empty; the host now folds a read in slices of 20 ms. Not
checked: the iPhone, and a subagent's done row (the test turn ended as its
subagent did, and a finished turn shows no subagents).

0.47.2, the line before a tapped card (Tern 0.9.11 sandbox,
`AGENT_RADAR_FIXTURE=1`, 2026-11-05): at 390 x 844 a tap on atlas-docs'
second line put the header at the view's top, its first line under it and
the open card after that. Not checked: the iPhone.

0.47.1, the sticky project header (Tern 0.9.11 sandbox,
`AGENT_RADAR_FIXTURE=1`, 2026-11-05): at 390 x 844 a tap on the second line
of a project scrolled its open card to 44 px under the view's top with the
header stuck above it; a tap on a project's plus focused the field (the
closed editor, not the header's plus, is under the finger) and put it right
under the header; at 874 x 402 the card landed under its header, and the
next column's header stuck too; the band was opaque in the dark and the
light theme. Not checked: the iPhone, and a plus tapped on a header stuck
low in a long card (it opens the line without the keyboard).

0.47.0, motion (Tern 0.9.11 sandbox, 2026-11-04). Frames 0.1-0.25 s apart,
with `ctl tree` rects: at 390 x 844 with the fixture, a quick reply's chip
pulsed for 1.75 s and flashed at `sent` with no line and no arrow; a
dismissed card moved 26 -> 52 px right and faded, took no room at 0.27 s
and the card below moved up once (2 px more as the list moved it on), and
the idle count popped 12 -> 13 in the accent colour; a pasted path's tile
grew from 113 x 61 to 122 x 66. With a real haiku omp at 1280 x 860, a
steer's pinned row and a `/btw` box came in 7-8 px low and settled,
`answering…` carried its breathing class, and the finished story's card
came into the needs-you lane marked arrived; a probe that marked a card
arrived on a view switch showed its accent border and tint for the run and
gone after it. Probes on the way: height, max-height and box-shadow do not
animate in Tern's engine (they step or do not draw). Not proven: the
iPhone.

0.45.2, the git block hidden on the phone (Tern 0.9.11 sandbox,
`AGENT_RADAR_FIXTURE=1`, `AGENT_RADAR_LAYERS=real`, 2026-11-04): at 390 × 844
an open needs-you card's corner held only its check, and `ctl touch` taps on a
repo line's name and on its git facts opened no tab, while a tap on its plus
opened the former project input (replaced in 0.61.0). At 1280 × 860 the same touch on a repo line
opened its git block as a tab, and an open working card showed the branch
icon, stop and ×.

0.27.0 (Tern 0.9.9 sandbox, `AGENT_RADAR_FIXTURE=1`, desktop renderer): a
right-click (`ctl click SEL right`) opens each menu, and the menu's entries
are `.pop button.mi` in the DOM. Proven by clicking an entry: copy the last
message put the whole message on the clipboard and the dock said `message
copied`; copy the resume command on a past line put
`cd -- /work/ledger-app && omp --resume <file>` on it; dismiss all that need
you on a project card (fixture patched for the run so two needs-you agents
shared a project) moved both agents out of the needs-you lane; open a terminal
here, with the window half's fixture verb pointed at a real folder for the run
(the fixture's folders do not exist), opened a new active tab whose focused
pane had that folder as its cwd, so the focus moves to it. Not proven: the
real (not fixture) `terminal` verb with the fixture's own folders, `message
copied (shortened)` (read from the code, not run), a right-click or a switch
tap on the iPhone (it follows the Mac's Tern, which runs the block; touch was
not played), the menu in Tern's light theme, and a refused settings write
(when `make_action` refuses, the switch Tern flipped stays flipped until the
next change of the setting: no case was seen). A right-click on the unknown
project's header opened only Tern's own pane menu.

0.28.0 (Tern 0.9.9 sandbox, real haiku omps, not the fixture): an omp parked
by window "" and listed in the fleet lane of a roster in a second window
(`--control control2.sock`) got the same three refusals as the user's live panes
(`move`, `unpark`, `arrange`) on `b`, and the notice `not done: out of reach ·
X closes it` fit the dock at 1280 px. `X`, then the sheet's close agent,
closed it there (the first `tern close` try failed in window 2's sessions,
the `--window ""` try worked): `tern ls` lost the pane, omp's process ended,
kv `parked` became empty and the row left the lane. A second omp parked in
window "" closed from its own roster through the row's right-click menu, on
the first try. Not run: a `tern close` that fails (its toast), and the phone.
`tools/shots.sh` never confirms a real restart or send.

0.29.0 (Tern 0.9.9, omp 18.15.0): notes on a dialog's options. In a sandbox
roster with a real haiku omp in a background tab, the pencil on Coffee, the
note typed in the card and a tap on Coffee gave omp's result `selectedOptions:
["Coffee"], note: "with oat milk", noteOption: "Coffee"`; on a multi-select
question, Cheese checked, the pencil on Olives (which checked it on the card)
and **submit** gave `["Cheese", "Olives"]` with the note on Olives. A tap that
landed on another option dropped the note, as omp does. The fixture's dock
follows the same steps for the shots (`dialog-note`). Not run: the phone.

## Credits

Ideas borrowed from other projects.

- The cache model, the sourced lifetimes and the rules that go with them (a
  measured lifetime beats a documented one; when unsure take the shorter; nothing
  is shown before it is known; red is the last quarter of the lifetime; a
  compaction or a model switch drops the cache) come from
  [Collie](https://github.com/AltanS/collie) and its ancestor
  [herdr-cache-alert](https://github.com/AltanS/herdr-cache-alert), both MIT,
  by Altan Sarisin. The provider rules in `cache.luau` carry Collie's values,
  quotes and reading dates. The idea that an agent that finished and was not seen
  is "done" and one that needs a real answer is "blocked" is herdr's.
- The claim that makes one window notify comes from
  [tern-chime](https://github.com/H4vC/tern-chime), which claims each chime in
  `tern.kv` so that one window plays it. Agent Radar keys its claim on the
  transition instead of a time window.
- The jump to the next agent that needs you, and the "All agents clear" toast
  when nothing does, follow the attention jump of
  [workspaces-sidebar](https://github.com/rezhajulio/workspaces-sidebar) (its
  "All tasks clear").
- Reading omp's context meter from its composer, and the 50% and 85% steps of
  its warning and error colors, come from
  [omp Tiles](https://github.com/MrsKugla/omp-tiles-plugin).
- Writing a state file atomically and triggering SketchyBar only on a change
  follows the retired SketchyBar Bridge plugin; its agent snapshot and popup are
  gone, folded into the one item above.

No code was copied from these projects, except the provider rule values and
their quotes, which are data.
