# Find and resume sessions

Use **Find** to narrow the cards in **Agents** and **Projects**. To
continue a closed omp session, find it by name or browse a project's past
sessions.

## Find an agent

Use **Find** in either view. Both views keep the same query and follow
your choice in [**Shown spheres**](spheres-and-focus.md).

1. Select **Find** or press `/`. The field opens.
2. Type words from the agent's title, project name or folder. Simul
   updates the cards as you type. Each word must match. Case does not
   matter. Find does not look at live messages.
3. Press `⏎` to close the field and keep the query. If the first result
   is an agent, Simul opens its card.

The lane counts show cards. The **Agents** tab counts agents, including
crew members.

- In **Agents**, Find keeps the whole [crew](crews.md) if one crew member
  matches.
- In **Projects**, Find keeps the whole project if its name or folder
  matches. If only its lines match, Find shows only the matching agent
  and session lines. Other layer rows can stay. A project without a
  match disappears.

In **Agents**, type `window:2` for agents in closed window 2 or
`window:first` for the first window. These queries work when
[**Settings → Display → All windows**](settings.md#display) is off.

A funnel marks a query when the field is closed. A history icon
beside it means Find includes closed sessions. To clear the query,
select **×** or press `esc` while the field is open.

On the [phone](phone.md#use-the-bottom-bar), tap **Done** (the back arrow)
to close the keyboard and keep the query.

## Find closed sessions

*Needs omp.*

Use **Find** to look for a closed omp session, even if its folder has
no project card.

1. Open **Find**. The field is ready for your query.
2. Type words from the session's title, folder, project display name
   or the first 400 bytes of its first prompt. Each word must match.
   If closed sessions match, a history control appears next to **×**.
3. If the history control is off, select it. Simul adds the closed
   results. It leaves out sessions it sees as active or is resuming.
4. Select a session from the results below. omp [resumes it in a new Tern tab](#resume-a-past-session).

**+N closed** means the extra closed results are off. **N closed** means
they are on. On narrow or short screens, look for the history icon and
the count. Simul can turn on closed results if nothing else matches.
If you turn them off, they stay off until you clear the query. If you
turn them on, they stay on for later queries.

- In **Agents**, look for **History** under **Idle** or below the lane on
  a small screen. It gives the total count and lists up to 50 matches,
  newest first, with the title, folder name and age. To narrow the
  results, add words to Find.
- In **Projects**, switch to [**By project**](project-layers.md#cards-by-project-or-by-layer).
  The **Last session** row shows the newest matching session for the project.
  Open the card and turn on
  [**Row** for **Last session**](projects-view.md#read-a-project-card) to
  see it. Use the [session explorer](#browse-a-projects-past-sessions)
  for older matches. **Other folders** holds matches without a project
  card. When **Projects** shows spheres, each sphere can have its own
  **Other folders** card.

See [Known limits](../reference/limits.md#find-and-project-history) for how
soon results appear.

## Browse a project's past sessions

*Needs omp.*

In **Projects**, use **By project** to browse closed omp sessions by
folder. Open the project card to see its **Last session** row when
[**Row** is on for **Last session**](projects-view.md#read-a-project-card).
Use `j` or `k` to move through agent and session lines. On a session
line, the dock shows its title and age.

1. Select **N older** on the **Last session** row or press `o` on the
   project. The session explorer lists past sessions, newest first.
2. To see more sessions, choose **Show N more** or move past the last
   visible row. Simul adds up to 50 rows. The list shows the title,
   age and turn count when available.
3. Select a session to read its summary. It can show the duration,
   model, **First prompt**, **Last reply** and **Files** the agent changed.

**N older** counts all older sessions in the folder when Find is clear.
When Find includes closed sessions, it counts the older matches.

On a narrow screen, the summary replaces the list. Choose **Sessions**
to go back. See [Simul keys](../reference/keys.md#session-explorer) for the
explorer's shortcuts.

![A project's older sessions in the explorer](../assets/screenshots/projects-older.png)

## Resume a past session

*Needs omp.*

To continue in the same folder, choose a session from **History**, a
project card or the session explorer.

1. Select the session line, or choose **Resume** in the explorer.
   You can also press `⏎` on a project history line or in the explorer.
   Tern opens a new tab without taking focus. If Simul finds a Tern
   session for the folder, it puts the tab there.
2. In **Projects**, look for a spinner beside the session title if the
   project card is open. The history line can show the previous session
   while omp opens.
3. When the agent appears, look for its open card in Simul. Simul clears
   Find if the query would hide the agent.

On the [phone](phone.md), Tern opens the new tab on the Mac.

If you see **Simul could not resume a session** or **The session did not
resume**, the history line returns so you can try again. After you close
the resumed agent, its session can return to the latest history line
within a few seconds.
See [Known limits](../reference/limits.md#session-folders-and-project-cards)
for folders that a project card's history can miss.
