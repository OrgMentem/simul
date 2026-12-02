# New agent

In Agents, press `n` or choose **＋ New agent** (**＋** on a narrow screen).
The form opens in Simul while you choose where omp runs and what it should do.

To open a new agent in a project you already have in view, skip straight to the message:
press `n` in Projects, use the repo's plus button or the plus on the project's page,
use the project card's new-agent button once you place it (the **Agents**
layer's **New agent** fact), or choose **New agent in this project** on a card.

## Step 1: Choose where to work

1. Find the project by name or path in **Find a project**. On a wide touch screen, tap the field to open the keyboard.
2. Select the project, or use the arrow keys and press `Enter`.

Projects appear in the order you are most likely to want:

1. A project that a message in **Find a project** names (see below).
2. The project under the cursor in Projects, when you open the form from there.
3. Projects you pinned on their pages.
4. The other projects, the ones where you opened agents most often and most recently first.
   Each choice counts less as it gets older: after two days it counts about a third.

Each card shows its mark, agent lamps, needs-you count, age and the title of the last agent to change state.
The age is the time since the project's last activity, so the ages are not in order.
If there is no such agent, the card shows the newest past session instead.
On a narrow screen, the first project sits next to **Find a project**, and the list opens at that end.
Scroll up for the others.

When you search, the best match comes first:
a name that starts with the text, then a name with a word that starts with it
(`plug` finds `tern-plugins`), then a name that contains it anywhere.
A search matches a project's folder only when it contains a `/`,
so `work` does not find every project under `/work`, but `/work/` does.

When a Focus is on, the list shows the projects in its spheres only.
A search also finds the other projects and lists them after the ones in the Focus.

If you enter a full path or `~/` path that matches no project, choose
**New agent in &lt;path&gt;**. The folder must already exist. To create a folder, use **New project** instead.

If you type your message into **Find a project** by mistake, keep typing. When the
text matches no project or folder and does not start with `/` or `~`, all projects reappear.
Choose a project to carry the text into the message, on a new line after any existing text.
**New project** and **Temp, no project** also keep it.
If the message names one project as a whole word, for example "fix the release tests",
that project is selected, and `Enter` opens the message screen there with your text.
Nothing is sent until you open the new agent on that screen.
If it names one project in the Focus and others that the Focus hides, the one in the Focus is selected.
If it names two projects in the Focus, nothing is selected.
Otherwise `Enter` alone does not guess the project:
press an arrow key first to select the first project, or tap the one you want.

Press `Esc` to clear a search. Press it again or choose `←` to close the list.

### How well the order guesses

Each time the form opens a new agent, Simul notes how you used the list
and where the card you picked was, in `new-agent-picks.jsonl` in its data folder
(`~/Library/Application Support/Tern/plugin-data/simul`).
The file keeps the newest 1,000 choices, with no folder names and no text.
It shows how often the project you wanted was the first card.

### New project

1. Choose **New project** or press `Ctrl+Option+N`.
2. Enter a name. Simul previews the folder, using lowercase letters and dashes for a plain name.
3. Check the parent folder. Choose another sphere if you want a different location.
4. Press `Enter` or choose the next arrow. The message screen shows the folder name and a **new** tag.

Simul uses the only selected sphere with a projects folder, or the last sphere you used, or the first available sphere.
Choose the projects folder for each sphere in [**Settings → Projects → Spheres**](settings.md#spheres).
If no sphere has a projects folder, Simul uses your saved new-projects folder.
If you have not set one, it uses the first folder in `SIMUL_ROOTS`, or your home folder if the list is empty.
To set `SIMUL_ROOTS`, separate the folder paths with colons.

To specify the location yourself, enter a path starting with `/` or `~/`.
Use a folder name other than `.`, `..`, `/`, `~` or `~name`.
Simul creates the folder but does not open the new agent if the folder already exists and contains anything except `.git`.

Choose `←` on the message screen to change the name. In the name field, `←` or `Esc` returns to the project list.

### New agent without a project

Choose **Temp, no project** or press `Ctrl+Option+T`. This opens the message
screen with a **No project** tag. The agent works in a new folder of its own in your private
temporary folder (`$TMPDIR/omp-scratch`) for its outputs. Simul never reuses a folder that was there,
and it does not initialize a Git repository there. If the private folder cannot be used, the form
keeps your message and says why.

## Step 2: Enter the first message

![The first message and options for a new agent](../assets/screenshots/new-agent-message.png)
![First message for a new project](../assets/screenshots/new-agent-project.png)

Check the project and directory above the composer. Under them, each layer
that you show on this page has a panel, in the order of your layers. You
choose what each panel shows with the **Start** boxes in the layer's sheet
(see [Place a layer and shape its card](projects-view.md#place-a-layer-and-shape-its-card)).

- **Agents** shows up to five running agents and up to three past sessions.
  Uncheck **Start** for a lane or for **Last session** to leave them out.
- Another layer shows the facts that you checked, then up to five of the
  folder's lines, such as Git's changed files or a provider's tickets.
  Select a line with the sparkle icon to add its prompt to your message,
  after the text that you typed. A line that opens a file or a link works
  only on the Mac.

On the Mac the panels sit two to a row where they fit. Agents takes a full
row. To continue existing work instead, open an agent or [resume a past session](find-sessions.md). This closes the form.
The agent's card opens in its project card in the projects view. When the
project card shows no line for that agent, the card opens in the agents view.

On the phone, only a tap selects a line. A touch and hold or a drag on a line
does nothing, and the keyboard stays up.

1. Enter the first message. You can [paste an image](replying.md#paste-an-image) or [paste a long text](replying.md#paste-a-long-text). The field grows and then scrolls as you type.
2. Choose any options for the new agent in the composer's bar.
3. Choose the round send button. The message also follows [**Settings → Replies → Return key**](settings.md#replies).

| Option | What it does |
| --- | --- |
| **Worktree** | Opens the new agent in a separate linked worktree that omp manages. Available for existing projects only. Toggle with `Ctrl+Option+W`. |
| **git init** | Initializes a Git repository for a new project. It starts on. Tap it or press `Ctrl+Option+G` to turn it off. |
| **Model** | Cycles through **default** and your configured **slow**, **plan** and **smol** roles. The chevron opens a picker with roles and available models grouped by provider. A role opens the agent on that role, and `Ctrl+P` still reaches your **default**. A model opens it on that model for this session only, as omp's `temporary`; `Ctrl+P` then moves through your roles. |
| **Thinking** | Tap the effort symbol to cycle through **auto**, **off**, **low**, **medium**, **high**, **xhigh** and **max**. **Auto** keeps the role's thinking level. An explicit choice overrides it until you switch to a role with a thinking level of its own, such as **slow**. |

Each form starts with Worktree off, the default model and automatic thinking.
The agent keeps the role, model and thinking level it runs when Tern restarts.
In the model picker, type to search. Use `↑` and `↓` to select, `Enter` or a tap to choose, and `Esc` to close.
The dock shows your omp shortcuts for model and thinking. Model roles refresh on the Mac.

When the form opened at step 1, choose `←` or the project tile in the composer's bar to return to it.
When it opened at step 2, from a project card's `+`, a layer's action or a project page, `←` closes the form.
If you changed the message, `←` returns to step 1 with your message, so you can choose another project.
A fresh `Backspace` in an empty message also goes back. `Esc` closes the form.
When you close the form, the project page, the layer list or the layer sheet you started from comes back.
After a start, the projects view shows the new agent's card.
On the [phone](phone.md), the same form opens the new agent on your Mac.

## After you send

The send button pulses while Simul opens the new agent. On success, the form closes
and the new card appears. Simul keeps focus. The agent opens in a new tab
in the session with the most agents in that directory, or in your current session if none exists.

If the form says **Could not open the new agent**, it keeps your project and message.
Read the reason above the field. Check the folder path, its contents and whether Git can initialize it.
If Tern refuses the first message, Simul closes the new tab.
If omp refuses it after the form closes, a notice gives omp's reason.
Open the agent to recover the message from its field, for example after fixing an expired login.
