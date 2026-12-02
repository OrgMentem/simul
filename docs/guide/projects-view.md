# Projects

Open **Projects** to see the agents that share a project on one card.
Open [the project page](project-page.md) to change a project's name or mark.
Use [project layers](project-layers.md) to show facts and compare projects.
Use [Run commands](run-commands.md) to run commands in a project folder.

- On desktop, press `2` or select **Projects**.
- On the phone, use the [Projects toggle](phone.md#use-the-bottom-bar).

If you see one card per layer, switch to [**By project**](project-layers.md#cards-by-project-or-by-layer).
Use [Shown spheres](spheres-and-focus.md) to choose which projects you see.

![Project cards with a dot for each agent under the name](../assets/screenshots/projects-dots-wide-dark.png)

## Read a project card

Read the name and mark to identify the project. Simul uses the nearest
Git repository or, if there is none, the agent's folder. Agents with no
known folder share **Unknown project**. That card has no project page
or new-agent button.

Each dot under the name stands for an agent. Hover over the dots to see
the counts. A warning-coloured dot marks an agent that needs you, and
an accent dot marks one at work. A solid ring means the agent waits for
a busy agent. A grey dot means idle, and a dashed ring means parked.
A count after the dots shows how many more agents there are.

In the [**Agents** layer's sheet](project-layers.md#place-a-layer-and-shape-its-card),
use **Header** for **Needs you**, **Working** and **Idle** to choose which
dots you see. Use **Row** for those facts to show a line per agent.
**Idle** includes parked agents. Each line shows the title and can show
why the agent needs you, its progress or how long it has been idle.

![Project cards with one line per agent](../assets/screenshots/projects-wide-light.png#only-light)
![Project cards with one line per agent](../assets/screenshots/projects-wide-dark.png#only-dark)

Select **+N** in a project header to read more facts. On a folded card,
this also opens the card. Select a layer's row to use its action, if it
has one. Select the project name or mark to open the project page.

## See the last session

*Needs omp.*

Use **Last session** in the **Agents** layer's sheet to see the latest
closed omp session. **Header** shows its age. Hover there to see the
title and session count. **Row** shows the session on its own line.
See [Find and resume sessions](find-sessions.md#browse-a-projects-past-sessions)
to open the project's history.

## Open an agent

With **Row** on for the agent's lane, select its line to open
the [agent card](agents-view.md#open-a-card) inside the project.

- Select the open card's message or select its header twice quickly to jump to the agent.
- Select another agent line to open that card instead.
- Select the open card's header or press `esc` to close the card.
- If the agent is parked, use **Bring back** on its card.

Only one agent card opens at a time. If you switch to **Agents**, the
card stays open in its lane. Opening a card in Agents does not open it
in Projects.

## Fold a project

Select an empty part of the header to fold the card. Select it again to
unfold the card. Folding leaves the header visible and closes any open
agent card inside it. Simul remembers folded cards when you reload.

Use `j` and `k` to step through the visible lines. If folding hides the
selected line, the cursor moves to the next available line or the one
above. See [Simul keys](../reference/keys.md#projects-view) for more keys.

## Sort project cards

Select the sort chip above the cards to choose **Needs you first**,
**Name**, or a number from a layer that is on, such as **Changed files**.
Select the current order again to reverse it. **Needs you first**
becomes **Needs you last**. The **Name** order switches between **A to Z**
and **Z to A**.

**Needs you first** puts projects with an agent that needs you before
other projects. The earliest [cache deadline](../concepts/prompt-cache.md)
comes first, then Simul uses agent count and name to break ties. Pinned
projects stay first. Among the other projects, those with no value for a
numeric sort go last in either direction. If Projects groups the cards
by sphere, the sort changes the order inside each sphere.

When you have spheres, Projects shows each card in its display sphere.
Cards without a display sphere appear in **Other**. Use
[**Edit spheres**](spheres-and-focus.md#edit-spheres) to move them.

## See projects with no agents

Look for a project card even when no agent runs there. A named Tern session
with a known project can have a card of its own.

Turn on [**Discovery** in Settings → Projects](settings.md#spheres)
to see active Git repositories as project cards. If a repository card
in **Other** has no agent, it folds behind **N repositories**. Select
that label to see the cards. Find opens the list while you search.

A repository shares a card if a project already uses its folder. If only
the name matches, Simul includes the parent folder, as in `app (work)`.
It can also add a number if that name is in use.

## New agent

With a project selected, press `n` to open the [new-agent form](new-agent.md)
in its primary folder. It opens at the first message. You can also use the
plus on the project page.

To show a plus on the project card, check **Header** for **New agent** in
the [**Agents** layer's sheet](project-layers.md#place-a-layer-and-shape-its-card).
The plus works on a folded card. Check **Row** instead to show
**New agent** on its own line.
Simul opens the agent when you send the message.
