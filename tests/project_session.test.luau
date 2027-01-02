--!nonstrict
-- Run with: luau tests/project_session.test.luau
local PS = require("../lib/project_session")

local T = require("./helpers/check")
local check = T.check

-- A window with sessions on host 1 (and one on host 2); `create` switches to
-- the new session and opens a shell tab there, as Tern does.
local function window(rows)
	local w = { calls = {}, shown = 10, next_id = 50, next_tab = 500, tabs = {}, panes = {}, move_fails = false, move_throws = false, late = false, reject_ids = false, pending = nil }
	for _, row in rows do
		w.tabs[row.id] = {}
	end
	local function log(...)
		table.insert(w.calls, table.concat(table.pack(...), " "))
	end
	w.cx = {
		sessions = {
			current = function(_)
				return { id = w.shown, host = w.host or 1 }
			end,
			list = function(_)
				return rows
			end,
			create = function(_, opts)
				local id = w.next_id
				w.next_id += 1
				table.insert(rows, { id = id, name = opts.name, host = 1 })
				-- `late`: Tern lists the new session's first tab only after the move.
				local function list()
					w.tabs[id] = { w.next_tab }
					table.insert(w.panes, { pane = 900, tab = w.next_tab })
					w.next_tab += 1
				end
				if w.late then
					w.tabs[id] = {}
					w.pending = list
				else
					list()
				end
				w.shown = id
				log("create", opts.name, opts.cwd)
				return { id = id }
			end,
			-- `reject_ids`: Tern refuses a numeric id and takes only a name.
			switch = function(_, id)
				if w.reject_ids and type(id) == "number" then
					error("unknown session")
				end
				w.shown = id
				log("switch", id)
			end,
			close = function(_, id)
				log("close-session", id)
			end,
		},
		session = {
			sessions = function(_)
				local out = {}
				for id, tabs in w.tabs do
					table.insert(out, { id = id, tabs = tabs })
				end
				return out
			end,
			panes = function(_)
				return w.panes
			end,
		},
		layout = {
			move_to_new_tab = function(_, pane, session, reveal)
				log("move", pane, session, tostring(reveal.focus))
				if w.pending then
					w.pending()
					w.pending = nil
				end
				if w.move_throws then
					error("the daemon went away")
				end
				if w.move_fails then
					return nil, "unknown block/session"
				end
				return 7, nil
			end,
			close = function(_, pane)
				log("close", pane)
			end,
		},
	}
	return w
end

check("named: letter case does not matter", PS.named({ { id = 4, name = "Simul" } }, "simul") == 4)
check("named: another host's session is not this one's", PS.named({ { id = 4, name = "simul", host = 2 }, { id = 9, name = "simul", host = 1 } }, "simul", 1) == 9)
check("named: the lowest id wins a tie", PS.named({ { id = 9, name = "simul" }, { id = 4, name = "simul" } }, "simul") == 4)
check("named: no project names no session", PS.named({ { id = 4, name = "" } }, "") == nil)
check("named: letter case does not matter beyond ASCII", PS.named({ { id = 4, name = "Étude" } }, "étude") == 4 and PS.named({ { id = 5, name = "ŁÓDŹ" } }, "łódź") == 5 and PS.named({ { id = 6, name = "ПРОЕКТ" } }, "проект") == 6)
check("fold: text that is not UTF-8 still folds ASCII", PS.fold("AB\255") == "ab\255")

-- The session named like the project exists: the pane moves there, no switch.
local w = window({ { id = 10, name = "tern-plugins", host = 1 }, { id = 11, name = "Simul", host = 1 }, { id = 12, name = "simul", host = 2 } })
local ok = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("existing: moves the pane into the session named like the project", ok and table.concat(w.calls, "|") == "move 300 11 false", table.concat(w.calls, "|"))

-- None exists: one is made, the agent goes in, its first shell closes, and the view comes back.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
ok = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("missing: makes the session, moves the agent in, closes its shell, switches back", ok and table.concat(w.calls, "|") == "create simul /u/simul|move 300 50 false|close 900|switch 10", table.concat(w.calls, "|"))

-- A failed move leaves no empty session behind and still switches back.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
w.move_fails = true
local moved, why = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("failed move: the new session closes, the view comes back", not moved and why == "unknown block/session" and table.concat(w.calls, "|") == "create simul /u/simul|move 300 50 false|close-session 50|switch 10", table.concat(w.calls, "|"))

-- A move that raises leaves no empty session behind either.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
w.move_throws = true
moved, why = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("raised move: the new session closes, the view comes back", not moved and string.find(why, "daemon went away", 1, true) ~= nil and table.concat(w.calls, "|") == "create simul /u/simul|move 300 50 false|close-session 50|switch 10", table.concat(w.calls, "|"))

-- Tern lists the new session's shell late: it still closes.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
w.late = true
ok = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("late list: the first shell still closes", ok and table.concat(w.calls, "|") == "create simul /u/simul|move 300 50 false|close 900|switch 10", table.concat(w.calls, "|"))

-- Tern refuses the old session's id: the view goes back by its name.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
w.reject_ids = true
ok = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("rejected id: switches back by name", ok and w.shown == "tern-plugins", tostring(w.shown) .. " " .. table.concat(w.calls, "|"))

-- Already in its project's session: nothing to do.
w = window({ { id = 10, name = "simul", host = 1 } })
ok = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("same session: no move", ok and #w.calls == 0)

-- The home folder and / are in no project: no session is made for them.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
check("home: nothing moves and nothing is made", not PS.move(w.cx, 300, "u", "/u", "/u") and not PS.move(w.cx, 300, "x", "/", "/u") and #w.calls == 0)

-- A temp agent's folder (and one under it) is in no project.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
check(
	"temp: nothing moves and nothing is made",
	not PS.move(w.cx, 300, "1109-142507-p7-1.AbC", "/var/folders/xy/T/omp-scratch/1109-142507-p7-1.AbC", "/u")
		and not PS.move(w.cx, 300, "sub", "/tmp/omp-scratch-501/1109-1.x/sub", "/u")
		and #w.calls == 0
)
check("temp: a lookalike folder name is a plain project", PS.move(w.cx, 300, "omp-scratch-notes", "/u/omp-scratch-notes", "/u"))

-- The project of an unread checkout: nothing moves by a stand-in name.
do
	w = window({ { id = 10, name = "tern-plugins", host = 1 }, { id = 20, name = "side", host = 1 } })
	local timers, failed, project = {}, {}, nil
	local function timer(ms, fn) table.insert(timers, fn) end
	local function look() return project end
	-- The pane opened in a tab of session 10.
	local function opened(world) world.tabs[10] = { 100 }; table.insert(world.panes, { pane = 300, tab = 100, focused = false }) end
	opened(w)
	local function fail(reason) table.insert(failed, reason) end
	local function tick(cx) local fn = table.remove(timers, 1); if fn then fn(cx) end end
	ok = PS.move_known(timer, w.cx, 300, look, "/u/checkouts/side/spheres", "/u", fail)
	tick(w.cx)
	check("unread checkout: nothing is made or moved", ok and #w.calls == 0 and #failed == 0 and #timers == 1)
	project = "side"
	tick(w.cx)
	check("then it moves to its project's session", table.concat(w.calls, "|") == "move 300 20 false" and #timers == 0 and #failed == 0, table.concat(w.calls, "|"))
	-- An agent in another project's session, while you are in its own: its tab still moves.
	w = window({ { id = 10, name = "tern-plugins", host = 1 }, { id = 20, name = "side", host = 1 } })
	opened(w)
	w.shown = 20
	PS.move_known(timer, w.cx, 300, look, "/u/side", "/u", fail)
	check("the session that holds the pane counts, not the one you are in", table.concat(w.calls, "|") == "move 300 20 false", table.concat(w.calls, "|"))
	-- What you do while it waits: go to the project's session; or close the pane, move it, go into it, or show another host.
	for what, act in {
		target = function() w.shown = 20 end,
		closed = function() table.clear(w.panes) end,
		moved = function() w.tabs[10], w.tabs[30] = {}, { 100 } end,
		focused = function() w.panes[1].focused = true end,
		host = function() w.host = 2 end,
	} do
		w = window({ { id = 10, name = "tern-plugins", host = 1 }, { id = 30, name = "other", host = 1 } })
		if what == "target" then w.cx.sessions.list(nil)[2] = { id = 20, name = "side", host = 1 } end
		opened(w)
		project = nil
		PS.move_known(timer, w.cx, 300, look, "/u/checkouts/side", "/u", fail)
		-- Seen once where it opened, before you act.
		tick(w.cx)
		table.clear(failed)
		act()
		project = "side"
		for _ = 1, PS.LOOKS + 5 do tick(w.cx) end
		local want = if what == "target" then "move 300 20 false" else ""
		check("late move, " .. what .. ": " .. (if want == "" then "nothing moves" else "it still moves"),
			table.concat(w.calls, "|") == want and #timers == 0, table.concat(w.calls, "|"))
		check("late move, " .. what .. ": the log has the reason only when nothing moved", #failed == (if want == "" then 1 else 0), table.concat(failed, "|"))
	end
	-- Tern lists the new pane late.
	w = window({ { id = 10, name = "tern-plugins", host = 1 }, { id = 20, name = "side", host = 1 } })
	project = nil
	table.clear(failed)
	PS.move_known(timer, w.cx, 300, look, "/u/checkouts/side", "/u", fail)
	project = "side"
	tick(w.cx); tick(w.cx)
	check("a pane that is not listed yet does not end the wait", #w.calls == 0 and #timers == 1 and #failed == 0)
	opened(w)
	tick(w.cx)
	check("and moves once it is listed", table.concat(w.calls, "|") == "move 300 20 false" and #timers == 0, table.concat(w.calls, "|"))
	table.clear(failed)
	w = window({ { id = 10, name = "tern-plugins", host = 1 } })
	opened(w)
	project = nil
	PS.move_known(timer, w.cx, 300, look, "/u/checkouts/side", "/u", fail)
	for _ = 1, PS.LOOKS + 5 do tick(w.cx) end
	check("no answer in time: it stays where it opened, and the log says so", #w.calls == 0 and #timers == 0 and #failed == 1, tostring(#failed))
	PS.move_known(timer, w.cx, 300, look, "/u/checkouts/side", "/u", fail)
	tick(nil)
	check("a closed window ends it", #timers == 0 and #failed == 2)
end

T.done()
