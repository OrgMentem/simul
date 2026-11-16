# Why an agent needs you

A needs you agent is not dismissed, and either Tern reports `waiting_input`,
or Tern no longer draws it, or its turn finished and it does not wait on a
working partner. The reason sets its label, and where the cache does not
decide (an unknown or a cold cache) its place in the queue (see the queue
order above). The first of these that applies sets the label:

| Order | Signal | Icon and label |
| --- | --- | --- |
| 1 | Tern lists the omp with no model and its pane has no surface, for 30 s | eye-off `Not drawn` (see **Agents Tern stops drawing**) |
| 2 | Tern reports `waiting_input`; an omp question dialog open in its pane (or in the transcript) | diamond `dialog`, else hand `waiting` |
| 3 | The turn failed (Tern's `agent_finished` result `failed`) | red x-circle `failed` |
| 4 | An open handoff needs attention | `Not started` or `finished without replying` |
| 5 | A finished turn explicitly awaits a visible receiver | waits within its crew |
| 6 | A to-do item is blocked with a reason | slash-circle `blocked: <reason>` |
| 7 | The turn's text, classified, else phrase rules | help `asks` (with its requests), clock `awaits`, check `done`; the phrase rules also set arrow-right `offers` and slash-circle `blocked` |

The classifier (0.71.0) is one chat-model call per finished turn, made by
`tools/classify.sh`, which sends it to `omp auth-gateway stdio`: your omp
picks the credentials for the model, and Agent Radar holds no key. The model
is the **Classifier model** setting (0.126.0): any of omp's roles (`@smol`,
the default, `@task`, …), any model omp can reach (`provider/id`), or `off`
(phrase rules only). The settings row is a field over omp's roles and
model catalogue; see *settings* under **Sheets and forms**. The prompt holds the
message that started the turn (as context; from another agent or from you or
the system) and the agent's visible text; the model copies out each request
that text makes of you (the shortest exact quote) and gives it one of nine
kinds: decide, provide information, check or test, authenticate, run
commands, make changes, use an interface, contact others, wait or refrain.
Code checks each quote against the text it sent, with white space collapsed:
a quote that is not in the text stays as a request of that kind with no text,
and is never the card's sentence. One answer gets a second call (0.133.1):
a pick whose options are items of the agent's numbered or lettered list,
where two or more of those items ask their own question that no other
request quotes. The model sometimes folds "Do we add them?" and "Which
wording?" items into one "Which item first?" pick, and the card then shows
number buttons, not an ask for each item. The second call sends the
answer back with a note that names those items. Its answer counts when it
holds more requests. A turn with requests is `asks`: its
requests, at most six, stay in the agent's order, and the card's sentence is
the quote of the main request, the first one (in that order) of the earliest
group among decide, tell (provide information), sign in (authenticate), do
(check, run, change, use, contact) and wait. A turn with no request but a
wait on someone else (a build, a review, a person) is `awaits`, with the
wait's quote. A turn with neither is `done`. When omp gives no usable answer
(no omp, a status other than 200, a timeout, text that is no JSON object or a
JSON object of another shape), phrase rules (a question mark, "do you want",
"should I", "which", "let me know", …) set the label and the card says `by
rules`. See [Limits](../reference/limits.md) for what was measured and what was not.
The phrase rules' `awaits` kind requires an explicit wait for another agent's reply.
Phrase rules recognize sentences such as “I handed the check to VAULT
and wait for its answer.” Sending work alone does not imply this kind.
In a turn of several replies the wait holds through a rule check or a
reminder; another agent's message ends it, so the rules then read only the
replies written after that message. The rules cannot tell which agent
wrote: a message from one of two receivers ends the wait too, as reading
the last reply alone did before 0.69.0. This matters only for a handoff
with no id (`tern send`): the handoff tool's `expects_reply` sets the
wait of its own handoffs.

A classified `awaits` is about a build, a review or a person as often as
about an agent. It places an agent within a crew only when the turn handed
work to a receiver with a handoff that has no id (`tern send`), as the
phrase rules' `awaits` does; a turn with no such handoff stays in needs you
and nests nothing. A turn with such a handoff and a wait on a build is
indistinguishable from a wait for that receiver: the reason carries no
more than the wait's quote.

*A turn of several replies* (0.69.0; user, 2026-11-07: "i can see it
failing if the main response is followed by a post hook ans quick follow
up ... and the latter is judged not the real response"). A turn is
everything from your prompt to the next one. After a complete reply, a
hidden message can make omp go on: a rule check (`ttsr-injection`, such as
your `no-narrative-framing-judged`), an advisor's review, a background
job's result, one of omp's reminders ("You stopped with 1 incomplete todo
item(s)"), another agent's message, or a stop hook that leaves no entry.
The agent's next message then often corrects one fact ("The rest of my
previous reply is still correct.") while the reply before it asked the
question. Each reply keeps what made omp write it (Contracts.AFTER: "a
rule check", "an advisor review", "an omp continuation", …). The classifier
reads the whole turn, not only these replies: every visible text block the
agent wrote, in order, each named by what came just before it (the message
that started the turn, tool results, your answer in a dialog, its own earlier
text, or a hidden message by those same names, `a hidden system message to
the agent` for a kind with no name), so the reply that asked and the later
one that corrected a fact are both read, and a request in either is a
request. It reads at most 20,000 characters of text, the end kept. The open
card shows every reply in
order, each later one under a hairline that says what came before it. An
earlier reply longer than three lines shows its first lines under a fade,
with a small down chevron below (0.135.0, the chevron 0.135.3); a tap opens
it whole, its chevron then points up, and another tap cuts it again.

## Reports that leave by themselves

(experimental, 0.70.0, off by default;
user, 2026-11-07: "default stay, experimental dismiss setting"; "evidence
will decide"). A finished turn stays in the queue until you prompt or
dismiss it. With **Dismiss reports by themselves (experimental)** on, a
finished turn in which the classifier found no request (`done`, source
classifier: no request, and no wait on someone else either) leaves the queue
at once, as `d` would: it moves to idle, and its row reads `auto` before the
dismissed check (its tooltip says why), and the note says `a report moved to
idle by itself`. Since 0.71.0 the rule has no confidence to meet: the
classifier gives none, and `done` from the phrase rules never counts.
Only the report of the turn that ended
this spell goes: its message was written at least a second after a poll first
saw the agent working (`since` entries now keep `from_at`, the whole second
the state before began), so the turn before it never qualifies.
A card may still show a report written up to a minute before the spell
(a short new turn whose facts have not arrived yet), but none of those
leaves by itself. Never a wait for input, a failed turn, a restart's idle,
an agent Tern no longer draws, a reason from the phrase rules, a handoff
that crews mark `Not started` or `unanswered`, or a spell whose working start
no window saw. It comes back to the queue when its state changes, as any
dismissed agent does. Tern's own alert for it stays (clearing it would pass
the focus through its pane). Evidence (verb study, 2026-11-08, 400 of
the user's turns): the default model then, GLM 5.3, found no request in 85, 74 and
73 turns over three runs; in 1 of these 232 turns one of two other models
marked a request as required, and in none did both of them or the panel
majority. One in 232 cannot rule out a rate up to about 1 in 40. GLM 5.3
Flash, the cheaper choice, varied more: its no-request turns held such a
request in 3 of 4 runs (up to 3 in 91). With only the feed's reply ends (no
text written between tool calls), 2 of 86 no-request turns were blocking,
which is why the classifier reads the transcript first. The 0.70.0 rule
(the judge at confidence 1.0, tested on 26 sampled turns of 344) is gone
with the judge.
