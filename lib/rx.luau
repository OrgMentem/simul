--!strict
-- The pattern dialect of Settings › Projects, Spheres (pattern mode): a small regular
-- expression subset. Tern's API has no regex and Luau has only Lua patterns,
-- which an agent (or a user) would write wrong as often as right. Carried
-- over from the spheres prototype (branch prototype/spheres). Only Simul
-- reads this dialect: the spheres file holds the plain folders it matched. The
-- dialect:
--   literal characters; \ escapes the next one (\. is a dot)
--   .            any one character
--   [abc] [a-z]  a set; [^/] any character but /
--   \w \d        a word character, a digit
--   * + ?        repeat the item before: 0 or more, 1 or more, 0 or 1
--   ( | )        groups and alternatives
--   ^ $          allowed and ignored: the pattern always matches a whole path
-- Not supported (refused with a reason): {n,m}, backreferences, lookarounds,
-- flags. Matching is case-sensitive. The pattern compiles to a Thompson NFA
-- that is run on all its states at once, so a match costs at most the path's
-- length times the pattern's size: a nested repeat such as (\w+)* cannot
-- blow up the way a backtracker does (it runs on every draw, over up to 2000
-- folders).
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

-- The NFA: a state tests one character (`node`: a lit, any or set node) and
-- goes on to `out`, or splits to each of `outs` without taking a character;
-- state 1 is the match. Built back to front, one state set for each node.
type State = { node: Node?, out: number?, outs: { number }? }

local function build(root: Node): ({ State }, number)
	local states: { State } = { {} }
	local function add(state: State): number
		table.insert(states, state)
		return #states
	end
	-- A repeat's iteration never matches nothing (as in a backtracker), so a
	-- node is built in two modes at once, each node once:
	--   A: no character taken yet in the current iteration (or at the start);
	--   B: one has been taken.
	-- `go(node, kA, kB)` returns the entries (eA, eB) of the node when it is
	-- entered in mode A or B. When the node ends it goes on to `kA` if it
	-- took nothing (A) and to `kB` if it took a character (B). A character
	-- always moves to B. The empty path of an iteration ends in `dead`.
	local dead = add({ outs = {} })
	local function go(node: Node, kA: number, kB: number): (number, number)
		local t = node.t
		if t == "seq" then
			for idx = #node.items, 1, -1 do
				kA, kB = go(node.items[idx], kA, kB)
			end
			return kA, kB
		elseif t == "alt" then
			local outsA: { number } = {}
			local outsB: { number } = {}
			for _, alt in node.alts do
				local ea, eb = go(alt, kA, kB)
				table.insert(outsA, ea)
				table.insert(outsB, eb)
			end
			return add({ outs = outsA }), add({ outs = outsB })
		elseif t == "rep" then
			if node.max == 1 then
				local iteration = go(node.node, dead, kB)
				return add({ outs = { iteration, kA } }), add({ outs = { iteration, kB } })
			end
			-- * and +: a loop that goes into the item again or on. + enters
			-- its first iteration, * the loop.
			local outs: { number } = {}
			local loop = add({ outs = outs })
			local iteration = go(node.node, dead, loop)
			outs[1], outs[2] = iteration, kB
			if node.min >= 1 then
				return iteration, iteration
			end
			return add({ outs = { iteration, kA } }), loop
		end
		local state = add({ node = node, out = kB })
		return state, state
	end
	local start = go(root, 1, 1)
	return states, start
end

local function test(node: Node, c: string): boolean
	local t = node.t
	if t == "lit" then
		return c == node.c
	elseif t == "any" then
		return true
	end
	return in_set(node, c)
end

function Rx.compile(pattern: string): (((string) -> boolean)?, string?)
	local ok, root = pcall(parse, pattern)
	if not ok then
		local why = if type(root) == "table" then root.why else tostring(root)
		return nil, why
	end
	local states, start = build(root)
	return function(s: string): boolean
		-- `mark[state] == gen`: the state is in the current set already.
		local mark: { [number]: number } = {}
		local gen = 0
		local pending: { number } = {}
		local function close(set: { number }, first: number)
			-- An explicit stack: a long chain of optional items is a long
			-- chain of splits.
			table.insert(pending, first)
			while #pending > 0 do
				local state = table.remove(pending) :: number
				if mark[state] ~= gen then
					mark[state] = gen
					local outs = states[state].outs
					if outs ~= nil then
						for _, out in outs do
							table.insert(pending, out)
						end
					else
						table.insert(set, state)
					end
				end
			end
		end
		gen += 1
		local set: { number } = {}
		close(set, start)
		for i = 1, #s do
			local c = string.sub(s, i, i)
			gen += 1
			local nxt: { number } = {}
			for _, state in set do
				local st = states[state]
				if st.node ~= nil and test(st.node, c) then
					close(nxt, st.out :: number)
				end
			end
			set = nxt
			if #set == 0 then
				return false
			end
		end
		return mark[1] == gen
	end, nil
end

return Rx
