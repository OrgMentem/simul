# Shown areas and Focus

Use areas to show only agents and projects in selected folders. You can
choose areas in each window or let the active Focus choose them.
With no areas or Focus configured, all agents stay visible.

## Choose areas in this window

1. In **Settings → Areas**, create an area and add its folders.
2. Select the eye at the start of **Find**, then the **Areas** tab. In Find, `Tab` opens it too.
3. Pick **choose** and select the areas to show. Pick **all** to clear the selection.

When you have at least one area, **Projects** groups cards by area.
Unmatched cards appear under **No area**.
The folder of a closed session determines its area. Find returns matches
only from the areas in view.
On the [phone](phone.md), the eye opens the menu without the keyboard. In
Agents the eye's menu holds the areas alone. The eye names the areas in
view (on a phone, its accent says some areas are out of view), and an
eye-off count says how many agents out of view need you.

## Follow the Focus

Simul reads the active Focus from a focus file. It never writes that file,
and it never changes your Focus. Until a program writes the file,
**Settings → Focus** says so, and its info button says how to add one.

1. Choose the program that writes the focus file:
    - On a Mac, use Simul's Hammerspoon module. See [Use the Mac's Focus](#use-the-macs-focus).
    - On any system, use your own script. See [Use another tool](#use-another-tool).
2. In **Settings → Focus**, choose which areas to show for each Focus.
3. Turn on a Focus. Open the eye's **Areas** and choose **Follow Focus**.
   Look for the Focus name and badge. With no Focus on, **Follow Focus** is
   dimmed, and the menu says why in place of the area rows. You can still
   choose it, and every agent shows until a Focus comes on. Choose **All**
   or **Choose** to see the area rows.

A Focus with no selected areas shows everything. Agents with no area stay
visible when you follow a Focus.

## Use the Mac's Focus

1. Install [Hammerspoon](https://www.hammerspoon.org) and
   [load the Simul module](bar-and-hotkey.md).
2. In **System Settings → Privacy & Security → Full Disk Access**, enable Hammerspoon.
3. Reload Hammerspoon.

Hammerspoon reads the Mac's Focus and writes the focus file. Set
`simul.config.focus` before `simul.start()` in your Hammerspoon configuration:

| Value | What Hammerspoon does |
| --- | --- |
| `"auto"` | Read the Mac's Focus while Simul is live and its attention file is fresh. |
| `true` | Read the Mac's Focus without waiting for Simul. |
| `false` | Do not read the Mac's Focus or write the focus file. Choose this for another writer. |

The Hammerspoon console shows whether the gate is open and the Focus files are readable.

## Use another tool

Use another tool on Linux, on Windows, or on a Mac without Hammerspoon.
On a Mac with the Simul module, set `simul.config.focus = false` first.
Your tool writes `${XDG_STATE_HOME:-$HOME/.local/state}/simul/focus.json`:

```json
{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":1794450000,"by":"my-hook"}
```

- `version` must be `1`.
- `mode` is the exact Focus name. Set it to `null` or omit it for no Focus.
- `modes` lists known names. `looks` maps names to optional `symbol` and `tint` strings.
- `at` is the time in Unix seconds. `by` identifies the writer.

Omit `areas` when writing `mode`. Preserve existing `modes` and `looks`
if your tool cannot supply them. Write a temporary file in the same folder,
then rename it over `focus.json`. The last writer wins. This short script
reports **Work** and leaves out `modes` and `looks`:

```sh
dir=${XDG_STATE_HOME:-$HOME/.local/state}/simul
mkdir -p "$dir"
printf '{"version":1,"mode":"Work","at":%s,"by":"my-hook"}\n' "$(date +%s)" > "$dir/.focus.tmp"
mv "$dir/.focus.tmp" "$dir/focus.json"
```

Write `"mode":null` the same way to clear it.

## Area files

Simul keeps areas in `${XDG_CONFIG_HOME:-~/.config}/simul/areas.json`, next
to its other settings. Simul uses the `agent-areas` file format (version 1)
but not its file, and needs no other program.
For help choosing areas, select **New agent** in Settings → Areas. Review the first message, then send it when you want omp to look at your folders.

Use `restricted` for restricted definitions, `allow` and `deny` within an
area, and top-level `deny` for exclusions. Simul ignores the old `neutral` key.

An area's first folder is its projects folder unless `projects_folder` is
`false`. If no area supplies a projects folder, the new-project form uses
its configured roots.
Choose which repositories appear as projects in [Settings › Areas](settings.md#areas).
