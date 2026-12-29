--!nonstrict
-- A crew card keeps its lane while its rewind is open (lib/rewind_card.luau
-- `keep_lane`), through the real roster's look and adopt, with and without a
-- focus view: the lists move the crew as its worker starts, and the card
-- stays put without reading as a card that moved; the close lets it go.
local H = require("./focus_runtime")
local sample = require("../samples/model")
local C = require("../../lib/contracts")
local Store = require("../../lib/store")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok rewind lane: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

local function by_pane(list, pane)
	for _, agent in list.agents do
		if agent.pane == pane then return agent end
	end
	error("no agent " .. pane)
end

-- The crew of 101 (its lead, idle) and 105 (its worker) in `lane`, the
-- worker in `lane` too, at `rev`.
local function crew_list(lane, rev, focus)
	local list = copy(sample.list)
	list.rev, list.at = rev, os.time()
	local lead, worker = by_pane(list, 101), by_pane(list, 105)
	lead.crew, lead.own_lane, lead.lane, lead.state = 101, "idle", lane, "idle"
	worker.crew, worker.hidden_in_crew, worker.lane = 101, true, lane
	-- The lineage the focus's view builds the crew from again (lib/links.luau).
	lead.omp_session, worker.reports_to = "s-lead", "parent"
	worker.lineage = { parent_session = "s-lead", parent_pane = 101, reports_to = "parent", spawn_id = "w", at = 1 }
	worker.state = if lane == "working" then "working" else "idle"
	list.crews = { { root = 101, members = { 101, 105 }, needs = if lane == "needs" then { 105 } else {}, lane = lane, edges = { { from = 101, to = 105 } } } }
	list.facts.counts = C.lane_counts(list.agents)
	list.facts.in_crews = { needs = 0, working = 0, idle = 1 }
	if focus then
		list.focus = { mode = "Work", view = { "dev" }, mapped = { "dev" } }
		for _, a in list.agents do a.spheres = { "dev" } end
		list.focus_home = "/test"
		list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"/work","modes":["Work"]}]}'
	end
	return list
end

local function scenario(R, focus, drag)
	local tag = (if drag then " (drag)" else "") .. (if focus then " (focus view)" else "")
	local r = R.init(H.cx, nil)
	local stored, reads = nil, 0
	local get = Store.get
	Store.get = function(api, key)
		if key == C.list_key(r.pane) then
			reads += 1
			return stored
		end
		return get(api, key)
	end
	local function put(list)
		stored = list
		H.values[C.win_key(list.window)] = { schema = C.SCHEMA, gen = list.gen, at = os.time(), lists = { [tostring(r.pane)] = list.rev } }
	end
	local function lane_of_card()
		local list = R.ctx(r).list
		for _, crew in list.crews or {} do
			if crew.root == 101 then return crew.lane, list end
		end
		return nil, list
	end

	put(crew_list("needs", 50, focus))
	R.look(r)
	r.ui.view, r.ui.lane, r.ui.open = "agents", "needs", 101
	r.ui.cursor.needs = 101
	if not drag then r.ui.sheet = { kind = "rewind", card = true, pane = 101, sel = 1, cancel = false } end
	-- One list with nothing moved settles the open card's place.
	H.clock += 1000
	put(crew_list("needs", 51, focus))
	R.look(r)
	check("the crew card opens in needs you" .. tag, lane_of_card() == "needs", tostring(lane_of_card()) .. " crews=" .. #(R.ctx(r).list.crews or {}) .. " agents=" .. #R.ctx(r).list.agents)

	-- The default tab shows the worker. A drag, with no step or rewind,
	-- must keep that tab and its box when the worker leaves Needs you.
	local V = require("../../lib/v_history")
	local function scroll(top)
		V.scrolled(r.ui, { pane = 105 }, { top = top, content = { h = 2000 }, view = { h = 300 } },
			C.path_card("needs", 101) .. ".body-105.inner")
	end
	if drag then
		local st = V.new()
		st.path, st.box, st.pin = C.path_card("needs", 101), "body-105", true
		r.ui.history = { shown = 105, cards = { [105] = st }, spots = {} }
		scroll(1400)
		local moving = { [101] = { lane = "needs", till = H.clock + 1000 } }
		check("your own action can still move the card" .. tag,
			require("../../lib/rewind_card").keep_lane(r.ui, r.list, crew_list("working", 52, focus), moving) == nil)
	end

	for rev = 52, 53 do
		H.clock += 1000
		table.clear(r.frame.reveals)
		local list = crew_list("working", rev, focus)
		by_pane(list, 108).text = "news " .. rev
		put(list)
		R.look(r)
		local lane, shown = lane_of_card()
		check("list " .. rev .. ": the card stays in needs you while reading" .. tag, lane == "needs", tostring(lane))
		if drag then check("the worker stays on screen" .. tag, C.open_pane(r.ui) == 105) end
		local moved = {}
		for _, reveal in r.frame.reveals do
			if string.find(reveal.path, "a101", 1, true) ~= nil then table.insert(moved, reveal.path .. "@" .. tostring(reveal.align)) end
		end
		check("list " .. rev .. ": the kept card does not read as a card that moved" .. tag,
			#moved == 0 and r.arrival.landed[101] == nil and r.arrived_at[101] == nil,
			table.concat(moved, " ") .. " landed=" .. tostring(r.arrival.landed[101]) .. " lit=" .. tostring(r.arrived_at[101]))
		check("list " .. rev .. ": the lanes count the worker out of the kept crew's lane" .. tag,
			shown.facts.in_crews ~= nil and shown.facts.in_crews.working == 1 and shown.facts.in_crews.idle == 1)
	end

	local before = reads
	for _ = 1, 4 do
		H.clock += 250
		R.look(r)
	end
	check("no new list: the roster does not read the list again" .. tag, reads == before, tostring(reads - before))

	if drag then scroll(1700) else r.ui.sheet = nil end
	table.clear(r.frame.reveals)
	-- The first read after the close fails: the next look reads again.
	local held = stored
	stored = nil
	H.clock += 250
	R.look(r)
	-- The focus's view is derived again from the list's members at the
	-- close, so there the card goes to its lane at once.
	check("a failed read at the close leaves the list in hand" .. tag,
		lane_of_card() == (if focus and not drag then "working" else "needs") and reads == before + 1)
	stored = held
	H.clock += 250
	R.look(r)
	check("the next read lets the card go to its lane" .. tag, lane_of_card() == "working" and reads == before + 2)
	local shown = false
	for _, reveal in r.frame.reveals do
		if reveal.path == C.path_card("working", 101) then shown = true end
	end
	check("and brings the open card into sight there" .. tag, shown and r.ui.lane == "working", "lane=" .. tostring(r.ui.lane))
	H.clock += 250
	R.look(r)
	check("and no read after it" .. tag, reads == before + 2)
	Store.get = get
end

function Cases.run(R)
	for _, focus in { false, true } do
		scenario(R, focus, false)
		scenario(R, focus, true)
	end
end

return Cases
