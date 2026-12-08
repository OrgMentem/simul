# Simul and Spheres changelog

## Changes in 0.361.2

- Kit keeps a checked source and its warning when it refreshes; a changed
  source offers **Check source**.

## Changes in 0.361.0

- **Spawned agents name themselves.** An agent that another agent starts
  now gets a card title from its own task, with an icon and a short code,
  like a session you start. Before, it got no title, or a copy of its
  lead's title. Its first message no longer carries the lead's title.

## Changes in 0.360.3

- **The reply field stays above the phone's keyboard.** When the iPhone
  came back from another app or its lock screen while you typed a reply,
  the open card could sit under the card above it, with its field under the
  keyboard and no way to scroll. The card now fills the lane while you type,
  wherever the lane is scrolled.

## Changes in 0.360.2

- **The open card's foot is sharp on the Mac.** The lanes still fade into
  the nav row, but the cards stop above the fade. The open card's bottom
  edge and the next card's header no longer blur.

## Changes in 0.360.1

- **Hyper+A reaches Simul again.** Its chord moved to `⌃⌥⌘i`, because the
  Meetings hotkey also used `⌃⌥⌘o`. Reload Hammerspoon after you update.

## Changes in 0.360.0

- **Hyper+A opens Simul at the agent that needs you most.** The first card
  of **Needs you** opens, from any app and any pane. Read it, answer it or
  dismiss it, or press `⏎` to go to the agent's pane. The bar item's click,
  the layer's `j` and the widget's click do the same. `⌃⌥⌘j` and the
  layer's `p` still go straight to the pane.
- **Dismiss works in Simul too.** In an agent's pane, `⌃⌥⌘n` (the layer's
  `n`) dismisses the agent and then opens Simul at the next card. In Simul
  it dismisses the open card that needs you.
- Reload Hammerspoon after you update, so Hyper+A sends the new chord.

## Changes in 0.359.2

- **Closed sessions look like the other Idle rows.** Each row shows the
  project's mark, dimmed, then the title. The rewind icon shows only while
  the pointer is over a row, and the row tints. The fold line has no icon.

## Changes in 0.359.1

- **Kit can change your bundles.** Move, file in, remove, delete, replace,
  edit fields, deny and lift by sphere. Review the draft to see what agents
  will load before you apply it. Use **Undo** to reverse the change.

## Changes in 0.359.0

- **Closed sessions stay in Idle for a day.** The line at the foot of
  **Idle** now keeps each closed session for 24 hours, also after Simul
  reloads or Tern restarts. A session that closes during a reload shows too.
  The line is bold until you open it, **N more** shows every close, and
  **Clear** empties it. Closes from every window show there.

## Changes in 0.358.1

- **A sphere's folder shows where it is.** In the new-agent form, a sphere's
  projects folder with no sessions yet shows its path, such as `~/Projects`,
  in place of "Nothing yet".
- **Past sessions stay with their own folder.** omp keeps the sessions of
  folders such as `~/a-b` and `~/a/b` together. Simul now gives each session
  to the folder that started it, so Resume opens the right folder.

## Changes in 0.358.0

- The **continue** quick action is now **go**. It no longer shows on a card
  whose agent reports it is done. Its new state in the settings is
  *not done*. A saved list of actions keeps its old button until you edit it
  or restore the defaults.

## Changes in 0.357.1

- Kit looks like the approved design: dense grid, short labels, the same foot
  row in Simul and Spheres.

## Changes in 0.357.0

- **Start an agent in a sphere's own folder.** The new-agent form now lists
  each sphere's projects folder as a project card. The form ranks it like any
  other project: by the sessions you start there. A Focus hides it with its
  sphere, and a search finds it.
- **A typed folder over your projects is offered too.** When you type a full
  path, such as a folder that holds projects, the form now also shows that
  folder after the matching projects. Type `~` to start in your home folder.

## Changes in 0.356.1

- **A subagent's report no longer replaces your prompt in the card.** When
  a subagent reports to an idle omp, the card now keeps your prompt at the
  top and shows the reply as part of your turn. Before, the subagent's
  report took the place of your prompt. A message from another omp still
  shows its sender and text over the reply.

## Changes in 0.356.0

- **Spheres: Use Edit spheres with or without Simul.** Install Spheres from
  the same release to keep Edit spheres in Projects. Spheres also opens its
  own project board from the palette. Simul still groups projects by sphere
  without Spheres.
- **Projects follows a sphere edit from the phone with the Mac window closed.**
  After you save in Edit spheres on the iPhone, Projects shows the new grouping
  at once. Before, it kept the old group until a Mac window opened.

## Changes in 0.339.1

- **The Project and Layer labels sit in the centre.** On a phone, the lit
  half of the projects toggle now centres its word.

## Changes in 0.339.0

- **Simul tells you when a new version exists.** Once a day, Simul asks
  GitHub for the newest version. When one exists, a dot shows on the
  settings icon. Choose it to open **Settings › Alerts › Updates**, then
  choose **Update**. Simul never updates without your choice, unless you
  turn on **Install patches automatically**.
- **Run docs leaves a running docs server alone.** If the docs address
  already answers, **Run docs** opens it and starts nothing. A run shows
  its address and **Open** only when its page loads.
- **See what changed before you update.** **Settings › Alerts › Updates**
  shows when Simul last checked and lists up to three changes. Choose
  **Release notes** for more. **Skip** hides the dot for that version
  without hiding **Update**. Copies that need a manual update show
  the command with **Copy**.
  See [Update or remove Simul](https://github.com/OrgMentem/simul/blob/main/docs/install.md#update-or-remove-simul).
- **Keep your place through an update.** Simul keeps your view, open card,
  open settings and unsent drafts. Your agents keep running. If the omp
  feed changed, **Restart them** opens a review for the live omp sessions.
- **Install patches automatically.** Turn on this setting under
  **Settings › Alerts** to install patches while update checks are on.
  Simul waits while you write or have a sheet open. It does not retry a
  failed automatic install. Feature releases still need your approval.
- **Retry a failed update.** **Try again** checks again before it installs.
  **Install guide** helps when you need to update the release folder by hand.
  Simul checks that the folder sits on a published release before it
  downloads. It does not send your own commits to GitHub. If the new
  version does not start, Simul puts the old version back and shows why.
- **Update the Mac's copy from your iPhone.** Choose **Update** in
  Simul on the iPhone when you view the Mac's copy. The Mac does the work.
- **Choose whether to check for updates.** Turn off **Check for updates**
  under **Settings › Alerts** to stop the daily check. Simul asks GitHub
  for the public changelog only when it finds a new version. GitHub sees
  the version, your network address and the time of the request. Simul
  sends no credentials or data about you or your agents.
- **Answer a swipe deck with the arrow keys.** On an open card that shows
  omp's deck, `→` says yes, `←` says no and `↑` skips the card on top.
  `⌫` undoes the last card, and `⏎` at the tally sends the answers. As
  with every other dialog, the arrows answer the deck only after `⇥` gives
  the card the dialog keys. `esc` gives the keys back. `↓` still moves to
  the next card.
- **The bottom row stays put when Find opens.** Once you have learned the
  lane, card and `?` keys, the hints line under the row is gone. Before,
  Find, a reply field or a sheet brought the line back and the row moved
  up. On the Mac those hints now sit in the row's empty middle, and the
  line under the row shows only a notice. A window 640 px wide or less
  shows none. **Always** keeps the full line.

## Changes in 0.336.10

- **The first public release.** Simul is open source under the MIT
  licence. Follow the [install instructions](https://github.com/OrgMentem/simul/blob/main/docs/install.md)
  to install from the `release` branch. Each release has a `v<version>`
  tag you can pin.
- **What Simul does.** Simul shows which coding agents in Tern need you
  and whose warm prompt cache expires first. The Agents view sorts the
  agents into **Needs you**, **Working** and **Idle**. You can jump to an
  agent, reply from its card, answer its dialogs, and open or resume an
  omp session. The Projects view shows cards by project or by layer:
  agents, Git changes and other facts about each project. Spheres group
  projects, and Simul can follow the Mac's Focus.
- **Earlier changes.** See the [changelog history](https://github.com/OrgMentem/simul/commits/main/CHANGELOG.md)
  for changes before the first public release.
