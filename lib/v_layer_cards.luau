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

-- The j/k stops of the last render, in reading order (the bands, then each
-- column top down; inside a card its lines as drawn, the quiet line none):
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

local function card(col: Facts.Column, rows: { Row }, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): (any?, number, number, { CardStop })
	local by: { [string]: Row } = {}
	local order: { string } = {}
	for _, row in rows do
		by[row.cwd] = row
		table.insert(order, row.cwd)
	end
	local lines = Facts.lines(col, order)
	if #lines == 0 then return nil, 0, 1, {} end
	local available = Shapes.available(col)
	local view = LayerViews.view(ctx.ui, col, available)
	local head = U.div("ar-phead is-static", {
		U.el("span", { class = "ar-ptile is-repos" }, { U.icon(col.icon) }),
		U.text("ar-pname", col.label, "name"),
		U.text("ar-pstate", tostring(#lines), "n"),
	}, "head")
	local kids: { any } = { head }
	local quiet: { Row } = {}
	local loud: { Facts.Line } = {}
	for _, l in lines do
		if l.cell.quiet then table.insert(quiet, by[l.cwd]) else table.insert(loud, l) end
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
	local class = "ar-pbox ar-lcard is-" .. view.shape .. (if view.span > 1 then " is-span" .. tostring(view.span) else "")
	return U.div(class, kids, "l-" .. col.id), height, view.span, stops
end

-- The view's columns of cards (the `projects` scroller's children), or nil
-- when no layer is on or no folder has facts. `columns`: Projects.COLUMNS.
-- Cards wider than one column (a layer's or your choice, lib/layer_views.luau)
-- go first, each in a band across the columns with the next
-- one-column cards filling the band's room; the rest stack in the columns.
function LayerCards.render(ctx: C.ViewCtx, cols: { Facts.Column }, rows: { Row }, columns: number, bit_nodes: (Facts.Cell) -> { any }): { any }?
	local cards: { { node: any, height: number, span: number, id: string, stops: { CardStop } } } = {}
	LayerCards.where = {}
	LayerCards.stops = {}
	for _, col in cols do
		local node, height, span, stops = card(col, rows, ctx, bit_nodes)
		if node ~= nil then
			node.p.class ..= " ar-ord-" .. tostring(#cards + 1)
			table.insert(cards, { node = node, height = height, span = math.min(span, columns), id = col.id, stops = stops })
		end
	end
	if #cards == 0 then return nil end
	local function place(c: { id: string, stops: { CardStop } }, where: string)
		LayerCards.where[c.id] = where
		for _, s in c.stops do
			table.insert(LayerCards.stops, { file = s.file, act = s.act, path = "main.app.body.projects.inner." .. where .. ".l-" .. c.id .. s.suffix })
		end
	end
	local out: { any } = {}
	local used: { boolean } = {}
	for i, c in cards do
		if c.span < 2 or used[i] then continue end
		used[i] = true
		local band: { any } = { c.node }
		-- The band's cards in the layers' order, as `ar-ord-<n>` draws them.
		local members: { number } = { i }
		local room = columns - c.span
		for j, other in cards do
			if room <= 0 then break end
			if not used[j] and other.span <= room then
				used[j] = true
				room -= other.span
				table.insert(band, other.node)
				table.insert(members, j)
			end
		end
		table.sort(members)
		for _, m in members do place(cards[m], "band" .. tostring(i)) end
		table.insert(out, U.div("ar-lband", band, "band" .. tostring(i)))
	end
	local stacks: { { any } } = {}
	local in_stack: { { any } } = {}
	local heights: { number } = table.create(columns, 0)
	for k = 1, columns do
		stacks[k] = {}
		in_stack[k] = {}
	end
	for i, c in cards do
		if used[i] then continue end
		local k = 1
		for j = 2, columns do
			if heights[j] < heights[k] then k = j end
		end
		table.insert(stacks[k], c.node)
		table.insert(in_stack[k], c)
		heights[k] += c.height
	end
	-- Reading order: each column top down, the left one first.
	for k, stack in stacks do
		for _, c in in_stack[k] do place(c, "c" .. tostring(k)) end
		table.insert(out, U.div("ar-pcol", stack, "c" .. tostring(k)))
	end
	return out
end

return LayerCards
