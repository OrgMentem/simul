--!nonstrict
-- The card's field for an omp console that takes input (lib/ask.luau's
-- header): its text goes only to the console it was typed for. A reply left
-- in the field, or text whose console closed, does not go anywhere; a
-- pasted path stays a path.
local H = require("./focus_runtime")
local TextEdit = require("../../lib/textedit")
local Reply = require("../../lib/reply")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok console send: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local QUESTION = "Console: make seed-force"

local function list_with(input: string?)
	local list = copy(sample.list)
	list.at = os.time()
	for _, agent in list.agents do
		if agent.pane == 101 then
			agent.state, agent.lane = if input == nil then "idle" else "waiting_input", "needs"
			agent.dialog = if input == nil then nil else {
				question = QUESTION,
				options = {},
				live = { step = "console", multi = false, picked = {}, other = false, bare = true, screen = "Type 'overwrite' to proceed:", input = input },
			}
		end
	end
	return list
end

local function type_text(roster, text)
	for _, code in utf8.codes(text) do
		local ch = utf8.char(code)
		H.block.key(roster, { name = ch, text = ch }, H.cx)
	end
end

-- No notice says what was typed for a console, by whichever way that text comes
-- back into the field without its console, when the agent is closed or goes.
-- The field's text waits in a row, with its console.
local function park(draft, id)
	Reply.park_console(draft)
	if draft.flights ~= nil then draft.flights[#draft.flights].id = id end
end

local function never_said(R)
	local function key(r, k) H.block.key(r, k, H.cx) end
	local Model = require("../../lib/model")
	local function field(r)
		for _, a in r.list.agents do
			if a.pane == 101 then return R.card(r, a) .. Model.editor_suffix(r.ui, a) .. ".editor" end
		end
		return ""
	end
	local function native(r, from, to, text)
		local len = #r.ui.drafts["101"].buf.text
		H.block.event(r, { ev = "edit", id = field(r), from = from, to = to, len = len, text = text, cursor = from + #text }, H.cx)
	end
	local function wipe(r)
		key(r, { name = "a", meta = true })
		key(r, { name = "backspace" })
	end
	local function ended(r)
		R.adopt(r, list_with(nil), os.time())
		r.ui.editing = 101
	end
	local ways = {
		["as typed"] = function() end,
		undo = function(r) wipe(r); key(r, { name = "z", meta = true }) end,
		["undo and redo"] = function(r)
			wipe(r)
			key(r, { name = "z", meta = true })
			key(r, { name = "z", meta = true, shift = true })
			key(r, { name = "z", meta = true })
		end,
		["an undo after the console ended"] = function(r) wipe(r); ended(r); key(r, { name = "z", meta = true }) end,
		["an undo, typed on"] = function(r) wipe(r); ended(r); key(r, { name = "z", meta = true }); key(r, { name = "right" }); type_text(r, "x") end,
		["words erased one by one, then undo"] = function(r)
			for _ = 1, 7 do key(r, { name = "backspace" }) end
			for _ = 1, 3 do key(r, { name = "z", meta = true }) end
		end,
		["Tern's own edits"] = function(r) native(r, 0, 7, ""); native(r, 0, 0, "hunter2") end,
		["Tern's own edits after the console ended"] = function(r) native(r, 0, 7, ""); ended(r); native(r, 0, 0, "hunter2") end,
		["a paste over it"] = function(r) ended(r); key(r, { name = "a", meta = true }); key(r, { name = "paste", text = "hunter2 again" }) end,
		["set aside and back"] = function(r)
			wipe(r)
			key(r, { name = "z", meta = true })
			local draft = r.ui.drafts["101"]
			park(draft, "question:1")
			assert(draft.flights ~= nil, "the text is not set aside")
			Reply.take(draft, "question:1")
		end,
		["set aside"] = function(r)
			wipe(r)
			key(r, { name = "z", meta = true })
			park(r.ui.drafts["101"], "question:1")
		end,
		["under the pen"] = function(r)
			wipe(r)
			ended(r)
			key(r, { name = "z", meta = true })
			require("../../lib/resend").start(r.ui.drafts["101"], "Fix the parser", "1.000")
		end,
		["a reload"] = function(r)
			wipe(r)
			key(r, { name = "z", meta = true })
			return H.block.init(H.cx, {}, H.block.save(r))
		end,
		["a move to a new pane"] = function(r)
			wipe(r)
			key(r, { name = "z", meta = true })
			local draft = r.ui.drafts["101"]
			draft.pane, r.ui.drafts["101"], r.ui.drafts["900"] = 900, nil, draft
			local own
			for _, a in r.list.agents do
				if a.pane == 101 then own = a end
			end
			Reply.replace(Reply.draft(r.ui, own, os.time()), "new words")
			assert(Reply.carry(r.ui, r.list, { [900] = 101 }, function() return false end), "the draft does not move")
		end,
	}
	local CloseUndo = require("../../lib/close_undo")
	for name, way in ways do
		for _, how in { "closed", "gone" } do
			local r = R.init(H.cx, nil)
			R.adopt(r, list_with("console-3"), os.time())
			r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
			type_text(r, "hunter2")
			r = way(r) or r
			local draft = r.ui.drafts["101"]
			local holds = draft.buf.text .. (if draft.resend ~= nil then draft.resend.before.buf.text else "")
				.. (if draft.flights ~= nil then draft.flights[1].text else "")
			assert(string.find(holds, "hun", 1, true) ~= nil, name .. " leaves no words: " .. holds)
			R.adopt(r, list_with(nil), os.time())
			r.ui.view, r.ui.editing = "agents", nil
			R.look(r)
			local said = {}
			local function hear()
				R.look(r)
				if r.ui.notice ~= nil then table.insert(said, r.ui.notice.text) end
				r.ui.notice = nil
			end
			if how == "closed" then
				R.perform(r, "sheet-close", "101")
				H.clock += 7000
				for _, timer in table.clone(H.timers) do
					if timer.ms == CloseUndo.MS then timer.fn() end
				end
				local sent = false
				for _, rec in table.clone(r.outbox) do
					if rec.act == "close" then
						sent = true
						R.absorb(r, rec.id, { status = "done", gen = "window", at = os.time() })
					end
				end
				assert(sent, "no close went")
			else
				local list = list_with(nil)
				for i = #list.agents, 1, -1 do
					if list.agents[i].pane == 101 then table.remove(list.agents, i) end
				end
				R.adopt(r, list, os.time())
				r.absent[101] = os.time() - 3600
			end
			for _ = 1, 3 do hear() end
			local all = table.concat(said, " | ")
			check(how .. " after " .. name .. " says no words", string.find(all, "hun", 1, true) == nil, all)
		end
	end
end

-- An undo gives a console's text back with its console: it answers that one, and
-- no reply. The same words typed again, or put in after ×, are a reply.
local function undone(R)
	local function key(r, k) H.block.key(r, k, H.cx) end
	local function wipe(r)
		key(r, { name = "a", meta = true })
		key(r, { name = "backspace" })
	end
	local function sends(r)
		local out = {}
		for _, rec in r.outbox do
			if rec.act == "send" or rec.act == "answer" then table.insert(out, rec.act .. ":" .. tostring(rec.payload.text)) end
		end
		return table.concat(out, " ")
	end
	local function field(open)
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with("console-3"), os.time())
		r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
		type_text(r, "hunter2")
		wipe(r)
		if not open then
			R.adopt(r, list_with(nil), os.time())
			r.ui.editing = 101
		end
		return r
	end
	for name, case in {
		["an undo while the console asks answers it"] = { true, function(r) key(r, { name = "z", meta = true }) end, "answer:hunter2" },
		["an undo after the console ended sends nothing"] = { false, function(r) key(r, { name = "z", meta = true }) end, "" },
		["nor does the text typed on"] = { false, function(r) key(r, { name = "z", meta = true }); key(r, { name = "right" }); type_text(r, "x") end, "" },
		["the same words typed again are a reply"] = { false, function(r) type_text(r, "hunter2") end, "send:hunter2" },
		["other words are a reply"] = { false, function(r) type_text(r, "go on") end, "send:go on" },
		["after × an undo has nothing, and a paste is a reply"] = { false, function(r)
			key(r, { name = "z", meta = true })
			Reply.clear(r.ui.drafts["101"])
			key(r, { name = "z", meta = true })
			key(r, { name = "paste", text = "hunter2" })
		end, "send:hunter2" },
		["after a reload an undo sends nothing"] = { true, function(r)
			key(r, { name = "z", meta = true })
			r = H.block.init(H.cx, {}, H.block.save(r))
			R.adopt(r, list_with("console-3"), os.time())
			r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
			wipe(r)
			R.adopt(r, list_with(nil), os.time())
			r.ui.editing = 101
			key(r, { name = "z", meta = true })
			return r
		end, "" },
		["set aside, taken back and undone it sends nothing"] = { true, function(r)
			key(r, { name = "z", meta = true })
			local draft = r.ui.drafts["101"]
			park(draft, "question:1")
			Reply.take(draft, "question:1")
			wipe(r)
			R.adopt(r, list_with(nil), os.time())
			r.ui.editing = 101
			key(r, { name = "z", meta = true })
		end, "" },
		["words erased one by one and undone send nothing"] = { true, function(r)
			key(r, { name = "z", meta = true })
			key(r, { name = "right" })
			for _ = 1, 7 do key(r, { name = "backspace" }) end
			R.adopt(r, list_with(nil), os.time())
			r.ui.editing = 101
			for _ = 1, 2 do key(r, { name = "z", meta = true }) end
		end, "" },
		["nor does the first console's text after a second one asked"] = { true, function(r)
			R.adopt(r, list_with("console-4"), os.time())
			r.ui.editing = 101
			type_text(r, "yes")
			wipe(r)
			R.adopt(r, list_with(nil), os.time())
			r.ui.editing = 101
			for _ = 1, 6 do
				key(r, { name = "z", meta = true })
				if r.ui.drafts["101"].buf.text == "hunter2" then break end
			end
			assert(r.ui.drafts["101"].buf.text == "hunter2", r.ui.drafts["101"].buf.text)
		end, "" },
	} do
		local r = field(case[1])
		r.outbox = {}
		r = case[2](r) or r
		R.send(r, 101, nil, nil)
		check(name, sends(r) == case[3], sends(r) .. " / " .. r.ui.drafts["101"].buf.text)
	end

	-- With the answer gone and none of its text left, your next words are your
	-- own again: a notice says them, and a summary takes them as its focus.
	for name, case in {
		["after the answer went"] = { function(r)
			key(r, { name = "z", meta = true })
			r.outbox = {}
			R.send(r, 101, nil, nil)
			check("the answer went", sends(r) == "answer:hunter2", sends(r))
			R.absorb(r, r.outbox[1].id, { status = "done", gen = "window", at = os.time() })
		end, "go on" },
		["after × "] = { function(r)
			key(r, { name = "z", meta = true })
			Reply.clear(r.ui.drafts["101"])
		end, "go on" },
		["after a message of your own went"] = { function(r)
			R.adopt(r, list_with(nil), os.time())
			r.ui.editing = 101
			type_text(r, "try again")
			r.outbox = {}
			R.send(r, 101, nil, nil)
			R.absorb(r, r.outbox[1].id, { status = "done", gen = "window", at = os.time() })
		end, "go on" },
		["wiped, but one undo away"] = { function() end, "your text" },
		["in a row"] = { function(r)
			key(r, { name = "z", meta = true })
			park(r.ui.drafts["101"], "question:1")
		end, "your text" },
		["an answer still on its way"] = { function(r)
			key(r, { name = "z", meta = true })
			R.send(r, 101, nil, nil)
		end, "your text" },
	} do
		local r = field(true)
		case[1](r)
		R.adopt(r, list_with(nil), os.time())
		r.ui.editing = 101
		type_text(r, "go on")
		local draft = r.ui.drafts["101"]
		local told = Reply.lost("go on", "the agent is closed", draft)
		check("your next words, " .. name, told == "Not sent, the agent is closed: " .. case[2], told)
	end

	-- A reply whose words stand in a console's text stays a reply.
	do
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with(nil), os.time())
		r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
		type_text(r, "no")
		wipe(r)
		R.adopt(r, list_with("console-3"), os.time())
		r.ui.editing = 101
		type_text(r, "nothing")
		wipe(r)
		for _ = 1, 6 do
			key(r, { name = "z", meta = true })
			if r.ui.drafts["101"].buf.text == "no" then break end
		end
		check("an old reply in a console's text is not its answer", r.ui.drafts["101"].buf.text == "no" and Reply.console(r.ui.drafts["101"]) == nil, r.ui.drafts["101"].buf.text)
	end

	-- Text typed just before Simul showed the console: no notice says it.
	local r = R.init(H.cx, nil)
	R.adopt(r, list_with(nil), os.time())
	r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
	type_text(r, "hunter2")
	R.adopt(r, list_with("console-3"), os.time())
	local said = Reply.unsent(r.ui.drafts["101"], "the agent is closed")
	check("text typed just before the console showed is not said", said == "Not sent, the agent is closed: your text", said)
end

-- A quote or a marked answer after the console ended: what you typed for the
-- console waits in a row above, and only the new text goes.
local function parted(R)
	for _, how in { "a quote", "a marked answer" } do
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with("console-3"), os.time())
		r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
		type_text(r, "hunter2")
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 101 then
				a.reason = { kind = "asks", source = "classifier", need = "Ship it?", requests = { { quote = "Ship it?", kind = "decide", need = "ship it", answer = "yes_no", required = true, only_user = true } } }
			end
		end
		R.adopt(r, list, os.time())
		R.ctx(r)
		if how == "a quote" then
			require("../../lib/quote").take(r, 101, "> the log line\n\n")
		else
			local agent
			for _, a in r.list.agents do
				if a.pane == 101 then agent = a end
			end
			R.perform(r, "ask-pick", "101:1:yes:" .. require("../../lib/asks").turn_key(agent))
		end
		local draft = r.ui.drafts["101"]
		check(how .. " parts from the console's text", string.find(draft.buf.text, "hunter2", 1, true) == nil and draft.buf.text ~= ""
			and draft.flights ~= nil and draft.flights[1].text == "hunter2" and draft.flights[1].console ~= nil
			and draft.flights[1].detail == "Not sent: typed for a console", draft.buf.text)
		r.outbox = {}
		R.send(r, 101)
		check("and goes without it: " .. how, #r.outbox == 1 and string.find(r.outbox[1].payload.text, "hunter2", 1, true) == nil, #r.outbox)
	end

	-- While the console's answer is on its way nothing joins it.
	local r = R.init(H.cx, nil)
	R.adopt(r, list_with("console-3"), os.time())
	r.ui.view, r.ui.open, r.ui.editing = "agents", 101, 101
	type_text(r, "hunter2")
	r.outbox = {}
	R.send(r, 101)
	assert(#r.outbox == 1 and r.outbox[1].act == "answer", "no answer goes")
	R.adopt(r, list_with(nil), os.time())
	r.ui.notice = nil
	local take = require("../../lib/quote").take
	take(r, 101, "> the log line\n\n")
	check("a quote waits for the answer's end and says so", r.ui.drafts["101"].buf.text == "hunter2" and r.ui.notice ~= nil
		and string.find(r.ui.notice.text, "Not quoted", 1, true) ~= nil, r.ui.notice and r.ui.notice.text)
	R.absorb(r, r.outbox[1].id, { status = "done", gen = "window", at = os.time() })
	take(r, 101, "> the log line\n\n")
	r.outbox = {}
	R.send(r, 101)
	check("then it goes alone", #r.outbox == 1 and r.outbox[1].act == "send" and string.find(r.outbox[1].payload.text, "hunter2", 1, true) == nil, #r.outbox)
end

function Cases.run(R)
	never_said(R)
	parted(R)
	undone(R)
	local roster = R.init(H.cx, nil)
	local pane = 101
	R.adopt(roster, list_with("console-3"), os.time())
	roster.ui.view, roster.ui.open, roster.ui.editing = "agents", pane, pane

	-- A reply left in the field before the console came is not its answer.
	local draft = roster.ui.drafts[tostring(pane)]
	if draft == nil then
		type_text(roster, "x")
		draft = roster.ui.drafts[tostring(pane)]
		draft.console = nil
	end
	TextEdit.set(draft.buf, "please continue")
	local before = #roster.outbox
	R.send(roster, pane, nil, nil)
	check("a reply left in the console's field does not go", #roster.outbox == before and draft.buf.text == "please continue", tostring(#roster.outbox - before))
	-- One more key does not make it the console's answer.
	type_text(roster, "s")
	R.send(roster, pane, nil, nil)
	check("an edit of a reply in the console's field does not make it the answer", #roster.outbox == before and draft.buf.text == "please continues", tostring(#roster.outbox - before))
	-- Nor does an undo that brings it back into a blank field.
	H.block.key(roster, { name = "a", meta = true }, H.cx)
	H.block.key(roster, { name = "backspace" }, H.cx)
	local cleared = draft.buf.text
	H.block.key(roster, { name = "z", meta = true }, H.cx)
	R.send(roster, pane, nil, nil)
	check("an undo of a reply in the console's field does not make it the answer",
		cleared == "" and draft.buf.text == "please continues" and #roster.outbox == before, cleared .. " / " .. draft.buf.text)
	-- An edit of a sent message does not take the console's answer.
	TextEdit.set(draft.buf, "")
	type_text(roster, "yes")
	draft.resend = {} :: any
	roster.ui.notice = nil
	R.send(roster, pane, nil, nil)
	check("a pending message edit does not take the console's answer",
		#roster.outbox == before and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, "message edit", 1, true) ~= nil,
		if roster.ui.notice then roster.ui.notice.text else "no notice")
	draft.resend = nil
	-- × ends the bind; and omp's guess with the text of an answer, edited,
	-- is not that answer.
	TextEdit.set(draft.buf, "")
	type_text(roster, "yes")
	local typed_for = Reply.console(draft)
	Reply.clear(draft)
	check("× ends the console's bind", typed_for == "console-3" and draft.console == nil)
	TextEdit.set(draft.buf, "yes")
	draft.console, draft.predicted = { id = "console-3", text = "yes" }, "yes"
	local was = Reply.console(draft)
	TextEdit.set(draft.buf, "yes!")
	draft.predicted = nil
	Reply.bind_console(draft, "console-3", "yes", was, { name = "!", text = "!" })
	check("an edited guess with the text of an answer is not that answer", was == nil and Reply.console(draft) == nil)
	TextEdit.set(draft.buf, "")
	draft.console = nil

	-- Typed for the console: one answer for that console.
	TextEdit.set(draft.buf, "")
	type_text(roster, "overwrite")
	R.send(roster, pane, nil, nil)
	local record = roster.outbox[#roster.outbox]
	check("text typed for the console is its answer, named by its id",
		#roster.outbox == before + 1 and record.act == "answer" and record.payload.step == "console" and record.payload.input == "console-3"
			and record.payload.question == QUESTION and record.payload.text == "overwrite",
		if record then record.act .. " " .. tostring(record.payload.input) else "none")

	-- After the answer, text the field gets in another way (a guess) is a
	-- reply again; and the answer is not kept as the last send.
	-- Typed on while it went: the answer is still not kept.
	roster.ui.open, roster.ui.editing = pane, pane
	type_text(roster, "2")
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time() })
	check("a console's answer is not kept, and text typed on after it stays for the console",
		draft.last_sent == nil and draft.sent_text == nil and draft.buf.text == "2" and Reply.console(draft) == "console-3",
		tostring(draft.last_sent) .. " / " .. tostring(draft.sent_text) .. " / " .. draft.buf.text)
	-- The same ack again (a reload before the window drops it) leaves that
	-- text, also after another key.
	local again = { status = "done", dispatch = { draft = record.payload.draft } } :: any
	Reply.on_ack(draft, again)
	check("the answer's ack again leaves the text typed after it", draft.buf.text == "2" and draft.last_sent == nil, draft.buf.text)
	type_text(roster, "3")
	Reply.on_ack(draft, again)
	check("the answer's ack again after another key leaves the text", draft.buf.text == "23" and draft.last_sent == nil and Reply.console(draft) == "console-3",
		draft.buf.text .. " / " .. tostring(draft.last_sent))
	TextEdit.set(draft.buf, "")
	draft.console = nil
	R.adopt(roster, list_with(nil), os.time())
	roster.ui.open, roster.ui.editing = pane, pane
	-- omp's guess is the same text as the answer that went.
	TextEdit.set(draft.buf, "overwrite")
	draft.predicted = "overwrite"
	before = #roster.outbox
	roster.ui.notice = nil
	R.send(roster, pane, nil, nil)
	local reply = roster.outbox[#roster.outbox]
	check("after a console's answer, a guess in the field goes as a reply",
		reply ~= nil and reply.id ~= record.id and reply.act == "text" and draft.buf.text == "", if reply then reply.act else "none")
	R.absorb(roster, reply.id, { status = "done", gen = "window", at = os.time() })

	-- Typed for the console, which then closed: nothing goes, the text stays.
	R.adopt(roster, list_with("console-3"), os.time())
	roster.ui.open, roster.ui.editing = pane, pane
	TextEdit.set(draft.buf, "")
	type_text(roster, "yes")
	local kept = Reply.restore(Reply.dump(draft))
	check("a reload keeps the console the text was typed for", kept ~= nil and Reply.console(kept) == "console-3")
	R.adopt(roster, list_with(nil), os.time())
	before = #roster.outbox
	R.send(roster, pane, nil, nil)
	check("text typed for a console that closed does not go as a reply", #roster.outbox == before and draft.buf.text == "yes", tostring(#roster.outbox - before))
	-- One more key does not make it a reply.
	type_text(roster, "!")
	R.send(roster, pane, nil, nil)
	check("an edit of a closed console's text does not make it a reply", #roster.outbox == before and draft.buf.text == "yes!", tostring(#roster.outbox - before))
	-- Nor does an attachment.
	H.block.key(roster, { name = "paste", text = "/tmp/shot.png" }, H.cx)
	R.send(roster, pane, nil, nil)
	check("an attachment to a closed console's text does not make it a reply", #roster.outbox == before and draft.buf.text ~= "yes!", draft.buf.text)
	-- Nor does the attachment's removal; and with the console back, the
	-- attachment does not go to it.
	H.block.key(roster, { name = "paste", text = "/tmp/shot2.png" }, H.cx)
	R.adopt(roster, list_with("console-3"), os.time())
	R.send(roster, pane, nil, nil)
	check("an attachment does not go to the console", #roster.outbox == before and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, "text only", 1, true) ~= nil,
		if roster.ui.notice then roster.ui.notice.text else "no notice")
	R.adopt(roster, list_with(nil), os.time())
	H.block.event(roster, { ev = "action", act = "unattach", value = "r" .. pane .. "|t2" }, H.cx)
	H.block.event(roster, { ev = "action", act = "unattach", value = "r" .. pane .. "|t1" }, H.cx)
	R.send(roster, pane, nil, nil)
	check("removing an attachment from a closed console's text does not make it a reply",
		#roster.outbox == before and not string.find(draft.buf.text, "#", 1, true) and string.find(draft.buf.text, "yes!", 1, true) == 1, draft.buf.text)
	TextEdit.set(draft.buf, "yes!")
	draft.buf.images = nil
	draft.console = { id = "console-3", text = "yes!" }

	-- Another console took its place: still nothing.
	R.adopt(roster, list_with("console-4"), os.time())
	R.send(roster, pane, nil, nil)
	check("text typed for one console does not go to the next", #roster.outbox == before and draft.buf.text == "yes!", tostring(#roster.outbox - before))

	-- Typed after an attachment and taken out again: the attachment alone is
	-- for no console.
	R.adopt(roster, list_with(nil), os.time())
	roster.ui.open, roster.ui.editing = pane, pane
	TextEdit.set(draft.buf, "")
	draft.console, draft.buf.images = nil, nil
	H.block.key(roster, { name = "paste", text = "/tmp/shot4.png" }, H.cx)
	R.adopt(roster, list_with("console-3"), os.time())
	type_text(roster, "y")
	H.block.key(roster, { name = "backspace" }, H.cx)
	check("an attachment alone is for no console", draft.console == nil and draft.buf.text ~= "", draft.buf.text)

	-- Typed after an attachment that stayed in the field: for the console,
	-- which says the attachment cannot go.
	R.adopt(roster, list_with(nil), os.time())
	roster.ui.open, roster.ui.editing = pane, pane
	TextEdit.set(draft.buf, "")
	draft.console, draft.buf.images = nil, nil
	H.block.key(roster, { name = "paste", text = "/tmp/shot3.png" }, H.cx)
	R.adopt(roster, list_with("console-3"), os.time())
	type_text(roster, "y")
	roster.ui.notice = nil
	R.send(roster, pane, nil, nil)
	check("text typed after an attachment is for the console, which refuses the attachment",
		Reply.console(draft) == "console-3" and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, "text only", 1, true) ~= nil,
		if roster.ui.notice then roster.ui.notice.text else "no notice")
	TextEdit.set(draft.buf, "")
	draft.console, draft.buf.images = nil, nil

	-- A pasted path stays a path in a console's field.
	roster.ui.open, roster.ui.editing = pane, pane
	TextEdit.set(draft.buf, "")
	H.block.key(roster, { name = "paste", text = "/tmp/shot.png" }, H.cx)
	check("a pasted path stays text in a console's field", draft.buf.text == "/tmp/shot.png", draft.buf.text)
end

return Cases
