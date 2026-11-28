--!nonstrict
-- Run with: luau tests/tour.test.luau
-- The first-run tour places the roster for its steps (lib/tour.luau
-- `Tour.prepare`): from step 2 the first needs-you card is open, and a card
-- the tour opens is returned so the roster brings it to its lane's top
-- (user, 2026-11-28: "it jumps the scrollback position and obscures it").
local store: { [string]: any } = {}
local stub = { kv = {
	get = function(k: string) return store[k] end,
	set = function(k: string, v: any) store[k] = v end,
} }
local Tour = require("../lib/tour")
getfenv(Tour.restart).tern = stub
local T = require("./helpers/check")
local check = T.check

local list = { crews = {}, agents = {
	{ pane = 1, lane = "needs", queue = 1 },
	{ pane = 2, lane = "needs", queue = 2 },
	{ pane = 7, lane = "working" },
} }

local function roster(lane: string, open: number?)
	return { list = list, ui = { view = "agents", lane = lane, open = open, cursor = { needs = open } } }
end

local function pane(card: any): number?
	return if card ~= nil then card.pane else nil
end

-- A working card open: step 1 shows the lanes, step 2 opens the first
-- needs-you card and returns it for the reveal, once.
local r = roster("working", 7)
Tour.restart(r.ui)
check("step 1: no card open, none to reveal", Tour.prepare(r) == nil and r.ui.open == nil and r.ui.lane == "needs")
Tour.act(r.ui, "tour-next")
check("step 2: the first needs-you card opens and comes to the top", pane(Tour.prepare(r)) == 1 and r.ui.open == 1)
check("step 2: once per step", Tour.prepare(r) == nil)
Tour.act(r.ui, "tour-next")
check("step 3: the same card stays open, no second reveal", Tour.prepare(r) == nil and r.ui.open == 1)
Tour.act(r.ui, "tour-end")
check("the end: the roster stays as the tour left it", Tour.prepare(r) == nil and r.ui.open == 1 and r.ui.lane == "needs")

-- Back to step 1 closes the card; on to step 2 opens and reveals it again.
r = roster("needs", 2)
Tour.restart(r.ui)
Tour.prepare(r)
Tour.act(r.ui, "tour-next")
check("step 2: the first needs-you card, revealed", pane(Tour.prepare(r)) == 1 and r.ui.open == 1)
Tour.act(r.ui, "tour-back")
check("back to step 1: closed, nothing to reveal", Tour.prepare(r) == nil and r.ui.open == nil)
Tour.act(r.ui, "tour-next")
check("on to step 2 again: revealed again", pane(Tour.prepare(r)) == 1)

-- A card you opened yourself on step 1 stays where you scrolled it.
r = roster("working", 7)
Tour.restart(r.ui)
Tour.prepare(r)
r.ui.open = 1
Tour.act(r.ui, "tour-next")
check("step 2 on the card you opened: kept, no reveal", Tour.prepare(r) == nil and r.ui.open == 1)

-- Nothing moves while something else holds the roster.
r = roster("working", 7)
Tour.restart(r.ui)
r.ui.editing = 7
check("a field has the keys: the roster stays", Tour.prepare(r) == nil and r.ui.open == 7 and r.ui.lane == "working")

T.done()
