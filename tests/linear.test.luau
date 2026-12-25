--!nonstrict
-- Run with: luau tests/linear.test.luau
-- Scans of agent and repository text that replaced quadratic patterns: the
-- same result as the pattern on many small strings, and a long one in time.

local Actions = require("../lib/actions")
local Contracts = require("../lib/contracts")
local Form = require("../lib/form")
local Gateway = require("../lib/gateway")
local Menus = require("../lib/menus")
local Past = require("../lib/past")
local RunLayer = require("../lib/run_layer")
local Runs = require("../lib/runs")
local Spheres = require("../lib/spheres")
local Steps = require("../lib/steps")
local Transcript = require("../lib/transcript")
local VAskPosts = require("../lib/v_ask_posts")
local simul = require("../lib/simul")
local trim = require("../lib/trim")

local T = require("./helpers/check")

math.randomseed(1)

local function random(parts: { string }, most: number): string
	local out = {}
	for i = 1, math.random(0, most) do
		out[i] = parts[math.random(#parts)]
	end
	return table.concat(out)
end

local function old_trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") :: string
end

-- `new(s)` equals `old(s)` on 3000 strings of `parts`.
local function same(name: string, parts: { string }, old: (string) -> any, new: (string) -> any, most: number?)
	for _ = 1, 3000 do
		local s = random(parts, most or 14)
		local want, got = old(s), new(s)
		if want ~= got then
			T.check(name, false, string.format("%q: want %q, got %q", s, tostring(want), tostring(got)))
			return
		end
	end
	T.check(name, true)
end

local function fast(name: string, run: () -> ())
	T.fast(name .. " reads a long input fast", 5, function()
		run()
		return true
	end)
end

local N = 100000
local gap = "a" .. string.rep(" ", N) .. "b"

same("trim", { " ", "\n", "\t", "\r", "a", "[", "]" }, old_trim, trim)
fast("trim", function() trim(gap) end)

local function old_unmark(text: string): string
	local out = string.gsub(text, "%*%*", "")
	out = string.gsub(out, "__([^_\n]+)__", "%1")
	out = string.gsub(out, "`+", "")
	return (string.gsub(out, "%[([^%]\n]+)%]%([^%)\n]*%)", "%1"))
end
same("unmark", { "[", "[", "]", "(", "(", ")", "a", " ", "\n", "](" }, old_unmark, Contracts.unmark, 24)
fast("unmark", function()
	Contracts.unmark(string.rep("[", N) .. "](")
	Contracts.unmark(string.rep("[a](", N))
end)

local function old_cells(line: string): string
	local inner = string.match(line, "^%s*|?(.-)|?%s*$") or line
	local cells = {}
	for _, cell in string.split(inner, "|") do
		local words = old_trim(cell)
		if words ~= "" then
			table.insert(cells, words)
		end
	end
	return table.concat(cells, " · ")
end
same("plain: a table row's cells", { " ", "\t", "|", "a", "b" },
	function(s) return old_cells("|" .. s) .. "; " .. old_cells(s .. "|") end,
	function(s) return simul.plain("|" .. s .. "\n|-|\n" .. s .. "|") end)
fast("plain", function() simul.plain("|" .. gap .. "\n|-|") end)

-- The fingerprint shows the trimmed text's length and start.
Actions.sha256 = function(data: string): string
	return data
end
same("fingerprint", { " ", "\n", "\t", "a", "b" }, function(s)
	local body = old_trim(s)
	return string.format("%d:%s", #body, string.sub(body, 1, 16))
end, Actions.fingerprint)
fast("fingerprint", function() Actions.fingerprint(gap) end)

local function old_bare(command: string): string
	local out = command
	local patterns = {
		"^%s*set%s+[%+%-]%a+%s*[;&]+%s*(.*)$",
		"^%s*cd%s+[^;&|]-%s*&&%s*(.*)$",
		"^%s*cd%s+[^;&|]-%s*;%s*(.*)$",
		"^%s*export%s+[^;&|]-%s*[;&]+%s*(.*)$",
		"^%s*[%a_][%w_]*=[^%s]*%s+(.*)$",
		"^%s*sudo%s+(.*)$",
		"^%s*time%s+(.*)$",
		"^%s*env%s+(.*)$",
	}
	while true do
		local found = false
		for _, pattern in patterns do
			local rest = string.match(out, pattern)
			if rest ~= nil and rest ~= "" then
				out, found = rest, true
				break
			end
		end
		if not found then
			return out
		end
	end
end
same("a command's scene", { "cd ", "cd", "export ", "set ", "-e", "x", " ", " ", "\n", "&", "&&", ";", "|", "=" }, old_bare, Steps.bare, 12)
fast("a command's scene", function()
	for _, head in { "cd", "export", "set -" } do
		Steps.bare(head .. string.rep(" ", N) .. "x")
	end
	Steps.bare("set -" .. string.rep("a", N) .. string.rep(" ", N) .. "x")
end)

local function old_kata(section: string): boolean
	local name = old_trim(section)
	return name == "project" or name == '"project"' or name == "'project'"
end
same("a kata section", { " ", "\t", "project", "'", '"' },
	function(s) return if s ~= "" and old_kata(s) then "tools" else nil end,
	function(s) return Spheres.kata_project("[" .. s .. ']\nname = "tools"') end, 5)
fast("a kata section", function() Spheres.kata_project("[" .. gap .. "]") end)
fast("a kata name", function()
	Spheres.kata_project('[project]\nname = "' .. gap .. '"')
	Spheres.kata_project('[project]\n"x" = "' .. gap .. '"')
	Spheres.kata_project('project.name = "' .. gap .. '"')
end)
fast("brackets and quotes on a kata line", function()
	Spheres.kata_project("a = " .. string.rep("[", N))
	Spheres.kata_project('a = "' .. string.rep("\\", N))
end)
fast("Git headers on one line", function() Spheres.git_remotes(string.rep("[a]", N)) end)
fast("a Git remote", function()
	Spheres.git_remotes('[remote "o"] url = ' .. gap)
	Spheres.git_remotes('[remote "o"]\n url = "' .. gap .. '"')
end)

local RESERVED = { set = true, import = true, export = true, alias = true, mod = true }
same("justfile recipes", { "@", "a", "b", "-", "_", "1", " ", ":", "#", "=" }, function(line)
	local name = string.match(line, "^@?([%a_][%w_%-]*)[^:#]*:%s*$") or string.match(line, "^@?([%a_][%w_%-]*)[^:#]*:[^=]")
	return if name ~= nil and not RESERVED[name] and not string.find(line, ":=", 1, true) then name else nil
end, function(line)
	return RunLayer.recipes(line)[1]
end)
fast("justfile recipes", function() RunLayer.recipes(string.rep("a", N)) end)

local function lead_of(s: string, tag: string): any?
	local spec = Form.parse('<form><fieldset><' .. tag .. '>' .. s .. '</' .. tag .. '><label><input type="radio" name="g" value="y"> y</label></fieldset></form>')
	return spec and spec.fields[1].lead[1]
end
local function pre(s: string): string
	local block = lead_of(s, "pre")
	return if block then block.text else ""
end
same("a pre's text", { " ", "\n", "\t", "a" }, function(s)
	return (string.gsub(string.gsub(s, "^\n", ""), "%s+$", ""))
end, pre)
same("a mermaid source", { " ", "\n", "a" }, old_trim, function(s)
	local block = lead_of('<code class="mermaid">' .. s .. "</code>", "pre")
	return if block then block.text else ""
end)
local function minimum(s: string): number?
	local spec = Form.parse('<form><input type="number" name="n" min="' .. s .. '"></form>')
	return spec and spec.fields[1].min
end
same("a number attribute", { " ", "\n", "1", "2", ".", "x" }, function(s)
	return if string.find(s, "%S") == nil then nil else tonumber(old_trim(s))
end, minimum, 6)
fast("a form", function()
	pre(gap)
	minimum("1" .. string.rep(" ", N) .. "x")
end)

same("a post's lead", { " ", "\t", "a", "." }, function(s)
	local l = old_trim(s)
	return string.match(l, "^(.-[%.!?])%s") or l
end, VAskPosts.lead)
fast("a post's lead", function() VAskPosts.lead(gap) end)

local function old_part(s: string): string
	return string.match(s, "^\n*(.-)\n*$") :: string
end
-- A message that holds "h" and then the part, between runs of newlines.
same("a reply part's ends", { "\n", "a", "b", " " }, function(s)
	local part = old_part(s)
	local whole = "h\n" .. part
	local e = #whole
	while e > 0 and string.byte(whole, e) == 10 do e -= 1 end
	local at = e - #part + 1
	if at <= 1 or string.sub(whole, at, e) ~= part or string.byte(whole, at - 1) ~= 10 then return nil end
	e = at - 1
	while e > 0 and string.byte(whole, e) == 10 do e -= 1 end
	return if e > 0 then e else nil
end, function(s)
	return Transcript.ends_with_parts("h\n" .. old_part(s), { s }, 1, 0)
end)
fast("a reply part", function() Transcript.ends_with_parts("head\na", { "a" .. string.rep("\n", N) .. "b" }, 1, 0) end)

local function decoded(s: string): string?
	local seen: string? = nil
	Gateway.object_of(s, function(t)
		seen = seen or t
		return nil
	end)
	return seen
end
same("a classifier's answer", { " ", "\n", "a", "`", "```", "{", "}" }, function(s)
	local t = old_trim(s)
	t = string.gsub(t, "^```[%a]*%s*", "")
	return (string.gsub(t, "%s*```$", ""))
end, decoded)
fast("a classifier's answer", function() decoded(gap) end)

same("a header's name", { " ", "\t", "a" }, function(s)
	local line = old_trim(s)
	return if line == "" then "none" else line
end, function(s) return Menus.clip(s, "none") end)
fast("a header's name", function() Menus.clip(gap, "none") end)

same("a local address", { ".", ",", ";", ")", "a", "/" }, function(s)
	return (string.gsub("http://localhost:1/" .. s, "[%.,;)]+$", ""))
end, function(s) return Runs.url_in({ "http://localhost:1/" .. s }) end)
fast("a local address", function() Runs.url_in({ "http://localhost:1/" .. string.rep(".", N) .. "a" }) end)

-- `json_text`: the body of a JSON string, whole (it ends with a quote) or cut.
local function old_json(body: string): string?
	local cut = true
	if string.sub(body, -1) == '"' and #(string.match(body, '(\\*)"$') or "") % 2 == 0 then
		body, cut = string.sub(body, 1, -2), false
	end
	if cut then
		body = string.gsub(body, "\\[uU][dD][89abAB]%x%x$", "")
		body = string.gsub(body, "\\u%x?%x?%x?$", "")
		if #(string.match(body, "(\\*)$") or "") % 2 == 1 then
			body = string.sub(body, 1, -2)
		end
	end
	local text = old_trim(body)
	return if text == "" then nil elseif cut then text .. "…" else text
end
local function quoted(json: string): { string }
	return { string.sub(json, 3, -3) }
end
same("a summary's text", { "\\", "\\", '"', " ", "a" }, old_json, function(s) return (Past.json_text(s, quoted)) end)
fast("a summary's text", function()
	Past.json_text(string.rep("\\", N) .. "a", quoted)
	Past.json_text(gap, quoted)
	Past.clean(gap)
end)

T.done()
