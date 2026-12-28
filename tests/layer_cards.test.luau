--!strict
-- Run with: luau tests/layer_cards.test.luau
-- Cards by layer (lib/v_layer_cards.luau): a card per column with facts,
-- lines heaviest first, the folders the layer calls quiet on one line.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Facts = require("../lib/facts")
local LayerCards = require("../lib/v_layer_cards")
local U = require("../lib/ui")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local NOW = 1000000000
local ctx = { settings = {}, logos = {}, ui = {} } :: any
local layers: C.Layers = {
	git = { ["/r/fresh"] = { b = "main", def = true, d = 1, a = 0, t = NOW } },
	forge = { ["/w/a"] = { pr = 0, is = 2 }, ["/w/b"] = { pr = 3, is = 0 } },
	repos = {},
	providers = {},
	have = { forge = true },
}
local cols = Facts.columns({
	layers = layers,
	on = { forge = true, git = true },
	ui = { layer_order = { "forge", "git" } },
	working = function() return 0 end,
	age = function(t: number): string return tostring(t) end,
	short_age = function(t: number): string return tostring(NOW - t) .. "s" end,
	carded = function(cwd: string): boolean return cwd == "/w/a" or cwd == "/w/b" end,
	now = NOW,
	recent_s = 30 * 86400,
})
local rows: { LayerCards.Row } = {
	{ cwd = "/w/a", name = "a", page = "page-open=a" },
	{ cwd = "/w/b", name = "b", page = "page-open=b" },
	{ cwd = "/r/fresh", name = "fresh", page = "page-open=fresh" },
}
local function bits(cell: Facts.Cell): { any }
	local out = {}
	for i, b in cell.bits do table.insert(out, U.text("ar-lb", b.text, tostring(i))) end
	return out
end

local root = U.div("root", LayerCards.render(ctx, cols, rows, 3, bits) :: { any }, "projects")
local forge = Fake.by_key(root, "l-forge") :: Fake.Node
local git = Fake.by_key(root, "l-git") :: Fake.Node
check("a card per layer with facts", forge ~= nil and git ~= nil)
-- Each line's project, as its name's tap: the project's page.
local function lines(card: Fake.Node): { string }
	local out = {}
	for _, n in Fake.by_class(card, "ar-lline") do table.insert(out, Fake.act(Fake.by_key(n, "name") :: Fake.Node) or "") end
	return out
end
-- What a tap on the rest of each line does: the layer's own act, or nothing.
local function taps(card: Fake.Node): { string }
	local out = {}
	for _, n in Fake.by_class(card, "ar-lline") do table.insert(out, Fake.act(n) or "-") end
	return out
end
check("forge: the PR folder is a line; issues alone are quiet", table.concat(lines(forge), ",") == "page-open=b" and Fake.text(Fake.by_key(forge, "quiet") :: Fake.Node):find("1 quiet", 1, true) ~= nil)
check("forge: a line with no act of its own does nothing, and draws no hover", table.concat(taps(forge), ",") == "-" and #Fake.by_class(forge, "is-still") == 1)
check("git: a line's name opens its project page; the line opens the git block",
	table.concat(lines(git), ",") == "page-open=fresh" and table.concat(taps(git), ",") == "git=/r/fresh" and #Fake.by_class(git, "is-still") == 0)
check("phone: the Git line acts on the Mac only; Forge's line without a repository has no act to mark",
	#Fake.by_class(git, "is-mac") >= 1 and Fake.has_class(Fake.by_class(git, "ar-lline")[1], "is-mac") and #Fake.by_class(forge, "is-mac") == 0)

-- The quiet line shows the quiet folders as lines after the loud ones, and
-- hides them again (`layers=quiet:<layer>`, lib/v_layer_sheet.luau).
do
	local Sheet = require("../lib/v_layer_sheet")
	local quiet = Fake.by_key(forge, "quiet") :: Fake.Node
	check("quiet: the line's tap names its layer", Fake.act(quiet) == "layers=quiet:forge" and not Fake.has_class(quiet, "is-open"))
	local state = { settings = {}, logos = {}, ui = {} } :: any
	local function forge_card(): Fake.Node
		return Fake.by_key(U.div("root", LayerCards.render(state, cols, rows, 3, bits) :: { any }, "projects"), "l-forge") :: Fake.Node
	end
	Sheet.act(state.ui, "layers", "quiet:forge")
	local open = forge_card()
	check("quiet: a tap shows the quiet folders after the loud ones", table.concat(lines(open), ",") == "page-open=b,page-open=a"
		and Fake.has_class(Fake.by_key(open, "quiet") :: Fake.Node, "is-open"))
	local other = Fake.by_key(U.div("root", LayerCards.render(ctx, cols, rows, 3, bits) :: { any }, "projects"), "l-forge") :: Fake.Node
	check("quiet: another roster keeps its quiet folders folded", table.concat(lines(other), ",") == "page-open=b")
	Sheet.act(state.ui, "layers", "quiet:forge")
	check("quiet: a second tap hides them", table.concat(lines(forge_card()), ",") == "page-open=b")
end

-- A table row's menu opens its project page (roster.luau `page-at=top:`):
-- its id names the row's folder.
do
	local Shapes = require("../lib/v_layer_shapes")
	local stop = Shapes.stop_id("tracker", "/w/a:b=c")
	check("table: a row's id gives its folder back, act and all", Shapes.row_folder(tostring(#stop) .. ":" .. stop .. "git=/w/a:b=c") == "/w/a:b=c"
		and Shapes.row_folder("x") == nil and Shapes.row_folder("99:" .. stop) == nil)
end
check("the head counts every folder with facts", Fake.text(Fake.by_key(forge, "head") :: Fake.Node):find("2", 1, true) ~= nil)
check("no layer on: nothing to draw", LayerCards.render(ctx, {}, rows, 3, bits) == nil)

local Route = require("../lib/route")
check("cards by layer select no agent, so no agent shortcut acts on a hidden card; the cursor is kept",
	Route.selected_pane({ view = "projects", pivot = "layer", cursor = { projects = 7 } } :: any) == nil
		and Route.selected_pane({ view = "projects", cursor = { projects = 7 } } :: any) == 7)
check("cards by layer give no session row a directory, so Enter resumes no hidden session",
	Route.cursor_cwd({ ui = { view = "projects", pivot = "layer", cursor_file = "/s/a.jsonl", cursor = {} }, past = { ["/w"] = { { file = "/s/a.jsonl" } } } } :: any) == nil)

-- j/k stops: each card's loud lines in reading order,
-- with the node path to reveal and the tap's act; the quiet line is none.
do
	local Shapes = require("../lib/v_layer_shapes")
	LayerCards.render(ctx, cols, rows, 3, bits)
	local ids, acts = {}, {}
	for _, s in LayerCards.order(ctx.ui) do
		table.insert(ids, s.file :: string)
		table.insert(acts, s.act or "-")
	end
	check("stops: one per loud line, in the cards' order, quiet folders left out",
		table.concat(ids, ",") == "layer:forge:/w/b,layer:git:/r/fresh" and table.concat(acts, ",") == "-,git=/r/fresh", table.concat(ids, ","))
	local path = LayerCards.order(ctx.ui)[1].path
	check("stops: the path names the line's node under its card", string.find(path, "%.l%-forge%." .. Shapes.folder_key("/w/b") .. "$") ~= nil, path)
	check("stops: a folder with dots keeps a path without them", string.find(Shapes.folder_key("/a.b/c"), ".", 1, true) == nil)
	ctx.ui.cursor_file = "layer:forge:/w/b"
	local hidden = U.div("root", LayerCards.render(ctx, cols, rows, 3, bits) :: { any }, "projects")
	check("the cursor's line has no mark before a key showed it", #Fake.by_class(hidden, "is-cursor") == 0)
	ctx.ui.cursor_keys = true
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
	LayerCards.render(ctx, { by.git, by.forge }, rows, 3, bits)
	check("the first card takes the first column, the next the next",
		LayerCards.card_path(ctx.ui, "git") == "main.app.body.projects.inner.c1.l-git"
		and LayerCards.card_path(ctx.ui, "forge") == "main.app.body.projects.inner.c2.l-forge")
	local first = LayerCards.order(ctx.ui)[1]
	check("j/k start with the first card's lines", first.file == "layer:git:/r/fresh", first.file)
end

do
	LayerCards.render(ctx, cols, rows, 3, bits)
	local other = { settings = {}, logos = {}, ui = {} } :: any
	LayerCards.render(other, {}, rows, 3, bits)
	local first = LayerCards.order(ctx.ui)[1]
	check("navigation: another roster's empty draw keeps this roster's stops and card paths",
		first ~= nil and first.file == "layer:forge:/w/b"
		and LayerCards.card_path(ctx.ui, "forge") == "main.app.body.projects.inner.c1.l-forge"
		and #LayerCards.order(other.ui) == 0 and LayerCards.card_path(other.ui, "forge") == nil)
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

do
	local data = table.clone(layers) :: any
	data.providers = { { id = "build", label = "Build", icon = "box", title = "Builds", cols = { { id = "n", label = "Builds", unit = "builds" } },
		dirs = { ["/w/a"] = { bits = {}, vals = { n = 0 }, tones = { n = "warn" } }, ["/w/b"] = { bits = { { text = "unpicked" } } } } } }
	local function card_for(row: { string }): Fake.Node
		local cols = Facts.columns({ layers = data, ui = { layer_views = { build = { row = row } } }, on = { build = true, agents = false, history = false }, now = NOW } :: any)
		return Fake.by_key(U.div("root", LayerCards.render(ctx, cols, rows, 1, bits) :: { any }, "projects"), "l-build") :: Fake.Node
	end
	for _, row in { { "-none" }, { "n" } } do
		local card = card_for(row)
		check("list uses the table's picked facts for " .. row[1] .. ": zero counts; unrelated own bits do not",
			table.concat(lines(card), ",") == "page-open=a" and Fake.text(card):find("0 builds", 1, true) ~= nil
				and Fake.text(card):find("unpicked", 1, true) == nil and Fake.text(Fake.by_key(card, "quiet")):find("b", 1, true) ~= nil)
	end
	check("the own-facts pick still draws the bits-only folder", table.concat(lines(card_for({ "-own" })), ",") == "page-open=b")
	local b = data.providers[1].dirs["/w/b"]
	b.actions = { { kind = "refresh", label = "Check" } }
	check("a weightless folder with no picked value keeps its action", Fake.text(card_for({ "n" })):find("Check", 1, true) ~= nil)
	b.actions = nil
	b.items = { { key = "job", text = "Job failed" } }
	check("a weightless folder with no picked value keeps its item", Fake.text(card_for({ "n" })):find("Job failed", 1, true) ~= nil)
	b.items, b.quiet = nil, false
	for _, tone in { "bad", "warn" } do
		b.bits = { { text = "Build needs attention", tone = tone } }
		local card = card_for({ "n" })
		check("a missing picked value cannot hide a provider's " .. tone .. " fact",
			Fake.text(card):find("Build needs attention", 1, true) ~= nil and Fake.by_key(card, "quiet") == nil)
	end
end

-- Health and Context (lib/health_layers.luau): items and actions under a
-- line, a stacked bar with its legend and mark, and sphere groups with the
-- layer's notes while the view groups by sphere.
do
	local function probe(own: number, failing: boolean): any
		return {
			at = NOW - 60,
			ok = true,
			total = 20000 + own,
			files = { loaded = { "/w/a/x", "/w/b/x" }, shadowed = if failing then { { path = "/w/a/CLAUDE.md" } } else {}, tokens = { ["/w/a/x"] = own, ["/w/b/x"] = own } },
			orphans = {},
		}
	end
	local sphere: { [string]: string } = { ["/w/a"] = "dev", ["/w/b"] = "ops" }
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
		sphere = function(cwd: string): string? return sphere[cwd] end,
	})
	local grouped: { LayerCards.Row } = {
		{ cwd = "/w/a", name = "a", page = "page-open=a", group = "dev" },
		{ cwd = "/w/b", name = "b", page = "page-open=b", group = "ops" },
	}
	local drawn = U.div("root", LayerCards.render({ settings = {}, logos = {}, ui = { layer_views = { health = { shape = "list" } } } } :: any, hcols, grouped, 3, bits) :: { any }, "projects")
	local health = Fake.by_key(drawn, "l-health") :: Fake.Node
	local acts: { string } = {}
	for _, n in Fake.by_class(health, "ar-lact") do table.insert(acts, Fake.act(n) or "") end
	check("health: no card action, then a failing check's buttons under its folder",
		#Fake.by_class(Fake.by_key(health, "head") :: Fake.Node, "ar-lact") == 0
		and acts[1] ~= nil and acts[1] ~= require("../lib/layer_act").id("health", nil, nil, 1) and #Fake.by_class(health, "ar-litem") == 2, table.concat(acts, " "))
	local context = Fake.by_key(drawn, "l-context") :: Fake.Node
	local legend = Fake.text(Fake.by_key(context, "legend") :: Fake.Node)
	check("context: the legend names the parts and the budget, not the fact", legend:find("Every project", 1, true) ~= nil and legend:find("Budget 22k", 1, true) ~= nil and legend:find("Start", 1, true) == nil, legend)
	check("context: each folder's bar is a stack with the mark", #Fake.by_class(context, "ar-ltrack") == 2 and #Fake.by_class(context, "ar-lmark-l") == 2)
	local groups = Fake.by_class(context, "ar-lsphere")
	check("context: a group per sphere, each with its note", #groups == 2 and Fake.text(groups[1]):find("dev", 1, true) ~= nil and Fake.text(groups[1]):find("folders above add nothing", 1, true) ~= nil)
	check("context: a bar's figure is in tokens", Fake.text(context):find("23k", 1, true) ~= nil, Fake.text(context))
	local Shapes = require("../lib/v_layer_shapes")
	local env = getfenv(Shapes.body)
	local previous = env.tern
	env.tern = { ui = {
		table = function(_, rows) return Fake.ui.node("table", { rows = rows }) end,
	} }
	local tables = U.div("root", LayerCards.render({ settings = {}, ui = { layer_views = { context = { shape = "table" } } } } :: any,
		hcols, { { cwd = "/w/a", name = "a", page = "page-open=a", group = "" }, grouped[2] }, 3, bits) :: { any }, "projects")
	env.tern = previous
	local ctx_card = Fake.by_key(tables, "l-context") :: Fake.Node
	local table_groups = Fake.by_class(ctx_card, "ar-lsphere")
	local ops, other = Fake.by_key(ctx_card, "table-ops"), Fake.by_key(ctx_card, "table-")
	check("a layer table groups projects and puts Other last", #table_groups == 2
		and Fake.text(Fake.by_key(table_groups[1], "n")) == "ops" and Fake.text(Fake.by_key(table_groups[2], "n")) == "Other"
		and ops ~= nil and other ~= nil and Shapes.row_folder((ops.c :: any)[1].c[2].p.rows[1].id) == "/w/b"
		and Shapes.row_folder((other.c :: any)[1].c[2].p.rows[1].id) == "/w/a")
end

do
	local cols = Facts.columns({
		on = { health = true, agents = false, history = false }, ui = { layer_views = { health = { row = { "-none" } } } },
		now = NOW, folders = { "/w/a", "/w/b" }, probes = { ["/w/a"] = { ok = false }, ["/w/b"] = { busy = true } },
	} :: any)
	local card = Fake.by_key(U.div("root", LayerCards.render(ctx, cols, rows, 1, require("../lib/v_projects").bit_nodes) :: { any }, "projects"), "l-health")
	local failed = Fake.by_key(card, require("../lib/v_layer_shapes").folder_key("/w/a"))
	check("an emptied Health row keeps Check failed, with no button", Fake.text(failed):find("Check failed", 1, true) ~= nil
		and #Fake.by_class(failed, "ar-lact") == 0)
	local running = Fake.by_key(card, require("../lib/v_layer_shapes").folder_key("/w/b"))
	check("the running probe stays visible by weight alone, with a spinner", Fake.find(running, function(n) return n.k == "spinner" end) ~= nil
		and Fake.by_key(card, "quiet") == nil)
end

do
	local Shapes = require("../lib/v_layer_shapes")
	local Sheet = require("../lib/v_layer_sheet")
	local items = {}
	for i = 1, 13 do table.insert(items, { key = tostring(i), text = tostring(i) }) end
	local function draw(ui: any, cwd: string): any
		return U.div("root", Shapes.items({ id = "tasks" } :: any, cwd, { items = items } :: any, ui))
	end
	local state = {}
	local folder = "/work/a:b=c"
	local more = Fake.by_key(draw(state, folder), "more")
	check("eight items and a count precede expansion", #Fake.by_class(draw(state, folder), "ar-litem") == 8 and Fake.text(more) == "5 more")
	local action = Fake.act(more) or ""
	Sheet.act(state, "layers", string.sub(action, #"layers=" + 1))
	check("more reveals every remaining item", #Fake.by_class(draw(state, folder), "ar-litem") == 13 and Fake.by_key(draw(state, folder), "more") == nil)
	check("expansion belongs to one roster and folder", Fake.by_key(draw({}, folder), "more") ~= nil and Fake.by_key(draw(state, "/work/b"), "more") ~= nil)
end

do
	local Shapes = require("../lib/v_layer_shapes")
	local items = {
		{ key = "lint", text = "Lint", sub = "Two files need fixes", tone = "bad" },
		{ key = "slow", text = "Build is slow", tone = "warn" },
		{ key = "f:a", lead = { text = "A", tone = "ok" }, text = "notes.md", tone = "strong" },
	}
	local root = U.div("root", Shapes.items({ id = "x" } :: any, "/w", { items = items } :: any, {}))
	local lint, slow, file = Fake.by_key(root, "i-lint"), Fake.by_key(root, "i-slow"), Fake.by_key(root, "i-f:a")
	check("a tone colours an item's second line, else its text",
		Fake.has_class(Fake.by_key(lint, "s"), "is-bad") and not Fake.has_class(Fake.by_key(lint, "t"), "is-bad")
			and Fake.has_class(Fake.by_key(slow, "t"), "is-warn") and not Fake.has_class(slow, "is-warn"))
	local text = Fake.by_key(file, "t")
	check("a lead goes before the text in its own tone, and the tooltip says both",
		text.c[1] == Fake.by_key(file, "l") and Fake.has_class(text.c[1], "is-ok") and not Fake.has_class(text.c[1], "is-strong")
			and text.c[2].p.text == "notes.md" and Fake.has_class(text, "is-strong") and Fake.by_key(file, "b").p.title == "A  notes.md")
end

-- The phone: a provider's `open` (a file in the Mac's editor) takes no tap
-- there; the Run layer's Open (its page beside Simul) does (0.331.5).
do
	local Shapes = require("../lib/v_layer_shapes")
	local acts = { { kind = "open", label = "Open", icon = "globe", key = "open" }, { kind = "log", label = "Log", icon = "terminal", key = "log" } }
	local function open_button(layer: string): Fake.Node
		local root = U.div("root", { Shapes.actions({ id = layer } :: any, "/w", "docs", acts) })
		return Fake.by_class(root, "ar-lact")[1]
	end
	check("phone: the Run layer's Open takes a tap; a provider's open does not",
		not Fake.has_class(open_button("run"), "is-mac") and Fake.has_class(open_button("tasks"), "is-mac"))
end

do
	local Shapes = require("../lib/v_layer_shapes")
	local stack = {}
	local vals: { [string]: number } = { total = 8 }
	local cols: { C.LayerCol } = { { id = "total", label = "Total", stack = stack } }
	for i = 1, 8 do
		local id = "part" .. tostring(i)
		table.insert(stack, id)
		table.insert(cols, { id = id, label = "Part " .. tostring(i) })
		vals[id] = 1
	end
	local col: any = { cols = cols, fact_cols = cols, view = { bar = "total" } }
	local bar = Shapes.stacked(col, cols[1], vals, 8)
	local legend = Shapes.legend(col)
	for i = 1, 8 do
		local shade = "is-p" .. tostring(i)
		check("bar and legend share shade " .. tostring(i), #Fake.by_class(bar, shade) == 1 and #Fake.by_class(legend, shade) == 1)
	end
	local empty = Shapes.stacked(col, cols[1], { part1 = 1 }, 8)
	check("a shared part alone does not fill a bar without a total",
		#Fake.by_class(empty, "is-p1") == 0 and #Fake.by_class(empty, "is-rest") == 1)
end

-- Project order is the project cards' order with their sort (`Row.sorted`),
-- not the order the rows came in (user, 2026-11-24).
do
	local two = Facts.columns({
		layers = { forge = { ["/w/a"] = { pr = 1, is = 0 }, ["/w/b"] = { pr = 3, is = 0 } }, repos = {}, providers = {}, have = { forge = true } } :: any,
		on = { forge = true }, ui = {}, now = NOW, recent_s = 30 * 86400,
		working = function() return 0 end, age = function(t: number): string return tostring(t) end,
		short_age = function(t: number): string return tostring(t) end, carded = function(): boolean return true end,
	})
	local sorted_rows: { LayerCards.Row } = {
		{ cwd = "/w/a", name = "a", page = "page-open=a", sorted = 2 },
		{ cwd = "/w/b", name = "b", page = "page-open=b", sorted = 1 },
	}
	local function order(pick: any): string
		local c = { settings = {}, logos = {}, ui = { vm_lines = { forge = pick } } } :: any
		local card = Fake.by_key(U.div("root", LayerCards.render(c, two, sorted_rows, 3, bits) :: { any }, "projects"), "l-forge") :: Fake.Node
		return table.concat(lines(card), ",")
	end
	check("Project order follows the project cards' sort", order({ key = "project" }) == "page-open=b,page-open=a", order({ key = "project" }))
	check("Project order turned round", order({ key = "project", rev = true }) == "page-open=a,page-open=b", order({ key = "project", rev = true }))
end

T.done()
