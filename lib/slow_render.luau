--!strict
-- The roster's slow renders, for the log: a view hook that takes SLOW_MS or
-- more, or a key whose render ends SLOW_MS or more after the key came, logs
-- one line with the parts of that render (what came before the view, the
-- body and the view it drew, the new-agent form, the rest). A key's render
-- logs at most once a second, any other at most once per EVERY_MS. The
-- window half logs its slow polls the same way (lib/perf.luau). The roster
-- runs in the host VM, so its lines are in tern-daemon.log. Its parts are also
-- the steps that the log names when Tern stops a render (lib/step.luau).

local Step = require("./step")

local Slow = {}

-- The clock, in milliseconds: the roster sets `tern.now` (view modules stay
-- free of `tern`, and the Luau CLI runs their tests).
Slow.clock = function(): number
	return os.clock() * 1000
end

Slow.SLOW_MS = 40
Slow.EVERY_MS = 60000
Slow.KEY_EVERY_MS = 1000

local parts: { string } = {}
local started = 0
local timing = false -- between `start` and `finish`: marks outside a view hook count nothing
local mark = 0
local key_at: number? = nil
local key_name: string? = nil
local last = -math.huge
local last_key = -math.huge
-- Sums inside one render (`tally`), in the order they came, and the items
-- (`item`): how many, and the slowest three with their times.
local tallies: { [string]: number } = {}
local tally_order: { string } = {}
local items = 0
local slowest: { { name: string, ms: number } } = {}

-- A key came (the block's key hook): its render counts from here.
function Slow.key(name: string?)
	local now = Slow.clock()
	key_at, key_name = now, name
end

-- The key hook gave the key back to Tern: no render of its own follows.
function Slow.drop_key()
	key_at, key_name = nil, nil
end

-- How long after a key its render starts at most: Tern renders as the key
-- hook returns, so a later render is a timer's or a poll's.
Slow.KEY_WINDOW_MS = 500

-- The view hook starts.
function Slow.start()
	local now = Slow.clock()
	started, mark, timing = now, now, true
	if key_at ~= nil and now - (key_at :: number) > Slow.KEY_WINDOW_MS then
		key_at, key_name = nil, nil
	end
	table.clear(parts)
	table.clear(tallies)
	table.clear(tally_order)
	table.clear(slowest)
	items = 0
	Step.at, Step.over, Step.reached, Step.trail = "render", false, now, parts
end

-- Adds `ms` to the sum `name` of this render.
function Slow.tally(name: string, ms: number)
	if not timing then return end
	if tallies[name] == nil then
		tallies[name] = 0
		table.insert(tally_order, name)
	end
	tallies[name] += ms
end

-- One item drawn (a project card): counts it, and keeps the slowest three.
function Slow.item(name: string, ms: number)
	if not timing then return end
	items += 1
	table.insert(slowest, { name = name, ms = ms })
	table.sort(slowest, function(a, b) return a.ms > b.ms end)
	if #slowest > 3 then table.remove(slowest) end
end

-- One part of the render ends: the time since the last mark, under `name`.
function Slow.mark(name: string)
	if not timing then return end
	local now = Slow.clock()
	table.insert(parts, string.format("%s %.1f", name, now - mark))
	mark = now
	Step.at, Step.over, Step.reached = name, true, now
end

-- The view hook ends: the line due, or nil.
function Slow.finish(): string?
	local now = Slow.clock()
	local took = now - started
	timing = false
	local since = if key_at ~= nil then now - key_at else nil
	local name = key_name
	key_at, key_name = nil, nil
	if math.max(took, since or 0) < Slow.SLOW_MS then return nil end
	if since ~= nil then
		if now - last_key < Slow.KEY_EVERY_MS then return nil end
		last_key = now
	else
		if now - last < Slow.EVERY_MS then return nil end
		last = now
	end
	local after = if since ~= nil then string.format(", %.0f ms after the key %s", since, name or "?") else ""
	local extra: { string } = {}
	for _, n in tally_order do table.insert(extra, string.format("%s %.1f", n, tallies[n])) end
	if items > 0 then
		local top: { string } = {}
		for _, one in slowest do table.insert(top, string.format("%s %.1f", one.name, one.ms)) end
		table.insert(extra, string.format("%d cards, slowest %s", items, table.concat(top, " · ")))
	end
	local tail = if #extra > 0 then " {" .. table.concat(extra, ", ") .. "}" else ""
	return string.format("%.0f ms%s: %s%s", took, after, table.concat(parts, ", "), tail)
end

return Slow
