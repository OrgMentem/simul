--!nonstrict
-- Run with: luau tests/rail.test.luau
-- lib/rail.luau: which pips the rail has (the lane that holds the open card,
-- one per card, lane order, the open one marked), what a pip says (tone,
-- unseen, title, tap) in each palette, how a crew card and its pointer
-- rows map to pips, and the node it draws; then the rail inside the lanes.
local C = require("../lib/contracts")
local Carousel = require("../lib/carousel")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
local Links = require("../lib/links")
local Model = require("../lib/model")
local Rail = require("../lib/rail")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local function clone(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = clone(v)
	end
	return out
end

local function context(list, open: number?, palette: string?, over)
	local ctx = {
		list = list,
		now = sample.now,
		ui = { view = "agents", lane = "needs", open = open, cursor = { needs = open }, drafts = {}, gen = "g1", counter = 1 },
		settings = { palette = palette, actions = C.default_actions() },
	}
	for k, v in over or {} do
		ctx[k] = v
	end
	Carousel.decorate(Carousel.new(), ctx, 0)
	return ctx
end

local function panes(pips)
	local out = {}
	for _, pip in pips do
		table.insert(out, pip.pane)
	end
	return table.concat(out, ",")
end

-- Which pips ------------------------------------------------------------------------------------
do
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	local want = {}
	for _, agent in needs do
		table.insert(want, agent.pane)
	end
	local ctx = context(list, needs[2].pane)
	local pips = Rail.pips(ctx, list, "needs")
	check("one pip per card of the open card's lane, in lane order", pips ~= nil and panes(pips) == table.concat(want, ","))
	local open = {}
	for _, pip in pips or {} do
		if pip.open then
			table.insert(open, pip.pane)
		end
	end
	check("exactly the open card's pip is open", #open == 1 and open[1] == needs[2].pane)
	check("another lane has no rail", Rail.pips(ctx, list, "working") == nil and Rail.pips(ctx, list, "idle") == nil)
	check("no open card, no rail", Rail.pips(context(list, nil), list, "needs") == nil)
	local projects = context(list, needs[2].pane)
	projects.ui.view, projects.ui.open_in_projects = "projects", true
	Carousel.decorate(Carousel.new(), projects, 0)
	check("the projects view has no rail", Rail.pips(projects, list, "needs") == nil)
	local lone = clone(sample.list)
	for _, agent in lone.agents do
		if agent.lane == "needs" and agent.pane ~= 101 then
			agent.lane = "idle"
		end
	end
	check("a lane of one card has no rail", Rail.pips(context(lone, 101), lone, "needs") == nil)
	local visible = clone(sample.list)
	check("a filter that hides the open card: no rail", Rail.pips(context(visible, needs[2].pane, nil, { visible = { agents = {}, facts = visible.facts } }), visible, "needs") == nil)
	-- A folding card (a dismissal or a close on its way) leaves the rail at once.
	local leaving = context(list, needs[2].pane, nil, { leaving = { [needs[3].pane] = true } })
	local kept = {}
	for i, pane in want do
		if i ~= 3 then
			table.insert(kept, pane)
		end
	end
	check("a leaving card has no pip; the others keep lane order", panes(Rail.pips(leaving, list, "needs") or {}) == table.concat(kept, ","))
	local all_but_open = {}
	for i = 1, #needs do
		if i ~= 2 then
			all_but_open[needs[i].pane] = true
		end
	end
	check("a lane left with only the open card has no rail", Rail.pips(context(list, needs[2].pane, nil, { leaving = all_but_open }), list, "needs") == nil)
	-- A dismissal folds the open card before the list hands the open card on.
	local open_leaving = context(list, needs[2].pane, nil, { leaving = { [needs[2].pane] = true } })
	check("the open card keeps its pip while it folds, so the rail stays", panes(Rail.pips(open_leaving, list, "needs") or {}) == table.concat(want, ","))
	-- The lane's count and the open card's place drop a leaving card too
	-- (Model.settled_count, Model.settled_place; a held close, 0.97.0).
	local first_leaving = context(list, needs[3].pane, nil, { leaving = { [needs[1].pane] = true } })
	local raw = #needs
	check("the count drops a leaving card", Model.settled_count(first_leaving, list, "needs", raw) == raw - 1)
	check("the open card's place drops a leaving card before it", Model.settled_place(first_leaving, list, "needs", 3) == 2)
	local after_leaving = context(list, needs[2].pane, nil, { leaving = { [needs[3].pane] = true } })
	check("a leaving card after the open card leaves its place", Model.settled_place(after_leaving, list, "needs", 2) == 2)
	check("the open card counts while it folds", Model.settled_count(open_leaving, list, "needs", raw) == raw)
end

-- A pip: tone, unseen, title, tap ------------------------------------------------------------
do
	local list = clone(sample.list)
	local ctx = context(list, 102)
	local by = {}
	for _, pip in Rail.pips(ctx, list, "needs") or {} do
		by[pip.pane] = pip
	end
	-- 102 dialog (not seen), 101 asks (seen), 104 blocked (not seen), 103 failed (not seen).
	check("signal: a dialog and an ask are your answer, blocked and failed are stuck", by[102].tone == "you" and by[101].tone == "you" and by[104].tone == "stuck" and by[103].tone == "stuck")
	check("a card not seen since it began to wait is unseen, one you looked at is not", by[102].unseen and not by[101].unseen and by[104].unseen)
	check("the title names the agent, the reason and `not seen`", by[102].title == "Publish the release · dialog · not seen" and by[101].title == "Pick a migration path · asks")
	-- A card this roster just marked read (lib/read.luau) dims at once, only
	-- for the spell it marked.
	local since104 = Model.by_pane(list.agents, 104).since
	local sent = {}
	for _, pip in Rail.pips(context(list, 102, nil, { read_pending = { [104] = since104, [102] = 1 } }), list, "needs") or {} do
		sent[pip.pane] = pip
	end
	check("a card just read here dims before the list says so; another spell's mark does not", not sent[104].unseen and sent[102].unseen)
	local mono = context(list, 102, "mono")
	local m = {}
	for _, pip in Rail.pips(mono, list, "needs") or {} do
		m[pip.pane] = pip
	end
	check("mono: only stuck has a tone", m[102].tone == "mute" and m[101].tone == "mute" and m[104].tone == "stuck" and m[103].tone == "stuck")
	local multi = context(list, 102, "multicolour")
	local c = {}
	for _, pip in Rail.pips(multi, list, "needs") or {} do
		c[pip.pane] = pip
	end
	check("multicolour: a dialog, an ask and a stuck card have three hues", c[102].tone == "now" and c[101].tone == "ask" and c[104].tone == "stuck")
	-- A classified turn: its main request's group.
	local classified = clone(sample.list)
	for _, agent in classified.agents do
		if agent.pane == 101 then
			agent.reason = { kind = "asks", source = "classifier", need = "Which?", requests = { { quote = "Run it.", kind = "run" }, { quote = "Which?", kind = "decide" } } }
		elseif agent.pane == 104 then
			agent.reason = { kind = "asks", source = "classifier", need = "Run it.", requests = { { quote = "Run it.", kind = "run" } } }
		end
	end
	local cctx = context(classified, 102)
	local k = {}
	for _, pip in Rail.pips(cctx, classified, "needs") or {} do
		k[pip.pane] = pip
	end
	check("signal: a decide request is your answer, a do request is muted", k[101].tone == "you" and k[104].tone == "mute")
	check("the title says the group", k[101].title == "Pick a migration path · decide" or string.find(k[101].title, "decide", 1, true) ~= nil)
	local kmulti = context(classified, 102, "multicolour")
	local km = {}
	for _, pip in Rail.pips(kmulti, classified, "needs") or {} do
		km[pip.pane] = pip
	end
	check("multicolour: decide is the ask hue, do its own", km[101].tone == "ask" and km[104].tone == "do")
	local idle = clone(sample.list)
	check("a seen pip outside the needs lane is never unseen", (function()
		for _, pip in Rail.pips(context(idle, 105), idle, "working") or {} do
			if pip.unseen then
				return false
			end
		end
		return true
	end)())
end

-- The node -----------------------------------------------------------------------------------------
do
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	local ctx = context(list, needs[2].pane)
	local node = Rail.node(ctx, list, "needs")
	check("the rail has the key rail and its lane's class", node ~= nil and node.p.key == "rail" and Fake.has_class(node, "ar-rail") and Fake.has_class(node, "is-needs"))
	local bars = true
	for _, palette in { "signal", "multicolour", "mono" } do
		local drawn = Rail.node(context(list, needs[2].pane, palette), list, "needs")
		bars = bars and drawn ~= nil and #Fake.by_class(drawn, "ar-rail-bar") == #needs
	end
	check("every palette draws one bar per card (the segmented line)", bars)
	local in_order = #node.c == #needs
	for i, agent in needs do
		in_order = in_order and node.c[i].p.key == "s" .. agent.pane
	end
	check("one pip per card in lane order, each the rail's own child (one equal slot each: no group stretches the open pip)", in_order)
	local pip = Fake.by_key(node, "s" .. needs[3].pane)
	check("a pip of another card acts head=<pane>", pip ~= nil and Fake.act(pip) == "head=" .. needs[3].pane)
	local open_pip = Fake.by_key(node, "s" .. needs[2].pane)
	check("the open card's pip has no act and is open", open_pip ~= nil and Fake.act(open_pip) == nil and Fake.has_class(open_pip, "is-open"))
	check("the rail names each choice and identifies the open card", pip.p.attrs["aria-label"] == pip.p.title
		and pip.p.attrs["aria-pressed"] == "false" and open_pip.p.attrs["aria-pressed"] == "true")
	check("a pip carries its tone, unseen and title", Fake.has_class(Fake.by_key(node, "s104"), "is-t-stuck") and Fake.has_class(Fake.by_key(node, "s104"), "is-unseen") and not Fake.has_class(Fake.by_key(node, "s101"), "is-unseen") and Fake.by_key(node, "s104").p.title == "Test the phone layout · blocked · 2 to-dos open · not seen")
	check("no rail, no node", Rail.node(context(list, nil), list, "needs") == nil)
end

-- The warm sleeve (0.392.0, lib/rail_tiers.luau): warm caches first, each run
-- of warm pips in a sleeve, a gap where the edge is; unknown counts as cold.
do
	local RailTiers = require("../lib/rail_tiers")
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	check("the sample has three cards in needs you", #needs >= 3)
	for i, agent in needs do
		agent.cache = if i <= 2 then { deadline = sample.now + 600 * i } elseif i == 3 then { deadline = sample.now - 60 } else nil
	end
	local node = Rail.node(context(list, needs[1].pane), list, "needs")
	local first, second, third = Fake.by_key(node, "s" .. needs[1].pane), Fake.by_key(node, "s" .. needs[2].pane), Fake.by_key(node, "s" .. needs[3].pane)
	check("warm pips start and end their run", Fake.has_class(first, "is-run-first") and not Fake.has_class(first, "is-run-last")
		and Fake.has_class(second, "is-run-last") and not Fake.has_class(second, "is-run-first"))
	check("each warm pip holds the sleeve; a cold one does not", #Fake.by_class(first, "ar-rail-trk") == 1 and #Fake.by_class(second, "ar-rail-trk") == 1
		and #Fake.by_class(third, "ar-rail-trk") == 0 and not Fake.has_class(third, "is-warm"))
	check("the first cold pip starts the new tier", Fake.has_class(third, "is-tier-start") and not Fake.has_class(second, "is-tier-start"))
	check("all warm: one run, no edge", RailTiers.classes({ true, true }, 1) == " is-warm is-run-first" and RailTiers.classes({ true, true }, 2) == " is-warm is-run-last")
	check("all cold: nothing", RailTiers.classes({ false, false }, 2) == "")
	check("cold, then warm: the warm pip starts both its tier and its run", RailTiers.classes({ false, true }, 2) == " is-warm is-tier-start is-run-first is-run-last")
	-- Working sorts by time, not cache: its rail has no sleeve and no edge.
	local working = Model.lane(list, "working")
	check("the sample has two working cards", #working >= 2)
	working[1].cache = { deadline = sample.now + 600 }
	working[2].cache = nil
	local wnode = Rail.node(context(list, working[1].pane, nil, { ui = { view = "agents", lane = "working", open = working[1].pane, cursor = { working = working[1].pane }, drafts = {}, gen = "g1", counter = 1 } }), list, "working")
	check("the working rail has no sleeve and no edge", wnode ~= nil and #Fake.by_class(wnode, "ar-rail-trk") == 0
		and #Fake.by_class(wnode, "is-warm") == 0 and #Fake.by_class(wnode, "is-tier-start") == 0)
end

-- The idle rail's sleeve holds the pips with cache left: a snoozed card
-- whose cache ran out keeps its tier (after the warm card) but leaves the
-- sleeve. Model.lane sorts by os.time(), so the fixture uses that clock.
do
	local Snooze = require("../lib/snooze")
	local list = clone(sample.list)
	local now = os.time()
	local idle = Model.lane(list, "idle")
	check("the sample has three idle cards", #idle == 3)
	local expired, warm, unknown = idle[1], idle[2], idle[3]
	expired.snoozed, expired.cache = true, { deadline = now - 60 }
	warm.cache = { deadline = now + 1800 }
	unknown.cache = nil
	local ctx = context(list, nil, nil, { now = now })
	ctx.settings.snooze_alert = "5"
	local node = Snooze.idle_rail(ctx, list)
	local function pip(agent) return Fake.by_key(node, "s" .. agent.pane) end
	check("the idle rail is warm, expired snoozed, unknown", node ~= nil and node.c[1] == pip(warm) and node.c[2] == pip(expired) and node.c[3] == pip(unknown))
	check("the warm pip is the sleeve's whole run", Fake.has_class(pip(warm), "is-warm") and #Fake.by_class(pip(warm), "ar-rail-trk") == 1
		and Fake.has_class(pip(warm), "is-run-first") and Fake.has_class(pip(warm), "is-run-last") and not Fake.has_class(pip(warm), "is-tier-start"))
	check("the expired snoozed pip is out of the sleeve, after the one gap", not Fake.has_class(pip(expired), "is-warm") and #Fake.by_class(pip(expired), "ar-rail-trk") == 0
		and Fake.has_class(pip(expired), "is-tier-start") and #Fake.by_class(node, "is-tier-start") == 1)
	check("the unknown pip is out of the sleeve", not Fake.has_class(pip(unknown), "is-warm"))
	ctx.ui.open = warm.pane
	node = Snooze.idle_rail(ctx, list)
	check("the selected idle card includes its cache time in its accessible name", pip(warm).p.attrs["aria-pressed"] == "true"
		and pip(warm).p.attrs["aria-label"] == warm.title .. " · cache 30m" and pip(expired).p.attrs["aria-pressed"] == "false")
end

-- In the lanes ---------------------------------------------------------------------------------------
do
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	local ctx = context(list, needs[2].pane)
	local root = Lanes.render(ctx)
	local lane = Fake.by_key(root, "needs") or Fake.find(root, function(n)
		return Fake.has_class(n, "ar-lane") and Fake.has_class(n, "is-needs")
	end)
	check("the lane with the open card has the rail and `has-rail`, which gives the rail its column (rail.css)", lane ~= nil and Fake.has_class(lane, "has-rail") and #Fake.by_class(lane, "ar-rail") == 1)
	local other = Fake.find(root, function(n)
		return Fake.has_class(n, "ar-lane") and Fake.has_class(n, "is-working")
	end)
	check("another lane has none", other ~= nil and not Fake.has_class(other, "has-rail") and #Fake.by_class(other, "ar-rail") == 0)
	local closed = Lanes.render(context(clone(sample.list), nil))
	check("no open card: only the idle lane's rail, which always shows (0.79.0)", #Fake.by_class(closed, "ar-rail") == 1 and #Fake.by_class(closed, "is-idle") >= 1)
end

-- A crew --------------------------------------------------------------------------------------------
do
	local function agent(pane, title, state, lane, extra)
		local a = { pane = pane, title = title, state = state, since = sample.now - 600, turn_started = sample.now - 600,
			project = "release", cwd = "/release", lane = lane, session = 1, model = "Opus 5.5", text = "text " .. pane,
			seen = false, dismissed = false, alert = true, queue = pane }
		for k, v in extra or {} do
			a[k] = v
		end
		return a
	end
	local root = agent(1, "LEAD: Ship the release", "working", "working", { alert = false, reason = { kind = "awaits", source = "rules" }, omp_session = "root" })
	local w1 = agent(2, "W1: Check the notes", "working", "working", { alert = false })
	local w2 = agent(3, "W2: Check the package", "idle", "needs", { reason = { kind = "done", source = "rules" }, seen = true, alert = false, queue = 8 })
	local w3 = agent(4, "W3: Run the tests", "waiting_input", "needs", { reason = { kind = "dialog", source = "signal" }, dialog = { question = "Rerun?", options = { "yes" } }, queue = 5 })
	local solo1 = agent(10, "Rebuild the index", "idle", "needs", { reason = { kind = "failed", source = "signal" }, queue = 6 })
	local solo2 = agent(11, "Pick a path", "idle", "needs", { reason = { kind = "asks", source = "rules", need = "Which?" }, seen = true, alert = false, queue = 7 })
	local list = { schema = C.SCHEMA, window = "main", gen = "t", rev = 1, at = sample.now, agents = { root, w1, w2, w3, solo1, solo2 },
		facts = { counts = { needs = 4, working = 2, idle = 0 }, context_warm = 0, context_hot = 0, outdated = 0, restartable = 0, projects = 1, others = {} } }
	for _, w in { w1, w2, w3 } do
		w.lineage = { parent_session = "root", parent_pane = 1, reports_to = "parent", spawn_id = "sp" .. w.pane, at = 1 }
		w.reports_to = "parent"
	end
	Links.project(list, {
		{ from = 1, to = 2, at = sample.now - 700, awaits = true },
		{ from = 1, to = 3, at = sample.now - 700, awaits = true },
		{ from = 1, to = 4, at = sample.now - 700, awaits = true },
	})
	local crew = list.crews[1]
	check("the fixture has a crew of four whose home lane is needs, with the dialog first", crew ~= nil and #crew.members == 4 and crew.lane == "needs" and crew.needs[1] == 4)
	local cards = Model.lane(list, "needs")
	local lane_panes = {}
	for _, a in cards do
		table.insert(lane_panes, a.pane)
	end
	check("the crew is one card of its lane (its root); its members are hidden", #cards == 3 and table.find(lane_panes, 1) ~= nil and table.find(lane_panes, 2) == nil and table.find(lane_panes, 3) == nil and table.find(lane_panes, 4) == nil, table.concat(lane_panes, ","))
	local ctx = context(list, 10)
	local pips = Rail.pips(ctx, list, "needs")
	check("one pip per card: the crew has one pip, its root's", pips ~= nil and #pips == 3 and panes(pips) == table.concat(lane_panes, ","))
	local by = {}
	for _, pip in pips or {} do
		by[pip.pane] = pip
	end
	check("a closed crew's pip shows the member that needs you first (its dialog)", by[1].tone == "you" and string.find(by[1].title, " · dialog", 1, true) ~= nil and not by[1].open)
	check("its tap opens the crew card", Fake.act(Fake.by_key(Rail.node(ctx, list, "needs"), "s1")) == "head=1")
	-- Open: the picked member's reason, the header's.
	local open = context(list, 1)
	open.ui.crew_pick = { [1] = 3 }
	local opened = {}
	for _, pip in Rail.pips(open, list, "needs") or {} do
		opened[pip.pane] = pip
	end
	check("an open crew's pip takes the picked member (W2 is done: muted)", opened[1].open and opened[1].tone == "mute" and string.find(opened[1].title, " · done", 1, true) ~= nil)
	open.ui.crew_pick = { [1] = 4 }
	local again = {}
	for _, pip in Rail.pips(open, list, "needs") or {} do
		again[pip.pane] = pip
	end
	check("picking the dialog member makes the pip your answer", again[1].tone == "you" and string.find(again[1].title, " · dialog", 1, true) ~= nil)
	check("the pip is unseen while its shown member is", again[1].unseen)
	-- The sleeve follows the crew card's cache line (the member that needs
	-- you first), whichever member is picked.
	w3.cache, w2.cache = { deadline = sample.now + 600 }, { deadline = sample.now - 60 }
	open.ui.crew_pick = { [1] = 3 }
	local picked_cold = {}
	for _, pip in Rail.pips(open, list, "needs") or {} do
		picked_cold[pip.pane] = pip
	end
	check("picking a cold member keeps a crew with a warm card line in the sleeve", picked_cold[1].warm and picked_cold[1].tone == "mute")
	-- Closing the members that need you (held for undo) falls the card back
	-- to its lead; a snoozed lead with no cache left has no warm line, so no
	-- sleeve, though the closed W3 is still warm.
	root.snoozed, root.cache = true, { deadline = sample.now - 60 }
	open.ui.close_held = { [3] = true, [4] = true }
	local held = {}
	for _, pip in Rail.pips(open, list, "needs") or {} do
		held[pip.pane] = pip
	end
	check("a crew fallen back to a cold snoozed lead is out of the sleeve", held[1] ~= nil and not held[1].warm)
	open.ui.close_held, root.snoozed, root.cache = nil, nil, nil
	-- No pointer rows: the crew's working members are no card of the working
	-- lane, and the crew card's lamps show their lanes.
	local working = Model.lane(list, "working")
	check("the crew's working members are no card of the working lane: it has no pip for them", #working == 0 and Rail.pips(context(list, 10), list, "working") == nil)
	local lanes_root = Lanes.render(context(list, 10))
	check("no pointer row; the crew card has a lamp per worker", #Fake.by_class(lanes_root, "ar-crew-pointer") == 0
		and #Fake.by_class(lanes_root, "ar-crew-dot") == 3 and #Fake.by_class(lanes_root, "ar-rail") == 1)
end

T.done()
