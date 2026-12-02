# Cold agents and compaction

*Needs omp.*

Use the context note to choose what your next reply uses after eligible
idle compaction. See [The prompt cache](../concepts/prompt-cache.md)
for what the model can reuse.

## Check whether idle compaction is on

Open [**Settings → Replies → Idle compaction**](settings.md#cold-cache).
**On** shows the token threshold, the one-hour timing and the preferred
method. **Off** means omp keeps the full context while idle. A dash
means Simul has no setting from omp yet.

1. Open `/settings` in omp. The settings list opens.
2. Choose **Context** to see **Idle Compaction** and its threshold and delay.
3. Change the setting there. Running omp agents pick up the change.

omp can compact an idle agent at the token threshold or above. It skips
agents waiting for an answer and agents on OpenAI Codex's own endpoint.
With a one-hour cache, omp can compact about six minutes before expiry.
With a shorter cache, it uses the delay you set. If the cache expires
first, Simul shows no compaction mark.

### Read the cache line

When Simul knows the lifetime, the cache line shows the share that remains.
Point at the line to see the time left. [The Agents view](agents-view.md#cache-line-how-much-time-remains)
explains the solid and dashed stretches. If there is no line, do not
count on a cached reply.

![The cache line with a mark at the planned compaction time](../assets/screenshots/idle-compact-wide-dark.png)

A manual `/compact` or a compaction at the context limit removes the
line. Your next reply then uses the summary.

### Read the note

Open the card and read the context note above the reply field.

| Example | Meaning |
| --- | --- |
| `compacts in 9m` | The countdown appears in the last quarter. omp plans to compact in nine minutes. |
| `compaction due` | omp has reached the planned time. A draft in omp's editor can delay compaction. |
| `compacted 420K→37K · full context 5m` | omp has shortened the context to 37K tokens. The full context remains cached for about five minutes. |
| `summary 420K→37K` | The warning colour means the next send pays for input again. Select the note to see the choices. |

![A context note that shows how much cache time remains after compaction](../assets/screenshots/idle-compacted-wide-light.png)

### Snooze before compaction

When you [snooze a card](../reference/menus.md#change-an-agents-state),
Simul brings its wake time forward if it would fall after compaction.
With a one-hour cache, a compaction icon beside `7` means the card wakes
seven minutes before expiry. Once that wake time passes, Simul no longer
offers **Snooze** for the card.

## Reply while the full context is still cached

After eligible idle compaction, use the drawer to choose a context.

1. Select the note. **Context** opens with at least 30 seconds left.
2. Choose a context. If available, **Full context (cached)** opens **Review**.
   **Summary** opens the next step.
3. Answer any remaining steps to reach **Review**.
4. Choose **Done** to save a plan or **Send** to send a waiting reply.

With **Full context (cached)**, Simul restores the conversation before
it sends your reply. Simul can warn when the full context leaves little room.
The summary leaves more room. It can cost more at first and less later.
Compare the costs now and on later turns. Only the current role gets the cached price.

Without a plan, Simul can open **Context** when you send. With
[**Never**](settings.md#cold-cache), it follows its recommendation.
A saved plan takes priority. With less than 30 seconds left, Simul
treats the cache as cold. A reply in omp's pane uses the summary.

## Read the cold summary line

Select a note such as `summary 420K→37K` to open the drawer. The numbers
compare the old context size with the summary size. The note appears on
an idle agent if omp can undo its latest idle server compaction on this branch
and you have not sent a message since that compaction.

![The drawer for choosing what context a reply uses](../assets/screenshots/cold-drawer-wide-dark.png)

### Choose a role

If **Role** appears, compare the model, thinking level and summary
price. The `(current)` role comes first. Simul shows other roles
from omp's cycle if their models appear in its catalogue.

**Method** uses the chosen role's prices. A switch uses cold prices,
even on the same model. The agent stays on that role after the send.

### Choose a method

In **Method**, compare what your next reply can use:

- **Keep the summary** continues from the current summary. The row can
  say **Cheapest** or **Most room**.
- **Snapcompact** restores the conversation and shortens it without
  a model call. It keeps most detail. If snapcompact refuses, Simul
  tries `/shake` to cut tool results and large blocks without a model call.
- **Full context** restores the conversation from before compaction.

Choose a method that fits the model's context window. `≈` marks an estimate.

### Read the recommendation

Look for **Recommended** and the reason on the row. **Review** compares
your choice with the recommendation. With the full context still
cached, Simul uses cost, room and the length of the last task.
It can recommend a choice even when the reply field is empty.

For a cold reply with no plan, Simul checks whether your message needs
details the summary left out. It can use the judge model for this check.
With no draft and no cached choice, Simul shows no recommendation.
See [Privacy and data](../reference/privacy.md) for what the judge receives.

### Pick first, then send

Use the drawer to make a plan for your next reply.

1. Select the context note. The drawer opens.
2. Choose a row in each step. Each choice advances to the next step.
3. Check the context, role, room and cost on **Review**.
4. Choose **Done** to save the plan. The note can show `on send: snapcompact · smol`.
5. Send your reply. Simul runs the plan first.

Select the note again to change the plan. Point at the icon above the
field to see what runs. If Simul cannot switch roles or prepare the
context, it stops and keeps the draft. The card says why a role switch
stopped. A new summary or reload clears the plan.

### Send with no plan

If Simul asks before sending a cold reply, it opens the drawer.
**Review** opens with the recommendation selected if that choice fits.

1. If you need to change a choice, select its step tab. The tab opens that choice.
2. Answer each step with no selection. Simul makes **Send** available when your choices fit.
3. Choose **Send** on **Review**. Simul runs the choices and sends the reply.

Return in the reply field accepts the recommendation. **Cancel**,
`esc`, another selection of the context note, or a draft edit cancels
the send and keeps the text. If Simul sends without asking, point at
the icon above the field, if it appears, to see its choice.

See [**Settings → Replies → Ask about the summary**](settings.md#cold-cache)
to choose when Simul asks. **Always follow the recommendation** on
**Review** accepts this recommendation and sets **Never** for later sends.

### Use the keys

With the drawer open and no field taking the keys, use `↑` and `↓` to
move between rows. Use `←` and `→` to change steps. Press `⏎` or a row
number to choose a row and advance.

On **Review**, `⏎` saves the plan or sends a waiting message. Press `esc`
to close the drawer and cancel a waiting send. **Hide** closes the
drawer when no send waits. See [Simul keys](../reference/keys.md) for
other card keys.

## A cold agent without a summary

Open the cold warning to prepare an agent's context before you reply.

1. Select the warning, such as `cold 410K`. The panel shows the choices.
2. If the panel shows role tabs, select one. The panel shows that role's prices.
3. Choose a row. **Keep as is** leaves the context unchanged. **Shake**,
   **Snapcompact**, **Compact** and **Hand off** run when you choose them.

A choice on another tab switches the role first. The agent stays on
that role. **Switch only** changes the role without compaction.
The panel does not hold replies. Select **×**, press `esc`, or select outside to close it.

Use [**Settings → Replies → Cold cache warning**](settings.md#cold-cache)
to set the cost that shows a warning. Simul looks for a choice that saves
at least 20%. With no price for the current model, the warning starts
at 100K tokens. This setting does not hide the choices for a summary
that omp can undo.

## Read the prices

Read the costs as estimates from omp's model catalogue. A row shows
tokens instead of dollars if the input price is zero or missing.

Simul uses the input rate for OpenAI or when the catalogue gives no
positive cache-write rate. With a positive cache-write rate, a one-hour
Anthropic cache write costs twice the input rate in the estimate.
A five-minute Anthropic cache write uses the catalogue's cache-write
rate. Above the model's long-context threshold, Simul uses its
long-context rates if available.

Estimates do not guarantee the bill or that the context fits.
See [Known limits](../reference/limits.md#cache-compaction-and-cold-returns)
for when prices can be missing or stale.
