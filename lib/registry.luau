--!strict
-- Which roster blocks stay in the registry (kv `roster_blocks`, written by
-- `publish_blocks` in roster.luau), and the windows' reports of roster panes
-- that closed (kv `Contracts.closed_key`).
--
-- A roster leaves the registry only on evidence that its pane closed: a
-- window saw `pane_closed` for it, or `tern.pane.list()` listed the pane and
-- no longer does. Absence from `tern.pane.list()` alone is no evidence: in
-- the user's Tern on 2026-11-05 (a daemon of 29 October under app 0.9.12) the
-- host half's list never showed the roster's block pane after a plugin
-- reload, so 0.51.1 dropped the live roster 30 s after the reload, no window
-- served it, and it showed its last list for good.

local C = require("./contracts")

local Registry = {}

-- A report is kept this many seconds; the block reads the reports every 2 s
-- while a roster's pane has not been listed.
Registry.KEEP_S = 600
-- The most reports one window keeps (the newest).
Registry.MAX = 16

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
-- `pane` is reported already (nothing to write).
function Registry.note(raw: any, pane: number, now: number): any
	local kept: { Report } = {}
	for _, report in Registry.read(raw) do
		if report.pane == pane then
			return nil
		end
		if now - report.at <= Registry.KEEP_S then
			table.insert(kept, report)
		end
	end
	table.insert(kept, { pane = pane, at = now })
	while #kept > Registry.MAX do
		table.remove(kept, 1)
	end
	return { schema = C.SCHEMA, panes = kept }
end

-- Notes in kv that the roster `pane` closed; `kv` is `tern.kv`. True when it
-- wrote a new report.
function Registry.report(kv: any, window_key: string?, pane: number, now: number): boolean
	local key = C.closed_key(window_key)
	local ok, raw = pcall(kv.get, key)
	if not ok then
		return false
	end
	local value = Registry.note(raw, pane, now)
	if value == nil then
		return false
	end
	kv.set(key, value)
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

-- Whether a roster stays in the registry, and whether its pane counts as
-- listed from now on. `listed`: `tern.pane.list()` listed it at some publish
-- since its `init`; `live`: it lists it now; `closed_at`: the newest window
-- report of its pane (nil: none, or not read); `opened_at`: its `init`
-- (`os.time()`). A report from before the `init` is ignored: the block ran
-- `init` after it, so its pane was there (a reload starts the roster afresh).
function Registry.keep(listed: boolean, live: boolean, closed_at: number?, opened_at: number): (boolean, boolean)
	if live then
		return true, true
	end
	if closed_at ~= nil and closed_at >= opened_at then
		return false, listed
	end
	if listed then
		return false, true
	end
	return true, false
end

return Registry
