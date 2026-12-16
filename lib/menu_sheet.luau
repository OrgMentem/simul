--!strict
-- A small pane's sheet for a group of menu entries (user, 2026-12-16: "do
-- the same for copy and run on the phone"): one row in the menu ("Run…",
-- "Copy…") opens a bottom sheet with the group's entries, as Effort…
-- (lib/effort_sheet.luau) and Compact context… do. The Mac keeps submenus.
-- Tern drew a submenu off the iPhone's screen (Tern 0.9.42 to 0.9.50), and
-- its 0.9.58 phone shell laid one over the menu's own rows (kata: try
-- submenus again after an iOS Tern update).
--
-- Menus are built as the roster renders, so `row` records each group under
-- its key for the render; the open act takes the group of the last render
-- (`frame` keeps the one before too, for an act that lands while the next
-- render builds). Opening keeps its own copy, so a later render does not
-- change a sheet that is up. A tap on a row closes the sheet and runs the
-- entry's act, as a pick in the menu would; a tap outside or Esc closes it.
local U = require("./ui")

local M = {}

export type Group = { title: string, items: { any } }

local current: { [string]: Group } = {}
local previous: { [string]: Group } = {}
local open: { [any]: Group } = setmetatable({}, { __mode = "k" }) :: any

-- At the start of each roster render: the groups recorded since the last
-- one become the previous render's.
function M.frame()
	previous, current = current, {}
end

-- The menu row that opens a sheet of `items` titled `title`; `key` names
-- the group (unique among the menus of one render).
function M.row(key: string, label: string, title: string, items: { any }): any
	current[key] = { title = title, items = items }
	return { id = "menu-sheet=" .. key, label = label }
end

-- The group `key` names in this render, or nil.
function M.group(key: string): Group?
	return current[key]
end

-- The sheet in the roster's layer, or nil.
function M.layer(ctx: any): any?
	local ui = ctx.ui_root or ctx.ui
	local group = open[ui]
	if group == nil then return nil end
	local rows: { any } = {}
	for i, entry in group.items do
		if type(entry) ~= "table" or type(entry.id) ~= "string" then continue end
		local text: { any } = { U.text("cpx-l", entry.label, "l") }
		if type(entry.detail) == "string" then table.insert(text, U.text("msh-d", entry.detail, "d")) end
		local kids: { any } = {}
		if type(entry.icon) == "string" then table.insert(kids, U.icon(entry.icon)) end
		table.insert(kids, U.div("msh-text", text, "text"))
		table.insert(rows, U.el("button", { key = "r" .. i, class = "cpx-row msh-row", actions = { click = "menu-sheet-go=" .. i } }, kids))
	end
	local touch = (ui.settings_cols or 100) <= 60 or (ui.settings_rows or 40) <= 22
	local props: any = { key = "menusheet", role = "ar.coldpop", size = "sm", head = "", modal = true, actions = { outside = "menu-sheet-close" } }
	if touch then props.side = "bottom" else props.anchor = "center" end
	return U.node("col", nil, { U.div("ar-cold-layer", { U.node("overlay", props, { U.div("ar-cold-pop cpx-pop", {
		U.div("ar-cold-head", { U.text("ar-cold-title", group.title, "t") }, "head"),
		U.div("cpx-scroll", { U.div("cpx-rows", rows, "rows") }, "scroll"),
	}, "pop") }) }, "scrim") })
end

-- `menu-sheet=<key>` opens the group's sheet, `menu-sheet-close` closes it
-- and `menu-sheet-go=<n>` closes it and runs its nth entry's act through
-- `run` (the entry's `name=value` id split as Tern splits a menu pick).
-- True when the act was the sheet's.
function M.act(ui: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	if act ~= "menu-sheet" and act ~= "menu-sheet-close" and act ~= "menu-sheet-go" then return false end
	local group = open[ui]
	open[ui] = nil
	if act == "menu-sheet" then
		local found = current[value or ""] or previous[value or ""]
		if found ~= nil then open[ui] = { title = found.title, items = table.clone(found.items) } end
	elseif act == "menu-sheet-go" and group ~= nil then
		local entry = group.items[tonumber(value) or 0]
		if type(entry) == "table" and type(entry.id) == "string" then
			local name, rest = string.match(entry.id, "^([^=]+)=(.*)$")
			if name ~= nil then run(name, rest) else run(entry.id, nil) end
		end
	end
	return true
end

-- Esc closes the sheet. True when it did.
function M.key(ui: any, key: any): boolean
	if type(key) ~= "table" or key.name ~= "escape" or open[ui] == nil then return false end
	open[ui] = nil
	return true
end

return M
