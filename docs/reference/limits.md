# Known limits

Simul depends on what Tern and the agent report. These limits cover missing
data, delayed updates and actions that can lose state. See
[Compatibility](compatibility.md) for Tern, omp and platform requirements.

## Phone layout and motion

See [Phone](../guide/phone.md#use-the-bottom-bar) for the bar on a narrow Mac pane.

- While the phone holds the pane, the Mac can also show the phone's menus.
- If Simul starts while the phone holds the pane and Simul has never had the
  Mac's size, the Mac shows two columns. A Mac key press or click in Simul
  restores the Mac layout; scrolling does not.
- Tern can keep the phone's pane size after the phone leaves. Simul checks
  attached devices every ten seconds and on a key press. Until it detects
  the departure, Return on the Mac can add a line. `⌘⏎` still sends.
- While the pane keeps the phone's size, or in a Mac pane shorter than about
  420 px or narrower than about 640 px, the eye's spheres and the layers menu
  rise over the start of the bottom row instead of over Find.
- After the phone returns, Simul can take about two seconds to detect it.
  If you type during that time without a tap in Simul first, Return on the
  phone can send instead of adding a line. Set **Return key** to **New line**
  to prevent this.
- A Mac pane narrower than about 500 px or shorter than about 400 px keeps
  the last larger layout, even after a reload.
- Cards can jump lanes during another card action, a resize or a change in
  which lanes appear.
- Editing a field or saving a sphere change blocks dragging quick actions
  and spheres.
- If Simul cannot save a new sphere order, the row returns to its previous place.
- On a Mac, a click on the message while you reply leaves the field. A
  letter you type next goes back into the field, and `esc` does nothing the
  first time; arrows and other keys act as Simul keys.

## Cache, compaction, and cold returns

With omp, the [prompt cache guide](../decides/prompt-cache.md) explains
recommendations, compaction and when a cold-return plan clears.

- Context sizes and costs are estimates. A restore can cost a cold write if the cache expires early.
- The size after a compaction method is a median from one user's omp sessions.
  Your sessions can differ. Snapcompact has no estimate at or under 64K, and
  Smolscan had only three measured runs.
- A summary on a warm cache can miss the cache and cost the top of its price
  range. The cause is not known.
- Smolscan's result depends on the model of omp's `smol` role, and Simul
  cannot tell how well your model does. In one test of four sessions, the
  context after Smolscan kept 38% to 81% of the checked facts, by model, and
  83% when omp ran it with no model.
- The plot in the compaction sheet's **ⓘ** panel needs a Tern app that has the
  scatter chart. An older app, for example on a phone, draws a grid of cells
  in its place.
- The recommendation can be wrong. See the
  [identifier check](../decides/prompt-cache.md#after-the-cache-expires)
  for how Simul decides without a judge verdict.
- A draft in omp's editor can delay compaction without Simul seeing it.
- Smolscan and Spotlight picked in **Before your message** run as `/compact`
  commands before your message is sent, so they may not use your message to
  choose what to keep.
- When a step such as Snapcompact runs before your message, only the Simul
  block that you sent from folds the card. The bar and Simul in another Tern
  window count the agent in **Needs you** until the message goes.
- **Send as is** and a pick other than omp's default cancel omp's own
  compaction for that send by its composer chip. An omp without the chip
  (before 19.5) compacts anyway. If the cancel fails, Simul shows **Not done**
  and the message still goes, so omp can compact first.
- Without omp's answer on server compaction (an older omp), Simul assumes
  the Anthropic, OpenAI and OpenAI Codex providers have it.
- If the card lacks a compaction point, the session may need a restart to
  load the current feed.
- A window can miss the compaction animation if it learns of compaction late.
- Simul can lack prices for some models or show stale prices when no omp runs.
- Changes to omp's keys take effect after an omp restart.
- Model role changes may not appear until an omp session runs.
- An omp session opened with `--model` can refuse a role switch until you restart it with Simul's current extension.
- For a role with no thinking level of its own, the context line can show a fixed level even when it matches your default.

## Find and project history

See [Find closed sessions](../guide/find-sessions.md#find-closed-sessions)
for which parts of a conversation Find searches and how many results it shows.

- Results grow during the first scan.
- New sessions can take five minutes to appear in Find, a project's count
  of older sessions or its session explorer. Opening Find requests a refresh.
- In Projects, Find does not match branch names.
- On the phone, a line of Forge facts does not open with a tap, and neither does a provider's line that opens a file or a link. Forge counts from a provider have no link on any device.
- Git facts show local state. Simul does not fetch or show how far behind a branch is.
- A provider's chip does not offer provider actions. See [Layer providers](layer-providers.md) for where providers run and what they can add.
- Simul requests facts at intervals. See [When Simul calls it](layer-providers.md#when-simul-calls-it) for other ways to refresh them.
- On the [new agent](../guide/new-agent.md) message page, layers other than Agents need a visible project card. A layer that is off has no panel.
- If you leave the message page before a provider returns a draft, Simul does not fill the message.
- With the layers menu open, a tap outside it closes the menu and usually does nothing else. A tap on **Find**, the sort control of Projects or a card's line order control also does its own action. `esc` closes the menu; other keys act as usual.
- A tap outside a card's line order list closes the list and usually does nothing else. A tap on the layers button or another line order control also opens its own menu or list. A tap outside an ⓘ closes it and still acts on what you tap.

## Edit spheres

See [Edit spheres](../guide/spheres-and-focus.md#edit-spheres).

- A destination does not preview the bundles that a project would get.
- An auto-add's preview counts only the projects on the board. A project
  Simul has not seen can still move when the auto-add applies.
- **Allow again?** checks the items that the lists name, including patterns, for projects Simul knows about and for the folder of each project entry. It asks if Simul cannot tell whether an edit lifts a deny. It does not check other projects that Simul has never seen.
- A reload of Simul ends Edit spheres. It drops a draft and the picks. The
  Undo steps stay.
- Edit spheres keeps the newest 10 Undo steps, up to 32 KB of changed values.
- A list cannot be created, renamed or restricted in Edit spheres. Use
  [Kit](../guide/kit.md) or [`simul edit`](../guide/spheres-in-omp.md#edit-the-spheres-file).

## Closed sessions in Idle

- The line keeps a session for 24 hours, and at most 20 sessions. Older
  closes are in Find's History.
- A close you make in Simul shows in its line at once. Other Simul panes, and
  closes made outside Simul, show it within about 20 seconds. One that
  closes while Simul reloads or Tern restarts shows as long after Simul runs
  again, with that moment as its close time.
- If omp exits and its pane stays open, the session shows about 30 seconds
  later.
- A session in a window you closed shows within about 5 minutes after it
  ends, because Simul looks at closed windows less often. While a closed window
  does not answer, its sessions do not show as closed, except one whose pane
  Simul itself closed.
- `j` and `k` stop on the line, not on the sessions in it.

## Agents without Simul's extension

- Simul says that an omp runs without its extension about a minute after it
  sees the omp. It says nothing about Claude Code, Codex or an omp on another
  host.
- An omp that you started with `--no-extensions` is not listed.
- Simul looks for the extension in the omp profile of Tern's own environment.
  If an agent uses another profile without the extension, a restart does not
  add it: [install it in that profile](../install.md#add-the-omp-feed).

## Folder moves

Folder moves need omp. The [folder move preview](../guide/project-page.md#read-the-preview)
lists what you change after the move.

- Rumen's hold is best effort. A manual rumen start can still begin in the
  seconds before Simul moves the folder.
- Simul does not update chezmoi sources. If Simul cannot check a file's
  chezmoi source, the preview shows that gap.
- Kata only adds rows under **You change after**. It does not change files or
  clean up old aliases during a folder move.
- If a layer provider's program changes in the moment between Simul's check
  and the call, Simul finds out only after the call.
- Simul leaves shells for you to update because Tern cannot tell whether a shell prompt is empty.
- The note about the new path reaches only prompts you send from the agent's Simul card.
- Simul does not stop or restart runs because Tern cannot tell which processes a run started.
- If you start a new session with `/new` while Simul stops an agent, Simul resumes the previous session at the new path. Both sessions stay on disk.
- Simul handles one folder move at a time. A move over the folders of an unfinished one is refused. The refusal names the
  command that finishes it: `simul move recover --exec-id ID`.
- Simul does not move a folder to another disk.
- Simul does not repair a Git alternates file, a `.git` file that names a separate Git directory, or a locked worktree
  that is away. The preview lists them under **You change after**. It finds them only for known projects and repositories in the folder.
- An unfinished omp move can block a new move, even for another project.
  Follow omp's recovery instructions for the marker file that Simul names.
- Simul can also hold the Kit policy until it finishes a folder move.
  This can block changes to Kit and spheres. Use [**Recover** or **Retry**](../guide/project-page.md#check-the-new-folder)
  for that move.
- Simul does not move a folder if it cannot check every link and worktree that the folder move changes.

## Kit's skill use

- **Not read in 30 days** needs a whole scan of the omp session folders. A scan
  has 42 seconds and reads at most 32,768 transcripts of the last 30 days. When
  it cannot finish, Kit shows no such notice and tries again later.

## Kit's Git commits

- If Simul or the Mac stops in the middle of a Kit commit, the staging area can
  still hold the state from before. A plain `git commit` then takes the change
  back, although the file and Kit's commit are right. First select **Retry**
  beside **Applied, not committed** in Kit. If Kit offers no **Retry**, check
  `git status` and unstage with `git restore --staged <path>`.

## Kit's Git login

**Use my Git login** works only for HTTPS sources. Git itself runs with an empty
home folder, so it does not read your `.netrc`, hooks or Git settings.
Each credential helper on the sheet runs with your home folder and your
`XDG_CONFIG_HOME`, and can read the files in them.

- Kit reads credential helpers from the system Git config and then from your Git
  config. It does not read files that these include, `GIT_CONFIG_GLOBAL` or the config of
  a repository.
- Kit does not read a `credential` entry with a partial URL, such as
  `github.com`, `https://` or `/o/r.git`, not even an empty value that resets
  the list.
- A credential helper gets no Git config. It can fail if it keeps its own
  settings there.
- A login through `gh` works. A login through `osxkeychain` is not confirmed:
  macOS can ask for permission first, and a check waits at most 30 seconds.
- Kit does not pass `credential.username` or `credential.useHttpPath` to a
  credential helper.
- As with your own Git, Git can tell a credential helper to save or
  delete a login.
- When the list of credential helpers changes, Kit runs none of them until you
  turn on **Use my Git login** again. This also applies to a source that an earlier
  version approved.

## Spheres in omp

In [Spheres in omp](../guide/spheres-in-omp.md), a tool deny does not isolate
the session.

### ACP hosts

An ACP host is `omp acp` or `omp --mode acp`, which an editor such as Zed starts. One process holds its sessions.

- ACP sessions share bundle folders and extension modules. To keep one project's commands out of other projects, Simul skips bundles that only **Use in project** supplies. Start `omp` without ACP to use these bundles. A sphere can still supply the same bundle. Project denies follow the same limits as sphere denies.
- In the first session, skill, rule, agent, MCP server and extension denies and restricted lists do not apply. Sphere settings, and the skills, rules, agents and commands of sphere bundles, do not load. Extension modules of sphere bundles do load.
- A later session in the same start folder gets the full policy except for project-only bundles.
- A later session in another folder counts as a touch of that folder: its tool denies and the check of the selected model apply to every open session, and it gets the settings of the first folder. Its own skill, rule, agent, MCP server and extension denies, bundles and settings do not apply.
- A session can therefore have denies of another folder that was open in the same process. A session in a folder outside all spheres keeps the allows of the first folder.
- While another ACP session stays open, `/new` keeps the shared policy. It does not restore the first folder's original permissions.
- In the first session and in a session of another folder, retry chains and model roles can still use a denied model.
- The session says at its first prompt what stays open. The policy state is degraded when a denied item stays open.
- When the first session closes, the other open sessions have no sphere rules until a new session starts. A session then gets the tool and model rules of its own folder back at its next prompt.

### Model restrictions

omp's startup messages and `simul why` help explain a spheres warning.

- If the extension does not load or fails at startup, it does not restrict models.
- Model choices made directly in `eval`, live voice or remote memory can skip the restrictions.
- A restricted list does not restrict an alias that matches none of its patterns.
- If no allowed model can replace a denied choice, omp warns you and keeps the chosen model.
- If the `default` role has no allowed model at startup, omp warns you and keeps the starting model.
- A request that starts before a touch, including a title request, can still use the old model. It contains no text from after the touch.
- A subagent can still retry on a model that a later touch denies if the model was in its retry chain at startup.
- Until the first model refresh completes, a title, compaction, judge or advisor request can use the shorter model list.
- After a later refresh, the extension checks the model list at the next prompt only if the model count changed.
- `simul-spheres/blocked` is a placeholder omp uses when a role has no
  allowed model. It is not a model to configure.
- The classifier does not use the extension. To restrict its current model,
  first choose a different classifier model in Simul.
- A `seance` session does not load the extension, so it does not restrict models or count its reads as touches.
- An error in a tool or subagent check stops that action. An error checking a model you pick cannot stop your prompt.
- A touch can switch the model in the main session or a subagent that runs in it.
- A later touch cannot switch the model of an isolated task or a subagent in a worker thread.

### Touches

`/why` lists the paths that changed what an omp session can use.

- The shell tool checks the working folder you specify with `cwd`.
- In a shell command, the extension checks existing absolute or `~` paths other than `/`. It also recognises `$HOME` and `${HOME}`.
- The extension cannot see paths that a shell script, `eval` or an MCP server reads internally.
- An absolute or home-relative path in the input to a custom tool or an MCP tool can count as a touch.
- `lsp`, `debug` and image generation check the files that they name. A relative path in their other input, such as a program argument, does not count. A `file://` address in an `lsp` request payload does not count.
- An `lsp` call for the workspace (`*`) names no folder. It does not add the denies of the sphere folders below the session folder, as a search does.
- Text you paste does not count as a touch.
- A path outside every sphere changes what the session can use only if a
  project entry with a deny holds it, or if a search tool searches a folder
  above a sphere's or an entry's folder.
- In a shell command, the extension does not see relative paths, the matches of
  a wildcard or the folders that a recursive search such as `grep -r` enters.
- A touch of a folder whose sphere has no allows takes away the session's allows.
- A write to a new path adds no denies, even if the same call reads it.
- Simul reads the kata project name in `.kata.toml` line by line. From a layout that it does not read, such as an inline table with more keys, or a name after another multi-line string, it takes no name. omp and the CLI read it.
- A session in an ovnfs checkout has the spheres of its source folder too. If ovnfs's folders are set in `~/.o2/ovnfs.yml` and not in the environment, or the source folder is gone, only the checkout's own path, remotes and markers count.
- If a Git repository holds the checkouts folder and has a placement, that placement comes before the source folder's for a checkout without Git.
- A normal subagent that starts in another folder than the session counts as a touch of that folder.
- A read of an isolated task's copy counts as a read of the source path only in the main session or a subagent that runs in it.
- An isolated task keeps the same restrictions throughout. Its tool calls do not count as touches.
- A subagent in a worker thread takes its parent's updated tool denies at its next tool call. If it cannot read them, it refuses every tool call.
- A subagent in a worker thread cannot add denies or lose allows through its own tool calls.

## Other windows and agent detection

- The [SketchyBar item](../guide/bar-and-hotkey.md) follows the window with the longest queue. It does not combine queues.
- Simul can miss an agent it does not recognise until the agent replies or reports a model.
- Some status details appear only in the pane. Simul cannot show an agent that Tern does not list.
- When omp takes another agent's message during a turn, it keeps the turn's sender. A message you type during a turn starts a new one.
- An agent's message starts a turn of an idle agent. A message that a turn had not read when you stopped it waits for the next turn; one that arrives after the stop starts a turn. A working agent takes it into its turn, after its running tool calls. It does not go into the recipient's draft or answer an open form.
- omp treats a message from another agent as that agent's message. It does not treat it as yours.
- If omp cannot receive an agent's message, the sending agent can report that the receiver needs a restart.
- From closed windows, Simul shows 20 agents: those that need you first, then
  those that work. With all windows shown, each lane counts the others and says
  `N more in closed windows`. Find and a sphere filter look at the 20 only.
- An agent's subagent list draws 8 rows, the failed ones among them, and says
  how many it left out. A `+` after a count means that there may be more: an
  omp that started before an update of Simul sends no total.

## Display and alerts

See [Simul keys](keys.md) for lane navigation and
[Settings › Alerts](../guide/settings.md#alerts) for alert controls.

- A [code block](../guide/agents-view.md#use-a-code-block) offers only **Copy** on the phone and on Windows. It also offers only **Copy** if Simul does not know the agent's folder or shows only part of the message.
- A plain code block offers **Run** only for one line that starts with a path. Quotes, pipes, redirects, wildcards and variables leave only **Copy**. A block with a shell label, such as `sh`, has no such limit.
- A short pane can hide rail markers without removing their cards from key
  navigation. If the selected lane empties, card movement needs a lane change.
- See [Run from a header menu](../guide/run-commands.md#run-from-a-header-menu)
  for the phone's menu height limit.
- Reloading Simul can clear your selection outside fields. An omp conversation
  goes back to where you stopped reading if its card is open or you left it in
  the last 10 minutes; other scroll positions start again.
- A card keeps your place in the conversation for 10 minutes after you leave
  it. Then it opens at your newest message. A new message from you, an answer,
  a question from the agent or a new reply ends the place earlier, also when
  you write or answer in the agent's pane. An open card then goes to your
  message too. It stays where you scrolled if the message is one that you sent
  from Simul and that waited.
- When a turn ends and its open card moves to another lane, the card goes to
  your newest message. It stays at an older turn only if you scrolled there in
  the last minute.
- The Mac and the phone each keep their own scroll position while both show a
  card. A phone that comes back, or another client that connects later, shows
  the card at your newest message, or at the turn that you went to with the
  arrows or marks. It can take up to about 10 seconds before you can scroll up
  to the older turns there. A small scroll down brings them at once.
- A card goes back to your place in the conversation to about half a line. If
  the card has another width than when you left it, the place is approximate.
  So is the first return after you install Simul or change the font size.
  Just after Simul reloads, the card can take back a scroll that you make in
  the moment it goes to your place.
- Press Return only once to jump to an agent. After the jump, the agent's
  pane takes further presses, which can send a draft.
- Simul counts a lane change as yours only if it is the agent's first
  change in the minute after your act on the card in Simul. After a later
  change, the open card follows the agent to its new lane. A prompt that
  you type in the agent's pane counts as yours only if you went there from
  Simul (with `⏎` or **Open pane**, for example) and did not tap or press a key in Simul since, for at
  most 10 minutes.
- If the whole message for an open idle card or a card with an open dialog
  is missing locally, Simul can ask the agent's home window for it. The
  successive retries become due 2, 5 and 10 seconds after each failed read.
  Another pending text request or a busy outbox can delay a retry. If all
  retries fail, the card reports that the message is unavailable. Until the
  whole message arrives, an idle card shows its start: about 600 characters,
  more when the message has long links or tables.
- For a card that does not show the whole conversation, Simul remembers your place only in a finished reply, separately on each client and on each crew tab.
- That place goes 10 minutes after you leave the card, with a new reply, when the card changes lanes or crews, when Find hides it, when you open Projects and when Simul reloads.
- Dialogs and parked cards keep no reading position.
- A finished long reply opens at the top without a saved position. A working stream opens at the end and follows new activity.
- On the phone, Simul's fields have no autocorrect, suggestions, dictation, Space bar caret movement, selection handles or Speak.
- On the phone, you can select text only in an open card's prompt and
  response, and not while you reply: a touch and hold there keeps the reply
  field. See [the message menu](menus.md) for the places that open it.
- An **Edit & resend** from a menu puts the message in the reply field, but
  on the phone the keyboard comes up only when you tap the field.
- In a nonempty field, Home, End, `⌘←` and `⌘→` move the caret even if you bind them to an omp option.
- If Return inserts a line, it does so at the caret without replacing the selected text.
- Pasting only an image over selected text can delete the text without attaching the image.
- On the phone, a pasted image can take up to 10 seconds to show on its tile.
  See [Paste an image](../guide/phone.md#paste-an-image) for clipboard limits.
- On the phone, holding a field to open Tern's pane menu closes the keyboard.
- The reply field's **×** keeps the images and folded pastes. While they stay,
  the field does not offer omp's guess as a hint, and `⇥` does not take it.
  Remove the attachments to see the hint again.
- An inbox image that you remove with its **×** goes back to the inbox as a
  copy, until Simul reloads. One whose text you delete from the field does not. The attached file
  stays in Simul's paste folder until macOS clears it.
- Simul looks in the inbox folder once a second, so a new image can take up to
  two seconds to show on the chip. Simul checks the ages once a minute, so an
  image can stay on the chip up to a minute past its 30 minutes.
- The 30-minute limit counts from the file's modification time, not from when
  the file came into the folder. A tool that keeps an old modification time
  (`mv` keeps it) makes an old image expire at once.
- Simul moves expired files to the Trash with `/usr/bin/trash` (macOS 14 and
  later). Without it, expired files stay in the folder, off the chip, and
  Simul logs one warning.
- The chip shows in only one field at a time. On a crew card, that is the
  reply of the open tab.
- On the phone, while you type, a tap on an image's tile under the reply field
  opens Tern's image viewer and closes the keyboard. A drag that starts on the
  tile also closes the keyboard; start the drag between or beside the tiles
  to keep it open. Only the phone layout on the Mac was checked; the
  iPhone app may differ.
- While you type a reply, a tap on an image in the card's text, such as a
  thumbnail over your message or a picture in the agent's reply, leaves the
  reply field. A second tap opens the image.
- Tern can ask **Allow paste?** for text with line breaks. **Cancel** pastes
  nothing. See [Images and long pastes](../guide/replying.md#images-and-long-pastes).
- The first long paste after you open Simul can stay in the field if Simul does not yet have its temporary folder.
- macOS can clear your private temporary folder. Simul refuses to send a draft that needs a missing paste file and asks you to paste again.
- When you send a paste as **File**, the agent can read it only while the file still exists.
- A digit next to a long paste's token can change which paste it names or
  break the token. The space after the token keeps them separate.
- A reply or a new agent's first message can hold up to 1 MiB.
- A hidden window can delay sounds and exports.
- A turn that ends without a completion status can enter the queue without a sound.
- Tern can stay silent for a second finish or wait in the same pane until you look at it or act on it.
- A change of focus can briefly show both Tern's banner and Simul's banner.
- The away banner points at the lane toggle by measured places. In the Idle lane on the phone, its point can miss the toggle's **Needs you** half.
- Recent taps or key presses can delay Simul's banner.
- Hiding Tern's agent banners also hides crew workers' banners.
- An unchanged **Needs you** card may get no new banner if it leaves the list for a minute or less.
- A Tern update can break banner hiding. A banner that resembles a shell command can still appear.
- Tern's needs-you cards for agents (questions, approvals, sign-ins) stay
  until you handle them. Simul hides them only while it has focus. When you
  leave Simul, each card that is still open shows again at the top right.
  Tern's **Notification Center** ⇧⌘I (Ctrl+Shift+I) always lists them.
- Simul knows a card is an agent's by the program that Tern detects in its
  pane. If Tern does not detect a coding agent, its cards still show. A
  plugin's cards and failed shell commands always show.
- In a group of cards, the count on the group still includes the hidden
  agent cards.
- Simul clears the agent's alert without changing tabs.
- Parking a pane does not clear its alert. **Bring back** opens the pane and
  clears the alert.
- Reopening a Tern window clears alerts.
- A pane of another host loses its finished mark, dismissal and snooze if no
  window lists it for two minutes. Without Tern's session daemon, every pane
  has this limit.
- If you close a window for two minutes or more while another stays open, a
  question or working turn in it that has no current omp feed counts as new. It
  loses its dismissal, snooze and age.
- If omp ends in a closed window and you start it again in the same pane within
  two minutes of reopening, the new agent can show the old finished turn until
  omp names its session.
- A failed turn shows at most 400 characters of omp's reason. A JSON error
  shows its `message` only if that field starts in the first 2,000
  characters. An omp session that started before this note existed takes
  the reason from the transcript, a few seconds later. With many busy
  agents, Simul can drop the reason to save room; the card still says
  **Failed**.

## Remote hosts and context

- A remote project takes its name from its folder. Simul cannot check its Git repository. Without its feed, the cache time uses the model's lifetime.
- An omp on another host shows its prompt, to-dos, tools and conversation only if [a part of Simul is installed there](../install.md#show-agents-on-another-host) and the clocks differ by at most 30 seconds.
- The window brings that data. While no window that shows the host is open, those cards do not change. A part of an old turn that has not come yet says **Reading this turn**.
- If the part of Simul on that host sends no conversations, or in another form than this version reads, its cards show the newest turn alone. [Update it there](../install.md#show-agents-on-another-host).
- With [messages between hosts](../install.md#agents-that-message-another-host), an agent that asks another host does not show as waiting for the answer. Subagents, workers' reports and tasks do not go to another host, nor does a message over 256 KB. An agent there that resumed a renamed session file cannot be reached.
- An agent on another host is in a sphere only if the part of Simul there is as new as the one here. A new agent there can show under **Other** for a few seconds. With only [the small part of Simul](../install.md#show-agents-on-another-host) there, a spheres file with linked spheres (`based_on`) names no sphere.
- Projects with the same folder name on two hosts share one card.
- An agent on another host joins no crew. The rewind on its card, a cold return with a summary and **Changed by** do not work there.
- The card of an agent on another host offers no **Run** and shows no pictures. A link to a file opens the file of that path on this computer.
- More than one window can announce the same remote pane.
- An image goes to an agent as the path of a file on this Mac, so a message with an image does not go to an agent on another host. Nor does a long paste set to **File**: choose another way for it. The text stays in the field.
- Tern opens a new tab on the host that its window shows. While that is another host, Simul starts no agent, shell or command, and says so. A folder move that needs a new tab for an agent then leaves that agent stopped. Show a session of this computer in the agent's original window, or, if that window is closed, in the window that runs the move. Then retry.
- If a remote pane's identifier changes, Simul can match it by folder only when one agent fits.
- If omp does not report warning thresholds, the meter can reach 100% without changing colour.
- Cache times for other agents are estimates. Claude Code on a subscription can appear cold before its cache expires.
- A shared folder can leave the cache unknown without a session link. An omp outside Tern can lead Simul to the wrong transcript.

## Session folders and project cards

See [Find closed sessions](../guide/find-sessions.md#find-closed-sessions)
for history outside the project's folder.

- A project card's history omits sessions in subfolders, worktrees and ovnfs checkouts. Find lists them.
- A session open outside Tern can appear closed. Resuming it opens another omp, which can write later turns to a new file.
- The **Worktree** control cannot tell an ovnfs checkout that omp made if `ovnfs` is only in omp's `ovnfs.path` setting and not on the `PATH`.
- A folder without a card has its history in Find. **New agent** also shows it
  for a sphere's projects folder.
- The time on a history line shows the last write to the session, which can precede the close.
- On the phone, a new agent's tab opens on the Mac. The same applies when
  you [resume a past session](../guide/find-sessions.md#resume-a-past-session).
- Tern 1.0.4 can repeat an old pane jump when the phone reconnects, even
  after you choose another tab. With several Mac windows, an earlier jump
  can also take the place of a new one. Simul uses Bun on the host to clear
  its own jumps on Tern protocols 98 and 102 to 104. It leaves the layout alone if another
  window also has a pending jump. To clear old jumps, switch tabs in each
  affected Mac window, then select the tab you want on the phone.
- [**Return after a message**](../guide/phone.md#open-an-agents-pane) does not
  bring the phone back from an agent of another Tern window, or from a pane
  that has the size of a computer's, as on a tablet. Simul cannot see which
  tab the phone shows. If you leave the pane for another tab and the agent
  then takes your message, the phone still goes to Simul. While a message
  from the card still waits for the agent, one that you type in the pane does
  not bring you back.
- On the phone, a terminal, git block, Files pane or a run's terminal that you
  open from Simul also opens in a tab on the Mac. Simul then says so. To see it
  on the phone, select its tab in Tern's sidebar. The prompt for a new command
  opens on the Mac only.
- On the phone, a web page that you open from Simul opens in Simul's tab. The
  Mac shows it beside Simul until you close it. If the phone's Tern opens web
  links in the default browser, that browser cannot reach a run's address.
- A message you typed before you resumed a session waits in Simul until omp
  shows its field. If Simul reloads and cannot tell whether it filled the
  field, it copies the message to the clipboard instead of inserting it again.
  Check the field before you paste. Simul retries a failed copy after a
  reload. If Simul stops between copying the message and recording success,
  the retry can replace newer clipboard contents.
- A Tern session with several projects supplies only one card without an agent, for its namesake or the project with the most panes.
- A session Simul has not seen needs a local repository beside a known project's folder to supply a card without an agent.
- Simul remembers up to 32 Tern sessions per window.
- If Tern supplies too little detail, Simul can show the pane title or command as the name and give duplicate notices.
- A project's Context figures are estimates. See [Health and Context](../guide/project-page.md#health-and-context) for what each part can count.
- A sphere set to **Folders** shows at most 64 folders of its projects
  folder. Past that, the cards stop and Discovery counts as incomplete.
- **None** and **Hide** compare folder paths as written, apart from macOS's
  `/tmp`, `/var` and `/etc` aliases. A repository that an omp session finds
  through a symlink can still show in a **None** sphere, and a `repo-out:`
  entry that names a symlink stays when you show the folder's own path.

## Changed files and their agents

- [Names on changed files](../guide/agents-view.md#see-which-agent-changed-a-file)
  and quoting picked lines need Tern 1.0.3 and omp's log of changed files.
- Simul names agents only for uncommitted changes in a repository on this
  machine.
- A commit of only part of a file removes the name, although the rest is still
  uncommitted.
- A change older than 14 days has no name.

## Tern runtime and background updates

If the agent list stops changing, see [Troubleshooting](troubleshooting.md#simul-the-bar-and-notices-all-stop-updating).

- Sleep, a locked Mac or hidden Tern windows can delay updates and temporarily stop sends.
- If cards load slowly or sends go missing after a Tern update, restart the Tern app.

### App Nap

On the Mac, turning off App Nap can prevent delays. Hidden Tern windows
then use more power.

1. Run `defaults write so.stencil.tern NSAppSleepDisabled -bool YES`.
2. Run `tern restart` to apply the change.

## Restarts and panes Tern stops drawing

See [Troubleshooting](troubleshooting.md) if an omp agent needs a restart or Tern stops drawing its pane.

- Simul needs a local pane and a session file to restart omp. If omp has no session file, quit it in its pane.
- A restart stops background jobs and subagents. It loses scrollback and variables set only for the original command. omp keeps the text of an unsent draft.
- When omp runs directly in a pane, Simul restarts it without shell setup. The new pane takes the old one's place and keeps the card.
- [**Move to project…**](menus.md#move-an-agent-to-another-project) restarts omp, with the same limits. It needs Simul's omp extension in that omp. Other panes that share the agent's tab stay where they are.
- If Simul reloads during a move to another project, the move stops after the step that runs. If the agent is in its new folder, restart it, then type `/reload` in its pane. **Only its tab** then moves its tab.
- If Simul reloads during a restart, a card can appear as a new idle agent. A worker that reported can appear in **Needs you** until its next turn.
- **Bring back** or resuming a session yourself in another pane does not move the old card to the new pane.
- To check which `omp` your shell finds, see [An agent still uses an older omp](troubleshooting.md#an-agent-still-uses-an-older-omp).
- Tern can announce the old process's exit as a failed command with status `143`.
- A parked card shows no last message or context. **Bring back** opens its pane in the current session so you can restart it.
- If Simul cannot bring back a parked pane, try the window that parked it or use Tern. **Close** can still work in Simul.
- For a parked agent, or one in a closed window, Simul says that it is closed
  only after Tern has closed its pane. If the close fails or Simul cannot
  confirm it, the card shows again with its text.
- If Simul cannot verify the working turn, it refuses **Close** for a parked
  agent and **Close** or **Bring here** for an agent in a closed window.
  Reopen the agent's window. A new turn can still start between Simul's
  last check and the moment Tern closes the pane.
- **Dismissed cards** set to **Return** does not bring back a parked card that Tern does not list. After you dismiss it, it stays in **Idle** until its agent ends another turn.
- While the Mac is locked, Tern can report a new pane as having no tab even though Simul shows it in its lane.
- The `simul_spawn` tool opens panes one at a time. Opening a tab another way can still overlap a spawn and leave a pane without a tab.
- No window can move a pane whose tab Tern lost. For an idle omp, [**Bring back**](troubleshooting.md#a-running-agent-has-no-tab) can restart it in a new tab.
- A subagent cannot spawn or message a Simul agent. Its parent can.
- An omp that uses rows mode can show `not drawn`. A [restart](troubleshooting.md#the-pane-is-blank-but-omp-still-runs) uses Tern's normal drawing mode.
- An omp screen that you open from a project's page is a card over Simul. If Simul reloads while the card is open, the card keeps omp's own frame and its omp appears in **Idle**. Close its pane when you finish.
- After a Tern or omp update, that card can show a second frame until Simul follows the change. The screen still works.
- Closed-window rows need an omp session file. Simul can miss a higher-numbered window if it closes before Simul sees it open.
- After a restart, an agent other than omp can show its age from when Simul first saw the state.

## Replies and dialogs

See [Check delivery](../guide/replying.md#check-delivery) for what Simul can confirm.

- `Delivery not confirmed` can mean that omp reported nothing about the text
  for 60 seconds or stopped reporting for 60 seconds. It can also mean that
  [another window did not answer](troubleshooting.md#another-window-does-not-answer)
  within 30 seconds. Resending can duplicate a message.
- A command that you send while the agent works also ends in
  `Delivery not confirmed` when the agent moves to another session (`/new`,
  `/resume`) in that turn. omp drops what it queued, but reports the same for
  one that already ran. For a skill (`/skill:…`), Simul can tell the two apart
  when the agent started with this version or later.
- An omp that started before this Simul release or runs without Simul's
  extension, and agents other than omp: Tern can confirm acceptance but not
  receipt by the agent. Simul sends code to other agents as plain text;
  commands need the pane.
- For those agents, a reply to a pane that is not ready (one that wakes, for
  example) stays queued until Tern types it. It then reads as sent when the
  agent reports that it works, or is idle again. An agent that reports no
  work looks the same while Tern holds the reply and while it works on it: a
  turn of more than 60 seconds then ends in `Delivery not confirmed`, so check
  the pane before you send again. The same applies when Tern loses its
  connection to that pane while it holds the reply. Tern 1.0.1 cannot tell
  that it holds a reply: it shows as sent, and can still fail.
- omp can refuse a command while another command runs. See
  [Commands that run in the pane](../guide/replying.md#commands-that-run-in-the-pane).
- A `/handoff`, a `/compact` or a `/btw` question that omp does not start
  within about 3 seconds counts as refused. A compaction that you cancel in
  the pane, or that fails after it starts, keeps the card in **Working** and
  shows as not confirmed after the wait, up to 5 minutes: omp tells its
  extensions about the start and the end, but not about a cancel or a
  failure. An omp that started before you updated Simul reports no command
  outcomes, so the card counts each command as sent once Tern accepts it.
  Restart the agent to get the outcomes. An omp that runs without Simul's
  extension shows a compaction as not confirmed.
- A `/switch` counts as done when the agent's model or thinking level
  changes within about 3 seconds. A model that you pick in the pane in
  that time counts for the card's `/switch` too. A `/switch` to the
  agent's current model counts as sent; when omp refuses it, the card
  shows omp's message.
- A command that you send while the agent works, such as `/switch` with no
  model, counts as sent when the agent's turn ends, also when omp ran it at
  once.
- A `/compact` that you queue in the pane while another compaction runs
  can take the first compaction's result when the first ends within about
  3 seconds.
- A command that omp refuses with a message on its screen, other than a
  compaction, a `/btw` question or a `/switch`, counts as sent. The card
  shows omp's message.
- The restart cost in a folder move needs the agent's token count from its
  extension, or its context share and the model's window from Simul's model
  list. Without either, the card leaves the cost out.
- **interrupt and send** stops waiting after 30 seconds.
- A command or an **interrupt and send** text that Simul holds can still reach
  a new session in two cases. You run `/new` on an agent that is already idle.
  Or omp has no fresh Simul feed, and Tern names the new session more than
  about a second after `/new` (on a busy Mac, for example).
- An attachment in omp's composer can block steers, follow-ups and commands,
  including code commands. Sending or clearing the attachment in the pane
  lets these sends proceed.
- While omp shows a subagent, a side question or a tangent, has a draft
  addressed to an agent, or takes dictation, Simul can refuse what you do from
  the card. The card says what to do in the pane and keeps your text.
- Simul can miss a new agent's first-message failure after a reload or after two minutes.
- The send counts in **Settings › Replies** include sends that Simul queued and the agent refused.
- A send waiting for an interrupt does not count if Simul reloads before the send goes.
- With omp, a prompt that **Edit & resend** returns stays in the pane alone
  when it holds an image, a video or a folded paste, or more than 16,000
  characters.
- **Rewind here** on a message of yours with images gives back its words only:
  omp drops the images. The card says so; its undo button brings them back with
  the message.
- A prompt that a rewind in the pane returns fills the card's field only when
  the field is empty or holds omp's guess, and only when omp shows it within
  10 seconds of the rewind. A Simul reload at that moment misses it.
- A card reads its conversation from omp's session file. It shows the current
  branch from the last `/clear` on, and nothing for another agent program. A message past 8 KB shows its first
  part until you open it. An open run of steps shows its newest 200 steps, and
  thoughts and outputs are cut as in a working card.
- A very long conversation, of some thousand turns, shows its newest ones and says
  how many earlier ones there are.
- The answers you gave to a question have no rewind button of their own. Go to
  them with **Every step** (omp's own page, below), and omp asks the question
  again. That page also has each step inside a turn, and the forks.
- An omp that started before Simul's extension wrote outlines has none: the
  card says so and offers omp's page. Restart that omp to load the new
  extension.
- **Rewind here** and **Undo** go to omp as the keys `alt+z`, which Simul's
  omp extension takes. A dialog open in omp's pane takes them instead: the
  card then says after 6 seconds that omp did not answer. In omp, `alt+z`
  does nothing else, and it does nothing without a rewind that Simul asked
  for in the last 4 seconds.
- **Rewind here** runs only while the newest message to the agent, yours or
  another agent's, is still the one Simul read, also after omp stops a
  working turn for it. After a newer one, the card says so and reads the session
  again.
  With messages in omp's queue it does not run. While one rewind is on its
  way, the card starts no other.
- A rewind from the card asks omp no question about a summary of the
  branch, and omp shows no "Rewound … · Undo" notice: the undo button in the
  card's reply field stands for it. It works once, until the agent's next turn or for 10
  minutes, and only while nothing moved omp's branch since. It does not
  come back after Simul reloads. An Undo of a rewind made while omp's turn
  had no answer yet goes back to before your message, not after it.
- Two Simul windows that rewind the same agent within the same second can
  get each other's answer: one of them then says that omp did not answer.
- **Every step** opens omp's own rewind page, which opens in omp's pane while
  Simul shows it. On the Mac, omp's pane shows that page too until you
  rewind or cancel. omp's page holds no queued message: with messages in
  omp's queue the page does not open. When the page cannot read omp's page,
  it closes omp's page too; **Try again** opens it again.
- The rewind page copies at most 4,000 of omp's nodes and 120 rows, from
  omp's pick both ways, for your 4 newest messages, and as many nodes again
  for each **Earlier messages**. In a long turn the page shows only the steps
  near the pick and says how many later steps it does not show: move the
  pick down to read on. The copy is small so that the read stays inside
  the time Tern gives Simul for one step.
- A tap and the arrows go to omp, and the page shows omp's pick after omp
  moved it: about half a second to a second and a half. While a move is on
  its way, **Rewind here** waits.
- **Rewind here** goes only while omp's page and its pick are the ones the
  page shows. Otherwise the page reads omp's page again and says so.
- The rewind page waits for Simul's omp extension to report the rewind.
  Without the extension, or when omp asks something first (a summary of the
  branch) and you do not answer, the page says after 20 seconds that no
  answer came. omp may still rewind when you answer it in its pane: check
  omp's pane before you rewind again. A **Rewind here** that waited more than
  20 seconds to reach omp does not run.
- A message that reaches omp's queue while the page is open, such as
  another agent's steer, goes when you rewind, as with omp's own page.
- omp's filter (`f` in omp's pane) is not on the page. Open it in omp's pane.
- The rewind page reads agents in this Tern window only.
- The rewind page does not list the prompts of `/collab` guests. A rewind to
  a message before such a prompt takes the prompt out too.
- Simul tells omp by the program of the pane's command line. It skips shell
  setup, such as `cd /work && omp`, but not a wrapper script that starts omp
  under another name.
- With omp 19.5, Simul's omp extension reports each rewind. An omp that
  started before a Simul update with that report runs the older extension: a
  rewind in its pane does not fill the card's field. Restart that omp to load
  the new extension.
- The card's pen edits the newest prompt of yours only, one of 2,000
  characters or fewer, and only while omp's queue is empty. Use omp's pane
  for an older or longer prompt.
- An edit for a resend is not kept when Simul reloads: the field keeps its
  text as a plain draft, and a reply that you had there before waits in a row.
- With omp 19.5, the card has no **Undo** for a rewind made in omp's pane
  or on omp's page: use omp's own **Undo** (the "Rewound … · Undo" notice in
  its pane, shown right after the rewind) or its rewind page (`esc` twice in
  omp). A rewind from the card has its own **Undo** (above).
- With omp 19.4, which rewinds to a new session, **Undo** on a rewind's mark
  works while omp's field still holds the prompt as the rewind gave it back,
  and **Undo** beside _edited_ shows once the turn is over and works while
  omp's field is empty and omp is still in the session the rewind made.
  Neither shows after Simul reloads. Otherwise `/resume` in omp finds the
  first version.
- The mark of a rewind in the pane shows only while omp's field holds the
  prompt as the rewind gave it back.
- With omp 19.4, Simul's omp extension says which session a new one came
  from. In a pane without it, `/new` or `/resume` of another session can look
  like a rewind when you type at once after it. On 19.4, a turn's **Fork** and
  a `/btw` answer taken into the conversation can look like one too.
- With omp 19.5, if you edit the card's copy of a rewound prompt and use
  omp's own **Undo** within the same second, a send from the card can still
  clear omp's restored draft when that draft has the same words.

### Dialogs

Simul requires omp 19 or later to answer [ask dialogs](../guide/dialogs.md).
Use the dialog controls instead of the reply field.

- An unreadable dialog needs an answer in the pane. A large dialog can use
  simpler rows than omp's controls.
- A form's card shows the preset answers, not what you entered in the pane.
  Simul names the pane's part only after **Submit**.
- An answer that you change back to the preset one on the card still goes as
  yours. You cannot give a question back to the pane.
- A note that you wrote in the pane does not show on the card. It goes with
  the answer unless you wrote one for the same option on the card.
- A card of a deck that you did not reach keeps a yes or no that you gave in
  the pane. A skip on the card replaces it.
- The card approves a tool call only while omp's text for it has at most 6,000
  characters. An option with a label over 80 characters is only in the pane.
- omp's own text for a tool call can leave out a part of it. The card and the
  pane can then both show less than the call.
- A character that hides or reorders text in a tool call shows as its code,
  such as `‹U+202E›`.
- omp refuses an answer to a tool call that reaches it over 10 seconds late.
- omp's prompt for a pasted secret shows only in the pane. omp does not report
  it, so the agent's card does not change.
- The card shows a picture from a local PNG, JPEG, GIF or WebP file of at most
  8 MB, in a deck or in a form's introduction when a group of questions follows
  it. Any other local file shows as its description. A picture from a web
  address or embedded in the form shows as its description, as does each
  picture beside a question. The pane shows the picture.
- A deck with an embedded SVG drawing, or a form with one in such an
  introduction, is
  [answered through the pane](../guide/dialogs.md#questions-answered-through-the-pane).
- On the phone, the note menu may leave the keyboard closed. Dragging from
  an option can also close the keyboard.
- **Note** acts on the last row you touched. A row's own **Add a note** targets that row.
- A command in omp's console shows its last 12 lines on the card, each cut
  at 160 characters. The card's field needs an omp that takes text for one
  console (omp PR #23156); with an older omp the answer needs the pane,
  because keys typed into the pane go to what omp shows when they arrive.
  The field sends text and Return; a prompt that takes only Return needs
  the pane.

These limits apply to
[questions answered through the pane](../guide/dialogs.md#questions-answered-through-the-pane):

- A form goes through the pane if it has a password field, more than 40
  questions, a question with more than 20 options or more than 64 KB of data.
- Simul also uses the pane if two fields share a name or two options in one
  field share a label or value. Otherwise it cannot tell which option you
  picked or added a note to in the pane.
- The card shows 8 options of a selector, 40 questions of a form and 20 options
  of each. It says how many more are in the pane.
- omp shows 4 of a folded field's picks at most. With 4 ticked, the card
  cannot see the rest and says that more may be ticked.
- A change that you take back on a form's card is dropped. A radio's
  **Other** cannot be cleared from the card.
- If omp draws its whole screen again while a form is open (after an external
  editor or Ctrl+Z), the card can drop the answers that you did not submit.
- You cannot add a note while you type in omp's composer.
- Two tool calls or confirmations in a row can look the same. If the card
  says that omp still asks, check the pane before you answer again.
- The card approves a tool call only if it knows every part of what omp draws.
- omp 19.9 can turn an agent's closing question into a form (its setting
  `features.yieldToAsk`, `auto` by default). An omp that started before you
  updated Simul needs the pane for such a form, until you restart it.

## Classifier and progress

See [Why an agent needs you](../decides/index.md) for how Simul picks a reason.

- The reason does not filter the queue. If the classifier misses a request, you can see **go** or lose the card to [**Auto-dismiss reports (experimental)**](../guide/settings.md#classifier).
- A step without words that match the reply has no mark or button.
- An incomplete or very long transcript can leave out earlier text or text between tool calls.
- If a quote does not match the reply, the card can show the opening of the last message instead.
- A new model can take ten minutes to appear under [**Classifier model**](../guide/settings.md#classifier). You can type its name sooner.
- Simul uses phrase rules for ten minutes when it cannot reach omp, when omp answers with an error such as a rate limit, or when three calls in a row time out after 14 seconds each.
- One timeout leaves that turn to phrase rules. A refusal also uses phrase rules for that turn without starting a pause.
- **Classifier model** shows the latest failure for the selected model.
  If that failure pauses the classifier, the notice also gives the end time.
- Simul can try a turn again twice, about eleven minutes later or after the classifier answers another turn. If neither try succeeds, the phrase rules stand.
- The classifier stops its omp process after 30 minutes without work and starts it again for the next turn it reads.
- Changes to omp's configuration or version take effect on the next classifier call.
- Sending to a shell does not count as a loop. A loop needs a message to a live agent's pane.
- Progress can lag by about three seconds. A long transcript can show `Progress unavailable`.

## Simul panes and phone chrome

Use one Simul pane per Tern window. Simul serves the first two panes it
registers, in creation order, regardless of their windows.

A narrow Mac pane keeps the [desktop ring and lane settings](../guide/settings.md#display).

### Phone controls

On the phone, a Tern update can undo [**Hide Tern top bar**](../guide/settings.md#phone),
leave a gap or let the bar cover Simul.
