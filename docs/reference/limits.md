# Known limits

## Phone layout and motion

- A small Mac pane can use phone controls. While the phone holds the pane, menus and drawers on the Mac can use the phone layout.
- Lane changes can jump during another card action, a resize, or when a lane or the all-clear panel appears or disappears.
- Cards do not glide between lanes before Tern 0.9.27, and the lit half of a toggle (Agents and Projects, the lane toggle, By project and By layer) does not slide there either. The slide was checked in Tern's phone client on a Mac, not yet on an iPhone.
- Dragging a quick action or a sphere in Settings needs Tern 0.9.32 or newer, on the Mac and on the phone. On an older Tern, `⌥↑` and `⌥↓` still move a quick action; spheres cannot be reordered there. A line cannot be dragged while you edit a field or while a spheres change is being saved. A drop that cannot be saved shows in its new place for about 1.5 seconds, then goes back.
- Closing a sheet or the cold-cache panel by clicking or tapping outside it needs Tern 0.9.38 or newer.

## Cache, compaction, and cold returns

See [Cold agents and compaction](../guide/cold-returns.md) for the choices and prices.

- Context sizes and costs are estimates. If the cache expires early, a restore can cost a cold write.
- The recommendation can be wrong. Without a supported judge, the text check uses only names and paths.
- A reload discards the plan. Simul cannot see a draft in omp's editor that delays compaction.
- An older omp session may not show a compaction point until you restart it.
- A window that learns of a compaction late can miss the animation.
- Prices can be missing for other models or stale when no omp runs.
- Key changes need an omp restart. If no omp runs, role changes may not appear until one starts.
- An agent that started before Simul learned each session's own roles shows its model on the context line at all times, until it restarts. On an agent started with `--model`, a role switch can then stop; the card says why.
- An agent that started before Simul learned the session's thinking setting shows its thinking level without `(auto)` until it restarts.
- An agent that Simul started on a role or a model before Simul passed that choice to its omp extension runs its `default` role on that model. After a Tern restart, it comes back on that model and level. A new agent does not.
- Simul does not read omp's default thinking level. For a role with no thinking level of its own, the context line shows any fixed level, also when it is your default.

## Find and project history

- [Find for closed sessions](../guide/find-sessions.md) cannot search whole conversations. History shows at most 50 matches.
- Results grow during the first scan. Later changes can take five minutes to appear; opening Find can refresh them sooner. A project's older-session count and its session explorer use the same scan.
- Without a sphere projects folder, the older root setting can include a folder that a sphere excludes.
- In Projects, Find misses repository lines and branch names. A query in Find hides the repositories card, and `j` and `k` skip its lines.
- The work line has no tap action. Git facts show only local state, with no fetch or behind count.
- [Layer providers](layer-providers.md) run on the Mac. Their chips accept no actions, cannot add queue entries and update at most once every 30 seconds.
- Dragging a layer to a new place needs Tern 0.9.32 or newer, on the Mac and on the phone; an older Tern has no way to change the layers' order.
- A layer's panel on the new agent's first message page shows facts only for a folder that has a project card. A folder you type as a path, or a project the current filter hides, shows Agents alone. A provider runs only while its chip is on, so a layer that is off has no panel. A draft there that asks its provider for the prompt (`prompt_from: "run"`) does nothing; a draft with its own prompt fills the message.
- A tap on a control behind the layers menu, or a key with the menu up, only closes the menu. A tap past a card's line order list or an ⓘ text closes it and still acts.
- An ⓘ text near the foot of a sheet can run past the sheet's edge until you scroll.

## Spheres in omp

See [Spheres in omp](../guide/spheres-in-omp.md) for what the extension applies.

- A tool deny is a guard rail. It does not isolate the session.

### Model restrictions

- If the extension fails to load or fails at startup, it blocks no models. Check the omp startup messages and run `simul why`.
- Model choices made directly in `eval`, live voice or remote memory can skip the model restrictions.
- An alias that matches none of the patterns in a restricted list does not count as restricted by that list.
- If you pick a blocked model and no allowed model can replace it, omp warns you but keeps the model.
- If the `default` role has no allowed model at startup, omp warns you but keeps the starting model.
- A request already in progress at a touch, including a title request, can still use the old model. It contains no text from after the touch.
- After a touch, a subagent can still retry on a newly blocked model from the retry chain it received at startup.
- Before omp's first model refresh completes, a title, compaction, judge or advisor can use the shorter model list.
- After a later refresh, the restrictions do not account for changes until the next prompt, and a refresh that leaves the model count unchanged does not cause a new check.
- Do not configure `simul-spheres/blocked` as a model. omp uses that name when a role has no allowed model.
- Simul's classifier does not load the extension. If you restrict its model, first choose a different classifier model in Simul.
- A `seance` session loads no extension, so it blocks no models and its reads do not count as touches.
- If a check fails with an error, the extension refuses the tool call or subagent. A failed check of a model you pick cannot stop the prompt.
- A touch can switch a blocked model in the main session and in normal subagents that run there.
- A later touch cannot switch the model of an isolated task or a subagent in a worker thread.

### Touches

- The shell tool counts the working folder you specify with `cwd`. In the command, it expands `$HOME` and `${HOME}` in words and in values after `=`, then skips any candidate that still contains `$`.
  Only absolute or `~` paths other than `/` count in the command, and only if the path exists or its immediate parent exists and is not `/`. Reads inside a script do not count.
- Reads inside `eval` and MCP servers do not count. An absolute or home-relative path in the input to a custom or MCP tool can count.
- Text that you paste gives the extension no path and does not count as a touch.
- A path outside every sphere does not change the policy. To remove allowances on a touch there, add a sphere for the folder with no allowances.
- A call that creates and reads a path in the same call does not count as a touch on that path.
- A write to a new path in a sphere does not add its denials.
- A read of an isolated task's copy counts as a read of the source path only in the main session or a normal subagent.
- A tool call in an isolated task does not count as a touch. The task keeps the policy it received when it started.
- A normal subagent in a worker thread follows its parent's tool denies. A later touch in the parent reaches the subagent at its next tool call. If the subagent cannot read the newer policy, it keeps the last policy it read. The subagent's own tool calls do not narrow the policy.

## Other windows and agent detection

- The bar follows one window: the one with the longest queue. It does not add their queues together.
- Simul can omit a new agent it does not recognize until it replies or reports a model.
- Some Tern status details appear only in the pane. Simul cannot show an agent that Tern does not list.
- Another agent's message that omp takes while a turn runs is part of that turn, so a turn you started stays yours. An omp loads Simul's feed writer when it starts, so an omp that started before this rule keeps the old one until it restarts: there such a message starts a new turn, and your finished turn can show in idle. A message you type during a turn still starts a new one.
- An agent's message to another agent waits in the receiver's inbox, not in its keyboard, so it never lands in an open question form or in your draft. A receiver that is busy or shows a form takes it when it is free. The receiver reads it as a message from that agent, not from you. An omp that started before this kind of message existed cannot receive it until it restarts: the sending agent gets an error and asks you to restart the receiver.

## Display and alerts

- [Code blocks](../guide/agents-view.md#use-a-code-block) offer only **Copy** when Simul does not know the agent's folder or shows only part of the message.
- Bottom rail markers can disappear in a short pane. Use `j` and `k` to reach their cards.
- A reload can lose scrolling, animation progress and text selection outside fields.
- Only long omp replies keep a reading position, separately on each client. Working, dialog and parked cards keep none. Each crew member's tab keeps its own position.
- A new reply clears the saved position. So does a card moving to another lane or an agent joining or leaving a crew.
  Simul loses the position when Find hides the card, you open Projects, or you close the agent.
  Reloading Simul or restarting Tern clears the positions. Simul forgets older positions as you read newer replies.
- A finished long reply opens at the top without a saved position. A working stream opens at the end and follows new activity.
- Column count follows window width, so split panes can crowd cards. If the selected lane empties, press `h` or `l` before `j` or `k`.
- Phone fields lack autocorrect, suggestions, dictation, space-bar caret movement, selection handles and Speak. You cannot select a card's text on the phone.
- In a nonempty field, Home, End, `⌘←` and `⌘→` move the caret even if you bind them to an omp option.
- Return inserts a line at the cursor in Simul rather than replacing a selection. An image-only paste over selected text can delete it without attaching anything.
- When you [paste an image on the phone](../guide/phone.md#paste-an-image), the spinning tile can wait up to 10 seconds for the image. Check the thumbnail for a stale image.
- On the phone, a touch and hold in a field opens Tern's pane menu and puts the keyboard away. After **Paste**, tap the field to type again. Tern sets this; a plugin cannot change it.
- Tern can ask **Allow paste?** before Simul receives pasted text with line breaks. See [Paste a long text](../guide/replying.md#paste-a-long-text) for the choices. **Cancel** pastes nothing.
- A long paste's file lives in your private temporary folder, and macOS removes old files there. The first long paste right after Simul starts can stay in the field while Simul finds that folder. A draft whose file is gone does not send and says so. A paste sent as **File** names a path that the agent can no longer read after macOS removes the file.
- A long paste's token ends with its own space. If you delete that space and type a digit after the token, you can change which paste it names or break the token.
- A send or a new agent's first message can hold up to 1 MiB.
- A hidden window can delay sounds and exports. A turn that ends without a completion status can enter the queue without a sound.
- Tern announces a pane only once until you look at it or act on it. A second finish or wait can be silent.
- Changing focus can briefly show both banners. An arrival while you type or view another lane does not get a later Simul banner.
- A moving thumb can delay Simul's banner. Hiding Tern's agent banners also hides crew workers' banners.
- A card that leaves the agent list for more than a minute gets a new banner when it returns to **Needs you**. After a shorter gap, as when a Tern update reopens the window, it gets none.
- A Tern update can break banner hiding. A banner that resembles a shell command can still appear.
- Clearing an alert can leave the agent's tab selected if Simul has not seen the previous tab. A parked pane keeps its alert.
- Reopening a Tern window clears alerts. A finished turn can lose its mark if Tern lists the pane more than two minutes later.

## Remote hosts and context

- Remote projects use the directory name. Simul cannot check remote repositories or transcripts, so cache timing uses only the model's rule.
- Different windows can announce the same remote pane. If its identifier changes, Simul can match by folder only when one agent fits.
- Only omp shows a context meter. Older versions can omit warning colours; a neutral role has no warning even at 100%.
- Non-omp cache times are estimates. Claude Code on a subscription can appear cold before its cache expires.
- Without a session link, a shared folder can leave the cache unknown. An omp outside Tern can cause a wrong transcript match.

## Session folders and project cards

- A project card's history misses sessions in subfolders and worktrees. Use Find with closed sessions instead.
- A session open outside Tern can appear closed. Resuming it starts another omp; its later turns can go to a new file.
- Without an agent or a matching Tern session, only Find shows a project's history. Session times show the last write, not the close.
- Opening or resuming an agent from the phone opens the tab on the Mac.
- A Tern session with several projects supplies one agentless card: its namesake or the project with the most panes.
- An unseen session needs a local repository beside a known project's folder. Simul remembers at most 32 sessions per window.
- Missing Tern details can leave only the pane title or command as a name and allow duplicate notices.
- Context's parts are estimates. omp names no source for a skill or an MCP tool, so a folder with agent config of its own counts a sphere bundle's skills and MCP servers as its own. Each reading runs omp twice.

## Tern runtime and background updates

- Tern can pause background updates. A sleeping, hidden or locked Mac can delay the list and temporarily disable sends.
- To disable App Nap for Tern, run `defaults write so.stencil.tern NSAppSleepDisabled -bool YES`, then `tern restart`. Hidden Tern windows will use more power.
- After a Tern update that could not restart its session daemon, the app and the old daemon can both run Simul, each with its own copy of the agent list. Each copy writes its actions over the other's. An open card's message can then take about 10 seconds to load, or longer while either copy has another action under way. A send made at the same moment as the other copy's write can be lost. This lasts until the Tern app restarts.

## Restarts and panes Tern stops drawing

- A [restart](troubleshooting.md) needs a local pane and a session file. If omp never replied, quit it in its pane instead.
- A restart loses background jobs, unsent omp drafts, scrollback and variables set only for the original command.
- An omp running directly as the pane's program restarts without shell setup, in a new pane that takes the old one's place. Its card keeps its lane, its time, its reason and its place in a crew there. A window that reloads during the restart does not move the card: it then shows the agent as a fresh idle, and a worker that reported to its lead can show in needs you until its next turn. A shell that finds an older omp can restart that version.
- **Bring back**, or a session you resume yourself in another pane, does not move the card in this way.
- Tern can announce the old process's exit as a failed command (status 143).
- Parked agents have no last message or context. Bring one back before restarting; it returns to the current session, not necessarily the original.
- Only the original window or Tern may be able to bring back a parked pane. Close can still work from Simul.
- While the Mac's screen is locked, Tern 0.9.40 can list a tab that the Mac window opens, such as a new agent's tab, in no tab (`tern ls`) until you unlock the Mac. Simul shows that agent in its lane, not as parked.
- Spawns from the `simul_spawn` tool take turns at Tern, because Tern loses a tab when two new tabs or splits open at the same moment. Other ways to open a tab, such as Simul's new-agent form or a `tern new` typed in a shell, do not wait for a spawn. No window can move a pane that lost its tab. For an idle omp there, **Bring back** closes the pane and resumes its session in a new tab: the omp process restarts, and background jobs, an unsent draft and the scrollback do not come back. While it works, bring back is refused.
- A subagent of omp (a `task` subagent, an eval `agent()` or a `/tan` clone) cannot spawn an agent or message one. Simul's extension hides the `simul_spawn` and `simul_message` tools from it and refuses a `tern new … omp` or `tern send` to an omp pane. The agent that started the subagent can do it with the subagent's result.
- Rows-mode omp can appear as `not drawn`; restarting it uses Tern's normal drawing mode.
- Closed-window rows require an omp session file. Simul can miss a high-numbered window that closed before it saw it open.
- For non-omp agents, an age after a restart can show when Simul first saw the state rather than when it began.

## Replies and dialogs

- Reply in the dialog when an agent waits for input. The reply field does not send through a pending question.
- `delivery not confirmed` does not prove failure. An unreadable or very large transcript can prevent confirmation; resending can duplicate the message.
- For a non-omp agent, `sent` means Tern accepted the text. Code goes to that agent as plain text.
- omp can treat a pasted shell prompt such as `$ git status` as text. It can refuse code while another command runs.
- A folded long paste or window reload can prevent Simul from recognizing a message that omp returned to its editor.
- **Interrupt and send** gives up after 30 seconds if the turn continues. A pending attachment in omp's editor can hold a send.
- A new agent's first-message error can go unreported after a reload, after two minutes, or if omp does not return the text to its editor.
- If Simul cannot read a dialog, answer in the pane. Large dialogs can use simpler rows. A form shows at most 40 questions (per tab in older tabbed forms); answer the rest in the pane.
- omp gives no answer receipt. If the dialog does not change within five seconds, Simul reports `Not answered: omp did not take the answer`.
- You cannot add a note while typing in omp's composer. On the phone, tap the note field if its menu does not raise the keyboard.
- Dragging from an option can hide the phone keyboard. Tab changes can briefly show an older or dimmed tab.
- In omp 19's card, every question is open. **Note** notes the row you touched last. To note another row, touch and hold it and choose **Add a note**.
- A deck card (omp's swipe deck) swipes left and right only, so a vertical drag on it still scrolls Simul; skip with ↑.
- A picture inside a form's question group shows its description on the card, not the picture. A picture in the form's opening text and on a deck card shows.
- A form an agent asks from an `eval` cell (`tool.ask(…)`) reaches the card through Simul's omp extension. An omp keeps the extension it started with, so an omp that started before a Simul update can lack this. Its card then gets the form only when the cell writes it as one plain string or reads it from a file (`read("local://…")` or a full path). Otherwise, answer in the pane.
- The send counts in **Settings › Replies** count what Simul queued, so a send the agent refused still counts. A text held for **interrupt and send** does not count if Simul reloads before it goes.

## Classifier and progress

- A reason labels a turn; it does not filter the queue. A missed request can show **keep going**, and automatic dismissal can hide a request.
- A step without matching words has no mark or button. Type your answer in the field.
- An incomplete or very long transcript can omit earlier text or text between tool calls. An inexact quote can show the last message's opening instead.
- A new model can take ten minutes to appear in the list; you can type its name sooner.
- When omp cannot be reached, or three classifier calls in a row take more than 14 seconds, phrase rules stay in charge for ten minutes. One slow call leaves only its own turn to the phrase rules. When omp or the model refuses the request, nothing pauses, so the next turn asks again at once. Under **Settings → Replies → Classifier model**, a red line shows the last failure for the model you chose now, since when, and until when omp is not asked. A turn that gets phrase rules this way is read again up to two times, after about eleven minutes or as soon as the classifier answers another turn. A turn that still gets no answer keeps the phrase rules.
- The classifier keeps one omp process running, which uses about 300 to 400 MB of memory. It stops after 30 minutes without a finished turn, and the next turn starts it again. A change to omp's settings or a new omp version takes effect at the next classifier call.
- Only a message to a live agent pane counts as a loop. A message to a shell does not.
- Progress can lag by about three seconds. A long transcript can show `progress unavailable`.

## Simul panes and phone chrome

- Use only one Simul pane per window.
- Hiding the phone's top bar needs Tern 0.9.14 or newer. A Tern update can bring it back, leave a gap or cover Simul.
- The phone line of **Active card** follows the device, not the window size. A narrow desktop window uses the phone layout but keeps the desktop line. It was checked in Tern's phone client on a Mac, not yet on an iPhone.
