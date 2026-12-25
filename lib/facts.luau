--!strict
-- The fact table holds what each layer says about each project folder.
-- Each row is a folder, each column is a layer, and each cell holds the
-- layer's facts about that folder.
-- Every layer is a source (lib/layer_sources.luau: the built-ins and each
-- layer provider) that answers facts by folder; this module only merges the
-- answers. Both pivots of the projects view read it: cards by project show a
-- folder's cells, cards by layer a layer's column. Pure: no tern, no I/O.
local C = require("./contracts")
local Sources = require("./layer_sources")
local LayerViews = require("./layer_views")
local LayerAct = require("./layer_act")
local Model = require("./model")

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
-- source's (Sources.Item, Sources.Action), as it gave them, with the lines
-- of the facts in the row; `every`: all its lines, shown or not (an act
-- finds its line there, lib/layer_act.luau).
-- `picks`: the row's bits by picked fact, in pick order (none for a fact
-- the folder lacks); a list card's columns (lib/v_layer_columns.luau).
export type Pick = { id: string, bits: { Bit } }
export type Cell = { bits: { Bit }, title: string, act: string?, tap: Sources.Action?, weight: number, quiet: boolean, vals: { [string]: any }?, head: { Bit }?, parts: { [string]: Bit }?, own: { Bit }?, items: { Sources.Item }?, own_items: { Sources.Item }?, lines: { [string]: { Sources.Item } }?, actions: { Sources.Action }?, picks: { Pick }?, start: { Bit }?, start_items: { Sources.Item }? }
-- `own_rows`: the source's (Sources.Source). `cols`, `totals`
-- and `view`: the values its card's shapes draw and the card the layer
-- suggests (C.LayerCol; lib/layer_views.luau puts your choices over it).
-- `options`: the choices a provider offers. `fact_cols`: the facts you can
-- pick (a provider's cols, a built-in's parts); `slots`: where each shows.
-- `actions`: the buttons on its card's header; `notes`: a note per sphere
-- group; `refresh`: the source's (a `refresh` action needs it).
export type Column = {
	id: string,
	label: string,
	icon: string,
	title: string,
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
	weighs: string?,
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

-- A big number in thousands, millions or billions: 950, 27.9k, 1.2M, 8.9B. A
-- number that would round to 1000 of one unit reads in the next one: 999,500
-- is 1M, not 1000k (as lib/probe.luau Probe.k).
local BIG_AT: { number } = { 1e9, 1e6, 1e3, 1 }
local BIG_SUFFIX: { string } = { "B", "M", "k", "" }
local function big(v: number): string
	local a = math.abs(v)
	local i = #BIG_AT
	for j, at in BIG_AT do
		if a >= at then
			i = j
			break
		end
	end
	local function spell(at: number): string
		if at == 1 then return if v == math.floor(v) then tostring(v) else string.format("%.1f", v) end
		local n = v / at
		return if math.abs(n) >= 100 then string.format("%d", math.floor(n + 0.5)) else (string.gsub(string.format("%.1f", n), "%.0$", ""))
	end
	local text = spell(BIG_AT[i])
	if i > 1 and math.abs(tonumber(text) or 0) >= 1000 then
		i -= 1
		text = spell(BIG_AT[i])
	end
	return text .. BIG_SUFFIX[i]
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
		return Model.age(now - v, true)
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
-- the folder has none of them. A plain count (no kind, no unit) says its
-- label (`P0 1`), and a zero one is left out, as a built-in leaves out its
-- zero counts. A col's `solo` goes on its fact. `gaps` (the header's
-- facts): a picked fact the folder lacks leaves a `gap` bit in its place,
-- so a header pair keeps its shape (user, 2026-11-27: "keep the slot").
local function picked_bits(pick: { string }, by_id: { [string]: C.LayerCol }, fact: Sources.Fact, now: number, gaps: boolean?): { Bit }?
	local out: { Bit } = {}
	local real = 0
	local function add(b: Bit)
		table.insert(out, b)
		real += 1
	end
	for _, id in pick do
		-- A provider's own facts as it gives them (LayerViews.OWN).
		if id == LayerViews.OWN then
			for _, b in fact.bits do add(b) end
			continue
		end
		local c = by_id[id]
		local solo = c ~= nil and c.solo == true
		local before = real
		-- A built-in's parts are its facts: a missing one (a zero count) is
		-- none, not its raw value; a fact of several bits is in `many`.
		if fact.many ~= nil and fact.many[id] ~= nil then
			for _, b in fact.many[id] do add(b) end
		elseif fact.parts ~= nil then
			local part = fact.parts[id]
			if part ~= nil then
				if solo and not part.solo then
					part = table.clone(part)
					part.solo = true
				end
				add(part)
			end
		else
			local v = if fact.vals ~= nil then fact.vals[id] else nil
			if v ~= nil and c ~= nil and c.kind ~= "trend" then
				local plain = c.kind == nil and c.unit == nil and type(v) == "number"
				if not (plain and v == 0) then
					local text = Facts.value_text(c, v, now)
					add({ text = if plain then c.label .. " " .. text else text, tone = if fact.tones ~= nil then fact.tones[id] else nil, solo = if solo then true else nil })
				end
			end
		end
		if gaps and real == before and (c == nil or c.kind ~= "trend") then
			table.insert(out, { text = "", kind = "gap", solo = if solo then true else nil })
		end
	end
	return if real > 0 then out else nil
end

-- The lines under a folder: the source's own items, then the lines of each
-- fact in the row slot, in its order (a fact's row form: Health's failing
-- checks, Git's changed files, a provider's `lines`). An item whose key an
-- earlier one took is left out.
local function lines_of(fact: Sources.Fact, row: { string }?): { Sources.Item }?
	local lines = fact.lines
	if lines == nil then return fact.items end
	local out: { Sources.Item } = {}
	local seen: { [string]: boolean } = {}
	local function add(list: { Sources.Item }?)
		for _, item in list or {} do
			if not seen[item.key] then
				seen[item.key] = true
				table.insert(out, item)
			end
		end
	end
	add(fact.items)
	-- Its own bits as one fact (a choice saved before the layer named its
	-- facts) bring all its lines, as before.
	if row ~= nil and table.find(row, LayerViews.OWN) == nil then
		for _, id in row do add(lines[id]) end
	else
		for _, list in lines do add(list) end
	end
	return if #out > 0 then out else nil
end

-- One folder's facts. Both project rows and list cards draw these exact
-- bits; an unrelated own bit cannot stand in for a missing picked value.
local function cell_of(src: Sources.Source, cwd: string, fact: Sources.Fact, by_id: { [string]: C.LayerCol }, pick: { string }, slots: LayerViews.Slots, now: number): Cell
	local bits = picked_bits(pick, by_id, fact, now) or {}
	local picks: { Pick } = table.create(#pick)
	for _, id in pick do
		table.insert(picks, { id = id, bits = picked_bits({ id }, by_id, fact, now) or {} })
	end
	local head = slots.head
	local start = slots.start
	local title = fact.title or default_title(src.label, bits)
	-- With a tap: the folder's own title, then what the tap does.
	if fact.tap then title = if fact.title then fact.title .. " · " .. fact.tap.title else fact.tap.title end
	return {
		bits = bits,
		title = title,
		act = if fact.tap then LayerAct.tap_id(src.id, cwd, nil, fact.tap) else fact.act,
		tap = fact.tap,
		weight = fact.weight or Facts.weight(bits),
		quiet = fact.quiet == true,
		vals = fact.vals,
		head = if #head > 0 then picked_bits(head, by_id, fact, now, true) else nil,
		parts = fact.parts,
		own = fact.bits,
		items = lines_of(fact, slots.row),
		-- Every line of the folder by its list, shown or not (LayerAct.find).
		own_items = fact.items,
		lines = fact.lines,
		actions = fact.actions,
		picks = picks,
		-- The start page's facts and lines (LayerViews `start`): the same
		-- facts and row forms as the row, picked by the start slot.
		start = if #start > 0 then picked_bits(start, by_id, fact, now) else nil,
		start_items = if #start > 0 then lines_of(fact, start) else nil,
	}
end

local LIST_VIEW: C.LayerView = { shape = "list" }

-- Every source in your order (LayerViews.ordered), else the sources' own
-- (Sources.list): agents, git, the providers by id, health, context, forge.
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
		local slots = LayerViews.slots(ui, { id = src.id, own_rows = src.own_rows, view = view })
		-- An empty project row does not hide the layer card's facts.
		local fact_cols = answer.fact_cols or cols
		local by_id: { [string]: C.LayerCol } = {}
		for _, c in fact_cols do by_id[c.id] = c end
		local pick = LayerViews.card_facts(src.own_rows, slots, view.facts, fact_cols, true)
		local cells: { [string]: Cell } = {}
		for cwd, fact in answer.dirs do
			cells[cwd] = cell_of(src, cwd, fact, by_id, pick, slots, input.now)
		end
		local refresh = src.refresh
		local owner = input.ui
		local column: Column = {
			id = src.id,
			label = src.label,
			icon = src.icon,
			title = src.title,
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
			refresh = if refresh ~= nil then function(cwds: { string }) refresh(cwds, owner) end else nil,
			weighs = src.weighs,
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
