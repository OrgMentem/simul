-- Run with: luau tests/cold_controller.test.luau
-- Synthetic receipts and clocks; no process, session or network access.
local V = require("../lib/v_cold")
local Reply = require("../lib/reply")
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
	local agent = { pane = 7, omp_session = "session", state = "idle", since = 1, cwd = "/fixture", title = "Fixture",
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
if failures > 0 then error(tostring(failures) .. " failures") end
