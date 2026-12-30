--!nonstrict
-- The open card stays with the agent it shows while a crew forms around it
-- or ends; a card whose close went is out of the keys' order.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Model = require("../../lib/model")
local Links = require("../../lib/links")
local TextEdit = require("../../lib/textedit")
local Reply = require("../../lib/reply")
local sample = require("../samples/model")

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end
local function by(list, pane)
	for _, agent in list.agents do
		if agent.pane == pane then return agent end
	end
	return nil
end
-- A list where each `crews` worker reports to its lead.
local function make(crews, change)
	local list = copy(sample.list)
	list.at = os.time()
	for _, agent in list.agents do agent.omp_session = "s" .. agent.pane end
	for worker, lead in crews do
		local agent = by(list, worker)
		agent.reports_to = "parent"
		agent.lineage = { parent_session = "s" .. lead, at = 1 }
	end
	if change then change(list) end
	Links.project(list, {})
	return list
end
local function parked(pane)
	return function(list)
		local agent = by(list, pane)
		agent.state, agent.lane = "parked", "idle"
	end
end
local function gone(pane)
	return function(list)
		for i, agent in list.agents do
			if agent.pane == pane then table.remove(list.agents, i); break end
		end
	end
end

local function start(R, crews, pane, lane, typing, change)
	local r = R.init(H.cx, nil)
	r.ui.view, r.ui.lane = "agents", lane
	R.adopt(r, make(crews, change), os.time())
	R.perform(r, "head", tostring(pane), nil, nil)
	if typing then
		local d = Reply.draft(r.ui, Model.by_pane(r.list.agents, pane), os.time())
		TextEdit.set(d.buf, "half a repl")
		d.buf.cursor = 4
		r.ui.editing = pane
	end
	return r
end
local function step(R, r, crews, change)
	H.clock += 12000
	R.adopt(r, make(crews, change), os.time())
	R.ctx(r)
end
local function state(r)
	local ui = r.ui
	local d = ui.drafts[tostring(ui.editing or 0)]
	return `lane={ui.lane} open={ui.open} shows={C.open_pane(ui)} editing={ui.editing} text={d and d.buf.text}@{d and d.buf.cursor}`
end
-- The last field the roster gave the keys to, once every timer has run.
local function focused()
	for _ = 1, 20 do
		local due = H.timers
		H.timers = {}
		local ran = false
		for _, timer in due do
			if timer.ms < 1000 then
				ran = true
				timer.fn()
			else
				table.insert(H.timers, timer)
			end
		end
		if not ran then break end
	end
	local last = nil
	for _, ops in H.frames do
		for _, op in ops do
			if op[1] == "focus" then last = op[2] end
		end
	end
	return last
end
local function revealed()
	local out = {}
	for _, ops in H.frames do
		for _, op in ops do
			if op[1] == "reveal" then table.insert(out, op[2]) end
		end
	end
	return out
end
local function check(name, r, want)
	local got = state(r)
	assert(got == want, `{name}: {got} (want {want})`)
	print("ok crew follow: " .. name)
end

return { run = function(R)
	-- The open agent becomes a member of a crew: the crew's card opens on it.
	for _, case in {
		{ w = 101, lead = 105, lane = "needs", to = "needs" },
		{ w = 101, lead = 108, lane = "needs", to = "needs" },
		{ w = 101, lead = 102, lane = "needs", to = "needs" },
		{ w = 104, lead = 108, lane = "needs", to = "needs" },
		{ w = 106, lead = 105, lane = "working", to = "working" },
		{ w = 106, lead = 102, lane = "working", to = "needs" },
	} do
		for _, typing in { false, true } do
			local r = start(R, {}, case.w, case.lane, typing)
			focused()
			table.clear(H.frames)
			step(R, r, { [case.w] = case.lead })
			if typing then
				local field = C.path_card(case.to, case.lead) .. ".reply.editor"
				local got = focused()
				assert(got == field, `the keys stay in the field: {got} (want {field})`)
				local reveals = revealed()
				assert(reveals[#reveals] == field, `the field is revealed last: {reveals[#reveals]} (want {field})`)
			end
			check(`{case.w} joins {case.lead}{typing and " while typing" or ""}`, r,
				`lane={case.to} open={case.lead} shows={case.w} `
					.. (typing and `editing={case.w} text=half a repl@4` or "editing=nil text=nil@nil"))
		end
	end

	-- A move your own act caused hands on to the nearest card, unless you type.
	for _, typing in { false, true } do
		local r = start(R, {}, 101, "needs", typing)
		r.acted_at[101] = { lane = "needs", till = math.huge }
		step(R, r, { [101] = 105 })
		check(`your act, then 101 joins{typing and " while typing" or ""}`, r,
			typing and "lane=needs open=105 shows=101 editing=101 text=half a repl@4"
				or "lane=needs open=104 shows=104 editing=nil text=nil@nil")
	end

	-- Two crews become one: the lead you read joins another lead.
	local r = start(R, { [101] = 105, [106] = 108 }, 105, "needs", false)
	R.perform(r, "crew-pick", "105:105", nil, nil)
	step(R, r, { [101] = 105, [106] = 108, [105] = 108 })
	check("a crew joins another crew", r, "lane=needs open=108 shows=105 editing=nil text=nil@nil")

	-- The crew ends, or the shown member leaves it: the card of its own opens.
	local ends = {
		{ name = "the lead hibernates", change = parked(108), after = {} },
		{ name = "the lead exits", change = gone(108), after = {} },
		{ name = "the member leaves", after = {} },
		{ name = "the member moves to another lead", after = { [101] = 105 }, to = 105 },
	}
	for _, case in ends do
		for _, typing in { false, true } do
			for _, picked in { false, true } do
				local r = start(R, { [101] = 108 }, 108, "needs", false)
				if picked then
					R.perform(r, "crew-pick", "108:101", nil, nil)
				end
				if typing then
					R.perform(r, "reply", "101", nil, nil)
					local d = r.ui.drafts["101"]
					TextEdit.set(d.buf, "half a repl")
					d.buf.cursor = 4
				end
				focused()
				table.clear(H.frames)
				step(R, r, case.after, case.change)
				local card = case.to or 101
				local name = `{case.name}{typing and " while typing" or ""}{picked and ", tab picked" or ""}`
				check(name, r, `lane=needs open={card} shows=101 `
					.. (typing and "editing=101 text=half a repl@4" or "editing=nil text=nil@nil"))
				if typing then
					local field = C.path_card("needs", card) .. ".reply.editor"
					local got = focused()
					assert(got == field, name .. `: the keys stay in the field: {got} (want {field})`)
				end
			end
		end
	end

	-- A working lead: the card leaves with the member, not with the lead.
	r = start(R, { [101] = 105 }, 105, "needs", false)
	step(R, r, {})
	check("a crew with a working lead ends", r, "lane=needs open=101 shows=101 editing=nil text=nil@nil")

	-- The lead is on the tab you read: the card stays with the lead.
	r = start(R, { [101] = 105 }, 105, "needs", false)
	R.perform(r, "crew-pick", "105:105", nil, nil)
	step(R, r, {})
	check("a crew ends on the lead's tab", r, "lane=working open=105 shows=105 editing=nil text=nil@nil")

	-- Your close of the lead ends the crew: on to the nearest card.
	r = start(R, { [101] = 108 }, 108, "needs", false)
	r.acted_at[108] = { lane = "needs", till = math.huge }
	step(R, r, {}, gone(108))
	check("your close ends the crew", r, "lane=needs open=104 shows=104 editing=nil text=nil@nil")

	-- A sphere filter hides the lead: the member's own card opens.
	local function spheres(list)
		list.focus = { mode = "Work", view = { "dev" }, mapped = { "dev" } }
		for _, agent in list.agents do agent.spheres = { "dev" } end
		list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","modes":["Work"]},{"name":"pim","modes":["Personal"]}]}'
	end
	local function lead_hidden(list)
		spheres(list)
		by(list, 108).spheres = { "pim" }
	end
	r = start(R, { [101] = 108 }, 108, "needs", false, spheres)
	step(R, r, { [101] = 108 }, lead_hidden)
	check("a filter hides the lead", r, "lane=needs open=101 shows=101 editing=nil text=nil@nil")
	r = start(R, { [101] = 108 }, 108, "needs", false, spheres)
	R.perform(r, "reply", "101", nil, nil)
	step(R, r, { [101] = 108 }, lead_hidden)
	check("your reply keeps the hidden lead's crew", r, "lane=needs open=108 shows=101 editing=101 text=@0")

	-- The raw crew needs you, but its only visible member is the idle lead.
	do
		local Fake = require("./fake_ui")
		local crews = { [101] = 108 }
		local function worker_hidden(list)
			spheres(list)
			by(list, 101).spheres = { "pim" }
		end
		local lead = start(R, crews, 108, "needs", false, worker_hidden)
		assert(by(lead.list, 108).lane == "needs" and by(R.ctx(lead).list, 108).lane == "idle")
		local path = C.path_card("idle", 108)
		-- A resize before the first draw uses that draw's placement.
		table.clear(H.frames)
		H.block.resize(lead, H.cx.cols, H.cx.rows, H.cx)
		H.block.view(lead, H.cx)
		local paths = revealed()
		assert(#paths == 1 and paths[1] == path, "resize keeps the pending Idle placement")
		-- Once the card has drawn, a resize queues its own recovery.
		H.block.resize(lead, H.cx.cols, H.cx.rows, H.cx)
		local reveal = lead.frame.reveals[1]
		assert(reveal and reveal.path == path and reveal.align == "start", "resize places the visible Idle card")
		H.block.key(lead, { name = "m", text = "m" }, H.cx)
		local view = H.block.view(lead, H.cx)
		local menu = Fake.by_key(view.layer, "kmenu")
		local header = Fake.by_key(Fake.by_key(view.main, "a108"), "main")
		assert(menu and menu.p.anchor.node == path .. ".main" and menu.p.anchor.node == Fake.event_id(view.main, header, "main"),
			"m anchors to the visible Idle lead's header")
		local saved = H.block.save(lead)
		local back = R.init(H.cx, saved)
		R.adopt(back, make(crews, worker_hidden), os.time())
		check("a reload keeps the lead open in the shown spheres", back, "lane=idle open=108 shows=108 editing=nil text=nil@nil")
		assert(back.ui.cursor.idle == 108 and back.ui.cursor.needs ~= 108, "only Idle selects the lead")
		step(R, back, crews, function(list)
			worker_hidden(list)
			local agent = by(list, 108)
			agent.lane, agent.state = "working", "working"
		end)
		check("the lead follows its visible lane while the hidden worker still waits", back,
			"lane=working open=108 shows=108 editing=nil text=nil@nil")
	end

	-- A sent close: its card is not drawn until the list drops the agent, so
	-- `j` steps past it; it is back in the order once the card shows again.
	local Close = require("../../lib/close_undo")
	r = start(R, {}, 101, "needs", false)
	table.clear(H.timers)
	R.perform(r, "sheet-close", "104", nil, nil)
	H.clock += Close.MS
	for _, timer in table.clone(H.timers) do
		if timer.ms == Close.MS then timer.fn() end
	end
	local order = table.concat(r.order.needs, ",")
	assert(order == "102,101,103", `a sent close is out of the order: {order}`)
	R.perform(r, "step-card", nil, 1, nil)
	assert(r.ui.open == 103, `j steps past the sent close: {r.ui.open}`)
	R.absorb(r, r.outbox[#r.outbox].id, { status = "done", at = os.time() })
	H.clock += Close.SENT_MS
	for _, timer in table.clone(H.timers) do
		if timer.ms == Close.SENT_MS + 50 then timer.fn() end
	end
	order = table.concat(r.order.needs, ",")
	assert(order == "102,101,104,103", `a card that shows again is in the order: {order}`)
	print("ok crew follow: a sent close is out of the keys' order")

	-- The window refused a sent close: its card and its place in the order are back.
	r = start(R, {}, 101, "needs", false)
	table.clear(H.timers)
	R.perform(r, "sheet-close", "104", nil, nil)
	H.clock += Close.MS
	for _, timer in table.clone(H.timers) do
		if timer.ms == Close.MS then timer.fn() end
	end
	local record = r.outbox[#r.outbox]
	R.absorb(r, record.id, { id = record.id, status = "refused", at = os.time() })
	order = table.concat(r.order.needs, ",")
	assert(order == "102,101,104,103", `a refused close is in the order again: {order}`)
	print("ok crew follow: a refused close is in the keys' order again")

	-- The close of a crew's last worker ends the crew at once, not when the
	-- list drops the worker: the lead has a card of its own, in its own lane.
	do
		local Fake = require("./fake_ui")
		local Crew = require("../../lib/v_crew")
		local function commit()
			H.clock += Close.MS
			for _, timer in table.clone(H.timers) do
				if timer.ms == Close.MS then timer.fn() end
			end
		end
		-- Moves the clock on by `ms`, and runs each timer when it is due.
		local function run(ms)
			local target = H.clock + ms
			while true do
				local next_at = nil
				for i, timer in H.timers do
					timer.due = timer.due or H.clock + timer.ms
					if timer.due <= target and (next_at == nil or timer.due < H.timers[next_at].due) then next_at = i end
				end
				if next_at == nil then break end
				local timer = table.remove(H.timers, next_at)
				H.clock = math.max(H.clock, timer.due)
				timer.fn()
			end
			H.clock = target
		end
		local function answer(r, pane, status)
			for _, record in table.clone(r.outbox) do
				if record.pane == pane and record.act == "close" then R.absorb(r, record.id, { id = record.id, status = status, at = os.time() }) end
			end
		end
		-- What the lead 105 or 108 shows now: a crew's card or its own, and its lane.
		local function drawn(r, lead, want)
			local main = H.block.view(r, H.cx).main
			local card = Fake.by_key(main, "a" .. lead)
			local crew = Crew.find(R.ctx(r).list, lead) ~= nil
			local lanes = {}
			for _, lane in C.LANES do
				if table.find(r.order[lane], lead) ~= nil then table.insert(lanes, lane) end
			end
			local got = `{if crew then "crew" else "own"} {if Fake.has_class(card, "ar-crew") then "crew" else "own"} {if Fake.by_key(card, "crew-tabs") ~= nil then "tabs" else "no tabs"} {table.concat(lanes, ",")}`
			assert(got == want, `{got} (want {want})`)
		end
		local function idle_worker(list)
			local agent = by(list, 106)
			agent.state, agent.lane, agent.tool, agent.step = "idle", "idle", nil, nil
		end
		local function last_out(r)
			return r.outbox[#r.outbox]
		end

		-- The lead's lane is its crew's: the open card stays and draws the lead.
		r = start(R, { [106] = 105 }, 105, "working", false, idle_worker)
		drawn(r, 105, "crew crew tabs working")
		table.clear(H.timers)
		R.perform(r, "sheet-close", "106", nil, nil)
		check("the close of the last worker keeps the lead open", r, "lane=working open=105 shows=105 editing=nil text=nil@nil")
		drawn(r, 105, "own own no tabs working")
		step(R, r, { [106] = 105 }, idle_worker)
		drawn(r, 105, "own own no tabs working")
		R.perform(r, "close-undo", nil, nil, nil)
		check("its undo opens the worker's tab again", r, "lane=working open=105 shows=106 editing=nil text=nil@nil")
		drawn(r, 105, "crew crew tabs working")
		R.perform(r, "sheet-close", "106", nil, nil)
		commit()
		assert(last_out(r).act == "close" and last_out(r).pane == 106, "the close goes at the clock's end")
		drawn(r, 105, "own own no tabs working")
		R.absorb(r, last_out(r).id, { status = "done", at = os.time() })
		drawn(r, 105, "own own no tabs working")
		step(R, r, {}, gone(106))
		check("the list drops the worker: nothing moves", r, "lane=working open=105 shows=105 editing=nil text=nil@nil")
		drawn(r, 105, "own own no tabs working")
		print("ok crew follow: the last worker's close ends the crew at once")

		-- The worker held the crew in Needs you: the lead goes to its own lane
		-- and the open card hands on, as after a sent close; undo brings both back.
		r = start(R, { [101] = 108 }, 108, "needs", false)
		drawn(r, 108, "crew crew tabs needs")
		table.clear(H.timers)
		table.clear(r.arrived_at)
		R.perform(r, "sheet-close", "101", nil, nil)
		drawn(r, 108, "own own no tabs idle")
		assert(r.ui.lane == "needs" and r.ui.open ~= 108 and table.find(r.order.needs, r.ui.open) ~= nil, `the open card hands on: {state(r)}`)
		assert(r.ui.cursor.idle == 108 and next(r.acted_at) == nil, "the idle lane's cursor is on the lead, and no act waits for a move")
		local open = r.ui.open
		step(R, r, { [101] = 108 })
		assert(r.ui.open == open and next(r.arrived_at) == nil, "a new list in the undo time moves and lights nothing")
		drawn(r, 108, "own own no tabs idle")
		R.perform(r, "close-undo", nil, nil, nil)
		check("its undo opens the crew in its lane", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")
		drawn(r, 108, "crew crew tabs needs")

		-- Refused: the crew comes back, and the card you are on stays open.
		R.perform(r, "sheet-close", "101", nil, nil)
		commit()
		R.absorb(r, last_out(r).id, { id = last_out(r).id, status = "refused", at = os.time() })
		drawn(r, 108, "crew crew no tabs needs")
		assert(r.ui.lane == "needs" and r.ui.open == open, `a refused close opens nothing: {state(r)}`)
		print("ok crew follow: a refused close of the last worker brings the crew back")

		-- Done, but the list still holds the worker: the crew comes back in time.
		r = start(R, { [101] = 108 }, 108, "needs", false)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "101", nil, nil)
		commit()
		R.absorb(r, last_out(r).id, { status = "done", at = os.time() })
		H.clock += Close.SENT_MS
		for _, timer in table.clone(H.timers) do
			if timer.ms == Close.SENT_MS + 50 then timer.fn() end
		end
		drawn(r, 108, "crew crew no tabs needs")
		print("ok crew follow: a last worker that stays listed brings the crew back")

		-- The lead closed in its own lane during the undo time: that lane's next
		-- card opens, not one of the lane its crew stood in.
		r = start(R, { [101] = 108 }, 108, "needs", false)
		R.perform(r, "sheet-close", "101", nil, nil)
		R.perform(r, "head", "108", nil, nil)
		assert(r.ui.lane == "idle" and r.ui.open == 108, `the lead opens in Idle: {state(r)}`)
		R.perform(r, "sheet-close", "108", nil, nil)
		if r.ui.sheet ~= nil then R.perform(r, "sheet-confirm", nil, nil, nil) end
		assert(r.ui.lane == "idle" and r.ui.open ~= 108 and table.find(r.order.idle, r.ui.open) ~= nil, `the close hands on in Idle: {state(r)}`)
		print("ok crew follow: a lead left alone hands on in its own lane")

		-- A refusal keeps the lead's field that you type in.
		r = start(R, { [106] = 105 }, 105, "working", false, idle_worker)
		R.perform(r, "crew-pick", "105:106", nil, nil)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "106", nil, nil)
		R.perform(r, "reply", "105", nil, nil)
		TextEdit.set(r.ui.drafts["105"].buf, "half")
		commit()
		R.absorb(r, last_out(r).id, { id = last_out(r).id, status = "refused", at = os.time() })
		R.ctx(r)
		check("a refused close keeps the lead's open field", r, "lane=working open=105 shows=105 editing=105 text=half@4")

		-- Two closes on one clock: the crew whose close ended comes back while
		-- the other close still waits for its answer.
		r = start(R, { [101] = 108 }, 108, "needs", false)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "101", nil, nil)
		R.perform(r, "sheet-close", "104", nil, nil)
		run(Close.MS)
		answer(r, 101, "done")
		run(Close.SENT_MS + 50)
		assert(Close.view(r)[104] ~= nil and Close.view(r)[101] == nil, "only the unanswered close is hidden")
		assert(Crew.find(R.ctx(r).list, 108) ~= nil, "the crew is back")
		answer(r, 104, "done")
		run(Close.SENT_MS + 50)
		assert(table.find(r.order.needs, 104) ~= nil and Close.view(r) == nil, "the other card shows again in its turn")
		print("ok crew follow: a crew comes back while another close waits")

		-- A draw before a late answer moves the mark on: the crew is back when
		-- that mark ends, not a whole wait later.
		r = start(R, { [101] = 108 }, 108, "needs", false)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "101", nil, nil)
		run(Close.MS)
		run(11000)
		R.ctx(r)
		answer(r, 101, "done")
		local mark = r.close_undo.sent[101]
		run(mark - 1 - H.clock)
		assert(Crew.find(R.ctx(r).list, 108) == nil, "the crew is out while the mark holds")
		run(51)
		assert(Crew.find(R.ctx(r).list, 108) ~= nil, "the crew is back when the mark ends")
		print("ok crew follow: a late answer brings the crew back on time")

		-- The lead you opened in its own lane keeps its card open through what
		-- follows: its worker's close moves it no more. A crew that comes back
		-- shows the worker that needs you, as any crew does.
		local OwnMoves = require("../../lib/own_moves")
		local function lead_open()
			r = start(R, { [101] = 108 }, 108, "needs", false)
			table.clear(H.timers)
			R.perform(r, "sheet-close", "101", nil, nil)
			R.perform(r, "head", "108", nil, nil)
			run(Close.MS)
			answer(r, 101, "done")
		end
		lead_open()
		run(Close.SENT_MS + 50)
		R.ctx(r)
		check("a crew that comes back keeps its card open", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")
		lead_open()
		OwnMoves.note(r.acted_at, { 108 }, r.list, R.ctx(r).list, H.clock, true)
		run(Close.SENT_MS + 50)
		R.ctx(r)
		check("also after a jump to the lead's pane", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")
		lead_open()
		step(R, r, { [101] = 108, [104] = 108 })
		check("a new worker of the lead keeps the card open", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")
		lead_open()
		step(R, r, {}, gone(101))
		step(R, r, {}, function(list)
			gone(101)(list)
			local agent = by(list, 108)
			agent.lane, agent.state = "working", "working"
		end)
		check("a lead that starts by itself takes its open card along", r, "lane=working open=108 shows=108 editing=nil text=nil@nil")

		-- Your act on the lead after the close still counts once the crew is
		-- back: the crew that it moves leaves the open card in its old lane.
		lead_open()
		OwnMoves.note(r.acted_at, { 108 }, r.list, R.ctx(r).list, H.clock)
		run(Close.SENT_MS + 50)
		R.ctx(r)
		assert(r.ui.lane == "needs" and r.ui.open == 108, `the crew is back: {state(r)}`)
		step(R, r, { [101] = 108 }, function(list)
			local lead, worker = by(list, 108), by(list, 101)
			lead.lane, lead.state = "working", "working"
			worker.lane, worker.state = "idle", "idle"
		end)
		assert(r.ui.lane == "needs" and r.ui.open ~= 108 and table.find(r.order.needs, r.ui.open) ~= nil, `your act hands the open card on: {state(r)}`)
		print("ok crew follow: your act on the lead counts after its crew came back")

		-- The worker's tab that you picked is back when its close is refused, or
		-- when it starts to work before the undo time ends.
		r = start(R, { [106] = 105 }, 105, "working", false, idle_worker)
		R.perform(r, "crew-pick", "105:106", nil, nil)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "106", nil, nil)
		run(Close.MS)
		answer(r, 106, "refused")
		R.ctx(r)
		check("a refused close brings the picked worker's tab back", r, "lane=working open=105 shows=106 editing=nil text=nil@nil")
		R.perform(r, "sheet-close", "106", nil, nil)
		step(R, r, { [106] = 105 })
		run(Close.MS)
		R.ctx(r)
		check("a worker that starts in the undo time is back on its tab", r, "lane=working open=105 shows=106 editing=nil text=nil@nil")

		-- The lead's tab that you picked stays picked when the close is refused.
		local function lead_needs(list)
			by(list, 108).lane = "needs"
		end
		r = start(R, { [101] = 108 }, 108, "needs", false, lead_needs)
		R.perform(r, "crew-pick", "108:108", nil, nil)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "101", nil, nil)
		run(Close.MS)
		answer(r, 101, "refused")
		R.ctx(r)
		check("a refused close keeps the lead's picked tab", r, "lane=needs open=108 shows=108 editing=nil text=nil@nil")

		-- Find that matches only the lead stays through an undo.
		local Search = require("../../lib/search")
		local function zebra(list)
			by(list, 108).title = "zebra"
		end
		r = start(R, { [101] = 108 }, 108, "needs", false, zebra)
		r.ui.search_open = true
		TextEdit.set(Search.buffer(r.ui), "zebra")
		step(R, r, { [101] = 108 }, zebra)
		assert(r.filtered ~= nil and Model.by_pane(r.filtered.list.agents, 101) ~= nil, "Find shows the lead's whole crew")
		R.perform(r, "sheet-close", "101", nil, nil)
		R.perform(r, "close-undo", nil, nil, nil)
		assert(Search.buffer(r.ui).text == "zebra", "the undo keeps Find")
		check("an undo under Find opens the worker's tab", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")

		-- A confirmed close that changes the lead's lane hands the open card on.
		r = start(R, { [106] = 108 }, 108, "working", false)
		R.perform(r, "sheet-close", "106", nil, nil)
		R.perform(r, "sheet-confirm", nil, nil, nil)
		drawn(r, 108, "own own no tabs idle")
		assert(r.ui.lane == "working" and r.ui.open ~= 108 and table.find(r.order.working, r.ui.open) ~= nil, `a confirmed close hands on: {state(r)}`)
		print("ok crew follow: a confirmed close hands on in its lane")

		-- A held worker chosen on purpose is taken back, with its crew.
		r = start(R, { [101] = 108 }, 108, "needs", false)
		R.perform(r, "sheet-close", "101", nil, nil)
		R.select(r, 101, "start")
		check("a held last worker that you select comes back in its crew", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")

		-- Another worker stays: so does the crew.
		r = start(R, { [101] = 108, [104] = 108 }, 108, "needs", false)
		R.perform(r, "sheet-close", "101", nil, nil)
		drawn(r, 108, "crew crew tabs needs")
		R.perform(r, "sheet-close", "104", nil, nil)
		drawn(r, 108, "own own no tabs idle")
		R.perform(r, "close-undo", nil, nil, nil)
		check("one undo brings back the crew with that worker", r, "lane=needs open=108 shows=104 editing=nil text=nil@nil")

		-- A worker that works closes through the sheet: its tab goes at the
		-- confirm, and a refusal brings it back.
		r = start(R, { [106] = 105 }, 105, "working", false)
		table.clear(H.timers)
		R.perform(r, "sheet-close", "106", nil, nil)
		assert(r.ui.sheet ~= nil and r.ui.sheet.kind == "close", "a working worker's close asks first")
		drawn(r, 105, "crew crew tabs working")
		R.perform(r, "sheet-confirm", nil, nil, nil)
		assert(r.ui.sheet == nil and last_out(r).act == "close" and last_out(r).pane == 106, "the confirm sends the close")
		drawn(r, 105, "own own no tabs working")
		R.absorb(r, last_out(r).id, { id = last_out(r).id, status = "refused", at = os.time() })
		drawn(r, 105, "crew crew tabs working")
		print("ok crew follow: a confirmed close of the last worker ends the crew at once")

		-- The same under a Focus, which builds its crews again.
		r = start(R, { [101] = 108 }, 108, "needs", false, spheres)
		R.perform(r, "sheet-close", "101", nil, nil)
		assert(r.focus_view ~= nil, "a Focus is on")
		drawn(r, 108, "own own no tabs idle")
		R.perform(r, "close-undo", nil, nil, nil)
		drawn(r, 108, "crew crew tabs needs")
		print("ok crew follow: the last worker's close ends the crew under a Focus too")
	end

	-- The tab the card followed to holds while the card is open, no longer.
	r = start(R, {}, 101, "needs", false)
	step(R, r, { [101] = 105 })
	R.perform(r, "head", "103", nil, nil)
	R.ctx(r)
	local function works(list)
		local agent = by(list, 101)
		agent.state, agent.lane, agent.reason = "working", "working", nil
	end
	step(R, r, { [101] = 105, [104] = 105 }, works)
	R.perform(r, "head", "105", nil, nil)
	check("the followed tab goes with the card", r, "lane=needs open=105 shows=104 editing=nil text=nil@nil")

	-- The tap guard holds a working lead back: the member that joins it stays
	-- where it was, and the card follows once, on the still lane.
	local Arrival = require("../../lib/arrival")
	r = start(R, {}, 101, "needs", false)
	H.clock += 12000
	Arrival.touch(r)
	local joined = make({ [101] = 105 })
	local held = Arrival.hold(r, joined, "a")
	R.adopt(r, held, os.time())
	R.ctx(r)
	check("a held lead holds the member that joins it", r, "lane=needs open=101 shows=101 editing=nil text=nil@nil")
	H.clock += 2000
	R.adopt(r, Arrival.hold(r, joined, "a"), os.time())
	R.ctx(r)
	check("and the card follows on the still lane", r, "lane=needs open=105 shows=101 editing=nil text=nil@nil")

	-- A dismissed agent you read in Idle keeps its card when it joins a crew.
	local function dismissed(list)
		local agent = by(list, 101)
		agent.state, agent.lane, agent.dismissed, agent.reason = "idle", "idle", true, nil
	end
	r = start(R, {}, 101, "idle", false, dismissed)
	step(R, r, { [101] = 108 }, dismissed)
	check("a dismissed agent joins a crew", r, "lane=idle open=108 shows=101 editing=nil text=nil@nil")

	-- The sent close's time rebuilds the keys' order and moves nothing.
	for _, case in { { name = "dropped", change = gone(104) }, { name = "still listed" } } do
		r = start(R, {}, 101, "needs", false)
		focused()
		table.clear(H.timers)
		R.perform(r, "sheet-close", "104", nil, nil)
		H.clock += Close.MS
		for _, timer in table.clone(H.timers) do
			if timer.ms == Close.MS then timer.fn() end
		end
		R.absorb(r, r.outbox[#r.outbox].id, { status = "done", at = os.time() })
		if case.change then step(R, r, {}, case.change) end
		focused()
		table.clear(H.frames)
		H.clock += Close.SENT_MS
		for _, timer in table.clone(H.timers) do
			if timer.ms == Close.SENT_MS + 50 then timer.fn() end
		end
		focused()
		assert(#revealed() == 0, `the close's time scrolls nothing ({case.name}): {table.concat(revealed(), " ")}`)
		print("ok crew follow: the sent close's time scrolls nothing, " .. case.name)
	end

	-- The tap guard lets through a member that comes from another crew, and a
	-- lead that had a crew already: no half of a crew is drawn.
	for _, case in {
		{ name = "a member moves to a held lead", was = { [101] = 108 }, now = { [101] = 105 }, open = 108, lane = "needs", card = 105 },
		{ name = "its old lead exits", was = { [101] = 108 }, now = { [101] = 105 }, open = 108, lane = "needs", card = 105, change = gone(108) },
		{ name = "a lead with a crew takes a member", was = { [106] = 105 }, now = { [106] = 105, [101] = 105 }, open = 101, lane = "needs", card = 105 },
	} do
		r = start(R, case.was, case.open, case.lane, false)
		H.clock += 12000
		R.ctx(r)
		Arrival.touch(r)
		local list = make(case.now, case.change)
		R.adopt(r, Arrival.hold(r, list, case.name) or list, os.time())
		R.ctx(r)
		check(case.name, r, `lane=needs open={case.card} shows=101 editing=nil text=nil@nil`)
	end

	-- A lead that needs you is held also when it takes a worker that was in no
	-- needs-you lane: the next key would act on its card, unread.
	local function asks(list)
		local lead = by(list, 105)
		lead.state, lead.lane, lead.reason = "idle", "needs", { kind = "done", source = "signal" }
	end
	r = start(R, { [106] = 105 }, 103, "needs", false)
	H.clock += 12000
	R.ctx(r)
	Arrival.touch(r)
	local _, kept = Arrival.hold(r, make({ [106] = 105, [107] = 105 }, asks), "worker")
	assert(kept == true, "a lead that takes a worker is held")
	print("ok crew follow: a lead that takes a worker is held")

	-- Stop following Focus brings back spheres that hide the lead.
	local function focus(mode, view)
		return function(list)
			list.focus = { mode = mode, view = view, mapped = view }
			for _, agent in list.agents do agent.spheres = { "dev" } end
			by(list, 108).spheres = { "pim" }
			list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","modes":["Work","Both"]},{"name":"pim","modes":["Personal","Both"]}]}'
		end
	end
	local before = H.values.settings
	H.values.settings = {}
	r = R.init(H.cx, nil)
	r.ui.view, r.ui.lane = "agents", "needs"
	R.adopt(r, make({ [101] = 108 }, focus("Personal", { "pim" })), os.time())
	R.perform(r, "focus-sphere", "dev", nil, nil)
	R.perform(r, "focus-sphere", "pim", nil, nil)
	step(R, r, { [101] = 108 }, focus("Both", { "dev", "pim" }))
	assert(r.focus_ended ~= nil, "the Focus change ended the choice")
	R.perform(r, "head", "108", nil, nil)
	R.perform(r, "crew-pick", "108:101", nil, nil)
	R.ctx(r)
	check("a crew card in both spheres", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")
	R.perform(r, "focus-stop", nil, nil, nil)
	R.ctx(r)
	check("Stop following Focus hides the lead: the card stays with its member", r, "lane=needs open=101 shows=101 editing=nil text=nil@nil")
	H.values.settings = before

	-- Hyper+A for the lead of the card you follow shows the lead.
	local Queue = require("../../lib/queue_open")
	r = start(R, {}, 101, "needs", false)
	step(R, r, { [101] = 105 })
	local jumped = nil
	Queue.reset()
	Queue.wire({ rosters = { [1] = r }, get = function() return nil end, set = function() end,
		perform = function(x, act, value) R.perform(x, act, value, nil, nil) end, notice = function() end,
		busy = function() return false end, jump = function(_, pane) jumped = pane end, now = function() return os.time() end })
	r.queue_latest = { pane = 105, at = 5, time = os.time() }
	Queue.consume()
	assert(jumped == nil, `no jump to the pane: {jumped}`)
	check("Hyper+A shows the lead of a followed card", r, "lane=needs open=105 shows=105 editing=nil text=nil@nil")

	-- The followed tab goes to the new pane of its agent or its lead.
	for _, case in { { old = 104, open = 105, shows = 204 }, { old = 105, open = 205, shows = 104 } } do
		r = start(R, {}, 104, "needs", false)
		step(R, r, { [104] = 105, [101] = 105 })
		for _, pane in { 104, 105 } do
			local draft = Reply.draft(r.ui, Model.by_pane(r.list.agents, pane), os.time())
			TextEdit.set(draft.buf, "half")
		end
		local list = make({ [104] = 105, [101] = 105 }, function(l) by(l, case.old).pane = case.old + 100 end)
		local carry = Reply.carry
		Reply.carry = function(ui, li, _, cold) return carry(ui, li, { [case.old] = case.old + 100 }, cold) end
		H.clock += 12000
		R.adopt(r, list, os.time())
		Reply.carry = carry
		R.ctx(r)
		check(`the followed tab goes to pane {case.old + 100}`, r,
			`lane=needs open={case.open} shows={case.shows} editing=nil text=nil@nil`)
	end

	-- A card opened in the Projects view is an ordinary card back in Agents:
	-- it goes along with its agent, also from a saved state.
	local function working(pane)
		return function(list)
			local agent = by(list, pane)
			agent.state, agent.lane, agent.reason, agent.dialog = "working", "working", nil, nil
		end
	end
	r = start(R, {}, 104, "needs", false)
	R.perform(r, "view-projects", nil, nil, nil)
	R.perform(r, "head", "101", nil, nil)
	R.perform(r, "view-agents", nil, nil, nil)
	step(R, r, {}, working(101))
	check("a card opened in Projects goes along in Agents", r, "lane=working open=101 shows=101 editing=nil text=nil@nil")
	local Saved = require("../../lib/view_state")
	r = start(R, {}, 101, "needs", false)
	r.ui.open_in_projects = true
	local old = Saved.dump(r.ui)
	local back = R.init(H.cx, nil)
	back.ui.view, back.ui.lane = "agents", "needs"
	back.view_state = Saved.restore(old, back.ui)
	R.adopt(back, make({}), os.time())
	step(R, back, {}, working(101))
	check("a reload in Agents drops the Projects open mark", back, "lane=working open=101 shows=101 editing=nil text=nil@nil")

	-- A member opened in the Projects view is its crew's card, on its tab, in
	-- the Agents view.
	r = start(R, { [101] = 108 }, 104, "needs", false)
	R.perform(r, "view-projects", nil, nil, nil)
	R.perform(r, "head", "101", nil, nil)
	R.perform(r, "view-agents", nil, nil, nil)
	R.ctx(r)
	check("a member opened in Projects opens its crew card", r, "lane=needs open=108 shows=101 editing=nil text=nil@nil")
	assert(r.ui.cursor.needs == 108, `the cursor is on the crew card: {r.ui.cursor.needs}`)

	-- The open card keeps the keys: its lane shows after the Projects view,
	-- also when the cursor there was on an agent of another lane.
	r = start(R, {}, 101, "needs", false)
	R.perform(r, "view-projects", nil, nil, nil)
	r.ui.cursor.projects = 106
	R.perform(r, "view-agents", nil, nil, nil)
	check("the open card's lane shows after Projects", r, "lane=needs open=101 shows=101 editing=nil text=nil@nil")

	-- A visit to Projects with no line selected changes no tab: not of the
	-- open card, not of a closed one.
	r = start(R, { [101] = 106, [103] = 106 }, 106, "needs", false)
	r.ui.layer_views = { agents = { row = { "needs" } } }
	R.perform(r, "crew-pick", "106:103", nil, nil)
	R.perform(r, "view-projects", nil, nil, nil)
	R.perform(r, "view-agents", nil, nil, nil)
	check("a visit to Projects keeps the tab", r, "lane=needs open=106 shows=103 editing=nil text=nil@nil")
	r = start(R, { [101] = 108, [103] = 108 }, 106, "working", false)
	r.ui.layer_views = { agents = { row = { "needs" } } }
	R.perform(r, "view-projects", nil, nil, nil)
	R.perform(r, "view-agents", nil, nil, nil)
	assert((r.ui.crew_pick or {})[108] == nil, "a closed crew gets no tab pick")

	-- A card that a sphere hid keeps the lane and the cursor on it.
	local function sphere(hidden)
		return function(list)
			list.focus = { mode = "Work", view = { "dev" }, mapped = { "dev" } }
			for _, agent in list.agents do agent.spheres = if agent.pane == hidden then { "pim" } else { "dev" } end
			list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","modes":["Work"]},{"name":"pim","modes":["Personal"]}]}'
		end
	end
	r = start(R, {}, 103, "needs", false, sphere(nil))
	R.perform(r, "view-projects", nil, nil, nil)
	R.perform(r, "head", "106", nil, nil)
	step(R, r, {}, sphere(106))
	R.perform(r, "view-agents", nil, nil, nil)
	check("a hidden card stays the selection", r, "lane=working open=106 shows=106 editing=nil text=nil@nil")
	assert(r.ui.cursor.working == 106, `the cursor stays on it: {r.ui.cursor.working}`)

	-- A held list can keep a worker whose lead left: it is a card of its own.
	r = start(R, {}, 104, "needs", false)
	local held = make({ [101] = 108 })
	gone(108)(held)
	R.adopt(r, held, os.time())
	R.perform(r, "view-projects", nil, nil, nil)
	R.perform(r, "head", "101", nil, nil)
	R.perform(r, "view-agents", nil, nil, nil)
	check("a worker with no lead listed opens as itself", r, "lane=needs open=101 shows=101 editing=nil text=nil@nil")

	-- Your Join moves the open agent into an idle lead's crew, the card the
	-- Idle cursor was on: the open card is handed on once, to that crew.
	local function idle(list)
		local agent = by(list, 108)
		agent.state, agent.lane, agent.reason, agent.dialog = "idle", "idle", nil, nil
		-- No other card in Working.
		for i = #list.agents, 1, -1 do
			local other = list.agents[i]
			if other.lane == "working" and other.pane ~= 106 then table.remove(list.agents, i) end
		end
	end
	r = start(R, {}, 106, "working", false, idle)
	r.ui.cursor.idle = 108
	r.acted_at[106] = { lane = "working", till = math.huge }
	step(R, r, { [106] = 108 }, idle)
	assert(r.ui.open == r.ui.cursor.working and r.ui.open == 108, `the open card is the lane's card: open {r.ui.open}, cursor {r.ui.cursor.working}`)

	-- The lead you dismissed earlier: the card you type on still follows its
	-- crew, and so does one you read in Idle.
	local function crew_idle(dismiss, works)
		return function(list)
			local lead, worker = by(list, 108), by(list, 101)
			lead.state, lead.lane, lead.reason, lead.dialog, lead.dismissed = "idle", "idle", nil, nil, dismiss
			worker.state, worker.lane, worker.reason, worker.dialog = "idle", "idle", nil, nil
			if works then worker.state, worker.lane = "working", "working" end
		end
	end
	for _, typing in { true, false } do
		r = start(R, { [101] = 108 }, 108, "idle", false, crew_idle(true))
		R.perform(r, "crew-pick", "108:101", nil, nil)
		if typing then
			R.perform(r, "reply", "101", nil, nil)
			TextEdit.set(r.ui.drafts["101"].buf, "half a repl")
			r.ui.drafts["101"].buf.cursor = 4
		end
		step(R, r, { [101] = 108 }, crew_idle(true, true))
		check(`a dismissed lead's worker starts{typing and " while you type to it" or ""}`, r,
			`lane=working open=108 shows=101 ` .. (typing and "editing=101 text=half a repl@4" or "editing=nil text=nil@nil"))
	end

	-- A closed crew card names one member: its preview and keys skip an
	-- answered need, and no tab pick counts until the card opens again.
	local Route = require("../../lib/route")
	local function preview(r)
		local found = nil
		local function walk(node)
			if type(node) ~= "table" then return end
			local text = node.p and node.p.text
			if node.k == nil then for _, child in node do walk(child) end return end
			if node.p and node.p.class == "ar-crew-ask" then found = text end
			for _, child in node.c or {} do walk(child) end
		end
		walk(R.render(r, R.ctx(r)))
		return found
	end
	r = start(R, { [101] = 105, [102] = 105, [106] = 105 }, 105, "needs", false)
	R.perform(r, "crew-pick", "105:106", nil, nil)
	R.perform(r, "close-card", nil, nil, nil)
	local order = require("../../lib/v_crew").find(r.list, 105).needs
	local function named(want)
		local shown = Route.selected(R.ctx(r)).pane
		assert(shown == want, `the keys name the card's member: {shown} (want {want})`)
		local line, title = preview(r), require("../../lib/v_crew").names(r.list, require("../../lib/v_crew").find(r.list, 105))[want]
		assert(line ~= nil and string.sub(line, 1, #title + 1) == title .. ":", `the preview names {want}: {line}`)
	end
	named(order[1])
	r.ui.answers = { [tostring(order[1])] = {} }
	named(order[2])
	R.perform(r, "head", "105", nil, nil)
	check("the pick applies when the card opens again", r, "lane=needs open=105 shows=106 editing=nil text=nil@nil")
	-- A reply to the lead from its closed card opens the lead's tab.
	r = start(R, { [106] = 105 }, 105, "working", false)
	R.perform(r, "crew-pick", "105:106", nil, nil)
	R.perform(r, "close-card", nil, nil, nil)
	R.perform(r, "reply", nil, nil, nil)
	check("a reply from a closed crew card goes to the tab it shows", r, "lane=working open=105 shows=105 editing=105 text=@0")

	-- A reload brings back the followed tab with its open card, and no longer.
	local ViewState = require("../../lib/view_state")
	r = start(R, {}, 106, "working", false)
	step(R, r, { [106] = 105 })
	local saved = ViewState.dump(r.ui)
	local again = R.init(H.cx, nil)
	again.ui.view, again.ui.lane = "agents", "working"
	again.view_state = ViewState.restore(saved, again.ui)
	R.adopt(again, make({ [106] = 105 }), os.time())
	R.ctx(again)
	check("a reload keeps the followed tab", again, "lane=working open=105 shows=106 editing=nil text=nil@nil")
	R.perform(again, "head", "103", nil, nil)
	assert(ViewState.dump(again.ui).choices.crew_follow == nil, "a follow is saved only with its open card")
	print("ok crew follow: a follow is not saved without its open card")
end }
