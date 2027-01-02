--!strict
-- Run with: luau tests/wmodel.test.luau
local C = require("../lib/contracts")
local WModel = require("../lib/wmodel")
local simul = require("../lib/simul")

local T = require("./helpers/check")
local check = T.check

local NOW = 200000

local function mk(pane: number, state: string, since: number, extra: { [string]: any }?): simul.Agent
	local a: simul.Agent = {
		pane = pane, state = state, name = "Agent " .. pane, project = "", cwd = "/work/p" .. pane, since = since,
		focused = false, alert = false,
	}
	for key, value in extra or {} do
		(a :: any)[key] = value
	end
	return a
end

-- A finished turn: idle, and working before.
local function finished(pane: number, since: number, extra: { [string]: any }?): simul.Agent
	local fields: { [string]: any } = { from = "working" }
	for key, value in extra or {} do
		fields[key] = value
	end
	return mk(pane, "idle", since, fields)
end

local function tf(extra: { [string]: any }?): C.TurnFacts
	local out: C.TurnFacts = { at = NOW }
	for key, value in extra or {} do
		(out :: any)[key] = value
	end
	return out
end

-- One poll: placement, reason kinds, queue, then list.
local function build(agents: { simul.Agent }, facts: { [number]: C.TurnFacts }?, extra: { [string]: any }?, at: number?): C.List
	local now = at or NOW
	for _, a in agents do
		local f = if facts then facts[a.pane] else nil
		if f then
			a.hands, a.turn_started, a.prompt_from = f.handoffs or a.hands, f.turn_started or a.turn_started, f.prompt_from or a.prompt_from
			a.start_irc = f.start_irc
			a.intent_kind = if f.reason then f.reason.kind else a.intent_kind
		end
	end
	simul.place(agents, now)
	local panes: { [string]: C.TurnFacts } = {}
	for pane, f in facts or {} do
		panes[tostring(pane)] = f
	end
	local turns: C.Turns? = if facts ~= nil then { schema = C.SCHEMA, at = now, panes = panes } else nil
	WModel.mark_reasons(agents, turns, if extra ~= nil then extra.dialogs else nil)
	local input: WModel.Input = {
		window = "main",
		gen = "g1",
		now = now,
		agents = agents,
		queue = simul.attention(agents, now),
		turns = turns,
		latest = nil,
		others = {},
	}
	for key, value in extra or {} do
		(input :: any)[key] = value
	end
	return WModel.build(input) :: C.List
end

local function find(list: C.List, pane: number): C.Agent
	for _, a in list.agents do
		if a.pane == pane then
			return a
		end
	end
	error("no agent " .. pane)
end

-- The main checkout gains the worktree's subfolder while the agent is idle.
do
	local function card(home: string)
		return build({ mk(1, "idle", NOW, { project = "app", cwd = "/wt/topic/src", home = home }) })
	end
	local first, later = card("/work/app"), card("/work/app/src")
	check("a newly resolved main folder reaches the roster without any other change",
		WModel.key(first) ~= WModel.key(later) and find(later, 1).home == "/work/app/src")
end

-- A tab in another project's Tern session: the roster's menu offers its move.
do
	local function tab(name: string?, extra: { [string]: any }?): C.List
		return build({ mk(1, "idle", NOW, extra) }, nil, { other_session = function() return name end })
	end
	local read = require("../lib/model").read(tab("atlas"))
	check("the roster knows the session that holds the tab", read ~= nil and find(read, 1).other_session == "atlas")
	check("a moved tab changes the list", WModel.key(tab("atlas")) ~= WModel.key(tab(nil)))
	check("another host's tab has none", find(tab("atlas", { remote = { state = "ok", host = "box" } }), 1).other_session == nil)
end

-- A ghost can be missing for several turns in a row. A changed answer
-- must reach the roster even when the card otherwise looks the same.
do
	local function offer(turn: string?, started: number, blocked: boolean?, session: string?): C.List
		local a = finished(1, NOW, { omp_session = "s", omp_session_file = "/s/1_" .. (session or "s") .. ".jsonl",
			prediction = "Go ahead", guess_blocked = blocked })
		return build({ a }, { tf({ omp_session = "s", turn = turn, turn_at = NOW, turn_started = started }) })
	end
	local list = offer("a", NOW - 2, true)
	local read = require("../lib/model").read(list)
	local row = if read then find(read, 1) else nil
	check("the roster knows the answer and the pane's own text blocks a saved hint", row ~= nil and row.guess_turn == "a" and row.guess_blocked == true)
	check("a new answer or an empty composer changes the list", WModel.key(list) ~= WModel.key(offer("b", NOW - 2, true))
		and WModel.key(list) ~= WModel.key(offer("a", NOW - 2)))
	for _, invalid in { offer("a", NOW + 1), offer("a", NOW - 2, nil, "different") } do
		local held = find(invalid, 1)
		check("an old answer cannot supply a guess after a prompt or session change", held.prediction == nil and held.guess_turn == "")
	end
end

do
	local function after_work(read_at: number, program: string?, feed: any?): C.Agent
		local a = finished(1, NOW, { omp_session = "s", program = program, from_at = NOW - 2 })
		return find(build({ a }, { tf({ at = read_at, turn = "old", turn_at = NOW - 100, omp_session = "s", feed = feed }) }, nil, NOW + 3), 1)
	end
	check("an earlier read cannot restore the last turn's hints after work", after_work(NOW - 1).guess_turn == nil)
	check("publishing an earlier idle feed again is not confirmation", after_work(NOW + 2, "omp", { state = "idle", updated_at = NOW - 1 }).guess_turn == nil)
	check("a new idle read can confirm the same answer after compaction", after_work(NOW + 2, "omp", { state = "idle", updated_at = NOW + 2 }).guess_turn == "old")
	check("another program in the pane ends omp's hints", after_work(NOW + 2, "codex").guess_turn == "")
	for _, skew in { -20, 20 } do
		local function hint(updated: number): string?
			local a = finished(1, NOW, { omp_session = "s", from_at = NOW - 2, remote = { host = "server", state = "ready" } })
			local facts = tf({ turn = "old", turn_at = NOW - 100, omp_session = "s", remote = { skew = skew },
				feed = { state = "idle", updated_at = updated, remote = true } })
			return find(build({ a }, { facts }, nil, NOW + 3), 1).guess_turn
		end
		check("a remote feed confirms the hint only after the finish (" .. skew .. ")", hint(NOW) == nil and hint(NOW + 1) == "old")
	end
	local before = { ["1"] = { state = "idle", at = NOW - 100, seen = NOW - 1 } }
	local reloaded = simul.since(simul.finish(before, 1, "done", NOW))["1"]
	local missed = mk(1, "idle", reloaded.at, { omp_session = "s", guess_after = reloaded.guess_after })
	local stale = find(build({ missed }, { tf({ turn = "old", turn_at = NOW - 100, omp_session = "s" }) }), 1)
	check("a finish between two idle polls suspends the old answer", stale.guess_turn == nil and stale.prediction == nil)
	local fresh = find(build({ missed }, { tf({ at = NOW + 2, turn = "new", turn_at = NOW, omp_session = "s" }) }), 1)
	check("the host's next read confirms the new answer", fresh.guess_turn == "new")
	missed.prediction = "New guess"
	local early = find(build({ missed }, { tf({ turn = "new", turn_at = NOW, omp_session = "s", feed = { state = "idle", updated_at = NOW } }) }), 1)
	check("a fresh ghost works before the host confirms the turn", early.prediction == "New guess" and early.guess_turn == nil)
	missed.guesses = { "New guess", "Old alternative" }
	local overlap = find(build({ missed }, { tf({ turn = "old", turn_at = NOW - 0.1, omp_session = "s" }) }), 1)
	check("an identical first guess never brings along stale alternatives", overlap.prediction == "New guess" and overlap.guesses == nil and overlap.guess_turn == nil)
	local ended = finished(1, NOW, { omp_session = "s", from_at = NOW - 20, guess_after = NOW,
		prediction = "New guess", guesses = { "New guess", "New alternative" } })
	local seen = find(build({ ended }, { tf({ turn = "new", turn_at = NOW - 0.1, omp_session = "s" }) }), 1)
	check("a finish after the host confirmed the observed work keeps alternatives", seen.guess_turn == "new" and seen.guesses ~= nil and seen.guesses[2] == "New alternative")
end

-- An agent on another host: its host and how that host's feed does.
do
	local Model = require("../lib/model")
	local function away(state: string): C.List
		return build({ mk(1, "idle", NOW, { remote = { host = "server", state = state } }), mk(2, "idle", NOW) })
	end
	local list = away("offline")
	local read = Model.read(list)
	local row = if read ~= nil then find(read, 1) else nil
	check("a remote agent's row names its host", row ~= nil and row.remote ~= nil and row.remote.host == "server" and row.remote.state == "offline")
	check("a local one's does not", find(list, 2).remote == nil)
	check("a change of the host's state is a new list", WModel.key(list) ~= WModel.key(away("ready")))
end

-- Two waits can have the same displayed age after a transcript correction.
do
	local function waiting(start: number): C.List
		local shown = simul.state_began(start, nil, "waiting_input", NOW - 100)
		return build({ mk(1, "waiting_input", shown, { wait_since = start }) })
	end
	local list = waiting(NOW - 10)
	local read = assert(require("../lib/model").read(list))
	local row = find(read, 1)
	check("a corrected waiting age keeps the tracked wait on the roster", row.since == NOW - 100 and row.wait_since == NOW - 10)
	check("a new wait with the same displayed age publishes a new list", WModel.key(list) ~= WModel.key(waiting(NOW - 5)))
end

-- What a restart stops: from the feed to the row the roster reads.
do
	local list = build({ mk(1, "idle", 100, { omp_session = "old", omp_session_file = "/s/1_new.jsonl" }), mk(2, "idle", 100) })
	check("a row carries the session Tern's file names, else none", find(list, 1).exact_session == "new" and find(list, 2).exact_session == nil)
end

do
	local Feed = require("../lib/feed")
	local Model = require("../lib/model")
	local function stops(jobs: { any }?, subs: { any }?, at: number?): string?
		return Feed.stops({ updated_at = at or NOW, jobs = jobs, subagents = subs or {} }, NOW)
	end
	local bash = { id = "bg_1", kind = "bash", label = "make test", status = "running" }
	local task = { id = "bg_2", agent = "Review", kind = "task", label = "Review", status = "running" }
	local over = { id = "bg_3", kind = "bash", label = "old", status = "completed" }
	check("stops: one running job is named, an ended one is not", stops({ over, bash }) == "Its background job stops: make test" and stops({ over }) == nil)
	check("stops: a subagent and its task job count once", stops({ task }, { { state = "running", name = "Review" } }) == "Its subagent stops: Review")
	check("stops: several are counted and named", stops({ bash, { id = "bg_4", kind = "bash", label = "dev server", status = "running" } }, { { state = "starting", name = "Scout" }, { state = "done", name = "Old" } })
		== "Its 2 background jobs and 1 subagent stop: make test, dev server, Scout")
	check("stops: a task job without a subagent row still counts", stops({ task }) == "Its subagent stops: Review"
		and stops({ task }, { { state = "running", name = "Other" } }) == "Its 2 subagents stop: Other, Review")
	local many = {}
	for _ = 1, C.LIMIT.jobs do table.insert(many, bash) end
	check("stops: a list at the writer's cap may hold more", string.find(stops(many) :: string, "Its 12 background jobs stop: .*, and maybe more$") ~= nil)
	check("stops: another pane's omp on the same session says nothing here", Feed.stops({ updated_at = NOW, pane = 7, jobs = { bash } }, NOW, 5) == nil
		and Feed.stops({ updated_at = NOW, pane = 5, jobs = { bash } }, NOW, 5) ~= nil)
	check("stops: a stale feed or one without jobs says nothing", stops({ bash }, nil, NOW - 600) == nil and stops(nil) == nil)
	local launch = { pid = 1, file = "/s.jsonl", cwd = "/work", args = {}, version = "1.0.0" }
	local function row(state: string, words: string?): C.List
		return build({ mk(1, state, NOW - 100, { launch = launch, latest = "1.0.1", stops = words }) })
	end
	local read = Model.read(row("idle", "Its subagent stops"))
	check("stops: an idle agent's row carries it", (find(read :: C.List, 1).omp :: C.Omp).stops == "Its subagent stops")
	check("stops: a working agent's row does not", (find(row("working", "Its subagent stops"), 1).omp :: C.Omp).stops == nil)
	check("stops: a change updates the roster", WModel.key(row("idle", "a")) ~= WModel.key(row("idle", nil)))
	local a = mk(1, "idle", NOW, { launch = launch, latest = "1.0.1", stops = "x" })
	local b = mk(2, "idle", NOW, { launch = launch, latest = "1.0.1" })
	local outdated, ready, held = simul.restart_plan({ a, b })
	check("stops: the palette's restart leaves that agent out", #outdated == 2 and #ready == 1 and ready[1] == b and #held == 1 and held[1] == a)
end

do
	local Model = require("../lib/model")
	local function policy(reason: string): C.List
		return build({ mk(3, "working", NOW - 20) }, { [3] = tf({ feed = {
			updated_at = NOW, sphere_policy = { state = "unavailable", reason = reason },
		} }) })
	end
	local list = policy("invalid_file")
	local read = Model.read(list)
	local agent = find(read :: C.List, 3)
	check("the roster keeps the feed's policy without moving the agent to Needs you", agent.sphere_policy ~= nil
		and agent.sphere_policy.state == "unavailable" and agent.sphere_policy.reason == "invalid_file"
		and agent.lane == "working" and list.facts.counts.needs == 0)
	check("a new policy reason updates the roster even if the lane is unchanged", WModel.key(list) ~= WModel.key(policy("wrong_version")))
end

-- A dismissal's time reaches the roster (0.378.3), which returns a card
-- marked done only when it was dismissed before its wake time.
do
	local Model = require("../lib/model")
	local list = build({ finished(4, NOW - 100, { dismissed = true, dismissed_at = NOW - 30, dismissed_alert = "10" }) })
	local read = find(Model.read(list) :: C.List, 4)
	check("the roster reads when a card was dismissed and at which alert setting", read.dismissed and read.dismissed_at == NOW - 30
		and read.dismissed_alert == "10")
end

-- A waiting agent whose tab is closed keeps its state and lane: only its
-- parked flag says so, and the roster draws it.
do
	local function waiting(parked: boolean?): C.List
		return build({ mk(2, "waiting_input", NOW - 100, { parked = parked }) })
	end
	check("parking a waiting agent updates the roster", WModel.key(waiting(nil)) ~= WModel.key(waiting(true)))
end

-- A build that waits at its safe points (`pause`, once after each agent in
-- each pass) gives the same list as one in one go, also when another build
-- runs while it waits.
do
	local function agents(): { simul.Agent }
		return { mk(1, "working", NOW - 20), finished(2, NOW - 100), mk(3, "idle", NOW - 50) }
	end
	local whole = WModel.key(build(agents()))
	local pauses = 0
	local thread = coroutine.create(function(): C.List
		return build(agents(), nil, { pause = function(): boolean
			pauses += 1
			coroutine.yield()
			return false
		end })
	end)
	local _, first = coroutine.resume(thread)
	build({ mk(9, "working", NOW - 5) })
	local done, list = false, first
	while coroutine.status(thread) == "suspended" do
		_, list = coroutine.resume(thread)
		done = coroutine.status(thread) == "dead"
	end
	check("pause: a waiting build gives the list of one in one go", done and WModel.key(list) == whole, tostring(pauses))
	check("pause: one wait after each agent in each pass", pauses == 6, tostring(pauses))
	local stops = 0
	local stopped = WModel.build({ window = "main", gen = "g1", now = NOW, agents = agents(), queue = {}, turns = nil, latest = nil, others = {},
		pause = function(): boolean
			stops += 1
			return true
		end })
	check("pause: true stops the build at that safe point, with no list", stopped == nil and stops == 1)
end

local function length(text: string?): number
	return if text == nil then 0 else (utf8.len(text) or #text)
end

local function reason_of(list: C.List, pane: number): C.Reason
	return find(list, pane).reason :: C.Reason
end

-- Lanes are exclusive: every agent is in one, and the counts add up.
do
	local agents = {
		finished(1, NOW - 100),
		mk(2, "waiting_input", NOW - 100),
		mk(3, "working", NOW - 100),
		mk(4, "idle", NOW - 100),
		finished(5, NOW - 100, { dismissed = true }),
		mk(6, "parked", NOW - 100, { parked = true }),
		mk(8, "unknown", NOW - 100),
		finished(9, NOW - 100, { hands = { { to = 3, at = NOW - 50 } }, turn_started = NOW - 200, intent_kind = "awaits" }),
		mk(10, "waiting_input", NOW - 100, { dismissed = true }),
		mk(11, "waiting_input", NOW - 100, { parked = true }),
	}
	local list = build(agents)
	local want = { [1] = "needs", [2] = "needs", [3] = "working", [4] = "idle", [5] = "idle", [6] = "idle", [8] = "idle", [9] = "working", [10] = "idle", [11] = "needs" }
	local wrong: { string } = {}
	for pane, lane in want do
		local got = find(list, pane).lane
		if got ~= lane then
			table.insert(wrong, string.format("%d: %s, want %s", pane, got, lane))
		end
	end
	check("each agent is in its lane", #wrong == 0, table.concat(wrong, "; "))
	local counts = list.facts.counts
	check("the lane counts add up to the agents", counts.needs + counts.working + counts.idle == #agents and #list.agents == #agents)
	check("the lane counts match the lanes", counts.needs == 3 and counts.working == 2 and counts.idle == 5, string.format("%d %d %d", counts.needs, counts.working, counts.idle))
	check("a parked agent keeps its row mark in idle", find(list, 6).parked == true and find(list, 6).lane == "idle")
	check("an unknown state is idle", find(list, 8).state == "idle")
	check("a member that waits keeps its own state", find(list, 9).state == "idle" and find(list, 9).queue == nil)
	check("the list keeps the roster order", list.agents[1].pane == 1 and list.agents[#list.agents].pane == 11)
	check("a built list has rev 0 and the poll's time", list.rev == 0 and list.at == NOW and list.schema == C.SCHEMA and list.window == "main" and list.gen == "g1")
end

-- omp can switch sessions before Tern updates the parked pane.
do
	local live = "/s/2_live.jsonl"
	local function parked(file: string?, feed: any): C.List
		local pane = mk(21, "parked", NOW - 100, { omp_session_file = file, program = "omp" })
		return build({ pane }, { [21] = tf({ feed = feed }) })
	end
	local old = "/s/1_old.jsonl"
	local feed = { updated_at = NOW, session_file = live }
	local list = parked(old, feed)
	local card = find(list, 21)
	check("a parked card copies the live session but closes the pane Tern reported",
		card.session_file == live and require("../lib/route").identity(card).parked_file == old)
	check("a changed parked path updates the guard even with the same session id",
		WModel.key(list) ~= WModel.key(parked("/other/1_old.jsonl", feed)))
	local unknown = find(parked(nil, feed), 21)
	check("a feed alone permits copying but does not identify the parked pane", unknown.session_file == live and unknown.parked_file == nil)
	local quiet = find(parked(old, nil), 21)
	check("without a feed the parked path still serves both actions", quiet.session_file == old and quiet.parked_file == old)
end

-- Parked panes refuse verbs but keep their activity lane and finished-turn need.
do
	local working = mk(21, "parked", NOW - 100, { parked = true, parked_state = "working" })
	local idle = mk(22, "parked", NOW - 100, { parked = true, parked_state = "idle" })
	local done = mk(23, "parked", NOW - 100, { parked = true, parked_state = "idle", from = "working" })
	local list = build({ working, idle, done })
	check("parked activity follows the inspect state", simul.activity(working) == "working" and simul.activity(idle) == "idle")
	check("parked working, quiet and finished agents keep their activity lanes", find(list, 21).lane == "working" and find(list, 22).lane == "idle" and find(list, 23).lane == "needs")
	check("every parked row keeps its mark", find(list, 21).parked and find(list, 22).parked and find(list, 23).parked)
	local feed = { updated_at = NOW, model = "a/m", context = { tokens = 300000, window = 1000000 },
		idle_compaction = { enabled = true, threshold = 200000, timeout_s = 300, order = { "remote" }, warm = { "remote" },
			plan = { timer = { "remote" }, cold = {}, persistent = false } } }
	local facts = { last = NOW - 200, ttl = 3600, source = "measured" }
	working.program, idle.program = "omp", "omp"
	working.cache, idle.cache = facts, facts
	local parked = build({ working, idle }, { [21] = tf({ feed = feed }), [22] = tf({ feed = feed }) })
	local busy, quiet = find(parked, 21).cache, find(parked, 22).cache
	check("a parked idle agent keeps its compaction mark", quiet ~= nil and quiet.compacts_at == facts.last + 3235 and quiet.compacts_with == "remote")
	check("a parked working agent has no idle compaction mark", busy ~= nil and busy.compacts_at == nil)
end

-- An agent Tern hibernated shows what its session last ran on; an awake one
-- without a fresh feed does not: that can have changed in its pane.
do
	local value = { model = "a/m", model_role = "slow", effort = "high", effort_configured = "auto", context = { tokens = 12000, window = 200000 },
		idle_compaction = { enabled = true, threshold = 1, timeout_s = 60, order = { "remote" }, warm = {}, plan = { timer = {}, cold = {}, persistent = false, server = true } } }
	local facts = { [8] = tf({ last = require("../lib/feed").last(value) }), [9] = tf({ last = require("../lib/feed").last(value) }) }
	local list = build({ mk(8, "idle", NOW - 100, { sleep = "asleep" }), mk(9, "idle", NOW - 100) }, facts)
	local asleep, awake = find(list, 8), find(list, 9)
	check("a hibernated agent keeps its model, role, level and context size", asleep.current_model == "a/m" and asleep.model_role == "slow"
		and asleep.effort_configured == "auto" and asleep.context_tokens == 12000 and asleep.context_window == 200000 and asleep.compact_server == true)
	local began = { pid = 1, file = "/s.jsonl", cwd = "/work", args = {}, argv = {}, version = "1.0.0" }
	local rows = build({ mk(8, "idle", NOW - 100, { launch = began }), mk(9, "idle", NOW - 100, { launch = began }) }, { [8] = facts[8] })
	check("an omp whose feed ended did report to Simul, one with none did not", find(rows, 8).omp.unfed == nil and find(rows, 9).omp.unfed == true)
	local ended = table.clone(facts[8].last)
	ended.pid = 2
	rows = build({ mk(8, "idle", NOW - 100, { launch = began }) }, { [8] = tf({ last = ended }) })
	check("nor did one that took the session over without a feed", find(rows, 8).omp.unfed == true)
	check("a hibernated agent keeps its context meter from what it last ran on", asleep.context == 0.06 and asleep.context_total == "200K")
	check("an awake one without its feed shows none", awake.current_model == nil and awake.effort_configured == nil and awake.context_tokens == nil)
	value.picks, value.pane, value.context.thresholds = true, 8, { warn = 0.02, bad = 0.05 }
	local file = "/s/1_held.jsonl"
	local slept = find(build({ mk(8, "idle", NOW - 100, { sleep = "asleep", omp_session_file = file }) }, { [8] = tf({ last = require("../lib/feed").last(value) }) }), 8)
	check("nor does it lose the pick in one step, or the warning of a full context", slept.picks == true and slept.context_thresholds ~= nil and slept.context_thresholds.bad == 0.05)
	check("its session file is there for the menu's copies only", slept.tern_file == file and slept.session_file == nil)
	value.pane = 9
	check("another pane's omp says nothing of this one's picks", find(build({ mk(8, "idle", NOW - 100, { sleep = "asleep" }) }, { [8] = tf({ last = require("../lib/feed").last(value) }) }), 8).picks == nil)
	local away = find(build({ mk(8, "idle", NOW - 100, { remote = { state = "up", host = "box" }, omp_session_file = file }) }), 8)
	check("a file on another host is not", away.tern_file == nil)
end

-- An agent that will not compact on a cold send must not borrow another
-- agent's step just because the feed lacks the count or plan.
do
	local function cold(enabled: boolean, plan: any, tokens: number?): { string }?
		local feed = { updated_at = NOW, turn = {}, model = "a/m",
			context = if tokens ~= nil then { tokens = tokens, window = 1000000 } else nil,
			idle_compaction = { enabled = enabled, threshold = 200000, timeout_s = 60, plan = plan } }
		return find(build({ mk(8, "idle", NOW - 100, { program = "omp" }) }, { [8] = tf({ feed = feed }) }), 8).cold_plan
	end
	local plan = { timer = {}, cold = { "shake" }, persistent = true }
	check("no cold step survives a missing token count", #assert(cold(false, nil)) == 0 and #assert(cold(true, plan)) == 0)
	check("a known count below threshold rules out a missing step", #assert(cold(true, nil, 199999)) == 0)
	plan.persistent = false
	check("the sheet can still estimate an unknown count, and the threshold is inclusive",
		cold(true, plan) == nil and assert(cold(true, plan, 200000))[1] == "shake")
end

-- The window's idle-compaction setting comes from an omp of this machine.
do
	local function idle_of(remote: any): any
		local feed = { updated_at = NOW, model = "a/m", turn = {}, session_file = "remote:/x/1_a.jsonl",
			idle_compaction = { enabled = true, threshold = 1, timeout_s = 60, order = { "remote" }, warm = {}, plan = { timer = {}, cold = {}, persistent = false, server = true } } }
		local list = build({ mk(8, "idle", NOW - 100, { remote = remote }) }, { [8] = tf({ feed = feed }) })
		return list.facts.idle, find(list, 8)
	end
	check("a local omp's idle setting is the window's", idle_of(nil) ~= nil)
	local idle, row = idle_of({ host = "server", state = "ready" })
	check("one on another host keeps its own", idle == nil and row.compact_server == true)
	check("and its files get no path here", row.session_file == nil)
end

-- A finished turn stays in needs whatever its reason (plan acceptance 16).
do
	local kinds: { C.ReasonKind } = { "dialog", "waiting", "failed", "blocked", "asks", "offers", "done", "unsure", "finished", "awaits", "not_taken", "unanswered" }
	for _, kind in kinds do
		local agents: { simul.Agent }
		local facts: { [number]: C.TurnFacts } = {}
		if kind == "dialog" then
			agents = { mk(1, "waiting_input", NOW - 100) }
			facts[1] = tf({ dialog = { question = "Push the tag?", options = { "yes", "no" } } })
		elseif kind == "waiting" then
			agents = { mk(1, "waiting_input", NOW - 100) }
		elseif kind == "failed" then
			agents = { finished(1, NOW - 100, { result = "failed" }) }
		elseif kind == "finished" then
			agents = { finished(1, NOW - 100) }
		else
			agents = { finished(1, NOW - 100) }
			facts[1] = tf({ turn_at = NOW - 100, reason = { kind = kind, source = "classifier", need = "Which one?", confidence = 0.9 } })
		end
		local list = build(agents, facts)
		local row = find(list, 1)
		check(
			"a " .. kind .. " agent is in needs and keeps its place in the queue",
			row.lane == "needs" and row.queue ~= nil and row.reason ~= nil and row.reason.kind == kind,
			string.format("lane %s, reason %s", row.lane, if row.reason then row.reason.kind else "none")
		)
	end
	local list = build({ finished(1, NOW - 100) }, { [1] = tf({ turn_at = NOW - 100, reason = { kind = "asks", source = "classifier", need = "Which one?", confidence = 0.9 } }) })
	local reason = find(list, 1).reason :: C.Reason
	check("a classified reason keeps its source, need and confidence", reason.source == "classifier" and reason.need == "Which one?" and reason.confidence == 0.9)
	check("only a needs agent has a reason", build({ mk(1, "working", NOW - 5), mk(2, "idle", NOW - 5) }).agents[1].reason == nil)
end

-- Reason precedence.
do
	local judged = { turn_at = NOW - 100, reason = { kind = "asks", source = "classifier", need = "Which one?" } }
	local asked = build({ mk(1, "waiting_input", NOW - 100, { result = "failed" }) }, { [1] = tf({ turn_at = NOW - 100, reason = judged.reason, dialog = { question = "Q?", options = {} } }) })
	local row = find(asked, 1)
	check("a dialog beats every other reason", row.reason ~= nil and row.reason.kind == "dialog" and row.reason.source == "signal")
	check("a dialog carries its question", row.dialog ~= nil and row.dialog.question == "Q?")
	local waiting = build({ mk(1, "waiting_input", NOW - 100, { result = "failed" }) }, { [1] = tf(judged) })
	check("waiting for input beats a failed turn", reason_of(waiting, 1).kind == "waiting")
	local Model = require("../lib/model")
	local sleeping = build({ mk(7, "idle", NOW - 100, { sleep = "asleep" }) })
	local asleep = find(Model.read(sleeping) :: C.List, 7)
	check("sleeping panes stay idle and take a reply", asleep.lane == "idle" and Model.can_send(asleep))
	check("a pane going to sleep changes the roster without an agent state event",
		WModel.key(sleeping) ~= WModel.key(build({ mk(7, "idle", NOW - 100) })))

	-- An agent Tern no longer draws: only a restart brings it back, so that
	-- comes before its dialog, whatever Tern says it does.
	local lost = build({
		mk(1, "waiting_input", NOW - 100, { undrawn = true }),
		mk(2, "working", NOW - 100, { undrawn = true }),
		mk(3, "working", NOW - 100),
	}, { [1] = tf({ turn_at = NOW - 100, dialog = { question = "Q?", options = {} } }) })
	check("an undrawn agent's reason is undrawn, before its dialog", reason_of(lost, 1).kind == "undrawn" and reason_of(lost, 1).source == "signal" and find(lost, 1).undrawn == true)
	check("a working undrawn agent is in the needs lane", find(lost, 2).lane == "needs" and reason_of(lost, 2).kind == "undrawn")
	check("an agent Tern draws carries no undrawn mark", find(lost, 3).undrawn == nil and find(lost, 3).lane == "working")
	local drawn_key = WModel.key(build({ mk(2, "working", NOW - 100, { dismissed = true }) }))
	local lost_key = WModel.key(build({ mk(2, "working", NOW - 100, { dismissed = true, undrawn = true }) }))
	check("the mark alone changes the list's key, also out of the queue", drawn_key ~= lost_key)

	local failed = build({ finished(1, NOW - 100, { result = "failed" }) }, { [1] = tf(judged) })
	check("a failed turn beats a judged reason", reason_of(failed, 1).kind == "failed" and reason_of(failed, 1).source == "signal")
	local plain = build({ finished(1, NOW - 100) }, { [1] = tf(judged) })
	check("a judged reason beats finished", reason_of(plain, 1).kind == "asks")
	check("a finished turn with no facts is finished", reason_of(build({ finished(1, NOW - 100) }, {}), 1).kind == "finished")
	check("a finished turn with no turns at all is finished", reason_of(build({ finished(1, NOW - 100) }), 1).kind == "finished")
	-- A missed `agent_finished`: the turn's stop says it failed.
	local errored = build({ finished(1, NOW - 100) }, { [1] = tf({ turn_at = NOW - 100, stop = "error", error = "429" }) })
	check("an error stop with no result is failed", reason_of(errored, 1).kind == "failed", reason_of(errored, 1).kind)
	local before = build({ finished(1, NOW - 100) }, { [1] = tf({ turn_at = NOW - 100, turn_started = NOW - 90, stop = "error" }) })
	check("the turn before's error stop is not", reason_of(before, 1).kind == "finished")
end

-- The agents in the sessions of closed windows go into the list as they are,
-- cut to LIMIT.background, out of every lane and count; a change to one is a
-- change of the list's key, a later look with the same rows is not.
do
	local function row(pane: number, working: boolean, since: number): C.Background
		return { pane = pane, window = "2", title = string.rep("t", C.LIMIT.title + 20), project = "ledger-app", cwd = "/work/ledger-app", file = "/s" .. pane .. ".jsonl", working = working, needs = false, since = since }
	end
	local rows: { C.Background } = {}
	for i = 1, C.LIMIT.background + 3 do
		table.insert(rows, row(100 + i, false, NOW - 60))
	end
	local list = build({ mk(1, "idle", NOW - 100) }, nil, { background = rows })
	local carried = list.background or {}
	check("a list carries at most LIMIT.background background rows", #carried == C.LIMIT.background, tostring(#carried))
	check("a background title is cut as an agent's", #carried[1].title <= C.LIMIT.title + 3 and carried[1].file == "/s101.jsonl" and carried[1].window == "2")
	check("background rows stay separate from the window's agent counts", list.facts.counts.needs == 0 and list.facts.counts.working == 0 and list.facts.counts.idle == 1 and #list.agents == 1)
	local base = WModel.key(build({ mk(1, "idle", NOW - 100) }, nil, { background = { row(7, false, NOW - 60) } }))
	local later = WModel.key(build({ mk(1, "idle", NOW - 100) }, nil, { background = { row(7, false, NOW - 20) } }))
	local working = WModel.key(build({ mk(1, "idle", NOW - 100) }, nil, { background = { row(7, true, NOW - 60) } }))
	local none = WModel.key(build({ mk(1, "idle", NOW - 100) }))
	check("a background row that starts working changes the key", base ~= working)
	check("a background row that comes or goes changes the key", base ~= none)
	check("a turn that ran between two looks moves the time, and the key", base ~= later)
	local silent = row(7, false, NOW - 60)
	silent.stale = NOW - 720
	local marked = build({ mk(1, "idle", NOW - 100) }, nil, { background = { silent } })
	check("a row its window no longer answers for keeps that mark", (marked.background or {})[1].stale == NOW - 720)
	check("a row that goes unanswered changes the key", WModel.key(marked) ~= base)
	local with_commands = build({ mk(1, "idle", NOW - 100) })
	with_commands.facts.commands = { "a-ext" }
	check("the feeds' commands change the key", WModel.key(with_commands) ~= WModel.key(build({ mk(1, "idle", NOW - 100) })))
	local same = build({ mk(1, "idle", NOW - 100) })
	same.facts.commands = { "a-ext" }
	check("the same commands give the same key", WModel.key(with_commands) == WModel.key(same))
	local listed_none = build({ mk(1, "idle", NOW - 100) })
	listed_none.facts.commands = {}
	check("a feed that lists no commands is not the same as no feed listing them", WModel.key(listed_none) ~= WModel.key(build({ mk(1, "idle", NOW - 100) })))
	local more = build({ mk(1, "idle", NOW - 100) })
	more.facts.commands = { "a-ext", "b-skill" }
	check("a new command changes the key", WModel.key(more) ~= WModel.key(with_commands))
end

do
	local function prompt(state: string, updated: number, label: string, say: string?): C.Agent
		local agent = mk(1, "waiting_input", NOW - 10, { last_message = "**Previous** message" })
		return find(build({ agent }, { [1] = tf({ feed = {
			state = state, updated_at = updated, turn = { say = say }, wait = { kind = "approval", label = label, since = NOW - 10 },
		} }) }), 1)
	end
	local row = prompt("waiting-for-input", NOW, "Allow the preview build?")
	check("a current approval prompt replaces the previous message", row.text == "Allow the preview build?" and row.markdown == nil and row.dialog == nil)
	check("a stale approval is not a current prompt", prompt("waiting-for-input", NOW - 1000, "Old?").text == "Previous message")
	check("an ended wait cannot supply a prompt", prompt("working", NOW, "Old?").text == "Previous message")
	check("a generic wait label never replaces a message", prompt("waiting-for-input", NOW, "waiting for user input").text == "Previous message")
	check("the current question beats a previous reply", prompt("waiting-for-input", NOW, "waiting for user input", "Which build?").text == "Which build?")
end

-- A dialog read from the pane beats the transcript's, and makes a dialog on its own.
do
	local live: C.Dialog = {
		question = "Live?",
		options = { "a", "b" },
		live = { step = "question", multi = false, picked = { false, false }, other = true },
	}
	local both = build({ mk(1, "waiting_input", NOW - 100) }, { [1] = tf({ dialog = { question = "Old?", options = { "x" } } }) }, { dialogs = { [1] = live } })
	local row = find(both, 1)
	check("the pane's dialog beats the transcript's", row.dialog ~= nil and row.dialog.question == "Live?" and row.dialog.live ~= nil)
	local alone = build({ mk(1, "waiting_input", NOW - 100) }, nil, { dialogs = { [1] = live } })
	local reason = find(alone, 1).reason
	check("a pane's dialog alone gives the reason dialog", reason ~= nil and reason.kind == "dialog")
	local done = build({ finished(1, NOW - 100) }, nil, { dialogs = { [1] = live } })
	check("an agent that no longer waits shows no dialog", find(done, 1).dialog == nil)
	local checked: C.Dialog = { question = "Live?", options = { "a", "b" }, live = { step = "question", multi = false, picked = { true, false }, other = true } }
	local review: C.Dialog = { question = "Live?", options = { "a", "b" }, live = { step = "review", multi = false, picked = {}, other = false } }
	local key = WModel.key(alone)
	check("the key changes with the dialog's picks", WModel.key(build({ mk(1, "waiting_input", NOW - 100) }, nil, { dialogs = { [1] = checked } })) ~= key)
	check("the key changes with the dialog's step", WModel.key(build({ mk(1, "waiting_input", NOW - 100) }, nil, { dialogs = { [1] = review } })) ~= key)
	check("the same dialog gives the same key", WModel.key(build({ mk(1, "waiting_input", NOW - 100) }, nil, { dialogs = { [1] = live } })) == key)
end

-- A reason belongs to the idle spell its turn began.
do
	local since = NOW - 1000
	local function kind_at(turn_at: number?): string
		local reason = { kind = "asks" :: C.ReasonKind, source = "classifier" :: C.ReasonSource, need = "Which one?" }
		local list = build({ finished(1, since) }, { [1] = tf({ turn_at = turn_at, reason = reason }) })
		return reason_of(list, 1).kind
	end
	check("a reason from the spell's own turn applies", kind_at(since) == "asks")
	check("a turn written a minute before the spell still applies", kind_at(since - 60) == "asks")
	check("a reason from an older turn gives finished", kind_at(since - 61) == "finished", kind_at(since - 61))
	check("a reason with no turn time gives finished", kind_at(nil) == "finished")
	local list = build({ finished(1, since) }, { [1] = tf({ turn_at = since - 500, reason = { kind = "asks", source = "classifier", need = "Which one?" } }) })
	check("an older turn's need is not shown", reason_of(list, 1).need == nil)
	local marked = build({ finished(1, since) }, { [1] = tf({ turn_at = since, reason = { kind = "asks", source = "classifier", need = "**Ledger:** push `ledger-v2` to [origin](http://x)?" } }) })
	check("a need sentence loses its markdown marks", reason_of(marked, 1).need == "Ledger: push ledger-v2 to origin?", tostring(reason_of(marked, 1).need))
end

-- An interrupted turn of the spell marks the card (user, 2026-12-09: a card
-- with no reply looked as if the agent never answered); an older one does not.
do
	local since = NOW - 1000
	local function interrupted_at(turn_at: number, stop: string): number?
		return find(build({ finished(1, since) }, { [1] = tf({ turn_at = turn_at, stop = stop }) }), 1).interrupted
	end
	check("an aborted turn of the spell marks the card", interrupted_at(since, "aborted") == since)
	check("a finished turn does not", interrupted_at(since, "stop") == nil)
	check("an older aborted turn does not", interrupted_at(since - 61, "aborted") == nil)
	local next_prompt = find(build({ finished(1, since) }, { [1] = tf({ turn_at = since, stop = "aborted", turn_started = since + 30 }) }), 1)
	check("a prompt after the abort is a new turn the abort does not label", next_prompt.interrupted == nil)
end

-- A failed turn of the spell marks the card with omp's words (user,
-- 2026-12-10: the card did not show the error); an older one does not.
do
	local since = NOW - 1000
	local function card_at(over): any
		over.stop = over.stop or "error"
		return find(build({ finished(1, since) }, { [1] = tf(over) }), 1)
	end
	local failed = card_at({ turn_at = since, error = "429: Rate limited" })
	check("a failed turn of the spell marks the card with its words", failed.failed == since and failed.failure == "429: Rate limited" and failed.interrupted == nil)
	local wordless = card_at({ turn_at = since })
	check("a failure without words marks it too", wordless.failed == since and wordless.failure == nil)
	check("an older failed turn does not", card_at({ turn_at = since - 61, error = "x" }).failed == nil)
	check("a prompt after the failure is a new turn it does not label", card_at({ turn_at = since, turn_started = since + 30, error = "x" }).failed == nil)
	check("an abort is no failure", card_at({ turn_at = since, stop = "aborted" }).failed == nil)
end

-- The turn's own text beats Tern's last message, for the same idle spell only;
-- omp's resume notice is never the agent's text (user, 2026-10-31: a card kept
-- switching between the answer and the notice).
do
	local since = NOW - 1000
	local notice = "Previous OMP process exited before completing the turn."
	local function text_at(turn_at: number?, text: string?): string?
		local list = build({ finished(1, since, { last_message = notice }) }, { [1] = tf({ turn_at = turn_at, text = text }) })
		return find(list, 1).text
	end
	check("the spell's turn text replaces Tern's last message", text_at(since, "I reviewed the **three** branches.") == "I reviewed the three branches.")
	check("an older turn's text does not apply, and omp's notice is no text either", text_at(since - 61, "An old turn.") == nil)
	check("omp's notice alone gives no text", text_at(since, nil) == nil)
	local plain = build({ finished(1, since, { last_message = "A plain reply." }) }, { [1] = tf({ turn_at = since }) })
	check("Tern's last message stands in when it is the agent's own", find(plain, 1).text == "A plain reply.")
	local a = finished(1, since, { last_message = notice })
	local facts = { [1] = tf({ turn_at = since, text = "Done." }) }
	check("the memo follows the spell", find(build({ a }, facts), 1).text == "Done.")
	a.since = since + 500
	check("a later spell drops the older turn's text at once", find(build({ a }, facts), 1).text == nil)
end

-- omp 19.5 rewinds inside the session file: Tern's last message is the file's
-- newest text, which can belong to the branch omp left. After a branch move
-- (the feed's `tree`) only the feed's text, which follows the branch, counts.
do
	local since = NOW - 1000
	local move = { tree = { from = "e9", to = "e1", at = NOW - 5, prompt = "Reply with the single word OK" } }
	local function text_of(facts: C.TurnFacts?): string?
		return find(build({ finished(1, since, { last_message = "YES" }) }, if facts then { [1] = facts } else nil), 1).text
	end
	check("tree: a rewind to an empty branch shows no text, not the abandoned reply", text_of(tf({ feed = move })) == nil)
	check("tree: the branch's own reply shows, also from an older turn", text_of(tf({ feed = move, turn_at = since - 600, text = "OK" })) == "OK")
	local trimmed = { tree = move.tree, turn = { last = { text = "OK" } } }
	check("tree: facts the host trimmed keep the feed's reply of the branch", text_of(tf({ feed = trimmed, turn_at = since - 600 })) == "OK")
	check("tree: without a move Tern's last message still stands in", text_of(tf({ feed = {} })) == "YES" and text_of(nil) == "YES")
end

-- A closed card's preview drops tables; `text` keeps them for every other reader.
do
	local since = NOW - 1000
	local reply = "The server accepted it.\n\n| Plan | Old |\n|---|---|\n| Basic | $10 |\n\nReceipt saved."
	local got = find(build({ finished(1, since, { last_message = reply }) }), 1)
	check("text keeps the table as one line", got.text == "The server accepted it. Plan · Old; Basic · $10 Receipt saved.", got.text)
	check("the preview drops it", got.preview == "The server accepted it. Receipt saved.", got.preview)
	check("the open card's start keeps its lines and marks", got.markdown == reply, got.markdown)
	local function start(message: string): string?
		return find(build({ finished(1, since, { last_message = message }) }), 1).markdown
	end
	local lines = string.rep("- **one** more line\n", 200)
	local long = start(lines) or ""
	check("a long message's start ends after a whole line", #long < 3 * C.LIMIT.text and string.sub(long, -25) == "\n- **one** more line\n\n…", long)
	local address = "https://example.com/" .. string.rep("a", 700)
	local link = "Please [sign in](" .. address .. "), then tell me.\n\nI also need the id."
	check("a long link address leaves out no words", start(link) == link, start(link))
	local rows = "| A | B |\n|---|---|\n" .. string.rep("| 1" .. string.rep(" ", 90) .. "| 2 |\n", 10) .. "\nApprove the deploy."
	check("nor do a table's padded cells", start(rows) == rows, start(rows))
	check("nor do blank lines", string.find(start(string.rep("\n", 620) .. "Hello") or "Hello", "Hello", 1, true) ~= nil)
	local function host(text: string): string?
		return find(build({ finished(1, since, { last_message = "x" }) }, { [1] = tf({ turn_at = since, text = text }) }), 1).markdown
	end
	check("a link the host's cut left open keeps its words alone", host("**Next:** [sign in](https://example.com/aa…") == "**Next:** sign in…", host("**Next:** [sign in](https://example.com/aa…"))
	check("a cut address is dropped", host("**Open** https://example.com/aa…") == "**Open** example.com…")
	check("nor is a link's own address in its words", host("Go [https://a.com/x](https://a.com/x…") == "Go a.com…", host("Go [https://a.com/x](https://a.com/x…"))
	for _, whole in { "**A** [deploy guide](https://e.com/a)…", "**A** [deploy guide](https://e.com/a),…", "Read [the plan](https://e.com/a)…" } do
		check("a whole last link stays: " .. whole, host(whole) == whole, host(whole))
	end
	for cut, left in {
		["https://acc.example/auth?to=http://localhost:8080/cb&scope=openid…"] = "acc.example…",
		["tern-forge://queue…"] = "queue…",
		["file:///Users/x/a…"] = "/Users/x/a…",
		["(https://www.e.com/a…"] = "(e.com…",
	} do
		check("a cut address in short: " .. cut, host("**A** " .. cut) == "**A** " .. left, host("**A** " .. cut))
	end
	local sources = start(string.rep("- [Release notes](https://docs.example.com/" .. string.rep("a", 60) .. ")\n", 75))
	check("a long list of links has a limit too", sources ~= nil and #sources < 5200, sources and #sources)
	local complete = "**Build** " .. string.rep("word ", 150) .. "end.\n"
	check("a whole message gets no cut mark", start(complete) == complete, start(complete))
	for name, unit in { words = "word ", letters = "語", paragraphs = string.rep("word ", 300) .. "\n\n" } do
		local text, seen, changes = "**Go** " .. string.rep(unit, 8000 // #unit), nil, 0
		for size = 4 * C.LIMIT.text + 200, #text, 200 do
			local now = start(string.sub(text, 1, (utf8.offset(text, 0, size) or 1) - 1))
			if now ~= seen then
				seen, changes = now, changes + 1
			end
		end
		check("a stream of " .. name .. " stops changing the start", changes == 1 and #(seen or "") <= 4 * C.LIMIT.text + 4, changes .. " changes, " .. #(seen or "") .. " bytes")
	end
	check("a whole link before the cut stays", host("See [docs](https://example.com/a) and mo…") == "See [docs](https://example.com/a) and mo…")

	local agent = finished(1, since, { last_message = reply })
	build({ agent })
	check("new facts with the same text keep the start", find(build({ agent }, { [1] = tf({ turn_started = since }) }), 1).markdown == reply)
	local one, other = build({ agent }), build({ agent })
	find(other, 1).markdown = "other"
	check("the start is in the change key", WModel.key(one) ~= WModel.key(other))
	local only = find(build({ finished(1, since, { last_message = "| A | B |\n|---|---|\n| 1 | 2 |" }) }), 1)
	check("a reply that is only a table keeps it in the preview", only.preview == nil and only.text == "A · B; 1 · 2", only.text)
	local prose = find(build({ finished(1, since, { last_message = "No table here." }) }), 1)
	check("no table, no separate preview", prose.preview == nil)
	check("a reply that reads the same as written is sent once", prose.markdown == nil)
end

-- Tern's flattened preview is only a fallback for omp's own reply.
do
	local since = NOW - 1000
	local footer = "1.4s · 9.5K tok · <$0.01 this turn"
	local a = finished(1, since, { program = "omp", last_message = footer })
	check("the card has no preview when omp returned only a usage footer", find(build({ a }), 1).text == nil)
	check("the card uses the current turn's real reply over a usage footer",
		find(build({ a }, { [1] = tf({ turn_at = since, text = "**Verified.**" }) }), 1).text == "Verified.")
	a.last_message = "**Verified.**\n" .. footer
	check("the card preview keeps the reply without omp's usage footer", find(build({ a }), 1).text == "Verified.")
	a.program = "claude"
	check("another agent can use the same wording in its reply", string.find(find(build({ a }), 1).text or "", footer, 1, true) ~= nil)
end

-- The queue takes each card's reason where no cache decides.
do
	local since = NOW - 1000
	local old_done = finished(1, since - 500)
	local new_ask = finished(2, since)
	local list = build({ old_done, new_ask }, {
		[1] = tf({ turn_at = since - 500, reason = { kind = "done", source = "classifier" } }),
		[2] = tf({ turn_at = since, reason = { kind = "asks", source = "classifier", need = "Which one?" } }),
	})
	check("mark_reasons gives each needs-you agent its card's kind", old_done.reason_kind == "done" and new_ask.reason_kind == "asks")
	check("a question comes before an older report when no cache decides", find(list, 2).queue == 1 and find(list, 1).queue == 2)
	local busy = mk(3, "working", since, { reason_kind = "asks" })
	WModel.mark_reasons({ busy }, nil)
	check("an agent that does not need you has no kind", busy.reason_kind == nil)
end

-- A mid-turn request (simul.mid_turn): the working agent's row sits in needs
-- you with the `midturn` reason, the need and the request's time; the queue
-- weighs it as a wait for input.
do
	local since = NOW - 300
	local asking = mk(4, "working", since, { midturn = { kind = "midturn", source = "signal", need = "Approve the sign-in on your phone", at = NOW - 20 } })
	local plain = mk(5, "working", since)
	local list = build({ asking, plain }, { [4] = tf({ turn_started = since }), [5] = tf({ turn_started = since }) })
	local row = find(list, 4)
	check("midturn: the row is in needs you with its reason, need and time", row.lane == "needs" and row.state == "working"
		and row.reason ~= nil and row.reason.kind == "midturn" and row.reason.need == "Approve the sign-in on your phone" and row.reason.at == NOW - 20 and row.queue == 1)
	check("midturn: a working agent without a request stays working", find(list, 5).lane == "working" and find(list, 5).reason == nil)
	check("midturn: mark_reasons gives the card's kind", asking.reason_kind == "midturn")
end

-- The experimental automatic dismissal takes only a report the classifier
-- read (`done` from source classifier: it found no request) of the turn that
-- ended this spell, with the setting on.
do
	local since = NOW - 1000
	local worked = since - 300 -- the working spell before the finished turn began here
	-- A finished turn whose working spell some window saw begin.
	local function ended(extra: { [string]: any }?): simul.Agent
		local fields: { [string]: any } = { from_at = worked }
		for key, value in extra or {} do
			fields[key] = value
		end
		return finished(1, since, fields)
	end
	local function due(agent: simul.Agent, reason: any, turn_at: number?, enabled: boolean?): boolean
		local panes = { [tostring(agent.pane)] = tf({ turn_at = turn_at or since, reason = reason }) }
		local turns: C.Turns = { schema = C.SCHEMA, at = NOW, panes = panes }
		simul.place({ agent }, NOW)
		return #WModel.auto_dismissals({ agent }, turns, if enabled == nil then true else enabled) == 1
	end
	local function done(source: string?): any
		return { kind = "done", source = source or "classifier" }
	end
	check("auto dismiss: a classified report goes (no confidence is read)", due(ended(), done()) and due(ended(), { kind = "done", source = "classifier", confidence = 0.1 }))
	check("auto dismiss: nothing goes with the setting off", not due(ended(), done(), nil, false))
	local newer = ended()
	local old = tf({ turn_at = since - 10, turn_started = since - 5, reason = done() })
	local turns: C.Turns = { schema = C.SCHEMA, at = NOW, panes = { ["1"] = old } }
	local waiting = build({ newer }, { [1] = old })
	check("a new prompt in the same working spell outranks the old report", reason_of(waiting, 1).kind == "finished"
		and newer.queue_kind == "finished" and #WModel.auto_dismissals({ newer }, turns, true) == 0)
	check("auto dismiss: a request, an offer, a block or a wait on someone else stays",
		not due(ended(), { kind = "asks", source = "classifier", requests = { { quote = "Which?", kind = "decide" } } })
			and not due(ended(), { kind = "offers", source = "classifier" })
			and not due(ended(), { kind = "blocked", source = "classifier" })
			and not due(ended(), { kind = "awaits", source = "classifier" }))
	check("auto dismiss: a report from the phrase rules stays", not due(ended(), done("rules")))
	check("auto dismiss: a report from a signal stays", not due(ended(), done("signal")))
	-- A short new turn (20 s of work) ends while the facts still hold the turn
	-- before it: the card may show that report (within TURN_SLACK), but it is
	-- not this spell's turn, so nothing goes.
	local short = ended({ from_at = since - 20 })
	local stale_facts = { [1] = tf({ turn_at = since - 30, reason = done() }) }
	check(
		"auto dismiss: the report of the turn before a short new turn stays, though the card may show it",
		not due(short, done(), since - 30) and reason_of(build({ short }, stale_facts), 1).kind == "done"
	)
	-- Spell starts are whole seconds (the poll that saw the state); `turn_at`
	-- keeps milliseconds. The turn before was written before the working spell
	-- began: in its second at the latest, so it never passes.
	check("auto dismiss: the report of the turn just before stays, one second apart (review case)", not due(ended({ from_at = since - 2 }), done(), since - 3))
	check("auto dismiss: a report from the second the working start was recorded stays (it may be the turn before)", not due(ended({ from_at = since - 20 }), done(), since - 19.5))
	check("auto dismiss: a report written a second or more after the recorded working start goes", due(ended({ from_at = since - 20 }), done(), since - 19))
	check("auto dismiss: a spell whose working start no window saw stays", not due(finished(1, since), done()))
	check("auto dismiss: a restart's idle stays", not due(ended({ restarted = true, turn = true }), done()))
	check("auto dismiss: a failed turn stays, whatever its message", not due(ended({ result = "failed" }), done()))
	check("auto dismiss: a wait for input stays", not due(mk(1, "waiting_input", since, { from = "working", from_at = worked }), done()))
	check("auto dismiss: an agent Tern no longer draws stays", not due(ended({ undrawn = true }), done()))
	check("auto dismiss: an agent already dismissed is not taken again", not due(ended({ dismissed = true }), done()))
	local first: simul.Since = { ["1"] = { state = "idle", at = since, seen = since, from = "working", from_at = worked } }
	local returned = simul.since(simul.wake(simul.dismiss(first, 1, true), 1))
	local same = simul.track(returned, { { pane = 1, state = "idle" } }, since + 100)
	local report = ended({ woke = same["1"].woke, dismissed = same["1"].dismissed })
	check("auto dismiss: a returned report stays in the queue", not due(report, done()) and simul.needs_you(report))
	check("auto dismiss: a poll that chose the report before its wake cannot dismiss it again", simul.dismiss(same, 1, true, first["1"]) == same)
	check("auto dismiss: the user can still dismiss the returned report", simul.dismiss(same, 1)["1"].dismissed == true)
	local busy = simul.track(same, { { pane = 1, state = "working" } }, since + 200)
	local next_turn = simul.track(busy, { { pane = 1, state = "idle" } }, since + 300)["1"]
	check("auto dismiss: the next classified report still goes", due(finished(1, next_turn.at, { from_at = next_turn.from_at, woke = next_turn.woke }), done(), next_turn.at))
	local list = build({ finished(1, since, { dismissed = true, auto_dismissed = true }), finished(2, since, { dismissed = true }) })
	check("auto dismiss: the list marks only the automatic dismissal", find(list, 1).auto_dismissed == true and find(list, 2).auto_dismissed == nil and find(list, 2).dismissed)
	-- crews: a message the receiver has not taken (an untagged one, past the
	-- 60 s grace) puts the sender in needs you for that failure, which
	-- outranks its judged report: it never leaves by itself.
	local sender = ended({ hands = { { to = 2, at = since - 120 } } })
	local receiver = mk(2, "idle", since - 2000, { turn_started = since - 2000 })
	simul.place({ sender, receiver }, NOW)
	local reported: C.Turns = { schema = C.SCHEMA, at = NOW, panes = { ["1"] = tf({ turn_at = since, reason = done() }) } }
	check("auto dismiss: a sender whose message was not taken stays, whatever the judge read",
		sender.link_reason ~= nil and sender.link_reason.kind == "not_taken"
			and #WModel.auto_dismissals({ sender, receiver }, reported, true) == 0)
end

-- Open to-dos.
do
	local function open(done: number, total: number, state: string?, extra: { [string]: any }?): number?
		local row = if state == "waiting_input" then mk(1, "waiting_input", NOW - 100) else finished(1, NOW - 100, extra)
		local list = build({ row }, { [1] = tf({ progress = { done = done, total = total } }) })
		return reason_of(list, 1).open_todos
	end
	check("open to-dos are the total minus the done ones", open(2, 6) == 4)
	check("no open to-dos gives none", open(6, 6) == nil and open(0, 0) == nil)
	check("a failed turn shows its open to-dos", open(1, 3, nil, { result = "failed" }) == 2)
	check("a question shows no open to-dos", open(1, 3, "waiting_input") == nil)
end

-- Limits.
do
	local long = string.rep("word ", 400)
	local agents = {
		finished(1, NOW - 100, {
			name = "\u{f0453} LEDGER: " .. string.rep("x", 300),
			project = string.rep("p", 100),
			last_message = "## Heading\n**bold** `code` and [link](http://example.com)\n" .. long,
		}),
		finished(2, NOW - 100, { name = string.rep("A", 20) .. ": " .. long }),
		mk(3, "waiting_input", NOW - 100, { name = "ASK: question" }),
		finished(4, NOW - 100, { last_message = "" }),
	}
	local facts: { [number]: C.TurnFacts } = {
		[1] = tf({
			turn_at = NOW - 100,
			reason = { kind = "asks", source = "classifier", need = string.rep("need ", 100) },
			progress = {
				phase = string.rep("p", 300), phase_i = 1, phase_n = 2, done = 1, total = 3, current = string.rep("c", 300),
				tasks = { { text = "a task", status = "pending" } },
			},
			tool = { name = string.rep("n", 300), target = string.rep("t", 300) },
		}),
		[3] = tf({ dialog = { question = string.rep("question ", 200), options = { "1", "2", "3", "4", "5", "6", "7", "8", string.rep("o", 200) } } }),
	}
	local list = build(agents, facts)
	local one, two, three = find(list, 1), find(list, 2), find(list, 3)
	check("a long title is cut", length(one.title) <= C.LIMIT.title and length(one.title) > C.LIMIT.title - 5, tostring(length(one.title)))
	check("the title is the whole session title, icon and tag included", string.sub(one.title, 1, 14) == "\u{f0453} LEDGER: x" and string.sub(two.title, 1, 22) == string.rep("A", 20) .. ": ")
	check("a long project is cut", length(one.project) <= C.LIMIT.project and length(one.project) > 0)
	check("the last message is plain text cut to the limit", one.text ~= nil and length(one.text) == C.LIMIT.text and string.sub(one.text, 1, 31) == "Heading bold code and link word")
	check("an empty message is no text", find(list, 4).text == nil)
	check("a need sentence is cut", one.reason ~= nil and one.reason.need ~= nil and length(one.reason.need) <= C.LIMIT.need)
	local progress = one.progress :: C.Progress
	check("progress is cut and drops its tasks", length(progress.phase) <= C.LIMIT.step and length(progress.current) <= C.LIMIT.step and progress.tasks == nil and progress.done == 1 and progress.total == 3)
	local edited = find(build({ agents[2] }, { [2] = tf({ tool = { name = "edit", target = "a.ts", more = { "b.ts" } } }) }), 2)
	local read_back: any = require("../lib/model").read(build({ agents[2] }, { [2] = tf({ tool = { name = "edit", target = "a.ts", more = { "b.ts" } } }) }))
	check("a tool keeps its other files, also read back", (edited.tool :: any).more ~= nil and #(edited.tool :: any).more == 1
		and read_back ~= nil and (find(read_back, 2).tool :: any).more ~= nil)
	local tool = one.tool :: C.Tool
	check("a tool is cut", length(tool.name) <= C.LIMIT.tool and length(tool.target) <= C.LIMIT.tool)
	local dialog = three.dialog :: C.Dialog
	check("a question is cut", length(dialog.question) <= C.LIMIT.question)
	check("the options are cut in number and length", #dialog.options == C.LIMIT.options and length(dialog.options[1]) == 1)
	local plain = build({ finished(1, NOW - 100) })
	check("a short string is not changed", find(plain, 1).title == "Agent 1" and find(plain, 1).text == nil)
	local many: { string } = {}
	for n = 1, C.LIMIT.options + 2 do
		table.insert(many, tostring(n))
	end
	local capped = build({ mk(1, "waiting_input", NOW - 100) }, { [1] = tf({ dialog = { question = "Q", options = many } }) })
	check("the options stop at the limit", #(find(capped, 1).dialog :: C.Dialog).options == C.LIMIT.options and (find(capped, 1).dialog :: C.Dialog).options[C.LIMIT.options] == tostring(C.LIMIT.options))
end

-- A working omp's last message is its whole streamed reply: only its start is
-- marked up, whatever its length and wherever it comes from.
do
	local plain, longest = simul.plain, 0
	simul.plain = function(text: string, prose: boolean?): string
		longest = math.max(longest, #text)
		return plain(text, prose)
	end
	local long = "Thinking…\n**Plan** first. " .. string.rep("é–", 60000)
	local a = mk(1, "working", NOW - 100, { program = "omp", last_message = long })
	local text = find(build({ a }), 1).text :: string
	check("a long message is cut before the markup work", longest > 0 and longest <= 8192)
	check("its card text is that of the whole message", text == simul.clip(plain(long), C.LIMIT.text))
	-- Each byte offset of the cut leaves whole characters.
	local whole = true
	for pad = 0, 4 do
		a.last_message = string.rep(" ", 8000) .. string.rep("x", pad) .. string.rep("é–", 60000)
		whole = whole and utf8.len(find(build({ a }), 1).text :: string) ~= nil
	end
	check("the cut never splits a character", whole)
	longest = 0
	local reply = find(build({ finished(1, NOW - 100) }, { [1] = tf({ turn_at = NOW - 100, text = long }) }), 1)
	check("a long turn text is cut too", longest <= 8192 and reply.text == text)
	simul.plain = plain
end

-- A stream that grows past the cut, or new host facts, mark nothing up again.
do
	local plain, calls = simul.plain, 0
	simul.plain = function(text: string, prose: boolean?): string
		calls += 1
		return plain(text, prose)
	end
	local long = string.rep("word ", 4000)
	local a = mk(1, "working", NOW - 100, { program = "omp", last_message = long })
	local first = find(build({ a }, { [1] = tf({ tool = { name = "bash", target = "ls" } }) }), 1)
	local before = calls
	a.last_message = long .. "more"
	local second = find(build({ a }, { [1] = tf({ tool = { name = "edit", target = "x" } }) }), 1)
	check("a longer stream with new facts marks nothing up again", before > 0 and calls == before)
	check("it keeps its text and shows the new facts", second.text == first.text and (second.tool :: C.Tool).name == "edit")
	a.last_message = "New reply"
	check("a new reply shows at once", find(build({ a }), 1).text == "New reply")
	simul.plain = plain
end

-- Tern stops a call in the middle of an agent's text: the next build leaves
-- that text out and lists every agent.
do
	local plain, tries = simul.plain, 0
	simul.plain = function(text: string, prose: boolean?): string
		if string.find(text, "BAD", 1, true) then
			tries += 1
			error("tern: timer exceeded 50 ms")
		end
		return plain(text, prose)
	end
	local told: { number } = {}
	local bad = mk(91, "working", NOW - 100, { name = "SLOW: Stream", last_message = "BAD 1" })
	local good = finished(2, NOW - 100, { last_message = "Done" })
	local function run(at: number): (boolean, any)
		return pcall(WModel.build, {
			window = "main", gen = "g", now = at, agents = { bad, good }, queue = {}, others = {},
			on_held = function(_, seconds: number) table.insert(told, seconds) end,
		} :: any)
	end
	check("the stopped build gives no list", run(NOW) == false)
	local ok, list = run(NOW + 5)
	check("the next one lists every agent", ok and #list.agents == 2 and find(list, 2).text == "Done")
	check("the stopped agent has its title and no text", ok and find(list, 91).title == "SLOW: Stream" and find(list, 91).text == nil)
	check("the window hears of it once", #told == 1 and told[1] == 60)
	bad.last_message = "BAD 2"
	check("its growing text is not tried again", run(NOW + 30) == true and tries == 1)
	check("it is tried again after the hold", run(NOW + 70) == false and tries == 2)
	check("a second stop holds past Tern's 10 minutes", run(NOW + 75) == true and told[2] == 900 and run(NOW + 700) == true and tries == 2)
	bad.state, bad.since, bad.last_message = "idle", NOW + 710, "All done"
	ok, list = run(NOW + 711)
	check("a new state shows its text at once", ok and find(list, 91).text == "All done")
	simul.plain = plain
end

-- Memo: a changed message shows at once; an unchanged one gives the same text.
do
	local a = finished(1, NOW - 100, { last_message = "First **message**" })
	local first = build({ a })
	check("the plain last message", find(first, 1).text == "First message")
	local again = build({ a })
	check("an unchanged message gives the same text", find(again, 1).text == "First message")
	a.last_message = "Second message"
	check("a new message gives new text", find(build({ a }), 1).text == "Second message")
	a.name = "SHIP: Ship it"
	check("a new title shows at once", find(build({ a }), 1).title == "SHIP: Ship it")
	local gone = build({ mk(2, "idle", NOW) })
	local back = build({ finished(1, NOW - 100, { last_message = "Third" }) })
	check("a pane that left the list comes back fresh", gone.agents[1].pane == 2 and find(back, 1).text == "Third" and find(back, 1).title == "Agent 1")
	local facts_a = build({ finished(1, NOW - 100) }, { [1] = tf({ tool = { name = "bash", target = "ls" } }) })
	local facts_b = build({ finished(1, NOW - 100) }, { [1] = tf({ tool = { name = "edit", target = "x" } }) })
	check("new facts replace the old ones", (find(facts_a, 1).tool :: C.Tool).name == "bash" and (find(facts_b, 1).tool :: C.Tool).name == "edit")
end

-- Cache, context, omp, seen, queue.
do
	local function facts(last: number, ttl: number): any
		return { last = last, ttl = ttl, source = "rule" }
	end
	local agents = {
		finished(1, NOW - 100, { cache = facts(NOW - 100, 300), context = { value = 0.5, total = "1M" } }),
		finished(2, NOW - 100, { cache = facts(NOW - 270, 300), focused = true, looked = true }),
		finished(3, NOW - 100, { cache = facts(NOW - 1000, 300), alert = true }),
		finished(4, NOW - 100),
		mk(5, "working", NOW - 100, { context = { value = 1.4, total = "a much too long window name" }, launch = { pid = 5, version = "18.1.0", argv = {}, cwd = "/w", file = "/s/5.jsonl" }, latest = "18.2.0" }),
	}
	local list = build(agents)
	local warm, expiring, cold, unknown = find(list, 1), find(list, 2), find(list, 3), find(list, 4)
	local c1 = warm.cache :: C.Cache
	check("a warm cache", c1.tone == "warm" and c1.left_s == 200 and c1.deadline == NOW + 200 and c1.ttl == 300)
	local c2 = expiring.cache :: C.Cache
	check("an expiring cache", c2.tone == "expiring" and c2.left_s == 30 and c2.deadline == NOW + 30)
	local c3 = cold.cache :: C.Cache
	check("a cold cache has nothing left", c3.tone == "cold" and c3.left_s == 0 and c3.deadline == NOW - 700)
	local c4 = unknown.cache :: C.Cache
	check("an unknown cache has no clock", c4.tone == "unknown" and c4.left_s == nil and c4.deadline == nil and c4.ttl == nil)
	check("seen follows the agent", expiring.seen == true and warm.seen == false and cold.seen == false)
	check("the alert is copied", cold.alert == true and warm.alert == false and warm.dismissed == false)
	check("context is a fraction from 0 to 1", warm.context == 0.5 and find(list, 5).context == 1 and unknown.context == nil)
	local cut_total = find(list, 5).context_total
	check("the context window goes along, cut to its limit", warm.context_total == "1M" and cut_total ~= nil and utf8.len(cut_total) == C.LIMIT.context_total and unknown.context_total == nil)
	local omp = find(list, 5).omp :: C.Omp
	check("omp version, newest and outdated", omp.version == "18.1.0" and omp.latest == "18.2.0" and omp.outdated == true)
	check("an agent with no launch has no omp", warm.omp == nil)
	check("the queue is the place in simul.attention", expiring.queue == 1 and warm.queue == 2 and unknown.queue ~= nil and find(list, 5).queue == nil)
end

-- A crew is a lead and the workers that report to it (spawn lineage); it
-- keeps every member but draws only its root. A leave choice takes a worker out.
do
	local lead = finished(1, NOW - 500, { hands = { { to = 2, at = NOW - 30 } }, turn_started = NOW - 600, intent_kind = "awaits", omp_session = "lead" })
	local lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "sp", at = NOW - 40 }
	local worker = mk(2, "working", NOW - 29, { turn_started = NOW - 29, omp_session = "w2", lineage = lineage, reports_to = "parent" })
	local list = build({ lead, worker, mk(3, "working", NOW - 600) })
	check("a spawned worker that reports to its lead forms one crew", #list.crews == 1 and list.crews[1].root == 1 and #list.crews[1].members == 2)
	do
		local key, edge = WModel.key(list), { from = 1, to = 2, at = NOW - 30, awaits = true }
		local had = list.crews[1].edges
		list.crews[1].edges = if #had > 0 then {} else { edge }
		check("a wait inside the crew that ends changes the key", WModel.key(list) ~= key)
		list.crews[1].edges = had
	end
	check("only the non-root hides", not find(list, 1).hidden_in_crew and find(list, 2).hidden_in_crew == true)
	check("counts still count agents", list.facts.counts.working == 3)
	check("an independent agent has no crew", find(list, 3).crew == nil)
	worker.reports_to, worker.cancelled = "user", { "id:ask" }
	local left = build({ lead, worker, mk(3, "working", NOW - 600) })
	check("a worker you moved out (reports to you) is in no crew; the list keeps its cancelled messages", #left.crews == 0
		and find(left, 2).reports_to == "user" and find(left, 2).cancelled[1] == "id:ask")
end

-- Facts.
do
	local function launch(version: string): simul.Launch
		return { pid = 1, version = version, argv = {}, cwd = "/w", file = "/s/1.jsonl" }
	end
	local agents = {
		finished(1, NOW - 100, { project = "ledger", context = { value = 0.72 }, launch = launch("18.1.0"), latest = "18.2.0", cache = { last = NOW - 100, ttl = 300, source = "rule" } }),
		mk(2, "working", NOW - 100, { project = "ledger", context = { value = 0.9 }, launch = launch("18.1.0"), latest = "18.2.0" }),
		mk(3, "idle", NOW - 5000, { project = "", context = { value = 0.5 } }),
		mk(4, "parked", NOW - 100, { project = "", parked = true }),
		mk(6, "idle", NOW - 700, { project = "raven", launch = launch("18.2.0"), latest = "18.2.0" }),
	}
	local others: { C.Other } = { { window = "2", needs = 1, working = 0, idle = 2, bar = false } }
	local source = {
		[1] = tf({ feed = { updated_at = NOW, context = { thresholds = { warn = 0.6, bad = 0.8 } } } }),
		[2] = tf({ feed = { updated_at = NOW, context = { thresholds = { warn = 0.1, bad = 0.8 } } } }),
	}
	local list = build(agents, source, { latest = "18.2.0", others = others })
	local facts = list.facts
	check("the counts per lane", facts.counts.needs == 1 and facts.counts.working == 1 and facts.counts.idle == 3)
	check("next_cold_s is the queue head's time left", facts.next_cold_s == 200, tostring(facts.next_cold_s))
	check("context agents by threshold", facts.context_warm == 1 and facts.context_hot == 1)
	check("context steps pass from the fresh feed", find(list, 1).context_thresholds.warn == 0.6 and find(list, 2).context_thresholds.bad == 0.8)
	source[1].feed.updated_at, source[2].feed.context.thresholds = NOW - 90, { warn = 0.9, bad = 0.2 }
	local neutral = build(agents, source)
	check("stale, invalid and missing steps stay neutral", neutral.facts.context_warm == 0 and neutral.facts.context_hot == 0
		and find(neutral, 1).context_thresholds == nil and find(neutral, 2).context_thresholds == nil)
	check("the oldest idle agent's age", facts.oldest_idle_s == 5000, tostring(facts.oldest_idle_s))
	check("older omp and restartable", facts.outdated == 2 and facts.restartable == 1, string.format("%d %d", facts.outdated, facts.restartable))
	local typed = launch("18.1.0")
	typed.argv, typed.shell, typed.shell_cwd, typed.file = { "omp" }, 2, "/w", "/s/a\rb.jsonl"
	local blocked = build({ mk(1, "idle", NOW - 100, { project = "ledger", launch = typed, latest = "18.2.0" }) }, {}, { latest = "18.2.0" })
	check("an agent whose session name cannot be typed is outdated but not restartable", blocked.facts.outdated == 1 and blocked.facts.restartable == 0, string.format("%d %d", blocked.facts.outdated, blocked.facts.restartable))
	check("the newest omp", facts.latest == "18.2.0")
	check("distinct projects count the unknown project once", facts.projects == 3, tostring(facts.projects))
	check("the other window passes through", facts.others == others)

	local cold = build({ finished(1, NOW - 100, { cache = { last = NOW - 1000, ttl = 300, source = "rule" } }) })
	check("a cold queue head has no next_cold_s", cold.facts.next_cold_s == nil)
	local none = build({ mk(1, "working", NOW - 5) })
	check("no queue has no next_cold_s and no idle age", none.facts.next_cold_s == nil and none.facts.oldest_idle_s == nil and none.facts.projects == 1)
	local empty = build({})
	check("an empty list is a valid list", #empty.agents == 0 and empty.facts.counts.needs == 0 and empty.facts.projects == 0)
end

-- Two raw limits can share both meter labels but permit different restores.
do
	local Feed = require("../lib/feed")
	local Cold = require("../lib/cold")
	local function restore(window: number): (C.List, boolean)
		local feed = {
			updated_at = NOW, model = "provider/model",
			context = { tokens = 100000, window = window, percent = 50 },
			compaction = { id = "summary", method = "remote", reason = "idle", at = NOW - 50,
				before = 200000, after = 100000, goals = {}, user_since = 0, undo = "ok" },
		}
		local agent = mk(1, "idle", NOW - 100, { program = "omp", context = Feed.context(feed, NOW),
			cache = { last = NOW - 1000, ttl = 300, source = "rule" } })
		local list = build({ agent }, { [1] = tf({ feed = feed }) })
		local facts = assert(Cold.facts(list.agents[1], NOW, nil))
		for _, way in facts.here.ways do
			if way.id == "full" then return list, not way.off end
		end
		error("no full-context restore")
	end
	local small, fits_small = restore(199999)
	local large, fits_large = restore(200000)
	check("a full restore fits only the larger of two 200K windows", small.agents[1].context_total == "200K" and large.agents[1].context_total == "200K" and not fits_small and fits_large)
	check("the roster gets the new exact limit even when the meter is unchanged", WModel.key(small) ~= WModel.key(large))
end

-- The key: semantic changes only.
do
	local function scene(shift: number, change: string?): C.List
		local at = NOW + shift
		local cached = { last = NOW - 100, ttl = 300, source = "rule" }
		local reason: C.Reason = { kind = if change == "reason" then "offers" else "asks", source = "classifier", need = "Which one?" }
		local agents = {
			finished(1, if change == "since" then NOW - 90 else NOW - 100, {
				cache = cached,
				focused = change == "seen",
				looked = change == "seen",
				context = { value = if change == "context" then 0.8 else 0.5 },
			}),
			mk(2, "working", NOW - 50, { cache = cached }),
			mk(3, "idle", NOW - 5000),
		}
		return build(agents, { [1] = tf({ turn_at = NOW - 100, reason = reason, progress = { done = if change == "progress" then 3 else 2, total = 6 } }) }, nil, at)
	end
	local base = WModel.key(scene(0))
	local later = scene(30)
	check("the key ignores the clock", WModel.key(later) == base)
	check("the clock does move the list's own fields", later.at == NOW + 30 and (later.agents[1].cache :: C.Cache).left_s == 170 and later.facts.next_cold_s == 170 and later.facts.oldest_idle_s == 5030)
	check("the key changes on a tone change", WModel.key(scene(150)) ~= base)
	check("the key is steady inside a tone", WModel.key(scene(100)) == base)
	check("the key changes on a new reason", WModel.key(scene(0, "reason")) ~= base)
	check("the key changes on a new spell", WModel.key(scene(0, "since")) ~= base)
	check("the key changes when the agent is seen", WModel.key(scene(0, "seen")) ~= base)
	check("the key changes on new progress", WModel.key(scene(0, "progress")) ~= base)
	check("the key changes on a new context percentage", WModel.key(scene(0, "context")) ~= base)
	local steps = scene(0)
	steps.agents[1].context_thresholds = { warn = 0.23, bad = 0.61 }
	local custom_key = WModel.key(steps)
	check("the key changes when resolved steps arrive", custom_key ~= base)
	steps.agents[1].context_thresholds.warn = 0.24
	check("the key changes on a warning-step change alone", WModel.key(steps) ~= custom_key)
	custom_key = WModel.key(steps)
	steps.agents[1].context_thresholds.bad = 0.62
	check("the key changes on an error-step change alone", WModel.key(steps) ~= custom_key)
	-- The compaction sheet routes and marks by these (lib/compact_sheet.luau).
	custom_key = WModel.key(steps)
	steps.agents[1].compact_server = false
	check("the key changes when omp's server compaction answer changes alone", WModel.key(steps) ~= custom_key)
	custom_key = WModel.key(steps)
	steps.agents[1].compact_server, steps.agents[1].model_images = nil, false
	check("a switch from no server compaction to no image support updates the roster", WModel.key(steps) ~= custom_key)
	steps.agents[1].compact_server, steps.agents[1].model_images = false, nil
	steps.agents[1].cold_plan = { "smolscan" }
	check("the key changes when omp's cold step for the agent changes alone", WModel.key(steps) ~= custom_key)
	steps.agents[1].compact_server, steps.agents[1].cold_plan = nil, nil
	steps.agents[1].context_thresholds = nil
	check("the key changes when resolved steps disappear", WModel.key(steps) == base)
	local queued = build({ finished(1, NOW - 100) })
	local with_text = build({ finished(1, NOW - 100, { last_message = "changed" }) })
	check("the key changes on a new message", WModel.key(queued) ~= WModel.key(with_text))
	local dialog_a = build({ mk(1, "waiting_input", NOW - 100) }, { [1] = tf({ dialog = { question = "Q?", options = { "a" } } }) })
	local dialog_b = build({ mk(1, "waiting_input", NOW - 100) }, { [1] = tf({ dialog = { question = "Q?", options = { "b" } } }) })
	check("the key changes on a new dialog", WModel.key(dialog_a) ~= WModel.key(dialog_b))
	local loop_a = build({ finished(1, NOW - 100, { hands = { { to = 2, at = NOW - 30 } } }), mk(2, "working", NOW - 100) })
	local loop_b = build({ finished(1, NOW - 100), mk(2, "working", NOW - 100) })
	check("the key changes when a message joins a crew", WModel.key(loop_a) ~= WModel.key(loop_b))
end


do
	local function pair(): { simul.Agent }
		return {
			finished(1, NOW - 100, { hands = { { to = 2, at = NOW - 3 } } }),
			mk(2, "working", NOW - 2, { turn_started = NOW - 2 }),
		}
	end
	local facts = tf({ start_irc = { id = "notice", from = "412/Helper" } })
	local with_irc = build(pair(), { [2] = facts })
	local legacy = build(pair())
	check("window keeps IRC provenance and does not assign a sender pane",
		legacy.agents[2].prompt_sender == 1 and with_irc.agents[2].prompt_sender == nil
		and with_irc.agents[2].start_irc ~= nil and with_irc.agents[2].start_irc.from == "412/Helper"
		and WModel.key(with_irc) ~= WModel.key(legacy))
end

-- The places: the projects of the window's Tern sessions.
do
	local long = string.rep("g", 50)
	local places: { C.Place } = {
		{ name = "alpha", cwd = "/work/alpha", session = 4 },
		{ name = "beta", cwd = "/work/beta", session = 5 },
		{ name = "beta", cwd = "/work/beta-2", session = 6 },
		{ name = "", cwd = "/work/none", session = 7 },
		{ name = long, cwd = "/work/g", session = 8 },
		{ name = "deep", cwd = "/" .. string.rep("d", C.LIMIT.place_path), session = 9 },
	}
	local list = build({ mk(1, "idle", NOW - 100, { project = "alpha", cwd = "/work/alpha" }) }, nil, { places = places })
	local names: { string } = {}
	for _, place in list.places or {} do
		table.insert(names, place.name .. "@" .. tostring(place.session))
	end
	local cut = simul.clip(long, C.LIMIT.project)
	check(
		"places: an agent's project, a second of one name, an unnamed one and a too long path drop out; names are cut as an agent's are",
		table.concat(names, ",") == "beta@5," .. cut .. "@8",
		table.concat(names, ",")
	)
	check("places: each card counts as a project", list.facts.projects == 3, tostring(list.facts.projects))
	local many: { C.Place } = {}
	for i = 1, C.LIMIT.places + 5 do
		table.insert(many, { name = "p" .. i, cwd = "/work/p" .. i, session = i })
	end
	check("places: at most LIMIT.places", #(build({}, nil, { places = many }).places or {}) == C.LIMIT.places)
	local base = build({}, nil, { places = { { name = "a", cwd = "/a", session = 1 } } })
	local moved = build({}, nil, { places = { { name = "a", cwd = "/a", session = 2 } } })
	check("the key changes when a place comes, goes or moves to another session", WModel.key(base) ~= WModel.key(moved) and WModel.key(base) ~= WModel.key(build({})))
end

-- What a merge places from (Links.prepare) and the compaction sheet offers.
do
	local function one(extra: { [string]: any }): C.List return build({ mk(4, "idle", NOW - 50, extra) }) end
	local kept = find(require("../lib/model").read(one({ task = "r1", re_question = false })) :: C.List, 4)
	check("a stored list keeps the request a turn works on, so a merged list knows whom it reported to", kept.task == "r1" and kept.re_question == false)
	kept = find(require("../lib/model").read(one({ turn_id = "w1", from_read = true })) :: C.List, 4)
	check("and what names a turn whose start is out of reach", kept.turn_id == "w1" and kept.from_read == true)
	check("a new last message updates the list", WModel.key(one({ turn_id = "w1" })) ~= WModel.key(one({ turn_id = "w2" })))
	local function able(field: string, value: boolean): string
		local list = one({});
		(list.agents[1] :: any)[field] = value
		return WModel.key(list)
	end
	check("a change of Spotlight or of images alone updates the roster", able("spotlight", true) ~= able("spotlight", false) and able("model_images", true) ~= able("model_images", false))
end

-- The lists of several windows, merged (the `all_windows` setting).
do
	local function cached(deadline_in: number): { [string]: any }
		return { cache = { last = NOW + deadline_in - 3600, ttl = 3600, source = "exact" } }
	end
	local main = build({
		finished(1, NOW - 100, cached(2000)),
		mk(2, "working", NOW - 300),
		mk(3, "idle", NOW - 50),
	}, nil, { window = "main", gen = "g-main", others = { { window = "2", needs = 9, working = 0, idle = 0, bar = true }, { window = "3", needs = 1, working = 0, idle = 0, bar = false } } })
	local second = build({
		finished(11, NOW - 400, cached(300)),
		finished(12, NOW - 200, cached(1500)),
		mk(13, "working", NOW - 900),
		mk(14, "idle", NOW - 5000),
	}, nil, { window = "2", gen = "g-2" })
	local merged = WModel.merge(main, { second }, NOW)

	check("merge: no other list returns the list as it is", WModel.merge(main, {}, NOW) == main)
	check("merge: every agent of both windows is in the list", #merged.agents == 7)
	check("merge: an agent of another window names its window, one of this window has none", find(merged, 11).window == "2" and find(merged, 1).window == nil)
	check("merge: the lanes count again", merged.facts.counts.needs == 3 and merged.facts.counts.working == 2 and merged.facts.counts.idle == 2)
	check("merge: the counts add up to the agents", merged.facts.counts.needs + merged.facts.counts.working + merged.facts.counts.idle == #merged.agents)
	check("merge: the queue is ranked over both windows (the cache nearest its end first)", find(merged, 11).queue == 1 and find(merged, 12).queue == 2 and find(merged, 1).queue == 3)
	check("merge: the queue head's cache sets the time until the cache goes cold", merged.facts.next_cold_s ~= nil and merged.facts.next_cold_s > 250 and merged.facts.next_cold_s <= 300, tostring(merged.facts.next_cold_s))
	local last_working = 0
	for i, agent in merged.agents do
		if agent.state == "working" then
			last_working = i
		end
	end
	check("merge: working agents come before idle ones across windows", merged.agents[last_working + 1].state == "idle" and merged.agents[1].state == "working" and last_working == 2)
	check("merge: the window's own list is not changed", find(main, 1).queue == 1 and #main.agents == 3 and main.facts.counts.needs == 1)
	check("merge: the note of a merged window goes, that of another stays", #merged.facts.others == 1 and merged.facts.others[1].window == "3")
	check("merge: the facts of the other list add up", merged.facts.outdated == main.facts.outdated + second.facts.outdated)
	main.facts.commands, second.facts.commands = { "b-skill", "a-ext" }, { "c-prompt", "a-ext" }
	local all = WModel.merge(main, { second }, NOW).facts.commands
	check("merge: every window's commands in one sorted list", all ~= nil and table.concat(all, ",") == "a-ext,b-skill,c-prompt")
	second.facts.commands = nil
	local theirs = WModel.merge(main, { second }, NOW).facts.commands
	check("merge: a window without a catalog leaves the other's", theirs ~= nil and table.concat(theirs, ",") == "a-ext,b-skill")
	main.facts.commands = nil
	check("merge: no catalog anywhere is nil", WModel.merge(main, { second }, NOW).facts.commands == nil)
	local dup = build({ finished(1, NOW - 100) }, nil, { window = "2", gen = "g-2" })
	local once = WModel.merge(main, { dup }, NOW)
	check("merge: a pane two windows list stays that of the first", #once.agents == 3 and find(once, 1).window == nil)
	check("merge: the key of a merged list names the other window's agents", WModel.key(merged) ~= WModel.key(main))
	local before = WModel.key(merged)
	local moved = WModel.merge(main, { build({ finished(11, NOW - 400, cached(300)), finished(12, NOW - 200, cached(1500)), mk(13, "working", NOW - 900), mk(14, "idle", NOW - 5000) }, nil, { window = "2", gen = "g-2" }, NOW + 10) }, NOW + 10)
	check("merge: the clock alone does not change the key", WModel.key(moved) == before)
	-- A failed turn stays the reason over its message that nobody took.
	local sender = build({ finished(1, NOW - 90, { result = "failed" }) }, { [1] = tf({ turn_started = NOW - 200, turn_at = NOW - 90, stop = "error",
		handoffs = { { to = 2, at = NOW - 120, id = "m", expects_reply = true } } }) })
	local idle = build({ mk(2, "idle", NOW - 500) }, nil, { window = "2", gen = "g-2" })
	local failed = find(WModel.merge(sender, { idle }, NOW), 1)
	check("merge: failed stays over not taken", (failed.reason :: C.Reason).kind == "failed", (failed.reason :: C.Reason).kind)
	local pending = build({ finished(1, NOW - 30, { result = "failed" }), mk(2, "idle", NOW - 500) },
		{ [1] = tf({ turn_started = NOW - 100, turn_at = NOW - 30, stop = "error",
			handoffs = { { to = 2, at = NOW - 50, id = "m", expects_reply = true } } }) })
	local late = find(WModel.merge(pending, { build({}, nil, { window = "2", gen = "g-2" }) }, NOW + 10), 1)
	check("merge: a failure hidden while its message was pending wins at the end of grace",
		find(pending, 1).lane == "working" and late.lane == "needs" and late.reason ~= nil and late.reason.kind == "failed")
	-- A guessed session stays marked: the merge does not compare it.
	local marked = find(build({ mk(1, "idle", NOW - 90, { omp_session = "g", guessed = true }) }), 1)
	local read = require("../lib/model").read(build({ mk(1, "idle", NOW - 90, { omp_session = "g", guessed = true }) }))
	check("a row and its read keep the guessed mark", marked.guessed == true and read ~= nil and find(read, 1).guessed == true)
end

-- Classified requests: the card's reason carries them, and the queue weighs a
-- classified `asks` by its main request (decide, tell and sign in: 2; do and
-- wait: 3, as an offer). Only where the cache does not decide (all unknown).
do
	local function classified(kind: string, requests: { C.Request }?, source: string?): C.TurnFacts
		return tf({ turn_at = NOW - 100, reason = { kind = kind, source = source or "classifier", need = "Which one?", requests = requests } })
	end
	local decide: { C.Request } = { { quote = "Which one?", kind = "decide" } }
	local list = build({ finished(1, NOW - 100) }, { [1] = classified("asks", decide) })
	local reason = reason_of(list, 1)
	check("a classified reason keeps its requests", reason.requests ~= nil and #reason.requests == 1 and reason.requests[1].kind == "decide" and reason.requests[1].quote == "Which one?")
	check("a reason with no requests carries none", reason_of(build({ finished(1, NOW - 100) }, { [1] = classified("done") }), 1).requests == nil)
	local function queue_of(requests: { C.Request }?, kind: string?): number
		local agents = { finished(1, NOW - 100), finished(2, NOW - 100) }
		local facts = { [1] = classified(kind or "asks", requests), [2] = classified("asks", decide) }
		local got = build(agents, facts)
		return find(got, 1).queue :: number
	end
	-- Agent 2 asks for a decision (weight 2) and waits as long as agent 1.
	check("a request to decide, tell or sign in weighs as an ask: ties break by pane", queue_of(decide) == 1
		and queue_of({ { quote = "Tell me.", kind = "inform" } }) == 1 and queue_of({ { quote = "Sign in.", kind = "sign_in" } }) == 1)
	check("a request to do (check, run, change, use, contact) weighs as an offer: after a decision",
		queue_of({ { quote = "Run it.", kind = "run" } }) == 2 and queue_of({ { quote = "Look.", kind = "check" } }) == 2
		and queue_of({ { quote = "Edit.", kind = "change" } }) == 2 and queue_of({ { quote = "Open.", kind = "use" } }) == 2
		and queue_of({ { quote = "Ask Sam.", kind = "contact" } }) == 2)
	check("a request to wait weighs as an offer", queue_of({ { quote = "Hold on.", kind = "wait" } }) == 2)
	check("the main request decides: a decision after a step still weighs as an ask",
		queue_of({ { quote = "Run it.", kind = "run" }, { quote = "Which one?", kind = "decide" } }) == 1)
	check("a step before a wait is a step: the same weight", queue_of({ { quote = "Hold on.", kind = "wait" }, { quote = "Run it.", kind = "run" } }) == 2)
	check("a rules `asks` with no requests keeps its weight", queue_of(nil) == 1 and simul.queue_kind({ kind = "asks", source = "rules" }) == "asks")
	check("queue_kind: only a classified asks changes", simul.queue_kind({ kind = "done", source = "classifier" }) == "done"
		and simul.queue_kind({ kind = "awaits", source = "classifier" }) == "awaits"
		and simul.queue_kind({ kind = "asks", source = "classifier", requests = { { quote = "", kind = "run" } } }) == "offers"
		and simul.queue_kind(nil) == nil)
	-- Weight beats the wait: a decision that began later still comes first.
	local mixed = build({
		finished(1, NOW - 500),
		finished(2, NOW - 400),
		finished(3, NOW - 100),
		finished(4, NOW - 300),
		finished(5, NOW - 200),
	}, {
		[1] = classified("done"),
		[2] = classified("awaits"),
		[3] = classified("asks", decide),
		[4] = classified("asks", { { quote = "Run it.", kind = "run" } }),
		[5] = classified("asks", { { quote = "Sign in.", kind = "sign_in" } }),
	})
	check("the queue puts decisions before steps before waits before reports",
		find(mixed, 5).queue == 1 and find(mixed, 3).queue == 2 and find(mixed, 4).queue == 3 and find(mixed, 2).queue == 4 and find(mixed, 1).queue == 5,
		string.format("%s %s %s %s %s", tostring(find(mixed, 1).queue), tostring(find(mixed, 2).queue), tostring(find(mixed, 3).queue), tostring(find(mixed, 4).queue), tostring(find(mixed, 5).queue)))
end

-- The summary.
do
	local list = build({ finished(1, NOW - 100), mk(2, "working", NOW - 100), mk(3, "working", NOW - 100), mk(4, "idle", NOW - 100) })
	local summary = WModel.summary(list)
	check("the summary has the window's counts", summary.schema == C.SCHEMA and summary.window == "main" and summary.gen == "g1" and summary.at == NOW and summary.needs == 1 and summary.working == 2 and summary.idle == 1)
	check("the summary names no list revs: the window fills them after the store", summary.lists == nil)
end

-- After a compaction the context from before it stays cached until its old
-- deadline, but Simul restores it only behind omp's idle summary: only that
-- card keeps the window, with the summary's time for the line's mark. A
-- manual one 37 min before cold (user, 2026-11-17) leaves the card cold.
do
	local function compacted(reason: string): C.Cache
		local a = mk(1, "idle", NOW - 1500, { cache = { last = NOW - 2830, ttl = 3600, source = "measured", reset = "compaction" } })
		local feed = { updated_at = NOW, compaction = { id = "c1", method = "remote", reason = reason, at = NOW - 1470, before = 841234,
			after = 46588, goals = {}, user_since = 0, undo = "ok" } }
		return find(build({ a }, { [1] = tf({ feed = feed }) }), 1).cache :: C.Cache
	end
	local idle, manual = compacted("idle"), compacted("manual")
	check("behind omp's idle summary the full context stays cached until the old deadline, the summary's time kept",
		idle.tone == "cold" and idle.undo_until == NOW + 770 and idle.compacted_at == NOW - 1470)
	check("after a manual compaction the card is cold, with no undo window", manual.tone == "cold" and manual.undo_until == nil and manual.compacted_at == nil)
end

-- A draft postponed the summary from 600 seconds before cold to just 100.
do
	local Snooze = require("../lib/snooze")
	local deadline = NOW + 50
	local function returns(left: number, changed: number?): boolean
		local card = finished(1, deadline - 900, { program = "omp", dismissed = true, dismissed_at = deadline - left, dismissed_alert = "5",
			cache = { last = deadline - 1800, ttl = 1800, source = "rule", reset = "compaction" } })
		local feed = { updated_at = NOW, context = { tokens = 40000 }, idle_compaction = {
			enabled = true, threshold = 200000, timeout_s = 300, changed_at = changed },
			compaction = { id = "c1", method = "remote", reason = "idle", at = deadline - 100, before = 250000,
				after = 40000, goals = {}, user_since = 0, undo = "ok" } }
		local list = assert(require("../lib/model").read(build({ card }, { [1] = tf({ feed = feed }) })))
		return #Snooze.to_wake({ list = list, now = NOW, settings = { snooze_return = "back" } } :: any, {}) == 1
	end
	check("a dismissal with 500 seconds left stays done after a delayed idle write", not returns(500))
	check("Return still catches a dismissal before the planned wake, but not at it", returns(661) and not returns(660))
	check("a later settings change cannot establish the timer at dismissal", not returns(700, deadline - 650))
end

-- A change in the fresh feed's role overrides creates a new list.
do
	local function row(feed: { [string]: any }): C.Agent
		feed.updated_at = NOW
		return find(build({ mk(1, "idle", NOW - 100) }, { [1] = tf({ feed = feed }) }), 1)
	end
	local from_feed = row({ role_overrides = { default = "anthropic/claude-fable-5-2" } })
	check("the fresh feed's overrides pass through", from_feed.role_overrides ~= nil and from_feed.role_overrides.default == "anthropic/claude-fable-5-2")
	local none = row({ role_overrides = {} })
	check("an empty feed list means none", none.role_overrides ~= nil and next(none.role_overrides) == nil)
	check("unavailable settings leave overrides unknown", row({ role_overrides = nil }).role_overrides == nil)
	local function keyed(overrides: { [string]: string }?): string
		return WModel.key(build({ mk(1, "idle", NOW - 100) }, { [1] = tf({ feed = { updated_at = NOW, role_overrides = overrides } }) }))
	end
	check("the change key holds the overrides", keyed({ default = "a/b" }) ~= keyed({ default = "a/c" }) and keyed({}) ~= keyed(nil))
	local auto = row({ effort = "high", effort_configured = "auto" })
	check("and that its omp takes picks", row({ picks = true, pane = 1 }).picks == true and auto.picks == nil and row({ picks = true, pane = 2 }).picks == nil)
	check("effort_configured passes through beside effort", auto.effort_configured == "auto" and auto.effort == "high")
	local function by_setting(configured: string?): string
		return WModel.key(build({ mk(1, "idle", NOW - 100) }, { [1] = tf({ feed = { updated_at = NOW, effort = "high", effort_configured = configured } }) }))
	end
	check("the change key holds effort_configured", by_setting("auto") ~= by_setting("high"))
end

-- Released workers (CONTEXT.md): a lead whose turn did not end with a done
-- report keeps its worker, also once you dismiss or snooze it off the needs lane.
do
	local function crew(kind: string, extra: { [string]: any }): C.Agent
		local lead = { omp_session = "lead", turn_started = NOW - 150 }
		for key, value in extra do
			(lead :: any)[key] = value
		end
		local list = build({
			finished(1, NOW - 100, lead),
			mk(2, "idle", NOW - 200, { omp_session = "w1", reports_to = "parent",
				lineage = { parent_session = "lead", parent_pane = 1, reports_to = "parent", spawn_id = "x", at = 1 } }),
		}, { [1] = tf({ turn_at = NOW - 100, turn_started = NOW - 150, reason = { kind = kind, source = "classifier" } }) })
		return find(list, 2)
	end
	local ways: { [string]: { [string]: any } } = {
		dismissed = { dismissed = true, dismissed_at = NOW - 5 },
		snoozed = { dismissed = true, dismissed_at = NOW - 5, snoozed = true },
	}
	for way, extra in ways do
		local row = crew("asks", extra)
		check("a " .. way .. " lead with a question keeps its worker", row.released == nil and row.unreported == nil,
			"released " .. tostring(row.released))
		check("a " .. way .. " lead with a done report releases its worker", crew("done", extra).released == true)
	end
end

do
	local function text(cleared: string): string?
		return find(build({ finished(1, NOW - 60, { last_message = "The old reply." }) }, { [1] = tf({ cleared = cleared }) }), 1).text
	end
	check("after /clear the card takes no last message from Tern", text("") == nil, tostring(text("")))
	check("and shows the new turn's own text", text("Reading it.") == "Reading it.", tostring(text("Reading it.")))
end

-- A turn that ended while no window ran shows its question or failure and its
-- age, from the spell `simul.track` records at the first poll.
do
	local ended = NOW - 10000
	local function card(facts: C.TurnFacts): C.Agent
		local since = simul.track({}, { { pane = 1, state = "working" } }, ended - 60)
		since = simul.track(since, { { pane = 1, state = "idle", turn_at = ended } }, NOW)
		local spell = since["1"]
		return find(build({ mk(1, "idle", simul.state_began(spell.at, spell.from, spell.state, ended), { from = spell.from, program = "omp" }) }, { [1] = facts }), 1)
	end
	local asked = card(tf({ turn_at = ended, turn_started = ended - 65, reason = { kind = "asks", source = "classifier", need = "Ship it or wait?" } }))
	local reason = asked.reason :: C.Reason
	check("a turn ended unseen shows its question and age", reason.kind == "asks" and reason.need == "Ship it or wait?" and asked.since == ended,
		string.format("reason %s, age %d", reason.kind, NOW - asked.since))
	local failed = card(tf({ turn_at = ended, turn_started = ended - 65, stop = "error", error = "529 overloaded" }))
	check("a turn that failed unseen shows its failure", (failed.reason :: C.Reason).kind == "failed" and failed.failed ~= nil,
		(failed.reason :: C.Reason).kind)
end


-- The rows past LIMIT.background: what needs you and what works come first,
-- and the list says how many of each lane it left out.
do
	local rows: { C.Background } = {}
	for i = 1, C.LIMIT.background + 5 do
		table.insert(rows, { pane = 200 + i, window = "2", title = "t", project = "p", cwd = "/w", file = "/s" .. i .. ".jsonl",
			working = i == C.LIMIT.background + 4, needs = i == C.LIMIT.background + 5, since = NOW })
	end
	local list = build({ mk(1, "idle", NOW - 100) }, nil, { background = rows })
	local carried = list.background or {}
	check("a closed window's agent that needs you is never the one cut", carried[1].pane == 225 and carried[2].pane == 224 and carried[3].pane == 201,
		tostring(carried[1].pane))
	local more = list.background_more
	check("the list counts the rows it left out by lane", more ~= nil and more.idle == 5 and more.needs == 0 and more.working == 0)
	check("fewer rows than the limit leave none out", build({ mk(1, "idle", NOW - 100) }, nil, { background = { rows[1] } }).background_more == nil)
	local read = require("../lib/model").read(list)
	check("the count of left-out rows is read back", read ~= nil and read.background_more ~= nil and read.background_more.idle == 5)
end

-- A pane the merged list holds has no closed-window row beside it, and a lead
-- the merge finds at work loses the reason its own window placed.
do
	local own = build({ mk(1, "idle", NOW - 50) }, nil, { window = "main", gen = "g-main",
		background = { { pane = 11, window = "2", title = "t", project = "p", cwd = "/p", file = "/s.jsonl", working = true, needs = false, since = NOW - 50 },
			{ pane = 12, window = "2", title = "u", project = "p", cwd = "/p", file = "/u.jsonl", working = true, needs = false, since = NOW - 50 } } })
	local reopened = build({ mk(11, "working", NOW - 60) }, nil, { window = "2", gen = "g-2" })
	local left = WModel.merge(own, { reopened }, NOW).background or {}
	check("merge: a background row whose pane a window lists goes", #left == 1 and left[1].pane == 12)
	local lead = build({ finished(1, NOW - 90) }, { [1] = tf({ turn_started = NOW - 200, turn_at = NOW - 90,
		handoffs = { { to = 2, at = NOW - 120, id = "m", expects_reply = true } } }) })
	local alone = find(lead, 1)
	alone.lane, alone.reason = "needs", { kind = "unanswered", source = "signal" }
	local worker = build({ mk(2, "working", NOW - 100, { turn_started = NOW - 110, prompt_env = { id = "m", from_pane = 1, from_title = "x", expects_reply = true } }) },
		nil, { window = "2", gen = "g-2" })
	local merged = find(WModel.merge(lead, { worker }, NOW), 1)
	check("merge: a lead at work again keeps no link reason", merged.lane == "working" and merged.reason == nil and merged.turn_reason ~= "unanswered",
		merged.lane .. " " .. tostring(merged.reason and merged.reason.kind) .. " " .. tostring(merged.turn_reason))
end

T.done()
