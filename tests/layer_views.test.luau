--!strict
-- Run with: luau tests/layer_views.test.luau
-- Each layer's view (lib/layer_views.luau) and its sheet (lib/v_layer_sheet.luau):
-- your choice lies over the layer's suggestion, bad values are refused and
-- dropped on restore, and the button, the pen, back, close and Esc move
-- between the chips and a sheet on the Mac and on a phone.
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

local LINE = { "line", "row", "off" }
local tracker = { id = "tracker", place = "line", places = LINE, view = { shape = "table", span = 2, place = "line" } }
local git = { id = "git", place = "head", places = { "head", "row", "off" }, view = { shape = "list", span = 1 } }
local repos = { id = "repos", place = "cards", places = {}, view = { shape = "list", span = 1 } }
local ALL = { "list", "table", "bars" }

do
	local ui: any = {}
	check("the layer's suggestion holds until you choose", LayerViews.place(ui, tracker) == "line" and LayerViews.view(ui, tracker, ALL).shape == "table" and LayerViews.view(ui, tracker, ALL).span == 2)
	check("a layer with no suggested place is a row; git sits beside the name", LayerViews.place(ui, { id = "x", place = "line", places = LINE, view = {} }) == "row" and LayerViews.place(ui, git) == "head")
	check("a choice lies over the suggestion", LayerViews.set(ui, "tracker", "shape", "bars") and LayerViews.set(ui, "tracker", "place", "off") and LayerViews.set(ui, "tracker", "span", "3")
		and LayerViews.view(ui, tracker, ALL).shape == "bars" and LayerViews.view(ui, tracker, ALL).span == 3 and LayerViews.place(ui, tracker) == "off")
	check("a shape the layer's values do not allow falls back to a list", LayerViews.view(ui, tracker, { "list" }).shape == "list")
	check("bad values are refused and change nothing", not LayerViews.set(ui, "tracker", "shape", "pie") and not LayerViews.set(ui, "tracker", "span", "4") and not LayerViews.set(ui, "tracker", "span", "1.5")
		and not LayerViews.set(ui, "tracker", "place", "sideways") and LayerViews.view(ui, tracker, ALL).shape == "bars")
	check("git cannot go on the header line, the others not beside the name", (function()
		ui.layer_views.git = { place = "line" }
		ui.layer_views.tracker = { place = "head" }
		return LayerViews.place(ui, git) == "head" and LayerViews.place(ui, tracker) == "line"
	end)())
	check("repos has no place to choose", #LayerViews.places(repos) == 0 and LayerViews.place(ui, repos) == "cards")
	local read = LayerViews.read({ tracker = { place = "row", shape = "pie", span = 9 }, junk = "x", [3] = { place = "row" }, git = { shape = "table", span = 2.0 } }) :: any
	check("a saved value keeps only known fields", read.tracker.place == "row" and read.tracker.shape == nil and read.tracker.span == nil and read.junk == nil and read[3] == nil and read.git.shape == "table" and read.git.span == 2)
	check("nothing worth keeping reads as nil", LayerViews.read({ a = { shape = "pie" } }) == nil and LayerViews.read("x") == nil)
end

do
	local mac: any = { settings_cols = 160, settings_rows = 48 }
	check("the button opens and closes the chips", Sheet.act(mac, "layers", "toggle") == nil and mac.layers_open == true and (Sheet.act(mac, "layers", "toggle") == nil and mac.layers_open == nil))
	Sheet.act(mac, "layers", "toggle")
	check("on the Mac a pen turns the popover into that layer's sheet, and names it for the scroll", Sheet.act(mac, "layer-edit", "tracker") == "tracker" and mac.layer_edit == "tracker" and mac.layers_open == true)
	check("a choice in the open sheet is stored and scrolls its card", Sheet.act(mac, "layer-view", "tracker:span:2") == "tracker" and mac.layer_views.tracker.span == 2)
	check("a choice for another layer scrolls nothing", Sheet.act(mac, "layer-view", "git:place:row") == nil and mac.layer_views.git.place == "row")
	check("a malformed choice is ignored", Sheet.act(mac, "layer-view", "tracker:span") == nil and Sheet.act(mac, "layer-view", "tracker:span:9") == nil and mac.layer_views.tracker.span == 2)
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
	check("the Mac gets none; it has the top row's button", #Sheet.floating(ctx({ settings_cols = 160, settings_rows = 48 })) == 0)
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
end

if failures > 0 then
	error(tostring(failures) .. " check(s) failed")
end
print("all layer views tests passed")
