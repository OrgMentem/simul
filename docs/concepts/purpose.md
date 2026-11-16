# What it is for

Agent Radar exists to spend your attention well. Many agents work for you at
once, and a turn ends when an agent stops and waits for you. Each minute of
your attention should go to an agent that waits for something only you can
give, and each switch to an agent should cost you as little as possible.

**The need, measured.** A study of the user's own sessions (2026-11-08) covered
1,397 turns from August to November 2026, in the 128 sessions active since
2026-10-01, and three models (GLM 5.3, DeepSeek 4.1 Flash and GPT-6.1) rated
400 of them:

- When a turn ended, a median of 4 other agents already waited for the user
  (p75 8, at most 13). The count includes only the turns in the study, so the
  real number is higher.
- In the 400 turns the agents made 1,038 requests of the user. He answered 31 %
  of them, and 57 % of his replies started something new.
- 77 % of the requests did not block the agent, and 26 % were steps that the
  agent could have done itself.

So most turns can wait, and the few that cannot are hard to find among the
rest. Agent Radar works toward four goals:

| Goal | What Agent Radar does now | What the study measured |
| --- | --- | --- |
| Fewer interruptions | A turn that asks for nothing can leave the queue: you dismiss it with `d`, or the classifier moves a report out by itself (**dismiss reports by themselves**, experimental, 0.70.0, off by default; see **Why an agent needs you**). | 18 % of the turns asked for nothing. Asked "does the agent ask anything?" about each whole turn, the judge of 0.70.0 (omp's judge model, Jev 1.14) would have moved 16 % of the turns out (P below 0.1), none that blocked. |
| The right order | The queue puts the agent whose cache runs out soonest first; where the cache does not decide, the reason on the card does, and a classified request to do something or to wait weighs as an offer (see **The queue**). | 75 % of the requests that blocked were decisions, information from the user, or sign-ins; these kinds were 43 % of all requests. A full ordering by the kind of request is not built: only decide, tell and sign in rank above do and wait. |
| A cheaper switch | The card shows the reason and the sentence that asks, and takes a reply or a dialog answer, so you can answer from the card without opening the pane. | The user answered 49 % of the decisions and 15 to 24 % of the changes, checks and commands asked of him. Showing the kind of request on the card is not built. |
| Fewer requests at the source | The feature is not built. The plan is to count, for each project, the steps that agents ask of you but could do themselves, as input for the agents' rules. | 52 % of the changes, checks and commands were such steps. The models agreed only moderately on which ones, so the count is not reliable yet. |

**Reading the kind of request.** The judge that 0.70.0 shipped (one fixed
choice about the whole turn) reads a turn well enough to find a report, but
not to name what the turn asks: 55 % of the turns with
requests asked for more than one kind of thing, mostly optional next steps, so
many turns have no single main request. A model that copies out each request
and names its kind in the same call agreed with the other two models at
0.72 to 0.79 (Cohen's kappa, the agreement beyond chance, averaged over the kinds),
against 0.44 for the judge alone. GLM 5.3 (median 1.9 s and about $0.003 a
turn at list price) gave the same results run after run; GLM 5.3 Flash costs
a seventh as much but varied more. That call is the classifier of 0.71.0 (see
**Why an agent needs you**).
A permission and a choice count as one kind, a decision: the models
cannot tell the two apart reliably.

**Limits of the study.**

- "Is the agent blocked?" is a weak question: each model agreed with the other
  two at a kappa of only 0.45 to 0.84. The kind of request is the better signal
  for the order.
- The numbers show where the user's attention went before these features. They do
  not show that Agent Radar shortens the waits. That needs the time from a
  blocking turn to his first look at the agent, measured before and after.
