--!nonstrict
-- Run with: luau tests/bare_omp.test.luau
-- An omp that runs without Simul's extension (lib/bare_omp.luau): when the
-- window says so, what the list carries, the row and its review, and the
-- restart that loads the extension.
local Bare = require("../lib/bare_omp")
local Fake = require("./helpers/fake_ui")
local Menus = require("../lib/menus")
local Model = require("../lib/model")
local Route = require("../lib/route")
local Sheets = require("../lib/v_sheets")
local U = require("../lib/view_ui")
local WModel = require("../lib/wmodel")
local sample = require("./samples/model")
require("../lib/ui").use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local function omp(pane, state, more)
	local agent = { pane = pane, state = state, since = 1, name = "Agent " .. pane, project = "p", cwd = "/w/p", program = "omp",
		launch = { pid = pane, version = "0.70.0", file = "/s/" .. pane .. ".jsonl", argv = { "omp" }, cwd = "/w/p" }, latest = "0.70.0" }
	for k, v in more or {} do agent[k] = v end
	return agent
end

do
	local a, facts = omp(1, "idle"), { at = 1 }
	check("a new omp has a minute to write its feed", not Bare.look(a, facts, 100) and not Bare.look(a, facts, 159))
	check("then it runs without the extension", Bare.look(a, facts, 160))
	local again = table.clone(a)
	again.launch = table.clone(a.launch)
	again.launch.pid = 99
	check("a restarted one has its minute again", not Bare.look(again, facts, 170))
	again.omp_session_file = "/home/.omp/profiles/other/agent/sessions/p/new.jsonl"
	check("a new session in the same process gets its own minute", not Bare.look(again, facts, 231) and Bare.look(again, facts, 291))
	local gone = omp(11, "idle")
	Bare.look(gone, facts, 231)
	Bare.keep({ [again.pane] = true })
	check("only a pane still on the list keeps its missing feed", Bare.look(again, facts, 292) and not Bare.look(gone, facts, 292))
	check("a feed ends it", Bare.look(a, facts, 100) == false and not Bare.look(a, { at = 1, feed = {} }, 300) and not Bare.look(a, facts, 301))
	local function never(name, agent, f)
		Bare.look(agent, f, 100)
		check(name, not Bare.look(agent, f, 1000))
	end
	never("a session whose feed lapsed has the extension", omp(2, "idle"), { at = 1, last = {} })
	local resumed, held = omp(12, "idle"), { at = 1, last = { pid = 12 } }
	never("nor does a lapse say it of the omp that wrote the feed", resumed, held)
	resumed.launch.pid = 13
	check("another omp that resumed the session can run without it", not Bare.look(resumed, held, 2000) and Bare.look(resumed, held, 2060))
	never("facts that did not come yet say nothing", omp(3, "idle"), nil)
	never("a Claude Code or Codex pane has no omp", omp(4, "idle", { launch = false }) and { pane = 4, state = "idle", program = "claude" }, facts)
	never("an omp on another host is not this host's", omp(5, "idle", { remote = {} }), facts)
	never("a hibernated one runs no omp", omp(6, "idle", { sleep = "asleep" }), facts)
	never("one with no session file cannot be read", omp(7, "idle", { launch = { pid = 7, argv = { "omp" } } }), facts)
	never("--no-extensions is the user's choice", omp(8, "idle", { launch = { pid = 8, file = "/s/8.jsonl", argv = { "omp", "--no-extensions" } } }), facts)
end

do
	local env = { HOME = "/home", OMP_PROFILE = "work", XDG_DATA_HOME = "/data" }
	local function profile(file, flag)
		local agent = omp(10, "idle")
		agent.launch.file = file
		agent.launch.argv[2] = flag
		return Bare.profile(agent, function(key) return env[key] end)
	end
	check("a named profile can differ from Tern's", profile("/home/.omp/profiles/test/agent/sessions/p/a.jsonl") == "/home/.omp/profiles/test/agent")
	check("XDG sessions still use the profile's config", profile("/data/omp/profiles/test/sessions/p/a.jsonl") == "/home/.omp/profiles/test/agent")
	check("an XDG default session does not inherit Tern's named profile", profile("/data/omp/sessions/p/a.jsonl") == "/home/.omp/agent")
	check("an unknown or redirected store says nothing about the profile", profile("/custom/a.jsonl") == nil
		and profile("/custom/agent/sessions/p/a.jsonl", "--session-dir=/custom/agent/sessions") == nil)
end

local function list_of(missing, feeds)
	local agents = { omp(1, "idle"), omp(2, "working"), omp(3, "idle", { launch = { pid = 3, version = "0.69.0", file = "/s/3.jsonl", argv = { "omp" }, cwd = "/w/p" } }), omp(4, "idle") }
	local raw = WModel.build({ window = "main", gen = "g", now = 5, agents = agents, queue = {}, others = {},
		turns = { panes = { ["4"] = { at = 5, feed = if feeds then { updated_at = 5 } else nil } } },
		bare = function(agent) return agent.pane < 4 end, no_extension = function() return missing end })
	return Model.read(raw), raw
end

do
	local list, raw = list_of(false)
	check("the list names the omps without it", list.agents[1].omp.bare == true and list.agents[2].omp.bare == true and list.agents[4].omp.bare == nil and list.facts.no_extension == nil)
	raw.agents[1].omp.bare = nil
	local other = select(2, list_of(false))
	check("and a change of it publishes the list", WModel.key(raw) ~= WModel.key(other))
	check("no omp has it when this profile lacks it", (list_of(true)).facts.no_extension == true)
	check("but not beside an omp that has it", (list_of(true, true)).facts.no_extension == nil)

	local row = Bare.settings_row(list)
	check("the row counts them and opens the review", string.find(Fake.text(row), "3 omp agents run without Simul's extension", 1, true) ~= nil and Fake.act(Fake.by_key(row, "review")) == "bare-review")
	check("it calls omp's guesses suggested replies", string.find(Fake.text(row), "suggested replies", 1, true) ~= nil and string.find(Fake.text(row), "guess", 1, true) == nil)
	local missing = list_of(true)
	check("one unconfirmed pane rules out a claim about every omp", not Fake.text(Bare.settings_row(missing)):find("No omp has", 1, true))
	table.remove(missing.agents, 4)
	local none = Bare.settings_row(missing)
	check("with no extension anywhere it says so and opens the install guide", string.find(Fake.text(none), "No omp has Simul's extension", 1, true) ~= nil and Fake.act(Fake.by_key(none, "guide")) == "bare-guide" and Fake.by_key(none, "review") == nil)
	check("with nothing to say there is no row", Bare.settings_row(sample.list) == nil and Bare.settings_row(nil) == nil)

	local targets = Route.bare_targets(list)
	check("the review lists the idle ones, on any omp version", #targets == 2 and targets[1].pane == 1 and targets[2].pane == 3)
	local sheet = Route.sheet("restart")
	local extra = Route.extra(sheet)
	extra.targets, extra.restart_reason = targets, "extension"
	local outcome = Route.outcome(sheet, nil)
	check("its confirm restarts them whatever their version", outcome.payload.reason == "feed" and outcome.payload.idle == true and #outcome.payload.targets == 2)
	local ctx = { list = list, now = 5, settings = {}, ui = { sheet = sheet, view = "agents", lane = "idle", cursor = {}, drafts = {} } }
	local review = Sheets.render(ctx)
	local text = Fake.text(review)
	check("it names the working one and why it stays", Fake.find(review, function(n) return n.p.head == "Restart 2 idle agents?" end) ~= nil and string.find(text, "Cannot restart now", 1, true) ~= nil and string.find(text, "Agent 2", 1, true) ~= nil and string.find(text, "Agent 4", 1, true) == nil)

	check("one card's restart takes that agent", #Route.targets(list, 1) == 1 and Route.targets(list, 1)[1].bare == true)
	check("its restart asks first: without a feed its background work is unknown", not Route.restart_at_once(Route.targets(list, 1)))
	check("and the review says that Simul cannot check it", string.find(text, "cannot check for background jobs", 1, true) ~= nil)
	local single = Route.sheet("restart", 1)
	Route.extra(single).targets = Route.targets(list, 1)
	ctx.ui.sheet = single
	check("so does the sheet of the one", string.find(Fake.text(Sheets.render(ctx)), "cannot check for background jobs", 1, true) ~= nil)
	local function confirm() return #Fake.by_key(Sheets.render(ctx), "confirm").c end
	local with = confirm()
	single.cancel = true
	check("⏎ is on Restart only while it restarts", with == 2 and confirm() == 1)
	check("the review of older omps stays as it was", #Route.targets(list) == 1 and Route.targets(list)[1].pane == 3)

	local function menu(l, i)
		local words, ids = {}, {}
		for _, item in Menus.agent(l.agents[i], "agents", 5, nil, nil, nil, nil, nil, l) do
			if type(item) == "table" then table.insert(words, item.header or item.label or ""); table.insert(ids, item.id or "") end
		end
		return table.concat(words, "\n"), table.concat(ids, "\n")
	end
	local words, ids = menu(list, 1)
	check("an idle card's menu gives the reason and the restart", string.find(words, Bare.WORDS, 1, true) ~= nil and string.find(words, "Restart for live details", 1, true) ~= nil and string.find(ids, "restart=1", 1, true) ~= nil)
	words, ids = menu(list, 2)
	check("a working card's menu gives only the reason", string.find(words, Bare.WORDS, 1, true) ~= nil and string.find(ids, "restart=", 1, true) == nil)
	words, ids = menu(list, 3)
	check("an older omp has one restart, not two", select(2, string.gsub(ids, "restart=3", "")) == 1)
	words, ids = menu((list_of(true)), 1)
	check("no restart is offered that cannot help", string.find(words, Bare.WORDS, 1, true) ~= nil and string.find(ids, "restart=", 1, true) == nil)
	do
		local function window(pane, name, absent, fed)
			local agent = omp(pane, "idle")
			agent.launch.file = "/home/.omp/profiles/" .. name .. "/agent/sessions/p/a.jsonl"
			local agents = { agent }
			local turns = { panes = {} }
			if fed then
				table.insert(agents, omp(40, "idle"))
				turns.panes["40"] = { at = 5, feed = { updated_at = 5 } }
			end
			return WModel.build({ window = name, gen = "g", now = 5, agents = agents, queue = {}, others = {}, turns = turns,
				bare = function(a) return a.pane == pane end,
				no_extension = function(a)
					assert(Bare.profile(a, function() return nil end) == "/home/.omp/profiles/" .. name .. "/agent")
					return absent
				end })
		end
		local work = window(10, "work", false, true)
		local home = window(20, "home", true, false)
		local function together(left, right)
			return Model.read(WModel.merge(Model.read(left), { Model.read(right) }, 5))
		end
		for _, merged in { together(work, home), together(home, work) } do
			local settings = Bare.settings_row(merged)
			check("the guide and review coexist across windows", Fake.act(Fake.by_key(settings, "guide")) == "bare-guide"
				and Fake.act(Fake.by_key(settings, "review")) == "bare-review" and not Fake.text(settings):find("No omp has", 1, true))
			local live = Route.bare_targets(merged)
			check("only the profile with a link can benefit from a restart", #live == 1 and live[1].pane == 10 and #Route.targets(merged, 20) == 0)
			for i, agent in merged.agents do
				local labels, actions = menu(merged, i)
				if agent.pane == 20 then
					check("the missing profile offers install help even beside a live feed", actions:find("bare-guide", 1, true) and not actions:find("restart=", 1, true))
				elseif agent.pane == 10 then
					check("the installed profile keeps its restart", labels:find("Restart for live details", 1, true) and not actions:find("bare-guide", 1, true))
				end
			end
			local review_sheet = Route.sheet("restart")
			local state = Route.extra(review_sheet)
			state.targets, state.restart_reason = live, "extension"
			ctx.ui.sheet, ctx.list = review_sheet, merged
			check("the review explains why the other profile stays", Fake.text(Sheets.render(ctx)):find("Install or enable", 1, true) ~= nil)
		end
		local unknown = window(10, "work", nil, true)
		check("learning that a profile can load the feed publishes even beside a live feed", WModel.key(unknown) ~= WModel.key(work))
		local old = Model.read(unknown)
		local labels, actions = menu(old, 1)
		check("an unknown profile gets help and a conditional restart", actions:find("bare-guide", 1, true) and actions:find("restart=10", 1, true)
			and not labels:find("Restart for live details", 1, true) and not Route.restart_at_once(Route.targets(old, 10)))
		check("one missing profile cannot hide another's unknown answer", together(home, window(10, "work", nil, false)).facts.no_extension == nil)
		check("a mixed list needs no live feed to preserve a restart", together(window(10, "work", false, false), home).facts.no_extension == nil)
	end
	local lost = Model.read(raw)
	lost.agents[2].omp.bare, lost.agents[2].undrawn = true, true
	local own = Route.sheet("restart", 2)
	Route.extra(own).targets = Route.targets(lost, 2)
	outcome = Route.outcome(own, nil)
	check("a working one that Tern stopped drawing keeps its own restart", #outcome.payload.targets == 1 and outcome.payload.reason == nil)
	words = menu(list, 4)
	check("an omp that has it says nothing", string.find(words, Bare.WORDS, 1, true) == nil)
end

T.done()
