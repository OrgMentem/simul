--!strict
-- Run with: luau tests/registry.test.luau
-- The roster registry's drop rules (lib/registry.luau): a roster leaves
-- `roster_blocks` only when a window reported its pane closed or when
-- `tern.pane.list()` listed it and no longer does; the windows' reports are
-- bounded and pruned.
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
	local keep, listed = Registry.keep(false, true, nil, OPENED)
	check("a listed pane stays and counts as listed", keep and listed)
end

do
	-- The user's daemon after a reload: the pane is never listed. 0.51.1 dropped
	-- such a roster 30 s after its init; it now stays for good.
	local keep, listed = Registry.keep(false, false, nil, OPENED)
	check("a never-listed pane with no report stays", keep and not listed)
end

do
	local keep = Registry.keep(false, false, OPENED + 5, OPENED)
	check("a never-listed pane reported closed drops", not keep)
end

do
	local keep = Registry.keep(false, false, OPENED, OPENED)
	check("a report in the init's second drops", not keep)
end

do
	-- A report written before the block's init (a reload ran init again with
	-- the pane in place) is no evidence against it.
	local keep, listed = Registry.keep(false, false, OPENED - 1, OPENED)
	check("a report older than the init is ignored", keep and not listed)
end

do
	local keep, listed = Registry.keep(true, false, nil, OPENED)
	check("a pane listed before and not now drops (0.51.1)", not keep and listed)
end

do
	local keep = Registry.keep(true, true, OPENED + 5, OPENED)
	check("a listed pane stays despite a report", keep)
end

-- Reports ---------------------------------------------------------------------

do
	local value = Registry.note(nil, 7, 2000)
	check("a first report is stored", value ~= nil and value.schema == C.SCHEMA and #value.panes == 1 and value.panes[1].pane == 7 and value.panes[1].at == 2000)
	check("a pane reported already writes nothing", Registry.note(value, 7, 2010) == nil)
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
	check("report writes the window's key", Registry.report(kv, "", 7, 4000) and store["roster_closed_v1:main"] ~= nil)
	check("report of a noted pane writes nothing", not Registry.report(kv, nil, 7, 4001))
	check("report of window 2 uses its key", Registry.report(kv, "2", 9, 4002) and store["roster_closed_v1:2"] ~= nil)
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
	check("report gives up when kv cannot be read", not Registry.report(failing, "", 11, 4003))
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
