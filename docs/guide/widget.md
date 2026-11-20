# The widget

![The widget bar: Plugin segments, then the queue widget as a ring and as text](../assets/screenshots/widget.png)

In Tern 0.9.17 or later, open the palette, choose **Edit widgets…**, and
place **Simul: needs you**. The widget bar appears when you place your first
widget. Each window can show the widget, the status segments, or both.
The widget counts only that window's agents.
The iPhone does not show a widget bar.

## Read the widget

| Style | What you see |
| --- | --- |
| Text | `4 need you · W3 dialog · 4m`: four agents need you. The first is W3, with a dialog and four minutes of warm cache left. |
| Ring | The first agent's remaining cache lifetime. A full ring means a fresh cache; an empty ring means cold or unknown. |

Text shows the first agent's title tag, or a shortened title if it has no tag.
It omits minutes when the cache is cold or unknown. `· 2 failed` counts
failed turns behind the first agent. If the first agent failed, its reason
reads `failed`. An empty queue reads `All clear`.

Both styles use the error tone if any queued turn failed. Otherwise,
they use the warning tone if an agent needs you and the muted tone when clear.

## Go to an agent

Click the widget to go to the first agent. With an empty queue, it opens the roster.
In Tern 0.9.27, hover for up to six agents with their reasons and cache times.
Choose **Go to** beside an agent to jump directly to it.
The card shows the first agent's cache and lifetime, the queue order, how
many more agents need you, and the working and idle counts. Older clients
show the queue details in a tooltip.
