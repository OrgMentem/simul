--!nonstrict
-- The checks of tests/bar_markers.test.sh, which runs window.luau with the
-- fake `tern` below. No real Tern call is made.
local R = require("../simul")
local T = { commands = {}, events = {}, store = {}, files = {}, revealed = {}, crossed = {}, toasts = {} }
local noop = function() end
T.tern = {
	runtime = { os = "macos" }, plugin = { id = "simul", dir = "/tmp/bar-markers" },
	getenv = function() return nil end, now = function() return 10000 end,
	kv = { get = function(k) return T.store[k] end, set = function(k, v) T.store[k] = v end },
	json = { null = newproxy(), array = function(t) return t or {} end, encode = function() return "{}" end },
	command = function(c) T.commands[c.id] = c.run end, on = function(k, f) T.events[k] = f end,
	route = { link = noop }, chrome = { status = noop, widget = noop, refresh = noop },
	timer = function() return { cancel = noop } end, sleep = function() return { next = noop } end,
	process = { run = noop }, log = { warn = noop, info = noop },
	fs = {
		exists = function(path) return T.files[path] ~= nil end,
		read = function(path)
			local text = T.files[path]
			if text == nil or T.unreadable then error("cannot read") end
			return text
		end,
	},
}

local failures = 0
local function check(name, ok, detail)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local MARKERS = "/state/" .. R.BAR_MARKERS_FILE
function T.run(api)
	-- This window ("main") lists panes 7 and 8; the first needs the user first.
	local rows = {}
	for i, pane in { 7, 8 } do
		rows[i] = { pane = pane, cwd = "/w" .. pane, name = "agent" .. pane, project = "p" .. pane, program = "omp",
			state = "waiting_input", since = i, alert = false, focused = false }
	end
	R.place(rows, 100)
	api.setup(rows)
	local focused = 99
	local cx = {
		session = { focused = function() return focused end, pane = function() return nil end },
		toast = function(_, kind, text) table.insert(T.toasts, text) end,
		window_key = function() return "" end,
	}
	local function press(n, text)
		T.revealed, T.crossed, T.toasts = {}, {}, {}
		T.files[MARKERS] = text
		api.marker(cx, n)
	end
	local now = os.time()
	local function line(age, window, panes) return string.format("%d %s %s\n", now - age, window, panes) end

	press(1, line(5, "2", "31 7 8"))
	check("a marker of another window's agent is shown in that window", #T.crossed == 1 and T.crossed[1].pane == 31 and T.crossed[1].window == "2" and #T.revealed == 0)
	press(2, line(5, "2", "31 7 8"))
	check("a marker of an agent this window lists is revealed here", #T.revealed == 1 and T.revealed[1] == 7 and #T.crossed == 0)
	press(1, line(5, "main", "31 7"))
	check("an agent the exporting window no longer lists is gone", #T.crossed == 0 and #T.revealed == 0 and T.toasts[1] == "The agent at marker 1 is gone", tostring(T.toasts[1]))
	press(1, line(5, "-", "31 7"))
	check("a marker with no window named is gone", #T.crossed == 0 and T.toasts[1] == "The agent at marker 1 is gone", tostring(T.toasts[1]))
	press(4, line(5, "2", "31 7 8"))
	check("a marker past the last drawn one says so", #T.revealed == 0 and #T.crossed == 0 and T.toasts[1] == "No agent at marker 4", tostring(T.toasts[1]))
	-- This window's own queue would put pane 7 first; the bar shows 8 first.
	press(1, line(5, "main", "8 7"))
	check("the bar's order wins over this window's queue", #T.revealed == 1 and T.revealed[1] == 8, tostring(T.revealed[1]))
	focused = 8
	press(1, line(5, "main", "8 7"))
	check("the marker of the pane in front does nothing", #T.revealed == 0 and #T.crossed == 0 and #T.toasts == 0)
	focused = 99
	-- With all_windows another window's agent is listed here, owned elsewhere.
	api.owner(7, "3")
	press(2, line(5, "2", "31 7"))
	check("an agent merged in from a third window is shown there", #T.crossed == 1 and T.crossed[1].pane == 7 and T.crossed[1].window == "3" and #T.revealed == 0)
	api.owner(7, nil)

	-- An old map is still the map: the bar keeps the file in step with its screen.
	press(1, line(3600, "2", "31 7 8"))
	check("an old marker map is still used", #T.crossed == 1 and T.crossed[1].pane == 31 and #T.revealed == 0)

	-- No file: no bar draws markers, so the window's own queue counts.
	press(1, nil)
	check("no markers file falls back to this window's queue", #T.revealed == 1 and T.revealed[1] == 7 and #T.crossed == 0)
	press(3, nil)
	check("the fallback says when it has no such agent", #T.revealed == 0 and T.toasts[1] == "No agent at marker 3", tostring(T.toasts[1]))
	-- A file that exists but whose read fails is no bar-less Mac either.
	T.unreadable = true
	press(1, line(5, "2", "31 7 8"))
	T.unreadable = false
	check("a map that exists but cannot be read says so and guesses nothing", #T.revealed == 0 and #T.crossed == 0 and #T.toasts == 1 and string.find(T.toasts[1], "not known", 1, true) ~= nil, tostring(T.toasts[1]))
	-- A file that cannot be read is no reason to guess from the local queue.
	press(1, "not a line")
	check("a file that is not a marker line says so and guesses nothing", #T.revealed == 0 and #T.crossed == 0 and #T.toasts == 1 and string.find(T.toasts[1], "not known", 1, true) ~= nil, tostring(T.toasts[1]))

	if failures > 0 then
		error(string.format("%d check(s) failed", failures))
	end
end
return T
