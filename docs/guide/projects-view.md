# Projects

Open **Projects** to see agents that share a project on one card. On a wide
window the cards fill three columns. Named Tern sessions with a known
project still get a card when no agent runs there.
Choose repositories in [**Settings → Projects → Areas**](settings.md#areas) to show them
as projects even when they have no agent. Select the project name to open
its page, or press `n` to open a new agent in that folder.
If a project already uses the repository's folder, you see one card. If only
the name matches, Simul adds the parent folder to the repository's name,
such as `app (work)`. If that name also exists, Simul adds a number.

![Project cards with a dot for each agent under the name](../assets/screenshots/projects-dots-wide-dark.png)

## Read a project card

The header shows the project's mark and name, then the facts that your
layers place in the header, aligned to the right. The name comes from the
nearest Git repository, or from the agent's folder if it has no repository.
Agents without a folder share the **Unknown project** card. It has no
mark, plus, or project page.

In the header, a layer's facts stand in pairs, one over the other, in the
order you check them: Git's changed files over its commits to push, and
Forge's PRs over its issues. A pair keeps the line of a fact that a
project does not have, so each fact stays in its place. The branch
stands alone. After six facts, **+N** opens the rest. Git's counts show
Tern's diff and push icons; they and the PR count use the quiet text
colour, and changes that no agent works on use the main text colour.
A thin rule stands between two layers. Git and Forge show no layer icon
in the header. A layer with one fact in the header, such as Context's
start, shows its icon above the fact. This is also true when the other
fact of its pair is missing.

Under the name, a small dot stands for each agent. The header does not
get taller. The dots come in this order: agents that need you (warning
colour), agents that work (accent colour), agents that wait for a busy
agent (an accent ring), idle agents (grey), and parked agents (a dashed
ring). After 12 dots, a count shows the rest. Hover over
the dots to read the counts. The dots are the **Agents** layer's
**Needs you**, **Working** and **Idle** facts in the header, and they are
all that the layer shows by default. Uncheck one of them to remove its
dots; parked agents go with **Idle**. To show more, open the layer's sheet
(see [Place a layer and shape its card](#place-a-layer-and-shape-its-card)).

![Project cards with one line per agent](../assets/screenshots/projects-wide-light.png#only-light)
![Project cards with one line per agent](../assets/screenshots/projects-wide-dark.png#only-dark)

Check **Row** for **Needs you**, **Working** or **Idle** in the sheet to give each agent of that lane a line (parked agents go with **Idle**). Each line has a
status lamp or spinner, its title, and its
reason for needing you, progress, or idle time. The lamp of an agent that
needs you has the warning colour, and its title is bold. The rows of your
layers come after the agents, under a thin line. Select a layer's row to do
that layer's action: Git's row opens the folder in Tern's Git block, Forge's
opens Forge Queue, Health's and Context's open the project page at its
checks or its start, and a provider can give its row an action. A row
without an action does nothing. On the phone, the actions that would act
on the Mac's window (Git, Forge, a provider's file or link) show without a
tap. Select the mark or the name to open the project page. A parked agent has a
bring-back control. An exited agent leaves the list.
Check **Row** for **Last session** to show the last past session after
the agent lines, and use its history to [find and resume a past session](find-sessions.md).
A card with nothing under its header closes under it, as a folded card does.

Pinned projects come first. Next come projects with an agent that needs
you, earliest deadline first. Agent count and then name break ties.

## Open an agent

1. With a lane's **Row** checked, select an agent's line. Its [full card](agents-view.md) opens inside
   the project, with the previous agent's line above it if there is one.
2. Select the text on the open card to jump to the agent. Two quick taps
   on the same card also jump there.
3. To stay in Projects, select another line to open that agent instead.
   Select the open card's header or press `esc` to close it.

The project header stays visible as you scroll. Only one agent card opens
at a time. If you switch to **Agents**, the same card stays open in its lane.
Opening a card in Agents does not open it in Projects.

## Fold a project

Select an empty part of the header to fold the card. Select it again to
unfold it. The folded header shows what the layers' **Header** settings
put there, as the open card's header does.

Folding closes the open agent card. If the cursor was inside the project,
it moves to the next line below. The `j` and `k` keys skip folded lines.
Simul remembers which projects you folded when you reload.

## The project's page

Select the mark or name in the project header to open its page.
Press `esc` or select the back arrow to return to Projects.

### Change the name or mark

1. On the project page, select the mark or pencil, or press `e`.
2. Enter a **display name**, or clear it to use the folder name again.
3. Choose a mark:

    | Mark | What it shows |
    | --- | --- |
    | Initial | The first letter or digit of the display name, in the project colour. |
    | Icon | One of 12 symbols, in the same colour as the initial. |
    | File | A PNG from your Mac, up to 256 KiB, in its own colours. Choose the file itself rather than a symbolic link. |

4. Choose **Save** or press Enter to apply the name and mark together.
   If the save fails, the editor keeps your draft. Choose **Cancel** or
   press Escape to discard it. With no changes in the draft, the back
   arrow closes the editor and the page together.

![Project mark editor with icon and colour choices](../assets/screenshots/page-display-name.png)

Switching mark types keeps your colour and PNG path. Projects and
New agent show the saved name and mark. Find accepts the display name
or the folder name. The folder and Tern session keep their original names.

### Review the project

- **Checks** lists each problem beside its fixes. Choose **show N passing**
  to see checks that passed. Checks flag context files that do not load,
  files over 4,000 tokens or 20% of the starting context, a start over
  your [start budget](settings.md#start-budget), and failures to read the starting
  context. **Fix with agent** prepares a message in the project folder for
  you to review before sending. For a start over budget, choose **Tighten with agent** or use **Change the budget** to open [**Settings → Projects → Start budget**](settings.md#start-budget).
- For leftover Git worktrees and confirmed task clones, select **Remove**
  twice to confirm. After the first tap the button names the folder:
  **Remove NAME? tap again**. If the list changes before the second tap,
  so that the folder is gone, the question is dropped and you tap again
  for the next folder. Checkouts and task folders that another storage
  system manages have no Remove action. Remove refuses a task folder
  with uncommitted changes, a stash, or a commit that no remote holds.
- **The start of a new agent** shows how many tokens omp loads before
  the first message, their share of the model's window, and the five
  largest items. The breakdown estimates the size of the prompt, skills,
  tools, context files, and other items. **What changed** compares earlier
  readings. Refresh this section for a current reading.
- **In Simul** lets you pin the project to the top of Projects.
- **Folders** lists the project's folders. Choose **Make primary** to
  change where new agents open.
- **Commands** lists the commands of the project card's folder for the
  [Run layer](#run-commands): the commands on the Run row first, then
  the others. Each line shows the command, where it came from, and any
  other command with the same name. Choose **Pin** to give a command a
  button on the row, **↑** to move a pin up, **Unpin** to remove it, and
  **Forget** to remove a command that you added. **Add** opens Tern's
  prompt for a new command.
- **In omp** opens `/extensions`, `/context`, `/model`, or `/settings`
  in a new full-width Mac tab in the primary folder. On the phone, Simul
  stays open and the new tab appears in the sidebar.

## New agent

Press `n` on the project in Simul, select the plus on the project's page,
or select the plus at the right end of a project header. The
[new-agent form](new-agent.md) opens at the message step with the
primary folder selected. The plus also works on a folded card. No agent
opens until you send.

The plus is the **Agents** layer's **New agent** fact, and it is off by
default. In that layer's sheet, check **Header** to put it in the header,
or check **Row** for a **New agent** line after the agent lines.

## Layers

A layer is one kind of fact about every project, such as its Git state or
its open pull requests. Agents, Git, Run, Health, Context and Forge
come with Simul. A [layer provider](../reference/layer-providers.md) that
you install adds its own layer. Only available sources have a layer, and
Simul remembers your choices.

Select the eye at the start of **Find** in the bottom row to open its menu,
**What you see**. In Projects it has two tabs at its foot, **Layers** and **Areas**
(Areas only when [areas](areas-and-focus.md) are on). The eye opens the
menu at **Areas** when it has that tab. The menu hangs from
Find on the Mac, and rises over the bottom row on a phone, at most half the
screen high. The cards behind it stay in sight and keep their scroll. A tap
on a card or a control behind the menu only closes the menu. With Find open,
the eye puts the keyboard away and keeps your query.

**Layers** lists the layers in their order. Select a layer's name to turn it
on or off; a check marks the layers that are on. Agents is on until you
turn it off. To change the order, press and drag a layer to its new place
(on a phone, touch and hold, then drag). The dots at the right end of each
row show that the row drags. The pen is not a handle. The one
order sets the widgets beside the name, the agent lines and rows on a
project card, and the cards by layer. To give the widgets beside the name
an order of their own, use the [layout file](../reference/layout-file.md).

Use the **Group by:** toggle at the head of **Layers** to switch between
[cards by project and cards by layer](#cards-by-project-or-by-layer).
The sort chip sits on what it sorts: one above the project grid, or one on
each layer card for its own lines.

Above the project grid, the chip shows the current order. Select it to
choose **Needs you first**, **Name**, or a number from a layer that is on,
such as Git's changed files. Select the current order to reverse it:
**Needs you first** becomes **Needs you last**, and **Name** switches
between **A to Z** and **Z to A**. A project with no value for the number
goes last in either direction. When the grid groups projects by area, the
chip sorts the projects inside each area and keeps the areas in their order.

- **agents** shows the project's agents and its past sessions. By default,
  a card shows only the dots of its agents under the name (see
  [Read a project card](#read-a-project-card)). Check **Row** for
  **Needs you**, **Working** or **Idle** for one line for each agent in
  that lane, and **Row** for **Last session** for the last past session
  line after them.
  Its facts count the agents that need you, work, or are idle (a dot for
  each agent, in the header and in cards by layer), and give the last past session's age.
  Hover over the age to read the session's title and how many sessions
  there are. Its
  **New agent** fact is a button, not a count (see
  [New agent](#new-agent)). In cards by layer, the **Agents** card shows
  only what you checked in the header or the row: the dots of the checked
  lanes, and with **Last session** checked, the session's age, title and
  how many sessions are older. Select the line of a
  project with an agent that needs you to open that agent's card, the one
  that needs you most.
- **git** shows a non-default branch, a stacked-files icon with the number of
  changed files (including untracked files), and an upload icon with the
  number of commits to push, beside the project's name. Zero counts stay
  hidden. The changed count takes the main text colour when no agent
  works in the project.
  Hover for the branch, counts, and last commit age. Select the facts
  to open the folder in Tern's Git block. Check **Row** for a count in the
  layer's sheet to list it under the Git row: **Changed files** gives a
  line for each changed file (its status letter and path; select one to
  open it, except a deleted file). The letter takes the colours of Tern's
  Git card: green for added, the warning colour for modified, red for
  deleted or conflicted, muted for untracked. **Commits to push** gives a line for each
  commit, and **Last commit** its subject. Git lists up to eight of each,
  then a line with how many more, which opens the Git block.
  Git checks up to 64 folders at a time. It gives visible cards priority
  and keeps earlier results while it checks the other folders.
  If a batch times out, Git checks smaller groups. If one folder times
  out on its own, Git keeps its last result and retries it separately
  after five minutes. The other folders continue to update.
  Git reads a folder without running any program that the folder's own Git
  settings name. A folder whose own settings define a filter driver shows
  no git facts, because Git cannot check its files without running that
  program.
- **run** shows the commands you can run in the project, and the runs
  that Simul started. See [Run commands](#run-commands).
- A provider's layer shows each value it names, once: a plain count says
  its name (`P0 1`), and a zero count stays hidden. A provider that names
  no values shows its own facts. Facts and buttons wrap, and
  you can hover over clipped text to read it in full. If a folder has
  more than eight items, select **N more** to see the rest. A provider can
  give a value lines of its own, which show under its row when you check
  **Row** for that value (see [layer providers](../reference/layer-providers.md)).
- **forge** shows open pull requests and issues for the project's
  `origin`, beside the project's name. Check **Row** for **PRs** or
  **Issues** to list the eight updated last under the Forge row, each with
  its number and title; select one to open its page, or the last line to
  open the list on the forge.
  Zero counts stay hidden. This chip needs `gh`, a Forgejo token, or a
  provider that supplies the counts. For Forgejo or Gitea, put the token
  on one line in `$XDG_CONFIG_HOME/simul/forgejo/<host>` (usually
  `~/.config/simul/forgejo/<host>`). The built-in Forge read checks at most
  64 folders per run. It gives visible cards priority and rotates through
  the folders, keeping earlier counts until it checks them again.
  When a read fails (for example `gh` is signed out, the network is down, or
  the host refuses the token or is slow to answer), the project keeps its last
  counts and the next run tries again. A repository that the host does not
  know has no counts.
  Select a project's Forge row to open the Forge Queue plugin filtered to
  that repository (without Forge Queue, nothing opens). Select a count to
  open the repository's pull requests or issues page. Counts that a
  provider supplies have no links, and their row does nothing.
- **health** and **context** show each project's checks and its start;
  see [Health and Context](#health-and-context).

### Run commands

The **Run** layer starts a project's commands from Simul, for example
`zensical serve` for a docs site, and keeps track of what it started. It
is on until you turn it off.

Simul finds a project's commands in the project card's folder:

| File | Commands |
| --- | --- |
| `mkdocs.yml` or `zensical.toml` | `docs`: `zensical serve` when the requirements or `pyproject.toml` name zensical, else `mkdocs serve` |
| `package.json` | each script except `pre…` and `post…` scripts, through pnpm, bun, yarn or npm (from the lock file) |
| `justfile` | each recipe |

Select **+** on the Run row, or **Add** on the
[project's page](#review-the-project), to add your own command. Type
`name: command` (for example `docs: zensical serve`) or only the command.
When two sources give the same name, the first one wins: your own
commands, then `mkdocs.yml`, `package.json` and `justfile`.

The Run row has a button for at most three commands. These are your
pins, then your own commands. When a project has no pins, Simul chooses
servers (`dev`, `start`, `serve`, `docs`, `preview`), then `test`, then
`build`. Select **⋯ N more** to show every command, each with **Run** (to
run it once) and **Pin**. Select **Less** to close the list.

The Run sheet has three facts, all in the row by default. **Runs** shows
`● docs:8000` for each run that goes (in the header too, if you check it)
and a line for each run that did not fail. **Failed runs** shows `test ✗1`
and a line for each failed run. **Commands** is the row only: the command
buttons, **⋯ N more** and **+**. Uncheck it to keep only the runs.

When you run a command, Simul opens a shell in the folder, types the
command, and puts the shell in Tern's deck. Your view does not move. The
command keeps running in no tab. Tern's deck and the Run row show it:

- The row's facts show each run: `● docs:8000` while it runs, `test ✗1`
  when it failed. Select a fact to open its address, or its terminal.
- Each run has a line with its buttons. A moving play icon marks a start.
  A check or a stop icon marks an ended run, with its age. The buttons are **Open** (its
  local address, in a browser beside Simul), **Log** (its terminal beside
  Simul; **Hide** puts it back in the deck), and **Stop** (`⌃C`). A run
  that ended has **↻** to run it again in a new terminal, and **✕** to
  close the terminal. The old terminal closes with **↻** only when it is
  in the deck, runs nothing, and you never opened it with **Log**: a
  terminal you looked at may hold your own work.
- A second **Run** of a command that runs shows its terminal. It does not
  start the command again.
- In cards by layer, the **Run** card lists the runs of every project:
  failed runs first, then running ones. **Stop all** stops each one.
- Tern's widget bar can show **Simul: runs** (palette › Edit widgets…):
  the number of runs and failed runs. Its hover card has **Open**, **Log**,
  **Stop** or **Close** for each run.

Each Tern window keeps its own runs: Simul in another window does not show
them.

Simul tracks only the runs that it started. A server that you started in
your own shell is not on the row. If it holds the same port, Simul's run
of that command fails. A run needs zsh, bash or fish. If you close a
run's terminal, the run goes too. If a project's card goes away while a
run goes on, the **Simul: runs** widget still lists the run.

### Health and Context

Health and Context bring the checks and the start of each project's page
into the view, so you can compare every project at once. Both are off
until you turn them on. While one is on, Simul asks omp for a new reading
of each project card's folder that has none or a reading older than a
day, one folder at a time.

- **health** is a row on each project card. Its facts: **Failing checks**
  counts them in red ("2 failing", or "4 checks pass" when none fail), and
  in the row each failing check stands under it with its fixes as buttons:
  **Fix** opens the new-agent form with a message
  in the project folder, the file button opens the file, and **Remove** on
  a leftover worktree opens a message that asks an agent to remove it. No
  fix runs until you send. After three checks, a last line points to the
  page. **Passing checks** says how many pass, and in the row lists them.
  **Reading** shows a reading that needs a look: none yet, one under
  way, one that failed, or one older than a day, with a button that takes
  a new reading. By default the row holds Failing checks and Reading.
  A project whose checks all pass is quiet. Its card in
  cards by layer has a button that takes a new reading of every project.
  A spinner shows while Simul takes a new reading.
  Select the row to open the project page at its checks.
- **context** shows what a new agent starts with: its size beside the
  project's name, and one bar for each project in cards by layer. Check
  **Row** for **Start** to show the bar under the project too. **Folders
  above** and **Project** give the size of those two parts. Each bar has
  three parts: what every project
  starts with (the start of a new agent in an empty folder: omp's prompt,
  tools, your own skills, MCP servers and files), what the folders above
  the project add (an area's `AGENTS.md`, and the skills and MCP servers of
  an area's `.agents` bundle), and what the project adds itself (its context
  files, and the skills and MCP servers of its own config). With a
  [start budget](settings.md#start-budget) set, a line across every bar marks it, and a
  start over it is bold. While projects are grouped by area, each area's
  group says what its folders above add. Select a project's bar to open
  the project page at its start.

The parts are estimates, as on the page: omp gives one count for the whole
start. Each reading runs omp in the project folder. What every project
starts with comes from one more run of omp in an empty folder, which the
readings of the next two minutes share, so a batch of projects runs omp
once each. Skills and MCP servers count as the project's when the folder
has agent config of its own (such as `.agents/skills` or `.omp/mcp.json`);
else they count as what the folders above add. A reading without the empty
folder's count shows them as every project's until the next reading.

### Place a layer and shape its card

A layer that is on has a pen on its row in the eye's menu. Select the pen to
open the layer's sheet. Its rows:

- **Facts** lists the facts that the layer can show, each with an example
  from your projects (one that is not zero, when a project has one). A
  phone's sheet leaves the examples out, so the three boxes fit.
  Check **Header** to show a fact in the project's
  header. The header shows up to four facts on one line. Select **+N**
  to show the remaining facts below it. Check **Row** to show a fact in the layer's row
  and in cards by layer. A fact can be in both places. Many facts have
  two forms: a short one in the header, and in the row the same fact with
  its lines under the row (Health's failing checks, Git's changed files,
  Forge's pull requests, Run's runs).
  For Agents, **Needs you**, **Working** and
  **Idle** are dots under the name in the header, and a line for each agent
  of that lane in the row. **Last session** is the session's age in the
  header, and the last session line in the row. Check **Start** to show a
  fact on the new agent's [first message page](new-agent.md#step-2-enter-the-first-message),
  in the layer's panel above the message. Agents shows its three lanes and
  its past sessions there until you change it. **New agent** has no
  **Start** box. With no **Header** or **Row** box checked, the layer is not on project
  cards. The undo button gives back the layer's own facts.
- In cards by layer, the columns row sets the layer's card: **List**,
  **Table** or **Bars**, when the layer gives values for them. Every card
  is one column wide. In cards by project the row does not show.
- A provider can offer options, such as a time window. Each window
  highlights the value Simul sent in the last run. Before the first run,
  no value is highlighted. If windows have different values, the choice
  from the lowest pane number wins. Undo clears only the choice in this window.
  If a run is busy, the latest choice applies when the next run starts.

Each layer suggests its own facts and card, and your choice replaces it.
The cards change as you choose. In cards by layer, the layer's card scrolls
into view. The sheet takes the menu's place, in the menu's own box, so the
cards stay in sight. Select `‹` to go back to the menu, or `×` to close. On
the Mac, `Esc` goes back, and a second `Esc` closes the menu.

![A layer's sheet on the Mac, in the eye's menu above Find](../assets/screenshots/projects-layer-sheet-wide-dark.png)

![A layer's sheet on a phone, in the eye's menu above the bottom row](../assets/screenshots/phone-layer-sheet.png){ width="320" }

### Cards by project or by layer

The pivot chooses what each card stands for. It is a toggle with two
halves: the lit half shows its word (**By project** or **By layer**; on a phone, **Project** or **Layer**), and the other half shows its icon.
Click or tap either half to switch. The toggle is in the bottom row (on a
narrow screen, at the opposite end of the row from the lane toggle) and at
the head of the eye's menu's **Layers**. From Agents, a tap on the row's
toggle opens Projects as you left it.

**Cards by project** shows the facts you select for each header and row.
Folding the card leaves the header visible. Selecting **+N** on a folded
card opens the card and shows the remaining header facts.

**Cards by layer** shows one card for each layer that is on, in the layers'
order. A list card has a line for every project the layer has facts about,
the most urgent first. The lines share columns: the project names, then one
column for each fact in the layer's row, then the layer's chart. Numbers
line up on the right and text on the left. A project without a fact leaves
that column empty. The longest text, such as Agents' session title or Git's
branch, takes the free room and ends in "…". Agents' three lanes share one
column of dots. When a card is too narrow for the facts beside the names,
every line puts its facts under the project's name.
A table card has a column for each fact in the layer's row, in that order,
then its trends as charts. Scroll sideways to see more columns. Project
names stay on the left. Scroll down to move past the layer's action buttons.
A bars card draws the first number among those
facts as a bar for each project, and its title names that fact (Context's
legend names its three parts instead). Both change as you check and
uncheck facts. Totals, when the layer gives them, sit above. While
projects are grouped by area, a list or bars card groups its lines by area
too.
Each card names the order of its lines in a chip at the end of its head.
Select the chip to choose: **Heaviest first** (the lines that need a look
first, by the layer's own rule, which the list's ⓘ names; a list or table
card starts with it, and turned round it reads **Lightest first**), **Project order** (the order of the cards
by project, with the project sort and pins), or one of the layer's number facts, high to low (a bars card
starts on its bar's fact). Select the order in use to turn it round. A line
with no value goes last either way. The cards keep the layers' order.
Select a project's name on a line to open its project page. Select the rest
of the line to do the layer's action (Git opens the Git block; a provider
can choose one for a folder or an item, such as opening a file). A line
without an action does nothing. A table row does the layer's action; its
right-click menu opens the project page.
Each layer decides which projects need no look now.
Those projects share one quiet line at the foot of its card: Agents puts
projects with only idle agents and no session in the last 30 days there;
Git puts a
branch alone, or changes an agent is working on, there; Forge puts issues
without a pull request there. A provider marks its own quiet projects.
Select the quiet line to show those projects as lines after the others,
and select it again to hide them.

`j` and `k` (or `↓` and `↑`) step through every line of these cards, as
they step through agents' lines: card by card in the layers' order, each
card from the top. In a table card the cursor selects a row. `⏎` does
what a tap on the line does.
On a project card, `j` and `k` also stop on each layer's row,
in the layers' order, and `⏎` does what a tap on that row does (Git's
row opens the Git block). The quiet line is not a stop.

![Cards by layer with omp usage as bars and Tracker as a table](../assets/screenshots/projects-layers-wide-light.png#only-light)
![Cards by layer with omp usage as bars and Tracker as a table](../assets/screenshots/projects-layers-wide-dark.png#only-dark)
