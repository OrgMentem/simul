--!nonstrict
local Inventory = require("../spheres/lib/inventory")
local Simul = require("../lib/inventory")
local Spheres = require("../spheres/lib/spheres")
local Edits = require("../spheres/lib/sphere_edits")
local J = require("../spheres/lib/ojson")

local now, home = 9000000, "/home/test"
local bytes = [[{"version":2,"owner":"tools","spheres":[
	{"name":"dev","projects_folder":"/src","deny":["secret"]},
	{"name":"closed","projects_folder":"/closed","discover":"none"}],
	"placements":{"/explicit":null},"lists":{"secret":{"items":["mcp:private"]}}}]]
local reg = Spheres.read(bytes, home)
local input = { host = "fixture", rows = {
	{ path = "/src/demo", real = "/src/demo", repo = "git-a", checkout = "/src/demo", scan = true },
	{ path = "/alias/doc", real = "/tmp/side/doc", repo = "git-a", checkout = "/tmp/side", panes = { { pane = 21, parked = true, state = "idle" } } },
	{ path = "/clone/demo", real = "/clone/demo", repo = "git-b", scan = true },
	{ path = "/closed/boring", real = "/closed/boring", repo = "git-c", at = now },
	{ path = "/named", real = "/named", panes = { { pane = 22, session = "Named session", state = "working" } } },
	{ path = "/missing", at = now },
	{ path = "/old", real = "/old", at = 1 },
	{ path = "/explicit", real = "/explicit", fixed = true },
}, repos = {
	{ key = "git-a", primary = "/src/demo", at = now, trees = { { path = "/src/demo", exists = true }, { path = "/tmp/side", exists = true, branch = "side" } } },
	{ key = "git-b", primary = "/clone/demo", at = now - 120, trees = {} },
	{ key = "git-c", primary = "/closed/boring", at = now, trees = {} },
} }
local function by_dir(cards)
	local map = {}
	for _, card in cards do map[card.project.cwd] = card end
	return map
end

local cards, evidence, history = Inventory.project(input, reg, home, "30", now)
local same = Simul.project(input, reg, home, "30", now)
for i, card in cards do
	assert(same[i].id == card.id and table.concat(same[i].folders, "|") == table.concat(card.folders, "|"))
end
assert(#cards == 4 and #same == #cards)
local map = by_dir(cards)
local project = map["/src/demo"]
assert(project and map["/clone/demo"].id ~= project.id and map["/clone/demo"].disambiguate)
assert(Inventory.checkout(project, nil, home) == "/tmp/side")
assert(Inventory.checkout(project, "/src/demo", home) == "/src/demo")
local selected, reason = Inventory.checkout(project, "/alias/doc", home)
assert(selected == "/tmp/side" and reason == "Selected checkout" and project.branches[selected] == "side")
assert(evidence["/alias/doc"].primary == "/src/demo/doc" and evidence["/tmp/side"].primary == "/src/demo")
assert(project.panes[1].parked and map["/named"].source == "Named session")
assert(not map["/closed/boring"] and evidence["/closed/boring"])
assert(history["/missing"].missing and not history["/old"].missing)
assert(not map["/missing"] and not map["/old"] and evidence["/old"])
local off = by_dir(Inventory.project(input, reg, home, "off", now))
assert(off["/explicit"] and off["/named"] and off["/src/demo"] and not off["/clone/demo"])

local tree = J.copy(reg.tree)
assert(Edits.apply(tree, { kind = "hide", path = "/clone/demo", on = true }, home))
local hidden = Spheres.read(J.encode(tree), home)
local hidden_cards, hidden_evidence = Inventory.project(input, hidden, home, "30", now)
assert(not by_dir(hidden_cards)["/clone/demo"] and hidden_evidence["/clone/demo"])
assert(Edits.apply(tree, { kind = "hide", path = "/clone/demo", on = false }, home))
local shown = Spheres.read(J.encode(tree), home)
assert(by_dir(Inventory.project(input, shown, home, "30", now))["/clone/demo"])
for _, candidate in { hidden, shown } do
	for _, key in { "spheres", "placements", "lists" } do
		assert(J.encode(J.get(candidate.tree, key)) == J.encode(J.get(reg.tree, key)), key)
	end
end
print("ok inventory joins checkouts and keeps Discovery separate from access")
