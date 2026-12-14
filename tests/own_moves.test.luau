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
	local raw = { agents = { { pane = 7, lane = "working", state = "working" } } }
	check("a send to an agent that works moves nothing", #OwnMoves.panes({ id = "1", gen = "g", act = "send", pane = 7, at = 0 }, raw) == 0)
	check("an interrupt of it does", sorted(OwnMoves.panes({ id = "1", gen = "g", act = "interrupt", pane = 7, at = 0 }, raw)) == "7")
	check("a restart moves its targets, which the payload names",
		sorted(OwnMoves.panes({ id = "1", gen = "g", act = "restart", at = 0,
			payload = { targets = { { pane = 9, identity = { pane = 9 } }, { pane = 4, identity = { pane = 4 } } } } })) == "4,9")
	check("reading a card's text moves nothing", #OwnMoves.panes({ id = "1", gen = "g", act = "text", pane = 7, at = 0 }) == 0)
	check("neither does a model press", #OwnMoves.panes({ id = "1", gen = "g", act = "model-cycle", pane = 7, at = 0 }) == 0)
	check("nor a recall from omp's queue", #OwnMoves.panes({ id = "1", gen = "g", act = "recall", pane = 7, at = 0 }, raw) == 0)
	check("nor an alert time", #OwnMoves.panes({ id = "1", gen = "g", act = "dismiss", pane = 7, at = 0, payload = { mode = "alert", alert = "30" } }, raw) == 0)
	local idle = { agents = { { pane = 8, lane = "idle", state = "idle" }, { pane = 9, lane = "needs", state = "idle" } } }
	check("nor a dismissal of a card outside needs you", #OwnMoves.panes({ id = "1", gen = "g", act = "dismiss", pane = 8, at = 0 }, idle) == 0)
	check("nor a snooze of one", #OwnMoves.panes({ id = "1", gen = "g", act = "dismiss", pane = 8, at = 0, payload = { mode = "snooze" } }, idle) == 0)
	check("a dismissal in needs you moves it", sorted(OwnMoves.panes({ id = "1", gen = "g", act = "dismiss", pane = 9, at = 0 }, idle)) == "9")
	check("and a wake moves an idle card", sorted(OwnMoves.panes({ id = "1", gen = "g", act = "dismiss", pane = 8, at = 0, payload = { mode = "wake" } }, idle)) == "8")
end

do
	-- A worker 12 of a crew whose lead 10 a Focus view hides: the raw list
	-- has the worker on 10's card, the list on screen on its sublead 11's.
	local raw = { agents = { { pane = 12, crew = 10, lane = "needs" }, { pane = 11, crew = 10, lane = "needs" }, { pane = 10, crew = 10, lane = "needs" } } }
	local shown = { agents = { { pane = 12, crew = 11, lane = "needs" }, { pane = 11, crew = 11, lane = "needs" } } }
	local acted = { [3] = { lane = "idle", till = 1000 } }
	local now = 1001
	OwnMoves.note(acted, { 12 }, raw, shown, now)
	check("an act notes its pane and the crew card it sits on in either list",
		acted[12] ~= nil and acted[10] ~= nil and acted[11] ~= nil and acted[11].lane == "needs")
	check("an older note goes", acted[3] == nil)
	check("a move out of its lane is yours", OwnMoves.yours(acted, 11, "needs", now + C.TIME.own_move_ms))
	check("a move out of another lane is not", not OwnMoves.yours(acted, 11, "working", now))
	check("a move later is not", not OwnMoves.yours(acted, 11, "needs", now + C.TIME.own_move_ms + 1))
	check("nor a move of a card you did not act on", not OwnMoves.yours(acted, 5, "needs", now))

	-- The crew card 11 shows in working now: its note held for that move.
	local landed = OwnMoves.landed(acted, { needs = {}, working = { 11 }, idle = {} }, now + 10)
	check("a card that left its noted lane lands in its new one", landed[11] == "working")
	check("its note goes with that move", acted[11] == nil and not OwnMoves.yours(acted, 11, "working", now + 10))
	check("a card still in its lane keeps its note", acted[12] ~= nil)

	OwnMoves.forget(acted, 12, raw, shown)
	check("an act that did not happen forgets the pane and its crew cards", acted[12] == nil and acted[10] == nil)
	OwnMoves.note(acted, { 5 }, nil, nil, now)
	check("no list notes the pane alone, for a move out of any lane", OwnMoves.yours(acted, 5, "idle", now))
end

do
	-- A jump to the pane: a prompt there is yours until your next tap or key.
	local raw = { agents = { { pane = 4, lane = "needs" } } }
	local acted = {}
	OwnMoves.note(acted, { 4 }, raw, nil, 0, true)
	check("a jump counts long after an act would not", OwnMoves.yours(acted, 4, "needs", C.TIME.own_move_ms + 1))
	OwnMoves.note(acted, { 7 }, nil, nil, 0)
	OwnMoves.touched(acted)
	check("a tap or key in Simul ends it", not OwnMoves.yours(acted, 4, "needs", 1))
	check("but keeps an act's note", OwnMoves.yours(acted, 7, "needs", 1))
	OwnMoves.note(acted, { 7 }, nil, nil, 2, true)
	OwnMoves.touched(acted)
	check("a jump does not replace an act's note that still waits", OwnMoves.yours(acted, 7, "needs", 3))

	-- An act's note, then a jump: a prompt in the pane after the act's
	-- minute still counts, until a tap.
	acted = {}
	OwnMoves.note(acted, { 4 }, raw, nil, 0)
	OwnMoves.note(acted, { 4 }, raw, nil, 10, true)
	check("a jump after an act counts past the act's minute", OwnMoves.yours(acted, 4, "needs", C.TIME.own_move_ms + 100))
	OwnMoves.touched(acted)
	check("a tap ends the jump's part", not OwnMoves.yours(acted, 4, "needs", C.TIME.own_move_ms + 100))
	check("and keeps the act's part", OwnMoves.yours(acted, 4, "needs", 100))
end

T.done()
