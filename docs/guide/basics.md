# Get started

## Jump to an agent

1. [Install Simul](../install.md) and open two coding agents in Tern.
2. Give one agent a short task. While it works, choose **Show Simul** from
   Tern's palette.
3. Wait for the agent to finish. Its card moves from **Working** to **Needs
   you**.
4. Choose **Jump to next agent that needs you** from the palette. Tern
   focuses the agent's pane. Choose **Back to the pane before
   the jump** to return to Simul.

The jump cycles through the [**Needs you** queue](../decides/queue.md), most urgent first.
Use **Jump to the agent that needs you most** to go directly to the first card.

## Status line

The **Plugin segments** widget shows `2 needs you · 1 working`. Select the
first count to jump to the first agent in the queue. Select **working** to
open Simul. The counts hide when no agent is open. The
[queue widget](widget.md) is a separate option.

See [Install](../install.md) to add the counts to the bar.

Cards show elapsed time as `now`, `3m`, `2h`, or `3d`, for example.
The name comes from the pane title, then the program name, then the project.

Tern announces agents you are not looking at; Simul adds no other notice.
Choose which banners appear on Simul in [**Settings → Alerts**](settings.md#alerts).

## Sound

Turn on [**Settings → Alerts → Sound when an agent needs you**](settings.md#alerts)
to hear when an agent starts waiting or ends a turn. Simul skips the focused
pane and any pane Tern has already announced. Only one window plays the sound.

macOS plays Glass. Linux plays the `message` sound with `pw-play` or `paplay`.
Other systems stay silent.

## Keyboard flow

| macOS keys | Palette command | Result |
| --- | --- | --- |
| ⌥⌘j | Jump to next agent that needs you | Cycle forward. An empty queue shows “All agents clear”. |
| ⌃⌥⌘j | Jump to the agent that needs you most | Go to the first agent. |
| ⌃⌥⌘k | Jump to previous agent that needs you | Cycle backward. From outside the queue, go to the last agent. |
| ⌥⌘J | Back to the pane before the jump | Return to the starting pane. Press again to go forward. |
| ⌃⌥⌘h | Jump to the agent you were on before | Switch between the last two agents, however you reached them. |
| ⌃⌥⌘n | Dismiss this agent until it changes | Skip this agent until its state changes and jump to the next. |
| ⌃⌥⌘1 to ⌃⌥⌘5 | Jump to the agent at bar marker N | Go to that marker. Marker 1 sits against the notch. |
| ⌃⌥⌘m | Show Simul | Open Simul. |
| None | Jump to next agent waiting for input | Cycle through waiting agents, longest wait first. |
| None | Jump to next idle agent | Cycle through idle agents, most recently idle first. |

Each jump switches Tern sessions if needed. Selecting a row or opening Simul
also sets the starting pane for the jump back. An uppercase letter includes Shift.
On Linux and Windows, only two shortcuts exist: Ctrl+Alt+j jumps to the next agent that needs you, and Ctrl+Alt+Shift+j goes back.
Run every other command from the palette, or bind a key in [Change the keys](../install.md#change-the-keys).
On the iPhone, the palette has only **Show Simul**, with no shortcut.

See [Simul keys](../reference/keys.md) for shortcuts inside Simul.
Use the palette to open [Settings](settings.md) or [restart an omp agent](../reference/troubleshooting.md).
