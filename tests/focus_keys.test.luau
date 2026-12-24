--!nonstrict
-- Run with: luau tests/focus_keys.test.luau
local Route = require("../lib/route")
local Keys = require("../lib/keys")
local Dock = require("../lib/v_dock")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
require("../lib/ui").use(Fake.ui)

local T = require("./helpers/check")
local check = T.check
local function make(view, text)
	return {
		list = sample.list, now = sample.now, stale = false,
		settings = {},
		ui = {
			view = view, lane = "needs", cursor = { needs = 101, projects = 101 },
			drafts = {}, open = 101, open_in_projects = 101,
			search_open = true, search = text, focus_panel = true,
		},
	}
end
local function act(state, key)
	local command = Route.key(state, key)
	return if command then command.act else nil
end
local panel = {
	{ "tab", "fc-close" }, { "escape", "fc-close" }, { "esc", "fc-close" },
	{ "up", "fc-move", -1 }, { "down", "fc-move", 1 },
	{ "left", "fc-lens", -1 }, { "right", "fc-lens", 1 },
	{ "space", "fc-activate" }, { "enter", "fc-activate", nil, "close" },
	{ "f", "focus-toggle-all" },
}
for _, view in { "agents", "projects" } do
	for _, text in { "", "agent" } do
		local ctx = make(view, text)
		local state = Route.state(ctx)
		for _, case in panel do
			local command = Route.key(state, { name = case[1] })
			check(view .. "/" .. text .. " panel " .. case[1], command ~= nil and command.act == case[2]
				and command.n == case[3] and command.value == case[4])
		end
		for _, key in {
			{ name = "?", text = "?" }, { name = "j" }, { name = "x" }, { name = "1" },
			{ name = "paste", text = "hello" }, { name = "backspace" },
			{ name = "enter", meta = true }, { name = "1", ctrl = true },
			{ name = "down", alt = true }, { name = "f", ctrl = true },
			{ name = "f", text = "F", shift = true },
		} do
			local command = Route.key(state, key)
			check("panel other key stays out of cards: " .. key.name,
				command ~= nil and command.act == "fc-type" and command.key == key)
		end
		for _, row in Keys do
			if row.scope == "focus" then
				check("panel row " .. row.label, Route.holds(state, row.when) == (row.when ~= "focus-open"))
			end
		end
		local rows = Route.rows(state)
		for _, row in rows do check("panel dock scope", row.scope == "focus") end
		check("panel has six rows", #rows == 6)
		local tree = Dock.render(ctx)
		local help = Fake.find(tree, function(node) return Fake.act(node) == "sheet-keys" end)
		check("panel help remains clickable", help ~= nil)
		check("panel help advertises no question-mark binding", help ~= nil and #Fake.all(help, function(node) return node.k == "kbd" end) == 0)
		for _, action in { "fc-move=-1", "fc-move=1", "fc-lens=-1", "fc-lens=1", "fc-activate", "fc-activate=close", "fc-close" } do
			check("dock click " .. action, Fake.find(tree, function(node) return Fake.act(node) == action end) ~= nil)
		end
		ctx.ui.focus_panel = false
		state = Route.state(ctx)
		check("search Tab opens panel", act(state, { name = "tab" }) == "fc-open")
		check("search f types", act(state, { name = "f", text = "f" }) == "search-edit")
		for _, row in Keys do
			if row.scope == "focus" then
				check("closed search row " .. row.label, Route.holds(state, row.when) == (row.when == "focus-open"))
			end
		end
		ctx.ui.search_open = false
		state = Route.state(ctx)
		check("rest f toggles", act(state, { name = "f" }) == "focus-toggle-all")
		check("card Tab never opens focus", act(state, { name = "tab" }) ~= "fc-open")
		for _, row in Keys do
			if row.scope == "focus" then
				check("rest row " .. row.label, Route.holds(state, row.when) == (row.when == "focus-toggle"))
			end
		end
		state.can_send, state.dialog_keys, state.dialog_other, state.dialog_note = true, false, false, false
		check("card Tab retains reply", act(state, { name = "tab" }) == "reply")
		state.editing = true
		check("reply f types", act(state, { name = "f", text = "f" }) == "edit")
		check("reply Tab stays in editor", act(state, { name = "tab" }) == "edit")
		state.editing, state.asking = false, true
		check("ask f never toggles focus", act(state, { name = "f" }) ~= "focus-toggle-all")
		for _, row in Keys do
			if row.scope == "focus" then check("ask has no focus row", not Route.holds(state, row.when)) end
		end
		for _, blocked in { "sheet", "page", "search closed" } do
			ctx = make(view, text)
			if blocked == "sheet" then ctx.ui.sheet = Route.sheet("keys")
			elseif blocked == "page" then ctx.ui.page = { cwd = "/work" }
			else ctx.ui.search_open = false end
			state = Route.state(ctx)
			check(blocked .. " invalidates panel", not Route.holds(state, "focus-panel"))
			if blocked ~= "search closed" then
				for _, row in Keys do
					if row.scope == "focus" then check(blocked .. " hides " .. row.label, not Route.holds(state, row.when)) end
				end
			end
			check(blocked .. " has no panel key", act(state, { name = "down" }) ~= "fc-move")
			if blocked == "sheet" then check("sheet Escape wins", act(state, { name = "escape" }) == "sheet-cancel") end
			if blocked == "page" then check("page Escape wins", act(state, { name = "escape" }) == "page-close") end
		end
	end
end

-- The sheet's layer ends above the foot row, which stands on the dock's hints
-- (styles/top.css): without the class the sheet cut the row in half.
do
	local sheets = { page = {}, on = make("agents", "") }
	local ctx = sheets.on
	ctx.ui.search_open, ctx.ui.focus_panel = false, false
	ctx.ui.sheet = Route.sheet("settings")
	ctx.settings.key_hints = "always"
	check("a sheet over a dock with hints ends above both", Dock.under(ctx) == " over-dock")
	ctx.settings.key_hints = "off"
	check("a sheet over a folded dock ends above the row alone", Dock.under(ctx) == "")
	ctx.ui.notice = { text = "Not sent", expires = ctx.now + 5 }
	check("a notice holds the dock up too", Dock.under(ctx) == " over-dock")
end
-- Settings rows and quick actions have their own keys; the add line neither.
do
	local rows = Route.settings_count
	Route.settings_count = 20
	local ctx = make("agents", "")
	ctx.ui.search_open, ctx.ui.focus_panel = false, false
	local sheet = Route.sheet("settings")
	ctx.ui.sheet = sheet
	Route.extra(sheet).qa_count = 2
	local function shown(sel)
		sheet.sel = sel
		local state = Route.state(ctx)
		return Route.holds(state, "sheet:settings-row"), Route.holds(state, "sheet:settings-quick")
	end
	local reset, move = shown(20)
	check("a setting resets and does not move", reset and not move)
	reset, move = shown(22)
	check("a quick action moves and does not reset", move and not reset)
	reset, move = shown(23)
	check("the add line does neither", not move and not reset)
	Route.settings_count = rows
end
-- "Bright keys work now": the keys sheet marks Tern's chords in every view.
do
	local ctx = make("agents", "")
	ctx.ui.search_open, ctx.ui.focus_panel = false, false
	ctx.ui.sheet = Route.sheet("keys")
	local now = {}
	for _, row in Dock.valid(ctx) do now[row.scope .. "|" .. row.label] = true end
	check("Tern's chords work now", now["global|Show Simul"] == true)
	check("the card keys work now", now["agents|Card (also ↑ ↓)"] == true)
	check("Edit spheres' keys do not outside its mode", now["Edit spheres|Apply draft"] == nil)
end

T.done()
