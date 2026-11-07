-- The six placement rules, retained fan-out, and the round-three crew stages.
local L = require("../lib/links")
local C = require("../lib/contracts")
local Model = require("../lib/model")
local WModel = require("../lib/wmodel")
local Reasons = require("../lib/reasons")
local radar = require("../radar")
local checks = 0
local function check(name, ok)
	assert(ok, name)
	checks += 1
	print("ok   " .. name)
end
local function agent(pane, state, started, name, hands, reason)
	return { pane = pane, state = state, turn_started = started, since = started,
		title = name .. ": task", project = "release", cwd = "/release", hands = hands or {},
		lane = if state == "working" then "working" elseif state == "waiting_input" or reason then "needs" else "idle",
		reason = if reason then { kind = reason, source = "rules" } else nil,
		seen = false, dismissed = false, alert = false }
end
local function step(agents, ledger, now)
	local turns = L.prepare(agents, ledger)
	local edges = L.reconcile(agents, L.read(ledger), now)
	local placed = L.place_all(agents, now, edges)
	local saved = { schema = 1, panes = {}, turns = turns }
	local list = { schema = C.SCHEMA, window = "main", gen = "test", rev = 1, at = now, agents = {},
		facts = { counts = { needs = 0, working = 0, idle = 0, fleet = 0 }, context_warm = 0, context_hot = 0,
			outdated = 0, restartable = 0, parked = 0, exited = 0, projects = 1, others = {} } }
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
				rank = radar.queue_rank(if a.cache then a.cache.tone else "unknown"),
				deadline = if a.cache then a.cache.deadline or math.huge else math.huge,
				weight = radar.reason_weight(if a.reason then a.reason.kind else nil, a.state),
				since = a.since, pane = a.pane,
			} })
		end
	end
	table.sort(queued, function(a, b) return radar.queue_before(a.key, b.key) end)
	for i, row in queued do row.agent.queue = i end
	L.project(list, edges)
	return saved, placed, list
end

-- Handoff alone is not an await. No prefix is required for a taken message.
do
	local agents = { agent(1, "idle", 10, "ROOT", { { to = 2, at = 20 } }, "done"), agent(2, "working", 21, "WORKER") }
	local saved, placed, list = step(agents, nil, 30)
	check("one-way sender stays in needs", placed[1].lane == "needs")
	check("untagged receiving prompt joins the crew", #list.crews == 1 and agents[2].prompt_sender == 1)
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
	check("pending classification keeps the handoff", #L.read(step(agents, saved, 39)) == 1)
	agents[1].reason = { kind = "done", source = "rules" }
	local ended, released = step(agents, saved, 40)
	check("ended one-way handoff closes", #L.read(ended) == 0 and released[2].lane == "needs")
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
	check("closed handoff does not resurrect on next poll " .. target, #L.read(again) == 0)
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
		agent(2, "working", 21, "W1"), agent(3, "working", 21, "W2"), agent(4, "working", 21, "W3"),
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
	agents[4].cache = { tone = "expiring", deadline = 240, ttl = 3600, seen = false }
	saved, placed, list = step(agents, saved, 46)
	check("W3 asks raises the one crew card", list.crews[1].lane == "needs" and list.crews[1].needs[1] == 4)
	agents[3].state, agents[3].lane = "idle", "needs"
	agents[3].cache = { tone = "warm", deadline = 720, ttl = 3600, seen = false }
	saved, placed, list = step(agents, saved, 47)
	check("W2 silent stays visible beside W3", placed[3].kind == "unanswered" and #list.crews[1].needs == 2)
	check("needs members sort by earliest deadline", list.crews[1].needs[1] == 4 and list.crews[1].needs[2] == 3)
	check("root proxy uses the most urgent cache and reason", list.agents[1].cache.deadline == 240 and list.agents[1].reason.kind == "dialog")
	check("root keeps its original member fields", list.agents[1].own_lane == "working" and list.agents[1].own_cache == nil)
	check("lane counts count agents rather than cards", list.facts.counts.needs == 2 and list.facts.counts.working == 2 and #Model.lane(list, "needs") == 1 and #Model.lane(list, "working") == 0)
	check("working count names members inside another lane", list.facts.in_crews.working == 2)
	local read = Model.read(list)
	check("list parser preserves crews and lane-count facts", read and #read.crews[1].members == 4 and read.facts.counts.needs == 2 and read.facts.in_crews.working == 2)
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
	check("processed replies dissolve the crew", #list.crews == 0 and #L.read(saved) == 0)
	check("resolution leaves only the root report", placed[1].lane == "needs" and placed[2].lane == "idle" and placed[3].lane == "idle" and placed[4].lane == "idle")
end

-- One-way pipelines close processed upstream work; idle rings cannot hide.
do
	local agents = { agent(1, "idle", 10, "SCOUT", { { to = 2, at = 20 } }, "done"),
		agent(2, "idle", 21, "WRITER", { { to = 3, at = 30 } }, "done"), agent(3, "working", 31, "EDITOR") }
	local saved, placed, list = step(agents, nil, 40)
	check("pipeline closes upstream handoff", #L.read(saved) == 1 and list.crews[1].root == 2 and #list.crews[1].members == 2)
	check("pipeline does not invent waits", placed[1].lane == "needs" and placed[2].lane == "needs")
	local ring = { agent(1, "idle", 10, "ONE", { { to = 2, at = 20 } }, "awaits"),
		agent(2, "idle", 10, "TWO", { { to = 3, at = 20 } }, "awaits"), agent(3, "idle", 10, "THREE", { { to = 1, at = 20 } }, "awaits") }
	local _, stalled, grouped = step(ring, nil, 100)
	check("three idle senders all surface not-taken failures", stalled[1].lane == "needs" and stalled[2].lane == "needs" and stalled[3].lane == "needs" and grouped.crews[1].lane == "needs")
	check("edges older than 24 hours expire", #L.read(step(ring, nil, 90000)) == 0)
end

do
	local ledger, writes = nil, 0
	local api = { kv = {
		get = function(key) assert(key == C.LINKS_KEY); return ledger end,
		set = function(key, value) assert(key == C.LINKS_KEY); ledger = value; writes += 1 end,
	} }
	local facts = {
		[1] = { at = 30, turn = "end", turn_at = 29, turn_started = 10, handoffs = { { to = 2, at = 20 } }, reason = { kind = "awaits", source = "rules" } },
		[2] = { at = 30, turn_started = 21 },
	}
	local states = { ["1"] = { state = "idle", at = 29 }, ["2"] = { state = "working", at = 21 } }
	L.publish(api, facts, states, { true, true }, 30)
	check("host stores a live edge and prompt provenance", #L.read(ledger) == 1 and ledger.turns["2"].from == 1)
	L.publish(api, facts, states, { true, true }, 31)
	check("unchanged host ledger does not write again", writes == 1)
	L.publish(api, {}, states, { true, true }, 32)
	check("reload without facts retains live edges", #L.read(ledger) == 1)
	L.publish(api, {}, states, { true }, 33)
	check("pane closure prunes even while facts are missing", #L.read(ledger) == 0)
	check("reload retains the remaining prompt cutoff", ledger.turns["1"].cut == 10 and ledger.turns["2"] == nil)
end

check("phrase rules recognize an explicit awaited handoff", Reasons.rules("I handed the key check to VAULT and wait for its answer.", {}).kind == "awaits")
check("handoff words alone never imply await", Reasons.rules("I handed the key check to VAULT.", {}).kind == "done")
check("phrase rules reject an explicit refusal to wait", Reasons.rules("I handed the check to VAULT but do not wait for its answer.", {}).kind == "done")
local parsed = Reasons.parse({ answers = { kind = { choice = "awaits", confidence = 0.9 }, waits_for = { choice = "s1", confidence = 0.9 } } }, { "I await its answer." })
check("judge accepts awaits and its exact sentence", parsed and parsed.kind == "awaits" and parsed.need == "I await its answer.")
print("ok   links: " .. checks .. " checks")
