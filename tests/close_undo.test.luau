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
	local since = clock
	clock += 1200
	check("the row's Undo knows how long the clock has run", (CloseUndo.newest(r) :: any).age == 1200)
	clock = since
	advance(CloseUndo.MS + 1)
	check("the first clock ran out after an undo: nothing goes yet", #sent == 0)
	advance(4000 + CloseUndo.MS)
	check("the clock the undo started sends the rest", #sent == 1 and sent[1] == 1, table.concat(sent, ","))
	local after = CloseUndo.view(r)
	check("a sent card stays out of sight while the list holds it, with no Undo", after ~= nil and after[1] ~= nil and CloseUndo.newest(r) == nil
		and not CloseUndo.held(r, 1) and r.ui.close_held[1] == true)
	table.remove(r.list.agents, 1)
	check("the list drops it: nothing is out of sight", CloseUndo.view(r) == nil and r.ui.close_held == nil)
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
	check("nothing is held after the batch", CloseUndo.newest(r) == nil and not CloseUndo.held(r, 1) and not CloseUndo.held(r, 3))
	check("the lanes' order refreshes once after the batch", #opened == held + 1, tostring(#opened - held))
	advance(120000)
	check("no later timer sends a close again; the sent ones' time refreshes the order", table.concat(sent, ",") == "1,2,3" and #opened == held + 2)
	check("a sent card the list still holds shows again after SENT_MS", CloseUndo.view(r) == nil)
end

-- An agent that starts to work during the undo time is not closed: its
-- close is dropped and its card comes back. A refused close shows at once.
do
	timers, clock = {}, 0
	local r, sent, opened = roster(), {}, {}
	local h = hooks(sent, opened)
	hold(r, h, 3)
	r.list.agents[3].lane = "working"
	advance(CloseUndo.MS)
	check("a close whose agent began to work is dropped", #sent == 0 and CloseUndo.view(r) == nil and r.leaving_at[3] == nil)
	r.list.agents[3].lane = "needs"
	hold(r, h, 3)
	r.list.agents[3].state = "working"
	advance(clock + CloseUndo.MS)
	check("a close whose agent began a turn that waits for you is dropped", #sent == 0)
	r.list.agents[3].state = nil
	hold(r, h, 1)
	advance(clock + CloseUndo.MS)
	check("a sent close hides its card", CloseUndo.view(r) ~= nil)
	CloseUndo.refused(r, 1)
	check("a refused close shows its card again at once", CloseUndo.view(r) == nil and r.ui.close_held == nil)
	r.list.agents[2].crew = 5
	hold(r, h, 2)
	r.list.agents[2].crew = 2
	advance(clock + CloseUndo.MS)
	check("a held worker that became a crew's lead is not closed", #sent == 1 and CloseUndo.view(r) == nil)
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

-- The projects view, an idle background row and a crew's worker close with
-- an undo; a working background row, a crew's lead (also one whose crew sits
-- in needs you while the lead works) and any other view keep the sheet.
do
	timers, clock = {}, 0
	local r = roster()
	r.ui.view = "projects"
	check("a close in the projects view is held", hold(r, hooks({}, {}), 1) == true and r.ui.close_held ~= nil and r.ui.close_held[1] == true)
	local other = roster()
	other.ui.view = "kit"
	check("another view keeps the sheet", hold(other, hooks({}, {}), 1) == false)
	local bg = roster()
	local s = sheet(9)
	s.background = { pane = 9, window = "2", working = false }
	bg.ui.sheet = s
	check("an idle background row's close is held", CloseUndo.hold(bg, s, 9, hooks({}, {})) == true and CloseUndo.held(bg, 9))
	local busy = roster()
	local w = sheet(9)
	w.background = { pane = 9, window = "2", working = true }
	busy.ui.sheet = w
	check("a working background row keeps the sheet", CloseUndo.hold(busy, w, 9, hooks({}, {})) == false)
	local stale = roster()
	local group = sheet(1)
	group.members = { { identity = { pane = 1 } }, { identity = { pane = 2 } } }
	stale.ui.sheet = group
	check("a stale tab tap cannot hold a crew confirmation", not CloseUndo.hold(stale, group, 2, hooks({}, {}))
		and not CloseUndo.hold(stale, group, 1, hooks({}, {})) and stale.ui.sheet == group and stale.ui.close_held == nil)
	local crew = roster()
	crew.list.agents[1].crew, crew.list.agents[2].crew = 1, 1
	check("a crew's lead keeps the sheet (its close leaves its workers loose)", hold(crew, hooks({}, {}), 1) == false)
	check("a crew's worker closes with an undo", hold(crew, hooks({}, {}), 2) == true and crew.ui.close_held[2] == true)
	local lead = roster()
	lead.list.agents[3].crew, lead.list.agents[3].own_lane, lead.list.agents[3].lane = 3, "working", "needs"
	check("a working lead in a needs crew keeps the sheet", hold(lead, hooks({}, {}), 3) == false)
	-- An agent that waits for you mid-turn (Links.place_all) stands in Needs you.
	local midturn = roster()
	midturn.list.agents[3].state, midturn.list.agents[3].lane = "working", "needs"
	check("a turn that waits for you in Needs you keeps the sheet", hold(midturn, hooks({}, {}), 3) == false)
end

-- A crew card without a held worker: no tab, lamp or count, and the picked
-- tab moves on; an undo brings the worker's tab back.
do
	timers, clock = {}, 0
	local Crew = require("../lib/v_crew")
	local r, sent, opened = roster(), {}, {}
	r.ui.drafts, r.ui.crew_pick = {}, { [1] = 2 }
	local crew = { root = 1, members = { 1, 2, 3 }, needs = { 2, 3 }, edges = {}, lane = "needs" }
	check("the picked worker first", Crew.picked(r.ui, crew) == 2)
	local h = hooks(sent, opened)
	hold(r, h, 2)
	local shown = Crew.shown(r.ui, crew)
	check("the held worker leaves the crew's members and needs", table.concat(shown.members, ",") == "1,3" and table.concat(shown.needs, ",") == "3")
	check("the crew in the list keeps it", #crew.members == 3)
	check("the pick moves to the next worker", Crew.picked(r.ui, crew) == 3)
	CloseUndo.undo(r, nil, h)
	check("an undo picks the worker again", r.ui.close_held == nil and Crew.picked(r.ui, crew) == 2 and Crew.shown(r.ui, crew) == crew)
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

-- A held background row leaves the lanes; the others stay.
do
	local Top = require("../lib/v_top")
	local list = { agents = {}, background = { { pane = 8 }, { pane = 9 } } }
	local ctx = { settings = { all_windows = true }, held = { [9] = { title = "x", gen = 1 } } }
	local rows = Top.background(ctx, list)
	check("a held background row leaves the lanes", #rows == 1 and rows[1].pane == 8)
end

-- A sent close of a closed window's row that the window refused (it works):
-- the row shows again at once, and its closed session goes.
do
	timers, clock = {}, 0
	local r, h = roster(), hooks({}, {})
	r.list.background = { { pane = 9, window = "2", working = false } }
	local s = sheet(9)
	s.background = r.list.background[1]
	r.ui.sheet = s
	CloseUndo.hold(r, s, 9, h)
	r.rc_landing["/s9"] = { file = "/s9", title = "", cwd = "", pane = 9, at = 0, state = "closed" }
	advance(CloseUndo.MS)
	check("a sent background close hides its row", CloseUndo.view(r) ~= nil)
	r.list.background[1].working = true
	check("a refused background close shows its row again", CloseUndo.view(r) == nil and r.ui.close_held == nil)
	check("a refused background close takes its closed session away", next(r.rc_landing) == nil)
end

-- The refusal comes after SENT_MS (the row shows again, the flag long gone):
-- the window's `done` does not make its closed session resumable.
do
	timers, clock = {}, 0
	local RecentClosed = require("../lib/recent_closed")
	local r, h = roster(), hooks({}, {})
	r.list.background = { { pane = 9, window = "2", working = false } }
	local s = sheet(9)
	s.background, r.ui.sheet = r.list.background[1], s
	CloseUndo.hold(r, s, 9, h)
	RecentClosed.land(r.rc_landing, { schema = require("../lib/contracts").SCHEMA, live = { { file = "/s9", pane = 9 } } }, 9, nil, "sent", 0)
	advance(CloseUndo.MS)
	RecentClosed.landed(r.rc_landing, 9, "closed")
	advance(clock + CloseUndo.SENT_MS)
	CloseUndo.view(r)
	r.list.background[1].working = true
	CloseUndo.view(r)
	RecentClosed.merge(r.rc_landing, {}, 15, {}, { [9] = true })
	check("a late refusal leaves nothing to resume", RecentClosed.landing(r.rc_landing, "/s9") == nil)
end

T.done()
