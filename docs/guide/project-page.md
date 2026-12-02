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
