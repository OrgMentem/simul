--!nonstrict
-- What a key, a tap or a cut reaches when the screen changed under it, through
-- the real roster: a field that closes while you type (lib/text_leave.luau), a
-- question that takes another's place (lib/model.luau `call_refusal`), and the
-- clipboard after a cut of a paste or image token.
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Images = require("../../lib/images")
local Pastes = require("../../lib/pastes")
local Reply = require("../../lib/reply")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok input keys: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function dialog(question, options)
	return { question = question, options = options, live = { step = "question", multi = false, picked = {}, other = true } }
end

-- The sample list with pane 105 asking `asked`, or gone.
local function list_with(asked, gone)
	local list = copy(sample.list)
	list.at = os.time()
	for i = #list.agents, 1, -1 do
		local a = list.agents[i]
		if a.pane == 105 then
			if gone then table.remove(list.agents, i)
			elseif asked then a.state, a.lane, a.dialog = "waiting_input", "needs", asked end
		end
	end
	return list
end

local function key(R, r, k)
	H.block.key(r, k, H.cx)
	H.clock += 100
end

local function char(R, r, c)
	key(R, r, { name = c, text = c })
end

local function answers(r)
	local out = {}
	for _, rec in r.outbox do
		if rec.act == "answer" then table.insert(out, rec) end
	end
	return out
end

local function typing(R, gone)
	local r = R.init(H.cx, nil)
	R.adopt(r, list_with(nil), os.time())
	r.ui.view = "agents"
	R.select(r, 105)
	R.perform(r, "reply", "105")
	for c in string.gmatch("fix", ".") do char(R, r, c) end
	R.adopt(r, list_with(if gone then nil else dialog("Which database?", { "pg", "sqlite" }), gone), os.time())
	H.clock += 100
	return r
end

local function untouched(r)
	if r.ui.sheet ~= nil or #r.outbox > 0 then return false end
	for _ in require("../../lib/close_undo").view(r) or {} do return false end
	return true
end

local function closes(R)
	for _, gone in { false, true } do
		local what = if gone then "the agent exits" else "a question arrives"
		local r = typing(R, gone)
		for _, c in { "x", "d", "i", "s", "1" } do char(R, r, c) end
		key(R, r, { name = "enter" })
		key(R, r, { name = "1", ctrl = true })
		check(what .. ": what you were still typing reaches no card", r.ui.editing == nil and untouched(r))
		check(what .. ": the draft is kept", r.ui.drafts["105"].buf.text == "fix", r.ui.drafts["105"].buf.text)
		if gone then
			check("the reason shows when no card shows it", r.ui.notice ~= nil and string.find(r.ui.notice.text, "the agent is gone", 1, true) ~= nil, r.ui.notice and r.ui.notice.text)
		end
	end
	local r = typing(R, false)
	H.clock += 2000
	key(R, r, { name = "1", ctrl = true })
	check("after a pause a key acts as before", #answers(r) == 1)
	r = typing(R, false)
	key(R, r, { name = "escape" })
	key(R, r, { name = "1", ctrl = true })
	check("esc ends the wait", #answers(r) == 1)
	r = typing(R, false)
	H.block.event(r, { ev = "action", act = "noop", id = "main.app" }, H.cx)
	key(R, r, { name = "1", ctrl = true })
	check("a tap ends the wait", #answers(r) == 1)
	r = typing(R, false)
	H.block.event(r, { ev = "select", id = "x", item = "y" }, H.cx)
	key(R, r, { name = "1", ctrl = true })
	check("a tap on a row ends the wait", #answers(r) == 1)
end

local function replaced(R)
	local first, second = dialog("Delete the branch?", { "no", "yes" }), dialog("Delete the database?", { "no", "yes" })
	local function asking()
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with(first), os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		H.clock += 2000
		return r
	end
	local function drawn(r)
		local agent
		for _, a in r.list.agents do
			if a.pane == 105 then agent = a end
		end
		return "105:2:" .. require("../../lib/ask_keys").id(agent.dialog, agent.dialog.live)
	end
	local r = asking()
	local tap = drawn(r)
	R.adopt(r, list_with(second), os.time())
	H.clock += 2000
	R.perform(r, "answer", tap)
	check("a tap drawn for the old question is refused", #answers(r) == 0 and r.ui.notice ~= nil)
	R.perform(r, "answer", drawn(r))
	check("a tap on the new one answers it", #answers(r) == 1)

	r = asking()
	R.adopt(r, list_with(second), os.time())
	H.clock += 100
	key(R, r, { name = "2", ctrl = true })
	check("a key just after the question changed is refused", #answers(r) == 0 and r.ui.notice ~= nil)
	H.clock += 600
	key(R, r, { name = "2", ctrl = true })
	check("and answers once the question has shown", #answers(r) == 1)

	r = asking()
	R.perform(r, "dialog-focus", nil)
	R.adopt(r, list_with(second), os.time())
	H.clock += 2000
	check("the dialog keys do not pass to the new question", r.ui.ask_keys == nil)
	key(R, r, { name = "enter" })
	check("so Return answers nothing", #answers(r) == 0)
end

local function cuts(R)
	local r = R.init(H.cx, nil)
	local clip
	H.cx.copy = function(_, text) clip = text end
	Pastes.set_dir("/tmp/simul")
	R.adopt(r, list_with(nil), os.time())
	r.ui.view = "agents"
	R.select(r, 105)
	R.perform(r, "reply", "105")
	local long = string.rep("the error line\n", 80)
	key(R, r, { name = "paste", text = long })
	local draft = r.ui.drafts["105"]
	Images.attach(draft.buf, "", "/tmp/a b.png")
	draft.buf.text ..= Images.ICON .. "#1"
	draft.buf.cursor, draft.buf.anchor = utf8.len(draft.buf.text), nil
	local before = draft.buf.text
	local plain = {}
	for _, mark in Images.decor(before, draft.buf) do table.insert(plain, mark.plain) end
	table.sort(plain)
	check("Tern's own copy of a token gives the text and the mention", #plain == 2 and plain[1] == '@"/tmp/a b.png"' and plain[2] == long)
	key(R, r, { name = "a", meta = true })
	key(R, r, { name = "x", meta = true })
	check("a cut puts the paste's text and the image's mention on the clipboard", clip == long .. '@"/tmp/a b.png"', clip)
	key(R, r, { name = "z", meta = true })
	check("undo brings the tokens back", draft.buf.text == before and Pastes.expand(draft.buf.text, draft.buf.pastes) ~= nil, draft.buf.text)
end

-- Your own esc or send closes the field: the next key acts.
local function own_close(R)
	for _, how in { { name = "escape" }, { name = "enter", meta = true } } do
		local r = R.init(H.cx, nil)
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 105 then a.state, a.lane = "idle", "idle" end
		end
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		R.perform(r, "reply", "105")
		for c in string.gmatch("fix", ".") do char(R, r, c) end
		key(R, r, how)
		char(R, r, "?")
		check("after your own " .. how.name .. " the next key acts", r.ui.editing == nil and r.ui.sheet ~= nil and r.ui.sheet.kind == "keys", string.format("editing=%s sheet=%s outbox=%d notice=%s", tostring(r.ui.editing), tostring(r.ui.sheet and r.ui.sheet.kind), #r.outbox, tostring(r.ui.notice and r.ui.notice.text)))
	end
end

-- Your own close takes the agent's draft: with no close sheet to say so, a
-- notice names what was not sent.
local function close_unsent(R)
	for _, what in { "typed", "row", "nothing", "asked" } do
		local r = R.init(H.cx, nil)
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 105 then a.state, a.lane = if what == "asked" then "working" else "idle", if what == "asked" then "working" else "idle" end
		end
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		if what == "typed" or what == "asked" then
			R.perform(r, "reply", "105")
			for c in string.gmatch("not yet", ".") do char(R, r, c) end
			key(R, r, { name = "escape" })
		elseif what == "row" then
			for _, a in r.list.agents do
				if a.pane == 105 then
					Reply.draft(r.ui, a, os.time()).flights = { { id = "f", text = "queued words", state = "not_sent", at = 1 } }
				end
			end
		end
		R.perform(r, "sheet-close", "105")
		if what == "asked" then
			assert(r.ui.sheet ~= nil and r.ui.sheet.kind == "close", "a working agent's close asks nothing")
			key(R, r, { name = "enter" })
		else
			H.clock += 7000
			for _, timer in table.clone(H.timers) do
				if timer.ms == require("../../lib/close_undo").MS then timer.fn() end
			end
		end
		local record
		for _, rec in r.outbox do
			if rec.act == "close" then record = rec end
		end
		assert(record ~= nil, "no close went (" .. what .. ")")
		r.ui.notice = nil
		R.absorb(r, record.id, { status = "done", gen = "window", at = os.time() })
		R.look(r)
		local said = r.ui.notice and r.ui.notice.text
		check("a close with " .. what .. " text", r.ui.drafts["105"] == nil and said == (if what == "typed" then "Not sent, the agent is closed: not yet"
			elseif what == "row" then "Not sent, the agent is closed: queued words" else nil), said)
	end
end

-- Two closes that go together: each text gets its notice, one after the other.
local function two_closes(R)
	local r = R.init(H.cx, nil)
	local list = list_with(nil)
	local panes = { 104, 105 }
	for _, a in list.agents do
		if table.find(panes, a.pane) then a.state, a.lane, a.crew, a.dialog = "idle", "idle", nil, nil end
	end
	R.adopt(r, list, os.time())
	r.ui.view = "agents"
	for _, a in r.list.agents do
		if table.find(panes, a.pane) then Reply.replace(Reply.draft(r.ui, a, os.time()), "words for " .. a.pane) end
	end
	for _, pane in panes do R.perform(r, "sheet-close", tostring(pane)) end
	H.clock += 7000
	for _, timer in table.clone(H.timers) do
		if timer.ms == require("../../lib/close_undo").MS then timer.fn() end
	end
	for _, rec in table.clone(r.outbox) do
		if rec.act == "close" then R.absorb(r, rec.id, { status = "done", gen = "window", at = os.time() }) end
	end
	local said = {}
	for _ = 1, 3 do
		r.ui.notice = nil
		R.look(r)
		table.insert(said, if r.ui.notice ~= nil then r.ui.notice.text else "-")
	end
	check("two closes name both texts", table.concat(said, " | ") == "Not sent, the agent is closed: words for 104 | Not sent, the agent is closed: words for 105 | -", table.concat(said, " | "))
end

-- What is no replacement answers at once: your own answer's next question,
-- a tap drawn for the question shown, the same question back.
local function not_replaced(R)
	local first, second = dialog("First?", { "a", "b" }), dialog("Second?", { "c", "d" })
	local function asking()
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with(first), os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		H.clock += 2000
		return r
	end
	first.live.at, first.live.of, second.live.at, second.live.of = 1, 2, 2, 2
	local r = asking()
	key(R, r, { name = "2", ctrl = true })
	R.adopt(r, list_with(second), os.time())
	H.clock += 100
	key(R, r, { name = "1", ctrl = true })
	check("the question your answer led to takes a key at once", #answers(r) == 2, r.ui.notice and r.ui.notice.text)

	r = asking()
	R.adopt(r, list_with(second), os.time())
	H.clock += 100
	local agent
	for _, a in r.list.agents do
		if a.pane == 105 then agent = a end
	end
	R.perform(r, "answer", "105:2:" .. require("../../lib/ask_keys").id(agent.dialog, agent.dialog.live))
	check("a tap drawn for the question shown goes at once", #answers(r) == 1, r.ui.notice and r.ui.notice.text)

	r = asking()
	local hidden = dialog("First?", {})
	hidden.live.step = "hidden"
	R.adopt(r, list_with(hidden), os.time())
	H.clock += 2000
	R.adopt(r, list_with(first), os.time())
	H.clock += 100
	key(R, r, { name = "2", ctrl = true })
	check("the same question back takes a key at once", #answers(r) == 1, r.ui.notice and r.ui.notice.text)
end

-- omp's drawer in the open card: its buttons and rows name their question.
local function drawer(R)
	local function asked(question, multi)
		local root, items = "ask1", {}
		for i, o in { "no", "yes" } do
			items[i] = { id = root .. "/opts/option:" .. (i - 1), k = "item", p = { role = "omp.ask.option", label = o }, c = {} }
		end
		local tree = { id = root, k = "col", p = { role = "omp.editor.ask" }, c = {
			{ id = root .. "/opts", k = "list", p = { role = "omp.ask.options" }, c = items },
			{ id = root .. "/act", k = "row", p = { role = "omp.actions" }, c = { { id = root .. "/submit", k = "button", p = { role = "omp.btn", text = "Submit", actions = { click = "submit" } }, c = {} } } },
		} }
		return { question = question, options = { "no", "yes" }, tree = tree, live = { step = "question", multi = multi, picked = { true }, other = false } }
	end
	-- The submit click and the options list's path, as the card draws them.
	local function drawn(r)
		local click, list
		local seen = {}
		local function walk(node, path)
			if type(node) ~= "table" or seen[node] then return end
			seen[node] = true
			local props = node.p or {}
			local here = if type(props.key) == "string" then (if path == "" then props.key else path .. "." .. props.key) else path
			if props.role == "omp.ask.options" then list = here end
			local act = props.actions and props.actions.click
			if type(act) == "string" and string.find(act, "^drawer%-submit") then click = act end
			for _, kid in node do walk(kid, here) end
		end
		walk(H.block.view(r, H.cx), "")
		list = if list ~= nil then "main." .. list else nil
		return click, list
	end
	local function card(multi)
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with(asked("Delete A?", multi)), os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		H.clock += 2000
		local click, list = drawn(r)
		R.adopt(r, list_with(asked("Delete the database?", multi)), os.time())
		H.clock += 2000
		drawn(r)
		return r, click, list
	end
	local r, click = card(true)
	H.block.event(r, { ev = "action", act = string.match(click, "^[^=]+"), value = string.match(click, "=(.*)$"), id = "x" }, H.cx)
	check("a late tap on the drawer's Submit answers nothing", #answers(r) == 0 and r.ui.notice ~= nil)
	local r2, _, list = card(false)
	H.block.event(r2, { ev = "select", id = list, item = list .. ".mask1_opts_option_1" }, H.cx)
	check("a late tap on a drawer row answers nothing", #answers(r2) == 0 and r2.ui.notice ~= nil, list)
	local _, now = drawn(r2)
	r2.ui.notice = nil
	H.block.event(r2, { ev = "select", id = now, item = now .. ".mask1_opts_option_1" }, H.cx)
	check("a tap on a row of the question shown answers it", #answers(r2) == 1, r2.ui.notice and r2.ui.notice.text)
end

-- A form's question reads otherwise once the card holds its answers: the
-- Submit drawn before them still sends it.
local function form_submit(R)
	local Ask = require("../../lib/ask")
	local Form = require("../../lib/form")
	local FormAnswers = require("../../lib/form_answers")
	local AskKeys = require("../../lib/ask_keys")
	local HTML = '<form><p>Context line before the questions.</p><p>A second paragraph of rich text that omp draws under another role.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'
	local source = FormAnswers.source
	FormAnswers.source = function() return Form.parse(HTML) end
	local list = copy(sample.list)
	list.at = os.time()
	for _, a in list.agents do
		if a.pane == 101 then
			a.state, a.lane, a.dialog = "waiting_input", "needs", Ask.dialog(Ask.read(require("./json").decode(require("../samples/cards").start)))
		end
	end
	local r = R.init(H.cx, nil)
	R.adopt(r, list, os.time())
	r.ui.view, r.ui.lane, r.ui.cursor.needs = "agents", "needs", 101
	R.select(r, 101)
	H.clock += 2000
	local early
	local seen = {}
	local function walk(x)
		if type(x) ~= "table" or seen[x] then return end
		seen[x] = true
		for k, v in x do
			if k == "click" and type(v) == "string" and string.find(v, "^drawer%-submit") then early = v end
			walk(v)
		end
	end
	walk(H.block.view(r, H.cx))
	local function read()
		for _, a in r.list.agents do
			if a.pane == 101 then return AskKeys.id(a.dialog, a.dialog.live) end
		end
	end
	local before = read()
	R.perform(r, "answer-field", "101:1:2")
	H.clock += 600
	check("the form's two versions word its question differently", read() ~= before)
	H.block.event(r, { ev = "action", act = early, id = "x" }, H.cx)
	check("a Submit drawn before the pick still sends the form", #answers(r) == 1, r.ui.notice and r.ui.notice.text)
	FormAnswers.source = source
end

-- A field's decorations stay small, and one lost file keeps only its token.
local function big_and_lost()
	Pastes.set_dir("/tmp/simul")
	local buf = { text = "", images = {} }
	local small = Pastes.attach(buf, string.rep("AAA\n", 30), os.time(), 1, "g")
	local big = Pastes.attach(buf, string.rep("0123456789abcde\n", 4000), os.time(), 2, "g")
	local marks = Images.decor(small .. big, buf)
	check("past the field's bound a token's copy is the file's path", marks[1].plain == string.rep("AAA\n", 30) and marks[2].plain == buf.pastes[2].path, #marks[2].plain)
	H.files[buf.pastes[1].path] = nil
	local out = Images.copied(small .. big, buf)
	check("a lost file keeps its own token alone", out == small .. string.rep("0123456789abcde\n", 4000), string.sub(out, 1, 40))
end

-- A send that goes by itself leaves what you type elsewhere: another agent's
-- field, find, the crew tab and the open card.
local function away(R)
	local function pair(a_state)
		local list = copy(sample.list)
		list.at = os.time()
		for _, a in list.agents do
			if a.pane == 101 then
				a.state, a.lane, a.dialog, a.crew, a.program, a.omp_session = a_state, if a_state == "working" then "working" else "idle", nil, nil, "omp", "s101"
			elseif a.pane == 103 then
				a.state, a.lane, a.dialog, a.crew, a.program = "idle", "idle", nil, nil, "omp"
			end
		end
		return list
	end
	local function start(a_state)
		local r = R.init(H.cx, nil)
		R.adopt(r, pair(a_state), os.time())
		r.ui.view = "agents"
		return r
	end
	local function sends(r)
		local n = 0
		for _, rec in r.outbox do
			if rec.act == "send" and rec.pane == 101 then n += 1 end
		end
		return n
	end
	-- The turn of 101 has ended: its held text goes after the settle wait.
	local function held(r)
		R.adopt(r, pair("idle"), os.time())
		for _ = 1, 20 do
			H.clock += 200
			R.stopped(r)
		end
	end
	local function hold(r)
		R.select(r, 101)
		R.perform(r, "reply", "101")
		key(R, r, { name = "paste", text = "/compact" })
		R.send(r, 101)
		assert(r.ui.drafts["101"].after_turn, "the command is not held")
	end
	local function other(r)
		R.select(r, 103)
		R.perform(r, "reply", "103")
		for c in string.gmatch("hel", ".") do char(R, r, c) end
	end
	local function kept(r, what)
		for c in string.gmatch("lo", ".") do char(R, r, c) end
		check(what .. ": the text goes", sends(r) == 1, sends(r))
		check(what .. ": the other agent's field keeps the keys and the card", r.ui.editing == 103 and r.ui.open == 103 and r.ui.drafts["103"].buf.text == "hello",
			string.format("editing=%s open=%s text=%s", tostring(r.ui.editing), tostring(r.ui.open), r.ui.drafts["103"].buf.text))
	end

	local r = start("working")
	hold(r)
	other(r)
	held(r)
	kept(r, "a held command at the turn's end")

	r = start("working")
	hold(r)
	H.block.key(r, { name = "f", text = "f", meta = true }, H.cx)
	if not r.ui.search_open then R.perform(r, "search") end
	assert(r.ui.search_open, "find did not open")
	held(r)
	check("a held command leaves find open", sends(r) == 1 and r.ui.search_open == true, tostring(r.ui.search_open))

	r = start("idle")
	R.select(r, 101)
	R.perform(r, "reply", "101")
	key(R, r, { name = "paste", text = "Go on." })
	r.ui.drafts["101"].resend = { prompt = "Go", turn = "t", before = {}, ready = true, key = "k", text = "Go on." }
	other(r)
	R.stopped(r)
	kept(r, "a resend after its rewind")

	-- A cold cache holds the send and releases it later.
	local V = require("../../lib/v_cold")
	local real, release = V.hold, nil
	V.hold = function(_, _, text, send)
		if release ~= nil then return false end
		release = function() send(text) end
		return true
	end
	r = start("idle")
	R.select(r, 101)
	R.perform(r, "reply", "101")
	key(R, r, { name = "paste", text = "Go on." })
	R.send(r, 101)
	check("your own send leaves its field", r.ui.editing == nil and sends(r) == 0)
	other(r)
	assert(release ~= nil, "the send was not held")
	release()
	V.hold = real
	kept(r, "a cold cache's release")

	-- A pick that waited for a dialog's answer.
	r = start("idle")
	for _, a in r.list.agents do
		if a.pane == 101 then
			require("../../lib/after_dialog").put(r.ui, a, "cmd", "101:compact", os.time())
		end
	end
	other(r)
	R.stopped(r)
	kept(r, "a pick that waited for a dialog")

	r = start("idle")
	other(r)
	r.ui.resumes = { ["/s/a.jsonl"] = { file = "/s/a.jsonl", cwd = "/work", title = "a", id = "x", pane = 101, at = os.time() } }
	R.resumes(r, os.time())
	for c in string.gmatch("lo", ".") do char(R, r, c) end
	check("a resumed agent that arrives takes no field", r.ui.editing == 103 and r.ui.open == 103 and r.ui.drafts["103"].buf.text == "hello", tostring(r.ui.editing))

	r = start("idle")
	R.perform(r, "search")
	for c in string.gmatch("zzq", ".") do char(R, r, c) end
	r.ui.resumes = { ["/s/a.jsonl"] = { file = "/s/a.jsonl", cwd = "/work", title = "a", id = "x", pane = 101, at = os.time() } }
	R.resumes(r, os.time())
	char(R, r, "x")
	check("a resumed agent that arrives leaves find open", r.ui.search_open == true and r.ui.search.text == "zzqx" and next(r.leaving_at) == nil,
		tostring(r.ui.search_open))
end

-- One list without an agent proves nothing: what you chose for its dialog
-- waits, until the pane is gone (lib/gone.luau).
local function one_list(R)
	local Q = dialog("Which database?", { "pg", "sqlite" })
	local function list(gone, session)
		local l = list_with(Q, gone)
		for _, a in l.agents do
			if a.pane == 105 then a.omp_session, a.since = session or "s105", 1 end
		end
		return l
	end
	local function chosen()
		local r = R.init(H.cx, nil)
		R.adopt(r, list(), os.time())
		r.ui.checks = { ["105"] = { question = Q.question, ask = require("../../lib/ask_keys").id(Q, Q.live), picked = { true } } }
		r.ui.answers = { ["105"] = { question = Q.question, step = "question", since = 1, done = true, at = os.time() } }
		for _, a in r.list.agents do
			if a.pane == 105 then require("../../lib/after_dialog").put(r.ui, a, "cmd", "105:compact", os.time()) end
		end
		R.adopt(r, list(true), os.time())
		R.stopped(r)
		return r
	end
	local r = chosen()
	check("one list without the agent keeps the checks", r.ui.checks["105"] ~= nil)
	check("and the lock of an answer on its way", r.ui.answers["105"] ~= nil)
	check("and the command picked for after the answer", r.ui.after_dialog["105"] ~= nil)
	r.absent[105] = os.time() - 400
	R.adopt(r, list(true), os.time())
	R.stopped(r)
	check("they go once the agent is gone", r.ui.checks["105"] == nil and r.ui.answers["105"] == nil and r.ui.after_dialog["105"] == nil)
	local said = table.concat(r.lost_said, " ") .. (if r.ui.notice ~= nil then r.ui.notice.text else "")
	check("and the command's end is said", string.find(said, "not run: the agent left the list", 1, true) ~= nil, said)
	r = chosen()
	local Daemon = require("../../lib/daemon_panes")
	local kept_daemon = H.values[Daemon.KEY]
	H.values[Daemon.KEY] = { at = os.time(), panes = { 105 } }
	r.absent[105] = os.time() - 100
	R.adopt(r, list(true), os.time())
	R.stopped(r)
	check("a command does not wait out a long gap", r.ui.after_dialog["105"] == nil and r.ui.checks["105"] ~= nil)
	H.values[Daemon.KEY] = kept_daemon
	r = chosen()
	R.adopt(r, list(false, "another"), os.time())
	R.stopped(r)
	said = table.concat(r.lost_said, " ") .. (if r.ui.notice ~= nil then r.ui.notice.text else "")
	check("another session on return runs nothing, said", r.ui.after_dialog["105"] == nil and string.find(said, "its session changed", 1, true) ~= nil
		and string.find(table.concat((function() local acts = {} for _, x in r.outbox do table.insert(acts, x.act) end return acts end)(), " "), "send", 1, true) == nil, said)
end

-- Ticks belong to the options they were made on: the same words can ask again.
local function asked_again(R)
	local Q = dialog("Which database?", { "pg", "sqlite" })
	local r = R.init(H.cx, nil)
	R.adopt(r, list_with(Q), os.time())
	r.ui.checks = { ["105"] = { question = Q.question, ask = require("../../lib/ask_keys").id(Q, Q.live), picked = { true } } }
	R.adopt(r, list_with(Q), os.time())
	R.stopped(r)
	R.tick(r)
	check("the same ask keeps its ticks", r.ui.checks["105"] ~= nil)
	R.adopt(r, list_with(dialog("Which database?", { "mysql", "redis" })), os.time())
	R.tick(r)
	check("the same words with other options drop them", r.ui.checks["105"] == nil)
end

-- A held command edited into plain text meets a cold cache at the turn's end:
-- the message waits for your pick, and a cancelled one never goes.
local function cold_held(R)
	local V = require("../../lib/v_cold")
	local Cold = require("../../lib/cold")
	H.values[Cold.SETTINGS_KEY] = { cost = 1, ask = "always" }
	local function pair(a_state)
		local list = copy(sample.list)
		list.at = os.time()
		list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"/work","modes":["Work"]},{"name":"pim","projects_folder":"/personal","modes":["Personal"]}]}'
		for _, a in list.agents do
			a.spheres = { if a.pane == 101 then "dev" else "pim" }
			if a.pane == 101 then
				a.state, a.lane, a.dialog, a.crew, a.program = a_state, if a_state == "working" then "working" else "idle", nil, nil, "omp"
				a.omp, a.omp_session, a.exact_session, a.session_file = { version = "19.5.1" }, "s101", "s101", "/tmp/s101.jsonl"
				a.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
				a.context_tokens, a.context_window = 40000, 1000000
				a.compaction = { id = "c101", method = "remote", reason = "idle", at = os.time() - 90, before = 400000, after = 40000, goals = {}, user_since = 0, undo = "ok" }
			end
		end
		return list
	end
	local function looks(r)
		for _ = 1, 20 do
			H.clock += 200
			R.stopped(r)
		end
	end
	local function judged()
		H.clock += 9000
		for _, timer in table.clone(H.timers) do
			if timer.ms == 100 then timer.fn() end
		end
	end
	-- A held send that asks in the sheet, the reply field left.
	local function asked(menu)
		local r = R.init(H.cx, nil)
		R.adopt(r, pair("working"), os.time())
		r.ui.view = "agents"
		R.select(r, 101)
		R.perform(r, "reply", "101")
		key(R, r, { name = "paste", text = "/compact" })
		R.send(r, 101)
		local draft = r.ui.drafts["101"]
		assert(draft.after_turn, "the command is not held")
		draft.buf.text, draft.buf.cursor = "Go on with the release.", 0
		R.adopt(r, pair("idle"), os.time())
		looks(r)
		assert(V.held(r.ui, 101) or V.waiting(r.ui, 101), "the cold cache holds no send")
		-- The menu's sheet, opened while the judge is out.
		if menu ~= nil then
			R.perform(r, "compact-open", menu)
			H.block.view(r, H.cx)
		end
		-- The judge's answer does not come: the sheet asks.
		judged()
		assert(V.popped(r.ui, 101), "the sheet does not ask")
		looks(r)
		H.block.view(r, H.cx)
		return r, draft
	end
	local function sends(r)
		local n = 0
		for _, rec in r.outbox do
			if rec.act == "send" then n += 1 end
		end
		return n
	end
	local function sheet_text(r)
		local view = H.block.view(r, H.cx)
		return if view.layer ~= nil then Fake.text(view.layer) else ""
	end

	local r, draft = asked()
	check("a held text that meets a cold cache waits for your pick", #r.outbox == 0 and V.popped(r.ui, 101), #r.outbox)
	local own
	for _, a in r.list.agents do
		if a.pane == 101 then own = a end
	end
	H.block.event(r, { ev = "edit", id = R.card(r, own) .. ".reply.editor", from = 3, to = 3, text = "", cursor = 3, len = #draft.buf.text }, H.cx)
	check("a move of the caret keeps the message that waits", V.popped(r.ui, 101) and draft.buf.text == "Go on with the release.")
	V.cancel(r, 101)
	looks(r)
	judged()
	looks(r)
	check("a cancelled one does not go later", #r.outbox == 0 and not V.popped(r.ui, 101) and draft.buf.text == "Go on with the release.", #r.outbox)

	-- The send with its sheet on the screen, the reply field left.
	local function drawn()
		local r = asked()
		r.ui.editing = nil
		assert(sheet_text(r):find("Keep", 1, true), "the sheet is not on the screen")
		return r
	end
	r = drawn()
	char(R, r, "x")
	key(R, r, { name = "1", ctrl = true })
	check("no key acts behind the sheet that asks", #r.outbox == 0 and V.popped(r.ui, 101), #r.outbox)
	H.clock += 1000
	key(R, r, { name = "enter" })
	H.block.view(r, H.cx)
	key(R, r, { name = "enter" })
	check("Return takes its recommendation, and one send goes", sends(r) == 1 and not V.popped(r.ui, 101), sends(r))

	-- A sheet of Edit spheres takes its place: its keys are its own.
	local Spheres = require("../../lib/v_spheres_edit")
	local get, press, layer = Spheres.mode.get, Spheres.mode.key, Spheres.layer
	local sync, bar, tour = Spheres.mode.sync, Spheres.bar, Spheres.tour
	Spheres.mode.sync, Spheres.tour = function() end, function() return nil end
	Spheres.bar = function() return Fake.ui.node("col", nil, {}) end
	local Projects = require("../../lib/v_projects")
	local board = Projects.render
	Projects.render = Spheres.bar
	local typed = {}
	r = drawn()
	Spheres.mode.get = function() return { sheet = { kind = "new" } } end
	Spheres.mode.key = function(_, k) table.insert(typed, k.name) return true end
	Spheres.layer = function() return Fake.ui.node("col", nil, { Fake.ui.el("div", { class = "spheres" }, {}) }) end
	H.block.view(r, H.cx)
	for _, name in { "x", "escape", "enter" } do key(R, r, { name = name }) end
	Spheres.mode.get, Spheres.mode.key, Spheres.layer = get, press, layer
	Spheres.mode.sync, Spheres.bar, Spheres.tour, Projects.render = sync, bar, tour, board
	check("a sheet of Edit spheres takes its keys, and Return sends nothing", table.concat(typed, " ") == "x escape enter"
		and sends(r) == 0 and V.popped(r.ui, 101), table.concat(typed, " ") .. " sends=" .. sends(r))

	-- A sheet of the Kit view, its tour, over the card left open in Projects.
	r = drawn()
	R.perform(r, "view-projects", nil)
	R.select(r, 101)
	check("in Projects the sheet asks for the open card", sheet_text(r):find("Keep", 1, true) ~= nil)
	R.perform(r, "view-kit", nil)
	-- The tour needs a sphere; the table under it is not the subject here.
	local Kit, KitView = require("../../lib/kit_state"), require("../../lib/kit_view")
	local kit_body, kit_foot, kit_hints = KitView.body, KitView.footer, KitView.hints
	Kit.get(r.ui).model = { columns = { { index = 1, name = "alpha" } } }
	Kit.get(r.ui).callbacks.read_only = nil
	KitView.body, KitView.footer, KitView.hints = function() return Fake.ui.el("div", { key = "kit" }, {}) end, function() return {} end, function() return Fake.ui.el("div", {}, {}) end
	H.clock += 2000
	check("the Kit sheet takes the sheet's place", sheet_text(r):find("Kit tour · 1 of 3", 1, true) ~= nil, sheet_text(r))
	H.clock += 2000
	key(R, r, { name = "enter" })
	check("Return walks the Kit sheet, and sends nothing", sheet_text(r):find("Kit tour · 2 of 3", 1, true) ~= nil and sends(r) == 0 and V.popped(r.ui, 101),
		sheet_text(r) .. " sends=" .. sends(r))
	KitView.body, KitView.footer, KitView.hints = kit_body, kit_foot, kit_hints

	-- The Focus hides the agent: no sheet, so the keys are the view's.
	r = drawn()
	local personal = pair("idle")
	personal.focus, personal.focus_home = { mode = "Personal", view = { "pim" }, mapped = { "pim" } }, "/test"
	R.adopt(r, personal, os.time())
	check("the Focus hides the sheet with its agent", sheet_text(r) == "")
	char(R, r, "?")
	check("then plain keys act", r.ui.sheet ~= nil and r.ui.sheet.kind == "keys")
	key(R, r, { name = "escape" })
	check("and esc closes what is drawn, not the held send", r.ui.sheet == nil and V.popped(r.ui, 101))
	H.block.view(r, H.cx)
	key(R, r, { name = "enter" })
	check("Return sends nothing for a sheet that is not drawn", sends(r) == 0, sends(r))

	-- A marked request's pop-out takes its place, the reply field in use:
	-- Return there does not send the held message.
	r = drawn()
	R.perform(r, "reply", "101")
	local draft = r.ui.drafts["101"]
	local Asks = require("../../lib/v_asks")
	local popover = Asks.popover
	Asks.popover = function() return Fake.ui.node("col", nil, {}) end
	r.ui.ask_pop = { pane = 101 }
	H.block.view(r, H.cx)
	key(R, r, { name = "enter" })
	Asks.popover = popover
	check("Return in the field sends nothing while the sheet is not drawn", sends(r) == 0 and V.popped(r.ui, 101)
		and draft.buf.text == "Go on with the release.", sends(r))

	-- "Compact context…" opened while the judge is out: the sheet that asks
	-- takes its place, and a press meant for the old one sends nothing.
	r = asked("101:now")
	check("the sheet that asks takes the place of Compact context", sheet_text(r):find("Before your message", 1, true) ~= nil, sheet_text(r))
	key(R, r, { name = "enter" })
	check("Return in its first moment sends nothing", sends(r) == 0 and V.popped(r.ui, 101), sends(r))
	check("and the sheet says why", sheet_text(r):find("Nothing was sent", 1, true) ~= nil, sheet_text(r))
	H.clock += 2000
	key(R, r, { name = "enter" })
	looks(r)
	check("after it, Return takes the recommendation", not V.popped(r.ui, 101), sheet_text(r))

	-- A hold that ends inside a key, with no draw, leaves no dead keys.
	r = drawn()
	R.adopt(r, pair("working"), os.time())
	local render = H.cx.render
	H.cx.render = function() H.block.view(r, H.cx) end
	char(R, r, "x")
	H.cx.render = render
	assert(not V.popped(r.ui, 101), "the hold did not end")
	char(R, r, "?")
	check("after a hold that ended in a key, the next key acts", r.ui.sheet ~= nil and r.ui.sheet.kind == "keys")

	-- The folder move sheet covers the send: a letter cancels nothing.
	r = drawn()
	R.perform(r, "reply", "101")
	local Move = require("../../lib/v_move")
	local owned, sheet = Move.owned_sheet, Move.sheet
	Move.owned_sheet = function() return { generation = 1 } end
	Move.sheet = function() return Fake.ui.node("col", nil, {}) end
	H.block.view(r, H.cx)
	char(R, r, "x")
	Move.owned_sheet, Move.sheet = owned, sheet
	check("a letter under the folder move sheet cancels no held send", V.popped(r.ui, 101), V.popped(r.ui, 101))
	H.values[Cold.SETTINGS_KEY] = nil
end

-- A key held down sends a stream of presses: a card's verb takes the press and
-- at most the first repeat, moves repeat, and your own quick presses all act.
local function held_keys(R)
	local function fresh(lane)
		lane = lane or "needs"
		local r = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.at = os.time()
		for _, a in list.agents do
			a.state, a.lane, a.dialog, a.crew = "idle", lane, nil, nil
			a.cache = { deadline = os.time() + 3000, ttl = 3600, tone = "warm" }
		end
		list.crews = nil
		R.adopt(r, list, os.time())
		r.ui.view, r.ui.lane = "agents", lane
		R.select(r, r.order[lane][1])
		H.clock += 2000
		return r
	end
	-- A key held down: the first repeat after the delay, then a stream.
	local function hold(r, k, n, between)
		H.block.key(r, k, H.cx)
		H.clock += 500
		for _ = 1, n do
			if between ~= nil then between() end
			H.block.key(r, k, H.cx)
			H.clock += 40
		end
	end
	local function closing(r)
		local n = 0
		for _ in require("../../lib/close_undo").view(r) or {} do n += 1 end
		return #r.outbox + n
	end
	local function dismissals(r)
		local n = 0
		for _ in r.leaving_at do n += 1 end
		return n
	end
	local r = fresh()
	hold(r, { name = "x", text = "x" }, 8)
	check("a held x stops after its first repeat", dismissals(r) == 2, dismissals(r))
	r = fresh()
	for _ = 1, 4 do
		H.block.key(r, { name = "x", text = "x" }, H.cx)
		H.clock += 200
	end
	check("four quick presses of x close four agents", dismissals(r) == 4, dismissals(r))
	r = fresh()
	H.block.key(r, { name = "d", ctrl = true }, H.cx)
	H.clock += 100
	H.block.key(r, { name = "d", text = "d" }, H.cx)
	check("a d right after the chord with d acts", dismissals(r) == 1, dismissals(r))
	for _, k in { "d", "s" } do
		r = fresh()
		-- The open card hands on to the next one while the key is down.
		hold(r, { name = k, text = k }, 8, function()
			for _, pane in r.order.needs do
				if r.leaving_at[pane] == nil then R.select(r, pane) return end
			end
		end)
		check("a held " .. k .. " stops after its first repeat", dismissals(r) == 2, dismissals(r))
	end
	r = fresh("idle")
	local at = r.ui.open
	hold(r, { name = "j", text = "j" }, 2)
	check("a held j keeps moving", r.ui.open ~= at and r.ui.open ~= r.order.idle[2], tostring(r.ui.open))

	-- A deck's verdict decides its card on top only.
	local Drawer = require("../../lib/drawer")
	local real, verdicts = Drawer.act, {}
	Drawer.act = function(_, act) table.insert(verdicts, act); return true end
	local Route = require("../../lib/route")
	local key = Route.key
	Route.key = function(_, k) return { act = "deck", value = if k.name == "left" then "no" else "yes" } end
	r = fresh()
	hold(r, { name = "right" }, 8)
	Route.key, Drawer.act = key, real
	check("a held deck key stops after its first repeat", #verdicts == 2 and verdicts[1] == "drawer-yes", #verdicts)
end

-- An omp screen over Simul takes esc; no other key reaches the cards behind it.
local function under_omp_card(R)
	local r = R.init(H.cx, nil)
	local list = list_with(nil)
	for _, a in list.agents do
		if a.pane == 105 then a.state, a.lane = "idle", "idle" end
	end
	R.adopt(r, list, os.time())
	r.ui.view = "agents"
	R.select(r, 105)
	H.clock += 2000
	r.omp_card = "shown"
	for _, c in { "x", "d", "s", "i", "?" } do char(R, r, c) end
	key(R, r, { name = "tab" })
	key(R, r, { name = "1", ctrl = true })
	key(R, r, { name = "paste", text = "x d s" })
	check("no key reaches a card behind an omp screen", untouched(r) and r.ui.editing == nil and r.ui.open == 105 and next(r.leaving_at) == nil, #r.outbox)
	key(R, r, { name = "escape" })
	check("esc closes the omp screen", #r.outbox == 1 and r.outbox[1].act == "omp-card-close" and r.ui.open == 105, #r.outbox)
end

-- A message held for the turn's end, and an edit whose rewind came back, when
-- the agent exits or is parked: the text stays, and the card says why.
local function held_agent_ends(R)
	for state, why in { exited = "the agent has exited", parked = "the agent is parked" } do
		for _, how in { "after_turn", "resend" } do
			local r = R.init(H.cx, nil)
			local list = list_with(nil)
			local agent
			for _, a in list.agents do
				if a.pane == 101 then agent = a end
			end
			agent.state = "working"
			R.adopt(r, copy(list), os.time())
			local draft = Reply.draft(r.ui, agent, os.time())
			Reply.replace(draft, "Run the tests after this.")
			if how == "after_turn" then draft.after_turn = true
			else draft.resend = { prompt = "Run the tests.", turn = "1.000", going = os.time(), ready = true, key = "k", text = draft.buf.text } end
			agent.state = state
			R.adopt(r, copy(list), os.time())
			R.stopped(r)
			check("a held message (" .. how .. ") whose agent is " .. state .. " says why it did not go", draft.after_turn == nil and draft.resend == nil
				and draft.state == "failed" and draft.detail == "Not sent: " .. why and draft.buf.text == "Run the tests after this." and #r.outbox == 0,
				draft.state .. " " .. tostring(draft.detail))
		end
	end
end

-- The reply field under a send, a row and a cold step.
local function field_rules(R)
	local V = require("../../lib/v_cold")
	local function card(shape)
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 105 then
				a.state, a.lane, a.program = "idle", "idle", "omp"
				if shape ~= nil then shape(a) end
			end
		end
		local r = R.init(H.cx, nil)
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		R.perform(r, "reply", "105")
		for c in string.gmatch("fix", ".") do char(R, r, c) end
		return r, r.ui.drafts["105"]
	end
	local function row() return { id = "f", text = "queued words", state = "not_sent", detail = "Not sent: it failed", at = 1 } end

	local r, draft = card()
	draft.flights = { row() }
	draft.state, draft.id, draft.sent_text = "sending", "900.b1.9", "fix"
	R.perform(r, "recall", "105:f")
	check("a row waits for the send on its way", draft.buf.text == "fix" and #draft.flights == 1 and r.ui.notice ~= nil
		and r.ui.notice.text == "Your last reply is still on its way", draft.buf.text)

	r, draft = card()
	draft.state, draft.detail = "unconfirmed", "Delivery not confirmed"
	R.send(r, 105, "continue")
	local sends = 0
	for _, rec in r.outbox do if rec.act == "send" then sends += 1 end end
	check("a quick reply asks nothing about the field's text", sends == 1 and draft.armed == nil and draft.buf.text == "fix", sends)

	for _, quick in { "continue", "fix" } do
		r, draft = card()
		draft.state, draft.detail, draft.beside, draft.sent_text = "unconfirmed", "Delivery not confirmed", true, quick
		R.send(r, 105)
		sends = 0
		for _, rec in r.outbox do if rec.act == "send" then sends += 1 end end
		check("the field's text asks only when it is what may have arrived: " .. quick, sends == (if quick == "fix" then 0 else 1) and (draft.armed ~= nil) == (quick == "fix"), sends)
	end

	r, draft = card()
	draft.flights = { row() }
	draft.resend = { prompt = "Go", turn = "t", before = { buf = { text = "" } } }
	R.send(r, 105)
	check("a failed row does not block the send of an edit", r.ui.notice ~= nil and not string.find(r.ui.notice.text, "Wait for the current send", 1, true),
		r.ui.notice and r.ui.notice.text)

	-- A step runs before the message: what is put in the field ends the hold.
	local function stepping()
		local held, field = card(function(a)
			a.omp_session, a.exact_session, a.session_file = "s105", "s105", "/tmp/s105.jsonl"
			a.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
			a.context_tokens, a.context_window = 369000, 1000000
		end)
		H.block.event(held, { ev = "action", act = "cold-pick", value = "105:summary", id = "x" }, H.cx)
		R.send(held, 105)
		assert(V.held(held.ui, 105), "the send is not held for its step")
		return held, field
	end
	local Pastes = require("../../lib/pastes")
	Pastes.set_dir("/tmp/simul")
	r, draft = stepping()
	R.perform(r, "reply", "105")
	key(R, r, { name = "paste", text = string.rep("the error line\n", 80) })
	check("a long paste ends the hold at once", not V.held(r.ui, 105) and #Pastes.tokens(draft.buf.text) == 1 and string.sub(draft.buf.text, 1, 3) == "fix", draft.buf.text)
	r, draft = stepping()
	local Lib = require("../../lib/quote")
	Lib.take(r, 105, "a quoted line")
	check("a quote ends the hold at once", not V.held(r.ui, 105) and string.find(draft.buf.text, "a quoted line", 1, true) ~= nil, draft.buf.text)
	r, draft = stepping()
	R.perform(r, "reply", "105")
	key(R, r, { name = "paste", text = "" })
	check("a paste that brings no image leaves the hold", V.held(r.ui, 105) and draft.buf.text == "fix", draft.buf.text)

	-- An image that comes while a quick reply is held goes after its words.
	local ran = H.tern.process.run
	local came
	r, draft = card(function(a)
		a.omp_session, a.exact_session, a.session_file = "s105", "s105", "/tmp/s105.jsonl"
		a.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
		a.context_tokens, a.context_window = 369000, 1000000
	end)
	H.block.event(r, { ev = "action", act = "cold-pick", value = "105:summary", id = "x" }, H.cx)
	require("../../lib/reply").replace(draft, "")
	R.perform(r, "reply", "105")
	H.tern.process.run = function(argv, _, done)
		if string.find(argv[2] or "", "clip-image", 1, true) then came = done end
	end
	key(R, r, { name = "paste", text = "" })
	R.send(r, 105, "continue")
	assert(V.held(r.ui, 105), "the quick reply is not held for its step")
	came({ status = 0, stdout = "/tmp/a.png\n", stderr = "" })
	H.tern.process.run = ran
	check("an image for a held quick reply does not join its last word", string.find(draft.buf.text, "continue \u{f03e}#1", 1, true) == 1, draft.buf.text)

	-- An exited agent's message can be copied or dropped, and a pane that goes
	-- says what it takes with it.
	local copied
	local copy = H.cx.copy
	H.cx.copy = function(_, text) copied = text end
	r, draft = card()
	for _, a in r.list.agents do
		if a.pane == 105 then a.state = "exited" end
	end
	draft.flights = { row() }
	draft.flights[1].state = "queued"
	R.perform(r, "copy-row", "105:f")
	check("the row's words are copied", copied == "queued words", copied)
	H.cx.copy = function() error("no clipboard") end
	r.ui.notice = nil
	R.perform(r, "copy-row", "105:f")
	check("a copy that failed is never called copied", r.ui.notice ~= nil and r.ui.notice.text == "Could not copy to the clipboard", r.ui.notice and r.ui.notice.text)
	R.perform(r, "unqueue", "105:f")
	check("an exited agent's queued row can be dropped", draft.flights == nil)
	H.cx.copy = copy

	r, draft = card()
	require("../../lib/reply").replace(draft, "")
	draft.flights = { row() }
	R.look(r)
	local without = list_with(nil)
	for i = #without.agents, 1, -1 do
		if without.agents[i].pane == 105 then table.remove(without.agents, i) end
	end
	R.adopt(r, without, os.time())
	r.absent[105] = os.time() - 400
	-- (The field's own "gone" notice shows first.)
	r.ui.notice = nil
	R.look(r)
	check("a pane that went says which message it took", r.ui.notice ~= nil and r.ui.notice.text == "Not sent, the agent left the list: queued words",
		r.ui.notice and r.ui.notice.text)

	-- Two panes that go together each get their notice, one after the other.
	local other
	for _, a in without.agents do
		other = other or a
	end
	r, draft = card()
	local second = require("../../lib/reply").draft(r.ui, other, os.time())
	require("../../lib/reply").replace(draft, "")
	draft.flights, second.flights = { row() }, { row() }
	second.flights[1].text = "other words"
	R.look(r)
	local none = list_with(nil)
	for i = #none.agents, 1, -1 do
		local pane = none.agents[i].pane
		if pane == 105 or pane == other.pane then table.remove(none.agents, i) end
	end
	R.adopt(r, none, os.time())
	r.absent[105], r.absent[other.pane] = os.time() - 400, os.time() - 400
	r.ui.notice = nil
	R.look(r)
	local first = r.ui.notice and r.ui.notice.text
	R.look(r)
	check("a notice that shows is not replaced by the next pane's", first ~= nil and r.ui.notice.text == first, r.ui.notice.text)
	r.ui.notice.expires = 0
	R.look(r)
	local next_words = r.ui.notice and r.ui.notice.text
	check("and the next pane's follows", next_words ~= nil and next_words ~= first
		and string.find(first .. next_words, "queued words", 1, true) ~= nil and string.find(first .. next_words, "other words", 1, true) ~= nil,
		tostring(first) .. " / " .. tostring(next_words))
end

-- A modal layer that the route knows by no `ui.sheet` (the compaction sheet,
-- a folder move): no key reaches the cards behind it, and no hint shows.
local function hints(r)
	local out = {}
	local function walk(node)
		if type(node) ~= "table" then return end
		if node.p ~= nil and type(node.p.class) == "string" and string.find(node.p.class, "^ar%-hint%f[^%w%-]") then table.insert(out, Fake.text(node)) end
		for _, kid in node.c or {} do walk(kid) end
	end
	walk(H.block.view(r, H.cx).dock)
	return out
end

local function compaction(R)
	local function open(lane)
		local r = R.init(H.cx, nil)
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 101 then
				a.state, a.lane, a.dialog, a.crew, a.program = "idle", "needs", nil, nil, "omp"
				a.omp, a.omp_session, a.exact_session, a.session_file = { version = "19.5.1" }, "s101", "s101", "/tmp/s101.jsonl"
				a.cache = { deadline = os.time() + 3000, ttl = 3600, tone = "warm" }
				a.context, a.context_tokens, a.context_window = 0.4, 200000, 1000000
			end
		end
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		R.select(r, 101)
		H.clock += 2000
		check("the card shows hints", #hints(r) > 0)
		R.perform(r, "compact-open", "101:auto")
		check("the compaction sheet is up", H.block.view(r, H.cx).layer ~= nil)
		return r
	end
	local r = open()
	check("the dock shows no card hints under the sheet", #hints(r) == 0, table.concat(hints(r), " | "))
	for n = 1, 8 do key(R, r, { name = tostring(n), ctrl = true }) end
	for _, c in { "x", "d", "s", "i", "j", "k", "h", "l", "n", "r", "w", "u", "f", "/", ",", "?", "2" } do char(R, r, c) end
	for _, name in { "up", "down", "left", "right", "enter", "tab", "space", "backspace" } do key(R, r, { name = name }) end
	key(R, r, { name = "enter", alt = true })
	key(R, r, { name = "d", ctrl = true })
	key(R, r, { name = "paste", text = "x" })
	check("no key acts behind the compaction sheet", untouched(r) and r.ui.editing == nil and r.ui.open == 101 and r.ui.lane == "needs"
		and r.ui.view == "agents" and r.ui.search_open ~= true and next(r.leaving_at) == nil and H.block.view(r, H.cx).layer ~= nil,
		string.format("outbox=%d open=%s", #r.outbox, tostring(r.ui.open)))
	check("Tern's chords pass", H.block.key(r, { name = "t", meta = true }, H.cx) == false)
	key(R, r, { name = "escape" })
	check("esc closes the sheet", H.block.view(r, H.cx).layer == nil and r.ui.open == 101)
	char(R, r, "j")
	check("and the keys act again", r.ui.editing == nil and #hints(r) > 0)
end

local function folder_move(R)
	local Move = require("../../lib/v_move")
	local r = R.init(H.cx, nil)
	R.adopt(r, list_with(nil), os.time())
	r.ui.view = "agents"
	R.select(r, 105)
	local owned, sheet = Move.owned_sheet, Move.sheet
	Move.owned_sheet = function() return { generation = 1 } end
	Move.sheet = function() return Fake.ui.node("col", nil, {}) end
	local shown = hints(r)
	local passed = H.block.key(r, { name = "t", meta = true }, H.cx) == false
	R.select(r, 102)
	H.block.event(r, { ev = "action", act = require("../../lib/queue_open").DISMISS_ACT, id = "x" }, H.cx)
	local Setup = require("../../lib/project_setup")
	local editor_key, got = Setup.editor_key, {}
	Setup.editor_key = function(_, k) table.insert(got, k.name) return true end
	Move.owned_sheet = function() return { generation = 1 } end
	H.block.key(r, { name = "x", text = "x" }, H.cx)
	H.block.key(r, { name = "enter" }, H.cx)
	-- The new-agent form's picker and Kit updates lie under it too.
	local Picker, Kit = require("../../lib/new_model_pick"), require("../../lib/new_kit_waiting")
	local picker_key, kit_key, cancel, cancelled = Picker.key, Kit.key, Move.run.cancel, 0
	local function under(_, k) table.insert(got, k.name) return true end
	Picker.key, Kit.key = under, under
	Move.run.cancel = function(generation) cancelled = generation end
	for _, name in { "enter", "tab", "escape" } do H.block.key(r, { name = name }, H.cx) end
	Picker.key, Kit.key, Move.run.cancel = picker_key, kit_key, cancel
	check("esc closes the folder move sheet, over any other layer", cancelled == 1, cancelled)
	Setup.editor_key = editor_key
	Move.owned_sheet, Move.sheet = owned, sheet
	check("no key reaches a layer behind the folder move sheet", #got == 0, table.concat(got, " "))
	check("the dock shows no hints over the folder move sheet", #shown == 0, table.concat(shown, " | "))
	check("Tern's chords pass under the folder move sheet", passed)
	check("the global dismiss chord does not act behind it", next(r.leaving_at) == nil, #r.outbox)
end

-- The card's own Hide folds the question: the keys answer nothing that is
-- hidden, and show it first. The Keys sheet marks the dialog's keys.
local function deletes()
	local root, items = "ask1", {}
	for i, o in { "Delete", "Keep" } do
		items[i] = { id = root .. "/opts/option:" .. (i - 1), k = "item", p = { role = "omp.ask.option", label = o }, c = {} }
	end
	local tree = { id = root, k = "col", p = { role = "omp.editor.ask" }, c = { { id = root .. "/opts", k = "list", p = { role = "omp.ask.options" }, c = items } } }
	return { question = "Delete the branch?", options = { "Delete", "Keep" }, tree = tree, live = { step = "question", multi = false, picked = {}, other = false } }
end

local function folded(R)
	local function asking()
		local asked = deletes()
		local r = R.init(H.cx, nil)
		R.adopt(r, list_with(asked), os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		H.clock += 2000
		H.block.view(r, H.cx)
		return r
	end
	local Drawer = require("../../lib/v_drawer")
	local function hide(r)
		H.block.event(r, { ev = "action", act = "drawer-hide", value = "105", id = "x" }, H.cx)
		H.clock += 2000
		assert(Drawer.folded_by_hide(r.ui, 105), "Hide did not fold the question")
	end
	for what, k in { tab = { name = "tab" }, space = { name = "space", text = " " }, enter = { name = "enter" }, ["option-enter"] = { name = "enter", alt = true } } do
		for _, keys in { false, true } do
			local r = asking()
			if keys then key(R, r, { name = "tab" }) end
			hide(r)
			check("Hide takes the dialog keys back", r.ui.ask_keys == nil)
			key(R, r, { name = "1", ctrl = true })
			check("a folded question takes no number", #answers(r) == 0)
			key(R, r, k)
			check(what .. " shows a folded question and answers nothing", #answers(r) == 0 and not Drawer.folded_by_hide(r.ui, 105), #answers(r))
		end
	end

	local r = asking()
	hide(r)
	local hint = table.concat(hints(r), " | ")
	check("the hint for Return on a folded question says what it does", hint:find("Show the question", 1, true) ~= nil and hint:find("Jump to the agent", 1, true) == nil, hint)

	-- A crew member's card draws with its own copy of the roster's state.
	local list = list_with(nil)
	for _, a in list.agents do
		if a.pane == 101 then a.state, a.lane, a.dialog, a.crew, a.hidden_in_crew = "waiting_input", "needs", deletes(), 106, true end
		if a.pane == 106 then a.lane, a.crew = "needs", 106 end
	end
	list.crews = { { root = 106, members = { 106, 101 }, needs = { 101 }, lane = "needs", edges = {} } }
	r = R.init(H.cx, nil)
	R.adopt(r, list, os.time())
	r.ui.view = "agents"
	R.select(r, 106)
	H.clock += 2000
	local function bar()
		return Fake.find(H.block.view(r, H.cx).main, function(node) return node.p.role == "omp.editor.ask.hidden" end) ~= nil
	end
	check("the crew card shows its member's question", not bar())
	H.block.event(r, { ev = "action", act = "drawer-hide", value = "101", id = "x" }, H.cx)
	check("Hide folds the question on a crew member's card", bar())

	r = asking()
	key(R, r, { name = "tab" })
	char(R, r, "?")
	assert(r.ui.sheet ~= nil and r.ui.sheet.kind == "keys", "no Keys sheet")
	local marked = {}
	for _, row in require("../../lib/v_dock").valid(R.ctx(r)) do
		if row.act ~= nil then marked[row.act] = true end
	end
	check("the Keys sheet marks the dialog's keys, which work after it closes", marked["dialog-send"] == true and marked["sheet-close"] ~= true and marked.dismiss ~= true)
end

-- A quick action whose command may have arrived waits in a row above your own
-- text: the same action again asks first, another one goes.
local function unsure_row(R)
	local r = R.init(H.cx, nil)
	local list = list_with(nil)
	for _, a in list.agents do
		if a.pane == 105 then a.state, a.lane, a.dialog, a.program = "idle", "idle", nil, "omp" end
	end
	R.adopt(r, list, os.time())
	r.settings.actions = { { label = "Review", prompt = "/skill:review", when = { "turn" } } }
	r.ui.view = "agents"
	R.select(r, 105)
	R.perform(r, "reply", "105")
	for c in string.gmatch("mine", ".") do char(R, r, c) end
	local draft = r.ui.drafts["105"]
	draft.flights = { { id = "900.b.1", text = "/skill:review", state = "unconfirmed", detail = "Delivery not confirmed", at = os.time() } }
	local function sent()
		local out = {}
		for _, record in r.outbox do
			if record.act == "send" then table.insert(out, record.payload.text) end
		end
		return table.concat(out, "|")
	end
	R.perform(r, "leave-editor")
	local agent = require("../../lib/model").by_pane(list.agents, 105)
	local tap = require("../../lib/v_quick").tap(agent, 1, r.settings.actions[1])
	R.perform(r, "quick", tap)
	check("a quick action that may have arrived asks once more", sent() == "" and draft.armed ~= nil and draft.buf.text == "mine", sent())
	R.perform(r, "quick", tap)
	check("a second tap from before the warning does not confirm it", sent() == "" and draft.armed ~= nil, sent())
	H.clock += 400
	R.perform(r, "quick", tap .. "@" .. draft.armed.id)
	check("and goes at the second press", sent() == "/skill:review" and draft.buf.text == "mine", sent())
	-- The same words typed again ask too; other words go at once.
	for _, words in { "/skill:review ", "/skill:review more" } do
		r.outbox, draft.armed, draft.id, draft.sent_text, draft.state, draft.beside = {}, nil, nil, nil, "draft", nil
		Reply.replace(draft, words)
		R.send(r, 105)
		check("typed again: '" .. words .. "'", (sent() == "") == (words == "/skill:review "), sent())
	end
end

-- Return while the last send is on its way: the text stays, and you hear why.
local function still_sending(R)
	local r = R.init(H.cx, nil)
	R.adopt(r, list_with(nil), os.time())
	r.ui.view = "agents"
	R.select(r, 105)
	R.perform(r, "reply", "105")
	local draft = r.ui.drafts["105"]
	draft.id, draft.sent_text, draft.state, draft.detail = "900.b.1", "/new", "confirming", nil
	for c in string.gmatch("next", ".") do char(R, r, c) end
	r.ui.notice = nil
	key(R, r, { name = "enter" })
	check("Return while a send is on its way sends nothing and says why", #r.outbox == 0 and draft.buf.text == "next"
		and r.ui.notice ~= nil and r.ui.notice.text == "The last send is still on its way" and r.ui.choosing == nil, r.ui.notice and r.ui.notice.text)
end

-- A crew card shows one member after the other. A tap on the field of the
-- question you saw never lands in the next member's question.
local function crew_question(R)
	local revision = 0
	local function crew_list(asked)
		local list = copy(sample.list)
		list.at = os.time()
		revision += 1
		list.rev = (sample.list.rev or 0) + revision
		local needs = {}
		for _, a in list.agents do
			if a.pane == 101 or a.pane == 103 then
				a.state, a.dialog, a.reason, a.crew, a.program, a.lane = "working", nil, nil, 101, "omp", "working"
				if asked[a.pane] ~= nil then
					a.state, a.lane, a.dialog = "waiting_input", "needs", dialog(asked[a.pane], { "Yes", "No" })
					table.insert(needs, a.pane)
				end
			end
		end
		list.crews = { { root = 101, members = { 101, 103 }, edges = {}, lane = "needs", needs = needs } }
		return list
	end
	local function field(r)
		local found = nil
		local function walk(node, path)
			if type(node) ~= "table" or node.p == nil then return end
			local at = if node.p.key ~= nil then path .. "." .. node.p.key else path
			if node.p.key == "editor" and string.find(at, "%.ask[%-%d]*%.other") ~= nil then found = at end
			for _, child in node.c or {} do walk(child, at) end
		end
		walk(H.block.view(r, H.cx).main, "")
		return found
	end
	local function card(asked)
		local r = R.init(H.cx, nil)
		R.adopt(r, crew_list(asked), os.time())
		r.ui.view, r.ui.open = "agents", 101
		return r, assert(field(r), "no field on the crew card")
	end
	for _, order in { { 103, 101 }, { 101, 103 } } do
		local first, second = order[1], order[2]
		local r, id = card({ [first] = "Ship it?" })
		R.adopt(r, crew_list({ [second] = "Delete the branch?" }), os.time())
		local now = field(r)
		check("the next member's question has a field of its own", now ~= nil and now ~= id, now)
		R.focus(r, id)
		check("a tap on the question that is gone opens nothing", r.ui.editing == nil and #r.outbox == 0, tostring(r.ui.editing))
		check("and says so", r.ui.notice ~= nil and r.ui.notice.text == "The question is gone", r.ui.notice and r.ui.notice.text)
		R.focus(r, now)
		check("a tap on the question you see opens it", r.ui.editing == second, tostring(r.ui.editing))
		-- Both ask: the tap is for the one that was drawn.
		r, id = card({ [first] = "Ship it?" })
		R.adopt(r, crew_list({ [first] = "Ship it?", [second] = "Delete the branch?" }), os.time())
		R.focus(r, id)
		check("a tap on the question drawn before opens that one", r.ui.editing == first, tostring(r.ui.editing))
	end
end

-- Choosing another member while a field is open ends the editor, so Tern's
-- focus is free and the next tap is heard.
local function crew_switch(R)
	local list = copy(sample.list)
	list.at = os.time()
	for _, a in list.agents do
		if a.pane == 101 or a.pane == 103 then
			a.state, a.lane, a.dialog, a.reason, a.crew, a.program = "idle", "needs", nil, nil, 101, "omp"
		end
	end
	list.crews = { { root = 101, members = { 101, 103 }, edges = {}, lane = "needs", needs = { 101, 103 } } }
	for _, how in { "select", "crew-pick" } do
		local r = R.init(H.cx, nil)
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		R.select(r, 101)
		R.perform(r, "reply", "101")
		R.flush(r)
		r.frame.focus = nil
		if how == "select" then R.select(r, 103) else R.perform(r, "crew-pick", "101:103") end
		check("another member chosen by " .. how .. " ends the editor and frees the focus", r.ui.editing == nil and r.frame.focus == "main.app",
			tostring(r.ui.editing) .. " " .. tostring(r.frame.focus))
	end
end

-- Sends from a working agent's card: a refusal beside a waiting text, a held
-- command edited into a refused one, and another program than omp.
local function working_sends(R)
	local V = require("../../lib/composer_mark")
	local Quick = require("../../lib/quick")
	local Fake = require("./fake_ui")
	local function card(program)
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 105 then
				a.state, a.lane, a.program, a.omp_session, a.exact_session, a.dialog = "working", "working", program, nil, nil, nil
			end
		end
		local r = R.init(H.cx, nil)
		R.adopt(r, list, os.time())
		r.ui.view, r.ui.lane, r.ui.open = "agents", "working", 105
		R.select(r, 105)
		R.perform(r, "reply", "105")
		local agent
		for _, a in r.list.agents do
			if a.pane == 105 then agent = a end
		end
		return r, agent, list
	end
	local function type_(r, text)
		for c in string.gmatch(text, ".") do char(R, r, c) end
	end
	local function sends(r)
		local out = {}
		for _, rec in r.outbox do
			if rec.act == "send" then table.insert(out, rec) end
		end
		return out
	end

	local r, agent, list = card("omp")
	type_(r, "/compact")
	R.send(r, 105)
	local draft = r.ui.drafts["105"]
	check("a command waits for the turn's end", draft.after_turn == true and #sends(r) == 0)
	R.send(r, 105, "/btw how far?")
	local record = sends(r)[1]
	r.ui.notice = nil
	R.absorb(r, record.id, { status = "refused", detail = "omp did not start the side question", gen = record.gen, at = os.time(), dispatch = { draft = record.id } })
	check("a send refused beside the waiting command says why", r.ui.notice ~= nil and string.find(r.ui.notice.text, "did not start the side question", 1, true) ~= nil,
		r.ui.notice and r.ui.notice.text)

	-- A row above the field keeps its own reason: no notice repeats it.
	r, agent, list = card("omp")
	type_(r, "use the other file")
	R.send(r, 105, nil, "steer")
	record = sends(r)[1]
	R.absorb(r, record.id, { status = "queued", gen = record.gen, at = os.time(), dispatch = { draft = record.id } })
	R.perform(r, "reply", "105")
	type_(r, "/compact")
	R.send(r, 105)
	draft = r.ui.drafts["105"]
	assert(draft.after_turn == true and draft.flights ~= nil, "no row beside the command")
	r.ui.notice = nil
	R.absorb(r, record.id, { status = "not_sent", detail = "omp put it back", gen = record.gen, at = os.time() + 1, dispatch = { draft = record.id } })
	check("a failed row speaks alone", r.ui.notice == nil and draft.flights[1].state == "not_sent", r.ui.notice and r.ui.notice.text)

	r, agent, list = card("omp")
	type_(r, "/compact")
	R.send(r, 105)
	draft = r.ui.drafts["105"]
	require("../../lib/reply").replace(draft, "/model opus")
	for _, a in list.agents do
		if a.pane == 105 then a.state, a.lane = "idle", "idle" end
	end
	list.at += 1
	R.adopt(r, list, os.time())
	R.stopped(r)
	H.clock += 60000
	R.stopped(r)
	check("a waiting command edited into a refused one ends its wait with why", draft.after_turn == nil and draft.state == "failed"
		and string.find(draft.detail or "", "/model", 1, true) ~= nil and draft.buf.text == "/model opus", tostring(draft.after_turn) .. " " .. draft.state .. " " .. tostring(draft.detail))

	r, agent = card("claude")
	check("another program's working card has no quick actions", #Quick.items(r.settings.actions, agent) == 0)
	for _, text in { "look at the logs", "/compact" } do
		r, agent = card("claude")
		type_(r, text)
		R.send(r, 105)
		local tree = R.render(r, R.ctx(r))
		local modes = Fake.by_key(tree, "modes")
		check("another program's send offers only interrupt and send: " .. text, #sends(r) == 0 and modes ~= nil and #modes.c == 1
			and modes.c[1].p.key == "interrupt", modes and #modes.c)
		local Route = require("../../lib/route")
		local state = Route.state(R.ctx(r))
		check("nor does the dock list the other two: " .. text, Route.holds(state, "choosing") and not Route.holds(state, "choosing-omp"))
		r.ui.notice = nil
		R.perform(r, "send-mode", nil, 1)
		check("and the steer key says why it does nothing: " .. text, #sends(r) == 0 and r.ui.notice ~= nil
			and string.find(r.ui.notice.text, "interrupt and send", 1, true) ~= nil, r.ui.notice and r.ui.notice.text)
	end
end

-- The image inbox: the take runs a script, and you go on meanwhile.
local function inbox_takes(R)
	local Offer = require("../../lib/inbox_offer")
	local getenv, run = H.tern.getenv, H.tern.process.run
	local held = {}
	H.tern.getenv = function(k) return if k == "HOME" then "/test" elseif k == "SIMUL_INBOX_DIR" then "/test/inbox" else nil end
	H.tern.process.run = function(argv, _, cb)
		if argv[3] == "scan" then cb({ status = 0, stdout = "1700000000\tshot.png\n", stderr = "" }, H.cx)
		elseif argv[3] == "take" then table.insert(held, cb)
		elseif cb then cb({ status = 0, stdout = "", stderr = "" }, H.cx) end
	end
	H.files["/test/inbox/shot.png"] = "png"
	local function tapped()
		Offer.reset()
		held = {}
		H.clock += 100000
		local r = R.init(H.cx, nil)
		local list = list_with(nil)
		for _, a in list.agents do
			if a.pane == 105 then a.state, a.lane, a.program, a.dialog = "idle", "idle", "omp", nil end
		end
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		R.select(r, 105)
		R.perform(r, "reply", "105")
		for c in string.gmatch("look", ".") do char(R, r, c) end
		Offer.poll(r.ui, H.clock)
		H.block.event(r, { ev = "action", act = "inbox-add", value = "r105|1", id = "x" }, H.cx)
		assert(#held == 1, "no take runs")
		return r, r.ui.drafts["105"]
	end
	local function came(status, stderr)
		held[1]({ status = status, stdout = if status == 0 then "/tmp/simul/0101-000000-abc.png\tshot.png\n" else "", stderr = stderr or "" })
	end

	local function sends(r)
		local out = {}
		for _, rec in r.outbox do
			if rec.act == "send" then table.insert(out, rec) end
		end
		return out
	end
	local r, draft = tapped()
	R.send(r, 105)
	check("a send during a take waits for the image", #sends(r) == 0 and r.ui.notice ~= nil and r.ui.notice.text == Images.PASTING,
		r.ui.notice and r.ui.notice.text)
	came(0)
	r.ui.notice = nil
	R.send(r, 105)
	check("and goes with it once it came", #sends(r) == 1 and string.find(sends(r)[1].payload.text, "0101-000000-abc.png", 1, true) ~= nil,
		sends(r)[1] and sends(r)[1].payload.text)

	r, draft = tapped()
	R.perform(r, "reply", "103")
	for c in string.gmatch("ab", ".") do char(R, r, c) end
	came(0)
	char(R, r, "c")
	check("a late take leaves the field you type in", r.ui.editing == 103 and r.ui.drafts["103"].buf.text == "abc", tostring(r.ui.editing))
	check("its image is in the card you tapped, and a notice says so", string.find(draft.buf.text, "look ", 1, true) == 1 and #draft.buf.images == 1
		and r.ui.notice ~= nil and string.find(r.ui.notice.text, "inbox image went to", 1, true) ~= nil, r.ui.notice and r.ui.notice.text)

	for name, go in {
		["a project page"] = function() R.perform(r, "view-projects"); R.perform(r, "page-open", "ledger-app") end,
		Kit = function() R.perform(r, "view-kit") end,
		["an open find"] = function() R.perform(r, "search") end,
	} do
		r, draft = tapped()
		go()
		r.ui.notice = nil
		came(0)
		check("a late take opens no field under " .. name, r.ui.editing == nil and #draft.buf.images == 1
			and r.ui.notice ~= nil and string.find(r.ui.notice.text, "inbox image went to", 1, true) ~= nil, tostring(r.ui.editing))
	end

	r, draft = tapped()
	came(1, "/test/inbox is not a folder of this user (or is a link)\n")
	check("a failed take says why", r.ui.notice ~= nil and string.find(r.ui.notice.text, "is not a folder of this user", 1, true) ~= nil,
		r.ui.notice and r.ui.notice.text)
	r.ui.notice = nil
	R.send(r, 105)
	check("and leaves no send waiting", #sends(r) == 1)

	H.tern.getenv, H.tern.process.run = getenv, run
	Offer.reset()
end

-- Like the worker, draw after each action, before any timers run.
local function lane_placement(R)
	local C = require("../../lib/contracts")
	local Carousel = require("../../lib/carousel")
	local timers, frames, clock = H.timers, H.frames, H.clock
	H.timers, H.frames = {}, {}
	local r = R.init(H.cx, nil)
	local list = list_with(nil)
	R.adopt(r, list, os.time())
	local function draw() H.block.view(r, H.cx) end
	local function action(act, pane)
		H.block.event(r, { ev = "action", act = act, value = if pane then tostring(pane) else nil }, H.cx)
		draw()
	end
	local function placements(all)
		local paths = {}
		for _, ops in H.frames do
			for _, op in ops do
				if op[1] == "reveal" and (all or op[3] == "start") then table.insert(paths, op[2]) end
			end
		end
		return table.concat(paths, ",")
	end
	local function run(ms)
		local due = H.timers
		H.timers = {}
		for _, timer in due do
			if timer.ms == ms then timer.fn() else table.insert(H.timers, timer) end
		end
	end
	draw()
	run(30)
	table.clear(H.frames)
	local a, b = C.path_card("needs", 101), C.path_card("needs", 104)
	action("head", 101)
	check("a step places the open card in its own draw", placements() == a, placements())
	run(Carousel.MS + 20)
	run(30)
	check("a short roll sends no second placement", placements() == a, placements())

	action("close-card")
	table.clear(H.frames)
	action("row-open", 101)
	-- Timer-driven picks do not advance the input revision.
	H.clock += 100
	R.select(r, 104, "start")
	draw()
	H.clock += 100
	R.select(r, 101, "start")
	draw()
	run(Carousel.MS + 20)
	run(30)
	check("returning to A cannot revive its first correction", placements() == a .. "," .. b .. "," .. a, placements())

	table.clear(H.frames)
	R.select(r, 101, "start")
	draw()
	R.select(r, 101, "start")
	draw()
	run(Carousel.MS + 20)
	run(30)
	check("two picks without a roll share only the newest correction", placements() == a .. "," .. a .. "," .. a, placements())

	action("view-projects")
	table.clear(H.frames)
	action("row-open", 104)
	run(30)
	run(30)
	check("a recent card from Projects skips the old card", placements() == b, placements())
	table.clear(H.frames)
	local swapped = copy(list)
	swapped.agents[1].queue, swapped.agents[2].queue = 2, 1
	R.adopt(r, swapped, os.time())
	draw()
	run(30)
	check("swapping the headers above does not pull the lane back", placements() == "", placements())
	local inserted = copy(swapped)
	inserted.agents[4].queue = 0
	R.adopt(r, inserted, os.time())
	draw()
	run(30)
	run(30)
	check("inserting a header above places the open card once", placements() == b, placements())

	table.clear(H.frames)
	H.block.resize(r, H.cx.cols, H.cx.rows, H.cx)
	action("close-card")
	run(30)
	run(Carousel.MS + 20)
	run(30)
	check("closing the card drops its queued resize and correction", placements() == "", placements())

	R.select(r, 101, "start")
	action("head", 999)
	check("a stale header tap keeps the pending placement", r.ui.open == 101 and placements() == a, placements())

	local Search = require("../../lib/search")
	require("../../lib/textedit").set(Search.buffer(r.ui), "migration")
	R.refilter(r)
	assert(not r.ui.search_open and r.filtered and not table.find(r.order.needs, 104))
	table.clear(H.frames)
	action("row-open", 104)
	run(30)
	run(30)
	check("a recent card behind a kept filter gets the last reveal", r.ui.open == 104 and placements(true) == b, placements(true))
	H.timers, H.frames, H.clock = timers, frames, clock
end

function Cases.run(R)
	compaction(R)
	folded(R)
	folder_move(R)
	held_agent_ends(R)
	closes(R)
	replaced(R)
	cuts(R)
	own_close(R)
	not_replaced(R)
	drawer(R)
	form_submit(R)
	big_and_lost()
	away(R)
	held_keys(R)
	under_omp_card(R)
	cold_held(R)
	one_list(R)
	asked_again(R)
	field_rules(R)
	unsure_row(R)
	still_sending(R)
	crew_question(R)
	crew_switch(R)
	close_unsent(R)
	two_closes(R)
	working_sends(R)
	inbox_takes(R)
	lane_placement(R)
end

return Cases
