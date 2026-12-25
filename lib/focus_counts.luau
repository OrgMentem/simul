--!strict
-- Panel data only. Count the roster's raw (possibly merged) agent list,
-- independently of search and engagement. No file reads, writes or UI nodes.
local C = require("./contracts")
local Model = require("./model")
local Links = require("./links")
local Counts = {}

export type Row = {
	name: string, in_view: boolean, agents: number, need: number,
	hidden: number, hidden_need: number, once_need: number,
	projects: { { name: string, color: number } },
}
export type State = {
	hidden: number, need: number, hidden_agents: { C.Agent }, needs_agents: { C.Agent },
	spheres: { Row }, other: Row,
}

local function row(name: string, view: { string }?): Row
	return { name = name, in_view = view == nil or name == "" or table.find(view, name) ~= nil,
		agents = 0, need = 0, hidden = 0, hidden_need = 0, once_need = 0, projects = {} }
end

-- Search.refresh calls this only with an enabled, resolved roster view.
function Counts.build(roster: any, now: number, repos: { C.LayerRepo }?): State
	local list, focus, cache = roster.list, roster.focus_view, roster.focus_folders
	local view = focus.spheres
	local out: State = { hidden = 0, need = 0, hidden_agents = {}, needs_agents = {}, spheres = {}, other = row("", view) }
	local by: { [string]: Row } = {}
	for _, sphere in cache.reg.spheres do
		local entry = row(sphere.name, view)
		by[sphere.name] = entry
		table.insert(out.spheres, entry)
	end
	-- The view splits a crew: each side counts it once, by a member of that
	-- side that itself needs you, in that member's display sphere. In view it
	-- also splits at a lead it leaves out, as the lanes do.
	local shown: { [number]: boolean } = {}
	for _, agent in list.agents do
		if C.in_view(agent.spheres, view) then shown[agent.pane] = true end
	end
	local roots = C.crew_roots(Links.parents(list.agents), shown)
	local shown_crews: { [number]: boolean }, hidden_crews: { [number]: boolean } = {}, {}
	for _, agent in list.agents do
		local hidden = not C.in_view(agent.spheres, view)
		local need = (agent.own_lane or agent.lane) == "needs"
		local crew = if hidden then agent.crew else roots[agent.pane]
		if need and crew ~= nil then
			local crews = if hidden then hidden_crews else shown_crews
			need = not crews[crew]
			crews[crew] = true
		end
		local name = if agent.spheres ~= nil then agent.spheres[1] else nil
		local entry = (if name ~= nil then by[name] else nil) or out.other
		entry.agents += 1
		if need then entry.need += 1 end
		if hidden then
			entry.hidden += 1
			if need then entry.hidden_need += 1 end
		end
		if hidden then
			out.hidden += 1
			table.insert(out.hidden_agents, agent)
			if need then
				out.need += 1
				table.insert(out.needs_agents, agent)
				entry.once_need += 1
			end
		end
	end
	-- The rows of closed windows the lanes show (`all_windows`): those the
	-- view leaves out are hidden too (lib/focus_view.luau V.list).
	if roster.settings ~= nil and roster.settings.all_windows then
		for _, closed in list.background or {} do
			local spheres = (list.folder_spheres or {})[closed.cwd]
			local hidden = not C.in_view(spheres, view)
			local name = if spheres ~= nil then spheres[1] else nil
			local entry = (if name ~= nil then by[name] else nil) or out.other
			entry.agents += 1
			if closed.needs then entry.need += 1 end
			if not hidden then continue end
			entry.hidden += 1
			out.hidden += 1
			if closed.needs then
				entry.hidden_need += 1
				entry.once_need += 1
				out.need += 1
			end
		end
	end
	for _, project in Model.projects(list, now, repos) do
		local name = Model.project_sphere(project, cache.folders)
		local entry = (if name ~= nil then by[name] else nil) or out.other
		table.insert(entry.projects, { name = project.name, color = project.color })
	end
	return out
end

return Counts
