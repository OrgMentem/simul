# Answer a dialog

*Needs omp.*

Open the agent's card in the [Agents view](agents-view.md) to answer in Simul. This works on the Mac and the phone.
Scroll past the agent's message to see the question and its options.
The card can show earlier messages and notes from the turn, oldest first. It shows what came after your last answer.

![An open card with omp's question and options](../assets/screenshots/dialog-drawer.png)

## Choose an answer

Read the question and its options. A mark beside an option shows the agent's recommendation.

For one choice outside a form:

1. Select an option. Simul sends the answer. The card can show the next question if there is one.

For a form, see [Review and submit](#review-and-submit).

For checkboxes:

1. Select each option you want. A check marks it.
2. Choose **Next** to see the next question, or **Submit** to send the answer if the dialog offers it.

Select a checked option again to clear it. In a dialog with several questions, the card can show your place, for example `Question 1 of 2 · channel`.

![A question with several options checked](../assets/screenshots/dialog-checks.png)

## Approve a settings change

omp asks you before an agent changes one of its settings (a `cfg://` write). An omp extension can also ask you to pick an option or to confirm a step. The card shows the question and its options, for example **Always for this session**, **Allow once** and **Deny**.

1. Select an option. Simul sends it, and the agent continues.

These questions take no note and no answer of your own.

## Write your own answer

Choose the answer field if you want to type instead of picking an option. If you open this field in omp, it can appear on the card too.

1. Choose **Other…** or **Your own answer…**. The card opens the field.
2. Type your answer. The text appears in the field.
3. Choose the button that accepts your text or press `⌘⏎`. A plain dialog takes the answer now. A form keeps it until the final **Submit**.

To leave without accepting the text, use the editor's back button if it appears.
On the phone, tap the field to open the keyboard.
See [Paste a long text](replying.md#paste-a-long-text) and [Paste an image](replying.md#paste-an-image) for how the answer field handles pastes.

![The field for your own answer](../assets/screenshots/dialog-own.png)

## Add a note to an option

An option can carry a note. omp sends a note only with the option it belongs to.

1. Choose the option's pencil or **Add a note** in its menu. The note field opens.
2. Type your note. The text appears in the field.
3. Choose the button that accepts your text or press `⌘⏎`. The note appears with the option.
4. Select the option if you have not selected it. The note goes with the answer. A form keeps both until the final **Submit**.

If the dialog offers **Note**, it can use the highlighted or last touched option.
To leave without adding the note, use the editor's back button if it appears.
Adding a note to a checkbox can also check it.
In a plain question, omp keeps one note. Picking another single-choice option drops it.
If you select an option while typing, the card keeps your text before it selects the option.

![A note under its option](../assets/screenshots/dialog-note.png)

## Review and submit

In a form, Simul keeps the answers on the card until you choose **Submit**. It keeps values from the pane for fields you do not change.

1. If the form has tabs, choose **Next** or select a tab to see another question.
2. Check your answers in **Review** if the form offers it.
3. Choose **Submit**. Simul checks the answers and sends the form if they pass.

If a required answer is missing or a value is invalid, Simul marks the field. It opens the field's tab if the form has tabs.

1. Correct the field. The form keeps your new answer.
2. Choose **Submit** again. Simul sends the form if the answers pass the checks.

If omp refuses the form, read the reason on the card or in the dock.

![The review lists the answers before submission](../assets/screenshots/dialog-review.png)

For an answer that ends the dialog, Simul can fold the card and open the next one while omp takes the answer.
If omp refuses the answer, the card can reopen with the reason.
For an answer that leads to another question, a spinner shows that omp has yet to take it.

## Swipe through a deck

When omp asks several yes-or-no questions as a deck, read the card on top. The count shows your place, for example `2 of 5`.

1. Choose yes, no or skip. omp takes the choice and shows the next card or the tally.
    - Swipe right, choose **♥** or press `⌃1` for yes.
    - Swipe left, choose **✕** or press `⌃2` for no.
    - Choose **↑** or press `⌃3` to skip. An upward swipe scrolls Simul.
2. If you want to take back your last answer, choose **↺**. The previous card returns.
3. Choose **Submit** at the tally or earlier. omp sends the answers and counts any remaining cards as skipped.

To use the keys of omp's own deck, open the card and press `⇥`. Then press `→` for yes, `←` for no, `↑` to skip and `⌫` to undo. At the tally, press `⏎` to send the answers. Press `esc` to give the arrow keys back to the lanes.

![A deck card with its buttons](../assets/screenshots/dialog-deck.png)

## Hide or reopen a question

Choose **Hide** to fold the question on the card. On the phone, look for the crossed-out eye.
Choose **Show** to open the question again.
If the card says `Hidden in its pane`, **Show** also reopens omp's question in the pane.
**Cancel** tells the agent you cancelled the question. The closed card offers **Show**.

## Answer in the pane

If the card says `Answer in its pane`, open the agent's pane to answer there.
On the card, a double-click to jump to the pane does not select an answer.
If the question changes before you answer, Simul does not send the answer. Read the reason on the card or in the dock.
See [Known limits](../reference/limits.md#replies-and-dialogs) for large dialogs and pictures in forms.

For keyboard shortcuts, see [Simul keys](../reference/keys.md#a-dialog-with-the-keys).
