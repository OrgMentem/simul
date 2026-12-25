--!nonstrict
-- Run with: luau tests/queue_open.test.luau
-- lib/queue_open.luau, the roster's half of Hyper+A: a request opens its card
-- once, in its own roster, also its crew lead's; waits for a list that holds
-- the agent; goes stale. A dismissal takes only the open card that needs you,
-- and not under a sheet.
local Q = require("../lib/queue_open")
local T = require("./helpers/check")
local check = T.check

local function machine()
	local m = { store = {}, acts = {}, notices = {}, jumps = {}, now = 1000, rosters = {} }
	Q.reset()
	Q.wire({
		rosters = m.rosters,
		-- As the roster's `row-open`: a listed agent's card opens.
		perform = function(roster, act, value)
			table.insert(m.acts, { roster = roster.pane, act = act, value = value })
			if act == "row-open" and not roster.hides then
				roster.ui.open = tonumber(value)
				local crew = nil
				for _, agent in roster.list.agents do
					if agent.pane == tonumber(value) then crew = agent.crew end
				end
				roster.ui.crew_active = if crew ~= nil then roster.ui.crew_pick[crew] else nil
			end
		end,
		notice = function(_roster, text)
			table.insert(m.notices, text)
		end,
		busy = function(roster)
			return roster.busy == true
		end,
		jump = function(_roster, pane)
			table.insert(m.jumps, pane)
		end,
		get = function(key)
			return m.store[key]
		end,
		set = function(key, value)
			m.store[key] = value
		end,
		now = function()
			return m.now
		end,
	})
	return m
end

local function list(...)
	local agents = {}
	for _, row in { ... } do
		table.insert(agents, row)
	end
	return { agents = agents }
end
local LIST = list({ pane = 4, lane = "needs" }, { pane = 5, lane = "working" })

local function roster(pane, rows)
	return { pane = pane, list = rows, ui = { view = "agents", cursor = {} } }
end

local function ask(m, roster_pane, pane)
	m.store[Q.KEY] = Q.put(m.store[Q.KEY], m.store[Q.SEEN_KEY], roster_pane, pane, m.now)
end

do
	local m = machine()
	m.rosters[7] = roster(7, LIST)
	ask(m, 7, 4)
	check("a request opens its card", Q.consume() == true and #m.acts == 1 and m.acts[1].act == "row-open" and m.acts[1].value == "4")
	check("and is taken once", Q.consume() == false and #m.acts == 1)
	ask(m, 7, 5)
	check("the next request acts too", Q.consume() == true and #m.acts == 2 and m.acts[2].value == "5")
	check("no pane jump when the card opened", #m.jumps == 0)
end

do
	local m = machine()
	local r = roster(7, LIST)
	m.rosters[7] = r
	ask(m, 7, 4)
	local first = m.store[Q.KEY]["7"]
	local second = Q.put(nil, nil, 7, 5, m.now)["7"]
	check("the window orders two actions even if neither write has flushed",
		Q.consume(r, second) and r.ui.open == 5)
	check("a late action and an old snapshot cannot undo the newer pick",
		not Q.consume(r, first) and not Q.consume() and #m.acts == 1)
	local after = machine()
	after.store = m.store
	after.rosters[7] = roster(7, LIST)
	check("after a host reload neither the old snapshot nor a late action opens the previous card",
		not Q.consume() and not Q.consume(after.rosters[7], first) and #after.acts == 0)
	after.store[Q.KEY]["7"] = second
	check("the eventual flush does not reopen the card", not Q.consume() and #after.acts == 0)
	after.now -= 3600
	local third = Q.put(nil, after.store[Q.SEEN_KEY], 7, 4, after.now)["7"]
	check("after a reload and a clock rollback the saved mark lets the next request through",
		Q.consume(after.rosters[7], third) and after.rosters[7].ui.open == 4)
	check("the earlier action with a later wall time stays rejected",
		not Q.consume(after.rosters[7], second) and #after.acts == 1)
	local next_host = machine()
	next_host.now, next_host.store = after.now, after.store
	next_host.rosters[8] = roster(8, LIST)
	ask(next_host, 8, 5)
	Q.consume()
	next_host.rosters[7] = roster(7, LIST)
	check("a roster that starts later still rejects the older snapshot",
		not Q.consume() and next_host.rosters[7].ui.open == nil)
end

do
	local m = machine()
	m.store[Q.KEY] = { ["7"] = { time = m.now + 3600, at = 100, pane = 4 } }
	m.store[Q.SEEN_KEY] = { ["7"] = { time = m.now + 3600, at = 99 } }
	m.rosters[7] = roster(7, LIST)
	local prior = m.store[Q.KEY]["7"]
	ask(m, 7, 5)
	check("a request not yet acknowledged also advances the sequence across a clock rollback",
		Q.consume() and m.rosters[7].ui.open == 5 and not Q.consume(m.rosters[7], prior) and #m.acts == 1)
end

do
	local m = machine()
	local r = roster(7, nil)
	m.rosters[7] = r
	local req = { at = 1, time = m.now, pane = 4 }
	check("a request that beats kv waits for the list", not Q.consume(r, req))
	r.input_rev, r.list = 1, LIST
	ask(m, 7, 4)
	check("input before the flush cancels the delayed pick", not Q.consume() and #m.acts == 0)
end

do
	local m = machine()
	m.store[Q.SEEN_KEY] = { ["7"] = "1" }
	m.rosters[7] = roster(7, LIST)
	m.store[Q.KEY] = { ["7"] = { time = m.now, at = 1, pane = 4 } }
	check("the old string mark still suppresses a request after reload", not Q.consume() and #m.acts == 0)
	ask(m, 7, 5)
	check("a fresh request after the old string mark acts", Q.consume() and m.rosters[7].ui.open == 5)
end

do
	local m = machine()
	ask(m, 7, 4)
	check("a request waits for its roster to start", Q.consume() == false and m.store[Q.SEEN_KEY] == nil)
	m.rosters[7] = roster(7, nil)
	check("and for its first list", Q.consume() == false and m.store[Q.SEEN_KEY] == nil)
	m.rosters[7].list = list({ pane = 5, lane = "working" })
	check("and for a list that holds the agent", Q.consume() == false and m.store[Q.SEEN_KEY] == nil)
	m.rosters[7].list = LIST
	check("then acts", Q.consume() == true and #m.acts == 1)
end

do
	local m = machine()
	m.rosters[7] = roster(7, LIST)
	m.rosters[8] = roster(8, LIST)
	ask(m, 7, 4)
	ask(m, 8, 5)
	Q.consume()
	check("each roster opens its own request", #m.acts == 2 and m.rosters[7].ui.open == 4 and m.rosters[8].ui.open == 5)
	m.rosters[9] = roster(9, LIST)
	m.rosters[9].excess = true
	ask(m, 9, 4)
	check("a roster past the limit does not", Q.consume() == false and #m.acts == 2)
end

do
	local m = machine()
	m.rosters[7] = roster(7, nil)
	ask(m, 7, 4)
	m.now += Q.STALE_S + 1
	check("a stale request does nothing", Q.consume() == false and #m.acts == 0)
	m.rosters[7].list = LIST
	check("also once its list comes", Q.consume() == false and #m.acts == 0)
	local after = machine()
	after.store, after.now = m.store, m.now - 2
	after.rosters[7] = roster(7, LIST)
	check("a clock correction after reload cannot revive a stale request", not Q.consume() and #after.acts == 0)
	ask(m, 8, 4)
	check("the window drops a stale request when it stores the next", m.store[Q.KEY]["7"] == nil and m.store[Q.KEY]["8"] ~= nil)
end

do
	local m = machine()
	m.rosters[7] = roster(7, LIST)
	m.rosters[7].hides = true
	ask(m, 7, 4)
	Q.consume()
	check("a card the roster's Focus hides: its pane instead", #m.jumps == 1 and m.jumps[1] == 4)
	m.rosters[7].hides, m.rosters[7].busy = false, true
	ask(m, 7, 5)
	Q.consume()
	check("Edit spheres open: its pane, and the editor stays", #m.jumps == 2 and m.jumps[2] == 5 and #m.acts == 1)
end

do
	local m = machine()
	m.rosters[7] = roster(7, list({ pane = 5, lane = "working" }))
	m.rosters[7].input_rev = 3
	ask(m, 7, 4)
	check("waiting for the list", Q.consume() == false)
	m.rosters[7].input_rev = 4
	m.rosters[7].list = LIST
	check("your input meanwhile drops it", Q.consume() == false and #m.acts == 0 and #m.jumps == 0)
	local after = machine()
	after.store = m.store
	after.rosters[7] = roster(7, LIST)
	check("a reload still respects the cancellation", not Q.consume() and #after.acts == 0)
	ask(after, 7, 4)
	check("a new request acts", Q.consume() == true and #after.acts == 1)
end

do
	local m = machine()
	local crew = list({ pane = 20, lane = "needs", crew = 20 }, { pane = 21, lane = "needs", crew = 20 })
	m.rosters[7] = roster(7, crew)
	m.rosters[7].ui.crew_pick = { [20] = 21 }
	ask(m, 7, 20)
	Q.consume()
	check("the crew's lead is picked over an earlier pick", m.rosters[7].ui.crew_pick[20] == 20 and m.rosters[7].ui.crew_active == 20 and #m.jumps == 0)
	m.rosters[7].hides = true
	m.rosters[7].ui.open, m.rosters[7].ui.crew_active = nil, nil
	ask(m, 7, 21)
	Q.consume()
	check("a crew card that does not open keeps the earlier pick", m.rosters[7].ui.crew_pick[20] == 20 and #m.jumps == 1)
end

do
	local m = machine()
	local r = roster(7, LIST)
	r.ui.open = 4
	Q.dismiss(r)
	check("a dismissal takes the open card that needs you", #m.acts == 1 and m.acts[1].act == "dismiss" and m.acts[1].value == "4")
	r.ui.open = 5
	Q.dismiss(r)
	check("a working card stays, with a notice", #m.acts == 1 and #m.notices == 1)
	r.ui.open = nil
	Q.dismiss(r)
	check("no open card: a notice", #m.acts == 1 and #m.notices == 2)
	r.ui.open, r.busy = 4, true
	Q.dismiss(r)
	check("a card behind Edit spheres stays, with a notice", #m.acts == 1 and #m.notices == 3)
	r.busy = false
	r.ui.sheet = { kind = "settings" }
	Q.dismiss(r)
	check("not under a sheet", #m.acts == 1 and #m.notices == 3)
	r.ui.sheet, r.compact_drawn = nil, {}
	Q.dismiss(r)
	r.compact_drawn = nil
	check("not under the compaction sheet", #m.acts == 1 and #m.notices == 3)
end

T.done()
