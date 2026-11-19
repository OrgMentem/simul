---
hide:
  - toc
---

# How Simul decides

Simul reads each finished turn once and keeps one **reason** for it. Three
parts of the roster read that reason: the **queue** (which lane an agent is
in, and the order of the needs-you lane), the **marks** on the open card's
reply, and the **quick-reply bar**. The pages in this section draw each
decision and say what it reads and why. They describe Simul 0.186.0.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/overview.svg"
</div>

## The reason

Every agent that needs you has one reason. Its fields
(`Contracts.Reason`, `lib/contracts.luau`):

| Field | What it holds | Who sets it |
| --- | --- | --- |
| `kind` | `asks`, `awaits`, `done`, `offers`, `blocked`, `dialog`, `waiting`, `failed`, `undrawn`, `not_taken`, `unanswered`, `finished` | a signal, the classifier or the phrase rules |
| `source` | `signal`, `classifier` or `rules` | the part that set the kind |
| `need` | the card's sentence: the main request's words, or the signal's | the same part |
| `requests` | at most 6 requests, in the agent's order; only from the classifier | the classifier |

A **request** is one thing the agent's text asks of you. The classifier
gives each request these fields:

| Field | What it holds | Read by |
| --- | --- | --- |
| `kind` | one of the nine kinds below; it gives the group | the queue, the marks, the bar, the header |
| `quote` | the agent's own words, checked against its text | the marks (where to draw), the card's sentence |
| `need` | what you must do, 4 to 12 plain words | the marks' pop-out, the field's lines, the placeholder |
| `answer` | `yes_no`, `choice`, `several` or `open` | the marks' pop-out, the bar |
| `options`, `recommended` | the options of a pick, and the one the agent recommends | the pop-out, the bar's option buttons |
| `only_user` | false when the agent could do it itself | the pop-out (**You do it**, **Your call**) |
| `required` | false when the agent can go on without it | nothing (see [Coherence](coherence.md)) |

## The groups

The nine kinds fall into three groups. The group, not `required`, decides
what the card does with a request (0.186.0).

| Kind (prompt category) | Group | On the card |
| --- | --- | --- |
| decide (1), provide information (2, "tell"), authenticate (4, "sign in") | **ask** | a highlight, numbered when the turn has two or more asks; it can take the bar, the tray and the ask button's count |
| check (3), run (5), change (6), use (7), contact (8) | **step** | a quiet underline with no number; never on the bar and never counted |
| wait or refrain (9) | **wait** | no mark |

The header's pill shows the group of the turn's **main request**: the first
request, in the agent's order, of the earliest group in decide › tell ›
sign in › step › wait. The queue weighs the turn by the same request.

## Who reads what

| Decision | Reads | Page |
| --- | --- | --- |
| The turn's reason and requests | the turn's text, the pane's state, the host's facts | [The classifier](classifier.md) |
| The agent's lane and its place in the queue | the reason's kind; for a classified turn, the main request's group; the prompt cache's clock | [The queue](queue.md) |
| The marks on the reply and their pop-outs | each request's group, quote, need, answer, options, `only_user` | [Marks](marks.md) |
| The quick-reply bar, the ask button and the field's placeholder | the asks' number and the one ask's answer and options | [Quick replies](quick-replies.md) |

Where the parts agree, where they do not, and what to measure next:
[Coherence](coherence.md).
