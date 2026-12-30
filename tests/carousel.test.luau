--!nonstrict
-- Run with: luau tests/carousel.test.luau
-- lib/carousel.luau: the distance classes, the roll a step starts and when it
-- ends, the place of the open card, the reveal's alignment and what a list
-- update compares to place the open card again; then the lanes it draws
-- through the fake `tern.ui`, and the layout transition of a lane move.
local C = require("../lib/contracts")
local Carousel = require("../lib/carousel")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
local Model = require("../lib/model")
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

local function context(open: number?)
	return {
		list = clone(sample.list),
		now = sample.now,
		ui = { view = "agents", lane = "needs", open = open, cursor = { needs = open }, drafts = {}, gen = "g1", counter = 1 },
		settings = { actions = C.default_actions() },
	}
end

-- Distance classes -------------------------------------------------------------------------------
do
	local view = { seen = {} }
	check("no distance, no class", Carousel.classes(view, "a1", nil) == "")
	check("the open card is level 0, no side", Carousel.classes(view, "a5", 0) == " cs cs-n0")
	check("above and below by sign", Carousel.classes(view, "a4", -1) == " cs cs-n1 cs-above" and Carousel.classes(view, "a6", 2) == " cs cs-n2 cs-below")
	check("the level stops at 3", Carousel.classes(view, "a9", 7) == " cs cs-n3 cs-below" and Carousel.level(-12) == 3)
	check("each drawn line is seen with its distance", view.seen.a5 == 0 and view.seen.a4 == -1 and view.seen.a9 == 7 and view.seen.a1 == nil)
	check("without a view the classes still come", Carousel.classes(nil, "a1", 1) == " cs cs-n1 cs-below")
end

-- The roll ---------------------------------------------------------------------------------------
do
	local state = Carousel.new()
	state.seen = { a1 = -1, a2 = 0, a3 = 1, a4 = 2, p1 = 3 }
	check("no roll without an open card", not Carousel.step(state, nil, 3, 1000))
	check("no roll to the open card itself", not Carousel.step(state, 2, 2, 1000))
	check("no roll to a card outside the stack (another lane, another project card)", not Carousel.step(state, 2, 9, 1000))
	check("no roll from a card that was not drawn open", not Carousel.step(state, 3, 4, 1000))
	check("a step within the stack rolls it", Carousel.step(state, 2, 3, 1000) and state.roll ~= nil and state.roll.tag == "cs-roll-a" and state.roll.prev.a3 == 1)
	local first = state.roll
	check("a second quick step takes the other tag, so it replays", Carousel.step(state, 2, 1, 1100) and state.roll.tag == "cs-roll-b" and state.roll ~= first)
	check("a quick second step plays one speed faster", state.roll.speed == 1 and state.roll.ms < first.ms and first.speed == 0)
	Carousel.step(state, 2, 3, 1100 + Carousel.QUICK_GAP)
	Carousel.step(state, 2, 1, 1200 + Carousel.QUICK_GAP)
	check("quick steps stop at the last speed", state.roll.speed == #Carousel.SPEEDS - 1)
	Carousel.step(state, 2, 3, 1201 + 2 * Carousel.QUICK_GAP)
	check("a slower step plays at the first speed again", state.roll.speed == 0 and state.roll.ms == Carousel.MS)
	local quick = Carousel.new()
	quick.seen = { a1 = -1, a2 = 0, a3 = 1 }
	Carousel.step(quick, 2, 3, 0)
	Carousel.step(quick, 2, 3, 100)
	local qctx = context(3)
	Carousel.decorate(quick, qctx, 110)
	qctx.carousel.lane = "needs"
	check("a quicker roll's lines carry its speed class", Carousel.classes(qctx.carousel, "a3", 0) == " cs cs-n0 cs-from-b1 cs-j9 cs-roll-b cs-q1")
	check("a quicker roll ends sooner", (function()
		local later = context(3)
		Carousel.decorate(quick, later, 100 + Carousel.SPEEDS[2] + 40)
		return later.carousel.roll == nil
	end)())

	-- The next render: the lines whose level or side changed play from where they were.
	local ctx = context(3)
	state.roll = first
	Carousel.decorate(state, ctx, 1100)
	local view = ctx.carousel
	view.lane = "needs" -- the sample's panes are not these: the agents view's lane
	check("the render carries the roll while it plays", view.roll == first)
	check("the new open card plays from below level 1", Carousel.classes(view, "a3", 0) == " cs cs-n0 cs-from-b1 cs-j9 cs-roll-a")
	check("the card that closed plays from the open place", Carousel.classes(view, "a2", -1) == " cs cs-n1 cs-above cs-from-o0 cs-j9 cs-roll-a")
	check("a card whose level changed plays from its old level", Carousel.classes(view, "a1", -2) == " cs cs-n2 cs-above cs-from-a1 cs-j9 cs-roll-a")
	check("a card on the same level and side travels too (two places further away)", Carousel.classes(view, "p1", 5) == " cs cs-n3 cs-below cs-from-b3 cs-j6 cs-roll-a")
	check("a card that did not move does not play", Carousel.classes(view, "p1", 3) == " cs cs-n3 cs-below")
	check("a line that was not drawn before does not play", Carousel.classes(view, "a8", 1) == " cs cs-n1 cs-below")
	check("a render resets what was seen", state.seen == view.seen and state.seen.a4 == nil)
	local later = context(3)
	Carousel.decorate(state, later, 1000 + Carousel.MS)
	check("the roll ends after Carousel.MS", later.carousel.roll == nil and state.roll == nil)
	local fresh = Carousel.new()
	local reload = context(3)
	Carousel.decorate(fresh, reload, 0)
	check("a new roster rolls nothing", reload.carousel.roll == nil and not Carousel.step(fresh, 3, 4, 10))
	-- A jump past a card: it changes side on the same level.
	local jump = Carousel.new()
	jump.seen = { a2 = 0, a3 = 1, a4 = 2 }
	Carousel.step(jump, 2, 4, 0)
	local jctx = context(4)
	Carousel.decorate(jump, jctx, 10)
	jctx.carousel.lane = "needs"
	check("a card that changes side plays from its old side", Carousel.classes(jctx.carousel, "a3", -1) == " cs cs-n1 cs-above cs-from-b1 cs-j9 cs-roll-a")
end

-- The places a card travels (carousel.css: `--j` places of a slot) --------------------------------
do
	check("cards on one side start where they were", Carousel.slots(-1, -2) == 1 and Carousel.slots(-3, -2) == -1 and Carousel.slots(2, 1) == 1 and Carousel.slots(1, 2) == -1)
	check("a jump of several cards moves them as many places", Carousel.slots(-1, -4) == 3 and Carousel.slots(5, 1) == 4)
	check("the old open card starts behind the open card at its own edge", Carousel.slots(0, -1) == 1 and Carousel.slots(0, -3) == 3 and Carousel.slots(0, 1) == -1 and Carousel.slots(0, 4) == -4)
	check("the card that becomes the open one comes from above by its distance", Carousel.slots(-1, 0) == -1 and Carousel.slots(-3, 0) == -3)
	check("and from below by one place only (the old open card's room is gone at once)", Carousel.slots(1, 0) == 1 and Carousel.slots(6, 0) == 1)
	check("a card that crosses the open card starts behind it", Carousel.slots(2, -1) == 1 and Carousel.slots(-1, 2) == -2 and Carousel.slots(1, -2) == 2)
	check("a long jump travels at most Carousel.MAX_SLOTS", Carousel.slots(-20, -1) == -Carousel.MAX_SLOTS and Carousel.slots(1, 30) == -Carousel.MAX_SLOTS and Carousel.slots(0, -40) == Carousel.MAX_SLOTS)
	-- A jump of three cards: every card carries its own number of places.
	local state = Carousel.new()
	state.seen = { a1 = -1, a2 = 0, a3 = 1, a4 = 2, a5 = 3 }
	Carousel.step(state, 2, 5, 0)
	local ctx = context(5)
	Carousel.decorate(state, ctx, 10)
	ctx.carousel.lane = "needs"
	check("the card jumped to rises one place", Carousel.classes(ctx.carousel, "a5", 0) == " cs cs-n0 cs-from-b3 cs-j9 cs-roll-a")
	check("the old open card starts three places down", Carousel.classes(ctx.carousel, "a2", -3) == " cs cs-n3 cs-above cs-from-o0 cs-j11 cs-roll-a")
	check("the card above moves three places", Carousel.classes(ctx.carousel, "a1", -4) == " cs cs-n3 cs-above cs-from-a1 cs-j11 cs-roll-a")
	-- The projects view's lines only zoom and fade (no lane in the view).
	local pctx = context(5)
	pctx.ui.view, pctx.ui.open_in_projects = "projects", true
	local pstate = Carousel.new()
	pstate.seen = { a1 = -1, a2 = 0, a3 = 1 }
	Carousel.step(pstate, 2, 3, 0)
	Carousel.decorate(pstate, pctx, 10)
	check("a project card's lines roll without travelling", Carousel.classes(pctx.carousel, "a2", -1) == " cs cs-n1 cs-above cs-from-o0 cs-roll-a" and Carousel.classes(pctx.carousel, "a3", 0) == " cs cs-n0 cs-from-b1 cs-roll-a")
end

-- The tick: the lane's `2 of 6` -----------------------------------------------------------------
do
	local state = Carousel.new()
	state.seen = { a2 = 0, a3 = 1 }
	Carousel.step(state, 2, 3, 0)
	local ctx = context(3)
	Carousel.decorate(state, ctx, 10)
	ctx.carousel.lane = "needs"
	check("a step to the next card ticks in from below", Carousel.tick(ctx, "needs") == " cs-tk-n-a")
	check("only the lane with the open card ticks", Carousel.tick(ctx, "working") == "")
	local back = Carousel.new()
	back.seen = { a2 = -1, a3 = 0 }
	Carousel.step(back, 3, 2, 0)
	local bctx = context(2)
	Carousel.decorate(back, bctx, 10)
	bctx.carousel.lane = "needs"
	check("a step to the previous card ticks in from above", Carousel.tick(bctx, "needs") == " cs-tk-p-a")
	local idle = context(3)
	Carousel.decorate(Carousel.new(), idle, 10)
	check("no step, no tick", Carousel.tick(idle, "needs") == "")
end

-- Place in the visible lane --------------------------------------------------------------------
do
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	local ctx = context(needs[2].pane)
	Carousel.decorate(Carousel.new(), ctx, 0)
	check("the open card's lane and place", ctx.carousel.lane == "needs" and ctx.carousel.at == 2)
	check("the place only in that lane", Carousel.place(ctx, "needs") == 2 and Carousel.place(ctx, "working") == nil)
	local projects = context(needs[2].pane)
	projects.ui.view = "projects"
	projects.ui.open_in_projects = true
	Carousel.decorate(Carousel.new(), projects, 0)
	check("the projects view has no lane place", projects.carousel.lane == nil)
	local filtered = context(needs[2].pane)
	filtered.visible = { agents = {}, facts = filtered.list.facts }
	Carousel.decorate(Carousel.new(), filtered, 0)
	check("a filter that hides the open card leaves no active lane", filtered.carousel.lane == nil)
	check("no view at all: no place", Carousel.place({ ui = ctx.ui } :: any, "needs") == nil)
end

-- A list update: the cards above the open one ------------------------------------------------
do
	local orders = { needs = { 4, 7, 9 }, working = { 2, 3 } }
	local came = { needs = { 1, 4, 7, 9 }, working = { 2, 3 } }
	local moved = { needs = { 7, 4, 9 }, working = { 2, 3 } }
	local below = { needs = { 4, 7, 9, 12 }, working = { 2, 3 } }
	check("a card came above", Carousel.shifted(9, orders, came))
	check("a card left above", Carousel.shifted(9, came, orders))
	check("a swap of equal headers keeps the open card in place", not Carousel.shifted(9, orders, moved))
	check("a changed member at the same index counts", Carousel.shifted(9, orders, { needs = { 1, 7, 9 } }))
	check("a new lane with the same slots counts", Carousel.shifted(9, orders, { working = { 4, 7, 9 } }))
	check("a new last edge counts", Carousel.shifted(9, orders, below))
	check("a change below with the same edge does not", not Carousel.shifted(7, orders, below))
	check("a fold above counts", Carousel.shifted(9, orders, orders, nil, nil, nil, { [7] = true }))
	check("a folded header leaving the list takes no second slot", not Carousel.shifted(9, came, orders, nil, nil, { [1] = true }))
	check("a hidden header coming back needs its slot", Carousel.shifted(9, came, came, nil, nil, { [1] = true }))
	check("only visible headers count in a swap", not Carousel.shifted(9, came, moved, nil, nil, { [1] = true }))
	check("a different visible header counts even at the same slot", Carousel.shifted(9, orders, orders, nil, nil, { [4] = true }, { [7] = true }))
	local rows = { agents = { { pane = 4, lane = "needs", state = "parked" } } }
	check("a parked row swapped with a header changes the slots", Carousel.shifted(9, orders, moved, rows, rows))
	check("a reload with no old lane places even the first card", Carousel.shifted(4, {}, orders))
end

do
	local order = { 1, 2, 3, 4, 5, 6, 7, 8 }
	check("a roll through the middle leaves a lane drag alone", not Carousel.correct(order, 4, {}))
	check("a long lane still gets its end correction", Carousel.correct(order, 7, {}) and Carousel.correct(order, 8, {}))
	check("an open without a roll gets its correction", Carousel.correct(order, 4, nil))
end

-- A page or a covered draw has no card. Only the roster that actually
-- drew the card can send its placement, and only once.
do
	local state, other = Carousel.new(), Carousel.new()
	local ctx, frame = context(101), { reveals = {} }
	local path = C.path_card("needs", 101)
	Carousel.request(state, ctx.ui, frame.reveals, { path = path, align = "start" }, true)
	local sent = {}
	local cx = { frame = function(_, ops) table.insert(sent, ops[1][2]) end }
	Carousel.decorate(state, ctx, 0)
	Carousel.drawn(state, ctx, cx, frame)
	Lanes.render(ctx)
	Carousel.drawn(other, ctx, cx, frame)
	check("neither the covered render nor another roster sends it", #sent == 0)
	local ok = pcall(Carousel.drawn, state, ctx, { frame = function() error("frame failed") end }, frame)
	Carousel.drawn(state, ctx, cx, frame)
	Carousel.drawn(state, ctx, cx, frame)
	check("only a successful frame consumes the placement", not ok and #sent == 1 and sent[1] == path)
end

-- The reveal's alignment ---------------------------------------------------------------------
do
	local list = clone(sample.list)
	local ui = { view = "agents", open = 101 }
	local path = C.path_card("needs", 101)
	check("the open card's own reveal is start", Carousel.align(ui, list, path, "nearest") == "start")
	check("another path keeps its alignment", Carousel.align(ui, list, C.path_card("needs", 102), "nearest") == "nearest" and Carousel.align(ui, list, path .. ".reply.editor", "nearest") == "nearest")
	check("start stays start", Carousel.align(ui, list, C.path_card("needs", 102), "start") == "start")
	check("the projects view keeps its alignment", Carousel.align({ view = "projects", open = 101, open_in_projects = true }, list, path, "nearest") == "nearest")
	check("no open card or no list: unchanged", Carousel.align({ view = "agents" }, list, path, "nearest") == "nearest" and Carousel.align(ui, nil, path, "end") == "end")
end

-- The lanes it draws ---------------------------------------------------------------------------
do
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	local ctx = context(needs[2].pane)
	local state = Carousel.new()
	Carousel.decorate(state, ctx, 0)
	Lanes.render(ctx)
	local seen = {}
	for _, agent in needs do
		table.insert(seen, tostring(state.seen["a" .. agent.pane]))
	end
	check("a render records the lane's distances from the open card", table.concat(seen, ",") == "-1,0,1,2", table.concat(seen, ","))
	check("then a step to the next card rolls", Carousel.step(state, needs[2].pane, needs[3].pane, 10))
	-- The step's render: the roll alone moves the cards. Under the layout
	-- transition too, a card moved two ways at two speeds, and under the
	-- glide alone its level's scale snapped in at the glide's end (user,
	-- 2026-11-18: the next card "moves into place then shrinks abruptly").
	local rolling = context(needs[3].pane)
	Carousel.decorate(Carousel.new(), rolling, 0)
	Lanes.render(rolling)
	Carousel.decorate(state, rolling, 20)
	local rolled = Fake.by_key(Lanes.render(rolling), "lanes")
	check("a step's render carries no layout transition", rolled ~= nil and rolling.carousel.roll ~= nil and rolled.p.transition == nil, if rolled ~= nil then "transition=" .. tostring(rolled.p.transition) else "no lanes node")
	Carousel.decorate(state, rolling, 20 + Carousel.MS)
	local after = Fake.by_key(Lanes.render(rolling), "lanes")
	check("the render after the roll carries it again", after ~= nil and rolling.carousel.roll == nil and after.p.transition == "layout")

	-- A lane move under Tern's layout transition (Tern 0.9.27): the lanes
	-- container carries the transition and every agent card a unique stable
	-- motionKey, so the engine glides the card across the lanes itself.
	local moved = clone(sample.list)
	for _, a in moved.agents do
		if a.pane == 101 then
			a.lane, a.state = "working", "working"
		end
	end
	local during = context(104)
	local cs = Carousel.new()
	Carousel.decorate(cs, during, 100)
	Lanes.render(during)
	during.list = moved
	Carousel.decorate(cs, during, 200)
	local root = Lanes.render(during)
	local lanes = Fake.by_key(root, "lanes")
	check("the lanes container carries the layout transition", lanes ~= nil and lanes.p.transition == "layout" and lanes.p.transitionMs == 220, if lanes ~= nil then "transition=" .. tostring(lanes.p.transition) .. " ms=" .. tostring(lanes.p.transitionMs) else "no lanes node")
	local keys: { [string]: boolean } = {}
	local cards = Fake.all(root, function(node)
		return type(node.p.key) == "string" and string.match(node.p.key, "^a%d+$") ~= nil and node.p.motionKey ~= nil
	end)
	local dup: string? = nil
	for _, card in cards do
		if keys[card.p.motionKey] then dup = card.p.motionKey end
		keys[card.p.motionKey] = true
	end
	check("every rendered agent card carries a unique motionKey", dup == nil and next(keys) ~= nil, dup or "no keys")
	local working = Fake.by_key(Fake.by_key(root, "working"), "a101")
	check("the moved card keeps its key in the new lane", working ~= nil and working.p.motionKey == "agent:101")
	check("the successor opens in the old lane at once", Fake.has_class(Fake.by_key(root, "a104"), "is-open"))

	local followed = context(101)
	followed.open_path = C.path_card("needs", 101)
	Carousel.decorate(cs, followed, 100)
	Lanes.render(followed)
	followed.list, followed.ui.lane, followed.open_path = moved, "working", C.path_card("working", 101)
	Carousel.decorate(cs, followed, 200)
	check("the open card glides to a new lane even though its text box changes", Lanes.render(followed).p.transition == "layout")

	-- A card's own entrance or exit (cards.css keyframes) draws without the
	-- transition, so one node never moves two ways at once; a close its undo
	-- time holds out of the lane is not drawn, so the cards round it glide.
	local fx = context(104)
	Carousel.decorate(Carousel.new(), fx, 0)
	Lanes.render(fx)
	local function transition(c: any): string?
		local node = Fake.by_key(Lanes.render(c), "lanes")
		return if node ~= nil then node.p.transition else "no lanes node"
	end
	check("an unchanged render carries the transition", transition(fx) == "layout")
	fx.leaving = { [needs[2].pane] = true }
	check("a card folding out: no transition", transition(fx) == nil)
	fx.held = { [needs[2].pane] = { title = "x", gen = 1 } }
	check("a close its undo time holds out of the lane keeps it", transition(fx) == "layout")
	fx.leaving, fx.held = nil, nil
	fx.arrived = { [needs[2].pane] = true }
	check("an arrival in needs you keeps it (no is-arrived there)", transition(fx) == "layout")
	fx.arrived = { [Model.lane(list, "working")[1].pane] = true }
	check("a card lit by is-arrived outside needs you: no transition", transition(fx) == nil)
	fx.arrived = nil
	fx.started, fx.dropping = { [needs[2].pane] = true }, { [needs[2].pane] = true }
	check("a started card while it drops in: no transition", transition(fx) == nil)
	fx.dropping = nil
	check("a started card after its 320 ms drop-in keeps it", transition(fx) == "layout")
	fx.started = nil
	-- A lane that goes: the lanes take their new columns at once.
	local no_working = clone(sample.list)
	local kept = {}
	for _, a in no_working.agents do
		if a.lane ~= "working" then table.insert(kept, a) end
	end
	no_working.agents = kept
	fx.list = no_working
	check("a render where a lane goes: no transition", transition(fx) == nil)
	check("the next render carries it again", transition(fx) == "layout")
	-- A new pane size (a resize, or the iPhone taking the pane): the lanes
	-- take their new widths at once, and so do the cards.
	fx.ui.settings_cols, fx.ui.settings_rows = 97, 55
	check("a render after a resize: no transition", transition(fx) == nil)
	check("the next render at that size carries it again", transition(fx) == "layout")
	-- A Mac split narrower than the two stacks still shows both lanes (the
	-- one-lane layout follows the window): a lane change keeps the glide.
	fx.ui.settings_cols, fx.ui.settings_rows, fx.ui.return_touch = 70, 40, false
	transition(fx)
	fx.ui.lane = if fx.ui.lane == "needs" then "working" else "needs"
	check("a lane change in a Mac split keeps the transition", transition(fx) == "layout")
	-- The phone shows one lane (lanes.css): the lane a toggle brings in was
	-- `display: none`, and under the transition its cards faded in at full
	-- size, then snapped to their level's scale (user, 2026-11-23). The
	-- toggle's reveal renders again 25 ms later, before Tern draws the
	-- change: that render goes without the transition too.
	fx.ui.settings_cols, fx.ui.settings_rows, fx.ui.return_touch = 45, 44, true
	fx.now_ms = 1000
	transition(fx)
	fx.now_ms = 1300
	check("the phone's pane settles into the transition", transition(fx) == "layout")
	fx.ui.lane = if fx.ui.lane == "needs" then "working" else "needs"
	check("a lane toggle on the phone: no transition", transition(fx) == nil)
	fx.now_ms = 1325
	check("the render 25 ms after the toggle: no transition", transition(fx) == nil)
	fx.now_ms = 1520
	check("a render after the glide's time carries it again", transition(fx) == "layout")
end

-- A card folded at its send shows again above the open card when the send
-- moved nothing: the open card is placed again (roster.luau).
do
	local orders = { needs = { 11, 12, 13 }, working = { 21 } }
	check("a folded card back above the open one", Carousel.returned(12, orders, { [11] = true }, nil))
	check("still folded: nothing moved", not Carousel.returned(12, orders, { [11] = true }, { [11] = true }))
	check("back below the open one: nothing moved", not Carousel.returned(12, orders, { [13] = true }, nil))
	check("left the lane: adopt sees that", not Carousel.returned(12, { needs = { 12, 13 } }, { [11] = true }, nil))
	check("no open card", not Carousel.returned(nil, orders, { [11] = true }, nil))
end

T.done()
