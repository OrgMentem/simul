--!strict
-- Run with: luau tests/layer_views.test.luau
-- Each layer's view (lib/layer_views.luau) and its sheet (lib/v_layer_sheet.luau):
-- where each fact shows (its slots), the layers' order, your choice over the
-- layer's suggestion, bad values refused and dropped on restore, and the
-- view menu, the pen, back, close and Esc between the menu and a sheet.
local Fake = require("./helpers/fake_ui")
local LayerViews = require("../lib/layer_views")
local Sheet = require("../lib/v_layer_sheet")
local U = require("../lib/ui")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local tracker = { id = "tracker", place = "row", own_rows = false, view = { shape = "table", facts = { "open", "p0" } } }
local git = { id = "git", place = "row", own_rows = false, view = { shape = "list", facts = { "branch", "changed", "push" } } }
local agents = { id = "agents", place = "row", own_rows = true, view = { shape = "list", facts = { "needs", "working", "idle" } } }
local ALL = { "list", "table", "bars" }
local function list(t: { string }): string return table.concat(t, ",") end

do
	local ui: any = {}
	local s = LayerViews.slots(ui, tracker)
	check("a layer's own facts make its row; nothing is in the header", list(s.row) == "open,p0" and #s.head == 0 and not s.mine)
	check("git starts in a row like any other layer", list(LayerViews.slots(ui, git).row) == "branch,changed,push" and #LayerViews.slots(ui, git).head == 0)
	check("Agents' lines stand for its three lanes in its row", list(LayerViews.slots(ui, agents).row) == "needs,working,idle")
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
	check("a fact can be in the header and the row at once", LayerViews.set(ui, "git", "head", "changed,push") and list(LayerViews.slots(ui, git).head) == "changed,push"
		and list(LayerViews.slots(ui, git).row) == "branch,changed,push" and LayerViews.slots(ui, git).mine)
	check("an emptied slot stays empty", LayerViews.set(ui, "git", "row", "") and #LayerViews.slots(ui, git).row == 0)
	local picks = {}
	for i = 1, 64 do picks[i] = "f" .. i end
	local all = list(picks)
	check("both slots can hold every picked fact", LayerViews.set(ui, "git", "head", all)
		and LayerViews.set(ui, "git", "row", "-lines," .. all) and #LayerViews.slots(ui, git).row == 65)
	check("a bad id or too many facts leaves the slot alone", not LayerViews.set(ui, "git", "head", "?")
		and not LayerViews.set(ui, "git", "head", all .. ",extra") and list(LayerViews.slots(ui, git).head) == all)
	check("reopening the roster keeps all picks", list((LayerViews.read(ui.layer_views) :: any).git.head) == all)
	check("an emptied mark only alone, and no unknown mark", not LayerViews.set(ui, "git", "head", "-none,branch") and not LayerViews.set(ui, "git", "head", "-x")
		and (LayerViews.read({ git = { head = { "-none" } } }) :: any).git.head[1] == "-none")
	local value = string.rep("語", 200)
	check("long option values survive a reload without losing characters", LayerViews.set(ui, "omp", "opt", "lang=" .. value)
		and (LayerViews.read(ui.layer_views) :: any).omp.opts.lang == value and not LayerViews.set(ui, "omp", "opt", "lang=" .. value .. "x"))
	check("reset gives the layer's own back", LayerViews.set(ui, "git", "reset", "slots") and #LayerViews.slots(ui, git).head == 0 and list(LayerViews.slots(ui, git).row) == "branch,changed,push")
	check("a choice lies over the card's suggestion", LayerViews.set(ui, "tracker", "shape", "bars") and LayerViews.view(ui, tracker, ALL).shape == "bars")
	check("a shape the layer's values do not allow falls back to a list", LayerViews.view(ui, tracker, { "list" }).shape == "list")
	check("bad values are refused and change nothing", not LayerViews.set(ui, "tracker", "shape", "pie") and not LayerViews.set(ui, "tracker", "span", "2")
		and not LayerViews.set(ui, "tracker", "place", "row") and LayerViews.view(ui, tracker, ALL).shape == "bars")
end

do
	-- The new-agent form's start page (0.293.0): a third slot, apart from the
	-- header and the row.
	local ui: any = {}
	check("a layer shows nothing on the start page unless it suggests it", #LayerViews.slots(ui, git).start == 0)
	local suggests = { id = "agents", own_rows = true, view = { facts = { "needs", "working", "idle" }, start = { "needs", "working", "idle", "session" } } }
	check("a layer's view.start is the start page's default", list(LayerViews.slots(ui, suggests).start) == "needs,working,idle,session" and not LayerViews.slots(ui, suggests).mine)
	check("a start choice leaves the header and the row alone", LayerViews.set(ui, "git", "start", "changed") and list(LayerViews.slots(ui, git).start) == "changed"
		and #LayerViews.slots(ui, git).head == 0 and list(LayerViews.slots(ui, git).row) == "branch,changed,push" and LayerViews.slots(ui, git).mine)
	check("an emptied start slot stays empty over the layer's suggestion", LayerViews.set(ui, "agents", "start", "") and #LayerViews.slots(ui, suggests).start == 0)
	check("the start slot reads back after a reload", list((LayerViews.read(ui.layer_views) :: any).git.start) == "changed")
	check("reset gives the layer's own start back", LayerViews.set(ui, "agents", "reset", "slots") and list(LayerViews.slots(ui, suggests).start) == "needs,working,idle,session")
	check("an old place says nothing of the start page", list(LayerViews.slots({ layer_views = { agents = { place = "off" } } }, suggests).start) == "needs,working,idle,session")
end

do
	-- One order of the layers.
	local ui: any = {}
	local ids = { "agents", "health", "git", "tracker", "forge" }
	check("no order: the layers' own", list(LayerViews.ordered(ui, ids)) == "agents,health,git,tracker,forge")
	local up = LayerViews.moved(ids, "tracker", -1) :: string
	check("Earlier swaps a layer with the one before it", up == "agents,health,tracker,git,forge")
	check("the first cannot go earlier, the last not later", LayerViews.moved(ids, "agents", -1) == nil and LayerViews.moved(ids, "forge", 1) == nil)
	LayerViews.set(ui, "tracker", "order", up)
	check("your order holds; a layer it does not name comes after, in its own order",
		list(LayerViews.ordered(ui, { "agents", "health", "git", "tracker", "forge", "ci" })) == "agents,health,tracker,git,forge,ci")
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
	-- What a roster saved while History was its own layer (before 0.221.0).
	local merged = { id = "agents", own_rows = true, view = { facts = { "needs", "working", "idle", "last", "title", "older" }, head = { "new" }, row = { "-lines", "session" } } }
	local function fold(views: any, order: { string }?, off: boolean): any
		local ui: any = { layer_views = LayerViews.read(views), layer_order = order }
		LayerViews.fold_history(ui, off)
		return ui
	end
	local plain = fold(nil, nil, false)
	check("nothing saved: Agents keeps the lines of every lane and the last-session line in its row", list(LayerViews.slots(plain, merged).row) == "needs,working,idle,session")
	check("nothing saved: Agents' row and header stay the layer's own, not saved as yours", plain.layer_views == nil)
	local off = fold(nil, nil, true)
	check("History was off: Agents' row leaves the last-session line out", list(LayerViews.slots(off, merged).row) == "needs,working,idle" and list(LayerViews.slots(off, merged).head) == "new")
	local both = fold({ agents = { row = { "-lines", "new" } }, history = { head = { "last" } } }, { "git", "history", "agents" }, false)
	check("your Agents row keeps its new-agent line and gets the last-session line", list(LayerViews.slots(both, merged).row) == "needs,working,idle,new,session")
	check("History's header facts join Agents' header", list(LayerViews.slots(both, merged).head) == "new,last")
	check("History's view and its place in your order go", both.layer_views.history == nil and list(both.layer_order) == "git,agents")
	local no_line = fold({ history = { row = { "last" } } }, { "history" }, false)
	check("a History row without its line: no last-session line", list(LayerViews.slots(no_line, merged).row) == "needs,working,idle" and no_line.layer_order == nil)
	local widget = fold({ agents = { place = "line" } }, nil, false)
	check("an old agents widget becomes slots: what needs you and what works, then its lines", list(LayerViews.slots(widget, merged).head) == "needs,working"
		and list(LayerViews.slots(widget, merged).row) == "session" and widget.layer_views.agents.place == nil)
end

do
	local mac: any = { view = "projects", settings_cols = 160, settings_rows = 48 }
	check("the eye opens and closes the menu", Sheet.act(mac, "layers", "menu") == nil and mac.layers_open == true and (Sheet.act(mac, "layers", "menu") == nil and mac.layers_open == nil))
	Sheet.act(mac, "layers", "menu")
	check("on the Mac a pen turns the menu into that layer's sheet, and names it for the scroll", Sheet.act(mac, "layer-edit", "tracker") == "tracker" and mac.layer_edit == "tracker" and mac.layers_open == true)
	check("a choice in the open sheet is stored and scrolls its card", Sheet.act(mac, "layer-view", "tracker:shape:table") == "tracker" and mac.layer_views.tracker.shape == "table")
	check("a choice for another layer scrolls nothing", Sheet.act(mac, "layer-view", "git:shape:table") == nil and mac.layer_views.git.shape == "table")
	check("a malformed choice is ignored", Sheet.act(mac, "layer-view", "tracker:shape") == nil and Sheet.act(mac, "layer-view", "tracker:shape:pie") == nil and mac.layer_views.tracker.shape == "table")
	check("Esc goes back to the menu, then closes it", Sheet.escape(mac) and mac.layer_edit == nil and mac.layers_open == true and Sheet.escape(mac) and mac.layers_open == nil and not Sheet.escape(mac))
	Sheet.act(mac, "layers", "menu")
	Sheet.act(mac, "layer-edit", "git")
	check("‹ goes back to the menu; × closes all", (Sheet.act(mac, "layer-edit", "back") == nil and mac.layer_edit == nil and mac.layers_open == true)
		and (Sheet.act(mac, "layer-edit", "git") ~= nil and Sheet.act(mac, "layer-edit", "close") == nil and mac.layers_open == nil and mac.layer_edit == nil))
	Sheet.act(mac, "layers", "grid-sort")
	check("Esc closes the grid sort without opening the layers menu", mac.vm_sort_open == true and Sheet.escape(mac)
		and mac.vm_sort_open == nil and mac.layers_open == nil and not Sheet.escape(mac))
	for _, state in { { view = "agents" }, { view = "projects", pivot = "layer" }, { view = "projects", page = {} } } do
		for _, value in { "grid-sort", "sort:name", "sort-fallback" } do
			local ui: any = table.clone(state)
			ui.vm_sort, ui.vm_sort_rev = "git:changed", true
			Sheet.act(ui, "layers", value)
			check("a hidden grid ignores " .. value, ui.vm_sort_open == nil and ui.vm_sort == "git:changed"
				and ui.vm_sort_rev == true and ui.vm_sort_n == nil and ui.vm_sort_at == nil and ui.layers_open == nil)
		end
	end
	Sheet.act(mac, "layers", "menu")
	check("a tap on the menu's own room does nothing", Sheet.act(mac, "layers", "stay") == nil and mac.layers_open == true)

	local phone: any = { settings_cols = 48, settings_rows = 51 }
	Sheet.act(phone, "layers", "menu")
	check("on a phone a pen puts the sheet in the menu's place", Sheet.act(phone, "layer-edit", "tracker") == "tracker" and phone.layers_open == nil)
	check("the sheet's ‹ brings the menu back", Sheet.act(phone, "layer-edit", "back") == nil and phone.layers_open == true and phone.layer_edit == nil)
	Sheet.act(phone, "layer-edit", "tracker")
	check("Esc closes a phone's sheet outright", Sheet.escape(phone) and phone.layer_edit == nil and phone.layers_open == nil)
end

do
	-- The view menu's layers (lib/view_menu.luau), drawn from a view context.
	local VM = require("../lib/view_menu")
	local layers = { git = {}, forge = {}, repos = {}, providers = {}, have = { forge = true } }
	local function ctx(ui: any): any
		ui.view = "projects"
		return { ui = ui, settings = {}, logos = {}, layers = layers, now = 0, list = nil, past = {} }
	end
	local phone = ctx({ settings_cols = 48, settings_rows = 51, layers = { git = true, repos = true }, layer_order = { "repos" } })
	check("a phone draws no menu until the eye opens it", #Sheet.floating(phone) == 0)
	phone.ui.layers_open = true
	local root = U.div("app", Sheet.floating(phone), "app")
	check("a phone's open menu follows the row", Fake.by_key(root, "vm") ~= nil)
	local mac = ctx({ settings_cols = 160, settings_rows = 48, layers = { git = true }, layers_open = true })
	check("the Mac's menu hangs from find's pill, not after the row", #Sheet.floating(mac) == 0 and VM.inline(mac) ~= nil and VM.inline(phone) == nil)
	do
		-- Tern can leave a phone's size on the pane after the phone has gone
		-- (user, 2026-12-13: the Mac's spheres hung off the top of the window).
		local C = require("../lib/contracts")
		local ReturnKey = require("../lib/return_key")
		local clients = ReturnKey.clients
		local left = ctx({ layers = { git = true }, layers_open = true })
		C.note_size(left.ui, 217, 60, 0)
		C.note_size(left.ui, 45, 42, 100)
		check("while a phone may hold the pane, its menu follows the row", #Sheet.floating(left) == 1 and VM.inline(left) == nil)
		ReturnKey.note(false, 200)
		check("once a look finds no phone, the Mac's menu hangs from find's pill again", #Sheet.floating(left) == 0 and VM.inline(left) ~= nil)
		clients.phone, clients.at = nil, -math.huge
		table.clear(clients.small)
	end
	check("a saved Repos choice and order do not add a row", Fake.by_key(root, "repos") == nil)
	local git_row = Fake.by_key(root, "git") :: Fake.Node
	local forge_row = Fake.by_key(root, "forge") :: Fake.Node
	local switch = Fake.by_key(git_row, "t") :: Fake.Node
	check("an on layer's row has a switch and a pen; an off one only its switch",
		Fake.act(switch) == "layer=git" and Fake.act(Fake.by_key(git_row, "e") :: Fake.Node) == "layer-edit=git" and Fake.by_key(forge_row, "e") == nil)
	check("the switch is no button, so Tern's drag can start from it", switch.p.tag ~= "button")
	check("the rows' list drags", (Fake.by_key(root, "list") :: Fake.Node).p.drag == "vm-drag")
	local a, v = VM.dragged(phone.ui, { act = "vm-drag", item = "main.app.vm.layers.list.git", value = 0 })
	check("a drop becomes the layers' new order", a == "layer-view" and v == "git:order:git,agents,run,health,context,forge", tostring(v))
	local b = VM.dragged(phone.ui, { act = "vm-drag", item = "main.app.vm.layers.list.nope", value = 1 })
	check("a drop of an unknown row does nothing", b == nil)
	check("the layers menu has no project sort", Fake.by_key(root, "sort0") == nil and Fake.by_key(root, "sortpop") == nil)
	check("the pivot is one button that switches", Fake.act(Fake.by_key(root, "pivot") :: Fake.Node) == "pivot=layer")
	phone.ui.pivot = "layer"
	root = U.div("app", Sheet.floating(phone), "app")
	check("cards by layer have no project sort", Fake.by_key(root, "sort0") == nil and Fake.act(Fake.by_key(root, "pivot") :: Fake.Node) == "pivot=project")
	local Pop = require("../lib/pop")
	check("a control inside the menu is the menu's own", not Pop.outside(phone.ui, { ev = "action", act = "layer", id = "main.app.vm.layers.list.git" }) and phone.ui.layers_open == true)
	check("a tap behind the menu only closes it", Pop.outside(phone.ui, { ev = "action", act = "lane", id = "main.app.body.row.lane" }) and phone.ui.layers_open == nil)
	check("with the menu down nothing is outside it", not Pop.outside(phone.ui, { ev = "action", act = "lane", id = "main.app.body.row.lane" }))
end

do
	local Layers = require("../lib/layers")
	Layers.provider_take("usage", {
		simul_layer = 1, label = "Usage", options = { window = { values = { "24h", "7d", "30d" }, default = "7d" } },
	}, false)
	local ui = { layer_views = { usage = { opts = { window = "30d" } } } }
	local col = { id = "usage", cols = {}, view = {}, slots = { head = {}, row = {}, start = {} }, fact_cols = {}, cells = {}, options = (Layers.provider("usage") :: any).options }
	local function highlight(): string
		local root = U.div("root", Sheet.rows(ui, col), "root")
		return Fake.text(Fake.by_class(Fake.by_key(root, "opt-window"), "is-on")[1])
	end
	local function start_run()
		local sent = Layers.options("usage")
		Layers.run_started("usage", sent)
	end
	check("no full run yet: no button claims its value was sent", highlight() == "")
	start_run()
	Layers.want(12, { usage = true }, {}, nil, { usage = ui.layer_views.usage.opts })
	Layers.want(3, { usage = true }, {}, nil, { usage = { window = "24h" } })
	check("during the 7d run a queued 24h does not light up in another sheet", highlight() == "7d")
	Layers.want(3, { usage = true }, {}, nil, { usage = { window = "30d" } })
	check("replacing the queued choice does not change the last run", highlight() == "7d")
	start_run()
	check("both panes can now show the dispatched 30d instead of the skipped 24h", highlight() == "30d")
	Layers.want(3, { usage = true }, {}, nil, { usage = { window = "24h" } })
	start_run()
	check("the higher pane highlights the value sent for the lower pane, not its saved value", highlight() == "24h")
	Layers.want(3, nil)
	check("closing the lower pane does not claim a new run", highlight() == "24h")
	start_run()
	check("the next run uses the surviving pane's choice", highlight() == "30d")
	Layers.provider_drop("usage")
	check("a reinstalled provider cannot inherit an old highlight", Layers.last_options("usage") == nil)
end

do
	local ui: any = {}
	local col: any = { id = "p", view = { facts = { "b", "c" } }, cols = {}, cells = {}, fact_cols = {} }
	for _, id in { "a", "b", "c", "d", "e" } do table.insert(col.fact_cols, { id = id, label = id }) end
	col.slots = LayerViews.slots(ui, col)
	local root = U.div("root", Sheet.rows(ui, col), "root")
	local function click(id: string, box: string)
		local button = Fake.by_key(Fake.by_key(root, "f-" .. id), box) :: Fake.Node
		local act, value = string.match(Fake.act(button) :: string, "^([^=]+)=(.*)$")
		Sheet.act(ui, act :: string, value :: string)
	end
	click("b", "r")
	click("a", "r")
	check("two row clicks from one frame preserve the removal and the addition", list(LayerViews.slots(ui, col).row) == "a,c")
	for _, id in { "e", "d", "c", "b", "a" } do click(id, "h") end
	check("header clicks from one frame keep every choice in fact order", list(LayerViews.slots(ui, col).head) == "a,b,c,d,e")
	click("b", "h")
	click("b", "h")
	check("two clicks on the same box restore its state", list(LayerViews.slots(ui, col).head) == "a,b,c,d,e")
	LayerViews.set(ui, "p", "head", "a")
	col.slots = LayerViews.slots(ui, col)
	root = U.div("root", Sheet.rows(ui, col), "root")
	-- Keep the click from the old tree as a new describe drops checked A.
	table.remove(col.fact_cols, 1)
	Sheet.rows(ui, col)
	click("b", "h")
	check("clicking B after the provider drops saved A preserves A and B", list(LayerViews.slots(ui, col).head) == "a,b")
end

do
	local col: any = { id = "git", view = {}, cols = {}, slots = { head = {}, row = {}, start = {} }, fact_cols = { { id = "push", label = "To push" } },
		cells = { ["/a"] = { vals = { push = 0 }, parts = {} }, ["/b"] = { vals = { push = 2 }, parts = { push = { text = "↑2" } } } } }
	local function example(): string
		return Fake.text(Fake.by_key(Fake.by_key(U.div("root", Sheet.rows({}, col), "root"), "f-push"), "x"))
	end
	check("a built-in example skips raw zeros for a part another folder draws", example() == "↑2")
	col.cells["/b"] = nil
	check("a built-in with no drawable part leaves the example blank", example() == "")
	col.cells["/a"].parts = nil
	check("a provider's explicit numeric zero is still a valid example", example() == "0")
end

-- A provider's example prefers a folder whose value is not zero; a layer
-- that names its facts has no "Layer facts" line unless a slot still holds
-- it; the card row shows only in cards by layer.
do
	local col: any = { id = "p", view = { facts = { "p0" } }, cols = {}, slots = { head = {}, row = { "p0" }, start = {} },
		fact_cols = { { id = "p0", label = "P0" }, { id = "open", label = "Open" } },
		cells = { ["/a"] = { vals = { p0 = 0 } }, ["/b"] = { vals = { p0 = 3 } } } }
	local root = U.div("root", Sheet.rows({}, col), "root")
	check("example: a value that is not zero first", Fake.text(Fake.by_key(Fake.by_key(root, "f-p0"), "x")) == "3")
	check("a layer that names its facts has no Layer facts line", Fake.by_key(root, "f--own") == nil)
	col.slots.row = { "-own" }
	root = U.div("root", Sheet.rows({}, col), "root")
	check("a saved Layer facts choice keeps its line to untick", Fake.by_key(root, "f--own") ~= nil)
	col.cols = { { id = "p0", label = "P0" }, { id = "open", label = "Open" } }
	check("the card row hides in cards by project", Fake.by_key(U.div("root", Sheet.rows({}, col), "root"), "card") == nil
		and Fake.by_key(U.div("root", Sheet.rows({ pivot = "layer" }, col), "root"), "card") ~= nil)
	local Sources = require("../lib/layer_sources")
	local p = Sources.provider({ id = "t", label = "T", icon = "x", title = "T", every = 60, forge = false, dirs = {},
		cols = { { id = "p0", label = "P0" }, { id = "w", label = "W", kind = "trend" } } } :: any)
	check("a provider that names values and no facts shows its values", table.concat((p.answer({} :: any) :: any).view.facts, ",") == "p0")
end

-- Agents' sheet: Needs you, Working and Idle in the header by default (its
-- dots) and nothing in the row; one line for the last session, its age in
-- the header and its line in the row, and no lines of its title or of the
-- older sessions.
do
	local Sources = require("../lib/layer_sources")
	local src = Sources.list(nil)[1]
	local answer = src.answer({ lanes = {}, past = {}, carded = function() return true end, now = 0, recent_s = 0,
		working = function() return 0 end, age = tostring, short_age = tostring } :: any) :: any
	local ui: any = {}
	local col: any = { id = "agents", own_rows = true, view = answer.view, cols = answer.cols, fact_cols = answer.fact_cols, cells = {} }
	col.slots = LayerViews.slots(ui, col)
	check("agents: by default the lanes in the header, nothing in the row", list(col.slots.head) == "needs,working,idle" and list(col.slots.row) == "")
	local root = U.div("root", Sheet.rows(ui, col), "root")
	local sessions = 0
	for _, f in answer.fact_cols do
		if string.find(string.lower(f.label), "session", 1, true) then sessions += 1 end
	end
	check("agents: one session line in the sheet", sessions == 1 and Fake.by_key(root, "f-session") == nil
		and Fake.by_key(root, "f-title") == nil and Fake.by_key(root, "f-older") == nil)
	local function click(id: string, box: string)
		local act, value = string.match(Fake.act(Fake.by_key(Fake.by_key(root, "f-" .. id), box) :: Fake.Node) :: string, "^([^=]+)=(.*)$")
		Sheet.act(ui, act :: string, value :: string)
	end
	click("last", "r")
	click("last", "h")
	click("idle", "h")
	check("agents: Last session puts its line in the row and its age in the header", list(LayerViews.slots(ui, col).row) == "session" and list(LayerViews.slots(ui, col).head) == "needs,working,last")
	click("needs", "r")
	check("agents: a lane's row box puts its agents' lines before the session line", list(LayerViews.slots(ui, col).row) == "needs,session")
	check("agents: no Agent lines entry in the sheet", Fake.by_key(root, "f--lines") == nil)
end

-- Agents' card in cards by layer shows only what its header and row have
-- checked: Last session (its age in the header, its line in the row) brings
-- its age, title and older count; no suggestion fills an empty choice.
do
	local Sources = require("../lib/layer_sources")
	local cols = Sources.list(nil)
	local fact_cols: { any }? = nil
	for _, src in cols do
		if src.id == "agents" then
			local answer = src.answer({ lanes = {}, past = {}, carded = function() return true end, now = 0, recent_s = 1, short_age = function() return "" end } :: any)
			fact_cols = if answer ~= nil then answer.fact_cols else nil
		end
	end
	local fc = assert(fact_cols)
	local suggested = { "needs", "working", "idle", "last", "title", "older" }
	local function card(head: { string }, row: { string }): string
		return list(LayerViews.card_facts(true, { head = head, row = row, mine = true }, suggested, fc, true))
	end
	check("agents card: the default header's lanes alone, no session title", card({ "needs", "working", "idle" }, {}) == "needs,working,idle")
	check("agents card: Last session in the header brings its age, title and older count", card({ "last" }, {}) == "last,title,older")
	check("agents card: the session line in the row brings them too", card({}, { "working", "session" }) == "working,last,title,older")
	check("agents card: the new-agent button is no fact", card({ "new" }, {}) == "")
	check("other layers keep their row's picks", list(LayerViews.card_facts(false, { head = {}, row = { "p0" }, mine = true }, { "open" }, {}, true)) == "p0")
end

T.done()
