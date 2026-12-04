# Troubleshooting

## An agent still uses an older omp

*Needs omp.*

If an agent still shows an older omp after an update, open the restart sheet. It lists idle agents on an older omp.

On the Mac, Linux and Windows:

1. In **Agents**, press `r` with no **not drawn** card selected. The sheet opens on **Restart**.
2. Check the list. The target version shows once, above the list. Each line shows the agent's current version if Simul knows it. Otherwise it shows **Older omp**.
3. Press Enter to confirm. Simul checks which listed agents can still restart.

Press Tab, ← or → to switch to **Cancel**. Escape or a click outside cancels.

On the phone:

1. With no **not drawn** card selected, touch and hold the lane toggle. Its menu opens.
2. Choose **Restart older omp** with the agent count. The sheet lists the idle agents.
3. Tap **Restart** to resume the eligible sessions. Simul reports any failure.

For one agent, choose **Restart on omp** *version*… in its [card menu](menus.md#change-an-agents-state).
The sheet skips agents that start working or waiting for input. It does not add agents that become idle after you open it.
If Simul cannot refresh the list, it refuses to restart.

Simul keeps reusable launch options. omp resumes the session with its last role, model and thinking level.
The restart drops session selectors and one-time options such as `--fork` and `--goal`.
On the Mac, Linux and Windows, the [restart commands in Tern's palette](palette.md#restart-omp-agents) restart eligible agents without a review sheet.

If the shell starts an older omp, check which `omp` your shell finds.
See [Known limits](limits.md) for what a restart loses.

## A running agent has no tab

If an agent has a row with a **Bring back** icon and no tab, its pane is parked.
A parked agent still runs and can need you. Parking a pane with `⌃⇧↓` or closing a tab or session can leave the pane parked.

1. Open the row. The card shows the agent and its folder.
2. Choose **Bring back** or press `b`. Tern restores and focuses the pane, usually in a new tab.
3. If the pane does not return, try **Bring back** from the window that parked it. That window can restore panes that other windows cannot.

If Tern loses a pane's tab when two tabs open at once, no window can move that pane back into a tab.
For an idle omp agent with a session to resume, **Bring back** in the first Tern window closes the pane and resumes the session in a new tab.

If you see `out of reach here · b in the first window, or X closes it`:

1. Open Simul in the first Tern window. It can tell whether Tern lost the tab.
2. Choose **Bring back** again. Simul restores the existing pane if it can. If Tern lost the tab, Simul resumes an idle agent from its saved session.

If you see `out of reach while it works · b again when it is idle`:

1. Wait for the turn to end. The agent becomes idle.
2. Choose **Bring back** again. omp resumes the saved session without stopping a turn.

If there is no saved session, **Bring back** cannot replace the lost tab. To stop a parked agent:

1. Press `x` or choose **Close the agent**. This closes the pane and ends the agent.

See [Open a card](../guide/agents-view.md#open-a-card) for when you can undo a close.

## An agent exited and disappeared

*Needs omp.*

If an agent disappears after Tern closes its pane, you can resume it if omp saved the session.

1. Open the project's past sessions from its card or session explorer. If the project has no entry, use [Find closed sessions](../guide/find-sessions.md#find-closed-sessions).
2. [Resume the session](../guide/find-sessions.md#resume-a-past-session). Tern opens it in a tab.

## The pane is blank but omp still runs

*Needs omp.*

If the pane is blank and the card says `not drawn`, open the card to restart omp. Simul can take about 30 seconds to show `not drawn`.

1. Open the card. **Restart** appears in place of the reply field.
2. Choose **Restart** or press `r`. The sheet warns you if restarting stops a turn or ends a wait for input.
3. Confirm the restart. omp resumes the session and Tern draws its pane again.

Press `d` to dismiss the card without restarting. The card menu still offers the restart.
If omp has no session file yet, quit it in its pane instead.

## An agent is in a closed window

If an agent belongs to a closed Tern window, you can reopen the window or find the agent's row.

**Reopen the window**

1. Restart Tern. The window opens with its running agents intact.

**Find the agents without restarting**

The closed-window note and menu entry appear only when **All windows** is off and at least one agent in that window needs you.

- On the Mac, Linux and Windows:

    1. Click the closed-window note. Find shows its agents.

- On the phone:

    1. Touch and hold the **Projects** toggle. A menu opens.
    2. Choose the window, such as **Window 2 is closed: 1 needs you**. Find shows its agents.

To use Find directly, see [Find an agent](../guide/find-sessions.md#find-an-agent). The window tag on the row identifies the agent's window.

| Row action | What happens |
| --- | --- |
| **Dismiss until its next turn** | Moves the agent to idle until another turn ends. |
| **Bring here (closes it there, resumes it in a new tab here)** | Opens a sheet. If you confirm with **Bring here**, Simul closes the old pane and resumes its omp session here. A working turn stops. |
| **Close (ends its program)** | Opens a sheet with **Close agent** to confirm that you want to end the agent. |

A tap on the row also offers **Bring here**. The new tab goes to the session with the most agents from that project.
If omp stays alive after its pane closes, Simul says the pane is closed. The row then leaves. Resume the session from its project's past sessions.

Simul checks closed windows every five minutes and when a window opens or closes.
Simul can see a turn end when the agent goes quiet. It cannot read the agent's request.
These rows have no open card or card keys. They stay out of **Projects**, the jump queue, the hotkey and the bar.

## The counts differ between windows

If the windows show different counts, each can be counting its own agents.

1. Enable [**Settings → Display → All windows**](../guide/settings.md#display). Each window counts the listed agents in its lane headers. The tab title counts only **Needs you**.
2. Check the agent's tag, such as `w2` or `main`. The tag identifies the window where a jump opens the agent.

Open windows share matches in Find, project entries and full cards. You can reply to agents and answer their dialogs in other open windows.
Closed windows contribute rows and counts. Without **All windows**, use the closed-window note or Find.
New agents open in the window where you open them. The status line, jump commands and hotkey still use that window's queue.

## Simul shows an error

If Simul shows one of these notices, follow the steps for that notice.

**`Simul refresh failed`**

1. Read the cause below the notice. Simul keeps the last list it could read.
2. Wait for a fresh list. Simul retries silently every three seconds.

Only one window announces the failure. A new notice means a read worked and a later read failed again.

**`Not updating, try again later`**

1. Wait for a fresh list. Simul disables actions after 30 seconds without a refresh and restores them once it can read the agents.

**`not sent: window 2 does not answer`**

1. Check the agent in the other window before sending again. Simul did not get an answer within 30 seconds and keeps your draft in the field.

**`Not done: window 2 does not answer`**

1. Check the agent in the other window before repeating the action. Simul did not get confirmation from that window.

**`Simul stopped updating`** / **`Reloading it`**

1. Wait for fresh lanes before acting. Simul is reloading.

## Simul, the bar and notices all stop updating

If the lanes, bar and notices stop updating together, give Simul time to reload.

1. Leave Simul open. After about two and a half minutes without updates, Simul attempts a reload. Sleep restarts the wait, and a Tern pause can extend it.
2. If automatic reloads do not help, reload Simul in Tern. After a successful reload, the lanes show current agent states.

Simul makes up to three attempts at least ten minutes apart.

## SketchyBar item and global hotkey

*Mac only.*

If the SketchyBar item is missing:

1. Follow [Set up SketchyBar](../guide/bar-and-hotkey.md#set-up-sketchybar). The item shows who needs you.

If the hotkey does not jump:

1. Follow [Load the Hammerspoon module](../guide/bar-and-hotkey.md#load-the-hammerspoon-module). This enables the hotkey.
2. Press the hotkey when an agent needs you. Tern opens its pane.
