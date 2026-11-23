--!strict
-- Panel data only. Count the roster's raw (possibly merged) agent list,
-- independently of search and engagement. No file reads, writes or UI nodes.
local C = require("./contracts")
local Model = require("./model")
local Counts = {}

export type Row = {
	name: string, in_view: boolean, agents: number, need: number,
	hidden: number, hidden_need: number, once_need: number,
	projects: { { name: string, color: number } },
}
export type State = {
	hidden: number, need: number, hidden_agents: { C.Agent }, needs_agents: { C.Agent },
	areas: { Row }, no_area: Row,
}

local function row(name: string, view: { string }?): Row
	return { name = name, in_view = view == nil or name == "" or table.find(view, name) ~= nil,
		agents = 0, need = 0, hidden = 0, hidden_need = 0, once_need = 0, projects = {} }
end

-- Search.refresh calls this only with an enabled, resolved roster view.
function Counts.build(roster: any, now: number, repos: { C.LayerRepo }?): State
	local list, focus, cache = roster.list, roster.focus_view, roster.focus_folders
	local view = focus.areas
	local out: State = { hidden = 0, need = 0, hidden_agents = {}, needs_agents = {}, areas = {}, no_area = row("", view) }
	for _, area in cache.reg.areas do table.insert(out.areas, row(area.name, view)) end
	for _, agent in list.agents do
		local hidden = not C.in_view(agent.areas, view)
		-- A card that needs you (Contracts.lane_counts): a crew once, by its lead's areas.
		local need = agent.lane == "needs" and not agent.hidden_in_crew
		local first: Row? = nil
		local matched = false
		for _, area in out.areas do
			if table.find(agent.areas or {}, area.name) == nil then continue end
			matched = true
			area.agents += 1
			if need then area.need += 1 end
			if hidden then
				area.hidden += 1
				if need then area.hidden_need += 1 end
				if first == nil and not area.in_view then first = area end
			end
		end
		if not matched then
			out.no_area.agents += 1
			if need then out.no_area.need += 1 end
			if hidden then
				out.no_area.hidden += 1
				if need then out.no_area.hidden_need += 1 end
			end
		end
		if hidden then
			out.hidden += 1
			table.insert(out.hidden_agents, agent)
			if need then
				out.need += 1
				table.insert(out.needs_agents, agent)
				local once = first or out.no_area
				once.once_need += 1
			end
		end
	end
	for _, project in Model.projects(list, now, repos) do
		local names: { [string]: boolean } = {}
		for _, agent in project.agents do
			for _, name in agent.areas or {} do names[name] = true end
		end
		-- As in the projects view, remote live agents must not inherit local
		-- folder membership. Only a project with no agents uses its folder.
		if #project.agents == 0 and project.cwd ~= nil then
			for _, name in cache.folders[project.cwd] or {} do names[name] = true end
		end
		local tile = { name = project.name, color = project.color }
		local matched = false
		for _, area in out.areas do
			if names[area.name] then table.insert(area.projects, tile); matched = true end
		end
		if not matched then table.insert(out.no_area.projects, tile) end
	end
	return out
end

return Counts
