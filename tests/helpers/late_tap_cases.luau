--!nonstrict
-- A tap that arrives after the card changed (lib/shown.luau), through the real
-- roster: each case takes the action of a button the real view drew, changes
-- the card, then delivers the tap as Tern does.
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local Shown = require("../../lib/shown")
local TextEdit = require("../../lib/textedit")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	print("ok late tap: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	local function fresh(change)
		local r = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.at = os.time()
		if change ~= nil then change(list) end
		R.adopt(r, list, os.time())
		r.ui.view = "agents"
		return r
	end
	-- The list again, with `change` made to `pane`'s agent.
	local function later(r, pane, change)
		local list = copy(r.list)
		list.at = os.time()
		change(Model.by_pane(list.agents, pane), list)
		H.clock += 100
		R.adopt(r, list, os.time())
	end
	-- The action the view draws for `act` on `pane` now: a click or a menu entry.
	local function drawn(r, act, pane)
		local found = nil
		local function take(id)
			if found == nil and type(id) == "string" and string.find(id, "^" .. string.gsub(act, "%-", "%%-") .. "=" .. pane .. "%f[%D]") ~= nil then found = id end
		end
		local function menu(entries)
			for _, e in entries or {} do
				if type(e) == "table" then
					take(e.id)
					menu(e.items)
				end
			end
		end
		Fake.find(H.block.view(r, H.cx).main, function(node)
			local actions = node.p ~= nil and node.p.actions
			if type(actions) == "table" then
				take(actions.click)
				if type(actions.menu) == "table" then menu(actions.menu) end
			end
			return false
		end)
		return found
	end
	local function tap(r, action)
		local act, value = string.match(action, "^([^=]+)=(.*)$")
		H.clock += 500 -- past the guard on a second tap of a moving card
		H.block.event(r, { ev = "action", act = act, value = value, id = "x" }, H.cx)
	end
	local function count(r, act)
		local n = 0
		for _, record in r.outbox do
			if record.act == act then n += 1 end
		end
		return n
	end
	local function said(r)
		return if r.ui.notice ~= nil then r.ui.notice.text else nil
	end
	local function type_in(r, pane, text)
		TextEdit.set(Reply.draft(r.ui, Model.by_pane(r.list.agents, pane), os.time()).buf, text)
	end

	-- Stop, in the slot where send goes.
	local r = fresh()
	R.select(r, 105)
	local stop = drawn(r, "interrupt", 105)
	check("the empty field draws stop", stop ~= nil)
	type_in(r, 105, "a")
	tap(r, stop)
	check("a tap on it after the first letter stops nothing, and sends nothing", count(r, "interrupt") == 0 and count(r, "send") == 0 and r.ui.choosing == nil)
	check("and keeps the letter", r.ui.drafts["105"].buf.text == "a")
	type_in(r, 105, "")
	tap(r, stop)
	check("on the empty field it stops the turn", count(r, "interrupt") == 1)
	r = fresh()
	R.select(r, 105)
	stop = drawn(r, "interrupt", 105)
	later(r, 105, function(a) a.since += 5 end)
	tap(r, stop)
	check("a stop drawn for the last turn does not end the next", count(r, "interrupt") == 0 and said(r) ~= nil, said(r))
	tap(r, drawn(r, "interrupt", 105))
	check("a stop drawn for it does", count(r, "interrupt") == 1)

	-- Dismiss, from the held card's menu.
	r = fresh()
	R.select(r, 101)
	local dismiss = drawn(r, "dismiss", 101)
	check("the card's menu holds Dismiss", dismiss ~= nil)
	later(r, 101, function(a) a.since += 30 end)
	tap(r, dismiss)
	check("a Dismiss drawn for an earlier need hides nothing", count(r, "dismiss") == 0 and r.leaving_at[101] == nil and said(r) ~= nil, said(r))
	tap(r, drawn(r, "dismiss", 101))
	check("one drawn for this need goes", count(r, "dismiss") == 1)
	r = fresh()
	R.select(r, 101)
	dismiss = drawn(r, "dismiss", 101)
	later(r, 101, function(a, list)
		a.title, a.seen, a.project_age = a.title .. "!", true, 1
		Model.by_pane(list.agents, 104).since += 9
	end)
	tap(r, dismiss)
	check("a change that is no new need does not hold it back", count(r, "dismiss") == 1, said(r))

	-- What it waits for, by the window's own rule.
	do
		local shown = { pane = 7, lane = "needs", state = "idle", since = 100.25, waits = { "a:1", "b,2" }, waits_at = 200 }
		local mark = Shown.need(shown)
		check("a mark holds no separator of a value", string.find(mark, "[,:=@]") == nil, mark)
		local function now(waits, at, change)
			local a = copy(shown)
			a.waits, a.waits_at = waits, at
			for k, v in change or {} do a[k] = v end
			return Shown.asks(mark, a)
		end
		check("the same waits are the same need", now({ "a:1", "b,2" }, 200))
		check("one more behind them too", now({ "a:1", "b,2", "c" }, 210))
		check("one over and another open is a new need", not now({ "b,2", "c" }, 210))
		check("an older feed tells nothing", now({ "c" }, 190))
		check("another state is another need", not now({ "a:1", "b,2" }, 200, { state = "waiting_input" }))
		local request = { state = "working", reason = { kind = "midturn", at = 300 } }
		local working = copy(shown)
		working.state, working.reason = "working", { kind = "midturn", at = 250 }
		mark = Shown.need(working)
		check("a newer request of the same turn is another need", not now({ "a:1", "b,2" }, 200, request))
		request.reason.at = 250
		check("the same request is not", now({ "a:1", "b,2" }, 200, request))
	end

	-- Dismiss all on a project card takes only the needs it was drawn for.
	r = fresh(function(list)
		local first = Model.by_pane(list.agents, 101)
		Model.by_pane(list.agents, 104).project = first.project
	end)
	local project = Model.by_pane(r.list.agents, 101).project
	local all = "p:" .. Shown.need(Model.by_pane(r.list.agents, 101)) .. "," .. Shown.need(Model.by_pane(r.list.agents, 104)) .. ":" .. project
	later(r, 104, function(a) a.since += 30 end)
	R.perform(r, "dismiss-all", all)
	check("Dismiss all leaves the card that asks anew", r.leaving_at[101] ~= nil and r.leaving_at[104] == nil)

	-- Snooze and Wake.
	local function warm(list)
		Model.by_pane(list.agents, 101).cache = { deadline = os.time() + 3000, ttl = 3600, tone = "warm" }
	end
	r = fresh(warm)
	R.select(r, 101)
	local snooze = drawn(r, "snooze", 101)
	check("a warm card draws Snooze", snooze ~= nil)
	later(r, 101, function(a) a.since += 30 end)
	tap(r, snooze)
	check("a Snooze drawn for an earlier need hides nothing", count(r, "dismiss") == 0 and said(r) ~= nil)
	tap(r, drawn(r, "snooze", 101))
	check("one drawn for this need goes", count(r, "dismiss") == 1)
	local function asleep(list)
		local a = Model.by_pane(list.agents, 101)
		a.lane, a.dismissed, a.snoozed, a.dismissed_at, a.snooze_group = "idle", true, true, os.time() - 60, "g1"
	end
	r = fresh(function(list) warm(list); asleep(list) end)
	r.ui.lane = "idle"
	R.select(r, 101)
	local wake = drawn(r, "wake", 101)
	check("a snoozed card's menu holds Wake", wake ~= nil)
	later(r, 101, function(a) a.dismissed_at, a.snooze_group = os.time(), "g2" end)
	tap(r, wake)
	check("a Wake drawn for an earlier snooze ends no later one", count(r, "dismiss") == 0 and said(r) ~= nil)
	tap(r, drawn(r, "wake", 101))
	check("one drawn for this snooze does", count(r, "dismiss") == 1)

	-- A warning: the first send of code asks for a second one.
	r = fresh()
	R.select(r, 101)
	type_in(r, 101, "!make clean")
	local send = drawn(r, "send", 101)
	tap(r, send)
	local draft = r.ui.drafts["101"]
	check("the first tap shows the warning", count(r, "send") == 0 and draft.armed ~= nil)
	tap(r, send)
	check("a second tap from before the warning does not run it", count(r, "send") == 0 and draft.armed ~= nil and draft.buf.text == "!make clean")
	local confirm = drawn(r, "send", 101)
	check("the button names the warning it shows", confirm ~= send)
	draft.armed.at = H.clock + 400 -- 100 ms before the tap that follows
	tap(r, confirm)
	check("nor does a finger that was down as the warning came", count(r, "send") == 0 and draft.armed ~= nil)
	tap(r, confirm)
	check("a tap on the warned button runs it", count(r, "send") == 1)

	-- An edit takes the warning back: the old button asks again.
	r = fresh()
	R.select(r, 101)
	type_in(r, 101, "!make clean")
	tap(r, drawn(r, "send", 101))
	confirm = drawn(r, "send", 101)
	type_in(r, 101, "!make all")
	r.ui.drafts["101"].armed = nil
	tap(r, confirm)
	check("a confirmation of the text before an edit asks for the new one", count(r, "send") == 0 and r.ui.drafts["101"].armed.text == "!make all")

	-- The keyboard confirms: ⌘⏎ twice.
	r = fresh()
	R.select(r, 101)
	r.ui.editing = 101
	type_in(r, 101, "!make clean")
	H.block.key(r, { name = "enter", meta = true }, H.cx)
	check("a key arms the warning", count(r, "send") == 0 and r.ui.drafts["101"].armed ~= nil)
	H.block.key(r, { name = "enter", meta = true }, H.cx)
	check("and the next key confirms it", count(r, "send") == 1)

	-- An ordinary reply needs one tap.
	r = fresh()
	R.select(r, 101)
	type_in(r, 101, "Go on")
	tap(r, drawn(r, "send", 101))
	check("a plain reply goes at one tap", count(r, "send") == 1)
end

return Cases
