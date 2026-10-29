--!strict
-- Drafts and the reply editor (wave 1, Editor slice), block side. One draft per
-- agent in the roster's UI state (lib/contracts.luau `Draft`), edited with
-- lib/textedit.luau. A quick reply only fills the draft; only ⌘⏎ or the send
-- button makes a send action; no send to an agent that Model.can_send refuses.

local C = require("./contracts")

local Reply = {}

-- The agent's draft, created on first use with the identity the block sees.
function Reply.draft(ui: C.Ui, agent: C.Agent, now: number): C.Draft
	error("not built yet: Reply.draft (wave 1, Editor slice)")
end

-- Fills the draft with a quick reply (Mac: the editor; phone: the review line).
function Reply.quick(draft: C.Draft, text: string)
	error("not built yet: Reply.quick (wave 1, Editor slice)")
end

-- An editor key. Returns "send", "leave", "quick:<n>" (⌥1..⌥4), "cycle:+1",
-- "cycle:-1", or nil when the editor handled the key itself.
function Reply.key(draft: C.Draft, key: any): string?
	error("not built yet: Reply.key (wave 1, Editor slice)")
end

-- The draft's text.
function Reply.text(draft: C.Draft): string
	error("not built yet: Reply.text (wave 1, Editor slice)")
end

-- The send action for the outbox (id from ui.gen and ui.counter, which it
-- advances); nil for an empty draft or one already sending.
function Reply.action(ui: C.Ui, draft: C.Draft, roster_pane: number, now: number): C.Action?
	error("not built yet: Reply.action (wave 1, Editor slice)")
end

-- Applies an ack to its draft: sending, queued, confirming, sent (the draft
-- clears), not_sent, not_delivered, unconfirmed (the text stays; no retry).
function Reply.on_ack(draft: C.Draft, ack: C.Ack)
	error("not built yet: Reply.on_ack (wave 1, Editor slice)")
end

return Reply
