--!nonstrict
local Search = require("../lib/search")
local Route = require("../lib/route")
local TextEdit = require("../lib/textedit")
local Top = require("../lib/v_top")
local Row = require("../lib/v_row")
local Lanes = require("../lib/v_lanes")
local Projects = require("../lib/v_projects")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local T = require("./helpers/check")
local check = T.check
local function matches(query, title, project, cwd)
	return Search.matches(Search.words(query), title, project, cwd)
end
check("words ignore case and repeated whitespace", matches("  MIGRATION\tLEDGER\nwork ", "Pick a migration path", "ledger-app", "/work/ledger-app"))
check("each word must match", not matches("migration missing", "migration", "ledger", "/work"))
check("title alone matches", matches("release", "Publish the release", "papyrus", "/work"))
check("project alone matches", matches("papyrus", "Publish", "papyrus", "/work"))
check("folder alone matches", matches("work", "Publish", "papyrus", "/work"))
check("patterns are literal", not matches(".*", "Publish", "papyrus", "/work"))
check("blank query matches all", matches(" \t", "Publish", nil, nil))
-- Agents' lines, plus and last-session line (its own default is the dots
-- alone): Find navigates them.
local ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, starts = {}, gen = "g", counter = 1, layer_views = { agents = { head = { "new" }, row = { "-lines", "session" } } } }
local ctx = { list = sample.list, ui = ui, now = sample.now, settings = { quick = {} } }
local function derive(query)
	TextEdit.set(Search.buffer(ui), query)
	local result = Search.derive(sample.list, { ["/work/ledger-app"] = {
		{ file = "past-a", title = "Old migration", at = sample.now - 1 },
		{ file = "past-b", title = "Release notes", at = sample.now - 2 },
	} }, ui, sample.now, nil, nil, ctx.settings.display_names)
	ctx.visible, ctx.matched_projects, ctx.past = result.list, result.projects, result.past
	return result
end
local r = derive("migration")
check("only title match reaches lane navigation", #r.list.agents == 1 and r.list.agents[1].pane == 101)
check("past sessions filter by title", #r.past["/work/ledger-app"] == 1 and r.past["/work/ledger-app"][1].file == "past-a")
check("source list stays full for actions", #sample.list.agents == 10)
local order = Projects.order(ctx)
check("projects navigate matching agent and session", #order == 2 and order[1].pane == 101 and order[2].file == "past-a")
check("lane counts are matches", Top.counts(ctx.visible).needs == 1 and Top.counts(ctx.visible).working == 0)
r = derive("ledger-app")
check("project match keeps all its agents", #r.projects["ledger-app"] == 2)
check("project match keeps all past sessions", #r.past["/work/ledger-app"] == 2)
ctx.settings.display_names = { ["ledger-app"] = "Account books" }
r = derive("books migration")
check("display name and title find the agent under its original project key", #r.list.agents == 1 and r.list.agents[1].pane == 101 and r.projects["ledger-app"][1].pane == 101)
ctx.settings.display_names = nil
r = derive("release notes")
check("past-only match keeps project without unrelated agents", #r.list.agents == 0 and r.projects["ledger-app"] ~= nil and #r.projects["ledger-app"] == 0)
check("past-only project retains its plus field", #Fake.by_class(Projects.render(ctx), "ar-pnew") == 1)
r = derive("412")
check("message text does not match", #r.list.agents == 0 and next(r.projects) == nil)
local empty = Fake.by_key(Lanes.render(ctx), "empty")
check("no matching agents show a Find empty state", empty ~= nil and empty.p.icon == "search")
check("hidden needs cards never claim all clear", empty ~= nil and empty.p.title ~= "All clear")
check("empty projects show the empty state", #Fake.by_class(Projects.render(ctx), "ar-pempty") == 1)
do
	-- Background agents match title, project and their closed window.
	local list = table.clone(sample.list)
	list.background = {
		{ pane = 4294967298, window = "2", title = "PILOT: Rotate the keys", project = "pilot", cwd = "/work/pilot", file = "/s1.jsonl", working = true, needs = false, since = 0 },
		{ pane = 4294967302, window = "2", title = "LEDGER: Rebuild", project = "ledger-app", cwd = "/work/ledger-app", file = "/s2.jsonl", working = false, needs = false, since = 0 },
		{ pane = 4294967303, window = "", title = "First window agent", project = "other", cwd = "/work/other", file = "/s3.jsonl", working = false, needs = true, since = 0 },
	}
	TextEdit.set(Search.buffer(ui), "rotate")
	local found = Search.derive(list, {}, ui, sample.now)
	check("a background agent matches by title", #found.list.background == 1 and found.list.background[1].pane == 4294967298)
	TextEdit.set(Search.buffer(ui), "ledger-app")
	found = Search.derive(list, {}, ui, sample.now)
	check("a background agent matches by project, and its lane count follows", #found.list.background == 1 and found.list.background[1].pane == 4294967302 and Top.counts(found.list, found.list.background).idle == 1)
	TextEdit.set(Search.buffer(ui), "window:2")
	found = Search.derive(list, {}, ui, sample.now)
	check("window:2 matches only that closed window's rows", #found.list.background == 2 and #found.list.agents == 0 and found.list.background[1].window == "2" and found.list.background[2].window == "2")
	TextEdit.set(Search.buffer(ui), "window:first")
	found = Search.derive(list, {}, ui, sample.now)
	check("window:first matches the empty window key", #found.list.background == 1 and found.list.background[1].window == "")
	TextEdit.set(Search.buffer(ui), "win")
	found = Search.derive(list, {}, ui, sample.now)
	check("only the real title contains win", #found.list.background == 1 and found.list.background[1].window == "")
	local another = table.clone(list.background[1])
	another.window, another.pane = "20", 4294967304
	table.insert(list.background, another)
	TextEdit.set(Search.buffer(ui), "WINDOW:2 rotate")
	found = Search.derive(list, {}, ui, sample.now)
	check("a window selector matches its whole key alongside a title word",
		#found.list.background == 1 and found.list.background[1].window == "2")
end
for _, view in { "agents", "projects" } do
	ui.view = view
	ui.search_open = false
	check("/ opens from " .. view, Route.key(Route.state(ctx), { name = "/", text = "/" }).act == "search")
end
ui.search_open = true
local function act(key) return Route.key(Route.state(ctx), key).act end
check("escape clears and closes", act({ name = "escape" }) == "search-clear")
check("enter keeps filter", act({ name = "enter" }) == "search-keep")
check("typing belongs to search before view", act({ name = "j", text = "j" }) == "search-edit")
check("slash inside search types", act({ name = "/", text = "/" }) == "search-edit")
check("a ctrl digit cannot send a reply", act({ name = "1", ctrl = true }) == "search-edit")
local buf = Search.buffer(ui)
TextEdit.set(buf, "")
TextEdit.key(buf, { name = "paste", text = "café 🐈" }, false)
TextEdit.key(buf, { name = "backspace" }, false)
check("search deletes a Unicode character", buf.text == "café ")
TextEdit.set(buf, "x")
TextEdit.key(buf, { name = "backspace" }, false)
check("empty edit leaves search open", ui.search_open and buf.text == "")
check("icon closes open empty search", Search.toggle(ui) == false)
check("icon opens closed search", Search.toggle(ui) == true)
TextEdit.set(buf, "ledger")
check("icon keeps nonempty search open", Search.toggle(ui) == true)
Search.close(ui, false)
check("leaving keeps the query", not ui.search_open and buf.text == "ledger" and Search.active(ui))
local closed = Row.render(ctx)
ui.search_open = true
local opened = Row.render(ctx)
check("field path survives opening", Fake.path(closed, "row.find.field.editor") ~= nil and Fake.path(opened, "row.find.field.editor") ~= nil)
for _, id in { "agents", "projects" } do
	local control = Fake.by_key(Fake.by_key(opened, "tabs"), id)
	check("search control has one focus action: " .. id, control ~= nil and Fake.act(control) == nil and #Fake.by_class(control, "ar-keep-tap") == 1)
end
local rows = Route.rows(Route.state(ctx))
local acts = {}
for _, row in rows do table.insert(acts, row.act) end
check("search dock has the spheres key and its two editor commands", table.concat(acts, ",") == "fc-open,search-keep,search-clear")
ui.sheet = Route.sheet("keys")
check("sheet precedes search", act({ name = "escape" }) == "sheet-cancel")
ui.sheet = nil
Search.close(ui, true)
check("clear resets buffer and active icon", buf.text == "" and not Search.active(ui) and not ui.search_open)

-- Find's closed sessions (lib/archive.luau): the chip's count, on by itself
-- when nothing live matches, off until the search is cleared, cards and the
-- other-folders card, the spheres in view.
local Archive = require("../lib/archive")
Archive.reset()
Archive.set({
	{ file = "past-a", at = sample.now - 1, cwd = "/work/ledger-app", title = "Old migration" },
	{ file = "/s/c1.jsonl", at = sample.now - 86400, cwd = "/work/ledger-app", title = "Move the cron", prompt = "The nightly cron skips a day" },
	{ file = "/s/c2.jsonl", at = sample.now - 2 * 86400, cwd = "/elsewhere/scratch", title = "Try a parser", prompt = "Compare two cron parsers" },
})
ui.closed_on, ui.closed_refused = nil, nil
r = derive("cron")
check("closed: nothing live matches, so the chip is on by itself", r.closed.auto and r.closed.on and #r.closed.all == 2)
check("closed: a match goes on its project's card, the other on other folders", #r.past["/work/ledger-app"] == 1 and r.past["/work/ledger-app"][1].file == "/s/c1.jsonl"
	and #r.closed.orphans == 1 and r.closed.orphans[1].file == "/s/c2.jsonl" and r.projects["ledger-app"] ~= nil)
do
	-- A card's folder with matches that share a file: each file once.
	Archive.set({
		{ file = "/s/m1.jsonl", at = sample.now - 3, cwd = "/work/ledger-app", title = "Move the cron" },
		{ file = "/s/m2.jsonl", at = sample.now - 2, cwd = "/work/ledger-app", title = "Move the cron" },
		{ file = "/s/m1.jsonl", at = sample.now - 1, cwd = "/work/ledger-app", title = "Move the cron" },
	})
	local lines = derive("cron").past["/work/ledger-app"]
	check("closed: a file shows once on its card", #lines == 2 and lines[1].file ~= lines[2].file, tostring(#lines))
end
Archive.set({
	{ file = "past-a", at = sample.now - 1, cwd = "/work/ledger-app", title = "Old migration" },
	{ file = "/s/c1.jsonl", at = sample.now - 86400, cwd = "/work/ledger-app", title = "Move the cron", prompt = "The nightly cron skips a day" },
	{ file = "/s/c2.jsonl", at = sample.now - 2 * 86400, cwd = "/elsewhere/scratch", title = "Try a parser", prompt = "Compare two cron parsers" },
})
ui.closed_refused = true
r = derive("cron")
check("closed: turned off, it stays off for the search", not r.closed.on and #r.closed.all == 2 and #r.closed.orphans == 0)
TextEdit.set(Search.buffer(ui), "")
check("closed: a cleared search derives nothing", Search.derive(sample.list, {}, ui, sample.now) == nil)
check("closed: a cleared search ends the refusal", ui.closed_refused == nil)
r = derive("migration")
check("closed: live matches keep it off; the chip counts the matches", not r.closed.on and #r.closed.all == 1)
ui.search_open = true
ctx.closed = r.closed
check("closed: the open field shows +N closed", Fake.by_key(Row.render(ctx), "closed") ~= nil and string.find(Fake.text(Fake.by_key(Row.render(ctx), "closed")), "+1", 1, true) ~= nil)
ui.closed_on = true
r = derive("cron")
check("closed: on, every match", r.closed.on and not r.closed.auto and #r.closed.all == 2)
r = Search.derive(sample.list, {}, ui, sample.now, nil, function(cwd) return cwd == "/work/ledger-app" end)
check("closed: a folder out of view is left out", #r.closed.all == 1)
do
	local list = table.clone(sample.list)
	local remote = table.clone(sample.list.agents[1])
	remote.cwd, remote.project, remote.remote = "/tmp/away", "server", { host = "server", state = "ready" }
	list.agents = { remote }
	list.places = { { name = "app", cwd = "/tmp/app" }, { name = "data", cwd = "/private/var/data" }, { name = "finance", cwd = "/work/book" } }
	Archive.set({
		{ file = "a", cwd = "/private/tmp/app", title = "Backup plan", at = sample.now },
		{ file = "b", cwd = "/var/data", title = "Backup files", at = sample.now },
		{ file = "c", cwd = "/private/tmp/App", title = "Case receipt", at = sample.now },
		{ file = "d", cwd = "/private/tmp/away", title = "Server receipt", at = sample.now },
		{ file = "e", cwd = "/tmp/away", title = "Server receipt", at = sample.now },
		{ file = "f", cwd = "/work/book", title = "Local receipt", at = sample.now },
	})
	local past = { ["/tmp/app"] = { { file = "z", title = "Backup script", at = sample.now } } }
	local names = { app = "Tools", data = "Tools" }
	local function find(os_name)
		local env = getfenv(Search.derive)
		local saved = env.tern
		env.tern = { runtime = { os = os_name } }
		local result = Search.derive(list, past, ui, sample.now, nil, nil, names)
		env.tern = saved
		return result
	end
	TextEdit.set(Search.buffer(ui), "tools backup")
	local mac = find("macos")
	check("both macOS spellings find the display name and use the project card's folder",
		#mac.closed.all == 2 and #mac.closed.orphans == 0 and mac.past["/private/var/data"][1].file == "b")
	check("equal-time matches keep the explorer's file order", mac.past["/tmp/app"][1].file == "a" and mac.past["/tmp/app"][2].file == "z")
	TextEdit.set(Search.buffer(ui), "receipt")
	local distinct = find("macos")
	check("a different case or a remote-only card cannot take a local folder's results",
		#distinct.closed.orphans == 3 and distinct.projects.server == nil and distinct.projects.app == nil)
	TextEdit.set(Search.buffer(ui), "finance receipt")
	check("a project's own display name can differ from its folder", find("macos").past["/work/book"][1].file == "f")
	TextEdit.set(Search.buffer(ui), "backup")
	local linux = find("linux")
	check("distinct Linux folders stay on Other folders", #linux.closed.orphans == 2 and #linux.past["/tmp/app"] == 1)

	local place = { name = remote.project, cwd = remote.cwd }
	list.places = { place }
	local local_history = { { file = "g", title = "Postcode lookup", at = sample.now } }
	past[place.cwd] = local_history
	TextEdit.set(Search.buffer(ui), "postcode")
	local shared = find("linux")
	check("a visible place keeps its history on a card with only a remote agent",
		shared.projects.server ~= nil and #shared.projects.server == 0 and shared.past[remote.cwd][1].file == "g")
	list.folder_spheres = { [place.cwd] = { "personal" } }
	local hidden = Search.derive(list, past, ui, sample.now, { "work" })
	check("a hidden place cannot qualify a remote card for local history", hidden.projects.server == nil)
	place.cwd = "/tmp/different"
	check("the project name alone cannot qualify a remote folder", find("macos").projects.server == nil)
	place.cwd = "/private/tmp/away"
	past[remote.cwd], past[place.cwd] = nil, local_history
	local alias = find("macos")
	check("the local place's Mac alias supplies history under the card's spelling",
		alias.projects.server ~= nil and alias.past[remote.cwd][1].file == "g")
	check("Linux does not join these spellings", find("linux").projects.server == nil)
	TextEdit.set(Search.buffer(ui), "server receipt")
	check("the same local place qualifies closed matches on the card", #find("macos").past[remote.cwd] == 2)
	check("a remote-only path leaves both closed matches in Other folders", #find("linux").closed.orphans == 2)
end
ui.closed_on = nil
Archive.reset()

-- `+N in crews` counts the crews Find shows.
do
	local list = table.clone(sample.list)
	local root, member, other = table.clone(sample.list.agents[1]), table.clone(sample.list.agents[2]), table.clone(sample.list.agents[3])
	root.title, root.crew, root.own_lane, root.lane = "Lead zzz", root.pane, "needs", "needs"
	member.title, member.crew, member.hidden_in_crew, member.own_lane, member.lane = "Member", root.pane, true, nil, "working"
	other.title, other.crew, other.own_lane, other.lane = "Quokka task", nil, nil, "idle"
	list.agents = { root, member, other }
	list.crews = { { root = root.pane, members = { root.pane, member.pane }, edges = {}, lane = "needs", needs = { root.pane } } }
	list.facts = table.clone(list.facts)
	list.facts.in_crews = { needs = 0, working = 1, idle = 0 }
	local found = { view = "agents", lane = "needs", cursor = {}, drafts = {} }
	TextEdit.set(Search.buffer(found), "quokka")
	local shown = assert(Search.derive(list, {}, found, sample.now)).list
	check("a crew Find filtered out adds nothing to the working count", #shown.agents == 1 and shown.facts.in_crews.working == 0 and list.facts.in_crews.working == 1)
end

T.done()
