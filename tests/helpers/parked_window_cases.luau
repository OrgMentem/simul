--!nonstrict
-- Run by tests/parked_window.test.sh, which loads the production window chunk.
-- window.luau `parked_agents`: the host half stores the omp panes that
-- `tern inspect` lists in no tab (kv `parked`). With the Mac's screen locked,
-- Tern 0.9.40 listed there a pane that the window held in a tab (the user's Mac,
-- 2026-12-01): the card showed "Parked" with a Bring back that could not move
-- it. The window's own pane list decides for the agents it lists.
local T = { store = {} }
local noop = function() end
T.tern = {
	runtime = { os = "macos" }, plugin = { id = "simul", dir = "/tmp/parked-window" },
	getenv = function() return nil end, now = function() return 10000 end,
	kv = { get = function(k) return T.store[k] end, set = function(k, v) T.store[k] = v end },
	json = { null = newproxy(), array = function(t) return t or {} end, encode = function() return "{}" end },
	command = noop, on = noop, route = { link = noop }, chrome = { status = noop, widget = noop, refresh = noop },
	timer = function() return { cancel = noop } end, sleep = function() return { next = noop } end,
	process = { run = noop }, log = { warn = noop, info = noop },
	fs = { exists = function() return false end },
}

local function check(name, ok)
	assert(ok, name)
	print("ok parked window: " .. name)
end

local function entry(pane)
	return { cwd = "/work/p", file = "/s/" .. pane .. ".jsonl", working = false, since = 100, title = "AGENT " .. pane }
end

-- A window whose `cx.session:pane` answers from `infos`, or raises.
local function cx_of(infos, raises)
	return { session = { pane = function(_, pane)
		if raises then error("pane read failed") end
		return infos[pane]
	end } }
end

function T.run(api)
	T.store.parked = { panes = { ["7"] = entry(7), ["8"] = entry(8), ["9"] = entry(9), ["10"] = entry(10) } }
	-- 7 to 9 are agents this window lists; 10 is not.
	local rows = { { pane = 7 }, { pane = 8 }, { pane = 9 } }
	local infos = {
		[7] = { pane = 7, title = "AGENT 7", tab = 3, parked = false },
		[8] = { pane = 8, title = "AGENT 8", parked = true },
		[10] = { pane = 10, title = "AGENT 10", tab = 4, parked = false },
	}
	local out, ids = api.parked(cx_of(infos), rows)
	check("a listed pane this window holds in a tab is not parked, whatever inspect says", ids[7] == nil)
	check("a pane this window parked stays parked", ids[8] == true)
	check("a listed pane the window cannot place stays parked", ids[9] == true)
	check("a stored pane the window does not list keeps its parked row", ids[10] == true and #out == 1 and out[1].pane == 10 and out[1].state == "parked")
	local _, unread = api.parked(cx_of(infos, true), rows)
	check("when the window cannot read its panes, the stored list stands", unread[7] == true and unread[8] == true)
end

return T
