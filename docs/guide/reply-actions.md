# Marks and quick replies

On an open card, a mark lets you add an answer to your draft. A quick reply sends a message without opening the answer controls.
For typed messages, see [Reply to an agent](replying.md).

## Marks on a reply

*Needs omp.*

Read the marks on a finished reply to see where the agent wants you to answer or act.
Turn on [**Settings → Replies → Ask marks**](settings.md#replies) to see them.
Marks need the [classifier](../decides/index.md#what-the-classifier-reads).
If the card says **by rules**, it has no marks for that reply.

- A highlight marks an ask: a decision, a question or a request to sign in. Numbers distinguish several asks.
- An underline marks a step for you to do. If you cannot find a mark for a step, type your answer in the reply field.
- A request to wait has no mark.

The ask tray lists asks that have no mark. See [Use the ask tray](#use-the-ask-tray).

--8<-- "docs/assets/diagrams/marks.svg"

![A reply with marked requests](../assets/screenshots/ask-marks.png)

### Answer a mark

A mark opens answers for one request. A star marks the agent's recommendation.

1. Select the mark. The answer controls open.
2. Choose an answer. Simul adds a line to your draft.
3. Edit the draft line if you want to change your answer. Simul uses the new text as your answer.
4. If the answer controls stay open, choose **×**. The controls close.
5. Choose the send button. Simul sends the draft with your answers.

| Request | What you can choose |
| --- | --- |
| Yes or no | Choose **Yes**, **No** or **Write**. |
| Choose one option | Choose an option or **Write**. If the agent recommends none, you can choose **Your call** or **Advise me**. |
| Choose several options | Select the options you want, or choose **Write**. |
| Open decision or question | Choose **Write** or **Later**. Choose **Your call** if it appears. |
| Sign-in | Choose **Done** or **Later**. |
| Step | Choose **Problem…** to start a `problem: ` line. Choose **You do it** if the agent can do the step. |

**Write** opens the draft at the end of the answer line. The draft keeps one line per request in the agent's order, then your own text.
An empty answer does not count.

Use the arrows to move between marks. The answers can move to the next unanswered ask after a single choice.
A mark shows your answer when you return to it.
You can also press `esc` to close the answers.

![Options for a marked decision](../assets/screenshots/ask-options.png)

### Use the ask tray

With **Ask marks** on, the card can show a round ask button. It counts unanswered asks and shows a check when you answer them all.
If the button does not appear, type your answer in the reply field.

1. Choose the round ask button if it appears. It opens the tray or shows the answer controls for a single marked ask.
2. Choose an answer. Simul adds it to your draft. The tray can also offer these choices:
    - Choose **Next unanswered ›** to open the first marked ask without an answer.
    - Choose **Your call on the rest** to add recommendations or leave choices to the agent. This leaves requests to sign in unanswered.
3. Review the draft. It shows the answers you can send.

Choose the round button again to fold the tray.

![The ask tray above the quick replies](../assets/screenshots/ask-bubble.png)

## Quick replies

Choose a quick reply to send its message. It normally keeps your draft. If the message succeeds and matches the draft, Simul clears the draft.
Change the buttons, their order and what they send under [**Settings → Replies → Quick actions**](settings.md#quick-actions).

On a card that is not working, `⌃1` to `⌃4` send the first four quick actions that apply.
These keys work while you type. They do not select an agent's option or send **done** for a sign-in.

--8<-- "docs/assets/diagrams/quick.svg"

### Answer an ask

Read the buttons for the agent's request. A single ask can have its own buttons even when the reply also includes steps.

| Ask | What the quick replies can offer |
| --- | --- |
| Yes or no | **yes** and **no** answer the question. |
| Choose one option | Each button for an option sends its own words. A star marks the recommendation. If the agent recommends none, or lists no options, look for **decide** and **advise**. |
| Choose several options | Choose **decide** to leave the choice to the agent. To answer yourself, use the round ask button if it appears or type in the field. |
| Open question | Choose **decide** to leave it to the agent, or type your answer in the field. |
| Sign-in | **done** sends `Done, I signed in.` |

For several asks, use the ask tray if it appears or type your answers in the field. The bar can offer **decide** if none asks you to sign in.
If the question changes, an old option or **done** sends nothing.

### Respond to a turn or failure

Read the quick replies for the state of the card. For example, **retry** sends `/retry` after a failure, and **status** asks what remains while the agent works.
To see which other actions apply, use the preview in [**Settings → Replies → Quick actions**](settings.md#quick-actions).

On an omp card, **continue** sends `.`. omp treats a lone `c` or `.` as a request to continue without a new line in the transcript.
**after the turn** queues that text instead. Other agents get the literal text.
