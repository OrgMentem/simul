--!nonstrict
-- omp's recorded questions on the real roster: the reader (lib/questions.luau)
-- gets record files, a `ps` and a pane of the test's own.
local H = require("./focus_runtime")
local Ask = require("../../lib/ask")
local C = require("../../lib/contracts")
local DeckFill = require("../../lib/deck_fill")
local FA = require("../../lib/form_answers")
local Field = require("../../lib/field")
local Form = require("../../lib/form")
local Model = require("../../lib/model")
local Questions = require("../../lib/questions")
local Store = require("../../lib/store")
local TextEdit = require("../../lib/textedit")
local Fake = require("./fake_ui")
local json = require("./json")
local cards = require("../samples/cards")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	print("ok questions card: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

-- Real JSON of an answer, with `[]` for the lists that tern.json.array marks.
local marked = setmetatable({}, { __mode = "k" })
H.tern.json.array = function(value)
	value = value or {}
	marked[value] = true
	return value
end
local function encode(value): string
	if value == H.tern.json.null then return "null" end
	if type(value) == "string" then return json.quote(value) end
	if type(value) ~= "table" then return tostring(value) end
	local out = {}
	if marked[value] or #value > 0 then
		for _, item in ipairs(value) do table.insert(out, encode(item)) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	for key, item in value do table.insert(out, json.quote(key) .. ":" .. encode(item)) end
	return "{" .. table.concat(out, ",") .. "}"
end

local FORM_ID, DECK_ID = "00000000000000a1", "00000000000000d1"
local FORM = [[{"id":"00000000000000a1","at":1,"kind":"form","title":"Which channel?","declinable":false,
	"sections":[{"title":[],"blocks":[{"kind":"field","field":0},{"kind":"field","field":1}]}],
	"fields":[
		{"kind":"choice","name":"channel","label":[{"text":"Channel"}],"question":"Which channel?","required":true,"multi":false,"select":false,"other":false,
			"options":[{"value":"stable","label":[{"text":"Stable"}],"checked":true,"disabled":false},{"value":"beta","label":[{"text":"Beta"}],"checked":false,"disabled":false}]},
		{"kind":"text","name":"why","label":[{"text":"Why"}],"question":"Why?","required":false,"type":"text","multiline":false,"value":"","placeholder":""}],
	"cards":[]}]]
local function deck_card(name: string): string
	return string.format([[{"name":"%s","question":"%s?","yes":"Keep","no":"Drop","blocks":[{"kind":"text","heading":false,"spans":[{"text":"%s?"}]}]}]], name, name, name)
end
local DECK = [[{"id":"00000000000000d1","at":1,"kind":"form","title":"one?","declinable":false,"sections":[],"fields":[],"cards":[]]
	.. deck_card("one") .. "," .. deck_card("two") .. "," .. deck_card("three") .. "]}"
local CALL = "Allow tool: bash\\nmake a\\nmake b\\nmake c\\nmake d\\nmake e\\nmake f"
local function approval(id: string): string
	return string.format([[{"id":"%s","at":1,"kind":"approval","title":"Allow bash?","tool":"bash","text":"%s","session":"Approve for this session"}]], id, CALL)
end
local FIRST, SECOND = "00000000000000b1", "00000000000000b2"

local HTML = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'

function Cases.run(R)
	local files, writes, held, fenced, published, rev = {}, {}, nil, false, nil, 0
	local silent, unlisted = false, false -- `ps` gives no answer; the folder cannot be listed
	local PATH = "/feeds/questions/4711.json"
	local stored = Store.get
	Store.get = function(api, key)
		return if key == C.list_key(H.cx.pane) then copy(published) else stored(api, key)
	end

	-- The host half starts anew: nothing in the reader's memory.
	local reader
	Questions.shared = function() return reader end
	local function load_host()
		reader = Questions.new({
			fs = {
				list = function(dir)
					assert(not unlisted, "no list")
					local out = {}
					for path in files do
						if string.sub(path, 1, #dir + 1) == dir .. "/" then table.insert(out, string.sub(path, #dir + 2)) end
					end
					return out
				end,
				read = function(path) return assert(files[path], "no file") end,
			},
			json = { encode = encode },
			now = function() return H.clock end,
			time = os.time,
			timer = function() end,
			write = function(pane, text) table.insert(writes, { pane = pane, text = text }) end,
			ps = function(pids, cb)
				local function answer()
					if silent then return cb(nil) end
					local found = {}
					for _, pid in pids do found[pid] = "front" end
					cb(found)
				end
				if held ~= nil then table.insert(held, answer) else answer() end
			end,
			dir = "/feeds",
			fenced = function() return fenced end,
		})
	end

	local function record(questions: string, ended: string?, refused: string?, deaf: boolean?)
		files[PATH] = string.format(
			[[{"v":1,"pid":4711,"pane":101,"session":"/s/x_s1.jsonl","seam":["showFormDialog"],"listening":%s,"note":"","questions":[%s],"ended":[%s],"refused":[%s]}]],
			tostring(deaf ~= true), questions, ended or "", refused or "")
	end
	local function ended_by(id: string, by: string, msg: string?): string
		return string.format([[{"id":"%s","by":"%s","how":"answered",%s"at":2}]], id, by, if msg ~= nil then '"msg":"' .. msg .. '",' else "")
	end

	-- The window's next list. Its drawing of omp's form stays as long as the
	-- agent waits, as the window reads the pane later than omp writes its record.
	local function publish(change: ((agent: any) -> ())?)
		rev += 1
		published = copy(sample.list)
		published.at, published.rev = os.time(), rev
		for _, agent in published.agents do
			if agent.pane == 101 then
				agent.state, agent.lane, agent.exact_session = "waiting_input", "needs", "s1"
				agent.dialog = Ask.dialog(Ask.read(json.decode(cards.start)))
				if change ~= nil then change(agent) end
			end
		end
	end
	local function look(roster)
		H.clock += 300
		R.look(roster)
	end
	local function start(saved: any?, closed: boolean?)
		local roster = R.init(H.cx, saved)
		roster.ui.view, roster.ui.lane, roster.ui.cursor.needs = "agents", "needs", 101
		R.look(roster)
		roster.ui.lane, roster.ui.cursor.needs, roster.ui.open = "needs", 101, if closed then nil else 101
		return roster
	end
	local function fresh(questions: string?, change: ((agent: any) -> ())?, closed: boolean?)
		files, writes, held = {}, {}, nil
		H.values[C.out_key(H.cx.pane)] = nil
		load_host()
		if questions ~= nil then record(questions) end
		publish(change)
		return start(nil, closed)
	end
	local function card(roster) return Model.by_pane(roster.list.agents, 101) end
	local function answers(roster): { any }
		local out = {}
		for _, item in roster.outbox do
			if item.act == "answer" then table.insert(out, item) end
		end
		return out
	end
	local function message(n: number): any
		local body = string.match(writes[n].text, "^\27%[200~simul%-answer:(.*)\27%[201~$")
		return json.decode(assert(body, "one bracketed paste")), body
	end
	local function typing(roster, text: string)
		R.perform(roster, "drawer-other", "101:2")
		assert(Model.form_field_open(roster.ui, card(roster)), "the text field opens")
		TextEdit.insert(Field.of(roster.ui, card(roster), os.time()).buf, text)
	end
	local function row(roster): any?
		local draft = roster.ui.drafts["101"]
		return if draft ~= nil and draft.flights ~= nil then draft.flights[1] else nil
	end

	-- A form.
	local roster = fresh(FORM)
	check("the record's form takes the place of the drawn one", C.ask_id(card(roster).dialog) == FORM_ID and #card(roster).dialog.live.fields == 2)
	local main = H.block.view(roster, H.cx).main
	check("the open card draws it, with its Submit", Fake.find(main, function(node)
		return string.sub(Fake.act(node) or "", 1, #"drawer-submit=101:") == "drawer-submit=101:"
	end) ~= nil)
	R.perform(roster, "answer-field", "101:1:2")
	typing(roster, "the longest reason")
	check("nothing goes before Submit", #writes == 0)
	R.perform(roster, "drawer-submit", "101")
	local out = answers(roster)[1]
	local sent, body = message(1)
	check("Submit writes one message into the agent's pane", #writes == 1 and writes[1].pane == 101 and sent.msg == out.id and sent.id == FORM_ID and type(sent.at) == "number")
	local fields = sent.answer.fields
	check("it holds every field, with what you set", #fields == 2 and fields[1].name == "channel" and #fields[1].on == 1 and fields[1].on[1] == 1 and fields[1].set == true
		and fields[2].name == "why" and fields[2].text == "the longest reason" and fields[2].set == true and sent.answer.flagged == nil, body)
	check("an empty list stays a list", string.find(body, '"cards":[]', 1, true) ~= nil, body)
	check("the record is for no window and holds no answer", out.window == C.HOST_WINDOW and out.payload.form.changes == nil
		and string.find(encode(H.values[C.out_key(H.cx.pane)]), "the longest reason", 1, true) == nil)
	R.flush(roster)
	look(roster)
	check("the outbox goes to kv again, the answer does not go to omp again", #writes == 1 and #answers(roster) == 1)
	do
		local again = R.init(H.cx, copy(H.block.save(roster)))
		R.adopt_outbox(again)
		check("nor from the outbox of an earlier load", #writes == 1 and #answers(again) == 0)
	end
	record("", ended_by(FORM_ID, "card", out.id))
	look(roster)
	check("omp's word ends the answer", #answers(roster) == 0 and next(reader:acks()) == nil)
	publish()
	look(roster)
	check("the drawing of the answered form does not come back", card(roster).dialog == nil)
	publish(function(agent) agent.state, agent.lane, agent.dialog = "working", "working", nil end)
	look(roster)
	check("an answer that omp took leaves no row", roster.forms[101] == nil and row(roster) == nil)

	-- omp's own check of the answers.
	roster = fresh(FORM)
	typing(roster, "soon")
	R.perform(roster, "drawer-submit", "101")
	local first = answers(roster)[1].id
	record(FORM, nil, string.format([[{"msg":"%s","id":"%s","why":"check","fields":{"1":"Name a version"},"at":2}]], first, FORM_ID))
	look(roster)
	check("a refused check stands at its field and keeps the draft", #answers(roster) == 0 and roster.forms[101].fields[2].ch.text == "soon"
		and card(roster).dialog.live.fields[2].error == "Name a version", card(roster).dialog.live.fields[2].error)
	check("the card is open again", roster.ui.open == 101, roster.ui.open)
	R.perform(roster, "drawer-submit", "101")
	sent = message(2)
	check("the second Submit goes flagged, under a new id", #writes == 2 and sent.answer.flagged == true and sent.answer.fields[2].text == "soon" and sent.msg ~= first)

	-- The pane was first.
	roster = fresh(FORM)
	typing(roster, "typed on the card")
	record("", ended_by(FORM_ID, "pane"))
	look(roster)
	check("a form that the pane answered leaves the card", card(roster).dialog == nil and #writes == 0)
	publish(function(agent) agent.state, agent.lane, agent.dialog = "working", "working", nil end)
	look(roster)
	check("what you typed waits in a row above the reply field", row(roster) ~= nil and row(roster).text == "typed on the card" and row(roster).state == "not_sent",
		row(roster) and row(roster).text)

	-- Cancel, and an answer that cannot start.
	roster = fresh(FORM)
	fenced = true
	R.perform(roster, "drawer-cancel", "101")
	fenced = false
	check("an answer that cannot start leaves the card free and says why", #writes == 0 and #answers(roster) == 0
		and Model.answering(roster.ui, card(roster)) == nil and string.find(roster.ui.notice.text, "Not answered: ", 1, true) == 1, roster.ui.notice.text)
	R.perform(roster, "drawer-cancel", "101")
	check("Cancel is one message", #writes == 1 and message(1).answer == "cancel" and message(1).id == FORM_ID)

	-- A deck.
	local function place(): any return card(roster).dialog.live.deck end
	local function deck(act: string, at: number)
		R.perform(roster, "drawer-" .. act, string.format("101:%d:%s", at, DECK_ID))
	end
	roster = fresh(DECK)
	main = H.block.view(roster, H.cx).main
	check("the deck's top card swipes to the card's own acts", Fake.find(main, function(node)
		local actions = node.p ~= nil and node.p.actions
		return type(actions) == "table" and actions.swipe ~= nil and actions.swipe.right == "drawer-yes=101:1:" .. DECK_ID
	end) ~= nil)
	roster.ui.return_touch = true
	deck("yes", 1)
	check("a verdict shows the next card at once and sends nothing", place().at == 2 and #writes == 0 and #answers(roster) == 0, place().at)
	check("and brings it into view on a phone", (DeckFill.reveal(roster, roster.ui, roster.list)) == 101)
	deck("no", 1)
	check("a swipe of the card before changes nothing", place().at == 2)
	R.perform(roster, "deck", "no")
	check("a key decides the card on top", place().at == 3)
	deck("undo", 3)
	deck("undo", 2)
	for n, verdict in { true, false, "skip" } :: { any } do
		R.perform(roster, "answer", nil, n)
		check("⌃" .. n .. " decides the card on top", #reader:deck(101).to == n and reader:deck(101).to[n] == verdict and #writes == 0, roster.ui.notice and roster.ui.notice.text)
	end
	deck("undo", 4)
	deck("undo", 3)
	check("Undo takes it back", place().at == 2)
	deck("no", 2)
	deck("skip", 3)
	check("every card is decided", place().done == true and #writes == 0)

	-- A reload in the middle of a deck.
	local saved = copy(H.block.save(roster))
	load_host()
	roster = start(saved)
	check("a reload keeps the verdicts", place().done == true)
	deck("submit", 4)
	sent, body = message(1)
	check("Submit sends the whole deck once", #writes == 1 and #sent.answer.cards == 3 and sent.answer.cards[1].name == "one" and sent.answer.cards[1].to == true
		and sent.answer.cards[2].to == false and string.find(body, '"to":null', 1, true) ~= nil and string.find(body, '"fields":[]', 1, true) ~= nil
		and sent.answer.cards[1].set == true and sent.answer.cards[2].set == true and sent.answer.cards[3].set == true, body)
	check("one answer at a time", (function()
		deck("undo", 4)
		deck("submit", 4)
		return #writes == 1 and #answers(roster) == 1
	end)())

	-- A reload with a draft: `ps` answers after the first list, which still has
	-- the drawn form.
	roster = fresh(FORM)
	typing(roster, "kept over a reload")
	R.perform(roster, "answer-field", "101:1:2")
	saved = copy(H.block.save(roster))
	held = {}
	load_host()
	roster = start(saved)
	check("the draft waits while nobody knows the omp", card(roster).dialog == nil and roster.forms[101] == nil and row(roster) == nil)
	for _, answer in held do answer() end
	held = nil
	look(roster)
	look(roster)
	check("then it is back on the form", roster.forms[101] ~= nil and roster.forms[101].fields[1].ch.picks[2] == true
		and roster.forms[101].fields[2].ch.text == "kept over a reload" and row(roster) == nil)

	-- The same reload, and the first `ps` gives no answer.
	silent = true
	load_host()
	roster = start(saved)
	look(roster)
	check("a ps without an answer does not end the draft", roster.forms[101] == nil and row(roster) == nil)
	silent = false
	H.clock += 2000
	look(roster)
	look(roster)
	local function drafted(): boolean
		local state = roster.forms[101]
		return state ~= nil and state.fields[1].ch.picks[2] == true and state.fields[2].ch.text == "kept over a reload" and row(roster) == nil
	end
	check("and the next one brings it back", drafted())

	-- Both sides reload together. The drawn form must not take the draft's
	-- place before or after the process check.
	record(FORM, nil, nil, true)
	held = {}
	load_host()
	roster = start(copy(saved))
	check("two reloads: the draft waits for ps", card(roster).dialog == nil and row(roster) == nil)
	for _, answer in held do answer() end
	held = nil
	look(roster)
	look(roster)
	check("two reloads: the draft is back before omp listens", drafted())
	record(FORM)
	look(roster)
	check("two reloads: the selection and text survive", drafted())

	-- The record is out of reach for a moment.
	record(FORM, nil, nil, true)
	look(roster)
	check("a reload of omp's extension keeps the draft", C.ask_id(card(roster).dialog) == FORM_ID and drafted())
	record(FORM)
	look(roster)
	check("also when it listens again", drafted())
	unlisted = true
	publish()
	look(roster)
	unlisted = false
	check("a folder that cannot be listed keeps the draft", C.ask_id(card(roster).dialog) == FORM_ID and drafted())

	-- The agent's wait gets another start under the same question.
	roster = fresh(FORM)
	typing(roster, "still open")
	publish(function(agent) agent.since += 5 end)
	look(roster)
	check("an open text field stays with its recorded question", Model.form_field_open(roster.ui, card(roster))
		and Field.of(roster.ui, card(roster), os.time()).buf.text == "still open" and row(roster) == nil, roster.ui.notice and roster.ui.notice.text)

	saved = copy(H.block.save(roster))
	record(FORM, nil, nil, true)
	load_host()
	roster = start(saved)
	look(roster)
	record(FORM)
	look(roster)
	check("two reloads keep uncommitted text in its field", Model.form_field_open(roster.ui, card(roster))
		and Field.of(roster.ui, card(roster), os.time()).buf.text == "still open" and row(roster) == nil)

	-- An approval. The card counts as unread, so its alert goes with the answer.
	local function unread(agent: any) agent.seen = false end
	local function tap(id: string, n: number?)
		R.perform(roster, "answer", string.format("101:%d:%s", n or 1, id))
	end
	roster = fresh(approval(FIRST), unread)
	check("the approval shows its call", card(roster).dialog.live.key == FIRST and string.find(card(roster).dialog.live.screen, "make f", 1, true) ~= nil)
	H.clock += C.LIMIT.approval_arm_ms - 1
	tap(FIRST)
	check("a tap within 500 ms sends nothing", #writes == 0 and #answers(roster) == 0)
	record(approval(SECOND))
	look(roster)
	H.clock += 1000
	tap(FIRST)
	check("a tap for the call before sends nothing", card(roster).dialog.live.key == SECOND and #writes == 0 and #answers(roster) == 0)
	tap(SECOND)
	sent = message(1)
	check("a good tap approves once, with the sum of what the card showed", #writes == 1 and sent.id == SECOND and sent.answer.approve == "once"
		and sent.answer.seen == H.tern.sha256(string.gsub(CALL, "\\n", "\n") .. "\0\0Approve"))
	local read = nil
	for _, item in roster.outbox do
		if item.act == "read" then read = item end
	end
	check("the window marks the wait as read, which clears its alert", read ~= nil and read.pane == 101 and read.payload.at == card(roster).since and read.payload.state == "waiting_input")
	tap(SECOND)
	check("a second tap sends nothing", #writes == 1)

	roster = fresh(approval(FIRST), nil, true)
	H.clock += 1000
	roster.ui.open = nil
	tap(FIRST)
	check("a closed card with the start of a long call sends nothing", #writes == 0 and #answers(roster) == 0)

	-- No record: the window answers, as before.
	local wired = FA.source
	FA.source = function() return Form.parse(HTML) end
	roster = fresh(nil)
	check("without a record the drawn form stays", card(roster).dialog ~= nil and C.ask_id(card(roster).dialog) ~= FORM_ID)
	R.perform(roster, "answer-field", "101:1:2")
	R.perform(roster, "drawer-submit", "101")
	out = answers(roster)[1]
	check("and its Submit is a record for the window", #writes == 0 and out ~= nil and out.window ~= C.HOST_WINDOW and #out.payload.form.changes == 1)
	FA.source = wired
end

return Cases
