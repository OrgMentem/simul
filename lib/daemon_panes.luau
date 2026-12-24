--!strict
-- The panes of this machine's session daemon, as the host half lists them (kv
-- `daemon_panes_v1`; only the host half that runs in the daemon writes it, not
-- the one of a window without a daemon), and whether a window shows any.
--
-- A window can lose its daemon, or open while the daemon does not answer. It
-- then lists no panes, and after three minutes only those it runs itself, and
-- Tern's host list calls this machine "connected" all the same. Such a window
-- must take no pane it cannot list for a closed one. Its own panes have ids of
-- another range than the daemon's, so one shared id proves that it is attached.

local Kv = require("./kv")

local Daemon = {}

Daemon.KEY = "daemon_panes_v1"

local written: { number }? = nil

-- Writes the daemon's `panes` when they are others than last time.
function Daemon.publish(api: any, panes: { [number]: boolean })
	local ids: { number } = {}
	for pane in panes do
		table.insert(ids, pane)
	end
	table.sort(ids)
	if written ~= nil and Kv.equal(written, ids) then return end
	Kv.set(api, Daemon.KEY, { panes = api.json.array(ids) })
	written = ids
end

-- The next `publish` writes in any case: another VM may have written since.
function Daemon.reset()
	written = nil
end

-- Whether a window that shows the panes in `shown` (by id) is attached to the
-- daemon that wrote `raw`. True without a list: a phone has no daemon, and an
-- older host half writes none.
function Daemon.attached(raw: any, shown: { [number]: any }): boolean
	if type(raw) ~= "table" or type(raw.panes) ~= "table" then return true end
	for _, pane in raw.panes do
		if shown[pane] ~= nil then return true end
	end
	return false
end

return Daemon
