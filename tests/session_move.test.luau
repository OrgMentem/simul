--!nonstrict
-- The list of projects an agent can move to (lib/session_move.luau).
-- Run with: luau tests/session_move.test.luau
local Move = require("../lib/session_move")
local Fake = require("./helpers/fake_ui")
local T = require("./helpers/check")
local check = T.check
require("../lib/ui").use(Fake.ui)

local NOW = 100000
local function agent(pane, extra)
	local a = { pane = pane, lane = "idle", state = "idle", since = NOW - 60, title = "agent " .. pane, project = "ledger",
		cwd = "/work/ledger", seen = true, dismissed = false, alert = false, omp = { outdated = false }, omp_session = "s" .. pane }
	for k, v in extra or {} do a[k] = v end
	return a
end

check("a tab in its project's session, letter case aside, is at home", Move.other_session("ledger", "/work/ledger", "Ledger", "/u") == nil)
check("a tab in another session names it", Move.other_session("ledger", "/work/ledger", "atlas", "/u") == "atlas")
check("the home folder, / and a temp agent's folder have no session to go to", Move.other_session("u", "/u", "atlas", "/u") == nil
	and Move.other_session("x", "/", "atlas", "/u") == nil and Move.other_session("x", "/t/omp-scratch/1-2.a", "atlas", "/u") == nil)
check("a tab whose session is unknown is left alone", Move.other_session("ledger", "/work/ledger", nil, "/u") == nil)

check("an idle omp is offered the move, asleep too", Move.offers(agent(1)) and Move.offers(agent(1, { sleep = "asleep" })))
check("a working omp at home is not", not Move.offers(agent(1, { state = "working" })))
check("one whose tab is elsewhere is, in any state with a tab", Move.offers(agent(1, { state = "working", other_session = "atlas" }))
	and not Move.offers(agent(1, { state = "parked", other_session = "atlas" })) and not Move.offers(agent(1, { state = "exited", other_session = "atlas" })))
do
	local other = agent(1, { program = "claude" })
	other.omp, other.omp_session = nil, nil
	check("another program is offered only its tab's move", not Move.offers(other))
	other.other_session = "atlas"
	check("and that one is offered", Move.offers(other) and Move.blocker(other) ~= nil)
end
check("an agent on another host is never offered it", not Move.offers(agent(1, { remote = { state = "ok", host = "box" }, other_session = "atlas" })))
check("background work, a wait and an unknown session block the full move", Move.blocker(agent(1, { omp = { outdated = false, stops = "1 job" } })) ~= nil
	and Move.blocker(agent(1, { state = "waiting_input" })) ~= nil and Move.blocker(agent(1, { guessed = true })) ~= nil and Move.blocker(agent(1)) == nil)

local function world(moving)
	local list = { window = "main", at = NOW, agents = { moving, agent(2, { project = "atlas", cwd = "/work/atlas", title = "two" }),
		agent(3, { project = "far", cwd = "/srv/far", remote = { state = "ok", host = "box" } }) }, facts = {}, places = {} }
	local ui = { drafts = {} }
	local ctx = { ui = ui, list = list, now = NOW, settings = { pins = {}, display_names = {} } }
	local sent = {}
	return ctx, sent, function(act, value) table.insert(sent, act .. "=" .. value) end
end
local function picker(ctx)
	local node, pane = Move.layer(ctx)
	return if node ~= nil then Fake.by_key(node, "smove").p else nil, pane
end
local function shown(p)
	local out = {}
	for _, row in p.order do table.insert(out, if type(row) == "table" then "#" else row) end
	return table.concat(out, " ")
end

do
	local ctx, sent, run = world(agent(1, { other_session = "atlas", context_tokens = 120000 }))
	check("the act is the list's own", Move.act(ctx.ui, ctx.list, "move-open", "1") and not Move.act(ctx.ui, ctx.list, "restart", "1"))
	local p, pane = picker(ctx)
	check("its tab comes first, then the other local projects, not its own and not another host's", pane == 1 and shown(p) == "@tab # /work/atlas", shown(p))
	check("the line over the projects says what the move costs", p.order[2].label == "Files stay. omp restarts and rereads 120K", p.order[2].label)
	check("the button names the tab", p.actions[2].label == "Move its tab" and p.selected == "@tab")
	Move.key(ctx, { name = "down" }, 1, run)
	p = picker(ctx)
	check("then the project under the cursor", p.actions[2].label == "Move to atlas" and p.selected == "/work/atlas")
	check("a list the last draw did not show takes no key", not Move.key(ctx, { name = "enter" }, nil, run) and #sent == 0)
	Move.key(ctx, { name = "enter" }, 1, run)
	check("return asks for the move and closes the list", table.concat(sent, "|") == "move-go=1:/work/atlas" and picker(ctx) == nil, table.concat(sent, "|"))

	Move.act(ctx.ui, ctx.list, "move-open", "1")
	Move.event(ctx, { id = "layer.smove", ev = "select", item = "/work/atlas" }, run)
	check("a tap only selects", #sent == 1 and picker(ctx).selected == "/work/atlas")
	Move.event(ctx, { id = "layer.smove", ev = "select", item = "@tab" }, run)
	Move.event(ctx, { id = "layer.smove", ev = "action", act = "move" }, run)
	check("the button moves the tab alone: no folder", sent[2] == "move-go=1:" and picker(ctx) == nil, sent[2])

	Move.act(ctx.ui, ctx.list, "move-open", "1")
	for _, letter in { "a", "t", "l" } do Move.key(ctx, { name = letter, text = letter }, 1, run) end
	check("a search leaves the matches, without the tab", shown(picker(ctx)) == "# /work/atlas", shown(picker(ctx)))
	for _, letter in { "q", "q" } do Move.key(ctx, { name = letter, text = letter }, 1, run) end
	check("one that finds nothing shows nothing, and return moves nothing", shown(picker(ctx)) == "", shown(picker(ctx)))
	Move.key(ctx, { name = "enter" }, 1, run)
	check("the list stays", #sent == 2 and picker(ctx) ~= nil)
	Move.key(ctx, { name = "escape" }, 1, run)
	check("esc closes it", picker(ctx) == nil and not Move.up(ctx.ui, ctx.list))
end

do
	local ctx, sent, run = world(agent(1, { state = "working", other_session = "atlas" }))
	Move.act(ctx.ui, ctx.list, "move-open", "1")
	local p = picker(ctx)
	check("a working agent's projects are off, with the reason", p.items[2].disabled == "It works now" and p.order[2].label == "It works now: only its tab can move", p.order[2].label)
	Move.event(ctx, { id = "layer.smove", ev = "activate", item = "/work/atlas" }, run)
	check("a pick of one does nothing", #sent == 0 and picker(ctx) ~= nil)
	Move.event(ctx, { id = "layer.smove", ev = "activate", item = "@tab" }, run)
	check("its tab still moves", sent[1] == "move-go=1:")
	Move.act(ctx.ui, ctx.list, "move-open", "1")
	ctx.list.agents[1].omp_session = "another"
	Move.key(ctx, { name = "enter" }, 1, run)
	check("another session in that pane is another agent: nothing moves, and the list closes", #sent == 1 and picker(ctx) == nil)
	Move.act(ctx.ui, ctx.list, "move-open", "1")
	table.remove(ctx.list.agents, 1)
	check("the list closes with its agent", picker(ctx) == nil)
end

T.done()
