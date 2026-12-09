--!nonstrict
-- Run with: luau tests/close_undo.test.luau
-- lib/close_undo.luau: a close outside the working lane waits for its undo
-- time, several share one clock that each close and undo start again, an undo
-- sends nothing, and when the clock runs out every held close goes.
local timers = {}
local clock = 0
local api = {
	now = function()
		return clock
	end,
	timer = function(ms, fn)
		table.insert(timers, { at = clock + ms, fn = fn })
	end,
}
local CloseUndo = require("../lib/close_undo")

local T = require("./helpers/check")
local check = T.check

-- Runs the timers due by `t` (ms), in order.
local function advance(t: number)
	clock = t
	local due = {}
	for i = #timers, 1, -1 do
		if timers[i].at <= t then
			table.insert(due, 1, table.remove(timers, i))
		end
	end
	for _, timer in due do
		timer.fn()
	end
end

local function agent(pane, lane)
	return { pane = pane, lane = lane }
end

local function roster()
	return {
		list = { agents = { agent(1, "needs"), agent(2, "needs"), agent(3, "idle"), agent(4, "working") } },
		ui = { view = "agents" },
		leaving_at = {},
		rc_landing = {},
		leaving_from = {},
		cx = { render = function() end },
	}
end

local function sheet(pane)
	return { kind = "close", pane = pane, sel = 1, cancel = false, title = "agent " .. pane, identity = { pane = pane } }
end

-- confirm(roster, held, hold): `hold` folds the card (a leaving mark), `held`
-- is the send at the clock's end.
local function hooks(sent, opened)
	return {
		api = api,
		confirm = function(r, held, hold)
			if hold then
				local pane = r.ui.sheet.pane
				r.leaving_at[pane] = clock
				r.ui.sheet = nil
			elseif held ~= nil then
				table.insert(sent, held.pane)
			end
		end,
		refresh = function(_r)
			table.insert(opened, "refresh")
		end,
	}
end

local function hold(r, h, pane)
	local s = sheet(pane)
	r.ui.sheet = s
	return CloseUndo.hold(r, s, pane, h)
end

do
	timers, clock = {}, 0
	local r, sent, opened = roster(), {}, {}
	local h = hooks(sent, opened)
	check("a needs-you close is held", hold(r, h, 1) == true and r.ui.sheet == nil)
	check("an idle close is held", hold(r, h, 3) == true)
	r.ui.sheet = sheet(4)
	check("a working close keeps its sheet", CloseUndo.hold(r, r.ui.sheet, 4, h) == false and r.ui.sheet ~= nil)
	local held = CloseUndo.view(r)
	check("the view lists the held cards", held ~= nil and held[1] ~= nil and held[3] ~= nil and held[4] == nil)
	check("a held card stays folded to the clock's end", r.leaving_at[1] == clock + CloseUndo.MS)
	advance(4000)
	check("u takes the newest back", CloseUndo.undo(r, nil, h) == 3 and r.leaving_at[3] == nil)
	check("a held card is out of the keyboard order until its undo", CloseUndo.held(r, 1) and not CloseUndo.held(r, 3))
	check("a hold refreshes the lanes' order", opened[1] == "refresh")
	advance(CloseUndo.MS + 1)
	check("the first clock ran out after an undo: nothing goes yet", #sent == 0)
	advance(4000 + CloseUndo.MS)
	check("the clock the undo started sends the rest", #sent == 1 and sent[1] == 1, table.concat(sent, ","))
	check("nothing is held after the send", CloseUndo.view(r) == nil)
	check("u with nothing held does nothing", CloseUndo.undo(r, nil, h) == nil)
end

-- Close five, undo five, each a moment apart: none goes.
do
	timers, clock = {}, 0
	local r, sent, opened = roster(), {}, {}
	r.list.agents = {}
	for pane = 1, 5 do
		table.insert(r.list.agents, agent(pane, "needs"))
	end
	local h = hooks(sent, opened)
	for pane = 1, 5 do
		advance((pane - 1) * 1000)
		hold(r, h, pane)
	end
	local back = {}
	for i = 1, 5 do
		advance(4000 + i * 1000)
		table.insert(back, CloseUndo.undo(r, nil, h))
	end
	advance(60000)
	check("five closes and five undos send nothing, newest back first", #sent == 0 and table.concat(back, ",") == "5,4,3,2,1", table.concat(back, ","))
end

-- Close three in a row and take none back: the clock the last close started
-- runs out once, and every held close goes, oldest first (the feature's
-- reason to exist: "close 5 agents in quick succession").
do
	timers, clock = {}, 0
	local r, sent, opened = roster(), {}, {}
	local h = hooks(sent, opened)
	for pane = 1, 3 do
		advance((pane - 1) * 1000)
		hold(r, h, pane)
	end
	local held = #opened
	advance(2000 + CloseUndo.MS - 1)
	check("the clocks the earlier closes started send nothing", #sent == 0, table.concat(sent, ","))
	advance(2000 + CloseUndo.MS)
	check("when the clock runs out every held close goes, oldest first", table.concat(sent, ",") == "1,2,3", table.concat(sent, ","))
	check("nothing is held after the batch", CloseUndo.view(r) == nil and not CloseUndo.held(r, 1) and not CloseUndo.held(r, 3))
	check("the lanes' order refreshes once after the batch", #opened == held + 1, tostring(#opened - held))
	advance(120000)
	check("no later timer sends a close again", table.concat(sent, ",") == "1,2,3" and #opened == held + 1)
end

-- A close held again while it is held goes once, as the newest.
do
	timers, clock = {}, 0
	local r, sent, opened = roster(), {}, {}
	local h = hooks(sent, opened)
	hold(r, h, 1)
	advance(1000)
	hold(r, h, 2)
	advance(2000)
	hold(r, h, 1)
	advance(60000)
	check("a close held twice goes once, in the order of its last hold", table.concat(sent, ",") == "2,1", table.concat(sent, ","))
end

-- The projects view and a background agent keep the sheet.
do
	timers, clock = {}, 0
	local r = roster()
	r.ui.view = "projects"
	check("the projects view keeps the sheet", hold(r, hooks({}, {}), 1) == false)
	local bg = roster()
	local s = sheet(1)
	s.background = { pane = 1, window = "2" }
	bg.ui.sheet = s
	check("a background agent keeps the sheet", CloseUndo.hold(bg, s, 1, hooks({}, {})) == false)
	local crew = roster()
	crew.list.agents[1].crew = 1
	check("a crew's card keeps the sheet (its crew drawing replaces the undo line)", hold(crew, hooks({}, {}), 1) == false)
end

-- A held card selected on purpose (a menu, the projects view) is taken back.
do
	timers, clock = {}, 0
	local r, sent, refreshed = roster(), {}, {}
	local h = hooks(sent, refreshed)
	hold(r, h, 1)
	hold(r, h, 2)
	CloseUndo.claim(r, 1)
	check("claim takes that held card back and leaves the others held", not CloseUndo.held(r, 1) and CloseUndo.held(r, 2) and r.leaving_at[1] == nil)
	CloseUndo.claim(r, 3)
	check("claim of a card that is not held changes nothing", CloseUndo.held(r, 2))
	advance(60000)
	check("the clock still sends the rest, not the claimed card", #sent == 1 and sent[1] == 2, table.concat(sent, ","))
end

-- An undo takes the close's row in the idle lane's closed sessions away.
do
	timers, clock = {}, 0
	local r = roster()
	local h = hooks({}, {})
	r.rc_landing["/s/1"] = { file = "/s/1", title = "a", cwd = "/", pane = 1, at = 0, state = "held" }
	hold(r, h, 1)
	CloseUndo.undo(r, 1, h)
	check("an undo takes the close's landing away", next(r.rc_landing) == nil)
end

T.done()
