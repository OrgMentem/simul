--!strict
-- The open card while omp's swipe deck waits in it (user, 2026-12-09:
-- design C of the deck-fill prototype, "deploy UI C"). On a phone the card
-- takes its whole lane (cards.css `is-deck-fill`), and its text box goes to
-- its end when the deck comes up and after each answer, so the deck's card
-- and its buttons stand in view without a scroll each.

local C = require("./contracts")
local Model = require("./model")

local DeckFill = {}

-- The open card's agent and its live deck, or nil.
local function open_deck(ui: C.Ui, list: C.List?): (C.Agent?, C.Deck?)
	if ui.view ~= "agents" or list == nil then
		return nil, nil
	end
	local agent = Model.by_pane(list.agents, C.open_pane(ui))
	if agent == nil then
		return nil, nil
	end
	local _, live = Model.live(agent)
	if live == nil or live.deck == nil then
		return nil, nil
	end
	return agent, live.deck
end

-- `is-deck-fill` on the root while the open card shows a live deck.
function DeckFill.root_class(ui: C.Ui, list: C.List?): string
	local _, deck = open_deck(ui, list)
	return if deck ~= nil then " is-deck-fill" else ""
end

-- Per roster (the host VM serves them all): the deck place whose text box
-- went to its end last.
local seen: { [any]: string } = setmetatable({}, { __mode = "k" }) :: any

-- The pane whose text box goes to its end now: the open card's deck came up,
-- or its card on top changed, on a touch-sized pane (`ui.return_touch`, the
-- phone's). Once per change.
function DeckFill.scroll(roster: any, ui: C.Ui, list: C.List?): number?
	local agent, deck = open_deck(ui, list)
	if agent == nil or deck == nil or ui.return_touch ~= true then
		seen[roster] = nil
		return nil
	end
	local key = string.format("%d:%d:%s", agent.pane, deck.at, tostring(deck.done))
	if seen[roster] == key then
		return nil
	end
	seen[roster] = key
	return agent.pane
end

return DeckFill
