# Cold returns

A cold cache makes the next message read the context again at the model's cold-input price.
Cold returns let you choose how the agent continues before you send: with omp's summary, with more detail, or on a cheaper model.

## Read the summary line

An eligible card shows `summary before → after`, with the context sizes before and after compaction.
The line appears only when all these conditions hold:

- The omp agent is idle.
- Its cache is cold.
- Its newest compaction on the active branch uses the remote method for idle compaction.
- omp can undo that compaction.

A tap on the right end of the line opens the choices.

## The choices

With a summary, the choices open in the card, in the place of the quick replies, as omp's own ask drawer.
They come in steps, like an ask with several questions. A tab at the top names each step, and a ✓ marks each step you answered.
An answer moves on to the next step. **Hide**, a second tap on the context line, or `esc` closes the drawer.

| Step | Shows when | The question |
| --- | --- | --- |
| Context | The full context is still cached (see [below](#while-the-full-context-is-still-cached)). | Continue from the full context, or from the summary? The full context ends the choice: the next step is the Review. |
| Model | Another role in your omp Ctrl+P cycle makes this send cheaper. | Which role runs the next step? |
| Method | Always, unless you took the cached full context. | Keep the summary, snapcompact, or full context. |
| Review | Always. | What runs, on which model, the context it leaves, and what it costs. **Done** makes it the plan. |

![The choices in the card on the phone](../assets/screenshots/cold-drawer-phone.png)

| Method | What it does |
| --- | --- |
| Keep the summary | Continue with the current summary. It costs least and leaves the most context free. |
| Snapcompact | Restore the context, then run snapcompact. It retains most detail and makes no model call. |
| Full context | Restore the context from before the compaction. It retains everything. |

Each method shows its price and the context the next send carries (`37K after`; `≈` marks an estimate).
The snapcompact size estimate uses half the context size before compaction.
Neither estimate guarantees the final size or the model's context limit.

There is no handoff after a summary: a handoff would summarize the summary.
When snapcompact refuses, Radar sends `/shake` to the restored context before anything else.
Shake makes no model call; it drops tool results and large blocks.
An omp started before 0.141.0 has the older feed writer; there a refused snapcompact leaves the full context.

### Keys

The drawer takes the keys of omp's ask while the reply field is not active:

| Key | Action |
| --- | --- |
| ↑ ↓ | Move between the rows. |
| ⏎ or the row's number | Answer with that row and go to the next step. |
| ⏎ on the Review | **Done** (or **Send** when a message waits). |
| ← → | Go to the previous or the next step. |
| `esc` | Close the drawer. When a message waits, cancel the send. |

### A cheaper role

When another role in your omp Ctrl+P cycle makes this send cheaper, the Model step shows.
The agent's role comes first, marked `(current)`, then that role. Each row names its model and the prices of keeping the summary and of snapcompact on it.
The method step that follows shows the prices of the role you picked.
The switch is omp's own Ctrl+P, as the card menu's **Switch to** does, so omp records the role.
The agent stays on that role after the send, until you switch it back.

### Recommended

The method Radar recommends has a **Recommended** badge after its name, and its reason first in the line under it.
The Review names the recommendation beside your answers, with ✓ when your answer is the same.
With an empty reply field, no method is recommended: there is no message to judge.
The one exception is a still-cached full context (below), which is cheaper whatever you write.

**Always follow the recommendation**, under the Review, takes the recommendation now and sets the setting below to **Never**.

## Pick first, then send

With the summary, the choices run nothing. They are the plan for your next send.

1. Tap the context line. The Review says "Nothing runs until you send."
2. Answer the steps, then tap **Done** on the Review. The drawer closes.
   The context line names the plan, for example `on send: snapcompact · smol`.
   When the drawer opens again, it starts from that plan.
3. Write your message and send it. Radar asks nothing.
   A row over the field names the steps while they run, for example "Switching to smol, then snapcompact, then your message".
   The role switch, the step and your message go in that order.

![The plan on the context line](../assets/screenshots/cold-plan-phone.png)

![A planned send running its steps](../assets/screenshots/cold-running-phone.png)

If a step fails (the role does not arrive within 30 seconds, or omp refuses a command), nothing more is sent and your message stays in the field.
The plan belongs to that summary. A new summary, or a reload of Radar, drops it.

## Send with no plan

When you send without a plan, Radar holds your message.

- **The full context is still cached:** the drawer opens at once on the Context step, with a recommendation from cost and room (below). No judge runs, so nothing waits.
  With **Never**, Radar follows that recommendation without asking.
- **Otherwise:** omp's judge model reads the conversation and your message (see [How Radar recommends](#how-radar-recommends)).
  Then the setting below decides. When Radar asks, the drawer opens by itself in the card, on the Review, with the recommendation already chosen: **Send** takes it.
  The tabs still change it ("Your message waits." on each step).
  **Cancel**, a second tap on the context line or `esc` cancels the send. Your message stays in the field. Editing the draft cancels it too.
  Return in the reply field takes the recommended method.
  When Radar follows the recommendation without asking, the row over the field names it, for example `Snapcompact, then your message · Recommended: Needs a decision or plan the summary leaves out`.

The send waits up to 8 seconds for the judge. Without an answer by then, the simpler check decides alone.

![The drawer holding a message on its Review](../assets/screenshots/cold-held-phone.png)

![Radar following a sure recommendation](../assets/screenshots/cold-followed-phone.png)

### When Radar asks

**Settings → General → Ask about the summary before you send** chooses when the drawer opens on a send with no plan:

| Setting | When the drawer opens |
| --- | --- |
| Every time | On every such send. |
| When unsure (default) | When the judge's answer is close to its threshold (`unrecoverable` from 0.35 to under 0.45), or when the judge gives no answer. Otherwise Radar follows the recommendation: it keeps the summary, or runs snapcompact first. While the full context is still cached, the drawer always opens. |
| Never | Never. Radar follows the recommendation. |

The recommendation is a best guess, and it can be wrong. A snapcompact Radar runs without asking costs what the drawer shows for it.
0.150.0's **When needed** reads as **When unsure**.
The ⓘ button next to the setting explains how Radar recommends.

![The setting with its explanation open](../assets/screenshots/cold-settings.png)

### How Radar recommends

The judge is the model of the `judge` role in your omp settings.
It reads the conversation from before the summary, the summary, the agent's last reply and your message.
It guesses whether your message needs a decision, plan or result that the summary left out and that the agent cannot read back from its files or git history.

- A judge role on a TypeSafe decisions model (for example `openrouter/typesafe/jev-1.14`) is used as set.
- With no judge role, Radar uses `typesafe/jev-1.14`.
- A judge role on any other model gives no answer: the simpler check decides alone.

The simpler check looks at how many of the recent names and paths the summary kept.
It can recommend snapcompact for a message of 40 characters or more that is not a status question or a go-ahead.
Neither check recommends snapcompact when the conversation before the summary was 450,000 tokens or more.

Exact rule:

- Snapcompact when the judge reports `unrecoverable >= 0.40`.
- Snapcompact when the summary kept under 30% of the recent names and paths (`cover < 0.30`), the message has at least 40 characters (`utf8.len`), and neither cue below matches.
- Otherwise, keep the summary.

Both cue patterns ignore case:

```python
STATUS_RE = re.compile(r"\b(status|where are we|what remains|progress|summar|recap|done\?|what'?s left|update me)\b", re.I)
GO_RE = re.compile(r"^\s*(yes|yep|ok|okay|go|go ahead|do it|proceed|continue|merge|push|ship|land|commit|sure|please do)\b", re.I)
```

The judge runs on every send with the summary and no plan, in every setting, because the drawer shows its recommendation. It does not run while the full context is still cached: there the recommendation weighs cost and room only.

## While the full context is still cached

omp's idle compaction runs about 6 minutes before a one-hour cache goes cold.
Until that old deadline, the context from before the summary is still cached.
The card is cold from the moment of the compaction, and its choices show at once.
Its cache line runs on dashed until the old deadline, and the context line's note
reads `✦ compacted 420K→37K · full context 5m`, grey: nothing costs more yet.
A tap on the note opens the choices.
[omp's idle compaction](idle-compaction.md) shows the line and the note through the whole stretch.

In that window, with at least 30 seconds left:

- The Context step comes first: "The full context is still cached for 4m. Continue from it, or from the summary?"
  Each row shows the context it leaves in the window (`369K of 1M (37%)`), its first send, and each turn after (`then ≈$0.07 a turn`, a cache read of the context).
  When the summary's cheaper turns win back its dearer first send, the summary's row says after how many turns (`costs less than the full context after 4 turns`).
  When the full context fills 70% of the window or more, its row says `Near the window: little room for the next task`.
- The recommendation weighs cost and room, not the message (Cold.decide_warm):
  - **The summary** when the full context fills 70% of the window or more: it leaves room for the work.
  - **The summary** when the work ahead passes the break-even. Radar takes the agent's last task as the least work ahead: if it took at least as many turns (model calls) as the break-even, the summary costs less. With no count, Radar assumes the work is long.
  - **Full context** after a short last task (fewer turns than the break-even), or when the summary never costs less.
  The warm-window benchmark (`dev/research/cold-warm-bench/`, 2026-11-18) found the summary's cheaper turns pay back its first send after a mean 4.9 turns, and the work before 709 of 731 real returns passed that. The summary also had fewer mid-task compactions (5% against 19%). The full context kept more facts (recall 0.81 against 0.72 on 40 labelled cases), which is why Radar asks rather than decides.
- A send with no plan opens the drawer at once, on the Context step, with the keys on the recommended row. It waits for no judge.
  With **Never**, Radar restores the full context or keeps the summary as recommended, then sends. A restore shows `Restoring the full context, then sending` over the field.
- A plan you picked still wins: Radar runs it instead.
- On the cheaper role, the Method step prices the full context as cold: the cache belongs to the current model.

![The Context step while the full context is cached](../assets/screenshots/cold-context-phone.png)

With less than 30 seconds left, a send follows [Send with no plan](#send-with-no-plan).

## A cold agent without a summary

With no summary, the choices open in a panel over a dimmed, blurred scrim, so the rest of the roster steps back.
On a phone (a pane of 60 columns or fewer, or 22 rows or fewer) the panel is a drawer from the foot of the screen; on a wider pane it opens above the context line.
A tap on the scrim, the × or `esc` closes it.
The panel offers shake, snapcompact, compact, hand off, and the cheaper role, as two tabs over the choices: the agent's role now and that role, each with its model.
Here a choice runs at once; a send never waits.
These choices do not provide the restore action of an undoable summary.

One setting controls when such a card shows the cold warning: **Settings → General → Cold cache warning**, the next send's price at which it warns.
The choices are Off, $0.50, $1, $2, or $5; the default is $1.
A model without a catalog price warns from 100K tokens of context.
A card warns only when some choice costs at least 20% less than sending as is.
A card with an undoable summary always shows its choices, whatever the setting.

## Prices and the catalog

Each omp's feed carries the prices of its model and of every role's model, from omp's own catalog (`models`).
The host runs no catalog command; a feed writes its prices again when its model or the roles change.
With no omp running, Radar keeps the last prices it had.
Radar reads the current model from omp's feed, not the model of the previous request.
An older feed has no current model; Radar checks Tern's model id before a second command.

| Price | Rate for a cold return |
| --- | --- |
| Anthropic, one-hour cache write | Twice the input rate. |
| Anthropic, five-minute cache write | The catalog's `cacheWrite` rate. |
| OpenAI | The input rate. |
| Long context | The applicable long-context tier, when the catalog supplies one. |
| Zero or missing price | Show tokens instead of a dollar estimate. |

The prices and size projections are estimates, not bill quotes.

## Data and counters

The judge's request sends your message and the conversation to the judge's provider (OpenRouter for a TypeSafe model).
This request leaves your machine. It costs about $0.004 with Jev 1.14.
The log appends `offer` and `choice` events to:

```text
~/.local/share/agent-radar/cold-offers.jsonl
```

No message or transcript text enters this log.
Every sandbox writes this log to its own plugin data folder, even with fixtures off.

Settings → General shows the counters: sends with the summary and no plan, how many Radar asked about, and how many recommendations you took (`Asked on 3 of 10 sends · 2 recommendations taken`).
The log records `offer_shown` on each offer, so the ask rate can be read from it too.

Cold-return testing uses a fixture sandbox.
It does not prove touch, keyboard behavior, or delivery on a physical iPhone.

![The choices in the card in the dark theme](../assets/screenshots/cold-drawer-wide-dark.png)

See [Limits](../reference/limits.md) for the other cache and platform limits.
