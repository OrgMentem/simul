# The roster and its agents view

The roster has two views. Press `1` for **Agents** or `2` for **Projects**.
The tabs also show the agent and project counts. On a wide window, the
top bar holds the view tabs, **Find** (`/`), **New agent** (`n`), and
**Settings** (`,`). Projects also shows its layer controls there.
Below the top bar, Simul shows a note for each other Tern window with an agent that needs you.
An open window's line says `Window 2: 1 needs you · open the roster there`.
A closed window's line says
`Window 2 is closed: 1 needs you · find its agents`; a tap searches `window:2`.
`The bar follows window 2` names the window that holds the export.
A window with nothing that needs you has no line.
The note goes when **List the agents of every Tern window** includes those
agents in the roster. The dock at the bottom shows only the keys that work right
now, `? keys` always among them, and a notice while one lasts; it does not
name the selected agent (its card does). Every chip does what its key does.
A touch screen has no dock (see
[Phone](phone.md)).
On a screen 640 px wide or less, or 500 px high or less (the phone), the
note goes and the controls move to the [phone's bottom bar](phone.md).

## Search

Use **Find** (`/`) to filter either view. See
[Find and resume sessions](find-sessions.md) for matching rules and results.

### Find closed sessions

Use the history control next to × to add closed omp sessions to your results.
See [Find closed sessions](find-sessions.md#find-closed-sessions).

## View 1, agents

Three lanes: needs you, working and idle (0.133.0; user, 2026-11-16:
"I think Fleet is not actually a good lane").
Every listed agent is in exactly one lane.
Without a search filter, the lane counts add up to the number of agents
that the window setting includes.
Each lane header shows its count and name as text that lines up with the
cards, without a band. The cursor lane's name is in the accent colour.
A click moves the cursor to that lane.
The active card (the cursor card of that lane) has a 2 px accent ring on
all four sides over its own fill; every other open card has a neutral
edge, and a project line with the cursor has the same ring inside it. The
**Active card** setting's Spotlight instead fades every other card (0.86.0).
A click (or a
tap) on a card opens it and scrolls its top to the top of its lane (on the
phone, into the middle of the lane, between the header of the card before
it and the header of the card after it; see [Phone](phone.md)). A click
on the open card's header closes it again, as `esc` does (user, 2026-11-02:
"make tapping an agent card header collapse the card"); a click on its text
jumps to the agent, and so do `⏎` and a double click on a card (an open
card stays open; a quick second tap that lands on another card opens that
card instead, so quick taps step through the cards).
A parked agent opens with its identity, location, **Bring back** and **Close**.
The ✓ at the top right of a needs you card dismisses it (as `d` does):
the agent leaves the queue until its state changes, and its pane stays open.
It moves to idle, including when parked, where a check before its age marks
it. The dock (the bar on a phone) says `moved to idle until it changes`.
The × at the top right of an open card closes the agent (as `x` does). A
working agent's close goes through the close sheet (its turn stops with
it). Any other card leaves its lane at once, and the next card in that lane
opens (the one above when it was the last); the cards around it close up, so
a tap above or below still reaches them. **Undo** waits in the one row, before
＋, for 6 s; the close goes when the 6 s end. On the Mac it is a pill with the
closed card's title over a line that drains. On the phone it takes the room
the row has: a `↶ Undo` pill in the gap between find and ＋ when the gap is
72 px or wider, else a round button whose ring runs out; with a gap under
44 px (find holds a search, a wide lane toggle such as `Needs 2/2`, a narrow
screen) that round button stands in ＋'s place until the 6 s end (0.164.2).
Undo (the button, `u`, or ⌘Z) sends
nothing and opens the card again. Closes in a row share one clock, which each
close and undo start again, so you can close five and take back five, newest
first (0.97.0); the Undo shows how many wait from two. The branch icon first in an open card's top right corner
(as `g` does, also on a selected card that is not open; 0.43.0) shows the
agent's folder in Tern's git block, to review what it changed: see
[The git block](git-block.md). The arrow at the end of a parked agent's row brings it back
(as `b` does).

| Lane | Holds |
| --- | --- |
| needs you | The queue, in queue order: agents that wait for input and finished turns not yet answered or dismissed. The head is selected and open when the view opens. Parked agents that wait or finish a turn also count here. |
| working | Working agents, with the current step and progress. A crew member is drawn in its crew card, in whichever lane the crew is. |
| idle | Idle agents in two tiers with no caption rows (0.82.0): **warm** (snoozed cards, as their full needs-you cards, and idle cards whose prompt cache is warm, which get the cache line; the soonest to go cold first), then **cold** (one-line rows: mark and title, newest first; a check marks an agent you dismissed). No card carries a tier tag (0.106.0): the cache line marks a warm card. `j`/`k` and a tap above or below the open card step through every card; `J`/`K` jump between the tiers. Its rail always shows, with a gap between the tiers. A warm card's pip is orange, past its wake time red, and the lane's count turns red. The Mac header says the open card's tier: `2 of 6 · idle`. |

Parked agents stay in their activity lane as rows with **Bring back**.
Exited agents leave the lanes; their sessions remain in the project card's
history and the session explorer.
Closed-window agents appear as rows in their activity lane when
`all_windows` is on or a search finds them.
They count in the lane headers, roster tab title and Agents tab when the
setting is on. See [Agents in closed windows](agents.md#agents-in-closed-windows)
for their needs-you rule, **Mark as done**, **Bring here** and **Close**.

With nothing in needs you, the lane shrinks to a small `All clear` panel,
with `Nothing waits on you` below it, and the other lanes take its width.
A working or idle lane with nothing in it takes no column, so the lanes
that hold something share its width. With a search filter,
each empty lane says the filter hides its cards. If the search hides every
agent and no History results show, the view says `No matching agents` and
explains how to change the search. With no agent or History result at all
it says `No agents running`, with a separate explanation pointing to the
start-an-agent control.

## What a card shows

Its colours come from Tern's theme, in light and dark:
the theme's warning colour means needs you, and only that; its accent marks
working and the selected card.
- *The header* (0.53.0; user, 2026-11-05, after the layout prototype:
  "A - mark. but no "working" pill - that's already expressed by the
  column"): the project's [mark](projects-view.md#the-projects-page) leads
  the title, after a working card's spinner. Its tooltip shows the project name.
  A needs you card's reason, set by the first signal that
  applies (see [Why an agent needs you](../concepts/needs-you.md)), is a
  badge on the mark's top right corner: the reason's icon in its tone, with
  the whole label, the age and `by rules` in its tooltip (0.159.0; user,
  2026-11-18, design F of the kind-edge prototype: the title gets the whole
  row). A card with no project keeps the badge in the row. When the card
  has a need sentence, the icon and label (with open to-dos as `4/6`, so
  `asks · 4/6`) lead it in the reason's tone; a card with none (a dialog,
  done, finished, unsure, failed) has the badge alone. Then the age as small
  text (`3m`). A working card has no reason (its lane says working): mark,
  title and age. The title takes at most two lines (the open card wraps in
  full).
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
  the bar markers (see [The prompt cache](../concepts/prompt-cache.md)). Since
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

  *Back where you left it* (0.178.0; 0.180.0 keeps more): when you come
  back to an omp agent's needs-you or idle card with a long reply, which
  opens at its top, it opens where you left its text. Simul keeps the
  places of the cards you left most recently, newest first, until their
  replies hold 32 KB of text; the newest one stays whatever its size. A
  short reply still opens at its end. When the agent replied since, or the
  card moved to another lane, the card opens as above. A working card
  follows its stream instead, and a dialog, a crew or a parked agent opens
  as above. The places go with a filter that hides the card, the projects
  view, a project page and a reload
  ([Limits](../reference/limits.md#display-and-alerts)).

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

  Screenshots: [wide dark](../assets/screenshots/stream-wide-dark.png),
  [wide light](../assets/screenshots/stream-wide-light.png), [phone](../assets/screenshots/stream-phone.png).
  Regenerate them with `bash tools/shots.sh stream`.
- *Quick actions* (0.91.0; user, after the quick prototype: "card a,
  settings p"): one list of actions in the settings, each with a button
  text, what it sends, and the states it shows in. A card shows the actions
  whose states hold now, in list order, in one row that scrolls sideways
  (wheel, trackpad or finger), so their number has no limit. `⌃1`–`⌃4`
  send the first four buttons of a card that is not working.

  | State | Holds when |
  | --- | --- |
  | asks | idle, and the classifier found an ask: a decision, a question or a sign-in, required or not (or it was unsure) |
  | choice | idle, and the turn's one ask is a pick between the options the agent names |
  | offers | idle, and the classifier found requests but no ask (only steps or waits), or the phrase rules say it offers |
  | failed | idle, and the turn failed |
  | stuck | idle, and a to-do is blocked |
  | long reply | idle, and the final message has 560 or more characters (the feed's whole length, else the card's message) |
  | context 60%+ | idle or working, at 60 % context or more |
  | working | the agent works |
  | any turn | the agent is idle |

  The defaults are **yes** (`yes`), **no**, **you decide** and
  **advise me** (choice), **keep going**
  (offers), **continue** (`.`, any turn), **retry** (`/retry`), **work
  through it** (stuck, failed), **simplify** (a `/btw` for a low-context
  reader; long reply, asks), **recap** (any turn, working), **hand off**
  (`/handoff`, context 60%+), **status**, **wrap up** and **then test**
  (working). Several prompts follow Anthropic's "Prompting Claude Fable 5.2".
  An action sends its text as written, so **yes** sends `yes` (0.91.1;
  the user: "have yes quick reply always just be \"yes\"").
  A chip on a button's corner says what is special about the send: `btw`
  (omp answers it beside the turn), another command's name unless the
  label names it, `steer` (text to a working agent), or a clock (it waits
  for the turn's end: a compaction such as `/compact remote`,
  or text set to go **After its turn**, which goes to omp's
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
  the window at the right (`41%`, `1M`). Since 0.151.0 both colour steps come
  from that session's omp settings (`contextIndicators.warningPercent`,
  `warningTokens`, `purplePercent`, `purpleTokens`, `errorPercent` and
  `errorTokens`), resolved by omp for its current model window. Simul holds
  no separate defaults. An older omp without resolved steps keeps a neutral
  line; update omp to enable the configured colours. The line exists for omp
  only; any other agent's open card has a plain rule there.
  Since 0.132.0 the line floats over the
  foot of the text on a short band that fades from clear to the card's
  colour, so the text runs down to it, and the quick replies sit right under
  it; the text also runs up to the header and fades under it (user,
  2026-11-16: "reclaim vertical space").
  Since 0.143.0 the session's model stands before the window; since
  0.147.0 its omp role names it (`slow · 1M`), and the model shows only when
  no role names it (`gpt-6.1-terra · 1M`); nothing for an omp whose feed is
  older. Since 0.150.1 that text stays at the right while it fits clear of
  the percentage, then moves to the left. The rendered text and card width
  decide, not a fixed percentage. Text that fits neither side uses … in the
  larger space. It shows at every level. A cold-cache note
  (`cold 410K`) takes the right end in its place.
- *The context mark* (0.133.0) is a red percentage at the end of a closed
  card's line when context reaches that omp's error step (`88%`). Open the
  card to hand off. An older omp without resolved steps has no mark.
  It adds no separate card or row.
  Fixture examples: [custom warning](../assets/screenshots/context-warning-phone.png),
  [custom error](../assets/screenshots/context-error-phone.png) and
  [older omp](../assets/screenshots/context-legacy-phone.png).
  Regenerate them with `bash tools/shots.sh context`.
- *The ↳ mark* names the parent of a closed card, or the agent that started
  its working turn, when no crew card already shows that link.
  A tap opens that agent's card. It uses the widget's short name:
  an uppercase title tag, or the title without its icon, clipped to 14 characters.
  A lowercase prefix stays part of the title: `note: fix the…`, not `note`.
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
unavailable · open the pane`.

A code block in agent text (a closed fence, also one under a list item)
has a head with its language and icon buttons, shown at all times, also
on the phone (0.185.0):

- **copy** copies the code; the glyph turns into a check for a moment.
- **run** (a `bash`, `sh`, `shell`, `zsh`, `fish` or `ksh` block only)
  opens a terminal tab in the agent's folder and types two things at the
  shell's prompt: the shell's own `cd` to that folder, and the code as one
  group that runs only when the `cd` worked. The shell reads the whole
  group before it runs any of it. The new tab takes the focus. While the
  window has not yet acted, the glyph breathes and takes no tap, so one tap
  runs the code once. Run needs zsh, bash or fish as your shell: with
  another shell the tab opens in the folder with nothing typed, and a toast
  says to copy the code instead.

Some blocks keep Tern's own look, with no buttons, so half a command never
copies or runs. Where Simul cannot be sure how Tern draws a fence, it stops
there and keeps the rest of the text Markdown:

- A fence that never closes (a text omp is still writing, or an outer
  fence that holds examples).
- A fence that opens on a list marker's line (`- ```sh`) or more than three
  spaces deep, or one whose closing line is shallower than its opener.
- Every block of a text Simul knows is cut: a message past 64 KiB, an
  earlier reply that lost its start, a btw answer that is not complete.
- The blocks of a folded earlier reply or folded prompt, until you open it.

A shell block with a tab or another control character, a backslash at its
end, a folder that holds a backslash, or too long for the roster's outbox
(about 7 KiB as JSON, with its folder) has copy only.

![A bash block in an open card with copy and run icons](../assets/screenshots/code-block.png)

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

## Pasted images

(0.37.0; user, 2026-11-04: "I'd like to be able to paste
images into the response and new agent fields, including iOS"). `⌘V` with an
image on the clipboard, in the reply field (or a dialog's own answer) or the
new-agent message, saves the image to
`/tmp/simul/<month><day>-<time>-<n>.png` (`.jpg` for a JPEG) and puts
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
