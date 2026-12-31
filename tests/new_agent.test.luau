--!nonstrict
local NewAgent = require("../lib/new_agent")
local Route = require("../lib/route")
local TextEdit = require("../lib/textedit")
local sample = require("./samples/model")
local T = require("./helpers/check")
local check = T.check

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
check("filter uses literal text", #NewAgent.rows(ctx, "a.*") == 3 and NewAgent.carrying(ctx, "a.*"))
check("empty filter keeps every project", #NewAgent.rows(ctx, "") == 3)
check("unmatched name has no custom row: it is a message, so every project lists", #NewAgent.rows(ctx, "elsewhere") == 3 and not NewAgent.rows(ctx, "elsewhere")[1].custom)
for _, cwd in { "/new/place", "~/new-place" } do
	local rows = NewAgent.rows(ctx, cwd)
	check("unmatched path offers one custom row: " .. cwd, #rows == 1 and rows[1].custom and rows[1].cwd == cwd)
end
do
	local named = table.clone(ctx)
	named.settings = { display_names = { Alpha = "/new/place" } }
	local path = NewAgent.rows(named, "/new/place")
	check("a display name cannot redirect a typed path", #path == 1 and path[1].custom and path[1].cwd == "/new/place")
	local label = NewAgent.rows(named, "place")
	check("a plain search still selects the named project", #label == 1 and label[1].cwd == "/work/alpha")
end
do
	local rows = NewAgent.rows(ctx, "/work")
	check("a typed folder over projects keeps them first and offers itself last", #rows == 4 and not rows[1].custom and rows[4].custom and rows[4].cwd == "/work")
	local half = NewAgent.rows(ctx, "/")
	check("a lone / is no folder: no card for it", #half == 3 and not half[3].custom)
end
do
	-- Each sphere's projects folder is a project in the form, ranked like one.
	local spheres = '{"version":2,"spheres":[{"name":"dev","projects_folder":"~/work"},{"name":"pim","projects_folder":"~/personal"},{"name":"oss","projects_folder":"~/work"}]}'
	local list = { agents = {}, places = {
		{ name = "alpha", cwd = "/home/me/work/alpha" },
		{ name = "personal", cwd = "/home/me/personal" },
	}, focus_spheres_file = spheres, focus_home = "/home/me" }
	local roots = { list = list, now = 1000, past = {
		["/home/me/work"] = { { file = "/sessions/w", title = "sphere chores", at = 990 } },
	} }
	local rows = NewAgent.rows(roots, "")
	check("a sphere folder with sessions ranks by them, once though two spheres share it",
		#rows == 3 and rows[1].cwd == "/home/me/work" and rows[1].name == "work" and rows[1].past[1].file == "/sessions/w")
	check("a sphere folder a project already holds is not listed twice", rows[2].name == "alpha" and rows[3].name == "personal")
	check("a typed ~ path picks the sphere folder first", NewAgent.rows(roots, "~/work")[1].cwd == "/home/me/work" and not NewAgent.rows(roots, "~/work")[1].custom)
	local full = NewAgent.rows(roots, "/home/me/work/")
	check("its full path too, with no extra card", #full == 2 and full[1].cwd == "/home/me/work" and not full[2].custom)
	roots.past = {}
	check("with no sessions it ranks last", NewAgent.rows(roots, "")[3].cwd == "/home/me/work")
	local focused = table.clone(roots)
	focused.raw_list = list
	focused.list = { agents = {}, places = { { name = "personal", cwd = "/home/me/personal" } } }
	focused.focus_view = { kind = "follow", spheres = { "pim" } }
	local shown = NewAgent.rows(focused, "")
	check("a Focus hides the folder of a sphere it hides", #shown == 1 and shown[1].name == "personal")
	local found = NewAgent.rows(focused, "wor")
	check("a search finds it anyway", #found == 1 and found[1].cwd == "/home/me/work")
	check("a message never names a sphere folder", NewAgent.named(roots, "tidy the work queue") == nil)
	local home = NewAgent.rows(roots, "~")
	check("~ offers the home folder first", home[1].custom and home[1].cwd == "~")
	local alias = table.clone(roots)
	alias.list = table.clone(list)
	alias.list.places = { { name = "w", cwd = "/tmp/w" } }
	alias.list.focus_spheres_file = '{"version":2,"spheres":[{"name":"t","projects_folder":"/private/tmp/w"}]}'
	check("/private/tmp and /tmp are one folder: one card", #NewAgent.rows(alias, "") == 1)
	local slash = table.clone(roots)
	slash.list = { agents = {}, places = {}, focus_spheres_file = '{"version":2,"spheres":[{"name":"all","projects_folder":"/"}]}' }
	local top = NewAgent.rows(slash, "/")
	check("a sphere whose folder is / lists it", #top == 1 and top[1].cwd == "/" and not top[1].custom)
	-- A hidden project in a sphere's folder stays that project, not a bare card.
	local held = table.clone(focused)
	held.raw_list = { agents = {}, places = { { name = "work", cwd = "/home/me/work" }, { name = "personal", cwd = "/home/me/personal" } },
		focus_spheres_file = spheres, focus_home = "/home/me" }
	held.list = { agents = {}, places = { { name = "personal", cwd = "/home/me/personal" } }, focus_spheres_file = spheres, focus_home = "/home/me" }
	held.focus_folders = { ["/home/me/work"] = { "dev" } }
	local listed = NewAgent.rows(held, "")
	check("a Focus that hides the project in a sphere folder adds no bare card", #listed == 1 and listed[1].name == "personal")
	local sought = NewAgent.rows(held, "work")
	check("a search finds the real project there", #sought == 1 and not sought[1].sphere_folder)
	local repo = table.clone(focused)
	repo.raw_repo_projects = { { n = "work", c = "/home/me/work" } }
	local function shows_work(rows) for _, p in rows do if p.cwd == "/home/me/work" then return true end end return false end
	check("a hidden chosen repository keeps its folder: no bare card, also in a search", not shows_work(NewAgent.rows(repo, "")) and not shows_work(NewAgent.rows(repo, "wor")))
end
check("empty project has no context", NewAgent.project(ctx, "") == nil)
check("custom directory has context", NewAgent.project(ctx, "~/new-place").name == "new-place")
check("known project has real context", NewAgent.project(ctx, "/work/beta").past[1].file == "/sessions/b")
check("cursor stops at first", NewAgent.clamp(-3, 3) == 1)
check("cursor stops at last", NewAgent.clamp(9, 3) == 3)
check("cursor stays within rows", NewAgent.clamp(2, 3) == 2)
check("empty rows keep cursor one", NewAgent.clamp(9, 0) == 1)
local sheet = NewAgent.create(ctx, "/work/alpha")
local extra = Route.extra(sheet)
do
	local open = table.clone(ctx)
	open.ui = { sheet = sheet }
	check("the project the form opened on is the first card, under the cursor", extra.step == 1 and sheet.sel == 1 and NewAgent.rows(open, "")[1].cwd == "/work/alpha")
end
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
do
	-- A form opened at step 2 leaves on ‹ and puts back what it closed.
	local shown = function() return true end
	local page = { name = "alpha", confirm = "1.2", back_at = "checks" }
	local ui = { view = "projects", page = page, layer_edit = "health" }
	local direct = NewAgent.create(ctx, "/work/alpha", true, "fix it")
	Route.extra(direct).origin = NewAgent.origin(ui)
	ui.page, ui.layer_edit = nil, nil
	check("a form opened at step 2 leaves on back", NewAgent.leaves(direct))
	check("its back names the layer it came from", NewAgent.back_label(direct) == "Back to the layer")
	TextEdit.set(Route.extra(direct).form.prompt, "fix it, and the tests")
	check("a message you changed goes to the project list with it", not NewAgent.leaves(direct) and NewAgent.back_label(direct) == "Back to the projects")
	TextEdit.set(Route.extra(direct).form.prompt, "")
	check("an empty message leaves", NewAgent.leaves(direct))
	TextEdit.set(Route.extra(direct).form.prompt, "fix it")
	Route.extra(direct).pending = "start-id"
	check("nothing leaves while a start is on its way", not NewAgent.leaves(direct))
	Route.extra(direct).pending = nil
	local reveal = NewAgent.restore(ui, direct, shown)
	check("leaving puts the page and the layer sheet back, at the section it started from",
		ui.page == page and ui.layer_edit == "health" and reveal == "main.app.body.pg.scroll.cols.main.checks")
	check("the page's pending confirmation is gone", page.confirm == nil and page.back_at == nil)
	check("a second restore puts nothing back", (function()
		ui.page = nil
		return NewAgent.restore(ui, direct, shown) == nil and ui.page == nil
	end)())
	local hidden = NewAgent.create(ctx, "/work/alpha", true)
	local origin = NewAgent.origin({ view = "projects", page = { name = "alpha" } })
	origin.page_cwd = "/work/alpha"
	Route.extra(hidden).origin = origin
	local focused = { view = "projects" }
	check("a page whose project left the list stays closed", NewAgent.restore(focused, hidden, function() return false end) == nil and focused.page == nil)
	local launcher = NewAgent.create(ctx, "/work/alpha")
	Route.extra(launcher).origin = NewAgent.origin({ view = "projects", page = page })
	NewAgent.select(launcher, ctx, "/work/beta")
	check("a form opened at step 1 goes back to its list", not NewAgent.leaves(launcher) and NewAgent.back_label(launcher) == "Back to the projects")
	local other = { view = "agents" }
	check("another view keeps its own state", NewAgent.restore(other, launcher, shown) == nil and other.page == nil)
end
check("missing list has no project rows", #NewAgent.projects({ now = 1000 }) == 0)
do
	-- Three starts in two days outweigh one ten minutes ago (each counts less by e every two days).
	local day = 86400
	local now = 10 * day
	local starts = { list = { agents = {}, places = { { name = "Often", cwd = "/work/often" }, { name = "Lately", cwd = "/work/lately" } } }, now = now, past = {
		["/work/often"] = { { file = "/s/1", title = "", at = now - day }, { file = "/s/2", title = "", at = now - 1.5 * day }, { file = "/s/3", title = "", at = now - 2 * day } },
		["/work/lately"] = { { file = "/s/4", title = "", at = now - 600 } },
	} }
	local order = NewAgent.projects(starts)
	check("a project started three times in two days leads one started once, ten minutes ago", order[1].name == "Often" and order[2].name == "Lately")
	starts.settings = { pins = { Lately = true } }
	check("a pinned project leads step 1", NewAgent.rows(starts, "")[1].name == "Lately")
end
do
	local named = NewAgent.create(ctx)
	local extra = Route.extra(named)
	TextEdit.set(extra.filter, "fix the gamma tests")
	local rows = NewAgent.rows(ctx, extra.filter.text)
	check("a message that names a project as a word lists it first", #rows == 3 and rows[1].name == "Gamma" and NewAgent.named(ctx, extra.filter.text).name == "Gamma")
	check("and ⏎ may take it there with no arrow", NewAgent.may_pick(named, ctx) and not NewAgent.first_arrow(named, ctx))
	TextEdit.set(extra.filter, "fix the gammaray tests")
	check("a name inside a longer word names nothing", NewAgent.named(ctx, extra.filter.text) == nil and not NewAgent.may_pick(named, ctx))
	TextEdit.set(extra.filter, "move alpha into gamma")
	check("a message that names two projects picks neither", NewAgent.named(ctx, extra.filter.text) == nil and not NewAgent.may_pick(named, ctx))
end
do
	-- A Focus hides Alder: the list leaves it out, a search finds it after the projects in view.
	local focused = { list = { agents = {}, places = { { name = "Alpha", cwd = "/work/alpha" }, { name = "Albatross", cwd = "/work/albatross" } } },
		raw_list = { agents = {}, places = { { name = "Alpha", cwd = "/work/alpha" }, { name = "Albatross", cwd = "/work/albatross" }, { name = "Alder", cwd = "/work/alder" } } }, now = 1000 }
	check("a Focus keeps its hidden projects out of the list", #NewAgent.rows(focused, "") == 2)
	local found = NewAgent.rows(focused, "al")
	check("a search finds a hidden project after those in view", #found == 3 and found[3].name == "Alder")
	check("a hidden project's name is a search, not a message", not NewAgent.carrying(focused, "alder"))
	check("a hidden project keeps its context", not NewAgent.project(focused, "/work/alder").custom)
	check("a message naming one project in view and one hidden picks the one in view", NewAgent.named(focused, "move alpha into alder").name == "Alpha")
	check("a message naming only a hidden project picks it", NewAgent.named(focused, "tidy alder") ~= nil and NewAgent.named(focused, "tidy alder").name == "Alder")
end
do
	-- A search lists the name that starts with it, then a word that does, then any name that holds it.
	local search = { list = { agents = {}, places = {
		{ name = "replugged", cwd = "/work/replugged" },
		{ name = "tern-plugins", cwd = "/work/tern-plugins" },
		{ name = "plugkit", cwd = "/work/plugkit" },
	} }, now = 1000 }
	local found = NewAgent.rows(search, "plug")
	check("a search orders by how well the name matches", #found == 3 and found[1].name == "plugkit" and found[2].name == "tern-plugins" and found[3].name == "replugged")
	check("a word with no slash does not match folders", NewAgent.carrying(search, "work") and #NewAgent.rows(search, "/work") == 4)
end
do
	-- The pick each start records (lib/new_picks.luau): how the list was used and where the card sat.
	local function picked(query, cwd)
		local sheet = NewAgent.create(ctx)
		TextEdit.set(Route.extra(sheet).filter, query)
		NewAgent.select(sheet, ctx, cwd)
		return Route.extra(sheet).pick
	end
	local list = picked("", "/work/gamma")
	check("a pick from the list records its card's place", list.how == "list" and list.rank == 3 and list.of == 3)
	local named = picked("fix the gamma tests", "/work/gamma")
	check("a pick a message named records named, first", named.how == "named" and named.rank == 1)
	check("a searched pick records search", picked("gam", "/work/gamma").how == "search")
	check("a typed folder records path", picked("/new/place", "/new/place").how == "path")
	check("a project's plus records direct", Route.extra(NewAgent.create(ctx, "/work/alpha", true)).pick.how == "direct")
	local Picks = require("../lib/new_picks")
	check("the picks file keeps its newest lines", Picks.append("a\nb\nc\n", "d", 3) == "b\nc\nd\n" and Picks.append("", "a", 3) == "a\n")
end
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
check("next model follows omp's cycle order and starts on the role by name", chosen.options.model == "smol" and NewAgent.options(chosen).model == "smol")
NewAgent.option(chosen, "model")
check("model skips default, already first, then the next role", chosen.options.model == "slow")
NewAgent.option(chosen, "model")
check("model wraps to default without an explicit model", chosen.options.model == "default" and NewAgent.options(chosen).model == nil)
NewAgent.option(chosen, "model", -1)
check("previous model wraps", chosen.options.model == "slow")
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
linked.cwd = "/home/fixture/.omp/wt/ledger-app/quiet-pine"
linked.project = require("../lib/simul").project(linked.cwd, function(dir) return dir == linked.cwd end)
local linked_projects = NewAgent.projects({ now = sample.now, list = { agents = { linked } } })
check("linked worktree groups by its folder name, not unknown", linked.project == "quiet-pine" and linked_projects[1].name == "quiet-pine")
-- A message typed into the search (carry-over): text that names no project and
-- is not a path is kept, lists every project and goes with the pick.
check("a plain name that matches is a filter, not a message", not NewAgent.carrying(ctx, "alpha") and not NewAgent.carrying(ctx, "ALP"))
check("a folder path never carries", not NewAgent.carrying(ctx, "/new/place") and not NewAgent.carrying(ctx, "~/new-place"))
check("empty and blank text never carry", not NewAgent.carrying(ctx, "") and not NewAgent.carrying(ctx, "   "))
check("a sentence that names no project carries", NewAgent.carrying(ctx, "fix the flaky test"))
check("a path that names no project is one custom row, not every project", #NewAgent.rows(ctx, "/nowhere") == 1)
do
	local sheet = NewAgent.create(ctx)
	local extra = Route.extra(sheet)
	TextEdit.set(extra.filter, "  fix the flaky test ")
	check("a carried message has no cursor until an arrow chose a project", not NewAgent.may_pick(sheet, ctx) and NewAgent.cursor(sheet, ctx, NewAgent.rows(ctx, extra.filter.text)) == 0)
	check("the first arrow only chooses the newest project", NewAgent.first_arrow(sheet, ctx) and sheet.sel == 1 and extra.moved == extra.filter.text)
	check("then the cursor shows and the pick is allowed", NewAgent.may_pick(sheet, ctx) and NewAgent.cursor(sheet, ctx, NewAgent.rows(ctx, extra.filter.text)) == 1)
	check("a second arrow is the arrow's own", not NewAgent.first_arrow(sheet, ctx))
	TextEdit.set(extra.filter, "fix the flaky test!")
	check("a changed message needs a new arrow", not NewAgent.may_pick(sheet, ctx))
	NewAgent.first_arrow(sheet, ctx)
	NewAgent.select(sheet, ctx, "/work/beta")
	check("the pick moves the text into the message", extra.step == 2 and extra.form.prompt.text == "fix the flaky test!" and extra.filter.text == "")
	NewAgent.back(sheet, ctx)
	TextEdit.set(extra.filter, "and add a test")
	NewAgent.select(sheet, ctx, "/work/alpha")
	check("a second message is added on a new line", extra.form.prompt.text == "fix the flaky test!\nand add a test")
	local plain = NewAgent.create(ctx)
	TextEdit.set(Route.extra(plain).filter, "alp")
	check("a filter that matches needs no arrow", NewAgent.may_pick(plain, ctx) and NewAgent.cursor(plain, ctx, NewAgent.rows(ctx, "alp")) == 1)
	NewAgent.select(plain, ctx, "/work/alpha")
	check("a filter is not carried into the message", Route.extra(plain).form.prompt.text == "")
end

-- New project: the search becomes the name; the pick is a folder the start makes.
do
	local sheet = NewAgent.create(ctx)
	local extra = Route.extra(sheet)
	TextEdit.set(extra.filter, "fix the flaky test")
	NewAgent.begin_name(sheet, ctx)
	check("new project: the carried text goes to the message and the search is the name", extra.naming == true and extra.searching == true and extra.filter.text == "" and extra.form.prompt.text == "fix the flaky test")
	check("new project: an empty name goes nowhere", not NewAgent.finish_name(sheet, "~/@work") and extra.step == 1 and extra.naming == true)
	TextEdit.set(extra.filter, " Demo  App! ")
	check("new project: the name makes step two in the slug under the root", NewAgent.finish_name(sheet, "~/@work") and extra.step == 2 and extra.form.cwd == "~/@work/demo-app" and extra.naming == nil)
	local fresh = extra.form.fresh
	check("new project: the form remembers what it is, the name as typed and git on", fresh ~= nil and fresh.kind == "project" and fresh.name == "Demo  App!" and fresh.git == true and fresh.cwd == "~/@work/demo-app")
	check("new project: the message is kept", extra.form.prompt.text == "fix the flaky test")
	NewAgent.option(sheet, "git")
	check("new project: the git pill turns git init off", extra.form.fresh.git == false)
	NewAgent.option(sheet, "git")
	check("new project: and on again", extra.form.fresh.git == true)
	local outcome = Route.outcome(sheet, ctx.list)
	check("new project: the start asks the window to make the folder with git", outcome ~= nil and outcome.payload.cwd == "~/@work/demo-app" and outcome.payload.make ~= nil and outcome.payload.make.git == true)
	extra.bx_folder, extra.bx_base = "~/one-project", nil
	NewAgent.back(sheet, ctx)
	check("new project: back returns to the name as typed, git forgotten with the folder", extra.step == 1 and extra.naming == true and extra.searching == true and extra.filter.text == "Demo  App!" and extra.form.fresh == nil)
	check("Back to the name step cannot launch in a folder the picker no longer shows", not extra.bx_folder)
	TextEdit.set(extra.filter, "~/work/Client Site/")
	NewAgent.finish_name(sheet, "~/@work")
	check("new project: a path is that folder, whatever the root", extra.form.cwd == "~/work/Client Site" and extra.form.fresh.cwd == "~/work/Client Site")
	NewAgent.back(sheet, ctx)
	extra.bx_folder, extra.bx_base = "/tmp/previous-projects", "previous"
	NewAgent.end_name(sheet)
	check("new project: back from the name is the list, the message kept", extra.naming == nil and extra.step == 1 and extra.filter.text == "" and extra.form.prompt.text == "fix the flaky test" and extra.searching == false)
	TextEdit.set(extra.filter, "x")
	NewAgent.begin_name(sheet, ctx)
	check("new project: the carry runs again from the list", extra.naming == true and extra.form.prompt.text == "fix the flaky test\nx")
	check("the next project cannot use the one-project folder or sphere from the last name step", not extra.bx_folder and not extra.bx_base)
	local pending = NewAgent.create(ctx)
	Route.extra(pending).pending = "id"
	NewAgent.begin_name(pending, ctx)
	check("new project: a pending start cannot begin one", Route.extra(pending).naming == nil)
end

-- Temp: straight to step two in a throwaway folder, no project and no git.
do
	local sheet = NewAgent.create(ctx)
	local extra = Route.extra(sheet)
	TextEdit.set(extra.filter, "sketch the importer")
	NewAgent.begin_temp(sheet, ctx, "1109-142507")
	local fresh = extra.form.fresh
	check("temp: step two in $TMPDIR/omp-scratch/<stamp>", extra.step == 2 and extra.form.cwd == "$TMPDIR/omp-scratch/1109-142507" and fresh.kind == "temp" and fresh.git == false)
	check("temp: the carried text is the message", extra.form.prompt.text == "sketch the importer" and extra.filter.text == "")
	NewAgent.option(sheet, "git")
	check("temp: the git pill does nothing", extra.form.fresh.git == false)
	local outcome = Route.outcome(sheet, ctx.list)
	check("temp: the start asks the window for a new folder for the stamp, without git", outcome ~= nil and outcome.payload.make ~= nil and outcome.payload.make.git == false and outcome.payload.make.temp == "1109-142507")
	local first_folder = extra.form.cwd
	for _ = 1, 3 do
		check("temp: a retry of the same start keeps the folder", Route.outcome(sheet, ctx.list).payload.cwd == first_folder)
	end
	NewAgent.back(sheet, ctx)
	NewAgent.begin_temp(sheet, ctx, "1109-142507-0abc02")
	check("temp: a new tap is a new folder", extra.form.cwd ~= first_folder and extra.form.cwd == "$TMPDIR/omp-scratch/1109-142507-0abc02" and Route.outcome(sheet, ctx.list).payload.make.temp == "1109-142507-0abc02")
	NewAgent.back(sheet, ctx)
	check("temp: back is the list, the message kept", extra.step == 1 and extra.naming == nil and extra.form.fresh == nil and extra.form.prompt.text == "sketch the importer")
	NewAgent.select(sheet, ctx, "/work/beta")
	check("a project pick forgets the folder to make: the start makes nothing", extra.form.fresh == nil and Route.outcome(sheet, ctx.list).payload.make == nil)
end
-- A folder the start makes (a new project: a fresh `git init` repo has no commit; temp: no git)
-- cannot hold an omp worktree, so such a start never asks for one.
do
	local picked = NewAgent.create(ctx, "/work/alpha", true)
	NewAgent.option(picked, "worktree")
	check("a project's start can ask for a worktree", NewAgent.options(picked).worktree == true)
	for _, kind in { "project", "temp" } do
		local sheet = NewAgent.create(ctx)
		local extra = Route.extra(sheet)
		NewAgent.option(sheet, "worktree") -- not on step two yet: nothing
		extra.options.worktree = true -- chosen on a project's step two earlier in this form
		extra.form.prompt.text = "go"
		if kind == "project" then
			NewAgent.begin_name(sheet, ctx)
			TextEdit.set(extra.filter, "Demo")
			NewAgent.finish_name(sheet, "~/@work")
		else
			NewAgent.begin_temp(sheet, ctx, "1109-142507")
		end
		check("new " .. kind .. ": the start never requests a worktree, even if one was chosen before", NewAgent.options(sheet).worktree == false and Route.outcome(sheet, ctx.list).payload.options.worktree == false)
		extra.options.worktree = false
		NewAgent.option(sheet, "worktree")
		check("new " .. kind .. ": the worktree toggle is a no-op", extra.options.worktree == false and NewAgent.options(sheet).worktree == false)
		check("new " .. kind .. ": other options still change", (function()
			NewAgent.option(sheet, "thinking")
			return NewAgent.options(sheet).thinking == "off"
		end)())
	end
end

-- The cursor follows its project when the list sorts again while the sheet
-- is open: ⏎ (`new-next`) takes the project under it, not the row number.
do
	local function sorted(beta_at: number)
		return { list = { agents = {}, places = {
			{ name = "Alpha", cwd = "/work/alpha" },
			{ name = "Beta", cwd = "/work/beta" },
		} }, now = 1000, past = {
			["/work/alpha"] = { { file = "/sessions/a", title = "a", at = 800 } },
			["/work/beta"] = { { file = "/sessions/b", title = "b", at = beta_at } },
		} }
	end
	local before = sorted(700)
	local open = NewAgent.create(before)
	open.sel = NewAgent.move(open.sel, 1, #NewAgent.rows(before, ""))
	local rows = NewAgent.rows(before, "")
	check("re-sort: the arrow puts the cursor on Beta", rows[NewAgent.cursor(open, before, rows)].cwd == "/work/beta")
	local after = sorted(950)
	local now = NewAgent.rows(after, "")
	check("re-sort: the cursor stays on Beta when it sorts first", now[NewAgent.sync(open, now)].cwd == "/work/beta" and open.sel == 1)
	check("re-sort: an arrow moves on from Beta", now[NewAgent.move(open.sel, 1, #now)].cwd == "/work/alpha")
	local gone = NewAgent.rows(after, "alpha")
	check("re-sort: a project gone from the list leaves the cursor on a neighbour", NewAgent.sync(open, gone) == 1 and #gone == 1)
end

-- The open list keeps the order it drew: a start elsewhere moves no card,
-- and a project that comes later goes last. A new search or Back sorts again.
do
	local function at(ui: any, folders: { [string]: number })
		local places, past = {}, {}
		for name, when in folders do
			table.insert(places, { name = name, cwd = "/work/" .. name })
			past["/work/" .. name] = { { file = "/sessions/" .. name, title = name, at = when } }
		end
		return { list = { agents = {}, places = places }, now = 1000, past = past, ui = ui }
	end
	local function names(ctx: any, query: string): string
		local out = {}
		for _, project in NewAgent.rows(ctx, query) do table.insert(out, project.name) end
		return table.concat(out, " ")
	end
	local ui: any = {}
	local ctx: any = at(ui, { alpha = 800, beta = 700 })
	ui.sheet = NewAgent.create(ctx)
	NewAgent.keep_order(ui.sheet, NewAgent.rows(ctx, ""))
	ctx = at(ui, { alpha = 800, beta = 950, gamma = 990 })
	check("open list: a start moves no card and a new project goes last", names(ctx, "") == "alpha beta gamma", names(ctx, ""))
	NewAgent.keep_order(ui.sheet, NewAgent.rows(ctx, ""))
	NewAgent.keep_order(ui.sheet, NewAgent.rows(at(ui, { beta = 950 }), ""))
	check("open list: a project that comes back has its place", names(ctx, "") == "alpha beta gamma", names(ctx, ""))
	check("open list: a search sorts by today's starts", names(ctx, "a") == "alpha gamma beta", names(ctx, "a"))
	local places = NewAgent.keep_order(ui.sheet, NewAgent.rows(at(ui, { beta = 950, gamma = 990 }), ""))
	check("open list: a card keeps its key when the one before it leaves", table.concat(places, " ") == "2 3", table.concat(places, " "))
	local twins = at(ui, { alpha = 800 })
	table.insert(twins.list.places, { name = "alpha-far", cwd = "/work/alpha" })
	places = NewAgent.keep_order(ui.sheet, NewAgent.rows(twins, ""))
	check("open list: two projects of one path (another host's) have two keys", #places == 2 and places[1] ~= places[2], table.concat(places, " "))
	local TextEdit = require("../lib/textedit")
	local message = "fix the delta tests"
	TextEdit.set(ui.sheet.filter, message)
	NewAgent.keep_order(ui.sheet, NewAgent.rows(ctx, message))
	local more = at(ui, { alpha = 800, beta = 950, gamma = 990, delta = 100 })
	check("open list: a project the message names leads as soon as it is there", NewAgent.rows(more, message)[1].name == "delta", names(more, message))
	TextEdit.set(ui.sheet.filter, "")
	NewAgent.keep_order(ui.sheet, NewAgent.rows(at(ui, { alpha = 990, beta = 950, gamma = 800 }), ""))
	NewAgent.begin_name(ui.sheet, ctx)
	NewAgent.end_name(ui.sheet)
	check("open list: Back from a new project's name sorts again", names(ctx, "") == "gamma beta alpha", names(ctx, ""))
	NewAgent.select(ui.sheet, ctx, "/work/beta")
	NewAgent.back(ui.sheet, ctx)
	check("open list: Back sorts again, on the project", names(ctx, "") == "gamma beta alpha" and ui.sheet.sel == 2, names(ctx, ""))
end

-- A refresh that shows no projects leaves the cursor and its mark alone:
-- when the same list comes back, ⏎ still takes the project you chose.
do
	local ctx = { list = { agents = {}, places = {
		{ name = "Alpha", cwd = "/work/alpha" },
		{ name = "Beta", cwd = "/work/beta" },
	} }, now = 1000, past = {} }
	local open = NewAgent.create(ctx)
	local rows = NewAgent.rows(ctx, "")
	open.sel = NewAgent.move(open.sel, 1, #rows)
	local chosen = rows[NewAgent.cursor(open, ctx, rows)].cwd
	NewAgent.sync(open, {})
	check("empty refresh: the cursor stays on the second project", open.sel == 2, open.sel)
	check("empty refresh: the same list back keeps the chosen project", rows[NewAgent.cursor(open, ctx, rows)].cwd == chosen and chosen == rows[2].cwd)
end
T.done()
