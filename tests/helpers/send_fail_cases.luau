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

	-- The next card is a crew: changing tabs is a new selection even
	-- though the card itself has not moved.
	local C = require("../../lib/contracts")
	for _, how in { "key", "tap" } do
		local scene = copy(sample.list)
		local lead, worker = Model.by_pane(scene.agents, 104), Model.by_pane(scene.agents, 103)
		lead.crew, worker.crew, worker.hidden_in_crew = 104, 104, true
		scene.crews = { { root = 104, members = { 104, 103 }, needs = { 104, 103 }, lane = "needs", edges = {} } }
		scene.at = os.time()
		local r = R.init(H.cx, nil)
		R.adopt(r, scene, os.time())
		R.select(r, 101)
		R.send(r, 101, "Continue")
		local id = r.ui.drafts["101"].id
		assert(C.open_pane(r.ui) == 104, "the reply did not hand on to the lead")
		if how == "key" then
			H.block.key(r, { name = "'", text = "'" }, H.cx)
		else
			H.block.event(r, { ev = "action", act = "crew-pick", value = "104:103" }, H.cx)
		end
		R.absorb(r, id, { status = "not_sent", detail = "the agent is gone" })
		check("a failed send respects the crew tab chosen by " .. how, C.open_pane(r.ui) == 103 and r.ui.cursor.needs == 104
			and r.ui.drafts["101"].detail ~= nil)
	end

	-- A delayed tap on the previous card's reply must leave the new field alone.
	local Fake = require("./fake_ui")
	for _, kind in { "choice", "sign_in", "field" } do
		local r, scene = R.init(H.cx, nil), copy(sample.list)
		local agent = Model.by_pane(scene.agents, 101)
		agent.reason.requests = if kind == "choice" then { { kind = "decide", quote = "Which path?", answer = "choice", options = { "Left", "Right" } } }
			elseif kind == "sign_in" then { { kind = "sign_in", quote = "Please sign in." } } else nil
		scene.at = os.time()
		R.adopt(r, scene, os.time())
		R.select(r, 101)
		TextEdit.set(Reply.draft(r.ui, agent, os.time()).buf, "Keep this text")
		local card = assert(Fake.by_key(H.block.view(r, H.cx).main, "a101"))
		local prefix = if kind == "choice" then "quick-opt=101:1:" elseif kind == "sign_in" then "quick-done=101:" else "send=101"
		local button = assert(Fake.find(card, function(node) return string.sub(Fake.act(node) or "", 1, #prefix) == prefix end))
		local click = assert(Fake.act(button))
		R.perform(r, "reply", "104")
		H.block.event(r, { ev = "action", act = click }, H.cx)
		for _, out in r.outbox do assert(out.act ~= "send", "a late " .. kind .. " tap sent to the previous card") end
		check("a late " .. kind .. " tap keeps the current editor", r.ui.editing == 104 and C.open_pane(r.ui) == 104
			and r.ui.drafts["101"].buf.text == "Keep this text")
		R.select(r, 101)
		H.block.event(r, { ev = "action", act = click }, H.cx)
		local sent = r.ui.drafts["101"]
		local expected = if kind == "choice" then "Left" elseif kind == "sign_in" then "Done, I signed in." else "Keep this text"
		check("the visible " .. kind .. " button still sends to its card", sent.state == "sending" and sent.sent_text == expected, sent.sent_text)
	end
end

return Cases
