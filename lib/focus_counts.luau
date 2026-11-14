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
	domains: { Row }, no_domain: Row,
}

local function row(name: string, view: { string }?): Row
	return { name = name, in_view = view == nil or (name ~= "" and table.find(view, name) ~= nil),
		agents = 0, need = 0, hidden = 0, hidden_need = 0, once_need = 0, projects = {} }
end

-- Search.refresh calls this only with an enabled, resolved roster view.
function Counts.build(roster: any, now: number): State
	local list, focus, cache = roster.list, roster.focus_view, roster.focus_folders
	local view = focus.domains
	local out: State = { hidden = 0, need = 0, hidden_agents = {}, needs_agents = {}, domains = {}, no_domain = row("", view) }
	for _, domain in cache.reg.domains do table.insert(out.domains, row(domain.name, view)) end
	for _, agent in list.agents do
		local hidden = not C.in_view(agent.domains, view)
		local need = (agent.own_lane or agent.lane) == "needs"
		local first: Row? = nil
		local matched = false
		for _, domain in out.domains do
			if table.find(agent.domains or {}, domain.name) == nil then continue end
			matched = true
			domain.agents += 1
			if need then domain.need += 1 end
			if hidden then
				domain.hidden += 1
				if need then domain.hidden_need += 1 end
				if first == nil and not domain.in_view then first = domain end
			end
		end
		if not matched then
			out.no_domain.agents += 1
			if need then out.no_domain.need += 1 end
			if hidden then
				out.no_domain.hidden += 1
				if need then out.no_domain.hidden_need += 1 end
			end
		end
		if hidden then
			out.hidden += 1
			table.insert(out.hidden_agents, agent)
			if need then
				out.need += 1
				table.insert(out.needs_agents, agent)
				local once = first or out.no_domain
				once.once_need += 1
			end
		end
	end
	for _, project in Model.projects(list, now) do
		local names: { [string]: boolean } = {}
		for _, agent in project.agents do
			for _, name in agent.domains or {} do names[name] = true end
		end
		-- As in the projects view, remote live agents must not inherit local
		-- folder membership. Only an agentless place uses its folder.
		if #project.agents == 0 and project.cwd ~= nil then
			for _, name in cache.folders[project.cwd] or {} do names[name] = true end
		end
		local tile = { name = project.name, color = project.color }
		local matched = false
		for _, domain in out.domains do
			if names[domain.name] then table.insert(domain.projects, tile); matched = true end
		end
		if not matched then table.insert(out.no_domain.projects, tile) end
	end
	return out
end

return Counts
