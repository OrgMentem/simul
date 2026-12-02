# New agent

*Needs omp.*

Use Simul to open an omp agent in a project or a temporary folder.
On the [phone](phone.md#new-agent), the form opens the new agent on your Mac.

To go straight to the message in **Projects**, press `n` on a project
or select its [new-agent button](projects-view.md#new-agent).
In **Agents**, choose [**New agent here**](../reference/menus.md#open-a-folder-or-a-new-agent)
on an agent's card to use its folder.

## Step 1: Choose where to work

1. In **Agents**, choose **New agent** (the plus button) or press `n`.
   Simul opens **Find a project**.
2. Type a project name or a path. Simul lists the matches.
   If the keyboard stays closed, tap **Find a project**.
3. Select a card, or highlight it with the arrow keys and press `⏎`.
   The form opens the message for that folder.

The card heading shows the project name. The activity line shows the
title of the agent that last changed state. If no agent remains, it can
show the latest past session. The age tells you when the project last
had activity.

The list puts the project you select in **Projects** ahead of pinned
projects. It orders the rest by how often and how recently you opened
agents there. When you type, the closest name matches come first:
the beginning of a name, then the beginning of a word, then anywhere
in a name. Include `/` to match folder paths.

[Shown spheres](spheres-and-focus.md) chooses which projects Simul lists
before you type. **Find a project** can find projects outside those
spheres too. Those matches appear after the matches in the shown spheres.

If you enter an absolute path or a path that begins with `~/` and no
project matches, select the card for that path. Its tooltip says
**New agent in &lt;path&gt;**. The folder must already exist. To make a
folder, choose **New project** instead.

Press `esc` to clear what you type. Press `esc` again or choose the back
arrow to close the list.

### Keep a message you typed early

If you type a message into **Find a project**, keep typing. When the
text matches no project or folder and does not begin with `/` or `~`,
the project list comes back. Choose a project to add the text on a new
line after any text in the message. **New project** and **Temp, no project**
also keep it.

If the message names one project as a whole word, Simul can select it
for you. For example, “fix the release tests” can select the `release`
project. A single match in the shown spheres takes precedence over matches
outside them. If Simul selects no project, choose a card or use an arrow
key to select the first one. Press `⏎` on a selection to open the message.
The form sends nothing at this step.

### New project

1. Choose **New project**. The form opens the name field.
2. Type a name. The preview shows the folder name in lowercase with dashes.
3. To change the location, choose another sphere or enter a path from
   `/` or `~/`. The preview shows where the folder will go.
4. Choose the forward arrow or press `⏎`. The message screen shows
   the folder and the **New** tag.

Choose a sphere's projects folder in [**Settings → Projects → Spheres**](settings.md#spheres).
If the form offers just one of the shown spheres, it selects that sphere.
Otherwise, it selects the last sphere you used or the first sphere it offers.
If the form offers no sphere, see [**Settings → Projects**](settings.md#projects)
for where Simul puts the folder.

Use a folder name other than `.`, `..`, `/`, `~` or `~name`. If the
folder already exists, it must be empty or contain only `.git`.
The form makes the folder when you send the message.

Choose the back arrow on the message screen to change the name.
From the name field, choose the back arrow or press `esc` to return
to the project list.

### New agent without a project

Choose **Temp, no project** to open the message screen with the
**No project** tag. Each agent gets a new folder in `$TMPDIR/omp-scratch`.
Simul does not initialise a Git repository there. The system can clear
the folder, so move any files you want to keep. If Simul cannot use the
temporary folder, it keeps your message and shows the reason.

## Step 2: Enter the first message

Check the project and folder above the **What should the agent do?** field.
The [layers you choose for **Start**](project-layers.md#place-a-layer-and-shape-its-card)
can show facts and lines for that folder.

- **Agents** shows up to five running agents and three past sessions.
  Clear the **Start** box for a lane or for **Last session** to hide those lines.
- Other layers can show facts and up to five lines, such as Git's changed files.
  Select a line with the sparkle icon to add its prompt after the text you typed.
  If a layer takes time to supply a prompt, keep the form open until it appears.

To continue existing work, select a line under **Running here** or
**Pick up where you left off**. This closes the form and opens the
agent or [resumes its session](find-sessions.md).
If the **Projects** card has no line for that agent, Simul opens the
agent's card in **Agents**.

- On the Mac, a file or link line can open its target.
- On the phone, tap a line to select it; a hold or drag keeps the keyboard open without selecting the line.

1. Enter the first message. You can add [an image](replying.md#paste-an-image)
   or [long text](replying.md#paste-a-long-text) by pasting it into the field.
2. Choose any [options for this agent](#choose-the-options). The controls
   show the choices for this form.
3. Choose **Open the new agent** (the send button). Simul opens omp and sends the message.
   To use Return, see [**Settings → Replies → Return key**](settings.md#replies).

![The first message and options for a new agent](../assets/screenshots/new-agent-message.png)
![The first message for a new project](../assets/screenshots/new-agent-project.png)

### Choose the options

Use the controls by the send button to choose how omp opens.
Each form starts with the `default` role and `auto` thinking.

- Simul shows **Worktree** only for existing folders. It starts off.
  Turn it on to use a separate linked worktree that omp manages.
- **git init** tells Simul to initialise a Git repository in a new project.
  Simul turns it on when you name a new project. Select it to turn it off.
- Select the model name or role to cycle through `default` and your
  configured roles. Choose the chevron for a picker with roles and
  models by provider. Type to narrow the list, then select a row and
  choose **Use**. You can also use `↑`, `↓` and `⏎`.
  Choose **Cancel** or press `esc` to close the picker.
- Select the thinking icon to cycle through `auto`, `off`, `low`, `medium`,
  `high`, `xhigh` and `max`. Choose `auto` to keep the role's thinking level.
  A fixed level lasts until you switch to a role with its own level.

With the [omp feed](../install.md#add-the-omp-feed), the session keeps its
current role, model and thinking level when Tern restarts. A model you
choose by name becomes the session's `temporary` model. In omp, you can
still cycle through your roles, including `default`. On the Mac, Simul
can read your omp roles without the feed.

See [Simul keys](../reference/keys.md#new-agent-sheet) for shortcuts.
The dock shows the omp keys for the role and thinking controls.

### Change folders or close the form

Choose the back arrow beside the message to go back. With an empty
message, pause before you press `⌫` to go back. If you skipped the
project list, going back closes the form unless you changed the message.
When you change the message and go back, Simul keeps it so you can choose
another project.

Press `esc` to close the form. Simul can return to the project page,
layer list or sheet where you opened it.

## After you send

When the form closes, look for the new agent's card in Simul.
Tern opens the agent in a new tab without taking focus. If more than
one Tern session has agents in that folder, Simul picks the session with
the most. If Simul finds no Tern session for the folder, the tab stays
in the session where you opened the form.

If the form shows **Could not open the new agent:** followed by a reason,
it keeps the selected folder and message. Read the reason above the
field. Check the path, the folder's contents or Git, as the reason
indicates. If Tern refuses the first message, Simul closes the new tab.

If you see **The new agent did not take its first message**, open the
agent's pane. Fix the problem in the notice, such as an expired login.
The message is in omp's field so you can send it again.
