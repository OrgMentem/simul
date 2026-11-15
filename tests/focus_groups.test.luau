--!nonstrict
-- Run with: luau tests/focus_groups.test.luau
-- Production grouping and paths through the same projection/cache as the roster.
local C = require("../lib/contracts")
local Areas = require("../lib/areas")
local Fake = require("./helpers/fake_ui")
local Layers = require("../lib/layers")
local Model = require("../lib/model")
local Projects = require("../lib/v_projects")
local Search = require("../lib/search")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local NOW = sample.now
local function check(name, ok) assert(ok, name); print("ok groups: " .. name) end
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
local REG = [[{"version":1,"areas":[
{"name":"dev","paths":["/work"]},
{"name":"oss","paths":["/work/shared","/oss"],"projects_folder":false},
{"name":"pim","paths":["/personal"]},
{"name":"empty","paths":["/empty"]}
]}]]
local function agent(pane, name, cwd, areas)
	return { pane = pane, lane = "idle", state = "idle", since = NOW - 60,
		title = "agent " .. pane, project = name, cwd = cwd, areas = areas,
		seen = false, dismissed = false, alert = false }
end
local function fixture(view)
	local list = copy(sample.list)
	list.agents = {
		agent(1, "shared", "/work/shared", { "oss", "dev" }),
		agent(2, "dev-only", "/work/one", { "dev" }),
		agent(3, "personal", "/personal/one", { "pim" }),
		agent(4, "scratch", "/scratch", {}),
		-- The folder looks local, but the poll says this agent is remote.
		agent(5, "remote", "/work/remote", {}),
		agent(6, "worktree", "/tmp/wt", { "oss", "dev" }),
		agent(7, "union", "/oss/union", { "oss" }),
		agent(8, "union", "/work/union", { "dev" }),
	}
	list.agents[6].home = "/work/shared"
	list.places = { { name = "past-only", cwd = "/work/shared/past" }, { name = "past-none", cwd = "/loose" } }
	list.crews, list.background = nil, nil
	list.facts.others = {}
	list.focus = { mode = if view ~= nil then "Work" else nil, view = view }
	list.focus_areas_file, list.focus_home = REG, "/test"
	list.folder_areas = { ["/work/shared/past"] = { "oss", "dev" }, ["/loose"] = {} }
	local past = { ["/work/shared/past"] = { { file = "past.jsonl", title = "older work", at = NOW - 90, cwd = "/work/shared/past" } } }
	local ui = { view = "projects", lane = "idle", cursor = {}, drafts = {}, gen = "g", counter = 0, layers = { repos = true } }
	local layers = { repos = {
		{ n = "shared", c = "/work/shared", t = NOW }, -- already a project card
		{ n = "repo-dev", c = "/work/repo", t = NOW },
		{ n = "repo-shared", c = "/work/shared/repo", t = NOW },
		{ n = "repo-oss", c = "/oss/repo", t = NOW },
		{ n = "repo-personal", c = "/personal/repo", t = NOW },
		{ n = "repo-none", c = "/unlisted", t = NOW },
		{ n = "repo-old", c = "/empty/old", t = NOW - Layers.RECENT_S - 1 },
	}, git = {}, rumen = {}, forge = {}, have = {} }
	local roster = { list = list, ui = ui }
	local settings = { domain_focus = true, toast_waiting = true, toast_finished = true, show_idle = true,
		sound = false, export = false, stack = false, all_windows = false, quiet = false, actions = C.default_actions() }
	local function context()
		Search.refresh(roster, past, layers, NOW, true)
		local filtered = roster.filtered
		return { list = Search.current(roster, NOW), raw_list = list, ui = ui, settings = settings, now = NOW,
			focus_view = roster.focus_view, focus_others = roster.focus_others,
			visible = if filtered then filtered.list else nil, matched_projects = if filtered then filtered.projects else nil,
			past = if filtered then filtered.past else roster.focus_past or past,
			layers = roster.focus_layers or layers,
			focus_folders = if roster.focus_folders then roster.focus_folders.folders else nil,
			focus_areas_file = if roster.focus_folders then roster.focus_folders.reg else nil }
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
			if not Fake.has_class(card, "is-repos") and Fake.by_key(card, "head").c ~= nil then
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
-- Every scenario checks uniqueness, nonempty headers and actual reveal paths.
local function inspect(label, ctx)
	local root = tree(ctx)
	local seen, repos, n = {}, {}, 0
	for _, group in Fake.by_class(root, "ar-pgroup") do
		local cards = Fake.by_class(group, "ar-pbox")
		check(label .. ": no empty header " .. group.p.key, #cards > 0)
		local count = 0
		for _, card in cards do
			if not Fake.has_class(card, "is-repos") then
				check(label .. ": unique card " .. card.p.key, not seen[card.p.key])
				seen[card.p.key], count, n = true, count + 1, n + 1
				local editor = Fake.by_key(Fake.by_key(card, "new"), "editor")
				if editor then
					local index = tonumber(string.match(node_path(root, editor), "%.p(%d+)%.new%.editor$"))
					check(label .. ": plus index resolves", index ~= nil and Projects.cwd_of(ctx.list, index, NOW, ctx) ~= nil)
				end
			end
		end
		check(label .. ": project count", Fake.by_key(Fake.by_key(group, "head"), "count").p.text == tostring(count) .. (if count == 1 then " project" else " projects"))
		local body = Fake.by_key(group, "body")
		local repo = Fake.find(body, function(node) return Fake.has_class(node, "is-repos") end)
		if repo then check(label .. ": repos follow projects", body.c[#body.c] == repo) end
		for _, row in Fake.by_class(group, "ar-rline") do
			local path = node_path(root, Fake.by_key(row, "editor"))
			local cwd = Projects.repo_cwd_of_path(ctx, path)
			check(label .. ": repo exact editor path", cwd ~= nil and Projects.repo_cwd_of_path(ctx, path .. ".other") == nil)
			check(label .. ": repo once", not repos[cwd])
			repos[cwd] = true
		end
	end
	local expected = 0
	for _, project in Model.projects(ctx.list, NOW) do
		if ctx.matched_projects == nil or ctx.matched_projects[project.name] ~= nil then expected += 1 end
	end
	check(label .. ": every project once", n == expected)
	for _, entry in Projects.order(ctx) do check(label .. ": reveal resolves", Fake.path(root, entry.path) ~= nil) end
	return root, repos
end

local overridden = fixture({"dev"})
overridden.context()
overridden.roster.focus_override = {areas={"oss"}}
local chosen_tree = inspect("Choose oss",overridden.context())
check("Choose group ignores file view",placement(chosen_tree,"shared")=="oss")
overridden.roster.focus_override = {all=true}
local all_tree = inspect("All override",overridden.context())
check("All group restores first areas file area",placement(all_tree,"shared")=="dev")
check("All group restores no-area project",placement(all_tree,"scratch")=="no area")

local all = fixture(nil)
local ctx = all.context()
local root, repos = inspect("no focus", ctx)
check("areas file order then no area", names(root) == "dev,oss,pim,empty,no area")
check("area header rejects old public text", string.find(names(root), "no domain", 1, true) == nil)
check("two areas choose areas file not deepest order", placement(root, "shared") == "dev")
check("union of agent memberships", placement(root, "union") == "dev")
check("past-only uses folder", placement(root, "past-only") == "dev")
check("worktree uses poll membership", placement(root, "worktree") == "dev")
check("no-area and remote are last", placement(root, "scratch") == "no area" and placement(root, "remote") == "no area")
check("repo excludes existing project", not repos["/work/shared"])
check("all repo groups present", repos["/work/repo"] and repos["/oss/repo"] and repos["/personal/repo"] and repos["/unlisted"])
local function repo_group(root, cwd)
	for _, group in Fake.by_class(root, "ar-pgroup") do
		if Fake.find(group, function(node) return Fake.act(node) == "git=" .. cwd end) then
			return Fake.by_key(group, "head").c[1].p.text
		end
	end
	return nil
end
check("repo shared membership follows areas file order", repo_group(root, "/work/shared/repo") == "dev")
check("repo own area", repo_group(root, "/oss/repo") == "oss")
check("repo no area", repo_group(root, "/unlisted") == "no area")
local empty = Fake.by_key(root, "g-empty")
check("old-only repo group has a real more card", Fake.by_key(empty, "more").p.text == "1 more")
all.ui.repos_all = true
local expanded, expanded_repos = inspect("older repos", all.context())
check("older repo becomes visible", expanded_repos["/empty/old"])
check("older repo uses fewer", Fake.by_key(Fake.by_key(expanded, "g-empty"), "more").p.text == "fewer")
local original_path = node_path(root, Fake.by_key(Fake.by_class(Fake.by_key(root, "g-dev"), "ar-rline")[1], "editor"))
check("expansion keeps repo path", Projects.repo_cwd_of_path(all.context(), original_path) ~= nil)

for _, view in { { "oss" }, { "oss", "dev" }, { "pim" }, {} } do
	local f = fixture(view)
	local focused, shown = inspect("focus " .. table.concat(view, ","), f.context())
	if #view == 0 then
		check("empty view keeps only the no-area group", names(focused) == "no area" and placement(focused, "scratch") == "no area" and placement(focused, "shared") == nil)
	elseif view[1] == "oss" then
		check("first matching areas file area in view", placement(focused, "shared") == (if #view == 1 then "oss" else "dev"))
		check("past folder follows view", placement(focused, "past-only") == (if #view == 1 then "oss" else "dev"))
		check("focused no-area cards stay", placement(focused, "scratch") == "no area" and placement(focused, "remote") == "no area")
		check("focused repo outside view hides, no-area repo stays", not shown["/personal/repo"] and shown["/unlisted"])
	else
		check("only personal group and no area", names(focused) == "pim,no area" and placement(focused, "shared") == nil)
	end
end

local engaged = fixture({ "oss" })
engaged.ui.open, engaged.ui.open_in_projects, engaged.ui.editing = 3, true, 3
engaged.ui.drafts[3] = { text = "keep this draft", cursor = 15 }
engaged.ui.cursor.projects = 3
local held = inspect("engaged outside view", engaged.context())
check("engaged target uses first own area", placement(held, "personal") == "pim")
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
check("engaged unknown stays in no area", placement(inspect("engaged no area", engaged.context()), "scratch") == "no area")

local filtered = fixture(nil)
filtered.ui.search = { text = "past-only", cursor = 9 }
local searched = inspect("search", filtered.context())
check("search omits empty area headers and repo cards", names(searched) == "dev" and #Fake.by_class(searched, "is-repos") == 0)
filtered.ui.search.text = "nothing-matches"
local no_match = inspect("empty search", filtered.context())
check("empty search retains existing empty state", string.find(Fake.text(no_match), "the filter hides projects", 1, true) ~= nil)

local pinned = fixture(nil)
pinned.settings.pins = { personal = true, shared = true }
pinned.ui.folded = { shared = true }
local pinned_root = inspect("pinned and folded", pinned.context())
check("pins do not reorder areas", names(pinned_root) == "dev,oss,pim,empty,no area")
check("fold keeps same grouping", placement(pinned_root, "shared") == "dev")
for _, entry in Projects.order(pinned.context()) do check("fold removes navigation line", entry.pane ~= 1) end

-- No file: before the first enabled poll, each card has no area.
local before = fixture(nil)
before.list.focus, before.list.focus_areas_file, before.list.folder_areas = nil, nil, nil
for _, a in before.list.agents do a.areas = nil end
local before_root = inspect("before first poll", before.context())
check("absent areas file has only no-area header", names(before_root) == "no area")

-- Cached areas file/folders must suffice: all rendering/navigation calls reject Areas.which.
local original_read, original_which = Areas.read, Areas.which
local reads, which = 0, 0
Areas.read = function(...) reads += 1; return original_read(...) end
Areas.which = function(...) which += 1; error("D.which during render") end
inspect("cached render", ctx)
check("cached render never reads or computes areas", reads == 0 and which == 0)
-- The optional cache fallback parses snapshot text once, then retains it.
local fallback = table.clone(ctx)
fallback.focus_areas_file = nil
inspect("snapshot fallback", fallback)
local first_reads = reads
inspect("snapshot cache", fallback)
check("snapshot parse cached", reads == first_reads)
Areas.read, Areas.which = original_read, original_which

-- Reordered areas file changes ownership without changing membership or duplicating cards.
local reordered = fixture(nil)
reordered.list.focus_areas_file = [[{"version":1,"areas":[{"name":"oss","paths":["/work/shared","/oss"]},{"name":"dev","paths":["/work"]},{"name":"pim","paths":["/personal"]}]}]]
check("areas file reorder changes first match", placement(inspect("areas file reorder", reordered.context()), "shared") == "oss")

-- A repeated layer row cannot duplicate a repo, its key or its plus editor.
local duplicates = fixture(nil)
table.insert(duplicates.layers.repos, copy(duplicates.layers.repos[2]))
inspect("duplicate repo input", duplicates.context())

-- Areas file areas without cards never acquire a header just by existing.
local cards_only = fixture(nil)
cards_only.ui.layers.repos = nil
check("empty areas file area omitted", names(inspect("repos layer off", cards_only.context())) == "dev,pim,no area")

-- Group ownership comes from all the live rows, not the project's folder.
-- Repos and past-only cards use the prepared folder cache, not the poll's
-- narrower place-only map.
local cached = fixture(nil)
local cached_ctx = cached.context()
cached_ctx.focus_folders = table.clone(cached_ctx.focus_folders)
cached_ctx.focus_folders["/work/shared/past"] = { "pim" }
cached_ctx.focus_folders["/work/repo"] = { "pim" }
local cached_root = inspect("prepared folder cache", cached_ctx)
check("prepared past folder wins", placement(cached_root, "past-only") == "pim")
local pim = Fake.by_key(cached_root, "g-pim")
check("prepared repo folder wins", Fake.find(pim, function(node) return Fake.act(node) == "git=/work/repo" end) ~= nil)
check("live rows do not use folder fallback", placement(cached_root, "remote") == "no area")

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

-- Switch-off parity: the exact old tree and paths, even with a stale focus snapshot.
local off = fixture(nil)
local off_ctx = off.context()
off_ctx.settings.domain_focus = false
local baseline = table.clone(off_ctx)
baseline.list = table.clone(off_ctx.list)
baseline.list.focus, baseline.list.focus_areas_file, baseline.list.folder_areas = nil, nil, nil
baseline.focus_areas_file, baseline.focus_folders = nil, nil
local old_tree, old_order = tree(baseline), Projects.order(baseline)
off_ctx.list.focus.view = { "pim" }
reads, which = 0, 0
Areas.read = function(...) reads += 1; return original_read(...) end
Areas.which = function(...) which += 1; error("D.which with switch off") end
local off_tree = tree(off_ctx)
check("off exact node class and action parity", equal(old_tree, off_tree))
check("off exact navigation parity", equal(old_order, Projects.order(off_ctx)))
for _, entry in Projects.order(off_ctx) do
	check("off navigation resolves in rendered tree", Fake.path(off_tree, entry.path) ~= nil)
end
for _, row in Fake.by_class(off_tree, "ar-rline") do
	local path = node_path(off_tree, Fake.by_key(row, "editor"))
	local action = Fake.act(Fake.by_key(row, "row"))
	check("off repo editor resolves exact folder", Projects.repo_cwd_of_path(off_ctx, path) == string.sub(action, 5))
	check("off repo rejects extended path", Projects.repo_cwd_of_path(off_ctx, path .. ".other") == nil)
end
check("off no headers", #Fake.by_class(off_tree, "ar-pgroup") == 0)
check("off no areas file read or lookup", reads == 0 and which == 0)
Areas.read, Areas.which = original_read, original_which

-- One source switch removes the entire grouped layout, not the focus projection.
local flat = fixture({ "dev", "pim" })
flat.settings.pins = { personal = true }
local flat_ctx = flat.context()
check("area grouping defaults on", Projects.GROUP_BY_AREA == true)
local grouped_tree = tree(flat_ctx)
local grouped_repo = Fake.by_class(grouped_tree, "ar-rline")[1]
local grouped_repo_path = node_path(grouped_tree, Fake.by_key(grouped_repo, "editor"))
local flat_baseline = table.clone(flat_ctx)
flat_baseline.settings = table.clone(flat_ctx.settings)
flat_baseline.settings.domain_focus = false
local expected_flat, expected_order = tree(flat_baseline), Projects.order(flat_baseline)
Projects.GROUP_BY_AREA = false
local flat_tree, flat_order = tree(flat_ctx), Projects.order(flat_ctx)
check("group switch preserves enabled focus", flat_ctx.settings.domain_focus and flat_ctx.focus_view ~= nil)
check("group switch restores exact flat tree and masonry", equal(flat_tree, expected_flat))
check("group switch removes groups and headers", #Fake.by_class(flat_tree, "ar-pgroup") == 0
	and #Fake.by_class(flat_tree, "ar-pghead") == 0 and #Fake.by_class(flat_tree, "is-grouped") == 0)
check("group switch restores flat keyboard order", equal(flat_order, expected_order) and flat_order[1].pane == 3)
local shown = {}
for _, entry in flat_order do
	check("flat keyboard path resolves", Fake.path(flat_tree, entry.path) ~= nil)
	if entry.pane ~= nil then shown[entry.pane] = true end
end
for _, pane in { 1, 2, 3, 4, 5, 6, 8 } do check("flat focus keeps member or no-area " .. pane, shown[pane] == true) end
check("flat focus hides nonmember 7", shown[7] == nil)
check("flat repos share one ordinary card", #Fake.all(flat_tree, function(node)
	return Fake.has_class(node, "ar-pbox") and Fake.has_class(node, "is-repos")
end) == 1)
local flat_repos = {}
for _, row in Fake.by_class(flat_tree, "ar-rline") do
	local path = node_path(flat_tree, Fake.by_key(row, "editor"))
	local cwd = string.sub(Fake.act(Fake.by_key(row, "row")), 5)
	flat_repos[cwd] = true
	check("flat repo uses ordinary column path", string.match(path, "^main%.app%.body%.projects%.inner%.c%d+%.repos%.") ~= nil)
	check("flat repo editor resolves exact folder", Projects.repo_cwd_of_path(flat_ctx, path) == cwd)
	check("flat repo rejects extended path", Projects.repo_cwd_of_path(flat_ctx, path .. ".other") == nil)
end
check("flat repos retain focused members and no-area repos", flat_repos["/work/repo"] and flat_repos["/work/shared/repo"] and flat_repos["/personal/repo"] and flat_repos["/unlisted"])
check("flat repos hide nonmembers", not flat_repos["/oss/repo"])
check("flat repos reject obsolete grouped paths", Projects.repo_cwd_of_path(flat_ctx, grouped_repo_path) == nil)
Projects.GROUP_BY_AREA = true
check("restoring group switch restores grouped tree", equal(tree(flat_ctx), grouped_tree))

print("all focus group checks passed")
