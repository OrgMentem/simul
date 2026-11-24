--!strict
-- The project cards' sort, in the view menu (lib/view_menu.luau; from
-- prototype/project-sort design B, moved into the menu: "one view-options
-- control"). User, 2026-11-21: "sort order should not be set by agents.
-- layers maybe?".
--
-- The keys: "" today's order (needs you first, then the cache deadline,
-- then the agent count), "name", or "<layer>:<fact>" for a fact of a layer
-- that is on, where some card has a number for it (the card's own values,
-- `Cell.vals`, so the order agrees with what the cards show). Each order
-- runs one way or the other (user, 2026-11-24: "is there an ability to
-- reverse sort?"): "down" is the larger first (high to low, Z to A, needs
-- you first), "up" the smaller first. A fact and today's order start down,
-- Name starts up (A to Z). A project with no value goes after the others
-- either way, in today's order. With areas grouped, the sort works inside
-- each area; the areas keep your order. Cards by project only. Kept in
-- `ui.vm_sort` and `ui.vm_sort_rev`, saved with the roster (`sort`).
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
	if o.key == "" then return if dir == "down" then "most urgent first" else "most urgent last" end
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
		table.sort(boxes, function(a: any, b: any): boolean
			local x, y = string.lower(a.project.name), string.lower(b.project.name)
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

-- The line above the cards while an order other than today's is on: the
-- only sign of it outside the menu, with its arrow. A tap opens the menu
-- with the sort's list open.
function Sort.line(ctx: any): any?
	local o = Sort.current(ctx)
	local dir = Sort.dir(ctx)
	if o.key == "" and dir == "down" then return nil end
	local U = require("./ui")
	local label = Sort.label(o, dir)
	local what = if o.layer ~= nil then label .. " · " .. o.layer else label
	local title = "Sorted by " .. what .. ", " .. Sort.words(o, dir) .. ": change the sort"
	return U.el("button", { key = "vm-sorted", class = "ar-vm-sorted", title = title, attrs = { ["aria-label"] = title }, actions = { click = "layers=sort-open" } }, {
		U.icon(if dir == "down" then "arrow-down" else "arrow-up"), U.text("ar-vm-sorted-t", "Sorted by " .. what, "t"),
	})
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
