# Find and resume sessions

**Find** `/` narrows **Agents** and **Projects** as you type. Both views share
one query and respect [**Shown spheres**](spheres-and-focus.md). With omp,
Find can also include closed sessions from folders with no project card.
The session explorer browses the history of one folder instead.

## Find an agent

Every word must match, but each can match a different field. Find ignores
case and matches parts of words in the agent's title, project name or
folder, not live messages. For example, `build api` can match an agent
titled `Rebuild` in the `API` project. `build api prod` does not match if
none of its fields contains `prod`.

- **Agents** keeps the whole [crew](crews.md) when one member matches.
- **Projects** keeps the whole project when its name or folder matches. If
  only its lines match, it keeps just those agent and session lines. Other
  layer rows can stay. A project with no match disappears.
- In **Agents**, `window:2` finds agents in closed window 2 and
  `window:first` finds agents in the first window if it is closed. These
  queries work when [**Settings › Display › All windows**](settings.md#display)
  is off.

Lane counts count cards. The **Agents** tab counts agents, including crew
members.

`⏎` closes the field and keeps the query. If the first result is an agent,
Simul opens its card. A funnel marks a query with the field closed, and a
history icon beside it means Find includes closed sessions. **×** clears the
query, as does `esc` while the field is open. On the
[phone](phone.md#use-the-bottom-bar), **Done** (the back arrow) closes the
keyboard and keeps the query.

## Find closed sessions

With omp, each word can also match a closed session's title, folder, project
display name or the first 400 bytes of its first prompt. Find leaves out
sessions Simul sees as active or is resuming. It also leaves out any session
that already appears as an agent in a closed window.

The history control appears next to **×** when extra closed sessions match:

- **+N closed** means Find excludes the extra results; **N closed** means it
  includes them. Narrow or short screens show the history icon and count.
- Find adds the extra results automatically if no agent, closed-window agent
  or project history line matches.
- If you turn the extra results off, Find does not add them automatically
  until you clear the query. If you turn them on, they stay on for later
  queries.

In **Agents**, **History** sits under **Idle**, or below the lane on a small
screen. It gives the total and shows up to 50 matches, newest first, with
titles, folder names and ages.

In **Projects › By project**, the **Last session** row shows the newest
match. The project card must be open with
[**Row** on for **Last session**](projects-view.md#read-a-project-card).
Older matches go in the [session explorer](#browse-a-projects-past-sessions).
**Other folders** holds matches without a project card. When **Projects**
groups by sphere, each sphere can have its own **Other folders** card.

See [Known limits](../reference/limits.md#find-and-project-history) for how
soon results appear.

## Browse a project's past sessions

With omp, **N older** on the **Last session** row opens the session explorer
for that folder. It counts all older sessions in the folder when Find is
clear, or only older matches when Find includes closed sessions. The
new-agent form has the same **N older** for its folder; see
[New agent](new-agent.md#step-2-enter-the-first-message).

The session explorer lists the newest sessions first, with titles, ages and
turn counts when available. **Show N more** or moving past the last visible
row adds up to 50 rows at a time. A session summary can show its duration,
model, **First prompt**, **Last reply** and **Files** the agent changed. On a
narrow screen the summary replaces the list; **Sessions** returns to it.
The explorer has no **Close** button: `esc` or a click outside closes it on
the Mac, and a pull down or a tap outside closes it on the phone. Opened
from the new-agent form, its **Back** returns to the form.

On a project card, the dock shows the title and age of the current session
line. See the [project shortcuts](../reference/keys.md#arena-projects) and the
[explorer shortcuts](../reference/keys.md#session-explorer).

![A project's older sessions in the explorer](../assets/screenshots/projects-older.png)

## Resume a past session

omp resumes the session in the same folder from **History**, a project
history line or **Resume** in the explorer. `⏎` resumes from a project
history line or the explorer. Tern opens a new tab in the background. The
tab goes to the Tern session with the project's name, and Simul makes that
session if it does not exist. On the
[phone](phone.md), the tab opens on the Mac.

While omp opens, a spinner marks the pending session on an open project
card. The history line can show the previous session. When the agent
appears, Simul opens its card if it is in the spheres in view. If you are
typing in an agent's field or Find is open at that moment, the card stays
closed. A find query that is still on after you leave Find clears if it would
hide the card.

If the launch fails, **Simul could not resume a session** appears and the
history line returns. If the agent does not appear within 30 seconds, **The
session did not resume** appears and the line returns. After you close a
resumed agent, its session can return to the latest history line within a
few seconds. See [Known limits](../reference/limits.md#session-folders-and-project-cards)
for folders a project card's history can miss.
