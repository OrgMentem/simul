--!strict
-- One derived roster for lanes, navigation and project lines. Actions retain
-- the source list. Project indices always come from that source list.
local C = require("./contracts")
local Model = require("./model")
local TextEdit = require("./textedit")

local Search = {}
Search.Focus = require("./focus_view")
Search.Counts = require("./focus_counts")
-- The search's one field is the row's (lib/v_row.luau): the Mac's header
-- and the phone's foot row are the same nodes since 0.93.0.
Search.ROW = "main.app.row.find.field.editor"
-- The node a reveal brings into sight with the field.
Search.REVEAL = "main.app.row"
export type Result = { list: C.List, projects: { [string]: { C.Agent } }, past: { [string]: { C.PastSession } } }

function Search.buffer(ui: C.Ui): any
	if ui.search == nil then
		ui.search = { text = "", cursor = 0 }
	end
	return ui.search
end

function Search.words(query: string): { string }
	local words = {}
	for word in string.gmatch(string.lower(query), "%S+") do
		table.insert(words, word)
	end
	return words
end

function Search.matches(words: { string }, title: string, project: string?, cwd: string?): boolean
	local fields = { string.lower(title), string.lower(project or ""), string.lower(cwd or "") }
	for _, word in words do
		local found = false
		for _, field in fields do
			if string.find(field, word, 1, true) ~= nil then
				found = true
				break
			end
		end
		if not found then return false end
	end
	return true
end

function Search.active(ui: C.Ui): boolean
	return ui.search ~= nil and string.find(ui.search.text, "%S") ~= nil
end

-- Icon toggles only an open, empty field; keyboard and focus always open it.
function Search.toggle(ui: C.Ui): boolean
	ui.search_open = not (ui.search_open == true and Search.buffer(ui).text == "")
	return ui.search_open == true
end

function Search.close(ui: C.Ui, clear: boolean)
	ui.search_open = false
	ui.focus_panel, ui.focus_cursor, ui.focus_info = nil, nil, nil
	if clear then TextEdit.set(Search.buffer(ui), "") end
end

function Search.derive(list: C.List?, past: { [string]: { C.PastSession } }, ui: C.Ui, now: number, view: { string }?): Result?
	list = Search.Focus.list(list, view, ui)
	if list == nil or not Search.active(ui) then return nil end
	local words = Search.words(Search.buffer(ui).text)
	local visible = table.clone(list)
	visible.agents = {}
	local projects: { [string]: { C.Agent } } = {}
	local sessions: { [string]: { C.PastSession } } = {}
	local matched: { [number]: boolean } = {}
	local crews: { [number]: boolean } = {}
	for _, project in Model.projects(list, now) do
		local whole = Search.matches(words, project.name, nil, project.cwd)
		local rows: { C.Agent } = {}
		for _, agent in project.agents do
			local match = Search.matches(words, agent.title, agent.project, agent.cwd)
			if match then
				matched[agent.pane] = true
				if agent.crew then crews[agent.crew] = true end
			end
			if whole or match then table.insert(rows, agent) end
		end
		local kept: { C.PastSession } = {}
		for _, session in (if project.cwd ~= nil then past[project.cwd] or {} else {}) do
			if whole or Search.matches(words, session.title, project.name, project.cwd) then
				table.insert(kept, session)
			end
		end
		if project.cwd ~= nil then sessions[project.cwd] = kept end
		if whole or #rows > 0 or #kept > 0 then projects[project.name] = rows end
	end
	-- The agents view keeps a whole crew when any member matches. Use original
	-- rows: project rows restore member lanes and cannot stand in for crew cards.
	for _, agent in list.agents do
		if matched[agent.pane] or (agent.crew and crews[agent.crew]) then
			table.insert(visible.agents, agent)
		end
	end
	visible.crews = {}
	for _, crew in list.crews or {} do
		if crews[crew.root] then table.insert(visible.crews, crew) end
	end
	-- The agents of closed windows match as agents do, and by their window
	-- (`window:2`, the note's search: lib/v_top.luau Top.window_query).
	local background: { C.Background } = {}
	for _, row in list.background or {} do
		local window = "window:" .. (if row.window == "" then "first" else row.window)
		if Search.matches(words, row.title .. "\n" .. window, row.project, row.cwd) then
			table.insert(background, row)
		end
	end
	visible.background = background
	return { list = visible, projects = projects, past = sessions }
end

-- Data refreshes prepare directory areas; a change of engagement only
-- rebuilds the pure projection, keeping Areas.which out of every render.
function Search.refresh(roster: any, past: any, layers: any, now: number, prepare: boolean?)
	local list, ui = roster.list, roster.ui
	Search.Focus.resolve(roster)
	if roster.focus_view == nil then
		roster.focus_scope, roster.focus_past, roster.focus_layers, roster.focus_folders = nil, nil, nil, nil
		roster.focus_others = nil
		roster.filtered = Search.derive(list, past, ui, now)
		return
	end
	if prepare or roster.focus_folders == nil then Search.Focus.prepare(roster, past, layers) end
	roster.focus_raw_past, roster.focus_raw_layers = past, layers
	roster.focus_pin, roster.focus_sheet = Search.Focus.engaged(ui), ui.sheet
	roster.focus_page_edit = ui.page ~= nil and ui.page.edit ~= nil
	local view = Search.Focus.view(roster)
	local folders = if roster.focus_folders ~= nil then roster.focus_folders.folders else list.folder_areas
	roster.focus_scope = Search.Focus.list(list, view, ui)
	roster.focus_others = if view ~= nil then roster.focus_scope.facts.others else Search.Focus.others(list.facts.others, view)
	roster.focus_past = Search.Focus.past(past, folders, view, ui)
	roster.focus_layers = Search.Focus.layers(layers, folders, view)
	roster.focus_counts = Search.Counts.build(roster, now)
	roster.filtered = Search.derive(roster.focus_scope, roster.focus_past, ui, now)
end

function Search.current(roster: any, now: number): C.List?
	local list, ui = roster.list, roster.ui
	local enabled = roster.settings == nil or roster.settings.domain_focus == true
	if (not enabled or list == nil or list.focus == nil) and roster.focus_view == nil and roster.focus_override == nil then return list end
	if not enabled or roster.focus_view == nil or roster.focus_view.file ~= (list and list.focus)
		or roster.focus_pin ~= Search.Focus.engaged(ui) or roster.focus_sheet ~= ui.sheet
		or roster.focus_page_edit ~= (ui.page ~= nil and ui.page.edit ~= nil) then
		Search.refresh(roster, roster.focus_raw_past or {}, roster.focus_raw_layers, now, false)
		roster.focus_order = true
	end
	return roster.focus_scope or list
end

return Search
