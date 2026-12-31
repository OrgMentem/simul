# New agent

The new-agent form opens an omp agent in an existing folder, a new project
or a temporary folder. Choosing the folder does not send anything. When you
send the first message, Simul prepares the folder if needed, opens omp and
passes it the message. From the [phone](phone.md#new-agent), the form opens
the agent on your Mac.

## Find a project

**New agent** `n` in **Agents** starts with **Find a project**. To skip the
list, use [**New agent** `n` in **Projects**](projects-view.md#new-agent) or
[**New agent here**](../reference/menus.md#open-a-folder-or-a-new-agent) on an
agent's card. The first uses the selected project, or opens
the list while no line shows as selected; the second uses the agent's folder.

A project's activity line names the agent that last changed state, or can
name the latest past session if no agent remains. The age counts from the
project's last activity.

- The initial list contains projects in the [shown spheres](spheres-and-focus.md).
  Search also finds projects outside those spheres, after the ones in view.
- Each sphere's projects folder is in the list too, as a project of its own.
  Use it for a new agent above the sphere's projects. Its weight comes from
  its starts, as for any other project.
- Within each group, matches at the start of a name come first, then matches
  at the start of a word, then matches anywhere in a name. A query with `/`
  can also match folder paths. Queries that start with `/` or `~` ignore
  display names.
- With equal search matches or no query, the project selected in **Projects**
  comes first, then pinned projects, then projects by weight. Each live or
  past start adds to its project's weight. A start counts for about 37% of a
  new start after 2 days and 14% after 4 days. Newer activity breaks a tie,
  then the project name.
- While the list is open, its projects keep their places. A project that
  appears later goes last. A search sorts them again.

An absolute path or a path starting with `~` can open an agent in that folder.
If projects in the shown spheres match the path, the folder comes after them,
unless a project is that folder. `~` alone is your home folder, first in the list. The folder must
already exist. To create it,
use **New project**. In **Find a project**, `esc` first clears the query, then
closes the list. If the query is [a message](#keep-a-message-you-typed-early) of
two words or more, `esc` closes the list and keeps it. In a script without
spaces, such as Chinese or Thai, nine characters count as a message. On the phone, tap **Find a project** if the keyboard stays
closed.

### Keep a message you typed early

If non-blank text matches no project or folder and does not start with `/`
or `~`, **Find a project** brings back the project list. Choosing a project,
**New project** or **Temp, no project** moves the text into the message.
If the message already has text, the form appends it on a new line.

The form can select a project from the message under these rules:

- A project name or display name must appear in full, without regard to case.
  The name must be at least three bytes long. An adjacent ASCII letter,
  digit or underscore blocks a match. `fix the release tests` can match
  `release`, but `fix release_tests` cannot. A name such as `ui` is too short.
- The form checks projects in the shown spheres first. It checks projects
  outside those spheres only if none in view match. In the first group
  with matches, one matching folder wins and two or more leave no selection.

Without a unique match, choose the project yourself or use an arrow key to
select the first card. Confirm the selection to open the message. Nothing
sends at this step.

### New project

**New project** uses the name in lowercase with dashes for the folder name.
A different sphere changes the parent folder; a path starting with `/` or
`~/` names the folder directly. See
[**Settings › Projects › Spheres**](settings.md#spheres) for the choice of
sphere and [Edit spheres](spheres-and-focus.md#change-a-spheres-settings) for
its projects folder. If no sphere is available, see
[**Folder for new projects**](settings.md#folder-for-new-projects).

The name cannot be `.`, `..`, `/`, `~` or `~name`. An existing folder must
be empty or contain only `.git`. Simul creates a missing folder when you send
the message, not while you name it. From the name field, `esc` returns to
the project list.

### New agent without a project

With **Temp, no project**, each agent gets a new folder in
`$TMPDIR/omp-scratch` when you send. Simul does not initialise Git there.
The system can clear the folder, so move any files you want to keep. If
Simul cannot use the folder, it keeps the message and says why.

## Step 2: Enter the first message

The [layers set for **Start**](project-layers.md#place-a-layer-and-shape-its-card)
can show facts and lines for the selected folder:

- **Agents** shows up to five running agents and three past sessions.
  Clearing **Start** for a lane or for **Last session** hides those lines.
- Other layers can show facts and up to five lines, such as Git's changed
  files. A sparkle line appends its prompt to your text. If the prompt
  takes time to arrive, keep the form open.

A line under **Running here** closes the form and opens the agent. If the
**Projects** card has no line for the agent, Simul opens its **Agents** card.
A line under **Pick up where you left off** closes the form and
[resumes its session](find-sessions.md). On the Mac, a file or link line can
open its target. On the phone, a tap selects the line; a hold or drag keeps
the keyboard open without selecting it.

When the folder has more past sessions, **N older** opens the
[session explorer](find-sessions.md#browse-a-projects-past-sessions) over the
form. **Back** or `esc` returns to the form with your message.

If you typed a message and then resume a session, the form stays until Simul
opens the session, also over a reload. The message goes into
omp's field in that session. Simul does not send it: read the session
first, then send or change the text in omp. If the session does not open,
or omp still shows no field after about two minutes, Simul puts the
message on the clipboard and says so. It does the same, and does not
fill the field, with a message that waited more than ten minutes, for
example while its window was closed.

The first message supports [images and long pastes](replying.md#images-and-long-pastes).
For Return behaviour, see [**Settings › Replies › Return key**](settings.md#replies).

![The first message and options for a new agent](../assets/screenshots/new-agent-message.png)
![The first message for a new project](../assets/screenshots/new-agent-project.png)

### Choose the options

Each form starts with the `default` role and `auto` thinking.

- **Worktree** starts off. Simul hides it outside Git repositories unless you
  already turned it on. It uses a separate linked worktree that omp manages,
  or an ovnfs checkout when omp finds `ovnfs` (omp's `isolation.backend` set
  to `auto`, its default). If omp cannot make a worktree in a repository,
  the control says **No commit yet** or **Already a worktree**. The latter
  includes an ovnfs checkout that omp made. Press it to turn it on and check the folder again.
  A start with **Worktree** on checks the folder first. If omp can make no
  worktree there, or Git does not answer in time, no agent opens: the form
  keeps your message and says why. Turn **Worktree** off to start in the
  folder itself.
- **git init** starts on when you name a new project. It tells Simul to
  initialise a Git repository in that project.
- The model control cycles through `default`, the roles of omp's role cycle
  (`cycleOrder`) and `plan`, without the roles that have no model. Its picker lists `default` and each role
  whose setting names a `provider/model`. It searches role and model names and
  selectors, and groups models by provider. A model you choose by name becomes the session's `temporary`
  model. You can still cycle through your roles in omp, including `default`.
- Thinking cycles through `auto`, `off`, `low`, `medium`, `high`, `xhigh`
  and `max`. `auto` keeps the role's level. A fixed level lasts until you
  switch to a role with its own level.

With the [omp feed](../install.md#add-the-omp-feed), the session keeps its
role, model and thinking level when Tern restarts. On the Mac, Simul can
read your omp roles without the feed. The dock shows the omp keys for role
and thinking. See [Simul keys](../reference/keys.md#new-agent-sheet) for the
form's shortcuts.

### Choose what a new project's agents get

When you name a new project, a line over the message says what its agents
get. The line shows if [Kit](kit.md) has a bundle that the project does not
get yet.

- The line starts with the sphere's kit, or with the global kit in a folder
  outside every sphere. Under it are the skills, the MCP servers and the
  tokens at the start. A `+` after the tokens means that Kit cannot count
  the tools of some server. **up to** before the skills means that only omp
  can match the pattern of some deny. A start over your
  [start budget](settings.md#start-budget) has a warning mark.
- **Use bundle…** lists the bundles that you can add; on the phone it is
  `+`. Choose a bundle to add it, and choose it again to take it off. The
  start gives the bundles to this project alone, as
  [**Use bundle…** on the project page](kit.md#use-a-bundle-in-one-project)
  does.
- If more than half of the projects in the same folder use a bundle, and at
  least two do, that bundle starts on. The line says how many use it. A
  bundle that the last project in this folder used starts on too. Choose the
  bundle to take it off.
- If the name or the message has a word that only the skills of one bundle
  use, the line offers that bundle with a dashed outline. Choose it to add
  it. Simul compares the words on your Mac, and only for bundles that belong
  to no sphere.
- If the sphere denies some of a bundle's items, the line names them.

The line reads the last check that Kit made, so open **Kit** once first. It
does not show if Simul cannot change your spheres file.

### Change folders or close the form

Going back from the message lets you rename a new project or choose another
project. If you skipped the list, going back closes the form unless you
changed the message. Simul keeps an edited message when you go back to choose
another project. With an empty message, pause before using `⌫` to go back.

`esc` or a click outside closes the form. Simul can return to the project page,
layer list or sheet where you opened it.

A form that closes without a start keeps its message, project and options, also
over a reload. The next **New agent** opens with them. If you open the form on
a project, it brings back only a message for that project. Simul keeps the last
20 messages in each Simul window. `×` at the left of the message clears the
message, and a start clears it too. If a start or a resume fails after you
closed the form, its message comes back in the same way.

## After you send

Tern opens the agent in a new tab without taking focus. The tab goes to
the Tern session with the project's name; letter case does not matter. If
no session has that name, Simul makes one. Your view stays in the session
you were in. A temp agent belongs to no project, so its tab stays in the
session where you opened the form.

- **Could not open the new agent:** The form keeps the folder and message
  and shows the reason. Check the path, folder contents, Git or Kit as indicated.
  If Kit cannot add a bundle, choose the bundle to take it off, then send again.
  If Tern refuses the first message, Simul closes the new tab.
- **The new agent did not take its first message:** After Tern accepts the
  send, Simul watches the message for up to 120 seconds. The watch ends when
  omp takes the message. If omp shows an error and puts the text back in its
  field, fix the problem in the pane, such as an expired login, and send the
  text again from there. If the agent ends first or Tern cannot deliver the
  message, Simul puts the text on the clipboard.
