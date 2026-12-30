# Shown spheres and Focus

A sphere is a named set of projects for one part of your work or life.
It defines which bundles agents get and which lists it allows or denies.
Shown spheres filter what you see in Simul without changing
[what an omp session gets](spheres-in-omp.md#what-a-session-gets). You can
choose spheres for the window or let **Follow Focus** choose them. With
neither spheres nor a Focus, Simul shows all agents.

## Edit spheres

[**Settings › Projects › Edit spheres**](settings.md#spheres) and the sphere
button beside the sort control in Projects open the same board.
[**Move to a sphere**](../reference/menus.md) starts with that card picked.
If you own the spheres file by hand, the board is read-only.

![Two picked projects in Edit spheres](../assets/screenshots/spheres-picks-wide-light.png#only-light)
![Two picked projects in Edit spheres](../assets/screenshots/spheres-picks-wide-dark.png#only-dark)

### Make your first sphere

With no sphere, Edit spheres and Kit offer **New sphere**. Give it a name and,
if you want, a projects folder. The sheet says how many of your projects join.
The folder starts as your [folder for new projects](settings.md#folder-for-new-projects),
or as the folder that holds most of your projects. **Undo** takes the sphere
back.

### Move projects by hand

Pick one or more cards to move them together. **Move to…** lets you enter a
sphere name when the destination is not in the bar. **New** and **Create**
make a sphere for the picks. A pin marks a manual move; **Auto** lets the
auto-adds decide again. If several spheres hold a picked project, its display
sphere comes first.

**Other** keeps a project out of every sphere when you move it there by hand.
Denies still apply from spheres whose automatic matches hold the project.
**Find** keeps your picks, but folding a sphere clears the picks it hides.

**Move to…** changes sphere placement, not the folder on disk. The bulb
**Its folder can move to …** points to **Checks**, where
[**Move folder**](project-page.md#move-a-project-folder) changes the folder.
**Undo** takes back an edit, but a completed folder move clears its history.

Drag a card to a sphere or to a destination in the bar. Drag a sphere's
header to reorder it. On the phone, touch and hold before you drag. A drag
cannot scroll the list, so fold spheres to bring the destination into view.
See [Edit spheres keys](../reference/keys.md#edit-spheres) for keyboard
controls. The ⓘ beside the sort control offers **Show the tour** once you
have a sphere, but not while the spheres file is read-only.

### Draft an auto-add

A picked card shows signals such as a folder, a Git remote organisation,
a marker file or a kata project. The highlighted match gives the card its
display sphere.

- An unused signal drafts an auto-add; an existing auto-add drafts its
  removal. A new auto-add can use a new sphere as its destination.
- When you choose the destination and the auto-add moves no card except the
  one you took the signal from, it applies at once and **Undo** takes it back.
- Otherwise the draft previews which cards would move, and **Auto-add · N**
  applies it. An auto-add also takes matching projects in the future.
- The projects folder match belongs to the sphere's settings. You cannot
  remove it as an auto-add.

A dashed suggestion on a sphere or **Other** starts a draft. The bulb on
**Other** cycles through suggestions. The crossed-out eye dismisses a
suggestion; **Undo** brings it back.

### Change a sphere's settings

The pen on a sphere's header opens its sheet: name, projects folder, logo,
auto-adds, cards without agents, bundles and lists. Each control applies
when you use it, and **Undo** in the sheet's foot takes back the last edit.
The sheet has no **Save**. The projects folder takes matching projects and
holds new projects. It also supplies the sphere's own bundle if it contains
`.agents`. **Also use** adds or removes bundles from other spheres.

- The name, the projects folder and the logo apply on ⏎, when you move to another
  field, or when you close the sheet. A value that is not valid shows why
  under its field and stays there; close the sheet again to drop it. This
  also holds for a value the spheres file refuses, such as a projects folder
  that another sphere holds. ⏎ in a field you did not change closes the
  sheet as a tap outside does, and what the other fields hold applies. A
  rename also changes the spheres based on this one, which the sheet lists
  under the name.
- Type a folder (`~/clients`), a Git remote (`github.com/acme/*`, or
  `github.com/acme`) or a marker (`.obsidian`, `kata:NAME`) under
  **Auto-adds** and press ⏎. If no card moves, the auto-add applies at once.
  If cards would move, the sheet closes and the board previews them with the
  count; the other typed values apply as they do when you close the sheet. The
  × on an auto-add removes it the same way. If you close the
  sheet before ⏎, the typed auto-add waits on the board as a draft.
- **Discovery** chooses which folders in this sphere get a card
  with no agent in them. The line under the choice says what it means with
  your current settings.
  - **Default** follows [**Settings › Projects › Discovery**](settings.md#spheres):
    Git repositories up to two levels down with a recent commit or omp session.
  - **None** gives no such cards in this sphere, also for repositories that
    omp sessions find in its folders.
  - **Git** shows Git repositories, as **Default** does.
  - **Folders** shows each folder directly in the projects folder, at any age,
    with or without Git. Folder auto-adds still show Git repositories only.
  - When **Discovery** is **Off** in Settings, no sphere shows these cards.
- The crossed-out eye on such a card hides it. **N hidden** under the
  sphere lists the hidden folders; tap one to show it again. **Undo** also
  brings a hidden card back.
- **Off** makes no choice for that list in this sphere. **Deny** closes its
  items. **Allow** opens a restricted list. A deny still wins.
- A list's items show under its name. Type an item such as
  `skill:publish-*` or `mcp:notion` and press ⏎ to add it; the × removes
  one. The items belong to the list, so every sphere that uses the list gets
  the change. Kit adds `rule:` items.
- If an edit might lift a deny, **Allow again?** lists the affected lists
  and projects. Simul [checks what it knows and asks when it is not sure](../reference/limits.md#edit-spheres).
  Close the question to keep the deny in place. When you then close the sheet,
  Simul drops the typed values that could open that access and applies the rest.
- After **Delete**, **Undo** restores the sphere with its references.
- The Undo steps outlive a reload of Simul, and every Edit spheres shares
  them. A finished folder move ends the steps made before it. Undo refuses a
  step when the spheres file has changed the same values since, or when it
  would put back a projects folder that another sphere holds now.

### Give a sphere a logo

Pick an image under **Logo** in the sphere's sheet. It applies at once. The
sheet offers up to 12 images: first up to six images that you chose for projects
and the logos of other spheres, then PNG, JPEG, WebP and SVG files in this sphere's projects whose
names contain `logo` or `icon`, or end in `-mark`. Of one image in several
sizes and types, it offers one. It looks up to five folders deep in each
project and skips installed packages, apps, build output and hidden folders
other than `.github` and `.idea`. It never searches your home folder itself.

For another image, type its path in the field under the images and press ⏎.
Use a PNG, JPEG, WebP or SVG file of at most 256 KiB on the host computer, with a
path that starts with `/` or `~/`. Simul does not accept symbolic links. A
path that does not load shows an error under the field and saves nothing. The
× beside **Logo** removes the logo, and so does an empty field.

The logo shows beside the sphere's name in Projects and Edit spheres. Each
project in the sphere shows it too, unless Simul finds
[a logo in the project's folder](project-page.md#the-logo-that-simul-finds) or
the project has a mark of its own: an initial, an icon or a file that you chose
on the [project page](project-page.md#change-the-name-or-mark). A colour alone is
not a mark. If several spheres hold a project, its display sphere gives the
logo. A sphere based on another does not get that sphere's logo.

The separate Spheres window shows the logo beside the sphere's name only. It
does not show project marks.

On the [phone](phone.md#projects-on-the-phone), the Edit spheres bar
replaces the usual bottom bar.

- With no picks, it shows **Find** and **Done**, and **Undo** after an edit.
- With picks, it shows **N picked** and where they can go. Tap **N picked**
  to clear the picks. With more than three spheres, **Move N to…** lists
  the destinations.
- During a drag, it shows the spheres you can drop the card on.

## Agents on another host

When Tern shows [an agent on another host](../install.md#show-agents-on-another-host),
that host says which sphere its folder is in, from its own spheres file. Simul
puts the agent in the sphere of the same name here. In **Arena** the host's
name stands beside the project, or on the agent's line if the project also has
agents on another host.

If your spheres file has no sphere of that name, the agent is in **Other**, and
no sphere choice or Focus hides it.

## Choose spheres in this window

**Choose** in **Find** filters only the current window. **All** shows every
agent and project, including **Other**. In [Projects](projects-view.md),
each card appears in its
[display sphere](../reference/spheres-file.md#3-which-spheres-hold-a-folder)
or in **Other**. Find matches sessions to the shown spheres by their folders.

Typing in **Find** folds the sphere controls into the eye. The count by the
eye shows how many agents outside the shown spheres need you. On the Mac,
Linux and Windows, the eye opens the sphere controls even with Find closed.
On the [phone](phone.md#use-the-bottom-bar), you can choose spheres without
closing the keyboard. An accented eye there marks a choice other than
**All**. See [Simul keys](../reference/keys.md#spheres-and-focus).

## Follow the Focus

**Follow Focus** in **Find** uses the mapping in
[**Settings › Projects › Focus**](settings.md#focus). The settings name the
source and offer help if Simul cannot read one. Simul reads Focus without
changing it.

- On the Mac, Simul can [read the Mac's Focus](#use-the-macs-focus) or
  [follow a focus file](#use-another-tool). On Linux and Windows, use a file.
- A direct choice in the focus file can filter cards without an active Focus
  name. If the choice Simul follows selects no spheres, Simul shows all
  agents. Agents in **Other** stay visible when you follow Focus.
- **Follow Focus** works even when it looks dim. In that case Find gives
  the reason instead of the sphere rows. **All** or **Choose** restores
  the rows.

See [How the queue is ordered](../decides/queue.md) for how Focus affects
the queue.

## Stop following the Focus

While Simul follows Focus, **All** and **Choose** override it in the current
window. The override survives a reload unless one of these changes occurs:

- The active Focus name changes, appears or goes away.
- The focus file switches between a direct sphere choice and using the
  Focus name.
- The direct choice changes, including a change in the order of its names.
  An empty direct choice still counts as direct.

Changing the mapping for the same Focus name does not end the override.

**Stop following Focus** in **Find** turns following off in every Simul
window. It keeps the current choice or restores the one a Focus change
ended, even if that change happened during a reload. With no choice to keep
or restore, Simul shows **All**. The control appears when you override
Focus, when a Focus change ends the override, or when you select a dim
**Follow Focus**.

With following off, a Focus change does not end your choice. Outside the
Find field, `f` switches between **All** and your last **Choose** selection.
**Follow Focus** turns following back on. **Edit mapping** opens
[**Settings › Projects › Focus**](settings.md#focus) without changing the
mapping or whether Simul follows Focus.

## Use the Mac's Focus

On the Mac, Tern needs Full Disk Access or access to
`~/Library/DoNotDisturb` if System Settings offers access to selected
folders. The access also applies to other programs that run in Tern.
If you cannot grant it, [use another tool](#use-another-tool).

Simul reads both custom and built-in Focus names. It also reads changes
from your iPhone when **Share Across Devices** is on. The public release
does not include Apple's symbol images. Simul shows a compass when it has
no image for a Focus.

## Use another tool

On Linux, on Windows or on a Mac without access to the Mac's Focus, use a
[focus file](../reference/focus-file.md#the-focus-file). Simul reads up to
64 KiB from the file. On the Mac, a valid focus file takes precedence over
the Mac's Focus. If the file is missing, unreadable or invalid, Simul
tries the Mac's Focus instead.

On Windows, the file can select spheres, but Simul cannot match
[drive-letter paths to spheres](../reference/compatibility.md).

See [the script for a new focus file](../reference/focus-file.md#create-a-focus-file).

## The shared spheres file

[Edit spheres](#edit-spheres) and the optional
[spheres extension for omp](spheres-in-omp.md) use
[the same spheres file](../reference/spheres-file.md). Simul can show
spheres without the extension. With omp, [Sphere setup](settings.md#sphere-setup)
can draft a request for help with your spheres.
