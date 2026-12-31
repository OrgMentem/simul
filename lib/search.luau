--!strict
-- One derived roster for lanes, navigation and project lines. Actions retain
-- the source list. Project indices always come from that source list.
local C = require("./contracts")
local Model = require("./model")
local TextEdit = require("./textedit")
local Archive = require("./archive")
local Links = require("./links")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Search = {}
Search.Focus = require("./focus_view")
Search.Counts = require("./focus_counts")
-- The search's one field is the row's (lib/v_row.luau): the Mac's header
-- and the phone's foot row are the same nodes since 0.93.0.
Search.ROW = "main.app.row.find.field.editor"
-- The node a reveal brings into sight with the field.
Search.REVEAL = "main.app.row"
-- Find's closed sessions (0.134.0; user, 2026-11-16, design C of
-- prototype/closed-find): every closed session whose title, first prompt or
-- folder matches, in the spheres in view (lib/archive.luau). `on`: the chip is
-- on (`ui.closed_on`), or turned on by itself (`auto`: nothing live matches,
-- no agent, closed window's agent or past-session line, but closed sessions
-- do; the user: "auto enable the closed toggle when nothing is found in the
-- search results without it"). `orphans`: the matches in folders with no
-- project card, while on.
export type Closed = { all: { Archive.Entry }, on: boolean, auto: boolean, orphans: { Archive.Entry } }
export type Result = { list: C.List, projects: { [string]: { C.Agent } }, past: { [string]: { C.PastSession } }, closed: Closed }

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

function Search.matches(words: { string }, title: string, project: string?, cwd: string?, window: string?): boolean
	local fields = { string.lower(title), string.lower(project or ""), string.lower(cwd or "") }
	for _, word in words do
		-- A window selector is a whole word, not part of the agent's title.
		if word == window then continue end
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
	ui.focus_panel, ui.focus_cursor = nil, nil
	if clear then TextEdit.set(Search.buffer(ui), "") end
end

local function project_terms(name: string, names: { [string]: string }?): string
	local label = if names then names[name] else nil
	return if label then name .. "\n" .. label else name
end

local function same_folder(path: string, cwd: string?, place_key: ((string) -> string)?): boolean
	return path == cwd or (cwd ~= nil and place_key ~= nil and place_key(path) == place_key(cwd))
end

-- `keep(cwd)`: whether a closed session's folder is in the spheres in view (nil:
-- every folder).
function Search.derive(list: C.List?, past: { [string]: { C.PastSession } }, ui: C.Ui, now: number, view: { string }?, keep: ((string) -> boolean)?, names: { [string]: string }?, repos: { C.LayerRepo }?): Result?
	if not Search.active(ui) then
		-- A cleared search ends a refusal of the closed sessions that came by themselves.
		ui.closed_refused = nil
		return nil
	end
	list = Search.Focus.list(list, view, ui)
	if list == nil then return nil end
	local words = Search.words(Search.buffer(ui).text)
	-- A Mac window and an omp session can spell the same local folder
	-- differently. Compare by place, but use the card's path for its lines.
	local place_key = if tern and tern.runtime and tern.runtime.os == "macos" then require("./spheres").place_key else nil
	local cards: { [string]: Model.Project } = {}
	local archive_labels: { [string]: string }? = if #Archive.list() > 0 then {} else nil
	local visible = table.clone(list)
	visible.agents = {}
	local projects: { [string]: { C.Agent } } = {}
	local sessions: { [string]: { C.PastSession } } = {}
	local matched: { [number]: boolean } = {}
	local crews: { [number]: boolean } = {}
	for _, project in Model.projects(list, now, repos) do
		local terms = project_terms(project.name, names)
		local whole = Search.matches(words, terms, nil, project.cwd)
		local rows: { C.Agent } = {}
		-- Projects can group agents from more than one host. Keep the
		-- local spelling to look up history, and the card's to show it.
		local cwd = project.cwd
		local local_folder = if #project.agents == 0 then cwd else nil
		for _, agent in project.agents do
			if agent.remote == nil and local_folder ~= cwd then
				local path = agent.home or agent.cwd
				if same_folder(path, cwd, place_key) then local_folder = path end
			end
			local match = Search.matches(words, agent.title, terms, agent.cwd)
			if match then
				matched[agent.pane] = true
				if agent.crew then crews[agent.crew] = true end
			end
			if whole or match then table.insert(rows, agent) end
		end
		if whole or #rows > 0 then projects[project.name] = rows end
		if cwd == nil then continue end
		if local_folder == nil then
			-- Model.projects folds a visible local place into the card of
			-- the same name, even when every agent there is remote.
			for _, place in list.places or {} do
				if place.name == project.name and same_folder(place.cwd, cwd, place_key) then
					local_folder = place.cwd
					break
				end
			end
			if local_folder == nil then continue end
		end
		if archive_labels then
			local key = if place_key then place_key(cwd) else cwd
			cards[key] = project
			archive_labels[key] = string.lower(if names then names[project.name] or project.name else project.name)
		end
		local kept: { C.PastSession } = {}
		for _, session in past[local_folder] or past[cwd] or {} do
			if whole or Search.matches(words, session.title, terms, cwd) then
				table.insert(kept, session)
			end
		end
		sessions[cwd] = kept
		if #kept > 0 then projects[project.name] = rows end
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
		local window = "window:" .. (if row.window == "" then "first" else string.lower(row.window))
		if Search.matches(words, row.title, project_terms(row.project, names), row.cwd, window) then
			table.insert(background, row)
		end
	end
	visible.background = background
	visible.facts = table.clone(list.facts)
	visible.facts.in_crews = C.in_crews(visible.agents)
	-- Closed sessions: every match but a closed window's agent's own file.
	local skip: { [string]: boolean } = {}
	for _, row in list.background or {} do
		if row.file ~= nil then skip[row.file] = true end
	end
	local all: { Archive.Entry } = {}
	for _, entry in Archive.matches(words, now, keep, archive_labels, place_key) do
		if not skip[entry.file] then table.insert(all, entry) end
	end
	local live = #visible.agents + #background
	for _, kept in sessions do
		live += #kept
	end
	local auto = ui.closed_on ~= true and ui.closed_refused ~= true and live == 0 and #all > 0
	local on = ui.closed_on == true or auto
	local orphans: { Archive.Entry } = {}
	if on then
		-- The projects view: each match on its project's card, the others on
		-- the "Other folders" card (lib/v_projects.luau). `listed`: the files
		-- each folder's lines hold already.
		local listed: { [string]: { [string]: boolean } } = {}
		for _, entry in all do
			local card = cards[if place_key then place_key(entry.cwd) else entry.cwd]
			if card == nil then
				table.insert(orphans, entry)
			else
				local cwd = card.cwd :: string
				local lines = sessions[cwd]
				local files = listed[cwd]
				if files == nil then
					files = {}
					for _, s in lines do files[s.file] = true end
					listed[cwd] = files
				end
				if not files[entry.file] then
					files[entry.file] = true
					table.insert(lines, { file = entry.file, title = entry.title, at = entry.at })
				end
				if projects[card.name] == nil then projects[card.name] = {} end
			end
		end
		for cwd in listed do
			table.sort(sessions[cwd], function(a: C.PastSession, b: C.PastSession): boolean
				return if a.at == b.at then a.file < b.file else a.at > b.at
			end)
		end
	end
	return { list = visible, projects = projects, past = sessions, closed = { all = all, on = on, auto = auto, orphans = orphans } }
end

-- `list` without the crews whose last worker is closing: they have ended here
-- (Links.without_ending). `roster.crews_ended`: their leads, each with its
-- crew's lane, until the crew is back or the list drops the worker.
local function without_ending(roster: any, list: C.List?): C.List?
	local was = roster.crews_ended
	local out: C.List?, ended = list, nil
	if list ~= nil then out, ended = Links.without_ending(list, roster.ui.close_held) end
	roster.crews_ended = ended
	if was ~= nil then require("./own_moves").back(roster.acted_at, was, out) end
	return out
end

-- Data refreshes prepare directory spheres; a change of engagement only
-- rebuilds the pure projection, keeping Spheres.which out of every render.
function Search.refresh(roster: any, past: any, layers: any, now: number, prepare: boolean?)
	roster.projects_projection_rev = (roster.projects_projection_rev or 0) + 1
	local list, ui = roster.list, roster.ui
	local names = if roster.settings then roster.settings.display_names else nil
	-- Assign names against all projects before focus can hide a conflicting
	-- name. A change of focus or search must not change the repository a pin opens.
	local chosen, cache = roster.raw_repo_projects, roster.repo_names
	if list == nil or chosen == nil then
		cache = nil
	elseif cache == nil or cache.list ~= list or cache.chosen ~= chosen then
		local macos = tern and tern.runtime and tern.runtime.os == "macos"
		cache = { list = list, chosen = chosen, named = Model.named_repos(list, chosen, macos) }
	end
	roster.repo_names = cache
	local repos = if cache then cache.named else nil
	Search.Focus.resolve(roster)
	if roster.focus_view == nil then
		local scope = without_ending(roster, list)
		roster.focus_scope = if scope ~= list then scope else nil
		roster.focus_past, roster.focus_layers, roster.focus_folders = nil, nil, nil
		roster.focus_others = nil
		roster.repo_projects = repos
		roster.filtered = Search.derive(scope, past, ui, now, nil, nil, names, roster.repo_projects)
		return
	end
	-- The closed sessions' folders get their spheres too (lib/archive.luau), so
	-- the spheres in view filter them as they filter agents.
	local archive = Archive.revision()
	if prepare or roster.focus_folders == nil or roster.focus_archive ~= archive then
		local with = table.clone(past or {})
		for _, cwd in Archive.folders() do
			if with[cwd] == nil then with[cwd] = {} end
		end
		-- So do the folders of the idle lane's closed sessions.
		for _, cwd in require("./recent_closed").folders(tern, roster.rc_landing, now) do
			if with[cwd] == nil then with[cwd] = {} end
		end
		Search.Focus.prepare(roster, with, layers)
		roster.focus_archive = archive
		require("./slow_render").mark("focus prepare")
	end
	roster.focus_raw_past, roster.focus_raw_layers = past, layers
	roster.focus_pin, roster.focus_sheet = Search.Focus.engaged(ui), ui.sheet
	roster.focus_card = if roster.focus_pin and ui.view == "agents" then ui.open else nil
	roster.focus_page_edit = ui.page ~= nil and ui.page.edit ~= nil
	local view = Search.Focus.view(roster)
	local folders = if roster.focus_folders ~= nil then roster.focus_folders.folders else list.folder_spheres
	-- Focus rebuilds crews, so the card can move in this view alone.
	local scope = without_ending(roster, Search.Focus.list(list, view, ui))
	local kept, pane = require("./rewind_card").keep_lane(ui, roster.focus_scope, scope, roster.acted_at)
	roster.focus_scope = kept or scope
	if kept ~= nil then roster.lane_kept = pane end
	roster.focus_others = if view ~= nil then roster.focus_scope.facts.others else Search.Focus.others(list.facts.others, view)
	roster.focus_past = Search.Focus.past(past, folders, view, ui)
	roster.focus_layers = Search.Focus.layers(layers, folders, view)
	roster.repo_projects = Search.Focus.repos(repos, folders, view, ui.page)
	roster.focus_counts = Search.Counts.build(roster, now, repos)
	require("./slow_render").mark("focus counts")
	roster.filtered = Search.derive(roster.focus_scope, roster.focus_past, ui, now, nil, if view == nil then nil else function(cwd: string): boolean
		return C.in_view(if folders ~= nil then folders[cwd] else nil, view)
	end, names, roster.repo_projects)
	require("./slow_render").mark("focus derive")
end

function Search.current(roster: any, now: number): C.List?
	local list, ui = roster.list, roster.ui
	if (list == nil or list.focus == nil) and roster.focus_view == nil and roster.focus_override == nil then return roster.focus_scope or list end
	if roster.focus_view == nil or roster.focus_view.file ~= (list and list.focus)
		or roster.focus_view.follow ~= Search.Focus.following(roster)
		or roster.focus_pin ~= Search.Focus.engaged(ui) or roster.focus_sheet ~= ui.sheet
		or roster.focus_card ~= (if roster.focus_pin and ui.view == "agents" then ui.open else nil)
		or roster.focus_page_edit ~= (ui.page ~= nil and ui.page.edit ~= nil) then
		Search.refresh(roster, roster.focus_raw_past or {}, roster.focus_raw_layers, now, false)
		roster.focus_order = true
	end
	return roster.focus_scope or list
end

return Search
