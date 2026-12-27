-- The entire native boundary is fake. The real module never sees host io/os.
local J = require("./json")
local F = {}

function F.eq(actual, expected, label)
	assert(actual == expected, "FAIL " .. label .. ": got " .. tostring(actual) .. ", expected " .. tostring(expected))
	print("ok " .. label)
end

function F.load(source, extra)
	local env = setmetatable(extra, { __index = getfenv() })
	return setfenv(assert(loadstring(source, "simul.lua")), env)()
end

-- `attention`: attention.json's text, or nil for none.
function F.new(source, attention)
	local f = { now = 1000, timers = {}, logs = {}, errors = {}, reads = {}, hotkeys = {}, urls = {}, strokes = 0 }
	f.attention = "/fixture/state/simul/attention.json"
	local function timer(delay, callback, repeating)
		local t = { callback = callback, active = true, delay = delay, repeating = repeating }
		function t:stop() self.active = false end
		table.insert(f.timers, t)
		return t
	end
	local function io_open(path)
		table.insert(f.reads, path)
		if path ~= f.attention or attention == nil then return nil end
		return { read = function() return attention end, close = function() end }
	end
	local fake_os = {
		getenv = function(key)
			if key == "HOME" then return "/fixture/home" end
			if key == "XDG_STATE_HOME" then return "/fixture/state" end
			return nil
		end,
		time = function() return f.now end,
	}
	local app = { bundleID = function() return "fixture.tern" end, pid = function() return 42 end }
	local hs = {
		logger = { new = function() return { i = function(line) table.insert(f.logs, line) end,
			e = function(line) table.insert(f.errors, line) end } end },
		json = { decode = function(text) return J.decode(text) end },
		task = { new = function()
			return { start = function(self) return self end, terminate = function() end }
		end },
		caffeinate = { watcher = { new = function()
			return { start = function() end, stop = function() end }
		end } },
		timer = { doEvery = function(delay, fn) return timer(delay, fn, true) end,
			doAfter = function(delay, fn) return timer(delay, fn, false) end,
			secondsSinceEpoch = function() return f.now end },
		hotkey = { bind = function(_, _, fn)
			local hotkey = { callback = fn, deleted = false }
			function hotkey:delete() self.deleted = true end
			table.insert(f.hotkeys, hotkey)
			return hotkey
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
	f.M = F.load(source, { hs = hs, io = { open = io_open }, os = fake_os })
	return f
end

return F
