# Why an agent needs you

Read the reason on a **Needs you** card to see what the agent needs
or how its turn ended. The reason helps set the [queue order](queue.md).
For finished turns, Simul uses the requests it finds to
[mark the reply](../guide/reply-actions.md#marks-on-a-reply) and choose
[quick replies](../guide/reply-actions.md#quick-replies).

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/overview.svg"
</div>

## Which reason appears?

Use the reason on the card to find the matching condition. The table
shows the usual order when more than one condition applies. For agents
that wait for or report to another agent, see [Which lane?](queue.md#which-lane).

| Order | Condition | What you see |
| --- | --- | --- |
| 1 | Tern no longer draws the omp agent's pane. | **not drawn**. See [Troubleshooting](../reference/troubleshooting.md#the-pane-is-blank-but-omp-still-runs). |
| 2 | Tern says the agent needs input. | **dialog** for an open [omp question](../guide/dialogs.md), or **waiting** for other input. |
| 3 | The turn failed. | **failed**. |
| 4 | The receiver did not start on a message or finished without sending the expected reply. | **not started** or **unanswered**. |
| 5 | The agent marked a to-do as blocked and gave a reason. | **blocked**, with the reason. |
| 6 | The classifier or the phrase rules found a reason in the finished turn. | A reason from one of the sections below. |
| 7 | Simul has no more specific reason for the finished turn. | **finished**. |

## What the classifier reads

*Needs omp.*

Look in [**Settings → Replies → Classifier model**](../guide/settings.md#classifier)
to see which omp role or model Simul uses. The classifier looks for requests
in the text the agent writes during the turn. The message that began the
turn gives it context. See [Privacy](../reference/privacy.md#finished-turn-classifier)
for what omp sends.

If a [worker's lead](../guide/crews.md) takes the reply to the message
that began the turn, Simul can use the phrase rules without asking a model.
If the worker sends no reply, Simul can still ask the model.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/classifier.svg"
</div>

On the open card, a label explains what prompted a later reply. Select
the chevron below a folded earlier reply to expand it. If the final reply
says **The rest is in the pane**, open the pane to read the rest.

## What changes on the card

*Needs omp.*

Read the card's reason to see what the classifier found. The card can show
**decide**, **tell**, **sign in** or **do**. The diagram groups these labels
as **asks**. Simul looks for a decision first, then information, a sign-in
or a step. If two requests have the same type, Simul uses the one the
agent gives first. The header can quote that request.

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

*Needs omp.*

Check the reason's tooltip for **by rules**. This means Simul uses the
agent's words to guess the reason. You see no request marks.
The rules can miss a question or pick the wrong one.

Simul uses the rules if the classifier cannot give a usable answer.
To use the rules without asking a model, choose **Off** under
[**Settings → Replies → Classifier model**](../guide/settings.md#classifier).

The table gives examples from the sentences Simul checks. The first
matching row sets the reason.

| Example match | Reason |
| --- | --- |
| A sentence ends with `?`, starts with “which” or contains “do you want”, “should I” or “shall I”. | **asks** |
| A sentence says the agent sent work to another agent and still waits for an answer or result. | **awaits** |
| A sentence contains “let me know”, “if you want”, “if you agree”, “I can start” or “for you to review”. | **offers** |
| The rules find no matching phrase. | **done** |

Sending work alone does not make the rules show **awaits**. For a message
whose reply Simul does not track, a reminder or rule check leaves the wait
open. The same [events that end a classifier wait](#what-changes-on-the-card)
can end this wait. Even a message from a different agent can end it.

## Reports that leave by themselves

*Needs omp.*

**Auto** on an **Idle** card means Simul dismissed the report. Its tooltip
explains why. Tern keeps its own alert. The card can return to **Needs you**
when the agent's state changes.

To let Simul dismiss reports, turn on
[**Auto-dismiss reports (experimental)**](../guide/settings.md#classifier)
in **Settings → Replies**. The classifier can mistake a request for a report.
To dismiss a report yourself, see [Open a card](../guide/agents-view.md#open-a-card).

Simul must see the agent working and get a **done** reason from the
classifier for that same turn. The phrase rules cannot dismiss a card.
An older report, a failure, a wait for input or an unanswered message
does not qualify.
