--!strict
-- Run with: luau tests/registry.test.luau
-- The roster registry's drop rules (lib/registry.luau): a roster leaves
-- `roster_blocks` only when a window reported its pane closed; the windows'
-- reports are bounded, pruned and refreshed after REFRESH_S.
local C = require("../lib/contracts")
local Registry = require("../lib/registry")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local OPENED = 1000

-- Drop rules ------------------------------------------------------------------

do
	check("a listed pane stays", Registry.keep(true, nil, OPENED))
	check("a listed pane stays despite a report", Registry.keep(true, OPENED + 5, OPENED))
end

do
	-- The user's daemon: the host's list leaves a live roster's pane out, also
	-- after it showed it (2026-11-06). Absence alone keeps the roster.
	check("an unlisted pane with no report stays", Registry.keep(false, nil, OPENED))
end

do
	check("an unlisted pane reported closed drops", not Registry.keep(false, OPENED + 5, OPENED))
	check("a report in the init's second drops", not Registry.keep(false, OPENED, OPENED))
	-- A report written before the block's init (a reload ran init again with
	-- the pane in place) is no evidence against it.
	check("a report older than the init is ignored", Registry.keep(false, OPENED - 1, OPENED))
end

-- Reports ---------------------------------------------------------------------

do
	local value = Registry.note(nil, 7, 2000)
	check("a first report is stored", value ~= nil and value.schema == C.SCHEMA and #value.panes == 1 and value.panes[1].pane == 7 and value.panes[1].at == 2000)
	check("a pane reported less than REFRESH_S ago writes nothing", Registry.note(value, 7, 2000 + Registry.REFRESH_S - 1) == nil)
	local again = Registry.note(value, 7, 2000 + Registry.REFRESH_S)
	check("an older report of the pane gets the new time (a close after a reload counts)", again ~= nil and #again.panes == 1 and again.panes[1].at == 2000 + Registry.REFRESH_S)
	local more = Registry.note(value, 9, 2010)
	check("a second pane is appended", more ~= nil and #more.panes == 2 and more.panes[2].pane == 9)
end

do
	local value = Registry.note(nil, 7, 2000)
	local later = Registry.note(value, 9, 2000 + Registry.KEEP_S + 1)
	check("old reports are pruned", later ~= nil and #later.panes == 1 and later.panes[1].pane == 9)
end

do
	local value: any = nil
	for pane = 1, Registry.MAX + 4 do
		value = Registry.note(value, pane, 3000)
	end
	check("reports are capped at MAX", #value.panes == Registry.MAX, tostring(#value.panes))
	check("the newest reports are kept", value.panes[1].pane == 5 and value.panes[Registry.MAX].pane == Registry.MAX + 4)
end

do
	check("a value of another schema reads as none", #Registry.read({ schema = 1, panes = { { pane = 7, at = 1 } } }) == 0)
	check("malformed entries are skipped", #Registry.read({ schema = C.SCHEMA, panes = { { pane = "7", at = 1 }, 5, { pane = 8, at = 2 } } }) == 1)
	check("a non-table reads as none", #Registry.read("x") == 0)
end

do
	local store: { [string]: any } = {}
	local kv = {
		get = function(key: string): any
			return store[key]
		end,
		set = function(key: string, value: any)
			store[key] = value
		end,
	}
	local api = { kv = kv }
	check("report writes the window's key", Registry.report(api, "", 7, 4000) and store["roster_closed_v1:main"] ~= nil)
	check("report of a noted pane writes nothing", not Registry.report(api, nil, 7, 4001))
	check("report of window 2 uses its key", Registry.report(api, "2", 9, 4002) and store["roster_closed_v1:2"] ~= nil)
	store["roster_closed_v1:3"] = { schema = C.SCHEMA, panes = { { pane = 7, at = 4100 } } }
	local closed = Registry.closed(kv.get)
	check("closed merges the windows' reports", closed[7] == 4100 and closed[9] == 4002 and closed[8] == nil)
	local broken = Registry.closed(function(_key: string): any
		error("kv down")
	end)
	check("a failing read gives no reports", next(broken) == nil)
	local failing = {
		get = function(_key: string): any
			error("kv down")
		end,
		set = kv.set,
	}
	check("report gives up when kv cannot be read", not Registry.report({ kv = failing }, "", 11, 4003))
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
