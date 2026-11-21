--!strict
-- The shapes a layer's card can take besides its list (dev/composable-
-- projects-view.md, "Layer views"),
-- and the small trend a line can carry. A layer gives values per folder
-- (`cols`, `vals`) and totals; Simul draws them:
--
--   table  Tern's table: a row per folder, a column per value (meters and
--          trends as Tern's meter and spark cells, one scale per column).
--   bars   a line per folder with a bar for one value (`view.bar`), widths
--          on one scale; Simul's CSS flex weights, as Tern's own bars node
--          has no labels (Tern 0.9.29 probe, skill ui-engine.md).
--   stats  the layer's totals as Tern's stats tiles, above a table or bars.
--
-- Tern's chart builders are not in lib/ui.luau's frozen set, so they come
-- from `tern.ui` here; the view tests never reach a shape other than list.
local C = require("./contracts")
local Facts = require("./facts")
local LayerViews = require("./layer_views")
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

-- The facts the row slot picks (lib/layer_views.luau), which also make the
-- table's columns and choose the bars: each as its col (a provider's col,
-- a built-in's part); OWN as a column of the layer's own facts. A layer
-- whose row is empty or holds only its lines uses its suggested facts; with
-- `every`, one that suggests none gives every value it has (a table's
-- columns; the bars then keep the provider's `view.bar`).
local OWN_COL: C.LayerCol = { id = LayerViews.OWN, label = "Facts" }
function Shapes.picked(col: Facts.Column, every: boolean?): { C.LayerCol }
	local ids = LayerViews.row_facts(if col.slots ~= nil then col.slots.row else {}, col.view.facts, col.fact_cols, every)
	local out: { C.LayerCol } = {}
	for _, id in ids do
		if id == OWN_COL.id then
			table.insert(out, OWN_COL)
			continue
		end
		for _, c in col.fact_cols do
			if c.id == id and c.kind ~= "trend" then table.insert(out, c) end
		end
	end
	return out
end

-- The value the bars draw: the first picked fact that is a plain number
-- (a count, dollars or tokens) among the layer's values, else the view's
-- `bar`, else the first plain number.
local BARS: { [string]: boolean } = { num = true, money = true, tokens = true }
local function value_col(col: Facts.Column, id: string): C.LayerCol?
	for _, c in col.cols do
		if c.id == id and BARS[c.kind or "num"] then return c end
	end
	return nil
end
function Shapes.bar_col(col: Facts.Column): C.LayerCol?
	for _, p in Shapes.picked(col) do
		local c = value_col(col, p.id)
		if c ~= nil then return c end
	end
	local want = if col.view.bar ~= nil then value_col(col, col.view.bar) else nil
	if want ~= nil then return want end
	for _, c in col.cols do
		if BARS[c.kind or "num"] then return c end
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

-- A value in a table cell or beside a bar: its column names it, so no unit.
function Shapes.text(c: C.LayerCol, v: any): string
	return Facts.value_text(c, v, os.time(), true)
end

-- Fact columns belong to a single render. Drop their scale maps with them.
local maxima: { [any]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any

-- The largest value of `id` over the cells (a trend: over every point), so
-- every line and row shares one scale.
function Shapes.max_of(col: Facts.Column, id: string): number
	local by_id = maxima[col]
	if by_id == nil then
		by_id = {}
		maxima[col] = by_id
	elseif by_id[id] ~= nil then
		return by_id[id]
	end
	local top = 0
	for _, cell in col.cells do
		local v = if cell.vals ~= nil then cell.vals[id] else nil
		if type(v) == "table" then
			for _, x in v do top = math.max(top, num(x)) end
		else
			top = math.max(top, num(v))
		end
	end
	by_id[id] = top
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

-- Actions, items and stacked bars (0.198.0; dev/composable-projects-view.md
-- rows 16 to 18) ----------------------------------------------------------------
-- An action's act: `layer-act=<layer>|<folder>|<item key>|<n>` (an empty
-- folder: the card header's; an empty key: the folder line's), each field
-- with `%` and `|` escaped as `%25` and `%7C`. `<n>` is the action's place,
-- or `k` and its own `key` when it has one (a leftover worktree's Remove:
-- its path), so a click from a view drawn before the facts changed never
-- runs another action. The roster finds the action again in the fact table
-- (lib/layer_act.luau).
local function escape(s: string): string
	return (string.gsub(s, "[%%|]", function(ch: string): string return string.format("%%%02X", string.byte(ch)) end))
end
function Shapes.act_of(layer: string, cwd: string?, item: string?, n: number, key: string?): string
	return "layer-act=" .. escape(layer) .. "|" .. escape(cwd or "") .. "|" .. escape(item or "") .. "|"
		.. (if key ~= nil then "k" .. escape(key) else tostring(n))
end

-- A `refresh` the source cannot run is left out.
function Shapes.actions(col: Facts.Column, cwd: string?, item: string?, actions: { any }?): any?
	if actions == nil or #actions == 0 then return nil end
	local out: { any } = {}
	for n, a in actions do
		if a.kind == "refresh" and col.refresh == nil then continue end
		local kids: { any } = {}
		if a.icon ~= nil then table.insert(kids, U.icon(a.icon)) end
		if a.label ~= "" then table.insert(kids, U.el("span", { class = "ar-lact-l", text = a.label, title = a.label, key = "l" })) end
		table.insert(out, U.el("button", {
			key = "a" .. tostring(n),
			class = "ar-lact" .. (if a.label == "" then " is-icon" else ""),
			title = a.title or a.label,
			actions = { click = Shapes.act_of(col.id, cwd, item, n, a.key) },
		}, kids))
	end
	if #out == 0 then return nil end
	return U.div("ar-lacts", out, "acts")
end

-- The pivots share expansion within one roster, but never between rosters.
local expanded: { [any]: { [string]: boolean } } = setmetatable({}, { __mode = "k" }) :: any
function Shapes.expand(ui_state: any, key: string)
	local open = expanded[ui_state]
	if open == nil then open = {}; expanded[ui_state] = open end
	open[key] = true
end

-- The visible items and, when collapsed, the key of their disclosure.
function Shapes.visible_items(id: string, cwd: string, count: number, ui_state: any): (number, string?)
	if count <= 8 then return count, nil end
	local key = Shapes.stop_id(id, cwd)
	local open = expanded[ui_state]
	if open and open[key] then return count, nil end
	return 8, key
end

-- A cell's items, each a line under its folder: its text and second line,
-- then its actions; `is-<tone>` names its tone. A tap on an item does what
-- a tap on its folder's line does (`act`).
function Shapes.items(col: Facts.Column, cwd: string, cell: Facts.Cell, act: string, ui_state: any): { any }
	local out: { any } = {}
	local items = cell.items
	if items == nil then return out end
	local count, more = Shapes.visible_items(col.id, cwd, #items, ui_state)
	for i = 1, count do
		local item = items[i]
		local kids: { any } = {
			U.el("span", { class = "ar-litem-b", key = "b", title = item.text .. (if item.sub ~= nil then "\n" .. item.sub else ""), actions = { click = act } }, {
				U.text("ar-litem-t", item.text, "t"),
				if item.sub ~= nil then U.text("ar-litem-s", item.sub, "s") else nil,
			}),
		}
		local acts = Shapes.actions(col, cwd, item.key, item.actions)
		if acts ~= nil then table.insert(kids, acts) end
		table.insert(out, U.div("ar-prow ar-litem" .. (if item.tone ~= nil then " is-" .. item.tone else ""), kids, "i-" .. item.key))
	end
	if more then
		table.insert(out, U.el("button", { key = "more", class = "ar-prow ar-other-more",
			text = tostring(#items - count) .. " more", actions = { click = "layers=items:" .. more } }))
	end
	return out
end

-- A `stack` value as one stacked bar on the card's scale (0..`hi`), with
-- the view's mark across it.
local function grow(n: number, hi: number): number
	if n <= 0 or hi <= 0 then return 0 end
	return math.clamp(math.floor(n / (hi / 50) + 0.5), 1, 50)
end

local function seg(key: string, class: string, n: number, hi: number): any?
	local g = grow(n, hi)
	if g == 0 then return nil end
	return U.el("span", { key = key, class = "ar-lpart " .. class .. " ar-pg-g" .. tostring(g) })
end

function Shapes.stacked(col: Facts.Column, c: C.LayerCol, vals: { [string]: any }, hi: number): any
	local bars: { any } = {}
	local total = num(vals[c.id])
	for i, id in c.stack or {} do
		local node = seg("p" .. tostring(i), "is-p" .. tostring(i), num(vals[id]), hi)
		if node ~= nil then table.insert(bars, node) end
	end
	local rest = seg("r", "is-rest", hi - total, hi)
	if rest ~= nil then table.insert(bars, rest) end
	local kids: { any } = { U.div("ar-lbars", bars, "bars") }
	local mark = col.view.mark
	if mark ~= nil then
		local m: { any } = {}
		local before = seg("b", "is-gap", mark.value, hi)
		if before ~= nil then table.insert(m, before) end
		table.insert(m, U.el("span", { key = "l", class = "ar-lmark-l" }))
		local after = seg("e", "is-gap", hi - mark.value, hi)
		if after ~= nil then table.insert(m, after) end
		table.insert(kids, U.div("ar-lmark", m, "mark"))
	end
	return U.div("ar-ltrack", kids, "bar")
end

-- The bars card's legend: each part's label, then the mark's.
function Shapes.legend(col: Facts.Column): any?
	local c = Shapes.bar_col(col)
	if c == nil or c.stack == nil then return nil end
	local labels: { [string]: string } = {}
	for _, other in col.cols do labels[other.id] = other.label end
	local kids: { any } = {}
	local function entry(key: string, shade: string, label: string)
		table.insert(kids, U.el("span", { class = "ar-llegend-entry", key = key, title = label }, {
			U.el("span", { class = "ar-ldot " .. shade }),
			U.text("ar-ldot-l", label, "text"),
		}))
	end
	for i, id in c.stack or {} do
		entry(tostring(i), "is-p" .. tostring(i), labels[id] or id)
	end
	if col.view.mark ~= nil then
		entry("mark", "is-mark", col.view.mark.label)
	end
	return U.div("ar-llegend", kids, "legend")
end

-- The layer's totals as Tern's stats tiles, or nil (a card draws them once,
-- above its area groups).
function Shapes.stats(col: Facts.Column): any?
	if col.totals == nil or #col.totals == 0 then return nil end
	local tiles: { any } = table.create(#col.totals)
	for i, total in col.totals do
		local tile: any = table.clone(total)
		tile.title = total.label .. ": " .. total.value .. (if total.sub then "\n" .. total.sub else "")
		tiles[i] = tile
	end
	return U.div("ar-lstats", { ui().stats(tiles) }, "stats")
end

-- One picked fact of a cell as a table cell's text: a built-in's part, the
-- provider's own facts (OWN), or the value by its col's kind.
local function fact_text(c: C.LayerCol, cell: Facts.Cell): string
	if c.id == LayerViews.OWN then
		local texts: { string } = {}
		for _, b in cell.own or cell.bits do table.insert(texts, b.text) end
		return table.concat(texts, " · ")
	end
	if cell.parts ~= nil then
		local part = cell.parts[c.id]
		return if part ~= nil then part.text else ""
	end
	return Shapes.text(c, (cell.vals or {})[c.id])
end

-- A table: a row per project; a column per fact the row slot picks, in its
-- order (Shapes.picked), then the layer's trends as charts.
local function table_body(col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx): any
	local heads: { any } = { { id = "name", head = "Project", priority = 9, truncate = "end" } }
	local tops: { [string]: number } = {}
	local shown: { C.LayerCol } = Shapes.picked(col, true)
	for _, c in col.cols do
		if c.kind == "trend" then
			table.insert(shown, c)
			tops[c.id] = Shapes.max_of(col, c.id)
		end
	end
	for i, c in shown do
		local align = if c.kind == "meter" or c.kind == "trend" or c.id == LayerViews.OWN then "start" else "end"
		table.insert(heads, { id = c.id, head = c.label, align = align, priority = #shown - i, grow = 1 })
	end
	local rows: { any } = {}
	for _, l in lines do
		local row = by[l.cwd]
		local name = C.project_label(ctx.settings, row.name)
		local cells: { any } = { { text = name, title = name } }
		local vals = l.cell.vals or {}
		for _, c in shown do
			local v = vals[c.id]
			if c.kind == "meter" then
				table.insert(cells, ui().meter_cell(math.clamp(num(v), 0, 1)))
			elseif c.kind == "trend" then
				table.insert(cells, if type(v) == "table" then { spark = { values = v, max = tops[c.id] } } else "")
			else
				local text = fact_text(c, l.cell)
				table.insert(cells, { text = text, title = c.label .. ": " .. text })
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
	local native = ui().table(heads, rows, { selectable = true, selected = selected })
	-- Give every column room before Tern chooses which columns to hide.
	local ruler: { any } = {}
	for i in heads do table.insert(ruler, U.el("span", { key = tostring(i) })) end
	return U.div("ar-ltable", { U.div("ar-ltable-inner", { U.div("ar-lruler", ruler, "width"), native }, "inner") }, "table")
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

-- A bars card's value and scale, once per column (a card with area groups
-- draws its bars in several runs on one scale). Weak keys: a render's
-- columns go with it.
local scales: { [any]: { c: C.LayerCol, top: number, hi: number } } = setmetatable({}, { __mode = "k" }) :: any
local function bars_body(col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx): { any }
	local scale = scales[col]
	if scale == nil then
		local found = Shapes.bar_col(col)
		if found == nil then return {} end
		local most = Shapes.max_of(col, found.id)
		-- A stacked bar shares one scale with the mark, so the budget shows
		-- even over the longest bar.
		scale = { c = found, top = most, hi = math.max(most, if col.view.mark ~= nil then col.view.mark.value else 0) * 1.04 }
		scales[col] = scale
	end
	local c, top, hi = scale.c, scale.top, scale.hi
	local out: { any } = {}
	for _, l in Shapes.order("bars", col, lines) do
		local row = by[l.cwd]
		-- A folder with no value has an empty bar and no figure, not a zero.
		local raw = (l.cell.vals or {})[c.id]
		local v = num(raw)
		local w = if top > 0 then math.floor(v / top * 20 + 0.5) else 0
		if v > 0 and w == 0 then w = 1 end
		local label = C.project_label(ctx.settings, row.name)
		local kids: { any } = {}
		local tile = U.tile(row.name, ctx.logos, label, ctx.settings)
		if tile ~= nil then table.insert(kids, tile) end
		table.insert(kids, U.el("span", { class = "ar-pname", text = label, title = label, key = "name" }))
		if c.stack ~= nil then
			table.insert(kids, Shapes.stacked(col, c, l.cell.vals or {}, hi))
		else
			local fill = if w > 0 then U.el("span", { class = "ar-bar-fill ar-pg-g" .. tostring(w) }) else nil
			local rest = if w < 20 then U.el("span", { class = "ar-pg-g" .. tostring(20 - w) }) else nil
			table.insert(kids, U.el("span", { class = "ar-bar", key = "bar" }, if fill then { fill, rest } else { rest }))
		end
		table.insert(kids, U.text("ar-bar-v", if raw ~= nil then Shapes.text(c, v) else "", "v"))
		local cursor = ctx.ui.cursor_file == Shapes.stop_id(col.id, l.cwd)
		table.insert(out, U.el("div", { class = "ar-prow ar-lline ar-lbar" .. (if cursor then " is-cursor" else ""), key = Shapes.folder_key(l.cwd), title = l.cell.title, actions = { click = row.act } }, kids))
	end
	return out
end

-- The card body of a shape other than a list: the table or the bars of the
-- lines given (the layer's quiet ones are folded by the caller; its totals,
-- Shapes.stats, come first).
function Shapes.body(shape: string, col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx): { any }
	local out: { any } = {}
	if shape == "table" then
		table.insert(out, table_body(col, lines, by, ctx))
	elseif shape == "bars" then
		for _, node in bars_body(col, lines, by, ctx) do table.insert(out, node) end
	end
	return out
end

return Shapes
