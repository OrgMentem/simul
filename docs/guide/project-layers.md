# Project layers

Use layers in [Projects](projects-view.md) to compare facts such as
changed files or open pull requests across projects.

## Layers

Open **What you see: layers** beside **Find**. It keeps your Find query
and puts the keyboard away. Use the eye to see your [Shown spheres](spheres-and-focus.md).

1. Select a layer to turn it on or off. A check marks a layer that is on.
2. Select outside the menu to close it. This does not act on the cards.

The menu can show **Agents**, **Git**, [**Run**](run-commands.md),
[**Health** and **Context**](#compare-health-and-context), **Forge** and
[layer providers](../reference/layer-providers.md) you install.

### Change the order of layers

Use a layer's grip to change the order of its facts, rows and layer card.

- With a mouse, press the grip and drag the layer to its new place.
- On the phone, touch and hold the grip, then drag the layer to its new place.

Use the [layout file](../reference/layout-file.md) to order header facts separately.
Simul keeps your layer choices.

## Place a layer and shape its card

Select the pen beside a layer that is on. Its sheet replaces the menu.

1. In **Facts**, check **Header** for short facts or **Row** for details. **Row** also helps choose what the layer card shows.
2. To add facts to the [first message page](new-agent.md#step-2-enter-the-first-message), check **Start**.
3. In **By layer**, choose **List**, **Table** or **Bars** if the sheet offers a choice.
4. Select the back arrow to return to the menu or the cross to close it.

You can choose more than one place for a fact.

**New agent** has no **Start** box. **Commands** uses only **Row**.
**Runs** and **Failed runs** can also use **Header**.

- On the Mac in a wide pane, press `esc` to return to the menu, then `esc` again to close it.

Clear all **Header** and **Row** boxes to leave the layer off project
cards. Use undo for **Facts** to restore the layer's choices.
See [Known limits](../reference/limits.md#find-and-project-history)
for when **Start** can show a layer.

If a provider offers options, choose a value in the sheet. The highlight
shows the value Simul last sent. The lowest pane number wins if windows
differ. A busy provider uses the latest choice on its next run. Undo
clears the choice in this window.

![A layer sheet with choices for Header, Row and Start](../assets/screenshots/projects-layer-sheet-wide-dark.png)

## Cards by project or by layer

Use the bottom toggle or **Group by:** in the layers menu. **By project**
shows one card per project. **By layer** shows one card per layer.

- On a narrow phone, the [toggle](phone.md#use-the-bottom-bar) can show **Project** and **Layer**.
- A **List** card shows one line per project. Where the line allows taps, its name opens the project page. The rest uses the layer's action, if any.
- A **Table** card can show more facts or trends when you scroll sideways. Select a row for the layer's action. Its menu offers **Open the project page**.
- A **Bars** card uses the first numeric fact you choose, when available. The title or legend names what it measures. Select a project's name to open its page.
- On the phone, Git, Forge and some provider list lines do not take taps, even on the project name.
- On the phone, file and link actions from layer providers also do not open.

Layer cards follow the layers' order. If Projects groups the cards by
[sphere](spheres-and-focus.md), layer cards group their projects too.

![Cards by layer with usage bars and a table of tracker facts](../assets/screenshots/projects-layers-wide-light.png#only-light)
![Cards by layer with usage bars and a table of tracker facts](../assets/screenshots/projects-layers-wide-dark.png#only-dark)

### Agents

Use **Header** or **Row** to show facts on the **Agents** card.
See [Last session](projects-view.md#see-the-last-session) to show the latest
session's age, title and older-session count. Select the part of a line
outside the project name to open the agent that needs you most, if any.

### Sort the projects on a layer card

Select the sort chip on a layer card to open its sort menu.
Select the current order in the menu again to reverse it.
Projects with no value go last in either direction.

- **Heaviest first** uses the layer's definition of what needs a look. Select the info button to read it. Reversing it shows **Lightest first**.
- **Project order** follows the project cards, including their sort and pins.
- A new numeric sort starts high to low.

Use the [Projects keys](../reference/keys.md#projects-view) to move through
the lines and use their actions. The keys skip the quiet line.

### Show quiet projects

Select **N quiet** to see the projects the layer says need no look now.
Select it again to fold them. What counts as quiet depends on the layer:

- **Agents** treats projects as quiet when no agent works or needs you and no session appears from the last 30 days.
- **Git** treats a branch alone or changes an agent is working on as quiet when there is nothing to push.
- **Forge** treats projects with issues and no open pull request as quiet.
- A layer provider can mark its own projects quiet.

## Git

Read **Git** for the non-default branch, changed files and commits to push.
Simul includes untracked files and omits zero counts. The changed count
uses the main text colour when no agent works in the folder. Hover for
the branch, counts and last commit age. Select the facts or row to open
Tern's Git block.

With **Row**, **Changed files** lists paths with status letters.
Green marks additions, renames and copies. The warning colour marks
changes. Red marks deletions and conflicts. Untracked files use muted
text. Select a file to open it in Tern's editor when available.

**Commits to push** lists the commit identifiers and subjects.
**Last commit** shows the last subject. Git lists up to eight files and
eight commits to push. Select the count of the rest to open the Git block.

See [Known limits](../reference/limits.md#find-and-project-history) for
what Git reads. Simul shows no facts for a repository with a filter
driver in its own Git settings. A timeout can leave the previous result
in place while Simul retries.

## Forge

Read **Forge** for open pull requests and issues on `origin`. Zero counts
stay out of sight. Select a count for its list on the forge. Select the
row to open Forge Queue, if you have that plugin.

Choose **Row** for **PRs** or **Issues** to see up to eight of each, in
order of the latest updates. Select an item to open it or the line that
counts the rest to open the full list.

- For GitHub, use a signed-in `gh`.
- For Forgejo or Gitea, put the token on one line in `$XDG_CONFIG_HOME/simul/forgejo/<host>`. The usual path is `~/.config/simul/forgejo/<host>`. When the origin is an `https` address with a port other than 443, Simul reads that port. Name the token file `<host>:<port>` for it.
- A layer provider can supply Forge counts. These counts have no links, and their Forge row does not open Forge Queue.

If the forge does not know the repository, it supplies no counts. If a
read fails, Simul can keep the last counts while it tries again.

## Compare Health and Context

*Needs omp.*

Turn on **Health** or **Context** in the layers menu. Simul reads one
project at a time when a reading is missing or older than a day.
See [the project page](project-page.md#health-and-context) for what the readings cover.

Select a Health row to open [**Checks**](project-page.md#checks).
Choose **Row** for **Failing checks** or **Passing checks** to see their
lists. The failure count can read **2 failing** or **4 checks pass**.
The list shows up to three failures and **N more on the page**.

**Reading** shows a missing, ongoing, failed or old reading. Use refresh
on a row to read its project again or on the Health card to read them all.
Projects with current, passing checks are [quiet](#show-quiet-projects).

Choose **Fix** or a removal control on a Health row to draft a message
for an agent. Select the file icon to open the file.

- On the phone, the file icon shows but does not open the file.

In **Context**, **Start** shows the total. Check **Row** for **Start**
to add a bar to each project card. Select the bar to open [the start
breakdown](project-page.md#the-start-of-a-new-agent). Choose **Folders
above** or **Project** in the layer sheet to see those counts separately.

## Facts from a layer provider

Read each named value, such as `P0 1`. Zero counts stay out of sight.
A provider without named values can show its own facts.
Hover over clipped text to read it in full.

Choose **Row** to see any items that go with a fact. Choose **N more**
to open the rest. See [Layer providers](../reference/layer-providers.md).
