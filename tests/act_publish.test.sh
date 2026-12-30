#!/bin/bash
# The window half's list writes (window.luau `publish_rosters`), on the
# production window chunk with an injected host: a change waits out
# `TIME.write_min_ms` after the last write, but an act of yours does not.
set -euo pipefail
cd "$(dirname "$0")/.."
file=$(mktemp "$PWD/.act-publish-XXXXXX.luau")
trap 'rm -f "$file"' EXIT
cat > "$file" <<'LUA'
local P = require("./tests/helpers/parked_window_cases")
local native_require = require
local writes = {}
local function entry(tern)
local function require(path)
 if path == "./lib/publish" then return {channel=function() return {send=function() end} end,dir=function() return "/tmp/act-publish" end,read=function() return nil end} end
 if path == "./lib/store" then return {get=function() return nil end,set=function(_, key, value) table.insert(writes, value) end} end
 return native_require(path)
end
LUA
cat window.luau >> "$file"
cat >> "$file" <<'LUA'
return { receipts = function(list, verbs)
	agents, active_verbs, Cross.listed = list, verbs, true
	return act_for
end, act = function(cx, pane, change)
	act_for = function() change(); dirty = true end
	Cross.act_now(cx, pane)
end, publish = publish_rosters, set = function(list, rosters) agents = list; home_rosters = function() return rosters end end, dirty = function() return dirty end, pause = function(till) Cross.paused.await = till end, action = function(cx)
	dirty, act_for = true, function() Perf.step(perf, "act receipts") end
	publish_rosters = function() error("tern: timer exceeded 50 ms", 0) end
	act_step(cx)
end }
end
local clock = 100000
P.tern.now = function() return clock end
local w = entry(P.tern)
local function agent(pane)
	return { pane = pane, state = "idle", since = 100, name = "AGENT " .. pane, project = "p", cwd = "/work/p", program = "omp", session_id = "main", focused = false }
end
local cx = { window_key = function() return "" end, session = { pane = function() return { pane = 1 } end, panes = function() return {} end, sessions = function() return {} end },
	open = function() end, agents = { list = function() return {} end } }
-- Run the real action loop with a delayed feed and a fresh window per timer.
do
	local C, Actions = native_require("./lib/contracts"), native_require("./lib/actions")
	Actions.sha256 = native_require("./tests/helpers/fake_sha256")
	local half = entry(P.tern)
	local roster, target = 90, agent(2)
	target.omp_session = "s2"
	local key, out = C.ack_key(roster), C.out_key(roster)
	local timers, feed, events = {}, {}, {}
	local asks, reads, stores = 0, 0, 0
	local timer, set = P.tern.timer, P.tern.kv.set
	P.tern.timer = function(ms, fn) table.insert(timers, { at = clock + ms, fn = fn }) end
	P.tern.kv.set = function(k, value)
		if k == key then stores += 1 end
		set(k, value)
	end
	local function window()
		return { window_key = cx.window_key, session = {
			pane = function(_, pane) return if pane == roster then { pane = roster } else nil end,
			event = function(self, pane, ev)
				if pane == roster and ev.act == C.WAKE_ACT then table.insert(events, { cx = self, at = clock, acks = P.store[key].acks }) end
			end,
		} }
	end
	local act = half.receipts({ target }, {
		agent = function() return target end,
		ask = function() asks += 1; return true end,
		seen = function() end, delivery_error = function() return nil end,
		receipts = function() reads += 1; return feed end,
	})
	local records = {}
	P.store[out] = { schema = C.SCHEMA, gen = "b", block = roster, records = records }
	local function send(text)
		local id = "90.b." .. (#records + 1)
		table.insert(records, { id = id, at = os.time(), gen = "b", act = "send", pane = 2,
			identity = { pane = 2, cwd = target.cwd, state = "idle", since = 100 }, payload = { draft = id, text = text } })
		return id
	end
	local function fire(now)
		local t = table.remove(timers, 1)
		clock = t.at
		t.fn(now)
	end
	local began, first = clock, send("first")
	act(window(), roster)
	assert(#events == 2 and events[1].acks[first].status == "queued" and events[2].acks[first].status == "confirming",
		"dispatch wakes before the receipt read, then a new outcome wakes again")
	clock += 300
	table.insert(feed, { at = os.time() + 0.3, fp = Actions.fingerprint("first"), state = "taken", via = "message" })
	local second, fresh = send("second"), window()
	fire(fresh)
	assert(#events == 3 and events[3].cx == fresh.session and events[3].acks[first].status == "sent"
		and events[3].at == began + 350, "the early receipt wakes the roster with proof")
	assert(asks == 1 and not P.store[key].acks[second] and #timers == 0, "a receipt check never drains the outbox")
	clock = began + 1000
	act(window(), roster)
	local before, wakes = stores, #events
	fire(window())
	assert(stores == before and #events == wakes and #timers == 0, "a missing receipt needs no repeated write or wake")
	table.insert(feed, { at = feed[1].at + 1, fp = Actions.fingerprint("second"), state = "taken", via = "message" })
	clock = began + 1500
	act(window(), roster)
	assert(asks == 2 and #events == wakes + 1 and events[#events].acks[second].status == "sent", "the regular check still wakes on later proof")
	send("third")
	act(window(), roster)
	send("fourth")
	act(window(), roster)
	assert(asks == 4 and #timers == 1, "nearby sends share a single timer")
	local prior, gone = reads, window()
	wakes = #events
	gone.session.pane = function() return nil end
	fire(gone)
	assert(reads == prior and #events == wakes, "a moved roster stops the early check")
	send("fifth")
	act(window(), roster)
	prior, wakes = reads, #events
	P.store[key] = nil
	fire(window())
	assert(reads == prior and #events == wakes, "a missing ack stops the early check")
	P.tern.timer, P.tern.kv.set = timer, set
	P.store[out] = nil
end
w.set({ agent(2), agent(3) }, { 1 })
local summary = native_require("./lib/contracts").win_key("")
local set = P.tern.kv.set
P.tern.kv.set = function(key, value)
	if key == summary then error("summary unavailable", 0) end
	set(key, value)
end
local ok, err = pcall(w.publish, cx)
assert(not ok and tostring(err):find("summary unavailable", 1, true), "the first summary write fails")
P.tern.kv.set = set
w.publish(cx)
assert(P.tern.kv.get(summary).lists["1"] == writes[1].rev, "the next publish retries the summary before its heartbeat")
assert(#writes == 1, "the retry keeps the stored list")
clock += 100
w.set({ agent(3) }, { 1 })
w.publish(cx)
assert(#writes == 1 and w.dirty(), "a change of a poll within the second waits")
w.act(cx, 1, function() w.set({}, { 1 }) end)
assert(#writes == 2 and not w.dirty(), "an act's change is written at once")
clock += 100
w.set({ agent(3) }, { 1 })
w.publish(cx)
assert(#writes == 2, "the next poll's change waits again")
print("ok   an act's list does not wait for the write minimum")
-- A slow act (a busy Mac) leaves its list to the next call.
local later = {}
P.tern.sleep = function(ms) return { next = function(_, fn) table.insert(later, { ms = ms, fn = fn }) end } end
clock += 100
w.act(cx, 1, function() clock += 40; w.set({ agent(2), agent(3) }, { 1 }) end)
assert(#writes == 2 and w.dirty() and #later == 1 and later[1].ms == 0, "a slow act publishes in a call of its own")
later[1].fn(nil, "cancelled", nil)
assert(#writes == 2 and w.dirty(), "without a window the action loop still has the change")
later[1].fn(nil, nil, cx)
assert(#writes == 3 and not w.dirty(), "the list of a slow act is written at once in the next call")
later[1].fn(nil, nil, cx)
assert(#writes == 3, "a change that went out already is not written again")
print("ok   a slow act's list goes out in the next call")
w.pause(clock + 40000)
clock += 100
w.act(cx, 1, function() clock += 40; w.set({ agent(3) }, { 1 }) end)
assert(#writes == 4 and not w.dirty() and #later == 1, "while Tern holds such calls, the act publishes itself")
print("ok   a slow act publishes itself while the sleep hook is paused")
-- The step that the log names when Tern stops the action loop's publish.
w.action(cx)
assert(native_require("./lib/step").at == "act publish", "a stop in the action loop's publish names the publish")
print("ok   the action loop names its publish as a step")
LUA
luau "$file"
