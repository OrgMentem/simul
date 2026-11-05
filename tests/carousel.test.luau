--!nonstrict
-- Run with: luau tests/carousel.test.luau
-- lib/carousel.luau: the distance classes, the roll a step starts and when it
-- ends, the place of the open card, the reveal's alignment and what a list
-- update compares to place the open card again; then the lanes it draws
-- through the fake `tern.ui`, during a glide too.
local C = require("../lib/contracts")
local Carousel = require("../lib/carousel")
local Fake = require("./helpers/fake_ui")
local Glide = require("../lib/glide")
local Lanes = require("../lib/v_lanes")
local Model = require("../lib/model")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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

local function context(open: number?, quiet: boolean?)
	return {
		list = clone(sample.list),
		now = sample.now,
		ui = { view = "agents", lane = "needs", open = open, cursor = { needs = open }, drafts = {}, gen = "g1", counter = 1 },
		settings = { stack = false, quiet = quiet == true, quick = C.read_quick(nil), steers = C.read_steers(nil) },
	}
end

-- Distance classes -------------------------------------------------------------------------------
do
	local view = { seen = {}, quiet = false }
	check("no distance, no class", Carousel.classes(view, "a1", nil) == "" and Carousel.classes(view, "a1", nil, false) == "")
	check("a quiet card is cs-quiet alone", Carousel.classes(view, "a1", nil, true) == " cs-quiet")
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

	-- The next render: the lines whose level or side changed play from where they were.
	local ctx = context(3)
	state.roll = first
	Carousel.decorate(state, ctx, 1100)
	local view = ctx.carousel
	check("the render carries the roll while it plays", view.roll == first)
	check("the new open card plays from below level 1", Carousel.classes(view, "a3", 0) == " cs cs-n0 cs-from-b1 cs-roll-a")
	check("the card that closed plays from the open place", Carousel.classes(view, "a2", -1) == " cs cs-n1 cs-above cs-from-o0 cs-roll-a")
	check("a card whose level changed plays from its old level", Carousel.classes(view, "a1", -2) == " cs cs-n2 cs-above cs-from-a1 cs-roll-a")
	check("a line on the same level and side does not play", Carousel.classes(view, "p1", 5) == " cs cs-n3 cs-below")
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
	check("a card that changes side plays from its old side", Carousel.classes(jctx.carousel, "a3", -1) == " cs cs-n1 cs-above cs-from-b1 cs-roll-a")
end

-- Place, quiet and the root class --------------------------------------------------------------
do
	local list = clone(sample.list)
	local needs = Model.lane(list, "needs")
	local ctx = context(needs[2].pane, true)
	Carousel.decorate(Carousel.new(), ctx, 0)
	check("the open card's lane and place", ctx.carousel.lane == "needs" and ctx.carousel.at == 2)
	check("the place only in that lane", Carousel.place(ctx, "needs") == 2 and Carousel.place(ctx, "working") == nil)
	check("quiet with a card open and the setting on", ctx.carousel.quiet and Carousel.root_class(ctx) == " is-cs-quiet")
	local off = context(needs[2].pane, false)
	Carousel.decorate(Carousel.new(), off, 0)
	check("not quiet with the setting off", not off.carousel.quiet and Carousel.root_class(off) == "")
	local projects = context(needs[2].pane, true)
	projects.ui.view = "projects"
	projects.ui.open_in_projects = true
	Carousel.decorate(Carousel.new(), projects, 0)
	check("the projects view has no lane place and is never quiet", projects.carousel.lane == nil and not projects.carousel.quiet)
	local filtered = context(needs[2].pane, true)
	filtered.visible = { agents = {}, facts = filtered.list.facts }
	Carousel.decorate(Carousel.new(), filtered, 0)
	check("a filter that hides the open card: no place, not quiet", filtered.carousel.lane == nil and not filtered.carousel.quiet)
	check("no view at all: no place, no root class", Carousel.place({ ui = ctx.ui } :: any, "needs") == nil and Carousel.root_class({ ui = ctx.ui } :: any) == "")
end

-- A list update: the cards above the open one ------------------------------------------------
do
	local orders = { needs = { 4, 7, 9 }, working = { 2, 3 } }
	check("the cards above the open one, joined", Carousel.above(9, orders) == "4,7")
	check("the first card has nothing above", Carousel.above(4, orders) == "" and Carousel.above(2, orders) == "")
	check("no open card, or one no lane holds: nil", Carousel.above(nil, orders) == nil and Carousel.above(5, orders) == nil)
	local came = { needs = { 1, 4, 7, 9 }, working = { 2, 3 } }
	local moved = { needs = { 7, 4, 9 }, working = { 2, 3 } }
	local below = { needs = { 4, 7, 9, 12 }, working = { 2, 3 } }
	check("a card that came above changes it", Carousel.above(9, came) ~= Carousel.above(9, orders))
	check("cards that swapped above change it", Carousel.above(9, moved) ~= Carousel.above(9, orders))
	check("a card that came below does not", Carousel.above(9, below) == Carousel.above(9, orders))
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

	-- A glide: the open card leaves for another lane; its ghost keeps its
	-- place, so the cards around it keep their distances, and the card that
	-- comes after it is held closed.
	local glide = Glide.new()
	local before = clone(sample.list)
	local gctx = context(101)
	Glide.decorate(glide, gctx, 0)
	Carousel.decorate(Carousel.new(), gctx, 0)
	Lanes.render(gctx)
	local after = clone(before)
	for _, a in after.agents do
		if a.pane == 101 then
			a.lane, a.state = "working", "working"
		end
	end
	assert(Glide.note(glide, before, after, { needs = { 102, 101, 104, 103 } }, gctx.ui, {}, 100))
	local during = context(104)
	during.list = after
	Glide.apply(glide, during.ui)
	Glide.decorate(glide, during, 200)
	local cs = Carousel.new()
	Carousel.decorate(cs, during, 200)
	local root = Lanes.render(during)
	local ghost = Fake.by_class(root, "is-glide-ghost")[1]
	check("the ghost keeps the open card's classes", ghost ~= nil and Fake.has_class(ghost, "cs-n0"))
	check("the cards around the ghost keep their distances", cs.seen.a102 == -1 and cs.seen.a104 == 1 and cs.seen.a103 == 2, string.format("%s %s %s", tostring(cs.seen.a102), tostring(cs.seen.a104), tostring(cs.seen.a103)))
	check("the held card is drawn closed beside its ghost", not Fake.has_class(Fake.by_key(root, "a104"), "is-open"))
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
