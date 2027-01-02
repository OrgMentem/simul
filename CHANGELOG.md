# Simul and Spheres changelog

## Changes in 0.517.0

- **Move to project…** in an agent's menu moves its session to another project. No files move. omp moves the session, restarts and reloads, so the agent follows the instructions of the new project, and its tab goes to that project's Tern session. The agent must be idle, without background work.
- When an agent's tab is in the Tern session of another project, **Only its tab** in the same list moves the tab alone. Nothing restarts, and a hibernated agent sleeps on.
- After omp's `/move` to another project, also one that you type yourself, Simul tells the agent that its earlier files are still in the old folder. omp's own note says that they moved.
- An idle omp that you started in a shell restarts at one press. Before, Simul refused, because it compared omp's process with the shell's.
- If Simul reloads during a move, the move stops there, and a notice says how to finish it.

## Changes in 0.516.4

- A role or an effort that you pick in the first seconds after an agent fell asleep wakes the agent. Before, the card said that Simul could not reach omp, and your next message went to the old model. After a sleep that you start yourself, in the first minute of idle time, the card can still say so.
- With two Simul blocks open, a message right after such a pick waits until the block that you send from shows the agent awake. Before, it could skip the question about a cold cache.
- For an omp that never reported to Simul, such as one that runs with `--no-extensions`, a pick goes at once again. In 0.516.2 it could wait 15 seconds.

## Changes in 0.516.3

- When Simul and omp reload together, the card keeps your choices and the text you are still typing.
- Simul uses the pane for forms where two fields share a name or two options in one field share a label or value. This keeps picks and notes with the right options.
- The card tells you when it replaces a checkbox choice from the pane or sends an answer without the pane's edits.
- If omp reports the same value for a checkbox and **Other**, Simul keeps both copies. If it reports only one copy, Simul counts it as a tick. If you edit **Other** on the card in that case, check the whole group there before you submit.

## Changes in 0.516.2

- A role or an effort that you pick for a hibernated agent changes sooner: about 1.5 seconds after the tap in our tests on one Mac, where it took 5 to 9 seconds before. Simul waited until its own list showed the agent awake. Now it goes by omp's own report.
- A message that you send right after the pick goes to the model that you picked, as soon as Simul's list shows the agent awake. In those tests that was 2 to 3 seconds after the tap. It can wait longer when the cache is cold.
- A pick in the seconds before Simul knows that an agent sleeps wakes the agent first. Before, Simul could type omp's model key into the sleeping pane, and the message after it could stay in the field.

## Changes in 0.516.1

This version fixes places where Simul used an old or a missing fact after an agent slept, woke or changed:

- An effort that you pick goes only to the model that the card showed. Before, it could go to another model when you changed the model in the pane just before.
- When Simul cannot reach omp with a pick, the card says so. Before, Simul could type omp's model key instead, which can pass through other roles.
- When you take another model in the pane right after a pick, the card shows it at once. Before, it could show the pick for up to 15 seconds.
- A hibernated agent keeps more on its card: **Copy session file path**, **Copy resume command**, the warning color of a full context, the prices of its model, and **Effort** also when Simul cannot type omp's thinking key.
- When an agent sleeps and wakes within some seconds, Simul finds its new omp at once. Before, its restart entry could be missing or wrong for up to five minutes.
- A session that comes back without Simul's extension now says so, also when it had the extension before.
- A message from another host to a hibernated agent waits when one Tern window gives no answer. Before, the sender could read that the agent had ended.
- When a closed window does not answer, Simul asks it again after 30 seconds, up to three times. Before, it waited five minutes.
- When an agent moved between two windows, a window that gives no answer no longer brings back its old session.
- A crew card stops naming a wait that ended, and an agent in a closed window shows the time of its last turn.
- The quick action for a full context comes at the 60% that the card shows.

## Changes in 0.516.0

- A role or an effort that you pick on a card goes to Simul's omp extension in one step. Simul no longer types omp's model and thinking keys into the agent's pane.
- The pick no longer passes the roles between. A role with no thinking level of its own keeps the level of the session.
- A role or an effort changes at once while omp waits for your answer to a question. Before, it waited for the answer.
- Simul says why omp did not take a pick, for example when the model does not have the effort.
- Restart each omp to get this. An omp with an older extension, and one on another host, still get the keys.

## Changes in 0.515.6

- The closed cards around the open one keep the same small gap at every distance. Before, the gap became almost three times as wide from the third card on.

## Changes in 0.515.5

- On the phone, a sheet that you pull down or flick away goes down and leaves. Before, it first went back up, and then was gone. It also goes down when you tap outside it.
- In the phone's **Context** sheet, the name **Snapcompact** no longer runs into its bar.

## Changes in 0.515.4

- After a hibernated agent wakes, its card menu and the **Model** panel keep all their entries: **Compact context…**, **Effort** and the roles. Before, they could be missing for up to five minutes, and the **Model** panel showed only the quota rings.

## Changes in 0.515.3

- On the phone, you can pull the **Context** and **Model** sheets down from anywhere on them, also from a row. Before, only the small bar at the top took the pull. A list that is long enough to scroll still scrolls.
- In Simul's other sheets on the phone, the whole strip around the bar takes the pull.

## Changes in 0.515.2

- In the **Model** panel, the number and the logo of a quota ring stay in the middle when a new reading moves the ring's time mark. Before, the ring went to the left, and its number and logo to the right.

## Changes in 0.515.1

- When a turn ends and its open card moves to another lane, the card opens at your newest message. Before, a scroll up while the agent worked could leave the card at an older one. If you scrolled to an older turn in the last minute, the card still stays there.
- A phone that comes back shows the open card at your newest message. Before, it showed one of the oldest turns that the card had loaded. The older turns stand above, as always.
- With the card open on the Mac and the phone, a different width no longer makes Simul save a place that you did not scroll to. Each device keeps its own scroll position.
- In a turn that runs, the key for your turn before goes to the start of that turn first.

## Changes in 0.515.0

- **Idle** now shows the card you put down last first. Cards with a warm cache still come before the others. Within each group, the later of two times counts: when the agent went idle, and when you dismissed or snoozed it. A crew uses the latest time of its members.
- The next cache to go cold is no longer at the top of **Idle**. The rail still marks it in red when it is close.
- Before, an old report that you dismissed could land far down among the cold cards.

## Changes in 0.514.3

- After a long break, for example when your computer was off, a finished turn comes back to **Needs you** only when Simul knows that its agent runs the same session. Until then the agent can be in **Idle** for some seconds. In 0.514.2 Simul could use an old session file, so an agent could show the finished turn of an earlier session in its pane, and the alert of a new turn could stay hidden.
- When you resume another session in a pane, it no longer takes the finished turn of the session before it, or the result of a short turn that ended just before.
- What you snooze, dismiss, wake or read while Simul does not know the session yet stays as you set it.

## Changes in 0.514.2

- Agents in **Needs you** stay there when you start your computer again. Before, Simul could look at them before it knew which session each one runs. If the computer was off for more than two minutes, it then moved them all to **Idle**, and a snoozed or dismissed agent lost its mark. Agents that an earlier start moved to **Idle** stay there until their next turn.

## Changes in 0.514.1

- A message that you send right after you pick a model goes as soon as omp is on that model. Before, it waited some seconds more for Simul's list. After omp compacted the context while idle, the message still waits for the list, so that Simul can ask about the cold cache.
- When you pick a model for an agent that Tern hibernated, a message waits in the field until the agent is awake and on the model. Before, Simul refused the message.
- If you change a waiting message into a command, it needs a new **Send**.
- A pick right after a message waits until the message has left Simul, so the message goes to the model from before the pick.
- The **Model** panel starts with **now**, the current model, when no role of your model cycle has it.
- On a phone on its side, the effort levels are beside the quota rings, so the whole panel fits.

## Changes in 0.514.0

- Simul now gets omp's forms, decks and tool approvals from omp itself and sends each answer in one step. Before, it read what omp draws in its pane and worked the controls there one by one, so a new look in omp could stop the cards.
- **Submit** sends the whole form or deck at once. Swipes, **Undo** and **Start over** stay on the card until then. omp takes the answer whole or refuses it with a reason, and the card tells you which.
- What you set on the card goes to omp, and the rest stays as the pane has it. The card says which answers came from the pane and which it replaced.
- If a required field is empty or a value breaks a rule, the first **Submit** shows it, and a second one sends the form as it is, as in omp.
- The card shows what omp's own approval prompt leaves out or cuts, up to 6,000 characters in all. Past that, it says that a part is missing. An approval goes only to the call that the card showed.
- Each choice of an approval that omp remembers has its own row, for this session and for later ones.
- Restart your omp sessions to use this. Until then, and with omp earlier than 19.7 for forms, the cards work as before. So do selectors, confirmations and agents on another host.

## Changes in 0.513.7

- If you read an older turn while your message from the card waits, the card stays there when the message goes out. Now this also works if you close and open the card meanwhile, after a reload of Simul, for a very long message, and for the same message sent twice.
- A message that Simul could not send no longer counts as sent. If you type the same text in the agent's pane later, the open card goes to it.
- An open card keeps its place over a reload, however long ago you opened it.
- If you answer in the pane before Simul shows a turn that another agent started, the open card goes to that turn too.

## Changes in 0.513.6

- When omp turns the end of a reply into a question, the open card shows that reply once. Before, it stood in the work above the question and again right over the question. The same is fixed for a question in the middle of a turn whose form says little of its own.
- A reply from earlier in the same turn also shows once there, in its place before or after your answers, unless Simul has only a part of it.

## Changes in 0.513.5

- A card keeps the place where you stopped reading for 10 minutes. After that, it opens at your newest message again. Before, it kept the place until something new came.
- A message that you write in the agent's pane takes its open card to that message. Before, the card could stay at an older place, and open there the next time, if you had scrolled up, if it had gone back to a place before, or if you had edited your last message.
- An answer that you give in the pane ends the place too, also to a question that omp does not record, such as an approval.
- If you scroll up while an agent works and then back to the end, its finished reply opens at the start, as for a card that you did not scroll.

## Changes in 0.513.4

- No change in use. A test that did not know the feed's faster look at the model stopped the public releases of 0.513.0 to 0.513.3; this version has all of their changes.

## Changes in 0.513.3

- Your answers in an omp form stay while Simul and Tern catch up with a new session, and over a reload. A form that belongs to a new wait takes no answer from the one before.
- A message keeps its real delivery state when omp's feed goes away during the send. If Tern holds the message until the agent is ready, Simul says when it was delivered or that the agent has exited.
- Cards, replies and pending work stay with the right session when an agent changes session, a host reconnects or an answer arrives late.
- Layers keep correct facts when a read fails, and a failed update or install leaves the version that works in place.
- After a reload, **Closed sessions** stays selected in Find.
- The installers for the omp feed and Spheres use the omp profile of the shell where you run them. See [Install](https://orgmentem.github.io/simul/install/).
- Spheres: **Finish**, **Put back** and **Keep** work after Kit stopped in the middle of a write, and Kit keeps edits that you made in the meantime.
- Spheres: `simul focus mode` accepts names that start with a dash in `--known` and `--look`, and an option without its value gives an error.
- Restart omp in a running session to load the changes there.

## Changes in 0.513.2

- After a switch of model, the context line no longer names a plan for an idle summary that the new model cannot read. A send already ignored that plan.
- The **Model** panel shows **≤** only for a model that can read the summary. A model of the same provider on another API gets the full size, and is **too small** when that does not fit. It shows **–** when omp has not said which API a model uses.
- The panel shows **–** when it cannot tell, for example in a session with OpenAI server summaries from two providers.
- After `/clear`, Simul no longer uses a summary from before it.
- A new pick for the next send always replaces the one before it, also when you switch the model in between.
- Correction to 0.512.5: after a switch of model, a Snapcompact shows only the size that it left when omp's count before it is smaller than that. A larger count still shows, and is too low.
- The notes on such a summary now say that omp sends what the summary replaced. That is not always every original turn: omp starts from an older summary if the model can read one.

## Changes in 0.513.1

- The **Model** and **Context** panels are sheets on a phone only. A narrow window on the Mac shows the panel over the context line again, also while the phone shows the same agents.

## Changes in 0.513.0

- When you pick a role or an effort level in the **Model** panel, the panel closes and the context line shows the pick at once. Before, the panel stayed open with a spinner until omp had changed.
- On a phone, the **Model** and **Context** panels are sheets at the bottom of the screen. Pull a sheet down or tap above it to close it. A tap on the current role or level closes the panel too, on every screen.
- A message that you send while omp still changes waits in the field, then goes to the model you picked. If omp does not change, the line shows the old model again, a red mark says why, and the message stays in the field.
- A second pick replaces the first one. Before, Simul refused it while omp was still changing.
- omp's feed reports a new model within about half a second. An omp that already runs does so after a restart.

## Changes in 0.512.6

- The project list in **New agent** keeps its order while it is open. Before, an agent that started in another project could sort the list again and move the cards as you scrolled. A project that appears later goes last. A search, or going back to the list, sorts it again.
- When you clear a search in **New agent**, the list shows the first project.

## Changes in 0.512.5

- Only OpenAI's models can read an OpenAI server summary. When you switch such a session to another provider, omp sends the original turns again, so the context can grow several times over. Simul now accounts for that:
  - The **Model** panel shows the next send on such a model with **≥**, because the context there is at least as large as now. After the switch, the way back shows **≤** and is no longer marked **too small**.
  - The compaction sheet says that the model cannot read the summary. It no longer shows the summary's sizes or offers to keep it.
  - A Snapcompact after the switch shows only the size that it left, for example **Snapcompact · ≈187K after**. Before, it showed a size before it that did not count the original turns, so the context seemed to grow.
- Restart omp in a running session to load this change there.

## Changes in 0.512.4

- On a phone, a long reply uses more of the field's width. With an image from the inbox waiting, the image stands over the send arrow, and the text is up to 47% wider. The text also starts closer to the **×**.
- The field's scrollbar runs beside the text. Before, it covered the ends of the lines.
- The image from the inbox no longer covers the end of a guess that the empty field offers. The number of waiting images is on the image's corner.
- **Kit** works with chezmoi 2.75.1. If one entry in the chezmoi source cannot be built, such as a file where a folder is, that chezmoi reports an error, and Kit stopped every change that needed the chezmoi check. Kit now checks the path itself again and names the file that chezmoi manages.

## Changes in 0.512.3

- **New agent** keeps your place if you scroll the project list as it opens or just after you resize the window.

## Changes in 0.512.2

- **Undo** of the close of a crew's last worker keeps your Find.
- When the close of a crew's last worker fails, the crew comes back on time. The lead's card stays open if you opened it, and the tab that you picked stays picked.

## Changes in 0.512.1

- When you close the last worker of a crew, the lead has its own card at once, in its own lane. Before, the crew card and its tab row stayed for several seconds, until the worker's pane had closed. **Undo** brings the crew back.
- When you confirm the close of a worker that works, its tab goes at once. That close has no **Undo**.

## Changes in 0.512.0

- Agents on another host join your spheres. That host says which sphere the agent's folder is in, and Simul puts the agent in the sphere of the same name here. The spheres you choose, and the Focus, now apply to these agents too. Before, all of them were under **Other** and always showed.
- **Arena** names the other host beside a project, or on the agent's line if the project has agents on two hosts.
- To get this, update the part of Simul on the other host: run `tools/remote-install HOST` again.

## Changes in 0.511.3

- Picks on a form that an agent's `eval` cell asks stay when omp moves the cell to the background. Before, Simul dropped them when the agent wrote its next reply, and **Submit** could send blank answers.
- With omp 19.9, **Submit**, **Cancel** and notes no longer reach another form that the agent opened meanwhile with the same number of questions. Before it picks, Simul also checks the text of each option you changed.
- A form's text shows characters such as `&ndash;` and `&hellip;` as omp does.
- If a form from an `eval` cell is open during this update, pick its answers again.

## Changes in 0.511.2

- The card of a turn that you stopped says **Stopped**, with its time. Before, it said **Interrupted**, which now names only work that a restart interrupted.

## Changes in 0.511.1

- An agent that a crash or a restart stopped in the middle of its work now shows **interrupted**, and its card says **Interrupted by a restart**. Before, it said **cut off**, which did not say what had happened.

## Changes in 0.511.0

- The two halves of the open card's context line open what they show:
  - A tap on the left opens **Context**: the size, the cost of the next send, how long the cache stays warm, and each way to compact.
  - A tap on the right opens **Model**: the quota rings, each role with its quota and the cost of the next send there, and the effort levels. A role or an effort now takes two taps.
- **What fills it…** and **All models…** in these panels open omp's `/context` and `/model` in the agent's pane.
- A note on the cache, such as `cold 410K`, shows on the left and no longer hides the model. The percentage stays at the left end, before the window's size.

## Changes in 0.510.2

- A tap that arrives late, for example from the phone on a slow link, no longer does something else than the button showed:
  - A tap just after you type the first letter no longer stops the agent where **Send** comes up. A **Stop** for a turn that has ended does not stop the next one.
  - **Dismiss**, **Snooze**, **Wake** and **Dismiss all that need you** leave a card alone that asks something new meanwhile, and Simul says so.
  - A double tap on **Send** or a quick reply no longer confirms a warning before you can see it, such as the one for a shell command. The keyboard confirms as before.
  - **Pin to the top** on a project's page changes only the project it was drawn for.
- When the phone comes back and you tap in Simul before you type, Return adds a line at once. Before, it could send a half-written reply for about two seconds.

## Changes in 0.510.1

- When several agents start agents of one project at the same moment, the tabs open in one Tern session, also when the folder names differ only in letter case, and a slow start no longer makes another one fail.
- An agent that starts in a folder whose name begins with a dash opens again. It goes to the session of the agent that started it.
- A split beside an agent no longer looks up the folder's project. Restart an omp session that runs since before this version to get these changes there.

## Changes in 0.510.0

- After a crash or a restart, an agent that was in the middle of its work shows **cut off** in **Needs you**. **Continue** on its card wakes it, and omp goes on where it stopped, with its subagents. **Continue all** at the top of the lane wakes all of them, two at a time. Before, such an agent looked like one that had finished, and went on only when you opened its pane.
- An agent that a crash stopped in its first turn comes back with its session. Before, its pane could open an empty one. Restart an omp session that runs since before this version to get this there.

## Changes in 0.509.6

- With omp 19.9, the card shows and answers omp's questions and decks again. omp 19.9 draws them above its composer, and the card said **Answer in its pane**.
- omp 19.9 can turn an agent's closing question, such as "Do you want me to fix this?", into a question with options. You can answer it on the card. For several questions at once, restart an omp that ran before this update.

## Changes in 0.509.5

- In a rewind on the card, a long message that shows only its first lines has the dashed line around it too. Before, it had none.
- When you step from message to message in a rewind, the dashed line shows whole at the top of the card. Before, its upper side was cut off.

## Changes in 0.509.4

- When you reply to the open card in **Needs you**, the next card goes straight to its place, as after a dismissal. Before, it stopped one header too low and jumped up at the end.

## Changes in 0.509.3

- An agent that another agent starts in a new tab opens in the Tern session of its folder's project, and Simul makes that session when there is none. Before, the tab opened in the session you were looking at. An agent in a temporary folder opens in the session of the agent that started it. Restart an omp session that runs since before this version to get this there.

## Changes in 0.509.2

- On an upright phone, the rail beside the cards ends above the navigation row. Before, its last bar ran down behind the row and faded out.

## Changes in 0.509.1

- When a compaction or a restore runs before your message, the card leaves **Needs you** as soon as you send, as at any other reply. Before, it stayed until the step ended, which could take minutes. If the step or the message fails, the card comes back with the reason, and your message stays in the field.
- When an agent gets a new session during such a step, the card says at once that your message did not go. Before, Simul could wait up to 5 minutes.
- When the open card leaves its lane, Simul no longer opens a card that folded after a send.
- When your reply to the last card in **Needs you** does not go, that card opens again. Before, no card was open.
- The number on Simul's tab leaves out a card as soon as it folds, as the lane's number does.

## Changes in 0.509.0

- The open card says what its agent waits for, as the closed card does: `Waiting · Release build`, or `Waiting · Reply from` and the name of the other agent. Before, it said only "Waiting".
- A closed crew card shows what each worker does that the lead waits for: its open to-do and the count, such as `NOTES: Check the links 2/9`, for at most three workers. Before, it showed only their names.
- A `/tan` that failed no longer counts as done while other subagents work.
- A subagent that fails before it starts no longer shows as running for up to two minutes.
- A `/tan` or a subagent that starts counts once in the line of a waiting card, in the open card's counts and in the warning before you close a pane. Restart an omp session that runs since before this version to get this there.
- Simul's styles are 7 KB smaller as Tern loads them, with no change on the screen. They were close to Tern's limit, which left no room for new parts.

## Changes in 0.508.0

This version makes Simul smoother on an iPhone.

- A message, an answer, a stop or a dismissal from the phone reaches the agent at once. Before, it could wait up to a second.
- A tap shows its result sooner: Simul draws once for each tap, not twice.
- Buttons react while your finger is on them: quick replies, Send, Stop, New agent, the turn arrows, the choices in sheets and questions, and more.
- When you step to another card, it lands in its place. Before, it showed one header too low or too high for a moment, and a second correction could undo your own scroll.
- Two quick taps on a turn arrow move two turns.
- Older messages load earlier while you scroll up, so a flick seldom stops at a false top.
- When you dismiss or snooze a card in Needs you, the next card opens at once. If the dismissal fails, the card comes back open. If the agent asks something new in that moment, the card stays.
- A sent message loses its pending mark sooner after omp takes it.
- After a reconnect, the phone no longer goes back to a pane you left. This had stopped working after a Tern update.

## Changes in 0.507.1

- The box around the quota rings is only as wide as its rings.
- With omp's own numbers, the ring of the agent's provider comes first.

## Changes in 0.507.0

- An agent that works through its subagents counts as working: the star on its project mark moves, and its dot is filled. A still star and a ring now mean only that it waits for a job, a reply or another agent.
- While subagents work, the card shows their newest step in place of their names, such as `1/4 · Running tests`. The count keeps the subagents of the same group that ended earlier. Point at the line for the names.
- The still star is now the blue star on an iPhone too. The iPhone drew it as a green emoji, also on the phone's **Working** button.

## Changes in 0.506.3

- The quick actions stay available while you read an older turn. Before, they dimmed and took no taps when you scrolled up. Sending one returns the card to your newest message, as a typed message does.

## Changes in 0.506.2

- A waiting agent's card shows a failed job or subagent also when nothing else runs. Before, it could say only "Waiting".
- A job with a name of its own always shows it, also when the name has a sign such as `&` or is the first word of its command.
- When an agent waits for more than three replies, point at the line to read all the names.
- The star of a crew moves also while a parked lead or worker works, and the crew's card shows a parked lead's step. In the projects view and the new-agent form, a parked agent that works keeps its ring.
- When Simul loses contact with omp's data on another host, the star of a waiting agent there no longer stays still.
- In the projects view, cards by layer mark each agent that only waits with a ring, as the project cards do. The line of such an agent with no to-dos says "Waiting", not "Working".

## Changes in 0.506.1

- A tap on **Newest** in an older turn no longer opens the quota rings.
- The quota rings now also open from the card of a session with no message yet.
- If omp gives no quota, rings from a quota file that is too old no longer stay on screen.
- With several accounts, an average of exactly 40% or 15% left now has the right colour.

## Changes in 0.506.0

- A finished agent that asks for nothing has a green dot in a crew's header and on its project card. An orange dot still means that an agent needs you, for example for an answer or after a failure. The orange dots come first, then the green ones.

## Changes in 0.505.1

- After Simul loads again, for example at an update, a card could stay at the start of its text instead of where you stopped reading. It now always goes back.
- When a card goes back to its place, it no longer takes back a scroll you make at that moment.
- A card goes back to the right line also after a jump to a turn, after steps you opened were read, and in a turn with messages from other agents. Places in such turns from before this version open at the start once.
- A new reply to another agent, or one that arrives while the card is still on its way to your place, opens at its start.

## Changes in 0.505.0

- See how much of each provider's quota is left: click or tap the left end of the open card's context line. Each ring shows the percent left, with a blue mark for the time left in its window. The ring of the card's own provider is highlighted, and a tap on a ring gives its reset time. The numbers come from `omp usage`.
- Another tool can supply these numbers: write them to `quota.json` in Simul's state folder.

## Changes in 0.504.0

- A card whose agent only waits says so in a few words, beside a timer: `1/4 subagents`, the name of a job, or `Reply from KEYS`. Before, a wait for one background job showed its whole shell command, and a second line repeated what the job does. Point at the line for the details.
- The agent's to-do stays on the card while it waits. Before, the wait took its place.
- The star on the project mark stands still and dims while the agent only waits. On a crew's card the star moves while any member works, and stands still when every member waits.
- In a crew's dots and tabs, and in the dots under a project's name, a ring now marks each agent that only waits, also one that waits for its subagents or a job.

## Changes in 0.503.6

- The dots in a crew's header are easier to count. Each worker is one dot of the same size, in rows that fill from the left, at most three rows of four. A worker that needs you is an orange dot at the start, and its tooltip, tab and row in the member list say why. The header no longer repeats the number of workers; it is in the tooltip.
- A crew of 13 or more workers shows one dot per state with its count, and all workers that need you share one.

## Changes in 0.503.5

- In the new-agent form, the chip that offers images from the inbox is now inside the message, at its right edge, as in a reply. On a phone, the model has more room in the row of buttons.

## Changes in 0.503.4

- The prompt marks of a conversation now stand on the scrollbar, against the card's edge. The text has the same space on its left and right again.

## Changes in 0.503.3

- In the new-agent form, the `×` that clears your message is now inside the field at its left edge, as in a reply. On a phone, the project's tile stays beside the back arrow while you type.

## Changes in 0.503.2

- On an iPhone with a Tern older than 1.0.6, the prompt marks beside a conversation's scrollbar did not show since 0.502.12. They are back, and the scrollbar is as easy to see as before.

## Changes in 0.503.1

- A card goes back to where you stopped reading in an omp conversation. Before, Simul lost the place when you had read long conversations in several cards, when the agent was at work or changed lanes, when you went to Projects and back, and at each Simul update. A new reply still opens at its start.

## Changes in 0.503.0

- Agents at work, their running tool calls and the commands that run in Projects take the colour Tern 1.0.6 uses for running work. The accent colour now marks only what you select, what is new and what you can press.

## Changes in 0.502.12

- On Tern 1.0.6, with Spheres installed, every scrollbar in Tern shrank to a small stub. Scrollbars have their full size again.
- On Tern 1.0.6, the bar with **Move to…** and **Delete** was missing when you picked items in Kit. It is back.
- On Tern 1.0.6, the prompt marks beside a conversation's scrollbar did not show. They come and go with the scrollbar again.

## Changes in 0.502.11

- On the phone, an open card now shrinks as a whole while you touch and hold its header, as a closed card does. Before, only the header's contents shrank, although the menu is for the whole session.

## Changes in 0.502.10

- An open card keeps the conversation on screen while a remote host reconnects.
- If an agent starts a new turn while you confirm a crew close, Simul leaves the crew open.
- When the list of models changes, Settings keeps the role you chose with the arrow keys. If the role disappears, Settings no longer saves its replacement.
- An old inbox scan can no longer bring back an offer you dismissed.

## Changes in 0.502.9

- The longer prompt mark beside the scrollbar follows the text while you scroll. Before, it moved only when the scroll stopped.
- At the end of a conversation the newest prompt's mark is always the longer one. After a scroll through older turns, the mark before it could keep that place.

## Changes in 0.502.8

- A tap on a prompt mark takes you straight to the prompt. The text no longer slides into place, and the mark stays the same size under your finger.
- A card leaves one blank line below the last reply when there is room. Pull past the bottom to see the text spring back. The text stops without a bounce near a page that has yet to load, on very long pages and with Reduce Motion.

## Changes in 0.502.7

- In dark mode, Projects shows slightly lighter rows in both **Cards by project** and **Cards by layer**. Headers and open agent cards keep their colours.

## Changes in 0.502.6

- Hindsight allows more time for slow projects and queued bank reads. A bad write date no longer hides missed sessions. The table warns when it cannot check split tags.

## Changes in 0.502.5

- If the folder of a new project has an old entry, a bundle that you add joins the ones it has. Simul removed those that the form could not show.
- A bundle starts on only if more than half of all projects in the folder use it. Projects without bundles of their own count now.
- The line over the first message follows your spheres file as it is now: what a sphere uses since Kit's last check, what a project entry denies, and the spheres that **git init** puts the project in. It counts every skill and names every MCP server that loads, also outside every sphere and in a sphere inside another one, and leaves out what your omp settings switch off.
- The start does what the line shows. If Kit can no longer add one of the bundles, the form says so instead of starting the agent without it. Your choice stays when a bundle moves to the Kit folder or back.
- With a linked spheres file, the line no longer disappears while Simul reads the links again. The form knows a bundle also by a path that leads to it through a link.
- If Simul reloads while Kit writes the bundles, your message comes back after the write, so that a second start cannot meet the first.
- If a start stops before Kit wrote its bundles, Kit offers **Put back** for that change, not **Finish**.

## Changes in 0.502.4

- A worker that reported to its lead stays out of **Needs you** when Tern hibernates it. Before, the crew card stayed in **Needs you** and opened that worker's tab when you prompted the lead.
- The same is true when the worker reports after its lead answered a question, or answers its lead in a turn that another agent started.

## Changes in 0.502.3

- Hindsight now checks your current projects before it looks for lost tags in past session folders. A slow search for lost tags no longer uses up the time for project checks.

## Changes in 0.502.2

- Prompt marks stay in place when you click or tap them. They appear and fade with the scrollbar.

## Changes in 0.502.1

- The Hindsight layer now refreshes other projects when one tag fails or takes too long. A warning shows which checks are incomplete. Simul keeps the last results if the whole bank fails.
- **Lost tags** shows a `+` for an incomplete count. **Fix lost tags** waits for a complete check.

## Changes in 0.502.0

- Simul checks the session and the turn again before it sends a delayed reply, closes an agent or restarts it.
- If a save fails, you can recover your answer or quick action. **Next draft** switches between unsaved versions.
- Remote sessions recover after a restart even when the clock changes. A late reply cannot clear a newer request.
- Kit keeps a record of unfinished Git work. Return to the original branch to finish the update without a second commit.
- If an update stops, Simul keeps your local edits and leaves a branch you switched to alone.

## Changes in 0.501.0

- When you name a new project, a line over the message says what its agents get. Select **Use bundle…** (`⌃⌥k`, or `+` on the phone) to give the project more of Kit's bundles before its first agent opens.
- A bundle that most projects in the same folder use starts on, and the line says so. A word in the name or the message can offer a bundle, but only your choice adds it.
- **Recent changes** in Kit shows the bundles of a new project as one change, with its **Undo**.

## Changes in 0.500.0

- Click or tap a mark beside the card's scrollbar to jump to that prompt.

## Changes in 0.499.1

- Agent cards use the space beside the left rail again.

## Changes in 0.499.0

- A question card opens at the question. Scroll up to see your message and the agent's work in that turn, with each step, as the working card shows them. Before, the card had only the messages, on one line.

## Changes in 0.498.1

- The kata layer now refreshes other projects when a folder fails or takes too long. Its row shows a warning, and the totals show **Partial**. If no project answers, Simul keeps the last results.
- When issue lists exceed the size limit, the kata layer keeps the counts and leaves out the largest lists first.

## Changes in 0.498.0

- The rail now sits on the left of each lane, opposite the card's scrollbar. On the phone, the lane toggle stays at the bottom left. The **Controls side** setting and the shortcut in the Arena menu are gone.
- Marks on the scrollbar show roughly where your prompts start in an omp conversation. The longer mark follows the turn you read.

## Changes in 0.497.3

- The kata layer refreshes your projects even when Kata suggests a project for an unknown Git alias or rejects a local Git path.

## Changes in 0.497.2

- When you answer a question and the agent goes on, your answer stands where you gave it: after the work before the question and before the new work. Before, it stood over all the work of the turn.

## Changes in 0.497.1

- A table with marks in a reply has the cell spacing of Tern 1.0.5's own tables again. On a narrow card its long text stays readable, and the table scrolls sideways with a faded edge.

## Changes in 0.497.0

- Select **Use bundle…** on the project page or **Use in project…** in Kit. New agents in that folder get the bundle without a change to the sphere.
- Select **Stop using** to remove the bundle from the project's list. Other projects keep their choices.
- ACP hosts skip project bundles to keep one project's commands out of other projects in the same process.

## Changes in 0.496.15

- A short turn no longer brings back an old reply hint. Sleep keeps hints hidden while you have text in omp. A restart keeps your latest choice.

## Changes in 0.496.14

- Repeated Page Up commands after a step no longer pull you back to that turn. An open card glides again when it changes lanes.

## Changes in 0.496.13

- The up and down arrows scroll only the conversation. The carousel stays in place when older messages load as you scroll.

## Changes in 0.496.12

- Reply hints now survive compaction, sleep and reloads. Each card keeps the hint you selected and remembers if you cleared it.

## Changes in 0.496.11

- Newest returns to your latest turn without moving the open card in the carousel.

## Changes in 0.496.10

- Long conversations load older messages in smaller groups so a flick on iPhone keeps scrolling after you lift your finger.

## Changes in 0.496.9

- An agent, a shell or a past session in an ovnfs checkout now belongs to the project of the folder you opened the checkout on. Before, each checkout had a project card of its own. A new agent in a checkout opens in that project's Tern session.
- A project no longer loses its card when its latest session was in a worktree or checkout that is gone.
- A worktree whose Git link is relative now has its project's **Run** entries and folder.

## Changes in 0.496.8

- On iPhone, you can scroll long conversations in both directions without the text springing back when you lift your finger.

## Changes in 0.496.7

- The new-agent form hides **Worktree** outside Git repositories. If you already turned it on, you can still turn it off.

## Changes in 0.496.6

- On Tern 1.0.4, the iPhone could jump back to a pane you had already left after **Open pane**. Simul now clears the jump on the host so Tern does not repeat it when the phone reconnects.

## Changes in 0.496.5

- Messages and rewind buttons no longer cover the turn counter as you scroll back.

## Changes in 0.496.4

- When you scroll or step through a crew member's messages, the card keeps your place as other workers start and stop.

## Changes in 0.496.3

- After you step to another turn, you can scroll in either direction without the card pulling you back.
- Compaction lines in scrollback show the method, the token count before compaction and omp's estimate after it (≈), when available.

## Changes in 0.496.2

- The sphere policy shield now stays in the card header in every lane, including on snoozed cards.

## Changes in 0.496.1

- The sphere policy shield stays beside the title on collapsed Working cards as the current step changes.

## Changes in 0.496.0

- With no agent, Needs you says "No agents running" and offers **New agent** and **Resume a closed session**. On the phone, "All clear" also shows how many agents are idle; a tap opens them.
- Settings and the card menu say when an omp runs without Simul's extension, and restart it when it is idle, after a question. If no omp has the extension, the row opens the install guide.
- With no sphere, Kit and Edit spheres offer **New sphere**: one sheet with the name, the projects folder and how many projects join. The tours wait for the first sphere, and stay off when Kit or the spheres file is read-only.
- `m` opens the menu of the selected card or line; arrows, a first letter and Return work in it, and a submenu takes its place. A question that it opens starts on Cancel. `j` and `k` also stop on the closed sessions line. In Kit, `m` is still Move.

## Changes in 0.495.0

- Agents on two hosts can message each other: turn on **Settings › Replies › Messages between hosts**. An agent here can ask one on another host that your windows show, and gets its answer, and the other way round. It is off by default, because a message can start a turn. Update Simul's part on the other host with `tools/remote-install HOST`, and restart the agents on both. See [Agents that message another host][].

## Changes in 0.494.0

- One command installs or updates the part of Simul on another host: `tools/remote-install HOST`. It checks the result, puts the older version back when a step fails, and says if omp needs a restart there. See [Show agents on another host][].
- A skill or command that you send while an agent works, and that `/new` drops from omp's queue, no longer shows as sent: the card says "Delivery not confirmed" and gives you the text back. For agents that start with this version, Simul can tell a dropped skill from one that already ran.

## Changes in 0.493.0

- A worker whose omp quits or hibernates before its busy lead has read the report no longer comes back to Needs you.
- After Simul restarts a lead, a worker that asks it a question and then finishes no longer shows as if it had not answered. Agents need a restart to get this.

## Changes in 0.492.0

- Restarting an agent, or bringing one from a closed window, now counts as done only when it has ended: a card lights only if its agent restarted, and a card you closed stays away until the close has ended.

## Changes in 0.491.0

- If you close Simul right after a form's Submit, the rest of the answers still reach omp.
- omp's guess no longer comes into the empty field you are in: it shows as a hint, and fills the field when you leave it empty.
- On a crew card, a late tap on a question's field never opens another member's question.
- After `/new` or `/resume` in the pane, the card shows the new session within some seconds. After `/new` from the card, the next message can go sooner, and Return says why while the last send is still on its way.
- A question you dismissed no longer hides the next one that opens right after it (agents started with this version).
- **Snooze** no longer shows on a card that waits for you in the middle of its turn, where it only dismissed the card.
- On a project's page, **Remove** names files that Git ignores, such as an `.env`, before it deletes them with a leftover worktree or task clone. On the phone, the buttons of a check stay inside its card.
- The Git layer counts and lists commits to push on a branch that you never pushed.
- Spheres: Kit's **Use my Git login** now works with the `gh` helper. The credential helpers that you approve run with your home folder, and Kit asks again when the list changes. If the switch was on before, approve it once more.

## Changes in 0.490.0

- When the session in a pane changes at the moment that you send from its card (`/new`, `/resume`, a fork), omp refuses the text, and the card keeps it and says why. Press Send again to send it to the session that is there now. Restart the omp session to get all of this.
- Spheres: A folder move with a Kit folder that stopped half-way can finish after you edit the spheres file; before, Kit could stay locked. If Kit is locked by such a move now, choose **Retry**.

## Changes in 0.489.0

- The card of an omp on another host holds the whole conversation too: scroll up, or use the pill, to read your older turns. The other host reads its session itself and sends the parts you look at.
- Update the part of Simul on that host to get this: see [Show agents on another host][]. Until then its cards show the newest turn alone, as before.
- That part now also writes: the turns of a conversation you open go to a folder beside omp's feed on that host, and leave with the session. A rewind from such a card is still not possible.

## Changes in 0.488.0

- An open card of an omp on this computer holds the whole conversation of its session, back to the last `/clear`. It opens at your newest message, as before; your older messages and omp's replies stand above it in the same text. While you read an older turn, a small pill goes from turn to turn (`⇧⌥↑` `⇧⌥↓`), lists all your turns, and goes back (`esc`).
- The card stays on your newest message when other agents write to that agent. What they sent follows it, and a note at the lower edge says who wrote and how the newest reply begins.
- Each message has its own rewind button: yours, another agent's, a compaction, and what started omp again after a background job. A press marks the message and dims what the rewind takes out; nothing moves. Under the text, the card says what goes and offers **Rewind here**. The list of 60 turns that the rewind had is gone. Your answers to a question have no button: go to them with **Every step**, and omp asks the question again.
- Simul reads the conversation from omp's session file on this computer and keeps it in its feed folder while that omp runs. It works with omps that run already.
- Cards of Claude Code, Codex and agents on another host show their newest turn, as before.

## Changes in 0.487.0

- After a reload, the open card stays with its agent when that agent moved to another lane; before, another card could open and take the keys.
- Text that you typed into a form is kept in a row when its question ends, and the close of an agent names it.
- A new-agent form that you close without a start keeps its message, project and options for the next **New agent**, also over a reload. `×` clears the message.
- **Worktree** in the new-agent form is off where omp can make none, and names the cause: no Git repository, no commit yet, or a worktree already. A start with **Worktree** on checks the folder first and does not open an agent in the folder itself.
- On the phone, your first message in a pane that you opened with **Open pane** brings you back to Simul. **Return after a message** in Settings › Display turns this off.
- When a very busy Mac stops Simul while it opens an agent or resumes a session, Simul opens no second one. The form says to look for the agent, and it takes your message back.
- Keys act on the card that you see: after a visit to the Projects view, on a closed crew card, and when a crew forms, ends or moves while you type.
- After `/new`, `/resume` or `/clear`, a card no longer shows messages of the old conversation. **Leave crew** and **Join crew** stay with a worker after an edit, a rewind or a fork.
- A command that you picked to run after an answer, and the checks of a question, no longer disappear because one update misses the agent. If the command cannot run, Simul says so.
- If Simul cannot close a parked agent, or one in a closed window, its card and your text stay.
- **Dismiss all** leaves a card that arrived while the menu was open.
- A quick action that Simul cannot save keeps what you typed and says why.
- An answer that you give on the card (a deck, a form, an option, an approval) ends an edit of a sent message that you did not send; your text stays. Before, the next Send could rewind the turn with your answer.
- **Submit** on an ask's card changes only what you changed there. Ticks, notes and answers that you set in the pane stay.
- Files that omp edits in its default format are named and counted. A skipped or stopped call no longer shows as failed. "Tests pass" and "tests fail" show only when the command's result says so. Restart the omp session to get all of this.
- A new turn no longer shows "Waiting" or another step of the turn before.
- A parked card that you dismissed, snoozed or read stays so when its pane comes back.
- Another program in an omp's pane no longer shows that omp's reply and tasks.
- A worker's result reaches its lead after Simul restarted the lead.
- **Bring here** asks first when background jobs or subagents would stop.
- With all windows shown, you can restart an agent of another window.
- A folder move keeps the project's image.
- Two windows that change quick actions, pins or primary folders at the same time no longer undo each other: the second is told, and typed text stays.
- With a sphere view on: `k` no longer takes back a close, ticks in a large form show at once, the dismiss key leaves a hidden card alone, and a failed send of a hidden agent says so.
- `j` and `k` skip a card that is on its way out. A project page that you opened from Agents no longer covers the next card.
- Spheres: A sphere's deny stays in force while a folder move is unfinished. A folder move that cannot update the spheres file stops before the folder moves. After `git worktree repair`, **Recover** ends a stuck move.
- Spheres: Text that you type in **Edit spheres** is no longer lost without a message.
- Spheres: Kit no longer loses unsaved field text when a check stops listing the item. A line says "Unsaved text", and **Review** shows it and can discard it.
- Spheres: A Kit press that you make while Kit asks what a lost Undo did now runs.
- Spheres: On a second Mac, a Kit source does not update by itself until you choose it there.
- Spheres: Renaming or deleting a sphere, also with `simul import`, keeps your choice between two sources' skills. Undo of a deleted sphere gives its moved bundle back to it.
- Spheres: Renaming an item that omp settings turn off, or whose new name they turn off, shows a draft first.
- Spheres: Kit claims local changes in an old source version only when it found one. Skills that a pattern in `skills.ignoredSkills` turns off no longer count in the start cost.
- Spheres: **Edit spheres** asks before it removes a deny from a project. Kit no longer calls the spheres file invalid after you change a sphere's folder.

## Changes in 0.486.0

- The card of an omp on another host shows your prompt with its time, the to-dos, the tools and the whole reply. You answer its question forms on the card, and omp confirms what you send. The other host needs a small part of Simul: see [Show agents on another host][]. It needs Tern 1.0.3 or later.
- A card of another host says why it shows less: the host is offline, Simul is missing or too old there, omp has no feed, or the clocks differ by more than 30 seconds.
- The card of an agent on another host no longer offers **Run**, which ran the command on this computer, and shows no picture from a file of that name here.
- Such an agent joins no crew. The rewind on its card, a cold return with a summary and **Changed by** do not work there, and its card does not change while no window shows the host.

## Changes in 0.485.1

- A reload, an update or a close no longer drops the reply that waits under an edit of a sent message.
- The text field of a question (a form, **Other**, a note, a password) no longer shares its text with the reply field. A rewound prompt, a command that failed, a message taken back or an image that was still being saved can no longer land in an answer, and an answer can no longer go out as a message. When a question ends while you type, your text waits in a row above the reply field.
- An answer stays on the card when one update cannot read the question.
- A parked lead keeps its crew while it works, and you can join a child to it.
- A prompt to a worker no longer takes it from a lead that failed or has an unanswered message.
- When a sphere view hides a lead, all counts of agents that need you agree.
- Going back to an older version of Simul loses text that you typed in a question's field and did not send.

## Changes in 0.485.0

- With All windows on, a crew member no longer offers **Land** for a report that its lead already took.
- A hidden sphere counts the agents of closed windows in "hidden" and "need you". The tab title no longer counts a card whose close waits for its undo.
- The folder move names the agents that work or ask in the folder, also after a restart of the Tern app or its daemon.
- A session that you close in a window that does not answer shows as closed.
- When Simul cannot read an omp dialog, the card says where to answer it.
- **Quote into reply** opens the agent's card also when Simul shows Projects, a project page or Kit. With a sheet open, the quote waits in the draft, and a notice says so. A quote takes the place of omp's own suggestion in the field.
- The dismiss key does nothing to a card behind Kit or **Edit spheres**.
- The docs say what is on by default in omp (idle compaction, suggested replies) and how to turn it off.
- A project card lists a crew's lead and members by their lanes; a lead that needs you is no longer last. The closed line in **Idle** lists only the sessions of the shown spheres, and **Clear** keeps those of hidden spheres.
- A message with an image, or a long paste sent as a file, does not go to an agent on another host, which cannot read the file. The card says so, and the text stays. When Tern's window shows another host, Simul does not start an agent, a shell or a command there by mistake. A folder move waits with the reason instead of starting an agent there.
- A move of the caret no longer cancels a message that waits.
- The open card stays with its agent when a crew forms around it, and your typed reply stays. When a crew ends or an agent leaves it, you stay on the agent that you were reading. `j` and `k` no longer land on a closed card that is gone from the screen.
- When a message fails while another one waits in the field, Simul says why. A waiting command that you change into one that omp refuses stops, and the card says why.
- A working Claude Code or Codex agent shows only **interrupt and send**; the other ways need omp and never worked there.
- Cards with more than eight subagents count all of them and keep the failed ones in view. Agents in closed windows that need you show first, and each lane counts those that it does not show. Subagent, job and agent counts agree in the card, the window title and the Agents tab. Restart the omp session to get all of this.
- A slow inbox image no longer moves you out of the field you type in, and it goes with your next send. When Simul cannot take an image from the inbox, it says why.
- Two quick Undos on a swipe deck take back two cards.
- With omp 19.8.11 and later, the card shows a command that waits for input again, with its prompt and **Answer in its pane**.
- The new-agent form takes no more text after Send, so nothing that you type then is lost.
- Closing an agent no longer warns about a draft that is only omp's own suggestion.
- The card of a new agent with a picked model says "omp" while it starts, not the model setting.
- **Update** works again for a copy that you installed from a pinned version.
- **Submit** on an ask's card no longer removes ticks that you set in the pane on options that the card does not show. Form cards show up to 20 options for each field and say how many more are in the pane, and ticks in a folded field show on the right options.
- The session explorer says that a session "spanned" a time, not that it "ran" for it.
- Spheres: After a failed push, and beside **Retry** and changes outside Kit, **Remote and history** opens the Git sheet. **Undo** of **Stop using** also works after the source has updated.
- Spheres: **New bundle** writes a path that another Mac can read. Kit says how to rename an item when only the letter case changes.
- Spheres: Files that lsp, debug, image generation and speech name by a relative path count as touches. A folder move keeps the project's placement.
- Spheres: A closed Spheres page no longer scans Kit in the background. **Edit spheres** follows a suggestion that you dismiss in another page.

## Changes in 0.484.0

- A slow or stalled ovnfs no longer freezes the window while Simul refreshes or draws, also when an agent works in one of its checkouts. Cards there keep their last project and sphere until ovnfs answers. An action that you start in a checkout, and the pattern page of **Edit spheres**, can still wait.
- Closing an agent in a closed window no longer stops a turn that began after Simul last looked: the agent stays, and Simul says why. Closing an agent that waits for you in the middle of its turn asks first.
- Return sends a message that waits for your choice only from the sheet that asks about it.
- An agent in a closed window that does not answer stays in its lane and shows "no answer". Its session is no longer listed as closed.
- A waiting card says when a subagent failed, and does not count it as done.
- A compaction sheet that stays open follows the cache and the model, and a press that sent nothing says why. Before, Return could restore the full context at the full price. A pick from an earlier session no longer shows for the next send.
- A card with no reply field shows the messages that omp did not take, with **Copy** and **×**. When the agent's pane closes, a notice names the newest one. The close sheet counts waiting messages.
- Choosing another crew member with a key or a link while you type ends the open field, so later letters no longer act as shortcuts. Text that you typed and did not send is named in a notice when its agent's pane closes.
- When you close an agent with `x`, a notice names the text and messages that were not sent; before, they were deleted with no word. Under the folder move sheet, no key reaches the new-agent form. The sheet that closes a crew counts the waiting messages of each agent.
- Text that you typed for a console, or a password, never shows in a notice or in a row above the field, and after an undo it answers only that console, never the agent. **Compact context** no longer uses such text as the focus of a summary.
- The send arrow moves only for your own text. When a quick reply goes first, its button or a mark shows it, and Send says why it waits.
- **Edit this message**, the rewind page and the card's rewind count only the file edits that were made, not messages to agents, and the warning about file edits no longer disappears in a long turn.
- **Show in Files pane** is no longer in a parked agent's menu, and **Open in git block** no longer unparks it.
- A message that a stopped turn had not read no longer counts as started: it reads as not taken until the agent's next turn. A message sent after the stop starts a turn, as before. Restart the omp session to get this.
- One to-do and a crew whose workers all close read in the singular.
- A parked card that you read stays read.
- On the phone, **Open pane** and **Answer in its pane** now show the agent's pane, also without a copy of Simul on the iPhone. The Mac's window goes to the pane too.
- With Focus on and a remote or marker rule, the roster no longer reads every past folder at each list change. A changed remote can take about 30 seconds to show.
- Spheres: A sphere set to **Folders** counts only folders toward its 64, not files or hidden folders.
- Spheres: In Kit, "Applied, not committed" goes away once **Commit outside changes** has taken the files, and it no longer hides Commit, Push and Git. A few counts and texts in Kit and **Edit spheres** are correct.
- Spheres: "Not read in 30 days" now shows when omp holds a long session history.

## Changes in 0.483.0

- A message that Simul holds for the end of a turn or for the cold cache says "Not sent: Simul reloaded while it waited" after a reload. The text stays, as before.
- A quick reply that may have arrived no longer marks a text that you did not send.
- While **Compact context** is open, keys no longer act on the cards behind it. A question that you fold with **Hide** takes no answer keys: Tab, Space or Return shows it first.
- Text that you type right after a reply stays in the field without the words that went; before, the next Send sent those again. A quick reply leaves your own draft whole, also when the draft begins with the same words.
- A new text that you type while an edited message is resent stays whole, and the same words typed again after a send no longer leave the field when Simul reloads. A command that waits behind another one says after a reload that it did not go.
- After `/clear` or `/new`, no empty finished card stays in **Needs you**. The line that sums up a turn counts every subagent that one task call starts.
- **Keys** marks the dialog keys that work after you close it, and the bottom line shows no hints over the folder move sheet. A notice that is cut short shows in full when you point at it. The last tour step no longer says "Hints off" when key hints are on **Learning**.
- A message with a picture no longer shows an empty strip of dots below it. On a phone, sheets sit at the bottom of the screen. **Answer in its pane** on a card is a button that opens the pane.
- Simul reads a kata project's name and Git remotes as omp does in more spellings, and gives no name when it is unsure.
- `simul explain` names the placement entry that matched.
- Spheres: An omp session no longer waits for the ovnfs folder when it works outside every checkout. Restart omp sessions to get this.
- Spheres: Kit's **Recent changes** names a change or an Undo that stopped part way, on every page, and offers **Recover**. Before, it blocked every Undo without a way out.
- Spheres: A second host can link its Kit when a parent folder is a link, for example with Stow. The Kit guide says how another Mac takes over a Kit.
- Spheres: Kit says "omp cannot run" when a script stands in for omp, and says in words what is wrong with the spheres file.
- Spheres: A sphere based on another one now also says so when a deny of that sphere cannot be read.
- Spheres: A sphere's `settings` can no longer set SearXNG credentials, the consent for omp's own reports, Spotlight or the compaction orders, as the reference says.
- Spheres: When another process holds the spheres file history, Simul names that lock and its holder, and `simul edit` exits with code 3.

## Changes in 0.482.0

- A project folder on a slow network drive no longer freezes the Agents list through its Run commands.
- A message taken back to the field keeps its "may have arrived" warning, so the next send asks first; the warning also stays through a command, an edit that you cancel, and a reload. A quick reply goes beside such a text with no question, and the text keeps its own warning.
- An image, a long paste or a quote that you add while a step runs before your message stays with the message; the old text no longer goes without it.
- A waiting message or quick reply that another one replaces says that it was not sent, and so does one that a step you pick replaces. A send on the cold cache that you stop no longer marks the field "not confirmed" later.
- A failed row no longer hides **Edit this message** or **Rewind**. **Back to the field** waits while another send of that field is on its way, and **Back to the options** keeps a reply that is still on its way or that was in the field, also after you changed it.
- A new agent that ends before it takes its first message, or that Tern cannot reach, gives the message back on the clipboard, and a toast says so. Before, the text was lost.
- Links and pictures in an answer work when the project folder has a space, a parenthesis or a quote in its name. An answer with a very long run of link marks no longer makes the view slow.
- Text typed for a closed console no longer joins a message that you edit; it waits in a row above the field.
- A test run in the background no longer shows as passed before it ends or when it fails. Restart the omp session to get this.
- Without the classifier, Simul no longer reads words such as "should improve" as a question, and it sees a final question in bold or after a long code block.
- **Move folder** is off while another folder move is open, and says which one. Before, the button did nothing. A session whose folder moved says where to open it.
- **Land** from a worker's tab shows the lead when the lead's cold cache asks first.
- When you start an agent in a project that the shown spheres hide, a notice says that it started.
- A layer's button that writes a message says that it runs, and says so if it gave no message.
- Spheres: A deny, allow or other list of the wrong type in the spheres file is now reported, and an edit no longer writes over it. A list whose `restricted` is not true or false is reported too; it counts as open.
- Spheres: For a classic age key, Kit gives advice that keeps your stored secrets readable; the guide has the steps. After an update, a waiting source update returns at the next automatic check.
- Spheres: In Kit, a draft that you set aside says that it holds the table. A source's button beside picks says to clear them. The sheet of a refused Undo closes beside a draft that you set aside.
- The removal steps name the Spheres plugin.
- What you dismiss just after a window opens again stays dismissed.
- The docs say what Simul does now for the rewind files, resumed cards, queued messages, layer providers in a folder move and the Undo steps of **Edit spheres**.

## Changes in 0.481.1

- Simul no longer waits for the ovnfs folder when no agent works in it. Before, a slow ovnfs could freeze the window.

## Changes in 0.481.0

- When a window closes and opens again, its agents keep their dismissal, snooze, unread turn and age. A dismissed card for a prompt that omp refused stays dismissed after a reload.
- A queued message, a held command or unsent form answers no longer disappear because one update misses the agent. When a held message cannot go because its agent was parked or exited, the text stays and the card says why.
- A message that waits for a turn to stop or end no longer sends text that you did not press Send for, and it goes after a quick action that is still on its way. A question's field no longer deletes the reply that you typed: it waits above the field. While you edit a message, you can answer a question on the same card, and both texts stay.
- A message that waits on the cold cache and cannot go says why, and a send to another agent with a cold cache no longer cancels it. When an agent with a held message closes, a notice names the message. A draft that follows its agent keeps the warning of both texts.
- A long value in a form's field no longer covers **Submit**.
- A long password that you paste into a form no longer goes to a file in the temporary folder. Before, a password of more than 1,000 characters or 10 lines did, and Simul did not delete it.
- On the phone, hold an agent's card and choose **Open pane** to go to its pane on the phone. **Answer in its pane** now goes there too; before, it did nothing. Update Simul on the iPhone to get this.
- On the phone, **Add** for a command, a run's terminal and a file preview say that they open on the Mac.
- On a busy Mac, a tap on a card no longer makes Simul miss your next jump to an agent.
- Opening a finished subagent in the Agent Hub no longer shows it as running, and a woken subagent shows again. Restart the omp session to get this.
- **Join parent's crew** says when the parent is closed, and changes nothing.
- A message for a resumed session that waited more than ten minutes goes to the clipboard, not into the composer. omp's suggestion no longer joins your text when a queued message comes back.
- An unsaved quick action edit stays after an update that adds settings.
- A folder move that cannot start says why in words, for example that the folder for it does not exist. Before, it could show a code such as `no_parent`.
- A cold agent that waits for your answer no longer offers a compaction "before your next message" that an answer did not run.
- In an omp question, the key cursor also shows on **Other…** and on text fields. **Worktree** in the new-agent form says when omp can make one.
- When you answer a question with the keys, the card scrolls with the cursor. The cursor also stays on its row after you pick an option in a form. Before, it could leave the visible part of the card or go back to the first row.
- In Projects, when you close an agent, the cursor goes to the nearest line. Before, it went to the first line of the view, so a second `x` could close another agent. **Dismiss all that need you** on a project leaves out a crew lead that works while its worker needs you, and shows no error for it.
- A reminder in a resumed session no longer shows a question of the session before it.
- The time of a working stretch counts calls that run together once.
- An update lock left by a crash no longer blocks later updates when another process has its number.
- Spheres: A session in an ovnfs checkout is now in the spheres of the folder you opened the checkout on, with its bundles and denies. Restart omp sessions in checkouts to get this.
- Spheres: Undo after a reload no longer writes permanent exceptions into spheres that are based on the changed sphere. Exceptions that an earlier version wrote stay: they look the same as your own choices, so check the spheres that you based on another one. A sphere based on another one can turn an inherited Deny or Allow back on.
- Spheres: Kit sources list, update and remove on a second host, or after Kit's state folder is lost. A source change whose reply was lost no longer blocks that source for a day. An update that waited in the older version shows again after the next check (**Check now** does it at once).
- Spheres: In Kit, **Move to secrets** and **Open line** act on the server and line of the secret you chose, also when two servers use the same field name.
- Spheres: Spheres without Simul keeps a chosen sphere after a rename, and shows all spheres when you turn off the last choice.
- Spheres: In Kit, Undo of **Move to secrets**, and of one Allow for several folders, works after a folder move. Undo of a move to another disk no longer stops at a folder that the move made.
- Spheres: In Kit, **Finish** works after a second interruption while Kit writes a file. An interrupted Replace from the Shelf offers **Put back**, and **Keep** puts the replaced server in the Trash. Recovery removes or names the hidden copies that a move across disks can leave.
- Spheres: A broken sphere link shows its cause in words in Settings. In Kit, an empty secret form says what it needs, and **Add this host** is now **Add a host**.
- When Tern stops a slow step of Simul, the log now names that step.

## Changes in 0.480.0

- A reply draft follows its agent when a restart or a folder move gives it a new pane. A message that you type before you resume a session stays in the form until the session opens, and answers on a form card stay after Simul reloads. Simul does not keep a password with them.
- A form that an agent asks from an `eval` cell can still be answered from the card after omp moves that cell to the background. Restart the omp session to get this.
- A failed read no longer drops the remembered projects of past sessions. A write that stops half way, as on a full disk, no longer loses a message that waits for a resumed session, or which panes Simul keeps awake.
- A message that goes by itself no longer closes the field that you type in for another agent. A held message waits for your choice when the prompt cache is cold, and a cancelled one no longer goes later.
- A key that you hold down, such as `x`, `d` or `s`, no longer runs down the cards: it acts on two at most. Your own quick presses all act, as before. Keys no longer act on the agents behind an omp screen.
- A `/btw` question with an emoticon is confirmed as sent. The image inbox also offers images on systems with GNU `stat`.
- A reply that Tern holds for a pane that is not ready stays queued until Tern types it, and gives the text back if it fails. This is for agents without receipts, such as Claude Code and Codex.
- A click on a provider's line runs that line's own action, not the action of a line with the same key from another list.
- The Git layer shows changed files with names such as `Überblick.md` as written, and opens them. The Hindsight layer finds memories for a folder whose name has upper-case letters beyond ASCII.
- The omp usage layer shows the figures of your omp profile or XDG data folder. Forge counts show for an origin written in a short form through Git's `insteadOf`, and the Git tooltip no longer says "0 to push".
- Settings and confirmation sheets no longer cut the row of controls below them in half while key hints show.
- When the shown spheres hide every agent, Simul says so. Before, it said "No agents running".
- **Show the tour** works from Arena, Kit and a project page, and its last step no longer points at an empty line.
- **Keys** marks the keys that work now: Tern's shortcuts, `f`, a project page's keys and those of **Edit spheres**. Key hints for a question show only the keys that act there, and `j`, `n`, `h` and `l` do nothing where a question has no options or no other question.
- A new, resumed or forked omp session no longer shows as a rewind with an Undo to the old session.
- With all windows shown, an agent whose message nobody takes moves to **Needs you**.
- A notice in the bottom line keeps its words while key hints show. Before, a refused action could show nothing.
- **Kit** in the bottom row works while Settings or Keys is open, and the Settings tabs show no number while you type in a field. **Return key** in Settings says what **Auto** does, and **Ask marks** and **Auto-dismiss reports** say that they need a classifier model while it is off.
- **Your call on the rest** shows only while an open question takes it. Projects sorted by **Name** follow the titles that the cards show.
- A crew card's header dots fill rows of four, so a big crew leaves room for its title. With more than 12 workers, the header shows one mark per state with its count.
- An open card stays in place when a card that you replied to comes back above it.
- **Show in Files pane** no longer shows for an agent of another window, where it always failed. A cold card's context tip shows the price again, and refusals of a waiting command and of a restart name a next step that exists.
- Spheres: **Edit spheres** no longer drops a typed folder, name or list item when an auto-add change opens its preview, and text that you type while it saves and closes stays in the sheet. A remove button removes the entry it names, even if the file changed after it was drawn.
- Spheres: In Kit, a sheet that appears while you have a hint or panel open responds to its buttons, and controls that cannot act while Kit saves look off. Kit no longer offers Undo for a change that a recovery already took back.
- Spheres: In Kit, a note that asks you to finish something first names the draft or the picks, a sheet that you must choose from no longer hints `esc`, and the phone no longer says "elsewhere" for a scan notice.
- Spheres: A new project that needs a sphere says where to install Spheres, an empty projects folder says what to enter, and the folder move sheet names Spheres when Spheres runs it.
- Spheres: A folder move finishes when a linked worktree was removed during it, and no longer stops your agents or stays open because of an unfinished `omp mv` from earlier; it names the file to look at. A key written twice in the spheres file stops the move before the folder moves.
- Spheres: The folder move preview lists Git alternates, separate Git folders and locked absent worktrees that you must fix yourself. Bundles, logos and links that use an alias or another letter case follow a folder move. Simul refuses a second move over an unfinished one and gives the command that finishes it.
- `simul doctor` gives omp a terminal on Linux, and says so when it cannot.
- Spheres: An item that you dismissed in Kit no longer comes back after a lost save.

## Changes in 0.479.0

- A message to an agent that Tern hibernated now wakes it and arrives, also a worker's report to a sleeping lead. Restart the sender's omp session to get this.
- Simul no longer sends a reply, or stops a turn, while omp shows a subagent, a side question or a tangent, or takes dictation. The card says what to do in the pane.
- A slash command from a card no longer erases your unsent draft in omp. Taking back a queued follow-up removes it from omp's field, and a follow-up uses your omp follow-up key.
- A delivered message with an emoticon or a trailing non-breaking space no longer shows as unconfirmed.
- **Land** sends its request to a lead that works when its turn ends. A tap or typing in a worker's field no longer cancels the lead's waiting send, and a reply opened with a key stays with its crew member when another member needs you.
- A quick action edit is kept when another window moves or changes the list.
- `/clear` in omp takes the finished card out of **Needs you**.
- The rewind shows another agent's message with that agent's name, does not count it as yours, and does not put it in omp's composer.
- A message to an agent that you dismissed or snoozed no longer puts the waiting sender in **Needs you**. Snooze on a parked card with no tab stays a snooze, and a dismissed parked card no longer returns when a refresh is slow.
- In a window with many agents, every card gets its context meter, and a hibernated agent keeps it. A Claude or Codex pane no longer shows the version or the restart offer of an omp that ran there before.
- **Copy response** and **Copy turn** no longer copy the message of an earlier turn. With two Simul blocks open, each open card keeps its own subagent rows.
- The guards that stop an agent from typing into another pane read here-documents as bash does, and such text no longer shows as a handoff. Restart the omp session to get this.
- An automatic update waits while you have unsent answers on a card form, or unsaved input in **Edit spheres**. A linked folder that once could not check for updates is checked again each day.
- A reply with very deep nested blocks, or a very long run of spaces, no longer stalls a card, and a long run of spaces in layer text no longer stalls Simul.
- File links open correctly when the agent's folder name contains `#`, `?` or `%`. Code in quoted, list and long fences no longer gets your full folder path written into it.
- A Forgejo or Gitea error no longer clears a project's pull request and issue counts.
- A FIFO or an oversized file in place of a Git link file no longer stops the project list, a repository's origin URL or a worktree folder name can no longer add false rows to the project page, and a crafted SVG logo can no longer stall the logo check.
- With Git before 2.45, Simul no longer runs a command that a partial clone's own settings name.
- Simul's window does less work in each refresh when many agents run.
- Moving a folder no longer fails when Simul knows many projects and the Mac is busy.
- The docs show how to remove the omp feed and other setup when you remove Simul, and the SketchyBar steps work on a new config.
- Spheres: An isolated task in an `ovnfs` checkout follows its parent's restrictions, and what it reads no longer narrows the parent session.
- Spheres: In an ACP host such as Zed, a session of another folder gets its tool denies and the check of its selected model, and each session says which restrictions stay open.
- Spheres: In Kit, **Other list…** no longer takes an item off a list that already holds it, **Lift for every sphere** shows its draft right after a deny, and a later deny in another place no longer blocks Undo of the older one.
- Spheres: Editing a field and undoing it keep the file's byte order mark, tags and access list. A spheres file with a byte order mark no longer stops **New sphere** or setup on another host.

## Changes in 0.478.0

- A failed read of Simul's saved state no longer drops snoozes, dismissals, your commands, settings or hints, and a change made just after another window's save no longer undoes that save.
- A run goes on, and does not start twice, when Tern's session daemon does not answer for minutes.
- Agents in **Needs you** stay there when Tern's session daemon does not answer for some minutes. A new agent in a pane no longer starts with the previous agent's finished badge, age, dismissal or snooze, and a turn that ended while Simul was closed shows its question or failure and its real age.
- An agent that another agent started keeps its card while Tern hibernates it.
- A relaunch of Tern keeps your runs and the **Previous agent** history.
- Text typed into a form field stays when you submit, move to another field or choose from a menu. Unsent form answers no longer carry over to the agent's next question, and a form that could not be sent keeps them for another try.
- You can submit a form with a password from the card. An erased **Other** answer shows the choice that will be sent.
- An image in a form field or note now reaches the agent, and a send waits for a pasted image to finish saving. A refused command gives back its pasted text and images, and you can take back a queued reply with an image, with spaces or tabs at its end, or when the pane's field is empty.
- A command or **interrupt and send** text that Simul holds stays with its omp session after `/new`, and goes as soon as omp ends its turn, also in `/loop`. Known limits names the two cases that are left. A queued reply that `/new` or `/resume` drops now fails on its card with its text; before, it vanished.
- If a reply field closes while you type, the next keys no longer act on cards. A tap or key meant for one question no longer answers the question that replaced it.
- A queued message to an agent shows its true state after Simul reloads. A late **Edit & resend**, resume, stop or answer no longer runs after Simul gave up on it.
- A new agent that fails to open after you close its form puts your message on the clipboard, and a reload during a start no longer lets the form start a second agent.
- Cutting or copying a pasted-text or image token puts the text or the `@` mention on the clipboard.
- Closing a parked agent no longer stops it if it started to work after you asked.
- Agents in a second open window, in the quick terminal and in windows past the ninth keep their live feed, cache facts and transcript details. An agent that still runs in another or a closed window no longer shows as a past session.
- A to-do list that you change with `/todo`, or that code changes, shows on the card. `/clear` empties the agent's card and its needs-you reason. Running subagents stay on the card after a tree move or a fork. Restart the omp session to get this.
- A session open in two panes keeps a live card after the newer omp exits. If you switch the model back, the card shows the warm prompt cache again.
- A card that cannot read a question says **Answer in its pane** after six seconds, and a waiting agent's card shows at once when you close or bring back its tab.
- After you dismiss or snooze a card, the next one shows at once.
- A Git, omp or layer program that hangs no longer stops the layers, project checks and version checks: Simul ends it at its time limit. Simul's window does less work each time that it saves its state.
- A `git` that cannot run no longer removes project cards or clears pull request and issue counts.
- Removing one leftover Git checkout no longer deletes the records of other checkouts whose folders are missing. A new file that Git's settings hide counts as an uncommitted change, so the removal stops.
- **Run** no longer contacts a public host that a project's `mkdocs.yml` or `zensical.toml` names; it starts the command instead.
- A spawn that stops early keeps its first prompt and says that the pane may exist, resuming by a short session ID finds open sessions correctly, and a worker hears when its report could not be sent.
- `simul doctor` says when omp itself does not run, and shows omp's error. A clipboard image that cannot be saved is no longer reported as "no image".
- A Hindsight URL with a user and password works without its password on command lines, in errors or in draft prompts. The privacy page lists where Simul keeps message text and local paths, and when each goes away.
- Spheres: Saving the spheres file in your editor while Simul writes it, or during a folder move, no longer loses your save or stops the move. Simul no longer rewrites a spheres file that holds a key twice; it names the key so that you can remove one.
- Spheres: On macOS, a sphere folder typed in another letter case now matches its projects, as it does in omp. A sphere that you chose in the eye menu stays chosen when you rename it, and each side of a crew that spheres split counts its own agents that need you.
- Spheres: Kit secrets now use post-quantum age keys only, and need age 1.3 and sops 3.12 or later. Kit shows why the secret status failed.
- Spheres: In Kit, the Faults review lists each fault that its count includes when the Shelf is hidden, and a config file that is not a regular file no longer blocks a check.

## Changes in 0.477.0

- Before Simul sends a reply, or a reply or command that waited for a turn to end, it now checks that the pane still has the omp session that the card showed. After `/new` or `/resume`, the text stays in the field and the card says why. In rare cases, a command that waits can still go to the new session if you change it just as the turn ends.
- A waiting command that you edit into a shell or Python command now waits for your send.
- A queued message that you take back during a reload returns to the field.
- A quick command that cannot run beside your typed text now says why, and so does a second role or effort pick during a change.
- A turn that failed while Simul did not see it end now shows as **Failed**, not **Finished**.
- A dismiss or snooze that arrives late no longer hides a newer turn, question or request. A dismissed or snoozed card returns to **Needs you** after a new turn, also when Simul did not see the agent work.
- Dismiss and snooze work on a parked card whose pane just returned to a tab.
- A lead with a question keeps its workers when you dismiss or snooze it, and a lead that you resume in another pane no longer looks as if it never took its worker's report.
- A closed crew card shows **Waits on** only when a member really waits for that worker.
- A failed or cancelled subagent now shows a cross or a minus, not a check mark.
- Simul draws much faster with many agents, so keys, clicks and typing respond sooner.
- **Find** stays quick when one folder has thousands of closed sessions.
- A Tern that does not answer delays your prompt by at most 1.5 seconds when workers are still open.
- Spheres: a sphere's restrictions now apply when an agent edits a file there, in every omp edit mode.
- Spheres: Undo of a moved sphere after a reload no longer moves a newer deny or other setting to a different sphere.
- Spheres: **Edit spheres** no longer drops a typed auto-add or list item through **View in Kit**. After you close **Allow again?**, it no longer asks about the same values again, and the other values that you typed still apply.
- Spheres: In Kit, saving a field no longer discards a draft that you set aside. A press made during a change follows an item that moves to another bundle, and a Dismiss or Keep in Learned keeps its Undo.
- Spheres: Kit no longer says **Not read in 30 days** for a skill that agents read with a line range or `:raw`, or by its file path, and no longer says that Git ignores a rule or command whose omp provider you switched off.
- Spheres: An open Kit page reports a new file that it cannot read without a manual refresh, and **Check failed** goes away once a later check succeeds.
- Spheres: A source update that waits for review keeps a skill that you added with **Move to Kit** after the check, and Kit no longer offers an update that the source has withdrawn. A warning from an earlier check goes away after a good check, **Skip** or an applied update.
- Spheres: Checking a Kit source no longer deletes an earlier version that holds your edits. The source's details name its folder. An Undo that stops before it starts no longer makes the next check delete the installed source.
- Spheres: Committing a large file in the Kit folder now stores its content.
- Spheres: After you change the Kit folder's remote, Kit shows the commits to push again.
- Simul no longer runs programs that a repository's own Git settings name when it lists projects, reads Git facts or removes a worktree.
- A first update that is interrupted no longer blocks later updates.
- `simul focus mode` rejects an unknown option instead of saving it as the Focus mode, and `omp/install.sh` rejects unknown arguments and changes nothing.

## Changes in 0.476.13

- The project scan notices changes again in a bare repository with worktrees. Since 0.476.8, it could keep old facts about one.
- When you move or replace the main folder of a checkout that keeps its Git folder elsewhere, **Edit spheres** follows it.
- The scan asks Git less often about such checkouts, and a Git command that fails no longer hides a repository's other checkouts.

## Changes in 0.476.12

- On the phone, dark gaps no longer show beside a header while you touch and hold it. On an open card, the header's background stays in place and only its contents shrink. A project card shrinks as a whole, as a closed agent card does.

## Changes in 0.476.11

- On the phone and in the browser, a picture in an agent's message now loads. Before, its line could pulse without end when the message named no other file.

## Changes in 0.476.10

- When Simul cannot save your layer choices, for example on a full disk, it tries again later. That later try no longer replaces a newer choice from another Simul pane. If the first save after an update failed, your next choice is no longer missing when you open Simul again.

## Changes in 0.476.9

- The Hindsight layer reads omp's `.env` files as omp does when a file starts with a byte order mark or holds a quoted value over several lines.
- **Fix lost tags** and **Merge** name the `.env` file that holds the Hindsight token, so the new agent finds it in every project.

## Changes in 0.476.8

- **Edit spheres** and the Spheres pages show the folder of a checkout made with `ovnfs`, and of a submodule, in place of its internal Git folder.

## Changes in 0.476.7

- The Hindsight layer reads `HINDSIGHT_API_TOKEN` and its other settings from the `.env` files that omp loads, such as `~/.omp/agent/.env`. Before, Hindsight refused the layer with error 401 when the token was only there.

## Changes in 0.476.6

- **Edit spheres** and the Spheres pages show your last known projects at once, also after Simul starts again, and update them when the scan ends.
- The first project scan after a pause of an hour or more is much faster, and it no longer leaves out projects at first.

## Changes in 0.476.5

- When you share an omp session with `/collab`, a guest's message now shows on the agent's card as the current prompt, with the guest's name. Before, the card kept your older prompt over the new reply. Restart the omp session to get this.
- Simul no longer undoes a compaction when a guest wrote after it. The undo would have dropped the guest's message.

## Changes in 0.476.4

- While an open card loads its whole message, a long link or a wide table near the start no longer hides the words after it. Since 0.476.1, the card could leave them out until the message loaded, or for as long as Simul could not read it.
- An address that is cut short is no longer a link to a wrong page.

## Changes in 0.476.3

- Simul keeps your layer choices when you close its tab and open Simul again: the layers that are on, their order, facts, card shapes and options, **Group by** and the sorts. Before, a new Simul started without them. With two Simul panes, a new one starts like the pane where you last changed a choice.

## Changes in 0.476.2

- **Edit spheres** no longer shows **0 projects** on a sphere while it still reads your projects. The count shows **…** until Simul knows it.

## Changes in 0.476.1

- An open card shows its text in its full style at once. Since 0.456.1, the start of a message was one plain paragraph until the whole message loaded, and then it changed to headings, lists and code.

## Changes in 0.476.0

- The built-in quick actions are fewer: **recap**, **hand off** and **test** are gone. **Compact context…** in the card's menu still offers a handoff.
- **agree** replaces **decide**. It tells the agent to follow its own recommendations, and to choose where it gave none. It shows when the agent offers more, asks an open question or asks several things.
- **unblock** shows only when the agent is stuck, not after a failed turn.
- A list you already saved stays as it is. **Restore defaults** in **Settings › Replies** gives you the new one, and **Undo** brings yours back.

## Changes in 0.475.1

- When you send a failed reply again and it waits for the turn to stop or end, the reply field no longer shows the old error. **×** cancels the send at once, as before.
- A double tap on a mark no longer dismisses the next message too.
- **Waking the agent** shows its words also when omp offers a guess.
- On a phone on its side with the keyboard up, the card's edge no longer cuts off the top of the bubble.
- A card that Tern stopped drawing offers the undo of a rewind again.

## Changes in 0.475.0

- A card no longer moves when the state of a send changes. The lines between the quick replies and the reply field are gone: the send arrow shows your text on its way, and a small mark in the field shows the rest, such as a wake or a send that did not go through.
- A red or amber mark gives its reason in a bubble at the end of the card's text. Tap the mark to close the bubble: **×** comes back, and your text stays.
- After a rewind from the card, an undo button in the reply field takes the place of **Rewound from the card**.
- While Simul prepares the context before your message, the quick replies stay in place and do nothing.

## Changes in 0.474.1

- One agent's text can no longer keep all cards from working. When Tern stops Simul in the middle of an agent's text, that agent's card shows its title without the text for a minute, or for 15 minutes if it happens again. The text comes back sooner when the agent's state changes.
- Simul does less work while an agent streams a long reply.

## Changes in 0.474.0

- When omp asks you to approve a tool call, the agent's card shows the call and its choices. You can answer from the card: Approve, Deny, Show all and the session choices, with the mouse or with the number keys. An answer goes only to the call that the card showed: a call that just appeared takes no answer for half a second, and a card that cannot show all the text that omp shows offers no Approve.


## Changes in 0.473.6

- Simul no longer stops when a working agent streams a very long reply. Before, cards in **Needs you** did not close, load or send a message, and a new agent did not start, for up to 5 minutes at a time.

## Changes in 0.473.5

- Simul's description in Tern's plugin settings now says what Simul does for you: it brings you one coding agent at a time, the most urgent first. Nothing else changes in the app.

## Changes in 0.473.4

- **Quote into reply** no longer adds to a reply that waits to be sent after **Interrupt and send**, or to a command that waits for the turn to end. Before, the quote went out with it. Simul now says why it did not quote.
- In Tern's review and Git blocks, the agent names update when you go back to a tab where you focus another pane beside the review.

## Changes in 0.473.3

- A role or level change stops when you open another session in the agent's pane, also between two steps of the change. No key goes to the other session.
- A reply that you send while an agent wakes for a role or level change stays in the reply field. Before, it could run on the old model.
- When a woken agent does not report to Simul, the card says to change the role or level in its pane.

## Changes in 0.473.2

- A card shows and answers omp's selector also when the agent has many subagents. With about 40 or more, the card still said **Answer in its pane**.
- A selector that Simul can read only in part is no longer shown with options missing.
- An option's text no longer starts with omp's radio or checkbox symbol, and a checked box shows as selected. An option that omp disabled is left out.

## Changes in 0.473.1

- In Kit, **Installation help** opens the steps to install Spheres. Before, the page did not exist.
- In Tern's review and Git blocks, a closed agent's name leaves the changed files at once.

## Changes in 0.473.0

- **Tern's review and Git blocks now say which agent changed a file.** Each changed file carries the short name of the open omp agent whose newest change of it is not committed yet, with `+1` or more when others changed it too. This needs Tern 1.0.3.
- Right-click a changed file and choose **Show the agent that changed this** to go to that agent.
- Pick lines in a review and choose **Quote into the agent’s reply** to put them into that agent's reply field, with the file and line numbers. A review that covers its tab moves to a tab of its own, so it stays open.
- **Quote selection into reply** is now **Quote into reply**. In a review, it quotes the picked lines, or the line the cursor is on.
- A quote now arrives when Simul was not open yet. Before, Simul opened and the reply field stayed empty.
- When an agent cannot take a quote, Simul now says why, for example that you must answer its question first.

## Changes in 0.472.0

- The card menu of a hibernated agent has **Effort** and **Switch to** again. A pick wakes the agent, then changes the thinking level or the role. The card shows **Waking the agent** during the wait, and says why when it does not work.
- **Compact context…** shows the size of the context and the costs for a hibernated agent too. Simul keeps what an agent ran on when Tern hibernates it. For an agent that was hibernated before this version, the menu has no **Now** and the sheet has no size until the agent wakes once.
- A card shows what a new omp reports within a few seconds after the agent wakes or restarts. Before, it could take up to a minute.

## Changes in 0.471.6

- Cards show and answer omp's selectors again with omp 19.8: the approval of a settings change, and an extension's question or Yes and No. omp 19.8 draws them in a new way, and the card said **Answer in its pane**.

## Changes in 0.471.5

- In Kit, an item that lost its name to another item now says **Name taken by** and that item's bundle, for example "Name taken by review". The shorter text leaves room for the item's own bundle on the phone.

## Changes in 0.471.4

- A slash command works again for an awake omp with Simul's extension when Simul cannot run Tern's command-line tool; it can take about ten seconds. Since 0.470.2, Simul refused it when the agent had been idle for about a minute.

## Changes in 0.471.3

- Nothing changes in the app. Simul and Spheres are now developed in the public repository, so each change shows there when it lands, and pull requests can be merged. `CONTRIBUTING.md` says how to send one.

## Changes in 0.471.2

- In Kit, `x` and `o` do nothing while items are selected. Before, they changed the item under the cursor, also when you had not selected it.
- Kit moves or deletes at most 24 items together. With more selected, **Move** and **Delete** are off and the bar says so.
- When Kit refuses a change to the selected items, closing the message keeps your selection.
- A fault that you dismiss just after you rename its item no longer comes back. **Dismiss** and **Keep** show again as soon as Kit has read the renamed file.
- With the phone on its side, the × of **Faults** and **New learned skills** is at the right edge.

## Changes in 0.471.1

- Spheres: In Kit, text that is not saved stays with an item also when another window or the command line moves it to another bundle.

## Changes in 0.471.0

- **A restart now tells you what it stops.** The restart sheet names the background jobs and subagents that still run in each agent. An idle agent with running work opens this sheet first. Before, `r` and **Restart on omp** restarted it at once.
- Simul leaves an agent alone when its background work changes after you confirm.
- The palette's **Restart idle agents that run an older omp** skips agents with running background work and says so.

## Changes in 0.470.2

- Logos keep their own look in the dark and the light theme. Since 0.466.1, a logo with a clear background, such as a red letter or a grey drawing, could get a light tile and paler colours in the dark theme. Now only a logo that would nearly disappear gets a light or dark ground.
- Spheres: The start budget sheet closes when a new measurement brings its sphere under the budget.
- Spheres: In a narrow pane, the number on the budget button is the number of items that its sheet lists. Without such items, the button has no number and its sheet shows the cost and the budget.

## Changes in 0.470.1

- Spheres: In Kit, a click from one field of an item to the next, **Add field** and **Add a regex** put the caret in the new field. Before, no field had it, and the next keys ran as shortcuts, such as `Backspace` for **Delete**.
- Spheres: The details of an item no longer go blank for a moment after you rename it.
- Spheres: Text that is not saved, and the open details, now go along when you move an item to another bundle.
- Spheres: A press such as **Move to…** while Kit renames the same item is no longer lost.

## Changes in 0.470.0

- On the phone, each item in **Faults** takes one row, with its reason and its bundle under the name. The row has the fix (**Turn on**, **Rename**, **Fix** or **Open line**) and, where you can leave the fault as it is, **Dismiss**. Hold the row for the other actions, such as **Not a secret**, **Move to…** and **Delete**.
- To handle several faults together on the phone, tap **Select**, then tap the rows. The bar at the bottom has **Move…**, **Dismiss** and **Delete**. On the Mac, the bar for picked faults has **Dismiss** too. One **Undo** brings all of them back.
- In **New learned skills** on the phone, **Keep** shows again when another host manages the Kit, and the count in the bar fits beside the buttons on smaller phones.

## Changes in 0.469.1

- A tap on the number or size beside an attached image opens the image, as a tap on its thumbnail does. On the phone, a drag that starts there now closes the keyboard; start it between the tiles to keep the keyboard open.
- When no Focus is on, the note in the view menu is shorter: **No Focus is on, so every agent shows.**

## Changes in 0.469.0

- Card headers no longer show a pause icon and `asleep` for an agent that Tern hibernated. You can use its card as usual.
- A slash command, a quick action that runs one, **Compact context…** and **Edit & resend** now wake a hibernated agent first. Before, a slash command failed with "Choose Wake pane in Tern first", and the other controls were hidden. A plain reply and the rewind already woke it.
- While omp starts, the card shows **Waking the agent** above the reply field. When the agent does not wake, your text stays in the field, with the reason above it.
- The size of the context is not known while an agent is hibernated, so **Compact context…** shows no estimate then. The menu entries that change the role or the effort come back when the agent is awake.

## Changes in 0.468.1

- In a card that shows only part of a long message, a file path shown as code, such as `lib/a.luau:3`, opens the file in the agent's folder. Before, Tern looked for it in the folder of Simul's own tab.
- The bar at the foot of a card's rewind has its background again.
- Simul and Spheres need Tern 0.9.57 or later on every device. An older Tern app shows them without some of their colours.

## Changes in 0.468.0

- Spheres: The list of spheres shows one row for each sphere again. A sphere over its start budget has the warning mark and its numbers there, without its heaviest items and their buttons.
- Spheres: On the phone, **Review** beside **items over budget** opens a sheet with that sphere's heaviest items and their changes. In a very narrow Mac pane, the warning button beside the sphere's name opens it. The sphere's pane on the Mac keeps them too.
- Spheres: The start budget warning no longer comes from an old measurement. Kit leaves out a project that Simul measured with an older omp when the sphere has a newer measurement.

## Changes in 0.467.1

- **Restart older omp** now shows every agent that its count includes. Agents that work or wait for an answer are under **Cannot restart now**, each with the reason. Before, a count of 2 could open a sheet that said that no idle agents run an older omp.

## Changes in 0.467.0

- On the phone, each skill in **New learned skills** takes one row. The row has **Move…** and **Keep**. When Kit knows the sphere where omp learned the skill, its name takes the place of **Move…**, for example **To clients**. Hold the row for **Move to…**, **Select** and **Delete**, or tap it for the details.
- To handle several new skills together on the phone, tap **Select**, then tap the rows. **Move to…**, **Keep** and **Delete** are in the bar at the bottom. On the Mac, the bar for picked skills has **Keep in Learned** too. One **Undo** brings all of them back.
- The grey dot no longer shows in that list on the phone, because every sphere gets a new learned skill.

## Changes in 0.466.4

- omp's screens open in one step. Simul blurs and shows the card with its ring at once, and the screen appears in that same card. Before, omp's settings on the phone came up, went away for three seconds and came back with omp's start screen behind them.
- The card waits up to 15 seconds for a slow omp. Before, it changed into an ordinary float after 6 seconds.

## Changes in 0.466.3

- The buttons under a prompt stay on one row on the phone. A long name of the agent that sent the prompt is shortened, and its time stays.

## Changes in 0.466.2

- In the Idle lane, a crew card now looks like the other cards. Closed, it is one line with no tinted header. Open, its header has the same height and shade. The **×** that closes the crew shows when the card is open.
- In a narrow window, the header of a crew card beside the open card keeps its tint.

## Changes in 0.466.1

- **Projects show their own logo without any setup.** Simul finds the logo or app icon in each project's folder and shows it in place of the first letter. It leaves out sponsors' logos, the default icons of project templates and wide logos with text. A mark that you chose stays. **Auto** in a project's mark menu shows where the logo is from, and **Initial** brings the letter back.
- A project's own logo now comes before the logo of its sphere. To show the sphere's logo, choose **Sphere** in the mark menu.
- A black logo stays readable in a dark theme, and a white one in a light theme: a transparent PNG or WebP of up to about 190 KB gets a light or dark ground, as an SVG does.
- A logo can be a WebP too.
- A damaged SVG no longer hides a good PNG of the same image, and Simul refuses a JPEG that was cut off.

## Changes in 0.465.0

- On the phone, **Open** beside `/extensions`, `/context`, `/model` or `/settings` no longer seems to do nothing when Simul's tab was open before 0.461.0. Simul replaces that tab with a new one in the same place, keeps your unsent replies, and shows omp's screen over it. You no longer need to close and open Simul yourself.
- On the phone, a file or a run's web address that you open from Simul opens on the phone. Before, it opened only on the Mac.
- On the phone, Simul says so when a terminal, git block or Files pane opens on the Mac.
- Simul blurs behind omp's screens. The card comes up at once with a ring while omp starts, then the screen appears in it.

## Changes in 0.464.1

- On the phone, the reply field goes back to its place in one step when the keyboard goes down. Before, it could jump up first.

## Changes in 0.464.0

- On the phone, **Undo** for a close now shows in the lit half of the bottom bar's toggle, with the time left as a ring around it. The other half still switches the view, and **＋** stays in its place.
- The time left to undo a close shows again after Simul comes back on screen. Before, the ring or line could look used up at once.

## Changes in 0.463.2

- Spheres: In Kit, **Undo** of a rename puts the old name back in the open field. Before, the field kept the new name and said that it was not saved.
- Spheres: A field that you leave, or **Always**, while Kit writes is saved also when you open another item or close the details before the write ends.
- Spheres: **Always** shows its new state at once when a second press takes the first one back. A press while Kit reads the item again is no longer lost.
- Spheres: The open item stays open when you rename it while Kit checks the folders.
- Spheres: A press that takes back the last change works also when the file changed outside Kit after that change.
- Spheres: A change that waited no longer takes the caret out of the field where you type.

## Changes in 0.463.1

- On the phone, the reply field goes to its place above the keyboard in one step when you tap it. Before, it could drop to the foot of the screen first.

## Changes in 0.463.0

- A project's or a sphere's logo can be an SVG or a JPEG, not only a PNG. The images to pick from include them, and show one tile for an image that a folder holds in several sizes and types.

## Changes in 0.462.2

- On the phone, the next card's header and the bar at the foot no longer flash above the keyboard when you tap a reply field.
- On the phone, the open card no longer jumps past the top of the screen when the keyboard goes down.

## Changes in 0.462.0

- On a project's page, **File** in the mark menu also offers the logo and icon images from the project's own folder. The logos that other projects use still come first.
- The search for logo images no longer looks through your whole home folder when a project or a sphere has its folder there.

## Changes in 0.461.0

- **Open** beside `/extensions`, `/context`, `/model` or `/settings` on a project's page now shows omp's screen as a card over Simul, not in a new tab. `Esc`, the screen's own close button or a click beside the card closes it and ends that omp. While it only shows its screen, Simul does not list it as an agent.
- Close Simul's tab and open Simul again once after this update. Until then, omp's screens open in a tab.
- Simul's tab can now hold other panes, because Tern floats nothing over a block that keeps its tab to itself. Files, web links, run addresses and shells that you open from Simul still get a tab of their own. A pane that you split or move there, or that another program opens there, stays beside Simul.

## Changes in 0.460.0

- On a phone on its side, a card's menu always fits the screen. Before, its last rows could be out of reach. When there are too many rows, the models go under **Switch model** and other entries under **More**.
- On the phone, **Effort** opens as a submenu beside the menu, as **Run** and **Copy** do.
- On the phone, a long **Run** submenu ends with **All runs…**. It opens the project page at **Commands**, which now lists each active run with **Open** and **Stop**.
- **Copy card text** on a closed card copies the whole card, wherever you hold or right-click it.
- After you tap the message to put the phone's keyboard away, the next tap on the card's header folds the card.
- On the Mac, a press on the copy button that you drag off the button no longer copies.
- Spheres: On a Mac where Simul came as a copy of another Mac's release folder, the Spheres links also move on the first start of a new version and in named omp profiles. If one cannot move after an update, Simul says so.
- A failed automatic update also expires when the Mac's clock was wrong or the update did not start.

## Changes in 0.459.0

- Spheres: A change in Kit is written in less than half the time. Most edits of a description no longer wait for a check by omp.
- Spheres: **Delete**, **Move to…**, a saved field and a project change show at once that Kit took them. If you make another change while Kit writes, it waits its turn, unless you open a sheet, or Kit refuses the first change or asks you about it.
- Spheres: Kit works with the keyboard alone on the Mac. `x` denies or allows the item in the chosen sphere, `o` opens the choices, `r` goes through the reviews, `a` opens the add menu and `v` opens **Kit display**. Tab goes through the buttons and fields, with a ring around the current one.
- Spheres: In a sheet, Return presses the main button and Command-Return presses a red one. The digits 1 to 9 choose a row in **Move to…**, where the sphere's own bundle and the Shelf now come first.
- Spheres: In **Find**, Return goes to the first match and opens it when it is the only one. `esc` no longer leaves Kit.
- Spheres: On the standalone page, `?` lists the keys.
- Spheres: A screen reader names the item, the sphere, the state and what a press does.
- Spheres: **Undo** works after you rename an item that chezmoi manages. If a file that a change moves or replaces changed while Kit checked it, Kit writes nothing. Before, it could stop halfway.
- Spheres: Kit no longer says that a rule or command that Git ignores starts to load after a change to another item in its bundle.

## Changes in 0.458.0

- **Keep Needs you awake** (Settings › Alerts) is now on by default. It does nothing while Tern's **Hibernate idle panes** is off. To let agents in **Needs you** sleep and free their memory, turn it off.

## Changes in 0.457.0

- Pick a sphere's logo from images: its Edit spheres sheet offers the logos you already use and the logo and icon files in the sphere's projects. The path field stays for any other PNG, and × removes the logo.
- On the Mac, sheets stay centred cards while the iPhone shows the same pane, and in small panes. They stretched across the whole window. This covers a sphere's sheet, moving a project folder, compaction, effort, Keys, past sessions and every confirmation.
- A sphere's sheet is wider on the Mac, so its buttons fit.

## Changes in 0.456.2

- When the rewind wakes an agent (`asleep`) whose omp was killed, the card waits for omp's new list of messages. It could show an old list before omp was back.
- If you cancel a rewind while its agent wakes, and open the rewind of another agent, the first one no longer replaces the messages of the second.
- **Rewind here** on an agent that Tern hibernated in the meantime says **Waking the agent** at your pick.

## Changes in 0.456.1

- An open card shows the start of its message while the whole message loads, and when Simul cannot read the whole message. It showed only a spinner or a note.
- After Simul reloads, the message of the open card loads before the messages of other agents. This helps most with agents that Tern hibernated (`asleep`).

## Changes in 0.456.0

- **Keep Needs you awake**, a new switch in Settings › Alerts, stops Tern from hibernating agents while their cards are in **Needs you**. It is off by default, because each of these agents stays in memory. Simul leaves panes alone that you keep awake yourself.

## Changes in 0.455.4

- A copy button under the prompt on an open card copies the prompt, whoever sent it. Under your answers to a question, it copies the answers.

## Changes in 0.455.3

- The rewind button shows on the card of an agent that Tern hibernated (`asleep`). It wakes the agent, then shows your messages when omp is back. `w` does the same.
- After you answer or cancel a question, the rewind button shows under your answers too.

## Changes in 0.455.2

- On the phone, **Run** and **Copy** open as submenus beside the menu, as on the Mac, in place of a sheet from the bottom. Two copy entries stay in the menu itself.

## Changes in 0.455.1

- A failed automatic update no longer stops later ones. After a day Simul clears the failure and checks again, and a newer version installs itself.
- Spheres: On a Mac where Simul came as a copy of another Mac's release folder, an update now also moves the Spheres extension and the `simul` command to the new version. Restart omp sessions to load it.

## Changes in 0.455.0

- A sphere can have a logo: type the path of a PNG under **Logo** in its Edit spheres sheet. It shows beside the sphere's name.
- A project without a mark of its own shows the logo of its sphere. On the project page, **Sphere** is a fourth mark beside **Initial**, **Icon** and **File** while the sphere has a logo.

## Changes in 0.454.2

- On the phone, touch and hold a word in an open card's prompt or response to select it, with handles and **Copy**. Hold the time line under the prompt, or the space beside a line of text, for the message menu.
- On the phone, a touch and hold on a project's name or a closed card's text opens its menu again. It selected the text instead.

## Changes in 0.454.1

- On the phone, a field that you type in shows one cursor, the one iOS draws. Simul's own cursor no longer blinks beside it.
- While text in a field is selected, the cursor hides, as in other text fields.

## Changes in 0.454.0

- Spheres: A short Mac window keeps Kit's table and Settings, and **Find** keeps its width in a narrow one. An item opens in a column beside the table and no longer covers it, down to a pane about 560 px wide.
- Spheres: One menu beside the key hints holds **Add source…** and **Import from skills CLI…**. A click on a sphere's heading opens its breakdown, and a sphere over its start budget has a mark there.
- Spheres: On the phone, an open item has one bar with back, **Move to…**, **Delete** and **Undo**. While you type, that bar and the rows below go, and the field stays above the keyboard.
- Spheres: On the phone, the line beside **Undo** folds into the history button when you go on. **Recent changes** names every sphere that lost an item.
- Spheres: On its side, the phone shows one row of controls, and an item's details use two columns. While you select items, one bar holds the count, **Find** and the verbs.
- Spheres: **Needs you** on the phone has one row for faults, one for new skills and one for suggestions. A single entry shows with its own verb.
- Spheres: An item's details show only the fields that are set. **Add field** offers the others. Project checks and denies wait in one **Projects** line, and picking a folder checks it at once.
- Spheres: A chip under **Who gets it** is a mark and a sphere's name, and each cause stands once below. Reasons and notices name a bundle, not a full path.
- Spheres: In the table, the pick ring shows on the row under the pointer or the cursor, and a sphere without a projects folder says so once, in its heading.

## Changes in 0.453.1

- Tern's window is much less likely to crash when plugins reload, for example after an update. Tern 1.0.2 has a fault that a message from Simul could set off at each start. A plugin reload during a folder move can still set it off.

## Changes in 0.453.0

- When an omp agent starts or switches to another session, as with `/new`, Simul picks up the new session sooner (Tern 1.0.2 or later).
- **Stop** and **interrupt and send** now also work when Simul can read only a part of the agent's pane, and keep the draft in omp's field (Tern 1.0.2 or later).
- A chat that you start from Tern's command palette now goes by its agent's name, not `tern`.
- Claude Code, Codex, Copilot, Antigravity and Mistral Vibe chats now show in Simul at once, before Tern reports a model.

## Changes in 0.452.1

- On the phone, the prompt and the response on an open card no longer shrink under your thumb when you start a slow scroll. Touch and hold still opens the message menu.

## Changes in 0.452.0

- Spheres: **Move to…** and **Delete** for picked items, **Move to** for a learned skill, **Deny in** on an unused skill, **Remove** for a Git source and a clean **Move to Kit** apply at once. The line beside **Undo** names the spheres that lose the items. A draft opens only when the change does more than you asked.
- Spheres: A skill that moves into a sphere's own bundle no longer opens a draft only because omp cannot check that folder. A rule, an agent, a command or a server still does.
- Spheres: **Undo** stays until your next change. Closing the item, `esc`, leaving Kit and a reload keep it, and no line has **Keep**.
- Spheres: When you turn your last change back by hand, Kit runs its **Undo**, in less than a second.
- Spheres: **Recent changes**, beside **Undo** and in **Kit display**, lists the last changes on this host. You can undo an older change when nothing later changed the same entry.
- Spheres: **Undo** checks every step before it writes. If it cannot put everything back, it changes nothing and says why.
- Spheres: The **Commit** and **Push** sheets close when they succeed.
- Spheres: **Move to Kit** shows its draft for a possible secret, for file attributes that **Undo** cannot restore, and when an earlier **Delete** would lose its **Undo**.

## Changes in 0.451.0

- Spheres: Select a sphere that a shared list denies to allow the item there only. Kit keeps the deny in the other spheres and projects through their own **Off in** lists. **Lift for every sphere** stays in the choices.
- Spheres: A cell that a restricted list closes offers **Allow in** the sphere. When the pattern also opens other skills, Kit names them in a draft first.
- Spheres: Select a sphere that does not get an item to give it there: **Also use** the item's bundle, or **Move** the item into the sphere's bundle. Each choice says what it adds or what other spheres lose. A Shelf item moves at once.
- Spheres: A Git source's details show a chip for each sphere. Select a chip to use the source in that sphere, or to stop. Adding a source that Kit already has opens its details.
- Spheres: Each fault starts with its fix: **Turn on** for an item that its file turns off, **Fix** for a blank description, **Rename** for a lost name, and **Open line** or **Not a secret** for a possible secret. **Dismiss**, **Keep in Learned**, **Not a secret** and **Not now** have Undo.
- Spheres: A skill suggestion from a project's packages offers **Not now**, and shows only in its own sphere.
- Spheres: A sphere over its start budget names its heaviest items, with **Make conditional**, **Shelf** and **Deny in**. A rule's details have an **Always** switch.
- Spheres: **Other list…** no longer offers project lists or other spheres' own lists.

## Changes in 0.450.0

- A touch and hold or right-click on an open card's prompt or response now shows only that message's entries: its copy, **Edit & resend** and **Rewind to an earlier message…** on your prompt, and the turn's other copies. The agent's entries, such as **Dismiss**, **Run** and the model switches, stay on the card's header.

## Changes in 0.449.0

- Spheres: A Kit change takes a few seconds, not about 20. Kit checks each side of a change with one omp start, and it checks before and after at the same time.
- Spheres: A cell or a chip that you select shows its new state at once, and its mark moves until Kit has checked the change. Cells that you select while a change runs wait their turn; before, Kit dropped them.
- Spheres: Kit's states (Git, managed on another host, omp not found) have their own line above the table, and the check is a spinner. They no longer draw over the sphere names.
- Spheres: A move into a sphere that has no bundle of its own asks once for every folder it needs. Before, it asked for one folder and then failed.
- Spheres: **Move to Kit** from the skills CLI starts with the spheres that have the skill, and its draft names each sphere that loses it.
- Spheres: Kit commits the files of its own sources, so they no longer show as **Outside changes**.
- Spheres: **Allow** after a source change now saves the change. A refused grant shows its reason in the sheet.
- Spheres: On a Kit that another host manages, Kit hides the learned-skill moves, the unused-skill denies, **Use in** and source updates, which could not run there.
- Spheres: Kit display, Spheres and the review controls work while an item is open in a narrow window. A draft no longer closes the open item, and closing a draft keeps your picks.
- Spheres: After a move or a delete, the cursor stays on the item or its place. The sphere headings stay at the top while you scroll. Find starts its results at the top.
- Spheres: After one file changes, only its items show **Unknown** until the check ends, not whole columns.
- Spheres: A reload no longer leaves an empty **Planning the change** sheet.

## Changes in 0.448.0

- Touch and hold or right-click the prompt or the response on an open card to get the card menu. Its first entry copies what you hold: **Copy prompt**, **Copy answers** or **Copy response**. Your own prompt also offers **Edit & resend** and **Rewind to an earlier message…**.
- Agent menus can now copy the prompt that began the turn, your answers to the agent's question, the whole turn as Markdown, the agent's session file path and the command that resumes the session.
- **Copy last message** is now **Copy response**. On a card with an open question, it copies the whole text that the question shows, not the first 600 characters.

## Changes in 0.447.0

- Touch and hold or right-click a crew card's tab to get that member's menu, the same as on its own card. Before, every tab opened the menu of the member you picked.
- The crew card's header now has a menu for the whole crew: **Snooze**, **Wake: back to needs you**, the lead's folder entries and the copy entries. It no longer shows the lead's **Join parent's crew** or other entries for one member. Those are on the member's tab.

## Changes in 0.446.0

- Spheres: When an agent opens a file in another sphere and that sphere's deny closes a skill, MCP server, rule, agent or extension module that the session loaded at startup, the card's shield is now amber, not red. Its tip names each item and the sphere that closed it, and says that this session can still use the item. A red shield now means only that the policy failed.
- Spheres: A deny that closes a skill the session never loaded no longer shows a shield.

## Changes in 0.445.0

- Spheres: When every sphere shows **Unknown** for an item for the same reason, Kit says it once across the row, with the reason. A Shelf item's row no longer repeats **On the Shelf** in each column, and the Shelf heading's **No sphere** has no dashed border.

## Changes in 0.444.0

- Simul now needs Tern 1.0.1 or later. Look for the Simul mark with the orange ticket beside **Show Simul** and in the widget bar.
- In Tern's **Settings › Keyboard**, each Simul and Spheres command now explains what it does. You can search those descriptions when you choose a shortcut.

## Changes in 0.443.4

- Spheres: The Kit scan tests no longer fail at random on a busy Mac.

## Changes in 0.443.3

- Spheres: Kit no longer refuses a change with "Select one Kit item" when another bundle links to the same skill. Kit changes the item you picked.
- Spheres: The Kit draft now shows what a change does to linked copies: an edit changes them too, and a move, rename or delete can break the link.

## Changes in 0.443.2

- Spheres: Kit no longer hides **Move to…** or **Delete**. When Kit cannot do the step itself, the row says why and gives the next step, for example the `npx skills remove --global` command to copy.
- Spheres: Kit can now delete a skill in `~/.agents/skills` that no other tool owns. It asks once, and it warns that Codex and OpenCode lose the skill too.
- Spheres: For a skill that is a link to a repository, **Remove link** removes only the link. **Undo** makes the link again.
- Spheres: Deny and Allow in Kit use new icons. The eye now means Focus only.

## Changes in 0.443.0

- Spheres: Tap a Kit chip on the phone to open the item. Hold it to change who gets it, move it, select it or delete it. **Select** lets you change several items together.
- Spheres: **Delete** ⌫ sends an item straight to the Trash, including a learned skill. **Undo** puts it back. To keep an item outside all spheres, use **Move to… › Shelf**.

## Changes in 0.442.1

- On the phone, a Find in an open Kit review shows how many faults
  match, for example **Faults · 1 of 3**. Scan notices count too.

## Changes in 0.442.0

- **Kit's list on the phone is now called Notices.** "Needs you" stays the
  word for agents.
- **One way into a review on the phone.** Tap **Review** on a line of
  **Notices**. The open review has a heading with its name, its count and
  ×, which returns to all items. The flame and warning marks no longer show
  at the end of the sphere row.
- When the phone groups by bundle, **Notices** holds the lines that open
  the reviews.

## Changes in 0.441.2

- Spheres: on a phone, Kit's loadout no longer shows the "From …" line of bundles. A tap on its
  chevron switched the grouping to Bundle. Use the Kind | Bundle switch in the display sheet.

## Changes in 0.441.1

- After a Mac restart, Kit no longer refuses changes with "An enrolled path changed identity".
  macOS can give a disk a new device number when it starts. Kit now identifies a folder by its
  inode and creation time, which stay the same.

## Changes in 0.441.0

- **Tern now hibernates idle agents itself**, so Simul no longer offers
  **Hibernate** or **Wake** (`z`). Turn hibernation on in Tern's
  Settings › Agents › Hibernation. A sleeping agent still shows `asleep`.
- You can reply to a sleeping agent. Tern wakes it and sends the reply
  when omp is ready. A slash command still needs the agent awake: choose
  **Wake pane** in Tern first. Quick actions that run a command stay
  hidden while the agent sleeps.

## Changes in 0.440.0

- **Simul commands in Tern's palette.** With Simul in focus, the palette lists Agents, Projects, Kit, Find,
  New agent and Keys. Each command shows its key in Simul.
  If Kit needs a Spheres update, you can still switch views from the palette.
- In Kit, the list scrolls to the choice you reach with the arrow keys.
  In Settings › Replies, the list follows a quick action as you move it
  with ⌥↑ or ⌥↓.

## Changes in 0.439.1

- **Hyper+A** opens the requested card even when Tern still has changes
  to save. A late update no longer takes you back to an earlier card.
- After a folder move, Simul lets Tern choose which session to restart
  or fork instead of also asking for the session you moved.
- Simul clears an agent's alert without a change of tab. Tern before
  0.9.57 cannot do this, so there you clear the alert when you visit the
  agent's pane.

## Changes in 0.438.0

- **Hibernate idle agents.** With Tern 0.9.61's Settings › Agents ›
  Hibernation on, an idle agent whose prompt cache is already cold offers
  **Hibernate** in its card menu (`z`). A sleeping agent shows `asleep`
  with a quiet pause mark and offers **Wake** (`z` again). Simul keeps
  replies off until you wake it, and no longer shows a sleeping agent as
  "Tern stopped drawing this agent" with Restart.
- **Marks in the agent's chat.** On Tern 0.9.61, a jump to an agent that
  asks you something highlights its question in the omp pane with a
  **waiting** badge; a click on the badge opens the agent's reply field in
  Simul. While you pick a rewind target, the target message is
  underlined with **rewind to**. The marks go when the agent starts a
  turn, the pane closes or the rewind ends.
- **Quote selection into reply** (⌃⌥⌘Q, or the palette): select text in
  an omp chat, and Simul puts it into that agent's reply field as a
  Markdown quote.
- **Widget cards.** The queue widget's card shows how much of the head
  agent's cache life is left as a meter, and heads its list with **By
  cache time**. The runs widget's card groups commands under **Running**,
  **Failed** and **Ended**, with a count for each, when they all fit on
  the card.
- **Folder moves and project checks start sooner.** On Tern 0.9.61, the
  window still records each folder-move pane request and project probe
  in kv, then wakes the host half at once, so it acts without waiting for
  its next poll. Older Tern keeps the poll.

## Changes in 0.437.1

- **The ovnfs leftover check counts agents in every window.** It now also
  counts the agents in other open windows and in closed windows. Until it
  has read every window, it lists no ovnfs checkout. **Remove** leaves a
  checkout when the agents changed while Simul looked at it again.

## Changes in 0.437.0

- **Checks finds leftover ovnfs checkouts.** A project's page now reads
  `ovnfs ls` too, so it also finds a checkout that an agent opened with
  `ovnfs new`. It lists a checkout when no omp pane or subagent runs its
  session and the folder does not have all of its work. **Remove** lists
  the changed files on the first tap. The second tap runs `ovnfs rm`
  without `--force`, and only for the checkout that the page showed.

## Changes in 0.436.5

- **Waiting cards keep the question in view.** When Simul can read the
  question but not its controls, opening the card shows the question
  instead of **Answer in its pane**.

## Changes in 0.436.4

- **A crew's card that stays in its lane for its rewind is quiet with a
  focus on.** With a sphere focus, each new list showed the card as one
  that had just come into **Needs you**: a landing and a jump of the lane.
- **The lane counts of a crew kept in its lane are right.** A worker that
  works while its crew's card stays in **Needs you** counts in **Working**.

## Changes in 0.436.3

- **The rewind on a crew's card stays where you scroll it.** A crew card
  moves to another lane each time a worker starts or stops, and the move
  put the rewind's text back at one place. Now the card stays in its lane
  while its rewind is open.
- **The rewind opens at the most recent message on a phone that comes
  back too.** After a force quit, the phone showed the rewind at its oldest
  row. The text keeps to its end until you move the pick.

## Changes in 0.436.2

- **The rewind on a card scrolls freely on the iPhone.** Its text kept to
  its end for good, so a drag on the phone moved the rows and then jumped
  back to the end. Now it keeps to its end only while it opens.
- **A working agent's rewind can go to omp's last answer.** It stops the
  turn there; 0.436.1 turned **Rewind here** off on that point.

## Changes in 0.436.1

- **The rewind on a card opens at the most recent message.** The pick
  starts on the newest row, omp's last answer or your message of the turn
  that works, at the end of the card's text. On the phone the rewind
  opened at the oldest row before. Where omp is now, **Rewind here** is
  off and the line at the pick says to pick an earlier point.

## Changes in 0.436.0

- **On the phone, Kit shows what the sphere gets.** **Needs you** comes
  first: the sphere's faults with their verbs, the faults of other
  spheres, and new learned skills. It takes the place of the flame and
  warning marks in the sphere row. One line names the bundles that the
  sphere uses. Then each kind lists the items of every bundle as chips:
  faults first, items that a list or a file turns off last. **Not loaded
  in** *sphere* comes last, with the Shelf.
- **Kit display** on the phone keeps **Group by: Bundle** for the
  bundle view. The Mac keeps its table.

## Changes in 0.435.0

- **A tap on a chip shows the item; Pick picks several.** On the phone, a
  tap shows the chip in the foot, and the next tap shows another chip in
  its place. The foot says why the sphere does not get the item, keeps
  **Undo** for the last change, and offers **Open**, **Turn off** or
  **Turn on**, **Move to…** and **Pick**. After **Pick**, each tap picks a
  chip or takes it out.
- **Not loaded goes last.** On the phone, items that the sphere in view
  does not get leave their bundles for one folded group at the end, **Not
  loaded in** *sphere*. A bundle that the sphere does not use moves there
  whole.
- **The fold never hides a mark.** A long bundle folds only its plain
  items. A fault, a deny or a new learned skill always shows, on the phone
  and on the Mac.
- **On its side, the foot takes one line.** The phone shows the chip's
  foot on the sphere row's line.

## Changes in 0.434.3

- **Kit's chips, fixed.** A narrow Mac pane shows Kit's rows again, so the
  keyboard's cursor stays in view; only the phone shows chips. The foot
  says **Change…** when a tap opens the choices, and it names picks that
  Find hides. After a change, Undo shows in the foot again. Grouped by
  kind, a chip names its bundle when another bundle has an item of the
  same name. In a Kit that another Mac manages, a tap on a chip opens the
  item. A chip is at least 44 points wide.

## Changes in 0.434.2

- **Typing goes where you type, also while a change saves.** After a Kit
  field saved, keys typed into the next field while Kit read the fields
  again could act as Kit's keys, for example Undo or Remove. In Edit
  spheres, keys typed while a rename saved were lost. Both now go into the
  field, and a field you leave meanwhile saves when the first change ends.
- **Use in no longer blocks Kit while it prepares.** If you pick rows or
  open another change meanwhile, its draft opens instead of applying.
- **Undo in the project's appearance menu keeps another window's change.**
  A field that another window changed since stays, and the menu says so
  where Undo was.

## Changes in 0.434.1

- **Kit says why omp skips a file.** When omp does not load an item because
  of the file itself, the item's details give that cause, and the item shows
  with the faults: a skill with `enabled: false` shows **Off in file**, and a
  skill whose name contains `/` or `\`, a skill with no description in Global
  or Learned, and a rule or command file that Git ignores each say why omp
  skips it.
- **No more skill file directly in a skills folder.** omp does not load a
  `SKILL.md` that sits in a bundle's skills folder itself, so Kit no longer
  lists one. 0.432.1 still did.

## Changes in 0.434.0

- **Kit on the phone shows chips.** Each bundle has a heading for each
  kind, such as **Skills 9**, with its items as chips under it, so one
  screen holds about twice as many items. Tap a chip to pick it. The foot
  names the item and its state, and offers **Open**, **Move to…** and
  **Turn off** or **Turn on**. Tap more chips to pick several. The Mac
  keeps its table.
- **A namespace is not a fault.** An item that omp loads under another
  name no longer counts in **Faults**. Its details and the foot name the
  name that prompts and rules use.
- **Same name, one mark.** When the sphere loads two items of one kind and
  name, their chips get an info mark, and the details name the other file.

## Changes in 0.433.0

- **Kit edits an item's fields in place.** An item's details show its name,
  description and other fields as fields. A field saves when you leave it
  or press Return, and **Undo** takes the change back. **Edit fields**, its
  form and its draft are gone. A list such as `globs` takes one entry per
  line. If the file changed on disk, Kit shows the new value and offers
  **Use my text**.
- **More of Kit acts at once.** **Other list…**, **New list**, **New
  bundle**, **Delete** on the Shelf, **Set up Kit folder**, **Add source**
  and **Use in** apply when the change does only what you asked; otherwise
  Kit shows the draft. Add source holds the skills and the spheres on one
  screen with one **Add**. **Turn off in** shows as soon as the folder
  field names a folder. A direct change needs no **Keep**: the next change
  or closing the item keeps it. The Git remote and a tracked ref save
  without a button.
- **Spheres: Edit spheres has no Save.** The name, the projects folder,
  Discovery, list modes and Also use apply on their own, with **Undo**.
  You can type an auto-add (a folder, a Git remote or a marker) and add or
  remove a list's items in place. Undo survives a reload. A change that
  lifts a deny still asks first.
- **The project's name and mark save as you choose them.** A colour, an
  icon or a logo applies on its tap, the name on Return or when you leave
  the field, and **Undo** in the menu puts back what the project had when
  you opened it. The menu no longer blocks the rest of the page.
- **Fewer confirmations for agents.** The stop button and `i` interrupt at
  once; a stop that lands just after a send from the same field does
  nothing. Restarting one idle agent on an older omp, or bringing an idle
  background agent here, happens without a sheet. A working agent, or
  several agents, still get the review.
- **Settings save when you leave a field.** The classifier model and the
  quick-action fields have no Save button. The Regex pattern saves without
  changing the spheres; **Sync spheres** does that. A copy that updates by
  hand gets an **Update** button.

## Changes in 0.432.1

- **Kit lists only the skills that omp loads.** Kit read a skill's own
  folders too, so a package inside a skill, such as a `SKILL.md` under
  `node_modules`, showed as a skill that no sphere loads. Like omp, Kit now
  reads a bundle's skills folder and each folder directly in it.
- **Who gets it says each reason once.** In an item's details, spheres with
  the same state and reason share one line, and a line with no cause names
  the projects folders where omp checked. **No sphere** shows when omp loads
  the item in none of them.

## Changes in 0.432.0

- **Kit does what you tap.** To turn a skill off in a sphere, you selected
  the sphere under **Who gets it**, then **Deny**, then read a long draft
  and selected **Apply**. Now a tap on the sphere turns the item off there,
  or on again, at once, and **Undo** takes it back. The item's details stay
  open. **Other list…** under **Who gets it** opens the other choices.
  Remove, **Move to** a bundle for one item, and **Turn off in** or
  **Turn on in** a project also act at once.
- **A draft only when a change does more than you asked.** Kit still shows
  a draft with **Apply** when, for example, the name matches a second file,
  another sphere or project uses the same list, omp did not check the
  project, the moved item would not load, or other items change too. The draft
  names those effects first; the rest waits under **Details**.

## Changes in 0.431.1

- **Kit shows when more spheres lie to the right.** When the window is too
  narrow for every sphere column, the right edge of Kit's table fades. The
  fade goes when you scroll to the last column, and it does not show when
  every column fits.
- **Kit's sideways table, fixed.** After 0.431.0:
  - `h` and `l` bring the whole sphere column into view; it no longer stops
    under the item names.
  - `k` brings the row above into view below the sphere headings, not under
    them.
  - Picking a sphere on the phone starts its list at the top again.
  - Opening Kit, or **View in Kit** for a sphere, brings the sphere's
    column into view.
  - Item names keep their room with more than 16 spheres.
  - "No matches", "No faults" and "No new learned skills" stay in view.
  - The fade stays under an open item's details in a narrow window.
  - A dimmed row no longer shows other spheres' marks through its name.

## Changes in 0.431.0

- **Kit shows every sphere at once.** Kit showed six sphere columns at a
  time, with arrows to the next six, even when the pane beside the table
  had room for more. Now Kit shows a column for every sphere, and the table
  takes the room that the pane beside it does not need. When the window is
  too narrow for every column, the table scrolls sideways, and the item
  names and the sphere headings stay in place. `h` and `l` bring the
  sphere's column into view. The phone still shows one sphere at a time.

## Changes in 0.430.3

- **An update that stopped partway can finish.** When an update stopped
  after Simul fetched the new version and before it installed it, for
  example because the Mac shut down, **Settings › Alerts › Updates** could
  give a shell command instead of **Update** from then on. Now the row
  offers **Update** again, and the update finishes. If the new version then
  does not start, Simul puts back the version you had.
- **A folder move note no longer holds up later prompts.** After a folder
  move, the next prompt from each resumed agent's card begins with a note
  that the folder moved. When Simul reloaded or closed while that prompt
  was on its way, each later prompt to that agent waited a second and went
  without the note, for good. Now those prompts go at once, and after an
  hour the note goes with the next prompt.
- **A setting no longer changes back by itself.** Simul and Spheres write
  some settings and records from several windows. When one of those writes
  stopped halfway, the new value showed, and a few seconds later another
  window put the earlier value back. Now a write that stops halfway leaves
  the earlier value as it was.
- **Spheres in omp lists two more folder move commands.**
  `simul move seal` ends a pending folder move whose run stopped, without
  touching the folders. `simul move recover` finishes a folder move whose
  outcome is unknown, as **Recover** in Checks does.

## Changes in 0.430.2

- **The console's field keeps a reply and an answer apart.** Text that was
  in the field before a console came no longer becomes the console's answer
  when you type one more key, and an answer whose console closed no longer
  becomes a reply, also when you attach a file to it or remove one. A
  console takes typed text only: the card does not send it an attachment
  and says so. After an answer, the next guess in the field sends as a
  reply again, also when it is the same text, and a reload keeps what the
  text was typed for. An undo that brings a reply back is still a reply. A
  newline or blank lines at the end of the answer no longer send a second
  Return to the program. Once a console's answer goes, Simul keeps no copy
  of it: not as the last send, and not in the field when you type on while
  it goes. While you edit a sent message, the console's field asks you to
  cancel that edit first.

## Changes in 0.430.1

- **The rewind on a card shows "Before the compaction" only where it is a
  point of its own.** It no longer shows after another compaction, or when
  only a model change or an empty reply sits between the answer and the
  compaction. A pick on a compaction stays on it when the card reads the
  session again.

## Changes in 0.430.0

- **The rewind on a card shows each compaction where it happened**, as a
  band with how much context it compacted and the summary's first goal. Pick
  the band to keep the compaction, or **Before the compaction** above it to
  take it out and give omp the full context back. A compaction in the middle
  of a turn now splits that turn, so the answer from before it is a point you
  can pick too. Restart an omp session once to load the new extension.

## Changes in 0.429.1

- **The rewind on a card now gets omp's whole answers.** Simul's omp
  extension cut each answer to 1,500 characters and each message of yours to
  4,000, so a long answer still ended in "…". Both now go whole, up to 32,000
  characters. An omp session loads the new extension only when it starts, so
  restart a session once.

## Changes in 0.429.0

- **The rewind on a card shows messages and answers in full**, with no
  height limit or fade. The row of controls no longer shows the pick's
  count; the pick's dashed edge shows where it is.

## Changes in 0.428.1

- **A rewind on a card that does not go scrolls its reason into view** at
  the pick. The key bar names `p` as **Every step** on the card, and as
  **Prompts**, or every step, on omp's page.

## Changes in 0.428.0

- **The rewind on a card has one row of controls.** **×** cancels, the
  arrows and the count move the pick, the list button opens **Every step**,
  and **Rewind here** goes. What the rewind takes out now shows on a dashed
  line at the pick, in the list. The heading row and the **Prompts** view
  are gone: the arrows step through your messages and omp's answers, and
  `p` opens **Every step**.

## Changes in 0.427.0

- **Answer a waiting command from its card.** When omp takes the answer for
  one console ([omp PR #23156](https://github.com/can1357/oh-my-pi/pull/23156)),
  the card under the console's last lines has a field: type the answer and
  press Return. The text goes to that console only, never to omp's own field
  or to a dialog that replaced it. With an older omp, the card shows the
  console and **Answer in its pane**, as before.

## Changes in 0.426.3

- **An ask card opens at its top, as other long cards do.** A card with a
  short message over omp's form opened at the form's end, so the message
  and the question were above the edge of the card.

## Changes in 0.426.2

- **The rewind in the projects view keeps the agent line above the card in
  sight**, as a tap on the card does, and the arrows no longer move the
  list back. In a crew card, the arrows now scroll the picked row into
  view.

## Changes in 0.426.1

- **The rewind on a card lower in a lane keeps the card in place.** On the
  phone, the card moved down and the bar with **Rewind here** and
  **Cancel** went off the screen.

## Changes in 0.426.0

- **A command that waits for input shows its prompt on the card, and you
  answer it in the pane.** The card shows the command and the console's last
  lines, and **Answer in its pane** goes there. The card no longer types
  into the program: if omp closed or minimized the console first, the text
  and Return went to omp's own field and reached the agent as a prompt.
  **Force kill** left the card for the same reason.
- **Show** on a minimized console opens only the console the card showed.
  Before, a form that replaced the console could take the tap.
- A console in the pane no longer hides an omp selector shown with it.

## Changes in 0.425.4

- **Spheres: Kit's Git sheets hold only their actions.** Set up Git,
  Commit outside changes and Spheres file history have no **Not now** or
  **Close** button any more, like Kit's other sheets: press `esc` or click
  outside on the Mac, or pull the sheet down or tap outside on the phone.
  Closing Commit outside changes commits nothing.

## Changes in 0.425.3

- **Spheres: the spheres file history shows all its commits.** The list in
  **Spheres file history** ends in **Show older** while older commits
  remain; each tap adds the next 50.
- In **Commit outside changes**, a long line of the spheres file's changes
  now wraps after its + or − mark, so the marks stay in their own column on
  a phone.
- On a phone, the Git row at the top of Kit shows its words again beside
  its button.

## Changes in 0.425.2

- **Spheres: turn an item off in one project, more easily.** In an item's
  details, the project folder field now shows the folders of the sphere's
  projects folder: select one and Kit checks it with omp. The button after
  the check names the folder, **Turn off in app-a** or **Turn on in app-a**,
  and its icon breathes while Kit makes the draft. If you change the folder
  field after the check, the button goes until you check again.
- **Who gets it shows each project that turns the item off**, under the
  sphere chips, with **Turn on** when the project's own list holds the deny.
  The sphere's column still shows the sphere's projects folder.
- **A project deny's draft is shorter.** It shows the project's change and
  no lines that repeat it. A check of the project now says "Off in
  ~/work/app-a and its subfolders" instead of how the list works. A deny's
  draft names the files a list matches only when there are two or more.
- A draft lists a project once when Kit reads its folder in two spellings,
  such as `/tmp` and `/private/tmp`.

## Changes in 0.425.1

- Publishes the 0.425.0 changes: answer a command that waits for input
  from its card.

## Changes in 0.425.0

- **Answer a command that waits for input from its card.** When omp runs a
  command in its console and the command asks for input, such as
  `Type 'overwrite' to proceed:`, the card no longer says **Answer in its
  pane**. It shows the command, the console's last lines and a field: what
  you send goes to the program, followed by Return. **Force kill** stops the
  program. A minimized console offers **Show**. A password prompt still
  needs the pane.

## Changes in 0.424.1

- **Spheres: Move to Kit still shows a bundle of linked skills as links
  when Finder left a .DS_Store file in its skills folder.**

## Changes in 0.424.0

- **The rewind opens on the card, at once.** The rewind button (or `w`)
  turns the card into a rewind: your messages and omp's final answer of each
  turn, with the steps and file edits each turn took, and no thinking or tool
  cards. On a long session it opened in seconds before; now it opens and
  moves at once. **Prompts** (or `p`) shows your messages only. **Every
  step** still opens omp's own rewind page, for a step inside a turn or a
  fork.
- **Undo after a rewind from the card.** The card shows **Rewound from the
  card · Undo** until the agent's next turn. Undo returns omp to where it
  was and takes the message out of both fields.
- **A rewind from the card keeps a draft you typed in omp's pane**, and the
  message omp gave back fills the card's field right away.
- The rewind needs the omp extension of this release: restart an omp that
  started before it. Simul sends it the keys `alt+z`; omp does nothing else
  with them.

## Changes in 0.423.3

- **Spheres: Move to Kit shows a bundle whose skills are all links as
  links**, with **Open**, instead of refusing on the first link.

## Changes in 0.423.2

- **On the phone, the Copy… sheet also copies the part you held**, such as
  **Copy header text** or **Copy card text**. The menu no longer shows that
  row next to **Copy…**.

## Changes in 0.423.1

- **Spheres: a Kit draft lists only the items that change.** When omp
  could check a project before the change but not after it, the draft
  listed every item that only omp decides, such as built-in agents and
  extensions, as a change. Kit now compares two estimates for that project,
  marks its line **Estimate**, and gives the reason once.
- **Spheres: Kit checks what loads after a change to a bundle with linked
  folders or files**, such as a bundle that links into a dotfiles checkout.
  Before, a link in the bundle left every project unchecked.
- **Spheres: projects that share a change or a reason share one line** in
  the draft. More than three count lines wait under **Details**. A count
  shows only when both counts come from the same kind of check.
- **Spheres: a project whose own folder links to the changed files shows
  as not checked**. Before, Kit could say that a removed skill still loads.

## Changes in 0.423.0

- **On the phone, Run and Copy each open a sheet**, as **Effort…** does.
  A **Run…** row lists the project's commands and active runs. A **Copy…**
  row lists Simul's copy entries, such as **Copy path** and **Copy last
  message**. A menu with only one such entry still shows it directly.

## Changes in 0.422.2

- **Settings switches work again on Tern 0.9.58.** A click or tap on a
  switch in Settings, or on **Pin to the top** in a project's page, no
  longer flips the setting twice.

## Changes in 0.422.0

- **On the phone, Effort is one row that opens a sheet**, as
  **Compact context…** does. The sheet has a row for each thinking level,
  with the current level ticked. Before, the menu had six **Set effort
  to** rows.

## Changes in 0.421.0

- **Simul and Spheres keep their colours on Tern 0.9.57 and later.** That
  Tern removed some of its colour names, so chips, lanes, the scrim behind
  a sheet, code, the drawer and the rewind bar could lose their fill on the
  Mac. They now use Tern's new surface and fill colours.
- **Tinted chips, selections and rings follow your Tern theme.** The
  chosen tab or chip, a selected row, the error badge, the inbox chip and
  the rings in Kit and Edit spheres now take Tern's own tint, border and
  ring shades. Chip and button grounds that used a line colour now use
  Tern's fill colours.
- **A reply or an answer from Simul clears the agent's mark in Tern's
  inbox and on its tab**, and your focus stays where it is. A dismissal
  and a card you read in Simul clear it the same way. This needs Tern
  0.9.57 or later.
- The phone app keeps working on older Tern: the old colours and the old
  behaviour stay there.

## Changes in 0.420.1

- **Kit's sheets take the right shape on each device.** The phone shows
  them as bottom sheets and the Mac as cards in the middle, also while
  you use both. Before, a sheet could open as a drawer on the Mac after
  you used the phone, and as a card on the phone after you used the Mac.

## Changes in 0.420.0

- **The copy entries of a card menu sit under one Copy submenu** on the
  Mac, as Run's commands do. A menu with one copy entry shows it
  directly, and small panes keep the entries in the menu itself.
- **An Effort submenu sets an omp agent's thinking level**: `auto`,
  `off`, `low`, `medium`, `high`, `xhigh` or `max`. Simul presses omp's
  thinking key until the session shows the level, and says why when the
  model does not have that level. Small panes show **Set effort to**
  *level* rows.

## Changes in 0.419.0

- **Kit shows the right layout on the Mac and the phone at the same
  time.** After you used Kit on the Mac, the phone could show the Mac's
  table until your first tap, for example after an unlock, and the Mac
  could show the phone's list after you used the phone. Now each device
  draws its own layout of the same Kit.
- **On the phone, an item that the sphere does not get stays in its
  bundle**, dimmed, with **Does not get**.
- **An open item covers the list** in a narrow window and on the phone,
  in place of a sheet. Select × to return to the list. In a wide window
  it stays beside the table.
- **Find's History sits in the right place on each device.** With a lane
  other than Idle in view, the phone shows History under that lane and
  the Mac shows it under Idle.
- Simul now needs the Spheres from this release for Kit, and installs it.

## Changes in 0.418.5

- **Turn an item off in one project.** In Kit, check an item in a project
  folder, then choose **Off in this project**. The other projects of the
  sphere keep the item. The deny holds in the folder, its subfolders and
  its worktrees, also when the folder is in no sphere. The spheres file
  keeps it in a `projects` entry, where agents in the project cannot
  change it. `simul which` shows it in `project_deny`. A Kit request
  takes `inProjects` for the same change.
- **A folder move takes the project's denies with it.** The deny holds at
  both paths while the folder moves.

## Changes in 0.418.4

- **No Cancel button in the other sheets either.** Edit spheres, the
  folder move, the Kit import review and **Manage this Kit here?** close
  with `esc`, a tap outside or a pull down on the phone. A move that waits
  for agents offers **Stop the move** on its row.

## Changes in 0.418.3

- **Project denies are withdrawn for now.** 0.418.2 also carried an
  unfinished way to deny an item in one project (`inProjects`). Live tool
  checks did not apply those denies, so this release takes it out. It
  returns in a later version.

## Changes in 0.418.2

- **A note on an ask option goes through with omp 19.7.** omp 19.7 draws
  its note field inside the option list and hides the form's buttons while
  the field is open. Simul did not recognize that form, so **Submit** on a
  card with a note stopped at omp's note field and the card said
  **Answer in its pane**. The card now saves each note in omp's field and
  submits. A typed **Other** answer also reaches omp 19.7's field.

## Changes in 0.418.1

- **Kit's sheets have no Cancel button.** Close a sheet with `esc`, by
  pulling it down on the phone, or with a tap outside it. The foot keeps
  only the action, such as **Move** or **Allow**. Closing a draft drops
  it, and a form keeps the text you typed.

## Changes in 0.417.2

- **Move to Kit says which bundles cannot move, before you pick.** A
  bundle whose items are links into another folder, such as a dotfiles
  repository, shows why, and **Open** shows that folder. A bundle with no
  Kit items says so. In a bundle that has both, the links stay where they
  are and the draft lists them under **Stays**.
- **A refused choice stays in its sheet.** When Kit refuses a move, a
  bundle or a deny that you picked in a sheet, the sheet stays open with
  the reason in plain words and the button that the reason names, such as
  **Open source**. A link, a hard link or a special file each gets its
  own reason, instead of "Not a plain item".

## Changes in 0.417.1

- **The reply field's × keeps your images.** It removes only the words,
  so a screenshot you add to omp's guess stays when you clear the guess.
  Each image and folded paste keeps its own **×**. A field with only
  attachments shows no field **×**.
- **An inbox image you remove goes back to the inbox.** **×** on its
  thumbnail puts a copy back, and the chip offers it again.

## Changes in 0.417.0

- **Give to Simul is now Move to Kit, and its draft says what happens.**
  **Kit display › Move bundle to Kit…** lists the bundles that can move.
  A path bundle moves under its folder's name without a name form. The
  draft shows **From**, **To**, what **Moves**, what **Stays** and why,
  and one line for agents: **Same items**, or the items that change. It
  names the projects Kit could not check. The attachment order waits
  under **Details**. The button says **Move**.
- **Also use is automatic.** When another sphere lists the bundle by its
  path and omp loads the same items in the same order, Kit drafts the move
  with Also use. If Kit cannot confirm that, the draft keeps the paths.
  **Switch to Also use** is gone.
- **Keep checks to the end.** After a move, **Keep** goes on checking
  projects until omp confirms the bundle, without **Continue checks**
  after each call.
- **Counts live in Spheres.** **Kit hint**, the column headings and the
  phone's sphere row no longer show item and token counts. The **Spheres**
  pane and sheet keep them.

## Changes in 0.416.8

- **Kit keeps a history of the spheres file.** Each change becomes a Git
  commit in the Kit folder (`policy/spheres.json`, a copy no reader
  opens). Changes made outside Kit show in **Commit outside changes**.
  **Restore** drafts an earlier version with **Undo**.
- Known limits: an interrupted write Kit cannot prove stays in **Commit
  outside changes**, and approval discards it. The history needs Kit Git.

## Changes in 0.416.7

- **The first public release of 0.416.5 and 0.416.6.** A linked spheres
  file (second hosts, the devbox) now shows its policy on the first read.
  A dangling link shows an error instead of an empty policy. A test now
  expects the one link check of an absent spheres file.

## Changes in 0.416.6

- **The rewind page keeps omp's pick in a branch far below your newest
  message.** 0.416.3 read the page around your newest message when omp's
  pick was in the other branch of a fork. When that branch was far below,
  the page lost the pick, and **Rewind here** did nothing. Now the page
  finds the pick, also on a page too long for one read, and reads around
  it.
- **Every read of omp's page runs in its own step.** **Earlier messages**,
  **Try again** and the read after a failed rewind read omp's page in the
  same step as Simul's other work. On a long session that could again take
  more than Tern's 50 ms. Now they run in their own step, as the opening
  read does. When omp's page closes during such a read, the page says so at
  once, and a read that fails leaves omp's page open under the rows you
  see.
- **A slow answer from omp no longer ends the page with an error.** When
  Simul first looked at omp's page after 20 seconds, the page ended with
  "Simul could not read omp's page in time" without reading it, and omp's
  page stayed open. Now the page reads it.

## Changes in 0.416.5

- **A linked spheres file shows its policy on the first read.** On second
  hosts and the devbox, a linked spheres file now shows its policy on the
  first read. A dangling link shows an error instead of an empty policy.

## Changes in 0.416.4

- **No more Probe buttons.** The project page, the Health and Context rows
  and the Health card no longer have **Probe**, **Probe again** or
  **Probe all**. Simul reads a folder by itself: when it has no reading,
  when its reading is a day old, and 10 minutes after a reading failed.
  The page and the rows say **Checked 3d ago**, **Not checked yet** and
  **Check failed** instead of the word "probe". A wait mark in the head of
  **The start of a new agent** shows a reading in progress.

## Changes in 0.416.3

- **The rewind page no longer stops Simul on a long session** (user,
  2026-12-15: "after a long wait testing the rewind on this session I got
  an error. then when going to this pane it was dimmed"). The page read
  every step after your newest message. In a session with a long turn,
  that read took more than the 50 ms that Tern gives Simul for one step,
  so Tern paused Simul's window again and again, for up to 5 minutes
  each time. Simul did not update, the page ended with an error, and
  omp's own rewind page stayed open over omp's pane. Now the page reads
  at most 4,000 nodes and 120 rows, from omp's pick both ways, and the
  read runs in its own step. In a long turn the page shows the steps near
  the pick and says how many later steps it does not show. When the page
  cannot read omp's page, it closes omp's page too, and **Try again**
  opens it again.

## Changes in 0.416.2

- **The tests no longer fail on a busy machine.** Only one large Spheres
  test run uses the processor at a time. A second run waits and says which
  run it waits for. Some slow tests are now several short tests, and a
  timing check no longer depends on how busy the machine is. Simul and
  Spheres work the same as in 0.416.1.

## Changes in 0.416.1

- **An agent that waits for you while it works moves to Needs you.**
  Sometimes an agent asks you to act outside the chat and keeps working
  while it waits: approve a Touch ID or security key prompt, approve a
  sign-in on your phone, sign in on a web page, or choose in another pane.
  Before, its card stayed in Working, so you had no sign that it waited for
  you. Now the card moves to Needs you with the reason **waits for you**
  until the agent writes more text, gets a message or ends its turn. Simul
  finds such a request in two ways. With omp, the agent can call the new
  `needs_you` tool, and the card moves at once. Otherwise, the classifier
  reads the agent's newest text after 15 seconds with no newer text. The
  card keeps the agent's stream and its message field, shows what you must
  do, and ends with "Waiting for you · …". The arrival sound plays as for a
  wait.
- **What the agent tells you between calls shows as its message.** Some
  models write short notes to you while they work, such as "Please approve
  the prompt with Touch ID". omp records these notes as narration. Simul
  showed them as folded, italic thoughts, so a request to you looked like
  reasoning. Now the open working card shows each note as a message, and the
  Needs you card and the classifier read it with the agent's other text.

## Changes in 0.416.0

- **The rewind page is omp's own rewind page** (user, 2026-12-15: "why is
  it a popup and not tern's native approach?"). The 0.410.0 page copied the
  rows of omp's pane, so a session that was compacted or resumed showed
  only its newest messages, or "omp shows no message of yours". Now the
  rewind button (or `w`) opens omp's own rewind page and shows it in
  Simul's place: the whole conversation, the messages before a compaction
  too. omp keeps the pick: a tap, the arrows and `j` `k` move it in omp,
  **Prompts** jumps between your messages and **Every step** steps through
  each step, and the page shows omp's own marks. **Rewind here** runs omp's
  own rewind once omp's pick is still the one shown, and the page closes
  when the branch moved. **Cancel**, `esc`, another sheet and a reload all
  close omp's page too. With messages in omp's queue the page does not open.

## Changes in 0.415.10

- **Spheres: Kit's automatic check runs only when it must.** A change to
  an agent's start cost alone no longer starts a check, and a check that a
  change asks for during a draft or an Apply starts when that write ends.

## Changes in 0.415.9

- **A Kit draft names each change once.** The draft bar gave each project
  twice: first with its item names, then with one line for each item. Now
  each project has one line, with its items grouped by how they change, as
  in "~/@life · acme: on → not present".

## Changes in 0.415.8

- **Spheres: Kit checks again by itself after a change.** When a skill,
  rule or setting changes while Kit is open, Kit shows the change and
  checks with omp in about 2 seconds. The **May have changed · Check with
  omp** chip is gone. Until the check ends, the changed items show
  **Unknown**.

## Changes in 0.415.6

- **The Spheres tests pass on a busy machine.** Some tests waited a fixed
  time for omp or Kit, or ran many steps under one short limit, and failed
  when other work slowed the machine. They now wait for the real condition
  or check one step a test. Simul and Spheres work the same as in 0.415.5.

## Changes in 0.415.5

- **Spheres: a quick return to Kit sees changes to your omp settings.**
  Kit's light check did not read the omp settings and folders outside your
  projects that decide what loads, such as `skills.*` in `config.yml`,
  `~/.agent/skills` and the installed omp plugins. A return to Kit within
  2 minutes kept the old check after such a change. Now the light check
  reads them, and Kit checks with omp again when one changes. A change to
  a model role or a theme does not count.
- **Simul: a Kit form from Settings waits for a running change.** When
  Kit was open and a change was still running, Set up or Use existing
  Kit folder from Settings › Projects › Kit did not open. Now the form
  opens when the change ends.
- **Spheres: Kit's estimates say that they are estimates.** Before the
  first check, the **Checking with omp** tip said that the rows came from
  the last check, and the **Estimate** label was hidden. Now both say
  that the rows are estimates.

## Changes in 0.415.4

- **The tour arrow is glass too.** Since 0.414.0 the tour card was glass,
  but its arrow stayed a solid square that showed as a tab beside the card.
  Now only the point outside the card shows, in the same glass.
- **Focus tiles in the view menu have no solid ring.** The sphere tiles sit
  side by side with a small gap in place of an outline.

## Changes in 0.415.3

- **Simul no longer pauses while the display is off.** With about 30
  agents, one step of Simul's refresh built every card in one go and ran
  about 30 ms of Tern's 50 ms limit. With the display off the Mac runs
  slower, so that step passed the limit about 6 times an hour, and Tern
  paused Simul for up to 5 minutes each time. The step now stops after
  each agent when it has run long enough, and goes on in the next call.

## Changes in 0.415.2

- **Timings split a refresh call.** The timing line has `cb.step`,
  `cb.prefs` and `cb.runs`, each with its Lua time. A refresh call with
  30 ms of Lua, past half of Tern's 50 ms limit, logs its parts at once
  (`simul poll slow`).

## Changes in 0.415.0

- **Kit shows rows as soon as it opens.** After Simul or Spheres reloaded,
  Kit showed "Reading Kit…" until omp had checked every sphere. Now Kit
  shows the result of its last check at once, with **Checking with omp**
  until the new check ends. With no earlier check, it shows estimates
  first.
- **Kit checks every sphere with one omp start.** Kit started omp once for
  each sphere, two at a time, and the chezmoi check ran first. Now one omp
  checks all spheres while the chezmoi check runs. On a Mac with 7 spheres,
  a check took about 1.5 s and now takes about 0.8 s. If omp hangs, the
  spheres that it did not check show **Estimated** after at most 20 s; the
  page no longer fails with nothing after 30 s.
- **A quick return to Kit does not check again.** Kit checked with omp
  each time you opened it. Now, within 2 minutes of a check, Kit checks
  again only when something that omp reads has changed: a Kit item, a
  project's own omp files, or the omp version. A check that ends while Kit
  is hidden now shows when you return, and a return during a check no
  longer starts a second one.
- **Kit's 10-second refresh starts again after Tern drops a timer.** When
  another timer ran past its time limit, Tern could drop Kit's refresh,
  and Kit stopped noticing changes until a reload. Simul's timing summary
  now also lists the refresh as `cb.kit.tick`.
- **Simul: Kit opens without waiting for the Spheres check.** After the
  first visit, Kit opens at once and checks Spheres at the same time.

## Changes in 0.414.0

- **Menus and tips are glass again, not see-through.** Tern 0.9.55
  removed the colour that Simul and Spheres painted their floats with, so
  the view menu, info tips, sort lists, the to-do card, the tour card and
  Kit's error tips showed the cards under them. They now use Tern's own
  glass. The ask card in the drawer has its fill again.
- **Chevrons show again.** The model picker, the compact sheet, run
  layers and layer cards drew a blank where a chevron goes.
- **Previous agent in the queue is now ⌃⌥⌘U.** Tern binds ⌃⌥⌘K to
  Find pane in all sessions, so Simul's ⌃⌥⌘K never ran. The Hammerspoon
  connector sends the new chord for the kanata agent layer.
- **Fewer pauses from Tern's time limit.** The folder-move check runs in
  a call of its own, apart from the refresh.
- **Docs:** the layer provider examples use icons that Tern has.

## Changes in 0.413.3

- **The Kit folder moves to Settings › Projects › Kit.** Setting up a Kit
  folder, or linking this host to a copied one, is host setup that you do
  once. It is not an option for what Kit shows. **Kit folder** shows the
  folder that the spheres file names, or **Not set up**. **Set up…** and
  **Use existing…** open Kit with their form, and **Open** opens the
  folder. In Simul, **Kit display** no longer lists these rows. Spheres has
  no Settings, so its **Kit display** keeps them.

## Changes in 0.412.3

- **Spheres: Kit fields take a caret and a selection.** A tap or a click in
  a Kit field, such as the Kit folder path in Set up Kit folder, showed no
  caret, so you could not move in the text or select it. Now the field
  takes the focus: the caret shows, a tap places it, and a drag selects.
- **Spheres: a long value in a Kit field wraps.** A Kit field held one
  line, and on the iPhone it showed a scroll bar. Now a long path or URL
  wraps, and the field grows to show it.

## Changes in 0.412.2

- **Cards no longer freeze for 2 minutes when Tern pauses Simul.** When a
  refresh runs past Tern's time limit, Tern pauses Simul's timer, for up to
  5 minutes after repeated trips. Simul's backup loop then waited 2 minutes
  before it refreshed, and the cards kept old facts: after a snapcompact,
  the context line still showed the size from before it. Now the backup
  loop refreshes as soon as Tern reports the pause.

## Changes in 0.412.1

- **Spheres: Kit checks work with a named omp profile.** With
  `OMP_PROFILE` set, every check failed and Kit only estimated. Now a
  check reads the profile's skills, rules and settings, as its sessions
  do. A check also no longer reads the project's `.env`.
- **Spheres: Kit deletes its old copies of omp itself.** An update does
  not run the installer, so the copies from 0.411 stayed, about 350 MB
  for each omp version. The next Kit check deletes them.
- **Spheres: a failed check says why.** The reason now has the error
  from omp's start. Kit shows **omp cannot run** for an omp that it
  cannot run, such as an npm install, in place of **omp not found**.
- **Spheres: "May have changed" no longer comes back right after a
  check.** When chezmoi managed a folder that you also let Kit change,
  the next 10-second refresh always found a change, so **Check with
  omp** returned within 10 seconds of each check. Now it shows only
  after a skill, rule or setting really changes.

## Changes in 0.412.0

- **Spheres: Kit checks with the omp that you have.** Kit no longer needs
  its own copy of omp, so **Check with omp…** and its download question
  are gone. Each check uses the installed omp at the version that your
  sessions run, also right after an upgrade. Without omp, Kit shows **omp
  not found** and estimates. The installer deletes the old copies, about
  350 MB for each omp version.
- **Spheres: agents learn how to change what agents get.** Every omp
  session with a spheres file now gets the `spheres-kit` skill. It tells
  the agent how to find what a folder gets (`simul which`, `simul why`,
  `simul kit scan`), where to put a new skill, and how to move, remove or
  deny an item through `simul kit plan`, `apply` and `undo`. Kit shows it
  in a read-only **Spheres** bundle. A release updates it. To turn it off
  in a sphere, deny `skill:spheres-kit`.

## Changes in 0.411.1

- **omp's `:::` blocks no longer show as text.** omp now asks agents to
  write blocks such as `:::insight`, `:::cards` and `:::details`, and a
  card showed their colon lines as words. Now a note, tip, warning or
  insight shows as a callout with its label or title. Cards, columns,
  tabs, steps, stats, trees and folds show each title in bold above the
  text. A fold stays open: Tern still shows the text of a shut fold.

## Changes in 0.411.0

- **The working spinner now means an agent is working.** Simul's own waits
  (saving, checking, updating, reading a session, probing a folder) show
  the small braille spinner, not omp's starburst.

## Changes in 0.410.4

- **Spheres: one row per sphere in Kit's Spheres list.** A row shows the
  skill count and the estimated start of a session, as in
  "24 skills · ≈2.5k". A sphere over the start budget shows a warning mark
  and the budget on its row, as in "⚠ 38 skills · ≈35.7k / 32k". The
  separate "High context cost" line and its **View in Kit** button are
  gone: select the row. Hover a row to see its description tokens.

## Changes in 0.410.3

- **A Kit draft is readable on the phone.** Its words used the narrow
  column between **Cancel draft** and **Apply**, and the bar cut them off.
  Now they take the bar's whole width, with **Cancel draft** and **Apply**
  under them.
- In a draft, each bold line starts on its own line. Two of them ran
  together, as in "→ Shelf~/@life · acme".
- **Move to the Shelf** no longer ends with "→ Shelf".
- A draft's notes show folders from `~`, such as
  "Git: ~/.local/share/chezmoi".

## Changes in 0.410.2

- Publishes the 0.410.1 changes: the fixes to Kit on the phone.

## Changes in 0.410.1

- **Kit's Undo line on the phone, after more reviews of 0.408.0.**
  - A folder near home keeps its `~`: the line read `…/you/.agents` for
    `~/.agents`. Only a longer path is cut to its last two folders.
  - An item's sheet shows the whole line again, not the one-line form.
  - While a new change waits for its draft, the line keeps **Cancel draft**
    in view when the keyboard is up for Find.
  - On a phone on its side with no change that waits for Undo, the sphere
    row stays at the left.
- A row of the phone's list of spheres has the sphere's name as its
  accessible name, and a notice line has its words and its verb.
- On the phone, an item with a fault that omp does not load shows **Not
  loaded**. Like the other rows of the list it had no mark, so only its
  dimmed name told it apart.
- On the phone, **… N more** and **Other files** stand under the item
  names, and a folded bundle's heading has its old spacing.
- **Kit hint** has the flame in its legend, since a phone's row shows it
  without the word **New**.
- On the phone, **Kit display** shows **Add source…** and **Import from
  skills CLI…** only while they can open. With a pick or a draft in the
  way, a tap on one did nothing and left the menu open.
- Two refusals of `simul kit done` no longer name the old **Done** button:
  "Kit needs a matching omp check first" and "Operation … is not ready to
  close".

## Changes in 0.410.0

- **The rewind page** (user, 2026-12-14: "i'd like full response turns, at
  minimum"). A rewind button beside the time under an omp card's prompt (or
  `w`) opens a page with your newest messages and the whole turn after each,
  as omp draws them in its own pane: thinking, tool cards, diffs and replies.
  Simul copies omp's own screen nodes, so Tern's omp styles draw them. Pick a
  message with a tap (or `j` and `k`): it gets a dashed edge, and it and what
  follows dim. The foot says what a rewind takes out, that a working turn
  stops, and how many file edits stay on disk. **Rewind** (or `⏎`) runs omp's
  own Edit & resend on that message, and the message waits in the card's
  reply field. **Earlier messages** loads more. A refusal stays on the page
  with its cause. See
  [Rewind to an earlier message][].
- **An omp started from a shell line counts as omp.** Tern names an agent
  started as `cd /work && omp` by its first word, `cd`. Simul then did not
  read its composer, so a rewind in its pane never filled the card's field.
  Simul now takes the program from the pane's whole line and skips shell
  setup such as `cd` and `export`.

## Changes in 0.409.2

- Publishes the 0.409.0 changes: forms keep what you typed, and Cancel goes.

## Changes in 0.409.0

- **Forms keep what you typed; Cancel goes** (user, 2026-12-14: "keep
  drafts on reopen, then drop Cancel"). Esc, the phone's pull and a tap
  outside close the form, and the text stays for that form and target.
  Open the same form again and the text is back, caret at the end. A save
  ends the draft. Drafts live in memory: a reload drops them.
  - **Settings:** a quick action (by its place), the **Classifier model**
    search and the **Spheres** pattern. Esc in a field now closes the sheet
    (it used to stop the field only). The foot holds **Save** alone.
  - **Kit:** **Add source** keeps the typed Source for plain Add source and
    for each stack suggestion; **Find skills** that resolves ends it.
    **Edit fields**, **New list**, **New bundle**, **Set up Kit folder**,
    **Use existing Kit folder** and the bundle name in **Give to Simul**
    keep their text by item; **Review change** ends it. These forms lose
    **Cancel**. Choice-only forms (**Move to…**, **Who gets it**, **Give to
    Simul**'s choice, an open Undo and the consent sheet) keep it.

## Changes in 0.408.1

- **The inbox chip keeps clear of send on the phone.** On the phone the send
  button is 34 px wide, and the chip touched it. Now an 8 px gap separates
  them.

## Changes in 0.408.0

- **Kit on the phone gives the list its room** (user, 2026-12-14, after a
  screenshot of Kit on his iPhone: "land all of it. rename Done to Keep,
  and drop the chevrons"). Two rows now stand over the list's foot, not
  four, so the list is about a sixth taller, and item rows show on a phone
  on its side and with the keyboard up.
  - The sphere's name opens the list of spheres, with each sphere's counts.
    A row shows that sphere. The ‹ › and the **Spheres** button are gone
    from the phone.
  - The item count and the context stand on two short lines, so a long
    sphere name no longer cuts them. A `≈` before the count means an
    estimate.
  - **Add source…** and **Import from skills CLI…** are in **Kit display**
    on the phone.
  - A row is its icon and its name. The icon is the pick control, and
    rings show only while you pick. Outside a review, a row has a mark only
    when the sphere does not simply get the item. The sphere's own bundle
    has no label, and a flame marks a new learned skill. Long names are no
    longer cut before their labels.
  - A notice from Kit's checks under an item (a fault, a suggestion) is one
    line, and a tap anywhere on it acts. A Git source's own notices keep
    their button.
  - To deny an item for the sphere in view, open the item and select the
    sphere under **Who gets it**.
- **Undo until Keep.** The button that keeps a change and ends Undo reads
  **Keep**, not **Done**, on every size. The Undo button for a folder
  permission reads **Undo**. On the phone this choice is one line. On an
  upright phone it gives its room to the list while the keyboard is up for
  Find.
- **Verbs that name their result.** **Review move** reads **Move to** and
  the sphere. In the review of new learned skills that verb comes first,
  and **Dismiss** reads **Keep in Learned**. The review's control and
  heading show the flame that marks a new skill.
- Checked in Tern's phone layout on the Mac, not in the iPhone app.

## Changes in 0.407.0

- **Images from the inbox folder** (user, 2026-12-14: an iPhone screenshot
  should reach a prompt without the clipboard). When another tool puts image
  files in `inbox` inside Simul's export folder (or the folder in
  `SIMUL_INBOX_DIR`), a chip shows inside the field you type in: the reply
  field, left of send, or the new-agent message, before send. It shows the
  newest image and a count when more than one waits. One tap takes them all
  out of the inbox into Simul's paste folder and attaches them as normal
  image tokens; on the phone the keyboard stays up. From then on they behave
  as pasted images: an image you remove from the field is not offered again.
  An image whose file is more than 30 minutes old leaves the chip and goes to
  the Trash. Simul reads only regular image files directly in the folder, and
  the folder must be your own real folder, not a link. Nothing changes while
  the folder is empty or missing. See
  [Images from the inbox][].
- **A tap on an attached image opens it while you type.** While the reply
  field was in use, a tap on an image's thumbnail under the field opened
  nothing (since Agent Radar 0.64.9). Now Tern's image viewer opens. On the
  phone the keyboard closes; a tap on the field brings it back. A drag that
  starts on a thumbnail also closes the keyboard; a drag on the tile's name
  keeps it. Checked in the phone layout on the Mac, not in the iPhone app.

## Changes in 0.406.0

- **Sheets drop their Close button** (user, 2026-12-14: "i almost never
  want a "Close" button in my plugins, especially on mobile"). On the phone,
  pull a sheet down or tap outside it. On the Mac, click outside it or press
  `esc`. This covers Settings, Keys, the past-session explorer, the
  compaction sheet, the folder-move rollback and recovery sheets, and Kit's
  hint, item, Git, cost, stack, secret, imports and source sheets. A foot now
  holds only verbs: Settings keeps its page tabs on the phone and Cancel and
  Save while you edit, Keys keeps **Show the tour** on the Mac, and the
  explorer keeps **Resume** (and **Back** when the new-agent form opened it).
- **A layer's sheet has no ×.** **‹** returns to the layers menu; a tap
  outside or `esc` closes it.
- **The marked-request pop-out has no × on the phone.** A pull down closes
  the pop-out and leaves the card open. The Mac keeps its ×.
- **`esc` closes Kit's Manage this Kit here?** On the phone, a pull down
  now closes it, the same as **Cancel**.

## Changes in 0.405.5

- **A double tap that opens a card no longer opens the keyboard.** On the
  phone, when the second tap landed on the reply field's ×, ⇥ or ›, the
  field opened for typing. Now that tap does nothing, the same as a second
  tap on the field itself, and the draft and the guess stay as they were.

## Changes in 0.405.4

- **A crew card's header has the header band** (user, 2026-12-14: "now it
  looks different from other cards"). The header of an open crew card now
  has the same tinted band as the header of every other card. The tab
  chips stay below it, on the card.

## Changes in 0.405.3

- **The × puts the cursor in the reply field.** A tap on the × of a card
  whose field was not open cleared the guess, but the keyboard closed, and
  a second tap was needed (user, 2026-12-14: "the cursor still doesnt land
  in the composer if i use x to enter the field"). The × and the guess
  buttons now open the field for typing.
- **The take button shows a ⇥ key cap,** the key that takes the guess on a
  Mac, in place of the T.
- **No › on a card?** The other guesses come from Simul's omp extension,
  which an omp session loads only when it starts. Restart a session once to
  get them.

## Changes in 0.405.2

- **The to-dos and subagents pill takes its taps again** (user, 2026-12-14:
  "i cant tap the jobs/subagent pill - opens the compaction sheet
  instead"). Since 0.398.0 every omp card's context line has the tap that
  opens the compaction sheet, and its area lay over the pill. The pill now
  sits over it.

## Changes in 0.405.1

- **Crew tabs stand apart** (user, 2026-12-14: "the background strip on the
  tab bar appears to make the tabs less defined"). An open crew card's
  member tabs no longer sit in a grey strip. Each tab is a chip of its own,
  in the fill of the reply chips, and the picked tab is brighter, with a
  ring. The list of members (the header's dots) keeps its panel.

## Changes in 0.405.0

- **Step through omp's guesses in the reply field.** With
  `composer.predictionAlternatives`, omp guesses up to four next messages,
  and Simul showed only the first. Now **×** on a guess shows the next one
  as the empty field's hint. The button where the **×** was puts the hint
  in the field, and **›** where the send arrow was shows the guess after it,
  with a count such as `2/4`. After the last guess, the list goes back to the
  first, so a guess you cleared by mistake comes back. On a Mac, `⇥` on a
  guess in the field puts the next one there, and `⇧⇥` the one before.
- **A cleared guess comes back on the phone.** The hint button does what `⇥`
  does on a Mac, also with one guess.
- **omp sessions must restart once** to load the new extension, which reads
  the other guesses from the session. Until then, cards show only the first
  guess.

## Changes in 0.404.2

- **Release housekeeping.** Simul works as in 0.404.0. Each release now
  also goes to the public repository.

## Changes in 0.404.1

- **Release housekeeping.** Simul works as in 0.404.0. This version is the
  first public release since 0.382.0.

## Changes in 0.404.0

- **Automatic updates now install minor versions too.** The setting is now
  **Install updates automatically**. A new major version still waits for
  you to choose **Update**.
- **A copy made by a release tool on another Mac now updates itself.**
  Simul checks it like any installed copy. On its first update, Simul makes
  the release clone at `~/.local/share/simul-release`. If the new version
  does not start, Simul puts the copy you had back.

## Changes in 0.403.2

- **Simul no longer puts an older Spheres over a newer one.** Update leaves
  a newer Spheres in place, and Kit asks you to update Simul instead of
  offering an older Spheres.
- **Edit spheres opens again after Simul installs Spheres for it,** instead
  of leaving you in Projects after Tern reloads its plugins.
- **No install after you leave.** If you leave Kit or Edit spheres before the
  check ends, Simul does not install Spheres.
- **A linked Spheres no longer uses up the automatic repair.** Once the link
  is gone, Simul can still install Spheres by itself.

## Changes in 0.403.1

- **No second banner for each card after a Tern daemon update.** The fix in
  0.309.2 covered a window that opens again, not a new session daemon. The
  roster runs in the daemon, so a new daemon starts it again with nothing
  remembered, and for a few seconds the window lists idle agents as exited.
  Each card that came back to Needs you then got its banner again. Now,
  for a minute after the roster starts, a card that its first lists left
  out, whose wait and turn began before the roster started, comes back with
  no banner and no count pop. A turn that ends after the start still gets
  its banner.

## Changes in 0.403.0

- **Kit and Edit spheres set up Spheres themselves.** When Spheres is
  missing, or is an older copy that Kit cannot use, Simul installs the
  Spheres from its own release when you open Kit or Edit spheres. You do not
  have to press a button. It tries once for each Simul version, and it does
  not change a linked or newer Spheres.
- **An older Spheres no longer stops Kit.** Kit opens with any Spheres that
  has the same Kit contract. Before, almost every Simul release asked for a
  new Spheres.
- **Update also updates Spheres.** When Simul updates itself, it also
  installs the matching Spheres over an installed copy.

## Changes in 0.402.6

- **The eye sits in the middle of Find on the iPhone again.** The eye in
  the bottom row and in the open Find field sat low, most visibly in
  landscape.

## Changes in 0.402.4

- **The eye opens its spheres on the Mac again.** When Tern kept a phone's
  pane size after the phone left, or in a short or narrow Mac pane, the Mac
  drew the spheres and the layers menu above the top of the window, out of
  sight. They now rise over the start of the bottom row.

## Changes in 0.402.2

- **Kit can install or update Spheres itself.** When Kit shows that it needs
  Spheres, or the Spheres from this Simul release, **Install Spheres** or
  **Update Spheres** installs the Spheres folder that came with Simul. Tern
  then reloads its plugins and Kit opens. A failure stays under the buttons.
  A linked Spheres is left alone: update its folder.
- **Check again** repeats the check without leaving Kit, for example after
  you install Spheres by hand.

## Changes in 0.402.1

- **The compaction sheet scrolls to its end.** The sheet took its largest
  height from the window, not from the room the pane or the phone's drawer
  gave it, so the end of the ⓘ panel could stay out of reach.
- **Its ⓘ and × are now the same size, on one line.**
- **Its button names the choice only.** The cost is in the verdict above it.

## Changes in 0.402.0

- **The compaction sheet now opens with a verdict.** **Compact context** and
  **Before your message** say in one sentence what happens and what it costs
  against doing nothing, for example "omp runs Smolscan first: ≤$0.58, not
  $3.28." One button takes that choice. A choice that already stands for your
  next send shows a tick.
- **Other choices** opens a row for each choice: its name, a bar and a size
  for the context after, and one cost through your next reply. The rows no
  longer carry text; a row's tooltip and the new **ⓘ** panel say what each
  choice keeps.
- **Compact context has "Leave as is", and every cost runs through the next
  send.** You can now weigh a method against doing nothing. On a warm cache
  the verdict says after how many turns a summary pays back: compact a warm
  context for room, not for cost.
- **The ⓘ panel plots the choices,** cost against the context after, with
  Tern's scatter chart.
- **Smolscan names your smol model and shows ceilings.** The model of omp's
  `smol` role picks the turns that Smolscan keeps, and a test found very
  different results by model. The sheet says which model that is and shows
  Smolscan's size and cost with **≤**. Simul never recommends Smolscan.
- **A cold card that omp does not compact gets a one-tap saving.** When a
  method with no model call costs less than sending as is, the verdict names
  it and a button takes it.
- When omp's own cold step is none of the sheet's choices (a local summary in
  your idle order), the sheet now shows it as omp's default. It used to mark
  nothing.
- The sheet opens in the middle of the pane on a Mac, as other sheets do.

## Changes in 0.401.1

- **`simul doctor` passes again with omp 19.6.0.** omp 19.6.0 keeps its
  daemon running after the omp that started it stops. The doctor's second
  launch then used the MCP server of the first launch and started none, so
  the doctor reported that the extension did not attach it. Each launch now
  has its own omp daemon, and the doctor stops that daemon after the launch.

## Changes in 0.401.0

- **The compaction sheet's sizes and prices now follow measured runs.** They
  come from 14,704 omp session files:
    - **Summary** leaves about 50K (61K for omp's local summary, 47K for a
      handoff), whatever the context was. Simul said 12% of it, so a 51K
      context showed "≈6K after".
    - **Shake** keeps about 42% and stops at omp's 64K target. Simul said 92%.
    - **Snapcompact** keeps about 49%, or about 32% on a context that stands
      on a summary.
    - **Smolscan**'s call reads at most 64K on the smol model, not the whole
      context.
- **A summary on a warm cache shows a price range.** Its read of the cache can
  miss: 78 of 175 calls on one model did. The low end is a read that hits.
- **A summary on a cold cache is priced as the provider bills it:** a cache
  write at the short-lived rate for the provider's summary, new text for
  omp's local one. Both counts used to differ between the two sheets.
- **The cold warning counts only the choices the sheet offers.** A cheaper
  send on another role no longer starts it; the sheet has had no roles since
  0.398.0.

## Changes in 0.400.2

- **See when a reply makes a worker report to you.** The crew card explains
  the change beside the quick replies. The note stays above the field while
  you type or when omp suggests a reply.

## Changes in 0.400.1

- **An alert time or a snooze no longer counts as a move.** These keep the
  agent in its lane: an alert time, a snooze outside Needs you, and taking a
  message back from omp's queue. If the agent then moves by itself, the open
  card follows it.
- **A dismissed card no longer takes the Idle cursor.**
- **Interrupt and send, and a command held for the turn's end, keep the card
  with the agent.** They no longer clear another member's move on the same
  crew card.
- **A failed restart no longer counts as a move.**

## Changes in 0.400.0

- **Your reply no longer takes the open card to Working.** After a reply, an
  answer or a send moves the agent to another lane, the next card of the old
  lane opens. This now also applies to a crew card, the last card of a lane,
  and an agent that starts work up to a minute after your send. An
  empty lane shows no open card. The lane toggle still lands on the agent.
- **An interrupt opens the next working card.** After **Interrupt and send**,
  the card stays with the agent while its turn stops and starts again.
- **A prompt you type in the agent's pane counts as yours.** If you jump to
  the pane with `⏎` and type a prompt there, the next card opens in Simul,
  as after a reply from the card.
- **The open card no longer waits in its old lane.** An agent that moves by
  itself takes its open card along at once, with no **Now Working** chip.
  The lane counts no longer lag behind.

## Changes in 0.399.3

- **Scroll through a long draft without moving the cursor.** In New agent,
  replies, dialog answers and quick actions, you can read from the first
  line to the last. Typing or moving the cursor brings it back into view.

## Changes in 0.399.2

- **Snapcompact after a summary no longer claims to grow the context.**
  0.398.1 said Snapcompact brings the summarised turns back. It does not: it
  draws the summary and the turns since as images, and omp refuses a result
  that does not shrink the context. The row is back with the other methods
  that make no model call. At or under 64K it shows no size.

## Changes in 0.399.1

- **A prompt typed in a worker's pane moves it only when its lead is really
  done.** A lead that started a new turn since it finished keeps the worker,
  and so does a lead that Simul could not see but that still runs. Messages
  your earlier **Leave crew** cancelled stay cancelled after the move. An omp
  started on 0.399.0 needs a restart for a typed prompt to move it.

## Changes in 0.399.0

- **A prompt typed in a worker's omp pane moves it to you.** When the lead
  finished with an idle worker or closed, a prompt you type in the worker's
  pane makes it report to you, as a reply from Simul does. The worker reads a
  note with your prompt. An omp started before this version needs a restart.
- **The member list fills the crew card.** It grows down to the reply field
  as its rows need, then scrolls, and its scrollbar shows on the phone too.
- **The lead stands apart from its workers.** In the member list, the
  workers' rows sit under the lead's row, indented, and the lead's row has an
  **×** too: Simul asks first, and the workers stay open. A thin rule sets the
  lead's tab apart from the workers' tabs.

## Changes in 0.398.1

- **The compaction sheet knows about an earlier summary.** After omp's summary,
  **Snapcompact** brings the summarised turns back as images, so the context
  can grow. The row now shows that size and sits under **More detail** when it
  grows. The sheet also shows the summary's sizes.
- **No recommendation for a small context.** At or under omp's 64K target the
  sheet recommends nothing and says why. Before your message, **Spotlight**
  and **Smolscan** are off there, and **Shake** says it drops only unused
  output.

## Changes in 0.398.0

- **One sheet for compaction.** **Compact context…** in a card's menu, and a
  tap on the context line of an open card, open the same sheet on the Mac and
  on the phone. Each row says what it keeps, what it costs and how large the
  context is after it.
- **One Summary row.** Simul picks the command: `/handoff` while the agent
  works, or on a warm cache when the provider has no server compaction;
  otherwise `/compact remote`. Text in the reply field goes with it as the
  focus.
- **Before your message.** On a cold agent the sheet shows what runs before
  your next send: omp's own method (marked **omp default**), Spotlight,
  Smolscan, Snapcompact, Shake, Summary or **Send as is**. A pick runs with
  your next send, and Simul cancels omp's own compaction for that send. The
  context line names what runs, for example `before send: smolscan`.
- The choices after omp's idle summary are in the same sheet. Role tabs, the
  role step and **Always follow the recommendation** are gone; the setting
  stays in **Settings › Replies**.

## Changes in 0.397.0

- **Crews no longer say "loose".** The member list shows **Land** only for a
  worker whose lead never took its report and did not use it. A worker whose
  lead closed has no **Lead closed** mark.
- **A reply moves a finished worker to you.** When the lead finished with an
  idle worker or closed, a message you send it from Simul makes it report to
  you, as **Leave crew** does. The reply field says so. A `/` command does not.
- **A removed folder shows as gone.** A folder with a minus takes the place of
  the project mark on the tab, the card and the reply field.

## Changes in 0.396.2

- **Tap the header dots to see crew members.** Only the member list shows
  loose workers and the option to ask their lead to land their work.
  The tabs fade at the right edge as you scroll sideways.

## Changes in 0.396.1

- **The crew tabs now keep the chevron on the right.** Tap it to see all
  member titles. The tabs take less height, and the × sits closer to the
  active name. Messages fade as they scroll under the tabs.

## Changes in 0.396.0

- **Settings › Replies › Idle compaction shows omp's idle method order.**
  The key to the card's cache line now names what omp does at each piece:
  the methods of its idle timer at the mark (for example **Server
  compaction**, 6 min before a one-hour cache goes cold) and the rest at
  cold, where omp runs them before your next send (for example **Smolscan**,
  else **Snapcompact**, else **Shake**). It also says that omp never
  compacts an idle OpenAI Codex agent.
- The cache line's mark follows omp 19.5's own plan for each agent's
  model. A model whose first usable method works on a cold cache (omp's
  default order, or a provider without server compaction) no longer shows a
  compaction mark that never comes. The mark's title, and the title of
  `compacts in 9m`, name the method.

## Changes in 0.395.0

- **Every command that a card sends ends from what omp does, not from what
  it says.** Simul's omp extension now reports the outcome of `/compact`
  with any method, `/btw`, `/switch`, a command omp does not know, code
  commands and continue. A new omp version that words these outcomes
  differently no longer leaves the card on its spinner until **Delivery not
  confirmed**.
- A refused compaction or side question shows after about 3 seconds. A
  `/switch` that omp refuses fails after about 3 seconds: the card checks
  that the model changed.
- A command that omp still holds when the wait ends (it waits for the turn)
  now shows as not confirmed, not as sent.
- omp 19.5.1 draws each card of an ask's deck as its own pip. Simul read a
  3-card deck as 1 card; it now reads all of them.

## Changes in 0.391.0

- **A handoff from a card ends from what omp does, not from what it says.**
  Simul's omp extension now reports each `/handoff`: started, done, or
  refused. The card moves to **Working** when omp starts the handoff and
  comes back when omp applies it, also beside a running turn. A new omp
  version that words its handoff differently no longer leaves the card on
  its spinner until **Delivery not confirmed**.
- A refused handoff still shows omp's reason when omp's pane shows one.
  Otherwise the card says that omp did not start the handoff. A refusal
  shows after about 3 seconds.
- A handoff that you cancel in the pane (Esc), or that fails after it
  starts, keeps the card in **Working** and shows as not confirmed after
  the wait (up to 5 minutes): omp does not report it.

## Changes in 0.387.0

- **The arrival banner shows everywhere.** When an agent enters **Needs
  you** and that lane is out of sight, a banner shows over the bottom row:
  in **Arena**, **Kit**, on a project page, and in another lane on the phone
  or in a narrow pane. Its point shows the control that opens **Needs
  you**, and a tap on it opens the card there. A wide window with the
  cursor in another lane shows the banner in the **Needs you** column. The
  banner never covers a reply field, **Find**, a sheet or an edit.
- **Settings › Alerts › Arrival banner** has three values: **Everywhere**
  (the default), **Needs you** (the lane only, as before) and **Off**. A
  banner that you had turned off stays off.
- **Tern's agent banners: Fallback is gone.** Since Tern 0.9.52, a waiting
  agent gets a card that stays until you answer it. With **Fallback**,
  these cards came and went each time you opened a field or a sheet. A
  saved **Fallback** now reads as **Hide**.
- **Recommended Tern settings in Settings › Alerts › Tern.** The group
  shows Tern's **Bring to the middle** (recommended: off) and **Needs
  attention notification** (recommended: on). A tap changes the setting in
  Tern. The install guide lists them too.

## Changes in 0.386.3

- **A restart no longer plays arrivals.** After **Restart idle agents that
  run an older omp**, each restarted agent keeps its card as it was. Its
  card gets no banner, no header sheen, no rail pip and no lane count pop.
  A turn that the agent ends after the restart arrives as usual.

## Changes in 0.384.0

- **Rewinds in omp 19.5 reach the card again.** omp 19.5 (Tern 0.9.52)
  rewinds inside the same session, so Simul's omp extension now reports
  each move of the session's branch. A rewind in omp's pane (Edit &
  resend, or the rewind page that `esc` twice opens) fills the card's
  field again and shows the "Rewound in omp's pane" mark. An omp that
  started before this update needs a restart.
- **No Undo for an omp 19.5 rewind on the card.** On the mark and beside
  _edited_, use omp's own Undo (the "Rewound … · Undo" notice in its
  pane) or its rewind page. With omp 19.4, Undo works as before.
- **The card follows omp's branch.** After a rewind in omp 19.5, the card
  shows only the text of the branch omp is on, never a reply from the
  branch it left.

## Changes in 0.383.0

- **Tern's needs-you cards for agents stay hidden on Simul.** Tern now
  shows an agent that waits on you (a question, an approval, a sign-in) as
  a card at the top right, not as a banner. With **Tern agent banners** at
  **Hide**, or at **Fallback** while Simul's own banner can show, Simul
  hides these cards while it has focus. Cards from plugins and failed
  shell commands still show. A card stays until you handle it, so it shows
  again when you leave Simul. Tern's Notification Center ⇧⌘I lists all
  cards.
- **Jump to next agent waiting for input is gone.** Use Tern's
  **Peek next waiting** ⇧⌘U (Ctrl+Alt+U) instead. It also goes to the
  agent that has waited longest first. A key binding to
  `plugin.simul.next-waiting` no longer does anything.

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

[Agents that message another host]: docs/install.md#agents-that-message-another-host
[Show agents on another host]: docs/install.md#show-agents-on-another-host
[Rewind to an earlier message]: docs/guide/replying.md#rewind-to-an-earlier-message
[Images from the inbox]: docs/guide/replying.md#images-from-the-inbox
