--!nonstrict
-- The hotkey and the kanata listener of hammerspoon/simul.lua on a fake
-- machine: `hs`, `os` and `io` are fakes, the module is loaded from its source
-- text with `loadstring`, and the checks drive its public functions. Called by
-- tests/hammerspoon.test.sh.
local json = require("./json")

return function(source: string)
	local failures = 0
	local function check(name: string, ok: boolean, detail: string?)
		if ok then
			print("ok   " .. name)
		else
			failures += 1
			print("FAIL " .. name .. (if detail then ": " .. detail else ""))
		end
	end

	-- The fake machine. `reset` puts it back to: Tern running in the background,
	-- no state file, no listener on the kanata port.
	local S: any
	local function reset()
		S = {
			now = 1000000,
			clock = 0,
			env = { HOME = "/home/u" },
			files = {},
			exec = {},
			logs = {},
			alerts = {},
			keys = {},
			activated = 0,
			timers = {},
			sockets = {},
			front = nil,
			tern = nil,
		}
		local tern_front = false
		S.tern_app = {
			pid = function()
				return 4242
			end,
			bundleID = function()
				return "dev.tern.app"
			end,
			activate = function()
				S.activated += 1
			end,
		}
		S.other_app = {
			pid = function()
				return 7
			end,
			bundleID = function()
				return "com.other"
			end,
		}
		S.front = S.other_app
		S.tern = S.tern_app
		S.exec["/bin/ps -o args= -p 4242"] = "/Applications/Tern.app/Contents/MacOS/tern\n"
	end

	local hs = {
		logger = {
			new = function(_name: string, _level: string)
				return {
					i = function(text: string)
						table.insert(S.logs, "i " .. text)
					end,
					w = function(text: string)
						table.insert(S.logs, "w " .. text)
					end,
				}
			end,
		},
		alert = {
			show = function(text: string)
				table.insert(S.alerts, text)
			end,
		},
		execute = function(command: string)
			local out = S.exec[command]
			if out == nil then
				return "", false
			end
			return out, true
		end,
		json = { decode = json.decode },
		application = {
			infoForBundlePath = function(_path: string)
				return { CFBundleIdentifier = "dev.tern.app" }
			end,
			applicationsForBundleID = function(_id: string)
				return if S.tern then { S.tern } else {}
			end,
			frontmostApplication = function()
				return S.front
			end,
		},
		timer = {
			secondsSinceEpoch = function()
				return S.clock
			end,
			doEvery = function(_interval: number, fn: () -> ())
				local timer = { fn = fn, stopped = false }
				function timer.stop(self)
					self.stopped = true
				end
				table.insert(S.timers, timer)
				return timer
			end,
		},
		eventtap = {
			keyStroke = function(mods: { string }, key: string, _delay: number)
				table.insert(S.keys, table.concat(mods, "+") .. "+" .. key)
			end,
		},
		hotkey = {
			bind = function(_mods: any, _key: string, _fn: () -> ())
				return { delete = function() end }
			end,
		},
		urlevent = { bind = function(_name: string, _fn: any) end },
		socket = {
			new = function(on_data: (string) -> ())
				local socket = { on_data = on_data, connected_now = false, reads = 0, dropped = false }
				function socket.connect(self, host: string, port: number, on_connect: () -> ())
					self.host, self.port, self.on_connect = host, port, on_connect
				end
				function socket.connected(self)
					return self.connected_now
				end
				function socket.disconnect(self)
					self.dropped = true
					self.connected_now = false
				end
				function socket.read(self, _delimiter: string)
					self.reads += 1
				end
				table.insert(S.sockets, socket)
				return socket
			end,
		},
	}
	local fake_os = setmetatable({
		getenv = function(name: string)
			return S.env[name]
		end,
		time = function()
			return S.now
		end,
	}, { __index = os })
	local fake_io = {
		open = function(path: string, _mode: string)
			local text = S.files[path]
			if text == nil then
				return nil
			end
			return {
				read = function(_self, _format: string)
					return text
				end,
				close = function() end,
			}
		end,
	}

	local chunk = loadstring(source, "=simul")
	setfenv(chunk, setmetatable({ hs = hs, os = fake_os, io = fake_io }, { __index = getfenv(0) }))
	local M = chunk()

	local STATE = "/home/u/.local/state/simul/attention.json"
	local function state(at_age: number, live: boolean, queued: number): string
		local queue = {}
		for i = 1, queued do
			table.insert(queue, string.format('{"pane":%d,"project":"p"}', i))
		end
		return string.format('{"schema":2,"live":%s,"at":%d,"queue":[%s]}', tostring(live), S.now - at_age, table.concat(queue, ","))
	end
	-- Tern comes to the front: the poll timer's next tick posts the chord.
	local function tick(index: number)
		local timer = S.timers[index]
		if timer ~= nil and not timer.stopped then
			timer.fn()
		end
	end

	-- The hotkey outside Tern.
	reset()
	S.files[STATE] = state(10, true, 2)
	check("go: a fresh queue activates Tern", M.go("test") == true and S.activated == 1)
	S.front = S.tern_app
	tick(#S.timers)
	check("go: then posts the head chord", S.keys[1] == "ctrl+alt+cmd+j", tostring(S.keys[1]))

	reset()
	S.files[STATE] = state(10, true, 0)
	check("go: a fresh empty queue does nothing", M.go("test") == false and S.activated == 0)
	check("go: a fresh empty queue shows no alert", #S.alerts == 0)

	reset()
	S.files[STATE] = state(10, false, 2)
	check("go: live false does nothing", M.go("test") == false and S.activated == 0 and #S.alerts == 0)

	-- A stale export is unknown, like no file: Tern comes forward.
	reset()
	S.files[STATE] = state(500, true, 2)
	check("go: a stale file with a queue activates Tern", M.go("test") == true and S.activated == 1)
	reset()
	S.files[STATE] = state(500, true, 0)
	check("go: a stale empty file still activates Tern", M.go("test") == true and S.activated == 1)
	reset()
	check("go: no file activates Tern", M.go("test") == true and S.activated == 1)
	reset()
	S.files[STATE] = "not json"
	check("go: an unreadable file activates Tern", M.go("test") == true and S.activated == 1)

	-- Tern cannot take the jump: said, apart from an empty queue.
	reset()
	S.tern = nil
	S.files[STATE] = state(500, true, 2)
	check("go: Tern not running returns false", M.go("hotkey") == false)
	check("go: Tern not running alerts", #S.alerts == 1 and string.find(S.alerts[1], "Tern is not running", 1, true) ~= nil, tostring(S.alerts[1]))
	reset()
	S.files[STATE] = state(10, true, 1)
	M.go("hotkey")
	S.clock += 2 -- past poll_timeout, Tern never in front
	tick(#S.timers)
	check("go: Tern not coming to the front alerts", #S.alerts == 1 and string.find(S.alerts[1], "front", 1, true) ~= nil, tostring(S.alerts[1]))
	check("go: and posts nothing", #S.keys == 0)

	-- A kanata message to a Tern that is not running says so too.
	reset()
	S.tern = nil
	check("send: Tern not running alerts", M.send({ mods = { "ctrl" }, key = "n" }, "kanata") == false and #S.alerts == 1)

	-- Inside Tern, no file is read.
	reset()
	S.front = S.tern_app
	check("go: inside Tern posts next", M.go("test") == true and S.keys[1] == "alt+cmd+j")

	if failures > 0 then
		error(string.format("%d check(s) failed", failures))
	end
end
