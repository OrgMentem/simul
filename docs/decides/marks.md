---
hide:
  - toc
---

# Marks on the reply

The open card marks each request of a classified turn where the reply says
it, in the agent's own words. A tap on a mark opens a small card with the
request's answers. An answer writes one line into the card's reply field;
nothing goes until you send.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/marks.svg"
</div>

## Which requests get a mark

`Asks.items` (`lib/asks.luau`) takes the classifier's requests while the
agent is idle, with the setting **mark what a reply asks** on and the
classifier on. A wait is no item. A request with neither a quote nor a need
is no item either.

`Asks.layout` finds each quote in the reply word for word (`string.find`,
no guessing): outside code, inside one block (one cell of a table), not
overlapping an earlier mark. A quote it cannot find gets no mark.

| Group | Found in the reply | Not found |
| --- | --- | --- |
| ask | a highlight in the group's tone; a number when the turn has two or more asks; in the pop-out's ← n of N → | listed in the tray, which the ask button opens |
| step | a quiet underline in the group's tone; no number; in no sequence | no control on the card (answer it in the field) |
| wait | — | — |

The tones are the header pill's (`Palette.tone`): in the default signal
palette an ask is orange and a step grey; in multicolour an ask is purple
and a step blue; in mono both are grey. An answered mark turns green, its
badge the answer (`✓ yes`).

## The answers of a mark

`Asks.choices`:

| Request | Its pop-out offers |
| --- | --- |
| a yes-or-no decision | Yes, No (★ on the one the agent recommends), Write |
| a pick with options | each option (★ on the recommended one), Your call and Advise me when it recommends none, Write |
| "which of these" | a toggle for each option, Write |
| an open decision or question | Write, Your call, Later |
| a question (tell) | Answer, Your call (only when the agent could find out itself), Later |
| a sign-in | Done, Later |
| a step | Problem… (it writes `problem: ` and gives the field the keys), You do it (only when the agent could do it) |

After an answer to an ask the pop-out goes on to the next marked ask with
no answer; after a step's it closes. **Your call on all** (the tray) gives
every unanswered ask the agent's recommendation, else your call.

## The field's lines

`Asks.compose` writes one line per answered request, in the agent's order,
and keeps your own lines after them:

```
Restart the mail daemon on the Mac: problem: it asks for a password
1. Give the account name for the rules: user@example.com
2. “Should the new rules replace the old ones or sit beside them?”: yes
```

- An ask's line has its mark's number when the turn has two or more asks;
  a step's line has none.
- A yes-or-no decision quotes the agent's question, so "yes" answers it;
  the rest use the classifier's words, which an option answers.
- The field is the answers' only copy: `Asks.read` finds them again in its
  lines, so an edit there is an edit of the answer, and a reload loses
  nothing. No line's start begins another's (`Asks.prefixes`), so a line
  reads back as one request whatever its answer says.

## Why it is built this way

- **The agent's words, not a summary.** The mark shows where the agent
  asked, so you read the question in its place.
- **Asks count, steps do not.** A step (check this, run that) is something
  you may do; nothing in the agent's turn waits on a word about it. On 200
  of the user's turns a card that counts every ask and gives no step the bar
  was the same card in three runs for 72 % of the turns, against 51 % for
  the 0.185 card (`dev/research/card-bench/`).
- **Nothing sends by itself.** A pick writes a line you can read and
  change; only Send sends.

The marks' screenshots and every detail: [Replying](../guide/replying.md),
*What a reply asks, marked on it*.
