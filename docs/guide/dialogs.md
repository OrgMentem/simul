# Answering a dialog

(0.24.0; the user: "I'd like to be able to answer the
ask tool in agent radar"). An agent that waits on omp's `ask` dialog shows
that dialog on its card, read from its pane each second, and the card
answers it in place, on the Mac and on the phone:
- *omp's own drawer* (0.153.0; user, 2026-11-17, of the card beside omp's
  dialog: "is there any way we can draw the real ask drawer? switching panes
  isn't a good option for mobile"): the open card draws omp's drawer itself,
  from the nodes the window reads in the pane with the question. Tern draws
  them as omp's drawer: the question tabs, the question and its text with
  bold, code and lists, every option in full, Other…, and omp's **Hide**,
  **Cancel**, **Next**, **Note** and **Submit**. The card's own answers show
  on omp's rows, and each control does what the card's own did (the items
  below): a pick answers a single question at once, a form keeps its answers
  on the card until **Submit**, a tab or **Next** moves the card's form and
  omp's tab follows, Other… and **Note** (or **Add a note** in an option's
  menu) open the card's field in the drawer. On the phone a transparent
  field lies over Other… and **Note**, so a tap raises the keyboard. While
  that field is open, a tap on an option puts the typed text into the
  answers, then picks the option (0.154.1). **Hide**
  folds the drawer on the card only, and **Show** opens it again. **Cancel**
  is omp's own: the agent hears that the question was cancelled. On the
  phone the buttons are 40 px high and **Hide** is its icon alone (an eye
  with a stroke, 0.158.1), so the five buttons fit in one row with room to
  spare (0.159.3); in a window too narrow for them, **Submit** goes to a
  second row at the right (0.156.1). A closed card draws the drawer folded,
  as omp's Hide draws it: `Question`, the shown tab's title and **Show**,
  which opens the card; it has no **Cancel** (0.159.3), so a stray tap on a
  closed card cannot cancel the question (0.156.1; before, a closed card
  and a card folded by a tap on its header showed the card's own rows). A
  dialog whose nodes the list does not hold (an older omp, or a drawer over
  500 nodes) keeps the card's own rows.
- *What it asked with* (0.30.0; the user: "the card should also show the
  pre-question response"): the open card shows the message the agent wrote
  with its question, the text before its `ask` call, and the question and
  its options follow it, all in one scroller (0.32.0; the user: "can this be a
  single section/scroller (currently there's too little vertical space for
  the ask)"): a long message no longer squeezes the options into a box of
  their own; scroll the card's text down to the options. The window reads
  the message from the transcript, as it reads an idle agent's whole
  message, and takes only the newest message: an ask with no text shows
  none, never an older turn's. A closed card keeps the question under its
  header.
- *One answer:* the options are buttons under the question, with omp's
  ring, the recommended one marked; a tap on one answers at once, as a click
  in omp's own dialog does. With several questions the card says which one
  (`question 1 of 2 · channel`) and shows the next after each answer.
- *Checks:* on a multi-select question a tap checks or unchecks an option,
  and the button (**next**, or **submit** on the last question) sends the
  checks.
- *Your own answer:* tap the visible **Your own answer…** field. The same
  editor stays in place while omp opens its own field in the pane; ⌘⏎ or
  **answer** sends and submits the text. **Back to the options** closes
  omp's field again. A field opened directly in omp also shows on the card.
  The tap turns the card into the field's step at once (the question,
  `Your own answer`, **Back to the options** and the field), before omp's
  field opens, so the card takes its final height in one change (0.29.1;
  the user: "the input field appears, then the card contracts to a smaller
  height"); the note field does the same.
- *A note on an option* (0.29.0; the user: "I don't think the radar ask
  feature allows me to add notes to response options"): tap the pencil at
  the end of the option. A transparent editor covers it, then grows into
  the note field without changing its path. ⌘⏎ or **Add note** sends the note,
  and the card shows it under its option, behind a pen (*with oat milk*).
  Then answer as usual: omp keeps one note per question and sends it only
  with its option picked, so a tap on another option drops it. On a
  multi-select question the note field also checks its option on the card.
  **Back to the options** closes the field without a note. omp's Note
  button notes the highlighted row, and no click moves the highlight
  without answering, so the window types the arrow keys and `n` into the
  agent's pane (`cx:run`); this works with the agent's tab in the
  background.
- *The review:* with several questions omp shows the answers before it
  sends them; the card lists them, and **submit** sends them.
- *Hidden:* a dialog hidden in its pane (omp's Hide) shows its question,
  `Hidden in its pane` and **show**, which brings it back into view.

While an answer is on its way the chosen option shows a spinner and the
other options fade; once omp took it the option shows a check until the card
shows the next question, or the agent works again. The window reads the
pane's dialog again right after the answer went (0.87.3), and tells the
roster at once when it stored the list or the acks (0.89.0), so the next
question shows in well under a second, not at the next poll. A final answer
(a form's Submit, the review's **submit**, or the pick or checks of an ask's
only question) does not wait (0.116.0): the needs-you card folds out at once
and the open card hands on to the next one, as a close does. It stays
folded while the window brings the answer to omp; a refusal brings it back
with the notice. A plain reply or a quick reply to a needs-you agent does
the same (0.117.0); a refused or undelivered reply comes back with its text
in the field and the reason.
- *An omp HTML form answers in one go* (0.108.0): the card reads the whole
  form from the ask call in the transcript (its `html`, `lib/form.luau`
  parses it as omp does) and keeps the answers itself
  (`lib/form_answers.luau`). A pick, a check, Other…, a text field's text,
  a note on an option (its pencil or `n`), the tabs (**next**, `h` `l`)
  and the Review change on the card at once, and nothing goes to omp until
  **submit**. Submit first checks the form as omp does (a required field,
  a number, a length…), and an error shows on its field and opens its tab.
  With no error the fields the card changed go as one record: the window
  reads omp's form, sends the events that bring the shown tab to the
  card's answers (picks first, then one opening: a text field, Other's
  input, a note), reads again, moves to the next tab, and presses omp's
  Submit (`Ask.converge`, `lib/actions.luau` `act_form`). omp's Submit is
  the last check: if it refuses, the card shows omp's form, which holds the
  card's answers and omp's errors, and the dock says why. Fields the card
  did not change keep what the pane holds. A form the transcript does not
  hold (or that reads otherwise than the pane shows) is answered in its
  pane. Proven against a real omp 18.20 in a sandbox (2026-11-14,
  `dev/research/ask-one-shot/`): a radio, a select, checks, a required
  text field, a multi-line field and a note on the picked option, all
  received; a run takes a few seconds, one read of the pane per step.

Keys on the selected
card: `⌃1` to `⌃8` answer (or check) that option, `⌥⏎` presses the button,
`⇥` opens your own answer (or, while omp's field is open for a note, the
note). Before each answer the window checks the agent's
identity, reads the dialog in the pane again and sends only to the question
the card showed; another question, a changed option or a closed dialog
refuses, and the dock says why (`not answered: the question changed`). A
second tap of a double tap that opened the card never answers: it jumps to
the agent.
