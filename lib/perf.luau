--!strict
-- Timings of the window half, for one log line every EVERY_MS: per name, the
-- median, the 90th percentile and the largest of the times recorded since the
-- last line, in milliseconds. A hook that runs over its budget pauses (50 ms of
-- Lua in a window half, ten times that with native calls), and the poll's
-- parts (`poll.*`), each kv store (`set.*`) and each callback (`cb.<hook>`,
-- wall time from `clock`, and `cb.<hook>.lua` from `cpu`) say which call
-- comes close. A poll at SLOW_MS or more also gets a line of its own, at most
-- once a minute. Pure: the window passes the clocks (`tern.now`, `os.clock`).

local Perf = {}

Perf.EVERY_MS = 600000
Perf.SLOW_MS = 100
Perf.SLOW_EVERY_MS = 60000
-- Times kept per name between two lines; later ones only count.
Perf.KEEP = 1200

export type State = {
	clock: () -> number, -- ms
	cpu: () -> number, -- s
	since: number, -- clock() of the last line
	samples: { [string]: { number } },
	dropped: { [string]: number },
	order: { string }, -- names in the order they first came
	mark: number, -- clock() at the last `start` or `mark`
	parts: { string }, -- this poll's parts, for the slow line
	slow_at: number, -- clock() of the last slow line
}

function Perf.new(clock: () -> number, cpu: () -> number): State
	return {
		clock = clock,
		cpu = cpu,
		since = clock(),
		samples = {},
		dropped = {},
		order = {},
		mark = 0,
		parts = {},
		slow_at = -math.huge,
	}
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
	table.clear(state.parts)
end

-- Ends one part of the poll: the time since the last mark, under "poll.<name>".
function Perf.mark(state: State, name: string)
	local now = state.clock()
	local ms = now - state.mark
	state.mark = now
	Perf.add(state, "poll." .. name, ms)
	table.insert(state.parts, string.format("%s %.1f", name, ms))
end

-- Starts the clock of the poll's current part again: a poll that waited for
-- its next call (`lib/slice.luau`) does not count the wait.
function Perf.resume(state: State)
	state.mark = state.clock()
end

-- Runs `fn(...)` and records its wall time under `name`; returns what it
-- returns. An error goes on to the caller, unrecorded.
function Perf.timed<A..., R...>(state: State, name: string, fn: (A...) -> R..., ...: A...): R...
	local started = state.clock()
	local function done(...: R...): R...
		Perf.add(state, name, state.clock() - started)
		return ...
	end
	return done(fn(...))
end

-- Runs one callback `fn(...)` and records its wall time under "cb.<hook>" and
-- its Lua clock under "cb.<hook>.lua"; returns what it returns.
function Perf.call<A..., R...>(state: State, hook: string, fn: (A...) -> R..., ...: A...): R...
	local wall, lua = state.clock(), state.cpu()
	local function done(...: R...): R...
		Perf.add(state, "cb." .. hook, state.clock() - wall)
		Perf.add(state, "cb." .. hook .. ".lua", (state.cpu() - lua) * 1000)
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

-- The line of a poll that took `took` ms, when it took SLOW_MS or more and no
-- such line came in the last SLOW_EVERY_MS; else nil.
function Perf.slow(state: State, took: number): string?
	local now = state.clock()
	if took < Perf.SLOW_MS or now - state.slow_at < Perf.SLOW_EVERY_MS then
		return nil
	end
	state.slow_at = now
	return string.format("%d ms: %s", took, table.concat(state.parts, ", "))
end

return Perf
