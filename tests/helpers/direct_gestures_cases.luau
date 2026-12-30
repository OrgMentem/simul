--!nonstrict
-- Gestures that name their result apply at once, on the real roster
-- (dev/kit-decisions.md decision 35): the stop of a working card and `i`
-- interrupt without a sheet, except the second tap of a double tap on send;
-- one idle agent's restart and an idle background agent's bring go without
-- a sheet. The review stays for several agents, and for one whose turn stops.
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local Route = require("../../lib/route")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok direct gestures: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local function fresh(change)
		local roster = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.at = os.time()
		if change ~= nil then change(list) end
		R.adopt(roster, list, os.time())
		return roster
	end
	-- The newest record of `act` (an open card also asks for its text).
	local function last(roster, act)
		for i = #roster.outbox, 1, -1 do
			if roster.outbox[i].act == act then return roster.outbox[i] end
		end
		return nil
	end
	local function count(roster, act)
		local n = 0
		for _, record in roster.outbox do
			if record.act == act then n += 1 end
		end
		return n
	end

	-- The next card rolls into its final place without a departing header.
	-- A card without a handoff still slides before the window moves it.
	do
		local C = require("../../lib/contracts")
		local Fake = require("./fake_ui")
		local function opened(change)
			local r = fresh(function(list)
				local a = Model.by_pane(list.agents, 101)
				a.cache.deadline = os.time() + 900
				if change then change(a, list) end
			end)
			r.ui.view = "agents"
			R.select(r, 101)
			return r
		end
		local function tap(r, act)
			H.block.event(r, { ev = "action", act = act, value = "101" }, H.cx)
		end
		local function slide(r, act)
			R.select(r, 104)
			local before, pending = #H.timers, count(r, "dismiss")
			tap(r, act)
			tap(r, act)
			check(act .. " on a closed card waits for its slide", r.ui.open == 104
				and r.leaving_at[101] ~= nil and count(r, "dismiss") == pending)
			return function()
				H.clock += 270
				for i = before + 1, #H.timers do
					if H.timers[i].ms == 270 then H.timers[i].fn() end
				end
			end
		end
		for _, act in { "dismiss", "snooze" } do
			local r = opened()
			H.block.view(r, H.cx)
			tap(r, act)
			tap(r, act)
			local record = last(r, "dismiss")
			local main = H.block.view(r, H.cx).main
			local lane = assert(Fake.by_key(Fake.by_key(main, "lanes"), "needs"))
			check(act .. " hands on without drawing the old header", r.ui.open == 104
				and Fake.by_key(lane, "a101") == nil and Fake.has_class(Fake.by_key(lane, "a104"), "is-open"))
			check(act .. " drops the card from the count and rail without offering Undo",
				Fake.text(Fake.by_key(lane, "n")) == "3" and Fake.by_key(lane, "s101") == nil
				and Fake.by_key(lane, "s104") ~= nil and Fake.by_key(main, "undo") == nil)
			check(act .. " twice sends just the original card", count(r, "dismiss") == 1 and record.pane == 101
				and record.payload.mode == (if act == "snooze" then "snooze" else nil)
				and record.payload.since == Model.by_pane(r.list.agents, 101).since)
			R.absorb(r, record.id, { status = "refused", detail = "session changed" })
			main = H.block.view(r, H.cx).main
			check("refused " .. act .. " reopens a usable card with the reason", r.ui.open == 101 and r.leaving_at[101] == nil
				and Fake.has_class(Fake.by_key(main, "a101"), "is-open")
				and r.ui.notice.text == "Not done: session changed")
			tap(r, act)
			check("the restored card can be dismissed again", r.ui.open == 104 and r.leaving_at[101] ~= nil)
		end
		local r = opened()
		R.select(r, 102)
		H.block.view(r, H.cx)
		H.block.event(r, { ev = "action", act = "dismiss", value = "102" }, H.cx)
		local main = H.block.view(r, H.cx).main
		check("the second card rolls straight into the first slot", r.ui.open == 101 and Fake.by_key(main, "a102") == nil
			and Fake.has_class(Fake.by_key(main, "a101"), "is-first") and Fake.by_key(main, "lanes").p.transition == nil)
		r = opened()
		tap(r, "dismiss")
		local draft = Reply.draft(r.ui, Model.by_pane(r.list.agents, 104), os.time())
		TextEdit.set(draft.buf, "Keep typing")
		R.absorb(r, last(r, "dismiss").id, { status = "failed", detail = "unavailable" })
		check("a failed dismissal leaves typing on the next card alone", r.ui.open == 104
			and r.leaving_at[101] == nil and Reply.typed(draft) == "Keep typing")

		local function fill(r)
			for i = #r.outbox + 1, C.LIMIT.out_records do
				table.insert(r.outbox, { id = "busy" .. i, gen = r.ui.gen, act = "read", pane = 109, at = os.time() })
			end
		end
		for _, cause in { "stale", "full" } do
			r = opened()
			if cause == "stale" then r.list.at = 0 else fill(r) end
			tap(r, "dismiss")
			check(cause .. " at the tap does not fold", r.ui.open == 101 and r.leaving_at[101] == nil and r.ui.notice ~= nil)
		end
		r = opened()
		local finish = slide(r, "dismiss")
		fill(r)
		finish()
		check("a full outbox after the tap restores the closed card", r.ui.open == 104 and r.leaving_at[101] == nil
			and r.ui.notice.text == "Busy, try again" and count(r, "dismiss") == 0)

		local function asking(a)
			a.state, a.reason = "working", { kind = "midturn", source = "signal", at = os.time() - 5 }
		end
		r = opened(asking)
		tap(r, "snooze")
		check("a mid-turn request cannot be snoozed", r.ui.open == 101 and r.leaving_at[101] == nil and count(r, "dismiss") == 0)
		finish = slide(r, "dismiss")
		local newer = copy(r.list)
		Model.by_pane(newer.agents, 101).reason.at += 1
		R.adopt(r, newer, os.time())
		finish()
		check("the slide cannot dismiss a newer request", count(r, "dismiss") == 0 and r.leaving_at[101] == nil)
		r = opened()
		finish = slide(r, "dismiss")
		newer = copy(r.list)
		Model.by_pane(newer.agents, 101).session += 1
		R.adopt(r, newer, os.time())
		finish()
		check("the slide cannot dismiss another session", count(r, "dismiss") == 0 and r.leaving_at[101] == nil)

		r = opened(asking)
		tap(r, "dismiss")
		local sent = last(r, "dismiss")
		check("a mid-turn dismissal names the request", sent.payload.mode == "request" and sent.payload.at == Model.by_pane(r.list.agents, 101).reason.at)
		newer = copy(r.list)
		Model.by_pane(newer.agents, 101).reason.at += 1
		R.adopt(r, newer, os.time())
		check("a later request shows before the first receipt",
			Fake.by_key(H.block.view(r, H.cx).main, "a101") ~= nil and r.leaving_at[101] == nil)
		R.select(r, 101)
		tap(r, "dismiss")
		R.absorb(r, sent.id, { status = "refused", detail = "old request" })
		check("a late refusal does not undo the next dismissal", r.ui.open == 104 and r.leaving_at[101] ~= nil)

		r = opened()
		R.send(r, 101, "Check the migration")
		local old = last(r, "send")
		local working = copy(r.list)
		local a = Model.by_pane(working.agents, 101)
		a.lane, a.state = "working", "working"
		local back = copy(r.list)
		Model.by_pane(back.agents, 101).since += 1
		R.adopt(r, working, os.time())
		H.block.view(r, H.cx)
		R.adopt(r, back, os.time())
		R.select(r, 101)
		finish = slide(r, "dismiss")
		R.absorb(r, old.id, { status = "failed", detail = "old reply" })
		finish()
		check("an old send cannot cancel the new dismissal", r.ui.open == 104 and r.leaving_at[101] ~= nil and count(r, "dismiss") == 1)

		r = opened()
		R.perform(r, "view-projects")
		r.ui.cursor.projects, r.ui.cursor_file = 101, nil
		local before = #H.timers
		R.perform(r, "dismiss", "101")
		R.perform(r, "sheet-close", "101")
		check("a project line can close during a dismissal", require("../../lib/close_undo").held(r, 101))
		H.block.view(r, H.cx)
		R.perform(r, "close-undo", "101")
		H.block.view(r, H.cx)
		H.clock += 270
		for i = before + 1, #H.timers do
			if H.timers[i].ms == 270 then H.timers[i].fn() end
		end
		check("undo takes back only the close, not the dismissal", count(r, "close") == 0
			and not require("../../lib/close_undo").held(r, 101) and count(r, "dismiss") == 1 and last(r, "dismiss").pane == 101)

		r = opened()
		tap(r, "dismiss")
		R.absorb(r, last(r, "dismiss").id, { status = "done" })
		check("done keeps the card hidden until the list moves", Fake.by_key(H.block.view(r, H.cx).main, "a101") == nil)
		H.clock += 4100
		check("done without a move cannot hide a card forever",
			Fake.by_key(H.block.view(r, H.cx).main, "a101") ~= nil and r.leaving_at[101] == nil)

		r = opened()
		R.select(r, 108)
		R.perform(r, "dismiss", "108")
		check("an idle card still sends without folding", last(r, "dismiss").pane == 108 and r.ui.open == 108 and r.leaving_at[108] == nil)

		r = opened(function(lead, list)
			local worker = Model.by_pane(list.agents, 103)
			worker.cache.deadline = os.time() - 60
			lead.crew, worker.crew, worker.hidden_in_crew = 101, 101, true
			list.crews = { { root = 101, members = { 101, 103 }, needs = { 101, 103 }, lane = "needs", edges = {} } }
		end)
		tap(r, "snooze")
		local snoozes = {}
		for _, record in r.outbox do
			if record.act == "dismiss" then table.insert(snoozes, record) end
		end
		check("a crew snooze keeps the card open", r.ui.open == 101 and r.leaving_at[101] == nil, tostring(r.ui.open))
		check("a crew snooze takes the warm lead before the cold worker", #snoozes == 2
			and snoozes[1].pane == 101 and snoozes[2].pane == 103)
		local first, second = snoozes[1].payload, snoozes[2].payload
		check("both snoozes name one group", first.mode == "crew-snooze" and second.mode == first.mode
			and first.group ~= nil and first.group == second.group)
	end

	-- Deliver what the button actually drew, not a reconstructed list index.
	do
		local Fake = require("./fake_ui")
		local VQuick = require("../../lib/v_quick")
		local function opened()
			local r = fresh()
			r.ui.view = "agents"
			R.select(r, 101)
			r.settings.actions = {
				{ label = "one", prompt = "Use the first path", when = { "asks" } },
				{ label = "two", prompt = "Use the other path", when = { "asks" } },
			}
			local agent = Model.by_pane(r.list.agents, 101)
			local row = VQuick.row(R.ctx(r), agent)
			return r, agent, assert(Fake.act(Fake.by_key(row, "q1")))
		end
		local function tap(r, act)
			H.block.event(r, { ev = "action", act = act }, H.cx)
		end
		local r, agent, first = opened()
		local actions = r.settings.actions
		actions[1], actions[2] = actions[2], actions[1]
		tap(r, first)
		check("a tap from before the reorder sends neither reply", count(r, "send") == 0)
		H.block.key(r, { name = "1", ctrl = true }, H.cx)
		check("the digit follows the new order", last(r, "send").payload.text == actions[1].prompt)

		for _, change in { "prompt", "label", "mode", "states", "question", "fold" } do
			r, agent, first = opened()
			local action = r.settings.actions[1]
			if change == "prompt" then action.prompt = "Use the third path"
			elseif change == "label" then action.label = "other"
			elseif change == "mode" then action.mode = "after"
			elseif change == "states" then action.when = { "asks", "turn" }
			elseif change == "question" then
				-- "asks" still holds, but the bar omits plain replies.
				agent.reason.requests = { { kind = "decide", quote = "Which path?", answer = "open" } }
			else
				r.leaving_at[agent.pane] = H.clock
			end
			tap(r, first)
			check("an old quick tap does not send after a change of " .. change, count(r, "send") == 0)
		end

		-- A missed outbox write must restore the unconfirmed quick reply's
		-- warning, even if the next message waited for a move note.
		for _, delayed in { false, true } do
			r, agent, first = opened()
			agent.omp_session = "quick-note"
			local d = Reply.draft(r.ui, agent, os.time())
			TextEdit.set(d.buf, "My draft")
			tap(r, first)
			local original = last(r, "send")
			check("a fresh tap sends the button's prompt beside the draft", original ~= nil and original.payload.text == r.settings.actions[1].prompt
				and d.buf.text == "My draft")
			R.absorb(r, original.id, { status = "unconfirmed", dispatch = { draft = original.id } })
			R.select(r, agent.pane)
			local prior = count(r, "send")
			local notes, set = H.values.folder_move_notes_v1, H.tern.kv.set
			if delayed then H.values.folder_move_notes_v1 = { ["quick-note"] = { id = "move", from = "/old", to = "/new" } } end
			local failed = false
			local out = require("../../lib/contracts").out_key(r.pane)
			H.tern.kv.set = function(k, v)
				if k == out then failed = true; error("no space left on device") end
				set(k, v)
			end
			R.send(r, agent.pane)
			if delayed then
				check("the new message waits for the move note", d.state == "sending" and not failed)
				Reply.insert(d, " with later edits")
				local clock = H.clock
				H.clock += 1001
				Reply.poll_moves(r)
				H.clock = clock
			end
			H.tern.kv.set, H.values.folder_move_notes_v1 = set, notes
			check("the failed write restores the original receipt and keeps later typing", failed and d.state == "unconfirmed"
				and d.id == original.id and d.buf.text == (if delayed then "My draft with later edits" else "My draft"))
			tap(r, first)
			check("retrying the original quick reply still asks for confirmation", count(r, "send") == prior
				and d.armed ~= nil and d.armed.text == original.payload.text)
		end
	end

	-- The stop interrupts at once, and breathes until the window answers.
	local roster = fresh()
	R.perform(roster, "interrupt", "105", nil, nil)
	local record = last(roster, "interrupt")
	check("a stop interrupts at once, with no sheet", roster.ui.sheet == nil and record ~= nil and record.act == "interrupt" and record.pane == 105
		and record.identity ~= nil and record.identity.state == "working")
	check("the stop breathes while it is on its way", roster.stop_sent[105] ~= nil and roster.stop_sent[105].id == record.id)
	R.perform(roster, "interrupt", "105", nil, nil)
	check("a second stop while the first is on its way sends nothing more", count(roster, "interrupt") == 1)
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time() })
	check("the window's answer ends the breath", roster.stop_sent[105] == nil)

	-- The stop on its way holds back stops for its own turn only: the pane's
	-- next turn takes a stop of its own at once.
	roster = fresh()
	R.perform(roster, "interrupt", "105", nil, nil)
	local first = last(roster, "interrupt")
	local next_turn = copy(roster.list)
	next_turn.at = os.time()
	for _, agent in next_turn.agents do
		if agent.pane == 105 then agent.since += 5 end
	end
	R.adopt(roster, next_turn, os.time())
	R.perform(roster, "interrupt", "105", nil, nil)
	record = last(roster, "interrupt")
	check("a stop on the pane's next turn goes while the first is on its way", count(roster, "interrupt") == 2 and record.id ~= first.id
		and record.identity.since == first.identity.since + 5 and roster.stop_sent[105].id == record.id)

	-- A double tap on send: the second tap lands on the stop that took the
	-- send's place. It does nothing within the guard, and stops after it.
	roster = fresh()
	roster.ui.view, roster.ui.lane, roster.ui.open = "agents", "working", 105
	local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 105), os.time())
	TextEdit.set(draft.buf, "also check the logs")
	H.clock = 10000
	R.perform(roster, "send", "105:steer", nil, nil)
	check("the send goes", count(roster, "send") == 1)
	H.clock = 10300
	R.perform(roster, "interrupt", "105", nil, nil)
	check("a stop 300 ms after the send does nothing", count(roster, "interrupt") == 0 and roster.ui.sheet == nil)
	R.perform(roster, "interrupt", "106", nil, nil)
	check("a stop on another working agent still interrupts", count(roster, "interrupt") == 1 and last(roster, "interrupt").pane == 106)
	H.clock = 10000 + Route.STOP_GUARD_MS
	R.perform(roster, "interrupt", "105", nil, nil)
	check("a stop once the guard is over interrupts", count(roster, "interrupt") == 2 and last(roster, "interrupt").pane == 105)
	H.clock = 1000

	-- The reply field's mark (lib/composer_mark.luau): what takes its place
	-- ignores the second tap of a double tap, and a mark's overlay never opens
	-- a field that is not in use.
	local RC = require("../../lib/rewind_card")
	roster = fresh()
	roster.ui.view, roster.ui.lane, roster.ui.open = "agents", "working", 105
	draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 105), os.time())
	TextEdit.set(draft.buf, "try again")
	draft.state, draft.detail, draft.failed_at = "failed", "Not sent", os.time()
	local failed = require("../../lib/composer_mark").of({ ui = roster.ui, now = os.time() }, Model.by_pane(roster.list.agents, 105), draft, { filled = true, chips = false })
	H.clock = 20000
	R.perform(roster, "mark", "105:" .. failed.id, nil, nil)
	check("a tap on a failed mark ends it and keeps the text", draft.state == "draft" and Reply.text(draft) == "try again")
	local reply = "main.app.body.lanes.a.working.body.inner.a105.reply."
	H.clock = 20150
	R.focus(roster, reply .. "clear.tap.editor")
	R.perform(roster, "clear", "105", nil, nil)
	check("the second tap on it neither opens the field nor clears the text", roster.ui.editing == nil and Reply.text(draft) == "try again")
	H.clock = 20000 + Reply.GUESS_TAP_MS
	R.focus(roster, reply .. "mark.tap.editor")
	check("a mark's overlay does not open the field", roster.ui.editing == nil)
	R.focus(roster, reply .. "clear.tap.editor")
	check("a later tap on the clear button opens the field", roster.ui.editing == 105)
	RC.undos[105] = { at = os.time(), nonce = "n1" }
	R.perform(roster, "clear", "105", nil, nil)
	check("and clears it", Reply.text(draft) == "")
	R.perform(roster, "rwp-undo", "105", nil, nil)
	check("its second tap does not undo a rewind", RC.undos[105].going == nil and RC.undos[105].cause == nil)
	R.perform(roster, "text-leave", "105", nil, nil)
	check("the second tap on a note keeps the field", roster.ui.editing == 105)
	draft.dropped, draft.guesses = "Yes, go on", { "Yes, go on" }
	R.perform(roster, "guess-take", "105", nil, nil)
	check("nor does it take the guess that shows there", Reply.text(draft) == "")
	H.clock = 21000
	R.perform(roster, "guess-take", "105", nil, nil)
	check("a later tap takes the guess", Reply.text(draft) == "Yes, go on")
	-- An Undo refused at once: its failure takes the button's place.
	Model.by_pane(roster.list.agents, 105).sleep = "asleep"
	RC.undos[105] = { at = os.time(), nonce = "n2" }
	H.clock = 22000
	R.perform(roster, "rwp-undo", "105", nil, nil)
	local cause = RC.undos[105].cause
	H.clock = 22150
	R.perform(roster, "rwp-undo-drop", "105", nil, nil)
	check("the second tap on Undo does not close its failure", cause ~= nil and RC.undos[105] ~= nil and RC.undos[105].cause == cause)
	H.clock = 23000
	R.perform(roster, "rwp-undo-drop", "105", nil, nil)
	check("a later tap closes it", RC.undos[105] == nil)
	-- Dropping a command that waits: the tap after it opens no sheet.
	local omp = Model.by_pane(roster.list.agents, 105)
	omp.sleep, omp.program, omp.omp = nil, "omp", { version = "19.5.1" }
	H.clock = 24000
	R.perform(roster, "after-dialog-drop", "105", nil, nil)
	H.clock = 24150
	R.perform(roster, "compact-open", "105:auto", nil, nil)
	local function compacting() return require("../../lib/compact_sheet").up(roster.ui, roster.list) end
	check("the second tap on Do not run it opens no compaction sheet", not compacting())
	H.clock = 25000
	R.perform(roster, "compact-open", "105:auto", nil, nil)
	check("a later tap opens it", compacting())
	H.clock = 1000

	-- One idle agent on an older omp restarts at once; the view's review stays.
	local function before_restart(list)
		local agent = Model.by_pane(list.agents, 108)
		agent.omp.pid, agent.omp.session = 401, "backup"
		agent.exact_session = "backup"
	end
	roster = fresh(before_restart)
	R.perform(roster, "restart", "108", nil, nil)
	record = last(roster, "restart")
	check("one idle agent's restart goes at once, with no sheet", roster.ui.sheet == nil and record ~= nil and record.act == "restart"
		and #record.payload.targets == 1 and record.payload.targets[1].pane == 108)
	check("it asks the window to stop omp only while the agent is still idle", record.payload.idle == true)
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time(), panes = { 108 } })
	check("Enter in the shell is no proof that omp returned", roster.arrived_at[108] == nil)
	local returning = copy(roster.list)
	local old = Model.by_pane(returning.agents, 108)
	old.since += 1
	R.adopt(roster, returning, os.time())
	check("a new idle spell of the old process lights nothing", roster.arrived_at[108] == nil)
	returning = copy(returning)
	Model.by_pane(returning.agents, 108).omp.pid = 402
	R.adopt(roster, Model.read(returning), os.time())
	check("the returning omp lights its card", roster.arrived_at[108] ~= nil)
	roster.arrived_at[108] = nil
	R.adopt(roster, copy(returning), os.time())
	check("a later list does not replay the flash", roster.arrived_at[108] == nil)
	roster = fresh(before_restart)
	R.perform(roster, "restart", "108", nil, nil)
	record = last(roster, "restart")
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time(), panes = { 108 } })
	returning = copy(roster.list)
	old = Model.by_pane(returning.agents, 108)
	old.omp.pid, old.omp.session, old.exact_session = 403, "different", "different"
	R.adopt(roster, returning, os.time())
	check("another session in the same pane is not a return", roster.arrived_at[108] == nil)
	returning = copy(returning)
	old = Model.by_pane(returning.agents, 108)
	old.omp.session, old.exact_session = "backup", "backup"
	R.adopt(roster, returning, os.time())
	check("a later manual resume does not claim that receipt", roster.arrived_at[108] == nil)
	roster = fresh(before_restart)
	R.perform(roster, "restart", "108", nil, nil)
	R.absorb(roster, last(roster, "restart").id, { status = "done", gen = "window", at = os.time(), panes = { 108 } })
	H.clock += 121000
	R.adopt(roster, returning, os.time())
	check("a launch that never returned cannot light a later start", roster.arrived_at[108] == nil)
	H.clock -= 121000
	roster = fresh()
	roster.ui.view, roster.ui.lane, roster.ui.cursor.idle = "agents", "idle", 108
	H.block.key(roster, { name = "r", text = "r" }, H.cx)
	check("r on that card restarts it at once", roster.ui.sheet == nil and last(roster, "restart") ~= nil)
	roster = fresh()
	R.perform(roster, "sheet-restart", nil, nil, nil)
	check("the view's restart still reviews every idle agent on an older omp", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "restart"
		and count(roster, "restart") == 0)
	R.perform(roster, "restart", "105", nil, nil)
	check("a working agent's restart opens the review, which says why not", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "restart"
		and #(Route.extra(roster.ui.sheet).targets or {}) == 0 and count(roster, "restart") == 0)

	-- An agent Tern no longer draws: idle, it restarts at once; working, the
	-- review says its turn stops.
	roster = fresh(function(list)
		for _, agent in list.agents do
			if agent.pane == 105 or agent.pane == 107 then
				agent.undrawn = true
				agent.omp = { version = "0.70.0", latest = "0.70.0", outdated = false }
			end
		end
	end)
	R.perform(roster, "restart", "107", nil, nil)
	check("an idle undrawn agent restarts at once", roster.ui.sheet == nil and last(roster, "restart") ~= nil)
	R.perform(roster, "restart", "105", nil, nil)
	check("a working undrawn agent gets the review", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "restart"
		and #Route.extra(roster.ui.sheet).targets == 1 and count(roster, "restart") == 1)

	-- With all windows shown, each window restarts its own agents, and a card
	-- that the window left alone does not light.
	roster = fresh(function(list)
		for _, agent in list.agents do
			if agent.pane == 105 then
				agent.window, agent.state, agent.lane = "2", "idle", "idle"
			end
			if agent.pane == 105 or agent.pane == 107 then
				agent.omp = { version = "0.60.0", latest = "0.70.0", outdated = true, pid = agent.pane + 300, session = "s" .. agent.pane }
			end
		end
	end)
	R.perform(roster, "restart", "105", nil, nil)
	check("another window's agent restarts through its window", last(roster, "restart").window == "2" and #last(roster, "restart").payload.targets == 1)
	local sent = count(roster, "restart")
	R.perform(roster, "sheet-restart", nil, nil, nil)
	R.perform(roster, "sheet-confirm", nil, nil, nil)
	local windows, own = {}, nil
	for _, made in roster.outbox do
		if made.act == "restart" and #windows < count(roster, "restart") then table.insert(windows, made.window or "own") end
		if made.act == "restart" and made.window == nil then own = made end
	end
	check("a review over two windows gives each window its own", count(roster, "restart") == sent + 2 and windows[2] ~= windows[3], table.concat(windows, ","))
	local pane = own.payload.targets[1].pane
	R.absorb(roster, own.id, { status = "making", gen = "window", at = os.time(), detail = "late" })
	check("a restart that runs lights nothing", next(roster.arrived_at) == nil)
	R.absorb(roster, own.id, { status = "done", gen = "window", at = os.time() + 1, panes = {} })
	check("an agent that did not restart does not light, and a notice says so", roster.arrived_at[pane] == nil
		and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, "not restarted", 1, true) ~= nil)
	R.perform(roster, "restart", "107", nil, nil)
	roster.ui.notice = nil
	returning = copy(roster.list)
	local split = Model.by_pane(returning.agents, 107)
	split.pane, split.omp.pid = 777, 510
	R.adopt(roster, returning, os.time())
	check("the new pane alone is not a launch receipt", roster.arrived_at[777] == nil)
	R.absorb(roster, last(roster, "restart").id, { status = "done", gen = "window", at = os.time(), panes = { 777 } })
	check("a restarted agent lights where it runs now", roster.arrived_at[777] ~= nil and roster.arrived_at[107] == nil and roster.ui.notice == nil)

	-- A background agent: idle, it comes here at once; working, the sheet
	-- says its turn stops.
	local function background(list)
		list.background = {
			{ pane = 301, window = "2", title = "idle one", project = "", cwd = "/work/a", file = "/s/a.jsonl", working = false, since = os.time() - 60, needs = false },
			{ pane = 302, window = "2", title = "busy one", project = "", cwd = "/work/b", file = "/s/b.jsonl", working = true, since = os.time() - 60, needs = false },
		}
	end
	roster = fresh(background)
	R.perform(roster, "bg-here", "301", nil, nil)
	record = last(roster, "bring")
	check("an idle background agent comes here at once", roster.ui.sheet == nil and record ~= nil and record.act == "bring" and record.pane == 301
		and record.payload.window == "2" and record.payload.file == "/s/a.jsonl")
	check("it asks the window to close its pane only while it is still idle", record.payload.idle == true)
	-- What Tern's flag does not tell, its omp's feed does.
	local Feed = require("../../lib/feed")
	local read_file = Feed.read_file
	local function feed(state, jobs)
		Feed.read_file = function(_, session)
			return if session ~= "a1" then nil else { schema = 1, writer = "tern-radar-feed", session_id = "a1", pid = 1, updated_at = os.time(), heartbeat_s = 60, state = state, jobs = jobs, subagents = {} }
		end
	end
	for _, case in {
		{ "a running job", "idle", { { status = "running", kind = "bash", label = "tests" } }, "Its background job stops: tests" },
		{ "an open question", "waiting-for-input", {}, "Its question closes" },
	} do
		feed(case[2], case[3])
		roster = fresh(function(list)
			background(list)
			list.background[1].file = "/s/x_a1.jsonl"
		end)
		R.perform(roster, "bg-here", "301", nil, nil)
		check("an idle one with " .. case[1] .. " gets the sheet, which says so", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "bring"
			and Route.extra(roster.ui.sheet).stops == case[4] and count(roster, "bring") == 0, tostring(roster.ui.sheet ~= nil and Route.extra(roster.ui.sheet).stops))
		R.perform(roster, "sheet-confirm", nil, nil, nil)
		check("and comes after your confirmation", count(roster, "bring") == 1)
	end
	Feed.read_file = read_file

	roster = fresh(background)
	R.perform(roster, "bg-here", "301", nil, nil)
	R.perform(roster, "bg-here", "302", nil, nil)
	check("a working one gets the sheet", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "bring" and count(roster, "bring") == 1)
	R.perform(roster, "sheet-confirm", nil, nil, nil)
	record = last(roster, "bring")
	check("its confirmed review stops the turn: no idle condition", count(roster, "bring") == 2 and record.pane == 302 and record.payload.idle == nil)
end

return Cases
