--!strict
-- Run with: luau tests/step.test.luau
-- The line about a hook that Tern stopped (lib/step.luau): which call it was
-- and the last step that it reached, logged by the next call.
local Step = require("../lib/step")
local Perf = require("../lib/perf")
local Slow = require("../lib/slow_render")

local T = require("./helpers/check")
local check = T.check

local ms = 1000
local lines: { string } = {}
local held: { [string]: any } = {}
local function keep(name: string): any
	return function(...)
		held[name] = table.pack(...)
		return name
	end
end
local tern = Step.install({
	now = function() return ms end,
	log = { warn = function(_title: string, text: string) table.insert(lines, text) end },
	timer = keep("timer"),
	on = keep("on"),
	command = keep("command"),
	process = { run = keep("run"), spawn = keep("spawn") },
	route = { link = keep("link") },
	block = { define = keep("define") },
} :: any)
local perf = Perf.new(tern.now)
Slow.clock = tern.now

-- Tern calls a hook with no Lua caller below it, as a new thread does, and
-- its stop is an error that leaves the hook.
local function call(fn: any, ...: any): (boolean, any)
	return coroutine.resume(coroutine.create(fn), ...)
end
local function stop() error("tern: timer exceeded 50 ms", 0) end
local function quiet() end
local function has(text: string?, want: string): boolean
	return text ~= nil and string.find(text, want, 1, true) ~= nil
end

do
	local got: any
	check("install: a registration returns what Tern's returns", tern.timer(5, function(a, b) got = { a, b }; return "x", nil, "z" end) == "timer" and held.timer[1] == 5)
	local out = table.pack(coroutine.resume(coroutine.create(held.timer[2]), 1, 2))
	check("wrap: a hook gets its arguments and Tern all its results", got[1] == 1 and got[2] == 2 and out.n == 4 and out[2] == "x" and out[3] == nil and out[4] == "z")
	call(held.timer[2])
	check("wrap: a call that returns leaves no line", #lines == 0)
end

do
	local function poll()
		Perf.start(perf)
		ms += 12
		Perf.mark(perf, "load_shared")
		ms += 20
		Perf.mark(perf, "agents")
		ms += 30
		stop()
	end
	tern.timer(0, function() Perf.call(perf, "step", poll) end)
	local ok, err = call(held.timer[2])
	check("stop: the error goes on to Tern", not ok and err == "tern: timer exceeded 50 ms")
	check("stop: nothing is logged in the call itself", #lines == 0)
	ms += 5
	tern.on("budget", quiet)
	call(held.on[2])
	local line = lines[1]
	check("stop: the next call logs one line with the hook and its function", #lines == 1 and has(line, "timer (step.test.luau:"), line)
	check("stop: the line has the last step and when it was reached", has(line, "after agents, reached at 32 ms"), line)
	check("stop: the line has the time until the next call", has(line, "came 67 ms after its start"), line)
	check("stop: the line has the poll's parts so far", has(line, "parts: load_shared 12.0 (lua 12.0), agents 20.0 (lua 20.0)"), line)
	call(held.on[2])
	check("stop: later calls log nothing", #lines == 1)
end

do
	-- Within a step, and a hook of each kind.
	local cases: { { name: string, hook: () -> any } } = {
		{ name = "process", hook = function() tern.process.run({ "true" }, {}, stop); return held.run[3] end },
		{ name = "process.exit", hook = function() tern.process.spawn({ "true" }, { exit = stop }); return held.spawn[2].exit end },
		{ name = "route.link", hook = function() tern.route.link(function() Perf.timed(perf, "set.list", stop) end); return held.link[1] end },
		{ name = "agent_state", hook = function() tern.on("agent_state", stop); return held.on[2] end },
		{ name = "command.run", hook = function() tern.command({ id = "open", run = stop }); return held.command[1].run end },
		{ name = "await", hook = function()
			local fn: any
			Step.next({ next = function(_self, given) fn = given end }, stop)
			return fn
		end },
		{ name = "roster.view", hook = function()
			tern.block.define("roster", { view = function() Slow.start(); ms += 9; Slow.mark("before"); stop() end })
			return held.define[2].view
		end },
	}
	for _, case in cases do
		table.clear(lines)
		ms += 10000
		call(case.hook())
		tern.timer(0, quiet)
		call(held.timer[2])
		check("stop: a stopped " .. case.name .. " has its line", #lines == 1 and has(lines[1], case.name .. " ("), lines[1])
		if case.name == "route.link" then check("stop: a step that did not end is named so", has(lines[1], "in set.list"), lines[1]) end
		if case.name == "roster.view" then check("stop: a render's parts are its steps", has(lines[1], "after before, reached at 9 ms") and has(lines[1], "parts: before 9.0"), lines[1]) end
		if case.name == "await" then check("stop: a step of an earlier call is not named", has(lines[1], "at no known step"), lines[1]) end
	end
	check("install: a table without a function goes on as it is", held.run[1][1] == "true" and held.run[2] ~= nil)
end

do
	-- A hook inside another one: neither is taken for a stopped one.
	table.clear(lines)
	ms += 10000
	tern.on("focus", quiet)
	local inner = held.on[2]
	tern.timer(0, function() inner(); Perf.step(perf, "act handle"); stop() end)
	call(held.timer[2])
	check("nested: a hook that a hook calls logs nothing", #lines == 0)
	call(inner)
	check("nested: the outer hook is still the one that stopped", #lines == 1 and has(lines[1], "timer (") and has(lines[1], "in act handle"), lines[1])
end

do
	-- A function that fails on every call does not fill the log.
	table.clear(lines)
	ms += 10000
	tern.timer(0, stop)
	for _ = 1, 20 do
		call(held.timer[2])
		ms += 1000
	end
	check("limit: one line for a function in EVERY_MS", #lines == 5, tostring(#lines))
	-- Such an error does not hide a stop that follows it.
	call(held.timer[2])
	table.clear(lines)
	tern.timer(0, function() stop() end)
	call(held.timer[2])
	call(held.on[2])
	check("limit: another function of the hook gets its own line at once", #lines == 1, table.concat(lines, "\n"))
end

do
	-- Tern keeps one held timer for each function while it pauses them.
	tern.timer(0, quiet)
	local first = held.timer[2]
	tern.timer(0, quiet)
	check("wrap: a function keeps its wrapper", held.timer[2] == first)
	tern.on("title", quiet)
	check("wrap: another hook gets one of its own", held.on[2] ~= first)
end

T.done()
