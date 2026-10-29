--!strict
-- One agent's card (wave 2, Agents view slice; CSS in cards.css). The lanes
-- use the full form; the projects view's needs-you strip uses the compact form
-- (this signature is the contract between those two slices).
--
-- The card's key is `a<pane>`. Its form follows `agent.lane`:
--   needs   reason label (Model.reason_label), the cache clock along the bottom
--           edge (Model.clock), title, tag, project, the need sentence or the
--           last message. Open (`ctx.ui.open == agent.pane`, full form only):
--           the whole question (tern.ui.md, scrolling inside the lane), a
--           dialog's options read-only with `answer in its pane`, quick replies,
--           the reply editor at `reply.editor` (Contracts.path_editor) when
--           Model.can_send, the to-do list, the last tools, jump and dismiss.
--   working lamp, title, phase, done of total, the current step, context chip;
--           a loop holder names the partner that waits on it.
--   idle    one line: the project dot, the title, the age.
--   fleet   parked (bring back), exited (close), with care chips.
-- Untrusted agent text: never a link that runs anything (base.css hides Run).

local C = require("./contracts")

local Card = {}

export type Form = "full" | "compact"

function Card.render(ctx: C.ViewCtx, agent: C.Agent, form: Form): any
	error("not built yet: Card.render (wave 2, Agents view slice)")
end

return Card
