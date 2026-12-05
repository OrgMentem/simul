# Answer a dialog

With omp, you can answer a dialog on the agent's card in the
[Agents view](agents-view.md), on the Mac or phone. The question follows the
agent's message. The card can show earlier messages and notes from the turn,
oldest first, starting after your last answer. Outside a form, Simul sends
single-choice picks and accepted custom answers at once. Checkboxes wait
for **Next** or **Submit**. A form keeps edits on the card until you submit it.

![An open card with omp's question and options](../assets/screenshots/dialog-drawer.png)

## Choose an answer

- A mark beside an option shows the agent's recommendation.
- In a single-choice question outside a form, picking an option sends it.
  If another question follows, it can appear on the same card.
- Checkboxes let you pick several options. Picking a checked option again
  clears it. **Next** moves to the next question; **Submit** sends the answer
  when the dialog offers it. A count such as `Question 1 of 2 · channel`
  shows your place.

![A question with several options checked](../assets/screenshots/dialog-checks.png)

## Approve a settings change

omp asks before an agent changes one of its settings (a `cfg://` write).
An omp extension can also ask you to pick an option or confirm a step. The
choice goes straight to omp so the agent can continue. These questions take
no note and no answer of your own.

## Write your own answer

**Other…** or **Your own answer…** lets you answer in your own words. A field
that you open in omp can also appear on the card. Accepting the text sends
it in a plain dialog but keeps it on the card in a form. The editor's back
button, when available, leaves without accepting the text. See
[Images and long pastes](replying.md#images-and-long-pastes) for paste rules.

![The field for your own answer](../assets/screenshots/dialog-own.png)

## Add a note to an option

omp sends a note only with the option it belongs to. In a form, the option
and its note stay on the card until **Submit**.

- The option's pencil or **Add a note** in its menu opens the note field.
- **Note**, when available, can use the highlighted or last touched option.
- Adding a note to a checkbox can also check it.
- A plain question keeps one note. Picking another single-choice option
  drops that note.
- If you pick an option while typing, Simul keeps the text before it picks
  the option. The editor's back button, when available, leaves without
  adding the note.

![A note under its option](../assets/screenshots/dialog-note.png)

## Review and submit

In a form, Simul keeps local edits and uses the pane's values for fields you
do not change. **Review**, when available, lists the answers before you send.
**Submit** checks the answers before sending the form. If a required answer
is missing or a value is invalid, Simul marks the field and opens its tab
if there is one. Your correction stays on the card for the next **Submit**.

![The review lists the answers before submission](../assets/screenshots/dialog-review.png)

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
  `omp did not take the answer`.

For a form submission, Simul gives omp 20 seconds to take the answers.
If it still waits after that, it reports `omp did not take the answers in time`.

If omp refuses an answer or form, the card or dock gives the reason. A
folded card can reopen with the reason.

## Swipe through a deck

An omp deck shows one yes-or-no question at a time. Each choice moves to
the next card or the tally. The count shows your place, for example `2 of 5`.

- A right swipe answers yes and a left swipe answers no.
- Use the skip button to skip a card. An upward swipe scrolls Simul.
- The deck also takes `⌃1` for yes, `⌃2` for no and `⌃3` to skip.
- Undo returns to the previous card and takes back your last answer.
- **Submit** sends the answers from the tally or earlier. An early
  submission counts all remaining cards as skipped.

![A deck card with its buttons](../assets/screenshots/dialog-deck.png)

## Hide or reopen a question

**Hide** folds the question on the card only. The question stays open in
omp. **Show** reopens it on the card. If the card says `Hidden in its pane`,
**Show** also reopens the question in omp. **Cancel** tells the agent you
cancelled the question; the closed card offers **Show**.

## Answer in the pane

`Answer in its pane` means you need to answer in the agent's pane. A
double-click that jumps to the pane does not pick an answer. If the
question changes before you answer, Simul does not send the answer and
shows the reason on the card or in the dock.

See [Known limits](../reference/limits.md#replies-and-dialogs) for large
dialogs and pictures in forms, and
[Simul keys](../reference/keys.md#a-dialog-with-the-keys) for dialog shortcuts.
