# Why an agent needs you

Simul gives each **Needs you** card a reason: what the agent needs or how
its turn ended. The reason helps set the [queue order](queue.md).
For finished turns, Simul uses the requests it finds to
[mark the reply](../guide/reply-actions.md#marks-on-a-reply) and choose
[quick replies](../guide/reply-actions.md#quick-replies).

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/overview.svg"
</div>

## Which reason appears?

When more than one condition applies, this is the usual order. For agents
that wait for or report to another agent, see [Which lane?](queue.md#which-lane).

| Order | Condition | What you see |
| --- | --- | --- |
| 1 | Tern no longer draws the omp agent's pane. | **not drawn**. See [Troubleshooting](../reference/troubleshooting.md#the-pane-is-blank-but-omp-still-runs). |
| 2 | Tern says the agent needs input. | **dialog** for an open [omp question](../guide/dialogs.md), or **waiting** for other input. |
| 3 | The turn failed. | **failed**. The open card shows why, such as a provider error, a used-up quota or a refusal. |
| 4 | The receiver did not start on a message or finished without sending the expected reply. | **not started** or **unanswered**. |
| 5 | The agent marked a to-do as blocked and gave a reason. | **blocked**, with the first non-empty reason. |
| 6 | The classifier or the phrase rules found a reason in the finished turn. | A reason from one of the sections below. |
| 7 | Simul has no more specific reason for the finished turn. | **finished**. |

Simul can use a finished turn's reason only if the turn's reply timestamp
is no more than 60 seconds before the agent entered its current state.

## What the classifier reads

With omp, the classifier looks for requests in up to the last 20,000
characters of visible agent text that Simul has for the turn. If Simul has
only the feed because the transcript has not reached the final reply,
it reads only the ends of replies. The opening message gives it context
separately. See [Privacy](../reference/privacy.md#finished-turn-classifier)
for what omp sends.

If a [worker's lead](../guide/crews.md) takes the reply to the message
that began the turn, Simul can use the phrase rules without asking a model.
If the worker sends no reply, Simul can still ask the model.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/classifier.svg"
</div>

A label on a later reply names what prompted it. The chevron expands a
folded earlier reply so you can read it before [replying](../guide/replying.md).
See [Open a card](../guide/agents-view.md#open-a-card) for replies that need
the pane.

## What changes on the card

With omp, Simul uses the requests that the classifier returns. It gives
priority to **decide**, then **tell**, **sign in**, and **do**, in that order.
The diagram groups them as **asks**. Among requests of the same type, the
first one wins. The header can quote it.

Simul keeps up to six requests. It uses their order in the reply when it
can find their words. An offer can count as a request for permission even
if you can skip it. See [Marks on a reply](../guide/reply-actions.md#marks-on-a-reply)
to answer individual requests.

You see **awaits** if the agent asks for no action and still waits for a
build, a review or a person. A wait counts only while it remains open
at the end of the turn. Simul drops earlier waits when omp reports a
background job result or a program exit, or when the agent receives
another agent's message.

You see **done** if the classifier finds no request for action and no open
wait. Asking you to wait or leave something alone does not count as a
request for action. For example, “Do not click Restart again.” can
appear in a turn that Simul labels **done**.

## When the card says “by rules”

With omp, **by rules** in the reason's tooltip means Simul uses phrase
rules instead of a classifier result. The rules can miss a question or
pick the wrong one. They do not add request marks.

Simul uses the rules when the classifier cannot give a usable answer or
when [**Settings › Replies › Classifier model**](../guide/settings.md#classifier)
is **Off**.

Simul checks the rows in order and stops at the first match. It checks
only some sentences and matches phrases without regard to case.

| Example match | Reason |
| --- | --- |
| A sentence ends with `?`, starts with the word “which” or contains “do you want”, “should I” or “shall I”. Simul uses the latest match. | **asks** |
| A sentence contains “handed”, “sent” or “delegated”; “wait” or “await”; and “reply”, “answer” or “result”. It cannot contain “not wait”, “not await”, “without wait”, “without await”, “don't wait” or “won't wait”. Simul uses the earliest eligible match. | **awaits** |
| A sentence contains “let me know”, “if you want”, “if you agree”, “I can start” or “for you to review”. Simul uses the latest match. | **offers** |
| Nothing matches. | **done** |

Sending work alone does not make the rules show **awaits**. For a message
whose reply Simul does not track, a reminder or rule check leaves the wait
open. After any of the [events that can end a classifier wait](#what-changes-on-the-card),
the wait rule checks only replies from the latest such event onwards. Even
a message from a different agent can end the wait.

## Reports that leave by themselves

With omp, [**Auto-dismiss reports (experimental)**](../guide/settings.md#classifier)
can move a finished report to **Idle**. The **Auto** tooltip gives the reason.
Tern keeps its alert, and a change in the agent's state can return the card
to **Needs you**. The classifier can mistake a request for a report. See
[Open a card](../guide/agents-view.md#open-a-card) for manual dismissal.

Simul dismisses a report only if all these conditions hold:

- The agent moves from working to idle, and Simul saw it working.
- The agent needs you only because the turn finished. A restart, an undrawn
  pane, a failure, a wait for input or an unanswered message does not qualify.
- The classifier marks that same turn **done**. The reply timestamp must be
  at least 1 second after the timestamp at which Simul first saw the agent
  working. An older report or a **done** reason from the phrase rules cannot
  dismiss the card.
