# Install

Use Tern 0.9.27 or later for the steps below. The install and first-use
checks use Tern 0.9.27 on macOS. See [Compatibility](reference/compatibility.md)
for other clients and older Tern versions.

Read [Privacy and data](reference/privacy.md) before using the classifier
or cold-return recommendations. Each can send agent text to a model provider.

## Install a packaged release

Use a Simul release package. The `main` checkout has unstripped styles
and exceeds Tern's 256 KiB style limit.

```sh
release_dir="$HOME/.local/share/simul-release"
git clone --depth 1 --branch release https://github.com/OrgMentem/simul.git "$release_dir" &&
  grep -qx 'id = "simul"' "$release_dir/plugin.toml" &&
  tern plugin install "$release_dir"
```

The manifest check stops the install if the branch still contains the old
Agent Radar package. If you have a prepared Simul release directory instead,
set `release_dir` to that directory and run the manifest check and install.
If neither source has a Simul package, there is no package to install yet.

Installing reloads Tern's plugins. Run `tern plugin list` and check that it
shows `simul`, **Simul**, and `ready`. Then choose **Show Simul** from
the palette and [try your first jump](guide/basics.md#jump-to-an-agent).

## Update or remove Simul

To update a release you cloned, pull the branch and install the new copy:

```sh
release_dir="$HOME/.local/share/simul-release"
git -C "$release_dir" pull --ff-only &&
  grep -qx 'id = "simul"' "$release_dir/plugin.toml" &&
  tern plugin install "$release_dir" --force
```

To pin a version, clone its Simul tag with `--branch v<version>` instead of
`--branch release`. The manifest check also applies to tagged releases.

To remove Simul, run `tern plugin remove simul` for an installed copy or
`tern plugin unlink simul` for a linked copy. The saved times, claims, and
settings remain in Tern's `plugin-data/simul` folder.

## Optional setup

### Add the omp feed

Simul can list omp agents without the feed. Add the feed for omp-specific
details such as context usage and idle compaction. Run
`sh "$release_dir/omp/install.sh"` from the shell where you set `release_dir`.
For a named omp profile, set `OMP_EXTENSIONS_DIR` to that profile's
`agent/extensions` folder before running the script.

Start a new omp session or restart an existing one to load the extension.
Check for its status file in `~/.omp/run/simul/`, or in `SIMUL_FEED_DIR` if
you set it. To remove the extension link, run the script with `--remove`,
then restart omp again.

### Show the queue in the bar

In Tern's palette, choose **Edit widgets…** and add **Plugin segments**.
The counts appear when an agent is open. You can also add
[Simul: needs you](guide/widget.md) as a separate widget. On macOS, you can
set up the [SketchyBar item and hotkey](guide/bar-and-hotkey.md) or
[follow the Mac's Focus](guide/areas-and-focus.md#follow-the-macs-focus).

### Change the keys

Set `keybinds` in Tern's `settings.json` to override the defaults:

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

If a chord already belongs to your keymap preset, Tern leaves out the
plugin's binding. The palette commands still work. See
[Roster keys](reference/keys.md) for the default chords and
[Keyboard flow](guide/basics.md#keyboard-flow) for the action IDs.
