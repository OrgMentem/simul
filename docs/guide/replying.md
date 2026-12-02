# Reply to an agent

Open the card of an idle or working agent. If omp is waiting for an answer
in a dialog, [answer the dialog](dialogs.md) instead. An exited or parked agent cannot take a reply.

1. Click the reply field or press `⇥` to type.
2. Enter your message. Use `⇧⏎` for a new line or **×** to empty the field.
3. Press `⌘⏎` or choose **Send**. For plain Return, see [**Settings → Replies → Return key**](settings.md#replies).

Each agent keeps its own draft when you move to another card. A mark on the card shows it has a draft.

![A card with a draft in its reply field](../assets/screenshots/reply-draft.png)

## Paste an image

Paste an image from the Mac's clipboard to add it to a message. For the phone, see [Paste an image](phone.md#paste-an-image).

1. Copy an image to the Mac's clipboard.
2. Click the reply field or the new agent's message field. The cursor appears in the field.
3. Press `⌘V`. If Simul saves the image, a numbered token appears. Simul shows a matching thumbnail when it can preview the image.

Simul can preview PNG, JPEG, GIF and WebP images. Simul sends an intact token as an `@` mention of the file. omp attaches the image.
A broken token goes as text.
To remove the image, choose **×** on its thumbnail. A form answer can show an image token without attaching the image.

If the dock says `The Mac's clipboard holds no image`, Simul could not get a supported image from the Mac's clipboard.
Copy the image again on the Mac.
If Simul names a folder where it cannot save the image, check that you own the folder and only you can use it.
You can attach an image file instead.

### Attach an image file

Use the full path to attach an image file:

1. Type `@` at the start of a word.
2. Type the full path immediately after the `@`. Simul shows a thumbnail if it can preview the file.

Put double quotes around the path if it contains spaces.

You can also paste an image file from Finder:

1. Copy the image file in Finder.
2. Paste it into the reply field or the new agent's message field. Simul inserts a numbered token and shows a thumbnail if it can preview the file.

## Paste a long text

Paste text to see it in the field or as a numbered token.

1. Paste the text into the reply field, a dialog answer or the new agent's message field.

    Simul uses a numbered token for more than 10 lines or more than 1,000 characters if it can save the text.
    The token appears at once if Tern does not ask.
    A dialog answer sends the text itself and shows no tile. In a reply or new agent's message, the tile shows the token's number, size and opening text.

2. If Tern asks **Allow paste?**, choose **Paste Anyway** or **Sanitize and Paste**. Both choices keep the line breaks.

3. If you see a tile, choose how to send the paste:
    - **Inline** sends the text itself. Simul selects this choice when you paste.
    - **Wrapped** puts the text in `<attachment>` tags.
    - **File** sends the file's path.

To remove the paste, choose **×** on its tile. A token that no longer names a paste goes as plain text.
If Simul cannot save the file, it keeps the text in the field and shows a notice.
See [Known limits](../reference/limits.md#display-and-alerts) for paste limits.

## omp's guess

With `composer.predictions` on in omp, an idle agent can suggest your next message.
When both fields are empty, the card shows the guess in muted italics inside a dashed field.

- Send the guess as it stands with **Send** or `⌘⏎`.
- Edit it or add to it to make it your draft. It then looks like ordinary text.
- Clear the field to reject the guess. It stays visible as a hint; press `⇥` to put it back.

Clearing your own draft also leaves the guess as a hint. A new guess can fill the empty field.
An untouched guess follows omp and disappears when the agent starts work. The card omits guesses longer than 600 characters.

![omp's suggested reply in the dashed field](../assets/screenshots/reply-guess.png)

## Send to a working agent

Type the message and choose **Send**. For ordinary text, three ways to send it take the place of the send button.
They use omp's own words, and a held send keeps the same word:

| Choice | Keys | What omp does |
| --- | --- | --- |
| **steer** | `⌃1` or `⌘⏎` again | Takes the message at the next step, after the running tool. With omp's immediate interrupt mode, omp puts a running command in the background and takes the message now. |
| **after the turn** | `⌃2` | Adds a follow-up under **After yield**. omp takes it when the turn ends. |
| **interrupt and send** | `⌃3` | Stops the turn and its running tool, then sends your text as the next prompt. Choose **×** to cancel the pending send. |

To change the text first, edit it or tap in the field: the choice closes and the send button comes back.
On the Mac, `esc` also closes it. **×** clears the text.

![The three ways to send to a working agent](../assets/screenshots/reply-modes.png)

While omp stops the turn, the send button shows a stop symbol. If the turn still runs after 30 seconds,
the card says `The turn did not stop` and keeps your text. If the agent finishes before it receives a steer or follow-up, it takes a plain prompt.

Steers and follow-ups preserve text in omp's own field. If that field holds an image, video, or folded paste,
send or clear the attachment in the pane before trying again. An idle agent also keeps its typed text;
if its field holds an attachment, look in omp's recall for the previous contents.

### The working agent's queue

A queued message appears above the field, and the field empties for your next message.
The send also leaves the field, so lane and card keys work at once without `esc`.
On the phone the keyboard goes down. Press `⇥` or tap the field to type again.
**steer** rows come first, then **after the turn** rows, oldest first in each group.
A row leaves when its text appears in the transcript. Use the pencil on the available row to bring its text back for editing.
If a row fails, it shows the reason and offers **×** to dismiss it.

The card shows send results and warnings above the reply field; only the three ways to send appear below it.

## Slash commands

A message starting with `/name` runs through omp's composer, even during a turn.
It skips the steer and follow-up choices. The card shows words only for a failure or for something you must know or do:

| What omp shows | What the card shows |
| --- | --- |
| Omp works on the command | A send glyph that pulses above the field. Hover it for omp's progress, such as `Compacting context in the background…`. |
| Success | The glyph goes. The change shows where it lives: after a compaction the context line says, for example, `✦ handoff 66K→10K` until the next prompt; after `/switch` the context line shows `temporary` and the new model. |
| Warning or error | omp's words in red. Your text stays in the field. |
| Picker or another screen | For example, `omp opened Models in its pane`. Use the picker there. |
| Unknown command | `omp has no /name command: it sent the text to the model`. |
| Another text from omp | omp's words, in grey. |
| No result in the wait | `omp showed no result`. The command comes back to an empty field. |

A grey line stays above the field until you edit the field or send again, or until a new prompt starts a turn.
That prompt can also come from omp's own pane or from another agent.

`/handoff` and `/compact handoff` prepare a summary in the same session while the current response continues.
A card that was waiting for you moves to the working lane once omp shows that the handoff started, and shows `Handing off the context`.
You can write your next message in the field meanwhile. Send it after the handoff ends: Simul does not send it for you.
When the handoff ends, the card comes back to the queue, and its context line shows the sizes, for example `✦ handoff 640K→54K`.
Other compaction modes wait under **after the turn**; choose **×** to cancel.
The card waits up to five minutes for a context command, or 30 seconds for other commands.

Use `/switch NAME` to change this session's model. Simul refuses `/model NAME`; `/model` alone opens the picker.
See [Right-click menus](../reference/menus.md#change-omps-context-or-model) for context and model actions.
If a closed card shows a red percentage, open it to hand off context.

### Ask a side question

On an omp card, type `?question` or `/btw question` and send it. The agent can keep working on the main turn.
The card clears your draft once omp shows the question. If omp refuses it, your draft stays.
A bare `?`, a selected reply option, or a message to another agent keeps its literal text.

Look above the reply field for the `btw` box. It shows your newest question and the answer as omp writes it.
Questions from the pane appear here too. A follow-up shows the latest exchange for that topic.
A spinner means omp is still writing. The box can also say `cancelled`, `stopped`, `failed` or `No answer`.

Choose **×** to dismiss the box. A question unchanged for an hour disappears on its own.
Sending another reply from the card closes omp's BTW history sheet in its pane without stopping the side answer.

## Marks on a reply

On a finished turn, a mark shows where the agent asks you to decide, answer or act.
Enable [**Settings → Replies → Ask marks**](settings.md#replies) to see marks.
They need the [classifier](../decides/index.md); a turn that uses phrase rules has no marks.

--8<-- "docs/assets/diagrams/marks.svg"

| Request | When its words match the reply | When they do not |
| --- | --- | --- |
| Ask: a decision, question or sign-in | A highlight; numbers distinguish two or more asks. | Look in the ask tray. |
| Step: something to check, run, change, use or send | An underline without a number. | Type your answer in the field. |
| Wait | No mark. | No control. |

Marks use the palette in [**Settings → Display → Palette**](settings.md#display). They can appear in a list, quote or table cell.
A mark cannot span blocks or table cells, overlap an earlier mark, or appear in a code block.
Double-clicking marked reply text does not jump to the agent.

![A reply with marked requests](../assets/screenshots/ask-marks.png)

### Answer a mark

Select a mark to open its answers. A star identifies the agent's recommendation.
Unlike a quick reply, choosing an answer here writes a line in your draft. Nothing goes until you send it.

| Request | Answers in the pop-out |
| --- | --- |
| Yes or no | **Yes**, **No**, **Write**. |
| Choose one option | Each option, then **Write**. With no recommendation, you also get **Your call** and **Advise me**. |
| Choose several | Toggle the options you want or choose **Write**. |
| Open decision | **Write**, **Your call**, **Later**. |
| Question | **Write**, **Later**, or **Your call** if the agent could find out itself. |
| Sign-in | **Done** or **Later**. |
| Step | **Problem…** starts a `problem: ` line. **You do it** appears if the agent could do the step itself. |

![Options for a marked decision](../assets/screenshots/ask-options.png)

Use the arrows to move between marked asks. After an answer, the pop-out moves to the next unanswered marked ask.
After a step, it closes. Use **×** or `esc` to close it yourself. An answered mark turns green and shows your answer.

For two or more asks, the round button counts unanswered asks. It shows a check when you have answered them all.
Select it to open or fold the tray. The tray lists asks without marks. **Next unanswered ›** opens the first unanswered marked ask.
**Your call on the rest** uses the recommendation for each unanswered ask, or delegates the choice when there is no recommendation.

![The ask tray above the quick replies](../assets/screenshots/ask-bubble.png)

### Read the draft before sending

The field keeps one line per answer in the agent's order, then your own lines. For example:

```
Restart the mail daemon on the Mac: problem: it asks for a password
1. Give the account name for the rules: mail@example.com
2. “Should the new rules replace the old ones or sit beside them?”: yes
```

A yes-or-no answer quotes the question. Other lines name the request. Multiple selections share a line, separated by commas.
Only asks get numbers, and only when there are at least two. **Write** puts the cursor at the end of the line.
An empty answer does not count. Edit the lines directly to change your answers. They survive a reload.

## Quick replies

Quick replies send without replacing your draft. On a card that is not working, `⌃1` to `⌃4` send the first four
configured actions, even while you type. The shortcuts never select an option or send **done**.
Change the buttons, their order, their prompts and when they appear in [**Settings → Replies → Quick actions**](settings.md#quick-actions).

--8<-- "docs/assets/diagrams/quick.svg"

| Default action | When it appears | What it sends |
| --- | --- | --- |
| **yes** | One plain yes-or-no ask | `yes` |
| **no** | Same | “No, do not do that. Tell me in two sentences what you would do instead.” |
| **decide** | One choice without a recommendation, an open question, or several asks, unless one is a sign-in | “You decide: use your best judgement on each question, go ahead, and tell me what you chose.” |
| **advise** | One choice without a recommendation | Asks for a recommendation and its reason, then asks the agent to wait for your choice. |
| **retry** | The turn failed | `/retry` |
| **unblock** | Failed turn or blocked to-do | Asks the agent to diagnose the blocker and try another way. |
| **keep going** | No asks, but steps or waits | Asks the agent to continue outstanding work and work through ordinary errors. |
| **review** | A report with no requests | Asks the agent to have a subagent review the change, fix real findings and review again. |
| **show** | A report with no requests | Asks the agent to show the change where you can see it, such as a preview or screenshots in the chat, and to tell you what to check. |
| **ship** | A report with no requests, or no asks but steps or waits | “Ship it: commit this work and release it the way this project does.” |
| **next?** | A report with no requests | Asks what else to improve and what to do next: the best options by value, with a recommendation and a brief reason. |
| **explain** | A reply of at least 560 characters | A `/btw` explanation for someone who has not seen the agent's work. |
| **hand off** | Context at 60% or more | `/handoff` |
| **status** | Working | A `/btw` question about current and remaining work. |
| **wrap up** | Working | A steer to finish the current step, stop and give a short recap. |
| **test** | Working | A follow-up to run the tests and fix failures before reporting. |
| **continue** | Any finished turn | `.` |
| **recap** | Any finished turn | A `/btw` recap of findings, work and next steps. |

**continue** and **recap** come last, so `⌃1` sends the action that fits the card.

omp treats a lone `c` or `.` as “continue” without adding a message to the transcript.
The card shows the agent working again when work resumes. **After the turn** queues it instead. Other agents get the literal text.

### Answer buttons

On a classified turn, one ask gets the buttons below, even if the reply also contains steps.
With only steps or waits, the bar offers **keep going** and **ship**; a report with no requests gets **review**, **show**, **ship** and **next?**. With multiple asks, the bar offers **decide** unless one is a sign-in; use the ask tray to answer each one.
Every button on the bar sends. The round ask button at its right end is the only one that opens a picker: the ask tray, or the pop-out of a marked request. Its face counts the open asks.

| One ask | What the bar offers |
| --- | --- |
| Yes or no | **yes**, **no**. |
| Pick one option | Each option sends its own words immediately. A star marks the recommendation. With no recommendation, the bar also offers **decide** and **advise**. |
| Pick one, no options listed | **decide**, **advise**. |
| Pick several | **decide**. The round ask button opens the toggles; review the draft before sending. |
| Open question | **decide**, or type in the field. Its hint tells you what the agent asks. |
| Sign-in | **done** sends “Done, I signed in.” immediately. |

If the question or its options change, the old option or **done** sends nothing, even after a cold-cache warning.
With phrase rules or a signal, a question gets **yes** and **no**; an offer gets **keep going** and **ship**; a report gets **review**, **show**, **ship** and **next?**.
A failure gets **retry** and **unblock**; a blocked to-do gets **unblock**.

## Receipt states

| State | Meaning |
| --- | --- |
| `sending` | Simul took the send. |
| `queued` | Tern accepted the text for delivery. |
| `confirming` | Simul waits for the text to appear in omp's transcript. |
| `sent` | omp shows the text, or Tern accepted it for another agent. A typed reply clears; a quick reply leaves the draft alone. |
| `Not sent: …` | Simul sent nothing, and the line says why: `the agent is gone`, `its state changed` (its state, or when that state began, is not what the card showed), `its session changed`, `its directory changed`, `the agent is working`, `answer in its pane`. `the agent changed` alone means the card now belongs to a different agent. |
| `Not sent: omp put it back in its composer` | omp returned the queued text to its field. |
| `not delivered: …` | Tern reported a delivery error or omp refused the prompt. Read the reason. |
| `Delivery not confirmed` | The text did not appear after 60 seconds without work. The draft stays; Simul does not retry. |

For ordinary sends, the send icon pulses, then rises and fades. A quick reply pulses and flashes on its button instead.
With reduced motion, the send icon dims, then disappears. A keyboard shortcut with its button hidden shows a line of text instead.
A send to a needs-you agent folds its card and opens the next one. A refusal brings back the card, draft and reason.
If you are still on the card the send opened and have typed nothing there, a refusal opens the failed card again.
Otherwise, if its card is off screen, the dock names the agent and the reason.

If you repeat your last text, the first send asks you to confirm. Send again only if you want a second copy.
After unconfirmed delivery, the card warns that the text may have arrived. A quick reply can repeat after the next turn.

### Commands that run in the pane

omp runs text starting with `!` as a shell command. It treats `$ ` as Python, except for a pasted shell prompt
such as `$ git status`, which it sends as a message. Check the warning before sending again: **the second send runs the command**.
This also applies to quick replies. Editing the text clears the warning. If the card is off screen, look in the dock.
The send glyph goes when omp shows the run. If another command prevents it, the card gives omp's reason.
