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

The choices open in a panel over a dimmed, blurred scrim, so the rest of the roster steps back.
On a phone (a pane of 60 columns or fewer, or 22 rows or fewer) the panel is a drawer from the foot of the screen.
On a wider pane it opens above the context line.
A tap on the scrim, the × or `esc` closes it.

![The choices in the drawer on the phone](../assets/screenshots/cold-drawer-phone.png)

| Choice | What it does |
| --- | --- |
| Keep the summary | Continue with the current summary. It costs least and leaves the most context free. |
| Replace the summary: Snapcompact | Restore the context, then run snapcompact. It retains most detail and makes no model call. |
| Replace the summary: Full context | Restore the context from before the compaction. It retains everything. |

Each choice shows its price and the context the next send carries (`37K after`; `≈` marks an estimate).
The snapcompact size estimate uses half the context size before compaction.
Neither estimate guarantees the final size or the model's context limit.

There is no handoff after a summary: a handoff would summarize the summary.
When snapcompact refuses, Radar sends `/shake` to the restored context before anything else.
Shake makes no model call; it drops tool results and large blocks.
An omp started before 0.141.0 has the older feed writer; there a refused snapcompact leaves the full context.

### A cheaper role

When another role in your omp Ctrl+P cycle makes this send cheaper, two tabs show above the choices: the agent's role now and that role, each with its model.
The line under the tabs says what the other role costs and when to use it, for example:

```text
smol: $0.04 instead of $0.30. Use when the next task suits a smaller model.
```

Those are the prices of the send as is. The choices below show the prices of the tab you pick.
The switch is omp's own Ctrl+P, as the card menu's **Switch to** does, so omp records the role.
The agent stays on that role after the send, until you switch it back.

### Recommended

**Recommended** marks the choice Radar suggests, with its reason.
With an empty reply field, no choice is recommended: there is no message to judge.
The one exception is a still-cached full context (below), which is cheaper whatever you write.

## Pick first, then send

With the summary, a choice in the panel runs nothing. It is the plan for your next send.

1. Tap the context line. The panel says "Nothing runs until you send."
2. Pick a tab, then a choice. The panel closes.
   The context line names the plan, for example `on send: snapcompact · smol`.
   The panel marks it **Selected** when it opens again. A second tap on it drops the plan.
3. Write your message and send it. Radar asks nothing.
   A row over the field names the steps while they run, for example "Switching to smol, then snapcompact, then your message".
   The role switch, the step and your message go in that order.

![The plan on the context line](../assets/screenshots/cold-plan-phone.png)

![A planned send running its steps](../assets/screenshots/cold-running-phone.png)

If a step fails (the role does not arrive within 30 seconds, or omp refuses a command), nothing more is sent and your message stays in the field.
The plan belongs to that summary. A new summary, or a reload of Radar, drops it.

## Send with no plan

When you send without a plan, Radar holds your message.

- **The full context is still cached:** Radar restores it, then sends. It asks nothing (below).
- **Otherwise:** omp's judge model reads the conversation and your message (see [How "When needed" decides](#how-when-needed-decides)).
  Then the panel opens by itself: "Your message waits: pick how to send it", with the recommendation for your message.
  A choice runs its steps and sends the message.
  A tap on the scrim, the × or `esc` cancels the send. Your message stays in the field. Editing the draft cancels it too.
  Return takes the recommended choice.

The send waits up to 8 seconds for the judge. Without an answer by then, the simpler check decides alone.

![The panel holding a message](../assets/screenshots/cold-held-phone.png)

### Ask every time, or only when needed

**Settings → General → Ask about the summary before you send** chooses when the panel opens on a send with no plan:

| Setting | When the panel opens |
| --- | --- |
| Every time (default) | On every such send. |
| When needed | Only when the judge recommends replacing the summary. Every other send keeps the summary without asking. |

**When needed** is for when you trust the judge. It is a best guess, and it can be wrong.
The ⓘ button next to the setting explains how it decides.

![The setting with its explanation open](../assets/screenshots/cold-settings.png)

### How "When needed" decides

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

The judge runs on every send with the summary and no plan, in both settings, because the panel shows its recommendation.

## While the full context is still cached

omp's idle compaction runs about 6 minutes before a one-hour cache goes cold.
Until that old deadline, the context from before the summary is still cached.
The card is cold from the moment of the compaction, and its choices show at once.
Its cache line runs on dashed until the old deadline, and the context line's note
reads `✦ compacted 420K→37K · full context 5m`, grey: nothing costs more yet.
A tap on the note opens the choices.
[omp's idle compaction](idle-compaction.md) shows the line and the note through the whole stretch.

In that window, with at least 30 seconds left:

- The panel's title says how long the full context stays cached.
- **Full context** is priced at the cache-read rate and is the recommended choice, even with an empty field.
- A send with no plan restores the full context first, then sends your message.
  It asks no question and waits for no judge.
  The row over the field reads `Restoring the full context, then sending`.
  The log records the offer with rule `full`.
- A plan you picked still wins: Radar runs it instead.
- The cheaper role's tab prices the full context as cold: the cache belongs to the current model.

With less than 30 seconds left, a send follows [Send with no plan](#send-with-no-plan).

## A cold agent without a summary

The panel offers shake, snapcompact, compact, hand off, and the cheaper role when no summary is available.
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

Settings → General shows the counters: how many recommendations the panel showed, and how many you took.

Cold-return testing uses a fixture sandbox.
It does not prove touch, keyboard behavior, or delivery on a physical iPhone.

![The choices over the roster in the dark theme](../assets/screenshots/cold-drawer-wide-dark.png)

See [Limits](../reference/limits.md) for the other cache and platform limits.
