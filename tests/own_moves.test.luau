--!nonstrict
-- Run with: luau tests/own_moves.test.luau
-- Your own moves (lib/own_moves.luau): which records count as an act that
-- moves an agent, the crew card each act lands on, and how long a note lasts.
-- roster.luau `repair` hands the open card on after such an act, and takes it
-- along to its agent's new lane otherwise (tests/open_follow.test.sh).

local C = require("../lib/contracts")
local OwnMoves = require("../lib/own_moves")

local T = require("./helpers/check")
local check = T.check

local function sorted(panes)
	local out = table.clone(panes)
	table.sort(out)
	return table.concat(out, ",")
end

do
	check("a send moves its pane", sorted(OwnMoves.panes({ id = "1", gen = "g", act = "send", pane = 7, at = 0 })) == "7")
	check("a restart moves its targets, which the payload names",
		sorted(OwnMoves.panes({ id = "1", gen = "g", act = "restart", at = 0,
			payload = { targets = { { pane = 9, identity = { pane = 9 } }, { pane = 4, identity = { pane = 4 } } } } })) == "4,9")
	check("reading a card's text moves nothing", #OwnMoves.panes({ id = "1", gen = "g", act = "text", pane = 7, at = 0 }) == 0)
	check("neither does a model press", #OwnMoves.panes({ id = "1", gen = "g", act = "model-cycle", pane = 7, at = 0 }) == 0)
end

do
	-- A worker 12 of a crew whose lead 10 a Focus view hides: the raw list
	-- has the worker on 10's card, the list on screen on its sublead 11's.
	local raw = { agents = { { pane = 12, crew = 10 }, { pane = 11, crew = 10 }, { pane = 10, crew = 10 } } }
	local shown = { agents = { { pane = 12, crew = 11 }, { pane = 11, crew = 11 } } }
	local acted = { [3] = 1000 }
	local now = 1000 + C.TIME.own_move_ms + 1
	OwnMoves.note(acted, { 12 }, raw, shown, now)
	check("an act notes its pane and the crew card it sits on in either list",
		acted[12] == now and acted[10] == now and acted[11] == now)
	check("an older note goes", acted[3] == nil)
	check("a move soon after is yours", OwnMoves.yours(acted, 11, now + C.TIME.own_move_ms))
	check("a move later is not", not OwnMoves.yours(acted, 11, now + C.TIME.own_move_ms + 1))
	check("nor a move of a card you did not act on", not OwnMoves.yours(acted, 5, now))
	OwnMoves.note(acted, { 5 }, nil, nil, now)
	check("no list notes the pane alone", acted[5] == now)
end

T.done()
