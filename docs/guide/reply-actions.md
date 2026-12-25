# Marks and quick replies

On an open card, marks and the ask tray put answers in your draft for you to
review, edit and send together. Quick replies send a message without adding an
answer line. The buttons depend on what the agent asks and whether it is still
working. For typed messages, see [Reply to an agent](replying.md).

## Marks on a reply

With omp, [**Settings › Replies › Ask marks**](settings.md#replies) marks
requests in a finished reply when the
[classifier](../decides/index.md#what-the-classifier-reads) identifies them.
If the card says **by rules**, the reply has no marks.

- A highlight marks an ask: a decision, a question or a request to sign in.
  Numbers distinguish several asks.
- An underline marks a step for you to do. If a step has no mark, you can
  answer it in the reply field.
- A request to wait has no mark.
- Links and file paths in a marked paragraph stay links. A click or a tap on
  one opens it, and a click on the rest of a mark opens the mark's answers. A
  relative path opens from the agent's folder.

--8<-- "docs/assets/diagrams/marks.svg"

![A reply with marked requests](../assets/screenshots/ask-marks.png)

### Answer a mark

Simul keeps one editable draft line per request you answer, in the agent's
order, with your other text after the answers. When you return to a mark,
its answer reflects the draft. Keep the start of the line so Simul can match
it to the request. A star shows the agent's recommendation.

- **Write** puts the cursor at the end of the answer line. An empty answer
  does not count. For a step, **Problem…** starts a `problem: ` answer.
  **You do it** appears only if the agent can do the step.
- **Later** can defer an open question or a sign-in in the draft.
- For a single choice with no recommendation, **Your call** leaves the choice
  to the agent and **Advise me** asks for advice.
- Picking one answer in the controls for a marked ask moves to the next
  unanswered marked ask, wrapping to the start if necessary. If none remain,
  the controls close. Picking the same answer again clears it without
  advancing.
- For a request that takes several options, each pick adds or removes an
  option on the same line. The controls stay open. They close after a pick
  for a step, or when **Write** puts the cursor in the field.
- The arrows move between marked asks, whether or not you have answered them.
  `esc` closes the controls without sending the draft. On the Mac, the
  close button does the same. On the phone, pull the controls down.

![Options for a marked decision](../assets/screenshots/ask-options.png)

### Use the ask tray

The tray lists asks that have no mark. With **Ask marks** on, the round ask
button counts unanswered asks, not steps, and shows a check when none remain.
It opens or folds the tray for several asks or a single unmarked ask. For one
marked ask, it opens the answer controls only if the ask lists options and
takes several picks. If there is no button, you can answer at the mark or in
the field.

- **Next unanswered ›** appears if a marked ask has no answer. It goes to
  the first such ask.
- **Your call on the rest** appears when there are several asks and at least
  one, other than a sign-in, has no answer. It adds the recommended answer for a single choice or a
  yes-or-no question when the agent gives one. It delegates other unanswered
  decisions and questions, including requests for several picks. It leaves
  sign-in requests unanswered.

![The ask tray above the quick replies](../assets/screenshots/ask-bubble.png)

## Quick replies

A quick reply normally keeps your draft. Simul clears it if the send succeeds
and the message matches the draft. The **Preview by state** in
[**Settings › Replies › Quick actions**](settings.md#quick-actions) shows the
actions and keys. Those settings control the buttons, their order and what
they send.

--8<-- "docs/assets/diagrams/quick.svg"

### Answer an ask

The card can show a button for each option when the turn has exactly one
ask and that ask calls for one pick. Steps do not count as asks. The button
sends the option's full text. In a view up to 520 pixels wide or 500 pixels
high, such as on a phone, the buttons show only labels if every option has
a recognised single-character label, such as `1.`, `(A)` or `A`. A label
such as `10.` does not count.
A single sign-in ask instead offers **done**, which sends `Done, I signed in.`
An option sends only if the ask still has the same quote from the reply and
the same option text at the same position. The quote can be empty if Simul
cannot locate it in the reply.
**done** sends only for the same sign-in request on the same turn.

### Respond to a turn or failure

- An action can appear if any of its states matches. For example, **retry**
  sends `/retry` after a failure, and **status** asks what remains while the
  agent works.
- For a single choice with a recommendation, Simul hides actions whose states
  include only **choice**, **open ask**, or both. An action that also matches
  **any turn** can still appear. Without a recommendation, **advise** can
  apply to a single choice.
- **agree** can apply to an offer, an open question, a request for several
  picks or several asks, but not if any ask is a sign-in. It tells the agent
  to follow its own recommendations, and to choose where it gave none.
- On a card that is not working, `⌃1` to `⌃4` send the first four quick
  actions the card shows, even while you type. They do not pick an agent's
  option or confirm a sign-in.

On an omp card, **go** sends `.`. omp treats a lone `c` or `.` as a
request to continue without a new line in the transcript.
[**after the turn**](replying.md#send-to-a-working-agent) queues that text
instead. Other agents get the literal text.
