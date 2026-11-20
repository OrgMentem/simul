# Get started

## Jump to an agent

1. [Install Simul](../install.md) and open two coding agents in Tern.
2. Give one agent a short task. While it works, choose **Show Simul** from
   Tern's palette.
3. Wait for the agent to finish. Its card moves from **Working** to **Needs
   you**.
4. Choose **Jump to next agent that needs you** from the palette. Tern
   focuses the agent's pane. Choose **Jump back to where the last agent jump
   started** to return to the roster.

The jump cycles through the [**Needs you** queue](../decides/queue.md), most urgent first.
Use **Jump to the agent that needs you most** to go directly to the first card.

## Status line

The **Plugin segments** widget shows `2 needs you · 1 working`. Select the
first count to jump to the first agent in the queue. Select **working** to
open the roster. The counts hide when no agent is open. The
[queue widget](widget.md) is a separate option.

See [Install](../install.md) to add the counts to the bar.

Cards show elapsed time as `now`, `3m`, `2h`, or `3d`, for example.
The name comes from the pane title, then the program name, then the project.

Tern announces agents you are not looking at; Simul adds no other notice.
Choose which banners appear on the roster in [**Settings → General**](settings.md).

## Sound

Turn on [**Settings → General → Sound when an agent needs you**](settings.md)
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
| ⌥⌘J | Jump back to where the last agent jump started | Return to the starting pane. Press again to go forward. |
| ⌃⌥⌘h | Jump to the agent you were on before | Switch between the last two agents, however you reached them. |
| ⌃⌥⌘n | Dismiss this agent until it changes | Skip this agent until its state changes and jump to the next. |
| ⌃⌥⌘1 to ⌃⌥⌘5 | Jump to the agent at bar marker N | Go to that marker. Marker 1 sits against the notch. |
| ⌃⌥⌘m | Show Simul | Open the roster. |
| None | Jump to next agent waiting for input | Cycle through waiting agents, longest wait first. |
| None | Jump to next idle agent | Cycle through idle agents, most recently idle first. |

Each jump switches Tern sessions if needed. Selecting a row or opening the roster
also sets the starting pane for the jump back. An uppercase letter includes Shift.
Outside macOS, use Ctrl for ⌘. The jump to the first agent has no shortcut there.

See [Roster keys](../reference/keys.md) for shortcuts inside the roster.
Use the palette to open [Settings](settings.md) or [restart an omp agent](../reference/troubleshooting.md).
