--!nonstrict
-- Run with: luau tests/focus_default.test.luau
-- In-memory areas file only; no host filesystem or runtime API.
local B = require("../lib/areas_editor")
local Store = require("../lib/areas_file")
local areas_file = [[{"version":1,"owner":"tools","areas":[
 {"name":"dev","paths":["~/@dev"]},
 {"name":"pim","paths":["~/@pim"]},
 {"name":"set","paths":["~/@set"],"projects_folder":false},
 {"name":"home","paths":["~"]},
 {"name":"root","paths":["/"]}
],"editors":{"agent-radar":{"seeded":1,"last":"pim"}}}]]
local path = "/tmp/focus-default/agent-areas/areas.json"
B.use({
 getenv = function(k) return ({HOME="/Users/fixture", XDG_CONFIG_HOME="/tmp/focus-default"})[k] end,
 fs = { exists=function(p) return p == path end, read=function(p) assert(p == path); return areas_file end },
 now=function() return 0 end, run=function() error("must not write") end, plugin_dir=".",
})
Store.reset()
local failures = 0
local function check(name, ok)
 if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
local function ctx(view, on)
 return {ui={}, settings={domain_focus=on, actions={}}, now=0,
  list={agents={}, places={}, background={}, focus={view=view}}, focus_view={kind="follow",areas=view}}
end
local function resolve(c)
 return B.resolve(c, {filter={text="My project"}})
end
for _, case in {
 {"single", {"dev"}, true, "dev"},
 {"projects_folder false", {"set"}, true, "pim"},
 {"one usable projects folder", {"dev", "set"}, true, "dev"},
 {"home unusable", {"home"}, true, "pim"},
 {"root unusable", {"root"}, true, "pim"},
 {"multiple", {"dev", "pim"}, true, "pim"},
 {"nil", nil, true, "pim"},
 {"off", {"dev"}, false, "pim"},
} do
 local c = ctx(case[2], case[3])
 B.begin(c.ui, c)
 check(case[1], resolve(c).area.name == case[4])
end
local c = ctx({"dev"}, true)
B.begin(c.ui, c)
check("single area path", resolve(c).cwd == "~/@dev/my-project")
c.focus_view.areas = {"pim"}
check("mode change preserves entry default", resolve(c).area.name == "dev")
B.next_area(c, 1)
check("manual selection wins", resolve(c).area.name == "pim")
c.focus_view.areas = {"dev"}
check("mode change preserves manual selection", resolve(c).area.name == "pim")
B.begin(c.ui, c)
check("next entry uses current mode", resolve(c).area.name == "dev")
local typed = {filter={text="/tmp/typed-project"}}
check("explicit path wins", B.resolve(c, typed).cwd == "/tmp/typed-project")
c.focus_view.areas = {"pim"}
check("mode change preserves typed path", B.resolve(c, typed).cwd == "/tmp/typed-project" and typed.filter.text == "/tmp/typed-project")

-- Areas file maintenance must retain the project hidden by Work.
c = ctx({"dev"}, true)
c.raw_list = {agents={}, background={}, places={
 {name="alpha", cwd="/Users/fixture/@dev/alpha", session=1},
 {name="notes", cwd="/Users/fixture/@pim/notes", session=2},
}}
local projects = B.projects(c)
local hidden = false
for _, p in projects do if p.name == "notes" then hidden = true end end
check("Areas projects retains hidden project", hidden)
check("Areas held retains hidden project", table.find(B.held(c, "~/@pim"), "notes") ~= nil)
local result = B.check(c, "^~/@dev$", {folders={{path="/Users/fixture/@dev",depth=1,repo=false}},cut=false})
check("pattern check reports hidden project outside pattern", result.ok and table.find(result.outside, "notes") ~= nil)
assert(failures == 0, tostring(failures) .. " focus default failures")
