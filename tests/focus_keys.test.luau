--!nonstrict
-- Run with: luau tests/focus_keys.test.luau
local Route = require("../lib/route")
local Keys = require("../lib/keys")
local Dock = require("../lib/v_dock")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
require("../lib/ui").use(Fake.ui)

local failures = 0
local function check(name, ok)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
local function make(view, text)
	return {
		list = sample.list, now = sample.now, stale = false,
		settings = { domain_focus = true },
		ui = {
			view = view, lane = "needs", cursor = { needs = 101, projects = 101 },
			drafts = {}, open = 101, open_in_projects = 101,
			search_open = true, search = text, focus_panel = true, layers_open = true,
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
	{ "e", "focus-toggle-all" },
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
			{ name = "down", alt = true }, { name = "e", ctrl = true },
			{ name = "e", text = "E", shift = true },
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
		check("search e types", act(state, { name = "e", text = "e" }) == "search-edit")
		for _, row in Keys do
			if row.scope == "focus" then
				check("closed search row " .. row.label, Route.holds(state, row.when) == (row.when == "focus-open"))
			end
		end
		ctx.ui.search_open = false
		state = Route.state(ctx)
		check("rest e toggles", act(state, { name = "e" }) == "focus-toggle-all")
		check("card Tab never opens focus", act(state, { name = "tab" }) ~= "fc-open")
		for _, row in Keys do
			if row.scope == "focus" then
				check("rest row " .. row.label, Route.holds(state, row.when) == (row.when == "focus-toggle"))
			end
		end
		state.can_send, state.dialog_keys, state.dialog_other, state.dialog_note = true, false, false, false
		check("card Tab retains reply", act(state, { name = "tab" }) == "reply")
		state.editing = true
		check("reply e types", act(state, { name = "e", text = "e" }) == "edit")
		check("reply Tab stays in editor", act(state, { name = "tab" }) == "edit")
		state.editing, state.asking = false, true
		check("ask e never toggles focus", act(state, { name = "e" }) ~= "focus-toggle-all")
		for _, row in Keys do
			if row.scope == "focus" then check("ask has no focus row", not Route.holds(state, row.when)) end
		end
		for _, blocked in { "off", "sheet", "page", "search closed" } do
			ctx = make(view, text)
			if blocked == "off" then ctx.settings.domain_focus = false
			elseif blocked == "sheet" then ctx.ui.sheet = Route.sheet("keys")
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
if failures > 0 then error(tostring(failures) .. " focus key checks failed") end
print("focus key checks passed")
