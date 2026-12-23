--!nonstrict
-- The text of "Interrupt and send" and a command held for the turn's end go by
-- themselves (roster.luau `send_stopped`), so a quote stays out of them.
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Quote = require("../../lib/quote")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok quote: " .. name)
end

function Cases.run(R)
	local function held(text, mode)
		local roster = R.init(H.cx, nil)
		roster.ui.view, roster.ui.lane = "agents", "needs"
		local list = table.clone(sample.list)
		list.at = os.time()
		R.adopt(roster, list, os.time())
		R.perform(roster, "head", "105", nil, nil)
		local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 105), os.time())
		TextEdit.set(draft.buf, text)
		if text ~= "" then R.send(roster, 105, nil, mode, nil, nil, nil, "field") end
		return roster, draft
	end

	local roster, draft = held("", nil)
	Quote.take(roster, 105, "> picked\n\n")
	check("a free field takes it", draft.buf.text == "> picked\n\n", draft.buf.text)

	roster, draft = held("Stop and check the logs", "interrupt")
	check("the text waits for the stop", draft.stopping == true)
	Quote.take(roster, 105, "> picked\n\n")
	check("a text that waits for the stop stays as it is", draft.buf.text == "Stop and check the logs", draft.buf.text)

	roster, draft = held("/compact", nil)
	check("the command waits for the turn's end", draft.after_turn == true)
	Quote.take(roster, 105, "> picked\n\n")
	check("a command that waits for the turn's end stays as it is", draft.buf.text == "/compact", draft.buf.text)
end

return Cases
