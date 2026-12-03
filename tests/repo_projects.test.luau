--!strict
local RP = require("../lib/repo_projects")
local Spheres = require("../lib/spheres")
local Store = require("../lib/spheres_file")
local J = require("../lib/ojson")
local Simul = require("../lib/simul")
local T = require("./helpers/check")
local check = T.check

local home = "/home/test"
local old = Spheres.read([[{"version":2,"spheres":[{"name":"work","projects_folder":"~/work"}],"editors":{"simul":{
	"repos:work":true,"repo-in:~/forced":true,"repo-out:/tmp/excluded":true,"repo-in:/tmp/excluded":true
}}}]], home)
local stale = Spheres.read([[{"version":2,"spheres":[],"editors":{"simul":{"repos:gone":true}}}]], home)
check("new installs and stale legacy keys do not grant Discovery consent", RP.default(Spheres.read(nil, home)) == "off" and RP.default(stale) == "off")
check("a live legacy opt-in gets 30 d until the user makes a choice", RP.default(old) == "30" and Simul.settings({ sound = true }).discovery == nil
	and Simul.settings({ discovery = "off" }).discovery == "off")
local unseeded = Spheres.read([[{"version":2,"owner":"tools","spheres":[],"editors":{"simul":{"repos:work":true}}}]], home)
local merged, added = Store.seed(unseeded.tree, Store.seed_entries("~/work", nil, home), home)
check("a pending seed cannot grant Discovery consent", added[1] == "work"
	and RP.default(Spheres.read(J.encode(merged), home), { work = true }) == "off")
local no_folder = Spheres.read([[{"version":2,"spheres":[{"name":"work","auto_adds":[{"kind":"folder","value":"~/work"}]}],
	"editors":{"simul":{"repos:work":true}}}]], home)
check("a legacy switch without a projects folder does not grant consent", RP.default(no_folder) == "off")

local now = 1800000000
local seven = 7 * 86400
local rows = {
	{ n = "exact", c = "/outside/exact", t = now - seven },
	{ n = "older", c = "/outside/older", t = now - seven - 1 },
	{ n = "resumed", c = "/outside/resumed", t = 0, session_at = now - 100 },
	{ n = "stale", c = "/outside/stale", t = 0, session_at = now - 31 * 86400 },
	{ n = "forced", c = home .. "/real-forced", t = 0, included_by = home .. "/forced" },
	{ n = "excluded", c = "/private/tmp/excluded", t = now },
}
local choices = RP.read(old.tree, home, true)
local function names(window: string, at: number): (string, number?)
	local selected, expiry = RP.chosen(rows, choices, at, window)
	local out = {}
	for _, repo in selected do table.insert(out, repo.n) end
	return table.concat(out, ","), expiry
end
local week, expiry = names("7", now)
check("the 7 d window uses exact times; exclusions win over inclusion and recent activity",
	week == "exact,resumed,forced" and expiry == now + 1)
check("the cache can expire a repository on the next second", names("7", now + 1) == "resumed,forced")
check("30 d finds older repositories regardless of sphere membership", names("30", now) == "exact,older,resumed,forced")
check("Off hides even a forced inclusion", names("off", now) == "")
T.done()
