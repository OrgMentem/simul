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
end

return Cases
