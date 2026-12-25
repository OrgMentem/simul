--!strict
-- Whether a pane that a list lacks is really gone, so what waits for its agent
-- may end (held text, a form's unsent answers). One list without it proves
-- nothing: a window's first list can be partial, the pane can show in another
-- window, and a restart drops the old pane before it records the new one.

local Daemon = require("./daemon_panes")

local Gone = {}

-- Absent this long, a pane that the session daemon does not hold is gone.
Gone.GRACE_S = 20
-- Absent this long, it is gone whatever the daemon holds: a shell keeps the
-- pane of an omp that exited, and a kv record can outlive its daemon.
Gone.LIMIT_S = 300

-- When each pane was first missing from a list, by pane.
export type Absent = { [number]: number }

-- Forgets the panes `list` shows again.
function Gone.seen(absent: Absent, list: any)
	for _, agent in list.agents do absent[agent.pane] = nil end
end

-- Whether `pane`, missing from `list` at `now`, is gone.
function Gone.is(absent: Absent, list: any, pane: number, now: number, api: any): boolean
	local since = absent[pane] or now
	absent[pane] = since
	if now - since >= Gone.LIMIT_S then return true end
	if now - since < Gone.GRACE_S then return false end
	local ok, raw = pcall(api.kv.get, Daemon.KEY)
	if ok and Daemon.holds(raw, pane) then return false end
	-- An empty list alone says nothing; the daemon's own list does.
	return #list.agents > 0 or (ok and type(raw) == "table")
end

return Gone
