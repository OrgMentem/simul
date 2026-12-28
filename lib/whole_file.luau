--!strict
-- A JSON object or list kept in a file, written whole or not at all. Tern's
-- `fs.write` replaces a file in place and there is no `fs.rename`, so a write
-- that stops half way (a full disk) leaves a broken file. The new text goes to
-- a spare file first: at every step one of the two holds a whole value, the old
-- one or the new one. A shorter part of a JSON object never decodes.
local Whole = {}

local function spare(path: string): string
	return path .. ".new"
end

-- "absent", "whole" with its value, or "broken" with its text. Raises when the
-- file is there and cannot be read.
local function look(api: any, path: string, max_bytes: number): (string, any)
	if not api.fs.exists(path) then return "absent", nil end
	local text = api.fs.read(path, max_bytes)
	local ok, value = pcall(api.json.decode, text)
	if ok and type(value) == "table" then return "whole", value end
	return "broken", text
end

-- The stored value, nil when there is none. The second result: a file is there
-- that holds no value; its text is then copied to `<path>.broken`, so the next
-- write does not destroy it. Raises when a file cannot be read or set aside:
-- nothing is known then, and nothing may be written.
function Whole.read(api: any, path: string, max_bytes: number): (any, boolean)
	local state, found = look(api, path, max_bytes)
	if state == "whole" then return found, false end
	-- With no file, a spare is left over (a removal, or a first write that
	-- stopped): nothing is stored, and the next write or removal clears it.
	if state == "absent" then return nil, false end
	local spare_state, other = look(api, spare(path), max_bytes)
	if spare_state == "whole" then return other, false end
	api.fs.write(path .. ".broken", found)
	return nil, true
end

-- Writes `text` (a JSON object or list). Raises when a write does; the value
-- stored before, or `text`, then still reads.
function Whole.write(api: any, path: string, text: string, max_bytes: number)
	-- When `path` is broken, the spare may hold the only whole value: write
	-- `path` itself and leave the spare until that worked.
	assert(#text <= max_bytes, "stored file exceeds read limit")
	local state = look(api, path, max_bytes)
	if state ~= "broken" then api.fs.write(spare(path), text) end
	api.fs.write(path, text)
	if api.fs.exists(spare(path)) then pcall(api.fs.remove, spare(path)) end
end

-- Removes the value: the spare first, so it cannot come back on its own.
function Whole.remove(api: any, path: string)
	if api.fs.exists(spare(path)) then api.fs.remove(spare(path)) end
	if api.fs.exists(path) then api.fs.remove(path) end
end

return Whole
