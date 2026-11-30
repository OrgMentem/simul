# The Agents view

Press `1` for **Agents** or `2` for [**Projects**](projects-view.md).
The tabs show how many agents and projects Simul includes.
Use Agents to see who needs you. Use Projects to see agents grouped by folder.

The row at the bottom has **Find** (`/`), **New agent** (`n`), and **Settings** (`,`).
Use **Find** in either view to narrow the cards to matches or include closed sessions.
See [Find and resume sessions](find-sessions.md).
The dock under it shows the keys that work now, except the ones the row already shows.
Click a shortcut to use it, or press `?` for the [keyboard reference](../reference/keys.md).
A hint goes once you have used its key a few times, and the dock folds away when
no hint is left. See [Key hints](settings.md#keys).

The first time Simul opens, a short tour shows the lanes, the open card and
its [cache line](../concepts/prompt-cache.md), **Find** and **New agent**; on the Mac it ends with the keys, on the phone
with the projects toggle. On the Mac `→` or `⏎` goes on, `←` goes back and
`esc` ends it; on the phone tap **Next**, **Back** or **Skip tour**. The Mac
and the phone each show their tour once. When you have seen one, the other
shows only what it does differently: on the phone the lane toggle, the open
card and the projects toggle; on the Mac every step but the cache line. To see
a whole tour again, press `?` on the Mac and choose **Show the tour**, or on the
phone touch and hold the projects toggle and choose **Show the tour**.

![The tour's first step](../assets/screenshots/tour-lanes-wide-dark.png)
![The tour's open-card step](../assets/screenshots/tour-card-wide-light.png)

A note at the top tells you when another window has an agent that needs you.
If the window is open, open Simul there. If it is closed, click the note to find its agents.
`The bar follows window 2` tells you which window supplies the bar item.
To include those agents here, use [**Settings → Display → All windows**](settings.md#display).

## Read the lanes

Each agent belongs to one lane. The count beside the lane name counts the cards in the lane, parked agents included.
A crew counts once, in the lane of its card.
When agents of a crew work while its card is in **Needs you**, the working count adds them: `+2 in crews` in the lane header, `1+2` on the phone's lane toggle.
The status line and the widget count every working agent.
When you open Agents, the first card in **Needs you** opens if anything waits for you.

| Lane | What puts an agent here |
| --- | --- |
| **Needs you** | The agent waits for input or has finished a turn you have not answered or dismissed. Parked agents can need you, too. |
| **Working** | The agent runs a turn. Its card shows the current step and progress. A crew shares one card. |
| **Idle** | The agent has no current turn or outstanding request for you. Dismissed and snoozed cards also go here. |

Idle shows snoozed cards and warm agents first, starting with the cache that expires soonest.
Cold agents follow as one-line rows, newest first. A check beside the age means you dismissed the card.
An orange pip marks a warm card. An overdue wake time turns the pip and lane count red.
Use `J` or `K` to jump between the warm and cold groups.
See [How the queue is ordered](../decides/queue.md) for the order within Needs you.

**All clear** means nothing waits for you. An empty lane can give its space to the others.
**No matching agents** means nothing matches the words in Find. Change or clear Find.
**No agents running** means there are no agents to show. Use **New agent** to open one.

## Open a card

Click a card to open it. Click its header again or press `Esc` to fold it.
Press `Enter`, double-click the card, or click its message text to jump to the agent.
A parked card offers **Bring back** (`b`) instead.
For exited agents and closed windows, see [Troubleshooting](../reference/troubleshooting.md).

Choose the check (`d`) to dismiss a request until the agent changes; its pane stays open.
Choose **×** (`x`) to close the agent. Confirm before stopping a working turn;
for other agents, **Undo** (`u` or `⌘Z`) restores recent closes, newest first, within six seconds.

Click a lane name to move the cursor there. The highlighted card receives your keystrokes.
[**Settings → Display → Active card**](settings.md#display) marks it with a ring or dims the other cards, with one line for the desktop and one for the phone. By default the desktop shows a ring and the phone dims the other cards.

## Read a card

The project mark comes before the session title. Hover over the mark for the project name.
The title includes the agent's icon and tag. Open the card to read a long title in full.
Ages use minutes, hours, or days. A spinner on the corner of the mark means the agent is working.
Without a mark, the spinner comes before the title.
A **↳** names the parent or the agent that started this turn. Click it to open that agent.

On a Needs you card, a badge on the mark gives the reason. Without a mark, the badge sits beside the title.
Hover over it for the reason, age, and whether phrase rules supplied the reason.
A quote below the title shows the agent's own request. A count such as `4/6` shows how many to-dos remain open.
For multiple requests, `+N` counts the others. Open the card to read them.
A reminder can show **asked earlier** with the requests from the earlier turn.
See [Why an agent needs you](../decides/index.md) for the reason labels.

Without a quote, the card shows the start of the last message, or the current to-do if the turn ended without text.
A dialog shows its question and options; see [Answer a dialog](dialogs.md).
For omp, the open card shows the final reply when the agent writes one. It omits the turn's time, token count, and cost.

### Cache line: how much time remains

Read the top edge of a card. Every card has this line, but a card in the Working column whose agent is at work has no line, because its cache renews with each call. A card that you open in the Projects view shows the same line.

| Top edge | Meaning |
| --- | --- |
| Partly filled line | The length shows the share of the prompt cache's lifetime left. |
| Red line | The cache is in its last quarter. |
| Dashed line | omp compacted the agent while it was idle. Its full context stays cached until the line ends. |
| No line | The cache is cold, Simul does not know its lifetime, or the agent is at work. |

See [The prompt cache](../concepts/prompt-cache.md) for when the clock starts.

### Context line: how much space the turn uses

Read the line below an open omp card's text. Unlike the cache line, it measures space, not time.

| What you see | Meaning |
| --- | --- |
| Fill and percentage, such as `41%` | This share of the context window is in use. The colour follows the session's omp thresholds. |
| `1M` alone | The size of the context window. The session runs its `default` role on the model and thinking level of your omp config. |
| `slow · off · 1M` | What differs from your omp config, before the window size: a role other than `default`, then a thinking level other than the role's own. |
| `xhigh(auto)` | omp chose this thinking level for the last prompt. Under **auto**, omp can choose another level for the next prompt, so the line always shows it. |
| `temporary · claude-fable-5-2:high` | omp's word for a model with no role, such as after `/switch` or for a model you chose in the new-agent form, then the model and its thinking level. |
| `claude-fable-5-2:xhigh(auto)` | A model alone: this session runs its own `default` role on another model, for example an omp started with `--model`. |
| `cold 410K` | A cold-cache note replaces the role and window size. See [Cold agents and compaction](cold-returns.md). |
| Neutral line | An older omp may not supply colour thresholds. Other agents show a plain divider instead. |
| Red percentage on a closed card | The session has reached its omp error threshold. Open the card to hand off. |

## Read the open card

Your prompt appears in a bubble above the response. Scroll up to see it above a short reply.
A long reply opens at its start. Click the shortened prompt to expand or fold it.
If you answered a dialog, the bubble shows your latest answers instead. Passwords stay hidden.
A timeout appears as **timed out**. If you cancelled the question, the bubble shows **Question cancelled**: the agent got no answer, and its text can still ask for one.
An agent that was already running when Simul updated shows it after its next restart.
A crew member's bubble shows the prompt another agent sent it.

The message scrolls separately from the lane, so the reply field stays within reach.
If you return to a recent long reply, the card remembers where you stopped reading.
A crew card remembers this for each member's tab, also when you switch tabs.
A new reply, lane change, Find query that hides the card, view change, or reload resets the position.
**The rest is in the pane** means the message continues beyond the card.
If the card says **message unavailable**, open the agent's pane to read it.

Use [Quick replies](replying.md#quick-replies) for the buttons below the message and what each sends.

### Follow a working turn

A working card shows the phase, completed to-dos, and current step. Without an active to-do,
it shows a recent thought, message, or tool call. A repeated failure or long step gets a note.
While the agent waits, the card names what it waits for: a subagent, a background job, or a reply.
A second line shows how that goes, such as `1 of 3 done · Scout: searching the code`.
A long wait gets no note.
An open list carries into the next turn. When all items finish, the card shows the result or **wrapping up**.
**Progress unavailable** means the card cannot show the progress for this turn.

Open the card to follow messages as they arrive. Between messages, a line such as
`worked 42s · read ×2 · bash · 1 thought · 1 failed` summarizes the work.
Click it to see the calls and thoughts in order. Click a call for its input and output,
or a thought for its full text. A spinner marks the running call.
`earlier: N items` means the stream starts after those items.

Scroll up to read without following new activity. Click **↓** or scroll to the end to follow again.
Choose **To-dos N/M** for the remaining to-dos by phase. Choose **Subagents & jobs** for running subagents
and background jobs, followed by recent results. Click a job to read its command and caption.
Click the selected button again or choose **×** to close the panel.

![An open working card with messages and folded work](../assets/screenshots/stream-wide-light.png#only-light)
![An open working card with messages and folded work](../assets/screenshots/stream-wide-dark.png#only-dark)

### Use a code block

Choose the **Copy** icon to copy the code. A check appears in its place.
For shell code, review the command before you choose **Run** (the play icon).
It runs in the agent's folder. Read the output below the code, then choose **×** to clear it.
You can use both icons without hovering. Expand a folded prompt or reply to run a command from the full text.

![A shell command and its output inside the agent's card](../assets/screenshots/code-wide-light.png#only-light)
![A shell command and its output inside the agent's card](../assets/screenshots/code-wide-dark.png#only-dark)

## Step through a lane

Use `j` and `k`, the arrows, or the headers above and below the open card to step through the lane.
The stack rolls to the next card. Nearby headers stay in view, and the lane header shows your place, such as `2 of 6`.
A wheel or trackpad scrolls the lane without opening a different card. Scroll over the text to move within the card instead.
With no field active, `⌥↑` and `⌥↓` scroll a page inside the card.

Changes animate once. Reloading does not replay them. Reduced motion turns these animations off.
To show only headers in the other lanes, turn on [**Settings → Display → Compact other lanes**](settings.md#display).

### Read the rail

The rail beside the open card has one pip per card, in lane order. Click a pip to open its card.
The wider accent pip marks the open card. Pips show order, not the screen position of each card.
In Needs you, a bright pip means you have not seen the card since it began waiting. Seen cards dim.
Idle keeps its rail visible, with a gap between the warm and cold groups.

[**Settings → Display → Palette**](settings.md#display) changes the rail tones, the reason badges, and the project view's reason icons.
It also colours each mark that stands for one agent that needs you: a crew card's worker lamps and its tabs, and the lamps and reason words in the new-agent form.
There, an agent that needs you shows the icon of its reason, not a dot: dots show the lane, icons show the kind.
When the palette mutes that agent's reason, its icon is grey, and its shape still tells it apart from an idle agent's dot.
Lane counts and "needs you" totals keep the warning tone, because they count every kind.

| Palette | How to read it |
| --- | --- |
| Signal | The warning tone marks requests for your answer. Failures and blocked agents have a separate tone. Other reasons stay muted. |
| Multicolour | Distinguishes dialogs and waiting agents from asks (violet), actions (blue), and completed work (green). Failures keep their own tone. |
| Mono | Failures still stand out. For other cards, brightness distinguishes unseen from seen. |

![The rail beside an open card in the Signal palette](../assets/screenshots/rail-signal-wide-light.png#only-light)
![The rail beside an open card in the Signal palette](../assets/screenshots/rail-signal-wide-dark.png#only-dark)

### When the pane gets narrower

A wide Agents view shows three columns. Needs you gets more room unless it is clear.
While you read a card, the columns hold their places even if a lane empties.
In a narrower pane, Needs you sits above Working, beside Idle. Each lane scrolls separately.
When only two lanes show, they share the width. Cards in stacked lanes keep their own height and contents.
For single-lane and landscape controls, see [Phone](phone.md).

## Crews

A crew card groups a lead agent with the workers that report to it, including their own workers.
It takes one place in the lane and one pip on the rail. Lamps show each worker's lane as a dot, or the icon of its reason when it needs you.
A lead or worker that waits for a busy agent shows an accent ring, not the filled working dot: for example, a lead that waits for its worker's report.
Switch member tabs to read a different member without moving the crew card.
The tabs start with the lead, then each worker that needs you, then the rest in the order they started.
When the tabs do not fit the card, the row scrolls sideways.
Members that share a tag get a word from their own title, for example `W1 notes` and `W1 tags`.
If no such word exists, as with a forked session or untitled `omp` agents, they get a number: `omp 1`, `omp 2`.

Crew requests follow the [same queue order](../decides/queue.md) as individual requests.
Finding one member keeps the whole crew card; Projects filters individual rows.
A worker whose lead has closed no longer belongs to a crew.

A worker sends its questions about the task to its lead, not to you.
When a worker's turn fails, its lead gets the error and decides what to do next.
A worker still needs you for an open form, for a turn that you started, and for a failure that its lead could not get.

Choose **Leave crew (reports to you)** from a worker's menu to list it separately.
Leaving cancels the lead's outstanding messages to that worker, not later messages.
Choose **Join parent's crew** to put it back. Joining does not restore cancelled messages.

## Open Tern's git block

Use the git block to review the graph and diffs, stage changes, or commit. On the Mac:

- In a wide pane, right-click the agent card and choose **Open in git block**. You can also press `g` on the selected card. The git block opens beside the agent, or in a tab for another window's agent.
- Click a project card's git facts, or choose **Open in the git block** from its menu, to open a tab.

An existing git block for the folder comes forward. Outside a repository, Simul shows an error instead.
The phone hides the git controls. Its menu command still opens the block on the Mac.

## Paste an image

1. Copy an image or an image file.
2. Click the reply field, a dialog answer, or the message for a new agent.
3. Press `⌘V`. A tile with a spinner shows below the field while Simul saves the image. A numbered token then appears at the cursor. Match it to the thumbnail and size below the field.
4. Leave the token intact to send the image, or click the thumbnail's **×** to remove it.

A broken token sends plain text, not an image. You can also type `@` followed by the image path to attach it.
If the dock says **the Mac's clipboard holds no image**, copy the image again on the Mac.
If the dock says it could not save the image and names a folder, that folder is not your own private one.
Check its owner and permissions (only you may use it), or attach an image file instead.
From the phone, see [Phone](phone.md).

## Paste a long text

A paste of more than 10 lines or 1,000 characters folds into a numbered token, as in omp's own field. Simul saves the text to a file in your own private temporary folder. If that folder cannot be used, the text stays in the field and the dock says why.

1. Copy the text.
2. Click the reply field, a dialog answer, or the message for a new agent.
3. Press `⌘V`. If Tern asks **Allow paste?**, choose **Paste Anyway** or **Sanitize and Paste**. Both keep the lines.
4. Below the field, the tile shows the token's number, the size and the first words.
5. On the tile, pick how the text goes. These are the choices of omp's large-paste menu:
   - **Inline** sends the text itself. Inline is the default.
   - **Wrapped** sends the text in `<attachment>` tags.
   - **File** sends the file's path. The agent reads the file when it needs it.
6. Click **×** on the tile to remove the paste.

A broken token sends plain text, not the paste. A long send is not limited by the outbox: Simul carries the text in a file beside it.
