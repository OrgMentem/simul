--!strict
-- The project cards share a sort chip at the head of the grid.
--
-- The keys: "" today's order (needs you first, then the cache deadline,
-- then the agent count), "name", or "<layer>:<fact>" for a fact of a layer
-- that is on, where some card has a number for it (the card's own values,
-- `Cell.vals`, so the order agrees with what the cards show). Each order
-- runs one way or the other (user, 2026-11-24: "is there an ability to
-- reverse sort?"): "down" is the larger first (high to low, Z to A, needs
-- you first), "up" the smaller first. A fact and today's order start down,
-- Name starts up (A to Z). A project with no value goes after the others
-- either way, in today's order. With spheres grouped, the sort works inside
-- each sphere; the spheres keep your order. Cards by project only. Kept in
-- `ui.vm_sort` and `ui.vm_sort_rev`, saved with the roster (`sort`).
local C = require("./contracts")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)
local Sort = {}

export type Option = { key: string, label: string, layer: string?, icon: string }

local function columns(ctx: any): { any }
	return require("./v_projects").sort_columns(ctx)
end

local function numeric(col: any, fact: any): boolean
	if string.sub(fact.id, 1, 1) == "-" then return false end
	for _, cell in col.cells do
		if cell.vals ~= nil and type(cell.vals[fact.id]) == "number" then return true end
	end
	return false
end

function Sort.options(ctx: any): { Option }
	local out: { Option } = {
		{ key = "", label = "Needs you first", icon = "users" },
		{ key = "name", label = "Name", icon = "list" },
	}
	for _, col in columns(ctx) do
		for _, f in col.fact_cols do
			if numeric(col, f) then
				table.insert(out, { key = col.id .. ":" .. f.id, label = f.label, layer = col.label, icon = col.icon })
			end
		end
	end
	return out
end

-- The chosen option; today's order when the key's layer went off.
function Sort.current(ctx: any): Option
	local key = ctx.ui.vm_sort or ""
	local options = Sort.options(ctx)
	for _, o in options do
		if o.key == key then return o end
	end
	return options[1]
end

-- The way an order starts.
function Sort.default(o: Option): string
	return if o.key == "name" then "up" else "down"
end

-- The way the chosen order runs now.
function Sort.dir(ctx: any): string
	local o = Sort.current(ctx)
	local d = Sort.default(o)
	if ctx.ui.vm_sort_rev == true and (ctx.ui.vm_sort or "") == o.key then
		return if d == "down" then "up" else "down"
	end
	return d
end

-- An option's name for a direction: today's order says which end it puts first.
function Sort.label(o: Option, dir: string): string
	if o.key == "" then return if dir == "down" then "Needs you first" else "Needs you last" end
	return o.label
end

-- The direction in words (titles, and beside the arrow in the list).
function Sort.words(o: Option, dir: string): string
	if o.key == "" then return "" end
	if o.key == "name" then return if dir == "up" then "A to Z" else "Z to A" end
	return if dir == "down" then "high to low" else "low to high"
end

-- A pick: the order in use turns round; another starts its own way.
function Sort.pick(ui: any, key: string)
	if (ui.vm_sort or "") == key then
		ui.vm_sort_rev = if ui.vm_sort_rev then nil else true
	else
		ui.vm_sort = if key == "" then nil else key
		ui.vm_sort_rev = nil
	end
end

function Sort.apply(boxes: { any }, ctx: any)
	local key = Sort.current(ctx).key
	local down = Sort.dir(ctx) == "down"
	if key == "" then
		-- Today's order is the boxes' own; turned round, it runs backwards.
		if not down then
			local n = #boxes
			for i = 1, n // 2 do boxes[i], boxes[n - i + 1] = boxes[n - i + 1], boxes[i] end
		end
		return
	end
	if key == "name" then
		-- By the title the card shows, which a project's page can change.
		local shown: { [any]: string } = {}
		for _, box in boxes do shown[box] = string.lower(C.project_label(ctx.settings, box.project.name)) end
		table.sort(boxes, function(a: any, b: any): boolean
			local x, y = shown[a], shown[b]
			if (x == "") ~= (y == "") then return y == "" end
			if x == y then return a.index < b.index end
			return if down then x > y else x < y
		end)
		return
	end
	local layer, fact = string.match(key, "^([^:]+):(.+)$")
	local col: any = nil
	for _, c in columns(ctx) do
		if c.id == layer then col = c end
	end
	if col == nil then return end
	local value: { [any]: number } = {}
	for _, box in boxes do
		local cell = if box.project.cwd ~= nil then col.cells[box.project.cwd] else nil
		local v = if cell ~= nil and cell.vals ~= nil then cell.vals[fact] else nil
		if type(v) == "number" then value[box] = v end
	end
	table.sort(boxes, function(a: any, b: any): boolean
		local x, y = value[a], value[b]
		if x == y then return a.index < b.index end
		if x == nil then return false end
		if y == nil then return true end
		return if down then x > y else x < y
	end)
end

local function pop(ctx: any): any
	local cur = Sort.current(ctx)
	local dir = Sort.dir(ctx)
	local rows: { any } = {}
	for _, o in Sort.options(ctx) do
		local on = o.key == cur.key
		local label = Sort.label(o, if on then dir else Sort.default(o))
		local kids: { any } = { U.icon(o.icon), U.text("ar-vm-l", label, "l") }
		if o.layer ~= nil then table.insert(kids, U.text("ar-vm-sl", o.layer, "layer")) end
		if on then
			local direction = { U.icon(if dir == "down" then "arrow-down" else "arrow-up") }
			if o.key ~= "" then table.insert(direction, U.text("ar-vm-dw", Sort.words(o, dir), "w")) end
			table.insert(kids, U.div("ar-vm-dir", direction, "dir"))
		end
		local next_dir = if dir == "down" then "up" else "down"
		local title = if on then "Turn round: " .. (if o.key == "" then Sort.label(o, next_dir) else Sort.words(o, next_dir))
			else "Sort by " .. label .. (if o.layer ~= nil then " (" .. o.layer .. ")" else "") .. (if o.key == "" then "" else ", " .. Sort.words(o, Sort.default(o)))
		local fallback = on and cur.key == "" and (ctx.ui.vm_sort or "") ~= ""
		table.insert(rows, U.el("button", {
			key = if o.key == "" then "today" else o.key, class = "ar-vm-so" .. (if on then " is-on" else ""),
			title = title, attrs = { ["aria-label"] = title },
			actions = { click = if fallback then "layers=sort-fallback" else "layers=sort:" .. o.key },
		}, kids))
	end
	local heading = "Sort projects by"
	return U.el("div", { key = "sortpop", class = "ar-vm-sortpop", attrs = { role = "menu", ["aria-label"] = heading }, actions = { click = "layers=stay" } }, {
		U.div("ar-vm-sorthead", {
			U.text("ar-vm-h", heading, "h"),
			require("./info").mark(ctx.ui, "sort", "About the sort", {
				"Simul sorts projects within each sphere. The spheres stay in your order.",
				"A project with no value goes last. Select the current order again to reverse it.",
			}),
		}, "head"),
		U.div("ar-vm-sortlist", rows, "list"),
	})
end

-- "Sort" names the control; the value and its arrow say the order now. A
-- pick makes it pop (keyed by the pick, so each one plays it again).
local function chip(ctx: any): any
	local ui = ctx.ui
	local cur = Sort.current(ctx)
	local dir = Sort.dir(ctx)
	local fresh = U.fresh(ctx.now, ui.vm_sort_at)
	local label = Sort.label(cur, dir)
	local title = "Sort projects by " .. label .. (if cur.layer then " (" .. cur.layer .. ")" else "")
		.. (if cur.key == "" then "" else ", " .. Sort.words(cur, dir))
	if cur.layer ~= nil then label ..= " · " .. cur.layer end
	return U.el("button", {
		key = "sort" .. tostring(ui.vm_sort_n or 0), class = "ar-vm-lorder" .. (if ui.vm_sort_open then " is-open" else "") .. (if fresh then " is-fresh" else ""),
		title = title, attrs = { ["aria-label"] = title, ["aria-expanded"] = tostring(ui.vm_sort_open == true), ["aria-haspopup"] = "menu" },
		actions = { click = "layers=grid-sort" },
	}, { U.icon(if dir == "down" then "arrow-down" else "arrow-up"), U.text("ar-vm-lorder-t", label, "t") })
end

function Sort.grid_head(ctx: any): any?
	if ctx.list == nil then return nil end
	local children = { chip(ctx) }
	if ctx.ui.vm_sort_open then table.insert(children, pop(ctx)) end
	return U.div("ar-grid-sort", children, "grid-sort")
end

-- The saved sort (roster.luau's save): `{ key, rev }`, or nil for today's
-- order. A key whose layer or fact is gone falls back at draw time
-- (Sort.current).
function Sort.dump(ui: any): any?
	if ui.vm_sort == nil and ui.vm_sort_rev ~= true then return nil end
	return { key = ui.vm_sort or "", rev = ui.vm_sort_rev == true }
end

function Sort.read(ui: any, saved: any)
	if type(saved) ~= "table" or type(saved.key) ~= "string" or #saved.key > 200 then return end
	ui.vm_sort = if saved.key == "" then nil else saved.key
	ui.vm_sort_rev = if saved.rev == true then true else nil
end

return Sort
