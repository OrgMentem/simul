--!nonstrict
-- Input to a crew card on the real roster: its nodes carry the root's pane for
-- every member, and its Land button sends Simul's own words.
local H = require("./focus_runtime")
local C = require("../../lib/contracts")
local Model = require("../../lib/model")
local VCold = require("../../lib/v_cold")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	print("ok crew input: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

function Cases.run(R)
	-- LEAD 101 and worker 103, both idle, their card open.
	local function crew(shape)
		H.values = { tour_seen = 1, tour_seen_touch = 1 }
		local roster = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.at = os.time()
		local lead, worker
		for _, a in list.agents do
			if a.pane == 101 then lead = a elseif a.pane == 103 then worker = a end
		end
		for _, a in { lead, worker } do a.state, a.dialog, a.reason, a.crew, a.program = "idle", nil, nil, 101, "omp" end
		if shape ~= nil then shape(lead, worker) end
		list.crews = { { root = 101, members = { 101, 103 }, edges = {}, lane = lead.lane, needs = {} } }
		R.adopt(roster, list, os.time())
		roster.ui.view, roster.ui.open = "agents", 101
		R.tick(roster)
		return roster, lead, worker
	end
	local function paste(roster, text) H.block.key(roster, { name = "paste", text = text }, H.cx) end
	local function agent_of(roster, pane) return Model.by_pane(roster.list.agents, pane) end
	local function field(roster, pane) return R.card(roster, agent_of(roster, pane)) .. ".reply.editor" end

	-- Land on a working lead.
	for _, typed in { "", "also update the changelog" } do
		local roster = crew(function(lead, worker)
			lead.state, lead.lane, lead.omp_session = "working", "working", "lead-s"
			worker.lineage = { parent_session = "lead-s", parent_pane = 101, reports_to = "parent", spawn_id = "x", at = 1 }
		end)
		if typed ~= "" then
			roster.ui.editing = 101
			paste(roster, typed)
		end
		roster.outbox = {}
		R.perform(roster, "crew-land", "103")
		local record = roster.outbox[1]
		check("Land sends its own words to a working lead, for the turn's end" .. (if typed ~= "" then ", beside a draft" else ""),
			#roster.outbox == 1 and record.act == "send" and record.pane == 101 and record.payload.mode == "follow_up"
			and string.find(record.payload.text, "still open", 1, true) ~= nil and roster.ui.choosing == nil,
			record and record.payload.text)
		if typed ~= "" then check("Land keeps the lead's draft", roster.ui.drafts["101"].buf.text == typed) end
	end

	-- Land for a lead with a cold cache, from the worker's tab: the question
	-- about the message shows on the lead's tab.
	do
		local cold = crew(function(lead, worker)
			lead.omp_session, lead.exact_session, lead.session_file = "lead-s", "lead-s", "/tmp/lead-s.jsonl"
			lead.omp = { version = "19.5.1" }
			lead.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
			lead.context_tokens, lead.context_window = 40000, 1000000
			lead.compaction = { id = "c101", method = "remote", reason = "idle", at = os.time() - 90, before = 400000, after = 40000, goals = {}, user_since = 0, undo = "ok" }
			worker.lineage = { parent_session = "lead-s", parent_pane = 101, reports_to = "parent", spawn_id = "x", at = 1 }
		end)
		R.perform(cold, "crew-pick", "101:103")
		assert(C.open_pane(cold.ui) == 103, "the worker's tab is not open")
		cold.outbox = {}
		R.perform(cold, "crew-land", "103")
		check("Land shows the lead whose cold cache holds it", (#cold.outbox == 0 or cold.outbox[1].act ~= "send") and VCold.waiting(cold.ui, 101) and C.open_pane(cold.ui) == 101, C.open_pane(cold.ui))
	end

	-- A crew close that waits for `tern close`: what you type to the lead
	-- meanwhile is told of; a second close leaves the first one's card folded;
	-- and a reload keeps the answer's due.
	do
		local function confirm(roster)
			R.perform(roster, "crew-close", "101")
			roster.ui.sheet.cancel = false
			R.perform(roster, "sheet-confirm")
		end
		local function ack(roster, record, status)
			R.absorb(roster, record.id, { status = status, gen = record.gen, at = os.time() })
		end
		local function closes(roster)
			local out = {}
			for _, record in roster.outbox do
				if record.act == "close" then table.insert(out, record) end
			end
			return out
		end
		local Reply = require("../../lib/reply")
		local roster = crew()
		roster.outbox = {}
		confirm(roster)
		Reply.replace(Reply.draft(roster.ui, agent_of(roster, 101), os.time()), "one more thing")
		ack(roster, closes(roster)[1], "done")
		local lead = closes(roster)[#closes(roster)]
		assert(lead.pane == 101, "the lead's close did not follow")
		ack(roster, lead, "done")
		local said = table.concat(roster.lost_said, " ") .. (if roster.ui.notice then roster.ui.notice.text else "")
		check("text typed to the lead while its crew closes is told of", string.find(said, "one more thing", 1, true) ~= nil, said)

		roster = crew()
		roster.outbox = {}
		confirm(roster)
		local first = closes(roster)[1]
		local second = table.clone(first)
		second.id = first.id .. "x"
		table.insert(roster.outbox, second)
		roster.closing[second.id] = { pane = first.pane, asked = true }
		local folded = roster.leaving_at[first.pane]
		ack(roster, second, "refused")
		check("a refused second close leaves the card folded for the first", folded ~= nil and roster.leaving_at[first.pane] == folded)

		roster = crew()
		roster.outbox = {}
		confirm(roster)
		first = closes(roster)[1]
		Reply.replace(Reply.draft(roster.ui, agent_of(roster, first.pane), os.time()), "typed before the reload")
		R.flush(roster)
		roster.outbox, roster.closing = {}, {}
		R.adopt_outbox(roster)
		ack(roster, first, "done")
		check("a close that ends after a reload still takes the draft and says so",
			roster.ui.drafts[tostring(first.pane)] == nil and #roster.lost_said == 1, tostring(#roster.lost_said))

		-- One the window never served before the reload ends with the reason.
		roster = crew()
		roster.outbox = {}
		confirm(roster)
		first = closes(roster)[1]
		R.flush(roster)
		roster.outbox, roster.closing, roster.ui.notice = {}, {}, nil
		roster.ui.gen = roster.ui.gen .. "x"
		R.adopt_outbox(roster)
		R.acks(roster, first.at + 100)
		check("an unserved close ends after a reload and says why", next(roster.closing) == nil and roster.ui.notice ~= nil
			and string.find(roster.ui.notice.text, "Simul reloaded", 1, true) ~= nil, roster.ui.notice and roster.ui.notice.text)
	end

	-- "Dismiss all that need you" on the project: a working lead stands in its
	-- worker's lane, but does not need you.
	do
		local roster, lead = crew(function(lead, worker)
			lead.state, lead.own_lane, lead.lane = "working", "working", "needs"
			worker.lane, worker.project = "needs", lead.project
		end)
		roster.outbox = {}
		R.perform(roster, "dismiss-all", "p::" .. lead.project)
		check("a project's dismissal leaves a card that the menu did not list", #roster.outbox == 0, tostring(#roster.outbox))
		R.perform(roster, "dismiss-all", "p:101,103:" .. lead.project)
		local to = {}
		for _, record in roster.outbox do to[record.pane] = record.act end
		check("a project's dismissal takes the worker, not its working lead", to[103] == "dismiss" and to[101] == nil, tostring(to[103]) .. " " .. tostring(to[101]))
	end

	-- The lead's held send goes while you are on the worker's tab.
	do
		local real, release = VCold.hold, nil
		VCold.hold = function(_, _, text, send)
			if release ~= nil then return false end
			release = function() send(text) end
			return true
		end
		-- A second crew: LEAD 105 and worker 104.
		local function held()
			release = nil
			local roster = crew()
			for _, a in roster.list.agents do
				if a.pane == 105 or a.pane == 104 then a.state, a.dialog, a.crew, a.program = "idle", nil, 105, "omp" end
			end
			table.insert(roster.list.crews, { root = 105, members = { 105, 104 }, edges = {}, lane = agent_of(roster, 105).lane, needs = {} })
			R.perform(roster, "crew-pick", "101:101")
			roster.ui.editing = 101
			paste(roster, "plan the release")
			R.send(roster, 101)
			roster.ui.drafts["101"].state = "draft"
			assert(release ~= nil, "the lead's send is not held")
			return roster
		end
		local roster = held()
		R.perform(roster, "crew-pick", "101:103")
		release()
		check("a later send of the lead keeps the worker's tab", roster.outbox[1] ~= nil and roster.outbox[1].pane == 101 and roster.ui.crew_active == 103,
			tostring(roster.ui.crew_active))
		roster = held()
		R.select(roster, 105)
		release()
		check("a later send gives up its own crew's pick while you are on another crew", roster.outbox[1] ~= nil and roster.ui.open == 105 and roster.ui.crew_pick[101] == nil,
			tostring(roster.ui.open) .. " " .. tostring(roster.ui.crew_pick[101]))
		VCold.hold = real
	end

	-- The lead's send waits for its cold cache; you then type to the worker.
	for _, how in { "edit", "focus" } do
		local roster = crew(function(lead, worker)
			for _, a in { lead, worker } do
				a.omp_session, a.exact_session, a.session_file = "s" .. a.pane, "s" .. a.pane, "/tmp/s" .. a.pane .. ".jsonl"
				a.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
				a.context_tokens, a.context_window = 40000, 1000000
				a.compaction = { id = "c" .. a.pane, method = "remote", reason = "idle", at = os.time() - 90, before = 400000, after = 40000, goals = {}, user_since = 0, undo = "ok" }
			end
		end)
		R.perform(roster, "crew-pick", "101:101")
		roster.ui.editing = 101
		paste(roster, "plan the release")
		R.send(roster, 101)
		assert(VCold.waiting(roster.ui, 101), "the lead's send is not held")
		R.perform(roster, "crew-pick", "101:103")
		if how == "edit" then
			roster.ui.editing = 103
			paste(roster, "x")
			H.block.event(roster, { ev = "edit", id = field(roster, 103), from = 1, to = 1, text = "y", cursor = 2 }, H.cx)
		else
			R.focus(roster, field(roster, 103))
		end
		check("a " .. how .. " in the worker's field leaves the lead's held send", VCold.waiting(roster.ui, 101))
	end

	-- A reply field opened by a key keeps its member, as a tap does.
	local roster = crew()
	R.perform(roster, "reply", "101")
	paste(roster, "please ship ")
	local asks = copy(roster.list)
	asks.at, asks.rev = os.time() + 1, (asks.rev or 0) + 1
	asks.crews[1].needs = { 103 }
	R.adopt(roster, asks, os.time() + 1)
	R.tick(roster)
	check("a worker that starts to need you does not take the card from the lead's reply",
		roster.ui.editing == 101 and C.open_pane(roster.ui) == 101, C.open_pane(roster.ui))

	-- That hold ends with the field.
	for _, how in { "send", "esc" } do
		local r = crew()
		R.perform(r, "reply", "101")
		if how == "send" then
			paste(r, "ship it")
			R.ctx(r)
			R.send(r, 101)
		else
			R.ctx(r)
			H.block.key(r, { name = "escape" }, H.cx)
		end
		local after = copy(r.list)
		after.at, after.rev = os.time() + 1, (after.rev or 0) + 1
		after.crews[1].needs = { 103 }
		R.adopt(r, after, os.time() + 1)
		R.tick(r)
		check(how .. ", then another member needs you: the card shows it", C.open_pane(r.ui) == 103, C.open_pane(r.ui))
	end

	-- Focus hides a worker that needs you: a tap in the lead's field ends the
	-- lead's held send, not the hidden worker's.
	local hidden = crew(function(lead, worker)
		for _, a in { lead, worker } do
			a.own_lane = a.lane
			a.omp_session, a.exact_session, a.session_file = "s" .. a.pane, "s" .. a.pane, "/tmp/s" .. a.pane .. ".jsonl"
			a.cache = { deadline = os.time() - 100, ttl = 300, tone = "cold" }
			a.context_tokens, a.context_window = 40000, 1000000
			a.compaction = { id = "c" .. a.pane, method = "remote", reason = "idle", at = os.time() - 90, before = 400000, after = 40000, goals = {}, user_since = 0, undo = "ok" }
		end
	end)
	local list = copy(hidden.list)
	list.at, list.rev = os.time() + 1, (list.rev or 0) + 1
	list.focus = { mode = "Work", view = { "dev" }, mapped = { "dev" } }
	list.focus_home = "/test"
	list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"/work","modes":["Work"]},{"name":"pim","projects_folder":"/personal","modes":["Personal"]}]}'
	for _, a in list.agents do
		a.spheres = if a.pane == 103 then { "pim" } else { "dev" }
		if a.pane == 103 then a.hidden_in_crew = true end
	end
	list.crews[1].edges = { { from = 101, to = 103 } }
	list.crews[1].lane, list.crews[1].needs = "needs", { 103 }
	R.adopt(hidden, list, os.time() + 1)
	R.ctx(hidden)
	R.perform(hidden, "reply", "101")
	paste(hidden, "plan the release")
	R.send(hidden, 101)
	R.ctx(hidden)
	assert(VCold.waiting(hidden.ui, 101), "the lead's send is not held")
	hidden.ui.crew_pick = nil
	R.ctx(hidden)
	local path
	for _, a in hidden.list.agents do
		if a.pane == 101 then path = R.card(hidden, a) end
	end
	R.focus(hidden, path .. ".reply.editor")
	check("a tap in the lead's field ends its held send while Focus hides a worker", not VCold.waiting(hidden.ui, 101))
end

return Cases
