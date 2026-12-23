--!strict
-- The logo each project gets from its sphere (`logo` in the spheres file).
-- It shows for the kind "sphere", and for "auto" where the project's folder
-- has no logo (Mark.kind, lib/auto_logos.luau).
local C = require("./contracts")
local Model = require("./model")
local NewAgent = require("./new_agent")
local Projects = require("./v_projects")
local Spheres = require("./spheres")

local Logos = {}

export type State = {
	list: C.List?,
	reg: Spheres.SpheresFile,
	folders: any,
	view: C.ProjectSpheres?,
	repos: { C.LayerRepo }?,
	home: string,
	paths: { [string]: string }, -- absolute image path by sphere name
	held: { [string]: boolean }, -- the names that projects have
	projects: { [string]: C.SphereMark }, -- by project name
}

local function basename(path: string): string
	return string.match(path, "([^/]+)/*$") or path
end

-- What the spheres give now, or nil while no sphere has a logo. `old` comes
-- back when nothing it was made from changed. `repos`: every chosen
-- repository under its final name, also those a Focus hides.
function Logos.read(old: State?, ctx: C.ViewCtx, repos: { C.LayerRepo }?, home: string): State?
	local reg = Projects.spheres_file(ctx)
	local list, folders, view = ctx.raw_list or ctx.list, ctx.focus_folders, ctx.project_spheres
	if old ~= nil and old.list == list and old.reg == reg and old.folders == folders and old.view == view
		and old.repos == repos and old.home == home then return old end
	local paths: { [string]: string } = {}
	for _, sphere in reg.spheres do
		if sphere.logo ~= nil then paths[sphere.name] = Spheres.norm(sphere.logo, home) :: string end
	end
	if next(paths) == nil then return nil end
	local held: { [string]: boolean } = {}
	local projects: { [string]: C.SphereMark } = {}
	local function give(name: string, sphere: string?)
		local path = if sphere ~= nil then paths[sphere] else nil
		if path ~= nil then projects[name] = { sphere = sphere :: string, path = path } end
	end
	if list ~= nil then
		local whole = { list = list, focus_spheres_file = ctx.focus_spheres_file, focus_folders = folders, project_spheres = view }
		for _, project in Model.projects(list, ctx.now, repos) do
			if project.name ~= "" then
				held[project.name] = true
				give(project.name, Projects.sphere_for(whole, project))
			end
		end
		-- New agent lists a sphere's own projects folder by its last name.
		for _, root in NewAgent.sphere_folders(ctx) do
			local name = basename(root.cwd)
			if not held[name] and projects[name] == nil then give(name, root.sphere) end
		end
	end
	return { list = list, reg = reg, folders = folders, view = view, repos = repos, home = home,
		paths = paths, held = held, projects = projects }
end

-- The mark of a closed session's folder, which no project may hold now: the
-- idle lane names its tile after the folder (lib/v_recent_closed.luau).
function Logos.closed(state: State, cwd: string): (string, C.SphereMark?)
	local name = basename(cwd)
	if state.held[name] then return name, nil end
	local folders = state.folders or (if state.list ~= nil then state.list.folder_spheres else nil)
	local names = (if state.view ~= nil then state.view.folders[cwd] else nil) or (if folders ~= nil then folders[cwd] else nil)
	local sphere = if names ~= nil then names[1] else nil
	local path = if sphere ~= nil then state.paths[sphere] else nil
	return name, if path ~= nil then { sphere = sphere :: string, path = path } else nil
end

return Logos
