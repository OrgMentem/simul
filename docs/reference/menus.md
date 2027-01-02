# Right-click menus

Simul's menus act on the agent, project or session named in the menu header,
even when the cursor selects a different item. The item's state controls
which actions appear; the part under the pointer or your finger controls
which visible text you can copy.

Right-click on the Mac, Linux and Windows, or touch and hold on the phone.
On a keyboard, `m` opens the menu of the selected card or line: see
[Open a menu with the keyboard](#open-a-menu-with-the-keyboard).
A text field opens Tern's editing menu with **Paste**. The card's header
still opens the card menu while a field is open.

On an open card, the prompt and the response open a message menu. It has
only the message's entries; the agent's entries stay on the header. The
first entry copies the part you hold: **Copy prompt** on your prompt,
**Copy answers** on your answers to a question, and **Copy response** on
the rest. On your own prompt, **Edit & resend** and **Rewind to an earlier
message…** follow, as the prompt's pen and rewind buttons do. The other
copies of the turn come last. While you type a reply, a hold on the message
keeps the reply field.

On the phone, a touch and hold on a word of the message selects it, with
handles and **Copy**. For the message menu, hold the time line under the
prompt, or the space beside a line of text. The card header's **Copy**
also has the copies.

## Open a menu with the keyboard

Press `m` in **Agents** or **Projects**. In a crew card, the menu is the open
tab's. In Kit, `m` is **Move**.

- `↑` and `↓` go from row to row.
- A letter other than `m` goes to the next row that starts with it. `j` and
  `k` step if no row starts with them.
- `→` or `⏎` opens a submenu in place of the menu. After `→` its first row is
  marked. After `⏎` no row is marked: go to one with `↓` or a letter. `←`,
  `esc` or its title goes back.
- `⏎` does what the marked row says. If the row opens a question, the
  question starts on **Cancel**: `→` goes to the button that confirms.
- After `⏎` on a row, or in such a question, `⏎` does nothing more until you
  press another key, paste, click, or leave it for two seconds. So a held `⏎`
  does one thing only.
- `m` closes the menu, and so does `esc` when no submenu is open. The menu
  also closes when the marked row goes away.

A menu that `m` opened does not have the row that copies the text you hold,
such as **Copy card text**.

## Change an agent's state

| Command | Does |
| --- | --- |
| **Open pane** | Go to the agent's pane, on the device where you choose it. From the phone, the Mac's window goes there too. Only small panes and the phone show it; elsewhere, press `⏎`. A parked or exited agent does not have it. |
| **Snooze** | Move an agent's card from **Needs you** to **Idle** until it wakes. |
| **Dismiss** | Move an agent from **Needs you** to **Idle** without closing its pane. An agent that works but waits for you to act outside the chat goes back to **Working**. The × on the card closes the agent instead. |
| **Wake: back to needs you** | Put a snoozed agent back in the queue. |
| **Restart on omp** *version* | Restart an idle agent on an older omp at once. If it has background jobs or subagents, a sheet asks first. If Simul does not know the target version, it shows **Restart on newer omp**. |
| **Restart for live details** | Restart an idle omp that runs without Simul's extension. The menu says **Runs without Simul's extension**. Simul asks first because it cannot check for background jobs or subagents. |
| **Review restart** | Check the restart options for an idle omp when Simul cannot tell if its profile loads the extension. |
| **Install guide** | Open [Add the omp feed](../install.md#add-the-omp-feed) when the profile lacks the extension or Simul cannot check it. |
| **Restart it (Tern stopped drawing it)** | Restart an omp pane that Tern does not draw: at once while it is idle and has no background jobs or subagents; otherwise the restart sheet asks first. In **Needs you**, use **Restart** on the card. |
| **Join parent's crew** | Makes a child that reports to you report to its parent, which becomes its lead. |
| **Leave crew (reports to you)** | Makes a child that reports to its parent report to you instead. |

**Snooze** needs more than two minutes of cache time.
A card that waits for you in the middle of its turn, for example to act outside the chat, has no **Snooze**: use **Dismiss**. The same holds for a crew with such a member.
If omp can compact while idle, the snooze must end before compaction.
On a [crew](../guide/crews.md) card, **Snooze** snoozes every member that needs you.
It needs at least one of them with a warm cache.
The card wakes when the first warm member reaches its wake time, or when a member needs you again. All its snoozed members wake together.
**Wake: back to needs you** also wakes them all.
See [The prompt cache and cold returns](../decides/prompt-cache.md).

The [crew](../guide/crews.md#leave-or-join-a-crew) entries appear only for a
child with an omp session.

## Crew cards

A [crew](../guide/crews.md) card has a menu for the crew and a menu for each
member.

- The crew menu opens from the crew's header, its cache line and the space
  around the tabs. A closed crew card opens it from any part of the card.
  It acts on the whole crew: **Snooze**, **Wake: back to needs you**, the
  folder entries for the lead's folder, **Copy path** and **Copy header text**
  (**Copy card text** on a closed card).
  The × on the header closes the whole crew.
- A member's menu opens from its tab or its row in the member list. It is the
  same menu as the header of the member's own card, without **Snooze** and
  **Wake: back to needs you**. On a crew, these two act on all members. To
  reach a member's menu, open the crew card.
- The parts of the open tab, such as its update and its quick replies, open
  the menu of that member.

**Dismiss**, **Leave crew (reports to you)**, **Join parent's crew**, the
restart entries, the copies of the turn and the session, and omp's context
and model entries
act on one agent of the crew. They appear only in the menu of its tab.

## Open a folder or a new agent

| Command | Does |
| --- | --- |
| **New agent here** | Opens the [new agent sheet](../guide/new-agent.md) for the agent's folder. In **Projects**, `n` still works, and **New agent** is available when the **Agents** layer places it in the header or the row. |
| **Run** | Lists the project's [commands](../guide/run-commands.md#run-from-a-header-menu). Active runs offer **Stop**, and runs with a URL also offer **Open**. An agent's menu uses its project's folder. |
| **Open terminal here** | Open and focus a shell tab in the item's folder. If the folder no longer exists, Simul shows an error. |
| **Open in git block** | Open the repository in Tern's git block. This works when the **Git** chip is off or the repository has no changes. |
| **Show in Files pane** | Open the agent's folder in Tern's file tree. This also works outside a repository. A parked agent does not have it. |

The folder actions need a known folder. **Open in git block** and
**Show in Files pane** also need an absolute path.

Pane size controls which entries appear:

- At 77 columns or fewer, or 26 rows or fewer, Simul omits **Open terminal
  here**, **Open in git block** and **Show in Files pane**. A pane of 80 × 26
  or 77 × 30 omits them; a pane of 78 × 27 does not omit them for its size.
- In the same small panes, the **Run** submenu has the Run row's commands
  and active runs, and Simul omits **Add command…**. A single entry shows
  directly in the menu. The Run row's **⋯ N more**
  lists the other commands when the row is visible. If the row is hidden,
  the project page's [**Commands**](../guide/run-commands.md) lists them.
- In the same small panes, the **Run** submenu holds at most eight rows,
  the separator included. With more runs than fit, it keeps the newest ones
  and ends with **All runs…**. This entry opens the project page, where
  **Commands** lists each active run with **Open** and **Stop**.
- At 26 rows or fewer, such as a phone on its side, a menu with a submenu
  fits the screen. If it is too tall, Simul omits its dim lines, such as the
  name and **After you answer**, and its separators. With more than eight
  entries left, the **Switch to** entries go under **Switch model**. If there
  are still more than eight, the last plain entries go under **More**.

On the phone, use a desktop window for the terminal, git block and Files
pane actions.

**Show in Files pane** focuses the agent's pane first. A pinned folder in the file tree stays pinned.
The menu of an agent in another window does not have it.

## Move an agent to another project

**Move to project…** opens a list of your projects. Type to search it on the
Mac, or scroll it on the phone. Choose a project, then select **Move to**
*project*. The files of the project that the agent leaves stay in their
folder.

1. omp moves the session to the folder of the project.
2. omp restarts there, so the agent gets the bundles and lists of the
   project's [sphere](../guide/spheres-and-focus.md).
3. omp reloads, so the agent follows the instructions of the new project.
4. The agent's tab goes to the Tern session named like the project. Simul
   makes the session if there is none. Your view stays where it is.

The next turn reads the whole context again without the prompt cache. The
line over the projects shows its size. Before that turn, Simul tells the agent
that its earlier files are still in the old folder. To go back, move the agent
again.

The entry is there for an idle omp on this computer, also a hibernated one,
which wakes first. Simul does not move an agent that has background jobs or
subagents, because the restart would stop them. A crew's header does not have
the entry: open the crew and use the menu of one member. The other members
stay in their project.

**Only its tab** is the first row when the agent's tab is in the Tern session
of another project. It moves the tab to the session of the agent's own
project. omp does not restart, a hibernated agent sleeps on, and a working
agent works on.

If a step fails, the move stops there, and a notice says what was done and
what you can do.

## Edit quick actions

The quick replies on an open card offer **Edit quick actions**, which opens
[**Settings › Replies**](../guide/settings.md#quick-actions).

## Copy text

| Entry | What goes on the clipboard |
| --- | --- |
| **Copy path** | The folder path, when known. |
| **Copy prompt** | The message that began the agent's current turn, without the sender's name that Simul adds. If Simul copies a shortened prompt, the dock says `Prompt copied (shortened)`. Simul keeps at most 16,000 characters. |
| **Copy answers** | Your answers to the agent's newest question in the turn, each under its question. |
| **Copy response** | The agent's last message, or what an open question shows. If Simul copies a shortened message, the dock says `Message copied (shortened)`. A copy from the preview has at most 600 characters. |
| **Copy turn** | The prompt, your answers and the response as Markdown, under the headings `Prompt`, `Answers` and `Response`. |
| **Copy session file path** | The agent's omp session file, or a past session's file. |
| **Copy resume command** | The `cd -- <folder> && omp --resume <file>` command for the agent's session or a past session. |
| **Copy card text** | The whole closed card, including its header and preview or steps. This also applies to a card open inside a project when it has no field. |
| **Copy header text** | The target header on an open card, a crew or a project. |
| **Copy tab text** | A crew member's tab or its row in the member list. |
| **Copy update text** | The need or work update of the open tab on a crew card. |
| **Copy tab row text** | The tabs or the member list of an open crew card. |
| **Copy cache line text** | The open card's cache line. |
| **Copy context line text** | The open card's context line. |
| **Copy quick replies text** | The text of the quick replies. |
| **Copy body text** | The body of an open parked card. |
| **Copy line text** | The target agent, past session or project line, including a work line or a session being resumed. |
| **Copy row text** | The row for an agent in a closed window. |

Visible-text entries such as **Copy card text** and **Copy line text** include
the symbols and counts you see. A check on the source row confirms the copy.
The resume command uses quoting for POSIX shells and fish. Simul does not copy
it if a path contains a control character. Simul offers
**Copy prompt**, **Copy answers** and **Copy turn** only for an agent whose
turn this Mac reads.

When a menu has two or more copy entries, Simul puts them under one **Copy**
submenu. A menu with one copy entry shows it directly. In small panes, two
copy entries also show directly. The last entry copies the held text, such
as **Copy card text** or **Copy header text**. The menu of a message on an
open card shows its copies directly and has no entry for the held text.

## Change omp's context or model

The context and role entries need an omp agent whose pane Tern still draws.
The agent must be idle, working or waiting on a question. On a question,
the entries appear under **After you answer** once Simul knows the agent's
session; a question in the first moments of a session may not show them
yet. Simul runs your pick once the question closes and the agent is back at
its prompt in the same session. A cancelled question also runs it: the pick
asked for the command. Until then the foot of the open card shows the pick
with a × that cancels it. A reload of Simul also cancels it, and so does a
change to another session. A role or an effort does not wait for your answer
when omp runs Simul's current extension: it changes at once.

| Command | Does |
| --- | --- |
| **Compact context…** | Opens the compaction sheet. It says what the next send costs as is and gives one button for the recommended method. **Other choices** lists **Summary** (Simul picks `/compact remote` or `/handoff`; see [Which summary Simul runs](../decides/prompt-cache.md#which-summary-simul-runs)), **Snapcompact**, **Shake** and **Leave as is**, each with the context after it and its cost through the next send. A tap on a choice runs it; a tap outside only closes the sheet. A handoff runs beside the current turn. While the agent works, **Snapcompact** and **Shake** wait for the turn to end, and Simul refuses them if the reply field holds your text. |
| **Effort** | Sets the session's thinking level: `auto`, `off`, `low`, `medium`, `high`, `xhigh` or `max`. **Now** names the current level. |
| **Switch to** *role* | Changes the role for this session, or puts back the thinking level of the role it is on. |

On an agent that Tern hibernated, a pick wakes the agent first. The role or the
effort then changes from what the running session reports. A message that you
send meanwhile waits in the reply field and goes after the change.

When **Now on** appears, it names the current role, model and thinking level.
It shows `temporary` for a model you chose for this session alone. With
`omp --model`, `default` names the session's own model.

**Switch to** entries follow the order of your omp model cycle. Each shows
the target role and what it will run. A role with no thinking level of its
own keeps the level of the session.

Switching to a different role needs at least two roles in the cycle. If the
current role offers **Switch to**, that entry restores its usual thinking
level. For example, **Switch to** `slow · claude-opus-5-5:max` can restore
`max` after you change `slow` to `off`.

Simul's omp extension changes the role or the effort in one step. Nothing is
typed into the agent's pane. While the agent works, its next request goes to
the new model. If the model does not have the effort, or omp has no key for
the role's models, nothing changes.

An omp that started with an older extension, and one on another host, get omp's
own model and thinking keys instead. Simul presses them until the session shows
the role or the level. A role with no level of its own can then keep the level
of a role on the way. Restart an older omp to change that.

If the role or the effort does not change, Simul says why. A red [mark](../guide/replying.md#what-the-reply-field-shows) in the
reply field gives the reason until you tap it, or the role, model or thinking
level changes. If Simul cannot show the field, it gives a short notice.

### Read the context line

On an open omp card, the context line below the message can show the context
window size and a cache note on the left, and the session's role, model and
thinking level on the right. Each half [opens a panel](../guide/agents-view.md#context-line-what-the-agent-holds-and-runs-on).

| What you see | Meaning |
| --- | --- |
| `41% of 1M` and a fill | The session uses 41% of its context window of one million tokens. The colour follows omp's thresholds. |
| Red percentage on a closed card | The session reached omp's error threshold. |
| Neutral line | omp supplies no colour thresholds. Other agents can show a plain divider. |
| `slow · off` | `slow` is the role. `off` is the session's thinking level and differs from the role's usual level. |
| `default` | The session uses the configured `default` role, model and thinking level. |
| `model` | Simul does not know the model. |
| `xhigh(auto)` | omp chose this thinking level for the last prompt. It can choose a different level for the next prompt. |
| `temporary · claude-fable-5-2:high` | The session uses a model with no role and shows its thinking level. You can see this after `/switch` or a model choice in the new-agent form. |
| `claude-fable-5-2:xhigh(auto)` | The model can come from the session's own `default` role, as with `omp --model`. Simul can also show the model when it cannot tell which role the session uses. |
| `cold 410K` | Sending to a cold cache would use about 410,000 tokens of context. See [The prompt cache and cold returns](../decides/prompt-cache.md). |

## Project, session and dialog entries

| Where | Entries |
| --- | --- |
| Project header or space between lines | **Run**, **Open terminal here**, **Open in git block**, **Copy path**, **Copy header text**. **Move to a sphere** opens [Edit spheres](../guide/spheres-and-focus.md#edit-spheres) with the project picked. **Dismiss all that need you** moves agents from **Needs you** to **Idle** without closing them, or back to **Working** when they work but wait for you to act outside the chat. It needs at least two such agents in the project. |
| Past session's line | **Open terminal here**, **Copy session file path**, **Copy path**, **Copy resume command**, **Copy line text**. |
| Row for an agent in a closed window | **Open terminal here**, **Copy path**, **Copy row text**. |
| Option in an omp dialog | **Add a note** opens the [note field for that option](../guide/dialogs.md#add-a-note-to-an-option). |
| Parked agent's row | **Close the agent** closes the pane. See [Open a card](../guide/agents-view.md#open-a-card) for when Simul asks you to confirm and when you can use **Undo** instead. |

Simul omits a menu when only its header and the visible-text copy entry
would remain. For other ways to act on an agent, see [Simul keys](keys.md).

## Tern's Git menus

Simul adds two entries to Tern's own menus in a review or a Git block. Both
work for a repository on this machine and act on the open agent that
[changed the file](../guide/agents-view.md#see-which-agent-changed-a-file).

| Where | Entry |
| --- | --- |
| Changed file, also in the Files pane's **Changes** tab | **Show the agent that changed this** goes to that agent's pane. |
| Picked lines of a diff | **Quote into the agent’s reply** puts them into that agent's [reply field](../guide/replying.md#quote-into-a-reply). From a Git block that is not a review, the quote has only the file and the line numbers. |
