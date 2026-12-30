--!nonstrict
-- omp's approval of a tool call through the real roster: which taps and keys
-- make a record, and which call it names.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Model = require("../../lib/model")
local WModel = require("../../lib/wmodel")
local Ask = require("../../lib/ask")
local json = require("./json")
local approvals = require("../samples/approvals")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok approval: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function call_of(name: string): Ask.Read
	return Ask.read_dock(json.decode(approvals[name])) :: Ask.Read
end

function Cases.run(R)
	local first, second, write = call_of("bash"), call_of("script"), call_of("write")
	local function list_with(read: Ask.Read)
		local list = copy(sample.list)
		list.at = os.time()
		for _, agent in list.agents do
			if agent.pane == 101 then
				agent.state, agent.lane, agent.dialog = "waiting_input", "needs", Ask.dialog(read)
			end
		end
		return list
	end
	local function start(read: Ask.Read, open: boolean)
		local roster = R.init(H.cx, nil)
		roster.ui.view, roster.ui.lane, roster.ui.cursor.needs = "agents", "needs", 101
		roster.ui.open = if open then 101 else nil
		R.adopt(roster, list_with(read), os.time())
		roster.ui.open = if open then 101 else nil
		H.clock += 1000
		return roster
	end
	local function tap(roster, value)
		H.block.event(roster, { ev = "action", act = "answer", value = value, id = "x" }, H.cx)
	end
	local function key(roster, n)
		R.perform(roster, "answer", nil, n)
	end
	local function answers(roster): { any }
		local out = {}
		for _, record in roster.outbox or {} do
			if record.act == "answer" then table.insert(out, record) end
		end
		return out
	end

	do
		local r = start(first, true)
		r.settings.all_windows = true
		r.list.window = "2"
		Model.by_pane(r.list.agents, 101).window = "main"
		local cx, opened = table.clone(H.cx), {}
		function cx:open(url, opts)
			local pane, remote = C.parse_act(url)
			-- The next card can also wake the roster to read its text.
			local record = r.outbox[#r.outbox]
			if pane == r.pane and record and record.act == "answer" then
				table.insert(opened, { key = opts and opts.window, remote = remote })
			end
		end
		H.block.event(r, { ev = "action", act = "answer", value = "101:1:" .. first.key, id = "x", window = "3" }, cx)
		check("a tap wakes the roster and the agent's owner, not the input window", #opened == 2
			and opened[1].key == "2" and not opened[1].remote and opened[2].key == "" and opened[2].remote)
	end

	local roster = start(first, true)
	tap(roster, "101:1:" .. first.key)
	local sent = answers(roster)
	check("a tap names the call it was drawn for", #sent == 1 and sent[1].payload.key == first.key and sent[1].payload.pick == 1, #sent)
	check("the window takes it", (Ask.plan(first, sent[1].payload)) ~= nil)
	local agent = Model.by_pane(roster.list.agents, 101)
	check("the card holds its answer for that call only", roster.ui.answers["101"].key == first.key and Model.answering(roster.ui, agent) ~= nil)
	roster.ui.answers["101"].done = true
	R.adopt(roster, list_with(second), os.time() + 1)
	check("the next call drops the answer", roster.ui.answers["101"] == nil)

	roster = start(first, true)
	R.adopt(roster, list_with(second), os.time() + 1)
	H.clock += 1000
	tap(roster, "101:1:" .. first.key)
	check("a tap on a call that is gone goes nowhere", #answers(roster) == 0 and roster.ui.notice ~= nil)

	roster = start(first, true)
	R.adopt(roster, list_with(second), os.time() + 1)
	H.clock += C.LIMIT.approval_arm_ms - 1
	key(roster, 1)
	tap(roster, "101:1:" .. second.key)
	check("a call that just appeared takes no key and no tap", #answers(roster) == 0)
	H.clock += 1
	tap(roster, "101:1")
	check("a row of a dialog that named no call answers none", #answers(roster) == 0)
	key(roster, 1)
	check("after that a key answers the call that shows", #answers(roster) == 1 and answers(roster)[1].payload.key == second.key)

	roster = start(second, false)
	key(roster, 1)
	check("a closed card with the start of a long call takes no key", #answers(roster) == 0)

	roster = start(write, true)
	tap(roster, "101:3:" .. write.key)
	check("Show all goes and leaves the card open", #answers(roster) == 1 and roster.ui.open == 101)

	-- An equal call that omp asks for later is another one.
	roster = start(first, true)
	tap(roster, "101:1:" .. first.key)
	local original = answers(roster)[1]
	R.absorb(roster, original.id, { status = "done", gen = "window", at = os.time() })
	-- Let the first answer's fold expire before the new wait appears.
	H.clock += 5000
	local later = list_with(first)
	local next_wait = original.identity.since + 5
	Model.by_pane(later.agents, 101).since = next_wait
	R.adopt(roster, later, os.time() + 1)
	check("a later, equal call is not answered yet", roster.ui.answers["101"] == nil and Model.answering(roster.ui, Model.by_pane(roster.list.agents, 101)) == nil)

	-- The answer moved the focus to the next agent: back to this card.
	H.block.view(roster, H.cx)
	R.select(roster, 101)
	key(roster, 1)
	check("a later, equal call takes no key as it appears", #answers(roster) == 0)
	H.clock += C.LIMIT.approval_arm_ms - 1
	R.adopt(roster, copy(later), os.time() + 1)
	key(roster, 1)
	check("the same wait still refuses a key just before it arms", #answers(roster) == 0)
	H.clock += 1
	key(roster, 1)
	local again = answers(roster)
	check("then it takes its own answer", #again == 1 and again[1].id ~= original.id
		and again[1].identity.since == next_wait and again[1].payload.key == first.key and again[1].payload.pick == 1)

	-- The dialog keys go with their call: also when it shows more of itself.
	local AskKeys = require("../../lib/ask_keys")
	roster = start(first, true)
	local shown = Model.by_pane(roster.list.agents, 101)
	AskKeys.focus(roster.ui, shown, shown.dialog, shown.dialog.live)
	AskKeys.move(roster.ui, shown, shown.dialog, shown.dialog.live, 2)
	check("the cursor moves to the session's approval", AskKeys.at(roster.ui, shown, shown.dialog, shown.dialog.live) == 3)
	R.adopt(roster, list_with(second), os.time() + 1)
	shown = Model.by_pane(roster.list.agents, 101)
	check("the next call takes no key meant for this one", roster.ui.ask_keys == nil and AskKeys.at(roster.ui, shown, shown.dialog, shown.dialog.live) == nil)
	roster = start(write, true)
	shown = Model.by_pane(roster.list.agents, 101)
	AskKeys.focus(roster.ui, shown, shown.dialog, shown.dialog.live)
	AskKeys.move(roster.ui, shown, shown.dialog, shown.dialog.live, 2)
	R.perform(roster, "dialog-pick")
	check("the keys pick Show all", #answers(roster) == 1 and answers(roster)[1].payload.label == "Show all")
	roster.ui.answers["101"].done = true
	R.adopt(roster, list_with(call_of("write_all")), os.time() + 1)
	H.clock += 1000
	R.perform(roster, "dialog-pick")
	check("a second press after Show all approves nothing", #answers(roster) == 1)

	-- What the list carries to the block, and what makes the window store it.
	local list = Model.read(list_with(write))
	local live = (Model.by_pane(list.agents, 101).dialog :: any).live
	check("the list carries the key and the steps", live.key == write.key and live.steps[3] == true and live.steps[1] == false)
	local one, two = list_with(write), list_with(write)
	for _, a in two.agents do
		if a.pane == 101 then a.dialog.live.key = "other" end
	end
	two.at = one.at
	check("another key is a change of the list", WModel.key(one) ~= WModel.key(two))
end

return Cases
