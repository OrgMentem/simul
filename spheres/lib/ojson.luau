--!strict
-- JSON that keeps what another program wrote: the order of an object's keys,
-- null members, empty objects as `{}` and empty arrays as `[]`, and numbers
-- as their own text. `tern.json` loses all four (its decode drops null members
-- and the key order). The spheres file keeps those values across editor writes.
--
-- Values: an object is `{ t = "o", keys = { … }, map = { [key] = value } }`,
-- an array `{ t = "a", items = { … } }`, a number `{ t = "n", raw = "1.50" }`,
-- null `J.null`; strings and booleans are Lua's own. Pure: the tests run it
-- under the plain `luau` CLI.

local J = {}

export type Obj = { t: string, keys: { string }, map: { [string]: any } }
export type Arr = { t: string, items: { any } }

J.null = table.freeze({ t = "null" })

function J.obj(): Obj
	return { t = "o", keys = {}, map = {} }
end

function J.arr(items: { any }?): Arr
	return { t = "a", items = items or {} }
end

function J.num(n: number): any
	local raw = if n == math.floor(n) and math.abs(n) < 2 ^ 53 then string.format("%d", n) else string.format("%.17g", n)
	return { t = "n", raw = raw }
end

function J.is_obj(v: any): boolean
	return type(v) == "table" and v.t == "o"
end

function J.is_arr(v: any): boolean
	return type(v) == "table" and v.t == "a"
end

function J.is_num(v: any): boolean
	return type(v) == "table" and v.t == "n"
end

-- A number value as a Lua number, or nil.
function J.number(v: any): number?
	return if J.is_num(v) then tonumber(v.raw) else nil
end

function J.get(o: any, key: string): any
	return if J.is_obj(o) then o.map[key] else nil
end

-- A child in a JSON Pointer.
function J.pointer(parent: string, key: string): string
	return parent .. "/" .. (string.gsub(string.gsub(key, "~", "~0"), "/", "~1"))
end

-- Sets `key`; a new key goes last.
function J.set(o: Obj, key: string, value: any)
	if o.map[key] == nil then
		table.insert(o.keys, key)
	end
	o.map[key] = value
end

function J.del(o: Obj, key: string)
	if o.map[key] == nil then
		return
	end
	o.map[key] = nil
	local i = table.find(o.keys, key)
	if i ~= nil then
		table.remove(o.keys, i)
	end
end

-- A deep copy (null stays the one null).
function J.copy(v: any): any
	if type(v) ~= "table" or v == J.null then
		return v
	elseif v.t == "o" then
		local out = J.obj()
		for _, k in v.keys do
			J.set(out, k, J.copy(v.map[k]))
		end
		return out
	elseif v.t == "a" then
		local items = {}
		for _, item in v.items do
			table.insert(items, J.copy(item))
		end
		return J.arr(items)
	end
	return { t = v.t, raw = v.raw }
end

-- Whether two values are the same JSON (object key order ignored).
function J.equal(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	if a.t ~= b.t then
		return false
	end
	if a == J.null or b == J.null then
		return a == b
	elseif a.t == "n" then
		return tonumber(a.raw) == tonumber(b.raw)
	elseif a.t == "a" then
		if #a.items ~= #b.items then
			return false
		end
		for i, item in a.items do
			if not J.equal(item, b.items[i]) then
				return false
			end
		end
		return true
	end
	if #a.keys ~= #b.keys then
		return false
	end
	for _, k in a.keys do
		if b.map[k] == nil or not J.equal(a.map[k], b.map[k]) then
			return false
		end
	end
	return true
end

-- Decoding ------------------------------------------------------------------------------

local function decode_error(why: string, at: number, duplicate: string?)
	error({ json = why .. " at byte " .. at, duplicate = duplicate }, 0)
end

-- `text` as a value; raises `{ json = why }` on text that is not one JSON
-- value (trailing text included).
local function parse(text: string, reject_duplicates: boolean?): any
	local i = 1
	local n = #text

	local function ws()
		local _, e = string.find(text, "^[ \t\r\n]*", i)
		i = (e :: number) + 1
	end

	local value: (pointer: string) -> any

	-- after the opening quote; `is_key`: a lone surrogate is refused, not
	-- replaced, so two keys never become one (U+FFFD and a lone surrogate)
	local function str(is_key: boolean): string
		local parts: { string } = {}
		while true do
			local s, e = string.find(text, '^[^"\\%z\1-\31]+', i)
			if s ~= nil then
				table.insert(parts, string.sub(text, s, e))
				i = (e :: number) + 1
			end
			local c = string.sub(text, i, i)
			if c == '"' then
				i += 1
				return table.concat(parts)
			elseif c == "\\" then
				local esc = string.sub(text, i + 1, i + 1)
				local escapes: { [string]: string } = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
				local simple = escapes[esc]
				if simple ~= nil then
					table.insert(parts, simple)
					i += 2
				elseif esc == "u" then
					local hex = string.match(text, "^%x%x%x%x", i + 2)
					if hex == nil then
						decode_error("a bad \\u escape", i)
					end
					local code = tonumber(hex :: string, 16) :: number
					i += 6
					if code >= 0xD800 and code <= 0xDBFF then
						local low = string.match(text, "^\\u(%x%x%x%x)", i)
						local lo = if low ~= nil then tonumber(low, 16) :: number else 0
						if lo >= 0xDC00 and lo <= 0xDFFF then
							code = 0x10000 + (code - 0xD800) * 0x400 + (lo - 0xDC00)
							i += 6
						end
					end
					-- A surrogate with no partner is not a character: U+FFFD, so the
					-- text stays valid UTF-8 (`utf8.char` would write its 3 bytes).
					if code >= 0xD800 and code <= 0xDFFF then
						if is_key then
							decode_error("a lone surrogate in a key", i - 6)
						end
						code = 0xFFFD
					end
					table.insert(parts, utf8.char(code))
				else
					decode_error("a bad escape", i)
				end
			elseif c == "" then
				decode_error("a string with no end", i)
			else
				decode_error("a control character in a string", i)
			end
		end
	end

	function value(pointer: string): any
		ws()
		local c = string.sub(text, i, i)
		if c == "{" then
			i += 1
			local o = J.obj()
			ws()
			if string.sub(text, i, i) == "}" then
				i += 1
				return o
			end
			while true do
				ws()
				if string.sub(text, i, i) ~= '"' then
					decode_error("an object key that is not a string", i)
				end
				i += 1
				local k = str(true)
				ws()
				if string.sub(text, i, i) ~= ":" then
					decode_error("no : after a key", i)
				end
				i += 1
				local child = if reject_duplicates then J.pointer(pointer, k) else ""
				if reject_duplicates and o.map[k] ~= nil then
					decode_error("a duplicate key " .. child, i, child)
				end
				J.set(o, k, value(child))
				ws()
				local d = string.sub(text, i, i)
				i += 1
				if d == "}" then
					return o
				elseif d ~= "," then
					decode_error("no , or } in an object", i - 1)
				end
			end
		elseif c == "[" then
			i += 1
			local items = {}
			ws()
			if string.sub(text, i, i) == "]" then
				i += 1
				return J.arr(items)
			end
			while true do
				table.insert(items, value(if reject_duplicates then pointer .. "/" .. #items else ""))
				ws()
				local d = string.sub(text, i, i)
				i += 1
				if d == "]" then
					return J.arr(items)
				elseif d ~= "," then
					decode_error("no , or ] in an array", i - 1)
				end
			end
		elseif c == '"' then
			i += 1
			return str(false)
		elseif string.sub(text, i, i + 3) == "true" then
			i += 4
			return true
		elseif string.sub(text, i, i + 4) == "false" then
			i += 5
			return false
		elseif string.sub(text, i, i + 3) == "null" then
			i += 4
			return J.null
		end
		local s, e = string.find(text, "^%-?%d+%.?%d*[eE]?[%+%-]?%d*", i)
		if s == nil then
			decode_error("no value", i)
		end
		local raw = string.sub(text, s :: number, e :: number)
		if not string.match(raw, "^%-?0$") and not string.match(raw, "^%-?0[%.eE]") and string.match(raw, "^%-?0") then
			decode_error("a number with a leading zero", i)
		end
		if tonumber(raw) == nil or string.match(raw, "%.$") or string.match(raw, "%.[eE]") or string.match(raw, "[eE][%+%-]?$") then
			decode_error("a bad number", i)
		end
		i = (e :: number) + 1
		return { t = "n", raw = raw }
	end

	local v = value("")
	ws()
	if i <= n then
		decode_error("text after the value", i)
	end
	return v
end

-- The value of `text`, or nil and the error. A strict read also gives a duplicate key's pointer.
function J.decode(text: string, reject_duplicates: boolean?): (any, string?, string?)
	local ok, v = pcall(parse, text, reject_duplicates)
	if ok then return v, nil, nil end
	if type(v) == "table" and v.json ~= nil then return nil, v.json, v.duplicate end
	return nil, tostring(v), nil
end

-- Encoding ------------------------------------------------------------------------------

local ESC: { [string]: string } = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

function J.quote(s: string): string
	return '"' .. string.gsub(s, '[%c"\\]', function(c: string): string
		return ESC[c] or string.format("\\u%04x", string.byte(c))
	end) .. '"'
end

local function emit(v: any, indent: string, out: { string })
	local kind = type(v)
	if kind == "string" then
		table.insert(out, J.quote(v))
	elseif kind == "boolean" then
		table.insert(out, if v then "true" else "false")
	elseif kind == "number" then
		table.insert(out, J.num(v).raw)
	elseif v == J.null or kind ~= "table" then
		table.insert(out, "null")
	elseif v.t == "n" then
		table.insert(out, v.raw)
	elseif v.t == "a" then
		if #v.items == 0 then
			table.insert(out, "[]")
			return
		end
		local inner = indent .. "  "
		table.insert(out, "[\n")
		for k, item in v.items do
			table.insert(out, inner)
			emit(item, inner, out)
			table.insert(out, if k < #v.items then ",\n" else "\n")
		end
		table.insert(out, indent .. "]")
	else
		if #v.keys == 0 then
			table.insert(out, "{}")
			return
		end
		local inner = indent .. "  "
		table.insert(out, "{\n")
		for k, key in v.keys do
			table.insert(out, inner .. J.quote(key) .. ": ")
			emit(v.map[key], inner, out)
			table.insert(out, if k < #v.keys then ",\n" else "\n")
		end
		table.insert(out, indent .. "}")
	end
end

-- `v` with two-space indents and a final newline.
function J.encode(v: any): string
	local out: { string } = {}
	emit(v, "", out)
	table.insert(out, "\n")
	return table.concat(out)
end

return J
