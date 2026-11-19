# Right-click menus

A right-click on an agent's card (every lane, and the card opened in place in
the projects view), on an agent's line in the projects view, on a project card
and on a past session's line opens a menu (0.25.0, Tern 0.9.9 `actions.menu`).
Since 0.27.0 the menus keep most one-click actions on the card, line or header
(user, 2026-11-02: "I don't want menu items for functions that are already
easily accessible in the UI"): jump, reply, bring back, interrupt, resume,
the plus, the older button, the restart pill and folding have no entry.
**Mark as done** now lives in the menu because the needs-you card's × closes
the agent; **Snooze** also lives here because a phone hides its header icon.
A choice sends the same
action a click sends; its value names that card, project or session, never the
cursor's selection.

Tern adds its own **Copy** to every menu that does not name one. It copies
all the text of the node you held: omp's title glyph, the title, the
reason's words such as `asks`, counts such as `· 4/6`, the step line. Each menu names that
row itself (0.156.0), at the end of its copy group (0.157.0; user,
2026-11-18: "can all the copy options be grouped?"), with the part it copies
(Tern 0.9.26 sandbox, 2026-11-18):

| You hold | The row | It copies |
| --- | --- | --- |
| A closed card | **Copy card text** | the whole card: the header and its preview or step lines |
| An open card's header (a crew's header, a member's header) | **Copy header text** | that header: glyph, title and age |
| An open card's cache line, context line or quick replies | **Copy cache line text**, **Copy context line text**, **Copy quick replies text** | that part only |
| An open parked card's body | **Copy body text** | that part only |
| A project card's header | **Copy header text** | its header: tile letter, name, cache state |
| A project card's other parts: the work line (provider and forge facts), a session being resumed | **Copy line text** | that line (0.157.1) |
| An agent's card opened in place in a project card, where it holds no field | **Copy card text** | the whole card |
| An agent's line or a past session's line | **Copy line text** | that line |
| A background row | **Copy row text** | that row |

It still copies the node's text: a plugin cannot remove Tern's row or
choose its text (a Stencil request is drafted). The plugin's own entries
(**Copy path**, **Copy last message**, **Copy resume command**) copy only
their one thing.

On a small pane the menus leave out the entries that act in the Mac window:
**Open terminal here**, **Open in git block** and **Show in Files pane**
(0.156.0; user, 2026-11-18). The phone runs no window half, so these opened
on the Mac, out of sight. The block cannot tell the phone from the Mac (one
view serves both), so a pane at most 77 columns wide or 26 rows high counts
as small, as for the phone's layouts. A Mac pane that small loses them too;
a pane beside a shell in a 1728 px window (about 107 columns) keeps them.

The text fields have no plugin menu around them (0.37.1): Tern opens the
innermost menu, so a card's menu on the card itself took the place of the
field's own menu (**Paste**) on a right-click and on a touch and hold (user,
2026-11-04: "When I long press on iOS in the field I get this broken copy
pop-up no paste option?"). The menu sits on each part of the card or project
card that holds no field: the header, the text, the context line, the quick
replies. Checked in a Tern 0.9.11 sandbox with a held touch: the reply
field, a dialog's own answer, the plus line and a card opened in place
opened Tern's field menu with **Paste**; the header, the text and the quick
replies opened the agent's menu.

| Where | Entries |
| --- | --- |
| An agent's card or line | the agent entries below, when their conditions hold |
| A background agent's row (in a closed window) | **Open terminal here** (not on a small pane), then **Copy path**, when its folder is known; **Copy row text** |
| A project card (its header and the space between its lines) | **Open terminal here**, **Open in git block** (not on a small pane), then **Copy path**, when its folder is known; **Copy header text**; then **Dismiss all that need you** with two or more agents in its needs-you lane |
| A past session's line | **Open terminal here** (not on a small pane) when the project's folder is known; then **Copy session file path**, **Copy path** (when the folder is known), **Copy resume command**, **Copy line text** |
| An option of omp's drawer in the open card (0.153.0) | **Add a note**, as omp's own option menu: the note field opens for that option |

A menu that would hold only its header is not attached, such as an unknown
project with fewer than two agents that need you; the copy row alone does not
count.

## Agent entries

The entries come in groups, in this order (0.140.0; split in 0.157.0): what
moves the card, then what opens somewhere else, then what copies, then omp's
context commands, then its models, and **Close the agent** last. A line
divides two groups. A label is a verb and its object, without articles.

What moves the card:

- **Snooze** shows for a needs-you agent outside a crew when its cache has
  more than two minutes left, and, when omp will compact the agent while idle,
  more than its wake before the compaction (7 minutes on a one-hour cache; see
  [omp's idle compaction](../guide/idle-compaction.md#snooze)).
- **Mark as done** shows for every needs-you agent and moves it to idle
  without closing its pane.
- **Wake: back to needs you** shows for a snoozed agent outside the needs-you lane.
- **Review the restart** shows for an idle agent on an older omp.
- **Restart it (Tern stopped drawing it)** shows for an undrawn omp agent
  outside the needs-you lane. It takes the place of **Review the restart**.
  A needs-you card already has a restart button.
- **Join parent's crew** shows for a spawned omp session that reports to you.
- **Leave crew (reports to you)** shows for a spawned omp session
  that does not report to you.

What opens somewhere else:

- **New agent here** shows when the agent has a folder, outside
  the projects view, where the project header already has a plus.
- **Open terminal here** shows when the agent has a folder, on a pane that
  is not small.
- **Open in git block** and **Show in Files pane**
  show when that folder has an absolute path, on a pane that is not small.

What copies:

- **Copy path** shows when the agent has a folder.
- **Copy last message** shows when the agent has a nonempty message.
- **Copy card text**, **Copy header text** or another part's row (table
  above) ends the group: Tern's own copy of the text you held.

omp's commands, for an omp at its prompt or working, while Tern still draws it:

- **Hand off context** sends `/handoff`. omp prepares the summary in the
  background without interrupting the response. **Compact context** sends
  `/compact` after the current turn.
- **Switch to** _role_ shows in a group of its own, with one entry for each
  role in omp's Ctrl+P cycle: the user's own roles in the order of omp's
  `cycleOrder` setting (0.147.0; omp's default is smol, default, slow; each
  omp's feed carries it since 0.149.0, `cycle`). It
  types omp's own model-cycle key (Ctrl+P, or the backward key when that is
  fewer presses) into the agent's pane, one press at a time, until the
  session is on the role, so omp records the role (0.146.0). It changes only
  this session. The label names the role first, then what it runs as,
  `model:effort` without the provider (`Switch to smol · zai-glm-5-3:auto`,
  `Switch to slow · claude-opus-5-5:max`); a role on the agent's own model
  with no effort of its own shows alone (0.147.2).
  The role the session runs on now has no entry (0.145.0): omp's recorded
  role while its model is the session's model, else the first role in omp's
  cycle order with that model, as omp's own Ctrl+P does. A session-only
  model pick does not claim a role, even if it matches a configured model.
  The menu offers every role in a cycle with at least two roles. omp cannot
  switch roles through a cycle with only one entry.

Last:

- **Close the agent** shows only on a parked agent's row in the idle lane.
  It opens the confirmation sheet and uses red text.

## What the entries do

- **Open terminal here** opens a shell tab in the agent's, project's or
  session's folder (`cx.layout:new_tab({ cwd })`, by the window half as the
  `terminal` action). The focus moves to the new tab; no notice says so. A folder that is gone gives an error toast.
- **Open in git block** shows the project's folder in Tern's git block,
  as a tap on the card's git facts does; the menu entry also works while the
  git chip is off or the repo is clean, when the header has no facts.
- **Show in Files pane** (0.100.5) shows Tern's own Files pane,
  the file tree, with the agent's folder: the agent's pane comes forward and
  takes the focus, then the pane shows, and it lists the focused block's
  folder. This works outside a repository, where the git block entry refuses.
  A root you pinned in the Files pane stays pinned (Tern's own rule: unpinned,
  it follows the focused block); an agent of another window has no pane here,
  and the roster says `no Files pane: no pane … in this window`. The Files
  pane is Tern's own surface, so it shows only on a Mac or Linux/Windows
  desktop window, not on the phone, which runs no window half.
- **Dismiss all that need you** marks each needs-you agent in the project
  as done. The agents leave the queue until their state changes; their panes
  stay open.
- **Copy last message** copies the whole message when the roster can read
  it (an idle agent's transcript, or the full text an open card asked for),
  else the list's own copy, which is cut at 600 characters, and the dock says
  `Message copied (shortened)` (the one copy notice left: a cut message changes what a paste gives).
- **Copy resume command** copies `cd -- <folder> && omp --resume <file>`,
  quoted for a POSIX shell (the command the resume tab runs). A live agent has
  no entry: the roster does not hold its session file.

Every label is this plugin's own text. An agent's, a project's or a session's
name appears only in the menu's dim header (the first line, 40 characters at
most), which Tern draws as plain text. No entry shows a key cap: the letter
verbs of the keys have none to show, since Tern draws a menu outside the
plugin's stylesheet and writes a letter in capitals. The copy entries put text
on the clipboard and pop one check over the row the menu came from (no
notice; the menu entry carries the row as `<row>|<text>`, `lib/fx.luau`). On a touch screen a **touch and hold** opens the same
menu, and the hold does not also tap what is under it (Tern 0.9.9; proven in a
sandbox with Tern's simulated touch, on a card and on a project card's header,
not yet checked on the iPhone). The iPhone now runs Tern 0.9.12.
