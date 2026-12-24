--!nonstrict
-- Text typed into a card's form field reaches the card's answers, whatever
-- acts next, and a refusal that omp never saw keeps those answers.
local H = require("./focus_runtime")
local Ask = require("../../lib/ask")
local Form = require("../../lib/form")
local FA = require("../../lib/form_answers")
local Model = require("../../lib/model")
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
end

return Cases
