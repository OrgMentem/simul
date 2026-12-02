--!strict
-- The projects view by layer (dev/composable-projects-view.md): a card per
-- layer that is on, a line per folder that the layer has facts about. The
-- same fact table (lib/facts.luau) feeds the cards by project, so a layer
-- reads the same in both pivots. The rows are the project cards' folders in
-- their order (find and spheres already applied), then, with the repos chip on,
-- the repositories without a card.
--
-- A card lists its folders heaviest first; the folders whose facts the layer
-- calls quiet share one line at its foot (design B of the layer-cards prototype;
-- user, 2026-11-20: "B is the best base. but let the layer decide what gets
-- hidden").
--
-- Node keys: `projects` > `c<k>` (a column) or `band<i>` > `l-<layer id>` >
-- `head`, then one line per folder keyed by its folder (`f<hex>`) and
-- `quiet`. A line runs the provider's tap or opens the project's page;
-- a tap on a built-in's facts does its own act (git: the git block). The lines
-- are j/k stops (LayerCards.stops), ⏎ their tap; the quiet line is none.
local C = require("./contracts")
local Facts = require("./facts")
local Shapes = require("./v_layer_shapes")
local Columns = require("./v_layer_columns")
local LayerViews = require("./layer_views")
local U = require("./ui")

local LayerCards = {}
-- The key of the band or column each layer's card went into at the last
-- render, so the roster can scroll a card into view while its sheet is open
-- (`main.app.body.projects.inner.<where>.l-<id>`).
LayerCards.where = {} :: { [string]: string }

-- The j/k stops of the last render, card by card in the layers' order
-- (inside a card its lines as drawn, the quiet line none):
-- the cursor id (Shapes.stop_id), the node to reveal and the line's act
-- (nil: ⏎ does nothing).
-- A table's rows reveal the table, which keeps its selected row in view.
export type Stop = { file: string, path: string, act: string? }
LayerCards.stops = {} :: { Stop }

-- One row of the table: a folder, the name its tile and label come from,
-- what a tap on its name does (`page`: the project's page), its sphere while
-- the view groups by sphere (`group`; dev/composable-projects-view.md row
-- 19), and its place among the project cards with their sort (`sorted`;
-- only while a card's lines go by Project order, lib/line_order.luau).
export type Row = { cwd: string, name: string, page: string, group: string?, sorted: number? }

local HEIGHT = { head = 41, line = 28, gap = 14, item = 30, group = 26, legend = 20 }

-- A stop before its card has its place: its id, act and path below the card.
type CardStop = { file: string, act: string?, suffix: string }

-- A folder's line: its tile, then its name (a tap opens the project's
-- page) and its facts in the card's columns (lib/v_layer_columns.luau).
-- The rest of the line does the cell's own act, or nothing.
local function line(row: Row, col: Facts.Column, cell: Facts.Cell, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }, spec: Columns.Spec): (any, number)
	local label = C.project_label(ctx.settings, row.name)
	local kids: { any } = {}
	local tile = U.tile(row.name, ctx.logos, label, ctx.settings)
	if tile ~= nil then table.insert(kids, tile) end
	-- Keep the source's status (for example "Probe failed") with a line
	-- that still needs attention but has none of the picked values.
	if #cell.bits == 0 and cell.own ~= nil and #cell.own > 0 then
		local shown = table.clone(cell)
		shown.bits = cell.own
		shown.picks = nil
		cell = shown
	end
	table.insert(kids, Columns.body(spec, Shapes.name(row, label), col, cell, bit_nodes))
	-- The folder's actions, then its items under the line.
	local acts = Shapes.actions(col, row.cwd, nil, cell.actions)
	if acts ~= nil then table.insert(kids, acts) end
	local cursor = ctx.ui.cursor_keys == true and ctx.ui.cursor_file == Shapes.stop_id(col.id, row.cwd)
	local items = Shapes.items(col, row.cwd, cell, ctx.ui)
	local act = cell.act
	local node = U.el("div", { class = "ar-prow ar-lline" .. (if cursor then " is-cursor" else "") .. (if act == nil then " is-still" else "") .. Shapes.mac(act, if cell.tap then cell.tap.kind else nil), key = if #items > 0 then "row" else Shapes.folder_key(row.cwd), title = cell.title, actions = if act ~= nil then { click = act } else nil }, kids)
	if #items == 0 then return node, HEIGHT.line end
	table.insert(items, 1, node)
	return U.div("ar-lblock", items, Shapes.folder_key(row.cwd)), HEIGHT.line + (#items - 1) * HEIGHT.item
end

-- The quiet folders: a count, then their names. A tap shows them as lines
-- of their own (after the loud ones, `layers=quiet:<layer>`), and a tap on
-- the line then left hides them again.
local function quiet_line(rows: { Row }, ctx: C.ViewCtx, id: string, open: boolean): any
	local names: { string } = {}
	for _, row in rows do table.insert(names, C.project_label(ctx.settings, row.name)) end
	return U.el("div", { class = "ar-prow ar-lquiet" .. (if open then " is-open" else ""), key = "quiet", title = if open then "Hide the quiet projects" else "Show the quiet projects: " .. table.concat(names, ", "), actions = { click = "layers=quiet:" .. id } }, {
		U.text("ar-pstate", tostring(#rows) .. " quiet", "n"),
		if open then U.icon("chevron-up") else U.text("ar-lquiet-names", table.concat(names, " · "), "names"),
	})
end

local function card(col: Facts.Column, rows: { Row }, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): (any?, number, { CardStop })
	local by: { [string]: Row } = {}
	local order: { string } = {}
	local groups: { string } = {}
	local seen: { [string]: boolean } = {}
	local grouped = false
	for _, row in rows do
		by[row.cwd] = row
		table.insert(order, row.cwd)
		local name = row.group
		if name ~= nil then
			grouped = true
			if name ~= "" and not seen[name] then
				seen[name] = true
				table.insert(groups, name)
			end
		end
	end
	if grouped then table.insert(groups, "") end
	-- Project order is the project cards' order, their sort included (user,
	-- 2026-11-24). The other orders keep the order before that sort as their tie.
	local pick = (ctx.ui.vm_lines or {})[col.id]
	if pick ~= nil and pick.key == "project" then
		local at: { [string]: number } = {}
		for i, cwd in order do at[cwd] = i end
		table.sort(order, function(a: string, b: string): boolean
			local sa, sb = by[a].sorted or math.huge, by[b].sorted or math.huge
			if sa ~= sb then return sa < sb end
			return at[a] < at[b]
		end)
	end
	local lines = Facts.lines(col, order)
	if #lines == 0 then return nil, 0, {} end
	local available = Shapes.available(col)
	local view = LayerViews.view(ctx.ui, col, available)
	-- A stacked bar names the parts in a legend below the title and actions.
	-- Other bars name the picked fact in the title.
	local bar = if view.shape == "bars" then Shapes.bar_col(col) else nil
	local legend = if bar ~= nil then Shapes.legend(col) else nil
	local label = col.label .. (if bar ~= nil and legend == nil then " · " .. bar.label else "")
	-- The lines in the card's own order (lib/line_order.luau), named by the
	-- chip at the head's end that opens that order's list.
	local Lines = require("./line_order")
	lines = Lines.apply(ctx.ui, col, lines, view.shape)
	-- One set of columns for all the card's lines.
	local spec = if view.shape == "list" then Columns.spec(col, lines, function(cwd: string): string
		return C.project_label(ctx.settings, by[cwd].name)
	end) else nil
	local head_kids: { any } = {
		U.el("span", { class = "ar-ptile is-repos" }, { U.icon(col.icon) }),
		U.el("span", { class = "ar-pname", text = label, title = label, key = "name" }),
		U.text("ar-pstate", tostring(#lines), "n"),
		U.div("ar-fill", {}, "fill"),
	}
	for _, node in Lines.head(ctx, col, view.shape) do table.insert(head_kids, node) end
	local kids: { any } = { U.div("ar-phead is-static", head_kids, "head") }
	local head_acts = Shapes.actions(col, nil, nil, col.actions)
	if head_acts ~= nil then table.insert(kids, head_acts) end
	if legend ~= nil then table.insert(kids, legend) end
	local quiet: { Row } = {}
	local hushed: { Facts.Line } = {}
	local loud: { Facts.Line } = {}
	-- cell.bits holds exactly the layer card's picked facts (LayerViews.row_facts).
	for _, l in lines do
		local cell = l.cell
		local empty = view.shape == "list" and #cell.bits == 0 and cell.weight <= 0
			and cell.tap == nil and (cell.actions == nil or #cell.actions == 0) and (cell.items == nil or #cell.items == 0)
			and (cell.own == nil or Facts.weight(cell.own) == 0)
		if cell.quiet or empty then
			table.insert(quiet, by[l.cwd])
			table.insert(hushed, l)
		else
			table.insert(loud, l)
		end
	end
	-- A tap on the quiet line shows the quiet folders after the loud ones.
	local quiet_open = #quiet > 0 and Shapes.is_open(ctx.ui, "quiet:" .. col.id)
	if quiet_open then
		for _, l in hushed do table.insert(loud, l) end
	end
	local height = HEIGHT.head + HEIGHT.gap + (if legend ~= nil then HEIGHT.legend else 0)
	if head_acts ~= nil then height += HEIGHT.line end
	local stops: { CardStop } = {}
	-- A table or bars card's totals, once above any sphere group.
	local totals = if view.shape ~= "list" then Shapes.stats(col) else nil
	if totals ~= nil then
		table.insert(kids, totals)
		height += 90
	end
	-- Keep the layer's sort within each display sphere. Draw Other last.
	local runs: { { name: string?, lines: { Facts.Line } } } = {}
	if grouped then
		local by_group: { [string]: { Facts.Line } } = {}
		for _, l in loud do
			local g = by[l.cwd].group or ""
			local mine = by_group[g]
			if mine == nil then
				mine = {}
				by_group[g] = mine
			end
			table.insert(mine, l)
		end
		for _, g in groups do
			if by_group[g] ~= nil then table.insert(runs, { name = g, lines = by_group[g] }) end
		end
	else
		table.insert(runs, { name = nil, lines = loud })
	end
	local table_spec = if view.shape == "table" then Shapes.table_spec(col) else nil
	for _, run in runs do
		local table_key = if table_spec == nil then nil elseif run.name == nil then "table" else "table-" .. run.name
		if run.name ~= nil then
			local g = run.name :: string
			local note = if col.notes ~= nil then col.notes[g] else nil
			table.insert(kids, U.div("ar-lsphere", {
				U.text("ar-lsphere-n", if g == "" then "Other" else g, "n"),
				if note ~= nil then U.el("span", { class = "ar-lsphere-w", key = "w", text = note, title = note }) else nil,
			}, "g-" .. g))
			height += HEIGHT.group
		end
		for _, l in run.lines do
			table.insert(stops, { file = Shapes.stop_id(col.id, l.cwd), act = l.cell.act, suffix = "." .. (table_key or Shapes.folder_key(l.cwd)) })
		end
		if view.shape == "list" then
			for _, l in run.lines do
				local node, h = line(by[l.cwd], col, l.cell, ctx, bit_nodes, spec :: Columns.Spec)
				table.insert(kids, node)
				height += h
			end
		else
			for _, node in Shapes.body(view.shape, col, run.lines, by :: any, ctx, table_spec, table_key) do table.insert(kids, node) end
			height += #run.lines * HEIGHT.line + (if view.shape == "table" then 30 else 0)
		end
	end
	if #quiet > 0 then
		table.insert(kids, quiet_line(quiet, ctx, col.id, quiet_open))
		height += HEIGHT.line
	end
	return U.div("ar-pbox ar-lcard is-" .. view.shape, kids, "l-" .. col.id), height, stops
end

-- Tern's el has no inline style, and order ignores typed attr() and calc().
-- A band uses complete rows at all column counts from one through six.
-- Keep the ordinal rules in projects.css in step with its size.
LayerCards.BAND = 60

function LayerCards.order_class(ordinal: number): string
	return " ar-ord-" .. tostring((ordinal - 1) % LayerCards.BAND + 1)
end

local function band_key(ordinal: number): string
	return "b" .. tostring(math.floor((ordinal - 1) / LayerCards.BAND) + 1)
end

function LayerCards.band_prefix(ordinal: number): string
	return if ordinal <= LayerCards.BAND then "" else band_key(ordinal) .. "."
end

-- A sphere stacks complete rows. A flat scroller owns the first row's
-- columns directly; each later band keeps its own narrow-layout ordinals.
function LayerCards.grid(count: number, columns: number, fill: ({ { any } }, number, number) -> (), sphere: boolean?): { any }
	local out: { any } = {}
	for first = 1, math.max(1, count), LayerCards.BAND do
		local stacks: { { any } } = {}
		for k = 1, columns do stacks[k] = {} end
		fill(stacks, first, math.min(first + LayerCards.BAND - 1, count))
		local cols = if first == 1 and not sphere then out else {}
		for k, stack in stacks do table.insert(cols, U.div("ar-pcol", stack, "c" .. tostring(k))) end
		if sphere then
			table.insert(out, U.div("ar-pgcols", cols, if first == 1 then "cols" else band_key(first)))
		elseif first > 1 then
			table.insert(out, U.div("ar-pband", cols, band_key(first)))
		end
	end
	return out
end

-- The view's columns of cards (the `projects` scroller's children), or nil
-- when no layer is on or no folder has facts. `columns`: Projects.COLUMNS.
-- Cards go in the layers' order (lib/layer_views.luau), each into the
-- shortest column so far; a narrow pane dissolves the columns.
function LayerCards.render(ctx: C.ViewCtx, cols: { Facts.Column }, rows: { Row }, columns: number, bit_nodes: (Facts.Cell) -> { any }): { any }?
	local cards: { { node: any, height: number, id: string, stops: { CardStop } } } = {}
	LayerCards.where = {}
	LayerCards.stops = {}
	for _, col in cols do
		local node, height, stops = card(col, rows, ctx, bit_nodes)
		if node ~= nil then
			node.p.class ..= LayerCards.order_class(#cards + 1)
			table.insert(cards, { node = node, height = height, id = col.id, stops = stops })
		end
	end
	if #cards == 0 then return nil end
	local out = LayerCards.grid(#cards, columns, function(stacks, first, last)
		local heights: { number } = table.create(columns, 0)
		local prefix = LayerCards.band_prefix(first)
		for i = first, last do
			local c = cards[i]
			local k = 1
			for j = 2, columns do
				if heights[j] < heights[k] then k = j end
			end
			table.insert(stacks[k], c.node)
			heights[k] += c.height
			LayerCards.where[c.id] = prefix .. "c" .. tostring(k)
		end
	end)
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
