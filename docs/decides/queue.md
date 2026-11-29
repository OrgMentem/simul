# How the queue is ordered

The **needs you** lane shows which agent to visit next. The hotkey, the
bar item, and the widget follow the same order as the Agents view.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/queue.svg"
</div>

## Which lane?

Simul places crews first. An agent waiting for a working partner sits
under that partner in **working**. If nobody took a handoff or the
receiver finished without replying, the sender needs you. An agent that
replied to the agent whose message started its turn moves to idle, also
while that agent still works: the report went to that agent, not to you.

| Lane | Who appears there | Order |
| --- | --- | --- |
| Needs you | An agent needs input, Tern no longer draws its pane, or its turn finished. | Cache state first; see below. |
| Working | An agent is working or waiting for a working partner. | Longest working first. |
| Idle | Other agents, including agents you dismissed or snoozed. | Warm caches first by deadline, then cold caches, newest first. |

A dismissed or snoozed card keeps its needs-you header in idle.
For the card labels, see [Why an agent needs you](index.md).

## Order within needs you

Read the keys in order. Use the next key only to break a tie.

| Key | Which agent comes first? |
| --- | --- |
| 1. Cache state | Expiring, then warm, then unknown, then cold. |
| 2. Within expiring or warm | The cache with the earliest deadline. |
| 2. Within unknown or cold | The reason with the lowest weight in the table below. |
| 3. Time waiting | The agent that has waited longest. |
| 4. Pane number | The lower number. |

The [prompt cache](../concepts/prompt-cache.md) lets a model reuse earlier
context. The clock estimates how long that cache will last. In its last
quarter, the state changes from warm to expiring. A warm agent near its
deadline comes before a cold agent, even when the cold agent has a question.

In the Agents view, the open card keeps its place while it stays open.
When its cache or reason changes, the other cards move around it. Every
card that was above it stays above it. The open card moves to its true
place after you open another card. The hotkey, the bar item, and the
widget always use the true order.

## Reason weights

These weights apply only when comparing two unknown caches or two cold caches.

| Weight | Reason |
| --- | --- |
| 1 | Tern no longer draws the pane, an omp dialog is open, or the agent waits for input. |
| 2 | The agent asks a question, requests information, or needs a sign-in. |
| 3 | The agent makes an offer, suggests a step, or asks you to wait. |
| 4 | A to-do is blocked, or the turn failed. |
| 5 | A handoff never started, a reply never came, or the agent awaits someone else. |
| 6 | The agent reports that it is done, or the turn finished without a more specific reason. |

If a turn includes both a step and a question, the question sets the
weight. A step or a request to wait, without a question, weighs as an offer.

[**Settings → Display → All windows**](../guide/settings.md#display)
applies the same order across windows. [Shown areas and Focus](../guide/areas-and-focus.md)
can hide agents without changing the order of the ones you see.
