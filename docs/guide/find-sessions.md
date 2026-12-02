# Find and resume sessions

## Find an agent

1. Open **Find** in either view or press `/`.
2. Type words from the agent's title, project, or folder. Every word must
   match. Find ignores case and does not read live message text.
3. Press `⏎` to open the first match and keep the query. Press `esc` or
   click × to clear it. On a phone, ‹ closes the keyboard and keeps the query.

Both views share the query and respect the areas in view. The lane counts
show matches; the **Agents** tab shows the total.

- In **Agents**, Find keeps the whole crew if one crew member matches.
- In **Projects**, Find keeps the whole project if its name or folder matches.
  If only lines match, Find narrows the agent and session lines to those matches. Other layer rows can stay.
  A project with no match disappears.

Use `window:2` to find agents in a closed window, or `window:first` to find
agents in the first window. These queries work even with
**[Settings → Display → All windows](settings.md#display)** off.

Opening an agent or another tool leaves the field and keeps the query.
Lane headers, view tabs, project controls, and scrolling the results keep
the phone keyboard open. The funnel marks an active query even when the
field is closed. A history icon beside it marks closed results.

## Find closed sessions

The history control next to × searches all indexed closed omp sessions.
It matches each word against the title, folder, or the first 400 bytes of
the first prompt. It includes sessions too old for the project explorer
and folders without a project card. Active and resuming sessions stay out.

The control shows **+N closed** when off and **N closed** when on. On a
narrow or short display it shows the history icon and count. Tapping it
keeps the phone keyboard open.

- Simul turns on closed results when they match and no agent or project
  history line already matches.
- If you turn closed results off, they stay off until you clear the query.
- If you turn closed results on, they stay on for later queries.

In **Agents**, **History N** lists up to 50 matches, newest first, with
title, folder, and age. It sits under **Idle** on a wide display or under
the visible lane on a narrow display. If there are more matches, narrow
the query. In **Projects**, matches in the project's folder appear on
its card. **Other folders** holds the rest, grouped by sphere if grouping
is on.

Select a result to resume its session in a new Tern tab in that folder.
See [Known limits](../reference/limits.md) for index and refresh details.

## Browse a project's past sessions

In **Projects**, a card shows the project's most recent closed omp session.
Use `j` or `k` to move through agent and history lines. On a history line,
the dock shows the session title and age.

Select **N older ›** or press `o` on the project to open its session
explorer. **N** counts every older closed session in the project's folder,
and the explorer lists all of them, 50 at a time: select **Show more** at
the end of the list, or move past the last row. When closed results are on,
**N older** counts the matches in Find.

The explorer shows the title, age, and turn count. Select a session to see
its duration, model, first request, last reply, and the paths of files it
changed. On a phone, the summary replaces the list. Use the back control
to return to the list.

Use `j` and `k` or `↑` and `↓` to move. Press `esc` to close the explorer.

![A project's older sessions in the explorer](../assets/screenshots/projects-older.png)

## Resume a past session

1. Select the latest history line on a project card, or press `⏎` on it.
   For an older session, choose **resume** or press `⏎` in the explorer.
2. Stay on Simul. Simul opens a new tab without taking focus and
   moves it into the project's Tern session. The history line now shows
   the previous session.
3. Look for a spinner beside the title at the top of the project card.
   When the agent appears, its card opens in place. Simul clears Find
   if it would hide the agent.

If you see `Simul could not resume a session` or `the session did not resume`, the history line returns so you can try again.
When you close the resumed agent, its session returns to the latest history line within a few seconds.
