--!nonstrict
-- What a key, a tap or a cut reaches when the screen changed under it, through
-- the real roster: a field that closes while you type (lib/text_leave.luau), a
-- question that takes another's place (lib/model.luau `call_refusal`), and the
-- clipboard after a cut of a paste or image token.
local H = require("./focus_runtime")
local Images = require("../../lib/images")
local Pastes = require("../../lib/pastes")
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

function Cases.run(R)
	closes(R)
	replaced(R)
	cuts(R)
end

return Cases
