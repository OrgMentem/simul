--!strict
-- The new-agent form's start page (0.293.0; user, 2026-11-28: "make the
-- new agent page (after the project is picked) customisable … a new lane of
-- toggles aside header and rows in layer options"; prototype/start-lane,
-- design C). Each layer's sheet has a third box per fact, Start
-- (lib/v_layer_values.luau), and the form's second step (lib/v_new.luau
-- `work`) draws, in the layers' order, a panel for each layer whose start
-- slot (LayerViews `start`) shows something for the folder:
--
--   Agents   its lanes' agents ("Running here") and its past sessions
--            ("Pick up where you left off"), as the form drew them before
--            it had a slot; its default start slot holds all of them
--   others   the layer's icon, name and picked facts, then up to MAX_LINES
--            of the folder's lines (items and the picked facts' row
--            forms); a line whose tap or action is a draft puts its prompt
--            in the message (roster.luau `layer-act` open_new)
--
-- Agents' panel takes a full row; the others go two to a row where they
-- fit (new-agent.css `ar-naf-layer`).
local C = require("./contracts")
local LayerAct = require("./layer_act")
local LayerViews = require("./layer_views")
local Shapes = require("./v_layer_shapes")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local StartLane = {}

-- At most this many lines in a layer's panel, as the form's agents (5).
StartLane.MAX_LINES = 5

-- A line carries a field and a click (`new-line=<visit>v<n>`): the field
-- keeps the phone's keyboard up and gives the typing back to the message,
-- and the click does the line's act (roster.luau `new-line`), so a touch
-- and hold or a drag, which the phone sends as a focus but not as a click,
-- does nothing. Each visit to step 2 (a form, `owner`, and its folder) gets
-- its own number, and numbers its acts on its own without reusing one: a
-- line is `st<visit>v<n>`. A tap on a line drawn before the facts changed
-- still does that line's act (lib/layer_act.luau finds it again by its
-- key, or does nothing); a late tap from another visit or another pane's
-- form finds nothing.
type Registry = { visit: number, cwd: string, acts: { string }, numbers: { [string]: number } }
local registries: { [any]: Registry } = setmetatable({}, { __mode = "k" }) :: any
local visits = 0
local function registry(owner: any, cwd: string): Registry
	local r = registries[owner]
	if r == nil or r.cwd ~= cwd then
		visits += 1
		r = { visit = visits, cwd = cwd, acts = {}, numbers = {} }
		registries[owner] = r
	end
	return r
end
local function number_of(r: Registry, act: string): number
	local n = r.numbers[act]
	if n == nil then
		table.insert(r.acts, act)
		n = #r.acts
		r.numbers[act] = n
	end
	return n
end
-- The act of line `n` of `visit` in the form `owner`, while that form still
-- shows that visit's folder (`cwd`: the form's folder now); else nil.
function StartLane.tap(owner: any, visit: number, n: number, cwd: string): string?
	return if StartLane.current(owner, visit, cwd) then registries[owner].acts[n] else nil
end

-- Whether `visit` is the form `owner`'s visit now, at folder `cwd`.
function StartLane.current(owner: any, visit: number, cwd: string): boolean
	local r = registries[owner]
	return r ~= nil and r.visit == visit and r.cwd == cwd
end

-- What a line's tap does: its own tap, else its first draft, open or link
-- action; nil for neither. Also the word its state shows and the kind.
local WORDS: { [string]: string } = { draft = "Draft", open = "Open", link = "Open" }
local function line_act(col: any, cwd: string, item: C.LayerItem): (string?, string?, string?)
	local tap = item.tap
	if tap ~= nil and WORDS[tap.kind] ~= nil then
		return LayerAct.tap_id(col.id, cwd, LayerAct.ref(item), tap), if tap.kind == "draft" and tap.label ~= "" then tap.label else WORDS[tap.kind], tap.kind
	end
	for n, a in item.actions or {} do
		if WORDS[a.kind] ~= nil then
			return LayerAct.id(col.id, cwd, LayerAct.ref(item), n, a.key), if a.kind == "draft" and a.label ~= "" then a.label else WORDS[a.kind], a.kind
		end
	end
	return nil, nil, nil
end

-- A layer's head: its icon, its name, then `rest` (its facts, a count).
local function layer_head(col: any, rest: { any }?): any
	local kids: { any } = { U.icon(col.icon), U.text("ar-naf-section-name", col.label, "name") }
	for _, node in rest or {} do table.insert(kids, node) end
	return U.div("ar-naf-section-head is-layer", kids, "head")
end

-- A layer's panel: its head, then `body`: the layer's lines, or Agents'
-- sections in a body that wraps (`wrap`).
local function panel(col: any, head: any, body: { any }, wrap: boolean): any
	local kids: { any } = { head }
	if wrap then
		table.insert(kids, U.div("ar-naf-layer-body", body, "body"))
	else
		for _, node in body do table.insert(kids, node) end
	end
	return U.div("ar-naf-section ar-naf-layer is-" .. col.id, kids, "L" .. col.id)
end

-- A layer's line, the `i`-th in its panel. Under its layer's head it
-- needs no layer icon: a draft shows a sparkle, an open line a file and a
-- link its icon. An open or a link acts only on the Mac, so the phone draws
-- it without a tap (projects.css `is-mac`). A line with an act is
-- `st<visit>v<n>` (StartLane.tap), one without `sx<i>`.
local function line(r: Registry, col: any, cwd: string, item: C.LayerItem, i: number, inert: boolean): any
	local act, word, kind = line_act(col, cwd, item)
	local glyph: string? = if kind == "draft" then "sparkle" elseif kind == "open" then "file" elseif kind == "link" then "open" else nil
	local kids: { any } = {
		if glyph ~= nil then U.icon(glyph) else U.el("span", { class = "ar-naf-line-gap", key = "gap" }),
	}
	table.insert(kids, Shapes.label(item, "ar-naf-line-title", "title"))
	-- Its second line (a ticket's priority and id) says what it is; a draft
	-- shows as its sparkle, and its tooltip says what a tap does.
	local state = item.sub or word
	if state ~= nil then table.insert(kids, U.text("ar-naf-line-state" .. Shapes.tone(item, true), state, "state")) end
	if not inert then table.insert(kids, U.tap_field("ar-naf-tap", "tap")) end
	local said = if item.lead ~= nil then item.lead.text .. "  " .. item.text else item.text
	local title = (item.tap and item.tap.title) or (if item.sub ~= nil then said .. "\n" .. item.sub else said)
	local key = if act ~= nil then "st" .. tostring(r.visit) .. "v" .. tostring(number_of(r, act)) else "sx" .. tostring(i)
	return U.el("button", {
		key = key,
		class = "ar-naf-line is-layer"
			.. (if kind == "draft" then " is-draft" elseif act == nil then " is-still" else "")
			.. (if LayerAct.mac_only(nil, kind) then " is-mac" else ""),
		title = if kind == "draft" then title .. "\nPut its prompt in the message" else title,
		actions = if act ~= nil and not inert then { click = "new-line=" .. string.sub(key, 3) } else nil,
	}, kids)
end

-- A layer's panel for `cwd`: its head with its picked facts, then its
-- lines. Nil when the folder has neither.
local function layer_panel(r: Registry, col: any, cwd: string, inert: boolean, bit_nodes: (any) -> { any }): any?
	local cell = col.cells[cwd]
	if cell == nil then return nil end
	local bits = cell.start
	local items = cell.start_items or {}
	if (bits == nil or #bits == 0) and #items == 0 then return nil end
	local rest: { any } = {}
	if bits ~= nil and #bits > 0 then
		table.insert(rest, U.div("ar-lbits ar-naf-st-bits", bit_nodes({ bits = bits, title = cell.title }), "bits"))
	end
	if #items > StartLane.MAX_LINES then
		table.insert(rest, U.text("ar-naf-section-count", tostring(#items), "count"))
	end
	local rows: { any } = {}
	for i, item in items do
		if i > StartLane.MAX_LINES then break end
		table.insert(rows, line(r, col, cwd, item, i, inert))
	end
	return panel(col, layer_head(col, rest), if #rows > 0 then { U.div("ar-naf-lines", rows, "lines") } else {}, false)
end

-- The panels of the start page for `cwd` in the form `owner` (its sheet),
-- in the layers' order. `agents` draws Agents' own sections: the lanes its
-- start slot holds (nil: none) and whether it holds the past sessions.
function StartLane.sections(ctx: C.ViewCtx, owner: any, cwd: string, inert: boolean, agents: (lanes: { [string]: boolean }?, past: boolean) -> { any }): { any }
	local r = registry(owner, cwd)
	local Projects = require("./v_projects")
	local out: { any } = {}
	for _, col in Projects.columns(ctx) do
		local start = col.slots.start
		if col.id == "agents" then
			local lanes: { [string]: boolean }? = nil
			for _, id in LayerViews.LANES do
				if table.find(start, id) ~= nil then
					lanes = lanes or {}
					;(lanes :: any)[id] = true
				end
			end
			local nodes = agents(lanes, table.find(start, "session") ~= nil)
			if #nodes > 0 then table.insert(out, panel(col, layer_head(col), nodes, true)) end
		elseif #start > 0 then
			local node = layer_panel(r, col, cwd, inert, Projects.bit_nodes)
			if node ~= nil then table.insert(out, node) end
		end
	end
	return out
end

return StartLane
