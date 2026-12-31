--!nonstrict
-- A role picked in the Model panel or the card's menu, then a message, through
-- the real roster: the message goes to the picked model, or stays in the field
-- when omp does not change (lib/role_switch.luau, roster.luau `do_send`).
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	print("ok switch send: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local PANE, TEXT = 101, "Go on with the release."
local OPUS, SONNET = "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5"

function Cases.run(R)
	H.values.model_roles = { default = SONNET, slow = OPUS .. ":max" }
	H.values.model_cycle = { "default", "slow" }
	local function list(model, role, state)
		local out = copy(sample.list)
		out.at = os.time()
		local a = Model.by_pane(out.agents, PANE)
		a.crew, a.program, a.omp, a.state = nil, "omp", { version = "19.9.1" }, state or a.state
		a.omp_session, a.exact_session, a.session_file = "s101", "s101", "/tmp/s101.jsonl"
		a.current_model, a.model_key, a.model_role, a.role_overrides = model, model, role, {}
		a.effort, a.effort_configured = "max", "max"
		a.cache = { deadline = os.time() + 1000, ttl = 3600, tone = "warm" }
		return out
	end
	local function start(state)
		H.timers = {}
		local r = R.init(H.cx, nil)
		R.adopt(r, list(OPUS, "slow", state), os.time())
		r.ui.view = "agents"
		R.select(r, PANE)
		return r
	end
	local function send(r, prompt)
		if prompt == nil then TextEdit.set(Reply.draft(r.ui, Model.by_pane(r.list.agents, PANE), os.time()).buf, TEXT) end
		R.send(r, PANE, prompt)
	end
	local function count(r, act)
		local n = 0
		for _, rec in r.outbox do if rec.act == act then n += 1 end end
		return n
	end
	local function later(ms)
		H.clock += ms
		local due = H.timers
		H.timers = {}
		for _, timer in due do
			if timer.ms <= ms then timer.fn() else table.insert(H.timers, timer) end
		end
	end
	local function draft(r) return r.ui.drafts[tostring(PANE)] end

	local r = start()
	send(r)
	check("with no switch a message goes at once", count(r, "send") == 1 and draft(r).after_switch == nil)

	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	check("a pick types omp's model-cycle key", count(r, "model-cycle") == 1)
	send(r)
	check("a message then waits in the field", count(r, "send") == 0 and draft(r).after_switch ~= nil and draft(r).buf.text == TEXT)
	R.stopped(r)
	check("it does not go to the old model", count(r, "send") == 0)
	send(r, "Yes")
	check("nor does a quick reply, which says so", count(r, "send") == 0 and string.find(r.ui.notice.text, "Not sent", 1, true) ~= nil, r.ui.notice and r.ui.notice.text)
	R.adopt(r, list(SONNET, "default"), os.time())
	later(300)
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("it goes once, when the list shows the new model", count(r, "send") == 1 and draft(r).after_switch == nil and draft(r).after_turn == nil, count(r, "send"))

	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	R.perform(r, "clear", tostring(PANE))
	R.adopt(r, list(SONNET, "default"), os.time())
	later(300)
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("an emptied field sends nothing", count(r, "send") == 0 and draft(r).after_switch == nil)

	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	later(16000)
	local d = draft(r)
	check("omp does not change: the message stays, with why", count(r, "send") == 0 and d.buf.text == TEXT and d.after_switch == nil and d.state == "failed"
		and string.find(d.detail, "Could not confirm the role switch", 1, true) ~= nil, d.detail)
	send(r)
	check("and the next Send goes, on the model the card shows again", count(r, "send") == 1)

	-- Two picks before the message goes: it goes with the last one.
	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	R.adopt(r, list(SONNET, "default", "working"), os.time())
	later(300)
	R.perform(r, "role-switch", PANE .. ":slow")
	check("a later pick takes the waiting message with it", draft(r).after_switch.role == "slow", draft(r).after_switch.role)
	R.adopt(r, list(OPUS, "slow", "working"), os.time())
	later(300)
	R.adopt(r, list(OPUS, "slow"), os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("and it goes to that model", count(r, "send") == 1, draft(r).detail)

	-- Another Simul block holds a message for the same agent.
	r = start()
	local other = R.init(H.cx, nil)
	R.adopt(other, list(OPUS, "slow"), os.time())
	other.ui.view = "agents"
	R.select(other, PANE)
	R.perform(r, "role-switch", PANE .. ":default")
	send(other)
	check("a pick in one block holds a message in another", count(other, "send") == 0 and draft(other).after_switch ~= nil)
	later(16000)
	for _ = 1, 3 do H.clock += 1100; R.stopped(other) end
	check("and its failure keeps that message too", count(other, "send") == 0 and draft(other).after_switch == nil and draft(other).state == "failed" and draft(other).buf.text == TEXT, draft(other).detail)

	-- omp may have the text already: one Send asks, the next one waits for the model.
	r = start()
	send(r)
	for _, rec in r.outbox do if rec.act == "send" then R.absorb(r, rec.id, { status = "unconfirmed", detail = "Delivery not confirmed", gen = "window", at = os.time() }) end end
	r.outbox = {}
	R.perform(r, "role-switch", PANE .. ":default")
	TextEdit.set(draft(r).buf, "Another text.")
	draft(r).state, draft(r).sent_text = "unconfirmed", "Another text."
	R.send(r, PANE)
	check("a text that may have arrived asks first, and holds nothing", draft(r).after_switch == nil and draft(r).armed ~= nil)
	R.adopt(r, list(SONNET, "default"), os.time())
	later(300)
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("and does not go by itself", count(r, "send") == 0, count(r, "send"))

	r = start("working")
	R.perform(r, "role-switch", PANE .. ":default")
	R.send(r, PANE, "Also the tests.", "steer")
	check("a message to a turn that runs does not wait", count(r, "send") == 1)
end

return Cases
