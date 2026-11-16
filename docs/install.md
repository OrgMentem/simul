# Install

Needs Tern 0.9.7 or later on macOS or Linux (the classifier passes its request on
the `stdin` option of `tern.process.run`, added in 0.9.7);
the window half also runs on Windows (without the cache state). The omp
versions and the restart use `tern process`, `tern wait --until idle=MS` and
`tern send`, tried with Tern 0.9.6 on macOS. The plugin has a window half and,
since 0.5.0, a host half that runs in the session daemon. Its only network
use is the classifier (0.71.0): the agent's visible text of a finished turn
(at most 20,000 characters) and the prompt that began it go to the provider of
the model in the **Classifier model** setting (see [Limits](reference/limits.md)). omp
needs a credential for that model: the default is omp's `@smol` role, so
`omp` must be logged in to the provider of the model your omp gives that role;
the same holds for any other role or model you choose.
Without a credential, with no `omp` on the PATH of Tern's daemon, or with the
setting `off`, phrase rules run locally.

Version 0.49 targets the generated Tern 0.9.12 API, including bounded file
reads. The runtime probes below used 0.9.12. Older releases have not been
retested with the file store and feed reader.

The stylesheets since 0.83.8 use `:has()` (Tern 0.9.14) for a project name
beside its git facts, the lane rail's place and gutter, the wake tick and the
reply field's send, stop and clear padding. An older Tern drops a rule it
cannot parse, so there the rail loses its anchor and a reply's text can run
under its send or clear button. The 0.9.14 sandbox proved `:has()` in a plugin
sheet; these selectors and a physical iPhone were not checked.

On Tern 0.9.9 or later, use 0.18.6 or later. Tern 0.9.9 draws every plugin
button as one of its own chips (centred, 28px high, no wrap, with a ring and
rounded corners), and an older version's card headers and lane headers then
collapse into one centred line. `base.css` takes that look back off, so the
roster's buttons stay borderless on both the Mac and the iPhone. The iPhone
now runs Tern 0.9.12 and draws the chip too.

1. Add the plugin from the `release` branch. It holds each release with its
   styles stripped of comments and indents (Tern refuses a plugin whose styles
   total more than 256 KiB, and the commented styles on `main` are about
   287 KB), without `docs/` and `tests/`:

   ```sh
   git clone --depth 1 -b release https://github.com/OrgMentem/simul.git ~/.local/share/agent-radar-release
   tern plugin install ~/.local/share/agent-radar-release
   # later, to take a new version:
   git -C ~/.local/share/agent-radar-release pull
   tern plugin install ~/.local/share/agent-radar-release --force
   ```

   Each release commit has a tag, `v<version>`; `git clone -b v0.123.2 …`
   pins one. Installing reloads Tern's plugins at once. `tern plugin list`
   should show `agent-radar … Agent Radar … ready`.

   `tern plugin link` and `tern plugin install` on a checkout of `main` fail
   with `is not a plugin: styles are larger than 256 KiB`. To work on the
   plugin, build a stripped copy: `tools/tern-release` (in tern-plugin-kit)
   does, and `tools/publish-release [RELEASE_DIR] [--push]` then commits that
   copy to `release` after it installs and lists as ready in a scratch Tern.
2. Turn the status bar on if it is off: palette › **Toggle status bar** (the
   `status_bar` command). The counts show once an agent is open.
3. Optional: change the keys in Tern's `settings.json`. User keybinds win over
   the plugin's:

   ```json
   {
     "keybinds": {
       "cmd+shift+;": "plugin.agent-radar.next-attention",
       "cmd+shift+'": "plugin.agent-radar.back",
       "cmd+shift+i": "plugin.agent-radar.next-idle",
       "cmd+alt+j": "unbind"
     }
   }
   ```

   The action names are `plugin.agent-radar.open`, `.settings`,
   `.next-attention`, `.attention-head`, `.next-waiting`, `.next-idle`,
   `.back`, `.restart-outdated` and `.restart-agent`. If your keymap preset
   already uses ⌥⌘j, ⌃⌥⌘j or ⌥⌘J, Tern leaves the
   plugin's key out (a `plugin bind left out` line in the log); the palette
   commands still work, so bind them as above.
4. Optional: the bar item and the hotkey, as above.
5. Optional: follow the Mac's Focus (macOS only). Each Focus then shows only
   the areas that you choose for it; agents in no area always show.
   1. Install [Hammerspoon](https://www.hammerspoon.org) and load Radar's
      module from `~/.hammerspoon/init.lua`, as in
      [Hammerspoon writes the focus file](guide/bar-and-hotkey.md#hammerspoon-writes-the-focus-file)
      (the path for each install form is there).
   2. In System Settings › Privacy & Security › Full Disk Access, turn on
      Hammerspoon. Without it the module cannot read which Focus is on.
   3. In Radar's settings › General, turn on **Show areas (experimental)**.
      The module writes the focus file only while it is on.
   4. Reload Hammerspoon. Its console should print
      `Focus: gate open; macOS files readable`, and
      `~/.local/state/agent-areas/focus.json` should list your Focus names.
   5. In settings › Areas, make your areas: a name and its folders.
   6. In settings › Focus, tick the areas that each Focus shows. A Focus with
      no ticks shows everything.
   7. Turn on a Focus and open find: the scope shows the Focus badge and name.

   On Linux or Windows, or without Hammerspoon, any program can write the
   focus file instead, for example
   `{"version": 1, "mode": "Work"}` in
   `${XDG_STATE_HOME:-~/.local/state}/agent-areas/focus.json`
   (see [Shown areas and Focus](guide/areas-and-focus.md)); Radar follows it
   the same way. Radar draws Tern's nearest icon and colour for each Focus,
   not Apple's own icon.

To remove it: `tern plugin unlink agent-radar` for a linked copy, or
`tern plugin remove agent-radar` for an installed one. Its saved times, claims
and settings stay in Tern's `plugin-data/agent-radar` folder until you delete
it.
