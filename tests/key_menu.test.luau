--!nonstrict
-- Run with: luau tests/key_menu.test.luau
-- `m` (lib/key_menu.luau): the menu found on the selected node opens with the
-- same rows, its keys walk them and give the row's act, and it closes when its
-- node goes.
local Fake = require("./helpers/fake_ui")
local KeyMenu = require("../lib/key_menu")
local U = require("../lib/view_ui")

U.use(Fake.ui)
local T = require("./helpers/check")
local check = T.check

local function el(key, children, menu)
	return { k = "el", p = { key = key, actions = if menu then { menu = menu } else nil }, c = children }
end

local ROWS = {
	{ header = "Title" }, "-",
	{ id = "sheet-new=/w", label = "New agent here" },
	{ id = "terminal=/w", label = "Open terminal here" },
	{ id = "git-agent=7", label = "Open in git block" },
	{ id = "layer-act", label = "Run", items = { { id = "layer-act=run:1", label = "Build" }, { id = "layer-act=run:2", label = "Test" } } },
	{ id = "layer-act", label = "Copy", items = { { id = "copy-path=a7|/w", label = "Copy path" }, { id = "copy", label = "Copy card text" } } },
	"-",
	{ id = "copy", hidden = true },
}
local PATH = "main.app.lane.a7"
local function at(path) return function() return path end end
local function tree(rows)
	return { k = "col", p = {}, c = { el("app", { el("lane", { el("a7", { el("main", nil, rows), el("body") }), el("a8", { el("main", nil, { { id = "jump=8", label = "Open pane" } }) }) }) }) } }
end
local function node(drawn) return Fake.by_key(drawn, "menu") end
local function key(ui, name, more)
	local k = more or {}
	k.name = name
	return KeyMenu.key(ui, k)
end

do
	local ui, plain = { view = "agents", lane = "idle", cursor = { idle = 7 } }, tree(ROWS)
	check("a closed menu draws the same tree", KeyMenu.layer(ui, plain) == nil and not KeyMenu.is_open(ui))
	KeyMenu.toggle(ui, at(PATH))
	local drawn = KeyMenu.layer(ui, plain)
	local menu = node(drawn)
	check("the open menu hangs under the selected card's header", menu ~= nil and menu.p.open == true and Fake.by_key(drawn, "kmenu").p.anchor.node == PATH .. ".main")
	check("its first act is marked, not its title", menu.p.active == "sheet-new=/w")
	local function copies(items)
		for _, item in items do
			if type(item) == "table" and (item.id == "copy" or item.items and copies(item.items)) then return true end
		end
		return false
	end
	check("it leaves out the copy of a held node, and ends with no separator", not copies(menu.p.items) and menu.p.items[#menu.p.items] ~= "-")

	key(ui, "o")
	check("a letter goes to the next row that starts with it", node(KeyMenu.layer(ui, plain)).p.active == "terminal=/w")
	key(ui, "o")
	check("and on to the one after it", node(KeyMenu.layer(ui, plain)).p.active == "git-agent=7")
	key(ui, "down")
	key(ui, "down")
	menu = node(KeyMenu.layer(ui, plain))
	local copy
	for _, item in menu.p.items do if type(item) == "table" and item.label == "Copy" then copy = item end end
	check("two submenus with one id are told apart", menu.p.active == copy.id and copy.id ~= "layer-act")
	local function flat(items)
		for _, item in items do if type(item) == "table" and item.items ~= nil then return false end end
		return true
	end
	check("no row has a second level, which Tern would not fit", flat(menu.p.items))
	local sub = function() return Fake.by_key(KeyMenu.layer(ui, plain), "sub") end
	key(ui, "right")
	check("→ puts the submenu in the menu's place", sub().p.active == "copy-path=a7|/w" and sub().p.items[1].id == "kmenu-back" and sub().p.items[1].label == "Copy" and #sub().p.items == 2 and flat(sub().p.items))
	local taken, act = key(ui, "escape")
	check("esc leaves the submenu first", taken and act == nil and KeyMenu.is_open(ui) and node(KeyMenu.layer(ui, plain)).p.active == copy.id)
	key(ui, "enter")
	check("⏎ opens it with no row marked", sub().p.active == nil)
	taken, act = key(ui, "enter")
	check("so a held ⏎ runs none of its rows", taken and act == nil and KeyMenu.is_open(ui) and sub().p.active == nil)
	key(ui, "left")
	check("← goes back to its row", node(KeyMenu.layer(ui, plain)).p.active == copy.id)
	-- A pointer: Tern closes the level it picks in, and says so.
	local menu_id, sub_id = PATH .. ".kmenu.menu", PATH .. ".kmenu.sub"
	check("a click opens a submenu in the same place", KeyMenu.event(ui, { ev = "action", id = menu_id, act = "kmenu-open", value = "Copy" })
		and KeyMenu.event(ui, { ev = "toggle", id = menu_id, open = false }) and sub() ~= nil)
	check("and its first row goes back", KeyMenu.event(ui, { ev = "action", id = sub_id, act = "kmenu-back" })
		and KeyMenu.event(ui, { ev = "toggle", id = sub_id, open = false }) and node(KeyMenu.layer(ui, plain)).p.active == copy.id)
	key(ui, "enter"); KeyMenu.layer(ui, plain)
	key(ui, "up")
	check("↑ from no row marks the last", sub().p.active == "copy-path=a7|/w")
	taken, act = key(ui, "enter")
	check("⏎ gives the row's act and closes the menu", taken and act == "copy-path=a7|/w" and not KeyMenu.is_open(ui))
end

do
	local ui, plain = { view = "agents", lane = "idle", cursor = { idle = 7 } }, tree(ROWS)
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	key(ui, "j")
	check("j steps down when no row starts with it", node(KeyMenu.layer(ui, plain)).p.active == "terminal=/w")
	key(ui, "k"); key(ui, "k")
	check("k steps up, and round from the first row", string.find(node(KeyMenu.layer(ui, plain)).p.active, "kmenu-open", 1, true) ~= nil)
	check("a key it has no use for reaches no card", (key(ui, "x")) == true)
	key(ui, "m")
	check("m closes it", not KeyMenu.is_open(ui))
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	check("a chord closes it and goes on", (key(ui, "z", { meta = true })) == false and not KeyMenu.is_open(ui))

	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	key(ui, "o")
	local fewer = table.clone(ROWS)
	table.remove(fewer, 4)
	check("a marked row that goes closes the menu, so ⏎ runs no other", node(KeyMenu.layer(ui, tree(fewer))) == nil and not KeyMenu.is_open(ui) and select(2, key(ui, "enter")) == nil)
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	key(ui, "c"); key(ui, "enter")
	local no_copy = table.clone(ROWS)
	table.remove(no_copy, 7)
	KeyMenu.layer(ui, tree(no_copy))
	check("so does a submenu that goes", not KeyMenu.is_open(ui))
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	ui.editing = 7
	check("a field that has the keys keeps them", not (key(ui, "x")) and not KeyMenu.is_open(ui))
	ui.editing = nil
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	KeyMenu.layer(ui, { k = "col", p = {}, c = { el("app", { el("lane", {}) }) } })
	check("a card that goes closes its menu", not KeyMenu.is_open(ui))
	KeyMenu.toggle(ui, at("main.app.lane.a7.body")); KeyMenu.layer(ui, plain)
	check("a node with no menu opens none", not KeyMenu.is_open(ui))

	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	check("a row a pointer took goes on to its act", not KeyMenu.event(ui, { ev = "action", id = PATH .. ".kmenu.menu", act = "terminal", value = "/w" }) and not KeyMenu.is_open(ui))
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, plain)
	check("a press outside only closes it", KeyMenu.event(ui, { ev = "toggle", id = PATH .. ".kmenu.menu", open = false }) and not KeyMenu.is_open(ui))
end

do
	local Crew = require("../lib/v_crew")
	local ui = { view = "agents", lane = "idle", cursor = { idle = 7 }, open = 7, crew_pick = { [7] = 8 } }
	local list = { crews = { { root = 7, members = { 7, 8, 9 }, needs = {} } } }
	Crew.sync(ui, list)
	local crew = { k = "col", p = {}, c = { el("a7", { el("main", nil, { { id = "snooze=7", label = "Snooze" } }), el("crew-tabs", { el("t8", nil, { { id = "crew-leave=8", label = "Leave crew" } }) }) }) } }
	KeyMenu.toggle(ui, at("main.a7"), "t8")
	check("a crew card opens the menu of its open tab", node(KeyMenu.layer(ui, crew)).p.active == "crew-leave=8")
	ui.crew_pick[7] = 9
	Crew.sync(ui, list)
	KeyMenu.layer(ui, crew)
	check("and closes with that tab", not KeyMenu.is_open(ui))
	KeyMenu.toggle(ui, at("main.a7"), "t9")
	KeyMenu.layer(ui, crew)
	check("a tab that is gone opens no crew menu in its place", not KeyMenu.is_open(ui))
	local past = { k = "col", p = {}, c = { el("projects", { el("past", nil, { { id = "copy-resume=/s/1", label = "Copy resume command" } }) }) } }
	ui.view, ui.cursor_file = "projects", "/s/1"
	KeyMenu.toggle(ui, at("main.projects.past"))
	check("a past session's line opens its menu", node(KeyMenu.layer(ui, past)) ~= nil)
	KeyMenu.close(ui)
	-- The projects sort anew: the session's line has another path, and its old
	-- path is another session's line.
	local place = "main.projects.p1.past"
	local function line(id) return el("past", nil, { { id = "copy-resume=" .. id, label = "Copy resume command" } }) end
	local sorted = { k = "col", p = {}, c = { el("projects", { el("p1", { line("/s/9") }), el("p2", { line("/s/1") }) }) } }
	KeyMenu.toggle(ui, function() return place end)
	place = "main.projects.p2.past"
	check("the menu follows its session to a new place", node(KeyMenu.layer(ui, sorted)).p.items[1].id == "copy-resume=/s/1")
	ui.cursor_file = "/s/2"
	KeyMenu.layer(ui, sorted)
	check("which closes when the line shows another session", not KeyMenu.is_open(ui))
	local missing = { k = "col", c = { el("projects", { el("p1", { el("a8", { el("head", nil, ROWS) }), el("a9"), el("lr-git") }) }) } }
	for _, line in { "a9", "lr-git" } do
		KeyMenu.toggle(ui, at("main.projects.p1." .. line))
		check("a line without a menu never borrows a sibling agent's actions: " .. line,
			KeyMenu.layer(ui, missing) == nil and not KeyMenu.is_open(ui))
	end
	local box = { k = "col", p = {}, c = { el("projects", { el("p1", { el("head", nil, { { id = "terminal=/p", label = "Open terminal here" } }), el("lr-git") }) }) } }
	KeyMenu.toggle(ui, at("main.projects.p1.lr-git"))
	check("a layer's line opens its project's menu", node(KeyMenu.layer(ui, box)).p.active == "terminal=/p")
	KeyMenu.layer(ui, { k = "col", p = {}, c = { el("projects", {}) } })
	check("which never moves to another node while it is open", not KeyMenu.is_open(ui))
end

do
	local Crew = require("../lib/v_crew")
	local ui = { view = "agents", lane = "needs", cursor = { needs = 7 }, open = 7, drafts = {} }
	local crew = { root = 7, members = { 7, 8, 9 }, needs = { 8, 9 } }
	local list = { crews = { crew } }
	local function tab(pane)
		return el("t" .. pane, nil, { { id = "jump=" .. pane, label = "Open pane" } })
	end
	local main = { k = "col", c = { el("a7", { el("crew-tabs", { tab(8), tab(9) }) }) } }
	for _, redraw in { true, false } do
		crew.needs = { 8, 9 }
		Crew.sync(ui, list)
		KeyMenu.toggle(ui, at("main.a7"), "t" .. ui.crew_active)
		check("the first worker's implicit tab owns the menu", node(KeyMenu.layer(ui, main)).p.active == "jump=8")
		crew.needs = { 9 }
		Crew.sync(ui, list)
		if redraw then
			check("the menu closes when another tab takes over without a pick", KeyMenu.layer(ui, main) == nil and not KeyMenu.is_open(ui))
		else
			local taken, act = key(ui, "enter")
			check("Return before the next draw opens neither worker", taken and act == nil and not KeyMenu.is_open(ui))
		end
	end
end

do
	local stop = "layer:tracker:/work/a:b=c"
	local id = #stop .. ":" .. stop .. "git=/work/a:b=c"
	local page = "Open the project page"
	local row = { id = id, menu = { page } }
	local props = { rows = { row }, selected = id }
	local ui = { view = "projects", cursor = {}, cursor_file = stop, cursor_keys = true }
	local path = at("main.projects.l-tracker.table-ops")
	local main = { k = "col", c = { el("projects", { el("l-tracker", {
		el("table-dev", nil, ROWS), el("table-ops", { { k = "table", p = props } }),
	}) }) } }
	local function unavailable(why)
		KeyMenu.toggle(ui, path)
		check("table: no menu " .. why, KeyMenu.layer(ui, main) == nil and not KeyMenu.is_open(ui))
	end
	props.selected = nil
	unavailable("without a selection")
	props.selected = id
	row.disabled = "Unavailable"
	unavailable("for a disabled row")
	row.disabled, row.menu = false, { "Other" }
	unavailable("when the page action is missing")
	row.menu = { page }
	KeyMenu.toggle(ui, path)
	local menu = node(KeyMenu.layer(ui, main))
	check("table: only the native page action, not the row's tap or Copy row",
		#menu.p.items == 1 and menu.p.items[1].label == page and menu.p.active == "page-at=top:/work/a:b=c")
	props.rows = {}
	check("a removed table row closes the menu even if the selection still names it",
		KeyMenu.layer(ui, main) == nil and not KeyMenu.is_open(ui))
end

do
	-- A short pane shows part of a long menu: the marked row is in that part.
	local ui = { view = "agents", lane = "idle", cursor = { idle = 7 }, settings_rows = 25 }
	local many = { { header = "Title" } }
	for i = 1, 14 do table.insert(many, { id = "act=" .. i, label = "Row " .. i }) end
	local plain = tree(many)
	KeyMenu.toggle(ui, at(PATH))
	local whole = node(KeyMenu.layer(ui, plain)).p.items
	check("a menu opens from its top", whole[1].header == "Title" and #whole == 15)
	local seen, n = true, 0
	for i = 2, 14 do
		key(ui, "down")
		local p = node(KeyMenu.layer(ui, plain)).p
		local place = nil
		for j, item in p.items do if item.id == p.active then place = j end end
		seen = seen and p.active == "act=" .. i and place ~= nil and place * 28 <= (25 * 16 - 56) / 2
		n = #p.items
	end
	check("and goes with the marked row to its last", seen and n < 15)
	local tall = table.clone(ui)
	tall.settings_rows = 80
	KeyMenu.toggle(tall, at(PATH)); KeyMenu.layer(tall, plain)
	key(tall, "up")
	check("a high pane shows it whole", #node(KeyMenu.layer(tall, plain)).p.items == 15)
	-- A submenu goes with its marked row too, and keeps the row that goes back.
	local levels = {}
	for i = 1, 12 do table.insert(levels, { id = "level=" .. i, label = "Level " .. i }) end
	local nested = tree({ { header = "Title" }, { id = "a", label = "First" }, "-", { id = "layer-act", label = "Effort", items = levels }, { id = "b", label = "Last" } })
	KeyMenu.close(ui)
	KeyMenu.toggle(ui, at(PATH)); KeyMenu.layer(ui, nested)
	key(ui, "e"); key(ui, "right"); KeyMenu.layer(ui, nested)
	key(ui, "up")
	local p = Fake.by_key(KeyMenu.layer(ui, nested), "sub").p
	check("the marked row of a long submenu is in sight too", p.active == "level=12" and p.items[#p.items].id == "level=12" and #p.items * 28 <= (25 * 16 - 56) / 2)
	check("under the row that goes back", p.items[1].id == "kmenu-back")
	check("and the menu's own rows stay as they are", #levels == 12 and levels[1].id == "level=1" and #nested.c[1].c[1].c[1].c[1].p.actions.menu[4].items == 12)
end

T.done()
