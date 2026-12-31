# The Agents view

The **Agents** view groups agents by what they need from you. Each card shows
why an agent waits, what it is doing or what it last said. With omp, an open
card can also show the work as it happens. Acting on a card does not always
mean acting on its pane: you can dismiss an agent without closing it.

On the phone, use the [lane toggle](phone.md#use-the-bottom-bar). The
[first-run tour](#the-first-run-tour) takes plain keys. After it ends,
`1` opens **Agents** and `2` opens [**Arena › Projects**](projects-view.md).
Press `3` for [**Kit**](kit.md) or `/` for [**Find**](find-sessions.md).

## Read the lanes

Each lane counts cards. A [crew](crews.md) shares one card, but its working
members can add to the **Working** count.

- **Needs you** includes agents that need input or have a finished turn you
  have not answered or dismissed. For **not drawn**, see
  [Troubleshooting](../reference/troubleshooting.md#the-pane-is-blank-but-omp-still-runs).
  For **interrupted**, see
  [A restart interrupted an agent](../reference/troubleshooting.md#a-restart-interrupted-an-agent).
- **Working** includes agents at work and some that wait for another agent.
- **Idle** includes agents with no active turn or request for you, and cards
  you dismiss or snooze. `J` and `K` move between Idle tiers.

[How the queue is ordered](../decides/queue.md#which-lane) gives the placement
and order rules. See the [card menu](../reference/menus.md#change-an-agents-state)
for **Snooze** and **Wake: back to needs you**.

With no agent, **Needs you** offers **New agent**. If sessions closed in the
last 24 hours, **Resume a closed session** opens them in **Idle**. On the
phone, an empty **Needs you** also shows how many agents are idle, and a tap
goes to them.

## Open a card

An open card can show the reply, with omp's prompt above it. You can expand
a shortened prompt. The copy button beside the time under the prompt copies
it as its sender wrote it; under your answers to a question, it copies them.
See [Known limits](../reference/limits.md#display-and-alerts)
for when Simul remembers your place, and [Reply to an agent](replying.md)
for delivery choices, quick replies and pastes.

Press `⏎` to jump to the pane. Use the pane when
the card says **The rest is in the pane**, **Message unavailable · open the pane**
or **Whole message unavailable · open the pane**.
For phone gestures, see [Phone](phone.md#browse-and-open-cards).

The open card stays with its agent when the agent moves to another lane by
itself. For example, a message from another agent can start its next turn
while you read. The card then moves with the agent and stays open.
When the agent joins or leaves a [crew](crews.md), or the crew ends, the
card that holds the agent opens, with the reply you type. On a crew card, this
is the agent of the tab on screen.

A closed crew card stands for the agent that its preview line names: the first
that needs you and has no answer on its way, else the first that needs you. If
none needs you, it stands for the lead. Keys act on that agent. The tab you picked applies when the card
opens again.

When your own act moves the agent, the next card of the lane opens. If the
lane has no other card, no card is open. Your acts include a reply, an
answer, a send to an idle card, an interrupt, and a prompt that you type in
the agent's pane after you jump there from the card with `⏎`. The agent's card is
then the selected card of its new lane, so the lane toggle opens it. A
dismissed card does not come back.

These cases keep the card with its agent:

- You type in the card's open field when the agent moves.
- You use **Interrupt and send**. The card follows the agent while the turn
  stops and again when your text starts the next turn.
- A send to a working agent does not move it. When its turn ends later, the
  card follows it.

See [Known limits](../reference/limits.md#display-and-alerts).

| Command | Does |
| --- | --- |
| **Dismiss** `d` | Leaves the pane open and keeps the card out of **Needs you** until the agent changes or, with **Dismissed cards** on **Return**, until its snooze alert. A check in **Idle** marks a dismissed card. |
| **Bring back** `b` | Restores the parked pane, usually in a new tab of the current session. If the move fails, the pane can stay beside the focused pane. While parked, the agent keeps running without a tab. |
| **Close** `x` | Closes the pane, as does **×**. |
| **Stop** `i` | Interrupts a working agent at once. Only the turn stops: the agent keeps its partial output, waits for your next prompt, and its pane stays open. The stop pulses until omp answers. A stop within 0.7 seconds of a send from the same card does nothing, so the second tap of a double tap on send does not stop the turn. |

Simul asks you to confirm before you close an agent in **Working**, a crew's lead
or a [whole crew](crews.md). It
also asks for an agent in **Needs you** whose turn still runs. Other closes, from a
card, a crew tab, Arena or a closed window's row, need no confirmation. The
card goes at once, and Simul closes the agent when the time for **Undo** ends.
An agent that starts a turn in that time stays open. A closed
window's agent that started a turn since Simul last looked, or that Simul
cannot check, stays open and a message says so.
**Undo** `u` cancels a pending close within six seconds. `⌘Z` also works if
no field or sheet takes the keys. Each eligible close or undo restarts the
clock. On the phone, **Undo** takes the place of the
[active toggle's label](phone.md#use-the-bottom-bar).

A closed omp agent then shows in one line at the foot of **Idle**, for example
"3 closed · 4m". A close you make in Simul joins the line at once: the line
lights up and its count pops, so you see where the session went. The line is
bold while it holds a close that you have not seen. Tap the line to see the
sessions closed in the last 24 hours, and tap a session to resume it in a new
tab. While a close waits for its undo time, its row there undoes it instead.
**N more** shows all of them, and **Clear** empties the line. This includes
panes that you close in Tern, omps that exit and the sessions of every
window. The line follows the [shown spheres](spheres-and-focus.md): **Clear**
keeps the sessions of a hidden sphere. On a keyboard, `j` goes from the last
idle card to the line, and `⏎` opens or folds it. During a search, Find's History lists them instead.

The question in an [omp dialog](dialogs.md) follows the message. The answer
bubble hides passwords. **Timed out** means omp submitted preset answers;
**Question cancelled** means it sent none.

## The first-run tour

Each layout shows its tour once. **Show the tour** replays it from the
[desktop keys sheet](settings.md#keys) `?` or the
[phone's Arena toggle menu](phone.md#use-the-bottom-bar).
On desktop, `→` or `⏎` goes forward, `←` goes back and `esc` ends the tour.

## Step through a lane

See [Simul keys](../reference/keys.md#agents-view) for moving between cards.
Scrolling inside a message moves the message; scrolling outside it moves
the lane.

### Read the rail

A **Needs you** or **Working** lane shows a rail on the left when it has an
open card and at least two cards. Each pip marks one card, in lane order. The open
card's pip stays wide and bright. In **Needs you**, another bright pip means
you have not seen that card since it began waiting.

A card counts as seen when one of these happens:

- You open it in Simul with a tap or a key and keep it open for 1.5
  seconds. You can type in its reply field during that time.
- You act on it: you send, answer, interrupt or dismiss.
- You focus its Tern pane.

Cards that you roll past in less than 1.5 seconds stay bright. A card that
opens by itself, for example when the card before it leaves, stays bright
until you tap or press a key while it is open. A sheet, a project page or
the search over the card stops the count. For a crew card, the member that
the header shows counts as seen. When the agent finishes another turn or
asks again, its card is bright again. The bar's markers use the same rule.

In **Idle**, an orange pip marks a warm cache. A red pip and count mark a
cache at or past its alert point. See [Display settings](settings.md#display)
for palette colours.

In **Needs you** and **Idle**, the pips of cards with a warm cache sit in a
faint orange band. Warm cards come first, so the band ends where the cold
cards start, and a small gap marks that point. A card whose cache time is
not known counts as cold. In Idle, a snoozed card whose cache runs out
comes after the warm cards and before the other cold cards, outside the band. A crew card's pip follows the cache
line on the card. The band does not change a pip's own colour or dimming.
The **Working** rail has no band, because it sorts by time.

![The rail beside an open card in the Signal palette](../assets/screenshots/rail-signal-wide-light.png#only-light)
![The rail beside an open card in the Signal palette](../assets/screenshots/rail-signal-wide-dark.png#only-dark)

## Read a card

A star on the project mark moves while the agent or its subagents work, and during
a handoff. It stands still while the agent only waits, for example for a job or a reply. A
working card shows its age in the header after the first minute. The project mark names the project on hover.

**↳** links to the parent that spawned the agent or to the sender of the
message that began this turn. A worker whose lead closed has no mark: it is
an idle agent like any other. A folder with a minus means the agent's folder
is gone.

The **Needs you** badge gives the [reason](../decides/index.md) and age on
hover. See what [**by rules**](../decides/index.md#when-the-card-says-by-rules)
means. A quote can show the request, with `+N` for other questions with words
to show. **Asked earlier** holds unanswered requests. In the **Needs you**
header, `4/6` means four of six to-dos remain open. Without a quote, a closed
**Needs you** card can show the last message, then fall back to a current
to-do.

### Cache line: how much time remains

The line along the card's top edge shortens as the cache runs down. It can
stay full if Simul knows the deadline but not the lifetime. Red marks the
last quarter. A dashed stretch marks time after planned compaction; a line
with only dashes means compaction is due or complete. See
[The prompt cache and cold returns](../decides/prompt-cache.md) for the rules.

### Context line: what the agent holds and runs on

With omp, the line below the message shows two things. The left end shows how much of
the context window the session uses, and any note on its cache. The right end shows its role,
model or thinking level. Red marks omp's error threshold. See
[context line examples](../reference/menus.md#read-the-context-line).

Click or tap either half to open its panel. Click or tap outside the panel or press esc to close it.
While you read an older turn, go back to the newest one first.

### Context panel: size, cost and compaction

The left half of the context line opens **Context**. It shows the size of the context, what the
next send costs and how long the cache stays warm. Below that, each way to
[compact the context](../decides/prompt-cache.md#compact-context) shows the size after it and its
cost through the next reply. Click or tap one to run it. On a cold cache, your pick runs before your next message.
The **ⓘ** explains the choices.

**What fills it…** opens omp's `/context` in the agent's pane.

### Model panel: quota, role and effort

The right half opens **Model**. The [quota rings](#quota-rings-what-each-provider-has-left) are at the top.
Below them:

- Each role of your omp model cycle shows its model, what is left of that provider's quota and what the
  next send costs. Click or tap a role to switch this session to it.
- If the session runs a model that no role of the cycle has, that model is first in the list as **now**.
- The prompt cache belongs to one model. After a switch, the next send reads the whole context
  again, and the price includes that. **–** means that Simul knows no price or no size.
- **≥** and **≤** mean that the switch also changes the size of the context, because only one of the two
  models can read [the last summary](../decides/prompt-cache.md#after-a-switch-of-model).
- **too small** means that the context does not fit the model's window.
- **All models…** opens omp's `/model` in the agent's pane.
- The last row sets the thinking level.

Your pick closes the panel, and the context line names it at once. omp needs some seconds to change.
A message that you send in that time waits in the field, and goes to the model you picked. If omp does
not change, the line shows the old model again, a red mark says why, and your message stays in the field.
To keep what you have, press **Esc** or click outside the panel. On a phone, pull the sheet down or tap above it.

See [Change omp's context or model](../reference/menus.md#change-omps-context-or-model) for what each pick does
and when it waits. For an agent that does not run omp, the panel shows only the quota rings.

### Quota rings: what each provider has left

The rings at the top of the [Model panel](#model-panel-quota-role-and-effort) show how much of each
provider's quota is left. They need omp or a
[quota file](../reference/quota-file.md).

- The arc and the number show the percent left. Green means 40 or more, amber 15 or more and red less.
- The blue mark shows how much of the window's time is left. An arc that ends before the mark means
  that you use the quota faster than the window runs.
- The highlighted ring is the provider of the card's agent. It comes first, unless a quota file sets the order.
- A dimmed ring is an old reading.

Tap a ring for its window and reset time.

The numbers come from `omp usage`. Simul runs it only when you open the panel and shows the last
numbers until the new ones arrive. For each provider, the ring shows the window with the least left.
It ignores limits for a single model when the provider has a general limit. With several accounts for
one provider, the ring shows the average left, and a tap names the window of the account with the least.

## Follow a working turn

With omp, a working card can show a to-do, thought, message or tool call.
While its subagents work, it shows their newest step beside their icon:
`1/4 · Running tests` means one of four is done. Beside a timer it says in a
few words what the agent waits for: a job by name, or the agent that owes it a
reply. When a job or a subagent failed and no subagent works, the line says so in the
warning colour. Point at the line for the names, the failures and the jobs beside the subagents. A long step or repeated failure
can show a warning. **wrapping up** means all to-dos have closed but the turn
still runs. A new turn can show the previous turn's unfinished to-do list.

### Read the working stream

With omp, the stream keeps up to 60 recent items. It can drop more to stay
within the feed's size limit. Each dropped item adds one to the
**Earlier: N items** count.

While the agent waits, the last line of the stream says what for, as the
closed card does: `Waiting · Reply from` and the name of the agent that owes it.

- **Worked** and **Working** group tool calls and thoughts. Each call or
  thought expands on its own and shows only the details the feed kept, such
  as a call's input and output or a thought's text.
- Messages to subagents that follow one another share a line, such as
  **Messaging Access, Signals**. Each message can show its text. A plain
  `Delivered` result stays hidden. A queued, partial or failed delivery shows.
- Scrolling up pauses following. The stream follows again at the end or
  with **↓**, which can show `↓ N new`.
- **To-dos** groups the list by phase. A phase count of `4/6` means four of
  six to-dos have closed. **Subagents & jobs** lists active work and recent
  results while work runs. A selected job shows its command and caption
  when the feed has them.

![An open working card with messages and folded work](../assets/screenshots/stream-wide-light.png#only-light)
![An open working card with messages and folded work](../assets/screenshots/stream-wide-dark.png#only-dark)

## Read the whole conversation

With omp, an open card holds the whole conversation of its session, back to the
last `/clear`. The card opens at your newest message, as before, and your older
turns stand above it in the same text: scroll up to read them. An old turn shows
your message, the answers you gave in it, and omp's replies. The work between
them is one line, such as **Worked 2m · 4 reads · 2 edits**; press it to see each
step.

Scroll the card to see marks on the scrollbar at its right edge. Each mark
shows roughly where one of your prompts starts. Click or tap it to jump to
that prompt. The marks stay in place as you jump and fade with the scrollbar.
The longer mark shows the turn you are reading and follows the text as you
scroll.

If you leave a card and come back within 10 minutes, it opens where you stopped
reading. After that, or when you or the agent wrote something new, it opens at
your newest message. An open card goes there too when its turn ends and it moves
to another lane, unless you scrolled in it in the last minute.

While you read an older turn, a small pill at the lower edge of the text shows
which one it is, such as **12/27**. Its arrows go to your turn before and after
(`⇧⌥↑` `⇧⌥↓`), its number lists all your turns with the time and the first line
of each, and **Newest** goes back (`esc`). A message that you send goes back too.

The turns are yours. When other agents write to this one after your message, the
card does not leave it: it stays on your message, and what came since follows it.
The first of those messages share one line, such as **W1, W2 · 2 messages**, which
opens in its place. The newest one shows in full with omp's reply. While it is
out of view, a note at the lower edge says who wrote, how many messages came and
how the newest reply begins; press it to go there. In a card where only another
agent gives the prompts, such as a crew's worker, each of them is a turn.

A line marks each place where omp compacted the context. The conversation of a
session that a card opens for the first time can take a moment to read. An omp
[on another host](../install.md#show-agents-on-another-host) shows its
conversation too, but without a rewind.

![A card two turns back, with the pill that steps from turn to turn](../assets/screenshots/conversation.png)

## Use a code block

On the Mac and Linux, review the command, then click **Run** (▶). It runs in
the agent's folder and shows its output below the block. Shell blocks offer
**Run**. A plain code block also offers **Run** when its one line starts
with a path, such as `./run` or `~/tools/check --fast docs`. Expand a folded
reply or prompt to use its full code. Both **Copy** and **Run** stay visible
without hovering.
**×** clears the output. See [Known limits](../reference/limits.md#display-and-alerts)
if **Run** is missing.

![A shell command and its output inside the agent's card](../assets/screenshots/code-wide-light.png#only-light)
![A shell command and its output inside the agent's card](../assets/screenshots/code-wide-dark.png#only-dark)

## See agents in another window

A note tells you when another window has an agent that needs you.
`The bar follows window 2` means window 2 supplies the bar item.
[**Settings › Display › All windows**](settings.md#display) includes agents
from other windows. See [how to find agents in a closed window](../reference/troubleshooting.md#an-agent-is-in-a-closed-window).

## Open the Git block

On the Mac and Linux, `g` on a card opens Tern's Git block for the agent's
local folder. The [**Open in git block**](../reference/menus.md#open-a-folder-or-a-new-agent)
menu entry needs a wide pane. A project's Git facts can open the block too.
Simul brings forward an existing block for that repository in this window.
Otherwise, it opens one beside a local agent or in a tab. A folder outside
a repository gives an error.

## See which agent changed a file

In Tern's review and Git blocks, each changed file carries the short name of
the open omp agent that changed it, so you know whom to ask. Simul takes the
name from the log that omp keeps of the files each session changes.

- An agent gets the name while its newest change of the file is not committed.
  A commit of the file removes it.
- When several open agents changed a file, the name is the newest one's, with
  `+1` or more for the others.
- A file that only you or a closed agent changed has no name.

Right-click a changed file and choose **Show the agent that changed this** to
go to that agent's pane. Simul asks which one when several changed it. A review
that covers its tab moves to a tab of its own, so it stays open. To send picked
lines to the agent instead, see [Quote into a reply](replying.md#quote-into-a-reply).

This needs omp and a repository on this machine. See
[Known limits](../reference/limits.md#changed-files-and-their-agents).
