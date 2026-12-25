# Reply to an agent

Every card in the [Agents view](agents-view.md) has its own reply field, so you
can answer an agent without visiting its pane. Each card keeps its own draft,
and a mark shows which cards hold one. When a restart or a folder move gives
the agent a new pane, its draft goes with it. A message that waited to go
from the old pane does not go, and the card says why. What a send does depends
on the agent: a reply to an idle agent starts a turn, while a working agent
offers a choice of when the message lands. The draft stays in the field until
Simul confirms the send, or until omp takes the message into its queue.

A parked agent needs **Bring back** `b` before it takes a reply, and an exited
agent takes none. A question from omp shows as a [dialog](dialogs.md) on the
card; requests in a finished turn have [quick replies](reply-actions.md).

![A card with a draft in its reply field](../assets/screenshots/reply-draft.png)

## Quote into a reply

**Quote into reply** (`⌃⌥⌘q` in the global keys) puts text you are looking at
into an agent's own reply field as a Markdown quote, and the field takes the
focus. It takes the text from a review or from an omp chat.

In Tern's review, pick lines of the diff, then use the command, or right-click
them and choose **Quote into the agent’s reply**. Without picked lines, the
command quotes the line the review's cursor is on. The reply belongs to the
agent that [changed the file](agents-view.md#see-which-agent-changed-a-file);
Simul asks you when several did. The quote starts with the file and the line
numbers, followed by the lines in a code block of at most 4,000 characters. A
review that covers its tab moves to a tab of its own, so it stays open. Simul
reads the lines from the file only for unstaged changes. For staged changes, a
commit, a range or a branch, and when the file no longer matches the diff, the
quote has only the last picked line. Removed lines are named by their old
numbers. A Git block that is not a review gives Simul no text, so its quote has
only the file and the line numbers.

Outside a review, select up to 4,000 characters of text in an omp chat, then
use the command. With no chat selection, it opens Simul and inserts nothing.
A selection outside an omp chat does the same, and so does one from a surface
Simul does not recognise. Each agent keeps its own draft, so this never writes
into another agent's field. An agent that waits for an answer takes no quote
until you answer it, and a parked or exited agent takes none; Simul says so.

The quote stays in the field as a draft. It follows the same send rules as any other draft text.
Simul leaves Projects, a project page or Kit to show that field. When a sheet is
open, or an edit in Projects, that stays: the quote goes into the draft, and
Simul says so.

## Return in the reply field

**Reply** `⇥` puts the keys in the field, `⇧⏎` adds a line and `⌘⏎` sends.
Plain `⏎` follows [**Settings › Replies › Return key**](settings.md#replies):

- **Send** sends, and **New line** adds a line.
- **Auto** adds a line in a pane narrower than 65 columns or shorter than 25
  rows while a phone may be attached to Tern, and sends otherwise. An 80 × 24
  pane counts as small; a 65 × 25 pane does not.
- Under **Auto**, a pane that keeps a phone's size after Tern reports no phone
  sends again, since a phone that went away leaves its size behind.

You can scroll through a long draft without moving the cursor. When you
type or move the cursor, the field scrolls to show it again.

The field can close while you type, for example when the agent asks a question
or exits. The keys you then type do not act on a card, and the draft stays.
This lasts until you stop typing for a second, press `esc` or tap.

The other editor keys are on [Simul keys](../reference/keys.md#editor).

## Edit and resend a prompt

With omp, a pen sits beside the time under your own prompt. It puts the
prompt in the reply field, above any draft, and nothing reaches omp until
you send. While you edit, the prompt is outlined, the turn under it dims, and
a band says what the send takes out of the conversation: the prompt and its
reply, or the steps of a turn in progress, which then stops. Files that the
turn changed stay changed, and the band counts the file edits. It does not
count a message to another agent. A failed edit or write can have changed a
file all the same. After one, or in a long turn, the band can give no number:
it then says that file edits stay on disk. It does not count
changes that a shell command or a cell made. The field's ×,
`esc` or the pen again puts the field back as it was.
Text that you typed for a console does not go under the prompt: it waits in a
row above the field.

The field's send arrow (its tip reads **Rewind and send**, or **Stop, rewind
and send** for a working agent) runs
omp's own **Edit & resend**: omp rewinds to the point before the prompt and
keeps the first version as a branch of the session. Simul then sends your
edited text in its place, and the new prompt reads _edited_. The pen pulses
while omp rewinds. The pen hides while a send from the card is on its way or
waits in omp's queue, because omp drops its queue when it rewinds. To go
back to the first version, use omp's own **Undo**: the "Rewound … · Undo"
notice that omp shows in its pane right after the rewind, or omp's rewind
page (`esc` twice in omp), which keeps every version.

**Edit & resend** in omp's own pane, or a rewind from omp's rewind page, puts
the prompt in the card's empty field too, and a mark at the end of the card
says omp went back and keeps a copy. The prompt then sits in both fields and
stays linked: a send or a change in the pane empties the card's copy, and a
send from the card empties omp's field. An edit in the card makes the prompt
your draft. To undo the rewind, use omp's own **Undo** in its pane (the
"Rewound … · Undo" notice) or its rewind page. omp's Undo also takes the
prompt out of its field, and the card's unedited copy goes with it.

![A prompt being edited for a resend, with the band over the dimmed turn](../assets/screenshots/reply-rewind.png)

## Rewind to an earlier message

With omp, the rewind button beside the time under the prompt (or `w`) turns
the card into a rewind. The card's text shows your messages and omp's final
answer of each turn, with how many steps and file edits each turn took; no
thinking and no tool cards, so it opens at once on a long session. It holds
the newest 60 turns, the ones from before a compaction too. A message from
another agent shows on the left with its sender's name. It is not counted as
yours, and a rewind to it puts nothing in omp's composer or the reply field.
One row of controls takes the place of
the reply field. While the rewind is open, the card stays in its lane, also when a crew's workers start or stop. After you
answer or cancel a question, the button is beside the time under your answers.

When Tern has hibernated the agent, the rewind wakes it first and shows your
messages when omp is back.

The pick starts on the newest point, at the end of the card's text: omp's
last answer, the message of the turn that works, or the band of a compaction
that came after them. **Rewind here** is
off there when omp is at that point already. Tap a message or an answer to
move the pick there. The arrows in the row, or `j` and `k`, move it too. Messages and
answers show in full. The pick gets a dashed edge, and what the
rewind takes out dims. A dashed line at the pick says how many messages and
steps go, that a working turn stops, and how many file edits stay on disk
(without a number when an edit failed or still runs, or when the rewind does
not show all of them).

A compaction shows where it happened, as a band with how much context it
compacted and the summary's first goal. It is two points you can pick:

- **The band:** the rewind keeps the compaction, and omp goes on from its
  summary.
- **Before the compaction**, the line over the band: the rewind takes the
  compaction out, and omp gets the full context back. This line is not there
  when the answer just above the band is the same point.

**Rewind here** (or `⏎`) asks Simul's omp extension to rewind. For a message
of yours, omp goes back to the point before it, keeps the first version as a
branch, and puts the message in its composer, unless you typed a draft
there, which stays. The message waits in the card's reply field at once,
ready for an edit and a send, unless that field holds a draft of yours. For an answer, omp goes on from that answer.
If omp does not rewind, the card says why on the line at the pick. **×** at
the left of the row (or `esc`) or a tap on the card's header closes the
rewind.

After a rewind from the card, an undo button shows in the reply field, until
the agent's next turn or for 10 minutes. It returns omp to where it was,
once, and takes the message out of both fields. While omp rewinds, **Rewind here**
pulses; while omp undoes, a spinner shows in the field. The list button in the row (**Every step**, or
`p`) opens omp's own rewind page in Simul's place instead, with every step and
fork, for a rewind to a step inside a turn.

![The rewind on the card, with a message picked and what the rewind takes out dimmed](../assets/screenshots/reply-rewind-page.png)

![The rewind on the card on the phone](../assets/screenshots/phone-rewind-page.png)

## Send to a working agent

A working agent is in the middle of a turn, so the send button offers a choice
of when the message lands. **steer** and **after the turn** need omp. Another
agent, such as Claude Code, offers only **interrupt and send**, and shows no
quick actions while it works.

| Choice | Keys | What happens |
| --- | --- | --- |
| **steer** | `⌃1` or `⌘⏎` again | omp takes the message at its next step, after the running tool. With immediate interrupt mode, omp can put a running command in the background and take the message now. |
| **after the turn** | `⌃2` | omp queues the message under **After yield** and takes it when the turn ends. |
| **interrupt and send** | `⌃3` | Simul stops the turn, then sends. The stop symbol shows that your message waits. |

`esc` closes the choices and keeps the draft, and **×** cancels a pending
send. A waiting message goes as you edit it. To end the wait, empty the field
or select **×**. If the turn does not stop, the draft stays and the card says
`The turn did not stop`.

With the field empty, its send button is a stop: a tap interrupts the turn
at once, as `i` does. A stop within 0.7 seconds of a send from the same
field does nothing, because the stop takes the send button's place as the
field empties.

![The three ways to send to a working agent](../assets/screenshots/reply-modes.png)

### Queued messages

Messages waiting in omp show above the field: steers first, then follow-ups,
oldest first in each list. A row leaves when the message shows in the
transcript. omp gives back one message at a time: the last steer, else the
last follow-up. The pencil on that row takes the message out of omp's queue
and puts its text back in the field as your draft. It joins any text there,
and a text that waits stops waiting. A row that did not go has its own pencil,
and its warning comes back with the text. It waits while a send from the field
is on its way.

A card with no reply field, such as one that asks a question or is parked,
shows the messages omp does not hold, each with a copy button and **×**. When
the agent's pane closes, a notice names the newest of them, or the text you
typed for it and did not send.

Steers and follow-ups pass through omp's own field, so an image, video or
folded paste waiting there blocks them until you send or clear it in the pane.

## Images and long pastes

Attachments travel in the draft as numbered tokens, so the text stays
readable:

- `⌘V` with an image on the clipboard saves it and inserts a token with a
  thumbnail. An image file copied in Finder gets a token too, but Simul makes
  no copy: keep the file until you send. Simul previews PNG, JPEG, GIF
  and WebP. The phone has its own [image paste](phone.md#paste-an-image).
- `@` and a full path attaches that file, in any field. A path with spaces
  needs double quotes.
- Pasted text folds into a token when it has more than 10 lines or more than
  1,000 characters, as omp's own field does. Eleven short lines fold, and so
  does one line of 1,001 characters; exactly 10 lines of 1,000 characters in
  all stay as text.

A folded paste's tile shows its size and opening text, and chooses how it
goes: **Inline**, the default, sends the text, **Wrapped** puts it in
`<attachment>` tags and **File** sends the saved file's path. A dialog answer
always sends the text itself. Tern's **Allow paste?** keeps the line breaks
with either choice.

An intact image token reaches omp as an `@` mention of the file, and an intact
paste token goes the way its tile says. An edited token goes as plain text. A tap on an image's thumbnail, number or size opens
it larger in Tern's image viewer, also while you type; on the phone the
keyboard can go down. A cut or copy of a token puts the pasted text, or the
image's `@` mention, on the clipboard. When you select the text yourself and
the pasted text is over 16 KiB, the clipboard can get the path of its file. **×** on a tile removes it. The field's own **×** removes
only the words: the images and folded pastes stay, and a field with only
attachments has no **×**. A paste
Simul cannot save stays in the field as text; when Simul names a folder it
cannot save to, that folder must be yours and closed to other users. A saved
paste Simul cannot read when you send stops the send.

## Images from the inbox

Simul offers the images in its inbox folder. An image that another tool puts
in that folder appears as a chip inside the field: the newest image and, when
more than one waits, their count. Tap the chip to attach all of them, oldest
first. Simul never attaches an image by itself.

- The tap takes the files out of the inbox. Simul moves each one to the
  private folder where it keeps pasted images, and the field gets a token, the
  same as a pasted image. From then on the image is a pasted image: macOS
  clears that folder in time. A send waits for the take. When you move to
  another field first, the image goes to the card you tapped and a notice says
  so.
- If you remove an attached image with **×** on its thumbnail, Simul puts it
  back in the inbox, and the chip offers it again. After Simul reloads, an
  image you remove stays out of the inbox.
- The field with the chip is the new agent's message when that form is open.
  Else it is the reply that you type, else the open card's reply.
- An image whose file was last changed more than 30 minutes ago leaves the
  offer, and Simul moves it to the Trash.

The folder is `inbox` in Simul's export folder, next to the `attention.json`
file that [the bar item and the hotkey](bar-and-hotkey.md) read. By default
that is `~/.local/state/simul/inbox`, or `$XDG_STATE_HOME/simul/inbox`. The
`SIMUL_INBOX_DIR` environment variable names another folder. The folder must
be yours and a real folder, not a link. Simul reads only the regular files
directly in it: PNG, JPEG, GIF and WebP files whose names do not start with a
dot. It does not read subfolders or links, and does not touch other files.

### Feed the inbox

Any tool that puts image files in the folder can feed it: a screenshot tool, a
script, or a sync app. To prevent half-written images, write each file under a
name that starts with a dot, then rename it.

For example, to send images from an iPhone: share them to the Mac with
Taildrop (Tailscale's file sharing), and let a folder watcher (Hazel, a
Folder Action or a Hammerspoon `hs.pathwatcher`) move each new image from the
Taildrop folder into the inbox. Then tap the chip in the reply you type on
the phone.

## omp's guess

omp can guess your next message after each turn. Simul shows the guess in an
idle card's empty field: send it as it stands, or edit it into your draft.
An untouched guess disappears when the agent starts work.

When you clear a guess with **×**, the empty field shows it as a hint. The
button where the **×** was puts the hint in the field, as `⇥` does.

omp can also give up to four guesses, the most likely first:

```sh
omp config set composer.predictionAlternatives true
```

Then **×** on a guess shows the next guess as the hint, and **›** where the
send arrow was shows the guess after that. The button counts them, for
example `2/4`. After the last guess, it goes back to the first. On a Mac, `⇥`
on a guess in the field puts the next guess there, and `⇧⇥` puts the guess
before it there. Simul gets the other guesses through its omp extension, so
an omp session started before you updated Simul shows only the first one
until it restarts.

![The second of four guesses as the empty field's hint](../assets/screenshots/reply-guesses.png)

Each guess costs one more billed request over the whole conversation. omp makes
guesses by default. To stop them:

```sh
omp config set composer.predictions false
```

![omp's suggested reply in the reply field](../assets/screenshots/reply-guess.png)

## Commands

omp slash commands skip the delivery choices. While omp works on a command, a
[waiting mark](#what-the-reply-field-shows) in the reply field shows it. A
picker that omp opens runs in the pane, and the card names it. A command omp
does not know goes as a message, and the card says so.

| Command | What happens |
| --- | --- |
| `/switch NAME` | Changes this session's model. |
| `/model` | Opens the pane's model picker. Simul refuses `/model NAME`. |
| `/handoff` or `/compact handoff` | Prepares a summary in the same session while the response continues. The card can show `Handing off the context`, then a line such as `✦ handoff 640K→54K`. You can draft meanwhile. Send it when the handoff ends: Simul refuses it before that and does not send it for you. |
| `/compact` with another mode | Waits for the turn to end; **×** cancels the wait. The card shows when omp starts and applies the compaction. If omp does not start it within about 3 seconds, the card shows it as refused. |
| `?question` or `/btw question` | Asks a side question while the main turn continues. The **btw** box above the field shows the latest question and answer, also for questions asked in the pane. It can end **Cancelled**, **Stopped**, **Failed** or **No answer**. If omp does not start the question within about 3 seconds (another side question runs, or no model), the card shows it as refused. |

The card's right-click menu has the same [context and model
actions](../reference/menus.md#change-omps-context-or-model).

A message goes to the omp session that the card showed. If the agent moves to
another session first (`/new`, `/resume`), Simul does not send the message and
keeps it in the field. This includes a message or command that waits for the
turn to end. Simul can tell only when Tern names the pane's session file.

### Commands that run in the pane

In omp, a message that starts with `!` runs in the shell, and one that starts
with `$` or `$$` and a space runs Python. The first message of a new agent
runs at once. Simul warns before it sends such a reply, also a quick reply: the same text sent again confirms it, and an edit
clears the warning. A tap on the warning's amber mark takes it back. omp can
take a pasted prompt such as `$ git status` as a message.

## What the reply field shows

Simul shows the state of a send in the reply field, so nothing on the card
moves. The send arrow shows your text on its way. A mark in the field shows
the rest. When another message goes first, such as a quick reply, the arrow
stays still and a mark or the quick reply's button shows that message.

| In the field | What it means | A tap on it |
| --- | --- | --- |
| The send arrow breathes, as an arrow, a clock or a stop sign | Your text is on its way, omp holds it or it waits for the turn to end, or the turn stops first. When a step such as a compaction runs first, the arrow shows that step. Its tooltip says which. | Nothing. |
| A red mark in place of **×** | A send, a role change or the undo of a rewind did not go through. A bubble above the context line says why. | Closes the bubble and brings **×** back, with your text kept. |
| An amber mark in place of **×** | Simul asks before a send that may run code or arrive twice, or a rewind gave a message back without its images or left it in omp's field. A bubble above the context line says which. | Closes the bubble. Before code, it takes the warning back. After `Delivery not confirmed`, the next send still asks. |
| A spinner or another waiting mark | Simul wakes the agent, omp works on a command, or a command from the card's menu waits. The empty field shows the words, unless it offers omp's guess. | Shows or hides the words in a bubble. |

A mark can also keep what omp said after a command, and it works as a waiting
mark does. The bubble for **Waking the agent** opens by itself when the field
holds text or offers a guess. The bubble for a menu command that waits has **Do not run it**.
While you edit a prompt, **×** stays and the mark sits beside it. Messages that
omp holds in its queue keep their rows above the field.

## Check delivery

Simul confirms each send in the way the agent allows:

- An ordinary message to omp: omp says it took the text. Simul's omp
  extension reports this, so Simul does not read omp's screen.
- A command to omp: an outcome appears. Simul's omp extension reports what
  omp did with each command: `/handoff`, `/compact` with any method,
  `/btw`, `/switch`, a command omp does not know, and code. `/switch` to
  another model counts only when the model or its thinking level changes. Continue counts when the agent starts a new
  turn. The result does not depend on the words omp shows.
- Any other agent, or an omp that runs without Simul's extension: Tern typed
  the text. While Tern holds it for a pane that is not ready, the reply stays
  queued (Tern 1.0.2 or later).

A confirmed typed reply clears the draft if you have not changed it. Text that
you typed after the reply stays. A
[quick reply](reply-actions.md#quick-replies) leaves the draft alone. The
same text as your last send goes with one send. Resending a reply whose
delivery is uncertain asks first, because the message can arrive twice;
check the pane before you confirm. A quick reply beside such a draft goes with
one send, and the draft keeps its warning.
[Troubleshooting](../reference/troubleshooting.md#a-reply-shows-a-delivery-notice)
explains each delivery notice.
