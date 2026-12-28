--!nonstrict
-- The open card's whole message after a failed read. Resuming a session opens
-- omp in a new pane that is idle at once, before omp has loaded the session:
-- the window's read of omp's chat finds no reply (user, 2026-12-02, a 92 MB
-- session showed "Message unavailable" after the resume). The read goes out
-- again after each of TIME.full_retry_s, and the host's own read, when it
-- lands later, shows the message without a change of the list.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Transcript = require("../../lib/transcript")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok roster full retry: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function text_records(roster)
	local out = {}
	for _, record in roster.outbox do
		if record.act == "text" then table.insert(out, record) end
	end
	return out
end

-- The window's answer to every text record the roster holds: no reply found,
-- or with `text` the message.
local function answer_all(roster, text)
	local acks = {}
	for _, record in text_records(roster) do
		acks[record.id] = if text ~= nil
			then { status = "done", gen = "window", at = os.time(), text = text }
			else { status = "failed", detail = "unavailable", gen = "window", at = os.time() }
	end
	H.values[C.ack_key(H.cx.pane)] = { schema = C.SCHEMA, gen = "window", acks = acks }
end

local function fail_all(roster)
	answer_all(roster, nil)
end

-- A look that renders only for the steady minute and nothing else.
local function quiet(R, roster)
	roster.minute = os.time() // 60
	return R.look(roster) == false
end

-- The feed of a resumed omp: the turn before the resume ended with `text`.
local function feed(text)
	return {
		pid = 7, bound_at = 1, rev = 1, tools = {}, subagents = {},
		turn = { started_at = 1, working = false, replies = {},
			last = { id = "t1", at = 2, stop = "stop", final_tail = text, final_chars = #text } },
	}
end

local function covered_model_picker(R)
	local Fake = require("./fake_ui")
	local NewPick = require("../../lib/new_model_pick")
	local Pick = require("../../lib/model_pick")
	local Move = require("../../lib/folder_move")
	local Store = require("../../lib/store")
	local now = 120
	local clock = setmetatable({ time = function() return now end }, { __index = os })
	for _, fn in { R.tick, NewPick.layer, Pick.prefetch } do getfenv(fn).os = clock end
	local bin, starts = nil, 0
	local get = Store.get
	Store.get = function(api, key)
		if key == C.VERSIONS_KEY then return { bin = bin } end
		return get(api, key)
	end
	H.tern.process.run = function(argv, _, done)
		if argv[2] == "models" then starts += 1
		elseif done then done({ status = 0, stdout = "", stderr = "" }) end
	end

	local cx = table.clone(H.cx)
	local roster = H.block.init(cx, {}, nil)
	R.perform(roster, "sheet-new", "/work/ledger-app")
	NewPick.open(roster, roster.mp_api, function() end)
	local picker = Fake.by_key(H.block.view(roster, cx).layer, "mpick")
	check("the open model picker shows the failed catalogue read", picker ~= nil and picker.p.state == "error")

	H.values[Move.KEY] = { sheet = { owner = tostring(cx.pane), generation = "test",
		from = "/work/ledger-app", to = "/work/archive/ledger-app" } }
	local function view()
		return H.block.view(roster, cx).layer
	end
	check("the folder move review covers the open picker",
		Fake.find(view(), function(node) return Fake.has_class(node, "is-move-folder") end) ~= nil)
	-- Settle the ordinary roster polls while the model read is in cooldown.
	for _ = 1, 4 do R.tick() end

	bin = "/fixture/omp"
	now += Pick.RETRY_S
	R.look(roster)
	check("the covered roster has no other reason to render", not R.look(roster))
	local renders = 0
	cx.render = function()
		renders += 1
		view()
	end
	for _ = 1, 4 do R.tick() end
	check("a due model retry under the folder move review does not redraw on ticks",
		renders == 0 and starts == 0, tostring(renders) .. " renders, " .. tostring(starts) .. " reads")
end

-- A dialog the window has not read yet shows as loading for a few seconds; the
-- card draws again when they are over, though nothing in the list changed. An
-- open crew card does the same for the member it shows.
local function question_loading(R, crew: boolean)
	local as = if crew then " (crew card)" else ""
	local Fake = require("./fake_ui")
	local now = os.time()
	local clock = setmetatable({ time = function() return now end }, { __index = os })
	getfenv(R.look).os = clock
	local cx = table.clone(H.cx)
	local roster = H.block.init(cx, {}, nil)
	local list = copy(sample.list)
	list.at = now
	local agent = list.agents[1]
	agent.state, agent.lane, agent.since, agent.text, agent.dialog = "waiting_input", "needs", now, "", nil
	list.agents = { agent }
	if crew then
		local lead = list.agents[1]
		agent = copy(sample.list).agents[2]
		lead.state, lead.lane, lead.own_lane, lead.since, lead.crew = "idle", "needs", "idle", now - 100, lead.pane
		agent.state, agent.lane, agent.since, agent.text, agent.dialog = "waiting_input", "needs", now, "", nil
		agent.crew, agent.hidden_in_crew = lead.pane, true
		for _, row in { lead, agent } do
			row.program, row.window, row.reason = "omp", nil, nil
		end
		list.agents = { lead, agent }
		list.crews = { { root = lead.pane, members = { lead.pane, agent.pane }, needs = { agent.pane }, lane = "needs", edges = {} } }
	end
	R.adopt(roster, list, now)
	roster.ui.view = "agents"
	if crew then roster.ui.open = list.agents[1].pane end
	local function loading()
		return Fake.find(H.block.view(roster, cx).main, function(node)
			for _, value in node.p do
				if value == "Loading the question" then return true end
			end
			return false
		end) ~= nil
	end
	check("a new wait with no dialog yet loads its question" .. as, loading())
	R.look(roster)
	roster.minute = now // 60
	check("no draw while it may still load" .. as, not R.look(roster))
	now += 7
	roster.minute = now // 60
	check("the card draws again when the load time is over" .. as, R.look(roster))
	check("and says where to answer" .. as, not loading() and string.find(Fake.text(H.block.view(roster, cx).main), "Answer in its pane", 1, true) ~= nil)
	roster.minute = now // 60
	check("and draws once" .. as, not R.look(roster))
	getfenv(R.look).os = os
end

-- A card menu's Copy reads the held full-text answer only for the idle spell
-- it was asked for, though the card closed and nothing has cleared it.
local function copy_after_a_new_turn(R)
	local cx = table.clone(H.cx)
	local clip
	cx.copy = function(_, text) clip = text end
	local roster = H.block.init(cx, nil, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(roster, list, os.time())
	roster.ui.view, roster.ui.open = "agents", 101
	R.full(roster)
	answer_all(roster, "TURN A: tests fail")
	R.look(roster)
	R.perform(roster, "copy-text", "101")
	check("Copy response gives the whole message the card asked for", clip == "TURN A: tests fail", tostring(clip))
	R.perform(roster, "close-card")
	-- The start moves, the message stays.
	local moved = copy(list)
	moved.rev += 1
	for _, agent in moved.agents do
		if agent.pane == 101 then agent.since += 100 end
	end
	R.adopt(roster, moved, os.time())
	R.perform(roster, "copy-text", "101")
	check("Copy response keeps the whole message when only its age moved", clip == "TURN A: tests fail", tostring(clip))
	local ended = copy(moved)
	ended.rev += 1
	for _, agent in ended.agents do
		if agent.pane == 101 then
			agent.state, agent.lane, agent.since, agent.text = "idle", "needs", agent.since + 200, "TURN B: all fixed"
		end
	end
	R.adopt(roster, ended, os.time())
	R.perform(roster, "copy-text", "101")
	check("Copy response after a new turn does not give the earlier turn's message", clip == "TURN B: all fixed", tostring(clip))
end

function Cases.run(R)
	do
		local Store = require("../../lib/store")
		local get = Store.get
		local r = R.init(H.cx, nil)
		local raw = copy(sample.list)
		local key = C.win_key(raw.window)
		local previous = H.values[key]
		H.values[key] = nil
		Store.get = function(api, name)
			if name == C.list_key(r.pane) then return raw end
			return get(api, name)
		end
		raw.at = os.time() - C.TIME.list_stale_s - 10
		R.look(r)
		local old = raw.at
		raw.rev += 1
		raw.agents = nil
		H.values[key] = { schema = C.SCHEMA, gen = raw.gen, at = os.time(), lists = { [tostring(r.pane)] = raw.rev } }
		R.look(r)
		check("a newer unreadable list does not refresh the old cards", r.list.at == old)
		raw.agents = {}
		R.look(r)
		check("the corrected revision removes the old cards", #r.list.agents == 0 and r.ui.open == nil and r.list.at > old)
		Store.get, H.values[key] = get, previous
	end
	copy_after_a_new_turn(R)
	local retries = #C.TIME.full_retry_s
	local roster = R.init(H.cx, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(roster, list, os.time())
	roster.ui.view, roster.ui.open = "agents", 101
	R.full(roster)
	check("the open idle card asks the window for its message", #text_records(roster) == 1)

	for try = 1, retries do
		fail_all(roster)
		R.look(roster)
		check("failure " .. try .. ": the card still waits", R.detail(roster).pending and not R.detail(roster).unavailable)
		check("failure " .. try .. ": no read before its wait", #text_records(roster) == 0)
		-- Set from the clock right before the look, so only a second that
		-- ends within this one statement's gap can move it.
		roster.failed_full.at = os.time() - (C.TIME.full_retry_s[try] - 1)
		R.look(roster)
		check("failure " .. try .. ": no read a second before its wait ends", #text_records(roster) == 0)
		roster.failed_full.at -= 1
		R.look(roster)
		check("failure " .. try .. ": the read goes out again", #text_records(roster) == 1)
	end
	fail_all(roster)
	R.look(roster)
	check("after the last retry fails the card says the message is unavailable",
		R.detail(roster).unavailable and not R.detail(roster).pending)
	roster.failed_full.at -= 3600
	R.look(roster)
	check("no read goes out after the retries", #text_records(roster) == 0)

	check("the host reads the waiting card's transcript first", Transcript.waited_for(101))

	-- The host links the pane and reads the feed only now: the open card
	-- renders the message though the list did not change.
	Transcript.adopt_feed(101, feed("The PR table is updated."), false)
	check("the host's message makes the view render", R.look(roster) == true)
	local detail = R.detail(roster)
	check("the card shows the host's message", detail.text == "The PR table is updated." and not detail.unavailable and not detail.pending)
	R.look(roster)
	check("the message renders once, not at every look", quiet(R, roster))
	check("and no longer once it has the message", not Transcript.waited_for(101))

	-- A retry that gets the message ends the failures: no read and no render
	-- follows it.
	roster.ui.open = 103
	R.full(roster)
	fail_all(roster)
	R.look(roster)
	roster.failed_full.at -= C.TIME.full_retry_s[1]
	R.look(roster)
	check("the next card's read goes out again", #text_records(roster) == 1)
	answer_all(roster, "The message of 103")
	R.look(roster)
	check("the retry's message shows", R.detail(roster).text == "The message of 103" and not R.detail(roster).pending)
	check("a retry that worked leaves no failure", roster.failed_full == nil)
	R.look(roster)
	check("a retry that worked renders once, not at every look", quiet(R, roster) and #text_records(roster) == 0)

	-- Another copy of this block (Tern's app beside the daemon) stored a send:
	-- a retry would write over it, so it waits, without a render at each look.
	roster.ui.open = 104
	R.full(roster)
	fail_all(roster)
	R.look(roster)
	roster.failed_full.at -= C.TIME.full_retry_s[1]
	local other = { schema = C.SCHEMA, block = H.cx.pane, gen = "other",
		records = { { id = "send", gen = "other", act = "send", pane = 104, at = os.time() } } }
	H.values[C.out_key(H.cx.pane)] = other
	R.look(roster)
	check("a due retry does not write over another copy's send", H.values[C.out_key(H.cx.pane)] == other and #text_records(roster) == 0)
	check("the card waits while the retry waits", R.detail(roster).pending and quiet(R, roster))
	H.values[C.out_key(H.cx.pane)] = { schema = C.SCHEMA, block = H.cx.pane, gen = "other", records = {} }
	R.look(roster)
	check("the retry goes once the other copy's record is gone", #text_records(roster) == 1)

	-- A full outbox refuses the retry: it waits its wait again, without a
	-- render at each look.
	answer_all(roster, "The message of 104")
	R.look(roster)
	roster.ui.open = 108
	R.full(roster)
	fail_all(roster)
	R.look(roster)
	roster.failed_full.at -= C.TIME.full_retry_s[2]
	for i = 1, C.LIMIT.out_records do
		table.insert(roster.outbox, { id = "busy" .. i, gen = roster.ui.gen, act = "dismiss", pane = 109, at = os.time() })
	end
	R.look(roster)
	check("a full outbox refuses the retry", #text_records(roster) == 0)
	check("a refused retry waits again, without a render at each look", quiet(R, roster) and #text_records(roster) == 0)
	covered_model_picker(R)
	question_loading(R, false)
	question_loading(R, true)
end

return Cases
