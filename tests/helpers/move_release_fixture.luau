-- Encode the host state at a release boundary as data. Table links preserve
-- a saved project's identity across its native journal, pane and test handles.
local Fixture = {}

function Fixture.encode(root)
	local ids, rows = {}, {}
	local function value(v)
		local kind = type(v)
		if kind == "string" then return string.format("%q", v) end
		if kind == "nil" or kind == "boolean" or kind == "number" then return tostring(v) end
		assert(kind == "table", "Cannot save release fixture value: " .. kind)
		local id = ids[v]
		if not id then
			id = #rows + 1
			ids[v], rows[id] = id, ""
			local keys, fields = {}, {}
			for key in v do table.insert(keys, key) end
			table.sort(keys, function(a, b)
				return if type(a) == type(b) then a < b else type(a) < type(b)
			end)
			for _, key in keys do table.insert(fields, "[" .. value(key) .. "]=" .. value(v[key])) end
			rows[id] = "{" .. table.concat(fields, ",") .. "}"
		end
		return "{" .. id .. "}"
	end
	value(root)
	return "{" .. table.concat(rows, ",") .. "}"
end

function Fixture.decode(rows)
	local restored = {}
	for id in rows do restored[id] = {} end
	for id, row in rows do
		for key, v in row do restored[id][key] = if type(v) == "table" then assert(restored[v[1]]) else v end
	end
	return assert(restored[1], "Empty folder move release fixture")
end

return Fixture
