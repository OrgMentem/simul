# Why an agent needs you

The reason on an agent's card tells you what happened: the agent asked a
question, a turn failed, or a report is ready. For a finished turn, the
same reason helps set the [queue order](queue.md), the marks on the
agent's reply, and the [quick replies](../guide/replying.md#quick-replies).

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/overview.svg"
</div>

## Which reason appears?

Read this table from the top. The first condition that applies sets the
reason. A wait for a working partner can keep an agent out of **needs you**.

| Priority | Condition | What you see |
| --- | --- | --- |
| 1 | For 30 seconds, Tern lists an omp agent without a model and does not draw its pane. | **Not drawn**. See [Troubleshooting](../reference/troubleshooting.md). |
| 2 | Tern says the agent needs input. | **dialog** for an open [omp question](../guide/dialogs.md); otherwise **waiting**. |
| 3 | The turn failed. | **failed**, with a red cross. |
| 4 | Nobody took a handoff, or the receiver finished without replying. | **Not started** or **finished without replying**. |
| 5 | The agent finished its turn and explicitly waits for a visible partner. | The agent waits with its [crew](../guide/agents-view.md). |
| 6 | Another agent's message started the turn, and the agent replied to that agent. That agent took the reply or holds it in its queue. | Nothing: the report went to that agent, so the agent moves to idle, even after a failed or blocked turn. |
| 7 | The agent marked a to-do as blocked and gave a reason. | **blocked**, followed by the reason. |
| 8 | The agent finished a turn with text. | The classifier or the phrase rules supply the reason. |

## What the classifier reads

The classifier reads a finished turn to find what the agent asks of you.
Choose an omp role or a model under
[**Settings → Replies → Classifier model**](../guide/settings.md#replies).
Choose **off** to use only the phrase rules. omp supplies the model
credentials. See [Privacy](../reference/privacy.md) for what leaves your machine.

The classifier does not read a turn in which a crew member replied to
the lead message that began it. The lead reads that reply, so the phrase
rules supply the reason. A crew member that finishes without a reply is
classified as usual.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/classifier.svg"
</div>

On the open card, a divider explains what prompted each later reply.
Tap the chevron below a shortened reply to expand it; tap again to fold it.

## What changes on the card

A classified turn with a request has the reason **asks**. The card can
show up to six requests in the agent's order. An offer to do something
with your permission counts as a request, even if you can skip it.
A request only to wait or to hold off, such as "Do not click Restart
again.", asks for no action: alone, it does not make the reason **asks**.

The header shows the main request. See [Marks on a reply](../guide/replying.md#marks-on-a-reply)
to find and answer individual requests.

If the agent asks nothing of you but waits for a build, review, or person,
the reason is **awaits**. A wait alone does not create a crew. A wait
counts only if it is still open when the turn ends: a background job's
result, a process exit, or another agent's message ends every wait the
agent wrote before it. If the agent neither asks nor waits, the reason is
**done**.

## When the card says “by rules”

If the classifier is off, unavailable, or gives no usable answer, the card
says **by rules** and shows no request marks. The rules can miss a question
or pick the wrong one.

| Words in the turn | Reason |
| --- | --- |
| A to-do lists a reason it cannot proceed | **blocked** |
| A question mark, “do you want”, “should I”, “shall I”, or a sentence that starts with “which” | **asks** |
| An explicit wait for an answer or result after sending work to another agent | **awaits** |
| “Let me know”, “if you want”, “if you agree”, “I can start”, or “for you to review” | **offers** |
| No matching phrase | **done** |

Sending work alone does not mean the sender expects an answer. For a
handoff without a tracked reply, a reminder or a rule check does not end
an explicit wait. A background job's result, a process exit, or a message
from any other agent ends it, even one from a different receiver.

## Reports that leave by themselves

You can reply to a report or dismiss it with `d`. To let Simul dismiss
reports, turn on [**Settings → Replies → Dismiss reports by themselves
(experimental)**](../guide/settings.md). Only a turn the classifier calls
**done** qualifies. A phrase-rule result never does.

Simul must have seen the agent working and received the report from that
turn. An older report, a failure, a wait for input, or an unanswered handoff
stays in the queue. The classifier can mistake a request for a report.

An automatically dismissed report moves to idle. Its row says **auto**;
the tooltip explains why. Tern keeps its alert. The agent can return to
the queue when its state changes.
