--!strict
-- The rows a layer's sheet has under its card row (lib/v_layer_sheet.luau):
-- its facts and its options (dev/composable-projects-view.md, "Layer
-- views"; user, 2026-11-21, after four rounds of the layer-values
-- prototype on branch `prototype/layer-values`: design A). The layers'
-- order moved to the chips (Reorder, lib/v_layer_sheet.luau).
--
--   Facts   a line per fact, with an example, a Header box and a Row box:
--           where it shows on project cards (lib/layer_views.luau slots);
--           a layer with lines of its own has one more line, its lines,
--           for its row only; a provider that names no facts has one, its
--           own facts as it gives them
--   options a provider's options, each a segmented row
--
-- Acts (lib/v_layer_sheet.luau Sheet.act, lib/layer_views.luau set):
-- `layer-view=<id>:head:<a,b>`, `…:row:<a,b>`, `…:reset:slots`,
-- `…:opt:<name>=<value>`, `…:reset:opt.<name>`.
local Facts = require("./facts")
local LayerViews = require("./layer_views")
local U = require("./ui")

local Values = {}

local LINES = LayerViews.LINES

local function act(id: string, what: string, arg: string): string
	return "layer-view=" .. id .. ":" .. what .. ":" .. arg
end

-- The facts a layer's slots can hold, in its order.
local function facts_of(col: any): { any }
	local out: { any } = {}
	if col.own_rows then table.insert(out, { id = LINES, label = if col.id == "agents" then "Agent lines" else "Last session line", lines = true }) end
	if col.view.facts == nil and not col.own_rows then table.insert(out, { id = LayerViews.OWN, label = "Its own facts", own = true }) end
	for _, c in col.fact_cols do
		if c.kind ~= "trend" then table.insert(out, c) end
	end
	return out
end

-- Whether fact `f` can go in `what`: lines have no header form, and a
-- layer with lines of its own has only them in its row.
local function fits(col: any, f: any, what: string): boolean
	if what == "head" then return not f.lines end
	return not col.own_rows or f.lines == true
end

-- `slot` with `id` in or out, in the facts' order (an emptied slot is sent
-- empty).
local function toggled(slot: { string }, id: string, facts: { any }): string
	local on: { [string]: boolean } = {}
	for _, x in slot do on[x] = true end
	on[id] = not on[id]
	local out: { string } = {}
	for _, f in facts do
		if on[f.id] then table.insert(out, f.id) end
	end
	return table.concat(out, ",")
end

-- An example of a fact: the first folder (by path) that has it.
local function example(col: any, f: any): string
	if f.lines or f.own then return "" end
	local dirs: { string } = {}
	for cwd, cell in col.cells do
		if (cell.parts ~= nil and cell.parts[f.id] ~= nil) or (cell.vals ~= nil and cell.vals[f.id] ~= nil) then table.insert(dirs, cwd) end
	end
	table.sort(dirs)
	local cell = if dirs[1] ~= nil then col.cells[dirs[1]] else nil
	if cell == nil then return "" end
	if cell.parts ~= nil and cell.parts[f.id] ~= nil then return cell.parts[f.id].text end
	return Facts.value_text(f, cell.vals[f.id], os.time())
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
local function slot_box(col: any, f: any, facts: { any }, what: string, key: string, place: string): any
	if not fits(col, f, what) then return box(key, false, "Not in the " .. place, nil) end
	local slot: { string } = col.slots[what]
	local label = string.lower(f.label)
	if table.find(slot, f.id) ~= nil then return box(key, true, "Take " .. label .. " out of the " .. place, act(col.id, what, toggled(slot, f.id, facts))) end
	if not f.lines and count(slot) >= LayerViews.MAX_FACTS then
		return box(key, false, "The " .. place .. " holds " .. tostring(LayerViews.MAX_FACTS) .. " facts", nil, true)
	end
	return box(key, false, "Show " .. label .. " in the " .. place, act(col.id, what, toggled(slot, f.id, facts)))
end

local function grid(col: any): { any }
	local slots = col.slots
	local facts = facts_of(col)
	if #facts == 0 then return {} end
	local head_kids: { any } = { U.icon("list"), U.text("ar-lvname", "Facts", "name"), U.text("ar-lvcol", "Header", "h"), U.text("ar-lvcol", "Row", "r") }
	table.insert(head_kids, if slots.mine then reset_button(col.id, "slots", "Back to the layer's own") else U.el("span", { key = "reset", class = "ar-lvpad" }))
	local kids: { any } = { U.el("div", { key = "head", class = "ar-lrowe is-grid-head" }, head_kids) }
	for _, f in facts do
		table.insert(kids, U.el("div", { key = "f-" .. f.id, class = "ar-lvgrid" }, {
			U.text("ar-lvl", f.label, "l"),
			U.text("ar-lvx", example(col, f), "x"),
			slot_box(col, f, facts, "head", "h", "header"),
			slot_box(col, f, facts, "row", "r", "row"),
			U.el("span", { key = "pad", class = "ar-lvpad" }),
		}))
	end
	return { U.div("ar-lvlist", kids, "values") }
end

-- One option: its name and a segmented row of its values.
local function option_row(ui: any, col: any, o: any): any
	local mine = LayerViews.opts(ui, col.id)
	local chosen = if mine ~= nil and mine[o.id] ~= nil and table.find(o.values, mine[o.id]) then mine[o.id] else nil
	local value = chosen or o.default
	local segs: { any } = {}
	for _, v in o.values do
		table.insert(segs, U.el("button", {
			key = v,
			class = "ar-lseg-b" .. (if v == value then " is-on" else ""),
			title = o.label .. ": " .. v,
			actions = { click = act(col.id, "opt", o.id .. "=" .. v) },
		}, { U.text("ar-lseg-l", v, "l") }))
	end
	local kids: { any } = { U.icon("sliders"), U.text("ar-lvname", o.label, "name"), U.div("ar-lseg", segs, "seg") }
	if chosen ~= nil and chosen ~= o.default then table.insert(kids, reset_button(col.id, "opt." .. o.id, "Back to " .. o.default)) end
	return U.el("div", { key = "opt-" .. o.id, class = "ar-lrowe is-opt", title = "An option of this layer" }, kids)
end

-- A layer's rows: its facts (a layer whose folders get cards of their own,
-- repos, has none) and its options.
function Values.rows(ui: any, col: any): { any }
	local out: { any } = {}
	if col.place ~= "cards" then
		for _, node in grid(col) do table.insert(out, node) end
	end
	for _, o in col.options or {} do
		table.insert(out, option_row(ui, col, o))
	end
	return out
end

return Values
