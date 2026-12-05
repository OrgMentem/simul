--!nonstrict
-- Run with: luau tests/project_session.test.luau
local PS = require("../lib/project_session")

local T = require("./helpers/check")
local check = T.check

-- A window with sessions on host 1 (and one on host 2); `create` switches to
-- the new session and opens a shell tab there, as Tern does.
local function window(rows)
	local w = { calls = {}, shown = 10, next_id = 50, next_tab = 500, tabs = {}, panes = {}, move_fails = false }
	for _, row in rows do
		w.tabs[row.id] = {}
	end
	local function log(...)
		table.insert(w.calls, table.concat(table.pack(...), " "))
	end
	w.cx = {
		sessions = {
			current = function(_)
				return { id = w.shown, host = 1 }
			end,
			list = function(_)
				return rows
			end,
			create = function(_, opts)
				local id = w.next_id
				w.next_id += 1
				table.insert(rows, { id = id, name = opts.name, host = 1 })
				w.tabs[id] = { w.next_tab }
				table.insert(w.panes, { pane = 900, tab = w.next_tab })
				w.next_tab += 1
				w.shown = id
				log("create", opts.name, opts.cwd)
				return { id = id }
			end,
			switch = function(_, id)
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

-- Already in its project's session: nothing to do.
w = window({ { id = 10, name = "simul", host = 1 } })
ok = PS.move(w.cx, 300, "simul", "/u/simul", "/u")
check("same session: no move", ok and #w.calls == 0)

-- The home folder and / are in no project: no session is made for them.
w = window({ { id = 10, name = "tern-plugins", host = 1 } })
check("home: nothing moves and nothing is made", not PS.move(w.cx, 300, "u", "/u", "/u") and not PS.move(w.cx, 300, "x", "/", "/u") and #w.calls == 0)

T.done()
