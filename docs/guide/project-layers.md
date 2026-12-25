# Project layers

Layers add facts such as changed files or open pull requests to
[Projects](projects-view.md). **By project** puts facts from several layers
on one card per project. **By layer** puts projects on one card per layer so
you can compare the same facts across projects. Each layer can show different
facts in a project header, in a row or in **New agent**.

## Layers

**What you see: layers** sits beside **Find**. It keeps the Find query and
puts the keyboard away. The eye shows your [Shown spheres](spheres-and-focus.md).
Closing the menu from outside it leaves the cards alone.

The menu can show **Agents**, **Git**, [**Run**](run-commands.md),
[**Health** and **Context**](#compare-health-and-context), **Forge** and
[layer providers](../reference/layer-providers.md) you install.

Simul keeps your layer choices, **Group by** and the sorts, also when you
close its tab and open Simul again. Panes that are open at the same time keep
their own. A new pane starts like the one where you last changed a choice.

### Change the order of layers

Dragging a layer by its grip reorders its facts, rows and layer card. On the
phone, hold the grip before dragging. The
[layout file](../reference/layout-file.md) can order header facts separately.

## Place a layer and shape its card

The sheet for an active layer sets where each fact appears. You can give a
fact several places:

- **Header** puts a short fact in the project header.
- **Row** adds detail to the project card and helps choose what the layer
  card shows.
- **Start** adds facts to the
  [first message page](new-agent.md#step-2-enter-the-first-message), subject
  to the [limits on Start](../reference/limits.md#find-and-project-history).

**New agent** has no **Start** box. **Commands** uses only **Row**.
**Runs** and **Failed runs** can also use **Header** and **Start**.

With no **Header** or **Row** choices, the layer stays off project cards.
Undo under **Facts** restores the layer's choices. **By layer** sets the card
shape when the layer offers a choice. **‹** returns from the sheet to the
menu. In a wide pane on the Mac, `esc` does the same; a second `esc` closes
the menu. A tap outside closes the sheet and the menu. On the Mac, the
layers button does too.

For provider options, the highlight shows the value Simul last sent. If
panes differ, the lowest pane number with a valid choice wins. A busy
provider uses the latest choice on its next run. Undo clears the choice in
this pane.

![A layer sheet with choices for Header, Row and Start](../assets/screenshots/projects-layer-sheet-wide-dark.png)

## Cards by project or by layer

Use **Group by:** in the layers menu to change how Projects groups facts.
Layer cards follow the layers' order.
When Projects groups by [sphere](spheres-and-focus.md), layer cards also
group their projects by sphere.

- **List** shows one line per project. When the line takes taps, the name
  opens the project page and the rest uses the layer's action, if any.
- **Table** can show more facts or trends when you scroll sideways. A row
  uses the layer's action. Its menu offers **Open the project page**.
- **Bars** uses the first numeric fact you choose, when available. The title
  or legend names the measure. The project name opens its page.
- On the phone, Git, Forge and some provider list lines do not take taps,
  even on the project name. Provider file and link actions do not open.

![Cards by layer with usage bars and a table of tracker facts](../assets/screenshots/projects-layers-wide-light.png#only-light)
![Cards by layer with usage bars and a table of tracker facts](../assets/screenshots/projects-layers-wide-dark.png#only-dark)

### Agents

**Header** or **Row** puts facts on the **Agents** card. The
[Last session](projects-view.md#see-the-last-session) fact shows its age,
title and older-session count. The part of a line outside the project name
opens the agent that needs you most, if any.

### Sort the projects on a layer card

Choosing the current order again reverses it. Projects with no value come
last in either direction.

- **Heaviest first** uses the layer's own rule for what needs a look. The
  info button gives the rule. The reverse order is **Lightest first**.
- **Project order** follows the project cards, including their sort and pins.
- A new numeric sort starts high to low.

The [Projects keys](../reference/keys.md#arena-projects) skip the quiet line
when you move through projects.

### Show quiet projects

**N quiet** folds or shows projects that need no look now. The rule depends
on the layer:

- **Agents:** no agent works or needs you, and no session appears from the
  last 30 days.
- **Git:** a branch alone, or changes an agent is working on, with nothing
  to push.
- **Forge:** issues, but no open pull requests.
- **Health:** current, passing checks. **Context** marks no project quiet.
- A layer provider can mark its own projects quiet.
- In a **List**, a project also folds if it has none of the facts shown, no
  lines, buttons or tap action, and nothing that needs a look.

## Git

**Git** shows the non-default branch, changed files and commits to push.
The changed count includes untracked files and uses the main text colour
when no agent works in the folder. Zero counts stay out of sight. The tip
shows the branch, counts and last commit age. The facts and row open Tern's
Git block.

- With **Row**, **Changed files** lists up to eight paths with status
  letters. Green marks additions, renames and copies. The warning colour
  marks changes, red marks deletions and conflicts, and untracked files use
  muted text. A file opens in Tern's editor when available.
- **Commits to push** lists up to eight commit identifiers and subjects. On a
  branch with no upstream, these are the commits that no remote branch has. Simul
  counts none if the upstream is set but gone, or if Git does not track every
  branch of the remote, as in a bare or single-branch clone.
  **Last commit** shows the last subject. The count of remaining files or
  commits opens the Git block.

See [Known limits](../reference/limits.md#find-and-project-history) for what
Git reads. Simul shows no facts for a repository with a filter driver in its
own Git settings. It does not
fetch a missing object in a partial clone. There, changes can show without rename
detection. A timeout can leave the last result in place during a retry.
A provider that asks for Git facts can read them with the **Git** layer off.

## Forge

**Forge** shows counts of open pull requests and issues on `origin` and
omits zero counts. The counts link to their lists on the forge. The row
opens Forge Queue if you have that plugin. With **Row**, **PRs** and
**Issues** list up to eight of each, latest updates first. An item opens on
the forge; the count of remaining items opens the full list.

- For GitHub, use a signed-in `gh`.
- For Forgejo or Gitea, put the token on one line in
  `$XDG_CONFIG_HOME/simul/forgejo/<host>`. The usual path is
  `~/.config/simul/forgejo/<host>`. If the `https` origin uses a port other
  than 443, name the token file `<host>:<port>`.
- Provider counts have no links. A **Forge** row with those counts does not
  open Forge Queue.

If the forge does not know the repository, it supplies no counts. If a read
fails, Simul can keep the last counts while it tries again.

## Compare Health and Context

With omp, **Health** shows checks and **Context** compares the tokens a new
agent starts with. Both read the folder on each card, which can differ from
the primary folder that the [project page](project-page.md#health-and-context)
reads.

- With either layer on, a folder stays eligible for automatic refresh for
  one hour after Projects last shows its card.
- Simul asks for a reading if it is missing, more than 24 hours old, or
  failed more than 10 minutes ago. It does not ask again for a reading in
  progress. In each Simul pane, more than 10 minutes must pass before Simul can
  ask for the same folder again.
- Simul requests up to four projects per batch. The host reads one folder
  at a time. Simul waits for the batch before sending another and treats a
  request with no result after 15 minutes as lost.

A Health row opens [**Checks**](project-page.md#checks). With **Row**,
**Failing checks** and **Passing checks** list the checks. A failure count
can read **2 failing** or **4 checks pass**. The failure list shows up to
three checks, then **N more on the page** if there are more. **Reading**
shows a missing, ongoing, failed or old reading. Simul reads the folder
again by itself; Health has no refresh control.

**Fix** and the removal controls on a Health row draft a message for an
agent. The file icon opens the file except on the phone, where the icon
still appears.

In **Context**, the **Start** fact shows the total. Its **Row** adds a bar to
each project card that opens [the start
breakdown](project-page.md#the-start-of-a-new-agent). **Folders above** and
**Project** show those counts separately when you include them. Without a
usable reading, **Start** shows the reading's status instead.

## Facts from a layer provider

[Layer providers](../reference/layer-providers.md) can show named values
such as `P0 1` or supply their own facts without named values. Zero counts
stay out of sight. **Row** can show [items and actions](../reference/layer-provider-actions.md#items-and-actions)
with the facts. **N more** opens the rest, and a tip shows clipped text in
full within the [display limits](../reference/layer-provider-contract.md#the-answer).
