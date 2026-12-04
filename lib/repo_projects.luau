--!strict
-- Discovery applies to the whole repository feed, not just to repositories
-- in spheres. The old per-sphere switches no longer affect it. Folder
-- overrides in editors.simul still apply while Discovery is on.

local C = require("./contracts")
local Spheres = require("./spheres")
local J = require("./ojson")

local RP = {}

export type Choices = {
	inc: { [string]: boolean }, -- folders taken in although not active
	out: { [string]: boolean }, -- folders left out although active
}

local IN, OUT = "repo-in:", "repo-out:"

-- The choices in a spheres file's tree (absent or malformed: none).
function RP.read(tree: any, home: string, macos: boolean?): Choices
	local out: Choices = { inc = {}, out = {} }
	local mine = J.get(J.get(tree, "editors"), Spheres.EDITOR)
	if not J.is_obj(mine) then return out end
	for _, key in (mine :: any).keys do
		if J.get(mine, key) ~= true then continue end
		local target, offset
		if string.sub(key, 1, #IN) == IN then
			target, offset = out.inc, #IN + 1
		elseif string.sub(key, 1, #OUT) == OUT then
			target, offset = out.out, #OUT + 1
		end
		if target ~= nil and offset ~= nil then
			local folder = Spheres.norm(string.sub(key, offset), home)
			if folder ~= nil then
				if macos then
					local top = string.match(folder, "^/([^/]+)")
					if top == "tmp" or top == "var" or top == "etc" then folder = "/private" .. folder end
				end
				target[folder] = true
			end
		end
	end
	return out
end

-- An enabled switch in the current spheres file grants the upgrade its
-- original 30 day window. A stale key for a removed sphere grants nothing.
function RP.default(reg: Spheres.SpheresFile, pending: { [string]: boolean }?): string
	for _, sphere in reg.spheres do
		if (pending == nil or not pending[sphere.name]) and Spheres.projects_folder(sphere, reg.home) ~= nil
			and Spheres.editor_value(reg.tree, "repos:" .. sphere.name) == true then
			return "30"
		end
	end
	return "off"
end

-- The selected repositories and the next second when an automatic card
-- expires. Folder overrides do not expire.
function RP.chosen(repos: { C.LayerRepo }, choices: Choices, now: number, value: string?): ({ C.LayerRepo }, number?)
	local span = tonumber(C.read_choice("discovery", value))
	local out: { C.LayerRepo } = {}
	if span == nil then return out, nil end
	span *= 86400
	local next_expiry: number? = nil
	for _, repo in repos do
		if choices.out[repo.c] then continue end
		if choices.inc[repo.c] or (repo.included_by ~= nil and choices.inc[repo.included_by]) then
			table.insert(out, repo)
		else
			local at = math.max(repo.t, repo.session_at or 0)
			local expiry = at + span + 1
			if at > 0 and now < expiry then
				table.insert(out, repo)
				if next_expiry == nil or expiry < next_expiry then next_expiry = expiry end
			end
		end
	end
	return out, next_expiry
end


return RP
