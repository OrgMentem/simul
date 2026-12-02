# Reply to an agent

Open an agent's card in the [Agents view](agents-view.md) to reply. [Answer a dialog](dialogs.md) if omp waits for input.
Bring back a parked agent before replying. An exited agent cannot take a reply.

1. Select the reply field or press `⇥`. The field takes the keys.
2. Type your message. Use `⇧⏎` for a new line.
3. Choose the send button or press `⌘⏎`. An idle agent takes a new prompt. A working card can [offer delivery choices](#send-to-a-working-agent).

Each card keeps its draft. A mark shows which cards have drafts. Choose **×** to clear the field.
For plain Return, see [**Settings → Replies → Return key**](settings.md#replies).
See [Marks and quick replies](reply-actions.md) to answer requests in the reply.

![A card with a draft in its reply field](../assets/screenshots/reply-draft.png)

## Paste an image

*Mac only.*

Paste an image from the Mac's clipboard to add it to a message.
For the phone, see [Paste an image](phone.md#paste-an-image).

1. Copy an image to the Mac's clipboard. The image is ready to paste.
2. Click the reply field or the new agent's message field. The cursor appears in the field.
3. Press `⌘V`. If Simul saves the image, a numbered token appears. Simul shows a matching thumbnail when it can preview the image.

Simul can preview PNG, JPEG, GIF and WebP images. Simul sends an intact token as an `@` mention of the file. omp attaches the image.
A broken token goes as text.
To remove the image, choose **×** on its thumbnail. A form answer can show an image token without attaching the image.

If the dock says `The Mac's clipboard holds no image`, Simul could not get a supported image from the Mac's clipboard.
Copy the image again on the Mac.
If Simul names a folder where it cannot save the image, check that you own the folder and only you can use it.
You can [attach an image file](#attach-an-image-file) instead.

## Attach an image file

Type the image's full path in the field to attach the file.

1. Type `@` at the start of a word. This starts the file mention.
2. Type the full path immediately after the `@`. Simul shows a thumbnail if it can preview the file.

Put double quotes around the path if it contains spaces.

### Copy an image file from Finder

*Mac only.*

Attach an image from Finder without typing its path.

1. Copy the image file in Finder. The file is ready to paste.
2. Paste it into the reply field or the new agent's message field. Simul inserts a numbered token.

Simul shows a thumbnail if it can preview the file.

## Paste a long text

Paste text to see it in the field or as a numbered token.

1. Paste the text into the reply field, a dialog answer or the new agent's message field.

    Simul uses a numbered token for more than 10 lines or more than 1,000 characters if it can save the text.
    The token appears at once if Tern does not ask.
    A dialog answer sends the text itself and shows no tile.
    In a reply or new agent's message, the tile shows the token's number, size and opening text.

2. If Tern asks **Allow paste?**, choose **Paste Anyway** or **Sanitize and Paste**. Both choices keep the line breaks.

3. If you see a tile, choose how to send the paste:
    - **Inline** sends the text itself. Simul selects this choice when you paste.
    - **Wrapped** puts the text in `<attachment>` tags.
    - **File** sends the file's path.

To remove the paste, choose **×** on its tile. A token Simul does not recognise goes as plain text.
If Simul cannot read a saved paste it needs to send, it stops the send. Paste the text again.
If Simul cannot save the file, it keeps the text in the field and shows a notice.
See [Known limits](../reference/limits.md#display-and-alerts) for paste limits.

## omp's guess

*Needs omp.*

Turn on `composer.predictions` in omp to see its guess in the empty field of an idle card.
Send the guess as it stands or edit it to make it your draft.
Clear the field to leave the guess as a hint. Press `⇥` to put it back.
An untouched guess disappears when the agent starts work.

![omp's suggested reply in the reply field](../assets/screenshots/reply-guess.png)

## Send to a working agent

On a working card, you can choose when to send an ordinary message. **steer** and **after the turn** need omp.

1. Choose the send button. The card shows the delivery choices.
2. Choose a method. Simul handles the message as shown in the table.

| Choice | Keys | What happens |
| --- | --- | --- |
| **steer** | `⌃1` or `⌘⏎` again | omp takes the message at its next step, after the running tool. With immediate interrupt mode, omp can put a running command in the background and take the message now. |
| **after the turn** | `⌃2` | omp queues the message under **After yield** and takes it when the turn ends. |
| **interrupt and send** | `⌃3` | Simul stops the turn before sending your message. The stop symbol shows that your message waits. |

Select the field or press `esc` to close the choices. Choose **×** to cancel the pending send.
`The turn did not stop` means Simul kept your draft. If the turn ends meanwhile, omp can take a plain message.

![The three ways to send to a working agent](../assets/screenshots/reply-modes.png)

### Edit a queued message

*Needs omp.*

Read queued messages above the reply field. You can type another draft. Steers come first, then follow-ups, oldest first in each list.

1. Choose the pencil on the available row. Simul puts its text back in the field.
2. Edit the text in the field. It becomes your draft.

A row leaves when omp shows the message in the transcript. Read any failure reason, or choose **×** to clear it.
Steers and follow-ups keep text in omp's field. Send or clear an image, video or folded paste there before trying again.
An idle omp also keeps its typed text. Check omp's recall for any attachment it held.

## Slash commands

*Needs omp.*

Send `/switch NAME` from the reply field to change this session's model. `/model` opens the pane's picker. Simul refuses `/model NAME`.

Slash commands skip the delivery choices. Some run alongside the turn. Other compaction modes wait under **after the turn**. Choose **×** to cancel that wait.

Hover over the send icon for progress. If omp opens a picker, the card names it. Use it in the pane.
The card tells you if omp sends an unknown command as a message.

### Hand off the context

*Needs omp.*

Send `/handoff` or `/compact handoff` to prepare a summary in the same session while the response continues.
The card can move to **Working** and show `Handing off the context`.
At the end, the context line can show `✦ handoff 640K→54K`.
You can draft your next message during the handoff. Send it after the handoff ends.
See [Right-click menus](../reference/menus.md#change-omps-context-or-model) for context and model actions.

### Ask a side question

*Needs omp.*

Send `?question` or `/btw question` from the reply field to ask a side question. The main turn can continue.
Look for the latest question and answer in the **btw** box above the field. Questions from the pane appear there too.

A spinner means omp is still writing. The box can show **Cancelled**, **Stopped**, **Failed** or **No answer**.
Choose **×** to close the box.

## Check delivery

Read send warnings above the reply field. For an ordinary message, Simul checks the omp transcript for the text. For other agents, it checks that Tern accepted it.
For an omp command, Simul looks for an outcome.
If a typed reply succeeds, Simul clears it if you have not changed it. A [quick reply](reply-actions.md#quick-replies) normally keeps the draft.

| Notice | What it means |
| --- | --- |
| `Not sent: …` | Simul did not send the reply. Read the reason. |
| `Not sent: omp put it back in its composer` | omp moved the queued text back to its own field. Check that field. |
| `Not delivered: …` | Tern reported a delivery error or omp refused the reply. Read the reason. |
| `Delivery not confirmed` | Simul could not confirm delivery or, for a command, its outcome. Simul keeps the draft and does not retry. |

Simul asks for confirmation if you repeat your last ordinary typed reply or if delivery was uncertain.
Check the pane before sending again. The message can arrive twice.
On refusal, Simul can reopen the card or show the agent's name and reason in the dock.

### Commands that run in the pane

*Needs omp.*

Simul warns you about shell commands that start with `!` and Python that starts with `$` or `$$` followed by a space.
This also applies to quick replies. Editing clears the warning.

1. Read the warning. It tells you what omp can run.
2. Send the same text again to confirm. A working card can show delivery choices for a typed command.
3. If the card asks, choose a [delivery method](#send-to-a-working-agent). Simul starts the send.

omp can send a pasted shell prompt such as `$ git status` as a message.
