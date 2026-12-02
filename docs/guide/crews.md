# Crews

*Needs omp.*

A crew shares one card in the [Agents view](agents-view.md). A child is
an agent that another agent spawned. The agent that opened it is its
parent. A child that reports to its parent is a worker. A parent with
at least one worker is a lead. The lead of the crew reports to you.

## Read a crew card

Select a tab to read that agent's turn. The lead's tab comes first.
Workers who need you come next.

A dot shows the agent's lane. An icon shows why it needs you.
A ring marks an agent waiting for a busy agent.

A worker sends task questions to its parent. It reports a failure after
any retries, and only for a turn its parent started. You see the failure
if you started the turn, cancelled a retry or Simul cannot report it
to the parent. A worker can also need you for an open form or a turn
you started.

To find a worker, see [Find and resume sessions](find-sessions.md).

## Read the Working count

The count can include agents in the Working lane whose crew card
appears in Needs you.

- In the desktop lane header, `+2 in crews` counts two such agents.
- On the phone, `1+2` means one Working card plus two such agents.

## Leave or join a crew

To list a worker separately:

1. Select the worker's tab.
2. Open the worker's card menu:
    - On desktop, right-click the worker's header.
    - On the phone, touch and hold the worker's header.
3. Choose **Leave crew (reports to you)**.

The worker now reports to you. Leaving cancels the open messages its
parent sent to it. Later messages still go through.

Choose **Join parent's crew** to make a child report to its parent.
This also works for a child that has always reported to you. Joining
does not restore cancelled messages. If a parent closes, its worker
can appear on a separate card.
