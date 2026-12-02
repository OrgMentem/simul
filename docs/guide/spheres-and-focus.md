# Shown spheres and Focus

Use spheres to show only agents and projects in selected folders. You can
choose spheres in each window or let the active Focus choose them.
With no spheres or Focus configured, all agents stay visible.

## Choose spheres in this window

1. In **Settings → Projects → Spheres**, create a sphere and add its folders.
2. Select **Find**. The spheres show above its field: the sphere rows, then **Follow Focus**, **All** and **Choose**. In Find, `Tab` moves the keys to them.
3. Pick **Choose** and select the spheres to show. Pick **All** to show everything.
   Each window keeps its pick when Simul reloads.

When you have at least one sphere, **Projects** groups cards by their
[display sphere](../reference/spheres-file.md#3-which-spheres-hold-a-folder).
Cards without a display sphere appear under **Other**. Find uses the
folder of each session to show matches for the current choice.
The spheres fold into the eye in Find as you type, so the matches have the
room. Select the eye to show the spheres again, or to fold them. On the
[phone](phone.md), the keyboard stays up while you choose. The eye names the
spheres in view (on a phone, its accent says some spheres are out of view), and
a count beside it says how many agents out of view need you. With Find
closed, select the eye to open Find with the spheres shown. On a phone with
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
2. In **Settings → Projects → Focus**, choose which spheres to show for each Focus.
3. Turn on a Focus. Select **Find** and choose **Follow Focus** above its field.
   Look for the Focus name and badge. With no Focus on, **Follow Focus** is
   dimmed, and the spheres say why in place of the sphere rows. You can still
   choose it, and every agent shows until a Focus comes on. Choose **All**
   or **Choose** to see the sphere rows.

A Focus with no selected spheres shows everything. Agents with no sphere stay
visible when you follow a Focus.

When a Focus comes on or ends, the view follows it again, also after you
picked **All** or **Choose**. The spheres above Find then say which Focus came on
and offer **Stop following Focus**, which gives your view back. This also
applies to a Focus that changed while Simul was reloading.

## Stop following the Focus

The spheres above Find offer **Stop following Focus** where following changes your
view: as soon as you pick **All** or **Choose** while you follow (they
say that your pick lasts until your Focus changes), when a Focus change ends
your **All** or **Choose**, and while no Focus is on. Select it to turn
following off. Your **All** or **Choose** stays, or Simul starts at **All**.
Focus changes then no longer change your view, and your choice stays when
Simul reloads. Use `e` to switch between **All** and your last **Choose**.

The spheres above Find always offer **Follow Focus**, **All** and **Choose**.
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
Your tool writes `${XDG_STATE_HOME:-$HOME/.local/state}/simul/focus.json`.
See [the focus file format](../reference/spheres-file.md#4-the-focus) for
the keys and rules. This short script reports **Work**:

```sh
dir=${XDG_STATE_HOME:-$HOME/.local/state}/simul
mkdir -p "$dir"
printf '{"version":2,"mode":"Work","at":%s,"by":"my-hook"}\n' "$(date +%s)" > "$dir/.focus.tmp"
mv "$dir/.focus.tmp" "$dir/focus.json"
```

Write `"mode":null` the same way to clear it.

## The shared spheres file

Simul and the optional [spheres extension for omp](spheres-in-omp.md) use
[the same spheres file](../reference/spheres-file.md). Simul does not need
the extension to show spheres.

For help choosing spheres, select **New agent** in [**Settings → Projects → Spheres**](settings.md#spheres).
Review the first message before you send it.
