--!strict
-- A card by layer's line order (prototype/view-menu round 3, design B2,
-- 2026-11-24; the user: "i notice sort only appears on the `by Sphere` toggle -
-- do layers not sort? should they?"). Cards by layer keep your layer order
-- (the view menu's drag); what sorts is the lines inside each card, one
-- layer at a time, because a fact means something only inside its own
-- layer:
--
--   ""         heaviest first: the lines that need a look first, by the
--              cell's weight (CONTEXT.md **Weight**; the ⓘ says the layer's
--              own rule, `col.weighs`), today's
--              order for a list or table card. Not "Needs you first": that is
--              the project sort's lane order (user, 2026-11-24)
--   "project"  the project cards' order: the project sort in use, pins first,
--              by sphere while the view groups by sphere (lib/v_projects.luau)
--   "f:<id>"   one of the layer's number facts, high to low (the prefix
--              keeps a fact named "project" apart); a bars card
--              starts on its bar's fact, today's order there
--
-- The card's head names the order in a chip at its end; a tap opens the
-- card's own sort, the project sort's popover with this layer's options. A
-- tap on the order in use turns it round. Any other tap closes it and
-- still acts. Kept in `ui.vm_lines[layer id]`, saved with the roster
-- (`line_orders`, Lines.dump and Lines.read).
local U = require("./ui")
local Shapes = require("./v_layer_shapes")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Lines = {}

export type Option = { key: string, label: string }

local function numeric(col: any, id: string): boolean
	if string.sub(id, 1, 1) == "-" then return false end
	for _, cell in col.cells do
		if cell.vals ~= nil and type(cell.vals[id]) == "number" then return true end
	end
	return false
end

function Lines.options(col: any): { Option }
	local out: { Option } = { { key = "", label = "Heaviest first" }, { key = "project", label = "Project order" } }
	local seen: { [string]: boolean } = {}
	for _, list in { col.fact_cols or {}, col.cols or {} } do
		for _, f in list do
			if not seen[f.id] and numeric(col, f.id) then
				seen[f.id] = true
				table.insert(out, { key = "f:" .. f.id, label = f.label or f.id })
			end
		end
	end
	return out
end

local function default_key(col: any, shape: string): string
	local bar = if shape == "bars" then Shapes.bar_col(col) else nil
	return if bar ~= nil then "f:" .. bar.id else ""
end

-- The order in use and its direction ("down": worst, last in the project
-- order turned round, or the higher value first).
function Lines.current(ui: any, col: any, shape: string): (Option, string)
	local pick = (ui.vm_lines or {})[col.id]
	local key = if pick ~= nil then pick.key else default_key(col, shape)
	for _, o in Lines.options(col) do
		if o.key == key then return o, if pick ~= nil and pick.rev then "up" else "down" end
	end
	return Lines.options(col)[1], "down"
end

function Lines.label(o: Option, dir: string): string
	if o.key == "" then return if dir == "down" then "Heaviest first" else "Lightest first" end
	if o.key == "project" then return if dir == "down" then "Project order" else "Project order, turned round" end
	return o.label
end

function Lines.words(o: Option, dir: string): string
	if o.key == "" then return "" end
	if o.key == "project" then return if dir == "down" then "as the project cards" else "the project cards turned round" end
	return if dir == "down" then "high to low" else "low to high"
end

-- The card's lines in the order in use (`lines`: Facts.lines, heaviest first
-- with the project order as its tie).
function Lines.apply(ui: any, col: any, lines: { any }, shape: string): { any }
	local o, dir = Lines.current(ui, col, shape)
	local down = dir == "down"
	local out = table.clone(lines)
	if o.key == "" then
		if not down then
			table.sort(out, function(a: any, b: any): boolean
				if a.cell.weight ~= b.cell.weight then return a.cell.weight < b.cell.weight end
				return a.rank < b.rank
			end)
		end
		return out
	end
	if o.key == "project" then
		table.sort(out, function(a: any, b: any): boolean
			return if down then a.rank < b.rank else a.rank > b.rank
		end)
		return out
	end
	local id = string.sub(o.key, 3)
	table.sort(out, function(a: any, b: any): boolean
		local x = if a.cell.vals ~= nil then a.cell.vals[id] else nil
		local y = if b.cell.vals ~= nil then b.cell.vals[id] else nil
		x = if type(x) == "number" then x else nil
		y = if type(y) == "number" then y else nil
		if x == y then return a.rank < b.rank end
		if x == nil then return false end
		if y == nil then return true end
		return if down then x > y else x < y
	end)
	return out
end

-- `vm-lines=<layer>:open` opens or closes a card's sort; `<layer>:pick:<key>`
-- takes an order (the one in use turns round) and closes it. Any other act
-- closes an open one, as a tap past a popover would. True when it was ours.
function Lines.act(ui: any, act: string, value: string?): boolean
	if act ~= "vm-lines" then
		ui.vm_lines_open = nil
		return false
	end
	local id, what, key = string.match(value or "", "^([^:]+):(%a+):?(.*)$")
	if id == nil then return true end
	if what == "open" then
		ui.vm_lines_open = if ui.vm_lines_open == id then nil else id
	elseif what == "pick" then
		ui.vm_lines = ui.vm_lines or {}
		local pick = ui.vm_lines[id]
		local current = if pick ~= nil then pick.key else (ui.vm_lines_default or {})[id] or ""
		if current == key then
			ui.vm_lines[id] = { key = key, rev = not (pick ~= nil and pick.rev) or nil }
		else
			ui.vm_lines[id] = { key = key }
		end
		ui.vm_lines_open = nil
		ui.vm_lines_n, ui.vm_lines_at, ui.vm_lines_id = (ui.vm_lines_n or 0) + 1, os.time(), id
	end
	return true
end

-- The card head's part: the order's name as the chip that opens the card's
-- own sort, and the sort while it is open.
function Lines.head(ctx: any, col: any, shape: string): { any }
	local ui = ctx.ui
	-- What `pick` compares against while no order is chosen yet.
	ui.vm_lines_default = ui.vm_lines_default or {}
	ui.vm_lines_default[col.id] = default_key(col, shape)
	local o, dir = Lines.current(ui, col, shape)
	local label = Lines.label(o, dir)
	local arrow = U.icon(if dir == "down" then "arrow-down" else "arrow-up")
	local title = "Lines: " .. label .. (if o.key == "" then "" else ", " .. Lines.words(o, dir))
	local open = ui.vm_lines_open == col.id
	local fresh = ui.vm_lines_id == col.id and U.fresh(ctx.now, ui.vm_lines_at)
	local out: { any } = { U.el("button", {
		key = "order" .. (if ui.vm_lines_id == col.id then tostring(ui.vm_lines_n or 0) else ""),
		class = "ar-vm-lorder" .. (if open then " is-open" else "") .. (if fresh then " is-fresh" else ""),
		title = title,
		attrs = { ["aria-label"] = title, ["aria-expanded"] = tostring(open) },
		actions = { click = "vm-lines=" .. col.id .. ":open" },
	}, { arrow, U.text("ar-vm-lorder-t", label, "t") }) }
	if open then
		local rows: { any } = {}
		for _, opt in Lines.options(col) do
			local on = opt.key == o.key
			local d = if on then dir else "down"
			local kids: { any } = { U.text("ar-vm-l", Lines.label(opt, d), "l") }
			if on then
				local direction = { U.icon(if dir == "down" then "arrow-down" else "arrow-up") }
				if opt.key ~= "" then table.insert(direction, U.text("ar-vm-dw", Lines.words(opt, dir), "w")) end
				table.insert(kids, U.div("ar-vm-dir", direction, "dir"))
			end
			local next_dir = if dir == "down" then "up" else "down"
			local t = if on then "Turn round: " .. (if opt.key == "" then Lines.label(opt, next_dir) else Lines.words(opt, next_dir))
				else "Sort lines by " .. Lines.label(opt, "down") .. (if opt.key == "" then "" else ", " .. Lines.words(opt, "down"))
			table.insert(rows, U.el("button", {
				key = if opt.key == "" then "worst" else opt.key,
				class = "ar-vm-so" .. (if on then " is-on" else ""),
				title = t, attrs = { ["aria-label"] = t },
				actions = { click = "vm-lines=" .. col.id .. ":pick:" .. opt.key },
			}, kids))
		end
		table.insert(out, U.el("div", { key = "sortpop", class = "ar-vm-sortpop is-card", attrs = { role = "menu", ["aria-label"] = "Sort lines by" },
			actions = { click = "pop-stay" } }, {
			U.div("ar-vm-sorthead", {
				U.text("ar-vm-h", "Sort lines by", "h"),
				require("./info").mark(ui, "lines:" .. col.id, "About the lines' order", {
					"To move this card, drag its layer in the layers menu. Lines do not drag: choose their order below.",
					"Heaviest first: " .. (col.weighs or "the layer puts the lines that need a look first."),
					"Project order follows the project cards and their sort. A fact sorts high to low. A line with no value goes last. Tap the order in use to turn it round.",
				}),
			}, "head"),
			U.div("ar-vm-sortlist", rows, "list"),
		}))
	end
	return out
end

-- The saved line orders (roster.luau's save), by layer id. A key the layer
-- no longer offers falls back at draw time (Lines.current).
function Lines.dump(ui: any): any?
	if ui.vm_lines == nil or next(ui.vm_lines) == nil then return nil end
	local out: { [string]: any } = {}
	for id, pick in ui.vm_lines do out[id] = { key = pick.key, rev = pick.rev == true } end
	return out
end

function Lines.read(ui: any, saved: any)
	if type(saved) ~= "table" then return end
	local out: { [string]: { key: string, rev: boolean? } } = {}
	local n = 0
	for id, pick in saved do
		if n >= 64 then break end
		if type(id) == "string" and #id <= 200 and type(pick) == "table" and type(pick.key) == "string" and #pick.key <= 200 then
			out[id] = { key = pick.key, rev = if pick.rev == true then true else nil }
			n += 1
		end
	end
	if n > 0 then ui.vm_lines = out end
end

return Lines
