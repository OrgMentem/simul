# Prototype: cancelled ask

User, 2026-12-08: "i'd like to improve the experience of cancelling an ask
tool in simul. currently the card disappears and re-enters the queue, but with
no context".

## Cause

- omp aborts the turn when you cancel an `ask`: the tool result is `Ask tool
  was cancelled by the user`, then an empty `aborted` assistant message.
- The pane goes `waiting_input` → `idle` with no work between. Before this
  branch, `simul.finished` counted an idle spell only after `working` (or a
  Tern alert), so the card left Needs you and came back a moment later as a
  new arrival when Tern's alert landed.
- The turn has no final message, so the open card showed only the
  "Question cancelled" bubble. An ask that put everything in its form (most
  do, ADMIN in the report did) showed nothing of what it asked.

## What the branch does

- `lib/simul.luau` `finished`: an idle spell after `waiting_input` is a
  finished turn. The card stays in Needs you through the cancel. Not behind
  the bar.
- `lib/transcript.luau` `Transcript.cancelled_ask`: what the cancelled call
  showed with its form (`said`), its form (`Form.parse_parts`), the first
  question of an ask without html, and when you cancelled it.
- `roster.luau` `build_detail` puts it in `detail.cancelled`; `local_text`
  gives the turn's text from it, so the card does not ask the window for a
  message that does not exist.
- `lib/v_cancelled.luau` draws the question under the agent's text.

## Designs (`[` `]`)

- **0 today**: the cancelled bubble alone.
- **A question kept**: your prompt stays on top; what the agent said; the
  question in a dashed box headed "Question cancelled · You · 4m", dimmed,
  with its options and text fields' hints.
- **B question folded**: today's bubble on top; what the agent said; the box
  folded to its first question; a tap opens it.

## Try

`prototype/cancelled/run` (sandbox `cancelled`, scenario `cancelled`). MAIL
said why it asks; DEPS put everything in its form.

## Not proven

- A real omp cancel in a sandbox: the transcript path is covered by
  `tests/transcript.test.luau` with omp-shaped entries (cancel result, then an
  empty aborted message), not by a live omp.
- The feed-only path (a pane whose transcript read lags its feed) shows the
  box once the transcript read has the ask.
- Phone presets are a Mac window in the phone shell, not the iPhone.

## Verdict

(pending)
