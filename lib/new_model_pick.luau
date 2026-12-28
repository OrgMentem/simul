--!strict
-- The new-agent form's model picker (0.161.0), which the role chip's
-- chevron opens (lib/v_new.luau `options`). It is Tern's own `picker` node,
-- the sheet omp's model selector uses (docs.stencil.so/tern/elements/
-- lists.md#picker), drawn in the block's layer: omp's roles first, then
-- omp's model catalogue (`omp models --json`, lib/model_pick.luau's cache;
-- the fixture's models in a sandbox) grouped by provider, with each
-- provider's logo. A pick sets the new agent's model: a role (`slow`) or a
-- model selector (`openai/gpt-6-astra`, lib/new_agent.luau `options`), which
-- the start passes as SIMUL_START_MODEL (lib/start_options.luau).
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

local function provider(selector: string): string
	return string.match(selector, "^([^/]+)/") or "omp"
end

-- The visible ids in order. Only the layer needs the rendered items and headers.
local function rows(sheet: any, list: { Pick.Model }?, render: boolean?): ({ string }, { any }?, { any }?, number)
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
	local items: { any }? = if render then {} else nil
	local order: { any }? = if render then {} else nil
	local ids: { string } = {}
	local roles = Pick.roles(sheet.model_roles)
	-- Pick.roles always puts smol first. A start can use omp's default
	-- even when its role record has no default selector.
	if type((sheet.model_roles or {}).default) ~= "string" then
		table.insert(roles, 2, { "default", "" })
	end
	local role_count = 0
	for _, r in roles do
		local role, selector = r[1], r[2]
		local set = string.find(selector, "/", 1, true) ~= nil
		if not set and role ~= "default" then continue end
		role_count += 1
		if hit(string.lower(role .. " " .. selector)) then
			local id = "@" .. role
			table.insert(ids, id)
			if items ~= nil then
				local p = provider(selector)
				table.insert(items, {
					id = id,
					label = { { t = role } },
					detail = { { t = if set then StartOptions.short_name(selector) else "omp's default" } },
					mark = { text = p, icon = "provider:" .. p },
				})
			end
		end
	end
	if order ~= nil and #ids > 0 then
		table.insert(order, { group = "roles", label = "Roles", count = #ids })
		for _, id in ids do table.insert(order, id) end
	end
	if list == nil then return ids, items, order, role_count end
	local groups: { string } = {}
	local by: { [string]: { any } } = {}
	local shown = 0
	for _, m in list do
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
		if order ~= nil then table.insert(order, { group = "p:" .. p, label = p, count = #by[p] }) end
		for _, m in by[p] do
			if items ~= nil then
				table.insert(items, {
					id = m.selector,
					label = { { t = m.name } },
					detail = { { t = string.match(m.selector, "/(.+)$") or m.selector } },
					mark = { text = p, icon = "provider:" .. p },
				})
			end
			if order ~= nil then table.insert(order, m.selector) end
			table.insert(ids, m.selector)
		end
	end
	return ids, items, order, role_count
end

-- The saved choice can refer to a model that has not loaded. It remains a
-- preference until a visible row can take the selection.
local function active_id(saved: string?, ids: { string }, list: { Pick.Model }?): string?
	if saved ~= nil then
		if table.find(ids, saved) ~= nil then return saved end
		if list == nil and string.find(saved, "/", 1, true) ~= nil then return nil end
	end
	return ids[1]
end

local function active_row(sheet: any): string?
	local list = Pick.catalogue()
	return active_id(sheet.mpick.sel, rows(sheet, list), list)
end

local function current_id(sheet: any): string
	local model = (sheet.options or {}).model or "default"
	return if string.find(model, "/", 1, true) ~= nil then model else "@" .. model
end

function M.open(roster: any, api: Pick.Api, focus: (string) -> ())
	local sheet = sheet_of(roster)
	if sheet == nil then return end
	sheet.mpick = { query = { text = "", cursor = 0 }, sel = current_id(sheet) }
	Pick.prefetch(api, os.time(), sheet.mpick)
	focus("main.app")
end

local function close(sheet: any, focus: (string) -> (), api: Pick.Api)
	sheet.mpick = nil
	Pick.unwatch(api)
	focus("main.app.new.body.prompt.editor")
end

local function choose(sheet: any, id: string, focus: (string) -> (), api: Pick.Api)
	sheet.options.model = if string.sub(id, 1, 1) == "@" then string.sub(id, 2) else id
	close(sheet, focus, api)
end

-- The layer: the picker over the whole block, or nil.
function M.layer(ctx: any, api: Pick.Api): any?
	local sheet = ctx.ui.sheet
	if sheet == nil or sheet.kind ~= "new" or sheet.mpick == nil then return nil end
	local p = sheet.mpick
	-- A restored sheet did not call open in this VM. Join before drawing;
	-- prefetch starts a read only when the cache and retry delay allow it.
	Pick.prefetch(api, os.time(), p)
	local list, loading, failed = Pick.catalogue()
	local ids, items, order, role_count = rows(sheet, list, true)
	return U.node("col", nil, { U.node("picker", {
		key = "mpick",
		role = "simul.mpick",
		size = "md",
		preview = "none",
		icon = "layers",
		title = { { t = "Model" } },
		query = p.query.text,
		cursor = p.query.cursor,
		placeholder = "Search roles and models",
		noun = "models",
		state = if list == nil and loading then "loading" elseif list == nil and failed ~= nil then "error" else "ready",
		message = if failed ~= nil then { { t = failed } } else nil,
		-- Roles plus the catalogue, so the head reads "<shown> of <all>".
		total = if list ~= nil then #list + role_count else nil,
		items = items,
		order = order,
		selected = active_id(p.sel, ids, list),
		current = { current_id(sheet) },
		actions = {
			{ id = "close", label = "Cancel", keys = { "esc" } },
			{ id = "pick", label = "Use", keys = { "enter" }, primary = true },
		},
	}) })
end

-- Keys while the picker is open: the search, ↑ ↓, ⏎ and esc. True when used.
function M.key(roster: any, key: any, focus: (string) -> (), api: Pick.Api): boolean
	local sheet = sheet_of(roster)
	if sheet == nil or sheet.mpick == nil or type(key) ~= "table" then return false end
	if key.name == "escape" then
		close(sheet, focus, api)
		return true
	end
	local p = sheet.mpick
	if key.name ~= "enter" then Pick.prefetch(api, os.time(), p) end
	local plain = not key.alt and not key.ctrl and not key.meta
	if plain and (key.name == "up" or key.name == "down") then
		local list = Pick.catalogue()
		local ids = rows(sheet, list)
		local selected = active_id(p.sel, ids, list)
		local at = if selected ~= nil then table.find(ids, selected) or 1 else 1
		at = math.clamp(at + (if key.name == "up" then -1 else 1), 1, math.max(1, #ids))
		p.sel = ids[at]
		return true
	end
	if plain and key.name == "tab" then return true end
	local result = (TextEdit.key :: any)(p.query, key, false)
	if result == "submit" then
		local selected = active_row(sheet)
		if selected ~= nil then choose(sheet, selected, focus, api) else close(sheet, focus, api) end
	elseif result == "changed" or result == "cut" then
		p.sel = nil
	end
	-- Every other key stays with the open picker.
	return true
end

-- The picker's pointer events. True when used.
function M.event(roster: any, ev: any, focus: (string) -> (), api: Pick.Api): boolean
	local sheet = sheet_of(roster)
	if sheet == nil or sheet.mpick == nil or string.find(ev.id or "", "mpick", 1, true) == nil then return false end
	local p = sheet.mpick
	local item = if type(ev.item) == "table" then ev.item.id elseif type(ev.item) == "string" then ev.item else nil
	if ev.ev == "select" or ev.ev == "activate" then
		local list = Pick.catalogue()
		if item ~= nil and table.find(rows(sheet, list), item) ~= nil then
			if ev.ev == "select" then p.sel = item else choose(sheet, item, focus, api) end
		end
	elseif ev.ev == "action" and ev.act == "pick" then
		local selected = active_row(sheet)
		if selected ~= nil then choose(sheet, selected, focus, api) end
	elseif ev.ev == "action" and (ev.act == "close" or ev.act == "esc") then
		close(sheet, focus, api)
	elseif ev.ev == "action" and ev.act == "clear" then
		p.query = { text = "", cursor = 0 }
	end
	return true
end

return M
