--!strict
-- The columns of a list card in cards by layer (0.283.0; user, 2026-11-27:
-- "the layout view looks messy because there's no alignment", then "ship
-- A" of the layer-columns prototype). A card has one name column (its
-- longest name, at most NAME_MAX) and one column per picked fact, the same
-- width down the card: numbers right, text left, and a fact a folder lacks
-- leaves its column empty. Agents' lanes share one dots column. The widest
-- text column (over FLEX_PX: Agents' session title, Git's branch) takes the
-- free room and ends in an ellipsis. The layer's trend is a fixed column at
-- the right edge. A line without room for the row beside the name puts it
-- under the name; every line of the card has the same columns, so they
-- all do.
--
-- Tern's `el` has no inline style, so a width is a class (layers.css):
-- `ar-lc-w<n>` is n × 4 px, `ar-lc-m<n>` a flex basis of n × 8 px. The
-- widths come from character counts, not measured text.
local Facts = require("./facts")
local LayerViews = require("./layer_views")
local Shapes = require("./v_layer_shapes")
local U = require("./ui")

local Columns = {}

-- `min`: the row's flex basis (`ar-lc-m<n>`): its fixed columns, FLEX_MIN
-- for the text column, the trend and the gaps. Beside the name it needs
-- that room; on a line of its own it may shrink (the text column first).
export type Col = { id: string, w: number, right: boolean, flex: boolean }
export type Spec = { name_w: number, cols: { Col }, trend: boolean, min: number }

local LANES: { [string]: boolean } = {}
for _, id in LayerViews.LANES do LANES[id] = true end
local MAX_W = 60 -- layers.css has ar-lc-w1 to ar-lc-w60 (240 px) and ar-lc-m1 to ar-lc-m60
local FLEX_PX = 110
local FLEX_MIN = 120
local GAP = 10 -- layers.css `.ar-lc-row` gap
local TREND_PX = 44 -- layers.css `.ar-lc-tr` width
local NAME_MAX = 150 -- layers.css has ar-lc-x25 to ar-lc-x38 for the names over NAME_FIT
local NAME_FIT = 24 -- 96 px (layers.css `.ar-lc-n.is-fit` flex basis)
local MAX_DOTS = 12 -- v_projects.luau dots_of

local function chars(s: string): number
	return utf8.len(s) or #s
end

-- A rough width in px for one fact at the line's 11.5 px (Git's branch in
-- the 12 px mono, its counts an icon and a number).
local function bit_px(b: Facts.Bit): number
	if b.kind == "gap" then return 0 end
	if b.kind == "probe-wait" then return 14 end
	if b.kind == "dirty" or b.kind == "push" then
		return 15 + chars(string.match(b.text, "%d+") or b.text) * 7
	end
	if b.kind == "branch" then return math.min(160, chars(b.text) * 7.3) end
	return chars(b.text) * 7
end

local function numeric(b: Facts.Bit): boolean
	if b.kind == "dirty" or b.kind == "push" or b.kind == "pr" or b.kind == "issue" then return true end
	return string.match(b.text, "^[%d%$%+%-±]") ~= nil
end

-- A cell's facts by column, in pick order: Agents' lanes share "lanes"
-- (`dots`: how many agents its dots show).
type Group = { bits: { Facts.Bit }, dots: number }
local function groups(cell: Facts.Cell): ({ string }, { [string]: Group })
	local order: { string } = {}
	local by: { [string]: Group } = {}
	for _, p in cell.picks or {} do
		local id = if LANES[p.id] then "lanes" else p.id
		local g = by[id]
		if g == nil then
			g = { bits = {}, dots = 0 }
			by[id] = g
			table.insert(order, id)
		end
		for _, b in p.bits do table.insert(g.bits, b) end
		if LANES[p.id] and #p.bits > 0 and cell.vals ~= nil then g.dots += tonumber(cell.vals[p.id]) or 0 end
	end
	return order, by
end

local function group_px(id: string, g: Group): number
	if id == "lanes" then
		return math.min(g.dots, MAX_DOTS) * 9 + (if g.dots > MAX_DOTS then 22 else 0)
	end
	local px, shown = 0, 0
	for _, b in g.bits do
		local w = bit_px(b)
		if w > 0 then
			px += w
			shown += 1
		end
	end
	return px + math.max(shown - 1, 0) * 8 + 4
end

local function bucket(px: number): number
	return math.clamp(math.ceil(px / 4), 1, MAX_W)
end

-- The card's columns over all its lines (quiet ones too, so showing them
-- moves nothing). `label_of`: a folder's shown name.
function Columns.spec(col: Facts.Column, lines: { Facts.Line }, label_of: (cwd: string) -> string): Spec
	local order: { string }? = nil
	local px: { [string]: number } = {}
	local right: { [string]: boolean } = {}
	local name_px = 40
	for _, l in lines do
		name_px = math.max(name_px, chars(label_of(l.cwd)) * 8.2 + 4)
		local o, by = groups(l.cell)
		if order == nil and #o > 0 then order = o end
		for id, g in by do
			px[id] = math.max(px[id] or 0, group_px(id, g))
			for _, b in g.bits do
				if b.kind ~= "gap" and b.kind ~= "probe-wait" then
					right[id] = right[id] ~= false and id ~= "lanes" and numeric(b)
				end
			end
		end
	end
	local cols: { Col } = {}
	local widest, widest_px = nil :: string?, FLEX_PX
	for _, id in (order or {}) :: { string } do
		local w = px[id] or 0
		if w <= 0 then continue end
		if right[id] ~= true and w > widest_px then
			widest, widest_px = id, w
		end
		table.insert(cols, { id = id, w = bucket(w), right = right[id] == true, flex = false })
	end
	local min = 0
	for _, c in cols do
		c.flex = c.id == widest
		min += if c.flex then FLEX_MIN else c.w * 4
	end
	local trend = Shapes.trend_col(col) ~= nil
	local parts = #cols + (if trend then 1 else 0)
	min += (if trend then TREND_PX else 0) + math.max(parts - 1, 0) * GAP
	return {
		name_w = bucket(math.min(name_px, NAME_MAX)),
		cols = cols,
		trend = trend,
		min = math.clamp(math.ceil(min / 8), 1, MAX_W),
	}
end

-- A line's facts in the card's columns (node `bits`): the cell's act on a
-- tap, as Shapes.facts gives it. A cell with no picks (a source's status
-- in place of its values) spans the columns.
local function row(spec: Spec, col: Facts.Column, cell: Facts.Cell, bit_nodes: (Facts.Cell) -> { any }): any
	local kids: { any } = {}
	if cell.picks == nil then
		table.insert(kids, U.el("span", { class = "ar-lc-s is-flex", key = "s0" }, bit_nodes(cell)))
	else
		local _, by = groups(cell)
		for i, c in spec.cols do
			local g = by[c.id]
			local nodes: { any } = {}
			if g ~= nil and #g.bits > 0 then
				local part: Facts.Cell = { bits = g.bits, title = cell.title, tap = cell.tap, weight = 0, quiet = false, parts = cell.parts, vals = cell.vals }
				nodes = bit_nodes(part)
			end
			local class = "ar-lc-s" .. (if c.flex then " is-flex" else " ar-lc-w" .. tostring(c.w)) .. (if c.right then " is-r" else "")
			table.insert(kids, U.el("span", { class = class, key = "s" .. tostring(i) }, nodes))
		end
	end
	if spec.trend then
		local tc = if cell.vals ~= nil then Shapes.trend_col(col) else nil
		local trend = if tc ~= nil and cell.vals ~= nil then Shapes.trend(cell.vals[tc.id], Shapes.max_of(col, tc.id), tc.label) else nil
		table.insert(kids, U.el("span", { class = "ar-lc-tr", key = "tr" }, { trend }))
	end
	local node = U.div("ar-lbits ar-lc-row ar-lc-m" .. tostring(spec.min), kids, "bits")
	if cell.act ~= nil and cell.tap == nil then
		node.p.actions = { click = cell.act }
		node.p.class ..= " is-go" .. Shapes.mac(cell.act)
	end
	return node
end

-- The name (Shapes.name) in the card's name column and the row, in one
-- wrapping box after the tile (node `body`), so a row that wraps starts
-- under the name. A name column wider than NAME_FIT gives way first: it
-- needs only NAME_FIT beside the row and grows to its width from the room
-- the row leaves (`is-fit`, `ar-lc-x<n>` a max width of n × 4 px), so a
-- line wraps only when NAME_FIT and the row do not fit (user, 2026-12-07:
-- Forge's counts went under a long name on the phone).
function Columns.body(spec: Spec, name: any, col: Facts.Column, cell: Facts.Cell, bit_nodes: (Facts.Cell) -> { any }): any
	local fit = spec.name_w > NAME_FIT
	name.p.class ..= " ar-lc-n " .. (if fit then "is-fit ar-lc-x" else "ar-lc-w") .. tostring(spec.name_w)
	return U.div("ar-lc-body", { name, row(spec, col, cell, bit_nodes) }, "body")
end

-- Whether the card's lines put the row under the name in a body `room` px
-- wide (the line after its tile): the least the name needs beside the row
-- (Columns.body), the gap and the row's flex basis do not fit. The cards'
-- placement adds the second line to a card's height estimate.
function Columns.wraps(spec: Spec, room: number): boolean
	return math.min(spec.name_w, NAME_FIT) * 4 + GAP + spec.min * 8 > room
end

return Columns
