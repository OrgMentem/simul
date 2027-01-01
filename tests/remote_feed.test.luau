--!nonstrict
-- Run with: luau tests/remote_feed.test.luau
-- The remote feed end to end in memory: the other host's service, the window's
-- relay and this host half's source (omp/FEED.md §10).
local Net = require("./helpers/remote_net")
local Service = require("../lib/remote_service")
local Remote = require("../lib/remote_feed")
local Window = require("../lib/remote_window")
local Feed = require("../lib/feed")
local T = require("./helpers/check")
local check = T.check

local S, PANE = Net.SESSION, Net.PANE
local agents = { { pane = PANE, state = "working", omp_session_file = Net.FILE }, { pane = 7, state = "working", omp_session_file = "/Users/me/2026_local.jsonl" } }

local function world()
	local net = Net.new()
	Service.install(net.there, function() return false end)
	local remote = Remote.new(net.here)
	Window.step(net.here, net.cx, {}, false) -- forgets the world before without sending on its behalf
	-- One window step and everything it leads to.
	local function step(ms, list)
		net.clock += ms or 60000
		Window.step(net.here, net.cx, list or agents)
		net.pump()
	end
	local function read(now)
		now = now or os.time()
		local rows = remote.panes(now)
		remote.poll(rows, now)
		if rows[PANE] == nil then return nil, nil, rows end
		local value, key = remote.read(rows[PANE], now)
		return value, key, rows
	end
	return net, remote, step, read
end
local function asked(net)
	local n, sessions = 0, nil
	for _, sent in net.sent do
		if sent.side == "there" and sent.data.op == "remote_feed" then n += 1; sessions = sent.data.sessions end
	end
	return n, sessions
end

do
	local net, _, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local value, key, rows = read()
	check("a remote pane gets its host's feed, with the prompt", value ~= nil and value.turn.prompt == "Read the logs on the server", tostring(key))
	check("only the remote pane is a source", rows[7] == nil)
	check("its files open nothing here", value ~= nil and value.session_file == "remote:" .. Net.FILE and rows[PANE].path == value.session_file)
	check("the other host's pane number is gone", value ~= nil and value.pane == nil)
	check("the window says the feed comes", Window.status(PANE).state == "ready" and Window.status(PANE).host == "server" and Window.status(7) == nil)
	step()
	local _, sessions = asked(net)
	check("the next request names the write this machine holds", sessions[S] == Service.cursor(Net.feed(os.time(), function(v) v.bound_at = value.bound_at end)), tostring(sessions[S]))
	local before = #net.sent
	step()
	local last = net.sent[#net.sent].data
	check("a write already held is not sent again", #net.sent > before and last.op == "remote_sync" and last.answer.sessions[S].feed == nil and last.answer.sessions[S].live == true)
	check("and stays the card's", read() ~= nil)
end

do
	-- One pass includes even the sessions that missed the previous answer.
	-- Every feed changes between rounds, so cursors alone cannot make room.
	for _, large in { false, true } do
		local net, remote, step = world()
		local count = if large then 5 else Service.SESSIONS + 1
		local list, panes = {}, {}
		local now = os.time()
		local form = if large then string.rep("x", Service.ASK_BYTES) else nil
		for i = 1, count do
			local id = string.format("00000000-0000-7000-8000-%012d", i)
			local file = "/x/1_" .. id .. ".jsonl"
			table.insert(panes, i + 100)
			table.insert(list, { pane = i + 100, state = "working", omp_session_file = file })
			if form then net.files["/home/dev/.omp/run/simul/" .. id .. ".ask"] = form end
		end
		local hosts = net.cx.hosts.list
		net.cx.hosts.list = function()
			local rows = hosts()
			rows[2].panes = panes
			return rows
		end
		step(1000, list)
		for seq = 1, 2 do
			for _, agent in list do
				net.put(Net.feed(now, function(v)
					v.session_file, v.session_id = agent.omp_session_file, Feed.session_id(agent.omp_session_file)
					v.seq, v.rev = seq, seq
					if form then v.ask_file = { call = "question", bytes = #form } end
				end))
			end
			step(1000, list)
			local _, sessions = asked(net)
			local n = 0
			for _ in sessions do n += 1 end
			check("the request fits the session limit", n <= Service.SESSIONS)
		end
		local rows = remote.panes()
		remote.poll(rows, now)
		local got = 0
		for _, pane in panes do
			local row = rows[pane]
			if row and remote.read(row, now) and Window.file(net.here, row.session, pane) then got += 1 end
		end
		check("no changing feed starves another at the " .. (if large then "byte" else "session") .. " limit", got == count, tostring(got))
	end
end

do
	-- A reload of this host half forgets the feeds. The window kept nothing of
	-- the request, so the whole feed comes again though nothing changed there.
	local net, _, step = world()
	net.put(Net.feed(os.time()))
	step(); step()
	net.hooks.here = {}
	local fresh = Remote.new(net.here)
	step(); step()
	local now = os.time()
	local rows = fresh.panes(now)
	fresh.poll(rows, now)
	check("a reloaded host half gets the whole feed again", rows[PANE] ~= nil and fresh.read(rows[PANE], now) ~= nil)
end

do
	-- Heartbeats: `seq` and `updated_at` move, `rev` does not.
	local net, _, step, read = world()
	local now = os.time()
	net.put(Net.feed(now - 80))
	step(); step()
	local value, key = read()
	check("a feed near its end still counts", value ~= nil)
	net.put(Net.feed(now - 80, function(v) v.seq, v.updated_at = 6, now end))
	step()
	local beat, same = read(now + 1)
	check("a heartbeat keeps a quiet agent fresh and changes no content", beat ~= nil and beat.updated_at >= now - 1 and same == key)
end

do
	local net, _, step, read = world()
	net.put(Net.feed(os.time()))
	net.process = function() return { status = 1, stdout = "", stderr = "" } end
	step(); step()
	check("a feed whose omp ended is not read", read() == nil)
	net, _, step, read = world()
	net.put(Net.feed(os.time()))
	net.process = function() return { status = -1, stdout = "", stderr = "", timed_out = true } end
	step(); step()
	check("a failed process look proves no life", read() == nil)
	net, _, step, read = world()
	net.put(Net.feed(os.time()))
	local process = net.process
	net.process = function() return { status = 1, stdout = "", stderr = "could not list processes" } end
	step(1000); step(1000)
	check("a process error is not a positive result", read() == nil)
	net.process = process
	step(1000)
	check("the service checks again rather than caching the error as an exit", read(os.time() + 1) ~= nil)
end

do
	-- Two windows check the same process before either has its answer.
	local net = world()
	net.put(Net.feed(os.time()))
	local checks = {}
	net.there.process.run = function(_, _, done) table.insert(checks, done) end
	local function ask()
		return net.hooks.there[1]({ data = { op = "remote_feed", v = 1, sessions = { [S] = "" } }, reply = function() end })
	end
	ask(); ask()
	checks[2]({ status = 1, stdout = "", stderr = "" })
	checks[1]({ status = 0, stdout = "42\n", stderr = "" })
	check("a late process check cannot revive an ended omp in the next snapshot", ask().sessions[S].live == false)
end

do
	local net, _, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	check("the host first reports a live writer", read() ~= nil)
	local service = net.hooks.there[1]
	net.hooks.there[1] = function(ev)
		local answer = service(ev)
		answer.sessions[S].live = false
		return answer
	end
	step(1000)
	check("a new negative process check supersedes the reader's cached positive one", read(os.time() + 1) == nil)
end

do
	-- The host's clock.
	for _, skew in { -5, 5, 29 } do
		local net, _, step, read = world()
		net.skew = skew
		local there = os.time() + skew
		net.put(Net.feed(there, function(v) v.turn.started_at = there - 61.5 end))
		step(); step()
		local value = read()
		check("a clock " .. skew .. " s off is corrected", value ~= nil and math.abs(value.updated_at - os.time()) <= 2 and Feed.fresh(value, os.time()))
		check("and so is its state's start (" .. skew .. ")", value ~= nil and math.abs(value.state_since - (os.time() - 5)) <= 2)
		local file = Window.file(net.here, S, PANE)
		local receipts = Feed.receipts(file, S, os.time(), PANE)
		check("and so is a receipt's time (" .. skew .. ")", receipts ~= nil and math.abs(receipts[1].at - (os.time() - 60)) <= 2)
		-- The host half rounded the same sample the other way.
		local by = receipts[1].at - receipts[1].key + 1
		local card = Window.facts(PANE, { omp_session = S, turn_started = value.turn.started_at, remote = { skew = by } })
		check("the fresh prompt and the remote card use the same clock (" .. skew .. ")", Window.turn_started(PANE, file, card) == card.turn_started
			and Window.turn_started(PANE, Window.file(net.here, S, PANE), card) == card.turn_started and file.turn.started_at == there - 61.5)
		check("a local prompt needs no clock correction (" .. skew .. ")", Window.turn_started(7, file, nil) == there - 61.5)
	end
	local net, _, step, read = world()
	net.skew = 45
	net.put(Net.feed(os.time() + 45))
	step(); step()
	check("a clock further off is refused, and the card says so", read() == nil and Window.status(PANE).state == "clock")
	check("the window does not accept receipts from that clock either", Window.file(net.here, S, PANE) == nil)
end

do
	for _, skew in { -29, 29 } do
		local net, remote, step, read = world()
		net.skew = skew
		local now = os.time()
		local there = now + skew
		net.put(Net.feed(there, function(v)
			v.cache = { at = there - 125.5, ttl_measured = 300 }
			v.written_at = there - 20.25
			v.idle_compaction = { enabled = true, threshold = 1000, timeout_s = 60, changed_at = there - 10 }
			v.run.ended_at = there - 40
		end))
		step(); step()
		local value, _, rows = read(now)
		local by = remote.skew(rows[PANE])
		local first = Feed.obs(value)
		local again = read(now + 1)
		check("the cache expires on this machine's clock (" .. skew .. ")", first.at + first.ttl == there + by + 174.5)
		check("the last write uses this clock too (" .. skew .. ")", value.written_at == there + by - 20.25)
		check("a second read never shifts either time twice (" .. skew .. ")", again.cache.at == first.at and again.written_at == value.written_at)
		check("the stored run and its receipt use the same clock (" .. skew .. ")",
			value.run.started_at == there + by - 60 and again.run.ended_at == there + by - 40)
		local idle = require("../lib/idle")
		local timer = idle.at(again.idle_compaction, { last = first.at, ttl = first.ttl, source = "measured" },
			{ since = there + by - 40, program = "omp", state = "idle", tokens = 2000 })
		check("a remote settings change restarts the compaction timer on this clock (" .. skew .. ")", timer == there + by + 50)
	end
end

do
	-- Another agent's prompt there: its pane numbers mean other panes here.
	local net, _, step, read = world()
	net.put(Net.feed(os.time(), function(v)
		v.turn.start_env = { id = "aaaaaaaaaaaaaaaa", from_pane = 7, from_title = "LEAD: plan", expects_reply = true }
		v.turn.hands = { { to = 7, at = os.time(), id = "bbbbbbbbbbbbbbbb", expects_reply = false } }
		v.lineage = { parent_session = "x", parent_pane = 7, reports_to = "parent", at = 1 }
	end))
	step(); step()
	local value = read()
	check("no pane number of the other host gets through", value ~= nil and value.turn.start_env == nil and #value.turn.hands == 0 and value.lineage == nil)
	check("the sender's name does", value ~= nil and value.turn.prompt_from == "LEAD: plan")
end

do
	-- A `/collab` guest's prompt there: the name is a person's, not a pane's.
	local net, _, step, read = world()
	net.put(Net.feed(os.time(), function(v) v.turn.guest = "Ada" end))
	step(); step()
	local value = read()
	check("a guest's prompt keeps the guest's name", value ~= nil and value.turn.guest == "Ada" and value.turn.prompt ~= nil)
end

do
	local net, _, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	net.down = true
	step(1000)
	check("a host that dropped shows as offline and is not asked", Window.status(PANE).state == "offline")
	local n = asked(net)
	step()
	check("no request goes to it", asked(net) == n)
	check("the last feed stays until it is too old", read() ~= nil and read(os.time() + 100) == nil)
	net.down = false
	step(1000); step(1000)
	check("it is asked again when it returns", asked(net) > n and Window.status(PANE).state == "ready")
end

do
	-- Hold either callback of a round that saw no feed until a new connection
	-- has already delivered the feed and the host half has acknowledged it.
	for _, local_reply in { false, true } do
		local net, _, step, read = world()
		step(1000)
		net.clock += 1000
		Window.step(net.here, net.cx, agents)
		table.remove(net.queue, 1)() -- the old service finds no feed
		if local_reply then
			table.remove(net.queue, 1)() -- the window hands that answer over
			table.remove(net.queue, 1)() -- the local host requests a full feed
		end
		local late = table.remove(net.queue, 1)
		net.down = true
		step(1000)
		net.down = false
		local feed = Net.feed(os.time())
		net.put(feed)
		step(1000); step(1000)
		late()
		net.pump()
		check("an old reply cannot clear new receipts", Window.status(PANE).state == "ready"
			and Feed.receipts(Window.file(net.here, S, PANE), S, os.time(), PANE) ~= nil and read() ~= nil)
		step(1000)
		local _, sessions = asked(net)
		check("an old handoff cannot replace the new cursor", sessions[S] == Service.cursor(feed))
	end
end

do
	-- The host disappears altogether. Its former pane is immediately
	-- available to a different host, even with the same session and path.
	local net, _, step, read = world()
	net.put(Net.feed(os.time()))
	step(1000); step(1000)
	local list = net.cx.hosts.list
	local address = nil
	net.cx.hosts.list = function()
		local rows = list()
		if address == nil then rows[2] = nil else rows[2].address = address end
		return rows
	end
	step(1000)
	local _, _, rows = read()
	check("a detached host releases its last pane", rows[PANE] == nil)
	address = "other@server"
	net.put(Net.feed(os.time(), function(v) v.model = "other/model" end))
	step(1000); step(1000)
	local value, _, current = read()
	check("the new host owns the reused pane without a window expiry", current[PANE] ~= nil and current[PANE].host == address
		and value ~= nil and value.model == "other/model")
end

do
	-- What belongs to that host's omp, not to this machine.
	local net, _, step, read = world()
	net.put(Net.feed(os.time(), function(v)
		v.roles, v.role_overrides = { default = "a/one", slow = "a/two" }, { slow = "a/three" }
		v.cycle, v.commands, v.models = { "slow" }, { { name = "deploy", source = "x" } }, { a = 1 }
	end))
	step(); step()
	local value = read()
	check("its roles go with the agent only", value ~= nil and value.roles == nil and value.role_overrides.default == "a/one" and value.role_overrides.slow == "a/three")
	check("its cycle, commands and prices stay there", value ~= nil and value.cycle == nil and value.commands == nil and value.models == nil)
	check("the feed says whose it is", value ~= nil and value.remote == true)
end

do
	-- A slow window hands over an older write after a newer one.
	local net, remote, step, read = world()
	local now = os.time()
	net.put(Net.feed(now))
	step(); step()
	local function answer(seq, at)
		local feed = Net.feed(now, function(v) v.seq, v.rev = seq, seq end)
		return { v = 1, now = at, sessions = { [S] = { cursor = Service.cursor(feed), feed = Net.encode(feed), live = true } } }
	end
	local panes = { [tostring(PANE)] = Net.FILE }
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server", panes = panes, answer = answer(7, now) } })
	local _, newer = read(now + 1)
	local out = remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server", panes = panes, answer = answer(6, now - 4) } })
	local value, key = read(now + 2)
	check("a late older write changes nothing", value ~= nil and key == newer and value.seq == 7 and string.match(out.sessions[S], ":7$") ~= nil)
end

do
	-- Two panes there run one session: the newer omp ends, the older writes on.
	local net, _, step, read = world()
	local now = os.time()
	local function put(pid, bound, at, text)
		net.put(Net.feed(at, function(v) v.pid, v.bound_at, v.turn.prompt = pid, bound, text end))
	end
	local function prompt(at)
		read(at)
		local value = read(at + 1)
		return if value ~= nil then value.turn.prompt else nil
	end
	net.process = function(argv) return { status = 0, stdout = argv[3], stderr = "" } end
	put(43, now - 50, now, "newer")
	step(3000); step(3000)
	check("the newer of two omps on one session counts", prompt(now) == "newer")
	put(42, now - 100, now + 30, "older")
	step(30000); step(3000)
	check("the older one does not while the newer may write", prompt(now + 30) == "newer")
	put(42, now - 100, now + 95, "older")
	step(62000); step(3000)
	check("and does once the newer one is silent", prompt(now + 95) == "older")
end

do
	-- A window that opens or reloads while the host half holds the newest write.
	local net, _, step = world()
	net.put(Net.feed(os.time()))
	step(); step()
	check("the window has the receipts", Feed.receipts(Window.file(net.here, S, PANE), S, os.time(), PANE) ~= nil)
	step(nil, {}) -- forgets its feeds, as a reload does
	check("and none after a reload", Window.file(net.here, S, PANE) == nil or not pcall(Window.file, net.here, S, PANE))
	step(); step()
	check("it asks for that write itself", Feed.receipts(Window.file(net.here, S, PANE), S, os.time(), PANE) ~= nil)
end

do
	-- The clocks' difference rounds the other way after a window reload: a
	-- receipt still has the name a send claimed it by.
	local net, _, step = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local before = Feed.receipts(Window.file(net.here, S, PANE), S, os.time(), PANE)[1]
	step(nil, {})
	net.skew = -1
	step(); step()
	local after = Feed.receipts(Window.file(net.here, S, PANE), S, os.time(), PANE)[1]
	check("a receipt keeps its name when the clocks' difference moves", after.at ~= before.at and after.key == before.key and after.key ~= nil)
end

do
	-- Two windows, each with another session of one host: a write goes over once.
	local net, remote, step = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local other = "ffffffff-0000-7000-8000-00000000000b"
	net.put(Net.feed(os.time(), function(v) v.session_id, v.session_file = other, "/x/1_" .. other .. ".jsonl" end))
	local cursor = Service.cursor(Net.feed(os.time(), function(v) v.session_id = other end))
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server", panes = { ["99"] = "/x/1_" .. other .. ".jsonl" },
		answer = { v = 1, now = os.time(), sessions = { [other] = { cursor = cursor, feed = net.files["/home/dev/.omp/run/simul/" .. other .. ".json"], live = true } } } } })
	for _ = 1, 3 do step() end
	local feeds = 0
	net.sent = {}
	for _ = 1, 5 do step() end
	for _, sent in net.sent do
		local answer = if sent.data.op == "remote_sync" then sent.data.answer else nil
		if answer ~= nil and answer.sessions[other] ~= nil and answer.sessions[other].feed ~= nil then feeds += 1 end
	end
	check("a window does not fetch the feeds of another window's panes", feeds == 0, tostring(feeds))
end

do
	-- "No feed yet", asked before the first write and handed over after it.
	local net, remote, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local panes = { [tostring(PANE)] = Net.FILE }
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server", panes = panes,
		answer = { v = 1, now = os.time(), sessions = { [S] = { gone = true, cursor = "" } } } } })
	check("a late `gone` removes no newer feed", read() ~= nil)
	net.files = {}
	step(); step()
	check("one about the held feed does", read(os.time() + 1) == nil)
end

do
	-- A service without snapshot numbers still has whole seconds and the
	-- cursor of the write the window asked about.
	local _, remote, _, read = world()
	local now = os.time()
	local feed = Net.feed(now)
	local cursor = Service.cursor(feed)
	local row = { cursor = cursor, feed = Net.encode(feed), live = true }
	local function hand(at, answer)
		return remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = Net.FILE },
			answer = { v = 1, now = at, sessions = { [S] = answer } } } })
	end
	hand(now - 2, row)
	hand(now - 1, { cursor = cursor, gone = true })
	check("a legacy removal still defeats an older answer", hand(now - 2, row).sessions[S] == "")
	check("a legacy service can supply the feed again", hand(now, row).sessions[S] == cursor and read(now) ~= nil)
end

do
	-- The old service's first reply waits in another window. Its wall
	-- clock ran ahead, and the new process starts its own timer at zero.
	local old = Net.new()
	old.clock = 60000
	Service.install(old.there, function() return false end)
	local gone = old.hooks.there[1]({ data = { op = "remote_feed", v = 1, sessions = { [S] = "" } } })
	gone.snapshot += 20000
	gone.sessions[S].cursor = ""
	local net, remote, step, read = world()
	local now = os.time()
	local feed = Net.feed(now)
	net.put(feed)
	step(1000); step(1000)
	local function hand(answer)
		return remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server",
			panes = { [tostring(PANE)] = Net.FILE }, answer = answer } }).sessions[S]
	end
	check("an unseen earlier service cannot remove the current feed", hand(gone) == Service.cursor(feed) and read(now) ~= nil)
	local newer = Net.feed(now, function(v) v.seq = 6 end)
	net.put(newer)
	step(1000)
	check("the current service still supplies changes immediately", hand(nil) == Service.cursor(newer))
	net.clock += Remote.LATE_MS
	check("a reboot can reset the service clock after the relay deadline", hand(gone) == "")
end

do
	-- The host's clock ran 20 s ahead, was corrected, and its service started
	-- again while the window stayed open. Older packages send no `service`,
	-- and the oldest no `snapshot`.
	for _, package in { "current", "no service", "no snapshot" } do
		local net, remote, step = world()
		local function start(ahead)
			net.hooks.there = {}
			Service.install(net.there, function() return false end)
			net.skew = ahead
			local real = net.hooks.there[1]
			local function edit(out)
				if type(out) == "table" and out.snapshot ~= nil then
					out.snapshot += ahead * 1000
					if package ~= "current" then out.service = nil end
					if package == "no snapshot" then out.snapshot = nil end
				end
				return out
			end
			net.hooks.there[1] = function(ev)
				return edit(real({ data = ev.data, window = ev.window, reply = function(_, value) ev:reply(edit(value)) end }))
			end
		end
		local function hand(answer)
			return remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server",
				panes = { [tostring(PANE)] = Net.FILE }, answer = answer } }).sessions[S]
		end
		start(20)
		local feed = Net.feed(os.time() + 20)
		net.put(feed)
		step(1000); step(1000)
		check("the feed comes before the restart (" .. package .. ")", hand(nil) == Service.cursor(feed))
		local late = nil
		for _, sent in net.sent do
			local answer = sent.data.answer
			if sent.data.op == "remote_sync" and answer ~= nil and answer.sessions[S].feed ~= nil then late = answer end
		end
		start(0)
		net.files = {}
		step(1000)
		check("a removal counts after the clock went back (" .. package .. ")", hand(nil) == "")
		if package == "current" then
			check("a late answer from before the restart does not", late ~= nil and hand(late) == "")
		end
		local fresh = Net.feed(os.time(), function(v) v.seq = 6 end)
		net.put(fresh)
		step(); step()
		check("and so does a new feed (" .. package .. ")", hand(nil) == Service.cursor(fresh))
	end
end

do
	-- An older package's feed that was gone comes back after its clock went
	-- back: at first that looks the same as a late answer.
	local net, remote = world()
	local now = os.time()
	local feed = Net.feed(now)
	local cursor = Service.cursor(feed)
	local function hand(at, answer)
		return remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = Net.FILE },
			answer = { v = 1, now = at, snapshot = at * 1000, sessions = { [S] = answer } } } }).sessions[S]
	end
	local row = { cursor = cursor, feed = Net.encode(feed), live = true }
	hand(now, row)
	hand(now + 1, { cursor = cursor, gone = true })
	net.clock += Remote.LATE_MS - 1
	check("an answer that can still be a late one is not taken", hand(now - 20, row) == "")
	net.clock += 1
	check("one that cannot be late is", hand(now - 20, row) == cursor)
	local newer = Net.feed(now, function(v) v.seq = 6 end)
	check("a newer write needs no wait", hand(now - 40, { cursor = Service.cursor(newer), feed = Net.encode(newer), live = true }) == Service.cursor(newer))
end

do
	-- The first window waits for ps. Another window sees the file disappear
	-- meanwhile. Both replies can carry the same whole-second clock sample.
	for _, removal_first in { false, true } do
		local net, remote, step, read = world()
		local now = os.time()
		local feed = Net.feed(now)
		net.put(feed)
		step(1000)
		net.clock += 1000
		Window.step(net.here, net.cx, agents)
		table.remove(net.queue, 1)() -- snapshot taken, ps still queued
		net.files = {}
		local gone = net.hooks.there[1]({ data = { op = "remote_feed", v = 1, sessions = { [S] = "" } } })
		gone.sessions[S].cursor = ""
		local function hand(answer)
			return remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server",
				panes = { [tostring(PANE)] = Net.FILE }, answer = answer } })
		end
		table.remove(net.queue, 1)() -- ps answers
		table.remove(net.queue, 1)() -- window forwards the delayed snapshot
		gone.now = net.sent[#net.sent].data.answer.now
		if removal_first then hand(gone) end
		net.pump()
		if not removal_first then
			check("the first snapshot has a live feed", read(now) ~= nil)
			hand(gone)
		end
		check("a removal outlasts a delayed snapshot in either order", read(now) == nil and hand(nil).sessions[S] == "")
		-- The same file can return. Even a delayed removal matching its cursor
		-- must not remove the newer observation.
		net.put(feed)
		step(1000); step(1000) -- the first window may still hold the old cursor
		gone.sessions[S].cursor = Service.cursor(feed)
		hand(gone)
		check("a newer observation of the same write survives a late removal", read(now + 1) ~= nil)
	end
end

do
	-- A host that answers for a session nobody asked it about.
	local net, remote, step = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local mine = "aaaaaaaa-0000-7000-8000-00000000000b"
	local forged = Net.feed(os.time(), function(v) v.session_id, v.session_file = mine, "/x/1_" .. mine .. ".jsonl" end)
	local real = net.hooks.there[1]
	net.hooks.there[1] = function(ev)
		local out = real(ev)
		if type(out) == "table" and out.sessions ~= nil then out.sessions[mine] = { cursor = Service.cursor(forged), feed = Net.encode(forged), live = true } end
		return out
	end
	step(); step()
	local passed = false
	for _, sent in net.sent do
		if sent.data.op == "remote_sync" and sent.data.answer ~= nil and sent.data.answer.sessions[mine] ~= nil then passed = true end
	end
	check("the window hands over only what it asked for", not passed)
	local asked_disk = pcall(Window.file, net.here, mine, 7)
	check("a local pane's receipts come from this machine", not asked_disk or Window.file(net.here, mine, 7) == nil)
end

do
	-- Clocks: a slow answer is no change of the host's clock.
	local Clock = require("../lib/remote_clock")
	local clock = Clock.new()
	for _, sample in { 5, 6, 5, 6 } do Clock.note(clock, sample) end
	check("rounding does not move the difference", clock.value == 5)
	for _, sample in { 9, 5, 9, 9, 10, 9 } do Clock.note(clock, sample) end
	check("a few slow answers do not either", clock.value == 5)
	Clock.note(clock, 9)
	check("answers that agree do", clock.value == 9)
	Clock.note(clock, 5)
	check("and a smaller difference counts at once", clock.value == 5)
	for _, sign in { -1, 1 } do
		local edge = Clock.new()
		Clock.note(edge, sign * 31)
		for _, target in { sign * 30, sign * 31 } do
			local before = edge.value
			Clock.note(edge, target)
			Clock.note(edge, before)
			for _ = 1, Clock.AGREE - 1 do Clock.note(edge, target) end
			check("clock rounding alone does not cross the limit", edge.value == before)
			Clock.note(edge, target)
			check("a confirmed clock change crosses the limit to " .. target, edge.value == target)
		end
	end
end

do
	local net, _, step = world()
	net.missing = true
	step(); step()
	check("a host without Simul says so", Window.status(PANE).state == "missing")
	net.missing = false
	step(); step(); step()
	check("a host without the session's feed says so", Window.status(PANE).state == "nofeed")
	net.lose = true
	for _ = 1, 8 do step() end
	check("a host that stops answering says so", Window.status(PANE).state == "silent")
	net.lose = false
	net.put(Net.feed(os.time()))
	step(); step(); step()
	check("and recovers", Window.status(PANE).state == "ready")
end

do
	-- The transcript, for what the feed cuts.
	local net, remote, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local _, _, rows = read()
	local got = nil
	net.transcript = "@@ 10 1:2 10 1 0\n{}\n"
	remote.run(rows[PANE], { path = rows[PANE].path, offset = -1, id = nil, size = 0 }, function(result) got = result end)
	step(); step()
	check("a transcript read runs on the other host", got ~= nil and got.status == 0 and got.stdout == net.transcript)
	local argv = net.processes[#net.processes]
	for _, one in net.processes do if one[1] == "/bin/sh" then argv = one end end
	check("on the file its feed names", argv[5] == Net.FILE)
	got = nil
	remote.run(rows[PANE], { path = rows[PANE].path, offset = 10, id = "1:2", size = 10 }, function(result) got = result end)
	local first, second = nil, nil
	first = remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = Net.FILE } } }).read.token
	second = Remote.new(net.here)
	second.message({ window = "main", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = Net.FILE } } })
	net.clock += 1
	check("a read's number is not used again after a reload", string.match(first, "^%d+%.%d+%.%d+$") ~= nil)
	remote.message({ window = "main", data = { op = "remote_read_done", host = "dev@server", token = first, result = { status = 0, stdout = string.rep("x", Service.READ_BYTES + 1) } } })
	check("an answer over the reader's size is a failed read", got ~= nil and got.status ~= 0 and got.stdout == "")
	got = nil
	remote.run(rows[PANE], { path = rows[PANE].path, offset = 10, id = "1:2", size = 10 }, function(result) got = result end)
	check("a second read waits its turn", not pcall(remote.run, rows[PANE], { path = "", offset = 0, size = 0 }, function() end))
	net.clock += Remote.READ_MS
	read()
	check("a read no host answers fails", got ~= nil and got.timed_out == true)
end

do
	-- What another machine may ask of this host.
	local net = Net.new()
	Service.install(net.there, function() return false end)
	local function ask(data)
		local out = nil
		net.cx.hosts:send(1, data):next(function(value) out = value end)
		net.pump()
		return out
	end
	net.files["/etc/passwd.json"] = "{}"
	local out = ask({ op = "remote_feed", v = 1, sessions = { ["../../../../etc/passwd"] = "", ["/etc/passwd"] = "", [".."] = "" } })
	check("only a session's id names a file", next(out.sessions) == nil and #net.processes == 0)
	net.put(Net.feed(os.time(), function(v) v.session_file = "/etc/passwd" end))
	out = ask({ op = "remote_read", v = 1, session = S, offset = -1 })
	check("a feed that names another file reads nothing", out.status == 1 and #net.processes == 0)
	net.put(Net.feed(os.time(), function(v) v.session_file = "/home/dev/../other/x_" .. S .. ".jsonl" end))
	out = ask({ op = "remote_read", v = 1, session = S, offset = -1 })
	check("nor one with a way up", out.status == 1 and #net.processes == 0)
	net.put(Net.feed(os.time()))
	out = ask({ op = "remote_read", v = 1, session = S, offset = 0, id = "1:2; rm" })
	check("nor a request with more than numbers", out.status == 1 and #net.processes == 0)
	check("another version is refused by name", ask({ op = "remote_feed", v = 2 }).error == "version")
end

do
	-- Two windows, and a pane number that means two agents.
	local net, remote, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local other = "/home/dev/x_ffffffff-0000-7000-8000-00000000000b.jsonl"
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = Net.FILE } } })
	check("two windows on one session agree", read() ~= nil)
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@else", panes = { [tostring(PANE)] = other } } })
	local _, _, rows = read()
	check("a pane number two hosts use names no agent", rows[PANE] == nil)
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@else", panes = {} } })
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server", panes = {} } })
	-- Feed's reader looks at a process that came back once a minute.
	check("and names one again when the other is gone", read(os.time() + 61) ~= nil)
	net.clock += Remote.WINDOW_S * 1000 + 1
	check("a window that went keeps no pane", next(remote.panes()) == nil)
end

do
	-- `/new` there: an empty list says that the session continues none.
	local net, _, step, read = world()
	net.put(Net.feed(os.time(), function(v) v.forked_from = {} end))
	step(); step()
	local value = read()
	check("the sessions a remote one continues stay known", value ~= nil and type(value.forked_from) == "table" and #value.forked_from == 0)
end

do
	-- One pane number on this machine and on the other host.
	local net, _, step = world()
	net.put(Net.feed(os.time()))
	local list = net.cx.hosts.list
	net.cx.hosts.list = function()
		local rows = list()
		table.insert(rows[1].panes, PANE)
		return rows
	end
	step(); step()
	check("a pane this machine lists is no remote one", Window.status(PANE) == nil and (asked(net)) == 0)
	net.cx.hosts.list = function()
		local rows = list()
		table.insert(rows, { id = 2, name = "second", kind = "remote", address = "dev@second", state = "connected", panes = { PANE } })
		return rows
	end
	step(); step()
	check("nor one that two hosts list", Window.status(PANE) == nil)
	check("the fallback does not pick the last host for an ambiguous pane", Window.where(net.cx, PANE) == nil)
	net.here.fs.read = function() return Net.encode(Net.feed(os.time())) end
	check("a local copy never supplies receipts for an ambiguous remote pane",
		Window.file(net.here, S, PANE) == nil and Window.file(net.here, S, 7).session_id == S)
end

do
	-- Two hosts with the same display name run copies of one session.
	local net, remote, step = world()
	local two = Net.new()
	Service.install(two.there, function() return false end)
	local first, second = net.cx.hosts, two.cx.hosts
	two.queue, two.cx = net.queue, net.cx
	local list, send = first.list, first.send
	first.list = function()
		local rows = list()
		table.insert(rows, { id = 2, name = "server", kind = "remote", address = "dev@second", state = "connected", panes = { 55 } })
		return rows
	end
	first.send = function(self, host, data, opts) return if host == 2 then second:send(1, data, opts) else send(self, host, data, opts) end
	net.put(Net.feed(os.time(), function(v) v.model = "a/one" end))
	two.put(Net.feed(os.time(), function(v) v.model, v.seq = "b/two", 9 end))
	local both = { agents[1], { pane = 55, state = "working", omp_session_file = Net.FILE } }
	local good = true
	for _ = 1, 6 do
		step(nil, both)
		local a, b = Window.file(net.here, S, PANE), Window.file(net.here, S, 55)
		if a ~= nil and a.model ~= "a/one" or b ~= nil and b.model ~= "b/two" then good = false end
	end
	check("each pane reads the feed of its own host", good and Window.file(net.here, S, PANE) ~= nil and Window.file(net.here, S, 55) ~= nil)
	local rows, now = remote.panes(), os.time()
	remote.poll(rows, now)
	check("the host half also keeps the two copies apart", remote.read(rows[PANE], now).model == "a/one" and remote.read(rows[55], now).model == "b/two")
end

do
	-- The turn's times, for the window.
	local net, _, step = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local facts = { omp_session = S, turn_at = 100.5, turn_started = 90, remote = { skew = -5 } }
	local moved = Window.facts(PANE, facts)
	check("the window compares a turn in this machine's time", moved.turn_at == 95.5 and moved.turn_started == 85 and facts.turn_at == 100.5)
	check("and moves each facts once", Window.facts(PANE, facts) == moved)
	for _, skew in { -20, 20 } do
		local original = { omp_session = S, step = { since = 110 }, remote = { skew = skew } }
		local card = Window.facts(PANE, original)
		check("the step's age uses the window clock without changing the stored step (" .. skew .. ")",
			card.step.since == 110 + skew and original.step.since == 110)
	end
	check("facts of another session are not the pane's", Window.facts(PANE, { omp_session = "x", remote = { skew = 0 } }) == nil and Window.facts(7, facts) == nil)
	check("a local copy with the same session and pane supplies no remote facts", Window.facts(PANE, { omp_session = S, turn_started = 90 }) == nil)
end

do
	-- The host's look at its processes comes after the feed.
	local net, _, step, read = world()
	local real = net.process
	net.process = function() return { status = -1, stdout = "", stderr = "", timed_out = true } end
	net.put(Net.feed(os.time()))
	step(); step()
	check("a feed with no look at its omp yet waits", read() == nil)
	net.process = real
	step()
	read(os.time() + 1)
	check("and counts as soon as that comes", read(os.time() + 2) ~= nil)
	net.process = function() return { status = -1, stdout = "", stderr = "", timed_out = true } end
	net.put(Net.feed(os.time(), function(v) v.seq, v.rev = 6, 6 end))
	step()
	check("the last look at the same omp stands meanwhile", read(os.time() + 3) ~= nil)
end

do
	-- Who takes a transcript read, and when.
	local net, remote, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local _, _, rows = read()
	local results = {}
	local function want() remote.run(rows[PANE], { path = rows[PANE].path, offset = -1, size = 0 }, function(result) table.insert(results, result) end) end
	local function reads()
		local n = 0
		for _, sent in net.sent do if sent.data.op == "remote_read" then n += 1 end end
		return n
	end
	local panes = { [tostring(PANE)] = Net.FILE }
	local function sync(window, up) return remote.message({ window = window, data = { op = "remote_sync", host = "dev@server", panes = panes, up = up } }) end
	want()
	step()
	check("the round that learns of a read sends it", reads() == 1 and #results == 1)
	want()
	check("a window that does not reach the host gets no read", sync("away", false).read == nil)
	local taken = sync("2").read
	check("one window takes it", taken ~= nil and sync("3").read == nil and sync("2").read ~= nil)
	remote.message({ window = "3", data = { op = "remote_read_done", host = "dev@server", token = taken.token,
		result = { status = 0, stdout = "an old read" } } })
	check("a callback from a different window cannot finish this read", #results == 1)
	net.clock += Remote.READ_MS - 1
	read()
	check("its time runs from there", #results == 1)
	sync("2", false)
	check("it fails when that window loses the host", #results == 2 and results[2].timed_out == true)
end

do
	local net, remote, step, read = world()
	net.put(Net.feed(os.time()))
	step(1000); step(1000)
	local _, _, rows = read()
	local got, held = nil, nil
	local send = net.cx.hosts.send
	function net.cx.hosts:send(to, data, opts)
		local sent = send(self, to, data, opts)
		if data.op ~= "remote_read" or held ~= nil then return sent end
		return { next = function(_, fn)
			sent:next(function(value, err, cx) held = function() fn(value, err, cx) end end)
		end }
	end
	net.transcript = "before"
	remote.run(rows[PANE], { path = rows[PANE].path, offset = -1, size = 0 }, function(result) got = result end)
	step(1000)
	-- Tern changes slots between steps. The local request still has the
	-- same token, so only the most recent fetch may complete it.
	local list = net.cx.hosts.list
	net.cx.hosts.list = function()
		local current = list()
		current[2].id = 2
		return current
	end
	net.transcript = "after"
	net.clock += 1000
	Window.step(net.here, net.cx, agents)
	table.remove(net.queue, 1)() -- local half assigns the read again
	table.remove(net.queue, 1)() -- new fetch starts
	held()
	net.pump()
	check("a late reply cannot win a transcript read after reconnect", got ~= nil and got.stdout == "after")
end

do
	-- A closed window's last word against an open one's newer.
	local net, remote, step, read = world()
	net.put(Net.feed(os.time()))
	step(); step()
	local other = "/home/dev/x_ffffffff-0000-7000-8000-00000000000b.jsonl"
	net.clock += 1000
	remote.message({ window = "2", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = other } } })
	local _, _, rows = read()
	check("of two windows on one host the newer word counts", rows[PANE] ~= nil and rows[PANE].path == "remote:" .. other)
	net.clock += 1000
	remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server", panes = { [tostring(PANE)] = Net.FILE } } })
	_, _, rows = read()
	check("whichever of them it comes from", rows[PANE] ~= nil and rows[PANE].path == "remote:" .. Net.FILE)
end

do
	-- A Tern that must hold no request open, and a host that never answers.
	local net = world()
	net.put(Net.feed(os.time()))
	for _ = 1, 3 do
		net.clock += 5000
		Window.step(net.here, net.cx, agents, false)
		net.pump()
	end
	check("an older Tern here sends nothing, and the card says so", #net.sent == 0 and Window.status(PANE).state == "here")
	local events, timers = {}, {}
	local api = { on = function(name) if name == "review_changed" then error("unknown event") end end, runtime = { os = "macos" },
		timer = function(_, fn) table.insert(timers, fn) end, now = function() return 0 end, log = { warn = function(...) table.insert(events, { ... }) end } }
	Window.start(api, function() return agents end, function() return false end)
	table.remove(timers, 1)(net.cx)
	check("a Tern without 1.0.3's event is an older one", #net.sent == 0 and Window.status(PANE).state == "here" and #events == 0)
	local other, _, step = world()
	other.lose = true
	for _ = 1, 8 do step() end
	check("a host that never answered may have an older Simul", Window.status(PANE).state == "mute")
	other.lose = false
	other.put(Net.feed(os.time()))
	for _ = 1, 3 do step() end
	step(nil, {}) -- forgets the host, as a reload of the window does
	other.lose = true
	for _ = 1, 8 do step() end
	check("one that answered before this window loaded does not", Window.status(PANE).state == "silent")
end

do
	-- A feed no omp wrote.
	local net, _, step, read = world()
	local deep = {}
	for _ = 1, 125 do deep = { deep } end
	net.put(Net.feed(os.time(), function(v) v.extra = deep end))
	step(); step()
	check("a feed nested too deep is refused", read() == nil)
	net, _, step, read = world()
	local title = string.rep("é", 60)
	net.put(Net.feed(os.time(), function(v)
		v.extra, v.turn.extra = "x", "y"
		v.turn.prompt_id = "saved"
		v.sends, v.compactions, v.picks = {}, {}, {}
		v.cache = { at = os.time(), provider = string.rep("p", 60000), model = "m" }
		v.tree = { from = "a", to = "b", at = os.time() - 1 }
		v.turn.start_env = { id = "aaaaaaaaaaaaaaaa", from_pane = 7, from_title = title, expects_reply = false }
	end))
	net.files["/home/dev/.omp/run/simul/" .. S .. ".json"] = string.gsub(net.files["/home/dev/.omp/run/simul/" .. S .. ".json"], string.rep("p", 60000), string.rep("p", 50000))
	step(); step()
	local value = read()
	check("only known fields come over", value ~= nil and value.extra == nil and value.turn.extra == nil and value.sends == nil)
	check("an omp on another host takes no pick as a file: its card waits for an answer, and sends keys", value ~= nil and value.picks == nil)
	check("the prompt keeps its session entry on another host", value ~= nil and value.turn.prompt_id == "saved")
	check("a name longer than any provider's does not", value ~= nil and value.cache == nil)
	check("a sender's name is cut at a character", value ~= nil and utf8.len(value.turn.prompt_from) ~= nil and utf8.len(value.turn.prompt_from) <= 40)
	-- Every field of a real feed this machine draws from.
	check("what a card needs stays", value.turn.prompt ~= nil and value.turn.last ~= nil and value.state ~= nil and value.pid == 42 and value.tools ~= nil and value.subagents ~= nil)
end

do
	-- The last move of the branch, by this machine's clock.
	local net, _, step, read = world()
	net.skew = -12
	local moved = os.time() - 13
	net.put(Net.feed(os.time() - 12, function(v) v.tree = { from = "a", to = "b", at = moved } end))
	step(); step()
	local value = read()
	check("a rewind there is as old as it is", value ~= nil and math.abs(value.tree.at - (os.time() - 1)) <= 2)
	check("the history stamp keeps the time on that host", value ~= nil and value.tree.raw_at == moved)
end

do
	-- Whose pane it is, before the relay's first round and for no omp at all.
	local net = world()
	check("an agent of another host is one at once", (Window.where(net.cx, PANE) or {}).host == "server" and Window.where(net.cx, PANE).state == "ready")
	check("one of this machine is none, nor a pane nobody lists yet", Window.where(net.cx, 7) == nil and Window.where(net.cx, 12345) == nil)
	local list = net.cx.hosts.list
	net.cx.hosts.list = function()
		local rows = list()
		table.insert(rows[1].panes, PANE)
		return { rows[2], rows[1] }
	end
	check("nor a pane that both list", Window.where(net.cx, PANE) == nil)
end

T.done()
