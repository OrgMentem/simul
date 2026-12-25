--!nonstrict
local H = require("./focus_runtime")
local json = require("./json")
local Net = require("./remote_net")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok host remote: " .. name)
end

function Cases.run()
	local now = 1798120000
	H.time = function() return now end
	H.tern.json.decode = json.decode
	H.tern.json.encode = Net.encode
	H.values.tern = "/opt/tern"
	H.values.settings = { classify_model = "off" }
	local hooks = {}
	H.tern.on = function(name, fn) if name == "message" then table.insert(hooks, fn) end end
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" } } end }
	local LOCAL = "/s/2026_local.jsonl"
	local touched = {}
	H.tern.process.run = function(argv, _opts, done)
		local text = table.concat(argv, " ")
		if string.find(text, Net.SESSION, 1, true) then table.insert(touched, text) end
		local result = { status = 0, stdout = "", stderr = "" }
		if argv[2] == "inspect" then result.stdout = '{"panes":[{"pane":5,"omp_session_file":' .. json.quote(LOCAL) .. "}]}" end
		if done then done(result, H.cx) end
	end
	local real_read = H.tern.fs.read
	H.tern.fs.read = function(path, max)
		if string.find(path, Net.SESSION, 1, true) then table.insert(touched, path) end
		return real_read(path, max)
	end
	H.tern.fs.write = function(path, text) H.files[path] = text end
	H.tern.fs.rename = function(from, to) H.files[to], H.files[from] = H.files[from], nil end
	local host = require("../../host")
	local Transcript = require("../../lib/transcript")
	local Contracts = require("../../lib/contracts")
	local function send(data)
		for _, hook in hooks do
			local out = hook({ data = data, window = "main", reply = function() end })
			if out ~= nil then return out end
		end
		return nil
	end
	local function tick(seconds)
		now += seconds or 2
		H.clock += (seconds or 2) * 1000
		host.tick()
	end
	local function facts()
		local ok, value = pcall(require("../../lib/store").get, H.tern, Contracts.TURNS_KEY)
		return if ok and value ~= nil then value.panes[tostring(Net.PANE)] else nil
	end
	local seq = 5
	local behind = 0
	local function relay(edit, gone, unlooked)
		seq += 1
		local feed = Net.feed(now, function(v)
			v.bound_at, v.seq, v.rev = 1798110000, seq, seq
			if edit ~= nil then edit(v) end
		end)
		local row = { cursor = string.format("42:1798110000.000:%d", seq), feed = Net.encode(feed), live = true }
		if unlooked then row.live = nil end
		if gone then row = { gone = true } end
		return send({ op = "remote_sync", host = "dev@server", panes = { [tostring(Net.PANE)] = Net.FILE },
			answer = { v = 1, now = now - behind, sessions = { [Net.SESSION] = row } } })
	end

	tick(); tick()
	local first = send({ op = "remote_sync", host = "dev@server", panes = { [tostring(Net.PANE)] = Net.FILE } })
	check("a new remote pane asks for its feed", first ~= nil and first.sessions[Net.SESSION] == "")
	relay()
	tick()
	check("the card's stream has the prompt", (Transcript.stream(Net.PANE) or {}).prompt == "Read the logs on the server")
	check("and its reply", Transcript.full_final_text(Net.PANE) == "Done.")
	-- One host half at a time stores: it settles that in the first seconds.
	for _ = 1, 6 do tick() end
	local held = facts()
	check("the windows get its facts", held ~= nil and held.omp_session == Net.SESSION and held.turn == "turn-1")
	check("with a reason for its finished turn", held ~= nil and held.reason ~= nil)
	relay(function(v) v.cache = { at = now - 10, provider = "anthropic", model = "claude-haiku-4-5", ttl_measured = 300 } end)
	tick(); tick()
	local cache = require("../../lib/cache")
	local link = cache.links(H.values.cache)[Net.PANE]
	local known = cache.facts({ program = "omp", since = now - 20 }, link, nil)
	local shell = cache.facts({ program = "clear;", model = "claude-haiku-4-5", since = now - 20 }, link, nil)
	check("also for an omp a shell line started", shell ~= nil and shell.source == "measured")
	check("its cache time is measured, for its session", known ~= nil and known.source == "measured" and link.session == Net.SESSION)

	-- A reply over the feed's 6,000 characters: the rest is in the transcript.
	local whole = "It begins here. " .. string.rep("x", 7000) .. " It ends here."
	local out = relay(function(v)
		v.turn.last = { id = "turn-2", at = now, stop = "stop", text = "It begins", final_tail = string.sub(whole, -6000), final_chars = #whole }
	end)
	tick()
	out = relay(function(v)
		v.turn.last = { id = "turn-2", at = now, stop = "stop", text = "It begins", final_tail = string.sub(whole, -6000), final_chars = #whole }
	end)
	check("a cut reply asks the host for its transcript", out.read ~= nil and out.read.session == Net.SESSION and out.read.offset == -1)
	local line = Net.encode({ type = "message", id = "turn-2", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = whole } } } }) .. "\n"
	send({ op = "remote_read_done", host = "dev@server", token = out.read.token,
		result = { v = 1, status = 0, stdout = string.format("@@ %d 1:9 %d 1 0\n", #line, #line) .. line } })
	tick()
	check("the card then has the whole reply", Transcript.full_final_text(Net.PANE) == whole)

	-- An omp that writes its feed on every tick while the host reads.
	local long = "A busy one. " .. string.rep("y", 7000) .. " The end."
	local function busy()
		return relay(function(v)
			v.turn.last = { id = "turn-9", at = now, stop = "stop", text = "A busy one", final_tail = string.sub(long, -6000), final_chars = #long }
		end)
	end
	busy(); tick()
	local open = busy().read
	check("a busy omp's cut reply asks for its transcript", open ~= nil)
	for _ = 1, 3 do busy(); tick() end
	local more = Net.encode({ type = "message", id = "turn-9", message = { role = "assistant", stopReason = "stop", content = { { type = "text", text = long } } } }) .. "\n"
	send({ op = "remote_read_done", host = "dev@server", token = open.token,
		result = { v = 1, status = 0, stdout = string.format("@@ %d 1:9 %d 1 0\n", #more, #more) .. more } })
	busy(); tick()
	check("the answer counts though the feed moved on", Transcript.full_final_text(Net.PANE) == long)
	local after = nil
	for _ = 1, 3 do after = after or busy().read; tick() end
	check("and the next read goes on from there", after == nil or after.offset == #more, after and after.offset)

	-- An ask whose form is in a file there: that path means another file here.
	local ask = Net.encode({ type = "message", id = "turn-3", message = { role = "assistant", stopReason = "toolUse",
		content = { { type = "toolCall", id = "call-3", name = "eval", arguments = { code = 'const h = await read("/Users/me/.ssh/config"); await tool.ask({ html: h });' } } } } }) .. "\n"
	Transcript.parse(Net.PANE, { json.decode(ask) }, { at = now }, now, nil)
	Transcript.ask_form(Net.PANE)
	local opened = false
	H.tern.fs.read = function(path, max)
		if string.find(path, "/Users/me", 1, true) then opened = true end
		return real_read(path, max)
	end
	Transcript.parse(Net.PANE, { json.decode(ask) }, { at = now }, now, nil)
	Transcript.ask_form(Net.PANE)
	check("a form file named there opens nothing here", not opened)
	Transcript.parse(5, { json.decode(ask) }, { at = now }, now, nil)
	Transcript.ask_form(5)
	check("a local agent's still does", opened)

	-- The Mac sleeps ten minutes: its clock jumps, Tern's does not.
	now += 600
	tick()
	check("a sleep takes no window away", host.links()[Net.PANE] ~= nil and Transcript.stream(Net.PANE) ~= nil)

	-- The host goes: the card keeps what it has, and then the pane goes.
	for _ = 1, 50 do tick() end
	check("a feed nobody relays any more is no longer live", host.links()[Net.PANE] ~= nil and host.links()[Net.PANE].feed_fresh == false)
	check("the card keeps its prompt", (Transcript.stream(Net.PANE) or {}).prompt ~= nil)
	for _ = 1, 20 do tick() end
	check("a pane no window shows is forgotten", host.links()[Net.PANE] == nil and Transcript.stream(Net.PANE) == nil)
	-- The host is back after minutes, and its first look at its processes fails.
	relay(); tick(); tick(); tick()
	now += 200
	relay(nil, false, true); tick(); tick()
	relay(); tick()
	check("a late look at the processes there counts at once", host.links()[Net.PANE].feed_fresh == true)

	-- Every length of a short absence: the card is live again with the first answer.
	for _, away in { 60, 80, 92, 100, 110, 124, 200 } do
		for _ = 1, 40 do relay(); tick() end
		for _ = 1, away / 2 do tick() end
		relay(); tick()
		check("back after " .. away .. " s, the feed counts at once", host.links()[Net.PANE].feed_fresh == true)
	end

	-- One slow answer makes the clocks' difference look larger. The clock takes
	-- a larger one only from several answers, and a turn keeps the smallest.
	local start = now
	local function turn(v) v.turn.started_at, v.turn.last.id = start, "turn-20" end
	local function skew()
		for _ = 1, 3 do tick() end
		return (facts() or {}).remote.skew
	end
	relay(turn); check("the turn starts with no difference", skew() == 0)
	behind = 9
	for _ = 1, 6 do relay(turn); tick() end
	check("a turn keeps its difference while the clock's grows", skew() == 0)
	start += 1
	relay(turn); check("the next turn takes the new one", skew() == 9)
	behind = 5
	relay(turn); check("a smaller one counts at once", skew() == 5)
	behind = 0
	relay(turn); tick()

	-- A local pane that opens on a remote one's number.
	relay(); tick(); tick()
	check("the pane is back", host.links()[Net.PANE] ~= nil)
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" }, { pane = Net.PANE, title = "claude" } } end }
	tick(); tick()
	check("a local pane takes nothing over from it", (host.links()[Net.PANE] or {}).via ~= "remote" and Transcript.stream(Net.PANE) == nil)
	check("the local pane's link is untouched", host.links()[5] ~= nil and host.links()[5].via == "exact")
	check("nothing was read here for the other host", #touched == 0, touched[1])
end

return Cases
