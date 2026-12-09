--!strict
-- The open card while omp's swipe deck waits in it (user, 2026-12-09:
-- design C of the deck-fill prototype, "deploy UI C"). On a phone the card
-- takes its whole lane (cards.css `is-deck-fill`) once you entered the deck:
-- a tap in the card's text or deck, an answer, Undo or Start over. Before
-- that the carousel stays as it is, so a pass through the cards by their
-- headers goes on (user, 2026-12-09: "the prior/next card headers should
-- only change when the user 'enters' the deck card"). Tern sends a block no
-- scroll event, so a scroll of the card's text cannot enter it.
--
-- Once entered, and after each answer, the deck's top comes into view once:
-- a "start" reveal of the drawer in the card's text box. Never its end, and
-- never again until the next act: a deck taller than the box lost its top to
-- the end, and a scroll up to it was sent back down (user, 2026-12-09).

local C = require("./contracts")
local Model = require("./model")

local DeckFill = {}

-- How long an act waits for its deck to move before its reveal is let go.
local MOVE_S = 5

type State = {
	pane: number,
	ask: string,
	-- The reveal still to go: once the deck left `from` (the place it
	-- had at the act), or at once when `from` is nil; nil when it went.
	reveal: boolean,
	from: string?,
	at: number,
}

-- Per roster (the host VM serves them all).
local entered: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
-- A roster whose filled card stayed open when its deck ended: its card goes
-- back to its place in the carousel.
local ended: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function ask_of(dialog: C.Dialog?): string?
	local tree = if dialog ~= nil then dialog.tree else nil
	return if tree ~= nil then tostring(tree.id) else nil
end

local function place(agent: C.Agent, deck: C.Deck): string
	return string.format("%d:%d:%s", agent.pane, deck.at, tostring(deck.done))
end

-- The open card's agent, its live deck and the deck's ask id, or nil.
local function open_deck(ui: C.Ui, list: C.List?): (C.Agent?, C.Deck?, string?)
	if ui.view ~= "agents" or list == nil then
		return nil, nil, nil
	end
	local agent = Model.by_pane(list.agents, C.open_pane(ui))
	if agent == nil then
		return nil, nil, nil
	end
	local dialog, live = Model.live(agent)
	if live == nil or live.deck == nil then
		return agent, nil, nil
	end
	return agent, live.deck, ask_of(dialog)
end

-- You entered the deck of `agent`'s card. `moves`: the act moves the deck
-- (an answer, Undo, Start over), so its reveal waits until the list shows
-- the deck moved.
function DeckFill.enter(roster: any, agent: C.Agent, dialog: C.Dialog, live: C.Live, moves: boolean)
	local ask = ask_of(dialog)
	if live.deck == nil or ask == nil then
		return
	end
	entered[roster] = {
		pane = agent.pane,
		ask = ask,
		reveal = true,
		from = if moves then place(agent, live.deck) else nil,
		at = os.time(),
	}
end

-- `is-deck-fill` on the root while the open card shows the live deck you
-- entered. A deck that ended, another card or a closed one ends it.
function DeckFill.root_class(roster: any, ui: C.Ui, list: C.List?): string
	local state = entered[roster]
	if state == nil then
		return ""
	end
	local agent, deck, ask = open_deck(ui, list)
	if agent == nil or agent.pane ~= state.pane or deck == nil or ask ~= state.ask then
		entered[roster] = nil
		if agent ~= nil and agent.pane == state.pane then
			ended[roster] = true
		end
		return ""
	end
	return " is-deck-fill"
end

-- True once after the filled card's deck ended while the card stayed open.
function DeckFill.ended(roster: any): boolean
	local was = ended[roster] == true
	ended[roster] = nil
	return was
end

-- Whether `pane`'s deck is the one you entered: its text box is yours to
-- scroll, so the card's own scroll to its end (lib/v_prompt.luau `peek`,
-- which a new answer in the transcript or a resize starts again) does not
-- go. On the iPhone the deck's top did not stay in view after an answer
-- (user, 2026-12-09); an end scroll riding with the reveal's frame is the
-- likely cause (inferred: the fixture sandbox did not show it).
function DeckFill.holds(roster: any, pane: number): boolean
	local state = entered[roster]
	return state ~= nil and state.pane == pane
end

-- The pane whose deck comes into view now, on a touch-sized pane
-- (`ui.return_touch`, the phone's), or nil; and whether its every card has
-- an answer (`done`): then the box goes to its end once, where the tally's
-- Submit is, not to the deck's top (user, 2026-12-09: "after the last card
-- i have to scroll down to submit").
function DeckFill.reveal(roster: any, ui: C.Ui, list: C.List?): (number?, boolean)
	local state = entered[roster]
	if state == nil or not state.reveal then
		return nil, false
	end
	local agent, deck = open_deck(ui, list)
	if agent == nil or deck == nil or agent.pane ~= state.pane then
		return nil, false
	end
	if state.from ~= nil and place(agent, deck) == state.from then
		if os.time() - state.at > MOVE_S then
			state.reveal = false
		end
		return nil, false
	end
	state.reveal = false
	return if ui.return_touch == true then agent.pane else nil, deck.done
end

return DeckFill
