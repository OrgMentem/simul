# Answer a dialog

With omp 19 or later, you can answer an agent's question on its card in the
[Agents view](agents-view.md), on the Mac or phone. For a form, a deck or a
tool approval, Simul's omp extension gives the card the question itself. A form
or a deck stays on the card until **Submit** and goes to omp as one answer.
omp shows the question in its pane too, and the first answer wins.
[Other questions](#questions-answered-through-the-pane) go through the pane.

![An open card with omp's question and options](../assets/screenshots/dialog-drawer.png)

## Choose an answer

- A selector sends your choice when you pick it.
- A form can have radio buttons, checkboxes and text fields. Pick a checked
  checkbox again to clear it. **Submit** sends the answers.
- Answers that you have not sent stay on the card after Simul reloads, while
  the same question waits. A password is not kept with them.

![A question with several options checked](../assets/screenshots/dialog-checks.png)

## Write your own answer

**Other…** or **Your own answer…** lets you answer in your own words. See
[Images and long pastes](replying.md#images-and-long-pastes) for paste rules.

A reply that you typed before is back in the reply field after the question.
**Back to the options** or `esc` drops only what you typed for the question.
If the question ends first, that text waits in a row above the reply field:
**Not sent: typed for a question**. Copy it, put it back in the field, or drop
it. A password never waits there.

![The field for your own answer](../assets/screenshots/dialog-own.png)

## Add a note to an option

omp sends a note with the option it belongs to. In a form, the note stays on
the card until **Submit**.

- An option's pencil or **Add a note** in its menu opens the note field.
- Adding a note to a checkbox can also check it.

![A note under its option](../assets/screenshots/dialog-note.png)

## Review and submit

The card starts from the form's preset answers, not from what you entered in
the pane. **Submit** joins the two sides:

- What you set on the card goes to omp, also when it equals the preset answer.
  In a group of checkboxes, this holds for each checkbox.
- omp sends checkbox values and **Other** text in one list. Sometimes the
  same list can mean either a tick or matching text in **Other**. Simul
  counts it as a tick. If you also edit **Other** on the card, Simul sends
  the whole group from the card instead. To send both a tick and matching
  text, enter both on the same side.
- Everything else stays as the pane has it.
- When the pane had a part in the answer, Simul says
  `Sent with the pane's answer to:` and names the questions.
- When your answer took the place of another one in the pane, Simul says
  `Replaced the pane's answer to:` and names them.

If a required answer is missing or a value is invalid, the first **Submit**
sends nothing and marks the field. A second **Submit** sends the form as it is,
as in omp. If you change an answer first, Simul checks the form again. An
empty required field says that the pane can have an answer, because the card
does not show what the pane holds.

After **Submit**, omp confirms the answer or Simul says what happened:

- If you answered in the pane first, that answer stands. Simul says
  `Not answered: its pane answered it first`.
- If omp refuses the answer, Simul gives the reason. The answers to a form
  stay on the card.
- If omp says nothing for 20 seconds, Simul says
  `omp did not confirm the answer. Look at its pane`. omp may have taken it,
  so check before you answer again. Simul never sends an answer twice by itself.
- If omp ended, or you suspended it with Ctrl+Z, nothing goes and Simul says so.

## Swipe through a deck

An omp deck shows one yes-or-no question at a time. The count shows your
place, for example `2 of 5`. The deck in the pane does not move with the
card: swipes, **Undo** and **Start over** stay on the card until **Submit**.

- A right swipe answers yes and a left swipe answers no.
- The skip button skips a card. An upward swipe scrolls Simul.
- The deck also takes `⌃1` for yes, `⌃2` for no and `⌃3` to skip.
- **Undo** takes back your last answer. **Start over** takes back every
  answer; on the Mac, `⇧⌫` does the same.
- **Submit** sends all answers, from the tally or earlier. A card that you
  skipped has no answer, also when you gave one in the pane. A card that you
  did not reach keeps the pane's answer, if it has one.

On a phone, the card takes the whole lane once you tap in its text or deck, or
answer. When the deck ends, the other cards come back.

![A deck card with its buttons](../assets/screenshots/dialog-deck.png)

## Approve a tool call

In approval mode, omp asks before an agent runs a tool. The card shows the
tool and the call, with these options:

- **Approve** and **Deny** decide this call.
- An option for the session, when omp offers it, approves later calls of the
  tool in this session too.
- A folder or file that omp can remember has two options: one for this session
  and one that also holds in later sessions, such as **Always Approve Directory**.

Some calls show or offer less:

- The card offers what approves only when it shows all of omp's text, at most
  6,000 characters. For a longer text it has **Deny** and **Answer in its pane**.
- omp's own text can leave out a part of the call. The card then adds that
  part under **Not in omp's prompt:**. If both do not fit, it says
  `omp shows only a part of this call here and in its pane`. You can still
  approve, as in the pane, but you have not seen the whole call.
- `Named secrets show as placeholders` means that omp hides the values of
  secrets that the call uses.
- A closed card shows the first lines of a longer call. Open the card to read
  it all and answer.
- An answer goes only to the call that the card showed. A call that just
  appeared takes no answer for half a second, and omp refuses an answer that
  reaches it more than 10 seconds late.

A tap drawn for any earlier question does not answer the new one. Neither does
a key in the first half second after a question takes another's place.

## Questions answered through the pane

For other questions, Simul reads what omp draws in its pane and works the
controls there. A pick or a swipe goes to the pane at once, and **Submit** fills
in the pane's form. This applies to:

- selectors, confirmations and text prompts, for example when an agent
  changes one of its settings or an omp extension asks you something;
- a form with a password field, and a form larger than the
  [card's limits](../reference/limits.md#dialogs);
- an approval that omp takes only in its pane;
- a form in omp earlier than 19.7;
- an agent on another host;
- an omp that started before you updated Simul, until you restart it.

Here an approval has the pane's own options, such as **Show all** and
**Remember across sessions**.

Simul confirms such an answer when the dialog closes or changes. After 5
seconds without a change, or 20 for a form, it reports that omp did not take
the answer. Check the pane before you answer again: a second request can look
the same.

If Simul cannot read the controls, the card shows the question as text or
says **Answer in its pane**. Press Enter or tap to answer there.

## Answer a command that waits for input

When omp runs a command in its console (a bash call with a terminal), the
command can wait for typed input, such as `Type 'overwrite' to proceed:`.
The card then shows `Console:`, the command and the console's last lines.

- With an omp that takes the answer for one console
  ([omp PR #23156](https://github.com/can1357/oh-my-pi/pull/23156)), the
  card shows a field. Its text and a Return go to that console only. If the
  console closed or changed first, nothing goes, and the card says so.
- Text that was in the field before the console came stays a reply. To send it
  to the console, clear the field and type again.
- With an older omp, use **Answer in its pane** and type the answer there.
- The field shows what you type, so type a password in the pane.
- If omp minimised the console, **Show** opens it in the pane again.

## Hide or cancel a question

**Hide** folds the question on the card only, and **Show** reopens it. The
question stays open in omp. **Cancel** tells the agent that you cancelled the
question, and omp ends the agent's turn. The card stays in **Needs you**. A
dashed box headed **Question cancelled** shows the question and its options,
except for a deck. Reply in the field to answer in your own words.

See [Known limits](../reference/limits.md#dialogs) for large dialogs and
pictures, and [Simul keys](../reference/keys.md#a-dialog-with-the-keys) for
dialog shortcuts.
