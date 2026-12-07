--!nonstrict
-- Run with: luau tests/rx.test.luau
-- The pattern dialect of Settings › Spheres (lib/rx.luau): what it matches,
-- what it refuses, and that a nested repeat cannot stall a draw.
local Rx = require("../lib/rx")

local T = require("./helpers/check")
local check = T.check

local function matches(pattern: string, s: string): boolean
	local m, why = Rx.compile(pattern)
	assert(m ~= nil, why)
	return m(s)
end

check("a whole path, not a part of it", matches("~/@dev", "~/@dev") and not matches("~/@dev", "~/@dev/x") and not matches("@dev", "~/@dev"))
check("[^/]+ is one folder name", matches("~/@[^/]+", "~/@pim") and not matches("~/@[^/]+", "~/@pim/x"))
check("groups and alternatives", matches("~/(code|work/[^/]+)", "~/code") and matches("~/(code|work/[^/]+)", "~/work/acme") and not matches("~/(code|work/[^/]+)", "~/work"))
check("* + ? repeat the item before", matches("~/a*b", "~/b") and matches("~/a+b", "~/aab") and not matches("~/a+b", "~/b") and matches("~/ab?c", "~/ac") and not matches("~/ab?c", "~/abbc"))
check("a repeated group", matches("~/(x/)*y", "~/x/x/y") and matches("~/(x/)*y", "~/y") and matches("~/([^/]+/)?src", "~/a/src") and matches("~/([^/]+/)?src", "~/src"))
check("\\w, \\d, sets and ranges", matches("~/\\w+-\\d", "~/ab_c-7") and matches("~/[a-c]x", "~/bx") and not matches("~/[a-c]x", "~/dx") and matches("~/\\.dot", "~/.dot") and not matches("~/\\.dot", "~/xdot"))
check("^ and $ are ignored", matches("^~/a$", "~/a"))
check("a repeat that can match nothing ends", matches("~/(a*)*b", "~/aab") and not matches("~/(a*)*b", "~/aac"))
check("the empty pattern matches the empty path only", matches("", "") and not matches("", "a"))
for _, bad in { "a{2}", "(a", "a)", "*a", "a**", "\\1", "(?=a)", "[a", "[z-a]", "a\\" } do
	local m, why = Rx.compile(bad)
	check("refused: " .. bad, m == nil and type(why) == "string", why)
end

-- Count state/stack insertions. The limit stops a runaway mutant rather than
-- making the rest of the suite wait for exponential work.
local function bounded(limit: number, run: () -> boolean): (boolean, string)
	local env = getfenv(Rx.compile)
	local count = 0
	env.table = setmetatable({ insert = function(t, ...)
		count += 1
		assert(count <= limit, "regex work exceeded its limit")
		table.insert(t, ...)
	end }, { __index = table })
	local ok, result = pcall(run)
	env.table = nil
	return ok and result == true, tostring(count) .. " insertions: " .. tostring(result)
end

-- A backtracker takes 2^n steps on a nested repeat that cannot match; the NFA
-- takes about n times the pattern's size.
do
	local m = Rx.compile("~/(\\w+)*/src") :: (string) -> boolean
	local ok, detail = bounded(20000, function()
		return not m("~/" .. string.rep("a", 30)) and not m("~/" .. string.rep("a", 2000))
	end)
	check("a nested repeat over 30 and 2000 characters fails in bounded work", ok, detail)
	check("the same pattern still matches its path", m("~/abc/src") and m("~/abc_9/src") and not m("~/abc/srcx"))
end

-- A `+` needs one iteration that takes a character: an item that can match
-- nothing is not one iteration.
check("+ over an item that can match nothing needs a character", not matches("(a*)+", "") and matches("(a*)+", "aa") and not matches("/(a*)+|~/@dev", "/") and matches("/(a*)+|~/@dev", "~/@dev") and matches("/(a*)+|~/@dev", "/aa"))
check("+ over a group of optional items", not matches("(a?b?)+", "") and matches("(a?b?)+", "ab") and matches("x(a|b*)+y", "xay") and not matches("x(a|b*)+y", "xy"))

-- The same answers as a backtracker (the matcher this one replaced, written
-- here over its own small parser): every pattern against every string of
-- a, b and / up to five characters.
do
	local function parse(src: string): any
		local i = 1
		local alt
		local function atom(): any
			local c = string.sub(src, i, i)
			i += 1
			if c == "(" then
				local node = alt()
				i += 1
				return node
			elseif c == "[" then
				local neg = string.sub(src, i, i) == "^"
				if neg then
					i += 1
				end
				local set = {}
				while string.sub(src, i, i) ~= "]" do
					set[string.sub(src, i, i)] = true
					i += 1
				end
				i += 1
				return { t = "set", set = set, neg = neg }
			elseif c == "." then
				return { t = "any" }
			elseif c == "\\" then
				local d = string.sub(src, i, i)
				i += 1
				return if d == "w" then { t = "word" } else { t = "lit", c = d }
			end
			return { t = "lit", c = c }
		end
		local function seq(): any
			local items = {}
			while i <= #src and not string.find("|)", string.sub(src, i, i), 1, true) do
				local node = atom()
				local q = string.sub(src, i, i)
				if q == "*" or q == "+" or q == "?" then
					i += 1
					node = { t = "rep", node = node, min = if q == "+" then 1 else 0, max = if q == "?" then 1 else math.huge }
				end
				table.insert(items, node)
			end
			return { t = "seq", items = items }
		end
		alt = function(): any
			local alts = { seq() }
			while string.sub(src, i, i) == "|" do
				i += 1
				table.insert(alts, seq())
			end
			return if #alts == 1 then alts[1] else { t = "alt", alts = alts }
		end
		return alt()
	end
	local function m(node: any, s: string, i: number, k: (number) -> boolean): boolean
		local t = node.t
		local c = string.sub(s, i, i)
		if t == "seq" then
			local function step(j: number, idx: number): boolean
				if idx > #node.items then
					return k(j)
				end
				return m(node.items[idx], s, j, function(j2: number): boolean
					return step(j2, idx + 1)
				end)
			end
			return step(i, 1)
		elseif t == "lit" then
			return c == node.c and k(i + 1)
		elseif t == "any" then
			return i <= #s and k(i + 1)
		elseif t == "word" then
			return i <= #s and string.match(c, "^[%w_]$") ~= nil and k(i + 1)
		elseif t == "set" then
			return i <= #s and ((node.set[c] == true) ~= node.neg) and k(i + 1)
		elseif t == "alt" then
			for _, a in node.alts do
				if m(a, s, i, k) then
					return true
				end
			end
			return false
		end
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
	local inputs = { "" }
	local from = 1
	for _ = 1, 5 do
		local upto = #inputs
		for idx = from, upto do
			for _, c in { "a", "b", "/" } do
				table.insert(inputs, inputs[idx] .. c)
			end
		end
		from = upto + 1
	end
	local differs = {}
	for _, pattern in {
		"(a*)+", "(a*)*", "(a*)?", "(a?)+", "(a?b?)+", "(a|b*)+b", "((a*)+)+", "((a*)+b?)+/", "(a*b*)+a", "(a+)+", "(a|)+", "(|a)+b",
		"/(a*)+|b", "(a*b?)*", "(a*)+(b*)+", "[ab]*(a?)+", "(a?|b)+", "(a(b*)*)+", ".*(a*)+", "\\w+(/[^/]*)*", "(a*)+$",
	} do
		local fast = Rx.compile(pattern)
		local root = parse(string.gsub(pattern, "%$$", ""))
		for _, s in inputs do
			local want = m(root, s, 1, function(j: number): boolean return j == #s + 1 end)
			if fast == nil or fast(s) ~= want then
				table.insert(differs, pattern .. " on '" .. s .. "'")
			end
		end
	end
	check("the same answers as a backtracker on 21 patterns and every short string", #differs == 0, table.concat(differs, "; ", 1, math.min(#differs, 5)))
end

-- A long run of optional items is a long chain of splits: it is walked
-- without recursion.
do
	local m = Rx.compile("/|" .. string.rep("a?", 25000)) :: (string) -> boolean
	check("25000 optional items in the second alternative", m("/") and m("") and m("aaa") and not m("b"))
end

-- Compiling takes time and memory in proportion to the pattern, however deep
-- its optional groups nest.
do
	local pattern = "/|" .. string.rep("(a?", 30) .. string.rep(")?", 30)
	local before = gcinfo()
	local ok, detail = bounded(20000, function()
		local m = Rx.compile(pattern) :: (string) -> boolean
		return m("/") and m("aaa") and m("") and not m("b") and not m(string.rep("a", 31) .. "b")
	end)
	local grew = gcinfo() - before
	check("30 nested optional groups compile and match in bounded work", ok, detail)
	check("30 nested optional groups take little memory", grew < 512, string.format("%.0f KiB", grew))
	local plus = Rx.compile("/|" .. string.rep("(a", 30) .. string.rep(")+", 30)) :: (string) -> boolean
	check("30 nested repeats compile", plus("/") and plus(string.rep("a", 30)) and not plus("aaa"))
end

T.done()
