--!nonstrict
-- Run with: luau tests/remote_history.test.luau
-- The conversation of an omp on another host, end to end in memory: the card's
-- reader (lib/history.luau), this machine's queue, the window that brings the
-- requests over, and the other host's service (omp/FEED.md §10).
local Net = require("./helpers/remote_net")
local json = require("./helpers/json")
local fake_sha256 = require("./helpers/fake_sha256")
local Service = require("../lib/remote_service")
local Remote = require("../lib/remote_feed")
local Window = require("../lib/remote_window")
local History = require("../lib/history")
local Far = require("../lib/remote_history")
local T = require("./helpers/check")
local check = T.check

local S, PANE = Net.SESSION, Net.PANE
local DIR = "/home/dev/.omp/run/simul/history/" .. S
local agents = { { pane = PANE, state = "idle", omp_session_file = Net.FILE } }

local function turn(n, page) return { n = n, id = "e" .. n, at = 1700000000 + n, who = "you", head = "Question " .. n, steps = 0, edits = 0, page = page } end
local function index(turns, pages, edit)
	local value = { schema = History.SCHEMA, session = S, leaf = "e9", last = "e" .. #turns, turns = turns, pages = pages }
	if edit ~= nil then edit(value) end
	return Net.encode(value)
end
local function page(id, first, last, bytes) return { id = id, first = first, last = last, bytes = bytes or 100 } end
local function put_page(net, id, n, text)
	net.files[DIR .. "/p-" .. id .. ".json"] = Net.encode({ { k = "prompt", n = n, id = "e" .. n, at = 1700000000 + n, who = "you", text = text or ("Question " .. n) } })
end

-- Two hosts, one window, and the card of the remote agent. `script`: what a run
-- of omp/history.ts does there; it says how the run ended.
local function world(script)
	local net = Net.new()
	net.files["/home/dev/.bun/bin/omp"] = "omp"
	net.files["/home/dev/.omp/run/simul/" .. S .. ".outline"] = "{}"
	net.runs = {}
	local other = net.process
	net.process = function(argv)
		if argv[2] ~= "/plugin/omp/history.ts" then return other(argv) end
		table.insert(net.runs, argv)
		return (if script ~= nil then script(net, argv) else nil) or { status = 0, stdout = "", stderr = "" }
	end
	net.there.sha256 = fake_sha256
	net.here.log.warn = function() end -- (A read that fails says so.)
	Service.install(net.there, function() return false end)
	local remote = Remote.new(net.here)
	Window.step(net.here, net.cx, {}, false)
	net.put(Net.feed(os.time()))
	local w = { net = net, remote = remote, src = History.new(), changes = 0, now = 1000 }
	w.hands = {
		api = net.here, bin = function() error("this machine ran omp for a remote card") end, now = function() return w.now end,
		changed = function() w.changes += 1 end,
		wake = function() Window.nudge(net.here, net.cx) end,
	}
	function w.step(ms)
		net.clock += ms or 60000
		remote.panes()
		Window.step(net.here, net.cx, agents)
		net.pump()
	end
	function w.follow(started, state)
		History.follow(w.src, { omp_session = S, turn_started = started or 100, state = state or "idle", remote = Window.status(PANE), pane = PANE }, w.hands)
		net.pump()
	end
	w.step(); w.step()
	return w
end
local function brought(net)
	local n = 0
	for _, sent in net.sent do
		if sent.side == "there" and sent.data.op == "remote_history" then n += 1 end
	end
	return n
end

do
	local w = world(function(net)
		net.files[DIR .. "/index.json"] = index({ turn(1, "a"), turn(2, "b") }, { page("a", 1, 1), page("b", 2, 2) })
		put_page(net, "a", 1); put_page(net, "b", 2)
	end)
	check("the host says that it sends conversations", Window.status(PANE).history == true)
	w.follow()
	check("a card that opens gets the index with no wait for the next round", w.src.index ~= nil and #w.src.index.turns == 2 and w.changes == 1 and w.src.ran)
	local argv = w.net.runs[1]
	check("omp there reads the session's own file into its folder, with the outline",
		table.concat(argv, " ") == "/home/dev/.bun/bin/omp /plugin/omp/history.ts " .. Net.FILE .. " " .. DIR .. " --outline /home/dev/.omp/run/simul/" .. S .. ".outline"
			and w.net.opts[argv].env.BUN_BE_BUN == "1", table.concat(argv, " "))
	check("a turn is not here before a draw asks for it", History.turn(w.src, 2) == nil and History.comes(w.src, 2))
	check("the read brings nothing at once", History.fetch(w.src, w.hands) == false)
	w.net.pump()
	check("it draws again when the page came", w.changes == 2)
	check("and the next draw wants it", History.turn(w.src, 2) == nil and History.fetch(w.src, w.hands) == true)
	check("and has its units", History.turn(w.src, 2)[1].text == "Question 2")
	local before = brought(w.net)
	History.turn(w.src, 1)
	check("a page beside it came with it", History.fetch(w.src, w.hands) == true and History.turn(w.src, 1)[1].text == "Question 1" and brought(w.net) == before)
	w.follow()
	check("the same turns start no run", #w.net.runs == 1)
	w.follow(200)
	check("a new turn does, and the pages that stayed are kept", #w.net.runs == 2 and History.turn(w.src, 1) ~= nil)
	local V = require("../lib/v_history")
	w.net.down = true
	w.step()
	check("the open card keeps its conversation offline", V.can({ state = "idle", program = "omp", remote = Window.status(PANE) }))
	w.net.down = false
	w.step()
	check("the card still has its conversation before the first feed reply", V.can({ state = "idle", program = "omp", remote = Window.status(PANE) }))
	local sent = brought(w.net)
	w.follow(300)
	check("the new connection gets no conversation request before its feed reply", brought(w.net) == sent)
	w.step(Window.STEP_MS)
	check("the host can send the conversation after its feed reply", brought(w.net) > sent)
	History.leave(w.src)
	check("a card that closes holds nothing", w.src.far == nil and w.src.index == nil)
end

do
	-- Either leg of an exchange may finish after the host reconnects.
	for _, op in { "remote_pull", "remote_history" } do
		local w = world(function(net) net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1) }) end)
		local net, held = w.net, nil
		local send = net.cx.hosts.send
		function net.cx.hosts:send(to, data, opts)
			local sent = send(self, to, data, opts)
			if data.op ~= op or held ~= nil then return sent end
			return { next = function(_, fn)
				sent:next(function(value, err, cx) held = function() fn(value, err, cx) end end)
			end }
		end
		w.follow()
		net.down = true
		w.step(1000)
		net.down = false
		w.step(1000); w.step(1000)
		w.follow(200)
		check("the new connection can read without waiting for an old " .. op, held ~= nil and w.src.index ~= nil)
		local sent = #net.sent
		held()
		net.pump()
		check("an old " .. op .. " does not restart the exchange on the new connection", #net.sent == sent)
		History.leave(w.src)
	end
end

do
	-- The turn you read grows: its old text stays until the new one is here.
	local id = "a"
	local w = world(function(net)
		net.files[DIR .. "/index.json"] = index(if id == "a" then { turn(1, "a") } else { turn(1, "b"), turn(2, "b") }, { page(id, 1, if id == "a" then 1 else 2) })
		put_page(net, id, 1)
	end)
	w.follow()
	History.turn(w.src, 1); History.fetch(w.src, w.hands); w.net.pump(); History.turn(w.src, 1); History.fetch(w.src, w.hands)
	check("a turn is on the screen", History.turn(w.src, 1) ~= nil)
	id = "b"
	local gap = false
	w.hands.changed = function()
		w.changes += 1
		if History.turn(w.src, 1) == nil then History.fetch(w.src, w.hands) end
		gap = gap or History.turn(w.src, 1) == nil
	end
	History.follow(w.src, { omp_session = S, turn_started = 200, state = "working", remote = {}, pane = PANE }, w.hands)
	while #w.net.queue > 0 do
		table.remove(w.net.queue, 1)()
		gap = gap or (History.turn(w.src, 1) == nil and not History.fetch(w.src, w.hands))
	end
	check("and stays there while its page is written anew", not gap and #w.src.index.turns == 2 and #w.net.runs == 2)
	History.leave(w.src)
	w.net.pump()
end

do
	-- Which pages a new index brings with it.
	local store = Far.new(1, S)
	local old = { page("a", 1, 4), page("b", 5, 8) }
	local function new(have, pages) return table.concat(Far.renewed(store, have, old, pages), ",") end
	check("the page in place of a drawn one", new({ b = {} }, { page("a", 1, 4), page("c", 5, 9) }) == "c")
	check("the page that the last drawn turn goes on to", new({ b = {} }, { page("a", 1, 4), page("b", 5, 8), page("c", 8, 9) }) == "c")
	check("not one of turns that no card drew", new({ a = {} }, { page("a", 1, 4), page("c", 5, 9) }) == "")
	store.raw.c = "[]"
	check("nor one that came", new({ b = {} }, { page("a", 1, 4), page("c", 5, 9) }) == "")
end

do
	-- The host was away when the card opened.
	local w = world(function(net) net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1) }) end)
	local function at(state)
		History.follow(w.src, { omp_session = S, turn_started = 100, state = "idle", remote = { state = state }, pane = PANE }, w.hands)
		w.net.pump()
	end
	w.net.lose = true
	at("offline")
	for _ = 1, 4 do w.now += 1000; at("offline") end
	check("runs failed while the host was away", w.src.index == nil and w.src.fails == 5, tostring(w.src.fails))
	w.net.lose = false
	w.now += 1
	at("ready")
	check("it reads at once when the host is back", w.src.index ~= nil and w.src.fails == 0)
	History.leave(w.src)
	w.net.pump()
end

do
	-- The window still shows the host, but the pane changed sessions while
	-- a conversation was on its way.
	local w = world()
	History.follow(w.src, { omp_session = S, turn_started = 100, state = "idle", remote = {}, pane = PANE }, w.hands)
	table.remove(w.net.queue, 1)()
	w.remote.message({ window = "main", data = { op = "remote_sync", host = "dev@server",
		panes = { [tostring(PANE)] = "/x/1_other.jsonl" } } })
	check("a job for a session the window left ends without the timeout", not w.src.running and w.src.failed_at ~= nil)
	w.net.pump()
	History.leave(w.src)
end

do
	-- Another window's job of the same card.
	local store = Far.new(1, S)
	local ended = {}
	local h = { api = { now = function() return 0 end, json = { decode = json.decode } } }
	Far.run(store, h, function() table.insert(ended, "run") end)
	local all = function() return true end
	Far.take("a", all, 0)
	Far.unit(store, h, "x", function() table.insert(ended, "unit") end)
	Far.take("b", all, 20000)
	Far.expire(Far.JOB_MS)
	check("a window that closed holds a job no longer than its time", #ended == 1 and ended[1] == "run", table.concat(ended, ","))
	Far.leave(store)
end

do
	-- A compaction after a turn's end changes the conversation and nothing else
	-- of the turn.
	local w = world(function(net) net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1) }) end)
	w.follow()
	check("one run for the card", #w.net.runs == 1)
	w.net.put(Net.feed(os.time(), function(v)
		v.seq, v.rev = 6, 4
		v.compaction = { id = "c1", method = "soft", reason = "manual", at = os.time(), goals = {}, user_since = 0, undo = "ok" }
	end))
	w.step()
	local rows = w.remote.panes()
	w.remote.poll(rows, os.time())
	local value = w.remote.read(rows[PANE], os.time())
	w.follow()
	check("a compaction there starts another", #w.net.runs == 2, tostring(#w.net.runs))
	check("and its record stays there: its undo is not this machine's", value ~= nil and value.compaction == nil)
	w.follow()
	check("once", #w.net.runs == 2)
	History.leave(w.src)
end

do
	-- Files over the room of one answer, cut where a character is not.
	local text = string.rep("日本語テキスト", 60000)
	local w = world(function(net)
		net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1, #text) })
		put_page(net, "a", 1, text)
	end)
	w.follow()
	History.turn(w.src, 1); History.fetch(w.src, w.hands)
	w.net.pump()
	History.turn(w.src, 1); History.fetch(w.src, w.hands)
	local units = History.turn(w.src, 1)
	check("a page larger than one answer comes whole", units ~= nil and units[1].text == text, if units == nil then "none" else tostring(#units[1].text))
	local whole = true
	for _, sent in w.net.sent do
		for _, file in if sent.data.op == "remote_pull" and sent.data.answer ~= nil then sent.data.answer.files else {} do
			whole = whole and utf8.len(file.text) ~= nil and #file.text <= Service.HISTORY_BYTES
		end
	end
	check("in parts that each hold whole characters", whole and brought(w.net) >= 4, tostring(brought(w.net)))
	check("a cut goes back over a whole character", Service.slice("a日b", 0, 3) == "a" and Service.slice("a日b", 0, 4) == "a日" and Service.slice("a日b", 4, 9) == "b")
end

do
	-- Another card's run writes a large index anew, of the same size, between
	-- two parts of it.
	local room = Service.HISTORY_BYTES
	Service.HISTORY_BYTES = 4096
	local path = DIR .. "/index.json"
	local turns = {}
	for i = 1, 100 do turns[i] = turn(i, "a") end
	local old = index(turns, { page("a", 1, 100) })
	local new = string.gsub(old, "Question", "Answered")
	local w = world(function(net) net.files[path] = old end)
	local read, reads = w.net.there.fs.read, 0
	w.net.there.fs.read = function(name, limit)
		local text = read(name, limit)
		if name == path then
			reads += 1
			w.net.files[path] = new
		end
		return text
	end
	w.follow()
	Service.HISTORY_BYTES = room
	local one = w.src.index ~= nil and #w.src.index.turns == 100
	for _, item in if one then w.src.index.turns else {} do one = one and string.find(item.head, "^Answered") ~= nil end
	check("an index written anew in the same size is never a mix of two", #old == #new and #old > 2 * 4096 and one)
	check("and each part takes one read of the file", reads == brought(w.net), tostring(reads))
	History.leave(w.src)
end

do
	-- The whole of one unit.
	local w = world(function(net, argv)
		net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1) })
		if argv[5] == "--unit" then
			net.files[DIR .. "/u-e1_0.json"] = if argv[6] == "e1:0" then Net.encode({ items = { { k = "call", id = "c", name = "bash", target = "ls" } }, omitted = 3, revision = "done" }) else nil
			return if argv[6] == "e1:0" then nil else { status = 1, stdout = "", stderr = "history: no prompt or run of steps has the id" }
		end
		return nil
	end)
	w.follow()
	local got, left
	History.unit(w.src, "e1:0", w.hands, function(value, gone) got, left = value, gone end)
	w.net.pump()
	check("the steps of a run come", got ~= nil and got.items[1].name == "bash" and got.omitted == 3 and got.revision == "done" and left == nil)
	got = "?"
	History.unit(w.src, "e7", w.hands, function(value) got = value end)
	w.net.pump()
	check("a unit that is not there is told", got == nil)
	got, left = "?", nil
	History.unit(w.src, "e1:0", w.hands, function(value, gone) got, left = value, gone end)
	History.leave(w.src)
	check("a card that closed meanwhile is told at once", got == nil and left == true)
	w.net.pump()
end

do
	local w = world(function(net)
		net.files[DIR .. "/index.json"] = index({ turn(1, "a"), turn(2, "b") }, { page("a", 1, 1), page("b", 2, 2) })
		put_page(net, "b", 2)
	end)
	w.follow()
	History.turn(w.src, 2); History.fetch(w.src, w.hands); w.net.pump()
	-- The neighbour was missing when the visible page arrived.
	put_page(w.net, "a", 1)
	History.turn(w.src, 1); History.fetch(w.src, w.hands); w.net.pump()
	History.turn(w.src, 1); History.fetch(w.src, w.hands)
	local units = History.turn(w.src, 1)
	check("a missing neighbour gets its own request when opened", units ~= nil and units[1].text == "Question 1")
	History.leave(w.src)
end

do
	-- The connection.
	local w = world(function(net) net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1) }) end)
	w.net.lose = true
	w.follow()
	check("an answer that got lost is a failed run", w.src.index == nil and w.src.failed_at == 1000 and not w.src.running)
	w.net.lose = false
	w.follow()
	check("which is not tried again at once", w.src.index == nil)
	w.now += History.RETRY_S
	w.follow()
	check("but later", w.src.index ~= nil)
	History.turn(w.src, 1); History.fetch(w.src, w.hands)
	w.net.pump()
	check("a page that is gone there is told as such, not as on its way", not History.comes(w.src, 1) and w.src.stamp == nil)
	local before = brought(w.net)
	for _ = 1, 5 do History.turn(w.src, 1); History.fetch(w.src, w.hands); w.net.pump() end
	check("and not asked for over and over", brought(w.net) == before)
	w.net.files[DIR .. "/p-a.json"] = Net.encode({ { k = "prompt", n = 1, id = "e1", who = "you", text = "Back" } })
	w.follow()
	check("the next run asks again", History.comes(w.src, 1))
	History.turn(w.src, 1); History.fetch(w.src, w.hands); w.net.pump(); History.turn(w.src, 1); History.fetch(w.src, w.hands)
	check("and it is here", History.turn(w.src, 1) ~= nil)

	-- No window takes the request.
	w.hands.wake = nil
	w.follow(300)
	check("a run waits for a window", w.src.running and w.src.index ~= nil)
	w.net.clock += Far.JOB_MS
	w.remote.panes()
	check("not for ever, and what was here stays", not w.src.running and w.src.failed_at ~= nil and w.src.index ~= nil)
	w.now += History.RETRY_S
	w.follow(300)
	w.step(Far.JOB_MS / 2)
	check("a round takes what no act announced", not w.src.running and w.src.failed_at == nil)
	History.leave(w.src)
end

do
	-- A run of steps that waits behind a slow run has its own time.
	local w = world(function(net) net.files[DIR .. "/index.json"] = index({ turn(1, "a") }, { page("a", 1, 1) }) end)
	History.follow(w.src, { omp_session = S, turn_started = 100, state = "idle", remote = {}, pane = PANE }, w.hands)
	table.remove(w.net.queue, 1)() -- The window took it.
	local got = "?"
	History.unit(w.src, "e1:0", w.hands, function(value) got = value end)
	w.net.clock += Far.JOB_MS - 1000
	w.net.pump()
	check("the first job ended in time", w.src.index ~= nil)
	got = "?"
	History.unit(w.src, "e1:0", w.hands, function(value) got = value end)
	w.net.clock += 5000
	w.remote.panes()
	check("and one behind it is not over yet", got == "?")
	History.leave(w.src)
	w.net.pump()
end

do
	-- An older Simul there answers no such request, so none goes.
	for _, says in { false, Service.HISTORY + 1 } do
		local net = Net.new()
		Service.install(net.there, function() return false end)
		local hook = net.hooks.there[1]
		net.hooks.there[1] = function(ev)
			local out = hook(ev)
			if type(out) == "table" then out.history = says end
			return out
		end
		Remote.new(net.here)
		Window.step(net.here, net.cx, {}, false)
		net.put(Net.feed(os.time()))
		for _ = 1, 3 do net.clock += 60000; Window.step(net.here, net.cx, agents); net.pump() end
		local status = Window.status(PANE)
		Window.nudge(net.here, net.cx)
		net.pump()
		check("a Simul there with no conversation, or in another schema: its card stays", status.state == "ready" and status.history == nil and brought(net) == 0)
	end
	check("the schema that a host names is the script's", Service.HISTORY == History.SCHEMA)
end

do
	local w = world()
	w.net.missing = true
	w.step(3000)
	w.follow()
	check("a host that no longer runs the service receives no history requests",
		Window.status(PANE).history == nil and brought(w.net) == 0)
	History.leave(w.src)
end

do
	-- Answers in parts, from a host that a test plays.
	local function play(answers, names)
		local store, sent, out, why = Far.new(1, S), {}, nil, nil
		local h = { api = { now = function() return 0 end, json = { decode = json.decode } } }
		local pages = {}
		for i, id in names do pages[i] = page(id, i, i, 0) end
		Far.pages(store, h, pages, {}, { names[1] }, function(whole) out = whole end)
		for _, answer in answers do
			local request = Far.take("w", function() return true end, 0)
			if request == nil then break end
			table.insert(sent, table.clone(request.files))
			Far.finish("w", request.token, { v = Service.VERSION, status = 0, files = answer })
		end
		return store, sent, out
	end
	local store, sent, whole = play({
		{ ["p-a.json"] = { from = 0, size = 4, text = "ab" } },
		{ ["p-a.json"] = { from = 2, size = 4, text = "" }, ["p-b.json"] = { from = 0, size = 1, text = "x" } },
		{ ["p-a.json"] = { from = 2, size = 4, text = "cd" } },
	}, { "a", "b" })
	check("a part with no room for its next character is asked for again", whole == true and store.raw.a == "abcd" and store.raw.b == "x" and sent[3]["p-a.json"] == 2)
	store, sent, whole = play({
		{ ["p-a.json"] = { from = 0, size = 4, text = "ab" } },
		{ ["p-a.json"] = { from = 2, size = 3, text = "z" } },
		{ ["p-a.json"] = { from = 0, size = 3, text = "xyz" } },
	}, { "a" })
	check("a file that was written anew comes from its start", whole == true and store.raw.a == "xyz" and sent[3]["p-a.json"] == 0)
	store, sent, whole = play({
		{ ["p-a.json"] = { from = 0, size = 4, text = "ab", revision = "1" } },
		{ ["p-a.json"] = { from = 2, size = 4, text = "", revision = "2" } },
		{ ["p-a.json"] = { from = 0, size = 4, text = "wx", revision = "2" } },
		{ ["p-a.json"] = { from = 2, size = 4, text = "yz", revision = "2" } },
	}, { "a" })
	check("also in the same size, and with no room for its next character", whole == true and store.raw.a == "wxyz" and sent[3]["p-a.json"] == 0)
	check("a part of a file written anew begins with a whole character", Service.slice("a日b", 2, 9) == "b")
	local many = {}
	for i = 1, 200 do many[i] = "p" .. i end
	store, sent = play({ {} }, many)
	local asked = 0
	for _ in sent[1] do asked += 1 end
	check("pages that say they weigh nothing do not all come", asked == 1 + Far.AHEAD_PAGES, tostring(asked))
	local big = string.rep("x", 7 * 1024 * 1024)
	local files = {}
	for _, id in { "a", "b", "c", "d" } do files["p-" .. id .. ".json"] = { from = 0, size = #big, text = big } end
	store = play({ files }, { "a", "b", "c", "d" })
	local bytes = 0
	for _, raw in store.raw do bytes += #raw end
	check("and what one read takes in has a limit, whatever the pages say", bytes > 0 and bytes <= Far.HELD_BYTES, tostring(bytes))
end

do
	-- The card: an omp that a shell started is one, whatever that host names.
	local V = require("../lib/v_history")
	local function agent(edit)
		local value = { pane = PANE, state = "idle", program = "zsh", remote = { host = "server", state = "ready", history = true } }
		for name, v in edit or {} do value[name] = v end
		return value
	end
	check("a remote omp in a shell has its conversation", V.can(agent()))
	check("a remote agent without one does not", not V.can(agent({ remote = { host = "server", state = "ready" } })))
	check("nor another agent in the pane of an omp that ended", not V.can(agent({ program = "claude" })))
	check("nor a parked one", not V.can(agent({ parked = true })))
	local here = agent()
	here.remote = nil
	check("a shell on this machine has none", not V.can(here))
	check("no rewind for a remote one", not require("../lib/rewind_page").can(agent(), nil) and not V.offers({}, agent()))
end

do
	-- What the other host may be asked for.
	local net = Net.new()
	net.files["/home/dev/.bun/bin/omp"] = "omp"
	net.files["/etc/secret.json"] = "{}"
	Service.install(net.there, function() return false end)
	net.put(Net.feed(os.time()))
	local function send(data)
		local out
		data.op, data.v = "remote_history", Service.VERSION
		out = net.hooks.there[1]({ data = data, reply = function(_, value) out = value end })
		net.pump()
		return out
	end
	local out = send({ session = S, files = { ["../../../etc/secret.json"] = 0, ["p-../x.json"] = 0, ["state.json"] = 0, ["index.json"] = -1 } })
	check("no file but the conversation's own", out.status == 0 and next(out.files) == nil)
	check("no session by a path", send({ session = "../x", files = {}, run = true }).status == 1 and #net.processes == 0)
	check("no unit that reads as an option", send({ session = S, files = {}, unit = "--outline" }).status == 1 and #net.processes == 0)
	check("no run for a session that has no feed", send({ session = "other", files = {}, run = true }).error == "the session has no feed" and #net.processes == 0)
end

do
	-- What comes from the other host.
	local api = { json = { decode = json.decode } }
	local good = { turn(1, "a"), turn(2, "a") }
	local pages = { page("a", 1, 2) }
	local function read(turns, list, edit) return Far.index(api, S, index(turns, list, edit)) end
	check("an index is taken", #read(good, pages).turns == 2)
	check("only the fields a card reads", read(good, pages, function(v) v.turns[1] = table.clone(v.turns[1]); v.turns[1].evil = "x" end).turns[1].evil == nil)
	check("a field of another type goes", read({ (function() local t = turn(1, "a"); t.said = 5; t.from = {}; return t end)() }, { page("a", 1, 1) }).turns[1].said == nil)
	check("not of another session", read(good, pages, function(v) v.session = "other" end) == nil)
	check("nor with a turn out of its place", read({ turn(1, "a"), turn(3, "a") }, pages) == nil)
	check("nor a page whose name is a path", read(good, { page("../a", 1, 2) }) == nil)
	check("nor a page of a turn that is not there", read(good, { page("a", 1, 3) }) == nil and read(good, { page("a", 1, 1), page("b", 0, 2) }) == nil)
	local cut = read({ turn(6, "a") }, { page("a", 4, 6) }, function(v) v.skip = 5 end)
	check("the first page can begin with turns that the index leaves out", cut ~= nil and cut.pages[1].first == 6)
	check("nor pages that all hold the same turns", read(good, { page("a", 1, 2), page("b", 1, 2) }) == nil)
	check("one turn can lie on two pages", read(good, { page("a", 1, 2), page("b", 2, 2) }) ~= nil)
	check("nor places for turns without a turn", read({}, {}, function(v) v.skip = 5 end) == nil)
	local late = read(good, pages, function(v) v.turns = { turn(1, "a"), turn(2, "a") }; v.turns[1].at = 0; v.turns[2].at = 1e17 end)
	check("a time that is no date in every zone goes", late.turns[1].at == nil and late.turns[2].at == nil)
	check("nor with places for more turns than there can be", read(good, pages, function(v) v.skip = 1e12 end) == nil)
	check("the turns that a long conversation leaves out count", read({ turn(6, "a") }, { page("a", 6, 6) }, function(v) v.skip = 5 end).skip == 5)
	check("text that is no index is none", Far.index(api, S, "[") == nil and Far.index(api, S, nil) == nil)
	local units = Far.units(api, Net.encode({
		{ k = "answers", n = 1, id = "q", items = { { q = "Which?", a = { "This" } }, { q = "Bad", a = "x" } }, timed_out = true },
		{ k = "work", n = 1, id = "w", calls = 2, thoughts = 1, failed = 0, revision = "done", kinds = { { "read", 2 }, { "x" } }, took = 1.5 },
		{ k = "after", n = 1, id = "g", kinds = { "job" }, to = false },
		{ k = "text", n = 1, id = "t", text = "Done", full = 1 },
	}))
	check("a page's units are taken", #units == 4 and #units[1].items == 1 and units[1].timed_out == true and #units[2].kinds == 1 and units[2].kinds[1][2] == 2
		and units[2].took == 1.5 and units[2].revision == "done" and units[3].kinds[1] == "job" and units[3].to == false and units[4].full ~= nil)
	local compacted = Far.units(api, Net.encode({
		{ k = "compaction", n = 1, id = "c", tokens = 182400, after = 23000, method = "snapcompact" },
		{ k = "compaction", n = 1, id = "d", after = -1, method = "bad\nlabel" },
	}))
	check("a remote compaction carries the method and both sizes, but drops invalid fields",
		compacted[1].method == "snapcompact" and compacted[1].tokens == 182400 and compacted[1].after == 23000
			and compacted[2].method == nil and compacted[2].after == nil)
	check("a unit without its turn is no page", Far.units(api, '[{"k":"text","id":"t"}]') == nil)
	local function many(n, one) return "[" .. string.rep(one .. ",", n - 1) .. one .. "]" end
	local small = '{"k":"compaction","n":1,"id":"a"}'
	local function parts(raw) local units, n = Far.units(api, raw); return if units ~= nil then n else nil end
	local function asked(items, answers) return '{"k":"answers","n":1,"id":"q","items":' .. many(items, '{"q":"","a":' .. many(answers, '"x"') .. "}") .. "}" end
	check("a page of very many small units is none", parts(many(Far.PARTS, small)) == Far.PARTS and parts(many(Far.PARTS + 1, small)) == nil)
	check("what the units list counts with them", parts("[" .. asked(10, 5) .. "," .. small .. "]") == 2 + 10 + 50
		and parts('[{"k":"work","n":1,"id":"w","kinds":[["x",1],["y",2]]}]') == 3)
	check("so many units of many answers of many words are none", parts(many(10, asked(10, 20))) == nil and parts("[" .. asked(1, Far.PARTS) .. "]") == nil
		and parts('[{"k":"work","n":1,"id":"w","kinds":' .. many(Far.PARTS, '["x",1]') .. "}]") == nil)
	-- Many pages together: the ones far from what you read make room.
	local store, all, have = Far.new(1, S), {}, {}
	local each = Far.PARTS
	for i = 1, Far.HELD_PARTS / each + 1 do all[i] = page("p" .. i, i, i) end
	for i = 1, #all - 1 do
		assert(Far.room(store, all, have, "p" .. i, each))
		have["p" .. i] = {}
	end
	store.used.p1 = true
	check("a page more takes the place of the one furthest from it that the text does not use",
		Far.room(store, all, have, all[#all].id, each) and have.p1 ~= nil and have.p2 == nil and have.p3 ~= nil)
	have[all[#all].id] = {}
	for id in have do store.used[id] = true end
	check("and never of one that it uses", not Far.room(store, all, have, "p2", each) and have.p1 ~= nil and have.p3 ~= nil)
	check("a step that no card can draw is none", Far.whole(api, '{"items":[{"k":"call"}]}') == nil and Far.whole(api, '{"text":"All"}').text == "All")
	check("a malformed revision cannot pass for an older reader", Far.whole(api, '{"items":[],"revision":12}') == nil
		and Far.whole(api, '{"items":[]}').revision == nil and Far.whole(api, '{"items":[],"revision":""}').revision == "")
end

T.done()
