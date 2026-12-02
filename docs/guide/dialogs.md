# Answer a dialog

When omp asks a question, open the agent's card in the Agents view.
You can answer on the Mac or the phone without switching to omp's pane.
Scroll past the agent's message to see the question and its options.
If the agent wrote messages or posted a note during the turn before it asked (an omp `write` to an `out://` file), the card shows them first, oldest first, then the message with the question. It shows only what came after your last answer.
If the agent asked without any message or note, the card shows only the question.

![An open card with omp's question and options](../assets/screenshots/dialog-drawer.png)

## Choose an answer

1. Read the question. A mark beside an option shows omp's recommendation.
2. For a single-choice question, select one option. On a one-question dialog, this sends your answer at once.
3. For a question with checkboxes, select each option you want. Select it again to clear it.
4. Choose **Next** to continue, or **Submit** for the last set of checks.

![A question with several options checked](../assets/screenshots/dialog-checks.png)

For several questions, the card shows your place, for example
`question 1 of 2 · channel`. After a single choice, the card shows the next question.

## Write your own answer or add a note

Choose **Other…** or **Your own answer…** to type instead of picking an option.
Press `⌘⏎` or choose **Answer** to accept the text.
**Back to the options** closes the field. If you open the field in omp,
you can also see it on the card. On the phone, tap the field to open the keyboard.
See [Paste a long text](replying.md#paste-a-long-text) and [Paste an image](replying.md#paste-an-image) for the limits on pasted answers.

![The field for your own answer](../assets/screenshots/dialog-own.png)

To add a note to an option:

1. Choose its pencil, **Add a note** in its menu, or **Note** for the highlighted option.
2. Type the note. Press `⌘⏎` or choose **Add note**. To leave without a note, choose **Back to the options**.
3. Select the option you want to send. omp sends the note only with its option.

The note appears under the option. omp keeps one note per question.
Picking another single-choice option drops the note. Adding a note to a checkbox also checks it.
If you tap an option while typing, the card keeps your text before it selects the option.

![A note under its option](../assets/screenshots/dialog-note.png)

## Review and submit

For a form, the card keeps your answers until you choose **Submit**.
Use the tabs or **Next** to move between questions. At Review, check the answers and choose **Submit**.
If a required answer is missing or a value is invalid, the card opens its tab and marks the field.
Correct the field and submit again. Fields you did not change keep their values from the pane.
If omp refuses the form, the card shows its errors and the dock says why.

![The review lists the answers before submission](../assets/screenshots/dialog-review.png)

A final answer does not wait. The card folds and the next card opens while omp takes the answer.
If omp refuses it, the card comes back with the reason. For an intermediate answer,
the option shows a spinner, then a check before the next question appears.

## Swipe through a deck

An agent can ask a run of yes/no questions as a deck of cards (omp's swipe deck).
The card shows omp's deck: the card on top, with its place (`2 of 5`), and its buttons.

- Swipe the card right for its yes, or left for its no. Or choose ♥ or ✕.
- Choose ↑ to skip the card. On the card, a swipe up scrolls Simul instead.
- Choose ↺ to take back the last answer.
- `⌃1`, `⌃2` and `⌃3` choose yes, no and skip.

Each answer goes to omp at once, and the next card comes up.
When every card has an answer, the card shows the tally. Choose **Submit** to send it.
**Submit** also sends the answers so far before the last card; omp counts the rest as skipped.

![A deck card with its buttons](../assets/screenshots/dialog-deck.png)

A form can also hold tables, code, lists and diagrams beside its questions.
The card shows them in each question's group, as omp does. A picture inside a group shows its description; open the pane to see the picture.

## Keys on the selected card

| Key | Action |
| --- | --- |
| `⌃1`–`⌃8` | Pick or check the numbered option. |
| `⌥⏎` | Press the question's action button. |
| `⇥` | Open your own answer, or the note if omp has its note field open. |
| `⌘⏎` | Accept text in the answer or note field. |
| `h` / `l` | Move between form tabs. |
| `n` | Add a note to the highlighted option. |

**Hide** folds the drawer on the card; **Show** opens it again. A closed card offers **Show**, not **Cancel**.
**Cancel** tells the agent you cancelled the question. If you see `Hidden in its pane`, choose **Show** to reopen omp's drawer.
Older or unusually large drawers can show the card's own controls instead.
If the card says `Answer in its pane`, open the agent's pane to answer there.
If the question changes before you answer, Simul sends nothing and the dock tells you why.
Double-clicking to jump to the agent does not select an answer.
