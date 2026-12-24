--!strict
-- The panes of this machine's session daemon, as the host half lists them (kv
-- `daemon_panes_v1`; only the host half that runs in the daemon writes it, not
-- the one of a window without a daemon), and whether a window shows any.
--
-- A window can lose its daemon, or open while the daemon does not answer. It
-- then lists no panes, and after three minutes only those it runs itself, and
-- Tern's host list calls this machine "connected" all the same. Such a window
-- must take no daemon pane it cannot list for a closed one. Its own panes have
-- ids of another range, so one shared id proves that it is attached.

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

-- Whether the daemon's list `raw` holds `pane`: it is not closed, also when a
-- window cannot show it.
function Daemon.holds(raw: any, pane: number): boolean
	return type(raw) == "table" and type(raw.panes) == "table" and table.find(raw.panes, pane) ~= nil
end

-- What one window knows across its polls: when it began to list panes (again),
-- the last list it read, and whether it was away at the last look.
export type Look = { since: number?, raw: any, away: boolean? }

-- One poll's look, for a window that shows the panes in `shown` (by id): since
-- when it watches, and the daemon's panes while it shows none of them, else
-- nil. Nil without a list, too: a phone has no daemon, and an older host half
-- writes none. A failed read (`ok` false) takes the last list.
function Daemon.look(look: Look, ok: boolean, raw: any, shown: { [number]: any }, now: number): (number, { [number]: boolean }?)
	if ok then look.raw = raw end
	local away: { [number]: boolean }? = nil
	if type(look.raw) == "table" and type(look.raw.panes) == "table" then
		local panes: { [number]: boolean } = {}
		away = panes
		for _, pane in look.raw.panes do
			if shown[pane] ~= nil then
				away = nil
				break
			end
			panes[pane] = true
		end
	end
	if look.since == nil or (look.away and away == nil) then look.since = now end
	look.away = away ~= nil
	return look.since :: number, away
end

return Daemon
