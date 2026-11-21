--!strict
-- Run with: luau tests/layer_views.test.luau
-- Each layer's view (lib/layer_views.luau) and its sheet (lib/v_layer_sheet.luau):
-- where each fact shows (its slots), the layers' order, your choice over the
-- layer's suggestion, bad values refused and dropped on restore, and the
-- button, the pen, back, close and Esc between the chips and a sheet.
local Fake = require("./helpers/fake_ui")
local LayerViews = require("../lib/layer_views")
local Sheet = require("../lib/v_layer_sheet")
local U = require("../lib/ui")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local tracker = { id = "tracker", place = "row", own_rows = false, view = { shape = "table", facts = { "open", "p0" } } }
local git = { id = "git", place = "row", own_rows = false, view = { shape = "list", facts = { "branch", "changed", "push" } } }
local agents = { id = "agents", place = "row", own_rows = true, view = { shape = "list", facts = { "needs", "working", "idle" } } }
local repos = { id = "repos", place = "cards", own_rows = false, view = { shape = "list" } }
local ALL = { "list", "table", "bars" }
local function list(t: { string }): string return table.concat(t, ",") end

do
	local ui: any = {}
	local s = LayerViews.slots(ui, tracker)
	check("a layer's own facts make its row; nothing is in the header", list(s.row) == "open,p0" and #s.head == 0 and not s.mine)
	check("git starts in a row like any other layer", list(LayerViews.slots(ui, git).row) == "branch,changed,push" and #LayerViews.slots(ui, git).head == 0)
	check("a layer with lines of its own has them in its row", list(LayerViews.slots(ui, agents).row) == LayerViews.LINES)
	check("a provider with no facts of its own shows its bits as one fact", list(LayerViews.slots(ui, { id = "x", place = "row", view = {} }).row) == LayerViews.OWN)
	check("a provider's view.head is its header's default", list(LayerViews.slots(ui, { id = "x", place = "row", view = { facts = { "a", "b" }, head = { "b" } } }).head) == "b")
	check("view.place line: its facts in the header and no row", (function()
		local line = LayerViews.slots(ui, { id = "x", place = "row", view = { facts = { "a", "b" }, place = "line" } })
		return list(line.head) == "a,b" and #line.row == 0
	end)())
	check("view.place line with view.head: that header, and no row", (function()
		local line = LayerViews.slots(ui, { id = "x", place = "row", view = { facts = { "a", "b" }, head = { "b" }, place = "line" } })
		return list(line.head) == "b" and #line.row == 0
	end)())
	check("view.place off: nothing on project cards", (function()
		local off = LayerViews.slots(ui, { id = "x", place = "row", view = { facts = { "a" }, place = "off" } })
		return #off.head == 0 and #off.row == 0
	end)())
	check("repos has no slots", #LayerViews.slots(ui, repos).head == 0 and #LayerViews.slots(ui, repos).row == 0)
	check("a fact can be in the header and the row at once", LayerViews.set(ui, "git", "head", "changed,push") and list(LayerViews.slots(ui, git).head) == "changed,push"
		and list(LayerViews.slots(ui, git).row) == "branch,changed,push" and LayerViews.slots(ui, git).mine)
	check("an emptied slot stays empty", LayerViews.set(ui, "git", "row", "") and #LayerViews.slots(ui, git).row == 0)
	check("a slot of five facts, or with a bad id, is refused and keeps what it had",
		not LayerViews.set(ui, "git", "head", "a,b,c,d,e") and not LayerViews.set(ui, "git", "head", "?") and list(LayerViews.slots(ui, git).head) == "changed,push")
	check("a layer's lines do not count among the four", LayerViews.set(ui, "agents", "row", "-lines,needs,working,idle,x") and #LayerViews.slots(ui, agents).row == 5)
	check("a saved slot obeys the same limits", (LayerViews.read({ git = { head = { "a", "b", "c", "d", "e" } } }) :: any) == nil
		and #((LayerViews.read({ agents = { row = { "-lines", "a", "b", "c", "d" } } }) :: any).agents.row) == 5)
	check("an emptied mark only alone, and no unknown mark", not LayerViews.set(ui, "git", "head", "-none,branch") and not LayerViews.set(ui, "git", "head", "-x")
		and (LayerViews.read({ git = { head = { "-none" } } }) :: any).git.head[1] == "-none")
	check("an option's value counts characters, not bytes", LayerViews.set(ui, "omp", "opt", "lang=日本語設定") and not LayerViews.set(ui, "omp", "opt", "lang=" .. string.rep("x", 13)))
	check("reset gives the layer's own back", LayerViews.set(ui, "git", "reset", "slots") and #LayerViews.slots(ui, git).head == 0 and list(LayerViews.slots(ui, git).row) == "branch,changed,push")
	check("a choice lies over the card's suggestion", LayerViews.set(ui, "tracker", "shape", "bars") and LayerViews.view(ui, tracker, ALL).shape == "bars")
	check("a shape the layer's values do not allow falls back to a list", LayerViews.view(ui, tracker, { "list" }).shape == "list")
	check("bad values are refused and change nothing", not LayerViews.set(ui, "tracker", "shape", "pie") and not LayerViews.set(ui, "tracker", "span", "2")
		and not LayerViews.set(ui, "tracker", "place", "row") and LayerViews.view(ui, tracker, ALL).shape == "bars")
end

do
	-- One order of the layers.
	local ui: any = {}
	local ids = { "agents", "history", "git", "tracker", "forge" }
	check("no order: the layers' own", list(LayerViews.ordered(ui, ids)) == "agents,history,git,tracker,forge")
	local up = LayerViews.moved(ids, "tracker", -1) :: string
	check("Earlier swaps a layer with the one before it", up == "agents,history,tracker,git,forge")
	check("the first cannot go earlier, the last not later", LayerViews.moved(ids, "agents", -1) == nil and LayerViews.moved(ids, "forge", 1) == nil)
	LayerViews.set(ui, "tracker", "order", up)
	check("your order holds; a layer it does not name comes after, in its own order",
		list(LayerViews.ordered(ui, { "agents", "history", "git", "tracker", "forge", "repos" })) == "agents,history,tracker,git,forge,repos")
	check("a layer that is gone drops out of the order", list(LayerViews.ordered(ui, { "git", "forge" })) == "git,forge")
	check("a saved order reads back; junk reads as nil", list(LayerViews.read_order({ "git", "Bad id", "forge" }) :: { string }) == "git,forge" and LayerViews.read_order("x") == nil)
end

do
	-- What a roster saved before 0.196.0: one place per layer.
	local read = LayerViews.read({ git = { place = "head" }, tracker = { place = "off", shape = "pie", span = 9 }, forge = { place = "line" }, x = { place = "row" }, junk = "x", [3] = { place = "row" } }) :: any
	local ui: any = { layer_views = read }
	check("an old place beside the name keeps git's facts there and no row", list(LayerViews.slots(ui, git).head) == "branch,changed,push" and #LayerViews.slots(ui, git).row == 0)
	check("an old off shows nothing", #LayerViews.slots(ui, tracker).head == 0 and #LayerViews.slots(ui, tracker).row == 0)
	check("an old header line puts the layer's facts in the header", list(LayerViews.slots(ui, { id = "forge", place = "row", view = { facts = { "pr", "is" } } }).head) == "pr,is")
	check("an old agents widget keeps what needs you and what works", list(LayerViews.slots({ layer_views = { agents = { place = "line" } } }, agents).head) == "needs,working")
	check("an old row holds over a provider that suggests the header line",
		list(LayerViews.slots(ui, { id = "x", place = "row", view = { facts = { "a" }, place = "line" } }).row) == "a")
	check("a saved value keeps only known fields", read.tracker.shape == nil and read.tracker.span == nil and read.junk == nil and read[3] == nil)
	check("a slot you set keeps the old place's other slot", LayerViews.set(ui, "git", "row", "branch") and list(LayerViews.slots(ui, git).head) == "branch,changed,push"
		and list(LayerViews.slots(ui, git).row) == "branch")
	check("both set: the old place no longer counts", LayerViews.set(ui, "git", "head", "changed") and list(LayerViews.slots(ui, git).head) == "changed")
	check("reset gives the layer's own back, not the old place", LayerViews.set(ui, "git", "reset", "slots") and #LayerViews.slots(ui, git).head == 0)
	check("nothing worth keeping reads as nil", LayerViews.read({ a = { shape = "pie" } }) == nil and LayerViews.read("x") == nil)
end

do
	local mac: any = { settings_cols = 160, settings_rows = 48 }
	check("the button opens and closes the chips", Sheet.act(mac, "layers", "toggle") == nil and mac.layers_open == true and (Sheet.act(mac, "layers", "toggle") == nil and mac.layers_open == nil))
	Sheet.act(mac, "layers", "toggle")
	check("on the Mac a pen turns the chips into that layer's sheet, and names it for the scroll", Sheet.act(mac, "layer-edit", "tracker") == "tracker" and mac.layer_edit == "tracker" and mac.layers_open == true)
	check("a choice in the open sheet is stored and scrolls its card", Sheet.act(mac, "layer-view", "tracker:shape:table") == "tracker" and mac.layer_views.tracker.shape == "table")
	check("a choice for another layer scrolls nothing", Sheet.act(mac, "layer-view", "git:head:changed") == nil and mac.layer_views.git.head[1] == "changed")
	check("a malformed choice is ignored", Sheet.act(mac, "layer-view", "tracker:shape") == nil and Sheet.act(mac, "layer-view", "tracker:shape:pie") == nil and mac.layer_views.tracker.shape == "table")
	check("Esc goes back to the chips, then closes them", Sheet.escape(mac) and mac.layer_edit == nil and mac.layers_open == true and Sheet.escape(mac) and mac.layers_open == nil and not Sheet.escape(mac))
	Sheet.act(mac, "layers", "toggle")
	Sheet.act(mac, "layer-edit", "git")
	check("‹ goes back to the chips; × closes all", (Sheet.act(mac, "layer-edit", "back") == nil and mac.layer_edit == nil and mac.layers_open == true)
		and (Sheet.act(mac, "layer-edit", "git") ~= nil and Sheet.act(mac, "layer-edit", "close") == nil and mac.layers_open == nil and mac.layer_edit == nil))

	local phone: any = { settings_cols = 48, settings_rows = 51 }
	Sheet.act(phone, "layers", "toggle")
	check("on a phone a pen drops the chips and docks the sheet", Sheet.act(phone, "layer-edit", "tracker") == "tracker" and phone.layers_open == nil)
	check("the sheet's ‹ raises the chips again", Sheet.act(phone, "layer-edit", "back") == nil and phone.layers_open == true and phone.layer_edit == nil)
	Sheet.act(phone, "layer-edit", "tracker")
	check("Esc closes a phone's sheet outright", Sheet.escape(phone) and phone.layer_edit == nil and phone.layers_open == nil)
end

do
	-- The phone's floating button and docked sheet, drawn from a view context.
	local layers = { git = {}, forge = {}, repos = {}, providers = {}, have = { forge = false } }
	local function ctx(ui: any): any
		ui.view = "projects"
		return { ui = ui, settings = {}, logos = {}, layers = layers, now = 0, list = nil, past = {} }
	end
	local phone = ctx({ settings_cols = 48, settings_rows = 51, layers = { git = true } })
	local nodes = Sheet.floating(phone)
	local root = U.div("app", nodes, "app")
	local button = Fake.by_key(root, "button") :: Fake.Node
	check("a phone gets the floating button, counting agents, history and git", button ~= nil and Fake.act(button) == "layers=toggle" and Fake.text(button):find("3", 1, true) ~= nil)
	check("the Mac draws nothing until its top row's button raises the chips", #Sheet.floating(ctx({ settings_cols = 160, settings_rows = 48 })) == 0)
	check("no floating button outside the projects view", (function()
		local c = ctx({ settings_cols = 48, settings_rows = 51 })
		c.ui.view = "agents"
		return #Sheet.floating(c) == 0
	end)())
	phone.ui.layers_open = true
	root = U.div("app", Sheet.floating(phone), "app")
	local git_chip = Fake.by_key(root, "git") :: Fake.Node
	local forge_chip = Fake.by_key(root, "repos") :: Fake.Node
	check("an on chip has a switch and a pen; an off chip only its switch",
		Fake.act(Fake.by_key(git_chip, "t") :: Fake.Node) == "layer=git" and Fake.act(Fake.by_key(git_chip, "e") :: Fake.Node) == "layer-edit=git"
			and Fake.by_key(forge_chip, "e") == nil)
	check("a scrim behind the chips closes them", Fake.act(Fake.by_key(root, "lfab-bg") :: Fake.Node) == "layers=close")

	-- The Mac: the chips in a column on the right, in the layers' order.
	local mac = ctx({ settings_cols = 160, settings_rows = 48, layers = { git = true }, layers_open = true })
	local side = U.div("app", Sheet.floating(mac), "app")
	check("on the Mac the raised chips stand in a side column, with no scrim", Fake.by_key(side, "lside") ~= nil and Fake.by_key(side, "git") ~= nil and Fake.by_key(side, "lfab-bg") == nil)
	check("Reorder sits under the chips", Fake.act(Fake.by_key(side, "Reorder") :: Fake.Node) == "layers=reorder")
	Sheet.act(mac.ui, "layers", "reorder")
	side = U.div("app", Sheet.floating(mac), "app")
	local git_row = Fake.by_key(side, "git") :: Fake.Node
	check("in reorder mode each chip keeps its switch and pen and gets ↑ and ↓ beside it",
		Fake.by_key(git_row, "t") ~= nil and Fake.act(Fake.by_key(git_row, "Up") :: Fake.Node) == "layer-view=git:order:agents,git,history,health,context,repos"
			and Fake.act(Fake.by_key(git_row, "Down") :: Fake.Node) == "layer-view=git:order:agents,history,health,git,context,repos")
	check("the first chip cannot go up, the last not down",
		Fake.act(Fake.by_key(Fake.by_key(side, "agents") :: Fake.Node, "Up") :: Fake.Node) == nil and Fake.act(Fake.by_key(Fake.by_key(side, "repos") :: Fake.Node, "Down") :: Fake.Node) == nil)
	check("Done ends reorder mode and keeps the chips up", Fake.act(Fake.by_key(side, "Reorder") :: Fake.Node) == "layers=done" and Sheet.act(mac.ui, "layers", "done") == nil
		and mac.ui.layers_reorder == nil and mac.ui.layers_open == true)
	Sheet.act(mac.ui, "layers", "reorder")
	check("Esc ends reorder mode before it closes the chips", Sheet.escape(mac.ui) and mac.ui.layers_reorder == nil and mac.ui.layers_open == true)
	Sheet.act(mac.ui, "layers", "reorder")
	check("closing the chips ends reorder mode", Sheet.act(mac.ui, "layers", "close") == nil and mac.ui.layers_reorder == nil)
end

if failures > 0 then
	error(tostring(failures) .. " check(s) failed")
end
print("all layer views tests passed")
