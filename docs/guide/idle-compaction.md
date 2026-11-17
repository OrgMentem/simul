# omp's idle compaction

omp can compact an idle agent shortly before its prompt cache goes cold.
It replaces the long conversation with a summary while the cache is still warm, so the summary costs little.
Agent Radar shows when that happens and what it means for your next reply.

This page applies when idle compaction is on in omp.
It is off by default.
Without it, nothing on this page shows.

## Check whether it is on

Open **Settings → General** in Radar (`,`).
The **Idle compaction** row says **On** or **Off**.
When it is on, one sentence gives omp's own values: the token threshold, the time before cold, and the method omp tries first.
Under it, a key shows each piece of the cache line.

![Settings → General: the Idle compaction row](../assets/screenshots/idle-settings.png)

Radar has no setting of its own for it: it follows omp.
To change it, use omp: `/settings` › **Context** › **Idle Compaction**, with **Idle Compaction Threshold** and **Idle Compaction Delay** beside it.
Every running omp reloads the change within a second, and Radar follows.

omp compacts an idle agent only when all of these hold:

- Idle compaction is on.
- The agent's context has at least the threshold (default 200K tokens).
- The agent is idle, not waiting on a question.
- Its cache can expire. OpenAI Codex keeps its cache, so omp never compacts it while idle.

On a one-hour cache (Claude on a subscription), omp compacts 6 minutes before the cache goes cold.
On a shorter cache, it compacts after the delay (default 5 minutes after the turn).
A 5-minute cache is cold by then, so its card shows nothing.

## Read the cache line

A needs-you card's top edge is its cache line.
Its fill is the time left until the cache goes cold: grey, then red in the last quarter.
When omp will compact the agent before then, the stretch of the fill from omp's compaction point to cold is **dashed**, and a small mark stands at the point.

![A card before omp's compaction: its cache line dashed from the mark to cold](../assets/screenshots/idle-compact-wide-dark.png)

The colour still says only how close cold is.
The dashes say what a reply finds there: the full context, cached behind a summary.

| The line | What it means | A reply from Radar |
| --- | --- | --- |
| Solid | The full context is the agent's context, and it is cached. | Reads the cache. Cheap. |
| Dashed, past the mark | omp has compacted it, or will by then. The full context is still cached. | Restores the full context first, then sends. Cheap. |
| No line | The cache is cold. | Shows the cold choices first. |

When omp compacts an agent while you look, omp's compaction icon (✦, the wand on omp's own context meter) springs from the mark once.
At the same moment the context line at the foot of the open card drops to the summary's size.
After that, the dashed stretch runs on alone until cold, and the mark stays where the compaction fell.

Only omp's idle compaction keeps the line.
After any other compaction, such as your own `/compact` or omp's compaction at its context limit, the card has no line, as for a cold cache.
The full context stays cached for a while, but Radar restores it only after omp's idle compaction.
A reply then goes on from the summary, which is not cached yet.

## Read the note

The open card's context line, above the quick replies, has a note on its right.
Most of the time it names the model.
With idle compaction it can say:

| Note | When |
| --- | --- |
| `✦ compacts in 9m` | In the cache's last quarter, before omp compacts the agent. |
| `✦ compaction due` | omp passed its point but has not compacted yet. omp waits while a draft sits in its own editor. |
| `✦ compacted 420K→37K · full context 5m` | After the compaction, while the full context is still cached. The note is grey: nothing costs more yet. The time counts down. |
| `summary 420K→37K` | A send now pays for the cache again. The note is orange, the cold warning. |

After the compaction, a tap on the note opens the choices.

![A card a minute after the compaction: the dashed stretch alone, and the grey note](../assets/screenshots/idle-compacted-wide-light.png)

On a phone the note sits in the same place; the header keeps its room for the title.

![The same card on a phone](../assets/screenshots/idle-compacted-phone.png)

## Reply after the compaction

- **While the full context is still cached** (the note counts it down): reply in Radar as usual.
  Radar restores the full context first, then sends your message, unless it fills 70% of the model's window or more: then the choices open and your message waits.
  The row over the field reads `Restoring the full context, then sending`.
  The restore reads the cache: a probe on 2026-11-17 read 125,951 tokens from the cache and wrote 60.
  With less than 30 seconds left, Radar treats the cache as cold.
  A choice you picked in the choices first still wins.
- **After the old deadline**: the cache is cold.
  The choices compare keeping the summary, snapcompact and the full context, each with its price.
  Pick one before you send, or Radar asks when you send.
  See [Cold returns](cold-returns.md).
- **In omp's own pane**: omp goes on from the summary.
  Radar restores the full context only for a reply sent from Radar.

## Snooze

A snoozed card wakes before omp compacts the agent, so you see it while its full context is still the agent's.
A wake time later than the compaction moves to the whole minute before it: 7 minutes before cold on a one-hour cache.
The wake row then shows that one time as a chip with the compaction icon (`✦7`), in place of the shorter times.
A card closer than that to its compaction offers no snooze.

## Limits

- omps started before Radar 0.149.0 run an older feed writer. Radar shows no compaction point for them until they restart.
- Radar cannot see a draft in omp's own editor. omp waits then, and the note says `compaction due`.
- The icon plays only when Radar sees the compaction within 6 seconds of it.
- Before the compaction, the mark follows omp 18.22's timing. A later omp that changes it moves the compaction, not the mark. After the compaction, the mark stands where it fell.

[The prompt cache](../concepts/prompt-cache.md#omps-idle-compaction) has the rules behind the timing, and [Limits](../reference/limits.md) has the other limits.

!!! tip "Watch it without waiting"
    In a fixture sandbox, the palette command **Fixture scenario: idle-lapse** plays "Split the importer" from 17 minutes left to cold in 45 seconds, through the compaction.
    Run the command again to watch it again.
    **Fixture scenario: idle-compact** shows each state at once.
    See [Trying it without touching your Tern](../contributing/sandbox.md).
