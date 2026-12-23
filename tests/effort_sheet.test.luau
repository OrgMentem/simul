--!strict
-- Run with: luau tests/effort_sheet.test.luau
-- The thinking level sheet (lib/effort_sheet.luau): a small pane's Effort…
-- row opens it, a row a level with the session's own ticked, a tap on
-- another sets that level through the roster's `effort-set` and closes it,
-- and Esc, a tap outside or an agent that no longer offers Effort closes it.
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local Sheet = require("../lib/effort_sheet")
local T = require("./helpers/check")
local check = T.check

local function agent(extra: { [string]: any }?): any
	local a: { [string]: any } = { pane = 7, state = "idle", omp = {}, effort_configured = "high" }
	for k, v in extra or {} do a[k] = v end
	return a
end

local function rows(layer: any): { any }
	return Fake.all(layer, function(n: any): boolean
		return type(n.p) == "table" and type(n.p.key) == "string" and string.sub(n.p.key, 1, 2) == "r-"
	end)
end

local ui: any = { settings_cols = 50, settings_rows = 40 }
local ran: { string } = {}
local function run(a: string, v: string?) table.insert(ran, a .. "=" .. tostring(v)) end

check("no sheet until Effort… opens it", Sheet.layer({ ui = ui, list = { agents = { agent() } } }) == nil)
check("effort-open is the sheet's act", Sheet.act(ui, "effort-open", "7", run) and #ran == 0)
do
	local layer = Sheet.layer({ ui = ui, list = { agents = { agent() } } })
	local all = if layer ~= nil then rows(layer) else {}
	local keys: { string } = {}
	local on: { string } = {}
	for _, r in all do
		table.insert(keys, r.p.key)
		if string.find(r.p.class, "is-on", 1, true) ~= nil then table.insert(on, r.p.key) end
	end
	check("a row for each level, in omp's order", table.concat(keys, " ") == "r-auto r-off r-low r-medium r-high r-xhigh r-max", table.concat(keys, " "))
	local high = all[5]
	check("the session's level is ticked and takes no tap; the others set theirs",
		table.concat(on, " ") == "r-high" and high.p.actions == nil and all[3].p.actions.click == "effort-go=7:low", table.concat(on, " "))
	local overlay = Fake.all(layer, function(n: any): boolean return n.k == "overlay" end)[1]
	check("a centred card at the phone's size too; a tap outside closes it", overlay ~= nil and overlay.p.anchor == "center" and overlay.p.side == nil and overlay.p.actions.outside == "effort-close=7")
end
Sheet.act(ui, "effort-go", "7:low", run)
check("a level's row runs effort-set and closes the sheet",
	table.concat(ran, " ") == "effort-set=7:low" and Sheet.layer({ ui = ui, list = { agents = { agent() } } }) == nil, table.concat(ran, " "))
Sheet.act(ui, "effort-go", "7:bogus", run)
check("an unknown level runs nothing", #ran == 1)
Sheet.act(ui, "effort-open", "7", run)
check("Esc closes it", Sheet.key(ui, { name = "escape" }) and Sheet.layer({ ui = ui, list = { agents = { agent() } } }) == nil and not Sheet.key(ui, { name = "escape" }))
Sheet.act(ui, "effort-open", "7", run)
local unsaid = agent()
unsaid.effort_configured = nil
check("an agent whose feed no longer says its level closes it", Sheet.layer({ ui = ui, list = { agents = { unsaid } } }) == nil
	and Sheet.layer({ ui = ui, list = { agents = { agent() } } }) == nil)
check("other acts are not the sheet's", not Sheet.act(ui, "compact-open", "7:now", run))

T.done()
