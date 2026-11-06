--!nonstrict
local NewAgent = require("../lib/new_agent")
local Route = require("../lib/route")
local sample = require("./samples/model")
local failures = 0
local function check(name, ok)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end

local ctx = { list = { agents = {}, places = {
	{ name = "Alpha", cwd = "/work/alpha" },
	{ name = "Beta", cwd = "/work/beta" },
	{ name = "Gamma", cwd = "/work/gamma" },
} }, now = 1000, past = {
	["/work/beta"] = { { file = "/sessions/b", title = "old work", at = 900 } },
} }
local projects = NewAgent.projects(ctx)
check("past activity sorts before inactive projects", #projects == 3 and projects[1].name == "Beta")
check("equal activity sorts by name", projects[2].name == "Alpha" and projects[3].name == "Gamma")
check("project keeps past context", projects[1].past == ctx.past["/work/beta"])
check("name filter ignores case", #NewAgent.rows(ctx, "ALPHA") == 1 and NewAgent.rows(ctx, "ALPHA")[1].name == "Alpha")
check("path filter ignores case", #NewAgent.rows(ctx, "/WORK/BETA") == 1 and not NewAgent.rows(ctx, "/WORK/BETA")[1].custom)
check("filter uses literal text", #NewAgent.rows(ctx, "a.*") == 0)
check("empty filter keeps every project", #NewAgent.rows(ctx, "") == 3)
check("unmatched name has no custom row", #NewAgent.rows(ctx, "elsewhere") == 0)
for _, cwd in { "/new/place", "~/new-place" } do
	local rows = NewAgent.rows(ctx, cwd)
	check("unmatched path offers one custom row: " .. cwd, #rows == 1 and rows[1].custom and rows[1].cwd == cwd)
end
check("matching path suppresses custom row", #NewAgent.rows(ctx, "/work") == 3 and not NewAgent.rows(ctx, "/work")[1].custom)
check("empty project has no context", NewAgent.project(ctx, "") == nil)
check("custom directory has context", NewAgent.project(ctx, "~/new-place").name == "new-place")
check("known project has real context", NewAgent.project(ctx, "/work/beta").past[1].file == "/sessions/b")
check("cursor stops at first", NewAgent.clamp(-3, 3) == 1)
check("cursor stops at last", NewAgent.clamp(9, 3) == 3)
check("cursor stays within rows", NewAgent.clamp(2, 3) == 2)
check("empty rows keep cursor one", NewAgent.clamp(9, 0) == 1)
local sheet = NewAgent.create(ctx, "/work/alpha")
local extra = Route.extra(sheet)
check("selection seeds step one", extra.step == 1 and sheet.sel == 2)
check("create allocates separate buffers", extra.filter ~= extra.form.prompt)
extra.form.prompt.text = "keep this"
extra.filter.text = "beta"
NewAgent.select(sheet, ctx, "/work/beta")
check("select enters step two with directory", extra.step == 2 and extra.form.cwd == "/work/beta")
check("select keeps message", extra.form.prompt.text == "keep this")
NewAgent.back(sheet, ctx)
check("back clears filter and selects current project", extra.step == 1 and extra.filter.text == "" and sheet.sel == 1)
check("back keeps message", extra.form.prompt.text == "keep this")
check("direct directory opens step two", Route.extra(NewAgent.create(ctx, "/work/alpha", true)).step == 2)
check("empty direct directory opens step one", Route.extra(NewAgent.create(ctx, "", true)).step == 1)
check("no directory selects first project", NewAgent.create(ctx).sel == 1)
NewAgent.select(sheet, ctx, "~/new-place")
NewAgent.back(sheet, ctx)
check("custom path back selects first existing row", sheet.sel == 1 and extra.form.cwd == "~/new-place")
extra.pending = "start-id"
NewAgent.select(sheet, ctx, "/work/alpha")
check("pending start keeps its directory", extra.form.cwd == "~/new-place")
extra.step = 2
NewAgent.back(sheet, ctx)
check("pending start cannot go back", extra.step == 2)
check("missing list has no project rows", #NewAgent.projects({ now = 1000 }) == 0)
local live = NewAgent.projects({ list = sample.list, now = sample.now })
local ordered = true
for i = 2, #live do ordered = ordered and live[i - 1].last >= live[i].last end
check("live projects sort by latest agent activity", #live > 0 and ordered)
if failures > 0 then error(tostring(failures) .. " new-agent checks failed") end
