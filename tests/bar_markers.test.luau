--!nonstrict
-- The checks of tests/bar_markers.test.sh, which runs window.luau with the
-- fake `tern` below. No real Tern call is made.
local R = require("../lib/simul")
local T = { commands = {}, events = {}, store = {}, files = {}, revealed = {}, crossed = {}, toasts = {} }
local noop = function() end
T.tern = {
	runtime = { os = "macos" }, plugin = { id = "simul", dir = "/tmp/bar-markers" },
	getenv = function() return nil end, now = function() return 10000 end,
	kv = { get = function(k) return T.store[k] end, set = function(k, v) T.store[k] = v end },
	json = { null = newproxy(), array = function(t) return t or {} end, encode = function() return "{}" end },
	command = function(c) T.commands[c.id] = c.run end, on = function(k, f) T.events[k] = f end,
	bind = function(chord, run) T.commands[chord] = run end,
	route = { link = noop, open = noop }, chrome = { status = noop, widget = noop, refresh = noop },
	timer = function(delay, fn)
		if delay == 0 and T.dispatch then
			if T.held then table.insert(T.held, fn) else fn(T.dispatch) end
		end
		return { cancel = noop }
	end,
	sleep = function(delay)
		return { next = function(_, fn)
			if delay == 0 and T.dispatch then T.wake = fn end
		end }
	end,
	process = { run = noop }, log = { warn = noop, info = noop },
	fs = {
		exists = function(path) return T.files[path] ~= nil end,
		remove = function(path) T.files[path] = nil end,
		read = function(path)
			local text = T.files[path]
			if text == nil or T.unreadable then error("cannot read") end
			return text
		end,
	},
}

local H = require("./helpers/check")
local check = H.check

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

	-- The URL lands in window 2, which has no queue. Only main (the
	-- exporter) can open its roster and ask for the card of its live head.
	local Q = require("../lib/queue_open")
	local click = T.commands["ctrl+cmd+alt+shift+f12"]
	local other = { window_key = function() return "2" end, session = cx.session, toast = cx.toast }
	T.crossed, T.toasts = {}, {}
	T.files[MARKERS] = nil
	T.export = { schema = 3, live = true, at = now, window = "main", queue = { { pane = 7 } } }
	api.setup({})
	click(other)
	api.bar_step(other)
	check("a click in the empty window does not announce all clear", #T.toasts == 0 and T.store[Q.KEY] == nil)
	T.commands["queue-head"](other)
	check("the hotkey still checks the empty window", T.toasts[1] == "All agents clear")
	api.setup(rows)
	T.dispatch, T.held = cx, {}
	local replay = T.store.bar_queue
	api.bar_step(cx)
	T.events.budget({ hook = "timer", state = "paused", paused_ms = 30000 }, cx)
	local function wake()
		local fn = T.wake
		T.wake = nil
		if fn then fn(nil, nil, cx) end
	end
	wake()
	check("a timer pause after scheduling cannot strand a click", #T.crossed == 1)
	T.events.budget({ hook = "timer", state = "resumed" }, cx)
	for _, fn in T.held do fn(cx) end
	T.held = nil
	T.store.bar_queue = replay
	api.bar_step(cx)
	wake()
	T.dispatch = nil
	local requests = T.store[Q.KEY]
	check("the exporter opens the head card and focuses its own roster once",
		requests and requests["77"].pane == 7 and requests["88"] == nil and #T.crossed == 1
			and T.crossed[1].window == "main" and T.crossed[1].pane == 77)
	T.export.window, T.export.at = "2", now - 181
	T.store[Q.KEY] = nil
	click(cx)
	check("a stale export leaves the click in the receiving window", T.store[Q.KEY] and T.store[Q.KEY]["77"].pane == 7)

	-- The bar rejected window 2's draw, then its hide. Both clicks still
	-- belong to main, even when the newest file says the queue is empty.
	T.files[MARKERS] = line(3600, "main", "7 8")
	T.export.at = now
	T.store[Q.KEY] = nil
	click(cx)
	check("a rejected draw keeps a local click in the drawn window",
		T.store[Q.KEY] and T.store[Q.KEY]["77"].pane == 7 and T.store.bar_queue == nil)
	T.export.queue = {}
	T.store[Q.KEY], T.crossed = nil, {}
	api.setup({})
	click(other)
	api.setup(rows)
	T.events.budget({ hook = "timer", state = "paused", paused_ms = 30000 }, cx)
	T.dispatch, T.held = cx, {}
	api.bar_step(cx)
	wake()
	check("after a rejected hide the drawn window opens its card before timers resume",
		T.store[Q.KEY] and T.store[Q.KEY]["77"].pane == 7 and #T.crossed == 1 and T.crossed[1].window == "main")
	T.events.budget({ hook = "timer", state = "resumed" }, cx)
	local held = T.held
	T.held = nil
	for _, fn in held do fn(cx) end
	api.bar_step(cx)
	T.dispatch = nil
	check("resuming timers does not open the forwarded card again", #T.crossed == 1)

	-- A query failed after applying a different window's draw. The old
	-- marker map and a newer export both name the receiving window.
	local handoff = "/state/bar-click"
	T.files[MARKERS] = line(0, "2", "8")
	T.export.queue = { { pane = 8 } }
	T.dispatch, T.crossed = cx, {}
	for n = 1, 2 do
		T.files[handoff] = string.format("%d main 21-32-44-55-%d\n", now, n)
		T.store[Q.KEY] = nil
		click(other)
		api.bar_step(cx)
		if n == 1 and T.wake then
			T.wake(nil, "interrupted", nil)
			T.wake = nil
			api.bar_step(cx)
		end
		wake()
		check("the exporter handles distinct clicks on one draw: " .. n,
			T.store[Q.KEY] and T.store[Q.KEY]["77"].pane == 7 and #T.crossed == n and T.files[handoff] == nil)
	end
	T.store.bar_queue = replay
	api.bar_step(cx)
	wake()
	check("a much earlier restored request also stays consumed", #T.crossed == 2)
	T.store[Q.KEY] = nil
	T.files[handoff] = line(0, "-", "21-32-44-55-3")
	click(other)
	check("a click without an exporter cannot open another window", T.store[Q.KEY] == nil and T.store.bar_queue == nil)
	T.files[handoff] = line(Q.STALE_S + 1, "2", "21-32-44-55-4")
	click(cx)
	check("an expired click cannot fall through to the marker map", T.store[Q.KEY] == nil and T.store.bar_queue == nil)
	T.store.bar_queue = { window = "3", at = now - Q.STALE_S - 1, id = "closed" }
	api.bar_step(cx)
	check("a closed exporter leaves no live request or local fallback", T.store[Q.KEY] == nil and T.store.bar_queue == nil)
	T.files[handoff] = line(0, "main", "21-32-44-55-5")
	click(cx)
	check("a local click takes its draw once", T.store[Q.KEY] and T.store[Q.KEY]["77"].pane == 7 and T.files[handoff] == nil)
	T.dispatch = nil
	T.export = nil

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

	H.done()
end
return T
