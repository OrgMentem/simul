# Palette commands

On the Mac, Linux and Windows, use these commands in Tern's palette.
In Tern's **Settings › Keyboard**, search by command name or description
to [choose a shortcut](../install.md#change-the-keys).
Opening Simul or jumping within the same window saves the pane you leave.
A jump can switch Tern sessions.

| Palette command | Result |
| --- | --- |
| Show Simul | Open Simul or return to its pane. |
| Simul settings | Open Simul and show **Settings** unless another sheet is open. |
| Quote into reply | In a review, quote the picked lines, or the cursor's line, into the reply of the agent that changed the file. Elsewhere, quote up to 4,000 characters of text selected in an omp chat into that agent's reply field, and focus it. Without either, open Simul without inserting text. See [Quote into a reply](../guide/replying.md#quote-into-a-reply). |
| Jump to next agent that needs you | Cycle forward through the **Needs you** queue. From outside the queue, go to the first agent. |
| Jump to the agent that needs you most | Go to the first agent in the queue. |
| Open Simul at the agent that needs you most | Open the first card in **Needs you** instead of going to the agent's pane. If the queue is empty, stay where you are. |
| Jump to next idle agent | Cycle through idle agents, most recently idle first. |
| Back to the pane before the jump | Return to the pane you left, even if it has no agent. Use the command again to go forward. |
| Jump to previous agent that needs you | Cycle backward through the queue. From outside the queue, go to the last agent. |
| Jump to the agent you were on before | Go to the most recently focused eligible agent in this window's history. Repeat to switch between two agents. |
| Dismiss this agent until it changes, then jump to the next | Take the focused agent or open card out of **Needs you**. Show the next card if another remains in the queue. |
| Jump to the agent at bar marker 1<br>Jump to the agent at bar marker 2<br>Jump to the agent at bar marker 3<br>Jump to the agent at bar marker 4<br>Jump to the agent at bar marker 5 | Go to the agent at that marker. A marker is a line or dot in SketchyBar for an agent or crew. Without the bar, the command uses that number in this window's queue. See [The bar item and the hotkey](../guide/bar-and-hotkey.md). |

**All agents clear** means this window's queue is empty.
To cycle through the agents that wait for input, longest wait first, use
Tern's own **Peek next waiting** ⇧⌘U (Ctrl+Alt+U).
The queue follows the active Focus when Simul follows it.
See [Shown spheres and Focus](../guide/spheres-and-focus.md).

## In the Simul pane

With the Simul pane in focus, the palette also lists **Agents (1)**,
**Arena: Projects (2)**, **Arena: Kit (3)**, **Find (/)**, **New agent (n)**
and **Keys (?)**. The keys in parentheses work inside Simul.
Close any sheet or editor first. In Kit, close the item details first.

**Find** searches the current view. If Kit needs a Spheres update,
you can still switch views, but **Find** waits until Kit loads.
In Projects, **New agent** uses
the [current project](keys.md) when the cursor shows.

## Restart omp agents

If you use omp on the Mac or Linux, these commands restart eligible agents directly. On Windows, they restart no agent.
They do not open a review sheet. See [Troubleshooting](troubleshooting.md#an-agent-still-uses-an-older-omp).

| Palette command | Result |
| --- | --- |
| Restart idle agents that run an older omp | Restart eligible idle agents on the newest omp. Agents with running background jobs or subagents stay as they are. |
| Restart this omp agent on the newest omp | Restart the focused omp agent on the newest omp if it can restart. This stops its background jobs and subagents without asking. |

## Spheres

When you [install Spheres](../install.md#install-spheres), Tern lists these
commands under **Spheres**.

| Palette command | Result |
| --- | --- |
| Spheres: Projects | Open the projects list or return to the open Spheres tab. |
| Spheres: Kit | Open [Kit](../guide/kit.md) to choose what new omp sessions can use. |
| Edit spheres | Create spheres and choose their projects. |

## Default shortcuts

- On the Mac, [Simul keys › Global](keys.md#global) lists the default shortcuts.
- On Linux and Windows, only **Jump to next agent that needs you** (`Ctrl+Alt+j`) and **Back to the pane before the jump** (`Ctrl+Alt+Shift+j`) have default shortcuts.
- On the iPhone, **Show Simul** is the only Simul command in the palette, and it has no shortcut.

See [Install › Change the keys](../install.md#change-the-keys) to bind other shortcuts.
