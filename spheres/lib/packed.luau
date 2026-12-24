--!strict
-- Big kv values kept as one compact JSON string. Tern keeps a
-- plugin's kv as one map that it clones, parses and pretty-prints whole at each
-- write and reread, on a window's UI thread too: a string costs a copy there, a
-- deep table thousands of nodes. A table that an older release wrote still reads.
local Kv = require("./kv")

local Packed = {}

-- What `kv.set` takes. The encoder sorts object keys: equal values give equal
-- strings.
function Packed.pack(api: any, value: any): string
	return api.json.encode(value)
end

-- The table of a stored value, and why it has none: nil for an absent one.
local function decode(api: any, raw: any): (any, string?)
	if raw == nil or type(raw) == "table" then return raw, nil end
	if type(raw) ~= "string" then return nil, "it is a " .. type(raw) end
	local ok, value = pcall(api.json.decode, raw)
	if not ok then return nil, tostring(value) end
	if type(value) ~= "table" then return nil, "it holds no table" end
	return value, nil
end

-- The kv read of a writer: a lost write of this VM goes back first
-- (lib/kv.luau `fresh`), so the next write builds on it. Raises when kv
-- cannot be read.
function Packed.raw(api: any, key: string): any
	local ok, value = Kv.fresh(api, key)
	if not ok then error(value, 0) end
	return value
end

-- A writer's read: the table of `key`, or nil when the key is absent. A value
-- that is no table and does not decode holds nothing to keep: nil, and why.
-- Raises only when kv.get does, which is no absent key: write nothing then.
-- The caller owns the table.
function Packed.read(api: any, key: string): (any, string?)
	return decode(api, Packed.raw(api, key))
end

local seen: { [string]: { text: string, value: any } } = {}

-- A reader's loop: as `read`, but the same string gives the same table without
-- a decode. The callers share it, so none may change it.
function Packed.cached(api: any, key: string): any
	local raw = api.kv.get(key)
	if type(raw) ~= "string" then
		seen[key] = nil
		return (decode(api, raw))
	end
	local last = seen[key]
	if last ~= nil and last.text == raw then return last.value end
	local value = decode(api, raw)
	seen[key] = { text = raw, value = value }
	return value
end

return Packed
