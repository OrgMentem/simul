# Right-click menus

Use an item's menu to see the actions for that agent, project or session.

- On the Mac, Linux and Windows, right-click a card or a line to open its menu.
- On the phone, touch and hold a card or a line to open its menu.

The menu header names the agent, project or session you act on. The menu acts on that item even when the cursor selects a different one.

A text field opens Tern's editing menu, which includes **Paste**. Use the card's header to open the card menu while a field is open.

## Change an agent's state

Open an agent's menu to see which actions are available in its current state.

| Entry | When to use it |
| --- | --- |
| **Snooze** | Move an agent's card from **Needs you** to **Idle** until it wakes. |
| **Dismiss** | Move an agent from **Needs you** to **Idle** without closing its pane. The × on the card closes the agent instead. |
| **Wake: back to needs you** | Put a snoozed agent back in the queue. |
| **Restart on omp** *version*… | Open the restart sheet for an idle agent on an older omp. If Simul does not know the target version, it shows **Restart on newer omp…**. |
| **Restart it (Tern stopped drawing it)** | Open the restart sheet for an omp pane that Tern does not draw. In **Needs you**, use **Restart** on the card. |
| **Join parent's crew** | Make a child report to its parent, which becomes its lead. |
| **Leave crew (reports to you)** | Make a worker report to you instead of its lead. |

**Snooze** needs more than two minutes of cache time and an agent outside a [crew](../guide/crews.md).
If omp can compact while idle, the snooze must end before compaction.
See [Cold agents and compaction](../guide/cold-returns.md).

## Open a folder or a new agent

Open the menu of an agent, project or past session to use its folder.

| Entry | What opens |
| --- | --- |
| **New agent here** | Open the [new agent sheet](../guide/new-agent.md) for this agent's folder. In **Projects**, use `n` or the **Agents** layer's **New agent** button. |
| **Run** | Run one of the project's [commands](../guide/run-commands.md#run-from-a-header-menu), or open or stop one that runs. The agent's menu uses its project's folder. |
| **Open terminal here** | Open and focus a shell tab in the item's folder. If the folder no longer exists, Simul shows an error. |
| **Open in git block** | Open the repository in Tern's git block. This works when the **Git** chip is off or the repository has no changes. |
| **Show in Files pane** | Open the agent's folder in Tern's file tree. This also works outside a repository. |

These entries need a known folder. **Open in git block** and **Show in Files pane** also need an absolute path.

- On the Mac, Linux and Windows, a small pane can omit **Open terminal here**, **Open in git block** and **Show in Files pane**.
- On the phone, use a desktop window for these three actions.

**Show in Files pane** focuses the agent's pane first. A pinned folder in the file tree stays pinned.
For an agent in another window, Simul shows `No Files pane: no pane … in this window`.

## Edit quick actions

Open the menu for the quick replies on an open card. **Edit quick actions** opens [**Settings → Replies**](../guide/settings.md#quick-actions).

## Copy text

Open an item's menu to copy its text, its path or the command to resume a past session.

| Entry | What goes on the clipboard |
| --- | --- |
| **Copy path** | The folder path, when known. |
| **Copy last message** | The agent's last message. If Simul copies a shortened message, the dock says `Message copied (shortened)`. A copy from the preview has at most 600 characters. |
| **Copy session file path** | The past session's file path. |
| **Copy resume command** | The past session's `cd -- <folder> && omp --resume <file>` command, with quoting for POSIX shells and fish. Simul does not copy a command if a path contains a control character. |
| **Copy card text** | The whole closed card, including its header and preview or steps. This also applies to a card open inside a project when it has no field. |
| **Copy header text** | The header you held on an open card, a crew, a crew member or a project. |
| **Copy cache line text** | The open card's cache line. |
| **Copy context line text** | The open card's context line. |
| **Copy quick replies text** | The text of the quick replies. |
| **Copy body text** | The body of an open parked card. |
| **Copy line text** | The agent, past session or project line you held, including a work line or a session being resumed. |
| **Copy row text** | The row for an agent in a closed window. |

Entries such as **Copy card text** and **Copy line text** take the text you see, including its symbols and counts. A check on the source row confirms the copy.

## Change omp's context or model

*Needs omp.*

Open the agent's menu to change its context or its role. These entries appear when omp is idle or working and Tern still draws its pane.

| Entry | What it does |
| --- | --- |
| **Hand off context** | Sends `/handoff`. omp prepares the summary without interrupting the response. |
| **Compact context** | Sends `/compact` after the current turn. |
| **Switch to** *role* | Changes the role for this session using omp's model cycle, or puts back the thinking level of the role it is on. |

If you see **Now on**, it names the current role, model and thinking level. For a model that you chose for this session alone, **Now on** shows `temporary`.
If the session uses `omp --model`, `default` names the model you chose for that session.

The **Switch to** entries follow the order of your omp model cycle.
Each entry shows the target role and what it will run.
A role with no thinking level of its own keeps the level from the session or from a role the switch passes through.

Switching to a different role needs at least two roles in the cycle.
If the menu offers **Switch to** for the current role, choose it to restore the role's usual thinking level.
For example, **Switch to** `slow · claude-opus-5-5:max` can restore `max` after you change `slow` to `off`.

If omp's cycle cannot reach the role or its thinking level, Simul stops the switch.
Look above the reply field for the reason. If Simul cannot show that field, look for a short notice.
The reason above the field stays until the role, model or thinking level changes.

### Read the context line

*Needs omp.*

Look below the message on an open omp card for the context line.
It can show the context window size, the session's role, model and thinking level, or a cache note.

| What you see | Meaning |
| --- | --- |
| `41%` and a fill | The session uses 41% of its context window. The colour follows omp's thresholds. |
| Red percentage on a closed card | The session reached omp's error threshold. |
| Neutral line | omp supplies no colour thresholds. Other agents can show a plain divider. |
| `1M` alone | The context window size. The session can use the configured `default` role, model and thinking level, or Simul may not know the model. |
| `slow · off · 1M` | `slow` is the role. `off` is the session's thinking level and differs from the role's usual level. `1M` is the window size. |
| `xhigh(auto)` | omp chose this thinking level for the last prompt. It can choose a different level for the next prompt. |
| `temporary · claude-fable-5-2:high` | The session uses a model with no role and shows its thinking level. You can see this after `/switch` or a model choice in the new-agent form. |
| `claude-fable-5-2:xhigh(auto)` | The model can come from the session's own `default` role, as with `omp --model`. Simul can also show the model when it cannot tell which role the session uses. |
| `cold 410K` | Sending to a cold cache would use about 410,000 tokens of context. See [Cold agents and compaction](../guide/cold-returns.md). |

## Project, session and dialog entries

Open the menu where you see the project, past session, closed-window agent, dialog option or parked agent.

| Where | Entries |
| --- | --- |
| Project header or space between lines | **Run** lists the project's [commands](../guide/run-commands.md#run-from-a-header-menu): choose one to run it, or choose **Open** or **Stop** for a run that goes. **Open terminal here**, **Open in git block**, **Copy path**, **Copy header text**. **Move to a sphere** opens [Edit spheres](../guide/spheres-and-focus.md#edit-spheres) with the project picked. **Dismiss all that need you** moves agents from **Needs you** to **Idle** without closing them. It needs at least two such agents in the project. |
| Past session's line | **Open terminal here**, **Copy session file path**, **Copy path**, **Copy resume command**, **Copy line text**. |
| Row for an agent in a closed window | **Open terminal here**, **Copy path**, **Copy row text**. |
| Option in an omp dialog | **Add a note** opens a note field for that option. |
| Parked agent's row | **Close the agent** closes the pane. See [Open a card](../guide/agents-view.md#open-a-card) for when Simul asks you to confirm and when you can use **Undo** instead. |

Simul omits a menu when only its header and the visible-text copy entry
would remain. For other ways to act on an agent, see [Simul keys](keys.md).
