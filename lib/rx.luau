--!strict
-- The pattern dialect of Settings › Projects, Areas (pattern mode): a small regular
-- expression subset. Tern's API has no regex and Luau has only Lua patterns,
-- which an agent (or a user) would write wrong as often as right. Carried
-- over from the areas prototype (branch prototype/areas). Only Simul
-- reads this dialect: the areas file holds the plain folders it matched. The
-- dialect, as the hidden prompt of the agent button states it:
--   literal characters; \ escapes the next one (\. is a dot)
--   .            any one character
--   [abc] [a-z]  a set; [^/] any character but /
--   \w \d        a word character, a digit
--   * + ?        repeat the item before: 0 or more, 1 or more, 0 or 1
--   ( | )        groups and alternatives
--   ^ $          allowed and ignored: the pattern always matches a whole path
-- Not supported (refused with a reason): {n,m}, backreferences, lookarounds,
-- flags. Matching is case-sensitive and backtracking; paths are short.
--
-- Rx.compile(pattern) → (matcher, nil) or (nil, why).

local Rx = {}

type Node = any

local function word(c: string): boolean
	return string.match(c, "^[%w_]$") ~= nil
end

local function digit(c: string): boolean
	return string.match(c, "^%d$") ~= nil
end

local function parse(p: string): Node
	local i = 1
	local n = #p
	local parse_alt: () -> Node

	local function peek(): string
		return string.sub(p, i, i)
	end

	local function fail(why: string)
		error({ why = why .. " (at " .. i .. ")" }, 0)
	end

	local function parse_set(): Node
		-- after "["
		local neg = false
		local items: { any } = {}
		if peek() == "^" then
			neg = true
			i += 1
		end
		local first = true
		while true do
			if i > n then
				fail("a [ set has no ]")
			end
			local c = peek()
			if c == "]" and not first then
				i += 1
				break
			end
			first = false
			if c == "\\" then
				i += 1
				local e = peek()
				if e == "w" then
					table.insert(items, word)
				elseif e == "d" then
					table.insert(items, digit)
				else
					table.insert(items, { e, e })
				end
				i += 1
			else
				i += 1
				if peek() == "-" and string.sub(p, i + 1, i + 1) ~= "]" and i + 1 <= n then
					local hi = string.sub(p, i + 1, i + 1)
					if hi < c then
						fail("a range " .. c .. "-" .. hi .. " runs backwards")
					end
					table.insert(items, { c, hi })
					i += 2
				else
					table.insert(items, { c, c })
				end
			end
		end
		return { t = "set", neg = neg, items = items }
	end

	local function parse_atom(): Node
		local c = peek()
		if c == "(" then
			i += 1
			local alt = parse_alt()
			if peek() ~= ")" then
				fail("a ( has no )")
			end
			i += 1
			return alt
		elseif c == "[" then
			i += 1
			return parse_set()
		elseif c == "." then
			i += 1
			return { t = "any" }
		elseif c == "\\" then
			i += 1
			if i > n then
				fail("the pattern ends with \\")
			end
			local e = peek()
			i += 1
			if e == "w" then
				return { t = "set", neg = false, items = { word } }
			elseif e == "d" then
				return { t = "set", neg = false, items = { digit } }
			elseif string.match(e, "^%d$") then
				fail("backreferences are not supported")
			end
			return { t = "lit", c = e }
		elseif c == "*" or c == "+" or c == "?" then
			fail(c .. " has nothing to repeat")
		elseif c == "{" or c == "}" then
			fail("{ } is not part of this dialect (in a glob it lists names; here use ( | ))")
		end
		i += 1
		return { t = "lit", c = c }
	end

	local function parse_seq(): Node
		local items: { Node } = {}
		while i <= n do
			local c = peek()
			if c == "|" or c == ")" then
				break
			end
			if c == "^" and i == 1 then
				i += 1
				continue
			end
			if c == "$" and i == n then
				i += 1
				continue
			end
			if c == "(" and string.sub(p, i + 1, i + 1) == "?" then
				fail("lookarounds and (? groups are not supported")
			end
			local atom = parse_atom()
			local q = peek()
			if q == "*" or q == "+" or q == "?" then
				i += 1
				atom = { t = "rep", node = atom, min = if q == "+" then 1 else 0, max = if q == "?" then 1 else math.huge }
				local q2 = peek()
				if q2 == "*" or q2 == "+" or q2 == "?" then
					fail("two repeats in a row (lazy or possessive repeats are not supported)")
				end
			end
			table.insert(items, atom)
		end
		return { t = "seq", items = items }
	end

	function parse_alt(): Node
		local alts: { Node } = { parse_seq() }
		while peek() == "|" do
			i += 1
			table.insert(alts, parse_seq())
		end
		return if #alts == 1 then alts[1] else { t = "alt", alts = alts }
	end

	local root = parse_alt()
	if i <= n then
		fail("an unmatched )")
	end
	return root
end

local function in_set(node: Node, c: string): boolean
	local hit = false
	for _, item in node.items do
		if type(item) == "function" then
			if item(c) then
				hit = true
			end
		elseif c >= item[1] and c <= item[2] then
			hit = true
		end
	end
	return if node.neg then not hit else hit
end

local function m(node: Node, s: string, i: number, k: (number) -> boolean): boolean
	local t = node.t
	if t == "seq" then
		local items = node.items
		local function step(j: number, idx: number): boolean
			if idx > #items then
				return k(j)
			end
			return m(items[idx], s, j, function(j2: number): boolean
				return step(j2, idx + 1)
			end)
		end
		return step(i, 1)
	elseif t == "lit" then
		return string.sub(s, i, i) == node.c and k(i + 1)
	elseif t == "any" then
		return i <= #s and k(i + 1)
	elseif t == "set" then
		return i <= #s and in_set(node, string.sub(s, i, i)) and k(i + 1)
	elseif t == "alt" then
		for _, alt in node.alts do
			if m(alt, s, i, k) then
				return true
			end
		end
		return false
	elseif t == "rep" then
		local function try(j: number, count: number): boolean
			if count < node.max and m(node.node, s, j, function(j2: number): boolean
				return j2 > j and try(j2, count + 1)
			end) then
				return true
			end
			return count >= node.min and k(j)
		end
		return try(i, 0)
	end
	return false
end

function Rx.compile(pattern: string): (((string) -> boolean)?, string?)
	local ok, root = pcall(parse, pattern)
	if not ok then
		local why = if type(root) == "table" then root.why else tostring(root)
		return nil, why
	end
	return function(s: string): boolean
		return m(root, s, 1, function(j: number): boolean
			return j == #s + 1
		end)
	end, nil
end

return Rx
