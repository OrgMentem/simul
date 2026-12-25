--!strict
-- Timings of the window half, for one log line every EVERY_MS: per name, the
-- median, the 90th percentile and the largest of the times recorded since the
-- last line, in milliseconds. A hook that runs over its budget pauses (50 ms of
-- Lua in a window half, ten times that with native calls), and the poll's
-- parts (`poll.*`), each kv store (`set.*`) and each callback (`cb.<hook>`)
-- say which call comes close. Tern counts only Lua time against the 50 ms,
-- not its native calls (`cx` reads, `tern.kv`, `tern.fs`, `tern.json`), and
-- Luau has no clock of Lua time alone (`os.clock` runs with the wall), so the
-- window times its native calls (`Perf.native`) and every `.lua` name is the
-- wall time less theirs: `poll.<part>.lua` and `cb.<hook>.lua`. Tern does
-- count a native call under 1 ms as Lua, so its own number is a little higher. A poll at
-- SLOW_MS or more also gets a line of its own, at most once a minute. Pure:
-- the window passes the clock (`tern.now`). A call that Tern stops records
-- nothing here: each part also sets the step that the log names then
-- (lib/step.luau).

local Step = require("./step")

local Perf = {}

Perf.EVERY_MS = 600000
Perf.SLOW_MS = 100
Perf.SLOW_EVERY_MS = 60000
-- A call with this much Lua is past half of the window's 50 ms budget.
Perf.SLOW_LUA_MS = 30
-- Times kept per name between two lines; later ones only count.
Perf.KEEP = 1200

export type State = {
	clock: () -> number, -- ms
	native: number, -- ms in native calls (`Perf.native`) so far
	depth: number, -- native calls open now: an inner one counts in the outer
	mark_native: number, -- `native` at the last `start` or `mark`
	since: number, -- clock() of the last line
	samples: { [string]: { number } },
	dropped: { [string]: number },
	order: { string }, -- names in the order they first came
	mark: number, -- clock() at the last `start` or `mark`
	parts: { string }, -- this poll's parts, for the slow line
	slow_at: number, -- clock() of the last slow line
}

-- The newest State: the window half makes one (window.luau), so a module that
-- times a callback of its own adds to the same summary (lib/kit_arena.luau).
Perf.shared = nil :: State?

function Perf.new(clock: () -> number): State
	local state: State = {
		clock = clock,
		native = 0,
		depth = 0,
		mark_native = 0,
		since = clock(),
		samples = {},
		dropped = {},
		order = {},
		mark = 0,
		parts = {},
		slow_at = -math.huge,
	}
	Perf.shared = state
	return state
end

-- Records one time under `name`.
function Perf.add(state: State, name: string, ms: number)
	local list = state.samples[name]
	if list == nil then
		list = {}
		state.samples[name] = list
		table.insert(state.order, name)
	end
	if #list < Perf.KEEP then
		table.insert(list, ms)
	else
		state.dropped[name] = (state.dropped[name] or 0) + 1
	end
end

-- Starts the parts of one poll.
function Perf.start(state: State)
	state.mark = state.clock()
	state.mark_native = state.native
	table.clear(state.parts)
	Step.at, Step.over, Step.reached, Step.trail = "poll", false, state.mark, state.parts
end

-- Ends one part of the poll: the time since the last mark, under
-- "poll.<name>", and its Lua time under "poll.<name>.lua".
function Perf.mark(state: State, name: string)
	local now = state.clock()
	local ms = now - state.mark
	local lua = math.max(0, ms - (state.native - state.mark_native))
	state.mark, state.mark_native = now, state.native
	Step.at, Step.over, Step.reached = name, true, now
	Perf.add(state, "poll." .. name, ms)
	Perf.add(state, "poll." .. name .. ".lua", lua)
	table.insert(state.parts, string.format("%s %.1f (lua %.1f)", name, ms, lua))
end

-- Starts the clock of the poll's current part again: a poll that waited for
-- its next call (`lib/slice.luau`) does not count the wait.
function Perf.resume(state: State)
	state.mark = state.clock()
	state.mark_native = state.native
	Step.at, Step.over, Step.reached, Step.trail = "poll again", false, state.mark, state.parts
end

-- The callback starts step `name`, which has no time of its own.
function Perf.step(state: State, name: string)
	Step.at, Step.over, Step.reached = name, false, state.clock()
end

-- Runs the native call `fn(...)` and counts its wall time as native (not Lua);
-- returns what it returns. A native call inside another counts once.
function Perf.native<A..., R...>(state: State, fn: (A...) -> R..., ...: A...): R...
	local started = state.clock()
	state.depth += 1
	local function done(ok: boolean, ...: any): R...
		state.depth -= 1
		if state.depth == 0 then
			state.native += state.clock() - started
		end
		if not ok then
			error((...), 0)
		end
		return ...
	end
	return done(pcall(fn, ...))
end

-- Counts the native calls of `api` (the `tern` module) that the window makes
-- most (`tern.kv`, `tern.fs`, `tern.json`, `tern.process.run`) as native, in
-- place; a member Tern does not let it replace stays as it was. True when all
-- were replaced.
function Perf.count_api(state: State, api: any): boolean
	local all = true
	for _, path in { { "kv", "get" }, { "kv", "set" }, { "fs", "exists" }, { "fs", "list" }, { "fs", "read" }, { "fs", "write" }, { "json", "encode" }, { "json", "decode" }, { "process", "run" } } do
		local ok = pcall(function()
			local owner = api[path[1]]
			local fn = owner[path[2]]
			if type(fn) ~= "function" then error("no " .. path[1] .. "." .. path[2]) end
			owner[path[2]] = function(...)
				return Perf.native(state, fn, ...)
			end
		end)
		all = all and ok
	end
	return all
end

-- Runs `fn(...)` and records its wall time under `name`; returns what it
-- returns. An error goes on to the caller, unrecorded.
function Perf.timed<A..., R...>(state: State, name: string, fn: (A...) -> R..., ...: A...): R...
	local started = state.clock()
	Step.at, Step.over, Step.reached = name, false, started
	local function done(...: R...): R...
		local now = state.clock()
		Step.at, Step.over, Step.reached = name, true, now
		Perf.add(state, name, now - started)
		return ...
	end
	return done(fn(...))
end

-- Runs one callback `fn(...)` and records its wall time under "cb.<hook>" and
-- its Lua time (the wall less the native calls) under "cb.<hook>.lua";
-- returns what it returns.
function Perf.call<A..., R...>(state: State, hook: string, fn: (A...) -> R..., ...: A...): R...
	local wall, native = state.clock(), state.native
	Step.at, Step.over, Step.reached = hook, false, wall
	local function done(...: R...): R...
		local now = state.clock()
		local ms = now - wall
		Step.at, Step.over, Step.reached = hook, true, now
		Perf.add(state, "cb." .. hook, ms)
		Perf.add(state, "cb." .. hook .. ".lua", math.max(0, ms - (state.native - native)))
		return ...
	end
	return done(fn(...))
end

-- The value at quantile `q` of `sorted` (nearest rank).
function Perf.quantile(sorted: { number }, q: number): number
	local n = #sorted
	if n == 0 then
		return 0
	end
	return sorted[math.clamp(math.ceil(q * n), 1, n)]
end

-- The summary of what was recorded: one "name p50/p90/max nN" part per name,
-- in the order the names came; nil when nothing was.
function Perf.summary(state: State): string?
	local parts: { string } = {}
	for _, name in state.order do
		local list = table.clone(state.samples[name])
		if #list > 0 then
			table.sort(list)
			local dropped = state.dropped[name]
			table.insert(
				parts,
				string.format(
					"%s %.1f/%.1f/%.1f n%d%s",
					name,
					Perf.quantile(list, 0.5),
					Perf.quantile(list, 0.9),
					list[#list],
					#list,
					if dropped ~= nil then string.format("+%d", dropped) else ""
				)
			)
		end
	end
	return if #parts > 0 then table.concat(parts, ", ") else nil
end

-- The line due now (EVERY_MS after the last), or nil; a line starts the next
-- period afresh.
function Perf.flush(state: State): string?
	local now = state.clock()
	if now - state.since < Perf.EVERY_MS then
		return nil
	end
	local line = Perf.summary(state)
	state.since = now
	state.samples, state.dropped, state.order = {}, {}, {}
	return line
end

-- The line of a poll's call that took `took` ms, `lua` of them Lua, when it
-- took SLOW_MS or more or ran SLOW_LUA_MS of Lua, and no such line came in
-- the last SLOW_EVERY_MS; else nil. The parts are the poll's so far.
function Perf.slow(state: State, took: number, lua: number?): string?
	local now = state.clock()
	if (took < Perf.SLOW_MS and (lua == nil or lua < Perf.SLOW_LUA_MS)) or now - state.slow_at < Perf.SLOW_EVERY_MS then
		return nil
	end
	state.slow_at = now
	local head = if lua ~= nil then string.format("%d ms (lua %d)", took, lua) else string.format("%d ms", took)
	return head .. ": " .. table.concat(state.parts, ", ")
end

return Perf
