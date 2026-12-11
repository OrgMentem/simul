--!nonstrict
-- The open card stays with its agent when the agent changes lane by itself
-- (a message from another agent wakes it, its turn ends while you watch it):
-- the card goes along to the new lane. Only a move that Simul's own act on
-- the card caused a moment before hands the open card on to the nearest card
-- of its old lane (user, 2026-12-11: "i just ... saw a banner for the psyc102
-- session, tapped it, went to that card, and when reading i was yanked to the
-- top card"; an IRC message had started that agent's next turn).
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local OpenHold = require("../../lib/open_hold")
local Fake = require("./fake_ui")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok open follow: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function by_pane(list, pane)
	for _, agent in list.agents do
		if agent.pane == pane then return agent end
	end
	error("no agent " .. pane)
end

-- `list` with agent `pane` in `lane` and `state`, from now.
local function moved(list, pane, lane, state)
	local out = copy(list)
	local agent = by_pane(out, pane)
	agent.lane, agent.state, agent.since = lane, state, os.time()
	return out
end

local function take(R, roster, list, ms)
	H.clock += ms
	R.adopt(roster, list, os.time())
end

local function fresh(R)
	local roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	local list = copy(sample.list)
	list.at = os.time()
	take(R, roster, list, 0)
	return roster, list
end

local function where(roster)
	return tostring(roster.ui.lane) .. ":" .. tostring(roster.ui.open)
end

function Cases.run(R)
	-- A tap opens a needs-you card (the banner's tap is `head=<pane>`), and
	-- a message from another agent starts its next turn while you read it.
	local roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	check("the tap opens the card", where(roster) == "needs:101", where(roster))
	take(R, roster, moved(list, 101, "working", "working"), 12000)
	check("a card whose agent starts work by itself stays open in the working lane", where(roster) == "working:101", where(roster))
	check("its old lane's cursor goes to the nearest card", roster.ui.cursor.needs == 104, tostring(roster.ui.cursor.needs))

	-- You watch a working card, and its turn ends: it goes to needs you,
	-- and the card goes with it rather than to another working agent.
	roster, list = fresh(R)
	R.perform(roster, "head", "105", nil, nil)
	check("the tap opens the working card", where(roster) == "working:105", where(roster))
	take(R, roster, moved(list, 105, "needs", "idle"), 30000)
	check("a card whose turn ends stays open in needs you", where(roster) == "needs:105", where(roster))

	-- Your own send to an idle card starts the agent's turn: the open card
	-- hands on in its lane, as before.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	check("the tap opens the idle card", where(roster) == "idle:108", where(roster))
	R.send(roster, 108, "Check the backups again", nil)
	local record = roster.outbox[#roster.outbox]
	check("the send is in the outbox", record ~= nil and record.act == "send" and record.pane == 108)
	local after_send = moved(list, 108, "working", "working")
	take(R, roster, after_send, 2000)
	check("a move your own act caused hands the open card on", roster.ui.lane == "idle" and roster.ui.open ~= nil and roster.ui.open ~= 108, where(roster))
	check("the working lane's cursor lands on the card", roster.ui.cursor.working == 108, tostring(roster.ui.cursor.working))
	R.perform(roster, "lane", "working", nil, nil)
	check("the lane toggle opens the card", where(roster) == "working:108", where(roster))

	-- The same send with more text in its draft: you are still writing to
	-- the agent, so the card goes along.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	R.send(roster, 108, "Check the backups again", nil)
	roster.ui.editing = nil
	roster.ui.drafts["108"] = { pane = 108, buf = { text = "and the logs" } }
	take(R, roster, moved(list, 108, "working", "working"), 2000)
	check("a draft with text takes the card along", where(roster) == "working:108", where(roster))

	-- You tap while the agent moves by itself: the card holds in its lane
	-- with its chip; the chip follows it.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	H.clock += 2000
	roster.open_hold.input_at = H.clock -- a tap, as the block's hooks note it
	local woke = moved(list, 101, "working", "working")
	local copy_list, held = OpenHold.hold(roster, woke, "k1", H.clock)
	check("a move while you tap holds the card", held and by_pane(copy_list, 101).lane == "needs")
	R.adopt(roster, copy_list, os.time())
	check("the held card stays open in its lane", where(roster) == "needs:101", where(roster))
	local shown = OpenHold.view(roster.open_hold)
	check("its chip names the new lane", shown ~= nil and shown.pane == 101 and shown.to == "working")
	local chip = Fake.by_class(R.render(roster, R.ctx(roster)), "ar-of")[1]
	check("the held card shows its chip", chip ~= nil and Fake.text(chip) == "Now Working" and Fake.act(chip) == "open-follow", if chip then Fake.text(chip) .. " " .. tostring(Fake.act(chip)) else "none")
	R.perform(roster, "open-follow", nil, nil, nil)
	check("the chip follows the card", where(roster) == "working:101", where(roster))
	check("the hold ends", OpenHold.view(roster.open_hold) == nil)

	-- The lane toggle over a held card lands on it.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	H.clock += 2000
	roster.open_hold.input_at = H.clock -- a tap, as the block's hooks note it
	R.adopt(roster, (OpenHold.hold(roster, moved(list, 101, "working", "working"), "k1", H.clock)), os.time())
	R.perform(roster, "lane", "working", nil, nil)
	check("the lane toggle over a held card opens it", where(roster) == "working:101", where(roster))
	check("its old lane's cursor goes to the nearest card", roster.ui.cursor.needs == 104, tostring(roster.ui.cursor.needs))
	-- The lane switch is not an act on the agent: its turn ends soon after,
	-- and the card goes along again.
	take(R, roster, moved(list, 101, "needs", "idle"), 3000)
	check("a move soon after the lane switch takes the card along", where(roster) == "needs:101", where(roster))

	-- Any other act on a held card ends the hold: the card goes along,
	-- and the act goes, so you see the agent as it is first.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	H.clock += 2000
	roster.open_hold.input_at = H.clock
	R.adopt(roster, (OpenHold.hold(roster, moved(list, 101, "working", "working"), "k1", H.clock)), os.time())
	R.perform(roster, "row-note", nil, nil, nil)
	check("another act ends the hold and the card goes along", where(roster) == "working:101" and OpenHold.view(roster.open_hold) == nil, where(roster))

	-- Which acts were meant for the held record and go.
	check("a key that acts on the open card goes", OpenHold.stale(101, "quick", nil))
	check("a button that names the held card goes", OpenHold.stale(101, "quick", "101:2"))
	check("a button of another card runs", not OpenHold.stale(101, "quick", "104:2"))
	check("a name that starts with digits is not a card", not OpenHold.stale(42, "fc-sphere", "42-work"))
	check("a view key runs", not OpenHold.stale(101, "view-projects", nil))

	-- An idle card that an agent's message wakes shows the chip too.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	H.clock += 2000
	roster.open_hold.input_at = H.clock
	R.adopt(roster, (OpenHold.hold(roster, moved(list, 108, "working", "working"), "k1", H.clock)), os.time())
	local idle_chip = Fake.by_class(R.render(roster, R.ctx(roster)), "ar-of")[1]
	check("a held idle card shows its chip", where(roster) == "idle:108" and idle_chip ~= nil, where(roster))

	-- You stop tapping: the hold ends and the card goes along.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	H.clock += 2000
	roster.open_hold.input_at = H.clock -- a tap, as the block's hooks note it
	woke = moved(list, 101, "working", "working")
	R.adopt(roster, (OpenHold.hold(roster, woke, "k1", H.clock)), os.time())
	H.clock += C.TIME.open_hold_quiet_ms
	local real
	real, held = OpenHold.hold(roster, woke, "k1", H.clock)
	check("a quiet thumb ends the hold", not held)
	R.adopt(roster, real, os.time())
	check("the card then goes along", where(roster) == "working:101", where(roster))

	-- The same send long before the move: the agent moved by itself.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	R.send(roster, 108, "Check the backups again", nil)
	take(R, roster, list, C.TIME.own_move_ms + 1000)
	take(R, roster, moved(list, 108, "working", "working"), 1000)
	check("a move long after your act stays with the card", where(roster) == "working:108", where(roster))

	-- Leave crew on the only worker that needs you on an open crew card:
	-- the choice goes to kv, not the outbox, and the next poll puts the crew
	-- back in its working lead's lane. Your act moved it: the card hands on.
	roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	local crew = copy(sample.list)
	crew.at = os.time()
	local lead, worker = by_pane(crew, 105), by_pane(crew, 101)
	lead.own_lane, lead.lane, lead.crew = "working", "needs", 105
	worker.crew, worker.hidden_in_crew, worker.omp_session = 105, true, "worker-101"
	worker.lineage = { parent_session = "lead-105", parent_pane = 105, reports_to = "parent", spawn_id = "s1", at = os.time() - 60 }
	crew.crews = { { root = 105, members = { 105, 101 }, needs = { 101 }, lane = "needs", edges = { { from = 105, to = 101, at = os.time() - 60, awaits = true } } } }
	take(R, roster, crew, 0)
	R.perform(roster, "head", "105", nil, nil)
	check("the tap opens the crew card", where(roster) == "needs:105", where(roster))
	R.perform(roster, "crew-leave", "101", nil, nil)
	check("the leave is saved", H.values[C.report_key("worker-101")] ~= nil)
	local apart = copy(crew)
	apart.crews = nil
	local lead_now, worker_now = by_pane(apart, 105), by_pane(apart, 101)
	lead_now.lane, lead_now.own_lane, lead_now.crew = "working", nil, nil
	worker_now.crew, worker_now.hidden_in_crew = nil, nil
	take(R, roster, apart, 2000)
	check("leaving a crew hands the open crew card on", roster.ui.lane == "needs" and roster.ui.open ~= nil and roster.ui.open ~= 105, where(roster))

	-- A dismissed card still hands on: you sent it away.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	local gone = moved(list, 101, "idle", "idle")
	by_pane(gone, 101).dismissed = true
	take(R, roster, gone, C.TIME.own_move_ms + 1000)
	check("a dismissed card hands the open card on", roster.ui.lane == "needs" and roster.ui.open == 104, where(roster))
end

return Cases
