--!strict
-- Discovery applies to the whole repository feed. Folder overrides in
-- editors.simul apply while Discovery is on. A sphere's `discover` decides
-- what its folders give: "none" vetoes every automatic card shown there
-- (a session-found repository too), and a "folders" row (`f`) never expires.

local C = require("./contracts")
local Spheres = require("./spheres")
local Choices = require("./sphere_choices")
local RP = { read = Choices.read, sphere_of = Choices.sphere_of }

-- The selected repositories and the next second when an automatic card
-- expires. Folder overrides and folder rows do not expire. `reg` (with
-- `home`) applies each sphere's "none".
function RP.chosen(repos: { C.LayerRepo }, choices: Choices.Choices, now: number, value: string?, reg: Spheres.SpheresFile?, home: string?): ({ C.LayerRepo }, number?)
	local span = tonumber(C.read_choice("discovery", value))
	local out: { C.LayerRepo } = {}
	if span == nil then return out, nil end
	span *= 86400
	local next_expiry: number? = nil
	for _, repo in repos do
		if choices.out[repo.c] then continue end
		if reg ~= nil and home ~= nil then
			local sphere = RP.sphere_of(reg, repo.c, home)
			if sphere ~= nil and sphere.discover == "none" then continue end
		end
		if repo.f or choices.inc[repo.c] or (repo.included_by ~= nil and choices.inc[repo.included_by]) then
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
