--!nonstrict
-- Run with: luau tests/focus_page.test.luau
local C = require("../lib/contracts")
local Route = require("../lib/route")
local Sheets = require("../lib/v_sheets")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local failures = 0
local function check(name, ok)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
local function context(on)
	return {
		list = sample.list, raw_list = sample.list, now = sample.now, stale = false,
		settings = { actions = C.default_actions(), domain_focus = on },
		ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, sheet = Route.sheet("settings"), gen = "focus-page", counter = 1 },
	}
end
local function key(ctx, name, shift)
	return Route.key(Route.state(ctx), { name = name, shift = shift })
end
local function has_focus_help(ctx)
	for _, row in Route.rows(Route.state(ctx)) do
		if row.act == "settings-page-4" then return true end
	end
	return false
end

for _, on in { false, true } do
	local ctx = context(on)
	local command = key(ctx, "4")
	check("key 4 gate " .. tostring(on), if on then command ~= nil and command.act == "settings-page" and command.value == "4" else command == nil)
	check("Focus dock help gate " .. tostring(on), has_focus_help(ctx) == on)
	check("page count gate " .. tostring(on), #Sheets.pages(ctx) == (if on then 4 else 3))
	local tree = Sheets.render(ctx)
	check("Focus tab gate " .. tostring(on), (Fake.by_key(tree, "page-4") ~= nil) == on)
	check("old tabs remain " .. tostring(on), Fake.by_key(tree, "page-1") ~= nil and Fake.by_key(tree, "page-2") ~= nil and Fake.by_key(tree, "page-3") ~= nil)
	local count = #Sheets.pages(ctx)
	Sheets.select_page(ctx, count)
	local next_page = key(ctx, "tab")
	Sheets.select_page(ctx, (Sheets.page(ctx.ui.sheet) - 1 + next_page.n) % count + 1)
	check("tab wraps forward " .. tostring(on), Sheets.page(ctx.ui.sheet) == 1)
	local previous = key(ctx, "tab", true)
	Sheets.select_page(ctx, (Sheets.page(ctx.ui.sheet) - 1 + previous.n) % count + 1)
	check("tab wraps backward " .. tostring(on), Sheets.page(ctx.ui.sheet) == count)
	ctx.ui.sheet = Route.sheet("keys")
	check("Focus keys sheet help gate " .. tostring(on), (string.find(Fake.text(Sheets.render(ctx)), "Focus", 1, true) ~= nil) == on)
end

local ctx = context(true)
Sheets.select_page(ctx, 4)
ctx.ui.settings_cols=45
check("Focus bottom sheet uses the available height",Fake.by_key(Sheets.render(ctx),"sheet").p.size==1)
Sheets.select_page(ctx,1)
check("other bottom sheets keep their size",Fake.by_key(Sheets.render(ctx),"sheet").p.size==0.85)
Sheets.select_page(ctx,4)
for _, name in {"up","down"} do
	check("Focus alt row key does nothing: "..name,Route.key(Route.state(ctx),{name=name,alt=true})==nil)
end
local first, last = Sheets.page_bounds(ctx)
check("Focus has no row cursor", first == last and ctx.ui.sheet.sel == first)
for _, name in { "up", "down", "j", "k", "enter", "space", "backspace", "left", "right" } do
	local command = key(ctx, name)
	check("Focus row key does nothing: " .. name, command ~= nil and command.act == "none")
end
check("Focus escape closes", key(ctx, "escape").act == "sheet-cancel")
check("Focus comma closes", key(ctx, ",").act == "sheet-cancel")
check("Focus choice hint stays absent", not Route.holds(Route.state(ctx), "sheet:settings-choice"))
local row_hints = false
for _, row in Route.rows(Route.state(ctx)) do
	if string.find(row.label, "^Choose a row") ~= nil or row.act == "settings-reset" or row.act == "quick-move" or row.act == "sheet-change" then row_hints = true end
end
check("Focus dock has no row hints", not row_hints)
Route.extra(ctx.ui.sheet).field = "quick"
check("engaged quick editor keeps digit 4", key(ctx, "4").act == "field-key")

ctx = context(false)
Sheets.select_page(ctx, 3)
Sheets.select_page(ctx, 4)
check("explicit page 4 off leaves current page unchanged", Sheets.page(ctx.ui.sheet) == 3)
Route.extra(ctx.ui.sheet).page = 4
local focus_ui=require("../lib/focus_ui")
local render_focus=focus_ui.settings_page
focus_ui.settings_page=function() error("off page must not enter Focus renderer") end
local tree = Sheets.render(ctx)
check("Focus overlay has no explanatory meta", Fake.by_key(tree, "sheet").p.meta == nil)
local inner = Fake.by_key(tree, "inner")
check("stale Focus page draws no Focus tab or body", Fake.by_key(tree, "page-4") == nil and #inner.c == 1 and inner.c[1].p.key == "keep-stay")
check("stale Focus page never wraps on render", Sheets.page(ctx.ui.sheet) == 4)
focus_ui.settings_page=render_focus

if failures > 0 then error(tostring(failures) .. " focus page checks failed") end
print("focus page checks passed")
