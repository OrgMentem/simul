--!nonstrict
-- Run with: luau tests/read.test.luau
-- lib/read.luau: when a needs-you card you have open in Simul counts as read
-- (open for HOLD_MS from your tap or key, nothing over it), which card a crew
-- marks, and that each spell is marked once.
local C = require("../lib/contracts")
local Links = require("../lib/links")
local Read = require("../lib/read")

local T = require("./helpers/check")
local check = T.check

local HOLD = Read.HOLD_MS
local NOW = 1000000

local function agent(pane: number, since: number, extra)
	local a = { pane = pane, title = "a" .. pane, state = "idle", since = since, lane = "needs", seen = false, dismissed = false, alert = true,
		project = "p", cwd = "/p", session = 1, text = "", reason = { kind = "done", source = "rules" } }
	for k, v in extra or {} do
		a[k] = v
	end
	return a
end

local function list_of(agents)
	return { schema = C.SCHEMA, window = "main", gen = "t", rev = 1, at = NOW, agents = agents,
		facts = { counts = { needs = #agents, working = 0, idle = 0 }, context_warm = 0, context_hot = 0, outdated = 0, restartable = 0, projects = 1, others = {} } }
end

local function ctx_of(list, open: number?)
	return { list = list, now = NOW, ui = { view = "agents", lane = "needs", open = open, drafts = {} }, settings = { actions = C.default_actions() } }
end

-- One render at `t` (ms) of `ctx`: the pane the step marks read, and when its clock ends.
local function step(s, ctx, t: number): (number?, number?)
	local pane, _, due = Read.step(s, Read.subject(ctx), t)
	return pane, due
end

local list = list_of({ agent(5, 100), agent(6, 200), agent(7, 300, { seen = true, alert = false }), agent(8, 400, { lane = "working", state = "working" }) })

-- (a) Opened by a tap, kept open HOLD_MS: read.
do
	local s = Read.new()
	local ctx = ctx_of(list, 5)
	Read.touch(s, 0)
	local pane, due = step(s, ctx, 30)
	check("a card a tap opened is not read at once; its clock ends HOLD_MS after the tap", pane == nil and due == HOLD)
	pane = step(s, ctx, HOLD - 1)
	check("not read before HOLD_MS", pane == nil)
	pane = step(s, ctx, HOLD + 20)
	check("read once it stayed open HOLD_MS", pane == 5)
	local _, since = Read.step(Read.new(), Read.subject(ctx), 0)
	check("a step with no tap marks nothing", since == nil)
end

-- Only input since the last render counts for a card that opens: a tap that
-- an earlier render already took in does not start the next card's clock,
-- also when that card replaces the tapped one a moment later with no input
-- of its own (the tapped card left at once).
do
	local s = Read.new()
	Read.touch(s, 1000)
	step(s, ctx_of(list, 6), 1010) -- the tap's render: card 6 opens, its clock starts
	local pane, due = step(s, ctx_of(list, 5), 1100) -- card 6 left; 5 slid in
	check("a card that replaces the tapped one with no input has no clock", pane == nil and due == nil)
	check("and it is not read later either", step(s, ctx_of(list, 5), 1000 + HOLD * 3) == nil)
end

-- The host's transcript time can move a card's `since` while it is open: the
-- same card keeps its clock and is marked by the start it shows then.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list, 5), 10)
	local moved = list_of({ agent(5, 90), agent(6, 200) })
	local pane, due = step(s, ctx_of(moved, 5), 700)
	check("a moved start keeps the clock", pane == nil and due == HOLD)
	local marked, since = Read.step(s, Read.subject(ctx_of(moved, 5)), HOLD + 5)
	check("and the read names the start the card shows", marked == 5 and since == 90)
end

-- A spell of another state on the open card (you cancelled its ask outside
-- Simul: waiting, then idle) starts no clock without new input.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list_of({ agent(5, 100, { state = "waiting_input" }) }), 5), 10)
	local pane, due = step(s, ctx_of(list_of({ agent(5, 101) }), 5), HOLD - 100)
	check("a new state on the open card has no clock without input", pane == nil and due == nil)
	check("and is not read later", step(s, ctx_of(list_of({ agent(5, 101) }), 5), HOLD * 3) == nil)
	-- A refused read clears only its own spell's dim.
	s.pending[5] = 101
	Read.settle(s, 5, { at = 100 })
	check("a refused read of an older spell keeps the newer dim", s.pending[5] == 101)
	Read.settle(s, 5, { at = 101 })
	check("a refused read clears its own dim", s.pending[5] == nil)
end

do
	local s = Read.new()
	Read.touch(s, 0)
	local waiting = ctx_of(list_of({ agent(5, 100, { state = "waiting_input" }) }), 5)
	check("a question is read", step(s, waiting, HOLD) == 5)
	Read.touch(s, HOLD + 1)
	check("an idle spell that began in the same second gets its own read", step(s, ctx_of(list, 5), 2 * HOLD + 1) == 5)
end

-- (b) Rolling past: open 1 s, then the next card: the first is not read.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list, 5), 10)
	Read.touch(s, 1000)
	local pane = step(s, ctx_of(list, 6), 1010)
	check("rolling on after 1 s marks nothing", pane == nil)
	pane = step(s, ctx_of(list, 6), 1000 + HOLD + 10)
	check("the card you stop on is read HOLD_MS after its own key", pane == 6)
	check("the card rolled past is not marked", s.sent[5] == nil)
end

-- (c) Open with no input (the card before it left, a list change): not read
-- until a tap or key while it is open, then HOLD_MS after that.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list, 6), 10)
	local pane, due = step(s, ctx_of(list, 5), 5000)
	check("a card that slid into the open slot with no input has no clock", pane == nil and due == nil)
	pane = step(s, ctx_of(list, 5), 9000)
	check("it stays unread however long it is open", pane == nil)
	Read.touch(s, 9500)
	pane, due = step(s, ctx_of(list, 5), 9510)
	check("a tap while it is open starts the clock", pane == nil and due == 9500 + HOLD)
	pane = step(s, ctx_of(list, 5), 9500 + HOLD + 5)
	check("read HOLD_MS after that tap", pane == 5)
end

-- (d) A sheet, a project page or the search over the card stops the clock; a
-- card that shows again with no input waits for your next tap or key.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list, 5), 10)
	local sheet = ctx_of(list, 5)
	sheet.ui.sheet = { kind = "keys" }
	Read.touch(s, 500)
	local pane, due = step(s, sheet, 510)
	check("a sheet over the card stops its clock", pane == nil and due == nil)
	pane = step(s, sheet, 3000)
	check("no read while the sheet is open", pane == nil)
	pane, due = step(s, ctx_of(list, 5), 3500)
	check("the card back with no input does not count", pane == nil and due == nil)
	Read.touch(s, 4000)
	step(s, ctx_of(list, 5), 4010)
	check("a tap on it again counts", step(s, ctx_of(list, 5), 4000 + HOLD) == 5)
	for _, over in { { page = { name = "p" } }, { search_open = true }, { view = "projects" } } do
		local ctx = ctx_of(list, 5)
		for k, v in over do
			ctx.ui[k] = v
		end
		check("nothing counts under " .. next(over), Read.subject(ctx) == nil)
	end
	local typing = ctx_of(list, 5)
	typing.ui.editing = 5
	check("typing in its composer counts", Read.subject(typing) ~= nil and Read.subject(typing).pane == 5)
end

-- (e) A card you have seen, or one that does not need you, sends nothing.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list, 7), 10)
	check("a seen card sends nothing", step(s, ctx_of(list, 7), 10 + HOLD * 3) == nil)
	check("a card outside needs you is no subject", Read.subject(ctx_of(list, 8)) == nil)
	check("no open card, no subject", Read.subject(ctx_of(list, nil)) == nil)
end

-- (f) Once per spell: a read sent is not sent again while the list still
-- says unseen; a new spell (a new `since`) is unread again.
do
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx_of(list, 5), 10)
	check("the first read goes", step(s, ctx_of(list, 5), HOLD) == 5)
	Read.touch(s, HOLD + 100)
	check("the same spell is not sent again", step(s, ctx_of(list, 5), HOLD * 3) == nil and step(s, ctx_of(list, 5), HOLD * 5) == nil)
	local newer = list_of({ agent(5, 900), agent(6, 200) })
	Read.touch(s, 10000)
	step(s, ctx_of(newer, 5), 10010)
	check("a new spell of the card is read again", step(s, ctx_of(newer, 5), 10000 + HOLD) == 5)
	-- An action that could not go yet (a stale list) is tried again at the next render.
	local again = Read.new()
	Read.touch(again, 0)
	step(again, ctx_of(list, 6), 10)
	local pane = step(again, ctx_of(list, 6), HOLD)
	again.sent[pane] = nil
	check("a read that did not go is returned again", step(again, ctx_of(list, 6), HOLD + 300) == 6)
end

-- (g) A crew card marks the member its header shows, by that member's spell.
do
	local root = agent(1, NOW - 600, { title = "LEAD", state = "working", lane = "working", alert = false, omp_session = "root" })
	local w1 = agent(2, NOW - 500, { title = "W1", state = "idle", reason = { kind = "done", source = "rules" } })
	local w2 = agent(3, NOW - 400, { title = "W2", state = "waiting_input", reason = { kind = "dialog", source = "signal" }, dialog = { question = "Rerun?", options = { "yes" } } })
	local crew_list = list_of({ root, w1, w2 })
	for _, w in { w1, w2 } do
		w.lineage = { parent_session = "root", parent_pane = 1, reports_to = "parent", spawn_id = "sp" .. w.pane, at = 1 }
		w.reports_to = "parent"
	end
	Links.project(crew_list, {
		{ from = 1, to = 2, at = NOW - 700, awaits = true },
		{ from = 1, to = 3, at = NOW - 700, awaits = true },
	})
	check("the fixture has a crew in needs you", crew_list.crews ~= nil and crew_list.crews[1] ~= nil and crew_list.crews[1].lane == "needs")
	local ctx = ctx_of(crew_list, 1)
	ctx.ui.crew_pick = { [1] = 2 }
	local s = Read.new()
	Read.touch(s, 0)
	step(s, ctx, 10)
	local pane, since = Read.step(s, Read.subject(ctx), HOLD)
	check("the picked member is the one marked, by its spell", pane == 2 and since == NOW - 500, tostring(pane))
	ctx.ui.crew_pick = { [1] = 3 }
	Read.touch(s, 5000)
	step(s, ctx, 5010)
	pane, since = Read.step(s, Read.subject(ctx), 5000 + HOLD)
	check("picking another member reads that one after its own HOLD_MS", pane == 3 and since == NOW - 400, tostring(pane))
end

-- A mid-turn request's card is read per request: a second request in the
-- same working spell is read again.
do
	local s = Read.new()
	local function asking(at: number)
		return list_of({ agent(9, 500, { state = "working", reason = { kind = "midturn", source = "signal", need = "Touch the key", at = at } }) })
	end
	Read.touch(s, 0)
	local pane = step(s, ctx_of(asking(510), 9), HOLD + 10)
	check("midturn: the first request's card is read", pane == 9)
	pane = step(s, ctx_of(asking(510), 9), HOLD + 20)
	check("midturn: the same request is not read twice", pane == nil)
	Read.touch(s, HOLD + 30)
	step(s, ctx_of(asking(520), 9), HOLD + 40)
	pane = step(s, ctx_of(asking(520), 9), 2 * HOLD + 40)
	check("midturn: a second request in the same working spell is read again", pane == 9)
end

-- The read of a mid-turn card names its request (Read.view), so a late read
-- marks only that request; a finished turn's read names none.
do
	local sent = {}
	local roster = { read = Read.new(), cx = { render = function() end } }
	local asking = list_of({ agent(9, 500, { state = "working", reason = { kind = "midturn", source = "signal", need = "Touch the key", at = 510.5 } }) })
	Read.touch(roster.read, -HOLD - 10)
	local ctx = ctx_of(asking, 9)
	local env = getfenv(Read.view)
	local real_tern = env.tern
	env.tern = { now = function() return 0 end, timer = function() end }
	Read.view(roster, ctx, function(pane, since, state, request) table.insert(sent, { pane, since, state, request }); return true end)
	local finished = { read = Read.new(), cx = roster.cx }
	Read.touch(finished.read, -HOLD - 10)
	Read.view(finished, ctx_of(list, 5), function(pane, since, state, request) table.insert(sent, { pane, since, state, request }); return true end)
	env.tern = real_tern
	check("midturn: the read names the request it showed", sent[1] ~= nil and sent[1][1] == 9 and sent[1][4] == 510.5)
	check("a finished turn's read names no request", sent[2] ~= nil and sent[2][1] == 5 and sent[2][4] == nil)
end

do
	local env = getfenv(Read.view)
	local real_tern = env.tern
	local now = 0
	env.tern = { now = function() return now end, timer = function() end }
	local roster = { read = Read.new(), cx = { render = function() end } }
	local function show(at)
		local ctx = ctx_of(list_of({ agent(9, 500, { state = "working", reason = { kind = "midturn", source = "signal", at = at } }) }), 9)
		Read.view(roster, ctx, function() return true end)
		return ctx.read_pending[9]
	end
	Read.touch(roster.read, -HOLD)
	check("the first pending read dims its own request", show(510) == 500)
	check("the next request in that spell starts undimmed", show(520) == nil)
	Read.touch(roster.read, now)
	now += HOLD
	check("reading the second request dims it", show(520) == 500)
	Read.settle(roster.read, 9, { at = 500, state = "working", request = 510 })
	check("a late refusal of the first request keeps the second dim", show(520) == 500)
	Read.settle(roster.read, 9, { at = 500, state = "working", request = 520 })
	check("a refusal of the second request clears the dim without sending again", show(520) == nil)
	env.tern = real_tern
end

T.done()
