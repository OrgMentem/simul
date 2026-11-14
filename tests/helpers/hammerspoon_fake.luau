-- The entire native boundary is fake. The real module never sees host io/os.
local H = require("./hammerspoon_parser")
local J = require("./json")
return function(source, setting, attention, fail)
	local f = { now = 1000, timers = {}, watches = {}, logs = {}, errors = {}, files = {}, dirs = {},
		reads = {}, writes = 0, mac_reads = 0, hotkeys = {}, urls = {}, strokes = 0, steps = {}, stops = {} }
	local function step(label)
		table.insert(f.steps, label)
		if fail == label then error("injected " .. label) end
	end
	f.home = "/fixture/home"
	f.a = "/fixture/home/Library/DoNotDisturb/DB/Assertions.json"
	f.c = "/fixture/home/Library/DoNotDisturb/DB/ModeConfigurations.json"
	f.output = "/fixture/state/agent-areas/focus.json"
	f.attention = "/fixture/state/agent-radar/attention.json"
	f.export_dir = "/fixture/state/agent-radar"
	f.dirs[f.export_dir] = true
	f.dirs["/fixture/home/Library/DoNotDisturb/DB"] = true
	f.assertions, f.configurations = H.assertions("mode.a"), H.config()
	f.files[f.a], f.files[f.c], f.files[f.attention] = "assertions", "configurations", attention
	local function resource(label, callback)
		local r = { label = label, callback = callback, active = false }
		function r:start() step(label .. ".start"); self.active = true; return self end
		function r:stop()
			f.stops[label] = (f.stops[label] or 0) + 1; self.active = false
			step(label .. ".stop")
		end
		return r
	end
	local function timer(delay, callback, repeating)
		local label
		if repeating then
			label = delay == 60 and "source.timer" or (f.M.kanata_timer == nil and "kanata.timer" or "gate.timer")
		else label = delay == 0 and "source.initial" or "source.retry" end
		step(label .. ".new")
		local t = resource(label, callback)
		t.active, t.due, t.interval = true, f.now + delay, repeating and delay or nil
		table.insert(f.timers, t)
		return t
	end
	function f.advance(seconds)
		local untilTime = f.now + seconds
		for _ = 1, 2000 do
			local nextTimer
			for _, t in f.timers do
				if t.active and t.due <= untilTime and (not nextTimer or t.due < nextTimer.due) then nextTimer = t end
			end
			if not nextTimer then f.now = untilTime; return end
			f.now = nextTimer.due
			if nextTimer.interval then nextTimer.due += nextTimer.interval else nextTimer.active = false end
			nextTimer.callback()
		end
		error("FAIL fake scheduler did not settle")
	end
	function f.event(kind)
		for _, w in table.clone(f.watches) do
			if w.active and w.label == kind .. ".watch" then w.callback({}) end
		end
	end
	local function io_open(path, mode)
		if mode == "w" then
			step("write.open")
			return {
				write = function(_, text) step("write.bytes"); f.files[path] = text; return true end,
				close = function() step("write.close"); return true end,
			}
		end
		table.insert(f.reads, path)
		if path == f.a or path == f.c then f.mac_reads += 1; step("source.read") end
		if not f.files[path] then return nil end
		return { read = function() return f.files[path] end, close = function() end }
	end
	local fake_os = {
		getenv = function(key)
			if key == "HOME" then step("source.home"); return f.home end
			if key == "XDG_STATE_HOME" then return "/fixture/state" end
			return nil
		end,
		time = function() return f.now end,
		rename = function(from, to) step("write.rename"); f.files[to] = f.files[from]; f.files[from] = nil; f.writes += 1; return true end,
		remove = function(path) f.files[path] = nil; return true end,
	}
	local app = { bundleID = function() return "fixture.tern" end, pid = function() return 42 end }
	local hs = {
		logger = { new = function() return { i = function(line) step("log.info"); table.insert(f.logs, line) end,
			e = function(line) table.insert(f.errors, line) end } end },
		json = { decode = function(text)
			if text == "assertions" then step("source.decode"); return f.assertions end
			if text == "configurations" then step("source.decode"); return f.configurations end
			return J.decode(text)
		end },
		timer = { doEvery = function(delay, fn) return timer(delay, fn, true) end,
			doAfter = function(delay, fn) return timer(delay, fn, false) end,
			secondsSinceEpoch = function() return f.now end },
		pathwatcher = { new = function(path, fn)
			local label = path:find("/DoNotDisturb/", 1, true) and "source.watch" or "gate.watch"
			step(label .. ".new")
			local w = resource(label, fn); w.path = path; table.insert(f.watches, w); return w
		end },
		fs = { attributes = function(path) step(path == f.export_dir and "gate.mode" or "write.mode"); return f.dirs[path] and "directory" end,
			mkdir = function(path) step("write.mkdir"); f.dirs[path] = true; return true end },
		host = { uuid = function() step("write.uuid"); return "fixture-uuid" end },
		hotkey = { bind = function(_, _, fn)
			local hotkey = { callback = fn, delete = function() end }; table.insert(f.hotkeys, hotkey); return hotkey
		end },
		urlevent = { bind = function(key, fn) f.urls[key] = fn end },
		socket = { new = function()
			return { connected = function() return true end, connect = function() end,
				read = function() end, disconnect = function() end }
		end },
		application = { frontmostApplication = function() return app end,
			infoForBundlePath = function() return { CFBundleIdentifier = "fixture.tern" } end },
		execute = function() return "fixture tern", true end,
		eventtap = { keyStroke = function() f.strokes += 1 end },
	}
	f.hs = hs
	f.M = H.load(source, { hs = hs, io = { open = io_open }, os = fake_os })
	if setting ~= nil then f.M.config.focus = setting end
	return f
end
