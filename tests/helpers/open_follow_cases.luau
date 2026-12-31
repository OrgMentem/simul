--!nonstrict
-- The open card stays with its agent when the agent changes lane by itself
-- (a message from another agent wakes it, its turn ends while you watch it):
-- the card goes along to the new lane. A move that Simul's own act on the
-- card caused hands the open card on to the nearest card of its old lane,
-- and the new lane's cursor lands on the agent (user, 2026-12-11: "when
-- reading i was yanked to the top card"; 2026-12-13: "a user prompt to a
-- needs you card should never follow the card to working ... and a working
-- card should not remain in the needs you lane").
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Model = require("../../lib/model")
local OwnMoves = require("../../lib/own_moves")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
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

local function fresh(R, list)
	local roster = R.init(H.cx, nil)
	roster.ui.view, roster.ui.lane = "agents", "needs"
	list = list or copy(sample.list)
	list.at = os.time()
	take(R, roster, list, 0)
	return roster, list
end

local function where(roster)
	return tostring(roster.ui.lane) .. ":" .. tostring(roster.ui.open)
end

local function type_into(roster, pane, text)
	local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, pane), os.time())
	TextEdit.set(draft.buf, text)
	return draft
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

	-- A steer to the working card moves nothing: its turn ends later, by
	-- itself, and the card goes along.
	roster, list = fresh(R)
	R.perform(roster, "head", "105", nil, nil)
	R.send(roster, 105, "Also check the logs", "steer")
	check("the steer is in the outbox", roster.outbox[#roster.outbox].act == "send")
	take(R, roster, moved(list, 105, "needs", "idle"), 2000)
	check("a steer does not count as a move of the working card", where(roster) == "needs:105", where(roster))

	-- A reply to a needs-you card folds it at the send; when the list moves
	-- the agent, the working lane's cursor lands on it.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	R.send(roster, 101, "Yes, go ahead", nil)
	check("a reply hands the open card on at once", where(roster) == "needs:104", where(roster))
	take(R, roster, moved(list, 101, "working", "working"), 2000)
	check("the card stays on the next needs-you card", where(roster) == "needs:104", where(roster))
	check("the working lane's cursor lands on the folded card", roster.ui.cursor.working == 101, tostring(roster.ui.cursor.working))

	-- The card you answered takes no slot while the next one rolls in: its
	-- header would hold that card down, then let it jump.
	do
		local Fake = require("./fake_ui")
		local function drawn(r, pane)
			return Fake.by_key(H.block.view(r, H.cx).main, "a" .. pane) ~= nil
		end
		local function reply()
			local r = fresh(R)
			R.perform(r, "head", "101", nil, nil)
			H.block.view(r, H.cx)
			R.send(r, 101, "Yes, go ahead", nil)
			return r, r.outbox[#r.outbox].id
		end
		local r, id = reply()
		check("an answered card leaves the lane in the draw that opens the next", not drawn(r, 101) and drawn(r, 104), where(r))
		R.absorb(r, id, { status = "sent" })
		check("it stays out until the list moves it", not drawn(r, 101))
		H.clock += 4100
		check("a list that never moves it brings it back", drawn(r, 101))

		r, id = reply()
		H.block.view(r, H.cx)
		R.absorb(r, id, { status = "failed", detail = "no pane" })
		check("a failed reply draws and opens its card again", drawn(r, 101) and where(r) == "needs:101", where(r))

		r, id = reply()
		H.block.view(r, H.cx)
		r.ui.editing = 104
		R.absorb(r, id, { status = "failed", detail = "no pane" })
		check("its card shows again beside the one you type in", drawn(r, 101) and where(r) == "needs:104", where(r))
		r.ui.editing = nil

		r = reply()
		H.block.view(r, H.cx)
		R.select(r, 101)
		check("a card opened again while its reply waits shows", drawn(r, 101) and where(r) == "needs:101", where(r))
	end

	-- The last card in Needs you keeps a position, not a shortcut target.
	do
		local function fold()
			local scene = copy(sample.list)
			local only, other = by_pane(scene, 101), by_pane(scene, 108)
			only.omp = other.omp
			scene.agents = { only, other }
			local r = fresh(R, scene)
			r.settings.actions = {
				{ label = "first", prompt = "First reply", when = { "turn" } },
				{ label = "second", prompt = "Second reply", when = { "turn" } },
			}
			R.select(r, 101)
			H.block.key(r, { name = "1", ctrl = true }, H.cx)
			local sent = r.ui.drafts["101"]
			check("a quick reply folds the only card but keeps its place", sent ~= nil and sent.state == "sending"
				and r.leaving_at[101] ~= nil and r.ui.open == nil and r.ui.cursor.needs == 101, where(r))
			return r, sent.id, scene
		end
		local function restart_hint(r)
			for _, row in require("../../lib/v_dock").valid(R.ctx(r)) do
				if row.act == "restart" or row.act == "sheet-restart" then return true end
			end
			return false
		end
		local r = fold()
		check("the dock offers neither restart on a folded cursor", not restart_hint(r))
		H.block.key(r, { name = "x", text = "x" }, H.cx)
		check("x cannot close a folded card", not require("../../lib/close_undo").held(r, 101) and r.ui.sheet == nil)
		H.block.key(r, { name = "r", text = "r" }, H.cx)
		local restarted = false
		for _, out in r.outbox do
			if out.act == "restart" then restarted = true end
		end
		check("r cannot restart a folded agent or open the global review", not restarted and r.ui.sheet == nil)
		R.perform(r, "lane", "working")
		H.clock += 1000
		check("with no cursor the dock still offers the global review", restart_hint(r))
		H.block.key(r, { name = "r", text = "r" }, H.cx)
		check("r with no cursor still reviews older agents", r.ui.sheet ~= nil and r.ui.sheet.kind == "restart" and r.ui.sheet.pane == nil)

		local again, id, scene = fold()
		H.block.event(again, { ev = "action", act = "lane", value = "idle" }, H.cx)
		check("another lane opens its card", where(again) == "idle:108", where(again))
		H.block.event(again, { ev = "action", act = "lane", value = "needs" }, H.cx)
		check("a lane with only a folded card closes the previous card", where(again) == "needs:nil", where(again))
		R.absorb(again, id, { status = "failed", detail = "no pane" })
		take(R, again, copy(scene), 1000)
		check("repair restores the cursor without leaving a different card open", again.ui.cursor.needs == 101 and again.ui.open == nil)
		H.block.key(again, { name = "2", ctrl = true }, H.cx)
		local retried = again.ui.drafts["101"]
		check("the restored cursor takes the current second reply", retried.id ~= id and retried.sent_text == "Second reply"
			and retried.state == "sending")
	end

	-- Find and the project's Agents line both pick the first visible match.
	do
		local function answered()
			local r = fresh(R)
			R.select(r, 101)
			R.send(r, 101, "Go ahead")
			return r
		end
		local r = answered()
		R.perform(r, "search")
		TextEdit.set(require("../../lib/search").buffer(r.ui), "ledger-app")
		R.refilter(r)
		H.block.key(r, { name = "enter" }, H.cx)
		check("Find skips the folded first match", where(r) == "needs:103" and r.ui.cursor.needs == 103, where(r))
		H.block.event(r, { ev = "action", act = "head", value = "104" }, H.cx)
		check("a late header tap cannot select a card outside Find", where(r) == "needs:103", where(r))
		H.block.event(r, { ev = "action", act = "sheet-close", value = "104" }, H.cx)
		H.block.event(r, { ev = "action", act = "restart", value = "108" }, H.cx)
		check("late menu taps cannot close or restart agents outside Find", not require("../../lib/close_undo").held(r, 104)
			and r.ui.sheet == nil and where(r) == "needs:103")
		for _, out in r.outbox do assert(out.act ~= "restart", "a filtered-out agent restarted") end

		r = answered()
		R.perform(r, "view-projects")
		R.perform(r, "agent-needs", by_pane(r.list, 101).cwd)
		check("the project skips the folded first match", where(r) == "needs:103" and r.ui.cursor.needs == 103, where(r))
	end

	-- Two workers in one project. Its Agents line must neither take back a
	-- close nor keep showing a worker when the lead's project was chosen.
	do
		local Close = require("../../lib/close_undo")
		local scene = copy(sample.list)
		local lead, first, next_worker = by_pane(scene, 104), by_pane(scene, 101), by_pane(scene, 103)
		lead.crew, first.crew, next_worker.crew = 104, 104, 104
		first.hidden_in_crew, next_worker.hidden_in_crew = true, true
		first.omp = by_pane(scene, 108).omp
		scene.crews = { { root = 104, members = { 104, 101, 103 }, needs = { 104, 101, 103 }, lane = "needs", edges = {} } }
		local r = fresh(R, scene)
		R.select(r, 101)
		H.block.key(r, { name = "x", text = "x" }, H.cx)
		check("x holds only the selected tab", Close.held(r, 101) and r.ui.sheet == nil)
		R.perform(r, "view-projects")
		H.block.event(r, { ev = "action", act = "restart", value = "101" }, H.cx)
		for _, out in r.outbox do assert(out.act ~= "restart", "a worker waiting for undo restarted") end
		R.perform(r, "agent-needs", first.cwd)
		check("the project opens the other worker without undoing the close", Close.held(r, 101) and C.open_pane(r.ui) == 103)
		H.block.event(r, { ev = "action", act = "crew-pick", value = "104:101" }, H.cx)
		check("a late tap on a tab waiting for undo leaves the other worker selected", C.open_pane(r.ui) == 103)
		R.perform(r, "view-projects")
		R.perform(r, "agent-needs", lead.cwd)
		check("the lead's project opens the lead's tab", C.open_pane(r.ui) == 104)
		H.block.key(r, { name = "u", text = "u" }, H.cx)
		check("undo restores the closed tab and its selection", not Close.held(r, 101) and C.open_pane(r.ui) == 101 and r.ui.cursor.needs == 104)
	end

	-- A recent card can take a close back only during the undo time.
	do
		local Close = require("../../lib/close_undo")
		local r = fresh(R)
		R.select(r, 101)
		local timers = H.timers
		H.timers = {}
		R.perform(r, "sheet-close", "104")
		H.clock += Close.MS
		for _, timer in table.clone(H.timers) do
			if timer.ms == Close.MS then timer.fn() end
		end
		H.timers = timers
		local last = r.outbox[#r.outbox]
		assert(last ~= nil and last.act == "close" and last.pane == 104, "the close did not go")
		R.perform(r, "row-open", "104")
		check("a recent card whose close went cannot replace the open card", where(r) == "needs:101" and r.ui.cursor.needs == 101)
	end

	-- Your own send to an idle card starts the agent's turn: the open card
	-- hands on in its lane.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	check("the tap opens the idle card", where(roster) == "idle:108", where(roster))
	R.send(roster, 108, "Check the backups again", nil)
	local record = roster.outbox[#roster.outbox]
	check("the send is in the outbox", record ~= nil and record.act == "send" and record.pane == 108)
	take(R, roster, moved(list, 108, "working", "working"), 2000)
	check("a move your own act caused hands the open card on", roster.ui.lane == "idle" and roster.ui.open ~= nil and roster.ui.open ~= 108, where(roster))
	check("the working lane's cursor lands on the card", roster.ui.cursor.working == 108, tostring(roster.ui.cursor.working))
	R.perform(roster, "lane", "working", nil, nil)
	check("the lane toggle opens the card", where(roster) == "working:108", where(roster))
	-- The note held for that move: the turn ends by itself, and the card
	-- goes along.
	take(R, roster, moved(list, 108, "needs", "idle"), 5000)
	check("its next move by itself takes the card along", where(roster) == "needs:108", where(roster))

	-- The same send on the lane's last card: the card does not follow.
	local alone = copy(sample.list)
	local kept = {}
	for _, agent in alone.agents do
		if agent.lane ~= "idle" or agent.pane == 108 then table.insert(kept, agent) end
	end
	alone.agents = kept
	roster, list = fresh(R, alone)
	R.perform(roster, "head", "108", nil, nil)
	R.send(roster, 108, "Check the backups again", nil)
	take(R, roster, moved(list, 108, "working", "working"), 2000)
	check("your send to a lane's last card closes the card there", where(roster) == "idle:nil", where(roster))
	check("and the lane toggle lands on it", roster.ui.cursor.working == 108, tostring(roster.ui.cursor.working))

	-- Text left in the closed field after the send: the card hands on.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	R.send(roster, 108, "Check the backups again", nil)
	type_into(roster, 108, "and the logs")
	take(R, roster, moved(list, 108, "working", "working"), 2000)
	check("a draft in a closed field does not take the card along", roster.ui.lane == "idle" and roster.ui.open ~= 108, where(roster))

	-- You type in the open field when the move comes: the card goes along.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	R.send(roster, 108, "Check the backups again", nil)
	type_into(roster, 108, "and the logs")
	roster.ui.editing = 108
	take(R, roster, moved(list, 108, "working", "working"), 2000)
	check("an open field takes the card along", where(roster) == "working:108", where(roster))

	-- You interrupt the working card: the next working card opens.
	roster, list = fresh(R)
	R.perform(roster, "head", "105", nil, nil)
	R.perform(roster, "interrupt", "105", nil, nil)
	record = roster.outbox[#roster.outbox]
	check("the interrupt is in the outbox", record ~= nil and record.act == "interrupt" and record.pane == 105, if record then record.act else "none")
	take(R, roster, moved(list, 105, "needs", "idle"), 2000)
	check("an interrupt hands the open card on", roster.ui.lane == "working" and roster.ui.open ~= nil and roster.ui.open ~= 105, where(roster))
	check("and the needs-you cursor lands on it", roster.ui.cursor.needs == 105, tostring(roster.ui.cursor.needs))

	-- "Interrupt and send": the card stays with its agent through the stop
	-- and the send.
	roster, list = fresh(R)
	R.perform(roster, "head", "105", nil, nil)
	local held = type_into(roster, 105, "Stop and check the tests")
	R.send(roster, 105, nil, "interrupt", nil, nil, nil, "field")
	check("the text waits for the stop", held.stopping == true and roster.outbox[#roster.outbox].act == "interrupt")
	local stopped = moved(list, 105, "needs", "idle")
	take(R, roster, stopped, 2000)
	check("the stop takes the card along", where(roster) == "needs:105", where(roster))
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	record = roster.outbox[#roster.outbox]
	check("the text goes once the turn stopped", record.act == "send" and record.pane == 105 and held.stopping == nil)
	check("the text does not fold the card", where(roster) == "needs:105" and roster.leaving_at[105] == nil, where(roster))
	take(R, roster, moved(stopped, 105, "working", "working"), 2000)
	check("the send takes the card along", where(roster) == "working:105", where(roster))

	-- You jump to the agent's pane and type a prompt there: your act.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	R.perform(roster, "jump", "101", nil, nil)
	take(R, roster, moved(list, 101, "working", "working"), 60000)
	check("a prompt in the pane you jumped to hands the open card on", where(roster) == "needs:104", where(roster))
	check("and the working lane's cursor lands on it", roster.ui.cursor.working == 101, tostring(roster.ui.cursor.working))

	-- A tap or key in Simul after the jump: a later move is not yours.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	R.perform(roster, "jump", "101", nil, nil)
	OwnMoves.touched(roster.acted_at) -- what the block's key and event hooks call
	take(R, roster, moved(list, 101, "working", "working"), 2000)
	check("after OwnMoves.touched (a tap in Simul) the card goes along", where(roster) == "working:101", where(roster))

	-- An alert time on an idle card does not move it: a later wake by
	-- another agent's message takes the card along.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	R.perform(roster, "snooze-alert", "108:30", nil, nil)
	check("the alert time is in the outbox", roster.outbox[#roster.outbox].act == "dismiss")
	take(R, roster, moved(list, 108, "working", "working"), 30000)
	check("an alert time does not count as a move", where(roster) == "working:108", where(roster))

	-- A send that failed moved nothing: the agent's later move is its own.
	roster, list = fresh(R)
	R.perform(roster, "head", "108", nil, nil)
	R.send(roster, 108, "Check the backups again", nil)
	R.absorb(roster, roster.outbox[#roster.outbox].id, { status = "failed", detail = "no pane" })
	take(R, roster, moved(list, 108, "working", "working"), 2000)
	check("a failed send does not count as your move", where(roster) == "working:108", where(roster))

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
	check("and the working lane's cursor lands on the lead", roster.ui.cursor.working == 105, tostring(roster.ui.cursor.working))

	-- A dismissed card still hands on: you sent it away.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	local gone = moved(list, 101, "idle", "idle")
	by_pane(gone, 101).dismissed = true
	take(R, roster, gone, C.TIME.own_move_ms + 1000)
	check("a dismissed card hands the open card on", roster.ui.lane == "needs" and roster.ui.open == 104, where(roster))

	-- Your dismissal: the idle lane's cursor does not land on the card.
	roster, list = fresh(R)
	R.perform(roster, "head", "101", nil, nil)
	H.block.view(roster, H.cx)
	R.perform(roster, "dismiss", nil, nil, nil)
	check("dismissal hands the open card on before the list moves", where(roster) == "needs:104" and roster.leaving_at[101] ~= nil, where(roster))
	check("the dismissal is in the outbox at the handoff", roster.outbox[#roster.outbox].act == "dismiss" and roster.outbox[#roster.outbox].pane == 101)
	H.block.view(roster, H.cx)
	take(R, roster, gone, 50)
	H.block.view(roster, H.cx)
	check("the list catching up with the dismissal does not pull the next card back", #roster.frame.reveals == 0)
	check("a dismissed card does not take the idle cursor", roster.ui.cursor.idle ~= 101, tostring(roster.ui.cursor.idle))
	check("and the next card stays open after the move", where(roster) == "needs:104", where(roster))

	local only = copy(sample.list)
	only.agents = { by_pane(only, 101) }
	roster = fresh(R, only)
	R.select(roster, 101)
	local timers = #H.timers
	R.perform(roster, "dismiss", "101")
	check("the only card closes but keeps its slide", where(roster) == "needs:nil" and roster.leaving_at[101] ~= nil
		and require("./fake_ui").by_key(H.block.view(roster, H.cx).main, "a101") ~= nil, where(roster))
	local set = H.tern.kv.set
	H.tern.kv.set = function(key, value)
		if key == C.out_key(roster.pane) then error("no space left on device") end
		set(key, value)
	end
	H.clock += 270
	for i = timers + 1, #H.timers do
		if H.timers[i].ms == 270 then H.timers[i].fn() end
	end
	H.tern.kv.set = set
	check("a failed dismissal reopens the only card", where(roster) == "needs:101" and roster.leaving_at[101] == nil
		and roster.ui.notice.text == "Could not store the action, try again", where(roster))
end

return Cases
