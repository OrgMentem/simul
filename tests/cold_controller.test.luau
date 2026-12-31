-- Run with: luau tests/cold_controller.test.luau
-- Synthetic receipts and clocks; no process, session or network access.
local V = require("../lib/v_cold")
local Sheet = require("../lib/compact_sheet")
local Reply = require("../lib/reply")
local Bridge = require("../lib/cold_window")
local Cold = require("../lib/cold")
local Fake = require("./helpers/fake_ui")
require("../lib/ui").use(Fake.ui)
local T = require("./helpers/check")
local Moves = require("../lib/moves")
local check = T.check
local OPUS, SONNET = "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5"
local UNCOMPACT = "simul-uncompact"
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
	getfenv(Sheet.act).tern = api
	local agent = { pane = 7, omp = { version = "19.5.1" }, omp_session = "session", session_file = "/fixture/session.jsonl", state = "idle", since = 1, cwd = "/fixture", title = "Fixture",
		model_key = OPUS, current_model = OPUS, model = "claude-opus-5-5", context = 0.037, context_total = "1M", context_tokens = 37000,
		cache = { tone = "cold", ttl = 3600 }, compaction = { id = "summary", method = "remote", reason = "idle", at = 1,
			before = 369000, after = 37000, goals = {}, cover = 0.22, user_since = 0, undo = "ok" } }
	local roster = { pane = 101, list = { agents = { agent }, window = "main" }, sent_out = {}, folds = {}, ui = { drafts = {}, gen = "fixture", counter = 0 }, cx = { render = function() end } }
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

-- A send's commands: each gets its receipt at once.
local function receipts(roster: any, agent: any, calls: { any }): (string) -> ()
	return function(text)
		table.insert(calls, text)
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.last_sent = "c" .. #calls, "sent", "/" .. text
	end
end

-- A cold card without omp's idle summary: a pick in the sheet before your
-- message (lib/compact_sheet.luau) runs nothing; the next send runs its
-- command, cancels omp's own step (`cold-skip`), then sends the message.
local function picked(way: string): ({ string }, { string }, { string }, any, any, (number) -> ())
	local roster, agent, calls, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	local order, acts = {}, {}
	local function run(act: string, value: string?) table.insert(acts, act .. "=" .. (value or "")); table.insert(order, act) end
	V.act(roster, "cold-pick", "7:" .. way, run)
	return order, acts, calls, roster, agent, advance
end
do
	local order, acts, calls, roster, agent, advance = picked("smolscan")
	check("a pick for a cold card without the summary runs nothing and names the way", #acts == 0 and #calls == 0 and V.choice(roster.ui, agent) == "smolscan")
	local sent = {}
	check("the next send is held for the pick",
		V.hold(roster, agent, "Go on.", function(text) table.insert(sent, text); table.insert(order, "message") end, receipts(roster, agent, calls)) == true and V.held(roster.ui, 7))
	check("the pick's command runs first, the message waits", #calls == 1 and calls[1] == "compact smolscan" and #sent == 0)
	advance(1000)
	check("then omp's own step is cancelled, then the message goes", table.concat(order, " ") == "cold-skip message" and acts[1] == "cold-skip=7" and sent[1] == "Go on.")
	check("the pick serves one send", V.choice(roster.ui, agent) == nil and not V.held(roster.ui, 7))
end
do
	local order, _, calls, roster, agent = picked("none")
	local sent = {}
	V.hold(roster, agent, "Go on.", function(text) table.insert(sent, text); table.insert(order, "message") end, receipts(roster, agent, calls))
	check("Send as is runs no command: omp's own step is cancelled, then the message goes", #calls == 0 and table.concat(order, " ") == "cold-skip message" and sent[1] == "Go on.")
	local _, _, calls2, roster2, agent2 = picked("summary")
	V.hold(roster2, agent2, "Go on.", function() end, receipts(roster2, agent2, calls2))
	check("the summary is omp's /compact remote", calls2[1] == "compact remote")
	local _, acts3, calls3, roster3, agent3 = picked("smolscan")
	V.act(roster3, "cold-pick", "7:default", function() end)
	check("a pick of omp's own step clears the pick: the send goes as omp would",
		V.choice(roster3.ui, agent3) == nil and V.hold(roster3, agent3, "Go on.", function() end, receipts(roster3, agent3, calls3)) == false and #calls3 == 0 and #acts3 == 0)
	local _, _, calls4, roster4, agent4 = picked("shake")
	agent4.omp_session = "another"
	check("a pick made in another session is not used",
		V.hold(roster4, agent4, "Go on.", function() end, receipts(roster4, agent4, calls4)) == false and #calls4 == 0 and V.choice(roster4.ui, agent4) == nil)
	local _, _, _, roster6, agent6 = picked("shake")
	agent6.omp_session = "another"
	check("a pick of another session is not shown", V.choice(roster6.ui, agent6) == nil, V.choice(roster6.ui, agent6))
	local roster7, agent7 = make()
	V.act(roster7, "cold-pick", "7:snap", function() end)
	agent7.omp_session, agent7.compaction = "another", nil
	check("nor is a plan for another session's summary", V.choice(roster7.ui, agent7) == nil, V.choice(roster7.ui, agent7))
	local roster8, agent8 = make()
	V.act(roster8, "cold-pick", "7:full", function() end)
	local planned = V.choice(roster8.ui, agent8)
	agent8.compaction = table.clone(agent8.compaction)
	agent8.compaction.unread = true
	check("nor is a plan for a summary that the model cannot read", planned == "full" and V.choice(roster8.ui, agent8) == nil, V.choice(roster8.ui, agent8))
	V.act(roster8, "cold-pick", "7:none", function() end)
	agent8.compaction = table.clone(agent8.compaction)
	agent8.compaction.unread = nil
	check("a newer pick replaces the plan for good, also when the summary is read again", V.choice(roster8.ui, agent8) ~= "full", V.choice(roster8.ui, agent8))
	local _, _, calls5, roster5, agent5, advance5 = picked("snapcompact")
	local sent5 = {}
	V.hold(roster5, agent5, "Go on.", function(text) table.insert(sent5, text) end, function(text) table.insert(calls5, text) end)
	advance5(1000)
	check("a command with no receipt sends nothing and holds no send", #calls5 == 1 and #sent5 == 0 and not V.held(roster5.ui, 7))
end

do
	-- A fork can carry the same summary back onto the same pane.
	local roster, agent, calls, _, _, _, store = make()
	V.act(roster, "cold-pick", "7:full", function() end)
	agent.compaction = table.clone(agent.compaction)
	check("the same session and summary keep a plan across polls", V.choice(roster.ui, agent) == "full")
	agent.omp_session = "fork"
	check("the fork does not show its source's plan", V.choice(roster.ui, agent) == nil)
	V.hold(roster, agent, "Go on.", function() end, receipts(roster, agent, calls))
	check("the fork asks the judge instead of running a restore", #calls == 0 and store[Bridge.request_key(roster.pane)] ~= nil)
	local other, copy = make()
	V.act(other, "cold-pick", "7:snap", function() end)
	copy.omp_session = "fork"
	check("the context line drops the old plan too", V.line({ ui = other.ui, now = 1 }, copy).p.total ~= "on send: snapcompact")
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
	check("the plan sends the shared restore command first", #calls == 1 and calls[1] == UNCOMPACT .. " snapcompact" and #sent == 0)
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

-- The sheet that asks before the send (lib/compact_sheet.luau) for a send
-- Simul holds, and its layer.
local function drawer(roster: any, _agent: any): boolean
	return V.popped(roster.ui, 7)
end
local function sheet(roster: any, agent: any): any
	return Sheet.layer({ ui = roster.ui, list = roster.list, now = os.time() }, agent)
end
-- A send with no plan: the judge's verdict, then the drawer or the send.
local function judged(jev: number, ask: string?, message: string?, own: boolean?)
	local roster, agent, calls, advance, _, _, store = make()
	if ask ~= nil then store[Cold.SETTINGS_KEY] = { cost = 1, ask = ask } end
	local sent = {}
	message = message or "Use the earlier decision and preserve the field names in the agreed plan."
	V.hold(roster, agent, message, function(text) table.insert(sent, text) end, receipts(roster, agent, calls), nil, own)
	local request = store[Bridge.request_key(roster.pane)]
	store[Bridge.result_key(roster.pane)] = { id = request.id, decision = Cold.decide(agent.compaction, message :: string, { ok = true, unrecoverable = jev }) }
	advance(100)
	-- A sheet the judge opens takes a press once it has shown a moment.
	if V.popped(roster.ui, 7) then
		sheet(roster, agent)
		advance(600)
	end
	return roster, agent, calls, advance, sent
end
-- The same sheet with its other choices open.
local function choices(roster: any, agent: any): any
	Sheet.act(roster, "compact-more", "7", function() end)
	local node = sheet(roster, agent)
	Sheet.act(roster, "compact-more", "7", function() end)
	return node
end
do
	local roster, agent, _, _, sent = judged(0.1, "always", "Where are we?")
	check("\"Every time\" opens the sheet even when the judge keeps the summary", #sent == 0 and drawer(roster, agent) and sheet(roster, agent) ~= nil)
	local closed = {}
	Sheet.act(roster, "compact-close", "7", function(act: string, value: string?)
		table.insert(closed, act .. "=" .. (value or ""))
		V.act(roster, act, value, function() end)
	end)
	check("closing that sheet cancels the send", table.concat(closed, " ") == "cold-pop=7" and #sent == 0 and not drawer(roster, agent) and not V.held(roster.ui, 7)
		and sheet(roster, agent) == nil)
	local roster2, agent2, _, _, sent2 = judged(0.1, nil, "Where are we?")
	check("by default (When unsure) a sure keep sends with the summary", #sent2 == 1 and not drawer(roster2, agent2))
	local roster3, agent3, calls3, _, sent3 = judged(0.65, nil)
	check("by default a sure snapcompact runs without asking, then the message waits for it",
		#sent3 == 0 and not drawer(roster3, agent3) and calls3[1] == UNCOMPACT .. " snapcompact")
	local step = V.step(roster3.ui, agent3.pane)
	check("the held send's step names its recommendation for the reply field", step ~= nil and step.glyph == "shrink"
		and string.find(step.label, "Recommended:", 1, true) ~= nil and not V.waiting(roster3.ui, agent3.pane), step and step.label)
	local roster4, agent4, calls4, _, sent4 = judged(0.35, nil)
	local node4 = sheet(roster4, agent4)
	local go4 = if node4 ~= nil then Fake.by_key(node4, "go") else nil
	check("a verdict in the grey band asks", #sent4 == 0 and #calls4 == 0 and drawer(roster4, agent4) and node4 ~= nil)
	check("the sheet's verdict is the held send's recommendation with its reason, and its button takes it and sends", go4 ~= nil
		and string.find(Fake.text(node4), "Snapcompact the full context: ≈181K, not the 37K summary.", 1, true) ~= nil
		and string.find(Fake.text(node4), "The summary leaves out recent names and paths.", 1, true) ~= nil
		and string.find(Fake.text(go4), "Snapcompact instead", 1, true) ~= nil and Fake.act(go4) == "compact-pick=7:snap"
		and Fake.by_key(node4, "r-snap") == nil, if node4 ~= nil then Fake.text(node4) else "")
	local open4 = choices(roster4, agent4)
	local snap4 = if open4 ~= nil then Fake.by_key(open4, "r-snap") else nil
	check("the other choices mark the recommendation, and a tap on it is its pick", snap4 ~= nil
		and string.find(Fake.text(snap4), "Recommended", 1, true) ~= nil and Fake.act(snap4) == "compact-pick=7:snap"
		and Fake.has_class(snap4, "is-on") and Fake.by_key(open4, "r-keep") ~= nil and Fake.by_key(open4, "r-full") ~= nil)
	local ran4 = {}
	Sheet.act(roster4, "compact-pick", "7:snap", function(act: string, value: string?)
		table.insert(ran4, act .. "=" .. (value or ""))
		V.act(roster4, act, value, function() end)
	end)
	check("a pick in the sheet runs the held send's plan", table.concat(ran4, " ") == "cold-pick=7:snap" and calls4[1] == UNCOMPACT .. " snapcompact" and not drawer(roster4, agent4))
	local roster5, agent5, calls5 = judged(0.35, "follow")
	check("\"Never\" follows even an unsure recommendation", calls5[1] == UNCOMPACT .. " snapcompact" and not drawer(roster5, agent5))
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
	check("nothing follows snapcompact while it runs", before == 1 and calls[1] == UNCOMPACT .. " snapcompact")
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
	sheet(roster, agent)
	advance(600)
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

-- The session changed while the send waited for the judge, or while the sheet
-- asked: the text stays and the card says why. Your own edit ends the send
-- with no error; a quick reply beside your own draft says so in a notice.
local WHY = "Not sent: the session changed or could not be read. Send it again"
for _, how in { "window", "session", "edit", "sheet", "guess", "quick", "quick, empty field", "still", "quick, failed", "failed", "unconfirmed" } do
	local roster, agent, calls, advance, _, _, store = make()
	store[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	local quick = string.sub(how, 1, 5) == "quick"
	local beside = how == "quick" or how == "quick, failed"
	local typed = if beside then "half of my own draft" elseif quick then "" else "Go on."
	local draft = Reply.draft(roster.ui, agent, 1)
	if how == "guess" then
		agent.prediction = "Go on."
		Reply.sync(draft, "Go on.")
	elseif typed ~= "" then
		Reply.replace(draft, typed)
	end
	-- An earlier send's warning on the field.
	local old = string.match(how, "failed") or string.match(how, "unconfirmed") or "draft"
	draft.state, draft.detail = old, if old ~= "draft" then "earlier" else nil
	local asks = true
	V.hold(roster, agent, "Go on.", function(text) table.insert(calls, text) end, function() end, function() return asks end, not quick)
	if how == "sheet" then
		advance(9000)
		assert(V.popped(roster.ui, 7), "the sheet does not ask")
	end
	if how == "window" then
		store[Bridge.result_key(101)] = { id = store[Bridge.request_key(101)].id, cancelled = true }
	elseif how == "edit" then
		Reply.replace(draft, "Go on now.")
	elseif how == "still" then
		asks = false
	else
		agent.compaction = table.clone(agent.compaction)
		agent.compaction.id = "another"
	end
	if how == "sheet" then V.sync(roster) end
	advance(20000)
	local kept = if how == "edit" then "Go on now." elseif beside then typed else "Go on."
	check("a send ended by a change (" .. how .. ") goes nowhere", #calls == 0 and not V.held(roster.ui, 7) and draft.buf.text == kept, draft.buf.text)
	local notice = roster.ui.notice
	if how == "edit" or how == "still" then
		check("and shows no error (" .. how .. ")", draft.state == "draft" and notice == nil, draft.state)
	elseif how == "unconfirmed" then
		check("and still asks before another send (" .. how .. ")", draft.state == "unconfirmed" and draft.detail == "earlier", draft.state)
	elseif beside then
		check("and leaves your draft alone (" .. how .. ")", draft.state == old and notice ~= nil
			and notice.text == "Not sent, the session changed or could not be read: Go on.", notice and notice.text)
	else
		check("and the card says why (" .. how .. ")", draft.state == "failed" and draft.detail == WHY and notice == nil and draft.predicted == nil, draft.state .. " " .. tostring(draft.detail))
	end
end

do
	local roster, agent, calls, advance = make()
	Reply.replace(Reply.draft(roster.ui, agent, 1), "Go on.")
	V.hold(roster, agent, "Go on.", function(text) table.insert(calls, text) end, function() end, nil, true)
	table.clear(roster.list.agents)
	advance(9000)
	check("a waiting send whose agent left says so in a notice", #calls == 0 and roster.ui.notice ~= nil and roster.ui.notice.text == "Not sent, the agent left the list: Go on.")
end

-- One list without the agent proves nothing while the sheet asks.
do
	local roster, agent, calls, advance, _, _, store = make()
	store[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	roster.absent = {}
	Reply.replace(Reply.draft(roster.ui, agent, 1), "Go on.")
	V.hold(roster, agent, "Go on.", function(text) table.insert(calls, text) end, function() end, nil, true)
	advance(9000)
	roster.list.agents = {}
	V.sync(roster)
	check("a list without the agent keeps the send that asks", V.pending(roster.ui, 7))
	roster.absent[7] = os.time() - 400
	V.sync(roster)
	check("which ends once the agent is gone, and says so", not V.pending(roster.ui, 7) and #calls == 0 and roster.ui.notice ~= nil)
end

do
	local roster, agent, calls, advance, _, _, store = make()
	store[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	roster.absent = {}
	Reply.replace(Reply.draft(roster.ui, agent, 1), "Go on.")
	V.hold(roster, agent, "Go on.", function(text) table.insert(calls, text) end, function() end, nil, true)
	advance(9000)
	roster.list.agents = {}
	store[Moves.KEY] = Moves.record(nil, 7, 77, os.time(), nil)
	V.sync(roster)
	check("a send that asks ends at once when its agent has another pane", not V.pending(roster.ui, 7) and #calls == 0)
end

-- Two sends that wait for the judge: the second takes the request, and the
-- first still goes, by the rule.
do
	local roster, agent, calls, advance, _, _, store = make()
	store[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	local other = table.clone(agent)
	other.pane, other.omp_session = 8, "other"
	table.insert(roster.list.agents, other)
	local function send(to, text)
		Reply.replace(Reply.draft(roster.ui, to, 1), text)
		V.hold(roster, to, text, function(said) table.insert(calls, said) end, function() end, nil, true)
	end
	send(agent, "First.")
	advance(1000)
	send(other, "Second.")
	local request = store[Bridge.request_key(101)]
	check("a second waiting send leaves the first one waiting", V.waiting(roster.ui, 7) and V.waiting(roster.ui, 8) and request.pane == 8)
	advance(8500)
	check("the first asks, and the second keeps its request", V.popped(roster.ui, 7) and V.waiting(roster.ui, 8) and store[Bridge.request_key(101)] == request)
	advance(10000)
	check("then the second asks", V.popped(roster.ui, 8) and store[Bridge.request_key(101)] == nil)
end

do
	-- A send drawn for one turn (a sign-in's done, roster.luau `still`) held
	-- by the cold cache: when the card asks something else, nothing goes, no
	-- text comes back to the field and no bypass stays.
	local roster, agent, calls = make()
	agent.cache.undo_until = os.time() + 3000
	local draft = Reply.draft(roster.ui, agent, 1)
	local sent, asks = {}, true
	check("a send drawn for one turn is held like any other",
		V.hold(roster, agent, "Done, I signed in.", function(text) table.insert(sent, text) end, receipts(roster, agent, calls), function() return asks end) == true)
	asks = false
	V.sync(roster)
	check("the card asks something else: the held send is dropped, its text not restored", #sent == 0 and draft.buf.text == "")
	check("and no bypass stays: the same text is held again",
		V.hold(roster, agent, "Done, I signed in.", function(text) table.insert(sent, text) end, receipts(roster, agent, calls), function() return true end) == true and #sent == 0)
end

do
	-- The full context still cached: a send with no plan asks at once, with
	-- no judge, on the Context step, the keys on the recommended row
	-- (Cold.decide_warm); "Never" follows it.
	local roster, agent, calls, _, _, _, store = make()
	agent.cache.undo_until = os.time() + 3000
	local held = {}
	V.hold(roster, agent, "Go on with the fetch.", function(text) table.insert(held, text) end, receipts(roster, agent, calls))
	local node = sheet(roster, agent)
	check("a send while the full context is cached asks at once, with no judge", #calls == 0 and #held == 0 and store[Bridge.request_key(roster.pane)] == nil
		and drawer(roster, agent) and node ~= nil)
	local open = choices(roster, agent)
	local keep, full = if open ~= nil then Fake.by_key(open, "r-keep") else nil, if open ~= nil then Fake.by_key(open, "r-full") else nil
	check("the summary is recommended (work ahead unknown), the full context offered at the cache-read price", keep ~= nil and full ~= nil
		and string.find(Fake.text(keep), "Recommended", 1, true) ~= nil and string.find(Fake.text(full), "Full context (cached)", 1, true) ~= nil)
	check("the verdict says why, and how long the full context stays cached", node ~= nil
		and string.find(Fake.text(node), "Keep omp's summary (369K → 37K).", 1, true) ~= nil
		and string.find(Fake.text(node), "with more room.", 1, true) ~= nil
		and string.find(Fake.text(node), "The full context stays cached for", 1, true) ~= nil
		and Fake.act(Fake.by_key(node, "go")) == "compact-pick=7:keep", if node ~= nil then Fake.text(node) else "")
	-- A held send that ends with no act of the sheet's (V.cancel, as V.sync
	-- does) leaves no open choices for the next one.
	Sheet.act(roster, "compact-more", "7", function() end)
	local wide = sheet(roster, agent)
	V.cancel(roster, 7)
	local gone = sheet(roster, agent)
	V.hold(roster, agent, "Go on with the fetch.", function(text) table.insert(held, text) end, receipts(roster, agent, calls))
	local again = sheet(roster, agent)
	check("a new held send's sheet starts with its choices closed", wide ~= nil and #Fake.by_class(wide, "cpx-row") == 3 and gone == nil
		and again ~= nil and #Fake.by_class(again, "cpx-row") == 0)
	V.cancel(roster, 7)
	local roster2, agent2, calls2, advance2, _, _, store2 = make()
	store2[Cold.SETTINGS_KEY] = { cost = 1, ask = "follow" }
	agent2.cache.undo_until = os.time() + 3000
	V.calls = function() return 2 end
	V.hold(roster2, agent2, "Go on with the fetch.", function() end, receipts(roster2, agent2, calls2))
	check("\"Never\" after a short last turn restores the full context", calls2[1] == UNCOMPACT .. " full" and not drawer(roster2, agent2))
	advance2(1000000)
	Sheet.act(roster2, "compact-open", "7:send", function() end)
	local refused = sheet(roster2, agent2)
	check("after a restore that went unconfirmed the sheet leaves the full context out, as a send does",
		refused ~= nil and string.find(Fake.text(refused), "the last task took 2 turns", 1, true) == nil)
	agent2.omp_session = "fork"
	local fresh = sheet(roster2, agent2)
	check("a fork of the same summary has no failed restore", fresh ~= nil and string.find(Fake.text(fresh), "the last task took 2 turns", 1, true) ~= nil)
	V.hold(roster2, agent2, "Continue.", function() end, receipts(roster2, agent2, calls2))
	check("the fork also gets the cached restore on send", calls2[2] == UNCOMPACT .. " full")
	-- The sheet opened by hand counts the same calls as the send.
	local roster3, agent3 = make()
	agent3.cache.undo_until = os.time() + 3000
	Sheet.act(roster3, "compact-open", "7:send", function() end)
	local short = sheet(roster3, agent3)
	V.calls = function() return nil end
	local plain = sheet(roster3, agent3)
	local function says(node: any): boolean return node ~= nil and string.find(Fake.text(node), "the last task took 2 turns", 1, true) ~= nil end
	check("Before your message recommends what the send would after a short last turn", says(short) and plain ~= nil and not says(plain))
end

do
	-- Esc on the sheet that holds a send closes it and cancels the send; ⏎
	-- takes the recommendation.
	local roster, agent, calls, _, sent = judged(0.35, nil)
	roster.ui.open, roster.compact_drawn = 7, 7 -- the draw showed the sheet
	local function run(act: string, value: string?) V.act(roster, act, value, function() end) end
	check("Esc closes the held sheet and cancels the send", Sheet.key(roster, { name = "escape" }, run) and not drawer(roster, agent) and not V.held(roster.ui, 7) and #sent == 0)
	local roster2, _, calls2 = judged(0.35, nil)
	roster2.ui.open = 7
	roster2.compact_drawn, roster2.compact_asks = 7, V.asking(roster2.ui, 7) -- the draw showed what it asks
	check("⏎ takes the recommendation", V.key(roster2, { name = "enter" }, function() end) and calls2[1] == UNCOMPACT .. " snapcompact")
	check("Esc with no sheet is not the sheet's", not Sheet.key(roster, { name = "escape" }, run) and #calls == 0)
end

do
	-- A sheet left open past the cached full context: what it recommends, its
	-- reason and what a press does follow the facts, and the first press on a
	-- changed recommendation runs nothing.
	local function asked(): (any, any, { any }, { any }, (number) -> ())
		local roster, agent, calls, advance = make()
		agent.cache.undo_until = os.time() + 3000
		V.calls = function() return 1 end
		local sent = {}
		V.hold(roster, agent, "Go on with the fetch.", function(text) table.insert(sent, text) end, receipts(roster, agent, calls))
		roster.ui.open, roster.compact_drawn, roster.compact_asks = 7, 7, V.asking(roster.ui, 7)
		return roster, agent, calls, sent, advance
	end
	local function enter(roster: any) V.key(roster, { name = "enter" }, function() end) end
	local function words(node: any): string return if node ~= nil then Fake.text(node) else "" end
	local roster, agent, calls, sent, advance = asked()
	check("while cached, the full context is recommended", string.find(words(sheet(roster, agent)), "Restore the full context", 1, true) ~= nil)
	agent.cache.undo_until = os.time() - 1
	enter(roster)
	check("⏎ on a recommendation whose cache has gone runs nothing and keeps the send", #calls == 0 and #sent == 0 and V.popped(roster.ui, 7), calls[1])
	V.sync(roster)
	local node = sheet(roster, agent)
	check("the sheet then recommends by the cold rule", string.find(words(node), "Keep omp's summary", 1, true) ~= nil
		and string.find(words(node), "A short follow-up", 1, true) == nil, words(node))
	enter(roster)
	check("a press right after the change runs nothing", #calls == 0 and #sent == 0)
	advance(600)
	enter(roster)
	check("after a moment ⏎ takes what the sheet now says", #calls == 0 and #sent == 1 and sent[1] == "Go on with the fetch.")

	local roster2, agent2, calls2, sent2 = asked()
	sheet(roster2, agent2)
	agent2.cache.undo_until = os.time() - 1
	V.act(roster2, "cold-pick", "7:full", function() end)
	check("a tap drawn at the cached price does not restore at the full price", #calls2 == 0 and #sent2 == 0 and V.popped(roster2.ui, 7), calls2[1])

	local roster3, agent3, calls3, sent3 = asked()
	sheet(roster3, agent3)
	-- As the feed gives it: the compaction reset, and another model's name.
	local Cache, Feed = require("../lib/cache"), require("../lib/feed")
	local now = os.time()
	local obs = Feed.obs({ model = SONNET, cache = { at = now - 600, provider = "anthropic", model = "claude-opus-5-5", reset = "compaction" } } :: any)
	agent3.model_key, agent3.current_model = SONNET, SONNET
	agent3.cache.undo_until = Cache.state({ last = obs.at, ttl = 3600, reset = obs.reset, source = "measured" }, now).undo_until
	enter(roster3)
	check("a model change while the sheet is open runs no old recommendation", #calls3 == 0 and #sent3 == 0, calls3[1])
	local after = words(sheet(roster3, agent3))
	check("and no cached price is offered on the new model", string.find(words(choices(roster3, agent3)), "(cached)", 1, true) == nil, after)

	-- A refused press says so in the sheet and leaves the choices open; a
	-- price that no open row shows refuses nothing.
	local roster5, agent5, calls5 = asked()
	Sheet.act(roster5, "compact-more", "7", function() end)
	sheet(roster5, agent5)
	agent5.cache.undo_until = os.time() - 1
	Sheet.act(roster5, "compact-pick", "7:full", function(act: string, value: string?) V.act(roster5, act, value, function() end) end)
	local refused = words(sheet(roster5, agent5))
	check("a refused pick says so in the sheet and keeps the choices open", #calls5 == 0
		and string.find(refused, "Nothing was sent", 1, true) ~= nil and string.find(refused, "context after", 1, true) ~= nil, refused)
	local message = "Use the earlier decision and preserve the field names in the agreed plan."
	-- The judge answers under an open "Compact context" sheet: the sheet that
	-- asks takes its place, and ⏎ takes what it says.
	local roster7, agent7, calls7, advance7, _, _, store7 = make()
	store7[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	local sent7 = {}
	V.hold(roster7, agent7, message, function(text) table.insert(sent7, text) end, receipts(roster7, agent7, calls7))
	Sheet.act(roster7, "compact-open", "7:now", function() end)
	store7[Bridge.result_key(roster7.pane)] = { id = store7[Bridge.request_key(roster7.pane)].id, decision = Cold.decide(agent7.compaction, message, nil) }
	advance7(100)
	roster7.ui.open, roster7.compact_drawn, roster7.compact_asks = 7, 7, V.asking(roster7.ui, 7)
	check("a held send's sheet takes the place of an open Compact context", string.find(words(sheet(roster7, agent7)), "Before your message", 1, true) ~= nil)
	local function tap() Sheet.act(roster7, "compact-pick", "7:snap", function(act: string, value: string?) V.act(roster7, act, value, function() end) end) end
	tap()
	local early = words(sheet(roster7, agent7))
	check("a tap as the judge's sheet appears runs nothing and says why", #calls7 == 0 and V.popped(roster7.ui, 7)
		and string.find(early, "This just appeared. Nothing was sent.", 1, true) ~= nil, calls7[1] or early)
	advance7(599)
	tap()
	check("still nothing just under the pause", #calls7 == 0)
	advance7(600)
	agent7.model_key, agent7.current_model = SONNET, SONNET
	V.sync(roster7)
	sheet(roster7, agent7)
	enter(roster7)
	check("and a change that the sheet does not show refuses nothing", calls7[1] == UNCOMPACT .. " snapcompact", calls7[1])

	-- With the choices closed, the ⓘ panel shows the same prices.
	local roster9, agent9, calls9, advance9, _, _, store9 = make()
	store9[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	V.hold(roster9, agent9, message, function() end, receipts(roster9, agent9, calls9))
	store9[Bridge.result_key(roster9.pane)] = { id = store9[Bridge.request_key(roster9.pane)].id, decision = Cold.decide(agent9.compaction, message, nil) }
	advance9(100)
	roster9.ui.open, roster9.compact_drawn, roster9.compact_asks = 7, 7, V.asking(roster9.ui, 7)
	require("../lib/info").act(roster9.ui, "info", "compact")
	sheet(roster9, agent9)
	advance9(700)
	sheet(roster9, agent9)
	agent9.model_key, agent9.current_model = SONNET, SONNET
	enter(roster9)
	check("a price that the ⓘ panel shows and that changed refuses ⏎", #calls9 == 0 and V.popped(roster9.ui, 7), calls9[1])

	-- A held text that no press of yours sends now (roster.luau `later`).
	local roster10, agent10, calls10, advance10 = make()
	agent10.cache.undo_until = os.time() + 3000
	V.hold(roster10, agent10, "Go on with the fetch.", function() end, receipts(roster10, agent10, calls10), nil, true, true)
	roster10.ui.open, roster10.compact_drawn, roster10.compact_asks = 7, 7, V.asking(roster10.ui, 7)
	sheet(roster10, agent10)
	enter(roster10)
	check("a cached sheet that opens by itself takes no press at once", #calls10 == 0 and V.popped(roster10.ui, 7), calls10[1])
	advance10(600)
	enter(roster10)
	check("and takes it after a moment", calls10[1] == UNCOMPACT .. " full", calls10[1])

	-- A plan saves the price the sheet last drew.
	local roster8, agent8, calls8 = make()
	agent8.cache.undo_until = os.time() + 3000
	Sheet.act(roster8, "compact-open", "7:send", function() end)
	sheet(roster8, agent8)
	agent8.cache.undo_until = os.time() - 1
	V.act(roster8, "cold-pick", "7:full", function() end)
	V.hold(roster8, agent8, "Go on with the fetch.", function() end, receipts(roster8, agent8, calls8))
	check("a pick on an old drawing saves the drawn price, so the send asks", #calls8 == 0 and V.popped(roster8.ui, 7), calls8[1])

	-- A cheaper model need not have room to restore the original context.
	do
		local small, card, commands, _, _, _, store = make()
		store[Cold.SETTINGS_KEY] = { ask = "follow" }
		store[Cold.CATALOG_KEY].models[SONNET].window = 200000
		V.act(small, "cold-pick", "7:full", function() end)
		card.model_key, card.current_model = SONNET, SONNET
		local delivered = {}
		V.hold(small, card, "Go on.", function(text) table.insert(delivered, text) end, receipts(small, card, commands))
		check("a smaller window reopens the choices without restoring or sending", V.popped(small.ui, 7)
			and #commands == 0 and #delivered == 0 and string.find(words(sheet(small, card)), "no longer fits", 1, true) ~= nil)
		V.act(small, "cold-pick", "7:full", function() end)
		check("a stale full-context press cannot bypass the new limit", #commands == 0 and #delivered == 0 and V.popped(small.ui, 7))
		V.act(small, "cold-pick", "7:keep", function() end)
		check("the summary can still send the original draft", #commands == 0 and delivered[1] == "Go on.")
	end

	-- A plan picked at the cached price, sent after the cache has gone: ask.
	local roster4, agent4, calls4 = make()
	agent4.cache.undo_until = os.time() + 3000
	V.act(roster4, "cold-pick", "7:full", function() end)
	agent4.cache.undo_until = os.time() - 1
	local sent4 = {}
	V.hold(roster4, agent4, "Go on with the fetch.", function(text) table.insert(sent4, text) end, receipts(roster4, agent4, calls4))
	check("a full-context plan whose cache has gone asks before it pays", #calls4 == 0 and #sent4 == 0 and V.popped(roster4.ui, 7)
		and string.find(words(sheet(roster4, agent4)), "costs more now", 1, true) ~= nil, calls4[1])
	V.calls = function() return nil end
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

do
	-- After omp's idle summary, with no send held and no plan saved: a send
	-- decides again (V.hold), so the recommendation is a button, not a tick.
	local roster, agent = make()
	Sheet.act(roster, "compact-open", "7:send", function() end)
	local node = sheet(roster, agent)
	local go = if node ~= nil then Fake.by_key(node, "go") else nil
	check("a recommendation no plan has saved is a button, and no choice is lit", go ~= nil and Fake.act(go) == "compact-pick=7:keep"
		and string.find(Fake.text(go), "Keep the summary", 1, true) ~= nil and #Fake.by_class(node, "cpx-on") == 0
		and #Fake.by_class(choices(roster, agent), "is-on") == 0, if node ~= nil then Fake.text(node) else "")
	V.act(roster, "cold-pick", "7:snap", function() end)
	Sheet.act(roster, "compact-open", "7:send", function() end)
	local saved = sheet(roster, agent)
	local open = choices(roster, agent)
	check("a saved plan stands: its tick, its verdict and its lit row", saved ~= nil and Fake.by_key(saved, "go") == nil
		and string.find(Fake.text(saved), "Runs before your next message", 1, true) ~= nil
		and string.find(Fake.text(saved), "Snapcompact the full context: ≈181K, not the 37K summary.", 1, true) ~= nil
		and Fake.has_class(Fake.by_key(open, "r-snap"), "is-on") and not Fake.has_class(Fake.by_key(open, "r-keep"), "is-on"),
		if saved ~= nil then Fake.text(saved) else "")
end

-- The cold cache settings: a failed read is not the defaults.
do
	local roster, _, _, _, _, _, store = make()
	local key = "cold_settings_v1"
	store[key] = { cost = 2, ask = "follow" }
	local held = store[key]
	local api = getfenv(V.act).tern
	local get = api.kv.get
	api.kv.get = function(k)
		if k == key then error("Too many open files") end
		return get(k)
	end
	V.act(roster, "cold-set", "cost:5", function() end)
	api.kv.get = get
	check("a failed read keeps the cold cache settings and says so", store[key] == held and held.cost == 2 and roster.ui.notice ~= nil)
	V.act(roster, "cold-set", "cost:5", function() end)
	check("with kv read again, the pick is saved over the other settings", store[key].cost == 5 and store[key].ask == "follow")
end

-- The open card while a send is held: no row of its own. The reply field
-- shows the step, and the quick row stays in place, inert.
do
	local Card = require("../lib/v_card")
	local TextEdit = require("../lib/textedit")
	local C = require("../lib/contracts")
	local facts = require("./samples/model").list.facts
	local function drawn(roster: any, agent: any): any
		agent.lane, agent.project, agent.session = "needs", "fixture", 1
		roster.ui.view, roster.ui.lane, roster.ui.cursor, roster.ui.open = "agents", "needs", { needs = agent.pane }, agent.pane
		roster.list.facts = facts
		return Card.render({ ui = roster.ui, list = roster.list, now = os.time(),
			settings = { sound = true, all_windows = false, actions = C.default_actions() } }, agent)
	end
	local function parts(card: any): string
		local keys = {}
		for _, child in card.c do
			table.insert(keys, tostring(child.p.key))
		end
		return table.concat(keys, ",")
	end
	local function actions_under(node: any): number
		return #Fake.all(node, function(n) return Fake.act(n) ~= nil end)
	end

	local roster, agent = judged(0.65, nil, nil, true)
	local step = V.step(roster.ui, agent.pane) :: any
	local card = drawn(roster, agent)
	local reply, quick = Fake.by_key(card, "reply"), Fake.by_key(card, "quick")
	local mark = Fake.by_key(reply, "mark")
	check("a held send on an empty field is a mark with its step as the words", mark ~= nil and Fake.has_class(mark, "is-wait")
		and mark.p.title == step.label and Fake.by_key(reply, "editor").p.placeholder == step.label
		and Fake.find(mark, function(n) return n.k == "icon" and n.p.name == step.glyph end) ~= nil)
	check("the quick row stays while the step runs, off, with no click on it", quick ~= nil and Fake.has_class(quick, "ar-quicks")
		and Fake.has_class(quick, "is-off") and #Fake.by_class(quick, "ar-quick") > 0 and actions_under(quick) == 0)

	TextEdit.set(Reply.draft(roster.ui, agent, 1).buf, "Use the earlier decision.")
	local typed = Fake.by_key(drawn(roster, agent), "reply")
	local send = Fake.by_key(typed, "send")
	check("with text in the field the arrow breathes the step's glyph, with no mark", send ~= nil and Fake.has_class(send, "is-flying")
		and send.p.title == step.label and Fake.act(send) == nil and Fake.by_key(typed, "mark") == nil
		and Fake.find(send, function(n) return n.k == "icon" and n.p.name == step.glyph end) ~= nil)

	TextEdit.set(Reply.draft(roster.ui, agent, 1).buf, "")
	local held = drawn(roster, agent)
	V.cancel(roster, agent.pane)
	local plain = drawn(roster, agent)
	check("a held send adds no row to the card", Fake.by_key(Fake.by_key(held, "reply"), "queue") == nil
		and parts(held) == parts(plain), parts(held) .. " / " .. parts(plain))
	check("the quick row acts again once no step runs", not Fake.has_class(Fake.by_key(plain, "quick"), "is-off")
		and actions_under(Fake.by_key(plain, "quick")) > 0)

	-- Before the judge's verdict there is no step: the arrow only says it sends.
	local waiting, judge = make()
	local message = "Use the earlier decision and preserve the field names in the agreed plan."
	TextEdit.set(Reply.draft(waiting.ui, judge, 1).buf, message)
	V.hold(waiting, judge, message, function() end, function() end, nil, true)
	local arrow = Fake.by_key(Fake.by_key(drawn(waiting, judge), "reply"), "send")
	check("a send that waits for the judge breathes the send glyph and cannot go twice", V.waiting(waiting.ui, judge.pane)
		and V.step(waiting.ui, judge.pane) == nil and arrow ~= nil and arrow.p.title == "Sending" and Fake.act(arrow) == nil
		and Fake.find(arrow, function(n) return n.k == "icon" and n.p.name == "send" end) ~= nil)
end

-- A hold whose agent's pane closed ends with why: its text does not stay as
-- if it was never sent.
do
	local roster, agent, calls = make()
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.replace(draft, "Go on.")
	V.hold(roster, agent, "Go on.", function(text) table.insert(calls, text) end, function() end)
	check("a send that waits on the cold cache is pending", V.pending(roster.ui, agent.pane))
	roster.list.agents = {}
	V.cancel(roster, agent.pane)
	check("a hold that ends with its pane says so", draft.buf.text == "Go on." and draft.state == "failed"
		and draft.detail == "Not sent: the agent left the list" and not V.pending(roster.ui, agent.pane) and #calls == 0, draft.detail)
end

-- A step's command is on its way: the field is "sending" until the test says.
local function slow(roster: any, agent: any, calls: { any }): (string) -> ()
	return function(text)
		table.insert(calls, text)
		local draft = Reply.draft(roster.ui, agent, 1)
		draft.id, draft.state, draft.sent_text = "c" .. #calls, "sending", "/" .. text
	end
end
-- A send with a picked step, held while the step runs.
local function stepping(): (any, any, { string }, { string }, (number) -> ())
	local roster, agent, calls, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	Reply.replace(Reply.draft(roster.ui, agent, 1), "Go on.")
	V.act(roster, "cold-pick", "7:summary", function() end)
	local sent = {}
	assert(V.hold(roster, agent, "Go on.", function(text) table.insert(sent, text) end, slow(roster, agent, calls), nil, true))
	return roster, agent, calls, sent, advance
end
-- A hold you ended leaves the step's command to its own receipt: the wait for
-- it says nothing later.
do
	local roster, agent, _, sent, advance = stepping()
	local draft = Reply.draft(roster.ui, agent, 1)
	V.cancel(roster, 7)
	draft.state = "sent"
	advance(600000)
	check("an ended hold's step says nothing later", draft.state == "sent" and draft.detail == nil and #sent == 0, draft.state .. " " .. tostring(draft.detail))
end
do
	local roster, agent, calls, advance, sent = judged(0.65, nil)
	local draft = Reply.draft(roster.ui, agent, 1)
	V.cancel(roster, 7)
	agent.compaction = nil
	agent.restore = { from = "summary", outcome = "refused", at = 3 }
	advance(600000)
	check("an ended hold shakes nothing and shows nothing", #calls == 1 and #sent == 0 and draft.state ~= "unconfirmed", #calls .. " " .. draft.state)
end

-- The field changed while the step ran (an image, a paste, a quote): the old
-- text does not go.
do
	local roster, agent, _, sent, advance = stepping()
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.insert(draft, " and this")
	draft.state, draft.last_sent = "sent", "/compact remote"
	advance(1000)
	check("a field that changed keeps all and sends nothing", #sent == 0 and not V.held(roster.ui, 7) and draft.buf.text == "Go on. and this", tostring(sent[1]))
end

-- The agent asks something while the step runs: the message is no answer.
do
	local roster, agent, _, sent, advance = stepping()
	local draft = Reply.draft(roster.ui, agent, 1)
	draft.state, draft.last_sent = "sent", "/compact remote"
	agent.state = "waiting_input"
	agent.dialog = { question = "Ship it?", options = {}, live = { step = "custom", multi = false, picked = {}, other = true } }
	advance(1000)
	check("a held message never goes to a question", #sent == 0 and not V.held(roster.ui, 7) and draft.buf.text == "Go on.", tostring(sent[1]))
end

-- Another message during the judge's wait takes the field's own message's
-- place: that one stays, and says so. Your own new Send says nothing.
do
	local roster, agent = make()
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.replace(draft, "Go on with the plan.")
	V.hold(roster, agent, "Go on with the plan.", function() end, function() end, nil, true)
	Reply.replace(draft, "Go on with the new plan.")
	V.hold(roster, agent, "Go on with the new plan.", function() end, function() end, nil, true)
	check("your new Send of an edited field says nothing", draft.state == "draft" and draft.detail == nil, tostring(draft.detail))
	V.hold(roster, agent, "continue", function() end, function() end, nil, false)
	check("another message leaves the field's text and says why", draft.buf.text == "Go on with the new plan." and draft.state == "failed"
		and draft.detail == "Not sent: another message went first. Send it again", tostring(draft.detail))
	local ui = roster.ui
	local record = Reply.action(ui, draft, 101, 2, "continue")
	Reply.on_ack(draft, { status = "sent", gen = "fixture", at = 3, dispatch = { draft = record.id } } :: any)
	check("and says so still once that message went", draft.state == "failed" and draft.detail == "Not sent: another message went first. Send it again"
		and draft.buf.text == "Go on with the new plan.", draft.state)
end

-- A step goes as a prompt beside a text that may have arrived. You confirmed
-- your own message, so it goes; a quick reply goes and the warning stays.
for _, own in { true, false } do
	local roster, agent, _, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.replace(draft, "Go on.")
	draft.state, draft.detail, draft.sent_text = "unconfirmed", "Delivery not confirmed", "Go on."
	V.act(roster, "cold-pick", "7:summary", function() end)
	local record
	local sent = {}
	V.hold(roster, agent, if own then "Go on." else "continue", function(text) table.insert(sent, text) end, function(command)
		record = Reply.action(roster.ui, draft, 101, 2, "/" .. command)
	end, nil, own)
	Reply.on_ack(draft, { status = "sent", gen = "fixture", at = 3, dispatch = { draft = record.id, command = { name = "compact" } } } :: any)
	advance(1000)
	local what = if own then "your confirmed message" else "a quick reply"
	check(what .. " goes after its step", sent[1] == (if own then "Go on." else "continue"), tostring(sent[1]) .. " " .. draft.state)
	if own then check("and asks no second time", draft.doubt == nil) end
	if not own then
		local quick = Reply.action(roster.ui, draft, 101, 4, "continue")
		Reply.on_ack(draft, { status = "sent", gen = "fixture", at = 5, dispatch = { draft = quick.id } } :: any)
		check("and the field still may have arrived", draft.state == "unconfirmed" and draft.buf.text == "Go on.", draft.state)
	end
end

-- A waiting quick reply that does not go says so, unless its text is in the
-- field.
do
	local function held(words: string): (any, any, any)
		local roster, agent = make()
		roster.ui.open, roster.ui.view, roster.ui.editing = 7, "agents", 7
		local draft = Reply.draft(roster.ui, agent, 1)
		Reply.replace(draft, words)
		V.hold(roster, agent, "continue", function() end, function() end, nil, false)
		return roster, agent, draft
	end
	local roster, agent = held("my own words")
	V.hold(roster, agent, "rerun", function() end, function() end, nil, false)
	check("another quick reply takes its place and says so", roster.ui.notice ~= nil and roster.ui.notice.text == "Not sent, another message went first: continue",
		tostring(roster.ui.notice and roster.ui.notice.text))
	roster = held("my own words")
	V.key(roster, { name = "a", text = "a" }, function() end)
	check("typing in the draft drops it and says so", roster.ui.notice ~= nil and roster.ui.notice.text == "Not sent, the draft changed: continue",
		tostring(roster.ui.notice and roster.ui.notice.text))
	roster = held("")
	V.key(roster, { name = "a", text = "a" }, function() end)
	check("with an empty field its text waits there, with no notice", roster.ui.notice == nil and roster.ui.drafts["7"].buf.text == "continue")
end

-- A held send never goes to another omp session, also after it waited for a
-- pasted image that did not come.
do
	local roster, agent, _, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	local draft = Reply.draft(roster.ui, agent, 1)
	V.act(roster, "cold-pick", "7:summary", function() end)
	local record
	local sent = {}
	V.hold(roster, agent, "continue", function(text) table.insert(sent, text) end, function(command)
		record = Reply.action(roster.ui, draft, 101, 2, "/" .. command)
	end, nil, false)
	roster.pasting = { [draft.buf] = 1 }
	Reply.on_ack(draft, { status = "sent", gen = "fixture", at = 3, dispatch = { draft = record.id, command = { name = "compact" } } } :: any)
	advance(400)
	agent.omp_session, roster.pasting = "another", {}
	advance(1000)
	check("a send that waited for an image stays with its session", #sent == 0 and not V.held(roster.ui, 7), tostring(sent[1]))
end

-- A step's warning is saved: a reload while the step runs keeps it.
do
	local roster, agent = make()
	agent.compaction, agent.context_tokens = nil, 369000
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.replace(draft, "Go on.")
	draft.state, draft.detail, draft.sent_text = "unconfirmed", "Delivery not confirmed", "Go on."
	V.act(roster, "cold-pick", "7:summary", function() end)
	local record
	V.hold(roster, agent, "continue", function() end, function(command)
		record = Reply.action(roster.ui, draft, 101, 2, "/" .. command)
	end, nil, false)
	local saved = Reply.restore(Reply.dump(draft)) :: any
	Reply.on_ack(saved, { status = "sent", gen = "fixture", at = 3, dispatch = { draft = record.id, command = { name = "compact" } } } :: any)
	check("a reload during a step keeps the warning", saved.state == "unconfirmed" and saved.buf.text == "Go on.", saved.state)
end

-- A plan picked while a quick reply waits for the judge says it did not go.
do
	local roster, agent = make()
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.replace(draft, "my own words")
	V.hold(roster, agent, "continue", function() end, function() end, nil, false)
	V.act(roster, "cold-pick", "7:snap", function() end)
	check("a plan picked over a waiting quick reply says it did not go", roster.ui.notice ~= nil and roster.ui.notice.text == "Not sent, you picked a step: continue",
		tostring(roster.ui.notice and roster.ui.notice.text))
end

-- A hold that ended does not take the mark of the step after it.
do
	local roster, agent, _, advance = make()
	agent.compaction, agent.context_tokens = nil, 369000
	local draft = Reply.draft(roster.ui, agent, 1)
	Reply.replace(draft, "Go on.")
	draft.state, draft.detail, draft.sent_text = "unconfirmed", "Delivery not confirmed", "Go on."
	V.act(roster, "cold-pick", "7:summary", function() end)
	local record
	local sent = {}
	local function hold(text: string)
		V.hold(roster, agent, text, function(words) table.insert(sent, words) end, function(command)
			record = Reply.action(roster.ui, draft, 101, 2, "/" .. command)
		end, nil, false)
	end
	local function ack()
		Reply.on_ack(draft, { status = "sent", gen = "fixture", at = 3, dispatch = { draft = record.id, command = { name = "compact" } } } :: any)
	end
	hold("continue")
	ack()
	V.cancel(roster, 7)
	V.act(roster, "cold-pick", "7:summary", function() end)
	hold("rerun")
	advance(200)
	ack()
	advance(1000)
	check("the next step still ends with its own receipt", sent[1] == "rerun", tostring(sent[1]) .. " " .. draft.state)
end

T.done()
