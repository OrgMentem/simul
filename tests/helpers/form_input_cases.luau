--!nonstrict
-- Text typed into a card's form field reaches the card's answers, whatever
-- acts next, and a refusal that omp never saw keeps those answers.
local H = require("./focus_runtime")
local Ask = require("../../lib/ask")
local Form = require("../../lib/form")
local FA = require("../../lib/form_answers")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local C = require("../../lib/contracts")
local TextEdit = require("../../lib/textedit")
local json = require("./json")
local cards = require("../samples/cards")
local sample = require("../samples/model")
local Cases = {}

local HTML = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'
local FIELD = "x.a101.scroll.inner.ask.g3.f3.editor"

local function check(name, ok, detail)
	assert(ok, name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	print("ok form input: " .. name)
end

local function copy(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in v do out[k] = copy(x) end
	return out
end

function Cases.run(R)
	local list = copy(sample.list)
	list.at = os.time()
	for _, agent in list.agents do
		if agent.pane == 101 then
			agent.state, agent.lane, agent.dialog = "waiting_input", "needs", Ask.dialog(Ask.read(json.decode(cards.start)))
		end
	end
	local roster = R.init(H.cx, nil)
	FA.source = function() return Form.parse(HTML) end
	local function card() return Model.by_pane(roster.list.agents, 101) end
	local function open(text)
		roster.forms, roster.outbox, roster.ui.answers, roster.ui.answer_input, roster.ui.editing = {}, {}, nil, nil, nil
		roster.ui.drafts = {}
		roster.ui.view, roster.ui.lane, roster.ui.cursor.needs = "agents", "needs", 101
		R.adopt(roster, copy(list), os.time())
		roster.ui.open = 101
		H.clock += 1000
		R.focus(roster, FIELD)
		assert(Model.form_field_open(roster.ui, card()), "the text field opens")
		TextEdit.insert(roster.ui.drafts["101"].buf, text)
	end
	local function stored()
		local store = roster.forms[101]
		local edit = if store ~= nil then store.fields[3].edit else nil
		return if edit ~= nil then edit.text else nil
	end
	local function record()
		for _, r in roster.outbox or {} do
			if r.act == "answer" then return r end
		end
		return nil
	end
	local function sent()
		local r = record()
		for _, field in if r ~= nil then r.payload.form.fields else {} do
			if field.kind == "text" then return field.text end
		end
		return nil
	end

	open("from the menu")
	R.perform(roster, "answer-note", "101:1:1")
	check("a note from the row menu keeps the typed field", stored() == "from the menu", stored())

	open("then go")
	R.perform(roster, "answer-go", "101")
	check("Next or Submit while typing sends the typed text", sent() == "then go", sent())

	open("after a tap away")
	R.perform(roster, "text-leave", "101")
	R.perform(roster, "drawer-submit", "101")
	check("Submit after the field lost the keys sends its text", sent() == "after a tap away", sent())
	check("a text answer names no image", record().payload.images == nil)

	open("look ")
	TextEdit.insert(roster.ui.drafts["101"].buf, require("../../lib/images").attach(roster.ui.drafts["101"].buf, "look ", "/tmp/simul/a.png"))
	R.perform(roster, "answer-go", "101")
	check("an answer with an image says so, for an agent on another host", sent() == "look @/tmp/simul/a.png " and record().payload.images == true, sent())

	local Pastes = require("../../lib/pastes")
	Pastes.set_dir("/p")
	Pastes.use_fs({ exists = function(p) return H.files[p] ~= nil end, write = function(p, t) H.files[p] = t end, read = function(p) return H.files[p] end })
	for mode, path in { file = true, wrapped = false } do
		open("")
		local buf = roster.ui.drafts["101"].buf
		TextEdit.insert(buf, Pastes.attach(buf, string.rep("log line\n", 20), 1000, 1, "g1") :: string)
		Pastes.set_mode(buf, 1, mode)
		R.perform(roster, "answer-go", "101")
		check("so does a long paste as " .. mode .. ": " .. tostring(path), record() ~= nil and (record().payload.images == true) == path
			and (string.find(sent(), "log line", 1, true) == nil) == path, sent())
	end
	Pastes.set_dir(nil)
	Pastes.use_fs(nil)

	open("before a note")
	R.perform(roster, "text-leave", "101")
	R.focus(roster, "x.a101.scroll.inner.ask.g1.note1.target.editor")
	check("a note field opened after a tap away keeps the text", stored() == "before a note", stored())

	open("before an option")
	R.perform(roster, "text-leave", "101")
	R.perform(roster, "answer-field", "101:1:2")
	check("a pick after a tap away keeps the text", stored() == "before an option", stored())

	-- A reload restores the draft without its edit history.
	open("")
	TextEdit.set(roster.ui.drafts["101"].buf, "kept over a reload")
	roster.ui.editing = nil
	R.perform(roster, "drawer-submit", "101")
	check("a restored draft goes at Submit", sent() == "kept over a reload", sent())

	open("")
	R.perform(roster, "drawer-submit", "101")
	check("an untouched field is no edit", record() ~= nil and #record().payload.form.fields == 0)

	open("")
	roster.ui.answer_input.seed = nil
	TextEdit.set(roster.ui.drafts["101"].buf, "as prefilled")
	R.perform(roster, "drawer-submit", "101")
	check("a field open during an update, not typed in since, is no edit", record() ~= nil and #record().payload.form.fields == 0)

	open("kept on refusal")
	R.perform(roster, "drawer-submit", "101")
	R.absorb(roster, record().id, { status = "refused", gen = roster.ui.gen, at = os.time(), detail = "the agent could not be read" })
	check("a refusal before omp holds anything keeps the answers", stored() == "kept on refusal" and card().dialog.live.fields[3].value == "kept on refusal", stored())

	-- The next ask has another card: what was typed stays with its ask.
	open("for the first ask")
	roster.ui.editing = nil
	local following = copy(list)
	for _, agent in following.agents do
		if agent.pane == 101 then agent.dialog.tree.id ..= "-next" end
	end
	R.adopt(roster, following, os.time())
	check("an open field does not pass to the next ask", not Model.form_field_open(roster.ui, card()))

	-- An equal card id, a later field worded differently: the text goes with
	-- its form.
	open("yes, wipe staging")
	R.perform(roster, "text-leave", "101")
	local other = string.gsub(HTML, "<legend>Checks to run</legend>", "<legend>Checks to run</legend><p>Delete production?</p>")
	FA.source = function() return Form.parse(other) end
	R.adopt(roster, copy(list), os.time())
	R.perform(roster, "drawer-submit", "101")
	check("text typed for a form that went is never sent", sent() == nil and roster.ui.drafts["101"].buf.text == "yes, wipe staging", sent())
	R.perform(roster, "drawer-submit", "101")
	check("the next Submit goes without it", record() ~= nil and sent() == nil)
	FA.source = function() return Form.parse(HTML) end

	-- One look without the dialog, or an ask that ends, takes no typed text.
	open("a long answer")
	local gone = copy(list)
	for _, agent in gone.agents do
		if agent.pane == 101 then agent.dialog = nil end
	end
	R.adopt(roster, gone, os.time())
	check("a store that goes leaves the typed text", roster.ui.drafts["101"].buf.text == "a long answer")
	R.adopt(roster, copy(list), os.time())
	R.perform(roster, "drawer-submit", "101")
	check("the same ask shows again and takes it", sent() == "a long answer", sent())

	-- Another card's field that cannot be kept now names its agent.
	local second
	for _, agent in list.agents do
		if second == nil and agent.pane ~= 101 and agent.crew == nil and agent.lane == "idle" then
			agent.state, agent.lane, agent.dialog = "waiting_input", "needs", Ask.dialog(Ask.read(json.decode(cards.start)))
			second = agent.pane
		end
	end
	open("")
	R.perform(roster, "drawer-submit", "101")
	R.focus(roster, FIELD)
	TextEdit.insert(roster.ui.drafts["101"].buf, "late")
	R.select(roster, second)
	roster.ui.notice = nil
	R.focus(roster, "x.a" .. second .. ".scroll.inner.ask.g3.f3.editor")
	local said = roster.ui.notice and roster.ui.notice.text
	check("a field another card holds back names its agent and opens it",
		roster.ui.open == 101 and said == "The answers are on their way (" .. card().title .. ")" and roster.ui.drafts["101"].buf.text == "late", said)

	-- A field of a card whose form can no longer start, or changed, costs
	-- another card nothing.
	local function other_opens(name)
		R.select(roster, second)
		roster.ui.notice = nil
		R.focus(roster, "x.a" .. second .. ".scroll.inner.ask.g3.f3.editor")
		check(name .. ", with no notice", roster.ui.notice == nil, roster.ui.notice and roster.ui.notice.text)
		check(name, roster.ui.answer_input ~= nil and roster.ui.answer_input.pane == second
			and roster.ui.drafts["101"].buf.text == "text of A", roster.ui.drafts["101"].buf.text)
	end
	open("text of A")
	FA.source = function(pane) return if pane == 101 then nil else Form.parse(HTML) end
	R.adopt(roster, copy(list), os.time())
	other_opens("a form that is gone does not hold another card back")
	FA.source = function() return Form.parse(HTML) end
	open("text of A")
	FA.source = function(pane) return Form.parse(if pane == 101 then other else HTML) end
	R.adopt(roster, copy(list), os.time())
	other_opens("a changed form does not cost another card's first tap")

	-- A reload keeps the answers you gave and did not send, but never a
	-- password, and never gives them to another ask.
	local Guard = require("../../lib/update_auto")
	local secret_html = string.gsub(HTML, 'type="text" name="comment"', 'type="password" name="comment"')
	local function holds(v, text)
		if type(v) == "string" then return string.find(v, text, 1, true) ~= nil end
		if type(v) ~= "table" then return false end
		for _, x in v do
			if holds(x, text) then return true end
		end
		return false
	end
	local asked = copy(list)
	local function block(html)
		FA.source = function() return Form.parse(html) end
		local cx = table.clone(H.cx)
		local roster, saved
		cx.save = function() saved = copy(H.block.save(roster)) end
		roster = H.block.init(cx, {}, nil)
		R.adopt(roster, copy(asked), os.time())
		roster.ui.view, roster.ui.lane, roster.ui.open = "agents", "needs", 101
		return roster, function()
			cx:save()
			return saved
		end, function()
			local again = H.block.init(cx, {}, saved)
			return again
		end
	end
	local function open_field(roster, text)
		H.clock += 1000
		R.focus(roster, FIELD)
		TextEdit.insert(roster.ui.drafts["101"].buf, text)
	end

	local first, save, reload = block(HTML)
	local busy
	local publish = Guard.publish_busy
	Guard.publish_busy = function(_, _, value)
		busy = value
		return false
	end
	local function guard()
		busy = nil
		for _ = 1, 4 do R.tick() end
		return busy
	end
	first.outbox = { { id = "x", act = "answer", gen = first.ui.gen, at = os.time() } }
	check("an update waits while a record is on its way", guard() == true, busy)
	first.excess = true
	check("a roster past the limit does not hold an update for its outbox", guard() == false and first.excess, busy)
	first.excess, first.outbox = false, {}
	R.perform(first, "answer-field", "101:1:2")
	open_field(first, "after the backup")
	R.perform(first, "text-leave", "101")
	R.perform(first, "answer-field", "101:2:1")
	first.outbox = {}
	check("an update waits while a form holds answers", guard() == true, busy)
	Guard.publish_busy = publish
	save()
	local again = reload()
	R.adopt(again, copy(asked), os.time())
	local back = again.forms[101]
	check("answers on the card come back after a reload", back ~= nil and back.fields[1].edit.picks[2]
		and back.fields[2].edit.picks[1] and back.fields[3].edit.text == "after the backup")
	check("a reload sends nothing by itself", #again.outbox == 0)

	local other = copy(asked)
	for _, agent in other.agents do
		if agent.pane == 101 then agent.dialog.tree.id = "a later ask" end
	end
	again = reload()
	R.adopt(again, other, os.time())
	check("answers to one ask never go on another", again.forms[101] == nil and #H.block.save(again).forms == 0)

	local done = reload()
	R.adopt(done, copy(asked), os.time())
	R.perform(done, "drawer-submit", "101")
	local sent_record
	for _, r in done.outbox do
		if r.act == "answer" then sent_record = r end
	end
	R.absorb(done, sent_record.id, { status = "done", gen = sent_record.gen, at = os.time() })
	check("answers that went through are not saved", sent_record.act == "answer" and #H.block.save(done).forms == 0)

	local secret, keep, restart = block(secret_html)
	R.perform(secret, "answer-field", "101:1:2")
	open_field(secret, "hunter2")
	check("an open password field is not saved", not holds(keep(), "hunter2"))
	secret.ui.drafts["101"].buf.anchor = 0
	local kept = keep()
	check("a selection in a password field is not saved", not holds(kept, "hunter2"))
	check("an open password field does not come back", kept.view_state.choices.answer_input == nil)
	secret.ui.drafts["101"].buf.anchor = nil
	R.perform(secret, "answer-field", "101:2:1")
	local store = secret.forms[101]
	kept = keep()
	check("a password answer is in the store and not in the saved state", store.fields[3].edit.text == "hunter2"
		and not holds(kept, "hunter2") and #kept.forms == 1)
	table.insert(kept.forms[1].edits, { f = 3, picks = {}, other = false, own = "", text = "planted", notes = {} })
	local reloaded = restart()
	R.adopt(reloaded, copy(asked), os.time())
	check("the other answers come back beside it, and no password does", reloaded.forms[101] ~= nil
		and reloaded.forms[101].fields[1].edit.picks[2] and reloaded.forms[101].fields[3].edit == nil)

	-- Another omp session, or a later wait, is another ask.
	for _, field in { "omp_session", "since" } do
		local changed = copy(asked)
		for _, agent in changed.agents do
			if agent.pane == 101 then agent[field] = if field == "since" then agent.since + 1 else "another" end
		end
		local after = reload()
		R.adopt(after, changed, os.time())
		check("answers do not come back over another " .. field, after.forms[101] == nil)
	end

	-- The form's text can come after the last new list.
	local late = reload()
	local source = FA.source
	FA.source = function() return nil end
	R.adopt(late, copy(asked), os.time())
	FA.source = source
	check("answers wait for the form's text", late.forms[101] == nil)
	R.look(late)
	check("and go back on it with no new list", late.forms[101] ~= nil and late.forms[101].fields[1].edit.picks[2])

	-- A first list on the note step keeps them for the next one.
	local noting = copy(asked)
	for _, agent in noting.agents do
		if agent.pane == 101 then agent.dialog.live.step = "note" end
	end
	local after = reload()
	R.adopt(after, noting, os.time())
	R.adopt(after, copy(asked), os.time())
	check("answers come back after a note step", after.forms[101] ~= nil and after.forms[101].fields[1].edit.picks[2])

	local ended, held = block(secret_html)
	open_field(ended, "hunter2")
	local idle = copy(asked)
	for _, agent in idle.agents do
		if agent.pane == 101 then agent.state, agent.lane, agent.dialog = "idle", "idle", nil end
	end
	R.adopt(ended, idle, os.time())
	local left = ended.ui.drafts["101"]
	check("a password does not stay as a reply when its ask ends", (left == nil or left.buf.text == "") and not holds(held(), "hunter2"))

	-- A field opened again starts from the password it holds: nothing saved
	-- keeps it once the ask ends, whether the draft is cleared there or moves.
	local again, stored = block(secret_html)
	open_field(again, "hunter2")
	R.perform(again, "answer-field", "101:2:1")
	H.clock += 1000
	R.focus(again, FIELD)
	check("the field opens with the password", again.ui.answer_input.seed == "hunter2", again.ui.answer_input.seed)
	R.adopt(again, copy(idle), os.time())
	check("an ended ask leaves no password in the saved state", not holds(stored(), "hunter2"))

	-- One list without the pane keeps the answers, for the same session.
	local Gone = require("../../lib/gone")
	local away = copy(asked)
	for i, agent in away.agents do
		if agent.pane == 101 then table.remove(away.agents, i); break end
	end
	-- A long password (a key, a token) stays text: a paste's file would keep it.
	local long = "sk-SECRET-" .. string.rep("A1b2", 300)
	local function on_disk()
		for path, body in H.files do
			if type(body) == "string" and string.find(body, "sk-SECRET-", 1, true) then return path end
		end
		return nil
	end
	require("../../lib/pastes").set_dir("/tmp/simul")
	local pasted = block(secret_html)
	R.perform(pasted, "answer-field", "101:2:1")
	H.clock += 1000
	R.focus(pasted, FIELD)
	local draft = pasted.ui.drafts["101"]
	H.block.key(pasted, { name = "paste", text = long }, H.cx)
	check("a long paste into a password field makes no file", draft.secret and draft.buf.text == long and draft.buf.pastes == nil and on_disk() == nil, on_disk())
	H.block.event(pasted, { ev = "edit", id = R.card(pasted, Model.by_pane(pasted.list.agents, 101)) .. ".scroll.inner.ask.g3.f3.editor", from = 0, to = #long, len = #long, text = long .. "2", cursor = #long + 1 }, H.cx)
	check("nor does one over a selection", draft.buf.text == long .. "2" and draft.buf.pastes == nil and on_disk() == nil, on_disk())
	H.block.key(pasted, { name = "paste", text = "" }, H.cx)
	check("an image pasted into a password field goes nowhere", draft.buf.text == long .. "2" and draft.buf.images == nil)
	FA.source = function() return Form.parse(HTML) end
	local function answered()
		local roster, save, reload = block(HTML)
		R.perform(roster, "answer-field", "101:1:2")
		return roster, save, reload
	end
	local one, save_one, reload_one = answered()
	R.adopt(one, copy(away), os.time())
	check("answers stay over a list without their pane", one.forms[101] ~= nil and #save_one().forms == 1)
	R.adopt(one, copy(asked), os.time())
	check("and are on the card when it comes back", one.forms[101] ~= nil and one.forms[101].fields[1].edit.picks[2])
	R.adopt(one, copy(away), os.time())
	one.absent[101] = os.time() - Gone.LIMIT_S
	R.adopt(one, copy(away), os.time())
	check("answers of a pane that is gone go", one.forms[101] == nil)
	one = answered()
	R.adopt(one, copy(away), os.time())
	local restarted = copy(asked)
	for _, agent in restarted.agents do
		if agent.pane == 101 then agent.omp_session = "another" end
	end
	R.adopt(one, restarted, os.time())
	check("another session never gets them", one.forms[101] == nil)

	-- No new list: a look still ends the form of a pane that is gone, so it
	-- holds no update back.
	one = answered()
	R.adopt(one, copy(away), os.time())
	one.outbox, one.ui.drafts = {}, {}
	local function holds_update()
		return Guard.holds({ one }, function(draft) return draft.buf.text end, function() return nil end)
	end
	check("a form of a missing pane holds an update back while it waits", holds_update())
	one.absent[101] = os.time() - Gone.LIMIT_S
	R.look(one)
	check("a look ends the form of a pane that is gone, and the update goes", one.forms[101] == nil and not holds_update())

	local two, save_two, reload_two = answered()
	save_two()
	two = reload_two()
	R.adopt(two, copy(away), os.time())
	R.adopt(two, copy(asked), os.time())
	check("saved answers wait over a list without their pane", two.forms[101] ~= nil and two.forms[101].fields[1].edit.picks[2])

	-- A form's field takes the reply field: a held reply does not send its text.
	local held = block(HTML)
	local reply = Reply.draft(held.ui, Model.by_pane(held.list.agents, 101), os.time())
	TextEdit.set(reply.buf, "stop and do X")
	reply.stopping, reply.held_source = true, "typed"
	H.clock += 1000
	R.focus(held, FIELD)
	check("a form's field ends a held reply", reply.stopping == nil, reply.buf.text)

	-- So do a form's note field and Back from one of its fields.
	held = block(HTML)
	reply = Reply.draft(held.ui, Model.by_pane(held.list.agents, 101), os.time())
	TextEdit.set(reply.buf, "stop and do X")
	reply.stopping, reply.held_source = true, "typed"
	R.perform(held, "answer-note", "101:1:2")
	check("a form's note field ends a held reply", held.ui.answer_input ~= nil and reply.stopping == nil, reply.buf.text)
	reply.stopping, reply.held_source = true, "typed"
	R.perform(held, "answer-back", "101")
	check("Back from a field ends a held reply", held.ui.answer_input == nil and reply.stopping == nil and reply.buf.text == "")

	-- A dialog's field takes the reply field: a typed reply waits in a row.
	local asking = copy(asked)
	local function typed(html, open_with)
		local roster, save = block(html)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "my long typed reply")
		draft.buf.images = { "/tmp/shot.png" }
		open_with(roster)
		return roster, draft, save
	end
	local function row(draft)
		local flight = (draft.flights or {})[1]
		return flight ~= nil and flight.text == "my long typed reply" and flight.state == "not_sent" and flight.images ~= nil
	end
	for name, open_with in {
		["text field"] = function(roster)
			H.clock += 1000
			R.focus(roster, FIELD)
		end,
		["note field"] = function(roster) R.perform(roster, "answer-note", "101:1:2") end,
	} do
		local roster, draft, save = typed(HTML, open_with)
		check("a form's " .. name .. " keeps the typed reply in a row", row(draft) and draft.buf.text ~= "my long typed reply", draft.buf.text)
		R.perform(roster, "answer-back", "101")
		local sends = 0
		for _, r in roster.outbox do
			if r.act == "send" or r.act == "answer" then sends += 1 end
		end
		check("Back from the " .. name .. " leaves the row and sends nothing", row(draft) and draft.buf.text == "" and sends == 0, draft.buf.text)
		local saved = save()
		check("the row is saved (" .. name .. ")", holds(saved.drafts, "my long typed reply"))
	end
	-- Moving between fields never makes a row of a field's own text.
	local roster, draft = typed(HTML, function(r)
		H.clock += 1000
		R.focus(r, FIELD)
	end)
	TextEdit.insert(draft.buf, "an answer")
	R.perform(roster, "text-leave", "101")
	H.clock += 1000
	R.focus(roster, FIELD)
	check("a tap back into the open field leaves its text there", #draft.flights == 1 and string.find(draft.buf.text, "an answer", 1, true) ~= nil, draft.buf.text)
	R.perform(roster, "answer-note", "101:1:2")
	check("a field's text does not become a row", #draft.flights == 1, tostring(#draft.flights))
	-- omp's own questions: Other… and a note take the field the same way.
	local choice = copy(list)
	for _, agent in choice.agents do
		if agent.pane == 101 then
			agent.state, agent.lane = "waiting_input", "needs"
			agent.dialog = { question = "Ship it?", options = { "no", "yes" }, live = { step = "question", multi = false, picked = {}, other = true } }
		end
	end
	for name, open_with in {
		["Other"] = function(r) R.perform(r, "answer-other", "101") end,
		["an option's note"] = function(r) R.perform(r, "answer-note", "101:1") end,
	} do
		local roster = block(HTML)
		R.adopt(roster, copy(choice), os.time())
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "my long typed reply")
		draft.buf.images = { "/tmp/shot.png" }
		open_with(roster)
		check(name .. " keeps the typed reply in a row", roster.ui.answer_input ~= nil and row(draft) and draft.buf.text == "", draft.buf.text)
		R.perform(roster, "answer-back", "101")
		check("Back from " .. name .. " leaves the row", row(draft))
	end
	-- A send on its way keeps the reply field until it has an outcome.
	local fields = {
		["text field"] = function(r)
			H.clock += 1000
			R.focus(r, FIELD)
		end,
		["note field"] = function(r) R.perform(r, "answer-note", "101:1:2") end,
		["Other"] = function(r) R.perform(r, "answer-other", "101") end,
	}
	for name, open_with in fields do
		for _, outcome in { "sent", "not_sent" } do
			local roster = block(HTML)
			if name == "Other" then R.adopt(roster, copy(choice), os.time()) end
			local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
			TextEdit.set(draft.buf, "first message and more")
			draft.id, draft.state, draft.sent_text = "s.1", "sending", "first message"
			open_with(roster)
			check(name .. " waits for a send on its way (" .. outcome .. ")", roster.ui.answer_input == nil
				and draft.buf.text == "first message and more" and roster.ui.notice.text == "Your last reply is still on its way", draft.buf.text)
			Reply.on_ack(draft, { status = outcome, gen = "g", at = os.time() })
			open_with(roster)
			local flight = (draft.flights or {})[1]
			check(name .. " opens after the outcome (" .. outcome .. ")", roster.ui.answer_input ~= nil and flight ~= nil
				and string.find(flight.text, "and more", 1, true) ~= nil, draft.buf.text)
		end
	end

	-- A card's draft is older than its send: age ends no wait and marks nothing.
	local function sending(text, sent, state)
		local roster = block(HTML)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, text)
		draft.id, draft.state, draft.sent_text, draft.at = "s.2", state, sent, os.time() - 3600
		H.clock += 1000
		R.focus(roster, FIELD)
		return roster, draft
	end
	local roster, draft = sending("first message and more", "first message", "sending")
	check("an old draft just sent waits, with no warning", roster.ui.answer_input == nil and draft.state == "sending" and draft.flights == nil, draft.state)

	-- A command omp works on has left the field: what is there waits in a row.
	roster, draft = sending("next words", "/handoff", "confirming")
	local flight = (draft.flights or {})[1]
	check("a running /handoff keeps its state and the field opens", roster.ui.answer_input ~= nil and draft.state == "confirming"
		and flight ~= nil and flight.text == "next words" and flight.state == "not_sent", draft.state)
	Reply.on_ack(draft, { status = "sent", gen = "g", at = os.time() })
	check("and takes its late outcome", draft.state == "sent" and draft.flights[1].text == "next words", draft.state)

	-- An open Edit message holds no answer back: the question's field ends it
	-- and keeps the edit and the reply it was put above.
	local Resend = require("../../lib/resend")
	local function editing(own)
		local roster = block(HTML)
		R.adopt(roster, copy(choice), os.time())
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "earlier reply")
		Resend.start(draft, "the sent message", "1.000")
		if own then TextEdit.set(draft.buf, "the message, edited") end
		return roster, draft
	end
	local function answers(roster)
		local n = 0
		for _, r in roster.outbox do
			if r.act == "answer" and r.payload.text == "my answer" then n += 1 end
		end
		return n
	end
	local asking_roster, edit = editing(true)
	R.perform(asking_roster, "answer-other", "101")
	local rows = edit.flights or {}
	check("a question's field ends an unstarted edit and keeps both texts", edit.resend == nil and #rows == 2
		and rows[1].text == "earlier reply" and rows[2].text == "the message, edited", tostring(#rows))
	asking_roster, edit = editing(false)
	R.perform(asking_roster, "answer-other", "101")
	check("an unedited prompt holds the reply already", #edit.flights == 1
		and string.find(edit.flights[1].text, "earlier reply", 1, true) ~= nil)

	-- omp's own field already open, with the edit still there.
	local custom = copy(choice)
	for _, agent in custom.agents do
		if agent.pane == 101 then agent.dialog.live = { step = "custom", multi = false, picked = {}, other = true } end
	end
	asking_roster, edit = editing(true)
	R.adopt(asking_roster, custom, os.time())
	TextEdit.set(edit.buf, "my answer")
	R.send(asking_roster, 101, nil)
	check("an answer goes while an edit is open", answers(asking_roster) == 1, asking_roster.ui.notice and asking_roster.ui.notice.text)
	check("and ends the edit, the reply under it in a row", edit.resend == nil and edit.flights ~= nil
		and edit.flights[1].text == "earlier reply", edit.resend and "still editing")

	-- The card no longer shows the message: the edit ends, the reply stays.
	asking_roster, edit = editing(true)
	local idle_now = copy(list)
	for _, agent in idle_now.agents do
		if agent.pane == 101 then agent.state, agent.lane, agent.dialog = "idle", "idle", nil end
	end
	R.adopt(asking_roster, idle_now, os.time())
	R.send(asking_roster, 101, nil)
	check("a message gone at send keeps the earlier reply", edit.resend == nil and edit.flights ~= nil
		and edit.flights[1].text == "earlier reply" and edit.buf.text == "the message, edited", edit.buf.text)

	for _, stage in { "going", "ready" } do
		for name, value in { ["answer-other"] = "101", ["answer-note"] = "101:1" } do
			asking_roster, edit = editing(true)
			edit.rewinding, edit.resend.going, edit.resend.ready = os.time(), os.time(), if stage == "ready" then true else nil
			R.perform(asking_roster, name, value)
			check("an edit " .. stage .. " keeps the field from " .. name, asking_roster.ui.answer_input == nil and edit.resend ~= nil
				and edit.buf.text == "the message, edited" and edit.flights == nil, edit.buf.text)
		end
		-- omp's own field is open already: Back leaves the edit its text.
		asking_roster, edit = editing(true)
		edit.rewinding, edit.resend.going, edit.resend.ready = os.time(), os.time(), if stage == "ready" then true else nil
		R.adopt(asking_roster, copy(custom), os.time())
		R.perform(asking_roster, "answer-back", "101")
		check("Back leaves an edit " .. stage .. " its text", edit.buf.text == "the message, edited", edit.buf.text)
	end

	-- The pen over text typed for a console: it waits in a row with its
	-- console, and the edit starts in an empty field.
	local console_roster = block(HTML)
	local console_draft = Reply.draft(console_roster.ui, Model.by_pane(console_roster.list.agents, 101), os.time())
	TextEdit.set(console_draft.buf, "yes")
	console_draft.console = { id = "c1", text = "yes" }
	Resend.start(console_draft, "the sent message", "1.000")
	local parked = (console_draft.flights or {})[1]
	check("an edit leaves console text in a row with its console", console_draft.buf.text == "the sent message"
		and parked ~= nil and parked.text == "yes" and parked.console.id == "c1", console_draft.buf.text)
	Resend.cancel(console_draft)
	check("Cancel keeps it in the row", console_draft.buf.text == "" and #console_draft.flights == 1, console_draft.buf.text)

	-- An edit beside such a row still goes.
	local sends_roster = block(HTML)
	local idle_one = copy(list)
	for _, agent in idle_one.agents do
		if agent.pane == 101 then agent.state, agent.lane, agent.dialog = "idle", "idle", nil end
	end
	R.adopt(sends_roster, idle_one, os.time())
	local beside = Reply.draft(sends_roster.ui, Model.by_pane(sends_roster.list.agents, 101), os.time())
	beside.flights = { { id = "r", text = "yes", state = "not_sent", at = 1 } }
	Resend.start(beside, "the sent message", "1.000")
	R.send(sends_roster, 101, nil)
	check("a row that did not go holds no edit back", sends_roster.ui.notice == nil
		or sends_roster.ui.notice.text ~= "Wait for the current send to finish, then send your edit", sends_roster.ui.notice and sends_roster.ui.notice.text)

	-- Back never empties a reply that is on its way.
	local away = block(HTML)
	R.adopt(away, copy(choice), os.time())
	local sending = Reply.draft(away.ui, Model.by_pane(away.list.agents, 101), os.time())
	TextEdit.set(sending.buf, "my whole long reply")
	sending.id, sending.state, sending.sent_text = "s.3", "sending", "my whole long reply"
	local custom_now = copy(choice)
	for _, agent in custom_now.agents do
		if agent.pane == 101 then agent.dialog.live = { step = "custom", multi = false, picked = {}, other = true } end
	end
	R.adopt(away, custom_now, os.time())
	R.perform(away, "answer-back", "101")
	check("Back keeps a reply on its way", sending.buf.text == "my whole long reply", sending.buf.text)

	-- A quick reply on its way is not in the field: a form's field empties all
	-- the same, and a password never stays, is saved or goes with a Send.
	local secret_html2 = string.gsub(HTML, 'type="text" name="comment"', 'type="password" name="comment"')
	for name, close in {
		["Save"] = function(r) R.perform(r, "answer-field", "101:2:1") end,
		["Back"] = function(r) R.perform(r, "answer-back", "101") end,
		["a replaced ask"] = function(r)
			local next_ask = copy(asked)
			for _, agent in next_ask.agents do
				if agent.pane == 101 then agent.state, agent.lane, agent.dialog = "idle", "idle", nil end
			end
			R.adopt(r, next_ask, os.time())
		end,
		["a reload"] = function() end,
	} do
		local roster, save, reload = block(secret_html2)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		draft.id, draft.state, draft.sent_text = "q.1", "sending", "continue"
		H.clock += 1000
		R.focus(roster, FIELD)
		TextEdit.insert(draft.buf, "hunter2")
		close(roster)
		local saved = save()
		if name == "a reload" then
			roster = reload()
			R.adopt(roster, copy(asked), os.time())
			draft = roster.ui.drafts["101"]
		end
		local left = if draft ~= nil then draft.buf.text else ""
		check("a password is gone after " .. name .. " with a quick reply on its way", left == "" and not holds(saved, "hunter2"), left)
		if draft ~= nil then
			Reply.on_ack(draft, { status = "sent", gen = "g", at = os.time() })
			R.send(roster, 101, nil)
		end
		local sent = false
		for _, r in roster.outbox do
			if r.payload ~= nil and r.act == "send" and r.payload.text == "hunter2" then sent = true end
		end
		check("and no Send holds it (" .. name .. ")", not sent)
	end

	-- omp's own field, with a quick reply on its way, holds no reply of yours.
	local own_field = block(HTML)
	R.adopt(own_field, copy(choice), os.time())
	local quick_draft = Reply.draft(own_field.ui, Model.by_pane(own_field.list.agents, 101), os.time())
	quick_draft.id, quick_draft.state, quick_draft.sent_text = "q.2", "sending", "continue"
	local custom_quick = copy(choice)
	for _, agent in custom_quick.agents do
		if agent.pane == 101 then agent.dialog.live = { step = "custom", multi = false, picked = {}, other = true } end
	end
	R.adopt(own_field, custom_quick, os.time())
	TextEdit.set(quick_draft.buf, "an answer I drop")
	R.perform(own_field, "answer-back", "101")
	check("Back from omp's field empties it beside a quick reply on its way", quick_draft.buf.text == "", quick_draft.buf.text)

	-- A reply you changed while it was on its way stays over Back.
	local changed_roster = block(HTML)
	R.adopt(changed_roster, copy(choice), os.time())
	local changed_draft = Reply.draft(changed_roster.ui, Model.by_pane(changed_roster.list.agents, 101), os.time())
	TextEdit.set(changed_draft.buf, "my own long reply")
	changed_draft.id, changed_draft.state, changed_draft.sent_text = "s.4", "sending", "my long reply"
	R.adopt(changed_roster, copy(custom_quick), os.time())
	R.perform(changed_roster, "answer-back", "101")
	check("Back keeps a reply you changed while it was on its way", changed_draft.buf.text == "my own long reply", changed_draft.buf.text)

	-- No row's pencil moves a password out of its field.
	local typing = block(secret_html2)
	H.clock += 1000
	R.focus(typing, FIELD)
	local pw = typing.ui.drafts["101"]
	TextEdit.insert(pw.buf, "hunter2")
	pw.flights = { { id = "f", text = "yes", state = "not_sent", at = 1, console = { id = "c1", text = "yes" } } }
	R.perform(typing, "recall", "101:f")
	check("a row's pencil leaves a password field alone", pw.buf.text == "hunter2" and pw.secret == true and #pw.flights == 1
		and typing.ui.notice.text == "Finish the password field first", pw.buf.text)

	-- A field after a password field takes no password mark along.
	local marked = block(secret_html2)
	H.clock += 1000
	R.focus(marked, FIELD)
	R.perform(marked, "answer-field", "101:2:1")
	local unmarked = marked.ui.drafts["101"]
	check("a saved password field leaves no mark on the reply field", unmarked == nil or unmarked.secret == nil)

	-- The pencil on a row ends an unstarted edit: no Cancel undoes it.
	local pencil = block(HTML)
	local edited = Reply.draft(pencil.ui, Model.by_pane(pencil.list.agents, 101), os.time())
	TextEdit.set(edited.buf, "yes")
	edited.console = { id = "c1", text = "yes" }
	Resend.start(edited, "the sent message", "1.000")
	TextEdit.set(edited.buf, "the edit")
	Reply.take(edited, edited.flights[1].id)
	Resend.cancel(edited)
	check("Cancel after the pencil deletes no console text", edited.resend == nil and edited.buf.text == "yes"
		and Reply.console(edited) == "c1" and edited.flights[1].text == "the edit", edited.buf.text)

	-- However the reply is changed under omp's field, Back keeps what stands
	-- there: also after a reload, and after an earlier field of the card.
	local noted = copy(choice)
	for _, agent in noted.agents do
		if agent.pane == 101 then agent.dialog.live = { step = "note", multi = false, picked = {}, other = true } end
	end
	for name, case in {
		["a backspace"] = { "my whole long repl" },
		["a change in the middle"] = { "my whole x long reply" },
		["a reload"] = { "my whole long repl", reload = true },
		["an earlier field of the card"] = { "my whole long repl", earlier = true },
	} do
		local roster, save, reload = block(HTML)
		R.adopt(roster, copy(choice), os.time())
		if case.earlier then
			R.perform(roster, "answer-other", "101")
			R.adopt(roster, copy(custom_quick), os.time())
			R.perform(roster, "answer-back", "101")
			R.adopt(roster, copy(choice), os.time())
			roster.ui.answers = nil
		end
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "my whole long reply")
		R.adopt(roster, copy(noted), os.time())
		TextEdit.set(draft.buf, case[1])
		if case.reload then
			save()
			roster = reload()
			R.adopt(roster, copy(noted), os.time())
			draft = roster.ui.drafts["101"]
		end
		R.perform(roster, "answer-back", "101")
		local flight = (draft.flights or {})[1]
		check("Back keeps a reply after " .. name, flight ~= nil and flight.text == case[1], flight and flight.text or draft.buf.text)
	end

	-- A field this card asked for had its reply set aside: the text typed into
	-- it, also before omp shows it, goes with Back.
	local own_card = block(HTML)
	R.adopt(own_card, copy(choice), os.time())
	R.perform(own_card, "answer-other", "101")
	-- A list that still shows the question comes before omp's field.
	R.adopt(own_card, copy(choice), os.time())
	local card_draft = own_card.ui.drafts["101"]
	TextEdit.set(card_draft.buf, "an answer I drop")
	R.adopt(own_card, copy(custom_quick), os.time())
	-- omp took the pick: the answer is no longer on its way.
	for _, r in own_card.outbox do
		if r.act == "answer" then R.absorb(own_card, r.id, { status = "done", gen = r.gen, at = os.time() }) end
	end
	R.adopt(own_card, copy(custom_quick), os.time())
	R.perform(own_card, "answer-back", "101")
	check("Back drops an answer typed into the card's own field", card_draft.buf.text == "" and card_draft.flights == nil, card_draft.buf.text)

	-- A second Back, after the changed reply's send failed, keeps it too.
	local twice = block(HTML)
	R.adopt(twice, copy(choice), os.time())
	local failed_draft = Reply.draft(twice.ui, Model.by_pane(twice.list.agents, 101), os.time())
	TextEdit.set(failed_draft.buf, "my own reply")
	failed_draft.id, failed_draft.state, failed_draft.sent_text = "s.5", "sending", "my reply"
	R.adopt(twice, copy(custom_quick), os.time())
	R.perform(twice, "answer-back", "101")
	-- omp refuses the Back, and the send does not arrive.
	for _, r in twice.outbox do
		if r.act == "answer" then R.absorb(twice, r.id, { status = "refused", gen = r.gen, at = os.time() }) end
	end
	Reply.on_ack(failed_draft, { status = "not_sent", gen = "g", at = os.time() })
	R.adopt(twice, copy(custom_quick), os.time())
	R.perform(twice, "answer-back", "101")
	local moved_row = (failed_draft.flights or {})[1]
	check("a second Back keeps a changed reply whose send failed", moved_row ~= nil and moved_row.text == "my own reply", failed_draft.buf.text)

	-- Back from omp's own field keeps the reply that was there before it.
	local own = copy(choice)
	for _, agent in own.agents do
		if agent.pane == 101 then agent.dialog.live = { step = "custom", multi = false, picked = {}, other = true } end
	end
	for _, before in { true, false } do
		local roster = block(HTML)
		R.adopt(roster, copy(choice), os.time())
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		if before then TextEdit.set(draft.buf, "my long typed reply") end
		R.adopt(roster, copy(own), os.time())
		if not before then TextEdit.set(draft.buf, "an answer I drop") end
		R.adopt(roster, copy(own), os.time())
		R.perform(roster, "answer-back", "101")
		local flight = (draft.flights or {})[1]
		check("Back from omp's field, a reply typed " .. (if before then "before it stays" else "in it goes"),
			draft.buf.text == "" and (flight ~= nil) == before, draft.buf.text)
	end
	FA.source = function() return Form.parse(HTML) end
end

return Cases
