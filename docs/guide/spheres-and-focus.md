# Shown spheres and Focus

A sphere is a named set of projects for one part of your work or life.
It defines which bundles agents get and which lists it allows or denies.

Choose which spheres Simul shows in **Find**, or select **Follow Focus**.
If you have neither spheres nor a Focus, Simul shows all agents.
Shown spheres do not change [what an omp session gets](spheres-in-omp.md#what-a-session-gets).

## Choose spheres in this window

Use **Choose** to show selected spheres in the current window.

1. Add a sphere and its folders in [**Settings → Projects → Spheres**](settings.md#spheres).
   Simul can now show projects in that sphere.
2. Open **Find**. The controls for shown spheres appear above the field.
3. Select **Choose**. Simul shows a check beside each selected sphere.
4. Select a sphere. Its check shows whether its cards appear.

To show everything, select **All**.

When you have at least one sphere, [**Projects**](projects-view.md)
shows each card in its [display sphere](../reference/spheres-file.md#3-which-spheres-hold-a-folder).
Cards without a display sphere appear in **Other**.
Find matches sessions in the shown spheres by their folders.

When you type in **Find**, the sphere controls fold into the eye. Select
the eye to show or fold the controls. The count by the eye shows how
many agents outside the shown spheres need you.

- On the Mac, Linux and Windows, select the eye with Find closed to open the sphere controls.
- On the [phone](phone.md#use-the-bottom-bar), you can choose spheres without closing the keyboard.
- On the phone, an accented eye marks a selection other than **All**.

See [Simul keys](../reference/keys.md#spheres-and-focus) for keyboard controls.

## Follow the Focus

Select **Follow Focus** in **Find** to show the spheres you choose for
the active Focus. Simul reads your Focus without changing it.

1. Set up a Focus source. **Settings → Projects → Focus** names the source and offers help if it cannot read one.
    - On the Mac, see [Use the Mac's Focus](#use-the-macs-focus) or [use a script](#use-another-tool).
    - On Linux and Windows, see [Use another tool](#use-another-tool).
2. Select the spheres for each Focus in [**Settings → Projects → Focus**](settings.md#focus).
   Simul saves the selection for that Focus.
3. Turn on a Focus. Simul can now read its name.
4. Open **Find**. The sphere controls show above its field.
5. Select **Follow Focus**. Find shows the active Focus badge.

You can select **Follow Focus** even when it looks dim. When you select
the dim control, Simul shows a reason in place of the sphere rows.
Select **All** or **Choose** to see the rows again.

A direct choice in the focus file can limit which cards appear
even without an active Focus name. If the choice Simul follows selects
no spheres, Simul shows all agents. Agents in **Other** stay visible
when you follow Focus.

See [How the queue is ordered](../decides/queue.md) for how Focus
affects the queue.

## Stop following the Focus

Select **Stop following Focus** in **Find** to keep your choice
when the Focus changes. This turns following off in every Simul window.
The control appears in three cases:

- You select **All** or **Choose** while Simul follows Focus.
- A Focus change ends your **All** or **Choose** selection, including a change during a reload.
- You select **Follow Focus** while it looks dim.
  **Stop following Focus** appears with the reason.

While Simul follows Focus, **All** and **Choose** last until the Focus
changes. If the Focus has changed, **Stop following Focus** restores your
last choice. With no choice to keep or restore, Simul shows **All**.
Each window keeps its choice through a reload if the Focus does not end it.
With following off, press `e` outside the Find field to switch between
**All** and your last **Choose** selection.

Select **Follow Focus** to turn following on again. To edit which spheres
a Focus shows, select **Edit mapping (Settings › Projects)**. This opens
the Focus settings without changing whether Simul follows Focus.

## Use the Mac's Focus

*Mac only.*

Give Tern access to the Mac's Focus so Simul can read it. This access
also applies to other programs that run in Tern.

1. Open **System Settings → Privacy & Security → Full Disk Access**. Find **Tern** in the list.
2. If **Tern** is missing, use **+** to add it. Tern then appears in the list.
3. Switch on **Tern**. Simul can now read the Mac's Focus.

If System Settings offers access to selected folders, give Tern access
to `~/Library/DoNotDisturb`. If you cannot give Tern access to that
folder, [use another tool](#use-another-tool).

Simul reads custom Focus names as well as the built-in names. Simul
also reads changes from your iPhone when **Share Across Devices** is on.

## Use another tool

On Linux, on Windows or on a Mac without access to the Mac's Focus,
use a script to write a [focus file](../reference/focus-file.md#the-focus-file).
On the Mac, a valid focus file takes precedence. Remove that file to
let Simul read the Mac's Focus again.

Use this POSIX shell example only if you do not have a focus file.
On Windows, use Git Bash. The script creates a focus file for **Work**:

```sh
dir=${XDG_STATE_HOME:-$HOME/.local/state}/simul
mkdir -p "$dir" || exit 1
if [ -e "$dir/focus.json" ] || [ -L "$dir/focus.json" ]; then
    exit 1
fi
printf '{"version":2,"mode":"Work","at":%s,"by":"my-hook"}\n' "$(date +%s)" > "$dir/.focus.tmp" || exit 1
mv "$dir/.focus.tmp" "$dir/focus.json"
```

For an existing file, use [`simul focus mode Work`](spheres-in-omp.md#the-simul-command)
to report **Work**, or `simul focus mode --clear` to clear the Focus name.
These commands keep `modes` and `looks`.

## The shared spheres file

Use [**Settings → Projects → Spheres**](settings.md#spheres) to edit
spheres for Simul. The optional [spheres extension for omp](spheres-in-omp.md)
reads [the same spheres file](../reference/spheres-file.md).
Simul can show spheres without the extension.

### Ask omp to help

*Needs omp.*

See [Sphere setup](settings.md#sphere-setup).
