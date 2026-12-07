--!strict
-- The Projects view by layer shows one card per enabled layer and a line for
-- each folder that has facts for it. Both layouts use the same fact table
-- (lib/facts.luau). Rows come from the project cards after Find and sphere
-- filters apply, followed by repositories without a card if Repos is on.
--
-- A card lists its folders heaviest first. The layer decides which folders
-- are quiet. Those folders share one line at the foot of the card.
--
-- Node keys: `projects` > `c<k>` (a column) or `band<i>` > `l-<layer id>` >
-- `head`, then one line per folder keyed by its folder (`f<hex>`) and
-- `quiet`. While a phone in landscape holds the pane, the Mac's columns go
-- in `mac` and the phone's two in `ph` (LayerCards.render `fit`). A line
-- runs the provider's tap or opens the project's page;
-- a tap on a built-in's facts does its own act (git: the git block). The lines
-- are j/k stops, ⏎ their tap; the quiet line is none.
local C = require("./contracts")
local Facts = require("./facts")
local Shapes = require("./v_layer_shapes")
local Columns = require("./v_layer_columns")
local LayerViews = require("./layer_views")
local Lines = require("./line_order")
local U = require("./ui")

local LayerCards = {}
-- A line j/k can move to: an agent (`pane`), a past session (`file`) or a
-- layer line (`file` is its Shapes.stop_id). Tables reveal the table itself.
-- `act` is the layer line's Enter action, nil when it has none.
export type Entry = { pane: number?, file: string?, path: string, box: number, act: string? }
type Navigation = { paths: { [string]: string }, order: { Entry } }
local navigation: { [C.Ui]: Navigation } = setmetatable({}, { __mode = "k" }) :: any
local NO_STOPS = table.freeze({} :: { Entry })

function LayerCards.order(ui: C.Ui): { Entry }
	local drawn = navigation[ui]
	return if drawn ~= nil then drawn.order else NO_STOPS
end

function LayerCards.card_path(ui: C.Ui, id: string): string?
	local drawn = navigation[ui]
	return if drawn ~= nil then drawn.paths[id] else nil
end

function LayerCards.clear(ui: C.Ui)
	navigation[ui] = nil
end

-- One row holds the folder and the name used for its tile and label.
-- `page` opens the project's page. `group` names the sphere when the view
-- groups by sphere. `sorted` records the folder's place among the sorted
-- project cards when the lines use Project order (lib/line_order.luau).
export type Row = { cwd: string, name: string, page: string, group: string?, sorted: number? }

local HEIGHT = { head = 41, line = 28, wrap = 20, gap = 14, item = 30, group = 26, legend = 20 }
-- A list line's room beside its tile: the line's margins and padding
-- (2 × 12 px), the tile and its gap (projects.css `.ar-prow`, `.ar-ptile`).
local LINE_PAD = 52

-- A stop before its card has its place: its id, act and path below the card.
type CardStop = { file: string, act: string?, suffix: string }

-- A folder's line: its tile, then its name (a tap opens the project's
-- page) and its facts in the card's columns (lib/v_layer_columns.luau).
-- The rest of the line does the cell's own act, or nothing.
local function line(row: Row, col: Facts.Column, cell: Facts.Cell, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }, spec: Columns.Spec): any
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
	if #items == 0 then return node end
	table.insert(items, 1, node)
	return U.div("ar-lblock", items, Shapes.folder_key(row.cwd))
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

type Run = { name: string?, lines: { Facts.Line }, table_key: string? }
type CardPlan = {
	col: Facts.Column,
	by: { [string]: Row },
	lines: { Facts.Line },
	shape: string,
	quiet: { Row },
	quiet_open: boolean,
	runs: { Run },
	stops: { CardStop },
	spec: Columns.Spec?,
}

local function plan_card(col: Facts.Column, rows: { Row }, ctx: C.ViewCtx): CardPlan?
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
	if #lines == 0 then return nil end
	local view = LayerViews.view(ctx.ui, col, Shapes.available(col))
	lines = Lines.apply(ctx.ui, col, lines, view.shape)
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
	-- Keep the layer's sort within each display sphere. Draw Other last.
	local runs: { Run } = {}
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
	local stops: { CardStop } = {}
	for _, run in runs do
		run.table_key = if view.shape ~= "table" then nil elseif run.name == nil then "table" else "table-" .. run.name
		for _, l in run.lines do
			table.insert(stops, {
				file = Shapes.stop_id(col.id, l.cwd),
				act = l.cell.act,
				suffix = "." .. (run.table_key or Shapes.folder_key(l.cwd)),
			})
		end
	end
	local spec = if view.shape == "list" then Columns.spec(col, lines, function(cwd: string): string
		return C.project_label(ctx.settings, by[cwd].name)
	end) else nil
	return { col = col, by = by, lines = lines, shape = view.shape, quiet = quiet, quiet_open = quiet_open, runs = runs, stops = stops, spec = spec }
end

-- `width`: the column's px, nil when the pane's size is not known. A list
-- line without room for its row beside the name puts the row under it
-- (lib/v_layer_columns.luau); all of a card's lines then do.
local function height_of(plan: CardPlan, ui: C.Ui, width: number?): number
	local col, shape, spec = plan.col, plan.shape, plan.spec
	local height = HEIGHT.head + HEIGHT.gap
	local line_h = HEIGHT.line
	if spec ~= nil and width ~= nil and Columns.wraps(spec, width - LINE_PAD) then
		line_h += HEIGHT.wrap
	end
	local bar = if shape == "bars" then Shapes.bar_col(col) else nil
	if bar ~= nil and bar.stack ~= nil then height += HEIGHT.legend end
	for _, action in col.actions or {} do
		if action.kind ~= "refresh" or col.refresh ~= nil then
			height += HEIGHT.line
			break
		end
	end
	if shape ~= "list" and col.totals ~= nil and #col.totals > 0 then height += 90 end
	for _, run in plan.runs do
		if run.name ~= nil then height += HEIGHT.group end
		height += #run.lines * line_h
		if shape == "list" then
			for _, l in run.lines do
				local items = l.cell.items
				if items == nil or #items == 0 then continue end
				local count, more = Shapes.visible_items(col.id, l.cwd, #items, ui)
				height += (count + (if more ~= nil then 1 else 0)) * HEIGHT.item
			end
		elseif shape == "table" then
			height += 30
		end
	end
	if #plan.quiet > 0 then height += HEIGHT.line end
	return height
end

local function card(plan: CardPlan, ctx: C.ViewCtx, bit_nodes: (Facts.Cell) -> { any }): any
	local col, by, shape, spec = plan.col, plan.by, plan.shape, plan.spec
	local bar = if shape == "bars" then Shapes.bar_col(col) else nil
	local legend = if bar ~= nil then Shapes.legend(col) else nil
	local label = col.label .. (if bar ~= nil and legend == nil then " · " .. bar.label else "")
	local head_kids: { any } = {
		U.el("span", { class = "ar-ptile is-repos" }, { U.icon(col.icon) }),
		U.el("span", { class = "ar-pname", text = label, title = label, key = "name" }),
		U.text("ar-pstate", tostring(#plan.lines), "n"),
		U.div("ar-fill", {}, "fill"),
	}
	for _, node in Lines.head(ctx, col, shape) do table.insert(head_kids, node) end
	local kids: { any } = { U.div("ar-phead is-static", head_kids, "head") }
	local head_acts = Shapes.actions(col, nil, nil, col.actions)
	if head_acts ~= nil then table.insert(kids, head_acts) end
	if legend ~= nil then table.insert(kids, legend) end
	-- Table and bar totals appear once, before any sphere groups.
	local totals = if shape ~= "list" then Shapes.stats(col) else nil
	if totals ~= nil then table.insert(kids, totals) end
	local table_spec = if shape == "table" then Shapes.table_spec(col) else nil
	for _, run in plan.runs do
		if run.name ~= nil then
			local g = run.name :: string
			local note = if col.notes ~= nil then col.notes[g] else nil
			table.insert(kids, U.div("ar-lsphere", {
				U.text("ar-lsphere-n", if g == "" then "Other" else g, "n"),
				if note ~= nil then U.el("span", { class = "ar-lsphere-w", key = "w", text = note, title = note }) else nil,
			}, "g-" .. g))
		end
		if shape == "list" then
			for _, l in run.lines do
				table.insert(kids, line(by[l.cwd], col, l.cell, ctx, bit_nodes, spec :: Columns.Spec))
			end
		else
			for _, node in Shapes.body(shape, col, run.lines, by :: any, ctx, table_spec, run.table_key) do table.insert(kids, node) end
		end
	end
	if #plan.quiet > 0 then
		table.insert(kids, quiet_line(plan.quiet, ctx, col.id, plan.quiet_open))
	end
	return U.div("ar-pbox ar-lcard is-" .. shape, kids, "l-" .. col.id)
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

-- Each card's column: the shortest so far by estimated height, the cards
-- in order. Each band starts its columns again.
local function place(cards: { CardPlan }, columns: number, width: number?, ui: C.Ui): { number }
	local at: { number } = table.create(#cards, 1)
	local heights: { number } = {}
	for i, plan in cards do
		if (i - 1) % LayerCards.BAND == 0 then heights = table.create(columns, 0) end
		local k = 1
		for j = 2, columns do
			if heights[j] < heights[k] then k = j end
		end
		at[i] = k
		heights[k] += height_of(plan, ui, width)
	end
	return at
end

-- The pane's size for the placement. `width`: the px of one of the Mac's
-- columns. `phone`: the px of one of a phone's two columns while a phone in
-- landscape holds the pane, else nil. Tern sends one tree to every client,
-- and the Mac's column count follows the Mac's size (Contracts.desk), so the
-- phone then gets its own copy of the cards in two columns (layers.css
-- `ar-lphone`); paths and j/k follow the copy, the client in hand.
export type Fit = { width: number?, phone: number? }
-- The columns of a pane of 1100 px or less, the Mac's or a phone's.
LayerCards.NARROW_COLUMNS = 2

-- The view's columns of cards (the `projects` scroller's children), or nil
-- when no layer is on or no folder has facts. `columns`: the Mac's count.
-- Cards go in the layers' order (lib/layer_views.luau), each into the
-- shortest column so far; a narrow pane dissolves the columns.
function LayerCards.render(ctx: C.ViewCtx, cols: { Facts.Column }, rows: { Row }, columns: number, bit_nodes: (Facts.Cell) -> { any }, drawn: boolean?, fit: Fit?): ({ any }?, { Entry })
	local cards: { CardPlan } = {}
	local owner = ctx.ui_root or ctx.ui
	for _, col in cols do
		local plan = plan_card(col, rows, ctx)
		if plan ~= nil then table.insert(cards, plan) end
	end
	if #cards == 0 then
		if drawn ~= false then LayerCards.clear(owner) end
		return nil, NO_STOPS
	end
	local mac = place(cards, columns, if fit ~= nil then fit.width else nil, ctx.ui)
	local phone = if fit ~= nil and fit.phone ~= nil then place(cards, LayerCards.NARROW_COLUMNS, fit.phone, ctx.ui) else nil
	local at, root = mac, "main.app.body.projects.inner."
	if phone ~= nil then at, root = phone, root .. "ph." end
	local paths: { [string]: string } = {}
	local order: { Entry } = {}
	for i, plan in cards do
		local path = root .. LayerCards.band_prefix(i) .. "c" .. tostring(at[i]) .. ".l-" .. plan.col.id
		paths[plan.col.id] = path
		-- This is the reading order on a narrow pane, card by card.
		for _, s in plan.stops do
			table.insert(order, { file = s.file, act = s.act, box = 0, path = path .. s.suffix })
		end
	end
	table.freeze(order)
	if drawn == false then return nil, order end
	navigation[owner] = { paths = paths, order = order }
	local function grid(place_at: { number }, count: number): { any }
		return LayerCards.grid(#cards, count, function(stacks, first, last)
			for i = first, last do
				local node = card(cards[i], ctx, bit_nodes)
				node.p.class ..= LayerCards.order_class(i)
				table.insert(stacks[place_at[i]], node)
			end
		end)
	end
	if phone == nil then return grid(mac, columns), order end
	return {
		U.div("ar-lmac", grid(mac, columns), "mac"),
		U.div("ar-lphone", grid(phone, LayerCards.NARROW_COLUMNS), "ph"),
	}, order
end

return LayerCards
