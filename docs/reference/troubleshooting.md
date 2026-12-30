# Troubleshooting

Simul shows what it last read from Tern and omp. A missing tab can hide a
running agent, and a missing confirmation can hide a delivered reply.

## An agent still uses an older omp

`r` on the card of an idle agent on an older omp restarts that agent at
once, as does **Restart on omp** *version* in its
[card menu](menus.md#change-an-agents-state). Its card lights when the
restart is done. If background jobs or subagents still run in the agent, the
restart sheet names them and asks first, because a restart stops them.
`r` on a `not drawn` card restarts that agent at once when it is idle and has
no background jobs or subagents. Otherwise the restart sheet says what stops,
or that its question closes, and asks first.

Elsewhere, **Restart older omp** `r` in **Agents** reviews all idle agents
on an older omp. On the phone, the command and count are in the lane
toggle's long-press menu.

The restart sheet lists idle agents on an older omp. It shows the target
version once and each agent's current version when known, or **Older omp**.
Under **Cannot restart now** it names the other agents on an older omp, such
as working ones, and why each cannot restart. The count includes them.
On confirmation, Simul checks the list again:

- It skips agents that start working or waiting for input, and agents whose
  background work is no longer what the sheet showed.
- It does not add agents that become idle after the sheet opens.
- It refuses to restart if it cannot refresh the list and reports any restart
  failure.

`⇥`, `←` or `→` switches to **Cancel**. `esc` or a click outside cancels.
On the Mac and Linux, the
[restart commands in Tern's palette](palette.md#restart-omp-agents) skip the
review sheet but still check eligibility. On Windows, they restart no agent.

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

- `out of reach here · b in the first window, or x closes it`: use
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

## A restart interrupted an agent

After a crash or a restart, Tern starts the panes you see, and lets most others
sleep until you open them. An agent that was in the middle of a turn then
stands still. Its card is in **Needs you** with the reason **interrupted**, up
to a minute after Tern starts.

- **Continue** on the open card wakes the agent. omp goes on with the turn, and
  with the subagents that ran. A command that ran when the Mac stopped has no
  result, so the agent can run it again.
- **Continue all**, at the top of **Needs you**, shows when a restart
  interrupted more than one agent. It wakes them two at a time. An agent you
  dismissed stays asleep.
- A reply also wakes the agent, and omp goes on with the turn too.

Simul marks only panes that sleep in an open Tern window. An agent that
starts with Tern, such as one that
[**Keep Needs you awake**](../guide/settings.md#hibernation) kept awake, goes on
by itself.

If the agent opens an empty session, its omp ran with Simul's extension from
0.509 or earlier and stopped in its first turn. Resume the old session from the
[project's past sessions](../guide/find-sessions.md#resume-a-past-session).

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

The closed-window note, or the entry in the **Arena** toggle's long-press
menu on the phone, opens Find for that window. It appears only when
**All windows** is off and at least one agent in the closed window needs you.

| Row action | What happens |
| --- | --- |
| **Dismiss until its next turn** | Moves the agent to idle until another turn ends. |
| **Bring here (closes it there, resumes it in a new tab here)** | Closes the old pane and resumes its omp session in a new tab here. An idle agent comes at once. For an agent that works, asks a question or has background jobs or subagents that run, a sheet says what stops and asks first. |
| **Close (ends its program)** | An idle agent closes after the undo time. If it started working, or Simul cannot check it, it stays open and a message says so. For a working agent, a sheet asks first. |

A tap on the row also brings the agent here. The new tab goes to the Tern
session with the project's name, and Simul makes that session if it does
not exist. If omp stays alive after its pane
closes, Simul reports the closure and the row leaves. Resume from the
project's past sessions.

If a closed window does not answer a check, its rows stay as the last answer
left them. Such a row shows **no answer** and the time since that answer. It
shows no time if Simul reloaded after that answer and before the first check that
the window missed. It leaves when the window answers without that agent, when Tern no longer has the
window, or when you open the window again.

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

After 30 seconds without an answer from the other window, Simul shows
`Delivery not confirmed` for a reply. For a dialog answer, a take-back or
a rewind, the notice names the action that Simul cannot confirm. For
**Close** or **Restart**, it says `Simul cannot confirm the action. Check the agent before trying again`.

If the other window starts a restart or close but gives no result for two
minutes, Simul cannot confirm the outcome either. Check the agent in that
window before you resend a reply or repeat an action.

## A reply shows a delivery notice

Read the notice first. If delivery is uncertain, check the pane before you
send again to avoid a duplicate.

| Notice | What it means |
| --- | --- |
| `Not sent: …` | Simul did not send the reply. Read the reason. |
| `Not sent: omp put it back in its composer` | omp did not take the text, and it is in omp's own field: you took it back there (`⌥↑`, `esc`), or omp refused it (for example, it has no key for its model). Check that field. |
| `Not delivered: …` | Tern reported a delivery error. Read the reason. |
| `Delivery not confirmed` | Simul lacks confirmation from the agent or its window. For a command, Simul may lack the outcome. Simul keeps the draft and does not retry. |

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

Kit checks who manages the file on the computer that runs Tern. **Allow** gives Kit permission to change a plain folder. It does not give Kit permission to overwrite a file that chezmoi manages.

Kit runs chezmoi with no network, no other programs and no writes. For a new path, Kit reads the names in the chezmoi source and does not render templates. An ignored source entry also stops a change to a new path.

chezmoi owns a link that it manages, not the folder that the link reaches. When that folder is a top-level folder of the chezmoi source whose name starts with a dot, such as `.agent-bundles`, Kit can change the files in it. chezmoi ignores that folder. Kit does not change source entries, Git files, chezmoi's own control files or files behind any other link.

- **chezmoi manages the path.** Make the change in the chezmoi source. A later chezmoi apply can overwrite a direct edit to the file. A folder can also contain managed files, or a parent folder can tell chezmoi to remove extra files. After you change the source, select **Check again**.
- **chezmoi does not manage the path.** Kit continues with the normal draft. Review the change before you select **Apply**.
- **Kit cannot tell who manages the path.** Kit stops the change and gives the cause. **Check again** shows only when the next check can give a different answer.

| Cause | What to do |
| --- | --- |
| Kit cannot find the chezmoi program. | Install chezmoi where Tern can find it. Then make the change again. |
| Kit cannot run chezmoi safely on this computer. | Make the change in the chezmoi source. Kit runs chezmoi only on a Mac. |
| chezmoi took too long to answer. | Select **Check again**. |
| chezmoi must start another program to answer, such as a password manager or age. | A template or an encrypted file in the source needs a program that Kit does not let chezmoi start. Make the change in the chezmoi source. |
| A chezmoi rule for this path uses a template, a pattern or a link. | A remove rule or an external uses a template or a pattern, or a source folder on the path is a link. Make the change in the chezmoi source. |
| chezmoi did not give a complete answer. | chezmoi stopped with an error. Run `chezmoi managed` in a terminal to see the error, fix it, then make the change again. |

To clear a review entry without changing the file, select **Keep in Learned** for a new learned skill or **Dismiss** for a fault.
