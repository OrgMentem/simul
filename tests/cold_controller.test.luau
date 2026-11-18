-- Run with: luau tests/cold_controller.test.luau
-- Synthetic receipts and clocks; no process, session or network access.
local V = require("../lib/v_cold")
local Reply = require("../lib/reply")
local Bridge = require("../lib/cold_window")
local Cold = require("../lib/cold")
local Feed = require("../lib/feed")
local Model = require("../lib/model")
local WModel = require("../lib/wmodel")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local failures = 0
local function check(name: string, ok: boolean)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
local OPUS, SONNET = "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5"
local function make()
	local now, timers, calls, writes, encoded = 0, {}, {}, {}, {}
	local store = { model_roles = { slow = OPUS, default = SONNET }, cold_catalog_v1 = { models = {
		[OPUS] = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } },
		[SONNET] = { name = "Sonnet", window = 1000000, cost = { input = 2, output = 10, cacheRead = 0.1, cacheWrite = 2.5 } },
	} } }
	local api = { now = function() return now end,
		kv = { get = function(k) return store[k] end, set = function(k, v) store[k] = v end },
		getenv = function(k) return if k == "TERN_CONFIG_DIR" then "/tmp/tern-sandbox/simul/controller/config" else nil end,
		plugin = { data = "/tmp/controller-data" }, log = { warn = function() end },
		json = { null = {}, encode = function(value) table.insert(encoded, value); return "{}" end },
		timer = function(ms, fn) table.insert(timers, { at = now + ms, fn = fn }) end,
		process = { run = function(argv, opts, cb) table.insert(writes, { argv = argv, opts = opts }); cb({ status = 0 }) end },
	}
	getfenv(V.act).tern = api
	local agent = { pane = 7, omp_session = "session", session_file = "/fixture/session.jsonl", state = "idle", since = 1, cwd = "/fixture", title = "Fixture",
		model_key = OPUS, current_model = OPUS, model = "claude-opus-5-5", context = 0.037, context_total = "1M", context_tokens = 37000,
		cache = { tone = "cold", ttl = 3600 }, compaction = { id = "summary", method = "remote", reason = "idle", at = 1,
			before = 369000, after = 37000, goals = {}, cover = 0.22, user_since = 0, undo = "ok" } }
	local roster = { pane = 101, list = { agents = { agent }, window = "main" }, ui = { drafts = {}, gen = "fixture", counter = 0 }, cx = { render = function() end } }
	local function advance(to)
		while true do
			local index, earliest = nil, math.huge
			for i, timer in timers do if timer.at < earliest then index, earliest = i, timer.at end end
			if index == nil or earliest > to then break end
			local timer = table.remove(timers, index)
			now = earliest
			timer.fn()
		end
		now = to
	end
	return roster, agent, calls, advance, writes, encoded, store
end

do
	-- A cold card with no summary: a choice runs at once. The move to the
	-- cheaper role goes as the menu's role switch (Ctrl+P,
	-- lib/role_switch.luau); the step waits until omp counts the session on
	-- that role.
	local roster, agent, calls, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	local function run(act, value) table.insert(calls, { act = act, value = value }) end
	check("popup action is handled", V.act(roster, "cold-go", "7:compact:move", run) == true)
	check("the role switch goes first, by role", #calls == 1 and calls[1].act == "role-switch" and calls[1].value == "7:default")
	advance(3000)
	check("no context step before omp is on the role", #calls == 1)
	agent.current_model, agent.model_role = SONNET, "default"
	advance(3300)
	check("the role reached unlocks the context step", #calls == 2 and calls[2].value == "7:compact remote")
end

do
	local roster, agent, calls, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	V.act(roster, "cold-go", "7:compact:move", function(act, value) table.insert(calls, { act = act, value = value }) end)
	advance(30400)
	agent.current_model, agent.model_role = SONNET, "default"
	advance(60000)
	check("after 30 s without the role, no context step runs", #calls == 1)
end

-- A send's commands: each gets its receipt at once.
local function receipts(roster: any, agent: any, calls: { any }): (string) -> ()
	return function(text)
		table.insert(calls, text)
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.last_sent = "c" .. #calls, "sent", "/" .. text
	end
end

do
	-- With the summary a choice is the plan: it runs nothing, the line names
	-- it, and the next send runs it with no judge and no question.
	local roster, agent, calls, advance, writes, encoded, store = make()
	local sent = {}
	check("a pick is handled", V.act(roster, "cold-pick", "7:snap", function() end) == true)
	check("a pick runs nothing", #calls == 0)
	check("the line names the plan", V.line({ ui = roster.ui, now = 1 }, agent).p.total == "on send: snapcompact")
	V.hold(roster, agent, "Go on with the fetch.", function(text) table.insert(sent, text) end, receipts(roster, agent, calls))
	check("the planned send asks no judge", store[Bridge.request_key(roster.pane)] == nil)
	check("the plan's step goes first", #calls == 1 and calls[1] == "simul-uncompact snapcompact" and #sent == 0)
	agent.compaction = { id = "snap", method = "snapcompact", reason = "manual", at = 3, goals = {}, user_since = 0, undo = "ok" }
	advance(1000)
	check("then the message", #sent == 1 and sent[1] == "Go on with the fetch.")
	check("any sandbox isolates logs with fixtures off", string.find(writes[1].argv[3], "/tmp/controller-data/cold-offers.jsonl", 1, true) ~= nil and string.find(writes[1].argv[3], "$HOME", 1, true) == nil)
	check("the log records the planned choice", encoded[1].event == "choice" and encoded[1].choice == "snap")
	local roster2, agent2 = make()
	V.act(roster2, "cold-pick", "7:keep", function() end)
	check("a kept summary is a plan too", V.line({ ui = roster2.ui, now = 1 }, agent2).p.total == "on send: keep summary")
	V.act(roster2, "cold-pick", "7:keep", function() end)
	check("Done again keeps the plan", V.line({ ui = roster2.ui, now = 1 }, agent2).p.total == "on send: keep summary")
end

do
	local now = os.time()
	local modern, legacy = "/feeds/simul", "/feeds/tern-radar" -- rename transition (Agent Radar → Simul): remove in phase 3
	local names = { [modern] = "simul-uncompact", [legacy] = "radar-uncompact" } -- rename transition (Agent Radar → Simul): remove in phase 3
	for dir, expected in names do
		local roster, fixture, calls = make()
		local path = "/fixture/date_session.jsonl"
		local reader = Feed.new({
			dir = modern, legacy_dir = legacy,
			read = function(file) return file end,
			decode = function(file)
				if file ~= dir .. "/session.json" then return nil end
				return {
					schema = 1, writer = "tern-radar-feed", session_id = "session", session_file = path,
					pid = 42, bound_at = now - 1, updated_at = now, seq = 1, rev = 1, heartbeat_s = 60,
					state = "idle", state_since = now - 1, compacting = false, retrying = false,
					run = { will_continue = false }, step = {}, turn = { working = false }, tools = {}, subagents = {},
					model = OPUS, context = { tokens = 37000 }, compaction = fixture.compaction,
				}
			end,
			run = function(_, _, cb) cb({ status = 0, stdout = "42\n", stderr = "" }) end,
		})
		reader:poll({ path }, now)
		local feed = assert(reader:read(path, now))
		roster.list = assert(Model.read(WModel.build({
			now = now, window = "main", gen = "fixture", queue = {}, others = {},
			agents = { { name = "Fixture", pane = 7, project = "Fixture", cwd = "/fixture",
				state = "idle", since = now - 1, focused = false, alert = false, omp_session = feed.session_id,
				cache = { source = "measured", last = now - 3601, ttl = 3600 } } },
			turns = { schema = 2, at = now, panes = { ["7"] = Feed.facts(feed, now) } },
		})))
		local agent = roster.list.agents[1]
		V.act(roster, "cold-pick", "7:snap", function() end)
		V.hold(roster, agent, "Go on.", function() end, receipts(roster, agent, calls))
		check("cold-return uses the feed folder's slash command: " .. dir,
			#calls == 1 and Reply.draft(roster.ui, agent, 1).last_sent == "/" .. expected .. " snapcompact")
	end
end

-- A send with no plan: the judge's verdict, then the drawer or the send.
local function judged(jev: number, ask: string?, message: string?)
	local roster, agent, calls, advance, _, _, store = make()
	if ask ~= nil then store[Cold.SETTINGS_KEY] = { cost = 1, ask = ask } end
	local sent = {}
	message = message or "Use the earlier decision and preserve the field names in the agreed plan."
	V.hold(roster, agent, message, function(text) table.insert(sent, text) end, receipts(roster, agent, calls))
	local request = store[Bridge.request_key(roster.pane)]
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, message :: string, { ok = true, unrecoverable = jev }) }
	advance(100)
	return roster, agent, calls, advance, sent
end
-- The drawer in the card (with the summary the choices are not in the layer).
local function drawer_node(roster: any, agent: any): any
	agent.lane = agent.lane or "needs"
	local out = {}
	V.decorate({ ui = roster.ui, now = 1 }, agent, out)
	return Fake.find({ k = "col", p = {}, c = out }, function(node) return Fake.has_class(node, "ar-cold-ask") end)
end
local function drawer(roster: any, agent: any): boolean
	return drawer_node(roster, agent) ~= nil and V.popover({ ui = roster.ui, now = 1 }, agent, "main.a7") == nil
end
-- The words of a drawer: its texts, its rows' labels and details, and the Review's answers.
local function words(node: any): string
	local t = { Fake.text(node) }
	Fake.walk(node, function(n)
		for _, field in { "label", "detail" } do
			if type(n.p[field]) == "table" then for _, span in n.p[field] do table.insert(t, span.t) end end
		end
		if n.k == "kv" then for _, item in n.p.items or {} do table.insert(t, item.k); for _, span in item.v do table.insert(t, span.t) end end end
	end)
	return table.concat(t, " ")
end
do
	local roster, agent, _, _, sent = judged(0.1, "always", "Where are we?")
	check("\"Every time\" opens the drawer even when the judge keeps the summary", #sent == 0 and drawer(roster, agent))
	V.act(roster, "cold-pop", "7", function() end)
	check("closing that drawer cancels the send", #sent == 0 and not drawer(roster, agent) and not V.held(roster.ui, 7))
	local roster2, agent2, _, _, sent2 = judged(0.1, nil, "Where are we?")
	check("by default (When unsure) a sure keep sends with the summary", #sent2 == 1 and not drawer(roster2, agent2))
	local roster3, agent3, calls3, _, sent3 = judged(0.65, nil)
	check("by default a sure snapcompact runs without asking, then the message waits for it",
		#sent3 == 0 and not drawer(roster3, agent3) and calls3[1] == "simul-uncompact snapcompact")
	local node3 = Fake.find({ k = "col", p = {}, c = (function() local out = {}; agent3.lane = "needs"; V.decorate({ ui = roster3.ui, now = 1 }, agent3, out); return out end)() },
		function(node) return Fake.has_class(node, "ar-cold-held-t") end)
	check("its row says the recommendation was followed", node3 ~= nil and string.find(node3.p.text, "Recommended:", 1, true) ~= nil)
	local roster4, agent4, calls4, _, sent4 = judged(0.35, nil)
	local node4 = drawer_node(roster4, agent4)
	check("a verdict in the grey band asks", #sent4 == 0 and #calls4 == 0 and node4 ~= nil)
	check("the held drawer opens on the Review with the recommendation answered", node4 ~= nil and Fake.by_key(node4, "answers") ~= nil
		and string.find(words(node4), "Recommended", 1, true) ~= nil and Fake.by_key(node4, "done").p.actions.click == "cold-pick=7:snap")
	local roster5, agent5, calls5 = judged(0.35, "follow")
	check("\"Never\" follows even an unsure recommendation", calls5[1] == "simul-uncompact snapcompact" and not drawer(roster5, agent5))
end

do
	-- A role switch during the judge's wait: Simul asks rather than follows.
	local roster, agent, calls, advance, _, _, store = make()
	local message = "Use the earlier decision and preserve the field names in the agreed plan."
	V.hold(roster, agent, message, function() end, receipts(roster, agent, calls))
	local request = store[Bridge.request_key(roster.pane)]
	agent.current_model, agent.model_role = SONNET, "default"
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, message, { ok = true, unrecoverable = 0.65 }) }
	advance(100)
	check("a role changed during the wait asks instead of following", #calls == 0 and drawer(roster, agent))
end

do
	-- "Always follow the recommendation" on the Review: it runs now and sets the setting.
	local roster, agent, calls, _, sent = judged(0.65, "always")
	local node = drawer_node(roster, agent)
	local link = if node ~= nil then Fake.by_key(node, "follow") else nil
	check("the Review offers to always follow the recommendation", #sent == 0 and link ~= nil and Fake.act(link) == "cold-follow=7:snap")
	local store = getfenv(V.act).tern.kv
	V.act(roster, "cold-follow", "7:snap", function() end)
	check("following takes the recommendation now and sets \"Never\"", calls[1] == "simul-uncompact snapcompact" and store.get(Cold.SETTINGS_KEY).ask == "follow")
end

do
	-- A pick while the send waits for the judge: that send is cancelled, so
	-- the judge's verdict cannot send the message without the step.
	local roster, agent, calls, advance, _, _, store = make()
	store[Cold.SETTINGS_KEY] = { cost = 1, ask = "snap" }
	local sent = {}
	V.hold(roster, agent, "Where are we?", function(text) table.insert(sent, text) end, receipts(roster, agent, calls))
	local request = store[Bridge.request_key(roster.pane)]
	V.act(roster, "cold-pick", "7:snap", function() end)
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, "Where are we?", nil) }
	advance(9000)
	check("a pick during the judge's wait cancels that send", #sent == 0 and #calls == 0 and V.line({ ui = roster.ui, now = 1 }, agent).p.total == "on send: snapcompact")
	-- The next send runs the plan.
	V.hold(roster, agent, "Go on.", function(text) table.insert(sent, text) end, receipts(roster, agent, calls))
	check("a plan's step waits for nothing else", #calls == 1)
	local roster2, agent2, calls2, _, _, _ = make()
	local sent2 = {}
	V.act(roster2, "cold-pick", "7:keep", function() end)
	agent2.compaction = table.clone(agent2.compaction); agent2.compaction.id = "other"
	V.hold(roster2, agent2, "Go on.", function(text) table.insert(sent2, text) end, receipts(roster2, agent2, calls2))
	check("a plan for another summary is not used", #calls2 == 0)
end

-- Snapcompact refused (the feed's restore outcome): the full context stays,
-- so Simul sends /shake before the held message; a finished snapcompact does not.
local function held_snap(outcome: string?)
	local roster, agent, calls, advance, sent = judged(0.65, nil)
	V.act(roster, "cold-pick", "7:snap", function() end)
	agent.compaction = nil
	agent.restore = { from = "summary", outcome = "running", at = 2 }
	advance(400)
	local before = #calls + #sent
	if outcome == "refused" then
		agent.restore = { from = "summary", outcome = "refused", at = 3 }
	else
		agent.compaction = { id = "snap", method = "snapcompact", reason = "manual", at = 3, goals = {}, user_since = 0, undo = "ok" }
	end
	advance(1000)
	return calls, sent, before
end
do
	local calls, sent, before = held_snap("refused")
	check("nothing follows snapcompact while it runs", before == 1 and calls[1] == "simul-uncompact snapcompact")
	check("a refused snapcompact shakes, then sends the held message", #calls == 2 and calls[2] == "shake" and #sent == 1)
	calls, sent = held_snap(nil)
	check("a finished snapcompact sends without a shake", #calls == 1 and #sent == 1)
end

do
	local roster, agent, calls, advance, _, _, store = make()
	store[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	local submitted = "Use the earlier decision and preserve the field names in the agreed plan."
	agent.prediction = submitted
	local draft = Reply.draft(roster.ui, agent, 1)
	local received = nil
	check("the submitted prediction is not typed text", draft.buf.text == submitted and Reply.typed(draft) == "")
	check("a prediction waits for the recommendation", V.hold(roster, agent, submitted, function(text)
		received = text
		local record = Reply.action(roster.ui, draft, roster.pane, 1, nil, nil, nil, text)
		if record ~= nil then table.insert(calls, record) end
	end, function() end))
	agent.prediction = nil
	Reply.sync(draft, nil)
	check("omp can remove the prediction during the wait", draft.buf.text == "" and Reply.typed(draft) == "")
	local request = store[Bridge.request_key(roster.pane)]
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, submitted, { ok = true, unrecoverable = 0.65 }) }
	advance(100)
	V.act(roster, "cold-pick", "7:keep", function() end)
	check("the held send uses the captured prediction", received == submitted and #calls == 1 and calls[1].payload.text == submitted)
	check("the send keeps the captured text until its receipt", draft.sent_text == submitted and draft.buf.text == submitted)
end

do
	local roster, agent, calls, advance = make()
	local submitted = "Keep the earlier decision and its exact field names."
	agent.prediction = submitted
	local draft = Reply.draft(roster.ui, agent, 1)
	V.hold(roster, agent, submitted, function(text) table.insert(calls, text) end, function() end)
	agent.prediction = nil
	Reply.sync(draft, nil)
	V.cancel(roster, agent.pane)
	check("cancelling restores a vanished prediction as user text", draft.buf.text == submitted and draft.predicted == nil)
	advance(8000)
	check("a cancelled prediction never sends", #calls == 0)
	Reply.clear(draft)
	agent.prediction = submitted
	Reply.sync(draft, submitted)
	V.hold(roster, agent, submitted, function(text) table.insert(calls, text) end, function() end)
	Reply.replace(draft, "My new draft")
	V.cancel(roster, agent.pane)
	check("cancelling keeps a later edit", draft.buf.text == "My new draft")
end

do
	-- The full context still cached: a send with no plan asks at once, with
	-- no judge, on the Context step, the keys on the recommended row
	-- (Cold.decide_warm); "Never" follows it.
	local roster, agent, calls, _, _, _, store = make()
	agent.cache.undo_until = os.time() + 3000
	local held = {}
	V.hold(roster, agent, "Go on with the fetch.", function(text) table.insert(held, text) end, receipts(roster, agent, calls))
	local node = drawer_node(roster, agent)
	check("a send while the full context is cached asks at once, with no judge", #calls == 0 and #held == 0 and store[Bridge.request_key(roster.pane)] == nil and node ~= nil)
	check("it opens on the Context step, the summary recommended (work ahead unknown)", node ~= nil and string.find(words(node), "Your message waits", 1, true) ~= nil
		and Fake.by_key(node, "warm-summary") ~= nil and string.find(words(Fake.by_key(node, "warm-summary")), "Recommended", 1, true) ~= nil)
	local roster2, agent2, calls2, _, _, _, store2 = make()
	store2[Cold.SETTINGS_KEY] = { cost = 1, ask = "follow" }
	agent2.cache.undo_until = os.time() + 3000
	V.calls = function() return 2 end
	V.hold(roster2, agent2, "Go on with the fetch.", function() end, receipts(roster2, agent2, calls2))
	check("\"Never\" after a short last turn restores the full context", calls2[1] == "simul-uncompact full" and not drawer(roster2, agent2))
	V.calls = function() return nil end
	local roster3, agent3, calls3 = make()
	agent3.cache.undo_until = os.time() + 3000
	agent3.compaction.before = 780000
	V.hold(roster3, agent3, "Where are we?", function() end, receipts(roster3, agent3, calls3))
	local node3 = drawer_node(roster3, agent3)
	check("near the window the full context row warns", #calls3 == 0 and node3 ~= nil and string.find(words(node3), "Near the window", 1, true) ~= nil)
end

do
	-- The drawer's steps by keys: 2 takes the summary, 1 the agent's role
	-- (first, "(current)"), ⏎ keeps the summary, ⏎ on the Review is Done.
	local roster, agent = make()
	agent.cache.undo_until = os.time() + 3000
	roster.ui.open = 7
	V.act(roster, "cold-pop", "7", function() end)
	check("the drawer opens at the context step", drawer_node(roster, agent) ~= nil)
	local function key(k: any) return V.key(roster, k, function() end) end
	key({ name = "2", text = "2" })
	local node = drawer_node(roster, agent)
	local stay = if node ~= nil then Fake.by_key(node, "m-stay") else nil
	check("the model step lists the agent's role first, as current", stay ~= nil and stay.p.label[1].t == "slow (current)")
	key({ name = "1", text = "1" })
	key({ name = "enter" })
	check("the review shows before anything runs", V.line({ ui = roster.ui, now = 1 }, agent).p.total ~= "on send: keep summary")
	key({ name = "enter" })
	check("⏎ on the review makes the plan and closes the drawer", V.line({ ui = roster.ui, now = 1 }, agent).p.total == "on send: keep summary" and drawer_node(roster, agent) == nil)
end

do
	local roster, agent = make()
	local draft = Reply.draft(roster.ui, agent, 1)
	local submitted = "See " .. require("../lib/images").ICON .. "#1"
	Reply.replace(draft, "A newer field value")
	draft.buf.images = { "/fixture/image.png" }
	local record = Reply.action(roster.ui, draft, roster.pane, 1, nil, nil, nil, submitted)
	check("a frozen field send does not read the current field text", record ~= nil and record.payload.text == "See @/fixture/image.png")
	check("a frozen field send keeps normal image expansion", draft.sent_text == submitted)
end
if failures > 0 then error(tostring(failures) .. " failures") end
