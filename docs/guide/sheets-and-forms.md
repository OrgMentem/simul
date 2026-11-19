# Sheets and forms

sheets open over the roster; `esc` or a click outside closes them. The new-agent form expands inline.

Settings fields, project-page fields and their previews share the card reply
field's 12 px corners, 13 px text and foreground caret.
Their text scrolls after four 19.5 px lines (78 px).
The new-agent fields use the same corners, text size and caret.
Its message keeps its share-based height, not the 78 px cap.

- *settings* (`,` or the sliders icon): a native glass side sheet on wide
  panes, or a bottom drawer at 60 columns or less or 22 rows or less.
  **General** holds the switches, model field and choices, and a read-only
  **Idle compaction** row with omp's own setting (0.149.0; see
  [omp's idle compaction](idle-compaction.md)).
  **Replies** holds the quick actions (0.91.0): first what a
  card shows in each state (each button with its key and chip; a tap on
  one edits its line), then one line per action (the button as it looks,
  what it sends, its states as pills, `↑` `↓` to move it, a trash), then
  **＋ Add an action**. The edited line holds the button as it will look,
  its text field and an ⓘ, the states as chips that toggle, what it sends
  and omp's notes on it (an unknown command, or one omp refuses while it
  works), and, for text, how it goes to a working agent: **now, as a
  steer** or **After its turn**. A command no omp knows warns once the
  feeds list the omps' extension, skill and prompt commands (`commands`,
  omp/FEED.md). A button text that another line has warns too. Two empty
  texts, or the trash, remove an action; **undo** in the page's first line
  puts it back, and **defaults** there puts back the default list. With
  the classifier off, a note says the phrase rules decide asks and offers,
  and a warning shows when no action shows on any turn. A project's logo moved to its page
  (0.76.0). Tabs keep the growing lists separate. The phone has one
  sideways-scrolling tab row; a short drawer scrolls the tabs with its rows.
  `1`/`2` choose a page, and `⇥`/`⇧⇥` move between pages.
  While editing a quick action, Tab switches between its button text and
  what it sends. Digits type into the active field.
  `↑↓` or `j/k` choose a row within the current page. Enter or Space
  toggles a switch, steps a choice or edits text. Only the choices take
  `←→` or `h/l`; switches do not change on those keys.
  A row at its default shows a quiet **(default)** line under its switch,
  under the chosen button of a choice, or under the model field; a changed
  row shows nothing. Backspace restores
  the selected row's default when no field is open.
  A tap or click on a switch, a tap on its row's text, and Enter or Space
  each flip the setting once, through the same shared settings path (from
  0.129.0 to 0.168.0 a tap on the switch moved only Tern's drawing of it).
  **save** or Enter saves a field; Escape first cancels its edit,
  then closes the sheet. **Close** and a scrim click close it directly.
  Changing tabs saves an open field. A field left empty takes the other's
  text; two empty fields remove the reply button.
  Fields stay in the tree so a phone tap lands on the editor itself.
  The Mac sandbox checks focus and re-opening; the physical iPhone keyboard
  remains untested for these settings fields.
  An empty logo field restores the first letter. An unreadable or non-PNG
  file shows the letter and logs one warning.
  Settings persist across windows (`tern.kv`). The defaults are:

  | Setting | Default |
  | --- | --- |
  | Sound when an agent needs you | off |
  | List the agents of every Tern window (`all_windows`): includes open and closed windows in their activity lanes and counts; off, a note names a window whose agents need you | off |
  | quiet carousel: other lanes show headers only while a card is open | off |
  | dismiss reports by themselves (experimental; see **Why an agent needs you**) | off |
  | Show areas (experimental) (`domain_focus`) | off |
  | mark what a reply asks (needs the classifier; see **What a reply asks, marked on it**) | on |
  | Classifier model: one of omp's roles, a model, or off (see **Why an agent needs you**) | `@smol` (omp's smol role) |
  | Return key | Auto |
  | Palette (the rail, the reason's badge and words, and the projects glyph): Signal, Multicolour or Mono | Signal |
  | Thumb: on a narrow screen, the side of the one row's lane toggle and of the lane rail (Right or Left) | Right |
  | Hide Tern's top bar on the phone (`bar_hide`): Simul's tab in Tern's phone app has no bar; see [Phone](phone.md) | on |
  | Simul's arrival banner (`arrival_banner`): the banner on the needs-you lane for each card that comes into it; see [Basics](basics.md#banners-on-simul) | on |
  | Tern's agent banners on Simul (`tern_banners`): Hide, When Simul's can't or Show | Hide |
  | Active card: how the card with the keys stands out (Ring or Spotlight) | Ring |

- *keys* (`?` or `? keys` in the dock): the table below.
- *restart* (`r`, the phone view switch's **Restart older omp · N**, or a
  card's **Review the restart** menu item): see
  [omp versions and restart](agents.md#omp-versions-and-restart).
  Cancel starts selected.
- *close* (the × of a working card, or `x` on one): ends the agent's
  program (`cx.agents:stop`, with no question from Tern), so a working
  agent's close goes through a sheet that names it; it starts on its
  confirm button, so `x` then `⏎` closes. Any other card's close asks
  nothing and waits 6 s for an undo (0.97.0, see the cards above); a
  background agent's close, a crew's card and the projects view keep the
  sheet. A held card is out of `j`/`k`'s order until its undo. A
  parked agent closes through `tern close` (see **Closing a parked pane**).
- *interrupt* (`i` on a working card, or the stop in an open working card's
  empty reply field): stops the turn after its own
  confirmation, as omp's own interrupt does (the TSP `interrupt` action on
  omp's composer; the running tool is aborted, a queued steer goes back
  into omp's field). Before 0.34.0 it sent Ctrl-C (`cx.agents:interrupt`),
  which omp 18.16 takes as "Clear the field": the turn went on and what you
  had typed in omp was lost. An agent with no omp composer (Claude Code,
  Codex) still gets Ctrl-C. Close and interrupt check the agent's identity
  and state right before the call (a parked agent's close checks the list
  only: the window cannot read such a pane).
- *new agent* (0.62.0, redrawn in 0.64.0, thumb-first in 0.77.0): the
  **＋ new agent** in the one row (on a narrow screen, **＋**) and
  `n` in agents open **1 where**. On a wide
  screen opening the form leaves the keyboard down; a tap on the search
  raises it (user, 2026-11-09: "first screen has a full width search box
  that i keep typing the prompt into (forgetting to select the project
  first)"). On a narrow screen the search is the one row's field and ＋
  lies over it, so ＋ raises the keyboard into it (0.85.0). Both steps
  fill the block and hide its header and roster. The form is one column
  (860 px wide, 1100 px in step 1, 680 px high at most, centred; the whole
  block on the phone) with no top row and no close button ("the close
  button is top-right, and the top row its in wastes space"): the way back
  is the round `←` at the bottom left in both steps, and `esc` still closes
  it on the Mac. The content sits above the foot row.
  **Step 1, where.** The projects, newest first (recent activity), each
  with the project's mark, name, agent lamps, needs-you count and age, and
  what it was last about: the title of the agent whose state changed last,
  else of the newest past session. Over 520 px the cards sit three across
  from the top left (two at 900 px or less; the user: "on desktop, single row
  per project wastes space. for that I prefer 2 or 3 columns"); at 520 px
  or less they are one list turned round (`column-reverse`), so the newest
  sits right above the pills and the search. The form scrolls that list to
  its foot 320 ms after it opens (a reveal during the 260 ms rise did not
  scroll it) and again when the window resizes. Right above the search are
  two dashed pills, **New project** and **Temp, no project**; each carries
  an invisible field, so a tap keeps or raises the phone's keyboard. The
  foot row is `←` (close) and the search pill ("Find a project"). On the
  Mac it has the typing from the start (caret and active edge); on a touch
  screen it looks idle until a tap searches. Type to filter
  project names or paths; `↑↓←→` choose adjacent cards and `⏎` continues.
  CSS chooses columns per client, so all arrows move one card in list
  order (on the phone's turned-round list `↑` goes to a newer project,
  lower on the screen; only a Mac window at phone width has arrows). A
  filter starting with `/` or `~` that matches no project offers
  **start in &lt;path&gt;**, so a new folder needs no separate directory
  field. `esc` clears a nonempty filter, then closes.
  **A message typed into the search** (carry-over): text that matches no
  project name or folder and is not a `/` or `~` path is a message typed
  early. The list then shows every project, a line over the search says
  “…” is no project and that the pick takes the text along, and the pick (a
  tap, or an arrow then `⏎`) moves it into step 2's message (on a new line
  after what is there). `⏎` before any arrow shakes the line instead of
  guessing a project; the first arrow only puts the cursor on the newest.
  The text goes along into new project and temp too.
  **New project.** The search row becomes the name field (a folder-plus
  for the glass, a round next arrow in the pill, `←` back to the list, `esc`
  too). Above it are the folder the name makes and what the start does. A
  plain name goes under the **New projects folder** setting, else the first
  folder of `SIMUL_ROOTS`, else the home folder, `~` (a sandbox: its
  own folder under /tmp, always) as its slug (lower case, a dash for each run of other
  characters, none at either end); text starting with `/` or `~/` is that
  folder (`~` alone, `/`, `~name` and a last part of `.` or `..` name
  nothing). `⏎`, the keyboard's return or the arrow go to step 2, which
  shows the name (the folder's), a **new** tag and the folder; `←` there
  returns to the name as typed. An empty name shakes the folder line.
  **Temp, no project.** Straight to step 2 in `/tmp/omp-scratch/<MMDD-HHMMSS>-p<pane>-<n>`,
  headed **temp** and tagged **No project** (the user: "the session isn't saved
  there, just it's outputs"). No `git init`.
  **Step 2, what.** The project's tile and name head the details (to read;
  nothing there is a control), with its directory in mono and its needs-you
  count, then up to five running agents and three past sessions (side by
  side where there is room), above the composer. Open an agent instead, or
  resume a past session, to close the form. With the phone's keyboard up
  the details stay, scrolling on their own, and the composer keeps at most
  half the room; a drag that scrolls them, from a row, a heading or the
  empty room, keeps the keyboard up.
  `←` and the project's tile lead the composer's bar, where step 1's `←`
  is, and return to step 1. On an empty message, a fresh `⌫` also
  returns; repeats within 400 ms never do. Timing uses `tern.now()`,
  Tern's monotonic wall clock in milliseconds. A new project's bar also
  has a **git init** pill, on unless turned off (a tap, or `⌃⌥g`).
  The project plus, repo plus, `n` in projects and a card's **new agent in
  this project** skip step 1. The message follows the Return key setting
  and supports pasted images.
  The composer is one box: the message, then its own bar with back and the
  start options at the left and the round send button at the right (user,
  2026-11-07: "the send button must be in the composer box, no new line").
  The message grows with its text up to 55 % of the form (50 % when the
  window is short) and then scrolls inside itself with the caret in view
  (0.76.2; user, 2026-11-09: "all input boxes should autoscroll on new
  lines (the composer doesnt)"). On the phone the worktree and git init
  pills show their icons only, so back, the pills and the send button fit 390 px.
  A new project and a temp agent have **no worktree pill** (its key does
  nothing there, and the start never requests one even if a project's
  step 2 turned it on earlier in the same form): a temp folder has no git
  and a fresh `git init` repo has no commit, so omp's
  `worktree.onStart: create` cannot work.
  **Worktree** toggles an omp-managed linked worktree through a config overlay
  containing `worktree.onStart: create`; omp chooses its base directory.
  **Model** cycles `default`, then configured `slow`, `plan`, and `smol` roles
  of omp's global config, which each omp's feed carries (`roles`); with no omp
  running, the window reads `omp config get modelRoles --json` once at its
  start. The chevron after the model opens a model picker: omp's roles,
  then every model omp can reach (`omp models --json`), grouped by
  provider. Type to search, ↑ ↓ to move, ⏎ or a tap on the selected row to
  pick, esc to close. A picked model starts `omp --model <provider/id>`.
  **Thinking** (the effort glyph at the chip's start) cycles `auto`, `off`,
  `low`, `medium`, `high`, `xhigh`, and `max`. Every form opens with worktree
  off, default model and auto thinking; it remembers nothing per project.
  Default sends no model flag. A chosen role sends its model ID without the
  thinking suffix; auto preserves that suffix as `--thinking`, while an
  explicit thinking choice wins. Model roles refresh on the Mac only.
  Tap each option to change it, or use omp's own chords (user, 2026-11-07:
  "the shortcuts should be same as omp for role/effort"): each omp's feed
  carries the chords that omp answers to (`keys`: `app.model.cycleForward`,
  `app.model.cycleBackward` and `app.thinking.cycle`, read when omp starts);
  with no omp running, the window reads omp's `~/.omp/agent/keybindings.yml`
  (or `.json`) once at its start, over omp's defaults `⌃p`, `⌃P` and `⇧⇥`. The
  dock shows the chord omp uses. Tern hands Option and a letter to a
  plugin as the letter's Option character (`π`) without the Option flag, so
  an `alt+<letter>` chord also matches that character (US layout).
  `⌃⌥w` toggles the worktree (omp has no chord for it). In step 1 `⌃⌥n`
  starts a new project and `⌃⌥t` a temp agent (no editor takes ⌃⌥ chords);
  `⌃⌥g` toggles a new project's `git init`.
  `Tab` alone stays reserved in both steps. `esc` closes the form from
  step 2 and from the list; in the name field it goes back to the list.
  The editor keeps `main.app.new.body.prompt.editor` in step 1 (the
  search, or the new project's name) and step 2 (the message); the
  closed form is an empty panel. Project cards, the two pills, the name's
  arrow and the options carry invisible fields so a tap keeps the phone
  keyboard open; the two `←` are plain buttons, so a tap on one drops the
  keyboard (the next tap on the search raises it again).
  Closing returns focus to the roster, so the next tap opens it again.
  The form keeps its slide-out (`C.TIME.leave_ms`), including after a start.
  While pending the send glyph breathes; failure keeps the project and message
  and says `could not start: <why>` right above the message field, after an
  x-circle that shakes once (0.175.0: above the field, and the one place that
  says it; a toast only when the form is no longer open for that start).
  The start keeps the roster in view
  (0.22.2; the user: "keep roster in view"): omp opens in the directory in a new
  tab of the session you are in, without moving your focus, and gets the
  prompt at once through `cx.agents:ask` (Tern holds it until omp can take
  it); then the window moves the tab into the project's session (the one with
  most agents in that directory) without switching your view, and with none
  it stays in the current session. The form closes and the new card drops in
  where it lands (no notice). (Tern's `cx.agents:start` also takes a prompt, but Tern shows its
  new tab.) A typed path may start with `~/` (your home folder); it must be a
  full path to a folder that exists, else nothing starts, and the form says
  why (`not a full path: …`, `no such directory: …`):
  Tern would open the tab in your home folder instead. If Tern refuses the
  prompt, its tab is closed again. If omp refuses it after the form closed
  (no key for its model, a login that expired), one error toast says so in
  omp's words, `The new agent did not take its first message` (0.135.13):
  omp shows an error and puts the text back in its own field, where the text
  stays. The window watches the first message for 2 minutes. The phone shows
  the same form; agents still run on the Mac.
  **A new project's or a temp agent's folder** is made by the window half
  before omp opens (`lib/new_folder.luau`; the start's payload carries
  `make = { git }`): `tern.fs.mkdir` makes it and its parents, then, for a
  new project with **git init** on, `git init -q` runs there (a process,
  so the start's ack is `making` until it ends; the end wakes the
  roster's actions, which open omp; the process has 15 s). The start is
  refused, with the form's own `could not start: …` line, and
  the message kept, when the folder exists and holds anything but a `.git`
  (an earlier try of this form that failed after `git init` can be started
  again), when it cannot be made, or when `git init` fails or times out;
  omp is never opened for it. While a process runs the start stays tied to
  its record and its ack (0.77.0 review): once the block no longer holds
  the record (a roster reload drops it, and the restored sheet may send
  again) the start fails with `the roster dropped this start (it reloaded)
  while it waited; nothing was opened`, in a toast (the roster holds no
  record to say it), and opens no omp; a finished start
  keeps its ack and replays it until the block consumes it, so a lost
  write does not turn a running agent into a failure; and a new folder has
  no project session, so its agent goes back to the session the start came
  from if you switched sessions while git ran. The phone's window half runs
  nothing; its start reaches the Mac's through the outbox as every start
  does, and the verb also refuses on iOS.
  In a sandbox (`SIMUL_FIXTURE=1`) a new project's root is
  `/tmp/simul-fixture-projects` (`SIMUL_FIXTURE_NEW_ROOT`
  overrides). Before anything is made a shell resolves the real place of the
  folder (`pwd -P` of its deepest existing part, links followed, a dangling
  link refused) and the start proceeds only when it lies under the
  resolved new-project root or `/tmp/omp-scratch`, and each resolved root
  itself lies under the real `/tmp` (a root that is a link out of `/tmp`
  is not trusted); the fixture's make-folder
  verb also still refuses a path outside `/tmp/`. So a link in `/tmp` to a
  real folder leads nowhere, and no sandbox run makes a folder in a real
  root; the fixture's agents still start on stubs.
