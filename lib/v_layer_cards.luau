--!strict
-- The projects view by layer (dev/composable-projects-view.md): a card per
-- layer that is on, a line per folder that the layer has facts about. The
-- same fact table (lib/facts.luau) feeds the cards by project, so a layer
-- reads the same in both pivots. The rows are the project cards' folders in
-- their order (find and areas already applied), then, with the repos chip on,
-- the repositories without a card.
--
-- A card lists its folders heaviest first; the folders whose facts the layer
-- calls quiet share one line at its foot (design B of the layer-cards prototype;
-- user, 2026-11-20: "B is the best base. but let the layer decide what gets
-- hidden").
--
-- Node keys: `projects` > `c<k>` (a column) or `band<i>` > `l-<layer id>` >
-- `head`, then one line per folder keyed by its folder (`f<hex>`) and
-- `quiet`. A tap on a line opens the project's page (a repo: the git block);
-- a tap on its facts does the cell's own act (git: the git block). The lines
-- are j/k stops (LayerCards.stops), ⏎ their tap; the quiet line is none.
local C = require("./contracts")
local Facts = require("./facts")
local Shapes = require("./v_layer_shapes")
local LayerViews = require("./layer_views")
local U = require("./ui")

local LayerCards = {}
-- The key of the band or column each layer's card went into at the last
-- render, so the roster can scroll a card into view while its sheet is open
-- (`main.app.body.projects.inner.<where>.l-<id>`).
LayerCards.where = {} :: { [string]: string }

-- The j/k stops of the last render, card by card in the layers' order
-- (inside a card its lines as drawn, the quiet line none):
-- the cursor id (Shapes.stop_id), the node to reveal and the line's act.
-- A table's rows reveal the table, which keeps its selected row in view.
export type Stop = { file: string, path: string, act: string }
LayerCards.stops = {} :: { Stop }

-- One row of the table: a folder, the name its tile and label come from,
-- and what a tap on its line does.
export type Row = { cwd: string, name: string, act: string }

local HEIGHT = { head = 41, line = 28, gap = 14 }

-- A stop before its card has its place: its id, act and path below the card.
type CardStop = { file: string, act: string, suffix: string }

-- A folder's line: its tile and name, then the cell's facts as cards by
-- project draw them on the layer's own row (Shapes.facts).
local function line(row: Row, col: Facts.Column, cell: Facts.Cell, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): any
	local label = C.project_label(ctx.settings, row.name)
	local kids: { any } = {}
	local tile = U.tile(row.name, ctx.logos, label, ctx.settings)
	if tile ~= nil then table.insert(kids, tile) end
	table.insert(kids, U.text("ar-pname", label, "name"))
	for _, node in Shapes.facts(col, cell, bit_nodes, true) do table.insert(kids, node) end
	local cursor = ctx.ui.cursor_file == Shapes.stop_id(col.id, row.cwd)
	return U.el("div", { class = "ar-prow ar-lline" .. (if cursor then " is-cursor" else ""), key = Shapes.folder_key(row.cwd), title = cell.title, actions = { click = row.act } }, kids)
end

-- The quiet folders: a count, then their names.
local function quiet_line(rows: { Row }, ctx: C.ViewCtx): any
	local names: { string } = {}
	for _, row in rows do table.insert(names, C.project_label(ctx.settings, row.name)) end
	return U.el("div", { class = "ar-prow ar-lquiet", key = "quiet", title = table.concat(names, ", ") }, {
		U.text("ar-pstate", tostring(#rows) .. " quiet", "n"),
		U.text("ar-lquiet-names", table.concat(names, " · "), "names"),
	})
end

local function card(col: Facts.Column, rows: { Row }, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): (any?, number, { CardStop })
	local by: { [string]: Row } = {}
	local order: { string } = {}
	for _, row in rows do
		by[row.cwd] = row
		table.insert(order, row.cwd)
	end
	local lines = Facts.lines(col, order)
	if #lines == 0 then return nil, 0, {} end
	local available = Shapes.available(col)
	local view = LayerViews.view(ctx.ui, col, available)
	-- Bars name the fact they draw (Shapes.bar_col: your first number fact).
	local bar = if view.shape == "bars" then Shapes.bar_col(col) else nil
	local head = U.div("ar-phead is-static", {
		U.el("span", { class = "ar-ptile is-repos" }, { U.icon(col.icon) }),
		U.text("ar-pname", col.label .. (if bar ~= nil then " · " .. bar.label else ""), "name"),
		U.text("ar-pstate", tostring(#lines), "n"),
	}, "head")
	local kids: { any } = { head }
	local quiet: { Row } = {}
	local loud: { Facts.Line } = {}
	-- A list line with none of the facts you picked joins the quiet ones.
	for _, l in lines do
		if l.cell.quiet or (view.shape == "list" and #l.cell.bits == 0) then table.insert(quiet, by[l.cwd]) else table.insert(loud, l) end
	end
	local height = HEIGHT.head + HEIGHT.gap
	local stops: { CardStop } = {}
	for _, l in Shapes.order(view.shape, col, loud) do
		table.insert(stops, { file = Shapes.stop_id(col.id, l.cwd), act = by[l.cwd].act, suffix = if view.shape == "table" then ".table" else "." .. Shapes.folder_key(l.cwd) })
	end
	if view.shape == "list" then
		for _, l in loud do
			table.insert(kids, line(by[l.cwd], col, l.cell, ctx, bit_nodes))
		end
		height += #loud * HEIGHT.line
	else
		for _, node in Shapes.body(view.shape, col, loud, by, ctx) do table.insert(kids, node) end
		height += #loud * HEIGHT.line + (if col.totals ~= nil then 90 else 0) + (if view.shape == "table" then 30 else 0)
	end
	if #quiet > 0 then
		table.insert(kids, quiet_line(quiet, ctx))
		height += HEIGHT.line
	end
	return U.div("ar-pbox ar-lcard is-" .. view.shape, kids, "l-" .. col.id), height, stops
end

-- The view's columns of cards (the `projects` scroller's children), or nil
-- when no layer is on or no folder has facts. `columns`: Projects.COLUMNS.
-- Cards go in the layers' order (lib/layer_views.luau), each into the
-- shortest column so far; a narrow pane dissolves the columns and
-- `ar-ord-<n>` keeps that order.
function LayerCards.render(ctx: C.ViewCtx, cols: { Facts.Column }, rows: { Row }, columns: number, bit_nodes: (Facts.Cell) -> { any }): { any }?
	local cards: { { node: any, height: number, id: string, stops: { CardStop } } } = {}
	LayerCards.where = {}
	LayerCards.stops = {}
	for _, col in cols do
		local node, height, stops = card(col, rows, ctx, bit_nodes)
		if node ~= nil then
			node.p.class ..= " ar-ord-" .. tostring(#cards + 1)
			table.insert(cards, { node = node, height = height, id = col.id, stops = stops })
		end
	end
	if #cards == 0 then return nil end
	local stacks: { { any } } = {}
	local heights: { number } = table.create(columns, 0)
	for k = 1, columns do stacks[k] = {} end
	for _, c in cards do
		local k = 1
		for j = 2, columns do
			if heights[j] < heights[k] then k = j end
		end
		table.insert(stacks[k], c.node)
		heights[k] += c.height
		LayerCards.where[c.id] = "c" .. tostring(k)
	end
	local out: { any } = {}
	for k, stack in stacks do table.insert(out, U.div("ar-pcol", stack, "c" .. tostring(k))) end
	-- j/k go card by card in the layers' order, as project cards go and as
	-- a narrow pane shows them, each line at its card's place.
	for _, c in cards do
		local where = LayerCards.where[c.id]
		for _, s in c.stops do
			table.insert(LayerCards.stops, { file = s.file, act = s.act, path = "main.app.body.projects.inner." .. where .. ".l-" .. c.id .. s.suffix })
		end
	end
	return out
end

return LayerCards
