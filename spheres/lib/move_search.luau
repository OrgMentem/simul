--!nonstrict
local Spheres = require("./spheres")
local canon = Spheres.place_key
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
	for _, hit in result.found do found[canon(hit.file)] = true end
	local from = canon(record.from)
	for _, hit in previous.found do
		local file = canon(hit.file)
		local path = if Spheres.under(file, from) then record.to .. string.sub(file, #from + 1) else hit.file
		local key = canon(path)
		if found[key] then continue end
		local best, complete = 0, false
		for _, row in searched.coverage or {} do
			local root = canon(row.root)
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

-- Whether two checks say the same: the time a search took is no news.
function Search.same(a, b)
	if a == nil or b == nil then return a == b end
	local function said(check)
		local out = Kv.shallow(check)
		if type(out.searched) == "table" then
			out.searched = Kv.shallow(out.searched)
			out.searched.ms = nil
		end
		return out
	end
	return Kv.equal(said(a), said(b))
end

return Search
