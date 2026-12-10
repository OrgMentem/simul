--!strict
-- A layer's view controls what it shows on project cards and on its own
-- card in cards by layer. The layer supplies defaults (Facts.Column `view`).
-- Choices in the layer's sheet (lib/v_layer_sheet.luau) override the defaults.
-- Simul saves them with the view (`ui.layer_views`, `ui.layer_order`,
-- lib/view_state.luau). Pure: no tern, no I/O.
--
--   head   the facts of its widget beside the project name
--   row    the facts of its row on a project card, also its line in cards
--          by layer (a layer with lines of its own: those lines, LINES)
--   start  the facts and lines it shows on the new-agent form's second
--          step, above the message (lib/start_lane.luau, 0.293.0)
--   shape  its card in cards by layer: `list`, `table` or `bars` (the
--          shapes its values allow, Shapes.available)
--   opts   the values you chose for the options a provider offers
--
-- Each fact can appear in the header, in the row, in both or in neither.
-- One order of the layers (`ui.layer_order`) sets the
-- order of the header's widgets, the rows, the cards by layer and the
-- layers' chips.
local Limits = require("./layer_limits")
local LayerViews = {}

export type Choice = { shape: string?, head: { string }?, row: { string }?, start: { string }?, opts: { [string]: string }?, place: string? }
export type View = { shape: string }

local SHAPES: { [string]: boolean } = { list = true, table = true, bars = true }
LayerViews.MAX_FACTS = Limits.COUNT
-- Simul's own slot entries start with `-`, which no fact id can (a
-- provider's col ids are a-z, 0-9 and _, lib/layers.luau).
-- A row's pseudo fact for a layer that draws lines of its own (Agents'
-- agent lines).
LayerViews.LINES = "-lines"
-- A provider that names no facts of its own (`view.facts`): its bits as it
-- gives them, as one fact.
LayerViews.OWN = "-own"
-- The mark of a slot you emptied.
local NONE = "-none"

-- A list of ids as a sheet sends it (`a,b`) or kv keeps it: a-z, 0-9, _
-- and -, each once; nil for none.
local function ids_of(v: any): { string }?
	local list: { any } = if type(v) == "string" then string.split(v, ",") elseif type(v) == "table" then v else {}
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, id in list do
		if type(id) == "string" and #id <= 32 and string.match(id, "^[a-z0-9_-]+$") and not seen[id] then
			seen[id] = true
			table.insert(out, id)
		end
	end
	return if #out > 0 then out else nil
end

-- A slot as a sheet sends it (`a,b`; empty empties it, { NONE }) or kv
-- keeps it (a list): every id valid and once, at most MAX_FACTS facts
-- besides LINES; of Simul's own entries only LINES, OWN, or NONE alone;
-- nil refuses it.
local MARKS: { [string]: boolean } = { [LayerViews.LINES] = true, [LayerViews.OWN] = true }
local function slot_of(v: any): { string }?
	if v == "" then return { NONE } end
	local list: { any } = if type(v) == "string" then string.split(v, ",") elseif type(v) == "table" then v else {}
	if #list == 1 and list[1] == NONE then return { NONE } end
	local out: { string } = {}
	local facts = 0
	for _, id in list do
		if type(id) ~= "string" or not string.match(id, "^[a-z0-9_-]+$") or #id > 32 or table.find(out, id) then return nil end
		if string.sub(id, 1, 1) == "-" and not MARKS[id] then return nil end
		if id ~= LayerViews.LINES then facts += 1 end
		if facts > LayerViews.MAX_FACTS then return nil end
		table.insert(out, id)
	end
	return if #out > 0 then out else nil
end

-- Keep the complete option value that goes back to the provider.
local function opt_value(v: any): boolean
	local n = if type(v) == "string" then utf8.len(v) else nil
	return n ~= nil and n >= 1 and n <= Limits.TEXT
end

local function mine_of(ui: any, id: string): Choice?
	return if ui.layer_views ~= nil then ui.layer_views[id] else nil
end

-- The options you chose for layer `id`, or nil.
function LayerViews.opts(ui: any, id: string): { [string]: string }?
	local mine = mine_of(ui, id)
	return if mine ~= nil then mine.opts else nil
end

-- Where each of a layer's facts shows on a project card. Your choice, else
-- the layer's: its `view.head` in the header and its `view.row` in a row,
-- else its `view.facts` (or its own bits, OWN; or its lines); a layer that
-- suggests the header line (`view.place = "line"`) has no row, and its
-- facts go in the header unless it names `view.head`; one that suggests
-- `off` shows nothing. A place saved before 0.196.0 is your choice over all
-- of that, slot by slot until you set that slot. `col` needs id, own_rows
-- and view.
export type Slots = { head: { string }, row: { string }, start: { string }, mine: boolean }
function LayerViews.slots(ui: any, col: any): Slots
	local mine = mine_of(ui, col.id)
	local facts: { string } = col.view.facts or { LayerViews.OWN }
	local row: { string } = col.view.row or (if col.own_rows then { LayerViews.LINES } else facts)
	local head: { string } = col.view.head or {}
	local saved = if mine ~= nil then mine.place else nil
	if saved == "off" or (saved == nil and col.view.place == "off") then
		head, row = {}, {}
	elseif saved == "head" or saved == "line" then
		-- Beside the name (git) or on the header line, each showed what it
		-- had; the agents' widget left idle out.
		head = if col.id == "agents" then { "needs", "working" } else facts
		row = {}
	elseif saved == "row" then
		head = {}
	elseif col.view.place == "line" then
		if col.view.head == nil then head = facts end
		row = {}
	end
	local function unwrap(list: { string }): { string }
		return if list[1] == NONE then {} else list
	end
	-- Agents' lines were one entry (LINES) until 0.275.0; now each lane has
	-- its own row box (user, 2026-11-27), so a saved LINES stands for all
	-- three.
	local function lanes(list: { string }): { string }
		local at = if col.id == "agents" then table.find(list, LayerViews.LINES) else nil
		if at == nil then return list end
		local out = table.clone(list)
		table.remove(out, at)
		for i, id in LayerViews.LANES do
			if not table.find(out, id) then table.insert(out, at + i - 1, id) end
		end
		return out
	end
	return {
		head = if mine ~= nil and mine.head ~= nil then unwrap(mine.head) else head,
		row = lanes(if mine ~= nil and mine.row ~= nil then unwrap(mine.row) else row),
		-- The start page: your choice, else the layer's (`view.start`), else
		-- nothing; a place saved before 0.196.0 says nothing of it.
		start = if mine ~= nil and mine.start ~= nil then unwrap(mine.start) else col.view.start or {},
		mine = mine ~= nil and (mine.head ~= nil or mine.row ~= nil or mine.start ~= nil or mine.place ~= nil),
	}
end

-- Agents' lanes: each a fact whose header form is dots under the name and
-- whose row form is a line for each agent in that lane.
LayerViews.LANES = { "needs", "working", "idle" }

-- The facts on a layer card: the row's picks except its lines and buttons
-- (a col of kind `action`, Agents' new agent, or `buttons`, Run's
-- commands, and a col's row form, Agents' last-session line), else the
-- layer's suggestions. Lists and tables with neither show all non-trend
-- values (a bits-only layer: its own facts); bars keep the suggested bar.
local NO_FACT: { [string]: boolean } = { action = true, buttons = true }
LayerViews.NO_FACT = NO_FACT
function LayerViews.row_facts(row: { string }, suggested: { string }?, cols: { any }, every: boolean?): { string }
	local skip: { [string]: boolean } = { [LayerViews.LINES] = true }
	for _, c in cols do
		if NO_FACT[c.kind or ""] or c.lane then skip[c.id] = true end
		if c.row ~= nil then skip[c.row] = true end
	end
	local facts: { string } = {}
	for _, id in row do
		if not skip[id] then table.insert(facts, id) end
	end
	row = facts
	if #row > 0 then return row end
	if suggested ~= nil then return suggested end
	if not every then return row end
	if #cols == 0 then return { LayerViews.OWN } end
	local all: { string } = {}
	for _, c in cols do
		if c.kind ~= "trend" and not NO_FACT[c.kind or ""] then table.insert(all, c.id) end
	end
	return all
end

-- The facts on a layer card in cards by layer. An own-rows layer (Agents)
-- shows the facts checked in its header or its row, in the sheet's order,
-- each in its card form (a col's `card`: Last session its age, title and
-- older count; a lane its count, drawn as dots), and no suggestion: only
-- what you turned on (user, 2026-11-27: "i dont have that toggle on").
-- Every other layer: row_facts.
function LayerViews.card_facts(own_rows: boolean?, slots: Slots, suggested: { string }?, cols: { any }, every: boolean?): { string }
	if not own_rows then return LayerViews.row_facts(slots.row, suggested, cols, every) end
	local on: { [string]: boolean } = {}
	for _, id in slots.head do on[id] = true end
	for _, id in slots.row do on[id] = true end
	local out: { string } = {}
	for _, c in cols do
		if NO_FACT[c.kind or ""] or not (on[c.id] or (c.row ~= nil and on[c.row])) then continue end
		for _, id in c.card or { c.id } do table.insert(out, id) end
	end
	return out
end

-- `ids` (layer ids) in your order: the ones you placed first, as placed,
-- then the rest in their own order.
function LayerViews.ordered(ui: any, ids: { string }): { string }
	local order: { string } = ui.layer_order or {}
	if #order == 0 then return ids end
	local remaining: { [string]: boolean } = {}
	for _, id in ids do remaining[id] = true end
	local out: { string } = {}
	for _, id in order do
		if remaining[id] then
			table.insert(out, id)
			remaining[id] = nil
		end
	end
	for _, id in ids do
		if remaining[id] then table.insert(out, id) end
	end
	return out
end

-- The order with layer `id` moved one place (`step` -1 or 1) among `ids`
-- (the layers in your order now), as a sheet sends it (`a,b,c`); nil when it
-- cannot move that way.
function LayerViews.moved(ids: { string }, id: string, step: number): string?
	local i = table.find(ids, id)
	local j = if i ~= nil then i + step else nil
	if i == nil or j == nil or j < 1 or j > #ids then return nil end
	local out = table.clone(ids)
	out[i], out[j] = out[j], out[i]
	return table.concat(out, ",")
end

-- The card a layer's column gets in cards by layer: its suggested shape,
-- your choice over it; a shape its values do not allow falls back to a
-- list. Every card is one column wide.
function LayerViews.view(ui: any, col: any, available: { string }): View
	local mine = mine_of(ui, col.id)
	local shape = (if mine ~= nil then mine.shape else nil) or col.view.shape or "list"
	if not table.find(available, shape) then shape = "list" end
	return { shape = shape }
end

-- A choice from a sheet: `what` is shape; head or row (`arg` the
-- fact ids, `a,b`; empty empties the slot); order (`arg` every layer id in
-- the new order); opt (`name=value`); or reset (`arg` slots or opt.<name>:
-- back to the layer's own). Returns whether it was a valid one (and so
-- stored).
function LayerViews.set(ui: any, id: string, what: string, arg: string): boolean
	if what == "order" then
		local ids = ids_of(arg)
		if ids == nil then return false end
		ui.layer_order = ids
		return true
	end
	ui.layer_views = ui.layer_views or {}
	local mine: Choice = ui.layer_views[id] or {}
	if what == "head" or what == "row" or what == "start" then
		-- A place saved before 0.196.0 keeps the slot you did not set.
		local slots = slot_of(arg)
		if slots == nil then return false end
		if what == "head" then mine.head = slots elseif what == "row" then mine.row = slots else mine.start = slots end
	elseif what == "opt" then
		local name, value = string.match(arg, "^([a-z0-9_]+)=(.+)$")
		if name == nil or not opt_value(value) then return false end
		mine.opts = mine.opts or {}
		;(mine.opts :: any)[name] = value
	elseif what == "reset" then
		if arg == "slots" then
			mine.head, mine.row, mine.start, mine.place = nil, nil, nil, nil
		elseif string.sub(arg, 1, 4) == "opt." and mine.opts ~= nil then
			mine.opts[string.sub(arg, 5)] = nil
			if next(mine.opts) == nil then mine.opts = nil end
		else
			return false
		end
	elseif what == "shape" and SHAPES[arg] then
		mine.shape = arg
	else
		return false
	end
	ui.layer_views[id] = mine
	return true
end

-- A saved value as it came back (lib/view_state.luau): a table of known
-- fields by layer id, anything else dropped.
function LayerViews.read(v: any): { [string]: Choice }?
	if type(v) ~= "table" then return nil end
	local out: { [string]: Choice } = {}
	for id, c in v do
		if type(id) ~= "string" or type(c) ~= "table" then continue end
		local mine: Choice = {}
		if type(c.shape) == "string" and SHAPES[c.shape] then mine.shape = c.shape end
		mine.head = slot_of(c.head)
		mine.row = slot_of(c.row)
		mine.start = slot_of(c.start)
		-- Before 0.196.0 a layer had one place (head, line, row or off).
		if c.place == "head" or c.place == "line" or c.place == "row" or c.place == "off" then mine.place = c.place end
		if type(c.opts) == "table" then
			local opts: { [string]: string } = {}
			for name, value in c.opts do
				if type(name) == "string" and string.match(name, "^[a-z0-9_]+$") and opt_value(value) then opts[name] = value end
			end
			if next(opts) ~= nil then mine.opts = opts end
		end
		if next(mine :: any) ~= nil then out[id] = mine end
	end
	return if next(out) ~= nil then out else nil
end

-- A saved order as it came back: layer ids, or nil.
function LayerViews.read_order(v: any): { string }?
	return if type(v) == "table" then ids_of(v) else nil
end

-- The shape of the saved views: 2 since 0.221.0, when Agents took in
-- History (LayerViews.fold_history).
LayerViews.SCHEMA = 2

local function same(a: { string }, b: { string }): boolean
	if #a ~= #b then return false end
	for i, id in a do
		if b[i] ~= id then return false end
	end
	return true
end

-- Views saved before SCHEMA 2 had a History layer: its last-session line is
-- now Agents' `session` row entry and its facts are Agents' facts. Agents
-- keeps what you saw: History's header facts join Agents' header, and the
-- last-session line stays in Agents' row unless History was off
-- (`history_off`) or its row left the line out. History's view and its place
-- in your order go; a slot equal to Agents' own is not kept as yours.
function LayerViews.fold_history(ui: any, history_off: boolean)
	local old_agents = LayerViews.slots(ui, { id = "agents", own_rows = true, view = { facts = { "needs", "working", "idle" }, head = { "new" } } })
	local old_history = LayerViews.slots(ui, { id = "history", own_rows = true, view = { place = "row", facts = { "last", "title", "older" } } })
	local head = table.clone(old_agents.head)
	local row = table.clone(old_agents.row)
	if not history_off then
		for _, id in old_history.head do
			if not table.find(head, id) and #head < LayerViews.MAX_FACTS then table.insert(head, id) end
		end
		if table.find(old_history.row, LayerViews.LINES) then table.insert(row, "session") end
	end
	local views = ui.layer_views or {}
	local mine: Choice = views.agents or {}
	mine.place = nil
	mine.head = if same(head, { "new" }) then nil elseif #head == 0 then { NONE } else head
	-- Agents' own row, {LINES, "session"}, as slots() reads it back: LINES
	-- stands for every lane since 0.275.0.
	local own_row = table.clone(LayerViews.LANES)
	table.insert(own_row, "session")
	mine.row = if same(row, own_row) then nil elseif #row == 0 then { NONE } else row
	views.history = nil
	views.agents = if next(mine :: any) ~= nil then mine else nil
	ui.layer_views = if next(views) ~= nil then views else nil
	local order = ui.layer_order
	local at = if order ~= nil then table.find(order, "history") else nil
	if at ~= nil then
		table.remove(order, at)
		if #order == 0 then ui.layer_order = nil end
	end
end

return LayerViews
