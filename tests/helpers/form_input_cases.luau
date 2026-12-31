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
local Field = require("../../lib/field")
local Cases = {}

-- The draft of the field the card of `pane` offers now.
local function shown(roster, pane)
	return (Field.of(roster.ui, Model.by_pane(roster.list.agents, pane or 101), os.time()))
end

local HTML = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'
-- The fallback rows also work without the drawer, including before a draw.
local function field_path(roster, pane, group, key)
	local agent = Model.by_pane(roster.list.agents, pane or 101)
	local stamp = require("../../lib/ask_keys").field_id(agent, agent.dialog, agent.dialog.live)
	return C.path_card(agent.lane, agent.pane) .. ".scroll.inner.ask.g" .. (group or 3) .. stamp .. "." .. (key or "f3") .. ".editor"
end

local function form_button(roster, act)
	local Fake = require("./fake_ui")
	local main = H.block.view(roster, H.cx).main
	local prefix = act .. "=101:"
	local button = assert(Fake.find(main, function(node)
		return string.sub(Fake.act(node) or "", 1, #prefix) == prefix
	end), act)
	return { ev = "action", act = Fake.act(button), id = Fake.event_id(main, button, "main") }
end

local function cancel_form(roster)
	local click = form_button(roster, "drawer-cancel")
	H.clock += 1000
	H.block.event(roster, click, H.cx)
end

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
		roster.ui.drafts, roster.ui.fields = {}, {}
		roster.ui.view, roster.ui.lane, roster.ui.cursor.needs = "agents", "needs", 101
		R.adopt(roster, copy(list), os.time())
		roster.ui.open = 101
		H.clock += 1000
		R.focus(roster, field_path(roster))
		assert(Model.form_field_open(roster.ui, card()), "the text field opens")
		TextEdit.insert(shown(roster).buf, text)
	end
	local function stored()
		local store = roster.forms[101]
		local edit = if store ~= nil then store.fields[3].ch else nil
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
		for _, field in if r ~= nil then r.payload.form.changes else {} do
			if field.text ~= nil then return field.text end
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
	TextEdit.insert(shown(roster).buf, require("../../lib/images").attach(shown(roster).buf, "look ", "/tmp/simul/a.png"))
	R.perform(roster, "answer-go", "101")
	check("an answer with an image says so, for an agent on another host", sent() == "look @/tmp/simul/a.png " and record().payload.images == true, sent())

	local Pastes = require("../../lib/pastes")
	Pastes.set_dir("/p")
	Pastes.use_fs({ exists = function(p) return H.files[p] ~= nil end, write = function(p, t) H.files[p] = t end, read = function(p) return H.files[p] end })
	for mode, path in { file = true, wrapped = false } do
		open("")
		local buf = shown(roster).buf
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
	R.focus(roster, field_path(roster, 101, 1, "note1.target"))
	check("a note field opened after a tap away keeps the text", stored() == "before a note", stored())

	open("before an option")
	R.perform(roster, "text-leave", "101")
	R.perform(roster, "answer-field", "101:1:2")
	check("a pick after a tap away keeps the text", stored() == "before an option", stored())

	-- A reload restores the draft without its edit history.
	open("")
	TextEdit.set(shown(roster).buf, "kept over a reload")
	roster.ui.editing = nil
	R.perform(roster, "drawer-submit", "101")
	check("a restored draft goes at Submit", sent() == "kept over a reload", sent())

	open("")
	R.perform(roster, "drawer-submit", "101")
	check("an untouched field is no edit", record() ~= nil and #record().payload.form.changes == 0)

	open("kept on refusal")
	R.perform(roster, "drawer-submit", "101")
	R.absorb(roster, record().id, { status = "refused", gen = roster.ui.gen, at = os.time(), detail = "the agent could not be read" })
	check("a refusal before omp holds anything keeps the answers", stored() == "kept on refusal" and card().dialog.live.fields[3].value == "kept on refusal", stored())

	do
		for _, status in { "refused", "failed", "lost", "done" } do
			open("keep until cancelled")
			local root = card().dialog.tree.id
			cancel_form(roster)
			local cancel = assert(record())
			check("Cancel names its form and keeps the pending edit", cancel.payload.cancel and cancel.payload.ask == root
				and stored() == "keep until cancelled" and #H.block.save(roster).forms == 1)
			if status == "lost" then
				R.acks(roster, cancel.at + C.TIME.receipt_timeout_s + 1)
			else
				R.absorb(roster, cancel.id, { status = status, gen = cancel.gen, at = os.time() })
			end
			if status == "done" then
				check("a confirmed Cancel discards the edit", roster.forms[101] == nil and #H.block.save(roster).forms == 0
					and card().dialog.live.fields[3].value ~= "keep until cancelled")
			else
				check("a " .. status .. " Cancel keeps the edit on the card", record() == nil and stored() == "keep until cancelled"
					and card().dialog.live.fields[3].value == stored())
				R.perform(roster, "drawer-submit", "101")
				check("Submit after a " .. status .. " Cancel sends that edit", sent() == "keep until cancelled", sent())
			end
		end
	end

	-- The next ask has another card: what was typed stays with its ask.
	open("for the first ask")
	roster.ui.editing = nil
	local following = copy(list)
	for _, agent in following.agents do
		if agent.pane == 101 then agent.dialog.tree.id ..= "-next" end
	end
	R.adopt(roster, following, os.time())
	check("an open field does not pass to the next ask", not Model.form_field_open(roster.ui, card()))
	local function row()
		local draft = roster.ui.drafts["101"]
		return if draft ~= nil and draft.flights ~= nil then draft.flights[1] else nil
	end
	check("its text waits in a row that says why", row() ~= nil and row().text == "for the first ask" and row().state == "not_sent"
		and row().detail == "Not sent: typed for a question" and roster.ui.drafts["101"].buf.text == "", row() and row().detail)

	-- An equal card id, a later field worded differently: the text goes with
	-- its form.
	open("yes, wipe staging")
	R.perform(roster, "text-leave", "101")
	local other = string.gsub(HTML, "<legend>Checks to run</legend>", "<legend>Checks to run</legend><p>Delete production?</p>")
	FA.source = function() return Form.parse(other) end
	R.adopt(roster, copy(list), os.time())
	R.perform(roster, "drawer-submit", "101")
	check("text typed for a form that went is never sent", sent() == nil and row() ~= nil and row().text == "yes, wipe staging"
		and roster.ui.drafts["101"].buf.text == "", sent())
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
	check("a store that goes keeps the typed text for its question", Field.typed(roster.ui, 101) == "a long answer"
		and (roster.ui.drafts["101"] == nil or roster.ui.drafts["101"].buf.text == ""))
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
	R.focus(roster, field_path(roster))
	TextEdit.insert(shown(roster).buf, "late")
	R.select(roster, second)
	roster.ui.notice = nil
	R.focus(roster, field_path(roster, second))
	local said = roster.ui.notice and roster.ui.notice.text
	check("a field another card holds back names its agent and opens it",
		roster.ui.open == 101 and said == "The answers are on their way (" .. card().title .. ")" and shown(roster).buf.text == "late", said)

	-- A field of a card whose form can no longer start, or changed, costs
	-- another card nothing.
	local function other_opens(name)
		R.select(roster, second)
		roster.ui.notice = nil
		R.focus(roster, field_path(roster, second))
		check(name .. ", with no notice", roster.ui.notice == nil, roster.ui.notice and roster.ui.notice.text)
		check(name, roster.ui.answer_input ~= nil and roster.ui.answer_input.pane == second
			and (Field.typed(roster.ui, 101) == "text of A" or (row() ~= nil and row().text == "text of A")), Field.typed(roster.ui, 101))
	end
	-- Only a known session tells that the wait is the same.
	local function session(id: string?)
		for _, agent in list.agents do
			if agent.pane == 101 then agent.omp_session = id end
		end
	end
	session("s101")
	open("text of A")
	FA.source = function(pane) return if pane == 101 then nil else Form.parse(HTML) end
	R.adopt(roster, copy(list), os.time())
	check("a form whose source is lost stays while its ask is open", roster.forms[101] ~= nil and Field.typed(roster.ui, 101) == "text of A", Field.typed(roster.ui, 101))
	local replaced = copy(list)
	for _, agent in replaced.agents do
		if agent.pane == 101 then agent.dialog.tree.id = "another-ask" end
	end
	R.adopt(roster, replaced, os.time())
	other_opens("a form that is gone does not hold another card back")
	session(nil)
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
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, text)
	end

	-- Take the same field paths, menu ids and header acts as the client.
	do
		local Fake = require("./fake_ui")
		local function drawn(r)
			local main = H.block.view(r, H.cx).main
			local card = assert(Fake.by_key(main, "a101"))
			local function focus(node)
				return { ev = "focus", id = assert(Fake.event_id(main, assert(Fake.by_key(node, "editor")), "main")) }
			end
			local function tap(key)
				return Fake.find(card, function(node) return string.find(node.p.key or "", key, 1, true) == 1 end)
			end
			local note = Fake.find(card, function(node)
				local menu = node.p.actions and node.p.actions.menu
				return menu and menu[1] and string.find(menu[1].id or "", "answer-note=101:2:1", 1, true) == 1
			end)
			local other = tap("keep-drawer-other=101:1")
			return {
				text = focus(assert(Fake.by_key(card, "f3"))),
				other = other and focus(other),
				note = note and { ev = "action", act = note.p.actions.menu[1].id, id = Fake.event_id(main, note, "main") },
			}, card
		end
		local function send(r, event)
			H.clock += 1000
			H.block.event(r, assert(event), H.cx)
		end
		local function head(r, pane)
			local main = H.block.view(r, H.cx).main
			local title = assert(Fake.find(main, function(node) return Fake.act(node) == "head=" .. pane and node.p.key == "main" end))
			send(r, { ev = "action", act = Fake.act(title), id = Fake.event_id(main, title, "main") })
		end
		local function answer(r)
			for _, rec in r.outbox do
				if rec.act == "answer" then return rec.payload end
			end
			return nil
		end

		local r = block(HTML)
		local expected = {}
		for _, kind in { "text", "other", "note" } do
			local long = string.rep(kind, 180) .. " end"
			send(r, drawn(r)[kind])
			assert(r.ui.editing == 101)
			TextEdit.insert(shown(r).buf, long)
			R.perform(r, "send", "101")
			send(r, drawn(r)[kind])
			local buf = shown(r).buf
			check(kind .. " reopens beyond the clipped preview", buf.text == long, #buf.text)
			buf.cursor = 1
			TextEdit.insert(buf, "!")
			expected[kind] = string.sub(long, 1, 1) .. "!" .. string.sub(long, 2)
			R.perform(r, "send", "101")
		end
		R.perform(r, "drawer-submit", "101")
		local submitted = assert(answer(r), "no form submitted").form.changes
		check("Submit keeps the tails of the answer, Other and note", #submitted == 3 and submitted[1].own == expected.other
			and submitted[2].notes["1"] == expected.note and submitted[3].text == expected.text)

		r = block(HTML)
		local events, card = drawn(r)
		local function count(node)
			local progress = assert(Fake.by_key(node, "progress"))
			return tonumber(string.match(progress.p.spans[1].t, "^%d+"))
		end
		local before = count(card)
		send(r, events.text)
		TextEdit.insert(shown(r).buf, "keep this answer")
		head(r, 102)
		check("a title switches cards without submitting", r.ui.open == 102 and r.ui.editing == nil and answer(r) == nil)
		head(r, 101)
		events, card = drawn(r)
		check("the returning card counts and previews the answer before reopening", count(card) == before + 1
			and Fake.by_key(Fake.by_key(card, "f3"), "editor").p.text == "keep this answer")
		for _, how in { "escape", "answer-back" } do
			send(r, events.text)
			TextEdit.insert(shown(r).buf, "discard")
			if how == "escape" then H.block.key(r, { name = "escape" }, H.cx) else R.perform(r, how, "101") end
			events, card = drawn(r)
			check(how .. " leaves the saved answer alone", r.ui.editing == nil and Fake.by_key(Fake.by_key(card, "f3"), "editor").p.text == "keep this answer")
		end

		for _, bare in { false, true } do
			for _, changed in { "ask", "tab", "field" } do
				r = block(HTML)
				local dialog = Model.by_pane(r.list.agents, 101).dialog
				if bare then dialog.ask, dialog.tree = dialog.tree.id, nil end
				local old = drawn(r)
				if changed == "ask" then
					if bare then dialog.ask ..= "-next" else dialog.tree.id ..= "-next" end
				elseif changed == "tab" then
					dialog.live.at = 2
				else
					dialog.live.fields[3].label = "A different comment"
				end
				-- Before the next draw the drawer still knows the old path.
				send(r, old.text)
				check("a late field tap misses another " .. changed .. (if bare then " without a tree" else " in the drawer"),
					r.ui.editing == nil and r.forms[101] == nil and answer(r) == nil)
				if not bare then
					drawn(r)
					send(r, old.other)
					send(r, old.note)
					check("late Other and note taps miss another " .. changed, r.ui.editing == nil and r.forms[101] == nil and answer(r) == nil)
				end
			end
		end

		do
			r = block(HTML)
			local dialog = Model.by_pane(r.list.agents, 101).dialog
			dialog.ask, dialog.tree = dialog.tree.id, nil
			local old = form_button(r, "answer-go")
			dialog.ask ..= "-next"
			send(r, old)
			check("a late Go cannot submit another large form with the same heading", answer(r) == nil and r.forms[101] == nil)
			local current = form_button(r, "answer-go")
			R.perform(r, "answer-field", "101:1:2")
			send(r, current)
			local sent = answer(r)
			check("a Go drawn before a local pick includes it on that same form", sent ~= nil and sent.form.ask == dialog.ask
				and sent.form.changes[1].picks[1] == 2)
		end

		-- A replacement can reuse the drawer id, heading and option numbers.
		-- Deliver the actual old button after the list has changed.
		for _, act in { "drawer-submit", "drawer-cancel", "answer-go" } do
			for _, change in { "same", "since", "exact_session", "omp_session", "field", "source" } do
				r = block(HTML)
				local scene = copy(asked)
				local agent = Model.by_pane(scene.agents, 101)
				agent.exact_session, agent.omp_session, agent.guessed = "first", "first", nil
				if act == "answer-go" then agent.dialog.ask, agent.dialog.tree = agent.dialog.tree.id, nil end
				R.adopt(r, copy(scene), os.time())
				local early = form_button(r, act)
				R.perform(r, "answer-field", "101:1:2")
				if change == "field" then
					agent.dialog.live.fields[1].options[2] = "Nightly"
				elseif change == "source" then
					FA.source = function() return Form.parse(other) end
				elseif change ~= "same" then
					agent[change] = if change == "since" then agent.since + 1 else "second"
				end
				R.adopt(r, scene, os.time())
				send(r, early)
				local sent = answer(r)
				if change == "same" then
					check("a fresh list of the same form still takes the earlier " .. act,
						sent ~= nil and (if act == "drawer-cancel" then sent.cancel else sent.form.changes[1].picks[1] == 2))
				else
					check("a late " .. act .. " misses the same root after a change of " .. change,
						sent == nil and r.forms[101] == nil)
				end
			end
		end

		for _, change in { "none", "root", "tab" } do
			r = block(HTML)
			local dialog = Model.by_pane(r.list.agents, 101).dialog
			dialog.ask, dialog.tree = dialog.tree.id, nil
			local main = H.block.view(r, H.cx).main
			local function pick(n)
				local row = assert(Fake.find(main, function(node)
					return string.find(Fake.act(node) or "", "^answer%-field=101:2:" .. n .. "%-q") ~= nil
				end))
				return { ev = "action", act = Fake.act(row), id = Fake.event_id(main, row, "main") }
			end
			local first, second = pick(1), pick(2)
			send(r, first)
			local current = Model.by_pane(r.list.agents, 101).dialog
			if change == "root" then current.ask ..= "-next" end
			if change == "tab" then current.live.at = 2 end
			send(r, second)
			local picks = r.forms[101].fields[2].ch.picks
			check("two picks in the first draw stay on the same form and tab: " .. change,
				picks[1] == true and (picks[2] == true) == (change == "none"))
		end

		r = block(HTML)
		local old = drawn(r)
		head(r, 103)
		R.perform(r, "reply", "103")
		local reply = shown(r, 103)
		TextEdit.insert(reply.buf, "still typing")
		send(r, old.other)
		send(r, old.text)
		check("late taps on a closed drawer do not take another editor's keys", r.ui.open == 103 and r.ui.editing == 103
			and reply.buf.text == "still typing" and r.forms[101] == nil and answer(r) == nil)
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
	first.forms[101].pictures = { ["/tmp/shot.png"] = true }
	save()
	local again = reload()
	R.adopt(again, copy(asked), os.time())
	local back = again.forms[101]
	check("and so do the files their texts name", back ~= nil and back.pictures ~= nil and back.pictures["/tmp/shot.png"] == true)
	check("answers on the card come back after a reload", back ~= nil and back.fields[1].ch.picks[2]
		and back.fields[2].ch.picks[1] and back.fields[3].ch.text == "after the backup")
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
	shown(secret).buf.anchor = 0
	local kept = keep()
	check("a selection in a password field is not saved", not holds(kept, "hunter2"))
	check("an open password field does not come back", kept.view_state.choices.answer_input == nil and kept.view_state.choices.question_field == nil)
	shown(secret).buf.anchor = nil
	R.perform(secret, "answer-field", "101:2:1")
	local store = secret.forms[101]
	kept = keep()
	check("a password answer is in the store and not in the saved state", store.fields[3].ch.text == "hunter2"
		and not holds(kept, "hunter2") and #kept.forms == 1)
	table.insert(kept.forms[1].edits, { f = 3, picks = {}, other = false, own = "", text = "planted", notes = {} })
	local reloaded = restart()
	R.adopt(reloaded, copy(asked), os.time())
	check("the other answers come back beside it, and no password does", reloaded.forms[101] ~= nil
		and reloaded.forms[101].fields[1].ch.picks[2] and reloaded.forms[101].fields[3].ch == nil)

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

	-- A late transcript dates the prompt, not the start of another wait.
	-- Matching session evidence must not strand a native edit from the last draw.
	for _, change in { "age", "feed", "first session", "Tern catches up" } do
		local r, keep, restart = block(HTML)
		local scene = copy(asked)
		local agent = Model.by_pane(scene.agents, 101)
		agent.omp_session, agent.guessed = nil, nil
		agent.exact_session = if change == "first session" then nil else "first"
		if change == "Tern catches up" then agent.omp_session = "second" end
		R.adopt(r, copy(scene), os.time())
		R.perform(r, "answer-field", "101:1:2")
		open_field(r, "typed")
		local path = field_path(r)
		if change == "age" then
			agent.wait_since = agent.since
			agent.since -= 60
		elseif change == "Tern catches up" then
			local kept = keep()
			local again = restart()
			agent.exact_session = "second"
			R.adopt(again, copy(scene), os.time())
			check("a reload while Tern catches up keeps the pick", again.forms[101] ~= nil and again.forms[101].fields[1].ch.picks[2])
			-- The two sources swap their names: neither caught up.
			local swapped = copy(scene)
			Model.by_pane(swapped.agents, 101).omp_session = "first"
			local other = block(HTML)
			agent.exact_session = "first"
			R.adopt(other, copy(scene), os.time())
			agent.exact_session = "second"
			R.perform(other, "answer-field", "101:1:2")
			local reloaded = restart()
			R.adopt(reloaded, copy(swapped), os.time())
			R.adopt(other, copy(swapped), os.time())
			check("two sources that swap their sessions end the edit, also over a reload", other.forms[101] == nil and reloaded.forms[101] == nil)
			-- An older save holds only the feed's session.
			for _, item in kept.forms do item.asks, item.session, item.feed, item.since = 2, "second", nil, agent.since end
			local lagging = copy(scene)
			Model.by_pane(lagging.agents, 101).exact_session = "first"
			local upgraded = restart()
			R.adopt(upgraded, copy(lagging), os.time())
			R.adopt(upgraded, copy(scene), os.time())
			check("an older save comes back while Tern still names the old session, and stays when it catches up",
				upgraded.forms[101] ~= nil and upgraded.forms[101].fields[1].ch.picks[2])
			for _, item in kept.forms do item.session = "first" end
			local stale = restart()
			R.adopt(stale, copy(lagging), os.time())
			check("an older save of another session does not come back", stale.forms[101] == nil)
		else
			agent.omp_session = "first"
		end
		R.adopt(r, copy(scene), os.time())
		H.block.event(r, { ev = "edit", id = path, from = 0, to = 5, len = 5, text = "revised", cursor = 7 }, H.cx)
		check("an update in the same wait keeps the pick and the pending native edit: " .. change,
			r.forms[101] ~= nil and r.forms[101].fields[1].ch.picks[2] and r.ui.editing == 101 and Field.typed(r.ui, 101) == "revised")
		agent.wait_since = (agent.wait_since or agent.since) + 1
		R.adopt(r, scene, os.time())
		check("a new tracked wait with the same displayed age takes neither edit: " .. change,
			r.forms[101] == nil and r.ui.editing == nil and Field.typed(r.ui, 101) == "")
	end

	-- An older save knows only the shown wait, and its open editor none.
	do
		local r, keep, restart = block(HTML)
		R.perform(r, "answer-field", "101:1:2")
		open_field(r, "still typing")
		local kept, scene = keep(), copy(asked)
		local agent = Model.by_pane(scene.agents, 101)
		agent.wait_since = agent.since + 30
		for _, item in kept.forms do item.asks, item.session, item.feed, item.since = 2, agent.omp_session, nil, agent.since end
		for _, item in kept.fields do item.asked_by.since, item.asked_by.session, item.asked_by.feed = nil, nil, nil end
		local again = restart()
		R.adopt(again, copy(scene), os.time())
		R.look(again)
		local draft = again.ui.drafts["101"]
		check("the pick and the open editor of an older save both come back", again.forms[101] ~= nil and again.forms[101].fields[1].ch.picks[2]
			and #kept.fields == 1 and Field.typed(again.ui, 101) == "still typing" and (draft == nil or draft.flights == nil))
		agent.wait_since += 1
		R.adopt(again, scene, os.time())
		check("and the next wait ends both", again.forms[101] == nil and Field.typed(again.ui, 101) == "")
	end

	-- No list between two asks need show the agent working. Neither a
	-- checked row nor the still-open input belongs to the next wait.
	for _, change in { "since", "exact_session", "omp_session" } do
		local r = block(HTML)
		local scene = copy(asked)
		local agent = Model.by_pane(scene.agents, 101)
		agent.omp_session, agent.exact_session, agent.guessed = nil, nil, nil
		R.adopt(r, copy(scene), os.time())
		R.perform(r, "answer-field", "101:1:2")
		open_field(r, "still editing")
		agent.omp_session, agent.exact_session = "first", "first"
		R.adopt(r, copy(scene), os.time())
		check("a missing session filling in keeps the pick and editor: " .. change,
			r.forms[101] ~= nil and r.forms[101].fields[1].ch.picks[2] and r.ui.editing == 101 and Field.typed(r.ui, 101) == "still editing")
		agent[change] = if change == "since" then agent.since + 1 else "second"
		R.adopt(r, scene, os.time())
		local draft = r.ui.drafts["101"]
		check("a new " .. change .. " takes no edits and keeps the typed words for recovery",
			r.forms[101] == nil and r.ui.editing == nil and r.ui.answer_input == nil and Field.typed(r.ui, 101) == ""
				and draft ~= nil and draft.flights ~= nil and draft.flights[1].text == "still editing")
	end

	-- The form's text can come after the last new list.
	local late = reload()
	local source = FA.source
	FA.source = function() return nil end
	R.adopt(late, copy(asked), os.time())
	FA.source = source
	check("answers wait for the form's text", late.forms[101] == nil)
	R.look(late)
	check("and go back on it with no new list", late.forms[101] ~= nil and late.forms[101].fields[1].ch.picks[2])

	-- A first list on the note step keeps them for the next one.
	local noting = copy(asked)
	for _, agent in noting.agents do
		if agent.pane == 101 then agent.dialog.live.step = "note" end
	end
	local after = reload()
	R.adopt(after, noting, os.time())
	R.adopt(after, copy(asked), os.time())
	check("answers come back after a note step", after.forms[101] ~= nil and after.forms[101].fields[1].ch.picks[2])

	local ended, held = block(secret_html)
	open_field(ended, "hunter2")
	local idle = copy(asked)
	for _, agent in idle.agents do
		if agent.pane == 101 then agent.state, agent.lane, agent.dialog = "idle", "idle", nil end
	end
	R.adopt(ended, idle, os.time())
	local left = ended.ui.drafts["101"]
	check("a password does not stay as a reply when its ask ends", (left == nil or (left.buf.text == "" and left.flights == nil))
		and next(ended.ui.fields) == nil and not holds(held(), "hunter2"))

	-- A field opened again starts from the password it holds: nothing saved
	-- keeps it once the ask ends, whether the draft is cleared there or moves.
	local again, stored = block(secret_html)
	open_field(again, "hunter2")
	R.perform(again, "answer-field", "101:2:1")
	H.clock += 1000
	R.focus(again, field_path(again))
	check("the field opens with the password", shown(again).buf.text == "hunter2" and shown(again).seed == "hunter2", shown(again).buf.text)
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
	R.focus(pasted, field_path(pasted))
	local draft = shown(pasted)
	H.block.key(pasted, { name = "paste", text = long }, H.cx)
	check("a long paste into a password field makes no file", draft.secret and draft.buf.text == long and draft.buf.pastes == nil and on_disk() == nil, on_disk())
	H.block.event(pasted, { ev = "edit", id = field_path(pasted), from = 0, to = #long, len = #long, text = long .. "2", cursor = #long + 1 }, H.cx)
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
	check("and are on the card when it comes back", one.forms[101] ~= nil and one.forms[101].fields[1].ch.picks[2])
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
	check("saved answers wait over a list without their pane", two.forms[101] ~= nil and two.forms[101].fields[1].ch.picks[2])

	-- A question's field has its own text: the reply stays as it is, whatever it
	-- waits for, and comes back when the question ends.
	local Resend = require("../../lib/resend")
	local choice = copy(list)
	for _, agent in choice.agents do
		if agent.pane == 101 then
			agent.state, agent.lane = "waiting_input", "needs"
			agent.dialog = { question = "Ship it?", options = { "no", "yes" }, live = { step = "question", multi = false, picked = {}, other = true } }
		end
	end
	local function step(kind)
		local out = copy(choice)
		for _, agent in out.agents do
			if agent.pane == 101 then agent.dialog.live = { step = kind, multi = false, picked = {}, other = true } end
		end
		return out
	end
	local idle_list = copy(list)
	for _, agent in idle_list.agents do
		if agent.pane == 101 then agent.state, agent.lane, agent.dialog = "idle", "idle", nil end
	end
	local openers = {
		["a form's text field"] = { asked, function(r)
			H.clock += 1000
			R.focus(r, field_path(r))
		end },
		["a form's note"] = { asked, function(r) R.perform(r, "answer-note", "101:1:2") end },
		["Other"] = { choice, function(r) R.perform(r, "answer-other", "101") end },
		["a note"] = { choice, function(r) R.perform(r, "answer-note", "101:1") end },
		["omp's own field"] = { step("custom"), function() end },
	}
	local replies = {
		["typed"] = function() end,
		["with an image"] = function(draft) draft.buf.images = { "/tmp/shot.png" } end,
		["on its way"] = function(draft) draft.id, draft.state, draft.sent_text = "s.1", "sending", "my long reply" end,
		["held for a stop"] = function(draft) draft.stopping, draft.held_source = true, "typed" end,
		["a command held for the turn's end"] = function(draft) draft.after_turn, draft.held_source = true, "typed" end,
		["an edit of a sent message"] = function(draft)
			Resend.start(draft, "the sent message", "1.000")
			TextEdit.set(draft.buf, "the message, edited")
		end,
		["an edit under way"] = function(draft)
			Resend.start(draft, "the sent message", "1.000")
			draft.rewinding, draft.resend.going = os.time(), os.time()
		end,
	}
	local function sends(roster, words)
		local n = 0
		for _, r in roster.outbox do
			if (r.act == "send" or r.act == "answer") and r.payload ~= nil and type(r.payload.text) == "string"
				and string.find(r.payload.text, words, 1, true) then n += 1 end
		end
		return n
	end
	for field, opener in openers do
		for how, set in replies do
			local name = field .. " over a reply " .. how
			local roster = block(HTML)
			R.adopt(roster, copy(opener[1]), os.time())
			local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
			TextEdit.set(draft.buf, "my long reply")
			set(draft)
			local before = copy(draft)
			before.identity = nil
			opener[2](roster)
			local mine = shown(roster)
			check("an empty field of its own: " .. name, mine ~= nil and mine ~= draft and mine.buf.text == "", mine and mine.buf.text)
			TextEdit.insert(mine.buf, "an answer I drop")
			R.perform(roster, "answer-back", "101")
			check("Back drops what it held: " .. name, Field.typed(roster.ui, 101) == "" and sends(roster, "an answer I drop") == 0)
			local after = roster.ui.drafts["101"]
			check("and leaves the reply as it was: " .. name, after == draft and draft.buf.text == before.buf.text and draft.state == before.state
				and draft.stopping == before.stopping and draft.after_turn == before.after_turn and (draft.resend ~= nil) == (before.resend ~= nil)
				and (draft.buf.images ~= nil) == (before.buf.images ~= nil) and draft.flights == nil, draft.buf.text)
		end
	end

	-- What comes late for the reply goes to the reply, never into the answer.
	local late = {
		["a rewound prompt"] = function(roster, now_list)
			for _, agent in now_list.agents do
				if agent.pane == 101 then agent.rewound = "Rewrite the parser in Rust" end
			end
			R.adopt(roster, now_list, os.time())
			return "Rewrite the parser"
		end,
		["omp's guess"] = function(roster, now_list)
			for _, agent in now_list.agents do
				if agent.pane == 101 then agent.prediction = "Yes, go on" end
			end
			R.adopt(roster, now_list, os.time())
			return "Yes, go on"
		end,
		["a failed command"] = function(roster)
			local draft = roster.ui.drafts["101"]
			Reply.on_ack(draft, { status = "failed", gen = "g", at = os.time(), detail = "omp refused", dispatch = { draft = "c.1", command = "btw" } } :: any)
			return "/btw which branch"
		end,
		["a message taken back"] = function(roster)
			local draft = roster.ui.drafts["101"]
			draft.flights = { { id = "f", text = "fix the tests too", state = "queued", mode = "steer", at = 1 } } :: any
			table.insert(roster.outbox, { id = "rc.1", act = "recall", pane = 101, gen = roster.ui.gen, at = os.time(), payload = { draft = "f", text = "fix the tests too" } })
			R.absorb(roster, "rc.1", { status = "done", detail = "recalled", gen = roster.ui.gen, at = os.time() })
			return "fix the tests too"
		end,
	}
	local secret_form = string.gsub(HTML, 'type="text" name="comment"', 'type="password" name="comment"')
	for _, html in { HTML, secret_form } do
		for name, comes in late do
			for _, typed in { "", "hunter2" } do
				local roster = block(html)
				local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
				-- A command that omp works on has left its field.
				draft.id, draft.state, draft.sent_text = "c.1", "confirming", "/btw which branch"
				H.clock += 1000
				R.focus(roster, field_path(roster))
				TextEdit.insert(shown(roster).buf, typed)
				local words = comes(roster, copy(asked))
				local own = name .. " beside " .. (if html == HTML then "a text field" else "a password field") .. " with " .. (if typed == "" then "nothing" else "text")
				check("stays out of the answer: " .. own, shown(roster).buf.text == typed and roster.ui.answer_input ~= nil, shown(roster).buf.text)
				R.perform(roster, "drawer-submit", "101")
				check("also at Submit: " .. own, sends(roster, words) == 0)
				for _, r in roster.outbox do
					for _, f in if r.act == "answer" and r.payload.form ~= nil then r.payload.form.changes else {} do
						assert(string.find((f.text or "") .. (f.own or ""), words, 1, true) == nil, own .. " is in the answer")
					end
				end
			end
		end
	end

	-- An image that is still being saved goes to the field it was pasted in.
	do
		local roster = block(HTML)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		local run, held_cb = H.tern.process.run, nil
		H.tern.process.run = function(argv, _, cb)
			if string.find(argv[2] or "", "clip%-image") then held_cb = cb elseif cb then cb({ status = 0, stdout = "", stderr = "" }, H.cx) end
		end
		R.adopt(roster, copy(idle_list), os.time())
		R.select(roster, 101)
		R.perform(roster, "reply", "101")
		H.block.key(roster, { name = "paste", text = "" }, H.cx)
		assert(held_cb ~= nil, "no image is being saved")
		R.adopt(roster, copy(asked), os.time())
		H.clock += 1000
		R.focus(roster, field_path(roster))
		held_cb({ status = 0, stdout = "/tmp/simul/late.png\n", stderr = "" }, H.cx)
		check("a late image joins its reply, not the answer", shown(roster).buf.text == "" and shown(roster).buf.images == nil
			and draft.buf.images ~= nil and draft.buf.images[1] == "/tmp/simul/late.png", shown(roster).buf.text)
		-- And one pasted into an answer goes nowhere once its question ended.
		held_cb = nil
		H.block.key(roster, { name = "paste", text = "" }, H.cx)
		assert(held_cb ~= nil, "no second image is being saved")
		R.adopt(roster, copy(idle_list), os.time())
		roster.ui.notice = nil
		held_cb({ status = 0, stdout = "/tmp/simul/later.png\n", stderr = "" }, H.cx)
		H.tern.process.run = run
		check("one for a question that ended says so", #draft.buf.images == 1 and roster.ui.notice ~= nil
			and roster.ui.notice.text == "Its field is gone: the image is not attached", roster.ui.notice and roster.ui.notice.text)
	end

	-- The ask ends while its field has the keys: the next Return sends nothing.
	for name, opener in openers do
		for _, words in { "", "for the question" } do
			for next_name, next_list in { ["nothing more"] = idle_list, ["another question"] = choice } do
				if next_name == "another question" and opener[1] ~= asked then continue end
				local own = name .. " with " .. (if words == "" then "nothing" else "text") .. ", then " .. next_name
				local roster = block(HTML)
				R.adopt(roster, copy(opener[1]), os.time())
				opener[2](roster)
				roster.ui.editing = 101
				TextEdit.insert(shown(roster).buf, words)
				roster.outbox, roster.ui.answers = {}, nil
				R.adopt(roster, copy(next_list), os.time())
				check("the keys leave it: " .. own, roster.ui.editing == nil, roster.ui.editing)
				H.block.key(roster, { name = "enter" }, H.cx)
				R.send(roster, 101, nil)
				local draft = roster.ui.drafts["101"]
				local row = if draft ~= nil and draft.flights ~= nil then draft.flights[1] else nil
				check("nothing goes: " .. own, sends(roster, "for the question") == 0 and (draft == nil or draft.buf.text == ""))
				check("typed text waits in a row: " .. own, (row ~= nil and row.text == words) == (words ~= ""), row and row.text)
			end
		end
	end

	-- The question ends while your answer is on its way: the keys leave its
	-- field at once, and once only.
	do
		local custom = step("custom")
		local next_question = copy(custom)
		Model.by_pane(next_question.agents, 101).dialog.question = "Which color?"
		local next_options = copy(choice)
		Model.by_pane(next_options.agents, 101).dialog.question = "Which color?"
		local function answering(more)
			local roster = block(HTML)
			R.adopt(roster, copy(custom), os.time())
			H.clock += 1000
			roster.ui.editing = 101
			TextEdit.insert(shown(roster).buf, "alpha")
			R.send(roster, 101, nil)
			local id
			for _, r in roster.outbox do if r.act == "answer" then id = r.id end end
			assert(id ~= nil, "the answer goes")
			R.absorb(roster, id, { status = "confirming", gen = roster.ui.gen, at = os.time() })
			roster.ui.editing = 101
			if more ~= nil then TextEdit.insert(shown(roster).buf, more) end
			assert(Reply.in_flight(shown(roster)), "it is on its way")
			local records = roster.outbox
			roster.outbox = {}
			return roster, id, records
		end
		for name, after in { ["the agent works"] = idle_list, ["the next question has its field open"] = next_question } do
			local roster, id = answering(" or beta")
			R.adopt(roster, copy(after), os.time())
			check("the keys leave an answered field: " .. name, roster.ui.editing == nil, roster.ui.editing)
			check("the next field is empty: " .. name, shown(roster).buf.text == "", shown(roster).buf.text)
			R.send(roster, 101, nil)
			check("and nothing goes: " .. name, #roster.outbox == 0, #roster.outbox)
			local again = R.init(H.cx, copy(H.block.save(roster)))
			check("the answer on its way comes back as one that is over: " .. name, (again.ui.fields["ended\1" .. id] or {}).ended == true and Field.sending(again.ui, 101))
			R.absorb(roster, id, { status = "done", gen = roster.ui.gen, at = os.time() })
			R.look(roster)
			local flights = roster.ui.drafts["101"].flights
			check("what you typed after it waits in a row: " .. name, flights ~= nil and #flights == 1 and flights[1].text == "or beta" and Field.typed(roster.ui, 101) == "",
				flights and flights[1].text)
		end
		for _, status in { "done", "refused" } do
			for name, after in { ["the reply"] = idle_list, ["the next question"] = next_options } do
				local roster, id = answering(nil)
				R.adopt(roster, copy(after), os.time())
				R.absorb(roster, id, { status = status, gen = roster.ui.gen, at = os.time() })
				if after == idle_list then roster.ui.editing = 101 else R.perform(roster, "answer-other", "101") end
				local mine = shown(roster)
				TextEdit.insert(mine.buf, "also ")
				local held = roster.ui.answer_input
				R.look(roster)
				R.adopt(roster, copy(after), os.time())
				check(name .. " keeps the keys after an answer is " .. status, roster.ui.editing == 101 and roster.ui.answer_input == held
					and shown(roster) == mine and mine.buf.text == "also ", roster.ui.editing)
				local draft = roster.ui.drafts["101"]
				check("a refused answer is a row, a done one is not: " .. name .. ", " .. status,
					(draft ~= nil and draft.flights ~= nil and draft.flights[1].text == "alpha") == (status == "refused"))
			end
		end

		-- A refusal says why over the next question's open field.
		do
			local roster, id, records = answering(nil)
			roster.outbox, roster.ui.open = records, 101
			R.adopt(roster, copy(next_question), os.time())
			roster.ui.editing = 101
			TextEdit.insert(shown(roster).buf, "red")
			roster.ui.notice = nil
			R.absorb(roster, id, { status = "refused", gen = roster.ui.gen, at = os.time(), detail = "the question changed" })
			check("a refused answer says why beside the next open field", roster.ui.notice ~= nil and roster.ui.notice.text == "Not answered: the question changed"
				and shown(roster).buf.text == "red" and shown(roster).state == "draft", roster.ui.notice and roster.ui.notice.text)
			-- The open field's own refusal stands above it.
			roster, id, records = answering(nil)
			roster.outbox, roster.ui.open, roster.ui.notice = records, 101, nil
			R.absorb(roster, id, { status = "refused", gen = roster.ui.gen, at = os.time(), detail = "the question changed" })
			check("the open field says its own refusal", roster.ui.notice == nil and shown(roster).state == "refused", roster.ui.notice and roster.ui.notice.text)
		end

		-- Its agent goes for good before the outcome.
		do
			local missing = copy(idle_list)
			for i, agent in missing.agents do
				if agent.pane == 101 then table.remove(missing.agents, i); break end
			end
			local roster, id = answering(" or beta")
			R.adopt(roster, copy(idle_list), os.time())
			R.look(roster)
			R.adopt(roster, copy(missing), os.time())
			roster.absent[101] = os.time() - Gone.LIMIT_S
			roster.ui.notice = nil
			R.absorb(roster, id, { status = "done", gen = roster.ui.gen, at = os.time() })
			R.look(roster)
			check("what you typed after an answer is told of once its agent is gone", roster.ui.notice ~= nil
				and roster.ui.notice.text == "Not sent, the agent left the list: or beta", roster.ui.notice and roster.ui.notice.text)
		end

		-- Its agent closes or moves first.
		local roster, id = answering(nil)
		Field.leave(roster.ui, 101, true)
		check("a closed agent's answer is not called unsent", Reply.unsent(roster.ui.drafts["101"], "the agent is closed") == "Delivery not confirmed, the agent is closed: alpha",
			Reply.unsent(roster.ui.drafts["101"], "the agent is closed"))
		local Moves = require("../../lib/moves")
		roster, id = answering(nil)
		local moved = copy(idle_list)
		Model.by_pane(moved.agents, 101).pane = 7777
		H.values[Moves.KEY] = Moves.record(nil, 101, 7777, os.time(), nil)
		R.adopt(roster, copy(moved), os.time())
		R.absorb(roster, id, { status = "done", gen = roster.ui.gen, at = os.time() })
		R.look(roster)
		R.adopt(roster, copy(moved), os.time())
		H.values[Moves.KEY] = nil
		check("an answer that arrived leaves no row on the new pane", roster.ui.drafts["7777"] == nil or roster.ui.drafts["7777"].flights == nil)
	end

	-- What you type in a form's field after a reload goes, after one more too.
	do
		local function form_text_of(roster)
			for _, r in roster.outbox do
				for _, field in if r.act == "answer" and r.payload.form ~= nil then r.payload.form.changes else {} do
					if field.text ~= nil then return field.text end
				end
			end
			return nil
		end
		for how, leave in {
			["at Submit"] = function() end,
			["left for an option"] = function(r) R.perform(r, "answer-field", "101:1:2") end,
		} do
			local roster = block(HTML)
			H.clock += 1000
			R.focus(roster, field_path(roster))
			roster = R.init(H.cx, copy(H.block.save(roster)))
			R.adopt(roster, copy(asked), os.time())
			roster.ui.editing = 101
			TextEdit.insert(shown(roster).buf, "typed later")
			R.perform(roster, "text-leave", "101")
			H.clock += 1000
			R.focus(roster, field_path(roster))
			check("a tap keeps it: " .. how, shown(roster).buf.text == "typed later", shown(roster).buf.text)
			roster = R.init(H.cx, copy(H.block.save(roster)))
			R.adopt(roster, copy(asked), os.time())
			roster.outbox = {}
			leave(roster)
			R.perform(roster, "drawer-submit", "101")
			check("text typed between two reloads goes: " .. how, form_text_of(roster) == "typed later", form_text_of(roster))
		end

		-- A look that cannot read the question keeps the card's answers.
		local roster = block(HTML)
		H.clock += 1000
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, "on the card")
		R.perform(roster, "answer-field", "101:1:2")
		local blind = copy(asked)
		Model.by_pane(blind.agents, 101).dialog = nil
		R.adopt(roster, copy(blind), os.time())
		R.adopt(roster, copy(asked), os.time())
		roster.outbox = {}
		R.perform(roster, "drawer-submit", "101")
		check("a look with no readable question keeps the answers", form_text_of(roster) == "on the card", form_text_of(roster))
		local later = copy(blind)
		Model.by_pane(later.agents, 101).since += 1
		roster = block(HTML)
		R.perform(roster, "answer-field", "101:1:2")
		R.adopt(roster, later, os.time())
		check("but not over a later wait", roster.forms[101] == nil)

		-- So does a tap on the card in that look, also over a reload.
		roster = block(HTML)
		R.perform(roster, "answer-field", "101:1:2")
		R.adopt(roster, copy(blind), os.time())
		FA.show(roster.forms[101], Model.by_pane(roster.list.agents, 101))
		roster = R.init(H.cx, copy(H.block.save(roster)))
		R.adopt(roster, copy(asked), os.time())
		check("nor does a tap in that look lose them", roster.forms[101] ~= nil and roster.forms[101].fields[1].ch.picks[2])

		-- The folded Cancel must name the deck that drew it. A keyboard
		-- verdict has no button, so it takes the current deck's identity.
		do
			local Fake = require("./fake_ui")
			local VDrawer = require("../../lib/v_drawer")
			local r = block(HTML)
			local scene = copy(choice)
			local read = assert(Ask.read(json.decode(require("../samples/decks").start)))
			local agent = Model.by_pane(scene.agents, 101)
			agent.dialog = Ask.dialog(read)
			R.adopt(r, scene, os.time())
			r.ui.open, r.ui.cursor.needs = 101, 101
			R.perform(r, "drawer-hide", "101")
			local folded = VDrawer.card(R.ctx(r), agent, nil)
			local click = assert(Fake.by_key(folded, "cancel")).p.actions.click
			local value = assert(string.match(click, "^drawer%-cancel=(.+)$"))
			local next_scene = copy(scene)
			Model.by_pane(next_scene.agents, 101).dialog.tree.id ..= "-next"
			R.adopt(r, next_scene, os.time())
			R.perform(r, "drawer-cancel", value)
			local function answer()
				for _, action in r.outbox do if action.act == "answer" then return action.payload end end
				return nil
			end
			check("a folded Cancel cannot reach a replacement deck", answer() == nil)

			for i = 1, 500 do table.insert(read.root.c, { id = "extra" .. i, k = "text", p = {} }) end
			agent.dialog = Ask.dialog(read)
			R.adopt(r, assert(Model.read(scene)), os.time())
			r.ui.open, r.ui.lane, r.ui.cursor.needs = 101, "needs", 101
			R.perform(r, "drawer-show", "101")
			R.perform(r, "deck", "yes")
			local verdict = answer()
			check("a keyboard verdict names the large deck and card", verdict ~= nil and verdict.verdict == "yes"
				and verdict.ask == read.root.id and verdict.at == read.deck.at)
		end

		-- An answer ends an edit of a sent message that did not start.
		local deck = copy(choice)
		Model.by_pane(deck.agents, 101).dialog.live.deck = { at = 1, of = 2 }
		for how, case in {
			["a deck's Submit"] = { deck, function(r) R.perform(r, "drawer-submit", "101") end, true },
			["a deck's Cancel"] = { deck, function(r) R.perform(r, "drawer-cancel", "101") end, false },
			["a move to another tab"] = { choice, function(r) R.perform(r, "drawer-tab", "101:2") end, false },
			["an option's pick"] = { choice, function(r) R.perform(r, "answer", "101:1") end, true },
			["a tap on Other"] = { choice, function(r) R.perform(r, "answer-other", "101") end, false },
		} do
			local r = block(HTML)
			R.adopt(r, copy(idle_list), os.time())
			local mine = Reply.draft(r.ui, Model.by_pane(r.list.agents, 101), os.time())
			Resend.start(mine, "the sent message", "1.000")
			R.adopt(r, copy(case[1]), os.time())
			r.outbox = {}
			case[2](r)
			local went = false
			for _, one in r.outbox do if one.act == "answer" then went = true end end
			check("an edit under " .. how, went and (mine.resend == nil) == case[3] and mine.buf.text == "the sent message", mine.buf.text)
		end
		roster = block(HTML)
		R.adopt(roster, copy(idle_list), os.time())
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		Resend.start(draft, "the sent message", "1.000")
		TextEdit.set(draft.buf, "the message, edited")
		R.adopt(roster, copy(asked), os.time())
		check("a question leaves the edit open", draft.resend ~= nil)
		R.perform(roster, "drawer-submit", "101")
		check("a form's Submit ends it, with its text kept", draft.resend == nil and draft.buf.text == "the message, edited", draft.buf.text)
	end

	-- The open card's agent took another lane between the save and the reload.
	do
		local function lanes(open_lane)
			local out = copy(idle_list)
			local n = 0
			for _, agent in out.agents do
				agent.crew, agent.lineage = nil, nil
				if agent.pane == 101 then
					agent.state, agent.lane = (if open_lane == "needs" then "idle" else "working"), open_lane
				elseif n < 2 then
					n += 1
					agent.state, agent.lane = "working", "working"
				end
			end
			return out
		end
		local roster = block(HTML)
		R.adopt(roster, lanes("working"), os.time())
		roster.ui.view, roster.ui.lane, roster.ui.open, roster.ui.cursor = "agents", "working", 101, { working = 101 }
		local again = R.init(H.cx, copy(H.block.save(roster)))
		R.adopt(again, lanes("needs"), os.time())
		check("a reload keeps the open card with its agent", again.ui.open == 101 and again.ui.lane == "needs" and again.ui.cursor.needs == 101 and again.ui.cursor.working ~= 101,
			tostring(again.ui.open) .. " " .. again.ui.lane)
	end

	-- Text that a tap moved into the card's answers is not lost with its
	-- question: it waits in a row, unless a Submit took it.
	do
		local function answered()
			local roster = block(HTML)
			H.clock += 1000
			R.focus(roster, field_path(roster))
			TextEdit.insert(shown(roster).buf, "my comment")
			R.perform(roster, "answer-field", "101:1:2")
			local _ = roster.forms[101] or error("the card holds it")
			roster.ui.notice = nil
			return roster
		end
		local function row(roster)
			local draft = roster.ui.drafts["101"]
			return if draft ~= nil and draft.flights ~= nil then draft.flights[1] else nil
		end
		local function submitted(roster)
			R.perform(roster, "drawer-submit", "101")
			for _, r in roster.outbox do if r.act == "answer" then return r.id end end
			return error("it goes")
		end
		do
			local r = answered()
			cancel_form(r)
			local cancel
			for _, action in r.outbox do if action.act == "answer" then cancel = action end end
			assert(cancel and cancel.payload.cancel)
			local next_ask = copy(asked)
			Model.by_pane(next_ask.agents, 101).dialog.tree.id ..= "-next"
			R.adopt(r, next_ask, os.time())
			open_field(r, "new answer")
			R.perform(r, "answer-field", "101:1:2")
			R.absorb(r, cancel.id, { status = "done", gen = cancel.gen, at = os.time() })
			check("a late Cancel clears only its own form", row(r) == nil and r.forms[101].fields[3].ch.text == "new answer"
				and #H.block.save(r).forms == 1)
		end
		for _, change in { "same", "root", "wait" } do
			local r = answered()
			local id = submitted(r)
			local record
			for _, action in r.outbox do if action.id == id then record = action end end
			assert(record)
			local next_ask = copy(asked)
			local agent = Model.by_pane(next_ask.agents, 101)
			if change == "root" then agent.dialog.tree.id ..= "-next" end
			if change == "wait" then agent.since += 1 end
			R.adopt(r, next_ask, os.time())
			r.ui.open, r.ui.lane, r.ui.cursor.needs = 101, "needs", 101
			if change ~= "same" then
				check("the old Submit does not lock a new " .. change, Model.answering(r.ui, Model.by_pane(r.list.agents, 101)) == nil)
				open_field(r, "next answer")
				R.perform(r, "answer-field", "101:1:2")
			else
				check("Submit still locks the same form", Model.answering(r.ui, Model.by_pane(r.list.agents, 101)) ~= nil)
			end
			R.absorb(r, id, { status = "refused", inline = true, detail = "Required", gen = record.gen, at = os.time() })
			if change ~= "same" then
				check("a late inline refusal leaves the new answers alone: " .. change, r.forms[101] ~= nil
					and r.forms[101].fields[3].ch.text == "next answer" and #H.block.save(r).forms == 1)
			else
				check("an inline refusal returns the matching form to omp's fields", r.forms[101] == nil)
			end
		end
		for _, done in { true, false } do
			for _, ended in { true, false } do
				local r = answered()
				local agent = Model.by_pane(r.list.agents, 101)
				if ended then
					r.settings.all_windows = true
					agent.window = "other"
				end
				cancel_form(r)
				local cancel
				for _, action in r.outbox do if action.act == "answer" then cancel = action end end
				assert(cancel and cancel.payload.cancel)
				if ended then R.adopt(r, copy(idle_list), os.time()) end
				local key = if ended then C.window_ack_key(r.pane, "other") else C.ack_key(r.pane)
				local old = H.values[key]
				H.values[key] = if done then { schema = C.SCHEMA, acks = {
					[cancel.id] = { status = "done", gen = cancel.gen, at = os.time() },
				} } else nil
				local again = R.init(H.cx, copy(H.block.save(r)))
				R.adopt_outbox(again)
				H.values[key] = old
				if not ended then
					R.adopt(again, copy(asked), os.time())
					local form = again.forms[101]
					check("reload restores the form edit only for an unhandled Cancel",
						if done then form == nil or FA.words(form) == nil else form ~= nil and FA.words(form) == "my comment")
				end
				R.adopt(again, copy(idle_list), os.time())
				local kept = row(again)
				check("reload " .. (if ended then "after" else "before") .. " the question ends: "
					.. (if done then "Cancel discards the text" else "an unhandled Cancel keeps the text"),
					if done then kept == nil else kept ~= nil and kept.text == "my comment" and kept.state == "not_sent")
			end
		end
		local roster = answered()
		R.adopt(roster, copy(idle_list), os.time())
		local kept = row(roster)
		check("text in a form's answers waits in a row", kept ~= nil and kept.text == "my comment" and roster.forms[101] == nil, kept and kept.text)

		for status, text in { done = "", refused = "my comment", unconfirmed = "my comment" } do
			for _, early in { true, false } do
				roster = answered()
				local id = submitted(roster)
				local function ack() R.absorb(roster, id, { status = status, gen = roster.ui.gen, at = os.time(), detail = "why" }) end
				if early then ack() end
				R.adopt(roster, copy(idle_list), os.time())
				if not early then
					check("a Submit on its way makes no row", row(roster) == nil)
					ack()
				end
				kept = row(roster)
				check("after a Submit that is " .. status .. (if early then ", before" else ", after") .. " the question ends", (if kept ~= nil then kept.text else "") == text, kept and kept.text)
			end
		end

		for _, submit in { true, false } do
			for _, during in { true, false } do
				roster = answered()
				if submit then submitted(roster) end
				local again = R.init(H.cx, copy(H.block.save(roster)))
				again.ui.notice = nil
				if not during then R.adopt(again, copy(asked), os.time()) end
				R.adopt(again, copy(idle_list), os.time())
				kept = row(again)
				check("after a reload " .. (if submit then "a Submit on its way is not called unsent" else "unsent text is") .. (if during then ", with the question gone in it" else ""),
					kept ~= nil and kept.text == "my comment" and again.ui.drafts["101"].flights[2] == nil
					and kept.state == (if submit then "unconfirmed" else "not_sent") and #again.forms_saved == 0, kept and kept.state)
			end
		end
		roster = answered()
		check("the card on screen says it too", (function()
			roster.ui.open, roster.ui.editing = 101, nil
			R.adopt(roster, copy(idle_list), os.time())
			return roster.ui.notice ~= nil and roster.ui.notice.text == "The question ended: your text waits above the reply field"
		end)(), roster.ui.notice and roster.ui.notice.text)

		roster = block(secret_html)
		H.clock += 1000
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, "hunter2")
		R.perform(roster, "answer-field", "101:1:2")
		R.adopt(roster, copy(idle_list), os.time())
		check("a password makes no row", row(roster) == nil)

		roster = answered()
		roster.closing = { ["c.1"] = { pane = 101, asked = true } }
		roster.outbox = { { id = "c.1", act = "close", pane = 101, at = os.time(), gen = roster.ui.gen } }
		R.absorb(roster, "c.1", { status = "done", gen = roster.ui.gen, at = os.time() })
		check("a close tells of it", roster.lost_said[1] == "Not sent, the agent is closed: my comment" and roster.forms[101] == nil, roster.lost_said[1])

		-- One that is gone for good.
		local missing = copy(idle_list)
		for i, agent in missing.agents do
			if agent.pane == 101 then table.remove(missing.agents, i); break end
		end
		roster = answered()
		R.adopt(roster, copy(missing), os.time())
		roster.absent[101] = os.time() - Gone.LIMIT_S
		roster.ui.notice = nil
		R.look(roster)
		check("so does an agent that is gone", roster.ui.notice ~= nil and roster.ui.notice.text == "Not sent, the agent left the list: my comment", roster.ui.notice and roster.ui.notice.text)
	end

	-- A reload keeps a selection in a question's field.
	do
		local roster = block(HTML)
		R.adopt(roster, copy(step("custom")), os.time())
		roster.ui.editing = 101
		local buf = shown(roster).buf
		TextEdit.insert(buf, "alpha")
		buf.anchor = 0
		local again = R.init(H.cx, copy(H.block.save(roster)))
		R.adopt(again, copy(step("custom")), os.time())
		check("a selection in an answer comes back", shown(again).buf.text == "alpha" and shown(again).buf.anchor == 0, shown(again).buf.anchor)
	end

	-- Another card's field changes nothing of this one's.
	do
		local other
		local two = copy(choice)
		for _, agent in two.agents do
			if other == nil and agent.pane ~= 101 and agent.crew == nil then
				agent.state, agent.lane, agent.dialog = "waiting_input", "needs", { question = "Which one?", options = { "a", "b" }, live = { step = "question", multi = false, picked = {}, other = true } }
				other = agent.pane
			end
		end
		local after = copy(two)
		for _, agent in after.agents do
			if agent.pane == 101 or agent.pane == other then agent.dialog.live = { step = "custom", multi = false, picked = {}, other = true } end
		end
		local roster = block(HTML)
		R.adopt(roster, copy(two), os.time())
		R.perform(roster, "answer-other", "101")
		TextEdit.insert(shown(roster).buf, "my long answer")
		R.perform(roster, "answer-other", tostring(other))
		TextEdit.insert(shown(roster, other).buf, "the other one")
		R.adopt(roster, copy(after), os.time())
		check("an answer waits while you answer another card", shown(roster).buf.text == "my long answer" and shown(roster, other).buf.text == "the other one",
			shown(roster).buf.text)
	end

	-- A note that did not go waits in a row when you open a note again.
	for _, option in { "1", "2" } do
		local roster = block(HTML)
		R.adopt(roster, copy(choice), os.time())
		R.perform(roster, "answer-note", "101:1")
		local mine = shown(roster)
		TextEdit.insert(mine.buf, "note for no")
		mine.state, mine.detail, mine.sent_text = "refused", "Not sent: omp did not take it", "note for no"
		roster.outbox, roster.ui.answers = {}, nil
		R.adopt(roster, copy(choice), os.time())
		R.perform(roster, "answer-note", "101:" .. option)
		local draft = roster.ui.drafts["101"]
		check("a note that did not go is kept, then option " .. option, shown(roster).buf.text == "" and shown(roster).state == "draft"
			and draft ~= nil and draft.flights ~= nil and draft.flights[1].text == "note for no" and draft.flights[1].state == "refused", shown(roster).buf.text)
	end

	-- The agent goes for good, or runs on in a new pane.
	do
		local missing = copy(idle_list)
		for i, agent in missing.agents do
			if agent.pane == 101 then table.remove(missing.agents, i); break end
		end
		local roster = block(HTML)
		H.clock += 1000
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, "typed for it")
		R.look(roster)
		R.adopt(roster, copy(missing), os.time())
		roster.absent[101] = os.time() - Gone.LIMIT_S
		roster.ui.notice = nil
		R.look(roster)
		check("what you typed for an agent that is gone is told of", roster.ui.notice ~= nil
			and roster.ui.notice.text == "Not sent, the agent left the list: typed for it" and next(roster.ui.fields) == nil, roster.ui.notice and roster.ui.notice.text)

		local Moves = require("../../lib/moves")
		roster = block(HTML)
		H.clock += 1000
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, "typed for it")
		local moved = copy(idle_list)
		for _, agent in moved.agents do
			if agent.pane == 101 then agent.pane = 7777 end
		end
		H.values[Moves.KEY] = Moves.record(nil, 101, 7777, os.time(), nil)
		R.adopt(roster, moved, os.time())
		H.values[Moves.KEY] = nil
		local draft = roster.ui.drafts["7777"]
		check("it moves with the agent as a row", draft ~= nil and draft.flights ~= nil and draft.flights[1].text == "typed for it"
			and next(roster.ui.fields) == nil, draft and draft.buf.text)
	end

	-- Tern names a new session while the card still has the old one's reply:
	-- the first Send is for the old one, and once refused the next is not.
	do
		local moved = copy(idle_list)
		local agent = Model.by_pane(moved.agents, 101)
		agent.omp_session, agent.exact_session = "old", "new"
		local Actions = require("../../lib/actions")
		local roster, to, id
		local function sent_to()
			roster.outbox = {}
			R.send(roster, 101, nil)
			for _, r in roster.outbox do if r.act == "send" then return r.payload.omp_session or "any", r.id, r end end
			return nil
		end
		for _, at in { "listing", "dispatch", "feed" } do
			roster = block(HTML)
			R.adopt(roster, copy(moved), os.time())
			roster.ui.editing = 101
			TextEdit.insert(shown(roster).buf, "to the old one")
			local record
			to, id, record = sent_to()
			check("a send is for the session whose reply the card shows", to == "old", to)
			-- Tern's state changes with the session, either before the window
			-- handles the send or just before it types. The feed can lead Tern.
			local listed = copy(agent)
			listed.omp_session_file = "/sessions/1_old.jsonl"
			local fresh = copy(listed)
			fresh.state, fresh.omp_session_file = "working", "/sessions/2_new.jsonl"
			if at == "listing" then listed = fresh end
			if at == "feed" then listed.state, listed.omp_session = "working", "new" end
			local ctx = {
				window = moved.window, gen = record.gen, roster_pane = roster.pane, now = record.at, agents = { listed },
				verbs = { agent = function() return fresh end, session_now = function() return "new" end },
			}
			local box = { schema = C.SCHEMA, gen = record.gen, block = roster.pane, records = { record } }
			local acks, _, held = Actions.handle(nil, box, nil, ctx)
			acks = Actions.dispatch(nil, acks, ctx, held)
			R.absorb(roster, id, acks.acks[id])
			Actions.reset()
			check("a refused one keeps its text and says why: " .. at, shown(roster).buf.text == "to the old one"
				and shown(roster).detail == "Not sent: its session changed", shown(roster).detail)
			TextEdit.insert(shown(roster).buf, ", for the new one")
			to, id, record = sent_to()
			check("the edited retry goes to the session omp has: " .. at,
				to == "any" and record.payload.text == "to the old one, for the new one", to)
		end
		-- Then a list with no facts of the new session yet: the old reply still
		-- stands, until the card is empty.
		for text, want in { ["The old reply"] = "old", [""] = "new" } do
			roster = block(HTML)
			R.adopt(roster, copy(moved), os.time())
			local bare = copy(moved)
			Model.by_pane(bare.agents, 101).omp_session, Model.by_pane(bare.agents, 101).text = nil, text
			R.adopt(roster, bare, os.time())
			TextEdit.insert(shown(roster).buf, "hello")
			to, id = sent_to()
			check("with no facts of the new session, a send is for: " .. want, to == want, to)
			if want == "old" then
				R.absorb(roster, id, { status = "not_sent", gen = roster.ui.gen, at = os.time(), detail = "its session changed" })
				to = sent_to()
				check("and the next one goes", to == "new", to)
				R.absorb(roster, id, { status = "sent", gen = roster.ui.gen, at = os.time() })
				R.adopt(roster, copy(bare), os.time())
				shown(roster).state = "draft"
				TextEdit.insert(shown(roster).buf, "again")
				to = sent_to()
				check("and so does the one after it", to == "new", to)
			end
		end
		-- A quick reply: its second press goes too, another one's first does not.
		roster = block(HTML)
		R.adopt(roster, copy(moved), os.time())
		local function press(words)
			roster.outbox = {}
			R.send(roster, 101, words)
			for _, r in roster.outbox do if r.act == "send" then return r.payload.omp_session or "any", r.id end end
			return nil
		end
		to, id = press("continue")
		R.absorb(roster, id, { status = "not_sent", gen = roster.ui.gen, at = os.time(), detail = "its session changed" })
		local other_to, other_id = press("ship it")
		R.absorb(roster, other_id, { status = "not_sent", gen = roster.ui.gen, at = os.time(), detail = "its session changed" })
		check("a quick reply is for the session it was drawn for", to == "old" and other_to == "old", tostring(to) .. " " .. tostring(other_to))
		to = press("ship it")
		check("its second press goes to the session omp has", to == "any", to)
		for text, want in { ["/new"] = "any", ["/session delete"] = "any", ["/session info"] = "old", ["/compact"] = "old" } do
			roster = block(HTML)
			R.adopt(roster, copy(moved), os.time())
			shown(roster).last_sent, shown(roster).sent_at = text, os.time()
			TextEdit.insert(shown(roster).buf, "hello")
			to = sent_to()
			check("a send after the card's own " .. text .. " is for: " .. want, to == want, to)
		end
		for _, case in { { nil, "new", "new" }, { "guess", nil, "any" }, { "new", "new", "new" } } do
			agent.omp_session, agent.exact_session = case[1], case[2]
			roster = block(HTML)
			R.adopt(roster, copy(moved), os.time())
			TextEdit.insert(shown(roster).buf, "hello")
			to = sent_to()
			check("a send names " .. tostring(case[3]) .. " for " .. tostring(case[1]) .. " and " .. tostring(case[2]), to == case[3], to)
		end
	end

	-- A pick that waits on the dialog waits for your answer to land.
	do
		local AfterDialog = require("../../lib/after_dialog")
		local roster = block(HTML)
		R.adopt(roster, copy(step("custom")), os.time())
		local mine = shown(roster)
		mine.state, mine.id, mine.sent_text = "sending", "a.1", "my answer"
		local agent = copy(Model.by_pane(idle_list.agents, 101))
		roster.ui.after_dialog = { ["101"] = { act = "cmd", value = "101:compact", session = agent.omp_session, at = os.time() } }
		check("a waiting pick lets the answer land first", AfterDialog.due(roster.ui, { agent }, function() return true end) == nil)
		mine.state = "sent"
		check("then it is due", AfterDialog.due(roster.ui, { agent }, function() return true end) ~= nil)
	end

	-- The text a form's field opened with is no text of yours.
	do
		local roster = block(HTML)
		local prefilled = copy(asked)
		H.clock += 1000
		R.focus(roster, field_path(roster))
		local mine = shown(roster)
		TextEdit.set(mine.buf, "Ship it to everyone")
		mine.seed = "Ship it to everyone"
		R.adopt(roster, copy(idle_list), os.time())
		local draft = roster.ui.drafts["101"]
		check("the text a field opened with goes with its question", draft == nil or (draft.buf.text == "" and draft.flights == nil))
		R.adopt(roster, prefilled, os.time())
	end

	-- A reload keeps each text at its field; a password goes.
	for _, html in { HTML, secret_form } do
		local roster, save, reload = block(html)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "my long reply")
		H.clock += 1000
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, "hunter2")
		local saved = save()
		check("no old Simul reads the reply as the answer", saved.view_state.choices.answer_input == nil)
		roster = reload()
		R.adopt(roster, copy(asked), os.time())
		check("the reply comes back as the reply", roster.ui.drafts["101"].buf.text == "my long reply")
		check(if html == HTML then "and the answer as the answer" else "and the password is gone",
			Field.typed(roster.ui, 101) == (if html == HTML then "hunter2" else "") and holds(saved, "hunter2") == (html == HTML))
	end

	-- What a Simul up to 0.485.0 saved: one text for both.
	for name, case in {
		["its question still asks"] = { asked, "", "typed for the form" },
		["its question is gone"] = { idle_list, "typed for the form", "" },
	} do
		local roster, save, reload = block(HTML)
		H.clock += 1000
		R.focus(roster, field_path(roster))
		local input = copy(roster.ui.answer_input)
		input.seed = ""
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "typed for the form")
		local saved = save()
		saved.fields, saved.view_state.choices.question_field, saved.view_state.choices.answer_input = nil, nil, input
		roster = reload()
		R.adopt(roster, copy(case[1]), os.time())
		check("an older save, " .. name, roster.ui.drafts["101"].buf.text == case[2] and Field.typed(roster.ui, 101) == case[3],
			roster.ui.drafts["101"].buf.text .. " / " .. Field.typed(roster.ui, 101))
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
		R.focus(roster, field_path(roster))
		TextEdit.insert(shown(roster).buf, "hunter2")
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

	-- No row's pencil moves a password out of its field.
	local typing = block(secret_html2)
	H.clock += 1000
	R.focus(typing, field_path(typing))
	local pw = shown(typing)
	TextEdit.insert(pw.buf, "hunter2")
	local over = Reply.draft(typing.ui, Model.by_pane(typing.list.agents, 101), os.time())
	over.flights = { { id = "f", text = "yes", state = "not_sent", at = 1, console = { id = "c1", text = "yes" } } }
	R.perform(typing, "recall", "101:f")
	check("a row's pencil leaves a password field alone", pw.buf.text == "hunter2" and pw.secret == true, pw.buf.text)

	-- A field after a password field takes no password mark along.
	local marked = block(secret_html2)
	H.clock += 1000
	R.focus(marked, field_path(marked))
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

	FA.source = function() return Form.parse(HTML) end

	-- A sphere view: its list holds copies of the agents, and it hides some.
	local QueueOpen = require("../../lib/queue_open")
	local FocusView = require("../../lib/focus_view")
	local function in_sphere(source, change)
		local out = copy(source)
		out.at, out.rev = os.time() + 1, (out.rev or 0) + 1
		out.focus = { mode = "Work", view = { "dev" }, mapped = { "dev" } }
		out.focus_home = "/test"
		out.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"/work","modes":["Work"]},{"name":"pim","projects_folder":"/personal","modes":["Personal"]}]}'
		for _, agent in out.agents do
			agent.spheres = { "dev" }
			change(agent)
		end
		return out
	end
	local function three(agent)
		agent.crew, agent.lineage = nil, nil
		if agent.pane == 101 or agent.pane == 102 or agent.pane == 103 then agent.state, agent.lane, agent.dialog = "idle", "needs", nil
		else agent.state, agent.lane, agent.dialog = "working", "working", nil end
	end
	do
		local roster = block(HTML)
		R.adopt(roster, in_sphere(asked, function() end), os.time())
		local ctx = R.ctx(roster)
		check("the view draws copies", ctx.list ~= roster.list)
		R.perform(roster, "answer-field", "101:1:2")
		local drawn = Model.by_pane(R.ctx(roster).list.agents, 101).dialog
		check("a tap on a form shows at once in a sphere view", drawn.live.fields[1].picked[2] == true and drawn.live.fields[1].picked[1] == false)
	end
	do
		local roster = block(HTML)
		R.adopt(roster, in_sphere(idle_list, three), os.time())
		R.ctx(roster)
		roster.ui.view, roster.ui.lane, roster.ui.open, roster.ui.cursor = "agents", "needs", 102, { needs = 102 }
		assert(require("../../lib/close_undo").hold(roster, { kind = "close", pane = 101, title = "x" }, 101, { api = H.tern, confirm = function() end, refresh = R.refilter }))
		roster.focus_order = true
		roster.ui.sheet = nil
		roster.focus_pin = -1
		R.ctx(roster)
		check("no key lands on a card held for its close, in a sphere view too", table.find(roster.order.needs, 101) == nil and table.find(roster.order.needs, 103) ~= nil,
			table.concat(roster.order.needs, ","))
	end
	do
		local roster = block(HTML)
		R.adopt(roster, copy(in_sphere(idle_list, three)), os.time())
		R.ctx(roster)
		roster.ui.view, roster.ui.lane = "agents", "needs"
		local panes = table.clone(roster.order.needs)
		roster.ui.open, roster.ui.cursor.needs = panes[1], panes[1]
		roster.leaving_at[panes[2]] = H.clock
		H.block.key(roster, { name = "j", text = "j" }, H.cx)
		check("j passes a card that folds out", roster.ui.open == panes[3], tostring(roster.ui.open))
		H.block.key(roster, { name = "k", text = "k" }, H.cx)
		check("and so does k", roster.ui.open == panes[1], tostring(roster.ui.open))
		-- From the folded card itself, on both sides and to another lane.
		for key, to in { j = panes[3], k = panes[1] } do
			roster.ui.open, roster.ui.cursor.needs = nil, panes[2]
			H.block.key(roster, { name = key, text = key }, H.cx)
			check(key .. " from a folded card goes on from its place", roster.ui.open == to, tostring(roster.ui.open))
		end
		for _, pane in panes do roster.leaving_at[pane] = H.clock end
		roster.ui.open, roster.ui.lane, roster.ui.cursor.needs = nil, "needs", panes[1]
		for _, key in { "j", "k", "l", "h" } do
			H.block.key(roster, { name = key, text = key }, H.cx)
			check("no key opens a folded card: " .. key, roster.ui.open == nil or roster.leaving_at[roster.ui.open] == nil, tostring(roster.ui.open))
		end
	end
	do
		local roster = block(HTML)
		R.adopt(roster, in_sphere(idle_list, three), os.time())
		R.ctx(roster)
		roster.ui.view, roster.ui.lane, roster.ui.open, roster.ui.cursor.needs = "agents", "needs", 101, 101
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 101), os.time())
		TextEdit.set(draft.buf, "go on")
		R.send(roster, 101, nil)
		local id
		for _, r in roster.outbox do if r.act == "send" then id = r.id end end
		local hides = in_sphere(idle_list, function(agent)
			three(agent)
			if agent.pane == 101 then agent.spheres = { "pim" } end
		end)
		R.adopt(roster, hides, os.time())
		roster.ui.open, roster.ui.sheet, roster.ui.notice = 101, nil, nil
		R.ctx(roster)
		check("the view hides it", FocusView.hidden(roster, 101))
		R.absorb(roster, id, { status = "not_sent", gen = roster.ui.gen, at = os.time(), detail = "its state changed" })
		check("a failed send of a hidden card says so", roster.ui.notice ~= nil and string.find(roster.ui.notice.text, "Not sent: its state changed", 1, true) == 1, roster.ui.notice and roster.ui.notice.text)
		roster.ui.open, roster.ui.notice, roster.outbox = 101, nil, {}
		QueueOpen.dismiss(roster)
		check("the dismiss chord leaves a hidden card alone", #roster.outbox == 0 and roster.ui.notice ~= nil and roster.ui.notice.text == "No card that needs you is open", roster.ui.notice and roster.ui.notice.text)
	end
	for _, act in { "row-open", "view-agents", "lane" } do
		local roster = block(HTML)
		roster.ui.page = { name = "simul" }
		R.perform(roster, act, if act == "lane" then "needs" else "101")
		check("a project page does not cover the card you go to: " .. act, roster.ui.page == nil)
	end
end

return Cases
