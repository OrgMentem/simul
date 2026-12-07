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
-- A sphere's `discover`: "folders" rows never expire; "none" vetoes every
-- automatic card in its folders, a session-found one too.
local reg2 = Spheres.read([[{"version":2,"spheres":[
	{"name":"studio","projects_folder":"~/studio","discover":"folders"},
	{"name":"ops","projects_folder":"~/ops","discover":"none"},
	{"name":"deep","projects_folder":"~/ops/keep"},
	{"name":"odd","projects_folder":"~/odd","discover":"everything"}
]}]], home)
check("discover reads none, git and folders; another value reads as the default",
	reg2.spheres[1].discover == "folders" and reg2.spheres[2].discover == "none" and reg2.spheres[4].discover == nil and #reg2.problems == 0)
local rows2 = {
	{ n = "cuts", c = home .. "/studio/cuts", t = 0, f = true },
	{ n = "old", c = home .. "/studio/old", t = now - 90 * 86400, f = true },
	{ n = "secrets", c = home .. "/ops/secrets", t = now },
	{ n = "session", c = home .. "/ops/x/session", t = 0, session_at = now - 5 },
	{ n = "kept", c = home .. "/ops/keep/kept", t = now },
	{ n = "elsewhere", c = "/elsewhere/repo", t = now },
}
local function chosen2(window: string): string
	local out = {}
	for _, repo in (RP.chosen(rows2, { inc = {}, out = {} }, now, window, reg2, home)) do table.insert(out, repo.n) end
	return table.concat(out, ",")
end
check("folders rows stay at any age; None hides its sphere's cards; a deeper sphere's own rule wins",
	chosen2("7") == "cuts,old,kept,elsewhere")
check("Settings Off still stops folders rows", chosen2("off") == "")
check("sphere_of takes the closest folder", (RP.sphere_of(reg2, home .. "/ops/keep/a", home) :: any).name == "deep"
	and RP.sphere_of(reg2, "/nowhere", home) == nil)
local tmp_reg = Spheres.read([[{"version":2,"spheres":[{"name":"scratch","projects_folder":"/tmp/work","discover":"none"}]}]], home)
check("None matches a scanned /private/tmp path to a /tmp folder",
	#(RP.chosen({ { n = "r", c = "/private/tmp/work/r", t = now } }, { inc = {}, out = {} }, now, "7", tmp_reg, home)) == 0)

T.done()
