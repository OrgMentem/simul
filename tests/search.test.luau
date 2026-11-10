--!nonstrict
local Search = require("../lib/search")
local Route = require("../lib/route")
local TextEdit = require("../lib/textedit")
local Top = require("../lib/v_top")
local Lanes = require("../lib/v_lanes")
local Projects = require("../lib/v_projects")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local failures = 0
local function check(name, ok)
	if ok then print("ok " .. name) else failures += 1; print("FAIL " .. name) end
end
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
local ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, starts = {}, gen = "g", counter = 1 }
local ctx = { list = sample.list, ui = ui, now = sample.now, settings = { quick = {} } }
local function derive(query)
	TextEdit.set(Search.buffer(ui), query)
	local result = Search.derive(sample.list, { ["/work/ledger-app"] = {
		{ file = "past-a", title = "Old migration", at = sample.now - 1 },
		{ file = "past-b", title = "Release notes", at = sample.now - 2 },
	} }, ui, sample.now)
	ctx.visible, ctx.matched_projects, ctx.past = result.list, result.projects, result.past
	return result
end
local r = derive("migration")
check("only title match reaches lane navigation", #r.list.agents == 1 and r.list.agents[1].pane == 101)
check("past sessions filter by title", #r.past["/work/ledger-app"] == 1 and r.past["/work/ledger-app"][1].file == "past-a")
check("source list stays full for actions", #sample.list.agents == 11)
local order = Projects.order(ctx)
check("projects navigate matching agent and session", #order == 2 and order[1].pane == 101 and order[2].file == "past-a")
check("lane counts are matches", Top.counts(ctx.visible).needs == 1 and Top.counts(ctx.visible).working == 0)
r = derive("ledger-app")
check("project match keeps all its agents", #r.projects["ledger-app"] == 2)
check("project match keeps all past sessions", #r.past["/work/ledger-app"] == 2)
r = derive("release notes")
check("past-only match keeps project without unrelated agents", #r.list.agents == 0 and r.projects["ledger-app"] ~= nil and #r.projects["ledger-app"] == 0)
check("past-only project retains its plus field", #Fake.by_class(Projects.render(ctx), "ar-pnew") == 1)
r = derive("412")
check("message text does not match", #r.list.agents == 0 and next(r.projects) == nil)
check("empty search explains the hidden agents", string.find(Fake.text(Lanes.render(ctx)), "search hides the agents", 1, true) ~= nil)
check("hidden needs cards never claim all clear", string.find(Fake.text(Lanes.render(ctx)), "nothing waits", 1, true) == nil)
check("empty projects name the filter", string.find(Fake.text(Projects.render(ctx)), "the filter hides projects", 1, true) ~= nil)
do
	-- Background agents (the fleet lane's background part) match as agents do.
	local list = table.clone(sample.list)
	list.background = {
		{ pane = 4294967298, window = "2", title = "PILOT: Rotate the keys", project = "pilot", cwd = "/work/pilot", file = "/s1.jsonl", working = true, since = 0 },
		{ pane = 4294967302, window = "2", title = "LEDGER: Rebuild", project = "ledger-app", cwd = "/work/ledger-app", file = "/s2.jsonl", working = false, since = 0 },
	}
	TextEdit.set(Search.buffer(ui), "rotate")
	local found = Search.derive(list, {}, ui, sample.now)
	check("a background agent matches by title", #found.list.background == 1 and found.list.background[1].pane == 4294967298)
	TextEdit.set(Search.buffer(ui), "ledger-app")
	found = Search.derive(list, {}, ui, sample.now)
	check("a background agent matches by project, and the idle count (which holds the fleet) follows", #found.list.background == 1 and found.list.background[1].pane == 4294967302 and Top.counts(found.list).fleet == 0 and Top.counts(found.list).idle >= 1)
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
local closed = Top.render(ctx)
ui.search_open = true
local opened = Top.render(ctx)
check("field path survives opening", Fake.path(closed, "top.tabs.search.field.editor") ~= nil and Fake.path(opened, "top.tabs.search.field.editor") ~= nil)
check("no fleet tab (0.79.0: the fleet is in the idle lane)", Fake.by_key(opened, "t-fleet") == nil)
for _, id in { "v-agents", "v-projects", "t-needs", "t-working", "t-idle" } do
	local control = Fake.by_key(opened, id)
	check("search control has one focus action: " .. id, control ~= nil and Fake.act(control) == nil and #Fake.by_class(control, "ar-keep-tap") == 1)
end
local rows = Route.rows(Route.state(ctx))
check("search dock has only its two editor commands", #rows == 2 and rows[1].act == "search-keep" and rows[2].act == "search-clear")
ui.sheet = Route.sheet("keys")
check("sheet precedes search", act({ name = "escape" }) == "sheet-cancel")
ui.sheet = nil
Search.close(ui, true)
check("clear resets buffer and active icon", buf.text == "" and not Search.active(ui) and not ui.search_open)
if failures > 0 then error(tostring(failures) .. " failures") end
