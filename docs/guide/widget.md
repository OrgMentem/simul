# The widget

On the Mac, Linux and Windows, add **Simul: needs you** to Tern's widget bar. It shows the queue for that window. See [Compatibility](../reference/compatibility.md).

1. Choose **Edit widgets…** from Tern's palette. Tern opens its widget editor.
2. Add **Simul: needs you**. Tern shows it in the widget bar and opens the bar if this is your first widget.

You can use it alongside [**Plugin segments**](../install.md#show-the-queue-in-the-bar).

![Plugin segments and the queue widget as a ring and as text](../assets/screenshots/widget.png)

## Read the widget

Use the text to see who needs you first. The ring shows how much of that agent's [cache lifetime](../concepts/prompt-cache.md) remains.

- In `4 need you · W3 dialog · 4m`, four cards need you. The first shows W3, with a dialog and four minutes of warm cache left. Each [crew](crews.md) counts as one card. The text uses a shortened title when the agent has no title tag. It omits minutes if the cache is cold or unknown.
- A full ring means the cache is fresh. An empty ring means the cache is cold or unknown.

The error colour means a turn in the queue failed. The text shows the first agent's reason and adds `· 2 failed` for two failures farther down. The warning colour means an agent needs you. A muted ring or **All clear** means the queue is empty.

## Go to an agent

Click the widget to go to the first agent in the queue. If the queue is empty, the widget opens Simul.

To choose an agent from the hover card:

1. Hover over the widget. The card lists up to six entries in queue order, one per **Needs you** card. It shows their reasons and cache times, the number of other entries, and the Working and Idle counts. It also shows the first agent's cache details.
2. Choose **Jump** beside an entry. Tern opens that agent's pane.

Older clients show the details in a tooltip without **Jump**. See [Compatibility](../reference/compatibility.md).
