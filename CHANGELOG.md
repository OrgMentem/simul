# Simul changelog

## Changes in 0.336.10

- **Sheet agent lines put their dim text at the right edge.** The title
  takes the free width, so the restart review's current omp version (and
  the project or window in other sheets' agent lines) lines up in a column.

## Changes in 0.336.9

- **The restart review is wider on the Mac.** It uses Tern's middle
  overlay width (`md`) instead of the small one, so agent titles wrap
  less. Other confirmations keep the small width; the phone keeps its
  bottom drawer. Checked in a fixture sandbox at 1280 × 860 and 760 × 900.

## Changes in 0.336.8

- **Settings keeps its Mac sheet while the phone holds the pane.** Simul
  picks a drawer or a side sheet from the pane's size, and the pane has
  the phone's size while the iPhone holds it. The Mac then drew Settings
  as a drawer across the full width of the window. A Mac-size window now
  draws that drawer as the 560 px sheet on the right; the phone keeps its
  drawer, upright and on its side. Checked in a fixture sandbox with a
  390 × 844 web client holding the pane.

## Changes in 0.336.7

- **The restart review is quieter.** The target omp version shows once,
  above the list, as "Target: omp X". Each line shows only the agent's
  current version ("omp 18.18.2", was "omp 18.18.2 → 18.18.3"), so the
  title gets more width. Idle lines lose their lamp: every line there was
  idle. A line for an agent Tern no longer draws keeps its lamp when it
  works or waits.

## Changes in 0.336.6

- **The phone tour's Find step shows the search icon.** It said "Tap
  Find", but the phone's row shows Find as the magnifier alone (the word
  is hidden there). It now says "Tap 🔍 and type…" with Tern's `search`
  icon. The Mac step keeps "Press / to open Find": the Mac row shows the
  word. Checked in a fixture sandbox on the phone.

## Changes in 0.336.5

- **Tour steps show the icons they name.** Four steps now draw the
  control's own icon in the line: Edit spheres' first step ("Select ✎ to
  edit it") and its Suggestions step ("A dashed chip with 💡"), the
  Mac tour's Find step ("Select 👁 to choose which spheres to show",
  was "the eye icon") and the phone tour's New agent step ("Tap ＋", which
  was a full-width glyph and now is Tern's `plus` icon). Both tours draw
  their copy with one helper (lib/tour.luau `Tour.body`). Checked in a
  fixture sandbox: wide dark and light, and phone.

## Changes in 0.336.4

- **Return sends on the Mac again after you use the phone** (user,
  2026-12-04: "enter on mac was meant to send, but it now gives me new line
  instead"). Tern gives the pane the size of the device that used it last.
  When the iOS app went away by a timeout, the pane kept the iPhone's
  landscape size (85 × 21) with only the Mac attached, so the Return key's
  **Auto** guess took the Mac for the phone and added a line. For the Return
  key, a phone's size now counts as touch only while `tern inspect` lists a
  client that can be a phone (the iOS app, or a web client). Simul looks
  every ten seconds, every 1.5 seconds while a pane has a phone's size and
  no phone was found, and at most once a second while keys or taps come at
  a phone's size (lib/return_key.luau). A look that fails leaves the size
  guess. A look that changes the Return key redraws the card, so the key
  hint matches what ⏎ does. The phone layouts
  still follow the pane's size. When the phone comes back with the size it
  left, Return on the phone can send for about two seconds. Tests:
  `tests/return_key.test.luau`. Checked in a fixture sandbox in a 160 × 22
  Mac window: Return added a line before the change, and opened the send
  choice after it; with a web client attached, Return added a line. The
  real iPhone was not checked.

## Changes in 0.336.3

- **The tour shows the fold control's icon.** The first step of the Edit
  spheres tour now ends "first fold the spheres with ⌄", with the same
  chevron icon that sits beside each sphere's name, so you know which
  control folds. The word stays "fold", as in the control's own title
  (**Fold acme**) and the guides. Checked in a fixture sandbox at wide
  dark and light, phone and phone on its side.

## Changes in 0.336.2

- **An ask card shows the text before a field outside a fieldset** (user,
  2026-12-04, phone shot: the card showed only "Your sentence" and its
  field). The form was a `<p>`, a `<ul>` of four ideas and one textarea,
  with no `<fieldset>`. omp 19.4 draws such loose content in the group of
  the field after it, not in the card's intro (html-form/layout.ts
  `formLayout`), and the card took a field's context from the form only
  inside a fieldset. Now loose content leads the field after it, and the
  context after a group's last field (a fieldset's tail, a section of text
  alone) shows after that field (lib/form.luau `Field.after`). Tests:
  `loose content leads the field after it` and `card: a loose form's text
  and list lead its first field, its closing text follows the last`; a
  parse of the real form gave the `<p>` and the four ideas as its field's
  lead. The card was not looked at in a sandbox.

## Changes in 0.336.1

- **The Edit spheres tour tells you how to sort spheres.** Its first
  step now adds: "Drag its header to sort. To move a sphere far, fold the
  spheres first." A sphere header shows no grip, so the tour is the one
  place in Simul that says it can be dragged. Checked in a fixture
  sandbox: the tour card fits at wide, narrow, phone and phone on its
  side.

## Changes in 0.336.0

- **The sphere sheet no longer moves the sphere** (user, 2026-12-04: "i
  dont like the ui. i also found i can collapse a sphere then drag
  successfully"). 0.335.0's place row (**↑** **↓**, `⌥↑` `⌥↓`) is gone.
  Drag a sphere's header to sort spheres; fold the spheres first to bring
  a far place onto the screen, since a drag does not scroll the list.

## Changes in 0.335.0

- **Move a sphere from its sheet** (user, 2026-12-04: "how do i sort
  spheres? maybe hold and drag, but that wont work on iOS because i cant
  hold and scroll"). The pencil on a sphere's header opens its sheet,
  which now shows the sphere's place (**3 of 7 · after public**) with
  **Move up** and **Move down**, also `⌥↑` and `⌥↓`. The moves change the
  sheet's draft only; **Save** writes them with any other change in the
  sheet, as one **Undo** step. A drag could not reach a place off the
  screen, and Tern before 0.9.32 has no drag, so this is the way to sort
  spheres on the phone. If another editor changed the order since the
  sheet opened, **Save** refuses and the file stays as it was.
- Proven by `tests/spheres_mode.test.sh` (moves, ⌥↑ ⌥↓, the place text,
  Save with a rename as one Undo step, a changed order refused) and in a
  fixture sandbox at wide, phone and phone on its side. The iPhone itself
  was not checked.

## Changes in 0.334.0

- **A lit toggle shows its icon when its word has no room** (user,
  2026-12-04: "omit text labels on the active toggle when no space, and
  show active icon instead"). In the row's two toggles, the lit half's
  word (Needs, Working, Project, Layer) was cut with an ellipsis
  ("Projec…") once the row got tight. Now the word shows whole, or, when
  it does not fit, the half shows its icon instead (the folder, the
  columns, the bell, ✳) on its lit pill. A lit Working half shows the still
  ✳, not the spinner.
- Proven by `tests/row.test.luau` and in a fixture sandbox with a kept
  filter, dark and light: at 402 px the words Project and Needs showed;
  at 376 and 340 px the lit Projects half showed the folder; at 340 px
  a lit Working half showed ✳. The iPhone itself was not checked.

## Changes in 0.333.1

- **A kept filter no longer pushes the row off the screen** (user,
  2026-12-04: "can i stop the filter from pushing navbar elements off
  screen?"). On a phone, Find holding a filter kept 120 px and never gave
  way: the row filled a 402 px screen exactly, so any narrower one (the
  iPhone draws Simul at about 376 px) pushed the lane toggle past the
  edge. The two toggles now give up their side room first, then the
  filter shrinks, down to its funnel and ×, with its text cut by an
  ellipsis. The row fits down to 340 px.
- Proven in a fixture sandbox (Controls side Left, Projects, filter
  `sim`): at 402, 376 and 340 px every control sat inside the row, and at
  376 px the filter kept `sim` whole. At 320 px the row still runs 20 px
  past the edge. The iPhone itself was not checked.

## Changes in 0.333.0

- **Run is on agent card menus too** (user, 2026-12-04: "i dont see a run
  menu?" after holding an agent card's header, then a choice to add it
  there). An agent's menu, in Agents and on its line in
  Projects, has its project's Run entries after **New agent here**. It
  uses the project's folder: the main checkout for an agent in a
  worktree, as the project card does.
- **The phone's Run entries are shorter.** On the phone they stand in the
  menu itself with their verb (**Run docs**, **Open docs**, **Stop
  docs**), with no Run heading and no separator, and only the Run row's
  commands; **⋯ N more** on the Run row lists the rest. In Tern 0.9.42's
  phone shell a menu taller than the screen did not scroll: an agent's
  menu with four role switches, one command and two runs under a Run
  heading lost its last switch below the screen, and the shorter form kept
  it in view.
- Proven by `tests/run_layer.test.luau` and `tests/menus.test.luau`, and
  in a fixture sandbox: on the Mac, an agent card's Run › dev started the
  server; in the 390 × 844 phone shell, a hold on the same card listed
  Run build, Open test, Stop test, Open dev and Stop dev with every role
  switch in view, and Open dev opened the page. The iPhone itself was not
  checked.

## Changes in 0.332.0

- **A project's commands in its header menu** (user, 2026-12-04: "make a
  projects run commands accessible via the header hold menu (under a Run
  submenu?)"). Right-click a project card's header on the Mac: **Run**
  is a submenu of the commands that do not run, the Run row's first, then
  **Open** and **Stop** for each run that goes, then **Add command…**.
  Touch and hold it on the iPhone: the same entries, without Add (Tern's
  prompt opens on the Mac), show under a **Run** heading in the menu
  itself, as Tern 0.9.42's phone shell opened a submenu off the right edge
  of the screen. It shows this window's runs only, and it works with the
  Run layer off too. Proven by `tests/run_layer.test.luau` (the entries,
  and each choice's record to the window), `tests/menus.test.luau`, and a
  fixture sandbox: on the Mac, Run › dev started the server and Run › Stop
  dev stopped it; in the 390 × 844 phone shell, a hold on the header
  showed the Run heading and its commands.

## Changes in 0.331.5

- **Open on a run takes a tap on the iPhone** (user, 2026-12-04: "works,
  but id like to be able to tap the link in simul"). The phone drew the
  Run layer's **Open** without a tap, as it does a provider's `open`,
  which opens a file in the Mac's editor. The Run layer's Open asks the
  Mac to open the run's page, and the iPhone shows that page too (0.331.3),
  so the button now takes the tap. A provider's `open` and `link` still
  take none. Proven by `tests/layer_cards.test.luau` and
  `tests/layers.test.luau`; not yet tapped on the iPhone itself.

## Changes in 0.331.4

- **Notices for Tern's CSS.** `THIRD_PARTY_NOTICES.md` names the rules in
  `styles/askcard.css` and the `.ar-mk-tbl` table rules in
  `styles/cards.css` that repeat Tern's built-in stylesheet. The MIT
  licence does not cover them.
- **The new-agent screenshots show the fixture's folder.** The project
  header in `new-agent-project.png` and `phone-new-agent-project.png` reads
  `/tmp/simul-fixture-projects/demo-app`.

## Changes in 0.331.3

- **Open shows the docs on the iPhone too** (user, 2026-12-04: "when i
  tap the serve link a browser block opens to a blank page on ios, but
  its the docs page on my mac"). `zensical serve` answers `/` with a
  redirect to `/simul/`. The Mac's browser follows it; the iPhone loads a
  host's `localhost` page through Tern's link and shows a blank page
  instead. **Open** now follows the redirects on the Mac first (`curl`,
  at most 3 seconds) and opens the page they lead to. A redirect off this
  machine, or no answer, opens the run's own address as before. Proven:
  on the iPhone, `localhost:8000/simul/` showed the docs where
  `localhost:8000` was blank; `tests/run_layer.test.luau` covers the
  four outcomes. A link inside the page that redirects can still be blank
  on the iPhone.

## Changes in 0.331.2

- **Simul stays below the iPhone's status bar.** With **Hide Tern top
  bar** on, Tern 0.9.42 for iOS put the roster under the clock and the
  notch. Simul now starts the pane at the height that Tern gives for the
  status bar. An older Tern app shows no change.

## Changes in 0.331.1

- **The tests pass in any shell.** `tests/feed-writer.test.ts` clears
  `SIMUL_START_MODEL` and `SIMUL_START_THINKING` before it loads the omp
  extension. A shell in a session that Simul started on a model no longer
  fails it.

## Changes in 0.331.0

- **Ready for a public repository.** Simul has an MIT licence and
  third-party notices for the code it adapts from Collie,
  herdr-cache-alert and omp. The README and the docs link to
  `OrgMentem/simul`.
- **`tools/publish-release` publishes to that repository.** It checks the
  source and package trees for private strings and secrets, reads its
  inputs from the release commit, and builds only on the public history it
  expects. `--preflight REV` checks a commit and publishes nothing.
- **New screenshots.** Every image in the docs comes from the synthetic
  fixture in a public copy of the tree, with the Tern account picture
  masked.
- **Synthetic fixtures and tests.** Fixtures, tests and comments use
  made-up projects, paths and data in place of captured ones.

## Changes in 0.330.0

- **A shorter folder-move sheet.** The sheet is titled **Move** and the
  project's name, with the parent folders the move goes between. The agents
  that stop and resume show as chips; the ⓘ beside them says what happens
  to them. **Simul changes** and **You change after** list paths without
  icons, and links, worktrees and long file lists fold into one row each.
- **The checks show while they run.** The sheet keeps its layout while
  Simul checks the move: **omp history** shows at once, and **Links and
  worktrees**, the layer providers and the file search each show a spinner
  until their check ends.
- **Search longer.** When the file search runs out of time, **Not searched
  in time** comes first under **You change after**, and **Search longer**
  runs the search again with 15 seconds.

## Changes in 0.329.0

- **Approve a settings change from the card** (user, 2026-12-03: "why am
  i getting the 'answer in its pane' issue again?"). The CONT agent waited
  on omp's approval of its `cfg://` write: "💾 Your agent wants to save
  `features.unexpectedStopDetection` to your config", with **Always for
  this session**, **Allow once** and **Deny**. That is omp's selector, not
  an `ask`, and Simul did not read it, so the card said `Answer in its
  pane`. The card now shows the question and its options, and a tap or
  `⌃1`–`⌃3` answers it. The same goes for an omp extension's
  `ctx.ui.select` and `ctx.ui.confirm`. omp draws the selector in two
  shapes, and Simul reads both: without `ask.timeout` (omp's default) a
  picker in the pane's layer, which Simul now reads after the dock and
  omp 19's card; with a timeout a card in the dock. Proven with a real
  omp 19.4.1 in a Tern 0.9.42 sandbox: a click on **Deny** in the picker,
  `⌃2` (**Allow once**) on the card and a phone tap on **No** of a
  confirm each reached omp. The rows take no note. Limit: omp's tool
  approval (approval mode) still says `Answer in its pane`.

## Changes in 0.328.1

- **Fix: the Mac keeps its layout after you use Simul on the phone**
  (user, 2026-12-03: "sometimes when i use simul on ios, on my mac it
  shifts the working lane under the needs you lane, with the idle lane on
  the right"). Tern gives the pane the width of the device you used last.
  A plugin reload while the phone held the pane started Simul at the
  phone's width, and a wide Mac pane drew the two-column layout until the
  Mac reported its own size again. A key, a click or a resize did that; a
  scroll did not, so the layout stayed while you read. Simul now saves the
  Mac's size and keeps it over a reload. Proven in a fixture sandbox on
  Tern 0.9.42, with Tern's web client at 390 × 844 holding the pane through
  a reload: before, Working moved under Needs you; after, the three lanes
  stayed. `tests/desk_size.test.sh` runs the same reload on the roster.
  If the phone holds the pane while this update loads, press a key or click
  in Simul on the Mac once. Limit: a Mac pane narrower than about 500 px
  (65 columns) or shorter than about 400 px (25 rows) keeps the layout of
  the last larger one over a reload too; before, a reload gave it the
  layout of its own width.

## Changes in 0.328.0

- **The folder move searches where a move can break first.** The search for
  files that name the old path now starts outside the folder: `~/.config`,
  your dotfiles, LaunchAgents, the chezmoi source and other projects. It
  checks the folder itself last, and each place gets a share of the time,
  so a large folder no longer stops the search before it reaches your
  settings.
- **One row for the folder's own history.** The sheet counts the files
  inside the folder that name the old path, such as notes and logs, in one
  row. It still lists each settings and manifest file inside the folder.
- **The agents show at once.** The move sheet names the agents that stop
  and resume as soon as it opens, before its check ends.

## Changes in 0.327.0

- **Agents can reopen a session.** The `simul_spawn` tool takes `resume`, an
  omp session id. It opens that session in a new pane with `omp --resume`,
  and Simul records who opened it and whom it reports to. The prompt is
  optional then. The tool refuses a session that is already open in a pane.
- **The spawn guard lets a resume pass.** A bash call that starts omp with
  `--resume`, `-r`, `--continue`, `-c` or `--restore` in a Tern pane is no
  longer blocked.

## Changes in 0.326.0

- **A roomier Edit spheres bar on the phone.** With no picks, the bar shows
  only **Find**, **Done** and **Undo**. With picks, it shows **N picked**
  (tap it to clear them) and where they can go; **Done** hides until you
  finish. During a drag it shows the spheres you can drop on.
- **One button for many spheres.** With more than three spheres, the phone
  shows **Move N to…**, which opens the list of spheres.
- **The ⓘ moved to the top.** It now sits beside the sort control, on every
  size, with **Show the tour** inside.
- **Clear picks with one tap.** **N picked** in the bar clears the picks, or
  the draft, as esc does.

## Changes in 0.325.5

- **See the spheres tour again.** The ⓘ in the Edit spheres bar now has
  **Show the tour**, which starts the tour from its first step.

## Changes in 0.325.4

- **The spheres tour shows what it points at.** On a phone, its card covered
  a chip near the bottom of the board. Each step now scrolls its chip or
  button to the top, above the card.

## Changes in 0.325.3

- **The ⓘ in Edit spheres opens again.** Its box opened below the screen;
  now it shows above the bar, across its width.

## Changes in 0.325.2

- **No more ⓘ on sphere rows.** Its box spilled off narrow screens, and the
  pencil already shows the bundle, "Also use" and lists.

## Changes in 0.325.1

- **A typed answer stays yours.** Typing `yes`, `done` or `not now` as a
  written answer no longer turns it into a preset that the request did not
  offer. "Your call on the rest" still keeps a recommended answer.
- **Every quoted request is marked.** When two requests quote the same
  words, Simul marks each place in the reply, not only the first one.
- **Form cards follow omp.** When the agent's pane changes a field that
  you did not touch, the card shows the new value and its error. Your own
  edits stay, a tap that changes nothing does not hold a field, and Review
  keeps the answers from the other tabs. A closed card's header shows the
  card's own answers.
- **Two Tern windows no longer disturb each other.** With Simul open in
  two windows, a form's tab move, an open fold in a card, the layer cursor
  and the Health and Context checks in one window no longer change the
  other window.
- **Faster moves in cards by layer.** `j` and `k` no longer redraw the
  whole view to find the next row.
- **The model list comes back after a reload.** The model picker in the
  new-agent form fills in again after Simul reloads and keeps your search
  and choice. Enter picks only a model that the list shows.
- **Stored model prices survive one bad entry.** One damaged entry no
  longer drops all the stored model prices.
- **omp keys written as YAML lists.** Simul reads omp key settings written
  as a YAML list, with one key on each line or a list over several lines.

## Changes in 0.325.0

- **Folder moves can update paths in layer providers.** The preview shows
  which files each provider will change. Rumen can update project paths
  and hold the folder move while an affected run is active.
- **See what still needs attention.** The preview shows manual steps from
  providers such as kata and names chezmoi sources to update. After the
  folder move, retry a failed provider change or hold release from its check.

## Changes in 0.324.6

- **A card shows its own agent's session.** omp keeps the sessions of
  folders such as `a:b` and `a-b` together. Simul now reads which
  folder each session ran in, so a card no longer shows the other
  folder's session.
- **Pins keep a folder move.** With Simul in one Tern window, a pin,
  unpin or move up made while a folder move finishes no longer puts the
  pins back at the old place. A pin sent twice changes nothing.

## Changes in 0.324.5

- **Simul follows a named omp profile.** When omp runs with a named
  profile, Simul, the Hindsight layer and the installers read that
  profile's settings and sessions.
- **An agent in a folder with `:` in its path has a cache state.**
  Simul now finds that agent's sessions, so its card no longer shows the
  cache as unknown.
- **Pins stay on a project after a folder move.** The moved project
  shows its pinned commands. A later pin, unpin or move up no longer
  puts back the pins of the old place.
- **Token counts near a unit read in the next unit.** Simul shows
  `1M`, not `1000k` or `1000K`, and `1B`, not `1000M`.
- **Forge reads a Forgejo or Gitea on its own port.** For an `https`
  origin with a port, such as `:3000`, Simul asks that port and its
  links open there. Put the token for that port in a file named
  `<host>:<port>`. Simul does not send the token for the host to
  another port.
- **A comment in omp's keybindings file is no shortcut.** In
  `app.thinking.cycle: shift+tab # cycle`, the new-agent form now
  takes only `shift+tab`, as omp does.
- **The model list tries again sooner.** When `omp models` fails or
  times out, Simul reads it again 30 seconds later, not 10 minutes
  later, the next time you open a model picker.

## Changes in 0.324.4

- **A move back no longer asks you to review it again.** Just after a
  folder move, Simul could ask **Review it again** for a move back,
  because the project list still named the old place.

## Changes in 0.324.3

- **Move folder works when other projects hold large tool folders.**
  The search for links in other projects skips Python virtual
  environments, `node_modules` and tool caches, and ⓘ **Where Simul
  searched** names what it skipped. Simul still searches all of the
  folder that it moves.
- **A file that Simul cannot read is no longer a check after the
  move.** ⓘ **Where Simul searched** lists it.

## Changes in 0.324.2

- **An agent that starts again in a new pane keeps its card.** Simul
  could fail to carry the card's lane, crew and messages to the new
  pane. A folder move then waited at **Simul checks its agents and
  runs**. After this update, Simul finds the agent in its new pane and
  finishes the folder move. It does not start the agent a second time.
- **A folder can move back to a place it left.** Simul refused the move
  with "could not check every link and worktree" when a project that
  Simul still knew of no longer existed, such as the folder's old place.

## Changes in 0.324.1

- **Move folder works while other agents work.** The sheet asked
  **Review it again** on each confirm when other projects' agents
  started or stopped, or when the search found other files. Now it
  asks again only when what Simul changes is different.
- **The search for the old path finishes sooner.** It skips logs,
  databases, session stores, caches, binary files and inactive app
  releases. The sheet names a file that it could not read and a folder
  that it did not finish.
- **Move folder stops before it can break a link.** If Simul cannot
  check every link and worktree that the folder move changes, the sheet
  names the folder and does not offer the move.

## Changes in 0.324.0

- **Move a project folder into its sphere's projects folder.** Open
  **Checks** from the project page or from the bulb in **Edit spheres**.
  Review what Simul changes, what sync tools copy or remove, and what
  Simul leaves for you. Simul waits for working agents and resumes
  their sessions at the new path. After the folder move, **Checks**
  shows the work that still needs attention.
- **Folder moves clear Undo in Edit spheres.** **Move to…** still
  changes a project's sphere without moving its folder on disk.

## Changes in 0.323.0

- **Edit spheres in Projects.** Pick projects or drag them to a sphere
  or **Other**. Add auto-adds from a card's signals or from suggestions.
  Open a sphere's sheet to change its projects folder, bundles and list
  choices. Simul asks **Allow again?** if an edit might lift a deny.
  Use **Undo** to take back an edit. Moving a card leaves its folder on disk.
- **Discovery shows active Git repositories.** Choose **7 d**, **30 d**
  or **Off** in Settings → Projects. Discovery defaults to **Off** unless
  you already enabled repositories for a sphere, in which case it starts
  at **30 d**. Expand **N repositories** in **Other** to see its folded cards.
- **Settings → Projects has fewer sphere rows.** **Edit spheres** replaces
  the rows for adding, naming, ordering and deleting individual spheres
  and editing their folders. **Discovery** replaces the per-sphere
  repository switches and the repository inclusion lists. The setup
  prompt, **Sphere source** and the default sphere for new projects stay.

## Changes in 0.322.0

- **The working stream shows messages to subagents as messages.** omp
  agents message their subagents through `agent://` addresses. The stream
  showed these as file writes, such as "Writing Access", with the address
  as the input. Now a line says **Messaging Access** and opens to the
  message text. Messages sent one after another share one line, such as
  **Messaging Access, Signals, Mode**. A plain "Delivered to Access."
  result stays hidden. A queued, partial or failed delivery still shows.
  Folds count messages, not edits, and a message no longer counts as a
  changed file. See [Read the working stream](docs/guide/agents-view.md#read-the-working-stream).

## Changes in 0.321.0

- **Spheres group your projects.** Find them under Settings → Projects →
  **Spheres**, with **Other** for projects in no sphere. Use
  **Open spheres**, **Change shown spheres** and **Close spheres**.
  See [Shown spheres and Focus](docs/guide/spheres-and-focus.md).
- **Simul keeps spheres in a new file and converts the old one once.**
  The spheres file is `~/.config/simul/spheres.json`
  ([The spheres file](docs/reference/spheres-file.md)). At its first
  start, Simul converts your v1 file into it and keeps the old file
  unchanged. It reports anything it could not convert. A sphere takes
  projects from its projects folder, from auto-adds (a folder, a Git
  remote or a marker file) and from projects you place by hand. Each
  project shows in one sphere. For now, change auto-adds, placements and
  lists with `simul edit`.
- **Spheres allow or deny lists.** A list can hold models, providers,
  tools, MCP servers, skills, agents and extensions. A sphere allows a
  restricted list or denies any list, and a deny always wins. omp refuses
  a denied tool and hides it from the agent.
- **Use `simul` to work with spheres from the shell.** Set `SIMUL_SPHERES`
  to change what a session gets. The omp extension is `simul-spheres.ts`.
  Link both with `sh "$release_dir/spheres/install.sh"` ([Spheres in
  omp](docs/guide/spheres-in-omp.md)).
- **Simul skips start models that the loaded sphere policy denies.** With no
  policy loaded, Simul sets the requested start model as before. If the
  policy denies every requested choice, the session starts on omp's current
  model. The policy switches to an allowed model before the first prompt
  when it can.
- **A card shows when a session's denies did not load.** An icon on the
  agent's card says so, and its tip gives the reason.
- **Layer providers and the attention file use the new word.** Providers
  ask with `wants: ["spheres"]` and get `context.spheres`.
  `attention.json` is schema 3, with `queue[].spheres`.

## Changes in 0.320.0

- **`⌃1` sends the quick action that fits the card.** The specific actions
  come first, and **continue** and **recap** come last. A failed turn now
  gives `⌃1` to **retry**, not to **continue**.
- **A report gets its next steps.** On a turn that reports and asks
  nothing, four new actions follow in this order: **review** has a
  subagent review the change, **show** asks the agent to show the change in
  a sandbox, a preview or screenshots, **ship** asks it to commit and
  release the work the way the project does, and **next?** asks for the
  best next options with a recommendation. **ship** also shows when the
  agent offers more work. The new **done** state shows them.
- **Decide answers open questions too.** The new **open ask** state holds
  for an open question, a pick of several items, or two or more asks,
  unless one of them is a sign-in. **decide** now shows there, and it asks
  the agent to say what it chose.
- **Shorter buttons.** The quick actions use one word where one word is
  clear: **you decide** is now **decide**, **advise me** **advise**,
  **work through it** **unblock**, **simplify** **explain**, and **then
  test** **test**.
- **Fewer buttons.** **explain** shows only for a long reply, and **recap**
  only once a turn ends: **status** covers a working agent.
- **Settings counts your sends.** Under each state, the preview in
  **Settings › Replies** shows how your sends from Simul went while that
  state held: omp's guess, a quick action, one of the agent's options, or
  your own text. Each quick action shows how often you sent it. Use the
  counts to find the buttons you never use.
- **Your saved quick actions update.** Each default you did not edit takes
  its new button text, text and states, an unedited **continue** and
  **recap** move to the end, and the new report actions come after **keep
  going**. Your edits stay.

## Changes in 0.319.3

- **A card you dismiss or snooze moves without a notice.** The notice
  "Moved to idle until it changes" pushed the nav row on the phone. The
  card's glide, the idle count and the card's mark show where it went. A
  report that auto dismiss takes out still gets its notice.

## Changes in 0.319.2

- **The new-agent message field starts one line tall.** It grows as you
  type, up to its share of the form, and then scrolls. Before, the empty
  field was three lines tall.

## Changes in 0.319.1

- **The Hindsight layer says lost tags, not orphan tags.** The total
  **Orphan tags** is now **Lost tags**, and the header's **Fix orphan
  tags** draft is now **Fix lost tags**. A lost tag is a project tag that
  no folder on this Mac maps to any more.

## Changes in 0.319.0

- **Agent areas come with Simul.** The omp extension that gives each
  session the skills, agents, MCP servers, settings and model limits of its
  area, and the `agent-areas` command, are now part of each Simul release.
  Link them with `sh "$release_dir/agent-areas/install.sh"`
  ([Agent areas in omp](docs/guide/agent-areas.md)). The areas file and its
  format ([The areas file](docs/reference/areas-file.md)), the command,
  `/why` and `AGENT_AREAS` work as before. A link to an older agent-areas
  folder keeps working until you replace it.
- **A release checks the agent areas code before it goes live.** The
  release checks the areas file format, starts omp to load the extension
  and to check its model choices (with no model call), and checks that the
  new and the previous release both read your areas file. If a check
  fails, the live release stays.

## Changes in 0.318.3

- **A touch and hold or a drag on the area list no longer picks an area**
  (user, 2026-12-02: "often it selects an area instead of scrolling").
  On the phone, Tern sends a field's focus for a touch and hold, and for
  a drag that scrolls nothing, as for a tap. Each area row, and **Stop
  following Focus**, acted on that focus. They now act on their click,
  which Tern sends only for a tap. Their fields still keep find's
  keyboard up.

## Changes in 0.318.2

- **Cards show omp's own context meter for a session that ran many
  subagents, and omp's guess at your next message when omp offers one.**
  Before, the subagent tray hid both: the card took the context from the
  feed, which can lag, and the reply field showed no guess. Simul now
  reads omp's input field directly.

## Changes in 0.318.1

- **Simul reaches an omp session that ran many subagents.** omp lists
  each subagent in a tray above its input field. With more than about 18
  subagents, Simul read only the tray. A slash command, a steer, an
  "after the turn" message or a recall then failed with "its pane shows no
  omp composer", and stop cleared omp's input field instead of stopping
  the turn. Simul now reads the whole dock. If a dock is still too large,
  the card says "its pane holds more than Simul can read".

## Changes in 0.318.0

- **You choose the window of the Hindsight layer's Failed total.** Use
  **Failures** in the layer's sheet: 1 hour, 24 hours (the default), 7
  days or 30 days. With 1 hour, a failure stops showing an hour after it,
  so a fixed fault stops showing red sooner. When the window holds 100
  failures or more, the layer counts up to about 1,000 of them, and the
  value ends with `+` because the count is not exact.

## Changes in 0.317.1

- **A card shows its message after you resume a session.** The card no
  longer says "Message unavailable" while omp is still loading the
  session. Simul asks again after 2, 5 and 10 seconds. It also shows the
  message as soon as Simul has read the session itself. The card says the
  message is unavailable only when all of these tries fail.

## Changes in 0.317.0

- **Simul has new tool names for agents.** Use `simul_message` to send a
  message and `simul_spawn` to open an agent. omp’s `/handoff` still
  compacts its context. Running omp sessions keep the old tool names until
  you restart them. Cards that read an old prompt can show its routing text
  as a message from you. After a restart or resume, Simul no longer recovers
  deliveries, question history or automatic reports from the old tool calls
  and prompts.
- **Cards show which omp agent started a turn.** When an omp message starts
  a turn, the card shows the sender and the message above the reply. Messages
  that arrive during a run stay in that turn. After a restart, an earlier
  wake can appear as a later reply to the preceding prompt.

## Changes in 0.316.1

- **The areas above Find are taller on a phone.** With the keyboard up
  they take the room up to the top of Simul, so you see more area rows
  at once (seven instead of three on an iPhone with the keyboard). The
  layers menu still takes half the screen at most.
- **The areas and the layers menu sit closer to the bottom row:** 6 px
  above it on a phone instead of 12 px.

## Changes in 0.316.0

- **The areas show above Find.** Select Find and the area rows stand over
  its field, with **Follow Focus**, **All** and **Choose** right above it.
  On a phone the keyboard stays up while you choose. Typing folds the
  areas into the eye in Find, so the matches have the room; select the
  eye to show them again. The eye with Find closed opens Find with the
  areas shown. The menu's **Areas** tab is gone.
- **Layers have their own button.** In Projects, Tern's layers icon at the
  start of Find opens the layers menu. Agents has no layers button.
- **A quiet count of hidden agents that need you.** The eye counts the
  agents out of view that need you in quiet ink, not in the warning
  colour: you chose to focus. On a phone with Find closed, the eye is no
  button of its own: only the count shows, a small slashed eye and the
  number on Find's outline, and none when no hidden agent needs you.

## Changes in 0.315.0

- **The files for other programs moved to `connectors/`.** The Hammerspoon
  module is now `connectors/hammerspoon/simul.lua`, the SketchyBar item
  `connectors/sketchybar/`, and the kata and Hindsight layer providers
  `connectors/kata/layer.sh` and `connectors/hindsight/layer.sh`. Change the
  `loadfile` path in `~/.hammerspoon/init.lua`, then reload Hammerspoon.
  Point your `kata` and `hindsight` links at the new files, for example
  `ln -sfn ~/.local/share/tern-plugins/simul/current/connectors/kata/layer.sh "${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers/kata"`.
  The omp extension stays in `omp/`.

## Changes in 0.314.6

- **omp's questions in a card keep the keyboard down too.** A tap on a
  question's tab, its text or a button raised the iPhone's keyboard, as
  in the cold choices before 0.314.5. Only an option row or a field now
  takes the keyboard.
- **The cold choices hold the card still.** Going back to a step, or on
  to the Review, scrolled the lanes as if another card opened. 0.314.4
  scrolled each step's picked row into view, and that scroll moved the
  lane too. The scroll is gone: with the keyboard down the rows fit.

## Changes in 0.314.5

- **A step's tab no longer raises the phone's keyboard.** In the cold
  choices, a tap on a tab, the question or a button raised the iPhone's
  keyboard, and the short card then hid the choices. Only an option row
  left it down. The drawer now carries a role of its own instead of omp's
  editor role, which made Tern take any other tap in it for typing.

## Changes in 0.314.4

- **The cold choices stay in view on a short card.** With the phone's
  keyboard up, a step taken again from its tab showed its tabs, its
  question and its buttons, and its rows sat out of sight under the
  buttons. A step now scrolls to its selected row, above the buttons.
  While a reply is typed, the card's text also gives way to the drawer,
  as it does when no reply is typed: it kept half the card before.

## Changes in 0.314.3

- **A role switch from the menu stops on the role.** After a model
  request, the feed kept writing the request's model: a Ctrl+P to smol
  showed as opus on smol. Simul read that as default, pressed on past
  smol, and stopped with "the session came back to a role it had". The
  feed now writes the model the session runs on. Agents started before
  this release keep the old feed writer until they restart.

## Changes in 0.314.2

- **Headings over a marked list.** A reply section with an ask in it
  showed its heading as `## Bot responses` in plain text when a list
  followed the heading without a blank line. The card now draws the
  heading bold, without its `#` marks, as it does elsewhere.

## Changes in 0.314.1

- **One way to write an age.** The roster wrote `now`, a layer's age
  fact `4m ago` but `12d ago` past a week, and the run layer `just now`
  and `running 9d`. Facts and run lines now count as the roster does:
  `4m`, `3h`, `2d`, `1w`, `5mo` or `1y`. A time that has passed reads
  `4m ago`, or `now` under a minute; a run under a minute old still reads
  `running`.

## Changes in 0.314.0

- **Simul keeps its tab to itself.** The roster block is `fullscreen`
  (Tern 0.9.40): Tern always gives it a tab of its own and never splits
  it. A file, a run's browser or its terminal that Simul used to open
  beside the roster now opens in a new tab.

## Changes in 0.313.0

- **Swipe decks.** omp 19.4 (Tern 0.9.40) can ask a run of yes/no
  questions as a deck of cards (`<booldeck>`). Simul showed such an ask
  as "Answer in its pane". The open card now draws omp's deck: the card on
  top, its pictures and code, the pips and the ✕ ↑ ♥ ↺ buttons. A swipe
  right or left, a button or `⌃1`–`⌃3` answers the card on top at once;
  Submit sends the answers. Each answer names the card it was drawn for
  and goes to that card's own node, which omp takes only while the card is
  on top, so an answer that crosses another one changes nothing; a second
  answer while one is on its way is not sent. A swipe up scrolls Simul
  (only ↑ skips), and the dialog keys put no cursor on a deck. Proven with
  a real omp 19.4.0 in a Tern 0.9.41 sandbox: ♥, ✕, a swipe right and
  Submit reached omp, which answered `n_plus_one: Fix`, `stale_badge:
  Keep`, `slow_login: Fix`.
- **A form's tables, code and lists.** omp 19.4 draws a `<table>`,
  `<pre>`, list or diagram inside a fieldset in its card, but only for
  the question it shows open. The card, which shows every question open,
  dropped them and wrote list items as plain lines. It now draws them from
  the form in omp's roles: a table with its header, a code block, bullets
  or numbers, and a Mermaid diagram. A picture there shows its description.
- **Checks.** `tests/samples/decks.luau` holds five deck reads from the
  real omp; `tests/ask.test.luau`, `tests/drawer.test.luau` and
  `tests/form.test.luau` cover the reads, the answers and the new blocks.
  The fixture's `deck` scenario draws a deck.

## Changes in 0.312.1

- **Fewer false missed sessions.** The Hindsight layer looked for a
  session's document only in the last 8 days. A long session written to
  this week but last retained before then showed as missed. The layer now
  reads each tag's documents from the start of its oldest due session. On
  the live bank this took `~/@dev/tern-plugins` from 30 missed sessions
  to 28.
- **Checks.** `tests/hindsight_layer.test.sh` adds a 12-day session that
  reached memory 11 days ago; 0.312.0 fails it.

## Changes in 0.312.0

- **The Hindsight layer finds missed sessions.** A Hindsight document
  carries its omp session id, so the layer now lists each session of the
  last 7 days that never reached memory (idle for over an hour, with a
  prompt from you), in red with its title. This replaces the 12-hour rule
  of 0.311.0, which a session with memory off or a retag could fool. On
  the live bank it found 30 such sessions in `~/@dev/tern-plugins`.
- **Context models on the new-agent form.** Each folder lists the mental
  models of its tag that omp gives a new agent, with their age: red when
  the last refresh failed, amber when newer memories waited over a day.
- **Brief.** A folder's row and its Brief button draft a first message
  from a recall on the folder's tag: the facts, newest first, and the
  past sessions they came from, with `omp --resume`. (A reflect took 35
  seconds on the live bank, over Simul's 30-second draft limit, so the
  brief uses recall, about 1.5 seconds.)
- **Fix orphan tags and Merge.** The layer card's header drafts a first
  message that lists every orphan tag with its counts and old folders; a
  split tag's Merge button drafts the merge into the folder's tag. Both
  tell the agent to show a plan and wait for a yes before it writes.
- **Bank health in the totals.** Failed operations of the last day by
  type (red when a retain failed) and the queued operations. Hindsight's
  own LLM check is off on the bank and is not meant for polling, so the
  layer reads the operations instead.
- **Checks.** `tests/hindsight_layer.test.sh` covers the missed-session
  rules, the model states, the three drafts and their failures.

## Changes in 0.311.0

- **Hindsight layer provider.** `layers/hindsight.sh` shows omp's
  Hindsight memory on project cards. Each folder shows its memories under
  its project tag and the time of the last write. The last write is red
  when omp ran in the folder in the last 7 days, more than 12 hours after
  that write, so a stop in memory writes shows in hours, not days. A tag
  that differs from the folder's tag only in letter case shows as a split
  tag with its lines. The layer's totals count the orphan tags: project
  tags that no folder on this Mac maps to any more, by the memories that
  have no other tag. It only reads Hindsight. Install it with a link (see
  Layer providers, "Example: Hindsight memory").
- **Checks.** `tests/hindsight_layer.test.sh` runs the provider against a
  stub `curl`, with a Git worktree, folders that share a tag, a split tag,
  an orphan, an aliased tag, the session store, failures, the deadline
  and the token kept off the command line. Simul's parser takes the
  answer.

## Changes in 0.310.3

- **A long reply shows whole while its agent waits on a job.** An agent
  that ended its reply but waits for a background job stays in Working,
  and its card cut the reply at 2,000 characters mid-word. The card now
  shows the whole reply, up to 6,000 characters. Another long message
  stops at its last whole line and says the rest is in the pane.
- **Checks.** `tests/transcript.test.luau` and `tests/view_agents.test.luau`
  cover the restored reply, a live turn, a repeated head and the cut note.

## Changes in 0.310.2

- **A layer's link button shows its icon.** Its default icon was
  `external-link`, which Tern does not have, so Rumen's Open in Rumen
  button and every other link without its own icon was an empty circle.
  It is now `open`, an arrow up and to the right, also on the start page.
- **Checks.** `tests/layers.test.luau` checks the new default; a sandbox
  showed `external-link` empty and `open`, `link` and `refresh` drawn.

## Changes in 0.310.1

- **A layer with one fact in the header puts its icon above it**
  (user, 2026-12-01). 0.306.0 did this only for a layer with one fact
  picked. A layer with two facts picked and one missing (P1 with no P0)
  kept its icon at the left, and the fact stood on the low line of an
  empty pair. Now the missing fact's slot goes, and the icon stands above
  the fact, as Context's does.
- **Checks.** `tests/view_projects.test.luau` checks a lone fact beside a
  missing one, and that two facts keep the icon at the left.

## Changes in 0.310.0

- **The kata layer lists Ready and Blocked separately.** Open total shows
  a count without a list. If your saved kata sheet choices show Open in
  Row, that choice now shows only the count. Press the sheet's reset once
  to restore the defaults.

## Changes in 0.309.4

- **Git's changed count shows Tern's `files` icon** (user, 2026-12-01),
  a stack of pages with round corners, in place of 0.309.1's `file`,
  whose corners were sharp. The user picked it from a probe of the Tern
  icons that render (`files`, `doc`, `note`, `sticky-note`, `copy`,
  `clipboard` and others). The commits to push keep the `push` icon.

## Changes in 0.309.3

- **A form that an agent asks from an `eval` cell can be answered on the
  card** (user, 2026-12-01: "Answer this form in its pane … thought this
  was fixed - maybe another omp update broke it?"). No omp update broke
  it. GIT built its form in a Python f-string, to put an image in it,
  and asked with `tool.ask({"html": html})`. Simul's omp extension wrote a
  form file only for a direct `ask` call, and the transcript held only the
  cell's code, so the card had no form and refused every tap. omp's tool
  wrapper reports a cell's `ask` as a `tool_call` that names the cell's
  call (`parentToolCallId`, read in omp 19.2.0 to 19.4.0). The extension
  now writes the form file there, names the cell in the feed's `ask_file`
  (`cell`), and removes the file at the ask's `tool_result` or at the
  cell's end. The host takes that form while the transcript's open call is
  the cell. This needs an omp started after the release; an omp that runs
  now keeps the old extension, so answer its open form in its pane. A
  form file still holds at most 256 KiB, so a form with a large `data:`
  image gets none.
- **Checks.** `tests/feed-writer.test.ts`: a cell's ask writes its form
  with the cell named; its `tool_result` and the cell's end remove it; a
  direct ask's `tool_call` writes nothing.
  `tests/transcript.test.luau`: a form the cell builds in an f-string
  comes from the form file, and no longer once the cell ended.
  `tests/feed.test.luau`: `ask_file.cell` validates, and a bad one makes
  `ask_file` absent. A headless omp 19.4.0 (`--mode rpc-ui` with the new
  extension) ran a Python cell that built its form in an f-string: the
  form file came with the cell named, and an abort removed it. The card
  itself was not looked at in a sandbox: no
  sandbox fixture draws a real omp's ask card.

## Changes in 0.309.2

- **No second banner for each card after a Tern update** (user,
  2026-12-01: "when the tern daemon is restarted for an update … i get a
  new banner for each item in the needs you lane"). An update reopens
  Tern's window, and the new window's first agent lists can leave agents
  out. Each card that came back to Needs you then counted as an arrival:
  a banner, a sheen and a flourish, card after card. Now a card that the
  lists leave out for up to a minute and that comes back to Needs you as
  it left (for the same agent, in the same turn and wait and with the
  same ask, with no banner still to show) has no arrival. A card that was
  in another lane when it dropped out, that comes back with another ask
  or after another turn, that a crew's card now shows for another member,
  whose banner had not shown yet, or that stayed out longer, still arrives.
  The classifier did not run again: the host keeps each stored reason
  while the turn is the same.
- **A new agent no longer shows as parked while the Mac is locked**
  (user, 2026-12-01: "why your pane keeps collapsing to this state after
  a few seconds"). With the Mac's screen locked, Tern 0.9.40 listed a tab
  that the window opened in no tab (`tern inspect`, `tern ls`) until the
  unlock, 21 minutes later. Simul took that list as the truth: the card
  showed **Parked: in no tab** with **Bring back**, which Tern refused
  ("sole block already there"), so the card looked brought back for 20
  seconds and then fell back. Now the window's own pane list decides for
  the agents it lists: a pane in one of its tabs is not parked, and
  **Bring back** on such a pane only shows it.
- **Checks.** `tests/arrival_return.test.sh` takes lists through the real
  roster: two cards that a list leaves out come back with no arrival, and
  so does a card back with the same ask. An agent that finished meanwhile
  arrives, as do a card whose banner had not shown, a card back with
  another question, with a new ask of the same question or after another
  turn, and a card left out for over a minute. `tests/arrival.test.luau`
  adds a crew's card that comes back for another member of a Focus view.
  `tests/parked_window.test.sh` runs the window chunk: a listed pane in a
  tab is not parked; a pane the window parked, one it cannot place and
  one it does not list stay parked. Both test files fail on 0.309.1. Not
  checked in a sandbox: the lock that holds Tern's list back cannot be
  made there without locking the user's screen.

## Changes in 0.309.1

- **Git's changed count shows a file icon** (user, 2026-12-01). Tern's
  `diff` icon (±) read as "plus or minus"; the count of changed files
  beside a project's name now shows Tern's `file` icon, the same icon as
  a file on the start page's lines. The commits to push keep the `push`
  icon.

## Changes in 0.309.0

- **Git's lines lead with a code** (user, 2026-12-01). A changed file's
  line starts with its status letter, and a commit's line with its hash,
  in the mono face before the path or subject. The letter takes the
  colours of Tern's own Git card and editor gutter: green for added, the
  warning colour for modified, red for deleted or conflicted, muted for
  untracked. A hash stays muted. Forge's PR and issue lines lead with
  their muted number the same way.
- **Line tones show** (`items[].tone`). A layer line's tone had no
  colour on a project card or in cards by layer, and only `bad` showed on
  the start page. Now every tone shows everywhere. It colours the line's
  second line, or its text when it has none, so Health's failing checks
  are red.
- DESIGN.md's colour rules gain **The Context Rule**: inside a list whose
  subject has colours of its own (a Git list), those colours apply where
  Tern itself uses them. The Git counts beside a project's name stay
  quiet, because they sit next to the agent lamps.

## Changes in 0.308.0

- **Dots show the lane, icons show the kind** (user, 2026-11-30: "either
  kind or lane gets to be dots, not both"). On a crew card's tabs and
  worker lamps and in the new-agent form's lamps, an agent that needs you
  now shows its reason's icon (a hand, a diamond, a key, …) in its
  palette tone, not a dot in that tone. Every other agent keeps its
  lane's dot: filled for working, a ring for waiting on another agent,
  grey for idle. Project header dots count agents and keep the one
  warning dot for needs you. A crew lamp's tooltip says "waiting on
  another agent", as 0.307.1 meant to.

## Changes in 0.307.1

- **An agent that waits for a busy agent shows a ring** (user,
  2026-11-30: the idle AREAS lead had the working dot on its crew tab).
  A lead that waits for its worker's report stands in the working lane,
  and its dot was the filled accent dot of an agent that works. Now it is
  an accent ring: on a crew card's tabs and worker lamps, in the
  new-agent form's dots, and in a project header's dots (their
  tooltip counts "waiting on another agent"). The dots of cards by layer
  come from lane counts and still show it as working. The dot rules of
  the three files are one rule each in `cards.css`: the styles load 20
  bytes smaller (253 901). Checked in a sandbox: the ring in the crew
  lamps, the crew tabs and the project dots.

## Changes in 0.307.0

- **kata's sheet has one kind of control** (user, 2026-11-30). The kata
  layer had a **Show** toggle (ready or open) beside the Ready and Open
  boxes, so its sheet seemed to ask the same thing twice. Show is gone:
  Ready and Open each carry their issues as lines, and a value's **Row**
  box lists its issues under the row. By default the header and the row
  show Ready; check Open's **Row** box to list the blocked issues as well.
  An issue that both lists hold shows once. If you chose **Show: open**,
  check Open's **Row** box for the same list.
- **Checks.** `tests/kata_layer.test.sh` checks the cols' lines, both
  lists by priority, and that the answer has no option and no items.

## Changes in 0.306.0

- **Rules between a project header's layers** (user, 2026-11-30). A thin
  rule stands between two layers' facts in the header. Git's and Forge's
  layer icons leave the header (their facts say what they are). A layer
  with one fact on one line puts its icon above the number, so Context's
  start takes the width of its number: `27.9k` shows whole on the phone,
  where it was cut to `27…`.
- **Checks.** `tests/view_projects.test.luau` checks the rule between the
  widgets and that Forge has no icon in the header.

## Changes in 0.305.0

- **A folded project header keeps your header settings** (user,
  2026-11-30). A folded card added `N agents · M need you` after the
  project's name, whatever the layers' **Header** settings said, and the
  count took the room the header's widgets had. A folded header now shows
  the same parts as the open card's header: the mark, the name, the dots and
  widgets the layers put there, and the plus.
- **Checks.** `tests/view_projects.test.luau` checks that a folded header
  has the open header's parts and text, and no agent count.

## Changes in 0.304.1

- **Clearer tour text** (user, 2026-11-30). The tour steps, the **Show
  the tour** description and the touch projects button's tooltip use plain
  words and match what Simul does:
  - The Mac tour says shortcuts work after the tour: during it, ⏎ goes to
    the next step and esc ends it.
  - The cache step says the line can be absent, and that an expired cache
    can make the next message cost more, not always a full reread.
  - The key hints step no longer says every hint goes after three uses.
  - ＋ and `n` choose a project for a new agent; the Find step names the
    eye icon only when it shows; `x` asks first for a working agent.

## Changes in 0.304.0

- **Subagents cannot spawn agents or send handoffs** (user, 2026-11-30).
  A `task` subagent, an eval `agent()` or a `/tan` clone no longer sees the
  `spawn` and `handoff` tools, both tools refuse a call from it, and the
  bash guards refuse its `tern new … omp` and its `tern send` to an omp
  pane. A subagent's spawn recorded the subagent's own session as the lead,
  so Simul showed the new worker as **Lead closed** as soon as it went
  idle, even while the lead ran; its handoff went out as the lead's, so
  the reply reached the lead and not the subagent. The agent that started
  the subagent can spawn or send with the subagent's result.
- **Checks.** `tests/feed-writer.test.ts` covers the hidden tools, both
  refusals and both guard reasons in a subagent.

## Changes in 0.303.3

- **Review fixes for the report rule of 0.303.0.** A reviewer found
  sequences where 0.303.0 sent a wrong report. Now:
  - Right before the report goes, the writer checks again that it still
    answers the same request and that you did not move the worker out of
    the crew meanwhile.
  - A worker that still waits for its lead's answer to an earlier question
    about the same request sends no report, also in a later turn. Only the
    lead's answer closes the question, also when the question's receipt
    came after the answer.
  - A status sent before a failure report no longer hides the result of a
    retry you run afterwards.
- **Checks.** `tests/feed-writer.test.ts` covers the earlier question and
  the status before a failure. Still open: a turn that answered request A,
  took request B as a steer, failed on B and then finished B on your retry
  reports B's result as an answer to A (before 0.303.0 it reported
  nothing).

## Changes in 0.303.2

- **Name the role, not just "member"** (user, 2026-11-30: "the intent is
  to use the more specific term where appropriate"). Crew member stays the
  word for what holds for a lead and its workers alike, such as a crew
  card's tabs. Where a sentence means one role, the docs now say worker,
  lead or child: the classifier skips a worker's reply to its lead, the
  tabs list the lead and then each worker that needs you, lamps show each
  worker's lane, and the crew menu entries say which agent they move. The
  terms test fails on "member" in a sentence that also names a lead,
  worker, parent or child.

## Changes in 0.303.1

- **0.300.2's placement rule is gone, as 0.303.0 said.** The 0.303.0
  release left it in `lib/links.luau` by mistake.

## Changes in 0.303.0

- **A status to the lead no longer stands in for the report** (user,
  2026-11-30: "do the writer fix"). 0.300.2 let placement count a worker's
  status message to its lead as the report, but it checked that again on
  every poll from the lead's current turn: once the lead woke on another
  worker's report, the waiting worker went back to needs you, and so did its
  crew. That change is gone. Now omp's writer decides it once: a message to
  the lead that leaves the request open (a status, an acknowledgement of the
  lead's answer) no longer stops the automatic report, so the turn still
  answers the request with its last text, and placement keeps that reply
  across the lead's turns. A turn that waits for the lead's answer to a
  question still sends none. The lead now hears when a worker stops after
  "Understood.". This part lives in the omp extension: restart a worker's
  omp to load it.
- **Checks.** `tests/feed-writer.test.ts` covers the status after the
  lead's steer and the acknowledgement that leaves the task open.

## Changes in 0.302.1

- **One word for each idea, checked** (user, 2026-11-30: "expand the check
  for split terms or muddied semantics"). A new test reads the avoided words
  of the glossary and fails when the documentation or Simul's own text uses
  one, or when a glossary word has no rule. What it found is fixed: the tour
  says ＋ and `n` open a new agent (not start one), a spawn call reads
  "Spawning an agent", the Which agent comes first diagram says Agents view
  (not roster), and the decides pages and limits call a message between
  agents a message (not a handoff, which is omp's `/handoff`). The glossary
  adds Job (omp's background jobs) and Crew member (any agent of a crew).

## Changes in 0.302.0

- **A waiting card says what it waits for** (user, 2026-11-30: "simul
  often shows a working card "Using wait" but thats opaque"). While omp's
  `wait` runs, the step line names the subagents and background jobs that
  can end it ("Waiting for FixTotals", "Waiting for 2 subagents and 1
  job", "Waiting for a reply"), and a second line shows how they go: what
  is done and the newest running step, or a failed job in the warning
  colour. A long wait no longer gets the "One step has run for 5 min"
  note. `handoff`, `spawn`, `todo`, `recall` and `ask` calls get plain
  words too. omp's `wait` names nothing, so the card lists everything that
  can end it; a closed card only, and only with a fresh feed.

## Changes in 0.301.0

- **Each crew tab shows its member's cache** (user, 2026-11-29: "just the
  top line for cache ttl"). An open crew card's member tabs carry a 2 px
  line along their top edge: the time left on that member's prompt cache,
  grey, red near cold, as on the card's own top line. A working member's
  line stays full; a member without a cache has none. The tabs are now
  Simul's own buttons in the segmented look (a native tab takes text
  only); the picked tab keeps the raised fill of 0.300.1.

## Changes in 0.300.2

- **A crew whose worker waits on its lead works** (user, 2026-11-29:
  "shouldnt this crew be in the working lane?"). The lead told a docs
  worker to wait for a fix branch; the worker sent its status, without
  `re:`, and ended its turn. omp's writer sends no report after a message
  to the lead, but placement wanted a reply to the request, so the worker
  needed you as "finished without replying" and took its crew card there
  while two other workers worked. Now a message that asks nothing, sent
  after the lead's last message to the worker and taken by the lead, idles
  the worker, as the writer already assumed. A stall still shows: the
  lead needs you once it idles beside the worker, and a prompt from you to
  the lead puts the worker back in needs you.
- **Checks.** `tests/links.test.luau` covers the status after the lead's
  steer, one before it, and the idle lead of a worker that left its task
  open.

## Changes in 0.300.1

- **A crew card's picked member tab has a fill on the Mac in dark themes**
  (user, 2026-11-29: "only text colour tells which is active"). Tern filled
  it with the same shade as the tab row, so only the brighter text and a
  thin rim marked it. It now takes a raised grey fill, as on the iPhone.
  Light themes keep Tern's white tab.

## Changes in 0.300.0

- Click or tap outside a sheet or the cold-cache panel to close it through Tern's own backdrop. This needs Tern 0.9.38 or newer.

## Changes in 0.299.11

- **A settings ⓘ opens its text above itself, with a notch pointing at it**
  (user, 2026-11-29: "seems to make more sense to draw it above, with a
  pointer to the i icon like we did elsewhere? for long items the panel
  currently is far from the icon"). It hung under the whole row, so a row
  with a long hint put it far from the ⓘ, and a row near the sheet's foot
  ran it past the body. It now opens 8 px above the ⓘ, over the rows above,
  and the body scrolls just enough to show it whole. The classifier model's
  row sits too near the top of Replies for that, so its text opens below.
  Measured in a sandbox at five sizes, with each row at the top, the middle
  and the foot of the body: every callout and its ⓘ stayed inside the body.
- **The quick action editor's About action badges ⓘ is a plain button.**
  0.299.8 kept the keyboard there while a field was in use, but Simul cannot
  tell a field in use from one whose keyboard iOS put away, so it could
  still raise a keyboard. A tap on it can now put the keyboard away; it
  never raises one.

## Changes in 0.299.10

- **The eye opens its menu at Areas** (user, 2026-11-29: "clicking the
  display icon from the find page should open focus, not layers"). With
  areas on, a tap on the eye in Find opens **What you see** at its Areas
  tab every time, also after a visit to Layers. The tabs keep their order,
  Layers then Areas. A layer sheet's ‹ still comes back to Layers.

## Changes in 0.299.9

- **A batch of project probes runs omp once per project, not twice**
  (user, 2026-11-29: "change 1 (shared baseline probe)"). Each probe ran
  omp in the project folder and again in an empty folder, for what every
  project starts with. That second count is the same for every folder at
  the same moment: the user's stored probes held one value per hour. One empty
  folder's count now serves the probes of the next two minutes with the
  same omp, so the Health and Context layers' batches (up to 8 folders)
  save one omp start per folder after the first: about 0.8 s of CPU and a
  300 MB peak each, 17 folders in the last day. A probe whose omp version
  differs from the shared count's drops it and runs again with its own.
  In a real-mode sandbox, three folders took four omp starts instead of six
  and kept the same empty-folder count (26,107 tokens).

## Changes in 0.299.8

Fixes from a phone review of every screen (user, 2026-11-29: "the UI has
issues on mobile … the keyboard popped for me"; Tern's phone client in a
fixture sandbox, not a physical iPhone):

- **Quick action chips keep the keyboard.** In Settings › Replies, the
  editor's nine condition chips and two delivery chips put the keyboard
  away while you typed the prompt; each now applies on its tap and gives
  the typing back to the field. **About action badges** ⓘ no longer raises
  a keyboard: it keeps one only while a field of the editor is in use, and
  a row opened with a tap starts with no field in use.
- **The sort's ⓘ opens its tip.** In Projects, the cards' hidden new-agent
  fields sat under the sort and view menus and took the tap, which raised
  the keyboard and left the tip shut. The menus now hide those fields while
  they are open; a tap outside only closes the menu.
- **The project name field keeps the appearance draft.** After a new icon
  and colour, a tap on the display name closed the palette, dropped both
  and left a keyboard that typed nothing. The tap now counts as inside.
- **Clear and "Do not send it" sit inside the card.** With a queued reply,
  or a command held for the turn's end, the field's Clear was drawn past
  the card's right edge on a phone and could not be tapped. The queue now
  sits above the field's own row. Clear acts only on a tap: a touch and
  hold or a drag on it no longer empties the field.
- **Next to a text step focuses that step's field**, so typing goes on
  there (an omp form's Notes → Days).
- Not fixed: in an omp ask's drawer, **Show** and **Next** on a step with no
  text field still raise the keyboard in Tern's phone client. It comes up
  on touch-down, before Simul gets the tap, with no field under the
  finger, and plain block buttons do the same.
- **Checks.** `tests/quick.test.luau`: chips act on click, their fields
  only return focus, help keeps the keyboard only with a field in use.
  `tests/view_page.test.luau`: the name's wrapper stays inside the palette.
  `tests/drawer.test.luau`, `tests/view_agents.test.luau`: Clear on click
  only; Next focuses the next text field.

## Changes in 0.299.7

- **No hold for a turn's end survives a reload.** A command held until the
  agent's turn ends (`/compact remote` while it works) now loads in the
  field unsent after Simul reloads; send it again. Holds that Simul 0.299.0
  to 0.299.3 saved for a handoff's end look like a turn's hold, and a fifth
  review found a path where one of them ran `/new` without a Send after an
  update. Nothing saved can now send by itself.
- **Checks.** `tests/reply.test.luau`: a reload keeps a held command's text,
  unsent (it kept the hold).

## Changes in 0.299.6

Fixes from a fourth review, of 0.299.5 against 0.298.1:

- **A card you are typing in follows its agent to a new lane.** A handoff
  that started (or a prompt from elsewhere) moved the card to working and
  opened the next needs-you card, which closed the field under your
  fingers. Another card left behind still hands on as before.
- **A command that waits for a turn's end still waits during a handoff.**
  0.299.4's handoff notice came before that hold, so `/compact remote` sent
  beside a turn and a handoff was refused instead of held.
- **A pane that Tern no longer draws stays in the queue during a handoff**,
  and a dismissed card stays idle: both come before the handoff's working
  lane, as before 0.299.0.
- **A handoff's start counts once the earlier loader has gone.** 0.299.5
  ignored every loader after a send that found one, so a handoff that ran
  once a native one ended could end unconfirmed.
- **No "Handed off" arrival banner.** It could name an older handoff after a
  cancelled one. The context line already shows the handoff and its sizes.
- **A command held beside a handoff loads unsent after an update**, as a
  text does.

## Changes in 0.299.5

Fixes from a third review, of 0.299.4:

- **The open card no longer keeps its place in the needs-you lane.** The
  pin that 0.299.0 added kept meeting crews under a find, keyboard order
  and new selections; each fix found another case. The handoff it was for
  now takes its card out of the queue once it starts, so the queue's true
  order is back.
- **A `/handoff` no longer folds its card at the send.** The card moves to
  the working lane once omp shows the handoff started, a second or two
  later. A refused or unconfirmed handoff leaves the card open with its
  result, as before 0.299.0.
- **Only a loader that appears after the send proves a handoff started.**
  A native handoff that omp already wrote no longer moves a second, refused
  one's card to working.
- **A text held by 0.299.0 to 0.299.3 stays unsent through any update
  path.** Only a command waits for a turn's end, at load and at the turn's
  end.
- **Checks.** `tests/model.test.luau`: a handoff's working card sorts by its
  send. `tests/reply.test.luau`: a legacy handoff hold loads without its
  hold; a held command keeps it.

## Changes in 0.299.4

Fixes from a second review, of 0.299.3 against 0.299.2:

- **Simul no longer sends a text for you when a handoff ends.** The hold
  that 0.299.0 added kept finding new ways to send at the wrong moment: a
  paste switched to Inline (no edit, so the hold stayed) could run as code,
  a stale cold choice could undo the new handoff, and a `/resume` just
  before the send went past the session check. A send during a handoff now
  stays in the field with "The handoff is still running: send it when it
  ends". A text held by 0.299.0 to 0.299.3 stays in the field after the
  update, unsent.
- **A handoff's card is timed from its send.** The working lane ordered it
  by when the agent went idle, and its header said "Idle 1h" beside the
  spinner; it now says "Handing off" with the time since the send.
- **The next open card's place comes from the true order.** The last card's
  pin goes as soon as another card opens, so the new card no longer keeps a
  place that only the old pin gave it.

## Changes in 0.299.3

Fixes from a review of 0.299.0 against 0.298.1:

- **A text held for a handoff's end goes only as it was held.** An edit
  while it waited (for example into a `!` shell command) kept the hold, so
  the edited text could go, even run as code, without a second Send. Any
  edit now drops the hold and leaves the text in the field. The hold also
  names the omp session it was made for: after a `/resume` to another
  session in the pane, the text stays unsent.
- **An agent keeps its real state during a handoff.** 0.299.0 listed it as
  working, which dropped a snooze or a dismissal, put a card whose handoff
  failed back in the queue as a finished turn, and refused a Close or a send
  that the agent's real state allowed ("its state changed"). The handoff
  now places the card in the working lane only (`lib/links.luau`,
  `simul.place`), and only after omp shows the handoff started: a second
  handoff that omp refused and then redrew away no longer holds an idle
  card in working for five minutes.
- **The open card's place no longer changes queue ranks.** 0.299.0
  renumbered the list, so a crew under a find could jump ahead, and the
  changed ranks outlived the open card. The pin is now kept apart
  (`List.pin`, read by `Model.lane`), taken from the order drawn when the
  card opened, and dropped when another card opens.
- **A handoff that fails on the last needs-you card opens it again** with
  its reason, as a failed reply does when it handed the open card on.
- **The "Handed off" banner** shows only for a handoff that ended in the
  last five minutes, and never for a crew, whose banner keeps the reason of
  the member that brought it back.
- **Checks.** `tests/model.test.luau`: the pin keeps ranks.
  `tests/commands.test.luau`: only a started handoff counts; a handing-off
  idle agent is placed in working.

## Changes in 0.299.2

- **The handoff state moves out of `window.luau`.** 0.299.0 added three
  top-level locals there, and that file sits near Luau's limit of 200; one
  local too many stops the whole window half from loading. The state and
  its two functions now live in `lib/handoffs.luau`, which the window
  requires where it uses them. No behaviour changes.

## Changes in 0.299.1

- **The cold drawer has more room on a phone** (user, 2026-11-29: "give
  the menu more height on mobile"; his phone showed a row and a half of the
  Role step). While the drawer is open, the card's text gives way down to
  the 18 px the context line fades over, not to its usual 64 px floor. The
  Role step's question is one line ("Which role should continue?"), and
  each role is one line under its name, its model and level, with the
  summary's price on the right; the snapcompact price is on the Method
  step. That the agent stays on a new role moved to the Review's first
  line. A 690 px tall phone window now shows three and a half roles where
  it showed under two, and all three methods.

## Changes in 0.299.0

- **A `/handoff` takes its card out of the queue at once** (user,
  2026-11-29: the card "stayed in place with a loading send animation",
  then "dropped to the bottom of the queue" minutes later). omp's handoff
  runs for minutes with no turn, so Tern listed the
  agent idle and its card kept the queue's head. A card whose `/handoff`
  or `/compact handoff` omp works on now folds out at the send, as a
  reply's does, and waits in the working lane with the step `Handing off
  the context`. The window counts it as working until the handoff's
  outcome; its last turn's to-dos and call stay out of the card.
- **Text sent during a handoff goes when the handoff ends.** It waits in
  the field under **after the handoff** (the clock glyph), then goes as a
  plain prompt to the agent with its new context; a quick reply takes the
  empty field for it. A failed or unconfirmed handoff leaves the text in
  the field, unsent, so it never reaches the full context. The card's
  quick replies show as for an idle agent, not as steers.
- **A handoff that ends with no such text comes back as an arrival**, at
  its cold place in the queue, and its banner says **Handed off** rather
  than the last turn's reason.
- **The open card keeps its place in the needs-you lane.** A new list that
  would move it (its cache went cold, its reason changed) moves the cards
  around it instead: every card that was above it stays above it. The true
  order returns once another card is open; the hotkey, the bar and the
  widget always use it.
- **Checks.** `tests/model.test.luau`: the pinned open card, the others
  around it, no pin for no open card or a new one, and no steering for a
  handoff's card. `tests/reply.test.luau`: which sends in flight count as
  a handoff.

## Changes in 0.298.1

- **The cold judge waits less for its key** (2026-11-29). A judged send
  started omp for the OpenRouter key only after it had read the session;
  omp now starts first and runs while the session is read. On the eight
  sessions of the user's latest cold offers, the work before the request went
  from 215 ms to 143 ms at the median (a judged send takes about 2 s in all).
  A failed read or a timeout ends that omp. The key stays in omp's
  keeping: Simul does not hold it between sends, so a changed key needs
  nothing.
- **A classifier rest that the Mac slept through ends when the settings
  sheet says it does.** The rest ran on Tern's monotonic clock, which can
  stop while the Mac sleeps, so a rest begun before sleep went on after
  waking while the sheet showed it over. It now ends at whichever comes
  first: its monotonic end, or its wall-clock end.
- `dev/research/card-bench` sends the production model through
  `omp auth-gateway stdio` with the host's 14 s limit, since
  `tools/classify.sh` is gone. `dev/research/model-bench`: the warm omp adds
  about 12 ms per call, so the in-session call's p90 lead was the provider's
  spread.

## Changes in 0.298.0

- **The cold choices offer every role of omp's Ctrl+P cycle** (user,
  2026-11-29: "let the user pick from any of their cycleorder roles"). They
  offered one other role, the cheapest. The drawer's **Role** step (was
  **Model**) and the overlay's tabs now list the agent's own role first,
  then every other role in the user's `cycleOrder`, cheaper or dearer, each
  with its model and thinking level after the switch and its prices. A role
  whose model is not in omp's catalog is left out.
  - The host publishes the price of every cycle role's model. It published
    one more model per agent, picked by a fixed slow → default → smol
    ladder that ignored a user's own roles and order.
  - A cold choice's step waits on the role switch itself
    (`lib/role_switch.luau`): it runs once the session is on the role, and
    stops when the switch stops, whose reason shows on the card. It had its
    own 30 s limit, which could end before the switch's presses did and did
    not see a refused switch. While a switch from the card's menu runs, a
    cold choice on another role runs nothing and the card says why.
  - The agent's own row names omp's word for a pick with no role
    (`temporary`), not the model twice.
- **Shorter, more exact words in the cold choices.** "Send as is" sent
  nothing: it is **Keep as is**, and **Switch only** on another role's tab.
  The tip that called the other role "a smaller model" is gone; another
  role's tab says the agent switches first and stays on that role. "Keep the
  summary" says "Cheapest" or "Most room" only when it is (after a summary
  with no size before it, compact and hand off leave less). A step that calls
  the model says its price includes the next send. The cached full context
  is "Full context (cached)", and the reasons are shorter ("Cached: cheaper
  now and no dearer on later turns").
  - After a summary with no size before it, the role rows no longer show an
    empty snapcompact price.

## Changes in 0.297.0

- **The classifier keeps one omp running** (user, 2026-11-29). Simul
  started a new omp for every finished turn; the host now keeps one
  `omp auth-gateway stdio` and sends each turn to it as a line, so a turn
  saves omp's start. On the user's turns a new omp per call was slower on 82 of
  111 paired calls, by 0.6 to 0.9 s at the median of each run. A call from
  inside a running omp session (what an extension would do) was faster than
  the warm omp on 44 of 72 turns, by 0.2 to 0.7 s at the median: not worth a
  second classifier in every session (`dev/research/model-bench/`).
  - Up to three agents' turns are read at once, where they waited for each
    other. An agent's newer turn still waits for its older one, so the card
    can list the older turn's requests under "Asked earlier".
  - One slow answer no longer stops the classifier: it leaves only its own
    turn to the phrase rules. Three timeouts in a row, or a real failure (no
    omp, an omp that exits with turns open, a status other than 200, 400,
    404 or 422), rest it for ten minutes as before. On 2026-11-29 one 16 s
    answer put the phrase rules in charge of every turn for ten minutes. A
    reload now ends a rest, and the omp with it.
  - A request the model refuses (400) now shows as "omp cannot use this
    model" with no rest, like 404 and 422; its error names the status only.
  - An answer that comes while the classifier rests keeps the failure that
    started the rest on the settings sheet, and a call of a model the setting
    no longer names changes neither the failure line nor the last-calls line.
  - omp reads its settings when it starts, so the next turn goes to a new
    omp once the omp binary, its version or omp's `config.yml`,
    `config.yaml` or `models.yml` changed, or six hours after its start;
    after a rest, a timeout or a refused model the omp gives way at once. An
    omp that gave way takes no more turns and is ended as soon as its last
    turn answered or timed out, so a turn that timed out does not keep it
    running. With no finished turn for 30 minutes, the omp stops; it uses
    about 300 to 400 MB while it runs. An omp found only on the daemon's PATH
    still counts. A rest runs on Tern's monotonic clock: setting the clock
    back neither stretches nor revives it.
  - `tools/classify.sh` and its test are gone. `tests/gateway.test.luau`.

## Changes in 0.296.1

- **The classifier's last calls sit under the model field** (user,
  2026-11-29), so the line reads as the chosen model's, not the hint's.
- **The ⓘ names the cost of a slow classifier, not a time:** a finished
  turn shows no reason until it answers. "Under 14 seconds" was too
  generous for a good choice.

## Changes in 0.296.0

- **A restart in a new pane keeps the card's lane, reason and crew**
  (user, 2026-11-29: after 19 agents restarted from omp 19.2.1 to 19.3.0
  "they lost their kind classification … idle sessions moved to needs. crew
  sessions were ungrouped"). An omp that is its pane's own program restarts
  in a new pane, and Simul kept what it knew of an agent by pane id. The
  new pane started with a fresh idle spell, so the card's time became the
  transcript's last write (omp's idle compaction, about 55 minutes after the
  turn) and the classified reason no longer matched the spell; a worker
  lost the ledger's record that its lead took its report, and went to
  needs you with its whole crew; the classifier read each turn again.
  - The window that runs the restart records the move in `moves_v1`
    (`lib/moves.luau`, with the agent's session) and moves the old pane's
    spell onto omp's idle start in the new pane (`simul.move_spell`), at
    once or, when no poll has listed the new pane yet, through the new
    pane's restart mark (`from`). A turn that already ran there keeps its
    own spell.
  - The host keeps a closed pane's facts and reason for two minutes. A new
    pane with the same session's turn takes that reason. The old pane keeps
    its place in the links ledger while the restart runs and until the new
    pane has facts. Then the ledger's edges and turn entries go to the new
    pane (`Links.move`), and every pane id a feed or transcript still gives
    for the old pane reads as the new one, in `turns_v2` and in the ledger
    (a lead's steers from its worker, a worker's envelope from its lead),
    while the new pane runs the session the move recorded. When it runs
    another (`/new`), the edges the move carried there go.
  - A restart in a shell keeps its pane and was not affected.
  - `tests/moves.test.luau`, `tests/links.test.luau`, `tests/simul.test.luau`.

## Changes in 0.295.0

- **The classifier model can name its effort** (user, 2026-11-29). A
  model in **Classifier model** may end with a level, such as
  `mistral-api/zai-glm-5-3-flash:high` or `openai-codex/gpt-6-luna:off`;
  the classifier then thinks at that level. Before, the field took the
  suffix, omp dropped it, and every call ran at low. A model with no level,
  and every role, still runs at low; `@advisor:medium` never set it.
  - Why: the model bench (`dev/research/model-bench/`) found that the best
    level differs by model and provider. GLM 5.3 Flash on Mistral scored 86 %
    against the reference models at high and 78 % at low; on Command Code,
    low was best.
  - `tests/reasons.test.luau`.
- **The classifier model row says what makes a good choice, and how yours
  does** (user, 2026-11-29). An ⓘ beside **Classifier model** gives the
  limits (14 s, 4,000 tokens; a longer answer is dropped) and how efforts
  behave, with no model names. A line under the field counts the last 20
  calls with the model the setting names: median and slowest time, the most
  output tokens of the 4,000, and how many answers Simul dropped. A new
  model starts a new count. The effort syntax moved from the hint into the ⓘ.
  - The host keeps the calls in kv `classifier_stats_v1` (times, token
    counts and outcomes only, no text); a call skipped during a pause is
    not counted.
  - `tests/reasons.test.luau`, `tests/menus.test.luau`.

## Changes in 0.294.1

- **A tap on the tour's card acts on the tour that drew it** (review of
  0.294.0). Each button names its layout. A Skip tour that arrives after
  the phone took the pane still ends the Mac's tour, where it ended the
  phone's and the Mac's came back; a late Next or Back moves no tour.
- **The short tour follows what you saw when its first card shows.** A
  phone roster that waited in Projects while another window ended the Mac's
  tour showed all six steps; it now shows its three.
- `tools/layout-diff.sh` skips the phone's tour before its first capture.
  `tests/tour.test.luau`.

## Changes in 0.294.0

- **The phone has its own tour** (user, 2026-11-29). The Mac and the phone
  shared one "seen" mark, and the phone needs a Mac window first, so the
  Mac's tour nearly always came first and the phone's never started by
  itself: its taps and holds went untaught. Each layout now marks its own
  tour seen. After the other layout's tour, a layout shows only what that
  one did not teach: on the phone the lane toggle, the open card and the
  projects toggle (three steps); on the Mac every step but the cache line.
  When the phone takes the pane in the middle of the Mac's tour, or the Mac
  takes it back, that layout's tour starts at its first step. **Show the
  tour** shows the layout's whole tour and leaves the other one alone. If
  you saw the tour before, the phone shows its three steps once.
  `tests/tour.test.luau`.

## Changes in 0.293.1

- **A touch and hold or a drag on the new-agent page is no longer a tap**
  (user, 2026-11-29: "sometimes a hold or drag on the layer content is
  interpreted as a tap"). On the phone, Tern sends a field's focus for a
  touch and hold, and for a drag that scrolls nothing, as for a tap. A line
  on the first message page acted on that focus, so a hold on a running
  agent closed the form. Each line now acts on its click, which Tern sends
  only for a tap; its field still keeps the keyboard up while you scroll.
  Probed in a phone-shell sandbox: a 0.8 s hold and a 124 px drag on a line
  left the form open with the keyboard up, and a tap opened the card,
  resumed the session or added the draft's prompt once. Not yet seen on the
  iPhone itself.
- **A running agent on that page opens its card.** In the projects view,
  a tap closed the form onto the projects view and no card showed when the
  project card draws no line for that agent (Agents' default dots, or
  cards by layer). The card now opens in the agents view there; where the
  project card shows the agent's line, the card still opens in its place.

## Changes in 0.293.0

- **Layers choose what the new agent's first message page shows** (user,
  2026-11-28: "make the new agent page (after the project is picked)
  customisable … a new lane of toggles aside header and rows in layer
  options"; prototype `prototype/start-lane`, design C). Each layer's sheet
  has a third box per fact, **Start**, beside **Header** and **Row**. Step 2
  of the new-agent form draws a panel for each layer whose Start boxes show
  something for the project, in the order of your layers: its icon, its name
  and the facts you checked, then up to five of the folder's lines (Git's
  changed files, a provider's items). Agents keeps what the page showed
  before: running agents and past sessions, now each lane and Last session
  with its own Start box. Its New agent fact has no Start box.
- **A draft line fills the message.** On that page, a line whose tap or
  action is a `draft` adds its prompt to your message, after the text you
  typed; the form stays open. An open or link line works on the Mac only, as
  on a project card.
- **The layers stand apart.** Each layer sits in a quiet panel; Agents takes
  a full row and the others go two to a row where they fit. A line under a
  layer's head no longer repeats the layer's icon.
- **Providers can suggest the page's facts** with `view.start`
  (docs/reference/layer-providers.md). A phone's layer sheet leaves the
  facts' examples out, so the three boxes fit.

## Changes in 0.292.1

- **The tour's open-card step shows the card from its top** (user,
  2026-11-28, of the phone: "when it gets to the open card it jumps the
  scrollback position and obscures it"). The step opened the first
  needs-you card in place, at the lane's old scroll, so its header and last
  turn could sit above the screen or under the tour's card. Now the card
  the tour opens comes to the top of its lane, as a tap on a card does; a
  card the tour only keeps open (on later steps, or one you opened on step
  1) stays where you scrolled it. `tests/tour.test.luau`.

## Changes in 0.292.0

- **The new-agent form moves smoothly** (user, 2026-11-28: "opening
  simul's new agent sheet looks quite janky"). Opening, the roster stays
  drawn under the rising form and fades out, where it vanished in one
  frame. Between the list, a new project's name and the message, the page
  that comes in slides from its side (forward from the right, back from the
  left) and the field at the foot rises, where the pages cut. Closing, the
  roster and the row fade back in under the sinking form, where the row sat
  empty for 200 ms and the roster then popped back. A form opened over a
  project page opens and leaves as before. Reduced motion shows no fades or
  slides. The phone sizes were checked in a sandbox's phone shell, not on
  the iPhone.

## Changes in 0.291.2

- **An ⓘ's tip in Settings stays inside the sheet** (user, 2026-11-28:
  "the info button's panel is cut off"). The tip of Ask about the summary
  ran left from its ⓘ, which sits after the label at the sheet's left, out
  past the side sheet's edge; on the phone a tip that ran right was cut
  the same way. A tip in a settings row now spans the row, its notch still
  under the ⓘ.

## Changes in 0.291.1

- **The tour lights the foot row's controls on the phone.** An upright
  phone floats the row over the content (0.282.0), and that kept the lane
  toggle, find, ＋ and the projects toggle under the scrim in the tour's
  steps that point at them. While the row holds the step's target it now
  sits over the scrim, its other controls dimmed.

## Changes in 0.291.0

- **Settings › Replies groups the classifier** (user, 2026-11-28, of
  0.289.0's suggested changes: "do those"). Return key leads the tab; a
  **Classifier** heading holds Classifier model, Ask marks and
  Auto-dismiss reports, so the two rows that need the classifier no longer
  each say "(classifier required)".
- **The cold cache counts sit behind the ⓘ of Ask about the summary.** The
  "Asked on N of M sends · K accepted" line stood alone over the cold
  cache rows; it is a count, not a setting. The tip's last line now says
  how often Simul asked and how often you took its recommendation.
- **The quick actions' preview folds.** A tap on **Preview by state** folds
  or opens the states; the sheet starts with them folded on a touch layout
  (the bottom drawer) and open on the Mac. Its warnings (no action on any
  turn, the classifier off) stay while it is folded.

## Changes in 0.290.1

- **The tour lights its target again.** Since 0.285.0 the edge fade on the
  roster's body (a mask) kept the lanes, the open card and the tour's own
  card under the scrim, so the first three steps showed everything dim on
  the Mac and the lane steps dim on the phone. The fade is off while the
  tour runs.

## Changes in 0.290.0

- **The card menu has a line for each role in your omp cycle** (user,
  2026-11-28: "there should be a switch line for each role the user has set
  toggleable"; then chose: the current role's line puts back its level
  after Shift+Tab). The lines follow omp's `cycleOrder`. The role the
  session runs on is the dim `Now on …` line in its place, so a session on
  default shows `Switch to smol …`, `Now on default · claude-opus-5-5`,
  `Switch to slow …`. When the session left that role's own level (slow at
  off after Shift+Tab), the dim line moves above the entries and slow's line
  reads `Switch to slow · claude-opus-5-5:max`: it presses omp's thinking
  chord (Shift+Tab, `\e[Z`, now typeable in `OmpKeys.bytes`) one at a time
  until the feed's `effort_configured` shows max (`RoleSwitch.level_gap`).
  omp cycles off, auto, then the model's levels, so a level the model does
  not offer stops the switch when a level comes back, and the card says
  why. Only from this entry (its own act, `role-level`): a cold choice's
  switch to the role the session is on leaves the level alone, and no
  thinking press follows a Ctrl+P, which sets the role's level itself. A
  Ctrl+P, a /resume or another model of yours during the presses stops
  them. A cycle of one role still offers the entry. The card's "not
  switched" line now also clears when the level changes (`RoleSwitch.seen`).
- **A role switch types the agent's own keys.** Its feed's `keys` (the
  chords that omp read when its TUI started) now reach the card
  (`C.Agent.omp_keys`), and the switch, the menu's labels and the cold
  choices' levels use them before the newest omp's keys (kv `omp_keys`).
  Before, an omp started with other keybindings than the newest one got the
  newest one's chords.

## Changes in 0.289.1

- **On the phone, the toggles' pills fade when you go between Agents and
  Projects** (user, 2026-11-28: "i dont see a fade on the
  Agents/projects toggle on mobike"). In 0.288.0 the toggle with nothing
  lit (the lane toggle in Projects, the projects toggle in Agents) had no
  pill, so the pill was a node that came and went, and it showed or went
  at once. Now that toggle keeps its pill on the half a tap returns to,
  see-through (`is-off`), and the pill fades in and out by CSS (opacity,
  260 ms). Sandbox frames in Tern's phone client showed the lane pill
  fade out and the projects pill fade in over about 280 ms.

## Changes in 0.289.0

- **Settings, rewritten for short, exact words** (user, 2026-11-28: "i
  want to overhaul simul settings. review strings for concision and
  precision"). Every label, hint, choice and tip on the four tabs says
  its effect in one line; hints of 300 to 700 characters (the classifier
  model, snooze alert, palette, key hints, Tern's top bar) went to under
  100. The facts a row needs stay: the classifier names what it sends and
  on whose quota, ask marks and auto dismiss say they need the classifier,
  auto dismiss keeps "(experimental)". The rest moved to the guide
  (`docs/guide/settings.md`). Renamed: **Arrival sound**, **Tern agent
  banners** (Hide · Fallback · Show), **Dismissed cards** (Stay idle ·
  Return), **Ask marks**, **Auto-dismiss reports**, **Ask about the
  summary**, **Compact other lanes**, **All windows**, **Reset hints**,
  **Controls side**, **Hide Tern top bar**, **Area setup**, **Area
  source** (List · Regex), **Repositories as projects**, **Restore
  defaults**. The settings sheet's key labels changed too, so their
  hints show again until you learn them (hint counts are kept by label).
- **Settings on the phone** (the user: "look at all items at mobile size and
  improve layout"). The tabs share the bottom row with Close (one pinned
  row instead of two; a field's Cancel and Save take that row while you
  edit). Choices fill the row under their text, with one 36px height for
  every choice (the cold cache's were 44px); a device's name leads its
  line on Active card. No row cursor tint on a phone, where no key moves
  it. On its side, the sheet's title row goes: the tabs name the page,
  and one more row of settings shows. Areas on the phone: the name, its
  chip and buttons on one line, the folder under them at full width. The
  area source's ⓘ sits beside its label (its label sat in a right-hand
  value column). The quick actions' preview fades its right edge where
  its chips scroll on.

## Changes in 0.288.0

- **The lit half of a toggle slides to the half you tap** (user,
  2026-11-28: "can you animate simul toggle switches?"). Agents and
  Projects, the phone's lane toggle, By project and By layer (in the row
  and in the view menu) and the menu's Layers and Areas tabs drew their
  lit fill on the lit half, so a tap moved it at once. The fill is now a
  keyed pill (`U.pill`, base.css `.ar-pill`) in the lit half, and each
  toggle carries Tern's layout transition (`U.slide`, 220 ms, the lanes'
  glide), so the pill glides to the new half and takes its width. The
  words stay above it. Sandbox frames on the Mac and in Tern's phone
  client showed the pill halfway across about 70 ms after the tap, and
  settled by 210 ms. Reduced motion and a first render draw it in place
  (Tern).
- **A settings switch no longer jumps when its row leaves or reaches its
  default.** The "(default)" marker under the switch came and went, so
  about 70 ms into the knob's slide the switch moved 6 px and the rows
  under it moved too. The marker now keeps its 15 px line when empty.
  Tern already slides the knob itself; Simul does not style it.

## Changes in 0.287.0

- **The card menu names what the session runs as, right above the switch
  entries** (user, 2026-11-28: "i think the current role/model/effort
  should show on the hold menu just above the switch options"). A dim line
  says `Now on slow · claude-opus-5-5:off`, or `Now on default ·
  claude-opus-5-5:high(auto)` when auto picked the level, or `Now on
  temporary · claude-fable-5-2:low` for a pick with no role
  (`ModelRole.whole`: all three facts, as PRODUCT.md's What to Show 4 asks
  where you choose). Before, the current role had no entry and the menu did
  not say it. The line is a menu `header`; a sandbox showed it dim above
  the entries on the Mac and in the phone's hold menu.

## Changes in 0.286.2

- **The new-agent form's search no longer covers its buttons on the phone**
  (user, 2026-11-28: "the new agent page has the input field over the
  project buttons"). 0.285.0's nav row floats over the content's foot on an
  upright phone; on the form, step 1's search sits in that row, so it lay
  over **New project** and **Temp, no project**. The form now keeps the row
  below its foot, and has no edge fade at any size.

## Changes in 0.286.1

- **While you type a reply on the phone, the open card fills the lane down
  to the keyboard** (user, 2026-11-28: "i still get the next cards header.
  rather, the active card should fill right to the keyboard"). The reply
  rules kept 50px for the next card's header, and they sat in a
  `max-height: 500px` block; an iPhone with its keyboard up is taller than
  that, so they never ran there and the card kept its resting height with
  the next headers under it. They now follow the field (`is-replying`) at
  any phone width, outweigh the carousel's heights, and give the card the
  whole lane, from its top to the keyboard. With the keyboard down, the
  next card's header shows again.

## Changes in 0.286.0

- **A new agent starts on its role without changing your `default`, and keeps
  its role through a Tern restart** (user, 2026-11-28: "if a new agent is
  started on smol, the smol model becomes default … the user cant switch to
  their actual config default"; "do b3, include model picker starts and
  spawn"). The new-agent form started `omp --model smol`, and omp 19.2.1's
  `--model` also runs the session's `default` role on that model, so Ctrl+P
  went smol → default (sol) → slow and never reached opus. Tern runs a pane's
  whole command again with `--restore` after a Mac restart or a Tern update,
  so the flag also put a restored session back on smol, with the override,
  after you had switched to slow (probed with fixture omps). Now the form
  and the writer's spawn tool pass the choice as `SIMUL_START_MODEL` (and
  the form's level as `SIMUL_START_THINKING`), and the writer applies it at
  the first `session_start` of a new session only (FEED.md §9.1): a role
  runs that role (its first selector with a key, its own level unless you
  chose one), a model from the picker runs as omp's `temporary` pick. A
  branch with a message, a role's model change or the writer's own
  `simul-start` entry (a restore, resume or fork) keeps its own model and
  level. omp holds the first prompt until the handler finishes (probed with
  a real prompt and a 3 s handler: the first turn ran on the start model),
  and the inbox reader holds a spawned agent's first prompt the same way.
  Without the link to Simul's omp extension the form still passes
  `--model` and `--thinking`. Agents started before this keep `--model` in
  their pane's command until you close them. Review fixes: a start-time
  thinking entry (a `default` with a level) does not block the start;
  `slow:low` and `slow:med` run slow at that level, as omp reads them; a
  literal id like `glm-4.7:max` runs as it is; the role's entry keeps omp's
  model string (`@upstream` pins), also when omp adds a thinking change.
- **Restart older omp no longer passes the start model and level again.**
  The relaunch drops `--model`, `--provider` and `--thinking`
  (`simul.restart_argv`), so the resumed session keeps the role, model and
  level it ran, and its `default` stays your config's.

## Changes in 0.285.1

- **No empty band over the keyboard** (user, 2026-11-28: "the band above
  the keyboard is huge"). 0.285.0 gave the phone's scrollers 58px more
  foot padding for the floating nav row, and kept it while the row hides
  for a focused reply. The lane's box lost 58px, so the open card shrank
  and an empty band sat over the keyboard. The padding now goes with the
  row: with the row hidden, the lane gets its full height back.

## Changes in 0.285.0

- **The content fades into the nav row** (user, 2026-11-28: "a small
  translucent gradient ... same as the top/bottom of a cards content
  area"). The 1px rule over the row is gone. On the Mac the lanes run down
  to the row and their last 14px fade to clear, a transparency mask as the
  card text has, so it works on glass panes too. On an upright phone the
  row floats over the content: cards scroll under it and fade out over its
  top 24px. The fade starts at the row's top edge, so the next card's
  header at rest stays whole (0.282.0). The scrollers' foot padding grows
  by the row's 58px, so no card moves. A hidden row (typing, a reply, a
  page) leaves no fade; a phone on its side keeps the row below the content.

## Changes in 0.284.0

- **An open card no longer lists the other requests under its header**
  (user, 2026-11-27: "remove UI that doesnt earn its place"). With the
  marks off, or for an agent that is not idle, the open card listed every
  request but the main one between the header and the reply, each with its
  group word (`do`, `decide`, `tell`). Each row repeated a sentence of the
  reply, took no tap, and showed only on cards that had no marks; on a
  phone on its side it pushed the reply out of view. Now the header's
  `+N` counts the other asks and the reply holds them. The need sentence
  stays, and a reminder still lists its earlier requests after the message.

## Changes in 0.283.1

- **The Agents card in cards by layer shows only what you checked**
  (user, 2026-11-27: "why does it have the resume session title … i dont
  have that toggle on?"). Its line facts came from the row's picks, but
  every Agents row pick is a line form (the lane lines, the session line),
  so the card always fell back to the layer's suggestion: lanes, last
  session age, title and older count, whatever the sheet said. Since
  0.274.0 the title and older count are not in the sheet at all, so no
  toggle could hide them. Now an own-rows layer's card takes the facts
  checked in its header or its row (`LayerViews.card_facts`): the default
  (the three lanes in the header) shows the dots alone; **Last session**
  checked in either place adds its age, title and older count (its col's
  `card`). Other layers keep their row's picks and suggestions.

## Changes in 0.283.0

- **List cards in cards by layer line up in columns** (user, 2026-11-27:
  "the layout view looks messy because there's no alignment"; "ship A" of
  the layer-columns prototype). Before, each line's facts ran on from the
  name (Agents) or stood right-justified as one run (Git, Forge), a missing
  fact closed its gap, and a long run pushed the trend onto a line of its
  own. Now a card has one name column (its longest name, at most 150 px)
  and one column per picked fact, the same width down the card: numbers
  right, text left, an empty column where a project lacks the fact.
  Agents' lanes share one dots column. The widest text column over 110 px
  (Agents' session title, Git's branch) takes the free room and ends in an
  ellipsis. The trend is a 44 px column at the right edge. When the row
  does not fit beside the name (its fixed columns plus 120 px of text),
  every line of that card puts it under the name: at 1280 px the Agents
  card (about 400 px wide) does, Git and Forge stay on one line.
  `lib/v_layer_columns.luau` measures the columns from `Facts.Cell.picks`
  (the row's bits by picked fact). Tern's `el` has no inline style, so the
  widths are classes in `layers.css` (`ar-lc-w<n>`, `ar-lc-m<n>`) estimated
  from character counts, not measured text: a value wider than its
  estimate ends in an ellipsis. Table, bars and stats cards are unchanged.

## Changes in 0.282.1

- **Cards show the final reply without omp's usage footer.** If the turn ends
  without a reply, the footer no longer appears as the reply.

## Changes in 0.282.0

- **The next card's header stands whole** (user, 2026-11-27: "the bottom
  border of the next cards header is blurred under the navbar"). On the
  phone the header under the open card no longer fades its last 8 px.
- **No +1 header on a wide desk** ("the next +1 card header shows"). The
  needs and working lane that holds the open card drops its 24 px bottom
  padding and fade; the open card takes that room and the 6 px under the
  next header, which now ends at the lane's foot. The card after it starts
  past the foot. Narrow windows, the phone on its side and with the
  keyboard keep their layout.

## Changes in 0.281.0

- **A project header's facts stand in pairs** (user, 2026-11-27). Each
  layer's facts stack one over the other in the order you check them:
  Git's changed files over its commits to push, Forge's PRs over its
  issues. A pair keeps the line of a fact a project lacks; the branch
  stands alone. Six facts show before **+N** (was four).
- **Solo facts for providers.** `bits[].solo` and `cols[].solo` (version
  2) keep a fact alone, out of the pairs (docs/reference/layer-providers.md).
- **Git's counts are icons, quiet.** Tern's `diff` and `push` icons replace
  `●` and `↑`; the counts and the PR count lose the amber and accent that
  mean needs you and working. Changes no agent works on take the main
  text colour.
- **The tile and the widgets centre in the header** again, on the name and
  its dots together (0.278.1 put them on the name's line).
- **In cards by layer, the Agents card draws a dot for each agent**, as the
  project header does. Parked agents show as idle dots there.

## Changes in 0.280.0

- **Hide Tern's top bar on the phone also works on its side** (user,
  2026-11-27: "simul's css hides the tern top bar in portrait mobile, can it
  do the same landscape?"). Wider than 600 px, Tern draws its desktop shell
  on the phone, whose bar is the tab strip (`#tabbar`), not the phone bar
  (`#tn-ph-top`), so the 0.168.0 rule missed it. `base.css` now hides
  `#tabbar` too while Simul's tab is shown, under `html.tn-touch`, which the
  phone client sets at any width and a Mac window never has. That shell has
  no left-edge swipe: turn the phone upright to reach Tern's menu. Force-quit
  the iOS app to load the new stylesheet.

## Changes in 0.279.0

- **The open card's context line names only what your omp config does not
  tell** (user, 2026-11-27: "power user knows their default role settings so
  dont need to be shown, unless overridden or not default"; "when effort is
  auto i think i still want to know what using"; PRODUCT.md, What to Show).
  `ModelRole.identity` replaces `ModelRole.label` there: a role other than
  `default`; omp's word for a pick with no role (`temporary`, `fallback`);
  the model when no role names it, when the role runs on this omp's own
  selector (`role_overrides`), or when the feed is too old to tell; the
  level auto picked always (`xhigh(auto)`), a fixed level unless it is the
  role's own. `default` on its configured model at its configured level
  shows only the window. Examples with the fixture roles: `slow · off`,
  `high(auto)`, `claude-opus-5-5:xhigh(auto)` for an omp started with
  `--model`. A model alone means `default`, which keeps the line within the
  phone's 32 characters (Tern cut `default · claude-opus-5-5:xhigh(…` in a
  390-px shot).
- **A role switch names what the session runs as after it.** `Switch to
  default · claude-opus-5-5:max` from slow: a role with no level of its own
  keeps the session's level (omp 19.2.1), or the level of the last role with
  one that the presses pass on the way (`RoleSwitch.passed`: from plan to
  default forward through smol:auto, auto). Before, such a role showed its
  name alone. The cold choices use the same `model:level` (`ModelRole.after`,
  `ModelRole.level`); the roster now reads omp's roles, cycle order and
  chords (kv `model_roles`, `model_cycle`, `omp_keys`) at each render, as the
  switch does when it starts (before: the roles every 30 s), so the entry and
  the switch plan the same presses.
- **A role switch that stops says why on its card** (C17), above the reply
  field with the failed glyph, until the session's model, role or session
  file changes or the next switch starts (`ui.role_refused`). Before, a
  notice at the roster's top said it. The notice remains when the field is
  not in sight (another card or view is on screen, or the card shows a
  dialog) and when the pane runs another session than the switch began in.
- The new-agent form's thinking tip says that a chosen level lasts until a
  switch into a role with a level of its own.
- Fixture: the `idle-compact` cards 9231 to 9233 run an omp started with
  `--model`, `default` on auto and slow after Shift+Tab; a fixture role
  switch sets a role's own level, as omp does.

## Changes in 0.278.1

- **A project header's tile, name and widgets share one line.** With the
  agents' dots under the name, the tile and the widgets centred on the
  name and its dots together, so they sat 4.5px below the name. They now
  centre on the name; the dots hang below it, and the name and dots stay
  in the middle of the 40px header (44px on the phone). A widget's 12px
  icon drew its glyph at 14px, low and right of its facts; it now fills
  its box.

## Changes in 0.278.0

- **Controls show what they do with icons** (user, 2026-11-27: "yes, all";
  C11). A held reply shows one icon above the field, with the current
  step and recommendation in its title. An area write and a probe show
  a moving icon or spinner at the control. A past session keeps only
  its title and spinner until its agent appears.
- **Loading cues use the result slot.** Waiting cards and the session
  explorer show a spinner. The Agents view keeps its placeholder rows
  without a separate loading label.
- **The new state confirms the action.** A restarted agent returns
  to the roster. A removed worktree leaves its list. Undo shows the
  area or quick action by name. Runs use play, check and stop icons;
  the finished runs keep their age.
- **Causes stay visible.** Removal refusals, run failures and partial
  restarts keep their details. A palette restart still reports success
  when the roster is not visible.

## Changes in 0.277.0

- **Every layer's facts have a header form and a row form** (user,
  2026-11-27: "do every improvement"), as Agents' lanes do: the short
  chip in the header, and in the row the chip with its lines under the
  row. A fact's lines come from the source per folder (`Fact.lines`, by
  fact id; lib/facts.luau `lines_of`), shown while that fact is in the
  row; an act still finds a line its row does not show (`Cell.every`).
- **Git**: Changed files lists each changed file (status letter and path;
  a tap opens it in Tern's editor, a deleted one does not), Commits to
  push each commit, Last commit its subject; up to 8 each, then how many
  more. tools/layers.sh reads the paths from the status it already runs,
  the subject with the commit time, and the commits to push with one
  `git log` when there are some. Its counts now sit beside the project's
  name by default, with no row.
- **Forge**: PRs and Issues list the 8 updated last, each opening its
  page, then a line that opens the list. The GitHub read asks for them in
  the same GraphQL call; Forgejo takes two more calls per repository, and
  a failed one keeps the counts. Its counts sit beside the name by default.
- **Run**: three facts instead of one "Runs" (Layer facts): Runs (a chip
  and a line for each run that did not fail), Failed runs, and Commands
  (row only, kind `buttons`: the command buttons, ⋯ more and +). All in
  the row by default, as before.
- **Health**: Failing checks ("2 failing" or "4 checks pass", its lines
  the failing checks with their fixes), Passing checks (its lines the
  passing checks) and Reading (a reading that needs a look). Failing
  checks and Reading are the default row, as before.
- **Context**: its start beside the name by default, so turning the layer
  on shows something on the cards; Start in the row adds the stacked bar
  with the budget mark. Every project's share is no fact of its own (the
  same on every card). Folders above and Project give their sizes.
- **Providers**: one that names values but not its row's facts shows
  each value once, a plain count with its name (`P0 1`), a zero count
  hidden; no "Layer facts" beside them. `simul_layer: 3`: a col may say
  `lines: true` and a folder give `lines` by col id
  (docs/reference/layer-providers.md).
- **The sheet**: no "Layer facts" line for a layer that names its facts,
  unless a saved choice still holds it (so it can be unticked); the
  example is a value that is not zero when a project has one; the List /
  Table / Bars row shows only in cards by layer.
- **Checks.** `tests/view_projects.test.luau`: git lines, a deleted file
  without a tap, the header alone draws no lines, git and forge in the
  header by default. `tests/layer_views.test.luau`: the example, the
  Layer facts line, the card row, a provider's default facts.
  `tests/health_layers.test.luau`, `tests/run_layer.test.luau`: the facts
  and their lines. `tests/layers.test.sh` and `tests/layers.test.luau`:
  the new git and forge reads, `simul_layer: 3` lines. Sandbox on the
  fixture (ledger-app now has files, commits, PRs and issues) at 1280 ×
  860 dark and light and on the phone.

## Changes in 0.276.0

- **A slash command's success shows as what it changed, not as words**
  (user, 2026-11-27: "why post a success message, not just failure? or
  show the success on the ctx line like idle compaction"; C11). A
  compaction (`/compact`, `/handoff`, `/simul-uncompact`, a drawer
  choice) now shows on the open card's context line, `✦ snapcompact
  74K→36K`, until the next prompt (the feed's `compaction.user_since`); in
  the warning colour where the cold note stood, with the price in its
  title. `/switch` shows as the model on the same line. omp's status
  toasts, its accent success lines (`New session started`), `omp
  continues` and `ran in omp` no longer draw a line: the send glyph goes.
- **Words stay for failures and for what the card shows nowhere else**:
  omp's refusals (red), `omp opened Models in its pane`, `omp has no /x
  command: it sent the text to the model`, and other text omp writes. They
  are muted now, not the success green (`.ar-draft-state.is-ok` is gone).
- **A running command breathes its send glyph above the field, without
  words.** omp's progress (`Compacting context in the background…`) is the
  glyph's title.
- **No result in the wait is unconfirmed, not `ran in omp`.** A command
  that showed nothing for 30 s while the agent worked now says `omp showed
  no result` and comes back to an empty field.
- **Checks.** `tests/commands.test.luau`: successes carry no words; omp's
  accent line is a success; other omp text keeps its words.
  `tests/idle.test.luau`: the compaction note, its warning-colour form,
  and a prompt since removes it. `tests/view_agents.test.luau`: the
  wordless running glyph with its title, no line after a success, muted
  kept words. Sandbox (`idle-compact`, `/simul-uncompact snapcompact`):
  before, `omp is restoring the context` then a green `ran in omp`; after,
  a lone glyph, then `✦ snapcompact 369K→185K` on the context line.

## Changes in 0.275.1

- **New agent leads the Agents sheet** (user, 2026-11-27), above Needs
  you, Working, Idle and Last session. Where its button and line draw does
  not change.

## Changes in 0.275.0

- **Each lane has its own lines; Agent lines is gone** (user, 2026-11-27).
  Needs you, Working and Idle now have a Row box as well as a Header box:
  the header gives the lane's dots under the name, the row a line for each
  agent in that lane (a parked agent goes with Idle). So you can list only
  the agents that need you, for example. The sheet's **Agent lines** entry
  (`LayerViews.LINES` as a row choice) is gone; a saved `-lines` reads as
  all three lanes (`LayerViews.slots`), so a view that showed every line
  still does. The lanes' row form adds no facts to cards by layer.
- **Checks.** `tests/view_projects.test.luau`: a lane's row shows only its
  agents, Idle takes the parked one. `tests/layer_views.test.luau`: a
  lane's row box, no Agent lines entry, saved `-lines` as the three lanes.

## Changes in 0.274.1

- **A slash command's result goes once a later turn starts** (user,
  2026-11-27: "the snapcompact notice persisted, even after subsequent
  prompts/turns"). The line above the field (`context snap compacted ·
  74K → 36K tokens`) stayed until you edited the field or sent from the
  card, so prompts from omp's own pane or from another agent left it up
  for turns. Now a turn that starts after the result takes the line away
  (`Reply.draft`, the agent's `turn_started`). The command's own turn (a
  `continue`, a text omp sent to the model) began before its result came,
  so it keeps the line. The draft saves when the result came
  (`outcome_at`), so the rule holds after a reload; a line saved by an
  older version stays until the next edit or send.
- **Checks.** `tests/reply.test.luau`: the command's own turn keeps the
  line; a later turn takes it, also after a reload.

## Changes in 0.274.0

- **The dots are Agents' Needs you, Working and Idle facts** (user,
  2026-11-27: "shouldn't the line be integrated into the existing
  options"). In the header these three facts are no longer count chips
  but the dots under the name, one per agent of each checked lane; a
  parked agent goes with Idle. The separate **Agent dots** fact
  (`Sources.AGENT_DOTS`, `dots`) is gone. All three are on by default, so
  the default card looks as in 0.273.0. Cards by layer keep the counts.
- **Session title and Older sessions leave the Agents sheet** (the user: "what
  is Session title? also looks like history"). They were the last
  session's title and the count of older sessions as header facts; the
  Last session line already shows both. The header's Last session shows
  the age, and its tooltip the title and the session count. Cards by layer
  still show them. A view that saved `title`, `older` or `dots` in Agents'
  header: the first two still draw, the last draws nothing; Undo in the
  sheet resets it.
- **Checks.** `tests/layer_views.test.luau`: the lanes as the default
  header, one session line in the sheet, no title or older lines.
  `tests/view_projects.test.luau`: only the checked lanes give dots, and
  the header has no count text. Sandbox: the sheet and the cards with Idle
  off and Last session in the header.

## Changes in 0.273.0

- **Agent dots under each project's name** (Agents' new `dots` fact;
  user, 2026-11-27). A small dot for each agent, needs you first (warning
  colour), then working (accent), idle (grey) and parked (a dashed ring),
  at most 12 and then a count; their tooltip gives the counts. The name
  and the dots share the name's place, so the header keeps its 40 px. The
  dots go in the header only.
- **The dots are Agents' only default.** The agent lines, the plus and the
  last-session line start off; check them in the Agents sheet. A view that
  saved its own Agents choice keeps it. A card with nothing under its
  header closes under it as a folded card does (`is-bare`).
- **One Last session line in the Agents sheet.** The sheet listed **Last
  session line** (row only) and **Last session** (header only, the age) as
  two facts. Now one line, **Last session**, has both boxes: the age in the
  header, the line in the row (a fact col's `row` id, `C.LayerCol.row`).
  Saved choices keep their ids (`last`, `session`).
- **Checks.** `tests/layer_views.test.luau`: the default slots, one Last
  session line and its two boxes, no row box for the dots.
  `tests/view_projects.test.luau`: the dots' order, label and cap, the
  bare default card. The fixtures that test agent lines, the plus and the
  last-session line now pin them. Sandbox shots at 1280 × 860 dark and
  light and on the phone; `tools/shots.sh` adds `projects-dots-wide-dark`
  and turns the lines on in the sheet before the projects shots.

## Changes in 0.272.1

- **A crew's lead keeps its own cache and reason** (`Links.project`; user,
  2026-11-27). The projection wrote its most urgent member's cache, reason
  and queue place over the lead's row and kept the lead's own as
  `own_cache` and `own_reason`, so every reader of the lead had to undo it
  (`Cold`, `VCold`, `Crew.agent`, `Model.projects`, the focus copies, the
  merge). Now only the lead's lane moves to its crew's (it keeps its own as
  `own_lane`). The crew's place in the needs-you queue is the crew's own
  (`C.Crew.queue`, its first member that needs you), and the crew's cache
  line and an arriving crew's banner word, tone and flourish ask for the
  member the card stands for (`Model.face`). `own_cache` and `own_reason`
  are gone from the list. A focus view keeps a crew's place from the list
  in hand while the tap guard holds back the member that sets it.
- **Checks.** A tree dump of 21 crew cases built by the real projection
  (open, closed and each tab; the lead in needs too; working, waiting and
  snoozed crews; the projects view; a list read back and projected again;
  focus copies; arriving banners), and the projects view's data, matched
  0.272.0 but for the compaction spark below. `tools/layout-diff.sh` over
  the 70 fixture screens: no screen differed in both of two branch records
  but by `sf-transition` (a layout move caught mid-way); two records of the
  same branch differ in 5 screens, so the rest is the tool's noise. Six
  review rounds against 0.272.0; the hold and focus cases they found have
  tests in `arrival.test.luau` and `crew-regressions.test.luau`.
- **Fixed: a quick reply on the lead's tab of a crew that needs you** used
  the worker's reason to pick and check the action (`do_quick` reads the
  list's row), not the lead's that the tab shows.
- **The moment omp compacts the member a crew's card stands for** now
  springs its icon from the crew's cache line, as on every other card (the
  line skipped it because its cache and its compaction were not one
  agent's). A banner's to-do count is that member's too.
- **One dead style rule less**: the crew tab's cache line inside its header
  (`cards.css`), gone since the line became the card's top edge (0.124.0).

## Changes in 0.272.0

- **Each card knows what its thinking is set to** (user, 2026-11-27:
  "include effort … potentially its own behaviour spike because we didnt
  test it?"). The feed's `effort` is the level in use; under `auto` it is
  the level auto chose for the last prompt (in 14 of 56 sessions of the
  last two days, auto chose more than one level). The feed writer now also
  sends `effort_configured`: `auto` or the fixed level, from the newest
  `thinking_level_change` on the active branch, else omp's
  `defaultThinkingLevel` (FEED.md). Each card keeps it as
  `effort_configured`. The spike in fixture omps (omp 19.2.1) found that
  no role decides the level: Ctrl+P into a role with no level (`default`)
  keeps the level the session had, Shift+Tab changes the level and keeps
  the role, `--thinking low` lasts only until the first Ctrl+P into such a
  role, and `--model slow --thinking low` runs slow at low. Nothing on
  screen changes yet.

## Changes in 0.271.0

- **Each card's role decisions use its own omp's roles** (user,
  2026-11-27: "ok, do p2"). `ModelRole.session_roles` lays a card's
  `role_overrides` (0.270.0) over the global roles, and every role decision
  for that card reads the result: the menu's **Switch to** entries and their
  labels, the role on the context line, the switch's Ctrl+P plan, the cold
  flow's role tabs, its move to a cheaper role and the wait for it, and the
  host's choice of which cheaper role's prices to publish. An agent started
  with `--model <fable>` now shows `default` on fable, has no "Switch to
  default · claude-opus-5-5" entry (omp has no role with plain opus there),
  and reaches slow with one Ctrl+P. An agent without `role_overrides` (a
  feed writer before 0.270.0) keeps the global roles. A role's selector list
  (a project's `slow: [a/b, c/d]`) counts as its first model. The host
  still publishes the global next cheaper role's price beside the
  session's own.
- **A role switch stops when the session comes back to a state it had.**
  On IDEAS (an older writer) the switch planned with default = opus and
  pressed Ctrl+P and Alt+P in turn: slow, fable, slow, … until six presses.
  It now stops after the press that brings back a model and role it already
  saw (two presses there, back where it began), with the notice "Role not
  switched: the session came back to a role it had; omp's Ctrl+P cycle may
  differ from the roles Simul knows for this agent". A Ctrl+P you press in
  the pane during a switch can end it the same way.

## Changes in 0.270.1

- **Only omp's feed says which roles a session runs on** (user,
  2026-11-27: "do the clean cut"). 0.270.0 also read `--model`,
  `--provider`, `--thinking`, `--smol`, `--slow` and `--plan` from the
  arguments of an omp whose feed writer sends no `role_overrides`. That
  copy of omp's flag rules could drift from a new omp, and it could not
  see `PI_*_MODEL` or the project's config. It is gone: a card's
  `role_overrides` comes from its feed alone, and stays unknown for an
  agent that started before 0.270.0 until it restarts (IDEAS included; on
  2026-11-27 all 35 live feeds ran an older writer).

## Changes in 0.270.0

- **Each card knows the roles its own omp runs on** (user, 2026-11-27, of
  IDEAS: "im using "Switch to default" … but it reverts to slow, then shows
  fable again?"). omp 19.2.1 runs a whole process's `default` role on the
  model of its `--model` flag, also for a role's name: `omp --model slow`
  runs `default` on opus:max. Simul started IDEAS with `--model
  anthropic/claude-fable-5-2` from the new-agent form's model picker, and
  its restart keeps the flag, so IDEAS's Ctrl+P cycle is smol → default
  (fable) → slow. The feed sent only the global roles (default = opus), so
  the menu's switch planned with the wrong cycle and pressed Ctrl+P and
  Alt+P in turn until its limit of six. Probed in a fixture omp: `--model
  slow`, `--model <fable>`, and a restore with and without `--model`. The
  feed writer now sends `role_overrides`: the roles whose selector in this
  omp differs from the global ones (FEED.md §4.9). Each card keeps them as
  `role_overrides`; for an omp that runs an older writer, the window reads
  `--model`, `--provider`, `--thinking`, `--smol`, `--slow` and `--plan`
  from its arguments. Nothing on screen changes yet: the role menu, the
  switch and the context line still use the global roles.

## Changes in 0.269.0

- **A question you cancelled says so on the card** (user, 2026-11-27, of
  SWITCH: "why isnt the question loading (i saw it before)?"). A tap on the
  question's Cancel (or Esc in omp) ends the agent's `ask` call, and the
  agent's text above it still read "The fix needs one decision from you"
  with no question under it, which looked like a load that failed. The
  prompt bubble now shows **Question cancelled** with the time, in place of
  your prompt, as it shows your answers after you answer. The feed writer
  sends it as `turn.answers_cancelled` (FEED.md); a pane without a feed
  takes it from the transcript. omp's result for a process that exits
  ("Ask input was cancelled") is not a cancel: its restore asks again.
  Agents that started before this release run the old writer and show it
  only after a restart.

## Changes in 0.268.1

- **The questions keep the newest reply's numbers, also when an earlier
  reply asked one of them.** 0.267.2 placed each request at the first
  reply of the turn that holds its quote. LEDG's turn had an earlier reply
  that asked the route question in the same words and the issue question
  in other words, so the route still came first and took "1." on the card
  and in the field. A request now takes its place in the last reply that
  holds its quote, the one the card marks.

## Changes in 0.268.0

- **Spotlight: the active card's neighbours are brighter** (user,
  2026-11-26: "the before/after card headers slightly brighter either side
  of the active card. even moreso when the user collapses the card"). The
  nearest card above and below the active card in its lane (a card on its
  way out does not count) fades to 0.68 instead of 0.5 while the active
  card is open, and to 0.8 while it is folded; hover still brings any card
  to 0.85. `lib/v_lanes.luau` marks them (`is-by`, `is-by-shut`), not
  `:has()`, which the user's iPhone misses. The card that holds arrival
  banners in the carousel keeps its own fade (arrival.css).

## Changes in 0.267.2

- **A turn's questions keep the agent's numbers** (user, 2026-11-26:
  "1 and 2 get switched when they are placed in the composer"). LEDG's
  reply asked "1. Upstream issue", "2. Kata route", "3. Install"; the
  classifier listed the route first, so the route's mark showed 1 and the
  field's "1." line answered the route. Simul kept the classifier's list
  order, which is not always the reply's. The requests now take the order
  of their quotes in the text, so the marks' numbers, the field's lines
  and the card's headline (the first ask of the highest group) follow the
  reply, as ← n of N → already did. A request whose quote is not in the
  text stays after the one the classifier listed before it. A turn already
  classified keeps its order until the agent's next turn.

## Changes in 0.267.1

- **15 KB more room for styles, and nothing on screen changes** (user,
  2026-11-26: "dig deep into the css limit and if it can be overcome").
  Tern refuses a plugin whose styles pass 256 KiB, and that limit is in
  Tern itself. Simul was 67 bytes under its own 248 KiB margin
  (`tests/styles.test.sh`); it now loads 238 501 bytes, 15.4 KB under the
  margin and 23.6 KB under Tern's limit.
  - tern-plugin-kit's `css-strip` joins each style file into one line
    (10.8 KB: Simul's styles held 9 651 newlines). Tern reads the files as
    one sheet, a file to a line, so a style error's line and column now
    point into that line: `css-strip --where . LINE COLUMN` gives the
    source file and line.
  - 169 rules under the roster prefix name an `.ar-` class in every
    selector, so only Simul's nodes can match them. They take
    `.sf-region.sf-region`: the same weight and order without the surface
    test, 24 bytes less each (4.5 KB). The region's own rules and the
    rules for Tern's nodes keep `.sf-region[data-surface=…]`; base.css
    says which to use. Simul's main, layer and dock are each a roster
    region, so the same nodes match.
- **Checks.** `tools/layout-diff.sh` records all 70 screens again (the
  projects toggle, a tap on the project name, the lane toggle back to the
  agents, and the keys sheet's Close in place of the controls the pivot
  and the tour changed). Each change was compared with the build before
  it: the same nodes, sizes and pixels on every screen but for scrollbar
  fades, spinner and clock frames and a sheet on the phone that Tern drew
  in its other presentation (its `ph` class: edge to edge or floating).
  That class also flips between two opens of the same sheet in one build.

## Changes in 0.267.0

- **One cache-line rule for every card** (`Card.top_edge`). Every card has
  its cache line but a working agent's in the working lane, whose cache
  renews with each call. New: an agent that waits in the working lane (a
  lead waiting on its workers), a parked agent that needs you, and an idle
  card that omp compacted while idle (its dashed line to cold; before, only
  a needs-you card drew it). Gone: the line on a crew card in the working
  lane while its lead works and no member needs you. A needs-you card keeps
  its line whatever state Tern lists (an agent Tern stopped drawing reads as
  working).
- **A waiting card in the working lane says when omp compacts it** on its
  context line (`VCold.line` and `VCold.decorate`, as the needs-you and idle
  cards do).
- **A needs-you card opened in the projects view leads with the needs lamp**,
  as its line there does (idle for a snoozed agent).
- **Cards are built, not patched** (no visible change; the drawn trees of 39
  cases matched 0.266.1 before the changes above). A crew card is built in
  place of its root's card (`Crew.card`) instead of replacing a finished
  one, which also stops drawing the root's whole open card only to throw it
  away. The outer node of every card comes from one function
  (`Card.classes`, `Card.finish`): the menu, the copy check, the arrival,
  a snoozed card's wake row. The wake tick, a closed card's marks and the
  arrival's banners go where the card puts them (`Snooze.tick`,
  `Marks.place`, `Arrival.decorate` with the card's parts and header row),
  so `Snooze.idle_lane` and the searches for `main` and `head` are gone.
  The history rows use `Card.head_row`; one `Card.copied` gives every copy
  check.
- **A crew's tabs you are not on keep their form tabs** (review of this
  release). The lead's thrown-away card used to feed its drawer's tab cache;
  now `Crew.card` asks `VDrawer.remember` for every tab you are not on (the
  lead, and now the workers too), so coming back to a form tab omp drew
  meanwhile shows it, not omp's other tab dimmed and inert.
- **Context choices open and answer in a crew tab.** `VCold` read its state
  from the copy of `ui` a crew tab draws with, so a tap on **Context
  choices** in a crew tab opened nothing (already so for needs-you and idle
  members). It now reads the roster's own `ui` (`ctx.ui_root`), as `VDrawer`
  does. Its rows' paths follow the card as the roster finds it
  (`ctx.card_path`: the crew's card, or the project card in the projects
  view, where they named the lane's path before), and a tap on one in an
  open crew card goes to its picked tab (`ui.crew_active`), not the lead
  the card's key names.
- New fixture scenario `idle-compact-done`: idle-compact with the compacted
  agent marked done, so the idle lane shows its dashed line.

## Changes in 0.266.2

- **The tour's open-card step starts "It shows the last turn."** (user,
  2026-11-26), on the Mac and the phone.

## Changes in 0.266.1

- **Plainer, shorter tour and Key hints copy** (user, 2026-11-26: "i
  dislike your copywriting"). Titles shrink to Three lanes, Open card,
  Cache line, Find, New agent, Key hints (Hints off with hints off) and
  Projects and settings; the lanes read "Needs you: agents waiting for
  you. Working: turns in progress. Idle: the rest."; key lists use `;`;
  the Key hints row's hint, Start over's and Show the tour's titles are
  shorter. No fact changed. Seen in a sandbox at 1280 × 860 and in the
  phone shell at 402 × 874: every card fits.

## Changes in 0.266.0

- **The tour explains the cache line** (user, 2026-11-26: "we should also
  explain the cache ttl line in the tour"). A new third step, The cache
  clock, rings the line along the open card's top: it drains as the
  agent's prompt cache ages, turns red in its last quarter, and once the
  cache is cold the next reply makes the model read the whole context
  again, which is why Needs you puts the soonest deadline first. Same
  words on the Mac and the phone; six steps now.
- **The phone's open-card step no longer says a tap jumps** (the user: "tap
  the card to jump to its pane - doesn't work on mobile"). It says what
  the phone does: tap its header to fold it, the header above or below for
  the card before or after, touch and hold for more.
- **Checks.** Seen in a sandbox at 1280 × 860 and in the phone shell at
  402 × 874: the cache step rings the line in a light outline (the open
  card keeps its accent ring), and the six steps end on Done. The card
  lost its shadow to fit the ring: the styles total 253 885 bytes as
  loaded, 67 bytes inside the 8 KiB margin.

## Changes in 0.265.0

- **The cache line no longer fades once you have seen the agent** (user,
  2026-11-26, of the 60 % fade: "that seems wrong"). The line says how long
  until the prompt cache goes cold, and a reply costs the same whether or not
  you looked at the pane; the fade, carried from the bar's queue marker in
  0.18.0, made the line of the card you work with hardest to read. The bar
  keeps its own seen marker. `C.Cache` loses `seen` (`is-seen` and its CSS
  are gone).
- **A warm idle card opened in the projects view has its cache line**, as in
  the idle lane and as a needs-you card opened there already had. Before
  0.263.1 only the idle lane's code drew it, so the projects view never did;
  that was where the code sat, not a choice (user, 2026-11-26: "why do
  project cards not get the cache line?").

## Changes in 0.264.0

- **The tour on the phone too** (user, 2026-11-26: "the phone should also
  get a tour button?", then "the tour isn't meant to be just about keys").
  On a touch layout the tour runs with tap words: the lane toggle (tap to
  switch lanes, hold for idle and the agents you left), the open card (tap
  to jump, its header to fold, hold for more), Find, ＋, and the projects
  toggle with its hold. The card sits over the foot row, the full width,
  and rings each control; for the open card the lane is lit, as the card
  lives in the lane's carousel. The projects toggle's hold has **Show the
  tour**, above Settings. The tour ends once for every device: if you saw
  it on the Mac it does not start by itself on the phone.
- **Checks.** `tests/row.test.luau` checks the hold's rows. Seen in a
  sandbox in Tern's phone shell at 402 × 874 and on its side (874 × 402):
  the five steps by taps on Next, Skip tour, the hold's Show the tour, and
  the Mac layout unchanged after the phone. The phone shell is a Mac window:
  a real iPhone's touch was not tested. The styles total 253 940 bytes as
  loaded, 12 bytes inside the 8 KiB margin.

## Changes in 0.263.1

- **One owner for an idle card's cache line.** 0.262.1 stopped the idle
  lane from adding a second cache line to a crew card, but the lane still
  added the line to cards that were already drawn, guessing what the card
  had drawn. Now `Card.member` draws the line for a warm idle-lane card
  (as `needs_card` does for a needs-you card), and `Snooze.idle_lane` keeps
  only the tier start, the wake tick and the wake row. A crew card keeps its
  own line (`Crew.render`), a crew member's tab and the projects view draw
  none, as before. The drawn tree is the same for the plain, open, parked,
  seen and snoozed idle cards (compared against 0.263.0), less the
  `is-warm` class that nothing read. The line now also carries the card's
  menu, as a needs-you card's line does.
- **Tests refuse what Tern refuses.** The view tests (`view_agents`,
  `view_projects`) fail any drawn tree where a node has two children with
  one key (`Fake.duplicate_key`), with Tern's own message; a warm idle crew
  card, closed and open, is drawn there. On 0.262.0 this test fails with
  the error the live log showed.

## Changes in 0.263.0

- **Start the tour yourself** (user, 2026-11-26: "should be able to start
  the tour manually"). The keys sheet (`?`) has **Show the tour** beside
  Close on the Mac: it closes the sheet and starts the tour at its first
  step in this window, whether or not you saw it before. Settings ›
  Display › Key hints › **Start over** now brings back the key hints only.
- **Checks.** Seen in a sandbox on the fixture at 1280 × 860: `?`, Show
  the tour, the five steps; Start over brought the folded dock back with
  no tour.

## Changes in 0.262.1

- **A warm crew card in the idle lane draws again.** `Snooze.idle_lane`
  gave every warm idle card a cache line, and a crew card already had its
  own (`Crew.render`): two children keyed `cache`, so Tern refused the whole
  view ("duplicate child key", 2026-11-26 from 18:12 until the lead's cache
  went cold). The idle lane now adds the line only to a card without one.
  Test: `tests/idle.test.luau`.

## Changes in 0.262.0

- **Key hints go once you know the keys** (user, 2026-11-26: "I don't
  think the keys bar should be permanently there. What's a better way to
  reduce clutter when the user knows basic nav and can access the menu
  themselves?"; he chose design A of `prototype/hints` "with the tour").
  The Mac dock no longer repeats the keys the foot row shows with caps
  (`/` Find, `n` New agent). Each hint counts the uses of its key while it
  shows and goes after three (`?` after one). Once `h` `l`, `j` `k` and
  `?` are learned, the card verbs (`x`, `d`, `s`, `g`, `r` …) go with them;
  `?` and the card's menu still list them. A sheet, the reply field or a
  dialog's keys bring their own hints until those are learned too. With
  no hint and no notice the dock folds away and the lanes gain its 37 px.
  The counts live in kv `hints_learned` (`lib/hints.luau`).
- **Settings › Display › Keys › Key hints**: **Learning** (default),
  **Always** (every key valid now) or **Off** (the dock shows only a
  notice, as on the phone). **Start over** in the same row shows every
  hint and the tour again.
- **A first-run tour on the Mac** (`lib/tour.luau`, the Spotlight design of
  `prototype/onboarding` ported to today's roster): five steps over the
  real roster: the three lanes, the open card, find, a new agent and where
  the keys live. `→` or `⏎` goes on, `←` back; `esc`, Skip tour and Done
  end it and set kv `tour_seen`, so it shows once in every window
  (everyone who updates sees it once too). It waits, drawing nothing and
  taking no key, while a sheet, a form, find, a field, a project's page,
  the view menu or a popover is up, or another view; it closes none of
  them, so a form restored after a reload keeps its text. It never starts
  on a touch layout. Only the hints in sight count a use: a narrow pane
  hides some, and a dock whose last hints are hidden folds too.
- **Checks.** `tests/hints.test.luau` (key matching, learning, the modes,
  Start over). The roster harness seeds `tour_seen`, as a user who saw the
  tour. Seen in a sandbox on the fixture at 1280 × 860 and 760 × 900, and
  at phone size in Tern's phone shell (no tour, no dock); the tour hid
  while Projects, find and the view menu were up and kept no key from
  them. Two `reviewer` passes on the branch found a form the tour closed,
  keys it took with no card showing or from a marked request's pop-out,
  a Start over that reopened the tour in other windows, a card off the
  pane, and hints counted or kept that the dock did not show; all fixed.
  Not seen: the card's place when Needs you is the only lane or there is
  none (no fixture has that). The styles total 253 882 bytes as loaded,
  70 bytes inside the 8 KiB margin, with tern-plugin-kit's `css-strip` now
  also dropping the spaces around a comma and `>` (about 2 KB here; the
  same tokens for all 49 style files of the plugins, checked with
  tinycss2).

## Changes in 0.261.1

- **The icon and word in each send cell are centred** (user, 2026-11-26:
  "the icons at the top look off. can we centre them?"). 0.261.0 dropped
  the vertical centring to fit the styles margin, so a one-line cell
  (`steer`) drew its icon at the top beside two-line cells. The cells
  centre their content again (`justify-content: center`).
- **Room for it: two dead cache-line declarations go.** The cache meter's
  `height: 17px` was always beaten by the later `height: 4px` of the same
  selector, and its track's first `top: 0` repeated the later one. With
  the centring the styles shrink by 63 bytes as loaded.
- **Checks.** `tools/layout-diff.sh` shows no change between main and this
  build on the five landscape phone screens it records (cache meters
  included); its next step, `.ar-row-views`, is gone since the pivot, so
  it stops there. Its lane taps now name the lane toggle
  (`.ar-row-lt:not(.ar-row-pt)`): the first `.ar-row-lane` is now the
  projects toggle.

## Changes in 0.261.0

- **The ways to send to a working agent fit one row** (user, 2026-11-26:
  "simul shows options when submitting to a working agent, but the sheet
  breaks rows on mobile"; he chose design B of `prototype/send-modes`).
  After the send, `steer`, `after the turn` and `interrupt and send` are
  three equal cells in one row, each with its icon over omp's word (send,
  clock, stop). The question line `How should omp take it?` and the Back
  button are gone: on the phone the three buttons wrapped and Back fell
  to a row of its own. An edit of the text or a tap in the field closes
  the choice and the send arrow comes back; `esc` still closes it on the
  Mac. The cells show no key caps; the dock names `⌃1`–`⌃3`.
- **A held send uses the same words** (the user: "sending a steer shows a
  'next step' badge: should use consistent terms"). The badge on a held
  send said `Next step` or `End of turn`, and a command held for the
  turn's end `After this turn`. They now say `steer` and `after the
  turn`, as the choice, the dock and the quick chips do.
- **Checks.** `tests/view_agents.test.luau` checks the new badge words.
  Seen in a sandbox on the fixture at phone size (402 × 874) and on the
  Mac; the phone preset is a Mac window in Tern's phone shell, so the
  iPhone keyboard is not proven. The styles total 253 947 bytes as
  loaded, 5 bytes inside the 8 KiB margin.

## Changes in 0.260.2

- **A worker that reported to its lead stays out of needs you** (user,
  2026-11-26: "shouldnt a crew go to working when i message the lead? the
  current tern-plugins crew card stayed in needs you"). Six workers held
  their crew card in needs you while the lead worked. Each one's last turn
  began with the lead's follow-up to its report ("Keep the edge… no more
  changes"), a message that asks no reply. Simul could not tell that
  follow-up from the lead's answer to a question, so it did not know what
  the turn worked on, and no reply to the lead counted. The lead's next
  turn then dropped the reply, and the worker went back to needs you as a
  finished turn. omp's feed now says what the turn's first message answers
  (`turn.re_question`): a question of the worker, or a hand that asked
  nothing, such as its report. A follow-up to a report that answered its
  request works on no request, so a reply or a report to the lead keeps
  the worker idle after the lead moves on. A follow-up to a hand that left
  its request open (the worker only acknowledged the lead's answer) still
  works on that request (`turn.task`), and only a reply to it counts. The
  feed knows the ids of the worker's reports before the
  lead can answer them, also after a resume of the session. A transcript
  read (while the feed is away) cannot tell, so it leaves such a turn
  unknown as before; it now keeps a hand's receipt (`delivered`).
- **The automatic report counts when it names no request.** A turn on no
  request sends its report without `re:`. Placement and the classifier's
  skip took only a hand with `re:`, so such a report left the worker in
  needs you. Now any reply, and any message that asks nothing, is a report
  for such a turn. A question to the lead is not, even with a `re:`.
- **The lead hears what a worker did after its follow-up.** omp takes the
  lead's message into the worker's running turn when it comes just after
  the worker's reply (here 0.2 s later). The turn already held the reply,
  so it sent no report, and the lead never heard of the work the follow-up
  asked for. Now a message to the lead counts only when it went after the
  lead's newest message in the turn (by order, not by clock). When that
  message asked for a reply and the turn has no open request of its own,
  the report answers that message.
- **A missing report says why.** omp's log gets one debug line,
  `tern-radar-feed: no report`, with the reason, for each turn a lead
  began that sends no report.
- These parts live in the omp extension: restart an omp to load them.
- **Checks.** `tests/links.test.luau`, `tests/transcript.test.luau` and
  `tests/feed-writer.test.ts` cover the follow-up to a report, an
  acknowledgement that keeps the open request, the report without `re:`,
  a question that is no report, the report after a steer in both orders,
  a report answered during its delivery, a resume, and the debug line. Not
  yet seen with live agents.

## Changes in 0.260.1

- **The working count is back to `5` and `+11 in crews`** (user,
  2026-11-26: "it actually looks visually heavier, maybe the old way was
  better"). The `5(16)` of 0.260.0 put a second large number in the
  header. The lane header and the phone's lane toggle are as in 0.259.2.

## Changes in 0.260.0

- **The working count reads cards, then agents** (user, 2026-11-26:
  "it makes more sense to show 4(8) where 4 is the number of working
  cards, 8 the number of working agents"). The working lane header and
  the phone's lane toggle showed working cards plus the agents that work
  inside a crew card in needs you (`+2 in crews`, `1+2`). They now show
  `4(8)`: 4 working cards and 8 working agents. The agents count each
  agent whose own lane is working, the working members of every crew
  card included, plus the closed windows' working rows. When the two
  numbers are the same, the count is one number. An empty working lane
  still says how many agents work in a crew card in Needs you.
- **Checks.** `tests/view_agents.test.luau` checks `cards(agents)` in the
  header and on the toggle. Not seen in a sandbox or on the iPhone; at
  360 px the toggle had room for `Working 1+2` only (0.220.3), so a
  two-digit agent count may be cut there.

## Changes in 0.259.2

- **The × on a pasted image or text follows the theme** (user,
  2026-11-26: "do the black x"). The remove button on a paste tile was a
  70% black disc with a white × in every theme, the one control of the
  roster that ignored Tern's colours. It is now a disc of the card's
  surface with a thin line ring and the icon buttons' grey ×
  (`cards.css`). The styles grow 17 bytes (253 944 as loaded, 8 bytes
  inside the 8 KiB margin). Checked in a sandbox on a text paste: Mac
  dark and light, phone dark; not on an image tile.

## Changes in 0.259.1

- **A reload no longer hides a roster update from other panes.** When
  Tern's kv lost an update and put a stored list's pointer back to an
  older revision, a window that reloaded before the pointer was repaired
  could write its next list under the same revision and file that other
  panes already held, and they kept showing the older list. A writer's
  first write of a key now starts above the revision in both of the key's
  files.

## Changes in 0.259.0

Fixes from the 2026-11-26 audits. Each fix was checked against this
release's code first and then reviewed. Findings that no longer applied
(the background areas agent and the paste-and-Enter handoff are gone;
Tern 0.9.16 and later no longer drop due timers) were closed without
code.

- **Restart and bring here stop omp only when they can finish.** An
  own-program restart takes the pane-layout lock before it stops omp, and
  checks the foreground process again after it gets the lock. The lock is
  in your own temporary folder, not a shared path in `/tmp`. A failure
  after omp stopped says so and says where to resume it. When omp outlives
  its closed pane, bring here says the pane closed and the row leaves; a
  time-out it cannot judge says the pane may be closed.
- **Commands Simul types or copies are quoted for fish too.** A quote or
  backslash in a folder or session name is written outside single quotes,
  so fish and POSIX shells read it the same way. A name with a control
  character gets no typed command, no copied command and no bring here,
  and the roster does not count that agent as restartable.
- **Private folders for pasted files.** Pasted images, long pasted text
  and the classifier's pause marker live in your own private temporary
  folder (mode 700, new files only). A temporary agent starts in a new
  folder that Simul makes there. A paste or temporary start that fails on
  that folder says which folder and why. A draft that names a paste file
  outside the folder is not sent as bare text.
- **Leftover task folders keep unpushed work.** The project page no
  longer deletes a leftover clone whose only copy of work is a
  detached-HEAD commit, a stash or a tag. A removal's second tap acts only
  on the folder that the first tap asked about.
- **A closed roster's list frees its data.** Deleting a roster list
  removes the slot file that held it; the offline kv sweep removes the
  rest. `kv-sweep.sh --apply` refuses to run while Tern runs, saves the
  slot files it removes with its backup, and prints how to put them back.
- **Layers keep their last counts when a read fails.** A failed forge
  read (signed out, offline, refused, rate-limited) keeps each project's
  last counts instead of clearing them. Git reads run no program a
  repository's own settings name; a repository with its own filter driver
  shows no git facts.
- **Classifier failures.** A model omp cannot use no longer pauses the
  classifier for 10 minutes. Settings shows the last failure under the
  model row, with its time and the real end of any pause, and the model
  row says which turns are sent, what they hold and whose quota they use.
- **The feed file keeps its size bound.** The omp extension never writes
  a feed over 61 440 bytes: it sheds detail in a fixed order, shortens
  the prompt (keeping a handoff's envelope line whole) instead of dropping
  it, and bounds model names and ids. A document that still cannot fit is
  not written. A subagent whose agent name has a capital letter shows once,
  not twice. The feed reader forgets sessions it no longer lists.
- **The export and the bar.** The attention file is mode 600 in a folder
  made mode 700. A file the bar cannot use hides the pill and is reported
  once in SketchyBar's log. Hyper+A still brings Tern forward when the
  export is stale. Kanata's port is trusted only while root's kanata
  listens on it. ⌃⌥⌘1–5 jump to the agent the bar shows, in the window
  that exported it.
- **Smaller fixes.** A nested repeat in an areas pattern no longer stalls
  the window. Session summaries read only the last 256 KB of each file,
  and the preview says when no reply was found in that part. A lone
  surrogate in the areas file reads as U+FFFD. Simul's look at your panes
  goes on after a failed read of its settings. The roster keeps at most
  2000 subagent files' details instead of every one it ever saw. An
  unlinked omp agent no longer gets a parked agent's transcript in the
  same folder.
- **Docs.** Install lists every command id; on Linux and Windows only the
  next-attention and back commands have keys. DESIGN.md and PRODUCT.md
  match the code again.

## Changes in 0.258.3

- **"Desktop", not "Mac", where a setting means any computer** (user,
  2026-11-26: "uses 'Mac' but i dont see why simul isnt cross-platform").
  The active card's first line is **Desktop**: it applies wherever Tern
  is not its phone client (`html.tn-phone`), not only on macOS. The Return
  key's Auto hint says what it reads, the pane's size ("sends in a large
  pane, adds a line on the phone or in a small pane"). Text that names a
  macOS feature still says Mac: the Focus, Universal Clipboard.

## Changes in 0.258.2

- **A tap on an open crew card's header closes it** (user, 2026-11-26:
  "i cant collapse a crew card by clicking its header the same way i can
  collapse other cards"). The header acts on the crew's root, but the open
  pane is the picked member (by default the first one that needs you), so
  `Route.tap` read the tap as one on a closed card and opened the crew
  again. A header tap on the open crew's root now closes it, as on every
  other card; with the picked member's reply field focused, the first tap
  only leaves the field. Proof: a fixture sandbox (`fixture-crew-both`)
  closed the crew on the second header tap; 0.258.1 kept it open.

## Changes in 0.258.1

- **Active card is one setting with a line per device** (user,
  2026-11-26: "the settings items need to be reunited under one with the
  two rows"). Settings → Display shows **Active card** once, its label and
  hint on the first line, with a **Mac** line (Ring by default) and a
  **Phone** line (Spotlight by default) under it; the phone line left the
  Phone group. Each line is still its own row for the cursor, ← → and
  Backspace. Rows take `of` (the device named beside the segments) and
  `joined` (the line continues the row above; `lib/v_sheets.luau`).

## Changes in 0.258.0

- **Active card: one setting for the Mac, one for the phone** (user,
  2026-11-26: Spotlight "looks nice" on the phone, but on the Mac "it can
  be beneficial to have them more visible"). Settings → Display has
  **Active card on the Mac** (Ring by default, as before) and, under
  Phone, **Active card on the phone** (Spotlight by default). A stored
  Spotlight choice stays the Mac's. One view serves the Mac and the phone,
  so both choices ride the root (`is-spot`, `is-spot-ph`) and the styles
  pick by `html.tn-phone`, which only the phone shell sets (the top-bar
  setting already relies on it on the iPhone). A Mac window keeps the Mac
  choice even when it is narrow enough for the phone layout: Tern's
  `@media` takes only `max-width`/`max-height`, so following the layout
  would have needed every Mac rule undone in the phone blocks. The device
  rules nest under one selector list each, and the context and cache
  lines' label rules nest under their shared prefix (`cards.css`), so the
  styles stay under the 8 KiB margin (253 634 bytes as loaded). Checked in
  a sandbox on the Mac and in Tern's phone client
  (all four Mac/phone combinations, the landing banners, the ring's cache
  line on its side); not yet on an iPhone.

## Changes in 0.257.2

Three faults in 0.256.0's skip, from a review of it:

- **Only a reply to the turn's request counts.** A turn that the lead's
  answer to a question began still works on the lead's first message (the
  writer's `task`); a reply to the answer alone skipped the classifier,
  and a member that still needed you could get `done` from the phrase
  rules. `Links.answered_lead` now wants the request placement keeps a
  report for: the prompt's own when it expects a reply, else `task`, else
  no skip.
- **A turn is skipped only once the lead took the reply.** 0.256.0 skipped
  at once, and a member whose lead then parked, exited or closed before it
  took the reply (placement then leaves the member to you) kept the phrase
  rules. Now the host waits: the turn gets the phrase rules once the
  reply's receipt says the lead's turn took it (`delivered`, which the
  member's own feed keeps), and goes to the classifier when no receipt
  comes within `Links.GRACE` (60 s by this machine's clock; a reply time
  in the future does not wait), or the lead is not listed, or is not an
  omp pane in a tab the windows report (`report_omp`: a parked or exited
  lead does not count). Meanwhile the phrase rules stand in, so the card
  has a reason if placement shows it to you. A taken reply idles the
  member for good, so nothing later needs the classifier. After a reload a
  stored phrase-rules reason is read again unless its lead took the reply.
- **An older classifier answer no longer wipes the new turn's reason.**
  Turn A still with the classifier when turn B was skipped: A's answer
  replaced B's phrase-rules reason, and B, attempted already, got none
  again. An answer for a turn older than the pane's settled newest attempt
  is now dropped.

## Changes in 0.257.1

- **The arrival banner on a crew card fills its header** (user,
  2026-11-26: "sometimes the completed agent banner under Simul's active
  card is half height"). The banner fills the header row of the card under
  the open one (`arrival.css`), and the carousel gave that row the header's
  band (34 px, 48 on the phone) only on a plain card. A crew card's row
  (`ar-crew-heading`) kept its one line: 15.8 px of the 34 px band in a
  1280 × 860 sandbox, 15 px of 48 on the phone. It now takes the same band
  (32.5 px drawn at the neighbour's 0.955 scale, as a plain card's row), so
  its title is centred in it too; in the two stacks it takes the band's room
  without a tint, as before. The carousel's runs of rules under the roster
  prefix now nest in one block (`tools/carousel-css.py`), which pays for the
  new selectors under the 8 KiB style margin. Not seen: a banner drawn on a
  crew card (no fixture lands an agent under one); the row's height is what
  the banner takes.

## Changes in 0.257.0

- **The ask button is the row's one picker; "Pick some…" is gone**
  (user, 2026-11-26). A turn whose one ask was "which of these" put
  "Pick some…" at the left of the quick row; any other turn with a tray
  put the round ask button at its right end. Which one you got hung on
  whether the reply marked the ask, which the card does not show, and an
  unmarked "which of these" got both, opening the same tray. Now every
  button left of the ask button sends, and the ask button alone opens
  something: the tray, or, for one marked "which of these" (which has no
  tray), its mark's pop-out. Its face counts the open asks; for one
  "which of these" its title reads "Pick the items" (`VAsks.ask_button`,
  which replaces `VAsks.open_count`). The `ask-show` act went with it.

## Changes in 0.256.0

- **A crew member's reply to its lead is not classified** (user,
  2026-11-26: the classifier should not run on "crew cards (while under
  lead) unless it does something needed there"). It ran on every finished
  turn of every omp pane in a tab: two thirds of the live calls were crew
  members. A turn now gets the phrase rules instead when the member reports
  to its lead (your leave crew counts), the lead's message began the turn,
  and the turn handed a reply to that message back to the lead
  (`Links.answered_lead`). The lead reads that reply and the member's card
  goes idle, so the classifier's requests showed only on the member's own
  tab. A member that finishes without replying is still classified: it
  needs you, and the crew card shows its question. Turns that began with
  your own prompt, top-level agents and leads are unchanged. Rumen missions
  and agents in closed windows were never classified.

## Changes in 0.255.0

- **The primary action is an opaque fill** (kit C6; user, 2026-11-26:
  "opaque fill for primary"). `.ar-btn.is-primary` was the accent at 18%
  with accent text; it is now `--accent-fill` with `--on-accent` (white
  where the theme has none) text and key caps, at 85% on hover, as the
  project page's title Save already was. The reply field's send arrow,
  the new-agent form's start arrow and its new-project next arrow take the
  same fill (they were `--accent`). An off primary (Resume with no
  session, an answer on its way) has no fill.
- **One primary per surface.** Opaque: a sheet's confirm, Save and
  Resume; a dialog card's Next, Submit or Show; a field step's Answer or
  Add note; Restart on a card Tern no longer draws; Bring back on a parked
  card; Stop following Focus after a Focus change; the Projects page's New
  agent. A form's field keeps a plain Answer (the form's Next or Submit is
  its primary), and New agent is plain while the page's Save shows.
- **omp's ask card takes the same fill.** Its primary button (Next,
  Submit, Show; Tern's `data-tone='accent'`) drew Tern's gradient face,
  edge and glow beside Simul's fill; in the roster it is now `--accent-fill`
  with `--on-accent` text and key caps and no shadow (base.css, beside
  `.ar-btn.is-primary`). Hide, Note and Skip stay plain chips.
- **Chosen segments and chips keep the tint**, now as `.is-on`: the
  settings and cold-card segments, the areas' list or regex, the
  classifier's Off, the quick action editor's state and mode chips, and
  the steer mode of a working agent's send. The tint token
  `--ar-primary` is now `--ar-tint`, and the Focus notice's tint reads
  `--ar-sel` (the same 14%).

## Changes in 0.254.1

- **A failed layer step no longer writes a stray global.** 0.206.0 moved the
  layers' busy flag into each poll (`layer_polls`, `have_poll`, set and
  cleared by `spawn_layers`) but left `layers_busy = false` in the two
  error branches around `run_layers`. That wrote an undeclared global
  (`luau-analyze`: `Unknown global 'layers_busy'`) and reset nothing. The
  two lines are gone; `spawn_layers` already clears each poll's flag when
  its process ends or fails to start.

## Changes in 0.254.0

- **A form card no longer waits on a transcript read** (follow-up to
  0.253.3). The omp feed now writes an open ask's whole form beside its
  status file (`<session>.ask`, `omp/FEED.md` §4.10) and names it in the
  feed (`ask_file`). The host reads that small file when the ask starts
  and gives its form to the card before the transcript's. The transcript
  is still read for the text before the form. This needs an omp started
  after the release; an older omp, and an ask from an `eval` cell, keep
  the transcript path.
- **A transcript read is about 4 times faster.** `head` over the 4 MiB
  window was most of a full read's time: the copy through `head -c` (70 to
  130 ms) and `head -n | wc -c` for the next offset (40 to 120 ms). The
  window now comes straight from `tail -c`, the offset from the file's
  size less its unfinished last line, and `awk` reads the file itself.
  Over KEYS's 4.9 MB file (load average about 40): 125 to 307 ms before,
  34 to 94 ms after. The output is byte for byte the same (checked on
  that file from five offsets, on a file with an unfinished last line, a
  file with no newline, and a file that grew after the stat).

## Changes in 0.253.3

- **A form card gets its form after a slow transcript read** (user,
  2026-11-26: "ask tool is failing on the KEYS session card"; a tap said
  "Answer this form in its pane"). The card takes the form from the ask
  call in the transcript. The host read that file once after the call,
  under a 2 s cap, and a read that failed was not tried again until the
  file changed. omp writes nothing while an ask waits, so after one
  timeout the card never had the form. KEYS's file was 4.9 MB, and the
  reader took 2.7 to 4.4 s over it on a loaded Mac (load average 144).
  A failed read is now tried again while the file stays the same, after
  2, 4, 8 … seconds (at most 60), and each retry gets more time (4 s,
  then 8 s). A good read resets both. A retry queues from the time it
  falls due, so it neither jumps ahead of a file that changed before then
  nor waits forever behind new changes. A read from a kept offset that a
  new feed binding started over while it ran is now dropped even when the
  file's size and time look the same again (its offset was the old one).

## Changes in 0.253.2

- **A hand from work that an eval cell left running stays out of later
  turns** (two reviews of 0.253.1). 0.253.1 recorded a `handoff` or
  `spawn` hand whenever the tool delivered. A cell's unawaited work can
  deliver in a later turn, and its reply to the lead then passed for that
  turn's reply, so the turn's own report to the lead did not go. omp's
  eval bridge names the `eval` call that made the tool call
  (`parentToolCallId`, with `programmatic`); the tool now records its hand
  only while that same call still runs in the current turn. A direct call
  and a subagent's call keep omp's tool-end path, as before 0.253.1.

## Changes in 0.253.1

- **A lead that spawns its workers from an eval cell waits under them**
  (user, 2026-11-26: "the rumen crew card is waiting on its workers. is
  it meant to be in needs you?"). omp's feed recorded a `handoff` or
  `spawn` hand only from omp's tool-end event, and a `tool.spawn(…)` call
  in an eval cell ends inside the `eval` call, so omp reports none. The
  rumen lead spawned 7 workers that way: its turn had no hands, Simul had
  no edges to the workers, and the idle lead put the whole crew in needs
  you while 5 workers still ran. The tools now record their hand when
  they deliver (`simul-feed.ts` `handed`; one hand per id, so a direct
  call's tool end adds none). An omp started before this release keeps
  the old extension until it restarts.

## Changes in 0.253.0

- **A failed reply no longer goes unseen** (user, 2026-11-26: "when such
  errors sending occur, i don't know about it because i end on a
  different card"). A send to a needs-you card folds that card and opens
  the next one at once. A refusal brought the card back closed, so its
  reason showed only if you went back to it. Now a refusal opens the
  failed card again if you are still on the card that the send opened,
  picked no card since, are not typing, have no find over the lane and no
  close of the failed card waits for its undo. Otherwise, while that card
  is off screen, the dock says the reason and names the agent, unless
  another notice still shows (roster.luau `absorb`).
- **A refused reply says which check failed.** Every refusal before the
  send (`not_sent`) showed `Not sent: the agent changed`, whatever the
  window's reason was: `the agent is gone`, `its state changed`, `its
  session changed`, `the agent is working` and others. The card now shows
  that reason (`Reply.failure`), as a refusal of an answer already did.
- **No refusals in the first moments after a reload.** A window half that
  loads starts with an empty agent list until its first poll ends. A send
  that reached it in that time (the block's action link runs at once)
  found no agent and was refused as `Not sent: the agent changed`. A
  release reloads every half: Simul went live five times between 06:56 and
  07:04 that morning. The user saw the refusal on WTREE at 07:01:50, 53 s
  after the 07:00:57 release; the agent had been idle since 06:59:33. That
  is the likely cause; the window's reason was not kept, so it is not
  proven. A record that names an agent now waits until the window's first
  list (`ctx.listed`, lib/actions.luau `handle`); receipts and records
  that name no agent go on as before.
- **Checks.** `tests/actions.test.luau` (a send before the first list
  waits, then goes), `tests/reply.test.luau` (a `not_sent` reason shows),
  `tests/send_fail.test.sh` (the real roster: a refusal reopens the card
  with its reason and text; after another card was picked, the dock names
  the agent instead).
  Fixture sandbox (`busy3`, 1280 × 860, `fixture-send-not_delivered`, a
  typed reply from the open card): this build kept that card open with
  `Not delivered: omp needs updating` and the text in its field; 0.252.3
  in the same steps opened the next card, with the failed card closed
  above it. The dock notice and the phone were not checked in a sandbox.

## Changes in 0.252.3

- **A dialog's Other and note fields no longer bounce as you type**
  (user, 2026-11-26: "typing a character on the first line … results in
  the text bouncing", "on an ask in the Other or notes fields"). Tern draws
  an editor's caret `--sf-lh` tall, and omp's ask form and card set that to
  20px. With Simul's 3px transparent caret border the caret's box was 23px
  in a 19.5px line, so Tern's caret follow scrolled the text by up to 3px
  and the next render scrolled it back. The caret is now 16.5px plus the
  3px border in every capped Simul field (reply, dialog fields, Settings,
  project page, new-agent message), whatever `--sf-lh` is (cards.css).
- **Checks.** Fixture sandbox (`askdrawer`, FORM's Other field, 1280 ×
  860), eleven keys sent as real key events, the text's offset read about
  every 50 ms: 0.252.0 moved it between 0, 2 and 3px; this build kept it
  at 0. Not checked against a live omp 19 ask card, which sets the same
  20px.

## Changes in 0.252.2

- **An eval cell's ask shows its form while omp's feed runs** (user,
  2026-11-26: "ARENA still doesnt show questions?"). 0.250.1 taught the
  transcript to read a form that an `eval` cell asks with (`tool.ask`), but
  with a fresh feed the host reads the transcript only when the feed says
  it must, and ARENA's feed showed no dialog and no wait: only a running
  `eval`. So the transcript was never read, the card had no form, and its
  19 rows read "Verdict" with no legend or text. A running `eval` cell now
  asks for the transcript read (`Transcript.feed_needs_detail`). ARENA's
  feed file showed the shape: `dialog` and `wait` null, the last tool an
  `eval` with no `ended_at`. Check: `feed: a running eval cell reads the
  transcript (it may ask)`.

## Changes in 0.252.1

- **The feed sends omp's model and thinking keys again under omp 19.2**
  (`tern-radar-feed: keybindings failed` in `~/.omp/logs` since omp
  19.2.0, 2026-11-25). omp 19.2.0 removed `@oh-my-pi/pi-tui/keybindings`;
  the feed now reads `getKeybindings().keysFor(id)` from
  `@oh-my-pi/pi-coding-agent/config/keybindings/keybindings`, so the feed
  has `keys` again (it had none since omp 19.2.0). Probed on omp 19.2.1:
  `ctrl+p`, `shift+ctrl+p`, `shift+tab`.

## Changes in 0.252.0

- **Run shell code without leaving the card.** Review the command, then use
  Tern's play icon to run it in the agent's folder. The output appears below
  the code instead of in a new tab. Copy turns into a check. Both icons stay
  visible without hover; an unknown folder or a shortened message leaves
  only Copy. In a Tern 0.9.35 sandbox, a click and a phone-shell tap both
  ran `pwd` in the requested folder. Clear removed the output.
## Changes in 0.251.2

- **A long ask keeps its form on the card** (user, 2026-11-26, phone
  shot of FAULTS: Question 2's options read "B. Show the replace…" and
  "A. Keep the real te…"). The transcript reader cuts each line at 64 KiB,
  and FAULTS's ask entry, thinking plus a form with two tables, was 75 KB.
  It became a stub, so the card had no form and drew omp's folded pills,
  which omp clips itself. An assistant entry that holds an ask call
  (`"name":"ask"`, or `tool.ask(` in an eval cell) may now take the
  output cap, 256 KiB, in the reader (`ask_cap`) and in
  `Transcript.advance`. Checks: `line cap: an ask call's entry comes back
  whole` (tests/reader.test.sh) and `ask context: an ask call's entry over
  the line cap stays whole`.

## Changes in 0.251.1

- **Answers, steers and recalls reach omp 19.2 again** (user, 2026-11-26:
  "when i input text in Other and Submit, my view switches to a new active
  card, yet the ask was not dispatched"). omp 19.2 takes a node event only
  when it names the surface it is for (`sf`, as Tern's own clicks do); it
  dropped every event Simul sent, and logged "TSP: ignored malformed or
  unknown event". So a card's Submit folded the card, the pane never
  changed, and after 15 s the answer was refused ("omp did not take the
  answers in time"). The same held for every other event to omp's
  composer: a reply over typed text, a steer, a recall of a queued
  message, an interrupt, and closing a BTW sheet. Each now names the
  surface of the read it came from (`surface.id`: lib/ask.luau
  `Ask.surface_id`, `Ask.stamp`; `simul.composer`'s `sf`). Proven in a
  sandbox with a real omp 19.2.1 on Tern 0.9.35: before the fix, Other
  with text and a plain pick both timed out with the pane unchanged; after
  it, omp returned `{"channel": "probe answer"}` and `{"channel":
  "stable"}`, and a reply over a draft in omp's field went and put the
  draft back. Test: `form: each event names the surface the dialog was
  read from`.

## Changes in 0.251.0

- **An ask card shows up to 40 questions, not 8** (user, 2026-11-26: "why
  only 8 questions? show all of them in the card"). The list kept a form's
  first `LIMIT.options` (8) fields, the cap for a question's options, so
  ARENA's 19 questions showed as 8 and the rest could be answered only in
  the pane. Forms now have their own cap, `LIMIT.fields` (40), in the
  list (lib/ask.luau `Ask.dialog`), the card's answers
  (lib/form_answers.luau) and the card (lib/v_drawer.luau). A question
  still shows at most 8 options.

## Changes in 0.250.1

- **An ask card shows each fieldset's text, and an `eval` cell's ask shows
  its form** (user, 2026-11-26: "the ARENA card in simul presents an ask
  tool, but text is missing"). ARENA built a 19-question form in a Python
  cell and asked from a JS cell (`const f = await read("local://4.log");
  await tool.ask({html: f.trim()})`). The transcript held no `ask` call,
  so the card had no form: every row read "Verdict", with no legend and
  none of the file, date and reach each fieldset's `<p>` named. Now an
  `eval` call whose code holds `tool.ask(` counts as an ask
  (lib/transcript.luau `eval_ask`): its form is the plain string the cell
  writes after `html`, else the file the cell reads (`local://` resolves
  to the `local/` folder beside the session file). The cell's result is
  the answer. The card also draws a fieldset's text above each field
  (lib/form.luau `Field.lead`), which it dropped for every form; without
  the form it takes the open fieldset's text from omp's tree. A form of
  more than eight questions now keeps its form: the card compared all its
  fields with the eight the list keeps and dropped it. Proven by tests
  (`eval ask: …`, `card: a fieldset's text shows under its legend`) and a
  parse of ARENA's real session tail and `local/4.log`: 19 fields, each
  with its legend and text. The card itself was not looked at in a
  sandbox.

## Changes in 0.250.0

- **The new-agent form goes back where you started it** (user,
  2026-11-26: "if i click "Start" on a simul layer that fills a prompt in
  the composer, i cant easily get back to the prior page"). Opening the
  form closed the project page and the view menu's layer list or layer
  sheet, and nothing brought them back: `←` showed the project list and
  `Esc` or `×` showed the bare projects view. Now the form keeps what it
  closed and puts it back once its exit is over (`Esc`, `×`, `←`). A form
  that opened at step 2 (a layer's draft such as Health's Fix, a project
  page's fix or `n`, a project card's `+`) has no step 1 behind it, so its
  `←` and a fresh `⌫` on an empty message close it too, while the message
  is still the one it opened with; a message you changed goes with `←` to
  the project list, as before. A page fix scrolls the page back to its
  checks. `←`'s tooltip names where it goes ("Back to release", "Back to
  the layer", "Back to the projects"). A start still ends on the projects
  view, where the new agent's card drops in; it brings back a layer list
  or sheet but no page. A page whose project left the list while the form
  was up (a Focus change, its last session closed) stays closed, and so
  does one whose name now belongs to another project's folder. A sheet
  you open during the form's exit (`,` for Settings) cancels the return.
  `←` from a project list the form reached keeps to that list. A form
  opened by the launcher keeps `←` to its project list. Opening an agent
  or resuming a session from the form's details goes to that agent, not
  back.
- **Checks.** `tests/new_agent.test.luau` (when `←` leaves, its label, the
  restore, its view and Focus guards) and the new
  `tests/new_origin.test.sh` (the real roster through the exit timer and
  the render: `←`, `⌫` and `Esc` from a page and a layer sheet, a typed
  message, a start, the launcher). Sandbox, fixture: Health's Fix on a
  scrolled projects view, then `←`, kept the scroll; a page's "Fix with
  agent", then `Esc` or `←`, brought the page back at 1280 × 860 and
  390 × 844.
- Not changed: a tap on a card's Fix while the layer sheet is open only
  closes the sheet, as before (a tap outside a popover closes it first),
  so no form opens. The visible `←` shows no word: only its tooltip and
  label name the place.

## Changes in 0.249.2

- **A crew's member tabs show on a phone on its side** (user, 2026-11-26:
  "yes fix the sideways one too"). At 500 px high or less the carousel lets
  every part of the open card shrink (`.ar-card.cs-n0 > * { flex: 0 1
  auto }`, carousel.css), and that rule beat the tab row's `flex: none`, so
  the row shrank to its 4 px of padding and no tab showed. 0.248.7 did the
  same. The tab row's rules now start with `.ar-card`, which outranks it;
  the two short-layout rules for the row are one rule. Sandbox, crew of
  ten at 874 × 402: the row is 28 px high, all ten tabs show, and a tap
  on the seventh picks it. The row keeps its width at 1280 × 860, 760 ×
  900, 390 × 844 and 480 × 450.

## Changes in 0.249.1

Two faults a review of 0.249.0 found, both worse than 0.248.7:

- **A long title word no longer pushes a question out of a closed crew's
  line.** A member's name could take a word of any length from its title
  (`W1 WWWW…`), and the one-line preview puts the name before the
  question. A name word now has 3 to 12 letters; a member with none gets
  its number.
- **The tab row is as wide as the card allows at each margin.** The cap
  took 20 px off the card's width in every layout, but at 520 px or
  narrower the row's margins are 6 px, so a row that just fit in 0.248.7
  scrolled by 8 px. The cap now follows the margin (`--m`). Sandbox, crew
  of ten: the row is the card's width less 20 px wide, 12 px on a phone
  (346 of 360), and 20 px in a 480 × 450 window.
- **Checks.** `tests/view_agents.test.luau`: a 100-letter word falls back
  to a number.
- Not changed: on a phone on its side (874 × 402) the open crew card
  draws its tab row 4 px high, so no tab shows. 0.248.7 did the same.

## Changes in 0.249.0

- **A crew's member tabs scroll sideways** (user, 2026-11-26: "the tab
  row on the card doesnt fit, but i cant horizontally scroll it either").
  The row was as wide as its tabs and ran out of the card, so a crew of
  seven on the phone hid three tabs with no way to reach them. The row now
  stops at the card's edge and scrolls sideways. A tab you pick keeps the
  row where it is, and `;` `'` scroll the picked tab into view.
- **The lead's tab comes first, then the members that need you**, then the
  rest in pane order (the order they started). So the tab past the right
  edge is never one that needs you. The header lamps and `;` `'` take the
  same order.
- **Members that share a tag get distinct names** (the user: "two agents with
  the same title beginning (happens for forked sessions, or just because
  omp gives two sessions the same start)"). Each such member adds the
  first word of three letters or more that only its own title holds
  (`W1 notes`, `W1 tags`; `Fix links`, `Fix dates`). A member with no such
  word, as a fork with the lead's title or an untitled `omp`, gets a
  number in pane order (`LEAD 1`, `LEAD 2`, `omp 1`, `omp 2`). The names
  are on the tabs, the lamps' tooltips, the loose mark, the closed card's
  line and the Close and land buttons.
- **Checks.** `tests/view_agents.test.luau`: distinct names for a fork,
  two `omp`s and two titles that start the same; the tab order. A new
  fixture scenario, `crew-many`, has a crew of ten with all three cases.
  In a phone-shell sandbox a touch drag scrolled the row, and the offset
  stayed after a tab pick, after 4 s of renders and after a height change;
  on a 760 px Mac window, nine `'` presses scrolled the picked tab into
  view. Not proven: a swipe on the iPhone itself.

## Changes in 0.248.7

- **Spotlight and arrival banners, after a review** (user, 2026-11-25:
  "can you refactor anything to get it in? carefully review"). Two review
  rounds of 0.245.1–0.248.3 found these; all are fixed:
  - The card that holds the banners now lifts on hover (0.85) as the
    other cards do. Spotlight's fade is one variable, `--ar-so` (0.5,
    0.85 under the pointer), set on every card and read by both fades.
  - A parked card's banners stay bright. A parked card has no header
    row, so its banners sit directly in the card, where 0.248.3 faded
    them.
  - A card that is itself new and holds banners keeps its own arrival
    marks bright (the edge, the wash and `New`).
  - The banner card matches the other cards in the carousel. While a
    banner held, the card was at full strength (0.85 elsewhere), so its
    own half showed at 0.5 instead of 0.425 and its header band at full
    strength; when the banners went, the band and the card's edge
    stepped down. Now the carousel's 0.85 moves into the fade of its
    parts while a banner holds, the band takes the fade in its colour
    (`--ar-head` from `rgb(from … / calc(…))`; Tern does not read
    `calc()` in a `color-mix()` percentage), and on the way out the parts
    rise as the card falls (`ar-ld-dp`). Measured in a sandbox over 169
    frames from lit through the way out to plain: the card's own title
    stayed within 3 of 255 levels. Known gaps, all on the way out and
    under half a second: with the pointer on the card the title dips
    from 0.7225 to 0.425 and comes back (the way out starts at 0.425,
    since Tern does not read `var()` in a keyframe: a sandbox showed the
    bump); the band brightens by about 1 of 255 levels before it fades;
    and a card that is already fading after its own arrival, when only
    a moved hit area makes it the banner card, dips below 0.425 and
    comes back (0.248.3 jumped there too).
  - A copy's check on a card keeps its pop when the card's arrival
    fades out in Spotlight.
  - Removed a reduced-motion rule from 0.248.3 that never applied (a
    stronger rule always won). Under reduced motion a carousel card's
    arrival still fades out, as before 0.245.1: the block's
    `.ar-card.ar-ld-dim` is weaker than the carousel's fade rule.
- **Room for it: rules written once under the region.** The motion rules
  in cards.css, three selector lists in cards.css and new-agent.css, and
  the carousel's slot and z-order rules (tools/carousel-css.py) now sit
  in one nested `.sf-region[…]` block each instead of repeating it. The
  same rules come out in the same order: a script flattened the nesting
  of the old and new files and compared them. The styles load at 253872
  bytes, 80 under the test's margin.
- Checked in sandboxes on the fixture at 1280 × 860 dark against 0.248.3:
  Spotlight with no arrival, and with the pointer over a Working card,
  gave the same pixels (only a spinner frame differed); the pointer over
  the banner card lifts its own half and leaves the banner as it was.
  The phone, the light theme and a parked banner card were not checked
  in a sandbox.

## Changes in 0.248.6

- **A `/handoff` sent from a card ends when omp finishes it** (user,
  2026-11-25: FAULTS "finished a /handoff but simul didnt seem to
  realise"; the card kept "omp is handing off the context", then said
  delivery was not confirmed). Simul waited for a start toast,
  "Compacting context in the background…". omp 19.1 shows no such toast:
  it shows that text as a loader in its dock while it writes the summary
  (`handleCompactCommand`), then draws the transcript again and toasts
  "Compaction complete". The card never saw a start, so it waited out its
  300 s. Now the dock's loader counts as the start, also behind a running
  turn's own label, and the line above the field says it while omp works.
- **Checks.** `tests/commands.test.luau`: the label is the start, also
  behind a turn's label; a turn alone and a foreground `/compact` are not;
  the redraw ends it. A sandbox probe with a real omp 19.2.0 (2026-11-26)
  confirmed the dock shape: an `omp.working` row whose `omp.working.label`
  reads "Compacting context in the background…", no start toast, Tern
  listing the agent idle, then a redrawn transcript with a `Handed-off`
  divider and "Compaction complete". The tests use that shape.

## Changes in 0.248.5

- **Several loose workers no longer squeeze a crew's title** (user,
  2026-11-25, phone screenshot). The crew header named every loose worker
  in one line that never shrank: six untagged workers read `omp, omp, omp,
  omp, omp, omp loose`, and the title beside it wrapped to two letters a
  line down most of the card. One loose worker is still named; several
  now read as a count (`6 loose`), with their names in the tooltip and on
  their tabs.
- **Checks.** `tests/view_agents.test.luau`: one loose worker is named,
  two are counted and not listed. A new fixture scenario, `crew-loose`,
  has a finished lead with three untagged idle workers
  (`plugin.simul.fixture-crew-loose`).

## Changes in 0.248.4

- **A slash command leaves the reply field while omp runs it** (user,
  2026-11-25: "when i send /handoff or /compact in simul, i think the text
  stays in the composer, but i want to prepare my next msg"). A `/handoff`
  or `/compact` could hold the field for minutes while omp wrote its
  summary, and text typed meanwhile was joined to the command. Now the
  field empties once omp has the command, and the line above it still
  says what omp does (`omp is handing off the context`). Text you type
  there stays after the outcome. The send key waits until the command
  ends, as before. If omp refuses the command or it fails, the command
  comes back to the field when the field is empty; text you typed stays.
  A `/btw` question also leaves the field.
- A `/compact` sent to a working agent still waits in the field for the
  turn's end: that text is what goes then.
- **Checks.** `tests/reply.test.luau`: a running command empties the
  field, typed text survives the outcome, a failure restores only an empty
  field. `tests/actions.test.luau`: a pending side question now frees the
  field.

## Changes in 0.248.3

- **In Spotlight, only the banners stay bright on the card that holds
  them** (user, 2026-11-25: "when the banner is half width, it undims the
  non-banner half too. that seems wrong?"). 0.245.1 kept that whole card
  (`ar-ld-host`) at full strength, so a half-width banner lit the card's
  own half of the header and its body too. Now the fade goes down the path
  to the banners: the card's other parts, the main part's other rows and
  the header's other items fade as on the other cards; the banners do not.
  The card keeps that fade until its banners are gone, so it does not run
  the way-out fade (`ar-ld-dim`) as well. The new card itself still shows
  at full strength. That card gets no hover lift (0.85) while it holds
  banners: the styles have 36 bytes left under the test's margin. Reduced
  motion now also stops the way-out fade of a card's children in
  Spotlight. Checked in a sandbox on the `landing` fixture at 1280 × 860
  dark: with both banners, with one on the right (ATLAS's own half faded)
  and with one on the left (HARBOR's banner over ATLAS's faded half). The
  phone and the light theme were not checked; the change sets only opacity.

## Changes in 0.248.2

A lead that waits on the worker it just spawned waits in Working again
(user, 2026-11-25: PENTST's crew card sat in Needs you while its worker
ran the scan PENTST waited on).

- **A spawn's link no longer closes before the worker exists.** The lead's
  hand can reach the host before the new pane's omp writes its feed. On
  that poll the receiver had no facts, the link closed, and `Links.prepare`
  still marked its id known, so the link stayed shut for the rest of the
  lead's turn and the lead fell back to Needs you. A hand to a pane with no
  facts is now not marked known; the next poll opens the link.
- A lead caught by the old build stays in Needs you until its turn ends:
  its ledger already holds the id.
- Regression test in `tests/links.test.luau`; it fails on 0.248.1.

## Changes in 0.248.1

The phone drags too (user, 2026-11-25: "actually, the iOS darg support is
working and live").

- **No more ↑ ↓ on the settings lists.** The phone shows the grip and
  drags (touch and hold, then drag), as the Mac does; the arrow buttons,
  their `bx-up`/`bx-down` acts, `Areas.move` and the `html.tn-phone` swap
  are gone. `⌥↑` `⌥↓` still move the quick action at the cursor.
- Checked in a sandbox in the phone shell (402 × 874): the grip shows, no
  arrow does, and a touch drag reorders. Not checked on the physical
  iPhone.

## Changes in 0.248.0

Settings' ordered lists drag, as the eye menu's layers do (user,
2026-11-25: "simul has up/down arrows for some list reordering (ie, areas
in settings). but tern now supports drag and drag").

- **Drag a quick action or an area to its new place.** Settings ›
  Replies › Quick actions and Settings › Projects › Areas are each one
  Tern `drag` list; each line carries the eye menu's grip. A drop is one
  save: the quick actions go out as before, the areas file is written once
  (Areas.place: the area takes the dropped-on area's place). The cursor
  stays on its quick action, and `⌥↑` `⌥↓` still move it one place.
- **The phone keeps ↑ ↓.** The iPhone's Tern cannot drag yet, so in the
  phone shell the lines show the arrows and no grip; a Mac shows the grip
  and no arrows (`html.tn-phone`).
- **No drag while a field has the typing**, so a line never moves under
  the caret; the line being edited keeps its place in the tree even when
  another window adds or removes an action (`qa_count` holds still). The
  add line sits after the quick actions' list, so it does not drag. No
  area drag while this window saves an areas change; a drop made on an
  order the file no longer shows (a change from any window) is refused
  with "Not saved" rather than guessed at (Areas.place compares the order
  Areas.read shows). With two areas of one name, the list shows the
  first: a drop never carries it past the hidden one.
- A drop the block refuses (a failed save) shows in the new place until
  Tern puts the line back, about 1.5 s later (probe, Tern 0.9.34: a `drag`
  list whose block renders the old order returns to it after ~1.5 s).
- One grip for every drag list (`U.grip`, `.ar-grip`; the eye menu's was
  `.ar-vm-grip`). The model picker's and the quick actions' roster-prefixed
  rules moved into their nested blocks, to stay under the styles margin.
- Proven in a fixture sandbox (Tern 0.9.34, pointer drags with `ctl`):
  a quick action dragged down and up lands where dropped and is saved;
  the add line does not drag; areas dragged down
  and up rewrite `areas.json` in the new order; the phone shell shows ↑ ↓
  and no grip; editing a quick action after a drag still focuses its
  field. `tools/shots.sh settings` passes, and the model picker's pixels
  match the base. Not tried on a physical iPhone (its Tern cannot drag),
  nor on a Mac Tern older than 0.9.32, which hides the arrows and cannot
  drag: there `⌥↑` `⌥↓` still move a quick action, and areas cannot be
  reordered (as the eye menu's layers).

## Changes in 0.247.1

- **A long session's ask shows on its card** (user, 2026-11-25: "why am
  i getting 'answer in its pane' here"). `Ask.read_card` found omp 19's
  ask card as the last top-level node of the pane's `main` region, but it
  read `main` with a budget of `Ask.MAX_NODES` (600) nodes, and Tern cuts
  a capped read's children from the end. The DRAG session held 649
  top-level nodes, so the read stopped before the card, and the card said
  `Answer in its pane`. The shallow read now asks for 5000 nodes, as
  `lib/actions.luau` `MAIN_ROWS` does. Probed on the live DRAG pane: the
  card was node 649 of 649 (`omp.ask.card`). A session with more than
  5000 top-level nodes still shows `Answer in its pane`.

## Changes in 0.247.0

A long prompt pastes and sends as it does in omp's own field (user,
2026-11-25: "simul won't let me paste a large prompt, but omp directly in
a tern pane gives [its large-paste menu] … parity with tern/omp").

- **A long send goes through.** The outbox is one kv value of at most
  8 KiB, so a reply or a new agent's first message longer than about
  7 KB stopped at "Too long to send". Such a text now goes in a file
  beside the outbox (`lib/spill.luau`, in the plugin's data folder): the
  record names the file, the window reads it back before it sends, and
  the block removes it with the record. A file a lost record leaves goes
  after a day. The window reads only files of that folder with a name
  Simul gives. A send can hold up to 1 MiB.
- **A long paste folds into a token** (`lib/pastes.luau`), as omp folds
  one into its marker: a paste of more than 10 lines or 1,000 characters
  goes to a file in `/tmp/simul`, and the reply field, a dialog answer or
  the new agent's message holds the file glyph and `#<n>`. A tile below
  the field shows the number, the size and the first words, and an ×.
- **The tile offers omp's large-paste menu**: Wrapped (the text in
  `<attachment>` tags), File (the file's path, for the agent to read) and
  Inline (the text itself, the default, as omp sends a paste it did not
  ask about). In a reply the three chips and the × keep the phone's
  keyboard up.
- The send puts each paste in, exactly where its token is. A paste whose
  file macOS removed fails the send with "Pasted text #n is gone: paste it
  again", and the text stays. A pasted `!` shell command or `$ ` Python
  still asks for a second send, and a form's text field takes the paste's
  text. Drafts, queued sends and their recall keep their pastes; a saved
  draft names only files Simul wrote, and each paste and each long send
  gets a file of its own, also when the app's copy of the roster pastes
  in the same second. A long paste over a selection is one undo step.
- **Tern asks "Allow paste?" for a multi-line paste into Simul** (Tern
  0.9.34, found in a sandbox: Tern holds the paste behind its risky-paste
  dialog, and the block gets no key until it is answered). Simul cannot
  turn the dialog off; both answers now work. Paste Anyway keeps the
  lines, and Sanitize and Paste gives each line break as NEL (`ESC E`),
  which a paste now takes as a line break (`TextEdit.line_breaks`) where
  it used to drop the ESC and leave an `E`. Noted for Stencil in
  `dev/tern-bug-notes.md`.

Proven: `tests/pastes.test.luau`, the spill checks in
`tests/actions.test.luau`, `tests/paste_send.test.sh` (the real roster: a
114-line paste, Wrapped, sent past 8 KiB), and a fixture sandbox (Tern
0.9.34) at 1280 × 860, 760 × 900, 390 × 844 and 390 × 464 with the phone
shell: a 114-line paste became a token, Wrapped sent 12,028 characters to
the fixture agent, the spill file went with its record, File gave a new
agent the path, and a phone tap on a chip kept typing. The iPhone itself
was not checked.

## Changes in 0.246.0

A **Run** layer starts a project's commands from Simul and keeps track of
them (user, 2026-11-19: "i want to be able to run zensical docs on simul,
from simul, so i can view in browser. i also don't want to lose track of
processes it runs though"; design B of the run-commands prototype,
2026-11-25).

- **Commands come from the project's folder:** `mkdocs.yml` or
  `zensical.toml` (`zensical serve` or `mkdocs serve`), `package.json`
  scripts and `justfile` recipes. **+** on the Run row adds your own
  (`name: command`, in Tern's prompt). One command per name: yours first.
- **The Run row has at most three buttons:** your pins, then your own
  commands; with no pin, servers, then `test`, then `build`. **⋯ N more**
  shows every command with **Run** and **Pin**.
- **A run is a shell in Tern's deck.** Simul types the command there and
  parks the shell, so your view stays where it is. The row's facts show
  each run (`● docs:8000`, `test ✗1`). Its line has **Open** (its local
  address, in a browser beside Simul), **Log** or **Hide**, and **Stop**
  (`⌃C`); a run that ended has **↻** and **✕**. In cards by layer, the
  Run card lists every project's runs, failed first, with **Stop all**.
- **The widget bar can show Simul: runs**, with a hover card row for each
  run.
- **A project's page has a Commands card:** each command, where it came
  from, and Pin, ↑, Unpin, Forget and Add.
- Layer providers cannot take the id `run`.

[Projects › Run commands](docs/guide/projects-view.md#run-commands)

## Changes in 0.245.1

- **Spotlight no longer fades the arrival banners** (user, 2026-11-25:
  "when simul is in spotlight mode, the banners of incoming cards are
  dimmed"). Spotlight faded the children of every card but the active
  one, and a banner sits in the header of the card under the open one.
  A card an arrival lights (`ar-ld-lit`: the new card, and the card that
  holds the banners) now keeps full strength in Spotlight, as it already
  did over the carousel's fade, and fades back over 420 ms when the hold
  ends (`ar-ld-dim`). Checked in a sandbox on the `landing` fixture at
  1280 × 860 dark, before and after: the banners and the new card show
  at full strength, then fade back. The phone and the light theme were
  not checked; the change sets only opacity.

## Changes in 0.245.0

More layer rows and lines do their own layer's action (user, 2026-11-25:
"do all recommended").

- **Health and Context open the project page at their section.** A tap
  on Health's row (or line, or widget) opens the page scrolled to its
  checks; Context's opens it at the start. "N more on the page" now opens
  the page too.
- **The Agents line opens the agent that needs you most.** In cards by
  layer, a project's Agents line with an agent that needs you opens that
  agent's card in the needs-you lane, a crew member's in its crew card.
  Without one, the line does nothing.
- **A provider action can open a link** (`{"kind":"link","url":…}`): a web
  page, or a link a Tern plugin claims. Simul refuses `file:`,
  `javascript:`, `data:`, `vbscript:`, `blob:` and `about:` links and a
  web link with no host or with a user part. Rumen 0.16.0 is the first
  user: its row opens Rumen filtered to the project
  (`rumen-project:<id>`).
- **The quiet line opens.** A tap on a layer card's "N quiet" line shows
  those projects as lines after the others; a second tap hides them. Each
  roster keeps its own.
- **A table row's right-click menu opens its project page**, as a list
  line's project name does.
- **On the phone, a tap that would act only on the Mac's window does
  nothing**: Git, Forge (Forge Queue and the count links), and a
  provider's `open` and `link` actions (class `is-mac`). The phone runs no
  window half, so these opened on the Mac where the phone does not show
  them. Before, only header widgets were blocked, which would now block
  Health's and Agents' widgets too. Sandbox: a phone touch on a Forge row
  sent no link; the same touch at Mac size did.

## Changes in 0.244.0

Settings has four tabs, each for one question (user, 2026-11-25:
"should this item be in settings, or in the UI closer to the change it
makes? … consider a minimal set of tab groupings", then "yes" to the
advice).

- **Alerts**: how and when Simul calls you. Sound, Simul's arrival
  banner, Tern's agent banners, Snooze alert, Dismissed cards at the
  alert.
- **Replies**: how Simul reads a turn and what happens when you answer.
  Classifier model, Mark what the agent asks, Dismiss reports by
  themselves (it acts on the classifier's reading, as the marks do),
  Return key; then a Cold cache group (the ask rate, Cold cache warning,
  Ask about the summary, omp's idle compaction) and the Quick actions.
- **Display**: what Simul shows and how it looks on this screen. Palette,
  Active card, Headers only in other lanes, List the agents of every Tern
  window; then a Phone group (controls side, Tern's top bar).
- **Projects**: Start budget (it was on General), then the areas and the
  Focus table, which were the Areas and Focus tabs.
- General held 19 rows on five subjects; no tab now holds more than six
  settings rows. The keys `1` to `4` still choose the tabs, and every tab
  takes `↑ ↓`, `← →` and `⌫` (Projects on its Start budget row; the areas
  and the Focus table take taps).
- **Follow Focus has no switch in Settings.** The view menu's Areas tab
  always offers Follow Focus, All and Choose, and picking Follow Focus
  while following is off turns it back on. Before, Stop following Focus
  turned it off there, but only Settings turned it on, and the lens hid
  Follow Focus while it was off. Stop following Focus shows where
  following changes your view: as soon as you pick All or Choose while
  you follow (the menu says it lasts until your Focus changes, and the
  button keeps it), when a Focus change ended your All or Choose, and
  while no Focus is on.
- Two ways to a setting from where it acts: a failing start-budget check
  on a project's page has **Change the budget** (Settings › Projects), and
  an open card's quick replies menu starts with **Edit quick actions**
  (Settings › Replies, at its Quick actions group). Edit mapping in the
  Areas menu opens the Focus table in Settings › Projects.

## Changes in 0.243.0

The Forge layer links to the work it counts (user, 2026-11-25: "on a
forge row, give the issues/pr a hyperlink").

- **A Forge row opens Forge Queue filtered to the repository**
  (`tern-forge-queue://queue?repo=owner/name`): an open queue takes the
  filter, else Forge Queue opens beside. `⏎` on the row and a tap on its
  header widget do the same. Without Forge Queue, nothing opens.
- **Each count opens its page on the forge**: `N PRs` opens
  `https://host/owner/repo/pulls`, `N issues` its `/issues` (GitHub and
  Forgejo share both paths).
- `tools/layers.sh` now gives each forge folder its repository
  (`"u": "host/owner/repo"`), from the origin it already parsed and
  checked. A provider's forge counts carry none, so their row and counts
  stay without a link.

## Changes in 0.242.0

A layer's row does that layer's action, or nothing (user, 2026-11-25:
"tapping a row opens project config, but thats not helpful. id rather no
action, or a layer-specific action").

- **On a project card, a layer's row no longer opens the project page.**
  Git's row still opens the Git block, and a provider's `tap` still runs.
  Forge and any other layer without an action of its own do nothing, and
  their rows no longer light up under the pointer. `⏎` on such a row does
  nothing too. The header's mark and name still open the page.
- **A layer's header widget** follows the same rule: its own act, or
  nothing.
- **In cards by layer, the project's name opens the page.** The rest of
  the line does the layer's action (Git's line now opens the Git block, as
  its row does), or nothing. A table row does the layer's action only.
- **An item without its own `tap` does nothing**; before, it opened the
  project page.

## Changes in 0.241.0

Restart older omp moves to the agents' hold (user, 2026-11-25:
"simul's restart older omp should be on the agents hold menu, nit the
project hold").

- **Restart older omp · N moved to the lane toggle's hold** on the phone,
  at the top, above the agents you left. The projects toggle's hold no
  longer has it.

## Changes in 0.240.0

The tile colours hold up in other themes (user, 2026-11-25: "will it
work equally well for other themes?", then "yes, test it and ship
both").

- **The derived hues have a colour strength of at least 0.1** (oklch
  `max(c, 0.1)`). A theme with a muted blue (Nord, Rosé Pine, Gruvbox)
  gave pale hues that looked alike.
- **Slate is darker and stone lighter than grey**, so the three neutrals
  differ by lightness, not only by a faint tint.
- Modelled over 14 themes (each colour at the tile's 32 % over the
  theme's background), the pairs as close as the carbonfox twins went
  from 75 to 19. Nord went from 14 to 1 and Rosé Pine from 15 to 1. What
  remains is mostly the theme's own blue or green beside a fixed hue
  (blue and indigo in carbonfox, Tokyo Night and Kanagawa). Tern draws
  `max()` and `calc()` inside `oklch(from …)` exactly as modelled
  (probed pixel by pixel).

## Changes in 0.239.0

- **The twelve tile colours are twelve different colours** (user,
  2026-11-25, of the palette: "looks like duplicates"). Colours 5-8 were
  the terminal's bright blue, cyan, magenta and green, which carbonfox
  and many themes draw as twins of the normal ones, and 9-12 were blends
  of the same four. Now the theme's blue is turned to other hues (oklch,
  so its lightness stays): sea, teal, indigo, magenta and olive, then
  slate, grey and stone. Still nothing near red or yellow.
- The palette lists them hue by hue, and each swatch is named (Blue, Sky,
  Teal…) instead of numbered.
- Projects whose own colour (none set) was 5, 6 or 8 now show sea, teal
  or magenta instead of a twin of 1, 2 or 4. The unknown project's tile
  is slate (10).

## Changes in 0.238.0

- **A project page offers twelve tile colours** (user, 2026-11-25: "the
  initial tab tiles look a bit lost in the extra space now, can you add
  more colours?"). Indigo, sea and lavender (blends of the terminal's
  blue, cyan, magenta and green) and the terminal's grey join the eight;
  still no red or yellow, which mean states. Initial shows them in three
  rows of four, filling the palette; Icon keeps one row of swatches. A
  project's own colour, when none is set, is unchanged.
- The focus menu's and the new-agent form's tiles take the shared tile
  colour instead of copies of the palette.

## Changes in 0.237.0

- **The project palette's Icon tab offers 24 symbols** (user,
  2026-11-25: "can we add more icons?"): Bug, Rocket, Brain, Idea, Chart,
  Shield, Puzzle, Chip, Laptop, Camera, Microphone and Cart join the
  twelve, in two more rows. None is a glyph Simul uses for anything else.
  The palette keeps one height for every kind, now Icon's four rows
  (254 px on the Mac, 302 px on the phone).

## Changes in 0.236.0

The project palette takes the view menu's look (user, 2026-11-25: "the
project rename sheet has styling different to other similar screens",
then design B of the `prototype/page-palette` sandbox).

- **Initial, Icon and File are the view menu's tab strip, at the
  palette's foot**, with an icon each and the accent tint for the open
  one (was a black tab on top).
- **The palette keeps one height for every kind**, so the tabs never move
  under the finger (they jumped 80 px on the Mac). Initial uses the room
  to show the mark in each of the eight colours.
- The chosen colour, symbol and logo show the accent tint, not a ring; the
  `Colour` label is gone.

## Changes in 0.235.0

A reload keeps your All or Choose (user, 2026-11-25: "persist choose
across reloads").

- **Each window keeps its All, its Choose and the areas you checked
  when Simul reloads.** Simul saves the pick with the window's own
  state, together with the Focus you picked it under. With Follow Focus
  on, a Focus that changed while Simul was reloading ends the pick as a
  live change does, and the Areas menu offers it back with **Stop
  following Focus**. With Follow Focus off, the pick stays.
- **The Areas menu's info no longer says a reload ends Choose.**
- A new window reads the shared settings before its first list, not the
  defaults, so the first view already obeys Follow Focus.

## Changes in 0.234.0

You can stop Simul following the Focus (user, 2026-11-25: "build the
follow mac focus setting, on by default", then designs A and E of the
`prototype/follow-focus` sandbox).

- **Settings › Focus starts with a Follow Focus switch**, on by default:
  "Show only the areas mapped to your current Focus." Off, Simul starts
  at All, the Areas menu has no Follow Focus, `e` switches All and your
  last Choose, and a Focus change keeps your view. The export, the jumps
  and the notices show every area. Simul still reads the Focus, so the
  page still shows it ("Reads this Mac's Focus"). The setting applies to
  every window.
- **The Areas menu offers "Stop following Focus" where following
  bites.** Under the dimmed Follow Focus reason, and in a note atop the
  rows when a Focus change ended your All or Choose ("Personal came on,
  so the view follows it."). The note's button also gives that All or
  Choose back. Any pick in the menu drops the note.

## Changes in 0.233.0

Popups in four tiers (user, 2026-11-25, after the popups audit and its
prototype: yes to every page but the scrim behind the marked pop-out).

- **Every blocking sheet is Tern's own overlay over the dim, blurred
  scrim.** Keys, the restart review, Bring here, Close, Interrupt and the
  past-session explorer are centred on the Mac (Settings stays a right
  side sheet) and are a bottom drawer on the phone, so Cancel and the
  confirm button sit at the thumb instead of the top of the screen. The
  keys are the same: `x` then ⏎ still closes, Tab moves to Cancel, esc or
  a tap outside cancels.
- **Keys** has no "Now" chip on each row: the keys that work now are
  bright, the rest dim.
- **The Mac dock** no longer repeats a key that the open sheet's own
  buttons show (esc Close, ⏎ Resume it).
- **The past-session explorer** drops its "j k move" note; the dock shows
  j k.
- **Settings on the phone** puts its page tabs directly above Close, and
  in the foot row when the phone is on its side.
- **One popover look and one rule.** The view menu, both sort lists, a
  working card's to-do or jobs card and the project palette share one
  panel, corner, border and shadow. Esc closes the open one, a tap outside
  it only closes it (a tap on a line behind the line sort no longer also
  opens the project page), one tap on another popover's trigger switches
  to it, and a sheet clears it.
- **The marked-request pop-out** is a bottom drawer on the phone, with no
  dim or blur, so the card behind it still scrolls. The Mac keeps today's
  pop-out.
- The cold popup's scrim dims at 55 %, as the sheets do; the ask bubble's
  motion has a reduced-motion rule.

## Changes in 0.232.1

- **Shorter Focus how-to.** Without Full Disk Access, Settings › Focus's ⓘ
  says only "In System Settings › Privacy & Security › Full Disk Access,
  switch on Tern", then the script choice; the status line above already
  says Simul cannot read the Focus. Other lines say less: "No Focus yet",
  "A dim badge … names a Focus that is gone".
- **The Areas menu's ⓘ** says "Add an area in Settings › Areas" only when
  there is no area, and says the "Choose" rule in one sentence.
- **Settings › Areas no longer shows "omp: allow … · deny …" under an
  area.** omp does not read Simul's areas file; Simul keeps those keys
  as they are.
- **Docs:** the attention file table lists `focus`, `elsewhere` and each
  entry's `areas`; the Focus file's optional `areas` list is documented;
  the agent-areas model-rule paragraph is gone. If you gave Hammerspoon
  Full Disk Access only for the Focus, you can take it away.

## Changes in 0.232.0

- **Simul follows the Mac's Focus itself, with no Hammerspoon.** With no
  focus file, Simul reads macOS's own Focus files, so the Focus changes
  from the Mac, Control Center and the iPhone show within a few seconds.
  Focus modes that you made yourself work too, with their names, symbols
  and colours. Tern needs Full Disk Access for this.
- **Settings › Focus says where the Focus comes from:** "Follows this
  Mac's Focus", "Follows the focus file from …", "Simul cannot read your
  Mac's Focus" or "No program reports your Focus yet". Without Full Disk
  Access, its ⓘ and the Areas menu say how to give it.
- **A focus file still wins over the Mac.** A script on Linux or Windows
  works as before; on a Mac, delete the file to follow the Mac again. A
  file of another version no longer hides the Mac's Focus.
- **The Hammerspoon module is the hotkeys only.** It no longer reads the
  Focus or writes the focus file, and `simul.config.focus` is gone. Treat
  it as a template: Simul does not need it.
- `prototype/focus/run mac [MODE]`, `mac-deny` and `mac-absent` fake the
  Mac's Focus store in a sandbox (`SIMUL_MAC_FOCUS_DB`, temp folders only).

## Changes in 0.231.4

- **The dimmed "Follow Focus" text gives the how-to itself.** In place of
  "Settings › Focus says how to add one", it says: on a Mac, load Simul's
  Hammerspoon module and give Hammerspoon Full Disk Access; elsewhere, have
  a script write `~/.local/state/simul/focus.json`, in the format from the
  guide's Shown areas and Focus page. It fits the menu on a Mac and a phone.

## Changes in 0.231.3

- **A dimmed "Follow Focus" says why in place of the area rows.** While
  it is the choice, the Areas menu shows "No program reports your Focus
  yet, so every agent shows. Settings › Focus says how to add one." (or
  "No Focus is on…") where the rows were, so the reason needs no ⓘ.
  "All" and "Choose" bring the rows back. The ⓘ no longer repeats it.

## Changes in 0.231.2

- **The ⓘ in a layer card's "Sort lines by" says what drags:** "To move
  this card, drag its layer in the eye menu. Lines do not drag: choose
  their order below."

## Changes in 0.231.1

- **The grip on a layer row stands upright:** two dots wide and three
  tall, the way a row that moves up and down shows it.

## Changes in 0.231.0

- **The view menu names its toggle and marks the rows that drag.** A
  "Group by:" label now sits before the project / layer toggle at the head
  of **Layers**, and each layer row ends with Tern's grip dots, so you can
  see that it drags. The iPhone app now has drag too.

## Changes in 0.230.0

- **Simul keeps its areas and Focus files in its own folders.** Areas are
  in `~/.config/simul/areas.json` and the Focus in
  `~/.local/state/simul/focus.json` (or under `$XDG_CONFIG_HOME` and
  `$XDG_STATE_HOME`), not in `agent-areas` folders. Simul does not move
  the old files: until you change an area there is no areas file, so
  Projects draws no area groups and Settings › Focus says "No file yet".
  The Hammerspoon module writes the new focus file after you reload
  Hammerspoon; until then, Settings › Focus says no program reports your
  Focus.
- **The how-to no longer names `agent-areas`.** Settings › Focus's ⓘ and
  the guide give the file's path and a short script. The "New agent" prompt
  in Settings › Areas no longer asks for `agent-areas edit`, and the
  areas file's ⓘ no longer says the file is shared.
- **With no focus writer, Settings › Focus's ⓘ starts with the how-to,**
  and drops the dim-badge line while there are no Focus columns. Before,
  the how-to sat below the callout's 320 px fold.

## Changes in 0.229.0

- **Areas and Focus are no longer experimental.** The "Show areas
  (experimental)" switch is gone: Find's eye always has its Areas tab,
  Projects groups its cards by area, Settings has its Focus tab, and `4`
  and `e` always work. Areas need only the areas file, which Simul already
  read and wrote with the switch off; `agent-areas` stays optional.
- **With no area yet, Projects draws no groups.** Before, the switch put
  every card under one "No area" label.
- **Focus works with any program that writes the focus file.** Hammerspoon
  on a Mac, `agent-areas focus mode` or your own script on Linux and
  Windows. Until a program writes it, Settings › Focus says "No program
  reports your Focus yet", and its ⓘ says how to add one. The Areas menu's
  ⓘ points there too. With few or no area rows, an open ⓘ gives the rows
  200 px, so its text has room; a longer list keeps its size.
- **Hammerspoon's `focus = "auto"` now follows Simul alone.** It reads the
  Mac's Focus while Simul is live and its attention file is fresh.
- **Shift+E no longer toggles All and Follow Focus.** Only a plain `e`
  does, at rest and in the Areas menu.

## Changes in 0.228.4

- **Reduce Interruptions wears its own glyph, not Do Not Disturb's moon.**
  macOS keeps a stand-in moon in `symbolImageName` and the real symbol,
  the Apple Intelligence mark (`_gm`), in `symbolDescriptorImageName`.
  The Hammerspoon hook now writes the real one, and Simul carries it.

## Changes in 0.228.3

- **The hidden count is back atop the area list, with no height of its
  own.** "4 agents hidden · 1 needs you" lies over the gap under the tabs,
  so the Areas menu keeps its size from tab to tab. It leaves the ⓘ text.
- **The ⓘ text no longer makes the Areas menu taller.** It covers the area
  rows, from under the ⓘ to the menu's foot, and scrolls inside when it is
  longer. An old rule grew the menu to 420 px whenever an ⓘ in it was open.

## Changes in 0.228.2

- **The Areas menu keeps its height across its tabs.** The line "4 agents
  hidden · 1 needs you" from 0.228.1 came and went with the tab, so the
  menu grew and shrank. The count now leads the ⓘ text instead: "4 agents
  are out of view; 1 needs you."
- **The eye no longer shows a lone "…".** In a window 760 px wide or less,
  when agents out of view need you, the eye drops the area name and keeps
  the count. The menu's Follow Focus tab still names the Focus.

## Changes in 0.228.1

- **The Areas tabs fit again while a Focus is on.** "All" no longer
  carries the count of hidden agents, which squeezed the tabs on a phone
  to "Follow Foc…", "…" and "Choo…". The count is now one quiet line atop
  the area list: "4 agents hidden · 1 needs you".

## Changes in 0.228.0

- **Focus badges use Apple's own symbols.** Sleep shows the bed, Work
  the lanyard card, Study the cap, Do Not Disturb the moon: the same SF
  Symbol macOS draws, white on the Focus tint, in the Areas menu and in
  Settings › Focus. Simul carries the Focus picker's symbols and those of
  the built-in modes (59 in all);
  `tools/focus-symbols/build` makes them again from the Mac's own outlines
  after a macOS update. Any other symbol shows the compass.

## Changes in 0.227.7

- **A Focus mapped to no area shows every agent with no note.** Sleep or
  Do Not Disturb left out of every area is a choice, not a fault. Only a
  focus file that names no known area gets the line atop the area list.
  The ⓘ says “Sleep is mapped to no area, so every agent shows.”

## Changes in 0.227.6

- **A Focus that maps to no area gets one quiet line, not an icon.** The
  Areas menu says “"Sleep" Focus unmapped: showing all areas” atop its
  list (or that the focus file names no known area). Edit mapping keeps
  its sliders icon: the warn icon there read as a separate button.

## Changes in 0.227.5

- **A Focus that maps to no area warns only on Edit mapping.** The eye in
  the navbar shows no warning at any width: every agent still shows, so
  the risk is low. In the Areas menu the warning left the Follow Focus tab,
  where it squeezed “All” to an ellipsis on a phone; Edit mapping, the fix,
  now shows it in place of its sliders icon.

## Changes in 0.227.4

- **On a phone, the eye's warning sits in its corner.** The mark that
  says the Focus maps to no area is now a small muted badge on the eye,
  where the need count goes, so it no longer pushes the navbar's other
  icons aside. The Mac keeps the inline mark.

## Changes in 0.227.3

- **The project sort list keeps one whole option** even in a short window.
- **The crew keys name both directions:** `;` goes to the previous agent and
  `'` goes to the next.
- **The project sort chip names the fact and its layer** on one line.
- **Find tells an empty layer card view from an empty search.** When projects
  match but no layer on has facts about them, Simul says so.
- **Heaviest first on Agents follows the lanes**, even when the layer sheet
  hides Needs you or Working.
- **Git, Health and Context explain their weights.** Their ⓘ says which
  changes, probes and starts come first.
- **The Weight entry names each card's starting order:** Heaviest first for
  lists and tables, the bars' fact for bars.
- **Subagents & jobs calls in-pane subagents “subagents”** in its count and list.
- **New agent says when Simul cannot open the new agent.**
- **Switching to cards by layer closes the project sort.** A late tap on
  the old chip or list cannot reopen it or change the project order.
- **Project order keeps projects that share a folder in their own places.**
  Only a layer that is on can ask Simul to work out that order.

## Changes in 0.227.2

- **Each layer says its own Heaviest first rule** (user, 2026-11-24: "i
  dont like 'how much they call for you'"). The ⓘ of a card's line order
  names the rule its layer weighs by: Agents, projects with agents that
  need you, then working ones; Git, changes no agent is working on, then
  other changes or commits to push; Forge, open PRs; Health, failed probes
  and failing checks, then folders not probed or probed long ago; Context,
  failed probes, then starts over the budget, then folders not probed. An
  installed layer's card says the lines that need a look come first.

## Changes in 0.227.1

- **A layer card's default order is Heaviest first** (user, 2026-11-24:
  "'Needs you first' seems the wrong fit on layer sort … semantic clash
  with 'Needs you' lane"). The order goes by each line's weight, which
  the layer sets (Git's unattended changes, Health's failed probe), not by
  the needs-you lane, and the Agents card listed it beside its own
  **Needs you** fact. Turned round it reads **Lightest first**; the ⓘ
  says what weight is. The project sort keeps **Needs you first**, which
  is the lane's order.
- Both sort lists' heads are in sentence case: "Sort lines by" was drawn
  in capitals, unlike "Sort projects by".

## Changes in 0.227.0

- The sort chip now sits on what it sorts. One chip above the project
  grid shows the current order, even for **Needs you first**. Select it
  to change the order inside each area. In cards by layer, each card keeps
  its own chip for its lines. The eye menu still holds the pivot, layers
  and areas.

## Changes in 0.226.0

- **Project order follows the project sort** (user, 2026-11-24, after
  the line-order prototype). In cards by layer, a card whose lines go by
  Project order now lists them as the project cards stand: the sort
  chosen in Sort by (turned round too), pins first, by area while the
  view groups by area. Before, it used the order from before any sort,
  so a card named "Project order" could disagree with the project cards.
  Needs you first and the facts' orders keep that earlier order as their
  tie.

## Changes in 0.225.1

- **Only a report on the task keeps a worker out of needs you** (a review
  of 0.224.6). A worker's turn that the lead's answer to its question began
  works on the request the question was about; omp's feed now names that
  request (`turn.task`). A reply to the answer alone no longer keeps the
  worker idle once your prompt to the lead closed the request, so an
  unfinished task shows again.
- **A report the lead took counts without a read of the lead.** The
  handoff's receipt (the lead's turn took it) now stays on the worker's
  hand (`delivered`), so a lead that moved on to your prompt before Simul
  read it no longer leaves the report "not taken".
- **A window with only the worker** (all windows off) uses the report the
  host kept, so it places the worker as the host does.

## Changes in 0.225.0

- **One name for each thing** (user, 2026-11-24: a review of every UI
  string for clashes, ambiguity, words the layout already says, and case).
  The action that takes an agent out of needs you is **Dismiss** everywhere
  (it was also "Mark as done"); opening an agent from Simul is **New
  agent** (not "Start an agent", "Start the agent" or "Start in");
  the field on `/` is **Find** (not "Search", "Find/filter" or "the
  filter"); the pivot reads **By project** / **By layer** ("by Area" /
  "by Layer" before), and **Project** / **Layer** on a phone, where "By
  project" cut below about 400 px; "subagent" names only an omp subagent
  in an agent's pane ("helpers" before); the word "roster" is gone from
  the UI and the docs: the pane is **Simul**, the lanes are the **Agents
  view**. `CONTEXT.md` defines Simul, New agent, Dismiss and Find.
- **Fewer repeated words.** Hints and tooltips that said what a label,
  heading or icon already says are gone or shorter (the sort menus'
  "most urgent first" under "Needs you first", "Nothing needs you" under
  "All clear", the settings hints' player names). Facts name what they
  count: Changed files, Commits to push, Session title, Older sessions;
  layer facts are **Layer facts** in both the sheet and the table. Kept:
  the phone toggle's **Needs** and the wake row's "Min before cold" (the
  longer words did not fit).
- The row's style rules for its phone controls share one `:is()`, which
  pays for the pivot's short word: the styles total 253,899 bytes as
  loaded (46 fewer than 0.224.6).

## Changes in 0.224.6

- **A worker's report stays reported when you prompt its lead** (user,
  2026-11-24: "the lead is working and the child reports to it, so im not
  sure why this remains in needs you?"). A worker that replied to its
  lead stayed idle only while the lead's current turn held that reply. A
  new prompt from you started another lead turn, the reply left it, and
  the worker, with its crew card, went back to needs you as a finished
  turn, a day after the lead had taken its report. Now the taken reply
  is kept with the worker's turn, so the worker stays idle until it
  starts a new turn.
- **The by Area / by Layer toggle lights at the tap** (user, 2026-11-24:
  "why is the agent toggle instant, but the Area/Layer toggle has a slight
  lag (on iOS)"). A lane tap changes a few classes; a pivot tap replaced
  about two thirds of the tree, and the toggle waited for all of it. Now
  the tap's own render keeps the cards it drew and changes only the toggle
  (14 nodes of 195 in the sample model, not 245); the new cards follow
  40 ms later, with the cursor's reveal. A second tap inside that time
  keeps the first cards and restarts the wait. Not yet seen on the iPhone.

## Changes in 0.224.5

- **"by Area" no longer cuts with room to spare** (user, 2026-11-24:
  "oddly, 'by Area' truncates and 'by Layer' does not"). A toggle's word
  shrank with its half's spacers, by a hair, and any shortfall at all drew
  the ellipsis: on the iPhone "by Ar…" had about 12 px of spacer left.
  Now the word does not shrink: it keeps its width up to the half's, so
  only a half narrower than the word cuts it. In a sandbox with areas on,
  "by Area" and "by Layer" stay whole down to 360 px (both were cut there
  before) and "Needs" at 360 px; at 345 px the word ends in "…".

## Changes in 0.224.4

- **A full phone row shares the squeeze** (user, 2026-11-24: "all the
  text still truncates. you need to find a more balanced trade between
  everything"). Find's eye and magnifier cells now give way too, from
  40 px down to 32 px each, four times faster than the toggles; the
  toggles' side room goes next, and a word ("Needs", "by Layer") ends in
  "…" only after both. Projects view with the eye, in a sandbox: "by
  Layer" whole at 402 and 375 px, "by Lay…" at 360 px; at 340 px the row
  now fits ("by L…") where it ran past the edge before.

## Changes in 0.224.3

- **A toggle's side room gives way before its word** (user, 2026-11-24:
  "now every label is truncated and youre protecting padding constants
  instead of text/icons"). A phone toggle half had fixed 10 px padding, so
  a crowded row cut "Needs" and "by Layer" while the padding stayed. Now
  each half's side room is two 14 px spacers that shrink first; only when
  they are gone does the word end in "…", and a half never goes below its
  40 px icon. At 402 px "Needs" and "by Layer" show whole with their full
  room again.

## Changes in 0.224.2

- **Both phone toggles keep their icons, and "by Layer" fits again**
  (user, 2026-11-24: "now 'by Layer' gets truncated to 'by …' on my
  phone. even the icons get pushed out"). 0.224.1 let only the projects
  toggle shrink, with no floor, so while the lane toggle showed Needs the
  projects toggle's icons went off the edge. Now both toggles shrink, each
  down to 88 px (two 40 px halves), and only a word (Needs, by Layer) gives
  way with an ellipsis. A toggle half's side padding is 10 px (was 14), so
  at 402 px "by Layer" shows whole beside the eye; at 360 px it shrinks to
  "b…". Below about 330 px the row still runs past the edge.

## Changes in 0.224.1

- **✱ no longer runs into ＋ on the phone** (user, 2026-11-24, after
  0.223.2). The lane toggle could shrink below its halves, so with find's
  wider eye its ✱ half slid under ＋. Now the lane toggle keeps its width and
  only the projects toggle gives way: its lit word has 10 px side room (was
  14) and ends in an ellipsis when the row is still too narrow. At 402 px
  "by Area" shows whole; at 360 px it shrinks to "b…".

## Changes in 0.224.0

- **A search in the new-agent form puts the best match first** (user,
  2026-11-24: "do 2,3,4"). A name that starts with the text comes first,
  then a name with a word that starts with it (`plug` finds `tern-plugins`),
  then a name that holds it; a Focus's hidden projects still come after
  the ones in it. A project's folder matches only a search with a `/`:
  `work` used to find every project under `/work`, and now is a word (a
  message, if no name holds it).
- **A message that names one project in the Focus and one it hides picks
  the one in the Focus** ("rumen notes" picks rumen when only notes is
  hidden); a message that names only hidden projects picks the one it
  names. Two names in the Focus still pick nothing.
- **Each start records where its card sat.** `new-agent-picks.jsonl` in
  Simul's data folder gets one line per agent the form starts: how step 1
  was used (list, search, named, message, path, direct, new project,
  temp), the picked card's place and the list's length, and whether the
  projects view's cursor led it; no folder names, no text, the newest
  1,000 lines. `tools/new-picks [FILE] [DAYS]` prints how often the pick
  was the first card, in the first three and in the first six.

## Changes in 0.223.2

- **The phone's eye has room in find's pill** (user, 2026-11-24: "the eye
  icon/button gets cramped in simul navrow"). With find idle, the eye and
  the magnifier are two equal 40 px cells, the eye centred in its own; the
  pill no longer shrinks, so a full row takes the room from the lane halves'
  side padding. Before, only the eye could shrink: it fell to about 32 px
  and sat against the divider. The phone on its side keeps the old eye.

## Changes in 0.223.1

- **An open card's message no longer stays at `loading`** (user,
  2026-11-24: "two simul cards are stuck at 'loading the question' but
  neither has a question?"). Since the Tern update of 2026-11-23 left an
  outdated session daemon, the Tern app and that daemon each ran a copy of
  the roster, and each copy wrote the roster's outbox over the other's.
  When both copies ask for the open card's message at once, the later
  write drops the earlier copy's request before the window reads it. That
  copy then waits for an answer that cannot come, and, as it asks for one
  message at a time, every other card it opens waits too, until a new
  action writes its outbox again. The logs fit: both copies loaded with
  the 0.222.2 release at 13:20:21, the cards still waited at 13:22:44, and
  they had loaded a few minutes after a new agent's start at 13:22:49;
  `tests/roster_copies.test.sh` plays the sequence.
  Now a message request that the stored outbox no longer holds, with no
  answer, is asked again when the stored outbox holds no record, this copy
  has nothing else to send, and every look (four a second) for 10 s saw
  that same empty outbox: the new write then drops nothing the window still
  has to run or whose answer the other copy has not read, sends no earlier
  action twice, and comes after the 10 s in which the other copy's kv guard
  would put back a send of its own that a file write undid. Else the card
  waits, as before. In the two-copy state a card's message so takes about
  10 s. The log says `another copy of this roster wrote over its text
  request` once. A copy's check and its write are not one step, so a send
  the other copy writes between them can still be lost; the limit is in the
  limits page. Three review rounds (a reviewer agent, bound to sequences
  worse than base) shaped these conditions.
- **An idle agent's card says `loading the message…`** and `message
  unavailable · open the pane`, not `question`: the card shows the agent's
  last message, which may ask nothing. A dialog's card keeps `loading the
  question…`.

## Changes in 0.223.0

- **The new-agent form lists the project you are most likely to want first**
  (user, 2026-11-24: "what improvements can we make to the new agents form
  so its as if its reading the users mind, usually at the perfect selection
  of projects in the viewport?"; prototype/new-pick, then "1. ok 2. you
  decide … 6. yes, yes"). Step 1's order is now: a project the message in
  the search names, the project under the cursor in Projects when the form
  opens from there, pinned projects, then the rest by how often and how
  recently you started agents there (each start counts less by e every two
  days). A replay of 608 starts in 60 days of omp sessions put the project
  of the next start first 41 % of the time and in the first six 76 %,
  against 33 % and 66 % for the old newest-activity order; the order also
  holds still while agents change state. The agents view's selection no
  longer moves the cursor: in the replay, the newest running session's
  project was the next start's only 29 % of the time. The age on each card
  is still the last activity.
- **A message that names a project picks it.** Typed into the search, "fix
  the release tests" names release: it is the first card, the line over the
  search says so, and `⏎` opens the message screen there with the text.
  Nothing is sent until you start the agent. A name inside a longer word, a
  name under three letters, or two names pick nothing, as before.
- **The phone's list opens on its first card.** The turned-round list (520
  px or less) is now Tern's own scroller kept to its end, so it opens next
  to the search with no reveal and still scrolls up; with every reveal off,
  the old list opened on the oldest cards, as the iPhone showed (sandbox
  probe, 2026-11-24). A scroller turned round with `column-reverse` started
  at its end too but did not scroll at all in Tern 0.9.32.
- **A search finds projects a Focus hides**, after the ones in the Focus;
  the list with no search still shows only the Focus's projects.
- Not checked on the iPhone itself: that its client keeps the list at its
  end (`stick`); the sandbox phone shell did.

## Changes in 0.222.3

- **The sorts are kept** (user, 2026-11-24: "do 1"). The project sort and
  each card by layer's line order, with their direction, now survive a
  reload or a release, like the layers' order. An order whose layer or fact
  is gone falls back to the default when the cards draw.

## Changes in 0.222.2

- **Follow Focus stays in the areas, dimmed, when no Focus is on**
  (user, 2026-11-24: "what happened to the follow focus option?", then
  "yes show it dimmed when no focus is on"). It used to vanish, and All
  took its place as the lit choice. Now it stays first, dimmed; while it is
  the choice, every agent shows until a Focus comes on, and then the
  roster follows it. The Mac's own Focus is what counts: a Focus on the
  iPhone alone does not reach Simul unless the iPhone shares it.

## Changes in 0.222.1

- **The areas' ⓘ text stays on screen in the eye's menu** (user,
  2026-11-24, on the iPhone: "the info text spills off the page"). The ⓘ
  has Edit mapping after it, so its text lined up with the ⓘ ran past the
  menu's left edge on a phone; it now lines up with the end of its row.

## Changes in 0.222.0

- **What you see: find's eye opens one menu with the layers and the areas**
  (user, 2026-11-23: "im considering moving the layers toggle to the
  current find/filter pane (effectively becoming a 'what you can see'
  menu). this would avoid a floating button over the content on mobile";
  prototype/view-menu, design B2, chosen 2026-11-24). The phone's floating
  layers button, the Mac row's Layers chip and the areas panel under find
  are gone. The eye at the start of Find opens a menu with **Layers** and
  **Areas** tabs at its foot (Agents: the areas alone). It hangs from Find
  on the Mac and rises over the bottom row on a phone, at most half the
  screen high. There is no scrim: the cards behind it keep their scroll, a
  tap on a control behind it only closes it, and with Find open the eye
  puts the keyboard away and keeps the filter. `⇥` in Find still opens the
  areas with the same keys.
- **Layers drag to a new place.** Press and drag a layer in the menu (on a
  phone, touch and hold, then drag; Tern 0.9.32). Reorder and its arrows
  are gone. A layer's pen opens its sheet in the menu's own box, so the
  sheet no longer has a darker fill of its own.
- **Sort the project cards** from the head of **Layers**: Needs you first
  (as before), Name, or a number fact of a layer that is on, each either
  way round. The chip reads "Sort", then the order and its arrow; a line
  above the cards names any other order. Cards by layer keep your layer
  order, and each names the order of its lines in a chip that opens the
  card's own sort (Needs you first, Project order, or one of the layer's
  number facts). Neither order is saved yet. The head also holds the
  by Area / by Layer pivot, so the row's toggle can later open another page.
- **One ⓘ for all of Simul.** Its text hangs from it over what lies below,
  so a scrolled list never hides it: the areas, the sort, Settings › Focus,
  Settings › General's cold-cache ask, the quick-action editor and
  Settings › Areas' file and kept-area marks (title text only before, which
  a phone could not read).
- **Row counts on a phone are badges** on each button's corner, in the
  lane's colour, and a zero shows none (user, 2026-11-24: "a count of the
  number of seen layers in the navbar is low value and confuses the user").
  The eye has no layer count; its count of agents out of view that need you
  is a badge too.

## Changes in 0.221.2

- **A steer or follow-up leaves the reply field** (user, 2026-11-24:
  "after i send a message in a working agent (ie, a steer) the input field
  remains active. i'd rather the focus returns to the card so i can change
  lanes without pressing escape"). A send to a working agent (Steer, After
  the turn, or a slash command) now leaves the field as a plain reply and
  Interrupt and send already did, so the card takes the keys again. The
  field still empties once omp holds the text. As with `esc`, the phone's
  keyboard goes down and the open card takes its place again. A quick
  reply sent from the field (`⌃1`..`⌃4`) still leaves the typed text and
  the field as they were.

## Changes in 0.221.1

- **The projects view's cursor line waits for the keyboard** (user,
  2026-11-23, on the iPhone: an active shade "appearing on the health line
  of tern-plugins whenever i go to that view now"; he chose "hidden until
  j/k or arrow keys move it; never shown on the phone"). The view keeps a
  j/k cursor on a line from the moment it opens (the roster repairs it to
  the first line, or keeps a saved one, such as a layer's row), and since
  0.219.0 that line wore the selection wash, so it read as a line you had
  chosen. Now the line has no mark until a key shows it: the first `j`,
  `k`, `↑`, `↓`, `⏎` or verb key (`x`, `d`, `s`, `S`, `b`, `i`, `g`,
  `r`, `n`, `o`) shows the line the cursor is on, scrolls it into sight
  and does nothing else, so no key acts on a line you cannot see; the
  next key acts. A tap or click, or a change of view, hides the mark
  again (`ui.cursor_keys`, never saved; `lib/cursor_mark.luau`). An
  agent card open in place is its own mark, so keys act on it at once.
  The phone has no such keys, so it never shows the mark. A native table
  card's selected row follows the same rule.
- **Checks.** `tests/cursor_mark.test.luau` (new): the first key on a
  hidden line only shows it, `⏎` and `x` never act on a hidden line, a
  tap hides it, an open card lets keys act. The tests that mark the
  cursor's line set the key flag, and check that no line is marked
  without it. Fixture sandbox at 1280 × 860: no mark when the view opens
  or 8 s later, `j` showed the line the cursor was on, a tap on a project
  name and back hid it, `1` then `2` kept it hidden; in the phone shell
  (402 × 874) no mark after 8 s. Not seen on the iPhone itself.
## Changes in 0.221.0

- **History is part of the Agents layer** (user, 2026-11-23: "im not
  sure if history should be its own layer. seems more like it should be
  an item on the agents layer?"). An exited agent is the same work as a
  live one, so it is no longer a separate layer. The History chip is gone.
  Agents now gives the last session's age and title, how many sessions
  are older, and Sessions and Per day in cards by layer. Its row has one
  more entry, **Last session line**, in the row by default. Take it out
  in the Agents sheet to hide the line. A recent closed session still
  keeps a project loud in the Agents card, as History did (the user: "loud
  for a recent closed session"). `history` stays reserved: no provider
  can take it (`lib/layer_sources.luau`, `lib/layers.luau`).
- **Saved views keep what you saw.** A view saved with a History layer
  folds into Agents when a roster opens. History's header facts join
  Agents' header. The last-session line stays in Agents' row unless
  History was off or its row had no line. History leaves your layer
  order. The save gets `layer_schema` 2, so this fold runs once
  (`LayerViews.fold_history`, `roster.luau` `restore`).
- **Checks.** `tests/facts.test.luau`: Agents gives the lanes, then the
  last session; a recent session keeps idle agents loud; idle agents and
  an old session are quiet. `tests/layer_views.test.luau`: the fold with
  nothing saved, History off, a custom Agents row, a History row without
  its line, and an old agents widget. `tests/view_projects.test.luau`:
  without the last-session entry no line and no j/k stop; the line comes
  after the New agent line. `bash tests/run.sh` passes.

## Changes in 0.220.3

- **The phone's lane toggle drops the open card's place** (user,
  2026-11-23: "yes drop the n/N, keep sentence case"). The lit half says
  `Needs 2` or `Working 1+2`, not `Needs 2/2`; the rail shows the place,
  and the lane header keeps `2 of 6`. This gives the row about 15 px: at
  360 px, `Working 1+2` now fits where `Working 1/1+2` was cut at both
  ends (`lib/v_row.luau`).
- **Checks.** `tests/view_agents.test.luau` now checks the toggle shows
  the count and no place. Fixture sandbox in the phone shell at 402 × 874
  and 360 × 844, both lanes, with the Undo ring: no text or ring cut. Not
  seen on the iPhone itself.

## Changes in 0.220.2

- **Fix: the Undo ring is never cut** (user, 2026-11-23: "the undo
  circle gets clipped when the needs lane shows 2/2 or working shows
  n/N"). The ring's box in the phone row took only the room the other
  controls left, and nothing kept 44 px for it: at 390 px with
  `Needs 2/2` it got 40 px and lost its left edge; at 402 px with
  `Working 1/1+2` it got exactly 44 px, so any wider text cut it. The box
  now keeps 44 px (`top.css`), and the lane toggle gives up its halves'
  side padding instead, as it already did for ＋.
- **Checks.** Fixture sandbox in the phone shell: the ring whole at 390
  and 360 × 844 with `Needs 2/2` and `Working 1/1+2`, and at 402 × 874
  with `Working 1/1+2`. At 360 px the toggle's `Working 1/1+2` is cut
  at both ends, with or without the ring (as in 0.220.1). Not seen on
  the iPhone itself.

## Changes in 0.220.1

- **The phone's floating layers button takes the chips' lighter shade**
  (user, 2026-11-23: "it blends in with the bg … the x to close should
  be the same shade, not blue accent"). Closed, it had the card fill
  (`--ar-surface`) and sat in the cards; open, its × was on the accent
  tint. Now it has the chips' `--chip-bg` over the panel colour in both
  states, and the × is the text colour (`layers.css` `.ar-lfab`).
- **Checks.** Fixture sandbox at 390 × 844 in the phone shell, dark and
  light, closed and open: the button stands off the cards and matches
  the chips above it.

## Changes in 0.220.0

- **Cards by layer lose their bands too, and project cards get their
  header band back** (user, 2026-11-23: "yes apply it to cards by layer
  too, and consolidate styles where possible. im not 100% sold on the
  header change though - a different header shade was helpful separating
  the cards, and is consistent with agent card headers"). Every card of
  the projects view now draws its lines one way: no rule between them,
  4px in from the card's edge, 8px corners, the header's tint on hover
  and the selection wash on the cursor line (a card by layer's cursor
  line was a 1px accent ring). The header is the band it was before
  0.219.0, 4px above the first line. Header, lines, area names, totals,
  legend and table now start 12px in (they were 10px). A layer card's
  items hang on the same guide as a project card's. A table keeps Tern's
  native cell rules.
- **One set of rules.** The line rules in `projects.css` now apply to
  every `.ar-pbox`, so the `ar-pcard` class and its 0.219.0 copies are
  gone; a project card's layer block with items is `ar-lblock is-layer`,
  which draws the section's hairline. The styles load at 250,354 bytes:
  817 fewer than 0.219.0 and 716 more than 0.218.1.
- **Checks.** Fixture sandbox, dark and light: projects and cards by layer
  at 1280 × 860, the phone (402 × 874, open card too), a folded card, and
  the docs images again. The agents view matches 0.218.1 but for spinner
  frames. Not seen on the iPhone itself.

## Changes in 0.219.1

- **The back arrow closes a project page whose editor has no changes**
  (user, 2026-11-23: "if i tap edit on a simul project, i get an error
  when closing, even if i dont change anything"). With the appearance
  editor open, the back arrow (and opening another project) showed "Save
  or cancel the project changes first." even for an untouched draft. Now
  a draft with nothing to save closes with the page
  (`Appearance.drop_clean`, `lib/page_appearance.luau`); a draft with
  changes, or one whose save is still pending, keeps the notice.
- **Checks.** `tests/view_page.test.luau` adds two checks (both fail on
  0.219.0). Fixture sandbox at 1280 × 860: the pencil, then back, returns
  to Projects with no notice; typing a letter first still shows the
  notice. Not seen on the iPhone itself.

## Changes in 0.219.0

- **Project cards lose their bands** (user, 2026-11-23: "the banded rows
  arent an ideal aesthetic in simul"; he chose design A of three on branch
  `prototype/project-cards`, "but no css regressions allowed"). A project
  card is one surface: its header takes the card's fill, and its lines
  float on it with no rule between them, 6px in from the edge, with 8px
  corners, the header tint on hover and the selection wash on the cursor
  line (it was a 1px accent ring). The layers' rows are a second section
  under one hairline, with no tint and a 64px name column; a layer's
  items hang on a guide under its icon. Lamps take one 16px slot, so a
  working agent's title no longer sits 9px right of an idle one's. An
  agent that needs you has a lamp in the needs colour (it was a grey dot)
  and a semibold title. The styles apply to `ar-pcard`, a class only
  project cards and the "Other folders" card carry
  (`lib/v_projects.luau`): cards by layer keep their bands.
- **Checks.** Fixture sandbox, dark and light, at 1728 × 1050,
  1280 × 860, 760 × 900, the phone (402 × 874, open card too) and the
  phone on its side. The agents view and cards by layer (Mac and phone)
  match 0.218.1 pixel for pixel but for spinner frames. The styles grow
  by 1,533 bytes as loaded (251,171; `tests/styles.test.sh` passes). Not
  seen on the iPhone itself.

## Changes in 0.218.1

- **A lane toggle on the phone draws the headers round the open card at
  their size** (user, 2026-11-23: "when i toggle between simul lanes on
  ios, the before/after card headers do an abrupt shrink"). The narrow
  layouts show one lane, so the lane a toggle brings in was
  `display: none`, and Tern's layout transition (0.170.0) faded its cards
  in as new nodes at full size; the headers' level scale and fade
  (carousel.css, 0.955 and 0.85) snapped in when the fade ended, about
  420 ms later. Two changes in `lib/v_lanes.luau`: on the phone the lane
  on show is part of the lanes' shape, so a toggle is a new shape and
  draws without the transition; and every new shape holds the transition
  off for the glide's 220 ms (`ViewCtx.now_ms`, the render's
  `tern.now()`), not for one render, because a toggle's reveal renders
  again 25 ms later, before Tern has drawn the change, and that render's
  transition faded the cards in all the same. The one-lane layout follows
  the window (`@media`), which the plugin cannot see, so "the phone" is
  the Return key's guess from the pane's size (`ui.return_touch`: under
  65 columns or 25 rows); a Mac split larger than that keeps both lanes
  and the glide of a lane change (review: `C.narrow`, 77 columns, took
  it from a 70-column split). A Mac pane under 65 columns or 25 rows
  loses that glide. The 220 ms hold also covers a resize and a lane that
  comes or goes; a card that changes lanes in those 220 ms jumps instead
  of gliding.
- **Checks.** Fixture sandbox in the phone shell (390 × 844): frame
  captures every ~70 ms of toggles, needs ⇄ working. Before: the needs
  lane's cards came in at `scale(1)` with opacity rising 0.26 → 1 over
  six frames, then the header after the open card snapped to
  `scale(0.955)`, opacity 0.85. After: both headers are at
  `scale(0.955)` and `scale(0.91)`, opacity 0.85, from the first frame of
  the new lane, in both directions. `tests/carousel.test.luau` checks the
  toggle render, the render 25 ms after it, the transition back after
  220 ms, and a lane change in a 70-column Mac split that keeps it;
  `bash tests/run.sh` passes.

## Changes in 0.218.0

- **Your sent images show in the card** (user, 2026-11-23: "can simul
  render images in user messages?"). The bubble of your message at the top
  of the open card showed a pasted image as its `@/tmp/simul/….png` path.
  Now each image file the message names shows as a thumbnail over the
  bubble, in place of its path; a message of images alone has no bubble. A
  file that no longer reads (macOS clears old files in /tmp) keeps its path
  as text. Checked in a fixture sandbox at 390 × 844 on the phone layout.

## Changes in 0.217.0

- **An asking card shows what the agent wrote since your last answer**
  (user, 2026-11-23: "the PASTE session has asked a few wuestions but
  simul didnt show me the preceeding text, so i had no context").
  `Transcript.ask_text` took only the text of the message that holds the
  `ask` call and the turn's `out://` posts. PASTE said what it found in
  the messages between its tool calls and then asked with no text, so
  five of its eight asks showed nothing above the form. Now each
  assistant message without an ask call adds its text to the turn's
  posts (`lib/transcript.luau`), in order with the `out://` writes; the
  card shows them oldest first, then the ask's own text. An ask answer,
  a new prompt and a read that starts over clear them, as before.
  `LIMIT.posts` (8) now counts each kind apart: the newest 8 message
  texts and the newest 8 `out://` writes, so message texts never push
  out a post, which is what an ask names ("the post above"). Past the
  card's bytes the oldest message texts go before the end is cut
  (`posts_text`). The reader now stubs an ask answer it cut at the line
  cap as `{"gap":"answer"}`, which clears the posts as a read answer
  does; other capped lines (a long tool result) keep them.
- **Checks.** `tests/transcript.test.luau` gains nine checks (text
  since the last answer with a post in its place, the ask's own text
  last, the newest `LIMIT.posts` texts kept, a post that outlasts the
  message texts after it by count and by bytes, the newest of nine large
  posts whole, the capped-answer stub, a capped tool result that keeps
  the posts, a capped answer that drops them). A replay of PASTE's real
  session through `Transcript.parse`: the asks at 12:21, 12:29, 12:45
  and 12:59 now show 2 to 3 earlier messages each (256 to 426 bytes);
  the three asks whose turn wrote no text at all still show only the
  form. Two `reviewer` passes found the post eviction, the byte clip,
  the capped answer and the eight-post limit; each has a check.
  `bash tests/run.sh` passes. Not proven in a sandbox: the fixture card
  reads fixture text, not the transcript.

## Changes in 0.216.0

- **A crew card remembers where you stopped reading, per member**
  (user, 2026-11-23: "simul doesnt remember my scroll position on the
  crew card"). 0.178.0's scroll memory left crews out: every member's
  text box sat at the same path (`…a<root>.body`), so a tab took over
  the offset of the tab before it, and a closed crew card drew no box at
  all, so it reopened at the top. Now a member's box in its crew card is
  keyed by the member (`body-<pane>`, `Card.box_key`), and
  `lib/scroll_memory.luau` treats each member's tab as a card: the open
  crew's picked member is the open card, its other tabs are cards you
  left, and `Crew.render` draws their kept boxes hidden, open or closed
  (`Card.kept_box`, shared with plain cards). An entry records its crew's
  root, so a member that joins or leaves a crew keeps no box from its old
  path. The same rules as plain cards apply: needs-you and idle replies
  that omp's transcript dates, the 32 KB limit, a new turn drops the box,
  and dialog, working and parked members keep none. An entry also
  records its crew card's lane: a crew that changes lanes moves its card,
  and Tern loses the nodes. A tab you switch to for the first time opens
  as a new box: the peek for a short reply, its top for a long one. The
  peek's key now holds the box's place in the agents view (its card's
  path and a crew member's key), so a short reply whose box moves (a crew
  that forms, breaks up or changes lanes) peeks again; a card's `body`
  that becomes its dialog's `scroll` in the same turn still peeks once.
  A kept box that the open tab takes over without its place
  starts by the member's own lane (`end` for a working stream). The
  reveal of a reply mark in a crew card follows the new key.
- **Checks.** Fixture sandbox (Tern, 1280 × 860; W1 and W2 given
  40-paragraph replies for this check only): W1 scrolled 400 px and W2
  200 px kept their places across tab switches, across closing the crew
  card with `j` and reopening it with `k`, and across a tour of five
  cards in three lanes. `tests/scroll_memory.test.luau` covers the
  memory's crew rules and the keyed boxes through the lanes.

## Changes in 0.215.1

- **A failed image paste names the Mac's clipboard** (user, 2026-11-23:
  "when trying to paste into Simul in iOS i often get 'the clipboard has
  no image'. but i can paste the image into other apps"). Tern sends the
  block only an empty `paste` key, so Simul reads the Mac's clipboard,
  which gets the phone's image only through Universal Clipboard. In
  the user's test (screenshot copied on the iPhone, Mac awake and near) the
  Mac's pasteboard did not change for 15 minutes (`changeCount` polled
  every 200 ms) and `useractivityd` logged nothing from the phone, while
  Mac to phone worked in 0.3 s. The dock now says `The Mac's clipboard
  holds no image`, and the phone guide and the limits say why other phone
  apps still paste. Asked Stencil again for the image on the paste key
  (`dev/tern-bug-notes.md`, item 42).

## Changes in 0.215.0

- **Needs you counts cards; working counts agents** (user, 2026-11-23:
  "needs who?", then "build it with your recommendation"). A crew counted
  each member that needed you, so one crew card in needs you could read
  `Needs you 3`, and the phone hid the open card's place (`2/6`) whenever
  a crew existed, since the place counted cards. Now:
  - **Needs you counts cards everywhere:** the lane header, the phone's
    lane toggle, the tab title, the status line, the widget ("2 need
    you"), the notes about other windows, the Focus counts and the bar.
    A member that needs you always pulls its crew card into needs you,
    and the card's tabs show each member that needs you. The bar and the
    widget show a crew once, at its member that comes first in the queue;
    a marker's number jumps to that member. The hotkey's next and
    previous still visit every agent's pane.
  - **The working header and the phone's toggle count working cards and
    add the agents that work inside a crew card in needs you:** `+2 in
    crews` beside the lane's name, `1+2` on the toggle. With no working
    card the lane stays and says "2 agents work in a crew card in Needs
    you". The status line and the widget still count every working
    agent.
  - The idle header counts idle cards.
  - The phone's lane toggle shows the open card's place again with
    crews.

## Changes in 0.214.0

- **A worker brings its questions and failures to its lead first**
  (user, 2026-11-23, "needs who?"). A crew card sat in needs you for
  two causes that its lead could answer:
  - **A worker's question.** Its first prompt told it only to send its
    result. A worker that asked with an `ask` form waited for you, while
    the same question as text went to its lead. The task now ends:
    "Send it your questions about the task with handoff(…), and use the
    ask tool only for what only the user can decide."
  - **A worker's failed turn.** A report went only after a turn that
    ended normally, so the lead waited and the worker needed you as
    **failed**. A turn that stops with an error now reports to its lead
    after omp's own retries: a Simul note with omp's error and the
    worker's pane, which asks the lead to retry, go on, or tell you when
    only you can fix the cause (a sign-in, a quota, an outage). The
    worker moves to idle once the lead has it. A turn that you stopped,
    or whose retry you cancelled, reports nothing; a retry that you run
    afterwards still reports its result. When the lead cannot take the
    report, the worker stays in needs you as before.
- **A report answers the lead's open task after a question.** When a
  lead answered a worker's question, the next report answered only the
  answer, so the task stayed open and the worker went to needs you as
  **finished without replying**. The worker's extension now links each
  question to the task it asked about, and the report of the turn that
  the answer starts answers that task.

## Changes in 0.213.0

- **Agents can tell another agent's message from yours.** A handoff
  reached its receiver as if you had typed it. When the receiver was
  busy, omp also added its note for your interruptions: "User
  interjection during work: priority; supersedes conflicting prior
  instructions." So a worker's report could override its lead's
  instructions as your order. The receiver now gives omp each handoff as
  another agent's message, and a busy receiver reads it after its
  running tool calls, without that note. The prompt names the sender
  and the kind (request, reply, report, message, task), says that it
  is not from you and gives no permission you have not given, and ends
  with how to answer. A spawned agent's first prompt takes the same
  path, so the new agent knows that its lead wrote the task. Simul's
  own notes (the report failure, crew changes, open workers before your
  prompt) say that Simul wrote them: some models get them as user
  text. Simul's prompt bubble shows only the message. An omp that
  started before this version takes no handoff until you restart it
  ([FEED.md §9](omp/FEED.md); research in
  `dev/research/agent-messaging/`).

## Changes in 0.212.0

- **Handoffs no longer land in an open form.** The `handoff` tool, and
  the report a worker sends its lead, typed the message into the
  receiver's pane. When the receiver showed an `ask` form, the text
  went into the form's focused field, and a submit sent it to the agent
  as your answer; in the editor it mixed with your draft. A message now
  goes to the receiver's inbox, a folder its omp reads every 250 ms. omp
  takes it as a prompt: an idle agent starts a turn, a busy one takes it
  after the running tool, and an open form keeps it waiting until you
  close the form. The receipt says what happened: started, queued
  (taken, starts when the agent is free), waiting in the inbox, or
  refused with the reason. An omp that started before this version has
  no inbox: a handoff to it fails with an error that asks for a restart
  of that omp, and nothing is typed into it. A worker whose report
  cannot reach its lead says so in its own stream. `tools/inbox-check.sh`
  checks the path with a real omp and an open form
  ([FEED.md §9](omp/FEED.md)).

## Changes in 0.211.0

- **A kata layer.** Simul comes with a layer provider for kata, a local
  issue tracker: `layers/kata.sh`. For each project folder that a kata
  project binds, it shows the counts of ready and open issues and lists
  the ready issues, lowest priority number first, with the tone `bad` on
  P0 and `warn` on P1. The option **Show** lists every open issue instead. A tap on
  an issue opens the new-agent form in that folder with a first message:
  read the issue, claim it if nobody owns it, close it with evidence. The
  provider only reads; nothing claims an issue until the agent does. A
  project that several folders share counts once in the totals. A read
  that fails (the daemon is not available, a project kata does not know,
  an answer out of shape, a run over 25 seconds) fails the run and names
  the folder, so Simul keeps the last facts and never shows an empty
  list for an unknown ledger. Install it with one link; it is also the
  example to copy for another ledger
  ([Layer providers](docs/reference/layer-providers.md#example-kata-work)).

## Changes in 0.210.4

- **A worker's report to its lead no longer needs you.** A worker that
  replied to the agent whose message started its turn moved to idle only
  when that agent had taken the reply and was no longer busy. While the
  lead worked, or waited on an ask dialog, the reply sat in its queue
  and the worker's done report held the whole crew card in needs you,
  also after you answered the lead. The worker now moves to idle while
  its reply waits in the lead's queue and after the lead takes it,
  whether or not the lead still works. A reply that nobody takes still
  needs you as **not started**.

## Changes in 0.210.3

- **A parked agent that lost its tab can come back.** When Tern loses a
  new tab, no window can move its pane into a tab, so **Bring back** said
  `out of reach`. For an idle omp agent, Bring back in the first Tern
  window now closes that pane and resumes the agent's session in a new tab
  of your session. Another window says `out of reach here · b in the first
  window, or X closes it`, because it cannot tell a lost pane from one the
  first window parked. While the agent works, the notice says `out of reach
  while it works · b again when it is idle`, because the close would end
  its turn. An omp that never finished a turn has no session yet, so the
  notice stays `out of reach · X closes it`.

## Changes in 0.210.2

- **Agents that start at the same time no longer start parked.** When an
  agent spawned two agents at once, Tern sometimes lost one of the new
  tabs. That agent kept running in no tab, so Simul showed it as parked.
  The omp feed now lets only one spawn at a time open its tab or split in
  a Tern, through an OS file lock beside Tern's daemon socket. The system
  frees the lock when a spawn ends, also when its omp crashes. An omp
  loads the feed when it starts, so an omp that started before this
  release keeps the old behaviour until it restarts.

## Changes in 0.210.1

- **An asking card shows the agent's posted note.** An agent can post its
  findings with a `write` to an `out://` file and then ask about them with
  a form that has no text of its own. The open card now shows each such
  post of the turn since the last answer, oldest first, then the text the
  agent asked with. Before, the card showed only the form. A failed write
  does not show, and a post that came before an answer does not show
  with the next question.

## Changes in 0.210.0

- **A provider chooses what a tap on its line does.** A version 2 answer
  can give a folder or an item a `tap`: one action of the same shape as a
  button (draft a new agent's prompt, open a file, or refresh the layer).
  A tap or ⏎ on that line, in a project card, a card by layer or a header
  widget, runs it; the tooltip names it. A line without a valid `tap`
  still opens the project page. A tap drawn before the provider changed
  its action does nothing
  ([Layer providers](docs/reference/layer-providers.md)).
- **Layer folders no longer hold up the roster.** Simul lists the layer
  programs and the pushed layer files in the background. A program wins
  over a pushed file with the same id. If one folder cannot be read, its
  chips stay as they were and the other folder still updates.

## Changes in 0.209.0

- In cards by layer, each list line's facts align to the right, as a
  project header's widgets do.

## Changes in 0.208.0

- **Project headers.** The settings button is gone: select the project's
  mark or name to open its page. The plus for a new agent is in each
  header again by default (the Agents layer's **New agent** fact; uncheck
  **Header** in its sheet to remove it). The header has the same padding
  on both sides.

## Changes in 0.207.0

- **Project headers.** A small spanner after the project name opens the
  project's page, in place of the sliders at the right end. The widgets
  in a header now align to the right.
- **New agent is an Agents fact.** Project cards have no plus by default.
  In the Agents layer's sheet, check **New agent** under **Header** for a
  plus at the right end of each header, or under **Row** for a
  **New agent** line after the agent lines. `n` still starts an agent in
  the cursor's project.
  [Start an agent](docs/guide/projects-view.md#start-an-agent)

## Changes in 0.206.0

- Every installed layer program and pushed file can have a chip. Simul runs
  up to four programs at a time. Waiting fact requests keep their place
  when a program needs to describe its chip again. Provider requests put
  visible cards first and can include 1,000 folders. Git and Forge each
  check up to 64 folders per batch and keep the results of earlier batches.
  A Git folder that times out on its own keeps its last result and
  retries separately without holding up the other folders.
- Layer facts, buttons and totals wrap. Select **N more** to read past
  eight items. Project names stay visible when you scroll a table sideways.
  Project headers stay on one line, even with a long selection of facts.
  Hover over clipped text to read it in full.
  Providers can supply up to 64 entries per list and 200 characters per
  text field. Stacked bars support eight parts. Trend charts average up
  to 500 samples and keep the final value exact.
  [Layer provider reference](docs/reference/layer-providers.md#safety-bounds)

## Changes in 0.205.0

- **More for layer providers.** A provider can ask in `wants` for
  `checks` (what a new agent starts with in each folder, and its failing
  check count, as the project page has them; Simul sends what it has and
  starts no check for it), `areas` (each folder's area) and `carded`
  (whether a window shows the folder's card). A version 2 answer can give
  a fact a built-in look (`kind`: branch, dirty, push, pr, issue, age), a
  folder a `weight` (its place in a list card), and a `draft` with
  `prompt_from: "run"`: a tap runs the provider with the action and opens
  the new-agent form with the prompt it answers, never sending it. A
  queued draft whose button went or whose chip turned off is dropped; a
  pushed layer cannot use it
  ([Layer providers](docs/reference/layer-providers.md)).
- **Layer sheets and cards, four fixes.** Every window highlights the
  option a provider last ran with (one run serves every window); a choice
  that waits and is then replaced never shows as active. Each Header or
  Row box click changes one fact, so two quick clicks both stay. The
  sheet's examples show a built-in's facts as it draws them, not raw
  zeros. List cards draw and fold the same picked facts as tables, and a
  folder with buttons, items, a weight, or a bad or warn fact never folds
  into the quiet line only because its picked facts are empty.
- **Settings without hint lines.** The sheet no longer says under its
  title that every window shares it, and its pages no longer end in a key
  line; the key bar, the tabs and Close (esc) say the same. Only a field
  open for editing still names its keys (what esc does to its text).

## Changes in 0.204.0

- **Push a layer through a file.** A program that runs on its own schedule
  (a CI job, a cron task, a long check) can write its layer as
  `<id>.json` in `~/.local/state/simul/layers` (under `$XDG_STATE_HOME`
  when it is set), in a provider's answer shape, version 1 or 2. Simul
  runs nothing for it: it reads the folder every 30 seconds, gives each
  file a chip like a provider's, and drops the chip when the file goes. A
  pushed layer has no request, so no context, options or forge, and no
  `refresh` buttons; `draft` and `open` work. A file that cannot be read
  or is refused keeps the last facts; a provider program with the same id
  wins
  ([Layer providers](docs/reference/layer-providers.md#push-a-layer-through-a-file)).
- **An example provider: omp usage.** `omp/stats-layer.sh` sends, for each
  project folder omp ran in, every value from omp's stats index as a col
  (cost, sessions, failed share, change on the window before, tokens,
  requests, last request, spend per hour or day) with totals, and reads
  the **Window** option (24h, 7d, 30d). Install it with one symbolic link
  to the live release
  ([Example: omp usage](docs/reference/layer-providers.md#example-omp-usage)).
  `OMP_STATS_NO_SYNC=1` skips its index update.

## Changes in 0.203.0

- **Context counts skills and MCP servers where they come from.** A
  folder's start was split by its context files only, so the skills and
  MCP servers of a project's own config, or of an area's `.agents` bundle
  (agent-areas), counted as every project's: `~/@pim` read "This project
  adds 0 · every project 34.5k" while its bundle added about 11.9k. Each
  reading now also runs `get_state` in an empty folder under `TMPDIR`
  (tools/probe.sh `@@ baseline`), and that start is every project's part.
  The rest beyond the context files is the project's when the folder has
  agent config of its own (`.agents/skills`, `.omp/mcp.json` and the rest
  of `Probe.CONFIG`), else the folders above's. A reading from before
  keeps the old split until the next one. The budget fix's message now
  names skills and MCP servers too. Tested on real readings: `~/@pim`
  reads own 5.2k · every project 23.9k (was own 0 · every project 29.1k).
  Limit: a folder with config of its own inside an area with a bundle
  counts the bundle as its own (omp names no source for a skill or MCP
  tool).

## Changes in 0.202.0

- **The layout file.** `~/.config/simul/layout.json` (under
  `$XDG_CONFIG_HOME` when it is set) holds what the layers' sheets cannot
  set. Its first setting, `header_order`, orders the widgets beside a
  project's name apart from the layers' order, which still orders the
  rows, the cards by layer and the chips. Simul reads the file every 30
  seconds. A file with a setting out of shape is ignored as a whole and the
  last good one stays (the reason goes to Tern's log once); no file puts
  the defaults back
  ([The layout file](docs/reference/layout-file.md)). Tested in a fixture
  sandbox: two provider widgets swapped within one read of a new file, a
  file that named a layer twice was refused, and deleting the file put
  the layers' order back.

## Changes in 0.201.0

- **N older counts every older session.** A project card's **N older ›**
  stopped at 9, because the past-session look reads only a folder's ten
  newest files. The count now adds the closed-session index's other
  sessions in that folder (lib/archive.luau `histories`), and the session
  explorer lists them all, 50 rows at a time with a **Show more** row at
  the end (moving past the last row shows the next page too). The host
  reads summaries only for the rows near the selection. The History
  layer's older fact, its "in all" count and a provider's `past.sessions`
  now count the whole history too. A new index scan (every five minutes)
  updates the cards, also with no search open.

## Changes in 0.200.1

- **The project page fades into its bar.** The page's scroller fades its
  last 24 px into the bar at its foot, like the lanes and the projects view.
  With the phone on its side, where the whole page scrolls, the bar sticks
  to the foot of the screen, blurred, under a fading edge (it was below the
  content, out of view). The phone's layers button now matches the thumb
  row (44 px, its colours) and hides under the new-agent form.

## Changes in 0.200.0

- **Layer providers get items, actions and stacked bars** (step 3 of the
  composable projects view). A provider may answer `simul_layer: 2`; the
  request still names 1, and version 1 answers work as before. Version 2
  opens to providers what Health and Context have had since 0.198.0, with
  the same field names: lines under a folder (`dirs.*.items`, at most 8),
  buttons on the card header, the folder's line and each item (`actions`,
  at most 3 each), a col drawn as one bar in 2 or 3 parts (`cols[].stack`)
  and a line across those bars (`view.mark`). An action fills the
  new-agent form with a prompt in a folder and never sends (`draft`), opens
  a file in Tern's editor (`open`), or runs the provider again at once for
  all its folders (`refresh`). Simul drops what is out of shape and keeps
  the rest
  ([Layer providers](docs/reference/layer-providers.md#items-and-actions)).
  A run for folders that answers without `dirs` now clears the provider's
  facts, as that page always said; before, the last facts stayed.
  Tested in a fixture sandbox with a version 2 provider: its row, items
  and buttons on a project card, a Fix that opened the new-agent form with
  the two-line prompt, a refresh on the line and Run all on the card that
  each ran it again, and its stacked bars with a legend and a limit line
  in cards by layer.
## Changes in 0.199.2

- **The project page's bar is at the foot.** Back, the mark, the name and
  the plus now sit under the page, like the row on every other screen; the
  appearance palette opens upward from it.

## Changes in 0.199.1

- **Shorter styles, same look.** Runs of rules under the roster's region
  prefix (`.sf-region[data-surface='plugin.simul.roster']`) are now one
  nested block each, with the same specificity and order: about 7 KB less
  as loaded (247,527 bytes). The styles test keeps 8 KiB free again.
  `carousel.css` stays as `tools/carousel-css.py` writes it. The docs
  screenshots before and after matched, but for clocks and one capture
  whose step did not run in the base.

## Changes in 0.199.0

- **Git repositories become projects; the Repos layer goes** (user,
  2026-11-21, design C of the area-repos prototype: "A with exclusions").
  The Repos chip did not fit cards by layer: it added folders, not facts.
  Now Settings › Areas decides. Each area with a projects folder has a
  switch, **Its repositories are projects**, that takes the git
  repositories under its folders with an omp session or a commit in the
  last 30 days. A folded line under it (**› 5 of 7 are projects**) opens
  the area's repositories, each with a switch that leaves one out or takes
  an older one in. A chosen repository that no project card has yet is a
  project with no agent: a card in cards by project, a line in each
  layer's card in cards by layer, in find, in the new-agent form and with
  its own page. The choices are Simul's keys in the areas file
  (`editors.simul`: `repos:<area>`, `repo-in:<folder>`,
  `repo-out:<folder>`). The search for repositories now also looks one
  level inside a folder that is no repository (`~/@dev/tern-plugins/simul`)
  and counts each one's omp sessions; it runs only while an area takes its
  repositories or the Areas page is open. The Repos chip, the repository
  cards and the Repos card are gone; a saved Repos chip does nothing.
- **Settings › Areas: an agent to set them up, and fewer words** (the user:
  "do we really nee "Ask your agent" for a list, esp. as the agent gets
  no tools anyway? ... maybe it should spawn a headed omp"). The first
  line, **Set up with an agent**, opens the new-agent form in your home
  folder with a first message that asks omp to look at your folders,
  propose areas, move folders only when you agree, and write the areas
  file with you; nothing is sent until you send it. The background
  agent ("Ask your agent", "Fill it", "Continue in a pane") and its
  script are gone. An area's ↑, ↓ and trash share the line of its name
  and folder. The pattern mode is **A regex** and says which regular
  expression subset it takes. The areas file's path moved behind an info
  icon beside **The areas are**. Shorter lines throughout the page.

## Changes in 0.198.0

- **Health and Context layers** (user, 2026-11-20: "toggle on in the
  project's view a column for each project for the health report that is
  currently only accessible under project settings"; five prototype rounds,
  then the decisions of 2026-11-21: keep the row, one global budget). Two
  new chips bring the checks and the start of each project's page into the
  projects view. **Health** is a row on each project card ("2 failing"),
  with each failing check under it and its fixes as buttons; a project
  whose checks all pass is quiet, and its card in cards by layer has
  **Probe all**. **Context** draws what a new agent starts with as one bar
  per project in three parts: every project, the folders above it, and the
  project itself. Both are off until you turn them on; while one is on,
  Simul asks for a reading of each card folder that has none or a day-old
  one. A fix never runs by itself: **Fix**, and **Remove** for a leftover
  worktree, open the new-agent form with a message you send yourself.
- **Start budget** (Settings → General): the most tokens a new agent
  should start with, 32k by default (omp's own start is about 20k), or
  16k, 24k, 48k or off. A project over it gets a failing check with a
  **Tighten with agent** fix, on its page and in Health, and Context marks
  it across every bar.
- **Cards by layer group by area** while projects are grouped by area: a
  list or bars card puts each area's lines under its name. A table or bars
  card draws its totals once, above the groups.
- Layer providers can no longer use the ids `health` and `context`.
- The styles test keeps 4 KiB free under Tern's limit, not 8 KiB (user,
  2026-11-21).

## Changes in 0.197.0

- **The Mac's row is at the bottom, as on the phone** (user, 2026-11-21:
  "the desktop navrow should be bottom screen, like mobile"). The view
  tabs, **Find**, the pivot, **Layers**, **New agent** and **Settings**
  sit at the foot of the roster at every size, over the dock. The other
  window's note stays at the top. The areas panel of **Find** opens
  upward, out of the row.
- **On the Mac the layer chips stand at the bottom right**, over the row
  (user, 2026-11-21: "more likely to clear the cards on the screen"), as
  a phone's rise over its button. A layer's sheet opens there too.
  Before, they hung from the top right, under the **Layers** button.
- **The pivot's words are by Area and by Layer** (user, 2026-11-21).
  The lit half of the pivot toggle said **Layers** beside the **Layers**
  button; now it says **by Area** or **by Layer**, on the Mac and on the
  phone.
- **A narrow Mac pane keeps Find usable in Projects.** At 900 px or less,
  **New agent** and **Layers** drop their words there and keep their
  icons, so the find field keeps about 160 px at 760 px instead of 17 px.
- The row's styles are shorter: the Mac's sizes are the base, and the
  phone's block alone sets its own.

## Changes in 0.196.2

- **The Mac's projects pivot is a toggle** (user, 2026-11-21: "on
  desktop, the projects/layers is not a toggle. it should look more like
  mobile"). The folder and columns chips before **Layers** are now one
  toggle in the look of the view tabs, as on the phone: the lit half
  shows its word (**Projects** or **Layers**), the other half its icon,
  and a click on either half switches.

## Changes in 0.196.1

- **Reorder's arrows are easy to see** (user, 2026-11-21, design D of
  the reorder-look prototype, with the lighter grey). In reorder mode each
  chip's `↑` and `↓` sit in a short grey part that comes out from under
  the chip's outer end, so the chip keeps its place and its rounded end.
  On a phone the part is on the thumb's side, as the Thumb setting says
  (before, the arrows stayed on the left). An arrow at either end of the
  order dims in place. **Reorder** and **Done** look like the chips. The
  rail's and the project lines' selectors are shorter, with the same
  weight, to keep the styles under Tern's limit.

## Changes in 0.196.0

- **Pick each layer's facts, its options and its order** (user,
  2026-11-21, design A of the layer-values prototype). A layer's sheet
  lists the facts the layer can show, each with an example from your
  projects and two boxes: **Header** shows it beside the project's name,
  in a widget with the layer's icon; **Row** shows it in the layer's row,
  which is also its line in cards by layer. A fact can be in both; an undo
  button gives back the layer's own. A provider's options are rows of
  buttons, and a new choice runs it again at once.
- **The chips are a column on the right, and Reorder moves them** (user,
  2026-11-21, design A of the layer-order prototype after three rounds).
  On the Mac the Layers button raises the chips in a column on the right,
  as on the phone, with no popover and no scrim, so the cards stay in
  sight; a pen's sheet takes the chips' place. The phone's scrim no longer
  dims the cards. **Reorder** under the chips puts a bare `↑` and `↓`
  beside each chip (the chip keeps its place and width); **Done** or `Esc`
  ends it. The one order (saved as `layer_order`) sets the header's
  widgets, the sections of a project card (agent lines, rows, last session
  line), the cards by layer and the chips; `j`/`k` in cards by layer go
  card by card in that order.
- Every card in cards by layer is one column wide (the user: wide cards added
  layout trouble for little use): the sheet's `1×`/`2×`/`3×` row, saved
  widths and a provider's `view.span` are gone.
- In cards by layer a table's columns are the facts you picked for the row,
  in order, then the layer's trends; bars draw the first picked number and
  the card's title names it ("omp 7d · Cost").
- The line under a card's header is gone, and with it the place row
  (Header line, Row, Off). Git is now a row like the other layers until you
  put its facts in the header, and rows no longer hide quiet facts (a
  branch alone, issues alone); a repo's card, which has no rows, still
  shows Git's facts on its line. A place a roster saved before keeps its
  look, slot by slot until you set that slot: Git beside the name keeps its
  facts there, a layer on the header line puts its facts beside the name
  (Agents: need you and working), and Off shows nothing.
- Each box holds at most four facts: past that, the other boxes dim.
  Git's last commit, when you pick it, shows on clean repos too.
- The built-in layers offer their facts one by one: Git (branch, changed,
  push, last commit), Forge (PRs, issues), Agents (need you, working, idle,
  agent lines) and History (last, title, older, last session line).
- **Providers** (docs/reference/layer-providers.md, "Values and views"):
  new value kinds `percent`, `delta`, `tokens` and `age`; `unit` and
  `unit_one` after a number (`14 sessions`, `1 session`); `view.facts` and
  `view.head` pick the cols that make the row's and the header's facts;
  `tones` per value; a folder with values needs no `bits`; `options` in
  the describe answer, whose chosen values each run's request carries.

## Changes in 0.195.2

- **The lane toggle's count no longer goes stale on the iPhone** (user,
  2026-11-21: "the working lane lost its count"). The working half showed
  Tern's spinner in the accent colour, so it knew an agent worked, beside
  a `0`. A count that went up was a new node keyed by the count (`n1`),
  and went back to the key `n` once its pop ended; the iPhone kept the old
  `n` node's text. The count now keeps one key, and the pop is a class
  that takes turns between two animation names by the count's parity, so
  a second rise pops again. Proven on the Mac sandbox (classes and text
  after 0 → 1 → 3 rises); the iPhone itself is unchecked.
- **The phone row no longer runs past the screen's edge** (user,
  2026-11-21: "sometimes the needs/working toggle gets clipped on the
  mobile edge"). With wide counts (`Needs 2/3`, `✳ 0`) the row needed a
  few pixels more than the pane, and the lane toggle at the edge lost its
  rim. The fill between find and the toggles gives back the gap it adds,
  and the lane toggle's halves give up their side padding (down to 40 px
  each) before the row overflows. In a 402 px phone sandbox nothing moves;
  at 350 px the row now fits with `Needs 4` whole.

## Changes in 0.195.1

- **Another agent's message no longer takes over your turn** (user,
  2026-11-21: "looks like Simul just lost track of the LAYER agent?"). A
  handoff that reaches a working omp lands in its running turn as a steer
  (omp marks it `steering`). Simul took it for the start of a new turn
  whose sender was that agent, so when that agent took the receiver's
  reply, the receiver's finished turn went to idle, not to needs you:
  LAYER's report on the work you had asked for ("Simul 0.195.0 is live …
  ready for you to look at") sat in idle because HEALTH's request came six
  minutes into that turn and LAYER answered it. Now another agent's steer
  is part of the running turn: the turn keeps its prompt, its sender, its
  stream and its hands, and the feed lists the message in `turn.steers`
  (omp/FEED.md §4.3), where it counts as delivered (a request is taken, a
  one-way message is never "not started", a reply closes its request). A
  steer you type still starts a turn. The transcript fold has the same
  rule, and the handoff tool's receipt ("it started") counts a steer.
- The feed names the turn's sender in a new `turn.start_env`;
  `turn.prompt_env` still names the newest handoff the turn took, so the
  handoff tools of omps that started before this release, and Simul after
  a rollback, still see a steered handoff as taken.
- An omp that started before this release keeps the old feed writer until
  it restarts (docs/reference/limits.md).

## Changes in 0.195.0

- **Context for layer providers** (step 2 of the layer seam,
  `dev/composable-projects-view.md`). A provider lists in its describe
  answer what it wants to know (`wants`: any of `lanes`, `git`, `past`),
  and each run's request then carries a `context` object by folder: the
  agents by lane, the git state (branch, default, changed, ahead, last
  commit) and the past sessions (count, last time and title). A provider
  that wants `git` makes Simul read git as if the git chip were on. A
  change of context runs the provider again, at most every 30 seconds
  (docs/reference/layer-providers.md, "Context"). No visible change.
- Checked in a fixture sandbox with real providers (`SIMUL_LAYERS=real`):
  a stub provider that wants all three got 11 folders with lanes and past;
  git was `{}` because the fixture's folders are not repositories (git is
  covered by the unit tests).

## Changes in 0.194.1

- **One seam for every layer** (user, 2026-11-21: users bring their own
  layers without editing Simul code; step 1 of the plan in
  `dev/composable-projects-view.md`, "The seam"). Each layer is now a
  source (`lib/layer_sources.luau`) with one shape: its chip, its places on
  project cards, and an answer of facts by folder in the shape of a layer
  provider's JSON answer. The built-in layers (Agents, History, Git, Forge,
  Repos) are in-process sources; a provider is a source whose answer is its
  checked facts. The fact table (`Facts.columns`), the chips behind the
  Layers button and the reserved provider ids all read the same list, so
  `Facts.columns` has no code for a single layer left. No visible change:
  the `tools/shots.sh layers` screenshots matched the 0.194.0 ones pixel for
  pixel.
- `dev/composable-projects-view.md` records what the built-ins still do
  that a provider cannot (actions, context, folders of its own, push,
  widget bits, the `head` place, limits), what Health and Context need
  (actions of three kinds at three levels, items, stacked bars with a mark,
  area groups with notes), and the step that opens each. The sources'
  context carries the host's probes for them.
- The layer providers page now says where a provider's facts show since
  0.193.0: a row on each project card by default, a chip behind the
  Layers button. It also names `agents` and `history` among the ids a
  provider cannot take.

## Changes in 0.194.0

- **Layer lines and rows are `j`/`k` stops** (user, 2026-11-21: "make the
  layer card lines and rows j/k stops"). In cards by layer, `j` and `k` step
  through every card's lines in reading order: the wide cards' band first
  (in the layers' order), then each column from the top; the quiet line is
  none. A bars card steps its bars largest first, as drawn; a table card
  selects its row (Tern's `selected`, which keeps the row in view). On a
  project card the layers' rows are stops after the agents' lines and
  before the last session's line. `⏎` does what a tap does: the project's
  page, or the git block for a repository's line or Git's row. A line and
  its row share one cursor id (`layer:<layer>:<folder>`), so the cursor
  keeps its place when the pivot changes and both are drawn; `n` and `o`
  act on the cursor's folder.
- **A tap on a table row** opens its line, as a tap on a list's line does.
- A layer's row on a project card takes a tap too (the project's page; Git's
  row the git block).
- Bars now key their lines by folder in hex, as list lines do, so a folder
  with a dot keeps a valid node path.
- Checked in a sandbox at 1280 × 860: `j` from the top went Agents, then
  omp usage's bars, then the columns; the Tracker table selected its row;
  `⏎` on a line opened the project's page. A tap on a table row was not
  checked (it needs Tern's `select` event, which the sandbox click missed).

## Changes in 0.193.0

- **Layer views** (user, 2026-11-21, after six rounds of the layer-views
  prototype: "3", then "keep width, drop the menus"). Each layer now
  chooses how it shows, and you can change it:
  - **Agents and History are layers.** Their chips come first and are on
    until you turn them off. On a project card the Agents layer is the agent
    lines, and History is the last-session line. Each can also be a widget
    on the header line ("2 need you · 1 working"; idle agents are left out)
    or be hidden. Cards by layer give each its own card.
  - **One Layers button.** The layer chips left the top row: on the Mac,
    **Layers N** opens them in a popover; on a phone, a floating layers
    button above the bottom bar raises them. The projects toggle's hold no
    longer lists the layers.
  - **A pen on each chip** opens that layer's sheet: where project cards
    show it (beside the name for Git, a header-line widget, a row of its
    own, or off) and its card in cards by layer (list, table or bars, and
    on the Mac 1 to 3 columns wide). On a phone the sheet docks above the
    bottom bar with no scrim, so the cards answer each tap; in cards by
    layer the layer's card scrolls into view. Your choices are saved.
  - **Providers can send values and a view** (optional fields in
    `simul_layer: 1`): `cols`, `totals`, `view` and `dirs.*.vals`, checked
    and capped (6 cols, 4 totals, 30 trend points). See
    [Values and views](docs/reference/layer-providers.md#values-and-views).
    `agents` and `history` are now reserved ids.
  - Providers and Forge default to a row of their own on project cards; a
    provider's `view.place` or your sheet can put them on the header line.
- The right-click menus on layer chips, card heads, rows and widgets are
  gone; the sheet replaces them.
- The styles shed about 8 KB with no change on screen (the carousel's
  generated rules share their selectors), so the new `layers.css` fits
  under Tern's 256 KiB limit with the 8 KiB margin.
- Known gaps: the lines of a layer card and a layer's rows are not `j`/`k`
  stops; a tap on a table row does nothing yet.

## Changes in 0.192.0

- **A pasted image shows a spinning tile until it arrives** (user,
  2026-11-21: "when i paste an image i need an indicator showing its
  loading"). A paste of a clipboard image runs `tools/clip-image.sh`, and
  from the iPhone that waits for Universal Clipboard to bring the image to
  the Mac, so the field showed nothing for seconds. Now each paste still
  being saved puts a tile under its field (`ctx.pasting`, `Images.strip`):
  the thumbnail's place with Tern's spinner, replaced by the image's tile
  when the file is saved, or dropped with the dock's notice when it fails.
  Sandbox: with a clipboard script slowed to 8 s, the tile spun under the
  reply field at 1280 × 860 and at 390 × 464 (keyboard up), then gave way
  to the image's tile while the field kept the caret. Not checked on the
  iPhone.
- Known limits names Tern's touch and hold in a phone field: it opens the
  pane menu and puts the keyboard away (Stencil item 21, still so on Tern
  0.9.29); a plugin cannot change it.

## Changes in 0.191.1

- **The context drawer fits a short card** (user, 2026-11-21: "i cant
  scroll to click submit"). On a phone the drawer's Review was taller than
  the open card, so the card cut off Send (Done) and nothing scrolled. Now
  the card's text gives way first, to its 64 px floor; then the drawer's
  steps scroll inside it, and Hide and Send stay pinned at its foot
  (cold.css). Its edge moved to a frame that does not scroll, because Tern
  draws a scroller's own edge at its scrolled place. Checked in a sandbox at
  390 × 640 and 390 × 844 in the phone shell and at 1280 × 860.

## Changes in 0.191.0

- **A mark for one agent that needs you shows its kind** (user, 2026-11-21,
  option B of the kind-colour audit: "B"). Orange meant both "needs you"
  (any kind) and the dialog and waiting kinds, so a decide agent was violet
  on its card and orange in its crew's lamps. Now a mark that stands for one
  agent takes its reason's palette tone (`U.lane_class`, rail.css): a crew
  card's worker lamps (with the reason in the lamp's title), the lamps of
  each project in the new-agent form, and the reason words of its "Running
  here" lines. A muted tone draws the text colour, so the mark still stands
  apart from an idle agent's grey. Totals keep the warning colour: lane and
  row counts, "N needs you", the widget, Focus counts and SketchyBar.
- A crew card's member tabs are native spans, which take only Tern's own
  style tokens (a sandbox probe: `warning ar-probe-tone` drew `sf-t-warning`
  alone). So a member that needs you draws the nearest token: error (stuck),
  warning (dialog, waiting, and the Signal palette's asks), success (done),
  and "strong" for the ask and do hues and muted reasons.
- A closed window's agent keeps the warning lamp: its row carries no reason
  (`C.Background`), so it has no kind to show.

## Changes in 0.190.3

- **Kind colours follow the palette everywhere** (user, 2026-11-21: "simul
  kind colours are inconsistent. i see both orange and purple given to
  'decide'"). An audit in a sandbox with the Multicolour palette found three
  places that drew a kind in the warning colour:
  - The projects view's reason glyph was orange for every kind, in every
    palette (decide, tell, do, wait, blocked …). Its rule picked the tone
    with `[class*='is-t-']`, which Tern's CSS ignores; it is a class
    selector now (rail.css). Sandbox pixels: decide and tell violet, do
    blue, wait grey, blocked red, dialog orange.
  - The star and edge of the option the agent recommends, and "Pick some…",
    were always orange. They take the request's palette tone now: the quick
    row's buttons and the mark's pop-out carry `is-t-<tone>` (violet for a
    decide in Multicolour, the warning colour in Signal, grey in Mono).
  - The need sentence's rule took the warning colour when no reason words
    led it (a card opened in the projects view). It carries its reason's
    tone now (a blocked card's rule is red).

## Changes in 0.190.2

- **The probe log lines from 0.190.1 are gone.** Two iPhone tests
  (2026-11-20 and 2026-11-21) logged each tap after Other: an empty or
  typed Other, in the same question or another one, then a row, the Notes
  field and Submit. Every row tap closed the open Other field, kept its
  text, and took the pick. The stuck card of 0.190.0 did not come back, so
  its cause stays unknown.

## Changes in 0.190.1

- **Probe: a tap after Other in the ask card** (user, 2026-11-20, on
  0.190.0: "on q3 i tapped other, but then couldnt change back. and all
  answers were then fixed - tapping highlighted the row but didnt
  change"). A sandbox with a real omp 19.0.1, also at the keyboard's short
  height, took a pick after Other every time, so the iPhone's path differs.
  Temporary `simul probe:` log lines: each roster event (with the open
  field), what a row's select resolves to (lib/drawer.luau), and each
  change to the card's answers and its result (roster.luau
  `form_change`). They go once the cause is known.

## Changes in 0.190.0

- **Every question in omp 19's ask card is open** (user, 2026-11-20: "i
  dont really get the point of the supposed fold … same elements are there
  as unfolded, just different presentation? and switching answers now lags
  a bit"; then "do the all open radios, no fold, no auto advance"). The card
  drew one question with radios and folded the others into pills, copied
  from omp, whose terminal is short; and since 0.187.7 a pick folded its
  question and opened the next, so every tap changed the whole card. Now
  every question shows its radios, checks or text field, under its
  fieldset's legend, and a pick changes only its own row. Gone: the folds,
  their pills and "+N", the automatic next question, and the fold's note
  from omp's pane (`fold_note`), which nothing else showed. Note shows
  while a question is a choice and notes the row a tap touched last. An
  empty text field shows the form's placeholder (0.189.1), else its
  question. 0.189.1's render took 0.08 ms against 0.07 ms before, so the
  lag was not drawing; that the whole-card change of the advance was its
  cause is a guess. A sandbox with a real omp 19.0.1 at phone size showed
  all three questions open, and taps on Beta and Tests changed only their
  rows ("1 of 3", then "2 of 3 answered").

## Changes in 0.189.1

- **A folded question in omp 19's ask card is omp's own summary** (user,
  2026-11-20: "build per your recommendations", after "how have we
  deviated from the omp version?"). The card's fold was Simul's own and
  had drifted from omp's; it is now a port of omp 19.0.1's (`#se` and
  `#Ct` in `html-form/dialog.ts`, `YLe` in `native/ask-card.ts`, read
  from its binary). A picked option always shows as a pill, in the
  options' order, and the first others fill to 4: a pick on option 5 or
  later showed no pill before, so the question looked unanswered but for
  its ✓. "+N" counts every pill left out, Other's included. On a
  one-answer question, Other's pill shows only while no option is picked;
  a disabled option that is not picked shows no pill; labels, Other's
  text and notes show on one line. An empty text field shows its
  placeholder (lib/form.luau now reads `placeholder`), a password shows
  dots, and a field is answered (✓, and in "N of M answered") only when
  its text passes its checks; the count leaves out unnamed fields and
  shows from two fields on. The card keeps the user's two differences: a
  pill's whole label, wrapped (omp cuts it at 20 characters), and a pick
  that opens the next question (omp moves on only on ⏎). Tests in
  `tests/drawer.test.luau` (they fail before the change); a sandbox with
  a real omp 19.0.1 showed a pick on the fifth of six options fold to
  "Stable, Beta, Nightly, ✓ Long-term support, +2" and the placeholder in
  the empty field.

## Changes in 0.189.0

- **A working card's spinner sits on the project mark** (user,
  2026-11-20: "for consistency between the needs you and working lanes …
  move the tern loading animation … to a badge overlay on the project
  icon"; of the prototype's discs: "they're too small. what if they aren't
  within a pill - just the spinner overlay?"; then "build D"). In the
  agents view, Tern's starburst no longer leads a working card's header:
  it sits bare on the top right corner of the project mark, where a
  needs-you card has its reason badge, at 110 % and in the accent colour,
  with no disc. The title gets the spinner's room. A working card with no
  project keeps the spinner at the start of the row. A working-lane card
  that is not working has no lamp: its age already says `Idle 2m`. The
  projects view, which mixes states, keeps the spinner before the title.
  The spinner's tooltip gives the time in its state (`Working 12m`).

## Changes in 0.188.1

- **A turn the classifier missed is read again** (user, 2026-11-20:
  "after restarting tern daemon, my cards are missing their annotations
  from the classifier"). After the daemon restart, one omp call timed out
  at 21:20:51. `tools/classify.sh` then skipped omp for ten minutes, so
  every turn that finished in that time got the phrase rules: no request
  marks, no **decide** or **+N**. The host stored that reason and used it
  again on each reload, so the marks never came back. Now a turn that gets
  the phrase rules because the classifier gave no answer is read again
  after 11 minutes (`TIME.classify_retry_s`), or at once when another
  turn gets an answer. A turn gets at most 3 reads (`LIMIT.classify_tries`).
  The card keeps the phrase rules' reason until the answer comes. After a
  reload, a stored phrase-rules reason is read again once while the
  classifier is on, so the cards from the restart get their marks back.
  A turn with no text for the classifier, or with the classifier off,
  keeps the phrase rules and is not read again.

## Changes in 0.188.0

- **Projects pivots: cards by project or cards by layer** (user,
  2026-11-20: "the toggle is between the per project cards and per layer
  cards … composable views"). A pivot chooses what each card stands for.
  Cards by layer show one card for each layer that is on (Git, Forge,
  Repos, each provider), with a line for each project it has facts about,
  the heaviest first. On the Mac, two chips before the layer chips switch
  it; on a narrow screen the **projects toggle** takes the view switch's
  place and works as the lane toggle does: from Agents it opens Projects
  as you left it, in Projects a tap on either half switches, and the lit
  half shows its word. The chips, find and the areas apply to both pivots.
  Design: `dev/composable-projects-view.md`; screenshots
  `projects-layers-wide-*`, `phone-projects-layers`.
- **The layer decides what is quiet.** In cards by layer, the projects a
  layer calls quiet share one line at the foot of its card. Git: a branch
  alone, or changes an agent works on, with nothing to push. Forge: issues
  and no pull request. Repos: no commit in the last 30 days. A provider
  sends `dirs.*.quiet: true` (new, optional in contract v1;
  `docs/reference/layer-providers.md`).
- **Repos is a layer like the others.** The Repos card is gone: in cards
  by project each recent repository has a card of its own (its line, Git
  facts, age and plus, as before); in cards by layer, Repos is a card whose
  old repositories are its quiet line. The **N more / fewer** line goes
  with it (`ui.repos_all`, the `repos-more` act).
- One fact table (`lib/facts.luau`) now feeds both pivots, so a layer reads
  the same in each; the cards by project draw from it with no visible
  change. `CONTEXT.md` defines layer, fact, pivot, weight and quiet; the
  name "layer" was kept by choice (the design note records why).
- Not yet: `j`/`k` do not stop on the lines of cards by layer, and with the
  repos chip on, providers are asked only about the project cards' folders.

## Changes in 0.187.7

- **A pick in omp 19's ask card opens the next question** (user,
  2026-11-20: "why do i get radios for the first question and pills
  thereafter?"). omp's own card does this on ⏎ (its `#Q`, omp 19.0.1), not
  on a click: a probe on 2026-11-20 saw 6 of 6 click picks leave the
  question open (`dev/research/ask-open-latency`). Simul advances on a tap,
  as 0.184.0 did, because a phone has no ⏎. The card's copy kept the first
  question open until a tap on another, so every later question showed
  only as pills. Now a pick on a one-answer
  question folds it and opens the next; after the last question, the first
  one with no answer opens; with every question answered, the last pick's
  question stays open for Submit. A check on a many-answer question does
  not advance, and nor does Other, which opens its field. To add a note to
  a pick: touch and hold its row and choose "Add a note" (no pick, no
  advance), or tap its folded question to open it again, then Note. A
  test in `tests/drawer.test.luau` drives a pick and a check through the
  card's answers; no sandbox fixture draws omp 19's card, so no shot.

## Changes in 0.187.6

- **A long answer pill in the ask card wraps onto more lines** (user,
  2026-11-20, of 0.187.5's pills: "see the problem?"). The "…" kept the
  pill inside the card but hid the end of the option. Now the label wraps,
  as the open field's radio rows do. The radius is half the one-line
  height, so a one-line pill keeps its round ends. In a 390 px phone
  sandbox, two long pills drew on two lines each (56 px high) inside the
  358 px row; at 1280 px they stayed on one line.

## Changes in 0.187.5

- **A long answer pill in the ask card stays inside the card** (user,
  2026-11-20: "simul ask card answer buttons get cut off"). A folded field
  shows the form's whole option labels, and on the phone a long one ran
  past the card's right edge. Each pill is now at most the row's width,
  and its label ends with "…". The open field still shows the whole label.
  A 390 px sandbox showed two long pills cut inside the 358 px row.

## Changes in 0.187.4

- **A turn whose only requests are to wait or hold off is not asks**
  (user, 2026-11-20, on the DISK card: "fix that too"). The classifier
  read the report's tip "Do not point omp's archive folder at the NAS." as
  a Wait or refrain request in 5 to 8 of 10 runs, and with no other
  request the card asked. Now such requests do not make the turn `asks`;
  the reason is `awaits` for an open wait, else `done`. A wait request
  beside any other request stays, and the card still marks none. With
  0.187.3, all 10 stored answers for that turn read as `done`. On the card
  bench (200 turns, three runs on 2026-11-19 and three on 2026-11-20), no
  turn had only wait requests, so nothing else changes. A prompt rule that
  called advice no request was measured and dropped: it removed the tip in
  10 of 10 runs, but every run lost a required decision (`t020`, "Do you
  want me to do items 1 and 2 now", answered yes) and `t037`'s steps.

## Changes in 0.187.3

- **A wait that the turn already answered no longer reads as awaits**
  (user, 2026-11-20: the DISK card said **awaits** "Its result will
  arrive here when it finishes." over a report that asked nothing). The
  agent wrote that line, the job's result came, and the agent finished in
  the same turn; the classifier copied the old line as a wait, and any
  wait it copied made the turn `awaits`. Now a wait counts only when its
  quote comes after the turn's last background job result, process exit
  or other agent's message (`Reasons.WAKES`; the transcript fold and the
  feed's replies mark the text block after one, `Block.woke`). The phrase
  rules end a wait on the same kinds; before, only another agent's
  message ended one. The prompt is unchanged. A card already marked keeps
  its reason until its next turn.

## Changes in 0.187.2

- **The restart entries say what they do** (user, 2026-11-20: "Review
  the restart" meant nothing to most users). The card menu's entry reads
  **Restart on omp** *version*… (**Restart on newer omp…** when the
  version is not known); the Mac dock's `r Restart review` reads
  `r Restart older omp`, as the phone's view switch does. Both still open
  the confirm sheet.

## Changes in 0.187.1

- **Back to 0.186.6's plain rows and pills** (user, 2026-11-20, on
  0.187.0: "the aesthetic is worse, some are unpicksble, others revert").
  Design D's native radios and checks go again, with their CSS; the card's
  rows and pills are 0.186.6's, which drew a tapped radio at once on that
  phone. Work on design D stops.

## Changes in 0.187.0

- **Design D is back: a form's answers are native radios and checks**
  (user, 2026-11-20: "tap-feel design D back"). 0.184.0–0.185.7's native
  rows and pills return as 0.185.7 left them (a new key on each drawn
  `checked` change, no hold), now on 0.186.5's fix: the card draws them
  from its own answers, and a change judges "taken" and the move on from
  them too (lib/drawer.luau `answers`), whichever copy of the agent the
  phone's roster holds. A radio pick in omp 19's open field opens the next
  field with no answer. The 0.185.7 probe stays out; the docs no longer
  blame the iPhone's Tern version.

## Changes in 0.186.6

- **The probes go** (user, 2026-11-20, on 0.186.5: the tapped radio
  fills "immediate"). Removes the `simul probe:` lines of 0.186.1,
  0.186.3 and 0.186.4, and 0.186.2's pick in a row's key: that was a
  guess at a phone that keeps a node's old state, and the cause was the
  card drawing omp's picks over its own (0.186.5).

## Changes in 0.186.5

- **A picked row shows its pick** (user, 2026-11-20: on the iPhone the
  2nd and 3rd radios took the highlight but no filled radio). 0.186.4's
  probe: the card's answers held Beta and omp got Beta on Submit, but the
  rows drew omp's own pick (Stable) with `store=true`. The drawer read the
  agent this render held, which did not carry the card's answers. It now
  draws from the card's answers whenever they exist. The probes stay
  until the phone shows it right.

## Changes in 0.186.4

- **Probe: what a form's rows draw** (user, 2026-11-20: Stable's radio
  shows filled before any tap; after a tap no radio does, while the card
  kept its answers). Logs `simul probe: rows drawn` with each row's key
  and tone and the list's selection, whenever they change.

## Changes in 0.186.3

- **Probe: when the card's answers start and go** (user, 2026-11-19, on
  0.186.2: a tapped row still showed the highlight and no filled radio,
  while omp got the pick on Submit). Logs `simul probe: store start` and
  `store dropped` with the reason, to see whether each list drops the
  card's answers and the card draws omp's own picks between taps.

## Changes in 0.186.2

- **A picked row is drawn anew** (user, 2026-11-19: on the iPhone "the
  2nd and 3rd radios were unselectable. highlighted when tapped, but no
  radio", while 0.186.1's probe showed the card's answers took each pick
  and omp got them on Submit). A form row's key now carries its pick, so
  a pick replaces the row instead of patching its tone. A test of a
  guess: 0.185.4–0.185.5 saw that phone keep an input's old state under a
  patch and draw it right under a new key. The probe stays.

## Changes in 0.186.1

- **Probe: what a pick in the ask card does** (user, 2026-11-19, on
  0.185.8: "none of the picks worked"; in a sandbox's phone client the
  same form's picks work). Logs `simul probe:` lines: every event from the
  card as it arrives, what a drawer list's select finds, the drawer and
  answer actions, and what the card's answers made of a pick. The lines
  go once the cause is known.

## Changes in 0.186.0

- **The card counts every ask, and a step never takes the bar** (user,
  2026-11-19: design D of the ask-shape prototype, "yes to 1"). A request
  that waits on your word or your sign-in (decide, tell, sign in) is an
  ask, required or not; a check, a command, a change or a thing to use is
  a step; a wait gets no mark.
  - One ask gets the quick-reply bar, whatever steps stand beside it: yes
    and no, its options, **Pick some…**, **done** for a sign-in (it sends
    "Done, I signed in."), or for an open question the field, whose
    placeholder says what it asks. Before, one step beside a yes-or-no
    question took yes and no off the bar.
  - Two or more asks get the numbers, ← n of N →, the tray and the ask
    button's count; steps are no part of them, and the header's `+N`
    counts the other asks only.
  - A step is a quiet underline with no number; a tap gives **Problem…**
    and, when the agent could do it, **You do it**. "Looks good", "done",
    "later" and a wait's "ok" are gone: they told the agent nothing it
    could use.
  - A turn with steps and no ask shows **keep going**.
  - Every mark, the group chips, the tray and the ask button take their
    group's palette tone, as the header's pill does: in the signal palette
    asks are orange and steps grey, so a question is no longer blue.
  - Why: the card bench (`dev/research/card-bench/`) ran 200 of the user's
    turns through the classifier three times. The group of a request held
    (97 to 98 % the same); `required` did not (kappa 0.50 to 0.62), and he
    answered optional asks almost as often as required ones (43 % and
    55 %). This card was the same in three runs for 72 % of the turns
    (0.185: 51 %), and its bar held his actual reply as one tap in 18 %
    (0.185: 6 %).

## Changes in 0.185.8

- **The card's rows and pills are 0.183.0's again** (user, 2026-11-19:
  "go back to 0.183 rows and pills"). On the iPhone's Tern 0.9.27 the
  native radios and checks of 0.184.0–0.185.7 flipped at the tap, flipped
  back at once, and showed the answer 2–3 s later; the Mac drew each
  answer within 1 ms of the change (0.185.7's probe, now gone), and no
  other tap on the phone was slow. A tap on a row or pill picks through
  its click again, with no flash. A radio pick no longer moves on to the
  next field. Kept: 0.185.4's clipped-pill match.

## Changes in 0.185.7

- **Probe: when a pick's change arrives** (user, 2026-11-19: on the
  iPhone a pick "flashes on/off and takes 2-3s to return"; nothing else
  on the phone is that slow). Logs `simul probe:` lines with `tern.now()`
  for a folded field's pill click (which the same tap sends), the change
  it sends, and the frame drawn after it. The lines go once the cause is
  known.

## Changes in 0.185.6

- **No more 0.6 s hold after a tap in the card** (user, 2026-11-19, on
  0.185.5: quick picks reverted, then came back by themselves). For 0.6 s
  after a change the card drew a field's controls as before the tap, so a
  quick second tap would not flash the first one's state. On the iPhone's
  Tern 0.9.27 that hold drew the old answers back under quick taps. Each
  frame now draws the card's answers (each changed control with a new key,
  as in 0.185.5); two taps within one round trip may show the first one's
  state for that round trip.

## Changes in 0.185.5

- **Quick picks in a row stay drawn on the iPhone** (user, 2026-11-19:
  "any two or more picks in quick succession" revert and stay on the old
  answer until the next tap, on radios, checks and pills; omp still got
  every pick). The iPhone runs Tern 0.9.27. In the Mac's phone client
  (0.9.28) the same taps stayed, so the cause there is not seen. A
  control now gets a new key whenever the `checked` the card draws for it
  changes, so the phone draws it anew from the card's answer, not only by
  a `checked` patch. The 0.6 s hold after a tap stays.

## Changes in 0.185.4

- **A pick in the card no longer reverts when omp clips a pill** (user,
  2026-11-19: "all revert immediately"). omp 19 clips a long option in a
  folded field's pills to its first characters and "…" ("No, every pick
  stayed" shows "No, every pick stay…"). The card's answers compared the
  pill with the option clipped at 80 characters, found another form, and
  refused it: every native pick then drew the old answer again, and the card
  said "Answer this form in its pane". A pill that ends in "…" now matches
  the option it starts. The 0.184.1 diagnostic lines (`native change`,
  `native redraw`) found it and are gone.

## Changes in 0.185.3

- **Long turns keep their start.** For most agents Simul read the
  transcript next to the feed, and each change of the feed started that read
  again from the last 4 MB of the file. A turn longer than that lost what
  only the transcript gives: whole earlier replies, a to-do list or the
  handoffs that the feed's size guard left out. 4 of 19 live turns were
  longer (17, 13, 6 and 6 MB). Now a new feed revision of the same omp goes
  on reading from where the last read stopped, so a Simul that ran since
  the turn began sees all of it. A new omp process or binding still starts
  over.
- **Fewer transcript reads.** A tool call with no full argument (`eval`,
  `wait`, `task`) made Simul read the transcript, because the feed could not
  say whether its size guard had removed that text: 13 of 19 live feeds did
  this. The feed now says so (`tools_full_omitted`), and Simul reads the
  transcript only when the guard cut the tool rows. An omp started before
  0.185.3 sends no marker and keeps the old behaviour until it restarts.
- **The size guard shortens long later replies before it drops them.**
  When the feed is too large, each reply after the turn's first now keeps
  its last 1 500 characters (all that the phrase rules read of it) before
  the guard removes the text. A removed reply kept the classifier from
  judging the turn. Since 0.185.2 sends up to 6 000 characters of each
  reply, text with many non-Latin characters could reach that point.

## Changes in 0.185.2

- **An earlier reply of a turn no longer starts with "…" and half a word.**
  The feed sent only the last 1 500 characters of each later reply, so a
  reply of 2 152 characters showed as "…re-document is code." The card can
  fill in the whole reply from the transcript only when its read reaches
  the start of the turn. This turn was 55 MB of transcript, and the read
  takes the last 4 MB. Now the feed sends up to 6 000 characters of every
  reply, as it already did for the first one, so a normal reply shows whole.
  The classifier still reads only the end of a later reply. A reply that is
  still cut (longer than 6 000 characters, or from an omp that runs the old
  feed until it restarts) now starts at its first whole line, under a note:
  "Its start is in the pane".

## Changes in 0.185.1

- **A long btw answer scrolls on the phone again** on a card with an ask
  button. Since 0.139.1 such a card keeps the context line, the btw answer
  and the ask bubble in one wrapper (`.ar-mk-lift`), and on the phone that
  wrapper grew to the answer's full length: on a 390 × 844 sandbox a long
  answer was 1963 px tall, pushed the quick row and the field out of the
  card, and did not scroll. Now the wrapper takes the room left in the card
  and the answer scrolls in its own box (401 px there, 210 px with the
  bubble open; a finger drag scrolled it). While the bubble opens or closes
  on the phone, the line and the answer now move to their new places at
  once: the overlay motion drew the answer at full length over the card.
  The Mac, which caps the answer at 260 px, is unchanged: element rects of
  open cards (rest, bubble open, closed again, a pick) matched 0.185.0 in
  two sandboxes. To keep the styles under the test's margin, two groups of
  roster rules there now share one nested prefix.
- Not fixed: on a phone on its side the open card is about 260 px high,
  and the btw answer gets almost no room (2 px in the plain layout, under
  the field with an ask button).

## Changes in 0.185.0

- **Code blocks copy and run from icons** (user, 2026-11-19: "code blocks
  in simul cards need first class support - ie, exec and copy by click/tap
  icons (not text labels)"). Tern's Markdown gives a plugin's shell block a
  Run and a Copy, but as text buttons shown on hover only, with Run in the
  plugin pane's own folder (0.185.0 said there was no Run: its probe ran
  where base.css hides Tern's Run; corrected 2026-11-19). Now every closed
  fence in agent text (the open card, its earlier replies, the stream, the
  prompt bubble, a btw answer, a past session's outcome) is its own block
  (lib/code.luau, lib/ui.luau `U.md`) under a head with its language and
  icon buttons that always show: `copy` (the glyph turns into a check) and,
  on a `bash`, `sh`, `shell`, `zsh`, `fish` or `ksh` block of a known folder,
  `play`: the `terminal` action opens a shell tab in the agent's folder and
  types there, with Tern's `cx:run`, the shell's own `cd` to the folder and
  the code as one group that runs only when that `cd` worked
  (`builtin cd -- '<folder>' && {` … `}`, zsh with `-q` so no `chpwd` hook
  moves it; fish `; and begin` … `end`), then Enter (lib/actions.luau
  `act_terminal`, `payload.command`; lib/code.luau `Code.paste`). So a
  startup file that changes folder or redefines `cd` does not move the run,
  and a `read` in the code reads the terminal. Only
  zsh, bash and fish get it (the new pane's program); another shell keeps
  its tab with nothing typed and a toast. The run's glyph breathes and
  takes no tap until the window acks it (up to the record's expiry).
  Wherever Simul cannot be sure how Tern draws a fence (one that never
  closes, one on a list marker's line or deeper than three spaces, one
  closed by a shallower line) it keeps the rest of the text Markdown; a
  fence line four or more spaces deep is code (a here-document), and the
  drawn fence is longer than any run in the code. Each Markdown part starts
  with the text's reference definitions (only lines where Markdown takes
  one, not inside a paragraph or a fence). No icons on a text known to be
  cut (past 64 KiB, the window's cut flag kept with the full text; an
  earlier reply that lost its start; a btw answer that is not complete) or
  on a folded earlier reply or prompt. Each icon's value leads with the
  agent's pane, so a double tap that lands on one still jumps. Ids name
  the code, its language and folder, and each roster keeps its last two
  renders' ids. Code with a tab or another control character, a trailing
  backslash, too long for the outbox as JSON, or of a folder with a
  backslash has copy only. Agent text still never runs from Tern's own Run.
  The styles are 17 bytes under tests/styles.test.sh's margin.

## Changes in 0.184.1

- **The dialog keys' row is a tint only** (user, 2026-11-19: "you changed
  the style - added a left border (antipattern)"). 0.184.0 drew it with a
  2 px accent edge; drawer.css now gives it the row tint alone.
- **Diagnostic for a pick that reverts** (the user: "I tap a toggle and it
  instant switches, then reverts", on the ask that waited from before the
  release; not seen in a sandbox, also not after an omp restore there).
  Each native change in the drawer logs one `simul roster: native change`
  line (what the client sent, and taken, not-taken, stale, no-value,
  no-agent or not-ours), and a control drawn anew logs `native redraw`.
  The lines go once the cause is known.

## Changes in 0.184.0

- **A form's answers check on the phone at the tap** (user, 2026-11-19:
  "after a tap it takes some time before the answer is selected"; of
  design D of branch `prototype/tap-feel`: "C feels much better", "yes
  ship D"). On the iPhone every tap went to the Mac and the pick showed
  one round trip later (Simul's own part: 17 to 62 ms; the round trip to
  the iPhone added 5 to 117 ms of Wi-Fi). The open card's form options
  (lib/v_drawer.luau `form_options`) and a folded field's pills
  (`card_fold`) are now `tern.ui.el` radios and checks in rows and pills
  that are their labels: the phone checks one itself, a radio unchecking
  the rest of its field, and tints the row or pill while the finger is
  down. Their `change` goes to the card's answers as a tap on omp's row
  did (lib/drawer.luau `change`). For 0.6 s after a change the field's
  controls draw what they drew before (`native_checked`), so Tern sends no
  patch and a quick second tap keeps its own state; then the card draws
  its answers. Rows and pills take Tern's look for omp's (drawer.css,
  askcard.css); a pill's no-op click (`drawer-none`) keeps the tap from
  the fold behind it.
- **A radio pick moves on.** In omp 19's card a radio pick in the open
  field folds it and opens the next field with no answer, after it, else
  before it; with every field answered it stays open, by Submit. Checks,
  Other… and pills stay where they are. omp's own card moves on only on ⏎.
- Other… still takes one round trip (its row keeps the field that raises
  the iPhone keyboard), and the dialog keys' row now shows with an accent
  edge. Details and what was proven: `docs/reference/limits.md`.

## Changes in 0.183.0

- **Project appearance:** The project mark and the title pencil open one editor. Give the project a display name and choose an initial, an icon, or a PNG file. The initial and icon share one colour. PNG files keep their own colours. Save applies the name and mark to Projects and New Agent without changing any folder or session.

## Changes in 0.182.1

- **A tap on Other picks it** (user, 2026-11-19: "selecting Other makes
  the input field active, but the radio doesn't enable"). In the open
  card's form, Other's radio or check showed picked only once its text was
  sent, while the field was already open for typing. The tap now picks it
  in the card's answers at once: a radio's pick leaves it
  (`FormAnswers.apply` `other = true`, the pick kept in `held`). If the
  field closes blank (esc, or an empty send), the earlier pick comes back;
  typed text keeps Other. The card shows the pick from the read field
  `other_on` (lib/ask.luau), also for omp's own Other picked with no text.
  Seen in a sandbox (Tern 0.9.28, a real haiku omp 19.0.0): the tap filled
  Other's radio and opened its field, esc put Stable back, `canary` and ⏎
  kept `Other: canary`; in the phone client the tap did the same and raised
  the keyboard.

## Changes in 0.182.0

- **Layer providers: your own facts on the project cards, with no fork**
  (user, 2026-11-19: rumen "is my project with no other users yet", so it
  must leave Simul before Simul is published; "A and C in one release. move
  the forge fallback into the rumen provider"). A provider is a program in
  `~/.config/simul/layers` (or `$XDG_CONFIG_HOME/simul/layers`). Simul
  writes the card folders to its stdin as JSON, and it answers up to four
  short facts per folder, with a tone each. Each provider gets a chip in the
  projects view's bar after **git**, and its facts sit on the line under the
  header, before the forge counts. A provider that answers `forge` fills the
  forge chip for the folders Simul's own forge read did not answer. The
  contract is `docs/reference/layer-providers.md` (`simul_layer: 1`), with
  an example that counts TODO lines.
- **The rumen chip and rumen's forge fallback leave Simul.** `tools/layers.sh`
  no longer runs `rumen`; its arguments are `GIT FORGE REPOS ROOTS DIR...`
  and `have` answers only `forge`. The same counts now come from Rumen
  0.15.0's `tools/simul-layer.sh`, linked as `~/.config/simul/layers/rumen`.
  The provider's id is `rumen`, so a roster that had the rumen chip on keeps
  it on. The fixture's provider is a made-up issue tracker (`tracker`;
  `SIMUL_FIXTURE_HAVE` now lists `tracker,forge`).
- **How Simul runs a provider** (`host.luau` `Providers`). The host half
  lists the folder every 30 s. It describes a new provider at once (a call
  with no folders: the chip's label, icon, title and `every`), again every
  10 minutes, and every 30 s while the describe fails. While the chip is on,
  it runs the provider for the card folders at once on a chip or folder
  change, then every `every` seconds (30 to 3600, default 180). One call per
  provider at a time, 30 s timeout, at most 8 providers, answers up to
  1 MiB. A failed describe removes the chip; a failed run keeps the last
  facts. `Layers.provider_take` checks every answer: text is cut to its
  bounds, unknown tones and relative folders drop. The CSS gives the tones
  `is-bad`, `is-warn`, `is-accent` and `is-strong`, which replace the rumen
  classes `is-p0` and `is-open`.

## Changes in 0.181.0

- **An ask that omp ran again after a restart answers in the card**
  (user, 2026-11-19, a phone screenshot of a form whose taps said
  `Answer this form in its pane`). When the omp process exits while an ask
  waits (here a `sighup` at 03:42), omp writes the call's result as `Ask
  input was cancelled`, and on restore it runs the same call again (a
  `tool_execution_start` with the same call id). The transcript reader did
  not pass that entry on, so the card took the cancelled result as the
  end: it held no `ask` form for the call, and every tap on the form was
  refused. The reader now passes an ask call's start as a stub
  (`tool_start`), and lib/transcript.luau keeps the last call's form and
  dialog after its result: the same call run again waits with them once
  more. Checked on the session from the screenshot: its form reads again.
- **The refusal sits in the card.** A tap the card cannot take now draws
  `Answer this form in its pane` with the failure glyph above the ask's
  buttons (`ui.form_refused`, lib/v_drawer.luau), as a send's failure sits
  above its field since 0.175.0; the dock says it only for a card that is
  not on screen. Seen in a sandbox (Tern 0.9.28, a real haiku omp 19.0.0
  with no session file, so no form to start from) at 1280 × 860 and in the
  phone client at 390 × 844.

## Changes in 0.180.0

- **More cards keep your place: the limit is 32 KB of text, not five cards**
  (user, 2026-11-19: "should i do >5? is a cap necessary?", then "build
  it" for a text limit). 0.178.0 kept the boxes of the last five cards you
  opened of any kind (`ui.recent`): working cards and dialogs used places
  they cannot keep, and one pass down an idle lane of 12 cards lost the
  first places. Now `lib/scroll_memory.luau` keeps its own order of the
  cards you left (`left`, set in `M.begin` when a card closes) and keeps the
  newest places while their text (the replies, the earlier replies and the
  prompt, or the answers that the bubble shows in its place, and the
  earlier turn's requests that a needs-you card lists) totals at most 32 KB
  (`M.BUDGET`), and the newest one whatever its size. Only the cards
  the lanes draw take part: a card that a search hides or that waits in its
  close's undo time does not. A short reply keeps its box too, though it
  still opens at its end: its lines can change within one turn (the marks of
  a classifier result that comes after you left, or of the setting), and a
  reply that turns long has no peek, so only its kept box brings it back.
  Short boxes are small and count toward the 32 KB. `render_main` notes
  `ui.recent` after the cards again, as before 0.178.0.
- **Why a text limit.** Tern holds each kept box in the window as hidden
  elements: `ctl tree` leaves them out, but `ctl stats` counts them. In a
  fixture sandbox with no limit, 11 kept replies of about 2 KB took the
  window from 1,771 to 4,702 elements. Each render also builds every kept
  box again: in the tests' UI, 30 kept boxes took 2.65 ms with 2.8 KB
  replies and 21.3 ms with 64 KB replies (1.43 ms with none). The user's live
  roster had 15 cards that can keep a place, 11 of them with replies of 800
  characters or more, about 27 KB in all.
- **Checks.** Fixture sandboxes (Tern 0.9.27, 1280 × 860): LEDGER scrolled
  240 px came back at the same place after `j` `k`. A walk past 11 of the
  idle lane's short replies and back added 311 elements (1,673 to 1,984),
  and a short reply still opened at its end. With the idle replies at
  about 4–5 KB (a fixture copy for this check), the first idle card kept its
  place after 6 other cards and opened at its top after 11, when the newer
  places held 32 KB; the window then had 6,372 elements against 1,987
  before the walk. `tests/scroll_memory.test.luau` covers the order, the
  limit, the newest place over 32 KB, prompts, answers and earlier requests
  in the count, a search and a close's undo time, and a short reply's box.
  Three review rounds of the branch against 0.178.0 and 0.179.0 found the
  search and undo cases, the answers and the earlier requests in the count,
  and two ways a short reply turns long in one turn (a first build dropped
  short boxes); the rules above answer them.
  `tests/areas_write.test.sh` fails on main too (its two-writer race: both
  writers wrote); this change does not touch it.

## Changes in 0.179.0

- **A folded question shows its note** (user, 2026-11-19: "yes build the
  folded note feature"). omp 19's card ends a folded choice's pills with
  the note on its first picked option (`omp.ask.fold.note`: "✎ " dim, the
  note em, one line). Simul's card drew no note there, so a note added in
  the card, or in omp's own card, vanished once its question folded. Now
  lib/v_drawer.luau `card_fold` ends the pills the same way: the card's own
  note on the first picked option that has one, else the note omp's folded
  field shows (lib/ask.luau `read_card` reads it as the field's
  `fold_note`, since omp's note names no option; lib/form_answers.luau
  keeps it from the pane while the card's answers stand in). askcard.css
  carries Tern 0.9.28's rule for the role for the iPhone's older Tern.
  Proven in a sandbox (Tern 0.9.28, a real haiku omp 19.0.0) at 1280 ×
  860 dark and light, 760 × 900, and 390 × 844 and 874 × 402 in the phone
  client; limits in `docs/reference/limits.md`.

## Changes in 0.178.0

- **A long reply you come back to opens where you left it** (user,
  2026-11-18: "build A with the prototype bar, 5 cards, new reply opens as
  today"; 2026-11-19, after design A of branch `prototype/scroll-memory`:
  "build it"). Until now a needs-you or idle card opened at the end of a
  short response (the peek, 0.104.0) or at the top of a long one, however
  far you had read. Tern keeps a scroller's offset only while its node stays
  in the view, and a plugin can neither read nor set one (Tern 0.9.27 probe,
  2026-11-18). So `lib/scroll_memory.luau` keeps the text box of the five
  cards you left most recently (`ui.recent` after the open card), in the
  agents view: needs-you and idle cards of omp agents, once the box showed a
  reply whose prompt the transcript dates (`stream.started`). `Card.member`
  draws each kept box with `hidden = true` at the open card's path
  (`…a<pane>.body.inner`), from the reply you last read, and Tern keeps its
  offset, one per client window. A short reply still opens at its end (the
  peek runs as before), so only a long reply comes back to a place. Working
  cards (they follow their stream), dialogs, crews (a crew's root too) and
  parked agents keep none. A new turn drops the box: a new `since`, lane or
  list text, or, back on the card, a new prompt or any change in its replies
  (a continuation can repeat the last text, with the reply before it now
  above). A kept box that the open card's box takes over without its place
  (another turn in the same render, no reply yet, an agent that now works)
  starts as a new box would: the peek, else `scroll … start`, and a working
  stream `scroll … end`, where it follows the turn again. A card that closes
  while its box's scroll (the peek or this) still waits for its frame keeps
  no box. The open cards draw their text with the kept boxes' `needs_text`
  and `idle_text`, and `ui.recent` is now noted before the cards draw. Seven
  review rounds of the branch against main found seventeen ways it opened a
  card worse than before. Most came from skipping a short reply's peek (a
  client with no offset for the box, such as a relaunched app or the phone,
  then showed it at its top) or from showing the kept text while a read was
  on its way (marks whose taps found no text), so 0.178.0 does neither; the
  rules above cover the rest.
- **Checks.** In fixture sandboxes (Tern 0.9.27): at 1280 × 860, LEDGER
  scrolled 240 px came back at the same place after `j` `k` and after five
  other cards across the three lanes, and opened at its top after more than
  five; at 390 × 844 a 200 px place came back after `j` `k`. A short reply
  under a 14-paragraph prompt (a fixture edit for this check only), scrolled
  120 px up from its peek, opened at its end again, as in 0.177.1. With four
  kept boxes, the cards' rects (16 at 1280 × 860, 12 at 390 × 844) and the
  pixels matched 0.177.1. With four kept 30 KB replies `Lanes.render` took
  2.2 ms against 1.0 ms (Luau, tests' fake UI). `tests/scroll_memory.test.luau`
  covers the rules; not seen in a sandbox: a physical iPhone, a new turn
  that reaches the reopen, a crew's root and a working takeover.

## Changes in 0.177.3

- **The ask is an inset card** (user, 2026-11-19, of 0.177.2's band: "I
  think it may even be worse"; then, of five sketches: "deploy B. if it
  needs tuning we'll revert to A on small screens"). omp's frame (12 px
  radius, 1 px ring, its tint) is back, 12 px in from the agent card's
  sides, as the message bubbles are, so its corners no longer meet the
  card's edges. Seen in a sandbox at 1280 × 860 and in the phone client at
  390 × 844.

## Changes in 0.177.2

- **The ask is a band of the agent's card, not a box in it** (user,
  2026-11-19: "the ask border sort of has round edges, but the sides are
  converging on the sides of the agent card … I'll take your advice").
  omp's card frame (12 px radius, 1 px ring) ran to the card's own sides,
  so its rounded corners met straight edges. askcard.css drops the radius
  and the ring: the ask keeps omp's tint, a hairline above it, and the one
  above its buttons. Seen in a sandbox at 1280 × 860 and in the phone
  client at 390 × 844.

## Changes in 0.177.1

- **omp 19's ask card looks the same on the iPhone** (user, 2026-11-19:
  "looks ok on mac, but issues on ios"). The iPhone app runs an older Tern
  (tern-remote.log: `client=7 ours=8`), whose stylesheet has none of omp
  19's card roles: the card in the open card drew there with no frame or
  padding, text against the card's edges, and bare folds and pills. The new
  askcard.css carries Tern 0.9.27's own rules for those roles (from its
  built-in stylesheet, flattened and kept to `.ar-dw`), its phone pill
  sizes included; on the Mac they repeat what Tern sets.
- **The open field sits flat in the ask's frame** (user, 2026-11-19: "an
  odd effect where the responses are nested within the outer `ask`"). omp
  raises its open field as a panel inside its card; in the agent's card
  that made three frames. askcard.css draws the group with no panel, its
  rows to the frame's padding, as 18.22's drawer drew its fields. Seen in a
  sandbox at 1280 × 860 and in the phone client at 390 × 844 (both run the
  Mac's Tern, so the iPhone app's own look is not proven).

## Changes in 0.177.0

- **omp 19's ask card in the open card** (user, 2026-11-19: "are you
  saying I can't get the draw UI for ask that i had before in simul?").
  0.174.0 answered omp 19's forms with the card's own rows; now the open
  card draws omp's card again, as 0.153.0 drew omp 18.22's drawer. The
  window publishes the card's nodes (`dialog.tree`), and lib/v_drawer.luau
  `card_node` draws omp's head, intro and groups in omp's roles from the
  card's answers: one field open, with its options or the card's own field,
  the rest folded with their pills or text. The open field is the card's
  own (`PaneState.open`): a tap on a folded field opens it there
  (`drawer-open`), a pill picks or checks without opening it
  (`drawer-pick`), and nothing goes to omp before Submit, as before. The
  `ask` call's form gives every option, checkbox and Other, legends,
  labels, required marks and textareas, since omp's folded fields do not
  show them. Note shows only for a choice. A one-line field keeps one
  line's height (drawer.css). Proven with a real omp 19.0.0 in a sandbox;
  see `docs/reference/limits.md`.

## Changes in 0.176.0

- **Cache clock:** Simul starts the clock at the send time of a confirmed omp 19
  cache hit or write. A miss without a write marks the cache cold. Switching
  branches or clearing a session does not transfer warmth to a different prompt.
- **Background handoff:** `/handoff` and `/compact handoff` run during the
  current turn and keep the pane's draft. Other compaction modes still wait.
  The card reports an unconfirmed handoff if it cannot identify the result.
- **Side questions:** On omp cards, `?question` uses `/btw` without asking how
  to queue it. A native question note confirms delivery. A refusal keeps the
  draft. Other agents, dialog answers and literal reply options keep the `?`.
- **Named tangents:** `/tan` workers keep their names in live and historical
  rows. An ordinary task with a similar filename stays an ordinary task.
- **Model labels:** A session-only model pick shows the model name, even if
  it matches a configured role. Restoring the primary model restores its role
  label without changing how Ctrl+P cycles.
- **Project cleanup:** Simul lists ovnfs and other backend-owned leftovers
  without a Remove button. It rechecks ownership before removing a Git clone.

Restart existing omp sessions when convenient to load the updated feed extension.

## Changes in 0.175.0

- **Every line about a send sits above its field, and says it once**
  (user, 2026-11-19: some errors landed under the composer, some both above
  and below it). The reply field's own outcome (`state_node`: a failure with
  its x-circle, `Delivery not confirmed`, a slash command's detail, a held
  send's mode) and the resend warning moved from under the field into the
  stack above it, after the queue's rows (`outcome_rows` in
  `lib/v_card.luau`). A send that failed before omp held it and one that
  failed after now say so in the same place. Under the field there is only
  **How should omp take it?** while you pick. A dialog's own text field
  draws its outcome above the field too, in the failure style (it was a
  plain grey line under the **Answer** button), and the new-agent form's
  `Could not start: …` sits above its message field.
- **Send gates say it on the field, not in the dock.** The code gate (`!…`,
  `$ …`), the resend gate and the gate after `Delivery not confirmed` arm
  through `Reply.arm` (`draft.armed`, not saved; an edit or omp's new guess
  drops it), and the card on screen says it nearest the field, after the
  last send's state: `This runs as a shell command: send again to run it`,
  `Same as the last send: send again to confirm` (in place of `You sent this
  text before`), `May have arrived: send again to confirm`. A quick action's
  gate names its text. A card that is not on screen keeps the dock notice.
- **One message per failure.** No `Not answered: …` notice when the open
  card on screen already shows the refusal (omp's errors on a form's fields,
  marked by the window as `Ack.inline`; or the line above your own answer's
  field). A take-back omp refused says `Not taken back: …` in its queue row
  (`Flight.refusal`) instead of the dock, and no longer also `Not done: …`.
  A failed agent start says why on the form only: the window no longer
  toasts it, and the roster toasts only when the form is no longer open for
  that start, or the window when the roster dropped the record while
  `git init` ran. The `Not started: …` notice is gone.
- Checked: the tests (`tests/view_agents.test.luau`,
  `tests/reply.test.luau`, `tests/actions.test.luau` cover the stack, the
  gates and the start toasts), and a fixture sandbox at 1280 × 860 and on
  the phone shell at 390 × 844: an idle card's `Not delivered: …` line above
  its field, the code gate's line above the field with no dock notice, an
  edit dropping it, and a failed start's line above the new-agent field with
  no toast. Not seen in a sandbox: the recall refusal and the form refusal
  (the fixture never refuses them; tests and review only). A `/btw` failure
  shows once: omp marks it on its BTW record (the card's btw box) and writes
  no error notice for a failed answer (omp's `btw-controller.ts`, read, not
  run), so the field adds no second line.

## Changes in 0.174.2

Three motion fixes from the same audit as 0.174.1 (user, 2026-11-19).

- **Reduced motion keeps a working spinner a star.** The roster's
  reduced-motion rule (base.css) stops every animation, and Tern's starburst
  then shows its frame 1, a dot: Simul's "nothing to say". The rule now holds
  frame 3, `✳`, on every starburst in the roster (`.sf-spin.starburst
  .strip`, `translateY(-20%)`). The lane toggle's own copy of that rule
  (top.css) is gone. Seen in a fixture sandbox with the rule's body applied
  without its media query: the working card's lamp is `✳`, and a dot without
  the new line.
- **Reduced motion hides the Undo countdown.** Held still, the drain under
  the Undo pill stayed full and the ring's dial stayed half drawn for the
  whole window, as if no time had passed. Under reduced motion `.ar-un-drain`
  and the dial's parts are hidden; the pill, the ring and Undo stay. Not seen
  in a sandbox: the fixture's close drew no Undo.
- **One entry motion for the new-agent form.** The form's node carries both
  `ar-new-panel` and `ar-naf-panel`, and new-agent.css `ar-naf-up` and
  `ar-naf-down` always won over sheets.css `ar-new-in` and `ar-new-out`,
  which never played. The dead pair and its reduced-motion rule are gone;
  `C.TIME.leave_ms` (200) now names `ar-naf-down` (180 ms), which it outlasts.

## Changes in 0.174.1

- **Only a send rises; every other wait glyph fades in place** (user,
  2026-11-19, after a scout found more waits that bounced like 0.173.1's
  clock). A rise (`ar-send-wait`) says "on its way", so only `send` keeps
  it; the rest fade with `ar-held-wait`. `U.wait_glyph` adds `is-held` to
  any glyph but `send`: a `stop` while the turn stops before the send, and
  the cold path's `revert` and `shrink` while the context changes. The
  field's send button adds it for `stop` as well as `clock`. A quick reply
  omp holds (the clock in its chip) gets `is-flying is-held`
  (lib/v_quick.luau). The pencil that takes a held message back
  (`.ar-qbtn.is-flying`) fades too, as its comment always said: the text
  comes back to the field, not away. Reduced motion holds them still as
  before. Tests pass; the fade was not seen in a sandbox (a background
  window draws no animation), and the fixture never showed a quick chip in
  its queued state.

## Changes in 0.174.0

- **The card answers omp 19's ask forms** (user, 2026-11-19: "why am i
  getting 'answer in its pane'?"). omp 19.0.0 no longer draws an ask in the
  dock (`omp.editor.ask` is gone): it draws one card in the transcript, every
  field folded but one, with pills for a folded choice. The window found no
  dialog, so the card showed `Answer in its pane` and no question. Now
  `read_dialog` (window.luau) falls back to `Ask.read_card`, which finds the
  card as the last node of the pane's `main` region and reads it alone;
  `read_card` (lib/ask.luau) gives every field in order (`live.all`), and
  `FormAnswers.start` keeps them in one tab. At Submit, `Ask.converge`
  picks through a folded field's pills and opens a field only for what
  pills cannot show (Other's text, a note, a text field, an option past
  the pills); a field it has opened once needs only its pills after that
  (`progress.settled`). A folded checkbox field takes its kind from the
  `ask` call (`FormAnswers.kinds`). omp before 19 reads as before. Probed
  in a sandbox with real omp 19.0.0 (`tests/samples/cards.luau`); see
  `docs/reference/limits.md`.

## Changes in 0.173.1

- **A held send's clock fades in place** (user, 2026-11-19: "steer
  messages in simul show a bouncing clock", then chose a gentle fade). The
  `clock` of a steer or follow-up that omp holds no longer rises and falls
  with `ar-send-wait`: `U.wait_glyph("clock", …)` adds `is-held`, and so
  does the field's send button when it shows the clock, and cards.css runs
  `ar-held-wait` on them (opacity 1 to 0.4 and back, 1.6 s, no movement).
  Glyphs on their way (`send`, `stop`) keep the rise. Reduced motion holds
  both at 0.45 as before. Seen in a fixture sandbox (`lean`, a steer to the
  working agent): the queued row's glyph has `ar-wait is-held`. The fade
  itself was not seen: a background sandbox window draws no animation (its
  spinner was still too).

## Changes in 0.173.0

- **Two banner settings: Simul's own and Tern's** (user, 2026-11-19:
  "separate to two toggles, one for simul and one for tern, because i can
  also imagine a no banner at all case (zen-like mode, using simul card nav
  and rail pulses to act)"). Settings › General has **Simul's arrival
  banner** (`arrival_banner`, on) and **Tern's agent banners on Simul**
  (`tern_banners`: Hide, the default; When Simul's can't; Show). They
  replace 0.172.0's `banner_hide`: a saved `false` reads as Show, so nobody's
  banners change. Off, Simul's arrival banner is not drawn
  (`lib/arrival.luau` queues none), and the card's sheen, badge and rail
  pulse stay. **When Simul's can't** gives one banner per arrival: the root
  class `is-tern-quiet` (which base.css needs to hide Tern's banners) is set
  only while Simul's banner can show (`looking_of` in `lib/arrival.luau`: agents view,
  needs-you lane, no reply, sheet, search or page; its banner on); a card
  that lands while it cannot is marked spent, so Simul does not add its own
  banner after Tern's; and a roster that is not the focused pane draws no
  banner of its own (`is-tern-fallback`; arrival.css hides `.ar-ld-ban`,
  `.ar-ld-hit` and `.ar-ld-foot` there, and its header split rules now apply
  only outside fallback or in the focused pane, through `:where()` so their
  weight is as before). Both banners' timers run while hidden, so a focus
  change inside one can still show the rest of it. No focus state leaves the
  block: the CSS reads Tern's `.tn-pane.on`, per client. Proven in a fixture
  sandbox on Tern 0.9.27 with OSC 7501 stubs and the `landing` scenario: Hide
  hid a done banner on the roster; with When Simul's can't, a done banner
  hid with the needs-you lane in view and showed on the idle lane, with
  Simul's banner off and from the split's other pane; with Simul's banner
  off the landing drew no banner but 12 lit cards; in a split with the
  roster not focused, When Simul's can't drew no Simul banner and its split
  header kept its full width (title at x 77 against 193 when focused), while
  Show drew it there; Hide kept the split header (title at x 193). The phone
  shell keeps the roster in a `.tn-pane.on`. Tests: `tests/arrival.test.luau`
  (no banner when off, root classes, no late Simul banner after typing in
  fallback), `tests/simul.test.luau` (defaults and the `banner_hide` read).

## Changes in 0.172.0

- **Simul hides all of Tern's agent banners while you are on it, with a
  switch** (user, 2026-11-19: "extend it to also hide the other agent
  notification types, and add a switch in settings. on (hides in Simul) by
  default"). Besides "Finished" (0.171.0), the "Failed" banner and the
  banner of an agent that waits on you (its question) no longer show while
  the roster is the focused pane of the tab shown. A bell, and a shell
  command that fails out of sight (its banner reads `exit N · folder` in
  `.tn-bn-b.mono`; an agent's line is plain `.tn-bn-b`), still show. The new
  setting **Hide Tern's agent banners in Simul** (`banner_hide`, settings ›
  General, on by default) gives the root the class `is-bannerless`, which
  the rule in `base.css` now requires. Proven in a fixture sandbox on Tern
  0.9.27 with stubs that send omp's OSC 7501: on the roster with the switch
  on, done, error and blocked banners hidden and a `bash -c 'sleep 3; exit
  3'` banner shown; from a shell tab, done and failed shown; the switch
  flipped off from the settings sheet (⏎ on its row) dropped
  `is-bannerless` and done and blocked banners showed on the roster; flipped
  back on, a failed one hid again. `tests/menus.test.luau` covers the new
  switch through the existing settings checks.

## Changes in 0.171.0

- **No "Finished" banner from Tern while you are on Simul** (user,
  2026-11-18: "find a way to surpress or disable tern's agent completion
  notifications while the user is on Simul (or always)"). While the roster
  is the focused pane of the tab shown, Tern's in-app "Finished" banner
  (top right) does not show; the roster already shows the turn. Tern 0.9.27
  has no setting for these banners (Settings › Agents › Notifications covers
  only the system notifications while Tern is in the background, and
  `turn finished` is off by default) and no plugin call, so one rule in
  `base.css` hides `#banners .tn-bn` with a `done` kind while
  `.tn-pane.on:not(.off)` holds the roster (a tab not shown keeps its panes
  in the page as `.tn-pane.off`, so the roster's presence alone matches from
  every tab). The inbox entry, the check on the tab and the ring stay; a
  failed turn, an agent waiting on you and a bell keep their banners. Limit:
  the banner's timer (about 8 s) runs while it is hidden, so leaving the
  roster before it ends shows the rest of it (`docs/reference/limits.md`).
  Proven in a fixture sandbox on Tern 0.9.27 with a stub program that sends
  omp's OSC 7501 `working` then `done`: hidden with the roster focused (tabs
  horizontal and vertical, and in a split); shown from a shell tab, from the
  split's other pane and from another session; `blocked` and `error`
  banners shown on the roster; the hidden banner's entry in the inbox.

## Changes in 0.170.1

- **Fix: Simul on the iPhone no longer shrinks the Mac's open card**
  (user, 2026-11-18: "when I use simul on mobile, I see the active card
  on the Mac resize to half it's height. when i switch cards on Mac it
  restores full height"). One view serves every client of the roster's
  pane, and Tern gives the pane the size of the client that holds it.
  While the iPhone held it, the roster built its pane classes
  (`pw-1100 pw-900`, since 0.101.2) from the phone's 46 columns, so the
  Mac drew the 1100 px two stacks: the open card lost the carousel's fill
  and took a capped height, until a Mac key took the pane back. Since
  0.170.0 the lanes also glided into that layout, so the flip showed as a
  shrink. The Mac's layout (the pane classes, the lanes' columns and
  their reading hold) now follows the last size that is not a phone's
  (`Contracts.note_size`, `Contracts.desk`; under 65 columns or 25 rows
  is a phone, the Return key's guess); the Return key, the narrow row,
  the menus and the drawers keep the size of the client in hand. The
  phone loses nothing: its window is its pane, so its own `@media` blocks
  hold the same rules. Limit: a Mac pane under 65 columns (about 500 px)
  or 25 rows keeps the layout of the last larger one
  (`docs/reference/limits.md`). In a fixture sandbox the root classes
  were none at 1280 × 860, none at the phone's 402 × 874 and 874 × 402
  (0.170.0: `pw-1100 pw-900`), none at 1280 × 860 again and
  `pw-1100 pw-900` at a split's 835 × 900. `tests/row.test.luau` checks
  the sizes. `tools/layout-diff.sh` against 0.170.0: on the 69 screens
  both records reached, the phone sizes' roots lost `pw-1100 pw-900` (51
  nodes) and one scroll view took Tern's `up` class; no node moved or
  changed size, and the Mac sizes did not change. Today the tool stops
  before its end at 760 × 900 with 0.169.0 too (a crew, a typed reply or
  the own answer did not appear in time), so the compare covers the 69
  screens both records reached.
- **A resize draws without the lanes' transition.** A new pane size (a
  window resize, or the iPhone taking the pane) is a new shape of the
  lanes, as a lane that comes or goes is (0.170.0): the lanes take their
  new widths at once, and in 0.170.0 every card then glided for 220 ms
  from its old place across them. `tests/carousel.test.luau` checks the
  render after a resize and the one after it.

## Changes in 0.170.0

- **A card that changes lane glides there in 220 ms, on Tern 0.9.27's
  layout transitions** (the user chose design B of three in the motion
  review, 2026-11-18: "go ahead and build B"). The lanes container
  carries `transition = "layout"` and each agent card a stable
  `motionKey` (`"agent:" .. pane`), so Tern moves the card across the
  lane scrollers itself, and the cards round it to their new places.
  Every card glides, open or closed; the old glide moved the open card
  alone. Tern skips the motion under reduced motion and fades a dropped
  card itself. The roster still reveals the moved open card (first, when
  its old lane's next card opens; then that card in its place), and its
  needs-you banners still show, without a second arrival tint. A close
  still takes the card out of its lane at once, with Undo in the row; Tern
  now fades it, and the cards round it glide up (a close of the open card
  hands on with a roll instead).
- **The hand glide is gone:** `lib/glide.luau` (the ghost, four timings
  from 320 ms to 2.8 s, and a timer that drew the roster again after the
  ghost left), `glide.css` (direction rules for each layout, and their
  pane copies) and `tests/glide.test.luau`. The styles Tern loads drop
  from 253,805 to 245,009 bytes (`css-strip --size`; raw 327,968 to
  318,201). 0.169.0 was 147 bytes under the 248 KiB margin of
  `tests/styles.test.sh`; 0.170.0 is 8,943 bytes under it.
- **One motion per card: three kinds of render draw without the
  transition.** (1) A carousel step: the roll moves the cards alone. In the
  review, under both, a card moved two ways at two speeds ("very janky");
  under the glide alone, the next card "moves into place then shrinks
  abruptly": the glide moves a card's box, but its level's scale
  (`carousel.css`) is no part of the glide, so the scale snapped in when
  the glide ended. (2) A card's own entrance or exit by `cards.css`
  keyframes: the fold of a sent, dismissed or closed card while it waits
  for the ack or the list, a started agent's 320 ms drop-in
  (`ctx.dropping`, `Fx.DROP_MS`), and the accent of a card that came into
  needs you and left it again. (3) A new shape of the lanes (a lane comes
  or goes, or the all-clear panel): the lanes and their cards take their
  new places at once, as in 0.169.0, because cards gliding from their old
  places would cross the new lanes. Two review rounds of the branch
  against 0.167.0 (its base then) found (2), (3), the reveal order above
  and the drop-in's window. The transition belongs to the whole
  container, so during these moments every lane move jumps;
  `docs/reference/limits.md` lists them. `tests/carousel.test.luau` checks
  each kind and the render after it. `docs/guide/motion.md` (Lane moves)
  says so; the stills `lane-move-before.png` and `lane-move-after.png`
  replace `glide-*.png`.
- **Checks.** `tools/layout-diff.sh` of the branch against 0.167.0 (its
  base then): of 70 screens, 55 differ only by Tern's `sf-transition`
  class on the lanes container and 15 (projects, a project page, new
  agent) not at all; no node moved or changed size. In a fixture sandbox,
  `ctl tree` showed the transition off while a replied card folded out and
  on again in the render that moved its agent to working. Not checked: the
  iPhone and a real agent.

## Changes in 0.169.0

- **Fix: a tap on a settings switch changes the setting again** (user,
  2026-11-18: "fix the glitchy switch in settings"). Since 0.129.0 each
  switch sat in an unkeyed wrapper, and Tern names an unkeyed node by its
  place in an event's id, so the switch's change came as
  `….row-<i>.r.0.sw`. `Sheets.parse_switch` did not read that id: a tap or
  click on the switch only flipped Tern's own drawing of it, and the
  setting stayed as it was (the row's text and ⏎ still worked). The wrapper
  is keyed now (`….row-<i>.r.t.sw`), and the view tests build an event's id
  as Tern does (`Fake.event_id`: each node's key, or else its place among
  its parent's children), so they fail on that wrapper. Checked in a Tern
  0.9.27 sandbox: three clicks on the Sound switch at 1280 × 860 and four
  touch taps on the top-bar switch in the phone client each changed the
  stored setting once, and the drawn switch followed; two taps on the row's
  text did the same.
- **Tern's top bar on the phone is hidden by default** (user, 2026-11-18:
  "works! make it default"). The user's iPhone applied 0.168.0's rule, so the
  phone's 2026-11-11 `:has()` miss was the older iPhone app. A value already
  stored stays as it is. `tools/shots.sh bar` shoots the default.

## Changes in 0.168.0

- **Hide Tern's top bar on the phone** (user, 2026-11-18: "can it be
  configurable in settings, so i can switch on/off", then "deploy the
  top-bar hide (configurable)"). A new switch in settings › General, after
  Thumb and off by default: with it on, Tern's phone app shows Simul's tab
  without its 52 px top bar (☰, the tab's title, Inbox, ⋯, ＋), and the
  roster takes that room. Every other tab keeps the bar, a swipe from the
  left edge still opens Tern's menu, and the Mac is unchanged. The value is
  `bar_hide` in `tern.kv` `settings`; the roster's root carries
  `is-barless`, and `base.css` hides Tern's `#tn-ph-top` and moves its
  `#panel` up while a shown tab holds that roster (`:has()`, Tern 0.9.14).
  Checked in a Tern 0.9.27 sandbox (phone client at 390 × 874 and
  390 × 844, fixture roster): the switch took the bar away and brought it
  back, the roster's top went from y 62 to 10, a new tab kept the bar, and
  the Mac shell kept its tab bar. Not checked on the physical iPhone yet:
  force-quit Tern on the phone after the release so it loads the new CSS.
  `tools/shots.sh bar` takes the new shots (`settings-bar-hide`,
  `bar-hidden-phone-dark`).

## Changes in 0.167.0

- **The classifier's calls carry a prompt-cache key** (user, 2026-11-18:
  "ok add the prompt_cache_key to classify.sh and measure the hit rate
  across real turns"). `tools/classify.sh` adds
  `prompt_cache_key: "simul-classifier"` to every body, so a provider that
  routes its cache by key (openai-codex through `omp auth-gateway stdio`)
  can read the instructions at the head of each prompt from cache. Without
  a key codex read nothing from cache, even for a repeated 10,757-token
  body. Replayed at their real times on gpt-6.1-terra, four 2-hour windows
  of real turns from the last 7 days had 18 hits in 102 calls: 17 of 51 in
  the busiest window, 1 of 23, 0 of 17 and 0 of 11 in the others. A hit
  read the instructions (median 1,152 tokens); no call hit after a gap of
  5 minutes or more. 12.7 % of the prompt tokens came from cache, which cut
  the calls' cost by 9.9 %. On GLM 5.3 (the default `@smol`, via mistral)
  the key makes no difference: its cache works by prefix without one. A
  repeated 2,744-token body read 1,216 tokens from cache on its first call
  without a key (the live classifier had warmed the instructions), and 4 of
  6 different turns sent back to back read the same 1,216.
  The study, and why a branch of the session's warm context costs more than
  this call: `dev/research/classifier-branch` on the branch
  `research/classifier-branch`.

## Changes in 0.166.1

- **Fix: the idle rail has its gap between tiers again** (user,
  2026-11-18: "yes fix the tier gap"). 0.83.0 meant a 6 px gap before the
  first cold pip, so the rail shows where the warm cards end, but the pip's
  own `margin: 0` (`.sf-region[…] .ar-rail-pip`, more specific) always won
  and the pips touched. The gap rule now carries the same region prefix
  (`rail.css`), so it wins in every layout. The new fixture scenario
  `tiers` (`baseline` with two warm idle agents) shows it. Sandbox
  measurements: the gap was 0 px before and is 6 px now (±0.1) at
  1280 × 860, 760 × 900, 390 × 844, 874 × 402 and 390 × 460; the pips
  give up the 6 px between them.
- **`tools/layout-diff.sh` records all 70 screens again.** It stopped at
  874 × 402. A selector click hits an element's centre, and at the top of
  a lane Tern 0.9.27's pane grip (`.tn-grip`) took that click, so the open
  working card did not close. Card taps now land 8 px into the card's
  title (`tap_title`). The dialog screens use omp's ask drawer (0.153.0):
  the SHIP card opens from its pip on the needs-you rail (`tap_needs_pip`;
  a low card's title can sit under the row), and the own answer opens from
  the drawer's Other… tap field (`.ar-dw-other`). Run on 0.165.0 and on
  this change, it recorded all 70 screens both times, and 0 of 70 differ:
  the screens' fixtures have one idle tier, so they show no tier gap.

## Changes in 0.166.0

- **The rename to Simul is complete.** Every omp in the user's Tern now runs
  the Simul extension, so the one-release transition is gone: Simul sends
  `/simul-uncompact`, the extension no longer answers `/radar-uncompact` or
  reads `TERN_RADAR_SPAWN`, the Hammerspoon module owns only a focus file
  that says `simul-hammerspoon`, a window no longer renames an
  `agent-radar/queue` widget, and `tools/migrate-to-simul.sh` is gone.

## Changes in 0.165.0

- **The rename to Simul reaches the inside names.** The core module is
  `simul.luau` (was `radar.luau`) and its tests `tests/simul.test.luau`;
  every `require` and reference follows, and the window's wake event to its
  roster is `simul-wake`. Nothing a person sees changes: the suite passes
  with no changed expectation. The checkout folder is
  `~/@dev/tern-plugins/simul`.
- **The fixture's `radar-kit` project is `raven-kit`**, so no screenshot
  shows the old name; the docs screenshots are new.

## Changes in 0.164.3

- **The rail's styles are in one place** (user, 2026-11-18: "can i
  consolidate styles without other regressions?"). `rail.css` has one
  block per window size again: the left thumb's rules sit beside the right
  thumb's instead of in six blocks of their own, and the nested
  `.sf-region { & … }` rules are flat like the rest of the file. The idle
  rail's rules (the warm and due tones, their full-strength bars, the
  tier's first pip) move from `lanes.css` to `rail.css`. Nothing is drawn
  differently. A script compared the cascade of all 17 style files before
  and after at ten window sizes, with and without reduced motion: every
  other rule keeps its place in the cascade, and the five moved rules keep
  their specificity and compete only with rules for other elements or with
  the same value. A fixture sandbox (palette and baseline scenarios)
  measured the rail, its pips and bars, the lanes, their bodies and the
  open card at 1280 × 860, 760 × 900, 600 × 800, 390 × 844, 874 × 402 and
  390 × 460, for both thumbs: all 48 measurements match 0.164.2, and the
  screenshots differ only in spinner and progress frames and the sandbox
  name. Below 761 px those runs showed the idle lane's rail, not the
  needs-you lane's; the narrow rules apply to every lane's rail alike.
  Found and not changed: the gap before an idle tier's first pip
  (`.ar-rail-pip.is-tier-start`, `margin-top: 6px`, 0.83.0) loses to the
  pip's `margin: 0` (`.sf-region[…] .ar-rail-pip`, more specific), so it
  is not drawn; no fixture has two idle tiers to show it.

## Changes in 0.164.2

- **Fix: the Undo ring no longer runs out of room** (user, 2026-11-18, a
  screenshot: the ring cut at both sides between ＋ and the lane toggle).
  The lane toggle shows the open card's place (`Needs 2/2`), which left the
  gap about 38 px, under the ring's 44 px; 0.163.0 moved the ring to ＋'s
  place only for a search in find or a screen under 371 px. ＋ and the Undo
  now share one box in the row (`plus_box` in `lib/v_row.luau`), which
  shows the ring in ＋'s place whenever the gap would be under 44 px, by
  its own width (`top.css`), so any lane toggle, screen or later control
  gets the right step. The new-agent form's field at step 1 sits in the
  same box, so its path is now `main.app.row.plus.new.field.editor`
  (`NewAgent.ROW`). Checked in a fixture sandbox: at 402, 393, 375, 360 and
  345 × 874 the pill, the ring and the ring in ＋'s place each fit with no
  cut, also with the left thumb and with a kept search; ＋ still opens the
  form with the field focused and taking typed text; the open search row
  and the Mac row keep their widths. Not checked on the iPhone itself,
  including that ＋ still raises its keyboard.

## Changes in 0.164.1

- **Fix: the Undo ring drew square blocks on the iPhone** (user,
  2026-11-18, a screenshot of 0.163.0: blue squares at the ring's left and
  a dark notch at its edge). The ring's parts were 22 × 44 half discs that
  the dial's round edge clipped. Tern rounds a corner by at most half the
  box's shorter side, so each part was a rounded rectangle, and the
  iPhone's Tern did not clip it to the dial. Each part is now a whole
  44 px disc with one half filled by a gradient (`top.css`), so it needs no
  clip. Checked in a fixture sandbox at 393 × 874, with the dial's clip on
  and with it turned off (as the iPhone drew it): no corner shows outside
  the ring at 1 s or 3.5 s. Not checked on the iPhone itself.

## Changes in 0.164.0

- **Widget hover card on Tern 0.9.27.** The queue widget shows a card
  instead of the tooltip: one row per queued agent (`#n`, capped at 6) with
  reason and cache, each with a `Go to` button that focuses that agent's
  pane. Agent rows use warn, failed turns use error, the rest is muted. The
  old tooltip stays for older clients.

## Changes in 0.163.0

- **A closed card no longer blocks the card above or below** (user,
  2026-11-18: the undo banner "blocks the user from tapping in that
  direction (prev/next) until done"). A close in its 6 s undo time used to
  fold to an undo line in the card's own place, the header slot of the
  neighbour on that side, so a tap there took Undo. Now the card leaves its
  lane at once (`lib/v_lanes.luau`), the neighbours close up, and Undo waits
  in the one row before ＋ (`lib/v_row.luau`, `top.css`), from the undo-nav
  prototype (branch `prototype/undo-nav`, design A, then A1 with A2 and A3
  as the row runs out of room). The Mac: a pill with Undo and the closed
  card's title over a draining line. The phone: a `↶ Undo` pill in the gap
  between find and ＋ when the gap is 72 px or wider; a round button whose
  ring runs out over the 6 s when it is narrower; that button in ＋'s place
  when there is no gap (find holds a search, or a screen under 371 px). The
  gap picks pill or ring by its own width (a flex-basis switch), so another
  control in the row later moves the step by itself. From two closes, a
  badge shows how many wait. `u`, ⌘Z and the shared clock are unchanged.
  Checked in a fixture sandbox at 402, 393, 375 and 360 × 874, 874 × 402
  and 1280 × 860, dark and light, the left thumb and a kept search: the
  step each width gives, a tap on the card above during the undo time, the
  Undo tap bringing the card back open, `u` taking back the newest of two,
  and a tap under the row not reaching the pill hidden there. Not checked
  on the iPhone itself.

## Changes in 0.162.0

- **Agent Radar is now Simul.** The plugin id is `simul`. Commands use
  `plugin.simul.*`, environment variables use `SIMUL_*`, and plugin folders
  use the new name. The SketchyBar item now uses `simul.*` and the
  `simul_changed` event. The Hammerspoon module is `hammerspoon/simul.lua`
  and its URL is `hammerspoon://simul`. The omp extension is
  `omp/simul-feed.ts`. It writes to `~/.omp/run/simul` and registers
  `/simul-uncompact`. The repository is now [OrgMentem/simul](https://github.com/OrgMentem/simul).
  For this release only, the extension also answers `/radar-uncompact` and
  reads `TERN_RADAR_SPAWN`, Simul sends `/radar-uncompact` (which the old and
  the new extension both know), and a Simul window renames a queue widget
  placed as `agent-radar/queue` to `simul/queue`.

## Changes in 0.161.0

- **The new-agent form's thinking and model are one chip, with a model
  picker** (user, 2026-11-18, the role-pill prototype: "cycling roles needs
  nicer ui … and should probably show the model too"; then A5, "like B, but
  … fill only on mouseover, like Tern's own", "it should still have a border
  like the adjacent buttons", "ship it with the picker"). The effort glyph,
  the role and the model it runs as, and a chevron sit in one pill with the
  Worktree pill's outline; hover shades the whole pill. A role other than
  default shows as accent text, not a fill, so no seam splits the glyph from
  the role. Role first: a long model name grows the chip to the right
  (ellipsized at 128px on the phone) and the role never moves. The phone now
  shows the model too. With thinking on auto, the glyph shows the role's own
  level faded (`slow = …:max` shows a faded flame).
- **Model picker.** The chevron opens Tern's `picker` sheet (the one omp's
  own model selector uses) over the block: omp's roles, then omp's model
  catalogue grouped by provider with each provider's logo. Type to search,
  ↑ ↓, ⏎ or a tap on the selected row picks, esc or Cancel closes. A picked
  model starts `omp --model <provider/id>` and the chip reads
  `model <name>`. Proven in a fixture sandbox (search, arrows, ⏎, two taps,
  esc; the phone shell draws it as a bottom sheet). Not proven: the iPhone
  keyboard for the search (the sheet has no real field; rows are tappable).

## Changes in 0.160.3

- **No gap between the active card's ring and its cache line** (user,
  2026-11-18: "a tiny gap between the card border and the cache line").
  On his iPhone the ring sat at y 192.08 pt and the bar 0.92 pt under its
  bottom edge, so a dark line of card showed between them; in screenshots
  with the open card first in its lane they touched. The bar now reaches
  1 px up under the ring (`cards.css`), so a shift under 1 pt shows no
  gap. On its side (`max-height: 500px`) the ring is the card's 2 px
  border, which covers none of the bar, yet the bar kept its 2 px offset:
  a 2 pt gap on every open needs-you card there. That offset is now 0
  (`tools/carousel-css.py`). Checked in a fixture sandbox at 1280 × 860,
  402 × 874, 402 × 480 and 874 × 402: ring and bar meet in all four, the
  layout below the bar does not move. Not checked on the iPhone itself;
  the square corner the user saw earlier was not reproduced.

## Changes in 0.160.2

- **Fix: a tap on an option of an omp form now picks it** (user,
  2026-11-18: "now i cant seem to tap the options?", on a form with two
  text fields after three fieldsets). Since omp 18.18.9, each field outside
  a `<fieldset>` has its own tab when the form has two or more questions;
  Radar's copy of the form (`lib/form.luau`) still put the loose fields on
  one tab. Its tab count then differed from the pane's (4 against 5), the
  card kept no answers for the form, and a tap only highlighted the row.
  The parse now splits tabs as omp's `buildTabs` does, text between a
  loose group's options included. Checked against the dock a real omp
  18.22.2 drew for that form in a sandbox: the tabs match, and the card's
  answers start. The fixture's release form now shows Notes and Days on
  tabs of their own, as omp does.

## Changes in 0.160.1

- **The active text field is one rule** (user, 2026-11-18: "are they
  sharing styles correctly?"). They were not: the active edge was five
  rules in four files, the caret three copies, and Tern's inset accent line
  (the faint blue edge 0.159.1 removed from the reply) was turned off by
  the new-agent fields and find on their own, by nothing on the reply and
  sheet fields. One block in `base.css` now gives every field its edge
  (`--ar-field-on`), its blinking caret and no Tern line; the per-file
  copies are gone. No colour changes.
- **The new-agent search has the typing from the start on the Mac.** A
  letter always went to it, but the empty pill looked idle, with no edge,
  caret or Tern focus, until the first key. It now opens focused, and does
  again after ← from the message. A touch screen keeps the idle pill until a
  tap, so the phone's keyboard does not rise on its own.

## Changes in 0.160.0

- **The new-agent form's thinking is Tern's effort glyph, in front of the
  model role** (user, 2026-11-18: "role and thinking fields should be more
  like tern"). The Thinking pill with its sliders icon and level text is now
  Tern's own `effort` node, the glyph omp's composer leads the model with:
  an empty track for auto, a ring that fills and changes colour from off to
  xhigh, a flame for max. It sits joined to the front of the role pill
  (`default · sonnet 5.5`), which drops its layers icon. The glyph still
  cycles on a tap or `⇧⇥`; its tooltip names the level. Seen in a fixture
  sandbox at 1280 × 860 dark and light and at 390 × 844 in the phone shell.

## Changes in 0.159.3

- **Fix: a tap on Next no longer raises the keyboard** (user,
  2026-11-18: "the ios keyboard pops up on next, even when not text
  input"). The transparent field over Other… (the tap that opens your own
  answer) took Tern's 72 px editor height in omp's drawer, so it ran 35 px
  past Other's row, over the top of Cancel, Next and Note. A tap there
  opened Other's field. Now the field keeps to Other's row.
- **Fix: omp's five buttons fit in one row on the iPhone** (user,
  2026-11-18: "still on a new row on the last page"). The iPhone draws the
  labels a few px wider than a sandbox, which left 0.158.1 short. The
  buttons take 10 px padding, and Hide's margin replaces omp's spacer, one
  gap fewer: at 390 px the row has about 40 px to spare in a sandbox (was
  about 10).
- **A closed card shows Show only**, no Cancel (the user: "Cancel is
  available when the card is open").
- **The askdrawer fixture has a MENU form** whose last tab shows all five
  buttons, and `tools/shots.sh dialog` takes it on the phone
  (`phone-dialog-buttons`) and fails when the buttons wrap or overlap,
  leave under 16 px, or Other's field reaches the row (`check_buttons`).
  With the 0.159.1 styles it fails on Other's field; with these it passes.

## Changes in 0.159.2

- **The open card's rail bar keeps its kind colour** (user, 2026-11-18:
  "the rail in radar should probably keep the kind colour when its the
  active card"). The open card's bar is still wider and at full strength,
  but now in its reason's tone (warm, due, …) instead of the accent blue. A
  muted open card takes the text colour, so it stands out from the dim grey
  bars.

## Changes in 0.159.1

- **No faint blue line inside an active field** (user, 2026-11-18: "the
  composer seems to still have a faint blue edge inside the neutral
  border"). Tern draws an inset accent line on every focused editor (30% in
  light, 42% in dark) and input (45% / 55%); 0.158.0's grey edge sat around
  it. Radar's reply, dialog, sheet and new-agent fields now drop Tern's line,
  so their own edge is the only one.

## Changes in 0.159.0

- **The reason leaves the header row; the title gets the whole row**
  (user, 2026-11-18, design F of the kind-edge prototype: "F looks good,
  ship it"). A needs-you card's reason (asks, dialog, blocked, done, …) is
  now a badge on the project tile's top right corner: its icon in its tone,
  the whole label, the age and `by rules` in the tooltip, on open, closed and
  compact stacked cards alike. When the card has a need sentence (asks,
  offers, blocked, an awaits that quotes the agent), the icon and label, with
  open to-dos (`asks · 4/6`), lead that sentence in the reason's tone, inside
  its rule. A card with no need sentence (a dialog, done, finished, unsure,
  failed) shows the badge alone and gains no line. A card with no project
  keeps the badge in the header row. In the light theme the badge is the
  solid tone with the icon cut out. With omp's titles (median 39 characters,
  up to 59), the header used to wrap them to two or three lines beside the
  pill.

## Changes in 0.158.1

- **Hide is an icon on the phone** (user, 2026-11-18: "make Hide an icon
  so the buttons fit in one row"). In omp's drawer on a card, Hide draws
  as `eye-off` alone in a 40 px square; the Mac keeps the word. Seen in a
  sandbox at 390 px: Hide, Cancel, Next, Note and Submit in one row, and a
  tap on the icon folds the drawer. The wrap to a second row stays for
  narrower windows.

## Changes in 0.158.0

- **An active text field has a grey edge, not a blue one** (user,
  2026-11-18: "when the composer is active in a radar card it gets a blue
  border. but this is the same as the card border"; he chose design A2 of
  the prototype on branch `prototype/composer-active`). Every field with the
  caret now draws one edge, `--ar-field-on` in `base.css`: the text colour at
  75% in light and 55% in dark. Before, there were three looks: the full
  accent (reply, dialog note, settings, project, quick-reply, areas and
  model fields), the accent at 60% (find) and at 70% (new-agent search and
  message). Blue now marks only what is selected, such as the active card's
  ring. A find filter kept after its field closes keeps its accent edge.

## Changes in 0.157.1

- **A project card's lines name their copy row too** (user, 2026-11-18:
  "fix the project card lines too so the label matches what gets copied").
  The card's menu also sits on its work line (rumen and forge facts) and on
  a session being resumed, where Tern copies only that line; the row said
  **Copy header text** there and now says **Copy line text**. The header
  keeps **Copy header text**. Agent lines and past session lines have
  their own menus and already said **Copy line text**.

## Changes in 0.157.0

The card menus again (user, 2026-11-18: "isnt 'copy header text' more
accurate? can all the copy options be grouped?"):

- **The copy entries are one group.** Each menu now has a group of what opens
  somewhere else (New agent here, Open terminal here, Open in git block, Show
  in Files pane), then a group of what copies (Copy path, Copy last message,
  Copy resume command, …), which Tern's copy row ends. Before, the copy entries
  sat among the open entries and Tern's row came last, after omp's commands.
  A project card's **Dismiss all that need you** comes after the copy group.
- **The copy row names the part it copies.** Tern copies only the node you
  held (Tern 0.9.26 sandbox), so "header" is right only on an open card:
  **Copy header text** on an open card's header (a crew's or a member's) and on
  a project card; **Copy card text** on a closed card, which copies all of
  it; **Copy cache line text**, **Copy context line text**, **Copy quick
  replies text** or **Copy body text** on those parts of an open card;
  **Copy line text** and **Copy row text** as before.

## Changes in 0.156.1

- **Fix: omp's buttons no longer overlap on the phone** (user, 2026-11-18:
  "the note and submit buttons overlap"). Hide, Cancel, Next, Note and
  Submit did not fit at the card's width, and the row shrank Note's
  wrapper under its button, so Submit lay over Note. Now Note keeps its
  width, the buttons take 12 px padding and 13 px text (still 40 px high),
  Hide has no ring (as Tern draws it in a dock), and a row that still does
  not fit wraps Submit to a second row at the right. Seen in a sandbox: one
  row at 402 px, Submit on a second row at 360 px.
- **A closed card draws omp's drawer folded** (user, 2026-11-18: "i see
  the old ask form style appear, ie if i tap the card header"). A tap on the
  open card's header folds it, and a folded or closed card showed the
  card's old question, rows and Next. Now a closed card with omp's drawer
  shows the drawer as omp's Hide draws it: `Question`, the shown tab's
  title, **Cancel** and **Show**; **Show** opens the card. On the Mac too:
  a closed card's options no longer take a click there.

## Changes in 0.156.0

The card menus (right-click, or touch and hold on the phone; user,
2026-11-18: "Copy on that menu is ambiguous, and the actual copy target
isnt very helpful"):

- **Tern's Copy row has a name.** Each card, line and row menu now ends with
  **Copy card text** (a card or a project card), **Copy line text** (an
  agent's line or a past session's line) or **Copy row text** (a background
  row), after a line. It is Tern's own copy of the held node's text (omp's
  title glyph, the title, the kind pill, counts), so the text is the same as
  before: a plugin cannot drop the row or choose its text (Tern 0.9.26
  sandbox). The request to Stencil is item 35 of
  `~/@dev/tern-plugins/dev/tern-bug-notes.md`, not sent.
- **A small pane leaves out the Mac-only entries.** **Open terminal here**,
  **Open in git block** and **Show in Files pane** act in the Mac window, so
  from the phone they opened out of sight. A pane at most 77 columns wide or
  26 rows high no longer shows them; a narrow Mac pane loses them too. The
  size test moved from `Row.narrow` to `C.narrow`.

## Changes in 0.155.0

After the warm-window benchmark (`dev/research/cold-warm-bench/`, 731 real
returns 5-60 min after idle; user, 2026-11-18):

- **While the full context is still cached, Radar asks.** A send with no
  plan no longer restores the full context on its own: the drawer opens at
  once on the Context step, with no judge and no wait, the keys on the
  recommended row. **Never** follows the recommendation.
- **The recommendation weighs cost and room** (`Cold.decide_warm`): the
  summary when the full context fills 70% of the window, or when the agent's
  last turn made at least as many calls as the break-even (the summary's
  cheaper calls pay back its first send after a mean 4.9 calls; the work
  before 709 of 731 returns passed that); else the full context. The
  judge's question is unchanged: a "new work" field added nothing (AUC
  +0.009, CI spans 0).
- **The "When unsure" band is narrower:** 0.35 to under 0.45 (was 0.30 to
  0.50), and near the window no longer counts as unsure on the judge path.
- **The ask rate shows** in Settings → General: "Asked on N of M sends · K
  recommendations taken".
- The benchmark report and data are in `dev/research/cold-warm-bench/`.

## Changes in 0.154.1

- **Fix: omp's drawer takes a tap on an option while a field is open**
  (user, 2026-11-18: "failing to update radio/checkboxes on tap"). While a
  note, Other's answer, a text field or the search was open, a tap on a
  radio or a checkbox in the open card did nothing. The cause: while you
  type, base.css `.ar-keep-active` gives the finger only buttons, fields,
  links and Tern's clickable nodes (`sf-act`), and a transparent field behind
  the content takes every other tap, so that the keyboard stays up. Before
  0.153.0 the card's options were buttons; omp's option rows are not. Now
  the drawer's option lists carry `actions` (`click = select`), as omp's
  question tabs do, so a tap picks the option. The open field's text goes
  into the card's answers first. A stale tab (dimmed until omp draws it)
  still takes no tap. One cost on the phone: while a field is
  open, a drag that starts on an option row puts the keyboard away (the
  field keeps its text); a drag on text, a tab or a button keeps it.
- **Proven with a real omp 18.22** (haiku, in a sandbox; phone client and
  Mac): the three-step form of the report (a radio with a note, checks with
  Other's text, a text field) and a form with two `<select>` fields (omp
  draws each as a radio list) and a checkbox. Taps took in 0.1 to 0.4 s,
  omp drew a new tab in about 0.4 s, and Submit gave omp the card's answers.

## Changes in 0.154.0

- **The recommendation has a badge.** In the cold drawer the recommended
  row shows a **Recommended** pill after its name and its reason first in
  the line under it; the Review names the recommendation beside your
  answers, ✓ when it is yours (user, 2026-11-18, prototype cold-rec B).
- **A held send opens answered.** When Radar holds a message to ask, the
  drawer opens on the Review with the recommendation already chosen: one
  tap on **Send** (or ⏎) takes it; the tabs still change it.
- **Ask: Every time, When unsure, Never.** The setting "Ask about the
  summary before you send" has three levels. **When unsure** (the new
  default; 0.150.0's "When needed" reads as it) asks only when the judge's
  answer is in its grey band (`unrecoverable` 0.30 to under 0.50), when it
  gives no answer, or when the full context fills 70% of the window;
  otherwise Radar follows the recommendation, snapcompact included, and the
  row over the field says so. **Never** always follows it.
- **Always follow the recommendation**, a link under the Review, takes it
  now and sets the setting to Never.
- The fixture's judge answers in the grey band for a message with "maybe".

## Changes in 0.153.0

The open card draws omp's own ask drawer (user, 2026-11-17, of the card
beside omp's dialog: "this is a poor replacement for the original … is there
any way we can draw the real ask drawer? switching panes isn't a good option
for mobile"). The prototype `ask-drawer` compared today's card, the drawer in
the card (A) and the drawer as a sheet in the dock (B); the user chose A.

- **omp's drawer in the open card.** The window reads the drawer's nodes
  from the pane with the question and publishes them with it
  (`Ask.tree`, at most 500 nodes); the card draws the same nodes, and Tern
  draws them as omp's drawer: the question tabs, the question and its text
  with bold, code and lists, every option in full, Other…, and omp's Hide,
  Cancel, Next, Note and Submit. The card's own answers show on omp's rows,
  and each control does what the card's own did: a pick answers a single
  question at once, a form keeps its answers on the card until Submit, a tab
  or Next moves the card's form, and omp's tab follows the card's (a quiet
  `answer` record, `tab_to`). A closed card, and a dialog the list holds no
  nodes for, keep the card's own rows.
- **Other… and Note raise the phone's keyboard.** omp's rows and buttons take
  no field inside them, so a transparent field lies over Other… and over
  Note; the card's field opens in the drawer and keeps its path through
  omp's own field step, so the focus stays (proven in Tern's phone client,
  not on the iPhone).
- **New: Hide and Cancel on the card.** Hide folds the drawer to omp's hidden
  bar on the card only (omp's drawer stays open); Show opens it. Cancel is
  omp's own (`Ask.plan` payload `cancel`): the agent hears that the question
  was cancelled.
- **Fixture.** The scenario `askdrawer` holds the ask the user saw drawn badly
  (an omp 18.22 HTML form with context, a numbered list and long options),
  the release form and a plain ask of two questions; the form fixture now
  draws omp 18.22's drawer from the parse's sections (`Form.parse_parts`).
  `tools/shots.sh dialog` takes the dialog shots alone.

## Changes in 0.152.0

- **The cold choices sit in the card, as omp's ask drawer.** With a summary,
  a tap on the context line opens the choices in the open card, in the place
  of the quick replies, drawn with omp's own ask roles, in steps like an ask
  with several questions (user, 2026-11-17, prototype cold-ask B):
  **Context** (only while the full context is still cached: it, or the
  summary), **Model** (only when another role is cheaper; the agent's role
  first, `<role> (current)`), **Method** (keep the summary, snapcompact, full
  context) and **Review** (what runs, on which model, the room and the
  cost). Taking the cached full context skips Model and Method. **Done** on
  the Review makes the plan; with a held message it is **Send**. A card with
  no summary keeps its choices over the scrim.
- **The Context step weighs both ways.** Each row shows the room it leaves
  (`369K of 1M (37%)`), its first send and each turn after (a cache read of
  the context), and the summary's row says after how many turns it costs
  less than the full context.
- **Near the window Radar asks.** A send with no plan still restores a
  cached full context with no question, unless that context fills 70% of the
  model's window or more: then the drawer opens with the message held (with
  "When needed" too), and the full context's row warns `Near the window`.
- **Keys, as omp's ask:** ↑↓ move over the rows, ⏎ or a row's number
  answers and moves on, ⏎ on the Review is Done (Send), ←→ change step, esc
  hides (and cancels a held send). They work while the reply field is not
  active.
- The plan no longer drops on a second tap: Done always sets it, and the
  drawer opens again at the plan's answers.

## Changes in 0.151.1

- Card reply fields use 20px lines and an 80px four-line scrolling cap.
  Send and Stop stay vertically centred after pixel rounding, without changing
  font size or button size. Dialog and settings fields keep their existing spacing.
- The new-agent toolbar has equal top and bottom padding, keeping its height
  unchanged while centring the send button.

## Changes in 0.151.0

- Context colours, closed-card marks and counts use the resolved warning and
  error steps from each omp session's feed. omp owns the `contextIndicators`
  settings, their defaults and the model-window calculation; Radar no longer
  keeps a second rule.
- The feed includes `context.thresholds` from `getContextUsage()`. Its
  existing 2-second watcher checks cheap, session-scoped `getContextThresholds()`
  and the model window. A changed policy or same-ID window change refreshes
  usage through the normal coalesced write. Stable metadata never scans context.
  Custom settings reach working cards and cold-return lines unchanged.
- Older omp builds keep the percentage, window and model with explicit
  neutral meter steps (`1/1`) and a neutral role even at 100%, with no context warning marks or counts.
  Update the installed omp to enable its configured colours; source changes
  alone do not update Tern-managed omp 18.22.0.
- The context labels keep 0.150.1's text-fit placement and ellipsis.
- A fixture checks custom 23%/61% steps, omp's resolved 10%/45% proof and an
  older omp at 100% across wide, narrow and phone layouts (`tools/shots.sh context`).

## Changes in 0.150.2

- **A compaction you start leaves the card cold.** The cache line ran on
  dashed after every compaction, with its mark at omp's idle point. A
  `/compact` 37 minutes before cold showed dashes past that mark, as if the
  agent was still before its compaction (user, 2026-11-17). Radar restores
  the full context only behind omp's idle summary, so only that summary keeps
  the dashed line now. After a `/compact` or a threshold compaction the card
  has no line, as before 0.149.0.
- **The mark stands where the compaction fell.** After omp's idle summary
  the mark comes from the feed's `compaction.at`, not from omp's usual point
  (6 min 5 s before cold), so the dashes never pass it. A summary written
  later than that point (a turn that ended late, a settings change while
  idle) and a shorter-lived cache now get the true mark.
- The fixture's `idle-lapse` clock runs at the real pace for the 6 seconds
  after the compaction, so the summary's time agrees with the card's clock
  while omp's icon plays.

## Changes in 0.150.1

- The context line keeps the role/model at the right while its rendered text
  fits beside the percentage, then moves it to the left. Resizing the card
  and changing the text both update the placement; 50% is no longer a cutoff.
  Cached-context notes use the same rule. Text that fits neither side still
  truncates with an ellipsis.

## Changes in 0.150.0

The cold choices stand apart from the roster and make one decision, applied
at send (user, 2026-11-17: "the compaction choice popup needs better
separation from the other UI when open, esp mobile"; then "we need to clarify
the actual order of steps here and how this works in with the user's flow").
The prototype `cold-sep` decided it in eight rounds.

- **The choices open over a scrim.** Tern's overlay, as the ask pop-out, over
  a scrim that dims and blurs the roster and closes on a tap: a drawer from
  the foot on a phone (60 columns or fewer, or 22 rows or fewer), anchored on
  the context line elsewhere. The card's text no longer dims behind an
  in-card box.
- **With the summary a choice is the plan for the next send.** It runs
  nothing ("Nothing runs until you send."); the context line names it
  (`on send: snapcompact · smol`), the panel marks it **Selected**, and a
  second tap drops it. Send runs it in order, the role switch, the step, then
  the message, with a row naming the steps, and asks nothing. Before, a choice
  ran at once and left no record, and Send asked again in the held row.
- **Send with no plan opens the same panel**, holding the message, with the
  recommendation for it ("Your message waits: pick how to send it"). The scrim,
  × or `esc` cancels; Return takes the recommendation. The held row is gone. A
  still-cached full context is restored without a question, as in 0.149.0.
- **New setting: Ask about the summary before you send.** Every time (the
  default) or When needed (only when the judge recommends snapcompact; other
  sends keep the summary without asking). An info button explains how When
  needed decides, and that it is a guess.
- **The judge is omp's `judge` role.** Radar took `typesafe/jev-1.14`
  hard-coded; it now uses the role when it names a TypeSafe decisions model,
  Jev 1.14 when no role is set, and the names-and-paths check alone for any
  other model.
- **Plainer copy.** No current-task line (it repeated your last request);
  "Keep the summary" says "Costs least, leaves the most context free"; no
  recommendation with an empty field; under the role tabs, "smol: $0.04
  instead of $0.30. Use when the next task suits a smaller model."
- **No flip field test.** The one-in-five arm that reversed the rule's
  choice is gone; the log's `arm` is null and `default` is the rule. The
  `cold-flip` fixture scenario is gone. The fixture now plays omp's
  model-cycle chords on the cold-return agents, so a role switch completes in
  a sandbox.
- A cold card with no summary keeps the old way: a choice runs at once.
- Docs: [Cold returns](https://github.com/OrgMentem/simul/blob/main/docs/guide/cold-returns.md) rewritten for the plan and
  the setting; new screenshots (`tools/shots.sh cold`).

## Changes in 0.149.0

Radar shows omp's idle compaction and acts on it (user, 2026-11-16 and 17:
"show idle compaction threshold on the cache ttl line … make sure any change
is conditional on the users omp settings"). The prototype `idle-compact`
decided the look in four rounds.

- **The cache line shows the compaction.** Its colour still says only how
  close cold is: grey, red in the last quarter. The stretch from omp's
  compaction point to cold is dashed in that colour (Tern's own meter parts
  and mark): there a reply finds the full context cached behind a summary.
  After the compaction the dashed stretch runs on alone until cold, and omp's
  compaction icon (`context.compaction`, the wand on omp's composer meter)
  springs from the mark once. The point follows omp's own settings,
  `compaction.idleEnabled`, `idleThresholdTokens`, `idleTimeoutSeconds` and
  `methodOrder`: it shows only when idle compaction is on, the context is at
  the threshold or over it, the cache can expire, and the compaction comes
  before the deadline: 6 min 5 s before cold on a one-hour cache,
  `idleTimeoutSeconds` after the turn on any other (`lib/idle.luau`).
- **The open card's context line says it in words**, in the note on its
  right, the model's place, so the header keeps its room for the title
  (the user: "It's going to really cramp the session title"): `✦ compacts in 9m`
  in the cache's last quarter; `✦ compacted 420K→37K · full context 5m`,
  grey while the full context is still cached ("make it grey while cached");
  the cold warning, as before, once a send pays for the cache.
- **Settings has an Idle compaction row**, read only: one sentence with
  omp's values and words, a key made of short pieces of the line, and where
  to change it in omp (`/settings › Context › Idle Compaction`).
- **omp's settings come with the feed, not by polling** (user, 2026-11-17:
  "move everything possible to the feed instead of polling"). omp watches its
  config files and reloads every running omp within 200 ms of a change; the
  feed writer reads the settings through omp's registry handles and its
  settings' layers, and writes the feed again when they change (575 ms after
  a `config.yml` write in a probe with omp 18.22.0). FEED.md §4.9 has five
  fields:
  - `idle_compaction`: each omp's own settings, its project file included,
    and when they last changed (`changed_at`): omp starts an idle agent's
    delay again then, and so does Radar's compaction point.
  - `roles`: `modelRoles` of omp's global config. The window's
    `omp config get modelRoles` every 5 minutes is gone.
  - `cycle`: omp's Ctrl+P role order, `cycleOrder` (0.147.0 read it with
    `omp config get` every 5 minutes; that read is gone too).
  - `keys`: the chords omp answers to, from omp's live keybindings (omp reads
    them when it starts). The window's keybindings-file read every 5 minutes
    is gone.
  - `models`: the prices of the session's model and of every role's model,
    from omp's catalog. The host's `omp models --json` every 6 hours is gone.

  With no omp running, the window reads the roles, the role order and the
  keys once at its start, and the host keeps the last prices. omps started
  before this release run the older writer: they show no compaction point,
  and Radar keeps the roles, role order, keys and prices it last had until
  they restart. The model picker still reads `omp models --json` when the
  form opens (it needs every model).
- **A snooze wakes before it.** A wake time later than the compaction moves
  to the whole minute before it (7 min on a one-hour cache); the wake row
  shows that time as one chip with omp's compaction icon, in place of the
  shorter ones. A card that close to its compaction offers no snooze.
- **A compacted card is cold at once.** A compaction or a model switch used
  to leave the old deadline on the card, the bar and the snooze, so a card
  read as warm (`6m`) for its last minutes, and its cold-return choices only
  showed after. `cache.state` now drops the deadline on a reset.
- **The full context is the choice while it is still cached.** Until the old
  deadline, with 30 s to spare, the cold popup prices **Full context** at the
  cache-read rate and recommends it, and a send restores it before the
  message, with no question, no recommender and no field-test flip (logged as
  rule `full`). A probe on 2026-11-17 measured it: the remote compaction does
  not keep the old context cached past its deadline (a rewind at 62 min wrote
  20,543 tokens again), and a rewind inside it read 125,951 tokens from the
  cache and wrote 60. A crew lead decides by its own cache, not the worker's
  its row shows; a restore that goes unconfirmed is not tried again for that
  summary, so a retry takes the ordinary path.

The fixture has two scenarios: `idle-compact` (every state at once) and
`idle-lapse` ("Split the importer" plays its cache from 17 min left to cold
in 45 s through omp's compaction; its palette command plays it again).
Checked in a sandbox at 1280 × 860 and in the phone shell at 402 × 874.
The guide's new page [omp's idle compaction](guide/cold-returns.md) is for
anyone with omp's idle compaction on: how to tell it is on, how to read the
line and the note, what a reply and a snooze do, and the limits.

## Changes in 0.148.0

The cold-cache popup's tab for the agent's own role shows what it runs now,
`model:effort`, in place of "now", and each tab puts that line under the
role (user, 2026-11-17: "why "now" but not showing actual? and put it
newline on button"). The feed writer adds `effort`, omp's
`pi.getThinkingLevel()` (under `auto`, the level auto resolved to), read at
each write and 2 s watch, for display only (`omp/FEED.md`); an omp started
before this shows the model alone. The writer's comment and test fake also
now say what omp's reader skips: retry and prewalk entries, not `/switch`.
Checked in a sandbox: `slow` over `claude-opus-5-5:max`, `smol` over
`gpt-6.1-terra:auto`.

## Changes in 0.147.3

The cold-cache popup's move tab discloses `model:effort` too, as the menu
does (`smol` over `gpt-6.1-terra:auto`; `ModelRole.runs`).

## Changes in 0.147.2

A switch entry in the card menu discloses what the role runs as,
`model:effort` (user, 2026-11-17: "these should show model:effort"):
`Switch to slow · claude-opus-5-5:max`, `Switch to smol · zai-glm-5-3:auto`,
not `slow · max`. A role on the agent's own model with no effort of its own
still shows alone (`ModelRole.target`).

## Changes in 0.147.1

`Cold.same_model` is gone: the cold popup's move confirms the role
(0.147.0), not the model, so nothing called it.

## Changes in 0.147.0

Roles come first everywhere, with the model only where it says something,
and the user's own role set works (user, 2026-11-17: "the shape i want
everywhere is role first, and disclose model when relevant. but it needs to
work for users with a modified role set"; he chose "only when it changes").

- The context line names the role (`slow · 1M`); the model shows only when
  no role names it (`gpt-6.1-terra · 1M`).
- The card menu's switch entries read `Switch to smol · zai-glm-5-3` (the
  role's model, another than the agent's) or `Switch to slow · max` (same
  model: its thinking level).
- The cold-cache popup's tabs read `slow · now` and `smol · gpt-6.1-terra`,
  and a step on the second tab switches the role with omp's Ctrl+P
  (lib/role_switch.luau) instead of `/switch`, then sends the step once omp
  is on the role (30 s at most).
- No role name is fixed. The window reads omp's `cycleOrder` too (kv
  `model_cycle`); the menu offers the roles of that cycle in its order, the
  new-agent form offers default, those roles, then `plan`, and the popup's
  cheaper role is the cycle's role on another model that makes the send
  cheapest (`Cold.cheaper`), not the fixed "slow, then default, then smol"
  step. The `stale` fixture's cycle holds `plan` as a user's own role.

Checked in a sandbox with the fixture: the context line `smol · 1M`, the
popup's tabs, and the menu `Switch to smol · gpt-6.1-terra`,
`Switch to default · claude-sonnet-5-5`, `Switch to plan · gpt-6-astra` on
a slow session.

## Changes in 0.146.0

The menu's **Switch to … (role)** switches the role the way omp's own Ctrl+P
does, so omp records it (user, 2026-11-17: "make the menu switch use
ctrl+p so omp records the role"). `/switch` always recorded "temporary", so
a switch to **slow** on the same model as **default** still read as
**default**. `lib/role_switch.luau` plans the presses from omp's cycle
(`ModelRole.cycle`), takes omp's backward key when that is fewer presses,
and types one press at a time (window act `model-cycle`, one key into the
pane): two presses typed at once moved omp one role only. After each press
it waits for the feed to show the change, for at most 15 s, then plans
again. A chord a terminal cannot type (omp's default backward
`shift+ctrl+p`) is not used; `OmpKeys.bytes` turns `ctrl+p` into `\x10` and
`alt+p` into `ESC p`. Checked in a sandbox with a real omp 18.22.0:
default → slow (Ctrl+P), slow → smol (Ctrl+P), smol → slow (⌥P), each
recorded by omp.

## Changes in 0.145.0

Radar takes a session's omp role from omp, not from its thinking level
(user, 2026-11-17: "get rid of the thinking-level guessing"). The feed
writer passes on what omp's own reader returns
(`sessionManager.getLastModelChangeRole({ skipEphemeral: true })`): the
newest `model_change` role, `default` when it names none, `temporary` after
`/switch`. `lib/model_role.luau` then applies omp's Ctrl+P rule: the role
while its selector names the session's model, else the first role in omp's
cycle order (`smol`, `default`, `slow`) that does. A Shift+Tab no longer
moves the label between `default` and `slow`. The feed's `thinking` field,
the branch walk and the 0.144.1 "auto" rule are gone. `Cold.cheaper` no
longer guesses a role of its own.

The new-agent form starts omp on the role's name (`omp --model slow`), so
omp records the role; the resolved model id it passed before recorded none
(probed: `omp --model smol` writes role `smol`,
`omp --model mistral/zai-glm-5-3:auto` writes none). omp's `/switch`
always records `temporary`, so the menu's **Switch to … (slow)** on the
same model as **default** still reads as **default**, as omp's own Ctrl+P
counts it.

## Changes in 0.144.1

The context line names the role of a session that runs on omp's default
thinking (user, 2026-11-17: "why is it not showing the role?"). omp 18.22.0
writes a `thinking_level_change` at session start unless the session starts
on "auto", so the feed writer read no selector for such a session and Radar
showed the model alone. A branch walked to its root without that entry now
gives `thinking = "auto"` (`omp/tern-radar-feed.ts`, `omp/FEED.md`). Only an
omp that starts after this change loads the new writer; an omp started
before 0.142.0 writes no `thinking` at all.

## Changes in 0.144.0

The model on an open card's context line takes the side with more room
(user, 2026-11-17: design A of the ctx-model prototype, "at high context,
should we switch the model name to the side with more room"). Up to half
it stays right of the percent; past half it moves to the line's left end.
It fills the room up to the percent and ends with … when the room is
short, and it stays dim at the bad level, which used to hide it with the
window. A meter takes no class, so `U.context_line` gives the line the role
`ar.context.model` or `ar.context.model.left`, and the line's styles match
`ar.context` by prefix; a cold-cache note keeps the plain role and the
right end. Checked in a sandbox at 1280 × 860 (47 %, 72 %, 93 %) and
402 × 908 (47 %, clipped with …).

## Changes in 0.143.0

An open card's context line shows the model and its omp role before the
window: `gpt-6.1-terra · smol · 1M` (user, 2026-11-17: "show the role on
the card next to the model"). The provider is left out; when Radar cannot
tell the role (`lib/model_role.luau`), the model shows alone, and an omp
with an older feed shows only the window as before. A cold-cache note and
the percent at the bad level still take the right end. The `stale` fixture's
cold cards carry the feed fields, so a sandbox shows it. Checked in a
sandbox at 1280 × 860 and 390 × 844.

## Changes in 0.142.1

The cold-cache warning has one setting (user, 2026-11-17: "reduce to one
threshold, and drop the steps chips too, and the settings button on the
popup"): **Cold cache warning**, the next send's price at which a card
without a summary warns (Off, $0.50, **$1**, $2, $5). The Size, At reply
and Learns rules, their settings and the "Steps the warning offers" chips
are gone: such a card always offers every step and the cheaper role. A
model without a catalog price warns from 100K tokens. The popup has no
settings line at its foot. A saved older setting keeps only its price.

## Changes in 0.142.0

Radar knows which omp model role a session runs on (user, 2026-11-17: "can
you read the model role from omp? we probably need this elsewhere too?").
omp writes no role for a `/switch` (its `model_change` entry says
`"temporary"`), and the user's `default` and `slow` are the same model at
different thinking, so the model alone cannot tell them apart:

- The feed writer adds `model_role` (the newest `model_change` role) and
  `thinking` (the newest `thinking_level_change` selector, `auto` or a
  level). omp has no event for either: each write and each 2 s watch walks
  back from the session's leaf to the leaf it saw last. Probed with omp
  18.22.0: `/switch …:max` wrote role `temporary` and selector `max`, Ctrl+P
  role `smol` and selector `auto`.
- `lib/model_role.luau` names the role: the role whose selector has the
  session's model and thinking level, else the one with that model and no
  level; `model_role` breaks a tie. An older feed or a tie it cannot break
  gives no role.
- The agent menu has no **Switch to** entry for the role the session is on.
- A cold return's cheaper model steps down from that role and skips a role
  on the same model: on `slow` (opus at max) it offers `smol`, not `default`
  (the same opus at the same price). Without a role it guesses from the model
  as before.

The feed writer is linked from this checkout, so omps started from now on
write the two fields; running omps write them after they restart.

## Changes in 0.141.1

Each cold-cache choice shows the context its next send carries (`37K
after`, `≈185K after`) where it showed the room left before an 850K
compaction (user, 2026-11-17: "that is more important than room"). The
held send's question ends the same way. Compact and hand off, without a
summary, say what the send after them costs.

## Changes in 0.141.0

The cold-cache choices are clear buttons with plain words (user,
2026-11-17: "the compaction screen is busy and the options arent obviously
clickable"; he chose design A2 of four prototypes). Each choice is a filled
button with its price and room; the recommended one is tinted, tagged
"Recommended" and says why. Under the title, one line names the summary's
current task; the summary's own row says how much of the recent names and
paths it keeps. The rewinds sit under "Replace the summary:": Snapcompact
("Retains most detail") and Full context ("Retains everything"). The card's
text dims behind the choices, and a close button shuts them.

After a summary there is no hand off any more: it wrote its note from the
summary, so it could only lose detail. When snapcompact refuses after the
rewind, Radar sends `/shake` before anything else (no model call; it drops
tool results and large blocks). Benchmark 9 (prototype/cold-alert,
`prototype/cold/NOTES.md`) chose shake as the fallback, not a choice of its
own: on the 40 cold returns it kept as much as snapcompact (closed-book loss
0.104 against 0.110; open-book recall 0.78 against 0.76) at 0.82 of the
context, so it costs more and leaves less room. The omp feed tells Radar the
outcome in a new `restore` field (`omp/FEED.md`); an omp started before this
release keeps the old writer, and there a refusal leaves the full context.

The held send asks "Replace the summary with snapcompact?" and its buttons
read "replace, then send" and "keep the summary".

## Changes in 0.140.0

An agent's menu is shorter and in a clearer order (user, 2026-11-17:
"increase concision and understanding of the menu"):

- What moves the card comes first: **Snooze** and **Mark as done** on a
  needs-you card, **Wake**, the restart entries and the crew entries. Then
  the folder and the text, then omp's context commands, then the models,
  each group behind a line; **Close the agent** stays last.
- Labels drop their articles and repeats: **Copy path**, **Copy last
  message**, **Open terminal here**, **Open in git block**, **Show in Files
  pane**, **New agent here**, **Join parent's crew**, **Leave crew (reports
  to you)**. The project and past-line menus use the same words (**Copy
  session file path**, **Copy resume command**).
- **Hand off to new session** and **Compact context** say what they do; the
  slash commands are no longer in the label.
- A model entry leads with the model and ends with its role, without the
  provider: **Switch to claude-opus-5-5 max (slow)** for
  `anthropic/claude-opus-5-5:max` (it was **This session on slow:
  anthropic/claude-opus-5-5:max**). The thinking level `auto` does not show.

## Changes in 0.139.2

Radar's styles use Tern's colour tokens by their own names (user,
2026-11-17: "isn't it simpler to use tern's tokens directly everywhere?").
The 23 `--ar-*` tokens that only renamed one Tern token are gone: `--ar-fg`
is `--t1`, `--ar-line2` is `--l2`, `--ar-accent` and `--ar-cursor` are
`--accent`, `--ar-warn-t` is `--sf-c-warning`, and so on. The tokens that
carry a meaning stay: the agent hues (`--ar-c1`…`--ar-c8`, `--ar-ft`,
`--ar-tile`), the reason tone (`--pt`), the mixes (`--ar-head`, `--ar-sel`,
`--ar-primary`), `--ar-surface` and the sizes. The cold-cache flame has no
fixed colours left: its tongues are the theme's `--warn` in light too (they
were a fixed orange there), and its core is `--warn` lifted toward white (it
mixed in a fixed pale yellow). layout-diff found 0 of 70 screens changed, and
no screen differs in pixels beyond the moving cache clock.

## Changes in 0.139.1

The context line no longer grows its fill in again when the ask bubble opens
or closes (user, 2026-11-17: "stop the ctx line reanimating on open"). The
bubble's motion moved the line to another parent and back, so Tern drew it
anew, and a new meter grows in from nothing; no style stops that (a
`transition: none !important` on the fill still grew it in a sandbox). On a
card with a tray the line, a btw answer and the bubble now always sit in one
wrapper (`lib/ask_bubble.luau` `Bubble.lift`), laid out as the card would at
rest, so the line keeps its place in the tree. A mark's pop-out anchors to the
line's new path (`Bubble.ctx_path`). Measured in a sandbox at 402 × 874: the
fill held its 148 px through opening and closing, and the line, the bubble and
the reply kept the same places as in 0.139.0.

## Changes in 0.139.0

The ask tray is a speech bubble out of the ask button (user, 2026-11-17,
prototype ask-emerge, design A with the grow motion: "show the panel emerge
from the button, no '1 question' row"; "why accept those limits?"):

- The round ask button over the quick row opens and folds the tray on every
  screen, not only on a phone; the tray's "N questions:" head row and its
  fold chevron are gone (the `ask-fold` act with them).
- The tray is a bubble whose tail points at the button. It grows out of the
  button, and the context line (and a btw answer) rides up with it; folding
  it shrinks it back. For the motion the card draws the line and the bubble
  as an overlay that keeps the old room (`lib/ask_bubble.luau`), so the
  reply's text does not move. Measured in a sandbox at 402 × 874: the reply
  box kept its height for the whole motion and the line ended within 1 px of
  the plain layout, with and without a btw answer.
- The first listed request's kind sits on the bubble's top edge, numbered
  when the tray lists several; no inner box and no "Optional" pill (also
  gone from a mark's pop-out), so the request's words take the whole width.
- "Next ›" and "Your call on all" sit at the bubble's foot.
- A tap on a mark opens its pop-out and leaves the tray folded on every
  screen (a Mac used to unfold it).
- Fixture: scenario `askshape` has three cards whose requests the reply does
  not all quote, and fixture agents read side questions (btw) beside their
  stand-in session files.

## Changes in 0.138.1

More rules written once, nothing changed on screen (user, 2026-11-16: "go
ahead with your suggestion"):

- The card's side inset is `--ar-inset` (12 px, 10 px in a window or pane
  1100 px wide or less) in place of about 25 hand-typed values and their
  negative margins; the scrollers' 24 px bottom fade is `--ar-scroll-fade`.
- One thin-scrollbar rule serves the 11 roster scrollers; eight pill classes
  (chips, the reason pill, lane chips, `N older`, picks, quick-row pills,
  new-agent pills, session files) share one base; the projects view's three
  row kinds share one rule. The styles are 551 bytes smaller.
- The session explorer uses the sheets' own head and foot (`Sheets.head`,
  `Sheets.foot`), as every other sheet does.
- `tools/layout-diff.sh` now records 70 screens: also the keys sheet, an open
  idle card, a project's page, a crew and a light-theme pass. Against
  0.135.14's code: 0 of 70 screens differ. One screen (390 × 460, text in the
  reply field) moves by 6 px between two runs of the same code, so a change
  there alone is not proof.

## Changes in 0.138.0

The marked lines' last Markdown gaps (user, 2026-11-16: "fix the remaining
marked line gaps too: italic, strike, nested lists, quotes"). A block that
holds a mark used to draw only bold, code and link text, and flat:

- **Inline Markdown.** Italic (`*x*`, `_x_`), strike (`~~x~~`), bold and
  italic together, `__bold__` and backslash escapes now draw, and spans nest.
  The line is read as one text before the marks cut it, so emphasis a mark
  cuts through (`*please approve this today*`, the quote `approve this`)
  still draws, the mark around its pieces. As in GFM, `snake_case_name` and
  `2 * 3 * 4` stay text. Tern draws an `s` element as a block, so strike is
  a span with `.ar-mk-strike`.
- **Nested lists and task boxes.** Each item keeps its depth from its
  indent and steps in 2 cells a level, as Tern's lists do; `+` items count;
  a line under an item draws under its text; `- [ ]` and `- [x]` draw a box
  (a done one with a check, its text dimmed).
- **Block quotes.** A marked quote keeps its bar and quote colour, its `>`
  marks gone, nested `> >` and lists in it included.

Fixture: `askshape`'s PLAN card. Seen in a sandbox at 1280 px and on the
phone shell (390 px); not seen on the iPhone.

## Changes in 0.137.0

Cold returns, from prototype design S (user, 2026-11-16: "land it on main
with the log, and start the field test with random defaults"):

- **The context line after an idle summary.** An idle omp with a cold cache,
  whose newest compaction is omp's remote idle summary with its undo still
  open, shows `summary before→after` on the open card's context line. A tap
  opens a pop-up: the summary's goals, model tabs (the agent's model and a
  cheaper role; a tab switches the model first) and four choices, each with
  its price and the room left to 850K tokens: keep the summary, snapcompact
  instead (restore, then snapcompact with no model call; estimated at half
  the size before the summary), full context, or hand off. A cold agent
  with no summary offers shake, snapcompact, compact and hand off, with the
  warning rule and its settings.
- **A held send.** A send to such a card waits up to 8 s for one
  recommendation (`tools/cold-recommend`: OpenRouter's `typesafe/jev-1.14`,
  about $0.004, 20 s cap) and holds with it. It recommends snapcompact when
  Jev's `unrecoverable` is 0.40 or more, or when the summary keeps less than
  30 % of the names, paths and numbers of the last 20 messages before it and
  the message (40 characters or more) is no status question or go-ahead;
  never at 450K tokens or more.
  Otherwise it keeps the summary. ⏎ or the button takes the default; Escape
  or an edit cancels without sending, and the text stays.
- **The field test.** One offer in five flips its default (a stable hash of
  the session and the compaction). Each `offer`, `choice` and `popup` goes
  to `~/.local/share/agent-radar/cold-offers.jsonl` without message or
  transcript text (a sandbox writes to its plugin data folder instead).
  Settings → General shows `Recommendations: N shown · M accepted`.
  `python3 dev/research/cold-field-test/analyze.py [--jev]` reads the log.
- **Feed** (omp/FEED.md): `compaction` (the newest compaction: id, method,
  reason, time, tokens before and after, goals, cover, user messages since,
  undo) and `model` (omp's current model; usage and cache keep the last
  request's). The omp command `/radar-uncompact [snapcompact|full]` undoes a
  summary; omp refuses it once a user message follows the summary. An RPC
  omp writes a feed only when `TERN_RADAR_FEED_DIR` is set.
- **Prices.** The host refreshes omp's model catalog at startup and every
  six hours (only the primary lease writes it). Estimates count cache
  writes and long-context tiers; a model with no price shows tokens.
- **Styles room.** tern-plugin-kit's `css-strip` now also drops the spaces
  CSS never reads, so Tern loads 243,199 bytes of styles, not 256,616
  (cold.css is 6,141 of them).
- Review fixes before the merge: the recommender reads only the summarized
  branch, not messages that a `/tree` move left behind; a held send keeps
  the text it held, so a reply prediction that leaves omp's field during
  the wait still sends.

Checks: `bash tests/run.sh` passes (cold model, catalog, controller and
window tests; the feed-writer and cold-recommend tests). A fixture sandbox
showed the summary line, the pop-up, the held send in both arms, the
no-summary pop-up and the settings at five sizes, dark and light. A Tern
sandbox with real omp 18.20.3 on copies of a summarized session (159,763 →
33,746 tokens): the line read `summary 160K→34K`; Jev answered in 1.2 s;
snapcompact restored 159,664 tokens and cut them to 86,178 with no model
call before the message went; a status question sent as is kept the
summary; the sandbox log got two offers and two choices with no text, and
the real log stayed absent. That answer did not recall a commit hash the
source held: the field test, not this check, measures recall. Not tried:
the model-switch path with a real omp, and the iPhone.

## Changes in 0.136.0

Two fixes to the marks on a reply (user, 2026-11-16: "take case 1 and find
the best UX (lowest compromise). also, i saw the classifier attempt to add
bold to a respond option"):

- **A table that holds a mark stays a table.** A block that holds a mark
  drew as plain lines, so a request quoted from a table cell showed the
  table as one paragraph of pipes (`| Item | Action | |--|--| …`). Now a
  marked table draws its header, rows, column alignment and the low, medium
  and high dots as Tern's Markdown draws a table, with each mark in its own
  cell. `.ar-mk-tbl` copies the rules of Tern 0.9.22's Markdown table and
  undoes the font and inset lines Tern gives a plugin `table`: beside the
  same table without marks in one sandbox reply, the header and body rows
  measured the same heights (26.5 and 27.3 px) and the columns within 1 px.
  A table is now a block of its own, apart from a line its header row
  follows; a quote that runs across two cells is not marked (the tray lists
  it). Inline code in a marked line or cell takes Markdown's code font and
  colour. Fixture: `askshape`'s SYNC card.
- **Options without Markdown marks.** The classifier copies an option's
  label as the agent wrote it, so a bold label came as `**A. Plain files**`
  and its chip showed the stars (and a pick sent them). Options and the
  recommendation now lose bold, code and link marks (`Contracts.unmark`, which
  `radar.plain` now shares), so the star still finds the recommended one.

## Changes in 0.135.15

The last two receipt gaps (user, 2026-11-16: "do 1 and 2"):

- **A dialog answer omp did not take.** The card showed its check as soon as
  the answer's events went. Now the window reads the dialog again and waits
  for it to change (step, question, tab, picks, omp's field, a form's shown
  fields) or close; that is the answer's `done`. A dialog that stays as it
  was for 5 s says `Not answered: omp did not take the answer`, and the card
  is free again. A form's answers in one go already waited for omp's Submit.
- **omp's continue shortcut.** omp takes a lone `c` or `.` as "continue": it
  goes on with a hidden directive and shows no message of yours, so such a
  reply ended `Delivery not confirmed`. It now goes through omp's composer
  like a command, and the card says `omp continues` once omp's dock shows it
  at work or a new reply row comes. Picked to go after the turn it is still
  a follow-up in omp's queue (the shortcut at omp's submit would stop the
  turn). Claude Code and Codex get it through `ask` as before.

Two quick answers to one dialog (Next, then Previous) both count: the later
one is proof for the earlier one, whose dialog may be back as it was.

Proof: tests for both (a dialog that closed, moved on, stayed the same not
yet and stayed the same for 5 s; a lone `c` to omp and to Claude Code, and
its outcome rows). In a Tern 0.9.22 sandbox with real omp 18.20.3 agents: a
form dialog's signature stayed the same across reads with no answer, and a
lone `c` through the composer of an idle omp showed `Working…` in its dock,
then a new `omp.assistant` row and no message of yours. A real answer the
check accepts or refuses was not probed (omp 18.20.3 asks with forms, whose
answers go in one go). Not seen on the iPhone.

## Changes in 0.135.14

Every card's header row comes from one builder (user, 2026-11-16: "do 7"):
`Card.head_row` in lib/v_card.luau takes the row's props, the title, the
window tag, and the lead and trail nodes each kind passes. Needs, working,
idle, snoozed, parked, closed-window and background cards, the held line with
its Undo, and the projects view's agent rows use it; each lane still chooses
its own pills, age and icons. A fix to the header (an icon, the window tag)
now reaches every kind. Nothing changes on screen: 596 card trees and 24
view trees render byte for byte as in 0.135.13's code, and
`tools/layout-diff.sh` finds 0 of 40 screens changed. The crew's group
heading stays its own: it heads a group, not an agent.

## Changes in 0.135.13

Two more send fixes (user, 2026-11-16: "yes do 1 and 2"):

- **An attachment in omp's own field.** A steer, a follow-up, a slash
  command or code from the card goes through omp's composer and puts back
  only the words that were typed there; omp drops any image, video or folded
  paste whose marker the sent text lacks (`#compactDraftImages`). With an
  attachment there, the send now does not go, keeps its text on the card,
  and says `An attachment waits in omp's field: send or clear it in the pane
  first`. A plain reply to an idle agent still goes through `ask`, which
  keeps the whole draft in omp's recall.
- **A new agent's first message that omp refuses.** The start ended as soon
  as Tern took the message, so a refusal (no key for the model, a login that
  expired) left a quiet card and the text in omp's own field. For 2 minutes
  the window now watches the first message: once omp shows an error and the
  text back in its field, one toast says `The new agent did not take its
  first message`, with omp's first sentence (`No API key found for groq.`)
  and where the text is.

Proof: a Tern 0.9.22 sandbox with a real omp 18.20.3 that has no key for
its model: after `ask`, an `omp.notice.error` row ("No API key found for
groq."), no user row, and the text in omp's field with an empty queue, the
watch's three conditions. Tests cover the toast, an error at omp's start with
no text handed back, a message that arrives, the 2-minute end, and omp's
attachment markers. The attachment refusal was not run against a real omp
draft with an image. Not seen on the iPhone.

## Changes in 0.135.12

Ship the three choices from the open-items prototype (user, 2026-11-16:
"ship all"):

- **One field style.** Settings, project-page fields and their previews take
  the card reply field's 12 px corners, 13 px text and foreground caret.
  Their editors keep the 78 px text cap. The new-agent fields use that look
  too; its message keeps its 55 % share of the form, or 50 % in a short
  window, with a 19.5 px caret box and its 3 px transparent border.
- **Reading on its side.** Above 520 px wide, a window at most 500 px high
  gives the open card the whole lane. The card scrolls inside itself, its
  text cap is `calc(100vh - 200px)`, and its reply stays at the card's
  bottom while the header and shortcuts scroll. A portrait phone with its
  keyboard keeps its existing layout and `100vh - 300px` cap.
- **One short name.** The closed card's ↳ mark and the queue widget call
  the same title parser: a title tag, or the title without its icon,
  clipped to 14 characters. `note: fix the build` gives `note: fix the…`,
  not `note`. No prototype classes, switches or hooks ship.

Checks: `bash tests/run.sh` passes, including the generated CSS and size
gates. Fixture screenshots cover settings and the new-agent form at
402 × 874 and 1280 × 860, the sideways card before and after scrolling
at 874 × 402, and the closed-card mark. The screenshots were read beside
the prototype's shots. The prototype's 34 px bar is absent, so its
viewport-based text cap is 34 px taller than the shipped card's cap at
the same named size. These are Mac phone-shell checks, not iPhone checks.
The 40-screen layout comparison against `main` changes 15 screens:
the settings and new-agent screens at all five sizes (A), plus the five
sideways open-card states (B). The other 25 screens keep their layout,
including all portrait-keyboard card states. Separate mark shots check C.

## Changes in 0.135.11

Three more send fixes (user, 2026-11-16: "yes do 1 2 and 3"):

- **A queued message omp gives back.** On esc (and its `⌥↑`) omp moves its
  queued steers and follow-ups, and a prompt it held for a compaction, back
  into its own field. The card kept waiting and said `Delivery not
  confirmed` a minute after the turn. It now says `Not sent: omp put it back
  in its composer`, with the pencil and the ×, once omp's field holds the
  text and its queue does not (2 s or more after the send, so the composer's
  own path does not count; never for a text omp's field held before the send).
- **"Interrupt and send" that does not stop.** The card waited for the agent
  to stop with no end, so a turn that went on (a tool that cannot stop, or
  Tern still listing a refused prompt as working) left a stop glyph and an
  unsent text. After 30 s the text stays, with `The turn did not stop`.
- **Text typed in omp's own field.** A plain reply from the card went through
  Tern's `ask`, which empties omp's field and keeps its text only in omp's
  recall. With text there, the reply now goes through omp's composer, which
  puts that text back (not with an attachment there, which the composer
  would lose and omp's recall keeps).

Proof: a Tern 0.9.22 sandbox with real omp 18.20.3 agents and a probe plugin
that runs the new code: a follow-up queued during a long turn, then esc in
the pane, left omp's field holding the text with an empty queue, and the new
check said it was given back; a reply beside "my half typed draft" in omp's
field arrived as a message and the draft stayed. A fixture sandbox whose
interrupt leaves the agent working showed `The turn did not stop` with the
text kept, 30 s after interrupt and send. Not seen on the iPhone.

## Changes in 0.135.10

The lane toggle's hold (the agents you left) no longer writes each agent's
lane after its name (`Working`, `Needs`, `Idle`): the row's icon already
shows it, as the lane toggle does (`bell`, `run`, `pause`), and the name gets
the room (user, 2026-11-16: "rather use icon status consistent with
elsewhere to free space").

## Changes in 0.135.9

Three more receipt fixes (user, 2026-11-16: "yes do 1 2 and 3"):

- **A prompt omp holds during a compaction.** omp keeps a prompt it gets
  while it compacts and shows it only after; one compaction in the user's
  session took 33 s, and the prompt showed 47 s after omp resumed. The 60 s
  wait now goes on while omp's dock shows it at work (its working label), and
  runs out once the dock is quiet.
- **A prompt omp refuses.** omp shows why in its transcript at once (a
  sandbox omp with no key for its model: "No API key found for groq."), but
  the card waited 60 s and said `Delivery not confirmed`. It now says
  `Not delivered: No API key found for groq.` and keeps the text. A
  compaction's error does not count, and a steer or a follow-up waits on: the
  running turn's errors land there too. The receipt's anchor is now omp's
  newest node with a role (not a toast): the sandbox omp dropped its
  role-less startup node when it showed that error.
- **Code.** omp runs a text that starts with `!` as a shell command and one
  that starts with `$ ` as Python, in the agent's pane. Sent through Tern's
  `ask`, `!echo` ran, and then Tern held the prompt as pending: the agent
  stayed working in its list and every later `ask` failed with "agent
  already has a pending prompt". Such a text now goes to omp through its
  composer like a slash command (the next `ask` then went through), only on
  a second send (the first says `This runs as a shell command: send again`,
  or `omp runs this as Python: send again`). The card says `ran in omp` once
  omp shows the run, and omp's refusal ("A bash command is already running.
  …") when another one runs. A shell prompt pasted after `$ ` (`$ git
  status`), which omp sends as a message, stays a plain prompt (omp's own
  test, copied). Claude Code and Codex get code through `ask`, as before.

Proof: a Tern 0.9.22 sandbox with real omp 18.20.3 agents and a probe plugin
that runs the new receipt code: the refusal row and its first sentence, the
anchor kept past the dropped node, `!echo` through the composer as an
`omp.bash` row with Tern's state idle after it, and a later `ask` confirmed.
A fixture sandbox showed the confirm at 1280 × 860 and 390 × 844. Not seen:
a real compaction's dock label and Python's `omp.eval` row (both from omp's
source), the iPhone.

## Changes in 0.135.8

0.135.7 is undone: it did not bring back text selection on the iPhone
(user, 2026-11-16: "still doesnt work, our inference may be wrong"), and it
cost the keyboard on drags that start on the words. A drag on an open card's
text keeps the iPhone keyboard up again while the reply field is in use.

What the sandbox shows (Tern 0.9.22 phone shell, `ctl touch`): a touch and
hold on a terminal's word selects it with handles and offers Copy, Paste,
Select Line. The same hold on plain text in a bare probe plugin (a `ui.md`
and a `ui.text`, no actions, no Radar code) selects nothing and shows no
menu. Plugin views in the phone shell have no touch text selection, so no
Radar change can bring it back. The desktop renderer still selects plugin
text with a mouse drag or a touch and hold. Reported to Stencil (item 34 in
`dev/tern-bug-notes.md` of the plugins folder).

## Changes in 0.135.7

Undone in 0.135.8. It put the open card's words above the hidden fields
that keep the keyboard up while the reply field is in use, so that a touch
and hold could select them; the iPhone still selected nothing.

## Changes in 0.135.6

Two more ways a reply that reached its agent ended `Delivery not confirmed`
(user, 2026-11-16: "yes do both"):

- **A repeated text.** A quick reply such as **continue** sent again, when
  its old copy was the only user message in the last 12 transcript
  messages, looked like that old copy, and the receipt never confirmed it.
  The receipt no longer reads a window of messages: right before the send
  it notes omp's newest transcript node, and it then looks for the text in
  the user messages omp adds after that node. omp keeps its node ids, so a
  repeat and any number of tool-call steps between are no trouble. If omp
  draws the transcript again (a compaction), the newest 12 rows count, and
  only for a text the transcript did not hold before the send.
- **An agent that is not omp.** Tern keeps no transcript of Claude Code or
  Codex, so a reply to one could never confirm. It is now `sent` once Tern
  takes it.

Proof: a Tern 0.9.22 sandbox with a real omp 18.20.3 (haiku) and a probe
plugin that runs the new code: **continue, reply OK** sent twice, each
confirmed by its own new node and not by the old copy. The node shape (an
`omp.user` card whose `md` holds the text as sent, line breaks kept) comes
from the same sandbox. Tests cover both cases, a redrawn transcript and
failed reads. Not checked on the iPhone, and not with a real Claude Code
agent. A send still waiting for its receipt when this version loads ends
`Delivery not confirmed`: its record has no anchor; it is never sent twice.

## Changes in 0.135.5

Cleanup with nothing changed on screen (user, 2026-11-16: "yes", to the
no-visible-change group), and tools that keep it that way:

- `tools/layout-diff.sh record DIR [--ref GITREF]` and `compare A B`: every
  node's place, size and text on 40 screens (needs card open, with text typed
  in its reply field, working card, projects, settings, new agent, a dialog's
  options and its own answer; at 874 × 402, 390 × 844, 390 × 460, 1280 × 860
  and 760 × 900), animations ignored. This release against 0.135.2's code:
  0 of 40 screens differ.
- tests/keys_route.test.luau: every plain key the roster acts on must be in
  `KEYS`. It found two: `?` also closes the keys sheet, and `⏎` also picks
  steer when a send asks how; the keys sheet and docs/reference/keys.md now
  say so. Three others are listed in the test with their reason.
- tools/shots.sh closes Tern's startup sheet before it presses the roster's
  keys, so it runs to the end again; the docs' screenshots are retaken.
- One builder each for the cache line on a card (`Card.cache_edge`), the
  recommended star (`U.rec_star`) and the keyboard-keeping tap field
  (`U.tap_field`, one CSS rule in base.css); the fill box under a working
  card is the shared text box; selection tints use `--ar-sel` and
  `--ar-primary`.

## Changes in 0.135.4

A reply that reached the agent no longer ends `Delivery not confirmed` with
its text left in the field (user, 2026-11-16: "sometimes the prompt is
sent, but theres an error and the text stays in the composer"). The receipt
check reads the last 12 messages of the transcript and aligns the user
messages with those it read before the send. omp lists each tool-call step
of a turn as one message, so after a turn of 11 steps the old prompt was the
first of the 12, and the new prompt pushed it out. With no old user message
left, the check could not align the lists and waited for the 60 s timeout.
Now every user message left in the 12 counts as new, since the transcript
only grows; a text the earlier read already held still proves nothing. The
same fix lets a follow-up sent during a long turn confirm. Proof: a
sandbox omp resumed from a copy of the user's session (cut before the send)
lists the prompt, then 11 step messages, through `cx.agents:transcript`; a
test replays that case. Not checked on the iPhone.

## Changes in 0.135.3

A cut earlier reply shows a small down chevron in a pill under its fade
(user, 2026-11-16: "can the faded edge also show a small chevron so it's
obvious it expands?"). An open one shows the chevron pointing up, to cut it
again. Down and up are Radar's open-in-place chevrons, as on the `asks`
tray; the right chevron stays for rows that fold, such as the prompt bubble.

## Changes in 0.135.2

On a phone on its side, the reply field's × stays inside the field again
(user, 2026-11-16: "in landscape the x escapes the composer and takes its
own row"). 0.135.1 gave the icon buttons there 40 px, and the ×, sized
only by that rule on its side, no longer fit beside the text. The field's ×
and send arrow now take the upright phone's 34 px everywhere small, with the
text padded to clear them. Checked in a sandbox at 874 × 402 with text in
the field: ×, text and arrow on one row; 390 × 844 unchanged.

## Changes in 0.135.1

A phone on its side (or any window 500 px high or less) now uses the
upright phone's touch sizes where the two had drifted apart with no reason
(user, 2026-11-16: "go ahead per your recommendations"):

- quick replies 34 px high with 12 px side padding (were 36 px and 10 px);
- a question's options 40 px high with their padding (were 36 px, no padding);
- the icon buttons, such as a project header's, 40 × 36 (were 36 × 32), so
  a project header there is 44 px high, as upright;
- the notice bar under a sheet 8 px × 12 px padding (was 6 px × 12 px).

The rules both layouts share are now written once: a width block marked
`/* + short: tools/short_css.py */` gets a generated `max-height: 500px`
copy (Tern ignores a comma between media queries, so one rule cannot carry
both), and tests/styles.test.sh fails when a copy is stale. One rule stays
hand-written, with its reason in a comment (`.ar-sheet .kbds`). The reply
field and a question's own-answer field build their text field with one
helper (`field_editor`); neither looks different.

Checked in a sandbox: a dump of every node at 874 × 402, 390 × 844,
390 × 460, 1280 × 860 and 760 × 900 against 0.135.0 differs only in the four
items above (and what they push down by 2 px or 4 px) and in animations.

## Changes in 0.135.0

An open card cuts the turn's earlier replies (user, 2026-11-16: "the prior
ones should probably auto-collapse when new ones land, so the user can
expand them … with a faded bottom edge like the user's prompt bubble"):

- When a rule check, a background job's result or another hidden message
  makes omp write again, each reply before the newest shows about three
  lines under a fade. A tap opens it whole; another tap cuts it again. A
  reply of three lines or fewer stays whole.
- The newest reply and the `After …` lines between replies are unchanged.

## Changes in 0.134.1

Small wordings now agree everywhere (user, 2026-11-16):

- Progress reads `Phase 2 of 3 · 4/9` on the card, in the projects view and
  in the new-agent form (the form said `Phase 2/3`); a single phase never
  shows ("hide 1 of 1"), so a one-phase plan reads `1/2`.
- An idle card's age never wraps, as the other cards' ages already did (one
  style, `.ar-hd-age`).
- Token counts read `640`, `6.1k`, `1k`, `1.2M`, `1M` on the checks and on a
  project's page (the page said `1.0k` and `1.0M`).
- The settings sheet's keys list `j`/`k`, space and `,`, which already worked:
  "Choose a row (also j/k)", "Change it (also space)", "Close (also ,)" in
  the keys sheet and docs/reference/keys.md; the dock keeps its short words.

## Changes in 0.134.0

Find searches every closed omp session (user, 2026-11-16: "can radar find
tool also search closed sessions? ... with a toggle ... no new rows of
vertical space allowed on mobile"; design C of `prototype/closed-find`).

- The chip before × shows **+N closed** while off and lit **N closed**
  while on. A narrow or short screen shows only its history icon and count,
  in the same row as the query. A tap keeps the keyboard up. A kept filter
  shows the history icon after the funnel while closed results are on.
- Closed results turn on automatically when closed sessions match but no
  agent, closed-window agent or existing project history line does
  (the user: "auto enable the closed toggle when nothing is found in the search
  results without it"). Turning them off keeps them off until the query
  clears. Turning them on yourself keeps them on for later searches.
- Find matches every word, ignoring case, across each closed session's
  title, folder and first prompt (up to 400 bytes), in the areas in view.
  Sessions that Tern panes write now, and sessions being resumed, stay out.
  The host indexes every `*.jsonl` one level under omp's sessions folder,
  not just the ten newest sessions of projects on screen.
- In the agents view, **History N** sits under the lane shown on a narrow
  screen, or under idle on a wide one. Its newest-first rows show the title,
  folder and age. It shows at most 50, then `N more · narrow the search`.
  A tap runs `omp --resume` in a new tab in the session's folder.
- In the projects view, matches join their folder's card history. The card
  shows the newest and counts the others in **N older**; the explorer still
  lists only the host's ten newest sessions. Matches with no project card
  sit on **Other folders**, in their area's group when grouping is on.
- The index checks file times every five minutes, or when find opens and
  the last check is at least a minute old. It reads new and changed files
  in batches of 300 and stores a local cache, so a reload reads only changes.
  On macOS the cache is `~/Library/Caches/agent-radar/closed-sessions.json`;
  [Limits](https://github.com/OrgMentem/simul/blob/main/docs/reference/limits.md) lists the other paths and measurements.

Checked in a sandbox on 2026-11-16 with the baseline fixture:
Mac 1280 × 860 (`cron`: automatic on, History 6, off to `+6`, then on;
`ledger`: live matches, `+8`, then History 8); the projects view's card
history and **Other folders** with 3 matches; and a History row resuming
through `omp --resume`. Phone 402 × 874 kept the chip's icon and count on
the query's row and kept the keyboard up through a chip tap.
Also checked: the real sessions folder built its index, and `sketchybar`
found 89 closed sessions. With 2,845 files, the file-time check took about
0.1 s, 300 reads took about 3 s, the first build took under 45 s, and the
cache was about 1 MB.
Not checked: the physical iPhone, the areas/Focus scenario in the sandbox
(a unit test covers the filter), or Linux.

## Changes in 0.133.1

- **A list of questions no longer turns into number buttons.** A reply that
  lists decisions, each with its own question, and ends "Which item do you
  want to start with?" sometimes came back from the classifier as that one
  pick, its options the item numbers. The card then showed `1` … `7` and no
  ask for each item. Such an answer (`Reasons.merged_pick`: a pick whose
  options are list items, two or more of which ask a question no other
  request quotes) is now asked once more, with the first answer and a note
  that names the items (`Contracts.CLASSIFY.recheck`). The second answer
  counts when it holds more requests.
- Measured 2026-11-16 with GLM 5.3. On the reply that showed the fault, the
  prompt alone split the items in 15 of 20 runs; with the second call, 20 of
  20 split. The check fired on none of the 600 stored answers for the
  100-turn sample (three prompts, two runs each), so those turns make no
  second call. A rule in the prompt was tried first and dropped: 17 of 20
  split, within run-to-run spread, for 41 more input tokens per turn. A note
  on the `options` field split 6 of 10.

## Changes in 0.133.0

Three lanes: **needs you**, **working** and **idle** (user, 2026-11-16:
"I think Fleet is not actually a good lane").

- The fleet lane and the **Stack idle above fleet in one column** setting
  are gone. Parked agents sit in their activity lane with **Bring back**.
  A parked agent that finishes a turn or waits counts in needs you.
  Its open card shows what it is, where it runs, **Bring back** and **Close**.
  Exited agents leave the lanes when Tern closes their pane; their sessions
  remain in the project card's history and the session explorer.
- **List the agents of every Tern window** now includes closed windows.
  With it on, their agents show in their activity lane with a window tag,
  and count in the lanes, tab title and Agents tab. With it off, the Mac
  note or the phone view switch's hold names a closed window whose agents
  need you: `Window 2 is closed: 1 needs you · find its agents`.
  A tap searches for `window:2`; `window:first` finds the first window.
  A search shows matching closed-window agents with either setting.
- A closed window's agent needs you when it goes quiet after Radar first
  sees it or after you mark it done. The host checks every five minutes.
  `tern inspect` gives only the working flag and quiet time for these panes
  (probed 2026-11-16), so Radar cannot read their requests.
  The row gets the warning lamp and ✓ **Mark as done (until its next turn)**.
  A tap offers **Bring here**; the row also keeps **Close**.
- The care cards are gone. Context at 85 % or more gets a red percentage
  at the end of a closed card's line (`88%`); open the card to hand off.
  The Mac dock keeps `r Restart review`, and a card's menu keeps
  **Review the restart**. The phone view switch's hold adds
  **Restart older omp · N**, with the download icon.
- The phone lane toggle goes needs you ⇄ working, and idle → needs you.
  Its hold lists the agents you left, then idle or its warm and cold tiers.
  Above 1100 px, the Mac layout has three columns.
  At 641–1100 px, needs you sits above working beside idle.
- A parked pane that Tern does not list follows the closed-window rule:
  it needs you when it goes quiet after Radar first saw it, and **Mark as
  done** holds until its next turn. A closed window's agent whose turn ran
  and ended between two looks needs you too (its quiet time moved).
  The times survive a reload and a change of the host half that looks.
- With **List the agents of every Tern window** on, a closed window's agent
  that needs you ends the all-clear panel. A tap on the closed-window note
  (or its hold row) opens the agents view, and on the phone the lane of
  the agent that needs you.

Checked in a sandbox on 2026-11-16 with the baseline, background and focus
fixtures: Mac 1280 × 860 with three lanes, parked rows and the `88%` mark;
the closed-window note and its search; **Mark as done** moving a row to idle
and removing the note; `all_windows` putting the rows in their activity
lanes; phone 402 × 874 with idle, both holds, the closed-window row and
**Restart older omp**; narrow 760 × 900; and phone on its side 874 × 402.
Also checked: the closed-window note from the projects view opens the
agents view (Mac) and the needs-you lane (phone).
Not checked: the physical iPhone, a real closed window's turn ending (the
fixture covers that transition), or a parked pane Tern does not list (no
fixture makes one; `tests/background.test.luau` covers its rule).

## Changes in 0.132.5

Copies merged so a later fix reaches every place at once (user, 2026-11-16:
"do 1 and 3"). Nothing on screen changes: a dump of every node's place, size
and text on 13 screens (wide, narrow, short, phone; agents, projects,
settings, keys, new agent, dialog; dark and light), plus a pixel compare,
matched the release before, apart from spinners.

- Styles: the open card's heights (260 px text, 440 px dialog, the tall
  window's `100vh - 300px`) are `--ar-body-h`, `--ar-scroll-h` and
  `--ar-tall-h` in base.css, used by cards.css, projects.css and the carousel
  generator; the project colour wash is one `--ar-tile` per `is-c1..8`, not 24
  hand copies; rules that a later rule always overrode are gone.
- Code: one `U.plural`, `U.plural_word` and `U.clip` (lib/ui.luau), one
  `Model.by_pane` in place of a dozen agent lookups, the widget reads
  `Model.LABELS` (keeping only its shorter "waits"), and the lane order is
  `C.LANES`.
- Docs: the keys tables in docs/reference/keys.md are generated from `KEYS`
  (`tools/keys-doc.py`); rows the code never had are gone (`⌘z` never undid
  a close), and settings pages 3 and 4 are listed. docs/reference/menus.md
  lists every right-click entry. tests/docs.test.sh fails when either falls
  behind the code.

## Changes in 0.132.4

A Tern update no longer moves the cards that need you to the idle lane
(user, 2026-11-16: "After a restart of the tern daemon the cards that were
in needs you were then in idle"). The update relaunches Tern's app, which
clears every Tern alert, and then restarts the session daemon, which runs each
omp again in its pane. Two things lost finished turns:

- A card that needed you only because of Tern's alert went idle when the
  alert went. Now the alert on an idle agent is kept with its state
  (`alerted` in `since`), so the card stays until you prompt or dismiss it,
  as a finished turn does.
- While the old daemon stopped, the window listed some idle agents as exited
  for 2 to 3 s. When they came back idle, they began a new state with no
  finished turn. Now an exit keeps the idle state it cut short, and that
  state comes back whole (its start, the finished turn, whether you looked,
  a dismissal) when the agent is idle again within two minutes. A dismissal,
  snooze or wake on the card during the exit comes back with it.

An alert that follows an omp's exit is not kept, nor any alert while an agent
that came back after an exit stays idle: Tern alerts for an exit too.

## Changes in 0.132.3

The open working card's text box is now the same box as every other card's
(user, 2026-11-16: "Do we need two different modes or methods of drawing
these cards ... reduce the chance of drift"). Before, the live stream of a
working card had its own scroller with its own padding, fades and gap rules,
so 0.132.0's changes missed it. Now one scroller serves both; the stream only
adds "keep to the end" and its tighter, smaller text. cards.css loses about 30
lines. Nothing moves on a working card. On every card, the scrollbar and the
`↓ N new` button now sit on the card's full width, so on a needs card that
button is about 5 px further left, centred on the card like the working
card's.

## Changes in 0.132.2

An open working card now gets the same room as a needs card (user,
2026-11-16: "Cards in the working line are styled differently ... They didn't
get these improvements"). 0.132.0's rules matched only the needs card's text
box. A working card shows omp's live stream (`.ar-s-body`), and the HUD pill's
box sits between the stream and the context line. Now:

- No strip under the header of any open card (before, only a needs card).
- The stream has no top or bottom fade, and its text fades under the header.
- The context line floats over the foot of the stream on the 18 px band, with
  no gap to the quick replies. The HUD pill sits 4 px above the band.

## Changes in 0.132.1

Under an open card's header, the text now fades out on a 10 px transparency
gradient, the same as the band at the context line, in place of the small blur
(user, 2026-11-16: "change the under-header to match the bottom"). The quick
replies sit 2 px lower again, so the top edge of their `btw` corners shows.

## Changes in 0.132.0

An open card gives more room to the agent's text (user, 2026-11-16:
"reclaim vertical space", settled in prototype `reclaim`):

- The strip under the header is gone. The text box has no top padding or
  fade; its 8 px of air scrolls with the text, so text runs up to the header
  under a small blur.
- The context line floats over the foot of the text on an 18 px band that
  fades from clear to the card's colour (a transparency gradient, no blur), so
  the text runs down to the line; the percentage sits over the faded text.
- The quick replies sit right under the line (the 10 px gap is gone).

On the phone at 402 × 640 an open card shows about two more lines of text.
Not checked on the iPhone itself (hard quit Tern there to load the new CSS),
in the light theme on an open card, or on dialog cards (the same rules cover
them).

## Changes in 0.131.6

The check that a sent reply reached the agent now fingerprints the whole text
with Tern's native `tern.sha256` (new in Tern 0.9.22), 64 bits of it, in place
of a Luau FNV-1a over the first and last 2048 bytes. An edit in the middle of a
long reply no longer looks like the text sent before, and the window half no
longer hashes up to 4 KB per message in Luau on each receipt check. A send that
is still being confirmed when this version loads ends `delivery not confirmed`
(its old fingerprints match no new one); it is never sent twice.

## Changes in 0.131.5

The default quick-action buttons are lowercase again (user, 2026-11-16:
"revert all the buttons to lower case"): **yes**, **no**, **you decide**,
**advise me**, **keep going**, **continue**, **retry**, **work through it**,
**simplify**, **recap**, **hand off**, **status**, **wrap up** and **then
test**. Saved quick actions keep the text you gave them; other buttons keep
sentence case.

## Changes in 0.131.4

An answer picked on a marked request replaces omp's guess in the reply field
(user, 2026-11-16: "it adds the text to the input field along with the
guess. rather, it should replace the guess"). Before, the guess stayed under
the answer's line. Your own typed text still stays. The tray also no longer
reads the guess as your answers.

## Changes in 0.131.3

Buttons that run an omp command use omp's lowercase word too (user,
2026-11-16): the default quick actions **retry** (`/retry`) and **hand off**
(`/handoff`), and the fleet lane's **hand off** on a full context. Saved quick
actions keep the text you gave them.

## Changes in 0.131.2

- **The reply field's send button shows its arrow again.** 0.131.0 wrote the
  glyph's icon name as "Send", which Tern does not know, so the button drew
  empty (user, 2026-11-16: "the send/stop icon has disappeared from the
  button"). The stop glyph of a send that stops the turn first was unaffected.
- **Classifier states and omp's terms are lowercase again** (user,
  2026-11-16: "classifier states were best lowercase too. and \"steer\" and
  other omp commands"): the reason pill (asks, offers, blocked, not drawn…), the
  request groups (decide, tell, sign in, do, wait), the quick-action states in
  settings › Replies (asks, choice, any turn…), the steer and btw chips and tag,
  and the delivery modes (steer, after the turn, interrupt and send). Buttons
  that run a command, such as Retry and Hand off, keep sentence case.

## Changes in 0.131.1

The settings marker reads **(default)** again, in lowercase (user, 2026-11-16:
"\"(Default)\" looks wrong, keep it lowercase (default)"). It is a quiet
parenthetical note under a control, not a label, so kit C9 leaves it lowercase.

## Changes in 0.131.0

User, 2026-11-16: "sentence case across all plugins".

Every label, button, chip, hint and toast now follows kit C9 sentence case.
The change includes settings, keys, menus, areas, projects and the new-agent form.
The settings marker read **(Default)** (0.131.1 puts it back in lowercase).
Source strings provide the case; text styles no longer force capitals or add caps spacing.
Acronyms, proper names, paths, ids, model names and user or agent text keep their case.
Saved quick-action labels stay unchanged; new defaults use sentence case.
Key caps stay unchanged, and key-led hints keep their verbs lowercase.
Run `bash tools/shots.sh case` for the five-size fixture proof.


## Changes in 0.128.0

- **A reply's marks answer by what each request asks** (user, 2026-11-15:
  "some of the questions are not yes/no"; design A of the askopts
  prototype). Every decision took yes, no, your call or write; in 100 real
  turns, 31 of 75 decisions were a pick between options or an open
  question. The classifier now also gives a pick's `options` (each option
  the agent names, its own label first), the one it `recommended`, and the
  answer `several` for "which of these". A pick's pop-out shows its
  options, a star on the recommended one; "which of these" shows toggles
  and writes `smol, vision`; a check takes looks good or problem; an open
  decision write first; a yes-or-no question yes, no or write. Write stays
  on every decision. See **What a reply asks, marked on it**.
- **A single pick's options lead the quick row** and send their own words
  at once (`★ 1`, `2`, `3` on a phone). When the agent recommends one,
  **you decide** and **advise me** leave the row, and `⌃1`–`⌃4` follow the
  row as drawn. A tap drawn for another pick sends nothing.
- **Marked replies keep their lists.** A list under a line of its own
  ("**Your decision:**" then "1. …") keeps its items and their numbers,
  which the options refer to, and a quote that is a whole bold run stays
  bold (it showed `**` before). A quote over a line break keeps its block
  one line, so it stays marked.
- **The classifier prompt changed** (`Contracts.CLASSIFY`: the schema's
  `answer`, `options` and `recommended`; two rules: one entry for a request
  asked again, and every limit an option has kept in its words). Measured
  2026-11-15 with GLM 5.3 on 100 turns of the user's sessions, two runs of the
  new prompt against three of the old: whether a turn asks anything agreed
  on 96–99 turns between the prompts (94–97 between runs of the old one);
  whether it needs you on 82–88 (86–88). Requests fell from 147–151 to
  138–140, mostly a request asked twice now counted once. Each pick with
  two or more options came back with them (25 and 24); 9 of 11 starred
  options read right in one run, and the 2 wrong ones were a "which of
  these" with no recommendation and a fallback ("if you miss, the
  alternative is …"). The limit rule did not hold every time: "the Chrome
  clones" lost the agent's "only the three superseded versions". The
  prompt costs 6 % more input tokens (2,318 against 2,178 a turn).
- **Fixture scenario `askshape`**: eight agents with real requests of every
  shape (`AGENT_RADAR_FIXTURE_SCENARIO=askshape`).

## Changes in 0.127.0

- **The export is always on.** The setting **write attention.json for the
  SketchyBar item and the hotkey** is gone: one window always writes
  `attention.json` (the lease holder, as before), so the bar item and the
  Hammerspoon hotkey work with no setup step. A stored `export` value is
  ignored, and the next settings write drops it. The file is written only
  when the queue changes, plus the one-a-minute heartbeat, so an install
  without SketchyBar or Hammerspoon only gains the file in
  `~/.local/state/agent-radar`. To stop the Hammerspoon side, disable its
  module or set `radar.config.focus = false`.

## Changes in 0.126.1

- **A key that empties the reply field keeps omp's guess out; `⇥` puts it
  back.** `⌘⌫` over the pre-filled guess, or `⌫` of its last character,
  emptied the field, and the next draw filled it with the same guess again
  (user, 2026-11-15: "i can't use mac cmd + backspace to delete the line.
  and if i backspace the last character, it reappears"). Now any edit drops
  the guess as the **×** does. The empty field shows it as its placeholder,
  and `⇥` puts it back as the guess, as omp's composer takes its ghost text
  ("tern itself uses tab to add the hint to the input box"); the dock shows
  `⇥` then. The phone keeps the pre-filled guess and its **×**. Your own text
  in the field passes the guess over the same way: emptied, the field offers
  it and does not fill. A new guess still fills an empty field.
- Checked in a fixture sandbox (1728 × 1050): `⌘⌫` left LEDGER's field empty
  over several draws with the guess as its placeholder and the `⇥` hint in
  the dock, and `⇥` brought the dashed guess back; in Tern's phone shell
  (390 × 844) the **×** left the placeholder guess. Seven new checks in
  `tests/reply.test.luau`. Not checked on the iPhone.

## Changes in 0.126.0

- **The classifier model is any omp role or model; the default is `@smol`.**
  Agent Radar names no model of its own any more (user, 2026-11-15: "the user
  can set a specific model of their own choosing, or a model role. default is
  set to @smol"). Settings › General › **classifier model** is one field that
  shows the choice and the model the role names, with **off** beside it
  (design B of the classifier-model prototype). A tap or `⏎` opens a filter
  over every omp role (`omp config get modelRoles`, as the window reads it)
  and omp's model catalogue; `↑` `↓` choose, `⏎` or a tap picks, `esc`
  stops. What you type is a row of its own, for a model the catalogue does not
  list. `←` `→` on the row turn the classifier off and back; `⌫` resets it to
  `@smol`. A model stored before stays as it is.
- **The catalogue.** Radar does not read omp's own cache,
  `~/.omp/agent/models.db`: it keys each provider's list by omp version and
  policy (149 rows and 16,457 models on the user's Mac, most of them old versions
  or providers without credentials), and only omp knows which rows count. It
  runs `omp models --json` instead (2,315 chat models, about 800 KB, 1.2 s;
  omp reads that cache), in the background when the settings sheet opens, at
  most once in 10 minutes, and keeps only each model's id, name and a
  lowercase search text in memory. Measured in a sandbox with the real omp:
  29.5 ms to read the 815 KB into rows in the block; a filter is one pass,
  0.1 to 2 ms over the 2,315 rows (`luau` CLI, Apple M-series). The
  list shows 8 models at most, a part of the id that starts with the first
  word first.

  ![The classifier model row with its list open on "sonnet"](assets/screenshots/settings-classifier-model.png)
- `tools/shots.sh settings` names its sandbox after the checkout
  (`set-<folder>`), as the other steps do, so two worktrees no longer drive
  one window.
- What was not checked: the iPhone's own keyboard (the phone preset of a Mac
  sandbox raised the field and filtered with a tap), and a catalogue read that
  fails (the row then says so and takes a typed model).

## Changes in 0.125.2

- **A closed card's arrival banner goes.** A card closed while its banner
  showed (its undo time running) kept the banner, and a tap on the banner
  took the close back. Now the arrival treats a card folded on its way out
  (a close waiting for its undo, a dismissal, a send waiting for its ack) as
  out of the lane: its landing and banner go and do not come back after an
  undo, and a banner on such a card's header moves to the next card still in
  the lane.
- Checked in a fixture sandbox (Tern's phone shell, 390 × 844, `landing`):
  PIXEL's banner on LEDGER's header went when PIXEL was closed (no
  `.ar-ld-ban` or `.ar-ld-hit` left); 0.125.1 kept it. Four new checks in
  `tests/arrival.test.luau` fail on 0.125.1. Not checked on the iPhone.

## Changes in 0.125.1

- **A card that comes into an emptied needs-you lane opens.** Closing or
  answering the lane's last card left no card open, and a card that came in
  later showed shut, with the accent of the selection, while its banner sat
  at the lane's foot (user, 2026-11-15: "when i close the last needs you
  card, no card is active. then a new card arrives in the lane but its not
  easy to select"). Now it opens, as a close opens the next card. Several at
  once: the queue head opens. Only with the lane on screen, no card open and
  nothing typed or open over it; a lane that still holds a card (`esc`
  folded the open one) keeps every card shut. The tap guard still keeps the
  card out until 1 s after the last tap or key.
- Checked in a fixture sandbox (Tern's phone shell, 390 × 844, `landing`
  with PIXEL moved from 2 s to 22 s in the sandbox copy): after the four
  waiting cards were closed, ATLAS came in at 12 s and opened (708 px, above
  the bar); 0.125.0 showed it shut with the banner at the foot.
  `Arrival.first`; tests in `tests/arrival.test.luau`. Not checked on the
  iPhone or with a real omp.

## Changes in 0.125.0

- **The status line shows `needs you` and `working` only.** The idle count
  and its setting, **show the idle count in the status line**, are gone
  (user, 2026-11-15: "just keep needs you and working"). The two segments
  still show while any agent is open, idle ones included. A stored
  `show_idle` value is ignored.

## Changes in 0.124.0

- **No toast for a wait or a finished turn.** The settings **toast when an
  agent waits for input** and **toast when an agent finishes or fails a
  turn** are gone, and so are their toasts. Tern announces an agent you are
  not looking at itself (its banner, the mark on the tab and its Needs-you
  bell), and since 0.83.8 Agent Radar did not toast an agent Tern had alerted.
  The roster's arrival banner (0.99.0) shows each card that comes into the
  needs-you lane. The one case only a toast covered was an agent in a pane you
  could see but had not focused. A stored `toast_waiting` or `toast_finished`
  value is ignored, and the next settings write drops it.
- **Sound when an agent needs you** is unchanged: it still plays for a wait
  or a finished turn that Tern did not alert, in one window.
- **The cache line is always the card's top edge.** The **Cache line**
  setting is gone, and so is its `Under the title` place (a line under the
  title row with the time left). `Top edge`, the user's choice, is now the only
  place, on needs-you, crew and warm idle cards. A stored `cache_line` value
  is ignored. The styles for the old place are gone from `cards.css`,
  `lanes.css` and `carousel.css` (through `tools/carousel-css.py`).

## Changes in 0.123.2

- **A `release` branch that installs without tern-plugin-kit.** Tern refuses
  `main` (its commented styles are over 256 KiB), so each release is also a
  commit on `release`, tagged `v<version>`: the stripped folder that
  `tools/tern-release` builds, without `docs/`, `tests/` and `.impeccable/`.
  `tools/publish-release` makes that commit only after the copy installs and
  lists as ready in a scratch Tern. Install step 1 uses it.

## Changes in 0.123.0

- **Crew changes show in both streams.** When you make a worker leave its
  crew, or join one, the worker and its lead each get one line in their omp
  stream, for example "Radar: W1 (pane 17) left your crew and reports to the
  user now. Your open requests to it are cancelled; do not wait for its
  result." The worker learns that it no longer sends the lead its result. The
  lead learns that it should stop waiting for that result. An idle omp shows
  the line at once and starts no turn. A working omp gets it when its turn
  ends; a leave and a join before then cancel out.
  Restart an omp to load this.
- A spawned omp gets the lead's `TERN_RADAR_FEED_DIR`, so a sandbox's child
  writes its feed into the sandbox's feed folder.

## Changes in 0.122.2

- **The Focus badge's glyph is centred.** `base.css` draws every roster icon
  SVG at 14 px, so in the 10 px icon box of a Focus badge the glyph hung 2 px
  low and right (user, 2026-11-15: "focus icon not centered"). The badge now
  sizes its SVG to its box; a sandbox tree shows box and SVG at the same rect.

## Changes in 0.122.1

- **Agents in no area always show.** A Focus that maps to areas, and
  "choose", now keep every agent, place, past folder and repo in no area:
  remote agents, and folders that no area lists (`~`, `~/tmp`,
  `~/.local/share/chezmoi`). Before, such a view hid them, so an agent in no
  area could wait for you unseen (user, 2026-11-15: "show no-area agents").
  The **no area** row of the areas panel stays checked, and an empty "choose"
  shows only them. `Contracts.in_view` is still the one rule.

## Changes in 0.122.0

- **Reports go to the lead by themselves** (`CONTEXT.md`: report). A
  worker's turn that its lead started and that sent the lead nothing ends
  with its last message handed to the lead, answering the lead's request.
  Before, a worker that forgot the handoff left the lead waiting.
- **The lead is reminded of open workers.** Before a prompt from you, a lead
  whose workers are still open gets one note in its stream naming them, and
  decides itself whether your prompt continues their task (land or close
  them first if it is new work). A message from another agent brings none.
- Both follow your leave and join choices. They live in the omp extension:
  restart an omp to load them.

## Changes in 0.121.0

- **The crew card is design A of the crew prototype.** Its header ends with
  a lamp per worker in that worker's lane colour and their count (was
  `crew of N`). A closed crew that nobody needs shows the lead's step, or
  "waits on W2, W3" while the lead is idle.
- **No pointer rows.** A crew member is drawn only in its crew card; the
  lamps show where each one is (user, 2026-11-15: "remove the pointer rows,
  the dots already show it"). The lane counts still count agents.
- **Loose workers** (`CONTEXT.md`: loose child). A worker whose lead closed,
  or finished a turn with a done report without using it, with no open
  message between them, is loose. The crew header says `⚠ W1 loose`, its tab
  `W1 · loose`, and with its tab picked **close W1** and **ask LEAD to land
  W1** sit under the tabs; the second sends the lead a prompt.
- **`↳ NAME` replaces the `from NAME` header chip.** A closed card ends its
  last body line with the agent behind it: its parent when it reports to you
  (`↳ HOME`), else the agent whose message began its working turn
  (`↳ FAULTS`); a tap opens that card. A worker whose lead closed says
  `↳ lead closed`. The open card names a sender in its prompt's caption, as
  before (user, 2026-11-15, of the from prototype: "so C").

## Changes in 0.120.0

- **Crews come from reports-to, not from waits.** A crew is a lead and the
  agents below it that it spawned with `reports_to: "me"` (see **The crew
  rule**). A crew no longer splits when a worker replies and joins again at
  the next question: it lasts while its workers live. Waits still decide the
  lanes. Crews of agents started before 0.119.0 (no lineage) end: those
  agents keep their own cards.
- **Leave crew and join crew** in an agent's menu. Leaving cancels the
  lead's open messages to the worker.
- **The spawn tool takes `keep_open`**, so a pane stays after its omp exits.
- The look of the crew card is unchanged; design A of the crew prototype
  comes next.

## Changes in 0.119.1

- **The spawn guard leaves sandboxes alone.** A bash line that points tern
  at another Tern instance (`TERN_DAEMON_SOCKET=` or `TERN_CONFIG_DIR=`
  anywhere in the line) may start omp there: the spawn tool can only reach
  the agent's own Tern. Audit before the change: of 20 358 bash calls that
  named `tern` in 21 days of sessions, the guard would block 5, all real
  agent spawns (one was the guard's own test).

## Changes in 0.119.0

- **The spawn tool.** The omp extension (`omp/tern-radar-feed.ts`) adds a
  `spawn` tool: it starts omp in a new Tern tab or a split of the agent's
  pane, with a first prompt. The agent must say whom the new agent reports
  to: `me` (the agent becomes its lead) or `user`. The first prompt is a
  handoff from the spawning pane, so the new card names its sender, and the
  spawn counts in `turn.hands`. With `me`, the prompt asks for a reply.
- **Lineage is recorded, keyed by session.** The new omp gets its parent's
  session and pane and its report line in `TERN_RADAR_SPAWN`. Its extension
  stores them once as a `tern-radar-lineage` entry in its own session, so a
  resume in another pane keeps them, removes the variable from its process,
  and writes them as `lineage` in its feed (`omp/FEED.md`). Tern itself
  records no parent pane (0.9.21: `tern inspect` has none). Nothing in the
  roster reads `lineage` yet: crews still come from message waits.
- **The bash guard sends spawns to the tool.** A bash call that starts omp
  in a pane (`tern new … -- omp`, `tern split … -- omp`, also through
  `env`, `exec` or `sh -c`, or omp typed into a shell pane with `tern run`
  or `tern send … text`) is refused with a pointer to `spawn`. omp run in
  print mode inside bash (`omp -p`) is not a pane and passes. A script that
  calls `tern` itself is not seen.
- Restart an omp to load the new extension; the plugin release does not.

## Changes in 0.118.1

- **The names inside the code follow TERMS.md.** The modules, identifiers,
  comments, tests and CSS use “area”, “projects folder” and “areas file”.
  The editor lives in `lib/areas_editor.luau`; the shared reader and writer
  live in `lib/areas.luau` and `lib/areas_file.luau`.
  Nothing a person sees changes. Stored names and public names stay the same.

## Changes in 0.118.0

- **Radar says “area”.** An area is a named set of folders, edited in
  settings › Areas (was Bases). The first folder is its projects folder,
  where a new project goes. “Focus” means only Apple's Focus.
- **The row “show areas (experimental)”** gives find a panel with
  follow Focus, all and choose. The projects view groups its cards by area.
  The stored setting stays the same, so an existing choice stays on.
- **The files use agent-areas.** Radar reads
  `~/.config/agent-areas/areas.json` (`areas`, `allow`, `deny`, `projects_folder`)
  and `~/.local/state/agent-areas/focus.json` (`areas` for a direct list).
  No file existed on any machine before this change, so nothing moves.
  `attention.json` rows say `areas`; schema 2 stays the same.
- **The panel's three options fit their labels.** “follow Focus” fits
  at 760 px and on the phone.
- **A direct list shows its area names.** For example,
  `agent-areas focus set dev oss` shows `dev, oss` in find, not “Focus”.
- Added the [Hammerspoon Focus hook](guide/areas-and-focus.md#hammerspoon-focus-settings).
  That section gives its gate, permissions, file format, console states,
  checks and device-dependent limits. Reload Hammerspoon to load the hook.
  With no export folder, it waits and checks every five seconds.
  The hotkey, URL and kanata bindings stay independent of the Focus setup.

## Changes in 0.117.0

- **A reply is taken at once** (user, 2026-11-14: "are regular responses
  sent eagerly?" "yes do it"). A typed reply or a quick reply to a needs-you
  agent folds its card out at once and hands the open card on, as 0.116.0's
  final answers do (`fold_sent`; `sent_out` holds the card folded until the
  ack, at most 30 s). An ack of `done` or `sent` keeps it folded until the
  list moves the agent on; any other final ack (not sent, not delivered,
  unconfirmed) brings it back with the draft's text and reason. A steer, a
  follow-up, a slash command and your own answer to a dialog keep the old
  flow. Sandbox, `busy6`: a typed reply and `⌃1` each folded their card
  within 0.3 s and opened the next needs-you card, and each agent went on to
  the working lane; with the send outcome `changed` the card folded and the
  agent's card then showed "the agent changed". Not tried: a refusal while
  the agent stays in needs-you (no fixture does that).

## Changes in 0.116.0

- **A final answer is taken at once** (user, 2026-11-14: "eagerly accept
  the final send ... i want radar to feel snappy"). A form's Submit, the
  review's **submit**, and the pick or checks of an ask's only question fold
  the needs-you card out at once, and an open card hands on to the lane's
  next card, as a close does (`fold_out`, now shared with close). Before, the
  card stayed with Submit on its way until omp's ack and the next list. It
  stays folded while the record waits for its ack (`answered_out`, at most
  30 s), then until the list moves the agent on; a refusal brings it back
  with the "not answered" notice. Answers that lead to another question
  (a tab, Next, a pick with more questions) and your own answer's text
  keep the old flow: the card cannot tell that they end the ask. Sandbox:
  `busy6`'s review submit and the `form` fixture's Submit each folded the
  card within 0.4 s and opened the next needs-you card. Not tried: a slow or
  refused answer from a real omp.

## Changes in 0.115.0

- **Experimental: focus** in settings › General turns the feature on.
  It defaults off. Off removes the scope, panel, Focus page, domain headers
  and focus reads.
- The scope lives at the start of find. It appears at rest only while
  focus hides agents, and always while find is open. Its warning count
  counts hidden agents that need you; an unresolved mode uses a quiet mark.
- The lens panel offers follow, All and Choose, with plain domain rows,
  project tiles and unique hidden-needs counts. Its no-domain row toggles
  All/follow. Edit mapping opens settings › Focus; info holds the explanation.
- Tab opens the panel from find. Its arrows, space, Return, Escape and `e`
  stay within it. Card Tab still replies; `e` types in find when the panel
  is closed. Native edits follow the same panel rules.
- Choose remembers its previous set through All. The existing override
  lifetime clears that memory too. Each roster owns its view; the controls
  never write a focus file or change the Mac's mode.
- On the phone, a bounded bottom sheet stays above find. Its controls and
  scroll gaps keep typing active. The rows use an opaque theme surface.
  Phone-shell checks cover controls, text arrival, scrolling and reopen;
  the physical iPhone's keyboard, selection and touch timing remain unproved.

## Changes in 0.114.2

- **The Review's rows stack, with new class names** (user, 2026-11-14: "the
  review screen didnt wrap and was still broken", iPhone, after 0.114.1). Each
  row is now a column: the question, then its answer under it
  (`.ar-ask-row`, `.ar-ask-q`, `.ar-ask-a`; the old wrapping row
  `.ar-ask-ans` is gone). The layout no longer depends on how a renderer
  wraps a flex row, and a phone that still holds older styles matches none
  of the old rules. Sandbox in Tern's phone client (`ctl phone on`,
  390 × 844) with a real omp form: both long questions wrapped, "Soup" and
  "Tea" under them, back and submit side by side. 0.114.1's check ran in the
  Mac renderer only.

## Changes in 0.114.1

- **The Review on a phone shows long questions** (user, 2026-11-14, a
  screenshot). A form's question name can be a whole paragraph; it kept one
  line, ran off the card and squeezed the answer to a column of letters, so
  the rows showed as tall empty gaps. The name now wraps and its answer goes
  under it (`cards.css` `.ar-ask-ans`). Sandbox, a real omp form at 390 × 844:
  both questions wrapped, with "Soup" and "Tea" under them.

## Changes in 0.114.0

- **A back button on a dialog's card** (user, 2026-11-14: "it needs a back
  button"). From question 2 on, and on the Review, the card shows **back**
  beside Next or Submit (beside nothing on a single-select question). It goes
  to the previous question, or from the Review to the last one: on a form the
  card's own tab, as `h` does; on a plain ask omp's ←. Its caps show `h` while
  the dialog has the keys. On a phone the two buttons share the row. Sandbox,
  `busy6`: question 2 showed `back` and `next`, back went to question 1,
  and question 1 showed no back.

## Changes in 0.112.0

Agent Radar 0.112.0 added roster-local focus views and counts behind `domain_focus`.

- Each roster can follow the file, show All, or Choose domains through roster actions.
  One resolved view supplies its lists, search, groups, defaults, counts and navigation.
  All returns the raw list itself, including agents that the file hides.
- Overrides live only in the roster's memory. A mode or direct-domain change,
  follow, switch-off or reload ends them. Registry mapping edits do not.
  Empty Choose shows no domains; All also shows agents in no domain.
- Panel data counts each hidden need once, including merged windows.
  Project tiles and a “no domain” row remain available while their agents hide.
  Engaged editors keep their target until the person leaves.
- Everything outside a roster keeps the file's view.
  The export still uses `focus {mode, view}` and `elsewhere`.
  The focus file, raw list and raw focus record never receive an override.
- The setting defaults off. This version added no control or CSS and made
  no change to the window half; 0.115.0 adds the General row and controls.

## Changes in 0.111.0

- **Focus has a mapping page behind `domain_focus`.** Settings › Focus shows
  modes as columns and domains as plain rows. Mode badges use the focus
  snapshot's symbol and tint, with independent fallbacks for unknown values.
  The current mode has a tint wash. Unmapped modes show an eye; names absent
  from the OS mode list show a quiet alert. Details stay behind one info icon.
- **A matrix tap edits the registry.** It adds or removes that domain's mode
  through the registry writer, preserving other keys and domain order.
  Hand-owned registries stay read only. The phone keeps domain names fixed
  while badge columns scroll sideways.
- **Projects use domain groups.** Wide views put plain labels in the margin;
  narrow views put them above each group. Each card belongs to one group.
  Past-only projects follow their folder, and each group ends with its repos.
  Empty groups have no header. An engaged card stays until its editor closes.
- **Bases explains retained pattern domains.** A domain with other keys stays
  when the pattern no longer matches. Its info note says why it stays.
- **The setting defaults off.** Off draws no Focus page, mode badge or domain
  header, and the key `4` does nothing. The General row arrives in 0.115.0.

## Changes in 0.110.2

- **One host publishes shared facts.** After a daemon connection timeout,
  Tern can keep an app-side host running beside the daemon's host, on the
  same `kv.json`. On 2026-11-14 (15:21-16:10) the two copies rewrote
  `links_v1` over each other every tick and logged "a kv write was lost;
  written again links_v1" 13,000+ times. Radar now elects one publisher
  through `host_primary_v1` (`lib/primary.luau`). One parent-process probe
  supplies `pid` and `daemon` in the lease. A reloaded VM in the same process
  takes its predecessor's live lease at once; a daemon also takes over an
  app-held lease at once, and an app never contests a fresh daemon-held
  lease. Same-kind contenders prefer the earlier claim, then the lower
  writer id; unknown identities wait for a stale lease. Other acquisitions
  wait four seconds before publication. The lease renews every ten seconds
  and expires after thirty if its process goes away.
- **The secondary keeps its own blocks working.** It still reads transcripts,
  feeds, past sessions, summaries and layers for its local roster. Only the
  primary stores host facts, runs classifiers and project probes, checks
  versions and background agents, or marks the export stale. Publication and
  repair guards check ownership again after asynchronous work. Promotion
  reloads saved reasons before it starts classification, clears interrupted
  probes' busy flags and drops their local queues; old callbacks cannot
  continue after promotion.
- **Repair limits and warning limits are separate.** Each new value gets up
  to three lost-write repairs; repeated writes of the same value keep its
  budget; shared writes get a fresh budget with each new stamp. Each VM logs
  each repaired key once.
- Proven in a real-mode sandbox (Tern 0.9.20): the host identified itself as
  the daemon (`pid`, `daemon = true` in the lease), published `links_v1`,
  `cache`, `cli`, versions, `parked` and `background`, and after `tern plugin
  reload agent-radar` the new VM took the lease within a second (the first
  design, without process identity, left no publisher for 22 s). A second
  copy in the app process cannot be started in a sandbox: that case rests on
  `tests/primary.test.luau` (election, concurrent claims, stale takeover,
  lease rollback, same-process succession, daemon priority, unknown
  identity), `tests/kv.test.luau` and `tests/links.test.luau`.

## Changes in 0.110.1

- **A prompt that omp refused no longer keeps its card working.** Tern
  lists an agent as working from the moment it hands omp a prompt until omp
  ends a turn. When omp refuses the prompt before any turn starts, no turn
  ends, and Tern 0.9.20 keeps the agent working. On 2026-11-14 omp's OAuth
  refresh got a 403 at 16:12, the pane showed `No API key found for
  anthropic`, and the TERN card sat in the working lane on the previous
  turn's text for two hours. Now `Feed.settle` (`lib/feed.luau`) reads that
  agent as idle when omp's feed is fresh, has said idle since before Tern's
  working began, and was written again 30 s or more after it. The card goes
  to needs you as `finished · question unavailable · open the pane`, so the
  pane with the error is one tap away. A turn that ended and started again,
  a compaction and a retry keep Tern's state. The start is when the window
  half first saw the working, so after a reload the card waits for the
  feed's next write (at most about 90 s).
- **A reply to that card reaches omp.** Tern still lists the agent as
  working, and the send's fresh read refuses a plain reply to a working
  agent (`the agent is working`). A plain reply to an agent that
  `Feed.settle` reads as idle goes through omp's composer, as a steer does,
  and omp takes it as a prompt (`lib/actions.luau`, `Feed.unstarted`). An
  agent that Tern lists as working for a real turn still refuses it.
- Proven in a sandbox (Tern 0.9.20, omp 18.20.0): an omp with a model that
  has no key (`groq/llama-3.1-8b-instant`) got a reply from the card, printed
  `No API key found for groq.`, and its card moved from working to needs you
  90 s later. Tests: `tests/feed.test.luau`, `tests/actions.test.luau`.

## Changes in 0.110.0

- **The focus setting now hides agents and projects.** With
  `domain_focus` on, rosters apply the agent-domains view before search.
  This includes crews, background agents, past sessions, repo cards,
  project pages, new-agent choices, counts and keyboard navigation.
  The widget, chrome, jumps, toasts and sound use the same poll snapshot.
- **State survives a focus change.** Hidden cards keep their selection,
  drafts, form choices, open state, first-tap state and pending close.
  An engaged editor or sheet stays drawn until the person leaves it.
  Its keys keep the same target, including fields on a crew card.
  Snooze timers and confirmed closes continue while their agents hide.
- **The export counts hidden needs.** An enabled live `attention.json`
  adds `elsewhere`, limited to the lease holder's own hidden agents.
  Its queue and lease count use the visible needs. Schema 2 and both
  external readers stay unchanged. A focus change makes no toast or sound.
- **One focused base supplies the new-project default.** This choice
  applies only on entry. A later mode change preserves the person's choice.
  Registry editing keeps the full project set.
- **The switch remains off by default.** Off keeps the previous lists,
  export shape and new-agent ordering, including entry from an active search.
  Radar adds no focus controls and never writes the focus file.

## Changes in 0.109.0

- **Focus data behind `domain_focus`.** The setting defaults to false.
  With it on, each window reads the agent-domains focus once per poll.
  The roster carries that snapshot and each agent's domains.
  Live `attention.json` adds `focus` and queue-row `domains`, with schema 2 unchanged.
  Radar hides nothing, draws no focus UI and never writes the focus file.
- **Domains without a base stay out of new-project places.**
  `"base": false` also excludes their paths from the repos layer.
  This rule applies with either switch value.
- **The contract fixtures track `2b9e8c9`.** Tests cover all 68 focus/base
  fixture cases, malformed JSON, linked worktrees, remote agents, cached
  domain lookup, merged lists, explicit nulls and unchanged switch-off output.
  The existing test expectations stay unchanged.
- **The focus sandbox runs the production data path.**
  `prototype/focus/run start on` starts `focus-data` with temp XDG folders
  and a recorded SketchyBar stub; `start off` leaves the focus gate off.
  `prototype/focus/run focus Work` writes its focus file by hand.
  `prototype/focus/run absent` removes that fixture file.
  `prototype/focus/run stop` stops only that sandbox.
  The `oss` fixture domain has no base.

The poll snapshot and its agents commit together, without a safe point.
The switch-off export keeps its previous place in the poll.
No new top-level local enters `window.luau`; no stylesheet changes.
The normal read interval is 3 seconds; suspended windows have no time bound.
The isolated checks do not prove real remote-host behavior, an iPhone run,
or a bound while Tern suspends a window.

## Changes in 0.108.1

- **A new window no longer takes a closed window's project.** Tern 0.9.19
  reuses the numbers of closed windows, and Agent Radar keeps each window's
  session projects under that number (`places_v1:<window>`). A new window's
  fresh `Default` session matched the closed window's `Default` session by
  name and showed its project card. `lib/places.luau` now never matches a
  session called `Default` by name; a session with any other name still finds
  its project again after a daemon restart changes its id. Proven in a sandbox
  (Tern 0.9.20): window 2 closed, a new window took number 2 and its `Default`
  session showed the old project; first sessions are named `Default`, later
  ones get random two-word names. Tests: `tests/places.test.luau`.

## Changes in 0.108.0

- **A form answers in one go** (user, 2026-11-13: "pass the whole ask …
  do the validation in radar, then pass responses back in one shot").
  The card no longer sends a form's taps to omp one by one: it keeps its own
  answers (`lib/form_answers.luau`, which takes over from `lib/eager.luau`),
  checks them at Submit as omp does, and sends the fields it changed as one
  record. The window brings omp's form to them step by step, reading the
  pane between steps, and presses omp's Submit (`Ask.converge`,
  `lib/actions.luau` `act_form`). Notes on a form's options stay on the card
  until Submit too: no round trip, no flicker, no empty second field. The
  per-tap form payloads, the copy's chains, settling and the Saving
  overlay's form branch are gone. Probes 1 and 2 against a real omp 18.20
  and the plan are in `dev/research/ask-one-shot/`.
- Verified in a sandbox with a real omp 18.20 (haiku): from the card's
  keys, a radio, a select, two checks, a required text field, a multi-line
  field and a note on the picked option, sent at Submit; omp received them
  all and the note. Tests: `tests/form_answers.test.luau`,
  `tests/ask.test.luau` (`Ask.converge` on captured trees),
  `tests/actions.test.luau` (`act_form`), `tests/fixture_forms.test.luau`
  (the whole flow against the fixture's form). Not yet tried on the phone.

## Changes in 0.107.12

- **A saved note shows under its option at once, and its field does not
  come back empty** (user, 2026-11-13: "occasionally get a clash if I add,
  edit fast and save - then get a second prompt, now the note is empty").
  The record that opened omp's note waited for the list to show omp's note
  step; a fast save opens and saves the note between two reads, so the
  list never showed it, and the card kept the note's field open for up to
  `answer_wait_s` (15 s), emptied by the save's ack. In the slower order the
  field also showed empty between the ack and omp's options. Now the save
  ends that record, the field closes, and the options show the new note at
  once, over lists that do not show it yet, until omp's list does (or 3 s
  after the ack; a refused save shows the list's dialog again):
  `lib/saving.luau`, `tests/saving.test.luau`. A note reopened while its
  text is still on its way says so (`the last note is still on its way`):
  its field would hold that text, which the ack clears. Sandbox, `busy6`:
  `n`, text and `⏎` with no pause closed the field within 0.25 s, the note
  showed under its option and stayed; `n` 0.6 s after the save opened the
  field holding the note.

## Changes in 0.107.11

- **A note sent before omp's note opens goes in, not refused** (user,
  2026-11-13: "on one occasion i got 'not sent: the agent changed'").
  Typed fast after `n` or the pencil, a form note's text went as a form
  tap: the card's copy named the tab it was on (`expect`), and the window
  refused it once omp showed its note step. Now the text of a note or an
  answer of your own still on its way names the step it is for (`note`,
  `custom`), skips the copy, and waits in the window until omp's field
  opens (`lib/actions.luau`, as an eager tap waits; WAIT_S, 4 s).
- **A refused answer says why**: the draft shows `not sent:` and the
  window's reason (`the question changed`, `omp's own field is not open`, …),
  not the generic `not sent: the agent changed`.

## Changes in 0.107.10

- **A form option's saved note reaches the card** (user, 2026-11-13: "no
  note under option, and none persisted on reentry"). omp saved the notes,
  and the window read them (0.107.7), but two steps dropped them: the
  window's change key (`WModel.key`) left notes out, so a saved note wrote
  no new list, and the block's list reader (`lib/model.luau`) rebuilt each
  form field from its known keys and dropped `notes`. Both now carry them
  (`tests/model.test.luau`). The card then shows the note under its option,
  and the pencil or `n` opens the field holding it.

## Changes in 0.107.9

- **A form's options have their note pencil, as a plain ask's do** (user,
  2026-11-13: "i cant add a note on mobile. previously there was an
  edit/note button on each response option?"). 0.107.2 gave form notes only
  to the `n` key, which a phone has none of. Each form option now sits in
  its note field, with the pencil and its saved note; a tap opens omp's
  note on that option. While omp's note step is open the card's field stays
  in its field's group (`ui.answer_input.group`), so the tapped editor keeps
  its path and the phone its keyboard. Sandbox, `form` at 390 × 844: each
  option showed its pencil, and a tap opened `your note on Beta…` (the
  fixture takes no form note, so the note itself was not saved there).

## Changes in 0.107.7

- **A form's notes show under their options, and a note opens with what
  it holds** (user, 2026-11-13: "when i add a note, enter, then press note
  again on the same input its blank … the notes should show below the
  response option"). omp 18.20 writes a form option's note in its row's
  detail ("  ✎ " and the note, or "  ✎ draft · " while the option is not
  picked); the card now reads it (`C.FormField.notes`, by option number as
  a string), keeps it in its copy of the form, and shows it under the
  option as a plain ask's note. `n` (or a note's pencil) opens the card's
  field with the option's note, as omp's own editor opens.
- **A dialog not read yet says `loading the question…`** for its first 6 s
  of waiting, not `answer in its pane` (the user: "i still see 'answer in
  pane' as the ask loads"). After that, an unread dialog still says where to
  answer it.
- Sandbox, `busy6`: a note sent from the card showed under its option, and
  a second `n` opened the field holding it. Form notes: tested on trees
  built from the `choice` capture (`tests/ask.test.luau`).

## Changes in 0.107.5

- **A form note names its option at once** (user, 2026-11-13: "Add a
  note on …" then "Add a note on Three"). Until omp's note step showed, the
  card looked the option up in a plain ask's options, which a form has
  none of. The answer now keeps the note's field, and the label comes from
  that field's options.
- **`esc` before omp's note opens closes the note, not more** (the user: "if
  I hit esc during that pause, it escapes the card, not the note"). The
  editor's `esc` took omp's field as open only once the list showed it.
  Now `esc` on a note or Other… still on its way closes the card's field at
  once, marks the answer `cancel`, and the back goes as soon as the list
  shows omp's field (roster.luau `adopt`), with the options shown
  meanwhile. Sandbox, `busy6`: `n` then `esc` with no pause closed the note
  and it did not come back.

## Changes in 0.107.4

- **A form note no longer flickers** (user, 2026-11-13: "a little
  flicker", after 0.107.3). The card recorded a note on a form's option
  as a form tap, which ends at its ack, so the card's note field went
  between the ack and the list that shows omp's note: field, options,
  field. A note now waits for omp's note step, as a plain ask's note does.
- **`esc` closes the note at once** (the user: "esc has a delay"). The card
  kept omp's note until the next list. It now shows the options the note
  opened from as soon as the back goes (`back_to` on the answer), and keeps
  them over a list that still shows the note, until omp shows its options.
  Sandbox, `busy6`: the open note was gone within 0.1 s of `esc`, the
  dialog keys' cursor in place. A form note was not tried in the sandbox
  (the fixture has none).

## Changes in 0.107.3

- **`esc` closes a note without saving, as omp's own `esc` (Keep) does**
  (user, 2026-11-13: "is there a keyboard way to exit the note without
  saving?"). In the card's field for a note or an answer of your own, `esc`
  closes omp's field, empties the card's field and goes back to the options;
  with the dialog keys on, the cursor stays on the option. A reply's `esc`
  still only leaves the editor.
- **A note on a form option no longer flickers** (the user: "there's a lag
  and flicker after pressing n"). The note drops the card's copy of the
  form for omp's dialog, whose question can be worded otherwise; the card's
  field held the copy's question, lost its key and moved. It now holds the
  question the card shows after the swap, and the dialog keys' cursor keeps
  its place by the form's tab number, not its words. Sandbox, `busy6`: the
  note field showed 0.4 s after `n`; `esc` went back to the options with the
  cursor on the noted option. A form's note waits for omp's answer as
  before (one round trip).

## Changes in 0.107.2

- **`n` notes a form's option too** (user, 2026-11-13: "`n` for note
  didn't do anything", on an ask with radios and checkboxes). omp 18.20's
  HTML form takes a note per option (its `n` and Note button), which
  0.107.1 only sent for a plain ask. Now `n` sends omp's Note action on the
  row under the cursor (`lib/ask.luau` `plan_form`, payload `note`), and the
  card reads the form's open note (text role `omp.ask.note` "Note for …",
  its editor, Keep and Save) as the note step: the card's note field opens,
  its send fills the editor and presses Save, `back to the options` presses
  Keep. Tested on a tree built from the `choice` capture and omp 18.20's
  form code (`tests/ask.test.luau`); not yet tried against a live omp. The
  card does not yet show a saved note on a form's option.

## Changes in 0.107.1

- **`n` in a dialog with the keys notes the option, as in omp** (user,
  2026-11-13: "`n` opened the new agent pane"). Every other letter does
  nothing while the dialog has the keys; `1` `2` `/` `,` `?` stay the
  view's. The dialog's button (Next, Submit, Show) shows the Return key
  setting's send key (`⏎`, or `⌘⏎`) while the dialog has the keys, not
  `⌥⏎`. Sandbox, `busy6`: `n` opened the note on Beta; the Review's
  button read `submit ⏎`.

## Changes in 0.107.0

- **A dialog answers from the keys, as omp's own does** (user,
  2026-11-13: "the same behaviour as a normal response"). `⇥` on a card
  that shows a dialog gives it the keys, as `⇥` opens a reply. A cursor
  outlines one option: `j` `k` `↑` `↓` move it, `space` picks, checks, or
  opens the field of your own, and the Return key's send key sends. The
  setting decides that key as for a reply: `⏎` when Return sends, else
  `⌘⏎` (the auto setting differs between a Mac pane and a touch pane).
  `h` `l` `←` `→` (and a form's `⇥` `⇧⇥`) go to the previous or next
  question with a select on omp's question tabs, the Review last; a form's
  card moves at once (`lib/eager.luau`). `esc` gives the keys back. `⌃1–8`
  and `⌥⏎` still work. The keys go back to the view when the dialog goes.
  Tested: `tests/ask.test.luau` (the tab select against a real omp
  dialog's tree), `tests/eager.test.luau`, `tests/route.test.luau`. Not yet
  tried against a live omp, nor on the iPhone.

## Changes in 0.106.3

- **The open card no longer moves at the end of an undo time** (user,
  2026-11-13: "yes do it"). The undo line was shorter than the header slot
  that the needs-you lane keeps under an open card that is not the last
  (38 px against 48 px on the phone, 34 px against 36 px wide). The lane's
  scroll end was short by the difference, so the open card sat that much
  lower through the undo time, then jumped up when the line went. The undo
  line is now as tall as that slot (`cards.css`, `.ar-card.is-held`), so the
  card stays in its place: sandbox, `busy6`, close of the last card, top 125
  on the phone and 197 wide at every sample. Not yet seen on the iPhone.

## Changes in 0.106.2

- **A close of a lane's last card no longer leaves the next card hanging
  off the bottom** (user, 2026-11-13, on the iPhone: "once the undo banner
  underneath disappeared, the new active card spilled off the bottom
  edge"). The open card's first and last marks (its height in the
  carousel) counted the closed card while it folded away, so the card kept
  room for a header below that was no longer there. When the fold ended, the
  lane's scroll end came up and the card sat 38 px lower. When the list
  dropped the agent, the card got its full last-card height and ran 56 px off
  the lane (sandbox, phone 390 × 844, `busy6`: top 181 instead of 125). A
  leaving card is now no neighbour for these marks, so the card takes its
  full height in the same render that places it. A close still in its undo
  time keeps the room for its undo line. Seen fixed in the sandbox for the
  lane's last and first card; not yet seen on the iPhone.

## Changes in 0.106.1

- **The keyboard-down guess is gone** (user, 2026-11-13, on the iPhone:
  "field remains active with keyboard down, and tap on card content brings
  the keyboard back. not offensive to me"). 0.105.0's resize hook was to
  leave the reply field when the pane grew a third taller at the same width,
  for a drag on a row that puts the keyboard away with no event. It never
  left the field: in the sandbox Tern called no `resize` while the phone
  shell changed height (`cx` stayed 48 × 24), and on the iPhone the field
  stayed in use. Nothing tells the plugin about that drag, so the behaviour
  stays as it is, now on purpose: the field stays in use with the keyboard
  down, a tap on the card text brings the keyboard back with the draft, and
  a tap on the card header leaves the field. Nothing on screen changes.

## Changes in 0.106.0

- **No warm or cold tags on card headers** (user, 2026-11-13: "remove the
  warm/cold badges from radar card headers"). The idle lane's first card of
  each tier, its open card and a snoozed card no longer carry a `warm` or
  `cold` tag at the right of the header. The cache line marks a warm card,
  the rail's gap marks where the cold tier starts, and the Mac lane header
  still says the open card's tier (`2 of 6 · idle`). A snoozed card's
  corner is its × alone. Sandbox (baseline, 1280 × 860): the idle lane's
  first card has no tag.
- **The context line matches omp's own line** (user, 2026-11-13: "make
  sure radar shows accurate ctx indicator, even when the omp session may
  auto compact on idle"). Three changes:
  - The card reads omp's own composer meter first when Radar read the pane
    in the last 6 s, and the feed only for a pane with no fresh read. A
    probe (omp 18.20.0, haiku) found the gap: after `/shake` ("Shook 3 tool
    results (~40600 tokens freed)") omp's line said 31.7 % while the feed,
    and so the card, still said 72.3 %, because `/shake` sends no event an
    extension sees.
  - The feed (`omp/tern-radar-feed.ts`) reads the context again at every
    60 s heartbeat, so a pane Radar cannot read is at most one heartbeat
    behind. omp sessions load the new feed when they restart.
  - The line changes colour at omp's own steps (omp tui
    `getContextMeterThresholds`): warning from 50 % or 150K tokens, red from
    90 % or 500K tokens, whichever comes first. It was red only from a fixed
    85 %, so a 1M window at 40 % stayed calm while omp's line was orange.
    The fleet lane's context care card keeps its 85 % rule.

  Idle compaction needed no change: the same probe, with
  `compaction.idleEnabled`, a 1000-token idle threshold and a 60 s idle
  time, compacted 80K to 44K tokens after 60 s idle, and the feed said
  44 % about 4 s later (omp emits `auto_compaction_end` and
  `session_compact` for an idle compaction, and the feed reads the context
  again on both). Sandbox (baseline, 1280 × 860): the working card at 72 %
  of 1M draws its line red.

## Changes in 0.105.2

- **The lane holds still while a reply is typed on the phone** (user,
  2026-11-13, the two faults left after 0.105.0). With the keyboard up, a
  drag on card text that does not scroll moved the whole lane and could take
  the open card's header, the way out of the field, off the screen; the lane
  no longer scrolls by touch while a reply is in use (cards.css), and the
  text keeps its own scroll.
- **A card alone in its lane fits it with the keyboard up.** carousel.css's
  short-window `height: auto` for a first-and-last card beat the reply
  rule, so a lone working card grew 7 px past the lane and the reveal of the
  field put its header 11 px over the lane's top; it now takes the lane
  exactly.

Checked in Tern's phone client (402 × 464, keyboard up): drags on the text
of three idle cards and the lone working card left the header at the lane's
top (was moved to -94 and -150 px) with `softkeys.typing` still true; the
working stream still scrolled inside its card; the lone working card is
382 px in a 388 px lane (was 395); two keyboard up, drag, header-tap cycles
left the open card in the same place. Not checked on the iPhone.

## Changes in 0.105.1

- **A crew card follows the Cache line setting** (user, 2026-11-13: "on a
  crew card the cache line is under the header, even though my setting is
  above - it should be like the others"). At `Top edge` the crew's cache
  line is the card's top edge, open or closed, as on every other card; it
  was always drawn under the crew's title row. The picked member's own line
  draws no second one. Sandbox (`crew-asks`, 1280 × 860 and phone 390 ×
  844): the bar sits on the crew card's top edge, one line per card. Not
  checked on the iPhone.

## Changes in 0.105.0

- **A tap on a card header puts the phone's keyboard away** (user,
  2026-11-13: "its difficult to escape focus", then after the
  `prototype/card-focus` sandbox: "it needs to stay up on scroll so ... tap
  the header should be the escape to drop the keyboard"). While a reply is
  typed, no hidden field lies over any card header any more: a tap on the
  open card's header leaves the field and the card stays open; a tap on
  another card's header opens that card. Both are touches outside every
  field, so the iPhone keyboard goes down. The text keeps its field, so a
  drag there still scrolls with the keyboard up, and a tap on the text
  still keeps typing. A search keeps its header fields. A drag that starts
  on a header now drops the keyboard too. (This release also had the resize
  hook leave the field when the pane grew a third taller at the same width,
  for a touch that drops the keyboard with no event; it never fired, in the
  sandbox or on the iPhone, and 0.106.1 removed it.)
- **Headers far from the open card read** ("the headers themselves are
  darkened on inactive cards a little too much"): every header around the
  open card, and every line of a project card in the projects view, is at
  85 % opacity whatever its distance (was 72, 50 and 35 %); only the size
  says how far it is.
- **The next idle row sits whole above the one row** on the phone ("the
  next card header is slightly blurred under the navbar"): no fade on the
  idle and fleet lanes' next row, the open idle card 6 px shorter, and the
  other lanes' next header fades over its last 8 px instead of 24.

Checked in Tern 0.9.18's phone client (402 × 464, keyboard up): a drag and
a tap on the text kept `softkeys.typing` true; a tap on the open card's
header (idle card, working card, crew head, crew member) made it false and
left the field; a tap on the next row made it false and opened that card.
Not checked on the iPhone.

## Changes in 0.104.0

- **The prompt above an open card's response takes one of two shapes**
  (user, 2026-11-13: "peek uses old scroll up behaviour when response is
  approx one screen height, else peek is a few lines truncated, tap to
  expand (like thinking)"; 0.102.0 had no jank but no peek either). A
  response of 16 lines or fewer at the phone's width opens at the end of
  its text box, so the whole response shows with the prompt's foot at the
  top edge, one scroll up. A longer response opens at its top with the
  prompt cut to three lines and a chevron after its time; a tap on the
  bubble opens it, another cuts it again (`ui.folds`, as a thought). Lines
  are counted at the phone's width, so on the Mac's wider cards a response
  of that length usually fits whole with its prompt above it. The roster
  no longer reveals an anchor after the prompt: a `"start"` reveal also
  scrolls the lane, which jammed the open card (0.100.5-0.101.3). It sends
  one `scroll` op to `"end"` with the card's first frame, which moves that
  text box alone. Proven in a fixture sandbox (Tern 0.9.18): on the phone
  the bubble is already cut at the top in the card's first open frame and
  the header never leaves the screen; on the Mac five steps 180 ms apart
  show no jam and no content jump; a long response opens with the cut
  bubble (71 px), and a click opens it (158 px) and cuts it again. Not
  checked on the iPhone.

## Changes in 0.103.0

- **The send controls draw Tern's `send` icon** (user, 2026-11-13: "i want to
  replace the up arrow on all send buttons with the tern send icon"). The
  reply field's round button, the glyph that breathes while a reply goes and
  rises at `sent`, the card-state glyph of a send on its way, the dialog
  button's wait glyph and the new-agent form's start button all draw the
  paper-plane `send` glyph instead of `arrow-up`, which keeps its other
  meanings (move up, bring back, the carry line). Proven in a fixture
  sandbox: the reply button and the start button show the paper plane
  (shots of both); tests pin the glyph name.

## Changes in 0.102.0

- **The peek's reveal order is 0.100.4's again, restored** (user,
  2026-11-13: "peek was working for non-handoff responses prior to your
  work. so something seems to have gone awry in your work. maybe you made
  wrong inferences at an early point"). 0.100.5 flipped the order — the
  card's place before the anchor — on a sandbox reading that was wrong:
  the anchor first makes the peek land with the card's FIRST paint (no
  scroll after the open), and the place one frame later returns the lane
  within a frame, exactly as 0.100.4's comment already said it did
  ("sandbox, 2026-11-09"). The chain 0.101.1–0.101.3 built on the wrong
  reading — the anchor 120 ms late, a corrective place after it, a
  content-height gate — is gone, and with it the late place that also
  moved the open card off the carousel's own end position (the user:
  "card position not vertically central", "cards too tall so the bottom
  can't be read"). What stays of 0.100.5 is its real fix: the crew card's
  anchor names the picked member, so a crew card opens at its member's
  response too. Verified in the sandbox (2026-11-13, frame captures): the
  peek is in the card's first frame — the prompt bubble never shows whole
  then jumps; a step to a short card moves nothing; the open card's
  position holds at +800 ms; four quick steps 90 ms apart end settled
  with no jam (tern-bug-notes item 30, corrected).

## Changes in 0.101.3

- **Switching cards no longer jams the open card at the lane's top**
  (user, 2026-11-13: "switching cards still occasionally gives a janky
  movement of the card to the top and back down, especially when moving
  quickly on the phone"). A `"start"` reveal aligns its target at the start
  of every scrollable ancestor, so the peek's anchor scrolled the card's
  text AND the lane, and the card sat jammed at the lane's top with its
  header cut until the next reveal put it back. Three changes: the anchor
  is skipped outright on a card whose text box shows all of its content
  (the estimate overcounts, so a skipped card truly fits — the peek is a
  no-op there anyway); the corrective place follows the anchor 60 ms
  later, one frame of jam instead of four; and every reveal timer checks
  the open card it was armed for still owns the open, so a quick step
  never fires the card you just left (sandbox, 2026-11-13: quick steps
  over short cards show no movement at all; a long card, a crew member
  and a narrow window all keep the peek; tern-bug-notes item 30).

## Changes in 0.101.2

- **The phone opens in its own layout again** (user, 2026-11-13: "when i
  first open i mobile i see a desktop view with three tiny compressed columns
  for about 10s - a major regression"). 0.101.0 drew every width from the
  pane's size, which the host learns from Tern, and when the iPhone takes the
  pane the host keeps the Mac's size until its next render (in a sandbox the
  first frame after a wide window turns into the phone client shows the wide
  layout; on the iPhone it lasted about 10 s). The `@media` blocks are back
  as they were in 0.100.6, so each device lays the roster out for its own
  window at once. The pane classes now only add the 1100 and 900 px layouts
  to a pane that narrow in a wider window (`pw-1100`, `pw-900`; a generated
  copy of each such block, `tools/pane_css.py`, checked by
  `tests/styles.test.sh`), so a roster beside a shell still shows the two
  stacks. A pane narrower than 640 px in a wide window now shows the two
  stacks, not the one row (0.101.0 gave it the one row; 0.100.6 the wide
  layout). Styles as loaded: 227881 bytes.
- **The carousel on the phone** (the user: "the carousel isn't doing next/prev
  smoothly any more"): not reproduced. In a sandbox's phone client, frames of
  pip taps (next, next, back) change the same way in 0.100.4, 0.100.6,
  0.101.0, 0.101.1 and this release: one roll over about six frames, then
  still. The likely link to 0.101.0 [not proven]: the Mac and the iPhone
  share the pane and its size, so with every width read from the pane the
  phone could get the wide layout in the middle of a step; with `@media` the
  phone's layout cannot change that way. If a step still janks on the
  iPhone, it is not the layout.
- Checked in fixture sandboxes: after a 1728 px window turns into the
  phone client (402 × 874) the first frame shows the phone layout, as in
  0.100.6 (0.101.0's first frame was the wide layout). The rects of the
  lanes, cards, one row, dock, rail, sheets (settings, keys), the new-agent
  form and the projects view at 1280 × 860, 1060 × 860, 900 × 860, 760 ×
  900, 600 × 900, 1280 × 470 and in the phone client at 390 × 844, 402 ×
  464 and 874 × 402 are the same as 0.101.1's (379 lists); against 0.100.6
  only the split differs (two stacks, not four columns) and the open card
  at 1280 × 860, which 0.101.1 places 44 px lower (its reveals, not the
  layout). Not checked on the iPhone.

## Changes in 0.101.0

- **The layout follows the roster's pane, not the window** (user,
  2026-11-12: "isn't it correct that responsive layout should adapt to pane
  size, not window size? test if it helps"). Tern's `@media` sees only the
  window, so a roster beside a shell in a 1728 × 1050 window (835 px) got the
  four columns of a wide window: the context card's text one letter a line,
  the key hints cut. Now it gets the two stacks, as an 867 px window does,
  and at 404 px (a third pane) the one row and one lane of a narrow window.
  The roster puts its pane's width classes on the root of the main view, the
  dock and the sheets (`pw-wide` over 136 columns, `pw-1100` at 136 or
  fewer, `pw-900` 111, `pw-640` 77, `pw-520` 62: the columns a full tab has
  at those window widths, 7.8 px a column at Tern's default font), and every
  `@media (max-width: …)` block is now the same rules under
  `:where(.pw-…)`, which adds no specificity, so each rule keeps its weight
  and place (`tools/pane_css.py`; `tools/carousel-css.py` writes the
  carousel's through it, and its wide layout now sits under `pw-wide`, so
  the two stacks no longer undo it). Heights stay `@media (max-height:
  500px)`: the phone's keyboard changes them, and CSS sees that before a
  render. One rule stays on the window: the one that drops Tern's own
  region padding on a phone. The classes change one render after the pane
  does (a split, a closed pane and back to a full tab were checked).
- Styles as loaded: 218777 bytes (217800 before): the class conditions cost
  the bytes the carousel's undo saved.
- Checked in fixture sandboxes, this release against 0.100.4: the rects of
  the lanes, cards, one row, dock, rail, sheets (settings, keys), the
  new-agent form and the projects view are the same at 1280 × 860, 1060 ×
  860, 900 × 860, 760 × 900, 600 × 900, 1280 × 470 and in the phone client
  at 390 × 844, 402 × 464 and 874 × 402 (270 rect lists, no difference);
  `tools/shots.sh` and its steps differ from 0.100.4's run only where two
  runs of 0.100.4 differ (scroll and animation frames). In a 1728 × 1050
  window split with a shell the roster shows the two stacks
  ([shot](assets/screenshots/split-beside-shell.png)), with a third pane (404 px) the one
  row, and closing the other panes gives it the wide layout again. Not
  checked on the iPhone.

## Changes in 0.100.5

- **Show its folder in the Files pane** (user, 2026-11-12: the git block "is
  no use for non-git projects"): a card menu entry that shows Tern's own Files
  pane, the file tree, at the agent's folder. The agent's pane comes forward
  and takes the focus, then the window half runs Tern's built-in `files`
  command (`cx:command("files")`); the Files pane lists the focused block's
  folder, so it shows the agent's. A root pinned in the pane stays pinned, and
  an agent of another window refuses before the view moves (`no Files pane: no
  pane … in this window`). Proven in a sandbox with a real omp agent: the pane
  showed with the agent's folder as its root. Not proven: the phone (the entry
  reaches the Mac's window half from there, as the git block entry does).

## Changes in 0.100.6

- **Only the asker says `from` after an answer** (user, 2026-11-12: "both
  HOME and THUMB show "started by" each other on their radar card"). HOME
  asked THUMB (`expects_reply`) at 13:56:19; the two were one crew while HOME
  waited. THUMB replied at 14:02:44 (`reply_to`, no reply asked), and the
  reply started HOME's turn. THUMB worked on for 77 s. The crew rule did what
  it says: a delivered reply that asks nothing back ends the wait, so the crew
  ended and each agent got its own card. Both `from` marks were true (HOME's
  question started THUMB's turn, THUMB's answer started HOME's), but
  together they read as a loop. An agent that has answered its sender in this
  turn (a handoff with `reply_to` set to the id of the handoff that started
  the turn, or with no envelope id, any message back to the sender since the
  turn started) now drops its `from` mark: the rest of its turn is its own.
  The crew rule and `links_v1` are unchanged.
- Checked with `bash tests/run.sh` (new checks in view_agents; the answer
  check failed on 0.100.4). Not checked in a sandbox: the mark looks as
  before, and only when it shows changed.

## Changes in 0.100.4

- **A side question with no answer says so** (user, 2026-11-12: "the /btw
  response never came through (on the TABS session)"). omp saved TABS's
  `/btw` recap as `complete` with an empty answer, 11 s after it was asked
  while the agent worked; the card showed the question and nothing more. omp
  18.19 runs a side question with the agent's tools and keeps only its text,
  so a reply that is only a tool call or only thinking is empty (which one
  TABS got is not known: omp logs nothing of it). The card now says
  `no answer`; ask again.
- **Follow-ups show on the card.** omp 18.19 keeps a follow-up asked in its
  BTW sheet in the topic's `followUps`; the card read only the first turn and
  read a finished file once. It now shows the latest turn and reads a
  finished file again every 5 s (`Btw.AGAIN_S`). Seen in a sandbox with a
  real haiku omp: a follow-up asked in the sheet, and one added to the file
  while the card was open, both showed.

## Changes in 0.100.3

- **A message after `/btw` goes through** (user, 2026-11-12: "When I use
  /btw in Agent Radar any subsequent message gets a error saying it couldn't
  confirm the message went through and then if I check the actual pane the
  BTW window is still open and blocking the message"). Under Tern, omp's
  `/btw` answer opens as a modal "BTW history" sheet in the pane; Tern held
  a message to the idle agent until the sheet closed, so the card said
  "delivery not confirmed". Every send from the card now presses the
  sheet's Close first, in the same call (`radar.btw_close`, window.luau
  `close_btw`). A running answer keeps running and stays on the card.

## Changes in 0.100.2

- **The left thumb keeps the back arrow on the left** (user, 2026-11-12:
  "the left thumb mode moved the back arrow to the right side of the field.
  back arrows should stay on the left"). The Thumb setting mirrors the one
  row's closed set, but the open row (‹ and the search, and step 1 of the
  new-agent form) keeps its order: back stays at the left of the field.

## Changes in 0.100.1

- **The left rail sits hard against the edge** (user, 2026-11-12: "theres
  a gap between the screen edge and the rail thats larger than the right
  side gap in the opposite mode"). With the left thumb the rail's bar is
  3 px from the block's edge, as on the right, upright, on its side and with
  the keyboard up, and the card gets back its 10 px. Tern 0.9.18 still keeps
  the screen's left 20 px for its back swipe, so the rail reaches 10 px
  farther in: its taps land from x 20 to 42, as before.

## Changes in 0.100.0

- **Icons, one family** (user, 2026-11-12: "improve the icons ... any
  inconsistencies or mixed semantics? and icon upgrades available for a
  more premium look?"; then "land directly after you check the visuals").
  Every mark that was a Unicode glyph is now one of Tern's icons, in the
  stroke of the other controls: the reason and request-group icons on the
  pill and the arrival banner (see the table under **Palette**), the to-do marks (check, chev-r,
  slash-circle, minus, and a ring for pending), the draft and note pens, the
  crew's `tree` (it was ⑂, a git branch's look) and the ask marks' checks.
  `finished` and no reason are a dot.
- **The lane toggle's working mark** (the user: "use the tern loader when user
  is not on working pane and agents are working. else a static variant"):
  Tern's starburst spinner, as a working card's lamp, while agents work;
  the starburst held still (`✳`, muted) at none; on the working lane its
  word, as before. The hold sheet's rows, which take an icon name only, show
  working as `run`. Reduced motion holds the spinner on its starburst.
- **Find on the phone is a round magnifier**, like ＋ and the view switch
  (the user: icons "might look better than text" than `find/filter`); a kept
  filter shows a funnel and its text with its ×. The Mac's pill leads with
  the magnifier (or the funnel) before `find/filter`, as **＋ new agent**
  leads with its plus.
- **One meaning per icon:** `refresh` meant working, a stuck step and the
  settings' Reset; now a stuck step is `octagon-alert`, a long step `timer`,
  and Reset `revert`. `pause` is idle only (waiting is a hand); the idle
  tiers are `sun` (warm) and `pause` (cold), not `timer` and `clock`. The
  view switch's way to the projects is a folder, not `columns` (which drew
  the lanes). The fleet is `stash` (`layers` was also the model option's).
  The palette's settings command is `sliders`, as the row's, and "next idle
  agent" is `pause`, not `check`. The project page's ask-an-agent fix is
  `sparkle`, as the Bases page's ask-your-agent button (`sparkles` is not in
  Tern 0.9.17's icon set). `pencil` and
  `warning` became Tern's `pen` and `warn`.
- Styles room for it with no visual change: some long CSS comments are
  shorter (styles 253881 bytes).
- Checked in a fixture sandbox at 1280 × 860 dark and light, 760 × 900,
  390 × 844 (phone client) and 874 × 402: the `palette` scenario's pills,
  the spinner and the still starburst (`calm`), a kept filter, an answered
  ask mark, the lane toggle's hold, the `landing` banner's icon, and
  `tools/shots.sh`. The reduced-motion rule's frame, applied without its
  media query, holds the spinner on `✳`; the media query itself and the
  iPhone were not checked.

## Changes in 0.99.0

- **A card that comes into the needs-you lane while you look at it is
  easy to see and one thumb tap away** (user, 2026-11-11 and 12, the
  landing prototype, design F with a 6 s hold: "build F/6s, deploy"). Its
  header shows in the colour of its reason (the colour its pill and its rail
  pip have), not in the accent, which still says which card has the keys
  ("currently it's animated with the same active border colour as the
  active card"). A sheen crosses the header, its pip grows and rings twice,
  and a flourish shows its class: fire for omp's question with a warm cache,
  sparkle for a classified decide, tell or sign in, or an offer, a tick for
  done, a shake for failed or stuck ("one coming in warm with a question in
  orange could have a little bit of a fire. Something else might have a
  little sparkle or green tick").
- **The banner** ("a shorter, like half phone width banner that appears on
  the next card header … on the left side it would be above the active card
  and … on the right it would be below"): half the header of the card under
  the open one, left for a new card above the open card, right for one
  below; the header keeps its title and pill in the other half. It shows the
  new card's mark, title and reason and a line that runs out over 6 s; a tap
  opens the card. Both sides can show at once; on one side the oldest shows
  and `+N` counts the others, which follow. With no card under the open one
  the banners hang above the open card's context line (clear of the reply
  field and quick replies); with no card open, at the lane's foot.
- **The next card itself** ("perhaps there should be no split"): a card that
  lands right under the open card gets no banner. Its own header takes an
  edge and a wash in its tone, `new` before its pill and the 6 s line.
- **Tap guard** ("how can we avoid an accidental mispress?"; "should the
  guard be applied to the rail as well?"). A tap does what the screen showed
  half a second before it:
  - While you tap or press keys, a card that would come into the needs-you
    lane keeps its last place until 1 s after the last one (20 s at most);
    the rest of the list comes in at once. So the rail's pips, the headers
    next to the open card and the tab's count hold still under the thumb.
  - A banner shows only after 1 s without a tap, key or card change, and
    its 6 s start then. For its first 0.5 s it takes no taps: a tap reaches
    what is under it. It keeps its card while it shows, and takes taps
    through its way out and 0.3 s after.
  - A banner whose header moves (a step, or a card that lands under the open
    one) or that a field, search or sheet hides waits for a still lane again,
    unless its 6 s are over. When a list change (not your input) moves it,
    its tap area stays where it was for 0.5 s, so a tap already on its way
    opens its card. The right half hides the header's snooze and ×, which it
    would move under the thumb.
  - The banner covers the next card's header row only, also where a wider
    lane shows the card's text under it, and it shows on a crew's card too.
- The projects view keeps the accent slide-in for a new card.
- Styles room with no visual change: comments in nine style files are
  shorter (14.5 KB), so `arrival.css` fits under Tern's limit
  (`tests/styles.test.sh`). `lib/arrival.luau`; tests in
  `tests/arrival.test.luau`; a `landing` fixture scenario (five agents end
  their turns over 35 s).
- Checked in a fixture sandbox (Tern's phone shell at 402 × 874, dark and
  light, signal and multicolour; 1280 × 860 and 760 × 900 dark): each arrival
  of the scenario, the last card open (the banner above the context line) and
  no card open (the lane's foot); scripted taps: eight steps on the rail and
  eight on the headers while a card landed all opened the card aimed at (the
  card came in 1.3 s after the last tap), a tap 0.13 s after a banner showed
  opened the card under it, at 0.65 s the new card, 0.39 s into its way out
  the new card, 0.96 s the card under it. A review found five faults, all
  fixed (three with a test): a moved banner's tap area, a render timer that ran
  before a second deadline in its 50 ms slot, a crew card that dropped the
  banner, a banner that covered half of a taller card, and a held crew
  card counted twice. Not checked on the iPhone, with reduced motion, on a
  real crew, or with a real omp. With the phone on its side the lane shows
  only the open card, so the next card's header and its banner are out of
  view (the pip and the marks still show). On the Mac's one-line header the
  fire's flames are cut at the top.

## Changes in 0.98.0

**Bases are domains.** User, 2026-11-12: "the new agent feature really begs
some form of base or grouping of projects, I think, for most users. The
current flat structure is potentially going to overwhelm or frustrate users
that are used to having groupings in Claude and ChatGPT." A base, the folder
a new project goes in, is now a domain of the shared agent-domains registry
(`${XDG_CONFIG_HOME:-~/.config}/agent-domains/domains.json`, contract version
1 with amendment 1, `~/@dev/agent-domains/CONTRACT.md` at `57d6ddb`), which
the omp side and your own scripts read too. The first path of a domain is its
base. Set up in two places only:

- **The new-project step**: the bases are pills over the name; the one used
  last is chosen, `⇥` (`⇧⇥`) or a tap picks another, and the folder line
  follows the pill. In list mode a **+ folder** pill turns the name into a
  path; `⏎` adds it as a base and chooses it. A path from `/` or `~` is used
  as typed. With no bases at all the step is as before (one folder).
- **Settings › Bases** (`3`): a mode switch. **a list**: one line per domain,
  its name and its base folder as fields (a rename removes the `from` mark),
  the projects and omp sessions it holds, its other paths and the omp side's
  grants and limits, ↑ ↓, a trash with undo, an add line. **a pattern**: a
  small regex dialect (`lib/rx.luau`) over Radar's own walk of the home
  folder (breadth first, 3 levels, at most 2000 folders; no hidden folders, no
  `~/Library`, no `node_modules`, never inside a git repository), checked and
  previewed; `⏎` writes its folders as domains marked `"from": "pattern"`.
  Mode, pattern, description and the base used last are Radar's keys,
  `editors.agent-radar` in the registry.
- **Ask your agent** (both modes) runs your own omp in the background with
  Radar's hidden prompt and your text, and its JSON reply fills the list or
  writes the pattern; **continue in a pane** resumes that session in a tab
  and the page follows the reply file it writes. Round 5 of the prototype
  sent a listing of the home folder, hidden file names included, to the model
  provider; now the run cannot look at the disk: the prompt carries Radar's
  walk with the omp session counts (only folders with a repository or a
  session below them, plus the home folder's own names), omp runs with
  `--no-tools --no-extensions --no-skills --no-rules --no-context-files
  --approval-mode always-ask`, in an empty folder of Radar's data folder, with
  an overlay that makes `/` a restricted folder (so the user's MCP tools,
  which stay listed, need an approval print mode cannot give), and ages are
  days, so the prompt is the same all day. Your text goes after `--`, and
  each `@` that omp would read as a file mention (at the start, or after a
  space, a bracket or a quote) gets a word joiner before it: omp reads an
  `@path` in a message into the prompt even with `--no-tools`. Capped at 120 s and $0.25. One real
  run on the user's home (sandbox, temp registry): 10 s, $0.058, one request, no
  tool call, the session file lists no built-in tool.
- **Writing** follows the contract: only domain names, `paths`, `from` and
  `editors.agent-radar` change; every other key (and the key order) is
  written back as found (`lib/ojson.luau`). `tools/domains-write.sh` takes the
  lock (`mkdir`, its pid, 2 s of retries, a dead pid's lock removed through
  `.lock.break`, never by age), checks the file is still the text Radar read
  (else Radar reads and changes again), and renames a temp file from the same
  folder over it. A held lock shows its reason under the row. `"owner":
  "hand"`, another version or text that is not JSON: read only, with why.
- **Seeding**: the old **New projects folder** setting and `AGENT_RADAR_ROOTS`
  show as pending bases until your first change writes them (named after the
  folder, `"from": "seed"`) and `editors.agent-radar.seeded = 1`; a domain you
  delete never comes back. Radar does not import `~/.omp/agent/domains.yml`
  (the agent-domains CLI does).
- **The repos layer** reads every domain's folders.
- General's **New projects folder** row is gone (Bases replaces it); a saved
  value is now only a seed.
- Launch does not change: omp resolves the domain itself.
- Tests: `tests/domains.test.luau` runs every case of the vendored
  `which.json` (25), `registry.json` (11) and `seed.json` (11)
  (`tests/fixtures/agent-domains/`, commit in `CONTRACT_COMMIT`);
  `tests/domains_file.test.luau` and `tests/domains_write.test.sh` cover a
  live lock, a dead lock, a change between two reads, `owner: "hand"`, the
  seed marker and the sandbox guard; the real
  `~/.config/agent-domains/domains.json` is checked untouched. A sandbox
  (`AGENT_RADAR_FIXTURE`) uses the registry only when `XDG_CONFIG_HOME` is a
  temp folder, and `AGENT_RADAR_BASES_HOME` may give it a fake home.
- Not proved: the phone (a Mac window in Tern's phone shell); continue in a
  pane in this release (the verb and command are built; the pane run was
  proven in prototype round 4); a symlinked registry (tern.fs reads it as not
  readable, so it shows read only).

## Changes in 0.97.1

- **New default actions reach saved lists** (user, 2026-11-12: "is there
  any way we can maintain this … with users with custom lists?"). The
  settings now record which revision of the defaults the saved list knew
  (`actions_rev`); a list from before gets each later default once, after
  the default before it (else at the end), unless it has that button text
  or prompt already. A default removed after that stays removed.
- **advise** is now **advise me**: it reads as what you say to the agent,
  as **you decide** does.

## Changes in 0.97.0

- **Close with an undo, not a sheet** (user, 2026-11-12: "prototype a
  version that closes without a confirmation prompt, but instead shows an
  undo toast/banner momentarily"; of the prototype's designs, "I prefer B";
  "6s"; "maybe only the working lane should have a confirmation prompt").
  The × (and `x`, and the menu's close) on a card in needs you, idle or
  fleet folds the card at once to one line where it was: its title and
  **Undo** over a line that drains for 6 s. The next card opens. Nothing goes
  to the window until the 6 s end; Undo (the button, `u`, or ⌘Z while no
  field has the keys) sends nothing and opens the card again. Closes in a
  row share one clock that each close and undo start again, so five closes
  and five undos send nothing, newest back first. A held card is out of
  `j`/`k`'s order, and an undo clears a search that hides it. A working
  agent, a background agent, a crew's card and the projects view keep the
  close sheet. A roster that reloads within the 6 s drops its held closes
  (the agents stay open).
  `lib/close_undo.luau`; tests in `tests/close_undo.test.luau`.
- **`x` closes in every lane; `X` is gone** (the user: the idle lane's shift+x
  "should be the same as the other lanes"). `x` was the needs-you lane's
  close and `X` every other lane's.
- **Counts drop a card on its way out** (the user: "drop held cards from the
  counts too"). A lane's count, the open card's `N of M`, the phone's lane
  toggle and the idle lane's rail drop a held or folding card at once and
  take it back on an undo (`Model.settled`).
- Checked in a fixture sandbox at 1280 × 860 and 402 × 874 (phone shell):
  `x` on a needs-you card (count 7 → 6, `1 of 7` → `1 of 6`, rail 7 → 6),
  `x` in idle (idle rail 3 → 2, `u` back to 3), ⌘Z, the working card's `x`
  (the sheet), and a held close sent 6 s later. Not checked on the iPhone or
  with a real omp.

## Changes in 0.96.0

- **Yes and no only where they answer** (user, 2026-11-12, after "yes" to
  a question that asked to keep or remove a link). The classifier now says
  what answers each request (`answer`: `yes_no`, `choice` or `open`; a new
  field in its schema, which keeps the categories as they were). One
  request that is a pick between options hides **yes** and **no** and
  shows two new defaults in the new state **choice**: **you decide** ("You
  decide: pick the option you recommend and go ahead.") and **advise me**
  ("Which option do you recommend, and why? …"). One open question shows
  neither. A request with no `answer` (the phrase rules, a turn classified
  before 0.96.0) keeps **yes** and **no**. Checked with the
  default model (GLM 5.3) on 10 one-request turns written for the check:
  10 of 10 answers as expected (4 yes or no, 4 choices, 2 open), the
  categories unchanged. This is not the 400-turn study: the study found
  that the kinds cannot tell a permission from a choice, so a wrong
  `choice` on a real turn is possible.
- **The asks tray** (0.95.1): one request marked in the reply has no tray
  (the bar's yes answers it); with more, the tray is folded until the
  first tap on a mark, and its head says "3 questions (1 answered):".

## Changes in 0.94.3

- **The rail drops a leaving card's pip at once** (user, 2026-11-12: "the
  rail pills don't update immediately"). A card that folds away (a close
  you confirmed, or a dismissal of a card that is not open) kept its pip
  until the next list moved it on. Now its pip goes as the card folds, and
  it comes back with the card when the act is refused. The open card keeps
  its pip while a dismissal folds it, since the rail shows only with an
  open pip. Checked in a fixture sandbox at 1280 × 860 by counting the
  needs-you rail's pips: a close went from 6 to 5 at the confirm, and a
  dismissal of the open card kept 7 until the list showed 6 (no blink).

## Changes in 0.94.2

- **A closed card leaves at once** (user, 2026-11-12: "a slight delay on
  closing before the card disappears"). The card stayed until omp had
  exited and the next list dropped the agent. Now the confirm in the close
  sheet slides the card out as a dismissal does (`is-leaving`), and the
  next card opens then, not at the window's answer (0.94.1). A refused or
  failed close brings the card back, and the dock says why; the card shows
  again also when 4 seconds go by after the window's `done` with the agent
  still listed. Checked in a fixture sandbox at 1280 × 860 (a shot 150 ms
  after ⏎: the card already gone and the next one open, for a middle and the
  last needs-you card and an open working card); not checked with a real
  omp, on the iPhone, or with a refused close.

## Changes in 0.94.1

- **Closing the open card opens the next one** (user, 2026-11-12: "the
  next card in the queue should automatically become active" after the
  close ×). The window's `done` for a close used to clear the open card, and
  it comes before the list drops the agent, so the selection moved on but no
  card was open. Now, in the agents view, the card nearest the closed one in
  its lane opens at that answer (the next one, or the one above when it was
  the last), as after a dismissal. A crew member's close already showed the
  crew's next need. The projects view still closes the card in place. Checked
  in a fixture sandbox at 1280 × 860 (`x` then ⏎ on a middle card, the × then
  ⏎ on the last one) and 390 × 844 (a crew member's ×); not checked on the
  iPhone or with real agents.

## Changes in 0.94.0

- **A widget for Tern 0.9.17's widget bar**, `agent-radar/queue`: the
  queue's length, its head with its reason and the head's cache minutes
  (`4 need you · W3 dialog · 4m`), a ring of the head's warm cache life, the
  error tone for a failed turn in the queue, and a click to the head. See
  [The widget](guide/widget.md). The status segments are unchanged.

## Changes in 0.92.0

- **A setting for the new projects folder** (user, 2026-11-12: "yes add
  it"). General settings has a last row, **New projects folder**: a text
  field for `~`, a path from `~/` or a full path (trailing slashes go; any
  other value is refused with its reason under the row and not saved). A
  plain name in the new project field goes there, and the repos layer reads
  that one folder. With the row empty, the first folder of
  `AGENT_RADAR_ROOTS` counts, else the home folder; the row says which
  (`now: ~ (the home folder)`, `now: ~/@dev (from AGENT_RADAR_ROOTS)`,
  `now: ~/@dev (set here)`). It is `project_root` in the `settings` kv
  value, shared by every window. A sandbox still makes new projects in its
  own folder under /tmp.

## Changes in 0.91.2

- **A new project goes under the home folder** (user, 2026-11-12: "new
  projects in radar default to @dev, which should only be for me. default
  to home folder"). With no `AGENT_RADAR_ROOTS`, a plain name in the new
  project field makes `~/<slug>`, not `~/@dev/<slug>`, and the repos layer
  reads git repos one level under the home folder. Set
  `AGENT_RADAR_ROOTS` in Tern's environment to keep another root.

## Changes in 0.91.1

- **yes sends `yes`** (user, 2026-11-12: "does it make more sense to
  remove the guess chip, and have yes quick reply always just be
  \"yes\"?"). The default **yes** sends `yes`, not
  `Yes, go ahead: “<question>”`, so the button sends what it says, and the
  `guess` chip is gone. `{ask}` is gone too: a saved **yes** with 0.91.0's
  prompt sends `yes`, and any other action loses the placeholder with the
  colon or dash before it.
- **Yes and no stay off for two or more requests** whether the marks are
  on or off and the card is open or closed: before, they left the row only
  while an open card drew marks.

## Changes in 0.91.0

- **Quick actions** (user, 2026-11-11, after the quick prototype: "card a,
  settings p", "add your recommendations"; then "what happened to that?"
  about the parts 0.90.0 left out). The four quick replies and three steer
  chips are one list of actions: each has a button text, what it sends,
  the states it shows in, and for text how it goes to a working agent (now,
  as a steer, or after its turn through omp's follow-up queue). A card shows
  the actions whose states hold, in one row that scrolls sideways; a chip on
  a button's corner flags `btw`, another command, `steer`, a clock for a
  send that waits for the turn's end, or `guess`. 12 defaults, several from
  Anthropic's "Prompting Claude Fable 5.2". See **Quick actions** under the
  card. The Replies page is settings P: what a card shows in each state,
  then one line per action with `↑` `↓` (and `⌥↑` `⌥↓`), a trash with
  undo, **defaults**, and in the edit the states as chips, omp's notes on a
  command and an ⓘ. 0.90.0's slots migrate once (the defaults, then each
  slot you changed).
- **Yes and no step aside for the marks:** a card that marks two or more
  requests on its reply leaves out the actions that show only when it asks.
- **`{ask}` never agrees to half a sentence:** the classifier's quote, cut
  at the list's 160 characters, ends at its last sentence end, or the
  action goes without it. A question the phrase rules found goes without
  the quote too, marked `guess`.
- **The feed lists omp's extension and skill commands** (`commands`,
  omp/FEED.md), and the list carries their union, so the settings warn when
  an action sends a command no omp here lists. omp's API leaves out command
  files, so the warning says one may still add it. A running omp loads the
  feed's new field after a restart.
- **Long reply** reads the feed's whole length of the final message
  (`turn.last.final_chars`), not the card's message that the list cuts.
- **Styles room:** about 15 KB of CSS comments shortened and three dead
  rules removed (no visual change; compared pixel by pixel in a fixture
  sandbox), plus the old slot rows' rules. The styles total about 252 KB,
  under the test's 8 KiB margin again.
- Checked in a fixture sandbox (scenario `actions`, one agent per state):
  Mac dark, the phone size and the phone client; the sends (⌃1 "yes" with
  its quote, "then test" to omp's queue, `/handoff` held for the turn's
  end); the Replies page's edit, states, save, trash and undo, `⌥↑` `⌥↓`
  and defaults; the classifier off. Not tried: the iPhone, and a real omp's
  answer to each action.

## Changes in 0.90.0

- **What a reply asks, marked on it** (user, 2026-11-11: "draw the
  questions onto the actual model response … The user can tap it and that
  opens a little pop-out to answer"; "build it. gated in settings, default
  on (if classifier is on)"). The open card marks each request the
  classifier found where the reply says it, with a numbered badge; a tap
  opens its answers in a small card under the mark, and a pick writes a
  numbered line into the reply field, which goes only when you send it.
  The requests leave the card's top for a tray over the bar (how many,
  how many answered, next ›, your call on all, and those the reply does
  not hold word for word). New setting **mark what a reply asks**, on by
  default, and only while the classifier is on. The window now keeps the
  classifier's `need`, `required` and `only_user` for each request (it
  dropped them). See **What a reply asks, marked on it**. Built from the
  quick-actions prototype (branch `prototype/quick`, rounds 7 and 8).
  Checked in a fixture sandbox, Mac dark and light and the phone size;
  not on the iPhone.
- An open settings sheet saved before a reload comes back only when the
  settings have the same rows: the new row moves every row after it, and a
  quick reply's edit restored by its old row number would have saved into
  another slot. A sheet saved by an earlier version closes once.
- The styles total 258,896 bytes: under Tern's limit of 262,144, but
  `tests/styles.test.sh` keeps failing on its 8 KiB margin, as it did on
  0.89.6 (254,807 bytes).

## Changes in 0.89.6

- **The active card's cache bar is full height again** (user, 2026-11-11:
  "the indicator line is now too thin"). 0.89.5's 2 px ring covered the top
  2 px of the 4 px bar. With the cache line on top, the active card's bar now
  sits under the ring, and its header moves back up behind the bar, so the
  header does not shift. The bar is 4 px on every card. Checked in a fixture
  sandbox, dark and light, at 1728 × 1050; not on the iPhone.

## Changes in 0.89.5

- **The active card's ring is one line** (user, 2026-11-11: "the prior
  error is back now. youd need to zoom in to see the double border"). The
  ring was two 1 px lines: the card's border and a line laid inside it
  (`::after`). On straight edges they met with no gap, but each corner drew
  two anti-aliased arcs with a dark seam between them. Now `::after` draws
  the whole 2 px ring and the card's own border is clear (the fill stops
  inside it). This was on every active card since 0.86.0. Checked zoomed in
  a fixture sandbox, dark and light, at 1728 × 1050 and 390 × 844, with the
  cache line under the title and on top; not on the iPhone.

## Changes in 0.89.4

- **The active card's cache bar looks like a cache bar again** (user,
  2026-11-11: 0.89.3 tinted the bar's track the ring colour, so the empty
  part became solid border and the bar lost its look). The active card keeps
  its 2 px ring over the grey bar, as in 0.86.0. Other needs-you cards keep
  the 0.89.3 fix: with the cache line on top, the bar is their top edge, with
  no border line over it (in Spotlight the active card too). Checked in a
  fixture sandbox at 1728 × 1050 and 390 × 844; not on the iPhone.

## Changes in 0.89.3

- **One top edge on a needs-you card with the cache line on top** (user,
  2026-11-11: "in radar i get a double top border on the first card in a
  lane"). With the `Cache line` setting at `Top edge`, the card drew its own
  1 px top border over the 4 px cache bar, and the active card drew its 2 px
  ring over it: a line above a line. 0.18.5 dropped that border; 0.79.0
  brought the setting back without the rule. Now the cache bar is the
  card's top edge, and the active card's ring closes through the bar (its
  track takes the ring's colour). The `Under the title` setting is
  unchanged. Checked in a fixture sandbox at 1728 × 1050 dark and light and
  390 × 844; not on the iPhone.

## Changes in 0.89.2

- **A form's Submit says why it did not send** (user, 2026-11-11: "in
  another session the ask reverts to q2 of 3 after i tap submit"). A
  recording of that card showed omp's own doing: the second question was a
  number field, `Load threshold, as a multiple of the core count`, holding
  `set a pretty high bar`; omp's Review said `1 answer needs a fix · Submit
  opens the first`, and its Submit opened that question again, as omp does
  for a field that fails its check. The card showed neither why nor the
  notice's warning. Now:
  - The card reads omp's error under a field (role `omp.ask.error`,
    `Enter a number`) and shows it under that field in the error colour.
  - The Review's notice is in the warning colour when an answer needs a fix.
  - The card's copy of the form checks every field at Submit as omp does
    (`required`; a number field's number, `min` and `max`; `minlength`,
    `maxlength`; email; a URL's scheme; `lib/form.luau` now keeps those
    attributes): it opens the field that needs a fix at once with omp's
    words, and a change to the field drops them. A field with a `pattern`
    (a JavaScript regular expression) leaves the Submit to omp.
  - Other… on a radio clears its options in the copy, as omp does.

Checked in the fixture sandbox (`form`; the fixture's Submit now checks a
number field and a required one as omp does): `lots` in Days put the
Review's notice in the warning colour, Submit opened question 3 with
`Enter a number` under Days at once and still 6 s later, and `14` cleared
it, set the Review to `All set` and sent the form. Not checked: the phone
and the light theme for the new error line (it reuses the call stream's
failure text style), and a real omp's error node (read from omp 18.18.8's
source, not a capture).

## Changes in 0.89.1

- **A ticked box no longer flips back for a moment** (user, 2026-11-11,
  answering a three-step form on the iPhone: "sometimes i toggle a box and
  it switches back"). After an answer the window read the pane again only
  until the dialog first changed. omp may draw an answer's change, or two
  answers sent back to back, over more than one frame, so the list could
  stop at the first of two ticks; the card's copy then waited for the
  second tick, gave up after 2 to 3 s and showed omp's older dialog (the
  box unticked) until the next poll ticked it again. The window now reads
  the pane through its whole schedule after an answer (about 2.4 s) and
  stores the list each time the dialog changes, and the copy waits 4 to 5 s
  (`Eager.SETTLE_S`) before an older dialog may replace it.

The cause is my reading of the code, not a reproduction: the fixture draws
every answer at once, so a sandbox cannot show omp's frames. Checked in the
fixture sandbox (`form`) that the ticks, Next and the Review still show at
once and still match omp's dialog 6 s later. A double tap that toggles a
box twice would look the same and is not ruled out.

## Changes in 0.89.0

- **An omp form answers on the card the moment you tap** (user,
  2026-11-11: "why check at every minute step? get the complete ask (with
  all its steps), and eagerly do it on the card, checking after. then no
  delay at any part"). The card no longer waits for omp to draw each step.
  It reads the whole form from the `ask` call in the transcript (the
  call's `html`; the new `lib/form.luau` parses it with omp 18.18's own
  rules: tabs per top-level fieldset, labels, Other, the Review's names)
  and keeps a copy of it (the new `lib/eager.luau`). A pick, a check,
  Other…, a text field's text, **next** and the Review change the copy at
  once, with no spinner, and a tap never waits for the one before.
- **Each tap goes to omp in order, and the card checks omp after.** A tap's
  record names the tab it was made on (`payload.expect`); the window sends it
  only once omp shows that tab, and the pane's later taps wait behind it
  (`lib/actions.luau` `act_answer`; refused with why after 3 to 4 s). Once
  every tap was taken and omp's dialog shows the same picks, text, tab and
  Review rows, the card shows omp's dialog again; if omp shows something
  else 3 s after the last tap was taken, omp's dialog wins and corrects the
  card. A refused tap drops the copy at once (`not answered: …`), and the
  window refuses the taps made after it on that copy (`payload.chain`), so a
  **next** or **submit** never goes without a tap made before it. The copy
  keeps what omp showed of each tab, so the Review shows every answer.
  **submit** still waits for omp, as before, and the copy takes it only when
  it can tell omp sends the form (no required field it has not seen, or a
  Review omp showed `All set`). A form the transcript does not hold, or that
  reads otherwise than the pane shows, is answered as before.
- **The roster learns of a new list or ack at once.** The window tells the
  roster block to look at its keys (an action event, `Contracts.WAKE_ACT`)
  right after it stored the list and its summary, or the acks, instead of
  the roster finding them at its next look (every 250 ms). omp's older
  question dialogs (no HTML) gain from this too.

Checked in a sandbox on the fixture (new scenario `form`: a three-tab form
on pane 9230; `prototype/fixture.luau` now draws omp 18.18 forms and takes
their events): each tab, the Review (`Stable`, `Lint, Docs build`, the
typed `ship it friday`) and the tick showed in the first frame after the
tap (0.02 to 0.08 s, the text read's resolution), on the Mac at 1280 × 860
and in the phone client at 390 × 844 (simulated touch); 4 s later omp's
dialog showed the same, with no `not answered`; again after the review's
fixes (Stable then Beta, Lint off and Docs build on: the Review read
`Beta`, `Docs build` at once and 4 s later). The older SHIP question
dialog moved on in 0.23 to 0.26 s (0.87.3: 0.26 to 0.40 s). The copy's
first tab equals omp's word for word for the form behind
`tests/samples/forms.luau` (`tests/eager.test.luau`). A real-mode sandbox
logged as many lost kv writes with this build as with 0.87.3 (3 each in
40 s). Not tried: a real omp's form (a Tern 0.9.16 sandbox listed no omp
while its ask was open, with 0.87.3 too), a physical iPhone, a refused tap
in a sandbox (the tests cover it), and **submit**, which still moves the
card to working when omp's state changes.

## Changes in 0.88.0

- **A slash command says what it did** (user, 2026-11-11: "if i use
  /handoff the card shows a message about something in the agents pane").
  The card read `ran in omp: what it opens is in its pane` as soon as omp
  took any command. Now the window reads omp's own surface for the outcome
  (`lib/commands.luau`, the `surface` verb): omp's refusal or failure in red
  with the text kept in the field, a compaction's tokens (`context handed off
  · 74K → 15K tokens`), a status's first sentence, a picker opened in the
  pane, a text omp sent to the model because it has no such command, and
  omp's loader while it works. See **Slash commands** above.
- **A handoff or a compaction to a working agent waits for the turn**: omp
  refuses both while a turn runs. The card holds the text with a clock and
  `after this turn`, and sends it when the agent is at its prompt.
- **`/model NAME` is refused** with a notice that names `/switch NAME`:
  omp's `/model` takes no name and sent the text to the model.
- **omp commands from the menu**: an omp card's menu hands off or compacts
  the context and puts this session on the default, smol or slow role's
  model (`/switch`); the context care card has **hand off** beside jump.

Probed first in a Tern 0.9.14 sandbox with a real omp 18.18.8 (haiku):
`/handoff` while working, `/handoff` and `/compact` on a short session,
`/handoff` on 66K tokens, `/switch`, bare `/model` and `/model haiku`, each
read from `cx.session:surface` every 150 ms (the shapes are in
`lib/commands.luau` and `tests/samples/commands.luau`). Then checked end to
end in a sandbox roster with a real omp: an idle `/handoff` showed omp's
error, a `/handoff` typed while the agent wrote a story waited `after this
turn` and ended `context handed off · 74K → 15K tokens`, the menu's smol
entry showed `Session-only model: openai-codex/gpt-6.1-terra.`, bare
`/model` showed `omp opened Models in its pane` and `/model haiku` was
refused. Not tried: the phone, and a command to an agent of another window.

## Changes in 0.87.3

- **A dialog with several steps goes on at once** (user, 2026-11-11: "in a
  radar card, a multi-step ask tool lags between steps when the user
  responds"). The card showed omp's next question only when the window's
  poll read the pane's dock again, up to 3 s after the answer: the agent
  waits for input all the time, so no `agent_state` event polls sooner.
  Now an answer that reached omp starts a chase (`Cross.chase_dialog` in
  `window.luau`): the window reads that pane's dialog 40 ms after the
  answer, then after gaps of 80, 150, 300, 600 and 1200 ms, until it differs
  from the one the card showed, and stores the list at once (a list that
  the one-write-a-second limit held back goes out when that allows). A gone
  dialog (the last answer sent it) is left to the poll of the agent's state
  change. A poll that read the docks before the chase keeps the chase's
  newer dialog (`Cross.keep_chased`). The same applies to every answer: a
  check, Other…, a note's field, an HTML form's pick or tab.

Measured in two fixture sandboxes (`busy6`, the two-question SHIP dialog,
`⌃1` on question 1, four runs each, about 0.1 s resolution): the card showed
question 2 after 0.26–0.40 s (0.35 s mean), against 0.68–1.52 s (1.16 s
mean) on 0.87.0. Not tried: a real omp's dialog, where the old wait was up
to one 3 s poll.

## Changes in 0.87.1

- **On the phone, the agents view fades into the bottom row as the projects
  view does** (user, 2026-11-11: "radar projects view nicely blurs the bottom
  nav bar, but not on agents view"). At 640 px or less the header of the card
  after the open one, at the lane's foot, fades out over its bottom 24 px.
  The lane itself still has no fade: a last or lone open card runs to the
  lane's bottom with its reply field there, and a fade would hide it. The
  cache line on that header's bottom edge fades with it.

Checked in a Tern 0.9.14 sandbox at 390 × 844 in the phone client: the
needs-you, working and idle lanes. A physical iPhone was not checked.

## Changes in 0.87.0

- **Working cards say what the agent does in plain words** (user,
  2026-11-11, on raw shell commands in the working lane: "Is there something
  more helpful that we could display here instead? … Especially for less
  technical users?"; design B of the `prototype/steps` branch). The step
  line is the open to-do, else the heading of a recent thought (models that
  write one), else the agent's recent short message (its first sentence),
  else the running call in plain words: `ssh buildbox 'bash -s' …` reads
  "Working on buildbox", `set +e; cd … && rg …` reads "Searching the code",
  `bash tests/run.sh` reads "Running tests" (`lib/steps.luau`). "Recent"
  means at most two calls came after it. The raw command is the line's
  tooltip. The open card's call lines and fold counts read the same way
  (`worked 42s · 2 reads · 1 command`), in the body font; a tap still shows
  the input.
- **A line asks for a look when a step is stuck or long**: "The same step
  failed 3 times · trying again" (the warning colour) when the running
  call's input failed three times this turn, and "One step has run for 5
  min · building the project" from 5 minutes on (the user: "raise the long
  threshold to 5 min"); a helper (`task`) call never counts as long.
- **After the last to-do, the card says what is done**: "all 7 to-dos done
  · 2 files changed · tests pass" in place of "wrapping up", from the
  files edited this turn and the last test run that ended.

The host reads these facts from the turn's stream (the feed and the
transcript) into `facts.step`; `turns_v2` drops them with the tool call
when it trims. Checked against 0.86.2 in two sandboxes (`baseline`, Mac
1280 × 860 dark and phone 402 × 874 light): the same layout, with only the
new words; the prototype's sandbox showed the stuck, long and outcome
lines. A physical iPhone was not checked.

## Changes in 0.86.2

- **The agents you left sit above the lanes in the lane toggle's hold**
  (user, 2026-11-11: "can 'agents you left' be stacked above the toggle hold
  menu? current items near the thumb, agents list above it?"). Tern opens the
  hold sheet's menu above the toggle and keeps the order given, so the lanes
  (idle, or its warm and cold tiers, and the fleet) now come last, nearest the
  thumb, and the agents you left run above them oldest first, the newest right
  above the lanes. Tern draws no separator or heading in a hold sheet, so the
  two groups show by their rows: an agent's title with its lane, or a lane
  with its count.

Checked in a Tern 0.9.14 sandbox (`busy6`) at 402 × 874 in the phone client
(simulated touch), with the right and the left thumb: the order, and a tap on
an agent's row and on a tier's row. A physical iPhone was not checked.

## Changes in 0.86.1

- **No seam between the active card's ring and its cache line** (user,
  2026-11-11, on the iPhone: "a tiny (1px?) gap between the active border and
  cache line"). The ring's inner pixel was a shadow outside the card, which a
  lane's scroller clipped along the top, and the cache line met the accent
  border with an antialiased seam at the phone's scale. The inner pixel is now
  a line laid over the card's edge (`::after`, above the cache line), so the
  ring is 2 px on all four sides, also along the top, and covers the line's
  top pixel (the cache line shows 3 of its 4 px on the active card only).

Checked in a Tern 0.9.14 sandbox (`busy6` and `baseline`) at 402 × 874 in
the phone shell with the cache line on the top edge and under the title, and
at 1280 × 860 (an open fleet card active too). The seam itself showed only on
the physical iPhone; the sandbox shows the ring over the line's top pixel.

## Changes in 0.86.0

- **The active card has an accent ring, not a wash** (user, 2026-11-11:
  "the active card is currently coloured. i want to prototype some
  alternative ways of displaying the active card and differentiating it from
  others"; design A of the active-card prototype, then "go with A and R2").
  The card with the keys keeps its own fill, so dialog options, code and the
  cache line keep their colours, and a 2 px accent ring (its border and a
  1 px shadow) runs round all four sides. A closed idle or fleet row takes the
  ring as its 1 px border; an open idle row that is not active has the
  neutral header band, and an open fleet card that is not active a neutral
  edge (it had an accent edge). A project line with the cursor has the ring
  inside it. ![Ring, wide](assets/screenshots/active-ring-wide-dark.png)
- **Active card setting: Ring or Spotlight** (the user: "can i allow users to
  toggle to D in settings?"). Spotlight (design D) gives the active card a
  neutral edge a step brighter and fades the contents of every other card to
  50 %; a hovered card comes back to 85 %. The carousel's own scale and fade
  of a card stay as they were. ![Spotlight](assets/screenshots/active-spot-wide-dark.png)
  ![The setting](assets/screenshots/settings-active-card.png)
- **One radius scale** (the user: "the border radius of the cards is less than
  my newer UI elements ... giving a more consistent approach"; scale R2).
  `base.css` holds six tokens and every surface takes one: lanes 20 px
  (`--ar-rl`), cards, care cards and project cards 14 px (`--ar-rc`, the
  sheets' and the new-agent tiles' radius), the blocks inside a card (dialog
  options, quick replies, tool calls, code, attachments, the queue) 10 px
  (`--ar-ri`), chips and buttons a pill (`--ar-rp`, as the one row), fields
  12 px (`--ar-rf`) and project tiles 7 px (`--ar-rt`). Lanes keep no radius
  where one lane shows at a time. Sheets, the new-agent form, a project's
  page and Tern's native nodes (the crew's tabs, the settings overlay) keep
  their own.

Prototype: `prototype/active-card` (five designs, four scales), judged in a
sandbox with the prototype bar. The ring was checked under Tern's 80 %
glass in dark and light next to the context care card's red edge. Checked in
a Tern 0.9.14 sandbox with the `baseline` fixture at 1280 × 860 dark and
light, 760 × 900, 390 × 844 and 874 × 402, the projects view, and the setting
switched from the settings sheet (`tools/shots.sh active`). All test files
pass; the styles total 253,304 of 262,144 bytes (two unused sheet rules
went, and four long CSS comments now point to this README for their
history). A physical iPhone was not checked.

## Changes in 0.85.0

- **＋ raises the keyboard, and the row becomes the search** (user,
  2026-11-11: "for new agent we should pop the keyboard to filter on first
  press. and the input row should replace the menu row, as it does on the
  find"). On a narrow screen the new-agent form's project search is the one
  row's field, laid transparent over ＋ as find's field is over its pill: the
  tap lands on the field, so the keyboard comes up, and the row turns into
  `←` and that field while the projects show above it. A new project's name
  takes the same field, with `⟶` to the message. Step 2 keeps the form's own
  composer. The row holding a field (this search, or find's) shows at any
  window width: it follows the pane, and the CSS reads the window, so a
  narrow split in a wide window would have hidden the field.
- **The agents you left moved to the lane toggle's hold.** A hold on a field
  focuses it too (Tern 0.9.14 phone client in the sandbox): ＋'s hold opened
  the form behind its sheet. The lane toggle's hold now lists the lanes no tap
  reaches, then the agents you opened last.
- **find/filter** is the find pill's hint (the user: "the hint text on the find
  menu item should be find/filter"), in place of its magnifier, which left
  the hint no room beside the working lane's toggle at 402 px.
- **Taller headers on the phone** (the user: "increase the height of the card
  headers by about 30-50% ... to increase their tap area and hide the next +1
  card header showing above the menu bar"). At 640 px or less a header next
  to the open card is 50 px (36 before, +39 %), and the lane has no bottom
  padding or fade: it ends inside the next card's header, under its drawing
  and above the card after it, so nothing of that card shows over the row.
  The open card is 1 px shorter at 402 × 874. While a reply is
  typed, with or without the keyboard, the lane ends the same way. Idle rows
  keep 36 px, and so does a snoozed card in the idle lane (it keeps its
  needs-you class). tools/carousel-css.py writes the phone's slots (PHONE).
- **The reply's text clears × and the arrow again, and the rail has its
  column again** (the user: "the text goes behind the x and send button, and a
  rail regression - its now inside the cards and lost its own column"). In
  0.83.8 the reply's `has-clear`, `has-send` and `has-stop` classes, the
  lane's `has-rail`, the cache line's `has-wake` and the project header's
  `has-git` gave way to `:has()`. The sandbox drew those rules, but the iPhone
  did not. The classes are back.
- **No dark band in the card's text on the phone.** Tern's phone CSS styles
  `.fb` (its file browser: a dark panel over everything), and Tern's own
  scroll bar takes the class `fb` after a scroll, so in the phone client the
  bar became a 12 px dark band down the left of the open card's text. The
  card's scroll bar takes its place back.

Checked in a Tern 0.9.14 sandbox with the `busy6` fixture at 402 × 874 and
402 × 464 (phone client, simulated touch), 760 × 900 and 1280 × 860, dark and
light: ＋ to the form with the keyboard up, filtering, a pick, a new
project's name, back and close; the lane toggle's hold; the left thumb; the
headers in the needs and idle lanes (a snoozed card too), with and without a
reply. All test files pass; the styles total 253,624 of 262,144 bytes. A
physical iPhone was not
checked.

## Changes in 0.84.0

- **One row for one thumb** (user, 2026-11-10: "a Zen type mode or a
  one-handed phone mode for Agent Radar. It would have the carousel and under
  that a single row in which all the options need to be"; design V of the zen
  prototype, then "build V"). On a screen 640 px wide or less, or 500 px high
  or less, the header and **start an agent…** give way to one row at the
  roster's foot: the view switch, the find pill, **＋** and the lane toggle.
  A touch and hold offers only what no tap reaches as fast (Tern 0.9.14
  `actions.hold`): idle's tiers and the fleet on the lane toggle; other
  windows, settings, the other thumb and the layers on the view switch; the
  agents you opened last on **＋**. A card that moves to another lane flies to
  the lane toggle, which catches it. See [Phone](guide/phone.md).
- **The Thumb setting** (Right or Left) mirrors the row and the lane rail for
  a left thumb.
- **The fleet is a lane again** (user, 2026-11-10: "it was only ever meant
  to be visually belong that lane on mac, not a subset of it"): the care
  cards, parked and exited agents and the agents in the background. On the
  Mac it sits under idle; idle keeps its warm and cold tiers, and `J`/`K`
  jump between those two.
- **Removed:** the phone's header rows, the lane tabs and lane pills, and the
  start-an-agent field on narrow screens. Their CSS makes room for the row
  under Tern's style limit.
- `tools/shots.sh` runs through again: the lane toggle and its hold replace
  the lane tabs, a project card folds from its header's edge and its ＋ is
  found by its title (the name and the page icon open the page), the rail
  steps count only the needs lane's pips, the Palette step finds its button
  by name, the return-key step skips the baseline's crew card, and the loop
  pair's step is gone (crews hold loop pairs since 0.67.0), so
  `projects-carousel` and the glide stills are new again.

Checked in a Tern 0.9.14 sandbox with the `busy6` fixture at 402 × 874 and
402 × 464 (phone client, simulated touch), 874 × 402, 760 × 900 and
1280 × 860, dark and light; a reviewer's three findings are fixed (a fleet
with only care cards in the toggle's hold, a header search moving to the row
when the window gets narrow, and ⏎ opening the first match in the projects
view). All test files pass. A physical iPhone was not checked.

## Changes in 0.83.11

- **Show the card's scrollbar on keyboard scroll** and hide it again after a
  pause, including when the card is already at an end. Tern's own scroll
  node supplies the thumb and its position. The message and dialog keep
  their existing field paths; working streams keep their follow behaviour.
  Checked long and short cards, dialogs, working streams, projects and the
  phone shell in a Tern 0.9.14 Mac sandbox. A physical iPhone was not checked.

## Changes in 0.83.10

- **Keep trackpad and wheel scrolling in the card's text** on the Mac, as
  in the card scroll prototype. The lane still scrolls outside the text.
  Checked short cards, dialogs, working streams and the projects view in
  a Tern 0.9.14 Mac sandbox.

## Changes in 0.83.9

- **Scroll inside the open card with the keyboard** (option A of the card
  scroll prototype). Option-arrows and Vim-style Control chords move its
  text, dialog or working stream without moving the card. A focused editor,
  search or sheet keeps its own keys. Six lines approximate a Vim half-page.
  A one-pixel invisible marker keeps short scrollers distinct from their
  lane, including content-sized cards in the projects view. In 0.83.9, the
  Mac's wheel could continue into the lane. Checked in a Tern 0.9.14
  Mac sandbox, including a crew, the projects view and the two-stack layout.
  The phone shell is simulated; a physical iPhone was not checked.

## Changes in 0.83.8

- **The stylesheets find their own state with `:has()`** (Tern 0.9.14): a
  project name beside its git facts, the lane rail's place and gutter, the
  wake tick and the reply field's send, stop and clear padding were marked by
  classes the Luau put on the parent; each rule now asks for the child the
  tree already holds, at the same specificity or higher. Tern 0.9.14's engine
  supports `:has()` (a sandbox proved it in a plugin sheet, 2026-11-10); these
  exact selectors were not run in one, and a physical iPhone was not checked.
- **A waiting agent Tern already announced gets no second notice** (Tern
  0.9.14): when an agent starts waiting for input in a pane you are not
  looking at, Tern shows its own banner with the question, marks the tab and
  lists the agent in its Needs-you bell; the waiting toast now skips an agent
  whose row has Tern's `alert`, as the finished toast already did. A poll
  counts only the waits without an alert in its one toast, and stays quiet
  when none remain (`radar.newly_waiting`). Settings, sound, roster, status
  count and export are unchanged. A 0.9.14 sandbox with a real omp proved the
  alert and the banner (2026-11-10), and showed the phone client's sheet; a
  physical iPhone was not checked.

## Changes in 0.83.6

- **A cold snoozed card wakes after a release or a restart** (user,
  2026-11-10: "but the cold session still shows as warm?"). The roster sent
  the wake at once, while the window half that had just reloaded with it had
  no agents yet, so the window refused it ("not snoozed"), and the roster did
  not try again. A wake is now tried again every 30 s while the card stays
  snoozed. (0.83.4 and 0.83.5 were diagnostic builds that logged this.)

## Changes in 0.83.3

- **Tier tags on the right, and "cold" for idle agents** (user, 2026-11-10:
  "can you change the "idle" pills to the right like warm pills? and is it
  correct to say "cold" rather than idle?"). Every tier tag sits at the right
  of the header, before the × or the check, as a snoozed card's `warm` tag
  does; the tier of idle agents whose cache is not warm is tagged `cold`
  (the lane already says idle).
- **A cold snoozed card wakes after a reload too** ("but the cold session
  still shows as warm?"). The roster marked a card as woken before its wake
  went out, so a wake that could not go out (a list not yet fresh after a
  reload) was never tried again. It is marked once the wake is sent, and no
  wake is tried while the list is stale.

## Changes in 0.83.2

- **A snoozed card is always warm** (user, 2026-11-10: "theres no cache
  line even though its warm, and the rail is not coloured. can we always
  keep the cache line with the warm row?"). A card snoozed before 0.83.0
  with a cold cache, or one whose wake time passed while no roster ran,
  stayed snoozed with a `warm` tag, no cache line and a grey pip. A snoozed
  card whose cache is cold now wakes back into needs you, so every snoozed
  card in the idle lane has its cache line and a coloured pip.

## Changes in 0.83.1

- **The wake row sits under the header on every snoozed card** (user,
  2026-11-10: "on the top card the wake row is above the header, but on the
  second card its below?"). With the cache line on the card's top edge (the
  `cache_line` setting at `top`), a snoozed card with a warm cache drew its
  wake row between that line and its header. It now always follows the
  header.

## Changes in 0.83.0

- **The idle lane steps like the other lanes** (user, 2026-11-10: "the
  header is above the scrollable area in the idle lane, and the user cant
  up/down smoothly between all cards in that lane like before"; from the
  tier-nav prototype, design B: "release B with snooze changes"). The tier
  captions are gone: the first card of each tier, and the open card, lead
  their header with a tag (`warm`, `idle`, `parked`, `exited`), so the room
  above and below the open card always holds a card's header. `J` / `K`
  jump between tiers. A parked or exited agent opens as a card with bring
  back and close, and the tab says `idle 4/4` on it. The rail leaves a gap
  between tiers; the Mac lane header adds the tier (`2 of 6 · idle`).
- **Snooze always wakes, at a time each card sets** ("only need wakes
  otherwise it's not really a snooze", "5m = not in 5m, but 5m before
  cold", "no 15m if there's only 10m remaining"). An open snoozed card has a
  row under its header: `wake [2 5 10 15] min before cold`, only the times
  still ahead of its cache, a dot on the setting's. Its cache line has a tick
  where that time begins. The time is stored with the snooze. A snooze with
  less than the setting's time left takes the longest time still ahead.
- **Snooze, plainly** ("remove "you are blocked on it" ... just "snooze"";
  "no point snoozing cold cards"; "remove the up arrow from the header ...
  put the warm pill in its place"): the menu, the keys list and the moon
  say "snooze"; a card with 2 min of cache or less has no moon, no menu entry,
  and `s` does nothing; a snoozed card's header has its `warm` tag where the
  wake arrow was, and wakes from its menu or `S`.
- **Settings:** "Snooze alert" is the default wake time of a new snooze;
  "Done cards at the alert" (was "At the alert") applies to cards marked
  done only.
- Styles: dead four-lane glide rules and stale fleet-lane comments removed
  to keep 8 KiB under Tern's style limit.

## Changes in 0.82.0

- **A card answers omp's form again** (user, 2026-11-10: "i can't answer an
  ask in a radar card (used to be able to)?"). omp 18.18's `ask` draws an
  HTML form (tabs per fieldset, fields with labels, text fields, a Review),
  which `lib/ask.luau` did not read, so a card showed no dialog. The card
  now shows the shown tab's fields: a radio group's rings and a check
  group's boxes (a tap picks or toggles it in the pane), `your own answer…`
  for a choice's Other, a text field per textarea or input (a tap puts
  omp's editor there, the card's field starts from its text, and its send
  replaces it), then Next or Submit (⌥⏎); Review lists the answers with
  its Submit. Nothing is answered before Submit, as in omp. The dialog of
  an omp before 18.18 still works as before. Checked in a sandbox with a
  real omp: every answer reached omp's result.

## Changes in 0.81.2

- **A feed with answers no longer stops the host.** 0.81.0 copied
  `turn.answers` with `table.clone`, which refuses the protected metatable
  of the host's JSON arrays (`tick failed … table has a protected
  metatable`, seen in a sandbox with an omp started after 0.81.1, whose
  writer always sends the array). It is copied row by row now.

## Changes in 0.81.1

- **Answers show for an omp that was already running** (user,
  2026-11-10: "it's not showing?"). omp loads the feed writer when it
  starts, so an omp started before 0.81.0 sends no `turn.answers`, and its
  card kept the prompt. The writer now always sends `turn.answers` (`[]`
  when none); a feed without the field asks for transcript detail, and the
  card takes the answers the transcript read after the turn began.

## Changes in 0.81.0

- **Your ask answers look like omp's** (user, 2026-11-10: "that doesnt
  look like the ask tool. how does it display multiselect and notes
  etc?"). 0.80.0 read only the result shape of an omp before HTML forms
  (`selectedOptions`, `customInput`), so a current omp's answers never
  reached the bubble, and it flattened every answer into one line. The
  bubble now takes omp's `details.answers` (`{ name, question, answer }`
  per form field) and lays them out as omp's own result does: the
  question, then the answer after a check; a multi-select's picks joined
  with `, `; typed text as `Other: …`; a notes field's lines kept;
  `(no answer)` for a field left empty; omp's "auto-selected after
  timeout — not a user choice" note when its timeout submitted the form.
  A password field's answer is masked, so only a result whose `ask` call
  was read this turn shows (the call's form names its password fields).
  The feed sends `turn.answers`, `turn.answers_at` and
  `turn.answers_timed_out` in place of `turn.answer` and
  `turn.answer_at`. Checked in a sandbox on the fixture (SHIP: four
  fields; LEDGER: timed out), wide dark and phone light.

## Changes in 0.80.0

- **Your ask answer is the peek** (user, 2026-11-10: "can we make the ask
  the peek target when one occurred?"). The bubble above an open card's
  text showed the turn's prompt even after you answered an omp `ask`
  dialog. It now shows your newest answer (picked options and typed text,
  one line per question) with `you answered · 1m ago`; a cancelled dialog
  keeps the earlier answer, a new prompt clears it. The feed writer sends
  it as `turn.answer` and `turn.answer_at` (`omp/FEED.md`); the transcript
  reader takes it from the `ask` result's `details`. Checked in a sandbox
  on the fixture (SHIP). Only an omp started after this release sends the
  answer through its feed: an omp already running shows the prompt until
  it restarts.

## Changes in 0.79.1

- **A project logo is no picture to open** (user, 2026-11-10: "sometimes
  when i tap the back item on screen 2 of new agent, it opens the project
  logo image instead"). Tern's image node zooms on a tap, so a tap on the
  logo in step 2's back opened Tern's image viewer. Logos in project tiles
  now take no taps (`projects.css`); the tap goes to the control around them.

## Changes in 0.79.0

- **Snooze** (user, 2026-11-10, after the `sideline` prototype: "sideline
  cards theyre blocked on", then "snooze it is"). The moon icon before a
  needs-you card's × (`s`; on a phone, where the header has no room, the
  card's touch-and-hold menu) takes the agent out of the queue, as mark as
  done does (the bar, the hotkeys and `attention.json` follow), but its full
  needs-you card stays at the top of the idle lane. A tap opens it like any
  card; its arrow (`S`, or its menu) wakes it back to its queue place. It
  wakes by itself when its state changes. Stored with the spell, as a
  dismissal is (`since` entries carry `snoozed`), so every window agrees.
- **The idle lane in tiers, and no fleet lane**: warm cache (snoozed and warm
  cards, the soonest to go cold first), idle, parked, exited, then the care
  cards and the background rows. Its rail always shows (warm pips orange,
  past the alert time red, no pulse) and its count turns red past the alert
  time. The warm caption's chips set the alert (2, 5, 10 or 15 min of cache
  left; settings `snooze_alert`) and what then happens (stay, or back to
  needs you: `snooze_return`), for snoozed and done cards.
- **Cache line setting** (`cache_line`): under the title with its time (as
  before), or the card's top edge with no time.
- **Lighter headers**: the branch icon left the card header; "open its folder
  in the git block" is in the card menu and `g` stays. Idle-lane rows show no
  time. A snoozed card keeps its needs-you header.
- **The git block outside a repository** (user, 2026-11-10: "it didn't
  work"): the window looked for no repository and moved the view to the
  agent first, then Tern refused (`… is not inside a git repository`) with a
  late, cut-off toast. Now the window finds the repository first and refuses
  before the view moves; the roster says why. An open git block for a `/tmp`
  folder that Tern records as `/private/tmp` is found again.

## Changes in 0.78.0

- **No omp version pills on cards** (user, 2026-11-10: "the pill on an agent
  header for outdated omp version takes too much space. remove it for now",
  then "remove the project card pill"). Agent cards and project cards no
  longer show an older omp's version. The fleet lane's older omp card and `r`
  review restarts; a card's right-click menu reviews that idle agent's restart
  alone, whatever its cache. The restart review for one project's agents went
  with the project card's pill. An info panel on agent cards may come later.

## Changes in 0.77.0

- **The new-agent form, thumb-first** (user, 2026-11-09, from the switchable
  prototype `thumb-nav`, design "B2" with carry-over: "I like B with carry-over.
  but on desktop, single row per project wastes space. for that I prefer 2 or 3
  columns", then "we need to add new project and temp (no project) to the proto
  first with B revisions", then "i actually want to land the B2 design now").
  No top row and no ×: back is the round `←` at the bottom left of both steps
  (`esc` still closes on the Mac). The launcher is a button, so opening the
  form leaves the phone's keyboard down; a tap on the search raises it. Step 1
  lists the projects newest first, cards three across on the Mac (two at
  900 px or less) and one turned-round list on the phone with the newest right
  above the search; **new project** and **temp, no project** are two dashed
  pills above the search; text typed into the search that names no project is a
  message and goes along with the pick (`⏎` before an arrow shakes the line).
  Step 2: the project heads its details, and `←` with its tile leads the
  composer's bar. Details: **New agent** in *Sheets and forms*.
- **A new project and a temp agent start for real.** The name field takes a
  plain name (the slug, under the first folder of `AGENT_RADAR_ROOTS`, default
  the home folder) or a path starting with `/` or `~/`; step 2 shows the folder and a
  **git init** pill (on; tap or `⌃⌥g`). The start makes the folder before omp
  opens (`lib/new_folder.luau`, `lib/actions.luau` `act_start`): a folder that
  exists and holds anything but a `.git`, one that cannot be made and a failed
  or timed-out `git init` refuse the start, with the form's `could not start:
  …` line and one toast; `git init` is a process, so its ack is `making`
  (new status) until the process ends. Temp runs in
  `/tmp/omp-scratch/<MMDD-HHMMSS>-p<pane>-<n>` (the roster's whole pane id and its count of temp taps, made when temp is tapped and kept for a retry of that start), with no git. `⌃⌥n` and `⌃⌥t` start these
  from step 1. Nothing is made on the phone (its window half runs nothing and
  the verb refuses on iOS). A sandbox run uses `/tmp/agent-radar-fixture-projects`
  as its root and refuses any folder whose real path, links followed, is outside that root and `/tmp/omp-scratch`.
- No worktree pill for a new project or a temp agent (Main's review): its key
  is a no-op there and `New.options` reports `worktree = false` for them, so
  such a start never asks for one (pinned in `tests/new_agent.test.luau`).
  The phone bar then needs no narrower thinking pill.
- Review fixes to the start path (`ReviewB2Start`): the sandbox guard resolves
  links before anything is made (a `/tmp` link to `$HOME` is refused; checked
  with a shell on a link, a dangling link and `..`); a start that waits for
  `git init` fails without opening omp when the block dropped its record, and
  replays its ack until the block consumes it; it keeps the session it came
  from when the folder has no project session; and a temp folder is
  `<MMDD-HHMMSS>-p<pane>-<n>` so two starts in a second never share one; a pending start is kept per roster (another roster's pass no longer drops it); a root that links out of `/tmp` is refused. Tests:
  `tests/actions.test.luau` (wait, replay, session, guard),
  `tests/new_folder.test.luau` (temp stamp, guard result) and
  `tests/new_agent.test.luau` (a retry keeps its folder).
- Removed with the old design: the top row, its title and step labels, the ×,
  the back chip, the card's agent-count facts and the launcher input (the
  closed launcher no longer has `main.app.new.body.prompt.editor`). The styles
  total 253,911 bytes (`tests/styles.test.sh`: 248 KiB margin).
- Tests: `tests/new_folder.test.luau` (slug, root, name and path
  resolution, the folder guard on a fake file system, `git init`'s command and
  failures), the carry-over, new project and temp transitions in
  `tests/new_agent.test.luau`, their keys in `tests/route.test.luau`, the
  start with a folder (the order make, git init, open, ask; every refusal; a
  reload while `git init` ran) in `tests/actions.test.luau`, and the new form's
  tree in `tests/view_projects.test.luau`.
- Checked in a Tern 0.9.12 sandbox (`AGENT_RADAR_FIXTURE=1`, window `b2`):
  Mac 1280 × 860 dark and light, 760 × 900 (two across), phone 390 × 844 with
  `ctl phone on` and touch (`softkeys.typing` false after the launcher tap,
  true after a tap on the search, on the new project pill, on the temp pill and
  on the name's arrow; false after a tap on `←`), the phone on its side
  874 × 402, and 390 × 464. Typed `fix the flaky test` into the search: every
  project listed, the line over the search, `⏎` shook it (`is-nudge`), the first
  arrow put the cursor on the newest, a pick moved the text into step 2's
  message, and `←` returned to step 1 with the message kept. New project with
  `Demo App`: step 2 showed `demo-app`, **new** and
  `/tmp/agent-radar-fixture-projects/demo-app`; send made the folder with a
  `.git`, and the fixture agent started (the log shows its open). With git
  init off (`⌃⌥g`) the folder had no `.git`; a `~/…` path was refused by the
  fixture's guard on the form and nothing appeared in the home folder; a
  `/tmp/…/Client Site` path made that folder (before the guard resolved links; the sandbox now allows only its own roots); a folder holding a file refused
  with `already exists and is not empty`; a folder that held only `.git` (a
  repeated name) started again; an empty name shook the folder line. Temp made
  `/tmp/omp-scratch/<stamp>` (no `.git`) and started. `⌃⌥n`, `⌃⌥t`, `⌃⌥g` and
  `esc` worked on the Mac, `esc` in the name went back to the list, and the
  phone's `←` buttons closed the form (`esc` does not reach the block in
  `ctl phone on`, as before). `$T b2 log` showed no error after each start.
  Screenshots: `docs/assets/screenshots/new-agent-*.png` and `docs/assets/screenshots/phone-new-agent-*.png`
  (`tools/shots.sh new-agent`).
- Not checked: the iPhone itself (its keyboard, touch, hold, and its CSS
  cache); that a tap on a pill raises the real keyboard (the sandbox's
  `softkeys.typing` models it); a real `git init` through the app's own
  environment (the sandbox ran the real `git`, but from a sandbox window,
  with its `PATH`); a real omp start in a new folder (the fixture's open is a
  stub, so "omp opens in the new folder" is proven only through the call's
  arguments in `tests/actions.test.luau`); a `git init` that hangs (the 15 s
  timeout is tested on its failure text, not run). On the phone's turned-round
  list `↑` goes to a newer project, lower on the screen (only a Mac window at
  phone width has arrows). In the 760 × 900 step-2 shot the
  dock clips its last hints (`git init`, `esc`); not compared with 0.76.2.

## Changes in 0.76.2

- **Fields keep the caret in view** (user, 2026-11-09: "all input boxes
  should autoscroll on new lines (the composer doesnt)"). The new-agent
  message kept growing past its 55 % box and drew its caret below it (a 15-line
  message: caret 40 px under the editor). It now sets `maxLines = 99` only to
  switch on Tern's caret follow; `new-agent.css` takes Tern's line cap off
  (`max-height: none !important` on `.sf-ed-scroll`) and the box stays bound
  by the field's own 55 % / 50 %, so it still grows with its text. The quick
  reply fields (settings, Replies tab) and the project page's logo path are
  capped at four lines (`maxLines = 4`, `sheets.css`). Before, a 1,000
  character quick reply ran out of the sheet and its caret sat 337 px below the
  scroller, and a long logo path did the same on the page. On the phone the
  quick reply fields were as wide as their text (a wrapping column
  sized each line to its widest item: 20,000 px for 3,000 characters), so
  the caret ran off sideways; `flex-wrap: nowrap` fixes that.
  Proven in a Tern 0.9.12 sandbox on fixtures: typed lines, a pasted 400-word
  line and ↑ kept the caret inside the scroller at 1280 x 860, 760 x 900,
  874 x 402, 390 x 844 and with the keyboard (390 x 464); the card reply and
  dialog answer (0.66.1) hold at 390 x 844 and 390 x 464. The iPhone itself
  was not checked. A pasted multi-line text did not arrive in the sandbox
  (`ctl key cmd+v` inserted single-line text only).

## Changes in 0.76.1

- **A note above "in omp" on the phone** (user, 2026-11-09: "the new omp tab
  is visible in the ios sidebar, but needs to be manually selected"): "Each
  opens in a new omp tab. On the phone, pick it in the sidebar." It shows only
  at 520 px or less. Tern cannot move the iPhone's view to the new tab (issue
  24 in `tern-bug-notes.md`). Checked in the sandbox at 390×844 (shown,
  `docs/assets/screenshots/page-phone-omp.png`) and 1280×860 (hidden).

## Changes in 0.76.0

- **A page for each project** (user, 2026-11-09; designed in the
  `prototype/project-page` branch over designs A, A2 and A3). The sliders icon
  on a project card, or a tap on its tile or name, opens the project's page:
  checks with their fixes, the start of a new agent with what changed in it,
  pin, logo and colour, the project's folders with a primary one, and four
  buttons that open omp's own `/extensions`, `/context`, `/model` and
  `/settings` in a new tab (*The project's page* above). New modules:
  `lib/v_page.luau`, `lib/probe.luau`, `lib/checks.luau`, `tools/probe.sh`,
  `page.css`.
- **Probe.** The host runs `omp --mode rpc --no-session` with one `get_state`
  call in the folder when a page asks (`probe_requests`), parses the start
  from omp's answer, keeps 12 snapshots per folder and lists this repo's
  leftover worktrees (git's prunable ones, and omp's task folders matched by
  common dir or `origin`). A removal never forces: git refuses a dirty
  worktree, and an omp task folder is deleted only under `~/.omp/wt` with
  omp's owner file, still listed by omp as a leftover, clean and with no
  local-only commit.
- **Settings.** New maps `colors`, `pins` and `primary` (by project name)
  beside `logos`. The settings sheet loses its Logos page (and the `3` key):
  the logo path is edited on the page.
- **The plus** on a card, the page's plus and `n` start omp in the project's
  primary folder.
- Checked in a Tern 0.9.12 sandbox with a real omp 18.18.3: a probe of a real
  folder (24.0k tokens; `CLAUDE.md does not load: .omp/AGENTS.md wins` after
  adding both files), *open* showing CLAUDE.md in a file block beside,
  *fix with agent* opening the form with the brief at 390×844, `/extensions`
  opening the Extension Control Center in a new tab; fixture data at
  1280×860, 1728×1050, 760×900, 390×844 and 874×402. Not checked: the
  iPhone, and the removal of a real omp task folder.

## Changes in 0.75.0

- **Feedback is motion on an icon, not words** (user, 2026-11-09, rule C11).
  Gone as drawn text: `sending…` on the dialog's button (the label stays, an
  arrow at its end breathes), `starting…` in the new-agent form (its arrow
  breathes), `queued`, `queued for its next step/end of its turn` and
  `confirming…` (a `clock` breathes in the send arrow, in a chip, or leads each
  held row; the mode stays as `next step` / `end of turn`, no glyph pair told
  them apart), `stopping its turn, then sending…` (a breathing `stop` in the
  arrow, then the arrow), `taking back…` (the row's pencil breathes), a side
  question's `answering…` (Tern's spinner), and the dock notices `path copied`,
  `message copied`, `resume command copied` (one check pops over the card,
  project card, past line or background row the copy came from), `agent
  started` (the new card drops in, in any lane or project line) and `terminal
  opened` (the new tab is the feedback). Kept as text: every failure, `delivery
  not confirmed` and the duplicate warnings, `ran in omp: …`, `message copied
  (shortened)`, and the jump, restart and agent-state toasts. A failed send,
  queued send, start or side question leads its cause with an `x-circle` that
  shakes once while the failure is new; `delivery not confirmed` has none (not
  a known failure). Each one-shot plays from a stamp (`failed_at`, the
  roster's `copied_at`/`started_at`, `lib/fx.luau`) and one render drops it, so
  a reload plays nothing. Reduced motion: loops stop at opacity .45, the rest
  have no animation.
- Checked with `bash tests/run.sh` and a fixture sandbox at 1280 × 860 dark
  and light, 760 × 900, 390 × 844 and 874 × 402: frames taken at about 14 a
  second showed the dialog button's arrow, the typed send's arrow while it was
  confirming, the stop glyph, the held clock rows, the pencil while a send was
  taken back, the x-circle's shake and the copy check on a card, a project
  card and a past line, and a started agent's card fading in. Not shown: the
  new-agent arrow in flight (the fixture answers in about two frames; only its
  class is tested), the side question box (the fixture has no BTW history; the
  spinner is tested as a node and is the one the dialog options already
  use), and the motion itself on a real device.

## Changes in 0.74.0

- **A reminder card shows what it reminds you of** (user, 2026-11-09: "do
  idea 1"; he kept the rule that a reminder counts as a request). FAULTS ended
  a turn with "The orbit-maps decisions in my last message still need your
  answer." The classifier reads one turn, so the card showed only that line,
  and the four decisions were in a message the card no longer had. When a
  classified `asks` quote points back to an earlier message (`last message`,
  `previous reply`, `still need your`, … in `lib/reasons.luau`
  `Reasons.refers_back`), the host keeps the requests of the pane's classified
  turn before it on the reason (`reason.earlier`, with when that turn was
  written; a reminder of a reminder keeps the first turn's requests). The
  open card lists them after the message in its scroller, under `asked
  earlier · 25m ago`. Nothing else changes: the lane, the queue, the pill and
  the classifier read as before. The host keeps only the turn before in memory,
  so a reminder written just after a host reload has no list.
- **A working card names the agent that started its turn** (user, the same
  day: "and 3 if it's small"). Since 0.73.10 a one-way handoff no longer
  joins two cards in a crew, so a working card whose prompt came from another
  agent says `from FAULTS` in its header; a tap opens the sender's card, in
  its own lane. Not inside a crew card (the crew shows the link), not for a
  sender gone from the list, and on the phone only on the open card (a closed
  header is one line there).
- Checked with `bash tests/run.sh` (new checks in reasons, model and
  view_agents) and in a fixture sandbox (scenario `reminder`) at 1280 × 860
  dark and light, 390 × 844 and 874 × 402 in the phone shell: the list after
  the message, the chip on the working card, and a tap on the chip opened
  FAULTS's card. Not checked on the iPhone, and not yet on a real reminder.

## Changes in 0.73.15

- **A closed dialog card keeps its rows in place** (user, 2026-11-09: "fix
  the bug"). A dialog card draws its question and options in one wrapper,
  open or closed, so a field keeps its path when a tap opens the card; only
  the open card makes that wrapper a scroller. Tern keeps a node's scroll
  offset by its key, so after you scrolled the options of an open dialog
  card and closed it, the closed card drew its rows that far up, over its
  header and unclipped (busy6 at 390 × 844: the rows 195 px above their
  box). A tap on the header then landed on an option and answered the
  dialog: in the sandbox the card went to question 2 of 2 instead of
  opening. A closed card's wrapper now clips (`overflow: hidden`,
  cards.css), and Tern holds the offset at 0: the rows stay in their box and
  the card opens from its top. Sandbox (Tern 0.9.12), the same steps at
  390 × 844, the 402 × 874 phone shell, 1280 × 860 and 874 × 402: the rows
  stayed in their box, and a tap on the header opened the card with the
  dialog still at question 1. In the projects view a closed card goes back
  to its line, so it never had such rows.

## Changes in 0.73.14

- **A tap on the rail no longer raises the keyboard** (user, 2026-11-09:
  "often the first tap pops the keyboard and the second tap moves to the
  card"). 0.73.13's tap log from the iPhone showed it: in 44 s, 32 taps on
  the rail reached the roster, and 9 more raised the keyboard with no event
  reaching it; the next tap opened the card. Tern keeps 10 px round the roster, and a
  tap there goes to the pane: the plugin hears nothing, and the phone raises
  its keyboard as for a terminal. The bars were flush against the roster's
  edge, so a thumb aimed at them often landed past it. In the sandbox
  (402 × 874 phone shell) a tap at the roster's last pixel column opened the
  card, and a tap one pixel further raised the keyboard. On the phone and on
  its side each bar now stands 3 px in from the edge (the open card's bar
  1 px from the card), so a tap aimed at its centre lands 4 px inside; the
  tap area stays 22 px wide. The tap log is gone. Not yet checked on the
  iPhone.

## Changes in 0.73.13

- **A diagnostic log of taps** (to be removed): each event the roster gets
  and each resize writes a `TAPLOG` line to Tern's log (what the tap reached,
  the open card, the field in use, the pane's size and the time since the
  last step), to find the tap that raises the phone's keyboard (user,
  2026-11-09: "often the first tap pops the keyboard and the second tap moves
  to the card"). The sandbox did not show it.

## Changes in 0.73.12

- **The cards run edge to edge on the phone** (user, 2026-11-09: "on the
  narrowest screens we should sacrifice equidistance for width and use edge
  to edge"). At 520 px wide or less the lane body has no side padding, so a
  card, the open one too, spans the roster: beside the rail from the
  roster's left edge to the rail, in a lane without a rail from edge to
  edge. At 402 × 874 the open card is 10 to 382 px beside the rail (it was
  20 to 382: 10 px wider) and 10 to 392 without it (it was 14 to 388: 8 px
  wider). The open card's 6 px outset is gone, as the card already touches
  the roster's sides; it keeps its whole border and round corners. A lane
  header (when it shows a fact) lines up with the cards. The card's right
  edge beside the rail does not move, so the pips' 22 px tap area (0.73.11)
  still leaves the close button its left 24 px.
- **With the keyboard up** (520 px wide or less, 500 px tall or less) the
  cards keep those edges: the short layout's side padding (8 px at the
  lanes, 4 and 12 px in the lane body) goes there, and the rail stands at
  the roster's edge. At 402 × 480 the open card was 22 to 380 px; it is 10
  to 382, as with the keyboard down.
- The phone on its side (874 × 402: the open card 28 to 846 px, equal
  margins) and a window of 521 to 640 px (a 22 px gutter) do not change.
- **The phone stills are new.** `tools/shots.sh` had stopped at its first
  phone tap since 0.67.0: the baseline's first card became a crew, whose
  header is not `.ar-card-head`, so every still after that tap stayed from
  0.65.0. The tap, the one before `reply-guess` and the glide's now open the
  first card that is not a crew (an open crew has no reply field), and the
  phone carousel starts the list again first, because the dialog's options
  were scrolled before it. The run still ends at the loop pair: the baseline
  has had no loop pair since crews, so `carousel-pair`, `projects-carousel`
  and the glide stills are still from 0.65.0.

## Changes in 0.73.11

- **A rail pip is easier to tap on the phone** (user, 2026-11-09: "what
  about tapping a rail segment to skip to that card? hitboxes may need care,
  but could be useful"). A tap on a pip already opened its card, but on the
  phone a pip was 10 px wide at the screen's edge, with 3 px of dead space
  between pips. On the phone and on its side a pip now takes taps 22 px wide:
  the bar stays flush right and the extra 12 px lie over the cards' right
  edge. The space between bars is now each pip's own padding, so the whole
  rail takes taps. The open card's close button (36 px, flush with the card's
  edge) loses its right 10 px to the rail and keeps its centre. Sandbox,
  390 × 844 phone shell: a tap 2 px inside the pip's left edge opened the
  seventh card from the first, a tap on the line between two pips opened one of
  them, and a tap on the close button's centre still asked to close the agent.
  On its side (874 × 402) a tap 3 px inside a pip opened its card; there the
  pips are about 12 px tall with 16 cards. Not yet checked on the iPhone.

## Changes in 0.73.10

- **A one-way handoff no longer forms a crew** (user, 2026-11-09: "this was
  a one-way message, and shouldn't form a crew"). FAULTS forwarded a message
  with the handoff tool and `expects_reply: false`, then finished its turn
  with its own request. The open edge joined FAULTS and the working receiver
  into one crew, and the crew took FAULTS's lane (needs you), so the working
  receiver showed only as a pointer row in the working lane. Placement already
  ignored such an edge; only crew membership counted it. `L.crews`
  (lib/links.luau) now joins two agents only while one waits on the other: an
  awaited handoff, a reply within a conversation the receiver started, or a
  sender still in the turn that sent it. The edge itself stays in `links_v1`,
  so the receiver's prompt still names its sender and an untaken handoff still
  shows `not taken` on the sender. The design session's own answer to one-way
  handoffs (2026-11-07, "2 separate matters") had said this; the crew
  prototype's one-way pipeline fixture went against it. `bash tests/run.sh`
  passes, with three links checks changed to expect no crew for one-way
  handoffs.

## Changes in 0.73.9

- **A quick tap on the next card no longer opens the keyboard** (user,
  2026-11-09: "the occasional tap opens the keyboard (not sure why), and
  still lags sometimes"). The card that opens rises from one slot below, so
  for the first 50 ms or so of the roll its reply field covered the top of the
  next card's header (sandbox: the field at 703 to 741 px, the header from
  728 px). A tap there went into the field: the phone raised its keyboard,
  which no focus op lowers again. Within 450 ms of the step, the roster also
  took that tap as the second tap of a double tap and jumped to the agent,
  which on the phone shows it on the Mac, so the tap seemed lost. A tap on the
  stop button there would have interrupted the agent. While the roll plays,
  the open card's reply area now takes no taps (`pointer-events: none`,
  carousel.css). Sandbox, 390 × 844 phone shell, 8 runs of 8 taps 360 ms
  apart, 7 px into the header: 0 taps reached the field (before: 1 to 4 taps
  in half the runs). After the roll a tap on the field opens it as before.
  The taps Tern drops (0.73.8) still happen. Not yet checked on the iPhone.

## Changes in 0.73.8

- **Quick steps play faster** (user, 2026-11-09: "what if the animation
  speed ramps up on successive taps?"). A step of the open card within 600 ms
  of the step before goes up one speed: 220 ms, then 150 ms, then 100 ms
  (`cs-q1`, `cs-q2`, lib/carousel.luau `Carousel.SPEEDS`); a slower step
  plays at 220 ms again. Keys (`j`/`k`, the arrows) ramp the same way. In the
  sandbox (390 × 844 phone shell, taps 0.5 s apart) the next card's header
  moved for about 190 ms, then 120 ms, then 90 ms. 0.73.6 said a quick tap
  could do nothing because the header was still moving under the finger;
  that was wrong. In the sandbox, taps less than about 350 ms apart lose
  about every second tap before the roster hears it, with the same count when
  the next header does not move, when the animation is faster, and when no
  reveal goes out at all. So the dropped taps come from Tern's input, not from
  the carousel. Not yet checked on the iPhone.

## Changes in 0.73.7

- **The open working card follows new activity** (user, 2026-11-09: "can
  the open working card also auto scroll to follow new activity?"). The
  stream now scrolls in Tern's own `scroll` node with `stick = "end"`
  inside the card's text box: it opens at the newest item and stays there
  as items arrive or grow, until you scroll up; then new activity leaves
  your place alone, and a round `↓` button at the foot of the text (or a
  scroll back down) goes back to the end and follows again. Tern keeps it
  on the device, so the phone follows without any reveal from the Mac. The
  roster's own follow (a reveal of a tail node each time the item count
  grew, which also pulled you back down while you read) and the stream's
  prompt-anchor reveal are gone. Sandbox (1280 × 860 dark, 760 × 900
  light, 390 × 844 phone shell, 874 × 402 on its side, a fixture that grew
  a message every 3 s): the newest item stayed in view each time; after a
  wheel scroll up the text stayed put as it grew and the `↓` button came;
  a click on it went back to the end and following went on. With the reply
  field active a touch drag over the text scrolls the lane, not the text,
  as it did before (same probe on 0.73.6). Not yet checked on the iPhone.

## Changes in 0.73.6

- **Quick next and previous taps land where you tap** (user, 2026-11-09:
  "i get some other jankiness when i try to quick scroll a list by tapping
  the next/previous card headers in a long list. stuttery/slow sometimes").
  Each card that opens reveals its prompt anchor in its text box (the
  response first, the prompt one scroll up). When the text box could not
  scroll that far (a short response), the reveal scrolled the lane instead,
  and the open card ended up to 351 px above its place (sandbox, 390 × 844
  phone shell, the `palette` fixture's 17 cards: from the sixth card on).
  The place after the roll (about 280 ms later) put it back with a jump, and
  a quicker next tap landed on a card further down the lane. In the agents
  view the card's place (or the reply field, while you type) now goes after
  the anchor, and the text box keeps its scroll: all 14 steps down the lane
  ended in place with no jump, and each quick tap that registered stepped
  one card. Not yet checked on the iPhone. Still open: a tap that comes while
  the roll plays (about 220 ms) can do nothing, because the next card's
  header is still on its way to the place under your finger (in the sandbox,
  4 of 8 taps 150 ms apart did nothing).

## Changes in 0.73.5

- **An open fold stays open while the turn goes on** (user, 2026-11-09:
  "when i expand a quiet line in a working radar card, it collapses when a
  new activity occurs (while im still reading)"). The stream keeps the
  turn's last 60 items, and a fold's id was its first item's number. In a
  long stretch of work, each new item dropped the first fold's first item,
  so its id changed and the fold closed. The first fold now keeps the id it
  had while its first item was among its items, in the same turn (a new
  turn's fold never takes it). A thought opened on its own
  line also stays open when a call joins it and makes a fold: that fold
  opens, and the next tap closes it.
- **A thought is one line and opens in place** (the user: "would be more
  useful to have one line thought with elipsis or pointer, then expands in
  place without repitition"). The title is cut with an ellipsis before its
  chevron. A tap shows the whole text in place of the title, without its
  bold marks; the title no longer repeats above the text. Sandbox
  (1280 × 860 dark and light, 390 × 844 phone shell): one line with `…`
  closed, the whole text wrapped open. The window sliding was checked in the
  tests, not in a sandbox. Not yet checked on the iPhone.

## Changes in 0.73.4

- **The open card keeps its place after the phone comes back** (user,
  2026-11-09: "sometimes the active radar card loses its alignment in the
  carousel after i unlock my phone or something, and thr top of the first
  card is cut off"). After every resize the roster placed the open card and
  then, with the render, revealed its prompt anchor, so the last reveal of the
  burst was the anchor inside the card's text box, not the card. The phone
  can coalesce frames that come close together and keep only the last one,
  so the card's place could be lost. The resize hook now places the card (or
  the field in use) again about 280 ms later, after the anchor; a later
  resize, key or tap cancels that second place. Sandbox
  (390 × 844 phone shell, to 1280 × 860 and back): the frames go card, anchor,
  card; the card ends 44 px under the lane's top with its response first.
  Not yet checked on the iPhone.

## Changes in 0.73.3

- **The rail against the phone's edge, the card wider** (user, 2026-11-09:
  "can it be hard against the phone edge so the agent card can expand (left
  right margins equidistant)"). On the phone the rail sat in a 22 px gutter
  inside a 28 px right padding, so the open card had 14 px of screen on its
  left and 44 px on its right. Now the rail is 10 px wide at the roster's
  right edge (the nearest a block can draw: Tern keeps 10 px round the
  region), its bars flush right, in the lane's own 10 px padding; the open
  card drops its 6 px outset beside the rail and has 20 px on both sides,
  18 px wider. On its side the lane lets the rail out into the lanes' 8 px
  padding, and the lane's right padding matches its left (4 px): the card has
  28 px on both sides. A window of 521 to 640 px keeps the 22 px gutter.

## Changes in 0.73.2

- **The rail is a slim segmented line in every palette** (user, 2026-11-09:
  "this still doesnt look like my recall of the proto ... it was a slim
  segmented line style"). 0.73.1 drew signal's glyphs on the rail (prototype
  J), so a lane of idle cards was a column of dots. Every palette now draws a
  3 px bar per card, as design C did, and the open card's bar is 6 px wide in
  the accent colour, part of the line, in place of the tinted capsule. The
  glyphs stay on the card's pill and in the projects view. With 6 px slots the
  phone on its side (874 × 402) now fits all 16 bars of the fixture's lane.

## Changes in 0.73.1

- **The rail looks like the prototype again** (user, 2026-11-09, of 0.73.0 on
  his iPhone: "this rail doesnt look like the prototypes i was show. what is
  this ugly big recrangle?"). 0.73.0 lined the pips up with the lane: it packed
  the pips above the open card into one group and the pips below into another,
  and stretched the open pip over the rest of the rail, so in a sandbox with
  the last of 16 cards open the open pip was a tinted block 333 px tall. Now
  each card has an equal slot (at most 56 px), as in the prototype; the slots
  are centred with auto margins (pips that do not fit start at the rail's top
  and are cut off at its foot, never drawn over the top bar), and the open
  card's slot is a capsule of the same size. Bars are 3 px (the open one 5 px)
  and glyph slots at least 14 px, as in the prototype; the phone keeps its
  22 px gutter and 18 px glyph slots.

## Changes in 0.73.0

- **The rail** (user, 2026-11-07, of the carousel prototype: "i like rail").
  The open card's neighbours are slim 36 px headers (the open card gains
  46 px); the lane has a rail of pips, one per card, that a tap opens; a step
  travels the lane in 220 ms (a jump of several cards moves every card as many
  places) and ticks the lane's `2 of 6`; the old open card's body is no longer
  waited for (the new card rises one place only). After a step the open card is
  placed again once the lane has settled. `lib/rail.luau`, `rail.css`,
  `tools/carousel-css.py`.
- **A Palette setting** (signal, multicolour, mono) colours the rail, the card's
  reason pill and the projects view's glyph from one function
  (`lib/palette.luau`); a classified turn's pill says its main request's group
  with a quiet `+N`, and the open card lists the other requests under the need
  sentence.

## Changes in 0.72.0

- **Native editing in every text field** (user, 2026-11-09: a tap in a word
  of Forge Queue's search field moved the caret there; he wanted that
  everywhere). The roster block asks Tern for its `edit` feature
  (`features = { "edit" }`; not `undo`, so `⌘Z` stays a key). In the field that
  takes the text (the card's reply, a dialog's own answer or note, the search,
  the new-agent filter and message, a quick reply's button text and prompt, a
  project's logo path) a click or a tap places the caret, a drag, a double or
  triple click, `⇧`-arrows and `⌘A` select, and typing, `⌫`, paste or `⌘X`
  over a selection replace it. `↑` and `↓` move between the drawn lines of a
  wrapped reply, and `⌘←` and `⌘→` go to the drawn line's start and end. Typing
  and deleting with no selection, `⏎`, `⇥` and `esc` stay the roster's keys,
  which now edit at the cursor. With Settings › Terminal › Native composer
  editing off, every key works as before.
- **The field that takes the text holds Tern's focus.** The roster routes keys
  by its own state, so a tap on any field (also on a transparent tap field that
  keeps the phone keyboard up) ends with the focus op for the field that takes
  the text, and an `edit` for any other field is ignored (`lib/native.luau`).
  Text, cursors and `decor` stay in step: an image token cut by an edit is plain
  text again, and a copied image file pasted over a selection replaces it with
  the image's token.
- **UTF-16 cursors.** The buffers still count characters (the saved view state
  holds characters); `cursor` and `anchor` go to Tern in UTF-16 units
  (`TextEdit.cursor16`, `lib/native_edit.luau`), so a caret after an emoji
  lands after it.
- **The new-agent launcher and filter are `input` nodes.** In step 1 `↑` `↓`
  `←` `→` choose a project. In a wrapped `editor` a long folder path would have
  turned `↑` and `↓` into caret moves, and `nowrap` clipped the caret out of
  sight, so the filter is one line that scrolls sideways. The launcher is the
  same kind, so a tap on it still grows into the filter as the same node (the
  phone keyboard stays); the message of step 2 stays a multi-line `editor`.
- Home, End, `⌘←` and `⌘→` in a text field with text now always move the caret
  in Tern's drawn lines (the field's own keys did the same by logical line);
  no roster binding uses them.
- Checked in a Tern 0.9.12 sandbox on fixtures, Mac and the phone client
  (a tap, then a tap inside a word, then typing): reply, dialog answer, search,
  new-agent filter and message, quick reply button text and prompt, logo path.
  Not checked on the physical iPhone.

## Changes in 0.71.0

- **The classifier replaces the judge** (user, 2026-11-08, after the verb
  study of 1,397 turns). One chat-model call per finished turn copies out each
  request the agent's text makes of you and gives it one of nine kinds
  (decide, provide information, check or test, authenticate, run commands, make
  changes, use an interface, contact others, wait or refrain). A turn with
  requests is `asks`, and the card's sentence is the main request's quote (the
  first request of the earliest group among decide, tell, sign in, do, wait);
  with none but a wait on someone else it is `awaits`; with neither it is
  `done`. The judge's System One request (`/v1/systemone`, `@judge`), its three
  choice questions and its confidence thresholds are gone. Nothing sets `unsure`
  any more (its card label stays for now); the phrase rules still set `offers`.
- **Input and transport.** The model reads every visible text block of the
  turn (no thinking, no tool calls), each named by what came before it, and
  the prompt that started the turn, at most 20,000 characters, the end kept;
  the host reads the transcript for it first, also while omp's status feed
  runs (the feed's reply ends serve only when that read cannot reach the turn's
  last message, and each such turn is logged). `tools/judge.sh` is now
  `tools/classify.sh` and posts `/v1/chat/completions` to `omp auth-gateway
  stdio` (14 s for omp, 20 s for the host). It returns the model's JSON object, or
  an error of kind `transport` (no omp, a status other than 200, a timeout:
  omp is skipped for 10 minutes) or `output` (not JSON: no pause). Either one
  gives the phrase rules.
- **Classifier model** setting: GLM 5.3 (`mistral/zai-glm-5-3`, the default),
  GLM 5.3 Flash, `@smol` or off.
- **Auto-dismiss** takes a `done` from the classifier and no longer reads a
  confidence (the evidence is in **Why an agent needs you**). The other guards
  stay.
- **The queue** weighs a classified `asks` as `asks` when its main request is
  to decide, to tell or to sign in, and as `offers` when it is to do something
  or to wait. Nothing else in the order changes.

## Changes in 0.70.2

- **Keep the roster's choices across reloads.** The block's saved state now
  includes the open or deliberately closed card, its projects-view placement,
  crew member, stream folds and pills, the prompt already revealed, search text
  and caret, active reply field, reply selection, send-mode choices, dialog
  checks and note field,
  past-session cursor, expanded repos, and open sheet. Sheets keep their page,
  selection and field drafts, including the new-agent form's step, project,
  prompt and options. The existing view, lane, cursors, reply drafts, project
  folds and layer chips still persist.
- **Restore after content exists.** The first list repairs hidden or missing
  cursors without reopening a deliberately closed card. The existing keyed
  `reveal` brings the selected open card back into view. Field focus travels
  with the last queued reveal, after the content frame; a different lane,
  size or field invalidates an old callback, and new input cancels it.
  Historical selections wait until the host's first look of this run has
  covered their directory (a directory with no sessions left is never in the
  list, so only that look ends the wait). The session explorer saves the file
  its selected row shows (after a search filters it) and follows that file,
  and logo drafts follow their project name if rows reorder. A removed project
  cancels its logo edit.
  `lib/view_state.luau` owns this logic; it uses block `save`, not another kv
  writer or a window-half local.
- **No replay of an in-flight sheet action.** A form with a pending action
  keeps its draft and asks you to check the result before trying again.
  Existing reply delivery recovery remains unchanged.
- **Exact scroll offsets still reset in Tern 0.9.12.** A fixed 30-row probe
  lost 176 px after both a package-file write and sandbox `sync`, even when
  all complete view frames were identical and `init` restored synchronously.
  An empty-first frame also lost the offset. The API provides keyed `reveal`
  but no block scroll event or offset getter/setter. This release restores
  choices and the selected card, not arbitrary wheel positions.

## Changes in 0.70.1

- **No subagent rows on needs-you or idle cards** (user, 2026-11-08:
  "subagents show as text on a needs you card … this is wrong"). The
  labelled `subagents` list above the message ran its rows together as plain
  text. Such a card now shows only its message and context line. A working
  card still lists subagents in its agents & jobs pill.

## Changes in 0.70.0

- **Reports can leave the queue by themselves** (experimental, off by
  default; user, 2026-11-07: "default stay, experimental dismiss setting"
  and "evidence will decide, not reflexive conservatism"). A new switch in
  the settings, **dismiss reports by themselves (experimental)**: a finished
  turn the judge reads as `done` with full confidence (1.0) moves to idle as
  `d` would, reads `auto ✓` there, and the dock says `a report moved to idle
  by itself`. Only the report of the turn that ended the spell goes (its
  message was written at least a second after a poll first saw the working
  spell, which `since` entries now record as `from_at`); waits for input,
  failed turns, a restart's idle, agents Tern no longer draws, crews' link
  failures and phrase-rule reasons never go. A poll that waited at a safe
  point dismisses only the spell it built the agent from, so a new spell
  another window stored meanwhile (a wait for input) stays. The dismissal is
  stored with the spell (`since` entries carry `auto`), so it ends when the
  agent's state changes, and Tern's own alert for the agent stays.
- **The threshold comes from whole turns.** An earlier study of last
  messages claimed 1 wrong dismissal in 80 at 0.9. Measured again on whole
  turns (344 of one week's 549, three LLM ratings), 0.9 and 0.95 each took 5
  turns that needed you, all of them a request to restart Tern on the iPhone
  to load a change. Only full confidence took none: 26 sampled turns, an
  estimated 21 % of the reports. On turns of several replies, judging the
  whole turn avoided 3 of the 4 wrong dismissals that the last reply alone
  gave at 0.9. Numbers in **Why an agent needs you**.
- Rebased on 0.69.0 and crews: an automatic dismissal places the agents
  again (`radar.place`) and stores `since` from the poll's last read.
- Checked with `bash tests/run.sh` (the rule at the threshold, just under it,
  the spell checks, and a crew's `not taken` handoff that outranks a judged
  report) and in a sandbox on the fixture: with the switch off, the `stale`
  scenario's judged report (confidence 1.0) stays in needs you; switched on
  from the settings sheet, it moved to idle with `auto ✓` at 1280 × 860,
  1000 × 860 (where the dock shows the note) and 390 × 844, and the
  finished turn with no judged reason stayed. On a window wider than 1100 px
  the dock's hints leave no room for the note, as for any notice. Not checked
  with real agents (omp's judge role answers no turn through the stdio
  gateway until omp ships its fix) or on the iPhone.

## Changes in 0.69.0

- **The judge reads the whole turn, not its last message** (user,
  2026-11-07: "i can see it failing if the main response is followed by a
  post hook ans quick follow up ... and the latter is judged not the real
  response"). A turn runs from your prompt to the next one, and keeps each
  complete reply with what made omp write it: a rule check, an advisor's
  review, a background job's result, an omp reminder, another agent's
  message, or nothing at all (a stop hook). A turn of several replies is
  judged as one: the end of its first reply and of each later one, each
  named, and the card's sentence comes from any of them. The open card
  shows the replies in order, each later one under `after a rule check` (or
  what came before it). See **Why an agent needs you**. The transcript
  reader passes hidden messages as stubs of their kind; the omp feed
  extension writes `turn.replies` and `turn.last.after` (`omp/FEED.md`).
- **The judge is omp's judge role** (user, 2026-11-07: "why aren't we
  using omp judge role, with its fallbacks?"). `tools/judge.sh` sends
  `@judge` to `omp auth-gateway stdio` and nothing else: your omp chooses
  the model and its credentials, and the TypeSafe key in the
  macOS keychain is no longer read. The log line names the model that
  answered. In omp 18.18.0 the stdio gateway picks only chat models, so
  `@judge` answers 404 (`modelRoles.judge` names a judge model) or 422 (it
  falls through to a chat model), and the phrase rules decide until omp ships
  can1357/oh-my-pi#15231. Before this change the keychain path answered
  402 since 09:34 on 2026-11-07, so live cards were
  already labelled by the phrase rules.
- **With crews and the handoff tool** (rebased on 0.67.0 and 0.68.0):
  crews' `awaits` phrase rule reads the whole turn too, but another
  agent's message ends an earlier wait (see **Why an agent needs you**).
- **What came before a later reply comes from the session's entries.** A
  real omp showed that omp writes many hidden messages (its to-do reminder,
  custom message entries) with no message event: the feed said `after: []`
  where the session held a reminder. The writer now reads them back to the
  reply before, as the transcript fold does.
- Checked with `bash tests/run.sh` (the fold on real-shaped turns, the
  reader's stubs, the feed reader and writer, the request), on 87 real
  turns of the user's sessions read through the production reader in growing
  reads and judged with the new request (numbers in **Why an agent needs
  you**), and in a fixture sandbox (`stale`: a reply that offers, then a
  correction after a rule check) at 1280 × 860 dark and light, 760 × 900
  and 390 × 844, with crews' `crew-asks` card open. A real omp (18.18.0,
  Haiku) with this extension wrote a turn of two replies, its to-do reminder
  between them, as `after: [developer]`. Not checked on the iPhone. An omp
  that loaded the feed extension before this version reads as before (its
  last reply) until it restarts.

## Changes in 0.68.0

- The omp extension provides a top-level `handoff` tool for agent messages and replies.
  It checks the target pane and sends one prompt with an envelope id and sender identity.
- `expects_reply` records waiting as a fact. Replies name `reply_to`, so crews close by id.
  Replies can ask another question; completed replies keep their sender idle.
  Old handoffs retain the existing title and time matching.
- The extension blocks direct `bash` text sends to omp panes and directs the model to `handoff`.
  Slash commands, keys-only sends, shell targets and commands it cannot parse remain unchanged.
  Inspect failures log once and leave the bash call allowed.
- The schema-1 feed adds optional envelope fields. The transcript fallback reads the same facts.
- Handoff envelopes keep sender titles readable. Prompt bubbles show the sender and task without routing metadata or reply instructions.
- Each target's paste and Enter run together, including concurrent calls from subagents.
  Subagent deliveries appear in the owning main feed.
- A handoff reports `it started` only when the receiver's own feed names its id within 3 s.
  Otherwise it says the receiver has not started it (a busy omp queues it) and not to resend.
- When Enter fails after the paste, later handoffs to that pane are refused until the
  receiver's own feed shows it took that very prompt (a newer turn proves nothing: an earlier
  queued prompt can start while the draft stays). The refusal tells the agent to check the
  pane, and to ask you if the prompt line is empty. The tool never sends a blind Enter and
  never trusts a command's text as proof.
- Only omps started after this release have the tool and the guard; running omps keep the old
  extension until they restart.

## Changes in 0.67.0

- Open handoffs join agents into one **crew card** in the agents view.
- The card shows the root's task, its project, and the number of crew members.
- Native member tabs show state lamps and needs badges. The first need opens by default.
- Replies, dialog answers, done, close, interrupt, and menus target the selected member.
- Answering or dismissing clears the member pick. The next need then opens.
- `;` and `'` select the previous and next member. They do not switch members while a field has focus.
- Closed cards show the first ask and `+N more`. The earliest needs-member cache orders the crew.
- Lane counts count agents, not cards. A compact row links members to a crew in another lane.
- Projects still show each agent under its project.
- Crews replace two-agent loop cards and handoff-rate counters.
- An agent's prompt from another agent (`[LEAD session] …`) shows on the left with the sender's name, not `you`.
- **Data:** omp's feed sends every handoff of a turn (`turn.hands`, see `omp/FEED.md`), and the transcript reader keeps all of them. `lib/links.luau` places agents by six rules: a handoff alone never makes the sender wait. It waits only for a visible receiver; a receiver hides only behind a live driver; a busy receiver means the message is queued; you end a link; and a failure (`not taken`, `unanswered`) goes to needs you first. Open handoffs survive the sender's next turn (host kv `links_v1`). The judge has a new `awaits` reason.
- omps started before 0.67.0 send no `turn.hands`; their crews come from the transcript until they restart.

Run `bash tools/shots.sh crews` for the fixture screenshot matrix.
The Mac phone shell does not prove physical iPhone touch or keyboard behavior.
Fixture shots: [closed, two needs](assets/screenshots/crew-both-wide-dark-closed.png),
[open, dark](assets/screenshots/crew-both-wide-dark-open.png),
[open, light](assets/screenshots/crew-both-wide-light-open.png),
[phone](assets/screenshots/crew-both-phone-open.png), and
[landscape](assets/screenshots/crew-both-side-open.png).

## Changes in 0.66.2

- **The new-agent message is uncapped again** (user, 2026-11-07: "step 2
  of the new agent may be an exception"). It grows with its text, up to
  55 % of the form, as before 0.66.1. The reply field and a dialog's own
  answer keep the four-line cap.

## Changes in 0.66.1

- **Fields stop at four lines, then scroll** (user, 2026-11-07: "composer
  field needs max height (about 4 lines) and should then scroll. have had ui
  bugs when it encroaches on content either side"). The open card's reply
  field, a dialog's own answer and the new-agent message grow to four
  lines, then scroll inside themselves. Tern's editor `maxLines = 4` keeps
  the caret in view as you type or move it. Tern sizes that cap with a
  16.5px line, so `cards.css` and `new-agent.css` set four of the field's
  own lines (78px, 90px) with `!important`, and a transparent border under
  the caret makes Tern scroll the whole line into view.
- Checked in a sandbox on the fixture with eight typed lines: the reply at
  1280 × 860 and a dialog answer at 390 × 844 show exactly four lines with
  the caret's line at the bottom; twelve `↑` scroll back to the first line
  and a wheel scrolls the field. The new-agent message showed four lines at
  1280 × 860, 390 × 844, 390 × 464 (keyboard up) and 874 × 402, with the
  details above and the bar below unmoved. Not checked on the iPhone.

## Changes in 0.66.0

- **Your prompt is one scroll up, chat style** (user, 2026-11-07: "the
  prompt button could be replaced by a scroll up feature in the content
  area. default the card content scrollback starts at the response/work";
  design A of prototype `prompt-scroll`, with the peek). The open card's
  text starts with the turn's prompt as a chat bubble on the right and
  `you · 7m ago` under it, on working, finished and dialog cards. When a
  card opens (or its turn, lane, view or window size changes), its text
  scrolls to the response; the time line and the bubble's foot peek in at
  the top edge. The stream pill has no prompt segment any more.
- Checked in a sandbox on the fixture: at 1280 × 860, PILOT, LEDGER and
  SHIP open at the response and a wheel up shows the prompt, with the lane
  and card header unmoved; at 390 × 844 in the phone client a finger drag
  shows it. The fixture now gives finished and asking agents a prompt. Not
  checked on the iPhone.

## Changes in 0.65.5

- **No lamp on idle cards** (user, 2026-11-07: "is a lamp valuable here? its
  inferred by the lane?"). Every idle card drew the same grey dot, which the
  lane's heading already says. In the agents view an idle card now starts with
  its project's mark; the projects view, which mixes states, keeps the lamp.
  Checked in a sandbox at 1280 × 860.

## Changes in 0.65.4

- **A loop waiter's pill sits under its title** (user, 2026-11-07: "the pill
  cramps the header title and needs to be moved below it"). The muted
  `⇄ waiting on <holder>` of an idle agent in the working lane is on its own
  line under the header row, and may take the card's whole width; the title
  keeps the row. A needs-you card's reason pill stays in the row.

Checked in a fixture sandbox with the holder in the needs-you lane, at
390 × 844 (open card) and 1280 × 860 (closed card). Not checked on the
iPhone.

## Changes in 0.65.3

- **Idle cards: the project mark in the header, no folder line** (user,
  2026-11-07: "idle cards use a dir line under the header, but they shouldve
  like the other lanes: project logo in header only"). In the agents view an
  idle card's header leads with the project's mark after its lamp, as needs-you
  and working cards do, and the open card no longer shows the project and
  folder line under it. The projects view keeps the line. Checked in a sandbox
  at 1280 × 860.

## Changes in 0.65.2

- **A subagent shows once in agents & jobs** (user, 2026-11-07: "subagent
  shows as both an agent and a job?"). omp lists each async subagent as a
  background job too (type `task`, its id the subagent's name), so the
  hovercard showed it under agents and again under jobs, and the pill
  counted it twice. A `task` job whose id names one of the card's subagents
  is now left out of the list and the count; a `task` job with no subagent
  row stays. The fixture's PILOT has such a twin. Checked in a sandbox at
  1280 × 860: `3 agents · 3 jobs running`, FixTotals once.

## Changes in 0.65.1

- **No "now" on a working card's header** (user, 2026-11-07: "the working
  card shows "now" in the header - seems redundant"). In its first minute a
  working card shows no age: the spinner already says it works. From one
  minute it shows `1m`, `12m` as before.

## Changes in 0.65.0

- **Stop moved from the card header to the reply field** (user,
  2026-11-07: "chat ui typically puts the stop button in the composer"). An
  open working card's empty reply field holds a round stop in the send's
  slot, in the text colour so it does not read as send. Text in the field
  puts the send arrow there; *interrupt and send* (`⌃3`) still stops the turn
  and sends it, and the field's × brings stop back. The stop opens the same
  interrupt sheet as `i`. The header keeps only the branch icon and ×, so stop
  no longer sits beside the × that closes the agent. A folded working card has
  no stop: open it, or press `i`. An open working card that draws no reply
  field (a loop pair's tail) keeps stop at its top right.

Checked in a sandbox on the fixture at 1280 × 860 dark and light, 760 × 900,
390 × 844 in the phone client, 390 × 430 with the keyboard up and 874 × 402:
the stop shows in the empty field, the arrow replaces it once text is typed,
and the × brings it back; a click (Mac) and a touch with the keyboard up
(phone client) open the interrupt sheet, and the touch puts the keyboard away.
At 760 × 900 and 874 × 402 the open card is taller than its lane, so the
reply field, and with it the stop, needs a scroll of the lane, as the send
arrow did before. Not checked on the iPhone.

## Changes in 0.64.11

- **Shared kv keys survive a lost update too** (user, 2026-11-07: "fix the
  shared keys too"). Settings, `since`, `restarts`, `history`, `omp`,
  `omp_keys`, the model roles, claims, the requests and the export lease are
  written by several windows (and the lease by the host), so 0.64.10 left
  them unwatched. Each write now also stores a stamp `<key>~w` with the
  writer's id and count. Within 10 s, a key whose stamp is back to one it
  replaced is written again with its stamp; a new stamp is another writer's
  deliberate write, even of the old value, and stays.

Checked in a fixture sandbox at 1280 × 860: 5 of 5 close-and-reopen rounds
showed all 20 agents; a settings toggle stored `settings~w`. Unit tests cover
a deliberate write of the old value, a lost shared write, a lost first write
and another writer's delete. Not checked on the iPhone.

## Changes in 0.64.10

- **A new roster no longer shows "loading agents…" for good** (user,
  2026-11-07, "yes" to tracing the empty roster). The window halves (the app)
  and the host half and blocks (the daemon) each write the whole `kv.json`
  from their own copy. When the host wrote `roster_blocks` 1 ms after the
  window wrote the pointer to a new roster's list, the pointer was gone: the
  block never found its list, and the window, which writes a list only when it
  changes, never wrote it again. The mirror case dropped `roster_blocks`, and
  the window then wrote no list for the roster. Any key could be lost this way,
  including the roster's outbox (a send), the acks and settings.
- **Every one-writer kv write is watched** (`lib/kv.luau`): for 10 s after a
  write, a key that is back to a value it held before (any of the writer's
  earlier values in that time) is written again, at most 3 times; any other
  value is left alone. This covers the list pointers, `roster_blocks`, the
  outboxes, the acks, the window summary and the host's keys. Keys that every
  window writes (settings, `since`, `restarts`, `history`, the export lease,
  claims) are not watched, since another window may set the old value back on
  purpose; they can still lose a write. The window half checks every second,
  the block every 250 ms and the host half every 2 s; each write again goes to
  the log (`a kv write was lost; written again`).

Checked in a sandbox at 1280 × 860 by closing the roster's tab and opening a
roster at once: before, 2 of 2 fixture rounds showed "loading agents…" for
good; after, 8 of 8 fixture rounds showed all 20 agents and 5 of 5 real-mode
rounds did not show "loading agents…"; 6 of the 13 logged a lost write written
again (the list pointer, `roster_blocks`, the outbox and the window summary).
Not checked on the iPhone.

## Changes in 0.64.9

- **Keep typing while using nearby controls** (user, 2026-11-07: "checks
  across all my plugins for similar cases of keyboard dropping when user
  wants to take an action that should persist it"). Search keeps its keyboard
  through lane and view tabs, project layer chips and project folds. The
  working composer's back control and image removal return typing to the
  reply field. Each uses a transparent field with one focus action, without
  a duplicate click action on the Mac.
  Stream folds, tool details and the stream's segment picker also keep typing
  in the reply or search field.
  The open stream detail scrolls within the keyboard-height layout, even
  beside a reply with images.
- **Scroll without dropping the keyboard.** A field behind each scroller
  catches touches on text, headings, gaps and empty results: card messages,
  dialog content, lanes, projects and the settings editors. Permanent keyed
  wrappers keep editor paths stable while focus changes. The lane backdrop
  follows its viewport without changing the carousel's card heights.
  Reply images scroll in one row instead of clipping later rows above the
  keyboard.
  The focus returns with the last queued reveal, so a later frame cannot
  replace it. The lane backdrop also covers empty space below a short list.
- **Actions that finish an edit still finish it.** Send, search ×, dialog
  back-to-options, settings page changes, save and cancel keep their existing
  behavior. Quick replies already hide while the reply field is active.

Checked with fixture data in Tern's phone client at 390 × 844 and 390 × 430,
using touch taps and drags, `softkeys.typing`, and text entered after each
action. Checked Mac clicks at 1280 × 860. Tests cover the permanent field
paths and the absence of duplicate click actions. The outer edge of the
settings sheet (Tern's native overlay) still drops the keyboard. The physical
iPhone is not checked.

## Changes in 0.64.8

- **The stream no longer drops to one line every minute** (user,
  2026-11-07: "i still see the history disappear, replaced by one line at the
  top, and reappear"). Each minute the host checks that every omp still runs
  (one `ps`), and it cleared the last answer while the check ran, so for one
  poll every agent's feed counted as lost; a quiet agent's 60 s heartbeat
  also met the reader's 60 s age limit. For an omp started before 0.63.0 the
  lost feed dropped the open card's stream, leaving the header's step line,
  until a full transcript read ended. Now the last answer holds while the
  next check runs, a feed is fresh for 90 s (1.5 heartbeats), and a feed that
  comes back for the same turn keeps the stream it had.
- **A call that ends before the transcript has it stays in the stream**,
  ended, instead of leaving the card until the next read.

Watched in a sandbox with a real omp, 150 s per run sampled every 0.2 s,
with a 70 s call: on 0.64.7 (pre-0.63.0 feed) the stream vanished for 3 s
after each minute's check with only the step line left; on 0.64.8 it never
vanished, on the old feed and on the current one. Not checked on the iPhone.

## Changes in 0.64.7

- **The running call shows even when the transcript lags** (user,
  2026-11-07: "sometimes the active tool call is nested under a fold, so no
  activity is visible"). An omp started before 0.63.0 gives the card its
  stream from the transcript, which the host reads after omp writes it, and
  holds while a read starts over; the call that runs now was then missing or
  still sat in a fold. Every omp's feed sends the turn's last calls with
  their start and end as they happen, so the stream now takes those times,
  and a call the feed says runs that the stream does not hold yet ends the
  stream with its spinner.

Checked with transcript tests (each fails before the change) and in a
sandbox with a real omp on the pre-0.63.0 feed and a 3.7 MB session, where
the running call stayed last with its spinner. Not checked on the iPhone.

## Changes in 0.64.6

- **The reply field's × keeps the keyboard up** (user, 2026-11-07: "if im
  in the on-card composer with the keyboard open, clicking x to clear the
  prompt causes the keyboard to close"). A tap on a plain button drops the
  iPhone's keyboard, so the × now carries a transparent field: its focus
  clears the draft (or omp's guess) and gives the focus back to the reply
  field when you were typing there. With no field in use (a Mac click), the
  × clears and no field takes the keys.

Checked in Tern's phone shell at 390 × 844: after a tap on the reply field and
typed text, a tap on the × left `softkeys.typing` true (0.64.5: false), the
field empty and focused, and new typing went into it. A Mac click on the ×
of an unused field cleared omp's guess and left no field active. Not checked
on the iPhone.

## Changes in 0.64.5

- **Step 2's details scroll with the keyboard up** (user, 2026-11-07: "id
  like to be able to scroll the content while keeping the keyboard open.
  works on stage 1, not 2"). The keyboard layout hid the project's details
  and gave the composer the whole room; now the details stay as their own
  scroller and the composer keeps at most half. A drag that starts on a
  plain button or text drops the iPhone's keyboard, so each detail row now
  carries a transparent field that opens the card or resumes the session (in
  place of its click action, which would act twice on a Mac click), and one
  field lies behind the whole details for the headings, gaps and empty room;
  its focus gives the typing back to the message.

Checked in Tern's phone shell at 390 × 430 with the keyboard up: drags from
a row and from a heading scrolled the details 84 px and kept
`softkeys.typing` true; taps on a heading and on the empty room kept typing in
the message; a running row's tap opened its card, a past row's tap resumed it
(`omp --resume`, the agent count 20 → 21); a Mac click on a row opened the
card once. Not checked on the iPhone.

## Changes in 0.64.4

- **The running call is last in the stream, not under the title** (user,
  2026-11-07: "the current command shows immediately after the header, which
  breaks the oldest > newest sequencing"). While an open working card shows
  its stream, its header has no step line; the call that runs ends the
  stream with a spinner.
- **An older omp's calls have times**: the transcript reader keeps a one-line
  stub of every tool result (its call id, its time, whether it failed), so a
  call starts at its message and ends at its result. A call with no result
  yet runs. Before, only failed, `todo` and `ask` results were read, so an
  omp started before 0.63.0 never showed a running call or a fold's time.

Checked in a sandbox with a real omp on the pre-0.63.0 feed at 1728 × 1050:
folds read `worked 3s · bash`, and the call that runs sits last under
`working 1s · bash` with a spinner. Not checked on the iPhone.

## Changes in 0.64.3

- **Nothing in the new-agent form moves any more** (user, 2026-11-07: "i can
  still produce some movement of elements on both stages"). A probe drove the
  form in a fixture sandbox and logged where its parts sat after each step.
  In 0.64.1 the head and the cards moved 35 to 314 px on a filter, on each
  step change and when the message grew, because the column sat on the field
  at the foot; the model and thinking pills changed width with their labels,
  moving the pills after them; and the keyboard's rules changed the padding,
  moving the head 10 px. Now the head stays at the top and the field at the
  foot, the content fills the room between them from its top, the pills keep
  fixed widths, and the phone with its keyboard up keeps its padding. On a
  tall Mac window the column is at most 680 px high, centred.

The same probe after the change, at 1280 × 860 and in Tern's phone shell at
390 × 844: only the content's bottom edge and the field move, as the message
grows or the step changes. The keyboard still moves the whole block 8 px:
Tern's phone shell shortens its own top bar. Not checked on the iPhone.

## Changes in 0.64.2

- **An open working card keeps its stream while the agent works** (user,
  2026-11-07: "the hovercard keeps disappearing and reappearing as the agent
  works", "the history (content) does the same"). An omp started before
  0.63.0 sends no stream items, so each new revision of its feed dropped the
  stream and started a transcript read from the start; the card lost its
  stream, pill and hovercard until the read was done, and showed older turns
  while it ran. The card now keeps the stream it had until that read is done
  (`Transcript.hold`); on a new turn it shows its fill until then. An omp
  started since 0.63.0 sends the stream itself and never needed the read.

Checked in a sandbox with a real omp on the old feed and a 3.7 MB session:
before, the card's stream was missing in 95 of 159 samples over 35 s; after,
in none, and the prompt hovercard stayed open for the whole turn.

## Changes in 0.64.1

- **The new-agent form's second step fills the phone** (user, 2026-11-07:
  "step 2 with no keyboard sometimes doesnt fill to top"): on the phone the
  project's details run from the head down to the composer, not from the
  composer up, so a project with few agents leaves no blank space at the top.
  On the Mac the column still sits on the field at the foot.
- **The composer keeps its bar inside its box** ("when the keyboard opens the
  setting pills spill onto the border of the composer"): the box is never
  shorter than a line of message and its bar, clips what it holds, and with
  the keyboard up takes all the room under the head.

Checked in Tern's phone shell at 390 × 844 (a project with two agents and
one with three) and at 430, 380, 340 and 300 px high (the keyboard), and at
1280 × 860. Not checked on the iPhone.

## Changes in 0.64.0

- **The new-agent form, redrawn** (user, 2026-11-07: "it doesnt look great
  yet"). One column (860 px at most) whose head, content and field sit
  together on the field at the foot, so the form rises out of the launcher.
  **Where**: denser project cards, three across, each with what the project
  was last about. **What**: the project's agents and past sessions side by
  side, then the composer.
- **The start arrow is in the composer** ("the send button must be in the
  composer box, no new line"): the message, then the box's own bar with the
  worktree, model and thinking pills and the round arrow.
- **omp's own keys for model and thinking** ("the shortcuts should be same as
  omp for role/effort"): the form reads omp's keybindings file and cycles the
  model role with `app.model.cycleForward` / `cycleBackward` and the thinking
  level with `app.thinking.cycle` (omp's defaults `⌃p`, `⌃P`, `⇧⇥`). Option
  chords work as macOS types them (`⌥p` arrives as `π`). The worktree is `⌃⌥w`.
- **A worktree agent's card keeps the main checkout** (0.62.0 put such agents
  on their repo's card, but a project whose agents all ran in worktrees took
  a worktree folder as its directory, so its plus started there): an agent
  now carries its folder's place in the main checkout (`home`, from the
  worktree's `gitdir:`), and the card's directory counts that.

Checked in a fixture sandbox at 1280 × 860 (dark and light), 760 × 900,
874 × 402, and in Tern's phone shell at 390 × 844 and 390 × 464: launcher,
card, option and back-chip taps kept `softkeys.typing` true, the plus opened
the composer with the keyboard up, × dropped it. Real key presses on the
sandbox window: `⌃p` chose slow, `⌥p` twice went back through default to
smol (the fixture binds omp's backward chord to `alt+p`, as the user's file
does), `⇧⇥` chose thinking off, and no `π` reached the message. Not checked on
the iPhone.

## Changes in 0.63.0

- **The open working card is a stream** (user, 2026-11-06/07, after the
  stream prototype: "foot + hovercard. make sure they're conditional on
  active jobs/to-do. deploy"). One body replaces the three layouts of 0.60
  (the Working card setting and `[` `]` are gone). Whole messages alternate
  with folded stretches of calls and thoughts.
- **A foot pill** opens the prompt, the open plan, or the running agents and
  jobs in a hovercard. Finished-only activity and a closed plan add no
  segment; with none, there is no pill.
- **Follow the turn:** the open working card reveals its tail when new
  items arrive. Stable turn indexes keep open calls open as older items drop.
- **The omp feed sends the turn's items, the prompt and omp's background
  jobs** (`turn.items`, `turn.prompt`, `jobs`; omp/FEED.md). An omp started
  before this version's feed file sends none until it restarts: its card
  falls back to the transcript (no call outputs, no jobs).
- Needs-you and idle cards keep their message body.
- Reader limits: 60 stream items; 2,000 characters per message and prompt;
  1,200 per thought; 120 per thought title; 600 per input and output;
  12 background jobs.

## Changes in 0.62.0

- **The new-agent form takes the block** (user, 2026-11-06): both steps hide
  the roster and top bar. **Where** uses compact project cards, two across
  on the phone. **What** holds project details above the options and composer.
- Start options choose an omp-managed worktree, a configured model role and
  thinking level. Every form starts with omp's defaults; no per-project memory.
  Touch fields keep the keyboard open. `⌃⌥w`, `⌃⌥m` / `⌃⌥M` and `⌃⌥t` change
  the options without typing characters; Tab stays reserved.
- Backspace needs a fresh press on an empty message. Repeats within 400 ms
  cannot take the form back when a held key empties the message.
- An agent in a linked worktree (omp's `worktree.onStart: create` puts it in
  `~/.omp/wt/wt-<stamp>`) is on its main repo's card, not on a card named
  after the worktree folder: the `.git` file's `gitdir:` names the repo.

Checked in a fixture sandbox at 1280 × 860 (dark and light), 760 × 900,
390 × 844, 390 × 464 and 874 × 402, with the phone client for touch: every
option by key and by tap (the keyboard stayed up), a held ⌫ that stayed in
step 2 and a fresh ⌫ that went back, and a start whose command was
`omp --model openai-codex/gpt-6.1-terra --thinking low --config <data>/new-agent-worktree.yml`.
A real omp started with that overlay in a scratch repo said `Creating
worktree on wt/<stamp>` and `git worktree list` showed it under `~/.omp/wt`;
the probe's worktree and branch were removed. Not checked on the iPhone.

## Changes in 0.61.0

- **One new-agent form, two steps** (user, 2026-11-06: `flow`, "build it").
  **Where** shows projects by recent activity beside their agents and past
  sessions. Type a filter or a full folder path, choose a row, then write the
  message in **what**, below the dimmed roster.
- A project or repo plus opens **what** directly. The old in-card input and
  pending-start line are gone; past sessions keep their `resuming` line.
- The launcher, filter and message share one editor path. Invisible fields
  over the rail rows, back chip and project plus preserve the phone keyboard.
- The dock follows the step. Tab does nothing; Backspace on an empty message
  returns to the selected project. Return follows the existing setting.

Checked in the fixture-only `na-flow` sandbox: launcher → filter → message →
start raised the agent count from 20 to 21 and showed `agent started`.
Project `n` opened the message directly; empty Backspace returned to the
same project. Escape cleared a filter, then closed. `~/new-place` offered a
custom row and started an agent. Context rows opened a card or resumed a
past session; the project card kept its `resuming` line.

The phone client reported `softkeys.typing: true` after launcher, project-row,
back-chip and project-plus taps. Text from the plus arrived in the message.
Close reported `false`; another launcher tap reopened it. Screenshots cover
390 × 844, 390 × 464, and both steps in light and dark at 1280 × 860,
760 × 900 and 874 × 402. The fields, rounded corners and step-specific dock
hints fit those sizes. This checks the simulated phone client, not a physical
iPhone. The sandbox is stopped.

`bash tests/run.sh` and `bash tests/styles.test.sh` pass; styles total 200582
bytes. The new pure module has 32 checks. The analyzer still reports existing
repository errors, including Tern globals and nullable test nodes; comparison
against the unchanged branch base finds no added production diagnostics.

## Changes in 0.60.4

- **The card layout setting shapes working cards only** (user, 2026-11-06:
  "it was only meant to apply to working cards"). An open needs-you or idle
  card is back to its 0.59 body: its whole message, the subagents still at
  work above it under a `subagents` label, and the context line. The setting
  is now called **Working card**, and `[` `]` act on an open working card
  only. Checked with `bash tests/run.sh` and in a fixture sandbox at
  1280 × 860 and 390 × 844. Not checked on the iPhone.

## Changes in 0.60.3

- **A roster past the limit leaves the registry when it closes** (review of
  0.60.2). Since 0.60.2 only a window's close report drops a roster, but a
  window reported only the served rosters: a closed third roster stayed, and
  took the place of a served roster that closed later. kv `roster_blocks`
  now also lists the rosters past the limit (`excess`), and a window reports
  their close too. Checked in a fixture sandbox with the limit set to 1: the
  second roster was listed past the limit, left the registry 5 s after its
  tab closed, and a third roster took the first's place when the first
  closed.

## Changes in 0.60.2

- **A live roster stays served** (user, 2026-11-06: "it seems stuck - it
  shows this session as working before i prompted it"). The roster opened at
  22:23:40 kept the list it got when it opened: the registry (kv
  `roster_blocks`) was empty while its pane was live (`tern ls`, `tern
  inspect`), so no window stored its list. A roster left the registry when a
  window reported its pane closed, or when the host's `tern.pane.list()` had
  listed its pane and no longer did; the user's daemon (29 October, under app
  0.9.12) leaves roster block panes out of that list, so the second rule is
  the one that can drop a live roster, and it is gone. A plugin reload brought
  the roster back (registry `[549]`, list revs 2 and 3 within 4 s).
- **A close after a reload counts**: a window reports a closed roster again
  60 s after its last report (`Registry.REFRESH_S`). Before, a report written
  before a reload was never renewed, and a report from before the block's
  `init` is ignored, so that roster stayed in the registry.
- **The host logs the registry**: each new set of served rosters and each
  roster that leaves it, with the report's time.

Checked with `bash tests/run.sh` (`tests/registry.test.luau` covers the new
rules). The cause is inferred: no log said which rule dropped the roster at
22:23; the new log lines will.

## Changes in 0.60.1

- **A confirmation starts on its confirm button** (user, 2026-11-06: "x
  then enter should close the card (per the tooltip), but enter actually
  cancels"). The ⏎ cap was on the confirm button while the cursor started on
  Cancel. Close, interrupt, restart and bring now start on the button with
  the ⏎ cap, so `x` `⏎` closes; `⇥` `←` `→` go to Cancel and `esc` cancels.

## Changes in 0.60.0

- The release added three working-body layouts. Version 0.62.0 replaces
  them with the stream described above.
- **The turn's calls fold as Tern folds them**: `working for 14m · read ×4 ·
  bash ×3 · 3 thoughts · 1 failed`. `Transcript.work(pane)` counts every call
  of the turn by tool, the failed ones once each, and the thinking blocks.
  The old count stopped at the last eight. A read that began inside the turn
  marks the counts as a floor (`calls 8+`).
- **The omp feed sends the count**: an optional `turn.work` in schema 1
  (`omp/FEED.md`). An omp started before the feed file changed sends none, so
  its card counts the last eight calls as a floor until it restarts.
- The open working card's header keeps its step. Once the to-do list is read,
  the bar and phase line move to the plan part, and the loop line moves to
  the body. The labelled sections (now, subagents, to-dos, tool calls) are
  gone.
- Checked in a fixture sandbox at 1280 × 860 (dark and light), 760 × 900,
  390 × 844 and 874 × 402. Not checked on the iPhone, nor with a real omp
  feed.

## Changes in 0.59.1

- **`x` closes a needs-you card and `d` marks it done** (user, 2026-11-06:
  "make the x key match the icon, and use d for mark as done"). `x` opens the
  close sheet as the header's × does; `d` dismisses (moves the agent to
  idle). `X` still closes any card. Checked with `bash tests/run.sh` and in a
  fixture sandbox (the dock lists both; `x` opened the close sheet).


## Changes in 0.59.0

User, 2026-11-06: "can the closed cards show the time too? and remove the
wait time from the header. and change the tick to a cancel x in the header -
it will kill the session. if the user wants to mark as done (move to idle)
they could long press and select from menu".

- **Closed cards show the cache time** above the end of the fill on their
  bottom-edge bar, as the open card does.
- **No wait time in a needs-you card's header**: the cache bar carries the
  time.
- **The header's check is now the close x** (`sheet-close`): it opens the
  close sheet, which ends the agent's program.
- **Mark as done is in the card's menu** (right-click or long press): it
  dismisses the agent, which moves it to idle. The `x` key still dismisses.

Checked with `bash tests/run.sh` and in a fixture sandbox at 1728 × 1050 and
390 × 844 (the x opens the close sheet). Not checked on the iPhone.

## Changes in 0.58.7

- **The cache time follows the end of its fill** (user, 2026-11-06: "the
  time should follow the end of the indicator position. same effect as the
  ctx window indicator and label"). The bar runs the card's full width, 4 px
  tall, right under the title row, and its time sits just above the fill's
  end on the title band, as the context line's percent does. No row is left
  under the bar. Checked in a fixture sandbox at 1728 × 1050 and 390 × 844.
  Not checked on the iPhone.

## Changes in 0.58.6

- **Closed needs-you cards keep their cache bar on their bottom edge**
  (user, 2026-11-06: "can you also show the line in the bottom edge of
  non-active cards?"). In the carousel the cards around the open one show
  their header alone; the bar now runs along that header's bottom edge, the
  full width, without its time. `tools/carousel-css.py` writes it for every
  carousel layout and undoes it in the two stacks. Checked in a fixture
  sandbox at 1728 × 1050, 1000 × 800 and 390 × 844. Not checked on the iPhone.

## Changes in 0.58.5

- **A dialog card's question has no rule above it** (user, 2026-11-06:
  "remove the line, and make the question part of the scrolling content").
  The question was already in the card's one scroller with the message and
  the options; only its top border set it apart.
- **The cache bar meets the title row's band** ("remove the gap between the
  cache indicator and the header"): the 4 px gap above the bar is gone and the
  time hangs from the bar's right end. Checked in a fixture sandbox at 390 ×
  844 and 1728 × 1050. Not checked on the iPhone.

## Changes in 0.58.4

- **The cache time caps the bar** (user, 2026-11-06: "put the cache time on
  the right end of the bar (cap / inline) to save a few pixels of height above
  the needs bar"). The time left sits at the bar's right end on its line; the
  lifetime label goes (the tooltip keeps it). The line is 12 px tall instead
  of 17. Checked in a fixture sandbox at 390 × 844 and 1728 × 1050. Not
  checked on the iPhone.

## Changes in 0.58.3

- **No rule above an open card's text; tight fades** (user, 2026-11-06:
  "there should be no bottom border. fade/blur immediately after the % text
  (tight margin) on both top and bottom of the content"). The text box loses
  its top border, the open needs card's header loses its bottom padding, and
  the text fades in and out over 12 px (12 px padding) right under the
  header's last line and right above the context line's labels. Checked in a
  fixture sandbox at 390 × 844 and 1728 × 1050. Not checked on the iPhone.

## Changes in 0.58.2

- **The cache line sits on the need line's fill** (user, 2026-11-06: "it's
  background fill should be the same as the need line below it"), not on the
  title row's band. With no need line under it, the header ends at its
  labels: no empty line is left above the text's rule.
- **The open text fades at its top too** ("with a blur to the card content
  (symetrical to the blur at the bottom of the card content)"): an 18 px fade
  and 18 px of padding at the top, as at the bottom; the rule above the text
  stays sharp. Checked in a fixture sandbox at 1728 × 1050 and 390 × 844.
  Not checked on the iPhone.

## Changes in 0.58.1

- **The cache line sits directly under the title row** (user, 2026-11-06:
  "move it directly under the title row, above the need line"). It is part of
  the header now (`ar-card-main`), between the title row and the need line,
  edge to edge. Checked in a fixture sandbox at 1728 × 1050 and 390 × 844.
  Not checked on the iPhone.

## Changes in 0.58.0

- **The cache line sits under the header** (user, 2026-11-06: "i'd also like
  to try the cache ttl bar under the header, not top"). A needs-you card's
  cache line follows its header (and the need sentence) instead of being the
  card's top edge; the card keeps its top border, and the carousel's
  neighbours show the header alone at 59 px. Checked in a fixture sandbox at
  1728 × 1050 and 390 × 844. Not checked on the iPhone.

## Changes in 0.57.5

- **The context rail is a border** (user, 2026-11-06: "still no bar on the
  phone until i tap in the composer, then a thin line appears near the
  percentage"). The rail and its fill were 1px tall boxes; the iPhone app drew
  neither on an open card until a tap moved the line, while the Mac drew both
  at every window height and offset tried. Each is now a 3px box with a 1px
  bottom border (`cards.css`, `ar.context` only), the same look on the Mac.
  Not checked on the iPhone: force-quit the app so it loads the new CSS.

## Changes in 0.57.4

- **The context line writes its window as omp does** (user, 2026-11-06: "the
  total size should be fewer chars, ie 1M"). Since 0.49.0 the context comes
  from the radar feed first, and the feed sends the window as a bare number,
  so the line said `1000000`. `Feed.compact` writes it the way omp's composer
  does (pi-utils `formatNumber`): `1M`, `1.5M`, `272K`, `8.2K`.
- **The missing rail** (same message: "occasionally the ctx window bar is not
  visible") was not reproduced. The Mac sandbox draws the rail with either
  total, and the iPhone app is an older Tern (handshake client 4, Mac 6). The
  phone screenshots with a rail (2026-11-04) predate the feed path; the one
  without it shows the feed's `1000000`. With this fix both paths hand the
  line the same props, so the phone gets the node it drew before.
  That link is a guess; not checked on the iPhone.

## Changes in 0.57.3

- **The last card fills to the bottom** (user, 2026-11-06: "i already have
  the first card taller to fill to the top. can you give the same treatment
  to the bottom card, so it fills to the bottom?"). The carousel's open card,
  when it is the lane's last, takes the room the next card's header would
  have had (`calc(100% - 67px)`, 38 px in the idle lane) instead of keeping
  it empty; a lone card takes the whole lane. `tools/carousel-css.py` writes
  it for every layout that has the carousel.

Checked in a fixture sandbox at 390 × 844 (needs you 6/6, idle 4/4) and
1728 × 1050 (idle 4 of 4). Not checked on the iPhone.

## Changes in 0.57.2

- **The open card on the phone is whole again** (user, 2026-11-06: "These
  sides of the card are cut off"). 0.57.1 ran it flush to the roster's sides
  with no side border or radius, so it looked cut off. It keeps its full edge
  and round corners now and sits 4 px in from each side (390 × 844: 20 to
  370 px); its neighbours stay centred under and over it.

## Changes in 0.57.1

- **Phone lanes are centred** (user, 2026-11-06: "remove the outer scroller
  on the lanes so the agent cards are centered on screen, with the active card
  full screen width"). At 520 px wide or less the lane keeps no scrollbar
  gutter (`scrollbar-width: none`; the old 12 px right and 4 px left padding
  became 10 px on both sides), the lanes lose their side padding, and the open
  card runs the full width of the roster with no side border or radius. Its
  neighbours in the carousel sit centred under and over it.

Checked in a fixture sandbox at 390 × 844 (needs you, idle open and closed,
working): the open card spans 16 to 374 px and its neighbours 33.6 to 356.4 px
(`ctl tree`). Not checked on the iPhone.

## Changes in 0.57.0

The user approved the settings standard on 2026-11-06: **"Overlay + glass, tabs by rule"**.
Settings now uses Tern's native side sheet or bottom drawer, a clickable blurred
scrim, native header and footer, and three pages: General, Replies and Logos.
Changed settings show Reset instead of a default marker. Other sheets stay unchanged.
General keeps 0.56.0's Return key choice beside the eight switches.

Run `bash tools/shots.sh settings` for each page at 1280×860 dark and light,
760×900, 390×844 and 874×402, plus field, switch and dismissal checks.
The fixture sandbox proves layout and mouse interaction, not the physical iPhone keyboard.

## Changes in 0.56.1

- **No lane panel where one lane shows at a time** (user, 2026-11-06: the
  panel "looks good in desktop mode where each lane shows but not in mobile
  mode when there are chips instead of lanes"). At 640 px wide or less (the
  phone) and 500 px high or less (a phone on its side), the lane chips choose
  one lane and the lane drops its `--well` fill and rounded corners, so the
  carousel's cards sit on the pane. Wider layouts keep the panels.

Checked in a fixture sandbox with Tern glass at 80 %: 390 × 844 dark and
light, 874 × 402, 600 × 900 and 1728 × 1050. Not checked on the iPhone.

## Changes in 0.56.0

- Added the shared **Return key** setting with Auto, Send and New line buttons.
- Applied the setting to card replies, dialog answers and option notes, project
  start-agent prompts, and the common new-agent form. Existing send buttons and
  in-flight guards remain; working replies keep their delivery-choice step.
- Field hints, key caps, the dock and the keys sheet show the active binding.
- Added mode × pane-size × Return-chord tests. Pane size is a touch heuristic;
  the physical iPhone is not checked.

## Changes in 0.55.4

- **A stuck project header keeps its round corners** (user, 2026-11-06:
  "the rounded edges become square"). The header that sticks to the top of
  the projects view while its card scrolls under it drew square corners, the
  card's straight sides running up past them. The card's edge is now a layer
  over its lines (`.ar-pbox::after`) and the header draws its own edge with
  the card's top corners, filling outside them with the pane's colour
  (`.ar-phead::before`). At the card's top the box's clip hides that fill;
  lower in the card it covers the lines under the corners. A hovered or
  selected line no longer hides the card's edge.
- **The dock no longer names the selected agent** (user, 2026-11-06: "This
  is unnecessary"). Its left end showed the selected agent's title and cache
  deadline, or the past session under the projects cursor; the card already
  shows both. The dock now shows only the valid keys, and a notice while one
  lasts.

Checked with `bash tests/run.sh` and fixture sandbox shots at 1280 × 600 and
1280 × 860 (dark, light, Tern glass at 80 %), 390 × 844 and 874 × 402: the
stuck header's corner fill measured 22,22,22 against the gap's 21,21,21 under
glass. Not checked on the iPhone.

## Changes in 0.55.3

The publish is split too. After 0.55.1 it was the largest part of the poll
that one call had to finish: on the user's main window, awake, it took 30.1 ms at
the 90th percentile and 38.1 ms at most (`poll.publish`, 2026-11-06 15:16 to
15:26) of the 50 ms a call may run, and 148.7 ms in App Nap.

- **Safe points in `publish_rosters`:** after the list is built, after this
  window's own list is stored, after the merge with the other windows, and
  after each roster's store. In a poll's run a call that has run 12 ms waits
  there; called from anywhere else (a roster's open, an action, the action
  loop) the publish runs in one call, as before.
- **A waiting publish stops when its facts are old:** `Cross.published`
  counts the publishes and the background rows taken out by a bring or close
  (`background_done`). A publish that waited and finds the count moved stops
  there; the other publish, or the next action step (`dirty`), stores the
  newer list.

Checked with `bash tests/run.sh` and two real-mode sandboxes, each with a test
copy that adds 25 ms of Lua to `WModel.build` and to `WModel.key`. In 90 s,
0.55.2 tripped the timer hook 5 times and stored no list. 0.55.3 tripped no
timer, and its summary beat stayed 2 s old. Both tripped once in the roster's
`open` command, whose publish runs outside a poll.

## Changes in 0.55.2

Fixes from a review of 0.55.1:

- **Background rows stay gone:** 0.55.1 read the other windows' fleet
  (`background`) before a safe point and set it after. A bring or close that
  ended while the poll waited (`background_done`) came back for one poll and
  could be acted on again. The poll now reads it with no safe point before it
  sets it.
- **`lib/slice.luau` is loaded once** (`Cross.Slice`). A `require` resolves
  its path on every call: 200 calls took 14.6 ms in an awake Tern 0.9.12
  sandbox. 0.55.1 asked for it at every safe point,
  once per agent too. On 2026-11-06 several hook trips (`500 ms, native calls
  included`) stopped inside that `require` in `drive` and `safe_poll`.

Checked with `bash tests/run.sh` and a real-mode sandbox that stored its
list.

## Changes in 0.55.1

The big part of the poll is split too (user, 2026-11-06: "can we fix the
plugin so the big poll part gets split too?"). In 0.51.0 the poll had safe
points only after the agent rows, after the states and after the export. The
part between the agent rows and the states held the turns, `since`, the list,
the contexts, the caches, the dialogs and the queue, and in App Nap it alone
took up to 250 ms.

- **Safe points** (`lib/slice.luau`) now come after the turns, after the
  store of `since`, after each agent of the list, after the list, after the
  contexts, after the caches and versions, after the dialogs,
  and after the queue. The poll times these parts under the same names
  (`poll.turns`, `poll.since`, `poll.cache`, `poll.dialogs`, `poll.queue`).
- **No lost dismissal:** no safe point sits between the read of `since` and
  its store. When the poll waited after that store, it reads `since` again
  before it binds the handoffs and stores them, and the list takes the
  dismissals and finished turns stored meanwhile.
- **One set at a time:** the turns view and the dialogs stay local until the
  list is done. A command that runs while the poll waits sees the last poll's
  list with its own views and dialogs. The background (other windows' fleet)
  is read with no safe point before it is set, so a bring or close that ends
  while the poll waits does not come back (a review of 0.55.1 found it).

Checked with `bash tests/run.sh`, and in two real-mode Tern 0.9.12 sandboxes
with a test copy that adds 20 ms of Lua to each part after the agent rows (as
in App Nap). The 0.55.0 copy tripped 7 times in its first 2 minutes,
including its `open` command, so its roster never opened. The 0.55.1 copy
tripped no hook in 3 minutes. Its roster showed a haiku omp's finished turn,
and a dismissal (`x`) stayed through 45 s of polls.

## Changes in 0.54.0

The shared-style prototype, approved by the user on 2026-11-06:

- Buttons, quick replies and filter chips use borderless theme fills and
  8 px corners. Primary buttons use an accent tint, not a solid fill.
- The header tabs lose their enclosing border. Active tabs, selected cards,
  project lines and session rows use tint instead of accent borders or
  inset rings. Selected labels have stronger weight.
- Empty and all-clear states separate the title from the explanation.
  A search with no matches explicitly says it hides the agents.
- Reduced-motion rules disable every roster animation and transition,
  including editor carets. Keyboard focus keeps its visible outline.
- The closed start-an-agent pill, transparent dock and scroll fade stay.

The fixture screenshots cover dark and light themes, narrow and phone
layouts, selected cards, project lines, the session sheet and empty states.
The style prototype's before/after captures stay outside the repository.

## Changes in 0.53.1

- **The selection follows the last card** (user, 2026-11-05: "prompting
  the last agent in the needs you lane should probably follow the agent's
  focus to the working lane"). When the open card leaves its lane empty
  for another lane, the selection and the open card go with it, so a reply
  to the last needs you card leaves you on that card in working instead of
  on `all clear` with no card selected. A lane that still has cards keeps
  the selection as before, and a dismiss never takes it along. Code:
  `repair` in `roster.luau`; the glide (`lib/glide.luau`) holds no
  successor for a followed card and opens it at once.

Checked in a Tern fixture sandbox (`lean`, two cards dismissed): at 1280 x
860, a `yes` to the last card moved the selection to working (`2 of 2`, the
card open, the ghost leaving needs you); at 390 x 844 the `working 2/2` tab
lit up with the card open. With two cards in needs you, a reply opened the
other one there; a dismiss of the last card left no card selected.

## Changes in 0.53.0

Two choices from the radar-trio prototype (user, 2026-11-05: "A - mark. but
no "working" pill - that's already expressed by the column. and B explorer
for older"):

- **Card headers** in the agents view: the project's mark leads the title, a
  needs you card's reason is a pill at the right (`? asks · 4/6`, the whole
  label and `by rules` in its tooltip), the age is small text, and the meta
  line under the title is gone. Working cards get no `working` pill; a loop
  waiter keeps `⇄ waiting on <holder>`. The projects view is unchanged. Code:
  `Card.head_parts` in `lib/v_card.luau`, the mark is `U.tile` (moved from
  `Projects.tile`), CSS in `cards.css`.
- **Session explorer**: the last line's button reads `N older ›` and opens a
  sheet (`lib/v_sessions.luau`, kind `sessions`) with every listed past
  session and the selected one's summary; `o` opens it too. The older lines
  inside the card are gone (`ui.older` and its `o<n>` paths). Summaries are
  real: the host reads them on demand, only for the sessions an open explorer
  lists (`Past.SUMMARY_SCRIPT` in `lib/past.luau`, see **Session summaries**
  under How it works). The fixture has canned summaries (`fixture.summaries`),
  one session without (`atlas-docs`' second).

Checked in a Tern 0.9.12 fixture sandbox (no warnings in its log) at 1280 x
860 dark, 760 x 900 light, 390 x 844 and 874 x 402: the headers in busy6 and
the baseline (mark, title, reason pill and age on one row; a working card's
mark, title and age; a carousel neighbour's header row the same), the
projects view's `N older ›` buttons, the explorer opened with `o`, moved with
`j` and resumed with `⏎` (the session's line said `resuming` and the button
`4 older ›`), and on the phone its list, then a tapped session's detail with
the back control. The summary reader ran read-only on the user's session
folders (see **Session summaries**). Not proven: the explorer on the iPhone
and the summaries in the user's live Tern.

## Changes in 0.52.1

A roster stays served after a plugin reload, also when Tern's session
daemon never lists its pane. User, 2026-11-05: "why didn't this card update
and move to working when I replied?" His open roster showed a frozen list.
The registry (kv `roster_blocks`) was empty, the roster's list had been
removed, and `tern inspect` listed the roster's pane as live. His daemon (of
29 October, under app 0.9.12) does not list the roster's block pane in the
host half's `tern.pane.list()`. 0.51.1 kept such a roster for its first 30 s
only, so 30 s after the plugin reload at 20:41:33 (the block's `init` ran
again) the roster left the registry, no window served it, and it showed its
last list for good.

Now a roster leaves the registry only on evidence that its pane closed
(`lib/registry.luau`):

- a window saw `pane_closed` for it. The window half writes the report to
  kv `roster_closed_v1:<window>` (the 16 newest, each for 10 minutes), and
  the block reads the windows' reports every 2 s while a roster's pane has
  not been listed; a report from before the block's `init` does not count.
- or `tern.pane.list()` listed its pane and no longer does (the 0.51.1 rule).

A roster whose pane was never listed and never reported closed stays. A
window that served a roster which left the window for 30 s while it is still
in the registry reports it too: Tern sends no `pane_closed` to the window
for a pane closed with `tern close PANE` (0.9.12 sandbox), and a paused hook
misses one.

Checked in a Tern 0.9.12 fixture sandbox with a test copy that hides every
roster pane from `tern.pane.list()` for good. 0.52.0 emptied the registry
30 s after the roster's `init`, and the fixture's empty scenario did not
show on the roster (it still said `agents 20`). This build kept the roster
in the registry for 3 min 23 s, through a plugin reload (sandbox `sync`)
1 min 10 s in, and the empty scenario then showed on it (`agents 0`). A
roster opened after that was in the registry at once. A roster closed with
its tab (`ctl tab close`) left the registry within 1 s; one closed with
`tern close` left it 31 s later, on the window's 30 s report.

## Changes in 0.52.0

The carousel, from the radar-trio prototype (user, 2026-11-05: "i think F
as default, and G as a toggle"): the phone's open card at every size. The
open card fills its lane between the headers of the cards before and after
it; the lane's other cards are their headers, shrunk and faded by distance;
a step rolls the stack in 180 ms; the lane header says `2 of 6` and the
phone's tab `2/6`; a list update keeps the open card in its place; the lane
snaps to its cards; an open loop tail shows what its holder is on; the
projects view fades and rolls the lines of the open card's project card. The
quiet carousel (the other lanes' cards too, off by default) is a setting. See
**Motion** under the agents view. Code: `lib/carousel.luau`, `carousel.css`
(written by `tools/carousel-css.py`; `tests/styles.test.sh` checks it and
the 256 KiB styles limit). The phone-only carousel rules in `cards.css` and
`lanes.css` are gone: `carousel.css` covers them.

Fix: a sheet opened from the projects view (settings too) is drawn over the
sticky project-card headers; since 0.50 the headers showed through it
(`sheets.css` raises the layer; found in the radar-trio prototype).

## Changes in 0.51.1

A roster you open is served at once, also when Tern's session daemon is
older than the app. In the user's Tern on 2026-11-05 (daemon of 29 October, app
0.9.12), the roster opened with **Show Agent Radar** never reached the
registry (kv `roster_blocks`) while `tern ls` listed its pane as live. No
window served it, and 30 s later the window removed its list. Only
`publish_blocks` removes a roster from the registry, when `tern.pane.list()`
in the host half does not list its pane, and nothing added it back until the
plugin reloaded. After `tern plugin reload agent-radar` (the block's `init`
runs again, with the pane in place) the roster stayed in the registry. So
that daemon did not list a new pane yet when the block's first `init` asked
(inferred from these facts; the 0.9.12 sandbox daemon lists it at once). Now
a roster whose pane has not been listed yet stays in the registry for its
first 30 s; once it is listed, it drops out only when its pane closes.

Checked in a Tern 0.9.12 fixture sandbox, with a test copy that hides a new
roster's pane from `tern.pane.list()` for its first 3 s. 0.51.0 kept the
registry empty for 40 s after the open. This build listed the new roster at
once and still listed it after 40 s. A closed roster left the registry within
4 s.

## Changes in 0.51.0

The list no longer stops while the Mac is locked. On 2026-11-05 the display
went off at 18:29, and macOS put the Tern app in App Nap (priority 4 in `ps`).
Its Lua then ran about four times slower: the main window's poll (19 agents)
went from a 12 ms median to 48 ms, and after 18:35:56 no poll finished. Each
one ran past the 50 ms a window-half call may run, and Tern stopped it in
`publish`, before it stored the list, and paused the hook; the relay moved the
poll to the sleep loop and then the watch loop, which tripped in turn. The
roster, also on the phone, kept the list of 18:35:56 (47 minutes when it was
found), and the bar showed another window's empty queue.

- **A poll goes on over several calls** (`lib/slice.luau`). The poll runs as a
  coroutine with safe points after the agent rows, after the states and after
  the export. A call that has run 12 ms ends its part at the next safe point,
  and the next call goes on from there with its own `cx`: `Cross.poll_soon`
  makes that call at once, and a driver's beat, an event or a command that
  comes first goes on with the poll instead. No new poll starts while one
  waits. No safe point sits between the read of `since` and the writes that
  follow it, so a dismissal or a finished turn stored in the meantime is not
  lost. Awake, the median poll of 19 agents (12 ms, its safe points at about
  6 and 10 ms) still ends in one call.
- **Timings:** `poll` is the time of one call of a poll; `poll.calls` counts
  the calls of a poll that needed more than one.
- **Host fix:** the judge copied a turn's blocked to-dos with `table.clone`,
  which refuses the decoded JSON arrays that the feed (0.49.0) gives (they have
  a protected metatable). From 16:18 on 2026-11-05, each turn with a blocked
  to-do failed the host's tick (`tick failed … table has a protected
  metatable`): the turn got no judged reason, and the rest of that tick did
  not run. The list is now copied element by element.
- **Fixture:** `fixture-slow` makes each of the fixture poll's two parts 25 ms
  slower, as in App Nap.

Checked with `bash tests/run.sh` (new `tests/slice.test.luau`). In Tern
0.9.12 fixture sandboxes with `fixture-slow` on, 0.50.0 tripped four times in
70 s (pauses of 5, 10, 20 and 40 s, as in the live log), and its window
summary went 39 s without a store. This build tripped no hook in 70 s and
stored the summary every 10 s. A real-mode sandbox ran a haiku omp with a
test copy that adds 18 ms to each part of the real poll (72 ms for each
poll). The app was in App Nap for part of that run. In ten minutes no hook
tripped, each of 197 polls took 4 calls (`poll.calls` 4/4/4), and 90 % of the
calls took 19.6 ms or less; the roster showed the agent's new turn.

## Changes in 0.50.0

Glide animates the open card when its agent changes lanes. This release
keeps the 0.49.0 performance changes. The combined build passes
`bash tests/run.sh`; a Tern 0.9.12 fixture sandbox confirms the outgoing
card and destination entrance through a quick reply, with no plugin warnings.
The wider motion checks below used the pre-rebase glide build.

## Changes in 0.49.0

This release reduces repeated work in both halves. The implementation has
not yet passed its release gates or sandbox run; the probe results below
test the Tern runtime, not this complete plugin.

- **Window work:** the agent poll runs every 3 s, with immediate state and
  finished events. Settings refresh at most every 5 s; a settings change
  still reads before writing. Focus changes export without another agent
  poll. Other-window reads run every 5 s. Session projects reuse the pane
  list from the poll. Waiting agents share one dock read with dialog parsing.
  Receipt errors still need `cx.agents:list()`: `cx.agents:get()` exposes no
  `delivery_error` field.
  Seen-state renewal runs every 60 s, below the two-minute retention limit.
- **Stored values:** roster lists change only with their content, while the
  summary carries revisions and a 10 s beat. `turns_v2.at` advances only
  after a successful changed write. Each key has its owning writer;
  readers copy records before mutation and guard missing or invalid values.
  Large lists, turns, past sessions and versions now use the A/B file store.
  Failed reads keep the last good value, including after a host reload.
- **Host work:** the transcript stat gate, feed reader and file-based version
  lookup replace repeated shell work. Background-window checks run every
  five minutes, or when windows change or a request arrives. Past-session
  checks run every ten minutes. The layers reader checks availability once,
  then every ten minutes only while a layer is on.
- **Recovery and load:** revive waits for 150 s of stale data and respects
  published hook pauses. Fixture code loads only in fixture mode.
  Action code loads when needed. The watch child starts from the first
  sleep callback and runs every 60 s, never from module load.
- **Actions:** an act link wakes the home window immediately. The 1 s
  serving loop remains as a fallback in each owning window.
- **Details:** unchanged subagent files skip their tails; idle cards refresh
  the listing every 5 s. Transcript shell-word parsing collects text pieces
  instead of repeatedly copying a growing string. Fresh feed data supplies
  turn details, context, state, tools, to-dos, usage and current-process
  subagents; omitted details still use the transcript.
- **Timings:** `agent-radar perf` records p50/p90/max every ten minutes,
  split by poll part, kv write and callback, with wall and Lua-clock times.
  Polls over 100 ms also produce a rate-limited slow line.
- **Judge:** one `omp auth-gateway stdio` process per judgment, with a 7 s
  limit; the host allows 15 s. A failure skips omp for 10 minutes.

**Several windows.** Each window must keep its own agent poll: Tern's API
cannot list another window's agents. The export-lease holder computes shared
merged views from the published per-window lists. Other windows reuse a view
only while the holder's revision is fresh and its input matches their own.
After more than two holder heartbeats, or with no usable holder, they compute
their own view. Action execution stays in the owning window because its
`cx` controls the target agents, surfaces and layout. There is no single
global agent poll or global action executor.

### Optional omp status feed

`omp/tern-radar-feed.ts` keeps one file per interactive main session at
`~/.omp/run/tern-radar/<session-id>.json`. It includes the state, turn, tools,
to-dos, usage, cache clock, context and subagents. The writer uses 0600 files,
a 250 ms debounce, and a 60 s heartbeat. Normal shutdown removes the file.
The full schema and limits are in [omp/FEED.md](https://github.com/OrgMentem/simul/blob/main/omp/FEED.md).

Install from the checked-out plugin folder with `omp/install.sh` only when
you want every new interactive omp to load it. Remove that link with
`omp/install.sh --remove`. Running omps need a restart. Do not install from
the temporary development worktree. `TERN_RADAR_FEED_DIR` changes the folder
for an isolated canary; set it for both omp and the sandbox daemon.

The host accepts only schema 1 with matching session identity, valid nested
fields, an age below 90 s and a pid that passed its liveness check.
One batched `ps` checks due sessions at most once per 60 s per session; an
answer holds for 90 s, so it covers the next check while that one runs.
The small host-owned `feed_pids_v1` memo keeps that cadence through reloads.
Unknown or dead pids do not qualify. A failed read never empties carried
facts. A missing, invalid or stale feed returns the pane to transcript
reading. The 60 s writer heartbeat stays inside the 90 s age, so a late
timer no longer selects the fallback. Dead-pid detection can lag by up to
90 s; pid reuse remains a limit.

The feed does not replace BTW history, past sessions, or older-process
subagent history. A long final message or an omitted detail needs the
transcript. The host uses exact `omp_session_file` links; it does not guess
an unlinked pane from feed cwd. Non-TUI omps and omps without the extension
continue to work through the transcript path.

### What the sandbox proves, and what remains

Tern 0.9.12 probes on 2026-11-05 established these runtime facts:

- `kv.get` returned fresh mutable tables. The first get after a changed
  199 KB store took about 0.65–0.85 ms in five samples.
- Concurrent `tern.fs.write` calls exposed empty and partial files.
  A low-load run passed 200 reads, but that does not make writes atomic.
  The A/B protocol therefore checks both file shape and pointer revision.
- `cx.agents:list()` and `cx.session:panes()` saw only the calling window.
  Host `tern.pane.list()` saw both windows, but supplies no agent-state API.
- Host timers continued for 30 s with both windows closed.
- A completed fetch woke a sleeping window. Both halves honored a
  120000 ms timeout. This release adds no fetch helper or background service.
- Repeated file and kv calls tripped the 50 ms window budget. JSON
  encode/decode loops ran beyond 400 ms without a trip. These measurements
  do not isolate each parser, allocation or syscall cost.

**Still required for 0.49:** load both halves in a sandbox, including the
window's 200-register limit; run the existing and new tests; compare feed
facts with transcript facts through prompts, asks, model changes and compaction;
test dead, reused and unknown pids; corrupt and race status files and A/B
slots; reload the host during reads and writes; prove that idle kv writes
stop; prove merged-view takeover with two windows; exercise actions and
dialog parsing; check the act-link wake, pause hold and revive delays;
and inspect desktop, narrow and phone layouts. No release latency, memory,
CPU or process-count improvement is claimed until that run measures it.

