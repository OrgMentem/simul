--!strict
-- The shapes a layer's card can take besides its list (dev/composable-
-- projects-view.md, "Layer views"),
-- and the small trend a line can carry. A layer gives values per folder
-- (`cols`, `vals`) and totals; Simul draws them:
--
--   table  Tern's table: a row per folder, a column per value (meters and
--          trends as Tern's meter and spark cells, one scale per column).
--   bars   a line per folder with a bar for one value (`view.bar`), widths
--          on one scale; Simul's CSS (`is-w<0–20>`), as Tern's own bars node
--          has no labels (Tern 0.9.29 probe, skill ui-engine.md).
--   stats  the layer's totals as Tern's stats tiles, above a table or bars.
--
-- Tern's chart builders are not in lib/ui.luau's frozen set, so they come
-- from `tern.ui` here; the view tests never reach a shape other than list.
local C = require("./contracts")
local Facts = require("./facts")
local U = require("./ui")

local Shapes = {}

-- A folder's row as the layer card draws it (lib/v_layer_cards.luau Row).
export type Row = { cwd: string, name: string, act: string }

local function ui(): any
	return (tern :: any).ui
end

-- A folder's node key on a layer card (a line or a bar): hex, as a folder
-- can hold dots, which a node path cannot.
function Shapes.folder_key(cwd: string): string
	return "f" .. (string.gsub(cwd, ".", function(char: string): string
		return string.format("%02x", string.byte(char))
	end))
end

-- The projects cursor's id for one layer's facts about one folder: its line
-- in cards by layer and its row on the project card share it, so the cursor
-- keeps its place across the pivot (`ui.cursor_file`, Projects.order).
function Shapes.stop_id(layer: string, cwd: string): string
	return "layer:" .. layer .. ":" .. cwd
end

-- Whether `id` is such a stop (not a past session's file).
function Shapes.is_stop(id: string?): boolean
	return id ~= nil and string.sub(id, 1, 6) == "layer:"
end

-- The shapes a column can take: a list always; a table with values; bars
-- with a number to draw.
function Shapes.available(col: Facts.Column): { string }
	local out = { "list" }
	if #col.cols > 0 then
		table.insert(out, "table")
		if Shapes.bar_col(col) ~= nil then table.insert(out, "bars") end
	end
	return out
end

-- The value the bars draw: the view's `bar`, else the first plain number.
function Shapes.bar_col(col: Facts.Column): C.LayerCol?
	local want = col.view.bar
	for _, c in col.cols do
		if c.id == want and (c.kind == nil or c.kind == "num" or c.kind == "money") then return c end
	end
	for _, c in col.cols do
		if c.kind == nil or c.kind == "num" or c.kind == "money" then return c end
	end
	return nil
end

-- The column's first trend, if it has one (the lines' small chart).
function Shapes.trend_col(col: Facts.Column): C.LayerCol?
	for _, c in col.cols do
		if c.kind == "trend" then return c end
	end
	return nil
end

local function num(v: any): number
	return if type(v) == "number" then v else 0
end

function Shapes.text(c: C.LayerCol, v: any): string
	if type(v) ~= "number" then return if type(v) == "string" then v else "" end
	if c.kind == "money" then
		return if v >= 100 then string.format("$%d", math.floor(v + 0.5)) else string.format("$%.2f", v)
	end
	if v == math.floor(v) then return tostring(v) end
	return string.format("%.1f", v)
end

-- The largest value of `id` over the cells (a trend: over every point), so
-- every line and row shares one scale.
function Shapes.max_of(col: Facts.Column, id: string): number
	local top = 0
	for _, cell in col.cells do
		local v = if cell.vals ~= nil then cell.vals[id] else nil
		if type(v) == "table" then
			for _, x in v do top = math.max(top, num(x)) end
		else
			top = math.max(top, num(v))
		end
	end
	return top
end

-- A small trend: a bar per point, heights in nine steps of the shared top
-- (`is-h0`–`is-h8`). Nil without points.
function Shapes.trend(values: any, top: number, title: string?): any?
	if type(values) ~= "table" or #values == 0 then return nil end
	local kids: { any } = {}
	for i, v in values do
		local h = if top > 0 then math.floor(num(v) / top * 8 + 0.5) else 0
		if num(v) > 0 and h == 0 then h = 1 end
		table.insert(kids, U.el("span", { class = "ar-tr-b is-h" .. tostring(h), key = tostring(i) }))
	end
	return U.el("span", { class = "ar-trend", key = "trend", title = title }, kids)
end

-- The layer's first trend for one cell, on the layer's scale, or nil.
local function cell_trend(col: Facts.Column, cell: Facts.Cell): any?
	local tc = if cell.vals ~= nil then Shapes.trend_col(col) else nil
	if tc == nil or cell.vals == nil then return nil end
	return Shapes.trend(cell.vals[tc.id], Shapes.max_of(col, tc.id), tc.label)
end

-- A cell's facts as both pivots draw them (a folder's line in cards by
-- layer, the layer's row in cards by project): its bits, a button when the
-- layer gives a tap, and at most one chart, the layer's first trend.
function Shapes.facts(col: Facts.Column, cell: Facts.Cell, bit_nodes: (Facts.Cell) -> { any }, trends: boolean): { any }
	local bits = U.div("ar-lbits", bit_nodes(cell), "bits")
	if cell.act ~= nil then
		bits.p.actions = { click = cell.act }
		bits.p.class ..= " is-go"
	end
	local out: { any } = { bits }
	local trend = if trends then cell_trend(col, cell) else nil
	if trend ~= nil then table.insert(out, trend) end
	return out
end

-- A layer's widget on the line under a project card's header: its icon,
-- the bits the layer gives its widget (else its first) and its trend. Nil
-- when the layer gives it no bits.
function Shapes.widget(col: Facts.Column, cell: Facts.Cell, bit_nodes: (Facts.Cell) -> { any }): any?
	local bits = cell.widget or { cell.bits[1] }
	if #bits == 0 then return nil end
	local first: Facts.Cell = table.clone(cell)
	first.bits = bits
	local kids: { any } = {
		U.el("span", { class = "ar-picon" }, { U.icon(col.icon) }),
		U.div("ar-lbits", bit_nodes(first), "bits"),
	}
	local trend = cell_trend(col, cell)
	if trend ~= nil then table.insert(kids, trend) end
	return U.el("span", { class = "ar-lgroup is-widget", key = col.id, title = col.label .. ": " .. cell.title }, kids)
end

-- The layer's totals as Tern's stats tiles, or nil.
local function stats(col: Facts.Column): any?
	if col.totals == nil or #col.totals == 0 then return nil end
	return U.div("ar-lstats", { ui().stats(col.totals) }, "stats")
end

local function table_body(col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx): any
	local heads: { any } = { { id = "name", head = "Project", grow = 1, priority = 9, truncate = "end" } }
	local tops: { [string]: number } = {}
	for i, c in col.cols do
		local align = if c.kind == "meter" or c.kind == "trend" then "start" else "end"
		table.insert(heads, { id = c.id, head = c.label, align = align, priority = #col.cols - i, grow = if c.kind == "meter" then 1 else 0 })
		if c.kind == "trend" then tops[c.id] = Shapes.max_of(col, c.id) end
	end
	local rows: { any } = {}
	for _, l in lines do
		local row = by[l.cwd]
		local cells: { any } = { C.project_label(ctx.settings, row.name) }
		local vals = l.cell.vals or {}
		for _, c in col.cols do
			local v = vals[c.id]
			if c.kind == "meter" then
				table.insert(cells, ui().meter_cell(math.clamp(num(v), 0, 1)))
			elseif c.kind == "trend" then
				table.insert(cells, if type(v) == "table" then { spark = { values = v, max = tops[c.id] } } else "")
			else
				table.insert(cells, Shapes.text(c, v))
			end
		end
		table.insert(rows, { id = l.cwd, cells = cells, title = l.cell.title })
	end
	-- The cursor on one of its rows draws it selected; a click on a row
	-- sends `select` (roster: the row's own act).
	local selected: string? = nil
	for _, l in lines do
		if ctx.ui.cursor_file == Shapes.stop_id(col.id, l.cwd) then selected = l.cwd end
	end
	return U.div("ar-ltable", { ui().table(heads, rows, { selectable = true, selected = selected }) }, "table")
end

-- The order a shape draws its lines in (and so the order j/k steps them):
-- a bar chart reads largest first, whatever the lines' weight; the others
-- keep the weight's order.
function Shapes.order(shape: string, col: Facts.Column, lines: { Facts.Line }): { Facts.Line }
	local c = if shape == "bars" then Shapes.bar_col(col) else nil
	if c == nil then return lines end
	local id = c.id
	local sorted = table.clone(lines)
	table.sort(sorted, function(a: Facts.Line, b: Facts.Line): boolean
		local va, vb = num((a.cell.vals or {})[id]), num((b.cell.vals or {})[id])
		if va ~= vb then return va > vb end
		return a.rank < b.rank
	end)
	return sorted
end

local function bars_body(col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx): { any }
	local c = Shapes.bar_col(col)
	if c == nil then return {} end
	local top = Shapes.max_of(col, c.id)
	local out: { any } = {}
	for _, l in Shapes.order("bars", col, lines) do
		local row = by[l.cwd]
		local v = num((l.cell.vals or {})[c.id])
		local w = if top > 0 then math.floor(v / top * 20 + 0.5) else 0
		if v > 0 and w == 0 then w = 1 end
		local label = C.project_label(ctx.settings, row.name)
		local kids: { any } = {}
		local tile = U.tile(row.name, ctx.logos, label, ctx.settings)
		if tile ~= nil then table.insert(kids, tile) end
		table.insert(kids, U.text("ar-pname", label, "name"))
		table.insert(kids, U.el("span", { class = "ar-bar", key = "bar" }, { U.el("span", { class = "ar-bar-fill is-w" .. tostring(w) }) }))
		table.insert(kids, U.text("ar-bar-v", Shapes.text(c, v), "v"))
		local cursor = ctx.ui.cursor_file == Shapes.stop_id(col.id, l.cwd)
		table.insert(out, U.el("div", { class = "ar-prow ar-lline ar-lbar" .. (if cursor then " is-cursor" else ""), key = Shapes.folder_key(l.cwd), title = l.cell.title, actions = { click = row.act } }, kids))
	end
	return out
end

-- The card body of a shape other than a list: totals first, then the table
-- or the bars of the lines given (the layer's quiet ones are folded by the
-- caller).
function Shapes.body(shape: string, col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx): { any }
	local out: { any } = {}
	local s = stats(col)
	if s ~= nil then table.insert(out, s) end
	if shape == "table" then
		table.insert(out, table_body(col, lines, by, ctx))
	elseif shape == "bars" then
		for _, node in bars_body(col, lines, by, ctx) do table.insert(out, node) end
	end
	return out
end

return Shapes
