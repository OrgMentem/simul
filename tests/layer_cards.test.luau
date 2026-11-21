--!strict
-- Run with: luau tests/layer_cards.test.luau
-- Cards by layer (lib/v_layer_cards.luau): a card per column with facts,
-- lines heaviest first, the folders the layer calls quiet on one line, the
-- repos layer like any other.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Facts = require("../lib/facts")
local LayerCards = require("../lib/v_layer_cards")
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

local NOW = 1000000000
local ctx = { settings = {}, logos = {}, ui = {} } :: any
local layers: C.Layers = {
	git = {},
	forge = { ["/w/a"] = { pr = 0, is = 2 }, ["/w/b"] = { pr = 3, is = 0 } },
	repos = {
		{ n = "a", c = "/w/a", t = NOW },
		{ n = "fresh", c = "/r/fresh", t = NOW - 60 },
		{ n = "stale", c = "/r/stale", t = NOW - 90 * 86400 },
	},
	providers = {},
	have = { forge = true },
}
local cols = Facts.columns({
	layers = layers,
	on = { forge = true, repos = true },
	working = function() return 0 end,
	age = function(t: number): string return tostring(t) end,
	short_age = function(t: number): string return tostring(NOW - t) .. "s" end,
	carded = function(cwd: string): boolean return cwd == "/w/a" or cwd == "/w/b" end,
	now = NOW,
	recent_s = 30 * 86400,
})
local rows: { LayerCards.Row } = {
	{ cwd = "/w/a", name = "a", act = "page-open=a" },
	{ cwd = "/w/b", name = "b", act = "page-open=b" },
	{ cwd = "/r/fresh", name = "fresh", act = "git=/r/fresh" },
	{ cwd = "/r/stale", name = "stale", act = "git=/r/stale" },
}
local function bits(cell: Facts.Cell): { any }
	local out = {}
	for i, b in cell.bits do table.insert(out, U.text("ar-lb", b.text, tostring(i))) end
	return out
end

local root = U.div("root", LayerCards.render(ctx, cols, rows, 3, bits) :: { any }, "projects")
local forge = Fake.by_key(root, "l-forge") :: Fake.Node
local repos = Fake.by_key(root, "l-repos") :: Fake.Node
check("a card per layer with facts", forge ~= nil and repos ~= nil)
local function lines(card: Fake.Node): { string }
	local out = {}
	for _, n in Fake.by_class(card, "ar-lline") do table.insert(out, Fake.act(n) or "") end
	return out
end
check("forge: the PR folder is a line; issues alone are quiet", table.concat(lines(forge), ",") == "page-open=b" and Fake.text(Fake.by_key(forge, "quiet") :: Fake.Node):find("1 quiet", 1, true) ~= nil)
check("repos: a repo with a card is no line; a recent repo is a line; an old one is quiet",
	table.concat(lines(repos), ",") == "git=/r/fresh" and Fake.text(Fake.by_key(repos, "quiet") :: Fake.Node):find("stale", 1, true) ~= nil)
check("the head counts every folder with facts", Fake.text(Fake.by_key(repos, "head") :: Fake.Node):find("2", 1, true) ~= nil)
check("no layer on: nothing to draw", LayerCards.render(ctx, {}, rows, 3, bits) == nil)

local Route = require("../lib/route")
check("cards by layer select no agent, so no agent shortcut acts on a hidden card; the cursor is kept",
	Route.selected_pane({ view = "projects", pivot = "layer", cursor = { projects = 7 } } :: any) == nil
		and Route.selected_pane({ view = "projects", cursor = { projects = 7 } } :: any) == 7)
check("cards by layer give no session row a directory, so Enter resumes no hidden session",
	Route.cursor_cwd({ ui = { view = "projects", pivot = "layer", cursor_file = "/s/a.jsonl", cursor = {} }, past = { ["/w"] = { { file = "/s/a.jsonl" } } } } :: any) == nil)

-- j/k stops (LayerCards.stops): each card's loud lines in reading order,
-- with the node path to reveal and the tap's act; the quiet line is none.
do
	local Shapes = require("../lib/v_layer_shapes")
	LayerCards.render(ctx, cols, rows, 3, bits)
	local ids, acts = {}, {}
	for _, s in LayerCards.stops do
		table.insert(ids, s.file)
		table.insert(acts, s.act)
	end
	check("stops: one per loud line, in the cards' order, quiet folders left out",
		table.concat(ids, ",") == "layer:forge:/w/b,layer:repos:/r/fresh" and table.concat(acts, ",") == "page-open=b,git=/r/fresh", table.concat(ids, ","))
	local path = LayerCards.stops[1].path
	check("stops: the path names the line's node under its card", string.find(path, "%.l%-forge%." .. Shapes.folder_key("/w/b") .. "$") ~= nil, path)
	check("stops: a folder with dots keeps a path without them", string.find(Shapes.folder_key("/a.b/c"), ".", 1, true) == nil)
	ctx.ui.cursor_file = "layer:forge:/w/b"
	local drawn = U.div("root", LayerCards.render(ctx, cols, rows, 3, bits) :: { any }, "projects")
	check("the cursor's line draws as the cursor", Fake.has_class(Fake.by_key(Fake.by_key(drawn, "l-forge") :: Fake.Node, Shapes.folder_key("/w/b")) :: Fake.Node, "is-cursor"))
	ctx.ui.cursor_file = nil
	local stop_ctx = { ui = { view = "projects", pivot = "layer", cursor_file = "layer:forge:/w/b", cursor = {}, drafts = {} }, past = {}, settings = { actions = C.default_actions() }, now = NOW } :: any
	check("a stop gives its folder to the folder's shortcuts, in either pivot", Route.cursor_cwd(stop_ctx) == "/w/b")
	local state = Route.state(stop_ctx)
	check("on a stop ⏎ does the line's act, not a resume", state.stop and not state.past and (Route.key(state, { name = "enter" }) :: any).act == "stop-go")
end

-- Cards go in the order of their columns (the layers' order), each into the
-- shortest column; j/k go card by card in that order.
do
	local by: { [string]: Facts.Column } = {}
	for _, c in cols do by[c.id] = c end
	LayerCards.render(ctx, { by.repos, by.forge }, rows, 3, bits)
	check("the first card takes the first column, the next the next", LayerCards.where.repos == "c1" and LayerCards.where.forge == "c2")
	check("j/k start with the first card's lines", LayerCards.stops[1].file == "layer:repos:/r/fresh", LayerCards.stops[1].file)
end

-- A table's columns and the bars follow the facts picked for the row.
do
	local Shapes = require("../lib/v_layer_shapes")
	local function forge_with(row: { string }): Facts.Column
		return Facts.columns({
			layers = layers, on = { forge = true, agents = false, history = false }, now = NOW, recent_s = 30 * 86400,
			working = function() return 0 end, age = function(t: number): string return tostring(t) end,
			short_age = function(t: number): string return tostring(t) end, carded = function(): boolean return true end,
			ui = { layer_views = { forge = { row = row } } },
		})[1]
	end
	local function ids(list: { C.LayerCol }): string
		local out: { string } = {}
		for _, c in list do table.insert(out, c.id) end
		return table.concat(out, ",")
	end
	local col = forge_with({ "is", "pr" })
	check("table columns: the picked facts, in the row's order", ids(Shapes.picked(col)) == "is,pr")
	check("bars: the first picked number", (Shapes.bar_col(col) :: C.LayerCol).id == "is")
	col = forge_with({ "pr" })
	check("dropping a fact drops its column and moves the bars", ids(Shapes.picked(col)) == "pr" and (Shapes.bar_col(col) :: C.LayerCol).id == "pr")
	local bare: any = { slots = { head = {}, row = {} }, view = { bar = "b" }, cols = { { id = "a", label = "A" }, { id = "b", label = "B", kind = "money" } },
		fact_cols = { { id = "a", label = "A" }, { id = "w", label = "W", kind = "trend" }, { id = "b", label = "B", kind = "money" } } }
	check("table columns: a layer with no row and no suggested facts shows every value but its trends", ids(Shapes.picked(bare, true)) == "a,b")
	check("bars: such a layer keeps its own view.bar", (Shapes.bar_col(bare) :: C.LayerCol).id == "b")
end

-- Health and Context (lib/health_layers.luau): items and actions under a
-- line, a stacked bar with its legend and mark, and area groups with the
-- layer's notes while the view groups by area.
do
	local Shapes = require("../lib/v_layer_shapes")
	local function probe(own: number, failing: boolean): any
		return {
			at = NOW - 60,
			ok = true,
			total = 20000 + own,
			files = { loaded = { "/w/a/x", "/w/b/x" }, shadowed = if failing then { { path = "/w/a/CLAUDE.md" } } else {}, tokens = { ["/w/a/x"] = own, ["/w/b/x"] = own } },
			orphans = {},
		}
	end
	local area: { [string]: string } = { ["/w/a"] = "dev", ["/w/b"] = "ops" }
	local hcols = Facts.columns({
		layers = layers,
		on = { health = true, context = true },
		working = function() return 0 end,
		age = function(t: number): string return tostring(t) end,
		short_age = function(t: number): string return tostring(t) end,
		carded = function(): boolean return true end,
		now = NOW,
		recent_s = 30 * 86400,
		probes = { ["/w/a"] = probe(3000, true), ["/w/b"] = probe(500, false) },
		folders = { "/w/a", "/w/b" },
		budget = 22000,
		area = function(cwd: string): string? return area[cwd] end,
	})
	local grouped: { LayerCards.Row } = {
		{ cwd = "/w/a", name = "a", act = "page-open=a", group = "dev" },
		{ cwd = "/w/b", name = "b", act = "page-open=b", group = "ops" },
	}
	local drawn = U.div("root", LayerCards.render({ settings = {}, logos = {}, ui = { layer_views = { health = { shape = "list" } } } } :: any, hcols, grouped, 3, bits) :: { any }, "projects")
	local health = Fake.by_key(drawn, "l-health") :: Fake.Node
	local acts: { string } = {}
	for _, n in Fake.by_class(health, "ar-lact") do table.insert(acts, Fake.act(n) or "") end
	check("health: the header's Probe all, then a failing check's buttons under its folder",
		acts[1] == Shapes.act_of("health", nil, nil, 1) and #Fake.by_class(health, "ar-litem") == 2, table.concat(acts, " "))
	local context = Fake.by_key(drawn, "l-context") :: Fake.Node
	local head = Fake.text(Fake.by_key(context, "head") :: Fake.Node)
	check("context: the legend names the parts and the budget, not the fact", head:find("Every project", 1, true) ~= nil and head:find("Budget 22k", 1, true) ~= nil and head:find("Start", 1, true) == nil, head)
	check("context: each folder's bar is a stack with the mark", #Fake.by_class(context, "ar-ltrack") == 2 and #Fake.by_class(context, "ar-lmark-l") == 2)
	local groups = Fake.by_class(context, "ar-larea")
	check("context: a group per area, each with its note", #groups == 2 and Fake.text(groups[1]):find("dev", 1, true) ~= nil and Fake.text(groups[1]):find("folders above add nothing", 1, true) ~= nil)
	check("context: a bar's figure is in tokens", Fake.text(context):find("23k", 1, true) ~= nil, Fake.text(context))
end

if failures > 0 then
	print(tostring(failures) .. " failed")
	error("layer cards tests failed")
end
print("all layer cards tests passed")
