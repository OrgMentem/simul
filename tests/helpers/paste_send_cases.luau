--!nonstrict
-- A long prompt pasted into a reply (user, 2026-11-25: "simul won't let me
-- paste a large prompt"): the paste key folds it into a token, and the send
-- carries the whole text past the outbox's 8 KiB in a file beside it
-- (lib/spill.luau), where it used to stop at "Too long to send".
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Pastes = require("../../lib/pastes")
local Spill = require("../../lib/spill")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok paste send: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local roster = R.init(H.cx, nil)
	Pastes.set_dir("/tmp/simul") -- the private folder, as tools/private-dir.sh names it
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(roster, list, os.time())
	local pane = 101
	for _, agent in roster.list.agents do
		if agent.pane == pane then agent.omp_session = "s1" end
	end
	roster.ui.view, roster.ui.open, roster.ui.editing = "agents", pane, pane

	local lines = {}
	for i = 1, 114 do
		table.insert(lines, "Step " .. i .. ": a line of the plan that the agent should follow closely; check the result before the next step.")
	end
	local prompt = table.concat(lines, "\n")
	check("the prompt passes the outbox's limit", #prompt > C.LIMIT.out_bytes, tostring(#prompt))

	H.block.key(roster, { name = "paste", text = prompt }, H.cx)
	local draft = roster.ui.drafts[tostring(pane)]
	check("the paste is a token in the field", draft ~= nil and draft.buf.text == Pastes.ICON .. "#1 ", if draft then draft.buf.text else "no draft")
	local entry = draft.buf.pastes[1]
	check("the paste's file holds it", H.files[entry.path] == prompt and entry.lines == 114)

	H.block.event(roster, { ev = "action", act = "paste-mode", value = "r" .. pane .. "|p1:wrapped" }, H.cx)
	check("a tap on Wrapped sets its way", entry.mode == "wrapped")

	R.send(roster, pane, nil, nil)
	local record = roster.outbox[#roster.outbox]
	check("the send is in the outbox", record ~= nil and record.act == "send" and draft.state == "sending", if record then record.act else tostring(draft.state))
	local note = record.payload.spill
	check("its text is beside the outbox", note ~= nil and record.payload.text == nil and note.field == "text")
	local full = H.files[note.path]
	check("the file holds the whole message", full == "<attachment>\n" .. prompt .. "\n</attachment>", string.sub(full or "", 1, 40))
	local sends = roster.ui.history.sends
	check("the card knows its message by the start", #sends == 1 and sends[1].id == record.id and string.sub(sends[1].text, 1, 20) == string.sub(full, 1, 20) and #sends[1].text < 2100, #sends)
	check("the stored outbox stays small", #H.tern.json.encode(H.values[C.out_key(H.cx.pane)]) <= C.LIMIT.out_bytes)
	local loaded = Spill.load(record, function(path, max) return H.tern.fs.read(path, max) end, H.tern.plugin.data)
	check("the window reads it back", loaded ~= nil and loaded.payload.text == full)

	-- The same paste sent again goes at once, as the same typed text does.
	R.absorb(roster, record.id, { status = "sent", gen = "window", at = os.time(), dispatch = { draft = record.id } })
	check("the field empties once omp has it", draft.buf.text == "", draft.buf.text)
	check("and the card forgets that message soon after", sends[1].till ~= nil)
	roster.ui.open, roster.ui.editing = pane, pane
	H.block.key(roster, { name = "paste", text = prompt }, H.cx)
	H.block.event(roster, { ev = "action", act = "paste-mode", value = "r" .. pane .. "|p1:wrapped" }, H.cx)
	local count = #roster.outbox
	R.send(roster, pane, nil, nil)
	check("the same paste again goes with one send", #roster.outbox == count + 1 and draft.armed == nil, tostring(#roster.outbox - count))

	-- A paste that omp would run as a shell command asks for a second send,
	-- as the same text typed does: the gate reads the paste, not its token.
	local other = 103
	roster.ui.open, roster.ui.editing = other, other
	local command = "!" .. string.rep("echo hello; ", 100)
	H.block.key(roster, { name = "paste", text = command }, H.cx)
	local before = #roster.outbox
	R.send(roster, other, nil, nil)
	local gated = roster.ui.drafts[tostring(other)]
	check("a pasted shell command waits for a second send", #roster.outbox == before and gated.armed ~= nil, tostring(#roster.outbox))
	R.send(roster, other, nil, nil)
	check("the second send sends it", #roster.outbox == before + 1 and roster.outbox[#roster.outbox].payload.text == command)

	-- A paste inside a command: a change of its way is a new command to confirm.
	local third = 104
	roster.ui.open, roster.ui.editing = third, third
	H.block.key(roster, { name = "c", text = "c" }, H.cx)
	local quoted = roster.ui.drafts[tostring(third)]
	TextEdit.set(quoted.buf, "!cat ")
	H.block.key(roster, { name = "paste", text = string.rep("word ", 300) }, H.cx)
	local at = #roster.outbox
	R.send(roster, third, nil, nil)
	check("a command with a paste waits", #roster.outbox == at and quoted.armed ~= nil, quoted.buf.text)
	H.block.event(roster, { ev = "action", act = "paste-mode", value = "r" .. third .. "|p1:file" }, H.cx)
	R.send(roster, third, nil, nil)
	check("after a change of its way it waits again", #roster.outbox == at, tostring(#roster.outbox - at))
	R.send(roster, third, nil, nil)
	check("and the next send sends the command as it is now", #roster.outbox == at + 1 and string.match(roster.outbox[#roster.outbox].payload.text, "^!cat /tmp/simul/paste%-") ~= nil)

	-- A send while a pasted image is still being saved would go without it.
	local Images = require("../../lib/images")
	local fourth = 101
	roster.ui.open, roster.ui.editing = fourth, fourth
	local waiting = roster.ui.drafts[tostring(fourth)]
	waiting.state, waiting.id = "draft", nil
	TextEdit.set(waiting.buf, "what is this?")
	roster.pasting[waiting.buf] = 1
	at = #roster.outbox
	R.send(roster, fourth, nil, nil)
	check("a reply waits for the image", #roster.outbox == at and waiting.buf.text == "what is this?" and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, Images.PASTING, 1, true) ~= nil, tostring(#roster.outbox - at) .. " " .. waiting.state .. " " .. tostring(roster.ui.notice and roster.ui.notice.text))
	roster.pasting[waiting.buf] = nil
	R.send(roster, fourth, nil, nil)
	check("and goes once it is saved", #roster.outbox == at + 1)

	-- "Interrupt and send" keeps its hold while the image is saved.
	waiting.state, waiting.id = "draft", nil
	TextEdit.set(waiting.buf, "do this instead")
	waiting.stopping = true
	for _, one in roster.list.agents do
		if one.pane == fourth then one.state = "idle" end
	end
	roster.pasting[waiting.buf] = 1
	at = #roster.outbox
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	check("interrupt and send holds while the image is saved", #roster.outbox == at and waiting.stopping == true, tostring(#roster.outbox - at))
	roster.pasting[waiting.buf] = nil
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	check("and goes once it is saved", #roster.outbox == at + 1 and waiting.stopping == nil, tostring(#roster.outbox - at))

	-- A menu or quick command leaves no text in the field: it goes at once to
	-- an idle agent, and a working one's held command says why it did not.
	local agent_one
	for _, one in roster.list.agents do
		if one.pane == fourth then agent_one = one end
	end
	for _, state in { "idle", "working" } do
		agent_one.state = state
		waiting.state, waiting.id, waiting.stopping, waiting.after_turn = "draft", nil, nil, nil
		TextEdit.set(waiting.buf, "")
		roster.pasting[waiting.buf] = 1
		roster.ui.notice = nil
		at = #roster.outbox
		R.perform(roster, "cmd", fourth .. ":compact")
		if state == "idle" then
			check("a menu command goes at once beside a saving image", #roster.outbox == at + 1
				and roster.outbox[#roster.outbox].payload.text == "/compact" and waiting.buf.text == "", tostring(#roster.outbox - at) .. " " .. waiting.buf.text)
		else
			check("a working agent's menu command says why, with no text left", #roster.outbox == at and waiting.buf.text == ""
				and waiting.after_turn == nil and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, Images.PASTING, 1, true) ~= nil, waiting.buf.text)
		end
		roster.pasting[waiting.buf] = nil
	end
	agent_one.state = "working"
	roster.settings.actions = { { label = "Compact", prompt = "/compact", when = { "working" } } }
	roster.pasting[waiting.buf] = 1
	roster.ui.notice = nil
	at = #roster.outbox
	-- The earlier send folded this card in Needs you. It now shows the
	-- working agent's quick row, with its field closed.
	roster.leaving_at[fourth], roster.leaving_from[fourth] = nil, nil
	roster.ui.open, roster.ui.editing = fourth, nil
	R.perform(roster, "quick", require("../../lib/v_quick").tap(agent_one, 1, roster.settings.actions[1]))
	check("a held quick command says why, with no text left", #roster.outbox == at and waiting.buf.text == ""
		and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, Images.PASTING, 1, true) ~= nil, waiting.buf.text)
	roster.pasting[waiting.buf] = nil

	R.perform(roster, "new-here", "/work/papyrus", nil, nil)
	local sheet = roster.ui.sheet
	local form = require("../../lib/route").extra(sheet).form
	TextEdit.set(form.prompt, "look")
	roster.pasting[form.prompt] = 1
	roster.ui.notice = nil
	at = #roster.outbox
	R.perform(roster, "sheet-confirm", nil, nil, nil)
	check("a new agent's first message waits for the image", #roster.outbox == at and roster.ui.sheet == sheet and roster.ui.notice ~= nil and string.find(roster.ui.notice.text, Images.PASTING, 1, true) ~= nil)
	roster.ui.sheet = nil

	-- An image in a form's field goes as omp's mention, not as its token.
	local FormAnswers = require("../../lib/form_answers")
	local Form = require("../../lib/form")
	local Ask = require("../../lib/ask")
	local read = Ask.read(require("./json").decode(require("../samples/cards").pills))
	local dialog = Ask.dialog(read)
	local state = FormAnswers.start(Form.parse('<form><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'), dialog, dialog.live)
	local fifth = 103
	roster.ui.open, roster.ui.editing = fifth, fifth
	local agent
	for _, one in roster.list.agents do
		if one.pane == fifth then agent = one end
	end
	agent.state, agent.dialog = "waiting_input", FormAnswers.dialog(state)
	roster.forms[fifth] = state
	roster.ui.answer_input = { pane = fifth, question = agent.dialog.question, key = "f3" }
	local Field = require("../../lib/field")
	local field = Field.of(roster.ui, agent, os.time()).buf
	TextEdit.set(field, Images.ICON .. "#1")
	field.images = { "/tmp/shot.png" }
	-- While it is saved, Submit, Note and a change of field stop: the typed
	-- text stays in its field.
	roster.pasting[field] = 1
	at = #roster.outbox
	for _, act in { "drawer-submit", "drawer-next", "drawer-note", "drawer-other" } do
		R.perform(roster, act, if act == "drawer-other" then fifth .. ":1" else tostring(fifth), nil, nil)
		check(act .. " waits for the image", #roster.outbox == at and field.text == Images.ICON .. "#1" and roster.ui.answer_input.key == "f3", field.text)
	end
	roster.pasting[field] = nil
	R.send(roster, fifth, nil, nil)
	local value = agent.dialog.live.fields[3].value
	check("a form field's image goes as its path", value == "@/tmp/shot.png" and #Field.all(roster.ui) > 0 and next(roster.ui.fields) == nil, tostring(value))
end

return Cases
