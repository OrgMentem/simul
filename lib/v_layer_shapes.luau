--!strict
-- The shapes a layer card can take besides its list, and the small trend
-- a line can show. A layer supplies values per folder (`cols`, `vals`) and
-- totals. Simul draws them as follows:
--
--   table  Tern's table: a row per folder, a column per value (meters and
--          trends as Tern's meter and spark cells, one scale per column).
--   bars   a line per folder with a bar for one value (`view.bar`) on a
--          shared scale. CSS flex weights set the widths because Tern's
--          bars node has no labels (Tern 0.9.29).
--   stats  the layer's totals as Tern's stats tiles, above a table or bars.
--
-- Tern's chart builders are not in lib/ui.luau's frozen set, so they come
-- from `tern.ui` here; the view tests never reach a shape other than list.
local C = require("./contracts")
local Facts = require("./facts")
local LayerViews = require("./layer_views")
local LayerAct = require("./layer_act")
local U = require("./ui")

local Shapes = {}

-- A folder's row as the layer card draws it (lib/v_layer_cards.luau Row):
-- `page` opens the project's page from the folder's name.
export type Row = { cwd: string, name: string, page: string }

-- A folder's name on its line in cards by layer: a tap opens the project's
-- page. The rest of the line does the layer's own act, or nothing.
function Shapes.name(row: Row, label: string): any
	return U.el("span", { class = "ar-pname is-go", text = label, title = label, key = "name", actions = { click = row.page } })
end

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

-- A table row's menu entry for its project page, and the folder a table
-- row's id names (`<length>:<stop><act>`, table_body).
Shapes.PAGE_MENU = "Open the project page"
function Shapes.row_folder(item: string, expected: string?): string?
	local size, first = string.match(item, "^(%d+):()")
	if size == nil then return nil end
	local last = (first :: number) + (tonumber(size) :: number) - 1
	if last > #item then return nil end
	local stop = string.sub(item, first :: number, last)
	if expected ~= nil and stop ~= expected then return nil end
	return string.match(stop, "^layer:[^:]+:(/.*)$")
end

-- A native row sends its menu label and id separately. Every stop in the
-- table shares a path, and a pivot can still be showing the previous draw.
-- Only offer the drawn row's action when its stop still owns the cursor.
function Shapes.row_menu(props: any, stop: string): { any }?
	local item = props.selected
	if type(item) ~= "string" then return nil end
	local cwd = Shapes.row_folder(item, stop)
	if cwd == nil then return nil end
	for _, row in props.rows do
		if row.id == item then
			if row.disabled or row.menu == nil or not table.find(row.menu, Shapes.PAGE_MENU) then return nil end
			return { { id = "page-at=top:" .. cwd, label = Shapes.PAGE_MENU } }
		end
	end
	return nil
end

-- The class of a node whose tap shows only on the Mac (LayerAct.mac_only):
-- the phone draws it without a tap (projects.css `is-mac`).
function Shapes.mac(act: string?, kind: string?, layer: string?): string
	return if LayerAct.mac_only(act, kind, layer) then " is-mac" else ""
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
local OWN_COL: C.LayerCol = { id = LayerViews.OWN, label = "Layer facts" }
function Shapes.picked(col: Facts.Column, every: boolean?): { C.LayerCol }
	local ids = LayerViews.card_facts(col.own_rows, col.slots or { head = {}, row = {}, mine = false }, col.view.facts, col.fact_cols, every)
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

-- A cell's facts on the layer's row in cards by project: its bits, a
-- button when the layer gives a tap, and at most one chart, the layer's
-- first trend. Cards by layer put them in columns (lib/v_layer_columns.luau).
function Shapes.facts(col: Facts.Column, cell: Facts.Cell, bit_nodes: (Facts.Cell) -> { any }, trends: boolean): { any }
	local bits = U.div("ar-lbits", bit_nodes(cell), "bits")
	if cell.act ~= nil and cell.tap == nil then
		bits.p.actions = { click = cell.act }
		bits.p.class ..= " is-go" .. Shapes.mac(cell.act)
	end
	local out: { any } = { bits }
	local trend = if trends then cell_trend(col, cell) else nil
	if trend ~= nil then table.insert(out, trend) end
	return out
end

-- Actions, items and stacked bars -----------------------------------------------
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
			class = "ar-lact" .. (if a.label == "" then " is-icon" else "") .. Shapes.mac(nil, a.kind, col.id),
			title = a.title or a.label,
			actions = { click = LayerAct.id(col.id, cwd, item, n, a.key) },
		}, kids))
	end
	if #out == 0 then return nil end
	return U.div("ar-lacts", out, "acts")
end

-- The pivots share expansion within one roster, but never between rosters.
local expanded: { [any]: { [string]: boolean } } = setmetatable({}, { __mode = "k" }) :: any
local expansion_revs: { [any]: number } = setmetatable({}, { __mode = "k" })

function Shapes.expansion_rev(ui_state: any): number
	return expansion_revs[ui_state] or 0
end
function Shapes.expand(ui_state: any, key: string)
	local open = expanded[ui_state]
	if open == nil then open = {}; expanded[ui_state] = open end
	if not open[key] then
		open[key] = true
		expansion_revs[ui_state] = Shapes.expansion_rev(ui_state) + 1
	end
end

-- A disclosure that closes again (a layer card's quiet line).
function Shapes.toggle(ui_state: any, key: string)
	local open = expanded[ui_state]
	if open == nil then open = {}; expanded[ui_state] = open end
	open[key] = if open[key] then nil else true
	expansion_revs[ui_state] = Shapes.expansion_rev(ui_state) + 1
end

function Shapes.is_open(ui_state: any, key: string): boolean
	local open = expanded[ui_state]
	return open ~= nil and open[key] == true
end

-- The visible items and, when collapsed, the key of their disclosure.
function Shapes.visible_items(id: string, cwd: string, count: number, ui_state: any): (number, string?)
	if count <= 8 then return count, nil end
	local key = Shapes.stop_id(id, cwd)
	local open = expanded[ui_state]
	if open and open[key] then return count, nil end
	return 8, key
end

local STATE_TITLES: { [string]: string } = { check = "Done", stop = "Stopped" }

-- A tone's class (layers.css `.ar-tt`, shared with the facts' `.ar-lb`).
local function tone_class(tone: string?): string
	return if tone ~= nil then " ar-tt is-" .. tone else ""
end

-- An item's tone class for one of its texts: the tone colours its second
-- line when it has one (the reason: a check's failure, a ticket's
-- priority), else its text.
function Shapes.tone(item: C.LayerItem, on_sub: boolean): string
	return if on_sub == (item.sub ~= nil) then tone_class(item.tone) else ""
end

-- An item's text in a span of `class`: after its lead (C.LayerItem
-- `lead`), the code in the mono face and the lead's own tone, when it has
-- one (layers.css `.ar-llead`). The tone of the item goes on the span.
function Shapes.label(item: C.LayerItem, class: string, key: string): any
	local lead = item.lead
	class ..= Shapes.tone(item, false)
	if lead == nil then return U.text(class, item.text, key) end
	return U.el("span", { class = class, key = key }, {
		U.text("ar-llead" .. tone_class(lead.tone), lead.text, "l"),
		U.text("ar-lt", item.text, "x"),
	})
end

-- A cell's items, each a line under its folder: its lead and text, its
-- second line, then its buttons. Without its own tap, the item does the
-- folder's plain act (never the folder's tap), else nothing.
function Shapes.items(col: Facts.Column, cwd: string, cell: Facts.Cell, ui_state: any): { any }
	local act = if cell.tap then nil else cell.act
	local out: { any } = {}
	local items = cell.items
	if items == nil then return out end
	local count, more = Shapes.visible_items(col.id, cwd, #items, ui_state)
	for i = 1, count do
		local item = items[i]
		local tap = item.tap
		local click = if tap then LayerAct.tap_id(col.id, cwd, LayerAct.ref(item), tap) else act
		local lead = item.lead
		local said = if lead ~= nil then lead.text .. "  " .. item.text else item.text
		local title = (tap and tap.title) or said .. (if item.sub ~= nil then "\n" .. item.sub else "")
		local kids: { any } = {
			-- Keep this array dense: Tern drops a child list that starts with nil.
			U.el("span", { class = "ar-litem-b" .. Shapes.mac(click, if tap then tap.kind else nil, col.id), key = "b", title = title, actions = if click ~= nil then { click = click } else nil }, {
				Shapes.label(item, "ar-litem-t", "t"),
				if item.sub ~= nil then U.text("ar-litem-s" .. Shapes.tone(item, true), item.sub, "s") else nil,
			}),
		}
		if item.mark == "play" then
			table.insert(kids, 1, U.wait_glyph("play", "Starting", "state", true))
		elseif item.mark ~= nil then
			local label = STATE_TITLES[item.mark]
			table.insert(kids, 1, U.el("span", { key = "state", title = label, attrs = { ["aria-label"] = label } }, { U.icon(item.mark) }))
		end
		local acts = Shapes.actions(col, cwd, LayerAct.ref(item), item.actions)
		if acts ~= nil then table.insert(kids, acts) end
		local node = U.div("ar-prow ar-litem" .. (if tap then Shapes.mac(nil, tap.kind, col.id) else ""), kids, "i-" .. item.key)
		if tap then node.p.title, node.p.actions = title, { click = click } end
		table.insert(out, node)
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
	return U.el("span", { key = key, class = "ar-lpart " .. class .. " ar-pg-g" .. C.digits(g) })
end

function Shapes.stacked(col: Facts.Column, c: C.LayerCol, vals: { [string]: any }, hi: number): any
	local bars: { any } = {}
	local total = num(vals[c.id])
	-- A missing total can still have parts shared with another stack.
	if vals[c.id] ~= nil then
		for i, id in c.stack or {} do
			local node = seg("p" .. tostring(i), "is-p" .. tostring(i), num(vals[id]), hi)
			if node ~= nil then table.insert(bars, node) end
		end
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
-- above its sphere groups).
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
export type TableSpec = { heads: { any }, shown: { C.LayerCol }, tops: { [string]: number } }

function Shapes.table_spec(col: Facts.Column): TableSpec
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
	return { heads = heads, shown = shown, tops = tops }
end

local function table_body(col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx, spec: TableSpec, key: string): any
	local heads, shown, tops = spec.heads, spec.shown, spec.tops
	local rows: { any } = {}
	local selected: string? = nil
	for _, l in lines do
		local row = by[l.cwd]
		local name = C.project_label(ctx.settings, row.name)
		local cells: { any } = { { text = name, title = if l.cell.tap then l.cell.title else name } }
		local vals = l.cell.vals or {}
		for _, c in shown do
			local v = vals[c.id]
			if c.kind == "meter" then
				table.insert(cells, ui().meter_cell(math.clamp(num(v), 0, 1)))
			elseif c.kind == "trend" then
				table.insert(cells, if type(v) == "table" then { spark = { values = v, max = tops[c.id] } } else "")
			else
				local text = fact_text(c, l.cell)
				table.insert(cells, { text = text, title = if l.cell.tap then l.cell.title else c.label .. ": " .. text })
			end
		end
		local stop = Shapes.stop_id(col.id, l.cwd)
		local act = l.cell.act or ""
		-- A native select event carries only its row id. Keep both the stop
		-- and the action we drew; either string can contain punctuation.
		local id = tostring(#stop) .. ":" .. stop .. act
		-- A table row has one tap (the layer's act), so its project page is
		-- in the row's menu (roster.luau opens it with `page-at=top:`).
		table.insert(rows, { id = id, cells = cells, title = l.cell.title, menu = { Shapes.PAGE_MENU } })
		if ctx.ui.cursor_keys == true and ctx.ui.cursor_file == stop then selected = id end
	end
	local native = ui().table(heads, rows, { selectable = true, selected = selected })
	-- Give every column room before Tern chooses which columns to hide.
	local ruler: { any } = {}
	for i in heads do table.insert(ruler, U.el("span", { key = tostring(i) })) end
	return U.div("ar-ltable", { U.div("ar-ltable-inner", { U.div("ar-lruler", ruler, "width"), native }, "inner") }, key)
end

-- A bars card's value and scale, once per column (a card with sphere groups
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
	for _, l in lines do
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
		table.insert(kids, Shapes.name(row, label))
		if l.cell.own ~= nil and l.cell.own[1] ~= nil and l.cell.own[1].kind == "probe-wait" then
			table.insert(kids, U.wait_spinner("Probing this folder"))
		end
		if c.stack ~= nil then
			table.insert(kids, Shapes.stacked(col, c, l.cell.vals or {}, hi))
		else
			local fill = if w > 0 then U.el("span", { class = "ar-bar-fill ar-pg-g" .. C.digits(w) }) else nil
			local rest = if w < 20 then U.el("span", { class = "ar-pg-g" .. C.digits(20 - w) }) else nil
			table.insert(kids, U.el("span", { class = "ar-bar", key = "bar" }, if fill then { fill, rest } else { rest }))
		end
		table.insert(kids, U.text("ar-bar-v", if raw ~= nil then Shapes.text(c, v) else "", "v"))
		local cursor = ctx.ui.cursor_keys == true and ctx.ui.cursor_file == Shapes.stop_id(col.id, l.cwd)
		local act = l.cell.act
		table.insert(out, U.el("div", { class = "ar-prow ar-lline ar-lbar" .. (if cursor then " is-cursor" else "") .. (if act == nil then " is-still" else "") .. Shapes.mac(act, if l.cell.tap then l.cell.tap.kind else nil), key = Shapes.folder_key(l.cwd), title = l.cell.title, actions = if act ~= nil then { click = act } else nil }, kids))
	end
	return out
end

-- The card body of a shape other than a list: the table or the bars of the
-- lines given (the layer's quiet ones are folded by the caller; its totals,
-- Shapes.stats, come first).
function Shapes.body(shape: string, col: Facts.Column, lines: { Facts.Line }, by: { [string]: Row }, ctx: C.ViewCtx, spec: TableSpec?, key: string?): { any }
	local out: { any } = {}
	if shape == "table" then
		table.insert(out, table_body(col, lines, by, ctx, spec or Shapes.table_spec(col), key or "table"))
	elseif shape == "bars" then
		for _, node in bars_body(col, lines, by, ctx) do table.insert(out, node) end
	end
	return out
end

return Shapes
