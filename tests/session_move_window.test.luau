--!nonstrict
-- The steps of a move to another project (lib/session_move_window.luau), on a fake omp and clock.
-- Run with: luau tests/session_move_window.test.luau
local Mover = require("../lib/session_move_window")
local T = require("./helpers/check")
local check = T.check

local CX = {}
local OLD, NEW = "/s/-alpha/1_id.jsonl", "/s/-beta/1_id.jsonl"

-- `held`: looks that omp still holds /move after the folder changed. `split`: omp restarts in a new pane.
local function world(opts)
	opts = opts or {}
	local w = { ms = 0, timers = {}, calls = {}, ends = {}, held = opts.held or 0,
		feeds = { [5] = { cwd = "/w/alpha", file = OLD, pid = 42, state = "idle" } },
		agent = { pane = 5, cwd = "/w/alpha", state = "idle", omp_session_file = OLD, sleep = opts.sleep, launch = { pid = opts.launch_pid or 42, cwd = "/w/alpha", file = OLD } } }
	local function log(...) table.insert(w.calls, table.concat({ ... }, " ")) end
	w.io = {
		timer = function(ms, fn) table.insert(w.timers, { at = w.ms + ms, fn = fn }) end,
		now = function() return w.ms end,
		agent = function(_) return w.agent end,
		blocker = function(agent) return if agent.sleep then "asleep" else opts.blocked end,
		look = function() log("look") end,
		feed = function(_, pane) return w.feeds[pane] end,
		row = function(_, pane) local f = w.feeds[pane]; return f and { cwd = f.cwd, file = f.file, state = "idle" } end,
		check = function(_, agent)
			if agent.launch.file == OLD and w.feeds[5].file == OLD then
				w.rest = (w.rest or opts.busy or 0) - 1
				return if w.rest >= 0 then "busy" else "idle"
			end
			w.held -= 1
			return if agent.launch.file ~= NEW or agent.omp_session_file ~= NEW or agent.cwd ~= "/w/beta" then "changed" elseif w.held >= 0 then "busy" else "idle"
		end,
		ask = function(_, pane, text)
			log("ask", pane, text)
			if opts.refuse == text then return false, "no composer" end
			if text ~= "/reload" and not opts.stuck then w.feeds[pane] = { cwd = opts.elsewhere or "/w/beta", file = NEW, pid = 42, state = "idle" } end
			return true
		end,
		restart = function(cx, agent, done)
			log("restart", agent.pane, agent.launch.file)
			if opts.no_restart then return done(false, "it started working", cx) end
			local pane = if opts.split then 9 else 5
			if opts.split then w.feeds[5] = nil end
			if not opts.gone then w.feeds[pane] = { cwd = opts.left_again or "/w/beta", file = NEW, pid = 77, state = opts.first or "idle" } end
			done(true, nil, cx, { pane })
		end,
		ready = function(_, pane) return w.ms >= (opts.ready_ms or 0) and w.feeds[pane] ~= nil end,
		place = function(_, pane, cwd, done)
			log("place", pane, cwd)
			table.insert(w.timers, { at = w.ms + 500, fn = function() done(not opts.unplaced, if opts.unplaced then "no session" else nil) end })
		end,
	}
	function w.run(to)
		Mover.run(CX, 5, "id", to or "/w/beta", w.io, function(ok, why, _, panes) table.insert(w.ends, { ok = ok, why = why, pane = panes and panes[1] }) end)
		for _ = 1, 2000 do
			local timer = table.remove(w.timers, 1)
			if timer == nil then break end
			w.ms = timer.at
			if w.on_tick then w.on_tick() end
			timer.fn(CX)
		end
		return w.ends[1], table.concat(w.calls, "|")
	end
	return w
end

local MOVE = 'ask 5 /move "/w/beta"'
do
	local w = world()
	local last, calls = w.run()
	check("move, restart on the new file, its tab, then the new instructions", last.ok and last.pane == 5 and #w.ends == 1
		and calls == "look|" .. MOVE .. "|restart 5 " .. NEW .. "|ask 5 /reload|place 5 /w/beta", calls)
	check("the list's own row keeps what it had", w.agent.cwd == "/w/alpha" and w.agent.launch.file == OLD)
	w = world({ split = true, ready_ms = 3000 })
	last, calls = w.run()
	check("an omp that is its pane's program goes on in the new pane", last.ok and last.pane == 9 and string.find(calls, "ask 9 /reload|place 9 /w/beta", 1, true) ~= nil, calls)
	w = world({ held = 5 })
	last, calls = w.run()
	check("no restart while omp still holds /move", last.ok and w.ms >= 5 * Mover.LOOK_MS)
end
do
	local w = world({ launch_pid = 7, sleep = "asleep" })
	w.on_tick = function() if w.ms >= 1000 then w.agent.launch.pid = 42 end end
	local last, calls = w.run()
	check("a woken omp waits for the host's look at its new process", last.ok and w.ms >= 1000, calls)
	w = world({ busy = 3 })
	last, calls = w.run()
	check("and until it is at rest", last.ok and w.ms >= 3 * Mover.LOOK_MS, calls)
	w = world({ launch_pid = 7 })
	w.on_tick = function() if w.ms >= 1000 then w.agent.launch.pid = 42; w.feeds[5].state = "working" end end
	last, calls = w.run()
	check("a turn that starts while it waits is never stopped", not last.ok and last.why == "it started working" and calls == "look", calls)
	w = world()
	w.on_tick = function() w.ms += Mover.TOTAL_MS end
	w.held = 1
	last, calls = w.run()
	check("after a sleep of the Mac no step starts: the roster gave the move up", not last.ok and #w.ends == 1 and calls == "look|" .. MOVE, calls)
	w = world({ launch_pid = 7 })
	last, calls = w.run()
	check("without one nothing moves", not last.ok and calls == "look", calls)
end
for _, case in {
	{ "a restart that cannot run stops before /move", { blocked = "no CLI" }, "look", "no CLI" },
	{ "a refused /move ends it", { refuse = '/move "/w/beta"' }, "look|" .. MOVE, "no composer" },
	{ "a /move that does nothing ends it", { stuck = true }, "look|" .. MOVE, "omp did not move it" },
	{ "an omp that never comes to rest keeps running", { held = 1e6 }, "look|" .. MOVE, "it moved, but did not restart: restart it" },
	{ "a session that went to another folder is not restarted", { elsewhere = "/w/gamma" }, "look|" .. MOVE, "did not restart" },
	{ "nor is the tab moved for one that left again", { left_again = "/w/gamma" }, "look|" .. MOVE .. "|restart 5 " .. NEW, "then went to another folder" },
	{ "a message before /reload is named", { first = "working" }, "look|" .. MOVE .. "|restart 5 " .. NEW .. "|ask 5 /reload|place 5 /w/beta", "a message came first" },
	{ "a failed restart says that it moved", { no_restart = true }, "look|" .. MOVE .. "|restart 5 " .. NEW, "it moved, but did not restart: it started working" },
	{ "an omp that does not come back is named", { gone = true }, "look|" .. MOVE .. "|restart 5 " .. NEW, "did not come back" },
	{ "a refused /reload says how to get the instructions", { refuse = "/reload" }, nil, "type /reload in its pane" },
	{ "a tab that stays still gets the new instructions", { unplaced = true }, "look|" .. MOVE .. "|restart 5 " .. NEW .. "|ask 5 /reload|place 5 /w/beta", "its tab did not: no session" },
} do
	local w = world(case[2])
	local last, calls = w.run()
	check(case[1], #w.ends == 1 and not last.ok and string.find(last.why, case[4], 1, true) ~= nil and (case[3] == nil or calls == case[3]), calls .. " / " .. tostring(last.why))
end
do
	local w = world()
	local last, calls = w.run("/w/be\nta")
	check("a folder name with a control character is never typed", not last.ok and calls == "", calls)
	check("a folder with spaces goes in quotes", Mover.command("/w/my app") == '/move "/w/my app"' and Mover.command("beta") == nil)
end

-- Before omp stops, in lib/restart.luau: Tern's row names the pane's own
-- program, which is the shell for an omp started in one.
do
	local check_idle = require("../lib/restart").check
	local feed
	local api = { getenv = function() return "/feeds" end, json = { decode = function() return feed end }, fs = { read = function() return "{}" end, list = function() return {} end } }
	local function verdict(shell, row_pid, change)
		feed = { schema = 1, writer = "tern-radar-feed", session_id = "id", session_file = NEW, pid = 42, pane = 5, updated_at = os.time(), state = "idle", sends = {} }
		for k, v in change or {} do feed[k] = v end
		local agent = { pane = 5, cwd = "/w/beta", session = 4, state = "idle", omp_session_file = NEW, launch = { pid = 42, shell = shell, file = NEW } }
		return check_idle(api, agent, { cwd = "/w/beta", session = 4, state = "idle", omp_session_file = NEW, pid = row_pid }, nil, agent)
	end
	check("an omp in a shell restarts: the row has the shell's process", verdict(41, 41) == "idle", verdict(41, 41))
	check("another shell in the pane is another agent", verdict(41, 40) == "changed")
	check("an omp that is its pane's program is known by its own process", verdict(nil, 42) == "idle" and verdict(nil, 41) == "changed")
	check("one that holds a command is busy", verdict(41, 41, { sends = { { state = "held" } } }) == "busy")
end

T.done()
