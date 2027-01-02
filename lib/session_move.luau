--!strict
-- "Move to project…" in an agent's menu: a list of projects that moves the
-- agent's session to the one you pick. The files of the project it leaves
-- stay where they are. Two moves:
--   its tab    the agent is in the right folder, but its tab is in the Tern
--              session of another project (`C.Agent.other_session`): the tab
--              goes to its project's session, and nothing else changes;
--   a project  omp's /move takes the session to the project's folder, omp
--              restarts and reads the project's instructions, then its tab
--              goes to the project's session (lib/session_move_window.luau).
--
-- The list is Tern's own `picker` node, as the new-agent form's model picker
-- is (lib/new_model_pick.luau): it draws no real field, so the block's `key`
-- hook types the search. On a phone it has no keyboard, and the list scrolls.
-- A tap there only selects: **Move** moves, so a stray tap restarts nothing.
--
-- State per roster ui: the agent's pane and omp session, the search and the
-- selected row. Another session in that pane closes the list. Not saved.
local C = require("./contracts")
local Cold = require("./cold")
local NewAgent = require("./new_agent")
local NewFolder = require("./new_folder")
local ProjectSession = require("./project_session")
local Spheres = require("./spheres")
local TextEdit = require("./textedit")
local U = require("./ui")

local M = {}

-- The id of the row that moves only the tab.
local TAB = "@tab"

type State = { pane: number, session: string?, query: any, sel: string? }
local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

-- The name of the Tern session an agent's tab is in, when that is not its
-- project's. A folder that names no project has no session to go to.
function M.other_session(project: string, cwd: string, session: string?, home: string?): string?
	if session == nil or project == "" or cwd == "" or cwd == "/" or cwd == home or NewFolder.in_temp(cwd) then return nil end
	return if ProjectSession.fold(session) == ProjectSession.fold(project) then nil else session
end

-- Whether only the tab of `agent` can go to its project's session.
local function tab_moves(agent: C.Agent): boolean
	return agent.other_session ~= nil and agent.parked ~= true and agent.state ~= "parked" and agent.state ~= "exited"
end

-- Why the session of `agent` cannot go to another project now; nil when it
-- can. A hibernated omp wakes for it. omp's /move stops a running turn, and
-- the restart after it ends background work.
function M.blocker(agent: C.Agent): string?
	local omp = agent.omp
	if agent.state == "working" then return "It works now"
	elseif agent.state == "waiting_input" then return "It waits for your answer"
	elseif agent.state ~= "idle" then return "It is not at its prompt"
	elseif agent.undrawn == true then return "Tern stopped drawing it"
	elseif agent.omp_session == nil or agent.guessed == true then return "Simul does not know its session"
	elseif omp ~= nil and omp.stops ~= nil then return "It has background work"
	end
	return nil
end

-- Whether the agent's menu has the row: an omp of this machine at its
-- prompt, or an agent whose tab is in another project's session.
function M.offers(agent: C.Agent): boolean
	if agent.remote ~= nil then return false end
	if tab_moves(agent) then return true end
	return agent.state == "idle" and agent.parked ~= true and agent.cwd ~= "" and agent.omp_session ~= nil
		and require("./menus").runs_omp(agent)
end

local function in_pane(list: C.List?, pane: number?): C.Agent?
	for _, agent in if list ~= nil then list.agents else {} do
		if agent.pane == pane then return agent end
	end
	return nil
end

-- The agent the list was opened for, while it is in its pane.
local function agent_of(list: C.List?, s: State): C.Agent?
	local agent = in_pane(list, s.pane)
	return if agent ~= nil and agent.omp_session == s.session then agent else nil
end

-- The projects `agent` can go to, in the new-agent form's order; `query`
-- narrows them as the form's search does. Not its own, no typed folder, and
-- no project that only another host's agents hold.
function M.projects(ctx: any, agent: C.Agent, query: string): { NewAgent.Project }
	local out: { NewAgent.Project } = {}
	if query ~= "" and NewAgent.carrying(ctx, query) then return out end
	local own = { [Spheres.place_key(agent.cwd)] = true, [Spheres.place_key(agent.home or agent.cwd)] = true }
	for _, project in NewAgent.rows(ctx, query) do
		local here = #project.agents == 0
		for _, other in project.agents do here = here or other.remote == nil end
		if here and not project.custom and project.name ~= agent.project and not own[Spheres.place_key(project.cwd)] then
			table.insert(out, project)
		end
	end
	return out
end

-- The ids the list shows, in order, and its projects.
local function rows(ctx: any, agent: C.Agent, query: string): ({ string }, { NewAgent.Project })
	local ids: { string } = {}
	if query == "" and tab_moves(agent) then table.insert(ids, TAB) end
	local projects = M.projects(ctx, agent, query)
	for _, project in projects do table.insert(ids, project.cwd) end
	return ids, projects
end

-- What a move to a project does, in one line over the projects.
local function effect(ctx: any, agent: C.Agent): string
	local why = M.blocker(agent)
	if why ~= nil then return why .. (if tab_moves(agent) then ": only its tab can move" else ": move it later") end
	local tokens = agent.context_tokens
	-- Short: a phone cuts it at about 42 characters.
	return "Files stay. omp restarts" .. (if tokens ~= nil and tokens > 0 then " and rereads " .. Cold.short(tokens) else "")
end

local function selected(s: State, ids: { string }, disabled: boolean): string?
	if s.sel ~= nil and table.find(ids, s.sel) ~= nil then return s.sel end
	return if disabled and ids[1] ~= TAB then nil else ids[1]
end

-- The list over the block, or nil; and the pane it is for. A list whose agent
-- has gone closes.
function M.layer(ctx: any): (any?, number?)
	local ui = ctx.ui_root or ctx.ui
	local s = states[ui]
	if s == nil then return nil end
	local agent = agent_of(ctx.list, s)
	if agent == nil or not M.offers(agent) then
		states[ui] = nil
		return nil
	end
	local home = (if ctx.list ~= nil then ctx.list.focus_home else nil) or ""
	local query = s.query.text
	local ids, projects = rows(ctx, agent, query)
	local why = M.blocker(agent)
	local items: { any }, order: { any } = {}, {}
	if ids[1] == TAB then
		table.insert(items, { id = TAB, label = { { t = "Only its tab" } }, icon = "arrow-right",
			detail = { { t = "from session " .. agent.other_session :: string .. " to " .. agent.project } } })
		table.insert(order, TAB)
	end
	-- A picker with a search draws no subtitle.
	if #projects > 0 then table.insert(order, { group = "projects", label = effect(ctx, agent) }) end
	for _, project in projects do
		local label = project.label or project.name
		table.insert(items, { id = project.cwd, label = { { t = label } }, detail = { { t = Spheres.short(project.cwd, home) } },
			mark = { text = label }, disabled = why })
		table.insert(order, project.cwd)
	end
	local sel = selected(s, ids, why ~= nil)
	-- The button names the place: a phone marks no row as selected.
	local verb = if sel == TAB then "Move its tab" else "Move"
	for _, project in projects do
		if project.cwd == sel then verb = "Move to " .. U.clip(project.label or project.name, 28) end
	end
	return U.node("col", nil, { U.node("picker", {
		key = "smove",
		role = "simul.smove",
		size = "md",
		preview = "none",
		icon = "folder-go",
		title = { { t = "Move to" } },
		query = query,
		cursor = s.query.cursor,
		placeholder = "Search projects",
		noun = "projects",
		tap = "select",
		items = items,
		order = order,
		selected = sel,
		actions = {
			{ id = "close", label = "Cancel", keys = { "esc" } },
			{ id = "move", label = verb, keys = { "enter" }, primary = true, disabled = if sel ~= TAB then why else nil },
		},
	}) }), s.pane
end

-- Whether a list is up that the next draw shows.
function M.up(ui: any, list: C.List?): boolean
	local s = states[ui]
	local agent = if s ~= nil then agent_of(list, s) else nil
	return agent ~= nil and M.offers(agent)
end

-- The roster's own acts (roster.luau `perform`): `move-go=<pane>:<folder>` asks
-- the window for the move; with no folder, for its tab alone.
export type Run = (act: string, value: string) -> ()

-- Takes the row `id`: closes the list and asks for its move.
local function take(ctx: any, id: string?, run: Run)
	local ui = ctx.ui_root or ctx.ui
	local s = states[ui]
	local agent = if s ~= nil then agent_of(ctx.list, s) else nil
	if s == nil or agent == nil or id == nil or table.find((rows(ctx, agent, s.query.text)), id) == nil then return end
	if id ~= TAB and M.blocker(agent) ~= nil then return end
	states[ui] = nil
	run("move-go", agent.pane .. ":" .. (if id == TAB then "" else id))
end

-- `move-open=<pane>`: the menu's row. True when the act was the list's.
function M.act(ui: any, list: C.List?, act: string, value: string?): boolean
	if act ~= "move-open" then return false end
	local agent = in_pane(list, tonumber(value))
	if agent ~= nil then states[ui] = { pane = agent.pane, session = agent.omp_session, query = { text = "", cursor = 0 } } end
	return true
end

-- Keys while the list is up: the search, ↑ ↓, ⏎ and esc. True when used.
-- `drawn`: the pane whose list the last draw showed.
function M.key(ctx: any, key: any, drawn: number?, run: Run): boolean
	local ui = ctx.ui_root or ctx.ui
	local s = states[ui]
	if s == nil or drawn ~= s.pane or type(key) ~= "table" then return false end
	if key.name == "escape" then
		states[ui] = nil
		return true
	end
	local agent = agent_of(ctx.list, s)
	if agent == nil then return false end
	local plain = not key.alt and not key.ctrl and not key.meta
	if plain and (key.name == "up" or key.name == "down") then
		local ids = (rows(ctx, agent, s.query.text))
		local at = table.find(ids, s.sel or "") or 1
		s.sel = ids[math.clamp(at + (if key.name == "up" then -1 else 1), 1, math.max(1, #ids))]
		return true
	elseif plain and key.name == "tab" then
		return true
	end
	local result = (TextEdit.key :: any)(s.query, key, false)
	if result == "submit" then
		take(ctx, selected(s, (rows(ctx, agent, s.query.text)), M.blocker(agent) ~= nil), run)
	elseif result == "changed" or result == "cut" then
		s.sel = nil
	end
	return true
end

-- The list's pointer events. True when used.
function M.event(ctx: any, ev: any, run: Run): boolean
	local ui = ctx.ui_root or ctx.ui
	local s = states[ui]
	if s == nil or string.find(ev.id or "", "smove", 1, true) == nil then return false end
	local item = if type(ev.item) == "table" then ev.item.id elseif type(ev.item) == "string" then ev.item else nil
	if ev.ev == "select" then
		s.sel = item
	elseif ev.ev == "activate" then
		take(ctx, item, run)
	elseif ev.ev == "action" and ev.act == "move" then
		local agent = agent_of(ctx.list, s)
		if agent ~= nil then take(ctx, selected(s, (rows(ctx, agent, s.query.text)), M.blocker(agent) ~= nil), run) end
	elseif ev.ev == "action" and ev.act == "clear" then
		s.query = { text = "", cursor = 0 }
	elseif ev.ev == "action" and (ev.act == "close" or ev.act == "esc") then
		states[ui] = nil
	end
	return true
end

return M
