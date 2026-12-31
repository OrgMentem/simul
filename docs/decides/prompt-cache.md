# The prompt cache and cold returns

A model provider keeps the input a model has already read, the system prompt,
tools and conversation, in a prompt cache. While the cache is warm, the next
call reads that context at the cache-read rate, a fraction of the input price.
Once it goes cold, the next call writes the whole context again, often the
largest cost of a turn on a long session. Simul tracks when each agent's cache
expires and puts expiring agents first in [the queue](queue.md). With omp,
Simul also prices what a reply to a cold agent could carry, keeping,
shortening or restoring the context, and recommends one.

## How long the cache lasts

The [cache line](../guide/agents-view.md#cache-line-how-much-time-remains)
shows the share of the lifetime left, and the
[bar item](../guide/bar-and-hotkey.md) and [widget](../guide/widget.md) show
the same states:

- **Warm:** more than a quarter of the lifetime remains.
- **Expiring:** the cache is in its last quarter.
- **Cold:** the deadline has passed, or the model cannot reuse its input.
- **Unknown:** Simul lacks the lifetime or the time of the last cache use.

The lifetime is the latest one omp reports for the provider; a turn that
reports both five minutes and an hour counts as five minutes. Without a
report, Simul estimates:

- Anthropic: 5 minutes.
- OpenAI: 30 minutes for GPT-5.6 and later, 5 minutes for other or
  unrecognised models.
- Google: 3 minutes.
- OpenRouter: the provider named in the model, so `openai/gpt-5.6-sol` uses
  the OpenAI estimate.
- Other providers: unknown.

The clock restarts at the start of each request that reads or writes the
cache, a successful background refresh included. A failed refresh does not
extend the deadline, and a confirmed miss without a write makes the cache
cold. A non-omp agent with no linked transcript counts from when it stops or
waits; an omp agent Simul cannot match to its transcript shows **Unknown**.

## Idle compaction

omp can compact an idle agent, so the next reply writes a small context
instead of a large one. omp compacts only an agent that is at or above the
token threshold and does not wait for an answer. It never compacts an agent on
OpenAI Codex's own endpoint, whose cache does not expire.

omp 19.5 takes the methods from **Idle Compaction Method Order** and runs them
in two steps:

- **While the cache is warm**, on a timer: server compaction, handoff and soft
  compaction, which need the cached context. With a one-hour cache the timer
  fires about six minutes before expiry; with a shorter cache, after the delay
  you set. Unless omp refreshes it, a five-minute cache has expired when the default
  delay of 300 seconds ends, and the summary reads the whole context as a miss.
  A shorter delay avoids that. omp sets the timer only when the first method that the model can
  run is one of these.
- **Once the cache is cold**, before your next send: Spotlight, Shake,
  Smolscan and Snapcompact. Spotlight and Smolscan use your message to choose
  what to keep.

In each step omp tries the methods in order and uses the first that runs. It
skips a method that the model cannot run: server compaction where the
provider has none, Snapcompact on a model without image input. omp's default
order, `spotlight, shake`, has no timer step.

Idle compaction is on by default; the threshold defaults to 200,000 tokens
and the delay to 300 seconds. Running agents pick up a change made in omp's
`/settings` › **Context** › **Compaction** or from a shell:

```sh
omp config set compaction.idleThresholdTokens 200000
omp config set compaction.idleTimeoutSeconds 300
omp config set compaction.idleMethodOrder '["remote","smolscan","snapcompact","shake"]'
```

To turn it off:

```sh
omp config set compaction.idleEnabled false
```

[**Settings › Replies › Idle compaction**](../guide/settings.md#cold-cache)
shows what Simul last read from omp; a dash means omp has not reported it yet.
Its key draws the card's cache line in pieces and names the methods of each
step in omp's order: the timer's at the mark, the rest at cold.

The timer step keeps the old context. When server compaction wrote the
summary, Simul can restore the full context until you send. The original
conversation keeps its own cache deadline, so a reply can still use the full
context at the cache-read price. The cache line shows that window as a dashed
stretch after the planned compaction. After an idle handoff or another
method, Simul offers no restore.

![The cache line with a mark at the planned compaction time](../assets/screenshots/idle-compact-wide-dark.png)

The context note above the reply field tracks the same events:

| Note | Meaning |
| --- | --- |
| `compacts in 9m` | omp plans to compact in nine minutes, with the first method of the timer step (its title names it). The countdown appears in the cache's last quarter. |
| `compaction due` | omp has reached the planned time. A draft in omp's own editor can delay compaction. The note goes when the cache expires. |
| `compacted 420K→37K · full context 5m` | omp shortened the context to 37K tokens; the full context stays cached for about five more minutes. |
| `summary 420K→37K` | The full context's cache has expired too, so the next send pays for input again. |

![A context note that shows how much cache time remains after compaction](../assets/screenshots/idle-compacted-wide-light.png)

A manual `/compact`, or a compaction at the context limit, cannot be undone:
the cache line disappears and the next reply uses the summary.

### Snooze before compaction

A [snoozed card](../reference/menus.md#change-an-agents-state) whose wake time
falls after the planned compaction wakes before it instead, so you can still
reply on the full context. With a one-hour cache, a compaction icon beside `7`
means the card wakes seven minutes before expiry. After that wake time the
card no longer offers **Snooze**.

## What each choice costs

Prices come from omp's model catalogue, for the model the reply will run on.
A cache miss costs the input rate on OpenAI and on models without a positive
write rate, twice the input rate for a one-hour Anthropic write, and the
cache-write rate otherwise. Above a model's long-context threshold the
long-context rates apply. A model with no input price shows tokens instead of
dollars.

| Choice | Context and first send |
| --- | --- |
| **Keep the summary** | A miss on the summary. |
| **Full context (cached)** | A read of the original context, on the same model with at least 30 seconds of cache left. |
| **Full context** | A miss on the original context. |
| **Snapcompact** | A miss on ≈49%. Restores the original if needed, then shortens it without a model call; if snapcompact refuses after a restore, Simul tries `/shake`. |
| **Shake** | A miss on ≈42%, but not under omp's 64K target. Moves large tool output to files the agent can read back, without a model call. |
| **Summary** | A summary call that reads the context and writes about 5K tokens (a handoff 8K), then a miss on what it leaves: about 50K for the provider's summary, 61K for omp's local summary and 47K for a handoff. |
| **Spotlight**, **Smolscan** | A miss on omp's 64K target. Smolscan also pays a call of at most 64K on the `smol` role's model, and its figures are ceilings (**≤**); Spotlight's service shows no price. A context at or under 64K disables both, unless one is omp's own default: they have nothing to do. |
| **Send as is** | A miss on the whole context. |

In **Before your message**, **Shake**, **Summary**, **Spotlight**,
**Smolscan** and **Send as is** appear only when no idle summary waits for your
next send. **Full context** and **Snapcompact** are disabled when they would
not fit the model's window. **Snapcompact** stays available when it is the
recommendation or omp's own default. A smaller context also costs less on every later cache read.

The sizes are medians from 14,704 omp session files of one user, so each shows
with **≈**. A summary leaves a size that hardly follows the context it
replaced: the provider's summary left 30K to 80K. Snapcompact kept 35% to 55%
and Shake 33% to 46%. Every cost runs through your next reply: the method's
own call, then the send of what it leaves.

A summary's call reads the whole context. On a cold cache the provider's
summary writes it at the provider's short-lived cache rate, and omp's local
summary sends it as new text at the input rate. On a warm cache the call reads
the cache, but that read can miss: 78 of 175 summary calls on one model read
only the start of the context and wrote the rest. **Compact context** therefore
shows a warm summary's cost as a range, from a read that hits to one that
misses.

On a context that stands on an earlier summary, **Snapcompact** draws the
summary's text and the turns since as images, and keeps about 32% (44% on
omp's local summary). An OpenAI server summary has no text to draw, so Simul
estimates 49% there. Only OpenAI's own models can read that summary: see
[After a switch of model](#after-a-switch-of-model). omp refuses a result
that does not shrink the context, so it never grows it. At or under omp's
64K target, the row shows no size, because no run that small was measured,
and **Shake** drops only output that omp marks as unused. **Snapcompact instead**, after omp's idle summary, is
different: it restores the full context first, so it can be larger than the
summary.

### After a switch of model

Only the provider that wrote an OpenAI server summary can read it. When you
switch such a session to another provider's model, for example from GPT to
Claude, omp sends that model what the summary replaced: an older summary that
it can read and the turns since, or all the turns. A context of 98K on GPT can
be more than 600K on Claude.

- Before the switch, the **Model** panel shows the price on the other model
  with **≥**: the context there is at least as large as now, and Simul cannot
  tell how much larger.
- After the switch, the context line and the sheet show the real size. A note
  in the sheet says that the model cannot read the summary.
- A switch back uses the summary again. The **Model** panel then shows **≤**
  for models of that provider, and does not mark them **too small**.
- The panel shows **–** when it cannot tell. That is so for a model that Simul
  has no price for, and when omp has not said which of the summaries a model
  can read. In a session with OpenAI server summaries from two providers, it is
  also so for a model that may read another one than the current model.
- After Snapcompact on the other model, omp still gives the first model's size
  as the one before it. When that is smaller than the result, the conversation
  shows only the size that Snapcompact left. When it is larger, both show, and
  the first one is too low.

### Which summary Simul runs

The sheet has one **Summary** row. Simul picks omp's command from the facts:

| The agent | Command | Why |
| --- | --- | --- |
| Working | `/handoff` | It runs beside the turn. |
| The provider has server compaction | `/compact remote` | The provider reads the cached context. |
| Warm cache, no server compaction | `/handoff` | It reads the cached context; omp's local summary would send the transcript again at the input price. |
| Cold cache, no server compaction | `/compact remote` | omp falls back to its local summary by itself. |

Server compaction is omp's own answer for the session's model. In **Compact
context**, text in the reply field goes with the summary as its focus, unless
the field also holds an image.

## How Simul recommends

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/cold.svg"
</div>

### While the full context is cached

The recommendation needs no model call and no draft:

- At 70% or more of the model's window, the summary wins, to leave room. At
  69%, cost decides.
- Cost compares the first send with later cache reads. When the summary never
  recovers its extra cost, or the last task took fewer calls than the
  break-even, cached full context wins.
- Otherwise the summary wins, and Simul shows when it pays off.

### After the cache expires

Restoring is on the table only with a draft and an original context under
450K tokens. Simul checks in this order:

1. A judge model estimates the probability that your message needs a decision
   or plan the summary left out. At 0.40 or higher, **Snapcompact** wins.
2. Simul counts what share of identifiers from the last 20 user and assistant
   messages the summary keeps: names, paths, hashes, issue numbers. Below 30%
   cover, **Snapcompact** wins for a draft of 40 characters or more, unless
   the draft is a status question or a go-ahead such as `yes`, `ship` or
   `continue`.
3. Otherwise the summary wins; for a status question, the reason says that the
   summary covers it.

The judge is omp's global `judge` role, or `typesafe/jev-1.14` through
OpenRouter when no global selector is set. With a `judge` model that does not
support TypeSafe decisions, Simul sends nothing and uses the identifier check.
With no verdict in eight seconds,
the identifier check decides alone. Uncached full context is never
recommended. [Privacy](../reference/privacy.md#cold-return-recommendations)
lists what the judge receives.

### When Simul asks

For an idle agent with a summary and no plan,
[**Settings › Replies › Ask about the summary**](../guide/settings.md#cold-cache)
decides whether a send asks first:

- **Always** opens **Before your message** with the recommendation as its verdict.
- **When unsure** asks when the judge gave no verdict, when its probability is
  from 0.35 up to but not including 0.45, and each time the full context is
  still cached, unless a restore of that summary failed; otherwise it follows the recommendation.
- **Never** follows the recommendation.

A model or role change while the judge runs makes every mode ask. When
Simul restores or shortens the context without asking, the reply icon shows
that.

## Before your message

A cold context note, such as `summary 420K→37K` or `cold 410K`, opens
**Before your message**. You decide before you write; the pick runs with your
next send.

![The sheet for choosing what context a reply uses](../assets/screenshots/cold-drawer-wide-dark.png)

The sheet opens with a verdict: what happens before your next message.
Without an idle summary, it also gives the cost against sending as is. Under the verdict:

- A tick names the choice that already stands for the next send. After omp's
  idle summary, a recommendation that no plan has saved gets a button; the
  button saves it as the plan.
- **Other choices** opens one row for each choice. A row has a bar and a size
  for the context after, and one cost. A tap picks it. A row's tooltip says
  what it keeps.
- **ⓘ** opens a panel that plots the choices, cost against the context after,
  and says what each one keeps.

After omp's idle summary, the choices are **Keep the summary**, **Full context**
(at the cache-read price while at least 30 seconds of full cache remain) and
**Snapcompact**. The recommendation has a badge and is the verdict, with its
reason. A pick is a plan such as `on send: snapcompact`, and the next send
applies it without asking. If the pick then costs more than 1.5 times what it
did, the send asks again. A new summary or a reload clears it. If a restore
fails, the send stops, the draft stays and the card says why.

A step such as **Snapcompact** runs before your message goes. The card leaves
**Needs you** when the step starts, as at any reply, and the next card opens.
If the step or the message fails, the card comes back with the reason, and
your message stays in the field.

When a send waits on the choice, a button takes the verdict's choice and
sends. `⏎` in the reply field does the same; a tap outside, `esc` or a draft
edit cancels the send and keeps the draft. So does an image, a long paste or a
quote that goes into the field. A quick reply or another message from the card
takes the waiting message's place: its text stays in the field, which says
that it did not go.

The recommendation follows the facts while the sheet is open, for example when
the full context's cache expires or the model changes. The cache is per model,
so another model has no cached full context. A `⏎` or tap just after the words
or a price on the sheet change sends nothing, and the sheet says so: read it,
then press again. A sheet that opens by itself, after the judge's answer, also
takes no press for its first half second.

## Cold agents without a summary

An omp agent whose cache expired without idle compaction can show a cold
warning such as `cold 410K`. It appears only when some choice saves at least
20% against sending as is, and sending as is costs at least the
[**Cold cache warning**](../guide/settings.md#cold-cache) amount; **Off**
turns warnings off. For a model with no price, the warning starts at 100K
tokens.

With idle compaction on, omp itself compacts such an agent before your next
send if its context is at or above omp's token threshold, with the first usable method of the cold step (see
[Idle compaction](#idle-compaction)). The context note then names it, for
example `before send: smolscan`, and **Before your message** names it in its
verdict and marks it **omp default**. The choices are of three kinds:

- **Keeps every turn:** Snapcompact and Shake, with no model call.
- **Uses your message:** Spotlight and Smolscan keep what your message needs.
- **A summary:** one **Summary** choice (see [Which summary Simul runs](#which-summary-simul-runs)).

**Send as is** skips omp's compaction for this send. When omp does not compact
the agent itself and a method with no model call costs less, the verdict names
that method and a button takes it.

![The ⓘ panel of the compaction sheet: the choices as a plot](../assets/screenshots/compact-info-wide-dark.png)

Smolscan asks the model of omp's `smol` role which turns to keep, so its
result depends on that model. The sheet names the model. It shows Smolscan's
size and cost with **≤**: omp's 64K target is a ceiling, and a run can end far
under it. Simul never recommends Smolscan; the **omp default** badge shows
only when your own idle order puts it first.

A pick other than omp's default holds your next send: Simul runs the pick's
command, cancels omp's own compaction for that send, then sends the message.
The pick serves one send in that session. The card leaves **Needs you** when
the command starts. If the command fails, the card comes back and the message
stays in the field. A pick of omp's default clears the pick.
[Known limits](../reference/limits.md#cache-compaction-and-cold-returns)
covers how far to trust prices and fit estimates.

## Compact context

**Compact context…** in a card's menu, or the **ⓘ** in a warm card's
[Context panel](../guide/agents-view.md#context-panel-size-cost-and-compaction),
opens the same sheet for what runs now. Its choices are **Summary**, the
two methods with no model call and **Leave as is**. Each cost runs through the
next send, so you can weigh a method against doing nothing. On a warm cache
the next send as is costs only a cache read, and the verdict says after how
many turns a summary pays back: compact a warm context for room, not for cost.

A warm cache or a working agent recommends the summary; a cold cache
recommends Snapcompact, or Shake for a model without image input. A context
at or under omp's 64K target gets no recommendation: no method gains much
there. Notes under the verdict say when omp compacts the context by itself,
that a command picked while omp asks a question runs after you answer, and
which text of the reply field goes with a summary as its focus.
