# Kit

Kit shows which skills, rules, MCP servers and subagents a new omp session can use. It also shows commands and executable providers. Kit reads the host's existing bundles. You do not need a Kit folder.

## Open Kit

- In Simul, open **Arena** and select **Kit** in **Projects | Kit**. Press `3` on the Mac.
- In Spheres, select **Kit** at the bottom of the block. On the Mac, **Spheres: Kit** also opens it from Tern's palette.
- In a sphere's sheet, select **View in Kit** to see that sphere.

On the phone, the Arena toggle returns to the page you last used. In Kit, tap the sphere's name, then select a sphere. The name stands above the bottom row, or in it on a phone on its side. A short or narrow Mac window keeps the Mac's controls.

Before you have a sphere, Kit offers **New sphere**, which opens [Edit spheres](spheres-and-focus.md#make-your-first-sphere).

Kit offers a short tour on your first visit with a sphere. While Kit is read-only, it has no tour. To take it again, open **Kit display**, select the info icon at the top right, then select **Show the tour**.

## Read what a sphere gets

The columns show spheres, all of them at once. The rows group items by bundle. When the window is too narrow for every column, scroll the table sideways: the item names and the sphere headings stay in place. `h` and `l` bring the sphere's column into view. Select a sphere to see its items first. Expand the last group to see items it does not get. On the phone, Kit shows one sphere at a time. There, Kit shows what a session in the sphere gets. **Needs you** comes first, with one line for each group: the faults, the new learned skills, and the skill suggestions. A line shows its count and **Review**, which opens that list. A group of one shows that item with its own verb instead. The faults line says how many are in the sphere in view and how many are elsewhere, for example "3 here, 4 elsewhere". The skills and rules that put the sphere over its start budget, a draft that you set aside, a possible secret and a source's clash keep their own lines. A source update or notice shows under **Needs you**. Then each kind has a heading, such as **Skills 41**, with the items of every bundle as chips under it. Faults come first, and items that a list or a file turns off come last. A chip names its bundle when another bundle has an item of the same name. Items that the sphere does not get go to the last group, **Not loaded in** *sphere*, as dashed chips under their bundles. The Shelf is there too. Tap the group's heading to open it. Find opens it when it holds a match. To see the items by bundle on the phone, open **Kit display** and select **Bundle** under **Group by**. Each bundle then has a heading for each kind, and a bundle that the sphere does not use moves to **Not loaded** whole. **Needs you** comes first there too. A source's clash shows in its bundle instead. A chip does not show its item's notices; see them in **Needs you**, its reviews and the item's details. The bundle view also holds each bundle's **Other files** and its fold. Selecting **Bundle** on the phone also groups the Mac's table by bundle. A long bundle folds its plain items behind **+ N more**. It never folds an item that has a mark, such as a fault, a deny or a new learned skill. On the phone and on the Mac, the fold shows these items in their places.

On the phone, tap a chip to open the item. Hold it for **Deny in** or **Allow in** the named sphere, **Move to…**, **Select** and **Delete**. A chip that the sphere does not get can have **Give to** the named sphere instead. **Allow in** names the list that closes the item, and opens the item in that sphere only. **Change in…** opens the choices when Kit needs more information. If another host manages Kit, a tap opens the item but a hold offers no changes.

After a change, **Undo** shows above the sphere name, with a history button beside it (see [Take back a change](#take-back-a-change)). When you press something else or scroll, or after about 10 seconds, the line folds into a history button beside the sphere name. **Recent changes** there lists that change first. Drafts, errors and recovery choices open in a sheet. **Needs you** lists a draft that you set aside. Hold it there to resume or discard it.

On the Mac, the **Spheres** pane shows each sphere on one row, with its skill count and the estimated start of a session, when the pane fits beside every column. Hover a row to see its description tokens. Select a sphere's heading to see what each bundle adds. This view shows at every width; select × to close it. On the phone and in a very narrow Mac pane, select the sphere's name. The sheet lists every sphere, and a row shows that sphere. A plus means Kit cannot count the tools for an MCP server.

The **Spheres** pane and sheet are the one place for a sphere's numbers. The column headings, the phone's sphere row and **Kit hint** show no counts. A heading or the sphere row says **Unknown** when Kit cannot check the sphere, and a heading says **No own bundle** when the sphere has none.

Kit compares the estimated start of a session with the **Start budget**. A warning mark and the budget show on the row of a sphere whose estimate is above the budget. When the pane is hidden, the sphere's heading in the table shows the mark; on the phone and in a very narrow Mac pane, the sphere's name shows it. Kit uses the largest start that Simul measured in the sphere's projects, and leaves out a measurement from an older omp when the sphere has a newer one. Until Simul has measured the start of a project in the sphere, and always in Spheres, Kit counts items only. Select the row to inspect the sphere. To change the budget, use **Settings** in Simul or **Kit display** in Spheres. Select **Off** to hide the comparison and warning.

Under the warning, Kit names the heaviest items that put the sphere over its budget, with their estimates. Each item has the changes that bring the sphere down: **Make conditional** for a rule that loads in every session, **Shelf**, and **Deny in** the sphere. Each change applies at once, and **Undo** in the foot takes it back. **Make conditional** turns off **Always** and puts the caret in **Globs**. You find these items in the sphere's pane on the Mac, and on the phone in **Needs you** for that sphere. With more than one, **Review** on the line there opens a sheet with that sphere's items. In a very narrow Mac pane, the warning button beside the sphere's name opens the same sheet. The **Spheres** sheet shows only the warning mark and the numbers.

A rule's details show **Always** as a switch when it is on, or when you add it with **Add field**. Press it to save the change. While **Always** is on, every session loads the rule, so its globs and conditions do nothing. If you add a glob or a condition while **Always** is on, Kit asks under **Globs**, or under the conditions, if you want to **Turn off Always**.

Use **Find** to look for an item by name, description or bundle. Use the display control next to Find to group by kind or hide the Shelf. On the Mac, the box button in the bottom row holds **Add source…** and **Import from skills CLI…**. The key hints beside it drop out as the window narrows. On the phone, **Kit display** also holds **Add source…** and **Import from skills CLI…** while no pick or draft waits. On the Mac, `j` and `k` move through the items, `h` and `l` move between spheres, and Enter opens an item. While the pane shows an item, it follows the cursor. See [Use the keyboard](#use-the-keyboard).

![Kit shows the items in each sphere, grouped by bundle](../assets/screenshots/kit-wide-light.webp#only-light)
![Kit shows the items in each sphere, grouped by bundle](../assets/screenshots/kit-wide-dark.webp#only-dark)

![Kit shows one sphere at a time on the phone](../assets/screenshots/kit-phone-dark.webp)

Each cell has one mark. **Kit hint** shows the legend for the screen in use. On the phone, a chip that the sphere in view gets has no mark. A mark can show a deny, a fault, a new learned skill or a change. Every closed state has a mark on a chip, also **Unknown** (a question mark) and "does not get it" (a dashed circle). When the sphere also loads another item of the same name, the chip names its bundle. A flame marks a new learned skill. Outside a review, a label names the bundle when Kit groups by kind.

| Mark | State | What it means |
| --- | --- | --- |
| Dot | | omp loads this item in the sphere's projects folder. |
| Slashed circle | **Denied** | A list closes every attached item of the same kind and name. The item's details name the list and any other copies it closes. |
| Lock | **Not allowed** | A restricted list closes the item. Only an allow of the same glob opens a restricted glob. |
| Power mark | **Off in file** | The source file turns this item off. |
| Half dot | **Namespace** | omp loads the skill under a different name. It is not a fault. The item's details show the name that prompts and rules use. |
| | **Lost** | Another item with the same name wins. The item's details show its path. |
| | **Unknown** | Kit cannot check the item. The item's details give the reason. Kit does not run executable providers in the background. |
| | **Varies** | Kit needs a project folder to check what omp loads. |

When Kit cannot check a whole column, its heading says why once, for example **No folder** for a sphere without a projects folder, and its cells show a quiet dash. You can still select those cells. A row where every checked sphere has the same closed state shows it once across the columns. A Shelf item's row has no marks, because the Shelf heading says **No sphere** for every column. Each item's ring for picking shows in place of its kind icon when you point at the row, on the row of the keyboard cursor, and while you pick.

In a bundle's heading row, a large dot marks the sphere's own bundle and a ring marks a bundle that the sphere also uses.

Open an item to see why a sphere does not get it. **Who gets it** has a chip for each sphere: the state's mark and the sphere's name. The state is also in the chip's label and tip. Under the chips, one line states each cause that a mark does not explain, and names the spheres unless all have the same cause, for example "client-data denies it in ops, research, clients". A Shelf item shows one line, and a chip for each sphere that can take it. **No sphere** beside **Who gets it** means that omp loads the item in none of them. Like omp, Kit reads a skill only from a folder directly in the bundle's skills folder: not from a `SKILL.md` in the skills folder itself, and not from the folders inside a skill.

When the file itself is the cause, the line says so and the item shows with the faults:

- A skill with `enabled: false` in its front matter shows **Off in file**.
- omp skips a skill whose name contains `/` or `\`.
- omp skips a skill with no description in Global and Learned. In a bundle, omp loads it.
- omp skips a rule or command file that Git ignores.

To check a different project, open the item and select **Projects**. The list has up to eight project folders of each sphere that gets the item, with the sphere in view first. Select a folder, or enter a path on the host and press Return. To find another folder, type `/` and part of its name after the projects folder, for example `~/clients/shop`. Kit checks the folder with omp at once and shows the result in one line. A new pick replaces a check that still runs. It does not change the sphere's column or start MCP servers. The folded line says so when a project already denies the item, and a sphere without a projects folder has no folders here. When no sphere gets the item, enter the path.

The details can change the item for that project only. The button shows once the field names a folder, and it follows the field when you change it. The folder can also be outside every sphere's projects folder. A sphere's projects folder, or a folder above one, takes no new deny there, but a check of it offers **Allow in** for a deny that it has. The button names the folder:

- **Deny in** *folder* denies the item in that folder, its subfolders and its worktrees. The other projects of the sphere keep it.
- **Allow in** *folder* shows after a check, when the project's own `Off in` list denies the item. It removes the item from that list.

You do not need to check first: Kit checks the folder with omp as it plans the change. If omp shows no change for the item there, Kit says so under the button and changes nothing.

The deny lives in a [project entry](../reference/spheres-file.md#project-entries) in the spheres file. A file in the project cannot change it, but an agent that can run commands can change the spheres file. **Projects** in the item's details lists each project entry that denies the item. When there are very many, it lists at least the first ones and counts the rest: check such a folder to get **Allow in**. The sphere's column does not change, because it shows the sphere's projects folder. **Allow** beside an entry removes the item from that entry's own `Off in` list, with no check first. An entry whose list another entry or a sphere also uses shows the list's name and no button: change that list in **Other list** or in the spheres file.

Kit checks what omp loads with the omp that is installed on the host, so a check uses omp's own rules at the version that your sessions run. A check starts no session, MCP server or extension, and it does not change your omp installation. After you upgrade omp, the next check uses the new version. **Estimated** means Kit could not check a sphere; hover over it, or over the sphere's heading, to see the cause. If omp is not installed, Kit shows **omp not found** and estimates what loads. Checks need the compiled omp executable; for an npm or bun install, Kit shows **omp cannot run**.

Kit shows rows as soon as it opens. After Simul or Spheres reloads, Kit shows the result of its last check until the new check ends. While Kit checks, a spinner shows beside the review controls on the Mac, and **Checking with omp** shows on the phone. Without an earlier check, Kit first shows estimates. If you come back to Kit within 2 minutes and nothing that Kit reads has changed, Kit keeps its last check and does not run omp again. An omp upgrade counts as a change. A sphere whose bundles depend on a project's Git remote gets a new check each time. While Kit is open, it reads its folders every 10 seconds. When a skill, rule or setting changed, Kit shows the change at once and checks with omp again by itself. Until that check ends, the items that changed show **Unknown**. One check runs omp once for all spheres. omp has 6 seconds for one sphere and 1.5 seconds more for each other sphere, at most 20 seconds. The spheres that it did not check in that time show **Estimated**.

## Inspect an item

Select an item to see its source, where omp loads it and how much context it adds. On the Mac, the details open at the right edge and the table gives them room, so it scrolls sideways when the columns do not fit. Select × at the top of the details to close them. On the phone, the details fill the screen. Their bar at the bottom holds a back arrow, **Move to…**, **Delete** and, after a change, **Undo**. On its side, who gets the item shows beside its fields. While the keyboard is up, the bar goes and the field you type in stays in view. Kit has no context estimate for an MCP server without cached tools.

The details show the item's set fields as fields: the name and the description, and for a rule its condition, scope, globs and question, or for an MCP server its command or URL and the other fields that it sets. **Add field** offers the rest for that kind of item: a rule's **Always**, **Condition**, **Question**, **Scope**, **Globs** and **Interrupt mode**, or a server's arguments, type and timeout, and the URL or command that it does not use now. A picked field opens with the caret. A field that you clear stays until you open the item again. **Try on text** shows when the rule has a regular expression. Edit a field where it is. Kit saves the field when you press Return or leave it: tap or click elsewhere, or press `esc`. If you leave Kit instead, for another Simul view or a reload, Kit does not save the field: your text stays in it as **Not saved yet**, and Kit saves it when you next leave the field. Kit keeps that text even when a check no longer lists the item, or the file no longer offers the field. It then says **Unsaved text** with the item's name, or the number of items, and the text comes back with the item or the field. **Review** shows the text, and **Discard this text** drops it. In a description or a question, Shift-Return adds a line. A list, such as the arguments or the globs, takes one entry on each line: Return starts the next entry, and ⌘-Return saves. A rule's condition has one regular expression on each row: **Add a regex** adds a row, × removes one, and **Try on text** checks a sample. Kit saves the condition when you leave it.

A field that Kit cannot save shows why under the field: an empty name, a name that another item in the bundle has, a regular expression that does not compile, or a timeout that is not a number. If the file changed on disk after Kit read it, Kit shows the new value and says so. Select **Use my text** to put your text back, then leave the field to save it. A command, an item on the Shelf and a learned skill show their description as text.

The Mac and the phone each show their own layout of the same Kit at the same time. The Mac's layout follows the width of its pane. The phone's layout follows the phone's screen.

Kit's sheets have no **Close** button. On the Mac, press `esc` or click outside a sheet to close it. On the phone, pull the sheet down or tap outside it.

The **Spheres** bundle holds the `spheres-kit` skill. Every session with a spheres file gets it, in every sphere and in Other. The skill tells agents how to read and change what sessions get through `simul kit`. Spheres ships the skill and a release updates it, so Kit cannot move or change it. You can deny it in a sphere.

**Source owner** shows who controls a source. The first time Kit changes a plain folder, it asks you to allow that. It asks once for each folder on each host. When a change needs several such folders, for example a move into a sphere's new bundle, one sheet lists them all. Select **Allow** to continue with the change, or close the sheet to drop it. For a source that Kit cannot change, open the source or use the owner's tool. In Simul, **Ask an agent** opens a draft. In Spheres, **Copy agent brief** copies the request. No agent receives the request.

chezmoi can link a bundle folder to a folder in its source whose name starts with a dot, such as `.agent-bundles`. Kit changes the files there, and **Allow** names that folder. Kit does not change files behind any other link.

When you change a file in a plain folder, Kit checks whether chezmoi manages it. You do not need a terminal. If Kit stops the change, see [what the check means](../reference/troubleshooting.md#kit-cannot-check-whether-chezmoi-manages-a-path).

Kit suggests skills when it finds a matching package in a project's manifest. The suggestion shows under the bundle of the sphere that the project belongs to. On the phone, it shows in **Needs you** of that sphere. Select **Add source** to add a known public source. Otherwise, select **Review skills** to see the local skill files. Kit does not run the package and does not copy its files. Select **Not now** to hide the suggestion in that sphere until the package's version changes. **Undo** in the foot brings it back.

In a source's details, **Also use** shows a chip for each sphere. Select a sphere without a check to use the source there, or a sphere with a check to stop it there. A sphere that gets the source only through another sphere has no tap. If you add a source that Kit already has, Kit opens its details instead, so that you can use it in another sphere.

A chip normally applies the change at once, keeps the details open and offers **Undo**. When you stop using a source, Kit shows a draft first if another sphere loses it too, the sphere keeps it through another sphere or another copy of a skill takes its place.

If you already have the source, select **Use in** the named sphere. Kit adds the existing bundle to that sphere's **Also use** at once. The line beside **Undo** names the source, the sphere and the skills that agents get there. Select **Undo** to reverse the change.

**Find skills** shows the source's skills and your spheres on one screen. Kit ticks the skill that the source names, or its only skill, and the suggested spheres, with the projects that match. Change the ticks, then select **Add**. Kit adds the source at once, and **Undo** takes it back out. For a source with one skill and one suggested sphere, **Add** is the only tap after **Find skills**.

**Add** and **Use in** show a draft with **Apply** only when the change does more than you asked: a skill has a script or an executable file, a sphere that you did not tick gets the source through a linked sphere, another bundle in a sphere already loads a skill of the same name, or a list, an omp setting or an earlier deny keeps a skill off there. The draft names those effects first. If you pick rows or open another change while **Use in** prepares, its draft opens instead: close it, finish those, then select **Use in** again. **Move to Kit** from the skills CLI always shows its draft, because it moves the original install to the Trash. It starts with every sphere that gets the install now. The draft names each sphere that loses the skill and the source that the skill joins.

**Updates** in a source's details says what Kit does with a new version. Kit checks daily unless you have a draft open for that source.

- **Text only** is the default on the host where you added the source. Kit installs changes to plain text files (`.md`, `.markdown`, `.txt` and `.text`) by itself. It waits for you if a change affects a script, a link, file permissions or the front matter of `SKILL.md`, or removes a skill.
- **Everything** also installs scripts and other files and can remove skills.
- **Tell me** shows updates without installing them. This is the default on [another host](#use-the-kit-folder-on-another-host).
- **Off** stops both the daily check and **Check now**.

Even with **Everything**, Kit waits for you if an update offers new skills, moves a skill, conflicts with your edits or replaces the Git history. A skill's text gives your agents instructions: for a source that you do not trust that far, choose **Tell me**.

**Remove** in a source's details takes the source out of every sphere and out of Kit at once, and **Undo** puts it back. The line beside **Undo** names the spheres that lose its skills. A sphere where a list or an omp setting already keeps the skills off loses nothing. Kit keeps the source's files, so **Undo** restores them as they were. **Remove** shows its draft first when it does more than the details showed: a sphere that they did not show loses the source or still gets it, another copy of one of its skills takes its place, or the installed skills have local changes, are missing, or cannot be compared with their Git commit.

Kit removes an earlier version of a source once no session and no **Undo** needs it. It keeps a version whose files it cannot show to be the ones it installed, for example after an editor saved into it. The source's details name that folder. They say that it has local changes only when Kit found a difference. Kit cannot check a version that another host installed. Delete the folder when you no longer need it.

In a source's details, **Pin** or **Tracking** opens **Track a ref**. **Follow default branch** and **Pin commit** apply when you select them. A branch or tag that you type applies when you press Return, leave the field with Tab, select **Back** or close the sheet. If Git cannot find the ref, the cause shows under the field.

**Not read in 30 days** means Kit found no reads of that skill in the sphere's checked omp session records. It does not count reads outside those records. Select **Deny in** the named sphere to deny it there. The deny applies at once, as from the skill's cell, and **Undo** takes it back. The skill file stays in its bundle.

**New learned skills** shows skills that omp created or updated. They already work across projects. Move a skill to a bundle if only projects that use that bundle need it. To discard the skill, select **Delete**. Otherwise, select **Keep in Learned**. This clears the review entry and leaves the skill where it is. **Undo** in the foot takes it back. On the phone, each skill has one row with **Move…** and **Keep**. Hold the row for **Delete**, or tap it for the details. To handle several skills together, tap **Select**, tap the rows, then use the bar at the bottom. When Kit knows the sphere where omp learned the skill, the first button moves the skill to that sphere's bundle. The move applies at once, and the line beside **Undo** names the spheres that lose the skill. Kit shows a draft first when the move does more than that, for example when another skill of the same name then loads in a sphere.

**Faults** shows items that need attention. Each fault starts with the change that fixes it:

- **Turn on** removes `enabled: false` from a skill, a rule or an MCP server that its file turns off. It applies at once, with **Undo**.
- **Fix** opens a skill with a blank description, with the caret in **Description**.
- **Rename** opens a Lost item, with the caret in **Name**. The fault names the bundle whose item took the name, for example "Name taken by review".
- **Open line** opens a rule with a possible secret in the editor at that line. **Not a secret** hides the notice until the file changes.

You can dismiss a notice about a disabled item or a name clash. The entry returns when its file changes. **Undo** in the foot takes back **Dismiss** and **Not a secret**. On the phone, each item has one row with its reason, its fix and **Dismiss**. Hold the row for its other actions. To dismiss several faults together, tap **Select**, tap the rows, then select **Dismiss**. A fault that you cannot dismiss stays in the list. If Kit cannot read a file, select the notice to open it. That notice stays until you fix the file. On the phone, a single fault shows in **Needs you** with its fix when it is in the sphere in view. Touch and hold the line for its other actions. The details of an item also show its notices, such as **Open line** for a possible secret.

On the Mac, select a review control above the table. A control shows while its list has entries or is open. Select the lit control again, or press `esc`, to return to all items. On the phone, select **Review** on a line of **Needs you**. The review opens under a heading with its name and count. Tap × in the heading to return to all items.

## Use the keyboard

On the Mac, you can do each change in Kit without the pointer. In Simul, two things still need the pointer: the buttons that install or check Spheres for Kit, and the Kit folder's setup in **Settings**. The hints in the bottom row show the keys for where you are: the table, an open item, a sheet or a field with more than one line. `?` lists all keys. In Kit, no key acts while you type in a field.

**The table.** `j` and `k` move the cursor. `h` and `l` choose a sphere. The marked cell is the cursor's row in that sphere.

- `x` does what a click on that cell does: it denies, allows or gives the item. Where a click opens choices, `x` opens them.
- `o` opens the choices for that cell and changes nothing.
- With no sphere chosen, `x` and `o` only choose the marked sphere.
- `r` shows the faults, then the new learned skills, then all items. It skips an empty list, also one that **Find** empties.
- `a` opens **Add source…** and **Import from skills CLI…**. The arrows or Tab choose one, and Return takes it.
- `v` opens **Kit display**: grouping, the Shelf, **New bundle…** and **Recent changes**. The arrows or Tab choose, and Return presses. The Kit folder's setup is here only on the standalone Spheres page. In Simul it is in **Settings › Projects › Kit**, and takes the pointer.
- `x` and `o` do nothing while the list does not show the row, for example when **Find** matches nothing.

**Find.** Press `/`, type, and press Return. The cursor goes to the first match. When only one item matches, Kit opens it. An open item follows the cursor to that match.

**Controls.** Tab goes to the next control, and Shift-Tab to the one before. A ring shows the control. Tab walks the open item: its chips, fields, **Projects** and buttons. With no item open, Tab walks the buttons under the cursor's row, then the controls over the table (the Git control and the reviews), the bundle headings with **Update**, the notices under them, the chosen sphere's pane and the bottom bar. Press `esc` to close an item before you use those. Return or Space presses the control, and a field takes the caret. Tab in a field saves it and goes on. `esc` removes the ring first. `j` and `k` also remove it. The ring stays on its control when Kit reads the files again, and goes when the control goes.

**Sheets.** Tab stays inside the sheet.

- Return presses the sheet's main button, which shows `⏎`.
- Command-Return presses a red button, which shows `⌘⏎`.
- In a sheet of choices, the arrows move and Return takes a choice. The digits 1 to 9 take the row with that number. The own bundle of the sphere and the Shelf come first.
- Return does nothing in the first moment after a sheet shows, and a key that you hold down does not press twice.
- A key that closes a sheet does nothing more when it repeats at once.

`esc` closes the top layer, then clears a filter. It does not leave Kit.

On a Kit that another host manages, no key changes what agents get. Return alone does not press **Manage here**: press Tab to put the ring on it, then press Return.

## Use a bundle in one project

You can give new omp sessions a bundle without changing a sphere.
[ACP hosts](../reference/limits.md#acp-hosts) skip project bundles because several projects can share one process.

- When you make a new project, select **Use bundle…** [over its first message](new-agent.md#choose-what-a-new-projects-agents-get). The project has the bundle when its first agent opens.
- On the project page, select **Use bundle…** under **Kit**. Choose a bundle for the project's primary folder.
- In Kit, select **Use in project…** beside the bundle name. Choose a project folder.

On the project page and in Kit, check the folder and select **Apply**. Simul saves the [project entry](../reference/spheres-file.md#project-entries) in the spheres file.
It writes nothing in the project.

To remove the bundle from the project's list, select **Stop using** on the project page.
Other projects keep their choices. If a sphere or a parent folder also supplies the bundle, new agents still get it.

## Change a bundle

**Move to…** lists bundles and the Shelf. No sphere gets items on the Shelf. A learned skill cannot go to the Shelf. **Delete** ⌫ sends an item straight to the Trash, including a learned skill. **Undo** restores it to its original folder while the Trash still holds it. If you empty the Trash first, **Undo** says so and changes nothing.

To change several items, pick them first. On the Mac, select the ring beside an item or press Space. On the phone, tap **Select**, then tap chips to add or remove them. On the phone, one bar then stands in place of the rows at the bottom, with the count, Find, **Move to…**, **Delete** and **Done**. On the Mac, the bar has the count, **Move to…**, **Delete** and × (**Clear picks**). Find keeps the picks, so you can search, pick, and search again. In **New learned skills** the bar has **Keep** in place of Find, and in **Faults** it has **Dismiss**. On a narrow phone, the verbs show as icons. **Move to…** and **Delete** apply to the picks at once. The line beside **Undo** names what they do, for example "Move · 3 items → research · web, ops lose them". A draft shows only when the change does more than that, and closing it keeps the picks; they end when their change applies. A pick that Kit cannot move shows a stop mark, and **Move to…** and **Delete** act on the other picks. Kit moves or deletes at most 24 items together and refuses a pick after that. While items are selected, `x` and `o` do nothing. **Done**, × or `esc` ends selection without a change.

To deny an item for one sphere on the Mac, select its dot in that sphere's column. Select a denied cell to allow the item there again. On the phone, open the item, then select the sphere under **Who gets it**. A selected sphere turns the item off there, or on again if it was off. The cell or the chip shows the result at once, and its mark moves until Kit has made and checked the change, a few seconds. **Undo** takes it back. Cells that you select while a change runs wait their turn. A sphere that shows **Not allowed**, or a deny that a pattern sets, opens the choices instead. To use another list, select **Other list…** under **Who gets it**. It does not offer the `Off in` lists of other spheres or the lists of project entries.

**Allow in** a sphere opens the item in that sphere only:

- When a list that other spheres or project entries also deny closes the item, Kit removes the item from that list. Kit then adds the item to the `Off in` list of each other sphere and project entry that denies the list, so they keep the deny. The line beside **Undo** names them, for example "Allow notion in research · ops, clients keep the deny". To lift the deny for every sphere, open the cell's choices and select **Lift for every sphere using** *list*. Kit shows a draft for it first.
- When a restricted list closes the item, Kit adds the list's entry to the sphere's own restricted list `Allow in` *sphere*, and the sphere allows that list. For a pattern such as `skill:deploy-*`, the entry is the same pattern, so the sphere also gets the other skills that match it. Kit shows a draft that names them first.
- When Kit cannot make the change for that sphere only, the choices open with the reason. For example, a pattern in the list denies the item, or the sphere takes its denies from a template that also denies the list.

To give an item to a sphere that does not get it, select its empty cell on the Mac (a plus shows when you point at it), or its chip with a plus under **Who gets it**. A deny changes nothing in that sphere, so Kit offers what gives the item:

- **Also use BUNDLE in SPHERE** adds the item's bundle to the sphere. The count beside it names how many items come with the bundle.
- **Move to SPHERE's bundle** moves the item into the sphere's own bundle. Kit makes that bundle if it does not exist. The spheres that lose the item show beside it.

When only one of these applies, for example for an item on the Shelf, the tap applies it at once: an item on the Shelf moves. Each choice applies at once and the line beside **Undo** names its effect. **Undo** takes it back. A change that does more, such as a linked sphere that gets the bundle too, shows a draft first.

**Move to** a bundle for one item, **Delete**, a saved field, **Allow in** a sphere, **Other list…**, **New list**, **New bundle** and **Deny in** or **Allow in** a project work the same way. Kit shows a draft with **Apply** only when the change does more than you asked: for example, when the name matches a second file, when another sphere or project uses the same list, when the list is restricted, when omp did not check the project, when the moved item would not load, when a new name changes which lists match the item or which omp settings turn it off, or another item has that name, when another item of the same name loads in a sphere with a moved or deleted item, when a list or an omp setting keeps a moved item off where it goes, when a moved item loads under another name, when the change adds or removes a file that a sphere's marker names, or when other items change too. Kit checks every sphere for these, also a sphere with no project to check. A move or a delete takes items from the spheres that had them; the line beside **Undo** names those spheres, and that alone asks for no draft. The draft names the other effects first. The rest waits under **Details**.

omp cannot check a sphere's own `.agents` in its projects folder as it would be after a move into it. For a skill, Kit then reads the spheres file and omp's settings: the move applies at once when omp loads the skill now, every sphere with that bundle keeps it on and has no other skill of its name, and no setting or ignore file hides it there. A move of another item into that folder shows its draft.

Read a draft before you select **Apply**. Its first line says what changes. It also names the affected projects and shows the items that change in each. Projects with the same change or the same reason share one line. If Kit cannot check what omp loads for a project, the draft says **Not checked** and gives the reason once. When Kit could check a project before the change but not after it, Kit compares two estimates and marks the project's line **Estimate**. A count of items and tokens shows only when both counts come from the same kind of check. The projects and the counts wait under **Details**. A draft that restores the spheres file or changes a template shows them at once, and puts only the counts under **Details** when more than three projects have one. After the change, select **Undo** to reverse it. On the phone, **Undo** is one line above the sphere row until you do something else, then a history button in that row. While the keyboard is up for **Find**, the line and the sphere row give their room to the list.

## Take back a change

**Undo** stays until your next change. Closing the item, opening another item, `esc`, leaving Kit and a reload do not end it. No line asks you to keep a change. The line beside **Undo** names the change, the items, where they went and who loses them.

- A change that you turn back runs that change's **Undo**, in about a second: allow a cell that you just denied, turn a source chip back, or move an item back to the bundle it came from. Kit does this only while nothing that decides what loads has changed since. Otherwise it makes a new change.
- The history button beside **Undo** (**Recent changes** in **Kit display**) lists the last changes on this host, newest first. Each row has its own **Undo** and names every sphere that loses an item.
- An older change can be undone when no later change touched the same files or spheres file entries, and the files still hold what it wrote. In a list, only the same item counts: undoing the older of two denies in one sphere allows its own item and keeps the other. Otherwise the row says why, for example **Changed again by Move code-review → Beta**.
- **Undo** checks every step before it writes. If one cannot run, such as an occupied path or a folder without write access, it changes nothing.
- A change whose saved copy is gone, such as a skill that left the Trash, is not listed. Kit does not undo a change on a host that does not manage the Kit, or while a change waits for recovery.
- A change or an **Undo** that stopped part way, for example on another page or in a command that was killed, is listed first with **Recover…**.
- A change that would leave an older **Delete** or **Remove source** without **Undo** says so in its draft, and waits for **Apply**.
- **Move to Kit** closes after omp checks a project. Kit does this check by itself once your next change takes its **Undo**. After that, the list no longer offers it.
- **Dismiss**, **Keep in Learned**, **Not a secret** and **Not now** have their own **Undo** until your next change.

Kit's sheets have no **Cancel** button, and neither do Edit spheres and the folder move. Press `esc`, pull the sheet down on the phone or tap outside it to close the sheet. A sheet with a draft drops the draft. A form that holds text you type keeps it: **Add source**, **New list**, **New bundle**, **Set up Kit folder**, **Use existing Kit folder** and the bundle name in **Move to Kit**. Kit keeps the text for that form and its item. Open the same form again to continue. The form's button ends the draft. After a reload, Kit still has the last form that you closed; the text of **Add source** and of earlier forms is gone.

**New list**, **New bundle** and **Set up Kit folder** make what they name: press Return in the name or the path, or select **Create** or **Set up**. Kit applies the change at once, and **Undo** takes it back. While the form needs something, such as a name or an absolute folder path, the button is off and says why, and the field says so when it holds text.

## Set up a Kit folder

1. In Simul, open **Settings › Projects**. Under **Kit**, select **Set up…**.
   In Spheres, open **Kit display** and select **Set up Kit folder**.
2. Review the path. The default is `~/.config/simul/kit`.
3. Select **Set up**, or press Return.

Kit creates `bundles/` and `shelf/` at once, and **Undo** takes them back. If you have a Shelf, Kit shows a draft first: it moves the Shelf with its dates and Undo history when you select **Apply**.
The spheres file stays at its current path.

When the Kit folder has Git, select **Git** in the Kit headings to open the Git sheet. While something waits, **Commit**, **Push**, **Retry** or **Review** takes the place of **Git**; `simul kit git remote set URL --yes` then changes the remote. The sheets for **Retry** and for changes outside Kit, and a push that fails, also have **Remote and history**, which opens the Git sheet. Type the remote URL in **Remote**. Kit saves it when you press Return, select **Push** or the spheres file history, or close the sheet, and a check shows beside the label. A commit or a push that succeeds closes its sheet, and the Git state above the table names it. A failure or a possible secret keeps the sheet open. A web address with a sign-in name, or any URL with a password, shows its cause under the field as you type, and Kit does not send it to Git. Git signs in through its credential store or an SSH agent.

## Move a bundle to Kit

**Move to Kit** puts a sphere's bundle in the Kit folder, with the rest of your Kit and its Git history. Agents keep the same items.

1. Open **Kit display**. Select **Move bundle to Kit…**.
2. Choose one bundle. Kit names a path bundle after its folder. It asks for a name only when that name cannot be used. A bundle that cannot move shows why: it has no Kit items, or its items are links into another folder, such as a dotfiles repository. **Open** shows that folder, where you edit those items.
3. Kit checks what loads. When every sphere with the bundle keeps the same items and there is nothing else to tell you, Kit moves the bundle at once, and **Undo** puts it back. Otherwise it shows a draft: a sphere that omp could not check, an item that changes, a new attachment order, a file that stays or that the check does not read, a folder that Git or another tool owns, a file with extended attributes, which **Undo** cannot put back, or with an access control list that its folder and the Kit folder do not both give, a possible plaintext secret, a text file that Kit cannot read for secrets, or paths that Kit can change to **Also use**. **From** and **To** name the folders. **Moves** lists what goes into the Kit folder, and **Stays** lists what stays with the reason. A check mark says that agents get the same items. Otherwise the draft lists the items that change. **Not checked** names the projects and spheres that Kit could not check.
4. In a draft, select **Move**. Kit moves the items and the files that their providers import. It keeps other files in the original folder and puts links at the old paths.

**Details** shows the attachment order before and after. When another sphere lists the bundle by its path and omp loads the same items in the same order, Kit drafts the move with **Also use** instead of the path, and **Details** says so. If Kit cannot confirm that, the draft keeps the path.

Kit keeps a provider at its original path when it cannot move the provider with the files it uses: a file outside the bundle, a package, or a path that the provider builds at run time. A link in the bundle also stays where it is, and **Stays** says where it points.

If a file changes during staging, select **Stage again**. Kit does not overwrite that edit.
After Kit checks what omp loads, it removes an original only if its contents still match.
If an editor saved to an original after the swap, Kit keeps the file and shows its path.

After **Move**, **Undo** takes the move back until your next change. Then Kit checks what omp loads, one call after another, until omp confirms that a project gets the bundle, and closes the move. If a check cannot pass, Kit tries again on your next visit.

While **Move to Kit** is not closed, **Move folder** waits before moving the source.
Select **Keep** there to check the moving project first.
Review the move again after **Keep** or **Undo**.
At a terminal, use `simul kit done ID --project PATH --yes` to start with a particular project. Repeat the command to continue.
The Kit folder and the configured spheres file must stay outside the move.

## Use the Kit folder on another host

The host that sets up the Kit folder manages it. The spheres file records that host by its host ID, not by its name.
Copy the spheres file and the Kit folder to the other host. Leave out `secrets.sops.yaml`, `.git` and the host key.
On the other host, the Kit page says **This Kit is managed on** and the name of the managing host.
The page shows what omp loads, but it has no change actions while another host manages the Kit.
A Kit command that changes files stops there and names the managing host.
Make the change on the managing host, then copy the files again.
To manage the Kit on this host instead, for example when the other host is gone, select **Manage here**, or run `simul kit owner claim --yes`.
The other host stops managing the Kit once it reads this host's spheres file.
You cannot claim a copy that omp-devbox-sync delivers: change that Kit on its managing host.
For a private source, turn on **Use my Git login** in the source's details, or select it in **Add source** after a search fails.
The sheet lists the credential helpers from your Git config. They run with your home folder and can read the files in it.
If the list changes later, Kit asks you again. See [the limits](../reference/limits.md#kits-git-login).

The settings of a skill source stay on the host where you choose them: **Off**, **Tell me**, **Text only**, **Everything**, **Use my Git login**, a ref that you set later (a pin, a branch or a tag) and a skipped update.
Until you choose a setting there, a host that did not add a source has **Tell me**.
It shows updates and applies none by itself until you choose **Text only** or **Everything** there.
That host follows the ref that the source had when you added it, so set a later ref again there.
An item whose secret the other host cannot read shows **Secret not readable on this host**.
Kit secrets use post-quantum age keys (`age1pq1…`). A host that reads or writes them needs age 1.3 and sops 3.12 or later.

To link the other host to the copy, run `simul kit init --existing PATH` there with the path to the Kit folder.
You can also use **Settings › Projects › Kit › Use existing…** in Simul, or **Kit display › Use existing Kit folder** in Spheres.
The command makes this host's links into the Kit folder and lists the files or folders the host still needs.
It does not change the Kit folder, the managing host or a spheres file that this host has.
Without a spheres file here, it copies the one from the Kit folder's [spheres file history](../reference/spheres-file.md#spheres-file-history).
If this host already has a Shelf, Kit shows its items under **Local Shelf**.

A Kit folder from an older Simul does not name a managing host. For that folder, the command also
asks on a terminal whether Kit can change files in the folder.
Until you allow it, Kit cannot change the cloned files or a spheres file that links into the clone.

### Move a classic key

If a host's Kit key is a classic age key and the secrets file holds secrets, do not move the key away: each secret reads with it. The host key is `~/.local/state/simul/kit-age.txt` unless you set `XDG_STATE_HOME`. Start on a host that can read the secrets.

1. On each host that reads the secrets, make a new key next to the old one: `age-keygen -pq -o kit-age.new`.
2. On each host, put the new key above the old one:
   `cp kit-age.txt kit-age.old && cat kit-age.new kit-age.old > kit-age.txt && rm kit-age.new kit-age.old`
3. Do steps 3 and 4 on one host only: two hosts that each run `rotate` make two different files. In `.sops.yaml` in the Kit folder, replace each classic recipient with the public key of that host's new key.
4. In the Kit folder, set `SOPS_AGE_KEY_FILE` to the host key, then run:
   `sops updatekeys -y secrets.sops.yaml && sops rotate -i secrets.sops.yaml`

Then bring the changed `.sops.yaml` and `secrets.sops.yaml` to the other hosts: commit and push them, or copy them.

After this, Kit cannot undo a secret change that you made before it. Git keeps the old versions of the secrets file, which the classic key still opens. If that matters for a secret, change the secret at its provider.

## Share a bundle with another person

Share one bundle through its own Git repository. Keep your spheres file, Kit folder and host permissions separate.

1. Check the bundle for secrets, private paths and files that belong to another person.
2. Commit the bundle files to a Git repository that both people can read.
3. Ask the other person to clone that repository to a folder on their host.
4. Add the clone's path to the [sphere's `bundles` list](../reference/spheres-file.md).
5. Open Kit on that host. Check the bundle in each sphere that uses it.

A shared bundle can contain executable code. Check that code before you attach the bundle. Git access does not give Kit permission to change files on another host.
