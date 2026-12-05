--!strict
local RP = require("../lib/repo_projects")
local Spheres = require("../lib/spheres")
local Simul = require("../lib/simul")
local T = require("./helpers/check")
local check = T.check

local home = "/home/test"
local reg = Spheres.read([[{"version":2,"spheres":[{"name":"work","projects_folder":"~/work"}],"editors":{"simul":{
	"repo-in:~/forced":true,"repo-out:/tmp/excluded":true,"repo-in:/tmp/excluded":true
}}}]], home)
check("Discovery defaults to Off and honors an explicit setting", Simul.settings(nil).discovery == "off"
	and Simul.settings({ sound = true }).discovery == "off" and Simul.settings({ discovery = "30" }).discovery == "30")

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
local choices = RP.read(reg.tree, home, true)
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
