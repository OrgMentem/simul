# Install

Install Simul in Tern, then open it from the palette.
Check the [Tern requirements](reference/compatibility.md) first.

Read [Privacy and data](reference/privacy.md) before you use the classifier
or cold-return recommendations. Both features can send agent text to a model provider.

## Install a packaged release

On the Mac, Linux and Windows, use a packaged release to add Simul to Tern.
Use a POSIX shell, such as Git Bash on Windows, with `git` and `tern` on `PATH`.

1. Run these commands. They download Simul, check the plugin ID and install it. Tern reloads its plugins.

    ```sh
    release_dir="$HOME/.local/share/simul-release"
    git clone --depth 1 --branch release https://github.com/OrgMentem/simul.git "$release_dir" &&
      grep -q '^id = "simul"' "$release_dir/plugin.toml" &&
      tern plugin install "$release_dir"
    ```

    If you already have a release folder, set `release_dir` to that folder.
    Skip `git clone` and run the check and install commands.
    If your release folder comes from another repository, clone the public release
    into a new folder. Pulling in the old folder does not switch repositories.

2. Run `tern plugin list`. Look for `simul`, **Simul** and `ready`.
3. Choose **Show Simul** from Tern's palette. Tern opens Simul.

Next, [try your first jump](guide/basics.md#jump-to-an-agent).

### Install on the iPhone

*Phone only.*

Use Simul in Tern on the iPhone with a Tern window open on the Mac.

1. Put the Simul release folder in Tern's Plugins folder in Files. Tern uses that folder to find Simul.

See [Phone](guide/phone.md#open-simul-on-the-iphone) to use Simul on the iPhone.

## Update or remove Simul

On the Mac, Linux and Windows, Simul checks once a day for a new version.
When one exists, a dot shows on the settings icon. On a phone-sized pane, the dot is on the view switch: touch and hold it, then choose **Simul X is available**.
Simul opens **Settings › Alerts › Updates**.

The row shows when Simul last checked, for example, “checked 2m ago”. If a release tool manages your copy or a linked folder does not use the release branch, the row explains why Simul does not check it. These copies have no **Check now** button.

When a new version exists, the row shows up to three lines from the public changelog. Choose **Release notes** to read more. Choose **Skip** to hide the dot for that version. **Update** stays available, and a newer version brings the dot back.

Before you choose **Update**, the row tells you: “Takes about 10 seconds. Simul reloads; your agents keep running.” Simul keeps your view, open card, open settings and unsent drafts across the reload.

Simul offers **Update** for a copy installed as described in [Install a packaged release](#install-a-packaged-release) or a linked clone of the release branch. If you installed from a Git address, pinned a version or no longer have the release clone, the row shows the exact command. Choose **Copy** to copy it.

After the update, Simul shows “Updated to Simul X” once. If the omp feed changed, the row stays open and names the omp sessions to restart. Choose **Restart them** to open the restart review for live omp sessions. Choose **OK** to dismiss the row.

If an update fails, choose **Try again** to check again and install. If the release folder has local changes or commits of your own, or is not a clone of the release branch, choose **Install guide**. Choose **OK** to dismiss the failure. If the new version does not start, Simul puts the previous version back and shows why.

To turn off checks or install patches automatically, see [Settings](guide/settings.md#alerts). For what Simul sends, see [Privacy and data](reference/privacy.md#update-check).

To update by hand, use the same shell requirements as for installation:

1. Set `release_dir` to the folder you installed from. The next commands use that folder.
2. Run these commands. They pull the release, check its plugin ID and install the new copy.

    ```sh
    git -C "$release_dir" pull --ff-only &&
      grep -q '^id = "simul"' "$release_dir/plugin.toml" &&
      tern plugin install "$release_dir" --force
    ```

To keep a specific release, use `--branch v<version>` instead of `--branch release`
when you clone it. Use the same plugin ID check.

To update the iPhone's own copy of Simul, put the new release folder in Tern's Plugins folder in Files, in place of the old one.

To remove Simul:

1. Run `tern plugin remove simul` for an installed copy or `tern plugin unlink simul` for a linked copy. Tern removes or unlinks the plugin.
2. Run `tern plugin list`. The list no longer shows Simul.

Tern keeps saved times, claims and settings in `plugin-data/simul`.

## Optional setup

### Add the omp feed

*Needs omp.*

Add the feed to see details such as context usage and idle compaction.
Simul can list omp agents without the feed.

For a named omp profile, set `OMP_EXTENSIONS_DIR` to its `agent/extensions` folder first.

1. Run `sh "$release_dir/omp/install.sh"` in the shell where you set `release_dir`. This links the feed extension.
2. Open a new omp session or restart an existing one. The session loads the extension.
3. Look for the session's status file in `~/.omp/run/simul/`. If you set `SIMUL_FEED_DIR`, look there instead.

To remove the feed:

1. Run the same script with `--remove`. The script removes the extension's link.
2. Restart omp. omp stops loading the extension.

### Add spheres to omp

*Needs omp.*

Add the optional spheres extension to give each omp session the tools and settings for its start folder.
See [Spheres in omp → Install](guide/spheres-in-omp.md#install) for the commands to install, check or remove the extension.

### Show the queue in the bar

On the Mac, Linux and Windows, add **Plugin segments** to see the queue counts in the widget bar.

1. Choose **Edit widgets…** from Tern's palette. Tern opens the widget editor.
2. Add **Plugin segments**. The bar shows counts such as `2 needs you` and `1 working`.

Select the **needs you** count to cycle through the queue. From outside the
queue, the count takes you to the first agent. If the count is zero, it opens
Simul. Select the **working** count to open Simul.

The counts hide when this window has no open agents to count.
They follow the active Focus when Simul follows it.
See [Shown spheres and Focus](guide/spheres-and-focus.md).

Add [**Simul: needs you**](guide/widget.md) to see details about the first agent in the queue.
On the Mac, you can also add a [SketchyBar item and hotkey](guide/bar-and-hotkey.md).

### Change the keys

On the Mac, Linux and Windows, set `keybinds` in Tern's `settings.json` to change the shortcuts.
This example binds three commands and removes one shortcut on the Mac.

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
`open`, `settings`, `next-attention`, `attention-head`, `next-waiting`,
`next-idle`, `back`, `prev-attention`, `previous-agent`, `dismiss`,
`marker-1` to `marker-5`, `restart-outdated` and `restart-agent`.

- On the Mac, see [Simul keys](reference/keys.md#global) for the default shortcuts.
- On Linux and Windows, only `next-attention` and `back` have a key unless you bind the other commands.
- On the iPhone, only `open` exists, and it has no key.

If a shortcut already belongs to your keymap preset, Tern skips the plugin's binding.
You can still use the [palette commands](reference/palette.md).
See [Simul keys](reference/keys.md) for shortcuts within Simul.
