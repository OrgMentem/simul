# The project page

Select a project's name or mark in [Projects](projects-view.md) to open its
page. Use the page to change how you recognise the project, choose its primary
folder, or check what a new agent loads. Select the back arrow or press `esc`
to return to Projects.

## Change the name or mark

Select the mark or the pencil to edit the project's appearance. You can
also press `e`.

1. Enter a display name. To use the folder name, clear the field or choose **Use folder name**.
2. Choose the type of mark. The preview shows your choice.
    - **Initial** shows the first letter or digit of the name in the colour you choose.
    - **Icon** shows the symbol and colour you choose.
    - **File** uses a PNG from the host computer. Enter its path or select an image you already use. Use a file of at most 256 KiB. Simul does not accept symbolic links.
3. Select the check mark or press `⏎` to save the name and mark together.

Simul keeps your draft if it cannot save. Select the cross or press `esc`
to discard it. If the draft has no changes, the back arrow closes both
the editor and the project page. Switching mark types keeps your colour
and PNG path.

Projects and [New agent](new-agent.md) show the saved name and mark.
[Find](find-sessions.md) accepts both the display name and the folder name.
The folder and the Tern session keep their names.

![The project page with the display name and mark editor open](../assets/screenshots/page-display-name.png)

## Review the project

### Pin the project or change its primary folder

Turn on **Pin to the top** under **In Simul** to put the project before
other projects in its list. Under **Folders**, choose **Make primary**
beside a folder to open new agents there from the project card or page.
The chosen folder shows **Primary**.

The page's **Commands** section uses the folder of the project card. See
[Run commands](run-commands.md#manage-the-command-list) to manage that list.

### Checks

*Needs omp.*

Read **Checks** for problems in the primary folder and the actions that
can help. Choose **Show N passing** to see the checks that passed.

- If a context file does not load, choose **Open** to read it or **Fix with agent** to draft a message.
- If a loaded context file exceeds 4,000 tokens or 20% of the start, choose **Tighten with agent** to draft a message.
- If the start exceeds your [start budget](settings.md#start-budget), choose **Tighten with agent** to draft a message or **Change the budget** to open Settings.

Review any draft in [New agent](new-agent.md) before you send it. If Simul
cannot read what omp loads, use the refresh control under **The start of
a new agent**.

Some leftover Git worktrees and confirmed task clones also offer removal:

1. Choose **Remove NAME** for the folder you want to remove. The button shows **Remove NAME? tap again**.
2. Select that button again to remove the same folder. If the folder leaves the list, Simul clears the confirmation.

Simul does not offer this action for worktrees that another system
manages. It refuses to remove a task clone that holds uncommitted
changes, a stash or a commit that no remote holds.

#### Move a project folder

In **Checks**, look for **Its folder is outside the projects folder of {sphere}**.
This check appears when you place a project by hand in a sphere but its folder
is outside that sphere's projects folder. The destination keeps the folder name.

1. Choose **Move folder to …** to open the preview. If an agent is working,
   choose **Move folder when it finishes** or **Move folder when they finish**.
   If an agent needs an answer, answer first. Simul also blocks the folder move
   if the destination already exists.
2. Review the destination and the changes in the sheet. Wait for the search
   under **Left for you** to finish before you confirm.
3. Choose **Move folder**, **Stop and move folder** or **Wait and move folder**.
   Choose **Cancel** to leave without moving the folder.

**Move folder with agent** opens a draft in **New agent** in the sphere's
projects folder, outside the folder you want to move. Review the draft
before you send it. The draft asks the agent to review the move and wait
for your approval.

##### Read the preview

Check the sync warning first if one appears. It shows what other devices
receive when the folder enters a synced folder, or which copies they remove
when it leaves. If the folder moves between two different synced folders,
Simul shows both effects.

The sheet lists the agents that stop and resume. It shows the extra cost
of the next turn when Simul can estimate it. The agents' jobs stop. Each
agent resumes its session in its pane at the new path, keeping its
subfolder if it has one.

A run in the folder blocks the folder move. Choose **Stop** in its row
under **Left for you**. After the folder move, start the run again in the
folder that the row names.

A provider can also hold the folder move. The sheet shows the provider
and the reason. Clear the cause before you try again.
If a provider refuses just before the folder moves, Simul stops and
resumes the agents at the old path.

**Simul changes** lists what Simul updates: omp sessions and history, the
spheres file, linked worktrees, other projects' Git remotes and links.
It also lists each file a [layer provider](../reference/layer-providers.md)
will update, with the provider's name.
**Left for you** lists the steps you need to take and why. It also lists
files that still name the old path, with a line count for each file.
Inside the folder, it lists only settings and manifest files. It counts
the other files there that name the old path, such as notes and logs, in
one row, and Simul leaves them as they are.

- A provider row names the file, the provider and what to do.
- If the sheet says a provider **did not answer**, check the files that
  the row names. The folder move can still go ahead.
- Update the chezmoi sources in this list before you run `chezmoi apply`.
  An unchanged source can put the old path back.

Open **Where Simul searched** with ⓘ to see the scope. Simul checks
`~/.config`, `~/Library/LaunchAgents`, Syncthing and Obsidian settings,
the chezmoi source folder, `~/.omp/agent`, `~/bin`, your dotfiles, your
crontab, and known projects' manifests, remotes and links. It checks the
project folder last, because its files move with it. Each place gets an
equal share of the 3 seconds that the search can take, so a large folder
cannot use up the time of the others. It skips history, logs, databases,
session stores, caches, backups, binary files, inactive app releases and
generated files such as builds and environments. If Simul cannot read a
file or finish a folder, the sheet names it. Files elsewhere can still
name the old path.

##### While Simul waits

After you choose **Wait and move folder**, the check shows the destination
and the agents that still need to finish. Choose **Cancel** to stop waiting.
Simul checks the plan again before it acts. If the plan changes, Simul
does not move the folder under the old plan. Review the sheet again if it opens.

##### Check the new folder

Look for the new path under **Folders** and review **Checks** for work
that still needs attention:

- For a change that failed, choose **Retry** to try that change only.
  Choose **Fix with agent** to open a draft instead.
- If a provider cannot change a file, the check names the file and gives
  the reason. Choose **Retry** to try that file again.
- If a provider cannot release its hold, choose **Retry** in its check
  to try the release again.
- For a step under **Left for you** or files that still name the old path,
  choose **Fix with agent** to open a draft. Choose **Mark done** after
  you finish the work yourself. A check also passes if Simul finds that
  the work no longer applies.
- If **Simul could not verify the folder move** appears, read both paths
  and the location of `.project-move-incomplete.json` in the check.
  Inspect the folders, the marker if present, and the omp sessions before
  you take any action. Do not retry the folder move or delete the marker.
  Simul does not resume the agents or make further changes in this case.

The next prompt you send from each resumed agent's card begins with
`Note: this project's folder moved from {old path} to {new path}.`
Simul adds the note once. It does not add the note to dialog answers
or slash commands. See [Folder move limits](../reference/limits.md#folder-moves).

### The start of a new agent

*Needs omp.*

Read **The start of a new agent** to see how many tokens omp loads before
the first message in the primary folder. Simul can show how much of the
model's context window those tokens use, and the five largest items.
The breakdown estimates the share of the prompt, skills, tools, context
files and other items. **What changed** compares earlier readings.
Select the refresh control to get a current reading.

### In omp

*Needs omp.*

Choose **Open** beside `/extensions`, `/context`, `/model` or `/settings`
to open that omp screen in a new tab in the primary folder.

- On the phone, Simul stays open; select the new tab in Tern's sidebar.

## Health and Context

*Needs omp.*

Use the [Health and Context layers](project-layers.md#compare-health-and-context)
to compare projects. The layers read each card's folder. The project page
reads the primary folder, which can differ.

Read a **Context** bar to see which folders add to the starting context.
The bar can show these parts:

- **Every project** estimates what omp loads in an empty folder.
- **Folders above** estimates what parent folders add, such as a sphere's `AGENTS.md` or items from its [bundle](spheres-in-omp.md).
- **Project** estimates what the project itself adds, such as its own context files, skills and MCP servers.

These parts are estimates. Simul can count a sphere bundle's skills and
MCP servers under **Project** when the folder has its own agent
configuration. A bar that passes the [start budget](settings.md#start-budget)
line exceeds the budget. When Projects groups the cards by sphere, the
sphere can show how many tokens the folders above add.
