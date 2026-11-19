---
hide:
  - toc
---

# The classifier

The classifier is one chat-model call per finished turn. It copies out each
request that the agent's text makes of you and gives it a kind. Its answer
becomes the turn's reason. When it gives no answer, the phrase rules decide.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/classifier.svg"
</div>

## When it runs

The host half runs it (`host.luau`, `settle` and `kick_classify`), in the
primary session only, one call at a time, newest turn first.

- **A blocked to-do comes first.** A turn with a to-do marked blocked gets
  the reason `blocked` (a signal) and no model call.
- **Once per turn.** A turn already read keeps its reason, also after a
  reload (`turns_v2`). A turn with an open dialog, no final text, or a stop
  other than `stop` or `length` gets no reason yet; its card says finished.
- **The setting.** **Classifier model** `off` sends every turn to the phrase
  rules. The default is omp's `@smol` role; any role or `provider/id` works.

## What it reads

`Transcript.classify_input` (`lib/transcript.luau`):

- the message that started the turn, as context only, with who sent it
  (you or the system, or another agent);
- every visible text block the agent wrote in the turn, in order, each
  after a label for what came just before it (tool results, your answer in
  a dialog, its own earlier text, a hidden message);
- at most 20 000 characters, the end kept (`Reasons.fit_blocks`).

The host reads the transcript for this, also while omp's status feed runs;
only when that read cannot reach the turn's last message does the feed's
text serve.

## What it is asked

`Reasons.classify_prompt` (`lib/reasons.luau`) builds the prompt from
`Contracts.CLASSIFY` (`lib/contracts.luau`): find every request that the
agent's text makes of the user, and return JSON only:

| Field | The instruction |
| --- | --- |
| `quote` | the shortest exact span that holds the request, copied character for character |
| `need` | what the user must do, 4 to 12 plain words, starting with a verb |
| `category` | the number of the one kind that fits best (1 to 9, or 0) |
| `required` | true if the agent cannot go on without it; false for an option, a suggestion or a next step |
| `only_user` | true if only the user can do it |
| `answer` | `yes_no`, `choice`, `several` or `open` |
| `options`, `recommended` | the options of a pick, with the agent's limits kept, and the one it recommends |
| `waits` | what the turn waits on from others (a build, a review, a person) |

The rules: one entry per separate request; a request asked again is one
entry; an offer ("say go and I will") is a request with `required` false.

The call goes through `tools/classify.sh` to `omp auth-gateway stdio`, so
your omp picks the credentials: reasoning low, 4 000 output tokens, 14 s for
omp and 20 s in all.

## How the answer is read

`Reasons.classify_reason` (`lib/reasons.luau`) keeps:

- at most 6 requests, in the model's order, each with a quote and a
  category from 1 to 9;
- a quote only when the input holds it (white space collapsed); otherwise
  the request keeps its kind with no quote, and is never the card's
  sentence;
- `options` only for a pick, two or more, without Markdown marks;
  `recommended` only when it is one of the options, or yes or no for a
  yes-or-no question.

The reason is `asks` when a request is left (the card's sentence is the main
request's quote), `awaits` when only a wait is, and `done` when nothing is.
One answer is asked again (`Reasons.merged_pick`): a pick whose options are
items of the agent's list that ask their own questions. The second answer
counts when it has more requests.

## When there is no answer

No omp, a status other than 200, a timeout, or text that is not the JSON
asked for: the phrase rules (`Reasons.rules`) read the last 60 sentences of
the turn, newest first, and the card says `by rules`.

| The sentence holds | Reason |
| --- | --- |
| a question mark, "do you want", "should I", "shall I", or starts with "which" | `asks` |
| "handed", "sent" or "delegated", with "wait" and "reply", "answer" or "result" | `awaits` |
| "let me know", "if you want", "if you agree", "I can start", "for you to review" | `offers` |
| none of these | `done` |

A phrase-rules reason has no requests, so its card has no marks: its one
question may be the wrong one.

## Why it is built this way

- **One call, the whole turn.** The 2026-11-08 study (400 of the user's turns)
  found that one call of GLM 5.3 agreed with two other models at a kappa of
  0.72 to 0.79 over the kinds, against 0.44 for a judge of the whole turn
  ([What it is for](../concepts/purpose.md)).
- **Quotes are checked.** A mark must sit on the agent's own words, so a
  quote that the text does not hold is dropped, not guessed.
- **The group holds; `required` does not.** On 200 of the user's turns
  (2026-11-19, `dev/research/card-bench/`), two runs of the same model put a
  request in the same group 97 to 98 % of the time, but agreed on
  `required` only at a kappa of 0.50 to 0.62. The card reads the group.

What was measured and what was not: [Feature limits](../reference/limits.md),
*Classifier and progress*. The signals and the reasons' words:
[Why an agent needs you](../concepts/needs-you.md).
