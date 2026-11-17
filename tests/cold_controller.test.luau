-- Run with: luau tests/cold_controller.test.luau
-- Synthetic receipts and clocks; no process, session or network access.
local V = require("../lib/v_cold")
local Reply = require("../lib/reply")
local Bridge = require("../lib/cold_window")
local Cold = require("../lib/cold")
local failures = 0
local function check(name: string, ok: boolean)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
local OPUS, SONNET = "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5"
local function make()
	local now, timers, calls, writes, encoded = 0, {}, {}, {}, {}
	local store = { model_roles = { slow = OPUS, default = SONNET }, cold_catalog_v1 = { models = {
		[OPUS] = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } },
		[SONNET] = { name = "Sonnet", window = 1000000, cost = { input = 2, output = 10, cacheRead = 0.1, cacheWrite = 2.5 } },
	} } }
	local api = { now = function() return now end,
		kv = { get = function(k) return store[k] end, set = function(k, v) store[k] = v end },
		getenv = function(k) return if k == "TERN_CONFIG_DIR" then "/tmp/tern-sandbox/agent-radar/controller/config" else nil end,
		plugin = { data = "/tmp/controller-data" }, log = { warn = function() end },
		json = { null = {}, encode = function(value) table.insert(encoded, value); return "{}" end },
		timer = function(ms, fn) table.insert(timers, { at = now + ms, fn = fn }) end,
		process = { run = function(argv, opts, cb) table.insert(writes, { argv = argv, opts = opts }); cb({ status = 0 }) end },
	}
	getfenv(V.act).tern = api
	local agent = { pane = 7, omp_session = "session", session_file = "/fixture/session.jsonl", state = "idle", since = 1, cwd = "/fixture", title = "Fixture",
		model_key = OPUS, current_model = OPUS, model = "claude-opus-5-5", context = 0.037, context_total = "1M", context_tokens = 37000,
		cache = { tone = "cold", ttl = 3600 }, compaction = { id = "summary", method = "remote", reason = "idle", at = 1,
			before = 369000, after = 37000, goals = {}, cover = 0.22, user_since = 0, undo = "ok" } }
	local roster = { pane = 101, list = { agents = { agent }, window = "main" }, ui = { drafts = {}, gen = "fixture", counter = 0 }, cx = { render = function() end } }
	local function advance(to)
		while true do
			local index, earliest = nil, math.huge
			for i, timer in timers do if timer.at < earliest then index, earliest = i, timer.at end end
			if index == nil or earliest > to then break end
			local timer = table.remove(timers, index)
			now = earliest
			timer.fn()
		end
		now = to
	end
	return roster, agent, calls, advance, writes, encoded, store
end

do
	local roster, agent, calls, advance, writes, encoded = make()
	check("popup action is handled", V.act(roster, "cold-go", "7:full:move", function(a, v) table.insert(calls, { act = a, value = v }) end) == true)
	-- The first refusal leaves no draft and runs no second command.
	check("no receipt means no context action", #calls == 1 and calls[1].value == "7:switch " .. SONNET)
	roster, agent, calls, advance, writes, encoded = make()
	local function run(act, value)
		table.insert(calls, { act = act, value = value })
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.last_sent = "c" .. #calls, "sent", "/" .. (string.match(value, "^%d+:(.*)$") or "")
	end
	V.act(roster, "cold-go", "7:full:move", run)
	check("switch goes first", #calls == 1 and calls[1].value == "7:switch " .. SONNET)
	advance(3000)
	check("receipt alone cannot authorize the next step", #calls == 1)
	agent.current_model = SONNET
	advance(3150)
	check("fresh current model unlocks the context step", #calls == 2 and calls[2].value == "7:radar-uncompact full")
	check("popup log uses the selected model and its price", encoded[1].event == "popup" and encoded[1].model == SONNET and encoded[1].price.full == 1.476)
	check("popup is not a held recommendation", encoded[1].offer_shown == false)
	check("any sandbox isolates logs with fixtures off", string.find(writes[1].argv[3], "/tmp/controller-data/cold-offers.jsonl", 1, true) ~= nil and string.find(writes[1].argv[3], "$HOME", 1, true) == nil)
end

do
	local roster, agent, calls, advance = make()
	local function run(act, value)
		table.insert(calls, { act = act, value = value })
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.last_sent = "c1", "sent", "/switch " .. SONNET
	end
	V.act(roster, "cold-go", "7:full:move", run)
	advance(10050)
	local draft = roster.ui.drafts["7"]
	check("model confirmation times out after ten seconds", #calls == 1 and draft.state == "unconfirmed" and draft.detail == "Model switch not confirmed; no context step ran")
	agent.current_model = SONNET
	advance(20000)
	check("a late model change cannot run the context step", #calls == 1)
end

do
	local roster, agent, calls, advance = make()
	agent.current_model = nil
	local function run(act, value)
		table.insert(calls, { act = act, value = value })
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.last_sent = "c" .. #calls, "sent", "/" .. (string.match(value, "^%d+:(.*)$") or "")
	end
	V.act(roster, "cold-go", "7:full:move", run)
	advance(300)
	check("old feed waits while Tern reports the old id", #calls == 1)
	agent.model = "claude-sonnet-5-5"
	advance(450)
	check("old feed can confirm through Tern's model id", #calls == 2)
end

-- Snapcompact refused (the feed's restore outcome): the full context stays,
-- so Radar sends /shake before the held message; a finished snapcompact does not.
local function held_snap(outcome: string?)
	local roster, agent, calls, advance, _, _, store = make()
	local sent = {}
	local function run(text)
		table.insert(calls, text)
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.last_sent = "c" .. #calls, "sent", "/" .. text
	end
	local message = "Use the earlier decision and preserve the field names in the agreed plan."
	V.hold(roster, agent, message, function(text) table.insert(sent, text) end, run)
	local request = store[Bridge.request_key(roster.pane)]
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, message, { ok = true, unrecoverable = 0.65 }) }
	advance(100)
	V.choose(roster, agent.pane, "snap")
	agent.compaction = nil
	agent.restore = { from = "summary", outcome = "running", at = 2 }
	advance(400)
	local before = #calls + #sent
	if outcome == "refused" then
		agent.restore = { from = "summary", outcome = "refused", at = 3 }
	else
		agent.compaction = { id = "snap", method = "snapcompact", reason = "manual", at = 3, goals = {}, user_since = 0, undo = "ok" }
	end
	advance(1000)
	return calls, sent, before
end
do
	local calls, sent, before = held_snap("refused")
	check("nothing follows snapcompact while it runs", before == 1 and calls[1] == "radar-uncompact snapcompact")
	check("a refused snapcompact shakes, then sends the held message", #calls == 2 and calls[2] == "shake" and #sent == 1)
	calls, sent = held_snap(nil)
	check("a finished snapcompact sends without a shake", #calls == 1 and #sent == 1)
end

do
	local roster, agent, calls, advance, _, _, store = make()
	local submitted = "Use the earlier decision and preserve the field names in the agreed plan."
	agent.prediction = submitted
	local draft = Reply.draft(roster.ui, agent, 1)
	local received = nil
	check("the submitted prediction is not typed text", draft.buf.text == submitted and Reply.typed(draft) == "")
	check("a prediction waits for the recommendation", V.hold(roster, agent, submitted, function(text)
		received = text
		local record = Reply.action(roster.ui, draft, roster.pane, 1, nil, nil, nil, text)
		if record ~= nil then table.insert(calls, record) end
	end, function() end))
	agent.prediction = nil
	Reply.sync(draft, nil)
	check("omp can remove the prediction during the wait", draft.buf.text == "" and Reply.typed(draft) == "")
	local request = store[Bridge.request_key(roster.pane)]
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, submitted, { ok = true, unrecoverable = 0.65 }) }
	advance(100)
	V.choose(roster, agent.pane, "keep")
	check("the held send uses the captured prediction", received == submitted and #calls == 1 and calls[1].payload.text == submitted)
	check("the send keeps the captured text until its receipt", draft.sent_text == submitted and draft.buf.text == submitted)
end

do
	local roster, agent, calls, advance = make()
	local submitted = "Keep the earlier decision and its exact field names."
	agent.prediction = submitted
	local draft = Reply.draft(roster.ui, agent, 1)
	V.hold(roster, agent, submitted, function(text) table.insert(calls, text) end, function() end)
	agent.prediction = nil
	Reply.sync(draft, nil)
	V.cancel(roster, agent.pane)
	check("cancelling restores a vanished prediction as user text", draft.buf.text == submitted and draft.predicted == nil)
	advance(8000)
	check("a cancelled prediction never sends", #calls == 0)
	Reply.clear(draft)
	agent.prediction = submitted
	Reply.sync(draft, submitted)
	V.hold(roster, agent, submitted, function(text) table.insert(calls, text) end, function() end)
	Reply.replace(draft, "My new draft")
	V.cancel(roster, agent.pane)
	check("cancelling keeps a later edit", draft.buf.text == "My new draft")
end

do
	local roster, agent = make()
	local draft = Reply.draft(roster.ui, agent, 1)
	local submitted = "See " .. require("../lib/images").ICON .. "#1"
	Reply.replace(draft, "A newer field value")
	draft.buf.images = { "/fixture/image.png" }
	local record = Reply.action(roster.ui, draft, roster.pane, 1, nil, nil, nil, submitted)
	check("a frozen field send does not read the current field text", record ~= nil and record.payload.text == "See @/fixture/image.png")
	check("a frozen field send keeps normal image expansion", draft.sent_text == submitted)
end
if failures > 0 then error(tostring(failures) .. " failures") end
