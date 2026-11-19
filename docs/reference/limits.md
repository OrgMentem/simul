# Feature limits

See [Compatibility](compatibility.md) for platforms and Tern versions,
[Privacy and data](privacy.md) for model requests and local files, and
[Roster keys](keys.md) for controls.

## Phone layout and motion

- **The Mac's layout while the iPhone holds the pane (0.170.1):** the
  roster cannot tell its clients apart (Tern hands a block one size, that
  of the client holding the pane), so it guesses by size: under 65
  columns or 25 rows is a phone, as for the Return key. A Mac pane that
  small keeps the layout of the last larger one (its pane classes, its
  lanes' columns and their reading hold) until it is larger again. The
  Return key, the narrow row, the menus and the drawers follow the client
  in hand, so while the phone holds the pane the Mac's drawers and menus
  take the phone's form until a Mac key takes it back. Not checked with a
  real iPhone and Mac at once: a sandbox has one window.

- **Lane moves on Tern's layout transitions (0.170.0):** the transition
  belongs to the whole lanes container, so a render that must not glide
  stops every card's glide, not one card's. A lane move jumps, as a closed
  card's did in 0.169.0, during a carousel step (220 ms; quick steps 150
  and 100 ms), while a sent, dismissed or closed card folds and waits for
  its ack or the list, during a started agent's 320 ms drop-in, and for
  2.5 s after a card that came into needs you left it again. It also jumps
  when it makes a lane come or go, or brings or ends the all-clear panel:
  0.169.0 still played the open card's 320 ms exit in the old layout
  first. A render at a new pane size (a resize, or the iPhone taking the
  pane; 0.170.1) moves the cards at once too. An arrival's 420 ms dim
  fade (`ar-ld-dim`, opacity alone) can run
  while its card glides. A Tern before 0.9.27 has no layout transitions:
  there every lane move jumps. Checked in fixture sandboxes, with
  `tools/layout-diff.sh` and in `tests/carousel.test.luau`; not on an
  iPhone or with a real agent. See [Motion](../guide/motion.md).

## Cache, compaction, and cold returns

- **Cold returns (0.137.0, the plan and drawer 0.150.0, the steps in the card 0.152.0):** the summary line
  requires an idle omp with a cold cache, an active remote compaction, and an
  available undo. It does not appear for a warm cache, a working agent, or a
  compaction that omp cannot undo. See [Cold returns](../guide/cold-returns.md)
  for the choices, the plan and the exact recommendation rule.
  The 850K room target and snapcompact size (half the pre-compaction
  context) are estimates, not guarantees about the model's context limit.
  A send with no plan waits up to 8 s for the judge; the full backend run can
  take up to 20 s. The judge is omp's `judge` role when it names a TypeSafe
  decisions model, Jev 1.14 when no judge role is set; any other model gives
  no answer, and only the names-and-paths check decides. omp's
  `retry.fallbackChains` do not apply. See [Privacy and data](privacy.md).
  The recommendation can be wrong. With "When unsure" (the default since
  0.154.0) or "Never", Simul acts on it without asking, snapcompact included.
  The grey band (0.35 to under 0.45, 0.155.0) is narrowed from a first guess
  after the warm-window benchmark (`dev/research/cold-warm-bench/`), whose
  wider flag asked on 62-70% of labelled returns; the real ask rate shows in
  Settings → General. While the full context is still cached the
  recommendation is a code rule on cost and room: the summary unless the
  agent's last turn made fewer calls than the break-even (a lower bound of
  the work ahead, not a forecast) and the full context is under 70% of the
  window. The plan lives in the
  window's memory: a reload drops it. [Privacy and data](privacy.md) lists
  the local log. Settings → General shows the counters. The drawer, the plan and the setting
  were tested in a fixture sandbox (Mac window, Tern's phone shell); the
  role switch's Ctrl+P was the fixture's, not a live omp's. The steps in the
  card and their keys (0.152.0) were tested in a fixture sandbox (Tern's phone
  shell, Mac window) and in unit tests; the 70% rule for a cached full
  context was tested in unit tests and a prototype fixture (780K of 1M), not
  on a live omp near its window. The benchmark's cases are returns 5-60 min
  after idle (a proxy for omp's 6-min window), with 8 real idle summaries.

- **omp's idle compaction (0.149.0):** each omp's feed carries the settings
  that omp holds (`idle_compaction`): its global and project files and
  runtime overrides, rewritten within about 0.6 s of a config change (omp
  reloads after 200 ms). An omp started before 0.149.0 runs the older feed
  writer and shows no compaction point until it restarts. Simul cannot see a
  draft held in omp's own editor, which makes omp wait; the note then says
  `compaction due` and the line runs on. The timing follows omp 18.22's
  source; an omp that changes it moves the compaction, not Simul's point
  (after the compaction, the mark stands where it fell, from the feed's
  `compaction.at`). Only omp's idle summary keeps the dashed line after it
  (0.150.2): after a `/compact` or a threshold compaction the card is cold,
  because Simul does not restore that full context.
  The moment's icon plays when the window sees the compaction within 6 s
  (its poll is 3 s); a window that sees it later shows the dashed line only.
  The undo window comes from one probe (Opus 5.5, one-hour cache, 2026-11-17)
  and from the cache's documented lifetime; a shorter-lived cache entry would
  make the restore a cold write. Tested in a fixture sandbox (`idle-compact`
  and `idle-lapse` scenarios), not on a live omp's compaction.

- **Cold-return prices:** each omp's feed carries the prices of its model and
  of every role's model, from omp's catalog (`models`), written again when its
  model or the roles change. A model that no live omp uses or names as a role
  has no price; with no omp running, the last published prices stay.
  Anthropic's one-hour cache write uses twice the input rate;
  its five-minute cache write uses `cacheWrite`. OpenAI uses the input rate.
  Long-context price tiers apply when the catalog supplies them.
  A zero or missing price shows tokens instead of a dollar estimate.
  These estimates are not bill quotes.
  Cold-return testing uses a fixture sandbox. It does not prove touch,
  keyboard behavior, or delivery on a physical iPhone.

- **omp's roles, role order and keys:** the feeds carry `modelRoles` and
  `cycleOrder` of omp's global config and the chords each omp answers to.
  omp reads its keybindings when it starts, so a keybindings change shows
  after an omp restart, as in omp. With no omp running, the window reads all
  three once at its start; a change made then shows when an omp starts.

## Search and project history

- **Find closed sessions (0.134.0)** indexes every `*.jsonl` one level under
  `~/.omp/agent/sessions` (or the `sessions_dir` setting), not just the ten
  newest sessions per project. It matches the title, folder from the
  session header, and up to 400 bytes of the first user prompt. It finds
  that prompt with `grep -m 1`, so a long memory recall before it does not
  hide it. It does not search whole conversations. Files that Tern panes
  write now, and sessions being resumed, stay out of results. An omp
  outside Tern can still count as closed, as described under Past sessions
  below. Results follow the areas in view.
  The agents view shows at most 50 History rows, newest first, then
  `N more · narrow the search`. The project's session explorer keeps its
  ten-session limit; find itself has no ten-session limit.
  The host checks file times every five minutes, or when find opens and
  the last check is at least a minute old. It reads new and changed files
  in batches of 300. Results grow during the first build.
  Measured on 2026-11-16 with 2,845 real files: the file-time check took
  about 0.1 s, 300 reads took about 3 s, the first build took under 45 s,
  and the cache was about 1 MB. These are measurements of that folder,
  not time bounds for other folders.
  The index stores titles, folders and first prompts locally, so a reload
  reads only changed files. Its cache file is:

  - macOS: `~/Library/Caches/simul/closed-sessions.json`
  - Other hosts: `$XDG_CACHE_HOME/simul/closed-sessions.json`, or
    `~/.cache/simul/closed-sessions.json` when `XDG_CACHE_HOME` is unset.
  - With `TERN_CONFIG_DIR` (including a sandbox):
    `$TERN_CONFIG_DIR/plugin-data/simul/closed-sessions.json`.

  The fixture supplies its own archive instead of reading real sessions.

- `tern inspect` gives only working state and quiet time for closed-window
  panes. The five-minute check detects a turn ending after Simul first sees
  the pane or after you mark it done. Simul cannot read its requests. These
  rows have no open card or keys and stay out of the jump queue and bar.

- If no area has a projects folder, Simul uses the person's older root setting:
  `project_root` or `SIMUL_ROOTS`, else `~`.
  That setting can name the same folder as a `projects_folder: false` area.
  This is an accepted edge: Simul takes the path from the person's setting,
  not from the area's first path.

- Projects search does not match repo lines or branch names; a search filter
  hides the repos card. `j` and `k` do not reach its repo lines.
- The work line (provider and forge facts) has no tap action. Git facts
  reflect local state only; Simul never fetches and shows no behind count.
- **Layer providers (0.182.0).** A provider runs only from the Mac's host
  half, so the phone shows the facts but cannot run one. A provider has no
  tap action, no way to add needs-you items, and no live push: Simul polls
  it every `every` seconds (30 s at least) while its chip is on. Proven:
  the store's checks and the view in tests, and a real provider run in a
  fixture sandbox. Not proven: a provider on the iPhone's view.

## Other windows and agent detection

- A roster action uses a link to wake its home window, with a 1 s timer
  fallback. The new link path still needs its release sandbox check.
- Each window lists only the agents of its own sessions, and one window writes
  the bar's file: with agents in two windows, the bar shows only the queue of
  the window where more of them need you.
- Simul tells an agent from a script only by what Tern reports. An agent
  block with no model and no reply yet, whose program is not omp, `claude`,
  `codex` or `copilot`, does not count until it replies: for example, an agent
  Tern runs under another program's name that asks for permission before its
  first answer.
- Tern 0.9.8 reads OSC 7501 program status (omp sends it since 18.8.7) for its
  own pane icons, inbox and notifications, but plugins get only what
  `cx.agents:list()`, `agent_state` and `agent_finished` carry: not the
  `blocked` kind, the question or error text (`msg`), the progress or the
  program name, and no pane that Tern does not list as an agent block.
  Simul reads omp's transcript for those instead (checked 2026-10-31).

## Display and alerts

- **Code blocks (0.185.0):** Simul finds fences in the text itself, short of
  CommonMark: a fence inside a block quote stays Tern's own block (its
  "Copy" on hover; Simul hides Tern's own Run, which would run in Simul's
  folder, not the agent's), and where Simul cannot tell list text from
  code (a fence on a list marker's line, more than three spaces deep, or
  closed by a shallower line) it keeps the rest of the text Markdown. The
  text after a block under a list item starts a new list. Run types, with
  Tern's `cx:run`, `builtin cd -- '<folder>' && {` (zsh: `builtin cd -q`,
  which skips `chpwd` hooks), the code and `}` (fish: `builtin cd
  '<folder>'; and begin` … `end`), then Enter. A probe plugin in zsh (Tern
  0.9.28, 2026-11-19) saw the `builtin cd` reach a folder whose name holds
  a quote and a space while `cd` was a function that failed, and while a
  `chpwd` hook moved elsewhere; a `read` in the group read the terminal and
  not the next line, and a group behind a `cd` to a missing folder did not
  run. The new pane's program read `zsh` at once. bash and fish were not
  tried, and fish's handlers on `PWD` still run on its `cd`. The sandbox
  checked that a click and a phone tap reach the window with the code. No
  real tab was opened from the roster itself: the fixture records the call
  instead.
- If the rail runs out of height, it cuts off markers at the bottom.
  Use `j` and `k` to reach those cards. Each card has a state glyph.
- A reload can lose the scroll offset. It does not save animation progress
  or native text selection outside fields.
- A card keeps your place in its text only while its text box stays in Tern's
  view (0.178.0). Simul keeps the box of each card you left, hidden,
  and Tern keeps the offset, one per client window. A plugin can neither read
  a scroll offset nor scroll to one. So the place goes after a reload or a
  Tern restart, with a filter that hides the card, in the projects view,
  under a project page, while a close waits for its undo, and when newer
  places hold 32 KB of text (0.180.0; 0.178.0 kept five cards). The limit
  follows the cost: Tern holds each kept box in the window as hidden
  elements (in a fixture sandbox, 11 kept replies of about 2 KB took the
  window from 1,771 to 4,702 elements), and each render builds it again.
  Only a long reply comes back to a place: a short one still opens at its
  end, as before, because a client that has no offset for its box (a
  relaunched app, the phone) would show it at its top without that scroll.
  Working, dialog, crew and parked cards keep no place, nor does a card
  before it shows a reply, nor an agent that is not omp (Simul tells two
  turns apart by the time of the prompt in the transcript). Item 37 of the
  Stencil bug report asks Tern to keep a box's offset by its key after the
  box leaves the view.

- The layout follows the window's width, not the pane's: in a split, four
  columns of a 1728 px window still share half its width. When the last
  agent leaves the lane that holds the cursor, the cursor stays in that lane,
  which then takes no column on the Mac: no lane header is marked and `j` `k`
  move nothing until `h` or `l` picks a lane with cards (the phone keeps
  showing that lane's tab, as before).
- The text fields get no autocorrect, suggestions, dictation, space-bar caret,
  iOS selection handles or Speak on the iPhone. Tern turns those on for its
  chat and Carly fields only, and a plugin's field has no prop that asks for
  them (asked of Stencil: items 13 and 20 of the bug report). The plugin cannot
  do it with native editing either: in a Tern 0.9.11 sandbox the text system's
  correction (`ctl select-text`, then `ctl commit`) replaced a word in omp's
  composer, but in a plugin field, with or without the `edit` feature, it only
  typed the word after the old one (2026-11-04). A tap and a drag-select with
  the mouse or the Mac keyboard do work (0.72.0, native editing).
- A card's text cannot be selected on the phone. In Tern 0.9.22's phone shell
  a touch and hold selects a terminal's word with handles and Copy, but on
  plugin text it selects nothing, even in a bare probe plugin with no actions
  (sandbox, 2026-11-16; asked of Stencil: item 34). 0.135.7 put the card's
  words above Simul's keep-the-keyboard fields to allow it and the iPhone still
  selected nothing, so 0.135.8 undid it. The Mac selects card text with a drag.
- Native editing is Tern's, so a few keys changed meaning in a field that has
  text (0.72.0): Home, End, `⌘←` and `⌘→` always move the caret in the drawn
  line and never reach the roster (it binds none of them; an omp chord you put
  on one of them in your omp keybindings file for the new-agent options would
  not work while the field has text). `⏎` with a Tern selection inserts its new
  line at the roster's own cursor, not over the selection, because Tern tells
  the roster about a selection only when something replaces it. A paste of
  only an image over a selection deletes the selection and attaches nothing (Tern
  sends an edit with no text; a copied image file's path does attach).
- A pasted image reaches the roster as a paste with no text (Tern 0.9.11):
  the roster reads the Mac's clipboard, so on the phone the image comes only
  through Universal Clipboard, and a stale image on the Mac's clipboard would
  come instead (its thumbnail shows which one came).
- A window that is hidden runs its timers only when something wakes it. Agent
  output wakes it, so the sound and the export can come late while the window is out
  of sight. The bar item does not depend on it for time: it computes colours from
  the deadline itself.
- An agent that never reports `done` or `failed` (it clears its progress
  without saying how the turn went) sends no `agent_finished` event, so it gets
  no finished sound. It still counts as idle, shows in the roster and, until you
  look at it, shows the **finished** badge and takes part in the queue.
- Tern's alert stands until you look at the pane or act on the agent from the
  roster, and Tern raises no second alert while it stands. Simul follows
  the same rule, so a pane that finished twice without you looking at it is
  announced once, and an agent that begins waiting while the alert stands gets
  no waiting sound either: Tern's banner and Needs-you entry already cover it.
- Tern has no setting or plugin call for its in-app banners, so the roster
  hides them with CSS while it is the focused pane of the tab shown, as
  **Tern's agent banners on Simul** says (0.171.0 finished only; 0.172.0 all
  three behind a switch; 0.173.0 the three-way choice and **Simul's arrival
  banner**). The rules read Tern's own markup (`#banners`, `.tn-bn-k`,
  `.tn-bn-b.mono`, `.tn-pane.on`, `.tn-pane.off`, Tern 0.9.27), so a Tern that
  renames those shows the banners again. A shell command's banner is told
  apart by its `exit N · folder` line (`.tn-bn-b.mono`); an agent banner that
  ever drew that line would show. A hidden banner's timer runs on, Tern's
  (about 8 s) and Simul's (6 s): leave or enter the roster before it ends and
  you see the rest of it, so **When Simul's can't** can show both for a few
  seconds around a focus change. In **When Simul's can't**, a card that lands
  while Simul's banner cannot show (you type, another lane is in view) gets
  Tern's banner and never Simul's later; one that lands while the thumb moves
  over the lane in view gets Simul's, once the lane is still (up to 20 s).
  Crew workers report to their lead and never enter the needs-you lane, so
  with **Hide** their turns show no banner.
- A clear of Tern's alert puts back the tab that the agent's session showed
  only when this window half saw you in that session since it loaded (it keeps
  the pane a session showed from the focus events). Otherwise, that session
  then shows the agent's tab. A parked agent keeps its alert: a pane in no tab
  cannot take the focus.
- Tern clears every alert when its window opens again (a sandbox omp that
  finished behind the roster had `alert = true` before the window closed and
  `false` after it reopened, 2026-11-03). After a relaunch an agent's finished
  turn therefore rests on `since` alone: its `from`, or since 0.132.4 the
  `alerted` mark that a window put on its spell while the alert stood. One Tern
  lists more than two minutes after the window opened has lost it.

## Remote hosts and context

- For agents on a remote host (a pane that `cx.hosts:list()` does not place
  on the local machine), the project is the directory name: the `.git` check
  reads only this machine; the cache state is not read (the host half sees the
  local machine's transcripts), so only the model's rule applies.
- Pane ids can differ between windows, and the roster and the claims are
  shared. A row therefore also carries the agent's directory; when the id does
  not match it, the click opens the one agent in that directory, if there is
  just one. Windows that know one remote pane under different ids claim its
  notices separately, so each can toast it.
- The context meter exists for omp only. The feed supplies context usage and
  resolved colour steps; the composer supplies usage when no fresh feed can.
  An older omp without `getContextUsage().thresholds` keeps the percentage,
  model and window. A neutral role suppresses renderer warning colours even
  at 100%, with no warning marks or counts. Update omp to enable its configured steps.
  Tern-managed omp 18.22.0 does not expose them; a source edit does not deploy
  an omp update. Simul shows no context for any other agent.
- The cache state of an agent that is not omp is an estimate from its model's
  rule: a Claude Code agent on a subscription is cold after five minutes here,
  though Anthropic keeps its cache an hour; a wrong early grey costs a glance, as
  Collie argues, while a wrong warm would send you back to a dead cache.
- The cache state is only as good as the transcript match. See
  [Which transcript](../concepts/prompt-cache.md) for the failure cases: an agent without
  Tern's session link that shares its directory is `unknown`; an omp outside Tern
  can fool the directory match; the host half reads only the local machine.

## Session folders and project cards

- **Past sessions** on a project card normally come from omp's own folder
  for the project's directory, as `omp --resume` lists them. Sessions
  started in a subfolder or worktree have other folders. Find with closed
  results on reaches those too: matches join a card with the same folder,
  or appear on **Other folders** without a card. A session that an omp
  outside Tern still writes counts as closed, because only Tern's panes
  say which file they write; resuming it gives a second omp on it, and omp
  then moves the second one's turns to a new session file. Without closed
  search results, a card shows while its project has an agent or one of
  the window's Tern sessions holds it. With neither, only find can show
  its indexed closed sessions. The time on a line is when the session was
  last written, which can be some minutes before it closed. Resuming on
  the phone opens the session on the Mac, as the plus does.
- **Projects with no agent** come from the Tern sessions of the window the
  roster is in. A session that holds two projects gives a card to one of them
  (the one named like it, else the one most of its panes are in). A session
  that never showed a pane finds its folder only beside a known project's
  folder, and only when that folder holds `.git`. A remote pane's directory is
  left out. At most 32 sessions per window are remembered (`LIMIT.places`).
- `title`, `session`, `focused`, `alert` and `program` in `cx.agents:list()`
  are not in the SDK types yet. Without them the name falls back to the pane
  title, then the command, and every pane can toast.

## Tern runtime and background updates

- Tern pauses a hook that runs over its time budget (5 s at first, doubling
  for each new trip within 10 minutes, up to 5 minutes) and resumes it by
  itself. Sandbox probes show repeated file and kv calls can also trip the
  budget; JSON encode/decode loops did not. A pause affects that hook kind in
  every plugin. So Simul polls from three drivers of different hook kinds in
  a relay: `tern.timer`, then `tern.sleep`, then a watch loop, a `sleep` child
  every 60 seconds whose end runs a process callback. Only one driver polls
  (milliseconds of work); the others only note that they ran (microseconds). A
  driver takes over once every driver before it has been silent for 2 minutes
  while it kept running, and it logs `simul polls from the sleep loop` (or
  `the watch loop`). In that wait the window's events poll, and the bar follows
  focus changes and commands. A sleeping window stops all its drivers at once,
  so it never hands the turn on. The export does not wait for a paused process
  callback: a write with no answer after 6 seconds counts as ended, because the
  shell moves the file without it. A call of a poll over 100 ms produces a
  rate-limited slow line; ten-minute summaries record p50/p90/max for each
  measured part, `poll` for each call of a poll and `poll.calls` for the calls
  of a poll that needed more than one.
- In App Nap (the screen locked or the display off, or every Tern window
  hidden; `ps -o pri` shows 4 for the Tern app) macOS runs the app's Lua about
  four times slower, and the budget counts that time. On 2026-11-05 every poll
  of a 19-agent window then ran past 50 ms and was stopped before it stored its
  list, for 47 minutes. Since 0.51.0 a poll that one call cannot finish goes
  on in the next calls (`lib/slice.luau`), and a call that has run 12 ms ends
  its part at the next safe point. The list then comes a few calls later. In
  0.51.0 the poll had three safe points, and its middle part alone could run
  past the budget: on 2026-11-06, with the Mac locked from 14:14, one part
  took 118 ms, the hooks paused for up to 5 minutes, and every send said
  `not updating, try again later`. Since 0.55.1 the poll has a safe point after
  each of its parts (see 0.55.1) and one after each agent, and since 0.55.3
  its publish has safe points too. One native call (`cx.agents:list()`, a kv
  read) still cannot be split, nor can a publish that runs outside a poll
  (a roster's open, an action, the action loop's held-back write). Tern 0.9.12
  does not keep its app out of App Nap (item 16 of `tern-bug-notes.md`),
  but a macOS setting does: `defaults write so.stencil.tern NSAppSleepDisabled
  -bool YES`, then `tern restart`. With the screen locked, a sandbox app
  without it went to priority 4 within 30 s, and one with it stayed at 31.
  The user's Mac has it since 2026-11-06. The cost: a hidden Tern uses more power.
- A timer callback that runs over its budget also takes with it the other timer
  callbacks that were due in the same round (a `tern.sleep` callback that ran
  over did not), and a dropped callback ends its timer chain without an error
  (Tern 0.9.8, 2026-10-31). In 0.16.2 the
  action loop stopped that way, and every reply, jump and full text then stayed
  `sending…`. Since 0.16.3 each timer chain (the timer driver and the action
  loop) starts again when a paused hook resumes, a watchdog in the sleep and
  watch loops starts a chain that has been silent for 3 s (it logs `a timer
  chain stopped; starting it again`), and while the timer hook is paused the
  sleep loop does the actions once a second.

## Restarts and panes Tern stops drawing

- A restart needs omp to run in a pane of this machine and a session file that
  exists (omp writes it after the first reply). An omp that is its pane's own
  program restarts in a new pane in the same place: Tern starts it without your
  shell's setup, and the pane's scrollback starts again.
- A parked agent cannot restart until it is back in a tab, and Tern does not
  say which session it was parked in, so it comes back in the current one.
  While it is parked, its row has no last message and no context: those come
  from the window, which cannot read a pane in no tab.
- Tern can list a pane in no tab that no window call reaches (seen
  2026-10-31 for two of the user's agents, idle since 21 and 23 October; since
  then a Tern update replaced the daemon in place and the window restarted).
  Tern refused to move them ("unknown block/session, sole block already
  there, or another host"). A sandbox gives the same answers for a pane that
  another window parked, and no plugin call (move, unpark, float, arrange,
  close) reaches it: only that window, or Tern itself, can bring it back.
  Simul then shows its notice and keeps the row in its activity lane;
  its close still works, through `tern close` (proven 2026-11-02 in a 0.9.9 sandbox
  with a real omp parked by window "" and closed from a roster in window 2, and
  on the user's two panes by hand). A close of a parked agent does not check it
  again through the window first, so it relies on the host half's list, which
  is a few seconds old at most.
- `not drawn` was proven in a Tern 0.9.10 sandbox with a real omp 18.16.0
  (2026-11-04), not on the user's Tern: the cause of TOUCH's loss is not known,
  so the test closed the omp's surface itself by writing a surface protocol
  close (`ESC _ tsp;x;{"id":"s:1"} ESC \`) to the omp's tty. Tern then kept
  the agent in its list with no model (and kept its last message once the
  session had a turn), its pane's kind stayed `agent`, `cx.session:surface`
  answered nil, and `tern capture --surfaces` still gave the kept text, so
  that is no test. The roster marked it 34 s later, and its card's restart
  drew it again in the same pane; quitting omp (`⌃D`) and closing its pane
  marked nothing over 40 s. An omp started in rows mode (`PI_TUI_NATIVE=0`)
  looks the same to Tern and shows as `not drawn` too; its restart starts it
  without that variable, in Tern's own mode. An omp that never wrote its
  session file (lost before its first reply) cannot restart: quit it in its
  pane.
- A roster lists its own window's agents by default.
  **List the agents of every Tern window** (`all_windows`) adds other open
  and closed windows to their activity lanes and counts.
  With it off, the Mac note or phone view switch's hold names a closed
  window whose agents need you and offers a search.
  Search shows matching closed-window agents with either setting.
  Tern lists a closed window's key nowhere (`tern ls --window K` names only
  open windows), so the host probes keys 2 to 12, and four past the highest
  key it has seen open. It cannot find a higher-key window that closed
  before Simul saw it open.
  Only omp agents with a session file show as closed-window rows.
  Tern names no other agent's session file, and the projects view does not
  list these rows. See [Agents in closed windows](../guide/agents.md#agents-in-closed-windows).
- For an agent that is not omp, a time that Simul first saw after a Tern
  or plugin start is when it first saw it, not when the state began.
- A restart keeps the flags, the directory and the shell's environment, but
  not variables set for that one command (`PI_CONFIG_FILES=… omp`): only the
  command line is visible from outside.
- The shell, not Simul, decides which omp a bare `omp` starts. When the
  shell's `omp` is not the newest omp that Simul found, the restarted
  agent runs the shell's, and its badge stays amber.
- Tern announces the old omp's exit as a failed command (status 143) for a
  pane you are not looking at: one Tern notice per restarted agent.
- A restart does not keep what lives only in the old process: background jobs,
  an unsent draft in the composer, and Tern's scrollback of the old omp.

## Replies and dialogs

- **Sends.** The roster never sends a reply to an agent in `waiting_input`:
  probed on 2026-10-29, `ask` into an omp question dialog leaves the dialog
  open and the text arrives as a new prompt after the dialog closes. Tern gives no
  receipt, so `sent` is confirmed only from omp's transcript surface (0.135.6:
  the user rows after the newest node before the send). That depends on omp
  18.20.3's nodes: a user message is a card with role `omp.user` whose `md`
  holds the text. A later omp that draws them another way leaves every send
  `delivery not confirmed`. Tern's surface read stops at 5000 nodes; a session
  whose transcript has more top-level nodes than that cannot be confirmed (a
  5.5-hour session with about 440 tool calls had 708, measured 2026-11-16). A
  reply to an agent that is not omp (Claude Code, Codex) is `sent` once Tern
  takes it: Tern keeps no transcript of it, and this was not run with a real
  one. A refusal is read from omp's error row (0.135.9: "No API key found
  for groq." in a sandbox omp with no key); another kind of refusal that omp
  shows another way still waits the 60 s. The wait goes on while omp's dock
  shows work, by its working label; a compaction's label was taken from
  omp's source (`setWorkingRow`), not seen in a sandbox. Code (`!…`, `$ …`)
  goes through omp's composer and is `sent` once omp shows its run (a row
  with role `omp.bash`; Python's `omp.eval` is from omp's source), or once
  omp is quiet 3 s after it; omp's refusal while another one runs fails it.
  A `$ ` line that omp takes for a pasted shell prompt (`$ git status`, by
  omp's own test, copied) is a plain prompt. Another agent (Claude Code)
  gets code through `ask` as a plain text. A send that omp gives back to its
  composer (its esc, `⌥↑`) is found only by its text in omp's field: a long
  paste that omp folds into a marker there is not, and after a window reload
  (the text is kept in memory) neither is any. "Interrupt and send" gives up
  30 s after a turn that does not stop; that was checked with a fixture
  interrupt that leaves the agent working, not with a real tool that cannot
  stop. A send through omp's composer (steer, follow-up, a command, code)
  waits while omp's field holds an attachment; Simul finds one by omp
  18.20.3's markers and chips (`[Image #1]`, `<icon> #1`, `img #1`), so a
  later omp that shows them another way is not found. A new agent's first
  message that omp refuses gives a toast only when omp shows an error and
  puts the text back in its field, within 2 minutes of the start; omp's
  other ways of refusing it, and a window reload, give none. A timed-out
  receipt (60 s) stays `delivery not confirmed`; the roster offers no retry
  from it, and a resend is a new send of the same text with a duplicate
  warning. The probe sent to a sandbox haiku omp (the text showed as a new
  user message 513 ms after the send). The receipt and dispatch logic is
  tested with a fake agents API and a probe of the new code on a sandbox omp
  (2026-11-16); it was not run against your own agents.
- **Answers depend on omp's dialog as omp 18.15 draws it** (Tern 0.9.9,
  2026-11-02): the node roles (`omp.editor.ask`, `omp.ask.options`, …), the
  row keys, the `Custom answer` and `Note for …` labels of its own field, the
  `✎ ` span of a note, and the keys of its Note (`n`) and highlight (the
  arrows). A later omp that
  draws the dialog another way gives cards with the question and options as
  text and `answer in its pane`, as before 0.24.0, until `lib/ask.luau`
  follows it. Proven in a sandbox with real haiku omps, from a probe plugin and
  then from the roster: a tap on an option, Other… with an answer typed in the
  card, checks with Next, the review's Submit, two questions in one dialog,
  and a pane in a background tab and in another Tern session; each answer
  reached omp, which replied with it. Hide and Show, and back from omp's own
  field, were proven with the probe only. Notes (0.29.0): from the roster, a
  note on the third option of a single-select question and on a check of a
  multi-select one, with omp's tab in the background, reached omp's result
  (`note`, `noteOption`); from the probe, a note on the second question's
  check after the first question was answered (the arrows clear omp's "the
  one just picked"), and a note's text after an option's description. omp
  gives an answer no receipt: since 0.135.15 the window reads the dialog
  again and waits for it to change (step, question, tab, picks, omp's field,
  a form's shown fields) or close; one that stays as it was for 5 s says
  `Not answered: omp did not take the answer`. A form's answers in one go
  already wait for omp's Submit (below). From 0.175.0 no notice repeats what
  the open card on screen shows itself: omp's errors on a refused form's
  fields, or the red line above your own answer's open field. The check was run as tests; on a
  real omp form only its signature was read (it stayed the same across reads
  with no answer). Not tried: your own
  agents, a phone tap on a real dialog, a parked agent's dialog, and a note
  while you type in omp's composer (the card then refuses: `the question
  takes no note now`).
  omp 18.18 asks with an HTML form instead (0.82.0): the card reads the
  form's roles (`omp.ask.form`, `omp.ask.field`, `omp.ask.well`, …), shows
  the shown tab's fields, and each tap changes the form in the pane (a pick,
  a check, the live editor on a text field or Other) until its Next or
  Submit. Proven from the roster in a sandbox with a real haiku omp
  (18.18.6): a radio pick, two checks and Other typed in the card, a
  textarea and a number field on one tab, Next to Review and its Submit
  (omp's result held every answer), and a one-question form's Submit. Hide
  was read only from a probe capture. Not tried: your own agents, a phone
  tap on a real form, a `<select>` field, and a form with more than 8 fields
  on one tab (the card says how many it left out).
  omp 19 draws the form as one card in the transcript instead (0.174.0):
  the window finds it as the last node of the pane's `main` region and
  reads every field, the open one with its options and the folded ones
  with their pills or text (`omp.ask.card`, `omp.ask.fold`,
  `omp.ask.pill`, …). The card shows every field at once, with no tabs and
  no Review, and takes its checkbox fields' kind from the `ask` call (a
  folded field does not show it). Submit brings omp's card to the card's
  answers: a pill picks without opening its field, and a field opens for
  Other's text, a note, a text field or an option past its pills. Proven in
  a sandbox with a real haiku omp (19.0.0): from the roster, a radio pick,
  a check and Submit (omp's result held them); from a probe that ran the
  same code, Other typed, a check with a note, a text field and a select
  (all in omp's result), a textarea and an option past the pills, and a
  required field left empty (refused with omp's `Required`). The drawer
  (below) draws omp 19's card from 0.177.0. Not tried: your own agents, a
  phone tap, a password field.
- **omp's drawer in the open card (0.153.0)** depends on Tern drawing omp's
  drawer by its roles (`omp.editor.ask`, `omp.ask.questions`,
  `omp.ask.options`, `omp.btn`, …) in any block, not only in a pane's dock:
  a probe plugin showed it on 2026-11-17 (Tern 0.9.26, omp 18.22.0). The
  card draws a copy of the pane's nodes, at most 500 (a drawer of a long
  form is about 60; a larger dialog keeps the card's own rows). Proven in a
  sandbox on fixtures (omp 18.22's form drawer and omp 18.15's plain ask):
  on the Mac a pick, a check, Other… typed, a note, the tabs, Next, Submit
  (the form's answers arrived), Hide and Show, Cancel (the ask closed) and
  the dialog keys; in Tern's phone client (402 × 874) a tap on Other… and on
  Note raised the soft keyboard (`softkeys.typing`) with Tern's focus in the
  card's field, also through omp's own field step, and the typed text
  reached the field. Proven with a real omp 18.22.0 (haiku, 2026-11-18,
  0.154.1), in the phone client and on the Mac: a three-step form (a radio
  with a note, checks with Other's text, a text field) and a form of two
  `<select>` fields (omp draws each as a radio list) and a checkbox; taps
  and clicks took in 0.1 to 0.4 s, omp drew a new tab in about 0.4 s, and
  Submit gave omp the card's answers (`{"region": "ap", "workers": "2",
  "spot": "yes"}`; the note with its picked option only). Not tried: the
  iPhone (its keyboard, touch and hold), and **Add a note** in a row's menu
  on the iPhone, which opens the note field with no keyboard (tap the field;
  **Note** raises it). While one of the card's fields is open, a drag that
  starts on an option row puts the phone's keyboard away (the field keeps
  its text; tap it again); a drag on text, a tab or a button keeps the
  keyboard (0.154.1). omp draws only the tab it shows: a tab the card moves
  to shows its last copy, or omp's tab dimmed, until omp draws it (under
  0.3 s in the sandbox).
  omp 19's card (0.177.0) is drawn the same way, from the card's answers in
  omp's roles (`omp.ask.card`, `omp.ask.open`, `omp.ask.fold`,
  `omp.ask.pill`, …): Tern styles them in the card as in the pane (sandbox,
  2026-11-19, Tern 0.9.27, omp 19.0.0). The field the card shows open is
  the card's own: a tap on a folded field opens it in the card, and omp's
  card keeps its own open field until Submit. A folded choice shows its
  first 4 options as pills and `+N` (omp's own rule was seen only at 2 and
  8 options). Proven with a real omp 19.0.0 (haiku), on the Mac in a
  sandbox: pills that pick and check, a folded field opened, a radio, Other
  typed, a check with a note, a text field, an option past the pills, and
  a required field's error from the card's own Submit check; omp's result
  held every answer, the note included. Looked at, not tapped, at 390 ×
  844. Not tried: the iPhone, and omp's own note step (the card then draws
  its own rows).
  A folded choice with a pick ends its pills with a note, as omp's does
  (0.179.0): the card's own note on the first picked option that has one,
  else the note omp's folded field shows. omp's note names no option, so
  the card cannot tell which pick it belongs to: when the card unpicks that
  option and another stays picked, the note stays until Submit, while omp's
  card would drop it.
  Proven in a sandbox (Tern 0.9.28, a real haiku omp 19.0.0): a note typed
  in the card on a picked Lint, and a note saved in omp's own card, each
  showed at the end of the folded pills, also after a pick in the card;
  Submit gave omp the card's note. Looked at, not tapped, at 760 × 900, 390
  × 844 and 874 × 402 in the phone client. Not tried: the iPhone (its older
  Tern draws the note with `askcard.css`'s copy of Tern 0.9.28's rule).
  A form's options and a folded field's pills are native radios and checks
  (0.184.0): the phone checks one on the tap, before the Mac hears of it,
  and the card takes the change one round trip later. Each frame draws the
  card's answers, and a control whose `checked` changes gets a new key, so
  the phone draws it anew. Two taps within one round trip may show the
  first one's state for that round trip. A radio
  pick in omp 19's open field folds it and opens the next field with no
  answer (omp itself moves on only on ⏎); that fold waits one round trip.
  Other… still waits one round trip: its row keeps the transparent field
  that raises the iPhone keyboard, so the native radio under it does not
  get the tap. The dialog keys' row shows as a tinted row, not omp's list
  highlight. 0.184.0–0.185.7 reverted picks on the user's iPhone and 0.185.8
  took the native controls out; 0.186.5 found the cause in the plain rows
  (the card drew and judged picks from an agent copy without its answers),
  and 0.187.0 brings the native controls back on that fix. Proven in a
  sandbox (Tern 0.9.28, a real haiku omp 19.0.0, Mac and phone client):
  radios, checks and pills, the move on (skipping an answered field), and
  Submit (omp's result held every answer).

## Classifier and progress

- **Reasons are labels, not filters.** A finished turn stays in "needs you"
  whatever its reason; the label changes, and the order changes only where the
  cache does not decide (see **The queue**).
- **The card reads a request's group, not `required` (0.186.0).** An ask
  (decide, tell, sign in) counts and can take the bar whether the
  classifier calls it required or not; a step never takes the bar. On 200 of
  the user's turns the group held between runs and `required` did not
  ([Replying](../guide/replying.md#what-a-reply-asks-marked-on-it)). The
  queue still reads the classifier's kinds as before (see **The queue**).
  What was not proven: the bench measured agreement between model runs and
  two model judges of the user's replies, not his own labels; a turn whose ask
  the classifier missed (6 % of the bench's turns, mostly a yes to an offer)
  shows **keep going** and no yes or no. A step whose words the reply does
  not have word for word has no mark and no control on the card (the tray
  holds asks only): answer it in the field.
- See [Privacy and data](privacy.md) for what the classifier sends.
  The 2026-11-08 study used 400 of 1,397 turns (see
  [What it is for](../concepts/purpose.md)). Measured against the ratings of two
  other models: one call of GLM 5.3 or GLM 5.3 Flash reached a mean Cohen's
  kappa of 0.72 to 0.79 over the kinds of request, against 0.44 for the judge
  alone on the whole turn. GLM 5.3 (the default until 0.126.0) took a median
  1.9 s (p90 4.7 s) and about $0.003 a turn at list price; three runs agreed
  closely. GLM 5.3 Flash costs about $0.0004 a turn but varied from run to run. In the
  study the model's output was not valid JSON in about 0.3 % of the calls; the
  phrase rules then label that turn. What was not proven:
  - The study read every text block of whole transcripts, and so does the
    host: it reads the transcript first, also while omp's status feed runs
    (`omp/FEED.md`). Only when that read cannot reach the turn's last message
    does the classifier get the feed's replies (the end of each: 6,000
    characters of the first, 1,500 of a later one, 6,000 of the last), which
    miss text written between tool calls; the host logs each such turn. A
    transcript read that restarts past the 256 KB of candidate lines the reader
    keeps has no opening and loses the earliest blocks. How often either case
    happens was not measured.
  - The agreement is with two other models, not with the user's own labels, and it
    was measured on GLM 5.3 and GLM 5.3 Flash only. The default since 0.126.0,
    `@smol`, is whatever model your omp gives that role, and any other role or
    model you choose was not measured either.
  - The quote check collapses white space only. A model that drops Markdown
    marks or fixes a typo gives a request of the right kind with no quote, and
    the card then shows the start of the last message.
  - Three sandbox turns with a real omp (Haiku) and the default model: a question
    turn gave `asks` with one `decide` request and the copied sentence; a report
    gave `done`; with the setting `off` the phrase rules answered. The
    transcript path's labels were tested on synthetic transcripts, the feed
    path on those real turns.
  - The model row filters omp's catalogue as `omp models --json` lists it when
    the settings sheet opens (at most once in 10 minutes); a model added to omp
    since then shows after that time, and can be typed meanwhile.
  - Auto-dismiss: a turn the classifier reads as a report can still be one that
    needed you; see the evidence in **Why an agent needs you**.
  - A failed call (no omp, a status other than 200, a timeout) makes the script
    skip omp for 10 minutes, whatever the model setting; a model that wrote bad
    JSON does not.
- **A loop is only a handoff to a live agent pane** (`tern run` or `tern send`
  in the turn's own `bash` calls). A handoff to a shell pane does not count.
- **Progress is bounded.** The reader takes at most the last 4 MiB of a
  transcript on first sight and caps its output; past a cap the card says
  `progress unavailable`. It lags the agent by one host cycle plus one poll
  (about 3 s).

## Roster registration and phone chrome

- **Only one roster per window is served.** A third roster block shows
  `one roster per window`.
- **Tern's top bar on the phone (0.168.0)** is Tern's own: the setting hides
  it from Simul's stylesheet by Tern's element ids (`#tn-ph-top`, `#panel`,
  Tern 0.9.27) and the class Tern gives a tab that is not shown
  (`.tn-pane.off`). Tern documents none of them for plugins, so a Tern
  update that renames them brings the bar back, or leaves a gap or the
  roster under the bar. The rule needs `:has()`, new in Tern 0.9.14: on
  2026-11-11 the iPhone app (Tern 0.9.12) applied no `:has()` rule (0.85.0),
  and on 2026-11-18 the user's iPhone applied this one. The phone on its side is
  not checked.
