--!nonstrict
-- The hotkey and the kanata listener of connectors/hammerspoon/simul.lua on a fake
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
			env = { HOME = "/home/fixture" },
			files = {},
			exec = {},
			logs = {},
			alerts = {},
			keys = {},
			activated = 0,
			timers = {},
			tasks = {},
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
		task = {
			new = function(path, done, args)
				local command = path .. " " .. table.concat(args, " ")
				local task = {}
				function task:start()
					table.insert(S.tasks, self)
					return self
				end
				function task:terminate()
					self.cancelled = true
				end
				function task:finish(status)
					local text = S.exec[command]
					done(status or (if text then 0 else 1), text or "")
				end
				return task
			end,
		},
		caffeinate = { watcher = {
			systemDidWake = 1,
			new = function(fn)
				local watcher = { fire = fn }
				function watcher:start() S.watcher = self end
				function watcher:stop() S.watcher = nil end
				return watcher
			end,
		} },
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
			bind = function(_mods: any, _key: string, fn: () -> ())
				S.hotkey = fn
				return { delete = function() S.hotkey = nil end }
			end,
		},
		urlevent = { bind = function(_name: string, fn: any) S.url = fn end },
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

	local chunk = getfenv(0).loadstring(source, "=simul")
	setfenv(chunk, setmetatable({ hs = hs, os = fake_os, io = fake_io }, { __index = getfenv(0) }))
	local M = chunk()

	local STATE = "/home/fixture/.local/state/simul/attention.json"
	local function state(at_age: number, live: boolean, queued: number): string
		local queue = {}
		for i = 1, queued do
			table.insert(queue, string.format('{"pane":%d,"project":"p"}', i))
		end
		return string.format('{"schema":3,"live":%s,"at":%d,"queue":[%s]}', tostring(live), S.now - at_age, table.concat(queue, ","))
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
	local info = hs.application.infoForBundlePath
	hs.application.infoForBundlePath = function() return nil end
	S.other_app.bundleID = function() return nil end
	S.exec["/bin/ps -o args= -p 7"] = "other"
	check("go: missing bundle IDs do not identify Tern", not M.go("test") and #S.keys == 0)
	hs.application.infoForBundlePath = info

	reset()
	S.tern_app.pid = function() return 4345 end
	check("go: an unreadable process receives no activation", not M.go("test") and S.activated == 0)
	S.exec["/bin/ps -o args= -p 4345"] = "tern"
	check("go: a later process lookup can recover", M.go("test") and S.activated == 1)

	for _, text in { '{"schema":3,"live":true,"queue":[]}', '{"schema":3,"live":true,"at":1000000}' } do
		reset()
		S.files[STATE] = text
		check("go: an incomplete export lets Tern decide", M.go("test") and S.activated == 1)
	end
	reset()
	S.files[STATE] = state(10, true, 2)
	check("go: a fresh queue activates Tern", M.go("test") == true and S.activated == 1)
	S.front = S.tern_app
	tick(#S.timers)
	check("go: then posts the queue chord", S.keys[1] == "ctrl+alt+cmd+i", tostring(S.keys[1]))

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
	S.files[STATE] = state(-500, true, 0)
	check("go: after a clock rollback an old empty queue cannot suppress a jump", M.go("test") and S.activated == 1)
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

	reset()
	M.on_message("agent:dismiss")
	local pending = S.timers[1]
	S.front = S.tern_app
	M.on_message("agent:prev")
	pending.fn()
	check("send: a late dismissal cannot follow a newer jump", pending.stopped and #S.keys == 1 and S.keys[1] == "ctrl+alt+cmd+u")
	reset()
	M.on_message("agent:dismiss")
	S.clock += 2
	S.front = S.tern_app
	tick(1)
	check("send: a poll that wakes after its deadline cannot dismiss the front agent", #S.keys == 0 and S.timers[1].stopped)

	-- A kanata message to a Tern that is not running says so too.
	reset()
	S.tern = nil
	check("send: Tern not running alerts", M.send({ mods = { "ctrl" }, key = "n" }, "kanata") == false and #S.alerts == 1)

	-- Inside Tern, no file is read: the same chord goes at once, also with a
	-- fresh empty queue (the plugin says so itself).
	reset()
	S.front = S.tern_app
	S.files[STATE] = state(10, true, 0)
	check("go: inside Tern posts the queue chord", M.go("test") == true and S.keys[1] == "ctrl+alt+cmd+i" and S.activated == 0, tostring(S.keys[1]))

	-- The bar names main, but Tern brings window 2 forward. Only the URL
	-- requests the exported queue (tests/bar_markers.test.sh drives the route).
	reset()
	S.files[STATE] = '{"schema":3,"live":true,"at":1000000,"window":"main","queue":[{"pane":7}]}'
	M.start()
	S.url()
	S.front = S.tern_app
	tick(#S.timers)
	S.hotkey()
	S.url()
	check("bar: activation and an in-app click request the exported window",
		S.activated == 1 and S.keys[1] == "ctrl+alt+cmd+shift+f12" and S.keys[3] == S.keys[1])
	check("bar: the hotkey in the other window still asks for its own queue", S.keys[2] == "ctrl+alt+cmd+i")
	M.stop()

	reset()
	S.files[STATE] = state(0, true, 0)
	S.files["/home/fixture/.local/state/simul/bar-markers"] = "999000 main 7\n"
	M.start()
	S.hotkey()
	check("bar: a rejected hide does not change the empty-queue hotkey", S.activated == 0)
	S.url()
	S.front = S.tern_app
	tick(#S.timers)
	check("bar: a rejected hide leaves the previous draw clickable outside Tern",
		S.activated == 1 and S.keys[1] == "ctrl+alt+cmd+shift+f12")
	M.stop()

	reset()
	S.files[STATE] = state(0, true, 0)
	local click = "/home/fixture/.local/state/simul/bar-click"
	S.files[click] = tostring(S.now - 16) .. " main 1-2-3\n"
	M.start()
	S.url()
	check("bar: an expired handoff cannot override an empty queue", S.activated == 0)
	S.files[click] = tostring(S.now) .. " main 1-2-3\n"
	S.hotkey()
	check("bar: a first draw handoff does not change the hotkey", S.activated == 0)
	S.url()
	S.front = S.tern_app
	tick(#S.timers)
	check("bar: a first draw remains clickable without a marker map after a rejected hide",
		S.activated == 1 and S.keys[1] == "ctrl+alt+cmd+shift+f12")
	M.stop()

	-- A sandbox Tern shares Tern's bundle id: it gets no chord, behind or in
	-- front. Its own pid, as the answer for a pid is kept.
	for _, front in { false, true } do
		reset()
		S.tern_app.pid = function()
			return if front then 4343 else 4344
		end
		local ps = "tern --control /tmp/tern-sandbox/x/control.sock\n"
		S.exec["/bin/ps -o args= -p 4343"], S.exec["/bin/ps -o args= -p 4344"] = ps, ps
		if front then
			S.front = S.tern_app
		end
		check("go: a sandbox gets no chord, in front " .. tostring(front), M.go("test") == false and S.activated == 0 and #S.keys == 0)
	end

	-- The kanata listener check.
	local PORT = M.config.kanata_port
	local KANATA = M.config.kanata_name
	local function listen(proto: string, addr: string, owner: string, pid: number): string
		return string.format(
			"%s       0      0  %s.%d        *.*                    LISTEN                 0            0  131072  131072           %s:%d  00100 00000006 0000000000000001 00000001 00000800      1      0 000000",
			proto,
			addr,
			PORT,
			owner,
			pid
		)
	end
	local HEADER = "Active Internet connections (including servers)\nProto Recv-Q Send-Q  Local Address          Foreign Address        (state)          rxbytes      txbytes  rhiwat  shiwat          process:pid    state  options           gencnt    flags   flags1 usecnt rtncnt fltrs\n"
	local OTHER = "tcp4       0      0  127.0.0.1.12345        *.*                    LISTEN                 0            0  131072  131072           demo-server:123  00100 00000006 0000000000000002 00000000 00000800      1      0 000000\n"
	local ESTABLISHED = string.format("tcp4       0      0  127.0.0.1.%d        127.0.0.1.50000        ESTABLISHED       10     20  131072  131072           kanata:99  00100 00000006 0000000000000003 00000001 00000800      1      0 000000\n", PORT)
	local NETSTAT = "/usr/sbin/netstat -anv -p tcp"

	local pids = M.listener_pids(HEADER .. OTHER .. ESTABLISHED .. listen("tcp4", "127.0.0.1", "kanata", 321) .. "\n" .. listen("tcp46", "*", "evil", 555) .. "\n", PORT)
	check("listener_pids: the loopback and the wildcard listener, not other ports or connections", #pids == 2 and pids[1] == "321" and pids[2] == "555", table.concat(pids, ","))
	check("listener_pids: a longer port number is another port", #M.listener_pids(string.gsub(listen("tcp4", "127.0.0.1", "x", 1), tostring(PORT), PORT .. "0"), PORT) == 0)
	check("listener_pids: a name with a space", M.listener_pids(listen("tcp4", "127.0.0.1", "My Daemon", 77), PORT)[1] == "77")

	local function machine(netstat: string, ps: { [number]: string })
		S.exec[NETSTAT] = netstat
		for pid, line in ps do
			S.exec["/bin/ps -o uid=,comm= -p " .. pid] = line
		end
	end

	reset()
	machine(HEADER .. OTHER, {})
	local ok, why = M.kanata_listening()
	check("kanata_listening: no listener is false and not an error", ok == false and why == nil)
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 " .. KANATA .. "\n" })
	check("kanata_listening: root's kanata is trusted", (M.kanata_listening()) == true)
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "  501 " .. KANATA .. "\n" })
	ok, why = M.kanata_listening()
	check("kanata_listening: the same name run by a user is refused", ok == false and why ~= nil and string.find(why, "321", 1, true) ~= nil, tostring(why))
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 /usr/libexec/other\n" })
	check("kanata_listening: a root process with another name is refused", (M.kanata_listening()) == false)
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 /Library/PrivilegedHelperTools/kanata\n" })
	check("kanata_listening: a path to kanata is as good as the name", (M.kanata_listening()) == true)
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "  501 kanata\n" })
	check("kanata_listening: a user's process named kanata is refused", (M.kanata_listening()) == false)
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321) .. "\n" .. listen("tcp46", "*", "evil", 555), { [321] = "    0 " .. KANATA .. "\n", [555] = "  501 /tmp/evil\n" })
	check("kanata_listening: kanata plus another listener is refused", (M.kanata_listening()) == false)
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), {})
	check("kanata_listening: a pid ps cannot read is refused", (M.kanata_listening()) == false)

	-- connect_kanata runs from M.start; the socket is made only for kanata.
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "evil", 555), { [555] = "  501 /tmp/evil\n" })
	M.start()
	S.tasks[1]:finish()
	check("start: a foreign listener gets no connection", #S.sockets == 0)
	check("start: the refusal is logged", #S.logs == 1 and string.find(S.logs[1], "not connecting", 1, true) ~= nil, tostring(S.logs[1]))
	M.stop()

	reset()
	machine(HEADER, {})
	M.start()
	tick(1)
	tick(1)
	check("probe: timer ticks do not overlap a pending netstat", #S.tasks == 1)
	S.tasks[1]:finish()
	check("start: no listener is quiet and makes no socket", #S.sockets == 0 and #S.logs == 0)
	for i = 2, 5 do
		tick(1)
		S.tasks[i]:finish()
	end
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 " .. KANATA .. "\n" })
	tick(1)
	S.tasks[6]:finish()
	check("probe: the first tick after repeated misses sees a new listener", #S.sockets == 1)
	M.stop()

	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 " .. KANATA .. "\n" })
	M.start()
	S.watcher.fire(hs.caffeinate.watcher.systemDidWake)
	check("probe: wake replaces a pending check immediately", #S.tasks == 2 and S.tasks[1].cancelled)
	S.tasks[1]:finish()
	check("probe: a late pre-sleep result cannot open a socket", #S.sockets == 0)
	S.tasks[2]:finish(1)
	check("probe: a failed netstat cannot authorize a socket from partial output", #S.sockets == 0)
	tick(1)
	M.stop()
	S.tasks[3]:finish()
	check("probe: stop cancels the watcher and ignores late results", S.watcher == nil and S.tasks[3].cancelled and #S.sockets == 0)

	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 " .. KANATA .. "\n" })
	M.start()
	S.tasks[1]:finish()
	check("start: root's kanata gets a connection", #S.sockets == 1 and S.sockets[1].host == "127.0.0.1" and S.sockets[1].port == PORT)
	S.sockets[1].on_connect()
	check("start: the connection is read", S.sockets[1].reads == 1 and not S.sockets[1].dropped)
	S.sockets[1].connected_now = true
	tick(1)
	S.watcher.fire(hs.caffeinate.watcher.systemDidWake)
	check("probe: a connected listener needs no timer or wake probe", #S.tasks == 1 and not S.sockets[1].dropped)
	-- A command that arrives: dismiss posts its chord in Tern.
	S.front = S.tern_app
	S.sockets[1].on_data('{"MessagePush":{"message":["agent:dismiss"]}}\n')
	check("start: a command from kanata posts its chord", S.keys[1] == "ctrl+alt+cmd+n", tostring(S.keys[1]))
	M.stop()

	-- The port taken between the check and the connect.
	reset()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "kanata", 321), { [321] = "    0 " .. KANATA .. "\n" })
	M.start()
	S.tasks[1]:finish()
	machine(HEADER .. listen("tcp4", "127.0.0.1", "evil", 555), { [555] = "  501 /tmp/evil\n" })
	S.sockets[1].on_connect()
	check("start: a listener that took the port after the check is dropped unread", S.sockets[1].dropped and S.sockets[1].reads == 0)
	M.stop()

	if failures > 0 then
		error(string.format("%d check(s) failed", failures))
	end
end
