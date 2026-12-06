--!strict
-- The roster's slow renders, for the log: a view hook that takes SLOW_MS or
-- more, or a key whose render ends SLOW_MS or more after the key came, logs
-- one line with the parts of that render (what came before the view, the
-- body and the view it drew, the new-agent form, the rest). A key's render
-- logs at most once a second, any other at most once per EVERY_MS. The
-- window half logs its slow polls the same way (lib/perf.luau). The roster
-- runs in the host VM, so its lines are in tern-daemon.log.

local Slow = {}

Slow.SLOW_MS = 40
Slow.EVERY_MS = 60000
Slow.KEY_EVERY_MS = 1000

local parts: { string } = {}
local started = 0
local mark = 0
local key_at: number? = nil
local key_name: string? = nil
local last = -math.huge
local last_key = -math.huge

-- A key came (the block's key hook): its render counts from here.
function Slow.key(now: number, name: string?)
	key_at, key_name = now, name
end

-- The view hook starts.
function Slow.start(now: number)
	started, mark = now, now
	table.clear(parts)
end

-- One part of the render ends: the time since the last mark, under `name`.
function Slow.mark(now: number, name: string)
	table.insert(parts, string.format("%s %.1f", name, now - mark))
	mark = now
end

-- The view hook ends: the line due, or nil.
function Slow.finish(now: number): string?
	local took = now - started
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
