# Shown areas and Focus

Use areas to show only agents and projects in selected folders. You can
choose areas in each roster or use the Mac's active Focus to choose them.
With no areas or Focus configured, all agents stay visible.

## First use without an areas file or focus file

1. In **Settings → General**, turn on **Show areas (experimental)**.
2. In **Settings → Areas**, create an area and add its folders.
3. Open **Find**. Tap the **all** scope or press `Tab`.
4. Choose **choose** to select which areas to show. Choose **all** to clear
   the selection. **Follow Focus** uses the mapping from Settings.

**Projects** groups its cards by area and shows unmatched cards under
**No area**. The folder of a closed session determines its area. Search
only shows matches in the areas in view.

On the phone the panel spans the block above the foot row. Its rows,
options, info, footer, scrim and gaps keep the find field active.
The list scrolls when the keyboard or landscape height leaves less room.

## Follow the Mac's Focus

1. Install [Hammerspoon](https://www.hammerspoon.org) and
   [load the Simul module](bar-and-hotkey.md#load-the-hammerspoon-module)
   with its default `simul.config.focus = "auto"`.
2. In **System Settings → Privacy & Security → Full Disk Access**, enable
   Hammerspoon. It needs this permission to read the active Focus.
3. Enable **Show areas (experimental)** in Simul and reload Hammerspoon.
   Check its console for `Focus: gate open; macOS files readable`.
4. In **Settings → Focus**, select the areas to show for each Focus.
5. Turn on a Focus and open **Find**. Choose **Follow Focus** in the scope
   control. Check for the Focus name and badge.

A Focus with no area selected shows everything. Agents with no area stay
visible. Simul never changes Apple's Focus. The Hammerspoon module reports
the active Focus and the available names. Reload Hammerspoon after each
install that replaces the module.

## Focus settings and troubleshooting

Set `simul.config.focus` before `simul.start()`:

| Value | Behaviour |
| --- | --- |
| `"auto"` (default) | Follow the fresh, live export's `focus` key. The export is always on; **Show areas (experimental)** must be on. |
| `true` | Read macOS without waiting for the export's `focus` key. |
| `false` | Do not read macOS, start focus watchers or timers, or write the focus file. Use this with another writer. |

The original kanata reconnect timer still runs with `false`.
With `"auto"` and the row off, only the export watcher and gate timer remain.
The watcher waits if the export folder does not exist.
The timer checks every five seconds and starts the watcher when the folder appears.
It can open the gate from `attention.json` without a watcher event.
Neither reads a macOS file while the gate is closed.
Once per start, a missing export folder prints:

```text
Focus: waiting for the export folder; checking every 5 seconds
```

The closed line follows it. The timer keeps running while the folder is absent.

If Simul uses a custom export folder, set `SIMUL_STATE` to that folder
for Hammerspoon too.

Hammerspoon needs **Full Disk Access** to read
`~/Library/DoNotDisturb/DB/Assertions.json` and `ModeConfigurations.json`.
The module checks permission only with an open gate.
Its three console lines, each printed once per state change, are:

```text
Focus: gate closed
Focus: gate open; macOS files readable
Focus: gate open; macOS files unreadable; check Hammerspoon Full Disk Access
```

Readable files can still contain unusable data.
A separate `Focus: cannot name the Focus; ...` line identifies the failing file,
invalid JSON, missing store, unknown identifier, missing identifier or missing name.
Each reason prints once until the reason changes or a good read resets it.
The hook retries once after 0.5 seconds before it accepts a source failure.
It then clears a named file only when `by` is `simul-hammerspoon`.
Simul follows that clear as **all**.
If another tool owns the file, that file and Simul's view stay unchanged.
When the source list is unavailable, the clear keeps the file's known Focus names and looks.

The file is `${XDG_STATE_HOME:-$HOME/.local/state}/agent-areas/focus.json`.
The hook creates missing parent folders, writes a temporary file beside it,
and renames the temporary file over it.
It writes only when the source Focus, list or look changes.
A reload first compares the existing file, ignoring `at` and `by`.
After that, another writer's value stays until macOS changes.
A source failure keeps the last good observation.
Recovery restores only a file this hook cleared and still owns.
This includes a failed first look after a reload.
A closed gate leaves the file untouched.

### Use another tool

Set the Hammerspoon hook to `false` before using another writer.
These commands use the agent-areas primitive:

```sh
agent-areas focus mode Work --by my-hook
agent-areas focus mode --clear
```

A tool can also write this format:

```json
{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":1794450000,"by":"my-hook"}
```

`mode` is the exact Focus name, or `null` or absent for no Focus.
`modes` lists known names; `looks` maps names to optional `symbol` and `tint` strings.
`at` is Unix seconds; `by` identifies the writer.
A writer of `mode` must omit `areas`.
If it cannot supply `modes` or `looks`, it keeps those values from the existing file.
Every writer uses a temporary file in the same folder and a rename.
There is no lock: the last writer wins.

## Area files

Simul and `agent-areas` share
`${XDG_CONFIG_HOME:-~/.config}/agent-areas/areas.json`. Its lock file adds
`.lock` to that path. Use `agent-areas which --json` to inspect area
membership. The saved Settings key is `domain_focus`.

The areas file uses `restricted` for restricted definitions, `allow` and
`deny` within an area, and top-level `deny` definitions. The old paths and
keys have no aliases. Simul ignores the obsolete `neutral` key.

An area's first folder is its projects folder unless `projects_folder`
is `false`. This rule applies even with **Show areas (experimental)** off.
If no area supplies a projects folder, the new-project form and the repos
layer use the older root settings.
