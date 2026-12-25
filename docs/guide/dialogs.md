# Answer a dialog

With omp 19 or later, you can answer a dialog on the agent's card in the
[Agents view](agents-view.md), on the Mac or phone. Simul sends selector
picks at once. A form keeps edits on the card until you submit it.

Above the question, one line folds what the agent wrote since your last
answer. It shows how many messages there are and the first sentence of the
newest. Click or tap the line to read them, each with its time. When the
question has little context of its own, the agent's last message stays open
under the line.

![An open card with omp's question and options](../assets/screenshots/dialog-drawer.png)

## Choose an answer

- A selector sends your choice when you pick it.
- A form can have radio buttons or checkboxes. Pick a checked option again
  to clear it. **Submit** sends the answers.
- Answers that you have not sent stay on the card after Simul reloads, while
  the same question waits. A password field is not kept with them. When you
  submit, Simul holds the password until the answer has been sent.

![A question with several options checked](../assets/screenshots/dialog-checks.png)

## Approve a settings change

omp asks before an agent changes one of its settings (a `cfg://` write).
An omp extension can also ask you to pick an option or confirm a step. The
choice goes straight to omp so the agent can continue. These questions take
no note and no answer of your own.

## Approve a tool call

In approval mode, omp asks before an agent runs a tool. The card shows the
tool and the call as its pane shows them, for example a bash command.

- **Approve** and **Deny** decide this call.
- When omp offers more, such as **Approve bash for this session** or
  **Approve Directory**, those options follow. They approve later calls too.
  **Remember across sessions** changes the directory and file options so that
  they also hold in later sessions.
- **Show all** appears when omp shows only a summary of the call. It opens
  every detail, in the card and in the pane. With the keyboard, press `⇥`
  again after it: the options changed. omp cuts a long value there too,
  and says how much it left out.
- A closed card shows the first lines of a longer call. Open the card to read
  it all and answer.
- An answer goes only to the call the card showed. If omp asks about another
  call first, nothing goes and the card says so. A call that just appeared
  takes no answer for half a second.

Other questions follow the same rule. A tap drawn for an earlier question does
not answer the new one. A key in the first half second after a question takes
another's place does nothing. In both cases the card says so.

The card holds 6000 characters of what omp shows. When omp shows more, for
example after **Show all**, the card offers **Deny**, **Show less** and
**Answer in its pane**, but no **Approve**.

## Answer a command that waits for input

When omp runs a command in its console (a bash call with a terminal), the
command can wait for typed input, such as `Type 'overwrite' to proceed:`.
The card then shows `Console:` and the command, and the console's last
lines with the prompt last.

- With an omp that takes the answer for one console
  ([omp PR #23156](https://github.com/can1357/oh-my-pi/pull/23156)), the
  card shows a field. Type the answer and send it as you send a reply, or
  tap **Answer**: the text and a Return go to that console only. If the console closed or changed first, nothing
  goes, and the card says so.
- Text that was in the field before the console came stays a reply: it
  does not go to the console, also after you edit it. Text that you typed
  for the console does not go as a reply, also after an undo. To change which
  one the text is for, clear the field and type again. When such text waits in
  a row above the field, the row does not show the words.
- **Answer in its pane** goes to the agent's pane. With an older omp, type
  the answer there: the card does not type into the pane, because omp can
  close or minimize the console at any moment, and then the keys would go
  to omp's own field.
- The field shows what you type. Type a password in the pane.
- If omp minimized the console, the card shows **Show**. It opens that
  console in the pane again, and then the card shows its lines.

## Write your own answer

**Other…** or **Your own answer…** lets you answer in your own words.
Simul keeps the text on the card until you submit the form. See
[Images and long pastes](replying.md#images-and-long-pastes) for paste rules.

A reply that you typed before you opened such a field, a note or **Other…**
does not become the answer. After the question, it shows above the reply field
as **Not sent: set aside for a question**, with its images. Put it back in the
field or drop it there. While a reply is still on its way, the field does not
open: tap it again when the reply has gone. Such a field also ends an edit of a
sent message that you have not sent: the edited text and your earlier reply
both wait there.

omp can also open its field from its pane, over the reply that you were typing.
**Back to the options** or `esc` then keeps what the field holds, as such a
row, also when you changed it there. Only text that you typed into the field
while it was empty goes.

![The field for your own answer](../assets/screenshots/dialog-own.png)

## Add a note to an option

omp sends a note only with the option it belongs to. In a form, the option
and its note stay on the card until **Submit**.

- The option's pencil or **Add a note** in its menu opens the note field.
- **Note**, when available, can use the highlighted or last touched option.
- Adding a note to a checkbox can also check it.
- If you pick an option while typing, Simul keeps the text before it picks
  the option. The editor's back button, when available, leaves without
  adding the note.

![A note under its option](../assets/screenshots/dialog-note.png)

## Review and submit

In a form, Simul keeps local edits and uses the pane's values for fields you
do not change.
**Submit** checks the answers before sending the form. If a required answer
is missing or a value is invalid, Simul marks the field.
Your correction stays on the card for the next **Submit**.

Simul can fold the card and open the next one while omp takes an answer
that ends a dialog. If another question follows instead, a spinner marks
an answer that still needs confirmation. Outside a form submission, Simul
checks delivery as follows:

- Simul confirms the answer if the dialog closes or changes. Changes include
  a different question, option picks or notes, field values, or a new deck
  card.
- A newer answer to the same pane confirms the earlier one, even if quick
  answers bring the original question back between checks.
- If the dialog stays the same for 5 seconds, Simul reports
  `omp did not take the answer`. For a tool call, it says that omp still
  asks, because a second, equal call can wait.

For a form submission, Simul gives omp 20 seconds to take the answers.
If it still waits after that, it reports `omp did not take the answers in time`.

If omp refuses an answer or form, the card or dock gives the reason. A
folded card can reopen with the reason.

## Swipe through a deck

An omp deck shows one yes-or-no question at a time. Each choice moves to
the next card or the tally. The count shows your place, for example `2 of 5`.

On a phone, the card takes the whole lane once you enter the deck: tap in
the card's text or deck, or answer. The headers of the cards above and below
it slide away. Until then the other cards stay, so you can pass through them
by their headers. Each time you enter and after each answer, the card glides
to the top of the deck once. The deck's card then shrinks or grows so that
the question, the card, its buttons and **Submit** all fit on the screen. A
card with more text grows to show all of it, and you scroll down to the
buttons. The text above the deck is one scroll up.
After the last card's answer the card scrolls down to **Submit**. When the
deck ends, the other cards come back.

- A right swipe answers yes and a left swipe answers no.
- Use the skip button to skip a card. An upward swipe scrolls Simul.
- The deck also takes `⌃1` for yes, `⌃2` for no and `⌃3` to skip.
- Undo returns to the previous card and takes back your last answer. You
  can tap it again at once to go back more cards: each tap goes without a
  wait for the one before it. Undo fades in place until the card shows the
  result.
- **Start over** takes back every answer and shows the first card again.
  It shows after your first answer. On the Mac, `⇧⌫` does the same.
- **Submit** sends the answers from the tally or earlier. An early
  submission counts all remaining cards as skipped.

![A deck card with its buttons](../assets/screenshots/dialog-deck.png)

## Hide or reopen a question

**Hide** folds the question on the card only. The question stays open in
omp. **Show** reopens it on the card. **Cancel** tells the agent you
cancelled the question.

When you cancel a question, omp ends the agent's turn. The card stays in
Needs you. Under what the agent said, a dashed box headed
**Question cancelled** shows the question and its options, except for a
cancelled deck. Reply in the
field to answer it in your own words.

## Answer in the pane

If Simul can read the question but not its controls, the card shows the
question as text. Press Enter to open the agent's pane and answer there.
If Simul cannot read the question either, the card says **Answer in its pane**.
For an omp agent, the text above that button can be the agent's last reply.

If the question changes before you answer, Simul does not send the answer
and shows the reason on the card or in the dock.

See [Known limits](../reference/limits.md#replies-and-dialogs) for large
dialogs and pictures in forms, and
[Simul keys](../reference/keys.md#a-dialog-with-the-keys) for dialog shortcuts.
