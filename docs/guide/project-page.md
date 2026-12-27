# The project page

A project's page sets its name and mark in [Projects](projects-view.md).
When Simul knows the project's folders, the page lets you set the primary
folder for **New agent**. With omp, it checks that folder and measures what
a new agent loads there. **Commands** uses the folder of the card instead,
and also lists the [active runs](run-commands.md#manage-the-command-list) of
the project's folders.
See [Project page keys](../reference/keys.md#project-page).

## Change the name or mark

The pencil opens the name field. The mark opens the same menu without the
keyboard. A tap on a mark type, colour, symbol or image saves it at once.
**File** saves when you choose an image, if the project has no image path yet.
The name saves with `⏎` or when you leave the field. **Use folder name** or
an empty name uses the folder name. The mark can use:

- **Auto:** the [logo that Simul finds](#the-logo-that-simul-finds) in the
  project's folder. Without one, the logo of the project's sphere shows, and
  without that, the first letter of the name. Every project starts with Auto.
- **Sphere:** the [logo of the project's sphere](spheres-and-focus.md#give-a-sphere-a-logo)
  in place of the project's own. The choice shows while the sphere has a logo,
  but not while Auto shows that logo.
- **Initial:** the first letter or digit of the name in your chosen colour.
- **Icon:** your chosen symbol and colour.
- **File:** a PNG, JPEG, WebP or SVG of at most 256 KiB from the host computer.
  Pick one of up to 12 images: first the logos that other projects use, then
  images from this project's folder. Simul finds them by name, as it does for
  [a sphere's logo](spheres-and-focus.md#give-a-sphere-a-logo). For another
  image, type its path and press `⏎`. Simul does not accept symbolic links. A
  path that does not load shows an error under the field and saves nothing. A
  folder move in Simul updates the path. If you move the folder another way,
  pick an image from that folder again.

**Undo** puts back the name and mark as they were when you opened the menu.
`esc`, a tap on the mark or a tap outside the menu closes it. The other
actions on the page work while the menu is open.

[New agent](new-agent.md) and Projects use the saved name and mark.
[Find](find-sessions.md) matches the display name and the folder name.
Neither the folder nor the Tern session changes name.

![The project page with the display name and mark editor open](../assets/screenshots/page-display-name.png)

### The logo that Simul finds

Simul looks in each project's folder once a day, and again when you open the
mark menu. It takes a PNG, JPEG, WebP or SVG of at most 256 KiB whose name is
only a word such as `logo`, `icon`, `mark` or `favicon`, with or without the
project's name, a size or a theme: `docs/logo.svg`, `acme-icon-128.png`. App
icon sets of Xcode and Android and `.idea/icon.svg` count too.

Simul leaves out an image that can be of something else:

- one with another name in it, such as a sponsor's logo;
- one in an example, a test, a plugin or a folder with an unknown name, unless
  the image has the project's name;
- one in another Git repository inside the project;
- the logo that a project template put there, such as Vite's or Flutter's;
- a wide logo with text, which is too small to read as a mark.

For a logo that Simul does not take, use **File**. For no logo, use
**Initial**.

## Review the project

### Pin the project or change its primary folder

**Pin to the top** under **In Simul** puts the project before others in its
list. **Make primary** sets where new agents from the card or page start.
The card's own folder still supplies the [command list](run-commands.md#manage-the-command-list).

### Checks

With omp, **Checks** reports problems in the primary folder:

- A context file does not load: **Open** reads it, and **Fix with agent**
  drafts a message.
- A loaded context file exceeds 4,000 tokens or 20% of the start:
  **Tighten with agent** drafts a message.
- The start exceeds your [start budget](settings.md#start-budget):
  **Tighten with agent** drafts a message, and **Change the budget** opens
  Settings.

Review drafts in [New agent](new-agent.md) before sending them. If Simul
cannot read what omp loads, **Checks** says why. Simul tries again
10 minutes after the failure if the page is open. Otherwise, it tries when you
next open the page after that time.

The Git worktree check offers up to three removal actions in total for
leftover worktrees and confirmed task clones. Worktrees that another system
manages have their own checks, without a removal action. Simul refuses to
remove a task clone with uncommitted changes, a stash or a commit that no
remote holds. It also refuses a worktree or task clone whose own Git settings
define a filter driver, as `git lfs install --local` does. For a worktree, run
`git worktree remove` yourself if you trust those settings. A task clone's work
is not checked, so look before you delete it.

A linked checkout with uncommitted changes stays, a new file
included, also when `status.showUntrackedFiles` hides new files. Files that Git
ignores, such as an `.env` in `.gitignore`, do not count as changes: the
removal deletes them with the folder, for a task clone too. The first tap on
**Remove** names up to three of these files and counts the rest, or says that
Simul could not list them. It does not name a `.DS_Store` or a folder that Git
ignores as a whole, such as `node_modules/`. If the list changes before the
second tap, Simul removes nothing and shows the new list. For a checkout whose folder
is gone, or has no `.git` any more, Simul removes the record of that checkout
only, and no file in the folder. The record stays when it is locked, when it
keeps a submodule repository, when its index differs from its HEAD, or when its
HEAD is on no branch and has a commit that no branch, tag, stash or other
checkout holds. A second tap confirms removal of that folder only. If the folder leaves the list, Simul clears its
confirmation.

When ovnfs is installed, **Checks** also reads `ovnfs ls`. It lists an
ovnfs checkout of this folder as a leftover when both of these are true:

- No omp pane in Tern runs the session that opened the checkout, and no
  subagent of such a session runs it. A checkout with no recorded session
  counts too. An omp session outside Tern counts as ended.
- The folder does not have all of the checkout's work yet. ovnfs removes a
  checkout itself about a day after its folder has everything. Simul leaves
  those to ovnfs.

Each leftover checkout has its own check and a **Remove** action. The first
tap lists the changed files that the removal deletes. The second tap runs
`ovnfs rm` without `--force`. ovnfs refuses when the checkout changed after
the page showed it, or when it holds a commit that the folder's repository
lacks. Use `ovnfs diff`, `ovnfs land` or `ovnfs apply` in a terminal to
keep its work. If Simul cannot read the ovnfs list, **Checks** says why,
and the Git checks still show.

#### Move a project folder

With omp, **Checks** offers a move when you place a project by hand in a
sphere but its folder is outside that sphere's projects folder. The move
keeps the folder name. An existing destination blocks the move, as does an
agent that needs an answer. Answer the agent first.

Choose how to handle the agents:

- **Wait and move** lets the working agents finish first.
- **Stop N and move** stops the agents that can resume their sessions at the new path.
- Close the sheet (`esc`, a tap outside, or a pull down on the phone) to leave the folder in place.
- **Move folder with agent** opens a draft in **New agent**. The draft uses the sphere's
  projects folder, outside the folder you want to move. It asks the agent to review
  the move and wait for your approval.

##### Read the preview

The sync warning shows what copies other devices receive when the folder
enters a synced folder, and what copies they remove when it leaves. A move
between two different synced folders shows both effects.

Each agent chip names an affected agent. It shows the extra cost of the next
turn when Simul can estimate it. After the job ends, the agent resumes its
session in the same pane at the new path. It keeps its subfolder.

A run in the folder blocks the move. Stop the run first. Restart it in the
folder under **You change after**.

A provider can hold the move. The sheet names the provider and the reason.
Clear the cause before you try again. If a provider refuses just before
the move, Simul stops the move and resumes the agents at the old path. A
provider that **did not answer** does not block the move; check its files.

**Simul changes** covers **omp history**, `spheres.json` and files that
[layer providers](../reference/layer-providers.md) update. It also shows
provider holds on runs and the paths behind link, worktree and remote counts.

If the moved folder contains the Kit folder, Simul updates its policy and Undo paths.
A second move back restores the paths. Kit keeps its earlier Undo entries.

**You change after** gives the work that remains and why. The list includes
settings and manifests inside the folder. Files that name the old path have
a line count. If more than five files name it, the list starts folded
behind a selectable count.

A separate count shows up to 50 other files in the folder, such as notes and
logs. Simul leaves these files alone. Update any listed chezmoi sources
before `chezmoi apply`, so they do not restore the old path.

**Where the search looked** covers `~/.config`, `~/Library/LaunchAgents`,
Syncthing and Obsidian settings, the chezmoi source folder, `~/.omp/agent`,
`~/bin`, your dotfiles and crontab, and known projects' manifests, remotes
and links. The project folder comes last because its files move with it.
Each place gets an equal share of the time that is left in the
3-second budget. **Search longer**
after **Not searched in time** gives one search a 15-second budget.

The search skips files larger than 1 MiB, history, logs, databases, session stores, caches, backups,
binary files, inactive app releases and generated files such as builds and
environments. The sheet names unreadable files and unfinished folders.
Files elsewhere can still name the old path.

##### While Simul waits

**Wait and move** shows the destination and the agents still working.
**Stop the move** ends the wait. Simul checks the approved plan again before it
acts. It asks you to review the new plan if:

- The plan changes, including a change in agent state. An agent that Simul
  waits for can become idle without another review. If one recheck finds it
  idle and a later one finds it working, Simul asks for review. A turn
  between rechecks can go unseen.
- An estimate changes units, or its non-numeric value changes.
- A price changes by more than the larger of 10% of the approved price and
  $0.10. `cold` counts as $0, so a change from `cold` to `$0.05` alone does
  not require review. A token count uses the larger of 10% of the approved
  count and 1,000 tokens.

##### Check the new folder

**Folders** shows the new path. **Checks** tracks work that remains:

- **Retry** tries only the failed change, file update or release of a
  provider hold. For a failed file update, the check names the file and
  gives the reason.
- **Fix with agent** drafts a message for a failed change or work you need
  to do, including files that still name the old path. **Mark done** clears
  manual work you finish. A check also passes if it no longer applies.
- If **Simul could not verify the folder move** appears, choose **Recover**.
  Simul compares the old and new session folders with the saved session records.
  If Simul can verify the move, it finishes without asking. If it asks for
  confirmation, check the paths and session counts first.
  Do not repeat the move or delete `.project-move-incomplete.json`.
- After a move, Simul needs the original folder at the new path and the
  destination's original parent folder. If either is missing or a replacement,
  put the original back before Simul can finish repairs and resume agents.
  If a repair needs a disconnected worktree, reconnect it before you retry.

If a provider still holds the folder, the stopped agents wait. Open **Projects**
in Simul or Spheres to find the check, even before the project list loads.
On a phone, **Retry** saves your choice. If no desktop window is open, the
next desktop window runs that repair. It does not repeat the folder move.

The next prompt from each resumed agent's card begins with
`Note: this project's folder moved from {old path} to {new path}.`
Simul adds it once, not to dialog answers or slash commands.
See [Folder move limits](../reference/limits.md#folder-moves).

### The start of a new agent

With omp, **The start of a new agent** counts tokens loaded in the primary
folder before the first message. It can show the share of the model's context
window in use and the five largest items. The breakdown estimates the share
of the prompt, skills, tools, context files and other items. **What changed**
compares readings. Simul reads the folder when you open the page and has no
reading, a failed one more than 10 minutes old, or one more than 24 hours old.
A wait mark in the card's head shows a reading in progress.

### In omp

**Open** beside `/extensions`, `/context`, `/model` or `/settings` opens
that omp screen as a card over Simul, for the primary folder. Changes that
you make there are omp's own: `/extensions`, for example, can save a switch
in its settings for every project, not in this one.

To close the card, press `Esc`, use the screen's own close button, or click
beside the card. Simul then ends that omp and does not list it as an
agent. If you sent a message in it, omp stays open as an agent.

If Tern cannot put a card over an old Simul tab, Simul replaces that tab with a
new one in the same place and keeps your unsent replies. If omp opens in a tab
instead, first send or copy your unsent replies and answers: they go with
Simul's tab. Then close that tab and open Simul again.

## Health and Context

With omp, the [Health and Context layers](project-layers.md#compare-health-and-context)
compare projects. The layers read each card's folder, which can differ from
the primary folder that the project page reads.

A **Context** bar estimates what each folder adds to the start:

- **Every project:** what omp loads in an empty folder.
- **Folders above:** what parent folders add, such as a sphere's `AGENTS.md`
  or items from its [bundle](spheres-in-omp.md).
- **Project:** what the project adds, such as its context files, skills and
  MCP servers.

If the folder has its own agent configuration, Simul can count the sphere
bundle's skills and MCP servers under **Project**. The bar exceeds the
[start budget](settings.md#start-budget) when it passes the budget line.
When Projects groups by sphere, the **Context** card in **By layer** can
show under each sphere how many tokens the folders above add.
