# Simul changelog

## Changes in 0.338.2

- **Simul tells you when a new version exists.** Once a day, Simul asks
  GitHub for the newest version. It sends no data about you or your
  agents; GitHub sees your network address, as for any download. When a new
  version exists, a dot shows on the settings icon. Choose the icon.
  **Settings › Alerts › Updates** shows the release notes and an
  **Update** button. Simul never updates without your choice.
  See [Update or remove Simul](https://github.com/OrgMentem/simul/blob/main/docs/install.md#update-or-remove-simul).
- **Update installs the new version.** It pulls your release folder,
  checks the plugin ID and installs the new copy. The row shows each step
  and any error. If the omp feed changed, the row names the omp sessions
  to restart.
  Update checks first that your release folder sits on a published
  release: a folder with commits of its own fails before any download,
  and the download never names your own commits to GitHub.
- **You can turn the check off.** Turn off **Check for updates** in
  **Settings › Alerts**.
- **Answer a swipe deck with the arrow keys.** On an open card that shows
  omp's deck, `→` says yes, `←` says no and `↑` skips the card on top,
  `⌫` undoes the last card, and `⏎` at the tally sends the answers. As
  with every other dialog, the arrows answer the deck only after `⇥` gives
  the card the dialog keys; `esc` gives the keys back. `↓` still moves to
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
