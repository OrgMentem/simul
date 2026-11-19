---
hide:
  - toc
---

# Quick replies

The quick-reply bar shows the actions whose states hold now, in your list's
order (settings, **Replies**). On a classified turn the asks decide the
answer buttons: none gives **keep going**, one gets buttons by what answers
it, two or more get the ask button.

<div class="simul-diagram-wrap">
--8<-- "docs/assets/diagrams/quick.svg"
</div>

## The default actions

`Contracts.ACTIONS` (`lib/contracts.luau`); each sends its text as written.

| Button | Shows when | Sends |
| --- | --- | --- |
| yes | it asks (`asks`), and a plain yes or no answers it | `yes` |
| no | the same | "No, do not do that. Tell me in two sentences what you would do instead." |
| you decide | its one ask is a pick (`choice`) the agent recommends nothing for | "You decide: pick the option you recommend and go ahead." |
| advise me | the same | "Which option do you recommend, and why? …" |
| keep going | it asks nothing (`offers`) | "Keep going. Do not stop while you still owe work I asked for. …" |
| continue | any finished turn | `.` |
| retry | the turn failed | `/retry` |
| work through it | the turn failed, or a to-do is blocked | "This is not a hard blocker. …" |
| simplify | a reply of 560 or more characters, or it asks | a `/btw` that explains the reply for a low-context reader |
| recap | any finished turn, or while it works | a `/btw` recap |
| hand off | context at 60 % or more | `/handoff` |
| status, wrap up, then test | while it works (then test goes after the turn) | a `/btw`, or text that steers |

`⌃1`–`⌃4` send the first four of these buttons on a card that is not
working; they never press an option or **done**.

## The states on a classified turn

`Quick.holds` and `Quick.no_plain` (`lib/quick.luau`) count the turn's asks
(decide, tell, sign in, with words), required or not:

| Asks | `asks` | `offers` | The answer buttons |
| --- | --- | --- | --- |
| 0 (only steps or waits) | no | yes | **keep going** |
| 1 | yes | no | by its answer (below) |
| 2 or more | yes | no | no yes or no; the ask button, with the count of asks not answered, opens the tray |

One ask, by its `answer`:

| Its answer | The bar |
| --- | --- |
| yes or no (or no answer word) | **yes**, **no** |
| a pick with options | each option, sending its own words (★ on the recommended one); **you decide** and **advise me** only when it recommends none |
| a pick with no options | **you decide**, **advise me** |
| which of these | **Pick some…**, which opens its toggles |
| an open question | no answer button; the field's placeholder says what it asks |
| a sign-in | **done**, which sends "Done, I signed in." |

Steps beside the one ask change nothing. An option or **done** goes only
while the card still asks what it was drawn for, also when a cold cache held
the send first.

On a turn the phrase rules read, or a signal: `asks` shows yes and no,
`offers` keep going, `failed` retry and work through it, `blocked` work
through it.

## Why it is built this way

- **One tap where one tap answers.** On 200 of the user's turns the 0.186 bar
  held his actual reply as one tap in 18 % of the turns, against 6 % for the
  0.185 bar, which dropped yes and no as soon as a step stood beside a
  question (`dev/research/card-bench/`).
- **No yes or no for two asks.** A plain yes would not say which ask it
  answers; the marks and the tray answer each one by name.
- **Your list.** The settings' **Replies** page edits each button's label,
  text and states; this page describes the defaults.
