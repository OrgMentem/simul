# How the queue is ordered

Simul puts agents that need your attention in **Needs you** and sorts them by
[prompt cache](prompt-cache.md) state first. The [palette jumps for agents
that need you](../reference/palette.md) and [widget](../guide/widget.md) use
that order on the Mac, Linux and Windows. So do the Mac's
[bar item and hotkey](../guide/bar-and-hotkey.md).

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/queue.svg"
</div>

## Which lane?

| Lane | Who appears there | Order |
| --- | --- | --- |
| **Needs you** | The agent needs input, Tern no longer draws its pane, its turn has finished, or it works but waits for you to act outside the chat (a [mid-turn request](index.md#requests-while-an-agent-works)). | Cache state first. See [Order within Needs you](#order-within-needs-you). |
| **Working** | The agent is working or can still get a reply from another agent at work. | Simul sorts by when the current state began, earliest first. For a context handoff, it uses when the handoff began. |
| **Idle** | Other agents, including agents you dismiss or snooze. | Warm and expiring caches come first, then snoozed cards with cold or unknown caches, then the rest. See [Order within Idle](#order-within-idle). |

A [crew](../guide/crews.md) shares one card. If any member is in **Needs you**,
the card appears there at the place of its first member in the queue.
Otherwise, the card appears in **Working** if any member is in **Working**,
or in **Idle** if none is.

An agent wait does not create a crew. Simul checks messages before it uses
the sender's own lane. It skips this check if the sender is working,
handing off context, waiting for input, dismissed, parked or exited.
It also skips the check if Tern no longer draws the sender's pane.

- A message at least 60 seconds old can put the sender in **Needs you**
  as **not started** if the receiver has not taken it. This does not apply
  while the receiver works or waits for input.
- Otherwise, a message that expects a reply keeps the sender in **Working**
  while it awaits delivery. This also applies to a shell message with no
  explicit reply expectation if the sender sends it back to its turn sender.
  A message that waits for an agent whose question you dismissed or snoozed
  does not keep its sender there.
- Once receivers take those messages, Simul checks their lanes.
  Any receiver in **Working** keeps the sender there. Otherwise, any in
  **Needs you** puts the sender in **Idle**. If all are in **Idle**, the
  sender can show **unanswered** in **Needs you**.

Simul stops tracking an open message for the queue once it is more than
24 hours old. An agent that replies to its turn sender can move to **Idle**
once the turn sender takes or queues the reply, even after a failed or
blocked turn. So can a worker that answers a request from its lead in a turn
that another agent started. It stays in **Idle** when you prompt the lead and
when Tern hibernates the worker.

A snoozed card can keep its **Needs you** header in **Idle**.
See [The Agents view](../guide/agents-view.md#open-a-card) to recognise
a dismissed card.

## Order within Needs you

A report with a warm cache comes before a question with a cold cache.
Simul compares the keys in order and uses the next applicable key to break
a tie.

| Key | Which agent comes first? |
| --- | --- |
| 1. Cache state | Expiring, then warm, then unknown, then cold. |
| 2. If both caches are expiring or both are warm | The agent with the earlier cache deadline. |
| 2. If both caches are unknown or both are cold | The agent with the lower [reason weight](#reason-weights). |
| 3. Time waiting | The agent that has waited longer. |
| 4. Pane number | The agent with the lower pane number. |

## Reason weights

The lower weight comes first when both caches are unknown or both are cold.

| Weight | Reason |
| --- | --- |
| 1 | Tern no longer draws the pane, an omp dialog is open, the agent waits for input or a working agent waits for you to act outside the chat. |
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

[**All windows**](../guide/settings.md#display) includes agents from other
windows in the same queue. [Follow the Focus](../guide/spheres-and-focus.md#follow-the-focus)
can hide cards without changing their order.

## Order within Idle

Within each of the three groups, the card you put down last comes first.
Simul uses the later of two times: when the agent's current state began, and
when you dismissed or snoozed it. A report from this morning that you dismiss
now therefore comes before an agent that went idle an hour ago, if both
caches are cold. A crew uses the latest time of any member in view, so its
card can move when Follow the Focus hides a member.

The time left on a cache does not change the order within a group. The
[rail](../guide/agents-view.md#read-the-rail) marks the caches that expire
soon in red.
