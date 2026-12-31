# Install

Simul needs **Tern 1.0.1 or later**. A packaged release gets updates through Simul
on the Mac, Linux and Windows. The iPhone keeps its own copy in Files.
With omp, the optional feed adds details such as context usage and idle
compaction; Simul can list omp agents without it.

Read [Privacy and data](reference/privacy.md) before using the classifier or
cold-return recommendations. Both can send agent text to a model provider.

## Install a packaged release

On the Mac, Linux and Windows, use a POSIX shell, such as Git Bash on
Windows, with `git` and `tern` on `PATH`.

1. Run these commands to download the release and check its plugin ID before
   installing it. Tern reloads its plugins.

    ```sh
    release_dir="$HOME/.local/share/simul-release"
    git clone --depth 1 --branch release https://github.com/OrgMentem/simul.git "$release_dir" &&
      grep -q '^id = "simul"' "$release_dir/plugin.toml" &&
      tern plugin install "$release_dir"
    ```

    To reuse a release folder, set `release_dir` to it and skip `git clone`.
    If it came from another repository, clone into a new folder: pulling in
    the old folder does not switch repositories.

2. Run `tern plugin list` and look for `simul`, **Simul** and `ready`.

**Show Simul** in Tern's palette opens Simul. See
[Jump to an agent](guide/basics.md#jump-to-an-agent).

### Tern settings that affect Simul

Tern's default settings work with Simul. Simul never changes Tern's
settings. Change them in Tern's own Settings.

- **Bring to the middle** (Settings › Agents › Notifications, off by
  default): when it is on, a waiting agent covers Simul and takes the keys.
  While it is on, Simul's **Alerts** settings say so and offer **Open Tern
  Settings**.
- **Needs attention** (Settings › Agents › Notifications): Tern posts it
  only while Tern is not the front app, where Simul's banner does not show.
  Keep it on or off as you prefer.

See [Settings](guide/settings.md#tern).

### Install Spheres

Install Spheres on the host where you edit its policy. Use the `spheres`
folder from the same release as Simul:

```sh
tern plugin install "$release_dir/spheres"
```

Use **Spheres: Projects** in Tern's palette to open Spheres. Select **Kit** or **Edit spheres** at the bottom.
With both plugins, open [**Kit**](guide/kit.md) or **Edit spheres** in Simul's Arena.
Without Spheres, Simul still groups projects by sphere.

You do not need to keep the two in step. When you open **Kit** or **Edit
spheres** and Spheres is missing, or is an older copy that Kit cannot use,
Simul installs the Spheres folder from its own release, and Tern reloads its
plugins once. Simul's **Update** also updates an installed copy of Spheres.
Simul does not change a linked Spheres or a newer one. With a newer Spheres
that Kit cannot use, Kit asks you to update Simul.

If Kit still shows **Install Spheres** or **Update Spheres**, select it to try
again, or use **Check again** after you install Spheres by hand. For a linked
Spheres, update its folder.

### Install on the iPhone

Simul on the iPhone needs a Tern window open on the Mac. Put the release
folder in Tern's Plugins folder in Files. See
[Phone](guide/phone.md#open-simul-on-the-iphone).

## Update or remove Simul

On the Mac, Linux and Windows, automatic checks run only while Simul is
open, with checks on and an eligible copy. Simul checks when it has no
check record for that folder, when the last check is at least 24 hours old,
or when its time is in the future. **Check now** does not wait for that
interval.

[**Settings › Alerts › Updates**](guide/settings.md#alerts) shows the last
check time if you have the newest version or GitHub did not answer. When
an update is available and you have not skipped it, the row can show up to
three changelog lines instead. With **Check for updates** on, a dot marks an
update on the settings icon, or on the view switch in a phone-sized pane. **Release notes** opens the
GitHub release page for that version.
**Skip** hides the dot for that version but leaves **Update** available.
A newer version brings the dot back.

- A packaged install or a linked clone of the release branch can offer
  **Update**.
- A copy installed from a Git address, pinned to a version or missing its
  release clone also offers **Update**. It installs from the release clone at
  `~/.local/share/simul-release` and makes it when it is missing. If that
  folder holds a pinned version, the update moves it to the release branch. **Copy**
  gives the shell command to run the same steps in a terminal. These copies
  never install updates automatically. After a successful **Update**, the copy
  follows the release branch and can update automatically if you turn that on.
- A copy that a release tool made on this Mac, or a folder linked from
  outside the release branch, cannot check. The row gives the reason
  instead of offering **Check now**. Simul looks at a linked folder again each
  day, so a folder back on the release branch offers **Update** again.
- A copy that a release tool made on another Mac updates from the public
  release branch. On its first update, Simul makes the release clone at
  `~/.local/share/simul-release`.

An update takes about 10 seconds. Agents keep running while Simul reloads
and restores the view, open card, open settings and unsent drafts. If the
omp feed changed, the update row stays open and names the sessions to
restart. **Restart them** opens the review for those live omp sessions.

After a failure, **Try again**, when offered, forces a fresh check and
retries the install only if that check finds an update. If the release
folder has local changes or commits of your own, or is not a clone of the
release branch, use the install guide. If the new version does not start,
Simul puts the previous version back and gives the reason.

See [Alerts](guide/settings.md#alerts) to turn off checks or install updates
automatically, and [Privacy and data](reference/privacy.md#update-check)
for what Simul sends.

To update by hand, use the same shell requirements as for installation:

1. Set `release_dir` to the folder you installed from.
2. Pull the release, check its plugin ID and install it:

    ```sh
    git -C "$release_dir" pull --ff-only &&
      grep -q '^id = "simul"' "$release_dir/plugin.toml" &&
      tern plugin install "$release_dir" --force
    ```

To keep a specific release, clone with `--branch v<version>` instead of
`--branch release`. Keep the same plugin ID check. To update the iPhone's
copy, replace the old release folder in Tern's Plugins folder in Files.

To remove Simul, first set `release_dir` to the folder you installed or
linked it from. Repeat steps 1 and 2 for each omp profile you used, with
the same [extension folder](#add-the-omp-feed) as at installation.
If you set `SIMUL_BIN_DIR` for Spheres, use the same value again.

1. If omp has the Spheres links, run
   `sh "$release_dir/spheres/install.sh" --remove`. To keep Spheres, run
   `sh "$release_dir/spheres/install.sh"` instead to link it from the release
   folder.
2. If you added the [omp feed](#add-the-omp-feed), run
   `sh "$release_dir/omp/install.sh" --remove`, then restart omp. Without
   this step, omp keeps writing status files.
3. Run `tern plugin remove simul` for an installed copy or
   `tern plugin unlink simul` for a linked copy. Do the same for `spheres`,
   which Simul installs as a second plugin, unless you want to keep it.
4. Run `tern plugin list` to check that the plugins you removed no longer
   appear.
5. Undo the setup that you did by hand:
    - [SketchyBar](guide/bar-and-hotkey.md#set-up-sketchybar): remove the
      `source` line, delete the two `simul.sh` files and reload.
    - [Hammerspoon](guide/bar-and-hotkey.md#load-the-hammerspoon-module):
      remove the lines that load the module, and reload.
    - [Layer providers](reference/layer-provider-examples.md): delete your
      links into Simul's folder from `~/.config/simul/layers/`.

These folders stay:

- `~/.omp/run/simul/`, or `SIMUL_FEED_DIR`: feed files and messages. Delete.
- `plugin-data/simul` in Tern's folder: settings, claims, times and
  [agent text](reference/privacy.md#local-files). Delete.
- The closed-session index, `~/Library/Caches/simul/` on the Mac, and project
  lists, `~/.cache/simul/`. Both folders are safe to delete.
- `~/.local/share/simul/`: the cold-return log. Delete.
- The release folder, such as `~/.local/share/simul-release`. Delete it,
  unless you kept Spheres.
- `~/.config/simul/`: your spheres file and, by default, your Kit folder.
  Keep it.
- `~/.local/state/simul/`: attention and focus files, folder move and Kit
  records, unsaved edits, inbox images, your programs' layer files,
  the skills that Kit installed from a source, with your edits (`kit-sources/`),
  and `kit-age.txt`. Keep `kit-sources/` if your bundles use those skills. Keep
  `kit-age.txt` if you used Kit secrets: without it you
  cannot read them. Keep the folder if you kept Spheres or a folder move is
  not finished.

## Optional setup

### Add the omp feed

The feed and Spheres installers use the omp profile of the shell where you
run them. To select an extension folder directly, set `OMP_EXTENSIONS_DIR`.
Otherwise, these rules apply:

- `OMP_PROFILE` selects the profile, or `PI_PROFILE` if `OMP_PROFILE` is unset.
- A named profile uses `~/.omp/profiles/NAME/agent/extensions`.
- The default profile uses `~/.omp/agent/extensions` or the `extensions`
  folder under `PI_CODING_AGENT_DIR` if you set it.
- `PI_CONFIG_DIR` replaces `.omp` in these paths.

1. Run `sh "$release_dir/omp/install.sh"` in the shell where you set
   `release_dir`. This links the feed extension.
2. Open a new omp session or restart an existing one to load the extension.
3. Check for the session's status file in `~/.omp/run/simul/`, or in
   `SIMUL_FEED_DIR` if you set it.

To remove the feed, run the same script with `--remove` to unlink the
extension, then restart omp.

### Show agents on another host

Tern shows another host's panes in your window. For the prompt, to-dos,
tools and conversation of an omp there, and for the spheres of its agents,
that host needs a small part of Simul.
It adds nothing to Tern's window. When you open a card, it saves the
conversation beside omp's feed on that host. If you turn on
**Messages between hosts**, it also saves the
list of agents from this computer and delivers messages to the agents' inboxes.

In the shell where you set `release_dir`, run this with the name or address
that you use for `ssh`:

```sh
"$release_dir/tools/remote-install" HOST
```

It installs the package in Tern on that host and links the omp feed. Then it
says if you must restart the omp sessions there. If a step fails, it puts the
older version back, or says how you can.

Run the same command after a Simul update, or when a card asks for it. If the
full Simul is installed on that host, update that instead: it needs only the
omp feed.

This needs Tern 1.0.3 or later on the computer that shows the cards.

The command links the feed for the [omp profile](#add-the-omp-feed) of the
shell on that host. For each other profile, run this there once, with the
profile's `agent/extensions` folder:

```sh
OMP_EXTENSIONS_DIR=FOLDER sh "$(tern plugin dir)/simul/omp/install.sh"
```

Without `ssh`, run `"$release_dir/tools/remote-package" remote-simul`, copy
the new folder `remote-simul` to that host and run
`sh remote-simul/install.sh` there, also for an update. You can delete the
folder afterwards.

Each feed link on that host points into Tern's copy of the plugin. Before you
remove the plugin from Tern there, run
`sh "$(tern plugin dir)/simul/omp/install.sh" --remove` for each profile with
the same extension folder as at installation. Then restart omp.

### Agents that message another host

An agent can ask an agent on another host for help, and get its answer. Turn
on **Settings › Replies › Messages between hosts** on this computer; it is off
by default. Then ask an agent, for example, "ask the agent on nas what is in
the log". It sees the title, folder and state of each agent there.

This works both ways: agents on the other host see the agents of this
computer and can start turns here. An agent reads such a message as coming
from another agent, never from you. Turn the setting on only if you trust the
agents on every host that your windows show.

- The other host needs the part of Simul [above](#show-agents-on-another-host),
  and agents that started after you installed it. If the full Simul is
  installed there, turn the setting on there too.
- A window carries the messages. It must be open, and show the omp there.
- If no window takes a message within 20 seconds, or the other agent has
  ended, Simul tells the sending agent. To wake a hibernated agent, the
  receiving host needs `flock` or Perl.

### Add spheres to omp

With omp, the optional spheres extension gives each session the tools and
settings for its start folder. See [Spheres in omp › Install](guide/spheres-in-omp.md#install)
for the commands to install, check or remove it.

### Show the queue in the bar

On the Mac, Linux and Windows, **Plugin segments** in **Edit widgets…** adds
counts such as `2 needs you` and `1 working` to the widget bar.

- **needs you** cycles through the queue. From outside the queue it goes to
  the first agent. At zero it opens Simul instead.
- **working** opens Simul.
- The counts hide when this window has no open agents to count. They follow
  the active Focus when [Simul follows it](guide/spheres-and-focus.md).

[**Simul: needs you**](guide/widget.md) shows details about the first agent
in the queue. The Mac also has a [SketchyBar item and hotkey](guide/bar-and-hotkey.md).

### Change the keys

On the Mac, Linux and Windows, open Tern's **Settings › Keyboard**.
Search for **Simul** or **Spheres** and read the description under each
command before you choose a shortcut.

You can also set `keybinds` in Tern's `settings.json`. This example binds
three commands and removes one shortcut on the Mac.

```json
{
  "keybinds": {
    "cmd+shift+;": "plugin.simul.next-attention",
    "cmd+shift+'": "plugin.simul.back",
    "cmd+shift+i": "plugin.simul.next-idle",
    "cmd+alt+j": "unbind"
  }
}
```

Start each command ID with `plugin.simul.` and add one of these names:
`open`, `settings`, `queue-head`, `next-attention`, `attention-head`,
`next-idle`, `back`, `prev-attention`, `previous-agent`,
`quote-selection`, `dismiss`, `marker-1` to `marker-5`,
`restart-outdated` and `restart-agent`.

The [commands in Simul](reference/palette.md#in-the-simul-pane) use `view-agents`,
`view-projects`, `view-kit`, `search`, `sheet-new` and `sheet-keys`.
Tern applies custom bindings across panes. Keep the plain keys free for typing.

- On the Mac, see [Simul keys](reference/keys.md#global) for the default shortcuts.
- On Linux and Windows, only `next-attention` and `back` have a key unless you bind the other commands.
- On the iPhone, only `open` exists, and it has no key.

If a shortcut already belongs to your keymap preset, Tern skips the
plugin's binding. The [palette commands](reference/palette.md) still work.
See [Simul keys](reference/keys.md) for shortcuts within Simul.
