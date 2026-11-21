# Projects

Open **Projects** to see agents that share a project on one card. On a wide
window the cards fill three columns. Named Tern sessions with a known
project still get a card when no agent runs there.

![Project cards with one line per agent](../assets/screenshots/projects-wide-light.png#only-light)
![Project cards with one line per agent](../assets/screenshots/projects-wide-dark.png#only-dark)

## Read a project card

The header shows the project's mark and name. The name comes from the
nearest Git repository, or from the agent's folder if it has no repository.
Agents without a folder share the **Unknown project** card. It has no
mark, plus, or project page.

While a cache is warm, the header shows the earliest deadline, such as
`cold in 4m`. When that deadline passes, the countdown disappears.
See [The prompt cache](../concepts/prompt-cache.md).

Each agent has a line with a status lamp or spinner, its title, and its
reason for needing you, progress, or idle time. A parked agent has a
bring-back control. An exited agent leaves the list.
Use the history at the foot of the card to [find and resume a past session](find-sessions.md).

Pinned projects come first. Next come projects with an agent that needs
you, earliest deadline first. Agent count and then name break ties.

## Open an agent

1. Select an agent's line. Its [full card](agents-view.md) opens inside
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
unfold it. The folded header shows the agent count and how many need you.
A project without agents shows no counts. The deadline and plus stay visible.

Folding closes the open agent card. If the cursor was inside the project,
it moves to the next line below. The `j` and `k` keys skip folded lines.
Simul remembers which projects you folded when you reload.

## The project's page

Select the sliders, mark, or name in the project header to open its page.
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
   press Escape to discard it.

![Project mark editor with icon and colour choices](../assets/screenshots/page-display-name.png)

Switching mark types keeps your colour and PNG path. Projects and
New Agent show the saved name and mark. Search accepts the display name
or the folder name. The folder and Tern session keep their original names.

### Review the project

- **Checks** lists each problem beside its fixes. Choose **show N passing**
  to see checks that passed. Checks flag context files that do not load,
  files over 4,000 tokens or 20% of the starting context, and failures
  to read the starting context. **Fix with agent** prepares a message in
  the project folder for you to review before sending.
- For leftover Git worktrees and confirmed task clones, select **Remove**
  twice to confirm. Checkouts and task folders that another storage
  system manages have no Remove action.
- **The start of a new agent** shows how many tokens omp loads before
  the first message, their share of the model's window, and the five
  largest items. The breakdown estimates the size of the prompt, skills,
  tools, context files, and other items. **What changed** compares earlier
  readings. Refresh this section for a current reading.
- **In Simul** lets you pin the project to the top of Projects.
- **Folders** lists the project's folders. Choose **Make primary** to
  change where new agents start.
- **In omp** opens `/extensions`, `/context`, `/model`, or `/settings`
  in a new full-width Mac tab in the primary folder. On the phone, the
  roster stays open and the new tab appears in the sidebar.

## Start an agent

Select the plus on a project card or its page, or press `n` on the
project in the roster. The [new-agent form](new-agent.md) opens at the
message step with the primary folder selected. The plus also works on a
folded card without unfolding it. No agent starts until you send.

## Layers

A layer is one kind of fact about every project, such as its Git state or
its open pull requests. Agents, History, Git, Forge and Repos come with
Simul. A [layer provider](../reference/layer-providers.md) that you
install adds its own layer. Only available sources have a layer, and
Simul remembers your choices.

Select **Layers** in the top row to see the layers' chips. On a narrow
screen, select the floating layers button above the bottom row; its number
counts the layers that are on. Select a chip's name to turn its layer on or
off. Agents and History are on until you turn them off.

- **agents** shows the project's agents: on a card, one line for each agent
  (as above). As a widget, it shows only what needs you and what works.
- **history** shows the last past session and how many are older.
- **git** shows a non-default branch, `●N` changed files (including
  untracked files), and `↑N` commits to push. Zero counts stay hidden.
  Changes take the warning colour when no agent works in the project.
  Hover for the branch, counts, and last commit age. Select the facts
  to open the folder in Tern's Git block.
- A provider's layer shows its own facts. Hover the chip to read its
  description.
- **forge** shows open pull requests and issues for the project's `origin`.
  Zero counts stay hidden. This chip needs `gh`, a Forgejo token, or a
  provider that supplies the counts. For Forgejo or Gitea, put the token
  on one line in `$XDG_CONFIG_HOME/simul/forgejo/<host>` (usually
  `~/.config/simul/forgejo/<host>`).
- **repos** shows Git repositories that have no project card. Simul looks
  one level under the folders in [Settings → Areas](settings.md#areas). If
  no area has a projects folder, Simul uses your saved new-projects folder.
  If you have not set one, it searches each folder in `SIMUL_ROOTS`, or
  your home folder if the list is empty. A search filter hides them.

### Place a layer and shape its card

A layer that is on has a pen on its chip. Select the pen to open the
layer's sheet. Each row of the sheet starts with the icon of the pivot that
it changes:

- The folder row sets where the layer shows on a project card: **Header**
  (a small widget on the line under the header, with the layer's first fact
  and trend), **Row** (a row of its own), or **Off**. Git shows **Name**
  in place of **Header**, beside the project's name.
- The columns row sets the layer's card in cards by layer: **List**,
  **Table** or **Bars**, when the layer gives values for them. On the Mac,
  `1×`, `2×` and `3×` set how many columns the card spans.

Each layer suggests its own place and card, and your choice replaces it.
The cards change as you choose. In cards by layer, the layer's card scrolls
into view. On a phone, the sheet sits above the bottom row and leaves the
cards visible. Select `‹` to go back to the chips, or `×` to close. On the
Mac, `Esc` goes back, and a second `Esc` closes the chips.

![A layer's sheet on the Mac, under the Layers button](../assets/screenshots/projects-layer-sheet-wide-dark.png)

![A layer's sheet on a phone, above the bottom row](../assets/screenshots/phone-layer-sheet.png){ width="320" }

### Cards by project or by layer

The pivot chooses what each card stands for. On the Mac, choose the folder
chip (cards by project) or the columns chip (cards by layer) before the
Layers button. On a narrow screen, use the projects toggle at the opposite
end of the row from the lane toggle. Tap either half to switch. From
Agents, a tap opens Projects as you left it.

**Cards by project** is the view described above. Git facts sit beside the
project's name. The other layers each have a row, a widget on the line under
the header, or nothing, as you set them. Folding hides them but leaves the
Git facts visible. Each repository from the
repos layer gets a card of its own. Its line shows the name, Git facts, last
commit age, and a plus. Select the line to open the Git block, or the plus
to start an agent there. When the agent starts, the repository gets a
project card. Repositories without a commit in the last 30 days get no card.

![Cards by project with a card for each repository at the end](../assets/screenshots/projects-repos-wide-dark.png)

**Cards by layer** shows one card for each layer that is on. A list card has
a line for every project the layer has facts about, the most urgent first.
A table card has a column for each of the layer's values; a bars card draws
one value as a bar for each project. Totals, when the layer gives them, sit
above. A card wider than one column takes a band across the columns.
Select a line to open the project's page; select a repository's line to
open its Git block. Each layer decides which projects need no look now.
Those projects share one quiet line at the foot of its card: Agents puts
projects with only idle agents there; History puts projects without a
session in the last 30 days there; Git puts a
branch alone, or changes an agent is working on, there; Forge puts issues
without a pull request there; Repos puts repositories without a recent
commit there. A provider marks its own quiet projects.

`j` and `k` (or `↓` and `↑`) step through every line of these cards, as
they step through agents' lines: across the wide cards first, then each
column from the top. In a table card the cursor selects a row. `⏎` does
what a tap on the line does: it opens the project's page, or a repository's
Git block. On a project card, `j` and `k` also stop on each layer's row,
after the agents' lines, and `⏎` on a row opens the project's page (Git's
row: the Git block). The quiet line is not a stop.

![Cards by layer: Agents, omp usage as bars, History, Git, Tracker as a table, Forge and Repos](../assets/screenshots/projects-layers-wide-light.png#only-light)
![Cards by layer: Agents, omp usage as bars, History, Git, Tracker as a table, Forge and Repos](../assets/screenshots/projects-layers-wide-dark.png#only-dark)
