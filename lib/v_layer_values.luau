--!strict
-- The rows a layer's sheet has under its card row (lib/v_layer_sheet.luau):
-- its facts and its options (dev/composable-projects-view.md, "Layer
-- views"; user, 2026-11-21, after four rounds of the layer-values
-- prototype on branch `prototype/layer-values`: design A). The layers'
-- order moved to the chips (Reorder, lib/v_layer_sheet.luau).
--
--   Facts   a line per fact, with an example, a Header box, a Row box and
--           a Start box: where it shows on project cards and on the
--           new-agent form's start page (lib/layer_views.luau slots,
--           lib/start_lane.luau); a layer with lines of its own has one
--           more line, its lines, for its row only; a provider that names
--           no facts has one, its own facts as it gives them
--   options a provider's options, each a segmented row
--
-- Acts (lib/v_layer_sheet.luau Sheet.act, lib/layer_views.luau set):
-- `layer-view=<id>:head:<fact>`, `…:row:<fact>`, `…:start:<fact>`, `…:reset:slots`,
-- `…:opt:<name>=<value>`, `…:reset:opt.<name>`.
local Facts = require("./facts")
local LayerViews = require("./layer_views")
local Layers = require("./layers")
local U = require("./ui")

local Values = {}

local LINES = LayerViews.LINES
-- The last grid for each roster. A click uses the schema it was drawn
-- against, but the current saved slots. Do not retain the folder cells.
local grids: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

local function act(id: string, what: string, arg: string): string
	return "layer-view=" .. id .. ":" .. what .. ":" .. arg
end

-- The facts a layer's slots can hold, in its order: its named facts, or
-- its own bits as one fact (LayerViews.OWN) when it names none, or while a
-- slot still holds them (a choice saved before the layer named its facts).
local function facts_of(col: any): { any }
	local out: { any } = {}
	local named = false
	for _, c in col.fact_cols do
		if c.kind ~= "trend" and c.id ~= LayerViews.OWN then named = true end
	end
	local slots = col.slots or { head = {}, row = {}, start = {} }
	local saved = table.find(slots.head, LayerViews.OWN) ~= nil or table.find(slots.row, LayerViews.OWN) ~= nil or table.find(slots.start or {}, LayerViews.OWN) ~= nil
	if not col.own_rows and (not named or saved) then table.insert(out, { id = LayerViews.OWN, label = "Layer facts", own = true }) end
	for _, c in col.fact_cols do
		if c.kind ~= "trend" and c.id ~= LayerViews.OWN then table.insert(out, c) end
	end
	return out
end

-- The id fact `f` takes in `what`: its row form in the row and on the start
-- page (Agents' Last session: the last-session line), else its own.
local function slot_id(f: any, what: string): string
	return if (what == "row" or what == "start") and f.row ~= nil then f.row else f.id
end

-- Whether fact `f` can go in `what`: every fact but buttons (kind
-- `buttons`, Run's commands) has a header form; a layer with lines of its
-- own has only its lanes (their agents' lines), its buttons (Agents' new
-- agent, as a line after the agent lines) and its facts' row forms in its
-- row. The start page takes what the row takes but buttons and actions:
-- the page is the new agent (Agents' new-agent line has no Start box).
local function fits(col: any, f: any, what: string): boolean
	if what == "head" then return f.kind ~= "buttons" end
	if what == "start" then
		if LayerViews.NO_FACT[f.kind or ""] then return false end
		return not col.own_rows or f.lane == true or f.row ~= nil
	end
	return not col.own_rows or f.lane == true or f.row ~= nil or LayerViews.NO_FACT[f.kind or ""] == true
end

-- Apply one click to the slot as it stands now, not as it was drawn.
function Values.toggle(ui: any, layer: string, what: string, id: string): boolean
	local grid = grids[ui]
	if grid == nil or grid.id ~= layer then return false end
	local slots = LayerViews.slots(ui, grid)
	local current = if what == "head" then slots.head elseif what == "start" then slots.start else slots.row
	for i, f in grid.facts do
		if slot_id(f, what) ~= id then continue end
		if not fits(grid, f, what) then return false end
		local out = table.clone(current)
		local at = table.find(out, id)
		if at ~= nil then
			table.remove(out, at)
		else
			-- Keep even saved ids that this describe answer no longer offers.
			local pos = #out + 1
			for j = i + 1, #grid.facts do
				pos = math.min(pos, table.find(out, slot_id(grid.facts[j], what)) or pos)
			end
			table.insert(out, pos, id)
		end
		return LayerViews.set(ui, layer, what, table.concat(out, ","))
	end
	return false
end

-- An example of a fact: the first folder (by path) that has it, one whose
-- value is not zero before one whose value is.
local function example(col: any, f: any): string
	if f.own then return "" end
	local first: string? = nil
	local zero = true
	for cwd, cell in col.cells do
		local has = if cell.parts ~= nil then cell.parts[f.id] ~= nil else cell.vals ~= nil and cell.vals[f.id] ~= nil
		if not has then continue end
		local z = cell.parts == nil and cell.vals[f.id] == 0
		if first == nil or (zero and not z) or (z == zero and cwd < first) then
			first, zero = cwd, z
		end
	end
	if first == nil then return "" end
	local cell = col.cells[first]
	return if cell.parts ~= nil then cell.parts[f.id].text else Facts.value_text(f, cell.vals[f.id], os.time())
end

local function reset_button(id: string, what: string, title: string): any
	return U.el("button", { key = "reset", class = "ar-lvreset", title = title, attrs = { ["aria-label"] = title }, actions = { click = act(id, "reset", what) } }, { U.icon("undo") })
end

-- A box: lit with a check when on; hidden where the fact cannot go; dim
-- when its slot is full (`full`).
local function box(key: string, on: boolean, title: string, click: string?, full: boolean?): any
	return U.el("button", {
		key = key,
		class = "ar-lvbox" .. (if on then " is-on" elseif full then " is-full" elseif click == nil then " is-none" else ""),
		title = title,
		attrs = { ["aria-label"] = title, ["aria-pressed"] = if on then "true" else "false" },
		actions = if click ~= nil then { click = click } else nil,
	}, if on then { U.icon("check") } else nil)
end

-- How many facts `slot` holds besides LINES.
local function count(slot: { string }): number
	local n = 0
	for _, id in slot do
		if id ~= LINES then n += 1 end
	end
	return n
end

-- A fact's box for `what` (head or row): off where it cannot go; a box for
-- an unchecked fact takes no tap while its slot holds MAX_FACTS.
local function slot_box(col: any, f: any, what: string, key: string, place: string): any
	if not fits(col, f, what) then return box(key, false, "Not in the " .. place, nil) end
	local slot: { string } = col.slots[what]
	local id = slot_id(f, what)
	local label = (string.gsub(f.label, "^%u%l", string.lower))
	if table.find(slot, id) ~= nil then return box(key, true, "Hide " .. label .. " from the " .. place, act(col.id, what, id)) end
	if count(slot) >= LayerViews.MAX_FACTS then
		return box(key, false, "The " .. place .. " holds " .. tostring(LayerViews.MAX_FACTS) .. " facts", nil, true)
	end
	return box(key, false, "Show " .. label .. " in the " .. place, act(col.id, what, id))
end

local function grid(ui: any, col: any): { any }
	local slots = col.slots
	local facts = facts_of(col)
	grids[ui] = { id = col.id, view = col.view, own_rows = col.own_rows, facts = facts }
	if #facts == 0 then return {} end
	local head_kids: { any } = { U.icon("list"), U.text("ar-lvname", "Facts", "name"), U.text("ar-lvcol", "Header", "h"), U.text("ar-lvcol", "Row", "r"), U.text("ar-lvcol", "Start", "s") }
	table.insert(head_kids, if slots.mine then reset_button(col.id, "slots", "Back to the layer's choice") else U.el("span", { key = "reset", class = "ar-lvpad" }))
	local kids: { any } = { U.el("div", { key = "head", class = "ar-lrowe is-grid-head" }, head_kids) }
	for _, f in facts do
		local sample = example(col, f)
		local row: { any } = {
			U.el("span", { class = "ar-lvl", key = "l", text = f.label, title = f.label }),
			U.el("span", { class = "ar-lvx", key = "x", text = sample, title = sample }),
			slot_box(col, f, "head", "h", "header"),
			slot_box(col, f, "row", "r", "row"),
			slot_box(col, f, "start", "s", "start page"),
			U.el("span", { key = "pad", class = "ar-lvpad" }),
		}
		table.insert(kids, U.el("div", { key = "f-" .. f.id, class = "ar-lvgrid" }, row))
	end
	return { U.div("ar-lvlist", kids, "values") }
end

-- One option: its name and a segmented row of its values.
local function option_row(ui: any, col: any, o: any, value: string?): any
	local mine = LayerViews.opts(ui, col.id)
	local segs: { any } = {}
	for i, v in o.values do
		table.insert(segs, U.el("button", {
			key = "v" .. tostring(i),
			class = "ar-lseg-b" .. (if v == value then " is-on" else ""),
			title = o.label .. ": " .. v,
			actions = { click = act(col.id, "opt", o.id .. "=" .. v) },
		}, { U.text("ar-lseg-l", v, "l") }))
	end
	local kids: { any } = { U.icon("sliders"), U.el("span", { class = "ar-lvname", text = o.label, title = o.label, key = "name" }), U.div("ar-lseg", segs, "seg") }
	if mine ~= nil and mine[o.id] ~= nil then table.insert(kids, reset_button(col.id, "opt." .. o.id, "Back to the layer's choice")) end
	return U.el("div", { key = "opt-" .. o.id, class = "ar-lrowe is-opt", title = "An option of this layer" }, kids)
end

-- A layer's facts and options.
function Values.rows(ui: any, col: any): { any }
	local out = grid(ui, col)
	local sent = Layers.last_options(col.id)
	for _, o in col.options or {} do
		table.insert(out, option_row(ui, col, o, if sent ~= nil then sent[o.id] else nil))
	end
	return out
end

return Values
