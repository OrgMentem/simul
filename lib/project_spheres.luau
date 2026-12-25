--!strict
-- Use the window's matching snapshot while it is current. If the policy moves
-- first (including after the last Mac window closes), patch the Projects view
-- from the host file. Do not republish the agent list or change Focus.
local C = require("./contracts")
local Focus = require("./focus")
local Kv = require("./kv")
local MountFs = require("./mount_fs")
local Spheres = require("./spheres")
local Repo = require("./simul").repo
local Store = require("./spheres_file")

local ProjectSpheres = {}
local EMPTY = {}

local function anchor(path: string): string?
	local _, primary = Repo(path, function(dir)
		local ok, found = pcall(MountFs.of(tern).exists, dir .. "/.git")
		return ok and found == true
	end, function(dir)
		local ok, text = pcall(MountFs.of(tern).read, dir .. "/.git", 1024)
		return if ok and type(text) == "string" then text else nil
	end)
	return primary
end

function ProjectSpheres.refresh(roster: any, view: Store.View, now: number): boolean
	local list: C.List? = roster.list
	local old = roster.project_spheres
	-- A missing, unreadable, or disabled source cannot replace a window snapshot.
	if list == nil or view.text == nil or view.text == list.focus_spheres_file then
		roster.project_spheres = nil
		return old ~= nil
	end
	local repos = roster.raw_repo_projects
	local same = old ~= nil and old.list == list and old.text == view.text and old.repos == repos
	if same and now < old.next_at then return false end
	local home = list.focus_home or Store.home(tern.getenv)
	local reg = if same then old.reg else Spheres.read(view.text, home)
	local locals = if same then old.locals else {}
	if not same then
		for _, agent in list.agents do if agent.sphere_local then locals[agent.pane] = true end end
	end
	local snapshot = Focus.memberships(list.agents, nil, locals, { text = view.text, reg = reg }, home)
	Focus.folder_memberships(snapshot, list.places or EMPTY, list.background or EMPTY, anchor, repos)
	if same and Kv.equal(old.agents, snapshot.spheres) and Kv.equal(old.folders, snapshot.folder_spheres) then
		old.next_at = now + Store.CACHE_MS
		return false
	end
	roster.project_spheres = { list = list, text = view.text, repos = repos, next_at = now + Store.CACHE_MS,
		reg = reg, locals = locals, agents = snapshot.spheres, folders = snapshot.folder_spheres }
	return true
end

return ProjectSpheres
