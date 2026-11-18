--!strict
-- The new-agent form's model picker (0.161.0), which the role chip's
-- chevron opens (lib/v_new.luau `options`). It is Tern's own `picker` node,
-- the sheet omp's model selector uses (docs.stencil.so/tern/elements/
-- lists.md#picker), drawn in the block's layer: omp's roles first, then
-- omp's model catalogue (`omp models --json`, lib/model_pick.luau's cache;
-- the fixture's models in a sandbox) grouped by provider, with each
-- provider's logo. A pick sets the new agent's model: a role
-- (`omp --model slow`) or a model selector (`omp --model
-- openai/gpt-6-astra`, lib/new_agent.luau `options`).
--
-- The picker draws no real field: the block's `key` hook types the search,
-- moves the selection and picks. Pointer events are `select`, `activate` and
-- the action bar's `action`s. State lives on the new-agent sheet
-- (`sheet.mpick = { query = TextEdit buffer, sel = item id }`).
-- Callers: roster.luau (focus of the chevron's tap field, key, event, the
-- layer), lib/v_sheets.luau (no field while it is open).
local Pick = require("./model_pick")
local TextEdit = require("./textedit")
local StartOptions = require("./start_options")
local U = require("./ui")

local M = {}

-- Models listed for one search: the picker virtualizes its rows, but every
-- render sends the whole list over the block's view.
local CAP = 300

local function sheet_of(roster: any): any?
	local sheet = roster.ui.sheet
	return if sheet ~= nil and sheet.kind == "new" then sheet else nil
end

function M.open_on(roster: any): boolean
	local sheet = sheet_of(roster)
	return sheet ~= nil and sheet.mpick ~= nil
end

local function provider(selector: string): string
	return string.match(selector, "^([^/]+)/") or "omp"
end

-- The rows for the search: ids in order with group headers, and the items.
local function rows(sheet: any): ({ any }, { any }, { string })
	local words: { string } = {}
	for word in string.gmatch(string.lower(sheet.mpick.query.text), "%S+") do
		table.insert(words, word)
	end
	local function hit(hay: string): boolean
		for _, word in words do
			if string.find(hay, word, 1, true) == nil then return false end
		end
		return true
	end
	local items: { any } = {}
	local order: { any } = {}
	local ids: { string } = {}
	local roles: { any } = {}
	for _, r in Pick.roles(sheet.model_roles) do
		local role, selector = r[1], r[2]
		local set = string.find(selector, "/", 1, true) ~= nil
		if hit(string.lower(role .. " " .. selector)) and (set or role == "default") then
			local id = "@" .. role
			table.insert(roles, id)
			table.insert(items, {
				id = id,
				label = { { t = role } },
				detail = { { t = if set then StartOptions.short_name(selector) else "omp's default" } },
				mark = { text = provider(selector), icon = "provider:" .. provider(selector) },
			})
		end
	end
	if #roles > 0 then
		table.insert(order, { group = "roles", label = "Roles", count = #roles })
		for _, id in roles do
			table.insert(order, id)
			table.insert(ids, id)
		end
	end
	local list = Pick.catalogue()
	local groups: { string } = {}
	local by: { [string]: { any } } = {}
	local shown = 0
	for _, m in list or {} do
		if shown >= CAP then break end
		if hit(m.hay) then
			shown += 1
			local p = provider(m.selector)
			if by[p] == nil then
				by[p] = {}
				table.insert(groups, p)
			end
			table.insert(by[p], m)
		end
	end
	for _, p in groups do
		table.insert(order, { group = "p:" .. p, label = p, count = #by[p] })
		for _, m in by[p] do
			table.insert(items, {
				id = m.selector,
				label = { { t = m.name } },
				detail = { { t = string.match(m.selector, "/(.+)$") or m.selector } },
				mark = { text = p, icon = "provider:" .. p },
			})
			table.insert(order, m.selector)
			table.insert(ids, m.selector)
		end
	end
	return items, order, ids
end

local function current_id(sheet: any): string
	local model = (sheet.options or {}).model or "default"
	return if string.find(model, "/", 1, true) ~= nil then model else "@" .. model
end

function M.open(roster: any, api: any, focus: (string) -> ())
	local sheet = sheet_of(roster)
	if sheet == nil then return end
	Pick.prefetch(api, os.time())
	sheet.mpick = { query = { text = "", cursor = 0 }, sel = current_id(sheet) }
	focus("main.app")
end

local function close(sheet: any, focus: (string) -> ())
	sheet.mpick = nil
	focus("main.app.new.body.prompt.editor")
end

local function choose(sheet: any, id: string, focus: (string) -> ())
	sheet.options.model = if string.sub(id, 1, 1) == "@" then string.sub(id, 2) else id
	close(sheet, focus)
end

-- The layer: the picker over the whole block, or nil.
function M.layer(ctx: any): any?
	local sheet = ctx.ui.sheet
	if sheet == nil or sheet.kind ~= "new" or sheet.mpick == nil then return nil end
	local items, order, ids = rows(sheet)
	local p = sheet.mpick
	if table.find(ids, p.sel) == nil then p.sel = ids[1] end
	local list, loading, failed = Pick.catalogue()
	return U.node("col", nil, { U.node("picker", {
		key = "mpick",
		role = "agent-radar.mpick",
		size = "md",
		preview = "none",
		icon = "layers",
		title = { { t = "Model" } },
		subtitle = { { t = "for the new agent" } },
		query = p.query.text,
		cursor = p.query.cursor,
		placeholder = "Search roles and models",
		noun = "models",
		state = if list == nil and loading then "loading" elseif list == nil and failed ~= nil then "error" else "ready",
		message = if failed ~= nil then { { t = failed } } else nil,
		-- Roles plus the catalogue, so the head reads "<shown> of <all>".
		total = if list ~= nil then #list + #Pick.roles(sheet.model_roles) else nil,
		items = items,
		order = order,
		selected = p.sel,
		current = { current_id(sheet) },
		actions = {
			{ id = "close", label = "Cancel", keys = { "esc" } },
			{ id = "pick", label = "Use", keys = { "enter" }, primary = true },
		},
	}) })
end

-- Keys while the picker is open: the search, ↑ ↓, ⏎ and esc. True when used.
function M.key(roster: any, key: any, focus: (string) -> ()): boolean
	local sheet = sheet_of(roster)
	if sheet == nil or sheet.mpick == nil or type(key) ~= "table" then return false end
	local p = sheet.mpick
	local plain = not key.alt and not key.ctrl and not key.meta
	if plain and (key.name == "up" or key.name == "down") then
		local _, _, ids = rows(sheet)
		local at = table.find(ids, p.sel) or 1
		at = math.clamp(at + (if key.name == "up" then -1 else 1), 1, math.max(1, #ids))
		p.sel = ids[at]
		return true
	end
	if plain and key.name == "tab" then return true end
	local result = (TextEdit.key :: any)(p.query, key, false)
	if result == "submit" then
		if p.sel ~= nil then choose(sheet, p.sel, focus) else close(sheet, focus) end
	elseif result == "cancel" then
		close(sheet, focus)
	elseif result == "changed" then
		local _, _, ids = rows(sheet)
		p.sel = ids[1]
	end
	-- Every other key stays with the open picker.
	return true
end

-- The picker's pointer events. True when used.
function M.event(roster: any, ev: any, focus: (string) -> ()): boolean
	local sheet = sheet_of(roster)
	if sheet == nil or sheet.mpick == nil or string.find(ev.id or "", "mpick", 1, true) == nil then return false end
	local p = sheet.mpick
	local item = if type(ev.item) == "table" then ev.item.id elseif type(ev.item) == "string" then ev.item else nil
	if ev.ev == "select" and item ~= nil then
		p.sel = item
	elseif ev.ev == "activate" and item ~= nil then
		choose(sheet, item, focus)
	elseif ev.ev == "action" and ev.act == "pick" and p.sel ~= nil then
		choose(sheet, p.sel, focus)
	elseif ev.ev == "action" and (ev.act == "close" or ev.act == "esc") then
		close(sheet, focus)
	elseif ev.ev == "action" and ev.act == "clear" then
		p.query = { text = "", cursor = 0 }
	end
	return true
end

return M
