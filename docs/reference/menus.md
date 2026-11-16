# Right-click menus

A right-click on an agent's card (every lane, and the card opened in place in
the projects view), on an agent's line in the projects view, on a project card
and on a past session's line opens a menu (0.25.0, Tern 0.9.9 `actions.menu`).
Since 0.27.0 a menu holds only what a click or a tap on the card, line or card
header does not already do (user, 2026-11-02: "I don't want menu items for
functions that are already easily accessible in the UI"): jump, reply, dismiss,
bring back, interrupt, resume, the plus, the older button, the restart pill and
folding are all one click, so they have no entry. A choice sends the same
action a click sends; its value names that card, project or session, never the
cursor's selection. Tern adds its own **Copy** at the end of every menu (the
text of the node you clicked).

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
| An agent's card or line | new agent in this project (the agents view only: the projects view's plus is on the card's header), review the restart (an idle agent on an older omp), copy the path, open a terminal here, open its folder in the git block, show its folder in the Files pane (0.100.5), copy the last message (when the agent has one), then for an omp at its prompt or working hand off the context, compact the context and this session on default / smol / slow (0.88.0; **Slash commands** above), then close the agent (red; its confirmation sheet) on a needs-you card and a parked agent's row only: the other cards have a × |
| A project card (its header and the space between its lines) | copy the path, open a terminal here, open in the git block, dismiss all that need you (two or more agents in its needs-you lane) |
| A past session's line | copy the session file's path, copy the path, then copy the resume command and open a terminal here |

A menu that would hold only its header is not attached (a working agent with no
folder; the unknown project with fewer than two agents that need you).

- **Open a terminal here** opens a shell tab in the agent's, project's or
  session's folder (`cx.layout:new_tab({ cwd })`, by the window half as the
  `terminal` action). The focus moves to the new tab; no notice says so. A folder that is gone gives an error toast.
- **Open in the git block** shows the project's folder in Tern's git block,
  as a tap on the card's git facts does; the menu entry also works while the
  git chip is off or the repo is clean, when the header has no facts.
- **Show its folder in the Files pane** (0.100.5) shows Tern's own Files pane,
  the file tree, with the agent's folder: the agent's pane comes forward and
  takes the focus, then the pane shows, and it lists the focused block's
  folder. This works outside a repository, where the git block entry refuses.
  A root you pinned in the Files pane stays pinned (Tern's own rule: unpinned,
  it follows the focused block); an agent of another window has no pane here,
  and the roster says `no Files pane: no pane … in this window`. The Files
  pane is Tern's own surface, so it shows only on a Mac or Linux/Windows
  desktop window, not on the phone, which runs no window half.
- **Dismiss all that need you** runs the ✓ of each needs-you card of the
  project (the agents leave the queue until their state changes; the panes
  stay open).
- **Copy the last message** copies the whole message when the roster can read
  it (an idle agent's transcript, or the full text an open card asked for),
  else the list's own copy, which is cut at 600 characters, and the dock says
  `Message copied (shortened)` (the one copy notice left: a cut message changes what a paste gives).
- **Copy the resume command** copies `cd -- <folder> && omp --resume <file>`,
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
