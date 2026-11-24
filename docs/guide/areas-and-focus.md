# Shown areas and Focus

Use areas to show only agents and projects in selected folders. You can
choose areas in each window or use the Mac's active Focus to choose them.
With no areas or Focus configured, all agents stay visible.

## Choose areas in this window

1. Turn on [**Settings → General → Show areas (experimental)**](settings.md).
2. In **Settings → Areas**, create an area and add its folders.
3. Select the eye at the start of **Find**, then the **Areas** tab. In Find, `Tab` opens it too.
4. Pick **choose** and select the areas to show. Pick **all** to clear the selection.

**Projects** groups cards by area. Unmatched cards appear under **No area**.
The folder of a closed session determines its area. Find returns matches
only from the areas in view.
On the [phone](phone.md), the eye opens the menu without the keyboard. In
Agents the eye's menu holds the areas alone. The eye names the areas in
view (on a phone, its accent says some areas are out of view), and an
eye-off count says how many agents out of view need you.

## Follow the Mac's Focus

1. Install [Hammerspoon](https://www.hammerspoon.org) and
   [load the Simul module](bar-and-hotkey.md).
2. In **System Settings → Privacy & Security → Full Disk Access**, enable Hammerspoon.
3. Turn on [**Settings → General → Show areas (experimental)**](settings.md)
   in Simul and reload Hammerspoon.
4. In **Settings → Focus**, choose which areas to show for each Focus.
5. Turn on a Focus. Open the eye's **Areas** and choose **Follow Focus**.
   Look for the Focus name and badge. With no Focus on, **Follow Focus** is
   dimmed; you can still choose it, and every agent shows until a Focus
   comes on.

A Focus with no selected areas shows everything. Agents with no area stay
visible when you follow a Focus. Simul reads the active Focus and available
names; it never changes your Mac's Focus.

## Hammerspoon Focus settings

Set `simul.config.focus` before `simul.start()` in your Hammerspoon configuration:

| Value | What Hammerspoon does |
| --- | --- |
| `"auto"` | Read the Mac's Focus while Simul is live, its attention file is fresh, and **Show areas (experimental)** is on. |
| `true` | Read the Mac's Focus without waiting for Simul. |
| `false` | Do not read the Mac's Focus or write the Focus file. Choose this for another writer. |

Hammerspoon needs **Full Disk Access**; its console shows whether the gate is open and the Focus files are readable.

## Use another tool

Set `simul.config.focus = false` before using another tool to report Focus.
With `agent-areas`, use the first command to report **Work** and the second to clear it:

```sh
agent-areas focus mode Work --by my-hook
agent-areas focus mode --clear
```

To write the file directly, use `${XDG_STATE_HOME:-$HOME/.local/state}/agent-areas/focus.json`:

```json
{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":1794450000,"by":"my-hook"}
```

- `mode` is the exact Focus name. Set it to `null` or omit it for no Focus.
- `modes` lists known names. `looks` maps names to optional `symbol` and `tint` strings.
- `at` is the time in Unix seconds. `by` identifies the writer.

Omit `areas` when writing `mode`. Preserve existing `modes` and `looks`
if your tool cannot supply them. Write a temporary file in the same folder,
then rename it over `focus.json`. The last writer wins.

## Area files

Simul and `agent-areas` share `${XDG_CONFIG_HOME:-~/.config}/agent-areas/areas.json`.
For help choosing areas, select **New agent** in Settings → Areas. Review the first message, then send it when you want omp to look at your folders.
Use `agent-areas which --json` to check area membership.

Use `restricted` for restricted definitions, `allow` and `deny` within an
area, and top-level `deny` for exclusions. Simul ignores the old `neutral` key.

An area's first folder is its projects folder unless `projects_folder` is
`false`. This applies even with **Show areas (experimental)** off. If no
area supplies a projects folder, the new-project form uses its configured roots.
Choose which repositories appear as projects in [Settings › Areas](settings.md#areas).
