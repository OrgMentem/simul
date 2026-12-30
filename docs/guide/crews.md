# Crews

With omp, a crew shares one card in the [Agents view](agents-view.md).
An agent that another agent spawns is its child. A child that reports to
its parent is a worker, and a parent with at least one worker is a lead.
Each card groups live agents in the current view through an unbroken
reporting chain.

Simul matches a parent by its omp session. A parent that resumes in
another pane is still the parent, but a different session in the same pane
does not take its place. A parent resumed in another pane does not get the
result of a turn that it asked for earlier: ask the worker for it. Messages
and waits can change lanes, but do not change who belongs to the crew.

Sphere filters can split a crew by hiding an agent in its reporting chain.
If a parent leaves the list, its child can head a crew with its own workers.

## Read a crew card

The header starts with the lead's project mark, as the lead's own card
does, with a badge for the lead's reason. A star on the mark stands for the
whole crew: it moves while any member works, and stands still when
the members only wait. The dots at the right end show the workers, at most three
rows of four. A warning-coloured dot means the worker needs you, and a green dot
means it is done and asks for nothing. The other dots mean what they do in
[Projects](projects-view.md). With more than 12 workers, the header shows one
dot for each state, with the number of workers in that state if there is
more than one. Point at a dot to see the names.
The header keeps the lead's full title when you switch tabs.
Each tab shows the member's short name. Its messages appear below the tabs.

- Tap the header dots on an open crew to see all titles. Select a row to switch tabs.
  The lead's row comes first, and the workers' rows sit under it, indented.
  When the lead finished its turn, never took an idle worker's report and did
  not use that worker in its last turn, that row has **Land**: it asks the lead
  to land the worker's work.
  Each row has an **×** that closes only that agent. Simul asks before it
  closes the lead, and the workers stay open.
  The list grows down to the reply field as its rows need, then scrolls.
- Select **×** on the active tab to close only that agent. If you close the lead,
  the workers stay open. A thin rule sets the lead's tab apart from the workers' tabs.
  If you close the last worker, the lead has a card of its own at once, in its own lane.
  **Undo** brings the crew back. A worker that works has no **Undo**: Simul asks
  before it closes that one.
- Select **×** in the card header to close the crew. In the Idle lane, open the
  card first: a closed crew there is one line, like every idle card. Check the list of
  agents before you confirm. Simul stops their turns and deletes their drafts
  and waiting messages. It leaves agents outside the list open.

The lead's tab comes first, then workers who need you in queue order,
then the other workers in pane order. Workers who need you but have no
queue position come after those with one. Ties follow pane order.

A dot shows the lane, except that an agent that needs you shows an icon
for its reason. A ring marks an agent that only waits: for a busy agent, a
job or a reply.

A closed crew that does not need you shows the lead's to-do. Below it, each
worker that the lead waits for has a line: its open to-do and the count, else
its last step or what it waits for, else its title. The card shows at most three
such lines, and the last one counts the rest. The dot is the one of the header:
filled while the worker works, a ring while it waits. A timer at the end of the
lead's line says what else the lead waits for. While the lead's own subagents
work, their newest step stands there.

If the members run in more than one project, each tab shows the
member's project mark in place of the dot, as on the card header. A
badge on the mark shows the reason of an agent that needs you. A star
moves while that agent works and stands still while it only waits. The tab's tooltip names the project.

`;` and `'` go to the previous and the next tab. They stop at the first
and the last tab.

A worker sends task questions to its parent. It reports a failure after
any retries, and only for a turn its parent started. You see the failure
if you started the turn, cancelled a retry or Simul cannot report it
to the parent. A worker can also need you for an open form or a turn
you started.

To find a worker, see [Find and resume sessions](find-sessions.md).

## Read the Working count

The crew card's lane depends on the lead and all the workers:

- **Needs you** if any of them needs you.
- **Working** if at least one is working and none needs you.
- **Idle** otherwise.

The Working count can include agents in the Working lane whose crew card
appears in **Needs you**.

- In the desktop lane header, `+2 in crews` counts two such agents.
- On the phone, `1+2` means one Working card plus two such agents.

## Leave or join a crew

Touch and hold or right-click the worker's tab to open its
[menu](../reference/menus.md#crew-cards).
**Leave crew (reports to you)** lists the worker separately and makes it
report to you.
Your Leave crew or Join crew stays with the worker when you use **Edit & resend**,
**Rewind to here**, `/branch` or `/fork` in it.
When the lead finished with an idle worker or closed, a message you send the
worker does the same, from Simul or typed in its omp pane. The crew card
shows this note above the reply field: **After you reply, this worker reports
to you.** The note stays visible when omp suggests a reply or you type your own.
The worker reads a note with your prompt that it reports to you now.
A `/` command does not move the worker. Neither does a `?` side question in Simul.
If your omp session is older than this feature, restart it for prompts in its pane
to move the worker.
A worker that leaves sends its parent no report for the messages that are still
open. It can still receive those messages and act on them, and later messages
go through too.

If a worker's folder is gone (for example, a removed worktree), a folder with
a minus takes the place of its project mark.

**Join parent's crew**, in the menu of a crew tab or of a separate card,
makes a child report to its parent, even if it has
always reported to you. Joining does not bring back the reports for
messages that were open when the worker left. If a
parent closes, its worker can appear on a separate card. A child whose
parent is closed cannot join: Simul says so and changes nothing.
