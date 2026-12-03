--!strict
local OmpAgent = require("../lib/omp_agent")
local T = require("./helpers/check")

local home = "/home/with space"
local root = home .. "/.omp"
local default = root .. "/agent"
local named = root .. "/profiles/work-1.dev/agent"
local path_override = "/elsewhere/agent"

local function resolve(overrides: { [string]: string }): string?
	local dir = OmpAgent.dir(function(key)
		return if key == "HOME" then home else overrides[key]
	end)
	return dir
end

T.check("the default agent folder needs no profile or override", resolve({}) == default)
T.check("empty values select the default agent folder", resolve({ OMP_PROFILE = "", PI_CODING_AGENT_DIR = "" }) == default)
T.check("a named profile takes precedence over the alias and the agent-dir override",
	resolve({ OMP_PROFILE = "\u{00A0}\twork-1.dev\n\u{FEFF}", PI_PROFILE = "other", PI_CODING_AGENT_DIR = path_override }) == named)
T.check("the legacy name applies when OMP_PROFILE is absent", resolve({ PI_PROFILE = "work-1.dev" }) == named)
T.check("whitespace in OMP_PROFILE suppresses the legacy name",
	resolve({ OMP_PROFILE = " \t\n", PI_PROFILE = "work-1.dev", PI_CODING_AGENT_DIR = path_override }) == path_override)
T.check("the default profile does not inherit a parent's named folder",
	resolve({ PI_CONFIG_DIR = "./.omp", OMP_PROFILE = "default", PI_PROFILE = "work-1.dev", PI_CODING_AGENT_DIR = named }) == default)
T.check("the config root can move", resolve({ PI_CONFIG_DIR = ".custom", OMP_PROFILE = "work-1.dev" }) == home .. "/.custom/profiles/work-1.dev/agent")
T.check("a literal tilde is relative to cwd", resolve({ PWD = "/here", PI_CODING_AGENT_DIR = "~/my-agent" }) == "/here/~/my-agent")
local xdg = "/xdg/omp/profiles/work-1.dev"
local function sessions(overrides: { [string]: string }, present: string): string?
	return OmpAgent.sessions(function(key)
		if key == "HOME" then return home end
		if key == "XDG_DATA_HOME" then return "/xdg" end
		return overrides[key]
	end, function(path) return path == present end)
end
T.check("a migrated named profile uses its XDG session store", sessions({ OMP_PROFILE = "work-1.dev" }, xdg) == xdg .. "/sessions")
T.check("the XDG base alone does not migrate a named profile", sessions({ OMP_PROFILE = "work-1.dev" }, "/xdg/omp") == named .. "/sessions")
T.check("an explicit agent folder has its own session store", sessions({ PI_CODING_AGENT_DIR = path_override }, "/xdg/omp") == path_override .. "/sessions")
local limit = string.rep("a", 64)
T.check("a name can have 64 characters", resolve({ OMP_PROFILE = limit }) == root .. "/profiles/" .. limit .. "/agent")
for _, name in { ".", "..", "work/other", "work.", "Work", "nul", "com0.ext", "lpt9.more", limit .. "a", "work\u{0085}" } do
	T.check("reject invalid profile " .. name, resolve({ OMP_PROFILE = name, PI_CODING_AGENT_DIR = path_override }) == nil)
end
T.done()
