--!nonstrict
-- Run with: luau tests/scroll_memory.test.luau
-- lib/scroll_memory.luau: which cards you left keep their text box, and for
-- which turn; then Card.member drawing a kept box hidden at the open card's
-- path, where Tern keeps its scroll offset.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
local Memory = require("../lib/scroll_memory")
local Row = require("../lib/v_row")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name)
	end
end

-- The memory alone ----------------------------------------------------------------

local roster = {}
local ui = { view = "agents" }
local list = { crews = {} }
local agents = {}
local function agent_at(pane)
	return { pane = pane, lane = if pane % 2 == 0 then "idle" else "needs", state = "idle", since = 10, text = "said " .. pane }
end
for pane = 1, 7 do agents[pane] = agent_at(pane) end
-- One render with `open` open, as roster.luau orders it (`ui.recent`, then
-- the cards). A detail carries the transcript's date of its prompt
-- (`stream.started`, S1 unless given). Returns the detail each closed card
-- draws its hidden box from, and whether the open card's box took over a
-- kept box without its place.
local S1 = { started = 1 }
local function draw(open, fresh)
	ui.open, ui.recent = open, Row.note_open(ui.recent, open)
	local ctx = { ui = ui, list = list, detail = fresh or { pane = open, text = "text " .. tostring(open), stream = S1 } }
	local frame = Memory.begin(roster, ctx)
	local hidden = {}
	if frame then
		for _, agent in agents do
			hidden[agent.pane] = Memory.card(frame, ctx, agent, open == agent.pane)
		end
	end
	return hidden, frame and frame.replaced
end
for pane = 1, 7 do draw(pane) end
local hidden = draw(7)
check("the sixth card left keeps no box", hidden[1] == nil and roster.scroll_memory[1] == nil)
for pane = 2, 6 do check("the card left " .. (7 - pane) .. " back keeps its box", hidden[pane] ~= nil and hidden[pane].text == "text " .. pane) end
check("the open card draws no hidden box", hidden[7] == nil)
local _, back = draw(2)
check("a card you come back to keeps its place", back == false and roster.scroll_memory[2] ~= nil)
draw(7)
local _, loading = draw(2, { pane = 2, pending = true, stream = S1 })
check("a read on its way starts the kept box afresh and keeps none", loading and roster.scroll_memory[2] == nil and draw(7)[2] == nil)
draw(2)
draw(7)
local _, other_text = draw(2, { pane = 2, text = "another reply", stream = S1 })
check("another reply to the same prompt starts the kept box afresh", other_text)
draw(7)
agents[2].since += 1
check("a new turn drops the box of a closed card", draw(7)[2] == nil)
local _, new = draw(2)
check("after a new turn the card opens as before", not new)
draw(7)
agents[2].since += 1
local _, reached = draw(2)
check("a new turn that reaches the reopen starts the kept box afresh", reached)
draw(7)
agents[2].text = "a newer reply"
check("a new list text drops the box", draw(7)[2] == nil)
draw(2)
draw(7)
local _, same_prompt = draw(2)
check("the same prompt and reply come back to their place", same_prompt == false)
draw(7)
local _, quick = draw(2, { pane = 2, text = "text 2", stream = { started = 2 } })
check("a prompt the list never saw starts the kept box afresh", quick)
draw(2)
draw(7)
local _, again_text = draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "the reply before" } } })
check("a continuation that repeats the last text starts the kept box afresh", again_text)
draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "one" }, { text = "two" } } })
draw(7)
local _, shifted = draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "two" }, { text = "text 2" } } })
check("replies that shift under the same count start the kept box afresh", shifted)
draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "same", after = { "rules" } } } })
draw(7)
local _, relabeled = draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "same", after = { "advisor" } } } })
check("the same texts after other hidden messages start the kept box afresh", relabeled)
draw(2, { pane = 2, text = "text 2", stream = S1, after = { "rules" } })
draw(7)
local _, same_show = draw(2, { pane = 2, text = "text 2", stream = S1, after = { "rules" } })
check("replies that show the same come back to their place", same_show == false)
draw(2, { pane = 2, text = "text 2", stream = S1, after = {} })
draw(7)
local _, no_line = draw(2, { pane = 2, text = "text 2", stream = S1 })
check("a last reply that lost its After line starts the kept box afresh", no_line)
draw(2)
draw(7)
Memory.forget(roster, 2)
check("a card whose box scroll had not gone out keeps no box", draw(7)[2] == nil)
draw(7)
draw(2, { pane = 2, unavailable = true, stream = S1 })
check("a card that showed no reply keeps no box", roster.scroll_memory[2] == nil and draw(7)[2] == nil)
draw(2, { pane = 2, text = "a reply with no transcript" })
check("a reply the transcript does not date keeps no box", roster.scroll_memory[2] == nil and draw(7)[2] == nil)
draw(2)
draw(7)
list.crews = { { root = 2 } }
local _, crew = draw(2)
check("a card that became a crew's root keeps no box", not crew and roster.scroll_memory[2] == nil)
list.crews = {}
draw(2)
draw(7)
agents[2].lane, agents[2].state = "working", "working"
local _, working = draw(2)
check("a card whose agent now works starts the kept box afresh", working and roster.scroll_memory[2] == nil)
agents[2] = agent_at(2)
draw(2)
draw(7)
agents[2].lane = "needs"
check("a lane move drops the box", draw(7)[2] == nil)
local others = {
	{ "a working agent", { state = "working" } },
	{ "a card in the working lane", { lane = "working" } },
	{ "a parked agent", { state = "parked" } },
	{ "an agent in no tab", { parked = true } },
	{ "a dialog", { dialog = {} } },
	{ "a dialog by its reason", { reason = { kind = "dialog" } } },
	{ "a crew", { crew = 42 } },
}
for _, case in others do
	agents[2] = agent_at(2)
	for k, v in case[2] do agents[2][k] = v end
	draw(2)
	check(case[1] .. " keeps no box", roster.scroll_memory[2] == nil and draw(7)[2] == nil)
end
agents[2] = agent_at(2)
draw(2)
ui.view = "projects"
draw(7)
check("the projects view keeps no box", roster.scroll_memory == nil)
ui.view = "agents"
check("back in the agents view, a card left before keeps none", draw(7)[2] == nil)

-- Card.member through the lanes ---------------------------------------------------

local function clone(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for key, item in value do out[key] = clone(item) end
	return out
end
local lanes_list = clone(sample.list)
local cards = { view = "agents", lane = "needs", cursor = { needs = 101 }, drafts = {}, gen = "g1", counter = 1 }
local holder = {}
local SETTINGS = { sound = true, all_windows = false, quiet = false, actions = C.default_actions() }
-- The tree roster.luau draws around the lanes, with `open` open.
local function app(open, detail, keep)
	cards.open, cards.recent = open, Row.note_open(cards.recent, open)
	local ctx = { list = lanes_list, ui = cards, settings = SETTINGS, now = sample.now, detail = detail }
	ctx.scroll_memory = if keep == false then nil else Memory.begin(holder, ctx)
	return U.div("", { U.div(C.root_class(cards, lanes_list), { U.div("ar-body", { Lanes.render(ctx) }, "body") }, "app") }, "main")
end
local LEDGER = "The ledger has 412 rows in the old schema.\n\nMigrate now, or keep both readers for a week?"
local needs_box = C.path_card("needs", 101) .. ".body"
local idle_box = C.path_card("idle", 108) .. ".body"
local open = app(101, { pane = 101, text = LEDGER, stream = S1 })
local shown = Fake.path(open, needs_box)
check("the open needs-you card draws its text box", shown ~= nil and not shown.p.hidden and Fake.path(open, needs_box .. ".inner") ~= nil)
local left = app(104, { pane = 104, text = "Waiting on the store review.", stream = S1 })
local box = Fake.path(left, needs_box)
local inner = Fake.path(left, needs_box .. ".inner")
check("the card you left keeps its box, hidden, at the same path", box ~= nil and box.p.hidden == true and inner ~= nil and inner.k == "scroll")
check("the kept box draws the text you read", box ~= nil and string.find(Fake.text(box), "412 rows", 1, true) ~= nil)
app(108, { pane = 108, text = "Docs are rebuilt.", stream = S1 })
local idle_left = Fake.path(app(101, { pane = 101, text = LEDGER, stream = S1 }), idle_box)
check("an idle card keeps its box too", idle_left ~= nil and idle_left.p.hidden == true and string.find(Fake.text(idle_left), "Docs are rebuilt", 1, true) ~= nil)
check("without the memory a closed card draws no text box", Fake.path(app(104, { pane = 104, text = "x", stream = S1 }, false), needs_box) == nil)

if failures > 0 then
	error(failures .. " checks failed")
end
