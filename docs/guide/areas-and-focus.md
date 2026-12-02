# Shown areas and Focus

Use areas to show only agents and projects in selected folders. You can
choose areas in each window or let the active Focus choose them.
With no areas or Focus configured, all agents stay visible.

## Choose areas in this window

1. In **Settings → Projects → Areas**, create an area and add its folders.
2. Select **Find**. The areas show above its field: the area rows, then **Follow Focus**, **All** and **Choose**. In Find, `Tab` moves the keys to them.
3. Pick **Choose** and select the areas to show. Pick **All** to show everything.
   Each window keeps its pick when Simul reloads.

When you have at least one area, **Projects** groups cards by area.
Unmatched cards appear under **No area**.
The folder of a closed session determines its area. Find returns matches
only from the areas in view.
The areas fold into the eye in Find as you type, so the matches have the
room. Select the eye to show the areas again, or to fold them. On the
[phone](phone.md), the keyboard stays up while you choose. The eye names the
areas in view (on a phone, its accent says some areas are out of view), and
a count beside it says how many agents out of view need you. With Find
closed, select the eye to open Find with the areas shown. On a phone with
Find closed, only the count shows: a small slashed eye and the number on
the outline of Find.

## Follow the Focus

On a Mac, Simul reads the active Focus from macOS, including Focus modes
that you made yourself. On Linux or Windows, it reads a focus file that
your own script writes. Simul never changes your Focus. **Settings → Projects → Focus** says
where the Focus comes from, and its info button says what to do when
Simul cannot read one.

1. Let Simul read the Focus:
    - On a Mac, give Tern Full Disk Access. See [Use the Mac's Focus](#use-the-macs-focus).
    - On Linux or Windows, use your own script. See [Use another tool](#use-another-tool).
2. In **Settings → Projects → Focus**, choose which areas to show for each Focus.
3. Turn on a Focus. Select **Find** and choose **Follow Focus** above its field.
   Look for the Focus name and badge. With no Focus on, **Follow Focus** is
   dimmed, and the areas say why in place of the area rows. You can still
   choose it, and every agent shows until a Focus comes on. Choose **All**
   or **Choose** to see the area rows.

A Focus with no selected areas shows everything. Agents with no area stay
visible when you follow a Focus.

When a Focus comes on or ends, the view follows it again, also after you
picked **All** or **Choose**. The areas above Find then say which Focus came on
and offer **Stop following Focus**, which gives your view back. This also
applies to a Focus that changed while Simul was reloading.

## Stop following the Focus

The areas above Find offer **Stop following Focus** where following changes your
view: as soon as you pick **All** or **Choose** while you follow (they
say that your pick lasts until your Focus changes), when a Focus change ends
your **All** or **Choose**, and while no Focus is on. Select it to turn
following off. Your **All** or **Choose** stays, or Simul starts at **All**.
Focus changes then no longer change your view, and your choice stays when
Simul reloads. Use `e` to switch between **All** and your last **Choose**.

The areas above Find always offer **Follow Focus**, **All** and **Choose**.
Select **Follow Focus** to turn following on again. Following on or off
applies to every window.
Choose **Edit mapping** to open [**Settings → Projects → Focus**](settings.md#focus) without changing whether Simul follows Focus.

## Use the Mac's Focus

macOS keeps the Focus in a protected folder. To let Simul read it:

1. Open **System Settings → Privacy & Security → Full Disk Access**.
2. Switch on **Tern**. If Tern is not in the list, add it with **+**.

Every program that runs in Tern then has this access too. Simul sees a
change on the Mac, or on your iPhone with **Share Across Devices** on,
within a few seconds. Your own Focus modes show with their names, symbols
and colours.

Simul reads two files that Apple does not document. A macOS update can
change them. If that happens, Simul shows every agent until it is fixed.

From macOS 27.3, you can give Tern access to selected folders only. Then
Simul needs `~/Library/DoNotDisturb`. If macOS does not offer that folder,
use another tool.

## Use another tool

Use another tool on Linux, on Windows, or on a Mac where Tern has no Full
Disk Access. A focus file wins over the Mac's Focus: delete it to follow
the Mac again.
Your tool writes `${XDG_STATE_HOME:-$HOME/.local/state}/simul/focus.json`:

```json
{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill","tint":"systemBlueColor"}},"at":1794450000,"by":"my-hook"}
```

- `version` must be `1`.
- `mode` is the exact Focus name. Set it to `null` or omit it for no Focus.
- `modes` lists every Focus name. `looks` maps names to optional `symbol` and `tint` strings.
- `at` is the time in Unix seconds. `by` names the writer.
- `areas` is optional: area names to show, in place of the **Settings → Projects → Focus** checks.

Keep `modes` and `looks` as they are if your tool cannot supply them.
Write a temporary file in the same folder, then rename it over
`focus.json`. The last writer wins. This short script reports **Work**:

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
For help choosing areas, select **New agent** in Settings → Projects → Areas. Review the first message, then send it when you want omp to look at your folders.

An area's first folder is its projects folder unless `projects_folder` is
`false`. If no area supplies a projects folder, the new-project form uses
its configured roots.
Choose which repositories appear as projects in [**Settings → Projects → Areas**](settings.md#areas).
