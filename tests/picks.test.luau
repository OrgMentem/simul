-- Run with: luau tests/picks.test.luau
-- A role or an effort that goes to omp's extension as a file (lib/picks.luau).
local Picks = require("../lib/picks")
local Feed = require("../lib/feed")
local T = require("./helpers/check")
local check = T.check

local now = os.time()
local feed: any, wrote: { any }
local function fresh(extra: { [string]: any }?)
	feed = { schema = 1, writer = "tern-radar-feed", session_id = "s1", pid = 42, pane = 7, updated_at = now, model = "a/b", picks = {} }
	for k, v in extra or {} do feed[k] = v end
	wrote = {}
end
local api: any = {
	getenv = function(name: string): string? return if name == "HOME" then "/h" else nil end,
	fs = { read = function() return "feed" end, write = function(path: string, value: any) table.insert(wrote, { path = path, value = value }) end },
	json = { decode = function() return feed end, encode = function(value: any) return value end },
}

fresh()
local id = Picks.ask(api, 7, "s1", { role = "slow" }) :: string
local row = wrote[1]
check("a pick is one file in the folder of the omp that takes it", #wrote == 1 and string.find(row.path, Feed.dir(api) .. "/picks/42/", 1, true) == 1
	and string.match(row.path, "/%d+%-%d+%-" .. string.gsub(id, "%-", "%%-") .. "%.json$") ~= nil, row.path)
check("it names the session, the role and its end, which comes before the card gives up", row.value.session == "s1" and row.value.role == "slow" and row.value.effort == nil
	and row.value["until"] - row.value.at == Picks.UNTIL_S and Picks.UNTIL_S < require("../lib/role_switch").STEP_S)
check("the extension takes its id", #id <= 64 and string.match(id, "^[%w_-]+$") ~= nil, id)
check("the next one has another id", Picks.ask(api, 7, "s1", { effort = "low" }) ~= id and wrote[2].value.effort == "low")

check("no result yet", Picks.result(api, 7, "s1", id) == nil)
fresh({ picks = { { id = "other", at = now, error = "no" }, { id = id, at = now, model = "a/c", model_role = "slow", effort_configured = "max" } } })
local result: any = Picks.result(api, 7, "s1", id)
check("the result of this pick, not of another, with what it left", result.error == nil and result.model == "a/c" and result.role == "slow" and result.effort == "max")
fresh({ picks = { { id = id, at = now, error = "omp has no slow role" } } })
result = Picks.result(api, 7, "s1", id)
check("or why omp did not do it", result.error == "omp has no slow role")
fresh()
local write, failed = api.fs.write, nil :: any
api.fs.write = function() return { next = function(_, fn: any) failed = fn end } end
id = Picks.ask(api, 7, "s1", { role = "slow" }) :: string
check("a file under way is no failure", Picks.result(api, 7, "s1", id) == nil)
failed(nil, "disk full")
check("one that Tern could not write is, at once", (Picks.result(api, 7, "s1", id) :: any).error == "Simul could not write its request")
local first = Picks.ask(api, 7, "s1", { role = "slow" }) :: string
local fail_first = failed
local second = Picks.ask(api, 7, "s1", { role = "smol" }) :: string
fail_first(nil, "disk full")
failed(nil, "disk full")
check("two failures are both told", Picks.result(api, 7, "s1", first) ~= nil and Picks.result(api, 7, "s1", second) ~= nil)
api.fs.write = write
fresh({ picks = { { id = id, at = now, error = string.rep("é", 200) } } })
result = Picks.result(api, 7, "s1", id)
check("a long error stays an error, in whole characters", result.error == string.rep("é", 150))

for name, extra in {
	["an older extension"] = { picks = false }, ["a feed that is not fresh"] = { updated_at = now - 200 },
	["an omp in another pane on the same session"] = { pane = 8 }, ["a feed with no process"] = { pid = 0 },
	["an omp outside Tern"] = { pane = false },
} :: { [string]: any } do
	fresh(extra)
	check(name .. " takes none", Picks.ask(api, 7, "s1", { role = "slow" }) == nil and #wrote == 0)
end
fresh()
api.fs.write = function() error("disk full") end
check("nor does a full disk", Picks.ask(api, 7, "s1", { role = "slow" }) == nil)
T.done()
