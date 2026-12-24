--!strict
-- A small pure-Luau JSON decoder for tests, which run under the plain `luau`
-- CLI without `tern.json`. It follows `tern.json.decode` where the transcript
-- code can tell: object members that are null are dropped, null array items
-- are `json.null`, arrays are plain tables with keys 1..n. Malformed text,
-- including trailing text, raises an error, so a test can `pcall` it the way
-- the host does.

local json = {}

-- What a null array item decodes to.
json.null = table.freeze({})

local ESCAPES: { [string]: string } = {
	['"'] = '"',
	["\\"] = "\\",
	["/"] = "/",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
}

-- `text` as a JSON string literal, for tests that build lines.
function json.quote(text: string): string
	local escaped = string.gsub(text, '[%c"\\]', function(char: string): string
		if char == '"' then
			return '\\"'
		elseif char == "\\" then
			return "\\\\"
		elseif char == "\n" then
			return "\\n"
		end
		return string.format("\\u%04x", string.byte(char))
	end)
	return '"' .. escaped .. '"'
end

function json.decode(text: string): any
	local pos = 1

	local function fail(message: string): never
		error(string.format("json: %s at byte %d", message, pos), 0)
	end

	local function skip()
		pos = string.find(text, "[^ \t\r\n]", pos) or (#text + 1)
	end

	local function peek(): string
		return string.sub(text, pos, pos)
	end

	local function read_string(): string
		pos += 1
		local parts: { string } = {}
		while true do
			local stop = string.find(text, '["\\]', pos)
			if stop == nil then
				fail("unterminated string")
			end
			table.insert(parts, string.sub(text, pos, (stop :: number) - 1))
			if string.sub(text, stop :: number, stop :: number) == '"' then
				pos = (stop :: number) + 1
				return table.concat(parts)
			end
			local escape = string.sub(text, (stop :: number) + 1, (stop :: number) + 1)
			if escape == "u" then
				local hex = string.match(text, "^%x%x%x%x", (stop :: number) + 2)
				if hex == nil then
					fail("bad \\u escape")
				end
				local code = tonumber(hex, 16) :: number
				pos = (stop :: number) + 6
				if code >= 0xD800 and code <= 0xDBFF then
					local low = string.match(text, "^\\u(%x%x%x%x)", pos)
					if low == nil then
						fail("lone surrogate")
					end
					code = 0x10000 + (code - 0xD800) * 0x400 + (tonumber(low, 16) :: number) - 0xDC00
					pos += 6
				end
				table.insert(parts, utf8.char(code))
			else
				local char = ESCAPES[escape]
				if char == nil then
					fail("bad escape")
				end
				table.insert(parts, char)
				pos = (stop :: number) + 2
			end
		end
	end

	local read_value: () -> any

	local function read_object(): any
		pos += 1
		local out: { [string]: any } = {}
		skip()
		if peek() == "}" then
			pos += 1
			return out
		end
		while true do
			skip()
			if peek() ~= '"' then
				fail("expected a key")
			end
			local key = read_string()
			skip()
			if peek() ~= ":" then
				fail("expected a colon")
			end
			pos += 1
			skip()
			local value = read_value()
			if value ~= json.null then
				out[key] = value
			end
			skip()
			local next_char = peek()
			pos += 1
			if next_char == "}" then
				return out
			elseif next_char ~= "," then
				fail("expected a comma or a brace")
			end
		end
	end

	local function read_array(): any
		pos += 1
		local out: { any } = {}
		skip()
		if peek() == "]" then
			pos += 1
			return out
		end
		while true do
			skip()
			table.insert(out, read_value())
			skip()
			local next_char = peek()
			pos += 1
			if next_char == "]" then
				return out
			elseif next_char ~= "," then
				fail("expected a comma or a bracket")
			end
		end
	end

	read_value = function(): any
		skip()
		local char = peek()
		if char == "{" then
			return read_object()
		elseif char == "[" then
			return read_array()
		elseif char == '"' then
			return read_string()
		elseif string.sub(text, pos, pos + 3) == "true" then
			pos += 4
			return true
		elseif string.sub(text, pos, pos + 4) == "false" then
			pos += 5
			return false
		elseif string.sub(text, pos, pos + 3) == "null" then
			pos += 4
			return json.null
		end
		local number = string.match(text, "^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
		if number == nil or number == "" then
			fail("unexpected character")
		end
		local value = tonumber(number)
		if value == nil then
			fail("bad number")
		end
		pos += #(number :: string)
		return value
	end

	local result = read_value()
	skip()
	if pos <= #text then
		fail("trailing text")
	end
	return result
end

-- As `tern.json.encode`: compact, object keys sorted, an empty table `{}`
-- (this helper has no array tag).
function json.encode(value: any): string
	local kind = type(value)
	if kind == "string" then return json.quote(value) end
	if value == json.null then return "null" end
	if kind ~= "table" then return tostring(value) end
	local out: { string } = {}
	if #value > 0 then
		for _, item in ipairs(value) do table.insert(out, json.encode(item)) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	local keys: { string } = {}
	for key in pairs(value) do table.insert(keys, key) end
	table.sort(keys)
	for _, key in ipairs(keys) do table.insert(out, json.quote(key) .. ":" .. json.encode(value[key])) end
	return "{" .. table.concat(out, ",") .. "}"
end

return json
