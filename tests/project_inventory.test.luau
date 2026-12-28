--!nonstrict
local Inventory = require("../spheres/lib/inventory")
local Simul = require("../lib/inventory")
local Spheres = require("../spheres/lib/spheres")
local Edits = require("../spheres/lib/sphere_edits")
local J = require("../spheres/lib/ojson")

local now, home = os.time(), "/home/test"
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
	{ path = "/old", real = "/old", repo = "old", at = now - 31 * 86400 },
	{ path = "/explicit", real = "/explicit", fixed = true },
}, repos = {
	{ key = "git-a", primary = "/src/demo", at = now, trees = { { path = "/src/demo", exists = true }, { path = "/tmp/side", exists = true, branch = "side" } } },
	{ key = "git-b", primary = "/clone/demo", at = now - 120, trees = {} },
	{ key = "old", primary = "/old", at = now - 40 * 86400, trees = {} },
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

-- An open editor keeps its cards across a policy edit: a Hide projects the
-- cached scan again, and a new request shows the last rows until its scan.
local Host = require("../spheres/lib/inventory_host")
local saved_files, open_panes = {}, {}
local function encode(value)
	if type(value) ~= "table" then return tostring(value) end
	local keys = {}
	for k in value do table.insert(keys, tostring(k)) end
	table.sort(keys)
	local parts = {}
	for _, k in keys do table.insert(parts, k .. "=" .. encode(value[k] or value[tonumber(k)])) end
	return "{" .. table.concat(parts, ",") .. "}"
end
local runs, payloads = {}, {}
local api = {
	now = function() return now * 1000 end, getenv = function() return nil end, timer = function() end,
	plugin = { dir = "/plugin" }, fs = { exists = function() return false end,
		read = function(path) return assert(saved_files[path], "no file") end },
	pane = { list = function() return open_panes end }, kv = { get = function() return nil end, set = function() end },
	json = { encode = encode, decode = function(s) return payloads[s] end },
	process = { run = function(_, _, done) table.insert(runs, done) end },
}
local function finish(i)
	local snapshot = table.clone(input)
	snapshot.v, snapshot.gaps, snapshot.at = Inventory.VERSION, {}, now * 1000
	payloads["scan" .. i] = snapshot
	runs[i]({ status = 0, stdout = "scan" .. i })
end
local ctx = { ui = {}, now_ms = 5000, settings = { discovery = "30" } }
local hide_tree = J.copy(reg.tree)
assert(Edits.apply(hide_tree, { kind = "hide", path = "/clone/demo", on = true }, home))
local hide_bytes = J.encode(hide_tree)
local place_bytes = string.gsub(bytes, '"/explicit":null', '"/explicit":null,"/other":null')
local first, _, info = Host.read(api, ctx, reg, home, bytes)
assert(#first == 0 and info.pending and info.unread and #runs == 1)
finish(1)
local scanned = by_dir((Host.read(api, ctx, reg, home, bytes)))
assert(scanned["/clone/demo"] and scanned["/src/demo"])
assert(not scanned["/old"], "a fresh daemon does not make old activity recent")
local after_hide, _, hide_info = Host.read(api, ctx, Spheres.read(hide_bytes, home), home, hide_bytes)
local kept = by_dir(after_hide)
assert(not kept["/clone/demo"] and kept["/src/demo"] and #hide_info.gaps == 0 and #runs == 1)
local placed, _, place_info = Host.read(api, ctx, Spheres.read(place_bytes, home), home, place_bytes)
assert(by_dir(placed)["/src/demo"] and place_info.pending and not place_info.unread and #place_info.gaps == 1 and #runs == 2)
finish(2)
local _, _, done_info = Host.read(api, ctx, Spheres.read(place_bytes, home), home, place_bytes)
assert(not done_info.pending and #done_info.gaps == 0)
print("ok inventory keeps its cards across a policy edit")

-- A new view shows the last whole scan at once. A pane that is gone since then
-- keeps no card, and the scan stays pending with its gap.
local later_bytes = string.gsub(bytes, '"/explicit":null', '"/explicit":null,"/later":null')
local later_ctx = { ui = {}, now_ms = now * 1000, settings = { discovery = "30" } }
open_panes = { { pane = 21, kind = "agent" } }
local early, _, early_info = Host.read(api, later_ctx, Spheres.read(later_bytes, home), home, later_bytes)
early = by_dir(early)
assert(early["/src/demo"].live == "/tmp/side" and early["/clone/demo"] and not early["/named"])
assert(early_info.pending and not early_info.unread and #early_info.gaps == 1 and #runs == 3)
runs[3]({ status = 1, stdout = "" })
local failed, _, failed_info = Host.read(api, later_ctx, Spheres.read(later_bytes, home), home, later_bytes)
assert(by_dir(failed)["/src/demo"] and failed_info.gaps[1] == "Project inventory scan failed")
print("ok a new view shows the last scan until its own")

-- After a reload the worker's file stands in for that scan: Simul's copy of the
-- module has seen no scan here.
do
	local Reloaded = require("../lib/inventory_host")
	saved_files[home .. "/.cache/simul/project-inventory-last.json"] = "scan1"
	local cards_now, _, reload_info = Reloaded.read(api, { ui = {}, now_ms = now * 1000, settings = { discovery = "30" } }, reg, home, bytes)
	local shown_now = by_dir(cards_now)
	assert(shown_now["/src/demo"] and shown_now["/clone/demo"] and not shown_now["/named"])
	assert(reload_info.pending and not reload_info.unread and #reload_info.gaps == 1 and #runs == 4)
end
print("ok a view after a reload shows the saved scan until its own")

-- The request stamp is the host's tern.now(); a window's app started its clock
-- at another time. After a daemon restart the stamp is far below the app's
-- clock, and the window still answers each new request.
do
	local Window = require("../spheres/lib/inventory_window")
	local store, timers, app_now = {}, {}, 10000000
	local wapi = {
		runtime = { os = "macos" }, now = function() return app_now end,
		timer = function(_, fn) table.insert(timers, fn) end,
		kv = { get = function(k) return store[k] end, set = function(k, v) store[k] = v end },
	}
	local function list(items) return { list = function() return items end } end
	local cx = {
		hosts = list({ { kind = "local", panes = { 7 } } }), sessions = list({}), agents = list({}),
		session = {
			sessions = function() return { { id = 1, name = "work" } } end,
			tabs = function() return { { id = 2, session = 1 } } end,
			panes = function() return { { pane = 7, tab = 2, kind = "agent", cwd = "/src/demo" } } end,
		},
		window_key = function() return "" end,
	}
	local function tick()
		local fn = table.remove(timers, 1)
		fn(cx)
	end
	Window.install(wapi)
	store[Window.REQUEST] = 5000
	tick()
	local packet = store[Window.PREFIX]
	assert(packet and packet.at == 5000 and packet.rows[1].pane == 7 and packet.rows[1].session == "work",
		"a request stamped by a host whose clock started after the app's is answered")
	app_now += 30000
	store[Window.REQUEST] = 35000
	tick()
	assert(store[Window.PREFIX].at == 35000, "the next request is answered too")
	local panes = { { pane = 7, cwd = "/current" } }
	app_now = 1000
	store[Window.PREFIX .. "2"] = { rows = {} }
	Window.merge(wapi, panes, 2)
	assert(panes[1].cwd == "/current", "a reply from before a host restart cannot replace the current folder")
	app_now = 36000
	Window.merge(wapi, panes, 2)
	assert(panes[1].session == "work", "a recent reply still supplies the session")
end
print("ok a window answers inventory requests stamped by another process's clock")
