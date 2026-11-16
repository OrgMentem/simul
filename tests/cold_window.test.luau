-- Run with: luau tests/cold_window.test.luau
local Window = require("../lib/cold_window")
local failures = 0
local function check(name: string, ok: boolean)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
local NOW = os.time()
local c = { id = "summary", method = "remote", reason = "idle", at = NOW - 4000, before = 369000, after = 37000, goals = {}, cover = 0.8, user_since = 0, undo = "ok" }
local jev = { ok = true, unrecoverable = 0.7, missing = 0.9, worse = 0.8, ms = 140 }
local function fixture(roster: number)
	local store, timers, calls = {}, {}, {}
	local api = { kv = { get = function(k) return store[k] end, set = function(k, v) store[k] = v end },
		plugin = { dir = "/fixture" }, timer = function(ms, fn) table.insert(timers, { ms = ms, fn = fn }) end,
		json = { encode = function(_) return "encoded" end, decode = function(text) if text ~= "success" then error("bad json") end; return jev end },
		process = { run = function(argv, opts, cb) table.insert(calls, { argv = argv, opts = opts, cb = cb }) end } }
	store[Window.request_key(roster)] = { id = "r" .. roster, window = "main", pane = 7, at = NOW, message = "Which plan?", session_id = "session", session_file = "/fixture/session.jsonl", compaction_id = "summary", compaction = c }
	local turns = { panes = { ["7"] = { feed = { updated_at = NOW, session_id = "session", session_file = "/fixture/session.jsonl", compaction = c } } } }
	return api, store, timers, calls, turns
end

do
	local api, store, timers, calls, turns = fixture(101)
	Window.poll(api, 101, "other", { { pane = 7 } }, turns, { enabled = false })
	check("another window cannot launch a request", #calls == 0)
	Window.poll(api, 101, "main", { { pane = 7 } }, turns, { enabled = false })
	check("recommender uses the plugin script", #calls == 1 and calls[1].argv[1] == "/bin/bash" and calls[1].argv[2] == "/fixture/tools/cold-recommend")
	check("body uses stdin and the whole process cap is twenty seconds", calls[1].opts.stdin == "encoded" and calls[1].opts.timeout_ms == 20000)
	check("UI verdict timer waits at most eight seconds", timers[1].ms == 8000)
	Window.poll(api, 101, "main", { { pane = 7 } }, turns, { enabled = false })
	check("one launch per request", #calls == 1)
	calls[1].cb({ status = 0, stdout = "success" })
	check("Jev can recommend snap", store[Window.result_key(101)].decision.rule == "snap")
	timers[1].fn()
	check("timeout cannot replace a completed decision", store[Window.result_key(101)].decision.jev_ms == 140)
end

do
	local api, store, timers, calls, turns = fixture(102)
	Window.poll(api, 102, "main", { { pane = 7 } }, turns, { enabled = false })
	timers[1].fn()
	check("timeout applies the rule without Jev", store[Window.result_key(102)].decision.rule == "keep" and store[Window.result_key(102)].decision.jev_ms == nil)
	calls[1].cb({ status = 0, stdout = "success" })
	check("late Jev result cannot change the default", store[Window.result_key(102)].decision.rule == "keep")
end

do
	local api, store, _, calls, turns = fixture(103)
	Window.poll(api, 103, "main", { { pane = 7 } }, turns, { enabled = false })
	store[Window.request_key(103)] = nil
	calls[1].cb({ status = 0, stdout = "success" })
	check("cancelled request publishes no answer", store[Window.result_key(103)] == nil)
end

do
	local api, store, _, calls, turns = fixture(104)
	turns.panes["7"].feed.compaction = nil
	Window.poll(api, 104, "main", { { pane = 7 } }, turns, { enabled = false })
	check("changed branch cancels without a provider call", #calls == 0 and store[Window.result_key(104)].cancelled == true)
end

do
	local api, store, timers, calls, turns = fixture(105)
	Window.poll(api, 105, "main", { { pane = 7 } }, turns, { enabled = true, cold_recommend = function(_) return jev end })
	check("fixture never launches a provider", #calls == 0)
	timers[1].fn()
	check("fixture answer follows the same rule", store[Window.result_key(105)].decision.rule == "snap")
end
if failures > 0 then error(tostring(failures) .. " failures") end
