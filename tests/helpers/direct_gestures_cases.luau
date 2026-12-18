--!nonstrict
-- Gestures that name their result apply at once, on the real roster
-- (dev/kit-decisions.md decision 35): the stop of a working card and `i`
-- interrupt without a sheet, except the second tap of a double tap on send;
-- one idle agent's restart and an idle background agent's bring go without
-- a sheet. The review stays for several agents, and for one whose turn stops.
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local Route = require("../../lib/route")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok direct gestures: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local function fresh(change)
		local roster = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.at = os.time()
		if change ~= nil then change(list) end
		R.adopt(roster, list, os.time())
		return roster
	end
	-- The newest record of `act` (an open card also asks for its text).
	local function last(roster, act)
		for i = #roster.outbox, 1, -1 do
			if roster.outbox[i].act == act then return roster.outbox[i] end
		end
		return nil
	end
	local function count(roster, act)
		local n = 0
		for _, record in roster.outbox do
			if record.act == act then n += 1 end
		end
		return n
	end

	-- The stop interrupts at once, and breathes until the window answers.
	local roster = fresh()
	R.perform(roster, "interrupt", "105", nil, nil)
	local record = last(roster, "interrupt")
	check("a stop interrupts at once, with no sheet", roster.ui.sheet == nil and record ~= nil and record.act == "interrupt" and record.pane == 105
		and record.identity ~= nil and record.identity.state == "working")
	check("the stop breathes while it is on its way", roster.stop_sent[105] ~= nil and roster.stop_sent[105].id == record.id)
	R.perform(roster, "interrupt", "105", nil, nil)
	check("a second stop while the first is on its way sends nothing more", count(roster, "interrupt") == 1)
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time() })
	check("the window's answer ends the breath", roster.stop_sent[105] == nil)

	-- The stop on its way holds back stops for its own turn only: the pane's
	-- next turn takes a stop of its own at once.
	roster = fresh()
	R.perform(roster, "interrupt", "105", nil, nil)
	local first = last(roster, "interrupt")
	local next_turn = copy(roster.list)
	next_turn.at = os.time()
	for _, agent in next_turn.agents do
		if agent.pane == 105 then agent.since += 5 end
	end
	R.adopt(roster, next_turn, os.time())
	R.perform(roster, "interrupt", "105", nil, nil)
	record = last(roster, "interrupt")
	check("a stop on the pane's next turn goes while the first is on its way", count(roster, "interrupt") == 2 and record.id ~= first.id
		and record.identity.since == first.identity.since + 5 and roster.stop_sent[105].id == record.id)

	-- A double tap on send: the second tap lands on the stop that took the
	-- send's place. It does nothing within the guard, and stops after it.
	roster = fresh()
	roster.ui.view, roster.ui.lane, roster.ui.open = "agents", "working", 105
	local draft = Reply.draft(roster.ui, Model.by_pane(roster.list.agents, 105), os.time())
	TextEdit.set(draft.buf, "also check the logs")
	H.clock = 10000
	R.perform(roster, "send", "105:steer", nil, nil)
	check("the send goes", count(roster, "send") == 1)
	H.clock = 10300
	R.perform(roster, "interrupt", "105", nil, nil)
	check("a stop 300 ms after the send does nothing", count(roster, "interrupt") == 0 and roster.ui.sheet == nil)
	R.perform(roster, "interrupt", "106", nil, nil)
	check("a stop on another working agent still interrupts", count(roster, "interrupt") == 1 and last(roster, "interrupt").pane == 106)
	H.clock = 10000 + Route.STOP_GUARD_MS
	R.perform(roster, "interrupt", "105", nil, nil)
	check("a stop once the guard is over interrupts", count(roster, "interrupt") == 2 and last(roster, "interrupt").pane == 105)
	H.clock = 1000

	-- One idle agent on an older omp restarts at once; the view's review stays.
	roster = fresh()
	R.perform(roster, "restart", "108", nil, nil)
	record = last(roster, "restart")
	check("one idle agent's restart goes at once, with no sheet", roster.ui.sheet == nil and record ~= nil and record.act == "restart"
		and #record.payload.targets == 1 and record.payload.targets[1].pane == 108)
	check("it asks the window to stop omp only while the agent is still idle", record.payload.idle == true)
	R.absorb(roster, record.id, { status = "done", gen = "window", at = os.time() })
	check("its card lights once it is done", roster.arrived_at[108] ~= nil)
	roster = fresh()
	roster.ui.view, roster.ui.lane, roster.ui.cursor.idle = "agents", "idle", 108
	H.block.key(roster, { name = "r", text = "r" }, H.cx)
	check("r on that card restarts it at once", roster.ui.sheet == nil and last(roster, "restart") ~= nil)
	roster = fresh()
	R.perform(roster, "sheet-restart", nil, nil, nil)
	check("the view's restart still reviews every idle agent on an older omp", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "restart"
		and count(roster, "restart") == 0)
	R.perform(roster, "restart", "105", nil, nil)
	check("a working agent's restart opens the review, which says why not", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "restart"
		and #(Route.extra(roster.ui.sheet).targets or {}) == 0 and count(roster, "restart") == 0)

	-- An agent Tern no longer draws: idle, it restarts at once; working, the
	-- review says its turn stops.
	roster = fresh(function(list)
		for _, agent in list.agents do
			if agent.pane == 105 or agent.pane == 107 then
				agent.undrawn = true
				agent.omp = { version = "0.70.0", latest = "0.70.0", outdated = false }
			end
		end
	end)
	R.perform(roster, "restart", "107", nil, nil)
	check("an idle undrawn agent restarts at once", roster.ui.sheet == nil and last(roster, "restart") ~= nil)
	R.perform(roster, "restart", "105", nil, nil)
	check("a working undrawn agent gets the review", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "restart"
		and #Route.extra(roster.ui.sheet).targets == 1 and count(roster, "restart") == 1)

	-- A background agent: idle, it comes here at once; working, the sheet
	-- says its turn stops.
	local function background(list)
		list.background = {
			{ pane = 301, window = "2", title = "idle one", project = "", cwd = "/work/a", file = "/s/a.jsonl", working = false, since = os.time() - 60, needs = false },
			{ pane = 302, window = "2", title = "busy one", project = "", cwd = "/work/b", file = "/s/b.jsonl", working = true, since = os.time() - 60, needs = false },
		}
	end
	roster = fresh(background)
	R.perform(roster, "bg-here", "301", nil, nil)
	record = last(roster, "bring")
	check("an idle background agent comes here at once", roster.ui.sheet == nil and record ~= nil and record.act == "bring" and record.pane == 301
		and record.payload.window == "2" and record.payload.file == "/s/a.jsonl")
	check("it asks the window to close its pane only while it is still idle", record.payload.idle == true)
	R.perform(roster, "bg-here", "302", nil, nil)
	check("a working one gets the sheet", roster.ui.sheet ~= nil and roster.ui.sheet.kind == "bring" and count(roster, "bring") == 1)
	R.perform(roster, "sheet-confirm", nil, nil, nil)
	record = last(roster, "bring")
	check("its confirmed review stops the turn: no idle condition", count(roster, "bring") == 2 and record.pane == 302 and record.payload.idle == nil)
end

return Cases
