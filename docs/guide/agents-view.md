# The Agents view

Open the **Agents** tab to see your agents as cards in three lanes.
On the phone, use the [lane toggle](phone.md#use-the-bottom-bar).
After the [first-run tour](#the-first-run-tour), press `1` for **Agents**,
`2` for [**Projects**](projects-view.md), or `/` for [**Find**](find-sessions.md).

## Read the lanes

Each lane counts cards. A [crew](crews.md) shares one card, but its
agents in the Working lane can add to the Working count.

- **Needs you** shows agents that need input or have a finished turn
  you have not answered or dismissed. For **not drawn**, see [Troubleshooting](../reference/troubleshooting.md#the-pane-is-blank-but-omp-still-runs).
- **Working** shows agents at work and some that wait for another agent.
- **Idle** shows agents with no active turn or request for you.
  Dismissed and snoozed cards also go here.

See [How the queue is ordered](../decides/queue.md#which-lane) for lane placement.

Idle shows snoozed cards and warm caches first, then cold and unknown
caches. See [**Snooze** and **Wake: back to needs you**](../reference/menus.md#change-an-agents-state).
Use [`J` and `K`](../reference/keys.md#cards-both-views) to move between Idle tiers.

If you see **No matching agents**, change or clear Find. If you see
**No agents running**, choose [**New agent**](new-agent.md).

## Open a card

Click a card to read the reply. Click its header again or press `esc`
to fold it. For taps, see [Phone](phone.md#browse-and-open-cards).

- For omp's prompt, scroll up and select it if shortened. See [Known limits](../reference/limits.md#display-and-alerts)
  for when Simul remembers your place.
- Type in the reply field and choose **Send**. See [Reply to an agent](replying.md)
  for quick replies and pastes.
- For an [omp dialog](dialogs.md), scroll past the message to the question.
- Press `⏎` or double-click the header to jump to the pane. Go there if
  the card says **The rest is in the pane** or **Message unavailable · open the pane**.
- A parked agent still runs without a tab. Choose **Bring back** (`b`).
- Choose **Dismiss** in the card menu or press `d`. The pane stays open.
  The card stays out of Needs you until the agent changes. A check in Idle
  marks a dismissed card.
- Choose **×** or press `x` to close the pane.
- To end only the turn:

    1. Choose **Stop** when it appears, or press `i` on a working agent. A sheet opens.
    2. Choose **Interrupt**. The turn stops and the pane stays open.

The omp answer bubble hides passwords; **Timed out** means omp submitted
preset answers, and **Question cancelled** means it sent none.

Simul asks you to confirm a close for agents in Working, crew members
and agents in closed windows. **Undo** or `u` cancels a pending close
within six seconds. `⌘Z` also works if no field or sheet takes the keys.
Each eligible close or undo restarts the clock.

## The first-run tour

Each layout shows its tour once.

- On desktop, press `→` or `⏎` to go on, `←` to go back, or `esc` to end the tour.
- On the phone, tap **Next**, **Back** or **Skip tour**; the last step offers **Done**.

To replay it:

1. Open the tour controls:
    - On desktop, press `?`. See [Settings](settings.md#keys).
    - On the phone, touch and hold the [**Projects** toggle](phone.md#use-the-bottom-bar).
2. Choose **Show the tour**.

## Step through a lane

Click a lane name to select it. Use `j`, `k`, `↑`, `↓` or nearby headers
to open another card. Scroll inside the message to read it. Scroll
outside it to move the lane. Press `?` for [shortcuts](../reference/keys.md).

### Read the rail

A Needs you or Working lane shows its rail when it has an open card and
at least two cards. Each pip marks one card, in lane order. Select a pip
to open its card. The open card's pip stays wide and bright. In Needs
you, a bright pip for any other card means you have not seen that card
since it began waiting.

In Idle, an orange pip marks a warm cache: the model can still reuse its
input. It cannot reuse a cold cache. A red pip and count mark a cache at
or past its alert point. See [Display settings](settings.md#display) for palette colours.

![The rail beside an open card in the Signal palette](../assets/screenshots/rail-signal-wide-light.png#only-light)
![The rail beside an open card in the Signal palette](../assets/screenshots/rail-signal-wide-dark.png#only-dark)

## Read a card

Open the card to read the full title. Hover over the project mark for
its name. A spinner can mark work or a handoff. A working card shows
its age in the header after the first minute.

Select **↳** to open the card of the parent or the turn sender. The
parent spawned the agent. The turn sender sent the message that began this turn.
**↳ Lead closed** is a label and opens nothing.

Hover over a Needs you badge for its [reason](../decides/index.md) and
age. See what [**by rules**](../decides/index.md#when-the-card-says-by-rules) means.
A quote can show the request. `+N` counts other questions with words to show.
Read unanswered requests under **Asked earlier**. `4/6` means four to-dos remain open.

Without a quote, a closed Needs you card can show the last message.
If neither appears, it can show a current to-do.

### Cache line: how much time remains

Read the cache line along the card's top edge. Its length shows the time
left when Simul knows the [prompt cache](../concepts/prompt-cache.md) lifetime.
If Simul knows only the deadline, the line can stay full.

| Top edge | Meaning |
| --- | --- |
| Red line | The cache is in its last quarter. |
| Solid and dashed stretches | The dashed stretch shows the time after the planned compaction. |
| Dashed line alone | Compaction is due or complete. The [context note](cold-returns.md#read-the-note) says **compaction due** or **compacted**. The full context stays cached until the line ends. |

Use the end of the dashed line as your deadline to return to the cached
conversation. See [Cold agents and compaction](cold-returns.md).

### Context line: how much space the turn uses

*Needs omp.*

The percentage below the message shows how much of the context window
the session uses. A red percentage means it reached omp's error threshold.
If the card menu offers [**Hand off context**](../reference/menus.md#change-omps-context-or-model),
choose it to hand off. See [Cold agents and compaction](cold-returns.md)
for cold-cache notes.
See [context line examples](../reference/menus.md#read-the-context-line) for the other labels.

## Follow a working turn

*Needs omp.*

The working card can show a to-do, thought, message or tool call. A wait
can name a subagent, a job or a reply. A long step or repeated failure can
show a warning. **wrapping up** means all to-dos have closed and the turn
still runs. A new turn can show the previous turn's unfinished to-do list.

### Read the working stream

*Needs omp.*

Open a working card to follow its messages. **Earlier: N items** counts
items the stream omits.

1. Open a **Worked** or **Working** line to see tool calls and thoughts.
2. Open a call for its input and output, or a thought for its full text.
3. Open a message to a subagent for its text. Messages sent one after
   another share one line, such as **Messaging Access, Signals**. A plain
   "Delivered" result stays hidden. A queued, partial or failed delivery
   shows.

Scroll up to stop following. To follow again, select **↓** (which can
show `↓ N new`) or scroll to the end.

Open **To-dos** for the list by phase. `4/6` means four closed out of six.
**Subagents & jobs** lists active work and recent results while work runs.
Select a job for its command and caption. Choose **×** to close the panel.

![An open working card with messages and folded work](../assets/screenshots/stream-wide-light.png#only-light)
![An open working card with messages and folded work](../assets/screenshots/stream-wide-dark.png#only-dark)

## Use a code block

Choose **Copy** to copy code. **Copy** and **Run** work without hovering.
Expand a folded prompt or reply to use its full code. If a shell block offers **Run**:

1. Review the command.
2. Choose **Run** to run it in the agent's folder.
3. Read the output below the code.

Choose **×** to clear the output. See [Known limits](../reference/limits.md#display-and-alerts)
if **Run** is missing.

![A shell command and its output inside the agent's card](../assets/screenshots/code-wide-light.png#only-light)
![A shell command and its output inside the agent's card](../assets/screenshots/code-wide-dark.png#only-dark)

## See agents in another window

A note tells you when another window has an agent that needs you.
`The bar follows window 2` means window 2 supplies the bar item.
Use [**All windows**](settings.md#display) to see other agents here.

Open Simul in the other window, or see [how to find agents in a closed window](../reference/troubleshooting.md#an-agent-is-in-a-closed-window).

## Open the Git block

On the Mac and Linux, press `g` on a card to open its agent's local
folder in Tern's Git block. Use the block to review the graph and diffs,
stage changes or commit. The [**Open in git block**](../reference/menus.md#open-a-folder-or-a-new-agent)
menu entry needs a wide pane.
A project's Git facts can open it too.

Simul brings forward an existing block for the same repository in this window.
Otherwise, it opens one beside a local agent or in a tab. A folder outside
a repository gives an error.


