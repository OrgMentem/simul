-- The six placement rules, retained fan-out, and the round-three crew stages.
local L = require("../lib/links")
local C = require("../lib/contracts")
local Model = require("../lib/model")
local WModel = require("../lib/wmodel")
local Reasons = require("../lib/reasons")
local simul = require("../lib/simul")
local Primary = require("../lib/primary")
local Transcript = require("../lib/transcript")
local T = require("./helpers/check")
local check = T.check
local function agent(pane, state, started, name, hands, reason)
	return { pane = pane, state = state, turn_started = started, since = started,
		title = name .. ": task", project = "release", cwd = "/release", hands = hands or {},
		lane = if state == "working" then "working" elseif state == "waiting_input" or reason then "needs" else "idle",
		reason = if reason then { kind = reason, source = "rules" } else nil,
		seen = false, dismissed = false, alert = false, omp_session = "s" .. pane }
end
-- A worker that `parent` spawned and that reports to it (CONTEXT.md: spawn,
-- reports to); every agent here runs omp session "s<pane>".
local function spawned(a, parent, reports_to)
	a.lineage = { parent_session = "s" .. parent, parent_pane = parent, reports_to = "parent", spawn_id = "sp" .. a.pane, at = 1 }
	a.reports_to = reports_to or "parent"
	return a
end
local function step(agents, ledger, now)
	local turns = L.prepare(agents, ledger)
	local edges = L.reconcile(agents, L.read(ledger), now)
	local placed = L.place_all(agents, now, edges)
	local saved = { schema = 1, panes = {}, turns = turns }
	local list = { schema = C.SCHEMA, window = "main", gen = "test", rev = 1, at = now, agents = {},
		facts = { counts = { needs = 0, working = 0, idle = 0 }, context_warm = 0, context_hot = 0,
			outdated = 0, restartable = 0, projects = 1, others = {} } }
	for _, e in edges do
		local key = tostring(e.from)
		saved.panes[key] = saved.panes[key] or {}
		table.insert(saved.panes[key], e)
	end
	local panes = {}
	for pane in agents do table.insert(panes, pane) end
	table.sort(panes)
	for _, pane in panes do
		local a = table.clone(agents[pane])
		a.lane = placed[pane].lane
		if placed[pane].kind then a.reason = { kind = placed[pane].kind, source = "signal" } end
		list.facts.counts[a.lane] += 1
		table.insert(list.agents, a)
	end
	local queued = {}
	for _, a in list.agents do
		if a.lane == "needs" then
			table.insert(queued, { agent = a, key = {
				rank = simul.queue_rank(if a.cache then a.cache.tone else "unknown"),
				deadline = if a.cache then a.cache.deadline or math.huge else math.huge,
				weight = simul.reason_weight(if a.reason then a.reason.kind else nil, a.state),
				since = a.since, pane = a.pane,
			} })
		end
	end
	table.sort(queued, function(a, b) return simul.queue_before(a.key, b.key) end)
	for i, row in queued do row.agent.queue = i end
	L.project(list, edges)
	return saved, placed, list
end

-- A live shell hand in the transcript can link a turn when no feed is available.
do
	local sender = Transcript.parse(1, {
		{ type = "message", timestamp = "2026-10-29T12:00:00.000Z", message = { role = "user", content = "Start review" } },
		{ type = "message", timestamp = "2026-10-29T12:00:10.000Z", message = { role = "assistant", stopReason = "toolUse",
			content = { { type = "toolCall", name = "bash", id = "send", arguments = { command = "tern run 2 '[ROOT session] Review this'" } } } } },
	}, nil, 1793275220)
	local receiver = Transcript.parse(2, {
		{ type = "message", timestamp = "2026-10-29T12:00:11.000Z", message = { role = "user", content = "[ROOT session] Review this" } },
	}, nil, 1793275220)
	local agents = { agent(1, "working", sender.turn_started, "ROOT", sender.handoffs), agent(2, "idle", receiver.turn_started, "WORKER", nil, "done") }
	agents[2].prompt_from = receiver.prompt_from
	local saved, placed = step(agents, nil, (receiver.turn_started or 0) + 1)
	check("a transcript shell hand links the finished receiver to its working sender", #L.read(saved) == 1
		and placed[2].lane == "working" and placed[2].under == 1)
end

-- Message alone is not an await. No prefix is required for a taken message.
do
	local agents = { agent(1, "idle", 10, "ROOT", { { to = 2, at = 20 } }, "done"), agent(2, "working", 21, "WORKER") }
	local saved, placed, list = step(agents, nil, 30)
	check("one-way sender stays in needs", placed[1].lane == "needs")
	check("a one-way message after its sender's turn forms no crew", #list.crews == 0 and agents[2].prompt_sender == 1)
	agents[1].reason.kind = "awaits"
	local _, waiting = step(agents, saved, 30)
	check("explicit await waits on a working receiver", waiting[1].lane == "working" and waiting[1].under == 2)
	agents[2].state, agents[2].lane = "waiting_input", "needs"
	local _, asking = step(agents, saved, 30)
	check("await points at a visible question", asking[1].lane == "idle" and asking[1].under == 2 and asking[2].lane == "needs")
end

-- Queued messages do not fail while the receiver is busy; grace is 60 seconds.
do
	local agents = { agent(1, "idle", 10, "ROOT", { { to = 2, at = 20 } }, "awaits"), agent(2, "working", 1, "WORKER") }
	local saved, placed = step(agents, nil, 200)
	check("busy receiver queues a message beyond grace", placed[1].lane == "working" and L.edge(L.read(saved)[1], agents, 200) == "queued")
	agents[2].turn_started = 201
	local taken = step(agents, saved, 202)
	check("a delayed untagged queued message takes its next turn", #L.read(taken) == 1 and agents[2].prompt_sender == 1)
	agents[2].state, agents[2].turn_started = "idle", 1
	local _, pending = step(agents, nil, 79)
	local _, failed = step(agents, nil, 80)
	check("idle receiver has a full sixty-second grace", pending[1].lane == "working")
	check("not taken fails exactly at grace", failed[1].lane == "needs" and failed[1].kind == "not_taken")
end

-- A receiver hides only under the driver that still runs the sending turn.
do
	local agents = { agent(1, "working", 10, "ROOT", { { to = 2, at = 20 } }), agent(2, "idle", 21, "WORKER", nil, "done") }
	local saved, placed = step(agents, nil, 30)
	check("same-turn live driver holds an ordinary receiver", placed[2].lane == "working" and placed[2].under == 1)
	agents[1].state, agents[1].lane = "idle", "needs"
	check("pending classification keeps the message", #L.read(step(agents, saved, 39)) == 1)
	agents[1].reason = { kind = "done", source = "rules" }
	local ended, released = step(agents, saved, 40)
	check("ended one-way message closes", #L.read(ended) == 0 and released[2].lane == "needs")
	agents[1].state, agents[1].reason = "working", { kind = "awaits", source = "rules" }
	local _, silent = step(agents, nil, 40)
	check("silent finish beats a live driver", silent[2].lane == "needs" and silent[2].kind == "unanswered")
end

-- Failures outrank another driver that could otherwise hide their sender.
do
	local agents = {
		agent(1, "idle", 21, "MID", { { to = 3, at = 30 } }, "done"),
		agent(2, "working", 10, "ROOT", { { to = 1, at = 20 } }),
		agent(3, "idle", 1, "LAST"),
	}
	local _, placed = step(agents, nil, 100)
	check("not taken beats a live driver", placed[1].kind == "not_taken" and placed[1].lane == "needs")
end

-- Prompting either endpoint, marking done, closing, and expiry end a link.
for _, target in { 1, 2 } do
	local agents = { agent(1, "idle", 10, "ROOT", { { to = 2, at = 20 } }, "awaits"), agent(2, "working", 21, "WORKER") }
	local saved = step(agents, nil, 30)
	agents[target].turn_started = 50
	agents[target].hands = {}
	local closed = step(agents, saved, 51)
	check("direct prompt closes endpoint " .. target, #L.read(closed) == 0)
	local again = step(agents, closed, 52)
	check("closed message does not resurrect on next poll " .. target, #L.read(again) == 0)
end
for _, state in { "dismissed", "exited", "missing" } do
	local agents = { agent(1, "idle", 10, "ROOT", { { to = 2, at = 20 } }, "awaits"), agent(2, "working", 21, "WORKER") }
	local saved = step(agents, nil, 30)
	if state == "dismissed" then agents[2].dismissed = true elseif state == "exited" then agents[2].state = "exited" else agents[2] = nil end
	check(state .. " closes the edge", #L.read(step(agents, saved, 40)) == 0)
end

-- Round three: all fan-out, W1 reply, W3 ask, W2 silent, final root report.
do
	local agents = {
		agent(1, "idle", 10, "LEAD", { { to = 2, at = 20 }, { to = 3, at = 20 }, { to = 4, at = 20 } }, "awaits"),
		spawned(agent(2, "working", 21, "W1"), 1), spawned(agent(3, "working", 21, "W2"), 1), spawned(agent(4, "working", 21, "W3"), 1),
	}
	local saved, placed, list = step(agents, nil, 30)
	check("fan-out forms one four-member working crew", #list.crews == 1 and #list.crews[1].members == 4 and list.crews[1].lane == "working")
	check("fan-out retains every target", #L.read(saved) == 3 and placed[1].lane == "working")
	agents[2].state, agents[2].lane, agents[2].hands = "idle", "needs", { { to = 1, at = 40 } }
	agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 41, {}
	saved, placed, list = step(agents, saved, 45)
	check("W1 reply waits under the lead without explicit awaits", placed[2].lane == "working" and placed[2].under == 1)
	check("reply turn retains W2 and W3 and the original root", #list.crews[1].members == 4 and list.crews[1].root == 1)
	agents[4].state, agents[4].lane = "waiting_input", "needs"
	agents[4].reason = { kind = "dialog", source = "signal" }
	agents[4].cache = { tone = "expiring", deadline = 240, ttl = 3600 }
	saved, placed, list = step(agents, saved, 46)
	check("W3 asks raises the one crew card", list.crews[1].lane == "needs" and list.crews[1].needs[1] == 4)
	agents[3].state, agents[3].lane = "idle", "needs"
	agents[3].cache = { tone = "warm", deadline = 720, ttl = 3600 }
	saved, placed, list = step(agents, saved, 47)
	check("W2 silent stays visible beside W3", placed[3].kind == "unanswered" and #list.crews[1].needs == 2)
	check("needs members sort by earliest deadline", list.crews[1].needs[1] == 4 and list.crews[1].needs[2] == 3)
	check("the root keeps its own cache and reason; its card stands for the most urgent member", list.agents[1].cache == nil and list.agents[1].reason.kind == "awaits"
		and Model.face(list, list.agents[1]).pane == 4 and Model.lane(list, "needs")[1].pane == 1)
	check("root keeps its own lane", list.agents[1].own_lane == "working")
	check("needs you counts the crew card once, working counts agents", list.facts.counts.needs == 1 and list.facts.counts.working == 2 and #Model.lane(list, "needs") == 1 and #Model.lane(list, "working") == 0)
	check("working count names members inside another lane", list.facts.in_crews.working == 2)
	local read = Model.read(list)
	check("list parser preserves crews and lane-count facts", read and #read.crews[1].members == 4 and read.facts.counts.needs == 1 and read.facts.in_crews.working == 2)
	check("list parser preserves member originals and provenance", read.agents[1].own_lane == "working" and read.agents[1].prompt_sender == 2 and read.agents[3].turn_started == 21)
	local projects = Model.projects(read, 47)
	check("project map keeps four agents with original root lane", #projects[1].agents == 4 and projects[1].working == 2 and projects[1].needs == 2)
	local key = WModel.key(list)
	list.crews[1].needs = { 3, 4 }
	check("changed urgent member changes list key", WModel.key(list) ~= key)
	agents[3].hands, agents[4].hands = { { to = 1, at = 50 } }, { { to = 1, at = 51 } }
	agents[4].state, agents[4].lane = "idle", "needs"
	agents[1].state, agents[1].lane, agents[1].turn_started = "idle", "needs", 52
	agents[1].reason = { kind = "done", source = "rules" }
	saved, placed, list = step(agents, saved, 60)
	check("processed replies close the edges; the crew lasts while its workers live", #list.crews == 1 and #L.read(saved) == 0)
	check("resolution leaves only the root report", placed[1].lane == "needs" and placed[2].lane == "idle" and placed[3].lane == "idle" and placed[4].lane == "idle")
end

-- One-way pipelines close processed upstream work; idle rings cannot hide.
do
	local agents = { agent(1, "idle", 10, "SCOUT", { { to = 2, at = 20 } }, "done"),
		agent(2, "idle", 21, "WRITER", { { to = 3, at = 30 } }, "done"), agent(3, "working", 31, "EDITOR") }
	local saved, placed, list = step(agents, nil, 40)
	check("pipeline closes upstream message and keeps the one-way edge out of crews", #L.read(saved) == 1 and #list.crews == 0)
	check("pipeline does not invent waits", placed[1].lane == "needs" and placed[2].lane == "needs")
	local ring = { agent(1, "idle", 10, "ONE", { { to = 2, at = 20 } }, "awaits"),
		agent(2, "idle", 10, "TWO", { { to = 3, at = 20 } }, "awaits"), agent(3, "idle", 10, "THREE", { { to = 1, at = 20 } }, "awaits") }
	local _, stalled, grouped = step(ring, nil, 100)
	check("three idle senders all surface not-taken failures", stalled[1].lane == "needs" and stalled[2].lane == "needs" and stalled[3].lane == "needs" and #grouped.crews == 0)
	check("edges older than 24 hours expire", #L.read(step(ring, nil, 90000)) == 0)
end

do
	local ledger, writes = nil, 0
	local lease_kv = {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value)
			if key == C.LINKS_KEY then ledger = value; writes += 1 else lease_kv[key] = value end
		end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local facts = {
		[1] = { at = 30, turn = "end", turn_at = 29, turn_started = 10, handoffs = { { to = 2, at = 20 } }, reason = { kind = "awaits", source = "rules" } },
		[2] = { at = 30, turn_started = 21 },
	}
	local states = { ["1"] = { state = "idle", at = 29 }, ["2"] = { state = "working", at = 21 } }
	local secondary = { kv = api.kv }
	local other = Primary.new(secondary, "b")
	check("another host stays secondary", not other.tick(25))
	L.publish(secondary, facts, states, { true, true }, 30)
	check("a secondary publishes no links", writes == 0 and ledger == nil)
	L.publish(api, facts, states, { true, true }, 30)
	check("host stores a live edge and prompt provenance", #L.read(ledger) == 1 and ledger.turns["2"].from == 1)
	L.publish(api, facts, states, { true, true }, 31)
	check("unchanged host ledger does not write again", writes == 1)
	-- Another process's write puts back the file from before the first ledger.
	ledger = nil
	L.publish(api, {}, states, { true, true }, 32)
	check("reload without facts retains live edges, also after a lost write", #L.read(ledger) == 1)
	L.publish(api, {}, states, { true }, 33)
	check("pane closure prunes even while facts are missing", #L.read(ledger) == 0)
	check("reload retains the remaining prompt cutoff", ledger.turns["1"].cut == 10 and ledger.turns["2"] == nil)
end

-- The host marks the sessions of released workers in the ledger, for the omp
-- extension (Links.released_sessions): a worker its lead finished with, and
-- one whose lead no pane runs; not the lead, and not a worker whose lead works.
do
	local ledger = nil
	local lease_kv = {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value) if key == C.LINKS_KEY then ledger = value else lease_kv[key] = value end end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local function from(parent: string)
		return { parent_session = parent, parent_pane = 1, reports_to = "parent", spawn_id = "s-" .. parent, at = 1 }
	end
	local facts = {
		[1] = { at = 30, turn = "end", turn_at = 29, turn_started = 10, reason = { kind = "done", source = "rules" }, omp_session = "lead" },
		[2] = { at = 30, turn_at = 25, turn_started = 21, omp_session = "w1", lineage = from("lead") },
		[3] = { at = 30, turn_at = 25, turn_started = 21, omp_session = "w2", lineage = from("gone") },
	}
	local states = { ["1"] = { state = "idle", at = 29 }, ["2"] = { state = "idle", at = 25 }, ["3"] = { state = "idle", at = 25 } }
	L.publish(api, facts, states, { true, true, true }, 30)
	local released = if ledger ~= nil then ledger.released else nil
	check("the host marks a worker its lead finished with, with the lead's turn, and one whose lead no pane runs",
		released ~= nil and released.w1 ~= nil and released.w1.why == "finished" and released.w1.turn == 10
		and released.w2 ~= nil and released.w2.why == "closed" and released.lead == nil)
	states["1"].state = "working"
	L.publish(api, facts, states, { true, true, true }, 31)
	check("not a worker whose lead works", ledger.released ~= nil and ledger.released.w1 == nil and ledger.released.w2.why == "closed")
end

-- A lead whose turn failed, or left a message nobody took, has not finished
-- with its workers: the host's ledger says as the card does.
do
	local ledger = nil
	local lease_kv = {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value) if key == C.LINKS_KEY then ledger = value else lease_kv[key] = value end end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "s", at = 1 }
	local facts = {
		[1] = { at = 30, turn = "end", turn_at = 29, turn_started = 10, stop = "error", omp_session = "lead" },
		[2] = { at = 30, turn_at = 25, turn_started = 21, omp_session = "w1", lineage = lineage },
	}
	local states = { ["1"] = { state = "idle", at = 29 }, ["2"] = { state = "idle", at = 25 } }
	L.publish(api, facts, states, { true, true }, 30)
	check("a lead whose turn failed releases nobody in the ledger", ledger ~= nil and ledger.released == nil)
	facts[1] = { at = 130, turn = "end", turn_at = 29, turn_started = 10, reason = { kind = "done", source = "rules" }, omp_session = "lead",
		handoffs = { { to = 3, at = 15, id = "m", expects_reply = true } } }
	facts[3] = { at = 130, turn_at = 120, turn_started = 100, omp_session = "other" }
	states["3"] = { state = "idle", at = 120 }
	L.publish(api, facts, states, { true, true, true }, 130)
	check("nor one whose message was not taken", ledger.released == nil)
end

local function envelope(id, from, expects_reply, reply_to)
	return { id = id, from_pane = from, from_title = "sender renamed", expects_reply = expects_reply, reply_to = reply_to }
end
local function exact(ledger, id)
	for _, edge in L.read(ledger) do if edge.id == id then return edge end end
	return nil
end


do
	local agents = {
		agent(1, "idle", 10, "LEAD", {}, "awaits"),
		spawned(agent(2, "working", 11, "WORKER"), 1),
	}
	local direct = step(agents, nil, 12)
	agents[1].hands = { { to = 2, at = 20 }, { to = 2, at = 21, id = "exact-ask", expects_reply = true } }
	agents[2].turn_started = 22
	agents[2].start_irc = { id = "wake", from = "412/Helper" }
	local woke, _, list = step(agents, direct, 23)
	local legacy = exact(woke, nil)
	check("an IRC wake leaves the earlier user cut and does not infer a sender pane",
		agents[2].user_prompt_at == 11 and agents[2].prompt_sender == nil and woke.turns["2"].cut == 11)
	check("an IRC wake does not take a legacy message or an exact request",
		legacy ~= nil and legacy.to_turn == nil and L.edge(legacy, agents, 23) == "queued"
		and exact(woke, "exact-ask").to_turn == nil)
	check("IRC provenance does not change the worker's crew", #list.crews == 1 and list.crews[1].root == 1)
	agents[2].steers = { envelope("exact-ask", 1, true) }
	local taken = step(agents, woke, 24)
	check("a Simul steer during the IRC turn still takes its exact request", exact(taken, "exact-ask").to_turn == 22)
	agents[2].turn_started, agents[2].steers = 25, nil
	agents[2].start_irc = { id = "wake2", from = "412/Helper" }
	local later = step(agents, taken, 26)
	check("a later IRC wake does not close an already open request",
		exact(later, "exact-ask").to_turn == 22 and agents[2].user_prompt_at == 11)
end

-- A message to an agent you stopped waits: your next prompt's turn takes it.
do
	local agents = {
		agent(1, "idle", 10, "LEAD", { { to = 2, at = 20, id = "ask", expects_reply = true } }, "awaits"),
		spawned(agent(2, "idle", 11, "WORKER"), 1),
	}
	local ledger = step(agents, nil, 21)
	agents[2].state, agents[2].lane, agents[2].turn_started = "working", "working", 30
	agents[2].steers = { envelope("ask", 1, true) }
	ledger = step(agents, ledger, 31)
	local edge = exact(ledger, "ask")
	check("your prompt's turn that takes a waiting message keeps its edge", edge ~= nil and agents[2].user_prompt_at == 30
		and L.edge(edge, agents, 31) == "taken")
	agents[2].turn_started, agents[2].steers = 40, nil
	check("your next prompt ends it", exact(step(agents, ledger, 41), "ask") == nil)
end

-- Exact provenance beats both a misleading sender prefix and a nearer timestamp.
do
	local agents = {
		agent(1, "idle", 10, "OLD", { { to = 3, at = 20, id = "older", expects_reply = true } }, "done"),
		agent(2, "idle", 10, "TEXT", { { to = 3, at = 199, id = "nearer", expects_reply = true } }, "done"),
		agent(3, "working", 200, "RECEIVER"),
	}
	agents[3].prompt_from, agents[3].prompt_env = "TEXT", envelope("older", 1, true)
	local saved, placed = step(agents, nil, 201)
	check("envelope sender beats the text prefix and timestamp", agents[3].prompt_sender == 1 and saved.turns["3"].from == 1)
	check("only the exact id binds to the receiving turn", exact(saved, "older").to_turn == 200 and exact(saved, "nearer").to_turn == nil)
	check("reply expectation is a fact without an awaits judgment", exact(saved, "older").awaits and placed[1].lane == "working")
	agents[3].prompt_env = nil
	local reloaded = step(agents, saved, 202)
	check("same-turn reload restores exact prompt provenance", agents[3].prompt_env.id == "older" and exact(reloaded, "older").to_turn == 200)
end

-- Two ids to the same pane at the same timestamp remain independent.
do
	local agents = {
		agent(1, "idle", 10, "ROOT", {
			{ to = 2, at = 20, id = "first", expects_reply = true },
			{ to = 2, at = 20, id = "second", expects_reply = true },
		}, "awaits"),
		agent(2, "working", 21, "WORKER"),
	}
	agents[2].prompt_env = envelope("first", 1, true)
	local saved = step(agents, nil, 30)
	check("distinct ids do not collapse at the same timestamp", #L.read(saved) == 2)
	agents[2].hands = { { to = 1, at = 40, id = "answer", expects_reply = false, reply_to = "first" } }
	agents[2].state, agents[2].lane = "idle", "needs"
	saved = step(agents, saved, 40)
	check("a successful exact reply closes only its matching request", exact(saved, "first") == nil and exact(saved, "second") ~= nil and exact(saved, "answer") ~= nil)
	agents[1].state, agents[1].lane, agents[1].turn_started = "working", "working", 41
	agents[1].prompt_env = envelope("answer", 2, false, "first")
	saved = step(agents, saved, 42)
	check("a delivered reply does not leave a reverse edge", #L.read(saved) == 1 and exact(saved, "second") ~= nil and exact(saved, "answer") == nil)
	agents[2].state, agents[2].lane, agents[2].turn_started = "working", "working", 43
	agents[2].prompt_env, agents[2].hands = envelope("second", 1, true), {}
	saved = step(agents, saved, 44)
	agents[2].hands = { { to = 1, at = 45, id = "last-answer", expects_reply = false, reply_to = "second" } }
	agents[1].turn_started, agents[1].prompt_env = 46, envelope("last-answer", 2, false, "second")
	local closed, _, list = step(agents, saved, 47)
	check("the last delivered reply closes every edge", #L.read(closed) == 0)
	agents[1].hands = { { to = 2, at = 20, id = "first", expects_reply = true }, { to = 2, at = 20, id = "second", expects_reply = true } }
	agents[2].hands = { { to = 1, at = 45, id = "last-answer", expects_reply = false, reply_to = "second" } }
	local again = step(agents, closed, 48)
	check("closed ids do not return from stale hands on a later poll", #L.read(again) == 0)
end

-- Explicit false never inherits a judge's wait or an implicit conversation wait.
do
	local hand = { to = 2, at = 20, id = "one-way", expects_reply = false }
	local agents = { agent(1, "idle", 10, "ROOT", { hand }, "awaits"), agent(2, "working", 21, "WORKER") }
	agents[2].prompt_env = envelope("one-way", 1, false)
	local saved, placed = step(agents, nil, 30)
	check("explicit false overrides an awaits judgment", not exact(saved, "one-way").awaits and placed[1].lane == "needs" and placed[1].under == nil)
	agents[1].reason = nil
	local _, judging = step(agents, saved, 31)
	check("explicit false does not wait for a pending judgment", judging[1].lane == "needs" and judging[1].under == nil)
	agents[2].turn_started, agents[2].prompt_env = 40, envelope("unrelated", 3, false)
	local closed = step(agents, saved, 41)
	check("receiver next turn closes a no-reply edge", #L.read(closed) == 0)
	local fresh = { agent(1, "idle", 10, "ROOT", { hand }, "awaits"), agent(2, "working", 21, "WORKER") }
	fresh[2].prompt_env = envelope("one-way", 1, false)
	local reloaded = step(fresh, closed, 42)
	check("fresh objects cannot resurrect a closed id", #L.read(reloaded) == 0 and reloaded.turns["1"].known["one-way"] == 20)
end

-- A spawn's hand can reach the ledger before the new pane's omp writes its
-- feed (user, 2026-11-25: PENTST's crew sat in needs you while its worker
-- ran the scan it waited on). The poll without the receiver must not close
-- the id for the rest of the lead's turn.
do
	local hand = { to = 2, at = 20, id = "spawn", expects_reply = true, delivered = true }
	local early = step({ [1] = agent(1, "idle", 10, "LEAD", { hand }, "awaits") }, nil, 21)
	check("a hand to a pane with no facts yet stays unknown", #L.read(early) == 0 and (early.turns["1"].known == nil or early.turns["1"].known.spawn == nil))
	local agents = { agent(1, "idle", 10, "LEAD", { hand }, "awaits"), spawned(agent(2, "working", 22, "WORKER"), 1) }
	agents[2].prompt_env = envelope("spawn", 1, true)
	local saved, placed, list = step(agents, early, 30)
	check("the spawned worker opens the edge once it shows up", exact(saved, "spawn") ~= nil and placed[1].lane == "working" and placed[1].under == 2)
	check("the crew waits in working, not needs you", #list.crews == 1 and list.crews[1].lane == "working")
end

-- Shell senders use title and time matching beside envelope-aware senders.
do
	local agents = {
		agent(1, "idle", 10, "OLD", { { to = 2, at = 20 } }, "awaits"),
		agent(2, "working", 21, "LEGACY"),
		agent(3, "idle", 10, "NEW", { { to = 4, at = 20, id = "mixed", expects_reply = false } }, "awaits"),
		agent(4, "working", 100, "EXACT"),
	}
	agents[2].prompt_from = "OLD"
	agents[4].prompt_from, agents[4].prompt_env = "OLD", envelope("mixed", 3, false)
	local saved, placed, list = step(agents, nil, 101)
	check("shell and envelope-based messages coexist in one ledger", #L.read(saved) == 2)
	check("shell matching remains intact beside exact matching", agents[2].prompt_sender == 1 and agents[4].prompt_sender == 3)
	check("only the shell sender inherits the judge's wait", placed[1].lane == "working" and placed[3].lane == "needs")
end

-- A receiver's envelope can resolve a request before its reply tool facts arrive.
do
	local agents = {
		agent(1, "idle", 10, "ROOT", { { to = 2, at = 20, id = "envelope-request", expects_reply = true } }, "awaits"),
		agent(2, "working", 21, "WORKER"),
	}
	agents[2].prompt_env = envelope("envelope-request", 1, true)
	local saved = step(agents, nil, 30)
	agents[1].state, agents[1].lane, agents[1].turn_started = "working", "working", 41
	agents[1].prompt_env = envelope("envelope-reply", 2, false, "envelope-request")
	local closed, _, list = step(agents, saved, 42)
	check("reply envelope alone closes its exact request", #L.read(closed) == 0)
end

-- Another agent's message that omp took as a steer into a turn you prompted
-- (user, 2026-11-21: "looks like Simul just lost track of the LAYER
-- agent?"): the turn stays yours, so the finished receiver needs you although
-- the steering agent took its reply, and each steered message is delivered.
do
	local agents = {
		agent(1, "idle", 10, "HEALTH", { { to = 2, at = 30, id = "ask", expects_reply = true } }, "awaits"),
		agent(2, "working", 20, "LAYER"),
	}
	agents[2].steers = { envelope("ask", 1, true) }
	local saved, placed = step(agents, nil, 31)
	check("a steered request is taken: its sender waits under the receiver",
		exact(saved, "ask").to_turn == 20 and placed[1].lane == "working" and placed[1].under == 2)
	check("a steer does not make its sender the turn's sender", agents[2].prompt_sender == nil)
	agents[2].hands = { { to = 1, at = 32, id = "answer", expects_reply = false, reply_to = "ask" } }
	agents[1].turn_started, agents[1].prompt_env, agents[1].hands = 33, envelope("answer", 2, false, "ask"), {}
	agents[2].state, agents[2].lane = "idle", "needs"
	local closed, finished = step(agents, saved, 200)
	check("the receiver of a steer whose sender took its reply still needs you", finished[2].lane == "needs" and #L.read(closed) == 0)
	local notes = { [3] = agent(3, "idle", 10, "NOTE", { { to = 4, at = 30, id = "fyi", expects_reply = false } }, "done"), [4] = agent(4, "working", 20, "BUSY") }
	notes[4].steers = { envelope("fyi", 3, false) }
	local kept = step(notes, nil, 31)
	notes[4].state, notes[4].lane = "idle", "needs"
	local _, later = step(notes, kept, 200)
	check("a one-way steer is taken, never 'not taken' once its receiver idles", later[3].lane == "needs" and later[3].kind == nil)
end

-- The host persists closures and exact provenance through missing-fact reloads.
do
	local ledger
	local lease_kv = {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value)
			if key == C.LINKS_KEY then ledger = value else lease_kv[key] = value end
		end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local facts = {
		[1] = { at = 30, turn = "end", turn_at = 29, turn_started = 10,
			handoffs = { { to = 2, at = 20, id = "host-request", expects_reply = true } } },
		[2] = { at = 30, turn_started = 21, prompt_env = envelope("host-request", 1, true) },
	}
	local states = { ["1"] = { state = "idle", at = 29 }, ["2"] = { state = "working", at = 21 } }
	L.publish(api, facts, states, { true, true }, 30)
	check("host publishes envelope facts without title matching", exact(ledger, "host-request").to_turn == 21 and ledger.turns["2"].env.id == "host-request")
	facts[2].turn_started, facts[2].prompt_env = 35, nil
	facts[2].start_irc = { id = "omp-wake", from = "456/Helper" }
	L.publish(api, facts, states, { true, true }, 36)
	check("host keeps the request open across an IRC wake", exact(ledger, "host-request") ~= nil
		and exact(ledger, "host-request").to_turn == 21 and ledger.turns["2"].cut == nil)
	facts[1].turn_started, facts[1].prompt_env = 41, envelope("host-reply", 2, false, "host-request")
	facts[2].handoffs = { { to = 1, at = 40, id = "host-reply", expects_reply = false, reply_to = "host-request" } }
	states["1"].state = "working"
	L.publish(api, facts, states, { true, true }, 42)
	check("host persists both closed ids", #L.read(ledger) == 0 and ledger.turns["1"].known["host-request"] == 20 and ledger.turns["2"].known["host-reply"] == 40)
	L.publish(api, {}, states, { true, true }, 43)
	L.publish(api, facts, states, { true, true }, 44)
	check("host reload does not revive a request or its delivered reply", #L.read(ledger) == 0)
end

do
	local agents = {
		agent(1, "idle", 10, "ROOT", { { to = 2, at = 20, id = "question", expects_reply = true } }, "awaits"),
		agent(2, "working", 21, "WORKER"),
	}
	agents[2].prompt_env = envelope("question", 1, true)
	local saved = step(agents, nil, 30)
	agents[2].state, agents[2].lane = "idle", "needs"
	agents[2].hands = { { to = 1, at = 40, id = "answer-question", reply_to = "question", expects_reply = true } }
	agents[1].state, agents[1].lane, agents[1].turn_started = "working", "working", 41
	agents[1].prompt_env = envelope("answer-question", 2, true, "question")
	local followup, placed = step(agents, saved, 42)
	local kept = exact(followup, "answer-question")
	local followup_ok = kept ~= nil and kept.awaits and placed[2].lane == "working"
	agents[2].hands = { { to = 1, at = 40, id = "answer", reply_to = "question", expects_reply = false } }
	agents[1].state, agents[1].lane = "idle", "needs"
	agents[1].prompt_env = envelope("answer", 2, false, "question")
	local closed, first = step(agents, saved, 43)
	local again, later = step(agents, closed, 44)
	local completion_ok = first[2].lane == "idle" and later[2].lane == "idle" and #L.read(again) == 0
	if not followup_ok then print("FAIL delivered reply requesting another answer stays open") end
	if not completion_ok then print("FAIL closed reply keeps responder idle on later polls") end
	check("delivered reply requesting another answer stays open", followup_ok)
	check("closed reply keeps responder idle on later polls", completion_ok)
end

-- A worker's report to its lead does not need you (user, 2026-11-22: "a
-- worker's done report to its lead shouldn't need me"). KATA replied while
-- ARENA waited on an ask dialog, so the reply sat in ARENA's queue and the
-- crew card stayed in needs you after the answer.
do
	local agents = {
		agent(1, "waiting_input", 10, "ARENA", { { to = 2, at = 20, id = "build", expects_reply = true } }),
		spawned(agent(2, "working", 21, "KATA"), 1),
	}
	agents[2].prompt_env = envelope("build", 1, true)
	local saved = step(agents, nil, 30)
	agents[2].state, agents[2].lane, agents[2].reason = "idle", "needs", { kind = "done", source = "rules" }
	agents[2].hands = { { to = 1, at = 40, id = "built", expects_reply = false, reply_to = "build" } }
	local queued, asking = step(agents, saved, 200)
	check("a reply queued at a lead in a dialog idles the worker", exact(queued, "built") ~= nil and asking[2].lane == "idle")
	agents[1].state, agents[1].lane = "working", "working"
	local _, answered, after = step(agents, queued, 201)
	check("answering the lead's dialog takes the crew out of needs you", answered[2].lane == "idle" and after.crews[1].lane == "working")
	agents[1].steers = { envelope("built", 2, false, "build") }
	local taken, steered = step(agents, queued, 202)
	check("a reply the busy lead took as a steer idles the worker", exact(taken, "built") == nil and steered[2].lane == "idle")
	agents[1].state, agents[1].lane, agents[1].steers = "idle", "needs", nil
	local _, dropped = step(agents, queued, 300)
	check("a reply the idle lead never took still needs you", dropped[2].lane == "needs" and dropped[2].kind == "not_taken")
end

-- A worker asks its lead a question, the lead answers, and the worker's next
-- turn reports (0.214.0): the report must answer the task to close it, or
-- the worker needs you as "finished without replying". A failed turn's
-- report to the lead idles the worker the same way.
do
	local function round(report_to, reason)
		local agents = {
			agent(1, "idle", 10, "LEAD", { { to = 2, at = 20, id = "build", expects_reply = true } }),
			spawned(agent(2, "working", 21, "W"), 1),
		}
		agents[2].prompt_env = envelope("build", 1, true)
		local saved = step(agents, nil, 30)
		-- The worker asks; the lead takes the question.
		agents[2].state, agents[2].lane = "idle", "idle"
		agents[2].hands = { { to = 1, at = 31, id = "q9", expects_reply = true } }
		agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 35, {}
		agents[1].prompt_env = envelope("q9", 2, true)
		saved = step(agents, saved, 36)
		-- The lead answers; the worker takes the answer.
		agents[1].state, agents[1].lane = "idle", "idle"
		agents[1].hands = { { to = 2, at = 40, id = "a9", expects_reply = false, reply_to = "q9" } }
		agents[2].state, agents[2].lane, agents[2].turn_started, agents[2].hands = "working", "working", 41, {}
		agents[2].prompt_env = envelope("a9", 1, false, "q9")
		saved = step(agents, saved, 42)
		-- The worker's turn ends with its report; the busy lead took it.
		agents[2].state, agents[2].lane, agents[2].reason = "idle", "needs", { kind = reason, source = "signal" }
		agents[2].hands = { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = report_to } }
		agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 51, {}
		agents[1].prompt_env = envelope("r9", 2, false, report_to)
		local _, placed = step(agents, saved, 52)
		return placed[2]
	end
	local old = round(nil, "done")
	check("a report that answers only the lead's answer leaves the task open", old.lane == "needs" and old.kind == "unanswered")
	check("a report that answers the open task idles the worker", round("build", "done").lane == "idle")
	check("a failed turn's report to the lead idles the worker", round("build", "failed").lane == "idle")
end

-- The lead takes a worker's report, ends that turn, and you prompt it: the
-- worker reported and stays out of needs you while the lead works on your
-- prompt (2026-11-24: a crew card sat in needs you for a report its working
-- lead had taken a day before). A new request from the lead ends it.
do
	local agents = {
		agent(1, "idle", 10, "LEAD", { { to = 2, at = 20, id = "build", expects_reply = true } }),
		spawned(agent(2, "working", 21, "W"), 1),
	}
	agents[2].prompt_env = envelope("build", 1, true)
	local saved = step(agents, nil, 30)
	agents[2].state, agents[2].lane = "idle", "needs"
	agents[2].hands = { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build" } }
	agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 51, {}
	agents[1].prompt_env = envelope("r9", 2, false, "build")
	saved = step(agents, saved, 52)
	check("the ledger keeps the report the lead took with the worker's turn", saved.turns["2"].reported == "r9")
	agents[1].state, agents[1].lane = "idle", "needs"
	saved = step(agents, saved, 60)
	-- You prompt the lead: its new turn holds no envelope of the report.
	agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].prompt_env = "working", "working", 100, nil
	local placed, list
	saved, placed, list = step(agents, saved, 101)
	check("a report the lead took stays taken after you prompt the lead", placed[2].lane == "idle")
	check("so the crew of a working lead and its reported worker works", list.crews[1] ~= nil and list.crews[1].lane == "working")
	-- The worker's omp ends (hibernated, quit): a transcript read has no
	-- automatic report among the hands and does not know the turn's request.
	local live_hands, live_env = agents[2].hands, agents[2].prompt_env
	for _, env in { live_env, envelope("f1", 1, false, "rep1") } do
		agents[2].hands, agents[2].prompt_env = {}, env
		saved, placed = step(agents, saved, 105)
		check("a taken report stays taken when the worker's feed ends", placed[2].lane == "idle" and saved.turns["2"].reported == "r9" and agents[2].reported == "r9")
	end
	agents[2].hands, agents[2].prompt_env = live_hands, live_env
	-- The lead's next request starts a new worker turn; that turn ends
	-- without a reply, the lead is idle, and the worker needs you again.
	agents[1].hands = { { to = 2, at = 110, id = "fix", expects_reply = true } }
	agents[2].state, agents[2].lane, agents[2].turn_started = "working", "working", 111
	agents[2].prompt_env = envelope("fix", 1, true)
	saved = step(agents, saved, 112)
	check("the worker's next turn clears the kept report", saved.turns["2"].reported == nil)
	agents[1].state, agents[1].lane = "idle", "needs"
	agents[2].state, agents[2].lane = "idle", "needs"
	_, placed = step(agents, saved, 120)
	check("the next turn of the worker does not inherit the old report", placed[2].lane == "needs" and placed[2].kind == "unanswered")
end

-- The extension reloads before the lead reads the report. Replay remembers
-- the answer but has no hand. Only the open edge proves the send.
do
	local lead = agent(1, "working", 10, "LEAD", { { to = 2, at = 15, id = "build", expects_reply = true } })
	local report = { to = 1, at = 35, id = "done", reply_to = "build", expects_reply = false }
	local worker = spawned(agent(2, "idle", 20, "WORKER", { report }, "done"), 1)
	worker.prompt_env = envelope("build", 1, true)
	local saved = step({ lead, worker }, nil, 36)
	local replay = spawned(agent(2, "idle", 20.003, "WORKER", {}, "done"), 1)
	replay.prompt_env = worker.prompt_env
	local placed
	saved, placed = step({ lead, replay }, saved, 100)
	check("a reload leaves the unread report queued without claiming delivery",
		placed[2].lane == "idle" and exact(saved, "done") ~= nil and saved.turns["2"].reported == nil)
	local other = spawned(agent(2, "idle", 40, "WORKER", {}, "done"), 1)
	other.prompt_env = envelope("test", 1, true)
	local _, later = step({ lead, other }, saved, 101)
	check("the queued report cannot answer the worker's next request", later[2].lane == "needs")
	lead.steers = { envelope("done", 2, false, "build") }
	saved, placed = step({ lead, replay }, saved, 102)
	check("the lead takes the retained report without the worker's hand",
		placed[2].lane == "idle" and exact(saved, "done") == nil and saved.turns["2"].reported == "done")
	lead = agent(1, "working", 110, "LEAD")
	saved, placed = step({ lead, replay }, saved, 111)
	check("the report stays taken after the lead starts another turn",
		placed[2].lane == "idle" and saved.turns["2"].reported_to == "s1")
	replay.hands = { report }
	saved = step({ lead, replay }, saved, 112)
	check("the hand returning cannot reopen the report", exact(saved, "done") == nil)
end

-- The worker reported to a lead that works on and has not read it yet; then its
-- omp ends, and only its session tells of the report: the writer's entry, or
-- the tool result of a message that it sent itself. A compaction since keeps both.
do
	local function line(role, text) return { type = "message", timestamp = "2026-12-25T12:00:00.000Z", message = { role = role, content = text, stopReason = "stop" } } end
	local prompt = line("user", "[simul_message id: t1; from: 1; title: LEAD; reply: yes; re: -]\nDo it")
	local squeezed = { type = "compaction", id = "c", summary = "s" }
	local entry = { type = "custom", customType = "simul-answered", timestamp = "2026-12-25T12:00:01.000Z", data = { id = "r1", to = 1, reply_to = "t1",
		turn = { env = { id = "t1", from_pane = 1, from_title = "LEAD", expects_reply = true }, started_at = 1798200000, task = "t1" } } }
	local older = { type = "custom", customType = "simul-answered", timestamp = "2026-12-25T12:00:01.000Z", data = { id = "r1", reply_to = "t1" } }
	local own = { type = "message", timestamp = "2026-12-25T12:00:01.000Z", message = { role = "toolResult", toolName = "simul_message", toolCallId = "x", isError = false,
		details = { id = "r1", to = 1, expects_reply = false, reply_to = "t1" } } }
	local START = 1798200000
	for i, case in {
		{ "its entry", { prompt, line("assistant", "Done."), entry } },
		{ "its entry, compacted after it", { prompt, line("assistant", "Done."), entry, squeezed } },
		{ "its entry, compacted before it", { prompt, squeezed, line("assistant", "Done."), entry } },
		{ "its entry alone in the read", { entry } },
		{ "an older entry", { prompt, line("assistant", "Done."), older } },
		{ "its own message", { prompt, own, line("assistant", "Done.") } },
		{ "the ledger alone (an older writer)", { prompt, line("assistant", "Done.") } },
	} do
		local facts = Transcript.parse(6100 + i, case[2], nil, START + 5)
		local lead = agent(1, "working", START - 50, "LEAD", { { to = 2, at = START - 1, id = "t1", expects_reply = true } })
		local worker = spawned(agent(2, "idle", START, "WORKER", { { to = 1, at = START + 1, id = "r1", expects_reply = false, reply_to = "t1" } }, "done"), 1)
		worker.prompt_env, worker.task = { id = "t1", from_pane = 1, from_title = "LEAD", expects_reply = true }, "t1"
		local agents = { lead, worker }
		local saved, live = step(agents, nil, START + 2)
		worker.hands, worker.prompt_env, worker.task, worker.re_question, worker.turn_started = facts.handoffs or {}, facts.prompt_env, facts.task, facts.re_question, facts.turn_started
		local ended
		saved, ended = step(agents, saved, START + 200)
		check("an unread report whose omp ended, from " .. case[1], ended[2].lane == live[2].lane and live[2].lane ~= "needs", tostring(ended[2].lane) .. " " .. tostring(ended[2].kind))
		-- The same session in a new pane, long after: no new message to the lead.
		if case[2][#case[2]] == entry or case[2][1] == entry then
			local moved = spawned(agent(3, "idle", facts.turn_started, "WORKER", facts.handoffs, nil), 1)
			moved.prompt_env, moved.task = facts.prompt_env, facts.task
			local fresh, placed = step({ [1] = agent(1, "idle", START + 900, "LEAD"), [3] = moved }, nil, START + 1000)
			check("an old report in a new pane is no open message", #L.read(fresh) == 0 and placed[3].kind ~= "not_taken", tostring(placed[3].kind))
		end
	end
end

-- The lead answered a clarification. The worker explicitly answered the
-- original task and quit before the lead took the report.
do
	local start = 1798200000
	local answer = { id = "target", from_pane = 1, from_title = "LEAD", expects_reply = false, reply_to = "clarify" }
	local function ended(pane, turn)
		return Transcript.parse(pane, {
			{ type = "message", timestamp = "2026-12-25T12:00:00.000Z", message = { role = "user",
				content = "[simul_message id: target; from: 1; title: LEAD; reply: no; re: clarify]\nRelease." } },
			{ type = "message", timestamp = "2026-12-25T12:00:01.000Z", message = { role = "toolResult", toolName = "simul_message",
				toolCallId = "send", details = { id = "built", to = 1, expects_reply = false, reply_to = "build", delivered = false, turn = turn } } },
			{ type = "message", timestamp = "2026-12-25T12:00:02.000Z", message = { role = "assistant", content = "Done.", stopReason = "stop" } },
		}, nil, start + 3)
	end
	local facts = ended(6190, { env = answer, started_at = start, task = "build", re_question = true })
	local lead = agent(1, "working", start - 10, "LEAD", { { to = 2, at = start - 1, id = "target", expects_reply = false, reply_to = "clarify" } })
	local worker = spawned(agent(2, "idle", facts.turn_started, "WORKER", facts.handoffs, "done"), 1)
	worker.prompt_env, worker.task, worker.re_question = facts.prompt_env, facts.task, facts.re_question
	local agents = { lead, worker }
	local saved = step(agents, nil, start + 4)
	check("an explicit report on the original task waits for the lead", worker.task == "build" and worker.re_question
		and saved.turns["2"].reported == nil and exact(saved, "built") ~= nil)
	lead.steers = { envelope("built", 2, false, "build") }
	saved = step(agents, saved, start + 5)
	check("the lead takes the explicit report after writer shutdown", saved.turns["2"].reported == "built" and exact(saved, "built") == nil)
	lead.steers, lead.hands, lead.turn_started = nil, {}, start + 100
	local later, placed = step(agents, saved, start + 101)
	check("the worker stays idle when the lead moves on", later.turns["2"].reported == "built" and placed[2].lane == "idle")
	check("an older explicit receipt cannot identify the task", ended(6191, nil).task == nil)
	check("a late receipt cannot attribute another turn", ended(6192, { env = envelope("earlier", 1, false, "clarify"), started_at = start, task = "build" }).task == nil)
end

-- A leave cancelled request A, and after the join the worker's report
-- answered B, which the same turn took. The lead reads it and moves on.
do
	local start = 1798200000
	local env = { id = "A", from_pane = 1, from_title = "LEAD", expects_reply = true }
	local facts = Transcript.parse(6193, {
		{ type = "message", timestamp = "2026-12-25T12:00:00.000Z", message = { role = "user",
			content = "[simul_message id: A; from: 1; title: LEAD; reply: yes; re: -]\nBuild." } },
		{ type = "message", timestamp = "2026-12-25T12:00:01.000Z", message = { role = "assistant", content = "Checked.", stopReason = "stop" } },
		{ type = "custom", customType = "simul-answered", timestamp = "2026-12-25T12:00:01.000Z",
			data = { id = "onB", to = 1, reply_to = "B", turn = { env = env, started_at = start, task = "B" } } },
	}, nil, start + 3)
	for _, ended in { false, true } do
		local lead = agent(1, "working", start - 10, "LEAD", {
			{ to = 2, at = start - 1, id = "A", expects_reply = true }, { to = 2, at = start + 0.5, id = "B", expects_reply = true } })
		local worker = spawned(agent(2, "idle", start, "WORKER", { { to = 1, at = start + 1, id = "onB", expects_reply = false, reply_to = "B" } }, "done"), 1)
		worker.prompt_env, worker.task, worker.steers, worker.cancelled = env, "B", { envelope("B", 1, true) }, { "id:A" }
		local agents = { lead, worker }
		local saved = step(agents, nil, start + 2)
		if ended then
			worker.hands, worker.prompt_env, worker.task, worker.steers = facts.handoffs or {}, facts.prompt_env, facts.task, facts.steers
		end
		lead.steers = { envelope("onB", 2, false, "B") }
		saved = step(agents, saved, start + 5)
		lead.steers, lead.hands, lead.turn_started = nil, {}, start + 100
		local later, placed = step(agents, saved, start + 101)
		check("a report on the request that survived a leave keeps the worker idle, " .. (if ended then "from its session" else "from its feed"),
			later.turns["2"].reported == "onB" and placed[2].lane == "idle", tostring(placed[2].lane))
	end
end

-- The lead took the report in the pane a restart gave it; the worker's omp
-- ends, and a day later the move no longer counts: the report stays taken.
do
	local Moves = require("../lib/moves")
	local env = { id = "t1", from_pane = 9, from_title = "LEAD", expects_reply = true }
	local facts = { turn_started = 100, prompt_env = env, task = "t1", handoffs = { { to = 1, at = 101, id = "r1", expects_reply = false, reply_to = "t1" } } }
	local function worker(now)
		local a = spawned(agent(2, "idle", 100, "WORKER", now.handoffs, "done"), 1)
		a.prompt_env, a.task = now.prompt_env, now.task
		return a
	end
	local lead = agent(1, "working", 110, "LEAD")
	lead.prompt_env = { id = "r1", from_pane = 2, from_title = "WORKER", expects_reply = false, reply_to = "t1" }
	local saved, placed = step({ lead, worker(Moves.facts(facts :: any, { [9] = 1 })) }, nil, 112)
	check("setup: a restarted lead takes the report", placed[2].lane ~= "needs" and saved.turns["2"].reported == "r1")
	facts.handoffs[1].recalled = true
	saved, placed = step({ agent(1, "idle", 500, "LEAD"), worker(facts) }, saved, 87000)
	check("a taken report stays taken after the lead's move no longer counts", placed[2].lane == "idle" and saved.turns["2"].reported == "r1", tostring(placed[2].lane) .. " " .. tostring(placed[2].kind))
end

-- One turn's start read from two places (the transcript entry's time, the
-- live feed's clock) differs by milliseconds: the report the lead took stays
-- kept, after the lead moved on (2026-12-11: HOST sat in needs you).
do
	local agents = {
		agent(1, "idle", 10, "LEAD", { { to = 2, at = 20, id = "build", expects_reply = true } }),
		spawned(agent(2, "working", 21.88, "W"), 1),
	}
	agents[2].prompt_env = envelope("build", 1, true)
	local saved = step(agents, nil, 30)
	agents[2].state, agents[2].lane = "idle", "needs"
	agents[2].hands = { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build" } }
	agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 51, {}
	agents[1].prompt_env = envelope("r9", 2, false, "build")
	saved = step(agents, saved, 52)
	agents[1].turn_started, agents[1].prompt_env = 100, nil
	saved = step(agents, saved, 101)
	agents[2].turn_started = 21.887
	local placed
	saved, placed = step(agents, saved, 102)
	check("a turn start read again a few ms off keeps the kept report", saved.turns["2"].reported == "r9" and placed[2].lane == "idle")
	agents[2].turn_started = 21.88
	saved, placed = step(agents, saved, 103)
	check("and so does a turn start that moves back", saved.turns["2"].reported == "r9" and placed[2].lane == "idle")
end

-- A turn that the lead's answer to a question started works on the request
-- the question was about (`task`): only a reply to that request is kept. A
-- reply to the answer, once your prompt to the lead closed the request, must
-- not hide the unfinished task.
do
	local function answered(reply_to)
		local agents = {
			agent(1, "idle", 40, "LEAD", { { to = 2, at = 40, id = "a9", expects_reply = false, reply_to = "q9" } }),
			spawned(agent(2, "working", 41, "W"), 1),
		}
		agents[2].prompt_env, agents[2].task = envelope("a9", 1, false, "q9"), "build"
		local saved = step(agents, nil, 42)
		agents[2].state, agents[2].lane = "idle", "needs"
		agents[2].hands = { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = reply_to } }
		agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 51, {}
		agents[1].prompt_env = envelope("r9", 2, false, reply_to)
		saved = step(agents, saved, 52)
		agents[1].turn_started, agents[1].prompt_env = 100, nil
		local _, placed = step(agents, saved, 101)
		return placed[2]
	end
	check("a reply to the task an answered question was about stays reported", answered("build").lane == "idle")
	check("a reply to the lead's answer alone does not report the task", answered("a9").lane == "needs")
end

-- The lead answers a worker's report with a follow-up that asks no reply
-- (`re:` names the report): that turn works on no request. A report the
-- lead took, a reply or the automatic report with no `re:`, keeps the
-- worker reported after you prompt the lead (2026-11-26: six workers sat in
-- needs you and held their crew card there while the lead worked). A
-- question of the worker is not a report, and a prompt whose `re:` the
-- reader cannot place stays unknown.
do
	local function follow_up(re_question, hand)
		local agents = {
			agent(1, "idle", 40, "LEAD", { { to = 2, at = 40, id = "f1", expects_reply = false, reply_to = "rep1" } }),
			spawned(agent(2, "working", 41, "W"), 1),
		}
		agents[2].prompt_env, agents[2].re_question = envelope("f1", 1, false, "rep1"), re_question
		local saved = step(agents, nil, 42)
		agents[2].state, agents[2].lane = "idle", "needs"
		agents[2].hands = { hand }
		agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 51, {}
		agents[1].prompt_env = envelope(hand.id, 2, hand.expects_reply == true, hand.reply_to)
		saved = step(agents, saved, 52)
		-- You prompt the lead: its new turn holds no envelope of the report.
		agents[1].turn_started, agents[1].prompt_env = 100, nil
		local _, placed, list = step(agents, saved, 101)
		return placed[2], list
	end
	local reply = { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "f1" }
	local auto = { to = 1, at = 50, id = "r9", expects_reply = false }
	local placed, list = follow_up(false, reply)
	check("a reply to the lead's follow-up to a report stays reported after you prompt the lead", placed.lane == "idle")
	check("so that crew works while its lead works", list.crews[1] ~= nil and list.crews[1].lane == "working")
	check("the automatic report of such a turn counts too", follow_up(false, auto).lane == "idle")
	check("a question to the lead is no report", follow_up(false, { to = 1, at = 50, id = "r9", expects_reply = true }).lane ~= "idle")
	check("nor is a question that answers the follow-up", follow_up(false, { to = 1, at = 50, id = "r9", expects_reply = true, reply_to = "f1" }).lane ~= "idle")
	check("a follow-up the reader cannot place stays unknown", follow_up(nil, reply).lane == "needs")
	check("an answer to a question with no task stays unknown", follow_up(true, reply).lane == "needs")
end

-- Tern hibernates a worker after a long turn: the prompt is out of the
-- transcript reader's reach, so no read shows where the turn began. The
-- report its lead took stays taken for that turn, and for no other.
do
	local function reported(taken)
		local agents = {
			agent(1, "idle", 10, "LEAD", { { to = 2, at = 20, id = "build", expects_reply = true } }),
			spawned(agent(2, "working", 21, "W"), 1),
		}
		agents[2].prompt_env = envelope("build", 1, true)
		local saved = step(agents, nil, 30)
		agents[2].state, agents[2].lane, agents[2].turn_id = "idle", "needs", "w1"
		agents[2].hands = { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build" } }
		agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 45, {}
		if taken then agents[1].steers = { envelope("r9", 2, false, "build") } end
		return agents, (step(agents, saved, 52))
	end
	-- What a read of the ended session gives (Transcript.parse with the prompt cut).
	local function ended(id, session, state)
		local a = spawned(agent(2, state or "idle", nil, "W"), 1)
		a.since, a.hands, a.lane, a.turn_id = 50, nil, if state == "working" then "working" else "needs", id
		a.omp_session = session or "s2"
		return a
	end
	local agents, saved = reported(true)
	-- You prompt the lead: its new turn holds nothing of the report.
	agents[1].turn_started, agents[1].steers = 100, nil
	local again, placed, list = saved, nil, nil
	for poll = 1, 3 do
		agents[2] = ended("w1")
		again, placed, list = step(agents, again, 100 + poll)
	end
	check("a taken report survives a turn start out of reach", placed[2].lane == "idle" and again.turns["2"].reported == "r9" and again.turns["2"].started == 21)
	check("so the crew works when you prompt its lead", list.crews[1] ~= nil and list.crews[1].lane == "working" and #list.crews[1].needs == 0)
	agents[2] = ended(nil)
	local unread
	unread, placed = step(agents, saved, 101)
	check("also before the first read of the ended session", placed[2].lane == "idle" and unread.turns["2"].reported == "r9")
	agents[2] = ended("w1")
	_, placed = step(agents, unread, 102)
	check("and after that read", placed[2].lane == "idle")
	for _, case in { { "another turn", "w2" }, { "another session", "w1", "s9" }, { "an unread other session", nil, "s9" } } do
		agents[2] = ended(case[2], case[3])
		local other
		other, placed = step(agents, saved, 101)
		check(case[1] .. " with no start does not inherit the report", placed[2].lane == "needs" and other.turns["2"].reported == nil)
	end
	agents[2] = ended("w1", nil, "working")
	local busy = step(agents, saved, 101)
	agents[2] = ended("w2")
	_, placed = step(agents, busy, 102)
	check("a turn that began after it needs you", busy.turns["2"].reported == nil and placed[2].lane == "needs")
	-- The read takes a peer's message that came into the turn for its prompt.
	local function steered(id, live)
		local a = ended(id)
		a.turn_started, a.prompt_env, a.from_read = 30, envelope("sync", 3, true), if live then nil else true
		a.hands = { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build" } }
		return a
	end
	agents[2] = steered("w1")
	local misread
	misread, placed = step(agents, saved, 101)
	check("a message inside the turn read as its prompt drops no report", placed[2].lane == "idle"
		and misread.turns["2"].reported == "r9" and misread.turns["2"].started == 21 and misread.turns["2"].from == 1)
	agents[2] = steered("w2")
	_, placed = step(agents, saved, 101)
	check("but a peer's later turn is a new one", placed[2].lane == "needs")
	-- A fork ends on the same message: the same finished turn.
	agents[2] = ended("w1", "s9")
	agents[2].forked_from = { "s2" }
	_, placed = step(agents, saved, 101)
	check("a fork of the reported turn keeps its report", placed[2].lane == "idle")
	agents[2] = steered("w1", true)
	check("and the live feed's own start stands", (step(agents, saved, 101)).turns["2"].started == 30)
	-- The lead reads the report only after the worker's omp ended.
	agents, saved = reported(false)
	agents[2] = ended("w1")
	saved, placed = step(agents, saved, 60)
	check("an unread report waits at the busy lead", placed[2].lane == "idle" and saved.turns["2"].reported == nil and exact(saved, "r9") ~= nil)
	agents[1].steers, agents[2] = { envelope("r9", 2, false, "build") }, ended("w1")
	saved = step(agents, saved, 61)
	agents[1].turn_started, agents[1].steers, agents[2] = 100, nil, ended("w1")
	saved, placed = step(agents, saved, 101)
	check("and stays taken once the lead read it", placed[2].lane == "idle" and saved.turns["2"].reported == "r9")
end

-- The same through the host: Transcript facts of a session whose reader cut
-- the prompt, published into the ledger.
do
	local ledger, lease_kv = nil, {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value) if key == C.LINKS_KEY then ledger = value else lease_kv[key] = value end end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local lineage = { parent_session = "s1", parent_pane = 1, reports_to = "parent", spawn_id = "sp2", at = 5 }
	local worker = { at = 26, turn = "w", turn_at = 26, turn_started = 20, omp_session = "s2", lineage = lineage,
		prompt_env = envelope("ask", 1, true), task = "ask",
		handoffs = { { to = 1, at = 25, id = "rep", reply_to = "ask", expects_reply = false, delivered = true } } }
	local states, present = { ["1"] = { state = "working", at = 19 }, ["2"] = { state = "idle", at = 26 } }, { [1] = true, [2] = true }
	L.publish(api, { [1] = { at = 28, turn_started = 19, omp_session = "s1" }, [2] = worker }, states, present, 28)
	local cut = Transcript.parse(6194, {
		{ gap = "read" },
		{ type = "message", id = "w", timestamp = "2026-12-25T12:00:02.000Z", message = { role = "assistant", content = "Done.", stopReason = "stop" } },
	}, nil, 40)
	cut.omp_session, cut.lineage = "s2", lineage
	check("setup: the read has the turn's end and not its start", cut.turn == "w" and cut.turn_started == nil and cut.prompt_env == nil)
	L.publish(api, { [1] = { at = 41, turn_started = 40, omp_session = "s1" }, [2] = cut }, states, present, 41)
	check("the host keeps the report of a turn whose start is out of reach", ledger.turns["2"].reported == "rep" and ledger.turns["2"].started == 20)
end

-- The lead's answer to a question begins a turn after the worker had already
-- reported on its request: no request waits, so the automatic report (no
-- `re:`) is that turn's report. Without the first report the request may
-- still be unfinished, also when a prompt from you closed it.
do
	local function answered(first, re_question, leaves)
		local agents = {
			agent(1, "idle", 10, "LEAD", { { to = 2, at = 20, id = "build", expects_reply = true } }),
			spawned(agent(2, "working", 21, "W"), 1),
		}
		agents[2].prompt_env, agents[2].task = envelope("build", 1, true), "build"
		local saved = step(agents, nil, 30)
		agents[2].state, agents[2].lane = "idle", "needs"
		agents[2].hands = { { to = 1, at = 31, id = "q9", expects_reply = true } }
		agents[1].state, agents[1].lane, agents[1].turn_started, agents[1].hands = "working", "working", 32, {}
		agents[1].prompt_env = envelope("q9", 2, true)
		if first then
			table.insert(agents[2].hands, { to = 1, at = 33, id = "r1", expects_reply = false, reply_to = "build" })
			if first == "taken" then agents[1].steers = { envelope("r1", 2, false, "build") } end
		end
		saved = step(agents, saved, 36)
		-- The lead answers; that turn of the worker ends with its report.
		agents[1].hands = { { to = 2, at = 40, id = "a9", expects_reply = false, reply_to = "q9" } }
		agents[2].turn_started, agents[2].prompt_env, agents[2].task, agents[2].re_question = 41, envelope("a9", 1, false, "q9"), nil, re_question
		agents[2].hands = { { to = 1, at = 50, id = "auto", expects_reply = false } }
		if leaves == "before" then agents[2].reports_to = "user" end
		agents[1].steers = { envelope("r1", 2, false, "build"), envelope("auto", 2, false) }
		saved = step(agents, saved, 52)
		-- You prompt the lead.
		agents[1].turn_started, agents[1].prompt_env, agents[1].steers, agents[1].hands = 100, nil, nil, {}
		if leaves == "after" then agents[2].reports_to = "user" end
		local _, placed, list = step(agents, saved, 101)
		return placed[2].lane, if list.crews[1] then list.crews[1].lane else nil
	end
	local lane, crew = answered("taken", true)
	check("a report after an answered question counts when the request had its report", lane == "idle" and crew == "working", lane .. " " .. crew)
	check("also when the lead had not read that first report yet", answered("sent", true) == "idle")
	check("with no first report the request may be open: the worker needs you", answered(nil, true) == "needs")
	check("a worker that left before that report reports to you", answered("taken", true, "before") == "needs")
	check("and so does one that left after it", answered("taken", true, "after") == "needs")
	check("nor does it count when no writer says what the prompt answered", answered("taken", nil) == "needs")
end

-- The same exchanges with a peer in the lead's place prove nothing about the
-- lead: the worker needs you.
do
	-- The peer's request had its answer; its answer to a question began the
	-- next turn, which ends with a message to the peer.
	local w = spawned(agent(2, "idle", 21, "W", { { to = 3, at = 31, id = "q9", expects_reply = true },
		{ to = 3, at = 33, id = "r1", expects_reply = false, reply_to = "sync", delivered = true } }), 1)
	w.lane, w.prompt_env, w.task = "needs", envelope("sync", 3, true), "sync"
	local lead, other = agent(1, "working", 10, "LEAD"), agent(3, "working", 10, "PEER", { { to = 2, at = 20, id = "sync", expects_reply = true } })
	local saved = step({ lead, w, other }, nil, 36)
	w = spawned(agent(2, "idle", 41, "W", { { to = 3, at = 50, id = "fyi", expects_reply = false, delivered = true } }), 1)
	w.lane, w.prompt_env, w.re_question = "needs", envelope("a9", 3, false, "q9"), true
	other.hands = { { to = 2, at = 40, id = "a9", expects_reply = false, reply_to = "q9" } }
	local after, placed = step({ lead, w, other }, saved, 52)
	check("a message to a peer after its answer is no report", placed[2].lane == "needs" and after.turns["2"].reported == nil)
	-- The peer's answer began the turn and its later request came into it.
	w = spawned(agent(2, "idle", 41, "W", { { to = 3, at = 50, id = "r2", expects_reply = false, reply_to = "more", delivered = true } }), 1)
	w.lane, w.prompt_env, w.steers = "needs", envelope("a9", 3, false, "q9"), { envelope("more", 3, true) }
	after, placed = step({ lead, w, other }, nil, 52)
	check("nor is a reply to a peer's request in a turn of unknown request", placed[2].lane == "needs" and after.turns["2"].reported == nil)
end

-- In a turn whose request no read knows, a reply to a message that did ask
-- for one is a report; the edge that proves it goes with that same reply.
do
	local function replied(expects_reply)
		local agents = {
			agent(1, "working", 10, "LEAD", { { to = 2, at = 20, id = "fix", expects_reply = expects_reply },
				{ to = 2, at = 40, id = "a9", expects_reply = false, reply_to = "q9" } }),
			spawned(agent(2, "idle", 41, "W", { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "fix" } }), 1),
		}
		agents[2].lane, agents[2].prompt_env = "needs", envelope("a9", 1, false, "q9")
		local saved = step(agents, nil, 51)
		agents[1].steers = { envelope("r9", 2, false, "fix") }
		saved = step(agents, saved, 52)
		agents[1].turn_started, agents[1].steers, agents[1].hands = 100, nil, {}
		local _, placed = step(agents, saved, 101)
		return placed[2].lane
	end
	check("a reply to an earlier request reports in a turn of unknown request", replied(true) == "idle")
	check("a reply to a message that asked nothing does not", replied(false) == "needs")
end

-- Another worker's message began the turn, and the worker answered its lead's
-- request in it: it reported to the lead, not to you.
do
	local function peer(case)
		local asks = case.fyi ~= true
		local agents = {
			agent(1, "working", 10, "LEAD", { { to = 2, at = 11, id = "build", expects_reply = asks } }),
			spawned(agent(2, "working", 12, "W"), 1),
			spawned(agent(3, "working", 12, "PEER", { { to = 2, at = 20, id = "sync", expects_reply = case.owes == true } }), 1),
		}
		agents[2].prompt_env = envelope("build", 1, asks)
		local saved = step(agents, nil, 13)
		agents[2].turn_started, agents[2].prompt_env = 21, envelope("sync", 3, case.owes == true)
		saved = step(agents, saved, 22)
		agents[2].state, agents[2].lane = "idle", "needs"
		agents[2].hands = { { to = case.to or 1, at = 30, id = "r9", expects_reply = case.question == true, reply_to = "build" } }
		if case.left then agents[2].reports_to = "user" end
		-- The peer ends its turn before the lead reads the report.
		agents[3].state, agents[3].lane, agents[3].dismissed, agents[3].hands = "idle", "idle", true, {}
		local queued
		saved, queued = step(agents, saved, 31)
		agents[1].steers = { envelope("r9", 2, case.question == true, "build") }
		saved = step(agents, saved, 32)
		-- You prompt the lead.
		agents[1].turn_started, agents[1].steers, agents[1].hands = 100, nil, {}
		local after, placed, list = step(agents, saved, 101)
		return placed[2], queued[2], list, after
	end
	local placed, queued, list, saved = peer({})
	check("a report to the lead counts in a turn a peer began", placed.lane == "idle" and saved.turns["2"].reported == "r9" and saved.turns["2"].reported_to == "s1", placed.lane)
	check("also while it waits at the busy lead", queued.lane == "idle", queued.lane)
	check("and the crew works with its lead", list.crews[1].lane == "working")
	check("a reply to a lead's message that asked nothing is no report", (peer({ fyi = true })).lane == "needs")
	check("nor is a question to the lead", select(4, peer({ question = true })).turns["2"].reported == nil)
	check("a worker that left the crew reports to you", (peer({ left = true })).lane == "needs")
	check("a reply to another agent is no report to the lead", (peer({ to = 3 })).lane == "needs")
	-- It leaves the crew after the lead took the report, its feed there or gone.
	for _, gone in { false, true } do
		local _, _, _, after = peer({})
		local w = spawned(agent(2, "idle", 21, "W", if gone then {} else { { to = 1, at = 30, id = "r9", expects_reply = false, reply_to = "build" } }), 1, "user")
		w.lane, w.prompt_env = "needs", envelope("sync", 3, false)
		local later, left = step({ agent(1, "working", 100, "LEAD"), w }, after, 102)
		check("leaving the crew ends such a report, feed " .. (if gone then "gone" else "live"), left[2].lane == "needs" and later.turns["2"].reported == nil)
	end
end

-- A second message begins another turn within a second of the first, each
-- with an envelope or typed by a shell.
for _, case in { { "sync", "sync2" }, { "sync", nil }, { nil, "sync2" }, { nil, nil } } do
	local function begin(w, id, at)
		w.lane, w.prompt_env = "needs", if id then envelope(id, 3, false) else nil
		return agent(3, "working", 5, "PEER", if id then {} else { { to = 2, at = at - 0.1 } })
	end
	local w = spawned(agent(2, "idle", 21, "W", { { to = 1, at = 21.3, id = "r9", expects_reply = false, reply_to = "build", delivered = true } }), 1)
	local peer = begin(w, case[1], 21)
	local lead = agent(1, "working", 10, "LEAD", { { to = 2, at = 11, id = "build", expects_reply = true } })
	local saved = step({ lead, w, peer }, nil, 22)
	local name = tostring(case[1]) .. " then " .. tostring(case[2])
	check("setup: the first turn reported, " .. name, saved.turns["2"].reported == "r9")
	w = spawned(agent(2, "idle", 21.7, "W"), 1)
	peer = begin(w, case[2], 21.7)
	peer.state, peer.lane, peer.dismissed = "idle", "idle", true
	local later, placed = step({ lead, w, peer }, saved, 24)
	check("the next turn does not inherit its report, " .. name, placed[2].lane == "needs" and later.turns["2"].reported == nil, placed[2].lane)
end

-- The report answered a later request that the turn took. The read after
-- hibernation shows that report, takes a peer's message for the prompt and
-- names no request.
do
	local reply = { to = 1, at = 50, id = "onB", expects_reply = false, reply_to = "B", delivered = true }
	local w = spawned(agent(2, "idle", 21, "W", { reply }), 1)
	w.lane, w.prompt_env, w.task, w.turn_id = "needs", envelope("A", 1, true), "B", "w1"
	local saved = step({ agent(1, "working", 10, "LEAD"), w }, nil, 52)
	check("setup: the report on the later request is kept", saved.turns["2"].reported == "onB")
	local read, placed = nil, nil
	for poll = 1, 2 do
		read = spawned(agent(2, "idle", 40, "W", { reply }), 1)
		read.lane, read.prompt_env, read.turn_id, read.from_read = "needs", envelope("sync", 3, true), "w1", true
		saved, placed = step({ agent(1, "working", 100, "LEAD"), read }, saved, 100 + poll)
	end
	check("a misread prompt keeps the request the report answered", placed[2].lane == "idle" and saved.turns["2"].reported == "onB" and saved.turns["2"].task == "B")
end

-- The peer's own request still wants its answer, whatever the lead got.
do
	local agents = {
		agent(1, "working", 10, "LEAD", { { to = 2, at = 11, id = "build", expects_reply = true } }),
		spawned(agent(2, "idle", 21, "W", { { to = 1, at = 30, id = "r9", expects_reply = false, reply_to = "build", delivered = true } }), 1),
		spawned(agent(3, "idle", 12, "PEER", { { to = 2, at = 20, id = "sync", expects_reply = true } }, "done"), 1),
	}
	agents[2].lane, agents[2].prompt_env = "needs", envelope("sync", 3, true)
	local saved, placed = step(agents, nil, 31)
	check("a report to the lead does not answer the peer", saved.turns["2"].reported == "r9" and placed[2].lane == "needs" and placed[2].kind == "unanswered",
		tostring(placed[2].lane) .. " " .. tostring(placed[2].kind))
end

-- The message's receipt says the lead's turn took the report: that is enough,
-- also when no read of the lead's feed ever showed it (the lead went on to
-- your prompt in between and is idle again). Without the receipt the report
-- reads as not taken.
do
	local function receipt(delivered)
		local lead = agent(1, "idle", 100, "LEAD")
		local w = spawned(agent(2, "idle", 21, "W", { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build", delivered = delivered } }), 1)
		w.prompt_env, w.lane = envelope("build", 1, true), "needs"
		local _, placed = step({ lead, w }, nil, 200)
		return placed[2]
	end
	check("a report whose receipt says the lead took it idles the worker", receipt(true).lane == "idle")
	check("without the receipt that report is not taken", receipt(nil).kind == "not_taken")
end

-- A window that lists only its own panes holds the worker without its lead:
-- the report the host kept (here one the lead took as a steer) still idles
-- the worker, read into fresh rows from the ledger.
do
	local agents = {
		agent(1, "working", 45, "LEAD"),
		spawned(agent(2, "idle", 21, "W", { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build" } }), 1),
	}
	agents[2].prompt_env, agents[2].lane = envelope("build", 1, true), "needs"
	agents[1].steers = { envelope("r9", 2, false, "build") }
	local saved = step(agents, nil, 52)
	local w = spawned(agent(2, "idle", 21, "W", { { to = 1, at = 50, id = "r9", expects_reply = false, reply_to = "build" } }), 1)
	w.prompt_env, w.lane = envelope("build", 1, true), "needs"
	local _, placed = step({ [2] = w }, saved, 60)
	check("a window without the lead idles a worker whose report the host kept", placed[2].lane == "idle")
end

check("phrase rules recognize an explicit awaited message", Reasons.rules({ { text = "I handed the key check to VAULT and wait for its answer." } }, {}).kind == "awaits")
check("message words alone never imply await", Reasons.rules({ { text = "I handed the key check to VAULT." } }, {}).kind == "done")
check("phrase rules reject an explicit refusal to wait", Reasons.rules({ { text = "I handed the check to VAULT but do not wait for its answer." } }, {}).kind == "done")
-- A classifier `awaits` is about a build, a review or a person as often as an
-- agent. With no message in the turn there is no edge to wait on: the agent
-- stays in needs you and nothing nests; with a message that has no id it
-- still stands for the wait on that receiver, as the judge's did.
do
	local function classified(hands, kind)
		local list = { agent(1, "idle", 10, "ROOT", hands, kind), agent(2, "working", 21, "WORKER") }
		list[1].reason.source = "classifier"
		return list
	end
	local no_hand = classified(nil, "awaits")
	local saved, placed, list = step(no_hand, nil, 30)
	check("a classified wait on a build or a person with no message nests nothing", #L.read(saved) == 0 and #list.crews == 0
		and placed[1].lane == "needs" and placed[1].under == nil and placed[2].lane == "working" and placed[2].under == nil)
	local handed = classified({ { to = 2, at = 20 } }, "awaits")
	local _, waiting, crewed = step(handed, nil, 30)
	check("a classified wait still stands for a shell message without an id", waiting[1].lane == "working" and waiting[1].under == 2)
	local reported = classified({ { to = 2, at = 20 } }, "done")
	local _, quiet = step(reported, nil, 30)
	check("a classified report with a message does not wait", quiet[1].lane == "needs" and quiet[1].under == nil)
	local asked = classified({ { to = 2, at = 20 } }, "asks")
	local _, ask = step(asked, nil, 30)
	check("a classified request with a message does not wait", ask[1].lane == "needs" and ask[1].under == nil)
end
-- Crews come from reports-to by omp session (CONTEXT.md: crew, loose child,
-- leave crew, cancelled message).
do
	local function lineage(parent_session, parent_pane, at)
		return { parent_session = parent_session, parent_pane = parent_pane, reports_to = "parent", spawn_id = "x", at = at or 1 }
	end
	local function listed(agents)
		return { schema = C.SCHEMA, window = "main", gen = "t", rev = 1, at = 50, agents = agents,
			facts = { counts = { needs = 0, working = 0, idle = 0 }, context_warm = 0, context_hot = 0,
				outdated = 0, restartable = 0, projects = 1, others = {} } }
	end
	-- The lead resumed in pane 7: its session still names it.
	local lead = agent(7, "working", 10, "LEAD"); lead.omp_session = "lead"
	local w1 = agent(2, "working", 21, "W1"); w1.omp_session = "w1"; w1.lineage, w1.reports_to = lineage("lead", 1), "parent"
	local sub = agent(3, "working", 21, "SUB"); sub.omp_session = "sub"; sub.lineage, sub.reports_to = lineage("w1", 2), "parent"
	local mine = agent(4, "working", 21, "MINE"); mine.omp_session = "mine"; mine.lineage, mine.reports_to = lineage("lead", 1), "user"
	local l = listed({ lead, w1, sub, mine })
	L.project(l, {})
	check("a parent is found by its session in another pane; a crew takes the whole tree", #l.crews == 1 and l.crews[1].root == 7
		and #l.crews[1].members == 3 and sub.crew == 7 and mine.crew == nil)
	lead.state = "exited"
	local gone = listed({ lead, w1, sub })
	L.project(gone, {})
	check("a worker whose lead is gone leads its own workers; it is loose itself", #gone.crews == 1 and gone.crews[1].root == 2)
	local a = agent(5, "idle", 10, "A"); a.omp_session = "a"; a.lineage, a.reports_to = lineage("b", 6), "parent"
	local b = agent(6, "idle", 10, "B"); b.omp_session = "b"; b.lineage, b.reports_to = lineage("a", 5), "parent"
	local ring = listed({ a, b })
	L.project(ring, {})
	check("two sessions that name each other make no crew", #ring.crews == 0)
	-- A `wait` call's reply: the row names the agents that still owe one.
	do
		local asker, owes, answered = agent(11, "working", 10, "ASK"), agent(12, "working", 10, "OWES"), agent(13, "idle", 10, "DONE")
		local step = { since = 30, waits = { subagents = {}, jobs = {}, reply = true } }
		asker.step = step
		answered.hands = { { to = 11, at = 25, reply_to = "m2", expects_reply = false } }
		local edges = { { from = 11, to = 13, at = 20, awaits = true, id = "m2" }, { from = 11, to = 12, at = 20, awaits = true, id = "m1" },
			{ from = 11, to = 99, at = 20, awaits = true, id = "m3" }, { from = 12, to = 11, at = 20, awaits = false, id = "m4" } }
		L.owed(listed({ asker, owes, answered }), edges)
		local from = asker.step.waits.from
		check("a wait names the listed agent that owes the reply, not the one that sent it", from ~= nil and table.concat(from, ",") == "12")
		check("the shared step is not written", step.waits.from == nil)
		local held = asker.step
		L.owed(listed({ asker, owes, answered }), edges)
		check("the same answer keeps the same step", asker.step == held)
		L.project(listed({ asker, owes }), {})
		check("a view with only the crews' messages keeps the names", asker.step.waits.from ~= nil)
		L.owed(listed({ asker, owes, answered }), {})
		check("with no open message it names nobody", asker.step.waits.from == nil)
	end
	-- Released workers (CONTEXT.md): the lead closed, or it finished a turn
	-- with no open message between them, whether or not that turn used the
	-- idle worker. Unreported ones: a live lead that never took the worker's
	-- report nor used it in its last turn (the member list's Land).
	do
		local ld = agent(20, "idle", 10, "LEAD"); ld.omp_session = "ld"
		local wk = agent(21, "idle", 21, "WK"); wk.omp_session = "wk"; wk.lineage, wk.reports_to = lineage("ld", 20), "parent"
		local by = { [20] = ld, [21] = wk }
		check("a worker of a lead that finished a turn without it is released", L.released(wk, by, {}))
		check("never used nor reported to: unreported", L.unreported(wk, by))
		wk.reported, wk.prompt_sender = "r1", 20
		check("one that reported to its lead is not unreported", not L.unreported(wk, by))
		wk.prompt_sender = 99
		check("a report to another agent leaves it unreported", L.unreported(wk, by))
		wk.reported, wk.prompt_sender = nil, nil
		ld.hands = { { to = 21, at = 15 } }
		check("a lead whose last turn used it still released it", L.released(wk, by, {}))
		check("but it is not unreported", not L.unreported(wk, by))
		ld.hands = {}
		check("not while a message between them is open", not L.released(wk, by, { { from = 20, to = 21, at = 15, awaits = true } }))
		ld.state = "working"
		check("not while the lead works", not L.released(wk, by, {}))
		ld.state, ld.reason = "idle", { kind = "asks", source = "rules" }
		check("not while the lead asks you something", not L.released(wk, by, {}))
		ld.reason, wk.state = nil, "working"
		check("not while the worker works", not L.released(wk, by, {}))
		wk.state, ld.state = "idle", "exited"
		check("a worker whose lead closed is released", L.released(wk, by, {}))
		check("with nobody to land it, it is not unreported", not L.unreported(wk, by))
		wk.reports_to = "user"
		check("a child that reports to you is never released", not L.released(wk, by, {}))
		-- A parent this list does not hold: another window's, or closed.
		wk.reports_to = "parent"
		local alone = { [21] = wk }
		check("a parent alive in another window keeps its worker", not L.released(wk, alone, {}, { ld = true }))
		check("a parent no window has: released", L.released(wk, alone, {}, {}))
		check("without the machine's sessions the mark stands as it came", L.released(wk, alone, {}, nil, true) and not L.released(wk, alone, {}, nil, false))
		local held = L.sessions({ ["9"] = { at = T0, omp_session = "here" }, ["90"] = { at = T0, omp_session = "copy", forked_from = { "s1" }, remote = { skew = 0 } } } :: any)
		check("a session on another host is none of this machine's", held.here == true and held.copy == nil and held.s1 == nil)
	end
	-- Leave crew cancels the lead's messages to the worker that were open at
	-- the tap (by id, or by time for a legacy one), also after a join, in
	-- every reconciliation; a later message stays.
	lead.state = "working"
	w1.lineage = lineage("lead", 7, 5)
	local agents = { [7] = lead, [2] = w1 }
	local ask = { from = 7, to = 2, at = 20, awaits = true }
	local asked = { from = 7, to = 2, at = 21, awaits = true, id = "asked", expects_reply = true }
	local later = { from = 7, to = 2, at = 40, awaits = true, id = "later", expects_reply = true }
	local report = { from = 2, to = 7, at = 25, awaits = false, id = "report" }
	w1.cancelled = { L.edge_key(ask), L.edge_key(asked) }
	check("a leave cancels the listed messages from the lead only",
		L.cancelled(ask, agents) and L.cancelled(asked, agents) and not L.cancelled(later, agents) and not L.cancelled(report, agents))
	w1.cancelled = nil
	local open = #L.reconcile(agents, { ask, asked, later }, 50)
	w1.cancelled = { L.edge_key(ask), L.edge_key(asked) }
	local kept = L.reconcile(agents, { ask, asked, later }, 50)
	check("cancelled legacy and id-bearing edges do not come back in a reconciliation; a later one stays",
		open == 3 and #kept == 1 and kept[1].id == "later")
	local other = agent(8, "working", 10, "OTHER"); other.omp_session = "other"
	check("only the parent session's messages are cancelled", not L.cancelled({ from = 8, to = 2, at = 20, awaits = true }, { [8] = other, [2] = w1 }))
	local l5 = lineage("lead", 7, 5)
	local rt1, c1 = C.reports_to(l5, { reports_to = "user", at = 30, cancelled = { "id:a" } })
	local rt2, c2 = C.reports_to(l5, { reports_to = "parent", at = 40, cancelled = { "id:a" } })
	local rt3, c3 = C.reports_to(l5, { reports_to = "user", at = 2, cancelled = { "id:a" } })
	-- A leave by your prompt: a newer lineage that reports to you.
	local left = lineage("lead", 7, 5); left.reports_to = "user"
	local rt4, c4 = C.reports_to(left, { reports_to = "parent", at = 2, cancelled = { "id:a" } })
	check("reports_to: a newer choice counts and a join keeps the cancelled list; an older one does not count, and a new spawn drops its list",
		rt1 == "user" and c1[1] == "id:a" and rt2 == "parent" and c2[1] == "id:a" and rt3 == "parent" and c3 == nil and C.reports_to(nil, nil) == nil)
	check("reports_to: a leave by your prompt keeps the list an older leave cancelled", rt4 == "user" and c4 ~= nil and c4[1] == "id:a")
end

do
	-- A crew member's turn that answered its lead skips the classifier.
	local function member(hands, lineage)
		return { at = 50, turn = "t1", turn_started = 20, omp_session = "s2", handoffs = hands,
			prompt_env = { id = "ask", from_pane = 7, from_title = "LEAD: task", expects_reply = true },
			lineage = if lineage == false then nil else { parent_session = "s7", parent_pane = 7, reports_to = "parent", spawn_id = "sp2", at = 5 } }
	end
	local reply = { to = 7, at = 40, id = "r1", expects_reply = false, reply_to = "ask" }
	check("a member's reply to the lead message that began its turn answered the lead",
		L.answered_lead(member({ reply }), nil))
	check("a member that finished without replying, or sent the lead a new message, did not",
		not L.answered_lead(member({}), nil)
			and not L.answered_lead(member({ { to = 7, at = 40, id = "m1", expects_reply = true } }), nil))
	check("a reply to another message or another pane does not count",
		not L.answered_lead(member({ { to = 7, at = 40, id = "r2", reply_to = "older" } }), nil)
			and not L.answered_lead(member({ { to = 9, at = 40, id = "r3", reply_to = "ask" } }), nil))
	check("after you take the member out of the crew its reply is classified again",
		not L.answered_lead(member({ reply }), { reports_to = "user", at = 30 })
			and L.answered_lead(member({ reply }), { reports_to = "user", at = 2 }))
	local own = member({ reply }); own.prompt_env = nil
	check("an agent nobody spawned, or a turn you prompted, is classified",
		not L.answered_lead(member({ reply }, false), nil) and not L.answered_lead(own, nil))
	-- The lead answered the member's question: that answer began this turn,
	-- and the member still works on the task of the lead's first message.
	local answer = member({})
	answer.prompt_env = { id = "ans", from_pane = 7, from_title = "LEAD: task", expects_reply = false, reply_to = "q1" }
	answer.task = "ask"
	answer.handoffs = { { to = 7, at = 40, id = "r4", reply_to = "ans" } }
	check("a reply to the lead's answer, not to the task, did not answer the lead", not L.answered_lead(answer, nil))
	answer.handoffs = { { to = 7, at = 40, id = "r5", reply_to = "ask" } }
	check("a reply to the task in a turn the lead's answer began answered the lead", L.answered_lead(answer, nil))
	answer.task = nil
	check("with no known task such a reply is classified", not L.answered_lead(answer, nil))
end

do
	-- The lead's follow-up to a member's report began the turn (`re_question`
	-- false): it works on no request, so any report to the lead answered it.
	local follow = { at = 50, turn = "t2", turn_started = 20, omp_session = "s2", re_question = false,
		prompt_env = { id = "f1", from_pane = 7, from_title = "LEAD: task", expects_reply = false, reply_to = "rep1" },
		lineage = { parent_session = "s7", parent_pane = 7, reports_to = "parent", spawn_id = "sp2", at = 5 },
		handoffs = { { to = 7, at = 40, id = "r6", expects_reply = false } } }
	check("a member's report on the lead's follow-up to its report answered the lead", L.answered_lead(follow, nil) ~= nil)
	follow.handoffs = { { to = 7, at = 40, id = "r7", expects_reply = true } }
	check("a question to the lead in that turn did not", L.answered_lead(follow, nil) == nil)
	follow.handoffs, follow.re_question = { { to = 7, at = 40, id = "r8", expects_reply = false } }, nil
	check("with no known subject such a report is classified", L.answered_lead(follow, nil) == nil)
end

-- A restart in a new pane (lib/moves.luau): the worker that reported to its
-- lead keeps that report in the ledger under its new pane, so it stays idle
-- in its lead's crew. Its report has no delivery receipt (an older writer),
-- and the lead's later turn no longer holds the steer that took it.
do
	local Moves = require("../lib/moves")
	local ledger
	local function protect(value)
		if type(value) == "table" and getmetatable(value) == nil then
			for _, child in value do protect(child) end
			setmetatable(value, { __metatable = "protected" })
		end
		return value
	end
	local lease_kv = {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value)
			if key == C.LINKS_KEY then ledger = value else lease_kv[key] = value end
		end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local lineage = { parent_session = "s1", parent_pane = 1, reports_to = "parent", spawn_id = "sp2", at = 5 }
	local worker = { at = 26, turn = "w", turn_at = 26, turn_started = 20, omp_session = "s2", lineage = lineage,
		prompt_env = envelope("ask", 1, true), task = "ask",
		handoffs = { { to = 1, at = 25, id = "rep", reply_to = "ask", expects_reply = false } } }
	local lead = { at = 28, turn_started = 27, omp_session = "s1", steers = { envelope("rep", 2, false, "ask") } }
	local states = { ["1"] = { state = "working", at = 27 }, ["2"] = { state = "idle", at = 26 } }
	L.publish(api, { [1] = lead, [2] = worker }, states, { [1] = true, [2] = true }, 28)
	lead = { at = 31, turn = "l", turn_at = 30.5, turn_started = 30, omp_session = "s1" }
	states["1"] = { state = "idle", at = 30.5 }
	L.publish(api, { [1] = lead, [2] = worker }, states, { [1] = true, [2] = true }, 31)
	check("the ledger keeps the report its lead took in an earlier turn", ledger.turns["2"].reported == "rep" and ledger.turns["1"].started == 30)
	local before = ledger
	-- The worker now runs in pane 3; the window moved its spell there.
	states["3"], states["2"] = states["2"], nil
	L.publish(api, { [1] = lead, [3] = worker }, states, { [1] = true, [3] = true }, 32)
	check("without the move the new pane has no report", ledger ~= before and (ledger.turns["3"] == nil or ledger.turns["3"].reported == nil))
	-- Another host's copy of that ledger: not a value this one put back.
	local copy = table.clone(before)
	copy.other_host = true
	ledger = protect(copy)
	L.publish(api, { [1] = lead, [3] = worker }, states, { [1] = true, [3] = true }, 32, nil, Moves.read({ schema = 1, panes = { ["2"] = { to = 3, at = 32 } } }, 32))
	check("the move carries the report to the new pane", ledger.turns["3"].reported == "rep" and ledger.turns["2"] == nil)
	local agents = {
		[1] = agent(1, "idle", 30, "LEAD", {}, "done"),
		[3] = spawned(agent(3, "idle", 20, "WORKER", worker.handoffs, "done"), 1),
	}
	agents[3].omp_session, agents[3].prompt_env, agents[3].task = "s2", worker.prompt_env, "ask"
	local _, placed, list = step(agents, ledger, 33)
	check("the moved worker stays idle in its lead's crew", placed[3].lane == "idle" and #list.crews == 1 and list.crews[1].root == 1)
	-- The new pane later runs another session (`/new`): the edge the move
	-- carried there goes, as the old pane's would have when it closed.
	local carried = { schema = 1, turns = {}, panes = { ["1"] = { { from = 1, to = 3, at = 31, awaits = false, id = "late", moved = true },
		{ from = 1, to = 3, at = 31, awaits = false, id = "own" } } } }
	ledger = carried
	L.publish(api, { [1] = lead, [3] = { at = 32, turn_started = 32, omp_session = "s9" } }, states, { [1] = true, [3] = true }, 32, nil, {}, { [3] = true })
	check("a carried edge to a pane that runs another session goes", exact(ledger, "late") == nil and exact(ledger, "own") ~= nil)
	-- A message the host first read after its receiver moved: Moves.facts
	-- named the new pane, and the edge goes the same way.
	ledger = nil
	local sender = { at = 32, turn = "x", turn_at = 31, turn_started = 30, omp_session = "s1",
		handoffs = Moves.facts({ handoffs = { { to = 2, at = 31, id = "fresh", expects_reply = true } } } :: any, { [2] = 3 }).handoffs }
	L.publish(api, { [1] = sender, [3] = { at = 32, turn_started = 20, omp_session = "s2" } }, states, { [1] = true, [3] = true }, 32)
	check("an edge made from a message read as going to the new pane is marked", exact(ledger, "fresh") ~= nil and exact(ledger, "fresh").moved == true)
	-- The host no longer reads pane 2 as pane 3 then (Moves.read leaves the move out).
	sender = table.clone(sender)
	sender.handoffs = { { to = 2, at = 31, id = "fresh", expects_reply = true } }
	L.publish(api, { [1] = sender, [3] = { at = 32, turn_started = 20, omp_session = "s9" } }, states, { [1] = true, [3] = true }, 32, nil, {}, { [3] = true })
	check("it goes when that pane runs another session", exact(ledger, "fresh") == nil)

	-- A moved from 2 to 3. After `/new`, B moved from 3 to 4. Only A's
	-- move has gone stale, even when B has continued in a fork.
	local raw = Moves.record(Moves.record(nil, 2, 3, 20, "A"), 3, 4, 32, "B")
	for _, session in { "B", "fork" } do
		local before_b = if session == "fork" then { "B" } else nil
		local moves, others = Moves.read(raw, 33, function() return session, before_b end)
		ledger = { schema = 1, turns = {}, panes = {
			["1"] = {
				{ from = 1, to = 3, at = 22, awaits = true, id = "old", to_session = "A", moved = true },
				{ from = 1, to = 3, at = 31, awaits = true, id = "new", to_session = "B", expects_reply = true },
			},
			["3"] = { { from = 3, to = 1, at = 31, awaits = true, id = "back", from_session = "B", expects_reply = true } },
		} }
		local facts = {
			[1] = { at = 33, turn_started = 10, omp_session = "s1" },
			[4] = { at = 33, turn_started = 30, omp_session = session, forked_from = before_b },
		}
		L.publish(api, facts, {}, { [1] = true, [4] = true }, 33, nil, moves, others)
		local incoming, outgoing = exact(ledger, "new"), exact(ledger, "back")
		check("a second move to " .. session .. " carries only the current conversation",
			exact(ledger, "old") == nil and incoming ~= nil and incoming.to == 4 and incoming.to_session == session
				and outgoing ~= nil and outgoing.from == 4 and outgoing.from_session == session)
	end
end

-- The ledger's edges and turn entries go where a moved agent runs now.
do
	local ledger = { schema = 1,
		panes = { ["2"] = { { from = 2, to = 1, at = 30, awaits = true, id = "q" } }, ["1"] = { { from = 1, to = 2, at = 20, awaits = false, id = "go" } } },
		turns = { ["2"] = { started = 20, from = 1, reported = "rep" }, ["1"] = { started = 10, env = envelope("x", 2, false), from = 2 },
			["5"] = { started = 40, reported = "old" }, ["6"] = { started = 41 } } }
	local locked = { __metatable = "protected" }
	-- Simulate the ledger's protected rows from Tern KV.
	for _, rows in ledger.panes do for _, row in rows do setmetatable(row, locked) end end
	setmetatable(ledger.turns["1"].env, locked)
	for _, row in ledger.turns do setmetatable(row, locked) end
	local moved = L.move(ledger, { [2] = 3, [5] = 6 })
	check("edges name the new pane", exact(moved, "q").from == 3 and exact(moved, "go").to == 3 and moved.panes["2"] == nil)
	check("turn entries move with their sender and envelope", moved.turns["3"].reported == "rep" and moved.turns["1"].from == 3 and moved.turns["1"].env.from_pane == 3)
	check("a new pane's own entry for another turn stays", moved.turns["6"].started == 41 and moved.turns["5"] == nil)
	check("the stored ledger is left as it was", ledger.turns["1"].from == 2 and ledger.panes["2"][1].from == 2)
	check("a ledger that names no moved pane is the same value", L.move(ledger, { [9] = 10 }) == ledger)
end

-- A lead that took a worker's report and then resumed in another pane has
-- still taken it.
do
	local function crew(lead_pane, ledger)
		local lead = agent(lead_pane, "idle", 10, "LEAD"); lead.omp_session = "lead"
		local wk = agent(2, "idle", 100, "WK", { { to = 5, at = 110, id = "r1", reply_to = "q1", expects_reply = false, delivered = true } })
		wk.omp_session, wk.reports_to = "w1", "parent"
		wk.lineage = { parent_session = "lead", parent_pane = lead_pane, reports_to = "parent", spawn_id = "x", at = 1 }
		wk.prompt_env = { id = "q1", from_pane = 5, expects_reply = true }
		local agents = { [lead_pane] = lead, [2] = wk }
		local turns = L.prepare(agents, ledger)
		L.project({ agents = { lead, wk }, facts = {} }, {}, {})
		return wk, { schema = 1, panes = {}, turns = turns }
	end
	local before, ledger = crew(5, nil)
	local resumed, again = crew(9, ledger)
	local later = crew(9, again)
	check("a report its lead took stays taken after the lead resumed in another pane",
		before.released and not before.unreported and resumed.released and not resumed.unreported and not later.unreported,
		"unreported " .. tostring(resumed.unreported))
end
-- A dismissed parent's row without its turn's reason kind (a window of an
-- older version wrote it) does not say how the turn ended: nothing is released.
do
	local lead = agent(1, "idle", 10, "LEAD"); lead.dismissed = true
	local wk = spawned(agent(2, "idle", 10, "WK"), 1)
	check("a dismissed parent of unknown outcome keeps its worker", not L.released(wk, { [1] = lead, [2] = wk }, {}))
end

-- A dismissal closes the edges that were there to see: a message sent after it
-- stays, also while the host publishes before a window records the receiver as
-- working.
do
	local T0 = 1000
	-- The ledger after the lead sends `m1` at `sent` to the worker, dismissed
	-- or snoozed at `at`, and after the worker takes it.
	local function send(pane, at, sent, snooze)
		local ledger, lease_kv = nil, {}
		local api = { kv = {
			get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
			set = function(key, value) if key == C.LINKS_KEY then ledger = value else lease_kv[key] = value end end,
		} }
		local primary = Primary.new(api, "a")
		primary.tick(T0); primary.tick(T0 + 4)
		local since = simul.track({}, { { pane = 1, state = "working" }, { pane = 2, state = "working" } }, T0)
		since = simul.track(since, { { pane = 1, state = "idle" }, { pane = 2, state = "idle" } }, T0 + 10)
		since = simul.dismiss(since, pane, nil, nil, snooze)
		since[tostring(pane)].dismissed_at = at
		local lead = { at = T0 + 25, turn_started = T0 + 20, handoffs = { { to = 2, at = sent, id = "m1", expects_reply = true } } }
		local worker = { at = T0 + 11, turn_started = T0 + 1, turn = "end", turn_at = T0 + 10 }
		L.publish(api, { lead, worker }, since, { true, true }, T0 + 25)
		local at_send = #L.read(ledger)
		since = simul.track(since, { { pane = 1, state = "working" }, { pane = 2, state = "working" } }, T0 + 27)
		worker = { at = T0 + 27, turn_started = T0 + 26, prompt_env = { id = "m1", from_pane = 1, expects_reply = true } }
		L.publish(api, { lead, worker }, since, { true, true }, T0 + 27)
		return at_send, #L.read(ledger)
	end
	for _, case in {
		{ "a message to a dismissed receiver keeps its edge", 2, T0 + 15, false, 1 },
		{ "a message to a snoozed receiver keeps its edge", 2, T0 + 15, true, 1 },
		{ "a message from a sender dismissed before it keeps its edge", 1, T0 + 15, false, 1 },
		{ "a dismissal after the message closes its edge", 2, T0 + 25, false, 0 },
		-- `dismissed_at` is in whole seconds, the send is not.
		{ "a dismissal in the message's second closes its edge", 2, T0 + 24, false, 0 },
		{ "a dismissal with no time closes its edge", 2, nil, false, 0 },
	} do
		local at_send, after = send(case[2], case[3], T0 + 24.5, case[4])
		check(case[1], at_send == case[5] and after == case[5], `{at_send} then {after}`)
	end
	-- A receiver whose question you dismissed waits for you, so the message
	-- queued behind it does not hold the sender; once it works again it does.
	local lead = agent(1, "idle", 20, "LEAD", { { to = 2, at = T0 + 24.5, id = "m1", expects_reply = true } }, "awaits")
	local worker = agent(2, "waiting_input", 1, "WORKER")
	worker.dismissed, worker.dismissed_at = true, T0 + 15
	local saved, placed = step({ lead, worker }, nil, T0 + 31)
	check("a queued message to a dismissed question does not hold the sender", #L.read(saved) == 1 and placed[1].lane == "needs", placed[1].lane)
	worker.state, worker.lane, worker.dismissed, worker.dismissed_at = "working", "working", false, nil
	saved, placed = step({ lead, worker }, saved, T0 + 40)
	check("the sender waits under the receiver once it works again", placed[1].lane == "working" and placed[1].under == 2, placed[1].lane)
end

-- A busy worker has queued a request but its sender has no receipt yet.
do
	local Choice = require("../lib/crew_choice")
	local values = {}
	local names = { "pending.s1", "other.s10", "fork.s1.next", "bad+id.s1" }
	local api = {
		kv = { get = function(key) return values[key] end, set = function(key, value) values[key] = value end },
		getenv = function(key) return if key == "SIMUL_FEED_DIR" then "/feed" else nil end,
		fs = { exists = function(folder) return folder == "/feed/inbox/s2/.requests" end, list = function() return names end },
	}
	local lead, worker = agent(1, "working", 10, "LEAD"), spawned(agent(2, "working", 10, "WORKER"), 1)
	local list = { agents = { lead, worker } }
	local function save(leaving)
		Choice.save(api, list :: any, worker, leaving, error, function() end)
		return C.read_report(values[C.report_key("s2")])
	end
	local left = save(true)
	table.insert(names, "later.s1")
	local joined = save(false)
	worker.reports_to, worker.cancelled = C.reports_to(worker.lineage, joined)
	check("leave remembers only the exact parent's pending request", left and left.cancelled and #left.cancelled == 1 and left.cancelled[1] == "id:pending")
	lead.hands = { { id = "pending", to = 2, at = 20, expects_reply = true }, { id = "later", to = 2, at = 20, expects_reply = true } }
	local saved = step({ lead, worker }, nil, 21)
	check("a late receipt cannot reopen the request after join, even with equal send times",
		worker.reports_to == "parent" and exact(saved, "pending") == nil and exact(saved, "later") ~= nil)
	-- An edit of the lead's prompt moved it to a new session: its requests
	-- there are the lead's too, but a fork beside the open lead is another agent.
	names = { "old.s1", "between.s8", "edited.s9", "stranger.s7" }
	local function left_with(agents)
		-- A new api: the kv guard would put this one's saved choice back.
		values, api = {}, table.clone(api)
		list.agents = agents
		local cancelled = save(true).cancelled or {}
		table.sort(cancelled)
		return table.concat(cancelled, " ")
	end
	local edited = agent(3, "working", 10, "LEAD")
	edited.omp_session, edited.forked_from = "s9", { "s8", "s1", "s0" }
	check("leave cancels a pending request from the session the lead went on in",
		left_with({ edited, worker }) == "id:between id:edited id:old")
	check("a fork beside the open lead keeps its request", left_with({ lead, edited, worker }) == "id:old")
	local Store = require("../lib/store")
	local get = Store.get
	Store.get = function() return { panes = { ["3"] = { at = 10, omp_session = "s9", forked_from = { "s8", "s1" } } } } end
	local elsewhere = left_with({ worker })
	Store.get = function() return { panes = { ["1"] = { at = 10, omp_session = "s1" } } } end
	local beside = left_with({ edited, worker })
	Store.get = get
	check("leave finds a continued lead that only another window shows", elsewhere == "id:between id:edited id:old")
	check("a fork does not stand for a lead that another window shows", beside == "id:old")
end

-- Joining a crew needs a parent that is open in some window.
do
	local Choice = require("../lib/crew_choice")
	local Store = require("../lib/store")
	local get = Store.get
	local T0 = 100
	local function join(agents, turns: any, leaving: boolean?): (boolean, string?)
		local held: { [string]: any } = {}
		local api = { kv = { get = function(key) return held[key] end, set = function(key, value) held[key] = value end },
			getenv = function() return nil end, fs = { exists = function() return false end } }
		Store.get = function() return turns end
		local said: string?
		local saved = Choice.save(api, { agents = agents } :: any, agents[1], leaving == true, function(text) said = text end, function() end)
		Store.get = get
		local row = C.read_report(held[C.report_key("s2")])
		check("a choice is saved only when it says so", saved == (row ~= nil))
		return saved, said
	end
	local child = spawned(agent(2, "idle", T0, "child"), 1, "user")
	local parent = agent(1, "idle", T0, "parent")
	local function sessions(names) return { panes = { ["9"] = { at = T0, omp_session = names } } } end
	check("a child joins its open parent", (join({ child, parent }, nil)))
	local elsewhere = join({ child }, sessions("s1"))
	check("also one that only another window shows", elsewhere)
	local saved, said = join({ child }, sessions("s7"))
	check("with its parent closed it does not join, and Simul says why", not saved and said == "Its parent is closed: there is no crew to join", tostring(said))
	parent.state = "parked"
	check("a parked parent runs on: it joins", (join({ child, parent }, sessions("s7"))))
	parent.state = "exited"
	check("an exited one is closed", not (join({ child, parent }, sessions("s7"))))
	check("with no facts to tell, it joins", (join({ child }, nil)))
	child.reports_to = "parent"
	check("a child of a closed parent can still leave", (join({ child }, sessions("s7"), true)))
end

-- A message is between two sessions, not two panes.
do
	local function hand(to, id) return { to = to, at = 20, id = id, expects_reply = true } end
	local function took(a, from, id)
		a.prompt_env = { id = id, from_pane = from, from_title = "x", expects_reply = true }
		return a
	end
	local function ledger_of(agents) return (step(agents, nil, 30)) end
	local function fresh(pane, session) local a = agent(pane, "idle", nil, "NEW"); a.omp_session = session; return a end
	-- The receiver took the request and stopped; then its pane began `/new`.
	local saved = ledger_of({ agent(1, "working", 10, "A", { hand(2, "r") }), took(agent(2, "working", 21, "B"), 1, "r") })
	check("the ledger names both sessions", L.read(saved)[1].from_session == "s1" and L.read(saved)[1].to_session == "s2")
	local function after(a, b, now)
		local next_saved, placed = step({ a, b }, saved, now or 700)
		return placed, L.read(next_saved)
	end
	local a = agent(1, "idle", 10, "A", { hand(2, "r") }, "done")
	local placed, edges = after(a, fresh(2, "new"))
	check("the receiver's new session owes no reply", placed[2].kind == nil and placed[2].lane == "idle" and #edges == 0)
	-- `/clear` keeps the session and empties it.
	local emptied = fresh(2, "s2"); emptied.cleared = true
	placed, edges = after(agent(1, "idle", 10, "A", { hand(2, "r") }, "done"), emptied)
	check("a cleared receiver owes no reply", placed[2].kind == nil and placed[2].lane == "idle" and #edges == 0)
	-- The sender's pane began `/new`: that session waits for nobody.
	for _, state in { "working", "idle" } do
		placed, edges = after(fresh(1, "new"), took(agent(2, state, 21, "B"), 1, "r"))
		check("the sender's new session waits for nobody while the receiver is " .. state, placed[1].lane == "idle" and placed[1].kind == nil and #edges == 0)
	end
	-- Sessions that are the same conversation, or not yet known, keep the edge.
	for label, session in { rewound = { "fork", { "s2" } }, unknown = {}, same = { "s2" } } do
		local b = took(agent(2, "idle", 21, "B", nil, "done"), 1, "r")
		b.omp_session, b.forked_from = session[1], session[2]
		placed, edges = after(agent(1, "idle", 10, "A", { hand(2, "r") }, "done"), b)
		check("a receiver with a " .. label .. " session still owes the reply", placed[2].kind == "unanswered" and #edges == 1)
	end
	-- The receiver began `/new` before it took the message, which stays in the
	-- old session's inbox: it is not taken, whatever the new session does.
	local waiting = ledger_of({ agent(1, "working", 10, "A", { hand(2, "q") }), agent(2, "working", 11, "B") })
	for _, state in { "working", "idle" } do
		local b = fresh(2, "new"); b.state = state
		local next_saved, now_placed = step({ agent(1, "idle", 10, "A", { hand(2, "q") }, "done"), b }, waiting, 200)
		check("a message left in the old inbox is not taken, the new session " .. state, now_placed[1].kind == "not_taken"
			and now_placed[2].kind == nil and #L.read(next_saved) == 1)
		-- Back in that session, its turn takes the message.
		local back = took(agent(2, "working", 210, "B"), 1, "q")
		local _, resumed = step({ agent(1, "idle", 10, "A", { hand(2, "q") }, "done"), back }, next_saved, 220)
		check("the resumed receiver takes it", resumed[1].lane == "working" and resumed[1].under == 2)
	end
	-- A ledger saved without sessions takes the present ones, once.
	local old = { schema = 1, turns = {}, panes = { ["1"] = { { from = 1, to = 2, at = 20, id = "o", awaits = true, expects_reply = true, to_turn = 21 } } } }
	local b = took(agent(2, "idle", 21, "B", nil, "done"), 1, "o")
	local adopted = step({ agent(1, "idle", 10, "A", {}, "done"), b }, old, 100)
	check("an old edge takes the sessions that run", L.read(adopted)[1].from_session == "s1" and L.read(adopted)[1].to_session == "s2")
	local later = step({ agent(1, "idle", 10, "A", {}, "done"), fresh(2, "new") }, adopted, 101)
	check("and then ends with them", #L.read(later) == 0)
end

-- The host reads `/clear` from the feed: the session stays, its turn is gone.
-- A second poll with the same sessions writes nothing.
do
	local ledger
	local writes = 0
	local lease_kv = {}
	local api = { kv = {
		get = function(key) return if key == C.LINKS_KEY then ledger else lease_kv[key] end,
		set = function(key, value)
			if key == C.LINKS_KEY then ledger, writes = value, writes + 1 else lease_kv[key] = value end
		end,
	} }
	local primary = Primary.new(api, "a")
	primary.tick(20); primary.tick(24)
	local lead = { at = 30, turn_started = 20, omp_session = "s1", handoffs = { { to = 2, at = 25, id = "r", expects_reply = true } } }
	local worker = { at = 30, turn_started = 26, omp_session = "s2", prompt_env = envelope("r", 1, true) }
	local states = { ["1"] = { state = "working", at = 20 }, ["2"] = { state = "working", at = 26 } }
	L.publish(api, { [1] = lead, [2] = worker }, states, { [1] = true, [2] = true }, 30)
	L.publish(api, { [1] = lead, [2] = worker }, states, { [1] = true, [2] = true }, 32)
	check("an edge that holds writes once", writes == 1 and exact(ledger, "r") ~= nil)
	states["2"] = { state = "idle", at = 33 }
	L.publish(api, { [1] = lead, [2] = { at = 34, omp_session = "s2", cleared = "", feed = { state = "idle" } } }, states, { [1] = true, [2] = true }, 34)
	check("a receiver that cleared drops the edge it took", exact(ledger, "r") == nil)
end

-- The host's reads through Feed.facts, where a session the host holds can be
-- old or guessed, and a receipt comes before the turn.
do
	local Feed = require("../lib/feed")
	local env = { id = "r", from_pane = 1, from_title = "A", expects_reply = true }
	local function feed(sid, state, started, hands, start_env, last, forked)
		return { schema = 1, writer = "tern-radar-feed", session_id = sid, updated_at = 0, state = state, jobs = {}, tools = {}, forked_from = forked,
			turn = { items = {}, steers = {}, hands = hands or {}, started_at = started, start_env = start_env, last = last }, run = {}, step = {} }
	end
	local function host()
		local kv = {}
		local api = { kv = { get = function(k) return kv[k] end, set = function(k, v) kv[k] = v end } }
		local primary = Primary.new(api, "a")
		primary.tick(12); primary.tick(16)
		local held = {}
		return function(now, a, b, via)
			held[1] = Feed.facts(a, now, held[1])
			held[2] = Feed.facts(b, now, held[2])
			primary.tick(now)
			L.publish(api, { [1] = held[1], [2] = if via then Feed.kept(held[2], "/s/x_" .. b.session_id .. ".jsonl", via) else held[2] },
				{ ["1"] = { state = a.state, at = 10 }, ["2"] = { state = b.state, at = 20 } }, { [1] = true, [2] = true }, now)
			return exact(kv[C.LINKS_KEY], "r"), kv
		end
	end
	local hands = { { to = 2, at = 20, id = "r", expects_reply = true, delivered = true } }
	local function lead(state) return feed("a", state or "working", 10, hands, nil, if state == "idle" then { id = "x", at = 24, stop = "stop", text = "wait" } else nil) end
	-- A spawn: the child took its prompt's file and has no turn yet.
	local pub = host()
	check("a spawned child with no turn yet keeps the lead's edge", pub(21, lead(), feed("c", "idle")) ~= nil)
	local edge = pub(23, lead("idle"), feed("c", "working", 22, nil, env))
	check("and its turn takes it", edge ~= nil and edge.to_session == "c" and edge.to_turn == 22)
	-- `/new` in the receiver a moment before the send: the host still holds the old session.
	pub = host()
	pub(21, lead(), feed("old", "idle", 5))
	edge = pub(25, lead("idle"), feed("new", "working", 21, nil, env))
	check("the session that takes the message has the edge", edge ~= nil and edge.to_session == "new" and edge.to_turn == 21)
	-- A pane first linked by its folder to a closed session, then exactly.
	pub = host()
	edge = pub(21, lead(), feed("closed", "idle", 5), "cwd")
	check("a guessed session is not stored", edge ~= nil and edge.to_session == nil)
	edge = pub(25, lead("idle"), feed("child", "idle"), "exact")
	check("the exact one is", edge ~= nil and edge.to_session == "child")
	-- A rewind to before the request, or `/clear` in a forked session: the
	-- request is gone from that conversation, whatever it names as its parent.
	pub = host()
	pub(21, lead(), feed("c", "working", 18, nil, env))
	check("a receiver rewound to before the request owes nothing", pub(30, lead("idle"), feed("c2", "idle", nil, nil, nil, nil, { "c" })) == nil)
	pub = host()
	pub(21, lead(), feed("c", "working", 18, nil, env, nil, { "p" }))
	check("`/clear` in a forked session ends the edge", pub(30, lead("idle"), feed("c", "idle", nil, nil, nil, nil, { "p" })) == nil)
	-- The host skips the empty feed. The next request was already queued
	-- when `/clear` ended the previous obligation. The sender still lists both.
	pub = host()
	local requests = {
		{ to = 2, at = 20, id = "r", expects_reply = true },
		{ to = 2, at = 23, id = "next", expects_reply = true },
	}
	local sender = feed("a", "working", 10, requests)
	pub(24, sender, feed("c", "working", 21, nil, env))
	local next_turn = feed("c", "working", 25, nil, envelope("next", 1, true))
	local held = pub(26, sender, next_turn)
	check("a later agent turn without reset evidence keeps the old obligation", held ~= nil and held.to_turn == 21)
	next_turn.reset_at = 25
	local old, kv = pub(27, sender, next_turn)
	local next_edge = exact(kv[C.LINKS_KEY], "next")
	check("a skipped empty feed retires only work taken before the reset",
		old == nil and next_edge ~= nil and next_edge.to_turn == 25)
	old, kv = pub(28, sender, next_turn)
	check("the sender's unchanged hands cannot reopen the old request or close the new one",
		old == nil and exact(kv[C.LINKS_KEY], "next") ~= nil)
	pub = host()
	pub(24, sender, feed("c", "working", 21, nil, env))
	old, kv = pub(26, sender, next_turn)
	next_edge = exact(kv[C.LINKS_KEY], "next")
	check("the first poll after a clear can also be the first to see the new request taken",
		old == nil and next_edge ~= nil and next_edge.to_turn == 25)
	pub = host()
	pub(24, sender, feed("c", "working", 21, nil, env))
	check("a folder match alone cannot clear the worker's obligation", pub(26, sender, next_turn, "cwd") ~= nil)
	local new_sender = feed("a", "working", 27, { { to = 2, at = 28, id = "fresh", expects_reply = true } }, envelope("go", 3, false))
	new_sender.reset_at = 27
	local continued = feed("c", "working", 25, nil, envelope("next", 1, true))
	old, kv = pub(29, new_sender, continued)
	check("a sender's reset ends its own old requests but not a later one",
		old == nil and exact(kv[C.LINKS_KEY], "next") == nil and exact(kv[C.LINKS_KEY], "fresh") ~= nil)
	-- A delivered message that no turn read holds: the receiver went on.
	pub = host()
	pub(21, lead(), feed("c", "idle", 5))
	check("a delivered message ends once the receiver began a later turn", pub(30, lead("idle"), feed("c", "idle", 25, nil, nil, { id = "y", at = 28, stop = "stop", text = "ok" })) == nil)
	pub = host()
	pub(21, lead(), feed("c", "idle", 5))
	check("and not while the receiver works", pub(30, lead("idle"), feed("c", "working", 25)) ~= nil)
	-- The stored session follows one that continues it, so a later read that
	-- lacks the ancestry keeps the edge.
	pub = host()
	pub(21, lead(), feed("c", "working", 18, nil, env))
	edge = pub(23, lead(), feed("c2", "working", 18, nil, env, nil, { "c" }))
	check("the stored session moves to the one that continues it", edge ~= nil and edge.to_session == "c2")
	check("also one read without its ancestry", pub(25, lead("idle"), feed("c2", "working", 18, nil, env)) ~= nil)
end

-- Your leave or join follows a session that continues another one, when you
-- made it before that session began. An omp session id (UUIDv7) says when.
do
	local function began(s, tag) return string.format("%08x-%04x-7000-8000-%012x", s * 1000 // 65536, s * 1000 % 65536, tag or 0) end
	local old, mid, new, other, gone = began(1), began(20), began(40), began(2, 1), began(10, 2)
	local kv = {}
	local api = { kv = { get = function(k) return kv[k] end, set = function(k, v) kv[k] = v end } }
	local function choice(to, at, cancelled) return { reports_to = to, at = at, cancelled = cancelled } end
	local function read(session, forked) local c = C.choice(api.kv.get, session, forked); return c and c.reports_to end
	kv[C.report_key(old)] = choice("user", 9)
	check("a continued session takes the choice", read(new, { old }) == "user")
	check("from further up too", read(new, { mid, gone, old }) == "user")
	kv[C.report_key(mid)] = choice("parent", 30)
	check("the nearest choice counts", read(new, { mid, old }) == "parent")
	kv[C.report_key(new)] = choice("user", 45)
	check("its own choice counts first", read(new, { mid, old }) == "user")
	check("a session that continues none has only its own", read(other, nil) == nil)
	-- A choice you make on a session after another continued it is not that one's.
	kv = { [C.report_key(old)] = choice("user", 30) }
	check("a later leave on the original does not move its fork", read(mid, { old }) == nil)
	check("nor what continues the fork", read(new, { mid, old }) == nil)
	check("the original has it", read(old, nil) == "user")
	kv = { [C.report_key(old)] = choice("user", 21) }
	check("a tap in the second the fork began is before it", read(mid, { old }) == "user")
	check("an id that says no time takes none", read("fork", { old }) == nil)
	-- Links.publish reads the same rule: a worker you let leave stays out after a fork.
	local ledger
	local lease = { [C.report_key(old)] = choice("user", 9) }
	local host = { kv = { get = function(k) return if k == C.LINKS_KEY then ledger else lease[k] end,
		set = function(k, v) if k == C.LINKS_KEY then ledger = v else lease[k] = v end end } }
	local primary = Primary.new(host, "a")
	primary.tick(20); primary.tick(24)
	local lead = { at = 30, turn = "l", turn_at = 29, turn_started = 20, omp_session = "lead" }
	local worker = { at = 30, turn = "w", turn_at = 28, turn_started = 21, omp_session = mid, forked_from = { old },
		lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "sp", at = 1 } }
	L.publish(host, { [1] = lead, [2] = worker }, { ["1"] = { state = "idle", at = 29 }, ["2"] = { state = "idle", at = 28 } }, { [1] = true, [2] = true }, 30)
	check("the host does not release a forked worker that left", ledger.released == nil)
end

T.done()
