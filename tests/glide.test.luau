--!nonstrict
-- Run with: luau tests/glide.test.luau
local C = require("../lib/contracts")
local Glide = require("../lib/glide")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local function clone(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for k, v in value do result[k] = clone(v) end
	return result
end
local function context(list, open)
	return {
		list = list, now = sample.now,
		ui = { view = "agents", lane = "needs", open = open, cursor = { needs = open }, drafts = {}, gen = "g1", counter = 1 },
		settings = { stack = false, quick = C.read_quick(nil), steers = C.read_steers(nil) },
	}
end
local function start()
	local state = Glide.new()
	local before = clone(sample.list)
	local ctx = context(before, 101)
	Glide.decorate(state, ctx, 0)
	Lanes.render(ctx)
	local original = state.seen.node
	local after = clone(before)
	for _, a in after.agents do
		if a.pane == 101 then a.lane, a.state = "working", "working" end
	end
	assert(Glide.note(state, before, after, { needs = { 102, 101, 104, 103 } }, ctx.ui, {}, 100))
	ctx = context(after, 104)
	Glide.apply(state, ctx.ui)
	return state, before, after, ctx, original
end
local function unique(node)
	local keys = {}
	for _, child in node.c or {} do
		local key = child.p and child.p.key
		if key ~= nil then assert(not keys[key], "duplicate child key: " .. key); keys[key] = true end
		unique(child)
	end
end

local state, before, after, ctx, original = start()
Glide.decorate(state, ctx, 200)
local during = Lanes.render(ctx)
unique(during)
local ghosts = Fake.by_class(during, "is-glide-ghost")
assert(#ghosts == 1 and Fake.text(ghosts[1]) == Fake.text(original), "the outgoing card keeps its complete rendered content")
assert(Fake.by_key(during, "a104") and not Fake.has_class(Fake.by_key(during, "a104"), "is-open"), "the successor waits for the old card")
assert(Fake.has_class(ghosts[1], "glide-wide-right") and Fake.has_class(ghosts[1], "glide-narrow-down"), "the move follows the layout")
assert(not Fake.has_class(original, "is-glide-ghost"), "decorating must not mutate the snapshot")
ctx = context(after, 104)
Glide.decorate(state, ctx, 420)
local finished = Lanes.render(ctx)
assert(#Fake.by_class(finished, "is-glide-ghost") == 0)
assert(Fake.has_class(Fake.by_key(finished, "a104"), "is-open"), "the successor opens at the exit boundary")
assert(ctx.glide_caught == "working", "the destination tab receives the card")
print("ok   outgoing content, layout direction and delayed handoff")

state, before, after, ctx = start()
ctx.list = before -- returns before its first move ends
Glide.decorate(state, ctx, 250)
unique(Lanes.render(ctx))
assert(state.move == nil and ctx.glide_ghost == nil, "returning to the old lane must not duplicate its key")
print("ok   a rapid return removes the ghost")

for _, change in { "selection", "projects", "removed", "filtered" } do
	state, before, after, ctx = start()
	if change == "selection" then ctx.ui.open = 103
	elseif change == "projects" then ctx.ui.view = "projects"
	elseif change == "removed" then ctx.list = { agents = {} }
	else ctx.visible = { agents = {} } end
	Glide.decorate(state, ctx, 200)
	assert(ctx.glide_ghost == nil and ctx.glide_hold == nil, change .. " must cancel outgoing motion")
	ctx = context(after, 104)
	Glide.decorate(state, ctx, 250)
	assert(ctx.glide_ghost == nil, "a cancelled move must not reappear")
end
print("ok   selection, view, disappearance and filter cancellation")

state, before, after, ctx = start()
local fresh = Glide.new()
local ui = context(before, 101).ui
assert(not Glide.note(fresh, nil, after, {}, ui, {}, 100), "a reload does not animate")
assert(not Glide.note(state, before, after, { needs = {101} }, ui, { [101] = 90 }, 100), "dismiss has its own animation")
ui.open = 102
assert(not Glide.note(state, before, after, { needs = {101,102} }, ui, {}, 100), "a closed card does not trigger glide")
Glide.decorate(fresh, context(after, 104), 200)
assert(fresh.move == nil, "rosters must not share motion")
ctx = context(after, 104)
Glide.decorate(state, ctx, 2900)
assert(state.move == nil and ctx.glide_came == nil, "motion expires without stored UI state")
print("ok   reload, dismiss, closed cards, independent rosters and expiry")

state, before, after, ctx = start()
Glide.decorate(state, ctx, 420)
Lanes.render(ctx) -- 104 is the successor, still entering
local next_list = clone(after)
for _, a in next_list.agents do
	if a.pane == 104 then a.lane, a.state = "working", "working" end
end
assert(Glide.note(state, after, next_list, { needs = {102,104,103} }, ctx.ui, {}, 500))
ctx = context(next_list, 103)
Glide.apply(state, ctx.ui)
Glide.decorate(state, ctx, 550)
local outgoing = Fake.by_class(Lanes.render(ctx), "is-glide-ghost")[1]
assert(outgoing ~= nil and not Fake.has_class(outgoing, "is-glide-handed"), "a second move must replace the first animation")
print("ok   a successor can leave during its entrance")

-- The last card of its lane takes the selection along: it opens in its new
-- lane while its ghost leaves, and no successor is held or handed.
state, before, after = start()
ctx = context(after, 101)
ctx.ui.lane, ctx.ui.cursor = "working", { working = 101 }
Glide.apply(state, ctx.ui)
Glide.decorate(state, ctx, 200)
local followed = Lanes.render(ctx)
unique(followed)
assert(#Fake.by_class(followed, "is-glide-ghost") == 1 and ctx.glide_hold == nil, "the ghost leaves and nothing is held")
local moved = Fake.by_key(Fake.by_key(followed, "working"), "a101")
assert(moved ~= nil and Fake.has_class(moved, "is-open") and Fake.has_class(moved, "is-glide-came"), "the card opens in its new lane at once")
ctx = context(after, 101)
ctx.ui.lane, ctx.ui.cursor = "working", { working = 101 }
Glide.decorate(state, ctx, 420)
assert(ctx.glide_handed == nil and state.move ~= nil and not state.move.cancelled, "the followed card is not handed a successor's slide")
print("ok   the lane's last card takes the selection along")
