--!nonstrict
-- A send that runs a compaction or a restore before its message
-- (lib/v_cold.luau), through the real roster: the needs-you card folds when
-- the step starts, stays folded until the message goes, and comes back with
-- its reason when no message goes (lib/send_fold.luau).
local H = require("./focus_runtime")
local Cold = require("../../lib/cold")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local V = require("../../lib/v_cold")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	print("ok step fold: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local PANE, TEXT = 101, "Go on with the release."

function Cases.run(R)
	-- Pane 101 needs you, idle on a cold cache; `shape` changes it.
	local function list(shape)
		local out = copy(sample.list)
		out.at = os.time()
		local a = Model.by_pane(out.agents, PANE)
		a.crew, a.program, a.omp = nil, "omp", { version = "19.5.1" }
		a.omp_session, a.exact_session, a.session_file = "s101", "s101", "/tmp/s101.jsonl"
		a.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
		a.context_tokens, a.context_window, a.compaction = 369000, 1000000, nil
		if shape ~= nil then shape(a, out) end
		return out
	end
	-- omp's idle summary stands: a plan restores the context first.
	local function summary(a)
		a.context_tokens = 40000
		a.compaction = { id = "c101", method = "remote", reason = "idle", at = os.time() - 90, before = 400000, after = 40000, goals = {}, user_since = 0, undo = "ok" }
	end
	local function start(pick, shape)
		H.timers = {}
		local r = R.init(H.cx, nil)
		R.adopt(r, list(shape), os.time())
		r.ui.view = "agents"
		R.select(r, PANE)
		if pick ~= nil then R.perform(r, "cold-pick", PANE .. ":" .. pick) end
		return r
	end
	local function send(r, prompt)
		if prompt == nil then
			TextEdit.set(Reply.draft(r.ui, Model.by_pane(r.list.agents, PANE), os.time()).buf, TEXT)
		end
		R.send(r, PANE, prompt)
	end
	-- The sends in the outbox, by their text.
	local function sends(r)
		local out, last = {}, nil
		for _, rec in r.outbox do
			if rec.act == "send" then
				table.insert(out, rec.payload.text)
				last = rec
			end
		end
		return table.concat(out, " | "), last
	end
	local function ack(r, status, detail)
		local _, rec = sends(r)
		R.absorb(r, rec.id, { status = status, detail = detail, gen = "window", at = os.time() })
	end
	-- `ms` later: the waits of lib/v_cold.luau look again.
	local function later(ms)
		H.clock += ms
		local due = H.timers
		H.timers = {}
		for _, timer in due do
			if timer.ms <= ms then timer.fn() else table.insert(H.timers, timer) end
		end
	end
	local function folded(r)
		H.block.view(r, H.cx)
		return r.folded ~= nil and r.folded[PANE] == true
	end
	-- The fold as it is long after the step began.
	local function minutes(r)
		for _, out in r.sent_out do out.at -= 100 end
		H.clock += 100000
	end
	local function said(r)
		return if r.ui.notice ~= nil then r.ui.notice.text else ""
	end

	-- The step, then the message.
	local r = start("summary")
	check("a pick alone folds nothing", not folded(r) and r.ui.open == PANE)
	send(r)
	local handed = r.ui.open
	check("the card folds when the step starts", folded(r) and sends(r) == "/compact remote" and V.held(r.ui, PANE), sends(r))
	check("and hands the open card on", handed ~= nil and handed ~= PANE, handed)
	check("the tab's count leaves it out", H.block.title(r) == "Simul (3)", H.block.title(r))
	minutes(r)
	check("it stays folded for minutes", folded(r))
	R.adopt(r, list(), os.time())
	check("and through a new list", folded(r) and r.ui.open == handed)
	ack(r, "sent")
	minutes(r)
	check("the end of the step leaves it folded", folded(r))
	r.ui.editing = handed
	later(200)
	check("then the message goes, with the card folded", sends(r) == "/compact remote | " .. TEXT or sends(r) == TEXT, sends(r))
	check("and nothing moves where you are", folded(r) and r.ui.open == handed and r.ui.editing == handed)
	r.ui.editing = nil
	ack(r, "sent")
	check("its receipt ends the hold of the fold", folded(r) and next(r.sent_out) == nil)
	H.clock += 4100
	check("a card that the list does not move shows again, as after any send", not folded(r))

	-- The message does not go: the card comes back as after any send.
	r = start("summary")
	send(r)
	ack(r, "sent")
	later(200)
	ack(r, "not_sent", "its state changed")
	check("a refused message opens the card again", not folded(r) and r.ui.open == PANE and r.ui.drafts["101"].detail == "Not sent: its state changed" and r.ui.drafts["101"].buf.text == TEXT)

	-- The step fails, or nobody confirms it.
	for _, status in { "failed", "unconfirmed" } do
		r = start("summary")
		send(r)
		ack(r, status, "omp did not start the compaction")
		later(200)
		local draft = r.ui.drafts["101"]
		check("a step that is " .. status .. " opens the card again, with why and the text", not folded(r) and r.ui.open == PANE and not V.held(r.ui, PANE)
			and draft.state == status and draft.detail ~= nil and draft.buf.text == TEXT, draft.state .. " " .. tostring(draft.detail))
	end

	-- You went to another card meanwhile: it stays, and the dock says why.
	local function elsewhere(r)
		for _, a in r.list.agents do
			if a.lane == "needs" and a.pane ~= PANE and a.pane ~= r.ui.open then
				R.select(r, a.pane)
				return a.pane
			end
		end
		error("no other card")
	end
	r = start("summary")
	send(r)
	local other = elsewhere(r)
	ack(r, "failed", "omp did not start the compaction")
	later(200)
	local title = Model.by_pane(r.list.agents, PANE).title
	check("a failed step leaves the card you went to", not folded(r) and r.ui.open == other)
	check("and the dock names the agent and the reason", string.find(said(r), "omp did not start the compaction", 1, true) ~= nil and string.find(said(r), title, 1, true) ~= nil, said(r))

	r = start("summary")
	send(r)
	other = elsewhere(r)
	ack(r, "sent")
	R.adopt(r, list(function(a) a.omp_session, a.exact_session = "another", "another" end), os.time())
	later(200)
	check("a new session under the step sends nothing and ends the wait at once", sends(r) == "" and not V.held(r.ui, PANE), sends(r))
	check("its card shows again, and the dock says why", not folded(r) and r.ui.open == other and string.find(said(r), title, 1, true) ~= nil, said(r))

	-- The roster keeps the message: the agent works on something else now.
	r = start("summary")
	send(r)
	ack(r, "sent")
	R.adopt(r, list(function(a) a.state, a.lane = "working", "working" end), os.time())
	later(200)
	check("a message that must wait for your choice shows its card", sends(r) ~= TEXT and next(r.sent_out) == nil and not folded(r) and r.ui.choosing == PANE, sends(r))

	-- The agent asks something while the step runs.
	r = start("summary")
	send(r)
	R.adopt(r, list(function(a)
		a.state = "waiting_input"
		a.dialog = { question = "Which one?", options = { "a", "b" }, live = { step = "question", multi = false, picked = {}, other = true } }
	end), os.time())
	check("a question shows its card", not folded(r))

	-- You open the card while the step runs.
	r = start("summary")
	send(r)
	R.select(r, PANE)
	check("a card you open shows its step", not folded(r) and r.ui.open == PANE and V.step(r.ui, PANE) ~= nil)
	ack(r, "sent")
	later(200)
	check("and folds when the message goes", folded(r) and r.ui.open ~= PANE)

	-- Esc on that card cancels the message.
	r = start("summary")
	send(r)
	R.select(r, PANE)
	H.block.key(r, { name = "escape" }, H.cx)
	ack(r, "sent")
	later(200)
	check("Esc there keeps the message in the field", not V.held(r.ui, PANE) and not folded(r) and sends(r) ~= TEXT and r.ui.drafts["101"].buf.text == TEXT, sends(r))

	-- So does Esc on its line in the projects view.
	r = start("summary")
	send(r)
	R.perform(r, "view-projects", nil)
	R.select(r, PANE)
	H.block.key(r, { name = "escape" }, H.cx)
	check("Esc in the projects view keeps it too", not V.held(r.ui, PANE) and r.leaving_at[PANE] == nil and r.ui.drafts["101"].buf.text == TEXT)

	-- Another card that leaves the lane does not open the folded one.
	r = start("summary")
	send(r)
	handed = r.ui.open
	local function without(lane_of)
		return list(function(_, out)
			for _, a in out.agents do
				if a.lane == "needs" and a.pane ~= PANE and lane_of(a) then a.lane, a.dismissed, a.state = "idle", true, "idle" end
			end
		end)
	end
	R.adopt(r, without(function() return true end), os.time())
	check("the lane's last card never opens the folded one", folded(r) and r.ui.open ~= PANE, r.ui.open)

	-- The lane's only card: no card is open while the step runs.
	local function alone(a, out)
		for i = #out.agents, 1, -1 do
			local other = out.agents[i]
			if other.lane == "needs" and other.pane ~= PANE then table.remove(out.agents, i) end
		end
	end
	r = start("summary", alone)
	send(r)
	check("the only card leaves none open", folded(r) and r.ui.open == nil, r.ui.open)
	ack(r, "failed", "omp did not start the compaction")
	later(200)
	check("and opens again when its step fails", not folded(r) and r.ui.open == PANE, r.ui.open)
	r = start("summary", alone)
	send(r)
	R.select(r, 105)
	ack(r, "failed", "omp did not start the compaction")
	later(200)
	check("but not when you went to another lane", not folded(r) and r.ui.open == 105 and string.find(said(r), title, 1, true) ~= nil, said(r))

	-- The card that opened moves to Working by itself: you still did not leave it.
	r = start(nil)
	send(r)
	handed = r.ui.open
	R.adopt(r, list(function(_, out)
		local other = Model.by_pane(out.agents, handed)
		other.state, other.lane, other.dialog = "working", "working", nil
	end), os.time())
	assert(r.ui.open == handed and r.ui.lane == "working", "the open card did not move along")
	ack(r, "not_sent", "its state changed")
	check("a refusal opens its card again after the next card moved on", not folded(r) and r.ui.open == PANE, r.ui.open)

	-- The folded card's agent works now, and the open card of that lane goes:
	-- the card stands there, so it opens.
	r = start("summary")
	send(r)
	R.select(r, 105)
	R.adopt(r, list(function(a, out)
		for i = #out.agents, 1, -1 do
			if out.agents[i].lane == "working" then table.remove(out.agents, i) end
		end
		a.state, a.lane = "working", "working"
	end), os.time())
	check("a card that moved on can open in its new lane", r.ui.open == PANE and not folded(r), r.ui.open)

	-- A menu's command to the same agent, from the projects view: the fold is
	-- the held send's, not that command's.
	r = start("snap", summary)
	send(r)
	ack(r, "sent")
	R.perform(r, "view-projects", nil)
	R.perform(r, "cmd", PANE .. ":shake")
	check("a menu's command goes beside the step", string.find(sends(r), "/shake", 1, true) ~= nil, sends(r))
	later(200)
	check("it ends the held send, and the card shows again", not V.held(r.ui, PANE) and next(r.sent_out) == nil and r.leaving_at[PANE] == nil and r.ui.drafts["101"].buf.text == TEXT)

	-- A dismissal from the projects view goes beside the step too.
	r = start("snap", summary)
	send(r)
	R.perform(r, "view-projects", nil)
	R.perform(r, "dismiss", tostring(PANE))
	later(300)
	local dismissed = false
	for _, rec in r.outbox do dismissed = dismissed or (rec.act == "dismiss" and rec.pane == PANE) end
	check("a dismissal in the projects view goes", dismissed and V.held(r.ui, PANE))

	-- A dismissed card with a new question opens when the open card goes.
	r = start(nil)
	R.perform(r, "dismiss", tostring(PANE))
	check("a dismissal hands the open card on", r.ui.open ~= nil and r.ui.open ~= PANE, r.ui.open)
	R.adopt(r, list(function(a, out)
		alone(a, out)
		a.state, a.since = "waiting_input", os.time()
		a.dialog = { question = "Which one?", options = { "a", "b" }, live = { step = "question", multi = false, picked = {}, other = true } }
	end), os.time())
	check("its new question opens as the last card", r.ui.open == PANE and not folded(r), r.ui.open)

	-- The message waits for a move note, and the outbox is full by then.
	r = start("summary")
	send(r)
	ack(r, "sent")
	local hold_move, go = Reply.hold_move, nil
	Reply.hold_move = function(_, _, _, ready) go = ready return true end
	later(200)
	Reply.hold_move = hold_move
	check("a message that waits for its note keeps the fold", go ~= nil and folded(r) and not V.held(r.ui, PANE))
	local limit = require("../../lib/contracts").LIMIT.out_records
	while #r.outbox < limit do table.insert(r.outbox, { id = "x" .. #r.outbox, act = "read", at = os.time(), payload = {} }) end
	go()
	check("one that cannot go then opens its card again", not folded(r) and r.ui.open == PANE and next(r.sent_out) == nil and r.ui.drafts["101"].buf.text == TEXT, r.ui.open)

	-- After omp's idle summary: the restore, a shake when snapcompact refuses,
	-- then the message, under one fold.
	r = start("snap", summary)
	send(r)
	check("a restore folds the card", folded(r) and sends(r) == "/simul-uncompact snapcompact", sends(r))
	handed = r.ui.open
	ack(r, "sent")
	R.adopt(r, list(function(a)
		summary(a)
		a.restore = { from = "c101", outcome = "refused", at = os.time() }
	end), os.time())
	later(200)
	local at_shake = sends(r)
	check("the second step keeps the fold", string.find(at_shake, "/shake", 1, true) ~= nil and folded(r) and r.ui.open == handed, at_shake)
	ack(r, "sent")
	later(200)
	check("then the message goes", string.find(sends(r), TEXT, 1, true) ~= nil and folded(r) and r.ui.open == handed, sends(r))
	local count = 0
	for _, out in r.sent_out do
		count += 1
		assert(not out.step, "the message's fold is a step's")
	end
	check("with one fold", count == 1, count)

	r = start("snap", summary)
	send(r)
	ack(r, "sent")
	later(31000)
	check("a restore that omp never confirms opens the card again", not folded(r) and r.ui.open == PANE and not V.held(r.ui, PANE) and r.ui.drafts["101"].state == "unconfirmed",
		r.ui.drafts["101"].state)

	-- While Simul asks which step to run, the card stays.
	H.values[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	r = start(nil, summary)
	send(r)
	check("the wait for the judge folds nothing", V.waiting(r.ui, PANE) and not folded(r) and r.ui.open == PANE)
	later(9000)
	check("nor does the question", V.popped(r.ui, PANE) and not folded(r) and r.ui.open == PANE)
	H.block.view(r, H.cx)
	H.clock += 1000
	R.perform(r, "compact-pick", PANE .. ":snap")
	check("your pick folds the card", sends(r) == "/simul-uncompact snapcompact" and folded(r) and r.ui.open ~= PANE, sends(r))
	H.values[Cold.SETTINGS_KEY] = nil

	-- A quick reply.
	r = start("shake")
	send(r, "continue")
	check("a quick reply folds with its step", sends(r) == "/compact shake" and folded(r) and r.ui.open ~= PANE, sends(r))
	ack(r, "sent")
	later(200)
	check("and stays folded as it goes", string.find(sends(r), "continue", 1, true) ~= nil and folded(r), sends(r))
	r = start("shake")
	R.perform(r, "search", nil)
	send(r, "continue")
	check("also from Find", folded(r))

	-- Send as is has no step: the message folds the card at once.
	r = start("none")
	send(r)
	check("with no step the message folds the card at once", string.find(sends(r), TEXT, 1, true) ~= nil and folded(r) and r.ui.open ~= PANE, sends(r))

	-- A crew's card stands for more than one agent: it stays, as at any send.
	r = start("summary", function(a) a.crew = PANE end)
	send(r)
	check("a crew's card does not fold", not folded(r) and next(r.sent_out) == nil and V.held(r.ui, PANE))
end

return Cases
