--!nonstrict
-- A reply that did not go (user, 2026-11-26: "when such errors sending
-- occur, i don't know about it because i end on a different card"): a send
-- to a needs-you card hands the open card on, and a refusal opens the failed
-- card again while you are still where the send put you; once you picked
-- another card, the dock names the agent and the reason instead.
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok send fail: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local roster = R.init(H.cx, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(roster, list, os.time())
	local ui = roster.ui
	local pane = 101
	ui.view, ui.lane, ui.open = "agents", "needs", pane

	local function send(text)
		local draft = Reply.draft(ui, Model.by_pane(roster.list.agents, pane), os.time())
		TextEdit.set(draft.buf, text)
		R.send(roster, pane, nil, nil)
		return draft, roster.outbox[#roster.outbox]
	end
	local function refuse(record, detail)
		R.absorb(roster, record.id, { status = "not_sent", detail = detail, gen = "window", at = os.time() })
	end

	local draft, record = send("please check it")
	local next_card = ui.open
	check("the send hands the open card on", record ~= nil and record.act == "send" and next_card ~= nil and next_card ~= pane, tostring(next_card))
	refuse(record, "the agent is gone")
	check("a refusal opens the failed card again", ui.open == pane, tostring(ui.open))
	check("the card says why and keeps the text", draft.detail == "Not sent: the agent is gone" and draft.buf.text == "please check it", tostring(draft.detail))

	draft, record = send("look again")
	local handed = ui.open
	local other: number? = nil
	for _, agent in roster.list.agents do
		if agent.lane == "needs" and agent.pane ~= pane and agent.pane ~= handed then
			other = agent.pane
		end
	end
	R.select(roster, other)
	R.select(roster, handed)
	ui.notice = nil
	refuse(record, "its state changed")
	check("after another card was picked, the open card stays", ui.open == handed, tostring(ui.open))
	local title = Model.by_pane(roster.list.agents, pane).title
	local said = if ui.notice ~= nil then ui.notice.text else ""
	check("the dock names the agent and the reason", string.find(said, "its state changed", 1, true) ~= nil and string.find(said, title, 1, true) ~= nil, said)
end

return Cases
