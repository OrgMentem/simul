--!nonstrict
-- A role picked in the Model panel or the card's menu, then a message, through
-- the real roster: the message goes to the picked model, or stays in the field
-- when omp does not change (lib/role_switch.luau, roster.luau `do_send`).
local H = require("./focus_runtime")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local RoleSwitch = require("../../lib/role_switch")
local Pastes = require("../../lib/pastes")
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
	Pastes.set_dir("/tmp/simul")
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
		RoleSwitch.sent(PANE, nil)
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

	-- omp's feed file shows the new model before the list does.
	local FEED = "/test/.omp/run/simul/s101.json"
	local decode = H.tern.json.decode
	local live = { schema = 1, writer = "tern-radar-feed", session_id = "s101", pane = PANE, updated_at = os.time(), state = "idle",
		model = OPUS, model_role = "slow", effort_configured = "max" }
	H.tern.json.decode = function(text) return if text == "feed" then live else decode(text) end
	H.files[FEED] = "feed"
	local function idle_summary(l)
		Model.by_pane(l.agents, PANE).compaction = { id = "c1", method = "remote", reason = "idle", at = os.time() - 90, before = 400000, after = 40000, goals = {}, user_since = 0, undo = "ok" }
		return l
	end
	for _, summary in { false, true } do
		live.model, live.model_role = OPUS, "slow"
		r = start()
		if summary then R.adopt(r, idle_summary(list(OPUS, "slow")), os.time()) end
		R.perform(r, "role-switch", PANE .. ":default")
		send(r)
		check("before omp is on the model the message waits", count(r, "send") == 0)
		live.model, live.model_role = SONNET, "default"
		later(300)
		if summary then
			check("with an idle summary it waits for the list, which has the cache of the new model", count(r, "send") == 0 and draft(r).after_switch ~= nil)
		else
			check("it goes as soon as omp is, with a list that still shows the old model", count(r, "send") == 1 and draft(r).after_switch == nil, count(r, "send"))
		end
	end
	live.model, live.model_role = OPUS, "slow"
	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	live.model, live.model_role = SONNET, "default"
	later(300)
	send(r)
	check("a message sent after that goes at once", count(r, "send") == 1)

	-- An omp whose extension takes the pick itself: a file, and no key.
	local function asked()
		for path in H.files do
			local id = string.match(path, "/picks/42/%d+%-%d+%-(.+)%.json$")
			if id ~= nil then return id, path end
		end
		return nil
	end
	live.model, live.model_role, live.pid, live.picks = OPUS, "slow", 42, {}
	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	local id, path = asked()
	check("a pick goes to omp's extension as a file, with no key", id ~= nil and count(r, "model-cycle") == 0)
	send(r)
	later(300)
	check("a message waits for its word", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	live.model, live.model_role, live.picks = SONNET, "default", { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max" } }
	later(300)
	check("and goes once omp took the pick", count(r, "send") == 1 and count(r, "model-cycle") == 0, count(r, "send"))
	H.files[path] = nil
	live.model, live.model_role, live.picks = OPUS, "slow", {}
	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	id, path = asked()
	live.picks = { { id = id, at = os.time(), error = "omp can run no model of default" } }
	later(300)
	check("omp's refusal keeps the message, with why", count(r, "send") == 0 and draft(r).after_switch == nil and draft(r).buf.text == TEXT
		and string.find(draft(r).detail, "omp can run no model of default", 1, true) ~= nil, draft(r).detail)
	H.files[path], live.picks = nil, {}
	r = start("waiting_input")
	-- The effort was picked before the feed said that omp takes one without keys.
	live.picks = nil
	R.perform(r, "effort-set", PANE .. ":low")
	check("an older extension's pick waits for the answer", r.ui.after_dialog[tostring(PANE)] ~= nil and asked() == nil)
	live.picks = {}
	R.perform(r, "role-switch", PANE .. ":default")
	check("and goes when a newer one runs at once", r.ui.after_dialog[tostring(PANE)] == nil)
	id, path = asked()
	check("a pick goes while a question is open", id ~= nil and count(r, "model-cycle") == 0)
	live.model, live.model_role, live.picks = SONNET, "default", { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max" } }
	later(300)
	H.files[path], live.picks = nil, {}
	-- The menu was drawn for a model that the pane, and the list, left since.
	live.model, live.model_role = SONNET, "default"
	r = start()
	R.adopt(r, list(SONNET, "default"), os.time())
	R.perform(r, "effort-set", PANE .. ":low:" .. OPUS)
	check("an effort does not go to another model than its entry was drawn for", asked() == nil and count(r, "model-cycle") == 0 and string.find(r.ui.role_refused.text, "the model changed in its pane", 1, true) ~= nil)
	R.perform(r, "effort-set", PANE .. ":low:" .. SONNET)
	id, path = asked()
	check("and goes to that one", id ~= nil)
	live.picks = { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "low" } }
	later(300)
	H.files[path], live.pid, live.picks = nil, nil, nil

	live.model, live.model_role, live.compaction = OPUS, "slow", { reason = "idle" }
	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	live.model, live.model_role = SONNET, "default"
	later(300)
	check("a summary that only the feed has yet waits for the list too", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	R.adopt(r, list(SONNET, "default"), os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	live.model, live.model_role, live.compaction = OPUS, "slow", nil
	H.files[FEED], H.tern.json.decode = nil, decode

	-- Tern hibernated the agent: the pick wakes it, and the message waits for both.
	local function asleep(l)
		local a = Model.by_pane(l.agents, PANE)
		a.sleep, a.session_file, a.state = "asleep", nil, "idle"
		return l
	end
	local function woken(status, detail)
		for _, rec in r.outbox do if rec.act == "wake-omp" then R.absorb(r, rec.id, { status = status, detail = detail, gen = "window", at = os.time() }) end end
	end
	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	check("a message to an agent that wakes for a pick waits", count(r, "wake-omp") == 1 and count(r, "send") == 0 and draft(r).after_switch ~= nil and draft(r).buf.text == TEXT)
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("and does not go before the first key", count(r, "send") == 0 and count(r, "model-cycle") == 0)
	R.adopt(r, list(OPUS, "slow"), os.time())
	woken("done")
	later(300)
	check("the agent is awake: the key goes, the message still waits", count(r, "model-cycle") == 1 and count(r, "send") == 0)
	R.adopt(r, list(SONNET, "default"), os.time())
	later(300)
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("then it goes, once", count(r, "send") == 1, count(r, "send"))
	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	woken("failed", "the session file is gone")
	check("an agent that does not wake keeps the message in the field, with why", count(r, "send") == 0 and draft(r).after_switch == nil and draft(r).state == "failed" and draft(r).buf.text == TEXT
		and string.find(draft(r).detail, "session file is gone", 1, true) ~= nil, draft(r).detail)
	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	R.perform(r, "role-switch", PANE .. ":default")
	send(r, "Yes")
	check("a quick reply to it says that it did not go", count(r, "send") == 0 and string.find(r.ui.notice.text, "Not sent", 1, true) ~= nil)
	woken("failed", "closed")

	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	R.perform(r, "role-switch", PANE .. ":default")
	local pasted = Reply.draft(r.ui, Model.by_pane(r.list.agents, PANE), os.time())
	TextEdit.set(pasted.buf, Pastes.ICON .. "#1 ")
	H.files["/tmp/simul/paste-1231-101010-g1ab-1.md"] = "!make clean"
	pasted.buf.pastes = { { path = "/tmp/simul/paste-1231-101010-g1ab-1.md", lines = 1, chars = 11, head = "!make", mode = "inline" } }
	for _ = 1, 2 do R.send(r, PANE) end
	check("a pasted shell command does not go to it, nor wait", count(r, "send") == 0 and draft(r).after_switch == nil and string.find(r.ui.notice.text, "Not sent", 1, true) ~= nil, r.ui.notice.text)
	woken("failed", "closed")

	-- omp is back before the window's answer and the list: the pick and the
	-- message both go by its feed.
	H.files[FEED], H.tern.json.decode = "{}", function() return live end
	live.model, live.model_role, live.pid, live.picks, live.compaction, live.bound_at, live.updated_at = OPUS, "slow", 42, {}, nil, os.time() - 60, os.time()
	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	later(200)
	check("a feed from before the sleep starts nothing", asked() == nil and count(r, "send") == 0)
	live.bound_at = os.time() + 1
	later(200)
	id, path = asked()
	check("a pick goes as soon as omp reports after the wake, with no key", id ~= nil and count(r, "model-cycle") == 0 and count(r, "send") == 0)
	live.model, live.model_role, live.picks = SONNET, "default", { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max" } }
	later(300)
	check("the message waits for a list that shows the wake", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	woken("done")
	later(300)
	check("the window's late answer sends nothing", count(r, "send") == 0 and count(r, "model-cycle") == 0)
	-- The first list after the wake: awake, with no model yet.
	local function bare(l)
		local a = Model.by_pane(l.agents, PANE)
		a.current_model, a.model_role, a.effort_configured = nil, nil, nil
		l.at = os.time() + 2
		return l
	end
	local before = bare(list(SONNET, "default"))
	before.at = os.time() - 1
	R.adopt(r, before, os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("such a list from before the wake does not count", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	live.compaction = { reason = "idle" }
	R.adopt(r, bare(list(SONNET, "default")), os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("with an idle summary also for one with the model", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	live.compaction = nil
	-- A way picked for the cold cache is for a session, which the first awake
	-- row can lack.
	local ViewCold = require("../../lib/v_cold")
	local cold = list(OPUS, "slow")
	do
		local a = Model.by_pane(cold.agents, PANE)
		a.cache, a.bound_at = { deadline = os.time() - 10, ttl = 3600, tone = "cold" }, os.time() - 60
		a.context_tokens, a.context_window = 40000, 200000
	end
	R.adopt(r, cold, os.time())
	local function pick_way(way) ViewCold.act(r, "cold-pick", PANE .. ":" .. way, function() end) end
	pick_way("shake")
	local row = Model.by_pane(cold.agents, PANE)
	check("a way is picked for the cold cache", ViewCold.choice(r.ui, row) == "shake")
	local unnamed = bare(list(SONNET, "default"))
	Model.by_pane(unnamed.agents, PANE).omp_session = nil
	R.adopt(r, unnamed, os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("the message waits with it for a row with the model", count(r, "send") == 0 and ViewCold.choice(r.ui, row) == "shake" and draft(r).after_switch ~= nil)
	R.adopt(r, cold, os.time())
	pick_way("default")
	R.adopt(r, bare(list(SONNET, "default")), os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("else it goes then, once", count(r, "send") == 1, count(r, "send"))
	R.adopt(r, list(SONNET, "default"), os.time())
	check("a list that shows the model ends the pick and its wake", RoleSwitch.pending(Model.by_pane(r.list.agents, PANE), PANE) == nil)
	local again = asleep(list(SONNET, "default"))
	again.at = os.time() + 30
	R.adopt(r, again, os.time())
	check("a later sleep is another one", RoleSwitch.pending(Model.by_pane(r.list.agents, PANE), PANE) == nil)
	-- A block opened since has seen no wake.
	r = start()
	R.adopt(r, again, os.time())
	send(r)
	check("and a message to it goes at once: Tern wakes it", count(r, "send") == 1, count(r, "send"))
	H.files[path], live.model, live.model_role, live.picks = nil, OPUS, "slow", {}

	-- Another Simul block sees the pick land first.
	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	live.bound_at = os.time() - 60
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	live.bound_at = os.time() + 1
	later(200)
	id, path = asked()
	live.model, live.model_role, live.picks = SONNET, "default", { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max" } }
	later(300)
	local function other_block()
		local seen = list(SONNET, "default").agents
		RoleSwitch.listed(seen, os.time())
		RoleSwitch.pending(Model.by_pane(seen, PANE), PANE)
	end
	other_block()
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("a block whose list still shows the sleep keeps the message waiting", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	woken("done")
	R.adopt(r, bare(list(SONNET, "default")), os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("until its own list shows the wake", count(r, "send") == 1, count(r, "send"))

	-- A second pick from a block that still shows the sleep.
	H.files[path], live.model, live.model_role, live.picks, live.bound_at = nil, OPUS, "slow", {}, os.time() - 60
	r = start()
	R.adopt(r, asleep(list(OPUS, "slow")), os.time())
	R.perform(r, "role-switch", PANE .. ":default")
	live.bound_at = os.time() + 1
	later(200)
	id, path = asked()
	live.model, live.model_role, live.picks = SONNET, "default", { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max" } }
	later(300)
	other_block()
	H.files[path] = nil
	R.perform(r, "role-switch", PANE .. ":slow")
	id, path = asked()
	check("a second pick goes to the awake omp, with no second wake", id ~= nil and count(r, "wake-omp") == 1 and count(r, "model-cycle") == 0, count(r, "wake-omp"))
	live.model, live.model_role, live.picks = OPUS, "slow", { { id = id, at = os.time(), model = OPUS, model_role = "slow", effort_configured = "max" } }
	later(300)

	-- The same, with the message sent only after the other block saw it; then
	-- with a pick that omp refused. The send asks about the cold cache by the
	-- row, and a sleeping one says nothing of it.
	for _, refused in { false, true } do
		H.files[path], live.model, live.model_role, live.picks = nil, OPUS, "slow", {}
		r = start()
		R.adopt(r, asleep(list(OPUS, "slow")), os.time())
		live.bound_at = os.time() - 60
		R.perform(r, "role-switch", PANE .. ":default")
		live.bound_at = os.time() + 1
		later(200)
		id, path = asked()
		live.picks = { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max", error = if refused then "no" else nil } }
		if not refused then live.model, live.model_role = SONNET, "default" end
		later(300)
		if not refused then other_block() end
		send(r)
		local case = if refused then " after a refused pick" else " after another block saw the wake"
		check("a message waits for the block's own list" .. case, count(r, "send") == 0 and draft(r).after_switch ~= nil)
		R.adopt(r, if refused then list(OPUS, "slow") else list(SONNET, "default"), os.time())
		for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
		check("and then goes, once" .. case, count(r, "send") == 1, count(r, "send"))
	end
	-- The list still shows the agent awake from before the sleep, and the new
	-- omp has an idle summary that this list does not know.
	H.files[path], live.model, live.model_role, live.picks = nil, OPUS, "slow", {}
	local function row(model, role, bound, state)
		local l = list(model, role, state or "idle")
		local a = Model.by_pane(l.agents, PANE)
		a.picks, a.bound_at = true, bound
		return l
	end
	local old = os.time() - 60
	r = start()
	R.adopt(r, row(OPUS, "slow", old), os.time())
	H.files[FEED] = nil
	R.perform(r, "role-switch", PANE .. ":default")
	check("a pick that finds no omp behind an awake row wakes the pane", count(r, "wake-omp") == 1 and count(r, "model-cycle") == 0)
	H.files[FEED], live.bound_at, live.compaction = "{}", os.time() + 1, { reason = "idle" }
	later(200)
	id, path = asked()
	check("and goes to the new omp", id ~= nil)
	live.model, live.model_role, live.picks = SONNET, "default", { { id = id, at = os.time(), model = SONNET, model_role = "default", effort_configured = "max" } }
	later(300)
	local theirs = row(SONNET, "default", live.bound_at).agents
	RoleSwitch.listed(theirs, os.time())
	RoleSwitch.pending(Model.by_pane(theirs, PANE), PANE)
	R.adopt(r, row(OPUS, "slow", old), os.time())
	send(r)
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("the message waits for a row of the new omp, which knows the summary", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	live.compaction = nil
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("also with no summary: the window would refuse the old state", count(r, "send") == 0 and draft(r).after_switch ~= nil)
	R.adopt(r, row(SONNET, "default", live.bound_at), os.time())
	for _ = 1, 3 do H.clock += 1100; R.stopped(r) end
	check("then it goes, once, after a stale row", count(r, "send") == 1, count(r, "send"))
	H.files[path], H.files[FEED], H.tern.json.decode = nil, nil, decode
	live.pid, live.picks, live.bound_at = nil, nil, nil

	-- A pick right after a message: the window would type the key first.
	r = start()
	send(r)
	R.perform(r, "role-switch", PANE .. ":default")
	check("a pick right after a message waits until the window has it", count(r, "send") == 1 and count(r, "model-cycle") == 0)
	for _, rec in r.outbox do if rec.act == "send" then R.absorb(r, rec.id, { status = "confirming", gen = "window", at = os.time() }) end end
	later(100)
	check("then its key goes", count(r, "model-cycle") == 1, count(r, "model-cycle"))
	later(16000)
	r = start()
	send(r)
	local second = R.init(H.cx, nil)
	R.adopt(second, list(OPUS, "slow"), os.time())
	R.perform(second, "role-switch", PANE .. ":default")
	check("nor does a pick in another Simul block type one", count(second, "model-cycle") == 0)
	later(16000)
	check("a message that stays on its way refuses the pick, with no key", count(second, "model-cycle") == 0 and string.find(second.ui.role_refused.text, "still on its way", 1, true) ~= nil)

	r = start()
	send(r)
	RoleSwitch.LEAVING_S = 0
	R.perform(second, "role-switch", PANE .. ":default")
	check("a block that closed holds no later pick up", count(second, "model-cycle") == 1)
	RoleSwitch.LEAVING_S = 60
	later(16000)

	for name, text in { typed = "/new", pasted = Pastes.ICON .. "#1 " } do
		H.files["/tmp/simul/paste-1231-101010-g1ab-1.md"] = "/btw what is left?"
		r = start()
		R.perform(r, "role-switch", PANE .. ":default")
		send(r)
		draft(r).buf.text = text
		if name == "pasted" then draft(r).buf.pastes = { { path = "/tmp/simul/paste-1231-101010-g1ab-1.md", lines = 1, chars = 18, head = "/btw", mode = "inline" } } end
		R.adopt(r, list(SONNET, "default"), os.time())
		later(300)
		for _ = 1, 4 do H.clock += 1100; R.stopped(r) end
		check("a waiting text that you change into a " .. name .. " command waits for a new Send", count(r, "send") == 0 and draft(r).after_switch == nil and draft(r).buf.text == text
			and string.find(draft(r).detail or "", "command now", 1, true) ~= nil, draft(r).detail)
	end

	-- The waiting text becomes a shell command: it needs a Send of its own.
	r = start()
	R.perform(r, "role-switch", PANE .. ":default")
	send(r)
	draft(r).buf.text = "!make clean"
	R.adopt(r, list(SONNET, "default"), os.time())
	later(300)
	for _ = 1, 4 do H.clock += 1100; R.stopped(r) end
	check("a waiting text that you change into a shell command does not run by itself", count(r, "send") == 0 and draft(r).after_switch == nil and draft(r).armed ~= nil, count(r, "send"))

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
