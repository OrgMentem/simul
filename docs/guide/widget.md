# The widget

On the Mac, Linux and Windows, **Simul: needs you** shows the window's
[queue](../decides/queue.md) in Tern's widget bar. It summarises the first
agent, and a click opens that agent's card in Simul.

The widget is available under **Edit widgets…** in Tern's palette. Adding
your first widget opens the bar. You can use it alongside
[**Plugin segments**](../install.md#show-the-queue-in-the-bar).

![Plugin segments and the queue widget as a ring and as text](../assets/screenshots/widget.png)

## Read the widget

The ring shows the share of the first agent's [cache lifetime](../decides/prompt-cache.md)
that remains, rounded to the nearest percentage point. A fresh cache fills
the ring. Cold and unknown caches leave it empty.

In `4 need you · W3 dialog · 4m`, four cards need you and W3 is first, with
a dialog and about four minutes of cache left. Each [crew](crews.md) counts
as one card. If the agent has no title tag, the widget uses a shortened
title. It rounds remaining cache time up to whole minutes, with a minimum
of one minute, and omits minutes when the cache is cold or unknown.

The error colour means a turn failed for an agent that represents a queue
card. The text shows the first agent's reason and adds `· 2 failed` if two
agents that represent cards farther down the queue failed. The warning
colour means the queue has cards but none of their representative agents
failed. A muted ring or **All clear** means the queue is empty.

## Go to an agent

A click opens Simul with the first agent's card open. While Simul cannot show
that card, for example with **Edit spheres** open, the click goes to the
agent's pane. If the queue is empty, it opens Simul only.

The hover card lists up to six entries in queue order, one per **Needs you**
card. It shows their reasons and cache times, the number of entries beyond
the first six, the **Working** and **Idle** counts, and details of the first
agent's cache. **Jump** opens the pane for that entry.
