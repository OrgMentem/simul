# Arena

Arena has two pages: **Projects** and [**Kit**](kit.md). Press `2` to open Projects.
Projects groups agents on one card per project in [**By project**](project-layers.md#cards-by-project-or-by-layer).
A card combines agent status with facts from [project layers](project-layers.md).
See the [project page](project-page.md) for project settings.
See [Phone](phone.md#use-the-bottom-bar) for the Arena toggle.

![Project cards with a dot for each agent under the name](../assets/screenshots/projects-dots-wide-dark.png)

## Read a project card

Simul uses the nearest Git repository or, if there is none, the agent's
folder. Agents with no known folder share **Unknown project**, which has no
project page or new-agent button.

In the [**Agents** layer's sheet](project-layers.md#place-a-layer-and-shape-its-card),
**Header** for **Needs you**, **Working** or **Idle** shows dots for that lane.
**Row** gives each agent a line. You can use both. **Idle** includes parked
agents.

- A warning-coloured dot means the agent needs you: it waits for an answer, it
  failed, or Simul does not know yet why it stopped. A green dot means it is
  done and asks for nothing. Both are in **Needs you**. While the agent works,
  its dot takes Tern's colour for running work. A solid ring in the same
  colour means it only waits: for a busy agent, a subagent, a job or a reply.
- A grey dot means idle, and a dashed ring means parked. A count after
  the dots gives the number of agents beyond those shown. The dots' tip
  gives the counts.
- An agent line shows the title and can show why the agent needs you, its
  progress or how long it has been idle.

![Project cards with one line per agent](../assets/screenshots/projects-wide-light.png#only-light)
![Project cards with one line per agent](../assets/screenshots/projects-wide-dark.png#only-dark)

**+N** shows the remaining header facts and unfolds a folded card. Layer rows
can have their own [actions](project-layers.md).

## See the last session

With omp, **Last session** shows the latest closed session. **Header** shows
its age, with the title and session count in the tip. **Row** gives the session
its own line, which resumes it. If older sessions exist, the separate
**N older** button opens the [history explorer](find-sessions.md#browse-a-projects-past-sessions).

## Open an agent

With **Row** on for the agent's lane, its line can open the
[agent card](agents-view.md#open-a-card) inside the project. Only one agent
card opens at a time. It stays open in its lane when you switch to **Agents**,
but opening it in **Agents** does not open it in **Projects**.

Press `⏎` to go to the agent's pane. On the phone, hold the card header and
choose **Open pane**. A selection of the header or `esc` closes the card. A
parked agent offers **Bring back**.

## Fold a project

The empty part of the header toggles the fold. Folding keeps the header
visible and closes any agent card inside. Simul saves up to 64 folds in
project-name order for the next reload.

`j` and `k` move through visible lines. If a fold hides the current line,
the cursor moves to the next visible line or, if none, to the previous one.
With neither, the cursor clears. See [Simul keys](../reference/keys.md#arena-projects).

## Sort project cards

Pinned projects stay first within their list. **Needs you first** orders the
other cards as follows:

- Projects with an agent that needs you come first.
- Among those projects, the earliest known [cache deadline](../decides/prompt-cache.md)
  comes first. Only agents that need you contribute a deadline. Projects
  without a known deadline follow those with one.
- Ties go to the project with more agents, then to the underlying project
  name, ignoring case first. A custom display name does not affect this
  order. **Unknown project** goes last.

The current sort reverses if you choose it again. **Needs you first** becomes
**Needs you last**, and **Name** switches between **A to Z** and **Z to A**.
A numeric fact from a layer that is on, such as **Changed files**, can sort
cards too. Projects without a value go last among unpinned projects in either
numeric direction.

When Projects groups by sphere, the sort only changes the order inside each
sphere. Cards go in their display sphere, or **Other** if they have none. See
[**Shown spheres** and **Edit spheres**](spheres-and-focus.md).

## See projects with no agents

A named Tern session with a known project can have its own card.
[**Settings › Projects › Discovery**](settings.md#spheres) adds active Git
repositories, and a sphere set to **Folders** adds each folder in its
projects folder ([Change a sphere's settings](spheres-and-focus.md#change-a-spheres-settings)).
A sphere shows its first six such cards; **N more found** shows the rest. In
**Other**, repository cards with no agents fold behind **N repositories**.
[Find](find-sessions.md) opens those folds while you search.

Simul names discovered repositories before it applies the sphere filter, so
hiding a project's sphere does not free its name:

- A repository whose folder a project already uses shares its card.
- If no existing project uses a shared name, the discovered repository
  with the first folder path in alphabetical order keeps it.
- Every repository that cannot keep its name gets its parent folder in
  the name, as in `app (work)`. If that name is in use, Simul adds a number,
  starting at `2`.

## New agent

On an agent line, **New agent in this project** `n` opens the
[new-agent form](new-agent.md) at the first message in the primary folder.
**Unknown project** has no folder, so `n` opens the project picker instead.
On a past session line or a layer row, `n` uses that line's folder.

The project card's plus uses the primary folder. The project page's plus
also uses it unless the page targets a specific folder for a move.

Simul uses the [chosen primary folder](project-page.md#pin-the-project-or-change-its-primary-folder)
while it still belongs to the project. Otherwise it uses the card's folder:
the folder with the most agents, or the session or repository folder for a
card with no agents. A linked worktree counts under its main checkout, and an
ovnfs checkout under the folder you opened it on.

**Header** for **New agent** in the **Agents** layer's sheet keeps the plus
available even on a folded card, provided the project has a primary folder.
**Row** puts **New agent** on its own line inside the open card.
