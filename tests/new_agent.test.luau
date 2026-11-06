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
for _, direction in { -1, 1 } do
	check("grid cursor moves one card " .. direction, NewAgent.move(2, direction, 4) == 2 + direction)
end
check("grid cursor stays at either edge", NewAgent.move(1, -1, 4) == 1 and NewAgent.move(4, 1, 4) == 4)
check("empty grid cursor stays one", NewAgent.move(1, 1, 0) == 1)
local timing = NewAgent.create(ctx, "/work/alpha", true)
timing.form.prompt.text = "x"
check("press with text never goes back", not NewAgent.backspace(timing, 1000))
timing.form.prompt.text = ""
local held = false
for ms = 1050, 2000, 50 do held = held or NewAgent.backspace(timing, ms) end
check("held backspace never goes back through and after the final character", not held)
check("fresh press after 500ms goes back", NewAgent.backspace(timing, 2500))
check("repeat after fresh press does not go back", not NewAgent.backspace(timing, 2550))
local options_ctx = table.clone(ctx)
options_ctx.model_roles = { default = "provider/main:max", slow = "provider/slow:max", smol = "provider/small" }
local chosen = NewAgent.create(options_ctx, "/work/alpha", true)
check("new form uses omp defaults", not chosen.options.worktree and chosen.options.model == "default" and chosen.options.thinking == "auto")
NewAgent.option(chosen, "worktree")
check("worktree toggles on", chosen.options.worktree)
NewAgent.option(chosen, "worktree")
check("worktree toggles off", not chosen.options.worktree)
NewAgent.option(chosen, "model")
check("next model uses configured role", chosen.options.model == "slow" and NewAgent.options(chosen).model == "provider/slow:max")
NewAgent.option(chosen, "model")
check("model skips unset plan role", chosen.options.model == "smol")
NewAgent.option(chosen, "model")
check("model wraps to default without an explicit model", chosen.options.model == "default" and NewAgent.options(chosen).model == nil)
NewAgent.option(chosen, "model", -1)
check("previous model wraps", chosen.options.model == "smol")
local levels = {}
for _ = 1, 7 do NewAgent.option(chosen, "thinking"); table.insert(levels, chosen.options.thinking) end
check("every thinking choice cycles", table.concat(levels, ",") == "off,low,medium,high,xhigh,max,auto")
NewAgent.option(chosen, "thinking", -1)
check("previous thinking wraps", chosen.options.thinking == "max")
chosen.pending = "busy"
NewAgent.option(chosen, "worktree")
check("pending options cannot change", not chosen.options.worktree)
local reopened = NewAgent.create(options_ctx, "/work/alpha", true)
check("reopened form does not remember options", reopened.options.model == "default" and reopened.options.thinking == "auto")
local linked = table.clone(sample.list.agents[1])
linked.cwd = "/home/me/.omp/wt/ledger-app/quiet-pine"
linked.project = require("../radar").project(linked.cwd, function(dir) return dir == linked.cwd end)
local linked_projects = NewAgent.projects({ now = sample.now, list = { agents = { linked } } })
check("linked worktree groups by its folder name, not unknown", linked.project == "quiet-pine" and linked_projects[1].name == "quiet-pine")
if failures > 0 then error(tostring(failures) .. " new-agent checks failed") end
