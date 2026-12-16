--!nonstrict
-- The card's field for an omp console that takes input (lib/ask.luau's
-- header): its text goes only to the console it was typed for. A reply left
-- in the field, or text whose console closed, does not go anywhere; a
-- pasted path stays a path.
local H = require("./focus_runtime")
local TextEdit = require("../../lib/textedit")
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
			agent.state, agent.lane = "waiting_input", "needs"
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

	-- Typed for the console: one answer for that console.
	TextEdit.set(draft.buf, "")
	type_text(roster, "overwrite")
	R.send(roster, pane, nil, nil)
	local record = roster.outbox[#roster.outbox]
	check("text typed for the console is its answer, named by its id",
		#roster.outbox == before + 1 and record.act == "answer" and record.payload.step == "console" and record.payload.input == "console-3"
			and record.payload.question == QUESTION and record.payload.text == "overwrite",
		if record then record.act .. " " .. tostring(record.payload.input) else "none")

	-- Typed for the console, which then closed: nothing goes, the text stays.
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time() })
	roster.ui.open, roster.ui.editing = pane, pane
	TextEdit.set(draft.buf, "")
	type_text(roster, "yes")
	R.adopt(roster, list_with(nil), os.time())
	before = #roster.outbox
	R.send(roster, pane, nil, nil)
	check("text typed for a console that closed does not go as a reply", #roster.outbox == before and draft.buf.text == "yes", tostring(#roster.outbox - before))

	-- Another console took its place: still nothing.
	R.adopt(roster, list_with("console-4"), os.time())
	R.send(roster, pane, nil, nil)
	check("text typed for one console does not go to the next", #roster.outbox == before and draft.buf.text == "yes")

	-- A pasted path stays a path in a console's field.
	roster.ui.open, roster.ui.editing = pane, pane
	TextEdit.set(draft.buf, "")
	H.block.key(roster, { name = "paste", text = "/tmp/shot.png" }, H.cx)
	check("a pasted path stays text in a console's field", draft.buf.text == "/tmp/shot.png", draft.buf.text)
end

return Cases
