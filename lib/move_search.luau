--!nonstrict
local Spheres = require("./spheres")
local Probe = require("./probe")
local Kv = require("./kv")
local Search = {}

-- A bounded check may confirm new hits without finishing every root. Carry
-- old hits only where the new check cannot prove that they are gone.
function Search.merge(record, check)
	local searched = check.searched
	if not searched or searched.complete then return check end
	local previous = record.check or record.plan
	if not previous or not previous.found or #previous.found == 0 then return check end
	local result, found = Kv.shallow(check), {}
	result.found = if check.found then Kv.shallow(check.found) else {}
	for _, hit in result.found do found[Probe.canon(hit.file)] = true end
	local from = Probe.canon(record.from)
	for _, hit in previous.found do
		local file = Probe.canon(hit.file)
		local path = if Spheres.under(file, from) then record.to .. string.sub(file, #from + 1) else hit.file
		local key = Probe.canon(path)
		if found[key] then continue end
		local best, complete = 0, false
		for _, row in searched.coverage or {} do
			local root = Probe.canon(row.root)
			if #root > best and Spheres.under(key, root) then best, complete = #root, row.complete end
		end
		if not complete then
			table.insert(result.found, { file = path, lines = hit.lines })
			found[key] = true
		end
	end
	table.sort(result.found, function(a, b) return a.file < b.file end)
	return result
end

return Search
