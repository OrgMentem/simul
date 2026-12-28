-- Review regressions: each numbered case fails on d3f3b62.
local C = require("../lib/contracts")
local L = require("../lib/links")
local M = require("../lib/merged")
local Model = require("../lib/model")
local Search = require("../lib/search")
local T = require("./helpers/check")
local check = T.check
local function agent(pane, title, started, state)
	return { pane = pane, title = title, turn_started = started, state = state, since = started,
		project = "release", cwd = "/release", lane = if state == "working" then "working" else "needs",
		seen = false, dismissed = false, alert = false }
end
local function list(agents, window)
	return { schema = C.SCHEMA, window = window or "main", gen = "test", rev = 1, at = 50, agents = agents,
		facts = { counts = { needs = 0, working = #agents, idle = 0 }, context_warm = 0, context_hot = 0,
			outdated = 0, restartable = 0, projects = 1, others = {} } }
end
local function saved(edges, turns)
	local rows = {}
	for _, e in edges do
		local key = tostring(e.from)
		rows[key] = rows[key] or {}
		table.insert(rows[key], e)
	end
	return { schema = 1, panes = rows, turns = turns }
end

-- 1. Receiver facts can arrive before the sender's transcript/feed update.
do
	local agents = { agent(1, "LEAD: Release", 10, "working"), agent(2, "W1: Notes", 21, "working") }
	local turns = L.prepare(agents, nil)
	local ledger = saved({}, turns)
	agents[1].hands = { { to = 2, at = 20 } }
	local resolved = L.prepare(agents, ledger)
	local edges = L.reconcile(agents, L.read(ledger), 30)
	check("1 delayed message resolves the same receiving turn", resolved["2"].from == 1 and #edges == 1)
	local nextLedger = saved(edges, resolved)
	agents[2].turn_started = 40
	local prompted = L.prepare(agents, nextLedger)
	check("1 a later direct prompt still closes the old link", #L.reconcile(agents, edges, 41) == 0 and prompted["2"].cut == 40)
end

-- 2. Shared merges need retained links even when current hands are empty.
do
	-- W2 was spawned by LEAD and reports to it: one crew across the windows.
	local w2 = agent(3, "W2: Package", 21, "working")
	w2.lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "sp3", at = 1 }
	w2.reports_to = "parent"
	local lead = agent(1, "LEAD: Release", 41, "working"); lead.omp_session = "lead"
	local a, b = list({ lead }), list({ w2 }, "2")
	local ledger = saved({ { from = 1, to = 3, at = 20, awaits = true, from_turn = 10, to_turn = 21, root = 1 } }, {
		["1"] = { started = 41, from = 2, cut = 10 }, ["3"] = { started = 21, from = 1 },
	})
	local snapshot = M.build(nil, "holder", { a, b }, 50, ledger)
	local crews = snapshot.windows.main.list.crews or {}
	check("2 shared merge keeps a crew across windows by reports-to", #crews == 1 and crews[1].root == 1)
	local empty = saved({}, ledger.turns)
	local nextSnapshot, changed = M.build(snapshot, "holder", { a, b }, 51, empty)
	check("2 ledger-only changes rebuild the shared merge; the crew stays", changed and nextSnapshot.rev == snapshot.rev + 1 and #(nextSnapshot.windows.main.list.crews or {}) == 1)
	local _, unchanged = M.build(nextSnapshot, "holder", { a, b }, 52, empty)
	check("2 equal ledger and list inputs reuse the merge", not unchanged)
end

-- 3. A title-only hit on a hidden member must retain the visible crew card.
do
	local root, member = agent(1, "LEAD: Release", 10, "working"), agent(2, "W1: Zebra checksum", 21, "waiting_input")
	root.crew, root.own_lane, root.lane = 1, "working", "needs"
	member.crew, member.hidden_in_crew = 1, true
	local source = list({ root, member })
	source.crews = { { root = 1, members = { 1, 2 }, edges = {}, lane = "needs", needs = { 2 } } }
	local ui = { search = { text = "zebra", cursor = 5 } }
	local result = Search.derive(source, {}, ui, 50)
	local cards = if result then Model.lane(result.list, "needs") else {}
	check("3 member-only search keeps the crew root and all its members", result and #result.list.agents == 2 and #cards == 1 and cards[1].pane == 1)
	check("3 project search still shows only matching project rows", result and #result.projects.release == 1 and result.projects.release[1].pane == 2)
	ui.search.text = "no-match"
	local missing = Search.derive(source, {}, ui, 50)
	check("3 unmatched crews leave no stale crew metadata", missing and #missing.list.agents == 0 and #(missing.list.crews or {}) == 0)
end

-- 4. The host must match the named sender, not the newest competing message.
do
	local ledger
	local values = {}
	local api = { kv = {
		get = function(key) return values[key] end,
		set = function(key, value)
			values[key] = value
			if key == "links_v1" then ledger = value end
		end,
	} }
	local primary = require("../lib/primary").new(api, "test")
	primary.tick(20); primary.tick(24)
	local facts = {
		[1] = { at = 30, turn_started = 10, handoffs = { { to = 3, at = 20 } } },
		[2] = { at = 30, turn_started = 10, handoffs = { { to = 3, at = 22 } } },
		[3] = { at = 30, turn_started = 23, prompt_from = "A" },
	}
	L.publish(api, facts, {}, { true, true, true }, 30, { "A: Notes", "B: Tests", "C: Review" })
	check("4 host resolves the prefix before persisting sender provenance", ledger.turns["3"].from == 1)
end

-- 5. Queue rank beats absolute deadline: expired caches never beat expiring ones.
do
	local root, cold, warm = agent(1, "LEAD: Release", 10, "working"), agent(2, "W1: Cold", 21, "waiting_input"), agent(3, "W2: Expiring", 21, "waiting_input")
	local plain = agent(4, "SOLO: Notes", 22, "waiting_input")
	cold.cache, cold.queue = { tone = "cold", deadline = 20, ttl = 300 }, 3
	warm.cache, warm.queue = { tone = "expiring", deadline = 70, ttl = 300 }, 1
	plain.queue = 2
	root.omp_session = "lead"
	local source = list({ plain, root, cold, warm })
	for _, member in { cold, warm } do
		member.lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "sp" .. member.pane, at = 1 }
		member.reports_to = "parent"
	end
	L.project(source, { { from = 1, to = 2, at = 20, awaits = true }, { from = 1, to = 3, at = 20, awaits = true } })
	check("5 crew needs use the existing agent queue order", source.crews[1].needs[1] == 3)
	check("5 the root keeps its own cache and stands for the expiring member", root.cache == nil and root.queue == nil and Model.face(source, root) == warm)
	local cards = Model.lane(source, "needs")
	check("5 the crew's card takes its most urgent member's place in needs you", #cards == 2 and cards[1] == root and cards[2] == plain)
end

-- 6. A focus view that splits a crew orders the rest by its own members.
do
	local FocusView = require("../lib/focus_view")
	local lead, a, mid, b = agent(1, "LEAD: Release", 10, "working"), agent(2, "W1: Docs", 21, "waiting_input"), agent(3, "MID: Split", 21, "working"), agent(4, "W2: Tests", 22, "waiting_input")
	local solo = agent(5, "SOLO: Notes", 23, "waiting_input")
	lead.omp_session, mid.omp_session = "lead", "mid"
	a.queue, solo.queue, b.queue = 3, 2, 1
	for _, w in { { a, "lead", 1 }, { mid, "lead", 1 }, { b, "mid", 3 } } do
		w[1].lineage = { parent_session = w[2], parent_pane = w[3], reports_to = "parent", spawn_id = "sp" .. w[1].pane, at = 1 }
		w[1].reports_to = "parent"
	end
	for _, x in { lead, a, b, solo } do x.spheres = { "dev" } end
	mid.spheres = { "ops" }
	local source = list({ lead, a, mid, b, solo })
	L.project(source, {})
	local function order(l)
		local out = {}
		for _, x in Model.lane(l, "needs") do table.insert(out, tostring(x.pane)) end
		return table.concat(out, ",")
	end
	check("6 whole, the crew stands at its first need's place", order(source) == "1,5", order(source))
	local focused = FocusView.list(source, { "dev" }, nil)
	check("6 split by a focus, the rest of the crew takes its own first need's place", focused ~= nil and order(focused) == "4,5,1", if focused ~= nil then order(focused) else "nil")
end

-- 7. A lead that edits its own prompt (omp's Edit & resend, a rewind) goes on
-- in a new session that names the old one (`forked_from`): its crew stays.
do
	local lead, w = agent(1, "BUNDLE: Kit", 10, "working"), agent(2, "DES: Kit", 21, "idle")
	lead.omp_session, lead.forked_from = "new", { "mid", "old" }
	w.lineage = { parent_session = "old", parent_pane = 1, reports_to = "parent", spawn_id = "sp2", at = 1 }
	w.reports_to = "parent"
	local crews = L.crews({ [1] = lead, [2] = w }, {})
	check("7 a lead in a session that continues its own keeps its crew", #crews == 1 and crews[1].root == 1 and #crews[1].members == 2)
	check("7 its idle worker is not released while the lead works", not L.released(w, { [1] = lead, [2] = w }, {}, {}, false))
	local near = agent(3, "BUNDLE: Kit", 30, "idle"); near.omp_session, near.forked_from = "branch", { "old" }
	crews = L.crews({ [1] = lead, [2] = w, [3] = near }, {})
	check("7 the session that continues it most closely is the lead", #crews == 1 and crews[1].root == 3)
	local resumed = agent(4, "BUNDLE: Kit", 30, "idle"); resumed.omp_session = "old"
	crews = L.crews({ [1] = lead, [2] = w, [3] = near, [4] = resumed }, {})
	check("7 the session itself, open again, beats one that continues it", #crews == 1 and crews[1].root == 4)
	lead.state, lead.parked_state, lead.lane = "parked", "working", "working"
	check("7 a parked lead at work runs on: its crew stays", #L.crews({ [1] = lead, [2] = w }, {}) == 1 and not L.released(w, { [1] = lead, [2] = w }, {}, { old = true }, false))
	lead.parked_state, lead.lane, lead.turn_reason = "waiting_input", "needs", nil
	check("7 a parked lead that waits for input releases nobody", not L.released(w, { [1] = lead, [2] = w }, {}, {}, false))
	lead.parked_state, lead.lane, lead.turn_reason = "idle", "idle", "done"
	check("7 a parked lead that finished releases its idle worker, which stays on its card", L.released(w, { [1] = lead, [2] = w }, {}, {}, false) and #L.crews({ [1] = lead, [2] = w }, {}) == 1)
	lead.turn_reason = "awaits"
	check("7 not a parked lead that still waits", not L.released(w, { [1] = lead, [2] = w }, {}, {}, false))
	lead.state = "exited"
	check("7 an exited lead is closed: its worker is released", L.released(w, { [1] = lead, [2] = w }, {}, { old = true }, false) and #L.crews({ [1] = lead, [2] = w }, {}) == 0)
	lead.state, lead.parked_state, lead.turn_reason, lead.lane = "working", nil, nil, "working"
	w.cancelled = { "id:m1" }
	check("7 a leave cancels the continuing lead's message", L.cancelled({ from = 1, to = 2, at = 5, awaits = true, id = "m1" }, { [1] = lead, [2] = w }))
	check("7 not when the session itself is open again", not L.cancelled({ from = 1, to = 2, at = 5, awaits = true, id = "m1" }, { [1] = lead, [2] = w, [4] = resumed }))
	w.cancelled = nil
	lead.forked_from = nil
	check("7 a new session that continues none (/new) is not the lead", #L.crews({ [1] = lead, [2] = w }, {}) == 0)
	check("7 a bad forked_from reads as none", C.read_forked_from({ "a", "b c" }) == nil and C.read_forked_from({}) == nil
		and #(C.read_forked_from({ "a", "b" }) or {}) == 2)
end

-- A merge places crews again from rows that lack the request a turn works on
-- (`task`): a report the lead already took stays taken.
do
	local W = require("../lib/wmodel")
	local function raw(pane, name, since, more)
		local a = { pane = pane, state = "idle", name = name, project = "p", cwd = "/p", since = since,
			focused = false, alert = false }
		for k, v in more do a[k] = v end
		return a
	end
	local function build(window, agents)
		return W.build({ window = window, gen = window, now = 100, agents = agents, queue = {}, others = {}, places = {} })
	end
	local lead = raw(1, "LEAD: x", 90, { omp_session = "s1", turn_started = 80, hands = {} })
	-- The worker asked a question; the turn its answer began reported on "A1",
	-- and the window that owns the pane saw the lead take that report.
	local function worker(reported)
		return raw(2, "WK: y", 70, { omp_session = "s2", turn_started = 50, reports_to = "parent",
			lineage = { parent_session = "s1", parent_pane = 1, reports_to = "parent", spawn_id = "sp", at = 1 },
			prompt_env = { id = "M2", from_pane = 1, from_title = "LEAD: x", reply_to = "Q1", expects_reply = false },
			prompt_sender = 1, reported = reported, reported_to = if reported then "s1" else nil,
			hands = { { to = 1, at = 60, id = "R1", reply_to = "A1", expects_reply = false, delivered = true } } })
	end
	for _, case in { { "lead in another window", build("main", { worker("R1") }), build("2", { lead }) },
		{ "worker in another window", build("main", { lead }), build("2", { worker("R1") }) } } do
		local merged = W.merge(case[2], { case[3] }, 100, nil)
		local member = Model.by_pane(merged.agents, 2)
		check("8 " .. case[1] .. ": a taken report stays taken", member.released == true and member.unreported == nil
			and member.reported == "R1" and member.reported_to == "s1" and member.lane == "idle")
	end
	-- Another window merges only what the list's writer stored.
	check("8 a report the lead takes writes the list again",
		W.key(build("2", { worker(nil) })) ~= W.key(build("2", { worker("R1") })))
end

-- What a parked lead does there travels with the stored list: a view and another
-- window's merge decide from it as the lead's own window does.
do
	local W = require("../lib/wmodel")
	local V = require("../lib/focus_view")
	local function raw(pane, state, more)
		local a = { pane = pane, state = state, name = "A" .. pane, project = "p", cwd = "/p", since = 90, focused = false, alert = false,
			omp_session = "s" .. pane }
		for k, v in more do a[k] = v end
		return a
	end
	local function build(window, agents)
		return W.build({ window = window, gen = window, now = 100, agents = agents, queue = {}, others = {}, places = {} })
	end
	local lead = raw(1, "parked", { parked = true, parked_state = "working" })
	local worker = raw(2, "idle", { reports_to = "parent",
		lineage = { parent_session = "s1", parent_pane = 1, reports_to = "parent", spawn_id = "sp", at = 1 } })
	local built = build("2", { lead, worker })
	local read = assert(Model.read(built))
	local function released(l)
		for _, a in l.agents do if a.pane == 2 then return a.released end end
		error("no worker")
	end
	check("a view of the stored list keeps a parked lead at work", not released(built) and not released(V.list(read, { "b" }, nil)))
	local snapshot = M.build(nil, "holder", { build("main", { raw(3, "idle", {}) }), read }, 100)
	local lease = { owner = "holder", at = 100, dir = "/state", rev = snapshot.rev, merged_at = 100, merged_until = 200 }
	check("the shared merge of a window with a parked agent is taken", M.select(snapshot, lease, built, 101) ~= nil)
end

-- A stale host snapshot must not let a worker rejoin an exited lead.
do
	local Choice = require("../lib/crew_choice")
	local Store = require("../lib/store")
	local worker, lead = agent(2, "worker", 10, "idle"), agent(1, "lead", 10, "exited")
	worker.omp_session, lead.omp_session = "child", "parent"
	worker.lineage = { parent_session = "parent", parent_pane = 1, spawn_id = "job", reports_to = "user", at = 10 }
	local held = {}
	local api = { kv = { get = function(k) return held[k] end, set = function(k, v) held[k] = v end } }
	local get = Store.get
	Store.get = function() return { panes = { ["1"] = { at = 10, omp_session = "parent" } } } end
	local notice
	local joined = Choice.save(api, list({ worker, lead }), worker, false, function(text) notice = text end, function() end)
	Store.get = get
	check("an exited lead overrides stale host facts on join",
		not joined and notice == "Its parent is closed: there is no crew to join" and held[C.report_key("child")] == nil)
end

T.done()
