--!strict
-- The fact table (dev/composable-projects-view.md): what the projects view's
-- layers say about each folder, in one shape for every layer. Rows are
-- folders, columns are layers, a cell is one layer's facts about one folder.
-- Every layer is a source (lib/layer_sources.luau: the built-ins and each
-- layer provider) that answers facts by folder; this module only merges the
-- answers. Both pivots of the projects view read it: cards by project show a
-- folder's cells, cards by layer a layer's column. Pure: no tern, no I/O.
local C = require("./contracts")
local Sources = require("./layer_sources")

local Facts = {}

export type Bit = Sources.Bit
-- `weight`: the order of a layer card's lines, highest first (Facts.weight).
-- `act`: what a tap on the facts does, or nil. `quiet`: the layer says the
-- facts need no look now; cards by layer fold the quiet folders into one
-- line. The layer decides, not Simul.
-- `vals`: the layer's values for its `cols`. `widget`: the bits its widget
-- on a project card's header line shows (nil: the first bit; empty: no
-- widget).
export type Cell = { bits: { Bit }, title: string, act: string?, weight: number, quiet: boolean, vals: { [string]: any }?, widget: { Bit }? }
-- `place`, `places`, `own_rows` and `row_label`: the source's (Sources.Source).
-- `cols`, `totals` and `view`: the values its card's shapes draw and the
-- card the layer suggests (C.LayerCol; lib/layer_views.luau puts your
-- choices over it).
export type Column = {
	id: string,
	label: string,
	icon: string,
	title: string,
	place: string,
	places: { string },
	own_rows: boolean,
	row_label: string?,
	cells: { [string]: Cell },
	cols: { C.LayerCol },
	totals: { C.LayerTotal }?,
	view: C.LayerView,
}

export type Lanes = Sources.Lanes
export type Inputs = Sources.Context

local TONE_WEIGHT: { [string]: number } = { bad = 3, warn = 2, accent = 1 }

-- A cell's weight from its worst tone: bad 3, warn 2, accent 1, else 0.
function Facts.weight(bits: { Bit }): number
	local w = 0
	for _, b in bits do
		w = math.max(w, TONE_WEIGHT[b.tone or ""] or 0)
	end
	return w
end

-- A cell's title when the layer gives none: its label and the facts.
local function default_title(label: string, bits: { Bit }): string
	local texts: { string } = {}
	for _, b in bits do table.insert(texts, b.text) end
	return label .. ": " .. table.concat(texts, " · ")
end

-- One folder's facts as a cell; with no weight, the worst tone's.
local function cell_of(src: Sources.Source, fact: Sources.Fact): Cell
	return {
		bits = fact.bits,
		title = fact.title or default_title(src.label, fact.bits),
		act = fact.act,
		weight = fact.weight or Facts.weight(fact.bits),
		quiet = fact.quiet == true,
		vals = fact.vals,
		widget = fact.widget,
	}
end

local LIST_VIEW: C.LayerView = { shape = "list", span = 1 }

-- The columns that are on, in the sources' order (Sources.list). A source
-- that is on by default counts until its chip turns it off
-- (`on[id] == false`), the others while their chip is on; each only while
-- its chip shows (forge: this machine has a source) and it has an answer.
function Facts.columns(input: Inputs): { Column }
	local on = input.on or {}
	local out: { Column } = {}
	for _, src in Sources.list(input.layers) do
		local is_on = if src.default_on then on[src.id] ~= false else on[src.id] == true
		if not is_on or not src.shown(input.layers) then continue end
		local answer = src.answer(input)
		if answer == nil then continue end
		local cells: { [string]: Cell } = {}
		for cwd, fact in answer.dirs do
			cells[cwd] = cell_of(src, fact)
		end
		local column: Column = {
			id = src.id,
			label = src.label,
			icon = src.icon,
			title = src.title,
			place = src.place,
			places = src.places,
			own_rows = src.own_rows,
			row_label = src.row_label,
			cells = cells,
			cols = answer.cols or {},
			totals = answer.totals,
			view = answer.view or LIST_VIEW,
		}
		table.insert(out, column)
	end
	return out
end

-- One column's lines for a layer card: the folders in `order` (the project
-- cards' order) that have a cell, highest weight first, then that order.
export type Line = { cwd: string, rank: number, cell: Cell }
function Facts.lines(column: Column, order: { string }): { Line }
	local out: { Line } = {}
	for rank, cwd in order do
		local cell = column.cells[cwd]
		if cell ~= nil then table.insert(out, { cwd = cwd, rank = rank, cell = cell }) end
	end
	table.sort(out, function(a: Line, b: Line): boolean
		if a.cell.weight ~= b.cell.weight then return a.cell.weight > b.cell.weight end
		return a.rank < b.rank
	end)
	return out
end

return Facts
