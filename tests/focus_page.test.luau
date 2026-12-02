--!nonstrict
-- Run with: luau tests/focus_page.test.luau
-- Settings' tabs (0.244.0): Alerts, Replies, Display and Projects. Each tab
-- draws its own settings rows; Projects holds the start budget, the spheres and
-- the Focus table (once the Focus tab, with a Follow Focus switch it no
-- longer has).
local C = require("../lib/contracts")
local Route = require("../lib/route")
local Sheets = require("../lib/v_sheets")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check
local function context()
	return {
		list = sample.list, raw_list = sample.list, now = sample.now, stale = false,
		settings = { actions = C.default_actions() },
		ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, sheet = Route.sheet("settings"), gen = "focus-page", counter = 1 },
	}
end
local function key(ctx, name, shift)
	return Route.key(Route.state(ctx), { name = name, shift = shift })
end
local function has_projects_help(ctx)
	for _, row in Route.rows(Route.state(ctx)) do
		if row.act == "settings-page-4" then return true end
	end
	return false
end

-- A tab's rows are next to each other, Replies' last, so the cursor steps
-- through one tab and the quick actions follow Replies' own rows.
do
	local runs, last = {}, nil
	for _, field in Sheets.SETTINGS do
		if field.page ~= last then table.insert(runs, field.page); last = field.page end
	end
	local seen, once = {}, true
	for _, page in runs do
		if seen[page] then once = false end
		seen[page] = true
	end
	check("each tab's settings rows are one run", once and #runs == #Sheets.PAGES)
	check("Replies' rows come last, before the quick actions", runs[#runs] == Sheets.REPLIES)
end

do
	local ctx = context()
	local command = key(ctx, "4")
	check("key 4 opens Projects", command ~= nil and command.act == "settings-page" and command.value == "4")
	check("Projects dock help", has_projects_help(ctx))
	local tree = Sheets.render(ctx)
	check("four tabs", Fake.by_key(tree, "page-1") ~= nil and Fake.by_key(tree, "page-2") ~= nil and Fake.by_key(tree, "page-3") ~= nil and Fake.by_key(tree, "page-4") ~= nil)
	local count = #Sheets.PAGES
	Sheets.select_page(ctx, count)
	local next_page = key(ctx, "tab")
	Sheets.select_page(ctx, (Sheets.page(ctx.ui.sheet) - 1 + next_page.n) % count + 1)
	check("tab wraps forward", Sheets.page(ctx.ui.sheet) == 1)
	local previous = key(ctx, "tab", true)
	Sheets.select_page(ctx, (Sheets.page(ctx.ui.sheet) - 1 + previous.n) % count + 1)
	check("tab wraps backward", Sheets.page(ctx.ui.sheet) == count)
	check("a tab opens by its name", Sheets.page_named("replies") == Sheets.REPLIES and Sheets.page_named("projects") == Sheets.PROJECTS and Sheets.page_named("focus") == nil)
	ctx.ui.sheet = Route.sheet("keys")
	check("Projects keys sheet help", string.find(Fake.text(Sheets.render(ctx)), "Projects", 1, true) ~= nil)
end

-- Each tab draws its own rows and group headings, and none of another's.
do
	local ctx = context()
	local trees = {}
	for page = 1, #Sheets.PAGES do
		Sheets.select_page(ctx, page)
		local tree = Sheets.render(ctx)
		local own = true
		for i, field in Sheets.SETTINGS do
			if (Fake.by_key(tree, "row-" .. i) ~= nil) ~= (field.page == page) then own = false end
		end
		check(Sheets.PAGES[page] .. " draws its own settings rows only", own)
		trees[page] = tree
	end
	check("Display groups the phone rows", Fake.by_key(trees[Sheets.DISPLAY], "g-phone") ~= nil)
	local replies = trees[Sheets.REPLIES]
	check("Replies holds the cold cache rows, idle compaction and the quick actions",
		Fake.by_key(replies, "g-cold-cache") ~= nil and Fake.by_key(replies, "cold-cost") ~= nil and Fake.by_key(replies, "cold-ask") ~= nil
			and Fake.by_key(replies, "idle-compaction") ~= nil and Fake.by_key(replies, "g-quick-actions") ~= nil)
	check("Alerts no longer holds the cold cache rows", Fake.by_key(trees[Sheets.ALERTS], "cold-cost") == nil and Fake.by_key(trees[Sheets.ALERTS], "idle-compaction") == nil)
	local projects = trees[Sheets.PROJECTS]
	check("Projects holds the spheres and the Focus table, with no Follow Focus switch",
		Fake.act(Fake.by_key(projects, "edit")) == "sph:open"
			and Fake.by_key(projects, "g-focus") ~= nil and Fake.by_key(projects, "focus") ~= nil
			and Fake.by_key(projects, "follow") == nil and string.find(Fake.text(projects), "Follow Focus", 1, true) == nil)
end

local ctx = context()
Sheets.select_page(ctx, Sheets.PROJECTS)
ctx.ui.settings_cols = 45
check("Projects bottom sheet uses the available height", Fake.by_key(Sheets.render(ctx), "sheet").p.size == 1)
Sheets.select_page(ctx, 1)
check("other bottom sheets keep their size", Fake.by_key(Sheets.render(ctx), "sheet").p.size == 0.85)
Sheets.select_page(ctx, Sheets.PROJECTS)
local budget, discovery = nil, nil
for i, field in Sheets.SETTINGS do
	if field.name == "start_budget" then budget = i end
	if field.name == "discovery" then discovery = i end
end
local first, last = Sheets.page_bounds(ctx)
check("Projects' cursor starts at Start budget and can reach Discovery", first == budget and last == discovery and ctx.ui.sheet.sel == budget)
local moves = { up = "sheet-move", down = "sheet-move", j = "sheet-move", k = "sheet-move", enter = "sheet-change", space = "sheet-change", backspace = "settings-reset", left = "setting-step", right = "setting-step" }
for name, act in moves do
	local command = key(ctx, name)
	check("Projects row key reaches the budget row: " .. name, command ~= nil and command.act == act)
end
ctx.ui.sheet.sel = discovery
check("Discovery takes the settings keys", key(ctx, "right").act == "setting-step" and key(ctx, "backspace").act == "settings-reset")
check("Projects escape closes", key(ctx, "escape").act == "sheet-cancel")
check("Projects comma closes", key(ctx, ",").act == "sheet-cancel")
check("Projects choice hint shows", Route.holds(Route.state(ctx), "sheet:settings-choice"))
Route.extra(ctx.ui.sheet).field = "quick"
check("engaged quick editor keeps digit 4", key(ctx, "4").act == "field-key")

T.done()
