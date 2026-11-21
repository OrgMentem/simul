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
local LayerViews = require("./layer_views")

local Facts = {}

export type Bit = Sources.Bit
-- `weight`: the order of a layer card's lines, highest first (Facts.weight).
-- `act`: what a tap on the facts does, or nil. `quiet`: the layer says the
-- facts need no look now; cards by layer fold the quiet folders into one
-- line. The layer decides, not Simul.
-- `vals`: the layer's values for its `cols`. `head`: the facts of its
-- widget beside the project name (nil: no widget). `parts`: a built-in's
-- facts by id (the sheet's examples). `own`: the source's own facts as it
-- gave them (a table's column of them). `items` and `actions`: the
-- source's (Sources.Item, Sources.Action), as it gave them.
export type Cell = { bits: { Bit }, title: string, act: string?, weight: number, quiet: boolean, vals: { [string]: any }?, head: { Bit }?, parts: { [string]: Bit }?, own: { Bit }?, items: { Sources.Item }?, actions: { Sources.Action }? }
-- `place` and `own_rows`: the source's (Sources.Source). `cols`, `totals`
-- and `view`: the values its card's shapes draw and the card the layer
-- suggests (C.LayerCol; lib/layer_views.luau puts your choices over it).
-- `options`: the choices a provider offers. `fact_cols`: the facts you can
-- pick (a provider's cols, a built-in's parts); `slots`: where each shows.
-- `actions`: the buttons on its card's header; `notes`: a note per area
-- group; `refresh`: the source's (a `refresh` action needs it).
export type Column = {
	id: string,
	label: string,
	icon: string,
	title: string,
	place: string,
	own_rows: boolean,
	cells: { [string]: Cell },
	cols: { C.LayerCol },
	totals: { C.LayerTotal }?,
	view: C.LayerView,
	options: { C.LayerOption }?,
	fact_cols: { C.LayerCol },
	slots: LayerViews.Slots,
	actions: { Sources.Action }?,
	notes: { [string]: string }?,
	refresh: ((cwds: { string }) -> ())?,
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

-- A big number in thousands, millions or billions: 950, 27.9k, 1.2M, 8.9B.
local BIG_AT: { number } = { 1e9, 1e6, 1e3 }
local BIG_SUFFIX: { string } = { "B", "M", "k" }
local function big(v: number): string
	local a = math.abs(v)
	for i, at in BIG_AT do
		if a >= at then
			local n = v / at
			return (if math.abs(n) >= 100 then string.format("%d", math.floor(n + 0.5)) else (string.gsub(string.format("%.1f", n), "%.0$", ""))) .. BIG_SUFFIX[i]
		end
	end
	return if v == math.floor(v) then tostring(v) else string.format("%.1f", v)
end

-- How long ago an epoch second was: now, 4m, 3h, 2d ago.
local function ago(t: number, now: number): string
	local s = math.max(now - t, 0)
	if s < 60 then return "now" end
	if s < 3600 then return string.format("%dm ago", s // 60) end
	if s < 86400 then return string.format("%dh ago", s // 3600) end
	return string.format("%dd ago", s // 86400)
end

-- One value as text, by its col's kind (C.LayerCol): money $413 or $18.57,
-- percent 8%, delta +43%, tokens 1.2B, age 4m ago, meter 84%; a plain
-- number with its unit (14 sessions) unless `bare` (a table cell or a bar,
-- whose column already names it).
function Facts.value_text(c: C.LayerCol, v: any, now: number, bare: boolean?): string
	if type(v) ~= "number" then return if type(v) == "string" then v else "" end
	local text: string
	if c.kind == "money" then
		text = if math.abs(v) >= 100 then string.format("$%d", math.floor(v + 0.5)) else string.format("$%.2f", v)
	elseif c.kind == "percent" then
		text = string.format("%d%%", math.floor(v + 0.5))
	elseif c.kind == "delta" then
		text = string.format("%+d%%", math.floor(v + 0.5))
	elseif c.kind == "meter" then
		text = string.format("%d%%", math.floor(v * 100 + 0.5))
	elseif c.kind == "age" then
		return ago(v, now)
	elseif c.kind == "tokens" then
		text = big(v)
	else
		text = if v == math.floor(v) then tostring(v) else string.format("%.1f", v)
	end
	local unit = if v == 1 and c.unit_one ~= nil then c.unit_one else c.unit
	return if unit ~= nil and not bare then text .. " " .. unit else text
end

-- The facts of `pick` (fact ids, in order): a built-in's ready part, else
-- the value formatted by its col, with the layer's tone for it; nil when
-- the folder has none of them.
local function picked_bits(pick: { string }, cols: { C.LayerCol }, fact: Sources.Fact, now: number): { Bit }?
	local out: { Bit } = {}
	for _, id in pick do
		-- A provider's own facts as it gives them (LayerViews.OWN).
		if id == LayerViews.OWN then
			for _, b in fact.bits do table.insert(out, b) end
			continue
		end
		-- A built-in's parts are its facts: a missing one (a zero count) is
		-- none, not its raw value.
		if fact.parts ~= nil then
			if fact.parts[id] ~= nil then table.insert(out, fact.parts[id]) end
			continue
		end
		local v = if fact.vals ~= nil then fact.vals[id] else nil
		if v == nil then continue end
		for _, c in cols do
			if c.id == id and c.kind ~= "trend" then
				table.insert(out, { text = Facts.value_text(c, v, now), tone = if fact.tones ~= nil then fact.tones[id] else nil })
			end
		end
	end
	return if #out > 0 then out else nil
end

-- One folder's facts as a cell; with no weight, the worst tone's. `pick`:
-- the facts of its row and line, else its own bits; a folder with none of
-- them has no row facts (a built-in's or a provider's with values), unless
-- it gives only bits. `head`: the facts of its widget beside the name, else
-- none.
local function cell_of(src: Sources.Source, fact: Sources.Fact, cols: { C.LayerCol }, pick: { string }?, head: { string }, now: number): Cell
	local bits = fact.bits
	if pick ~= nil then
		local picked = picked_bits(pick, cols, fact, now)
		bits = picked or (if fact.parts ~= nil or fact.vals ~= nil then {} else fact.bits)
	end
	return {
		bits = bits,
		title = fact.title or default_title(src.label, bits),
		act = fact.act,
		weight = fact.weight or Facts.weight(bits),
		quiet = fact.quiet == true,
		vals = fact.vals,
		head = if #head > 0 then picked_bits(head, cols, fact, now) else nil,
		parts = fact.parts,
		own = fact.bits,
		items = fact.items,
		actions = fact.actions,
	}
end

local LIST_VIEW: C.LayerView = { shape = "list" }

-- The facts of `slot` but the pseudo one (LayerViews.LINES).
local function real(slot: { string }): { string }
	local out: { string } = {}
	for _, id in slot do
		if id ~= LayerViews.LINES then table.insert(out, id) end
	end
	return out
end

-- Every source in your order (LayerViews.ordered), else the sources' own
-- (Sources.list): agents, history, git, the providers by id, forge, repos.
function Facts.sources(layers: any, ui: any): { Sources.Source }
	local list = Sources.list(layers)
	local ids: { string } = {}
	local by: { [string]: Sources.Source } = {}
	for _, src in list do
		table.insert(ids, src.id)
		by[src.id] = src
	end
	local out: { Sources.Source } = {}
	for _, id in LayerViews.ordered(ui or {}, ids) do table.insert(out, by[id]) end
	return out
end

-- The columns that are on, in the layers' order (Facts.sources). A source
-- that is on by default counts until its chip turns it off
-- (`on[id] == false`), the others while their chip is on; each only while
-- its chip shows (forge: this machine has a source) and it has an answer.
-- Each column carries its slots (LayerViews.slots): its row's facts (also
-- its line in cards by layer) and its header widget's.
function Facts.columns(input: Inputs): { Column }
	local on = input.on or {}
	local ui = input.ui or {}
	local out: { Column } = {}
	for _, src in Facts.sources(input.layers, ui) do
		local is_on = if src.default_on then on[src.id] ~= false else on[src.id] == true
		if not is_on or not src.shown(input.layers) then continue end
		local answer = src.answer(input)
		if answer == nil then continue end
		local cols = answer.cols or {}
		local view = answer.view or LIST_VIEW
		local slots = LayerViews.slots(ui, { id = src.id, place = src.place, own_rows = src.own_rows, view = view })
		-- A layer only in the header (or off) keeps its own facts on its line.
		local row = real(slots.row)
		local pick = if #row > 0 then row else view.facts
		local fact_cols = answer.fact_cols or cols
		local cells: { [string]: Cell } = {}
		for cwd, fact in answer.dirs do
			cells[cwd] = cell_of(src, fact, fact_cols, pick, slots.head, input.now)
		end
		local column: Column = {
			id = src.id,
			label = src.label,
			icon = src.icon,
			title = src.title,
			place = src.place,
			own_rows = src.own_rows,
			cells = cells,
			cols = cols,
			totals = answer.totals,
			view = view,
			options = answer.options,
			fact_cols = fact_cols,
			slots = slots,
			actions = answer.actions,
			notes = answer.notes,
			refresh = src.refresh,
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
