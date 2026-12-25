--!strict
-- Run with: luau tests/arrival.test.luau
-- lib/arrival.luau: the tap guard's lane hold (a card that would come into
-- the needs-you lane keeps its last place while the thumb moves), the
-- banner's side, its arming and its way out, the queue on one side, and the
-- next card that is itself new (no banner, its own header marked).
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local Arrival = require("../lib/arrival")

-- A clock the test moves, and timers that only record (the renders they ask
-- for change nothing a test reads).
local clock = 0
local stub = {
	now = function(): number
		return clock
	end,
	timer = function(_ms: number, _fn: () -> ()) end,
}
getfenv(Arrival.view).tern = stub

local T = require("./helpers/check")
local check = T.check

local function clone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = clone(item)
	end
	return setmetatable(out, getmetatable(value))
end

local SETTINGS = { palette = "multicolour", actions = C.default_actions() }

local function roster_of(open: number?): any
	local list = clone(sample.list)
	return {
		pane = 1,
		arrival = Arrival.new(),
		list = list,
		cx = { render = function() end },
		ui = { view = "agents", lane = "needs", open = open, cursor = { needs = open }, drafts = {} },
	}
end

local function ctx_of(roster: any): any
	return { list = roster.list, ui = roster.ui, settings = SETTINGS, now = sample.now }
end

local function by_pane(list: any, pane: number): any
	for _, agent in list.agents do
		if agent.pane == pane then
			return agent
		end
	end
	error("no agent " .. pane)
end

local function classes(node: any, class: string): { any }
	return if node == nil then {} else Fake.by_class(node, class)
end

-- A lane card as Card.member draws it (its `main` button holds the header
-- row `head`), with the arrival Arrival.decorate places in it.
local function card_fx(ctx: any, agent: any, d: number): any
	local head = U.div("ar-card-head", {}, "head")
	local kids = { U.el("button", { key = "main", class = "ar-card-main" }, { head }) }
	Arrival.decorate(ctx, agent, d, kids, head)
	return U.el("div", { class = "ar-card", key = "a" .. agent.pane }, kids)
end

-- The needs-you lane of the sample, in order: 102, 101, 104, 103.

-- The lane hold.
do
	local roster = roster_of(102)
	local after = clone(roster.list)
	after.rev = 43
	local moved = by_pane(after, 105)
	moved.lane, moved.state = "needs", "idle"
	after.facts.counts.needs, after.facts.counts.working = 5, 2
	clock = 10000
	Arrival.touch(roster)
	clock = 10400
	local take, again = Arrival.hold(roster, after, "g:43")
	local held = if take ~= nil then by_pane(take, 105) else nil
	check("while the thumb moves, a card that would come into the queue keeps its last place", take ~= nil and again and held ~= nil and held.lane == "working")
	check("the held copy counts it where it was, so the tab title waits too", take ~= nil and take.facts.counts.needs == 4 and take.facts.counts.working == 3)
	check("the held copy's rev is not the window's, so the list is read again", take ~= nil and take.rev ~= 43)
	check("the window's list itself is untouched", by_pane(after, 105).lane == "needs" and after.facts.counts.needs == 5)
	roster.list = take
	clock = 10650
	local again_take, again2 = Arrival.hold(roster, after, "g:43")
	check("the same list a look later is not taken in again while held", again_take == nil and again2)
	clock = 11400
	local real, again3 = Arrival.hold(roster, after, "g:43")
	check("a second without a tap or key, the card comes in", real == after and not again3)
	-- A crew root shown in the queue for its member counts in its own lane.
	local crew = clone(after)
	crew.rev = 44
	by_pane(crew, 106).lane = "needs"
	;(by_pane(crew, 106) :: any).own_lane = "working"
	clock = 12000
	Arrival.touch(roster)
	clock = 12200
	local copy = Arrival.hold(roster, crew, "g:44")
	check("a held crew root counts in its own lane", copy ~= nil and copy.facts.counts.needs == 4 and copy.facts.counts.working == 3,
		if copy ~= nil then tostring(copy.facts.counts.needs) .. "/" .. tostring(copy.facts.counts.working) else "nil")
	roster.ui.sheet = { kind = "settings" }
	clock = 20000
	Arrival.touch(roster)
	local open_sheet = Arrival.hold(roster, after, "g:44")
	check("with a sheet over the lane, nothing waits", open_sheet == after)
end

-- The banner: its side, the still lane it waits for, its arming, its way out.
do
	local roster = roster_of(101)
	clock = 0
	Arrival.touch(roster)
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 103, 100)
	Arrival.note(roster, 102, 100)
	clock = 600
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local next_card = by_pane(roster.list, 104)
	check("a banner waits while the thumb moved in the last second", #classes(card_fx(ctx, next_card, 1), "ar-ld-ban") == 0)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local fx = card_fx(ctx, next_card, 1)
	local bans = classes(fx, "ar-ld-ban")
	local side: { [string]: string } = {}
	for _, ban in bans do
		side[if Fake.has_class(ban, "is-l") then "l" else "r"] = Fake.text(ban)
	end
	check("on a still lane the banners show on the next card's header: below the open card right, above it left",
		#bans == 2 and string.find(side.r or "", "Rebuild", 1, true) ~= nil and string.find(side.l or "", "Publish", 1, true) ~= nil)
	check("the next card's header makes room for both", Arrival.card_class(ctx, next_card, 1) == " ar-ld-host ar-ld-split-l ar-ld-split-r ar-ld-lit")
	check("the banners sit in the next card's header row, so they cover the header alone", #classes(Fake.by_key(fx, "head"), "ar-ld-ban") == 2)
	check("a banner takes no taps in its first half second", #classes(fx, "ar-ld-hit") == 0)
	clock = 1650
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local hits = classes(card_fx(ctx, next_card, 1), "ar-ld-hit")
	local acts = {}
	for _, hit in hits do
		table.insert(acts, Fake.act(hit) or "")
	end
	table.sort(acts)
	check("then its hit sphere taps the new card's header", table.concat(acts, ",") == "head=102,head=103", table.concat(acts, ","))
	clock = 1100 + 6000 + 200
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	fx = card_fx(ctx, next_card, 1)
	check("on its way out the banner still takes taps", #classes(fx, "is-out") >= 1 and #classes(fx, "ar-ld-hit") == 2)
	check("and the header gets its whole width back", not string.find(Arrival.card_class(ctx, next_card, 1), "split", 1, true))
	clock = 1100 + 6000 + 440 + 300 + 50
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("after the way out and its tail, the banner and its hit sphere are gone", #classes(card_fx(ctx, next_card, 1), "ar-ld-ban") == 0
		and #classes(card_fx(ctx, next_card, 1), "ar-ld-hit") == 0)
end

-- A crew's card arrives for the member it stands for: its banner has the
-- crew's title and that member's word and tone (the root keeps its own
-- reason, Links.project).
do
	local roster = roster_of(101)
	local list = roster.list
	local root, member = by_pane(list, 106), by_pane(list, 103)
	root.own_lane, root.lane, root.crew = root.lane, "needs", 106
	member.crew, member.hidden_in_crew = 106, true
	list.crews = { { root = 106, members = { 106, 103 }, needs = { 103 }, lane = "needs", edges = {} } }
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 106, 100)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local ban = classes(card_fx(ctx, by_pane(list, 104), 1), "ar-ld-ban")[1]
	local Model = require("../lib/model")
	local tone = require("../lib/palette").mark(SETTINGS.palette, member.reason).tone
	check("a crew's banner has its title and its most urgent member's word and tone", ban ~= nil and Fake.has_class(ban, "is-t-" .. tone)
		and string.find(Fake.text(ban), "Parse", 1, true) ~= nil and string.find(Fake.text(ban), Model.reason_label(member) :: string, 1, true) ~= nil,
		if ban ~= nil then Fake.text(ban) .. " / " .. tostring(ban.p.class) else "no banner")
end

-- A crew's card keeps its crew's place in the queue while the hold keeps
-- out the member that now needs you (Arrival.hold keeps that member's last
-- row, with no place yet, and the crews of the list in hand).
do
	local Model = require("../lib/model")
	local roster = roster_of(102)
	local before = roster.list
	local root = by_pane(before, 106)
	root.own_lane, root.lane, root.crew = root.lane, "needs", 106
	for _, pane in { 104, 105 } do
		local member = by_pane(before, pane)
		member.crew, member.hidden_in_crew = 106, true
	end
	for pane, queue in { [104] = 1, [102] = 2, [101] = 3, [103] = 4 } do by_pane(before, pane).queue = queue end
	before.crews = { { root = 106, members = { 106, 104, 105 }, needs = { 104 }, lane = "needs", edges = {}, queue = 1 } }
	local function order(list: any): string
		local out = {}
		for _, agent in Model.lane(list, "needs") do table.insert(out, tostring(agent.pane)) end
		return table.concat(out, ",")
	end
	check("the crew stands at its crew's place in the queue", order(before) == "106,102,101,103", order(before))
	-- 104 goes back to work and 105 asks, first in the queue, in one list.
	local after = clone(before)
	after.rev = 45
	local back, asks = by_pane(after, 104), by_pane(after, 105)
	back.lane, back.state, back.reason, back.queue = "working", "working", nil, nil
	asks.lane, asks.state, asks.reason, asks.queue = "needs", "idle", { kind = "asks", source = "rules" }, 1
	after.crews = { { root = 106, members = { 106, 104, 105 }, needs = { 105 }, lane = "needs", edges = {}, queue = 1 } }
	clock = 30000
	Arrival.touch(roster)
	clock = 30200
	local held = Arrival.hold(roster, after, "g:45")
	check("while the hold keeps 105's last row, the crew keeps its first place", held ~= nil and by_pane(held, 105).lane == "working"
		and order(held) == "106,102,101,103", if held ~= nil then order(held) else "nil")
	-- A focus view projects the held copy's rows again (its crews come from
	-- spawn lineage): the lead needs you too (behind 101), and the crew keeps
	-- its first place there as well.
	for _, list in { before, after } do
		local lead = by_pane(list, 106)
		lead.own_lane, lead.state, lead.reason, lead.queue, lead.omp_session = "needs", "idle", { kind = "done", source = "rules" }, 3, "lead"
		by_pane(list, 101).queue, by_pane(list, 103).queue = 4, 5
		for _, pane in { 104, 105 } do
			local member = by_pane(list, pane)
			member.lineage, member.reports_to = { parent_session = "lead", parent_pane = 106, reports_to = "parent", spawn_id = "sp" .. pane, at = 1 }, "parent"
		end
		for _, agent in list.agents do agent.spheres = { "dev" } end
	end
	after.crews[1].needs = { 105, 106 }
	clock = 40000
	Arrival.touch(roster)
	clock = 40200
	local held_again = Arrival.hold(roster, after, "g:46")
	local focused = require("../lib/focus_view").list(held_again, { "dev" }, nil)
	check("a focus view of the held copy keeps the crew's first place", focused ~= nil and order(focused :: any) == "106,102,101,103",
		if focused ~= nil then order(focused :: any) else "nil")
	-- So it does when the member that now needs you is new: the hold leaves
	-- it out of the copy altogether.
	local fresh = clone(before)
	fresh.rev = 47
	local gone = by_pane(fresh, 104)
	gone.lane, gone.state, gone.reason, gone.queue = "working", "working", nil, nil
	local new = clone(by_pane(fresh, 105))
	new.pane, new.lane, new.state, new.reason, new.queue = 111, "needs", "idle", { kind = "asks", source = "rules" }, 1
	new.lineage = { parent_session = "lead", parent_pane = 106, reports_to = "parent", spawn_id = "sp111", at = 1 }
	table.insert(fresh.agents, new)
	fresh.crews = { { root = 106, members = { 106, 104, 105, 111 }, needs = { 111, 106 }, lane = "needs", edges = {}, queue = 1 } }
	clock = 50000
	Arrival.hold(roster, before, "g:still")
	Arrival.touch(roster)
	clock = 50200
	local held_new = Arrival.hold(roster, fresh, "g:47")
	local focused_new = require("../lib/focus_view").list(held_new, { "dev" }, nil)
	check("a focus view keeps it too while the hold leaves a new member out", held_new ~= nil and not pcall(by_pane, held_new, 111)
		and focused_new ~= nil and order(focused_new :: any) == "106,102,101,103", if focused_new ~= nil then order(focused_new :: any) else "nil")
end

-- A banner on its way out whose header moves (a roll, or a card that lands
-- under the open one) is over: it never comes back with a new hold.
do
	local roster = roster_of(101)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 103, 100)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	clock = 1100 + 6000 + 100
	roster.ui.open = 102
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	clock = 1100 + 6000 + 2000
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("a banner that ran its hold never shows again once its header moved", #classes(card_fx(ctx, by_pane(roster.list, 101), 1), "ar-ld-ban") == 0)
end

-- An agent that lands again after it left the lane is a new landing: its
-- banner shows, whatever the last one did.
do
	local roster = roster_of(101)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 103, 100)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	clock = 1100 + 6000 + 100
	roster.ui.open = 102
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local away = clone(roster.list)
	by_pane(away, 103).lane = "working"
	clock = 9000
	roster.list = away
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	roster.list = clone(sample.list)
	roster.ui.open = 101
	clock = 10000
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 103, 10000)
	clock = 11500
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("an agent that lands again gets its banner again", #classes(card_fx(ctx, by_pane(roster.list, 104), 1), "ar-ld-ban") == 1)
end

-- A list change that moves an armed banner's header (another card left or
-- came in) keeps its hit sphere there a moment: a tap already on its way still
-- opens the card it was for. A move by input (a step) keeps none.
do
	local roster = roster_of(101)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 102, 100)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	clock = 1700
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local moved = clone(roster.list)
	by_pane(moved, 104).lane = "working"
	roster.list = moved
	clock = 1800
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local function acts(node: any): string
		local out = {}
		for _, hit in classes(node, "ar-ld-hit") do
			table.insert(out, (hit.p.key or "") .. ":" .. (Fake.act(hit) or ""))
		end
		table.sort(out)
		return table.concat(out, ",")
	end
	local now_next = by_pane(roster.list, 103)
	check("a banner moved by a list change leaves its hit sphere for a moment", string.find(acts(card_fx(ctx, now_next, 1)), "ghost-102:head=102", 1, true) ~= nil, acts(card_fx(ctx, now_next, 1)))
	clock = 2400
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("then only the banner's own hit sphere is left", string.find(acts(card_fx(ctx, now_next, 1)), "ghost", 1, true) == nil and string.find(acts(card_fx(ctx, now_next, 1)), "head=102", 1, true) ~= nil, acts(card_fx(ctx, now_next, 1)))
	roster.ui.open = 102
	clock = 4000
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("opening the card ends its arrival", ctx.arrival == nil or ctx.arrival.items[102] == nil)
end

-- When the next card leaves and the banners move to the open card itself, no
-- kept hit sphere goes with them: that place showed no banner a moment ago.
do
	local roster = roster_of(104)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 102, 100)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	clock = 1700
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local moved = clone(roster.list)
	by_pane(moved, 103).lane = "working"
	roster.list = moved
	clock = 1800
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local anchor = Arrival.open_anchor(ctx, by_pane(roster.list, 104))
	local ghosts = Fake.all(anchor, function(n: any): boolean
		return type(n.p.key) == "string" and string.find(n.p.key, "ghost", 1, true) ~= nil
	end)
	check("a banner that moves onto the open card leaves no hit sphere there", anchor ~= nil and #ghosts == 0 and #classes(anchor, "ar-ld-hit") == 0)
end

-- One banner a side: a newer landing there waits behind it (+N).
do
	local roster = roster_of(102)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 104, 100)
	Arrival.note(roster, 103, 200)
	clock = 1500
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local fx = card_fx(ctx, by_pane(roster.list, 101), 1)
	local bans = classes(fx, "ar-ld-ban")
	check("the oldest landing on a side shows, with +1 for the one behind it",
		#bans == 1 and string.find(Fake.text(bans[1]), "Test the phone", 1, true) ~= nil and #classes(fx, "ar-ld-more") == 1
		and Fake.text(classes(fx, "ar-ld-more")[1]) == "+1")
end

-- A card that lands right under the open card is the next card itself.
do
	local roster = roster_of(102)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 101, 100)
	clock = 1500
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	local agent = by_pane(roster.list, 101)
	local fx = card_fx(ctx, agent, 1)
	local chip = Arrival.head_chip(ctx, agent)
	check("the next card itself gets no banner and no split", #classes(fx, "ar-ld-ban") == 0 and not string.find(Arrival.card_class(ctx, agent, 1), "split", 1, true))
	check("its own header is marked: an edge and a wash, and new before its pill", #classes(fx, "ar-ld-own") == 1 and chip ~= nil and chip.p.text == "New")
	clock = 100 + 30000
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("nothing is left once its hold and way out are over", ctx.arrival == nil and Arrival.head_chip(ctx, agent) == nil)
end

-- A closed card (its undo time running) or one folded on its way out
-- leaves the lane: its own banner goes, and a banner moves past it to the
-- next card still in the lane.
do
	local roster = roster_of(102)
	clock = 0
	local ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 103, 100)
	clock = 1100
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("a landing below the open card bans on the next card", ctx.arrival ~= nil and ctx.arrival.next == 101 and ctx.arrival.side.r ~= nil)
	clock = 1700
	ctx = ctx_of(roster)
	ctx.held = { [101] = { title = "Publish", gen = 1 } }
	ctx.arrival = Arrival.view(roster, ctx)
	check("a held next card hands the banner on to the card under it", ctx.arrival ~= nil and ctx.arrival.next == 104
		and #classes(card_fx(ctx, by_pane(roster.list, 104), 1), "ar-ld-ban") == 1)
	clock = 2300
	ctx = ctx_of(roster)
	ctx.held = { [103] = { title = "Rebuild", gen = 1 } }
	ctx.arrival = Arrival.view(roster, ctx)
	check("a closed card's banner goes", ctx.arrival == nil)
	clock = 2900
	ctx = ctx_of(roster)
	ctx.arrival = Arrival.view(roster, ctx)
	check("and it does not come back after an undo", ctx.arrival == nil)
	Arrival.note(roster, 104, 3000)
	clock = 4100
	ctx = ctx_of(roster)
	ctx.leaving = { [104] = true }
	ctx.arrival = Arrival.view(roster, ctx)
	check("a card folded on its way out shows no banner", ctx.arrival == nil)
end

-- A needs-you lane left with no card (its last one closed or answered)
-- opens the first card that comes in; a lane that still held a card does not.
do
	local roster = roster_of(nil)
	roster.leaving_at = {}
	roster.order = { needs = { 104, 101 } }
	check("the queue head of a needs lane that had none opens", Arrival.first(roster, { needs = {} }) == 104)
	roster.leaving_at[9] = 1
	check("a card folded on its way out counts as gone", Arrival.first(roster, { needs = { 9 } }) == 104)
	check("a lane that still held a card keeps every card shut", Arrival.first(roster, { needs = { 101 } }) == nil)
	roster.ui.open = 102
	check("an open card stays open", Arrival.first(roster, { needs = {} }) == nil)
	roster.ui.open = nil
	roster.ui.editing = 102
	check("nothing opens under a field", Arrival.first(roster, { needs = {} }) == nil)
	roster.ui.editing, roster.ui.lane = nil, "working"
	check("nothing opens with another lane in view", Arrival.first(roster, { needs = {} }) == nil)
	roster.ui.lane = "needs"
	roster.leaving_at[104], roster.leaving_at[101] = 1, 1
	check("a lane of leaving cards opens nothing", Arrival.first(roster, { needs = {} }) == nil)
end

-- The banner settings (0.173.0; 0.387.0): Simul's banner off keeps the
-- landing's own marks; the root class tells base.css when to hide Tern's
-- banners; `everywhere` shows the away banner where Needs you is out of sight.
do
	local roster = roster_of(101)
	clock = 0
	local off = { palette = "multicolour", actions = C.default_actions(), arrival_banner = "off" }
	local ctx: any = { list = roster.list, ui = roster.ui, settings = off, now = sample.now }
	ctx.arrival = Arrival.view(roster, ctx)
	Arrival.note(roster, 103, 100)
	clock = 1100
	ctx = { list = roster.list, ui = roster.ui, settings = off, now = sample.now }
	ctx.arrival = Arrival.view(roster, ctx)
	local next_card = by_pane(roster.list, 104)
	check("with Simul's banner off no banner shows and the next card's header keeps its width",
		#classes(card_fx(ctx, next_card, 1), "ar-ld-ban") == 0 and not string.find(Arrival.card_class(ctx, next_card, 1), "split", 1, true))
	check("but the new card still lights up", string.find(Arrival.card_class(ctx, by_pane(roster.list, 103), 2), "ar-ld-lit", 1, true) ~= nil)
	roster.ui.lane, roster.ui.open = "working", 106
	ctx.arrival = Arrival.view(roster, ctx)
	check("a new arrival stays bright beside an open Working card even without a banner",
		string.find(Arrival.card_class(ctx, by_pane(roster.list, 103), nil), "ar-ld-lit", 1, true) ~= nil)
	local function cls(settings: any, ui: any): string
		return Arrival.root_class({ settings = settings, ui = ui } :: any)
	end
	local look = { view = "agents", lane = "needs" }
	check("Tern's banners: hide by default, show on request, and the old fallback reads as hide",
		cls({}, look) == " is-tern-quiet" and cls({ tern_banners = "show" }, look) == ""
			and cls({ tern_banners = "fallback" }, { view = "agents", lane = "idle" }) == " is-tern-quiet")
	-- A card that lands while you type shows its banner once the typing ends.
	local r = roster_of(101)
	clock = 0
	r.ui.editing = { pane = 101 }
	local c: any = ctx_of(r)
	c.arrival = Arrival.view(r, c)
	Arrival.note(r, 103, 100)
	clock = 2000
	c = ctx_of(r)
	c.arrival = Arrival.view(r, c)
	r.ui.editing = nil
	clock = 5000
	c = ctx_of(r)
	c.arrival = Arrival.view(r, c)
	clock = 6500
	c = ctx_of(r)
	c.arrival = Arrival.view(r, c)
	check("a card that landed while you typed gets its banner afterwards", #classes(card_fx(c, by_pane(r.list, 104), 1), "ar-ld-ban") == 1)
end

-- The away banner (0.387.0): a landing seen from Arena, Kit, a page or
-- another lane. `ui` changes the view before the landing; `typing` holds a
-- field open through it.
local function away_after(mode: string?, ui: { [string]: any }, sheet: boolean?): any?
	local r = roster_of(101)
	for k, v in ui do r.ui[k] = v end
	if sheet then r.ui.sheet = { kind = "settings", sel = 1 } end
	local st = { palette = "multicolour", actions = C.default_actions(), arrival_banner = mode }
	local function ctx(): any
		local c: any = { list = r.list, ui = r.ui, settings = st, now = sample.now }
		c.arrival = Arrival.view(r, c)
		return c
	end
	clock = 0
	ctx()
	Arrival.note(r, 103, 100)
	clock = 1100
	ctx()
	clock = 2300
	return Arrival.away_node(ctx())
end
do
	local arena = away_after(nil, { view = "projects" })
	check("everywhere (the default): Arena shows the away banner, which opens the card in Needs you",
		arena ~= nil and #classes(arena, "ar-ld-ban") == 1 and not string.find(arena.p.class, "is-lanes", 1, true)
			and #classes(arena, "ar-ld-hit") == 1 and classes(arena, "ar-ld-hit")[1].p.actions.click == "row-open=103")
	check("Needs you only: Arena shows no banner", away_after("lane", { view = "projects" }) == nil)
	check("off: Arena shows no banner", away_after("off", { view = "projects" }) == nil)
	check("never over a sheet", away_after(nil, { view = "projects" }, true) == nil)
	local lanes = away_after(nil, { lane = "working", open = nil })
	check("another lane: the lane banner, marked for one-lane windows only",
		lanes ~= nil and string.find(lanes.p.class, "is-lanes", 1, true) ~= nil)
	check("the needs-you lane itself draws no away banner", away_after(nil, {}) == nil)
end

-- A crew's card that lists leave out for a moment (Arrival.remember,
-- Arrival.returned) is compared by the member the roster's view shows it for,
-- not by a member a Focus view hides.
do
	local roster: any = { arrival = Arrival.new() }
	local function agent(pane: number, crew: number): any
		return { pane = pane, lane = "needs", state = "idle", since = 100, crew = crew }
	end
	-- The lead 201 and its workers: 202 first in the whole list's queue but
	-- hidden by the view, then `first` among the two the view keeps.
	local function lists(first: number, lead: boolean): (any, any)
		local raw: any = { agents = { agent(202, 201), agent(203, 201), agent(204, 201) },
			crews = { { root = 201, members = { 202, 203, 204 }, edges = {}, lane = "needs", needs = { 202, first } } } }
		local view: any = { agents = { agent(203, 201), agent(204, 201) },
			crews = { { root = 201, members = { 203, 204 }, edges = {}, lane = "needs", needs = { first } } } }
		if lead then
			table.insert(raw.agents, 1, agent(201, 201))
			table.insert(view.agents, 1, agent(201, 201))
		end
		return raw, view
	end
	local function back(first: number, at: number): boolean
		local raw, view = lists(203, true)
		roster.arrival = Arrival.new()
		Arrival.remember(roster, raw, view, 1000)
		raw, view = lists(203, false)
		Arrival.remember(roster, raw, view, 2000)
		raw, view = lists(first, true)
		return Arrival.returned(roster, view, by_pane(view, 201), at)
	end
	check("a crew's card back for the member the view showed is the same card", back(203, 3000))
	check("a crew's card back for another member the view shows lands", not back(204, 3000))
	check("a card back after more than a minute lands", not back(203, 62001))
end

-- A working lead held back while its worker starts to need you counts once.
do
	local function crew_list(rev: number, member_needs: boolean): any
		local list = clone(sample.list)
		local root, member = clone(sample.list.agents[1]), clone(sample.list.agents[2])
		root.crew, root.lane, root.own_lane = root.pane, "working", nil
		member.crew, member.hidden_in_crew, member.lane, member.own_lane = root.pane, true, "working", nil
		local lane = "working"
		if member_needs then lane, root.lane, root.own_lane, member.lane = "needs", "needs", "working", "needs" end
		list.rev, list.agents = rev, { root, member }
		list.crews = { { root = root.pane, members = { root.pane, member.pane }, edges = {}, lane = lane, needs = {} } }
		list.facts.counts = C.lane_counts(list.agents)
		list.facts.in_crews = { needs = 0, working = if member_needs then 1 else 0, idle = 0 }
		return list
	end
	local roster = roster_of(nil)
	roster.list = crew_list(50, false)
	clock = 30000
	Arrival.touch(roster)
	clock = 30400
	local held = Arrival.hold(roster, crew_list(51, true), "g:51")
	check("a held working lead is not counted again in its crew", held ~= nil and held.facts.counts.working == 2 and held.facts.in_crews.working == 0,
		if held ~= nil then tostring(held.facts.counts.working) .. "+" .. tostring(held.facts.in_crews.working) else "nil")
end

T.done()
