--!strict
-- Repositories as projects (0.197.0; user, 2026-11-21: the Repos chip
-- "doesnt match the pivot/rotate of the other layers ... i think the real fix
-- is to add them as projects", then design C of the area-repos prototype:
-- "A with exclusions"). Settings › Projects (Areas) decides: an area's switch "Its
-- repositories are projects" takes the git repositories under its folders
-- that were active in the last 30 days (an omp session or a commit); each
-- repository's own switch, under the area's folded list, leaves one out or
-- takes an older one in. A chosen repository with no project card yet is a
-- project with no agent: a card in cards by project, a line in each layer's
-- card in cards by layer.
--
-- The choices are Simul's own keys in the areas file (`editors.simul`,
-- lib/areas.luau `set_editor`): `repos:<area>` true for an area that is on,
-- `repo-in:<folder>` / `repo-out:<folder>` true for a repository whose choice
-- differs from its area's default. The repositories come from the host's
-- layers poll (tools/layers.sh, C.LayerRepo).
--
-- Pure: callers pass the areas file's tree or areas, the repositories and
-- the time.

local C = require("./contracts")
local Areas = require("./areas")
local J = require("./ojson")

local RP = {}

-- An omp session or a commit within this long makes a repository active.
RP.ACTIVE_S = 30 * 86400

export type Choices = {
	areas: { [string]: boolean }, -- areas whose repositories are projects
	inc: { [string]: boolean }, -- folders taken in although not active
	out: { [string]: boolean }, -- folders left out although active
}

local AREA, IN, OUT = "repos:", "repo-in:", "repo-out:"

-- The choices in an areas file's tree (absent or malformed: none).
function RP.read(tree: any): Choices
	local out: Choices = { areas = {}, inc = {}, out = {} }
	local mine = J.get(J.get(tree, "editors"), Areas.EDITOR)
	if not J.is_obj(mine) then return out end
	for _, key in (mine :: any).keys do
		if J.get(mine, key) ~= true then continue end
		if string.sub(key, 1, #AREA) == AREA then
			out.areas[string.sub(key, #AREA + 1)] = true
		elseif string.sub(key, 1, #IN) == IN then
			out.inc[string.sub(key, #IN + 1)] = true
		elseif string.sub(key, 1, #OUT) == OUT then
			out.out[string.sub(key, #OUT + 1)] = true
		end
	end
	return out
end

-- A switch left behind by an external edit must not keep discovery running.
function RP.any(choices: Choices, areas: { Areas.Area }): boolean
	for _, area in areas do
		if not area.no_projects_folder and area.paths[1] ~= nil and choices.areas[area.name] then return true end
	end
	return false
end

-- An omp session or a commit within RP.ACTIVE_S of `now`.
function RP.active(repo: C.LayerRepo, now: number): boolean
	if repo.t > 0 and repo.t >= now - RP.ACTIVE_S then return true end
	local day = repo.l
	return day ~= nil and day >= (os.date("!%Y-%m-%d", now - RP.ACTIVE_S) :: string)
end

-- Whether a repository of an area that is on is a project.
function RP.included(choices: Choices, repo: C.LayerRepo, now: number): boolean
	if choices.out[repo.c] then return false end
	if choices.inc[repo.c] then return true end
	return RP.active(repo, now)
end

-- The repositories under any of the area's folders, by folder. An area with
-- no projects folder (`projects_folder: false`) has none: the host reads only
-- the folders of areas with one (host.luau `layer_roots`), as the new-project
-- step does.
function RP.of_area(area: Areas.Area, repos: { C.LayerRepo }, home: string): { C.LayerRepo }
	if area.no_projects_folder then return {} end
	local bases: { string } = {}
	for _, p in area.paths do
		local b = Areas.norm(p, home)
		if b ~= nil and b ~= "/" then table.insert(bases, b) end
	end
	local out: { C.LayerRepo } = {}
	for _, repo in repos do
		for _, b in bases do
			if Areas.under(repo.c, b) and repo.c ~= b then
				table.insert(out, repo)
				break
			end
		end
	end
	table.sort(out, function(a: C.LayerRepo, b: C.LayerRepo): boolean return a.c < b.c end)
	return out
end

-- The chosen repositories, in the areas' order, each once.
function RP.chosen(areas: { Areas.Area }, repos: { C.LayerRepo }, choices: Choices, home: string, now: number): { C.LayerRepo }
	local out: { C.LayerRepo } = {}
	local seen: { [string]: boolean } = {}
	for _, area in areas do
		if not choices.areas[area.name] then continue end
		for _, repo in RP.of_area(area, repos, home) do
			if not seen[repo.c] and RP.included(choices, repo, now) then
				seen[repo.c] = true
				table.insert(out, repo)
			end
		end
	end
	return out
end

-- Writers: changes to the areas file's tree, for lib/areas_file.luau's
-- write. A key set, or removed only when it is there, so a removal never
-- adds an empty `editors.simul`.
local function set(tree: any, key: string, value: boolean?)
	if value == nil and Areas.editor_value(tree, key) == nil then return end
	Areas.set_editor(tree, key, value)
end

-- An area's switch.
function RP.set_area(tree: any, name: string, on: boolean)
	set(tree, AREA .. name, if on then true else nil)
end

-- A repository's switch: `included` is the new state, `default` what its
-- area's rule gives it; the same as the rule keeps no key.
function RP.set_repo(tree: any, folder: string, included: boolean, default: boolean)
	set(tree, IN .. folder, if included and not default then true else nil)
	set(tree, OUT .. folder, if not included and default then true else nil)
end

-- An area renamed or removed: its switch follows the name, or goes. An area
-- without a switch changes nothing (no empty `editors.simul`).
function RP.rename_area(tree: any, old: string, new: string?)
	if Areas.editor_value(tree, AREA .. old) ~= true then return end
	set(tree, AREA .. old, nil)
	if new ~= nil then set(tree, AREA .. new, true) end
end

return RP
