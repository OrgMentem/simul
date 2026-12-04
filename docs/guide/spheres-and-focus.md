# Shown spheres and Focus

A sphere is a named set of projects for one part of your work or life.
It defines which bundles agents get and which lists it allows or denies.

Choose which spheres Simul shows in **Find**, or select **Follow Focus**.
If you have neither spheres nor a Focus, Simul shows all agents.
Shown spheres do not change [what an omp session gets](spheres-in-omp.md#what-a-session-gets).

## Edit spheres

Open **Edit spheres** to change which spheres hold your projects. Choose
the sphere button beside the sort control in Projects, or use
[Settings → Projects → **Edit spheres**](settings.md#spheres).
To start with one card picked, choose **Move to a sphere** from its menu.
If you own the spheres file by hand, you can view the board but cannot change it.

![Two picked projects in Edit spheres](../assets/screenshots/spheres-picks-wide-light.png#only-light)
![Two picked projects in Edit spheres](../assets/screenshots/spheres-picks-wide-dark.png#only-dark)

### Move projects by hand

Pick one or more cards, then select a sphere or **Other**. If you do not
see the sphere you want, open **Move to…** and enter its name. A pin marks
a project you moved by hand. Choose **Auto** to let the auto-adds decide
again. If more than one sphere holds a picked project, Simul lists them
with the display sphere first.

**Other** by hand keeps a project out of every sphere. It still keeps the
denies from spheres whose automatic matches hold it. Use **New** and
**Create** to make a sphere for your picks. Use **Undo** to take back an
edit. **Find** keeps your picks, but folding a sphere clears the picks it hides.

**Move to…** changes which sphere holds the project. It never moves the
folder on disk. If a card shows the bulb **Its folder can move to …**,
select it to open **Checks** on the project page. Use
[**Move folder**](project-page.md#move-a-project-folder) there to move the
folder on disk. A completed folder move clears the **Undo** history in
**Edit spheres**.

You can also drag a card to a sphere or to a destination in the bar.
Drag a sphere's header to change the order. On the phone, touch and hold
before you drag. A drag cannot reach a place off the screen. To move a
sphere without a drag, select its pencil and use **Move up** or
**Move down**, or press `⌥↑` or `⌥↓`, then choose **Save**.
When you finish, choose **Done** in the bottom bar.
See [Edit spheres keys](../reference/keys.md#edit-spheres) to apply a draft,
undo, find a project or leave with the keyboard. To see the tour of
**Edit spheres** again, open the ⓘ beside the sort control and choose
**Show the tour**.

### Draft an auto-add

Pick a card to see its signals, such as a folder, a Git remote
organisation, a marker file or a kata project. Simul highlights the
match that gives the card its display sphere.

1. Select an unused signal to draft an auto-add. Select an existing auto-add to draft its removal.
2. Choose a destination for a new auto-add. To use a new sphere, choose **New**, enter its name and choose **Use name**.
3. Check which cards would move, then choose **Auto-add** or **Remove**. An auto-add also takes matching projects in the future.

Change the projects folder in the sphere's sheet. You cannot remove
its match as an auto-add. Select a dashed suggestion on a sphere or
on **Other** to draft it. Use the bulb on **Other** to step through
suggestions. Select the crossed-out eye to dismiss a suggestion, or
use **Undo** to bring it back.

### Change a sphere's settings

Select the pencil on a sphere's header to open its sheet. Change its name
or projects folder. The projects folder takes matching projects, holds
new projects and supplies the sphere's own bundle from `.agents` if
present. The sheet shows the sphere's bundles. Use **Also use** to add
or remove bundles from other spheres.

Under **Lists**, check the items in each list. Choose **Off** to make no
choice for that list in this sphere, **Deny** to close its items, or
**Allow** to open a restricted list. A deny still wins. Choose **Save**
to keep your changes. Choose **Delete** to remove the sphere. **Undo**
brings the sphere back with its references.

If an edit might lift a deny, Simul asks **Allow again?**. Review the
lists and projects in the sheet before you continue. Simul
[checks what it knows and asks when it is not sure](../reference/limits.md#edit-spheres).
Choose **Cancel** to keep the deny in place.

On the [phone](phone.md#projects-on-the-phone), the Edit spheres bar
replaces the usual bottom bar.

- With no picks, it shows **Find** and **Done**, and **Undo** after an edit.
- With picks, it shows **N picked** and where they can go. Tap **N picked** to clear the picks.
  With more than three spheres, tap **Move N to…** to choose one in a list.
- During a drag, it shows the spheres you can drop the card on.

## Choose spheres in this window

Use **Choose** to show selected spheres in the current window.

1. Add any spheres you need in [**Edit spheres**](#edit-spheres).
   Simul can now show projects in those spheres.
2. Open **Find**. The controls for shown spheres appear above the field.
3. Select **Choose**. Simul shows a check beside each selected sphere.
4. Select a sphere. Its check shows whether its cards appear.

To show everything, select **All**.

In [Projects](projects-view.md), each card appears in its
[display sphere](../reference/spheres-file.md#3-which-spheres-hold-a-folder)
or in **Other**.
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
The public release does not include Apple's symbol images. Simul uses a
compass icon when it has no image for a Focus.

## Use another tool

On Linux, on Windows or on a Mac without access to the Mac's Focus,
use a script to write a [focus file](../reference/focus-file.md#the-focus-file).
On the Mac, a valid focus file takes precedence. Remove that file to
let Simul read the Mac's Focus again.
On Windows, the focus file can select spheres, but Simul cannot match
drive-letter paths to their folders.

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

Use [**Edit spheres**](#edit-spheres) to change spheres for Simul.
The optional [spheres extension for omp](spheres-in-omp.md)
reads [the same spheres file](../reference/spheres-file.md).
Simul can show spheres without the extension.

### Ask omp to help

*Needs omp.*

See [Sphere setup](settings.md#sphere-setup).
