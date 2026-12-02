# Install

Use Tern 0.9.29 or later. See [Compatibility](reference/compatibility.md).

Read [Privacy and data](reference/privacy.md) before using the classifier
or cold-return recommendations. Each can send agent text to a model provider.

## Install a packaged release

Use a Simul release package.

```sh
release_dir="$HOME/.local/share/simul-release"
git clone --depth 1 --branch release https://github.com/OrgMentem/simul.git "$release_dir" &&
  grep -qx 'id = "simul"' "$release_dir/plugin.toml" &&
  tern plugin install "$release_dir"
```

If you already have a Simul release folder, set `release_dir` to that folder.
Run the manifest check and install commands without cloning the release.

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

### Add spheres to omp

The optional [spheres extension](guide/spheres-in-omp.md) gives omp
the tools and settings for the folder where each session starts.

1. Run `sh "$release_dir/spheres/install.sh"` with Bun and omp on `PATH`.
2. Run `simul doctor` and check for `ok`.
3. Restart your omp sessions.

To remove the extension and the `simul` command, run the script with
`--remove`, then restart omp. The [guide](guide/spheres-in-omp.md#install)
shows how to choose an omp profile and where to put the command.

### Show the queue in the bar

On the Mac, Linux and Windows, the widget bar can show the queue counts.

1. Choose **Edit widgets…** from Tern's palette.
2. Add **Plugin segments**.

The widget shows counts such as `2 needs you · 1 working`. Select **needs
you** to cycle through the queue. From outside the queue, it takes you to the
first agent. If the count is zero, it opens Simul instead. Select **working**
to open Simul.

The counts hide when there are no open agents to count in
this window. The counts follow the active Focus when Simul follows it.
See [Shown areas and Focus](guide/areas-and-focus.md).

You can also add
[Simul: needs you](guide/widget.md) as a separate widget. On macOS, you can
set up the [SketchyBar item and hotkey](guide/bar-and-hotkey.md) or
[follow the Mac's Focus](guide/spheres-and-focus.md).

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

Each command id is `plugin.simul.` and one of these names: `open`, `settings`,
`next-attention`, `attention-head`, `next-waiting`, `next-idle`, `back`,
`prev-attention`, `previous-agent`, `dismiss`, `marker-1` to `marker-5`,
`restart-outdated` and `restart-agent`. On Linux and Windows, only `next-attention`
and `back` have a key until you bind the others. On the iPhone, only `open` exists,
and it has no key.

If a chord already belongs to your keymap preset, Tern leaves out the
plugin's binding. The palette commands still work. See
[Simul keys](reference/keys.md) and [Palette commands](reference/palette.md) for the default shortcuts.
