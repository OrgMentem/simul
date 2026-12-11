--!strict
-- Your own moves (0.380.2): when the list shows the open card's agent in
-- another lane, the card goes along to that lane (roster.luau `repair`),
-- unless your act on it in Simul moved it a moment before. Then the open card
-- hands on to the nearest card of its old lane, as a close does (user,
-- 2026-12-11: a message from another agent started the open card's next turn
-- while he read it, and "i was yanked to the top card").
--
-- An act counts when its outbox record names an act that can move an agent
-- (Contracts.MOVING_ACTS), and so does a crew change (`crew-leave`,
-- `crew-join`), which goes to kv instead. The note lasts TIME.own_move_ms.
local C = require("./contracts")
local Model = require("./model")

local OwnMoves = {}

-- The panes that the act of `record` can move to another lane: its pane, and
-- a restart's targets (the sheet names them in the payload, not the pane).
function OwnMoves.panes(record: C.Action): { number }
	local out: { number } = {}
	if not C.MOVING_ACTS[record.act] then
		return out
	end
	if record.pane ~= nil then
		table.insert(out, record.pane)
	end
	local targets = if type(record.payload) == "table" then record.payload.targets else nil
	if type(targets) == "table" then
		for _, target in targets do
			if type(target) == "table" and type(target.pane) == "number" then
				table.insert(out, target.pane)
			end
		end
	end
	return out
end

-- Notes `now` (tern.now() ms) as an act on each of `panes`, and on the crew
-- card each one sits on in `raw` (the list taken in) and in `shown` (the list
-- the roster draws: a Focus view rebuilds a crew under a lead it shows). The
-- open card is that crew's card. Notes older than TIME.own_move_ms go.
function OwnMoves.note(acted: { [number]: number }, panes: { number }, raw: C.List?, shown: C.List?, now: number)
	for pane, at in acted do
		if now - at > C.TIME.own_move_ms then
			acted[pane] = nil
		end
	end
	local function crew_of(list: C.List?, pane: number)
		local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
		if agent ~= nil and agent.crew ~= nil then
			acted[agent.crew] = now
		end
	end
	for _, pane in panes do
		acted[pane] = now
		crew_of(raw, pane)
		crew_of(shown, pane)
	end
end

-- Whether your act moved the card of `pane` a moment ago.
function OwnMoves.yours(acted: { [number]: number }, pane: number, now: number): boolean
	local at = acted[pane]
	return at ~= nil and now - at <= C.TIME.own_move_ms
end

return OwnMoves
