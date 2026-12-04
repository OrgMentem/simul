# Known limits

Use this page to check what Simul can show or do. See [Compatibility](compatibility.md) for Tern and omp requirements.

## Phone layout and motion

If the Mac shows phone controls in a small pane, use the [Simul keys](keys.md).

- While the phone holds the pane, the Mac can also show phone menus and drawers.
- If Simul starts while the phone holds the pane and has never had the Mac's size, the Mac shows the lanes in two columns. Press a key or click in Simul on the Mac to bring back the Mac's layout. Scrolling does not.
- When the phone leaves, Tern can keep the phone's size on the Simul pane. Simul checks which devices are attached every ten seconds and when you press a key. Until it finds that the phone has left, Return on the Mac can add a line. Use `⌘⏎` to send.
- When the phone comes back, Simul can need about two seconds to find it. In that time, Return on the phone can send instead of adding a line.
- A Mac pane narrower than about 500 px or shorter than about 400 px keeps the layout of the last larger one, also after a reload.
- Cards can jump between lanes during another card action, a resize or a change to which lanes appear.
- If cards jump between lanes or the selected half of a toggle does not slide, check [Compatibility](compatibility.md).
- If Tern does not meet the [requirements for dragging](compatibility.md), use `⌥↑` or `⌥↓` to move a quick action. You cannot reorder spheres.
- You cannot drag a quick action or sphere while you edit a field or Simul saves a change to the spheres.
- If Simul cannot save a new sphere order, the row goes back to its previous place.
- If a tap or click outside a sheet or the cold-cache panel does not close it, check [Compatibility](compatibility.md).

## Cache, compaction, and cold returns

*Needs omp.*

Check the cache line before you reply. See [Cold agents and compaction](../guide/cold-returns.md) for the choices.

- Context sizes and costs are estimates. A restore can cost a cold write if the cache expires early.
- The recommendation can be wrong. Without a supported judge, its text check uses only names and paths.
- Reloading Simul discards the cold-return plan.
- A draft in omp's editor can delay compaction without Simul seeing the draft.
- If the card lacks a compaction point, the session may need a restart to load the current feed.
- A window can miss the compaction animation if it learns of the compaction late.
- Simul can lack prices for some models or show stale prices when no omp runs.
- Restart omp to use changes to its keys.
- Without a running omp session, model role changes may not appear. Open an omp session to refresh them.
- If a role switch fails, read the reason on the card. An omp session opened with `--model` can refuse the switch.
- For a role with no thinking level of its own, the context line can show a fixed level even when it matches your default.

## Find and project history

Use [Find and resume sessions](../guide/find-sessions.md) to look for an agent or an omp session.

- Find does not read a whole conversation. See [Find closed sessions](../guide/find-sessions.md#find-closed-sessions) for what it matches and how many results it shows.
- Results grow during the first scan.
- New sessions can take five minutes to appear in Find, a project's count of older sessions or its session explorer. Open Find to request a refresh sooner.
- If no sphere has a projects folder, a fallback folder setting can still name a folder that a sphere excludes as a projects folder.
- In Projects, Find does not match branch names. Find the project by name or folder instead.
- The line of Forge and provider facts does not open with a tap.
- Git facts show local state. Simul does not fetch or show how far behind a branch is.
- A provider's chip does not offer provider actions. See [Layer providers](layer-providers.md) for where providers run and what they can add.
- Simul requests facts at intervals. See [When Simul calls it](layer-providers.md#when-simul-calls-it) for other ways to refresh them.
- If Tern does not meet the [requirements for dragging](compatibility.md), you cannot change the order of layers.
- On the [new agent](../guide/new-agent.md) message page, layers other than Agents need a visible project card. A layer that is off has no panel.
- If you leave the message page before a provider returns a draft, Simul does not fill the message.
- With the layers menu open, a tap or key outside it closes the menu without acting on the control behind it.
- A tap outside a card's line order list or an ⓘ closes it and still acts on what you tap.

## Edit spheres

Use [Edit spheres](../guide/spheres-and-focus.md#edit-spheres) to change
which spheres hold your projects.

- Use `simul edit` to create or change the contents of a list.
- You can draft an auto-add from a card's signals or a suggestion. You cannot type one in Edit spheres.
- A destination does not preview the bundles that a project would get.
- **Allow again?** checks the items that the lists name, including patterns, for projects Simul knows about. It asks if Simul cannot tell whether an edit lifts a deny. It does not check projects Simul has never seen.
- A reload of Simul ends Edit spheres. It drops a draft, the picks and the Undo steps; the changes you made stay in the file.

## Folder moves

*Needs omp.*

Review **You change after** in the [folder move sheet](../guide/project-page.md#read-the-preview).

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
- Simul handles one folder move at a time.
- omp refuses to move a folder across filesystems.
- Simul does not move a folder if it cannot check every link and worktree that the folder move changes.

## Spheres in omp

*Needs omp.*

Use [Spheres in omp](../guide/spheres-in-omp.md) to check what your session can use.

- A tool deny does not isolate the session.

### Model restrictions

If a session shows a warning about its spheres, check omp's startup messages and run `simul why`.

- If the extension does not load or fails at startup, it does not restrict models.
- Model choices made directly in `eval`, live voice or remote memory can skip the restrictions.
- A restricted list does not restrict an alias that matches none of its patterns.
- If no allowed model can replace a denied choice, omp warns you and keeps the chosen model.
- If the `default` role has no allowed model at startup, omp warns you and keeps the starting model.
- A request that starts before a touch, including a title request, can still use the old model. It contains no text from after the touch.
- A subagent can still retry on a model that a later touch denies if the model was in its retry chain at startup.
- Until the first model refresh completes, a title, compaction, judge or advisor request can use the shorter model list.
- After a later refresh, the extension checks the model list at the next prompt only if the model count changed.
- Do not configure `simul-spheres/blocked` as a model. omp uses this name when a role has no allowed model.
- The classifier does not use the extension. Choose a different classifier model in Simul before you restrict its current model.
- A `seance` session does not load the extension, so it does not restrict models or count its reads as touches.
- An error in a tool or subagent check stops that action. An error checking a model you pick cannot stop your prompt.
- A touch can switch the model in the main session or a subagent that runs in it.
- A later touch cannot switch the model of an isolated task or a subagent in a worker thread.

### Touches

To see which paths changed what your session can use, run `/why` in omp.

- The shell tool checks the working folder you specify with `cwd`.
- In a shell command, the extension checks existing absolute or `~` paths other than `/`. It also recognises `$HOME` and `${HOME}`.
- The extension cannot see paths that a shell script, `eval` or an MCP server reads internally.
- An absolute or home-relative path in the input to a custom tool or an MCP tool can count as a touch.
- Text you paste does not count as a touch.
- A path outside every sphere does not change what the session can use. To take away allows on a touch there, add a sphere with no allows for that folder.
- A write to a new path adds no denies, even if the same call reads it.
- A read of an isolated task's copy counts as a read of the source path only in the main session or a subagent that runs in it.
- An isolated task keeps the same restrictions throughout. Its tool calls do not count as touches.
- A subagent in a worker thread takes its parent's updated tool denies at its next tool call. It keeps the last set it could read.
- A subagent in a worker thread cannot add denies or lose allows through its own tool calls.

## Other windows and agent detection

Check the agent's pane if its card or status does not appear in Simul.

- The [SketchyBar item](../guide/bar-and-hotkey.md) follows the window with the longest queue. It does not combine queues.
- Simul can miss an agent it does not recognise until the agent replies or reports a model.
- Some status details appear only in the pane. Simul cannot show an agent that Tern does not list.
- When omp takes another agent's message during a turn, it keeps the turn's sender. A message you type during a turn starts a new one.
- An agent's message waits until the receiving agent is free. It does not go into the recipient's draft or answer an open form.
- omp treats a message from another agent as that agent's message. It does not treat it as yours.
- If omp cannot receive an agent's message, the sending agent can report that the receiver needs a restart.

## Display and alerts

Open a card to read its reply. See [The Agents view](../guide/agents-view.md) for its controls and [Settings](../guide/settings.md#alerts) for alerts.

- A [code block](../guide/agents-view.md#use-a-code-block) offers only **Copy** if Simul does not know the agent's folder or shows only part of the message.
- If a short pane hides the rail markers, use `j` and `k` to reach their cards.
- If the selected lane empties, use `h` or `l` before `j` or `k`.
- Reloading Simul can clear your scroll position and selection outside fields.
- Simul remembers your place only in long omp replies, separately on each client and on each crew tab.
- Working cards, dialogs and parked cards keep no reading position.
- A new reply clears the position. So does a move to another lane or a change to the agent's crew.
- Simul loses the position when Find hides the card, you open Projects or you close the agent.
- Reloading Simul or restarting Tern clears saved positions. Simul forgets older positions as you read newer replies.
- A finished long reply opens at the top without a saved position. A working stream opens at the end and follows new activity.
- On the phone, Simul's fields have no autocorrect, suggestions, dictation, Space bar caret movement, selection handles or Speak.
- On the phone, you cannot select text on a card.
- In a nonempty field, Home, End, `⌘←` and `⌘→` move the caret even if you bind them to an omp option.
- If Return inserts a line, it does so at the caret without replacing the selected text.
- Pasting only an image over selected text can delete the text without attaching the image.
- When you [paste an image on the phone](../guide/phone.md#paste-an-image), the tile can take up to 10 seconds to show it. Check that the thumbnail shows the right image.
- If Simul says `The Mac's clipboard holds no image`, follow the [phone paste steps](../guide/phone.md#paste-an-image).
- On the phone, touch and hold a field to open Tern's pane menu. The keyboard closes. After **Paste**, tap the field to type again.
- Tern can ask **Allow paste?** before Simul receives text with line breaks. **Cancel** pastes nothing. See [Paste a long text](../guide/replying.md#paste-a-long-text).
- The first long paste after you open Simul can stay in the field if Simul does not yet have its temporary folder.
- macOS can clear your private temporary folder. Simul refuses to send a draft that needs a missing paste file and asks you to paste again.
- When you send a paste as **File**, the agent can read it only while the file still exists.
- Keep the space after a long paste's token. A digit next to the token can change which paste it names or break it.
- A reply or a new agent's first message can hold up to 1 MiB.
- A hidden window can delay sounds and exports.
- A turn that ends without a completion status can enter the queue without a sound.
- Tern can stay silent for a second finish or wait in the same pane until you look at it or act on it.
- A change of focus can briefly show both Tern's banner and Simul's banner.
- When Tern's banners use **Fallback**, an arrival while you type or view another lane does not get a later Simul banner.
- Recent taps or key presses can delay Simul's banner.
- Hiding Tern's agent banners also hides crew workers' banners.
- An unchanged **Needs you** card may get no new banner if it leaves the list for a minute or less.
- A Tern update can break banner hiding. A banner that resembles a shell command can still appear.
- Clearing an alert can leave the agent's tab selected in its Tern session. Select the tab you want when you return to that session.
- A parked pane keeps its alert. Choose **Bring back** to open the pane and clear it.
- Reopening a Tern window clears alerts.
- A finished turn can lose its mark if Tern lists the pane more than two minutes later.

## Remote hosts and context

Check the agent's pane if the project name, cache time or context looks wrong.

- A remote project takes its name from its folder. Simul cannot check its Git repository or transcript, so the cache time uses the model's lifetime.
- More than one window can announce the same remote pane.
- If a remote pane's identifier changes, Simul can match it by folder only when one agent fits.
- If omp does not report warning thresholds, the meter can reach 100% without changing colour.
- Cache times for other agents are estimates. Claude Code on a subscription can appear cold before its cache expires.
- A shared folder can leave the cache unknown without a session link. An omp outside Tern can lead Simul to the wrong transcript.

## Session folders and project cards

Use the project card to see sessions from its folder. Use [Find with closed sessions](../guide/find-sessions.md#find-closed-sessions) to look for the rest.

- A project card's history omits sessions in subfolders and worktrees.
- A session open outside Tern can appear closed. Resuming it opens another omp, which can write later turns to a new file.
- Without an agent or matching Tern session, only Find shows a project's history.
- The time on a history line shows the last write to the session, which can precede the close.
- On the phone, opening or resuming an agent opens the tab on the Mac.
- A Tern session with several projects supplies only one card without an agent, for its namesake or the project with the most panes.
- A session Simul has not seen needs a local repository beside a known project's folder to supply a card without an agent.
- Simul remembers up to 32 Tern sessions per window.
- If Tern supplies too little detail, Simul can show the pane title or command as the name and give duplicate notices.
- A project's Context figures are estimates. See [Health and Context](../guide/project-page.md#health-and-context) for what each part can count.

## Tern runtime and background updates

If the agent list stops changing, see [Troubleshooting](troubleshooting.md#simul-the-bar-and-notices-all-stop-updating).

- Sleep, a locked Mac or hidden Tern windows can delay updates and temporarily stop sends.
- If cards load slowly or sends go missing after a Tern update, restart the Tern app.

### App Nap

*Mac only.*

If App Nap delays Tern updates, you can turn it off for Tern. Hidden Tern windows then use more power.

1. Run `defaults write so.stencil.tern NSAppSleepDisabled -bool YES`. This turns off App Nap for Tern the next time it opens.
2. Run `tern restart`. Tern restarts with App Nap off.

## Restarts and panes Tern stops drawing

See [Troubleshooting](troubleshooting.md) if an omp agent needs a restart or Tern stops drawing its pane.

- Simul needs a local pane and a session file to restart omp. If omp has no session file, quit it in its pane.
- A restart loses background jobs, unsent omp drafts, scrollback and variables set only for the original command.
- When omp runs directly in a pane, Simul restarts it without shell setup. The new pane takes the old one's place and keeps the card.
- If Simul reloads during a restart, a card can appear as a new idle agent. A worker that reported can appear in **Needs you** until its next turn.
- **Bring back** or resuming a session yourself in another pane does not move the old card to the new pane.
- To check which `omp` your shell finds, see [An agent still uses an older omp](troubleshooting.md#an-agent-still-uses-an-older-omp).
- Tern can announce the old process's exit as a failed command with status `143`.
- A parked card shows no last message or context. **Bring back** opens its pane in the current session so you can restart it.
- If Simul cannot bring back a parked pane, try the window that parked it or use Tern. **Close** can still work in Simul.
- While the Mac is locked, Tern can report a new pane as having no tab even though Simul shows it in its lane.
- The `simul_spawn` tool opens panes one at a time. Opening a tab another way can still overlap a spawn and leave a pane without a tab.
- No window can move a pane whose tab Tern lost. For an idle omp, [**Bring back**](troubleshooting.md#a-running-agent-has-no-tab) can restart it in a new tab.
- A subagent cannot spawn or message a Simul agent. Its parent can.
- An omp that uses rows mode can show `not drawn`. A [restart](troubleshooting.md#the-pane-is-blank-but-omp-still-runs) uses Tern's normal drawing mode.
- Closed-window rows need an omp session file. Simul can miss a higher-numbered window if it closes before Simul sees it open.
- After a restart, an agent other than omp can show its age from when Simul first saw the state.

## Replies and dialogs

Read [Check delivery](../guide/replying.md#check-delivery) before you send a reply again.

- `Delivery not confirmed` can mean Simul could not read a long or unreadable transcript. Resending can duplicate a message.
- For agents other than omp, check the pane to confirm that the agent received the reply.
- For agents other than omp, Simul sends code as plain text. Use the pane to run a command.
- omp can refuse a command while another command runs. See [Commands that run in the pane](../guide/replying.md#commands-that-run-in-the-pane).
- A folded long paste or a reload can hide that omp returned a message to its editor.
- **interrupt and send** stops waiting after 30 seconds. Check the pane before you send the draft again.
- An attachment in omp's editor can hold a send. Send or clear the attachment in the pane before you retry.
- Simul can miss a new agent's first-message failure after a reload, after two minutes or if omp does not return the text to its editor.
- The send counts in **Settings → Replies** include sends that Simul queued and the agent refused.
- A send waiting for an interrupt does not count if Simul reloads before the send goes.

### Dialogs

*Needs omp.*

Use [Answer a dialog](../guide/dialogs.md) when a card shows a question. The reply field cannot answer it.

- If Simul cannot read a dialog, answer in the agent's pane.
- A large dialog can use simpler rows. Open the pane to use omp's controls.
- A form shows up to 40 questions, or up to 40 per tab in a tabbed form. Answer the rest in the pane.
- If a dialog does not change within five seconds, Simul can report `Not answered: omp did not take the answer`.
- You cannot add a note while you type in omp's composer.
- On the phone, tap the note field if its menu does not open the keyboard.
- On the phone, dragging from an option can close the keyboard. Tap the field to continue typing.
- A form tab can briefly show an earlier version of its questions while it updates.
- On a form that shows all questions at once, **Note** acts on the last row you touched. To note another row, touch and hold it and choose **Add a note**.
- A picture inside a form's question group shows its description. Open the pane to see the picture.
- If an agent asks from `eval` and its dialog does not appear in Simul, answer in the pane.
- omp's tool approval (approval mode) does not show its options on the card. Answer it in the pane.

## Classifier and progress

Read the reason on the card and compare it with the reply. See [Why an agent needs you](../decides/index.md).

- The reason does not filter the queue. If the classifier misses a request, you can see **keep going** or lose the card to [**Auto-dismiss reports (experimental)**](../guide/settings.md#classifier).
- A step without words that match the reply has no mark or button. Type your answer in the field.
- An incomplete or very long transcript can leave out earlier text or text between tool calls.
- If a quote does not match the reply, the card can show the opening of the last message instead.
- A new model can take ten minutes to appear under [**Classifier model**](../guide/settings.md#classifier). You can type its name sooner.
- If Simul cannot reach omp or three calls in a row time out after 14 seconds each, Simul uses phrase rules for ten minutes.
- One timeout leaves that turn to phrase rules. A refusal also uses phrase rules for that turn without starting a pause.
- Check **Classifier model** for a failure notice. During a pause, it shows the failure that started the pause and when the pause ends.
- Simul can try a turn again twice, about eleven minutes later or after the classifier answers another turn. If neither try succeeds, the phrase rules stand.
- The classifier stops its omp process after 30 minutes without work and starts it again for the next turn it reads.
- Changes to omp's configuration or version take effect on the next classifier call.
- Sending to a shell does not count as a loop. A loop needs a message to a live agent's pane.
- Progress can lag by about three seconds. A long transcript can show `Progress unavailable`.

## Simul panes and phone chrome

Use one Simul pane per Tern window.

For a narrow Mac pane, see [**Active card** in Settings](../guide/settings.md#display).

### Phone controls

*Phone only.*

Use [Settings](../guide/settings.md#display) to change how Simul appears on the phone.

- If **Hide Tern top bar** does not work, check [Compatibility](compatibility.md). A Tern update can show the bar again, leave a gap or let the bar cover Simul.
