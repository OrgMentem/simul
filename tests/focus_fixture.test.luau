--!nonstrict
local fixture = require("../prototype/fixture")
local values = {}
local env = {AGENT_RADAR_FIXTURE="1", AGENT_RADAR_FIXTURE_SCENARIO="focus", AGENT_RADAR_FIXTURE_EXPORT="1"}
local api = {
	getenv=function(k) return env[k] end,
	kv={get=function(k) return values[k] end,set=function(k,v) values[k]=v end},
	fs={exists=function(path) return path == "/tmp/focus-fixture/state/bin/sketchybar" end},
}
getfenv(fixture.set).tern = api
assert(not fixture.export_ready(), "real run ignores the fixture export flag")
fixture.enabled = true
assert(not fixture.export_ready(), "no temp state: no export")
env.XDG_STATE_HOME = "/tmp/focus-fixture/state"
assert(fixture.export_ready())
assert(values.sketchybar == env.XDG_STATE_HOME .. "/bin/sketchybar")
assert(values.export_dir == env.XDG_STATE_HOME .. "/agent-radar")
local agents = fixture.agents(100)
assert(#agents == 17)
local linked = false
for _, a in agents do
	if a.pane == 9502 then linked = a.home == "/Users/fixture/@dev/radar-kit" and a.cwd == "/Users/fixture/.omp/wt/radar-kit-focus" end
end
assert(linked)
assert(fixture.sessions()[2].cwds[1] == "/Users/fixture/@pim/notes")
print("ok   focus scenario: 17 agents, linked worktree, sessions, export safety and sandbox bar override")
