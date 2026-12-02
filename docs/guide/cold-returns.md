# Cold agents and compaction

When an agent's [prompt cache](../concepts/prompt-cache.md) expires, its next reply costs more:
the model must read the conversation again at its cold-input rate.
omp can make a summary before the cache expires, while the conversation is still cheap to read.
You can then choose how much context to carry into your next reply.

## Check whether idle compaction is on

Open [**Settings → Replies → Idle compaction**](settings.md#cold-cache) in Simul (`,`).
The row says **On** or **Off**. When it is on, the row shows omp's token threshold,
timing, and preferred compaction method. A key explains the cache line.

![Idle compaction and the cache line key in Settings](../assets/screenshots/idle-settings.png)

To change it, open `/settings` in omp and choose **Context → Idle Compaction**.
**Idle Compaction Threshold** and **Idle Compaction Delay** are beside it.
Running agents pick up the change without a restart.

omp compacts only idle agents at or above the threshold that are not waiting on a question.
It skips OpenAI Codex because its cache does not expire.
On a one-hour cache, compaction starts six minutes before expiry.
On shorter caches, omp waits for the configured delay after the turn.
If the cache expires first, there is no compaction mark.

### Read the cache line

The top edge of a needs-you card shows how long the cache has left.
It turns from grey to red in the last quarter. A mark shows when omp expects to compact the agent.

| Line | What your reply can use |
| --- | --- |
| Solid | The full conversation, at the cache-read price. |
| Dashed from the mark to the end | The summary after compaction, or the full conversation if you restore it before expiry. |
| No line | Do not count on a cached reply. Check the cold choices if the card offers them. |

![Cache line before compaction, with a mark where the dashes begin](../assets/screenshots/idle-compact-wide-dark.png)

When compaction happens, the wand can flash at the mark. The context size drops to the summary's size.
Only the dashed stretch remains. The mark shows when omp made the summary.

A manual `/compact` or a compaction at the context limit removes the line.
Your next reply uses the summary, even if the full conversation is still cached.

### Read the note

Open the card. The note above the quick replies usually names the model.
During idle compaction, it tells you when to reply:

| Example | Meaning |
| --- | --- |
| `✦ compacts in 9m` | The cache is in its last quarter. omp plans to compact the agent in nine minutes. |
| `✦ compaction due` | omp has reached the compaction time. It waits if you have a draft in its editor. Simul cannot see that draft. |
| `✦ compacted 420K→37K · full context 5m` | The grey note counts down the time to use the cached conversation. The summary has 37K tokens. |
| `summary 420K→37K` | The orange note warns that the next send must pay for input again. |

![After compaction, the grey note counts down the remaining cache time](../assets/screenshots/idle-compacted-wide-light.png)

### Snooze before compaction

If a snooze would take you past compaction, the wake time moves to the whole minute before it.
On a one-hour cache, the `✦7` chip wakes the card seven minutes before expiry.
Once that wake time has passed, the card offers no snooze.

## Reply while the full context is still cached

Tap the note after idle compaction, or write a reply in Simul and send it.
With at least 30 seconds left, the **Context** step compares two choices:

- **Full context** restores the conversation from the cache and goes straight to **Review**.
- **Summary** leaves more room for new work. Its first send can cost more, but later turns can cost less.

Each row shows the context size, the cost of the first send, and the estimated cost per later turn.
Look for the number of turns before the summary costs less, or a warning that the full context leaves little room.
The recommendation uses cost, space, and the length of the previous task. It does not depend on your message.
Only the current role keeps the cached conversation. A switch to another role uses cold pricing, even on the same model.

If you send without a plan, the drawer opens immediately unless you chose **Never**.
A plan you already chose takes priority. With less than 30 seconds left, Simul treats the cache as cold.
A reply in omp's own pane always continues from the summary.

## Read the cold summary line

On an idle agent, `summary before → after` compares the context size before compaction with the summary's size.
It appears when the cache is cold and omp can undo the latest compaction on the active branch.
That compaction must come from idle compaction with omp's remote method.

Tap the right end of the line. The choices replace the quick replies in the card.
Tabs show the steps, and a check marks each answer.

![Cold return choices in an open card](../assets/screenshots/cold-drawer-wide-dark.png)

| Method | What the next send uses |
| --- | --- |
| Keep the summary | The current summary. The row says when it costs least or leaves the most room. |
| Snapcompact | The restored conversation, shortened without a model call. This keeps most detail. |
| Full context | The entire conversation from before compaction. |

Each method shows its price and the context size after the choice. `≈` marks an estimate:
snapcompact's estimate is half the size before compaction. Check the model's context limit.
If snapcompact refuses, Simul runs `/shake` first. It drops tool results and large blocks without a model call.

### Use the keys

These keys work when the reply field does not have focus:

| Key | Action |
| --- | --- |
| ↑ / ↓ | Move between choices. |
| Return or a row number | Choose the row and advance. |
| ← / → | Change steps. |
| Return on **Review** | Save the plan, or send a message that is waiting. |
| Esc | Close the drawer and cancel any waiting send. |

**Hide** or a second tap on the context line also closes the drawer.

### Choose a role

The **Role** step appears when omp's Ctrl+P cycle has another role whose model is in omp's catalog.
It lists the `(current)` role first, then every other role in the cycle, cheaper or more expensive.
Each row names the model and thinking level after the switch, and shows the price to keep the summary on that role.
The **Method** step then uses the selected role's prices. The agent keeps that role until you switch it back; **Review** says so.
On a phone, the card's text gets shorter while the drawer is open, so the steps have more room. This also holds while the keyboard is up.
When the drawer is short, each step scrolls to its selected row, so the choices stay in view above the buttons.
A role whose model is not in omp's catalog does not appear. If a role switch from the card's menu is running, a choice on another role runs nothing, and the card says why.

### Read the recommendation

Look for **Recommended** beside a method and the reason beneath it.
**Review** compares your choice with the recommendation. An empty reply gets no recommendation unless the full context is still cached.
For a cold send without a plan, omp's judge model guesses whether your message needs a detail the summary lost and the agent cannot recover.
You can ask Simul to check with you first. See [Privacy and data](../reference/privacy.md) for what the judge receives.

### Pick first, then send

1. Tap the summary line and answer the steps.
2. Check the role, method, context size, and price on **Review**. Choose **Done**. Nothing runs yet.
3. Look for the plan on the context line, such as `on send: snapcompact · smol`. Tap it to change your choices.
4. Write your reply and send it. The icon above the field shows which step runs. Point at it for details.

If the role switch stops before it reaches the role, or omp refuses a command, Simul stops. The card says why the switch stopped. Your message stays in the field.
A new summary or a reload of Simul clears the plan.

### Send with no plan

Simul holds your cold reply while it chooses a recommendation.
If Simul asks, **Review** opens with the recommendation selected. Choose **Send** to accept, or change a choice using the tabs.
Return in the reply field accepts the recommendation. **Cancel**, Esc, a second tap on the context line, or editing the draft cancels the send.
Your message stays in the field. If Simul proceeds without asking, point at the icon above the field for the recommendation.

### When Simul asks

Choose when Simul asks in [**Settings → Replies → Ask about the summary**](settings.md#cold-cache).
On **Review**, **Always follow the recommendation** accepts the current recommendation and selects **Never** for future sends.

## A cold agent without a summary

Open the cold warning to compare shake, snapcompact, compact, or handoff.
Each role in omp's Ctrl+P cycle has a tab with its prices; the agent's own role comes first.
On another role's tab, a choice switches the role first, and the agent stays on that role. **Switch only** switches the role and runs nothing else.
There is no full context to restore from a summary. Each choice runs immediately; sending a reply never waits for the panel.
Tap outside the panel, tap ×, or press Esc to close it.

[**Settings → Replies → Cold cache warning**](settings.md#cold-cache) sets the price at which the warning appears.
With no catalog price, the warning starts at 100K tokens. At least one choice must save 20% compared with sending as is.
An undoable summary always offers choices, regardless of this setting.

## Read the prices

Simul uses omp's catalog prices for the current model and each role. With no omp running, it keeps the last prices.

| Cold input | How to read the estimate |
| --- | --- |
| Anthropic, one-hour cache | A cache write costs twice the input rate. |
| Anthropic, five-minute cache | A cache write uses the catalog's cache-write rate. |
| OpenAI | The estimate uses the input rate. |
| Long context | The estimate uses the long-context tier if the catalog provides one. |
| Zero or missing price | The row shows tokens instead of dollars. |

Prices and context sizes are estimates. They do not guarantee a bill or a fit in the model's context window.
