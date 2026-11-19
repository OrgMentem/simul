---
hide:
  - toc
---

# The queue

Every poll (3 s) the window puts each agent in one lane: needs you, working
or idle. Then it orders the needs-you lane by what waiting costs. The
hotkey, the bar item and the widget follow the same order.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/queue.svg"
</div>

## The lanes

`simul.needs_you` and `WModel` (`simul.luau`, `lib/wmodel.luau`):

1. **A crew link places it first** (`Links.place_all`, `lib/links.luau`): an
   agent that waits on another sits in the working lane under it; a handoff
   nobody took, or a reply that never came, puts the sender in needs you
   ("not started", "unanswered").
2. **Dismissed or snoozed:** the idle lane, with the card's needs-you
   header kept.
3. **Needs you:** Tern reports `waiting_input`, Tern no longer draws the
   pane, or the agent finished a turn (it was working, or Tern alerted it).
4. **Working**, else **idle**.

The working lane shows the longest working first. The idle lane shows warm
caches first, by deadline, then cold ones, newest first.

## The needs-you order

`simul.queue_before` compares two agents by these keys, in turn:

| Key | Rule |
| --- | --- |
| 1. The cache clock's rank | expiring (in its last quarter) 1, warm 2, unknown 3, cold 4 |
| 2a. Ranks 1 and 2 | the earliest cache deadline first |
| 2b. Ranks 3 and 4 | the reason's weight, lowest first |
| 3. The wait | the agent that has waited longest first |
| 4. The pane | the lowest pane number first |

The weights (`IMPORTANCE`, `simul.luau`):

| Weight | Reasons |
| --- | --- |
| 1 | not drawn, dialog, waiting |
| 2 | asks |
| 3 | offers |
| 4 | blocked, failed |
| 5 | not started, unanswered, awaits |
| 6 | done, finished |

A classified `asks` turn weighs by its main request (`simul.queue_kind`):
the first request of the earliest group in decide › tell › sign in › step ›
wait. An ask (decide, tell, sign in) weighs as `asks` (2); a step or a wait
weighs as `offers` (3). A turn with any ask has an ask as its main request,
so the queue's `offers` is the card's **keep going**: a turn that asks
nothing.

The cache clock: the prompt cache lives 5 minutes at Anthropic, 30 minutes
at OpenAI (GPT-5.6 and later), 5 minutes for older OpenAI models and 3
minutes at Google, unless the transcript says otherwise
([The prompt cache](../concepts/prompt-cache.md)).

## Why it is built this way

- **The cache decides where it can.** An agent whose cache is about to go
  cold costs a full re-read if you wait; one that is cold already costs the
  same later. So the expiring and warm ones come first, by deadline.
- **The reason decides where the cache does not.** In ranks 3 and 4 an open
  question or a dialog (the turn waits on you) comes before an offer, a
  failure or a report.
- **`required` plays no part.** The queue reads the kind and the main
  request's group only; the card does the same since 0.186.0.

With **all windows** on, `WModel.merge` ranks every window's needs-you
agents with the same keys. With the experimental **auto-dismiss**, a turn
the classifier reads as `done` leaves the queue by itself. Focus areas hide
agents from every list but never reorder the queue.
