--!strict
-- The roster's slow renders, for the log: a view hook that takes SLOW_MS or
-- more, or a key whose render ends SLOW_MS or more after the key came, logs
-- one line with the parts of that render (what came before the view, the
-- body and the view it drew, the new-agent form, the rest). A key's render
-- logs at most once a second, any other at most once per EVERY_MS. The
-- window half logs its slow polls the same way (lib/perf.luau). The roster
-- runs in the host VM, so its lines are in tern-daemon.log.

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

-- A key came (the block's key hook): its render counts from here.
function Slow.key(name: string?)
	local now = Slow.clock()
	key_at, key_name = now, name
end

-- The view hook starts.
function Slow.start()
	local now = Slow.clock()
	started, mark, timing = now, now, true
	table.clear(parts)
end

-- One part of the render ends: the time since the last mark, under `name`.
function Slow.mark(name: string)
	if not timing then return end
	local now = Slow.clock()
	table.insert(parts, string.format("%s %.1f", name, now - mark))
	mark = now
end

-- The view hook ends: the line due, or nil.
function Slow.finish(): string?
	local now = Slow.clock()
	local took = now - started
	timing = false
	-- A key that drew nothing (Tern took it back) leaves no render to time:
	-- a view long after it is not its render.
	local since = if key_at ~= nil and now - key_at < 2000 then now - key_at else nil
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
	return string.format("%.0f ms%s: %s", took, after, table.concat(parts, ", "))
end

return Slow
