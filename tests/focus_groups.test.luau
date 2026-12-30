--!nonstrict
-- Run with: luau tests/focus_groups.test.luau
-- Production grouping and paths through the same projection/cache as the roster.
local C = require("../lib/contracts")
local Spheres = require("../lib/spheres")
local Fake = require("./helpers/fake_ui")
local RP = require("../lib/repo_projects")
local Model = require("../lib/model")
local Projects = require("../lib/v_projects")
local Search = require("../lib/search")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local NOW = sample.now
local T = require("./helpers/check")
local check = T.check
local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for key, item in value do out[key] = copy(item) end
	return out
end
local function equal(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	for key, value in a do if not equal(value, b[key]) then return false end end
	for key in b do if a[key] == nil then return false end end
	return true
end
local REG = [[{"version":2,"spheres":[
{"name":"dev","projects_folder":"/work"},
{"name":"oss","projects_folder":"/work/shared","auto_adds":[{"kind":"folder","value":"/oss"}]},
{"name":"pim","projects_folder":"/personal"},
{"name":"empty","projects_folder":"/empty"}
],"placements":{"/work/by-hand":null}}]]
local function agent(pane, name, cwd, spheres)
	return { pane = pane, lane = "idle", state = "idle", since = NOW - 60,
		title = "agent " .. pane, project = name, cwd = cwd, spheres = spheres,
		seen = false, dismissed = false, alert = false }
end
local function fixture(view)
	local list = copy(sample.list)
	local reg = Spheres.read(REG, "/test")
	local function display(cwd, counterpart)
		return Spheres.display_names(Spheres.project_facts(cwd, counterpart, nil, reg), reg, reg.home)
	end
	list.agents = {
		agent(1, "shared", "/work/shared", display("/work/shared")),
		agent(2, "dev-only", "/work/one", { "dev" }),
		agent(3, "personal", "/personal/one", { "pim" }),
		agent(4, "scratch", "/scratch", {}),
		-- The folder looks local, but the poll says this agent is remote.
		agent(5, "remote", "/work/remote", {}),
		agent(6, "worktree", "/tmp/wt", display("/tmp/wt", "/work/shared")),
		agent(7, "union", "/oss/union", { "oss" }),
		agent(8, "union", "/work/union", { "dev" }),
		agent(9, "by-hand", "/work/by-hand", display("/work/by-hand")),
	}
	list.agents[6].home = "/work/shared"
	list.places = { { name = "past-only", cwd = "/work/shared/past" }, { name = "past-none", cwd = "/loose" } }
	list.crews, list.background = nil, nil
	list.facts.others = {}
	list.focus = { mode = if view ~= nil then "Work" else nil, view = view, mapped = view }
	list.focus_spheres_file, list.focus_home = REG, "/test"
	list.folder_spheres = { ["/work/shared/past"] = display("/work/shared/past"), ["/loose"] = {} }
	local past = { ["/work/shared/past"] = { { file = "past.jsonl", title = "older work", at = NOW - 90, cwd = "/work/shared/past" } } }
	local ui = { view = "projects", lane = "idle", cursor = {}, drafts = {}, gen = "g", counter = 0, layers = { repos = true }, layer_views = { agents = { head = { "new" }, row = { "-lines", "session" } } } }
	local layers = { repos = {
		{ n = "shared", c = "/work/shared", t = NOW }, -- already a project card
		{ n = "repo-dev", c = "/work/repo", t = NOW },
		{ n = "repo-shared", c = "/work/shared/repo", t = NOW },
		{ n = "repo-oss", c = "/oss/repo", t = NOW },
		{ n = "repo-personal", c = "/personal/repo", t = NOW },
		{ n = "repo-none", c = "/unlisted", t = NOW },
		{ n = "repo-old", c = "/empty/old", t = NOW - 30 * 86400 - 1 },
	}, git = {}, forge = {}, providers = {}, have = { forge = false } }
	local roster = { list = list, ui = ui }
	local settings = {
		sound = false, all_windows = false, actions = C.default_actions() }
	local function context()
		roster.raw_repo_projects = RP.chosen(layers.repos, { inc = {}, out = {} }, NOW, "30")
		Search.refresh(roster, past, layers, NOW, true)
		local filtered = roster.filtered
		return { list = Search.current(roster, NOW), raw_list = list, ui = ui, settings = settings, now = NOW,
			focus_view = roster.focus_view, focus_others = roster.focus_others,
			visible = if filtered then filtered.list else nil, matched_projects = if filtered then filtered.projects else nil,
			past = if filtered then filtered.past else roster.focus_past or past,
			layers = roster.focus_layers or layers,
			repo_projects = roster.repo_projects,
			focus_folders = if roster.focus_folders then roster.focus_folders.folders else nil,
			focus_spheres_file = if roster.focus_folders then roster.focus_folders.reg else nil }
	end
	return { list = list, roster = roster, ui = ui, settings = settings, layers = layers, past = past, context = context }
end
local function tree(ctx)
	return U.div("ar-app", { U.div("ar-app", { U.div("ar-body", { Projects.render(ctx) }, "body") }, "app") }, "main")
end
local function names(root)
	local out = {}
	for _, group in Fake.by_class(root, "ar-pgroup") do table.insert(out, Fake.by_key(group, "head").c[1].p.text) end
	return table.concat(out, ",")
end
local function placement(root, project)
	for _, group in Fake.by_class(root, "ar-pgroup") do
		for _, card in Fake.by_class(group, "ar-pbox") do
			if not Fake.has_class(card, "is-other") then
				local name = Fake.by_key(Fake.by_key(card, "head"), "name")
				if name and name.p.text == project then return Fake.by_key(group, "head").c[1].p.text end
			end
		end
	end
	return nil
end
local function node_path(root, target)
	local path
	Fake.walk(root, function(node, parents)
		if node ~= target then return end
		local parts = {}
		for _, parent in parents do if parent.p.key then table.insert(parts, parent.p.key) end end
		table.insert(parts, node.p.key)
		path = table.concat(parts, ".")
	end)
	return path
end
local function plus_target(label, card)
	local plus = Fake.by_key(card, "plus")
	local overlay = Fake.by_class(card, "ar-pnew")[1]
	if not plus then
		check(label .. ": no tap field without a plus", overlay == nil)
		return nil
	end
	local act = Fake.act(plus)
	local cwd = string.match(act, "^new%-here=(.+)$")
	check(label .. ": the tap field names the button's folder",
		cwd ~= nil and overlay and overlay.p.key == U.action_field("", act).p.key and Fake.by_key(overlay, "editor"))
	return cwd
end

-- Every scenario checks uniqueness, nonempty headers and actual reveal paths.
local function inspect(label, ctx)
	local root = tree(ctx)
	local expected, hidden = 0, 0
	local closed = not ctx.ui.sph_repos_grid and not Search.active(ctx.ui)
	for _, project in Model.projects(ctx.list, NOW, ctx.repo_projects) do
		if ctx.matched_projects == nil or ctx.matched_projects[project.name] ~= nil then
			if closed and project.repo and Projects.sphere_for(ctx, project) == nil then hidden += 1
			else expected += 1 end
		end
	end
	local seen, folders, n = {}, {}, 0
	for _, group in Fake.by_class(root, "ar-pgroup") do
		local cards = Fake.by_class(group, "ar-pbox")
		local toggle = Fake.by_key(group, "repos-toggle")
		check(label .. ": no empty header " .. group.p.key, #cards > 0 or toggle ~= nil)
		local count = 0
		for _, card in cards do
			if not Fake.has_class(card, "is-other") then
				check(label .. ": unique card " .. card.p.key, not seen[card.p.key])
				seen[card.p.key], count, n = true, count + 1, n + 1
				local cwd = plus_target(label, card)
				if cwd then folders[cwd] = true end
			end
		end
		local total = count + (if toggle ~= nil and closed then hidden else 0)
		check(label .. ": project count", Fake.by_key(Fake.by_key(group, "head"), "count").p.text == tostring(total) .. (if total == 1 then " project" else " projects"))
	end
	check(label .. ": every project once", n == expected)
	for _, entry in Projects.order(ctx) do check(label .. ": reveal resolves", Fake.path(root, entry.path) ~= nil) end
	return root, folders
end

local overridden = fixture({"dev"})
overridden.context()
overridden.roster.focus_override = {spheres={"oss"}}
local chosen_tree = inspect("Choose oss",overridden.context())
check("Choose group ignores file view",placement(chosen_tree,"shared")=="oss")
overridden.roster.focus_override = {all=true}
local all_tree = inspect("All override",overridden.context())
check("All keeps the display sphere",placement(all_tree,"shared")=="oss")
check("All group restores no-sphere project",placement(all_tree,"scratch")=="Other")

local all = fixture(nil)
local ctx = all.context()
local root, repos = inspect("no focus", ctx)
check("spheres file order then no sphere", names(root) == "dev,oss,pim,Other")
check("sphere header rejects old public text", string.find(names(root), "no domain", 1, true) == nil)
check("deepest folder wins despite sphere file order", placement(root, "shared") == "oss")
check("the card groups by the folder it represents", placement(root, "union") == "oss")
check("past-only uses its folder's display sphere", placement(root, "past-only") == "oss")
check("worktree uses its poll display sphere", placement(root, "worktree") == "oss")
check("no-sphere and remote are last", placement(root, "scratch") == "Other" and placement(root, "remote") == "Other")
check("Other by hand overrides a matching folder", placement(root, "by-hand") == "Other")
check("an existing project does not gain a duplicate card", #Fake.all(root, function(node) return Fake.act(node) == "fold=p:shared" end) == 1)
check("selected repo projects use their display sphere", placement(root, "repo-shared") == "oss" and placement(root, "repo-oss") == "oss")
local toggle = Fake.by_key(root, "repos-toggle")
check("Other starts with a closed repository fold", toggle ~= nil and Fake.act(toggle) == "sph:repos-grid"
	and string.find(Fake.text(toggle), "1 repository", 1, true) ~= nil
	and not repos["/unlisted"] and placement(root, "repo-none") == nil)
ctx.ui.sph_repos_grid = true
local opened_root, opened_repos = inspect("open Other repository fold", ctx)
check("opening the repository fold shows the card in Other", opened_repos["/unlisted"] and placement(opened_root, "repo-none") == "Other")
ctx.ui.sph_repos_grid = nil
check("an old unselected repository adds no project or sphere header", Fake.by_key(root, "g-empty") == nil and not repos["/empty/old"])

do
	local f = fixture({"dev"})
	local away = agent(1, "app", "/work/app", {"pim"})
	away.remote = {host="server",state="ready"}
	local here = agent(2, "tools", "/work/tools", {"dev"})
	here.sphere_local = true
	f.list.agents, f.list.places = {away, here}, {}
	f.layers.repos = {{n="app",c="/work/app",t=NOW},{n="tools",c="/work/tools",t=NOW}}
	local view = f.context()
	check("a hidden remote project reserves its name but not the same local folder",
		#view.repo_projects == 1 and view.repo_projects[1].n == "app (work)" and view.repo_projects[1].c == "/work/app")
	check("the local agent still holds its folder without a duplicate card",
		#Model.projects(view.list, NOW, view.repo_projects) == 2 and placement(tree(view), "tools") == "dev")
	f.roster.focus_override = {all=true}
	local shown = tree(f.context())
	check("All keeps the local repository and the remote project in their own spheres",
		placement(shown, "app (work)") == "dev" and placement(shown, "app") == "pim")
end

do
	local function cards(os_name)
		local f = fixture(nil)
		local live = agent(1, "app", "/checkouts/topic", {})
		live.home = "/tmp/app"
		f.list.agents = { live, agent(2, "tools", "/private/var/tools/src", {}) }
		f.list.places = { { name = "config", cwd = "/etc/config" }, { name = "work", cwd = "/work" } }
		f.layers.repos = {
			{ n = "app", c = "/private/tmp/app", t = NOW },
			{ n = "tools", c = "/var/tools", t = NOW },
			{ n = "config", c = "/private/etc/config", t = NOW },
			{ n = "work", c = "/private/work", t = NOW },
			{ n = "app", c = "/private/tmp/other/app", t = NOW },
		}
		local env = getfenv(Search.refresh)
		local saved = env.tern
		env.tern = { runtime = { os = os_name }, kv = { get = function() return nil end } }
		local view = f.context()
		env.tern = saved
		local by_folder = {}
		for _, project in Model.projects(view.list, NOW, view.repo_projects) do
			by_folder[project.cwd] = project.name
		end
		return by_folder
	end
	local mac = cards("macos")
	check("a macOS discovery of the checkout source adds no second card",
		mac["/tmp/app"] == "app" and not mac["/private/tmp/app"])
	check("macOS compares the aliases of subfolders and session folders",
		not mac["/var/tools"] and not mac["/private/etc/config"])
	check("other projects keep their action paths, including unrelated /private folders",
		mac["/private/tmp/other/app"] == "app (other)" and mac["/private/work"] == "work (private)")
	local linux = cards("linux")
	check("a Linux host treats these paths as separate projects",
		linux["/private/tmp/app"] and linux["/var/tools"] and linux["/private/etc/config"])
end

do
	local f = fixture(nil)
	f.ui.pivot, f.ui.layers.git = "layer", true
	f.layers.git["/work/shared"] = { b = "topic", d = 1, a = 0, t = NOW }
	f.layers.git["/work/by-hand"] = { b = "topic", d = 1, a = 0, t = NOW }
	local git = Fake.by_key(tree(f.context()), "l-git")
	local by_project, current = {}, nil
	for _, child in git.c do
		if Fake.has_class(child, "ar-lsphere") then current = Fake.text(Fake.by_key(child, "n")) end
		local name = Fake.by_key(child, "name")
		if current ~= nil and name ~= nil then by_project[Fake.act(name)] = current end
	end
	check("layer lines follow the same display sphere and Other placement as project cards",
		by_project["page-open=shared"] == "oss" and by_project["page-open=by-hand"] == "Other")
end

for _, view in { { "oss" }, { "oss", "dev" }, { "pim" }, {} } do
	local f = fixture(view)
	local focused, shown = inspect("focus " .. table.concat(view, ","), f.context())
	if #view == 0 then
		check("empty view keeps Other, including Other by hand", names(focused) == "Other" and placement(focused, "scratch") == "Other" and placement(focused, "by-hand") == "Other" and placement(focused, "shared") == nil)
	elseif view[1] == "oss" then
		check("both shown-sphere choices keep the display sphere", placement(focused, "shared") == "oss")
		check("past folder stays in its display sphere", placement(focused, "past-only") == "oss")
		check("focused no-sphere cards stay", placement(focused, "scratch") == "Other" and placement(focused, "remote") == "Other")
		check("focus hides nonmember repositories and keeps members", not shown["/personal/repo"] and shown["/oss/repo"])
	else
		check("only personal group and no sphere", names(focused) == "pim,Other" and placement(focused, "shared") == nil)
	end
end

local engaged = fixture({ "oss" })
engaged.ui.open, engaged.ui.open_in_projects, engaged.ui.editing = 3, true, 3
engaged.ui.drafts[3] = { text = "keep this draft", cursor = 15 }
engaged.ui.cursor.projects = 3
local held = inspect("engaged outside view", engaged.context())
check("engaged target uses first own sphere", placement(held, "personal") == "pim")
for _, entry in Projects.order(engaged.context()) do
	if entry.pane == 3 then check("engaged reply path resolves", Fake.path(held, entry.path .. ".reply.editor") ~= nil) end
end
check("engaged draft stays", engaged.ui.drafts[3].text == "keep this draft")
engaged.ui.editing = nil
local released = inspect("released target", engaged.context())
check("released target hides", placement(released, "personal") == nil)
engaged.ui.sheet = { kind = "close", pane = 3, sel = 1, cancel = true }
check("sheet retains target", placement(inspect("sheet target", engaged.context()), "personal") == "pim")
engaged.ui.sheet = nil
engaged.ui.page = { name = "personal", edit = "path" }
check("page edit retains target", placement(inspect("page target", engaged.context()), "personal") == "pim")
engaged.ui.page = nil
engaged.ui.editing = 4
check("engaged unknown stays in no sphere", placement(inspect("engaged no sphere", engaged.context()), "scratch") == "Other")

local filtered = fixture(nil)
filtered.ui.search = { text = "past-only", cursor = 9 }
local searched = inspect("search", filtered.context())
check("search omits empty sphere headers", names(searched) == "oss" and placement(searched, "repo-dev") == nil)
filtered.ui.search.text = "repo-personal"
local matched = inspect("repository project search", filtered.context())
check("search finds a repository without agents", names(matched) == "pim" and placement(matched, "repo-personal") == "pim")
filtered.ui.search.text = "nothing-matches"
local no_match = inspect("empty search", filtered.context())
check("empty search retains existing empty state", #Fake.by_class(no_match, "ar-pempty") == 1)
check("empty search keeps the grid sort", #Fake.by_class(no_match, "ar-grid-sort") == 1)

local pinned = fixture(nil)
pinned.settings.pins = { personal = true, shared = true }
pinned.ui.folded = { shared = true }
local pinned_root = inspect("pinned and folded", pinned.context())
check("pins do not reorder spheres", names(pinned_root) == "dev,oss,pim,Other")
check("fold keeps same grouping", placement(pinned_root, "shared") == "oss")
for _, entry in Projects.order(pinned.context()) do check("fold removes navigation line", entry.pane ~= 1) end

-- No file: before the first poll, or with no sphere yet, the cards stay flat:
-- no "Other" header over every card.
local before = fixture(nil)
before.list.focus, before.list.focus_spheres_file, before.list.folder_spheres = nil, nil, nil
for _, a in before.list.agents do a.spheres = nil end
local before_ctx = before.context()
before_ctx.repo_projects = nil
local before_root = tree(before_ctx)
check("absent spheres file has no group headers", #Fake.by_class(before_root, "ar-pgroup") == 0 and #Fake.by_class(before_root, "ar-pbox") > 0)

-- Cached spheres file/folders must suffice: all rendering/navigation calls reject Spheres.which.
local original_read, original_which = Spheres.read, Spheres.which
local reads, which = 0, 0
Spheres.read = function(...) reads += 1; return original_read(...) end
Spheres.which = function(...) which += 1; error("D.which during render") end
inspect("cached render", ctx)
check("cached render never reads or computes spheres", reads == 0 and which == 0)
-- The optional cache fallback parses snapshot text once, then retains it.
local fallback = table.clone(ctx)
fallback.focus_spheres_file = nil
inspect("snapshot fallback", fallback)
local first_reads = reads
inspect("snapshot cache", fallback)
check("snapshot parse cached", reads == first_reads)
Spheres.read, Spheres.which = original_read, original_which

-- Changing the group order does not change which sphere holds a project.
local reordered = fixture(nil)
reordered.list.focus_spheres_file = [[{"version":2,"spheres":[{"name":"oss","projects_folder":"/work/shared","auto_adds":[{"kind":"folder","value":"/oss"}]},{"name":"dev","projects_folder":"/work"},{"name":"pim","projects_folder":"/personal"}]}]]
check("reordering spheres does not move a card to a different sphere", placement(inspect("spheres file reorder", reordered.context()), "shared") == "oss")

-- Duplicate discoveries cannot duplicate a project card or its editor.
local duplicates = fixture(nil)
table.insert(duplicates.layers.repos, copy(duplicates.layers.repos[2]))
inspect("duplicate repo input", duplicates.context())

-- An obsolete chip setting does not change the selected repositories.
local cards_only = fixture(nil)
cards_only.ui.layers.repos = nil
check("obsolete chip has no effect", equal(root, inspect("no repos chip", cards_only.context())))

-- A live project's group comes from its representative agent, not a separate folder read.
-- Repos and past-only cards use the prepared folder cache, not the poll's
-- narrower place-only map.
local cached = fixture(nil)
local cached_ctx = cached.context()
cached_ctx.focus_folders = table.clone(cached_ctx.focus_folders)
cached_ctx.focus_folders["/work/shared/past"] = { "pim" }
cached_ctx.focus_folders["/work/repo"] = { "pim" }
local cached_root = inspect("prepared folder cache", cached_ctx)
check("prepared past folder wins", placement(cached_root, "past-only") == "pim")
check("prepared repo folder wins", placement(cached_root, "repo-dev") == "pim")
check("live rows do not use folder fallback", placement(cached_root, "remote") == "Other")

local per_group = fixture(nil)
local per_group_ctx = per_group.context()
local per_group_root = inspect("independent layouts", per_group_ctx)
for _, group in Fake.by_class(per_group_root, "ar-pgroup") do
	local first, ordinal
	for _, card in Fake.by_class(group, "ar-pbox") do
		local n = tonumber(string.match(card.p.class, "ar%-ord%-(%d+)"))
		if n and (ordinal == nil or n < ordinal) then first, ordinal = card, n end
	end
	if first then
		check("each masonry starts at column one", string.find(node_path(per_group_root, first), ".cols.c1.", 1, true) ~= nil)
	end
end


-- One source switch removes the entire grouped layout, not the focus projection.
local flat = fixture({ "dev", "pim" })
flat.settings.pins = { personal = true }
local flat_ctx = flat.context()
check("sphere grouping defaults on", Projects.GROUP_BY_SPHERE == true)
local grouped_tree = tree(flat_ctx)
-- A spheres file with no sphere draws the same flat layout as the switch.
local flat_baseline = table.clone(flat_ctx)
flat_baseline.focus_spheres_file = Spheres.read('{"version":2,"spheres":[]}')
flat_baseline.repo_projects = nil
local expected_flat, expected_order = tree(flat_baseline), Projects.order(flat_baseline)
Projects.GROUP_BY_SPHERE = false
local bare_flat = table.clone(flat_ctx)
bare_flat.repo_projects = nil
local flat_tree, flat_order = tree(bare_flat), Projects.order(bare_flat)
check("group switch preserves focus", flat_ctx.focus_view ~= nil)
check("group switch restores exact flat tree and masonry", equal(flat_tree, expected_flat))
check("flat projects start with the grid sort", Fake.by_key(flat_tree, "inner").c[1].p.key == "grid-sort")
check("group switch removes groups and headers", #Fake.by_class(flat_tree, "ar-pgroup") == 0
	and #Fake.by_class(flat_tree, "ar-pghead") == 0 and #Fake.by_class(flat_tree, "is-grouped") == 0)
check("group switch restores flat keyboard order", equal(flat_order, expected_order) and flat_order[1].pane == 3)
local shown = {}
for _, entry in flat_order do
	check("flat keyboard path resolves", Fake.path(flat_tree, entry.path) ~= nil)
	if entry.pane ~= nil then shown[entry.pane] = true end
end
for _, pane in { 2, 3, 4, 5, 8, 9 } do check("flat focus keeps display sphere or Other " .. pane, shown[pane] == true) end
check("flat focus hides cards whose display sphere is not shown", shown[1] == nil and shown[6] == nil and shown[7] == nil)
local folders = {}
local repos_flat_tree = tree(flat_ctx)
for _, card in Fake.by_class(repos_flat_tree, "ar-pbox") do
	local cwd = plus_target("flat focus", card)
	local path = node_path(repos_flat_tree, Fake.by_key(Fake.by_class(card, "ar-pnew")[1], "editor"))
	check("flat editor uses an ordinary project path", string.match(path, "^main%.app%.body%.projects%.inner%.c%d+%.p%d+%.keep%-new%-here=[^.]+%.editor$") ~= nil)
	folders[cwd] = true
end
check("flat focus keeps selected repository projects in shown spheres", folders["/work/repo"] and folders["/personal/repo"])
check("flat focus hides repos in other spheres and keeps repositories in Other", not folders["/work/shared/repo"] and not folders["/oss/repo"] and folders["/unlisted"])
Projects.GROUP_BY_SPHERE = true
check("restoring group switch restores grouped tree", equal(tree(flat_ctx), grouped_tree))

local head = Fake.by_key(grouped_tree, "inner").c[1]
local function sort_chip(root)
	return Fake.find(root, function(node) return Fake.act(node) == "layers=grid-sort" end)
end
check("the grid sort shows the default order before the sphere groups", head.p.key == "grid-sort"
	and #Fake.by_class(grouped_tree, "ar-grid-sort") == 1
	and Fake.text(sort_chip(head)) == "Needs you first")
local Sheet = require("../lib/v_layer_sheet")
local function tap(node)
	local act, value = string.match(Fake.act(node), "^([^=]+)=(.*)$")
	Sheet.act(flat_ctx.ui, act, value)
end
tap(sort_chip(head))
local picker = Fake.by_key(Fake.by_key(tree(flat_ctx), "grid-sort"), "sortpop")
check("opening the grid sort leaves the layers menu closed", picker.p.attrs["aria-label"] == "Sort projects by"
	and not flat_ctx.ui.layers_open)
tap(Fake.by_key(picker, "name"))
local sorted = tree(flat_ctx)
check("choosing Name closes the list and keeps the sphere order", not Fake.by_key(sorted, "sortpop")
	and names(sorted) == names(grouped_tree) and #Fake.by_class(sorted, "ar-vm-sorted") == 0
	and sort_chip(sorted).p.title == "Sort projects by Name, A to Z")
tap(sort_chip(sorted))
tap(Fake.by_key(Fake.by_key(tree(flat_ctx), "sortpop"), "name"))
check("choosing Name again reverses the sort", sort_chip(tree(flat_ctx)).p.title == "Sort projects by Name, Z to A")
flat_ctx.ui.vm_sort = "removed:fact"
tap(sort_chip(tree(flat_ctx)))
tap(Fake.by_key(Fake.by_key(tree(flat_ctx), "sortpop"), "today"))
check("a missing fact reverses the default shown in its place", Fake.text(sort_chip(tree(flat_ctx))) == "Needs you last")
flat_ctx.ui.pivot = "layer"
local layer_grid = tree(flat_ctx)
check("layer cards keep only their own line sort chips", not Fake.by_key(layer_grid, "grid-sort")
	and Fake.act(Fake.by_key(Fake.by_key(layer_grid, "l-agents"), "order")) == "vm-lines=agents:open")

do
	local env = getfenv(Search.Focus.prepare)
	local original_tern = env.tern
	local store_env = getfenv(require("../lib/spheres_file").io)
	local original_store_tern = store_env.tern
	local marker, pending = "/closed/guide", nil
	env.tern = {
		plugin = { dir = "/plugin" }, now = function() return NOW * 1000 end,
		fs = { exists = function(path) return path == marker end },
		process = { run = function(argv, opts, done)
			if argv[3] == "--markers" then
				assert(opts.stdin == marker .. "\0")
				pending = done
			else
				done({ status = 0, stdout = opts.stdin })
			end
		end },
	}
	store_env.tern = env.tern
	local list = copy(sample.list)
	list.agents, list.folder_spheres, list.facts.others = {}, {}, {}
	list.focus = { mode = "Work", view = { "work" }, mapped = { "work" } }
	list.focus_home = "/test"
	list.focus_spheres_file = [[{"version":2,"spheres":[{"name":"work"},{"name":"marked","auto_adds":[{"kind":"marker","value":"guide"}]}]}]]
	local roster = { list = list, ui = { cursor = {}, drafts = {} } }
	local closed = { ["/closed"] = { { file = "past.jsonl", title = "old", at = NOW } } }
	Search.refresh(roster, closed, nil, NOW, true)
	check("an unresolved marker leaves the closed session in Other", roster.focus_past["/closed"] == closed["/closed"]
		and not Search.Focus.refresh_folders(roster, NOW * 1000))
	pending({ status = 0, stdout = marker .. "\0" })
	local due = Search.Focus.refresh_folders(roster, NOW * 1000)
	if due then Search.refresh(roster, closed, nil, NOW, false) end
	check("a resolved marker schedules projection of a closed session without new data", due
		and roster.focus_past["/closed"] == nil and roster.focus_folders.folders["/closed"][1] == "marked"
		and not Search.Focus.refresh_folders(roster, NOW * 1000))
	env.tern = original_tern
	store_env.tern = original_store_tern
end

T.done()
