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

function Cases.run(R)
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
