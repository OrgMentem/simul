# How the queue is ordered

Use the **Needs you** lane to choose which agent to visit next.
Other controls follow the same queue order:

- On the Mac, Linux and Windows, the [palette jumps for agents that need you](../reference/palette.md) and the [widget](../guide/widget.md) follow the queue.
- On the Mac, the [bar item and hotkey](../guide/bar-and-hotkey.md) also follow the queue.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/queue.svg"
</div>

## Which lane?

Select a lane in the [Agents view](../guide/agents-view.md#read-the-lanes)
to see its cards. The table shows which agents can appear in each lane.

| Lane | Who appears there | Order |
| --- | --- | --- |
| **Needs you** | The agent needs input, Tern no longer draws its pane or its turn has finished. | Cache state first. See [Order within Needs you](#order-within-needs-you). |
| **Working** | The agent is working or can still get a reply from another agent at work. | Simul sorts by when the current state began, earliest first. For a context handoff, it uses when the handoff began. |
| **Idle** | Other agents, including agents you dismiss or snooze. | Warm and expiring caches come first, by earliest deadline. Snoozed cards with cold or unknown caches come next. Of the rest, the most recently idle agent comes first. |

A [crew](../guide/crews.md) shares one card. If any crew member needs you,
the card appears in **Needs you**. The crew member who comes first in the
queue sets the card's place. If nobody needs you but a crew member is in
**Working**, the card appears in **Working**. Otherwise, it appears in **Idle**.

Waiting for another agent does not create a crew. If a receiver never
starts on a message or finishes without the expected reply, Simul can
show the sender in **Needs you**.

When the agent whose message began the turn takes or queues a reply,
the agent that sent the reply can move to **Idle**. This can happen even
after a failed or blocked turn.

A snoozed card can keep its **Needs you** header in **Idle**.
See [The Agents view](../guide/agents-view.md#open-a-card) to recognise
a dismissed card.

## Order within Needs you

Read the cache state to see why a card comes first. A warm
[prompt cache](../concepts/prompt-cache.md) lets the model reuse earlier
input. Simul can put a report with a warm cache ahead of a question
from an agent with a cold cache.

Start at the top of the table. If two cards tie, compare the next row that
applies.

| Key | Which agent comes first? |
| --- | --- |
| 1. Cache state | Expiring, then warm, then unknown, then cold. |
| 2. If both caches are expiring or both are warm | The agent with the earlier cache deadline. |
| 2. If both caches are unknown or both are cold | The agent with the lower [reason weight](#reason-weights). |
| 3. Time waiting | The agent that has waited longer. |
| 4. Pane number | The agent with the lower pane number. |

## Reason weights

Read the reason on the cards when both caches are unknown or both
are cold. The lower weight comes first.

| Weight | Reason |
| --- | --- |
| 1 | Tern no longer draws the pane, an omp dialog is open or the agent waits for input. |
| 2 | The agent asks you to decide, answer a question or sign in. |
| 3 | The card says **offers** or **do**. |
| 4 | A to-do is blocked or the turn failed. |
| 5 | The receiver has not started on a message, an expected reply did not arrive or the agent awaits someone else. |
| 6 | The agent reports that it is done or the turn finishes without a more specific reason. |

An offer to act with your permission has weight 2 if the classifier calls
it **decide**.

A decision, a question or a request to sign in takes precedence over a
step in the same turn. If the agent only asks you to wait, see
[what the classifier shows](index.md#what-changes-on-the-card).

To see agents from other windows in the same order, turn on
[**All windows**](../guide/settings.md#display) in **Settings → Display**.
When Simul follows Focus, it can hide cards without changing their order.
See [Follow the Focus](../guide/spheres-and-focus.md#follow-the-focus).
