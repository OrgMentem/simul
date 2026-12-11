# Simul and Spheres changelog

## Changes in 0.382.0

- **Secrets for MCP servers.** Move a password or token out of a server's
  environment or headers. Kit encrypts the value with SOPS and age. On a
  Mac, you can use an existing Keychain entry instead. Kit shows whether
  this host can use the secret without showing its value.
- **Git in the Kit folder.** Turn on Git to record changes you apply or undo.
  Review changes you made outside Kit before committing them. Push when you
  are ready to share. Kit checks for secrets before it commits or pushes.
  A spheres file outside the Kit folder has no Kit commit.
- **Kit on the devbox.** The devbox receives the bundles and spheres file,
  without the secrets. Sessions start without servers whose secrets the
  devbox cannot read. Kit names the host that manages changes. To manage
  your own copy on another host, select **Manage here** and confirm.
- **Limits.** Do not run `git remote set-url` during a push: it can change
  where Git sends the files after Kit checks the address. After a crash,
  temporary Git files can contain unencrypted values until the next Kit Git
  command. **Manage here** stops if chezmoi supplies the spheres file.
  The first switch to Kit on the devbox can interrupt service until the
  next delivery run.

## Changes in 0.381.0

- **Crew tabs show each member's project.** When the members of a crew
  run in more than one project, each tab shows the member's project mark
  in place of the lane dot. It is the mark of the card header: the
  project tile, with the reason badge or the working spinner on its
  corner. The tab's tooltip names the project. A crew in one project
  keeps the dots.
- **`;` and `'` stop at the first and the last crew tab.** Before, a step
  past the last tab went back to the first, and a step before the first
  went to the last.

## Changes in 0.380.2

- **The open card stays with its agent.** When an agent moves to another
  lane by itself, its open card goes along and stays open. For example,
  a message from another agent can start its next turn while you read
  its reply, or the turn you watch can end. Before, Simul opened the
  nearest card of the old lane, so the card changed while you read. A
  move that your own act causes still opens the next card. Examples
  are a dismissal, an answer that keeps the card in place, or a send to
  an idle card.

## Changes in 0.380.1

- Opening Spheres from Projects no longer raises an error.

## Changes in 0.380.0

- **Skills for your project.** Kit suggests skills for packages it finds in
  the project's manifest. **Review skills** shows the local files or fills
  in **Add source** for a known public source. If you already have the
  source, **Use in** offers an **Also use** draft with **Undo**.
- **Not read in 30 days.** Kit uses checked omp session records to show
  skills with no recorded reads in a sphere. **Turn off in** opens a draft
  that leaves the skill file in its bundle.
- **Known limits:** Kit suggests only skills it can match to a known package
  or explicit skill metadata. If the public source has no tag for the package
  version, Kit shows that it uses the default branch. Kit does not count reads
  outside the omp records it checks. It does not show an unread notice when
  coverage is incomplete or fewer than two sessions provide evidence.

## Changes in 0.379.3

- **A worker whose report its lead took stays out of Needs you.** A
  crew card could go back to **Needs you** for a worker that had
  already reported to its lead, when Simul read the worker's turn
  again (for example after a reload).

## Changes in 0.379.2

- **A parked card that Tern does not list stays dismissed.** With
  **Dismissed cards** set to **Return**, such a card that you dismissed
  inside its snooze alert time came back to **Needs you** at once, and
  again 30 seconds later, until Simul's host half recorded the dismissal.
  Now it stays in **Idle**, as a listed card does.

## Changes in 0.379.1

- **A steer edited before it is queued keeps your edit.** When you typed
  over a sent steer or follow-up before omp queued it (for example `okay
  now` over `ok`), the field lost the start of your new text. Simul now
  removes the sent text only when you added text after it.
- **Return on New agent opens the project you chose.** When the project
  list sorted again while the sheet was open, Return opened the project that
  then sat in the same row. The cursor now stays on the project.
- **Two spellings of one folder no longer share a transcript.** Two agents in
  `/tmp/app` and `/private/tmp/app` both read one agent's transcript, so
  both cards showed its cache and turns. They now count as two agents in one
  folder.
- **A message you send from a roster in another window is not lost.** When
  a Simul pane moved to another window, its old window deleted the pane's
  outgoing actions and kept deleting them for 10 seconds, so a send could
  stay unsent. With two Simul panes, one pane could turn the other's sent
  message into "the text is gone".
- **Agents use Simul's tools to start and message agents in more cases.**
  Simul now also catches `env -u`, `nice`, `sudo`, a here-document, and a
  comment or `echo` that names a sandbox variable, so such an agent is
  recorded with its parent.

## Changes in 0.379.0

- **Kit survives a hostname change.** Kit journals and consent now use a
  host ID that Kit stores once, not the computer's name. Undo, recovery and
  folder moves keep working after the name changes. A new grant replaces
  consent saved for another host. Kit never uses that consent.
- **Kit page.** A journal that is gone no longer locks every Kit write. A
  second Spheres check no longer leaves a write busy. Done and Undo on a
  source change keep a parked draft and picks. Notice marks follow a light
  refresh. The footer names the keys for Pick and Move. A closed roster stops
  its Kit timers.
- **Secrets in rules.** Kit finds credential names with a prefix, such as
  `DB_PASSWORD` or `STRIPE_API_KEY`, and checks each assignment on a line.
- **Folder moves.** A resumed agent gets its path flags and program at the
  new place. Git remotes of repositories inside the moved folder are planned
  and checked. Bundle membership edits in Kit journals move with the folder.
  Pins wait while a move can still update them.
- **Past sessions.** The session explorer keeps the chosen session when the
  list changes, so Resume opens it. A session resumed outside Simul leaves
  the closed list. A failed transcript listing keeps pane links.
- **Other fixes.** Windows publish their pane rows after a daemon restart.
  Spheres writes `spheres.json` durably and keeps its mode. /new keeps the
  restart note after a module failed to bind. The Hindsight layer reads file
  times on Linux. The default Agents row no longer counts as a user choice.

## Changes in 0.378.3

- **A card that you dismiss near the end of its cache stays dismissed.** With
  **Dismissed cards** set to **Return**, a dismissed card comes back to
  **Needs you** at its snooze alert. A card that you dismissed after the
  alert also came back, at once or 30 seconds later, until its cache went
  cold. This happened again after each dismissal. Now such a card stays in
  **Idle**. A card that you dismissed before the alert still comes back
  once.

## Changes in 0.378.2

- **A long reply shows whole after the agent continues.** An agent can end a
  reply and then continue in the same turn, for example when a background job
  finishes. Its card cut that reply at 2,000 characters and said "The rest is
  in the pane". The card now shows each reply of the turn whole, up to 6,000
  characters, wherever it is in the list. Other long messages still stop at
  their last whole line.

## Changes in 0.378.1

- **Other answers go on the first Submit.** An Other answer with a line break
  no longer comes back to its card after about 20 seconds with "omp did not
  take the answers in time". A form with two long Other answers no longer
  stops in the same way.

## Changes in 0.378.0

- **Start budget.** Kit shows the estimated context cost for each sphere and
  compares it with the Start budget. Set the budget in Simul Settings or in
  **Kit display** in Spheres.
- **Broken items.** Kit flags skills with no description or invalid front
  matter. It gives only the line number for a possible secret in a rule.
  It also shows an MCP server if omp logged a failure since its config last changed.
- **Updates before you start.** The new-agent form shows **N updates waiting**.
  Select **Review** to check them or **Start anyway** to start the agent.
- **Learned skills.** Move a learned skill to its sphere. Select **Undo** to
  reverse the move. Kit no longer uses the term “reach.”
- **Known limit:** If two skills share a name, the context estimate can include
  the skill that does not win.

## Changes in 0.377.0

- **Sources in Kit.** Add a source, review the items it supplies, and resolve
  conflicts before applying a change.
- **Known limits:**
  - Kit does not offer a conflict choice when a file and a folder need the same path.
  - **Undo Add** leaves old downloaded files on disk.
  - **Use my Git login** runs Git with an empty home folder. Helpers that need
    files there can fail, such as `store` without `--file`.
  - **Make this one win** can refuse if it needs to reorder an inherited unmanaged bundle.

## Changes in 0.376.0

- **omp tells Simul when it takes your reply.** Simul's omp extension now
  reports each message omp gets: held in its queue, taken into the
  conversation, or given back to its own field. Simul no longer reads omp's
  screen for this, so a long session, a repeated text or a redrawn
  transcript no longer ends in `Delivery not confirmed`.
- **An omp that started before this version, or runs without Simul's
  extension, counts a reply as sent once Tern takes it,** as other agents
  do. Its next start brings the reports.
- **A refused prompt says where your text is.** When omp refuses a prompt
  (for example, it has no key for its model) or you take a queued message
  back, the card says `omp put it back in its composer`.

## Changes in 0.375.5

- **The same text as your last send goes with one send.** The field no
  longer says `You sent this text before`, and a repeated reply such as
  `continue` no longer needs a second send. A send whose delivery is
  uncertain, and code that runs, still ask for a second send.

## Changes in 0.375.4

- **Kit can change skills that chezmoi links into its source.** When chezmoi links a bundle folder to a top-level folder of its source whose name starts with a dot, such as `.agent-bundles`, Kit changes the files in that folder. **Allow** names it. chezmoi ignores that folder, so a later apply does not overwrite the change. Source entries, Git files, chezmoi's control files and other links stay closed.

## Changes in 0.375.2

- **A pick made while a question waits runs in the right session.** Simul
  offers the pick only once it knows the agent's session, so a pick can no
  longer run in a session you resumed later. A full outbox, a stale list or
  a send that may have arrived keeps the pick waiting instead of losing it;
  the card then says "when it can send". A role switch does not wait on a
  send in doubt. Putting back a role's own level says so on the card.

## Changes in 0.375.1

- **Kit tells you who owns more chezmoi paths.** A broken link in the chezmoi source no longer stops the check. For a new path, Kit reads the names in the chezmoi source, so a template that needs a password manager or an encrypted file no longer blocks it.
- **Kit says why it could not check a path.** The message gives the cause, such as a missing chezmoi program or a template that needs another program. **Check again** shows only when the next check can give a different answer.

## Changes in 0.375.0

- **A failed turn says why.** When a turn stops with an error, its open
  card shows **Failed**, how long ago, and omp's reason: a provider error,
  a used-up quota, a sign-in problem or a refusal. A long JSON or HTML
  error shows only its message or page title. When Simul has no reason
  to show, the card still says that the turn failed.

## Changes in 0.374.0

- **Hand off, compact or switch roles while a dialog waits.** The menu of
  an omp card with an open question now offers **Hand off context**,
  **Compact context** and **Switch to** under **After you answer**. Simul
  runs your pick once you answer and the agent is back at its prompt. Until
  then the foot of the card shows it, with a × that cancels it.

## Changes in 0.373.0

- **Close a crew worker with an undo.** `x` or × on a crew worker's tab now
  closes it at once: its tab, lamp and count go, the next tab opens, and
  **Undo** `u` brings it back. The lead still asks first, and its sheet says
  how many workers stay open as loose workers.
- **Undo in Arena and on closed windows' rows.** A close there
  also happens at once and waits six seconds for **Undo**. A working agent
  still asks first.

## Changes in 0.372.2

- Kit checks whether chezmoi manages a file before changing it in a plain folder. You no longer need to copy a command to the host.
- The info icon now sits at the top right of **Kit display**, like the one in Focus. Select it for the legend or to restart the Kit tour.

## Changes in 0.372.1

- **Run a script with arguments.** On the Mac, a plain code block now
  offers **Run** for a path with plain arguments, such as
  `./tools/check --fast docs`. The path can contain `@`. Quotes, pipes,
  redirects, wildcards and variables still leave only **Copy**.
- **The phone shows only Copy on a code block.** Tern offers **Run** on the
  Mac and Linux. The guide now says so.

## Changes in 0.372.0

- **Move learned skills.** Use **Move to…** for one skill or several items together. The checkmarks show your picks. Kit warns if the current view hides a pick. **Dismiss** clears a review entry without changing the item.
- **Kit tour.** The first visit offers a short tour. Open **Kit display › Kit hint** for the legend or to take the tour again.
- **Check with omp.** Before you download, Kit explains which omp package it needs, where it goes and what it checks. You can keep using estimates.
- **Files that chezmoi may manage.** When Kit cannot verify the owner, select **How to check…** for the command and the next step.

## Changes in 0.371.2

- **Run a script from its path.** When an agent puts a path such as `./run`
  or `~/tools/check` alone in a plain code block, click **Run** on the Mac.
  The output appears below the command, just as it does for shell blocks.

## Changes in 0.371.1

- **One card for a project whose agent works in a subfolder.** An agent
  in a subfolder of a repository no longer adds a second card with the
  parent folder in brackets, such as `site (org)`. Only a different folder
  with the same name gets the brackets.

## Changes in 0.371.0

Kit has a new layout on the Mac and the phone. It keeps the same matrix:
spheres are columns and bundles are groups of rows.

- **Rows are quieter.** An item's icon is also its pick control. On the
  Mac, point at a row to see the ring. On the phone, tap the icon. The
  ring on every row is gone. The pointer shades the whole row, and the
  marks sit beside the names in a wide window.
- **Counts have labels.** The pane beside the matrix lists each sphere's
  **Items** and **Context**, and what each bundle adds to the sphere in
  view. The headings row shows names only. The figure that stood in a
  bundle's heading is gone. Without the pane, the info button (ⓘ) shows
  the counts.
- **Each mark has one meaning.** A slashed circle is a deny, a lock is a
  restricted list, and a power mark is a file that turns the item off. A
  lost item shows the word. The info button shows the legend. Kit's
  display control has its own icon, not the layers icon of Projects.
- **Learned skills and faults have a control each.** Each control opens
  its own list. A fault count now equals its rows: the faults list also
  shows scan notices, such as a file that Kit cannot read, and you can
  open that file from there.
  **Leave as it is** also clears an item that is off in its file, has a
  namespace or is lost, until that file changes.
- **A cell denies in one click on the Mac.** Select a dot to draft a deny.
  Select a denied cell to draft the lift. Select the cell again to take
  the draft back.
- **Kit asks before its first change to a folder.** The **Consent in
  place…** button is gone. When a change needs your permission, Kit asks,
  and **Allow** continues with the same change.
- **The details follow the cursor.** In a wide window, `j` and `k` change
  the item that the pane shows. In the **Move to…** sheet, the arrow keys
  choose a bundle and Return selects it.
- **An estimate is a chip, not a banner.** The line above the matrix is
  now **Estimated reach** in the headings row. On the phone it leads the
  list and scrolls with it.
- **A draft says what it does first**, for example "Deny · deploy in
  acme". The line beside **Undo** repeats it.
- **Empty placeholders are gone.** A sphere with no bundle folder has no
  group in the matrix. **Move to…** still lists it.
- **The phone.** Every Kit control is at least 44 px tall. A sheet is as
  tall as its content. With the phone on its side, the list has two
  columns.

## Changes in 0.370.5

- **Kit's headings row drops the context count.** With one sphere in view
  and no side panel, the row no longer shows "N items · ≈Nk". The info
  button (ⓘ) now names the sphere's items and context first, on the phone
  too. A pending change still shows in the row.

## Changes in 0.370.4

- **The phone's sphere row stays on one line.** It no longer shows the item
  and context counts, which wrapped beside a long sphere name. The review
  badge keeps its count, and a pending change still shows in the row.

## Changes in 0.370.3

- **Kit on the phone has one row less.** The review control is now a round
  button in the sphere row. A badge on it shows how many items wait. When
  the review is on, the button is filled and the sphere row counts the
  items to review.

## Changes in 0.370.2

- **Kit folds only long groups.** A bundle shows all its skills up to 20.
  Past 20, it shows 12 and folds the rest behind "… N more". Before, Kit
  folded every bundle after 5 skills.

## Changes in 0.370.1

- **Kit has no page row.** Kit shows up to 300 rows, then one "… N more rows"
  row at the end of the list. Press it, or move past the last item with `j`,
  to see more. The rows you see stay in place. The arrows for more than six
  spheres sit in the headings row.

## Changes in 0.370.0

- **New project:** Simul suggests a sphere to base the project on and shows what
  agents will load. **Adjust** keeps the link with your changes. **Break link**
  and **Use** change it later, with a draft and **Undo**.
- **Known limits:** **Use** does not show an order change among remaining bundles
  when bundles are also added or removed. The Git forecast can miss markers inside
  `.git`, such as `.git/refs/heads`.

## Changes in 0.369.6

- Kit looks like its design again: standard buttons and chips, tighter spacing on every size.

## Changes in 0.369.5

- **The interrupted note shows only when you stopped the turn.** The card
  says "Interrupted · 3m ago" when you pressed Esc. It no longer shows for
  turns that omp ended itself, such as a restart after its process exited
  or a rule that stopped the agent. A new prompt after your stop also
  clears the note.

## Changes in 0.369.4

- **Crew tabs drop the "· 1".** A crew member that needs you shows its
  reason's icon on its tab. The "· 1" after its name said the same thing.

## Changes in 0.369.3

- **Concurrent edits to the spheres file wait for each other.** A writer
  waits longer while other writers finish. It still stops if one writer
  holds the lock for two seconds.

## Changes in 0.369.2

- **Answers between replies, refined.** An "After …" line stays with the
  reply it leads. A card with your answers between replies opens at its top,
  so the earlier reply stays in view; a long one keeps the place you left it.
  Simul no longer gives an agent's reply the time of a different reply, and
  a card you come back to keeps its place only when the order did not change.

## Changes in 0.369.1

- **A long deck card shows all its text on the iPhone.** The fix in 0.368.2
  worked on a Mac but still cut the text on the iPhone. The card now grows to
  show all of it there too, and you scroll down to its buttons.

## Changes in 0.369.0

- **A card says when you interrupted its turn.** When a turn ends because
  you interrupted it (Esc in the pane), the open card shows
  "Interrupted · 3m ago", or "Interrupted before it replied" when the agent
  wrote no text. Before, such a card showed your message and nothing else.

## Changes in 0.368.2

- **A long deck card shows all its text.** On a phone, a deck card with more
  text than fits now grows to show it, and you scroll down to its buttons.
  In 0.368.1 the rest of the text was cut off.

## Changes in 0.368.1

- **A deck fits the phone's screen.** Once you enter a deck on a phone, its
  card shrinks or grows so that the question, the card, its buttons and
  Submit all show at once. Before, the bottom of the card was cut off.
- **A deck glides into view.** After each answer the card scrolls smoothly
  to the deck, rather than jumping.

## Changes in 0.368.0

- **A close joins the closed line at once.** When you close a card, its
  session shows in the closed line at the foot of Idle right away, instead of
  10 to 30 seconds later. The line lights up and its count pops, so you can
  see where to find the session after the undo time. In the open line, the
  new row slides in; while the close can still be undone, a tap on that row
  undoes it.

## Changes in 0.367.5

- A folder move recovers its agents when a window closes at the wrong moment,
  and a **Retry** that finished before an upgrade does not run again.
  The known limits of 0.364.0 are fixed.

## Changes in 0.367.4

- **Submit comes into view after the last card.** On a phone, once every
  card of a deck has an answer, the card scrolls down to Submit, so you can
  send without a scroll.

## Changes in 0.367.3

- **Your answers sit where you gave them.** In a finished turn where you
  answered a question partway through, the replies the agent wrote before
  your answer now show above your answers, not below them. Agents that
  started before this version show the new order once Simul has read their
  session.

## Changes in 0.367.2

- **Agents: tables in closed cards, fixed.** The change in 0.366.8 did not
  reach the cards: a closed card still showed the table on one line. It now
  shows the words of the reply without its tables.

## Changes in 0.367.0

- **Less to read before a question.** The messages an agent wrote since your
  last answer now fold into one line above its question: how many there are
  and the first sentence of the newest. Click or tap the line to read them,
  each with its time. When the question says little of its own, the agent's
  last message stays open under the line.

## Changes in 0.366.9

- **Subagents & jobs in two windows.** When two windows show the list for
  different agents, each now reads its own agent's subagent files in turn, so
  neither list waits on the other.

## Changes in 0.366.8

- **Agents: tables in closed cards.** A closed card shows the words of the
  agent's reply and leaves out its tables, so the preview no longer fills with
  table pipes and dashes. A reply that is only a table shows it on one line,
  its cells separated by dots. The open card still shows every table.

## Changes in 0.366.7

- **Subagents & jobs: two more cases.** A display-only entry in a finished
  subagent's session, such as the output of `/tools`, no longer shows that
  subagent as running. A subagent file that Simul cannot read no longer stops
  it from reading the other files in that folder.

## Changes in 0.366.6

- **The deck's top shows after each answer on a phone.** Once you entered a
  deck, the card no longer scrolls its text to the end by itself, so the
  next card's top stays in view.

## Changes in 0.366.5

- **Edit spheres finds named sessions.** Projects whose omp sessions have a
  title now show up. Before, the scan skipped those sessions.
- **Faster, steadier project scans.** The scan keeps what it learned in a cache
  file, so it stays quick after a reload and with long histories.

## Changes in 0.366.4

- **Subagents & jobs holds still.** In a long turn, Simul also lists the
  subagents it finds in the session folder. It took omp's record of edits
  there for a subagent called **changes** that never ended, and it showed
  each finished subagent as running until it had read that subagent's file,
  so names came and went as you watched. Simul now skips omp's own files,
  shows a row only once it knows the subagent's state, and keeps a finished
  subagent for 10 minutes, as it does for the subagents it follows live.

## Changes in 0.366.3

- **No more "omp session folder limit".** Edit spheres read the session folder
  of a running agent as if it held every session, and stopped at a limit. It
  now reads the folder that holds all of them.

## Changes in 0.366.2

- **The deck's top stays in view on a phone.** After you enter a deck and
  after each answer, the card shows the top of the deck once. You can scroll
  from there; the card no longer pulls you back down.
- **Pass through the cards first.** A deck's card takes the whole lane only
  once you enter the deck: tap in the card's text or deck, or answer. Until
  then the headers of the other cards stay, so a pass by their headers goes on.

## Changes in 0.366.1

- **Edit spheres finds all your projects.** The project scan now remembers what
  it learned, so it reads your whole omp history within a few seconds. While it
  works, Edit spheres says **Finding older projects…**. **Partial inventory**
  and **Scan again** show only for a problem that another scan cannot fix.

## Changes in 0.366.0

- **A deck gets the whole lane on a phone.** While an omp deck is open, its
  card fills the lane and the headers of the cards around it slide away. The
  card scrolls to the deck when it opens and after each answer, so the card
  and its buttons fit without a scroll each.

## Changes in 0.365.2

- **Done matches the other buttons.** In Edit spheres, the Done button now has
  the same solid fill and border as the Find field next to it.

## Changes in 0.365.1

- **Hide keeps your projects on screen.** In Edit spheres, a Hide removes only
  that card. The other projects no longer disappear for a few seconds. A move
  into a sphere also keeps the cards on screen while Spheres checks the folders.

## Changes in 0.365.0

- **Start over in a deck.** After your first answer, a deck shows
  **Start over**. It takes back every answer and shows the first card again.
  On the Mac, `⇧⌫` does the same.
- **Quicker undos in a deck.** You can tap Undo again at once to go back
  more cards. Each tap goes without a wait for the one before it, and Undo
  fades in place until the card shows the result.

## Changes in 0.364.0

- **Kit can keep your bundles in one Kit folder.** Select **Set up Kit folder**,
  then **Give to Simul** to move a bundle in. The draft shows what agents will
  load. **Undo** reverses the move. Kit moves a provider with the files it imports.
  Another host can join with `simul kit init --existing`.
- **Known limits:** If a window closes as Simul relaunches an agent after a folder
  move, the agent can stay stopped. The page shows it so you can relaunch it
  by hand. After an upgrade, a folder-move **Retry** that failed before the upgrade
  can run once without a new tap.

## Changes in 0.363.1

- When two crew members have the same tag, their tabs no longer mix a word
  and a number, as in `HOME 1` and `HOME stunning`. If one member's title has
  no word of its own, all members with that tag get a number in pane order:
  `HOME 1`, `HOME 2`.

## Changes in 0.363.0

- **Links work in a reply with marks.** When the classifier marks an ask in a
  paragraph, Simul draws that paragraph itself, and its file paths, links and
  web addresses showed as plain text. They are links again, drawn as in the
  rest of the reply. A click or a tap opens one, also inside a mark; a click
  on the rest of the mark opens its answers. A relative path opens from the
  agent's folder.

## Changes in 0.362.0

- **A question you cancel keeps its card and its context.** When you cancel
  an agent's question, omp ends its turn. The card used to leave Needs you
  and come back a moment later with only “Question cancelled”. It now stays
  in place. Under what the agent said, a dashed box shows the question you
  cancelled, with its options, so you can answer it in the reply field.
  Your prompt stays on top of the card.

## Changes in 0.361.5

- When you step through a crew's members with `;` and `'`, the tab row now
  scrolls to keep the picked tab in view, also when it wraps from the last
  member to the first. A tapped tab that is partly hidden scrolls into view
  too.

## Changes in 0.361.4

- The built-in quick replies no longer include **keep going**. A turn with
  only steps or waits offers **ship** and **go**. A saved list keeps
  **keep going** until you change or reset it.
- **Restore defaults** in Settings › Replies now says “Built-in actions
  restored” and offers **Undo**. It is off while the list is already the
  built-in one.

## Changes in 0.361.3

- Settings opens again when the classifier model is not an omp role. Before,
  the roster showed "roster.view failed: … `c` must be a list".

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
