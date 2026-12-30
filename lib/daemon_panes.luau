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
-- when it watches; `away`, the daemon's panes while it shows none of them, else
-- nil; and `held`, all of the daemon's panes, false for one this window shows
-- in a tab, whose agents it therefore lists itself (`simul.track`). Both are
-- nil without a list: a phone has no daemon, and an older host half writes
-- none. A failed read (`ok` false) takes the last list.
function Daemon.look(look: Look, ok: boolean, raw: any, shown: { [number]: any }, now: number): (number, { [number]: boolean }?, { [number]: boolean }?)
	local previous = look.raw
	if ok then look.raw = raw end
	local away: { [number]: boolean }? = nil
	local held: { [number]: boolean }? = nil
	if type(look.raw) == "table" and type(look.raw.panes) == "table" then
		local panes: { [number]: boolean } = {}
		held, away = panes, panes
		for _, pane in look.raw.panes do
			local info = shown[pane]
			if info ~= nil then away = nil end
			panes[pane] = info == nil or info.parked == true
		end
	end
	-- A restart after a long sleep can leave both lists empty before any
	-- pane returns. Start track's ordinary grace once, not on every empty
	-- poll. A window still showing tabs can account for its missing agents.
	local blank = held ~= nil and next(held) == nil and next(shown) == nil
		and type(previous) == "table" and type(previous.panes) == "table" and next(previous.panes) ~= nil
	if look.since == nil or blank or (look.away and away == nil) then look.since = now end
	look.away = away ~= nil
	return look.since :: number, away, held
end

return Daemon
