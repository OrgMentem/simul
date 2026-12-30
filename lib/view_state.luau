--!strict
-- The block owns these choices, not the window VM. Keep them in block save,
-- beside the existing draft/outbox recovery. Tern keeps scroll offsets and
-- context menus to itself; a conversation's place goes by its turns
-- (lib/v_history.luau `Spot`).
local Drafts = require("./form_drafts")
local ViewState = {}

-- Change this when saved node paths or the meaning of a choice changes.
local SCHEMA = 1
local FIELDS: { [string]: string } = {
	open = "number", open_in_projects = "boolean", cursor_file = "string",
	editing = "number", choosing = "number", search_open = "boolean",
	closed_on = "boolean", closed_refused = "boolean",
	crew_active = "number",
	-- The projects view's pivot, `project` or `layer` (lib/v_projects.luau).
	pivot = "string",
	arena_kit = "boolean",
	-- Edit spheres to open again after Spheres installed (roster.luau `sph:open`).
	spheres_reopen = "boolean",
	folds = "table", checks = "table",
	-- Messages of new-agent forms closed without a start (lib/new_kept.luau).
	new_kept = "table",
	-- The one row (0.84.0, lib/v_row.luau): the agents opened last, which
	-- the lane toggle's hold lists.
	recent = "table",
}
local SHEETS = { settings = true, keys = true, restart = true, close = true, new = true, bring = true, sessions = true }

export type State = { restored: boolean, pending: boolean, generation: number, scheduled: boolean, layout: string?, cursor_file: string?, cursor_cwd: string?, prompt_shown: string? }

-- Numeric-key maps (crew choices and stream pills) need explicit string keys
-- in JSON: a sparse array otherwise loses its pane ids on a save round trip.
local function pane_map(raw: any, reading: boolean): any
	if type(raw) ~= "table" then return nil end
	local out = {}
	for key, value in raw do
		local pane = tonumber(key)
		if pane ~= nil and (type(value) == "number" or type(value) == "string") then
			out[if reading then pane else tostring(pane)] = value
		end
	end
	return out
end

local function copy(value: any): any
	if type(value) ~= "table" then return value end
	local out = {}
	for key, child in value do out[key] = copy(child) end
	return out
end

local function buffer(raw: any): any
	if type(raw) ~= "table" or type(raw.text) ~= "string" then return nil end
	local length = utf8.len(raw.text) or #raw.text
	local function position(n: any): number
		return math.clamp(if type(n) == "number" then math.floor(n) else length, 0, length)
	end
	return { text = raw.text, cursor = position(raw.cursor), anchor = if type(raw.anchor) == "number" then position(raw.anchor) else nil }
end

-- `rows`: the settings rows' layout (lib/v_sheets.luau `Sheets.layout`),
-- kept with an open settings sheet. An open session explorer keeps its
-- selection as its session's file (`sel_file`, lib/v_sessions.luau `sync`).
-- `agents`: the list's, nil before there is one.
function ViewState.dump(ui: any, past: any?, state: State?, rows: string?, agents: { any }?): any
	local choices: any = {}
	for name, kind in FIELDS do
		if type(ui[name]) == kind then choices[name] = copy(ui[name]) end
	end
	choices.search = buffer(ui.search)
	choices.quick_drafts = copy(Drafts.quick_entries(ui))
	choices.crew_pick = pane_map(ui.crew_pick, false)
	-- The followed tab is not a pick: it is saved only with its open card.
	local follow = ui.crew_follow
	if follow ~= nil and follow.root == ui.open then choices.crew_follow = copy(follow) end
	choices.picks = pane_map(ui.picks, false)
	-- An open password field does not come back: its text is not saved, and
	-- the text it opened with may be the password.
	-- Its own name: a Simul up to 0.485.0 reads `answer_input` as the field that
	-- the reply's text is in.
	if ui.answer_input ~= nil and not ui.answer_input.secret then choices.question_field = copy(ui.answer_input) end
	local sheet = ui.sheet
	if sheet ~= nil then
		choices.sheet = copy(sheet)
		-- A pending start/close is an action, not a view choice. Never replay
		-- it or leave its form permanently disabled after its outbox is gone:
		-- the roster disables it again only for a start whose record it still
		-- holds (`reloaded`, roster.luau `adopt_outbox`).
		if choices.sheet.pending ~= nil then
			if sheet.kind == "new" then choices.sheet.reloaded = choices.sheet.pending end
			choices.sheet.pending = nil
			choices.sheet.error = "Simul reloaded; check the result before you try again"
		end
		choices.sheet.backspace_at = nil
		-- An animation stamp (the failed start glyph's one shake) never survives a reload.
		choices.sheet.error_at = nil
		if sheet.kind == "settings" then
			-- The old layout lets restore find a setting by name if it moved.
			-- Numbered edits are safe only under the same layout.
			choices.sheet.rows = rows
		end
	end
	local selections: any = {}
	for key, draft in ui.drafts do
		if draft.buf.anchor ~= nil then
			selections[key] = { text = draft.buf.text, anchor = draft.buf.anchor }
		end
	end
	local cursor_cwd = if state ~= nil then state.cursor_cwd else nil
	if ui.cursor_file ~= nil then
		for cwd, sessions in past or {} do
			for _, session in sessions do
				if session.file == ui.cursor_file then cursor_cwd = cwd; break end
			end
			if cursor_cwd == cwd then break end
		end
	end
	-- The places in the cards' conversations: the new block's boxes start at their top.
	return { schema = SCHEMA, choices = choices, selections = selections, cursor_cwd = cursor_cwd, reading = require("./v_history").dump(ui, agents),
		prompt_shown = if state ~= nil then state.prompt_shown else nil }
end

-- Keep the settings destination when a release changes the row order. If a
-- row is gone, open the first row of its old tab.
local function migrate_settings(sheet: any, rows: string): any
	local before = string.split(sheet.rows, ",")
	local old = before[sheet.sel]
	-- A quick action being edited sits after the settings rows: it moves with
	-- their count, its unsaved text in it, to the last tab (Replies).
	if old == nil and sheet.edit ~= nil then
		local after = string.split(rows, ",")
		local moved = table.clone(sheet)
		moved.sel = #after + (sheet.sel - #before)
		moved.page = tonumber(string.match(after[#after], ":(%d+)$")) or sheet.page
		return moved
	end
	local name = if old ~= nil then string.match(old, "^([^:]+):") else nil
	local page = sheet.page or 1
	local first, first_page = nil, nil
	for i, entry in string.split(rows, ",") do
		local key, tab = string.match(entry, "^([^:]+):(%d+)$")
		local tab_number = tonumber(tab)
		if tab_number == nil then continue end
		if key == name then return { kind = "settings", sel = i, page = tab_number, cancel = false } end
		if tab_number == page and first == nil then first = i end
		first_page = first_page or tab_number
	end
	return { kind = "settings", sel = first or 1, page = if first ~= nil then page else first_page or 1, cancel = false }
end

-- The saved row number and drag list size belong to the old list. Resolve
-- the editor only after a pending submission has settled: it may have opened
-- on the optimistic version of the action. Never write over a changed row.
function ViewState.quick(ui: any, actions: { any }, first: number): string?
	local sheet = ui.sheet
	if not sheet or sheet.kind ~= "settings" or sheet.field ~= "quick" or not sheet.edit then return nil end
	local edit = sheet.edit
	sheet.qa_count = #actions
	if not edit.was then
		sheet.sel = first + #actions + 1
		return nil
	end
	local key = Drafts.quick_key(edit.was)
	if Drafts.quick_key(actions[sheet.sel - first]) == key then return nil end
	local target = Drafts.quick_target(actions, edit.was)
	if target and Drafts.quick_key(target) == key then
		sheet.sel = first + (table.find(actions, target) :: number)
		return nil
	end
	local why = if target then "The quick action changed. Reopen it to review your draft"
		else "The quick action is gone. Open Add action to review your draft"
	Drafts.put(ui, Drafts.quick_key(target), {
		label = edit.label.text, prompt = edit.prompt.text, when = edit.when, mode = edit.mode, error = why,
	}, key)
	sheet.sel = first + (if target then table.find(actions, target) :: number else math.min(#actions + 1, require("./contracts").LIMIT.actions))
	sheet.field, sheet.edit, sheet.part, sheet.qa_error = nil, nil, nil, nil
	return why
end

-- `rows`: the settings rows' layout now (lib/v_sheets.luau `Sheets.layout`).
function ViewState.restore(raw: any, ui: any, rows: string?): State
	local state: State = { restored = false, pending = false, generation = 0, scheduled = false }
	if type(raw) ~= "table" or raw.schema ~= SCHEMA or type(raw.choices) ~= "table" then return state end
	local choices = raw.choices
	for name, kind in FIELDS do
		if type(choices[name]) == kind then ui[name] = copy(choices[name]) end
	end
	if type(choices.question_field) == "table" then
		ui.answer_input = copy(choices.question_field)
	elseif type(choices.answer_input) == "table" and type(choices.answer_input.question) == "string" then
		ui.old_input = copy(choices.answer_input)
	end
	-- State saved by an earlier release can hold the Projects mark in Agents.
	if ui.view ~= "projects" then ui.open_in_projects = nil end
	ui.new_kept = require("./new_kept").read(ui.new_kept)
	ui.search = buffer(choices.search)
	Drafts.restore_quick(ui, copy(choices.quick_drafts))
	ui.crew_pick = pane_map(choices.crew_pick, true)
	local follow = choices.crew_follow
	if type(follow) == "table" and type(follow.root) == "number" and type(follow.pane) == "number" then
		ui.crew_follow = { root = follow.root, pane = follow.pane }
	end
	ui.picks = pane_map(choices.picks, true)
	local sheet = choices.sheet
	if type(sheet) == "table" and SHEETS[sheet.kind] and type(sheet.sel) == "number" then
		local valid = true
		if sheet.kind == "new" then
			valid = type(sheet.form) == "table" and type(sheet.form.cwd) == "string"
				and buffer(sheet.form.prompt) ~= nil and buffer(sheet.filter) ~= nil
		elseif sheet.kind == "sessions" then
			valid = type(sheet.cwd) == "string"
		elseif sheet.kind == "settings" then
			valid = rows ~= nil and type(sheet.rows) == "string"
			if rows ~= nil and valid and sheet.rows ~= rows then
				sheet = migrate_settings(sheet, rows)
			end
		end
		if valid then
			ui.sheet = copy(sheet)
			ui.sheet.rows = nil
			if sheet.kind == "sessions" then
				-- Releases before sel_file saved the explorer's file as restore_file.
				local file = if type(sheet.sel_file) == "string" then sheet.sel_file
					elseif type(sheet.restore_file) == "string" then sheet.restore_file else nil
				ui.sheet.sel_file, ui.sheet.restore_file = file, nil
			end
		end
	end
	if type(raw.selections) == "table" then
		for key, selection in raw.selections do
			local draft = ui.drafts[key]
			if draft ~= nil and type(selection) == "table" and selection.text == draft.buf.text and type(selection.anchor) == "number" then
				draft.buf.anchor = math.clamp(selection.anchor, 0, utf8.len(draft.buf.text) or #draft.buf.text)
			end
		end
	end
	require("./v_history").restore(ui, raw.reading)
	state.restored, state.pending = true, true
	state.cursor_file = ui.cursor_file
	state.cursor_cwd = if type(raw.cursor_cwd) == "string" then raw.cursor_cwd else nil
	state.prompt_shown = if type(raw.prompt_shown) == "string" then raw.prompt_shown else nil
	return state
end

-- Unlike the old first_select, a reload keeps an intentionally closed card
-- and an empty selected lane. The shown spheres can change a crew's lane.
-- A card they hide still exists: keep it for when its sphere shows again.
function ViewState.adopt(state: State, ui: any, list: any, shown: any?): boolean
	if not state.restored or list == nil then return false end
	state.restored = false
	local Model = require("./model")
	local scope = shown or list
	local agent = Model.by_pane(scope.agents, ui.open)
	if agent == nil and scope ~= list then agent = Model.by_pane(list.agents, ui.open) end
	if ui.open ~= nil and agent == nil then
		ui.open, ui.open_in_projects, ui.editing, ui.choosing = nil, nil, nil, nil
	elseif agent ~= nil and ui.view == "agents" then
		if ui.cursor[ui.lane] == ui.open then ui.lane = agent.lane end
		-- Its old lane's cursor goes: the roster would take it for a card that
		-- left while it was open, and open another one.
		for _, lane in require("./contracts").LANES do
			if ui.cursor[lane] == agent.pane then ui.cursor[lane] = nil end
		end
		ui.cursor[agent.lane] = agent.pane
	end
	return true
end

-- Do not let an early, empty Past store erase the saved historical cursor:
-- wait while its directory is missing and no finished look of this run has
-- covered it (`covered(dir)`, `covered(nil)` for any). The store leaves out a
-- directory with no sessions, so a covered missing directory is definitive.
function ViewState.wait_past(state: State, ui: any, past: any, covered: (string?) -> boolean): boolean
	if state.cursor_file == nil then return false end
	if ui.cursor_file == state.cursor_file then
		local cwd = state.cursor_cwd
		if cwd ~= nil and past[cwd] == nil and not covered(cwd) then return true end
		if cwd == nil and next(past) == nil and not covered(nil) then return true end
	end
	state.cursor_file, state.cursor_cwd = nil, nil
	return false
end

-- Run a guarded restore with the last reveal, never in an earlier frame that
-- the phone could coalesce away. New input still cancels it before this point.
function ViewState.frame_focus(frame: any): string?
	if #frame.reveals > 0 then return nil end
	local restore: (() -> ())? = frame.restore
	frame.restore = nil
	if restore ~= nil then restore() end
	local focus = frame.focus
	frame.focus = nil
	return focus
end

-- A focus restore may run only after the current view contains its field.
-- Never send a path from an old lane/layout, nor steal focus after new input.
local function has_path(view: any, path: string): boolean
	local parts = string.split(path, ".")
	local node = view[parts[1]]
	for i = 2, #parts do
		local found = nil
		for index, child in (if node ~= nil then node.c or {} else {}) do
			local key = if child.p ~= nil and child.p.key ~= nil then tostring(child.p.key) else tostring(index - 1)
			if key == parts[i] then found = child; break end
		end
		node = found
		if node == nil then return false end
	end
	return node ~= nil
end

function ViewState.cancel(state: State)
	if not state.pending then return end
	state.pending, state.scheduled = false, false
	state.generation += 1
end

function ViewState.layout(ui: any, cols: number, rows: number): string
	local sheet = ui.sheet
	return table.concat({ ui.view, ui.lane, tostring(ui.open), tostring(ui.editing), tostring(ui.search_open),
		if sheet ~= nil then sheet.kind .. ":" .. tostring(sheet.sel) .. ":" .. tostring(sheet.field) else "",
		tostring(cols), tostring(rows) }, "|")
end

function ViewState.rendered(state: State, view: any, ready: boolean, layout: string, focus: string?, schedule: any, send: any)
	if not state.pending then return end
	layout ..= "|" .. tostring(focus)
	if state.layout ~= layout then
		state.layout = layout
		state.generation += 1
		state.scheduled = false
	end
	if not ready or (focus ~= nil and not has_path(view, focus)) then
		if state.scheduled then
			state.generation += 1
			state.scheduled = false
		end
		return
	end
	if state.scheduled then return end
	if focus == nil then ViewState.cancel(state); return end
	local generation = state.generation
	state.scheduled = true
	schedule(function()
		if not state.pending or state.generation ~= generation then return end
		ViewState.cancel(state)
		send(focus)
	end)
end

return ViewState
