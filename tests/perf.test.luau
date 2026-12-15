--!strict
-- Run with: luau tests/perf.test.luau
-- The window's timings (lib/perf.luau): one summary line every EVERY_MS with
-- each name's median, 90th percentile and largest time, and a line of its own
-- for a slow poll at most once a minute.
local Perf = require("../lib/perf")

local T = require("./helpers/check")
local check = T.check

-- The wall clock the test moves by hand, in ms.
local ms = 0
local function new(): Perf.State
	ms = 0
	return Perf.new(function()
		return ms
	end)
end

do
	local sorted = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }
	check("quantile: the median of 1..10 is 5, the 90th percentile 9", Perf.quantile(sorted, 0.5) == 5 and Perf.quantile(sorted, 0.9) == 9)
	check("quantile: one value is every quantile; none is 0", Perf.quantile({ 7 }, 0.5) == 7 and Perf.quantile({ 7 }, 0.9) == 7 and Perf.quantile({}, 0.5) == 0)
end

do
	local state = new()
	for i = 10, 1, -1 do
		Perf.add(state, "poll", i)
	end
	Perf.add(state, "set.list", 2.5)
	ms = Perf.EVERY_MS - 1
	check("flush: nothing before EVERY_MS", Perf.flush(state) == nil)
	ms = Perf.EVERY_MS
	local line = Perf.flush(state)
	check("flush: one line per name in the order they came, p50/p90/max and the count", line == "poll 5.0/9.0/10.0 n10, set.list 2.5/2.5/2.5 n1", line)
	ms = 2 * Perf.EVERY_MS
	check("flush: the next period starts empty", Perf.flush(state) == nil)
end

do
	local state = new()
	for _ = 1, Perf.KEEP + 3 do
		Perf.add(state, "cb.action", 1)
	end
	local line = Perf.summary(state)
	check("summary: a name keeps KEEP times and counts the rest", line == string.format("cb.action 1.0/1.0/1.0 n%d+3", Perf.KEEP), line)
end

do
	local state = new()
	Perf.start(state)
	ms += 4
	Perf.mark(state, "load_shared")
	ms += 30
	Perf.mark(state, "agent_rows")
	check("mark: each part is the time since the one before, with its Lua time",
		Perf.summary(state) == "poll.load_shared 4.0/4.0/4.0 n1, poll.load_shared.lua 4.0/4.0/4.0 n1, poll.agent_rows 30.0/30.0/30.0 n1, poll.agent_rows.lua 30.0/30.0/30.0 n1", Perf.summary(state))
	check("slow: a poll under SLOW_MS has no line", Perf.slow(state, Perf.SLOW_MS - 1) == nil)
	local slow = Perf.slow(state, Perf.SLOW_MS)
	check("slow: a poll of SLOW_MS has one, with its parts", slow == string.format("%d ms: load_shared 4.0 (lua 4.0), agent_rows 30.0 (lua 30.0)", Perf.SLOW_MS), slow)
	ms += Perf.SLOW_EVERY_MS - 1
	check("slow: at most one a minute", Perf.slow(state, 400) == nil)
	ms += 1
	check("slow: then the next", Perf.slow(state, 400) ~= nil)
	ms += Perf.SLOW_EVERY_MS
	check("slow: a quick call with little Lua has no line", Perf.slow(state, 40, Perf.SLOW_LUA_MS - 1) == nil)
	local lua = Perf.slow(state, 40, Perf.SLOW_LUA_MS)
	check("slow: a quick call with SLOW_LUA_MS of Lua has one, with its Lua", lua ~= nil and string.find(lua, string.format("40 ms (lua %d): ", Perf.SLOW_LUA_MS), 1, true) == 1, lua)
end

do
	local state = new()
	local got = Perf.call(state, "link", function(a: number, b: number): number
		ms += 3
		Perf.native(state, function()
			ms += 9
			-- An inner native call counts once, inside the outer one.
			Perf.native(state, function() ms += 1 end)
		end)
		return a + b
	end, 2, 3)
	check("call: returns what the callback returns", got == 5)
	check("call: the Lua time is the wall less the native calls", Perf.summary(state) == "cb.link 13.0/13.0/13.0 n1, cb.link.lua 3.0/3.0/3.0 n1", Perf.summary(state))
	local parts = new()
	Perf.start(parts)
	ms += 2
	Perf.native(parts, function() ms += 20 end)
	Perf.mark(parts, "agent_rows")
	check("mark: a part's native calls leave its Lua time", Perf.summary(parts) == "poll.agent_rows 22.0/22.0/22.0 n1, poll.agent_rows.lua 2.0/2.0/2.0 n1", Perf.summary(parts))
	local failed = pcall(Perf.native, parts, function() ms += 5; error("gone") end)
	Perf.mark(parts, "turns")
	check("native: a failing call raises and still counts as native", not failed and string.find(Perf.summary(parts) or "", "poll.turns.lua 0.0/", 1, true) ~= nil, Perf.summary(parts))
	local api = { kv = { get = function(k: string) ms += 4; return k end, set = function() end }, fs = {}, json = {}, process = {} }
	check("count_api: reports the members it could not replace", Perf.count_api(parts, api) == false)
	local before = parts.native
	check("count_api: a replaced call still answers, and counts as native", api.kv.get("x") == "x" and parts.native - before == 4)
	local timed = new()
	Perf.timed(timed, "set.summary", function()
		ms += 7
	end)
	check("timed: records the call's wall time under its name", Perf.summary(timed) == "set.summary 7.0/7.0/7.0 n1", Perf.summary(timed))
end

T.done()
