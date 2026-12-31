--!strict
-- `m`: the right-click menu of the selected card or line, from the keyboard.
-- Tern opens `actions.menu` for a pointer only, so this shows Tern's own `menu`
-- node, held open, with the same rows. It is a layer anchored to the selected
-- node: a card and its lane would cut it off. Tern leaves the keys of such a
-- menu to the plugin: ↑ ↓ (and j k), ← → for a submenu, the first letter of a
-- row, ⏎, and esc or m to close. A submenu takes the menu's place, under a row
-- that goes back: Tern fits the first level alone into the window, so one beside
-- it can lie out of sight. The menu is found in the drawn tree, so it has
-- the rows a right-click has at that moment. It belongs to what was selected as
-- it opened: when the cursor is on anything else, it closes.
--
-- Tern's own copy row (`copy`) takes the text of the node held by the pointer.
-- There is none here, so that row is left out.
local C = require("./contracts")
local U = require("./view_ui")

local KeyMenu = {}

type Row = { id: string, label: string, items: { any }? }
type Open = { target: string, path: () -> string?, up: boolean?, prefer: string?, items: { any }, at: string?, group: string? }

local open: { [any]: Open } = setmetatable({}, { __mode = "k" }) :: any

function KeyMenu.is_open(ui: any): boolean
	return open[ui] ~= nil
end

-- What the cursor is on: a pane (in a crew, with its open tab), a past
-- session, a layer's line or the line of closed sessions.
local function target(ui: any): string
	if C.on_closed(ui) then return "closed" end
	if ui.view == "projects" then return "projects " .. tostring(ui.cursor_file or ui.cursor.projects) end
	local pane = ui.cursor[ui.lane]
	-- Crew.sync also tracks a followed tab or a new first unanswered worker.
	local member = if pane == ui.open then ui.crew_active else nil
	return "agents " .. tostring(pane) .. " " .. tostring(member)
end

-- `path`: gives the selected node's path, asked at each draw: a new order of
-- the projects gives the node another path, and its path to another node;
-- `prefer`: the key of a node in it whose menu goes first (a crew card's open
-- tab).
function KeyMenu.toggle(ui: any, path: () -> string?, prefer: string?)
	open[ui] = if open[ui] == nil and path() ~= nil then { target = target(ui), path = path, prefer = prefer, items = {} } else nil
end

function KeyMenu.close(ui: any)
	open[ui] = nil
end

local function without_copy(items: { any }): { any }
	local out: { any } = {}
	for _, item in items do
		if type(item) == "table" then
			if item.id == "copy" or item.hidden == true then continue end
			if item.items ~= nil then
				local own = table.clone(item)
				own.items = without_copy(item.items)
				if #own.items == 0 then continue end
				item = own
			end
		elseif #out == 0 or out[#out] == "-" then
			continue
		end
		table.insert(out, item)
	end
	if out[#out] == "-" then table.remove(out) end
	return out
end

local function rows(items: { any }): { Row }
	local out: { Row } = {}
	for _, item in items do
		if type(item) == "table" and item.id ~= nil and item.disabled ~= true then table.insert(out, item) end
	end
	return out
end

-- The rows the keys are in: the open submenu's, else the menu's.
local function level(state: Open): { Row }
	if state.group ~= nil then
		for _, row in rows(state.items) do
			-- Submenus share one id (lib/menus.luau GROUP), so the label names it.
			if row.items ~= nil and row.label == state.group then return rows(row.items) end
		end
		state.group, state.at = nil, nil
	end
	return rows(state.items)
end

local function place(state: Open, list: { Row }): number?
	for i, row in list do
		if (if row.items ~= nil then row.label else row.id) == state.at then return i end
	end
	return nil
end

-- Tern does not scroll its menu to the marked row, and gives a menu the room
-- under or over its line: at least half the pane. So the rows above go, as in
-- a scroll, until the marked one is surely in sight.
-- (`RICH_PX`: a row with a second line, as Run's.)
local ROW_PX, RICH_PX, TOUCH_PX, LINE_PX, SEP_PX, PAD_PX = 28, 48, 44, 28, 11, 12
-- A row of the pane at its least, and the line the menu hangs on.
local CELL_PX, ANCHOR_PX = 16, 56

local function height(ui: any, item: any): number
	return if type(item) ~= "table" then SEP_PX elseif item.header ~= nil then LINE_PX elseif item.detail ~= nil then RICH_PX elseif ui.return_touch then TOUCH_PX else ROW_PX
end

local function cut(ui: any, state: Open, items: { any }): { any }
	if ui.settings_rows == nil or state.at == nil then return items end
	local room = (ui.settings_rows * CELL_PX - ANCHOR_PX) / 2 - PAD_PX
	if state.group ~= nil then room -= ROW_PX end -- the row that goes back stays
	local need, at = 0, #items
	for i, item in items do
		need += height(ui, item)
		if type(item) == "table" and item.header == nil and (if item.items ~= nil then item.label else item.id) == state.at then
			at = i
			break
		end
	end
	local from = 1
	while from < at and (need > room or (from > 1 and items[from] == "-")) do
		need -= height(ui, items[from])
		from += 1
	end
	return if from == 1 then items else table.move(items, from, #items, 1, {})
end

local function mark(state: Open, row: Row)
	state.at = if row.items ~= nil then row.label else row.id
end

local function go_back(state: Open)
	state.at, state.group = state.group, nil
end

local function step_to(state: Open, list: { Row }, at: number, by: number)
	mark(state, list[if at == 0 and by < 0 then #list else (at - 1 + by) % #list + 1])
end

-- Whether the key was the menu's, and the id of the row it took.
function KeyMenu.key(ui: any, key: any): (boolean, string?)
	local state = open[ui]
	if state == nil or type(key) ~= "table" then return false, nil end
	if key.ctrl or key.alt or key.meta or ui.editing ~= nil then
		open[ui] = nil
		return false, nil
	end
	-- A new list can move the selection before the next draw closes the menu.
	if state.target ~= target(ui) then
		open[ui] = nil
		return true, nil
	end
	local list = level(state)
	if #list == 0 then
		open[ui] = nil
		return true, nil
	end
	-- 0: nothing is marked, as in a submenu that ⏎ or a click opened.
	local at = place(state, list) or 0
	local name = key.name
	local letter = if type(name) == "string" and #name == 1 then string.lower(name) else nil
	if letter == "m" then
		open[ui] = nil
	elseif name == "escape" or name == "esc" then
		if state.group ~= nil then go_back(state) else open[ui] = nil end
	elseif name == "enter" or name == "right" then
		local row = list[at]
		if row == nil then
			if name == "right" then mark(state, list[1]) end
		elseif row.items ~= nil then
			-- Tern does not mark the repeats of a held key: after ⏎ no row is
			-- marked, so a held one runs none.
			state.group, state.at = row.label, nil
			if name == "right" then mark(state, rows(row.items)[1]) end
		elseif name == "enter" then
			open[ui] = nil
			return true, row.id
		end
	elseif name == "left" then
		if state.group ~= nil then go_back(state) end
	elseif name == "down" or name == "up" then
		step_to(state, list, at, if name == "down" then 1 else -1)
	elseif letter ~= nil then
		for step = 1, #list do
			local row = list[(at - 1 + step) % #list + 1]
			if string.lower(string.sub(row.label, 1, 1)) == letter then
				mark(state, row)
				return true, nil
			end
		end
		-- With no such row, j and k step.
		if letter == "j" or letter == "k" then
			step_to(state, list, at, if letter == "j" then 1 else -1)
		end
	end
	return true, nil
end

-- Each level is a node of its own: Tern closes the one that a pointer picks in.
local function node_key(state: Open): string
	return if state.group ~= nil then "sub" else "menu"
end

-- An event while the menu is open: whether it is the menu's own. A row that a
-- pointer took arrives as the act its right-click menu sends, and closes it;
-- a submenu's row and the row that goes back stay in the menu.
function KeyMenu.event(ui: any, ev: any): boolean
	local state = open[ui]
	if state == nil then return false end
	local own = string.match(ev.id or "", "%.kmenu%.(.+)$")
	if own ~= nil and ev.ev == "action" then
		local act, value = string.match(ev.act or "", "^([^=]+)=(.*)$")
		act, value = act or ev.act, value or ev.value
		if act == "kmenu-open" and state.group == nil then
			state.group, state.at = value, nil
			return true
		elseif act == "kmenu-back" then
			if state.group ~= nil then go_back(state) end
			return true
		end
	end
	-- The level that a pointer left says that it closed.
	if own ~= nil and ev.ev == "toggle" and own ~= node_key(state) then return true end
	if own ~= nil or ev.ev == "action" or ev.ev == "select" or ev.ev == "focus" then open[ui] = nil end
	return own ~= nil and ev.ev == "toggle"
end

local function menu_in(node: any, prefer: string?, file: string?): { any }?
	if type(node) ~= "table" then return nil end
	local p = node.p
	if p ~= nil and p.hidden == true then return nil end
	if prefer == nil and file ~= nil and node.k == "table" and p ~= nil then
		return require("./v_layer_shapes").row_menu(p, file)
	end
	if p ~= nil and p.actions ~= nil and p.actions.menu ~= nil and (prefer == nil or p.key == prefer) then return p.actions.menu end
	for _, child in node.c or {} do
		local found = menu_in(child, prefer, file)
		if found ~= nil then return found end
	end
	return nil
end

-- The node at `keys` under `node`; one with no key is no step of the path.
local function at_path(node: any, keys: { string }, at: number): any?
	if type(node) ~= "table" then return nil end
	local key = if node.p ~= nil then node.p.key else nil
	if key ~= nil then
		if key ~= keys[at] then return nil end
		at += 1
		if at > #keys then return node end
	end
	for _, child in node.c or {} do
		local found = at_path(child, keys, at)
		if found ~= nil then return found end
	end
	return nil
end

local function found_at(main: any, state: Open, path: string, file: string?): (any?, { any }?)
	if state.up then path ..= ".head" end
	local node = at_path(main, string.split((string.gsub(path, "^main%.", "")), "."), 1)
	local items = if node ~= nil then menu_in(node, state.prefer, file) else nil
	return node, if items ~= nil then without_copy(items) else nil
end

-- The open menu over the drawn `main`; nil without one. It closes when its
-- node or that node's menu is gone.
function KeyMenu.layer(ui: any, main: any): any?
	local state = open[ui]
	if state == nil then return nil end
	local path = if state.target == target(ui) and ui.editing == nil then state.path() else nil
	if path == nil then
		open[ui] = nil
		return nil
	end
	if state.up then path = string.gsub(path, "%.[^.]+$", "") end
	local node, items = found_at(main, state, path, ui.cursor_file)
	-- Only a layer line on a project card can borrow its header's menu.
	-- In particular, never search another table or agent on the same card.
	if node ~= nil and items == nil and #state.items == 0 and string.match(path, "%.projects%..+%.lr%-[^.]+$") then
		state.up = true
		path = string.gsub(path, "%.[^.]+$", "")
		node, items = found_at(main, state, path, ui.cursor_file)
	end
	if items == nil or #rows(items) == 0 then
		open[ui] = nil
		return nil
	end
	local group = state.group
	state.items = items
	local list = level(state)
	-- The marked row is gone: Return must not run another in its place.
	if state.group ~= group or (state.at ~= nil and place(state, list) == nil) then
		open[ui] = nil
		return nil
	end
	local shown: { any } = {}
	if state.group ~= nil then
		for _, item in items do
			if type(item) == "table" and item.items ~= nil and item.label == state.group then
				shown = table.clone(cut(ui, state, item.items))
				table.insert(shown, 1, { id = "kmenu-back", label = item.label, icon = "arrow-left" })
				break
			end
		end
	else
		if state.at == nil then mark(state, list[1]) end
		for _, item in cut(ui, state, items) do
			if type(item) == "table" and item.items ~= nil then
				item = { id = "kmenu-open=" .. item.label, label = item.label, icon = item.icon, keys = { "right" } }
			end
			table.insert(shown, item)
		end
	end
	local active = state.at
	if state.group == nil and list[place(state, list) :: number].items ~= nil then active = "kmenu-open=" .. tostring(state.at) end
	-- An open card is as high as its lane: the menu hangs under its header.
	local anchor = path
	for _, child in (node :: any).c or {} do
		if type(child) == "table" and child.p ~= nil and child.p.key == "main" then anchor ..= ".main" end
	end
	return U.node("col", nil, { U.node("overlay", {
		key = "kmenu", role = "ar.kmenu", anchor = { node = anchor, side = "below" }, size = "sm", head = "",
	}, {
		U.node("menu", { key = node_key(state), items = shown, open = true, active = active, trigger = "quiet", icon = "more", title = "Menu" }),
	}) })
end

return KeyMenu
