--!nonstrict
-- A card that the window's lists leave out for a moment and that comes back
-- as it was gets no landing (no banner, no lit entrance). After a Tern update
-- relaunched the window, its first lists left agents out, and each card in
-- the needs-you lane got its banner again (user, 2026-12-01).
local H = require("./focus_runtime")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok arrival return: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

-- A copy of `list` without the agents of `panes`.
local function without(list, panes)
	local out = copy(list)
	local kept = {}
	for _, agent in out.agents do
		if not panes[agent.pane] then table.insert(kept, agent) end
	end
	out.agents = kept
	return out
end

local function by_pane(list, pane)
	for _, agent in list.agents do
		if agent.pane == pane then return agent end
	end
	error("no agent " .. pane)
end

-- The panes with a landing, and the panes lit as they arrive.
local function landed(roster)
	local panes = {}
	for pane in roster.arrival.landed do table.insert(panes, pane) end
	table.sort(panes)
	return table.concat(panes, ",")
end

local function lit(roster)
	local panes = {}
	for pane in roster.arrived_at do table.insert(panes, pane) end
	table.sort(panes)
	return table.concat(panes, ",")
end

local function take(R, roster, list, ms)
	H.clock += ms
	R.adopt(roster, list, os.time())
end

function Cases.run(R)
	local roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	local full = copy(sample.list)
	full.at = os.time()
	take(R, roster, full, 0)
	check("the first list lands nothing", landed(roster) == "" and lit(roster) == "")

	-- The new window's first list leaves out two needs-you cards and a
	-- working agent; its next list has them again, and the working agent
	-- finished its turn meanwhile.
	take(R, roster, without(full, { [101] = true, [104] = true, [105] = true }), 1000)
	local back = copy(full)
	local finished = by_pane(back, 105)
	finished.lane, finished.state = "needs", "idle"
	take(R, roster, back, 3000)
	check("cards back in the needs-you lane as they left it get no landing", landed(roster) == "105", landed(roster))
	check("and no lit entrance; the agent that finished meanwhile gets both", lit(roster) == "105", lit(roster))

	-- 105's banner has not shown yet: a gap does not lose it.
	take(R, roster, without(back, { [105] = true }), 1000)
	take(R, roster, back, 1000)
	check("a card whose banner had not run lands again after a gap", roster.arrival.landed[105] == H.clock)

	-- 102 waited on one question when it dropped out and waits on another
	-- when it comes back, though no list saw its wait end (the same `since`).
	take(R, roster, without(back, { [102] = true }), 1000)
	local asked = copy(back)
	by_pane(asked, 102).dialog = { question = "Delete the old tag too?", options = { "yes", "no" } }
	take(R, roster, asked, 1000)
	check("a card back with another question lands", roster.arrival.landed[102] == H.clock)

	-- 101 comes back after a turn of its own that no list saw: the same
	-- `since`, a new turn start.
	take(R, roster, without(asked, { [101] = true }), 1000)
	local again = copy(asked)
	local turned = by_pane(again, 101)
	turned.turn_started = (turned.turn_started or 0) + 30
	take(R, roster, again, 1000)
	check("a card back after a new turn lands", roster.arrival.landed[101] == H.clock)

	-- 104 asks in a pane whose drawer the lists carry: back with the same ask
	-- it is the same card; back with a new ask of the same question (omp's
	-- drawer for it has a new id) it lands.
	local first = copy(again)
	by_pane(first, 104).dialog = { question = "Merge it?", options = { "yes", "no" }, tree = { id = "ask-1" } }
	take(R, roster, first, 1000)
	take(R, roster, without(first, { [104] = true }), 1000)
	take(R, roster, copy(first), 1000)
	check("a card back with the same ask gets no landing", roster.arrival.landed[104] == nil)
	take(R, roster, without(first, { [104] = true }), 1000)
	local second = copy(first)
	by_pane(second, 104).dialog = { question = "Merge it?", options = { "squash", "rebase" }, tree = { id = "ask-2" } }
	take(R, roster, second, 1000)
	check("a card back with a new ask of the same question lands", roster.arrival.landed[104] == H.clock)

	-- A card left out for longer than a minute lands when it comes back,
	-- with no list in between.
	take(R, roster, without(second, { [103] = true }), 1000)
	take(R, roster, second, 61000)
	check("a card left out for over a minute lands again", roster.arrival.landed[103] == H.clock)

	Cases.restart(R)
end

-- "Restart idle agents that run an older omp" restarts an omp that is its
-- pane's own program in a new pane (lib/restart.luau DIRECT): the new pane
-- shows while the old one still does, the old one goes, and once the restart
-- ends the new pane takes the old pane's spell. The cards stay as they were:
-- no landing, no lit entrance, no count pop (user, 2026-12-12).
function Cases.restart(R)
	local Moves = require("../../lib/moves")
	local roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	local full = copy(sample.list)
	full.at = os.time()
	take(R, roster, full, 0)
	local began = os.time()
	H.values.restarts = { ["101"] = { began = began, split = true }, ["108"] = { began = began, split = true } }

	-- Omp starts in pane 201 for 101 (needs you) and in 208 for 108 (idle).
	local split = copy(full)
	for old, new in { [101] = 201, [108] = 208 } do
		local fresh = copy(by_pane(full, old))
		fresh.pane, fresh.lane, fresh.state, fresh.since, fresh.reason = new, "idle", "idle", os.time(), nil
		table.insert(split.agents, fresh)
	end
	take(R, roster, split, 1000)
	check("a pane that comes while a restart runs lands nothing", landed(roster) == "" and lit(roster) == "", landed(roster))
	check("and its lane's count does not pop", roster.bumped_at.idle == nil)

	-- omp's start shows 201 working for a moment before the restart records
	-- its move: the card still comes back quietly below.
	local starting = copy(split)
	local s201 = by_pane(starting, 201)
	s201.lane, s201.state = "working", "working"
	take(R, roster, starting, 300)
	take(R, roster, split, 300)

	-- Meanwhile 107 (working) ends its turn: a real arrival.
	local ended = copy(split)
	local turn = by_pane(ended, 107)
	turn.lane, turn.since = "needs", os.time() + 1
	take(R, roster, ended, 500)
	check("a turn that ends while a restart runs still lands", roster.arrival.landed[107] == H.clock)
	split = ended

	-- The old panes close; the restarts end and move each agent's spell.
	local closed = without(split, { [101] = true, [108] = true })
	take(R, roster, closed, 1000)
	H.values.restarts = { ["101"] = { began = began, done = os.time(), split = true }, ["201"] = { began = began, from = 101, split = true },
		["108"] = { began = began, done = os.time(), split = true }, ["208"] = { began = began, from = 108, split = true } }
	H.values[Moves.KEY] = Moves.record(Moves.record(nil, 101, 201, os.time(), nil), 108, 208, os.time(), nil)
	local moved = copy(closed)
	local card, was = by_pane(moved, 201), by_pane(full, 101)
	card.lane, card.since, card.reason = "needs", was.since, copy(was.reason)
	local popped = roster.bumped_at.needs
	take(R, roster, moved, 1000)
	check("the moved card back in the needs-you lane lands nothing", roster.arrival.landed[201] == nil and roster.arrived_at[201] == nil, landed(roster))
	check("and the needs-you count does not pop", roster.bumped_at.needs == popped)
	H.values.restarts = nil

	-- A turn after the restart is a new arrival.
	local busy = copy(moved)
	local working = by_pane(busy, 201)
	working.lane, working.state, working.reason = "working", "working", nil
	take(R, roster, busy, 1000)
	local done = copy(moved)
	by_pane(done, 201).since = os.time() + 5
	take(R, roster, done, 1000)
	check("the moved agent's next turn lands", roster.arrival.landed[201] == H.clock and roster.bumped_at.needs == H.clock)

	-- 208 (moved from the idle lane) works and comes back to idle within a
	-- minute: its own moves pop their counts.
	local prompted = copy(done)
	local w = by_pane(prompted, 208)
	w.lane, w.state = "working", "working"
	take(R, roster, prompted, 1000)
	check("the moved agent's own move to working pops", roster.bumped_at.working == H.clock)
	take(R, roster, done, 1000)
	check("and its way back to idle pops too (its old pane was idle)", roster.bumped_at.idle == H.clock)

	-- A restart in the same pane (`split` unset) is no reason to hold back a
	-- new pane.
	H.values.restarts = { ["103"] = { began = os.time() } }
	local started = copy(done)
	local new = copy(by_pane(full, 104))
	new.pane, new.since = 301, os.time()
	table.insert(started.agents, new)
	take(R, roster, started, 1000)
	check("a new agent outside a restart in a new pane lands", roster.arrival.landed[301] == H.clock and roster.bumped_at.needs == H.clock)
	H.values.restarts = nil

	-- A move older than a restart takes counts no more: a new agent in that
	-- pane id lands.
	local stale = copy(started)
	H.values[Moves.KEY] = Moves.record(nil, 109, 302, os.time() - 600, nil)
	local reused = copy(by_pane(full, 104))
	reused.pane, reused.since = 302, os.time()
	table.insert(stale.agents, reused)
	take(R, roster, stale, 1000)
	check("a pane an old move named lands as new", roster.arrival.landed[302] == H.clock)

	Cases.counts(R)
end

-- A lane count pop with a card that comes back to the lane in the same list:
-- other cards that raise the count still pop it.
function Cases.counts(R)
	local roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	roster.settings.all_windows = true
	local full = copy(sample.list)
	full.at = os.time()
	full.background = {}
	local member = by_pane(full, 109)
	member.crew, member.hidden_in_crew = 108, true
	take(R, roster, full, 0)
	-- 108 (idle) drops out of one list and comes back in the next.
	take(R, roster, without(full, { [108] = true }), 1000)
	local function back_with(change)
		local list = copy(full)
		change(list)
		take(R, roster, list, 1000)
	end
	back_with(function() end)
	check("a card back in its lane alone does not pop it", roster.bumped_at.idle == nil)
	take(R, roster, without(full, { [108] = true }), 1000)
	back_with(function(list) table.insert(list.background, { needs = false, working = false }) end)
	check("a closed window's row in the same list pops the lane", roster.bumped_at.idle == H.clock)
	roster.bumped_at.idle = nil
	take(R, roster, without(full, { [108] = true }), 1000)
	back_with(function(list) by_pane(list, 109).hidden_in_crew = nil end)
	check("a crew that comes apart in the same list pops the lane", roster.bumped_at.idle == H.clock)

	Cases.renewal(R)
end

-- A renewal of Tern's session daemon starts the roster again with nothing
-- remembered, and the window's lists of that moment leave out the idle panes
-- the renewal shows as exited (user, 2026-12-14: "i just updated the daemon
-- and all the cards gave banners again"). The cards come back quietly; a
-- turn that ends after the roster began still lands.
function Cases.renewal(R)
	local roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	local full = copy(sample.list)
	full.at = os.time()
	take(R, roster, without(full, { [101] = true, [103] = true, [104] = true, [108] = true }), 0)
	local ended = copy(full)
	local turn = by_pane(ended, 107)
	turn.lane, turn.since = "needs", os.time() + 1
	take(R, roster, ended, 3000)
	check("cards back after a daemon renewal get no landing", landed(roster) == "107", landed(roster))
	check("nor a lit entrance", lit(roster) == "107", lit(roster))
	check("and their idle lane does not pop", roster.bumped_at.idle == nil)

	-- A minute after the roster's first list, a card no list showed lands.
	local later = R.init(H.cx, nil)
	later.ui.view, later.ui.lane = "agents", "needs"
	local partial = without(full, { [103] = true })
	take(R, later, partial, 0)
	take(R, later, copy(partial), 61000)
	take(R, later, copy(full), 1000)
	check("a minute on, a card no list of the roster showed lands", later.arrival.landed[103] == H.clock, landed(later))
end

return Cases
