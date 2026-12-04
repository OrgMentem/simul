--!strict
-- Which roster blocks stay in the registry (kv `roster_blocks`, written by
-- `publish_blocks` in roster.luau), and the windows' reports of roster panes
-- that closed (kv `Contracts.closed_key`).
--
-- A roster leaves the registry only when a window reported its pane closed
-- (it saw `pane_closed`, or the pane left the window for 30 s). Absence from
-- `tern.pane.list()` is no evidence, also after the list showed the pane: in
-- the user's Tern (a daemon of 29 October under app 0.9.12) the host half's list
-- does not show a roster's block pane after a plugin reload (2026-11-05:
-- 0.51.1 dropped the live roster 30 s after the reload), and on 2026-11-06 a
-- roster opened at 22:23:40 never got its list: the registry was empty while
-- the pane was live (`tern ls`, `tern inspect`). The rule "listed once, not
-- now" is the one left that drops a live pane, so it is gone.

local C = require("./contracts")
local Kv = require("./kv")

local Registry = {}

-- A report is kept this many seconds; the block reads the reports every 2 s
-- while a roster's pane has not been listed.
Registry.KEEP_S = 600
-- The most reports one window keeps (the newest).
Registry.MAX = 16
-- A pane reported again this many seconds after its report gets a new time,
-- so a close after a reload counts: a report from before the block's `init`
-- is ignored, and the window reports a pane only once otherwise.
Registry.REFRESH_S = 60

export type Report = { pane: number, at: number }

-- The valid reports of a stored value, oldest first.
function Registry.read(raw: any): { Report }
	local out: { Report } = {}
	if type(raw) ~= "table" or raw.schema ~= C.SCHEMA or type(raw.panes) ~= "table" then
		return out
	end
	for _, entry in raw.panes do
		if type(entry) == "table" and type(entry.pane) == "number" and type(entry.at) == "number" then
			table.insert(out, { pane = entry.pane, at = entry.at })
		end
	end
	return out
end

-- The value to store after `pane` closed at `now`: the stored reports
-- without those older than KEEP_S, plus this one, at most MAX. Nil when
-- `pane` was reported less than REFRESH_S ago (nothing to write); an older
-- report of it is replaced.
function Registry.note(raw: any, pane: number, now: number): any
	local kept: { Report } = {}
	for _, report in Registry.read(raw) do
		if report.pane == pane then
			if now - report.at < Registry.REFRESH_S then
				return nil
			end
		elseif now - report.at <= Registry.KEEP_S then
			table.insert(kept, report)
		end
	end
	table.insert(kept, { pane = pane, at = now })
	while #kept > Registry.MAX do
		table.remove(kept, 1)
	end
	return { schema = C.SCHEMA, panes = kept }
end

-- Notes in kv that the roster `pane` closed; `api` is `tern` (its write goes
-- through lib/kv.luau). True when it wrote a new report.
function Registry.report(api: any, window_key: string?, pane: number, now: number): boolean
	local key = C.closed_key(window_key)
	local ok, raw = pcall(api.kv.get, key)
	if not ok then
		return false
	end
	local value = Registry.note(raw, pane, now)
	if value == nil then
		return false
	end
	Kv.set(api, key, value)
	return true
end

-- Every window's reports (`get` is `tern.kv.get`): the newest report time by
-- pane. No key listing exists, so it probes the window names.
function Registry.closed(get: (string) -> any): { [number]: number }
	local out: { [number]: number } = {}
	for _, name in C.WINDOW_NAMES do
		local ok, raw = pcall(get, C.closed_key(name))
		if ok then
			for _, report in Registry.read(raw) do
				local seen = out[report.pane]
				if seen == nil or report.at > seen then
					out[report.pane] = report.at
				end
			end
		end
	end
	return out
end

-- Whether a roster stays in the registry. `live`: `tern.pane.list()` lists
-- its pane now; `closed_at`: the newest window report of its pane (nil: none,
-- or not read); `opened_at`: its `init` (`os.time()`). A report from before
-- the `init` is ignored: the block ran `init` after it, so its pane was there
-- (a reload starts the roster afresh).
function Registry.keep(live: boolean, closed_at: number?, opened_at: number): boolean
	if live then
		return true
	end
	return closed_at == nil or closed_at < opened_at
end

return Registry
