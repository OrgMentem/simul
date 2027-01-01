--!nonstrict
-- Run with: luau tests/remote_mail.test.luau
-- `simul_message` between two hosts (omp/FEED.md §10.1): both host halves and
-- the window that carries, in memory. tests/remote_mail.test.sh runs the
-- script that writes the inbox.
local json = require("./helpers/json")
local Net = require("./helpers/remote_net")
local Mail = require("../lib/remote_mail")
local Service = require("../lib/remote_service")
local Remote = require("../lib/remote_feed")
local Window = require("../lib/remote_window")
local T = require("./helpers/check")
local check = T.check

local ROOT = "/h/.omp/run/simul"
local MAC, NAS = 7, Net.PANE
local MAC_S, NAS_S = "00000000-0000-7000-8000-00000000000b", Net.SESSION
local MAC_FILE = "/Users/me/2026-01-01T00-00-00-000Z_" .. MAC_S .. ".jsonl"

local function machine(net, name)
	local m = { name = name, files = {}, hooks = {}, live = { ["42"] = true }, ran = {}, wake = 1, on = true, tern = "/bin/tern" }
	m.api = {
		getenv = function(key) return if key == "HOME" then "/h" else nil end,
		now = function() return net.clock end,
		runtime = { os = "macos" },
		plugin = { dir = "/plugin" },
		kv = { get = function(key) return if key == "tern" then m.tern else nil end },
		json = { decode = json.decode, encode = Net.encode, array = function(v) return v end },
		fs = {
			read = function(path, limit)
				local text = m.files[path]
				if text == nil or #text > limit then error("no file " .. path) end
				return text
			end,
			write = function(path, text) m.files[path] = text; if m.wrote then m.wrote(path) end end,
			exists = function(path) return m.files[path] ~= nil end,
			remove = function(path) m.files[path] = nil end,
			mkdir = function() end,
			list = function(path)
				local out = {}
				for file in m.files do
					local rest = if string.sub(file, 1, #path + 1) == path .. "/" then string.sub(file, #path + 2) else nil
					if rest ~= nil and string.find(rest, "/", 1, true) == nil then table.insert(out, rest) end
				end
				table.sort(out)
				return out
			end,
		},
		process = { run = function(argv, opts, done)
			table.insert(m.ran, argv)
			local status = 0
			local window = if argv[3] == "--window" then argv[4] else ""
			if argv[3] == Mail.POST then
				local root, session, file, host, id, pid = argv[5], argv[6], argv[7], argv[8], argv[9], argv[10]
				-- As the script; `m.stop`: it stops before it moves the message.
				local seen = root .. "/remote/seen/" .. host .. "/" .. session .. "~" .. id
				if m.files[seen] ~= nil and m.files[seen .. "/msg"] == nil then
					status = if m.files[seen .. "/no"] ~= nil then 6 else 7
				elseif pid ~= "" and not m.live[pid] then status = 4
				elseif pid == "" then
					m.files[seen .. "/no"], m.files[seen], m.files[seen .. "/msg"] = opts.stdin, "", nil
					status = 6
				else
					m.files[seen], m.files[seen .. "/msg"] = "", m.files[seen .. "/msg"] or opts.stdin
					if m.stop then status = 137 else
						m.files[root .. "/inbox/" .. session .. "/" .. file], m.files[seen .. "/msg"] = m.files[seen .. "/msg"], nil
					end
				end
				if m.posted ~= nil then m.posted() end
			elseif argv[3] == Mail.DONE then
				for i = 6, #argv, 2 do
					local path = argv[5] .. "/" .. argv[i]
					if m.files[path .. ".sent"] ~= nil then
						m.files[path .. ".done"], m.files[path .. ".sent"] = m.files[path .. ".done"] or argv[i + 1], nil
					end
				end
			elseif argv[3] == Mail.NAME then
				local path = argv[5] .. "/id"
				if m.files[path] == nil then m.files[path] = m.first_id or argv[6] end
			elseif argv[3] == Mail.CLAIM then
				if m.claim ~= nil then m.claim() end
				for i = 6, #argv do
					local path = argv[5] .. "/" .. argv[i]
					if m.files[path] ~= nil then m.files[path .. ".sent"], m.files[path] = m.files[path], nil end
				end
			elseif argv[3] == Mail.WAKE then
				local path = argv[5] .. "/" .. argv[6]
				if (m.files[path] or "") == argv[7] then m.files[path] = if argv[8] == "" then nil else argv[8] else status = 1 end
			elseif argv[2] == "wake" then
				status = m.wake
				if m.woken ~= nil then m.woken() end
			end
			-- `m.hold`: the commands whose answer waits in `m.held`.
			local queue = if m.hold ~= nil and m.hold(argv) then m.held else net.queue
			table.insert(queue, function() done({ status = if argv[2] == "inspect" and m.deaf ~= nil and window == m.deaf then 1 else status, stdout = if argv[1] == "/bin/ps" then " 42\n" elseif argv[2] == "inspect" and window == m.deaf then "" elseif argv[2] == "inspect" and m.bare ~= nil and window == m.bare then "{}" elseif argv[2] == "inspect" then Net.encode({ clients = { { window = "" }, { window = "w2" }, { window = "w2" } }, panes = (m.panes or {})[window] or {} }) else "", stderr = "" }) end)
		end },
		on = function(event, fn) if event == "message" then table.insert(m.hooks, fn) end end,
		timer = function() end,
		log = { warn = function(...) error(table.concat({ ... }, " ")) end },
	}
	function m.feed(session, pane, file, edit)
		local value = Net.feed(os.time(), function(v)
			v.session_id, v.session_file, v.pane, v.inbox = session, file, pane, 2
			if edit then edit(v) end
		end)
		m.files[ROOT .. "/" .. session .. ".json"] = Net.encode(value)
	end
	function m.inbox(session)
		local out = {}
		for path, text in m.files do
			if string.find(path, "/inbox/" .. session .. "/", 1, true) then table.insert(out, json.decode(text)) end
		end
		return out
	end
	local serial = 0
	-- As omp/simul-feed.ts postToHost: the file, by its path. The mac is known
	-- on the other host by the id it gave itself.
	function m.send(host, session, edit, ms)
		serial += 1
		host = if host == "mac" then net.mac.files[ROOT .. "/remote/id"] else host
		local id = name .. serial
		local value = { id = id, from_session = if name == "mac" then MAC_S else NAS_S, from_title = "Sender", to_session = session,
			kind = "request", expects_reply = true, body = "What is in the log?" }
		if edit then edit(value) end
		local path = string.format("%s/remote/outbox/%s/%015d-%07d-%06d-%s.json", ROOT, Mail.folder(host), ms or os.time() * 1000, 1, serial, id)
		m.files[path] = Net.encode(value)
		return path, id
	end
	function m.done(path)
		local text = m.files[path .. ".done"]
		return if text ~= nil then json.decode(text) else nil
	end
	return m
end

local function world()
	local net = { clock = 0, queue = {}, sent = {}, lose = {} }
	local mac, nas = machine(net, "mac"), machine(net, "server")
	net.mac, net.nas = mac, nas
	Service.install(mac.api, function() return mac.on end)
	Remote.new(mac.api)
	Service.install(nas.api, function() return nas.on end)
	mac.feed(MAC_S, MAC, MAC_FILE)
	nas.feed(NAS_S, NAS, Net.FILE)
	local hosts = {}
	function hosts:list()
		return { { id = 0, name = "mac", kind = "local", state = "connected", panes = { MAC } },
			{ id = 1, name = "server", kind = "remote", address = "dev@server", state = if net.down then "reconnecting" else "connected", panes = net.panes or { NAS } } }
	end
	function hosts:send(host, data)
		local side = if host == "local" then mac else nas
		local copy = json.decode(Net.encode(data))
		table.insert(net.sent, { side = side.name, data = copy })
		local waiting, settled = {}, false
		function waiting:next(fn) waiting.fn = fn end
		local function settle(value, err)
			if settled then return end
			settled = true
			-- An answer that gets lost: the host did its part.
			local drop = net.lose[side.name] and data.op == "remote_mail"
			if drop then net.lose[side.name] = nil end
			table.insert(net.queue, function() waiting.fn(if drop then nil else value, if drop then "send timed out" else err, net.cx) end)
		end
		table.insert(net.queue, function()
			local ev = { data = copy, window = "w1", reply = function(_, value) settle(json.decode(Net.encode(value))) end }
			for _, hook in side.hooks do
				local value = hook(ev)
				if value ~= nil then return settle(value) end
			end
		end)
		return waiting
	end
	net.cx = { hosts = hosts }
	net.agents = {
		{ pane = MAC, state = "idle", omp_session = MAC_S, name = "MAC: Local", cwd = "/Users/me", omp_session_file = MAC_FILE },
		{ pane = NAS, state = "working", name = "NAS: Remote", cwd = "/srv", omp_session_file = Net.FILE },
	}
	Window.step(mac.api, net.cx, {}, false)
	function net.peers(m, host)
		local text = m.files[ROOT .. "/remote/peers/" .. (if m == nas then mac.files[ROOT .. "/remote/id"] or "none" else "dev@server") .. "~w1.json"]
		return if text ~= nil then json.decode(text) else nil
	end
	-- As if a wake began `s` seconds ago.
	function net.age(m, s)
		local path = ROOT .. "/remote/wake/" .. NAS_S
		m.files[path] = Net.encode({ at = os.time() - s })
	end
	function net.step(n, mails, ms)
		for _ = 1, n or 1 do
			net.clock += ms or 61000
			Window.step(mac.api, net.cx, net.agents, true, function() return mails ~= false end)
			local turns = 0
			while #net.queue > 0 do
				turns += 1
				assert(turns < 1000, "the exchange does not end")
				table.remove(net.queue, 1)()
			end
		end
	end
	return net, mac, nas
end
local function mails(net)
	local n = 0
	for _, sent in net.sent do if sent.data.op == "remote_mail" then n += 1 end end
	return n
end

do
	local net, mac, nas = world()
	local path = mac.send("dev@server", NAS_S)
	net.step(4, false)
	check("with the setting off nothing goes", mails(net) == 0 and mac.files[path] ~= nil and #nas.inbox(NAS_S) == 0)
	check("and no host learns the other's agents", net.peers(mac) == nil and net.peers(nas) == nil)
end

do
	local net, mac, nas = world()
	net.step(3)
	local here, there = net.peers(mac), net.peers(nas)
	check("each host learns the other's agents", #here.agents == 1 and here.agents[1].session == NAS_S and here.agents[1].title == "NAS: Remote" and here.host == "server"
		and #there.agents == 1 and there.agents[1].pane ~= here.agents[1].pane and there.agents[1].session == MAC_S and there.agents[1].title == "MAC: Local" and there.host == "mac")
	local path, id = mac.send("dev@server", NAS_S)
	net.step()
	local got = nas.inbox(NAS_S)
	check("a message reaches the other host's inbox", #got == 1 and got[1].id == id and got[1].body == "What is in the log?" and got[1].kind == "request")
	check("from a named host, for the omp that runs there", got[1].from_host == "mac" and got[1].pid == 42)
	check("its number is the one that the omps there can answer to, and no pane of a Tern", got[1].from_pane == there.agents[1].pane and got[1].from_pane >= Mail.FIRST and got[1].from_pane < 2 ^ 53)
	check("its sender hears so", mac.done(path) ~= nil and mac.done(path).ok == true and mac.files[path] == nil and mac.files[path .. ".sent"] == nil)
	local back = nas.send("mac", MAC_S, function(v) v.kind, v.expects_reply, v.reply_to, v.body = "reply", false, id, "Two errors" end)
	net.step()
	local answer = mac.inbox(MAC_S)
	check("the answer comes the other way", #answer == 1 and answer[1].reply_to == id and answer[1].from_host == "server" and answer[1].body == "Two errors")
	check("and its sender hears so too", nas.done(back) ~= nil and nas.done(back).ok == true)
	net.step(3)
	check("nothing comes twice", #nas.inbox(NAS_S) == 1 and #mac.inbox(MAC_S) == 1)
end

for _, lost in { "mac", "server" } do
	local net, mac, nas = world()
	net.step(3)
	local out, back = mac.send("dev@server", NAS_S), nas.send("mac", MAC_S)
	net.lose[lost] = true
	net.step()
	net.lose[lost] = true
	net.step(4)
	check("a lost answer of " .. lost .. " neither loses nor repeats a message", #nas.inbox(NAS_S) == 1 and #mac.inbox(MAC_S) == 1
		and mac.done(out).ok == true and nas.done(back).ok == true)
end

do
	local net, mac, nas = world()
	net.step(3)
	local paths = {}
	for i = 1, 11 do paths[i] = mac.send("dev@server", NAS_S, function(v) v.body = tostring(i) end) end
	net.step()
	local all = true
	for _, path in paths do all = all and mac.done(path) ~= nil and mac.done(path).ok end
	check("more messages than one exchange takes go in one round", all and #nas.inbox(NAS_S) == 11)
end

do
	local net, mac, nas = world()
	net.step(3)
	local path = mac.send("dev@server", NAS_S)
	-- The sender removes its file between the look and the claim.
	mac.claim = function() mac.files[path] = nil end
	net.step(2)
	check("a message taken back in time never goes", #nas.inbox(NAS_S) == 0 and mac.files[path .. ".sent"] == nil and mac.done(path) == nil)
	mac.claim = nil
	local old = mac.send("dev@server", NAS_S, nil, (os.time() - Mail.LOST_S - 5) * 1000)
	net.step(2)
	check("one whose sender is long gone neither", #nas.inbox(NAS_S) == 0 and mac.files[old] == nil)
end

do
	local net, mac, nas = world()
	net.step(3)
	local function refused(name, why, edit, before)
		if before then before() end
		local path = mac.send("dev@server", NAS_S, edit)
		net.step(2)
		local done = mac.done(path)
		check(name, done ~= nil and done.ok == false and string.find(done.reason, why, 1, true) ~= nil and #nas.inbox(NAS_S) == 0, if done then done.reason else "no word")
	end
	refused("a task is no message for another host", "no message", function(v) v.kind = "task" end)
	refused("nor is a session that names a path", "no message", function(v) v.to_session = "../../x" end)
	refused("nor one over the size", "no message", function(v) v.body = string.rep("x", Mail.BODY_BYTES + 1) end)
	refused("an omp without an inbox says so", "restart that omp", nil, function() nas.feed(NAS_S, NAS, Net.FILE, function(v) v.inbox = nil end) end)
	refused("an omp that ended gets nothing", "has ended", nil, function() nas.feed(NAS_S, NAS, Net.FILE); nas.live["42"] = nil end)
	refused("one whose message grows over the inbox's limit is told", "no message", function(v) v.body = string.rep("\1", Mail.BODY_BYTES) end, function() nas.live["42"] = true end)
	nas.live["42"] = nil
	-- It sleeps in the second window; the first one lists only its own panes.
	nas.panes = { [""] = { { pane = 9, hibernated = true, omp_session_file = MAC_FILE } }, w2 = { { pane = 4294967298, hibernated = true, omp_session_file = Net.FILE } } }
	refused("a hibernated one that Tern cannot wake says so", "could not wake it", nil)
	nas.wake = 0
	local path = mac.send("dev@server", NAS_S)
	net.step()
	check("a wake alone delivers nothing", mac.done(path) == nil and #nas.inbox(NAS_S) == 0 and table.concat(nas.ran[#nas.ran], " ") == "/bin/tern wake --window w2 4294967298", table.concat(nas.ran[#nas.ran], " "))
	local second = mac.send("dev@server", NAS_S)
	net.age(nas, Mail.WAKE_S + 5)
	local began = 0
	for _, argv in nas.ran do if argv[2] == "wake" then began += 1 end end
	net.step(2)
	local after = 0
	for _, argv in nas.ran do if argv[2] == "wake" then after += 1 end end
	check("an omp that does not start again: every message for it gets that answer, and no second wake begins", began == after
		and mac.done(path).reason == "Tern hibernated it, and its omp did not start again" and mac.done(second).reason == mac.done(path).reason)
	net.age(nas, 2 * Mail.WAKE_S + 5)
	nas.woken = function() nas.live["43"] = true; nas.feed(NAS_S, NAS, Net.FILE, function(v) v.pid = 43 end) end
	path = mac.send("dev@server", NAS_S)
	net.step(3)
	local got = nas.inbox(NAS_S)
	check("the omp that woke gets it", mac.done(path) ~= nil and mac.done(path).ok == true and #got >= 1 and got[1].pid == 43)
end

do
	-- The omp took the message and ended; the answer about it got lost.
	local net, mac, nas = world()
	net.step(3)
	local path, id = mac.send("dev@server", NAS_S)
	net.lose.server = true
	net.step()
	nas.live["42"] = nil
	net.step(2)
	check("a message that came stays delivered when its omp ends", mac.done(path) ~= nil and mac.done(path).ok == true)
	-- A window that comes back late with an answer from before the day of `seen`.
	for file in nas.files do if string.find(file, "/remote/seen/", 1, true) then nas.files[file] = nil end end
	nas.live["42"] = true
	local before = #nas.inbox(NAS_S)
	local out
	for _, hook in nas.hooks do
		hook({ window = "w1", reply = function(_, value) out = value end, data = { op = "remote_mail", v = 1, host = mac.files[ROOT .. "/remote/id"], name = "mac",
			deliver = { { id = id, from_session = MAC_S, to_session = NAS_S, from_title = "", kind = "message", expects_reply = false, body = "x", file = string.format("%015d-0000001-000001-%s.json", (os.time() - Mail.LATE_S - 5) * 1000, id) } } } })
	end
	while #net.queue > 0 do table.remove(net.queue, 1)() end
	check("a copy that comes too late is refused", out.done[1].ok == false and out.done[1].reason == "it came too late" and #nas.inbox(NAS_S) == before)
end

do
	local net, mac, nas = world()
	net.step(3)
	local path = mac.send("dev@server", NAS_S)
	nas.on = false
	net.step(3)
	check("a host whose own switch is off takes nothing", #nas.inbox(NAS_S) == 0 and mac.done(path) == nil)
	nas.on = true
	mac.on = false
	nas.send("mac", MAC_S)
	net.step(3)
	check("nor does this one, whatever a window brings", #mac.inbox(MAC_S) == 0)
end

do
	-- A host that answers for ever.
	local net, mac, nas = world()
	net.step(3)
	nas.hooks[#nas.hooks] = function() return { v = 1, done = { { file = "1-1-1-x.json", ok = true } }, deliver = {} } end
	local before = mails(net)
	net.step()
	check("a host that never comes to an end gets a bounded number of exchanges", mails(net) - before <= 4, tostring(mails(net) - before))
	local rows = {}
	for i = 1, 5000 do rows[i] = { file = "../../x", ok = true } end
	for _, hook in mac.hooks do
		hook({ window = "w1", reply = function() end, data = { op = "remote_mail", v = 1, host = "..", name = {}, peers = rows, done = rows, deliver = { 1, {}, "x" } } })
	end
	while #net.queue > 0 do table.remove(net.queue, 1)() end
	check("rubbish from a host raises nothing", true)
end

do
	local net, mac = world()
	net.step(3)
	local function shown(window, session)
		for _, hook in mac.hooks do
			hook({ window = window, reply = function() end, data = { op = "remote_mail", v = 1, host = "dev@server", name = "server", peers = { { session = session, title = window }, { session = session, title = window } } } })
		end
		while #net.queue > 0 do table.remove(net.queue, 1)() end
	end
	shown("w1", NAS_S); shown("w2", "other-session")
	local files = 0
	for file in mac.files do if string.find(file, "/remote/peers/dev@server~", 1, true) then files += 1 end end
	check("two windows on one host each keep their list", files == 2)
end

do
	local net, _, nas = world()
	net.panes = { NAS, MAC }
	net.step(4)
	local list = net.peers(nas)
	check("a pane number that two hosts list names no agent", list == nil or #list.agents == 0)
end

do
	local net, mac, nas = world()
	net.step(3)
	net.down = true
	net.step()
	net.down = false
	net.sent = {}
	nas.on = false
	local path = mac.send("dev@server", NAS_S)
	net.step(3)
	check("a reconnect waits for mail support before claiming a message", mails(net) == 0 and mac.files[path] ~= nil)
end

do
	for _, leg in { "local", 1 } do
		local peer, here, there = world()
		peer.step(3)
		local path = here.send("dev@server", NAS_S)
		local send, held = peer.cx.hosts.send, nil
		function peer.cx.hosts:send(to, data)
			local sent = send(self, to, data)
			if data.op ~= "remote_mail" or to ~= leg or held ~= nil then return sent end
			return { next = function(_, fn)
				sent:next(function(value, err, cx) held = function() fn(value, err, cx) end end)
			end }
		end
		peer.step()
		peer.down = true
		peer.step(1, true, 1000)
		peer.down = false
		peer.step(3, true, 1000)
		check("a pending mail exchange does not delay a rejoined host", held ~= nil and here.done(path) ~= nil and here.done(path).ok)
		local before = mails(peer)
		held()
		while #peer.queue > 0 do table.remove(peer.queue, 1)() end
		check("neither late mail reply starts another exchange", mails(peer) == before and #there.inbox(NAS_S) == 1)
	end
end

do
	local net, mac, nas = world()
	-- An older Simul there says nothing of messages in its answer.
	local hook = nas.hooks
	for i, fn in hook do
		hook[i] = function(ev)
			if ev.data.op == "remote_mail" then return nil end
			local reply = ev.reply
			ev.reply = function(self, value) value.mail = nil; reply(self, value) end
			local value = fn(ev)
			if type(value) == "table" then value.mail = nil end
			return value
		end
	end
	net.step(5)
	check("an older Simul there is not asked", mails(net) == 0)
	net.down = true
	mac.send("dev@server", NAS_S)
	net.step(3)
	check("nor is a host that is offline", mails(net) == 0)
end

check("two host names never share a folder", Mail.folder("a_b") ~= Mail.folder("a/b") and Mail.folder("a_2fb") ~= Mail.folder("a/b") and string.find(Mail.folder("../x"), "/", 1, true) == nil and Mail.folder(".") ~= "." and Mail.folder("..") ~= "..")
-- What stops half-way, and what other copies of a message then get -----------------------

do
	local net, mac, nas = world()
	net.step(3)
	local path = mac.send("dev@server", NAS_S)
	nas.stop = true
	net.step()
	check("a host half that stops before the inbox says nothing", mac.done(path) == nil and #nas.inbox(NAS_S) == 0)
	nas.stop = nil
	net.step()
	check("and the next copy ends it, once", mac.done(path) ~= nil and mac.done(path).ok == true and #nas.inbox(NAS_S) == 1)
end

do
	local net, mac, nas = world()
	net.step(3)
	local path, id = mac.send("dev@server", NAS_S)
	local held = mac.files[path]
	nas.live["42"] = nil
	net.step(2)
	check("a refused message says why", mac.done(path) ~= nil and mac.done(path).reason == "its omp has ended")
	-- The sender read the answer; its host half lost that and sends again.
	mac.files[path .. ".done"], mac.files[path .. ".sent"] = nil, held
	nas.live["42"] = true
	net.step(2)
	check("a copy after a refusal starts nothing, though the omp is back", #nas.inbox(NAS_S) == 0 and mac.done(path).ok == false and mac.done(path).reason == "its omp has ended", id)
	mac.files[path .. ".sent"] = held
	net.step(2)
	check("an answered message does not go again", mac.files[path .. ".sent"] == nil)
	-- The same id for another session is another message.
	local other = "00000000-0000-7000-8000-00000000000c"
	nas.feed(other, 11, "/home/dev/x_" .. other .. ".jsonl")
	mac.files[path] = string.gsub(held, (string.gsub(NAS_S, "%-", "%%-")), other)
	mac.files[path .. ".done"] = nil
	net.step(2)
	check("one id for two sessions is two messages", #nas.inbox(other) == 1)
end

do
	local net, mac, nas = world()
	net.step(3)
	local first, second = mac.send("dev@server", NAS_S), mac.send("dev@server", NAS_S)
	nas.posted = function() nas.on = false end
	net.step(2)
	check("the switch turned off between two messages stops the second", #nas.inbox(NAS_S) == 1 and mac.done(second) == nil, tostring(first))
end

do
	local net, mac, nas = world()
	net.step(3)
	nas.live["42"], nas.wake = nil, 0
	nas.panes = { [""] = { { pane = NAS, hibernated = true, omp_session_file = Net.FILE } } }
	mac.send("dev@server", NAS_S)
	nas.posted = function() nas.on = false end
	net.step()
	local woke = false
	for _, argv in nas.ran do woke = woke or argv[2] == "wake" end
	check("nor does the switch, turned off in time, let an omp wake", not woke)
end

do
	local net, mac, nas = world()
	net.step(3)
	nas.live["42"], nas.wake = nil, 0
	nas.panes = { [""] = {}, w2 = { { pane = NAS, hibernated = true, omp_session_file = Net.FILE } } }
	nas.deaf = "w2"
	local path = mac.send("dev@server", NAS_S)
	net.step(2)
	check("a window that gives no answer does not end a message: its omp can sleep there", mac.done(path) == nil)
	nas.deaf, nas.bare = nil, "w2"
	net.step(2)
	check("nor does an answer without a list of panes", mac.done(path) == nil)
	nas.bare = nil
	nas.deaf = nil
	net.step(2)
	local woke = false
	for _, argv in nas.ran do woke = woke or argv[2] == "wake" end
	check("and the next copy wakes it", woke)
end

do
	-- Two windows bring a message each for one hibernated omp.
	local function pair()
		local net, mac, nas = world()
		net.step(3)
		nas.live["42"], nas.wake, nas.held = nil, 0, {}
		nas.panes = { [""] = { { pane = NAS, hibernated = true, omp_session_file = Net.FILE } } }
		-- Awake at once for Tern; the omp's feed comes later.
		nas.woken = function() nas.panes = {} end
		local function pump() while #net.queue > 0 do table.remove(net.queue, 1)() end end
		local function bring(id)
			local got = {}
			for _, hook in nas.hooks do
				hook({ window = id, reply = function(_, value) got.done = value.done end, data = { op = "remote_mail", v = 1, host = mac.files[ROOT .. "/remote/id"], name = "mac",
					deliver = { { id = id, from_session = MAC_S, to_session = NAS_S, from_title = "", kind = "message", expects_reply = false, body = id, file = string.format("%015d-0000001-000001-%s.json", os.time() * 1000, id) } } } })
			end
			pump()
			return got
		end
		local function release() while #nas.held > 0 do table.remove(nas.held, 1)() end; pump() end
		local function wakes()
			local n = 0
			for _, argv in nas.ran do if argv[2] == "wake" then n += 1 end end
			return n
		end
		local function finish(name)
			nas.hold = nil
			release()
			nas.live["43"] = true
			nas.feed(NAS_S, NAS, Net.FILE, function(v) v.pid = 43 end)
			local a, b = bring("first"), bring("second")
			bring("first"); bring("second")
			local seen = {}
			for _, message in nas.inbox(NAS_S) do seen[message.id] = (seen[message.id] or 0) + 1 end
			check(name .. ": both messages arrive, once, after one wake", #a.done == 1 and a.done[1].ok == true and #b.done == 1 and b.done[1].ok == true
				and seen.first == 1 and seen.second == 1 and wakes() == 1, tostring(wakes()))
		end
		return nas, bring, release, finish
	end
	local function held(command) return function(argv) return argv[2] == command end end

	local nas, bring, _, finish = pair()
	nas.hold = held("wake")
	local first = bring("first")
	local second = bring("second")
	check("a message that comes while another window wakes the omp waits", first.done == nil and second.done ~= nil and #second.done == 0)
	finish("a wake that has not answered")

	nas, bring, _, finish = pair()
	nas.hold = held("inspect")
	second = bring("second")
	nas.hold = held("wake")
	first = bring("first")
	check("the wake began while the other look was under way", #nas.held == 2 and second.done == nil and first.done == nil)
	table.remove(nas.held, 1)()
	finish("a look that ends after the wake began")
	check("and that look refused nothing", second.done ~= nil and #second.done == 0)

	local release
	nas, bring, release, finish = pair()
	nas.hold = held("inspect")
	bring("first"); bring("second")
	-- Both looks saw the pane asleep.
	nas.woken = nil
	nas.hold = nil
	release()
	finish("two looks at one moment")

	-- The first wake fails late, after a peer replaced its expired claim.
	nas, bring, release = pair()
	local waking = ROOT .. "/remote/wake/" .. NAS_S
	local now = os.time()
	nas.api.json.encode = function(value)
		if type(value) == "table" and value.at ~= nil then value.at = now end
		return Net.encode(value)
	end
	nas.wake, nas.woken, nas.hold = 1, nil, held("wake")
	bring("first")
	nas.files[waking] = Net.encode({ at = now + 3600 })
	nas.wake, nas.hold = 0, nil
	bring("second")
	nas.panes = {}
	release()
	local third = bring("third")
	check("a late failure cannot clear another window's wake in the same second", #third.done == 0)

	nas, bring, release = pair()
	nas.live["42"], nas.hold = true, function(argv) return argv[3] == Mail.POST end
	nas.files[waking] = Net.encode({ at = now - Mail.WAKE_S })
	first = bring("first")
	nas.live["42"], nas.hold = nil, nil
	nas.files[waking] = Net.encode({ at = now })
	release()
	nas.panes = {}
	second = bring("second")
	check("a late delivery clears no later wake", first.done[1].ok and #second.done == 0)
end

do
	-- Only the installer knows where this host's Tern is.
	local net, mac, nas = world()
	net.step(3)
	nas.live["42"], nas.wake, nas.tern = nil, 0, nil
	nas.panes = { [""] = { { pane = NAS, hibernated = true, omp_session_file = Net.FILE } } }
	nas.files["/plugin/tern-cli"], nas.files["/custom bin/tern"], nas.files["/usr/bin/tern"] = "/custom bin/tern", "", ""
	local path = mac.send("dev@server", NAS_S)
	local function woke_with()
		for i = #nas.ran, 1, -1 do if nas.ran[i][2] == "wake" then return nas.ran[i][1] end end
		return nil
	end
	net.step()
	check("the tern that installed the package wakes an omp", mac.done(path) == nil and woke_with() == "/custom bin/tern", tostring(woke_with()))
	nas.tern = "/set/tern"
	net.age(nas, 2 * Mail.WAKE_S + 5)
	net.step()
	check("the one that is set in kv comes first", woke_with() == "/set/tern", tostring(woke_with()))
	nas.tern = nil
	nas.files["/custom bin/tern"] = nil
	net.age(nas, 2 * Mail.WAKE_S + 5)
	net.step()
	check("one that is gone gives way to the known places", woke_with() == "/usr/bin/tern", tostring(woke_with()))
end

do
	-- Four messages wait for a wake; a fifth one is for an omp that runs.
	local net, mac, nas = world()
	net.step(3)
	local other = "00000000-0000-7000-8000-00000000000c"
	nas.feed(other, 11, "/home/dev/x_" .. other .. ".jsonl", function(v) v.pid = 43 end)
	nas.live["42"], nas.live["43"], nas.wake = nil, true, 0
	nas.panes = { [""] = { { pane = NAS, hibernated = true, omp_session_file = Net.FILE } } }
	for _ = 1, 4 do mac.send("dev@server", NAS_S) end
	net.step()
	local path = mac.send("dev@server", other)
	net.step(2)
	check("messages that wait for a wake hold up no other", mac.done(path) ~= nil and mac.done(path).ok == true)
	-- And from there to here, one that waits does not keep the window busy.
	mac.live["42"] = nil
	mac.panes = { [""] = { { pane = MAC, hibernated = true, omp_session_file = MAC_FILE } } }
	mac.wake = 0
	nas.send("mac", MAC_S)
	net.step()
	local before = mails(net)
	net.step()
	check("nor keep the window busy", mails(net) - before <= 4, tostring(mails(net) - before))
end

do
	-- Both sides always have something new.
	local net, mac = world()
	net.step(3)
	for _ = 1, 60 do mac.send("dev@server", NAS_S) end
	local before = mails(net)
	net.step()
	check("a long queue takes a bounded number of exchanges a look", mails(net) - before == 2 * (Window.MAIL_MORE + 1), tostring(mails(net) - before))
end

do
	local net, mac = world()
	mac.first_id = "0123456789abcd" -- another host half was first
	net.step(3)
	check("two host halves give one name", net.sent[#net.sent].data.host == nil or mac.files[ROOT .. "/remote/id"] == "0123456789abcd")
	local used = true
	for _, sent in net.sent do if sent.side == "server" and sent.data.op == "remote_mail" then used = used and sent.data.host == "0123456789abcd" end end
	check("and the other host hears only that one", used)
end

T.done()
