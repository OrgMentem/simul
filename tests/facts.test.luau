--!strict
-- Run with: luau tests/facts.test.luau
-- The fact table (lib/facts.luau): which columns are on and in what order,
-- each built-in's cells, provider cells, and a layer card's line order.
local C = require("../lib/contracts")
local Facts = require("../lib/facts")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function layers(): C.Layers
	return {
		git = {
			["/w/a"] = { b = "topic", def = false, d = 3, a = 2, t = 100 },
			["/w/b"] = { b = "main", def = true, d = 0, a = 0, t = 100 },
			["/w/c"] = { b = "main", def = true, d = 1, a = 0, t = 0 },
		},
		forge = { ["/w/a"] = { pr = 1, is = 0 }, ["/w/b"] = { pr = 0, is = 0 }, ["/w/c"] = { pr = 0, is = 4 } },
		repos = {},
		providers = {
			{ id = "zeta", label = "Zeta", icon = "flag", title = "Z", every = 180, forge = false, dirs = { ["/w/a"] = { bits = { { text = "1 open" } } } } },
			{ id = "alpha", label = "Alpha", icon = "bug", title = "A", every = 180, forge = false, dirs = {
				["/w/a"] = { bits = { { text = "P1 2", tone = "warn" } }, title = "two P1", quiet = true },
				["/w/c"] = { bits = { { text = "P0 1", tone = "bad" }, { text = "9 open", tone = "strong" } } },
			} },
		},
		have = { forge = true },
	}
end

local function input(on: C.LayersOn, working: { [string]: number }?): Facts.Inputs
	return {
		layers = layers(),
		on = on,
		working = function(cwd: string): number return (working or {})[cwd] or 0 end,
		age = function(t: number): string return tostring(t) .. "s" end,
	}
end

local function ids(cols: { Facts.Column }): string
	local out = {}
	for _, c in cols do table.insert(out, c.id) end
	return table.concat(out, ",")
end

do
	check("nothing on: no columns", #Facts.columns(input({})) == 0)
	check("no layers yet: no columns", #Facts.columns({ layers = nil, on = { git = true }, working = function() return 0 end, age = tostring :: any }) == 0)
	local all = Facts.columns(input({ git = true, forge = true, alpha = true, zeta = true, repos = true }))
	check("order: git, providers as listed, forge; repos is no column", ids(all) == "git,zeta,alpha,forge", ids(all))
	local l = layers()
	l.have.forge = false
	check("forge needs a source", ids(Facts.columns({ layers = l, on = { forge = true }, working = function() return 0 end, age = tostring :: any })) == "")
	check("places: git head, others line", all[1].place == "head" and all[2].place == "line" and all[4].place == "line")
end

do
	local git = Facts.columns(input({ git = true }, { ["/w/c"] = 1 }))[1]
	check("git: clean default branch has no cell", git.cells["/w/b"] == nil)
	local a = git.cells["/w/a"]
	check("git: branch, changes, push", a ~= nil and #a.bits == 3 and a.bits[1].kind == "branch" and a.bits[2].text == "●3" and a.bits[3].text == "↑2")
	check("git: unattended changes warn, weigh most and are not quiet", a ~= nil and a.bits[2].tone == "warn" and a.weight == 2 and not a.quiet)
	local c = git.cells["/w/c"]
	check("git: changes with an agent working do not warn and are quiet", c ~= nil and c.bits[1].tone == nil and c.weight == 1 and c.quiet)
	local g = layers()
	g.git["/w/a"].d = 0
	local branch = Facts.columns({ layers = g, on = { git = true }, working = function() return 0 end, age = tostring :: any })[1].cells["/w/a"] :: Facts.Cell
	check("git: commits to push are not quiet", not branch.quiet)
	g.git["/w/a"].a = 0
	local alone = Facts.columns({ layers = g, on = { git = true }, working = function() return 0 end, age = tostring :: any })[1].cells["/w/a"] :: Facts.Cell
	check("git: a branch alone is quiet", alone.quiet and #alone.bits == 1)
	check("git: tap opens the git block", a ~= nil and a.act == "git=/w/a")
	check("git: title names the last commit only with one", a ~= nil and string.find(a.title, "last commit 100s", 1, true) ~= nil and c ~= nil and string.find(c.title, "last commit", 1, true) == nil)
end

do
	local forge = Facts.columns(input({ forge = true }))[1]
	check("forge: zero counts have no cell", forge.cells["/w/b"] == nil)
	check("forge: only nonzero bits", #(forge.cells["/w/a"] :: Facts.Cell).bits == 1 and (forge.cells["/w/c"] :: Facts.Cell).bits[1].text == "4 issues")
	check("forge: PRs weigh more than issues alone", (forge.cells["/w/a"] :: Facts.Cell).weight == 1 and (forge.cells["/w/c"] :: Facts.Cell).weight == 0)
	check("forge: issues alone are quiet, a PR is not", (forge.cells["/w/c"] :: Facts.Cell).quiet and not (forge.cells["/w/a"] :: Facts.Cell).quiet)
end

do
	local alpha = Facts.columns(input({ alpha = true }))[1]
	local c = alpha.cells["/w/c"] :: Facts.Cell
	check("provider: tones kept, weight from the worst", c.bits[1].tone == "bad" and c.weight == 3)
	check("provider: own title kept", (alpha.cells["/w/a"] :: Facts.Cell).title == "two P1")
	check("provider: default title is label and facts", c.title == "Alpha: P0 1 · 9 open")
	check("provider: the provider decides quiet, whatever its tones", (alpha.cells["/w/a"] :: Facts.Cell).quiet and not c.quiet)
	local lines = Facts.lines(alpha, { "/w/b", "/w/a", "/w/c" })
	check("lines: folders with a cell, heaviest first", #lines == 2 and lines[1].cwd == "/w/c" and lines[2].cwd == "/w/a")
	local zeta = Facts.columns(input({ zeta = true }))[1]
	zeta.cells["/w/b"] = { bits = { { text = "x" } }, title = "x", weight = 0, quiet = false }
	local tie = Facts.lines(zeta, { "/w/b", "/w/a" })
	check("lines: equal weight keeps the card order", tie[1].cwd == "/w/b" and tie[2].cwd == "/w/a")
	check("lines: folders outside the order are left out", #Facts.lines(alpha, { "/w/a" }) == 1)
end

if failures > 0 then
	print(tostring(failures) .. " failed")
	error("facts tests failed")
end
print("all facts tests passed")
