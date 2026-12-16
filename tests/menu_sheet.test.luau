--!strict
-- Run with: luau tests/menu_sheet.test.luau
-- A small pane's Run… and Copy… sheets (lib/menu_sheet.luau): the menu's
-- row opens the group the last render recorded, a row runs its entry's act
-- and closes the sheet, and a tap outside or Esc closes it.
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local Menus = require("../lib/menus")
local Sheet = require("../lib/menu_sheet")
local T = require("./helpers/check")
local check = T.check

local ui: any = { settings_cols = 50, settings_rows = 40 }
local ran: { string } = {}
local function run(a: string, v: string?) table.insert(ran, a .. "=" .. tostring(v)) end
local function rows(layer: any): { any }
	return Fake.all(layer, function(n: any): boolean
		return type(n.p) == "table" and type(n.p.class) == "string" and string.find(n.p.class, "msh-row", 1, true) ~= nil
	end)
end

local agent: any = { pane = 7, title = "Close the books", lane = "idle", state = "idle", cwd = "/work/ledger", project = "ledger", text = "done" }
local runs = {
	{ id = "layer-act=run|/work/ledger|docs|mrun", label = "Run docs", icon = "play", detail = "zensical serve" },
	{ id = "layer-act=run|/work/ledger|test|mrun", label = "Run test", icon = "play", detail = "pnpm test" },
}
Sheet.frame()
local menu = Menus.agent(agent, "agents", 0, nil, nil, { narrow = true }, nil, runs) or {}
local run_row, copy_row
for _, e in menu do
	if type(e) == "table" and e.label == "Run…" then run_row = e end
	if type(e) == "table" and e.label == "Copy…" then copy_row = e end
end
check("the menu has a Run… and a Copy… row", run_row ~= nil and copy_row ~= nil)

check("no sheet before a row opens one", Sheet.layer({ ui = ui }) == nil)
local key = string.sub(run_row.id, #"menu-sheet=" + 1)
-- The act lands while the next render builds: the previous render's group.
Sheet.frame()
check("menu-sheet is the sheet's act", Sheet.act(ui, "menu-sheet", key, run))
do
	local layer = Sheet.layer({ ui = ui })
	local all = if layer ~= nil then rows(layer) else {}
	check("the Run sheet lists the runs with their commands", #all == 2 and Fake.all(layer, function(n: any) return n.p.text == "pnpm test" end)[1] ~= nil)
	local overlay = Fake.all(layer, function(n: any): boolean return n.k == "overlay" end)[1]
	check("a bottom drawer on a phone; a tap outside closes it", overlay ~= nil and overlay.p.side == "bottom" and overlay.p.actions.outside == "menu-sheet-close")
	check("a row's tap picks it by place", all[2] ~= nil and all[2].p.actions.click == "menu-sheet-go=2")
end
Sheet.act(ui, "menu-sheet-go", "2", run)
check("a row runs its entry's act, split as Tern splits it, and closes the sheet",
	table.concat(ran, " ") == "layer-act=run|/work/ledger|test|mrun" and Sheet.layer({ ui = ui }) == nil, table.concat(ran, " "))

Sheet.act(ui, "menu-sheet", string.sub(copy_row.id, #"menu-sheet=" + 1), run)
Sheet.act(ui, "menu-sheet-go", "2", run)
check("the Copy sheet's second row copies the last message", ran[2] == "copy-text=7", ran[2])

-- The held part's copy goes in the sheet too (user, 2026-12-16), as the
-- text the part shows; Tern's own row stays, hidden, so Tern adds no bare Copy.
do
	Sheet.frame()
	local m = Menus.agent(agent, "agents", 0, nil, nil, { narrow = true, noun = "card" }, nil, runs) or {}
	local head = { p = { key = "main", actions = { menu = m } }, c = {
		{ p = { text = "LEDGER: Close the books" } }, { k = "icon", p = { name = "x" } }, { p = { text = "3" } } } }
	Menus.label_parts({ head }, m)
	local own = head.p.actions.menu
	local tern_row, sheet_row
	for _, e in own do
		if type(e) == "table" and e.id == "copy" then tern_row = e end
		if type(e) == "table" and e.label == "Copy…" then sheet_row = e end
	end
	check("the header's menu keeps Tern's copy row hidden", tern_row ~= nil and tern_row.hidden == true)
	check("the card's own menu is not changed", (function(): boolean
		for _, e in m do if type(e) == "table" and e.id == "copy" then return e.hidden ~= true end end
		return false
	end)())
	ran = {}
	Sheet.act(ui, "menu-sheet", string.sub(sheet_row.id, #"menu-sheet=" + 1), run)
	local labels: { string } = {}
	for _, r in rows(Sheet.layer({ ui = ui })) do
		for _, n in Fake.all(r, function(n: any) return n.p.class == "cpx-l" end) do table.insert(labels, n.p.text) end
	end
	check("the header's Copy… sheet ends with Copy header text", table.concat(labels, ", ") == "Copy path, Copy last message, Copy header text", table.concat(labels, ", "))
	Sheet.act(ui, "menu-sheet-go", "3", run)
	check("it copies the text the header shows", ran[1] == "copy-raw=LEDGER: Close the books 3", ran[1])
	local mac = Menus.agent(agent, "agents", 0, nil, nil, nil, nil, runs) or {}
	check("a Mac menu has no sheet, so nothing changes", Menus.held(mac, { head }, "Copy header text", "main") == mac)
end

Sheet.frame()
Sheet.frame()
Sheet.act(ui, "menu-sheet", key, run)
check("a group two renders old opens nothing", Sheet.layer({ ui = ui }) == nil)
Sheet.frame()
Menus.agent(agent, "agents", 0, nil, nil, { narrow = true }, nil, runs)
Sheet.act(ui, "menu-sheet", key, run)
check("Esc closes it", Sheet.key(ui, { name = "escape" }) and Sheet.layer({ ui = ui }) == nil and not Sheet.key(ui, { name = "escape" }))
check("other acts are not the sheet's", not Sheet.act(ui, "effort-open", "7", run))

T.done()
