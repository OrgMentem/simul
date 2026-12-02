# Troubleshooting

## An agent still uses an older omp

*Needs omp.*

Updating omp does not change a running session. To restart idle agents:

1. On the Mac, press `r` (**Restart older omp**; the dock names it until you have used it). On the phone, hold the lane toggle and choose **Restart older omp · N**.
2. Check the listed agents and their current and target versions. To restart just one agent, use **Restart on omp** *version* in its card menu.
3. Use Tab or the arrow keys to move from **Cancel** to the restart button. Press Enter to confirm. Escape or a click outside cancels.
4. Read the result in the notice. The restart resumes the same session with the same flags, except the start model and thinking level: the session keeps the role, model and level it runs.

The review skips agents that start working or waiting for input. It never adds a newly idle agent after you open the sheet.
If Simul cannot refresh the list, it blocks confirmation.

The restart commands in [Palette commands](palette.md#restart-omp-agents) restart eligible agents without a review sheet.
The phone does not show these commands.

Simul looks for Tern's managed omp first, then checks `~/.local/bin`, `~/.bun/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`, in that order.
If the shell starts an older omp instead, check which `omp` your shell finds. See [Known limits](limits.md) for what a restart loses.

## A running agent has no tab

A parked agent still runs on this machine. Parking a pane with `⌃⇧↓`, or closing a tab or session, can leave it in this state.
Its row stays in its activity lane with a **Bring back** icon. A parked agent can still need you.

1. Open the row to check the agent and its folder.
2. Choose **Bring back** or press `b` to move it to a new tab in your current session and focus it.
3. If you want to stop it instead, press `x` or choose **Close the agent**. You have time to undo the close.

If the current window cannot bring it back, try the window that parked it. **Close** can still work from Simul.

Tern can also lose a tab when two tabs open at the same moment. No window can then move that pane into a tab. For such an omp agent, **Bring back** in the first Tern window closes the pane and resumes the agent's session in a new tab. It does this only while the agent is idle, because the close would end a running turn. While the agent works, the notice says `out of reach while it works`: try again when it is idle. In another window the notice says `out of reach here`, because only the first window can tell a lost pane from one it parked itself. An omp that never finished a turn has no session to resume, so only **Close** works for it.

## An agent exited and disappeared

When Tern closes its pane, the agent leaves Simul. Its session remains in history.
Use the last line on the project card or its session explorer to [resume the session](../guide/find-sessions.md).

## The pane is blank but omp still runs

If Tern stops drawing omp for 30 seconds, Simul shows **not drawn** and puts the agent in the queue.
An agent you quit or closed does not get this label.

1. Open the card. Choose **restart** or press `r` in place of the reply field.
2. Check the warning. Unlike an update restart, this restart can stop a working turn or an agent waiting for input.
3. Confirm to resume the session in its pane and make Tern draw it again.

Press `d` to dismiss the card without restarting. Its menu still offers the restart.
If omp has not written a session file yet, quit it in its pane instead.

## An agent is in a closed window

Closing a Tern window leaves its sessions running. Restart Tern to reopen the window with its agents intact.
Use Find to see the window's rows without restarting.
The closed-window note and menu row appear only when **All windows** is off and at least one agent in that window needs you.

- On the Mac, click the closed-window note to show the window's rows in Find.
- On the phone, follow these steps:
    1. Hold the **Projects** toggle. A menu opens.
    2. Choose **Window N is closed: …** or **The first window is closed: …**. Find shows the window's rows.

You can also use Find directly:

1. In **Agents**, open **Find**.
2. Type `window:2` for window 2, or `window:first` for the first window. Find shows the window's rows.

Check the window tag on the row.

| Row action | What happens |
| --- | --- |
| **Dismiss until its next turn** | Moves the agent to idle until another turn ends. |
| **Bring here** | Closes the old pane and resumes its omp session in a new tab here. A working turn stops. |
| **Close** | Asks for confirmation before ending the agent. |

A tap on the row also offers **Bring here**. The new tab goes to the session with the most agents from that project.
If omp stays alive after its pane closes, Simul says the pane is closed. The row then leaves. Resume the session from its project's past sessions.
Simul checks closed windows every five minutes and when a window opens or closes.
It sees a turn end when the agent goes quiet, but cannot read its request.
These rows have no open card or card keys. They stay out of Projects, the jump queue, the hotkey and the bar.

## The counts differ between windows

To see agents from every window, enable [**Settings → Display → All windows**](../guide/settings.md#display).
The setting applies to every window. Simul counts all listed agents in the lane headers and tab title.

- A tag such as `w2` or `main` names the agent's window. Open windows share matches in Find, project entries and full cards.
- You can reply, answer a dialog or act on another open window's agent. Jump opens its tab in that window.
- New agents open in the same window as Simul. The status line, jump commands and hotkey still use that window's queue.
- Closed windows contribute rows and counts, but not full cards. Without the setting, use the closed-window note or Find.

## Simul shows an error

| Message | Meaning and next step |
| --- | --- |
| `Simul refresh failed` | Simul could not read the agents. Read the cause below the message. It keeps the last good lanes and retries silently every three seconds. |
| `Not updating, try again later` | The list has not refreshed for 30 seconds. Simul disables actions until it can read the agents again. |
| `not sent: window 2 does not answer` | The other window did not answer within 15 seconds. Your draft stays in the field. Check the other window before sending again. |
| `not done: window 2 does not answer` | The other window did not confirm the action. Check the agent there. |
| `Simul stopped updating` / `Reloading it` | Updates from this window stopped. Simul is reloading; wait for fresh lanes before acting. |

Only one window announces a refresh failure. A new notice means that a read succeeded and a later read failed again.

## Simul, the bar and notices all stop updating

Tern can stop the part of Simul that reads agents in a window. Leave Simul open so it can detect the missing updates.
After about two and a half minutes without an update, Simul attempts a reload. Sleep restarts the wait; a Tern pause can extend it.
Simul makes up to three attempts, at least ten minutes apart. If it still does not update, reload Simul in Tern.

## SketchyBar item and global hotkey

See [The bar item and the hotkey](../guide/bar-and-hotkey.md).
