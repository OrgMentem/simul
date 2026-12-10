# Kit

Kit shows which skills, rules, MCP servers and subagents a new omp session can use. It also shows commands and executable providers. Kit reads the host's existing bundles. You do not need a Kit folder.

## Open Kit

- In Simul, open **Arena** and select **Kit** in **Projects | Kit**. Press `3` on the Mac.
- In Spheres, select **Kit** at the bottom of the block. On the Mac, **Spheres: Kit** also opens it from Tern's palette.
- In a sphere's sheet, select **View in Kit** to see that sphere.

On the phone, the Arena toggle returns to the page you last used. In Kit, use the arrows in the sphere row to see another sphere.

## Read what a sphere gets

The columns show spheres. The rows group items by bundle. Select a sphere to see its items first. Expand the last group to see items it does not get. On the phone, Kit shows one sphere at a time.

In a wide window, the pane beside the matrix lists each sphere's items and its context at the start of a session. Select a sphere to see what each bundle adds. In a narrow window and on the phone, select the info button for the same counts. A plus after a count means that an MCP server has no cached tools, so Kit cannot count it.

Use **Find** to look for an item by name, description or bundle. Use the display control next to Find to group by kind or hide the Shelf. On the Mac, `j` and `k` move through the items, `h` and `l` move between spheres, and Enter opens an item. While the pane shows an item, it follows the cursor.

![Kit shows the items in each sphere, grouped by bundle](../assets/screenshots/kit-wide-light.webp#only-light)
![Kit shows the items in each sphere, grouped by bundle](../assets/screenshots/kit-wide-dark.webp#only-dark)

![Spheres shows one sphere at a time in Kit on the phone](../assets/screenshots/kit-phone-dark.webp)

Each cell has one mark. The info button shows the marks. On the phone, a row shows the mark for the sphere in view, with the state's name unless the sphere gets the item.

| Mark | State | What it means |
| --- | --- | --- |
| Dot | | omp loads this item in the sphere's projects folder. |
| Slashed circle | **Denied** | A list closes every attached item of the same kind and name. The item sheet names the list and any other copies it closes. |
| Lock | **Not allowed** | A restricted list closes the item. Only an allow of the same glob opens a restricted glob. |
| Power mark | **Off in file** | The source file turns this item off. |
| Half dot | **Namespace** | omp gives the skill a different name. The item sheet shows the name. |
| | **Lost** | Another item with the same name wins. The item sheet shows its path. |
| | **Unknown** | Kit cannot check the item. The item sheet gives the reason. Kit does not run executable providers in the background. |
| | **Varies** | Kit needs a project folder to check what omp loads. |

In a bundle's heading row, a large dot marks the sphere's own bundle and a ring marks a bundle that the sphere also uses.

To check a different project, open the item. Enter the path on the host, then select **Check with omp**. Kit shows that result in the item sheet. It does not change the sphere's column or start MCP servers.

If Kit lacks the check for the host's omp version, it estimates reach. On the Mac, the headings row shows **Estimated reach**. Select it. On the phone, select **Get omp check** above the list. Kit names the version and shows the approximate size before you confirm the download.

## Inspect an item

Select an item to see its source, reach and startup context. Wide windows show the details beside the matrix. Narrow windows show them in a sheet. Kit has no context estimate for an MCP server without cached tools.

**Source owner** shows who controls a source. The first time Kit changes a plain folder, it asks you to allow that. It asks once for each folder on each host. Select **Allow** to continue with the change, or **Cancel** to drop it. For a source that Kit cannot change, open the source or use the owner's tool. In Simul, **Ask an agent** opens a draft. In Spheres, **Copy agent brief** copies the request. No agent receives the request.

Two review controls show what needs a decision: learned skills to file, and faults. On the Mac they sit in the headings row. On the phone they are round buttons in the sphere row, and the badge on each shows how many items wait. Select a control to see its list, and select it again to see all items.

Select **Leave as it is** on a learned skill to clear its entry. You can also leave an item that is off in its file, has a namespace or is lost. The entry returns when the source file changes. The faults list also shows scan notices, such as a file that Kit cannot read. Select a notice with a file to open that file. A notice stays in the list until its cause is fixed.

## Change a bundle

Open an item for its actions. Use **File in…** to put a learned skill in a bundle. Use **Remove** to put an item on the Shelf and **Delete** to move it from the Shelf to the Trash.

To move several items, pick them first. On the Mac, point at a row and select the ring that takes the place of its icon, or press Space on the item under the cursor. On the phone, tap the item's icon. Then select **Move to…**. In the sheet, the arrow keys choose a bundle and Return selects it.

To deny an item for one sphere on the Mac, select its dot in that sphere's column. Select a denied cell to lift the deny. Select the cell again to take the draft back. On the phone, tap the mark at the end of the row, then select **Deny** or **Lift deny**. The reach controls in an item's details also let you choose another list.

Read the draft before you select **Apply**. Its first line says what changes. It also names the affected projects and shows what changes in each. If Kit cannot check the reach, it labels the result as an estimate or unchecked. After the change, select **Undo** to reverse it.

## Set up a Kit folder

1. Open **Kit display**. Select **Set up Kit folder**.
2. Review the path. The default is `~/.config/simul/kit`.
3. Select **Review change**, then **Apply**.

Kit creates `bundles/` and `shelf/`. If you have a Shelf, Kit moves it with its dates and Undo history.
The spheres file stays at its current path.

## Give one bundle to Simul

1. Open **Kit display**. Select **Give to Simul**.
2. Choose one bundle. Kit checks for a different owner, occupied paths, links and open Undo entries.
3. Review what omp can load before and after. Kit names any unchecked reach.
4. Use **Switch to Also use** only if Kit offers it. Kit offers it when the check finds no change in reach or attachment order.
5. Select **Apply**. Kit moves the items and the files that their providers import. It keeps other files in the original folder and puts links at the old paths.

If an older Undo entry blocks **Give to Simul**, select **Review journal**. You can undo or close that entry.
Kit keeps a provider at its original path when it cannot move the provider with the files it uses.
The draft names that provider and the reason: a file outside the bundle, a package, or a path that the provider builds at run time.

If a file changes during staging, select **Stage again**. Kit does not overwrite that edit.
After a successful reach check, Kit removes an original only if its contents still match.
If an editor saved to an original after the swap, Kit keeps the file and shows its path.

While **Give to Simul** has an open Undo entry, **Move folder** waits before moving the source.
Select **Done** to check the moving project first. If Kit needs more time, select **Continue checks**.
Kit closes the entry when omp confirms that a project gets the bundle. **Undo** stays available until then.
Review the move again after **Done** or **Undo**.
At a terminal, use `simul kit done ID --project PATH --yes` to start with a particular project. Repeat the command to continue.
The Kit folder and the configured spheres file must stay outside the move.

## Use the Kit folder on another host

Copy the spheres file and the Kit folder to that host. Run `simul kit init --existing PATH` with the path to the Kit folder.
The command makes links and lists the files or folders the host still needs.
If this host already has a Shelf, Kit shows its items under **Local Shelf**.

On a terminal, it separately asks whether Kit can change files in the folder.
Until you allow it, Kit cannot change the cloned files or a spheres file that links into the clone.
To review the links in Kit, use **Kit display › Use existing Kit folder**.

## Share a bundle with another person

Share one bundle through its own Git repository. Keep your spheres file, Kit folder and host permissions separate.

1. Check the bundle for secrets, private paths and files that belong to another person.
2. Commit the bundle files to a Git repository that both people can read.
3. Ask the other person to clone that repository to a folder on their host.
4. Add the clone's path to the [sphere's `bundles` list](../reference/spheres-file.md).
5. Open Kit on that host. Check the bundle in each sphere that uses it.

A shared bundle can contain executable code. Check that code before you attach the bundle. Git access does not give Kit permission to change files on another host.
