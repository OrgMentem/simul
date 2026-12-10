# Troubleshooting

Simul shows what it last read from Tern and omp. A missing tab can hide a
running agent, and a missing confirmation can hide a delivered reply.

## An agent still uses an older omp

**Restart older omp** `r` in **Agents** reviews idle agents on an older omp.
On the phone, the command and count are in the lane toggle's long-press
menu. On both, a selected `not drawn` card limits the restart to that agent.
For one agent, use **Restart on omp** *version*… in its
[card menu](menus.md#change-an-agents-state).

The restart sheet lists idle agents on an older omp. It shows the target
version once and each agent's current version when known, or **Older omp**.
On confirmation, Simul checks the list again:

- It skips agents that start working or waiting for input.
- It does not add agents that become idle after the sheet opens.
- It refuses to restart if it cannot refresh the list and reports any restart
  failure.

`⇥`, `←` or `→` switches to **Cancel**. `esc` or a click outside cancels.
On the Mac, Linux and Windows, the
[restart commands in Tern's palette](palette.md#restart-omp-agents) skip the
review sheet but still check eligibility.

Simul keeps reusable launch options but drops session selectors and one-time
options such as `--fork` and `--goal`. omp resumes the session with its last
role, model and thinking level. See [Known limits](limits.md) for what a
restart loses. If the shell itself starts an older omp, check which `omp`
your shell finds.

## A running agent has no tab

A row with **Bring back** and no tab means the pane is parked. The agent
still runs and can need you. Parking a pane with `⌃⇧↓` or closing a tab or
session can leave it parked.

**Bring back** `b` restores and focuses the pane, usually in a new tab. If
the pane does not return, use **Bring back** in the window that parked it:
that window can restore panes other windows cannot.

When two tabs open at once, Tern can lose a pane's tab. No window can move
that pane back into a tab. The first Tern window can tell whether the tab
is lost. There, **Bring back** restores the existing pane if possible.
If Tern lost the tab, the same action closes the old pane and resumes the
saved omp session in a new tab, but only when the agent is idle.

- `out of reach here · b in the first window, or X closes it`: use
  **Bring back** in the first Tern window, which may not be the window that
  parked the pane.
- `out of reach while it works · b again when it is idle`: wait until the
  turn ends before you use **Bring back** again, so it does not stop the turn.

Without a saved session, **Bring back** cannot replace a lost tab.
**Close the agent** `x` closes the pane and ends the agent. See
[Open a card](../guide/agents-view.md#open-a-card) for when you can undo a close.

## An agent exited and disappeared

When Tern closes the pane, the agent can disappear from the list.
If omp saved the session, [resume it](../guide/find-sessions.md#resume-a-past-session)
from the project's past sessions in its card or the session explorer. If the
project has no entry, use [Find closed sessions](../guide/find-sessions.md#find-closed-sessions).

## The pane is blank but omp still runs

Simul can take about 30 seconds to detect that Tern has stopped drawing an omp
pane. Use **Restart** `r` on the `not drawn` card to resume the session and
restore the pane. The sheet warns if a restart stops a turn or ends a wait
for input. `d` dismisses the card without a restart; the card menu still
offers the restart. If omp has no session file yet, quit it in its pane instead.

## An agent is in a closed window

Tern can keep agents running when you close their window. Restart Tern to
reopen the window with its agents intact. To reach them without a restart,
use [Find](../guide/find-sessions.md#find-an-agent); the row's window tag
identifies their window.

The closed-window note, or the entry in the **Projects** toggle's long-press
menu on the phone, opens Find for that window. It appears only when
**All windows** is off and at least one agent in the closed window needs you.

| Row action | What happens |
| --- | --- |
| **Dismiss until its next turn** | Moves the agent to idle until another turn ends. |
| **Bring here (closes it there, resumes it in a new tab here)** | On confirmation, closes the old pane and resumes its omp session here. This stops any working turn. |
| **Close (ends its program)** | Asks you to confirm with **Close agent**, which ends the agent. |

A tap on the row also offers **Bring here**. The new tab goes to the Tern
session with the project's name, and Simul makes that session if it does
not exist. If omp stays alive after its pane
closes, Simul reports the closure and the row leaves. Resume from the
project's past sessions.

Simul checks closed windows every five minutes and whenever a window opens
or closes. It can tell when an agent goes quiet at the end of a turn, but
cannot read its request. These rows have no open card or card keys and stay
out of **Projects**, the jump queue, the hotkey and the bar.

## The counts differ between windows

Each window counts its own agents unless you enable
[**Settings › Display › All windows**](../guide/settings.md#display).
Lane headers count listed agents; the tab title counts only **Needs you**.
The agent's tag, such as `w2` or `main`, identifies where a jump opens it.

Open windows share Find matches, project entries and full cards, so you can
reply or answer a dialog across windows. Closed windows contribute rows and
counts. New agents open in the window where you start them. The status line,
jump commands and hotkey still use that window's queue.

## Simul refresh failed

The notice gives the cause. Simul keeps the last list it could read and
retries silently every three seconds. Wait for a fresh list. Only one window
announces the failure; a new notice means a refresh worked and a later one
failed again.

## Not updating, try again later

Simul disables actions after 30 seconds without a refresh. Wait for a fresh
list, which restores the actions.

## Another window does not answer

`not sent: window 2 does not answer` means Simul did not get an answer from
the other window within 30 seconds and keeps your reply draft. `Not done:
window 2 does not answer` means Simul lacks confirmation for another action.
Check the agent in the other window before you repeat either action.

## A reply shows a delivery notice

Read the notice first. If delivery is uncertain, check the pane before you
send again to avoid a duplicate.

| Notice | What it means |
| --- | --- |
| `Not sent: …` | Simul did not send the reply. Read the reason. |
| `Not sent: omp put it back in its composer` | omp moved the queued text back to its own field. Check that field. |
| `Not delivered: …` | Tern reported a delivery error or omp refused the reply. Read the reason. |
| `Delivery not confirmed` | Simul could not confirm delivery or, for a command, its outcome. Simul keeps the draft and does not retry. |

When omp refuses a reply, Simul can reopen the card or show the agent's name
and reason in the dock.

## Simul, the bar and notices all stop updating

If a window stops writing its list, leave Simul open so it can reload. When
you see `Simul stopped updating` with `Reloading it`, wait for fresh lanes
before acting.

- The list must be at least 150 seconds old and Simul must have watched it
  stay stale for at least 10 seconds without a gap. Sleep restarts the watch.
- Simul tries up to three times for the same stale list. The second attempt
  waits at least 10 minutes after the first, and the third waits at least
  40 minutes after the second. Even a new stale spell waits at least
  10 minutes after the last reload.
- A Tern pause can extend the wait. Simul waits another 30 seconds after an
  ordinary pause ends. After a pause while loading, it waits until the pause
  ends and at least 10 minutes have passed since it recorded the pause.

If automatic reloads do not help, reload Simul in Tern to refresh the lanes.

## The SketchyBar item is missing

On the Mac, the item needs its own setup. See
[Set up SketchyBar](../guide/bar-and-hotkey.md#set-up-sketchybar).

## The global hotkey does not jump

On the Mac, the hotkey needs the Hammerspoon module. See
[Load the Hammerspoon module](../guide/bar-and-hotkey.md#load-the-hammerspoon-module).
The hotkey jumps to an agent who needs you.

## Kit cannot check whether chezmoi manages a path

Kit found a chezmoi source folder on the computer that runs Tern. That does not tell Kit whether chezmoi manages this particular path. **Allow** gives Kit folder permission, but does not tell it which chezmoi configuration to trust.

If you only want to clear the Kit review entry, select **Dismiss**. That does not change the file.

To change the file, use a terminal on the host. With your usual **trusted** chezmoi configuration, run:

```sh
chezmoi --refresh-externals=never managed --path-style=all
```

Find the destination path in the output. Check its parent folders too: a source folder with the `exact_` prefix controls its contents. For a folder, also check the entries inside it. If the command fails, stop. An error does not establish that the path is unmanaged.

- **chezmoi manages the path:** Make the change through your usual chezmoi source workflow. A later apply can overwrite a direct edit to the deployed file.
- **chezmoi does not manage the folder:** Give Kit the trusted configuration so it can check before writing. Run `simul kit --help` for the consent fields. Set `kind` to `plain`, `target` to the full folder path, and `config` to your chezmoi paths (`source`, `destination`, `config`, `state`, `cache`, and optionally `binary`). Save the request as `request.json`. Review it, then run `simul kit consent grant request.json --yes` and retry the change.

If you do not recognise the chezmoi setup, do not grant access. You can still inspect the item in Kit.
