--!strict
-- Run with: luau tests/perf.test.luau
-- The window's timings (lib/perf.luau): one summary line every EVERY_MS with
-- each name's median, 90th percentile and largest time, and a line of its own
-- for a slow poll at most once a minute.
local Perf = require("../lib/perf")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- Clocks the test moves by hand: `ms` for the wall, `cpu` in seconds.
local ms, cpu = 0, 0
local function new(): Perf.State
	ms, cpu = 0, 0
	return Perf.new(function()
		return ms
	end, function()
		return cpu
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
	check("mark: each part is the time since the one before", Perf.summary(state) == "poll.load_shared 4.0/4.0/4.0 n1, poll.agent_rows 30.0/30.0/30.0 n1", Perf.summary(state))
	check("slow: a poll under SLOW_MS has no line", Perf.slow(state, Perf.SLOW_MS - 1) == nil)
	local slow = Perf.slow(state, Perf.SLOW_MS)
	check("slow: a poll of SLOW_MS has one, with its parts", slow == string.format("%d ms: load_shared 4.0, agent_rows 30.0", Perf.SLOW_MS), slow)
	ms += Perf.SLOW_EVERY_MS - 1
	check("slow: at most one a minute", Perf.slow(state, 400) == nil)
	ms += 1
	check("slow: then the next", Perf.slow(state, 400) ~= nil)
end

do
	local state = new()
	local got = Perf.call(state, "link", function(a: number, b: number): number
		ms += 12
		cpu += 0.003
		return a + b
	end, 2, 3)
	check("call: returns what the callback returns", got == 5)
	check("call: records the wall time and the Lua clock of the callback", Perf.summary(state) == "cb.link 12.0/12.0/12.0 n1, cb.link.lua 3.0/3.0/3.0 n1", Perf.summary(state))
	local timed = new()
	Perf.timed(timed, "set.summary", function()
		ms += 7
	end)
	check("timed: records the call's wall time under its name", Perf.summary(timed) == "set.summary 7.0/7.0/7.0 n1", Perf.summary(timed))
end

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
